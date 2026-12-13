//! Interchange for single-page, uncompressed mxfiles. Folio vertex metadata
//! lives on standard draw.io user objects, with native geometry and edge terminals.
use crate::graph::{DiagramEdge, DiagramGraph, DiagramNode};
use quick_xml::Reader;
use quick_xml::escape::escape;
use quick_xml::events::{BytesStart, Event};
use std::collections::HashMap;
use std::fmt::Write;

fn attr(value: &str) -> String {
    escape(value)
        .replace('\t', "&#9;")
        .replace('\n', "&#10;")
        .replace('\r', "&#13;")
}

pub fn to_drawio_xml(graph: &DiagramGraph) -> String {
    let mut xml = format!(
        r#"<mxfile host="folio-omnidraw"><diagram id="page-1" name="{}"><mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/>"#,
        attr(&graph.name)
    );
    for node in &graph.nodes {
        write!(
            xml,
            r#"<object id="{}" label="{}" folioKind="{}""#,
            attr(&node.id),
            attr(&node.label),
            attr(&serde_json::to_string(&node.kind).unwrap())
        )
        .unwrap();
        if let Some(link) = &node.code_link {
            write!(
                xml,
                r#" folioCodeLink="{}""#,
                attr(&serde_json::to_string(link).unwrap())
            )
            .unwrap();
        }
        if let Some(reason) = &node.stale_reason {
            write!(xml, r#" folioStaleReason="{}""#, attr(reason)).unwrap();
        }
        write!(
            xml, r#"><mxCell vertex="1" parent="1" style="{}"><mxGeometry x="{}" y="{}" width="{}" height="{}" as="geometry"/></mxCell></object>"#,
            attr(&node.style), node.x, node.y, node.width, node.height
        ).unwrap();
    }
    for edge in &graph.edges {
        write!(
            xml, r#"<mxCell id="{}" edge="1" parent="1" source="{}" target="{}" value="{}" style="{}"><mxGeometry relative="1" as="geometry"/></mxCell>"#,
            attr(&edge.id), attr(&edge.source), attr(&edge.target), attr(&edge.label), attr(&edge.style)
        ).unwrap();
    }
    xml.push_str("</root></mxGraphModel></diagram></mxfile>");
    xml
}

type Attrs = HashMap<String, String>;

fn attrs(element: &BytesStart<'_>, decoder: quick_xml::encoding::Decoder) -> Result<Attrs, String> {
    element
        .attributes()
        .map(|entry| {
            let a = entry.map_err(|e| e.to_string())?;
            let key = std::str::from_utf8(a.key.as_ref()).map_err(|e| e.to_string())?;
            let value = a
                .decode_and_unescape_value(decoder)
                .map_err(|e| e.to_string())?;
            Ok((key.to_owned(), value.into_owned()))
        })
        .collect()
}

fn required(a: &Attrs, key: &str) -> Result<String, String> {
    a.get(key)
        .filter(|v| !v.is_empty())
        .cloned()
        .ok_or_else(|| format!("missing mxCell {key}"))
}

#[derive(Clone, Copy, PartialEq)]
enum Frame {
    File,
    Page,
    Model,
    Root,
    Object,
    Node,
    Other,
}

fn read_cell(graph: &mut DiagramGraph, cell: &Attrs, object: &Attrs) -> Result<Frame, String> {
    let vertex = cell.get("vertex").is_some_and(|v| v == "1");
    let edge = cell.get("edge").is_some_and(|v| v == "1");
    if !vertex && !edge {
        return Ok(Frame::Other); // root or layer
    }
    if vertex && edge {
        return Err("mxCell cannot be both a vertex and an edge".into());
    }
    let id = object
        .get("id")
        .or(cell.get("id"))
        .filter(|v| !v.is_empty())
        .ok_or("missing mxCell id")?
        .clone();
    let label = object
        .get("label")
        .or(cell.get("value"))
        .cloned()
        .unwrap_or_default();
    let style = cell.get("style").cloned().unwrap_or_default();
    if edge {
        graph.edges.push(DiagramEdge {
            id,
            label,
            style,
            source: required(cell, "source")?,
            target: required(cell, "target")?,
        });
        return Ok(Frame::Other);
    }
    let kind = object
        .get("folioKind")
        .map(|s| serde_json::from_str(s))
        .transpose()
        .map_err(|e| format!("invalid folioKind: {e}"))?
        .unwrap_or_default();
    let code_link = object
        .get("folioCodeLink")
        .map(|s| serde_json::from_str(s))
        .transpose()
        .map_err(|e| format!("invalid folioCodeLink: {e}"))?;
    graph.nodes.push(DiagramNode {
        id,
        label,
        style,
        kind,
        code_link,
        stale_reason: object.get("folioStaleReason").cloned(),
        ..Default::default()
    });
    Ok(Frame::Node)
}

fn geometry(node: &mut DiagramNode, a: Attrs) -> Result<(), String> {
    for (key, field) in [
        ("x", &mut node.x),
        ("y", &mut node.y),
        ("width", &mut node.width),
        ("height", &mut node.height),
    ] {
        if let Some(value) = a.get(key) {
            *field = value
                .parse()
                .map_err(|_| format!("invalid {key} on {}", node.id))?;
            if !field.is_finite() {
                return Err(format!("non-finite {key} on {}", node.id));
            }
        }
    }
    Ok(())
}

pub fn from_drawio_xml(xml: &str) -> Result<DiagramGraph, String> {
    let mut reader = Reader::from_str(xml);
    reader.config_mut().expand_empty_elements = true;
    let mut graph = DiagramGraph::default();
    let mut stack = Vec::new();
    let mut object = Attrs::new();
    let (mut file, mut page, mut root) = (false, false, false);
    loop {
        match reader.read_event().map_err(|e| e.to_string())? {
            Event::Start(e) => {
                let frame = match (stack.last(), e.name().as_ref()) {
                    (None, b"mxfile") if !file => {
                        file = true;
                        Frame::File
                    }
                    (None, _) => return Err("expected one mxfile document".into()),
                    (Some(Frame::File), b"diagram") if !page => {
                        page = true;
                        graph.name = attrs(&e, reader.decoder())?
                            .remove("name")
                            .unwrap_or_default();
                        Frame::Page
                    }
                    (Some(Frame::File), b"diagram") => {
                        return Err("multiple pages are unsupported".into());
                    }
                    (Some(Frame::Page), b"mxGraphModel") => Frame::Model,
                    (Some(Frame::Model), b"root") if !root => {
                        root = true;
                        Frame::Root
                    }
                    (Some(Frame::Model), b"root") => return Err("duplicate graph root".into()),
                    (Some(Frame::Root), b"object" | b"UserObject") => {
                        object = attrs(&e, reader.decoder())?;
                        Frame::Object
                    }
                    (Some(Frame::Root | Frame::Object), b"mxCell") => {
                        read_cell(&mut graph, &attrs(&e, reader.decoder())?, &object)?
                    }
                    (Some(Frame::Node), b"mxGeometry") => {
                        geometry(
                            graph.nodes.last_mut().unwrap(),
                            attrs(&e, reader.decoder())?,
                        )?;
                        Frame::Other
                    }
                    _ => Frame::Other,
                };
                stack.push(frame);
            }
            Event::End(_) => {
                if stack.pop() == Some(Frame::Object) {
                    object.clear();
                }
            }
            Event::Text(t)
                if stack.is_empty() && !t.as_ref().iter().all(u8::is_ascii_whitespace) =>
            {
                return Err("text outside mxfile".into());
            }
            Event::Eof => break,
            _ => {}
        }
    }
    if !root || !stack.is_empty() {
        return Err("expected a complete, uncompressed mxfile diagram".into());
    }
    graph.validate()?;
    Ok(graph)
}
