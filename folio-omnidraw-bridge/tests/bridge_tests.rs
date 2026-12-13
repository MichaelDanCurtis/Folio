#![forbid(unsafe_code)]

use folio_omnidraw_bridge::code_links::{check_stale_links, extract_sql_table_columns, sha256_hex};
use folio_omnidraw_bridge::graph::*;
use folio_omnidraw_bridge::sidecar::SidecarClient;
use folio_omnidraw_bridge::xml_codec::{from_drawio_xml, to_drawio_xml};
use serde_json::{Value, json};
use std::{fs, io::Cursor, path::PathBuf};

fn column(name: &str, ty: &str, pk: bool, fk: bool) -> ErdColumn {
    ErdColumn {
        name: name.into(),
        data_type: ty.into(),
        is_pk: pk,
        is_fk: fk,
    }
}

fn fixture() -> DiagramGraph {
    let table = DiagramNode {
        id: "table".into(),
        label: "layers".into(),
        kind: DiagramNodeKind::DatabaseTable {
            columns: vec![
                column("id", "uuid", true, false),
                column("group", "text", false, true),
            ],
        },
        x: -2.75,
        y: 9.125,
        width: 143.5,
        height: 70.0,
        style: "shape=table;fillColor=#abcdef;".into(),
        code_link: Some(CodeLink {
            source_path: "src/🗂 & db.sql".into(),
            sha256: "abc".into(),
            tracked_columns: vec!["id".into(), "group".into()],
        }),
        stale_reason: Some("column \"peel_z\"\nchanged".into()),
    };
    DiagramGraph {
        name: "Folio & <ERD>".into(),
        nodes: vec![
            DiagramNode {
                id: "api&1".into(),
                label: "<Api> \"A\" & 'B'\n\tδ\r".into(),
                style: "whiteSpace=wrap;html=1;".into(),
                ..Default::default()
            },
            table,
            DiagramNode {
                id: "sidecar".into(),
                kind: DiagramNodeKind::Sidecar,
                ..Default::default()
            },
        ],
        edges: vec![DiagramEdge {
            id: "e<1>".into(),
            source: "api&1".into(),
            target: "table".into(),
            label: "reads & writes".into(),
            style: "edgeStyle=orthogonalEdgeStyle;".into(),
        }],
    }
}

#[test]
fn xml_roundtrip_preserves_all_graph_fields() {
    let graph = fixture();
    let xml = to_drawio_xml(&graph);
    assert!(xml.starts_with(r#"<mxfile host="folio-omnidraw">"#));
    assert!(xml.contains(r#"<mxCell id="0"/><mxCell id="1" parent="0"/>"#));
    assert!(xml.contains(r#"source="api&amp;1" target="table""#));
    assert!(xml.contains(r#"x="-2.75" y="9.125" width="143.5" height="70""#));
    assert_eq!(from_drawio_xml(&xml).unwrap(), graph);
}

#[test]
fn imports_plain_mxcells_and_forward_edge_references() {
    let xml = r#"<mxfile><diagram name="Legacy"><mxGraphModel><root>
      <mxCell id="0"/><mxCell parent="0" id="1"/>
      <mxCell id="ab" edge="1" source="a" target="b" style="dashed=1;"/>
      <mxCell id="a" parent="1" vertex="1" value="A &amp; B"><mxGeometry as="geometry" width="35" height="40"/></mxCell>
      <mxCell id="b" parent="1" vertex="1" value="B"/>
      </root></mxGraphModel></diagram></mxfile>"#;
    let graph = from_drawio_xml(xml).unwrap();
    assert_eq!(graph.nodes.len(), 2);
    assert_eq!(graph.nodes[0].label, "A & B");
    assert_eq!((graph.nodes[0].x, graph.nodes[0].width), (0.0, 35.0));
    assert_eq!(graph.nodes[1].kind, DiagramNodeKind::Service);
    assert_eq!(graph.edges[0].source, "a");
    assert_eq!(graph.edges[0].target, "b");
    assert_eq!(graph.edges[0].style, "dashed=1;");
}

#[test]
fn rejects_unrepresentable_pages_and_broken_xml() {
    let valid = to_drawio_xml(&fixture());
    for invalid in [
        "<mxfile><diagram>compressed payload</diagram></mxfile>".into(),
        valid.replace("</mxfile>", "<diagram name='two'/></mxfile>"),
        valid.replace("</diagram>", ""),
        valid.replace("target=\"table\"", "target=\"missing\""),
        valid.replace("x=\"-2.75\"", "x=\"oops\""),
        valid.replace("id=\"sidecar\"", "id=\"table\""),
        valid.replace("folioKind=\"&quot;Service&quot;\"", "folioKind=\"broken\""),
    ] {
        assert!(from_drawio_xml(&invalid).is_err(), "{invalid}");
    }
}

#[test]
fn parses_inline_and_composite_keys_without_splitting_nested_sql() {
    let ddl = r#"
      -- CREATE TABLE phantom (wrong int);
      CREATE TABLE teams (id UUID PRIMARY KEY);
      /* ignored , ) ; */ create table if not exists app."line items" (
          "owner id" UUID references teams(id),
          sku varchar(32), amount decimal(12, 2) DEFAULT (round(1.2, 1)),
          "PRIMARY" double precision, note text default 'it''s PRIMARY KEY, REFERENCES ; )',
          constraint "pk" primary key ("owner id", sku),
          foreign key (sku, amount) references catalog(sku, price),
          check (amount > 0), unique (sku)
      );
    "#;
    assert_eq!(
        extract_sql_table_columns(ddl),
        vec![
            ("teams".into(), vec![column("id", "UUID", true, false)]),
            (
                "app.line items".into(),
                vec![
                    column("owner id", "UUID", true, true),
                    column("sku", "varchar(32)", true, true),
                    column("amount", "decimal(12, 2)", false, true),
                    column("PRIMARY", "double precision", false, false),
                    column("note", "text", false, false)
                ]
            )
        ]
    );
}

#[test]
fn skips_non_ddl_and_incomplete_tables() {
    assert!(
        extract_sql_table_columns(
            "select 'CREATE TABLE fake (id int)'; CREATE TABLE broken (id int"
        )
        .is_empty()
    );
}

#[test]
fn sha256_matches_known_vector() {
    assert_eq!(
        sha256_hex(b"abc"),
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    );
}

struct TempWorkspace(PathBuf);
impl TempWorkspace {
    fn new(name: &str) -> Self {
        let path = PathBuf::from(env!("CARGO_TARGET_TMPDIR"))
            .join(format!("{name}-{}", std::process::id()));
        fs::create_dir(&path).unwrap();
        Self(path)
    }
}
impl Drop for TempWorkspace {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn tracks_schema_drift_with_an_unchanged_hash_and_clears_restored_links() {
    let workspace = TempWorkspace::new("ddl");
    let path = workspace.0.join("schema.sql");
    let original = "CREATE TABLE layers (id uuid PRIMARY KEY);";
    let changed = "CREATE TABLE layers (id uuid PRIMARY KEY, peel_z integer);";
    fs::write(&path, original).unwrap();
    let mut graph = DiagramGraph {
        nodes: vec![DiagramNode {
            id: "tbl".into(),
            label: "layers".into(),
            kind: DiagramNodeKind::DatabaseTable {
                columns: vec![column("id", "uuid", true, false)],
            },
            code_link: Some(CodeLink {
                source_path: "schema.sql".into(),
                sha256: sha256_hex(original.as_bytes()),
                tracked_columns: vec!["id".into()],
            }),
            ..Default::default()
        }],
        ..Default::default()
    };
    assert!(check_stale_links(&mut graph, &workspace.0).is_empty());
    fs::write(&path, changed).unwrap();
    assert_eq!(check_stale_links(&mut graph, &workspace.0), ["tbl"]);
    assert!(
        graph.nodes[0]
            .stale_reason
            .as_ref()
            .unwrap()
            .contains("added column peel_z")
    );
    graph.nodes[0].code_link.as_mut().unwrap().sha256 = sha256_hex(changed.as_bytes());
    assert_eq!(check_stale_links(&mut graph, &workspace.0), ["tbl"]);
    graph.nodes[0].code_link.as_mut().unwrap().sha256 = sha256_hex(original.as_bytes());
    fs::write(&path, original).unwrap();
    assert!(check_stale_links(&mut graph, &workspace.0).is_empty());
    assert_eq!(graph.nodes[0].stale_reason, None);
    fs::remove_file(path).unwrap();
    assert_eq!(check_stale_links(&mut graph, &workspace.0), ["tbl"]);
    assert!(
        graph.nodes[0]
            .stale_reason
            .as_ref()
            .unwrap()
            .contains("schema.sql")
    );
}

#[test]
fn checks_source_fingerprints_for_non_sql_nodes() {
    let workspace = TempWorkspace::new("code");
    let path = workspace.0.join("service.rs");
    fs::write(&path, "fn v1() {}").unwrap();
    let mut graph = DiagramGraph {
        nodes: vec![DiagramNode {
            id: "api".into(),
            code_link: Some(CodeLink {
                source_path: "service.rs".into(),
                sha256: sha256_hex(b"fn v1() {}"),
                tracked_columns: vec![],
            }),
            ..Default::default()
        }],
        ..Default::default()
    };
    assert!(check_stale_links(&mut graph, &workspace.0).is_empty());
    fs::write(path, "fn v2() {}").unwrap();
    assert_eq!(check_stale_links(&mut graph, &workspace.0), ["api"]);
    assert!(
        graph.nodes[0]
            .stale_reason
            .as_ref()
            .unwrap()
            .contains("hash changed")
    );
}

fn response(id: u64, result: Value) -> Value {
    json!({"jsonrpc":"2.0","id":id,"result":result})
}

fn mock(messages: Vec<Value>) -> Cursor<Vec<u8>> {
    let init = response(
        1,
        json!({"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"fixture","version":"1"}}),
    );
    let mut bytes = Vec::new();
    for message in std::iter::once(init).chain(messages) {
        serde_json::to_writer(&mut bytes, &message).unwrap();
        bytes.push(b'\n');
    }
    Cursor::new(bytes)
}

#[test]
fn stdio_calls_both_generators_and_delegates_all_export_formats() {
    let graph = fixture();
    let xml = to_drawio_xml(&graph);
    let mut replies = vec![
        json!({"jsonrpc":"2.0","method":"notifications/message","params":{"level":"info","data":"generating"}}),
        response(
            2,
            json!({"structuredContent":{"graph":graph}, "content":[]}),
        ),
        response(3, json!({"content":[{"type":"text","text":xml}]})),
    ];
    for id in 4..=7 {
        replies.push(response(id, json!({"content":[]})));
    }
    let mut wire = Vec::new();
    let mut client = SidecarClient::new(mock(replies), &mut wire);
    let snippet = "fn serve() {\n    query();\n}";
    assert_eq!(
        client.generate_diagram_from_code("rust", snippet).unwrap(),
        (graph.clone(), xml)
    );
    let ddl = "CREATE TABLE layers (id uuid);";
    assert_eq!(client.generate_erd_from_sql(ddl).unwrap(), graph);
    let exports = [
        (ExportFormat::Vsdx, "vsdx"),
        (ExportFormat::Pdf, "pdf"),
        (ExportFormat::Svg, "svg"),
        (ExportFormat::DrawioXml, "drawio"),
    ];
    for (format, ext) in exports {
        client
            .export_diagram(&graph, format, format!("map.{ext}"))
            .unwrap();
    }
    let requests: Vec<Value> = std::str::from_utf8(&wire)
        .unwrap()
        .lines()
        .map(|l| serde_json::from_str(l).unwrap())
        .collect();
    assert_eq!(requests.len(), 8);
    assert!(requests.iter().all(|r| r["jsonrpc"] == "2.0"));
    assert_eq!(requests[0]["method"], "initialize");
    assert_eq!(
        requests[1],
        json!({"jsonrpc":"2.0","method":"notifications/initialized"})
    );
    for (i, r) in requests.iter().enumerate().skip(2) {
        assert_eq!(r["id"], i);
        assert_eq!(r["method"], "tools/call");
    }
    assert_eq!(
        requests[2]["params"],
        json!({"name":"generate_diagram_from_code","arguments":{"language":"rust","source_snippet":snippet}})
    );
    assert_eq!(
        requests[3]["params"],
        json!({"name":"generate_erd_from_sql","arguments":{"sql_ddl":ddl}})
    );
    for (i, (_, ext)) in exports.iter().enumerate() {
        assert_eq!(
            requests[4 + i]["params"],
            json!({"name":"export_diagram","arguments":{"graph":graph,"out_path":format!("map.{ext}"),"format":ext}})
        );
    }
}

#[test]
fn propagates_transport_rpc_and_tool_failures() {
    for (replies, reason) in [
        (vec![], "closed"),
        (vec![response(7, json!({}))], "reply id"),
        (
            vec![json!({"jsonrpc":"2.0","id":2,"error":{"code":-32601,"message":"unknown tool"}})],
            "unknown tool",
        ),
        (
            vec![response(
                2,
                json!({"isError":true,"content":[{"type":"text","text":"bad SQL"}]}),
            )],
            "bad SQL",
        ),
        (vec![response(2, json!({}))], "malformed"),
    ] {
        let mut client = SidecarClient::new(mock(replies), Vec::new());
        let error = client.generate_erd_from_sql("").unwrap_err();
        assert!(error.contains(reason), "{error}");
    }
}

#[test]
fn rejects_conflicting_xml_and_graph_in_a_text_result() {
    let graph = fixture();
    let payload = json!({"graph":graph,"drawio_xml":to_drawio_xml(&DiagramGraph::default())});
    let input = mock(vec![response(
        2,
        json!({"content":[{"type":"text","text":payload.to_string()}]}),
    )]);
    assert!(
        SidecarClient::new(input, Vec::new())
            .generate_diagram_from_code("rust", "")
            .unwrap_err()
            .contains("disagree")
    );
}

#[cfg(unix)]
#[test]
fn exchanges_flushed_frames_with_a_duplex_peer() {
    use std::io::{BufRead, BufReader, BufWriter, Write};
    use std::os::unix::net::UnixStream;
    use std::time::Duration;

    fn receive(reader: &mut impl BufRead) -> Value {
        let mut line = String::new();
        reader.read_line(&mut line).unwrap();
        serde_json::from_str(&line).unwrap()
    }

    let (client, mut peer) = UnixStream::pair().unwrap();
    for socket in [&client, &peer] {
        socket
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
    }
    let server = std::thread::spawn(move || {
        let mut reader = BufReader::new(peer.try_clone().unwrap());
        let init = receive(&mut reader);
        assert_eq!(init["method"], "initialize");
        let handshake = response(
            init["id"].as_u64().unwrap(),
            json!({
                "protocolVersion": init["params"]["protocolVersion"], "capabilities": {"tools":{}},
                "serverInfo":{"name":"pipe","version":"1"}
            }),
        );
        writeln!(peer, "{handshake}").unwrap();
        assert_eq!(receive(&mut reader)["method"], "notifications/initialized");
        let call = receive(&mut reader);
        assert_eq!(call["params"]["name"], "generate_erd_from_sql");
        let ping = json!({"jsonrpc":"2.0","method":"ping","id":"peer-ping"});
        writeln!(peer, "{ping}").unwrap();
        assert_eq!(
            receive(&mut reader),
            json!({"jsonrpc":"2.0","id":"peer-ping","result":{}})
        );
        let (table, columns) =
            extract_sql_table_columns(call["params"]["arguments"]["sql_ddl"].as_str().unwrap())
                .remove(0);
        let graph = DiagramGraph {
            name: "ERD".into(),
            nodes: vec![DiagramNode {
                id: "tbl".into(),
                label: table,
                kind: DiagramNodeKind::DatabaseTable { columns },
                ..Default::default()
            }],
            edges: vec![],
        };
        let result = response(
            call["id"].as_u64().unwrap(),
            json!({"content":[{"type":"text","text":serde_json::to_string(&graph).unwrap()}]}),
        );
        writeln!(peer, "{result}").unwrap();
    });
    let mut session = SidecarClient::new(
        BufReader::new(client.try_clone().unwrap()),
        BufWriter::new(client),
    );
    let result = session.generate_erd_from_sql("create table images (id int primary key)");
    server.join().unwrap();
    let node = &result.unwrap().nodes[0];
    assert_eq!(node.label, "images");
    assert_eq!(
        node.kind,
        DiagramNodeKind::DatabaseTable {
            columns: vec![column("id", "int", true, false)]
        }
    );
}
