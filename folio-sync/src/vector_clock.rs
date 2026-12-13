use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CausalOrder {
    Equal,
    Before,
    After,
    Concurrent,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct VectorClock(pub BTreeMap<String, u64>);

impl VectorClock {
    /// Advance this peer before recording a local revision.
    /// Exhaustion panics rather than reusing a revision number.
    pub fn tick(&mut self, peer_id: &str) {
        let counter = self.0.entry(peer_id.to_owned()).or_default();
        *counter = counter.checked_add(1).expect("vector clock exhausted");
    }

    pub fn merge(&mut self, other: &Self) {
        for (peer, &remote) in &other.0 {
            let counter = self.0.entry(peer.clone()).or_default();
            *counter = (*counter).max(remote);
        }
    }

    pub fn compare(&self, other: &Self) -> CausalOrder {
        let earlier = other.0.iter().any(|(k, v)| self.0.get(k).unwrap_or(&0) < v);
        let later = self.0.iter().any(|(k, v)| other.0.get(k).unwrap_or(&0) < v);
        match (earlier, later) {
            (false, false) => CausalOrder::Equal,
            (true, false) => CausalOrder::Before,
            (false, true) => CausalOrder::After,
            (true, true) => CausalOrder::Concurrent,
        }
    }
}
