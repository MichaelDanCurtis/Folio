# M1 daily report and budget

The automated scenario uses the Flutter workspace, a real Rust session per tab, a temporary data directory and files on disk. It targets the macOS interaction model. The file chooser, security grants and system clipboard are substituted. The test builds the repeated monthly sections and enters the batch of cells through normal workspace mutations. The [packaged Mac run](NATIVE_CHECKS_2026-12.md) separately exercised the native dialogs, keyboard input, worksheet controls and PDF export. Full ribbon coverage, VoiceOver, physical printing and reference Office are still open.

## What the test proves

1. Type part of a sentence, paste its ending, bold a misspelled word and use a secondary mouse click. Check the position of the divider and click the correction. Undo and Redo restore the exact rich text.
2. Create one page per month with a heading, a budget table and two follow-up items. Attach one comment to the corrected word. Check all twelve preview pages, save the document as DOCX and export the PDF.
3. In a new tab, create Summary, Sales, Payroll, Facilities and Other. Enter twelve months of plans and actuals, with Sales initially reversed. Sort by month and check that January net income changes from 5,900 to 4,800. Filter Sales to the first quarter. Reject an invalid whole number and verify the engine revision and original value are unchanged.
4. Save the workbook as XLSX. Quit and recreate the application widget and engine sessions. Verify the active worksheet, clean tabs, keyboard focus, bindings, monthly figures, annual plan of 60,000, net of 44,400 and variance of −15,600.
5. Close the restored tabs, open the exported Office files from disk and check them again. This separates restore from import. The formula and text checks use expected values independent of Folio's output.

The preview and PDF use the same paragraph list counters. Before this check, long paragraphs and tables moved the markers away from their text, leaving just one bullet on twelve pages. The layout tests also cover multilevel numbering through prose and tables, a multi-page cell and a shared read-only review view. Exact hanging indents and marker typography still need a Word comparison.

## Reproduce

From `folio-native`, after setting up the pinned toolchains and Flutter dependencies, use a fresh destination. The test never overwrites an existing output directory.

```sh
cargo build --release --locked --manifest-path rust/Cargo.toml
mkdir -p build
out="$(mktemp -d "$PWD/build/m1.XXXXXX")"
FOLIO_DAILY_OUTPUT="$out/files" flutter test --no-pub test/daily_workflow_test.dart
python3 -m venv "$out/readers"
"$out/readers/bin/python" -m pip install python-docx==1.2.0 openpyxl==3.1.5 pypdf==7.4.2
"$out/readers/bin/python" scripts/verification/verify_daily_workflow.py "$out/files"
dotnet build scripts/verification/openxml -c Release --artifacts-path "$out/openxml"
dotnet "$out/openxml/bin/FolioOpenXml/release/FolioOpenXml.dll" \
  "$out/files/Report.docx" "$out/files/Budget.xlsx"
```

The independent reader checks the ZIP checksums, the exact comment location, the bold word, page breaks, 12 tables, 24 list items, both bullet markers beside the correct tasks on every PDF page, all 39 formulas and their cached results, row visibility, input rules and each PDF page. It prints SHA-256 hashes and verifies the originals stay unchanged. openpyxl warns that saving through it would remove Folio's optional worksheet visibility extension. The reader opens the workbook without saving it.

The 2026-12-27 run passed all these checks. Microsoft's Open XML SDK reported zero Microsoft 365 schema errors for both exports. Flutter test fonts affect line wrapping. The PDF check covers page breaks and extractable content only.

## Independent edits and reimport

The Microsoft Open XML SDK 3.5.1 writes copies of both files. It changes a December list item, adds a second comment, clears the Sales filter and changes Sales C13 from 21,200 to 21,300. It deliberately removes the cached results of all 39 Summary formulas. The previous Folio visibility metadata remains in the file, so reimport must prefer the current filter over the stale record.

The SDK validated both edited files against the Microsoft 365 schema with zero errors. Reopening them in Folio restored the two comments, the edited list, 12 pages, five sheets, visible Sales rows and input validation. Folio recalculated December net to 2,700, annual net to 44,500 and variance to −15,500. Neither input changed during the test. The two synthetic files under `test/fixtures/daily-exchange` are the regression fixtures.

After the commands above, use a new output directory for the copies.

```sh
dotnet "$out/openxml/bin/FolioOpenXml/release/FolioOpenXml.dll" \
  --edit-daily-copies "$out/files" "$out/edited"
FOLIO_EDITED_INPUT="$out/edited" FOLIO_CORE_PATH="$PWD/rust/target/release/libfolio_core.dylib" \
  flutter test --no-pub test/daily_workflow_test.dart --plain-name 'M1 Microsoft Open XML'
```

A separate experiment with openpyxl 3.1.5 dropped the visibility extension and introduced one schema error in its new default font. That experiment is excluded from the fixtures. The original Folio workbook passed validation.

## Office comparison still required

Record the [Office baseline](status/OFFICE_BASELINE.md). Open copies in Word and Excel. Check for repair prompts, layout differences, the comment range, individual table cells, filter and validation dialogs, and recalculated totals. In Word, reply to the comment and edit the December follow-up. In Excel, clear the filter and change Sales C13 from 21,200 to 21,300. Expect December net of 2,700, annual net of 44,500 and variance of −15,500. Save as new files and open both in Folio. Compare print previews, PDF output, focus and accessibility separately. Keep the original files and record Office build numbers and hashes for the return files.
