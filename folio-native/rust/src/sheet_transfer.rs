//! X03.12. Copy just the chosen worksheet into another open workbook.
//! The plan also drives the confirmation UI. Workbook globals needed by the
//! sheet are imported as local definitions so other tabs retain their meaning.
mod formula;
mod package;
mod removal;

use crate::{
    office::*,
    sheet_duplicate::{copy_name, table_name},
    xlsx_structure::relationships,
};
use formula::Uses;
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

const S: &str = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
const R: &str = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
const BOOK: &str = "xl/workbook.xml";
const LINK: &str = "xl/_rels/workbook.xml.rels";
fn path(sheet: &Value) -> Result<&str, String> {
    sheet["officePath"]
        .as_str()
        .ok_or_else(|| "The worksheet part is missing.".into())
}
fn table_names(s: &Value) -> HashSet<String> {
    crate::tables::list(s)
        .filter_map(|t| t["name"].as_str().map(str::to_lowercase))
        .collect()
}
fn sheet_list(pkg: &Package, w: &Value) -> Result<Vec<String>, String> {
    let wb = parse(pkg.text(BOOK)?)?;
    if child(wb.root_element(), "workbookProtection")
        .is_some_and(|n| matches!(attr(n, "lockStructure"), Some("true" | "1" | "on")))
    {
        return Err("A workbook has structure protection. Choose a different workbook.".into());
    }
    let list = child(wb.root_element(), "sheets").ok_or("Missing workbook sheet list")?;
    let names = list
        .children()
        .filter(|n| n.is_element())
        .map(|n| attr(n, "name").unwrap_or("").to_string())
        .collect::<Vec<_>>();
    let sheets = w["sheets"].as_array().ok_or("Missing sheets")?;
    if names.len() != sheets.len() || names.iter().zip(sheets).any(|(n, s)| s["name"] != *n) {
        return Err("The workbook contains sheet types Folio cannot transfer safely.".into());
    }
    Ok(names)
}

pub(crate) struct Plan {
    moving: bool,
    old: String,
    name: String,
    index: usize,
    position: usize,
    existing: Vec<String>,
    sheet: Value,
    tables: BTreeMap<String, String>,
    names: BTreeMap<String, String>,
    imports: BTreeSet<String>,
    dependencies: Vec<String>,
}

impl Plan {
    pub fn new(
        source: &Package,
        w: &Value,
        target: &Package,
        dest: &Value,
        r: &Value,
        moving: bool,
    ) -> Result<Self, String> {
        let sources = sheet_list(source, w)?;
        let existing = sheet_list(target, dest)?;
        if existing.len() >= 30 {
            return Err("The destination has reached its limit of 30 worksheets.".into());
        }
        let position = match r.get("position") {
            None => existing.len(),
            Some(pos) => {
                pos.as_u64()
                    .filter(|i| *i <= existing.len() as u64)
                    .ok_or("Choose a valid position for the worksheet.")? as usize
            }
        };
        formula::guard_insertion(target, dest, &existing, position)?;
        let index = w["sheets"]
            .as_array()
            .unwrap()
            .iter()
            .position(|s| s["id"] == r["sheetId"])
            .ok_or("The worksheet is no longer available.")?;
        let sheet = &w["sheets"][index];
        let old = sources[index].clone();
        let taken = |s: &str| {
            existing
                .iter()
                .any(|n| n.to_lowercase() == s.to_lowercase())
        };
        let name = match r
            .get("name")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            Some(s) if !crate::structure::valid_name(s) => {
                return Err("Use a valid worksheet name of at most 31 characters.".into())
            }
            Some(s) if taken(s) => {
                return Err("That name is already in the destination workbook.".into())
            }
            Some(s) => s.to_string(),
            None if taken(&old) => copy_name(&old, &existing),
            None => old.clone(),
        };
        let path = path(sheet)?;
        let xml = source.text(path)?;
        let doc = parse(xml)?;
        let wb = parse(source.text(BOOK)?)?;
        if wb
            .descendants()
            .filter(|n| n.has_tag_name((S, "sheet")))
            .nth(index)
            .is_some_and(|s| !matches!(attr(s, "state"), None | Some("visible")))
        {
            return Err("Use a visible worksheet for this transfer.".into());
        }
        if moving {
            formula::guard_removal(source, w, index, sheet)?;
        }
        package::check_parts(source, path, &doc, sheet)?;
        let mut uses = Uses::default();
        uses.xml(xml)?;
        for n in doc
            .descendants()
            .filter(|n| n.has_tag_name((S, "hyperlink")))
        {
            if n.attribute((R, "id")).is_some() {
                return Err(
                    "This worksheet links to an outside file. Copy its values instead.".into(),
                );
            }
            uses.collect(attr(n, "location").ok_or("A worksheet link has no destination.")?)?;
        }
        let local_tables = table_names(sheet);
        for (_, kind, part) in relationships(source, path)? {
            if kind == "table" {
                uses.xml(source.text(&part)?)?;
            }
        }
        let target_wb = parse(target.text(BOOK)?)?;
        let target_globals: HashSet<_> = crate::xlsx::defined_names(&target_wb)
            .into_iter()
            .filter(|(_, scope, _)| scope.is_none())
            .map(|(n, _, _)| n.to_lowercase())
            .collect();
        let target_tables: HashSet<_> = dest["sheets"]
            .as_array()
            .unwrap()
            .iter()
            .flat_map(table_names)
            .collect();
        let all_tables: HashSet<_> = w["sheets"]
            .as_array()
            .unwrap()
            .iter()
            .flat_map(table_names)
            .collect();
        let mut names = BTreeMap::new();
        let mut globals = HashMap::new();
        for (key, scope, expr) in crate::xlsx::defined_names(&wb) {
            if scope == Some(index as u32) {
                if names.insert(key.to_lowercase(), key.clone()).is_some() {
                    return Err(format!("Duplicate local name {key}."));
                }
                uses.collect(&expr)?;
            } else if scope.is_none() {
                globals.insert(key.to_lowercase(), (key, expr));
            }
        }
        let mut imports = BTreeSet::new();
        // Resolve transitive names without copying unrelated definitions.
        let mut checked = HashSet::new();
        loop {
            let pending = uses
                .names
                .iter()
                .filter(|n| !checked.contains(*n))
                .cloned()
                .collect::<Vec<_>>();
            if pending.is_empty() {
                break;
            }
            for n in pending {
                checked.insert(n.clone());
                if names.contains_key(&n) || local_tables.contains(&n) {
                    continue;
                }
                if let Some((original, expression)) = globals.get(&n) {
                    if imports.len() >= 1024 {
                        return Err("Too many dependent names to transfer.".into());
                    }
                    imports.insert(original.clone());
                    names.insert(n, original.clone());
                    uses.collect(expression)?;
                } else if all_tables.contains(&n)
                    || target_tables.contains(&n)
                    || target_globals.contains(&n)
                {
                    return Err(format!("The formula name {n} could refer to different data in the destination. Check the name first."));
                }
            }
        }
        if uses.tables.iter().any(|n| !local_tables.contains(n)) {
            return Err(
                "A formula refers to a table on another worksheet. Copy its data first.".into(),
            );
        }
        if names.keys().any(|n| target_tables.contains(n)) {
            return Err(
                "A local name conflicts with a table in the destination. Rename one first.".into(),
            );
        }
        let mut dependencies = vec![];
        for used in uses.sheets {
            if used == old.to_lowercase() {
                continue;
            }
            let from = sources
                .iter()
                .find(|n| n.to_lowercase() == used)
                .ok_or_else(|| {
                    format!("The source formula refers to a missing worksheet named {used}.")
                })?;
            let Some(matched) = existing.iter().find(|n| n.to_lowercase() == used) else {
                return Err(format!("The destination needs a worksheet named {from}. Transfer that sheet first or copy the displayed values."));
            };
            dependencies.push(matched.clone());
        }
        let mut tables = BTreeMap::new();
        let mut taken = target_tables;
        taken.extend(target_globals);
        taken.extend(names.keys().cloned());
        let mut reserved = taken.clone();
        reserved.extend(local_tables);
        for t in crate::tables::list(sheet) {
            let original = t["name"].as_str().ok_or("A table has no name.")?;
            let new = if taken.contains(&original.to_lowercase()) {
                table_name(original, &reserved)
            } else {
                original.into()
            };
            reserved.insert(new.to_lowercase());
            tables.insert(original.into(), new);
        }
        Ok(Self {
            moving,
            old,
            name,
            index,
            position,
            existing,
            sheet: sheet.clone(),
            tables,
            names,
            imports,
            dependencies,
        })
    }

    pub fn remove_parts(&self, pkg: &mut Package) -> Result<(), String> {
        removal::remove_parts(pkg, path(&self.sheet)?)
    }

    pub fn summary(&self) -> Value {
        let locals: Vec<_> = self
            .names
            .values()
            .filter(|n| !n.to_lowercase().starts_with("_xlnm.") && !self.imports.contains(*n))
            .collect();
        json!({
            "mode":if self.moving {"move"} else {"copy"},
            "sheetId":self.sheet["id"],"from":self.old,"name":self.name,"position":self.position,
            "before":self.existing.get(self.position),"references":self.dependencies,
            "localNames":locals,"workbookNames":self.imports,"tables":self.tables,
            "cells":self.sheet["cells"].as_object().map_or(0,|c|c.len())
        })
    }
}
