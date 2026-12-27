//! New worksheet parts, relationship IDs and MIME overrides.
use crate::office::*;

pub(crate) fn new_path(pkg: &Package, folder: &str, name: &str, ext: &str) -> String {
    let mut i = 1;
    loop {
        let path = format!("xl/{folder}/{name}{i}.{ext}");
        if !pkg.entries.contains_key(&path)
            && !pkg
                .entries
                .contains_key(&format!("xl/{folder}/_rels/{name}{i}.{ext}.rels"))
        {
            return path;
        }
        i += 1;
    }
}
fn append(pkg: &mut Package, path: &str, root_xml: &str, fragment: &str) -> Result<(), String> {
    let xml = pkg.text(path).unwrap_or(root_xml).to_string();
    let dom = parse(&xml)?;
    let root = dom.root_element();
    let inner = root.children().map(|n| raw(&xml, n)).collect::<String>();
    pkg.set(path, replace_inner(&xml, root, &(inner + fragment)));
    Ok(())
}
pub(crate) fn attach(
    pkg: &mut Package,
    owner: &str,
    path: &str,
    kind: &str,
    mime: &str,
) -> Result<String, String> {
    let (dir, file) = owner
        .rsplit_once('/')
        .ok_or("Invalid worksheet part owner")?;
    let relpath = format!("{dir}/_rels/{file}.rels");
    let xml = pkg
        .text(&relpath)
        .map(String::from)
        .unwrap_or(format!("<Relationships xmlns=\"{REL_NS}\"/>"));
    let dom = parse(&xml)?;
    if let Some(n) = dom
        .root_element()
        .children()
        .find(|n| attr(*n, "Type") == Some(kind))
    {
        return Ok(attr(n, "Id").unwrap_or("").into());
    }
    let prefix = if kind.ends_with("/drawing") {
        "folioDrawing"
    } else {
        "folioReview"
    };
    let mut i = 1;
    while dom
        .root_element()
        .children()
        .any(|n| attr(n, "Id") == Some(&format!("{prefix}{i}")))
    {
        i += 1;
    }
    let id = format!("{prefix}{i}");
    append(
        pkg,
        &relpath,
        &format!("<Relationships xmlns=\"{REL_NS}\"/>"),
        &format!(
            "<Relationship xmlns=\"{REL_NS}\" Id=\"{id}\" Type=\"{kind}\" Target=\"/{}\"/>",
            esc(path)
        ),
    )?;
    add_content_type(pkg, path, mime)?;
    Ok(id)
}

pub(crate) fn add_content_type(pkg: &mut Package, path: &str, mime: &str) -> Result<(), String> {
    let ct = pkg.text("[Content_Types].xml")?;
    let dom = parse(ct)?;
    let part = format!("/{path}");
    if let Some(entry) = dom
        .root_element()
        .children()
        .find(|n| attr(*n, "PartName") == Some(&part))
    {
        if attr(entry, "ContentType") != Some(mime) {
            return Err(
                "This part already has a different Office content type. Nothing changed.".into(),
            );
        }
    } else {
        append(pkg,"[Content_Types].xml","",&format!("<Override xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\" PartName=\"/{}\" ContentType=\"{mime}\"/>",esc(path)))?;
    }
    Ok(())
}
