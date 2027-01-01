use super::*;
use crate::office::Package;
use std::path::PathBuf;

fn fixture(name: &str) -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../test/fixtures")
        .join(name)
}

fn open(c: &mut Core, name: &str) {
    c.dispatch(json!({"op":"importOffice","path":fixture(name)}))
        .unwrap();
}

fn request(c: &mut Core, op: &str) {
    c.dispatch(json!({"op":op})).unwrap();
}

fn book(c: &Core) -> &str {
    c.workspace["officeWorkbook"]["packageId"].as_str().unwrap()
}

fn edit(c: &mut Core, value: &str) {
    c.dispatch(
        json!({"op":"cells","cells":[{"sheetId":c.workspace["sheets"][0]["id"],
        "address":"D8","value":value}]}),
    )
    .unwrap();
}

fn measured(c: &mut Core, change: Value) {
    let prepared = c
        .dispatch(json!({"op":"prepareLayoutEdit","edit":change}))
        .unwrap();
    let mut sizes = json!({});
    for (id, rows) in prepared["layoutRows"].as_object().unwrap() {
        sizes[id] = json!({});
        for row in rows.as_array().unwrap() {
            sizes[id][row.to_string()] = json!(20);
        }
    }
    c.dispatch(json!({"op":"commitLayoutEdit","token":prepared["layoutToken"],"sizes":sizes}))
        .unwrap();
}

fn output(name: &str) -> PathBuf {
    let d = std::env::temp_dir().join(format!("folio-package-history-{}", std::process::id()));
    fs::create_dir_all(&d).unwrap();
    d.join(name)
}

fn exported(c: &mut Core, name: &str) -> Vec<u8> {
    let path = output(name);
    c.dispatch(
        json!({"op":"exportOffice","format":path.extension().unwrap().to_str(),"path":path}),
    )
    .unwrap();
    let bytes = fs::read(&path).unwrap();
    fs::remove_file(path).unwrap();
    Package::from_bytes(bytes.clone()).unwrap();
    bytes
}

#[test]
fn redo_branch_drops_only_unreachable_versions_and_their_digests() {
    let mut c = Core::new();
    open(&mut c, "headers-sections.docx");
    let word = exported(&mut c, "first.docx");
    open(&mut c, "fill.xlsx");
    let first = exported(&mut c, "first.xlsx");
    let start = book(&c).to_owned();
    open(&mut c, "geometry.xlsx");
    let second = exported(&mut c, "second.xlsx");
    let dropped = book(&c).to_owned();
    let weak = Arc::downgrade(&c.packages[&dropped]);
    assert!(c.package_digests.contains_key(&dropped));
    request(&mut c, "undo");
    assert_eq!(exported(&mut c, "back.xlsx"), first);
    assert_eq!(c.packages.len(), 3);
    request(&mut c, "redo");
    assert_eq!(exported(&mut c, "forward.xlsx"), second);
    request(&mut c, "undo");
    edit(&mut c, "branch");
    assert!(!c.history.can_redo());
    assert!(!c.packages.contains_key(&dropped));
    assert!(!c.package_digests.contains_key(&dropped));
    assert!(weak.upgrade().is_none());
    assert_eq!(c.packages.len(), 2);
    request(&mut c, "undo");
    assert_eq!(book(&c), start);
    assert_eq!(exported(&mut c, "retained.xlsx"), first);
    assert_eq!(exported(&mut c, "retained.docx"), word);
}

#[test]
fn oldest_version_is_released_exactly_when_undo_can_no_longer_reach_it() {
    let mut c = Core::new();
    open(&mut c, "fill.xlsx");
    let first = book(&c).to_owned();
    let weak = Arc::downgrade(&c.packages[&first]);
    open(&mut c, "geometry.xlsx");
    let current = book(&c).to_owned();
    for i in 0..99 {
        edit(&mut c, &i.to_string());
    }
    assert_eq!(c.history.undo_len(), 100);
    assert!(weak.upgrade().is_some());
    for _ in 0..100 {
        request(&mut c, "undo");
    }
    assert_eq!(book(&c), first);
    assert_eq!(
        exported(&mut c, "oldest.xlsx"),
        fs::read(fixture("fill.xlsx")).unwrap()
    );
    for _ in 0..100 {
        request(&mut c, "redo");
    }
    assert!(weak.upgrade().is_some());
    edit(&mut c, "last");
    assert_eq!(book(&c), current);
    assert!(weak.upgrade().is_none());
    assert_eq!(c.packages.len(), 1);
    assert_eq!(c.package_digests.len(), 1);
}

#[test]
fn starting_over_releases_the_named_range_cache_and_all_history() {
    let mut c = Core::new();
    open(&mut c, "fill.xlsx");
    let pkg = Arc::downgrade(&c.packages[book(&c)]);
    let _names = c.defined_names();
    c.dispatch(json!({"op":"new","blank":true})).unwrap();
    assert!(!c.history.can_undo());
    assert!(c.packages.is_empty());
    assert!(pkg.upgrade().is_none());
}

#[test]
fn layout_staging_and_cancellation_preserve_packages_in_earlier_history() {
    let mut c = Core::new();
    open(&mut c, "fill.xlsx");
    let original = exported(&mut c, "format-original.xlsx");
    let mut changes = vec![original];
    for name in ["June", "July", "August"] {
        measured(
            &mut c,
            json!({"op":"structure","action":"rename","sheetId":"office-1","name":name}),
        );
        changes.push(exported(&mut c, "format-current.xlsx"));
    }
    for style in changes.iter().rev().skip(1) {
        request(&mut c, "undo");
        assert_eq!(&exported(&mut c, "format-undo.xlsx"), style);
    }
    let count = c.packages.len();
    assert_eq!(count, 4);
    let pending = c
        .dispatch(json!({"op":"prepareLayoutEdit","edit":{"op":"structure",
        "sheetId":"office-1","action":"rename","name":"Cancelled"}}))
        .unwrap();
    c.dispatch(json!({"op":"cancelLayoutEdit","token":pending["layoutToken"]}))
        .unwrap();
    assert_eq!(c.packages.len(), count);
    for style in changes.iter().skip(1) {
        request(&mut c, "redo");
        assert_eq!(&exported(&mut c, "format-redo.xlsx"), style);
    }
    request(&mut c, "undo");
    let sheet = c.workspace["sheets"][0]["id"].clone();
    measured(
        &mut c,
        json!({"op":"cells","cells":[{"sheetId":sheet,"address":"D9","value":"cut off redo"}]}),
    );
    assert_eq!(c.packages.len(), count - 1);
    let path = output("branch.folio");
    c.dispatch(json!({"op":"save","path":path})).unwrap();
    let saved = exported(&mut c, "format-saved.xlsx");
    c.dispatch(json!({"op":"load","path":path})).unwrap();
    fs::remove_file(path).unwrap();
    assert_eq!(c.packages.len(), 1);
    assert_eq!(exported(&mut c, "format-reopened.xlsx"), saved);
}

#[test]
fn both_sides_of_a_move_retain_history_until_each_branch_is_replaced() {
    fn ready(label: &str) -> (Core, Vec<u8>, Vec<u8>) {
        let mut c = Core::new();
        open(&mut c, "fill.xlsx");
        let first = exported(&mut c, &format!("{label}-first.xlsx"));
        measured(
            &mut c,
            json!({"op":"structure","action":"rename",
            "sheetId":"office-1","name":label}),
        );
        request(&mut c, "addSheet");
        let second = exported(&mut c, &format!("{label}-before.xlsx"));
        (c, first, second)
    }
    fn key(c: &Core) -> Value {
        json!({"epoch":c.epoch,"id":c.workspace["id"],"revision":c.workspace["revision"]})
    }
    let (mut from, original_from, before_from) = ready("Source");
    let (mut to, original_to, before_to) = ready("Destination");
    let mut action = json!({"op":"transferSheet","source":key(&from),
        "target":key(&to),"sheetId":from.workspace["sheets"].as_array().unwrap().last().unwrap()["id"],
        "mode":"move","preview":true});
    action["approved"] = from.transfer_sheet(&mut to, &action).unwrap()["plan"].clone();
    action["preview"] = json!(false);
    from.transfer_sheet(&mut to, &action).unwrap();
    for (c, original, before) in [
        (&mut from, original_from, before_from),
        (&mut to, original_to, before_to),
    ] {
        let last = book(c).to_owned();
        let after = exported(c, "move-after.xlsx");
        request(c, "undo");
        assert_eq!(exported(c, "move-before.xlsx"), before);
        request(c, "undo");
        request(c, "undo");
        assert_eq!(exported(c, "move-original.xlsx"), original);
        for _ in 0..3 {
            request(c, "redo");
        }
        assert_eq!(exported(c, "move-redo.xlsx"), after);
        request(c, "undo");
        edit(c, "different branch");
        assert!(!c.packages.contains_key(&last));
        assert!(!c.package_digests.contains_key(&last));
        assert!(!c.history.can_redo());
    }
}

#[test]
fn recalculating_sizes_does_not_charge_the_same_history_step_again() {
    use crate::document_history::{Entry, History};
    let current = json!({"sheets":[{"rowHeights":{"8":21}}],"officeWorkbook":{"packageId":"new"}});
    let previous = json!({"sheets":[{"rowHeights":{"8":22}}],"officeWorkbook":{"packageId":"old"}});
    let before = json!({"officeDocument":{"packageId":"word"}});
    let mut history = History::default();
    history.record(Entry::new(
        crate::json_patch::diff(&previous, &before),
        None,
    ));
    history.record(Entry::new(
        crate::json_patch::diff(&current, &previous),
        None,
    ));
    let bytes = history.bytes();
    let mut taller = current.clone();
    taller["sheets"][0]["rowHeights"]["8"] = json!(36);
    for _ in 0..200 {
        history.rebase(&current, &taller).unwrap();
        history.rebase(&taller, &current).unwrap();
    }
    assert_eq!(history.bytes(), bytes);
    assert_eq!(history.package_ids().collect::<Vec<_>>(), ["word", "old"]);
    assert_eq!(history.undo_len(), 2);
    history.clear();
    assert_eq!(history.bytes(), 0);
}

#[test]
fn package_references_follow_full_workspace_and_field_updates_only() {
    use crate::document_history::{Entry, History};
    let mut history = History::default();
    let mut state = json!({"officeWorkbook":{"packageId":"wb","sourceId":"archive"},
        "officeDocument":{"packageId":"doc","sourceId":"other"},
        "sheets":[{"packageId":"irrelevant"}]});
    history.record(Entry::new(
        crate::json_patch::diff(&Value::Null, &state),
        None,
    ));
    let before = state.clone();
    state["officeDocument"]["packageId"] = json!("doc2");
    state["sheets"][0]["packageId"] = json!("irrelevant2");
    history.push_redo(Entry::new(crate::json_patch::diff(&before, &state), None));
    assert_eq!(
        history.package_ids().collect::<Vec<_>>(),
        ["doc", "wb", "doc2"]
    );
    history.record(Entry::new(
        crate::json_patch::diff(&state, &json!({})),
        None,
    ));
    assert_eq!(history.package_ids().collect::<Vec<_>>(), ["doc", "wb"]);
}

#[test]
fn only_identical_parts_of_adjacent_versions_share_storage() {
    let mut c = Core::new();
    let mut word = Package::read(fixture("headers-sections.docx").to_str().unwrap()).unwrap();
    word.entries
        .insert("word/media/preserve.dat".into(), vec![91; 1024].into());
    word.entries
        .insert("word/media/change.dat".into(), vec![18; 1024].into());
    let first = word.bytes().unwrap();
    c.import_office_package(Package::from_bytes(first.clone()).unwrap(), "docx")
        .unwrap();
    let first_id = c.workspace["officeDocument"]["packageId"]
        .as_str()
        .unwrap()
        .to_owned();
    word.entries
        .insert("word/media/change.dat".into(), vec![45; 1024].into());
    word.entries
        .insert("word/media/different.dat".into(), vec![91; 1024].into());
    let second = word.bytes().unwrap();
    c.import_office_package(Package::from_bytes(second.clone()).unwrap(), "docx")
        .unwrap();
    let old = &c.packages[&first_id];
    let new = &c.packages[c.workspace["officeDocument"]["packageId"].as_str().unwrap()];
    let preserve = "word/media/preserve.dat";
    let changed = "word/media/change.dat";
    assert_eq!(
        new.entries[preserve].as_ptr(),
        old.entries[preserve].as_ptr()
    );
    assert_ne!(
        new.entries["word/media/different.dat"].as_ptr(),
        old.entries[preserve].as_ptr()
    );
    assert_ne!(new.entries[changed].as_ptr(), old.entries[changed].as_ptr());
    assert_eq!(old.entries[changed][0], 18);
    assert_eq!(new.entries[changed][0], 45);
    assert_eq!(exported(&mut c, "shared-word.docx"), second);
    request(&mut c, "undo");
    assert_eq!(exported(&mut c, "shared-undo.docx"), first);
    request(&mut c, "redo");
    assert_eq!(exported(&mut c, "shared-redo.docx"), second);
}

#[test]
fn rejected_commit_drops_its_temporary_package_without_breaking_redo() {
    let mut c = Core::new();
    open(&mut c, "fill.xlsx");
    open(&mut c, "geometry.xlsx");
    let next = book(&c).to_owned();
    request(&mut c, "undo");
    // Simulate an archive staged by a handler which then fails validation.
    c.store_package("officeWorkbook", "failed".into(), Package::default());
    let before = c.workspace.clone();
    assert!(c
        .dispatch(json!({"op":"enterCell","baseRevision":999,"address":"B2","value":"bad"}))
        .is_err());
    assert_eq!(c.workspace, before);
    assert!(!c.packages.contains_key("failed"));
    assert_eq!(c.packages.len(), 2);
    request(&mut c, "redo");
    assert_eq!(book(&c), next);
    assert_eq!(
        exported(&mut c, "kept-redo.xlsx"),
        fs::read(fixture("geometry.xlsx")).unwrap()
    );
}

/// Stress archive retention separately from the standard open/save corpus.
/// Include a large, compressible, opaque part that Folio must not alter.
#[test]
#[ignore = "memory measurement with large synthetic Office parts"]
fn repeated_package_history_retention() {
    let mut c = Core::new();
    let mut pkg = Package::read(fixture("fill.xlsx").to_str().unwrap()).unwrap();
    let part = "xl/media/opaque.dat";
    let bytes = 8 * 1024 * 1024;
    pkg.entries.insert(part.into(), vec![42; bytes].into());
    let inflated = Package::from_bytes(pkg.bytes().unwrap()).unwrap();
    c.import_office_package(inflated, "xlsx").unwrap();
    let first = book(&c).to_owned();
    let start = std::time::Instant::now();
    for i in 0..20 {
        measured(
            &mut c,
            json!({"op":"structure","action":"rename","sheetId":"office-1",
            "name":format!("Revision {i}")}),
        );
    }
    let retained = |c: &Core| {
        let mut blocks = HashMap::new();
        let mut total = 0;
        for pkg in c.packages.values() {
            let data = &pkg.entries[part];
            assert_eq!(data.len(), bytes);
            assert!(data.iter().all(|b| *b == 42));
            blocks.insert(data.as_ptr(), data.len());
            total += data.len();
        }
        json!({"packages":c.packages.len(),"opaqueBytes":total,"uniqueOpaqueBytes":blocks.values().sum::<usize>()})
    };
    let edited = retained(&c);
    for _ in 0..20 {
        request(&mut c, "undo");
    }
    assert_eq!(book(&c), first);
    let restored = retained(&c);
    assert_eq!(edited["packages"], 21);
    assert_eq!(edited["uniqueOpaqueBytes"], bytes);
    assert_eq!(restored, edited);
    edit(&mut c, "branch");
    let branched = retained(&c);
    assert_eq!(c.packages.len(), 1);
    let new = Package::from_bytes(exported(&mut c, "kept.xlsx")).unwrap();
    assert_eq!(new.entries[part], pkg.entries[part]);
    println!(
        "ARCHIVE_HISTORY {}",
        json!({"afterEdits":edited,"afterUndo":restored,
        "afterBranch":branched,"timeMs":start.elapsed().as_millis()})
    );
}
