use serde::{Deserialize, Serialize};
use std::collections::HashSet;

/// A single uncompressed draw.io page. Node and edge IDs share a namespace;
/// "0" and "1" are reserved for the root and default layer.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct DiagramGraph {
    pub name: String,
    pub nodes: Vec<DiagramNode>,
    pub edges: Vec<DiagramEdge>,
}

impl DiagramGraph {
    /// Checks the flat graph invariants required by the XML and sidecar formats.
    pub fn validate(&self) -> Result<(), String> {
        let mut ids = HashSet::from(["", "0", "1"]);
        for node in &self.nodes {
            if !ids.insert(&node.id) {
                return Err(format!("duplicate, empty or reserved node id: {}", node.id));
            }
            if ![node.x, node.y, node.width, node.height]
                .into_iter()
                .all(f64::is_finite)
            {
                return Err(format!("non-finite geometry on {}", node.id));
            }
        }
        let vertices: HashSet<_> = self.nodes.iter().map(|node| &node.id).collect();
        for edge in &self.edges {
            if !ids.insert(&edge.id) {
                return Err(format!("duplicate, empty or reserved edge id: {}", edge.id));
            }
            if !vertices.contains(&edge.source) || !vertices.contains(&edge.target) {
                return Err(format!("edge {} has an unknown endpoint", edge.id));
            }
        }
        Ok(())
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct DiagramNode {
    pub id: String,
    pub label: String,
    pub kind: DiagramNodeKind,
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    pub style: String,
    pub code_link: Option<CodeLink>,
    pub stale_reason: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum DiagramNodeKind {
    #[default]
    Service,
    Sidecar,
    DatabaseTable {
        columns: Vec<ErdColumn>,
    },
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ErdColumn {
    pub name: String,
    pub data_type: String,
    pub is_pk: bool,
    pub is_fk: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct DiagramEdge {
    pub id: String,
    pub source: String,
    pub target: String,
    pub label: String,
    pub style: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CodeLink {
    /// Path relative to the workspace root.
    pub source_path: String,
    pub sha256: String,
    /// Column names in declaration order. A table node's label identifies its SQL table.
    pub tracked_columns: Vec<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum ExportFormat {
    #[serde(rename = "drawio")]
    DrawioXml,
    #[serde(rename = "vsdx")]
    Vsdx,
    #[serde(rename = "svg")]
    Svg,
    #[serde(rename = "pdf")]
    Pdf,
}
