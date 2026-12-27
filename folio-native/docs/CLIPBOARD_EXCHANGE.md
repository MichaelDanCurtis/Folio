# Copying cells between Mac apps

To move cells within one workbook, see [Cut and Paste](CUT_AND_PASTE.md).

Select a rectangle in Folio and press Command+C. Paste into another spreadsheet or a rich-text editor. The Mac pasteboard holds the displayed cell values as plain text and tab-separated text. For up to 10,000 cells and 2 MB of markup, it also offers a UTF-8 HTML table. When AppKit can encode the tabbed selection within 2 MB it also offers RTF. Line breaks, quotes, tabs, empty cells and Unicode are supported. A private identifier lets the same Folio workspace restore a richer snapshot. Formulas, source paths, unselected cells and attached files are excluded from the HTML.

When pasting into Folio, a local snapshot takes precedence. Otherwise Folio prefers explicit tab-separated text, then a single rectangular HTML table, RTF text with tabs and finally plain text. **Paste text** skips HTML and the local snapshot. It also offers a way to use the text version when the source has merged cells.

- A table supplies values only. Pasted HTML never loads images, opens links, runs scripts or imports formula attributes. A displayed value starting with an equals sign is pasted as literal text. Explicit TSV and plain text retain the existing spreadsheet entry rules. Choose Paste Special → Values to keep leading equals signs literal for that text.
- A merged, nested, ragged or oversized table stops before the sheet changes. Copy a smaller rectangle or use Paste text. HTML and plain text can differ. Check the source before sharing sensitive material.
- RTF with tab-separated columns and line-separated rows transfers displayed values. Formatting from an external worksheet, embedded objects, merged tables and arbitrary CSS are outside this workflow. See [document transfers](DOCUMENT_CLIPBOARD.md) for rich paragraphs and editable HTML tables.

## Evidence on 2026-12-27

`scripts/test_macos_clipboard.py` uses AppKit with a private, disposable pasteboard. It checks the public formats and private identifier, size handling, fallback and separation of pasteboard items. It never reads or writes the general pasteboard. The Rust snapshot tests cover escaped display values and large-range fallback. `test/clipboard_table_test.dart` covers the parser and format choices. `test/clipboard_workspace_test.dart` takes a table from the platform channel through the real engine and checks the destination cells, history and the plain-text alternative.

For native testing, launch a single packaged build with `FOLIO_PRIVATE_CLIPBOARD=1` and an absolute `FOLIO_TEST_DATA` folder. The worksheet and document commands share a disposable named pasteboard for the window. This lets the test paste a rectangle directly into an editable paragraph. Other native text fields and system shortcuts still use their usual clipboard. The automated AppKit check verifies that private sessions are independent and that either flag by itself leaves normal behavior in place.

The [formatted clipboard checks](NATIVE_CHECKS_2026-12.md#formatted-clipboard) cover D03.05 and X01.11. Neither has been compared to the reference versions of Word or Excel.
