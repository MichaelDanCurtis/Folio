use crate::office::*;
use serde_json::{json, Value};
use std::collections::HashMap;
const W: &str = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";
const R: &str = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";

/// Tab stops in paragraph formatting also use <w:tab>. Count only characters
/// that the editable run projection actually emits.
pub(crate) fn run_separator(node: roxmltree::Node) -> Option<&'static str> {
    if !node.parent().is_some_and(|p| p.has_tag_name((W, "r"))) {
        return None;
    }
    if node.has_tag_name((W, "tab")) {
        Some("\t")
    } else if node.has_tag_name((W, "br")) || node.has_tag_name((W, "cr")) {
        Some("\n")
    } else {
        None
    }
}

/// Some producers append whole bodies instead of appending paragraphs.
/// Join only plain adjacent wrappers with a shared namespace. Keep the
/// archived bytes for unedited exports and repeat on workspace recovery.
pub(crate) fn join_plain_bodies(package: &mut Package) -> Result<bool, String> {
    let xml = package.text("word/document.xml")?;
    let dom = parse(xml)?;
    let root = dom.root_element();
    let mut bodies = root.children().filter(|n| n.has_tag_name((W, "body")));
    let Some(first) = bodies.next() else {
        return Ok(false);
    };
    let Some(last) = bodies.last() else {
        return Ok(false);
    };
    let ambiguous = "Word file has multiple bodies with conflicting layout or namespace settings. Repair it in Word before editing.";
    if !root.has_tag_name((W, "document")) {
        return Err(ambiguous.into());
    }
    let mut content = String::new();
    for body in root.children() {
        if body.is_text() && body.text().unwrap_or("").trim().is_empty() {
            continue;
        }
        let fragment = raw(xml, body);
        if !body.has_tag_name((W, "body"))
            || !fragment.starts_with("<w:body>")
            || !fragment.ends_with("</w:body>")
        {
            return Err(ambiguous.into());
        }
        for section in body.children().filter(|n| n.has_tag_name((W, "sectPr"))) {
            if body != last || section.next_sibling_element().is_some() {
                return Err(ambiguous.into());
            }
        }
        content.push_str(&fragment["<w:body>".len()..fragment.len() - "</w:body>".len()]);
    }
    let joined = replace_ranges(
        xml,
        vec![(
            first.range().start..last.range().end,
            format!("<w:body>{content}</w:body>"),
        )],
    );
    package.set("word/document.xml", joined);
    Ok(true)
}

pub fn import(pkg: &Package) -> Result<(Value, Value), String> {
    let xml = pkg.text("word/document.xml")?;
    let dom = parse(xml)?;
    let body = dom
        .descendants()
        .find(|n| n.has_tag_name((W, "body")))
        .ok_or("Word document body is missing")?;
    let rels = relations(pkg);
    let numbering = crate::docx_numbering::Catalog::read(pkg)?;
    let tabs = crate::docx_tabs::Catalog::read(pkg)?;
    let mut blocks = vec![];
    let mut warnings = vec![];
    for (i, n) in body
        .children()
        .filter(|n| n.is_element() && n.tag_name().name() != "sectPr")
        .enumerate()
    {
        let node = read_block(n, &rels, &numbering, &tabs, &format!("word-{i}"));
        if node["type"] == "officeBlock" {
            warnings.push(
                "Some Word objects are preserved in the file and shown as read-only blocks.".into(),
            );
        }
        blocks.push(node);
    }
    if blocks.is_empty() {
        blocks.push(json!({"type":"paragraph"}));
    }
    for(part,label)in [("word/header","Headers and footers are preserved but not paginated in the editor."),("word/media","Embedded images and media are preserved; complex image layout may render as a preserved block.")] {if pkg.entries.keys().any(|k|k.starts_with(part)){warnings.push(label.into());}}
    if crate::docx_revisions::has_changes(dom.root_element()) {
        warnings.push("Use Review > Track Changes to review preserved revisions, or Record changes to choose an author and record supported edits.".into());
    }
    let mut document = json!({"type":"doc","content":blocks});
    crate::docx_notes::import(&mut document, pkg);
    document["attrs"][crate::docx_page_setup::KEY] = crate::docx_page_setup::read(pkg)?;
    document["attrs"][crate::docx_styles::KEY] = crate::docx_styles::read(pkg)?;
    if let Some(default) = tabs.default {
        document["attrs"]["defaultTabStop"] = json!(default);
    }
    if crate::docx_bookmarks::import(&mut document, xml)? {
        warnings.push("Some bookmarks use preserved Word objects or advanced ranges. They remain in the source; editing their containing content may prevent Word export.".into());
    }
    if crate::docx_comments::import(&mut document, pkg)? {
        warnings.push("Some comments use advanced content or anchors and remain preserved in the source. Editing their containing content may prevent Word export.".into());
    }
    warnings.push(
        "Word pagination, floating objects, and advanced layout are not yet reproduced exactly."
            .into(),
    );
    warnings.sort();
    warnings.dedup();
    Ok((document, report("DOCX", warnings, pkg.entries.len())))
}
#[derive(Default)]
pub(crate) struct Relations {
    targets: HashMap<String, String>,
    pictures: HashMap<String, String>,
}

fn relations(pkg: &Package) -> Relations {
    let mut r = Relations::default();
    if let Ok(xml) = pkg.text("word/_rels/document.xml.rels") {
        if let Ok(d) = parse(xml) {
            for n in d
                .descendants()
                .filter(|n| n.tag_name().name() == "Relationship")
            {
                if let (Some(id), Some(target)) = (attr(n, "Id"), attr(n, "Target")) {
                    let duplicate = r.targets.insert(id.into(), target.into()).is_some();
                    if duplicate {
                        r.pictures.remove(id);
                    } else if n.has_tag_name((REL_NS, "Relationship"))
                        && attr(n, "Type").is_some_and(|t| t.ends_with("/image"))
                        && attr(n, "TargetMode").unwrap_or("Internal") == "Internal"
                    {
                        if let Some(src) = crate::docx_pictures::part_of(target)
                            .filter(|part| pkg.entries.contains_key(part))
                        {
                            r.pictures.insert(id.into(), src);
                        }
                    }
                }
            }
        }
    }
    r
}
/// Word commonly writes the same text box in DrawingML and its VML fallback.
/// Preview only one representation. Prefer the first choice that supplies
/// text, otherwise use a textual fallback (e.g. for an image-only choice).
/// This selection does not remove or rewrite XML in the source package.
pub(crate) fn preview_elements<'a, 'input: 'a>(
    root: roxmltree::Node<'a, 'input>,
) -> impl Iterator<Item = roxmltree::Node<'a, 'input>> + 'a {
    const MC: &str = "http://schemas.openxmlformats.org/markup-compatibility/2006";
    // Keep one pending sibling per nesting level, even on a large document.
    let mut stack = vec![(root, false)];
    std::iter::from_fn(move || {
        let (node, siblings) = stack.pop()?;
        if siblings {
            if let Some(next) = node.next_sibling_element() {
                stack.push((next, true));
            }
        }
        if node.has_tag_name((MC, "AlternateContent")) {
            let mut branches = node.children().filter(|child| {
                child.has_tag_name((MC, "Choice")) || child.has_tag_name((MC, "Fallback"))
            });
            let first = branches.clone().next();
            let fallback = branches.clone().find(|b| {
                b.has_tag_name((MC, "Fallback"))
                    && b.descendants().any(|n| n.has_tag_name((W, "drawing")))
            });
            if let Some(chosen) = branches
                .find(|branch| {
                    branch.descendants().any(|n| {
                        n.tag_name().name() == "t" && n.text().is_some_and(|t| !t.trim().is_empty())
                    })
                })
                .or(fallback)
                .or(first)
            {
                stack.push((chosen, false));
            }
        } else if let Some(first) = node.first_element_child() {
            stack.push((first, true));
        }
        Some(node)
    })
}

/// A preserved object remains one read-only embed. Keep real paragraph
/// boundaries in its preview without splitting words at formatting changes.
fn preserved_text(block: roxmltree::Node, attrs: &mut Value, rels: &Relations) -> String {
    let mut text = String::new();
    let mut preview_pictures = vec![];
    let mut offset = 0;
    // A text box can be inside a paragraph that also has ordinary body
    // runs. Keep the two stories separate for Word Count without flattening
    // the surrounding text or counting the alternate representation twice.
    let boxes = block
        .descendants()
        .any(|n| n.has_tag_name((W, "txbxContent")));
    let mut body = Vec::<String>::new();
    let mut boxed = Vec::<String>::new();
    let (mut last_body, mut last_box) = (None, None);
    let mut paragraph = None;
    for node in preview_elements(block) {
        if node.has_tag_name((W, "drawing")) {
            if let Some(picture) = crate::docx_pictures::preview(node, &rels.pictures, offset) {
                preview_pictures.push(picture);
            }
        }
        let chunk = if node.tag_name().name() == "t" {
            node.text().unwrap_or("")
        } else if let Some(separator) = run_separator(node) {
            separator
        } else {
            continue;
        };
        // Inline shapes can contain their own paragraphs. Separate the
        // surrounding run when we return to the outer paragraph as well.
        let owner = node.ancestors().find(|p| p.has_tag_name((W, "p")));
        if !text.is_empty() && owner != paragraph {
            text.push('\n');
            offset += 1;
        }
        paragraph = owner;
        offset += chunk.encode_utf16().count();
        text.push_str(chunk);
        if boxes {
            let (lines, previous) = if node.ancestors().any(|n| n.has_tag_name((W, "txbxContent")))
            {
                (&mut boxed, &mut last_box)
            } else {
                (&mut body, &mut last_body)
            };
            if lines.is_empty() || *previous != owner {
                lines.push(String::new());
                *previous = owner;
            }
            lines.last_mut().unwrap().push_str(chunk);
        }
    }
    if !preview_pictures.is_empty() {
        attrs["previewPictures"] = json!(preview_pictures);
    }
    if !boxed.is_empty() {
        attrs["bodyParagraphs"] = json!(body);
        attrs["textBoxParagraphs"] = json!(boxed);
    }
    text
}

pub(crate) fn read_block(
    node: roxmltree::Node,
    rels: &Relations,
    numbering: &crate::docx_numbering::Catalog,
    tabs: &crate::docx_tabs::Catalog,
    id: &str,
) -> Value {
    let typ = node.tag_name().name();
    if crate::docx_moves::is_boundary(node) {
        return json!({"type":"officeBlock","attrs":{"officeId":id,"hiddenReviewMarker":true},"content":[]});
    }
    if crate::docx_revisions::has_changes(node) {
        let preview = crate::docx_revisions::preview(node);
        let text = preview
            .as_array()
            .unwrap()
            .iter()
            .filter_map(|s| s["text"].as_str())
            .collect::<String>();
        return json!({"type":"officeBlock","attrs":{"officeId":id,"label":"Tracked changes","revisionPreview":preview},"content":[{"type":"paragraph","content":[{"type":"text","text":text}]}]});
    }
    if typ == "p" {
        if let Ok(Some((projected, fields))) = crate::docx_fields::project(node) {
            if let Ok(d) = parse(&projected) {
                let mut value = read_block(d.root_element(), rels, numbering, tabs, id);
                if let Some(content) = value["content"].as_array_mut() {
                    for n in content {
                        if let Some((_, field)) =
                            fields.iter().find(|(token, _)| n["text"] == *token)
                        {
                            let marks = n.get("marks").cloned().unwrap_or(json!([]));
                            *n = field.clone();
                            n["attrs"]["sourceMarks"] = marks.clone();
                            if marks.as_array().is_some_and(|m| !m.is_empty()) {
                                n["marks"] = marks;
                            }
                        }
                    }
                }
                return value;
            }
        }
    }
    if typ == "p"
        && !node.descendants().any(|n| {
            n.is_element()
                && n.tag_name().name() == "drawing"
                && !crate::docx_pictures::can_read(n, &rels.pictures)
        })
        && !node.descendants().any(|n| {
            n.is_element()
                && matches!(
                    n.tag_name().name(),
                    "pict"
                        | "AlternateContent"
                        | "object"
                        | "fldChar"
                        | "fldSimple"
                        | "instrText"
                        | "ins"
                        | "del"
                        | "sdt"
                        | "oMath"
                )
        })
    {
        let mut attrs = json!({"officeId":id});
        let pr = child(node, "pPr");
        let style = pr
            .and_then(|p| child(p, "pStyle"))
            .and_then(|s| attr(s, "val"))
            .unwrap_or("");
        let heading = tabs
            .paragraph_format(node, &Value::Null)
            .and_then(|f| crate::docx_paragraph::outline_level(&f))
            .or_else(|| {
                style
                    .to_lowercase()
                    .strip_prefix("heading")
                    .and_then(|s| s.parse::<u64>().ok())
                    .filter(|n| (1..=9).contains(n))
                    .map(|n| n - 1)
            })
            .filter(|n| *n < 9)
            .map(|n| n + 1);
        if let Some(level) = heading {
            attrs["level"] = json!(level.clamp(1, 9));
        }
        if let Some(align) = pr.and_then(|p| child(p, "jc")).and_then(|n| attr(n, "val")) {
            attrs["textAlign"] = json!(if align == "both" { "justify" } else { align });
        }
        if let Some(list) = numbering.paragraph(node) {
            attrs["numbering"] = list;
        }
        if let Some(t) = tabs.paragraph(node, &attrs["numbering"]) {
            attrs["tabs"] = t;
        }
        if let Some(p) = tabs.paragraph_format(node, &attrs["numbering"]) {
            attrs["paragraphFormat"] = p;
        }
        let mut content = vec![];
        for run in node
            .descendants()
            .filter(|n| n.is_element() && n.tag_name().name() == "r")
        {
            let rp = child(run, "rPr");
            let mut marks = vec![];
            for (xml, mark) in [
                ("b", "bold"),
                ("i", "italic"),
                ("u", "underline"),
                ("strike", "strike"),
            ] {
                if let Some(p) = rp.and_then(|p| child(p, xml)) {
                    if matches!(attr(p, "val"), Some("0" | "false" | "off" | "none")) {
                        marks.push(json!({"type":mark,"attrs":{"value":false}}));
                    } else {
                        marks.push(json!({"type":mark}));
                    }
                }
            }
            let mut ts = serde_json::Map::new();
            if let Some(c) = rp
                .and_then(|p| child(p, "color"))
                .and_then(|n| attr(n, "val"))
            {
                if c != "auto" {
                    ts.insert("color".into(), json!(format!("#{c}")));
                }
            }
            if let Some(s) = rp
                .and_then(|p| child(p, "sz"))
                .and_then(|n| attr(n, "val"))
                .and_then(|s| s.parse::<f64>().ok())
            {
                ts.insert("fontSize".into(), json!(s / 2.0));
            }
            if let Some(f) = rp
                .and_then(|p| child(p, "rFonts"))
                .and_then(|n| attr(n, "ascii"))
            {
                ts.insert("fontFamily".into(), json!(f));
            }
            // Word allows a highlight over text shading. Keep the two
            // layers separate so removing a highlight reveals the fill.
            if let Some(color) = rp
                .and_then(|p| child(p, "shd"))
                .and_then(|n| attr(n, "fill"))
                .filter(|s| s.len() == 6 && s.bytes().all(|b| b.is_ascii_hexdigit()))
            {
                ts.insert("shading".into(), json!(format!("#{color}")));
            }
            if !ts.is_empty() {
                marks.push(json!({"type":"textStyle","attrs":ts}));
            }
            if let Some(color) = rp
                .and_then(|p| child(p, "highlight"))
                .and_then(|n| attr(n, "val"))
                .and_then(highlight_color)
            {
                marks.push(json!({"type":"highlight","attrs":{"color":color}}));
            }
            if let Some(link) = run.ancestors().find(|n| n.has_tag_name((W, "hyperlink"))) {
                // An external target can have a destination anchor in that
                // file. It must not turn into a jump in the current document.
                let anchor = link.attribute((W, "anchor")).filter(|s| !s.is_empty());
                let href = match link.attribute((R, "id")) {
                    Some(id) => rels.targets.get(id).map(|target| match anchor {
                        Some(a) if !target.contains('#') => format!("{target}#{a}"),
                        _ => target.clone(),
                    }),
                    None => anchor.map(|name| format!("#{name}")),
                };
                if let Some(href) = href {
                    let mut attrs = json!({"href":href});
                    if let Some(tip) = link.attribute((W, "tooltip")).filter(|s| !s.is_empty()) {
                        attrs["tooltip"] = json!(tip);
                    }
                    marks.push(json!({"type":"link","attrs":attrs}));
                }
            }
            for part in run.children().filter(|n| n.is_element()) {
                match part.tag_name().name() {
                    "t" => {
                        let text = part.text().unwrap_or("");
                        if !text.is_empty() {
                            let mut text = json!({"type":"text","text":text});
                            if !marks.is_empty() {
                                text["marks"] = json!(marks);
                            }
                            content.push(text);
                        }
                    }
                    "footnoteReference" | "endnoteReference" => {
                        if let Some(mut note) = crate::docx_notes::read(run, part) {
                            if !marks.is_empty() {
                                note["marks"] = json!(marks);
                            }
                            content.push(note);
                        }
                    }
                    "drawing" => {
                        if let Some(mut image) = crate::docx_pictures::read(part, &rels.pictures) {
                            if !marks.is_empty() {
                                image["marks"] = json!(marks);
                            }
                            content.push(image);
                        }
                    }
                    "tab" => {
                        let mut tab = json!({"type":"text","text":"\t"});
                        if !marks.is_empty() {
                            tab["marks"] = json!(marks);
                        }
                        content.push(tab);
                    }
                    "br" | "cr" => {
                        let mut value = json!({"type":"hardBreak"});
                        if !marks.is_empty() {
                            value["marks"] = json!(marks);
                        }
                        if let Some(kind) = part
                            .attribute((W, "type"))
                            .filter(|v| ["page", "column", "textWrapping"].contains(v))
                        {
                            value["attrs"]["breakType"] = json!(kind);
                        }
                        if let Some(clear) = part.attribute((W, "clear")) {
                            value["attrs"]["clear"] = json!(clear);
                        }
                        content.push(value);
                    }
                    _ => {}
                }
            }
        }
        return json!({"type":if heading.is_some(){"heading"}else{"paragraph"},"attrs":attrs,"content":content});
    }
    if typ == "tbl" {
        if let Some(table) = crate::docx_tables::read(node, rels, numbering, tabs, id) {
            return table;
        }
    }
    if typ == "sdt" {
        if let Some(toc) = crate::docx_references::read(node, id) {
            return toc;
        }
    }
    let mut attrs = json!({"officeId":id,"label":format!("Preserved Word {typ}")});
    let text = preserved_text(node, &mut attrs, rels);
    json!({"type":"officeBlock","attrs":attrs,"content":[{"type":"paragraph","content":[{"type":"text","text":text}]}]})
}
pub fn export(
    document: &Value,
    pkg: Option<&Package>,
    baseline: Option<&Value>,
) -> Result<Vec<u8>, String> {
    export_impl(document, pkg, baseline, false)
}
pub(crate) fn export_review(
    document: &Value,
    pkg: Option<&Package>,
    baseline: Option<&Value>,
) -> Result<Package, String> {
    Package::from_bytes(export_impl(document, pkg, baseline, true)?)
}
fn export_impl(
    document: &Value,
    pkg: Option<&Package>,
    baseline: Option<&Value>,
    review: bool,
) -> Result<Vec<u8>, String> {
    if let (Some(p), Some(b)) = (pkg, baseline) {
        if document == b && !review {
            return Ok(p.original.clone());
        }
    }
    let mut result = pkg.cloned().unwrap_or_else(new_package);
    let noted = crate::docx_notes::prepare(document, &mut result)?;
    let document = &noted;
    crate::docx_tabs::write_default(document, &mut result)?;
    crate::docx_styles::write(document, &mut result)?;
    let numbered = crate::docx_numbering::prepare(document, &mut result)?;
    let original_xml = result.text("word/document.xml")?.to_string();
    let projected = crate::docx_bookmarks::project(&numbered, &original_xml)?;
    let mut commented = crate::docx_comments::project(&projected, baseline, &mut result)?;
    let document = &mut commented;
    let mut managed = crate::docx_bookmarks::source_ids(baseline);
    managed.extend(crate::docx_bookmarks::source_ids(Some(document)));
    let xml = crate::docx_bookmarks::strip(&original_xml, &managed)?;
    let mut managed_comments = crate::docx_comments::source_ids(baseline);
    managed_comments.extend(crate::docx_comments::source_ids(Some(document)));
    let xml = crate::docx_comments::strip(&xml, &managed_comments)?;
    let dom = parse(&xml)?;
    let body = dom
        .descendants()
        .find(|n| n.tag_name().name() == "body")
        .ok_or("Word body missing")?;
    let originals: Vec<_> = body
        .children()
        .filter(|n| n.is_element() && n.tag_name().name() != "sectPr")
        .collect();
    let baseline_nodes = baseline.and_then(|b| b["content"].as_array());
    let mut old = HashMap::new();
    let mut sources = HashMap::new();
    for (i, n) in originals.iter().enumerate() {
        crate::docx_tables::source_map(*n, format!("word-{i}"), &mut sources);
    }
    if let Some(nodes) = baseline_nodes {
        for b in nodes {
            crate::docx_tables::collect_old(b, &sources, &mut old);
        }
    }
    let namespaces = extra_namespaces(body);
    let rels = relations(&result);
    crate::docx_pictures::prepare(document, &dom, &rels.pictures)?;
    let mut links = rels.targets;
    let relationship_path = "word/_rels/document.xml.rels";
    let rels = result
        .text(relationship_path)
        .map(str::to_owned)
        .unwrap_or_else(|_| format!("<Relationships xmlns=\"{REL_NS}\"/>"));
    let rd = parse(&rels)?;
    let root = rd.root_element();
    // A drawing or another part can have the same external target. Reuse
    // only hyperlinks, keeping every other relationship ID reserved.
    let is_link = |node: roxmltree::Node| {
        node.has_tag_name((REL_NS, "Relationship"))
            && attr(node, "Type").is_some_and(|t| t.ends_with("/hyperlink"))
            && attr(node, "TargetMode") == Some("External")
    };
    let mut by_target = HashMap::<String, String>::new();
    for rel in root.children().filter(|n| is_link(*n)) {
        if let (Some(id), Some(target)) = (attr(rel, "Id"), attr(rel, "Target")) {
            by_target.insert(target.to_owned(), id.to_owned());
        }
    }
    fn collect_links(n: &Value, out: &mut Vec<String>) {
        if let Some(marks) = n["marks"].as_array() {
            for m in marks {
                if m["type"] == "link" {
                    if let Some(href) = m["attrs"]["href"].as_str() {
                        if ["https://", "http://", "mailto:"].iter().any(|scheme| {
                            href.get(..scheme.len())
                                .is_some_and(|prefix| prefix.eq_ignore_ascii_case(scheme))
                        }) {
                            out.push(href.into());
                        }
                    }
                }
            }
        }
        if let Some(a) = n["content"].as_array() {
            for c in a {
                collect_links(c, out)
            }
        }
    }
    let mut targets = vec![];
    collect_links(document, &mut targets);
    let mut additions = String::new();
    for target in targets {
        if !by_target.contains_key(&target) {
            let mut num = links.len() + 1;
            while links.contains_key(&format!("folioLink{num}")) {
                num += 1;
            }
            let id = format!("folioLink{num}");
            additions.push_str(&format!("<Relationship xmlns=\"{REL_NS}\" Id=\"{id}\" Type=\"{R}/hyperlink\" Target=\"{}\" TargetMode=\"External\"/>",esc(&target)));
            links.insert(id.clone(), target.clone());
            by_target.insert(target, id);
        }
    }
    let mut content = String::new();
    let blocks = document["content"].as_array().ok_or("Invalid document")?;
    for (i, n) in blocks.iter().enumerate() {
        let mut written = write_block(n, &old, &by_target, &namespaces);
        // Enter duplicates the paragraph identity. The section break belongs
        // to the final resulting paragraph, just like its original end mark.
        if let Some(id) = n["attrs"]["officeId"].as_str() {
            if blocks[i + 1..]
                .iter()
                .any(|later| later["attrs"]["officeId"] == id)
            {
                written = crate::docx_page_setup::strip_paragraph_boundary(&written, &namespaces)?;
            }
        }
        if review && n["type"] == "workbookBlock" {
            content.push_str(&crate::docx_revisions::mark_binding(
                &written,
                &namespaces,
                i,
            )?);
        } else {
            content.push_str(&written);
        }
    }
    if let Some(section) = child(body, "sectPr") {
        content.push_str(raw(&xml, section));
    }
    let output_xml = replace_inner(&xml, body, &content);
    crate::docx_bookmarks::check_generated(document, &output_xml)?;
    crate::docx_bookmarks::check_preserved(&original_xml, &output_xml, &managed)?;
    crate::docx_comments::check(&original_xml, &output_xml, &managed_comments, document)?;
    crate::docx_revisions::check_retained(&original_xml, &output_xml)?;
    crate::docx_page_setup::check_retained(&original_xml, &output_xml)?;
    // When a link was edited or removed, do not leak its former URL into
    // the new file. Keep IDs still used by another link, object or field.
    let original_links = dom
        .descendants()
        .filter(|n| n.has_tag_name((W, "hyperlink")))
        .filter_map(|n| n.attribute((R, "id")))
        .collect::<std::collections::HashSet<_>>();
    let mut removed = false;
    if !original_links.is_empty() || !additions.is_empty() {
        let edited = parse(&output_xml)?;
        let keep = edited
            .descendants()
            .flat_map(|n| n.attributes())
            .filter(|a| a.namespace() == Some(R))
            .map(|a| a.value())
            .collect::<std::collections::HashSet<_>>();
        let mut inner = String::new();
        for node in root.children() {
            if is_link(node)
                && attr(node, "Id")
                    .is_some_and(|id| original_links.contains(id) && !keep.contains(id))
            {
                removed = true;
                continue;
            }
            inner.push_str(raw(&rels, node));
        }
        if removed || !additions.is_empty() {
            inner.push_str(&additions);
            result.set(relationship_path, replace_inner(&rels, root, &inner));
        }
    }
    result.set("word/document.xml", output_xml);
    result.bytes()
}
pub(crate) fn write_block(
    node: &Value,
    old: &crate::docx_tables::Originals<'_, '_>,
    links: &HashMap<String, String>,
    namespaces: &str,
) -> String {
    if let Some(events) = node["attrs"].get(crate::docx_comments::EVENTS) {
        let mut plain = node.clone();
        plain["attrs"]
            .as_object_mut()
            .unwrap()
            .remove(crate::docx_comments::EVENTS);
        if plain["attrs"].as_object().is_some_and(|a| a.is_empty()) {
            plain.as_object_mut().unwrap().remove("attrs");
        }
        let xml = write_block(&plain, old, links, namespaces);
        return crate::docx_bookmarks::inject_xml(&xml, events, namespaces);
    }
    if let Some(events) = node["attrs"].get(crate::docx_bookmarks::EVENTS) {
        let mut plain = node.clone();
        plain["attrs"]
            .as_object_mut()
            .unwrap()
            .remove(crate::docx_bookmarks::EVENTS);
        if plain["attrs"].as_object().is_some_and(|a| a.is_empty()) {
            plain.as_object_mut().unwrap().remove("attrs");
        }
        let xml = write_block_content(&plain, old, links, namespaces);
        return crate::docx_bookmarks::inject(&xml, events, namespaces);
    }
    write_block_content(node, old, links, namespaces)
}
fn write_block_content(
    node: &Value,
    old: &crate::docx_tables::Originals<'_, '_>,
    links: &HashMap<String, String>,
    namespaces: &str,
) -> String {
    let previous = node["attrs"]["officeId"]
        .as_str()
        .and_then(|id| old.get(id))
        .map(|(before, original)| (*before, crate::docx_tables::original_xml(*original)));
    if let Some((before, xml)) = previous {
        if before == node {
            return xml.to_string();
        }
    }
    if node["type"] == "officeBlock" {
        return previous
            .map(|(_, xml)| xml.to_string())
            .unwrap_or_else(|| paragraph(&crate::workspace::document_text(node), ""));
    }
    if node["type"] == "tableOfContents" {
        return crate::docx_references::write(node);
    }
    if node["type"] == "workbookBlock" {
        return node["content"]
            .as_array()
            .map(|a| {
                a.iter()
                    .map(|n| write_block(n, old, links, namespaces))
                    .collect()
            })
            .unwrap_or_default();
    }
    match node["type"].as_str().unwrap_or("") {
        "paragraph" | "heading" => {
            let mut props = previous
                .and_then(|(_, xml)| extract_props(xml, namespaces))
                .unwrap_or_default();
            let before = previous.map(|p| p.0);
            let heading_changed = before.is_none()
                || before.is_some_and(|b| {
                    b["type"] != node["type"] || b["attrs"]["level"] != node["attrs"]["level"]
                });
            let align_changed = before.is_none()
                || before.is_some_and(|b| b["attrs"]["textAlign"] != node["attrs"]["textAlign"]);
            if heading_changed {
                props = set_prop(
                    &props,
                    namespaces,
                    "pStyle",
                    if node["type"] == "heading" {
                        format!(
                            "<w:pStyle w:val=\"Heading{}\"/>",
                            node["attrs"]["level"].as_u64().unwrap_or(1)
                        )
                    } else {
                        String::new()
                    },
                );
            }
            let style = &node["attrs"]["paragraphFormat"]["styleId"];
            let style_changed =
                before.is_some_and(|b| b["attrs"]["paragraphFormat"]["styleId"] != *style);
            let inherited_outline_changed = before.is_some_and(|b| {
                b["attrs"]["paragraphFormat"]["inheritedOutlineLevel"]
                    != node["attrs"]["paragraphFormat"]["inheritedOutlineLevel"]
            });
            // Explicit outline edits change structure without substituting the visual style.
            let direct_outline = node["attrs"]["paragraphFormat"]["direct"]
                .get("outlineLevel")
                .is_some()
                || before.is_some_and(|b| {
                    b["attrs"]["paragraphFormat"]["direct"]
                        .get("outlineLevel")
                        .is_some()
                });
            if (direct_outline && !style.is_null())
                || style_changed
                || (inherited_outline_changed && !style.is_null())
                || (before.is_none()
                    && !style.is_null()
                    && (node["type"] != "heading"
                        || node["attrs"]["paragraphFormat"]["inheritedOutlineLevel"]
                            .as_u64()
                            .is_some_and(|n| Some(n + 1) == node["attrs"]["level"].as_u64())))
            {
                props = set_prop(
                    &props,
                    namespaces,
                    "pStyle",
                    style
                        .as_str()
                        .map(|s| format!("<w:pStyle w:val=\"{}\"/>", esc(s)))
                        .unwrap_or_default(),
                );
            }
            if align_changed {
                props = set_prop(
                    &props,
                    namespaces,
                    "jc",
                    node["attrs"]["textAlign"]
                        .as_str()
                        .map(|a| {
                            format!(
                                "<w:jc w:val=\"{}\"/>",
                                esc(if a == "justify" { "both" } else { a })
                            )
                        })
                        .unwrap_or_default(),
                );
            }
            if before.is_none()
                || before.is_some_and(|b| b["attrs"]["numbering"] != node["attrs"]["numbering"])
            {
                let numbering = &node["attrs"]["numbering"];
                let property = if let Some(id) = numbering["numId"].as_str() {
                    format!(
                        "<w:numPr><w:ilvl w:val=\"{}\"/><w:numId w:val=\"{}\"/></w:numPr>",
                        numbering["level"].as_u64().unwrap_or(0),
                        esc(id)
                    )
                } else if before.is_some_and(|b| !b["attrs"]["numbering"].is_null()) {
                    "<w:numPr><w:numId w:val=\"0\"/></w:numPr>".into()
                } else {
                    String::new()
                };
                props = set_prop(&props, namespaces, "numPr", property);
            }
            if before.is_none()
                || before.is_some_and(|b| {
                    b["attrs"]["tabs"]["direct"] != node["attrs"]["tabs"]["direct"]
                })
            {
                props = set_prop(
                    &props,
                    namespaces,
                    "tabs",
                    crate::docx_tabs::xml(&node["attrs"]["tabs"]),
                );
            }
            props = crate::docx_paragraph::patch(props, namespaces, node, before);
            if let Some((b, original)) = previous.filter(|(b, _)| b["content"] == node["content"]) {
                let _ = b;
                let wrapped = wrap_fragment(original, namespaces);
                if let Ok(d) = parse(&wrapped) {
                    if let Some(p) = d
                        .root_element()
                        .children()
                        .find(|n| n.has_tag_name((W, "p")))
                    {
                        let inline = p
                            .children()
                            .filter(|n| !n.has_tag_name((W, "pPr")))
                            .map(|n| raw(&wrapped, n))
                            .collect::<String>();
                        let changed = replace_inner(&wrapped, p, &format!("{props}{inline}"));
                        if let Ok(d) = parse(&changed) {
                            if let Some(p) = d
                                .root_element()
                                .children()
                                .find(|n| n.has_tag_name((W, "p")))
                            {
                                return raw(&changed, p).into();
                            }
                        }
                    }
                }
            }
            let inline = node["content"]
                .as_array()
                .map(|a| a.iter().map(|n| write_inline(n, links)).collect::<String>())
                .unwrap_or_default();
            format!("<w:p xmlns:w=\"{W}\" xmlns:r=\"{R}\"{namespaces}>{props}{inline}</w:p>")
        }
        "table" => crate::docx_tables::write(node, old, links, namespaces),
        _ => paragraph(&crate::workspace::document_text(node), ""),
    }
}
pub(crate) fn paragraph(text: &str, props: &str) -> String {
    format!(
        "<w:p xmlns:w=\"{W}\">{props}<w:r><w:t xml:space=\"preserve\">{}</w:t></w:r></w:p>",
        esc(text)
    )
}
fn write_inline(n: &Value, links: &HashMap<String, String>) -> String {
    // Editor marks arrive in arbitrary order, and pasted text often has
    // several at once. Each generated property occurs once in schema order.
    let mut props = std::collections::BTreeMap::new();
    let mut add = |tag: &str, value: String| {
        props.insert(crate::docx_track_properties::run_rank(tag), value);
    };
    if let Some(a) = n["marks"].as_array() {
        for m in a {
            match m["type"].as_str().unwrap_or("") {
                "bold" | "italic" | "underline" | "strike" => {
                    let tag = match m["type"].as_str().unwrap() {
                        "bold" => "b",
                        "italic" => "i",
                        "underline" => "u",
                        _ => "strike",
                    };
                    let val = if m["attrs"]["value"] == false {
                        if tag == "u" {
                            "none"
                        } else {
                            "0"
                        }
                    } else if tag == "u" {
                        "single"
                    } else {
                        "1"
                    };
                    add(tag, format!("<w:{tag} w:val=\"{val}\"/>"));
                }
                "highlight" => {
                    if let Some(color) = m["attrs"]["color"].as_str() {
                        let hex = color.trim_start_matches('#');
                        if let Some((name, _)) = HIGHLIGHTS
                            .iter()
                            .find(|(_, rgb)| rgb[1..].eq_ignore_ascii_case(hex))
                        {
                            add("highlight", format!("<w:highlight w:val=\"{name}\"/>"));
                        } else if let Some(shading) = run_shading(hex) {
                            // Previous Folio files and pasted HTML can have
                            // arbitrary RGB highlights. Word needs shading.
                            add("shd", shading);
                        }
                    }
                }
                "textStyle" => {
                    if let Some(shading) = m["attrs"]["shading"].as_str().and_then(run_shading) {
                        add("shd", shading);
                    }
                    if let Some(c) = m["attrs"]["color"].as_str() {
                        add(
                            "color",
                            format!("<w:color w:val=\"{}\"/>", esc(c.trim_start_matches('#'))),
                        );
                    }
                    if let Some(s) = m["attrs"]["fontSize"].as_f64().or_else(|| {
                        // Match the pixel sizes used by older Folio menus.
                        match m["attrs"]["fontSize"].as_str()? {
                            "small" => Some(7.5),
                            "large" => Some(13.5),
                            "huge" => Some(16.5),
                            other => other.parse::<f64>().ok(),
                        }
                    }) {
                        add(
                            "sz",
                            format!("<w:sz w:val=\"{}\"/>", (s * 2.0).round() as u32),
                        );
                    }
                    if let Some(f) = m["attrs"]["fontFamily"].as_str() {
                        add(
                            "rFonts",
                            format!("<w:rFonts w:ascii=\"{}\" w:hAnsi=\"{}\"/>", esc(f), esc(f)),
                        );
                    }
                }
                _ => {}
            }
        }
    }
    let marks = props.into_values().collect::<String>();
    if n["type"] == "pageField" {
        return crate::docx_fields::write(n, &marks);
    }
    if n["type"] == "noteRef" {
        return crate::docx_notes::write(n, &marks);
    }
    if n["type"] == "image" {
        return wrap_hyperlink(n, links, crate::docx_pictures::write(n, &marks));
    }
    let text = n["text"].as_str().unwrap_or("");
    let mut inline = String::new();
    if n["type"] == "hardBreak" {
        let mut attrs = String::new();
        if let Some(kind) = n["attrs"]["breakType"]
            .as_str()
            .filter(|v| ["page", "column", "textWrapping"].contains(v))
        {
            attrs.push_str(&format!(" w:type=\"{kind}\""));
        }
        if let Some(clear) = n["attrs"]["clear"].as_str() {
            attrs.push_str(&format!(" w:clear=\"{}\"", esc(clear)));
        }
        inline.push_str(&format!("<w:br{attrs}/>"));
    } else {
        for (i, part) in text.split('\t').enumerate() {
            if i > 0 {
                inline.push_str("<w:tab/>");
            }
            if !part.is_empty() {
                inline.push_str(&format!("<w:t xml:space=\"preserve\">{}</w:t>", esc(part)));
            }
        }
    }
    let run = format!("<w:r><w:rPr>{marks}</w:rPr>{inline}</w:r>");
    wrap_hyperlink(n, links, run)
}

fn wrap_hyperlink(n: &Value, links: &HashMap<String, String>, run: String) -> String {
    let Some(link) = n["marks"]
        .as_array()
        .and_then(|a| a.iter().find(|m| m["type"] == "link"))
        .map(|m| &m["attrs"])
    else {
        return run;
    };
    let Some(href) = link["href"].as_str() else {
        return run;
    };
    let target = if let Some(anchor) = href.strip_prefix('#') {
        format!("w:anchor=\"{}\"", esc(anchor))
    } else if let Some(id) = links.get(href) {
        format!("r:id=\"{}\"", esc(id))
    } else {
        return run;
    };
    let tip = link["tooltip"]
        .as_str()
        .filter(|t| !t.is_empty())
        .map(|s| format!(" w:tooltip=\"{}\"", esc(s)))
        .unwrap_or_default();
    format!("<w:hyperlink {target}{tip}>{run}</w:hyperlink>")
}
pub(crate) fn new_package() -> Package {
    let mut p = Package::default();
    p.set("[Content_Types].xml",format!("{XML_HEAD}<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/><Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/></Types>"));
    p.set("_rels/.rels",format!("{XML_HEAD}<Relationships xmlns=\"{REL_NS}\"><Relationship Id=\"rId1\" Type=\"{R}/officeDocument\" Target=\"word/document.xml\"/></Relationships>"));
    p.set("word/_rels/document.xml.rels",format!("{XML_HEAD}<Relationships xmlns=\"{REL_NS}\"><Relationship Id=\"rIdStyles\" Type=\"{R}/styles\" Target=\"styles.xml\"/></Relationships>"));
    p.set("word/document.xml",format!("{XML_HEAD}<w:document xmlns:w=\"{W}\" xmlns:r=\"{R}\"><w:body><w:sectPr><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\"/></w:sectPr></w:body></w:document>"));
    // Match the native editor's house styles, so creating an unused style does
    // not restyle an existing native document when inheritance is materialized.
    let headings = [
        (48, 0, 270, false),
        (36, 270, 180, false),
        (29, 210, 180, false),
        (30, 120, 0, true),
        (27, 120, 0, true),
        (24, 120, 0, true),
    ];
    p.set("word/styles.xml",format!("{XML_HEAD}<w:styles xmlns:w=\"{W}\"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"Aptos\" w:hAnsi=\"Aptos\"/><w:color w:val=\"242424\"/><w:sz w:val=\"24\"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:before=\"0\" w:after=\"180\" w:line=\"336\" w:lineRule=\"auto\"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/></w:style>{}</w:styles>",headings.iter().enumerate().map(|(i,(size,before,after,bold))|format!("<w:style w:type=\"paragraph\" w:styleId=\"Heading{}\"><w:name w:val=\"Heading {}\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:pPr><w:spacing w:before=\"{before}\" w:after=\"{after}\"/><w:outlineLvl w:val=\"{i}\"/></w:pPr><w:rPr>{}<w:sz w:val=\"{size}\"/></w:rPr></w:style>",i+1,i+1,if *bold {"<w:b/>"} else {""})).collect::<String>()));
    p
}

/// Extra prefixes in force at the destination of a Word fragment.
/// wrap_fragment already supplies the standard w and r bindings.
pub(crate) fn extra_namespaces(node: roxmltree::Node) -> String {
    node.namespaces()
        .filter(|n| !matches!(n.name(), Some("w" | "r")))
        .map(|n| match n.name() {
            Some(prefix) => format!(" xmlns:{prefix}=\"{}\"", esc(n.uri())),
            None => format!(" xmlns=\"{}\"", esc(n.uri())),
        })
        .collect::<String>()
}
pub(crate) fn wrap_fragment(xml: &str, namespaces: &str) -> String {
    format!("<root xmlns:w=\"{W}\" xmlns:r=\"{R}\"{namespaces}>{xml}</root>")
}
fn extract_props(xml: &str, namespaces: &str) -> Option<String> {
    let wrapped = wrap_fragment(xml, namespaces);
    let d = parse(&wrapped).ok()?;
    let p = d
        .root_element()
        .children()
        .find(|n| n.has_tag_name((W, "p")))?;
    let props = p.children().find(|n| n.has_tag_name((W, "pPr")))?;
    Some(raw(&wrapped, props).into())
}
pub(crate) fn set_prop(props: &str, namespaces: &str, name: &str, value: String) -> String {
    // Replace the entire property (including compound numPr), not just its
    // first self-closing descendant. Keep unmodeled properties and schema order.
    let wrapped = wrap_fragment(props, namespaces);
    let Ok(d) = parse(&wrapped) else {
        return props.into();
    };
    let order = [
        "pStyle",
        "keepNext",
        "keepLines",
        "pageBreakBefore",
        "framePr",
        "widowControl",
        "numPr",
        "suppressLineNumbers",
        "pBdr",
        "shd",
        "tabs",
        "suppressAutoHyphens",
        "kinsoku",
        "wordWrap",
        "overflowPunct",
        "topLinePunct",
        "autoSpaceDE",
        "autoSpaceDN",
        "bidi",
        "adjustRightInd",
        "snapToGrid",
        "spacing",
        "ind",
        "contextualSpacing",
        "mirrorIndents",
        "suppressOverlap",
        "jc",
        "textDirection",
        "textAlignment",
        "textboxTightWrap",
        "outlineLvl",
        "divId",
        "cnfStyle",
        "rPr",
        "sectPr",
        "pPrChange",
    ];
    let rank = |n: &str| order.iter().position(|s| *s == n).unwrap_or(usize::MAX);
    let mut children = vec![];
    if let Some(p) = d
        .root_element()
        .children()
        .find(|n| n.has_tag_name((W, "pPr")))
    {
        for n in p.children() {
            if n.has_tag_name((W, name)) {
                continue;
            }
            children.push((rank(n.tag_name().name()), raw(&wrapped, n).to_string()));
        }
    }
    if !value.is_empty() {
        children.push((rank(name), value));
    }
    children.sort_by_key(|(rank, _)| *rank);
    let inner = children.into_iter().map(|(_, xml)| xml).collect::<String>();
    if let Some(p) = d
        .root_element()
        .children()
        .find(|n| n.has_tag_name((W, "pPr")))
    {
        let patched = replace_inner(&wrapped, p, &inner);
        if let Ok(dom) = parse(&patched) {
            if let Some(p) = dom
                .root_element()
                .children()
                .find(|n| n.has_tag_name((W, "pPr")))
            {
                return standalone_xml(&patched, p);
            }
        }
    }
    format!("<w:pPr xmlns:w=\"{W}\">{inner}</w:pPr>")
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn screen_tips_survive_internal_web_mail_and_edited_destinations() {
        let rels = "word/_rels/document.xml.rels";
        let old = "HTTPS://example.org/archive?a=1&b=2";
        let tip = "Oak & Pine – <New> \"plan\"";
        let make = |text: &str, href: &str| {
            json!({
                "type":"text", "text":text, "marks":[{"type":"link","attrs":{"href":href,"tooltip":tip}}]
            })
        };
        let data = json!({"type":"doc","content":[{"type":"paragraph","content":[
            make("Open",old), make("jump","#_Place"), make("second",old), make("contact","mailto:hello@example.org")
        ]}]});
        let pkg = Package::from_bytes(export(&data, None, None).unwrap()).unwrap();
        let (parsed, _) = import(&pkg).unwrap();
        assert_eq!(
            parsed["content"][0]["content"],
            data["content"][0]["content"]
        );
        let mut edited = parsed.clone();
        let runs = &mut edited["content"][0]["content"];
        runs[0] = make("Open", "https://example.org/new");
        runs[1]["marks"][0]["attrs"]
            .as_object_mut()
            .unwrap()
            .remove("tooltip");
        let shared =
            Package::from_bytes(export(&edited, Some(&pkg), Some(&parsed)).unwrap()).unwrap();
        assert!(shared.text(rels).unwrap().contains("archive"));
        let (again, _) = import(&shared).unwrap();
        assert_eq!(
            again["content"][0]["content"],
            edited["content"][0]["content"]
        );
        let mut removed = again.clone();
        removed["content"][0]["content"][2] = json!({"type":"text","text":"second"});
        let final_pkg =
            Package::from_bytes(export(&removed, Some(&shared), Some(&again)).unwrap()).unwrap();
        assert!(!final_pkg.text(rels).unwrap().contains("archive"));
        assert!(final_pkg
            .text(rels)
            .unwrap()
            .contains("mailto:hello@example.org"));
        assert_eq!(
            import(&final_pkg).unwrap().0["content"][0]["content"],
            removed["content"][0]["content"]
        );
    }

    #[test]
    fn external_link_anchor_is_not_a_jump_and_is_distinct_from_image_relationships() {
        let mut pkg = new_package();
        let rels = "word/_rels/document.xml.rels";
        let target = "https://example.org/one";
        let xml = pkg.text("word/document.xml").unwrap().replace("<w:body>", r#"<w:body><w:p><w:hyperlink r:id="web" w:anchor="Charts" w:tooltip="Show chart"><w:r><w:t>View</w:t></w:r></w:hyperlink></w:p>"#);
        pkg.set("word/document.xml", xml);
        pkg.set(rels,format!(r#"<Relationships xmlns="{REL_NS}"><Relationship Id="web" Type="{R}/hyperlink" Target="{target}" TargetMode="External"/><Relationship Id="folioLink3" Type="{R}/image" Target="{target}#Charts" TargetMode="External"/></Relationships>"#));
        let (source, _) = import(&pkg).unwrap();
        let mut new = source.clone();
        let run = &mut new["content"][0]["content"][0];
        assert_eq!(
            run["marks"][0]["attrs"],
            json!({"href":format!("{target}#Charts"),"tooltip":"Show chart"})
        );
        run["text"] = json!("Open chart");
        let changed =
            Package::from_bytes(export(&new, Some(&pkg), Some(&source)).unwrap()).unwrap();
        let d = parse(changed.text(rels).unwrap()).unwrap();
        assert_eq!(
            d.root_element()
                .children()
                .filter(|n| attr(*n, "Id") == Some("folioLink3"))
                .count(),
            1
        );
        let result = changed.text("word/document.xml").unwrap();
        assert!(!result.contains("r:id=\"folioLink3\""));
        assert_eq!(
            import(&changed).unwrap().0["content"][0]["content"],
            new["content"][0]["content"]
        );
    }

    #[test]
    fn generated_text_styles_follow_word_run_order_independent_of_paste_order() {
        let doc = json!({"type":"doc","content":[{"type":"paragraph","content":[
            {"type":"text","text":"Budget","marks":[
              {"type":"highlight","attrs":{"color":"#FEEDAA"}},
              {"type":"underline"},{"type":"italic"},{"type":"bold"},{"type":"strike"},
              {"type":"bold","attrs":{"value":false}},
              {"type":"textStyle","attrs":{"fontFamily":"Georgia","fontSize":13.5,"color":"#123456"}}
            ]}
        ]}]});
        let pkg = Package::from_bytes(export(&doc, None, None).unwrap()).unwrap();
        let xml = parse(pkg.text("word/document.xml").unwrap()).unwrap();
        let props = xml
            .descendants()
            .find(|n| n.has_tag_name((W, "rPr")))
            .unwrap();
        let children = props
            .children()
            .filter(|n| n.is_element())
            .collect::<Vec<_>>();
        assert_eq!(
            children
                .iter()
                .map(|n| n.tag_name().name())
                .collect::<Vec<_>>(),
            ["rFonts", "b", "i", "strike", "color", "sz", "u", "shd"]
        );
        assert_eq!(attr(children[1], "val"), Some("0"));
        assert_eq!(attr(children[5], "val"), Some("27"));
    }

    #[test]
    fn old_size_menu_labels_export_at_their_visible_point_sizes() {
        for (label, points) in [("small", 7.5), ("large", 13.5), ("huge", 16.5)] {
            let doc = json!({"type":"doc","content":[{"type":"paragraph","content":[
                {"type":"text","text":"Size","marks":[
                    {"type":"textStyle","attrs":{"fontSize":label}}
                ]}
            ]}]});
            let pkg = Package::from_bytes(export(&doc, None, None).unwrap()).unwrap();
            let saved = import(&pkg).unwrap().0;
            assert_eq!(
                saved["content"][0]["content"][0]["marks"][0]["attrs"]["fontSize"],
                points
            );
        }
    }

    #[test]
    fn named_highlights_and_independent_run_shading_are_reversible() {
        for (name, rgb) in HIGHLIGHTS {
            let doc = json!({"type":"doc","content":[{"type":"paragraph","content":[
                {"type":"text","text":"Plan","marks":[
                    {"type":"textStyle","attrs":{"fontSize":13.5,"shading":"#FFFF00"}},
                    {"type":"highlight","attrs":{"color":rgb}},
                    {"type":"underline"}
                ]}
            ]}]});
            let pkg = Package::from_bytes(export(&doc, None, None).unwrap()).unwrap();
            let xml = pkg.text("word/document.xml").unwrap();
            let expected = format!(
                r#"<w:sz w:val="27"/><w:highlight w:val="{name}"/><w:u w:val="single"/><w:shd w:val="clear" w:fill="FFFF00"/>"#
            );
            assert!(xml.contains(&expected), "{name}: {xml}");
            let mut edited = import(&pkg).unwrap().0;
            let run = &mut edited["content"][0]["content"][0];
            let marks = run["marks"].as_array_mut().unwrap();
            assert!(marks
                .iter()
                .any(|m| m["type"] == "highlight" && m["attrs"]["color"] == rgb));
            assert!(marks
                .iter()
                .any(|m| m["type"] == "textStyle" && m["attrs"]["shading"] == "#FFFF00"));
            marks.retain(|m| m["type"] != "highlight");
            let cleared = Package::from_bytes(export(&edited, None, None).unwrap()).unwrap();
            let xml = cleared.text("word/document.xml").unwrap();
            assert!(!xml.contains("w:highlight"));
            assert!(xml.contains("w:fill=\"FFFF00\""));
        }
        assert_eq!(highlight_color("none"), None);
    }

    #[test]
    fn formatted_tabs_are_word_elements_and_round_trip_with_marks() {
        let doc = json!({"type":"doc","content":[{"type":"paragraph","content":[
            {"type":"text","text":"\tA\t\tB\t","marks":[{"type":"bold"},{"type":"link","attrs":{"href":"https://example.org"}}]}
        ]}]});
        let pkg = Package::from_bytes(export(&doc, None, None).unwrap()).unwrap();
        let xml = parse(pkg.text("word/document.xml").unwrap()).unwrap();
        assert_eq!(
            xml.descendants()
                .filter(|n| n.has_tag_name((W, "tab")))
                .count(),
            4
        );
        assert!(!xml
            .descendants()
            .filter(|n| n.has_tag_name((W, "t")))
            .any(|n| n.text().unwrap_or("").contains('\t')));
        let imported = import(&pkg).unwrap().0;
        let runs = imported["content"][0]["content"].as_array().unwrap();
        assert_eq!(
            runs.iter()
                .map(|r| r["text"].as_str().unwrap())
                .collect::<String>(),
            "\tA\t\tB\t"
        );
        assert!(runs
            .iter()
            .all(|r| r["marks"] == doc["content"][0]["content"][0]["marks"]));
    }
    #[test]
    fn word_package_preservation_and_edit() {
        let p = Package::from_bytes(include_bytes!("../../test/fixtures/source.docx").to_vec())
            .unwrap();
        let (doc, _) = import(&p).unwrap();
        assert_eq!(export(&doc, Some(&p), Some(&doc)).unwrap(), p.original);
        let mut edited = doc.clone();
        edited["content"][1]["content"][0]["text"] = json!("Net revenue ");
        edited["content"][1]["attrs"]["textAlign"] = json!("center");
        let out = Package::from_bytes(export(&edited, Some(&p), Some(&doc)).unwrap()).unwrap();
        for (name, bytes) in &p.entries {
            if name != "word/document.xml" {
                assert_eq!(&out.entries[name], bytes, "changed {name}");
            }
        }
        let reimport = import(&out).unwrap().0;
        assert!(crate::workspace::document_text(&reimport).contains("Net revenue"));
        assert_eq!(reimport["content"][1]["attrs"]["textAlign"], "center");
        let dest = std::env::temp_dir().join("folio-verified-edited.docx");
        std::fs::write(dest, &out.original).unwrap();
    }
    #[test]
    fn new_word_file_with_table_and_link() {
        let d = json!({"type":"doc","content":[{"type":"heading","attrs":{"level":1},"content":[{"type":"text","text":"Export verified"}]},{"type":"paragraph","content":[{"type":"text","text":"OpenAI","marks":[{"type":"link","attrs":{"href":"https://openai.com"}}]}]},{"type":"table","content":[{"type":"tableRow","content":[{"type":"tableCell","content":[{"type":"paragraph","content":[{"type":"text","text":"1200"}]}]}]}]}]});
        let bytes = export(&d, None, None).unwrap();
        let pkg = Package::from_bytes(bytes.clone()).unwrap();
        assert!(pkg
            .text("word/_rels/document.xml.rels")
            .unwrap()
            .contains("https://openai.com"));
        import(&pkg).unwrap();
        std::fs::write(std::env::temp_dir().join("folio-verified-new.docx"), bytes).unwrap();
    }
}

const HIGHLIGHTS: [(&str, &str); 16] = [
    ("yellow", "#FFFF00"),
    ("green", "#00FF00"),
    ("cyan", "#00FFFF"),
    ("magenta", "#FF00FF"),
    ("blue", "#0000FF"),
    ("red", "#FF0000"),
    ("darkBlue", "#000080"),
    ("darkCyan", "#008080"),
    ("darkGreen", "#008000"),
    ("darkMagenta", "#800080"),
    ("darkRed", "#800000"),
    ("darkYellow", "#808000"),
    ("darkGray", "#808080"),
    ("lightGray", "#C0C0C0"),
    ("black", "#000000"),
    ("white", "#FFFFFF"),
];

fn highlight_color(name: &str) -> Option<&'static str> {
    HIGHLIGHTS
        .iter()
        .find(|(n, _)| *n == name)
        .map(|(_, color)| *color)
}

fn run_shading(color: &str) -> Option<String> {
    let hex = color.trim_start_matches('#');
    (hex.len() == 6 && hex.bytes().all(|b| b.is_ascii_hexdigit()))
        .then(|| format!("<w:shd w:val=\"clear\" w:fill=\"{hex}\"/>"))
}
