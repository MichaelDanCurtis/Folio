//! Sparse updates to Folio's OmniVoice dictation profile.
use crate::client::{ClientError, agent, base_origin, credential, decode};
use serde::Deserialize;
use serde_json::{Map, Value};

pub const DEFAULT_BASE_URL: &str = "http://127.0.0.1:8765";
pub type VoiceSettings = Map<String, Value>;

#[derive(Debug, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum ProfileMode {
    Shared,
    Custom,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VoiceProfile {
    pub profile_id: String,
    pub mode: ProfileMode,
    pub effective: VoiceSettings,
    pub defaults: VoiceSettings,
    #[serde(rename = "override")]
    pub overrides: Option<VoiceSettings>,
    pub profiles: Vec<String>,
    pub updated_at: Option<String>,
}

pub struct OmniVoiceClient {
    agent: ureq::Agent,
    settings_url: String,
    token: Option<String>,
}

impl Default for OmniVoiceClient {
    fn default() -> Self {
        Self::with_base_url(DEFAULT_BASE_URL).expect("valid OmniVoice default")
    }
}

impl OmniVoiceClient {
    pub fn with_base_url(base_url: &str) -> Result<Self, ClientError> {
        let agent = agent();
        let origin = base_origin(&agent, base_url)?;
        Ok(Self {
            agent,
            settings_url: format!("{origin}/api/settings?profile=folio"),
            token: None,
        })
    }

    pub fn with_engine_token(mut self, token: &str) -> Result<Self, ClientError> {
        self.token = Some(credential(token)?);
        Ok(self)
    }

    fn request(&self, method: &str) -> ureq::Request {
        let mut req = self
            .agent
            .request(method, &self.settings_url)
            .set("Accept", "application/json");
        if let Some(token) = &self.token {
            req = req.set("X-OmniSpeak-Engine-Token", token);
        }
        req
    }

    fn profile(result: Result<ureq::Response, ureq::Error>) -> Result<VoiceProfile, ClientError> {
        let profile: VoiceProfile = decode(result)?;
        if profile.profile_id != "folio" {
            return Err(ClientError::Response(std::io::ErrorKind::InvalidData));
        }
        Ok(profile)
    }

    pub fn get_settings(&self) -> Result<VoiceProfile, ClientError> {
        Self::profile(self.request("GET").call())
    }

    /// Send only caller-supplied keys. JSON null removes an override.
    pub fn update_settings(&self, patch: &VoiceSettings) -> Result<VoiceProfile, ClientError> {
        Self::profile(self.request("PATCH").send_json(patch))
    }
}
