//! Inert, fixed-catalog Fuego cards and event-stream framing.
use serde::{Deserialize, Deserializer, de::Error as _};
use serde_json::{Map, Value};
use std::collections::{HashMap, HashSet};
use std::io::{self, BufRead};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ActionImpact {
    ReadOnly,
    LocalMutation,
    ExternalSend,
    VmPower,
    PaidSwarm,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ApprovalDecision {
    Allowed,
    RequiresConfirmation,
}

pub struct ApprovalPolicy;
impl ApprovalPolicy {
    /// Supply approval from a user gesture for this invocation only.
    pub fn decide(impact: ActionImpact, approved: bool) -> ApprovalDecision {
        use ActionImpact::*;
        match (impact, approved) {
            (ExternalSend | VmPower | PaidSwarm, false) => ApprovalDecision::RequiresConfirmation,
            _ => ApprovalDecision::Allowed,
        }
    }
}

#[derive(Debug, Deserialize)]
pub struct SurfaceAction {
    pub id: String,
    pub label: String,
    pub capability: String,
    #[serde(default)]
    pub params: HashMap<String, Scalar>,
    #[serde(default)]
    pub input: Map<String, Value>,
}

impl SurfaceAction {
    /// Classification is local. Unknown capabilities have no executable mapping.
    pub fn impact(&self) -> Option<ActionImpact> {
        use ActionImpact::*;
        Some(match self.capability.as_str() {
            "email.send" | "mail.send" => ExternalSend,
            "computer.power" => VmPower,
            "swarm.dispatch" | "cloud.swarm.dispatch" | "folio_swarm_dispatch" => PaidSwarm,
            "task.review" => ReadOnly,
            "document.edit" => LocalMutation,
            _ => return None,
        })
    }
}

#[derive(Debug, Deserialize, PartialEq)]
#[serde(untagged)]
pub enum Scalar {
    Text(String),
    Number(serde_json::Number),
    Bool(bool),
    Null,
}

#[derive(Debug, Deserialize)]
pub struct ChecklistItem {
    pub id: String,
    pub label: String,
    pub checked: bool,
    pub detail: Option<String>,
}

#[derive(Debug, Deserialize)]
pub struct Metric {
    pub label: String,
    #[serde(rename = "dataKey")]
    pub data_key: String,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum Component {
    Stack {
        children: Vec<String>,
    },
    Text {
        text: String,
    },
    Badge {
        label: String,
    },
    #[serde(alias = "key-value")]
    KeyValue(Metric),
    Checklist {
        title: Option<String>,
        items: Vec<ChecklistItem>,
    },
    Action {
        #[serde(rename = "actionId")]
        action_id: String,
    },
}

#[derive(Debug, Deserialize)]
pub struct CardComponent {
    pub id: String,
    #[serde(flatten)]
    pub content: Component,
}

#[derive(Debug, Deserialize)]
enum Protocol {
    #[serde(rename = "fuego.rich-surface.v1")]
    V1,
}

#[derive(Debug, Deserialize)]
struct Catalog {
    id: String,
    version: u32,
}

#[derive(Debug, Deserialize)]
pub struct Fallback {
    pub text: String,
}

/// A card with a single reachable component tree. Validation runs on every
/// deserialization path, including cards embedded in chat and briefing JSON.
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SurfaceCard {
    protocol: Protocol,
    catalog: Catalog,
    pub surface_id: String,
    pub revision: u64,
    pub title: Option<String>,
    pub root: String,
    pub components: Vec<CardComponent>,
    #[serde(default)]
    pub data: HashMap<String, Scalar>,
    #[serde(default)]
    pub actions: Vec<SurfaceAction>,
    pub fallback: Fallback,
}

#[derive(Debug)]
pub struct RichSurfaceV1(SurfaceCard);

impl RichSurfaceV1 {
    pub fn parse(raw: &str) -> serde_json::Result<Self> {
        serde_json::from_str(raw)
    }

    pub fn card(&self) -> &SurfaceCard {
        &self.0
    }
}

impl SurfaceCard {
    fn validate(&self) -> Result<(), &'static str> {
        let Protocol::V1 = self.protocol;
        if self.catalog.id != "fuego.fixed" || self.catalog.version != 1 {
            return Err("unsupported surface catalog");
        }
        if self.surface_id.is_empty()
            || self.revision == 0
            || self.components.len() > 128
            || self.actions.len() > 16
            || self.data.len() > 64
        {
            return Err("invalid surface identity, revision or collection size");
        }
        let nodes: HashMap<_, _> = self
            .components
            .iter()
            .map(|n| (n.id.as_str(), &n.content))
            .collect();
        let mut actions: HashSet<_> = self.actions.iter().map(|a| a.id.as_str()).collect();
        if nodes.len() != self.components.len()
            || nodes.contains_key("")
            || actions.len() != self.actions.len()
            || actions.contains("")
        {
            return Err("duplicate or empty component or action ID");
        }
        let mut pending = vec![(self.root.as_str(), 1)];
        let mut visited = HashSet::new();
        while let Some((id, depth)) = pending.pop() {
            if depth > 16 || !visited.insert(id) {
                return Err("surface graph exceeds depth limit or repeats a node");
            }
            match nodes.get(id).ok_or("missing component")? {
                Component::Stack { children } => {
                    pending.extend(children.iter().map(|child| (child.as_str(), depth + 1)));
                }
                Component::KeyValue(metric) if !self.data.contains_key(&metric.data_key) => {
                    return Err("missing metric value");
                }
                Component::Action { action_id } if !actions.remove(action_id.as_str()) => {
                    return Err("missing or repeated action");
                }
                _ => {}
            }
        }
        if visited.len() != nodes.len() || !actions.is_empty() {
            return Err("unreachable component or action");
        }
        Ok(())
    }
}

impl<'de> Deserialize<'de> for RichSurfaceV1 {
    fn deserialize<D: Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        let card = SurfaceCard::deserialize(d)?;
        card.validate().map_err(D::Error::custom)?;
        Ok(Self(card))
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct SseEvent {
    pub event: String,
    pub data: String,
    pub id: Option<String>,
}

impl SseEvent {
    pub fn parse_surface(&self) -> serde_json::Result<RichSurfaceV1> {
        RichSurfaceV1::parse(&self.data)
    }
}

/// Incremental SSE decoder. A blank line commits an event. EOF discards an
/// unfinished frame. Last-event IDs survive comment and heartbeat frames.
pub struct SseEvents<R> {
    reader: R,
    first_line: bool,
    skip_lf: bool,
    finished: bool,
    id: Option<String>,
}

impl<R: BufRead> SseEvents<R> {
    pub fn new(reader: R) -> Self {
        Self {
            reader,
            first_line: true,
            skip_lf: false,
            finished: false,
            id: None,
        }
    }

    fn read_line(&mut self) -> io::Result<Option<String>> {
        let mut line = Vec::new();
        loop {
            let buf = self.reader.fill_buf()?;
            if buf.is_empty() {
                return Ok(None);
            }
            if std::mem::take(&mut self.skip_lf) && buf[0] == b'\n' {
                self.reader.consume(1);
                continue;
            }
            let end = buf.iter().position(|&b| b == b'\n' || b == b'\r');
            let len = end.unwrap_or(buf.len());
            if line.len() + len > MAX_EVENT_BYTES {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "oversized SSE line",
                ));
            }
            line.extend_from_slice(&buf[..len]);
            if end.is_some() {
                self.skip_lf = buf[len] == b'\r';
                self.reader.consume(len + 1);
                return String::from_utf8(line)
                    .map(Some)
                    .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "invalid SSE text"));
            }
            self.reader.consume(len);
        }
    }

    fn next_event(&mut self) -> io::Result<Option<SseEvent>> {
        let mut name = String::new();
        let mut data = String::new();
        while let Some(line) = self.read_line()? {
            let line = if std::mem::take(&mut self.first_line) {
                line.strip_prefix('\u{feff}').unwrap_or(&line)
            } else {
                &line
            };
            if line.is_empty() {
                if data.pop().is_some() {
                    return Ok(Some(SseEvent {
                        event: if name.is_empty() {
                            "message".into()
                        } else {
                            name
                        },
                        data,
                        id: self.id.clone(),
                    }));
                }
                name.clear();
                continue;
            }
            let (field, value) = line.split_once(':').unwrap_or((line, ""));
            let value = value.strip_prefix(' ').unwrap_or(value);
            match field {
                "event" => name = value.to_owned(),
                "id" if !value.contains('\0') => self.id = Some(value.to_owned()),
                "data" => {
                    if data.len() + value.len() + 1 > MAX_EVENT_BYTES {
                        return Err(io::Error::new(
                            io::ErrorKind::InvalidData,
                            "oversized SSE event",
                        ));
                    }
                    data.push_str(value);
                    data.push('\n');
                }
                _ => {}
            }
        }
        Ok(None)
    }
}

const MAX_EVENT_BYTES: usize = 1024 * 1024;

impl<R: BufRead> Iterator for SseEvents<R> {
    type Item = io::Result<SseEvent>;
    fn next(&mut self) -> Option<Self::Item> {
        if self.finished {
            return None;
        }
        let result = self.next_event();
        self.finished = !matches!(result, Ok(Some(_)));
        result.transpose()
    }
}

/// Returns complete frames before EOF or the first framing error. Stream
/// consumers that need error reporting can iterate `SseEvents` directly.
pub fn parse_sse_events(raw: &str) -> Vec<SseEvent> {
    SseEvents::new(raw.as_bytes())
        .map_while(Result::ok)
        .collect()
}
