use crate::{
    pillars, schema,
    storage::{Engine, Staging, read_file},
    zone_guard::ZoneGuard,
};
use serde_json::{Value, json};
use std::{
    collections::VecDeque,
    path::{Path, PathBuf},
};

struct FileState {
    path: PathBuf,
    bytes: Vec<u8>,
}

/// A server owns one active workspace shared by its clients. Revisions never repeat
/// within the server, including after undo, redo, or switching workspaces.
pub struct Server {
    zone: ZoneGuard,
    file: Option<FileState>,
    snapshot: Value,
    revision: u64,
    undo: VecDeque<Value>,
    redo: VecDeque<Value>,
}
impl Server {
    pub fn new(root: impl AsRef<Path>) -> Result<Self, String> {
        Ok(Self {
            zone: ZoneGuard::new(root)?,
            file: None,
            snapshot: Engine::new().run(json!({"op":"new","blank":true}))?,
            revision: 0,
            undo: VecDeque::new(),
            redo: VecDeque::new(),
        })
    }
    fn status(&self) -> Value {
        json!({"revision":self.revision,"path":self.file.as_ref().map(|f|&f.path),"workspace":self.snapshot["workspace"],
            "calculated":self.snapshot["calculated"],"canUndo":!self.undo.is_empty(),"canRedo":!self.redo.is_empty()})
    }
    fn next_revision(&self) -> Result<u64, String> {
        self.revision
            .checked_add(1)
            .ok_or_else(|| "revision exhausted".into())
    }
    fn open(&mut self, path: Option<&str>) -> Result<Value, String> {
        let engine = Engine::new();
        let next = self.next_revision()?;
        let (mut snapshot, file) = if let Some(path) = path {
            let path = self.zone.resolve(path)?;
            if path
                .extension()
                .is_none_or(|s| !s.eq_ignore_ascii_case("folio"))
            {
                return Err("expected a .folio workspace path".into());
            }
            std::fs::create_dir_all(path.parent().ok_or("missing parent directory")?)
                .map_err(|e| e.to_string())?;
            if self.zone.resolve(&path)? != path {
                return Err("workspace path changed".into());
            }
            let stage = Staging::new(&path)?;
            let (snapshot, bytes) = match read_file(&path)? {
                Some(bytes) => (stage.load(&engine, &bytes)?, bytes),
                None => {
                    let snap = engine.run(json!({"op":"new","blank":true}))?;
                    let bytes = stage.publish(&engine, &self.zone, &path, None, next)?;
                    (snap, bytes)
                }
            };
            (snapshot, Some(FileState { path, bytes }))
        } else {
            (engine.run(json!({"op":"new","blank":true}))?, None)
        };
        self.revision = next.max(
            snapshot["workspace"]["revision"]
                .as_u64()
                .ok_or("invalid workspace revision")?,
        );
        snapshot["workspace"]["revision"] = json!(self.revision);
        self.file = file;
        self.snapshot = snapshot;
        self.undo.clear();
        self.redo.clear();
        Ok(self.status())
    }
    fn edit(&mut self, name: &str, a: &Value) -> Result<Value, String> {
        let next = self.next_revision()?;
        let action = if name == "write_patch" {
            a["action"].as_str().unwrap_or("edit")
        } else {
            "edit"
        };
        let restore = match action {
            "undo" => Some(self.undo.back().ok_or("nothing to undo")?),
            "redo" => Some(self.redo.back().ok_or("nothing to redo")?),
            _ => None,
        };
        let engine = Engine::new();
        let stage = if let Some(file) = &self.file {
            if self.zone.resolve(&file.path)? != file.path {
                return Err("active workspace path changed".into());
            }
            let stage = Staging::new(&file.path)?;
            stage.load(&engine, &file.bytes)?;
            Some(stage)
        } else {
            engine.run(json!({"op":"replace","workspace":self.snapshot["workspace"]}))?;
            None
        };
        let (mut snap, mut result) = if let Some(workspace) = restore {
            (
                engine.run(json!({"op":"replace","workspace":workspace}))?,
                json!({"action":action}),
            )
        } else {
            pillars::mutate(&engine, &self.snapshot, name, a, next)?
        };
        if let (Some(file), Some(stage)) = (&mut self.file, stage) {
            file.bytes = stage.publish(&engine, &self.zone, &file.path, Some(&file.bytes), next)?;
        }
        snap["workspace"]["revision"] = json!(next);
        let previous = self.snapshot["workspace"].take();
        match action {
            "undo" => {
                self.undo.pop_back();
                self.redo.push_back(previous);
            }
            "redo" => {
                self.redo.pop_back();
                self.undo.push_back(previous);
            }
            _ => {
                self.redo.clear();
                if self.undo.len() == 32 {
                    self.undo.pop_front();
                }
                self.undo.push_back(previous);
            }
        }
        self.snapshot = snap;
        self.revision = next;
        result["revision"] = json!(next);
        Ok(result)
    }
    fn invoke(&mut self, name: &str, a: &Value) -> Result<Value, String> {
        if name == "write_patch"
            && let Some(path) = a["path"].as_str()
        {
            let path = self.zone.resolve(path)?;
            if self.file.as_ref().is_none_or(|f| f.path != path) {
                return Err("path must be the active workspace; open it first".into());
            }
        }
        match name {
            "workspace_status" => Ok(self.status()),
            "workspace_open" => self.open(a["path"].as_str()),
            "write_lens" => Ok(pillars::lens(&self.snapshot, a)),
            "dispatch_audit_draft" => pillars::audit(&self.snapshot, a["draft"].as_str().unwrap()),
            "swarm_dispatch" if a["confirmed"] != true => Ok(
                json!({"status":"requires_confirmation","plan":{"task":a["task"],"tool":"folio_swarm_dispatch","arguments":{"task":a["task"],"confirmed":true,"expected_revision":self.revision}}}),
            ),
            _ => self.edit(name, a),
        }
    }

    /// JSON-RPC requests return one reply. Valid notifications never produce output.
    pub fn handle(&mut self, req: Value) -> Option<Value> {
        let id = req.get("id");
        if req["jsonrpc"] != "2.0"
            || id.is_some_and(|id| !(id.is_string() || id.is_i64() || id.is_u64()))
        {
            return Some(rpc_error(Value::Null, -32600, "Invalid Request"));
        }
        if req.get("method").is_none()
            && id.is_some()
            && (req.get("result").is_some() ^ req.get("error").is_some())
        {
            return None;
        }
        if !req["method"].is_string() {
            return Some(rpc_error(Value::Null, -32600, "Invalid Request"));
        }
        let id = id?.clone();
        let empty = json!({});
        let params = req.get("params").unwrap_or(&empty);
        if !params.is_object() {
            return Some(rpc_error(id, -32602, "params must be an object"));
        }
        let result = match req["method"].as_str().unwrap() {
            "initialize" => {
                let version = match params["protocolVersion"].as_str() {
                    Some(v) if SUPPORTED.contains(&v) => v,
                    _ => SUPPORTED[0],
                };
                json!({"protocolVersion":version,"capabilities":{"tools":{"listChanged":false}},"serverInfo":{"name":"folio-mcp","version":env!("CARGO_PKG_VERSION")}})
            }
            "ping" => json!({}),
            "tools/list" => json!({"tools":schema::catalog()}),
            "tools/call" => {
                let Some(spec) = schema::catalog()
                    .iter()
                    .find(|s| s["name"] == params["name"])
                else {
                    return Some(rpc_error(id, -32602, "unknown tool"));
                };
                let a = params.get("arguments").unwrap_or(&empty);
                if let Err(e) = schema::validate(&spec["inputSchema"], a, "arguments") {
                    return Some(rpc_error(id, -32602, &e));
                }
                if let Some(expected) = a["expected_revision"].as_u64()
                    && expected != self.revision
                {
                    tool_result(
                        json!({"code":"revision_conflict","message":format!("expected revision {expected}, current revision {}",self.revision),"expected_revision":expected,"current_revision":self.revision}),
                        true,
                    )
                } else {
                    let name = spec["name"].as_str().unwrap().trim_start_matches("folio_");
                    match self.invoke(name, a) {
                        Ok(mut data) => {
                            data["revision"] = json!(self.revision);
                            tool_result(data, false)
                        }
                        Err(message) => {
                            tool_result(json!({"message":message,"revision":self.revision}), true)
                        }
                    }
                }
            }
            _ => return Some(rpc_error(id, -32601, "Method not found")),
        };
        Some(json!({"jsonrpc":"2.0","id":id,"result":result}))
    }
}
pub(crate) const SUPPORTED: &[&str] = &["2025-11-25", "2025-06-18"];
fn tool_result(data: Value, error: bool) -> Value {
    json!({"content":[{"type":"text","text":data.to_string()}],"structuredContent":data,"isError":error})
}
pub(crate) fn rpc_error(id: Value, code: i32, message: &str) -> Value {
    json!({"jsonrpc":"2.0","id":id,"error":{"code":code,"message":message}})
}
