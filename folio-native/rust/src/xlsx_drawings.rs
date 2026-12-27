//! Retain DrawingML when a worksheet is duplicated. Give each chart and
//! drawing its own part, but share immutable media and chart style assets.
//! No external relationship is resolved or fetched.
use crate::office::*;
use crate::xlsx_parts::{add_content_type, attach, new_path};
use crate::xlsx_structure::relationships;
use std::collections::HashMap;

const R: &str = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
const S: &str = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
const C: &str = "http://schemas.openxmlformats.org/drawingml/2006/chart";
const DRAWING: &str = "application/vnd.openxmlformats-officedocument.drawing+xml";
const CHART: &str = "application/vnd.openxmlformats-officedocument.drawingml.chart+xml";

fn rel_path(path: &str) -> Result<String, String> {
    let (parent, file) = path.rsplit_once('/').ok_or("Invalid drawing part path")?;
    Ok(format!("{parent}/_rels/{file}.rels"))
}

// A sibling part can reuse the original relative targets and relationship IDs.
// In particular, two picture anchors can still use the same embedded image.
fn sibling(pkg: &Package, path: &str, stem: &str) -> Result<String, String> {
    let (folder, _) = path
        .strip_prefix("xl/")
        .and_then(|s| s.rsplit_once('/'))
        .ok_or("Unsupported drawing location. Nothing was copied.")?;
    if folder.is_empty() || folder.contains([':', '\\', '#', '?']) {
        return Err("Unsupported drawing location. Nothing was copied.".into());
    }
    Ok(new_path(pkg, folder, stem, "xml"))
}

fn copy_chart(
    pkg: &mut Package,
    part: &str,
    rewrite: &impl Fn(&str) -> Result<String, String>,
) -> Result<String, String> {
    let path = sibling(pkg, part, "chart")?;
    let xml = pkg.text(part)?;
    let chart = parse(xml)?;
    if !chart.root_element().has_tag_name((C, "chartSpace")) {
        return Err("This chart format cannot be duplicated. Nothing was copied.".into());
    }
    let mut edits = vec![];
    for node in chart.descendants().filter(|n| n.has_tag_name((C, "f"))) {
        for text in node.children().filter(|n| n.is_text()) {
            let old = text.text().unwrap_or("");
            let new = rewrite(old)?;
            if new != old {
                edits.push((text.range(), esc(&new)));
            }
        }
    }
    let content = replace_ranges(xml, edits);
    let sidecar = rel_path(part)?;
    if let Some(bytes) = pkg.entries.get(&sidecar) {
        for (_, _, target) in relationships(pkg, part)? {
            if !pkg.entries.contains_key(&target) {
                return Err("A chart resource is missing. Nothing was copied.".into());
            }
        }
        pkg.entries.insert(rel_path(&path)?, bytes.clone());
    }
    pkg.set(&path, content);
    add_content_type(pkg, &path, CHART)?;
    Ok(path)
}

fn copy_drawing(
    pkg: &mut Package,
    part: &str,
    rewrite: &impl Fn(&str) -> Result<String, String>,
) -> Result<String, String> {
    let path = sibling(pkg, part, "drawing")?;
    let drawing = pkg.text(part)?.to_string();
    let doc = parse(&drawing)?;
    if !doc.root_element().has_tag_name("wsDr") {
        return Err("Unsupported worksheet drawing. Nothing was copied.".into());
    }
    let sidecar = rel_path(part)?;
    let rels = if pkg.entries.contains_key(&sidecar) {
        pkg.text(&sidecar)?.to_string()
    } else {
        format!("<Relationships xmlns=\"{REL_NS}\"/>")
    };
    let links = parse(&rels)?;
    let mut ids = HashMap::new();
    for n in links
        .root_element()
        .children()
        .filter(|n| n.has_tag_name("Relationship"))
    {
        let id = attr(n, "Id").ok_or("Missing drawing relationship ID")?;
        if ids.insert(id, n).is_some() {
            return Err("Ambiguous drawing relationship. Nothing was copied.".into());
        }
    }
    for n in doc.descendants() {
        for a in n.attributes().filter(|a| a.namespace() == Some(R)) {
            if !a.value().is_empty() && !ids.contains_key(a.value()) {
                return Err("A picture or chart link is missing. Nothing was copied.".into());
            }
        }
    }
    let mut edits = vec![];
    let mut charts = HashMap::new();
    for (id, kind, target) in relationships(pkg, part)? {
        if !pkg.entries.contains_key(&target) {
            return Err(format!("A {kind} part is missing. Nothing was copied."));
        }
        match kind.as_str() {
            "chart" => {
                let link = ids.get(id.as_str()).ok_or("Missing chart link")?;
                let attr = link
                    .attribute_node("Target")
                    .ok_or("Missing chart target")?;
                let copy = if let Some(path) = charts.get(&target) {
                    path
                } else {
                    let new = copy_chart(pkg, &target, rewrite)?;
                    charts.entry(target).or_insert(new)
                };
                edits.push((attr.range_value(), format!("/{}", esc(copy))));
            }
            "image" | "hyperlink" => {}
            _ => {
                return Err(format!(
                    "This drawing uses an unsupported {kind} object. Nothing was copied."
                ))
            }
        }
    }
    if pkg.entries.contains_key(&sidecar) {
        pkg.set(&rel_path(&path)?, replace_ranges(&rels, edits));
    }
    pkg.set(&path, drawing);
    Ok(path)
}

pub fn duplicate(
    pkg: &mut Package,
    source: usize,
    copy: usize,
    rewrite: impl Fn(&str) -> Result<String, String>,
) -> Result<(), String> {
    let workbook = "xl/workbook.xml";
    let book = parse(pkg.text(workbook)?)?;
    let sheet_list = child(book.root_element(), "sheets").ok_or("Missing worksheet list")?;
    let targets = relationships(pkg, workbook)?;
    let worksheet = |index| -> Result<&str, String> {
        let n = sheet_list
            .children()
            .filter(|n| n.has_tag_name((S, "sheet")))
            .nth(index)
            .ok_or("Worksheet missing")?;
        let id = attr(n, "id").ok_or("Worksheet link missing")?;
        targets
            .iter()
            .find(|t| t.0 == id && t.1 == "worksheet")
            .map(|t| t.2.as_str())
            .ok_or_else(|| "Only worksheets can be duplicated. Nothing was copied.".into())
    };
    let owner = worksheet(source)?;
    let target = worksheet(copy)?;
    let source_xml = parse(pkg.text(owner)?)?;
    let Some(drawing) = child(source_xml.root_element(), "drawing") else {
        return Ok(());
    };
    let id = attr(drawing, "id").ok_or("Missing worksheet drawing link")?;
    let drawings: Vec<_> = relationships(pkg, owner)?
        .into_iter()
        .filter(|r| r.0 == id && r.1 == "drawing")
        .collect();
    if drawings.len() != 1 {
        return Err("The worksheet drawing could not be identified. Nothing was copied.".into());
    }
    let path = copy_drawing(pkg, &drawings[0].2, &rewrite)?;
    let rid = attach(pkg, target, &path, &format!("{R}/drawing"), DRAWING)?;
    let xml = pkg.text(target)?;
    let sheet = parse(xml)?;
    // A new drawing goes after print settings and before the VML notes
    // layer, table parts and extensions, in worksheet schema order.
    let at = sheet
        .root_element()
        .children()
        .find(|n| {
            n.is_element()
                && matches!(
                    n.tag_name().name(),
                    "legacyDrawing"
                        | "legacyDrawingHF"
                        | "drawingHF"
                        | "picture"
                        | "oleObjects"
                        | "controls"
                        | "webPublishItems"
                        | "tableParts"
                        | "extLst"
                )
        })
        .map(|n| n.range().start)
        .or_else(|| xml.rfind("</"))
        .ok_or("Invalid worksheet XML")?;
    let element = format!("<drawing xmlns=\"{S}\" xmlns:r=\"{R}\" r:id=\"{rid}\"/>");
    pkg.set(target, replace_ranges(xml, vec![(at..at, element)]));
    Ok(())
}
