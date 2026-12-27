# Worksheet tabs and text export

In workbook view, **Add sheet** appends a blank sheet with the first unused name in the sequence Sheet 1, Sheet 2 and so on. Folio selects it immediately. Undo removes it, Redo restores it and saving as XLSX preserves both sheets. The existing limit is 30 sheets. Duplicating a sheet is a separate command.

## Export a single sheet

1. Select a worksheet and choose **File → Export sheet as CSV or TSV…**.
2. Review the sheet name. Choose a comma, semicolon or tab separator. Choose UTF-8 with a byte order mark for Excel or clear the option for UTF-8 without it.
3. The default text protection adds an apostrophe before a string whose first significant character is `=`, `+`, `-` or `@`. This changes the exported text. A numeric negative remains a number. Turn this off only when the original strings are needed and the source is trusted.
4. Choose a destination. Cancel in either dialog to leave the destination untouched. Export never clears the unsaved workbook flag, replaces its Save destination or adds a step to Undo.

The export includes every row in the occupied rectangle, including hidden or filtered rows and spilled results beyond the input range. It writes calculation results, Boolean values, error text and date serials. The decimal separator is a period. It quotes fields containing the chosen separator, quotes or line breaks and doubles embedded quotes. Rows use CRLF. Empty trailing fields inside the rectangle are preserved. A completely empty sheet has no rows. Rectangles over two million cells and outputs over 128 MB are refused before writing. Switch to XLSX to retain formulas, formatting, comments and additional sheets.

The [Mac check](NATIVE_CHECKS_2026-12.md) verified a new worksheet, a quoted text export, Save As and a second save after restarting. Excel and locale-specific comparisons remain open.

## Repeatable checks

```sh
cargo +1.98.1 test --locked --manifest-path rust/Cargo.toml --lib workspace::csv
FOLIO_CORE_PATH="$PWD/rust/target/release/libfolio_core.dylib" flutter test --no-pub test/csv_export_test.dart
python3 scripts/test_macos_file_menu.py
```

The Flutter tests use a real engine and temporary files with a substituted file picker. They cover creating a worksheet from the tabs, Undo and Redo, XLSX reimport, both export cancellation points, each separator, UTF-8 options, special characters, negative numbers and protecting formula-like strings. The Rust checks add sparse bounds, stale revision and invalid destination checks, array spills, Boolean values, errors and multiline fields. The AppKit check exercises menu switching in memory. A reference Excel import and locale comparison remain open.
