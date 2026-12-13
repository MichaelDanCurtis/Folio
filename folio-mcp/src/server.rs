pub use crate::tools::Server;
use serde_json::Value;
use std::io::{self, BufRead, Write};

pub fn process_json_line(server: &mut Server, line: &str) -> Option<String> {
    match serde_json::from_str(line) {
        Ok(request) => server.handle(request),
        Err(_) => Some(crate::tools::rpc_error(Value::Null, -32700, "Parse error")),
    }
    .map(|reply| reply.to_string())
}

pub fn serve_stdio(
    server: &mut Server,
    reader: impl BufRead,
    mut writer: impl Write,
) -> io::Result<()> {
    for line in reader.lines() {
        if let Some(reply) = process_json_line(server, &line?) {
            writeln!(writer, "{reply}")?;
            writer.flush()?;
        }
    }
    Ok(())
}
