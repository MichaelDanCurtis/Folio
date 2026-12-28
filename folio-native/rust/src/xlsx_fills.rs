//! Cell fills. Existing solid colours stay strings. A pattern or gradient
//! travels as a single fill value through history, clipboard and format edits.
use crate::xlsx_colors::Colors;
use serde_json::{json, Value};
use std::fmt::Write;

const S: &str = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
const PATTERNS: &[&str] = &[
    "mediumGray",
    "darkGray",
    "lightGray",
    "darkHorizontal",
    "darkVertical",
    "darkDown",
    "darkUp",
    "darkGrid",
    "darkTrellis",
    "lightHorizontal",
    "lightVertical",
    "lightDown",
    "lightUp",
    "lightGrid",
    "lightTrellis",
    "gray125",
    "gray0625",
];
const MAX_STOPS: usize = 32;
const EDGES: [&str; 4] = ["left", "right", "top", "bottom"];

fn rgb(v: &Value) -> bool {
    v.as_str().is_some_and(|s| {
        s.len() == 7 && s.starts_with('#') && s[1..].bytes().all(|v| v.is_ascii_hexdigit())
    })
}

fn fraction(v: &Value) -> bool {
    v.as_f64().is_some_and(|n| (0.0..=1.0).contains(&n))
}

pub fn validate(v: &Value) -> Result<(), String> {
    if v == "none" || rgb(v) {
        return Ok(());
    }
    let Some(fields) = v.as_object() else {
        return Err("Choose a fill color".into());
    };
    match v["type"].as_str() {
        Some("pattern") => {
            if fields.len() != 4
                || !rgb(&v["foreground"])
                || !rgb(&v["background"])
                || !v["pattern"].as_str().is_some_and(|p| PATTERNS.contains(&p))
            {
                return Err("Choose a pattern and two fill colors".into());
            }
            return Ok(());
        }
        Some("linear") => {
            if fields.len() != 3
                || !v["degree"]
                    .as_f64()
                    .is_some_and(|a| (0.0..=360.0).contains(&a))
            {
                return Err("Choose a gradient angle from 0 to 360 degrees".into());
            }
        }
        Some("path") => {
            if fields.len() != 6
                || !EDGES.iter().all(|k| fraction(&v[*k]))
                || v["left"].as_f64() > v["right"].as_f64()
                || v["top"].as_f64() > v["bottom"].as_f64()
            {
                return Err("Choose a gradient center inside the cell".into());
            }
        }
        _ => return Err("Choose a cell fill".into()),
    }
    let stops = v["stops"]
        .as_array()
        .filter(|s| (2..=MAX_STOPS).contains(&s.len()))
        .ok_or("Choose 2–32 gradient stops")?;
    let mut previous = -1.0;
    for stop in stops {
        if !stop.as_object().is_some_and(|obj| obj.len() == 2)
            || !fraction(&stop["position"])
            || !rgb(&stop["color"])
        {
            return Err("Choose a color and position for every gradient stop".into());
        }
        let position = stop["position"].as_f64().unwrap();
        if position < previous {
            return Err("Order gradient stops by position".into());
        }
        previous = position;
    }
    Ok(())
}

fn child<'a, 'i>(node: roxmltree::Node<'a, 'i>, name: &str) -> Option<roxmltree::Node<'a, 'i>> {
    node.children().find(|n| n.has_tag_name((S, name)))
}

/// Project only supported, bounded fills. An opaque original still lives in
/// the workbook and remains intact through edits to unrelated XF components.
pub fn project(fill: roxmltree::Node, colors: &Colors) -> Option<Value> {
    if let Some(node) = child(fill, "patternFill") {
        let pattern = node.attribute("patternType")?;
        let fg = child(node, "fgColor").and_then(|n| colors.resolve(n));
        if pattern == "solid" {
            return fg.map(Value::String);
        }
        if !PATTERNS.contains(&pattern) {
            return None;
        }
        let bg = child(node, "bgColor").and_then(|n| colors.resolve(n));
        return Some(json!({"type":"pattern","pattern":pattern,
            "foreground":fg.as_deref().unwrap_or("#000000"),
            "background":bg.as_deref().unwrap_or("#FFFFFF")}));
    }
    let node = child(fill, "gradientFill")?;
    let number = |key: &str| {
        node.attribute(key)
            .unwrap_or("0")
            .parse::<f64>()
            .ok()
            .filter(|v| v.is_finite())
    };
    let mut fill = match node.attribute("type").unwrap_or("linear") {
        "linear" => json!({"type":"linear","degree":number("degree")?.rem_euclid(360.0)}),
        "path" => {
            let mut path = json!({"type":"path"});
            for edge in EDGES {
                path[edge] = json!(number(edge)?);
            }
            path
        }
        _ => return None,
    };
    let mut stops = vec![];
    for n in node.children().filter(|n| n.has_tag_name((S, "stop"))) {
        if stops.len() == MAX_STOPS {
            return None;
        }
        let position = n.attribute("position")?.parse::<f64>().ok()?;
        let color = colors.resolve(child(n, "color")?)?;
        stops.push(json!({"position":position,"color":color}));
    }
    fill["stops"] = Value::Array(stops);
    validate(&fill).ok().map(|_| fill)
}

pub fn record(value: &Value) -> Result<String, String> {
    validate(value)?;
    let hex = |v: &Value| v.as_str().unwrap()[1..].to_ascii_uppercase();
    let mut xml = format!("<fill xmlns=\"{S}\">");
    if value == "none" {
        xml.push_str("<patternFill patternType=\"none\"/>");
    } else if value.is_string() {
        write!(xml,r#"<patternFill patternType="solid"><fgColor rgb="FF{}"/><bgColor indexed="64"/></patternFill>"#,hex(value)).unwrap();
    } else if value["type"] == "pattern" {
        write!(xml,r#"<patternFill patternType="{}"><fgColor rgb="FF{}"/><bgColor rgb="FF{}"/></patternFill>"#,
            value["pattern"].as_str().unwrap(), hex(&value["foreground"]),hex(&value["background"])).unwrap();
    } else {
        if value["type"] == "linear" {
            write!(
                xml,
                r#"<gradientFill type="linear" degree="{}">"#,
                value["degree"]
            )
            .unwrap();
        } else {
            xml.push_str("<gradientFill type=\"path\"");
            for edge in EDGES {
                write!(xml, " {edge}=\"{}\"", value[edge]).unwrap();
            }
            xml.push('>');
        }
        for stop in value["stops"].as_array().unwrap() {
            write!(
                xml,
                r#"<stop position="{}"><color rgb="FF{}"/></stop>"#,
                stop["position"],
                hex(&stop["color"])
            )
            .unwrap();
        }
        xml.push_str("</gradientFill>");
    }
    xml.push_str("</fill>");
    Ok(xml)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{office::Package, workspace::Core};

    fn pattern(name: &str) -> Value {
        json!({"type":"pattern","pattern":name,"foreground":"#123456","background":"#DDEEFF"})
    }

    fn gradient(kind: &str) -> Value {
        let mut spec = if kind == "linear" {
            json!({"type":"linear","degree":37.5})
        } else {
            json!({"type":"path","left":0.1,"right":0.8,"top":0.3,"bottom":0.65})
        };
        spec["stops"] = json!([
            {"position":0.0,"color":"#010203"},
            {"position":0.35,"color":"#00FF50"},
            {"position":1.0,"color":"#DDF0FF"}
        ]);
        spec
    }

    #[test]
    fn pattern_and_gradient_records_round_trip_in_a_new_package() {
        let mut cells = json!({});
        let mut styles = json!({});
        let values = PATTERNS
            .iter()
            .map(|name| pattern(name))
            .chain([gradient("linear"), gradient("path")]);
        for (i, fill) in values.enumerate() {
            let a = format!("C{}", i + 1);
            cells[&a] = json!("37");
            styles[&a] = json!({"fill":fill,"bold":true});
        }
        let sheets = json!([{"id":"sheet-1","name":"Preview","cells":cells,"cellStyles":styles}]);
        let bytes = crate::xlsx::export(&sheets, &json!({}), &json!({}), None, None).unwrap();
        let pkg = Package::from_bytes(bytes).unwrap();
        let (reopened, _) = crate::xlsx::import(&pkg).unwrap();
        for (a, expected) in styles.as_object().unwrap() {
            let actual = &reopened[0]["cellStyles"][a];
            assert_eq!(actual["fill"], expected["fill"], "{a}");
            assert_eq!(actual["bold"], true, "{a}");
        }
    }

    #[test]
    fn loaded_fills_support_undo_replacement_and_clear_across_saves() {
        let pkg = Package::from_bytes(
            include_bytes!("../../test/fixtures/styles-prefixed.xlsx").to_vec(),
        )
        .unwrap();
        let (before, _) = crate::xlsx::import(&pkg).unwrap();
        let mut core = Core::new();
        core.dispatch(
            json!({"op":"importOffice","path":std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../test/fixtures/styles-prefixed.xlsx")}),
        )
        .unwrap();
        let edit = |fill: Value| json!({"op":"formatCells","sheetId":"office-1","addresses":["B2","F9"],"style":{"fill":fill}});
        let previous = core.workspace["sheets"].clone();
        core.dispatch(edit(gradient("linear"))).unwrap();
        core.dispatch(json!({"op":"undo"})).unwrap();
        assert_eq!(previous, core.workspace["sheets"]);
        core.dispatch(json!({"op":"redo"})).unwrap();
        let save = |sheets: &Value, base: &Package, baseline: &Value| {
            let data =
                crate::xlsx::export(sheets, &json!({}), &json!({}), Some(base), Some(baseline))
                    .unwrap();
            let pkg = Package::from_bytes(data).unwrap();
            let (s, _) = crate::xlsx::import(&pkg).unwrap();
            (s, pkg)
        };
        let (mut saved, mut source) = save(&core.workspace["sheets"], &pkg, &before);
        for next in [
            pattern("darkTrellis"),
            json!("#00B050"),
            gradient("path"),
            json!("none"),
        ] {
            let old = saved.clone();
            for a in ["B2", "F9"] {
                saved[0]["cellStyles"][a]["fill"] = next.clone();
            }
            (saved, source) = save(&saved, &source, &old);
            for a in ["B2", "F9"] {
                let actual = &saved[0]["cellStyles"][a];
                if next == "none" {
                    assert!(actual.get("fill").is_none());
                } else {
                    assert_eq!(actual["fill"], next);
                }
                assert_eq!(actual["numFmt"], old[0]["cellStyles"][a]["numFmt"]);
                assert_eq!(actual["fontName"], old[0]["cellStyles"][a]["fontName"]);
            }
        }
    }

    #[test]
    fn fills_resolve_indexed_and_tinted_theme_colours() {
        let pkg = Package::from_bytes(include_bytes!("../../test/fixtures/source.xlsx").to_vec())
            .unwrap();
        let colors = Colors::read(&pkg);
        let xml = format!(
            r#"<fill xmlns="{S}"><patternFill patternType="lightGrid"><fgColor indexed="10"/><bgColor theme="4" tint="0.8"/></patternFill></fill>"#
        );
        let d = crate::office::parse(&xml).unwrap();
        let spec = project(d.root_element(), &colors).unwrap();
        assert_eq!(spec["foreground"], "#FF0000");
        assert_eq!(spec["background"], "#DCE6F2");
        let xml = format!(
            r#"<fill xmlns="{S}"><gradientFill degree="90">
            <stop position="0"><color indexed="12"/></stop>
            <stop position="1"><color theme="4" tint="0.8"/></stop>
            </gradientFill></fill>"#
        );
        let d = crate::office::parse(&xml).unwrap();
        let spec = project(d.root_element(), &colors).unwrap();
        assert_eq!(spec["degree"], 90.0);
        assert_eq!(spec["stops"][0]["color"], "#0000FF");
        assert_eq!(spec["stops"][1]["color"], "#DCE6F2");
    }

    #[test]
    fn malformed_fill_edits_never_change_a_cell_or_extend_conditional_styles() {
        let mut core = Core::new();
        core.dispatch(json!({"op":"new","blank":true})).unwrap();
        let before = core.workspace.clone();
        let mut bad = vec![
            pattern("unrecognised"),
            json!({"type":"solid"}),
            json!({"type":"gradient"}),
        ];
        for (key, value) in [
            ("degree", json!(-1)),
            ("degree", json!(361)),
            ("extra", json!(true)),
            ("stops", json!([])),
            (
                "stops",
                json!(vec![json!({"color":"#000000","position":1}); MAX_STOPS + 1]),
            ),
        ] {
            let mut v = gradient("linear");
            v[key] = value;
            bad.push(v);
        }
        let mut v = gradient("path");
        v["left"] = json!(0.9);
        bad.push(v);
        let mut v = gradient("linear");
        v["stops"][1]["color"] = json!("#abcdef\"/>");
        bad.push(v);
        let mut v = gradient("linear");
        v["stops"][0]["position"] = json!(0.9);
        bad.push(v);
        for v in bad {
            assert!(record(&v).is_err());
            assert!(core
                .dispatch(
                    json!({"op":"formatCells","sheetId":before["sheets"][0]["id"],
                "addresses":["B1"],"style":{"fill":v}})
                )
                .is_err());
            assert_eq!(core.workspace, before);
        }
        assert!(crate::xlsx_styles::validate_format(
            json!({"fill":gradient("linear")}).as_object().unwrap()
        )
        .is_err());
    }
}
