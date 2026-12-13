use crate::transport::DeltaFrame;
use crate::vector_clock::{CausalOrder, VectorClock};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::collections::btree_map::Entry;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SheetCellEdit {
    pub sheet_id: String,
    pub row: u32,
    pub col: u32,
    pub raw: String,
    pub display: String,
    pub author: String,
    pub clock: VectorClock,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct WriteParagraphEdit {
    pub section_id: String,
    pub text: String,
    pub author: String,
    pub clock: VectorClock,
}

/// A translucent RGBA overlay containing the peer's complete cell revision.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct IsolatedSheetLayer {
    pub tint_rgba: [u8; 4],
    pub edit: SheetCellEdit,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CounterfactualFork {
    pub section_id: String,
    pub text: String,
    pub author: String,
    pub clock: VectorClock,
}

/// Canonical values and reviewable alternatives on one peer.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MergeOutcome {
    workspace_id: String,
    pub clock: VectorClock,
    pub cells: BTreeMap<(String, u32, u32), SheetCellEdit>,
    pub paragraphs: BTreeMap<String, WriteParagraphEdit>,
    pub sheet_layers: Vec<IsolatedSheetLayer>,
    pub paragraph_forks: Vec<CounterfactualFork>,
}

impl MergeOutcome {
    pub fn new(workspace_id: impl Into<String>) -> Self {
        Self {
            workspace_id: workspace_id.into(),
            clock: VectorClock::default(),
            cells: BTreeMap::new(),
            paragraphs: BTreeMap::new(),
            sheet_layers: Vec::new(),
            paragraph_forks: Vec::new(),
        }
    }

    /// Apply local edits first to establish this peer's canonical layer. A
    /// duplicate delivery is harmless. Validate the entire frame before edits.
    pub fn apply_frame(&mut self, frame: &DeltaFrame) -> Result<(), String> {
        frame.verify()?;
        if frame.workspace_id != self.workspace_id {
            return Err("frame belongs to another workspace".into());
        }
        // Advancing over a missing frame would also advance the pull cursor
        // past its unrelated cells and paragraphs. Leave state intact for retry.
        for (peer, &revision) in &frame.clock.0 {
            let required = if peer == &frame.sender_peer {
                revision - 1
            } else {
                revision
            };
            if self.clock.0.get(peer).copied().unwrap_or(0) < required {
                return Err("frame is missing a causal predecessor".into());
            }
        }
        for edit in &frame.sheet_edits {
            let key = (edit.sheet_id.clone(), edit.row, edit.col);
            let slot = self.cells.entry(key);
            if merge_edit(
                slot,
                edit,
                &edit.clock,
                |e| &mut e.clock,
                |a, b| a.raw == b.raw && a.display == b.display,
            ) {
                let layer = IsolatedSheetLayer {
                    tint_rgba: [124, 98, 220, 88],
                    edit: edit.clone(),
                };
                if !self.sheet_layers.contains(&layer) {
                    self.sheet_layers.push(layer);
                }
            }
        }
        for edit in &frame.write_edits {
            let slot = self.paragraphs.entry(edit.section_id.clone());
            if merge_edit(
                slot,
                edit,
                &edit.clock,
                |e| &mut e.clock,
                |a, b| a.text == b.text,
            ) {
                let fork = CounterfactualFork {
                    section_id: edit.section_id.clone(),
                    text: edit.text.clone(),
                    author: edit.author.clone(),
                    clock: edit.clock.clone(),
                };
                if !self.paragraph_forks.contains(&fork) {
                    self.paragraph_forks.push(fork);
                }
            }
        }
        self.clock.merge(&frame.clock);
        Ok(())
    }
}

/// Return true if the caller must materialize the incoming revision as an
/// alternative. Equal-clock disagreements are also preserved defensively.
fn merge_edit<K: Ord, E: Clone>(
    slot: Entry<'_, K, E>,
    incoming: &E,
    incoming_clock: &VectorClock,
    clock: impl Fn(&mut E) -> &mut VectorClock,
    same_value: impl Fn(&E, &E) -> bool,
) -> bool {
    match slot {
        Entry::Vacant(entry) => {
            entry.insert(incoming.clone());
        }
        Entry::Occupied(mut entry) => {
            let local = entry.get_mut();
            match incoming_clock.compare(clock(local)) {
                CausalOrder::After => *local = incoming.clone(),
                CausalOrder::Before => {}
                CausalOrder::Equal | CausalOrder::Concurrent => {
                    if !same_value(local, incoming) {
                        return true;
                    }
                    clock(local).merge(incoming_clock);
                }
            }
        }
    }
    false
}
