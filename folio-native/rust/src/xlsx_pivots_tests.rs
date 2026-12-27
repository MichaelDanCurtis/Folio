use crate::{office::Package, workspace::Core};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

const S: &str = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
const R: &str = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
const P: &str = "http://schemas.openxmlformats.org/package/2006/relationships";
const VIEW: &str = "xl/pivotTables/pivotTable1.xml";
const REL: &str = "xl/pivotTables/_rels/pivotTable1.xml.rels";
const CACHE: &str = "xl/pivotCache/pivotCacheDefinition1.xml";
const SHEET_REL: &str = "xl/worksheets/_rels/folio-1.xml.rels";

struct Temp(PathBuf);
impl Temp {
    fn new() -> Self {
        static N: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
        let n = N.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!("folio-getpivot-{}-{n}", std::process::id()));
        std::fs::create_dir(&dir).unwrap();
        Self(dir)
    }
    fn save(&self, pkg: &Package) -> PathBuf {
        let path = self.0.join("in.xlsx");
        std::fs::write(&path, pkg.bytes().unwrap()).unwrap();
        path
    }
}
impl Drop for Temp {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn fixture() -> Package {
    let sheets = json!([{"name":"Sales report","id":"r","cells":{
        "A1":"Source","B1":"100","A3":"Area","B3":"Q1","C3":"Q2","D3":"Total",
        "A4":"West","B4":"3","C4":"5","D4":"8","A5":"East","B5":"4","C5":"2","D5":"6",
        "A6":"Total","B6":"7","C6":"7","D6":"14",
        "F1":"=GETPIVOTDATA(\"Sum of Units\",$B$4,\"Area\",\"west\",\"Quarter\",\"Q2\")",
        "F2":"=GETPIVOTDATA(\"units\",A3:D6)","F3":"=GETPIVOTDATA(\"units\",A3,\"region\",\"East\")",
        "F4":"=GETPIVOTDATA(\"units\",C6,\"Quarter\",B3)","F5":"=GETPIVOTDATA(\"Other\",A3)",
        "F6":"=GETPIVOTDATA(\"Units\",A1)","F7":"=GETPIVOTDATA(\"Units\",B4,\"Area\",\"South\")",
        "F8":"=GETPIVOTDATA(\"Units\",A3,\"Area\",\"East\",\"Region\",\"West\")",
        "F9":"=GETPIVOTDATA(\"Units\",A3,\"Missing\",\"Q1\")",
        "F10":"=GETPIVOTDATA(\"Units\",A3,\"Area\",\"Total\")"
    }},{"name":"Other","id":"o","cells":{"A1":"=GETPIVOTDATA(\"Units\",'Sales report'!A3,\"Quarter\",\"Q1\",\"Area\",\"East\")"}}]);
    let bytes = crate::xlsx::export(
        &sheets,
        &json!({"r":{"F1":999.0}}),
        &Value::Null,
        None,
        None,
    )
    .unwrap();
    let mut pkg = Package::from_bytes(bytes).unwrap();
    let link = |kind: &str, target: &str| {
        format!(
            r#"<Relationships xmlns="{P}"><Relationship Id="rId11" Type="{R}/{kind}" Target="../{target}"/></Relationships>"#
        )
    };
    pkg.set(SHEET_REL, link("pivotTable", "pivotTables/pivotTable1.xml"));
    pkg.set(
        REL,
        link(
            "pivotCacheDefinition",
            "pivotCache/pivotCacheDefinition1.xml",
        ),
    );
    pkg.set(VIEW,format!(r#"<pivotTableDefinition xmlns="{S}" name="Sales" cacheId="1"><location ref="A3:D6" firstHeaderRow="1" firstDataRow="1" firstDataCol="1"/><pivotFields count="3"><pivotField name="Area" axis="axisRow"/><pivotField axis="axisCol"/><pivotField dataField="1"/></pivotFields><rowFields count="1"><field x="0"/></rowFields><rowItems count="3"><i/><i/><i t="grand"/></rowItems><colFields count="1"><field x="1"/></colFields><colItems count="3"><i/><i/><i t="grand"/></colItems><dataFields count="1"><dataField name="Sum of Units" fld="2"/></dataFields></pivotTableDefinition>"#));
    pkg.set(CACHE,format!(r#"<pivotCacheDefinition xmlns="{S}"><cacheSource type="worksheet"/><cacheFields count="3"><cacheField name="Region"/><cacheField name="Quarter"/><cacheField name="Units"/></cacheFields></pivotCacheDefinition>"#));
    pkg
}

fn open(path: &Path) -> (Core, Value) {
    let mut c = Core::new();
    let state = c
        .dispatch(json!({"op":"importOffice","path":path}))
        .unwrap();
    (c, state)
}

fn assert_values(state: &Value) {
    let sheets = &state["workspace"]["sheets"];
    let result = |index: usize, at: &str| {
        state["calculated"][sheets[index]["id"].as_str().unwrap()][at].clone()
    };
    for (at, want) in [("F1", 5.0), ("F2", 14.0), ("F3", 6.0), ("F4", 7.0)] {
        assert_eq!(result(0, at), want, "{at}");
    }
    for n in 5..=10 {
        assert_eq!(result(0, &format!("F{n}")), "#REF!", "F{n}");
    }
    assert_eq!(result(1, "A1"), 4.0);
}

#[test]
fn saved_view_uses_actual_cells_preserves_parts_and_reopens_in_both_formats() {
    let dir = Temp::new();
    let pkg = fixture();
    let (mut core, state) = open(&dir.save(&pkg));
    assert_eq!(state["workspace"]["sheets"][0]["cached"]["F1"], 999.0);
    assert_values(&state);
    let id = &core.workspace["sheets"][0]["id"].clone();
    let edit = |address: &str| json!({"sheetId":id,"address":address,"value":"500"});
    let err = core
        .dispatch(json!({"op":"cells","cells":[edit("B1"),edit("C4")]}))
        .unwrap_err();
    assert!(err.contains("PivotTable"), "{err}");
    let err=core.dispatch(json!({"op":"apply","proposal":{"summary":"Bulk edit","baseRevision":core.workspace["revision"],"cells":[edit("A4")]}})).unwrap_err();
    assert!(err.contains("PivotTable"), "{err}");
    assert_eq!(core.snapshot(), state);
    let changed = core
        .dispatch(json!({"op":"cells","cells":[edit("B1")]}))
        .unwrap();
    assert_values(&changed);
    let file = dir.0.join("edited.xlsx");
    core.dispatch(json!({"op":"exportOffice","format":"xlsx","path":file}))
        .unwrap();
    let output = Package::read(file.to_str().unwrap()).unwrap();
    for part in [VIEW, REL, CACHE, SHEET_REL] {
        assert_eq!(output.entries.get(part), pkg.entries.get(part), "{part}");
    }
    let (_, state) = open(&file);
    assert_values(&state);
    let path = dir.0.join("saved.folio");
    core.dispatch(json!({"op":"save","path":path})).unwrap();
    let restored = Core::new()
        .dispatch(json!({"op":"load","path":path}))
        .unwrap();
    assert_values(&restored);
}

#[test]
fn saved_view_refuses_ambiguous_unsupported_and_missing_totals() {
    let dir = Temp::new();
    for (part, from, to, cell) in [
        (
            VIEW,
            "<field x=\"0\"/>",
            "<field x=\"0\"/><field x=\"1\"/>",
            "F1",
        ),
        (VIEW, "<i t=\"grand\"/>", "<i/>", "F2"),
        (VIEW, "firstDataCol=\"1\"", "firstDataCol=\"65535\"", "F1"),
        (
            REL,
            "Id=\"rId11\"",
            "TargetMode=\"External\" Id=\"rId11\"",
            "F1",
        ),
        ("xl/worksheets/folio-1.xml", ">East<", ">West<", "F1"),
    ] {
        let mut pkg = fixture();
        let xml = pkg.text(part).unwrap();
        assert!(xml.contains(from), "{part} {from}");
        pkg.set(part, xml.replacen(from, to, 1));
        let (_, state) = open(&dir.save(&pkg));
        let sheet = &state["workspace"]["sheets"][0];
        assert_eq!(
            state["calculated"][sheet["id"].as_str().unwrap()][cell],
            "#REF!",
            "{part} {to}"
        );
    }
}

#[test]
#[ignore = "requires the pinned Apache POI Office corpus"]
fn saved_view_office_examples() {
    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../build/office-corpus");
    let (_, state) = open(&dir.join("54436.xlsx"));
    let id = state["workspace"]["sheets"][0]["id"].as_str().unwrap();
    assert_eq!(state["calculated"][id]["A14"], 3.0);
    let (mut core, state) = open(&dir.join("ExcelPivotTableSample.xlsx"));
    for (index, expected) in [(1, 4.0), (2, 44.0)] {
        let id = state["workspace"]["sheets"][index]["id"].as_str().unwrap();
        let mut cells =
            vec![json!({"address":"J1","sheetId":id,"value":"=GETPIVOTDATA(\"Field2\",A3)"})];
        if index == 1 {
            cells.push(json!({"address":"J2","sheetId":id,"value":"=GETPIVOTDATA(\"Summe von Field2\",B6,\"Field3\",44564,\"Field1\",\"c\")"}));
        }
        let results = core.dispatch(json!({"op":"cells","cells":cells})).unwrap();
        assert_eq!(results["calculated"][id]["J1"], expected, "sheet {index}");
        if index == 1 {
            assert_eq!(results["calculated"][id]["J2"], 3.0)
        }
    }
}
