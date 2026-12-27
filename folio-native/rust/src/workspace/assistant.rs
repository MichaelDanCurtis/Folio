//! Checks shared by proposals and their eventual application. The engine
//! repeats them inside the same dispatch that commits the grouped edit.
use super::{address, parse_address, text, Core};
use crate::{office, tables::Area};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};

impl Core {
    /// Give assistant reads source coordinates and formula provenance. Keep
    /// the lighter read_range used when resolving document blocks for export.
    pub(super) fn source_range(&self, id: &str, range: &str) -> Result<Value, String> {
        let mut data = self.read_range(id, range)?;
        let area = Area::parse(range)?;
        let sheet = self.workspace["sheets"]
            .as_array()
            .unwrap()
            .iter()
            .find(|sheet| sheet["id"] == id)
            .ok_or("Source worksheet no longer exists")?;
        let mut formulas = serde_json::Map::new();
        let mut errors = Vec::new();
        for row in area.top..=area.bottom {
            for column in area.left..=area.right {
                let at = address(row, column);
                if let Some(formula) = sheet["cells"][&at].as_str().filter(|s| s.starts_with('=')) {
                    formulas.insert(at.clone(), json!(formula));
                }
                if self.calculator.cell_errors[id][&at] == true {
                    errors.push(at);
                }
            }
        }
        data["workspaceId"] = self.workspace["id"].clone();
        data["calculationGeneration"] = json!(self.calculator.generation);
        data["formulas"] = Value::Object(formulas);
        data["errorCells"] = json!(errors);
        Ok(data)
    }

    /// Evaluate one isolated candidate. Checking a proposal must not consume an
    /// Undo slot, publish calculated values, or advance the live generation.
    pub(super) fn assistant_candidate(
        &self,
        proposal: &Value,
        preview: bool,
    ) -> Result<(Value, Option<Value>), String> {
        self.check_assistant_targets(proposal)?;
        let next = self.proposed(proposal)?;
        // Do not present a draft whose exact text journal cannot be undone.
        // Apply checks it again through the normal document history path.
        if let Some(exact) = proposal.get("textEdits").filter(|_| preview) {
            crate::document_bookmarks::inverse_edits(
                &self.workspace["document"],
                &next["document"],
                exact,
            )?;
        }
        let Some(cells) = proposal["cells"].as_array().filter(|c| !c.is_empty()) else {
            return Ok((next, None));
        };
        if !preview
            && next["sheets"].as_array().unwrap().iter().all(|s| {
                s["extendedDataValidations"] != true
                    && crate::data_validation::rules(s).next().is_none()
            })
        {
            return Ok((next, None));
        }
        let mut calc = crate::calculation::WorkbookCalculator::default();
        calc.names = self.calculator.names.clone();
        calc.clock_override = self.calculator.clock;
        calc.sync_calendar(&next["sheets"], self.calculator.date1904);
        if calc.error.is_some() || self.calculator.error.is_some() {
            return Err("Resolve the workbook calculation error before changing cells.".into());
        }
        let mut inputs: HashMap<&str, HashSet<String>> = HashMap::new();
        for cell in cells {
            let id = text(cell, "sheetId")?;
            let at = text(cell, "address")?.to_uppercase();
            // Proposals have no validation override. Even an explicit
            // allowInvalid field must not silence a stop or warning prompt.
            let entry = json!({"sheetId":id,"address":at});
            let checked = crate::data_validation::check_with(
                &next,
                &entry,
                self.calculator.date1904,
                Some(&mut calc),
            )?;
            super::entry_allowed(&checked, &entry).map_err(|e| format!("{id}!{at} — {e}"))?;
            if preview {
                inputs.entry(id).or_default().insert(at);
            }
        }
        let effects = preview.then(|| self.assistant_effects(&next, &calc, &inputs));
        Ok((next, effects))
    }

    /// Scan populated results, including removed spill followers. Count the
    /// full impact but send only a bounded sample to the review panel. Errors
    /// take priority, followed by dependent results, then direct inputs.
    fn assistant_effects(
        &self,
        next: &Value,
        calc: &crate::calculation::WorkbookCalculator,
        inputs: &HashMap<&str, HashSet<String>>,
    ) -> Value {
        const LIMIT: usize = 20;
        let mut buckets = [Vec::new(), Vec::new(), Vec::new()];
        let mut count = 0;
        let mut errors = 0;
        for sheet in next["sheets"].as_array().unwrap() {
            let id = sheet["id"].as_str().unwrap();
            let before = &self.calculator.values[id];
            let after = &calc.values[id];
            let added = after
                .as_object()
                .into_iter()
                .flat_map(|m| m.keys())
                .filter(|at| before.get(*at).is_none());
            let existing = before.as_object().into_iter().flat_map(|m| m.keys());
            for at in existing.chain(added) {
                let was_error = self.calculator.cell_errors[id][at] == true;
                let is_error = calc.cell_errors[id][at] == true;
                if before[at] == after[at] && was_error == is_error {
                    continue;
                }
                count += 1;
                let direct = inputs.get(id).is_some_and(|set| set.contains(at));
                let priority = if is_error {
                    errors += 1;
                    0
                } else if !direct {
                    1
                } else {
                    2
                };
                let bucket = &mut buckets[priority];
                if bucket.len() < LIMIT {
                    bucket.push(json!({
                        "sheetId":id,"sheetName":sheet["name"],"address":at,
                        "before":before[at],"after":after[at],
                        "beforeError":was_error,"afterError":is_error,"direct":direct,
                    }));
                }
            }
        }
        let changes: Vec<Value> = buckets.into_iter().flatten().take(LIMIT).collect();
        json!({"count":count,"errors":errors,"changes":changes})
    }

    pub(super) fn check_assistant_targets(&self, p: &Value) -> Result<(), String> {
        if p.get("_calculationGeneration")
            .is_some_and(|g| g.as_u64() != Some(self.calculator.generation))
        {
            return Err(
                "The workbook recalculated. Review the current figures before applying changes."
                    .into(),
            );
        }
        if [
            "replaceDocument",
            "appendParagraphs",
            "document",
            "linkedBlock",
        ]
        .iter()
        .any(|key| p.get(*key).is_some())
        {
            if let Some(id) = self.workspace["officeDocument"]["packageId"].as_str() {
                let pkg = self.packages.get(id).ok_or("Document source unavailable")?;
                if crate::docx_revisions::protection(pkg)? {
                    return Err(
                        "This document has enforced editing protection. No changes were made."
                            .into(),
                    );
                }
            }
        }
        let Some(changes) = p.get("cells") else {
            return Ok(());
        };
        let changes = changes.as_array().ok_or("Invalid cell changes")?;
        if changes.len() > 10_000 {
            return Err("Too many cell changes".into());
        }
        let sheets = self.workspace["sheets"].as_array().ok_or("No sheets")?;
        let mut targets: HashMap<usize, HashSet<(usize, usize)>> = HashMap::new();
        for cell in changes {
            let id = text(cell, "sheetId")?;
            let index = sheets
                .iter()
                .position(|s| s["id"] == id)
                .ok_or("Sheet does not exist")?;
            let (row, column) = parse_address(&text(cell, "address")?.to_uppercase())?;
            if !targets.entry(index).or_default().insert((row, column)) {
                return Err("A proposal cannot change the same cell twice.".into());
            }
            if self.calculator.is_spill_cell(index, row, column)? {
                return Err("A spilled result cannot be edited individually.".into());
            }
        }
        for (index, cells) in targets {
            let sheet = &sheets[index];
            let touches = |range: &str| -> Result<bool, String> {
                let area = Area::parse(range)?;
                Ok(cells.iter().any(|&(r, c)| area.contains(r, c)))
            };
            for range in sheet["arrayFormulas"]
                .as_object()
                .into_iter()
                .flat_map(|m| m.values())
            {
                if touches(range.as_str().ok_or("Invalid array range")?)? {
                    return Err("An array formula cannot be edited one cell at a time.".into());
                }
            }
            let Some(path) = sheet["officePath"].as_str() else {
                continue;
            };
            let pkg = self.workspace["officeWorkbook"]["packageId"]
                .as_str()
                .and_then(|id| self.packages.get(id))
                .ok_or("Workbook source unavailable")?;
            // Parse once per affected sheet, not once per proposed cell.
            let doc = office::parse(pkg.text(path)?)?;
            if office::child(doc.root_element(), "sheetProtection").is_some() {
                return Err("The target worksheet is protected. No changes were made.".into());
            }
            for node in doc
                .descendants()
                .filter(|node| node.is_element() && node.tag_name().name() == "f")
            {
                if matches!(node.attribute("t"), Some("array" | "dataTable"))
                    && touches(
                        node.attribute("ref")
                            .ok_or("Missing array or data table range")?,
                    )?
                {
                    return Err("The target belongs to an array formula or data table.".into());
                }
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn before_and_after_totals_do_not_change_the_document_until_apply() {
        let mut c = Core::new();
        let before = c.workspace.clone();
        let generation = c.calculator.generation;
        let p = c
            .dispatch(json!({"op":"propose","proposal":{
                "baseRevision":before["revision"],"summary":"Revise the plan",
                "appendParagraphs":["Revised plan is 20600."],
                "_calculationPreview":{"count":9999},
                "cells":[{"sheetId":"budget","address":"b4","value":"3000"}]
            }}))
            .unwrap();
        assert_eq!(c.workspace, before);
        assert_eq!(c.calculator.generation, generation);
        assert_eq!(c.calculator.values["budget"]["B9"], 20000.0);
        let results = &p["_calculationPreview"];
        assert_eq!(results["errors"], 0);
        let changed = results["changes"].as_array().unwrap();
        assert_eq!(results["count"], changed.len());
        let total = changed.iter().find(|r| r["address"] == "B9").unwrap();
        assert_eq!(total["direct"], false);
        assert_eq!(total["before"], 20000.0);
        assert_eq!(total["after"], 20600.0);
        assert!(changed
            .iter()
            .any(|r| r["direct"] == true && r["address"] == "B4"));
        let applied = c.dispatch(json!({"op":"apply","proposal":p})).unwrap();
        assert_eq!(applied["calculated"]["budget"]["B9"], total["after"]);
        assert_ne!(applied["workspace"]["document"], before["document"]);
        let undo = c.dispatch(json!({"op":"undo"})).unwrap();
        assert_eq!(undo["workspace"]["document"], before["document"]);
        assert_eq!(undo["calculated"]["budget"]["B9"], 20000.0);
    }

    #[test]
    fn preview_counts_all_effects_prioritizes_errors_and_reports_vanished_spills() {
        let mut c = Core::new();
        let mut cells = (1..=24)
            .map(|row| json!({"sheetId":"budget","address":format!("M{row}"),"value":"=$L$1*2"}))
            .collect::<Vec<_>>();
        for (at, value) in [("L1", "3"), ("O1", "=SEQUENCE(L1)"), ("P1", "=5/(L1-1)")] {
            cells.push(json!({"sheetId":"budget","address":at,"value":value}));
        }
        c.dispatch(json!({"op":"cells","cells":cells})).unwrap();
        assert_eq!(c.calculator.values["budget"]["O3"], 3.0);
        let p = c
            .dispatch(json!({"op":"propose","proposal":{
                "baseRevision":c.workspace["revision"],"summary":"Shrink the series",
                "cells":[{"sheetId":"budget","address":"L1","value":"1"}]
            }}))
            .unwrap();
        let impact = &p["_calculationPreview"];
        // One direct change, 24 formulas, two removed followers and one error.
        assert_eq!(impact["count"], 28);
        assert_eq!(impact["changes"].as_array().unwrap().len(), 20);
        assert_eq!(impact["errors"], 1);
        assert_eq!(impact["changes"][0]["address"], "P1");
        assert_eq!(impact["changes"][0]["afterError"], true);
        assert_eq!(impact["changes"][0]["after"], "#DIV/0!");
        assert_eq!(c.calculator.values["budget"]["O3"], 3.0);
        assert_ne!(c.calculator.cell_errors["budget"]["P1"], true);
    }

    #[test]
    fn proposal_cannot_bypass_validation_and_checks_the_whole_candidate() {
        let mut c = Core::new();
        c.dispatch(
            json!({"op":"dataValidation","sheetId":"budget","baseRevision":c.workspace["revision"],
            "range":"H1:H2","action":"set","rule":{"type":"whole","operator":"lessThanOrEqual",
            "formula1":"$G$1","showErrorMessage":true,"errorStyle":"warning"}}),
        )
        .unwrap();
        let before = c.workspace.clone();
        let mut proposal = json!({
            "baseRevision":before["revision"],"summary":"Check limits","appendParagraphs":["New plan"],
            "allowInvalid":true,
            "cells":[{"sheetId":"budget","address":"G1","value":"10"},
                     {"sheetId":"budget","address":"H1","value":"5"},
                     {"sheetId":"budget","address":"h2","value":"11","allowInvalid":true}]
        });
        let edit = json!({"op":"apply","proposal":proposal});
        for req in [
            json!({"op":"propose","proposal":proposal}),
            edit.clone(),
            json!({"op":"prepareLayoutEdit","edit":edit}),
        ] {
            let error = c.dispatch(req).unwrap_err();
            assert!(error.contains("H2"), "{error}");
            assert_eq!(before, c.workspace);
        }
        proposal["cells"][0]["value"] = json!("11");
        let checked = c
            .dispatch(json!({"op":"propose","proposal":proposal}))
            .unwrap();
        c.dispatch(json!({"op":"apply","proposal":checked}))
            .unwrap();
        assert_eq!(c.calculator.values["budget"]["H2"], 11.0);
    }

    #[test]
    fn recalculation_invalidates_an_approved_revision_even_in_a_layout_edit() {
        let mut c = Core::new();
        let range = c
            .dispatch(json!({"op":"readRange","sheetId":"budget","range":"B9:C9"}))
            .unwrap();
        assert_eq!(range["workspaceId"], c.workspace["id"]);
        assert!(range["formulas"]["B9"].as_str().unwrap().starts_with('='));
        assert_eq!(range["rows"][0][0], 20000.0);
        let proposed = c.dispatch(json!({"op":"propose","proposal":{
            "baseRevision":c.workspace["revision"],"summary":"Explain the total",
            "appendParagraphs":["Total 20,000"],"cells":[{"sheetId":"budget","address":"C4","value":"123"}]
        }})).unwrap();
        assert_eq!(
            range["calculationGeneration"],
            proposed["_calculationGeneration"]
        );
        let before = c.workspace.clone();
        c.dispatch(json!({"op":"recalculate"})).unwrap();
        assert_eq!(before["revision"], c.workspace["revision"]);
        let edit = json!({"op":"apply","proposal":proposed});
        for op in [edit.clone(), json!({"op":"prepareLayoutEdit","edit":edit})] {
            assert!(c.dispatch(op).unwrap_err().contains("recalculated"));
            assert_eq!(before, c.workspace);
        }
    }

    #[test]
    fn protected_office_targets_reject_the_whole_mixed_edit() {
        for format in ["docx", "xlsx"] {
            let mut c = Core::new();
            let mut pkg = if format == "docx" {
                let mut p = crate::docx::new_package();
                let types=p.text("[Content_Types].xml").unwrap().replace("</Types>","<Override PartName=\"/word/settings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml\"/></Types>");
                p.set("[Content_Types].xml", types);
                p.set("word/settings.xml",r#"<w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:documentProtection w:edit="readOnly" w:enforcement="1"/></w:settings>"#.into());
                p
            } else {
                let mut p = office::Package::from_bytes(
                    crate::xlsx::export(
                        &c.workspace["sheets"],
                        &c.calculator.values,
                        &c.calculator.cell_errors,
                        None,
                        None,
                    )
                    .unwrap(),
                )
                .unwrap();
                let sheets = crate::xlsx::import(&p).unwrap().0;
                let path = sheets[0]["officePath"].as_str().unwrap();
                let xml = p
                    .text(path)
                    .unwrap()
                    .replace("</sheetData>", "</sheetData><sheetProtection sheet=\"1\"/>");
                p.set(path, xml);
                p
            };
            pkg.original = pkg.bytes().unwrap();
            c.import_office_package(pkg, format).unwrap();
            let before = c.workspace.clone();
            let proposal = json!({"baseRevision":before["revision"],"summary":"Mixed edit","appendParagraphs":["Variance"],"cells":[
                {"sheetId":before["sheets"][0]["id"],"address":"A1","value":"7"}
            ]});
            for op in ["propose", "apply"] {
                assert!(c
                    .dispatch(json!({"op":op,"proposal":proposal}))
                    .unwrap_err()
                    .contains("protect"));
                assert_eq!(c.workspace, before);
            }
        }
    }
}
