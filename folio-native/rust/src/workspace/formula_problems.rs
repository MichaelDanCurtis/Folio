//! Review typed cell errors without reinterpreting the original file.
//! Local repairs are proposed only for ambiguous decimal notation.
use super::{parse_address, text, Core};
use crate::{office, tables::Area};
use serde_json::{json, Value};

const PAGE: usize = 100;
const STALE: &str = "The workbook changed. Reopen Error Checking to review current values.";

/// A single decimal literal, optionally following one numeric A1 operand.
/// Never consider separators inside functions, strings, arrays or unions.
fn replacement(input: &str, sheet: &Value) -> Option<String> {
    let expression = input.strip_prefix('=')?.trim();
    if input.len() > 128 || !expression.is_ascii() {
        return None;
    }
    let literal = if expression.starts_with(|c: char| c.is_ascii_alphabetic() || c == '$') {
        let op = expression.find(['+', '-', '*', '/'])?;
        let start = expression[..op].trim();
        let original = start.strip_prefix('$').unwrap_or(start);
        let split = original.find(|c: char| !c.is_ascii_alphabetic())?;
        let (column, row) = original.split_at(split);
        let row = row.strip_prefix('$').unwrap_or(row);
        if column.is_empty() || !row.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        let reference = format!("{}{row}", column.to_ascii_uppercase());
        parse_address(&reference).ok()?;
        // Refer only to a numeric constant. A second selected correction
        // cannot alter the proposed value calculated for this one.
        if !sheet["cells"][&reference]
            .as_str()?
            .parse::<f64>()
            .ok()?
            .is_finite()
        {
            return None;
        }
        expression[op + 1..].trim()
    } else {
        expression
    };
    let literal = if literal.starts_with('(') {
        literal.strip_prefix('(')?.strip_suffix(')')?.trim()
    } else {
        literal
    };
    let (whole, fraction) = literal
        .strip_prefix(['-', '+'])
        .unwrap_or(literal)
        .split_once(',')?;
    if [whole, fraction]
        .iter()
        .any(|v| v.is_empty() || !v.bytes().all(|b| b.is_ascii_digit()))
    {
        return None;
    }
    Some(input.replacen(',', ".", 1))
}

impl Core {
    pub(super) fn error_counts(&self) -> Value {
        let counts: serde_json::Map<_, _> = self
            .calculator
            .cell_errors
            .as_object()
            .into_iter()
            .flatten()
            .filter_map(|(id, cells)| {
                let count = cells.as_object()?.len();
                (count > 0).then(|| (id.clone(), json!(count)))
            })
            .collect();
        Value::Object(counts)
    }

    fn problem_scope(&self, r: &Value) -> Result<usize, String> {
        if r["workspaceId"] != self.workspace["id"]
            || r["baseRevision"] != self.workspace["revision"]
            || r["baseEpoch"].as_u64() != Some(self.epoch)
            || r["calculationGeneration"].as_u64() != Some(self.calculator.generation)
        {
            return Err(STALE.into());
        }
        let id = text(r, "sheetId")?;
        self.workspace["sheets"]
            .as_array()
            .unwrap()
            .iter()
            .position(|s| s["id"] == id)
            .ok_or_else(|| STALE.to_string())
    }

    pub(super) fn formula_problems(&mut self, r: &Value) -> Result<Value, String> {
        let index = self.problem_scope(r)?;
        let id = text(r, "sheetId")?;
        let sheet = &self.workspace["sheets"][index];
        let mut positions = self.calculator.cell_errors[id]
            .as_object()
            .into_iter()
            .flat_map(|errors| errors.keys())
            .map(|a| Ok((parse_address(a)?, a.clone())))
            .collect::<Result<Vec<_>, String>>()?;
        positions.sort_unstable();
        let offset = r["offset"]
            .as_u64()
            .unwrap_or(0)
            .min(positions.len() as u64) as usize;
        let mut guarded = false;
        let mut regions = Vec::new();
        for range in sheet["mergedRanges"].as_array().into_iter().flatten() {
            regions.push(Area::parse(range.as_str().ok_or("Invalid merge")?)?);
        }
        for range in sheet["arrayFormulas"]
            .as_object()
            .into_iter()
            .flat_map(|x| x.values())
        {
            regions.push(Area::parse(range.as_str().ok_or("Invalid array formula")?)?);
        }
        if let Some(path) = sheet["officePath"].as_str() {
            let pkg = self.workspace["officeWorkbook"]["packageId"]
                .as_str()
                .and_then(|pid| self.packages.get(pid))
                .ok_or("Workbook source unavailable")?;
            let doc = office::parse(pkg.text(path)?)?;
            guarded = office::child(doc.root_element(), "sheetProtection").is_some();
            for f in doc
                .descendants()
                .filter(|n| n.is_element() && n.tag_name().name() == "f")
            {
                if matches!(f.attribute("t"), Some("array" | "dataTable" | "shared")) {
                    if let Some(range) = f.attribute("ref") {
                        regions.push(Area::parse(range)?);
                    }
                }
            }
        }
        let mut entries = vec![];
        for ((row, column), at) in positions.iter().skip(offset).take(PAGE) {
            let input = sheet["cells"][at].as_str().unwrap_or("");
            let error = self.calculator.values[id][at].clone();
            let mut item = json!({"address":at,"input":input,"error":error});
            if !guarded
                && error == "#ERROR!"
                && !regions.iter().any(|area| area.contains(*row, *column))
                && crate::tables::at(sheet, *row, *column).is_none()
                && !self.calculator.is_spill_cell(index, *row, *column)?
            {
                if let Some(fix) = replacement(input, sheet) {
                    if let Ok(result) = self.calculator.expression(id, at, &fix) {
                        if let Some(value) = result[0][0].as_f64().filter(|n| n.is_finite()) {
                            item["replacement"] = json!(fix);
                            item["value"] = json!(value);
                            if let Some(saved) = sheet["cached"][at].as_f64() {
                                item["savedValue"] = json!(saved);
                            }
                        }
                    }
                }
            }
            entries.push(item);
        }
        Ok(json!({"entries":entries,"offset":offset,"total":positions.len(),"protected":guarded}))
    }

    /// Rebuild the selected page against the live workbook before staging.
    /// Only an exact suggestion on this page can become an edit.
    pub(super) fn decimal_repairs(&mut self, r: &Value) -> Result<Value, String> {
        let page = self.formula_problems(r)?;
        let id = text(r, "sheetId")?;
        let chosen = r["selected"]
            .as_array()
            .filter(|v| !v.is_empty() && v.len() <= PAGE)
            .ok_or("Select at least one suggested correction on this page.")?;
        let mut edits = vec![];
        for selection in chosen {
            let item = page["entries"]
                .as_array()
                .unwrap()
                .iter()
                .find(|x| {
                    x["address"] == selection["address"]
                        && x["input"] == selection["input"]
                        && x["replacement"].is_string()
                        && x["replacement"] == selection["replacement"]
                        // A number can move one ULP when the desktop sends
                        // the JSON preview back. Only the newly calculated
                        // engine value is trusted for the actual edit.
                        && x["value"].as_f64().zip(selection["value"].as_f64())
                            .is_some_and(|(a,b)| a.is_finite() && b.is_finite()
                                && (a-b).abs() <= 2.0 * f64::EPSILON * a.abs().max(b.abs()))
                })
                .ok_or(STALE)?;
            edits.push(json!({"sheetId":id,"address":item["address"],"value":item["replacement"]}));
        }
        // Reuse the reviewed batch path for protection, data validation,
        // automatic row heights and one undoable transaction.
        Ok(json!({"op":"apply","proposal":{
            "summary":"Correct decimal separators","baseRevision":self.workspace["revision"],
            "_calculationGeneration":self.calculator.generation,"cells":edits
        }}))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::office::Package;

    fn setup(xml: &str, protect: bool) -> Core {
        let mut pkg =
            Package::from_bytes(include_bytes!("../../../test/fixtures/source.xlsx").to_vec())
                .unwrap();
        let path = "xl/worksheets/sheet2.xml";
        let original = pkg.text(path).unwrap();
        let start = original.find("<sheetData>").unwrap() + "<sheetData>".len();
        let end = original.find("</sheetData>").unwrap() + "</sheetData>".len();
        let guarded = if protect {
            r#"<sheetProtection sheet="1"/>"#
        } else {
            ""
        };
        pkg.set(
            path,
            format!(
                "{}{xml}</sheetData>{guarded}{}",
                &original[..start],
                &original[end..]
            ),
        );
        let mut c = Core::new();
        c.import_office_package(Package::from_bytes(pkg.bytes().unwrap()).unwrap(), "xlsx")
            .unwrap();
        c
    }

    fn read(c: &mut Core) -> Value {
        let r = json!({"op":"formulaProblems","workspaceId":c.workspace["id"],
            "sheetId":c.workspace["sheets"][1]["id"],"baseRevision":c.workspace["revision"],
            "baseEpoch":c.epoch, "calculationGeneration":c.calculator.generation});
        let page = c.dispatch(r.clone()).unwrap();
        let mut edit = r;
        edit["op"] = json!("repairDecimals");
        edit["selected"] = json!(page["entries"]
            .as_array()
            .unwrap()
            .iter()
            .filter(|e| e.get("replacement").is_some())
            .collect::<Vec<_>>());
        json!({"page":page,"edit":edit})
    }

    fn prepare(c: &mut Core, edit: &Value) -> Result<Value, String> {
        c.dispatch(json!({"op":"prepareLayoutEdit","edit":edit}))
    }

    fn commit(c: &mut Core, p: &Value) -> Value {
        let mut sizes = json!({});
        for (id, rows) in p["layoutRows"].as_object().unwrap() {
            sizes[id] = json!({});
            for row in rows.as_array().unwrap() {
                sizes[id][row.to_string()] = json!(20.0);
            }
        }
        c.dispatch(json!({"op":"commitLayoutEdit","token":p["layoutToken"],"sizes":sizes}))
            .unwrap()
    }

    const ROWS: &str = concat!(
        r#"<row r="2"><c r="A2"><v>-1.5</v></c><c r="B2"><f>A2-(-4,3)</f><v>2.8</v></c><c r="C2"><f>1/0</f></c>"#,
        r#"<c r="D2" t="inlineStr"><is><t>#N/A</t></is></c><c r="E2"><f>SUM(4,3)</f></c></row>"#,
        r#"<row r="10"><c r="A10"><v>2</v></c><c r="B10"><f>$A$10+(-2,5)</f><v>11</v></c></row>"#,
    );

    #[test]
    fn errors_in_grid_order_and_repair_with_one_undo() {
        let mut c = setup(ROWS, false);
        let id = c.workspace["sheets"][1]["id"].as_str().unwrap().to_owned();
        let before = c.snapshot();
        let info = read(&mut c);
        assert_eq!(c.snapshot(), before);
        let page = &info["page"];
        assert_eq!(page["total"], 3, "{info}");
        assert_eq!(before["cellErrorCounts"][&id], 3);
        let e = &page["entries"];
        assert_eq!(e[0]["address"], "B2");
        assert_eq!(e[0]["replacement"], "=A2-(-4.3)");
        assert_eq!(e[0]["value"], 2.8);
        assert_eq!(e[1]["error"], "#DIV/0!");
        assert!(e[1].get("replacement").is_none());
        assert_eq!(e[2]["address"], "B10");
        assert_eq!(e[2]["savedValue"], 11.0);
        assert_eq!(e[2]["value"], -0.5);
        let p = prepare(&mut c, &info["edit"]).unwrap();
        assert_eq!(c.workspace, before["workspace"]);
        let after = commit(&mut c, &p);
        assert_eq!(after["cellErrorCounts"][&id], 1);
        assert_eq!(after["calculated"][&id]["B2"], 2.8);
        assert_eq!(after["calculated"][&id]["B10"], -0.5);
        assert_eq!(after["calculated"][&id]["E2"], 7.0);
        let undo = c.dispatch(json!({"op":"undo"})).unwrap();
        assert_eq!(undo["workspace"]["sheets"], before["workspace"]["sheets"]);
        assert_eq!(undo["cellErrorCounts"], before["cellErrorCounts"]);
        let redo = c.dispatch(json!({"op":"redo"})).unwrap();
        assert_eq!(redo["calculated"], after["calculated"]);
    }

    #[test]
    fn rejects_stale_protected_duplicate_and_tampered_reviews() {
        let mut locked = setup(ROWS, true);
        let blocked = read(&mut locked);
        assert_eq!(blocked["page"]["protected"], true);
        assert_eq!(blocked["edit"]["selected"], json!([]));
        let mut c = setup(ROWS, false);
        let mut edit = read(&mut c)["edit"].clone();
        let first = edit["selected"][0].clone();
        for (k, v) in [
            ("value", json!(42)),
            ("input", json!("=B7")),
            ("replacement", json!("=D99")),
        ] {
            let mut fake = edit.clone();
            fake["selected"][0][k] = v;
            assert!(prepare(&mut c, &fake).is_err());
        }
        let mut twice = edit.clone();
        twice["selected"][1] = first.clone();
        assert!(prepare(&mut c, &twice).is_err());
        assert_eq!(c.workspace["sheets"][1]["cells"]["B2"], "=A2-(-4,3)");
        edit["selected"] = json!([first]);
        let p = prepare(&mut c, &edit).unwrap();
        c.dispatch(json!({"op":"cancelLayoutEdit","token":p["layoutToken"]}))
            .unwrap();
        assert_eq!(read(&mut c)["page"]["total"], 3);
        let p = prepare(&mut c, &edit).unwrap();
        commit(&mut c, &p);
        assert_eq!(c.workspace["sheets"][1]["cells"]["B10"], "=$A$10+(-2,5)");
        assert!(prepare(&mut c, &edit).is_err());
        let fresh = read(&mut c)["edit"].clone();
        c.dispatch(json!({"op":"recalculate"})).unwrap();
        assert!(prepare(&mut c, &fresh).is_err());
    }

    #[test]
    fn no_guessing_in_arguments_unions_strings_arrays_or_indirect_references() {
        let sheet = json!({"cells":{"A1":"1","A2":"=1+1","A3":"text"}});
        for f in [
            "=SUM(3,5)",
            r#"="3,5""#,
            "={3,5}",
            "=(A1,B2)",
            "=A2+(3,5)",
            "=A3*(2,5)",
            "=A1+3,5+6",
            "=TODAY()-(4,3)",
            "=Sheet1!A1-(-2,1)",
            "=4,",
            "=4,2,0",
            "=$$A1-3,4",
            "=1-2,3",
        ] {
            assert_eq!(replacement(f, &sheet), None, "{f}");
        }
        assert_eq!(
            replacement("=$A1 * (-3,25)", &sheet).as_deref(),
            Some("=$A1 * (-3.25)")
        );
    }

    #[test]
    fn errors_paginate_without_mutating_or_replaying_another_page() {
        let mut c = setup(ROWS, false);
        let id = c.workspace["sheets"][1]["id"].clone();
        let cells: Vec<_> = (20..=125)
            .map(|r| json!({"sheetId":id,"address":format!("A{r}"),"value":"=1/0"}))
            .collect();
        c.dispatch(json!({"op":"cells","cells":cells})).unwrap();
        let info = read(&mut c);
        assert_eq!(info["page"]["entries"].as_array().unwrap().len(), 100);
        let mut r = info["edit"].clone();
        r["offset"] = json!(100);
        assert!(prepare(&mut c, &r).is_err());
        r["op"] = json!("formulaProblems");
        let more = c.dispatch(r).unwrap();
        assert_eq!(more["total"], 109);
        assert_eq!(more["entries"].as_array().unwrap().len(), 9);
        assert_eq!(more["entries"][8]["address"], "A125");
    }
}
