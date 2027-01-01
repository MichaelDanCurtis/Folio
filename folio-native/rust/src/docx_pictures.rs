//! Inline pictures in Word documents (W08.01–W08.02): an inline `image` node
//! for each `w:drawing/wp:inline` picture, written back from its source XML
//! when unchanged, or as a new DrawingML inline.
use crate::office::{parse, Package};
use roxmltree::Node;
use serde_json::{json, Value};
use std::collections::HashMap;

const R: &str = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
const WP: &str = "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing";
const A: &str = "http://schemas.openxmlformats.org/drawingml/2006/main";
const PIC: &str = "http://schemas.openxmlformats.org/drawingml/2006/picture";
const IMAGE_REL: &str = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image";
const REL_NS: &str = "http://schemas.openxmlformats.org/package/2006/relationships";
const CT: &str = "http://schemas.openxmlformats.org/package/2006/content-types";

/// EMUs per pixel at 96 dpi.
const EMU: f64 = 9525.0;

/// Resolve an internal target from word/document.xml. Never open a URL or
/// escape the package when a drawing names an external or malformed target.
pub(crate) fn part_of(target: &str) -> Option<String> {
    if target.is_empty() || target.starts_with("//") || target.contains([':', '\\', '?', '#']) {
        return None;
    }
    let mut parts = vec![];
    if !target.starts_with('/') {
        parts.push("word");
    }
    for piece in target.split('/') {
        match piece {
            ".." => {
                parts.pop()?;
            }
            "." | "" => {}
            p => parts.push(p),
        }
    }
    Some(parts.join("/"))
}

struct Placement<'a> {
    src: &'a str,
    rid: &'a str,
    width: f64,
    height: f64,
    alt: &'a str,
}

fn placement<'a>(
    drawing: Node<'a, '_>,
    pictures: &'a HashMap<String, String>,
) -> Option<Placement<'a>> {
    let mut roots = drawing.children().filter(|n| n.is_element());
    let inline = roots.next()?;
    if !inline.has_tag_name((WP, "inline")) || roots.next().is_some() {
        return None;
    }
    let mut pics = inline
        .descendants()
        .filter(|n| n.has_tag_name((PIC, "pic")));
    let pic = pics.next()?;
    if pics.next().is_some() {
        return None;
    }
    let fill = pic
        .children()
        .find(|n| n.has_tag_name((PIC, "blipFill")))
        .or_else(|| {
            // Word for Mac can place a PDF choice and a separate PNG fallback
            // *inside* the picture. Resolve only the explicit fallback blip.
            const MC: &str = "http://schemas.openxmlformats.org/markup-compatibility/2006";
            let branch = pic
                .children()
                .find(|n| n.has_tag_name((MC, "AlternateContent")))?
                .children()
                .find(|n| n.has_tag_name((MC, "Fallback")))?;
            branch
                .children()
                .find(|n| n.has_tag_name((PIC, "blipFill")))
        })?;
    let blip = fill.children().find(|n| n.has_tag_name((A, "blip")))?;
    let rid = blip.attribute((R, "embed"))?;
    let src = pictures.get(rid)?;
    let extent = inline.children().find(|n| n.has_tag_name((WP, "extent")))?;
    let measure = |name: &str| {
        let emus: u64 = extent.attribute(name)?.parse().ok()?;
        let px = (emus as f64 / EMU * 100.0).round() / 100.0;
        (px > 0. && px <= 32768.).then_some(px)
    };
    let alt = inline
        .children()
        .find(|n| n.has_tag_name((WP, "docPr")))
        .and_then(|d| d.attribute("descr").or_else(|| d.attribute("title")))
        .unwrap_or("");
    Some(Placement {
        src,
        rid,
        width: measure("cx")?,
        height: measure("cy")?,
        alt,
    })
}

/// The paragraph projection must preserve a drawing it cannot safely resolve.
/// Otherwise an edit to neighboring text would delete the original picture.
pub fn can_read(drawing: Node, pictures: &HashMap<String, String>) -> bool {
    placement(drawing, pictures).is_some()
}

/// Read-only display data for an opaque block. Never export the fallback
/// drawing as a replacement for an alternate chart, table or other object.
pub(crate) fn preview(
    drawing: Node,
    pictures: &HashMap<String, String>,
    offset: usize,
) -> Option<Value> {
    let p = placement(drawing, pictures)?;
    Some(json!({"type":"image","offset":offset,"attrs":{
        "src":p.src,"width":p.width,"height":p.height,"alt":p.alt
    }}))
}

pub fn read(drawing: Node, pictures: &HashMap<String, String>) -> Option<Value> {
    let p = placement(drawing, pictures)?;
    let xml = crate::office::scoped_record(drawing.document().input_text(), drawing);
    Some(json!({
        "type": "image",
        "attrs": {
            "src": p.src,
            "rId": p.rid,
            "width": p.width,
            "height": p.height,
            "alt": p.alt,
            "officeXml": xml,
        }
    }))
}

fn esc(s: &str) -> String {
    s.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
}

/// Assign unique, deterministic drawing identifiers on the export copy.
/// Keep existing objects (including opaque shapes) exactly as they were.
pub(crate) fn prepare(
    document: &mut Value,
    source: &roxmltree::Document,
    pictures: &HashMap<String, String>,
) -> Result<(), String> {
    use std::collections::HashSet;
    let mut reserved = source
        .descendants()
        .filter(|n| n.has_tag_name((WP, "docPr")))
        .filter_map(|n| n.attribute("id")?.parse::<u32>().ok())
        .collect::<HashSet<_>>();
    let mut used = HashSet::new();
    let mut next = 1_000_000u32;
    let mut allocate = || {
        while !reserved.insert(next) {
            next += 1;
        }
        next
    };
    fn visit(
        n: &mut Value,
        pictures: &HashMap<String, String>,
        used: &mut HashSet<u32>,
        allocate: &mut impl FnMut() -> u32,
    ) -> Result<(), String> {
        if n["type"] == "image" {
            let attrs = &mut n["attrs"];
            let rid = attrs["rId"].as_str().unwrap_or("");
            if !pictures
                .get(rid)
                .is_some_and(|part| attrs["src"] == part.as_str())
            {
                return Err(
                    "A picture has lost its original Word relationship. Insert it again.".into(),
                );
            }
            if let Some(xml) = attrs["officeXml"].as_str() {
                // Older saved workspaces have only the local fragment. Their
                // prefixes remain inherited from the original document.
                if let Ok(d) = parse(xml) {
                    if let Some(id) = d
                        .descendants()
                        .find(|p| p.has_tag_name((WP, "docPr")))
                        .and_then(|p| p.attribute_node("id"))
                    {
                        if id.value().parse::<u32>().is_ok_and(|id| !used.insert(id)) {
                            attrs["officeXml"] = json!(crate::office::replace_ranges(
                                xml,
                                vec![(id.range(), format!("id=\"{}\"", allocate()))]
                            ));
                        }
                    }
                }
            } else {
                if !["width", "height"]
                    .iter()
                    .all(|k| attrs[*k].as_f64().is_some_and(|v| v > 0. && v <= 32768.))
                {
                    return Err("This picture has an invalid size.".into());
                }
                attrs["drawingId"] = json!(allocate());
            }
        }
        for c in n
            .get_mut("content")
            .and_then(Value::as_array_mut)
            .into_iter()
            .flatten()
        {
            visit(c, pictures, used, allocate)?;
        }
        Ok(())
    }
    visit(document, pictures, &mut used, &mut allocate)
}

/// The run for a source drawing or a new inline with a document-local ID.
pub fn write(node: &Value, run_props: &str) -> String {
    let attrs = &node["attrs"];
    let id = attrs["drawingId"].as_u64().unwrap_or(1);
    let width = attrs["width"].as_f64().unwrap_or(96.0);
    let height = attrs["height"].as_f64().unwrap_or(96.0);
    let alt = attrs["alt"].as_str().unwrap_or("");
    let rid = attrs["rId"].as_str().unwrap_or("");
    let drawing = match attrs["officeXml"].as_str() {
        Some(xml) => xml.to_string(),
        None => {
            let (cx, cy) = ((width * EMU).round() as i64, (height * EMU).round() as i64);
            let name = format!("Picture {id}");
            format!(
                concat!(
                    "<w:drawing><wp:inline xmlns:wp=\"{wp}\" distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\">",
                    "<wp:extent cx=\"{cx}\" cy=\"{cy}\"/><wp:docPr id=\"{id}\" name=\"{name}\" descr=\"{alt}\"/>",
                    "<a:graphic xmlns:a=\"{a}\"><a:graphicData uri=\"{pic}\">",
                    "<pic:pic xmlns:pic=\"{pic}\"><pic:nvPicPr><pic:cNvPr id=\"{id}\" name=\"{name}\" descr=\"{alt}\"/><pic:cNvPicPr/></pic:nvPicPr>",
                    "<pic:blipFill><a:blip xmlns:r=\"{r}\" r:embed=\"{rid}\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>",
                    "<pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"{cx}\" cy=\"{cy}\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></pic:spPr>",
                    "</pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing>"
                ),
                wp = WP,
                a = A,
                pic = PIC,
                r = R,
                cx = cx,
                cy = cy,
                id = id,
                name = name,
                alt = esc(alt),
                rid = esc(rid),
            )
        }
    };
    format!("<w:r><w:rPr>{run_props}</w:rPr>{drawing}</w:r>")
}

/// Image formats Folio inserts, by their leading bytes.
pub fn image_kind(bytes: &[u8]) -> Option<(&'static str, &'static str)> {
    if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        Some(("png", "image/png"))
    } else if bytes.starts_with(&[0xff, 0xd8, 0xff]) {
        Some(("jpeg", "image/jpeg"))
    } else if bytes.starts_with(b"GIF87a") || bytes.starts_with(b"GIF89a") {
        Some(("gif", "image/gif"))
    } else {
        None
    }
}

pub const MAX_BYTES: usize = 10 * 1024 * 1024;

/// Decode a full first frame before the document acquires the data. Keep
/// the original encoded file, including color profiles and animation.
pub fn check_insert(bytes: &[u8]) -> Result<(u32, u32), String> {
    use image::{metadata::Orientation, ImageDecoder, ImageFormat, ImageReader, Limits};
    if bytes.len() > MAX_BYTES {
        return Err("Pictures are limited to 10 MB.".into());
    }
    let format = match image_kind(bytes).map(|k| k.0) {
        Some("png") => ImageFormat::Png,
        Some("jpeg") => ImageFormat::Jpeg,
        Some("gif") => ImageFormat::Gif,
        _ => return Err("Choose a PNG, JPEG or GIF picture.".into()),
    };
    let mut reader = ImageReader::with_format(std::io::Cursor::new(bytes), format);
    let mut limits = Limits::default();
    limits.max_image_width = Some(32768);
    limits.max_image_height = Some(32768);
    limits.max_alloc = Some(128 * 1024 * 1024);
    reader.limits(limits);
    let problem = |err| match err {
        image::ImageError::Limits(_) => {
            "This picture is too large to display. Choose a smaller picture."
        }
        _ => "This picture is damaged or incomplete. Choose another PNG, JPEG or GIF.",
    };
    let mut decoder = reader.into_decoder().map_err(problem)?;
    let (width, height) = decoder.dimensions();
    if width == 0
        || height == 0
        || u64::from(width) * u64::from(height) > 32 * 1024 * 1024
        || decoder.total_bytes() > 128 * 1024 * 1024
    {
        return Err("This picture is too large to display. Choose a smaller picture.".into());
    }
    let rotated = matches!(
        decoder.orientation().map_err(problem)?,
        Orientation::Rotate90
            | Orientation::Rotate270
            | Orientation::Rotate90FlipH
            | Orientation::Rotate270FlipH
    );
    image::DynamicImage::from_decoder(decoder).map_err(problem)?;
    Ok(if rotated {
        (height, width)
    } else {
        (width, height)
    })
}

/// Append an explicitly scoped record. The package may use a qualified or
/// self-closing root, and can have comments after the document element.
fn append(xml: &str, root: Node, record: &str) -> Result<String, String> {
    let fragment = crate::office::raw(xml, root);
    let open = crate::office::opening_tag_end(fragment).ok_or("Invalid Word package part")?;
    let name = fragment[1..]
        .split(|c: char| c.is_whitespace() || c == '/' || c == '>')
        .next()
        .ok_or("Invalid Word package root")?;
    let next = if fragment[..open].ends_with('/') {
        format!("{}>{record}</{name}>", &fragment[..open - 1])
    } else {
        let end = fragment.rfind("</").ok_or("Invalid Word package root")?;
        format!("{}{record}{}", &fragment[..end], &fragment[end..])
    };
    Ok(crate::office::replace_ranges(
        xml,
        vec![(root.range(), next)],
    ))
}

/// Add immutable image media and a matching internal relationship. A same-name
/// part or link in a foreign file must never be overwritten or retargeted.
pub fn add(pkg: &mut Package, bytes: &[u8]) -> Result<(String, String), String> {
    use sha2::{Digest, Sha256};
    let (ext, content_type) = image_kind(bytes).ok_or("Choose a PNG, JPEG or GIF picture.")?;
    let hash = format!("{:x}", Sha256::digest(bytes));
    let stem = format!("word/media/folio-{}", &hash[..16]);
    let mut part = format!("{stem}.{ext}");
    let mut counter = 1;
    while pkg
        .entries
        .get(&part)
        .is_some_and(|existing| existing != bytes)
    {
        part = format!("{stem}-{counter}.{ext}");
        counter += 1;
    }
    let target = part.trim_start_matches("word/");
    let rels_name = "word/_rels/document.xml.rels";
    let rels = if pkg.entries.contains_key(rels_name) {
        pkg.text(rels_name)?.to_string()
    } else {
        format!("<Relationships xmlns=\"{REL_NS}\"/>")
    };
    let d = parse(&rels)?;
    let root = d.root_element();
    if !root.has_tag_name((REL_NS, "Relationships")) {
        return Err("Invalid Word relationships".into());
    }
    let records = || {
        root.children()
            .filter(|n| n.has_tag_name((REL_NS, "Relationship")))
    };
    let existing = records()
        .find(|n| {
            n.attribute("Type") == Some(IMAGE_REL)
                && n.attribute("TargetMode").unwrap_or("Internal") == "Internal"
                && n.attribute("Target") == Some(target)
        })
        .and_then(|n| n.attribute("Id"));
    let rid = if let Some(id) = existing {
        id.to_string()
    } else {
        let ids = records()
            .filter_map(|n| n.attribute("Id"))
            .collect::<std::collections::HashSet<_>>();
        let mut index = ids.len() + 1;
        while ids.contains(format!("folioImage{index}").as_str()) {
            index += 1;
        }
        let id = format!("folioImage{index}");
        let record=format!("<Relationship xmlns=\"{REL_NS}\" Id=\"{id}\" Type=\"{IMAGE_REL}\" Target=\"{target}\"/>");
        pkg.set(rels_name, append(&rels, root, &record)?);
        id
    };
    let types = pkg.text("[Content_Types].xml")?;
    let d = parse(types)?;
    let root = d.root_element();
    if !root.has_tag_name((CT, "Types")) {
        return Err("Invalid Word content types".into());
    }
    let absolute = format!("/{part}");
    let special = root.children().find(|n| {
        n.has_tag_name((CT, "Override")) && n.attribute("PartName") == Some(absolute.as_str())
    });
    let default = root.children().find(|n| {
        n.has_tag_name((CT, "Default"))
            && n.attribute("Extension")
                .is_some_and(|e| e.eq_ignore_ascii_case(ext))
    });
    if special.or(default).and_then(|n| n.attribute("ContentType")) != Some(content_type) {
        if special.is_some() {
            return Err("This picture conflicts with a preserved Word content type.".into());
        }
        let record = if default.is_some() {
            format!(
                "<Override xmlns=\"{CT}\" PartName=\"{absolute}\" ContentType=\"{content_type}\"/>"
            )
        } else {
            format!("<Default xmlns=\"{CT}\" Extension=\"{ext}\" ContentType=\"{content_type}\"/>")
        };
        pkg.set("[Content_Types].xml", append(types, root, &record)?);
    }
    pkg.entries.insert(part.clone(), bytes.to_vec().into());
    let output = pkg.bytes()?;
    if output.len() > crate::office::MAX_PACKAGE {
        return Err("This picture would put the Word file over the 32 MB limit.".into());
    }
    // Apply the same expanded-size and part limits as a future reopen.
    *pkg = Package::from_bytes(output)?;
    Ok((part, rid))
}

/// Discard only media that Folio inserted into this document and that the
/// last visible placement no longer uses. A Word baseline, including its
/// opaque drawings, stays the source of truth for imported media.
pub(crate) fn removed(before: &Value, after: &Value) -> HashMap<String, String> {
    fn visit(n: &Value, candidates: &mut HashMap<String, String>, deleting: bool) {
        if n["type"] == "image" {
            let a = &n["attrs"];
            if let (Some(rid), Some(src)) = (a["rId"].as_str(), a["src"].as_str()) {
                if deleting {
                    if a.get("officeXml").is_none()
                        && rid.starts_with("folioImage")
                        && src.starts_with("word/media/folio-")
                    {
                        candidates.insert(rid.into(), src.into());
                    }
                } else {
                    candidates.remove(rid);
                }
            }
        }
        for child in n["content"].as_array().into_iter().flatten() {
            visit(child, candidates, deleting);
        }
    }
    let mut candidates = HashMap::new();
    visit(before, &mut candidates, true);
    if !candidates.is_empty() {
        visit(after, &mut candidates, false);
    }
    candidates
}

/// A still-referenced part must survive, even if reached from a header,
/// a drawing or a package-specific relationship. Err on the side of keeping
/// media if another relationship cannot be interpreted.
pub(crate) fn discard(
    pkg: &mut Package,
    candidates: &HashMap<String, String>,
) -> Result<bool, String> {
    use std::collections::HashSet;
    let rels_name = "word/_rels/document.xml.rels";
    if candidates.is_empty() || !pkg.entries.contains_key(rels_name) {
        return Ok(false);
    }
    let source = parse(pkg.text("word/document.xml")?)?;
    let live = source
        .descendants()
        .flat_map(|n| n.attributes())
        .filter(|a| a.namespace() == Some(R))
        .map(|a| a.value())
        .collect::<HashSet<_>>();
    let rels = pkg.text(rels_name)?;
    let d = parse(rels)?;
    let mut unlink = vec![];
    let mut parts = HashSet::new();
    for n in d
        .root_element()
        .children()
        .filter(|n| n.has_tag_name((REL_NS, "Relationship")))
    {
        let Some(rid) = n.attribute("Id") else {
            continue;
        };
        let Some(src) = candidates.get(rid) else {
            continue;
        };
        if !live.contains(rid)
            && n.attribute("Type") == Some(IMAGE_REL)
            && n.attribute("TargetMode").unwrap_or("Internal") == "Internal"
            && n.attribute("Target").and_then(part_of).as_ref() == Some(src)
        {
            unlink.push((n.range(), String::new()));
            parts.insert(src.clone());
        }
    }
    if unlink.is_empty() {
        return Ok(false);
    }
    pkg.set(rels_name, crate::office::replace_ranges(rels, unlink));
    // Generated filenames are ASCII and unique by content. Comparing the
    // basename conservatively handles relative targets in other stories.
    let mut keep = HashSet::new();
    for name in pkg.entries.keys().filter(|n| n.ends_with(".rels")) {
        let Ok(d) = pkg.text(name).and_then(parse) else {
            return Ok(true);
        };
        for n in d.root_element().children().filter(|n| n.is_element()) {
            if n.attribute("TargetMode") == Some("External") {
                continue;
            }
            let Some(target) = n.attribute("Target") else {
                return Ok(true);
            };
            let target = target.split(['#', '?']).next().unwrap_or("");
            if target.contains('%') || target.contains('\\') {
                return Ok(true);
            }
            if let Some(file) = target.rsplit('/').next() {
                keep.insert(file.to_ascii_lowercase());
            }
        }
    }
    parts.retain(|p| !keep.contains(&p.rsplit('/').next().unwrap_or("").to_ascii_lowercase()));
    if !parts.is_empty() {
        let types = pkg.text("[Content_Types].xml")?;
        let d = parse(types)?;
        let remove = d
            .root_element()
            .children()
            .filter(|n| n.has_tag_name((CT, "Override")))
            .filter(|n| {
                n.attribute("PartName")
                    .is_some_and(|name| parts.contains(name.trim_start_matches('/')))
            })
            .map(|n| (n.range(), String::new()))
            .collect::<Vec<_>>();
        if !remove.is_empty() {
            pkg.set(
                "[Content_Types].xml",
                crate::office::replace_ranges(types, remove),
            );
        }
        for name in parts {
            pkg.entries.remove(&name);
        }
    }
    Ok(true)
}
