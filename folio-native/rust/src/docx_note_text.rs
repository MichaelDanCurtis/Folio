//! Word Count (W12.09) uses the live document. Deleting a shape or editing
//! a note changes the count even before a new DOCX has been exported.
use serde_json::{json, Value};

fn collect_notes<'a>(
    node: &'a Value,
    seen: &mut std::collections::HashSet<(&'a str, &'a str)>,
    footnotes: &mut Vec<&'a str>,
    endnotes: &mut Vec<&'a str>,
    boxes: &mut Vec<&'a str>,
) {
    if node["type"] == "officeBlock" {
        boxes.extend(
            node["attrs"]["textBoxParagraphs"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Value::as_str),
        );
        return;
    }
    if node["type"] == "noteRef" {
        let attrs = &node["attrs"];
        let Some(kind) = attrs["kind"].as_str() else {
            return;
        };
        // A source note can be referenced more than once. Two freshly
        // inserted notes, even with identical text, don't have ids yet.
        if let Some(id) = attrs["id"].as_str() {
            if !seen.insert((kind, id)) {
                return;
            }
        }
        let text = attrs["text"].as_str().unwrap_or_default();
        match kind {
            "footnote" => footnotes.push(text),
            "endnote" => endnotes.push(text),
            _ => {}
        }
        return;
    }
    for child in node["content"].as_array().into_iter().flatten() {
        collect_notes(child, seen, footnotes, endnotes, boxes);
    }
}

/// Entries in textBoxes are individual paragraphs. A newline within a box
/// paragraph is a manual break. In a note it delimits two paragraphs.
pub fn read(document: &Value) -> Value {
    let (mut footnotes, mut endnotes, mut boxes) = (vec![], vec![], vec![]);
    collect_notes(
        document,
        &mut Default::default(),
        &mut footnotes,
        &mut endnotes,
        &mut boxes,
    );
    json!({"footnotes":footnotes, "endnotes":endnotes, "textBoxes":boxes})
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn notes_and_boxes_skip_separators_and_fallbacks() {
        const W: &str = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";
        const MC: &str = "http://schemas.openxmlformats.org/markup-compatibility/2006";
        let mut pkg = crate::docx::new_package();
        pkg.set(
            "word/footnotes.xml",
            format!(
                r#"<w:footnotes xmlns:w="{W}"><w:footnote w:type="separator" w:id="-1"><w:p><w:r><w:separator/></w:r></w:p></w:footnote><w:footnote w:id="1"><w:p><w:r><w:t>First note</w:t></w:r></w:p><w:p><w:r><w:t>more</w:t></w:r></w:p></w:footnote></w:footnotes>"#
            ),
        );
        pkg.set(
            "word/document.xml",
            format!(
                r#"<w:document xmlns:w="{W}" xmlns:mc="{MC}"><w:body><w:p><w:r><mc:AlternateContent><mc:Choice><w:txbxContent><w:p><w:r><w:t>Boxed</w:t><w:tab/><w:t>text</w:t></w:r></w:p></w:txbxContent></mc:Choice><mc:Fallback><w:txbxContent><w:p><w:r><w:t>Boxed</w:t></w:r></w:p></w:txbxContent></mc:Fallback></mc:AlternateContent></w:r></w:p></w:body></w:document>"#
            ),
        );
        let mut doc = crate::docx::import(&pkg).unwrap().0;
        doc["content"]
            .as_array_mut()
            .unwrap()
            .push(json!({"type":"paragraph","content":[
                {"type":"noteRef","attrs":{"kind":"footnote","id":"1","text":"First note\nmore"}}
            ]}));
        assert_eq!(
            read(&doc),
            json!({"footnotes":["First note\nmore"],"endnotes":[],"textBoxes":["Boxed\ttext"]})
        );
        doc["content"].as_array_mut().unwrap().clear();
        assert_eq!(
            read(&doc),
            json!({"footnotes":[],"endnotes":[],"textBoxes":[]})
        );
    }
}
