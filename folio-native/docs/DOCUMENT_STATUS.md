# Working with long documents

The bottom bar follows the active document. These commands leave text, formatting, revision history and file state alone.

| Task | How it works |
|---|---|
| Go to a print page | Click **Page 2 of 8** or press **Ctrl+Alt+G**. Enter an absolute page number. Press Return to place the caret or choose **Preview** to inspect the page without moving it. Escape cancels. |
| Count words | The bar counts the body, including table cells. Select text to see its count alongside the total. Click the count or press **Ctrl+Shift+G** to see characters, paragraphs and, for the whole document, print pages and lines. The checkbox adds text boxes and notes. |
| Change spelling rules | Click the language code and choose US, UK, Canadian, Australian or Indian English. This preference applies to all open tabs and survives restart. It does not assign a language to a Word text run. |
| Change the view | **Draft** uses the width available beside the assistant. **Continuous page view** restores paper margins. Both keep the selection. **Preview print pages** opens the current page when its position is known. |
| Change magnification | Use the slider, plus and minus, or the percentage menu. **Whole Page** and **Page Width** switch out of Draft, then fit the editor's paper. |
| Inspect spaces and breaks | Use **¶** on Home or press **Ctrl+Shift+8** or **Command+Shift+8**. The marks are overlays. They never enter saved or copied text. |

## What the numbers mean

Print page numbers are physical positions from [Folio's page layout](PAGINATION.md). A section's printed label can restart or use Roman numerals. The editor remains continuous. The counter follows the active end of the selection. Layout runs after a 600 ms pause. Documents with more than 60,000 editor positions or 10,000 body words wait for **Count pages**. A new edit, document, inactive tab or layout language invalidates the old result. Moving the caret alone searches the page positions already measured.

A list marker consumes no editor positions. A field, note reference, picture or line break consumes one. The first editable position on a page can follow a continued table. A blank page or a table-only continuation opens in preview. An ambiguous conversion to DOCX leaves page numbers available for preview but disables unsafe caret jumps. A leading **≈** means the iterative layout did not settle. If printing is unavailable the word and character counts still work.

Counts use whitespace-separated words and grapheme clusters. Runs split by formatting form one word. Manual breaks separate words within a paragraph. Selecting a table includes all its cells. The selection counts only body text. A whole-document check includes the current note text, even before export. Repeated references to the same imported note count once. Deleted references disappear from the count. Folio uses one representation of each supported text box and keeps ordinary text around it in the body count. Older Folio recovery files can have only the combined shape preview. Reopen the original DOCX to separate those two counts.

A line count covers laid-out document content. Selection line counts, paginated editing, line-by-line note layout, language-specific word segmentation and comparison against Word remain open.

## Verification

Run the focused tests with the [desktop setup](DESKTOP_TESTS.md).

```sh
flutter test --no-pub test/document_status_workspace_test.dart \
  test/document_page_index_test.dart test/document_page_layout_test.dart \
  test/document_word_count_test.dart test/document_word_count_workspace_test.dart
cargo test --locked --manifest-path rust/Cargo.toml --lib -- docx_note docx_fields_tests::read_only
```

The [packaged check](NATIVE_CHECKS_2026-12.md#document-status-and-proofing) uses a three-page report. The [readback script](../scripts/verification/verify_document_status.py) checks the document, note, visible table, companion budget and correction independently.
