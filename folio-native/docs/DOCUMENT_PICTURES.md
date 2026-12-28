# Pictures in a document

Click in a paragraph or select the words to replace. Choose **Insert picture** in the document toolbar and open a PNG, JPEG or GIF. A wide picture shrinks to the available text width. A smaller picture keeps its pixel size at 96 pixels per inch. The caret lands just after it. One **Undo** restores the replaced words and the previous file data.

**Copy** a selected picture to use it again. On a Mac, **Paste** also accepts a direct picture from the clipboard. Folio converts a TIFF-only screenshot to PNG. Paste as Plain Text ignores image data. Rich selections stay in the original editor. A single supported picture can travel between tabs as image data. A picture copied before Undo can be pasted again after Undo removes the source. Clipboard data includes the selected image only when the selection is a single picture.

Folio reads the first frame before it changes the document. Canceling, a changed selection, a changed document, invalid data or an oversized file leaves the document alone. Wait for the clipboard operation to finish before pasting again. A tracked Word document requires a separate recording workflow. Picture insertion is disabled for that workflow.

## What stays in the file

- Folio embeds the original PNG, JPEG or GIF in the DOCX package. The saved workspace carries the package. Rename or move the original picture file after inserting it if needed.
- Editing text next to a picture preserves its drawing, local namespaces, relationship, alt text, hyperlink and ScreenTip. Word keeps original alternate representations. An unedited source can be exported byte for byte.
- Deleting the last placement of newly inserted media drops its relationship and unshared bytes. Undo and Redo move between package versions. **Deletion is not redaction.** Imported source data, undo history, copies, backups and data referenced elsewhere may remain.
- The document, table cells and header or footer editors show available raster pictures. Inside a preserved Word block, a fallback chart image or a picture from a complex table is a read-only preview. Its position follows the text of that preview. Exact chart and table layout still needs a Word comparison.
- A missing relationship leaves the original Word block intact. Windows metafiles retain their data. An unsupported picture gets a placeholder. A visible picture that cannot be decoded blocks PDF export instead of producing an incomplete PDF. The PDF uses the first frame and includes a transparency mask when needed.

## Limits

Each inserted image is limited to 10 MiB, 32,768 pixels on either axis, 32 megapixels using binary units, and 128 MiB of decoded data. The existing 32 MiB Office package limit still applies. Page preview and PDF share a budget of 32 megapixels per snapshot with up to 8 megapixels per picture. Large frames are sampled down for those views. Original media in the saved Word file keeps its resolution.

The editor uses the document's current page settings for insertion. It does not reproduce all of Word's picture effects, crop, rotation, floating positions or text wrapping. Dragging in files and inserting directly into cell and header drafts remain separate work. See [W08](status/word.md) for the register and [corpus measurements](status/CORPUS.md#office-created-corpus-real-files) for the scope of the sample files.

## Reproduce the checks

From the native project on macOS, build the locked engine and run the test suites. The optional sample run needs the files in the [Office corpus manifest](status/office-corpus.tsv). The private pasteboard check does not read or write the general Mac clipboard.

```sh
cargo test --locked --manifest-path rust/Cargo.toml --lib -- docx_pictures_tests pdf_export_tests
cargo build --locked --release --manifest-path rust/Cargo.toml
flutter test test/document_pictures*test.dart test/document_clipboard_workspace_test.dart
python3 scripts/test_macos_clipboard.py
cargo test --locked --release --manifest-path rust/Cargo.toml --lib office_corpus -- --ignored --nocapture
python3 scripts/verification/measure_inline_pictures.py
FOLIO_PICTURE_SAMPLES="$PWD/build/office-corpus" flutter test test/document_pictures_render_test.dart
```

The [Mac exercise](NATIVE_CHECKS_2026-12.md#inline-pictures) uses `Picture study.docx`, `Picture study.xlsx`, `Picture study.folio`, `Picture study.pdf`, `before-Picture-study.folio` and `Folio badge.png`. To check a copy of those six files, run `python3 scripts/verification/verify_native_pictures.py "path to the folder" --name "Picture study"` with python-docx, openpyxl, pypdf and Pillow installed.
