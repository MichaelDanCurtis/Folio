//! Authenticated, blocking Fuego v0.2.0 control-plane client.
use crate::rich_surface::{
    ActionImpact, ApprovalDecision, ApprovalPolicy, RichSurfaceV1, SseEvents,
};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::fmt;
use std::io::{self, BufReader, Read};
use std::net::{SocketAddr, ToSocketAddrs};
use std::sync::mpsc;
use std::time::Duration;

pub const DEFAULT_BASE_URL: &str = "https://fuego.curtishome.org";
pub const REQUEST_TIMEOUT: Duration = Duration::from_secs(15);

#[derive(Debug)]
pub enum ClientError {
    InvalidInput(&'static str),
    RequiresConfirmation(ActionImpact),
    Http(u16),
    Transport(ureq::ErrorKind),
    Response(io::ErrorKind),
}
impl fmt::Display for ClientError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidInput(reason) => f.write_str(reason),
            Self::RequiresConfirmation(impact) => {
                write!(f, "user confirmation required for {impact:?}")
            }
            Self::Http(code) => write!(f, "HTTP status {code}"),
            Self::Transport(kind) => write!(f, "HTTP transport error ({kind:?})"),
            Self::Response(kind) => write!(f, "could not decode response ({kind:?})"),
        }
    }
}
impl std::error::Error for ClientError {}

pub(crate) fn agent() -> ureq::Agent {
    // ureq 2 applies socket deadlines after system DNS resolution. Bound the
    // resolver wait too, so a stalled DNS service cannot hang an authenticated call.
    ureq::AgentBuilder::new()
        .resolver(|address: &str| -> io::Result<Vec<SocketAddr>> {
            if let Ok(addr) = address.parse() {
                return Ok(vec![addr]);
            }
            let address = address.to_owned();
            let (tx, rx) = mpsc::channel();
            std::thread::Builder::new()
                .name("folio-dns".into())
                .spawn(move || {
                    let _ = tx.send(address.to_socket_addrs().map(Iterator::collect));
                })?;
            rx.recv_timeout(REQUEST_TIMEOUT)
                .map_err(|_| io::ErrorKind::TimedOut)?
        })
        .timeout_connect(REQUEST_TIMEOUT)
        .timeout(REQUEST_TIMEOUT)
        .redirects(0)
        .build()
}

pub(crate) fn base_origin(agent: &ureq::Agent, base: &str) -> Result<String, ClientError> {
    let invalid = || ClientError::InvalidInput("expected an HTTPS origin or loopback HTTP origin");
    let parsed = agent.get(base).request_url().map_err(|_| invalid())?;
    let url = parsed.as_url();
    let loopback = matches!(url.host_str(), Some("localhost" | "[::1]"))
        || url
            .host_str()
            .and_then(|s| s.parse::<std::net::Ipv4Addr>().ok())
            .is_some_and(|ip| ip.is_loopback());
    if !(url.scheme() == "https" || url.scheme() == "http" && loopback)
        || url.host().is_none()
        || !url.username().is_empty()
        || url.password().is_some()
        || url.query().is_some()
        || url.fragment().is_some()
        || url.path() != "/"
    {
        return Err(invalid());
    }
    Ok(url.origin().ascii_serialization())
}

pub(crate) fn credential(value: &str) -> Result<String, ClientError> {
    if value.is_empty() || !value.bytes().all(|b| b.is_ascii_graphic()) {
        return Err(ClientError::InvalidInput("invalid credential header value"));
    }
    Ok(value.to_owned())
}

type HttpResult = Result<ureq::Response, ureq::Error>;
pub(crate) fn response(result: HttpResult) -> Result<ureq::Response, ClientError> {
    match result {
        Ok(res) if (200..300).contains(&res.status()) => Ok(res),
        Ok(res) => Err(ClientError::Http(res.status())),
        Err(ureq::Error::Status(code, _)) => Err(ClientError::Http(code)),
        Err(err) => Err(ClientError::Transport(err.kind())),
    }
}

pub(crate) fn decode<T: DeserializeOwned>(result: HttpResult) -> Result<T, ClientError> {
    response(result)?
        .into_json()
        .map_err(|e| ClientError::Response(e.kind()))
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Briefing {
    pub summary: String,
    pub generated_at: Option<String>,
    #[serde(default)]
    pub counts: HashMap<String, u64>,
    #[serde(default)]
    pub computers: Vec<Computer>,
    #[serde(default)]
    pub open_attention: Vec<AttentionItem>,
    #[serde(default)]
    pub recent_memories: Vec<Memory>,
    #[serde(default)]
    pub rich_surfaces: Vec<RichSurfaceV1>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ControlMode {
    Agent,
    Paused,
    HumanControl,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Computer {
    pub id: String,
    pub name: String,
    pub status: Option<String>,
    pub control_mode: ControlMode,
    pub control_epoch: u64,
    pub power: Option<PowerState>,
}
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PowerState {
    pub state: String,
    pub enabled: Option<bool>,
    pub display_status: Option<String>,
}

#[derive(Debug, Clone, Copy, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum PowerAction {
    Start,
    Deallocate,
    Status,
}

#[derive(Debug, Deserialize)]
pub struct PowerResult {
    pub ok: bool,
    pub computer: Computer,
    pub power: PowerState,
}

#[derive(Debug, Deserialize)]
pub struct Memory {
    pub id: String,
    pub kind: String,
    pub title: Option<String>,
    pub content: String,
}

#[derive(Debug, Deserialize)]
pub struct AttentionItem {
    pub id: String,
    pub title: String,
    pub prompt: Option<String>,
    pub status: Option<String>,
}

#[derive(Debug, Deserialize)]
pub struct Workflow {
    pub id: String,
    pub name: String,
    pub description: Option<String>,
    pub version: Option<u64>,
}

#[derive(Debug, Deserialize)]
#[serde(untagged)]
pub enum ChatMessage {
    Text(String),
    Message { role: String, text: String },
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatReply {
    #[serde(alias = "reply")]
    pub message: Option<ChatMessage>,
    #[serde(default, alias = "surfaces")]
    pub rich_surfaces: Vec<RichSurfaceV1>,
}

pub type ChatStream = SseEvents<BufReader<Box<dyn Read + Send + Sync>>>;
pub enum ChatResponse {
    Json(ChatReply),
    Stream(ChatStream),
}

pub struct FuegoClient {
    agent: ureq::Agent,
    base_url: String,
    bearer: String,
    access: Option<(String, String)>,
}

impl FuegoClient {
    pub fn new(bearer_token: &str) -> Result<Self, ClientError> {
        Self::with_base_url(DEFAULT_BASE_URL, bearer_token)
    }

    pub fn with_base_url(base_url: &str, bearer_token: &str) -> Result<Self, ClientError> {
        let agent = agent();
        let base_url = base_origin(&agent, base_url)?;
        Ok(Self {
            agent,
            base_url,
            bearer: credential(bearer_token)?,
            access: None,
        })
    }

    pub fn with_cloudflare_access(
        mut self,
        client_id: &str,
        secret: &str,
    ) -> Result<Self, ClientError> {
        self.access = Some((credential(client_id)?, credential(secret)?));
        Ok(self)
    }

    fn request(&self, method: &str, path: &str) -> ureq::Request {
        let mut req = self
            .agent
            .request(method, &format!("{}/api/v1/{path}", self.base_url))
            .set("Authorization", &format!("Bearer {}", self.bearer))
            .set("Accept", "application/json");
        if let Some((id, secret)) = &self.access {
            req = req
                .set("CF-Access-Client-Id", id)
                .set("CF-Access-Client-Secret", secret);
        }
        req
    }

    pub fn get_briefing(&self) -> Result<Briefing, ClientError> {
        decode(self.request("GET", "ember/briefing").call())
    }

    pub fn send_chat(
        &self,
        message: &str,
        workspace_id: &str,
    ) -> Result<ChatResponse, ClientError> {
        let res = response(
            self.request("POST", "ember/chat")
                .set("Accept", "application/json, text/event-stream")
                .send_json(json!({"message": message, "workspaceId": workspace_id})),
        )?;
        if res.content_type().eq_ignore_ascii_case("text/event-stream") {
            return Ok(ChatResponse::Stream(SseEvents::new(BufReader::new(
                res.into_reader(),
            ))));
        }
        let json: Value = res
            .into_json()
            .map_err(|e| ClientError::Response(e.kind()))?;
        let invalid = || ClientError::Response(io::ErrorKind::InvalidData);
        let reply = if json.get("protocol").is_some() {
            ChatReply {
                message: None,
                rich_surfaces: vec![serde_json::from_value(json).map_err(|_| invalid())?],
            }
        } else {
            let reply: ChatReply = serde_json::from_value(json).map_err(|_| invalid())?;
            if reply.message.is_none() && reply.rich_surfaces.is_empty() {
                return Err(invalid());
            }
            reply
        };
        Ok(ChatResponse::Json(reply))
    }

    pub fn list_computers(&self) -> Result<Vec<Computer>, ClientError> {
        #[derive(Deserialize)]
        struct List {
            computers: Vec<Computer>,
        }
        Ok(decode::<List>(self.request("GET", "computers").call())?.computers)
    }

    pub fn power_computer(
        &self,
        id: &str,
        action: PowerAction,
        approved: bool,
    ) -> Result<PowerResult, ClientError> {
        let impact = match action {
            PowerAction::Status => ActionImpact::ReadOnly,
            PowerAction::Start | PowerAction::Deallocate => ActionImpact::VmPower,
        };
        if ApprovalPolicy::decide(impact, approved) == ApprovalDecision::RequiresConfirmation {
            return Err(ClientError::RequiresConfirmation(impact));
        }
        if id.is_empty()
            || matches!(id, "." | "..")
            || !id
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"-_.".contains(&b))
        {
            return Err(ClientError::InvalidInput("invalid computer ID"));
        }
        decode(
            self.request("POST", &format!("computers/{id}/power"))
                .send_json(json!({"action": action})),
        )
    }

    pub fn recall_memory(&self, query: &str) -> Result<Vec<Memory>, ClientError> {
        #[derive(Deserialize)]
        struct List {
            memories: Vec<Memory>,
        }
        Ok(decode::<List>(self.request("GET", "memory").query("q", query).call())?.memories)
    }

    pub fn remember(&self, kind: &str, content: &str) -> Result<Memory, ClientError> {
        #[derive(Deserialize)]
        struct Created {
            memory: Memory,
        }
        let title: String = content
            .trim()
            .lines()
            .next()
            .unwrap_or_default()
            .chars()
            .take(80)
            .collect();
        Ok(decode::<Created>(
            self.request("POST", "memory")
                .send_json(json!({"kind":kind, "title":title, "content":content})),
        )?
        .memory)
    }

    pub fn list_attention(&self) -> Result<Vec<AttentionItem>, ClientError> {
        #[derive(Deserialize)]
        struct List {
            items: Vec<AttentionItem>,
        }
        Ok(decode::<List>(self.request("GET", "attention").call())?.items)
    }

    pub fn list_workflows(&self) -> Result<Vec<Workflow>, ClientError> {
        #[derive(Deserialize)]
        struct List {
            workflows: Vec<Workflow>,
        }
        Ok(decode::<List>(self.request("GET", "workflows").call())?.workflows)
    }
}
