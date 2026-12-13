//! Stage each transaction in an isolated core session. Disk and history are published
//! only after every core operation, including package serialization, succeeds.
use crate::zone_guard::ZoneGuard;
use serde_json::{Value, json};
use std::{
    fs,
    io::{self, Read},
    path::{Path, PathBuf},
    sync::atomic::{AtomicU64, Ordering},
};

static SERIAL: AtomicU64 = AtomicU64::new(0);
fn serial() -> u64 {
    SERIAL.fetch_add(1, Ordering::Relaxed)
}

pub(crate) struct Engine(String);
impl Engine {
    pub fn new() -> Self {
        Self(format!("folio-mcp-{}-{}", std::process::id(), serial()))
    }
    pub fn run(&self, mut op: Value) -> Result<Value, String> {
        op["session"] = json!(self.0);
        #[derive(serde::Deserialize)]
        struct Reply {
            ok: bool,
            value: Option<Value>,
            error: Option<String>,
        }
        let reply: Reply = serde_json::from_str(&folio_core::api::dispatch(op.to_string()))
            .map_err(|e| e.to_string())?;
        if reply.ok {
            Ok(reply.value.unwrap_or_default())
        } else {
            Err(reply
                .error
                .unwrap_or_else(|| "core operation failed".into()))
        }
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        let _ = self.run(json!({"op":"closeSession"}));
    }
}

pub(crate) fn read_file(path: &Path) -> Result<Option<Vec<u8>>, String> {
    match fs::metadata(path) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Ok(m) if m.is_file() && m.len() <= 128_000_000 => (),
        Ok(_) => return Err("expected a regular .folio file up to 128 MB".into()),
        Err(e) => return Err(e.to_string()),
    }
    let mut bytes = Vec::new();
    fs::File::open(path)
        .and_then(|f| f.take(128_000_001).read_to_end(&mut bytes))
        .map_err(|e| e.to_string())?;
    if bytes.len() > 128_000_000 {
        return Err("workspace exceeds 128 MB".into());
    }
    Ok(Some(bytes))
}

/// Private sibling directory also isolates the core's platform-specific save scratch file.
pub(crate) struct Staging(PathBuf);
impl Staging {
    pub fn new(destination: &Path) -> Result<Self, String> {
        let parent = destination
            .parent()
            .ok_or("missing destination directory")?;
        let mut builder = fs::DirBuilder::new();
        #[cfg(unix)]
        std::os::unix::fs::DirBuilderExt::mode(&mut builder, 0o700);
        loop {
            let dir = parent.join(format!(".folio-mcp-{}-{}", std::process::id(), serial()));
            match builder.create(&dir) {
                Ok(()) => return Ok(Self(dir)),
                Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(e.to_string()),
            }
        }
    }
    fn file(&self) -> PathBuf {
        self.0.join("stage.folio")
    }
    pub fn load(&self, engine: &Engine, bytes: &[u8]) -> Result<Value, String> {
        fs::write(self.file(), bytes).map_err(|e| e.to_string())?;
        engine.run(json!({"op":"load","path":self.file()}))
    }
    pub fn publish(
        &self,
        engine: &Engine,
        zone: &ZoneGuard,
        path: &Path,
        expected: Option<&[u8]>,
        revision: u64,
    ) -> Result<Vec<u8>, String> {
        let file = self.file();
        engine.run(json!({"op":"save","path":file}))?;
        let mut doc: Value =
            serde_json::from_slice(&read_file(&file)?.ok_or("missing staged workspace")?)
                .map_err(|e| e.to_string())?;
        doc["revision"] = json!(revision);
        let bytes = serde_json::to_vec(&doc).map_err(|e| e.to_string())?;
        fs::write(&file, &bytes).map_err(|e| e.to_string())?;
        // Cooperating Folio MCP processes serialize the compare-and-replace,
        // even though each replacement gives the destination a new inode.
        #[cfg(unix)]
        let _directory_lock = {
            let dir = fs::File::open(path.parent().ok_or("missing parent directory")?)
                .map_err(|e| e.to_string())?;
            dir.lock().map_err(|e| e.to_string())?;
            dir
        };
        if zone.resolve(path)? != path || read_file(path)?.as_deref() != expected {
            return Err("file conflict: workspace changed on disk; reopen it".into());
        }
        if expected.is_some() {
            let permissions = fs::metadata(path).map_err(|e| e.to_string())?.permissions();
            fs::set_permissions(&file, permissions).map_err(|e| e.to_string())?;
            fs::rename(file, path)
        } else {
            // Atomic create-if-absent, including a competing first save.
            fs::hard_link(file, path)
        }
        .map_err(|e| e.to_string())?;
        Ok(bytes)
    }
}
impl Drop for Staging {
    fn drop(&mut self) {
        let _ = fs::remove_file(self.file());
        let _ = fs::remove_dir(&self.0);
    }
}
