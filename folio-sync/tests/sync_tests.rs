use folio_sync::conflict::{MergeOutcome, SheetCellEdit, WriteParagraphEdit};
use folio_sync::scrub::{assert_sync_safe_path, scrub_secrets};
use folio_sync::transport::{
    DeltaFrame, FuegoRelayTransport, InMemoryRelayTransport, SyncTransport,
};
use folio_sync::vector_clock::{CausalOrder, VectorClock};
use serde_json::json;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::TcpListener;
use std::thread;
use std::time::Duration;

const DARKBOX: &str = "darkbox-inferno";
const CRUCIBLE: &str = "azure-ubuntu-desktop";
const WORKSPACE: &str = "tabs/budget/workspace.folio";

fn tick(previous: &VectorClock, peer: &str) -> VectorClock {
    let mut clock = previous.clone();
    clock.tick(peer);
    clock
}

fn revision(peer: &str, clock: &VectorClock, raw: &str, text: &str) -> DeltaFrame {
    DeltaFrame::new(
        WORKSPACE,
        peer,
        clock.clone(),
        vec![SheetCellEdit {
            sheet_id: "Forecast".into(),
            row: 3,
            col: 2,
            raw: raw.into(),
            display: raw.into(),
            author: peer.into(),
            clock: clock.clone(),
        }],
        vec![WriteParagraphEdit {
            section_id: "Summary".into(),
            text: text.into(),
            author: peer.into(),
            clock: clock.clone(),
        }],
    )
    .unwrap()
}

#[test]
fn vector_clock_orders_sparse_vectors_and_merges_componentwise() {
    let initial = VectorClock::default();
    let local = tick(&initial, DARKBOX);
    let remote = tick(&initial, CRUCIBLE);
    assert_eq!(local.compare(&local), CausalOrder::Equal);
    assert_eq!(initial.compare(&local), CausalOrder::Before);
    assert_eq!(local.compare(&initial), CausalOrder::After);
    assert_eq!(local.compare(&remote), CausalOrder::Concurrent);
    assert_eq!(remote.compare(&local), CausalOrder::Concurrent);
    let mut left = tick(&local, DARKBOX);
    let mut right = remote.clone();
    right.merge(&left);
    left.merge(&remote);
    left.merge(&local);
    assert_eq!(left, right);
    assert_eq!(left.0[DARKBOX], 2);
    assert_eq!(left.0[CRUCIBLE], 1);
    let zero: VectorClock = serde_json::from_value(json!({"unused":0})).unwrap();
    assert_eq!(zero.compare(&initial), CausalOrder::Equal);
}

#[test]
fn asset_allowlist_blocks_zone_b_traversal_and_credential_files() {
    for allowed in [
        "Ember/documents/plan.md",
        "Ember/artifacts/chart.png",
        "Ember/inbox/draft",
        "Ember/outbox/sheet",
        WORKSPACE,
        "budget.folio/assets/graph.svg",
        ".folio/assets/photo.png",
    ] {
        assert!(assert_sync_safe_path(allowed).is_ok(), "{allowed}");
    }
    for denied in [
        "",
        "notes/plan.md",
        "Ember/vault/item",
        "Ember/vault/sealed.folio",
        "Ember/other/workspace.folio",
        "Ember/outbox/../vault/creds",
        "/tmp/book.folio",
        "Ember/documents/%2e%2e/vault/x",
        "Ember/inbox//file",
        "Ember/outbox/a\\b",
        "Ember/inbox/Login.KEYCHAIN-db",
        "book.folio/.env.local",
        "Ember/artifacts/secret.json",
        "Ember/documents/credentials.json",
        "Ember/inbox/key.pem",
        "book.folio/id_ed25519",
        ".git/archive.folio",
        "Ember/inbox/.",
        "Ember/documents/drive:stream",
    ] {
        assert!(assert_sync_safe_path(denied).is_err(), "{denied}");
    }
}

#[test]
fn scrub_removes_nested_oauth_bearer_and_cloudflare_fields() {
    let mut payload = json!({"keep": "unchanged", "nested": [
        {"access_token": "bad1", "REFRESH_TOKEN":"bad2", "title":"public"},
        {"Authorization":"Bearer bad3", "cf-access-client-secret":"bad4"},
        "curl --header 'Authorization: bEaReR bad5'",
        "{\"access_token\":\"bad6\",\"n\":12}",
        {"name":"CF-Access-Client-Secret", "value":"bad7"},
        ["refresh_token","bad8"], "https://example.test/?access_token=bad9",
        "Bearer\tbad10"
    ]});
    assert_eq!(scrub_secrets(&mut payload), 10);
    assert_eq!(payload["keep"], "unchanged");
    assert_eq!(payload["nested"][0], json!({"title":"public"}));
    assert_eq!(payload["nested"][3], r#"{"n":12}"#);
    assert!(!payload.to_string().contains("bad"));
    assert_eq!(scrub_secrets(&mut payload), 0);
}

#[test]
fn concurrent_peers_preserve_both_revisions_and_replay_without_duplicates() {
    let relay = InMemoryRelayTransport::default();
    let base = revision(
        DARKBOX,
        &tick(&VectorClock::default(), DARKBOX),
        "10",
        "Baseline",
    );
    relay.push_frame(&base).unwrap();
    let mut darkbox = MergeOutcome::new(WORKSPACE);
    let mut crucible = MergeOutcome::new(WORKSPACE);
    for state in [&mut darkbox, &mut crucible] {
        for frame in relay.pull_frames_since(WORKSPACE, &state.clock).unwrap() {
            state.apply_frame(&frame).unwrap();
        }
    }
    let local = revision(
        DARKBOX,
        &tick(&darkbox.clock, DARKBOX),
        "11",
        "Hold the forecast.",
    );
    let remote = revision(
        CRUCIBLE,
        &tick(&crucible.clock, CRUCIBLE),
        "14",
        "Raise the forecast.",
    );
    darkbox.apply_frame(&local).unwrap();
    crucible.apply_frame(&remote).unwrap();
    relay.push_frame(&remote).unwrap();
    relay.push_frame(&local).unwrap();
    relay.clone().push_frame(&remote).unwrap();

    for (state, own, peer) in [
        (&mut darkbox, &local, &remote),
        (&mut crucible, &remote, &local),
    ] {
        let unseen = relay.pull_frames_since(WORKSPACE, &state.clock).unwrap();
        assert_eq!(unseen.as_slice(), std::slice::from_ref(peer));
        state.apply_frame(&unseen[0]).unwrap();
        let snapshot = state.clone();
        state.apply_frame(peer).unwrap();
        state.apply_frame(&base).unwrap();
        assert_eq!(*state, snapshot);
        assert_eq!(state.cells[&("Forecast".into(), 3, 2)], own.sheet_edits[0]);
        assert_eq!(state.paragraphs["Summary"], own.write_edits[0]);
        let [layer] = state.sheet_layers.as_slice() else {
            panic!("expected one scenario layer")
        };
        assert_eq!(layer.edit, peer.sheet_edits[0]);
        assert!((1..255).contains(&layer.tint_rgba[3]));
        let [fork] = state.paragraph_forks.as_slice() else {
            panic!("expected one paragraph fork")
        };
        assert_eq!(fork.section_id, peer.write_edits[0].section_id);
        assert_eq!(fork.text, peer.write_edits[0].text);
        assert_eq!(fork.author, peer.write_edits[0].author);
        assert_eq!(fork.clock, peer.write_edits[0].clock);
        assert!(
            relay
                .pull_frames_since(WORKSPACE, &state.clock)
                .unwrap()
                .is_empty()
        );
    }
    assert_eq!(darkbox.clock, crucible.clock);
}

#[test]
fn causally_newer_values_replace_older_ones_and_equal_values_coalesce() {
    let first = revision(
        DARKBOX,
        &tick(&VectorClock::default(), DARKBOX),
        "10",
        "Old",
    );
    let newer = revision(DARKBOX, &tick(&first.clock, DARKBOX), "11", "New");
    let same = revision(CRUCIBLE, &tick(&first.clock, CRUCIBLE), "11", "New");
    let mut state = MergeOutcome::new(WORKSPACE);
    for frame in [&first, &newer, &same, &first] {
        state.apply_frame(frame).unwrap();
    }
    let canonical = &state.cells[&("Forecast".into(), 3, 2)];
    assert_eq!(canonical.raw, "11");
    assert_eq!(canonical.clock, state.clock);
    assert_eq!(state.paragraphs["Summary"].text, "New");
    assert!(state.sheet_layers.is_empty() && state.paragraph_forks.is_empty());
}

#[test]
fn unrelated_cells_and_sections_merge_independently() {
    let peer = revision(
        CRUCIBLE,
        &tick(&VectorClock::default(), CRUCIBLE),
        "2",
        "Two",
    );
    let local = revision(DARKBOX, &tick(&VectorClock::default(), DARKBOX), "1", "One");
    let mut cells = peer.sheet_edits;
    let mut paragraphs = peer.write_edits;
    cells[0].row += 1;
    paragraphs[0].section_id = "Next".into();
    let other = DeltaFrame::new(WORKSPACE, CRUCIBLE, peer.clock, cells, paragraphs).unwrap();
    let mut state = MergeOutcome::new(WORKSPACE);
    state.apply_frame(&local).unwrap();
    state.apply_frame(&other).unwrap();
    assert_eq!((state.cells.len(), state.paragraphs.len()), (2, 2));
    assert!(state.sheet_layers.is_empty() && state.paragraph_forks.is_empty());
}

#[test]
fn integrity_and_workspace_failures_leave_state_and_history_intact() {
    let relay = InMemoryRelayTransport::default();
    let fresh = revision(
        DARKBOX,
        &tick(&VectorClock::default(), DARKBOX),
        "3",
        "Three",
    );
    let mut state = MergeOutcome::new(WORKSPACE);
    relay.push_frame(&fresh).unwrap();
    state.apply_frame(&fresh).unwrap();
    let before = state.clone();

    let different = revision(
        DARKBOX,
        &fresh.clock,
        "4",
        "Different event at the same revision",
    );
    assert!(relay.push_frame(&different).is_err());
    let mut damaged = fresh.clone();
    damaged.write_edits[0].text.push('!');
    assert!(damaged.verify().unwrap_err().contains("checksum"));
    assert!(state.apply_frame(&damaged).is_err());
    assert!(relay.push_frame(&damaged).is_err());
    let foreign =
        DeltaFrame::new("other.folio", DARKBOX, fresh.clock.clone(), vec![], vec![]).unwrap();
    relay.push_frame(&foreign).unwrap();
    assert!(state.apply_frame(&foreign).is_err());
    assert_eq!(state, before);
    assert_eq!(
        relay
            .pull_frames_since(WORKSPACE, &VectorClock::default())
            .unwrap(),
        [fresh]
    );
}

#[test]
fn frame_construction_scrubs_values_and_rejects_unsafe_metadata_or_clocks() {
    let c = tick(&VectorClock::default(), DARKBOX);
    let frame = revision(
        DARKBOX,
        &c,
        "Bearer secret-one",
        "CF-Access-Client-Secret: secret-two",
    );
    frame.verify().unwrap();
    let json = serde_json::to_string(&frame).unwrap();
    assert!(!json.contains("secret-"));
    assert_eq!(frame.sheet_edits[0].display, "[REDACTED]");
    assert!(DeltaFrame::new("Ember/vault/a.folio", DARKBOX, c.clone(), vec![], vec![]).is_err());
    let mut cells = frame.sheet_edits;
    cells[0].author = "Bearer secret-three".into();
    assert!(DeltaFrame::new(WORKSPACE, DARKBOX, c.clone(), cells, vec![]).is_err());
    let mut edits = frame.write_edits;
    edits[0].clock.tick(CRUCIBLE);
    assert!(DeltaFrame::new(WORKSPACE, DARKBOX, c, vec![], edits).is_err());
}

#[test]
fn fuego_round_trip_checks_auth_query_body_and_inbound_integrity() {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let endpoint = format!("http://{}/frames", listener.local_addr().unwrap());
    let transport = FuegoRelayTransport::new(endpoint, "fixture-relay-key").unwrap();
    let clock = tick(&VectorClock::default(), DARKBOX);
    let frame = revision(
        DARKBOX,
        &clock,
        "8",
        "Authorization: Bearer fixture-document-key",
    );
    let expected = frame.clone();
    let server = thread::spawn(move || {
        for step in 0..4 {
            let (mut stream, _) = listener.accept().unwrap();
            stream
                .set_read_timeout(Some(Duration::from_secs(5)))
                .unwrap();
            let mut reader = BufReader::new(&stream);
            let mut line = String::new();
            reader.read_line(&mut line).unwrap();
            if step == 0 {
                assert_eq!(line.trim_end(), "POST /frames HTTP/1.1");
            } else {
                assert!(line.starts_with("GET /frames?"));
                assert!(line.contains("workspace_id=tabs%2Fbudget%2Fworkspace.folio"));
                assert!(line.contains("since=%7B%7D"));
            }
            let mut auth = false;
            let mut length = 0;
            loop {
                line.clear();
                assert_ne!(reader.read_line(&mut line).unwrap(), 0);
                if line == "\r\n" {
                    break;
                }
                let (key, value) = line.split_once(':').unwrap();
                if key.eq_ignore_ascii_case("Authorization") {
                    auth = value.trim() == "Bearer fixture-relay-key";
                }
                if key.eq_ignore_ascii_case("Content-Length") {
                    length = value.trim().parse::<usize>().unwrap();
                }
            }
            assert!(auth);
            let body = match step {
                0 => {
                    let mut body = vec![0; length];
                    reader.read_exact(&mut body).unwrap();
                    let body = String::from_utf8(body).unwrap();
                    assert!(!body.contains("fixture-"));
                    assert_eq!(serde_json::from_str::<DeltaFrame>(&body).unwrap(), expected);
                    String::new()
                }
                1 => json!([expected]).to_string(),
                2 => {
                    let mut corrupt = expected.clone();
                    corrupt.sheet_edits[0].raw.push('0');
                    json!([corrupt]).to_string()
                }
                _ => {
                    let foreign =
                        DeltaFrame::new("other", DARKBOX, expected.clock.clone(), vec![], vec![])
                            .unwrap();
                    json!([foreign]).to_string()
                }
            };
            write!(stream, "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{body}", body.len()).unwrap();
        }
    });
    transport.push_frame(&frame).unwrap();
    let pull = || transport.pull_frames_since(WORKSPACE, &VectorClock::default());
    assert_eq!(pull().unwrap(), [frame]);
    assert!(pull().unwrap_err().contains("checksum"));
    assert!(pull().unwrap_err().contains("workspace"));
    server.join().unwrap();
}

#[test]
fn fuego_validates_endpoint_and_credential_before_sending() {
    for endpoint in [
        "http://relay.example/frames",
        "https://user:key@relay.example/frames",
        "https://relay.example/frames?access_token=key",
        "https://relay.example/frames#fragment",
    ] {
        assert!(FuegoRelayTransport::new(endpoint, "key").is_err());
    }
    assert!(FuegoRelayTransport::new("https://relay.example/frames", "bad\r\nheader").is_err());
    assert!(FuegoRelayTransport::new("https://relay.example/frames", "key").is_ok());
}

#[test]
fn out_of_order_delivery_cannot_skip_an_ancestor_with_unrelated_edits() {
    let relay = InMemoryRelayTransport::default();
    let first = revision(DARKBOX, &tick(&VectorClock::default(), DARKBOX), "1", "One");
    let later = revision(CRUCIBLE, &tick(&first.clock, CRUCIBLE), "2", "Two");
    let mut cells = later.sheet_edits;
    cells[0].row += 1;
    let second = DeltaFrame::new(WORKSPACE, CRUCIBLE, later.clock, cells, vec![]).unwrap();
    let mut state = MergeOutcome::new(WORKSPACE);
    relay.push_frame(&second).unwrap();
    assert!(state.apply_frame(&second).is_err());
    assert_eq!(state, MergeOutcome::new(WORKSPACE));
    relay.push_frame(&first).unwrap();
    let waiting = relay.pull_frames_since(WORKSPACE, &state.clock).unwrap();
    assert_eq!(waiting, [first, second]);
    for frame in waiting {
        state.apply_frame(&frame).unwrap();
    }
    assert_eq!(state.cells.len(), 2);
    assert_eq!(state.paragraphs["Summary"].text, "One");
}
