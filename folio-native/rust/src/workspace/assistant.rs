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
