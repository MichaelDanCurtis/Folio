//! Legacy (pre-dynamic-array) formulas from XLSX get Excel 365's automatic
//! `@`, and formulas are written back in the form worksheet parts store
//! (X08.14).
use crate::structure::{excel_formula, legacy_formula};
use crate::workspace::Core;
use serde_json::{json, Value};
use std::io::{Cursor, Read, Write};
use std::path::Path;

fn sheets() -> Vec<String> {
    vec!["Data".to_string(), "Other sheet".to_string()]
}

#[test]
fn legacy_formulas_gain_at_only_where_excel_intersects() {
    let names = sheets();
    let defined = vec![
        ("Rate".to_string(), None, "Data!$A$1".to_string()),
        ("Block".to_string(), None, "Data!$A$1:$A$9".to_string()),
    ];
    let legacy = |f: &str, at: &str| legacy_formula(f, &names, 0, at, &defined);
    // A range where one value is expected: intersected with the row.
    assert_eq!(legacy("=ABS(A1:A3)", "B2"), "=ABS(@A1:A3)");
    assert_eq!(legacy("=A:A*2", "C3"), "=@A:A*2");
    assert_eq!(legacy("=Block*2", "C3"), "=@Block*2");
    // A leading unary plus is kept (found by the Office corpus).
    assert_eq!(legacy("=+F9:H9", "G87"), "=+@F9:H9");
    assert_eq!(legacy("=-F9:H9", "G87"), "=-@F9:H9");
    // Ranges where ranges are expected, single cells, and single-cell names
    // keep their exact text.
    for unchanged in [
        "=SUM(A1:A3)",
        "=B2*C2",
        "=VLOOKUP(A1,'Other sheet'!A:B,2,FALSE)",
        "=Rate*2",
        "=SUMPRODUCT(A1:A3,B1:B3)",
        "=Sales[@Qty]*Sales[@Price]",
        "=SUM(Sales[Amount])",
        "=\"a@b.com\"",
        "=NOT A FORMULA(",
    ] {
        assert_eq!(legacy(unchanged, "D4"), unchanged, "{unchanged}");
    }
}

#[test]
fn formulas_are_written_in_worksheet_form() {
    let names = sheets();
    let stored = |f: &str, at: &str| excel_formula(f, &names, 0, at, &[]);
    // The automatic `@` is implied by legacy semantics: dropped.
    assert_eq!(stored("=ABS(@A1:A3)", "B2"), "ABS(A1:A3)");
    assert_eq!(stored("=@A:A*2", "C3"), "A:A*2");
    // An `@` where legacy semantics would pass the whole range is kept, in
    // the file format's spelling.
    assert_eq!(stored("=SUM(@A1:A3)", "B2"), "SUM(_xlfn.SINGLE(A1:A3))");
    // Newer functions carry the prefix Excel expects in a file.
    assert_eq!(
        stored("=XLOOKUP(1,A1:A3,B1:B3)", "D1"),
        "_xlfn.XLOOKUP(1,A1:A3,B1:B3)"
    );
    assert_eq!(stored("=SUM(A1:A3)", "B2"), "SUM(A1:A3)");
    // Spacing and line breaks are the author's, and Excel keeps them.
    assert_eq!(stored("=SUM(A10,\nA10)", "B2"), "SUM(A10,\nA10)");
    assert_eq!(
        stored("=XLOOKUP(1, A1:A3, B1:B3)", "D1"),
        "_xlfn.XLOOKUP(1,A1:A3,B1:B3)"
    );
    assert_eq!(stored("=Sales[@Qty]*2", "D2"), "Sales[@Qty]*2");
    // Functions Folio added, and function names used as values.
    assert_eq!(
        stored("=GROUPBY(A1:A3,B1:B3,SUM)", "D1"),
        "_xlfn.GROUPBY(A1:A3,B1:B3,_xleta.SUM)"
    );
    assert_eq!(
        stored("=AGGREGATE(9,6,A1:A3)", "D1"),
        "_xlfn.AGGREGATE(9,6,A1:A3)"
    );
    assert_eq!(
        stored("=BYROW(A1:B3,LAMBDA(sum,sum*2))", "D1"),
        "_xlfn.BYROW(A1:B3,_xlfn.LAMBDA(_xlpm.sum,_xlpm.sum*2))"
    );
}

/// `source.xlsx` with extra cells in the Inputs sheet (sheet2.xml).
fn workbook_with_cells(cells: &str) -> std::path::PathBuf {
    let fixture = Path::new(env!("CARGO_MANIFEST_DIR")).join("../test/fixtures/source.xlsx");
    let mut zip = zip::ZipArchive::new(Cursor::new(std::fs::read(fixture).unwrap())).unwrap();
    let mut out = zip::ZipWriter::new(Cursor::new(Vec::new()));
    for i in 0..zip.len() {
        let mut file = zip.by_index(i).unwrap();
        let mut data = Vec::new();
        file.read_to_end(&mut data).unwrap();
        if file.name() == "xl/worksheets/sheet2.xml" {
            let xml = String::from_utf8(data).unwrap();
            let start = xml.find("<sheetData>").unwrap() + "<sheetData>".len();
            let end = xml.find("</sheetData>").unwrap();
            data = format!("{}{cells}{}", &xml[..start], &xml[end..]).into_bytes();
        }
        out.start_file(file.name(), zip::write::SimpleFileOptions::default())
            .unwrap();
        out.write_all(&data).unwrap();
    }
    static NEXT: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
    let n = NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let path = std::env::temp_dir().join(format!("folio-legacy-{}-{n}.xlsx", std::process::id()));
    std::fs::write(&path, out.finish().unwrap().into_inner()).unwrap();
    path
}

fn sheet_xml(path: &Path) -> String {
    let mut zip = zip::ZipArchive::new(Cursor::new(std::fs::read(path).unwrap())).unwrap();
    let mut xml = String::new();
    zip.by_name("xl/worksheets/sheet2.xml")
        .unwrap()
        .read_to_string(&mut xml)
        .unwrap();
    xml
}

#[test]
fn imported_legacy_formulas_calculate_like_excel_and_round_trip() {
    let path = workbook_with_cells(concat!(
        r#"<row r="1"><c r="A1"><v>-1</v></c></row>"#,
        r#"<row r="2"><c r="A2"><v>-2</v></c><c r="B2"><f>ABS(A1:A3)</f><v>2</v></c></row>"#,
        r#"<row r="3"><c r="A3"><v>-3</v></c><c r="C3"><f>A:A*10</f><v>-30</v></c>"#,
        r#"<c r="D3"><f>SUM(A1:A3)</f><v>-6</v></c></row>"#,
        r#"<row r="9"><c r="B9"><f>ABS(A1:A3)</f><v>0</v></c></row>"#,
    ));
    let mut core = Core::new();
    core.dispatch(json!({"op":"importOffice","path":path}))
        .unwrap();
    let inputs = core.workspace["sheets"][1].clone();
    let id = inputs["id"].as_str().unwrap().to_string();
    assert_eq!(inputs["cells"]["B2"], "=ABS(@A1:A3)");
    assert_eq!(inputs["cells"]["C3"], "=@A:A*10");
    assert_eq!(inputs["cells"]["D3"], "=SUM(A1:A3)");
    let snapshot = core.snapshot();
    let value = |a: &str| snapshot["calculated"][&id][a].clone();
    assert_eq!(value("B2"), json!(2.0), "intersects row 2");
    assert_eq!(value("C3"), json!(-30.0), "intersects row 3");
    assert_eq!(value("D3"), json!(-6.0));
    assert_eq!(
        snapshot["formatted"][&id]["B9"]["text"], "#VALUE!",
        "row 9 doesn't meet A1:A3, as in Excel"
    );

    // Unchanged formulas keep their original XML; an edited one is written
    // in worksheet form, and reimports with the same meaning.
    core.dispatch(json!({"op":"cells","cells":[
        {"sheetId":id,"address":"E1","value":"=XLOOKUP(-2,A1:A3,A1:A3)"}
    ]}))
    .unwrap();
    let out = std::env::temp_dir().join(format!("folio-legacy-out-{}.xlsx", std::process::id()));
    core.dispatch(json!({"op":"exportOffice","format":"xlsx","path":out}))
        .unwrap();
    let xml = sheet_xml(&out);
    assert!(xml.contains("<f>ABS(A1:A3)</f>"), "{xml}");
    assert!(xml.contains("<f>A:A*10</f>"));
    assert!(
        xml.contains("<f>_xlfn.XLOOKUP(-2,A1:A3,A1:A3)</f>"),
        "{xml}"
    );
    let mut again = Core::new();
    again
        .dispatch(json!({"op":"importOffice","path":out}))
        .unwrap();
    let reopened: Value = again.workspace["sheets"][1]["cells"].clone();
    assert_eq!(reopened["B2"], "=ABS(@A1:A3)");
    let e1 = again.snapshot()["calculated"][&id]["E1"].clone();
    assert_eq!(e1, json!(-2.0), "reimported XLOOKUP: {}", reopened["E1"]);
    let _ = std::fs::remove_file(path);
    let _ = std::fs::remove_file(out);
}

#[test]
fn range_arguments_keep_their_ranges() {
    let names = sheets();
    // Arguments that take references or pass ranges through, as in legacy
    // Excel: no automatic `@` (found by the Office corpus: WORKDAY holidays).
    for unchanged in [
        "=WORKDAY(C2,6,D2:D5)",
        "=WORKDAY.INTL(A1,5,1,B1:B5)",
        "=NETWORKDAYS(A1,A2,B1:B5)",
        "=SUM(IF(1,A1:A5))",
        "=SUM(CHOOSE(2,A1:A5,B1:B5))",
        "=ISFORMULA(A1:A5)",
        "=FORMULATEXT(A1:A5)",
        "=T(A1:A5)",
        "=T(B2:G2)",
        "=SHEET(A1:A5)",
        "=SHEETS(A1:A5)",
    ] {
        assert_eq!(legacy_formula(unchanged, &names, 0, "H20", &[]), unchanged);
    }
    // Where legacy Excel intersects, the `@` is added: conditions, IFERROR's
    // value, scalar arguments, and a range-valued IF or CHOOSE on its own.
    for (formula, legacy) in [
        ("=IF(A1:A5,1,2)", "=IF(@A1:A5,1,2)"),
        ("=SUM(IFERROR(A1:A5,0))", "=SUM(IFERROR(@A1:A5,0))"),
        ("=NPER(0.1,1,A1:A5)", "=NPER(0.1,1,@A1:A5)"),
        ("=IF(1,A1:A5)", "=@IF(1,A1:A5)"),
        ("=CHOOSE(1,A1:A5,B1:B5)", "=@CHOOSE(1,A1:A5,B1:B5)"),
        // CELL's reference is kept; IronCalc treats CELL as dynamic, so the
        // call gets a harmless `@`, dropped again on export.
        ("=CELL(\"address\",A1:A5)", "=@CELL(\"address\",A1:A5)"),
    ] {
        assert_eq!(legacy_formula(formula, &names, 0, "H20", &[]), legacy);
    }
}

#[test]
fn a_unary_plus_range_intersects_by_column() {
    let mut c = Core::new();
    c.dispatch(json!({"op":"new","blank":true})).unwrap();
    let id = c.workspace["sheets"][0]["id"].as_str().unwrap().to_string();
    c.dispatch(json!({"op":"cells","cells":[
        {"sheetId":id,"address":"F9","value":"1"},
        {"sheetId":id,"address":"G9","value":"2.3456"},
        {"sheetId":id,"address":"H9","value":"3"},
        {"sheetId":id,"address":"G87","value":"=+@F9:H9"}
    ]}))
    .unwrap();
    // Excel's cached value for this corpus cell (FormulaEvalTestData).
    assert_eq!(c.snapshot()["calculated"][&id]["G87"], json!(2.3456));
}

#[test]
fn array_formulas_fill_their_declared_range() {
    let path = workbook_with_cells(concat!(
        r#"<row r="1"><c r="A1"><v>1</v></c><c r="B1"><v>2</v></c>"#,
        r#"<c r="D1"><f t="array" ref="D1:E2">TRANSPOSE(A1:B2)</f><v>1</v></c><c r="E1"><v>3</v></c>"#,
        r#"<c r="G1"><f t="array" ref="G1">SUM(A1:B2*2)</f><v>20</v></c>"#,
        r#"<c r="H1"><f t="array" ref="H1:H2">TRANSPOSE(A1:B2)</f><v>1</v></c></row>"#,
        r#"<row r="2"><c r="A2"><v>3</v></c><c r="B2"><v>4</v></c><c r="D2"><v>2</v></c><c r="E2"><v>4</v></c>"#,
        r#"<c r="H2"><v>2</v></c></row>"#,
    ));
    let mut core = Core::new();
    core.dispatch(json!({"op":"importOffice","path":path}))
        .unwrap();
    let sheet = core.workspace["sheets"][1].clone();
    let id = sheet["id"].as_str().unwrap().to_string();
    assert_eq!(sheet["arrayFormulas"]["D1"], "D1:E2");
    assert_eq!(sheet["cells"]["D1"], "=TRANSPOSE(A1:B2)");
    assert!(sheet["cells"]["E1"].is_null(), "array cells aren't inputs");
    let snapshot = core.snapshot();
    let value = |a: &str| snapshot["calculated"][&id][a].clone();
    for (a, want) in [
        ("D1", 1.0),
        ("E1", 3.0),
        ("D2", 2.0),
        ("E2", 4.0),
        ("G1", 20.0),
        ("H1", 1.0),
        ("H2", 2.0),
    ] {
        assert_eq!(value(a), json!(want), "{a}");
    }
    // Excel's cached values match; recalculation follows the inputs.
    core.dispatch(json!({"op":"cells","cells":[{"sheetId":id,"address":"B1","value":"20"}]}))
        .unwrap();
    assert_eq!(core.snapshot()["calculated"][&id]["D2"], json!(20.0));

    let out = std::env::temp_dir().join(format!("folio-array-out-{}.xlsx", std::process::id()));
    core.dispatch(json!({"op":"exportOffice","format":"xlsx","path":out}))
        .unwrap();
    let xml = sheet_xml(&out);
    assert!(xml.contains(r#"t="array" ref="D1:E2""#), "{xml}");
    let mut again = Core::new();
    again
        .dispatch(json!({"op":"importOffice","path":out}))
        .unwrap();
    assert_eq!(again.workspace["sheets"][1]["arrayFormulas"]["D1"], "D1:E2");
    let _ = std::fs::remove_file(path);
    let _ = std::fs::remove_file(out);
}

#[test]
fn xlookup_returns_the_whole_matching_row() {
    let mut c = Core::new();
    c.dispatch(json!({"op":"new","blank":true})).unwrap();
    let id = c.workspace["sheets"][0]["id"].as_str().unwrap().to_string();
    c.dispatch(json!({"op":"cells","cells":[
        {"sheetId":id,"address":"B5","value":"a"},
        {"sheetId":id,"address":"B6","value":"b"},
        {"sheetId":id,"address":"C5","value":"Ann"},
        {"sheetId":id,"address":"D5","value":"1"},
        {"sheetId":id,"address":"C6","value":"Dianne Pugh"},
        {"sheetId":id,"address":"D6","value":"2"},
        {"sheetId":id,"address":"F1","value":"=XLOOKUP(\"b\",B5:B6,C5:D6)"},
        {"sheetId":id,"address":"D8","value":"=@XLOOKUP(\"a\",B5:B6,C5:D6)"}
    ]}))
    .unwrap();
    let snapshot = c.snapshot();
    let value = |a: &str| snapshot["calculated"][&id][a].clone();
    // Dynamic: the row spills; with @, intersected by column, as in Excel.
    assert_eq!(value("F1"), json!("Dianne Pugh"));
    assert_eq!(value("D8"), json!(1.0));
}

#[test]
fn reference_operators_survive_legacy_import_edit_export_and_recalculation() {
    let path = workbook_with_cells(concat!(
        r#"<row r="1"><c r="A1"><v>2</v></c><c r="B1"><v>3</v></c></row>"#,
        r#"<row r="2"><c r="B2"><v>1</v></c></row>"#,
        r#"<row r="3"><c r="A3"><f>(C2:D3 D3:E4)</f><v>4</v></c><c r="B3"><v>2</v></c><c r="D3"><v>4</v></c></row>"#,
        r#"<row r="4"><c r="A4"><f>RANK(A1,(B1,B2,B3),1)</f><v>2</v></c></row>"#,
        r#"<row r="7"><c r="A7"><f>E:E 11:11</f><v>5</v></c></row>"#,
        r#"<row r="9"><c r="A9" t="e"><f>E:F 11:12</f><v>#VALUE!</v></c></row>"#,
        r#"<row r="11"><c r="E11"><v>5</v></c></row>"#,
    ));
    let mut c = Core::new();
    c.dispatch(json!({"op":"importOffice","path":path}))
        .unwrap();
    let id = c.workspace["sheets"][1]["id"].as_str().unwrap().to_string();
    let input = c.workspace["sheets"][1]["cells"].clone();
    let snapshot = c.snapshot();
    for (at, want) in [
        ("A3", json!(4.0)),
        ("A4", json!(2.0)),
        ("A7", json!(5.0)),
        ("A9", json!("#VALUE!")),
    ] {
        assert_eq!(snapshot["calculated"][&id][at], want, "{at}: {}", input[at]);
    }
    assert_eq!(input["A9"], "=@(E:F 11:12)");
    c.dispatch(json!({"op":"cells","cells":[
        {"sheetId":id,"address":"D3","value":"7"},
        {"sheetId":id,"address":"B2","value":"6"},
        {"sheetId":id,"address":"E11","value":"12"}
    ]}))
    .unwrap();
    let recalculated = c.snapshot();
    for (at, want) in [("A3", 7.0), ("A4", 1.0), ("A7", 12.0)] {
        assert_eq!(recalculated["calculated"][&id][at], want, "{at}");
    }
    let out = path.with_extension("recalculated.xlsx");
    c.dispatch(json!({"op":"exportOffice","format":"xlsx","path":out}))
        .unwrap();
    let xml = sheet_xml(&out);
    assert!(xml.contains("E:F 11:12</f>"), "{xml}");
    assert!(xml.contains("RANK(A1,(B1,B2,B3),1)"));
    let mut reopened = Core::new();
    reopened
        .dispatch(json!({"op":"importOffice","path":out}))
        .unwrap();
    let second = &reopened.workspace["sheets"][1]["id"]
        .as_str()
        .unwrap()
        .to_string();
    let again = reopened.snapshot();
    for at in ["A3", "A4", "A7", "A9"] {
        assert_eq!(
            again["calculated"][second][at], recalculated["calculated"][&id][at],
            "{at}"
        );
    }
    let _ = std::fs::remove_file(path);
    let _ = std::fs::remove_file(out);
}

#[test]
fn reference_operators_copy_move_and_keep_sheet_and_text_boundaries() {
    use crate::structure::{copy_formula, Change, Edit};
    let names = sheets();
    let original = "SUM((A1,'Other sheet'!$B$2,C3),D1:D9 B3:F3)";
    let moved = copy_formula(original, &names, 0, "H2", "I3").unwrap();
    assert_eq!(moved, "SUM((B2,'Other sheet'!$B$2,D4),E2:E10 C4:G4)");
    let rename = Change {
        names: names.clone(),
        sheet: 1,
        edit: Edit::Rename("Sales".to_owned()),
    };
    let renamed=rename.formula("=RANK(A1,('Other sheet'!B1,'Other sheet'!B2))+SUM('Other sheet'!E:E 'Other sheet'!11:11)",0,"H2").unwrap();
    assert_eq!(
        renamed,
        "=RANK(A1,(Sales!B1,Sales!B2))+SUM(Sales!E:E Sales!11:11)"
    );
    assert!(copy_formula("RANK(A1,(A1,3),1)", &names, 0, "H2", "H3").is_err());
    assert_eq!(
        copy_formula(r#"CONCAT("A1 A2","(A1,A2)")"#, &names, 0, "H2", "I3").unwrap(),
        r#"CONCAT("A1 A2","(A1,A2)")"#
    );
    assert_eq!(
        legacy_formula("=SUM(A1:A2 B1:C1)", &names, 0, "E1", &[]),
        "=SUM(A1:A2 B1:C1)"
    );
}

#[test]
fn reference_operators_cross_sheets_empty_intersections_and_unions() {
    let mut c = Core::new();
    let mut workspace = c.workspace.clone();
    workspace["sheets"] = json!([
        {"id":"s","name":"Summary","cells":{
            "A1":"=SUM('My Data'!D:F 'My Data'!11:12)",
            "A2":"='My Data'!E:E 'My Data'!11:11",
            "A3":"=SUM(C1:C2 D3:D4)",
            "A4":"=SUM('My Data'!D:D D1:D4)",
            "A5":"=SUM(('My Data'!D11,'My Data'!E11:E12))",
            "A6":"=SUM('My Data'!D:F 'My Data'!11:12 'My Data'!E11:E12)",
            "A7":"=RANK(4,('My Data'!D11,'My Data'!E11:E12),1)",
            "A8":"=SUM( 2 , 3 )",
            "A9":"=COUNT(('My Data'!D11,'My Data'!E11:E12))"
        }},
        {"id":"d","name":"My Data","cells":{"D11":"4","E11":"5","E12":"6","F12":"7"}}
    ]);
    c.dispatch(json!({"op":"replace","workspace":workspace}))
        .unwrap();
    let s = c.snapshot();
    for (at, want) in [
        ("A1", json!(22.0)),
        ("A2", json!(5.0)),
        ("A3", json!("#NULL!")),
        ("A4", json!("#NULL!")),
        ("A5", json!(15.0)),
        ("A6", json!(11.0)),
        ("A7", json!(1.0)),
        ("A8", json!(5.0)),
        ("A9", json!(3.0)),
    ] {
        assert_eq!(s["calculated"]["s"][at], want, "{at}");
    }
}

#[test]
fn reference_operators_preserve_deleted_references_and_legacy_grouping() {
    use crate::structure::{Change, Edit};
    let names = sheets();
    let change = Change {
        sheet: 1,
        names: names.clone(),
        edit: Edit::Delete,
    };
    let broken = change
        .formula("=SUM(B2:B8 'Other sheet'!B5)", 0, "A1")
        .unwrap();
    assert_eq!(broken, "=SUM(B2:B8 #REF!)");
    let mut c = Core::new();
    let mut ws = c.workspace.clone();
    ws["sheets"] = json!([{"id":"s","name":"Data","cells":{
        "A1":broken,"B5":"42", "A2":"=SUM(#REF! B1:B5)",
        "A3":"=SUM((B5,#REF!))"
    }}]);
    c.dispatch(json!({"op":"replace","workspace":ws})).unwrap();
    let result = c.snapshot();
    for at in ["A1", "A2", "A3"] {
        assert_eq!(result["calculated"]["s"][at], "#REF!", "{at}");
    }
    assert_eq!(
        legacy_formula("=(E:F 11:12)", &names, 0, "A9", &[]),
        "=@(E:F 11:12)"
    );
    assert_eq!(
        legacy_formula(
            "=E:F SelectedRows",
            &names,
            0,
            "A9",
            &[("SelectedRows".into(), None, "Data!$A$11:$G$12".into())]
        ),
        "=@(E:F SelectedRows)"
    );
}

#[test]
fn legacy_sumif_intersects_criteria_and_extends_the_sum_range() {
    // The legacy criterion falls outside the formula's column. The resulting
    // #VALUE! is a valid criterion, matching the third row in the source.
    let names = sheets();
    let original = "=SUMIF(A2:A5,C7:D7,B2)";
    let parsed = legacy_formula(original, &names, 0, "F10", &[]);
    assert_eq!(parsed, "=SUMIF(A2:A5,@C7:D7,B2)");
    assert_eq!(
        excel_formula(&parsed, &names, 0, "F10", &[]),
        &original[1..]
    );
    let mut c = Core::new();
    c.dispatch(json!({"op":"new","blank":true})).unwrap();
    let id = c.workspace["sheets"][0]["id"].as_str().unwrap().to_string();
    let items = [
        ("A2", "1"),
        ("A3", "2"),
        ("A4", "#VALUE!"),
        ("A5", "2"),
        ("B2", "9"),
        ("B3", "7"),
        ("B4", "1.1"),
        ("B5", "5"),
        ("C7", "1"),
        ("D7", "2"),
        ("F10", &parsed),
        ("D10", "=SUMIF(A2:A5,@C7:D7,B2:B3)"),
        ("F11", "=SUMIF(A2:A5,C7:D7,B2)"),
        ("F12", "=SUMIF(A3,2,B3)"),
    ];
    let cells: Vec<_> = items
        .iter()
        .map(|(a, v)| json!({"sheetId":id,"address":a,"value":v}))
        .collect();
    c.dispatch(json!({"op":"cells","cells":cells})).unwrap();
    let snap = c.snapshot();
    let values = &snap["calculated"][&id];
    for (a, v) in [
        ("F10", 1.1),
        ("D10", 12.0),
        ("F11", 9.0),
        ("G11", 12.0),
        ("F12", 7.0),
    ] {
        assert_eq!(values[a], json!(v), "{a}: {values}");
    }
    assert!(values.get("G10").is_none());
}

#[test]
fn lookup_prefers_a_real_exact_match_before_an_approximation() {
    let mut c = Core::new();
    c.dispatch(json!({"op":"new","blank":true})).unwrap();
    let id = c.workspace["sheets"][0]["id"].as_str().unwrap().to_string();
    let items = [
        (
            "A1",
            r#"=LOOKUP("double",{"DOUBLE","BLANK","STRING","REF","AREA"},{1,2,3,4,5})"#,
        ),
        ("A2", "=LOOKUP(2,{1,2,2,2,3},{2,4,6,8,10})"),
        ("A3", "=LOOKUP(2.5,{1,2,2,2,3},{2,4,6,8,10})"),
        ("A4", "=LOOKUP(0,{1,2,3})"),
        ("A5", r#"=LOOKUP("a",{"A","X","Y";12,13,14})"#),
        ("A6", r#"=LOOKUP("b",{"B",42;"A",9;"D",15})"#),
    ];
    let cells: Vec<_> = items
        .iter()
        .map(|(a, v)| json!({"sheetId":id,"address":a,"value":v}))
        .collect();
    c.dispatch(json!({"op":"cells","cells":cells})).unwrap();
    let snap = c.snapshot();
    let values = &snap["calculated"][&id];
    for (a, v) in [
        ("A1", 1.0),
        ("A2", 8.0),
        ("A3", 8.0),
        ("A5", 12.0),
        ("A6", 42.0),
    ] {
        assert_eq!(values[a], json!(v), "{a}: {values}");
    }
    assert_eq!(values["A4"], "#N/A");
}
