//! Cross-pillar links are stored alongside the native document and sheets, under truthGraph.
use crate::storage::Engine;
use serde_json::{Value, json};
use std::collections::BTreeSet;

fn sheet<'a>(snapshot: &'a Value, name: Option<&str>) -> Result<&'a str, String> {
    let name = name.unwrap_or("Sheet1");
    let sheets = snapshot["workspace"]["sheets"]
        .as_array()
        .ok_or("missing worksheets")?;
    sheets
        .iter()
        .find(|s| {
            s["id"] == name
                || s["name"]
                    .as_str()
                    .is_some_and(|n| n.eq_ignore_ascii_case(name))
        })
        .or_else(|| {
            sheets
                .iter()
                .find(|s| name.eq_ignore_ascii_case("Sheet1") && s["name"] == "Sheet 1")
        })
        .and_then(|s| s["id"].as_str())
        .ok_or_else(|| format!("unknown worksheet {name}"))
}
fn prose(node: &Value) -> String {
    if let Some(s) = node["text"].as_str() {
        return s.to_owned();
    }
    node["content"]
        .as_array()
        .into_iter()
        .flatten()
        .map(prose)
        .collect()
}
fn blocks(doc: &mut Value) -> Result<&mut Vec<Value>, String> {
    if doc["content"].is_null() {
        doc["content"] = json!([]);
    }
    doc["content"]
        .as_array_mut()
        .ok_or_else(|| "invalid document content".into())
}
fn paragraph(text: &str) -> Value {
    if text.is_empty() {
        json!({"type":"paragraph"})
    } else {
        json!({"type":"paragraph","content":[{"type":"text","text":text}]})
    }
}
fn edit_cells(engine: &Engine, sheet: &str, cells: &Value) -> Result<Value, String> {
    let mut edits = cells.as_array().ok_or("missing cells")?.clone();
    for edit in &mut edits {
        edit["sheetId"] = json!(sheet);
    }
    engine.run(json!({"op":"cells","cells":edits}))
}
fn record(workspace: &mut Value, collection: &str, id: &str, record: Value) -> Result<(), String> {
    let graph = &mut workspace["truthGraph"];
    if graph.is_null() {
        *graph = json!({});
    }
    let graph = graph.as_object_mut().ok_or("invalid Truth Graph")?;
    graph
        .entry(collection)
        .or_insert_with(|| json!({}))
        .as_object_mut()
        .ok_or_else(|| format!("invalid Truth Graph collection {collection}"))?
        .insert(id.into(), record);
    Ok(())
}

pub(crate) fn lens(snapshot: &Value, args: &Value) -> Value {
    let audience = args["audience"]
        .as_str()
        .unwrap_or_default()
        .to_ascii_lowercase();
    let mode = args["mode"].as_str().unwrap_or(match audience.as_str() {
        "technical" | "engineering" | "engineer" => "verbatim",
        "presenter" => "outline",
        _ => "summary",
    });
    let lines: Vec<_> = snapshot["workspace"]["document"]["content"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|p| mode != "outline" || p["type"] == "heading")
        .map(prose)
        .filter(|s| !s.is_empty())
        .map(|s| {
            if mode == "summary" {
                s.split_inclusive(['.', '?', '!'])
                    .next()
                    .unwrap_or("")
                    .to_owned()
            } else {
                s
            }
        })
        .collect();
    json!({"audience":args["audience"],"mode":mode,"text":lines.join("\n")})
}

fn number(token: &str) -> Option<f64> {
    let clean = token
        .trim_start_matches(['=', ':', '$', '('])
        .trim_end_matches([')', ';', '!', '?', ',', '.'])
        .replace(',', "");
    let (digits, scale) = clean
        .strip_suffix('%')
        .map_or((clean.as_str(), 1.0), |d| (d, 0.01));
    digits
        .parse::<f64>()
        .ok()
        .filter(|x| x.is_finite())
        .map(|x| x * scale)
}
pub(crate) fn audit(snapshot: &Value, draft: &str) -> Result<Value, String> {
    let id = sheet(snapshot, None)?;
    let calculated = &snapshot["calculated"][id];
    // Also resolve a row label to its adjacent numeric cell ("Revenue is 42").
    let mut labels = std::collections::BTreeMap::new();
    if let Some(cells) = calculated.as_object() {
        for (addr, value) in cells {
            if let Some(row) = addr
                .strip_prefix('A')
                .filter(|s| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit()))
                && let Some(label) = value.as_str()
            {
                labels.insert(label.to_ascii_lowercase(), format!("B{row}"));
            }
        }
    }
    let spaced = draft.replace(['=', ':'], " = ");
    let words: Vec<_> = spaced.split_whitespace().collect();
    let mut claims = vec![];
    let mut contradictions = vec![];
    for (i, word) in words.iter().enumerate() {
        let token =
            word.trim_matches(|c: char| matches!(c, ',' | '(' | ')' | ';' | '.' | '\'' | '"'));
        let (prefix, cell) = token.rsplit_once('!').unwrap_or(("", token));
        if !prefix.is_empty() && !prefix.eq_ignore_ascii_case("Sheet1") {
            continue;
        }
        let address = cell.to_ascii_uppercase();
        let mut after = i + 1;
        let address = if calculated.get(&address).is_some() || is_address(&address) {
            address
        } else {
            let mut matched = None;
            for (label, addr) in &labels {
                let len = label.split_whitespace().count();
                if len > 0
                    && words
                        .get(i..i + len)
                        .is_some_and(|w| w.join(" ").eq_ignore_ascii_case(label))
                {
                    matched = Some((addr.clone(), i + len));
                    break;
                }
            }
            let Some((addr, next)) = matched else {
                continue;
            };
            after = next;
            addr
        };
        let Some(raw) = words[after..].iter().find(|w| {
            !matches!(
                w.to_ascii_lowercase().as_str(),
                "=" | "is" | "was" | "equals" | "of" | "at" | "$"
            )
        }) else {
            continue;
        };
        let Some(claimed) = number(raw) else { continue };
        let actual = &calculated[&address];
        let status = match actual.as_f64() {
            None => "unverified",
            Some(n) if (n - claimed).abs() <= 1e-10 * n.abs().max(1.0) => "matches",
            Some(_) => "contradiction",
        };
        let claim = json!({"address":address,"claimed":claimed,"actual":actual,"status":status});
        if status == "contradiction" {
            contradictions.push(claim.clone());
        }
        claims.push(claim);
    }
    Ok(json!({"sheet":id,"claims":claims,"contradictions":contradictions}))
}
fn is_address(s: &str) -> bool {
    let n = s.bytes().take_while(u8::is_ascii_uppercase).count();
    n > 0 && n <= 3 && n < s.len() && s[n..].bytes().all(|b| b.is_ascii_digit())
}

fn diagram(code: &str) -> Result<Value, String> {
    let mut declarations = vec![];
    let mut nodes = BTreeSet::new();
    // Tokenize declarations, keeping each declaration's body for reference edges.
    let tokens: Vec<_> = code
        .split(|c: char| !(c.is_alphanumeric() || c == '_'))
        .filter(|s| !s.is_empty())
        .collect();
    for (i, w) in tokens.windows(2).enumerate() {
        let declaration = matches!(
            w[0],
            "struct" | "enum" | "class" | "trait" | "def" | "fn" | "interface" | "function"
        ) || (w[0].eq_ignore_ascii_case("table")
            && i > 0
            && tokens[i - 1].eq_ignore_ascii_case("create"));
        if declaration {
            nodes.insert(w[1]);
            declarations.push((i + 1, w[1]));
        }
    }
    if nodes.is_empty() {
        return Err("no supported code or CREATE TABLE declarations found".into());
    }
    let mut edges = BTreeSet::new();
    for (idx, (start, source)) in declarations.iter().enumerate() {
        let end = declarations
            .get(idx + 1)
            .map_or(tokens.len(), |(n, _)| n - 1);
        for target in tokens.get(start + 1..end).unwrap_or_default() {
            if target != source && nodes.contains(target) {
                edges.insert((source, target));
            }
        }
    }
    Ok(
        json!({"nodes":nodes,"edges":edges.into_iter().map(|(from,to)|json!({"from":from,"to":to})).collect::<Vec<_>>()}),
    )
}

/// Returns the staged native snapshot and the tool-specific result.
pub(crate) fn mutate(
    engine: &Engine,
    snapshot: &Value,
    name: &str,
    a: &Value,
    revision: u64,
) -> Result<(Value, Value), String> {
    let mut w = snapshot["workspace"].clone();
    let id = format!("{name}-{revision}");
    let string = |k: &str| a[k].as_str().ok_or_else(|| format!("missing {k}"));
    let result = match name {
        "write_patch" => {
            let node = paragraph(string("text")?);
            let content = blocks(&mut w["document"])?;
            if let Some(i) = a["paragraph"].as_u64() {
                let target = content
                    .get_mut(usize::try_from(i).map_err(|_| "invalid paragraph index")?)
                    .filter(|p| p["type"] == "paragraph")
                    .ok_or("paragraph index does not refer to a paragraph")?;
                target["content"] = node.get("content").cloned().unwrap_or(json!([]));
            } else {
                content.push(node);
            }
            let snap = engine.run(json!({"op":"document","document":w["document"]}))?;
            return Ok((snap, json!({})));
        }
        "write_fork" => {
            let source = blocks(&mut w["document"])?
                .get(
                    usize::try_from(a["paragraph"].as_u64().unwrap())
                        .map_err(|_| "invalid paragraph index")?,
                )
                .filter(|p| p["type"] == "paragraph")
                .ok_or("source paragraph does not exist")?;
            let fork = json!({"paragraph":a["paragraph"],"original":prose(source),"alternative":a["text"]});
            record(&mut w, "forks", &id, fork)?;
            json!({"fork":id})
        }
        "sheet_cells" | "sheet_run_notebook" => {
            let sheet = sheet(snapshot, a["sheet"].as_str())?;
            let snap = edit_cells(engine, sheet, &a["cells"])?;
            let result = json!({"sheet":sheet,"calculated":snap["calculated"][sheet]});
            if name == "sheet_cells" {
                return Ok((snap, result));
            }
            w = snap["workspace"].clone();
            record(
                &mut w,
                "notebooks",
                &id,
                json!({"title":a["title"],"sheet":sheet,"cells":a["cells"],"result":result}),
            )?;
            json!({"notebook":id,"sheet":sheet,"calculated":result["calculated"]})
        }
        "sheet_fork_layer" => {
            let source = sheet(snapshot, a["sheet"].as_str())?;
            let snap = engine.run(json!({"op":"duplicateSheet","sheetId":source}))?;
            w = snap["workspace"].clone();
            let layer = w["sheets"]
                .as_array()
                .unwrap()
                .iter()
                .find(|s| {
                    !snapshot["workspace"]["sheets"]
                        .as_array()
                        .unwrap()
                        .iter()
                        .any(|old| old["id"] == s["id"])
                })
                .ok_or("core did not create layer")?["id"]
                .clone();
            record(
                &mut w,
                "layers",
                &id,
                json!({"sheet":layer,"source":source}),
            )?;
            json!({"layer":id,"sheet":layer})
        }
        "stage_sync" => {
            let sheet = sheet(snapshot, a["sheet"].as_str())?;
            let key = string("slide")?;
            let range = engine.run(json!({"op":"readRange","sheetId":sheet,"range":a["range"]}))?;
            // Refresh the source without losing associated detours or embeds.
            let mut slide = w["truthGraph"]["slides"]
                .get(key)
                .cloned()
                .unwrap_or(json!({}));
            let obj = slide.as_object_mut().ok_or("invalid slide")?;
            obj.insert("source".into(), range);
            record(&mut w, "slides", key, slide.clone())?;
            json!({"slide":key,"data":slide})
        }
        "stage_branch_add" => {
            let parent = string("slide")?;
            if !w["truthGraph"]["slides"][parent].is_object() {
                return Err("parent slide does not exist".into());
            }
            record(
                &mut w,
                "branches",
                &id,
                json!({"slide":parent,"audience":a["audience"],"text":a["text"]}),
            )?;
            json!({"branch":id,"slide":parent})
        }
        "dispatch_crystallize" | "draw_embed" => {
            let embed = name == "draw_embed";
            let text = if embed {
                let diagram = string("diagram")?;
                if !w["truthGraph"]["diagrams"][diagram].is_object() {
                    return Err("unknown diagram".into());
                }
                format!("folio:diagram/{diagram}")
            } else {
                string("thread")?.to_string()
            };
            let mut link = json!({"target":a["target"]});
            match string("target")? {
                "write" => {
                    let nodes = blocks(&mut w["document"])?;
                    link["paragraph"] = json!(nodes.len());
                    let mut p = paragraph(&text);
                    if embed {
                        p["attrs"]["diagramId"] = a["diagram"].clone();
                    }
                    nodes.push(p);
                    w = engine.run(json!({"op":"document","document":w["document"]}))?["workspace"]
                        .clone();
                }
                "sheet" => {
                    let sheet = sheet(snapshot, None)?;
                    let addr = string("address")?;
                    // Thread content is literal text, including initial formula markers.
                    let value = if text.starts_with('=') {
                        format!("'{text}")
                    } else {
                        text.clone()
                    };
                    w = edit_cells(engine,sheet,&json!([{"address":addr,"value":value}]))?["workspace"].clone();
                    link["sheet"] = json!(sheet);
                    link["address"] = json!(addr);
                }
                "stage" if embed => {
                    let slide = string("slide")?;
                    if !w["truthGraph"]["slides"][slide].is_object() {
                        return Err("unknown slide".into());
                    }
                    link["slide"] = json!(slide);
                }
                "stage" => {
                    record(&mut w, "slides", &id, json!({"text":text}))?;
                    link["slide"] = json!(id);
                }
                _ => return Err("invalid destination".into()),
            }
            if embed {
                link["diagram"] = a["diagram"].clone();
                record(&mut w, "embeds", &id, link.clone())?;
            } else {
                link["thread"] = a["thread"].clone();
                record(&mut w, "crystallizations", &id, link.clone())?;
            }
            json!({"id":id,"link":link})
        }
        "draw_from_code" => {
            let mut graph = diagram(string("code")?)?;
            graph["title"] = a["title"].clone();
            graph["code"] = a["code"].clone();
            record(&mut w, "diagrams", &id, graph.clone())?;
            json!({"diagram":id,"graph":graph})
        }
        "swarm_dispatch" => {
            record(
                &mut w,
                "swarm",
                &id,
                json!({"task":a["task"],"status":"queued","confirmed":true}),
            )?;
            json!({"dispatch":id,"status":"queued","task":a["task"]})
        }
        _ => return Err("unknown mutation".into()),
    };
    Ok((engine.run(json!({"op":"replace","workspace":w}))?, result))
}
