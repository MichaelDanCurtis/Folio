# Moving and copying worksheets between workbooks

Right-click a worksheet tab or use its menu and choose **Move or copy to workbook…**. Copy is selected initially. Choose an open workspace or **New workbook**, pick a position and optionally enter a sheet name. Leave the name blank to get a free one such as **April (2)**. Review, then confirm. **Back** lets you change the choices. Cancelling leaves no new tab.

**Check the listed dependencies before confirming.** For example, April might add the reserve in `Rates!B2` to a total of 408. With a reserve of 10 in the source the result is 418. With a reserve of 50 in the destination the result becomes 458. A formula referring back to April itself follows the transferred sheet, even after a rename. There is no live link between files.

**Undo and saving.** A copy adds one Undo step to the destination. A move adds one to each file. Undo in the source to restore the original, then Undo in the destination to remove the transferred sheet. Save both files to keep a move. Auto-recovery is separate from saving an XLSX or Folio file.

## What travels

- Ordinary worksheet cells, formulas, inline and shared text, row and column formatting, merges, validation, supported conditional rules, tables, notes, supported comments and print ranges.
- Local names and the workbook names the sheet uses, including names reached through other definitions. Imported workbook definitions become local to that sheet. Existing names in the destination keep their meaning. Table names receive free names where needed.
- Font, fill, border, number format and conditional format records receive destination IDs. Where Folio can resolve different theme or indexed colors it preserves the source color. Japanese phonetic text keeps its font.

## Safety limits

A missing dependency, ambiguous name, external link or incompatible date system or iteration setting stops the operation. The same applies to protected sheets, charts, images, PivotTable relationships, controls, unsupported extensions and unfamiliar attachments. Use [Duplicate sheet](WORKSHEET_COPIES.md) for a copy within one file. A move must leave a visible sheet and cannot sever a linked report, a worksheet formula or a dependent name. A 3-D reference such as `SUM(Jan:Feb!A1)` prevents an insertion between its endpoints. Choose another position.

The engine checks both workbook versions and the approved plan, stages both changes and opens the generated packages before publishing either change. A new tab must be discoverable at restart. The destination recovery file must be written before the live source loses the sheet. If interrupted between recovery writes, the sheet may be in both files. This does not coordinate two separate user saves to disk.

## Automated checks

[Engine tests](../rust/src/sheet_transfer_tests.rs) cover name collisions, formulas, refusal paths, session order, recovery failure, shared strings and independent history. [Workspace tests](../test/sheet_transfer_workspace_test.dart) cover two open workbooks, a fresh file, a cancelled preview, obsolete approval, a failed session write, retry, restart and Undo in each tab.

The [independent reader](../scripts/verification/verify_sheet_transfers.py) checked 11 Apache POI sample copies with 202 populated cells, 49 formulas, three comments, three tables and seven conditional formatting ranges. It compared the other tabs after five moves. Undo restored the original five packages byte for byte and Redo reproduced the five edited packages. The Microsoft Open XML SDK reported no errors in any of the 11 received copies, five remaining workbooks or five redone packages. Five originals had pre-existing page or image settings errors. Byte-identical restoration preserves source defects. These file checks do not establish Excel display or calculation parity.

The [packaged Mac readback](../scripts/verification/verify_native_sheet_transfer.py) also compares the source and destination Folio files, XLSX formulas and cached values, and both DOCX reports. Use the April or May synthetic data described above.

## Reproduce

With the [Office corpus](status/CORPUS.md) downloaded, Flutter dependencies installed and Python 3.10+ with openpyxl 3.1.5, run from `folio-native`.

```sh
export FOLIO_TRANSFER_SAMPLES="$PWD/build/office-corpus"
export FOLIO_TRANSFER_OUTPUT="$(mktemp -d)"
cargo +1.98.1 test --locked --manifest-path rust/Cargo.toml --lib sheet_transfer -- --include-ignored
cargo +1.98.1 build --locked --manifest-path rust/Cargo.toml
FOLIO_CORE_PATH="$PWD/rust/target/debug/libfolio_core.dylib" \
  flutter test --no-pub test/sheet_transfer_workspace_test.dart
python3 scripts/verification/verify_sheet_transfers.py "$FOLIO_TRANSFER_OUTPUT" --samples "$FOLIO_TRANSFER_SAMPLES"
dotnet run --project scripts/verification/openxml -- \
  "$FOLIO_TRANSFER_OUTPUT"/office-*.xlsx "$FOLIO_TRANSFER_OUTPUT"/remaining-*.xlsx \
  "$FOLIO_TRANSFER_OUTPUT"/redone-*.xlsx
```
