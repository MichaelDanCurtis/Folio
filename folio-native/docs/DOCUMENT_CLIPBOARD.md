# Copy a formatted selection

Use **Command+C**, **Command+X** and **Command+V** in the Mac document editor or use the editing commands in the right-click menu. To leave the source formatting behind, use **Shift+Command+V** or **Paste as Plain Text**. Undo and Redo work on the resulting document edit.

## Inside Folio

The active editor keeps the selected document fragment in memory. Pasting in that workspace preserves formatting, tables and live workbook blocks. A private identifier, the Mac pasteboard change count and the current document session must all match. Recopying identical words in another application cannot resurrect a previous selection or link.

Cut starts with a copy. The original is removed only after macOS confirms the write and Folio verifies the document, selection and edit state. Changing the selection while the copy is pending leaves the original in place. An outstanding paste also checks its destination after the clipboard read and again after converting the content. A failed operation leaves the editor available to retry.

When you select a complete heading or list line, Folio keeps its paragraph style even at the end of the document. Paste onto an empty line to keep that style. Paste partway through a sentence to keep the destination paragraph style. The right-click menu only offers Cut and Copy for a selection.

## Text backgrounds

Folio keeps a Word [highlighter and its underlying shading](DOCUMENT_HOME.md) separate on formatted text. In HTML, a marked span can carry both colors. RTF can carry the visible one. Other editors may flatten the two layers when copying or pasting.

## Between editors

- **Document to another app.** Folio publishes UTF-8 HTML, plain text and, when AppKit can encode it within the size limit, RTF. Only the selected display content and supported formatting are published. The private identifier has no document data. A linked workbook block becomes a snapshot of displayed values outside its workspace. Folio keeps the underlying workbook, source formulas, revision metadata and attachment paths private.
- **Another app to a document.** Folio prefers HTML, then RTF, then text. Supported inline formatting includes bold, italic, underline, strikeout, font family and size, colors and web or email links. HTML also supports common headings, ordered and unordered lists, alignment and rectangular tables. Pasting a supported table creates an editable document table with new row identities.
- **Worksheet to document.** Copy a rectangle and paste into a paragraph. A static table is useful for sharing a snapshot. Choose **Workbook data** to insert a live source instead. To move the source of a live table, see [moving cells](CUT_AND_PASTE.md).
- **Worksheet exchange.** See [HTML, TSV and RTF](CLIPBOARD_EXCHANGE.md). Tabbed RTF transfers displayed values. A formula-like value from a rich clipboard is pasted literally.

## Limits

This implementation targets the Mac desktop. It reads the first pasteboard item as a unit. RTF and HTML transfer text and common formatting. Neither representation guarantees an exact page layout. Content from other apps cannot inject live Folio objects. The HTML reader traverses text and approved elements without rendering a page. It ignores embedded scripts, images and hidden elements, external styles, and unsupported attributes. It does not resolve file paths or open links. Complex numbering, embedded files, floating objects and arbitrary CSS are outside the supported subset.

The rich document path is limited to 2 MB and 20,000 runs. The table reader accepts up to 10,000 cells, at most 1,000 rows and at most 1,000 columns. Nested, merged or irregular tables and RTF containing pictures or embedded objects can stop a rich paste. Try **Paste as Plain Text** when another app provides readable text. A single selected [inline picture](DOCUMENT_PICTURES.md) also supplies the original supported image bytes. Paste can read a standalone PNG, JPEG, GIF or TIFF from another Mac app. For mixed selections, public text includes labels for images and note references. Table cells in the exported HTML carry displayed text. RTF uses tabs and line breaks for cell values.

## Reproduce

Run these checks in the native project folder on macOS. The AppKit script creates its own disposable pasteboards and leaves the general clipboard alone.

```sh
python3 scripts/test_macos_clipboard.py
cargo build --locked --manifest-path rust/Cargo.toml
FOLIO_CORE_PATH="$PWD/rust/target/debug/libfolio_core.dylib" \
  flutter test --no-pub test/document_clipboard_format_test.dart \
  test/document_clipboard_workspace_test.dart test/bookmark_paste_table_workspace_test.dart \
  test/clipboard_table_test.dart test/clipboard_workspace_test.dart
```

Set `FOLIO_CLIPBOARD_SAMPLE` to a fresh output path ending in `.docx` to keep the generated test document. Its first paragraph reads “Totals”. The next block is an editable two-by-two table. The final paragraph includes an italic compass symbol in Georgia, 15 pt, color `#ABCDEF`. The number 125 in the table is bold.

[Packaged Mac checks](NATIVE_CHECKS_2026-12.md#formatted-clipboard) and [validation](../VALIDATION.md) document the evidence for D03.04, D03.05 and X01.11. Direct clipboard exchange with the reference versions of Word and Excel remains open.
