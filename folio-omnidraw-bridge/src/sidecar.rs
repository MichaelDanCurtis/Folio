//! Blocking newline-delimited MCP over the reader and writer of one session.
//! Tool names and argument keys match the public methods. Generation tools
//! return a graph, or an object containing `graph` and/or `drawio_xml`.
//! The sidecar owns writing exported files at the supplied path.
use crate::graph::{DiagramGraph, ExportFormat};
use crate::xml_codec::{from_drawio_xml, to_drawio_xml};
use serde_json::{Value, json};
use std::io::{BufRead, Write};
use std::path::Path;

const VERSION: &str = "2025-06-18";

pub struct SidecarClient<R, W> {
    reader: R,
    writer: W,
    next_id: u64,
    initialized: bool,
}

impl<R: BufRead, W: Write> SidecarClient<R, W> {
    pub fn new(reader: R, writer: W) -> Self {
        Self {
            reader,
            writer,
            next_id: 1,
            initialized: false,
        }
    }

    fn send(&mut self, message: Value) -> Result<(), String> {
        serde_json::to_writer(&mut self.writer, &message).map_err(|e| e.to_string())?;
        self.writer
            .write_all(b"\n")
            .and_then(|()| self.writer.flush())
            .map_err(|e| e.to_string())
    }

    fn request(&mut self, method: &str, params: Value) -> Result<Value, String> {
        let id = self.next_id;
        self.next_id += 1;
        self.send(json!({"jsonrpc":"2.0", "id":id, "method":method, "params":params}))?;
        let mut line = String::new();
        loop {
            line.clear();
            if self
                .reader
                .read_line(&mut line)
                .map_err(|e| e.to_string())?
                == 0
            {
                return Err(format!("sidecar closed before replying to {method}"));
            }
            let mut msg: Value = serde_json::from_str(&line)
                .map_err(|e| format!("invalid JSON-RPC response: {e}"))?;
            if msg["jsonrpc"] != "2.0" {
                return Err("expected JSON-RPC 2.0".into());
            }
            if let Some(method) = msg["method"].as_str() {
                if let Some(server_id) = msg.get("id") {
                    let mut reply = if method == "ping" {
                        json!({"result":{}})
                    } else {
                        json!({"error":{"code":-32601, "message":"Method not found"}})
                    };
                    reply["id"] = server_id.clone();
                    reply["jsonrpc"] = json!("2.0");
                    self.send(reply)?;
                }
                continue;
            }
            if msg["id"].as_u64() != Some(id) {
                return Err(format!("unexpected reply id {}, expected {id}", msg["id"]));
            }
            if let Some(error) = msg.get("error") {
                return Err(format!("{method}: {error}"));
            }
            return msg
                .get_mut("result")
                .map(Value::take)
                .ok_or_else(|| format!("{method}: missing result"));
        }
    }

    fn call(&mut self, name: &str, arguments: Value) -> Result<Value, String> {
        if !self.initialized {
            let handshake = self.request("initialize", json!({
                "protocolVersion":VERSION, "capabilities":{},
                "clientInfo":{"name":env!("CARGO_PKG_NAME"), "version":env!("CARGO_PKG_VERSION")}
            }))?;
            if handshake["protocolVersion"] != VERSION
                || !handshake["capabilities"]["tools"].is_object()
            {
                return Err(format!("incompatible MCP handshake: {handshake}"));
            }
            self.send(json!({"jsonrpc":"2.0", "method":"notifications/initialized"}))?;
            self.initialized = true;
        }
        let result = self.request("tools/call", json!({"name": name, "arguments": arguments}))?;
        if result["isError"] == true {
            return Err(format!("{name}: {}", result["content"]));
        }
        if !result["content"].is_array() && !result["structuredContent"].is_object() {
            return Err(format!("{name}: malformed MCP tool result"));
        }
        Ok(result)
    }

    pub fn generate_diagram_from_code(
        &mut self,
        language: &str,
        source_snippet: &str,
    ) -> Result<(DiagramGraph, String), String> {
        let result = self.call(
            "generate_diagram_from_code",
            json!({ "language":language, "source_snippet":source_snippet }),
        )?;
        generated_diagram(result)
    }

    pub fn generate_erd_from_sql(&mut self, sql_ddl: &str) -> Result<DiagramGraph, String> {
        let result = self.call("generate_erd_from_sql", json!({ "sql_ddl":sql_ddl }))?;
        generated_diagram(result).map(|(graph, _)| graph)
    }

    pub fn export_diagram(
        &mut self,
        graph: &DiagramGraph,
        format: ExportFormat,
        out_path: impl AsRef<Path>,
    ) -> Result<(), String> {
        graph.validate()?;
        let path = out_path
            .as_ref()
            .to_str()
            .ok_or("export path must be UTF-8")?;
        self.call(
            "export_diagram",
            json!({ "graph":graph, "format":format, "out_path":path }),
        )?;
        Ok(())
    }
}

fn generated_diagram(mut result: Value) -> Result<(DiagramGraph, String), String> {
    let mut payload = if let Some(data) = result.get_mut("structuredContent") {
        data.take()
    } else {
        let text = result["content"]
            .as_array()
            .and_then(|items| items.iter().find(|item| item["type"] == "text"))
            .and_then(|item| item["text"].as_str())
            .ok_or("generation result has no text or structured content")?;
        if text.trim_start().starts_with('<') {
            json!({"drawio_xml":text})
        } else {
            serde_json::from_str(text).map_err(|e| format!("invalid generation result: {e}"))?
        }
    };
    let xml = payload
        .get("drawio_xml")
        .map(|v| {
            v.as_str()
                .map(str::to_owned)
                .ok_or("drawio_xml must be a string")
        })
        .transpose()?;
    let graph_data = payload
        .get_mut("graph")
        .map(Value::take)
        .or_else(|| payload.get("nodes").is_some().then_some(payload));
    let graph: Option<DiagramGraph> = graph_data
        .map(serde_json::from_value)
        .transpose()
        .map_err(|e| format!("invalid graph: {e}"))?;
    if let Some(xml) = xml {
        let decoded = from_drawio_xml(&xml)?;
        if graph.as_ref().is_some_and(|g| g != &decoded) {
            return Err("sidecar graph and drawio_xml disagree".into());
        }
        Ok((decoded, xml))
    } else {
        let graph = graph.ok_or("generation result requires graph or drawio_xml")?;
        graph.validate()?;
        let xml = to_drawio_xml(&graph);
        Ok((graph, xml))
    }
}
