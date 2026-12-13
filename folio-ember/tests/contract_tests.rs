use folio_ember::client::{
    ChatMessage, ChatResponse, ClientError, ControlMode, FuegoClient, PowerAction, REQUEST_TIMEOUT,
};
use folio_ember::rich_surface::{
    ActionImpact, ApprovalDecision, ApprovalPolicy, Component, RichSurfaceV1, Scalar,
    parse_sse_events,
};
use folio_ember::secrets::{MemorySecretStore, SecretStore};
use folio_ember::voice::{OmniVoiceClient, ProfileMode};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::mpsc;
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

struct Request {
    method: String,
    target: String,
    headers: HashMap<String, String>,
    body: Vec<u8>,
}
impl Request {
    fn read(stream: &TcpStream) -> Self {
        let mut reader = BufReader::new(stream);
        let mut first = String::new();
        reader.read_line(&mut first).unwrap();
        let mut parts = first.split_whitespace();
        let method = parts.next().unwrap().to_owned();
        let target = parts.next().unwrap().to_owned();
        let mut headers = HashMap::new();
        loop {
            let mut line = String::new();
            assert_ne!(reader.read_line(&mut line).unwrap(), 0);
            if line == "\r\n" {
                break;
            }
            let (name, value) = line.split_once(':').unwrap();
            headers.insert(name.to_ascii_lowercase(), value.trim().to_owned());
        }
        let length = headers
            .get("content-length")
            .map(|s| s.parse().unwrap())
            .unwrap_or(0);
        let mut body = vec![0; length];
        reader.read_exact(&mut body).unwrap();
        Self {
            method,
            target,
            headers,
            body,
        }
    }
    fn json(&self) -> Value {
        serde_json::from_slice(&self.body).unwrap()
    }
    fn route(&self, method: &str, path: &str) {
        assert_eq!(self.method, method);
        assert_eq!(self.target, path);
    }
}

fn server(handler: impl FnOnce(Request, TcpStream) + Send + 'static) -> (String, JoinHandle<()>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let worker = thread::spawn(move || {
        let (stream, _) = listener.accept().unwrap();
        stream
            .set_read_timeout(Some(Duration::from_secs(20)))
            .unwrap();
        handler(Request::read(&stream), stream);
    });
    (base, worker)
}

fn reply(mut stream: TcpStream, value: Value) {
    let body = value.to_string();
    write!(stream, "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}", body.len(), body).unwrap();
}

fn fuego(handler: impl FnOnce(Request) -> Value + Send + 'static) -> (FuegoClient, JoinHandle<()>) {
    let (base, worker) = server(move |req, stream| {
        assert_eq!(req.headers["authorization"], "Bearer local-fixture");
        assert_eq!(req.headers["cf-access-client-id"], "fixture-id");
        assert_eq!(req.headers["cf-access-client-secret"], "fixture-secret");
        reply(stream, handler(req));
    });
    (
        FuegoClient::with_base_url(&base, "local-fixture")
            .unwrap()
            .with_cloudflare_access("fixture-id", "fixture-secret")
            .unwrap(),
        worker,
    )
}

fn card() -> Value {
    json!({
        "protocol":"fuego.rich-surface.v1","catalog":{"id":"fuego.fixed","version":1},
        "surfaceId":"ember-cloud-computers","revision":1,"title":"Crucible","root":"root",
        "components":[{"id":"root","type":"stack","children":["count","power"]},
            {"id":"count","type":"key_value","label":"Computers","dataKey":"computers_count"},
            {"id":"power","type":"action","actionId":"toggle_vm_power"}],
        "actions":[{"id":"toggle_vm_power","label":"Start Crucible","capability":"computer.power",
            "impact":"read_only","approved":true,"params":{"computer_id":"crucible","action":"start"}}],
        "data":{"computers_count":1}, "fallback":{"text":"One computer"}
    })
}
fn computer() -> Value {
    json!({"id":"crucible","name":"Crucible","status":"stopped","controlMode":"human_control","controlEpoch":17})
}

#[test]
fn briefing_headers_and_typed_card_metrics() {
    let (client, worker) = fuego(|req| {
        req.route("GET", "/api/v1/ember/briefing");
        json!({"summary":"One VM","counts":{"computers":1},"richSurfaces":[card()]})
    });
    let result = client.get_briefing().unwrap();
    assert_eq!(result.summary, "One VM");
    assert_eq!(result.counts["computers"], 1);
    let card = result.rich_surfaces[0].card();
    let Component::KeyValue(metric) = &card.components[1].content else {
        panic!("missing metric")
    };
    assert_eq!(metric.label, "Computers");
    assert_eq!(card.data[&metric.data_key], Scalar::Number(1.into()));
    assert_eq!(card.actions[0].impact(), Some(ActionImpact::VmPower));
    worker.join().unwrap();
}

#[test]
fn chat_posts_message_and_workspace_and_reads_json() {
    let (client, worker) = fuego(|req| {
        req.route("POST", "/api/v1/ember/chat");
        assert_eq!(req.headers["content-type"], "application/json");
        assert_eq!(
            req.json(),
            json!({"message":"Summarize","workspaceId":"folio-7"})
        );
        json!({"message":{"role":"assistant","text":"Ready"},"richSurfaces":[card()]})
    });
    let ChatResponse::Json(chat) = client.send_chat("Summarize", "folio-7").unwrap() else {
        panic!("expected JSON")
    };
    assert!(matches!(chat.message, Some(ChatMessage::Message { text, .. }) if text == "Ready"));
    assert_eq!(
        chat.rich_surfaces[0].card().surface_id,
        "ember-cloud-computers"
    );
    worker.join().unwrap();
}

#[test]
fn chat_accepts_direct_surface_and_rejects_invalid_embedded_protocol() {
    let (client, worker) = fuego(|_| card());
    let ChatResponse::Json(chat) = client.send_chat("status", "w").unwrap() else {
        panic!("expected card")
    };
    assert_eq!(chat.rich_surfaces.len(), 1);
    worker.join().unwrap();
    let (client, worker) = fuego(|_| {
        let mut bad = card();
        bad["protocol"] = json!("fuego.rich-surface.v2");
        json!({"message":"status","richSurfaces":[bad]})
    });
    assert!(matches!(
        client.send_chat("status", "w"),
        Err(ClientError::Response(_))
    ));
    worker.join().unwrap();
}

#[test]
fn sse_stream_delivers_before_server_finishes() {
    let (tx, rx) = mpsc::channel();
    let (base, worker) = server(move |req, mut stream| {
        req.route("POST", "/api/v1/ember/chat");
        assert_eq!(req.headers["authorization"], "Bearer test");
        assert!(req.headers["accept"].contains("text/event-stream"));
        assert!(!req.headers.contains_key("cf-access-client-id"));
        write!(stream, "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nConnection: close\r\n\r\nevent: delta\ndata: first\n\n").unwrap();
        stream.flush().unwrap();
        rx.recv_timeout(Duration::from_secs(5)).unwrap();
        write!(stream, "event: surface\ndata: {}\n\n", card()).unwrap();
    });
    let client = FuegoClient::with_base_url(&base, "test").unwrap();
    let ChatResponse::Stream(mut stream) = client.send_chat("stream", "w").unwrap() else {
        panic!("expected SSE")
    };
    let event = stream.next().unwrap().unwrap();
    assert_eq!(
        (event.event.as_str(), event.data.as_str()),
        ("delta", "first")
    );
    tx.send(()).unwrap();
    let event = stream.next().unwrap().unwrap();
    assert_eq!(event.event, "surface");
    assert_eq!(
        event.parse_surface().unwrap().card().title.as_deref(),
        Some("Crucible")
    );
    assert!(stream.next().is_none());
    worker.join().unwrap();
}

#[test]
fn sse_framing_handles_line_endings_multiline_empty_data_ids_and_heartbeats() {
    let raw = "\u{feff}: ping\r\nid: 7\r\nevent: unused\r\n\r\nevent: delta\rdata: one\rdata:  two\r\r: heartbeat\n\ndata:\n\nid: a\0b\ndata: tail\n\ndata: truncated\n";
    let events = parse_sse_events(raw);
    assert_eq!(events.len(), 3);
    assert_eq!(events[0].event, "delta");
    assert_eq!(events[0].data, "one\n two");
    assert_eq!(events[1].event, "message");
    assert_eq!(events[1].data, "");
    assert_eq!(events[2].data, "tail");
    assert!(events.iter().all(|e| e.id.as_deref() == Some("7")));
}

#[test]
fn surface_rejects_unknown_catalogs_cycles_orphans_and_dangling_references() {
    for (pointer, value) in [
        ("/catalog/version", json!(2)),
        ("/protocol", json!("wrong")),
        ("/revision", json!(0)),
        ("/components/0/children/0", json!("root")),
        ("/components/0/children", json!(["count"])),
        ("/components/0/children/1", json!("missing")),
        ("/components/1/id", json!("root")),
        ("/components/1/dataKey", json!("unknown")),
        ("/components/2/actionId", json!("unknown")),
        ("/components/2/type", json!("script")),
    ] {
        let mut invalid = card();
        *invalid.pointer_mut(pointer).unwrap() = value;
        assert!(
            RichSurfaceV1::parse(&invalid.to_string()).is_err(),
            "{pointer}"
        );
    }
}

#[test]
fn confirmation_is_per_invocation_and_ignores_wire_approval() {
    use ActionImpact::*;
    use ApprovalDecision::*;
    for (capability, impact) in [
        ("computer.power", VmPower),
        ("email.send", ExternalSend),
        ("swarm.dispatch", PaidSwarm),
    ] {
        let mut wire = card();
        wire["actions"][0]["capability"] = json!(capability);
        let surface = RichSurfaceV1::parse(&wire.to_string()).unwrap();
        assert_eq!(surface.card().actions[0].impact(), Some(impact));
        assert_eq!(ApprovalPolicy::decide(impact, false), RequiresConfirmation);
        assert_eq!(ApprovalPolicy::decide(impact, true), Allowed);
        assert_eq!(ApprovalPolicy::decide(impact, false), RequiresConfirmation);
    }
    for impact in [ReadOnly, LocalMutation] {
        assert_eq!(ApprovalPolicy::decide(impact, false), Allowed);
    }
}

#[test]
fn computer_control_fields_and_power_gate_before_any_http() {
    let (client, worker) = fuego(|req| {
        req.route("GET", "/api/v1/computers");
        json!({"computers":[computer()]})
    });
    let machines = client.list_computers().unwrap();
    assert!(matches!(
        machines[0].control_mode,
        ControlMode::HumanControl
    ));
    assert_eq!(machines[0].control_epoch, 17);
    worker.join().unwrap();
    let (client, worker) = fuego(|req| {
        req.route("POST", "/api/v1/computers/crucible/power");
        assert_eq!(req.json(), json!({"action":"start"}));
        json!({"ok":true, "computer":computer(),"power":{"state":"starting"}})
    });
    for action in [PowerAction::Start, PowerAction::Deallocate] {
        assert!(matches!(
            client.power_computer("crucible", action, false),
            Err(ClientError::RequiresConfirmation(ActionImpact::VmPower))
        ));
    }
    assert!(matches!(
        client.power_computer("../other", PowerAction::Start, true),
        Err(ClientError::InvalidInput(_))
    ));
    assert_eq!(
        client
            .power_computer("crucible", PowerAction::Start, true)
            .unwrap()
            .power
            .state,
        "starting"
    );
    worker.join().unwrap();
}

#[test]
fn recall_encodes_query_and_remember_preserves_content() {
    let (client, worker) = fuego(|req| {
        req.route("GET", "/api/v1/memory?q=cost+%26+scope%3F");
        json!({"memories":[{"id":"m1","kind":"decision","content":"Use blue"}]})
    });
    assert_eq!(
        client.recall_memory("cost & scope?").unwrap()[0].content,
        "Use blue"
    );
    worker.join().unwrap();
    let (client, worker) = fuego(|req| {
        req.route("POST", "/api/v1/memory");
        assert_eq!(
            req.json(),
            json!({"kind":"decision","title":"Use blue","content":"Use blue\nFor Folio"})
        );
        json!({"memory":{"id":"m2","kind":"decision","content":"Use blue\nFor Folio"}})
    });
    assert_eq!(
        client
            .remember("decision", "Use blue\nFor Folio")
            .unwrap()
            .id,
        "m2"
    );
    worker.join().unwrap();
}

#[test]
fn lists_attention_and_workflows() {
    let (client, worker) = fuego(|req| {
        req.route("GET", "/api/v1/attention");
        json!({"items":[{"id":"gate","title":"Pick a color","status":"open"}]})
    });
    assert_eq!(client.list_attention().unwrap()[0].title, "Pick a color");
    worker.join().unwrap();
    let (client, worker) = fuego(|req| {
        req.route("GET", "/api/v1/workflows");
        json!({"workflows":[{"id":"flow","name":"Briefing","version":2}]})
    });
    assert_eq!(client.list_workflows().unwrap()[0].version, Some(2));
    worker.join().unwrap();
}

#[test]
fn authenticated_redirect_never_reaches_second_origin() {
    let dest = TcpListener::bind("127.0.0.1:0").unwrap();
    let addr = dest.local_addr().unwrap();
    let (base, worker) = server(move |req, mut stream| {
        assert_eq!(req.headers["authorization"], "Bearer original-token");
        assert_eq!(req.headers["cf-access-client-secret"], "only-here");
        write!(stream, "HTTP/1.1 307 Temporary Redirect\r\nLocation: http://{addr}/capture\r\nContent-Length: 0\r\n\r\n").unwrap();
    });
    let client = FuegoClient::with_base_url(&base, "original-token")
        .unwrap()
        .with_cloudflare_access("original-id", "only-here")
        .unwrap();
    assert!(matches!(
        client.send_chat("hello", "w"),
        Err(ClientError::Http(307))
    ));
    dest.set_nonblocking(true).unwrap();
    assert_eq!(
        dest.accept().unwrap_err().kind(),
        std::io::ErrorKind::WouldBlock
    );
    worker.join().unwrap();
}

#[test]
fn stalled_body_expires_at_the_fifteen_second_request_deadline() {
    let (base, worker) = server(|_, mut stream| {
        stream
            .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n{")
            .unwrap();
        let mut buf = [0; 1];
        // Hold the response open until the client times out and closes it.
        assert_eq!(stream.read(&mut buf).unwrap(), 0);
    });
    let client = FuegoClient::with_base_url(&base, "local").unwrap();
    assert_eq!(REQUEST_TIMEOUT, Duration::from_secs(15));
    let start = Instant::now();
    assert!(matches!(
        client.get_briefing(),
        Err(ClientError::Response(std::io::ErrorKind::TimedOut))
    ));
    assert!((Duration::from_secs(14)..Duration::from_secs(19)).contains(&start.elapsed()));
    worker.join().unwrap();
}

#[test]
fn rejects_insecure_origins_and_invalid_header_credentials() {
    for url in [
        "http://example.org",
        "http://127.0.0.1@example.org",
        "https://user:password@host/",
        "https://example.org/?token=x",
    ] {
        assert!(FuegoClient::with_base_url(url, "test").is_err());
    }
    assert!(FuegoClient::new("token\r\nX-Injected: 1").is_err());
    assert!(
        FuegoClient::new("valid")
            .unwrap()
            .with_cloudflare_access("id", "bad\n")
            .is_err()
    );
}

#[test]
fn memory_secret_store_shares_clones_and_preserves_exact_values() {
    let store = MemorySecretStore::default();
    assert_eq!(store.load_secret("bearer").unwrap(), None);
    store.save_secret("bearer", "first").unwrap();
    store.save_secret("cf.secret", "different").unwrap();
    let shared = store.clone();
    thread::spawn(move || shared.save_secret("bearer", " 🔐\n "))
        .join()
        .unwrap()
        .unwrap();
    assert_eq!(
        store.load_secret("bearer").unwrap().as_deref(),
        Some(" 🔐\n ")
    );
    store.delete_secret("bearer").unwrap();
    store.delete_secret("bearer").unwrap();
    assert_eq!(store.load_secret("bearer").unwrap(), None);
    assert_eq!(
        store.load_secret("cf.secret").unwrap().as_deref(),
        Some("different")
    );
}

fn voice_profile(mode: &str) -> Value {
    json!({"profileId":"folio","mode":mode,"effective":{"style":"concise"},
        "defaults":{"style":"neutral"},"override":null,"profiles":["default","folio"],"updatedAt":null})
}
#[test]
fn omnivoice_reads_and_patches_only_folio_profile() {
    let (base, worker) = server(|req, stream| {
        req.route("GET", "/api/settings?profile=folio");
        assert_eq!(req.headers["x-omnispeak-engine-token"], "engine-only");
        assert!(!req.headers.contains_key("authorization"));
        reply(stream, voice_profile("shared"));
    });
    let voice = OmniVoiceClient::with_base_url(&base)
        .unwrap()
        .with_engine_token("engine-only")
        .unwrap();
    assert_eq!(voice.get_settings().unwrap().mode, ProfileMode::Shared);
    worker.join().unwrap();
    let patch = json!({"style":null,"service_mode":{"enabled":true}});
    let expected = patch.clone();
    let (base, worker) = server(move |req, stream| {
        req.route("PATCH", "/api/settings?profile=folio");
        assert_eq!(req.json(), expected);
        let mut profile = voice_profile("custom");
        profile["override"] = json!({"service_mode":{"enabled":true}});
        reply(stream, profile);
    });
    let voice = OmniVoiceClient::with_base_url(&base).unwrap();
    let profile = voice.update_settings(patch.as_object().unwrap()).unwrap();
    assert_eq!(profile.profile_id, "folio");
    assert_eq!(profile.overrides.unwrap()["service_mode"]["enabled"], true);
    worker.join().unwrap();
}
