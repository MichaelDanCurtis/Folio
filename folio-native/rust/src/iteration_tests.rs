//! Desktop calculation settings use a retained workbook package, including
//! for workbooks created in Folio. All files here are isolated test copies.
use crate::{
    office::{parse, Package},
    workspace::Core,
};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

fn sample() -> Core {
    let mut c = Core::new();
    c.dispatch(json!({"op":"new","blank":true})).unwrap();
    c.dispatch(json!({"op":"cells","cells":[
        {"sheetId":"sheet-1","address":"A1","value":"=(A1+B1)/2"},
        {"sheetId":"sheet-1","address":"B1","value":"8"},
        {"sheetId":"sheet-1","address":"C1","value":"=IFERROR(A1*3,-5)"}
    ]}))
    .unwrap();
    c
}
fn edit(c: &mut Core, on: bool, n: u32, d: f64) -> Value {
    let s = c.snapshot();
    json!({"op":"setIteration","enabled":on,"maxSteps":n,"maxChange":d,
        "baseRevision":s["workspace"]["revision"],"baseEpoch":s["epoch"],
        "workspaceId":s["workspace"]["id"]})
}

fn temp(ext: &str) -> PathBuf {
    static N: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
    let n = N.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    std::env::temp_dir().join(format!("folio-iteration-{}-{n}.{ext}", std::process::id()))
}

#[test]
fn changing_iteration_recalculates_and_has_a_single_history_entry() {
    let mut c = sample();
    let before = c.snapshot();
    assert_eq!(before["iteration"]["first"]["address"], "A1");
    assert_eq!(before["calculated"]["sheet-1"]["A1"], "#CIRC!");
    let request = edit(&mut c, true, 3, 0.001);
    let changed = c.dispatch(request.clone()).unwrap();
    assert_eq!(changed["calculated"]["sheet-1"]["A1"], 7.0);
    assert_eq!(changed["calculated"]["sheet-1"]["C1"], 21.0);
    assert_eq!(changed["iteration"]["solved"], 1);
    assert_eq!(changed["iteration"]["steps"], 3);
    assert_eq!(changed["iteration"]["hitLimit"], true);
    assert_ne!(changed["fileStates"]["xlsx"], before["fileStates"]["xlsx"]);
    assert_eq!(changed["fileStates"]["docx"], before["fileStates"]["docx"]);
    assert!(c.dispatch(request).is_err());
    let undone = c.dispatch(json!({"op":"undo"})).unwrap();
    assert_eq!(undone["iteration"], before["iteration"]);
    assert_eq!(undone["fileStates"]["xlsx"], before["fileStates"]["xlsx"]);
    assert_eq!(undone["calculated"]["sheet-1"]["C1"], -5.0);
    let redone = c.dispatch(json!({"op":"redo"})).unwrap();
    assert_eq!(redone["iteration"], changed["iteration"]);
    assert_eq!(redone["calculated"]["sheet-1"]["C1"], 21.0);
    let request = edit(&mut c, false, 3, 0.001);
    let off = c.dispatch(request).unwrap();
    assert_eq!(off["calculated"]["sheet-1"]["A1"], "#CIRC!");
    assert_eq!(off["iteration"]["settings"]["maxSteps"], 3);
    assert_eq!(off["iteration"]["settings"]["enabled"], false);
}

#[test]
fn iteration_round_trip_keeps_preferences_and_cached_values() {
    let mut c = sample();
    let req = edit(&mut c, true, 100, 0.0000001);
    let result = c.dispatch(req).unwrap();
    let value = result["calculated"]["sheet-1"]["A1"].as_f64().unwrap();
    assert!((8.0 - value).abs() < 1e-7);
    for ext in ["xlsx", "folio"] {
        let path = temp(ext);
        let is_xlsx = ext == "xlsx";
        if is_xlsx {
            c.dispatch(json!({"op":"exportOffice","format":"xlsx","path":path}))
                .unwrap();
            let pkg = Package::read(path.to_str().unwrap()).unwrap();
            let doc = parse(pkg.text("xl/workbook.xml").unwrap()).unwrap();
            let props = doc
                .descendants()
                .find(|n| n.tag_name().name() == "calcPr")
                .unwrap();
            assert_eq!(props.attribute("iterate"), Some("1"));
            assert_eq!(props.attribute("iterateCount"), Some("100"));
            assert_eq!(
                props
                    .attribute("iterateDelta")
                    .unwrap()
                    .parse::<f64>()
                    .unwrap(),
                1e-7
            );
        } else {
            c.dispatch(json!({"op":"save","path":path})).unwrap();
        }
        let mut restored = Core::new();
        let state = restored
            .dispatch(json!({"op":if is_xlsx {"importOffice"}else{"load"},"path":path}))
            .unwrap();
        std::fs::remove_file(path).unwrap();
        let sheet = &state["workspace"]["sheets"][0];
        let id = sheet["id"].as_str().unwrap();
        assert_eq!(
            state["iteration"]["settings"],
            result["iteration"]["settings"]
        );
        assert_eq!(state["iteration"]["hitLimit"], false);
        assert_eq!(state["calculated"][id]["A1"], value);
        if is_xlsx {
            assert!((sheet["cached"]["A1"].as_f64().unwrap() - value).abs() < 1e-10);
        }
        let out = restored
            .dispatch(json!({"op":"cells","cells":[{"sheetId":id,"address":"B1","value":"13"}]}))
            .unwrap();
        assert!((out["calculated"][id]["A1"].as_f64().unwrap() - 13.0).abs() < 1e-7);
    }
}

#[test]
fn malformed_inputs_cannot_enable_iteration_or_mutate_the_open_workbook() {
    let mut c = sample();
    let before = c.snapshot();
    for (key, value) in [
        ("maxSteps", json!(0)),
        ("maxSteps", json!(32768)),
        ("maxSteps", json!(3.5)),
        ("maxChange", json!(-0.1)),
        ("maxChange", Value::Null),
        ("enabled", json!(1)),
        ("workspaceId", json!("another")),
    ] {
        let mut request = edit(&mut c, true, 100, 0.01);
        request[key] = value;
        assert!(c.dispatch(request).is_err());
        assert_eq!(before, c.snapshot());
    }
    let mut stale = edit(&mut c, true, 100, 0.01);
    stale["baseEpoch"] = json!(0);
    assert!(c.dispatch(stale.clone()).is_err());
    assert!(c
        .dispatch(json!({"op":"prepareLayoutEdit","edit":stale}))
        .is_err());
    assert_eq!(c.snapshot(), before);
    let path = temp("xlsx");
    c.dispatch(json!({"op":"exportOffice","format":"xlsx","path":path}))
        .unwrap();
    let mut pkg = Package::read(path.to_str().unwrap()).unwrap();
    let xml = pkg.text("xl/workbook.xml").unwrap().replace(
        "<calcPr ",
        r#"<calcPr iterate="1" iterateCount="999999" calcMode="manual" "#,
    );
    pkg.set("xl/workbook.xml", xml);
    std::fs::write(&path, pkg.bytes().unwrap()).unwrap();
    let state = c
        .dispatch(json!({"op":"importOffice","path":path}))
        .unwrap();
    let id = state["workspace"]["sheets"][0]["id"].as_str().unwrap();
    assert_eq!(state["iteration"]["settings"]["invalid"], true);
    assert_eq!(state["calculated"][id]["A1"], "#CIRC!");
    let req = edit(&mut c, true, 4, 0.0);
    c.dispatch(req).unwrap();
    let output = temp("xlsx");
    c.dispatch(json!({"op":"exportOffice","format":"xlsx","path":output}))
        .unwrap();
    let pkg = Package::read(output.to_str().unwrap()).unwrap();
    let xml = pkg.text("xl/workbook.xml").unwrap();
    assert!(xml.contains(r#"calcMode="manual""#));
    assert!(xml.contains(r#"iterateCount="4""#));
    std::fs::remove_file(path).unwrap();
    std::fs::remove_file(output).unwrap();
}

#[test]
#[ignore = "requires the pinned Apache POI Office corpus"]
fn iteration_excel_57535_uses_settings_and_reopens_edited_values() {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../build/office-corpus/57535.xlsx");
    let bytes = std::fs::read(&path).unwrap();
    let mut c = Core::new();
    let s = c
        .dispatch(json!({"op":"importOffice","path":path}))
        .unwrap();
    assert_eq!(
        s["iteration"]["settings"],
        json!({"enabled":true,"maxSteps":100,"maxChange":0.001})
    );
    assert_eq!(s["iteration"]["solved"], 2, "{}", s["iteration"]);
    assert_eq!(s["iteration"]["hitLimit"], false);
    let sheet = &s["workspace"]["sheets"][0];
    let id = sheet["id"].as_str().unwrap();
    for at in ["E5", "E6"] {
        let a = s["calculated"][id][at].as_f64().unwrap();
        let b = sheet["cached"][at].as_f64().unwrap();
        assert!((a - b).abs() < 0.001, "{a} vs {b}");
    }
    let state = c
        .dispatch(json!({"op":"cells","cells":[{"sheetId":id,"address":"D4","value":"8"}]}))
        .unwrap();
    assert!((state["calculated"][id]["E5"].as_f64().unwrap() - 2.0).abs() < 0.001);
    let copy = temp("xlsx");
    c.dispatch(json!({"op":"exportOffice","format":"xlsx","path":copy}))
        .unwrap();
    let again = Core::new()
        .dispatch(json!({"op":"importOffice","path":copy}))
        .unwrap();
    for (at, expected) in [("E5", 2.0), ("E6", 11.0)] {
        let s = &again["workspace"]["sheets"][0];
        assert!((s["cached"][at].as_f64().unwrap() - expected).abs() < 0.001);
        assert!(
            (again["calculated"][s["id"].as_str().unwrap()][at]
                .as_f64()
                .unwrap()
                - expected)
                .abs()
                < 0.001
        );
    }
    assert_eq!(std::fs::read(path).unwrap(), bytes);
    std::fs::remove_file(copy).unwrap();
}
