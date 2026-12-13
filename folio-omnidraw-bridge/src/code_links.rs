//! Source fingerprints and a small CREATE TABLE reader for ERD metadata.
use crate::graph::{CodeLink, DiagramGraph, DiagramNode, DiagramNodeKind, ErdColumn};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::fs;
use std::path::Path;

pub fn sha256_hex(bytes: &[u8]) -> String {
    format!("{:x}", Sha256::digest(bytes))
}

// Keep quoted strings and identifiers atomic, even when they contain SQL punctuation.
fn tokens(sql: &str) -> Vec<&str> {
    let bytes = sql.as_bytes();
    let mut result = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        let start = i;
        let c = bytes[i];
        i += 1;
        if c.is_ascii_whitespace() {
            continue;
        }
        if sql[start..].starts_with("--") {
            i = sql[start..].find('\n').map_or(bytes.len(), |n| start + n);
            continue;
        }
        if sql[start..].starts_with("/*") {
            i = sql[start + 2..]
                .find("*/")
                .map_or(bytes.len(), |n| start + 4 + n);
            continue;
        }
        if matches!(c, b'\'' | b'"' | b'`' | b'[') {
            let end = if c == b'[' { b']' } else { c };
            while i < bytes.len() {
                i += 1;
                if bytes[i - 1] == end {
                    if bytes.get(i) != Some(&end) {
                        break;
                    }
                    i += 1;
                }
            }
        } else if word_byte(c) {
            while i < bytes.len() && word_byte(bytes[i]) {
                i += 1;
            }
        }
        result.push(&sql[start..i]);
    }
    result
}

fn word_byte(c: u8) -> bool {
    c.is_ascii_alphanumeric() || matches!(c, b'_' | b'$') || !c.is_ascii()
}

fn identifier(token: &str) -> Option<String> {
    let c = token.bytes().next()?;
    let end = match c {
        b'"' => '"',
        b'`' => '`',
        b'[' => ']',
        _ if word_byte(c) => return Some(token.to_owned()),
        _ => return None,
    };
    let inner = token.get(1..)?.strip_suffix(end)?;
    Some(inner.replace(&format!("{end}{end}"), &end.to_string()))
}

fn starts(tokens: &[&str], keywords: &[&str]) -> bool {
    tokens.len() >= keywords.len()
        && tokens
            .iter()
            .zip(keywords)
            .all(|(t, k)| t.eq_ignore_ascii_case(k))
}

fn type_name(tokens: &[&str]) -> String {
    let mut name = String::new();
    for &t in tokens {
        if !name.is_empty()
            && !name.ends_with(['(', '.'])
            && !matches!(t, "(" | ")" | "," | "." | "[]")
        {
            name.push(' ');
        }
        name.push_str(t);
    }
    name
}

fn read_definition(mut def: &[&str], columns: &mut Vec<ErdColumn>, keys: &mut Vec<(String, bool)>) {
    if starts(def, &["CONSTRAINT"]) {
        def = def.get(2..).unwrap_or_default();
    }
    let Some(name) = def.first().and_then(|s| identifier(s)) else {
        return;
    };
    let primary = starts(def, &["PRIMARY", "KEY"]);
    if primary || starts(def, &["FOREIGN", "KEY"]) {
        if def.get(2) == Some(&"(") {
            for key in def[3..]
                .split(|t| *t == ")")
                .next()
                .unwrap_or_default()
                .split(|t| *t == ",")
            {
                if let Some(key) = key.first().and_then(|t| identifier(t)) {
                    keys.push((key, primary));
                }
            }
        }
        return;
    }
    if [
        "UNIQUE", "CHECK", "INDEX", "KEY", "EXCLUDE", "LIKE", "FULLTEXT", "SPATIAL",
    ]
    .iter()
    .any(|k| def[0].eq_ignore_ascii_case(k))
    {
        return;
    }
    let mut end = def.len();
    let mut depth = 0;
    let (mut is_pk, mut is_fk) = (false, false);
    for (i, &t) in def.iter().enumerate().skip(1) {
        if depth == 0 {
            if [
                "PRIMARY",
                "FOREIGN",
                "REFERENCES",
                "CONSTRAINT",
                "CHECK",
                "DEFAULT",
                "UNIQUE",
                "NOT",
                "NULL",
                "COLLATE",
                "GENERATED",
                "IDENTITY",
                "AUTO_INCREMENT",
                "COMMENT",
            ]
            .iter()
            .any(|k| t.eq_ignore_ascii_case(k))
            {
                end = end.min(i);
            }
            is_pk |= starts(&def[i..], &["PRIMARY", "KEY"]);
            is_fk |= t.eq_ignore_ascii_case("REFERENCES") || starts(&def[i..], &["FOREIGN", "KEY"]);
        }
        match t {
            "(" => depth += 1,
            ")" => depth -= 1,
            _ => {}
        }
    }
    columns.push(ErdColumn {
        name,
        data_type: type_name(&def[1..end]),
        is_pk,
        is_fk,
    });
}

fn read_table(mut stmt: &[&str]) -> Option<(String, Vec<ErdColumn>)> {
    if !starts(stmt, &["CREATE"]) {
        return None;
    }
    stmt = &stmt[1..];
    if ["TEMP", "TEMPORARY", "UNLOGGED"]
        .iter()
        .any(|k| starts(stmt, &[k]))
    {
        stmt = &stmt[1..];
    }
    if !starts(stmt, &["TABLE"]) {
        return None;
    }
    stmt = &stmt[1..];
    if starts(stmt, &["IF", "NOT", "EXISTS"]) {
        stmt = &stmt[3..];
    }
    let mut name = identifier(stmt.first()?)?;
    stmt = &stmt[1..];
    while stmt.first() == Some(&".") {
        name.push('.');
        name.push_str(&identifier(stmt.get(1)?)?);
        stmt = &stmt[2..];
    }
    if stmt.first() != Some(&"(") {
        return None;
    }
    let mut start = 1;
    let mut depth = 0;
    let mut columns = Vec::new();
    let mut keys = Vec::new();
    for (i, &t) in stmt.iter().enumerate().skip(1) {
        match t {
            "," | ")" if depth == 0 => {
                read_definition(&stmt[start..i], &mut columns, &mut keys);
                if t == ")" {
                    for (name, primary) in keys {
                        if let Some(c) = columns
                            .iter_mut()
                            .find(|c| c.name.eq_ignore_ascii_case(&name))
                        {
                            if primary {
                                c.is_pk = true;
                            } else {
                                c.is_fk = true;
                            }
                        }
                    }
                    return Some((name, columns));
                }
                start = i + 1;
            }
            "(" => depth += 1,
            ")" => depth -= 1,
            _ => {}
        }
    }
    None
}

/// Returns tables and columns in declaration order. Understands inline and
/// table-level keys, quoted identifiers, and nested type/default expressions.
pub fn extract_sql_table_columns(sql: &str) -> Vec<(String, Vec<ErdColumn>)> {
    tokens(sql)
        .split(|t| *t == ";")
        .filter_map(read_table)
        .collect()
}

struct Source {
    hash: String,
    tables: Vec<(String, Vec<ErdColumn>)>,
}

fn read_source(root: &Path, relative: &str, parse_sql: bool) -> Result<Source, String> {
    if Path::new(relative).is_absolute() {
        return Err(format!("Expected a workspace-relative path: {relative}"));
    }
    let path = root
        .join(relative)
        .canonicalize()
        .map_err(|e| format!("{relative}: {e}"))?;
    if !path.starts_with(root) {
        return Err(format!("Source is outside workspace: {relative}"));
    }
    let bytes = fs::read(path).map_err(|e| format!("{relative}: {e}"))?;
    let tables = if parse_sql {
        let sql = std::str::from_utf8(&bytes).map_err(|e| format!("{relative}: {e}"))?;
        extract_sql_table_columns(sql)
    } else {
        Vec::new()
    };
    Ok(Source {
        hash: sha256_hex(&bytes),
        tables,
    })
}

fn schema_change(
    node: &DiagramNode,
    link: &CodeLink,
    source: &Source,
    baseline: &[ErdColumn],
) -> Option<String> {
    let table = &node.label;
    let matches = |name: &str| name.eq_ignore_ascii_case(table);
    let columns = source
        .tables
        .iter()
        .find(|(name, _)| matches(name))
        .or_else(|| {
            let mut candidates = source
                .tables
                .iter()
                .filter(|(name, _)| matches(name.rsplit('.').next().unwrap_or(name)));
            let first = candidates.next()?;
            candidates.next().is_none().then_some(first)
        });
    let Some((_, columns)) = columns else {
        return Some(format!("Table missing or ambiguous: {table}"));
    };
    let expected: Vec<_> = if link.tracked_columns.is_empty() {
        baseline.iter().map(|c| c.name.as_str()).collect()
    } else {
        link.tracked_columns.iter().map(String::as_str).collect()
    };
    let names: Vec<_> = columns.iter().map(|c| c.name.as_str()).collect();
    let mut changes = Vec::new();
    for name in &names {
        if !expected.contains(name) {
            changes.push(format!("added column {name}"));
        }
    }
    for name in &expected {
        if !names.contains(name) {
            changes.push(format!("removed column {name}"));
        }
    }
    for column in columns {
        if baseline
            .iter()
            .any(|old| old.name == column.name && old != column)
        {
            changes.push(format!("changed column {}", column.name));
        }
    }
    if changes.is_empty() && names != expected {
        changes.push("column order changed".into());
    }
    (!changes.is_empty()).then(|| changes.join(", "))
}

/// Refreshes each linked node's reason and returns the stale node IDs in graph order.
/// Recorded hashes and column baselines remain available for subsequent checks.
pub fn check_stale_links(graph: &mut DiagramGraph, workspace_root: &Path) -> Vec<String> {
    let root = workspace_root.canonicalize().map_err(|e| e.to_string());
    let mut sources = HashMap::new();
    let mut stale = Vec::new();
    for node in &mut graph.nodes {
        let Some(link) = &node.code_link else {
            continue;
        };
        let columns = match &node.kind {
            DiagramNodeKind::DatabaseTable { columns } => Some(columns.as_slice()),
            _ if !link.tracked_columns.is_empty() => Some([].as_slice()),
            _ => None,
        };
        let key = (link.source_path.clone(), columns.is_some());
        let source = sources.entry(key).or_insert_with(|| {
            read_source(
                root.as_deref().map_err(Clone::clone)?,
                &link.source_path,
                columns.is_some(),
            )
        });
        node.stale_reason = match source {
            Err(error) => Some(error.clone()),
            Ok(source) => columns
                .and_then(|c| schema_change(node, link, source, c))
                .or_else(|| {
                    (!source.hash.eq_ignore_ascii_case(&link.sha256))
                        .then(|| format!("Source hash changed: {}", link.source_path))
                }),
        };
        if node.stale_reason.is_some() {
            stale.push(node.id.clone());
        }
    }
    stale
}
