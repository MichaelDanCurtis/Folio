# Folio status register

The latest implementation evidence is from 2027-01-01. Older entries retain their original test dates. The detailed register is in [status/](status/README.md): 46 families, each split into bounded child requirements with a state and evidence. [PARITY.md](../PARITY.md) keeps the family map and release history; [VALIDATION.md](../VALIDATION.md) keeps the evidence.

**Outcome so far: 0 of 46 families accepted, and 0 of 20 additional AI features accepted.** No child requirement is "Office compared" yet, because the Office reference baseline has not been recorded ([OFFICE_BASELINE](status/OFFICE_BASELINE.md)).

The [December Mac checks](NATIVE_CHECKS_2026-12.md) cover the [daily report and budget](DAILY_WORKFLOW.md), recovery, local proofing and PDF export. The [connected report](ASSISTANT_REVIEW.md) includes live provider evidence in the Flutter test harness.

## Counts by family and state

States are defined in [status/README](status/README.md). `test/status_register_test.dart` fails if this table disagrees with the register.

| Family | Name | Specified | Implemented | Automated verified | Native verified | Office compared | Accepted | Total |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| D01 | [Desktop application, windows and Office-like interaction](status/desktop.md#d01-desktop-application-windows-and-office-like-interaction) | 5 | 0 | 0 | 8 | 0 | 0 | 13 |
| D02 | [Files: new, open, save, recent, templates, autosave and recovery](status/desktop.md#d02-files-new-open-save-recent-templates-autosave-and-recovery) | 4 | 0 | 3 | 10 | 0 | 0 | 17 |
| D03 | [Clipboard, drag and drop, undo/redo and shortcuts](status/desktop.md#d03-clipboard-drag-and-drop-undoredo-and-shortcuts) | 2 | 0 | 1 | 7 | 0 | 0 | 10 |
| D04 | [Accessibility, zoom and localization](status/desktop.md#d04-accessibility-zoom-and-localization) | 8 | 0 | 2 | 1 | 0 | 0 | 11 |
| D05 | [Printing, page setup and PDF](status/desktop.md#d05-printing-page-setup-and-pdf) | 4 | 0 | 0 | 3 | 0 | 0 | 7 |
| D06 | [Security, protection, encryption and trusted automation](status/desktop.md#d06-security-protection-encryption-and-trusted-automation) | 5 | 0 | 2 | 0 | 0 | 0 | 7 |
| D07 | [Collaboration, sharing and conflict recovery](status/desktop.md#d07-collaboration-sharing-and-conflict-recovery) | 3 | 0 | 2 | 0 | 0 | 0 | 5 |
| D08 | [Packaging, updates and distribution](status/desktop.md#d08-packaging-updates-and-distribution) | 4 | 1 | 1 | 1 | 0 | 0 | 7 |
| D09 | [Performance, resources, lifecycle and cancellation](status/desktop.md#d09-performance-resources-lifecycle-and-cancellation) | 5 | 0 | 3 | 2 | 0 | 0 | 10 |
| D10 | [Extensibility, automation and assistant integration](status/desktop.md#d10-extensibility-automation-and-assistant-integration) | 3 | 0 | 5 | 0 | 0 | 0 | 8 |
| W01 | [Rich text, fonts, symbols and paragraph formatting](status/word.md#w01-rich-text-fonts-symbols-and-paragraph-formatting) | 8 | 0 | 1 | 6 | 0 | 0 | 15 |
| W02 | [Styles, themes and templates](status/word.md#w02-styles-themes-and-templates) | 5 | 0 | 1 | 4 | 0 | 0 | 10 |
| W03 | [Lists and outline numbering](status/word.md#w03-lists-and-outline-numbering) | 3 | 0 | 1 | 3 | 0 | 0 | 7 |
| W04 | [Find, replace, navigation and bookmarks](status/word.md#w04-find-replace-navigation-and-bookmarks) | 5 | 0 | 1 | 2 | 0 | 0 | 8 |
| W05 | [Page layout: sections, margins, columns and breaking](status/word.md#w05-page-layout-sections-margins-columns-and-breaking) | 5 | 0 | 2 | 4 | 0 | 0 | 11 |
| W06 | [Headers, footers, page numbers and backgrounds](status/word.md#w06-headers-footers-page-numbers-and-backgrounds) | 3 | 0 | 0 | 4 | 0 | 0 | 7 |
| W07 | [Tables](status/word.md#w07-tables) | 4 | 0 | 1 | 10 | 0 | 0 | 15 |
| W08 | [Pictures, shapes, text boxes, SmartArt and charts](status/word.md#w08-pictures-shapes-text-boxes-smartart-and-charts) | 5 | 0 | 1 | 2 | 0 | 0 | 8 |
| W09 | [Equations, embedded objects, media and content controls](status/word.md#w09-equations-embedded-objects-media-and-content-controls) | 5 | 0 | 0 | 0 | 0 | 0 | 5 |
| W10 | [Fields, captions, cross-references, TOC and indexes](status/word.md#w10-fields-captions-cross-references-toc-and-indexes) | 3 | 0 | 1 | 4 | 0 | 0 | 8 |
| W11 | [Footnotes, endnotes, citations and bibliography](status/word.md#w11-footnotes-endnotes-citations-and-bibliography) | 4 | 0 | 1 | 0 | 0 | 0 | 5 |
| W12 | [Proofing](status/word.md#w12-proofing) | 4 | 0 | 2 | 4 | 0 | 0 | 10 |
| W13 | [Comments, track changes, compare and merge](status/word.md#w13-comments-track-changes-compare-and-merge) | 3 | 0 | 3 | 3 | 0 | 0 | 9 |
| W14 | [Mail merge, labels and envelopes](status/word.md#w14-mail-merge-labels-and-envelopes) | 4 | 0 | 0 | 0 | 0 | 0 | 4 |
| W15 | [Forms, restricted editing, protection and macros](status/word.md#w15-forms-restricted-editing-protection-and-macros) | 4 | 0 | 0 | 0 | 0 | 0 | 4 |
| W16 | [Document format fidelity](status/word.md#w16-document-format-fidelity) | 6 | 0 | 4 | 0 | 0 | 0 | 10 |
| W17 | [Views, zoom and accessibility checking](status/word.md#w17-views-zoom-and-accessibility-checking) | 4 | 0 | 0 | 3 | 0 | 0 | 7 |
| X01 | [Selection, editing, clipboard and fill](status/excel.md#x01-selection-editing-clipboard-and-fill) | 4 | 0 | 6 | 8 | 0 | 0 | 18 |
| X02 | [Find, replace, Go To and navigation](status/excel.md#x02-find-replace-go-to-and-navigation) | 4 | 0 | 3 | 1 | 0 | 0 | 8 |
| X03 | [Rows, columns and sheets](status/excel.md#x03-rows-columns-and-sheets) | 4 | 0 | 2 | 6 | 0 | 0 | 12 |
| X04 | [Cell formatting and styles](status/excel.md#x04-cell-formatting-and-styles) | 4 | 0 | 0 | 9 | 0 | 0 | 13 |
| X05 | [Views, panes and zoom](status/excel.md#x05-views-panes-and-zoom) | 4 | 0 | 1 | 1 | 0 | 0 | 6 |
| X06 | [Sort, filter and tables](status/excel.md#x06-sort-filter-and-tables) | 5 | 0 | 1 | 4 | 0 | 0 | 10 |
| X07 | [Data validation and conditional formatting](status/excel.md#x07-data-validation-and-conditional-formatting) | 3 | 0 | 2 | 5 | 0 | 0 | 10 |
| X08 | [Functions and calculation semantics](status/excel.md#x08-functions-and-calculation-semantics) | 4 | 0 | 13 | 2 | 0 | 0 | 19 |
| X09 | [Arrays, spill, names and external references](status/excel.md#x09-arrays-spill-names-and-external-references) | 2 | 0 | 4 | 2 | 0 | 0 | 8 |
| X10 | [Auditing](status/excel.md#x10-auditing) | 4 | 0 | 0 | 2 | 0 | 0 | 6 |
| X11 | [Charts, sparklines and drawings](status/excel.md#x11-charts-sparklines-and-drawings) | 6 | 1 | 1 | 0 | 0 | 0 | 8 |
| X12 | [PivotTables](status/excel.md#x12-pivottables) | 5 | 0 | 1 | 0 | 0 | 0 | 6 |
| X13 | [Data import, Power Query and Power Pivot](status/excel.md#x13-data-import-power-query-and-power-pivot) | 5 | 0 | 0 | 0 | 0 | 0 | 5 |
| X14 | [What-if analysis](status/excel.md#x14-what-if-analysis) | 4 | 0 | 0 | 3 | 0 | 0 | 7 |
| X15 | [Notes, comments, protection and sharing](status/excel.md#x15-notes-comments-protection-and-sharing) | 4 | 0 | 0 | 1 | 0 | 0 | 5 |
| X16 | [Macros, add-ins and scripts](status/excel.md#x16-macros-add-ins-and-scripts) | 4 | 0 | 0 | 0 | 0 | 0 | 4 |
| X17 | [Workbook format fidelity](status/excel.md#x17-workbook-format-fidelity) | 4 | 0 | 7 | 2 | 0 | 0 | 13 |
| X18 | [Page setup, printing and PDF for workbooks](status/excel.md#x18-page-setup-printing-and-pdf-for-workbooks) | 5 | 0 | 0 | 0 | 0 | 0 | 5 |
| X19 | [Scale and resource limits](status/excel.md#x19-scale-and-resource-limits) | 4 | 0 | 1 | 1 | 0 | 0 | 6 |
| **All** | | **197** | **2** | **80** | **128** | **0** | **0** | **407** |

### M1 daily report and budget

| State | Requirements |
|---|---:|
| Specified | 3 |
| Implemented | 0 |
| Automated verified | 45 |
| Native verified | 89 |
| Office compared | 0 |
| Accepted | 0 |
| **Total** | **137** |

## Ranked gap list

Ordered by what blocks the M1 daily-workflow scenario (ROADMAP §6) first, then by milestone.

- **Effort:** S ≤ 1 week, M 1–3 weeks, L 3–8 weeks, XL > 8 weeks, for one engineer working with this codebase.
- **Confidence:** how well the scope is known today.

| Rank | Gap | Children | Effort | Confidence | Needs |
|---:|---|---|---|---|---|
| 1 | Capture reference Office builds, exchange the [report and budget](DAILY_WORKFLOW.md) in Word and Excel, and compare layout and interaction. The SDK-edited copies now reopen and recalculate in Folio. | [Office baseline](status/OFFICE_BASELINE.md), [corpus](status/CORPUS.md) | S | High | Licensed Office installations |
| 2 | [18 of 23,120 formulas differ across two workbooks](status/CORPUS.md#office-created-corpus-real-files). Review 16 malformed expressions in Formulas → Error Checking. The two circular results now fall within the workbook tolerance. Compare iteration order in Excel. | X08.08, X08.11, X08.03 | M | Medium | Excel baseline for ambiguous cases |
| 3 | [Daily keyboard navigation](KEYBOARD_ACCESS.md) and [grid announcements](NATIVE_CHECKS_2026-12.md#keyboard-navigation-and-accessibility) have Mac evidence. Test the same tasks with VoiceOver. | D04.02, D04.03 | M | High | The packaged Mac build |
| 4 | [Workbook editing](../../docs/superpowers/plans/2026-09-25-m1-workbook-editing-essentials.md) has Mac checks for [duplicates](WORKSHEET_COPIES.md), [transfers](SHEET_TRANSFERS.md), cross-tab pointing and [cell formatting](CELL_FORMATS.md). Extend range limits and compare formatting in Excel. | X03.06, X03.12, X01.06, X04.07, X04.08 | M | High | Excel reference and large-range editing |
| 5 | Compare [formatted document and table exchange](DOCUMENT_CLIPBOARD.md) with Word and Excel. The Mac checks cover HTML, RTF, TSV and plain text. | D03.05, X01.11 | L | Medium | Office comparison |
| 6 | Compare [document editing](DOCUMENT_HOME.md), [links](DOCUMENT_LINKS.md) and [resized tables](TABLE_RESIZING.md) in desktop Word. The eight items in the editing plan have packaged Mac evidence. | W01.13–W01.14, W07.06, W12.09, W17.02, W17.07, D03.10, X04.12 | M | High | Office comparison |
| 7 | [Inline pictures](DOCUMENT_PICTURES.md) have packaged Mac checks for file insertion, paste, preview, restart and export. Compare in Word. Drag and drop, metafiles and floating objects remain open. | W08.01–W08.02 | S | Medium | Word, Risk R1 for floating pictures |
| 8 | [Mac measurements](PERFORMANCE_BASELINE.md#mac-interaction-measurements) identified a delay in the context menus. The [20-pair run](PERFORMANCE_BASELINE.md#measured-file-runs) identified a closed-tab leak and measured the fix. Verify the menus, typing, launch, file operations and memory on the reference configuration. | D09.01–D09.03, D09.05–D09.07 | S | High | The Mac |
| 9 | Audit the remaining commands and dialog order using the [keyboard guide](KEYBOARD_ACCESS.md) | D04.01 | M | Medium | The Mac |
| 10 | Compatibility matrix and the pre-save impact report: built and automated-verified ([plan](../../docs/superpowers/plans/2026-09-26-compatibility-report.md), [matrix](status/COMPATIBILITY.md)). Left: Office comparison of the Verified rows, native checks | W16.09, X17.09, D02.17 | S | High | Office baseline (rank 1) |
| 11 | Proofing accuracy corpus and measurement (ROADMAP §5) | W12.01, W12.04 | L | Medium | Human-reviewed corpus |
| 12 | [Connected report](ASSISTANT_REVIEW.md) now covers a live selection, calculated effects, Apply and Undo. Stop, reconnect and grammar pass on the signed-in account. Verify first login and native review. | D10.01–D10.05 | M | Medium | Live provider runs |
| 13 | Print-layout editing and page-aware layout: widow/orphan, keep rules, floating objects | W05.07–W05.08, W08.04, W01.08 | XL | Low | Risk R1 decision |
| 14 | References: built and automated-verified ([plan](../../docs/superpowers/plans/2026-09-26-references.md)): footnotes and endnotes, captions, cross-references, tables of contents and Update Fields. Left: notes placed on pages (W11.05), TOC hyperlinks, native checks | W10.03–W10.05, W10.08, W11.01 | S | Medium | Page-aware layout (rank 13) for notes on pages |
| 15 | [PDF recheck](NATIVE_CHECKS_2026-12.md) passed for the report and contents page. Add the system print dialog, tagged tables and lists, and workbook output. | D05.02, D05.06–D05.07, X18 | L | Medium | The Mac for printing |
| 16 | [Recovery and independent tab state](WORKING_FILES.md) cover tab switching, dirty prompts, canceling a multi-file quit and reopening. Verify additional windows (D01.08) separately. | D01.07, D01.09 | L | Medium | Native windows |
| 17 | Missing functions: built and automated-verified ([plan](../../docs/superpowers/plans/2026-09-26-missing-functions.md)): 499 of 514 catalog functions evaluate. Remaining work includes Excel comparisons, complex PivotTable layouts, IMAGE, RTD and online services | X08.02, X08.04, X08.17 | M | Medium | Office baseline |
| 18 | Dynamic-array spill in the grid, Name Manager and named LAMBDAs: built and automated-verified ([plan](../../docs/superpowers/plans/2026-09-26-spill-and-names.md)). Left: cached spill values in exported files, native checks | X09.02, X09.04–X09.05 | S | High | The Mac for native checks |
| 19 | Charts: render imported charts, insert and edit, save as Office charts | X11.01–X11.04 | XL | Low | Risk R3 |
| 20 | PivotTables | X12.01–X12.04 | XL | Low | — |
| 21 | Scale: remove the 30-sheet/100k-cell limits; one-million-cell tier | X19.03–X19.05 | L | Medium | Stress tier definition |

The M4/M5 breadth (formats beyond DOCX/XLSX, macros, data connectors, co-authoring, mail merge, add-ins) stays in the register at "Specified". It is ranked after these, and its risks below need decisions before it can be scheduled.

### First delivery package

**Rank 4, workbook editing essentials, is built.** Its [plan](../../docs/superpowers/plans/2026-09-25-m1-workbook-editing-essentials.md) moved X01.03, X01.06, X01.13, X01.17, X01.18, X02.04, X02.05, X04.07, X04.08, X05.03 and D01.06 to Automated verified. X03.06, X03.12, X01.06, X04.07, X04.08 and D01.06 now have packaged Mac evidence. Other checks continue under rank 3.

**Rank 6, document editing essentials, is built.** Its [plan](../../docs/superpowers/plans/2026-09-26-document-editing-essentials.md) moved W01.13, W01.14, W07.06, W12.09, W17.02, W17.07, D03.10 and X04.12 to Automated verified. The [Harbor report](NATIVE_CHECKS_2026-12.md#document-status-and-proofing) verified three of these Word items on Mac and also covered D01.05. [Format Painter](FORMAT_PAINTER.md) adds packaged evidence for D03.10 and X04.12. The [Garden report](DOCUMENT_HOME.md) adds W01.13. [Document links](DOCUMENT_LINKS.md) adds W01.14. [Table resizing](TABLE_RESIZING.md) adds W07.06. All eight have now been exercised on Mac.

**Rank 10, the compatibility matrix and impact preview, is built.** Its [plan](../../docs/superpowers/plans/2026-09-26-compatibility-report.md) moved W16.09, X17.09 and D02.17 to Automated verified. The Office columns of the matrix need the baseline (rank 1).

**Rank 2 remains open.** On the [387-file corpus](status/CORPUS.md#office-created-corpus-real-files), 99.91% of the compared formulas match Excel’s saved values. All 282 imported workbooks retained stable projected data. The earlier TEXT and number-display suite covered 832 POI rows.

## Risk register

ROADMAP §7 asks for the highest-risk dependencies to be evaluated early. "Evaluated" here means the current position is recorded, with the proof or decision that would settle it. It doesn't mean the risk is resolved.

| ID | Risk | What is known | Measured here | Decision or proof still needed |
|---|---|---|---|---|
| R1 | Rich-text layout ceiling | The Word editor is a continuous flutter_quill editor, and pages exist only in preview (0.68). Floating objects, footnotes on pages, print-layout editing and complex scripts all need a page-aware layout engine. | — | A prototype: page-canvas editing with one floating picture and one footnote, compared with Word's page breaks. Its outcome decides whether to extend Quill or build a layout engine (XL). |
| R2 | Formula-engine coverage | Vendored IronCalc supports incremental calculation and bounded ranges. Folio evaluates 499 of the 514 catalog functions. | [Catalog](status/excel-functions.tsv), 2,253 IronCalc tests passed, [18 differences in 23,120 checked results](status/CORPUS.md#office-created-corpus-real-files) | Check the remaining cases in the recorded Excel build and expand the reference corpus. |
| R3 | Editable OOXML objects | Folio renders supported inline pictures and projects text from some shapes. Floating objects, SmartArt and equation editing remain open. | [44 of 56 inline pictures appeared as readable, editable pictures](status/CORPUS.md#office-created-corpus-real-files) | Verify one imported chart and one picture in both editors against Office. |
| R4 | VBA, add-ins and Office Scripts | No runtime. Macro-bearing files are rejected (0.56). | — | Decide the M4 stance: at minimum, open with macros preserved and disabled (D06.03, X16.01). Running VBA needs an interpreter; no mature embeddable one is known. Office.js needs a web host. Both may carry licence costs (program plan dependency 3). |
| R5 | Data connectors and Power Query | None built. The M language, credentials and refresh are each large. | — | A scope decision for M4: which sources, and whether queries are refreshable or preserved only. |
| R6 | Collaboration | Local only. Co-authoring on OneDrive/SharePoint needs Microsoft's co-authoring protocols or a Folio service. | — | An architecture decision before M4. Offline conflict handling (D07.04) can start from the existing external-change guards. |
| R7 | Font licensing | Office documents use Calibri, Cambria and Aptos, which can't be bundled. Metric-compatible open fonts exist for some (Carlito for Calibri, Caladea for Cambria), and layout fidelity depends on them. | — | A decision on bundled substitutes and substitution notices (W01.03). Record the reference fonts in the baseline. |
| R8 | Platforms | macOS only. Windows is the ROADMAP breadth reference, and some features are Windows-only. | — | Windows timing (program plan dependency 2), needed before M4. |
| R9 | Evidence reproducibility | The December examples are local to `release/verification` and `release/workbook-verification`. [GitHub Linux checks](https://github.com/MichaelDanCurtis/Folio/actions/runs/52203599972) passed on `a7e1bb1`. | [Reproduce the checks](../VALIDATION.md) | Preserve sample hashes with the candidate. Retain the hosted Mac run link alongside Linux after a pull request or push to main. |

## Change log

| Date | Change |
|---|---|
| 2027-01-01 | [Draft spelling and grammar](PROOFING.md#table-cells-headers-and-footers) now covers tables, headers and footers. [Development examples](PROOFING.md#development-examples-on-1-january-2027) track corrections and false alarms for W12.01–04. No acceptance state changed. |
| 2027-01-01 | [Closed tabs](WORKING_FILES.md#releasing-a-closed-tab) release editor trees and engine sessions. [History storage](PERFORMANCE_BASELINE.md#history-storage) reuses unchanged parts. D09.05–07 have headless evidence. Packaged measurements remain open. |
| 2026-12-28 | [Picture study](NATIVE_CHECKS_2026-12.md#inline-pictures) moves W08.01 and W08.02 to Native verified. A first-picture recovery fix keeps the document clean after restart. The [recount](status/CORPUS.md#office-created-corpus-real-files) separates eight charts from 48 body pictures. M1 has 89 packaged Mac checks. |
| 2026-12-28 | [Deck schedule](NATIVE_CHECKS_2026-12.md#table-resizing) moves W07.06 to Native verified. Shared and outer column borders, row heights, numeric insets and preview share a saved grid. The M1 register now has 87 packaged Mac checks. |
| 2026-12-28 | [Document links](NATIVE_CHECKS_2026-12.md#document-links) moved W01.14 to Native verified. The Mac check covered keyboard and pointer navigation, ScreenTips, body and table links, a header and restart. |
| 2026-12-28 | [Document Home](NATIVE_CHECKS_2026-12.md#document-home) moved W01.13 to Native verified. The Mac check included half points, persistent highlighting, reversible text shading, case and clear formatting. |
| 2026-12-28 | [Format Painter](NATIVE_CHECKS_2026-12.md#format-painter) moved D03.10 and X04.12 to Native verified. The saved XLSX retained all nine formula results. The DOCX retained its external link. |
| 2026-12-28 | [Daily keyboard workflow](KEYBOARD_ACCESS.md) moved D04.01 to Native verified for the paths exercised. D04.02 has [Mac notification evidence](NATIVE_CHECKS_2026-12.md#keyboard-navigation-and-accessibility). Custom actions and VoiceOver still need checks. |
| 2026-12-28 | [Document navigation and counts](DOCUMENT_STATUS.md) and the [packaged Mac check](NATIVE_CHECKS_2026-12.md#document-status-and-proofing) moved D01.05, W12.09, W17.02 and W17.07 to Native verified. Draft is part of W17.04. Three other modes remain open. |
| 2026-12-28 | The [first complete Linux branch run](https://github.com/MichaelDanCurtis/Folio/actions/runs/52203599972) passed 600 Rust and 583 Flutter tests. D08.06 remains Automated verified. |
| 2026-12-28 | Reproduced and fixed the Linux file, menu and layout test failures. The [desktop checks](DESKTOP_TESTS.md) distinguish regular file writes, the simulated AppKit channel and native Mac probes. D02.04, D02.06 and D08.06 retain their existing states. |
| 2026-12-28 | [Cell formatting and comments](NATIVE_CHECKS_2026-12.md#cell-formatting-and-document-comments) moved X04.01–X04.04, X04.07, X04.08 and W13.01 to Native verified. Independent readers checked the saved workbooks, the resolved thread and the two workspaces. |
| 2026-12-27 | [Worksheet transfers](SHEET_TRANSFERS.md) moved X03.12 to Native verified. Two workbooks retained the right totals and independent Undo. Both reopened as saved. The release also fixes a table style timing issue and overlapping proofreading requests. |
| 2026-12-27 | [Formatted clipboard](NATIVE_CHECKS_2026-12.md#formatted-clipboard) moved D03.04, D03.05 and X01.11 to Native verified. Mac AppKit exercised the clipboard formats. A selected range became a document table and came back to a new range after a header edit. Word and Excel comparison is still open. |
| 2026-12-27 | [Cut and Paste](CUT_AND_PASTE.md) moved X01.10 to Native verified. A report, totals, a note and a resolved comment followed a cross-sheet move. Cancel, Undo, Redo and reopen were checked in the packaged app. |
| 2026-12-27 | [Packaged Mac workbook](NATIVE_CHECKS_2026-12.md#worksheet-editing-and-review) moved X01.06, X01.12, X03.06 and X15.01 to Native verified. An independent reader checked the saved replies, formula results and worksheet names. |
| 2026-12-27 | [Worksheet copies](WORKSHEET_COPIES.md) moved X03.06 to Automated verified. The distinct move or copy between workbooks is tracked in X03.12. |
| 2026-12-27 | [Cross-sheet formula entry](../test/cross_sheet_point_test.dart) covers X01.06 in both editors, including absolute ranges, Escape, one-step Undo and recalculation after reopening an XLSX. |
| 2026-12-27 | [Calculation Options](../test/iteration_workspace_test.dart) moved X08.11 to Automated verified. The sample's two circular formulas converge within 0.001. The strict cache comparison still counts them as differences. |
| 2026-12-27 | [Saved PivotTable tests](../rust/src/xlsx_pivots_tests.rs) moved X12.01 to Automated verified. SUMIF, LOOKUP and GETPIVOTDATA closed three differences in the [file collection](status/CORPUS.md). [Error Checking](../test/formula_problems_workspace_test.dart) offers an explicit, undoable correction for each eligible decimal formula. |
| 2026-12-27 | [Packaged Mac checks](NATIVE_CHECKS_2026-12.md) moved D01.06, D02.03–D02.06, D02.08–D02.09, D05.04, W12.03, X03.11 and X17.07 to Native verified. The report retains all 24 list markers and the three-level contents page retains its leaders. The [corpus](status/CORPUS.md) now has 376 stable imports, with 21 cached formula differences. |
| 2026-12-27 | X03.11 and X17.07 moved to Automated verified after [sheet tab, workbook reopen and text export tests](WORKBOOK_EXPORTS.md). The [connected report](ASSISTANT_REVIEW.md) now includes formula previews and validation. |
| 2026-12-27 | D10.05 moved to Automated verified. [Source review](ASSISTANT_REVIEW.md) freezes the selection, verifies source calculations before Apply, and offers an explicit refresh. The M1 counts now use the same rows as the family totals. |
| 2026-10-30 | Window frame (D01.09): the window reopens where it was left. It was centred after the autosaved frame was restored, and AppKit moved a frame saved on a display without focus onto the focused one; the saved frame is now applied directly while it is on a screen, and the title-bar style no longer shortens it by 32 pt each launch. D01.09 to Native verified. |
| 2026-09-26 | Native checks on the owner's Mac ([NATIVE_CHECKS_2026-09](NATIVE_CHECKS_2026-09.md)), packaged 0.82 build on macOS 27.0 with Xcode 27.0: D01.07, D05.05, W10.03, W10.04, W10.05, W10.08, X09.02 and X09.05 to Native verified. D01.09 failed (the window frame is not restored) and D05.04 failed (the PDF drops the TOC dot leaders). Word and Excel are not installed on that Mac, so the Office baseline and comparisons are still open. The build now targets arm64 with macOS 12.0 as the minimum, because Xcode 27 rejects 10.15 and Flutter 3.44.7's universal build check. |
| 2026-09-26 | PDF export (rank 15): File → Export PDF… writes the page preview as a PDF with text as text (fragments placed and width-matched to the layout), embedded TrueType subsets chosen from the system's fonts with per-character fallback, pictures, links, a heading outline and tags (headings, paragraphs, figures with alt text; headers and footers as artifacts). D05.04 and D05.05 to Automated verified; new D05.07 for tagged tables and lists. |
| 2026-09-26 | Several open files (rank 16): New Tab, Open in New Tab and Close Tab (File menu, ⌘T, ⌥⌘O, ⌥⌘W). Each tab runs its own engine session with its own recovery file and working-file state; only the tab in front owns the menus and focus. Quitting asks each tab with unsaved work in turn. The open tabs are restored at launch and the window frame is autosaved. D01.07 and D01.09 to Automated verified. |
| 2026-09-26 | References (rank 14): footnote and endnote references import as inline notes (before, they were dropped, and editing their paragraph lost them), with insert, edit and numbering; SEQ, REF and PAGEREF fields become editable; Insert Caption, Cross-reference (with Word's hidden `_Ref` bookmarks) and Table of contents, and Update Fields with page numbers from the layout. W10.03, W10.04, W10.05, W10.08 and W11.01 to Automated verified; new W11.05 for notes placed on pages. |
| 2026-09-26 | Spill and names (rank 18): dynamic-array results spill into the grid, with a blue outline around the active spill and the formula shown greyed in spilled cells; a smaller spill clears the cells it leaves, and a value in the way shows #SPILL!. The Name Manager (Formulas ribbon) lists names with their values and creates, edits and deletes them, including named LAMBDAs; unqualified references get the active sheet, and a workbook made in Folio gets a package on its first name. X09.02, X09.04 and X09.05 to Automated verified. |
| 2026-09-26 | Missing functions (rank 17): AGGREGATE, BAHTTEXT, DBCS/JIS, PHONETIC, HYPERLINK, GROUPBY, PIVOTBY and the FORECAST.ETS family (X08.03), FILTERXML, ENCODEURL and EUROCONVERT (new X08.18), and function names as values (new X08.19). 498 of 514 catalog functions evaluate (483 before). IMAGE, GETPIVOTDATA and RTD split out as X08.17. Corpus differences: 31 → 30. |
| 2026-09-26 | Compatibility matrix and impact preview (rank 10): one engine table of 36 features gives the [matrix](status/COMPATIBILITY.md) (a test fails when they differ), the Compatibility Report's inventory of the open file by state, and the preview before an export that would remove signatures or lose formatting in edited paragraphs, with Export Anyway, Save Folio Copy and Cancel. Exporting a changed signed file now removes its signatures. W16.09, X17.09 and D02.17 to Automated verified. |
| 2026-09-26 | Pictures in documents (rank 7): inline pictures import, render in the editor and page preview, and export from their source drawing; Insert Picture stores PNG, JPEG or GIF files in the document's package in one Undo step. 44 of the corpus's 56 inline pictures show. W08.01 and W08.02 to Automated verified. |
| 2026-09-26 | Excel-correct results part 2 (rank 2): number formats rendered from their placeholders (all 832 POI TEXT rows match, and `000.00` keeps its leading zero in cells), names and references on other sheets, MINA/MAXA and matrix edge cases, text starting with `+`/`-` kept as text, three more corpus files read and the bug66675 export fixed. Corpus differences: 656 → 31; X08.08 to Automated verified. |
| 2026-09-26 | Document editing essentials (rank 6): Change Case and Clear All Formatting (W01.13), the hyperlink UI (W01.14), the Word Count dialog with a new `documentNotesText` op (W12.09), editor zoom (W17.02), formatting marks (W17.07), table drag-resize (W07.06) and Format Painter (D03.10, X04.12), all Automated verified. The plan is closed. |
| 2026-09-26 | Excel-correct results (rank 2): 3-D references (X08.15), array (CSE) formulas, XLOOKUP rows, unary-plus intersection, backslash names, Excel's coercion rules (X08.08, Implemented), tolerant reading (X17.12) and Strict Open XML (X17.11). Corpus: 279 of 291 XLSX open (272 before); 656 of 23,120 formulas differ (744). |
| 2026-09-25 | Workbook essentials Tasks 6–10: zoom (X05.03), duplicate sheet (X03.06, Implemented), formula point mode (X01.06) and the fill handle (X01.13). Rank 4 is built; the plan is closed. |
| 2026-09-25 | Corpus-driven fixes: defined names reach the calculation (X09.08), legacy formulas get Excel's implicit intersection (X08.14), range-taking arguments keep their ranges, two TEXT format fixes; 744 of 23,116 corpus formulas differ (from 947). Workbook essentials Tasks 3–5: name box and Go To (X02.04, X02.05), Clear menu (X01.17), borders and fill colour with theme colours (X04.07, X04.08). |
| 2026-09-25 | Real-world corpus: 387 Word/Excel-saved files (Apache POI test data) with `office_corpus_tests.rs`. Added X08.14–X08.16, X09.08, X17.10–X17.12 and W16.10 from its findings. Fixed whole-column lookups (X08.16). New rank 2 for the calculation gaps it found. Workbook essentials Tasks 1–2 moved X01.03, X01.18 and D01.06 to Automated verified. |
| 2026-09-25 | Register created: 46 families, 391 child requirements, states set from PARITY/VALIDATION evidence as recorded up to 0.82 and Phases 1–3. The function catalog was measured (514 functions). |
