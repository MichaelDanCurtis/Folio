use super::{Move, S};
use crate::{
    formula::{address, parse_address},
    office::{attr, child, esc, parse, raw, replace_ranges, Package},
    sheet_clipboard::{read_rows, write_rows, CellRecords},
    xlsx_styles::SheetStyleBases,
};
use serde_json::Value;

fn path(sheet: &Value) -> Result<&str, String> {
    sheet["officePath"]
        .as_str()
        .ok_or_else(|| "Worksheet source missing".into())
}

impl Move<'_> {
    // Names are part of the same package edit. Keep their scope, hidden flags
    // and other attributes, and rewrite only references in their definitions.
    fn names(&self, pkg: &mut Package) -> Result<(), String> {
        let path = "xl/workbook.xml";
        let xml = pkg.text(path)?;
        let doc = parse(xml)?;
        let mut edits = vec![];
        for n in doc
            .descendants()
            .filter(|n| n.has_tag_name((S, "definedName")))
        {
            let Some(expr) = n.text() else { continue };
            if attr(n, "name").is_some_and(|s| s.starts_with("_xlnm."))
                || crate::xlsx_names::refers_elsewhere(expr)
            {
                continue;
            }
            // A global name in a saved workbook normally uses a qualified
            // address. Do not infer a worksheet for a relative, global name.
            let scope = attr(n, "localSheetId")
                .and_then(|i| i.parse::<usize>().ok())
                .unwrap_or(usize::MAX);
            let changed = self.rewrite(expr, scope, scope)?;
            if expr != changed {
                edits.push((
                    n.range(),
                    crate::xlsx::fragment_inner(raw(xml, n), &esc(&changed))?,
                ));
            }
        }
        if !edits.is_empty() {
            pkg.set(path, replace_ranges(xml, edits));
        }
        Ok(())
    }

    fn check_dependents(
        &self,
        pkg: &Package,
        projection: &Value,
        after: &Value,
    ) -> Result<(), String> {
        for (i, sheet) in self.sheets.iter().enumerate() {
            let doc = parse(pkg.text(path(&projection[i])?)?)?;
            let protected = child(doc.root_element(), "sheetProtection").is_some();
            for n in doc.descendants().filter(|n| n.is_element()) {
                let tag = n.tag_name().name();
                if n.has_tag_name((S, "f")) {
                    if let Some(a) = n.parent().and_then(|p| attr(p, "r")) {
                        if sheet["cells"][a] != after[i]["cells"][a] {
                            if protected {
                                return Err(format!("A formula on the protected worksheet {} would change. Nothing moved.", self.name(i)));
                            }
                            if matches!(attr(n, "t"), Some("array" | "dataTable")) {
                                return Err(format!("An array or data-table formula at {}!{a} would change. Nothing moved.", self.name(i)));
                            }
                        }
                    }
                } else if matches!(tag, "formula" | "formula1" | "formula2" | "f") {
                    if let Some(text) = n.text() {
                        if self.rewrite(text, i, i)? != text {
                            return Err(
                                "A worksheet rule depends on the cut cells. Nothing moved.".into(),
                            );
                        }
                    }
                } else if tag == "hyperlink" {
                    if let Some(at) = attr(n, "location") {
                        if self.rewrite(at, i, i)? != at {
                            return Err(
                                "An internal hyperlink points to the cut cells. Nothing moved."
                                    .into(),
                            );
                        }
                    }
                }
            }
            for table in crate::tables::list(sheet) {
                for col in table["columns"].as_array().into_iter().flatten() {
                    for key in ["formula", "totalsFormula"] {
                        if let Some(expr) = col[key].as_str() {
                            if self.rewrite(expr, i, i)? != expr {
                                return Err(
                                    "A table formula depends on the cut cells. Nothing moved."
                                        .into(),
                                );
                            }
                        }
                    }
                }
            }
        }
        // A chart cache cannot be regenerated here. Refuse a move that
        // would leave the source reference pointing at the cleared cells.
        for (path, _) in pkg
            .entries
            .iter()
            .filter(|(path, _)| path.starts_with("xl/charts/") && path.ends_with(".xml"))
        {
            let doc = parse(pkg.text(path)?)?;
            for f in doc
                .descendants()
                .filter(|n| n.is_element() && n.tag_name().name() == "f")
            {
                if let Some(expr) = f.text() {
                    if self.rewrite(expr, self.source, self.source)? != expr {
                        return Err("A chart refers to the cut cells. Nothing moved.".into());
                    }
                }
            }
        }
        Ok(())
    }

    /// Lift the actual cell XML, not the grid's plain-text projection. Shared
    /// string IDs, rich text, the original XF and extension data are local to
    /// the workbook. Row/column defaults stay on the original axes.
    pub(super) fn move_records(
        &self,
        pkg: &mut Package,
        projection: &Value,
        after: &Value,
    ) -> Result<(), String> {
        self.check_dependents(pkg, projection, after)?;
        self.names(pkg)?;
        let src = path(&projection[self.source])?;
        let dst = path(&projection[self.target])?;
        // Split shared formula groups before their master or a follower can
        // change position. Other sheets expand via the normal patch path.
        for i in [self.source, self.target]
            .into_iter()
            .take(if src == dst { 1 } else { 2 })
        {
            let file = path(&projection[i])?;
            let expanded = crate::xlsx::expand_shared(pkg.text(file)?, &projection[i])?;
            pkg.set(file, expanded);
        }
        let from_styles = SheetStyleBases::read(pkg, Some(src))?;
        let to_styles = SheetStyleBases::read(pkg, Some(dst))?;
        let mut incoming = CellRecords::new();
        {
            let xml = pkg.text(src)?;
            let doc = parse(xml)?;
            let data = child(doc.root_element(), "sheetData").ok_or("Missing worksheet data")?;
            for node in data.descendants().filter(|n| n.has_tag_name((S, "c"))) {
                let a = attr(node, "r").ok_or("Missing source address")?;
                let (row, col) = parse_address(a)?;
                if !self.from.contains(row, col) {
                    continue;
                }
                let (r, c) = self.offset(row, col);
                let to = address(r, c);
                let cell = crate::office::scoped_record(xml, node);
                let parsed = parse(&cell)?;
                let mut attrs = vec![("r", Some(to.clone()))];
                let style = from_styles.at(a)?;
                if attr(node, "s").is_none() && style != to_styles.line(&to)? {
                    attrs.push(("s", Some(style.to_string())));
                }
                let moved = crate::xlsx_tables::attributes(&cell, parsed.root_element(), &attrs);
                incoming.entry(r).or_default().insert(c, moved);
            }
        }
        // A blank with an inherited format has no <c> of its own.
        for r in self.from.top..=self.from.bottom {
            for c in self.from.left..=self.from.right {
                let (row, col) = self.offset(r, c);
                if incoming.get(&row).is_some_and(|m| m.contains_key(&col)) {
                    continue;
                }
                let style = from_styles.line(&address(r, c))?;
                let to = address(row, col);
                if style != to_styles.line(&to)? {
                    incoming.entry(row).or_default().insert(
                        col,
                        format!("<c xmlns=\"{S}\" r=\"{to}\" s=\"{}\"/>", esc(style)),
                    );
                }
            }
        }
        let mut publish = |pkg: &mut Package, file: &str| -> Result<(), String> {
            let xml = pkg.text(file)?;
            let doc = parse(xml)?;
            let data = child(doc.root_element(), "sheetData").ok_or("Missing worksheet data")?;
            let (mut entries, rows) = read_rows(xml, data)?;
            for (&r, cols) in entries.iter_mut() {
                cols.retain(|&c, _| {
                    !(file == src && self.from.contains(r, c)
                        || file == dst && self.to.contains(r, c))
                });
            }
            if file == dst {
                for (r, cols) in std::mem::take(&mut incoming) {
                    entries.entry(r).or_default().extend(cols);
                }
            }
            // Keep the moved records' original formula text for this first
            // projection. The common exporter rewrites changed formulas against
            // it, including incoming references from all other worksheets.
            pkg.set(file, write_rows(xml, data, entries, &rows)?);
            Ok(())
        };
        publish(pkg, src)?;
        if src != dst {
            publish(pkg, dst)?
        }
        Ok(())
    }
}
