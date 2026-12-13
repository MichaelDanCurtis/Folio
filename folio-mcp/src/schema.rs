use serde_json::{Value, json};

fn text(description: &str) -> Value {
    json!({"type":"string","minLength":1,"description":description})
}
fn object(properties: Value, required: &[&str]) -> Value {
    json!({"type":"object","properties":properties,"required":required,"additionalProperties":false})
}
fn choice(values: &[&str]) -> Value {
    json!({"type":"string","enum":values})
}
fn edits() -> Value {
    json!({"type":"array","minItems":1,"maxItems":2000,"items":object(json!({
        "address":text("A1-style cell address"),"value":{"type":"string","description":"Literal text, number, or an IronCalc formula beginning with =."}
    }), &["address","value"])})
}
fn require_if(key: &str, equals: &str, required: &str, default_case: bool) -> Value {
    let mut condition = json!({"properties":{(key):{"const":equals}}});
    if !default_case {
        condition["required"] = json!([key]);
    }
    json!({"if":condition,"then":{"required":[required]}})
}

pub(crate) fn catalog() -> &'static Vec<Value> {
    static TOOLS: std::sync::OnceLock<Vec<Value>> = std::sync::OnceLock::new();
    TOOLS.get_or_init(build_catalog)
}
fn build_catalog() -> Vec<Value> {
    let path = text(
        "Absolute or root-relative .folio file in Ember/documents, artifacts, inbox, or outbox.",
    );
    let sheet = text("Sheet id or name. Defaults to Sheet1.");
    let index = json!({"type":"integer","minimum":0,"description":"Zero-based index in the document's top-level content."});
    let rev = json!({"type":"integer","minimum":0,"description":"Current workspace revision from folio_workspace_status."});
    let mut out = vec![];
    let mut add = |name: &str, desc: &str, props: Value, req: &[&str], guarded: bool| {
        let mut schema = object(props, req);
        if guarded {
            schema["properties"]["expected_revision"] = rev.clone();
            schema["required"]
                .as_array_mut()
                .unwrap()
                .push(json!("expected_revision"));
        }
        let conditions = match name {
            "write_patch" => vec![require_if("action", "edit", "text", true)],
            "dispatch_crystallize" => vec![require_if("target", "sheet", "address", false)],
            "draw_embed" => vec![
                require_if("target", "sheet", "address", false),
                require_if("target", "stage", "slide", false),
            ],
            _ => vec![],
        };
        if !conditions.is_empty() {
            schema["allOf"] = json!(conditions);
        }
        out.push(json!({"name":format!("folio_{name}"),"description":desc,"inputSchema":schema}));
    };
    add(
        "workspace_open",
        "Open a Zone A .folio file or create one if missing. Omit path for a blank in-memory workspace. Edits autosave.",
        json!({"path":path,"expected_revision":rev}),
        &[],
        false,
    );
    add(
        "workspace_status",
        "Read the active workspace, calculated values, graph records, revision and history availability.",
        json!({}),
        &[],
        false,
    );
    add(
        "write_patch",
        "Append a paragraph or replace a paragraph by index. Use action undo or redo for workspace-wide history.",
        json!({"path":path,"paragraph":index,"text":{"type":"string"},"action":choice(&["edit","undo","redo"])}),
        &[],
        true,
    );
    add(
        "write_lens",
        "Preview the document for a named audience. Summary returns the first sentence of each paragraph, outline returns headings, and verbatim preserves all prose.",
        json!({"audience":text("Intended reader"),"mode":choice(&["summary","outline","verbatim"])}),
        &["audience"],
        false,
    );
    add(
        "write_fork",
        "Preserve a counterfactual paragraph alongside its source in the Truth Graph.",
        json!({"paragraph":index,"text":text("Counterfactual prose")}),
        &["paragraph", "text"],
        true,
    );
    add(
        "sheet_cells",
        "Apply one atomic batch of edits and return IronCalc results.",
        json!({"sheet":sheet,"cells":edits()}),
        &["cells"],
        true,
    );
    add(
        "sheet_fork_layer",
        "Duplicate the source worksheet as an independently editable scenario layer.",
        json!({"sheet":sheet}),
        &[],
        true,
    );
    add(
        "sheet_run_notebook",
        "Evaluate an IronCalc formula notebook on a worksheet and commit its cells and run record together.",
        json!({"sheet":sheet,"title":text("Notebook title"),"cells":edits()}),
        &["title", "cells"],
        true,
    );
    add(
        "stage_sync",
        "Create or refresh a KPI slide from a live worksheet range.",
        json!({"slide":text("Stable slide key"),"sheet":sheet,"range":text("A1-style cell or rectangular range")}),
        &["slide", "range"],
        true,
    );
    add(
        "stage_branch_add",
        "Add an audience-specific detour to an existing slide.",
        json!({"slide":text("Parent slide key"),"audience":text("Branch audience"),"text":text("Detour slide content")}),
        &["slide", "audience", "text"],
        true,
    );
    add(
        "dispatch_audit_draft",
        "Check numeric claims such as 'B2 = 450' or 'Sheet1!B2 is 450' against calculated Sheet1 cells.",
        json!({"draft":text("Draft containing cell-referenced numeric claims")}),
        &["draft"],
        false,
    );
    add(
        "dispatch_crystallize",
        "Turn a thread into a linked document paragraph, worksheet cell, or deck slide.",
        json!({"thread":text("Thread text"),"target":choice(&["write","sheet","stage"]),"address":text("Destination on Sheet1, required for sheet")}),
        &["thread", "target"],
        true,
    );
    add(
        "draw_from_code",
        "Extract a diagram of code declarations or SQL tables and their references from inline source.",
        json!({"code":text("Inline source containing declarations"),"title":text("Diagram title")}),
        &["code", "title"],
        true,
    );
    add(
        "draw_embed",
        "Embed an existing diagram by live graph id in a document, worksheet, or slide.",
        json!({"diagram":text("Graph id from draw_from_code"),"target":choice(&["write","sheet","stage"]),"address":text("Destination on Sheet1, required for sheet"),"slide":text("Existing slide, required for stage")}),
        &["diagram", "target"],
        true,
    );
    add(
        "swarm_dispatch",
        "Preview a swarm plan. Set confirmed to enqueue it for an external swarm runner. Reuse the preview revision to reject stale confirmations.",
        json!({"task":text("Swarm objective"),"confirmed":{"type":"boolean"},"expected_revision":rev}),
        &["task"],
        false,
    );
    out
}

// Validate the small JSON Schema vocabulary used by this catalog at the RPC boundary.
pub(crate) fn validate(s: &Value, v: &Value, field: &str) -> Result<(), String> {
    let invalid = || format!("invalid {field}: expected {}", s["type"]);
    match s["type"].as_str() {
        Some("object") => {
            let obj = v.as_object().ok_or_else(invalid)?;
            let mut required = s["required"].as_array().unwrap().clone();
            for rule in s["allOf"].as_array().into_iter().flatten() {
                let condition = &rule["if"];
                let applies =
                    condition["properties"]
                        .as_object()
                        .unwrap()
                        .iter()
                        .all(|(k, spec)| {
                            obj.get(k).map_or(condition.get("required").is_none(), |v| {
                                v == &spec["const"]
                            })
                        });
                if applies {
                    required.extend_from_slice(rule["then"]["required"].as_array().unwrap());
                }
            }
            for key in required {
                if !obj.contains_key(key.as_str().unwrap()) {
                    return Err(format!("missing {}", key.as_str().unwrap()));
                }
            }
            for (k, val) in obj {
                validate(
                    s["properties"]
                        .get(k)
                        .ok_or_else(|| format!("unknown argument {field}.{k}"))?,
                    val,
                    k,
                )?;
            }
        }
        Some("array") => {
            let arr = v
                .as_array()
                .filter(|a| (1..=2000).contains(&a.len()))
                .ok_or_else(invalid)?;
            for item in arr {
                validate(&s["items"], item, field)?;
            }
        }
        Some("integer") if v.as_u64().is_some() => (),
        Some("boolean") if v.is_boolean() => (),
        Some("string")
            if v.as_str()
                .is_some_and(|s1| s["minLength"].is_null() || !s1.is_empty())
                && s["enum"].as_array().is_none_or(|a| a.contains(v)) => {}
        _ => return Err(invalid()),
    }
    Ok(())
}
