use crate::{docx, docx_pictures, office::*};
use serde_json::{json, Value};

const W: &str = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";
const R: &str = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";

fn pixels(w: u32, h: u32, format: image::ImageFormat) -> Vec<u8> {
    let mut out = std::io::Cursor::new(Vec::new());
    image::DynamicImage::new_rgb8(w, h)
        .write_to(&mut out, format)
        .unwrap();
    out.into_inner()
}
fn png() -> Vec<u8> {
    pixels(2, 1, image::ImageFormat::Png)
}

fn drawing(rid: &str, anchor: bool) -> String {
    let kind = if anchor { "anchor" } else { "inline" };
    format!(
        concat!(
            "<w:drawing><wp:{k}><wp:extent cx=\"1905000\" cy=\"952500\"/>",
            "<wp:docPr id=\"4\" name=\"Picture 4\" descr=\"A chart\"/>",
            "<a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\">",
            "<pic:pic><pic:nvPicPr><pic:cNvPr id=\"0\" name=\"chart.png\"/><pic:cNvPicPr/></pic:nvPicPr>",
            "<pic:blipFill><a:blip r:embed=\"{rid}\"/></pic:blipFill><pic:spPr/></pic:pic>",
            "</a:graphicData></a:graphic></wp:{k}></w:drawing>"
        ),
        k = kind,
        rid = rid
    )
}

/// A Word package whose body holds `body`, with `png()` as image rId9.
fn package(body: &str) -> Package {
    let empty = json!({"type":"doc","content":[{"type":"paragraph"}]});
    let mut p = Package::from_bytes(docx::export(&empty, None, None).unwrap()).unwrap();
    let (part, rid) = docx_pictures::add(&mut p, &png()).unwrap();
    assert_eq!(part.split('.').next_back(), Some("png"));
    let body = body.replace("RID", &rid);
    p.set(
        "word/document.xml",
        format!(
            "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><w:document xmlns:w=\"{W}\" xmlns:r=\"{R}\" xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><w:body>{body}<w:sectPr/></w:body></w:document>"
        ),
    );
    Package::from_bytes(p.bytes().unwrap()).unwrap()
}

fn images(doc: &Value) -> Vec<Value> {
    let mut out = vec![];
    fn walk(n: &Value, out: &mut Vec<Value>) {
        if n["type"] == "image" {
            out.push(n["attrs"].clone());
        }
        for c in n["content"].as_array().into_iter().flatten() {
            walk(c, out);
        }
    }
    walk(doc, &mut out);
    out
}

#[test]
fn inline_pictures_import_as_image_nodes_and_floating_ones_stay_preserved() {
    let pkg = package(&format!(
        "<w:p><w:r><w:t>Before </w:t></w:r><w:r>{}</w:r><w:r><w:t> after</w:t></w:r></w:p><w:p><w:r>{}</w:r></w:p>",
        drawing("RID", false),
        drawing("RID", true)
    ));
    let (doc, _) = docx::import(&pkg).unwrap();
    let content = doc["content"].as_array().unwrap();
    assert_eq!(content[0]["type"], "paragraph");
    assert_eq!(content[0]["content"][1]["type"], "image");
    let image = &images(&doc)[0];
    assert_eq!(image["width"], 200.0);
    assert_eq!(image["height"], 100.0);
    assert_eq!(image["alt"], "A chart");
    assert!(image["src"]
        .as_str()
        .unwrap()
        .starts_with("word/media/folio-"));
    assert_eq!(content[1]["type"], "officeBlock");
    assert_eq!(images(&doc).len(), 1);
}

#[test]
fn edited_paragraphs_keep_their_pictures_and_new_pictures_export() {
    let pkg = package(&format!(
        "<w:p><w:r><w:t>Before </w:t></w:r><w:r>{}</w:r></w:p>",
        drawing("RID", false)
    ));
    let (baseline, _) = docx::import(&pkg).unwrap();
    // Unchanged: the file itself.
    assert_eq!(
        docx::export(&baseline, Some(&pkg), Some(&baseline)).unwrap(),
        pkg.original
    );
    // Edited text: the picture's drawing is written back.
    let mut edited = baseline.clone();
    edited["content"][0]["content"][0]["text"] = json!("Changed ");
    let out =
        Package::from_bytes(docx::export(&edited, Some(&pkg), Some(&baseline)).unwrap()).unwrap();
    let (again, _) = docx::import(&out).unwrap();
    assert_eq!(again["content"][0]["content"][0]["text"], "Changed ");
    assert_eq!(images(&again)[0]["src"], images(&baseline)[0]["src"]);
    assert_eq!(images(&again)[0]["alt"], "A chart");

    // A new picture, added to the package and written as a new drawing.
    let mut pkg2 = pkg.clone();
    let gif = pixels(3, 5, image::ImageFormat::Gif);
    let (part, rid) = docx_pictures::add(&mut pkg2, &gif).unwrap();
    assert_eq!(docx_pictures::check_insert(&gif).unwrap(), (3, 5));
    let mut added = baseline.clone();
    added["content"][0]["content"].as_array_mut().unwrap().push(
        json!({"type":"image","attrs":{"src":part,"rId":rid,"width":30,"height":50,"alt":"New"}}),
    );
    let out =
        Package::from_bytes(docx::export(&added, Some(&pkg2), Some(&baseline)).unwrap()).unwrap();
    let (again, _) = docx::import(&out).unwrap();
    let found = images(&again);
    assert_eq!(found.len(), 2);
    assert_eq!(found[1]["src"], json!(part));
    assert_eq!(
        (found[1]["width"].as_f64(), found[1]["height"].as_f64()),
        (Some(30.0), Some(50.0))
    );
    assert_eq!(found[1]["alt"], "New");
    assert!(out
        .text("[Content_Types].xml")
        .unwrap()
        .contains("Extension=\"gif\""));
    assert!(out.entries.contains_key(&part));
}

#[test]
fn supported_pictures_must_decode_before_insertion() {
    for format in [
        image::ImageFormat::Png,
        image::ImageFormat::Jpeg,
        image::ImageFormat::Gif,
    ] {
        let bytes = pixels(9, 7, format);
        assert_eq!(docx_pictures::check_insert(&bytes).unwrap(), (9, 7));
        assert!(docx_pictures::check_insert(&bytes[..24]).is_err());
    }
    assert_eq!(docx_pictures::image_kind(b"<svg"), None);
    assert!(docx_pictures::check_insert(&pixels(32769, 1, image::ImageFormat::Png)).is_err());
}

#[test]
fn inserting_a_picture_is_one_step_and_survives_export() {
    use base64::{engine::general_purpose::STANDARD, Engine as _};
    let mut c = crate::workspace::Core::new();
    c.dispatch(json!({"op":"new","blank":true})).unwrap();
    let doc = json!({"type":"doc","content":[{"type":"paragraph","content":[
        {"type":"text","text":"See "},
        {"type":"image","attrs":{"src":"pending","alt":"Logo"}},
    ]}]});
    let before = c.workspace["document"].clone();
    let original = c.workspace.clone();
    let states = c.dispatch(json!({"op":"fileStates"})).unwrap();
    // A 2000×1000 PNG, scaled to the 500px text width.
    let big = pixels(2000, 1000, image::ImageFormat::Png);
    let result = c
        .dispatch(
            json!({"op":"documentImageAdd","document":doc,"bytes":STANDARD.encode(&big),
            "maxWidth":500,"baseRevision":c.workspace["revision"]}),
        )
        .unwrap();
    let image = images(&c.workspace["document"])[0].clone();
    assert_eq!(
        (image["width"].as_f64(), image["height"].as_f64()),
        (Some(500.0), Some(250.0))
    );
    assert_eq!(image["alt"], "Logo");
    assert_eq!(result["picture"]["src"], image["src"]);
    let bytes = c
        .dispatch(json!({"op":"documentImage","src":image["src"]}))
        .unwrap();
    assert_eq!(
        STANDARD.decode(bytes["base64"].as_str().unwrap()).unwrap(),
        big
    );
    assert_eq!(bytes["contentType"], "image/png");

    // Export and reimport keep it.
    let path = std::env::temp_dir().join(format!("folio-picture-{}.docx", std::process::id()));
    c.dispatch(json!({"op":"exportOffice","format":"docx","path":path}))
        .unwrap();
    let mut other = crate::workspace::Core::new();
    let imported = other
        .dispatch(json!({"op":"importOffice","path":path}))
        .unwrap();
    let again = images(&imported["workspace"]["document"]);
    assert_eq!(again[0]["src"], image["src"]);
    assert_eq!(again[0]["alt"], "Logo");
    std::fs::remove_file(&path).ok();

    // A saved workspace keeps the picture's package.
    let saved = std::env::temp_dir().join(format!("folio-picture-{}.folio", std::process::id()));
    c.dispatch(json!({"op":"save","path":saved})).unwrap();
    let mut reopened = crate::workspace::Core::new();
    reopened
        .dispatch(json!({"op":"load","path":saved}))
        .unwrap();
    let signatures = c.dispatch(json!({"op":"fileStates"})).unwrap();
    for _ in 0..2 {
        let restored = reopened.dispatch(json!({"op":"fileStates"})).unwrap();
        assert_eq!(restored["fileStates"], signatures["fileStates"]);
        assert_eq!(reopened.workspace["document"], c.workspace["document"]);
        assert_eq!(
            reopened.workspace["officeDocument"],
            c.workspace["officeDocument"]
        );
        reopened
            .dispatch(json!({"op":"save","path":saved}))
            .unwrap();
        reopened
            .dispatch(json!({"op":"load","path":saved}))
            .unwrap();
    }
    let bytes = reopened
        .dispatch(json!({"op":"documentImage","src":image["src"]}))
        .unwrap();
    assert_eq!(
        STANDARD.decode(bytes["base64"].as_str().unwrap()).unwrap(),
        big
    );
    std::fs::remove_file(&saved).ok();

    // One Undo step removes it; bad input is refused without a change.
    c.dispatch(json!({"op":"undo"})).unwrap();
    assert_eq!(c.workspace["document"], before);
    assert_eq!(
        c.workspace.get("officeDocument"),
        original.get("officeDocument")
    );
    assert!(c
        .dispatch(json!({"op":"documentImage","src":image["src"]}))
        .is_err());
    let after_undo = c.dispatch(json!({"op":"fileStates"})).unwrap();
    assert!(states["fileStates"]["docx"].is_string());
    assert_eq!(after_undo["fileStates"], states["fileStates"]);
    c.dispatch(json!({"op":"save","path":saved})).unwrap();
    let undone: Value = serde_json::from_slice(&std::fs::read(&saved).unwrap()).unwrap();
    assert!(undone.get("officePackages").is_none());
    c.dispatch(json!({"op":"exportOffice","format":"docx","path":path}))
        .unwrap();
    let restored = Package::read(path.to_str().unwrap()).unwrap();
    assert!(!restored
        .entries
        .keys()
        .any(|k| k.starts_with("word/media/")));
    c.dispatch(json!({"op":"redo"})).unwrap();
    assert_eq!(images(&c.workspace["document"])[0], image);
    assert_eq!(
        c.dispatch(json!({"op":"documentImage","src":image["src"]}))
            .unwrap(),
        bytes
    );
    c.dispatch(json!({"op":"undo"})).unwrap();
    std::fs::remove_file(&path).ok();
    std::fs::remove_file(&saved).ok();
    let revision = c.workspace["revision"].clone();
    for (bytes, message) in [
        (STANDARD.encode(b"<svg/>"), "PNG, JPEG or GIF"),
        (STANDARD.encode(vec![0u8; 10 * 1024 * 1024 + 1]), "10 MB"),
    ] {
        let err = c
            .dispatch(json!({"op":"documentImageAdd","document":doc,"bytes":bytes,
                "baseRevision":revision}))
            .unwrap_err();
        assert!(err.contains(message), "{err}");
    }
    assert_eq!(c.workspace["revision"], revision);
}

#[test]
fn recovery_repairs_only_the_empty_picture_container_from_the_old_loader() {
    use crate::workspace::Core;
    use base64::{engine::general_purpose::STANDARD, Engine as _};
    let mut c = Core::new();
    c.dispatch(json!({"op":"new","blank":true})).unwrap();
    let doc = json!({"type":"doc","content":[{"type":"paragraph","content":[
        {"type":"text","text":"Harbor "},{"type":"image","attrs":{"src":"pending"}}
    ]}]});
    c.dispatch(
        json!({"op":"documentImageAdd","document":doc,"bytes":STANDARD.encode(png()),
        "baseRevision":c.workspace["revision"]}),
    )
    .unwrap();
    let path =
        std::env::temp_dir().join(format!("folio-picture-legacy-{}.folio", std::process::id()));
    c.dispatch(json!({"op":"save","path":path})).unwrap();
    let mut saved: Value = serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap();
    let id = saved["officeDocument"]["packageId"]
        .as_str()
        .unwrap()
        .to_owned();
    let mut source = Package::decode(saved["officePackages"][&id].as_str().unwrap()).unwrap();
    let attrs = docx::import(&source).unwrap().0["attrs"].clone();
    saved["document"]["attrs"] = attrs.clone();
    saved["officeDocument"]["recordingRequested"] = json!(false);
    saved["officeDocument"]["baseline"] = json!({"attrs":attrs,"content":null});
    let load = |model: &mut Core, value: &Value| {
        std::fs::write(&path, serde_json::to_vec(value).unwrap()).unwrap();
        model.dispatch(json!({"op":"load","path":path}))
    };
    let mut fresh = Core::new();
    load(&mut fresh, &saved).unwrap();
    assert_eq!(fresh.workspace["document"], saved["document"]);
    assert!(fresh.workspace["officeDocument"].get("baseline").is_none());
    let before = fresh.workspace.clone();
    fresh.dispatch(json!({"op":"save","path":path})).unwrap();
    fresh.dispatch(json!({"op":"load","path":path})).unwrap();
    assert_eq!(before, fresh.workspace);
    let mut bad = saved.clone();
    bad["officeDocument"]["baseline"]["content"] = json!([{"type":"paragraph"}]);
    assert!(load(&mut fresh, &bad).is_err());
    bad = saved.clone();
    bad["officeDocument"]["baseline"]["attrs"]["other"] = json!("custom");
    assert!(load(&mut fresh, &bad).is_err());
    bad = saved.clone();
    bad["officeDocument"]["sourceId"] = json!("imported-word");
    assert!(load(&mut fresh, &bad).is_err());
    source.set(
        "word/document.xml",
        source
            .text("word/document.xml")
            .unwrap()
            .replace("<w:body>", "<w:body><w:p/>"),
    );
    saved["officePackages"][&id] = json!(STANDARD.encode(source.bytes().unwrap()));
    assert!(load(&mut fresh, &saved).is_err());
    assert_eq!(before, fresh.workspace);
    std::fs::remove_file(path).unwrap();
}

#[test]
fn insertion_preserves_original_package_through_undo_and_redo() {
    use base64::{engine::general_purpose::STANDARD, Engine as _};
    let source = package(&format!("<w:p><w:r>{}</w:r></w:p>", drawing("RID", false)));
    let mut c = crate::workspace::Core::new();
    let path = std::env::temp_dir().join(format!("folio-add-picture-{}.docx", std::process::id()));
    std::fs::write(&path, &source.original).unwrap();
    c.dispatch(json!({"op":"importOffice","path":path}))
        .unwrap();
    let before = c.workspace.clone();
    let mut doc = before["document"].clone();
    let pending = json!({"type":"image","attrs":{"src":"pending","alt":"Second"}});
    doc["content"][0]["content"]
        .as_array_mut()
        .unwrap()
        .push(pending.clone());
    let jpeg = pixels(12, 24, image::ImageFormat::Jpeg);
    let request = json!({"op":"documentImageAdd","baseRevision":before["revision"],
        "workspaceId":before["id"],"bytes":STANDARD.encode(&jpeg),"document":doc});
    let mut stale = request.clone();
    stale["baseRevision"] = json!(-5);
    let mut unrelated = request.clone();
    unrelated["workspaceId"] = json!("unrelated");
    let mut damaged = request.clone();
    damaged["bytes"] = json!(STANDARD.encode(&jpeg[..28]));
    let mut none = request.clone();
    none["document"] = before["document"].clone();
    let mut two = request.clone();
    two["document"]["content"][0]["content"]
        .as_array_mut()
        .unwrap()
        .push(pending);
    let mut settings = request.clone();
    settings["document"]["attrs"][crate::docx_page_setup::KEY] = json!({"gutter":99});
    let mut unsafe_xml = request.clone();
    unsafe_xml["document"]["content"][0]["content"][1]["attrs"]["officeXml"] = json!("<w:br/>");
    for rejected in [stale, unrelated, damaged, none, two, settings, unsafe_xml] {
        assert!(c.dispatch(rejected).is_err());
        assert_eq!(c.workspace, before);
    }
    let next = c.dispatch(request.clone()).unwrap();
    assert!(c.dispatch(request).is_err());
    assert_eq!(images(&c.workspace["document"]).len(), 2);
    let src = next["picture"]["src"].clone();
    for invalid in [
        json!({"op":"documentImage","src":"word/document.xml"}),
        json!({"op":"documentImage","packageId":before["officeDocument"]["packageId"],"src":src}),
        json!({"op":"documentImage","workspaceId":"other","src":src}),
    ] {
        assert!(c.dispatch(invalid).is_err());
    }
    c.dispatch(json!({"op":"undo"})).unwrap();
    assert_eq!(c.workspace["officeDocument"], before["officeDocument"]);
    assert_eq!(c.workspace["document"], before["document"]);
    c.dispatch(json!({"op":"exportOffice","path":path,"format":"docx"}))
        .unwrap();
    assert_eq!(std::fs::read(&path).unwrap(), source.original);
    c.dispatch(json!({"op":"redo"})).unwrap();
    c.dispatch(json!({"op":"exportOffice","path":path,"format":"docx"}))
        .unwrap();
    let both = Package::read(path.to_str().unwrap()).unwrap();
    let (doc, _) = docx::import(&both).unwrap();
    let pictures = images(&doc);
    assert_eq!(pictures.len(), 2);
    assert_eq!(pictures[0]["alt"], "A chart");
    assert_eq!(pictures[1]["alt"], "Second");
    assert_eq!(both.entries[pictures[0]["src"].as_str().unwrap()], png());
    assert_eq!(both.entries[pictures[1]["src"].as_str().unwrap()], jpeg);
    std::fs::remove_file(path).unwrap();
}

#[test]
fn missing_external_and_invalid_drawings_preserve_whole_paragraphs() {
    let inline = drawing("RID", false);
    let body = |d: &str| format!("<w:p><w:r><w:t>Keep me</w:t>{d}</w:r></w:p>");
    let preserved = |p: &Package| {
        let (d, _) = docx::import(p).unwrap();
        assert_eq!(d["content"][0]["type"], "officeBlock");
        assert!(images(&d).is_empty());
        assert_eq!(docx::export(&d, Some(p), Some(&d)).unwrap(), p.original);
    };
    for d in [
        drawing("missing", false),
        inline.replace("1905000", "NaN"),
        inline.replace("952500", "-1"),
        inline.replace("r:embed", "r:link"),
    ] {
        preserved(&package(&body(&d)));
    }
    for (old, new) in [
        (" Target=", " TargetMode=\"External\" Target="),
        ("/image\"", "/hyperlink\""),
        ("media/folio-", "media/no-such-picture-"),
        ("media/folio-", "../../word/media/folio-"),
    ] {
        let mut p = package(&body(&inline));
        let name = "word/_rels/document.xml.rels";
        let x = p.text(name).unwrap().replace(old, new);
        p.set(name, x);
        preserved(&Package::from_bytes(p.bytes().unwrap()).unwrap());
    }
}

#[test]
fn qualified_roots_and_existing_parts_are_respected() {
    let mut p = package("<w:p/>");
    let rels = "word/_rels/document.xml.rels";
    let types = "[Content_Types].xml";
    let (part, _) = docx_pictures::add(&mut p, &png()).unwrap();
    let prior = pixels(4, 6, image::ImageFormat::Png);
    p.entries.insert(part.clone(), prior.clone().into());
    p.set(rels,r#"<p:Relationships xmlns:p="http://schemas.openxmlformats.org/package/2006/relationships"/><!--saved-->"#.to_string());
    p.set(types,r#"<ct:Types xmlns:ct="http://schemas.openxmlformats.org/package/2006/content-types"><ct:Default Extension="PNG" ContentType="application/x-private"/></ct:Types>"#.to_string());
    let (new, rid) = docx_pictures::add(&mut p, &png()).unwrap();
    assert_ne!(part, new);
    assert_eq!(p.entries[&part], prior);
    let xml = p.text(rels).unwrap();
    assert!(xml.ends_with("</p:Relationships><!--saved-->"));
    assert!(xml.contains(&rid));
    assert!(p
        .text(types)
        .unwrap()
        .contains(&format!("PartName=\"/{new}\"")));
    assert_eq!(docx_pictures::add(&mut p, &png()).unwrap(), (new, rid));
}

#[test]
fn drawings_with_inherited_local_namespaces_survive_prose_edits() {
    let mut p = package(&format!(
        "<w:p><w:r><w:t>Old</w:t>{}</w:r></w:p>",
        drawing("RID", false)
    ));
    let name = "word/document.xml";
    let xml = p.text(name).unwrap();
    let start = xml.find(" xmlns:wp=").unwrap();
    let end = xml.find("><w:body>").unwrap();
    let local = format!(
        "{}><w:body><w:p{}>{}",
        &xml[..start],
        &xml[start..end],
        xml.split_once("<w:p>").unwrap().1
    );
    p.set(name, local);
    let p = Package::from_bytes(p.bytes().unwrap()).unwrap();
    let (base, _) = docx::import(&p).unwrap();
    let mut edited = base.clone();
    edited["content"][0]["content"][0]["text"] = json!("New");
    let out = Package::from_bytes(docx::export(&edited, Some(&p), Some(&base)).unwrap()).unwrap();
    let (again, _) = docx::import(&out).unwrap();
    assert_eq!(images(&again)[0]["alt"], "A chart");
    assert_eq!(again["content"][0]["content"][0]["text"], "New");
}

#[test]
fn picture_links_survive_and_identifiers_do_not_collide_on_repeat_save() {
    let inline = drawing("RID", false).replace("id=\"4\"", "id=\"1000000\"");
    let p = package(&format!(
        r#"<w:p><w:hyperlink w:anchor="Section" w:tooltip="Return"><w:r>{inline}</w:r></w:hyperlink></w:p>"#
    ));
    let (base, _) = docx::import(&p).unwrap();
    let mut edited = base.clone();
    let first = base["content"][0]["content"][0].clone();
    let mut clean = first.clone();
    clean["attrs"].as_object_mut().unwrap().remove("officeXml");
    edited["content"][0]["content"] = json!([clean, first, first]);
    let save = || {
        let out =
            Package::from_bytes(docx::export(&edited, Some(&p), Some(&base)).unwrap()).unwrap();
        let xml = out.text("word/document.xml").unwrap();
        let d = parse(xml).unwrap();
        let ids = d
            .descendants()
            .filter(|n| n.tag_name().name() == "docPr")
            .map(|n| n.attribute("id").unwrap())
            .collect::<Vec<_>>();
        assert_eq!(ids, ["1000001", "1000000", "1000002"]);
        assert_eq!(
            d.descendants()
                .filter(|n| n.has_tag_name((W, "hyperlink"))
                    && n.attribute((W, "anchor")) == Some("Section")
                    && n.attribute((W, "tooltip")) == Some("Return"))
                .count(),
            3
        );
        xml.to_owned()
    };
    assert_eq!(save(), save());
    edited["content"][0]["content"][0]["attrs"]["src"] = json!("foreign.png");
    assert!(docx::export(&edited, Some(&p), Some(&base)).is_err());
}

#[test]
fn deleting_only_the_final_placement_removes_generated_media_and_keeps_history() {
    use base64::{engine::general_purpose::STANDARD, Engine as _};
    let mut c = crate::workspace::Core::new();
    c.dispatch(json!({"op":"new","blank":true})).unwrap();
    let doc = json!({"type":"doc","content":[{"type":"paragraph","content":[{"type":"image","attrs":{"src":"pending"}}]}]});
    let result=c.dispatch(json!({"op":"documentImageAdd","baseRevision":c.workspace["revision"],"document":doc,"bytes":STANDARD.encode(png())})).unwrap();
    let src = result["picture"]["src"].as_str().unwrap();
    let one = c.workspace["document"].clone();
    let mut twice = one.clone();
    let picture = one["content"][0]["content"][0].clone();
    twice["content"][0]["content"]
        .as_array_mut()
        .unwrap()
        .push(picture);
    c.dispatch(json!({"op":"document","document":twice}))
        .unwrap();
    c.dispatch(json!({"op":"document","document":one})).unwrap();
    let get = json!({"op":"documentImage","src":src});
    assert!(c.dispatch(get.clone()).is_ok());
    let empty = json!({"type":"doc","content":[{"type":"paragraph"}]});
    c.dispatch(json!({"op":"document","document":empty}))
        .unwrap();
    assert!(c.dispatch(get.clone()).is_err());
    let saved =
        std::env::temp_dir().join(format!("folio-picture-delete-{}.folio", std::process::id()));
    c.dispatch(json!({"op":"save","path":saved})).unwrap();
    let value: Value = serde_json::from_slice(&std::fs::read(&saved).unwrap()).unwrap();
    let id = value["officeDocument"]["packageId"].as_str().unwrap();
    let pkg = Package::decode(value["officePackages"][id].as_str().unwrap()).unwrap();
    assert!(!pkg.entries.contains_key(src));
    assert!(!pkg
        .text("word/_rels/document.xml.rels")
        .unwrap()
        .contains("folioImage"));
    std::fs::remove_file(saved).unwrap();
    c.dispatch(json!({"op":"undo"})).unwrap();
    assert_eq!(c.workspace["document"], one);
    assert!(c.dispatch(get.clone()).is_ok());
    c.dispatch(json!({"op":"redo"})).unwrap();
    assert!(c.dispatch(get).is_err());
}

#[test]
fn foreign_and_shared_parts_survive_cleanup() {
    let mut p = package(&format!("<w:p><w:r>{}</w:r></w:p>", drawing("RID", false)));
    let (doc, _) = docx::import(&p).unwrap();
    let (src, rid) = docx_pictures::add(&mut p, &png()).unwrap();
    let empty = json!({"type":"doc","content":[{"type":"paragraph"}]});
    assert!(docx_pictures::removed(&doc, &empty).is_empty());
    assert!(!docx_pictures::discard(
        &mut p,
        &std::collections::HashMap::from([(rid, src.clone())])
    )
    .unwrap());
    assert!(p.entries.contains_key(&src));
    let bytes = pixels(22, 18, image::ImageFormat::Jpeg);
    let (extra, rid) = docx_pictures::add(&mut p, &bytes).unwrap();
    p.set("word/_rels/header1.xml.rels",format!(r#"<Relationships xmlns="{REL_NS}"><Relationship Id="rId1" Type="{R}/image" Target="/{extra}"/></Relationships>"#));
    assert!(docx_pictures::discard(
        &mut p,
        &std::collections::HashMap::from([(rid.clone(), extra.clone())])
    )
    .unwrap());
    assert!(p.entries.contains_key(&src));
    assert_eq!(p.entries[&extra], bytes);
    assert!(!p
        .text("word/_rels/document.xml.rels")
        .unwrap()
        .contains(&rid));
    assert!(p
        .text("word/_rels/header1.xml.rels")
        .unwrap()
        .contains(&extra));
}

#[test]
fn a_chart_fallback_previews_once_without_replacing_its_original() {
    let alt = format!(
        r#"<mc:AlternateContent xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex"><mc:Choice Requires="cx"><w:drawing><wp:inline><cx:chart r:id="old"/></wp:inline></w:drawing></mc:Choice><mc:Fallback>{}</mc:Fallback></mc:AlternateContent>"#,
        drawing("RID", false)
    );
    let p=package(&format!("<w:p><w:r><w:t>📈 </w:t>{alt}<w:t>Costs</w:t></w:r></w:p><w:p><w:r><w:t>Next</w:t></w:r></w:p>"));
    let (base, _) = docx::import(&p).unwrap();
    let block = &base["content"][0];
    assert_eq!(block["type"], "officeBlock");
    assert_eq!(crate::workspace::document_text(block), "📈 Costs");
    let preview = block["attrs"]["previewPictures"].as_array().unwrap();
    assert_eq!(preview.len(), 1);
    assert_eq!(preview[0]["offset"], 3);
    assert_eq!(preview[0]["attrs"]["alt"], "A chart");
    assert!(preview[0]["attrs"].get("officeXml").is_none());
    let mut edited = base.clone();
    edited["content"][1]["content"][0]["text"] = json!("Changed");
    let out = Package::from_bytes(docx::export(&edited, Some(&p), Some(&base)).unwrap()).unwrap();
    let xml = out.text("word/document.xml").unwrap();
    assert!(xml.contains("cx:chart"));
    assert_eq!(xml.matches("<mc:Fallback>").count(), 1);
    let (again, _) = docx::import(&out).unwrap();
    assert_eq!(again["content"][0], *block);
}

#[test]
fn a_mac_pdf_picture_uses_its_explicit_png_fallback_for_display_only() {
    let regular = drawing("RID", false);
    let png = r#"<pic:blipFill><a:blip r:embed="RID"/></pic:blipFill>"#;
    let drawing=regular.replace(png,&format!(r#"<mc:AlternateContent xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" xmlns:ma="urn:mac"><mc:Choice Requires="ma"><pic:blipFill><a:blip r:embed="macPdf"/></pic:blipFill></mc:Choice><mc:Fallback>{png}</mc:Fallback></mc:AlternateContent>"#));
    let p = package(&format!("<w:p><w:r>{drawing}</w:r></w:p>"));
    let (base, _) = docx::import(&p).unwrap();
    let preview = &base["content"][0]["attrs"]["previewPictures"];
    assert_eq!(preview.as_array().unwrap().len(), 1);
    assert!(preview[0]["attrs"]["src"]
        .as_str()
        .unwrap()
        .ends_with(".png"));
    assert_eq!(
        docx::export(&base, Some(&p), Some(&base)).unwrap(),
        p.original
    );
}
