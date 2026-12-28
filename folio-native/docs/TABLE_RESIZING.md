# Resize a table in a document

Drag a border in an editable table. A blue guide shows the current size in points while the text wraps. Release to commit one change. Press **Escape** during a drag to cancel. A click inside a cell still opens the cell editor.

| Drag | Result |
|---|---|
| The line between two columns | One column gains the width the other loses. Other columns keep their sizes. |
| The left edge | The first column changes width. Its opposite edge stays put. The table inset changes when needed. |
| The right edge | The final column changes width up to the text margin. The left edge stays put. |
| A row’s bottom border | An automatic row gets a minimum height. Its contents can still make it taller. An exact row keeps its exact rule, which may clip text. |

A merged cell has no handles along hidden borders. To change those columns, drag the border in a row where it is visible. If a wide imported table extends past the margin, scroll horizontally to reach its far edge.

## Set an exact inset

Click a cell and open **Table properties**. Choose **Left** under **Whole table alignment** and enter **Indent from left (pt)**. The range is 0 through 1,584 points. **Apply to draft** updates the table editor. Apply the draft to change the document. **Undo** reverses that edit. Center and right alignment ignore the inset.

## File behavior

An outer drag converts the displayed grid to fixed widths. Folio keeps right alignment when dragging the left edge of a right-aligned table that fits. It otherwise uses a left inset to anchor the untouched border. A shared border keeps the existing layout mode. Automatic widths are proportional to the available text area.

The editor and page preview use the same horizontal measurements. DOCX export writes the table grid and, for newly fixed or resized fixed tables, the preferred width of the table and its cells. The width of a merged cell spans all its columns. Inherited XML prefixes, custom size attributes and unrelated cell properties carry through. Folio preserves unsupported negative or percentage insets in source XML when those properties are untouched. It displays nonnegative direct insets in twentieths of a point.

Desktop Word comparison is still required for automatic sizing, measured row heights and pagination. The direct drag controls are for tables in the document body. Use the table editor for numeric settings and cell formatting.
