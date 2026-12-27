//! Move or Copy > Create a copy (X03.06): a new sheet with the source's
//! cells, formats, sizes, merges, rules, notes and view, named "Name (2)".
use serde_json::{json, Value};
use std::collections::HashSet;

/// Excel's name for a copy of `name`: "Budget (2)", or the next free number.
/// The base is shortened so the result fits the 31-character limit.
pub fn copy_name(name: &str, taken: &[String]) -> String {
    let taken: HashSet<String> = taken.iter().map(|n| n.to_lowercase()).collect();
    // A copy of "Budget (2)" is "Budget (3)", not "Budget (2) (2)".
    let base = match name.rsplit_once(" (") {
        Some((stem, rest))
            if rest.ends_with(')')
                && rest[..rest.len() - 1].parse::<u32>().is_ok()
                && !stem.is_empty() =>
        {
            stem
        }
        _ => name,
    };
    (2..)
        .map(|n| {
            let suffix = format!(" ({n})");
            let mut room = 31 - suffix.len();
            let prefix: String = base
                .chars()
                .take_while(|c| {
                    if c.len_utf16() > room {
                        return false;
                    }
                    room -= c.len_utf16();
                    true
                })
                .collect();
            format!("{prefix}{suffix}")
        })
        .find(|candidate| !taken.contains(&candidate.to_lowercase()))
        .unwrap()
}

/// A table name not in `taken`: the name's stem plus the next number, as
/// Excel names a copied table ("Sales" → "Sales2").
pub(crate) fn table_name(name: &str, taken: &HashSet<String>) -> String {
    let stem = name.trim_end_matches(|c: char| c.is_ascii_digit());
    let stem = if stem.is_empty() { name } else { stem };
    (2..)
        .map(|n| {
            let suffix = n.to_string();
            let mut remaining = 255 - suffix.len();
            let mut prefix: String = stem
                .chars()
                .take_while(|ch| {
                    if remaining < ch.len_utf16() {
                        return false;
                    }
                    remaining -= ch.len_utf16();
                    true
                })
                .collect();
            // A legal table name such as "ABC" becomes an address at
            // "ABC2". Keep its stem and use a separator in that case.
            if !crate::tables::name_valid(&format!("{prefix}{suffix}")) {
                prefix.push('_');
            }
            format!("{prefix}{suffix}")
        })
        .find(|candidate| {
            crate::tables::name_valid(candidate) && !taken.contains(&candidate.to_lowercase())
        })
        .unwrap()
}

/// The workspace with a copy of sheet `sheetId` appended, and the copy's
/// intended position (just after the source).
pub fn append_copy(
    workspace: &Value,
    r: &Value,
    names_in_use: &[crate::xlsx_names::Name],
) -> Result<(Value, usize), String> {
    let mut next = workspace.clone();
    let sheets = next["sheets"].as_array_mut().ok_or("Worksheets missing")?;
    if sheets.len() >= 30 {
        return Err("Maximum 30 sheets".into());
    }
    let index = sheets
        .iter()
        .position(|s| s["id"] == r["sheetId"])
        .ok_or("Worksheet no longer exists")?;
    let names: Vec<String> = sheets
        .iter()
        .filter_map(|s| s["name"].as_str().map(String::from))
        .collect();
    let mut copy = sheets[index].clone();
    let object = copy.as_object_mut().ok_or("Invalid worksheet")?;
    // Package identity belongs to the source; the export writes new parts.
    for key in [
        "officePath",
        "cellWatches",
        "scenarios",
        "pivotRanges",
        "pivotViews",
    ] {
        object.remove(key);
    }
    if let Some(reviews) = object
        .get_mut(crate::sheet_reviews::KEY)
        .and_then(Value::as_object_mut)
    {
        for review in reviews.values_mut() {
            *review = crate::sheet_reviews::copied(review)?;
        }
    }
    let stamp = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    copy["id"] = json!(format!("sheet-{stamp}"));
    copy["name"] = json!(copy_name(
        sheets[index]["name"].as_str().unwrap_or("Sheet"),
        &names
    ));
    let mut taken: HashSet<String> = sheets
        .iter()
        .flat_map(crate::tables::list)
        .filter_map(|t| t["name"].as_str().map(str::to_lowercase))
        .collect();
    taken.extend(names_in_use.iter().map(|(name, _, _)| name.to_lowercase()));
    let mut renames = vec![];
    if let Some(tables) = copy.get_mut("tables").and_then(Value::as_array_mut) {
        for (i, table) in tables.iter_mut().enumerate() {
            let old = table["name"].as_str().unwrap_or("Table").to_string();
            let new = table_name(&old, &taken);
            taken.insert(new.to_lowercase());
            let t = table.as_object_mut().ok_or("Invalid table")?;
            t.remove("officePath");
            t.remove("officeId");
            t.insert("name".into(), json!(new));
            t.insert("id".into(), json!(format!("table-{stamp}-{i}")));
            renames.push((old, new));
        }
    }
    // Formulas in the copy that name its tables use the copies' names.
    if !renames.is_empty() {
        for table in copy["tables"].as_array_mut().unwrap() {
            for column in table["columns"]
                .as_array_mut()
                .ok_or("Missing table columns")?
            {
                for field in ["formula", "totalsFormula"] {
                    if let Some(f) = column[field].as_str() {
                        let mut text = f.to_string();
                        for (old, new) in &renames {
                            text = crate::table_refs::rename_table(&text, old, new)?;
                        }
                        column[field] = json!(text);
                    }
                }
            }
        }
        if let Some(cells) = copy["cells"].as_object_mut() {
            for value in cells.values_mut() {
                let Some(formula) = value.as_str().filter(|v| v.starts_with('=')) else {
                    continue;
                };
                let mut text = formula.to_string();
                for (old, new) in &renames {
                    text = crate::table_refs::rename_table(&text, old, new)?;
                }
                *value = json!(text);
            }
        }
    }
    sheets.push(copy);
    Ok((next, index + 1))
}

/// Rewrite only worksheet qualifiers, keeping literals, external links,
/// structured column names, unions and unfamiliar Excel functions intact.
/// Explicit cross-sheet references in the cell grid stay as the author
/// entered them. Local name definitions and drawing series follow the copy.
pub(crate) fn retarget(formula: &str, from: &str, to: &str) -> String {
    if !formula.contains('!') {
        return formula.into();
    }
    let name = from.to_lowercase();
    let quoted = format!("'{}'", to.replace('\'', "''"));
    let (formula, spans) = crate::sheet_spans::protect(formula);
    let mut edits = vec![];
    let mut chars = formula.char_indices().peekable();
    while let Some((start, c)) = chars.next() {
        let is_name =
            |c: char| c.is_alphanumeric() || matches!(c, '_' | '.' | '\\') || !c.is_ascii();
        let (end, token) = match c {
            '"' | '\'' => {
                let mut end = start;
                while let Some((at, cs)) = chars.next() {
                    if cs != c {
                        continue;
                    }
                    if chars.next_if(|(_, cs)| *cs == c).is_none() {
                        end = at + 1;
                        break;
                    }
                }
                if c == '"' || end <= start {
                    continue;
                }
                (end, formula[start + 1..end - 1].replace("''", "'"))
            }
            '[' => {
                let mut depth = 1;
                while let Some((_, cs)) = chars.next() {
                    match cs {
                        '\'' => {
                            chars.next();
                        }
                        '[' => depth += 1,
                        ']' => {
                            depth -= 1;
                            if depth == 0 {
                                break;
                            }
                        }
                        _ => {}
                    }
                }
                continue;
            }
            c if is_name(c) => {
                while chars.next_if(|(_, cs)| is_name(*cs)).is_some() {}
                let end = chars.peek().map_or(formula.len(), |(i, _)| *i);
                (end, formula[start..end].into())
            }
            _ => continue,
        };
        if chars.peek().is_some_and(|(_, cs)| *cs == '!')
            && !formula[..start].ends_with(']')
            && token.to_lowercase() == name
        {
            edits.push((start..end, quoted.clone()));
        }
    }
    let rewritten = crate::office::replace_ranges(&formula, edits);
    crate::table_refs::restore(rewritten, crate::sheet_spans::as_written(spans))
}

struct CopyReferences<'a> {
    from: &'a str,
    to: &'a str,
    tables: Vec<(&'a str, &'a str)>,
}

impl CopyReferences<'_> {
    fn formula(&self, text: &str) -> Result<String, String> {
        let mut text = retarget(text, self.from, self.to);
        for (old, new) in &self.tables {
            text = crate::table_refs::rename_table(&text, old, new)?;
        }
        Ok(text)
    }
}

/// Append local definitions before reordering. The workbook transformer
/// reindexes every localSheetId, including those after the insertion point.
pub fn complete_package(
    pkg: &mut crate::office::Package,
    sheets: &Value,
    position: usize,
) -> Result<(), String> {
    use crate::office::*;
    use crate::structure::{Change, Edit};
    let sheets = sheets.as_array().ok_or("Worksheets missing")?;
    let source = &sheets[position - 1];
    let copy = sheets.last().unwrap();
    let refs = CopyReferences {
        from: source["name"].as_str().ok_or("Missing source worksheet")?,
        to: copy["name"].as_str().ok_or("Missing copied worksheet")?,
        tables: crate::tables::list(source)
            .zip(crate::tables::list(copy))
            .filter_map(|(a, b)| Some((a["name"].as_str()?, b["name"].as_str()?)))
            .collect(),
    };
    let xml = pkg.text("xl/workbook.xml")?;
    let wb = parse(xml)?;
    let root = wb.root_element();
    let names: Vec<_> = child(root, "sheets")
        .ok_or("Missing sheet list")?
        .children()
        .filter(|n| n.is_element())
        .map(|n| attr(n, "name").unwrap_or("").to_owned())
        .collect();
    if names.len() != sheets.len()
        || names
            .iter()
            .zip(sheets)
            .any(|(name, sheet)| sheet["name"] != *name)
    {
        return Err(
            "The original sheet order could not be matched safely. Nothing was copied.".into(),
        );
    }
    let last = names.len() - 1;
    if let Some(list) = child(root, "definedNames") {
        let local = |n| attr(n, "localSheetId").and_then(|v| v.parse::<usize>().ok());
        let existing: HashSet<_> = list
            .children()
            .filter(|n| n.is_element() && local(*n) == Some(last))
            .filter_map(|n| attr(n, "name").map(str::to_lowercase))
            .collect();
        let mut extra = String::new();
        for n in list
            .children()
            .filter(|n| n.has_tag_name("definedName") && local(*n) == Some(position - 1))
        {
            let name = attr(n, "name").ok_or("Local name is missing its name")?;
            // The filter writer may already have created a target definition.
            if existing.contains(&name.to_lowercase()) {
                if name.eq_ignore_ascii_case("_xlnm._FilterDatabase") {
                    continue;
                }
                return Err(format!(
                    "The name {name} already exists on the destination worksheet."
                ));
            }
            let mut edits = vec![];
            let base = n.range().start;
            let local_id = n
                .attribute_node("localSheetId")
                .ok_or("Missing name scope")?
                .range_value();
            edits.push((local_id.start - base..local_id.end - base, last.to_string()));
            for text in n.children().filter(|t| t.is_text()) {
                let range = text.range();
                let formula = refs.formula(text.text().unwrap_or(""))?;
                edits.push((range.start - base..range.end - base, esc(&formula)));
            }
            extra.push_str(&replace_ranges(raw(xml, n), edits));
        }
        if !extra.is_empty() {
            let contents = list.children().map(|n| raw(xml, n)).collect::<String>();
            pkg.set(
                "xl/workbook.xml",
                replace_inner(xml, list, &(contents + &extra)),
            );
        }
    }
    crate::xlsx_drawings::duplicate(pkg, position - 1, last, |f| refs.formula(f))?;
    if position != last {
        crate::xlsx_structure::transform(
            pkg,
            &Change {
                sheet: last,
                names,
                edit: Edit::Move(position),
            },
        )?;
    }
    Ok(())
}
