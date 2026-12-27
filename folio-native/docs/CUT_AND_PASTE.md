# Move cells and keep the report connected

## Try it

Select cells in a worksheet and press **Command+X** or choose **Cut** from Home or the context menu. The green outline and the strip above the worksheet identify the source. Select the upper-left cell at the destination, on the same tab or another tab of this workbook. Press **Command+V** or choose **Paste here**.

- **Escape** or **Cancel** on the strip ends the cut. The source stays in place until a successful paste. If the destination overlaps the source, Folio reads the original rectangle first.
- Folio asks before replacing data, formatted cells or reviews outside the overlap. A separate warning covers document blocks that already read from the destination, even if those cells are blank. Cancel in this dialog keeps the cut ready for a different destination.
- Use **Undo** once to restore both rectangles, formulas, reviews and document links. **Redo** moves them again. Use Copy for **Paste Special**.
- On the Mac, the pasteboard also provides [displayed values](CLIPBOARD_EXCHANGE.md). Pasting into a different app cannot erase the source. Moving between files is outside this workflow.

## What follows the cells

Suppose a report shows the table at **Budget!C2:D4**. Column D contains differences such as `=C2-B2`. Move the six cells to **Review!C3:D5**.

| Item | After the move |
|---|---|
| First difference | `=C3-'Budget'!B2`. C2 moved with its formula. B2 stayed behind. |
| Total in Budget | `=SUM('Review'!D3:D5)`. Inbound references follow the moved cells, including absolute and mixed references. |
| Report | Its table uses the new sheet and range. **Open source range** selects all six cells. The default title follows the range. A custom title stays as written. |
| Assistant | An attachment that overlaps the source is cleared. Attach the new range to use it again. A pending proposal based on the previous revision cannot apply. |
| Reviews | Notes and comment threads travel with the cells, including the replies and resolution. |
| Workbook | Watches, direct cell formatting, rich strings and supported name definitions travel with the cells. Row heights, column widths and axis defaults stay in place. |

A reference to an area that only partly overlaps the source keeps its original coordinates. Folio leaves strings such as `INDIRECT("A1")` alone. It expands shared formulas when moving only part of a group. A sheet-local name still resolves on its original sheet. A conflicting destination name can stop a move.

## Safety limits

The move needs a current local cut, the same workbook revision, and a destination cell or an equally sized rectangle within the grid. A replaced clipboard, stale proposal, canceled confirmation or failed layout cannot authorize deletion. The source and destination are committed together after measurement and calculation. Cutting again starts a new operation.

Folio refuses to split a live report range. It also stops on protected sheets and moves through merged areas, tables, saved PivotTable outputs, array formulas, data tables, filters, hyperlinks, scenario inputs, validation and conditional formats. Dependencies in charts, rules, table formulas, internal links and unsupported reference syntax can block a move. This workflow does not update external connections, calculate a fresh PivotTable or relocate drawing anchors. Use a copy to assess unfamiliar workbooks.

## Checks on 27 December 2026

- [Rust tests](../rust/src/sheet_move_tests.rs) exercise saved files, overlapping rectangles, names, notes, linked blocks, full and partial dependencies, rich strings, cancellation, reloading and failure paths.
- [Flutter tests](../test/move_cells_workspace_test.dart) exercise the menu and keyboard, a changed pasteboard, blank but linked destinations, a failed layout, Undo and Redo, and an old assistant proposal. The proposal runs through the local tool handler.
- Three Excel-created examples in the [local corpus](status/CORPUS.md) were moved into Sheet3, exported and reopened. The three notes in `SimpleWithComments.xlsx` moved to E6:E8. The shared series in `NewlineInFormulas.xlsx` still gave 3 in B3 and 89 in B10. The sum in `sample.xlsx` still gave 4,995 after moving its inputs to D6:D14. The original files stayed byte-identical.
- The Open XML SDK returned zero errors for all three originals, all three moved copies and the generated linked, overlapping and local-name examples. The separate rich-text fixture retained 13 pre-existing schema notices about custom test markup.
- [Packaged Mac exercise](NATIVE_CHECKS_2026-12.md#cut-and-paste-between-worksheets). Direct review in desktop Excel and Word remains open.

Run the focused checks from the native project folder with the [corpus](status/CORPUS.md) available for the opt-in case.

```sh
cargo test --locked --manifest-path rust/Cargo.toml --lib sheet_move_tests -- --include-ignored
cargo build --locked --manifest-path rust/Cargo.toml
FOLIO_CORE_PATH="$PWD/rust/target/debug/libfolio_core.dylib" flutter test --no-pub test/move_cells_workspace_test.dart
```
