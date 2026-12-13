#![forbid(unsafe_code)]
use folio_mcp::{
    http,
    server::{Server, serve_stdio},
};
use std::{io, path::PathBuf, process::ExitCode};

fn run() -> Result<(), String> {
    let mut args = std::env::args().skip(1);
    let mut root = PathBuf::from(".");
    let mut http_addr = None;
    let mut transport_set = false;
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--root" => root = PathBuf::from(args.next().ok_or("--root requires a directory")?),
            "--stdio" | "--http" if !transport_set => {
                transport_set = true;
                if arg == "--http" {
                    http_addr = Some(args.next().ok_or("--http requires 127.0.0.1:<port>")?)
                }
            }
            "--help" | "-h" => {
                println!("folio-mcp [--stdio | --http 127.0.0.1:<port>] [--root <dir>]");
                return Ok(());
            }
            _ => return Err(format!("unknown or conflicting option {arg}")),
        }
    }
    let mut server = Server::new(root)?;
    if let Some(addr) = http_addr {
        let listener = http::bind(&addr).map_err(|e| e.to_string())?;
        eprintln!(
            "Folio MCP listening on {}",
            listener.local_addr().map_err(|e| e.to_string())?
        );
        http::serve(listener, server)
    } else {
        serve_stdio(&mut server, io::stdin().lock(), io::stdout().lock())
    }
    .map_err(|e| e.to_string())
}
fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("folio-mcp: {e}");
            ExitCode::FAILURE
        }
    }
}
