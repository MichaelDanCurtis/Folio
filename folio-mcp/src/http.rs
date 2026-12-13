//! Streamable HTTP with one JSON response per request and 202 for notifications.
use crate::{server::Server, tools::SUPPORTED};
use std::{
    collections::HashMap,
    io::{self, BufRead, BufReader, Read, Write},
    net::{IpAddr, Ipv4Addr, SocketAddr, TcpListener, TcpStream},
    sync::Mutex,
    time::Duration,
};

const MAX_HEADERS: usize = 16 * 1024;
const MAX_BODY: usize = 4 * 1024 * 1024;
fn loopback(addr: SocketAddr) -> io::Result<()> {
    if addr.ip() == IpAddr::V4(Ipv4Addr::LOCALHOST) {
        Ok(())
    } else {
        Err(io::Error::new(
            io::ErrorKind::PermissionDenied,
            "HTTP requires 127.0.0.1",
        ))
    }
}
pub fn bind(address: &str) -> io::Result<TcpListener> {
    let address: SocketAddr = address
        .parse()
        .map_err(|_| io::Error::other("expected 127.0.0.1:<port>"))?;
    loopback(address)?;
    TcpListener::bind(address)
}

struct Response(&'static str, String);
impl Response {
    fn send(self, stream: &mut TcpStream, allow: &str) -> io::Result<()> {
        let body = self.1;
        write!(stream, "HTTP/1.1 {}\r\nConnection: close\r\n", self.0)?;
        if !allow.is_empty() {
            write!(stream, "Allow: {allow}\r\n")?;
        }
        if !body.is_empty() {
            write!(stream, "Content-Type: application/json\r\n")?;
        }
        write!(stream, "Content-Length: {}\r\n\r\n{body}", body.len())
    }
}
type Failure = &'static str;
fn line(reader: &mut impl BufRead, remaining: &mut usize) -> Result<String, Failure> {
    let mut data = Vec::new();
    let n = reader
        .take(*remaining as u64)
        .read_until(b'\n', &mut data)
        .map_err(|_| "400 Bad Request")?;
    if !data.ends_with(b"\r\n") {
        return Err("400 Bad Request");
    }
    *remaining -= n;
    data.truncate(n - 2);
    String::from_utf8(data).map_err(|_| "400 Bad Request")
}
fn body(reader: &mut impl BufRead, headers: &HashMap<String, String>) -> Result<String, Failure> {
    let mut bytes = vec![];
    if let Some(encoding) = headers.get("transfer-encoding") {
        if !encoding.eq_ignore_ascii_case("chunked") || headers.contains_key("content-length") {
            return Err("400 Bad Request");
        }
        let mut framing = MAX_HEADERS;
        loop {
            let size = line(reader, &mut framing)?;
            let n = usize::from_str_radix(size.split(';').next().unwrap_or(""), 16)
                .map_err(|_| "400 Bad Request")?;
            if n == 0 {
                while !line(reader, &mut framing)?.is_empty() {}
                break;
            }
            let start = bytes.len();
            if n > MAX_BODY - start {
                return Err("413 Content Too Large");
            }
            bytes.resize(start + n, 0);
            reader
                .read_exact(&mut bytes[start..])
                .map_err(|_| "400 Bad Request")?;
            if !line(reader, &mut framing)?.is_empty() {
                return Err("400 Bad Request");
            }
        }
    } else {
        let n = headers
            .get("content-length")
            .ok_or("411 Length Required")?
            .parse::<usize>()
            .map_err(|_| "400 Bad Request")?;
        if n > MAX_BODY {
            return Err("413 Content Too Large");
        }
        bytes.resize(n, 0);
        reader
            .read_exact(&mut bytes)
            .map_err(|_| "400 Bad Request")?;
    }
    String::from_utf8(bytes).map_err(|_| "400 Bad Request")
}
fn request(
    reader: &mut impl BufRead,
    port: u16,
    state: &Mutex<Server>,
) -> Result<(Response, &'static str), Failure> {
    let mut left = MAX_HEADERS;
    let start = line(reader, &mut left)?;
    let mut parts = start.split(' ');
    let (Some(method), Some(path), Some("HTTP/1.1"), None) =
        (parts.next(), parts.next(), parts.next(), parts.next())
    else {
        return Err("400 Bad Request");
    };
    let mut headers = HashMap::new();
    loop {
        let text = line(reader, &mut left)?;
        if text.is_empty() {
            break;
        }
        let (key, value) = text.split_once(':').ok_or("400 Bad Request")?;
        if key.is_empty()
            || !key.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
            || headers
                .insert(key.to_ascii_lowercase(), value.trim().to_owned())
                .is_some()
        {
            return Err("400 Bad Request");
        }
    }
    let local = |host: &str| {
        ["127.0.0.1", "localhost"].iter().any(|h| {
            host.eq_ignore_ascii_case(&format!("{h}:{port}"))
                || (port == 80 && host.eq_ignore_ascii_case(h))
        })
    };
    if !headers.get("host").is_some_and(|h| local(h))
        || headers
            .get("origin")
            .is_some_and(|o| !o.strip_prefix("http://").is_some_and(local))
    {
        return Err("403 Forbidden");
    }
    match (method, path) {
        ("GET", "/health") => Ok((Response("200 OK", r#"{"status":"ok"}"#.into()), "")),
        ("POST", "/mcp") => {
            if headers
                .get("mcp-protocol-version")
                .is_some_and(|v| !SUPPORTED.contains(&v.as_str()))
            {
                return Err("400 Bad Request");
            }
            if !headers
                .get("content-type")
                .and_then(|v| v.split(';').next())
                .is_some_and(|s| s.trim().eq_ignore_ascii_case("application/json"))
            {
                return Err("415 Unsupported Media Type");
            }
            let text = body(reader, &headers)?;
            let request: serde_json::Value = match serde_json::from_str(&text) {
                Ok(value) => value,
                Err(_) => {
                    return Ok((
                        Response(
                            "400 Bad Request",
                            crate::tools::rpc_error(serde_json::Value::Null, -32700, "Parse error")
                                .to_string(),
                        ),
                        "",
                    ));
                }
            };
            let reply = state
                .lock()
                .map_err(|_| "500 Internal Server Error")?
                .handle(request);
            Ok((
                match reply {
                    Some(reply) if reply["error"]["code"] == -32600 => {
                        Response("400 Bad Request", reply.to_string())
                    }
                    Some(reply) => Response("200 OK", reply.to_string()),
                    None => Response("202 Accepted", String::new()),
                },
                "",
            ))
        }
        (_, "/mcp") => Ok((Response("405 Method Not Allowed", String::new()), "POST")),
        (_, "/health") => Ok((Response("405 Method Not Allowed", String::new()), "GET")),
        _ => Err("404 Not Found"),
    }
}

/// Handle a single HTTP connection. Check the listener address even for supplied sockets.
pub fn serve_connection(mut stream: TcpStream, state: &Mutex<Server>) -> io::Result<()> {
    let addr = stream.local_addr()?;
    loopback(addr)?;
    stream.set_read_timeout(Some(Duration::from_secs(10)))?;
    stream.set_write_timeout(Some(Duration::from_secs(10)))?;
    let (response, allow) = request(&mut BufReader::new(&stream), addr.port(), state)
        .unwrap_or_else(|status| (Response(status, String::new()), ""));
    response.send(&mut stream, allow)
}
pub fn serve(listener: TcpListener, server: Server) -> io::Result<()> {
    loopback(listener.local_addr()?)?;
    let state = Mutex::new(server);
    let worker = || -> io::Result<()> {
        for socket in listener.incoming() {
            let _ = serve_connection(socket?, &state);
        }
        Ok(())
    };
    std::thread::scope(|scope| {
        for _ in 1..4 {
            scope.spawn(worker);
        }
        worker()
    })
}
