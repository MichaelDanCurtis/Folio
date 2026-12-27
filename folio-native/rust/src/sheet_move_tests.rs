use crate::{office::Package, workspace::Core};
use serde_json::{json, Value};

fn initial() -> Core {
    let mut c = Core::new();
    c.dispatch(json!({"op":"new","blank":true})).unwrap();
    let mut w = c.workspace.clone();
    w["sheets"] = json!([
        {"id":"s","name":"Budget","cells":{
        "A1":"2","A2":"5","B1":"=A1+$A1+A$1+$A$1+D1+LEN(\"A1\")","B2":"=SUM($A$1:A2)",
        "D1":"10","E1":"=A1+B1","E2":"=SUM($A$1:B$2)","E3":"=SUM(A1:A5)",
        "E4":"=IF(A1>0,\"A1, \"\"B2\"\" 😄\", \"C3\")","H8":"kept"},
        "cellStyles":{"A1":{"bold":true,"numFmt":"0.000"},"B1":{"italic":true}},
        "cellWatches":{"B2":true}},
        {"id":"t","name":"O'Neill","cells":{"A1":"999","F1":"=Budget!$A1+Budget!B2","G4":"replace"}},
        {"id":"other","name":"Report","cells":{"C1":"=SUM(Budget!A1:A2)","C2":"='O''Neill'!A1+Budget!A2"}}
    ]);
    c.dispatch(json!({"op":"replace","workspace":w})).unwrap();
    c
}
fn cut(c: &mut Core, range: &str) -> Value {
    let w = c.workspace.clone();
    let result = c
        .dispatch(json!({"op":"cutCells","sheetId":"s","range":range,
        "baseRevision":w["revision"],"workspaceId":w["id"]}))
        .unwrap();
    assert_eq!(c.workspace, w);
    result
}
fn paste(c: &Core, copy: &Value, target: &str, range: &str) -> Value {
    json!({"op":"pasteCells","move":true,"sheetId":target,"range":range,"token":copy["token"],
        "baseRevision":c.workspace["revision"],"workspaceId":c.workspace["id"]})
}
fn path(name: &str) -> std::path::PathBuf {
    let root = std::env::temp_dir().join("folio-cell-move");
    std::fs::create_dir_all(&root).unwrap();
    root.join(name)
}
fn export(c: &mut Core, name: &str) -> Value {
    let file = path(name);
    c.dispatch(json!({"op":"exportOffice","format":"xlsx","path":file}))
        .unwrap();
    crate::xlsx::import(&Package::read(file.to_str().unwrap()).unwrap())
        .unwrap()
        .0
}
fn link(c: &mut Core, range: &str) {
    c.dispatch(json!({"op":"document","document":{"type":"doc","content":[
        {"type":"workbookBlock","attrs":{"sheetId":"s","range":range,"title":"Costs","mode":"table"}}
    ]}})).unwrap();
}
fn annotate(c: &mut Core) {
    for (kind, a) in [("note", "A1"), ("comment", "B2")] {
        c.dispatch(json!({"op":"sheetReview","sheetId":"s","workspaceId":c.workspace["id"],
            "baseRevision":c.workspace["revision"],"action":"add","kind":kind,"address":a,"author":"QA","text":a})).unwrap();
    }
}
#[test]
fn move_across_sheets_follows_all_links_and_caches_in_one_undo() {
    let mut c = initial();
    link(&mut c, "A1:B2");
    annotate(&mut c);
    let before = c.workspace.clone();
    let source = cut(&mut c, "A1:B2");
    let request = paste(&c, &source, "t", "C3");
    let mut preview = request.clone();
    preview["op"] = json!("previewMove");
    let plan = c.dispatch(preview).unwrap();
    assert_eq!(plan["replaceCount"], 0);
    assert_eq!(plan["range"], "C3:D4");
    assert_eq!(c.workspace, before);
    let result = c.dispatch(request.clone()).unwrap();
    assert_eq!(
        c.workspace["revision"],
        before["revision"].as_u64().unwrap() + 1
    );
    let w = c.workspace.clone();
    let s = &w["sheets"];
    let t = &s[1]["cells"];
    assert!(s[0]["cells"]["A1"].is_null());
    assert_eq!(s[0]["cells"]["E1"], "='O''Neill'!C3+'O''Neill'!D3");
    assert_eq!(s[0]["cells"]["E2"], "=SUM('O''Neill'!$C$3:D$4)");
    assert_eq!(s[0]["cells"]["E3"], "=SUM(A1:A5)");
    assert_eq!(
        s[0]["cells"]["E4"],
        "=IF('O''Neill'!C3>0,\"A1, \"\"B2\"\" 😄\", \"C3\")"
    );
    assert_eq!(t["C3"], "2");
    assert_eq!(t["D3"], "=C3+$C3+C$3+$C$3+'Budget'!D1+LEN(\"A1\")");
    assert_eq!(t["D4"], "=SUM($C$3:C4)");
    assert_eq!(s[1]["cellStyles"]["C3"]["bold"], true);
    assert_eq!(s[1]["cellStyles"]["D3"]["italic"], true);
    assert_eq!(s[1]["cellWatches"]["D4"], true);
    assert!(s[0]["cellWatches"]["B2"].is_null());
    for (a, b) in [("A1", "C3"), ("B2", "D4")] {
        assert_eq!(
            s[1]["cellReviews"][b],
            before["sheets"][0]["cellReviews"][a]
        );
        assert!(s[0]["cellReviews"][a].is_null());
    }
    let attrs = &w["document"]["content"][0]["attrs"];
    assert_eq!(attrs["sheetId"], "t");
    assert_eq!(attrs["range"], "C3:D4");
    assert_eq!(attrs["title"], "Costs");
    for (id, cell, expected) in [
        ("t", "D3", 20.),
        ("t", "F1", 9.),
        ("s", "E1", 22.),
        ("s", "E2", 34.),
        ("other", "C1", 7.),
        ("other", "C2", 1004.),
    ] {
        assert_eq!(result["calculated"][id][cell], expected, "{id}!{cell}");
    }
    let saved = export(&mut c, "linked.xlsx");
    assert_eq!(saved[0]["cached"]["E1"], 22.);
    assert_eq!(saved[1]["cached"]["D3"], 20.);
    assert_eq!(saved[2]["cached"]["C1"], 7.);
    assert_eq!(saved[1]["cellReviews"]["D4"]["messages"][0]["text"], "B2");
    assert_eq!(saved[1]["cellReviews"]["C3"]["messages"][0]["text"], "A1");
    assert_eq!(saved[1]["cellWatches"]["D4"], true);
    assert!(saved[0]["cellReviews"]["A1"].is_null());
    let file = path("linked.folio");
    c.dispatch(json!({"op":"save","path":file})).unwrap();
    let mut fresh = Core::new();
    fresh.dispatch(json!({"op":"load","path":file})).unwrap();
    assert_eq!(fresh.workspace["document"], w["document"]);
    let changed = fresh
        .dispatch(json!({"op":"cells","cells":[{"sheetId":"t","address":"C3","value":"10"}]}))
        .unwrap();
    assert_eq!(changed["calculated"]["s"]["E1"], 62.);
    assert_eq!(changed["calculated"]["other"]["C1"], 15.);
    c.dispatch(json!({"op":"undo"})).unwrap();
    assert_eq!(c.workspace["sheets"], before["sheets"]);
    assert_eq!(c.workspace["document"], before["document"]);
    c.dispatch(json!({"op":"redo"})).unwrap();
    assert_eq!(c.workspace["sheets"], w["sheets"]);
    assert_eq!(c.workspace["document"], w["document"]);
    assert!(c.dispatch(paste(&c, &source, "t", "C6")).is_err());
}

#[test]
fn overlapping_move_reads_original_and_prompts_only_outside_the_source() {
    let mut c = initial();
    let source = cut(&mut c, "A1:B2");
    let mut request = paste(&c, &source, "s", "B2:C3");
    request["op"] = json!("previewMove");
    assert_eq!(c.dispatch(request.clone()).unwrap()["replaceCount"], 0);
    request["op"] = json!("pasteCells");
    let result = c.dispatch(request).unwrap();
    let cells = &c.workspace["sheets"][0]["cells"];
    assert_eq!(cells["B2"], "2");
    assert_eq!(cells["B3"], "5");
    assert_eq!(cells["C2"], "=B2+$B2+B$2+$B$2+D1+LEN(\"A1\")");
    assert_eq!(cells["C3"], "=SUM($B$2:B3)");
    assert_eq!(cells["E1"], "=B2+C2");
    assert_eq!(cells["E3"], "=SUM(A1:A5)");
    assert_eq!(result["calculated"]["s"]["E2"], 34.);
    let saved = export(&mut c, "overlap.xlsx");
    assert!(saved[0]["cells"]["A1"].is_null());
    assert_eq!(saved[0]["cached"]["C3"], 7.);
    assert_eq!(saved[0]["cellStyles"]["B2"]["bold"], true);
    let source = cut(&mut c, "B2:C3");
    let mut request = paste(&c, &source, "t", "F3");
    let before = c.workspace.clone();
    request["op"] = json!("previewMove");
    assert_eq!(c.dispatch(request.clone()).unwrap()["replaceCount"], 1);
    request["op"] = json!("pasteCells");
    assert!(c
        .dispatch(request.clone())
        .unwrap_err()
        .contains("replacing"));
    assert_eq!(c.workspace, before);
    request["replace"] = json!(true);
    c.dispatch(request).unwrap();
    assert_eq!(c.workspace["sheets"][1]["cells"]["G4"], "=SUM($F$3:F4)");
}

#[test]
fn stale_special_mismatched_canceled_and_partial_link_moves_leave_both_ends_intact() {
    let mut c = initial();
    link(&mut c, "A1:B3");
    let copy = cut(&mut c, "A1:B2");
    let before = c.workspace.clone();
    for (key, bad) in [
        ("workspaceId", json!("wrong")),
        ("baseRevision", json!(-1)),
        ("token", json!("old")),
        ("mode", json!("values")),
        ("skipBlanks", json!(true)),
        ("transpose", json!(true)),
        ("range", json!("A1:D4")),
        ("range", json!("XFD1048576")),
        ("move", json!(false)),
    ] {
        let mut r = paste(&c, &copy, "t", "C3");
        r[key] = bad;
        assert!(c.dispatch(r).is_err(), "{key}");
        assert_eq!(before, c.workspace);
    }
    assert!(c
        .dispatch(paste(&c, &copy, "t", "C3"))
        .unwrap_err()
        .contains("split"));
    assert_eq!(before, c.workspace);
    c.dispatch(json!({"op":"cancelCut","token":copy["token"]}))
        .unwrap();
    assert!(c
        .dispatch(paste(&c, &copy, "t", "C3"))
        .unwrap_err()
        .contains("current"));
    let copy = cut(&mut c, "D1");
    let request = paste(&c, &copy, "s", "H5");
    c.dispatch(json!({"op":"cells","cells":[{"sheetId":"s","address":"D1","value":"45"}]}))
        .unwrap();
    assert!(c.dispatch(request).is_err());
    assert!(c.dispatch(paste(&c, &copy, "s", "H5")).is_err());
    assert_eq!(c.workspace["sheets"][0]["cells"]["D1"], "45");
    assert!(c.workspace["sheets"][0]["cells"]["H5"].is_null());
}

#[test]
fn local_name_ownership_and_workbook_targets_survive_cut_and_fresh_import() {
    let mut c = initial();
    for (sheet, expr) in [
        (json!("s"), "=$A$1"),
        (json!("t"), "=$A$1"),
        (Value::Null, "=Budget!$A$2"),
    ] {
        c.dispatch(json!({"op":"nameManager","action":"add","name":if sheet.is_null(){"OtherCost"}else{"Rate"},
            "sheetId":sheet,"activeSheetId":if sheet=="t"{"t"}else{"s"},"refersTo":expr})).unwrap();
    }
    c.dispatch(json!({"op":"cells","cells":[
        {"sheetId":"s","address":"B1","value":"=Rate+OtherCost"},
        {"sheetId":"s","address":"H1","value":"=Rate"},
        {"sheetId":"t","address":"H1","value":"=Rate"}
    ]}))
    .unwrap();
    let copy = cut(&mut c, "A1:B2");
    let result = c.dispatch(paste(&c, &copy, "t", "B6")).unwrap();
    assert_eq!(result["calculated"]["s"]["H1"], 2.);
    assert_eq!(result["calculated"]["t"]["H1"], 999.);
    assert_eq!(result["calculated"]["t"]["C6"], 7.);
    let cells = &c.workspace["sheets"][1]["cells"];
    assert_eq!(cells["C6"], "='Budget'!Rate+OtherCost");
    let saved = export(&mut c, "names.xlsx");
    assert_eq!(saved[1]["cached"]["C6"], 7.);
    let mut reopened = Core::new();
    reopened
        .dispatch(json!({"op":"importOffice","path":path("names.xlsx")}))
        .unwrap();
    let id = reopened.workspace["sheets"][1]["id"].clone();
    let result = reopened
        .dispatch(json!({"op":"cells","cells":[{"sheetId":id,"address":"B6","value":"43"}]}))
        .unwrap();
    assert_eq!(result["calculated"][id.as_str().unwrap()]["C6"], 48.);
}

fn imported(
    c: &mut Core,
    source: &str,
    range: &str,
    target: usize,
    to: &str,
) -> Result<Value, String> {
    let first = c.workspace["sheets"][0]["id"].clone();
    let data = c.dispatch(json!({"op":"cutCells","range":range,"sheetId":first}))?;
    let other = c.workspace["sheets"][target]["id"]
        .as_str()
        .unwrap()
        .to_owned();
    let result = c.dispatch(paste(c, &data, &other, to))?;
    export(c, source);
    Ok(result)
}

#[test]
fn cuts_preserve_shared_strings_rich_runs_and_literal_numbers() {
    let mut c = Core::new();
    c.dispatch(json!({"op":"importOffice","path":concat!(env!("CARGO_MANIFEST_DIR"),"/../test/fixtures/rich-text.xlsx")})).unwrap();
    let before = c.workspace.clone();
    imported(&mut c, "runs.xlsx", "C2:D3", 0, "F18").unwrap();
    imported(&mut c, "runs-shared.xlsx", "S2:T2", 0, "I19").unwrap();
    let mut reopened = Core::new();
    reopened
        .dispatch(json!({"op":"importOffice","path":path("runs-shared.xlsx")}))
        .unwrap();
    for (a, b) in [
        ("C2", "F18"),
        ("D2", "G18"),
        ("C3", "F19"),
        ("S2", "I19"),
        ("T2", "J19"),
    ] {
        let s = &reopened.workspace["sheets"][0];
        assert!(s["cells"][a].is_null());
        assert_eq!(s["cells"][b], before["sheets"][0]["cells"][a]);
        assert_eq!(
            s["cellStyles"][b]["_richText"],
            before["sheets"][0]["cellStyles"][a]["_richText"]
        );
    }
}

#[test]
fn merged_protected_validation_spilled_and_chart_sources_are_atomic() {
    let mut base = initial();
    let first = export(&mut base, "guard-base.xlsx");
    let s = first[0]["officePath"].as_str().unwrap();
    let t = first[1]["officePath"].as_str().unwrap();
    let other = first[2]["officePath"].as_str().unwrap();
    for (i,(sheet,xml,expected)) in [
        (s,r#"<mergeCells count="1"><mergeCell ref="A1:B1"/></mergeCells>"#,"merged"),
        (s,r#"<sheetProtection sheet="1"/>"#,"protected"),
        (t,r#"<sheetProtection sheet="1"/>"#,"protected"),
        (other,r#"<sheetProtection sheet="1"/>"#,"protected"),
        (t,r#"<dataValidations count="1"><dataValidation type="whole" sqref="C3"><formula1>0</formula1></dataValidation></dataValidations>"#,"validation"),
        (s,r#"<conditionalFormatting sqref="A1:B2"><cfRule type="expression" priority="1"><formula>A1&gt;0</formula></cfRule></conditionalFormatting>"#,"conditional"),
        (s,r#"<dataValidations count="1"><dataValidation type="whole" sqref="F3"><formula1>$A$1</formula1></dataValidation></dataValidations>"#,"rule"),
        (s,r#"<hyperlinks><hyperlink location="Budget!A1" ref="H8"/></hyperlinks>"#,"hyperlink"),
        ("chart","", "chart"),
    ].iter().enumerate(){
        let mut pkg=Package::read(path("guard-base.xlsx").to_str().unwrap()).unwrap();
        if *sheet=="chart" {
            pkg.set("xl/charts/chart1.xml",r#"<c:chart xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart"><c:f>Budget!$A$1:$A$2</c:f></c:chart>"#.into());
        } else {
            let source=pkg.text(sheet).unwrap().replace("</worksheet>",&format!("{xml}</worksheet>"));
            pkg.set(sheet,source);
        }
        let file=path(&format!("guard-{i}.xlsx"));
        std::fs::write(&file,pkg.bytes().unwrap()).unwrap();
        let mut c=Core::new();
        c.dispatch(json!({"op":"importOffice","path":file})).unwrap();
        let before=c.workspace.clone();
        let error=imported(&mut c,"must-not-write.xlsx","A1:B2",1,"C3").unwrap_err();
        assert!(error.to_lowercase().contains(expected),"{i} {error}");
        assert_eq!(before,c.workspace);
    }
    base.dispatch(
        json!({"op":"cells","cells":[{"sheetId":"s","address":"H1","value":"=SEQUENCE(2,2)"}]}),
    )
    .unwrap();
    let before = base.workspace.clone();
    for (a, b) in [("I2", "G6"), ("A1:B2", "G2")] {
        assert!(imported(&mut base, "must-not-write.xlsx", a, 0, b)
            .unwrap_err()
            .contains("array"));
        assert_eq!(base.workspace, before);
    }
}

#[test]
fn move_handles_quoted_mixed_ranges_whole_axes_functions_and_utf8_without_reformatting() {
    let mut c = initial();
    let expressions = [
        (
            r#"=IF(A1=2,"é""A1🙂",B2)"#,
            r#"=IF('O''Neill'!D4=2,"é""A1🙂",'O''Neill'!E5)"#,
        ),
        (
            "=SUM( A1:$A$2 ,$B1:B$2 )",
            "=SUM( 'O''Neill'!D4:$D$5 ,'O''Neill'!$E4:E$5 )",
        ),
        ("=SUM(A:A) + SUM(1:2)", "=SUM(A:A) + SUM(1:2)"),
        ("=LOG10(A1)", "=LOG10('O''Neill'!D4)"),
        ("=IFERROR(1/0,A2)", "=IFERROR(1/0,'O''Neill'!D5)"),
        ("=Budget!$B$2+budget!A2", "='O''Neill'!$E$5+'O''Neill'!D5"),
        ("=SUM(\n A1:A2\n)", "=SUM(\n 'O''Neill'!D4:D5\n)"),
        (r#"=INDIRECT("A1")"#, r#"=INDIRECT("A1")"#),
    ];
    let edits = expressions
        .iter()
        .enumerate()
        .map(|(i, (expr, _))| json!({"sheetId":"s","address":format!("G{}",i+1),"value":expr}))
        .collect::<Vec<_>>();
    c.dispatch(json!({"op":"cells","cells":edits})).unwrap();
    let snapshot = cut(&mut c, "A1:B2");
    let mut edit = paste(&c, &snapshot, "t", "D4");
    edit["replace"] = json!(true);
    c.dispatch(edit).unwrap();
    for (i, (expr, expected)) in expressions.iter().enumerate() {
        assert_eq!(
            c.workspace["sheets"][0]["cells"][format!("G{}", i + 1)],
            *expected,
            "{expr}"
        );
    }
}

#[test]
fn same_id_reload_does_not_reactivate_old_cut_or_pending_layout() {
    let mut c = initial();
    let file = path("replay.folio");
    c.dispatch(json!({"op":"save","path":file})).unwrap();
    let snapshot = cut(&mut c, "A1:B2");
    let req = paste(&c, &snapshot, "t", "C3");
    let staged = c
        .dispatch(json!({"op":"prepareLayoutEdit","edit":req}))
        .unwrap();
    c.dispatch(json!({"op":"load","path":file})).unwrap();
    let before = c.workspace.clone();
    assert!(c
        .dispatch(json!({"op":"commitLayoutEdit","token":staged["layoutToken"],"sizes":{}}))
        .is_err());
    assert!(c.dispatch(paste(&c, &snapshot, "t", "C3")).is_err());
    assert_eq!(before, c.workspace);
}

#[test]
#[ignore = "requires the pinned Apache POI Office corpus"]
fn move_excel_created_ranges_and_reopen_from_disk() {
    for (name, range, dest, expected) in [
        ("SimpleWithComments", "A1:B3", "D6", None),
        ("NewlineInFormulas", "B1:B2", "D6", Some(("B3", 3.))),
        ("sample", "B1:B9", "D6", Some(("B10", 4995.))),
    ] {
        let file = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../build/office-corpus")
            .join(format!("{name}.xlsx"));
        let original = std::fs::read(&file).unwrap();
        let mut c = Core::new();
        c.dispatch(json!({"op":"importOffice","path":file}))
            .unwrap();
        let source = c.workspace["sheets"][0].clone();
        let out = format!("moved-{name}.xlsx");
        let moved = imported(&mut c, &out, range, 2, dest).unwrap();
        let mut reopened = Core::new();
        let saved = reopened
            .dispatch(json!({"op":"importOffice","path":path(&out)}))
            .unwrap();
        let after = &reopened.workspace["sheets"];
        assert_eq!(
            after[2]["cells"]["D6"],
            source["cells"][range.split(':').next().unwrap()]
        );
        if let Some((a, value)) = expected {
            assert_eq!(
                moved["calculated"][source["id"].as_str().unwrap()][a],
                value,
                "{name}"
            );
            assert_eq!(
                saved["calculated"][after[0]["id"].as_str().unwrap()][a],
                value
            );
            assert_eq!(after[0]["cached"][a], value);
        } else {
            for (a, b) in [("B1", "E6"), ("B2", "E7"), ("B3", "E8")] {
                assert_eq!(
                    source["cellReviews"][a]["messages"][0]["text"],
                    after[2]["cellReviews"][b]["messages"][0]["text"]
                );
                assert!(after[0]["cellReviews"][a].is_null());
            }
        }
        assert_eq!(original, std::fs::read(&file).unwrap());
    }
}

#[test]
fn blank_destination_feeding_a_report_requires_confirmation() {
    let mut c = initial();
    link(&mut c, "G10:H12");
    let snapshot = cut(&mut c, "A1:B2");
    let w = c.workspace.clone();
    let mut request = paste(&c, &snapshot, "s", "F9");
    request["op"] = json!("previewMove");
    let plan = c.dispatch(request.clone()).unwrap();
    assert_eq!(plan["linkedCount"], 1);
    assert_eq!(plan["replaceCount"], 0);
    request["op"] = json!("pasteCells");
    assert!(c
        .dispatch(request.clone())
        .unwrap_err()
        .contains("linked report"));
    assert_eq!(c.workspace, w);
    request["replace"] = json!(true);
    let result = c.dispatch(request).unwrap();
    assert_eq!(result["calculated"]["s"]["G10"], 7.);
    assert_eq!(c.workspace["document"], w["document"]);
    c.dispatch(json!({"op":"undo"})).unwrap();
    assert_eq!(c.workspace["sheets"], w["sheets"]);
}

#[test]
fn moving_a_function_that_also_has_a_local_name_only_qualifies_the_name() {
    let mut c = initial();
    c.dispatch(json!({"op":"nameManager","action":"add","name":"Rate",
        "sheetId":"s","activeSheetId":"s","refersTo":"=$A$1"}))
        .unwrap();
    c.dispatch(json!({"op":"cells","cells":[
        {"sheetId":"s","address":"B1","value":"=RATE(12,-10,100)+Rate"}
    ]}))
    .unwrap();
    let copy = cut(&mut c, "A1:B2");
    c.dispatch(paste(&c, &copy, "t", "B6")).unwrap();
    assert_eq!(
        c.workspace["sheets"][1]["cells"]["C6"],
        "=RATE(12,-10,100)+'Budget'!Rate"
    );
}
