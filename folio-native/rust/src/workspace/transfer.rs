//! One transfer spans two file tabs. Prepare the package and both undo entries
//! in disposable engines before changing either live engine.
use super::*;
use crate::office::Package;

impl Core {
    fn check_transfer_version(&self, key: &Value) -> Result<(), String> {
        if key["epoch"].as_u64() != Some(self.epoch)
            || key["id"] != self.workspace["id"]
            || key["revision"] != self.workspace["revision"]
        {
            return Err("A workbook changed. Review the transfer again.".into());
        }
        if self.layout.is_some() || self.goal_seek.is_some() {
            return Err("Finish the pending edit or Goal Seek before transferring a sheet.".into());
        }
        Ok(())
    }

    fn transfer_stage(&self) -> Self {
        let mut staged = Core {
            workspace: self.workspace.clone(),
            packages: self.packages.clone(),
            package_digests: self.package_digests.clone(),
            clipboard: self.clipboard.clone().filter(|s| !s.cut),
            format_brush: self.format_brush.clone(),
            layout_serial: self.layout_serial,
            scenario_source_serial: self.scenario_source_serial,
            goal_seek_serial: self.goal_seek_serial,
            ..Default::default()
        };
        staged.calculator.clock_override = self.calculator.clock;
        staged.sync(&ChangeSet::Structural);
        staged
    }

    fn checked_transfer_snapshot(&mut self) -> Result<Value, String> {
        // A whole-sheet edit can exceed the normal undo budget. Do not let it
        // displace the prior undo stack and leave the operation irreversible.
        if !self.history.can_undo() {
            return Err(
                "This sheet is too large to undo safely. Try copying a smaller range.".into(),
            );
        }
        if let Some(error) = &self.calculator.error {
            return Err(error.clone());
        }
        Ok(self.snapshot())
    }

    fn publish_transfer(&mut self, mut staged: Core) {
        let step = staged
            .history
            .pop_undo()
            .expect("checked transfer undo step");
        staged.history = std::mem::take(&mut self.history);
        staged.history.record(step);
        staged.release_unused_packages();
        *self = staged;
    }

    pub(crate) fn transfer_sheet(&mut self, target: &mut Self, r: &Value) -> Result<Value, String> {
        self.check_transfer_version(&r["source"])?;
        target.check_transfer_version(&r["target"])?;
        if self.calculator.date1904 != target.calculator.date1904 {
            return Err("These workbooks use different date systems. Transferring a sheet could change its dates.".into());
        }
        let before = crate::iteration::Settings::from_workspace(&self.workspace);
        let after = crate::iteration::Settings::from_workspace(&target.workspace);
        if (before.enabled || after.enabled) && before != after {
            return Err("The workbooks use different iteration settings. Match their calculation options first.".into());
        }
        let moving = match r["mode"].as_str() {
            Some("move") => true,
            Some("copy") => false,
            _ => return Err("Choose Move or Copy.".into()),
        };
        let mut source = Package::from_bytes(self.clipboard_package()?)?;
        let source_sheets = crate::xlsx::import(&source)?.0;
        let mut next = target.workspace.clone();
        let mut destination = if r["newWorkbook"] == true {
            if !target.is_blank() {
                return Err("The new workbook is no longer empty.".into());
            }
            next["sheets"] = json!([]);
            Package::from_bytes(crate::xlsx::export_spilled(
                &next["sheets"],
                &json!({}),
                &json!({}),
                &json!({}),
                None,
                None,
            )?)?
        } else {
            let pkg = Package::from_bytes(target.clipboard_package()?)?;
            let dest_sheets = crate::xlsx::import(&pkg)?.0;
            crate::xlsx_tables::bind_paths(&mut next["sheets"], &dest_sheets, true)?;
            pkg
        };
        let mut source_view = self.workspace.clone();
        crate::xlsx_tables::bind_paths(&mut source_view["sheets"], &source_sheets, true)?;
        let plan = crate::sheet_transfer::Plan::new(
            &source,
            &source_view,
            &destination,
            &next,
            r,
            moving,
        )?;
        let summary = plan.summary();
        if r["preview"] == true {
            return Ok(json!({"plan":summary}));
        }
        if r["approved"] != summary {
            return Err(
                "Review the destination and formulas before confirming this transfer.".into(),
            );
        }
        let sheet_id = plan.apply(&mut source, &mut destination, &mut next)?;
        let mut receiving = target.transfer_stage();
        receiving.commit_workbook_package(next, destination, true)?;
        let received = receiving.checked_transfer_snapshot()?;
        let mut removed = None;
        let mut result = json!({"plan":summary,"sheetId":sheet_id,"target":received});
        if moving {
            let mut sending = self.transfer_stage();
            sending.dispatch_pending(json!({"op":"structure","action":"delete",
                "sheetId":r["sheetId"],"baseRevision":self.workspace["revision"]}))?;
            if let Some(id) = sending.workspace["officeWorkbook"]["packageId"].as_str() {
                if self.workspace["officeWorkbook"]["packageId"] == id {
                    return Err("Cannot separate the old worksheet package safely.".into());
                }
                let pkg = sending
                    .packages
                    .get_mut(id)
                    .ok_or("Missing edited workbook.")?;
                plan.remove_parts(Arc::make_mut(pkg))?;
                let projection = crate::xlsx::import(pkg)?.0;
                let remaining = sending.workspace["sheets"].as_array().unwrap();
                if projection.as_array().unwrap().len() != remaining.len()
                    || remaining
                        .iter()
                        .enumerate()
                        .any(|(i, s)| projection[i]["name"] != s["name"])
                {
                    return Err(
                        "The original workbook could not be reopened after the move.".into(),
                    );
                }
                sending.file_states_cache = None;
            }
            result["source"] = sending.checked_transfer_snapshot()?;
            removed = Some(sending);
        }
        // UI transfers provide the target tab's private recovery file. Write
        // it atomically *before* removing anything from the live source.
        // If interrupted, recovery may show two copies, never neither.
        if let Some(path) = r.get("targetRecovery") {
            receiving
                .dispatch_pending(json!({"op":"save","path":path}))
                .map_err(|e| {
                    format!("Could not save destination recovery. Neither workbook changed. {e}")
                })?;
        }
        // Nothing fallible remains. Both engine locks are still held.
        target.publish_transfer(receiving);
        if let Some(sending) = removed {
            self.publish_transfer(sending);
        }
        Ok(result)
    }
}
