use folio_mcp::{
    http,
    server::{Server, process_json_line},
    zone_guard::ZoneGuard,
};
use serde_json::{Value, json};
use std::{
    fs,
    io::{BufRead, BufReader, Read, Write},
    net::{SocketAddr, TcpStream},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::{
        Mutex,
        atomic::{AtomicU64, Ordering},
    },
};

struct Root(PathBuf);
impl Root {
    fn new() -> Self {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join(format!(
            ".test-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&root).unwrap();
        for dir in ["documents", "artifacts", "inbox", "outbox", "vault"] {
            fs::create_dir_all(root.join("Ember").join(dir)).unwrap();
        }
        Self(root)
    }
    fn server(&self) -> Server {
        Server::new(&self.0).unwrap()
    }
}
impl Drop for Root {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.0).unwrap();
    }
}
fn request(method: &str, params: Value) -> Value {
    json!({"jsonrpc":"2.0","id":"test","method":method,"params":params})
}
fn reply(s: &mut Server, method: &str, params: Value) -> Value {
    s.handle(request(method, params)).unwrap()
}
fn call(s: &mut Server, name: &str, args: Value) -> Value {
    let r = reply(
        s,
        "tools/call",
        json!({"name":format!("folio_{name}"),"arguments":args}),
    );
    assert!(r["error"].is_null(), "{r}");
    r["result"].clone()
}
fn ok(s: &mut Server, name: &str, args: Value) -> Value {
    let r = call(s, name, args);
    assert_eq!(r["isError"], false, "{r}");
    assert_eq!(
        serde_json::from_str::<Value>(r["content"][0]["text"].as_str().unwrap()).unwrap(),
        r["structuredContent"]
    );
    r["structuredContent"].clone()
}
fn status(s: &mut Server) -> Value {
    ok(s, "workspace_status", json!({}))
}

#[test]
fn catalog_has_all_fifteen_typed_schemas() {
    let root = Root::new();
    let mut s = root.server();
    let tools = reply(&mut s, "tools/list", json!({}))["result"]["tools"]
        .as_array()
        .unwrap()
        .clone();
    let expected = [
        "workspace_open",
        "workspace_status",
        "write_patch",
        "write_lens",
        "write_fork",
        "sheet_cells",
        "sheet_fork_layer",
        "sheet_run_notebook",
        "stage_sync",
        "stage_branch_add",
        "dispatch_audit_draft",
        "dispatch_crystallize",
        "draw_from_code",
        "draw_embed",
        "swarm_dispatch",
    ];
    assert_eq!(tools.len(), expected.len());
    for (spec, name) in tools.iter().zip(expected) {
        assert_eq!(spec["name"], format!("folio_{name}"));
        let schema = &spec["inputSchema"];
        assert_eq!(schema["type"], "object");
        assert_eq!(schema["additionalProperties"], false);
        for field in schema["required"].as_array().unwrap() {
            assert!(schema["properties"].get(field.as_str().unwrap()).is_some());
        }
        for field in schema["properties"].as_object().unwrap().values() {
            assert!(field["type"].is_string());
        }
    }
    for args in [
        json!({"cells":[],"expected_revision":0}),
        json!({"cells":[{"address":"A1","value":true}],"expected_revision":0}),
        json!({"cells":[{"address":"A1","value":"2"}]}),
        json!({"cells":[{"address":"A1","value":"2"}],"expected_revision":0,"op":"save"}),
    ] {
        let r = reply(
            &mut s,
            "tools/call",
            json!({"name":"folio_sheet_cells","arguments":args}),
        );
        assert_eq!(r["error"]["code"], -32602);
    }
}
#[test]
fn zone_a_paths_and_forbidden_paths() {
    let root = Root::new();
    let zone = ZoneGuard::new(&root.0).unwrap();
    for dir in ["documents", "artifacts", "inbox", "outbox"] {
        let path = root.0.join("Ember").join(dir).join("new.folio");
        assert_eq!(zone.resolve(&path).unwrap(), path);
        assert_eq!(
            zone.resolve(path.strip_prefix(&root.0).unwrap()).unwrap(),
            path
        );
    }
    assert!(
        zone.resolve("Ember/vault/n.folio")
            .unwrap_err()
            .contains("Zone B")
    );
    for path in [
        "Ember/inbox/../documents/x",
        "../escape",
        "/outside",
        "Ember/documents-other/x",
        "/",
    ] {
        assert!(zone.resolve(path).is_err(), "{path}");
    }
    let mut s = root.server();
    let before = status(&mut s);
    for (name, args) in [
        ("workspace_open", json!({"path":"Ember/vault/x.folio"})),
        (
            "write_patch",
            json!({"path":"Ember/documents/../vault/x","expected_revision":0,"text":"x"}),
        ),
    ] {
        assert_eq!(call(&mut s, name, args)["isError"], true);
    }
    assert_eq!(status(&mut s), before);
}
#[cfg(unix)]
#[test]
fn symlink_escapes_and_dangling_links_are_rejected() {
    use std::os::unix::fs::symlink;
    let root = Root::new();
    let zone = ZoneGuard::new(&root.0).unwrap();
    for (link, target) in [("escape", "../vault"), ("missing", "../vault/not-created")] {
        symlink(target, root.0.join("Ember/inbox").join(link)).unwrap();
        assert!(zone.resolve(format!("Ember/inbox/{link}/file")).is_err());
    }
    fs::remove_dir(root.0.join("Ember/artifacts")).unwrap();
    symlink("vault", root.0.join("Ember/artifacts")).unwrap();
    assert!(zone.resolve("Ember/artifacts/x").is_err());
    symlink("..", root.0.join("Ember/documents/up")).unwrap();
    assert!(zone.resolve("Ember/documents/up/vault/test").is_err());
}
#[test]
fn prose_conflict_undo_redo_and_divergent_history() {
    let root = Root::new();
    let mut s = root.server();
    let initial = status(&mut s)["workspace"]["document"].clone();
    ok(
        &mut s,
        "write_patch",
        json!({"expected_revision":0,"text":"The forecast holds. A second sentence.","paragraph":0}),
    );
    let edited = status(&mut s);
    let stale = call(
        &mut s,
        "write_patch",
        json!({"expected_revision":0,"text":"wrong"}),
    );
    assert_eq!(stale["structuredContent"]["code"], "revision_conflict");
    assert_eq!(status(&mut s), edited);
    assert_eq!(
        ok(&mut s, "write_lens", json!({"audience":"CFO"}))["text"],
        "The forecast holds."
    );
    let fork = ok(
        &mut s,
        "write_fork",
        json!({"expected_revision":1,"paragraph":0,"text":"A different result."}),
    );
    assert_eq!(
        status(&mut s)["workspace"]["truthGraph"]["forks"][fork["fork"].as_str().unwrap()]["alternative"],
        "A different result."
    );
    for rev in [2, 3] {
        ok(
            &mut s,
            "write_patch",
            json!({"expected_revision":rev,"action":"undo"}),
        );
    }
    assert_eq!(status(&mut s)["workspace"]["document"], initial);
    ok(
        &mut s,
        "write_patch",
        json!({"expected_revision":4,"action":"redo"}),
    );
    assert_eq!(
        status(&mut s)["workspace"]["document"],
        edited["workspace"]["document"]
    );
    ok(
        &mut s,
        "write_patch",
        json!({"expected_revision":5,"text":"new head"}),
    );
    assert_eq!(status(&mut s)["canRedo"], false);
}
#[test]
fn ironcalc_notebook_layer_and_atomic_failure() {
    let root = Root::new();
    let mut s = root.server();
    let calc = ok(
        &mut s,
        "sheet_cells",
        json!({"expected_revision":0,"cells":[{"address":"A1","value":"7"},{"address":"A2","value":"8"},{"address":"A3","value":"=SUM(A1:A2)*2"}]}),
    );
    assert_eq!(calc["calculated"]["A3"], 30.0);
    let stale = call(
        &mut s,
        "sheet_cells",
        json!({"expected_revision":0,"cells":[{"address":"A1","value":"1"}]}),
    );
    assert_eq!(stale["structuredContent"]["code"], "revision_conflict");
    let before = status(&mut s);
    let bad = call(
        &mut s,
        "sheet_run_notebook",
        json!({"expected_revision":1,"title":"bad","cells":[{"address":"A1","value":"99"},{"address":"not a cell","value":"0"}]}),
    );
    assert_eq!(bad["isError"], true);
    assert_eq!(status(&mut s), before);
    let layer = ok(&mut s, "sheet_fork_layer", json!({"expected_revision":1}));
    let run = ok(
        &mut s,
        "sheet_run_notebook",
        json!({"expected_revision":2,"title":"scenario","sheet":layer["sheet"],"cells":[{"address":"A2","value":"10"}]}),
    );
    assert_eq!(run["calculated"]["A3"], 34.0);
    assert_eq!(status(&mut s)["calculated"]["sheet-1"]["A3"], 30.0);
    ok(
        &mut s,
        "write_patch",
        json!({"action":"undo","expected_revision":3}),
    );
    let after = status(&mut s);
    assert_eq!(
        after["calculated"][layer["sheet"].as_str().unwrap()]["A3"],
        30.0
    );
    assert!(after["workspace"]["truthGraph"]["notebooks"].is_null());
}
#[test]
fn deck_draft_audit_and_crystallization_use_actual_sheet_data() {
    let root = Root::new();
    let mut s = root.server();
    ok(
        &mut s,
        "sheet_cells",
        json!({"expected_revision":0,"cells":[{"address":"A1","value":"Revenue"},{"address":"B1","value":"=6*7"}]}),
    );
    let audit = ok(
        &mut s,
        "dispatch_audit_draft",
        json!({"draft":"Revenue was $50. Sheet1!B1 = 42. C9 is 7."}),
    );
    assert_eq!(audit["contradictions"].as_array().unwrap().len(), 1);
    assert_eq!(audit["contradictions"][0]["actual"], 42.0);
    assert_eq!(audit["claims"][2]["status"], "unverified");
    let deck = ok(
        &mut s,
        "stage_sync",
        json!({"expected_revision":1,"slide":"kpi","range":"A1:B1"}),
    );
    assert_eq!(deck["data"]["source"]["rows"][0][1], 42.0);
    let branch = ok(
        &mut s,
        "stage_branch_add",
        json!({"expected_revision":2,"slide":"kpi","audience":"CFO","text":"Review revenue."}),
    );
    ok(
        &mut s,
        "sheet_cells",
        json!({"expected_revision":3,"cells":[{"address":"B1","value":"99"}]}),
    );
    let deck = ok(
        &mut s,
        "stage_sync",
        json!({"expected_revision":4,"slide":"kpi","range":"B1"}),
    );
    assert_eq!(deck["data"]["source"]["rows"][0][0], 99.0);
    for (i, target) in ["write", "sheet", "stage"].iter().enumerate() {
        ok(
            &mut s,
            "dispatch_crystallize",
            json!({"expected_revision":5+i,"target":target,"thread":"Thread decision","address":"A3"}),
        );
    }
    let st = status(&mut s);
    let w = &st["workspace"];
    assert_eq!(
        w["truthGraph"]["branches"][branch["branch"].as_str().unwrap()]["slide"],
        "kpi"
    );
    assert_eq!(
        w["truthGraph"]["crystallizations"]
            .as_object()
            .unwrap()
            .len(),
        3
    );
    assert_eq!(st["calculated"]["sheet-1"]["A3"], "Thread decision");
    assert_eq!(
        w["document"]["content"][1]["content"][0]["text"],
        "Thread decision"
    );
}
#[test]
fn generated_diagram_embeds_link_all_three_destinations() {
    let root = Root::new();
    let mut s = root.server();
    let d = ok(
        &mut s,
        "draw_from_code",
        json!({"expected_revision":0,"title":"Model","code":"struct Invoice { client: Client } struct Client {}"}),
    );
    assert_eq!(
        d["graph"]["edges"],
        json!([{"from":"Invoice","to":"Client"}])
    );
    ok(
        &mut s,
        "stage_sync",
        json!({"expected_revision":1,"slide":"overview","range":"A1"}),
    );
    for (i, target) in ["write", "sheet", "stage"].iter().enumerate() {
        ok(
            &mut s,
            "draw_embed",
            json!({"expected_revision":2+i,"diagram":d["diagram"],"target":target,"address":"A1","slide":"overview"}),
        );
    }
    let st = status(&mut s);
    let graph = &st["workspace"]["truthGraph"];
    for link in graph["embeds"].as_object().unwrap().values() {
        assert_eq!(link["diagram"], d["diagram"]);
    }
    assert_eq!(graph["embeds"].as_object().unwrap().len(), 3);
    assert_eq!(
        st["workspace"]["document"]["content"][1]["attrs"]["diagramId"],
        d["diagram"]
    );
    assert_eq!(
        st["calculated"]["sheet-1"]["A1"],
        format!("folio:diagram/{}", d["diagram"].as_str().unwrap())
    );
}
#[test]
fn swarm_preview_is_read_only_and_confirmation_is_revision_guarded() {
    let root = Root::new();
    let mut s = root.server();
    let plan = ok(&mut s, "swarm_dispatch", json!({"task":"review"}));
    assert_eq!(plan["status"], "requires_confirmation");
    assert_eq!(status(&mut s)["canUndo"], false);
    let args = plan["plan"]["arguments"].clone();
    let queued = ok(&mut s, "swarm_dispatch", args.clone());
    assert_eq!(queued["status"], "queued");
    assert_eq!(
        call(&mut s, "swarm_dispatch", args)["structuredContent"]["code"],
        "revision_conflict"
    );
    assert_eq!(
        status(&mut s)["workspace"]["truthGraph"]["swarm"]
            .as_object()
            .unwrap()
            .len(),
        1
    );
}
#[test]
fn zone_a_file_survives_reopen_and_failed_save_preserves_history() {
    let root = Root::new();
    let mut s = root.server();
    let path = "Ember/documents/project.folio";
    let open = ok(&mut s, "workspace_open", json!({"path":path}));
    ok(
        &mut s,
        "write_patch",
        json!({"expected_revision":open["revision"],"path":path,"text":"persisted"}),
    );
    let file = root.0.join(path);
    let original = fs::read(&file).unwrap();
    let mut second = root.server();
    let reopened = ok(&mut second, "workspace_open", json!({"path":path}));
    assert_eq!(
        reopened["workspace"]["document"]["content"][1]["content"][0]["text"],
        "persisted"
    );
    let old = status(&mut s);
    fs::write(&file, b"changed externally").unwrap();
    assert_eq!(
        call(
            &mut s,
            "write_patch",
            json!({"action":"undo","expected_revision":2})
        )["isError"],
        true
    );
    assert_eq!(fs::read(&file).unwrap(), b"changed externally");
    assert_eq!(status(&mut s), old);
    fs::write(&file, original).unwrap();
    ok(
        &mut s,
        "write_patch",
        json!({"action":"undo","expected_revision":2}),
    );
    let saved: Value = serde_json::from_slice(&fs::read(file).unwrap()).unwrap();
    assert_eq!(saved["document"]["content"].as_array().unwrap().len(), 1);
    assert_eq!(saved["revision"], 3);
}

#[test]
fn stdio_json_lines_and_binary_roundtrip() {
    let root = Root::new();
    let mut s = root.server();
    let init=request("initialize",json!({"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"1"}})).to_string();
    let initialized = json!({"jsonrpc":"2.0","method":"notifications/initialized"}).to_string();
    let parsed: Value = serde_json::from_str(&process_json_line(&mut s, &init).unwrap()).unwrap();
    assert_eq!(parsed["result"]["protocolVersion"], "2025-06-18");
    assert!(process_json_line(&mut s, &initialized).is_none());
    assert_eq!(
        serde_json::from_str::<Value>(&process_json_line(&mut s, "{").unwrap()).unwrap()["error"]["code"],
        -32700
    );
    let mut child = Command::new(env!("CARGO_BIN_EXE_folio-mcp"))
        .args(["--root", root.0.to_str().unwrap()])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    writeln!(
        child.stdin.take().unwrap(),
        "{init}\n{initialized}\n{}",
        request("tools/list", json!({}))
    )
    .unwrap();
    let output = child.wait_with_output().unwrap();
    assert!(output.status.success());
    let lines: Vec<Value> = String::from_utf8(output.stdout)
        .unwrap()
        .lines()
        .map(|s| serde_json::from_str(s).unwrap())
        .collect();
    assert_eq!(lines.len(), 2);
    assert_eq!(lines[0], parsed);
    assert_eq!(lines[1]["result"]["tools"].as_array().unwrap().len(), 15);
}

fn exchange(addr: SocketAddr, message: &str) -> (u16, String) {
    let mut stream = TcpStream::connect(addr).unwrap();
    stream.write_all(message.as_bytes()).unwrap();
    let mut raw = String::new();
    stream.read_to_string(&mut raw).unwrap();
    let (head, body) = raw.split_once("\r\n\r\n").unwrap();
    (
        head.split_whitespace().nth(1).unwrap().parse().unwrap(),
        body.into(),
    )
}
fn post(addr: SocketAddr, body: &str) -> (u16, String) {
    exchange(
        addr,
        &format!(
            "POST /mcp HTTP/1.1\r\nHost: {addr}\r\nContent-Type: application/json\r\nAccept: application/json, text/event-stream\r\nContent-Length: {}\r\n\r\n{body}",
            body.len()
        ),
    )
}
#[test]
fn streamable_http_health_rpc_notifications_and_security() {
    let root = Root::new();
    let state = Mutex::new(root.server());
    assert!(http::bind("0.0.0.0:0").is_err());
    assert!(http::bind("127.0.0.2:0").is_err());
    let l = http::bind("127.0.0.1:0").unwrap();
    let addr = l.local_addr().unwrap();
    std::thread::scope(|scope| {
        let (_lifetime, done) = std::sync::mpsc::channel::<()>();
        l.set_nonblocking(true).unwrap();
        scope.spawn(move || {
            while done.try_recv() == Err(std::sync::mpsc::TryRecvError::Empty) {
                match l.accept() {
                    Ok((socket, _)) => http::serve_connection(socket, &state).unwrap(),
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                        std::thread::sleep(std::time::Duration::from_millis(1))
                    }
                    Err(e) => panic!("{e}"),
                }
            }
        });
        let (code, body) = exchange(
            addr,
            &format!("GET /health HTTP/1.1\r\nHost: {addr}\r\n\r\n"),
        );
        assert_eq!(code, 200);
        assert_eq!(
            serde_json::from_str::<Value>(&body).unwrap()["status"],
            "ok"
        );
        let (code, body) = post(addr, &request("tools/list", json!({})).to_string());
        assert_eq!(code, 200);
        assert_eq!(
            serde_json::from_str::<Value>(&body).unwrap()["result"]["tools"]
                .as_array()
                .unwrap()
                .len(),
            15
        );
        assert_eq!(
            post(
                addr,
                r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#
            ),
            (202, String::new())
        );
        assert_eq!(post(addr, "bad").0, 400);
        assert_eq!(
            exchange(addr, &format!("GET /mcp HTTP/1.1\r\nHost: {addr}\r\n\r\n")).0,
            405
        );
        assert_eq!(exchange(addr,&format!("GET /health HTTP/1.1\r\nHost: {addr}\r\nOrigin: https://untrusted.example\r\n\r\n")).0,403);
        assert_eq!(
            exchange(
                addr,
                "GET /health HTTP/1.1\r\nHost: untrusted.example\r\n\r\n"
            )
            .0,
            403
        );
        let msg = request("ping", json!({})).to_string();
        let (code, response) = exchange(
            addr,
            &format!(
                "POST /mcp HTTP/1.1\r\nHost: {addr}\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\n\r\n{:x}\r\n{msg}\r\n0\r\n\r\n",
                msg.len()
            ),
        );
        assert_eq!(code, 200);
        assert_eq!(
            serde_json::from_str::<Value>(&response).unwrap()["result"],
            json!({})
        );
    });
}
#[test]
fn binary_http_serializes_competing_edits() {
    let root = Root::new();
    let mut server = Command::new(env!("CARGO_BIN_EXE_folio-mcp"))
        .args(["--http", "127.0.0.1:0", "--root", root.0.to_str().unwrap()])
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    struct Kill(std::process::Child);
    impl Drop for Kill {
        fn drop(&mut self) {
            let _ = self.0.kill();
            let _ = self.0.wait();
        }
    }
    let stderr = server.stderr.take().unwrap();
    let _server = Kill(server);
    let line = BufReader::new(stderr).lines().next().unwrap().unwrap();
    let addr: SocketAddr = line.split_whitespace().last().unwrap().parse().unwrap();
    let responses: Vec<Value> = std::thread::scope(|scope| {
        (0..2).map(|_|scope.spawn(|| {
        let (code,body)=post(addr,&request("tools/call",json!({"name":"folio_write_patch","arguments":{"text":"once","expected_revision":0}})).to_string());
        assert_eq!(code,200);serde_json::from_str(&body).unwrap()
    })).collect::<Vec<_>>().into_iter().map(|t|t.join().unwrap()).collect()
    });
    assert_eq!(
        responses
            .iter()
            .filter(|r| r["result"]["isError"] == false)
            .count(),
        1
    );
    assert_eq!(
        responses
            .iter()
            .filter(|r| r["result"]["structuredContent"]["code"] == "revision_conflict")
            .count(),
        1
    );
}

#[test]
fn failed_graph_update_rolls_back_an_already_evaluated_notebook() {
    let root = Root::new();
    let mut s = root.server();
    let path = "Ember/inbox/import.folio";
    let mut imported = status(&mut s)["workspace"].clone();
    imported["truthGraph"] = json!({"notebooks":"invalid collection"});
    let bytes = serde_json::to_vec(&imported).unwrap();
    fs::write(root.0.join(path), &bytes).unwrap();
    let before = ok(&mut s, "workspace_open", json!({"path":path}));
    let response = call(
        &mut s,
        "sheet_run_notebook",
        json!({"title":"forecast","cells":[{"address":"A1","value":"=21*2"}],"expected_revision":before["revision"]}),
    );
    assert_eq!(response["isError"], true);
    assert!(
        response["structuredContent"]["message"]
            .as_str()
            .unwrap()
            .contains("notebooks")
    );
    assert_eq!(status(&mut s), before);
    assert_eq!(fs::read(root.0.join(path)).unwrap(), bytes);
}

#[cfg(unix)]
#[test]
fn independent_file_backed_servers_reject_competing_saves() {
    let root = Root::new();
    let path = "Ember/artifacts/nested/shared.folio";
    fs::remove_dir(root.0.join("Ember/artifacts")).unwrap();
    let mut a = root.server();
    let mut b = root.server();
    for s in [&mut a, &mut b] {
        ok(s, "workspace_open", json!({"path":path}));
    }
    let gate = std::sync::Barrier::new(2);
    let results = std::thread::scope(|scope| {
        [&mut a, &mut b]
            .into_iter()
            .enumerate()
            .map(|(i, s)| {
                let gate = &gate;
                scope.spawn(move || {
                    gate.wait();
                    call(
                        s,
                        "write_patch",
                        json!({"text":format!("writer {i}"),"expected_revision":1}),
                    )
                })
            })
            .collect::<Vec<_>>()
            .into_iter()
            .map(|t| t.join().unwrap())
            .collect::<Vec<_>>()
    });
    assert_eq!(results.iter().filter(|r| r["isError"] == false).count(), 1);
    let saved: Value = serde_json::from_slice(&fs::read(root.0.join(path)).unwrap()).unwrap();
    assert_eq!(saved["revision"], 2);
    assert_eq!(saved["document"]["content"].as_array().unwrap().len(), 2);
}
