//! Cut and Paste (X01.10). Cut saves a snapshot. Only Paste can change the
//! workbook, including the cells, incoming references and linked report blocks.
mod formula;
mod package;
use crate::{
    formula::{address, parse_address, COLS, ROWS},
    office::{attr, child, parse, Package},
    sheet_clipboard::Snapshot,
    tables::Area,
};
use serde_json::{json, Value};
use std::collections::HashSet;

const STALE: &str = "The cut selection is no longer current. Cut the cells again.";
const S: &str = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";

struct Move<'a> {
    sheets: &'a [Value],
    source: usize,
    target: usize,
    from: Area,
    to: Area,
    locals: HashSet<(usize, String)>,
}

pub(crate) fn check_area(pkg: &Package, sheet: &Value, area: Area) -> Result<(), String> {
    let path = sheet["officePath"]
        .as_str()
        .ok_or("Worksheet source missing")?;
    let doc = parse(pkg.text(path)?)?;
    let root = doc.root_element();
    if child(root, "sheetProtection").is_some() {
        return Err("Cannot move cells on a protected worksheet.".into());
    }
    for table in crate::tables::list(sheet) {
        if crate::tables::area(table)?.overlaps(area) {
            return Err("Cannot move cells in or across an Excel table.".into());
        }
    }
    for range in sheet["pivotRanges"].as_array().into_iter().flatten() {
        if Area::parse(range.as_str().ok_or("Invalid PivotTable range")?)?.overlaps(area) {
            return Err("Cannot move cells in or across a PivotTable.".into());
        }
    }
    for node in root.descendants().filter(|n| n.is_element()) {
        let tag = node.tag_name().name();
        let region = match tag {
            "mergeCell" | "autoFilter" | "hyperlink" => attr(node, "ref"),
            "inputCells" => attr(node, "r"),
            "dataValidation" | "conditionalFormatting" => {
                attr(node, "sqref").or_else(|| child(node, "sqref").and_then(|n| n.text()))
            }
            "f" if matches!(attr(node, "t"), Some("array" | "dataTable")) => {
                attr(node, "ref").or_else(|| node.parent().and_then(|n| attr(n, "r")))
            }
            _ => None,
        };
        if let Some(refs) = region {
            for range in refs.split_whitespace() {
                if Area::parse(range)?.overlaps(area) {
                    let kind = match tag {
                        "mergeCell" => "merged cells",
                        "autoFilter" => "a filtered region",
                        "inputCells" => "scenario inputs",
                        "hyperlink" => "hyperlinks",
                        "dataValidation" => "a validation rule",
                        "conditionalFormatting" => "conditional formatting",
                        _ => "an array or data-table formula",
                    };
                    return Err(format!(
                        "Cannot move cells in or across {kind}. Nothing moved."
                    ));
                }
            }
        }
    }
    Ok(())
}

impl<'a> Move<'a> {
    fn new(w: &'a Value, r: &Value, cut: &Snapshot) -> Result<Self, String> {
        if !cut.cut
            || r["token"] != cut.token
            || r["workspaceId"] != w["id"]
            || r["baseRevision"] != w["revision"]
            || w != &cut.workbook
        {
            return Err(STALE.into());
        }
        if r["mode"].as_str().is_some_and(|m| m != "all")
            || r["transpose"] == true
            || r["skipBlanks"] == true
            || r.get("text").is_some()
        {
            return Err(
                "Paste Special is unavailable for cut cells. Use Paste or copy instead.".into(),
            );
        }
        let sheets = w["sheets"].as_array().ok_or("Missing worksheets")?;
        let target = sheets
            .iter()
            .position(|s| s["id"] == r["sheetId"])
            .ok_or(STALE)?;
        let from = cut.area;
        let mut to = Area::parse(r["range"].as_str().ok_or("Select a destination")?)?;
        let (height, width) = (from.bottom - from.top, from.right - from.left);
        if to.bottom == to.top && to.left == to.right {
            to.bottom += height;
            to.right += width;
        }
        if to.bottom >= ROWS || to.right >= COLS {
            return Err("The moved cells would extend past the edge of the worksheet.".into());
        }
        if to.bottom - to.top != height || to.right - to.left != width {
            return Err(
                "Select one destination cell or a range the same size as the cut cells.".into(),
            );
        }
        if cut.sheet == target && to == from {
            return Err("Choose a different destination for the cut cells.".into());
        }
        check_area(&cut.package, &cut.projection[target], to)?;
        let locals = crate::xlsx_names::read(&cut.package, &cut.projection)
            .into_iter()
            .filter_map(|(name, index, _)| index.map(|i| (i, name.to_lowercase())))
            .collect();
        Ok(Self {
            sheets,
            source: cut.sheet,
            target,
            from,
            to,
            locals,
        })
    }

    fn name(&self, index: usize) -> &str {
        self.sheets[index]["name"].as_str().unwrap()
    }

    fn offset(&self, row: usize, col: usize) -> (usize, usize) {
        (
            self.to.top + (row - self.from.top),
            self.to.left + (col - self.from.left),
        )
    }

    fn encloses(&self, a: Area) -> bool {
        self.from.contains(a.top, a.left) && self.from.contains(a.bottom, a.right)
    }

    fn count_replaced(&self) -> usize {
        let sheet = &self.sheets[self.target];
        let mut count = 0;
        for r in self.to.top..=self.to.bottom {
            for c in self.to.left..=self.to.right {
                if self.source == self.target && self.from.contains(r, c) {
                    continue;
                }
                let a = address(r, c);
                if sheet["cells"][&a].as_str().is_some_and(|s| !s.is_empty())
                    || sheet["cellReviews"].get(&a).is_some()
                    || sheet["cellStyles"].get(&a).is_some()
                    || sheet["officeStyles"][&a].as_str().is_some_and(|s| s != "0")
                {
                    count += 1;
                }
            }
        }
        count
    }

    // Count stationary blocks pointing at the destination even when the
    // referenced cells are empty. The user should see that their report will
    // change. A block travelling with the source is not a destination conflict.
    fn document(&self, node: &mut Value) -> Result<usize, String> {
        let mut affected = 0;
        if node["type"] == "workbookBlock" {
            let source = node["attrs"]["sheetId"] == self.sheets[self.source]["id"];
            let target = node["attrs"]["sheetId"] == self.sheets[self.target]["id"];
            let text = node["attrs"]["range"]
                .as_str()
                .ok_or("Missing linked range")?;
            if text != "#REF!" {
                let a = Area::parse(text)?;
                if source && self.encloses(a) {
                    let (r1, c1) = self.offset(a.top, a.left);
                    let (r2, c2) = self.offset(a.bottom, a.right);
                    let range = if text.contains(':') {
                        format!("{}:{}", address(r1, c1), address(r2, c2))
                    } else {
                        address(r1, c1)
                    };
                    if node["attrs"]["title"] == format!("{} · {text}", self.name(self.source)) {
                        node["attrs"]["title"] =
                            json!(format!("{} · {range}", self.name(self.target)));
                    }
                    node["attrs"]["range"] = json!(range);
                    node["attrs"]["sheetId"] = self.sheets[self.target]["id"].clone();
                } else if source && self.from.overlaps(a) {
                    return Err(format!("This would split a linked report range ({text}). Move the entire range together."));
                } else if target && self.to.overlaps(a) {
                    affected += 1;
                }
            }
        }
        for child in node
            .get_mut("content")
            .and_then(Value::as_array_mut)
            .into_iter()
            .flatten()
        {
            affected += self.document(child)?;
        }
        Ok(affected)
    }

    fn transfer(&self, next: &mut Value) -> Result<usize, String> {
        // Clear both rectangles first, then read from the immutable source.
        // Iteration order must not matter for overlapping moves.
        for (i, area) in [(self.source, self.from), (self.target, self.to)] {
            for key in ["cells", "cached", "cellReviews"] {
                if let Some(values) = next["sheets"][i][key].as_object_mut() {
                    values.retain(|a, _| !parse_address(a).is_ok_and(|(r, c)| area.contains(r, c)));
                }
            }
        }
        for key in ["cells", "cellReviews"] {
            for (a, v) in self.sheets[self.source][key]
                .as_object()
                .into_iter()
                .flatten()
            {
                let (r, c) = parse_address(a)?;
                if !self.from.contains(r, c) {
                    continue;
                }
                let (row, col) = self.offset(r, c);
                let field = &mut next["sheets"][self.target][key];
                if field.is_null() {
                    *field = json!({})
                }
                field[address(row, col)] = v.clone();
            }
        }
        // Watches follow moved cells. A watch that already watches the
        // destination stays there, even when the moved cell has no watch.
        for a in crate::cell_watches::entries(&self.sheets[self.source]) {
            let (r, c) = parse_address(a)?;
            if self.from.contains(r, c) {
                next["sheets"][self.source]["cellWatches"]
                    .as_object_mut()
                    .unwrap()
                    .remove(a);
            }
        }
        for a in crate::cell_watches::entries(&self.sheets[self.source]) {
            let (r, c) = parse_address(a)?;
            if self.from.contains(r, c) {
                let (r, c) = self.offset(r, c);
                next["sheets"][self.target]["cellWatches"][address(r, c)] = json!(true);
            }
        }
        for (i, sheet) in self.sheets.iter().enumerate() {
            for (a, v) in sheet["cells"].as_object().into_iter().flatten() {
                let Some(expr) = v.as_str().filter(|s| s.starts_with('=')) else {
                    continue;
                };
                let (r, c) = parse_address(a)?;
                let (owner, dest) = if i == self.source && self.from.contains(r, c) {
                    let (row, col) = self.offset(r, c);
                    (self.target, address(row, col))
                } else if i == self.target && self.to.contains(r, c) {
                    continue;
                } else {
                    (i, a.clone())
                };
                let result = self
                    .rewrite(expr, i, owner)
                    .map_err(|e| format!("{}!{a}  {e}", self.name(i)))?;
                if result != expr {
                    next["sheets"][owner]["cells"][&dest] = json!(result);
                    if let Some(cache) = next["sheets"][owner]["cached"].as_object_mut() {
                        cache.remove(&dest);
                    }
                }
            }
        }
        self.document(&mut next["document"])
    }
}

fn selected(snapshot: Option<&Snapshot>) -> Result<&Snapshot, String> {
    snapshot.filter(|s| s.cut).ok_or_else(|| STALE.into())
}

pub fn preview(w: &Value, r: &Value, snapshot: Option<&Snapshot>) -> Result<Value, String> {
    let mv = Move::new(w, r, selected(snapshot)?)?;
    let affected = mv.document(&mut w["document"].clone())?;
    Ok(json!({
        "sheetName":mv.name(mv.target), "range":mv.to.text(),
        "replaceCount":mv.count_replaced(), "linkedCount":affected
    }))
}

pub fn apply(
    w: &Value,
    r: &Value,
    snapshot: Option<&Snapshot>,
) -> Result<(Value, Package), String> {
    let cut = selected(snapshot)?;
    let mv = Move::new(w, r, cut)?;
    if mv.count_replaced() > 0 && r["replace"] != true {
        return Err("Confirm replacing the destination before moving these cells.".into());
    }
    let mut next = w.clone();
    if mv.transfer(&mut next)? > 0 && r["replace"] != true {
        return Err("Confirm updating the linked report before moving these cells.".into());
    }
    let mut pkg = cut.package.clone();
    mv.move_records(&mut pkg, &cut.projection, &next["sheets"])?;
    Ok((next, pkg))
}
