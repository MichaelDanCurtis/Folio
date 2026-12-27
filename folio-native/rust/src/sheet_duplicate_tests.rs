//! Duplicate sheet (X03.06).
use crate::sheet_duplicate::copy_name;
use crate::workspace::Core;
use serde_json::{json, Value};

#[test]
fn copies_are_named_like_excel() {
    let taken = |names: &[&str]| names.iter().map(|s| s.to_string()).collect::<Vec<_>>();
    assert_eq!(copy_name("Budget", &taken(&["Budget"])), "Budget (2)");
    assert_eq!(
        copy_name("Budget", &taken(&["Budget", "budget (2)"])),
        "Budget (3)"
    );
    assert_eq!(
        copy_name("Budget (2)", &taken(&["Budget", "Budget (2)"])),
        "Budget (3)"
    );
    let long = "A".repeat(31);
    let copy = copy_name(&long, &taken(&[&long]));
    assert_eq!(copy.chars().count(), 31);
    assert!(copy.ends_with(" (2)"));
}

fn names(core: &Core) -> Vec<String> {
    core.workspace["sheets"]
        .as_array()
        .unwrap()
        .iter()
        .map(|s| s["name"].as_str().unwrap().to_string())
        .collect()
}

#[test]
fn a_copy_goes_after_its_source_as_one_undo_step() {
    let mut core = Core::new();
    core.dispatch(json!({"op":"new","blank":true})).unwrap();
    core.dispatch(json!({"op":"addSheet"})).unwrap();
    let id = core.workspace["sheets"][0]["id"].clone();
    core.dispatch(json!({"op":"cells","cells":[
        {"sheetId":id,"address":"A1","value":"5"},
        {"sheetId":id,"address":"B1","value":"=A1*2"}
    ]}))
    .unwrap();
    core.dispatch(json!({"op":"formatCells","sheetId":id,"addresses":["A1"],
        "style":{"bold":true}}))
        .unwrap();
    core.dispatch(json!({"op":"sheetView","sheetId":id,"action":"zoom","zoom":150}))
        .unwrap();
    core.dispatch(
        json!({"op":"sheetReview","sheetId":id,"workspaceId":core.workspace["id"],
        "baseRevision":core.workspace["revision"],"action":"add","kind":"note","address":"A1",
        "author":"R","text":"Check"}),
    )
    .unwrap();
    let before = core.workspace["sheets"].clone();
    core.dispatch(json!({"op":"duplicateSheet","sheetId":id,
        "baseRevision":core.workspace["revision"]}))
        .unwrap();
    let first = names(&core)[0].clone();
    assert_eq!(
        names(&core),
        vec![
            first.clone(),
            format!("{first} (2)"),
            names(&core)[2].clone()
        ]
    );
    let copy = core.workspace["sheets"][1].clone();
    assert_ne!(copy["id"], id);
    assert_eq!(copy["cells"]["B1"], "=A1*2");
    assert_eq!(copy["cellStyles"]["A1"]["bold"], true);
    assert_eq!(copy["zoom"], 150);
    assert_eq!(copy["cellReviews"]["A1"]["kind"], "note");
    let copy_id = copy["id"].as_str().unwrap().to_string();
    assert_eq!(core.snapshot()["calculated"][&copy_id]["B1"], json!(10.0));

    core.dispatch(json!({"op":"undo"})).unwrap();
    assert_eq!(core.workspace["sheets"], before, "one undo step");
    core.dispatch(json!({"op":"redo"})).unwrap();
    assert_eq!(names(&core)[1], format!("{first} (2)"));
}

#[test]
fn copied_tables_get_new_names_and_the_copy_round_trips() {
    let mut core = Core::new();
    core.dispatch(json!({"op":"importOffice","path":concat!(env!("CARGO_MANIFEST_DIR"),"/../test/fixtures/tables.xlsx")}))
        .unwrap();
    let (index, source) = core.workspace["sheets"]
        .as_array()
        .unwrap()
        .iter()
        .enumerate()
        .find(|(_, s)| s["tables"].as_array().is_some_and(|t| !t.is_empty()))
        .map(|(i, s)| (i, s.clone()))
        .unwrap();
    let old: Vec<String> = source["tables"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| t["name"].as_str().unwrap().to_string())
        .collect();
    core.dispatch(json!({"op":"cells","cells":[
        {"sheetId":source["id"],"address":"Z1","value":format!("=ROWS({}[#All])", old[0])}
    ]}))
    .unwrap();
    let source = core.workspace["sheets"][index].clone();
    core.dispatch(json!({"op":"duplicateSheet","sheetId":source["id"]}))
        .unwrap();
    assert_eq!(
        core.workspace["sheets"][index + 1]["cells"]["Z1"],
        format!(
            "=ROWS({}2[#All])",
            old[0].trim_end_matches(|c: char| c.is_ascii_digit())
        )
    );
    let copy = core.workspace["sheets"][index + 1].clone();
    assert_eq!(
        copy["name"],
        format!("{} (2)", source["name"].as_str().unwrap())
    );
    let new: Vec<String> = copy["tables"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| t["name"].as_str().unwrap().to_string())
        .collect();
    assert_eq!(new.len(), old.len());
    for (o, n) in old.iter().zip(&new) {
        assert_ne!(o, n);
    }
    // Formulas in the copy that name a table name the copy's table.
    for (a, v) in source["cells"].as_object().unwrap() {
        let v = v.as_str().unwrap();
        if old.iter().any(|o| v.contains(&format!("{o}["))) {
            let copied = copy["cells"][a].as_str().unwrap();
            assert!(
                new.iter().any(|n| copied.contains(&format!("{n}["))),
                "{a}: {copied}"
            );
        }
    }

    let out = std::env::temp_dir().join(format!("folio-duplicate-{}.xlsx", std::process::id()));
    core.dispatch(json!({"op":"exportOffice","format":"xlsx","path":out}))
        .unwrap();
    let mut again = Core::new();
    again
        .dispatch(json!({"op":"importOffice","path":out}))
        .unwrap();
    assert_eq!(names(&again), names(&core));
    let reopened: &Value = &again.workspace["sheets"][index + 1];
    assert_eq!(reopened["cells"], copy["cells"]);
    let reopened_tables: Vec<&str> = reopened["tables"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| t["name"].as_str().unwrap())
        .collect();
    assert_eq!(
        reopened_tables,
        new.iter().map(String::as_str).collect::<Vec<_>>()
    );
}

#[test]
fn duplicate_refuses_bad_requests() {
    let mut core = Core::new();
    core.dispatch(json!({"op":"new","blank":true})).unwrap();
    let before = core.workspace.clone();
    assert!(core
        .dispatch(json!({"op":"duplicateSheet","sheetId":"missing"}))
        .is_err());
    assert!(core
        .dispatch(
            json!({"op":"duplicateSheet","sheetId":before["sheets"][0]["id"],"baseRevision":-1})
        )
        .is_err());
    assert_eq!(core.workspace, before);
}

fn budget() -> Core {
    let mut core = Core::new();
    let path = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../test/fixtures/structure.xlsx"
    );
    core.dispatch(json!({"op":"importOffice","path":path}))
        .unwrap();
    core
}

fn output(name: &str) -> std::path::PathBuf {
    let dir = std::env::var_os("FOLIO_DUPLICATE_OUTPUT")
        .map(std::path::PathBuf::from)
        .unwrap_or_else(|| {
            std::env::temp_dir().join(format!("folio-duplicate-{}", std::process::id()))
        });
    std::fs::create_dir_all(&dir).unwrap();
    dir.join(name)
}

fn duplicate(core: &mut Core, index: usize) -> String {
    let id = core.workspace["sheets"][index]["id"].clone();
    core.dispatch(json!({"op":"duplicateSheet","sheetId":id,
        "baseRevision":core.workspace["revision"]}))
        .unwrap();
    core.workspace["sheets"][index + 1]["id"]
        .as_str()
        .unwrap()
        .into()
}

#[test]
fn copied_budget_has_independent_names_print_areas_and_merges() {
    use crate::office::{attr, parse, Package};
    let mut core = budget();
    let src = core.workspace["sheets"][0]["id"]
        .as_str()
        .unwrap()
        .to_owned();
    core.dispatch(json!({"op":"cells","cells":[
        {"sheetId":src,"address":"G2","value":"=SUM(LocalCosts)"},
        {"sheetId":src,"address":"G3","value":"=SUM(Costs)"}
    ]}))
    .unwrap();
    let before = core.workspace.clone();
    let copy = duplicate(&mut core, 0);
    assert_eq!(names(&core), vec!["Budget", "Budget (2)", "Inputs"]);
    assert_eq!(
        core.workspace["revision"].as_i64(),
        Some(before["revision"].as_i64().unwrap() + 1)
    );
    assert_eq!(core.snapshot()["calculated"][&copy]["G2"], json!(10000.0));
    assert_eq!(
        core.workspace["sheets"][1]["mergedRanges"],
        before["sheets"][0]["mergedRanges"]
    );
    assert_ne!(
        core.workspace["sheets"][1]["cellReviews"]["A2"]["id"],
        before["sheets"][0]["cellReviews"]["A2"]["id"]
    );
    core.dispatch(json!({"op":"undo"})).unwrap();
    assert_eq!(core.workspace["sheets"], before["sheets"]);
    assert_eq!(core.workspace["officeWorkbook"], before["officeWorkbook"]);
    core.dispatch(json!({"op":"redo"})).unwrap();
    core.dispatch(json!({"op":"cells","cells":[
        {"sheetId":copy,"address":"B2","value":"400"}
    ]}))
    .unwrap();
    let snapshot = core.snapshot();
    assert_eq!(snapshot["calculated"][&src]["G2"], json!(10000.0));
    assert_eq!(snapshot["calculated"][&copy]["G2"], json!(8000.0));
    assert_eq!(
        snapshot["calculated"][&copy]["G3"],
        snapshot["calculated"][&src]["G3"]
    );
    let path = output("budget.xlsx");
    core.dispatch(json!({"op":"exportOffice","format":"xlsx","path":path}))
        .unwrap();
    let pkg = Package::read(path.to_str().unwrap()).unwrap();
    let wb = parse(pkg.text("xl/workbook.xml").unwrap()).unwrap();
    let local = |name: &str, index: &str| {
        wb.descendants()
            .find(|n| {
                n.has_tag_name("definedName")
                    && attr(*n, "name") == Some(name)
                    && attr(*n, "localSheetId") == Some(index)
            })
            .and_then(|n| n.text())
            .unwrap()
            .to_string()
    };
    assert_eq!(local("LocalCosts", "0"), "'Budget'!$B$2:$B$3");
    assert_eq!(local("LocalCosts", "1"), "'Budget (2)'!$B$2:$B$3");
    assert_eq!(
        local("_xlnm.Print_Titles", "1"),
        "'Budget (2)'!$1:$1,'Budget (2)'!$A:$A"
    );
    assert_eq!(local("_xlnm.Print_Area", "1"), "'Budget (2)'!$A$1:$D$4");
    assert_eq!(
        local("_xlnm._FilterDatabase", "1"),
        "'Budget (2)'!$A$1:$C$4"
    );
    assert_eq!(
        wb.descendants()
            .filter(|n| attr(*n, "name") == Some("Costs"))
            .count(),
        1
    );
    let mut reopened = Core::new();
    reopened
        .dispatch(json!({"op":"importOffice","path":path}))
        .unwrap();
    let sheet = &reopened.workspace["sheets"][1];
    assert_eq!(sheet["mergedRanges"], before["sheets"][0]["mergedRanges"]);
    assert_eq!(sheet["cached"]["G2"], json!(8000.0));
    let id = sheet["id"].as_str().unwrap().to_string();
    assert_eq!(reopened.snapshot()["calculated"][&id]["G2"], json!(8000.0));
    assert_eq!(
        reopened.snapshot()["calculated"]["office-1"]["G2"],
        json!(10000.0)
    );
}

#[test]
fn copies_chart_parts_and_retargets_series_without_changing_the_source() {
    use crate::{
        office::{attr, parse, Package},
        xlsx_structure::relationships,
    };
    let mut core = budget();
    duplicate(&mut core, 0);
    duplicate(&mut core, 1);
    let path = output("charts.xlsx");
    core.dispatch(json!({"op":"exportOffice","format":"xlsx","path":path}))
        .unwrap();
    let pkg = Package::read(path.to_str().unwrap()).unwrap();
    let original = Package::read(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../test/fixtures/structure.xlsx"
    ))
    .unwrap();
    let mut parts = std::collections::HashSet::new();
    let ct = parse(pkg.text("[Content_Types].xml").unwrap()).unwrap();
    let mut chart_count = 0;
    for sheet in &core.workspace["sheets"].as_array().unwrap()[..3] {
        let path = sheet["officePath"].as_str().unwrap();
        let (rid, _, drawing) = relationships(&pkg, path)
            .unwrap()
            .into_iter()
            .find(|r| r.1 == "drawing")
            .unwrap();
        let worksheet = parse(pkg.text(path).unwrap()).unwrap();
        let node = worksheet
            .descendants()
            .find(|n| n.has_tag_name("drawing"))
            .unwrap();
        assert_eq!(attr(node, "id"), Some(rid.as_str()));
        assert_eq!(
            pkg.entries[&drawing],
            original.entries["xl/drawings/drawing1.xml"]
        );
        let (_, _, chart) = relationships(&pkg, &drawing)
            .unwrap()
            .into_iter()
            .find(|r| r.1 == "chart")
            .unwrap();
        for target in [&drawing, &chart] {
            assert!(parts.insert(target.clone()));
            assert_eq!(
                ct.descendants()
                    .filter(|n| attr(*n, "PartName") == Some(&format!("/{target}")))
                    .count(),
                1
            );
        }
        let chart = parse(pkg.text(&chart).unwrap()).unwrap();
        let prefix = format!("'{}'!", sheet["name"].as_str().unwrap());
        for f in chart.descendants().filter(|n| n.has_tag_name("f")) {
            assert!(f.text().unwrap().starts_with(&prefix));
            chart_count += 1;
        }
    }
    assert!(chart_count >= 3);
    for part in [
        "xl/charts/chart1.xml",
        "xl/drawings/drawing1.xml",
        "xl/drawings/_rels/drawing1.xml.rels",
    ] {
        assert_eq!(pkg.entries[part], original.entries[part]);
    }
}

#[test]
fn a_broken_chart_does_not_leave_a_half_copy_or_erase_redo() {
    use crate::office::Package;
    let mut pkg = Package::read(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../test/fixtures/structure.xlsx"
    ))
    .unwrap();
    pkg.entries.remove("xl/charts/chart1.xml");
    let path = output("missing-chart.xlsx");
    std::fs::write(&path, pkg.bytes().unwrap()).unwrap();
    let mut core = Core::new();
    core.dispatch(json!({"op":"importOffice","path":path}))
        .unwrap();
    core.dispatch(json!({"op":"addSheet"})).unwrap();
    core.dispatch(json!({"op":"undo"})).unwrap();
    let before = core.workspace.clone();
    let result = core.dispatch(json!({"op":"duplicateSheet","sheetId":before["sheets"][0]["id"]}));
    assert!(result.is_err());
    assert_eq!(core.workspace, before);
    core.dispatch(json!({"op":"redo"})).unwrap();
    assert_eq!(names(&core).len(), 3);
}

#[test]
#[ignore = "Set FOLIO_DRAWING_SAMPLES to the downloaded Office corpus"]
fn real_drawing_parts_survive_duplicate_and_reopen() {
    use crate::{
        office::{attr, parse, Package},
        xlsx_structure::relationships,
    };
    let dir = std::path::PathBuf::from(std::env::var("FOLIO_DRAWING_SAMPLES").unwrap());
    for (file, kind) in [
        ("WithDrawing", "image"),
        ("simple-monthly-budget", "chart"),
        ("absolute-anchor-over-empty-sheet", "image"),
    ] {
        let path = dir.join(format!("{file}.xlsx"));
        let source = Package::read(path.to_str().unwrap()).unwrap();
        let mut core = Core::new();
        core.dispatch(json!({"op":"importOffice","path":path}))
            .unwrap();
        let find = |pkg: &Package, owner: &str, kind: &str| {
            relationships(pkg, owner)
                .unwrap()
                .into_iter()
                .filter(|r| r.1 == kind)
                .map(|r| r.2)
                .collect::<Vec<_>>()
        };
        let index = core.workspace["sheets"]
            .as_array()
            .unwrap()
            .iter()
            .position(|s| !find(&source, s["officePath"].as_str().unwrap(), "drawing").is_empty())
            .unwrap();
        duplicate(&mut core, index);
        let path = output(&format!("{file}-copy.xlsx"));
        core.dispatch(json!({"op":"exportOffice","format":"xlsx","path":path}))
            .unwrap();
        let mut reopened = Core::new();
        reopened
            .dispatch(json!({"op":"importOffice","path":path}))
            .unwrap();
        assert_eq!(names(&reopened), names(&core));
        let pkg = Package::read(path.to_str().unwrap()).unwrap();
        let drawing = |i: usize| {
            find(
                &pkg,
                reopened.workspace["sheets"][i]["officePath"]
                    .as_str()
                    .unwrap(),
                "drawing",
            )[0]
            .clone()
        };
        let first = drawing(index);
        let copy = drawing(index + 1);
        assert_ne!(first, copy);
        assert_eq!(source.entries[&first], pkg.entries[&copy]);
        let before = find(&source, &first, kind);
        let after = find(&pkg, &copy, kind);
        assert!(!before.is_empty());
        assert_eq!(before.len(), after.len());
        if kind == "image" {
            assert_eq!(before, after);
            for path in &after {
                assert_eq!(source.entries[path], pkg.entries[path]);
            }
        } else {
            assert_ne!(before, after);
            let chart = parse(pkg.text(&after[0]).unwrap()).unwrap();
            let name = &names(&reopened)[index + 1];
            assert!(chart
                .descendants()
                .any(|n| n.has_tag_name("f") && n.text().is_some_and(|v| v.contains(name))));
        }
        let d = parse(pkg.text(&copy).unwrap()).unwrap();
        let ids = relationships(&pkg, &copy).unwrap();
        for n in d.descendants().filter(|n| n.has_tag_name("blip")) {
            if let Some(embed) = attr(n, "embed") {
                assert!(ids.iter().any(|r| r.0 == embed));
            }
        }
        println!("{file} retained {} {kind} relationship(s)", after.len());
    }
}

#[test]
fn qualifiers_change_only_for_matching_local_references() {
    use crate::sheet_duplicate::retarget;
    let from = "Sales";
    let to = "Sales (2)";
    assert_eq!(
        retarget(
            r#"=SUM(sales!A2,'Sales'!$A:$D,Sales1!A2,"Sales!X",Rate[Sales!],Sales:June!A3)"#,
            from,
            to
        ),
        r#"=SUM('Sales (2)'!A2,'Sales (2)'!$A:$D,Sales1!A2,"Sales!X",Rate[Sales!],Sales:June!A3)"#
    );
    assert_eq!(
        retarget("='[remote.xlsx]Sales'!A1+[2]Sales!A1+Sales!A1", from, to),
        "='[remote.xlsx]Sales'!A1+[2]Sales!A1+'Sales (2)'!A1"
    );
    assert_eq!(
        retarget("'O''Neill'!$B$2", "O'Neill", "O'Neill (2)"),
        "'O''Neill (2)'!$B$2"
    );
    assert_eq!(
        retarget(r#"="She said ""Sales!"""&'Sales'!A2"#, from, to),
        r#"="She said ""Sales!"""&'Sales (2)'!A2"#
    );
    let long = "💼".repeat(15);
    let name = copy_name(&long, &[long.clone()]);
    assert!(crate::structure::valid_name(&name));
    assert!(name.ends_with(" (2)"));
}

#[test]
fn names_on_the_last_sheet_keep_scope_and_survive_native_save() {
    let mut core = Core::new();
    core.dispatch(json!({"op":"new","blank":true})).unwrap();
    core.dispatch(json!({"op":"addSheet"})).unwrap();
    let source = core.workspace["sheets"][1]["id"].clone();
    core.dispatch(json!({"op":"structure","action":"rename","sheetId":source,"name":"O'Neill"}))
        .unwrap();
    for (id, formula) in [(Value::Null, "=90"), (source.clone(), "=$A$1")] {
        core.dispatch(
            json!({"op":"nameManager","action":"add","name":"UnitCost","sheetId":id,
            "activeSheetId":source,"refersTo":formula}),
        )
        .unwrap();
    }
    core.dispatch(
        json!({"op":"cells","cells":[{"sheetId":source,"address":"A1","value":"7"},
        {"sheetId":source,"address":"B1","value":"=UnitCost*3"}]}),
    )
    .unwrap();
    let copied = duplicate(&mut core, 1);
    core.dispatch(json!({"op":"cells","cells":[{"sheetId":copied,"address":"A1","value":"5"}]}))
        .unwrap();
    let path = output("named.folio");
    core.dispatch(json!({"op":"save","path":path})).unwrap();
    let mut reopened = Core::new();
    let data = reopened.dispatch(json!({"op":"load","path":path})).unwrap();
    assert_eq!(
        data["calculated"][source.as_str().unwrap()]["B1"],
        json!(21.0)
    );
    assert_eq!(data["calculated"][&copied]["B1"], json!(15.0));
    let names = reopened
        .dispatch(json!({"op":"nameManager","action":"list"}))
        .unwrap();
    let names = names["names"].as_array().unwrap();
    assert_eq!(names.len(), 3);
    assert!(names
        .iter()
        .any(|n| n["sheetId"] == copied && n["refersTo"] == "='O''Neill (2)'!$A$1"));
}

#[test]
fn table_copy_avoids_a1_addresses_and_workbook_name_collisions() {
    let mut core = Core::new();
    core.dispatch(json!({"op":"new","blank":true})).unwrap();
    let source = core.workspace["sheets"][0]["id"].clone();
    core.dispatch(
        json!({"op":"nameManager","action":"add","name":"Tax_2","sheetId":null,"refersTo":"=14"}),
    )
    .unwrap();
    core.dispatch(
        json!({"op":"cells","cells":[{"sheetId":source,"address":"A1","value":"Region"},
        {"sheetId":source,"address":"A2","value":"West"}]}),
    )
    .unwrap();
    core.dispatch(json!({"op":"table","action":"create","sheetId":source,"range":"A1:A2","name":"Tax","headers":true})).unwrap();
    core.dispatch(json!({"op":"cells","cells":[{"sheetId":source,"address":"C1","value":"=ROWS(Tax[#All])+Tax_2"}]})).unwrap();
    let copy = duplicate(&mut core, 0);
    let sheet = &core.workspace["sheets"][1];
    assert_eq!(sheet["tables"][0]["name"], "Tax_3");
    assert_eq!(sheet["cells"]["C1"], "=ROWS(Tax_3[#All])+Tax_2");
    assert_eq!(core.snapshot()["calculated"][&copy]["C1"], json!(16.0));
}
