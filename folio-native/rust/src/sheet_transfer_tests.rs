use crate::{office::Package, workspace::Core};
use serde_json::{json, Value};

fn blank() -> Core {
    let mut c = Core::new();
    c.dispatch(json!({"op":"new","blank":true})).unwrap();
    c
}
fn add(c: &mut Core) {
    c.dispatch(json!({"op":"addSheet"})).unwrap();
}
fn id(c: &Core, i: usize) -> Value {
    c.workspace["sheets"][i]["id"].clone()
}
fn rename(c: &mut Core, i: usize, name: &str) {
    c.dispatch(json!({"op":"structure","action":"rename","sheetId":id(c,i),"name":name}))
        .unwrap();
}
fn cells(c: &mut Core, i: usize, values: &[(&str, &str)]) {
    c.dispatch(json!({"op":"cells","cells":values.iter().map(|(a,v)|json!({"sheetId":id(c,i),"address":a,"value":v})).collect::<Vec<_>>()})).unwrap();
}
fn key(c: &mut Core) -> Value {
    json!({"epoch":c.snapshot()["epoch"],"id":c.workspace["id"],"revision":c.workspace["revision"]})
}
fn request(c: &mut Core, t: &mut Core, i: usize, mode: &str) -> Value {
    json!({"op":"transferSheet","source":key(c),"target":key(t),"sheetId":id(c,i),"mode":mode,"preview":true})
}
fn approve(c: &mut Core, t: &mut Core, mut r: Value) -> Value {
    let summary = c.transfer_sheet(t, &r).unwrap()["plan"].clone();
    r["preview"] = json!(false);
    r["approved"] = summary;
    r
}
fn output(name: &str) -> std::path::PathBuf {
    let dir = std::env::var_os("FOLIO_TRANSFER_OUTPUT")
        .map(std::path::PathBuf::from)
        .unwrap_or_else(|| std::env::temp_dir().join("folio-sheet-transfers"));
    std::fs::create_dir_all(&dir).unwrap();
    dir.join(name)
}
fn export(c: &mut Core, name: &str) -> Package {
    let path = output(name);
    c.dispatch(json!({"op":"exportOffice","format":"xlsx","path":path}))
        .unwrap();
    Package::read(path.to_str().unwrap()).unwrap()
}
fn named(c: &mut Core, scope: Option<usize>, name: &str, value: &str) {
    c.dispatch(
        json!({"op":"nameManager","action":"add","name":name,"activeSheetId":id(c,0),
        "sheetId":scope.map(|i|id(c,i)),"refersTo":value}),
    )
    .unwrap();
}
fn load(path: &str) -> Core {
    let mut c = blank();
    c.dispatch(json!({"op":"importOffice","path":path}))
        .unwrap();
    c
}

#[test]
fn copy_qualifies_self_references_localizes_names_and_reopens_independently() {
    let (mut from, mut to) = (blank(), blank());
    for c in [&mut from, &mut to] {
        rename(c, 0, "O'Neill");
    }
    named(&mut from, None, "TaxRate", "=3");
    named(&mut from, None, "Unrelated", "=101");
    named(&mut from, None, "RateFactor", "=TaxRate+1");
    named(&mut from, Some(0), "CostRate", "=$A$1");
    named(&mut to, None, "TaxRate", "=91");
    cells(
        &mut from,
        0,
        &[
            ("A1", "12"),
            ("B1", "='O''Neill'!A1*RateFactor"),
            ("C1", "=CostRate+1"),
            ("D1", "=\"O'Neill!A1\""),
        ],
    );
    cells(&mut to, 0, &[("A1", "2"), ("B1", "=TaxRate+A1")]);
    for (c, format) in [
        (&mut from, json!({"bold":true,"fontName":"Georgia"})),
        (&mut to, json!({"italic":true})),
    ] {
        c.dispatch(
            json!({"op":"formatCells","sheetId":id(c,0),"addresses":["A1","A4"],"style":format}),
        )
        .unwrap();
    }
    from.dispatch(json!({"op":"sheetReview","sheetId":id(&from,0),"workspaceId":from.workspace["id"],"baseRevision":from.workspace["revision"],"action":"add","kind":"note","address":"A1","author":"R","text":"Check"})).unwrap();
    let mut r = request(&mut from, &mut to, 0, "copy");
    r["position"] = json!(0);
    let original = from.snapshot();
    let prior = to.snapshot();
    let r = approve(&mut from, &mut to, r);
    assert_eq!(r["approved"]["name"], "O'Neill (2)");
    assert_eq!(
        r["approved"]["workbookNames"],
        json!(["RateFactor", "TaxRate"])
    );
    assert_eq!(r["approved"]["localNames"], json!(["CostRate"]));
    assert_eq!(original, from.snapshot());
    assert_eq!(prior, to.snapshot());
    let result = from.transfer_sheet(&mut to, &r).unwrap();
    let tab = &to.workspace["sheets"][0];
    assert_eq!(tab["name"], "O'Neill (2)");
    assert_eq!(tab["id"], result["sheetId"]);
    assert_eq!(tab["cells"]["B1"], "='O''Neill (2)'!A1*RateFactor");
    assert_eq!(tab["cells"]["D1"], "=\"O'Neill!A1\"");
    assert_eq!(tab["cellStyles"]["A1"]["bold"], true);
    assert_eq!(
        to.workspace["sheets"][1]["cellStyles"]["A1"]["italic"],
        true
    );
    assert_ne!(
        tab["cellReviews"]["A1"]["id"],
        from.workspace["sheets"][0]["cellReviews"]["A1"]["id"]
    );
    let copied = id(&to, 0);
    let kept = id(&to, 1);
    assert_eq!(
        result["target"]["calculated"][copied.as_str().unwrap()]["B1"],
        48.0
    );
    assert_eq!(
        result["target"]["calculated"][copied.as_str().unwrap()]["C1"],
        13.0
    );
    assert_eq!(
        result["target"]["calculated"][kept.as_str().unwrap()]["B1"],
        93.0
    );
    assert_eq!(original, from.snapshot());
    let pkg = export(&mut to, "named-copy.xlsx");
    assert!(!pkg.text("xl/workbook.xml").unwrap().contains("Unrelated"));
    let again = crate::xlsx::import(&pkg).unwrap().0;
    assert_eq!(again[0]["cached"]["B1"], 48.0);
    assert_eq!(again[1]["cached"]["B1"], 93.0);
    to.dispatch(json!({"op":"undo"})).unwrap();
    assert_eq!(to.workspace["sheets"], prior["workspace"]["sheets"]);
    to.dispatch(json!({"op":"redo"})).unwrap();
    assert_eq!(id(&to, 0), copied);
    cells(&mut to, 0, &[("A1", "9")]);
    assert_eq!(
        to.snapshot()["calculated"][copied.as_str().unwrap()]["B1"],
        36.0
    );
    assert_eq!(from.workspace["sheets"][0]["cells"]["A1"], "12");
}

#[test]
fn move_requires_review_of_matching_dependencies_and_keeps_both_undo_stacks() {
    let (mut from, mut to) = (blank(), blank());
    add(&mut from);
    rename(&mut from, 0, "Report");
    rename(&mut from, 1, "Unit rates");
    cells(&mut from, 1, &[("B4", "7")]);
    cells(&mut from, 0, &[("A1", "='Unit rates'!B4+10")]);
    let r = request(&mut from, &mut to, 0, "move");
    assert!(from
        .transfer_sheet(&mut to, &r)
        .unwrap_err()
        .contains("Unit rates"));
    rename(&mut to, 0, "Unit rates");
    cells(&mut to, 0, &[("B4", "55")]);
    let r = request(&mut from, &mut to, 0, "move");
    let mut r = approve(&mut from, &mut to, r);
    let before = from.snapshot();
    let target = to.snapshot();
    assert_eq!(r["approved"]["references"], json!(["Unit rates"]));
    r["approved"]["references"] = json!([]);
    assert!(from.transfer_sheet(&mut to, &r).is_err());
    assert_eq!(from.snapshot(), before);
    assert_eq!(to.snapshot(), target);
    r["approved"]["references"] = json!(["Unit rates"]);
    let moved = from.transfer_sheet(&mut to, &r).unwrap();
    let copied = moved["sheetId"].as_str().unwrap();
    assert_eq!(
        moved["source"]["workspace"]["sheets"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
    assert_eq!(moved["target"]["calculated"][copied]["A1"], 65.0);
    assert_eq!(from.workspace["sheets"][0]["name"], "Unit rates");
    export(&mut from, "source-after-move.xlsx");
    export(&mut to, "target-after-move.xlsx");
    for (engine, old) in [(&mut from, &before), (&mut to, &target)] {
        let after = engine.snapshot();
        engine.dispatch(json!({"op":"undo"})).unwrap();
        assert_eq!(engine.workspace["sheets"], old["workspace"]["sheets"]);
        assert_eq!(engine.snapshot()["calculated"], old["calculated"]);
        assert!(engine.snapshot()["canUndo"].as_bool().unwrap());
        engine.dispatch(json!({"op":"redo"})).unwrap();
        assert_eq!(engine.workspace["sheets"], after["workspace"]["sheets"]);
        assert_eq!(engine.snapshot()["calculated"], after["calculated"]);
    }
}

#[test]
fn stale_or_inbound_reference_and_unsafe_transfers_change_neither_file() {
    let (mut from, mut to) = (blank(), blank());
    let r = request(&mut from, &mut to, 0, "move");
    assert!(from
        .transfer_sheet(&mut to, &r)
        .unwrap_err()
        .contains("at least one"));
    add(&mut from);
    rename(&mut from, 0, "Amounts");
    let r = request(&mut from, &mut to, 0, "copy");
    let r = approve(&mut from, &mut to, r);
    cells(&mut to, 0, &[("C1", "hi")]);
    to.dispatch(json!({"op":"undo"})).unwrap();
    let target = to.snapshot();
    assert!(from
        .transfer_sheet(&mut to, &r)
        .unwrap_err()
        .contains("changed"));
    cells(&mut from, 1, &[("B2", "=Amounts!A2*5")]);
    let before = from.snapshot();
    let r = request(&mut from, &mut to, 0, "move");
    assert!(from
        .transfer_sheet(&mut to, &r)
        .unwrap_err()
        .contains("still refers"));
    assert_eq!(from.snapshot(), before);
    assert_eq!(to.snapshot(), target);
    assert_eq!(to.snapshot()["canRedo"], true);
    cells(&mut from, 0, &[("A1", "=INDIRECT(\"A3\")")]);
    let r = request(&mut from, &mut to, 0, "copy");
    assert!(from
        .transfer_sheet(&mut to, &r)
        .unwrap_err()
        .contains("from text"));
    let mut source = load(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../test/fixtures/date-system-1904.xlsx"
    ));
    let r = request(&mut source, &mut to, 0, "copy");
    assert!(source
        .transfer_sheet(&mut to, &r)
        .unwrap_err()
        .contains("date systems"));
    assert_eq!(to.snapshot(), target);
}

#[test]
fn imported_tables_rename_structured_references_and_keep_internal_links_and_notes() {
    let file = concat!(env!("CARGO_MANIFEST_DIR"), "/../test/fixtures/tables.xlsx");
    let (mut from, mut to) = (load(file), load(file));
    cells(
        &mut from,
        0,
        &[("Z1", "=ROWS(Sales[#All])"), ("Z2", "=SUM(Sales[Amount])")],
    );
    let source = from.snapshot();
    let mut r = request(&mut from, &mut to, 0, "copy");
    r["position"] = json!(1);
    let r = approve(&mut from, &mut to, r);
    assert_eq!(r["approved"]["references"], json!(["Summary"]));
    assert_eq!(r["approved"]["tables"]["Sales"], "Sales2");
    let result = from.transfer_sheet(&mut to, &r).unwrap();
    let new = &result["target"]["workspace"]["sheets"][1];
    assert_eq!(new["name"], "Orders (2)");
    assert_eq!(new["cells"]["Z1"], "=ROWS(Sales2[#All])");
    assert_eq!(new["cells"]["Z2"], "=SUM(Sales2[Amount])");
    assert_eq!(new["tables"][0]["name"], "Sales2");
    assert_ne!(
        new["tables"][0]["id"],
        to.workspace["sheets"][0]["tables"][0]["id"]
    );
    assert_eq!(
        crate::sheet_reviews::entries(new).count(),
        crate::sheet_reviews::entries(&from.workspace["sheets"][0]).count()
    );
    assert!(crate::sheet_reviews::entries(new).count() > 0);
    let pkg = export(&mut to, "tables-copy.xlsx");
    assert!(pkg
        .text(new["officePath"].as_str().unwrap())
        .unwrap()
        .contains("Summary"));
    let imported = crate::xlsx::import(&pkg).unwrap().0;
    assert_eq!(imported[1]["tables"][0]["name"], "Sales2");
    assert_eq!(imported[1]["cached"]["Z1"], 5.0);
    assert_eq!(
        imported[1]["cached"]["Z2"],
        source["calculated"][id(&from, 0).as_str().unwrap()]["Z2"]
    );
    assert_eq!(source, from.snapshot());
}

#[test]
fn imported_cells_and_blanks_keep_style_geometry_and_merges() {
    for file in [
        "clipboard",
        "alignment",
        "filter-prefixed",
        "range-sort",
        "geometry",
    ] {
        let mut from = load(&format!(
            "{}/../test/fixtures/{file}.xlsx",
            env!("CARGO_MANIFEST_DIR")
        ));
        let mut to = blank();
        if from.workspace["sheets"].as_array().unwrap().len() > 1 {
            rename(
                &mut to,
                0,
                from.workspace["sheets"][1]["name"].as_str().unwrap(),
            );
        }
        let r = request(&mut from, &mut to, 0, "copy");
        let r = approve(&mut from, &mut to, r);
        let result = from.transfer_sheet(&mut to, &r).unwrap();
        let copy = &result["target"]["workspace"]["sheets"][1];
        for key in [
            "cells",
            "mergedRanges",
            "hiddenRows",
            "rowHeights",
            "columnWidths",
        ] {
            assert_eq!(copy[key], from.workspace["sheets"][0][key], "{file} {key}");
        }
        let pkg = export(&mut to, &format!("{file}-copy.xlsx"));
        let again = crate::xlsx::import(&pkg).unwrap().0;
        assert_eq!(again[1]["cells"], copy["cells"]);
        assert_eq!(again[1]["cellStyles"], copy["cellStyles"]);
    }
}

#[test]
fn protected_source_features_do_not_disappear_and_failed_copies_keep_redo() {
    let mut from = load(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../test/fixtures/structure.xlsx"
    ));
    let mut to = blank();
    rename(&mut to, 0, "Inputs");
    cells(&mut from, 1, &[("Z1", "12")]);
    from.dispatch(json!({"op":"undo"})).unwrap();
    let before = from.snapshot();
    let after = to.snapshot();
    let r = request(&mut from, &mut to, 0, "copy");
    assert!(from
        .transfer_sheet(&mut to, &r)
        .unwrap_err()
        .contains("chart"));
    assert_eq!(from.snapshot(), before);
    assert_eq!(to.snapshot(), after);
    assert_eq!(from.snapshot()["canRedo"], true);
}

#[test]
fn transfers_use_existing_sessions_in_both_lock_orders_and_reject_closed_tabs() {
    fn invoke(session: &str, mut r: Value) -> Value {
        r["session"] = json!(session);
        let v: Value = serde_json::from_str(&crate::api::dispatch(r.to_string())).unwrap();
        v
    }
    let a = "transfer-case-100";
    let b = "transfer-case-200";
    for s in [a, b] {
        assert_eq!(invoke(s, json!({"op":"new","blank":true}))["ok"], true);
    }
    let view = |s: &str| invoke(s, json!({"op":"get"}))["value"].clone();
    let key = |v: &Value| json!({"epoch":v["epoch"],"id":v["workspace"]["id"],"revision":v["workspace"]["revision"]});
    for (source, target) in [(a, b), (b, a)] {
        let from = view(source);
        let to = view(target);
        let mut r = json!({"op":"transferSheet","targetSession":target,"source":key(&from),"target":key(&to),"mode":"copy",
            "sheetId":from["workspace"]["sheets"][0]["id"],"preview":true});
        let preview = invoke(source, r.clone());
        assert_eq!(preview["ok"], true, "{preview}");
        r["preview"] = json!(false);
        r["approved"] = preview["value"]["plan"].clone();
        let recovery = output(&format!("{target}/workspace.folio"));
        std::fs::create_dir_all(recovery.parent().unwrap()).unwrap();
        assert_eq!(invoke(source, r.clone())["ok"], false);
        r["targetRecovery"] = json!(recovery);
        let transferred = invoke(source, r.clone());
        assert_eq!(transferred["ok"], true, "{transferred}");
        let saved: Value = serde_json::from_slice(&std::fs::read(&recovery).unwrap()).unwrap();
        assert_eq!(
            saved["sheets"],
            transferred["value"]["target"]["workspace"]["sheets"]
        );
        assert_eq!(
            view(target)["workspace"]["sheets"]
                .as_array()
                .unwrap()
                .len(),
            2
        );
        assert_eq!(invoke(source, r.clone())["ok"], false);
        r["targetSession"] = json!(source);
        assert_eq!(invoke(source, r)["ok"], false);
    }
    invoke(a, json!({"op":"closeSession"}));
    let closed = invoke(b, json!({"op":"transferSheet","targetSession":a}));
    assert!(closed["error"].as_str().unwrap().contains("closed"));
    invoke(b, json!({"op":"closeSession"}));
}

#[test]
fn new_workbook_replaces_only_a_pristine_placeholder_and_retains_undo() {
    let (mut from, mut to) = (blank(), blank());
    cells(&mut from, 0, &[("A1", "Example"), ("B1", "=20+22")]);
    let mut r = request(&mut from, &mut to, 0, "copy");
    r["newWorkbook"] = json!(true);
    let r = approve(&mut from, &mut to, r);
    assert_eq!(r["approved"]["name"], "Sheet 1");
    assert_eq!(r["approved"]["position"], 0);
    let result = from.transfer_sheet(&mut to, &r).unwrap();
    assert_eq!(to.workspace["sheets"].as_array().unwrap().len(), 1);
    assert_eq!(
        result["target"]["calculated"][id(&to, 0).as_str().unwrap()]["B1"],
        42.0
    );
    export(&mut to, "brand-new.xlsx");
    let mut another = request(&mut from, &mut to, 0, "copy");
    another["newWorkbook"] = json!(true);
    assert!(from
        .transfer_sheet(&mut to, &another)
        .unwrap_err()
        .contains("empty"));
    to.dispatch(json!({"op":"undo"})).unwrap();
    assert_eq!(to.snapshot()["blankWorkspace"], true);
    to.dispatch(json!({"op":"redo"})).unwrap();
    assert_eq!(to.workspace["sheets"][0]["cells"]["A1"], "Example");
}

#[test]
#[ignore = "Set FOLIO_TRANSFER_SAMPLES to the downloaded Office corpus"]
fn cross_workbook_office_samples_reopen_with_independent_styles() {
    let dir = std::path::PathBuf::from(std::env::var_os("FOLIO_TRANSFER_SAMPLES").unwrap());
    let mut failures = vec![];
    for file in [
        "ExcelTables",
        "WithTable",
        "WithConditionalFormatting",
        "SimpleWithComments",
        "Formatting",
        "simple-table-named-range",
        "SimpleNormal",
        "SampleSS",
        "SimpleMultiCell",
        "test_conditional_formatting",
        "shared_formulas",
    ] {
        let outcome = || -> Result<(), String> {
            let input = dir.join(format!("{file}.xlsx"));
            let original = std::fs::read(&input).unwrap();
            let mut c = load(input.to_str().unwrap());
            let mut to = blank();
            cells(&mut to, 0, &[("C9", "Keep me")]);
            to.dispatch(json!({"op":"formatCells","sheetId":id(&to,0),"addresses":["C9"],"style":{"italic":true}}))?;
            let first = c.snapshot();
            let mut r = request(&mut c, &mut to, 0, "copy");
            r["approved"] = c.transfer_sheet(&mut to, &r)?["plan"].clone();
            r["preview"] = json!(false);
            let res = c.transfer_sheet(&mut to, &r)?;
            let copied = &res["target"]["workspace"]["sheets"][1];
            if copied["cells"] != first["workspace"]["sheets"][0]["cells"] {
                return Err("Grid changed".into());
            }
            let pkg = export(&mut to, &format!("office-{file}.xlsx"));
            let reopened = crate::xlsx::import(&pkg)?.0;
            if reopened[0]["cells"]["C9"] != "Keep me"
                || reopened[1]["cells"] != copied["cells"]
                || reopened[1]["cellStyles"] != copied["cellStyles"]
                || reopened[1]["mergedRanges"] != copied["mergedRanges"]
            {
                return Err("Edited or imported data changed on reopen".into());
            }
            if c.snapshot() != first || std::fs::read(&input).unwrap() != original {
                return Err("Source changed".into());
            }
            Ok(())
        };
        if let Err(e) = outcome() {
            failures.push(format!("{file} {e}"));
        }
    }
    assert!(failures.is_empty(), "{failures:?}");
}

#[test]
fn imported_move_removes_worksheet_parts_and_unused_strings_from_saved_source() {
    let (mut from, mut to) = (
        load(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../test/fixtures/clipboard.xlsx"
        )),
        blank(),
    );
    let old = from.workspace["sheets"][0]["officePath"]
        .as_str()
        .unwrap()
        .to_string();
    cells(
        &mut from,
        0,
        &[("G6", "Moves only with the selected sheet")],
    );
    let saved = from.workspace["sheets"].clone();
    let r = request(&mut from, &mut to, 0, "move");
    let r = approve(&mut from, &mut to, r);
    from.transfer_sheet(&mut to, &r).unwrap();
    let pkg = export(&mut from, "imported-after-move.xlsx");
    assert!(!pkg.entries.contains_key(&old), "old part remains");
    assert!(!pkg
        .entries
        .values()
        .any(|bytes| String::from_utf8_lossy(bytes).contains("Moves only with")));
    assert_eq!(
        crate::xlsx::import(&pkg)
            .unwrap()
            .0
            .as_array()
            .unwrap()
            .len(),
        1
    );
    assert_eq!(
        to.workspace["sheets"][1]["cells"]["G6"],
        "Moves only with the selected sheet"
    );
    from.dispatch(json!({"op":"undo"})).unwrap();
    assert_eq!(from.workspace["sheets"], saved);
    from.dispatch(json!({"op":"redo"})).unwrap();
    assert_eq!(from.workspace["sheets"].as_array().unwrap().len(), 1);
}

#[test]
#[ignore = "Set FOLIO_TRANSFER_SAMPLES to the downloaded Office corpus"]
fn move_reindexes_shared_text_and_undo_restores_all_original_parts() {
    let dir = std::path::PathBuf::from(std::env::var_os("FOLIO_TRANSFER_SAMPLES").unwrap());
    for file in [
        "SimpleNormal",
        "SimpleWithComments",
        "Formatting",
        "SampleSS",
        "WithConditionalFormatting",
    ] {
        let input = dir.join(format!("{file}.xlsx"));
        let original = Package::read(input.to_str().unwrap()).unwrap();
        let mut c = load(input.to_str().unwrap());
        let mut to = blank();
        let prior = c.workspace["sheets"].as_array().unwrap().clone();
        let mut r = request(&mut c, &mut to, 0, "move");
        r["approved"] = c.transfer_sheet(&mut to, &r).unwrap()["plan"].clone();
        r["preview"] = json!(false);
        c.transfer_sheet(&mut to, &r).unwrap();
        let after = export(&mut c, &format!("remaining-{file}.xlsx"));
        assert!(!after
            .entries
            .contains_key(prior[0]["officePath"].as_str().unwrap()));
        let before_text = original.text("xl/sharedStrings.xml").unwrap();
        let remaining = after.text("xl/sharedStrings.xml").unwrap();
        assert!(remaining.len() < before_text.len(), "{file}");
        let again = crate::xlsx::import(&after).unwrap().0;
        for (i, s) in prior[1..].iter().enumerate() {
            assert_eq!(again[i]["cells"], s["cells"], "{file} sheet {i}");
        }
        c.dispatch(json!({"op":"undo"})).unwrap();
        assert_eq!(c.workspace["sheets"], json!(prior));
        let restored = export(&mut c, &format!("restored-{file}.xlsx"));
        assert_eq!(
            restored.original, original.original,
            "{file} undo did not restore original package"
        );
        c.dispatch(json!({"op":"redo"})).unwrap();
        let redone = export(&mut c, &format!("redone-{file}.xlsx"));
        assert_eq!(redone.original, after.original);
    }
}

#[test]
fn report_links_block_move_while_copy_preserves_the_live_report() {
    let (mut source, mut target) = (blank(), blank());
    add(&mut source);
    cells(&mut source, 0, &[("A1", "Total"), ("A2", "408")]);
    source.dispatch(json!({"op":"document","document":{"type":"doc","content":[
        {"type":"workbookBlock","attrs":{"sheetId":id(&source,0),"range":"A1:A2","title":"Total","mode":"table"}}
    ]}})).unwrap();
    let before = source.snapshot();
    let r = request(&mut source, &mut target, 0, "move");
    assert!(source
        .transfer_sheet(&mut target, &r)
        .unwrap_err()
        .contains("document"));
    let r = request(&mut source, &mut target, 0, "copy");
    let r = approve(&mut source, &mut target, r);
    source.transfer_sheet(&mut target, &r).unwrap();
    assert_eq!(source.snapshot(), before);
    assert_eq!(target.workspace["sheets"][1]["cells"]["A2"], "408");
    assert!(!target.workspace["document"]
        .to_string()
        .contains("workbookBlock"));
}

#[test]
fn late_failure_in_source_cleanup_leaves_both_engines_and_histories_intact() {
    // A second relationship to the same sheet makes removal ambiguous.
    let mut package = Package::read(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../test/fixtures/clipboard.xlsx"
    ))
    .unwrap();
    let key = "xl/_rels/workbook.xml.rels";
    let xml = package.text(key).unwrap().to_owned();
    let d = crate::office::parse(&xml).unwrap();
    let rel = d
        .descendants()
        .find(|n| {
            n.attribute("Target")
                .is_some_and(|s| s.ends_with("worksheets/sheet1.xml"))
        })
        .unwrap();
    let copy = crate::office::scoped_record(&xml, rel);
    let another = crate::xlsx_tables::attributes(
        &copy,
        crate::office::parse(&copy).unwrap().root_element(),
        &[("Id", Some("alternateSheet".into()))],
    );
    crate::xlsx::append_root(&mut package, key, &another).unwrap();
    let input = output("ambiguous-test-input.xlsx");
    std::fs::write(&input, package.bytes().unwrap()).unwrap();
    let (mut source, mut target) = (load(input.to_str().unwrap()), blank());
    cells(&mut target, 0, &[("B2", "Prior")]);
    target.dispatch(json!({"op":"undo"})).unwrap();
    let a = source.snapshot();
    let b = target.snapshot();
    let r = request(&mut source, &mut target, 0, "move");
    let r = approve(&mut source, &mut target, r);
    assert!(source
        .transfer_sheet(&mut target, &r)
        .unwrap_err()
        .contains("Ambiguous source"));
    assert_eq!(a, source.snapshot());
    assert_eq!(b, target.snapshot());
    target.dispatch(json!({"op":"redo"})).unwrap();
    assert_eq!(target.workspace["sheets"][0]["cells"]["B2"], "Prior");
}

#[test]
fn blocked_recovery_write_does_not_remove_the_sheet_or_change_live_history() {
    let mut from = blank();
    let mut to = blank();
    add(&mut from);
    cells(&mut from, 0, &[("A1", "Protected during transfer")]);
    let r = request(&mut from, &mut to, 0, "move");
    let mut r = approve(&mut from, &mut to, r);
    let old = from.snapshot();
    let dest = to.snapshot();
    let blocked = output("blocked/workspace.folio");
    std::fs::create_dir_all(&blocked).unwrap();
    r["targetRecovery"] = json!(blocked);
    let error = from.transfer_sheet(&mut to, &r).unwrap_err();
    assert!(
        error.contains("Could not save destination recovery"),
        "{error}"
    );
    assert_eq!(from.snapshot(), old);
    assert_eq!(to.snapshot(), dest);

    let good = output("move/workspace.folio");
    std::fs::create_dir_all(good.parent().unwrap()).unwrap();
    r["targetRecovery"] = json!(good);
    let result = from.transfer_sheet(&mut to, &r).unwrap();
    let saved: Value = serde_json::from_slice(&std::fs::read(good).unwrap()).unwrap();
    assert_eq!(saved["sheets"], result["target"]["workspace"]["sheets"]);
    assert_eq!(
        saved["sheets"][1]["cells"]["A1"],
        "Protected during transfer"
    );
    assert_eq!(from.workspace["sheets"].as_array().unwrap().len(), 1);
}

#[test]
fn inserting_a_new_sheet_cannot_silently_change_three_dimensional_totals() {
    let mut from = blank();
    cells(&mut from, 0, &[("A1", "1000")]);
    let mut to = blank();
    add(&mut to);
    add(&mut to);
    rename(&mut to, 0, "Jan");
    rename(&mut to, 1, "Feb");
    rename(&mut to, 2, "Total");
    cells(&mut to, 0, &[("A1", "10")]);
    cells(&mut to, 1, &[("A1", "15")]);
    cells(&mut to, 2, &[("A1", "=SUM(Jan:Feb!A1)")]);
    let total = id(&to, 2).as_str().unwrap().to_owned();
    let mut r = request(&mut from, &mut to, 0, "copy");
    let old = to.snapshot();
    assert_eq!(old["calculated"][&total]["A1"], 25.0);
    r["position"] = json!(1);
    let error = from.transfer_sheet(&mut to, &r).unwrap_err();
    assert!(error.contains("3-D reference"), "{error}");
    assert_eq!(old, to.snapshot());
    r["position"] = json!(2);
    let r = approve(&mut from, &mut to, r);
    let result = from.transfer_sheet(&mut to, &r).unwrap();
    assert_eq!(result["target"]["calculated"][&total]["A1"], 25.0);
}

#[test]
fn saving_and_relaunching_a_transfer_keeps_each_working_file_clean() {
    let mut from = blank();
    let mut to = blank();
    for c in [&mut from, &mut to] {
        add(c);
        rename(c, 0, "April");
        rename(c, 1, "Rates");
    }
    cells(
        &mut from,
        0,
        &[
            ("B2", "125"),
            ("B3", "173"),
            ("B4", "110"),
            ("B6", "=SUM(B2:B4)"),
            ("C6", "=B6+Rates!B2"),
            ("D6", "=April!B6"),
        ],
    );
    cells(&mut from, 1, &[("B2", "10")]);
    cells(&mut to, 1, &[("B2", "50")]);
    cells(&mut to, 0, &[("A1", "Existing April"), ("B1", "201")]);
    to.dispatch(json!({"op":"formatCells","sheetId":id(&to,0),"addresses":["B1"],"style":{"bold":true,"fill":"#FFCC00"}})).unwrap();
    let request = request(&mut from, &mut to, 0, "move");
    let r = approve(&mut from, &mut to, request);
    from.transfer_sheet(&mut to, &r).unwrap();
    for (name, c) in [("sent", &mut from), ("received", &mut to)] {
        c.dispatch(json!({"op":"undo"})).unwrap();
        c.dispatch(json!({"op":"redo"})).unwrap();
        let path = output(&format!("relaunch-{name}.folio"));
        let before = c.snapshot();
        let written = c
            .dispatch(json!({"op":"exportOffice","format":"xlsx",
            "path":output(&format!("relaunch-{name}.xlsx"))}))
            .unwrap();
        assert_eq!(written["contentSignature"], before["fileStates"]["xlsx"]);
        c.dispatch(json!({"op":"save","path":path})).unwrap();
        let mut other = blank();
        let after = other.dispatch(json!({"op":"load","path":path})).unwrap();
        assert_eq!(after["calculated"], before["calculated"]);
        assert_eq!(after["workspace"], before["workspace"], "{name}");
        assert_eq!(after["fileStates"], before["fileStates"], "{name}");
    }
}
