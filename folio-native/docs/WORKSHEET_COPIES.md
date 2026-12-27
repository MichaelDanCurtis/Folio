# Duplicating a budget in Folio

Right-click a worksheet tab and choose **Duplicate sheet**. The new tab opens next to the original. **Undo** removes the whole copy in one step. **Redo** restores it.

## What follows the copy

- The copied sheet has independent cells, formats, dimensions, merges, validation rules, conditional formatting, note and comment IDs, tables and view settings. A copied table gets an available name. Structured references in cells and table column formulas use the new table name.
- A local name such as `LocalCosts` belongs to each sheet separately. Its definition follows the copied sheet, as do print areas, repeating titles and the filter range. Workbook names remain shared. Explicit sheet names written in ordinary cell formulas remain as written.
- DrawingML charts and picture placements have new drawing parts. Chart series that name the source worksheet follow the copy. References to other worksheets stay intact. Both placements use the original embedded image bytes. The workbook keeps the chart's saved display data. Folio does not render or refresh the chart preview.
- A missing chart part, unsupported drawing relationship, uncopyable comment or ambiguous sheet order stops the operation before it changes history. The original workbook and existing Redo remain available.

To send a sheet to an open or new workbook, use [Move or copy to workbook](SHEET_TRANSFERS.md). Linked data, PivotTable definitions, cell watches and scenarios fall outside Duplicate sheet. An imported pivot's displayed cells may be copied as ordinary data. Use Excel when a copy needs a refreshable PivotTable.

## Checks on 27 December 2026

The [desktop workflow test](../test/duplicate_budget_workspace_test.dart) uses the tab menu, Name Manager, Undo, Redo and Save As. The source file remains unchanged. Changing a copied input from 2,400 to 400 takes the copied total from 10,000 to 8,000. The original remains at 10,000, including after reopening a separate XLSX. The [engine tests](../rust/src/sheet_duplicate_tests.rs) also cover native workspace recovery, a duplicate of a duplicate, embedded apostrophes, name collisions, one revision per copy and a broken chart.

Three [Apache POI samples](status/CORPUS.md) were duplicated and reopened. The Microsoft Open XML SDK 3.5.1 reported zero errors for the three originals and their three outputs. An independent openpyxl 3.1.5 read found the copied charts, PNG drawings and merged ranges. The relationship tests also inspect images that openpyxl does not display.

| File | Check |
|---|---|
| `WithDrawing.xlsx` | Five embedded image relationships resolve to the same unmodified media after duplication. |
| `absolute-anchor-over-empty-sheet.xlsx` | The placement and its one image survive on an otherwise empty sheet. |
| `simple-monthly-budget.xlsx` | Each sheet has its own chart. The copy's series points at the new tab. Both sheets retain five merges. |

The separate synthetic `structure.xlsx` fixture and its two exports have the same pre-existing SDK validation error in the first font's element order in `xl/styles.xml`. No new SDK errors appeared. Desktop Excel comparison is pending.

## Reproduce

Run from `folio-native`. The optional real-file check needs the [downloaded corpus](status/CORPUS.md).

```sh
export FOLIO_DUPLICATE_OUTPUT="$PWD/build/worksheet-copies"
cargo +1.98.1 test --locked --manifest-path rust/Cargo.toml --lib sheet_duplicate
FOLIO_DRAWING_SAMPLES="$PWD/build/office-corpus" \
  cargo +1.98.1 test --locked --manifest-path rust/Cargo.toml --lib sheet_duplicate -- --ignored --nocapture
cargo +1.98.1 build --locked --manifest-path rust/Cargo.toml
FOLIO_CORE_PATH="$PWD/rust/target/debug/libfolio_core.dylib" \
  flutter test --no-pub test/duplicate_budget_workspace_test.dart test/sheet_zoom_duplicate_workspace_test.dart
dotnet run --project scripts/verification/openxml -- "$FOLIO_DUPLICATE_OUTPUT"/*-copy.xlsx
```
