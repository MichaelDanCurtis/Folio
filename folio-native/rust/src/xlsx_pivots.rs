//! Read a saved PivotTable layout without recalculating or updating its cache.
//! The visible worksheet is the only source of result values. Non-rectangular
//! and multi-measure views remain intact but cannot be queried yet.
use crate::{
    office::{attr, child, parse, Package},
    tables::Area,
    xlsx_structure::relationships,
};
use ironcalc_base::{
    pivot::{PivotAxis, PivotField, PivotView},
    Model,
};
use roxmltree::Node;
use serde_json::{json, Value};

const S: &str = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
const MAX_VIEWS: usize = 256;
const READ_ONLY: &str = "This cell is inside a saved PivotTable. Edit the source data and refresh the PivotTable in Excel.";

fn elements<'a, 'b>(n: Node<'a, 'b>, tag: &'static str) -> impl Iterator<Item = Node<'a, 'b>> {
    n.children().filter(move |x| x.has_tag_name((S, tag)))
}

fn field(table: Node, cache: Node, index: usize) -> Option<PivotField> {
    let source = elements(child(cache, "cacheFields")?, "cacheField").nth(index)?;
    let field = elements(child(table, "pivotFields")?, "pivotField").nth(index)?;
    // Grouped fields can refer to dates or buckets, not their printed labels.
    if child(source, "fieldGroup").is_some() {
        return None;
    }
    Some(PivotField {
        name: attr(source, "name")?.to_string(),
        caption: attr(field, "name").map(str::to_string),
    })
}

fn view(
    pkg: &Package,
    path: &str,
    root: Node,
    area: Area,
    budget: &mut usize,
) -> Option<PivotView> {
    let loc = child(root, "location")?;
    let mut measures = elements(child(root, "dataFields")?, "dataField");
    let data = measures.next()?;
    if measures.next().is_some() {
        return None;
    }
    let mut links = relationships(pkg, path)
        .ok()?
        .into_iter()
        .filter(|(_, kind, _)| kind == "pivotCacheDefinition");
    let cache_path = links.next()?.2;
    if links.next().is_some() {
        return None;
    }
    let xml = pkg.text(&cache_path).ok()?;
    *budget = budget.checked_sub(xml.len())?;
    let cache = parse(xml).ok()?;
    let cache = cache.root_element();
    if !cache.has_tag_name((S, "pivotCacheDefinition")) {
        return None;
    }
    let mut measure = field(root, cache, attr(data, "fld")?.parse().ok()?)?;
    measure.caption = attr(data, "name").map(str::to_string);
    let axis = |fields_tag: &str, items_tag: &str, size: usize| -> Option<Option<PivotAxis>> {
        let Some(fields) = child(root, fields_tag) else {
            return (size == 1).then_some(None);
        };
        let mut ids = elements(fields, "field");
        let id = attr(ids.next()?, "x")?.parse().ok()?;
        if ids.next().is_some() {
            return None;
        }
        let mut count = 0;
        let mut has_total = false;
        for item in elements(child(root, items_tag)?, "i") {
            if has_total || count >= size {
                return None;
            }
            count += 1;
            match attr(item, "t").unwrap_or("data") {
                "grand" => has_total = true,
                "data" => (),
                _ => return None,
            }
        }
        (size == count).then_some(Some(PivotAxis {
            field: field(root, cache, id)?,
            has_total,
        }))
    };
    let row = area
        .top
        .checked_add(attr(loc, "firstDataRow")?.parse().ok()?)?;
    let col = area
        .left
        .checked_add(attr(loc, "firstDataCol")?.parse().ok()?)?;
    if row > area.bottom || col > area.right {
        return None;
    }
    let pivot = PivotView {
        sheet: 0,
        top: area.top as i32 + 1,
        bottom: area.bottom as i32 + 1,
        left: area.left as i32 + 1,
        right: area.right as i32 + 1,
        data_row: row as i32 + 1,
        data_col: col as i32 + 1,
        measure,
        rows: axis("rowFields", "rowItems", area.bottom - row + 1)?,
        columns: axis("colFields", "colItems", area.right - col + 1)?,
    };
    pivot.valid().then_some(pivot)
}

/// Rebuild these projections from package relationships when opening .folio
/// too. Never treat a view supplied by the file as an external data source.
pub fn read(pkg: &Package, path: &str, sheet: &mut Value) -> bool {
    if let Some(map) = sheet.as_object_mut() {
        map.remove("pivotViews");
        map.remove("pivotRanges");
    }
    if pkg
        .entries
        .range(String::from("xl/pivotTables/")..)
        .next()
        .is_none_or(|(name, _)| !name.starts_with("xl/pivotTables/"))
    {
        return false;
    }
    let mut ranges = Vec::new();
    let mut views = Vec::new();
    let mut limited = false;
    // Many small definitions may point to one large cache. Bound repeated
    // parsing independently of the package's uncompressed size limit.
    let mut budget = 64 * 1024 * 1024usize;
    for (_, _, target) in relationships(pkg, path)
        .unwrap_or_default()
        .into_iter()
        .filter(|(_, kind, _)| kind == "pivotTable")
        .take(MAX_VIEWS + 1)
    {
        if ranges.len() >= MAX_VIEWS {
            limited = true;
            break;
        }
        let Some(xml) = pkg.text(&target).ok() else {
            limited = true;
            continue;
        };
        let Some(remaining) = budget.checked_sub(xml.len()) else {
            limited = true;
            break;
        };
        budget = remaining;
        let Ok(doc) = parse(xml) else {
            limited = true;
            continue;
        };
        let root = doc.root_element();
        if !root.has_tag_name((S, "pivotTableDefinition")) {
            limited = true;
            continue;
        }
        let Some(area) = child(root, "location")
            .and_then(|n| attr(n, "ref"))
            .and_then(|r| Area::parse(r).ok())
        else {
            limited = true;
            continue;
        };
        ranges.push(area.text());
        if let Some(v) = view(pkg, &target, root, area, &mut budget) {
            views.push(v);
        } else {
            limited = true;
        }
    }
    if !ranges.is_empty() {
        sheet["pivotRanges"] = json!(ranges)
    }
    if !views.is_empty() {
        sheet["pivotViews"] = json!(views)
    }
    limited
}

pub fn install(model: &mut Model, sheets: &[Value]) {
    let mut views = vec![];
    for (index, sheet) in sheets.iter().enumerate() {
        if !sheet["officePath"].is_string() {
            continue;
        }
        for item in sheet["pivotViews"]
            .as_array()
            .into_iter()
            .flatten()
            .take(MAX_VIEWS)
        {
            if let Ok(mut view) = serde_json::from_value::<PivotView>(item.clone()) {
                view.sheet = index as u32;
                views.push(view);
            }
        }
    }
    model.set_pivot_views(views);
}

fn ranges(sheet: &Value) -> impl Iterator<Item = Area> + '_ {
    sheet["pivotRanges"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|r| Area::parse(r.as_str()?).ok())
}

pub fn check_cell(sheet: &Value, address: &str, value: &str) -> Result<(), String> {
    if sheet.get("pivotRanges").is_none() || sheet["cells"][address].as_str().unwrap_or("") == value
    {
        return Ok(());
    }
    let (r, c) = crate::formula::parse_address(address)?;
    if ranges(sheet).any(|a| a.contains(r, c)) {
        return Err(READ_ONLY.into());
    }
    Ok(())
}

/// Include bulk operations, such as a paste with blank cells or a sort. A
/// PivotTable's source and formulas outside the displayed area remain editable.
pub fn check_changes(previous: &Value, next: &Value) -> Result<(), String> {
    for sheet in previous
        .as_array()
        .into_iter()
        .flatten()
        .filter(|s| s.get("pivotRanges").is_some())
    {
        let Some(other) = next
            .as_array()
            .into_iter()
            .flatten()
            .find(|s| s["id"] == sheet["id"])
        else {
            continue;
        };
        if sheet["cells"] == other["cells"] {
            continue;
        }
        let areas: Vec<_> = ranges(sheet).collect();
        for a in [sheet, other]
            .into_iter()
            .filter_map(|s| s["cells"].as_object())
            .flat_map(|c| c.keys())
        {
            if sheet["cells"][a] != other["cells"][a] {
                let (r, c) = crate::formula::parse_address(a)?;
                if areas.iter().any(|area| area.contains(r, c)) {
                    return Err(READ_ONLY.into());
                }
            }
        }
    }
    Ok(())
}
