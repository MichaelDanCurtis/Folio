use super::{DialecticNote, FolioApp};
use folio_sync::conflict::{SheetCellEdit, WriteParagraphEdit};
use folio_sync::scrub::scrub_secrets;
use folio_sync::{conflict::MergeOutcome, transport::DeltaFrame, vector_clock::CausalOrder};
use rune_sheet_layers::{CellFormatRole, CellValue, LayeredSheet, SheetLayer};
use serde_json::Value;
use std::collections::BTreeMap;

const LOCAL_PEER: &str = "darkbox-inferno";

fn scrubbed(text: &str) -> String {
    let mut value = Value::String(text.into());
    scrub_secrets(&mut value);
    value
        .as_str()
        .expect("scrubbing a string preserves its type")
        .into()
}

fn cell_value(edit: &SheetCellEdit, role: CellFormatRole) -> CellValue {
    CellValue {
        raw: edit.raw.clone(),
        display: edit.display.clone(),
        numeric: edit.raw.parse().or_else(|_| edit.display.parse()).ok(),
        formula: edit.raw.starts_with('=').then(|| edit.raw.clone()),
        provenance: Some(edit.author.clone()),
        role,
    }
}

impl FolioApp {
    fn bind_sync_workspace(&mut self) -> Result<(), String> {
        if self.workspace_path != self.sync_bundle {
            self.sync_merge = MergeOutcome::new(self.sync_workspace_id()?);
            self.sync_clock.clone_from(&self.sync_merge.clock);
            self.last_sync_summary.clear();
            self.sync_bundle.clone_from(&self.workspace_path);
        }
        Ok(())
    }

    fn sheet_at(&self, index: usize) -> &LayeredSheet {
        if self.active_sheet_tab == index {
            &self.sheet
        } else {
            &self.worksheet_store[index]
        }
    }

    fn sheet_at_mut(&mut self, index: usize) -> &mut LayeredSheet {
        if self.active_sheet_tab == index {
            &mut self.sheet
        } else {
            &mut self.worksheet_store[index]
        }
    }

    fn wire_sheet_name(&self, index: usize) -> &str {
        if index == 0 {
            "Sheet1"
        } else {
            &self.worksheet_names[index]
        }
    }

    fn sheet_index(&self, name: &str) -> Option<usize> {
        (0..self.worksheet_names.len()).find(|&i| self.wire_sheet_name(i) == name)
    }

    // Sheet coordinates are zero-based. Each worksheet syncs the editable
    // scenario it opened with; selecting a review layer is only a view change.
    fn local_sync_frame(&self, force_tick: bool) -> Result<Option<DeltaFrame>, String> {
        let mut clock = self.sync_clock.clone();
        clock.tick(LOCAL_PEER);
        let mut cells = Vec::new();
        for (i, layer_id) in self.sync_layer_ids.iter().enumerate() {
            let sheet_id = self.wire_sheet_name(i);
            let layer = self
                .sheet_at(i)
                .layers
                .iter()
                .find(|l| &l.id == layer_id)
                .ok_or_else(|| format!("Missing sync layer for {sheet_id}"))?;
            for (&(row, col), cell) in &layer.cells {
                let key = (
                    sheet_id.to_owned(),
                    u32::try_from(row).map_err(|e| e.to_string())?,
                    u32::try_from(col).map_err(|e| e.to_string())?,
                );
                let (raw, display) = (scrubbed(&cell.raw), scrubbed(&cell.display));
                if self
                    .sync_merge
                    .cells
                    .get(&key)
                    .is_some_and(|e| e.raw == raw && e.display == display)
                {
                    continue;
                }
                cells.push(SheetCellEdit {
                    sheet_id: key.0,
                    row: key.1,
                    col: key.2,
                    raw,
                    display,
                    author: LOCAL_PEER.into(),
                    clock: clock.clone(),
                });
            }
        }
        let mut paragraphs = Vec::new();
        let text = scrubbed(&self.doc_body.text);
        if self
            .sync_merge
            .paragraphs
            .get("doc_body")
            .is_none_or(|p| p.text != text)
        {
            paragraphs.push(WriteParagraphEdit {
                section_id: "doc_body".into(),
                text,
                author: LOCAL_PEER.into(),
                clock: clock.clone(),
            });
        }
        if !force_tick && cells.is_empty() && paragraphs.is_empty() {
            return Ok(None);
        }
        DeltaFrame::new(
            self.sync_workspace_id()?,
            LOCAL_PEER,
            clock,
            cells,
            paragraphs,
        )
        .map(Some)
    }

    pub(super) fn record_local_tick(&mut self) -> Result<(), String> {
        self.bind_sync_workspace()?;
        let frame = self
            .local_sync_frame(true)?
            .expect("explicit tick always produces a frame");
        self.sync_merge.apply_frame(&frame)?;
        self.sync_clock.clone_from(&self.sync_merge.clock);
        self.last_sync_summary = format!(
            "Local tick · {} cell edits, {} Write edits",
            frame.sheet_edits.len(),
            frame.write_edits.len()
        );
        self.local_sync_outbox.push(frame);
        Ok(())
    }

    pub(super) fn merge_peer_frame(&mut self, frame: DeltaFrame) -> Result<(), String> {
        frame.verify()?;
        if frame.workspace_id != self.sync_workspace_id()? {
            return Err("Frame belongs to another workspace".into());
        }
        if frame.sender_peer == LOCAL_PEER {
            return Err("Expected a remote peer frame".into());
        }
        self.bind_sync_workspace()?;
        if matches!(
            frame.clock.compare(&self.sync_clock),
            CausalOrder::Equal | CausalOrder::Before
        ) {
            return Ok(());
        }
        if frame.clock.0.get(LOCAL_PEER).copied().unwrap_or(0)
            > self.sync_clock.0.get(LOCAL_PEER).copied().unwrap_or(0)
        {
            return Err("Frame refers to an unknown local revision".into());
        }
        for cell in &frame.sheet_edits {
            let i = self
                .sheet_index(&cell.sheet_id)
                .ok_or_else(|| format!("Unknown worksheet: {}", cell.sheet_id))?;
            let sheet = self.sheet_at(i);
            if cell.row as usize >= sheet.row_count || cell.col as usize >= sheet.col_headers.len()
            {
                return Err(format!("Cell outside {}", cell.sheet_id));
            }
        }
        if frame.write_edits.iter().any(|p| p.section_id != "doc_body") {
            return Err("Unknown OmniWrite section".into());
        }

        // Stage unsent editor changes first so an arriving frame cannot replace
        // them. Commit neither clock nor UI if the peer is missing a predecessor.
        let local = self.local_sync_frame(false)?;
        let mut merged = self.sync_merge.clone();
        if let Some(local) = &local {
            merged.apply_frame(local)?;
        }
        let layer_count = merged.sheet_layers.len();
        let fork_count = merged.paragraph_forks.len();
        merged.apply_frame(&frame)?;
        for edit in &frame.sheet_edits {
            let key = (edit.sheet_id.clone(), edit.row, edit.col);
            let accepted = &merged.cells[&key];
            if accepted != edit {
                continue;
            }
            let i = self.sheet_index(&edit.sheet_id).expect("validated sheet");
            let layer_id = self.sync_layer_ids[i].clone();
            let sheet = self.sheet_at_mut(i);
            let layer = sheet
                .layers
                .iter_mut()
                .find(|l| l.id == layer_id)
                .expect("validated local layer");
            let coords = (edit.row as usize, edit.col as usize);
            let old = layer.cells.get(&coords);
            if old.is_none_or(|v| {
                scrubbed(&v.raw) != edit.raw || scrubbed(&v.display) != edit.display
            }) {
                let role = old.map(|v| v.role).unwrap_or_default();
                layer.cells.insert(coords, cell_value(edit, role));
                if i == self.active_sheet_tab
                    && self.sheet.selected == coords
                    && self.sheet.active().is_some_and(|l| l.id == layer_id)
                {
                    self.sync_formula_bar_to_selection();
                }
            }
        }
        for edit in &frame.write_edits {
            if merged.paragraphs[&edit.section_id] == *edit
                && scrubbed(&self.doc_body.text) != edit.text
            {
                self.doc_body.replace_text(edit.text.clone());
            }
        }
        for (index, layer) in merged.sheet_layers.iter().enumerate().skip(layer_count) {
            let edit = &layer.edit;
            let i = self.sheet_index(&edit.sheet_id).expect("validated sheet");
            let [r, g, b, a] = layer.tint_rgba;
            self.sheet_at_mut(i).layers.push(SheetLayer {
                id: format!("sync-conflict-{index}"),
                name: format!("Onion-Skin · {}", edit.author),
                author: edit.author.clone(),
                visible: true,
                opacity: f32::from(a) / 255.0,
                tint_hex: u32::from_be_bytes([0, r, g, b]),
                cells: BTreeMap::from([(
                    (edit.row as usize, edit.col as usize),
                    cell_value(edit, CellFormatRole::Normal),
                )]),
            });
        }
        for fork in &merged.paragraph_forks[fork_count..] {
            self.dialectic_notes.push(DialecticNote {
                agent: fork.author.clone(),
                role_badge: "FORK".into(),
                accent_hex: 0x6D28D9,
                headline: "Counterfactual fork".into(),
                detail: fork.text.clone(),
                provenance: fork.section_id.clone(),
            });
        }
        if let Some(local) = local {
            self.local_sync_outbox.push(local);
        }
        self.sync_clock.clone_from(&merged.clock);
        self.last_sync_summary = format!(
            "Synced {} · {} Onion-Skin layers, {} Counterfactual forks",
            frame.sender_peer,
            merged.sheet_layers.len() - layer_count,
            merged.paragraph_forks.len() - fork_count
        );
        self.status_toast.clone_from(&self.last_sync_summary);
        self.sync_merge = merged;
        self.worksheet_store[self.active_sheet_tab] = self.sheet.clone();
        self.sync_cross_pillar_views();
        Ok(())
    }
}
