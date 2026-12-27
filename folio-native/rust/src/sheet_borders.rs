//! Home > Borders (X04.07). One preset or pointer stroke, including any
//! matching edges of adjacent cells, is one undoable edit.
use crate::formula::{address, COLS, ROWS};
use crate::tables::Area;
use serde_json::{json, Value};

pub const MAX_CELLS: usize = 20_000;

const SIDES: [&str; 4] = ["top", "left", "bottom", "right"];

/// In a sparse sheet a cell may still have borders supplied by a row or
/// column XF. Match the precedence of SheetStyleBases and Flutter's cellStyle.
fn inherited<'a>(sheet: &'a Value, a: &str, row: usize, col: usize) -> &'a Value {
    let defaults = &sheet["styleDefaults"];
    if sheet["officeStyles"].get(a).is_some() {
        return &defaults["default"];
    }
    if let Some(style) = defaults["rows"].get((row + 1).to_string()) {
        return style;
    }
    let column = (col + 1) as u64;
    defaults["columns"]
        .as_array()
        .and_then(|list| {
            list.iter().rev().find(|entry| {
                entry["min"].as_u64().is_some_and(|min| column >= min)
                    && entry["max"].as_u64().is_some_and(|max| column <= max)
            })
        })
        .map(|c| &c["style"])
        .unwrap_or(&defaults["default"])
}

fn edit_edge(sheet: &mut Value, row: usize, col: usize, side: &str, line: Option<&Value>) {
    let a = address(row, col);
    let old = sheet["cellStyles"][&a]
        .get("border")
        .unwrap_or_else(|| &inherited(sheet, &a, row, col)["border"]);
    if old.get(side) == line {
        return;
    }
    let mut edges = old.as_object().cloned().unwrap_or_default();
    if let Some(value) = line {
        edges.insert(side.into(), value.clone());
    } else {
        edges.remove(side);
    }
    sheet["cellStyles"][&a]["border"] = Value::Object(edges);
    if sheet["cells"].get(&a).is_none() {
        sheet["cells"][&a] = json!("");
    }
}

fn neighbour(row: usize, col: usize, side: &str) -> Option<(usize, usize, &'static str)> {
    match side {
        "top" if row > 0 => Some((row - 1, col, "bottom")),
        "bottom" if row + 1 < ROWS => Some((row + 1, col, "top")),
        "left" if col > 0 => Some((row, col - 1, "right")),
        "right" if col + 1 < COLS => Some((row, col + 1, "left")),
        _ => None,
    }
}

pub fn change(workspace: &Value, r: &Value) -> Result<Value, String> {
    let preset = r["preset"].as_str().ok_or("Choose a border")?;
    if !matches!(
        preset,
        "bottom" | "top" | "left" | "right" | "none" | "all" | "outside" | "thickBox"
    ) {
        return Err("Choose a border".into());
    }
    let line_style = if preset == "thickBox" {
        "thick"
    } else {
        r["line"].as_str().unwrap_or("thin")
    };
    let mut line = json!({"style": line_style});
    if let Some(color) = r["color"].as_str() {
        line["color"] = json!(color);
    }
    crate::xlsx_styles::validate_format(json!({"border":{"top":line}}).as_object().unwrap())?;
    let erase = match r.get("erase") {
        None => false,
        Some(value) => value
            .as_bool()
            .ok_or("Choose whether to erase the border")?,
    } || preset == "none"
        || line_style == "none";
    let area = Area::parse(r["range"].as_str().ok_or("Select cells")?.trim())?;
    let count = (area.bottom - area.top + 1).saturating_mul(area.right - area.left + 1);
    if count > MAX_CELLS {
        return Err("Borders can be applied to up to 20,000 cells at once".into());
    }
    let mut next = workspace.clone();
    let sheet = next["sheets"]
        .as_array_mut()
        .and_then(|s| s.iter_mut().find(|s| s["id"] == r["sheetId"]))
        .ok_or("Worksheet missing")?;
    let all = matches!(preset, "all" | "none");
    for row in area.top..=area.bottom {
        for col in area.left..=area.right {
            for side in SIDES {
                let boundary = match side {
                    "top" => row == area.top,
                    "bottom" => row == area.bottom,
                    "left" => col == area.left,
                    _ => col == area.right,
                };
                if !all
                    && (!boundary || !(side == preset || matches!(preset, "outside" | "thickBox")))
                {
                    continue;
                }
                edit_edge(sheet, row, col, side, (!erase).then_some(&line));
                // On the perimeter a previous stroke may have been stored on
                // the adjacent XF. Remove only its conflicting side. Interior
                // edges of All Borders deliberately belong to both cells.
                if boundary {
                    if let Some((r, c, other)) = neighbour(row, col, side) {
                        edit_edge(sheet, r, c, other, None);
                    }
                }
            }
        }
    }
    Ok(next)
}
