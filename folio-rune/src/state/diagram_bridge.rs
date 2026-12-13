use std::collections::BTreeMap;

use folio_omnidraw_bridge::code_links::extract_sql_table_columns;
use folio_omnidraw_bridge::graph::{
    CodeLink, DiagramEdge, DiagramGraph, DiagramNode, DiagramNodeKind, ErdColumn,
};
use rune_diagram::{DiagramDoc, DiagramNodeKind as RuneKind};
use sqlparser::{
    ast::{AlterTableOperation, Statement},
    dialect::GenericDialect,
    parser::Parser,
};

pub(super) fn read_sql(root: &std::path::Path, relative: &str) -> Result<String, String> {
    let root = root.canonicalize().map_err(|e| e.to_string())?;
    let file = root
        .join(relative)
        .canonicalize()
        .map_err(|e| format!("{relative}: {e}"))?;
    if std::path::Path::new(relative).is_absolute() || !file.starts_with(&root) {
        return Err(format!(
            "Expected workspace-relative SQL source: {relative}"
        ));
    }
    std::fs::read_to_string(file).map_err(|e| e.to_string())
}

pub(super) fn graph(doc: &DiagramDoc, hashes: &BTreeMap<String, String>) -> DiagramGraph {
    let nodes = doc
        .nodes
        .iter()
        .map(|node| {
            let mut label = node.title.as_str();
            let mut tracked_columns = Vec::new();
            let kind = match &node.kind {
                RuneKind::Service | RuneKind::Client => DiagramNodeKind::Service,
                RuneKind::Sidecar => DiagramNodeKind::Sidecar,
                RuneKind::DatabaseTable { columns } => {
                    label = label.strip_suffix(" (ERD)").unwrap_or(label);
                    let columns = columns
                        .iter()
                        .map(|(name, ty, pk)| {
                            tracked_columns.push(name.clone());
                            let (ty, fk) = ty
                                .strip_suffix(" FK")
                                .map_or((ty.as_str(), false), |ty| (ty, true));
                            ErdColumn {
                                name: name.clone(),
                                data_type: ty.trim_end_matches(" PK").into(),
                                is_pk: *pk,
                                is_fk: fk,
                            }
                        })
                        .collect();
                    DiagramNodeKind::DatabaseTable { columns }
                }
            };
            DiagramNode {
                id: node.id.clone(),
                label: label.into(),
                kind,
                x: 40.0 + 260.0 * node.col_slot as f64,
                y: 40.0 + 150.0 * node.row_slot as f64,
                width: 210.0,
                height: 84.0,
                style: format!(
                    "rounded=1;whiteSpace=wrap;strokeColor=#{:06x};",
                    node.accent_hex
                ),
                code_link: node.code_link.as_ref().map(|path| CodeLink {
                    source_path: path.clone(),
                    sha256: hashes.get(path).cloned().unwrap_or_default(),
                    tracked_columns,
                }),
                stale_reason: node.stale_reason.clone(),
            }
        })
        .collect();
    let edges = doc
        .edges
        .iter()
        .enumerate()
        .map(|(idx, e)| DiagramEdge {
            id: format!("edge-{idx}"),
            source: e.from_id.clone(),
            target: e.to_id.clone(),
            label: e.label.clone(),
            style: format!("endArrow=classic;strokeColor=#{:06x};", e.accent_hex),
        })
        .collect();
    DiagramGraph {
        name: doc.title.clone(),
        nodes,
        edges,
    }
}

pub(super) fn rune_columns(columns: &[ErdColumn]) -> RuneKind {
    RuneKind::DatabaseTable {
        columns: columns
            .iter()
            .map(|c| {
                let mut ty = c.data_type.clone();
                if c.is_pk {
                    ty.push_str(" PK");
                }
                if c.is_fk {
                    ty.push_str(" FK");
                }
                (c.name.clone(), ty, c.is_pk)
            })
            .collect(),
    }
}

// Preserve the bridge's source spelling and key metadata for CREATE statements.
// Parse migrations as SQL so comments, quoted identifiers and nested defaults
// cannot be mistaken for additional statements or column definitions.
enum SchemaEdit {
    Replace(Vec<ErdColumn>),
    Add(ErdColumn),
}

pub(super) struct SchemaChanges(BTreeMap<String, Vec<SchemaEdit>>);

impl SchemaChanges {
    pub(super) fn parse(sql: &str) -> Result<Self, String> {
        let mut edits = BTreeMap::<String, Vec<SchemaEdit>>::new();
        let mut definitions = extract_sql_table_columns(sql).into_iter();
        for stmt in Parser::parse_sql(&GenericDialect, sql).map_err(|e| e.to_string())? {
            match stmt {
                Statement::CreateTable(_) => {
                    let (table, columns) = definitions
                        .next()
                        .ok_or("Unsupported CREATE TABLE definition")?;
                    edits
                        .entry(table.to_lowercase())
                        .or_default()
                        .push(SchemaEdit::Replace(columns));
                }
                Statement::AlterTable {
                    name, operations, ..
                } => {
                    let table = name
                        .0
                        .iter()
                        .map(|id| id.value.to_lowercase())
                        .collect::<Vec<_>>()
                        .join(".");
                    for op in operations {
                        let AlterTableOperation::AddColumn { column_def, .. } = op else {
                            return Err(format!(
                                "Unsupported ALTER TABLE operation on {table}: {op}"
                            ));
                        };
                        let column =
                            extract_sql_table_columns(&format!("CREATE TABLE t ({column_def})"))
                                .pop()
                                .and_then(|(_, mut cols)| cols.pop())
                                .ok_or("Invalid ADD COLUMN definition")?;
                        edits
                            .entry(table.clone())
                            .or_default()
                            .push(SchemaEdit::Add(column));
                    }
                }
                _ => {}
            }
        }
        Ok(Self(edits))
    }

    pub(super) fn reconcile(
        &self,
        label: &str,
        columns: &mut Vec<ErdColumn>,
    ) -> Result<bool, String> {
        let label = label.to_lowercase();
        let edits = if let Some(exact) = self.0.get(&label) {
            exact
        } else {
            let mut matches = self
                .0
                .iter()
                .filter(|(name, _)| name.rsplit('.').next() == Some(&label));
            let Some((_, edits)) = matches.next() else {
                return Ok(false);
            };
            if matches.next().is_some() {
                return Err(format!("Ambiguous SQL table: {label}"));
            }
            edits
        };
        for edit in edits {
            match edit {
                SchemaEdit::Replace(schema) => columns.clone_from(schema),
                SchemaEdit::Add(column) => {
                    if !columns
                        .iter()
                        .any(|c| c.name.eq_ignore_ascii_case(&column.name))
                    {
                        columns.push(column.clone());
                    }
                }
            }
        }
        Ok(true)
    }
}
