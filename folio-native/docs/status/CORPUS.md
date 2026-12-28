# Fixture corpus

## Existing fixtures

The 57 tracked files in `test/fixtures` include 25 DOCX and 26 XLSX files, three JSON files, two notes and a fake App Server. The Office packages are synthetic. They include Folio’s generated fixtures and [two Microsoft Open XML SDK edits](../DAILY_WORKFLOW.md#independent-edits-and-reimport). They exercise the importers and exporters against OOXML and independent readers. None is evidence of a current Word or Excel desktop save. The separate 387-file Office corpus is described below.

| Fixture | Child IDs exercised | Used by (examples) |
|---|---|---|
| `source.docx`, `source.xlsx` | W16.01, X17.01, W04.07, X10.04, X07.03 | Many engine and workspace tests; fuzz corpus |
| `word-paragraphs.docx` | W01.04, W01.05 | `docx_paragraph_tests.rs`, `document_paragraph_workspace_test.dart` |
| `word-tabs.docx`, `word-tabs-relocated.docx` | W01.06 | `docx_tabs_tests.rs`, `document_tabs_workspace_test.dart` |
| `numbering.docx`, `numbering-prefixed.docx` | W03.01–W03.03 | `document_numbering_workspace_test.dart` |
| `word-named-styles.docx`, `word-missing-headings.docx`, `word-outline-levels.docx` | W02.01–W02.04, W03.07 | Named-style, built-in style and outline tests |
| `word-tables.docx`, `word-tables-prefixed.docx` | W07.01–W07.05, W07.08 | `docx_table_tests.rs`, `document_table_workspace_test.dart` |
| `word-conversion.docx`, `word-row-conversion.docx` | W07.10 | Table conversion tests |
| `table-headers.docx` | W07.12 | `document_table_headers_workspace_test.dart` |
| `page-sections.docx`, `section-breaks.docx`, `headers-sections.docx`, `page-preview.docx` | W05.01–W05.02, W06.01–W06.04, W05.06 | Page setup, section, header and preview tests |
| `column-balance-source.docx`, `column-balance-disabled.docx` | W05.04–W05.05 | `docx_page_setup_tests.rs` |
| `revisions.docx`, `moved-revisions.docx`, `tracked-recording.docx` | W13.03–W13.06 | Revision, move and recording tests |
| `styles.xlsx`, `styles-prefixed.xlsx`, `alignment.xlsx`, `rich-text.xlsx`, `escaped-strings.xlsx` | X04.01–X04.03 | Style, alignment and string tests |
| `number-formats.xlsx`, `number-formats-1904.xlsx` | X04.04–X04.05 | `number_format_tests.rs` |
| `date-system-1900.xlsx`, `date-system-1904.xlsx`, `date-systems.json`, `early-dates.xlsx`, `early-dates.json` | X08.06–X08.07 | Date system and early-date tests |
| `error-types.xlsx`, `error-types-structure.xlsx` | X08.05, X17.02 | `error_type_tests.rs` |
| `fill.xlsx`, `fill-prefixed.xlsx` | X01.12 | `sheet_fill_tests.rs` |
| `clipboard.xlsx` | X01.07 | `clipboard_workspace_test.dart` |
| `structure.xlsx` | X03.01, X03.05 | Structure, error and file-state tests |
| `geometry.xlsx`, `autofit.xlsx`, `column-autofit.xlsx`, `row-reflow.xlsx` | X03.02–X03.04 | Geometry, AutoFit and reflow tests |
| `range-sort.xlsx`, `filter-prefixed.xlsx`, `tables.xlsx` | X06.01–X06.05 | Sort, filter and table tests |
| `daily-exchange/Edited.docx`, `daily-exchange/Edited.xlsx` | W03.01, W13.01, X06.02, X07.01, X17.02 | `daily_workflow_test.dart` checks a second comment, an edited list, cleared filters and 39 recalculated values |
| `views.xlsx` | X05.01, X15.01 | Sheet view and review tests |

The `-prefixed` variants use unusual namespace prefixes, so importers can't rely on the conventional `w:` and `x:` spellings. The fuzz test (`rust/src/fuzz_tests.rs`) mutates files from the fixture set.

## Comparison files still needed

These are needed for the "Office compared" state and for the M1 daily-workflow scenario (ROADMAP §6). Every file must be **created and saved in the recorded Word/Excel build** ([OFFICE_BASELINE](OFFICE_BASELINE.md)), then committed with its build and hash. All are blocked on the Office installs.

| File | Created in | Covers | Why |
|---|---|---|---|
| `office/report-12-page.docx` | Word | W01, W02, W03, W05, W06, W07, W12, W13 | The daily-workflow report: styles, lists, tables, headers, comments, 12 pages |
| `office/budget-5-sheet.xlsx` | Excel | X01, X03, X04, X06, X07, X08 | The daily-workflow budget: formulas, formats, validation, sort/filter, 5 sheets |
| `office/pagination-set/*.docx` | Word | W05.06, W05.08, W07.12–W07.13 | Page count and break positions compared with Word's own pagination (exported PDFs kept) |
| `office/functions-reference.xlsx` | Excel | X08.01–X08.02 | One sheet per function category with Excel's cached results, for the differential function corpus |
| `office/formats-matrix/*` | Word/Excel | W16, X17 | One file per format (DOCM, DOTM, RTF, ODT, XLSM, XLSB, XLS, ODS, CSV variants) for the compatibility matrix |
| `office/large-analytical.xlsx` | Excel | X19.04, D09.05 | The 20-sheet, 100k-cell analytical model, with charts, pivots and names (ROADMAP §6) |
| `office/roundtrip/*` | Folio → Office → Folio | W16.01, X17.01 | Folio exports, then edited and saved in Office, to check round trips in both directions |

## Office-created corpus (real files)

387 files saved by Microsoft Word and Excel themselves: Excel 2007–2016 on Windows and Mac, Excel Online, and Word 2007–2016. They come from Apache POI's test data (Apache License 2.0) at a pinned commit. They aren't committed. [office-corpus.tsv](office-corpus.tsv) lists each file's hash and the application that saved it (from its `docProps/app.xml`).

To fetch the files and run the checks:

    python3 scripts/verification/fetch_office_corpus.py
    cd rust && cargo test --release office_corpus -- --ignored --nocapture

What `office_corpus_tests.rs` checks for each file:
- import succeeds, with no panic;
- exporting and reimporting leaves the projection unchanged;
- for workbooks, every non-volatile formula's recomputed value matches Excel's cached result;
- for documents, the words match the words in Word's own XML.

The cached-value comparison is real Excel output. It counts as differential evidence for the calculation children, per file and Excel build.

### Results on 2026-12-27

All 387 hashes matched the pinned list. The before column was measured on the starting checkout for this package. The previous written summary counted one more formula mismatch than that checkout.

| Check | Starting checkout | Updated engine |
|---|---:|---:|
| DOCX opened | 92 of 96 | 94 of 96 |
| DOCX with unchanged projected data after export and reimport | 92 of 92 | 94 of 94 |
| DOCX with at least 99% word overlap | 78 of 92 | 88 of 94 |
| XLSX opened | 282 of 291 | 282 of 291 |
| XLSX with unchanged projected data after export and reimport | 282 of 282 | 282 of 282 |
| Excel cached results matched | 23,090 of 23,120 | 23,102 of 23,120 |
| Files with one or more formula differences | 6 | 2 |

The projection covers what Folio reads. Stability does not establish identical layout, preserved behavior of every object, or successful opening in the current desktop Office applications. Word overlap counts the common words with duplicates and divides by the larger word count. It does not measure word order or typography.

**Word.** The engine now distinguishes paragraph tab stops from typed tabs, handles automatic spacing, and repairs adjacent plain body elements during editing. `Bug54849.docx` and `MultipleBodyBug.docx` now open with full word overlap. Read-only previews preserve paragraph boundaries and avoid repeating alternative representations of the same shape. Original XML remains available for unsupported objects. The [picture inventory](../../scripts/verification/measure_inline_pictures.py) counts the original XML and the editor content separately. The earlier count of 56 body pictures included eight charts.

| Word area | Original inline objects | Pictures represented in Folio | Decoded first frames |
| --- | ---: | ---: | ---: |
| Main document | 56 | 48 | 45 |
| Headers and footers | 11 | 11 | 11 |

The body contains 20 PNG, 13 JPEG, 12 GIF and three Windows metafiles. All 18 pictures in body tables decode. Four body pictures and one header or footer picture use a read-only preview of a preserved block. The three metafiles stay in the package with placeholders. The count excludes 15 floating body objects, of which two contain pictures, and three floating header or footer objects. The [picture checks](../DOCUMENT_PICTURES.md) measure image decoding and page output separately. A repeated header can appear on multiple pages. A first-page or even-page variant may never appear.

Six documents fall below 99%. Tracked changes affect `58067.docx`, `Tika-792.docx` and `delins.docx`. The body text comparison does not consistently count text boxes visible in Folio. Review `60316.docx`, `WordWithAttachments.docx` and `shapes-with-text.docx` in Word. In particular, the attachment document dropped from 99.1% to 97.4% as more shape text became visible. Keep these discrepancies in the published results.

**Excel.** The engine supports union and intersection reference operators, including multi-area arguments, disjoint ranges and audits of literal references. It also handles the tested legacy cases for T, MODE and SUMPRODUCT. [Engine tests](../../rust/src/legacy_formula_tests.rs) and [audit tests](../../rust/src/formula_audit_tests.rs) record the boundaries.

The next run improved the match count from 23,099 to 23,102 with unchanged import and round-trip outcomes. `FormulaEvalTestData_Copy.xlsx` now matches on the two [SUMIF](https://support.microsoft.com/en-us/excel/functions/sumif-function) and [LOOKUP](https://support.microsoft.com/en-us/excel/functions/lookup-function) examples. The latter has an exact match on an unsorted row. Other approximate searches still require sorted input.

[GETPIVOTDATA](https://support.microsoft.com/en-us/excel/functions/getpivotdata-function) reads saved worksheet values in `54436.xlsx` and both tables in `ExcelPivotTableSample.xlsx`. The [tests](../../rust/src/xlsx_pivots_tests.rs) cover typed labels, grand totals, aliases, sheet references, ambiguous items, write protection and retained OOXML parts. To run the additional real-file check use `cargo test --release xlsx_pivots_tests -- --include-ignored` in `rust/` after fetching the files. One measure and at most one row and column field are supported. Source edits need a refresh in Excel. Grouped fields, extra measures and queries by report filter are outside this scope.

| Workbook | Differences | Remaining investigation |
|---|---:|---|
| `clone_sheet.xlsx` | 16 | Formulas such as `L10-(-4,3)` use a comma where the file format expects a decimal point. Formulas → Error Checking offers corrections for review. [The Flutter test](../../test/formula_problems_workspace_test.dart) applied all 16 to a copy and verified the saved results. The original stays in the strict count. |
| `57535.xlsx` | 2 | Iteration converges within the workbook setting. Strict cached results differ by about 0.00007326 each. |

**Circular formulas.** The workbook in `57535.xlsx` enables iteration. Folio starts at zero and uses sheet, row and column order. After five steps the largest change was 0.00066. E5 and E6 reached 1.33326 and 7.33326. Excel saved 1.33333326 and 7.33333326. The comparison retains both differences. The report records iteration settings and convergence separately. [Microsoft describes the default limits](https://support.microsoft.com/en-gb/excel/remove-or-allow-a-circular-reference-in-excel) and [how Office uses the change threshold](https://learn.microsoft.com/en-us/openspecs/office_standards/ms-oi29500/9a86ba92-3c7d-4538-a7ae-4c262aab614d).

Under **Formulas → Calculation Options** the user can visit the first loop, enable or disable iteration, and set the workbook's limits. The status bar distinguishes convergence, a step limit and unsupported loops. A step limit leaves the last numeric values visible. Dynamic references, array formulas, ranges, names, conditional expressions and volatile calculations in loops remain outside the supported subset. The [round-trip test](../../rust/src/iteration_tests.rs) changes an input and checks both the saved and recalculated values on a copy. Run `cargo test --release iteration_tests -- --include-ignored` from `rust/` after fetching the samples.

**Refusals.** Three files contain a DTD, three have a bad checksum, and five exceed the 32 MB workspace limit. The first two categories each contain one Word file and two Excel files. All five large workspaces are Excel files. No reader protections were relaxed.

The run writes `build/office-corpus-report.json`. Keep the complete per-file report beside the comparison results.
