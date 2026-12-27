//! Copy worksheet records with their local namespace declarations. Strings,
//! formats, table IDs and names have workbook-specific meanings. Remap them
//! here before importing the new projection, including styles on blank cells.
use super::*;
use crate::{
    xlsx_parts::{add_content_type, new_path},
    xlsx_tables::attributes,
};
use roxmltree::{Document, Node};

const SHEET_MIME: &str =
    "application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml";
const TABLE_MIME: &str = "application/vnd.openxmlformats-officedocument.spreadsheetml.table+xml";

pub(super) fn rel_path(owner: &str) -> Result<String, String> {
    let (folder, file) = owner.rsplit_once('/').ok_or("Invalid worksheet location")?;
    Ok(format!("{folder}/_rels/{file}.rels"))
}
pub(super) fn check_parts(
    pkg: &Package,
    path: &str,
    doc: &Document,
    sheet: &Value,
) -> Result<(), String> {
    let root = doc.root_element();
    if !root.has_tag_name((S, "worksheet")) {
        return Err("Only ordinary worksheets can be transferred.".into());
    }
    for (tag, message) in [
        ("sheetProtection", "This worksheet is protected."),
        ("drawing", "This worksheet includes a chart or image."),
        ("oleObjects", "This worksheet includes an embedded object."),
        ("controls", "This worksheet includes controls."),
        (
            "legacyDrawingHF",
            "This worksheet uses header or footer graphics.",
        ),
        ("customSheetViews", "This worksheet uses custom views."),
        ("smartTags", "This worksheet uses smart tags."),
    ] {
        if child(root, tag).is_some() {
            return Err(format!("{message} Folio cannot transfer it safely yet."));
        }
    }
    if let Some(list) = child(root, "extLst") {
        if list
            .children()
            .any(|n| n.is_element() && !crate::sheet_filter::is_visibility_extension(n))
        {
            return Err("This sheet uses additional Excel features that cannot be moved between workbooks safely.".into());
        }
    }
    if doc.descendants().any(|n| {
        n.has_tag_name((S, "c")) && (attr(n, "cm").is_some() || attr(n, "vm").is_some())
            || n.has_tag_name((S, "f")) && attr(n, "t") == Some("dataTable")
    }) {
        return Err(
            "This worksheet has linked data, a spill or a what-if data table. Copy values instead."
                .into(),
        );
    }
    if let Ok(xml) = pkg.text(&rel_path(path)?) {
        let d = parse(xml)?;
        for rel in d.root_element().children().filter(|n| n.is_element()) {
            let kind = attr(rel, "Type")
                .unwrap_or("")
                .rsplit('/')
                .next()
                .unwrap_or("");
            if attr(rel, "TargetMode") == Some("External")
                || !matches!(
                    kind,
                    "table" | "comments" | "threadedComment" | "vmlDrawing" | "printerSettings"
                )
            {
                return Err(format!(
                    "The worksheet includes a {kind} part that cannot be transferred safely."
                ));
            }
        }
    }
    for (_, kind, part) in relationships(pkg, path)? {
        if pkg.entries.contains_key(&rel_path(&part)?) {
            return Err("A worksheet attachment has additional sources. Transfer this sheet as values instead.".into());
        }
        if kind == "printerSettings"
            && (!part.starts_with("xl/printerSettings/")
                || !part.ends_with(".bin")
                || !pkg.entries.contains_key(&part))
        {
            return Err("This sheet has an unsupported printer settings attachment.".into());
        }
        if kind == "table" {
            let d = parse(pkg.text(&part)?)?;
            if !matches!(
                attr(d.root_element(), "tableType"),
                None | Some("worksheet")
            ) || d.descendants().any(|n| {
                n.is_element()
                    && (n.tag_name().name() == "extLst"
                        || n.attributes().any(|a| a.name().ends_with("DxfId")))
            }) {
                return Err("The table has external data or extra formatting that Folio cannot transfer safely.".into());
            }
        }
        if kind == "vmlDrawing" {
            let d = parse(pkg.text(&part)?)?;
            if d.descendants().any(|n| {
                n.is_element()
                    && n.tag_name().name() == "ClientData"
                    && attr(n, "ObjectType") != Some("Note")
            }) {
                return Err(
                    "The worksheet has drawing controls that cannot be transferred.".into(),
                );
            }
        }
    }
    let mut reviews = json!({});
    if crate::xlsx_reviews::read(pkg, path, &mut reviews)? {
        return Err("The worksheet includes annotations Folio cannot transfer safely.".into());
    }
    for (_, review) in crate::sheet_reviews::entries(sheet) {
        crate::sheet_reviews::copied(review)?;
    }
    Ok(())
}

fn add_worksheet(pkg: &mut Package, name: &str, path: &str) -> Result<(), String> {
    let rels = parse(pkg.text(LINK)?)?;
    let rid = (1..)
        .map(|i| format!("folioSheet{i}"))
        .find(|id| {
            !rels
                .root_element()
                .children()
                .any(|n| attr(n, "Id") == Some(id.as_str()))
        })
        .unwrap();
    let xml = pkg.text(BOOK)?;
    let d = parse(xml)?;
    let sheets = child(d.root_element(), "sheets").ok_or("Missing destination worksheet list")?;
    let id = sheets
        .children()
        .filter_map(|n| attr(n, "sheetId")?.parse::<u32>().ok())
        .max()
        .unwrap_or(0)
        .checked_add(1)
        .ok_or("No more worksheet IDs available.")?;
    let mut content = sheets.children().map(|n| raw(xml, n)).collect::<String>();
    content.push_str(&format!(
        r#"<sheet xmlns="{S}" xmlns:r="{R}" name="{}" sheetId="{id}" r:id="{rid}"/>"#,
        esc(name)
    ));
    pkg.set(BOOK, replace_inner(xml, sheets, &content));
    crate::xlsx::append_root(
        pkg,
        LINK,
        &format!(
            r#"<Relationship xmlns="{REL_NS}" Id="{rid}" Type="{R}/worksheet" Target="/{}"/>"#,
            esc(path)
        ),
    )?;
    add_content_type(pkg, path, SHEET_MIME)
}

fn style_id(
    source: &Package,
    dest: &mut Package,
    cache: &mut HashMap<String, String>,
    id: &str,
) -> Result<String, String> {
    if let Some(style) = cache.get(id) {
        return Ok(style.clone());
    }
    if cache.len() >= 2048 {
        return Err("The worksheet uses too many distinct styles to transfer.".into());
    }
    let mapped = crate::xlsx_styles::transfer(source, dest, id)?;
    cache.insert(id.into(), mapped.clone());
    Ok(mapped)
}

fn differential(source: &Package, target: &mut Package, id: &str) -> Result<String, String> {
    let styles = source.text("xl/styles.xml")?;
    let doc = parse(styles)?;
    let record = child(doc.root_element(), "dxfs")
        .and_then(|list| {
            list.children()
                .filter(|n| n.is_element())
                .nth(id.parse::<usize>().ok()?)
        })
        .ok_or("A conditional formatting style is missing.")?;
    let mut entry = scoped_record(styles, record);
    if let Some(fmt) = child(record, "numFmt") {
        if attr(fmt, "numFmtId")
            .and_then(|s| s.parse::<usize>().ok())
            .is_some_and(|n| n >= 164)
        {
            let number = crate::xlsx_styles::import_number_format_record(
                target,
                &scoped_record(styles, fmt),
            )?;
            let d = parse(&entry)?;
            let value = child(d.root_element(), "numFmt")
                .unwrap()
                .attribute_node("numFmtId")
                .unwrap();
            entry = replace_ranges(&entry, vec![(value.range_value(), number.to_string())]);
        }
    }
    let (styles, n) = crate::xlsx_styles::section(target.text("xl/styles.xml")?, "dxfs", &entry)?;
    target.set("xl/styles.xml", styles);
    Ok(n.to_string())
}

// One linear scan for many disjoint cell edits. Replacing one at a time in
// the XML string can become quadratic on a large sheet of shared strings.
pub(super) fn patch(
    xml: &str,
    mut edits: Vec<(std::ops::Range<usize>, String)>,
) -> Result<String, String> {
    edits.sort_by_key(|(r, _)| r.start);
    let mut out = String::with_capacity(xml.len());
    let mut cursor = 0;
    for (range, value) in edits {
        if range.start < cursor {
            return Err("Overlapping worksheet records. Nothing changed.".into());
        }
        out.push_str(&xml[cursor..range.start]);
        out.push_str(&value);
        cursor = range.end;
        if out.len() > 64 * 1024 * 1024 {
            return Err("The transferred worksheet is too large.".into());
        }
    }
    out.push_str(&xml[cursor..]);
    Ok(out)
}

fn phonetic_font(source: &Package, dest: &mut Package, id: &str) -> Result<String, String> {
    let sx = source.text("xl/styles.xml")?;
    let sd = parse(sx)?;
    let item = child(sd.root_element(), "fonts")
        .and_then(|list| {
            list.children()
                .filter(|n| n.is_element())
                .nth(id.parse::<usize>().ok()?)
        })
        .ok_or("A phonetic font is missing.")?;
    let current = dest.text("xl/styles.xml")?;
    let record = crate::xlsx_styles::transferred_font(scoped_record(sx, item))?;
    let (xml, mapped) = crate::xlsx_styles::section(current, "fonts", &record)?;
    dest.set("xl/styles.xml", xml);
    Ok(mapped.to_string())
}

/// Freeze only colors that the destination theme or indexed palette would
/// interpret differently. Work on the transfer's temporary export, so no
/// source part or existing destination style changes.
fn local_colors(source: &mut Package, dest: &Package, path: &str) -> Result<(), String> {
    let from = crate::xlsx_colors::Colors::read(source);
    let to = crate::xlsx_colors::Colors::read(dest);
    for part in ["xl/styles.xml", "xl/sharedStrings.xml", path] {
        let Ok(xml) = source.text(part) else { continue };
        if !xml.contains("theme") && !xml.contains("indexed") {
            continue;
        }
        let doc = parse(xml)?;
        let mut edits = vec![];
        for node in doc.descendants().filter(|n| {
            n.tag_name().namespace() == Some(S)
                && matches!(
                    n.tag_name().name(),
                    "color" | "fgColor" | "bgColor" | "tabColor"
                )
                && (attr(*n, "theme").is_some() || attr(*n, "indexed").is_some())
        }) {
            let Some(rgb) = from.resolve(node) else {
                continue;
            };
            if to.resolve(node).as_ref() != Some(&rgb) {
                let value = attributes(
                    xml,
                    node,
                    &[
                        ("theme", None),
                        ("indexed", None),
                        ("tint", None),
                        ("rgb", Some(format!("FF{}", &rgb[1..]))),
                    ],
                );
                edits.push((node.range(), value));
            }
        }
        if !edits.is_empty() {
            source.set(part, patch(xml, edits)?);
        }
    }
    Ok(())
}

fn inline_string(
    source: &Package,
    dest: &mut Package,
    xml: &str,
    n: Node,
) -> Result<String, String> {
    let mut contents = String::new();
    for c in n.children() {
        if !c.is_element() {
            contents.push_str(raw(xml, c));
            continue;
        }
        let mut record = scoped_record(xml, c);
        if c.has_tag_name((S, "phoneticPr")) {
            if let Some(id) = attr(c, "fontId") {
                let font = phonetic_font(source, dest, id)?;
                let doc = parse(&record)?;
                record = attributes(&record, doc.root_element(), &[("fontId", Some(font))]);
            }
        }
        contents.push_str(&record);
    }
    Ok(format!(r#"<is xmlns="{S}">{contents}</is>"#))
}

impl Plan {
    fn definitions(&self, source: &Package, dest: &mut Package) -> Result<(), String> {
        if self.names.is_empty() {
            return Ok(());
        }
        let original = source.text(BOOK)?;
        let source_wb = parse(original)?;
        let mut extra = String::new();
        let mut handled = HashSet::new();
        for node in source_wb
            .descendants()
            .filter(|n| n.has_tag_name((S, "definedName")))
        {
            let key = attr(node, "name").ok_or("A defined name is missing its label.")?;
            let scope = attr(node, "localSheetId").and_then(|v| v.parse::<usize>().ok());
            if !(scope == Some(self.index) || scope.is_none() && self.imports.contains(key)) {
                continue;
            }
            if !handled.insert(key.to_lowercase()) {
                return Err(format!("The name {key} has conflicting definitions."));
            }
            let formula = self.rewrite(node.text().unwrap_or(""))?;
            let item = scoped_record(original, node);
            let item = attributes(
                &item,
                parse(&item)?.root_element(),
                &[("localSheetId", Some(self.existing.len().to_string()))],
            );
            extra.push_str(&replace_inner(
                &item,
                parse(&item)?.root_element(),
                &esc(&formula),
            ));
        }
        let xml = dest.text(BOOK)?;
        let doc = parse(xml)?;
        let root = doc.root_element();
        let updated = if let Some(list) = child(root, "definedNames") {
            let old = list.children().map(|n| raw(xml, n)).collect::<String>();
            replace_inner(xml, list, &(old + &extra))
        } else {
            let at = ["externalReferences", "functionGroups", "sheets"]
                .iter()
                .find_map(|tag| child(root, tag))
                .ok_or("Missing worksheet list.")?
                .range()
                .end;
            replace_ranges(
                xml,
                vec![(
                    at..at,
                    format!(r#"<definedNames xmlns="{S}">{extra}</definedNames>"#),
                )],
            )
        };
        dest.set(BOOK, updated);
        Ok(())
    }

    fn expressions(&self, doc: &Document) -> Result<Vec<(std::ops::Range<usize>, String)>, String> {
        let mut edits = vec![];
        for n in doc.descendants().filter(|n| n.is_element()) {
            if let Some(attr) = formula::formula_attribute(n) {
                let updated = self.rewrite(attr.value())?;
                if updated != attr.value() {
                    edits.push((attr.range_value(), esc(&updated)));
                }
            }
            if !formula::is_expression(n) {
                continue;
            }
            for text in n.children().filter(|n| n.is_text()) {
                let value = text.text().unwrap_or("");
                let rewritten = self.rewrite(value)?;
                if rewritten != value {
                    edits.push((text.range(), esc(&rewritten)));
                }
            }
        }
        Ok(edits)
    }

    fn copy_tables(
        &self,
        source: &Package,
        dest: &mut Package,
        path: &str,
        new: &str,
    ) -> Result<(), String> {
        let mut next = dest
            .entries
            .keys()
            .filter(|p| p.starts_with("xl/tables/") && p.ends_with(".xml"))
            .filter_map(|p| {
                dest.text(p)
                    .and_then(parse)
                    .ok()
                    .and_then(|d| attr(d.root_element(), "id")?.parse::<u32>().ok())
            })
            .max()
            .unwrap_or(0);
        let mut links = String::new();
        let mut seen = HashSet::new();
        for (rid, kind, part) in relationships(source, path)? {
            if kind == "printerSettings" {
                let dest_path = new_path(dest, "printerSettings", "folio-transfer-", "bin");
                dest.entries
                    .insert(dest_path.clone(), source.entries[&part].clone());
                add_content_type(
                    dest,
                    &dest_path,
                    "application/vnd.openxmlformats-officedocument.spreadsheetml.printerSettings",
                )?;
                links.push_str(&format!(
                    r#"<Relationship Id="{}" Type="{R}/printerSettings" Target="/{}"/>"#,
                    esc(&rid),
                    esc(&dest_path)
                ));
                continue;
            }
            if kind != "table" {
                continue;
            }
            let xml = source.text(&part)?;
            let doc = parse(xml)?;
            let node = doc.root_element();
            let from = attr(node, "displayName")
                .or_else(|| attr(node, "name"))
                .ok_or("Missing table name.")?;
            let to = self.tables.get(from).ok_or("Missing worksheet table.")?;
            if !seen.insert(from.to_string()) {
                return Err("Duplicate worksheet table.".into());
            }
            let mut edits = self.expressions(&doc)?;
            next = next.checked_add(1).ok_or("No table IDs available.")?;
            for a in node.attributes().filter(|a| a.namespace().is_none()) {
                match a.name() {
                    "id" => edits.push((a.range_value(), next.to_string())),
                    "name" | "displayName" => edits.push((a.range_value(), esc(to))),
                    _ => {}
                }
            }
            for a in doc
                .descendants()
                .flat_map(|n| n.attributes())
                .filter(|a| a.name() == "uid" && a.namespace().is_some())
            {
                edits.push((a.range(), String::new()));
            }
            let new_table = new_path(dest, "tables", "folio-transfer-", "xml");
            dest.set(&new_table, patch(xml, edits)?);
            add_content_type(dest, &new_table, TABLE_MIME)?;
            links.push_str(&format!(
                r#"<Relationship Id="{}" Type="{R}/table" Target="/{}"/>"#,
                esc(&rid),
                esc(&new_table)
            ));
        }
        if seen.len() != self.tables.len() {
            return Err("Could not locate all worksheet tables.".into());
        }
        if !links.is_empty() {
            dest.set(
                &rel_path(new)?,
                format!(r#"{XML_HEAD}<Relationships xmlns="{REL_NS}">{links}</Relationships>"#),
            );
        }
        Ok(())
    }

    fn records(&self, source: &Package, dest: &mut Package, path: &str) -> Result<String, String> {
        let xml = source.text(path)?;
        let doc = parse(xml)?;
        let mut edits = self.expressions(&doc)?;
        for n in doc
            .descendants()
            .filter(|n| n.has_tag_name((S, "hyperlink")))
        {
            if let Some(loc) = n.attribute_node("location") {
                let value = self.rewrite(loc.value())?;
                if value != loc.value() {
                    edits.push((loc.range_value(), esc(&value)));
                }
            }
        }
        let shared = source.text("xl/sharedStrings.xml").ok();
        let strings = shared.map(parse).transpose()?;
        let items: Vec<_> = strings
            .as_ref()
            .into_iter()
            .flat_map(|d| d.root_element().children())
            .filter(|n| n.has_tag_name((S, "si")))
            .collect();
        let mut inlined = HashMap::new();
        let mut expanded_bytes = 0usize;
        let mut styles = HashMap::new();
        let mut dxfs = HashMap::new();
        let defaults = crate::xlsx_styles::SheetStyleBases::read(source, Some(path))?;
        crate::xlsx_styles::ensure(dest)?;
        for n in doc.descendants().filter(|n| n.is_element()) {
            if n.has_tag_name((S, "legacyDrawing")) {
                // A new VML drawing is created for the copied notes.
                edits.push((n.range(), String::new()));
                continue;
            }
            for a in n.attributes() {
                match (n.tag_name().name(), a.name()) {
                    // Older versions of Excel serialize an unspecified printer
                    // setting as 0. Omit only that invalid sentinel on the copy.
                    ("pageSetup", "horizontalDpi" | "verticalDpi" | "copies")
                        if a.namespace().is_none() && a.value() == "0" =>
                    {
                        edits.push((a.range(), String::new()))
                    }
                    ("sheetView", "tabSelected") | ("sheetPr", "codeName") => {
                        edits.push((a.range(), String::new()))
                    }
                    (_, "uid") if a.namespace().is_some() => edits.push((a.range(), String::new())),
                    ("sheetView", "workbookViewId") => edits.push((a.range_value(), "0".into())),
                    ("c" | "row", "s") | ("col", "style") if a.namespace().is_none() => {
                        let mapped = style_id(source, dest, &mut styles, a.value())?;
                        if mapped != a.value() {
                            edits.push((a.range_value(), mapped));
                        }
                    }
                    ("phoneticPr", "fontId") => {
                        let id = phonetic_font(source, dest, a.value())?;
                        edits.push((a.range_value(), id));
                    }
                    (_, "dxfId") => {
                        let id = a.value();
                        if !dxfs.contains_key(id) {
                            dxfs.insert(id, differential(source, dest, id)?);
                        }
                        edits.push((a.range_value(), dxfs[id].clone()));
                    }
                    _ => {}
                }
            }
            if !n.has_tag_name((S, "c")) {
                continue;
            }
            if n.attribute("s").is_none() {
                let base = defaults.at(attr(n, "r").ok_or("Cell address missing.")?)?;
                if base == "0" {
                    let mapped = style_id(source, dest, &mut styles, "0")?;
                    if mapped != "0" {
                        let open = raw(xml, n);
                        let mut at = opening_tag_end(open).ok_or("Invalid worksheet cell.")?;
                        if open.as_bytes()[at - 1] == b'/' {
                            at -= 1;
                        }
                        let offset = n.range().start + at;
                        edits.push((offset..offset, format!(r#" s="{mapped}""#)));
                    }
                }
            }
            if let Some(t) = n.attribute_node("t").filter(|a| a.value() == "s") {
                let value = child(n, "v").ok_or("Missing shared cell text.")?;
                let i = value
                    .text()
                    .and_then(|s| s.trim().parse::<usize>().ok())
                    .filter(|&i| i < items.len())
                    .ok_or("A shared cell string is missing.")?;
                let record = match inlined.entry(i) {
                    std::collections::hash_map::Entry::Occupied(r) => r.into_mut(),
                    std::collections::hash_map::Entry::Vacant(r) => {
                        r.insert(inline_string(source, dest, shared.unwrap(), items[i])?)
                    }
                };
                expanded_bytes = expanded_bytes.saturating_add(record.len());
                if expanded_bytes > 64 * 1024 * 1024 {
                    return Err("The transferred worksheet is too large.".into());
                }
                edits.push((t.range_value(), "inlineStr".into()));
                edits.push((value.range(), record.clone()));
            }
        }
        patch(xml, edits)
    }

    pub fn apply(
        &self,
        source: &mut Package,
        dest: &mut Package,
        next: &mut Value,
    ) -> Result<String, String> {
        let path = path(&self.sheet)?;
        local_colors(source, dest, path)?;
        let new = new_path(dest, "worksheets", "folio-transfer-", "xml");
        let records = self.records(source, dest, path)?;
        dest.set(&new, records);
        add_worksheet(dest, &self.name, &new)?;
        self.copy_tables(source, dest, path, &new)?;
        self.definitions(source, dest)?;
        let mut annotations = json!({"cells":self.sheet["cells"]});
        for (cell, review) in crate::sheet_reviews::entries(&self.sheet) {
            annotations[crate::sheet_reviews::KEY][cell] = crate::sheet_reviews::copied(review)?;
        }
        crate::xlsx_reviews::write(dest, &annotations, None, &new)?;
        if self.position != self.existing.len() {
            let mut names = self.existing.clone();
            names.push(self.name.clone());
            crate::xlsx_structure::transform(
                dest,
                &crate::structure::Change {
                    sheet: self.existing.len(),
                    names,
                    edit: crate::structure::Edit::Move(self.position),
                },
            )?;
        }
        crate::xlsx::force_recalculation(dest)?;
        let (mut projection, _) = crate::xlsx::import(dest)?;
        let sheet = &mut projection[self.position];
        if sheet["name"] != self.name || sheet["officePath"] != new {
            return Err("The transferred worksheet did not reopen in the chosen position.".into());
        }
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let id = format!("sheet-{stamp}");
        sheet["id"] = json!(id);
        let sheets = next["sheets"]
            .as_array_mut()
            .ok_or("Destination sheets missing.")?;
        sheets.insert(self.position, sheet.take());
        Ok(id)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn palette_and_phonetic_font_travel_with_shared_text() {
        let mut src = Package::default();
        let mut dest = Package::default();
        dest.set("xl/styles.xml", format!(r#"<styleSheet xmlns="{S}"><fonts count="1"><font><name val="Calibri"/></font></fonts></styleSheet>"#));
        src.set("xl/styles.xml", format!(r#"<styleSheet xmlns="{S}"><fonts count="1"><font><name val="Test Kana"/><color indexed="0"/></font></fonts><colors><indexedColors><rgbColor rgb="FF003366"/></indexedColors></colors></styleSheet>"#));
        src.set("xl/sharedStrings.xml", format!(r#"<sst xmlns="{S}"><si><r><rPr><color indexed="0" tint="0.5"/></rPr><t>花</t></r><rPh sb="0" eb="1"><t>ハナ</t></rPh><phoneticPr fontId="0"/></si></sst>"#));
        let part = "xl/worksheets/part.xml";
        src.set(
            part,
            format!(
                r#"<worksheet xmlns="{S}"><sheetPr><tabColor indexed="0"/></sheetPr></worksheet>"#
            ),
        );
        let expected = crate::xlsx_colors::Colors::read(&src);
        let before = parse(src.text("xl/sharedStrings.xml").unwrap()).unwrap();
        let tint = expected
            .resolve(
                before
                    .descendants()
                    .find(|n| n.has_tag_name((S, "color")))
                    .unwrap(),
            )
            .unwrap();
        local_colors(&mut src, &dest, part).unwrap();
        assert!(src.text(part).unwrap().contains("FF003366"));
        let xml = src.text("xl/sharedStrings.xml").unwrap();
        let doc = parse(xml).unwrap();
        let si = child(doc.root_element(), "si").unwrap();
        let record = inline_string(&src, &mut dest, xml, si).unwrap();
        let doc = parse(&record).unwrap();
        let color = doc
            .descendants()
            .find(|n| n.has_tag_name((S, "color")))
            .unwrap();
        assert_eq!(
            crate::xlsx_colors::Colors::read(&dest)
                .resolve(color)
                .unwrap(),
            tint
        );
        let pr = child(doc.root_element(), "phoneticPr").unwrap();
        let id: usize = attr(pr, "fontId").unwrap().parse().unwrap();
        assert_ne!(id, 0);
        let styles = parse(dest.text("xl/styles.xml").unwrap()).unwrap();
        let font = child(styles.root_element(), "fonts")
            .unwrap()
            .children()
            .filter(|n| n.is_element())
            .nth(id)
            .unwrap();
        assert_eq!(attr(child(font, "name").unwrap(), "val"), Some("Test Kana"));
        assert_eq!(attr(child(font, "color").unwrap(), "rgb"), Some("FF003366"));
        assert!(record.contains("ハナ"));
        assert!(record.contains("花"));
    }
}
