# Formatting a budget

Select the cells in **Sheets → Home**. Use the name box to enter a range such as `B2:D5`.

- Select the current font name and size to preview a typeface, size, colour and effects. With a single text cell, tick **Format selected characters**, highlight the letters and set their appearance. Changing the selection resets the draft. If the font is missing, the dialog identifies the substitution.
- Choose **Alignment…** to centre a heading and wrap it. Choose **More formats…** to preview a number format. The code `$#,##0.00;[Red]($#,##0.00)` shows a negative variance in red parentheses. The cell keeps its formula and numeric result.
- Open **Fill color → More Colors and Effects…**. Choose **Solid**, **Pattern**, **Linear** or **From center**. A pattern has independent foreground and background colours. For gradients, choose a stop, adjust its position and colour, and add or remove stops. Linear fills have an angle. Centre fills have four insets. Enter six-digit RGB colours or use the palette. **No Fill** removes the fill.
- In **Borders**, choose the line style and colour, then a preset or drawing tool. **Draw Border** adds one edge or a line or box. **Draw Border Grid** outlines individual cells. **Erase Border** can clear a single shared edge. Drag to preview and release to commit one Undo step. Escape cancels. With a tool active, Enter applies its corresponding preset to the selection.

## What the checks cover

The grid paints 13 line styles, including dots, dashes and double rules, and 17 hatch and dot patterns. Shared edges paint once. Colour resolution covers supported theme colours with tint and indexed colours. The centre-fill editor uses the four inset fractions in the [SpreadsheetML gradient definition](https://learn.microsoft.com/en-us/dotnet/api/documentformat.openxml.spreadsheet.gradientfill?view=openxml-3.0.1).

Run these commands in `folio-native` with the engine built and openpyxl 3.1.5 installed. The round-trip test writes two workbooks under `build/verification/cell-formats`. It reopens the first, changes bold on a cell and saves again. The independent reader checks both sets of 38 cells.

```sh
flutter test test/sheet_border_drawing_test.dart test/sheet_borders_widget_test.dart \
  test/sheet_fills_test.dart test/sheet_format_roundtrip_test.dart
python3 scripts/verification/verify_cell_formats.py
```

The [packaged Mac exercise](NATIVE_CHECKS_2026-12.md#cell-formatting-and-document-comments) also covers the font, alignment and number format dialogs, erasing an edge, Undo and Redo, and a partial word after restart.

## Limits

Direct fill edits cover at most 2,000 cells and border edits at most 20,000. Whole-column formatting and diagonal border drawing are open work. Gradient editing supports 2–32 stops. Complex imported styles can be preserved in their original package without every setting being editable. The Font dialog handles character runs. Direct in-cell editing of mixed styles is separate work. Excel pixel comparison remains open for fonts, number widths, patterns, gradient interpolation and conflicting edges.
