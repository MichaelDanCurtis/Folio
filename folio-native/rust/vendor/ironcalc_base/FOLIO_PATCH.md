# Folio patch to IronCalc 0.8.3

Upstream: https://github.com/ironcalc/IronCalc (crate ironcalc_base 0.8.3).
Upstream source and MIT license are retained in this directory (MIT option of MIT OR Apache-2.0).

Adds Model::set_filtered_rows and ephemeral per-sheet filter results. SUBTOTAL
uses these exact results when supplied, including for worksheet AutoFilter and
cells outside a table, while retaining upstream behavior for callers that do
not supply them. Manual hidden-row state remains independent. Folio rebuilds
its calculation model and reinstalls filter results after metadata or sheet
structure changes. This is a calculation adapter, not a serialized file format
change. Folio tests exercise the real patched engine.

The vendored build script reports the pinned crate version with a folio.1
suffix instead of querying an absent Git checkout. It watches build.rs rather
than nonexistent .git paths, preventing unnecessary recompilation on every
Cargo invocation. Modified upstream files: src/model.rs, src/new_empty.rs,
src/functions/subtotal.rs and build.rs.

## 0.35 TEXT formatting

`src/functions/text/common.rs` routes numeric `TEXT` results through the same
vendored `ssf-rs` formatter as Folio's cell display. The new path validates format
shape and output length, returns formula errors for unsupported patterns, and
broadcasts both values and format-code arrays. It returns text for logical inputs
and converts numeric-looking strings with the engine's existing coercion helper.
Accounting fill/skip codes produce plain characters, not measured cell layout.
`Cargo.toml` adds the local `ssf-rs` dependency.

Direct Excel comparison for coercion, error precedence, arrays and negative dates
is outstanding. The engine still uses the 1900 calendar for TEXT, matching its
other date functions; 1904 calendar formula evaluation remains incomplete. Folio's
visible dynamic-spill projection is a separate outstanding integration task.

## 0.36 workbook calendar

The host sets `Model::set_date1904` before loading inputs and rebuilds when the
setting changes. The setting is ephemeral and does not change IronCalc's binary
workbook schema. Date input/coercion, VALUE/TEXT, date criteria, date/time
functions and financial date paths use the selected calendar. Bond helpers
continue using their original 1900 serial domain internally, with conversion
at their argument/result boundaries. Helpers that call YEARFRAC retain workbook
serials, avoiding a second conversion. XIRR/XNPV accept serial zero in 1904 mode.

Date arithmetic uses checked month/day offsets. The new `input_parses_as_number`
host query lets OOXML importers preserve explicitly typed date/currency/percent
strings instead of coercing them. Tests cover paired Gregorian calendars,
calendar invalidation/isolation, date-part arrays and supported financial paths.
Direct Excel differential coverage, early-1900 special cases, all coercion and
locale rules, complete negative-date behavior, and conditional-format/rendering
integration remain separate acceptance work. IronCalc's standalone legacy
formatted-cell API still uses its original renderer; Folio uses shared SSF.


## 0.38 early worksheet dates

Calendar components retain serial zero (1900-01-00), serial 60 (1900-02-29)
and the Excel weekday sequence. Gregorian conversion now maps real dates before
March 1900 to the correct serials. DAY/MONTH/YEAR, DATE, EDATE, WEEKDAY,
WORKDAY/NETWORKDAYS (including INTL variants) and holiday identity use checked
serial/component helpers. DATE supports years 0–1899 by adding 1900 and normalizes
month/day overflow in serial space. EDATE clamps and EOMONTH month ends use
Gregorian month lengths: February 1900 ends at serial 59. The standalone date formatter uses exact
worksheet fields; Folio display and TEXT continue using SSF.

The fixture expectations are independently modeled, not outputs from Microsoft
Excel. EOMONTH's February exception follows a firsthand Microsoft Community Hub
report (4335766); ClosedXML regression tests independently confirm the EDATE
January 31 -> February 28 clamp and the EOMONTH exception. These are supporting
references, not live Excel execution. Direct Excel comparison, remaining EDATE
boundary/coercion behavior,
week-number/financial/DATEDIF conventions around serial 60, negative dates and
full locale/timezone/coercion rules remain unqualified. Gregorian bridge users
still see serials 59 and 60 as the same real date. Upstream tests that deliberately
expected a different early calendar were changed to the Excel serial convention.


## Folio 0.39: validation expression context and clock input

`Model::evaluate_expression_cells` evaluates a bounded scalar/range/array in a
specified worksheet/cell context without inserting a helper cell. Typed values,
errors, context bounds and unchanged workbook bytes have dedicated tests. Folio
uses this for validation criteria and range-backed list choices. It is not
support for arbitrary dynamic spilling or named ranges in the Folio projection.
The existing number-input parser now recognizes colon-separated clocks,
optional seconds/fractions and AM/PM as fractional days. The parser is shared by
cell entry and existing numeric coercion paths. Locale-specific clocks,
combined date/time input and full Excel coercion comparison remain unqualified.

## 0.49 calculation clock

`Model::set_calculation_clock(millis, offset_seconds)` captures one instant and
host-local UTC offset for a calculation. Default TODAY/NOW use that local civil
clock; the existing optional named-timezone extension uses the same instant.
The clock is ephemeral and does not alter workbook settings or its binary
schema. Invalid timestamps/offsets leave the previous clock intact. Native and
browser timezone helpers now share the Gregorian-to-worksheet serial bridge,
including real dates before March 1900. Whole-second precision is retained.

Folio refreshes the captured context on calculation, open, local date change
or UTC-offset change. NOW is not a running wall-clock display. The adapter's
separate conditional-format engine uses this same expression context; the
standalone IronCalc conditional-format implementation remains outside Folio's
rendering path. Browser execution and complete timezone/locale behavior have
not been qualified in native Excel.

## Phase 3 formula read budget and range clipping

Each formula may read at most `MAX_FORMULA_READS` (2^24) cells directly;
reads made by the formulas it depends on count against their own budgets.
`evaluate_cell` counts reads on a per-formula stack, and a formula that goes
over unwinds (with `resume_unwind`, so no panic hook runs) to where its own
evaluation started, which stores `#NUM!` ("This formula reads too many
cells"). Host expressions (`evaluate_expression_cells`, used by Folio's
conditional formats and data validation) and the conditional-format
`evaluate_formula` get the same budget through `Model::with_read_budget`;
an expression that goes over returns the exported `TOO_MANY_READS` error, and
Folio drops such a conditional-format rule for the rest of its pass with a
warning instead of paying the budget once per cell. Before this, one formula over a whole-sheet range could visit 17
billion cells: `COUNTBLANK(A1:XFD1048576)` took over three minutes, and array
arithmetic such as `SUM(A1:XFD1048576*1)` would have tried to allocate
hundreds of gigabytes, which aborts the process. A real panic inside a
formula still propagates.

`Model::clamp_to_data` clips a range of more than 2^20 cells to the sheet's
populated extent (upstream's `SUM` already did this for whole rows and
columns). COUNT, COUNTA, COUNTBLANK, AVERAGE, AVERAGEA and the other
`for_each_value` users, MIN, MAX, MINA, MAXA, SUMSQ, PRODUCT, AVEDEV, LARGE,
SMALL, SUBTOTAL, CONCAT, PERCENTILE/QUARTILE/MEDIAN (`collect_sorted_values`)
and MODE use it, since they skip empty cells. COUNTBLANK adds the clipped-off
area arithmetically. Functions that keep empty cells or their positions
(TEXTJOIN with empties, paired-array statistics, lookups, array builders) are
unchanged and rely on the read budget. Data spread to opposite corners of a
sheet makes the extent the whole sheet, so whole-sheet aggregates over it hit
the budget; iterating only populated cells would lift that and is not done.

Modified upstream files: src/model.rs, src/new_empty.rs, src/lib.rs,
src/functions/statistical/count_and_average.rs,
src/functions/statistical/mode_functions.rs,
src/functions/statistical/percentile.rs,
src/functions/math_and_trigonometry/mathematical.rs,
src/functions/subtotal.rs and src/functions/text/common.rs. Folio's
`formula_limits_tests.rs` covers exact whole-sheet results, the budget, and
whole-column array math. The vendored suite passes except
`test_to_from_bytes::errors`, which fails identically without these changes.

## Whole-column lookups

VLOOKUP, HLOOKUP, LOOKUP and MATCH used to read every cell of their search
vector. For a whole column, that is a million `evaluate_cell` calls per
lookup. A real Excel workbook in the Office-created corpus has about 1,600
such formulas and took around 20 minutes to open. Upstream already clipped
whole-column references for XLOOKUP and XMATCH.

The search vector is now read only up to the searched column's (or row's)
last populated cell, once the vector is longer than 65,536 cells:
`Model::populated_end`, `LookupTable::search_vector` and `as_search_vector`.
- Exact searches keep their results. If nothing matches among the populated
  cells and a blank would match, the first trailing blank is returned
  (`lookup_index_populated`, and MATCH's own check).
- Sorted searches end at the last value not greater than the target, as in
  Excel. Before, a blank compared as 0, so the binary search walked into the
  trailing blanks and returned an empty row.

Folio's `formula_limits_tests.rs` covers both kinds of search, MATCH,
LOOKUP, HLOOKUP across a whole row, and 2,000 whole-column lookups.
Modified: src/functions/lookup_and_reference/mod.rs.

## Formula-valued defined names

Upstream accepted only references and LAMBDA definitions as defined names;
anything else was refused and showed `#NAME?`. Excel allows any formula, and
workbooks use it for constants (`TaxRate = 0.07`) and derived values
(`=2*Inputs!$A$1`). Such names now parse to `ParsedDefinedName::Formula`,
which is evaluated in the context of the cell using the name. A relative
reference is therefore relative to that cell, as in Excel.
`Model::evaluating_names` reports a name that refers to itself as `#CIRC!`
instead of recursing. `with_read_budget` restores that stack when a formula
is abandoned for reading too many cells.

Two upstream tests are updated to the Excel behaviour, in
`test_defined_names.rs`:
- `invalid_formula`: `=A1` is a valid, relative name, and only unparsable
  formulas are refused.
- `delete_sheet`: a name pointing at a deleted sheet shows `#REF!`.

Folio passes a workbook's defined names to the model from the package's
`definedNames` (`xlsx_names.rs`). Before this, no imported name reached the
calculation at all.

Modified: src/model.rs, src/new_empty.rs,
src/functions/information/mod.rs, src/test/user_model/test_defined_names.rs.

## Range names in implicit intersection

`is_range_reference` in `static_analysis.rs` decides whether a defined name
needs an automatic `@`. Its pattern, `:[A-Z]*[0-9]*$`, didn't allow `$`, and
name definitions almost always use absolute references (`Sheet1!$A$1:$A$9`).
So a range name used where one value is expected was never intersected. The
pattern now accepts `$`. Folio's `legacy_formula` (`structure.rs`) relies on
`add_implicit_intersection` to give imported legacy formulas Excel 365's
automatic `@`; `legacy_formula_tests.rs` covers it.
Modified: src/expressions/parser/static_analysis.rs.

## Arguments that take ranges as they are

`get_function_args_signature` marked every argument of about 300 functions
as scalar. `add_implicit_intersection` then gave legacy formulas an `@`
where Excel passes the range through. The Office corpus found
`=WORKDAY(C2,6,D2:D5)`, whose holidays became `@D2:D5` and whose result was
a day early. Now these are `Vector`:
- WORKDAY and WORKDAY.INTL holidays;
- the reference arguments of CELL, ISFORMULA, FORMULATEXT, SHEET and SHEETS;
- the value arguments of IF and CHOOSE, which return the range they pick.
  A new `passed_through` static result makes `=IF(1,A1:A5)` on its own
  still a range (`=@IF(1,A1:A5)`), while `SUM(IF(1,A1:A5))` sums the range,
  as in legacy Excel.

`args_signature_with_vectors` is the helper. The upstream test
`test_add_implicit_intersection::simple_test` now expects
`@IF(@A1:A10,B1:B10,C1:C10)`, which gives the same value in a cell and
keeps the ranges inside `SUM(IF(...))`. Covered by
`range_arguments_keep_their_ranges` in Folio's `legacy_formula_tests.rs`.
Modified: src/expressions/parser/static_analysis.rs,
src/expressions/parser/tests/test_add_implicit_intersection.rs.

## Backslashes in names

Excel names may contain backslashes (`HSI\10_1\1460_1___val`, from the
Office corpus). The lexer ended identifiers at `\`, so such formulas failed
to parse (`#ERROR!`) instead of naming an undefined name (`#NAME?`, as in
Excel). `consume_identifier` now continues through `\` after the first
character, except where `\` separates array columns (comma-decimal
locales), and `is_valid_a1_identifier` accepts `\` there too.
Modified: src/expressions/lexer/mod.rs, src/expressions/utils/mod.rs.

## Excel's coercion rules for typed arguments

Found by the Office corpus (POI's FormulaEvalTestData, with Excel's cached
results):
- **Numeric aggregates.** In SUM, SUMSQ, PRODUCT, MIN/MAX(A), AVERAGE(A),
  MEDIAN, GEOMEAN, HARMEAN, AVEDEV, DEVSQ, KURT, SKEW and the STDEV/VAR
  family, text that reads as a number and logical values typed directly
  into the argument list count as numbers. Other typed text is `#VALUE!`.
  Values reached through references keep each function's own rules.
  `evaluate_function` rewrites those literal arguments before dispatch
  (`evaluate_function_coerced`).
- **AND/OR/XOR and MODE.** Typed text is `#VALUE!`. AND/OR/XOR accept the
  words TRUE and FALSE, and ignore an empty string (as the upstream tests
  expect).
- **LEFT/RIGHT/MID counts.** Logical values and numeric text count
  (`LEFT("abc","2")`, `RIGHT("abc",TRUE)`), in `text_num_arg`.
- **SUMX2MY2, SUMX2PY2 and SUMXMY2** share `sum_of_pairs`:
  - arguments may be numbers, ranges or arrays;
  - different numbers of values are `#N/A`;
  - a pair with a non-number is skipped;
  - no pairs gives `#DIV/0!`.
- **AVEDEV and DEVSQ with no numbers** are `#NUM!`.

Modified: src/functions/mod.rs, src/functions/text/common.rs,
src/functions/math_and_trigonometry/sum.rs,
src/functions/statistical/devsq.rs,
src/functions/statistical/count_and_average.rs.

## XLOOKUP returns whole rows or columns

`XLOOKUP(B2,B5:B14,C5:D14)` returned `#VALUE!` because the return array
had to be exactly the lookup vector's shape. Excel accepts a return array
as tall as a column lookup vector (or as wide as a row one) and returns the
whole matching row or column. That result spills in a dynamic formula and
is intersected in a legacy one. `xlookup_result` builds that range. XLOOKUP's static result is `Unknown`
(may spill) when its return array has more than one row and column.
Found by the Office corpus (xlookup.xlsx). Modified: src/functions/xlookup.rs,
src/expressions/parser/static_analysis.rs.

## TEXT of text and logical values

`TEXT("jello","-@-")` returned "jello" and `TEXT(TRUE,";;;@-")` returned
"TRUE": text and logical values skipped the format. Excel puts them through
the format's text section, so they give "-jello-" and "TRUE-". Found by the
Office corpus (TextFormatTests.xlsx). Modified: src/functions/text/common.rs.

## References and names on other sheets

- `'1'!#REF!` (a reference to deleted cells on another sheet) failed to
  parse; it is now the #REF! error.
- `Defines!NR_To_A1`, a defined name scoped to another sheet, failed to
  parse. The lexer reads `Sheet!Name` as a qualified name, and the parser
  resolves it in that sheet's scope (or the workbook's). The node keeps the
  qualified text for display; lookups and renames use the bare name.
- Implicit intersection with a range on another sheet returned no cell.
  Excel intersects the formula's row or column on that sheet.

Found by the Office corpus (customIndexedColors.xlsx, 56737.xlsx,
FormulaEvalTestData_Copy.xlsx). Modified: src/expressions/lexer/mod.rs,
src/expressions/parser/mod.rs, src/expressions/parser/stringify.rs,
src/model.rs, src/functions/information/mod.rs, src/implicit_intersection.rs.

## MINA, MAXA, MDETERM and MINVERSE edge cases

- MINA and MAXA skipped a referenced cell holding TRUE or text; they count
  it as a range cell would (TRUE 1, FALSE and text 0). With no values they
  return 0, as Excel does, not #VALUE!.
- MDETERM and MINVERSE read empty cells as 0; Excel returns #VALUE!.

Found by the Office corpus (FormulaEvalTestData_Copy.xlsx,
MatrixFormulaEvalTestData.xlsx). Modified:
src/functions/statistical/count_and_average.rs,
src/functions/math_and_trigonometry/matrix.rs.

## Long words in a column position

`column_to_number` multiplied past `i32` for a word of seven or more
letters (`Sheet!Missing`), which panics in debug builds. It stops once the
number passes the last column. Modified: src/expressions/utils/mod.rs; tests
in src/test/test_folio_corpus_fixes.rs.

## Excel functions IronCalc lacks (X08.03)

`src/functions/folio/` adds AGGREGATE, BAHTTEXT, DBCS/JIS, PHONETIC,
ENCODEURL, HYPERLINK, EUROCONVERT, FILTERXML (an XPath subset over
`roxmltree`, a new dependency), GROUPBY, PIVOTBY and the FORECAST.ETS family
(replacing the #N/IMPL stubs in `statistical/forecast.rs`). The new functions
are found by `Function::folio_lookup` when the language tables have no entry,
so `language.bin` is unchanged; their names are English in every language.

A function's name used as a value (`BYROW(A1:C3, SUM)`) evaluates to a lambda
that calls the function (`Model::eta_functions`, `logical/lambda.rs`). It is
read from and written to files as `_xleta.SUM`. COUNT counts the numbers in
an array argument. Modified upstream files: `src/functions/mod.rs`,
`src/model.rs`, `src/new_empty.rs`, `src/functions/subtotal.rs`,
`src/functions/logical/lambda.rs`, `src/functions/statistical/forecast.rs`,
`src/functions/statistical/count_and_average.rs`,
`src/expressions/parser/{mod,static_analysis,stringify}.rs`.

### Workbook edit latency

In `src/model.rs`, collect formula coordinates and dynamic array anchors in
one visit to the grid, in the original sheet, row and column order. Literals
remain available to every formula read. Spill followers are written by the
anchor. The two-phase spill dependency loop, recursion and conditional
formatting still run. Value reads borrow the stored cell. The adapter in
`rust/src/calculation.rs` checks numerical results while inspecting spill
sizes so unchanged numbers do not require a second lookup and conversion.

### Legacy scalar and range arguments

Excel's saved FormulaEvalTestData results distinguish a direct empty MODE
argument from a blank inside a range. A one-cell SUMPRODUCT text reference
also returns #VALUE!, while a text entry in a larger array counts as zero.
The T function accepts a range without inserting an implicit @ on import.
Explicit @ and ordinary text cells retain their original meanings. See
`excel_coercion_tests.rs` and `legacy_formula_tests.rs` in Folio.

### Reference intersections and unions

The lexer preserves a space between direct A1 references for the intersection
operator. The parser keeps the operands as references and represents a
parenthesized union separately from function arguments. Copy, sheet edits,
legacy implicit intersection and the Excel writer traverse those operands.
A direct intersection uses the common rectangle without walking either
input. A disjoint intersection returns #NULL!. Formula tracing records the
overlap of literal references, or warns about computed operands.

The RANK family, SUM, COUNT, COUNTA, MIN, MAX, AVERAGE and PRODUCT accept a
parenthesized union. The evaluator rejects unsupported multi-area results.
This is partial support. Dynamic endpoints, a union passed to an arbitrary
function and nested set expressions still need separate tests. See Folio's
legacy formula and formula audit tests.

### SUMIF and LOOKUP on imported worksheets

Legacy scalar SUMIF criteria can intersect a direct range. Computed arrays,
dynamic formulas and CSE formulas retain their array behavior. A sum argument
can be a single starting cell or a differently sized rectangle. The evaluator
uses the dimensions of the tested range, checks grid bounds and evaluates
the criterion once. Formula Inspector follows the effective sum rectangle.

LOOKUP checks for the last exact nonblank, nonerror match in its materialized
vector before using the sorted approximation. This also resolves an exact
label in an unsorted row from the Office corpus. Sorted input is still needed
for reliable approximate results. MATCH, VLOOKUP and HLOOKUP are unchanged.
See `legacy_formula_tests.rs` and `formula_audit_tests.rs`.

### Reading saved PivotTables

Folio supplies bounded PivotView metadata to each engine instance.
GETPIVOTDATA resolves one measure against visible labels and saved totals in a
rectangular view, records its worksheet dependencies, and returns #REF! for
unsupported or ambiguous requests. Metadata stays outside IronCalc's workbook
schema. Folio tests cover both new sheets and original Excel packages.

### Circular calculations

Iteration is disabled unless the workbook or user explicitly enables it.
The normal evaluator detects back edges. A bounded dependency graph in
iteration.rs orders scalar numeric components by prerequisite, then sheet, row
and column. Each component starts at zero. The per-run limits are 4,096 graph
vertices, 65,536 syntax nodes and two million node evaluations. Failed loops
retain the unmodified result. A step limit publishes the last result with a
warning. One final pass refreshes dependents while holding solved cells fixed.
Five tests in that module cover defaults, re-entry, convergence, failures,
independent cycles, cross-sheet references, spills and the work budget.
