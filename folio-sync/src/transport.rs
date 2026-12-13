use crate::conflict::{SheetCellEdit, WriteParagraphEdit};
use crate::scrub::{assert_sync_safe_path, scrub_secrets, scrub_text};
use crate::vector_clock::{CausalOrder, VectorClock};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::sync::{Arc, Mutex};
use std::time::Duration;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DeltaFrame {
    pub workspace_id: String,
    pub sender_peer: String,
    pub clock: VectorClock,
    pub sheet_edits: Vec<SheetCellEdit>,
    pub write_edits: Vec<WriteParagraphEdit>,
    pub sha256_checksum: String,
}

impl DeltaFrame {
    /// Advance the sender's workspace clock once per frame. A frame can
    /// contain multiple edits and must be applied after its causal predecessors.
    pub fn new(
        workspace_id: impl Into<String>,
        sender_peer: impl Into<String>,
        clock: VectorClock,
        mut sheet_edits: Vec<SheetCellEdit>,
        mut write_edits: Vec<WriteParagraphEdit>,
    ) -> Result<Self, String> {
        for edit in &mut sheet_edits {
            scrub_text(&mut edit.raw);
            scrub_text(&mut edit.display);
        }
        for edit in &mut write_edits {
            scrub_text(&mut edit.text);
        }
        let mut frame = Self {
            workspace_id: workspace_id.into(),
            sender_peer: sender_peer.into(),
            clock,
            sheet_edits,
            write_edits,
            sha256_checksum: String::new(),
        };
        frame.validate_payload()?;
        frame.sha256_checksum = frame.checksum();
        Ok(frame)
    }

    /// SHA-256 of the compact UTF-8 JSON array of the first five frame
    /// fields, in declaration order. Vector components are sorted by peer.
    fn checksum(&self) -> String {
        let body = (
            &self.workspace_id,
            &self.sender_peer,
            &self.clock,
            &self.sheet_edits,
            &self.write_edits,
        );
        let bytes = serde_json::to_vec(&body).expect("frame contains only JSON-compatible types");
        format!("{:x}", Sha256::digest(bytes))
    }

    fn validate_payload(&self) -> Result<(), String> {
        validate_workspace(&self.workspace_id)?;
        if self.clock.0.get(&self.sender_peer).copied().unwrap_or(0) == 0 {
            return Err("frame is missing its sender revision".into());
        }
        for edit_clock in self
            .sheet_edits
            .iter()
            .map(|e| &e.clock)
            .chain(self.write_edits.iter().map(|e| &e.clock))
        {
            if !edit_clock.0.values().any(|&v| v > 0)
                || !matches!(
                    edit_clock.compare(&self.clock),
                    CausalOrder::Equal | CausalOrder::Before
                )
            {
                return Err("edit has no revision or falls outside the frame clock".into());
            }
        }
        // Inspect identifiers and vector keys too. Redacting identifiers could
        // alias two distinct cells or peers, so reject a contaminated identity.
        let mut payload = serde_json::to_value(self).expect("frame serializes to JSON");
        if scrub_secrets(&mut payload) != 0 {
            return Err("frame contains credential material".into());
        }
        Ok(())
    }

    pub fn verify(&self) -> Result<(), String> {
        self.validate_payload()?;
        if self.checksum() != self.sha256_checksum {
            return Err("frame checksum mismatch".into());
        }
        Ok(())
    }

    fn unseen(&self, since: &VectorClock) -> bool {
        matches!(
            self.clock.compare(since),
            CausalOrder::After | CausalOrder::Concurrent
        )
    }
}

fn validate_workspace(id: &str) -> Result<(), String> {
    if id.is_empty() || id.chars().any(char::is_control) {
        return Err("invalid workspace identifier".into());
    }
    if id.contains(['/', '\\', ':', '%']) || id.ends_with(".folio") {
        assert_sync_safe_path(id)?;
    }
    Ok(())
}

fn validate_query(workspace_id: &str, since: &VectorClock) -> Result<(), String> {
    validate_workspace(workspace_id)?;
    let mut query = serde_json::json!([workspace_id, since]);
    if scrub_secrets(&mut query) > 0 {
        return Err("query contains credential material".into());
    }
    Ok(())
}

// A strict causal successor always has a greater sum of vector components.
// Stable sorting preserves relay order between concurrent frames of equal rank.
fn order_for_replay(frames: &mut [DeltaFrame]) {
    frames.sort_by_cached_key(|frame| frame.clock.0.values().map(|&v| u128::from(v)).sum::<u128>());
}

pub trait SyncTransport {
    fn push_frame(&self, frame: &DeltaFrame) -> Result<(), String>;
    /// Return all workspace frames not covered by the caller's applied clock.
    fn pull_frames_since(
        &self,
        workspace_id: &str,
        since: &VectorClock,
    ) -> Result<Vec<DeltaFrame>, String>;
}

/// Clones share the same ordered, workspace-scoped relay history.
#[derive(Clone, Default)]
pub struct InMemoryRelayTransport {
    history: Arc<Mutex<Vec<DeltaFrame>>>,
}

impl SyncTransport for InMemoryRelayTransport {
    fn push_frame(&self, frame: &DeltaFrame) -> Result<(), String> {
        frame.verify()?;
        let mut history = self.history.lock().map_err(|_| "relay lock poisoned")?;
        if let Some(prior) = history.iter().find(|prior| {
            prior.workspace_id == frame.workspace_id
                && prior.sender_peer == frame.sender_peer
                && prior.clock.0.get(&prior.sender_peer) == frame.clock.0.get(&frame.sender_peer)
        }) {
            if prior.sha256_checksum == frame.sha256_checksum {
                return Ok(());
            }
            return Err("sender revision already contains a different frame".into());
        }
        history.push(frame.clone());
        Ok(())
    }

    fn pull_frames_since(
        &self,
        workspace_id: &str,
        since: &VectorClock,
    ) -> Result<Vec<DeltaFrame>, String> {
        validate_query(workspace_id, since)?;
        let history = self.history.lock().map_err(|_| "relay lock poisoned")?;
        let mut frames: Vec<_> = history
            .iter()
            .filter(|f| f.workspace_id == workspace_id && f.unseen(since))
            .cloned()
            .collect();
        order_for_replay(&mut frames);
        Ok(frames)
    }
}

/// The configured frame collection accepts a JSON frame via POST. GET takes
/// workspace_id and since (a JSON vector) as query parameters and returns a
/// JSON array of frames. The bearer credential is sent only as an HTTP header.
pub struct FuegoRelayTransport {
    agent: ureq::Agent,
    endpoint: String,
    bearer: String,
}

impl FuegoRelayTransport {
    pub fn new(endpoint: impl Into<String>, bearer: impl Into<String>) -> Result<Self, String> {
        let endpoint = endpoint.into();
        let bearer = bearer.into();
        if bearer.is_empty() || !bearer.bytes().all(|b| b.is_ascii_graphic()) {
            return Err("invalid bearer credential".into());
        }
        let agent = ureq::AgentBuilder::new()
            .timeout(Duration::from_secs(15))
            .redirects(0)
            .build();
        let parsed = agent
            .get(&endpoint)
            .request_url()
            .map_err(|_| "invalid frame endpoint")?;
        let url = parsed.as_url();
        let local_http =
            url.scheme() == "http" && matches!(parsed.host(), "127.0.0.1" | "[::1]" | "localhost");
        if !(url.scheme() == "https" || local_http)
            || !url.username().is_empty()
            || url.password().is_some()
            || url.fragment().is_some()
            || url.query().is_some()
        {
            return Err("use an HTTPS frame endpoint or a loopback HTTP endpoint".into());
        }
        Ok(Self {
            agent,
            endpoint,
            bearer,
        })
    }

    fn request(&self, method: &str) -> ureq::Request {
        self.agent
            .request(method, &self.endpoint)
            .set("Authorization", &format!("Bearer {}", self.bearer))
    }
}

fn response(result: Result<ureq::Response, ureq::Error>) -> Result<ureq::Response, String> {
    match result {
        Ok(r) if (200..300).contains(&r.status()) => Ok(r),
        Ok(r) => Err(format!("relay HTTP status {}", r.status())),
        Err(ureq::Error::Status(status, _)) => Err(format!("relay HTTP status {status}")),
        Err(ureq::Error::Transport(_)) => Err("relay connection failed".into()),
    }
}

impl SyncTransport for FuegoRelayTransport {
    fn push_frame(&self, frame: &DeltaFrame) -> Result<(), String> {
        frame.verify()?;
        response(self.request("POST").send_json(frame))?;
        Ok(())
    }

    fn pull_frames_since(
        &self,
        workspace_id: &str,
        since: &VectorClock,
    ) -> Result<Vec<DeltaFrame>, String> {
        validate_query(workspace_id, since)?;
        let cursor = serde_json::to_string(since).expect("clock serializes to JSON");
        let req = self
            .request("GET")
            .query("workspace_id", workspace_id)
            .query("since", &cursor);
        let mut frames: Vec<DeltaFrame> = response(req.call())?
            .into_json()
            .map_err(|_| "invalid relay frame list")?;
        for frame in &frames {
            frame.verify()?;
            if frame.workspace_id != workspace_id {
                return Err("relay returned a different workspace".into());
            }
        }
        frames.retain(|frame| frame.unseen(since));
        order_for_replay(&mut frames);
        Ok(frames)
    }
}
