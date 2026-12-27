//! The normal Delete command keeps opaque parts in place. A transfer has
//! checked the ownership of every supported worksheet attachment, so remove
//! the old records from the outgoing file. Undo owns its separate package.
use super::*;
use package::{patch, rel_path};

fn shared_indices(xml: &str) -> Result<Vec<(std::ops::Range<usize>, usize)>, String> {
    let d = parse(xml)?;
    let mut indices = vec![];
    for cell in d
        .descendants()
        .filter(|n| n.has_tag_name((S, "c")) && attr(*n, "t") == Some("s"))
    {
        let v = child(cell, "v").ok_or("A shared value has no index.")?;
        let value = v
            .text()
            .and_then(|v| v.trim().parse::<usize>().ok())
            .ok_or("Invalid shared string index.")?;
        let text = v
            .children()
            .find(|n| n.is_text())
            .ok_or("Invalid shared text.")?;
        indices.push((text.range(), value));
    }
    Ok(indices)
}

fn release_strings(pkg: &mut Package, moved: &str) -> Result<(), String> {
    let key = "xl/sharedStrings.xml";
    let mut unused: HashSet<_> = shared_indices(pkg.text(moved)?)?
        .into_iter()
        .map(|(_, i)| i)
        .collect();
    if unused.is_empty() {
        return Ok(());
    }
    let mut kept = BTreeMap::new();
    let mut count = 0;
    let mut paths: HashSet<_> = relationships(pkg, BOOK)?
        .into_iter()
        .filter(|(_, kind, _)| kind == "worksheet")
        .map(|(_, _, p)| p)
        .collect();
    paths.extend(
        pkg.entries
            .keys()
            .filter(|path| path.starts_with("xl/worksheets/") && path.ends_with(".xml"))
            .cloned(),
    );
    paths.remove(moved);
    for part in paths {
        let indices = shared_indices(pkg.text(&part)?)?;
        for (_, i) in &indices {
            unused.remove(i);
        }
        count += indices.len();
        kept.insert(part, indices);
    }
    if unused.is_empty() {
        return Ok(());
    }
    let xml = pkg.text(key)?;
    let doc = parse(xml)?;
    let root = doc.root_element();
    let mut map = HashMap::new();
    let mut body = String::new();
    let mut index = 0;
    for child in root.children() {
        if child.has_tag_name((S, "si")) {
            let current = index;
            index += 1;
            if unused.contains(&current) {
                continue;
            }
            map.insert(current, map.len());
        }
        body.push_str(raw(xml, child));
    }
    let attrs = crate::xlsx_tables::attributes(
        xml,
        root,
        &[
            ("count", Some(count.to_string())),
            ("uniqueCount", Some(map.len().to_string())),
        ],
    );
    let rebuilt = replace_inner(&attrs, parse(&attrs)?.root_element(), &body);
    pkg.set(key, rebuilt);
    for (part, indices) in kept {
        let mut edits = vec![];
        for (range, id) in indices {
            let mapped = *map
                .get(&id)
                .ok_or("A remaining shared cell string is missing.")?;
            if id != mapped {
                edits.push((range, mapped.to_string()));
            }
        }
        if !edits.is_empty() {
            pkg.set(&part, patch(pkg.text(&part)?, edits)?);
        }
    }
    Ok(())
}

pub(super) fn remove_parts(pkg: &mut Package, path: &str) -> Result<(), String> {
    let workbook = parse(pkg.text(BOOK)?)?;
    let still_used: HashSet<_> = workbook
        .descendants()
        .filter(|n| n.has_tag_name((S, "sheet")))
        .filter_map(|n| attr(n, "id"))
        .collect();
    let mut retained = HashSet::new();
    let mut obsolete = HashSet::new();
    for (id, kind, part) in relationships(pkg, BOOK)? {
        if part == path {
            if kind != "worksheet" || still_used.contains(id.as_str()) {
                return Err("Cannot remove a worksheet that is still in use.".into());
            }
            obsolete.insert(id);
        } else {
            if kind == "worksheet" {
                retained.extend(relationships(pkg, &part)?.into_iter().map(|(_, _, p)| p));
            }
            retained.insert(part);
        }
    }
    if obsolete.len() != 1 {
        return Err("Ambiguous source worksheet relationship.".into());
    }
    let mut parts = HashSet::from([path.to_string(), rel_path(path)?]);
    for (_, kind, part) in relationships(pkg, path)? {
        let folder = match kind.as_str() {
            "table" => "xl/tables/",
            "comments" => "xl/comments",
            "threadedComment" => "xl/threadedComments/",
            "printerSettings" => "xl/printerSettings/",
            "vmlDrawing" => "xl/drawings/",
            _ => {
                return Err("An attachment still needs this worksheet. Choose Copy instead.".into())
            }
        };
        if !part.starts_with(folder) {
            return Err("Unsupported worksheet part location. Choose Copy instead.".into());
        }
        if !retained.contains(&part) {
            parts.insert(part);
        }
    }
    release_strings(pkg, path)?;
    for p in &parts {
        pkg.entries.remove(p);
    }
    for name in [LINK, "[Content_Types].xml"] {
        let xml = pkg.text(name)?;
        let d = parse(xml)?;
        let removals = d
            .root_element()
            .children()
            .filter(|n| {
                n.is_element()
                    && if name == LINK {
                        attr(*n, "Id").is_some_and(|id| obsolete.contains(id))
                    } else {
                        attr(*n, "PartName")
                            .is_some_and(|p| parts.contains(p.trim_start_matches('/')))
                    }
            })
            .map(|n| (n.range(), String::new()))
            .collect();
        pkg.set(name, patch(xml, removals)?);
    }
    let xml = pkg.text(BOOK)?;
    let wb = parse(xml)?;
    if let Some(list) =
        child(wb.root_element(), "definedNames").filter(|n| !n.children().any(|c| c.is_element()))
    {
        pkg.set(
            BOOK,
            replace_ranges(xml, vec![(list.range(), String::new())]),
        );
    }
    pkg.original = pkg.bytes()?;
    Ok(())
}
