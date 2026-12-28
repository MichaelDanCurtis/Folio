# Format Painter

Use the paint roller on Home to reuse a style within a document or workbook. A single click paints once. Double-click to keep painting. The strip above the page or grid shows when the tool is active. Choose Done or press Escape to stop. Undo reverses one application at a time.

## In a document

Select the text with the formatting you want. Click Format Painter, then click a word or select text in either direction. The target takes the first selected character's formatting and the source paragraph's alignment, heading, paragraph settings and tab stops. A caret picks up the character immediately before it. Select the first character explicitly at the start of a paragraph.

Only the selected characters receive the character formatting. Paragraph settings affect every paragraph touched. Embedded objects, link destinations, list identity and Office paragraph identifiers stay with the target. For example, painting bold green text over an italic link leaves the words and address intact.

## In a workbook

Select the source cells and click Format Painter. Click a cell to use the original selection size. Drag to set a different rectangle. Check the shaded cells and the address shown in the strip, then release to apply. Dragging back from the lower right works too. Escape during a drag cancels it.

A two-row source such as `B2:B3` repeats down and across `C2:D6`. The fifth row uses the first style and nothing spills into row 7. A smaller rectangle takes just the part that fits. A single cell always means the full source size. Ordinary Paste still requires a single starting cell or a whole number of copies.

The operation copies cell formats and supported conditional formatting. Text, formulas and rich text runs stay in place. An ordinary Copy stays ready to paste with its original formula and style. Finish a Cut before painting. Folio rejects an invalid or stale source, a merged or unsupported destination, a worksheet edge overrun and rectangles over 100,000 cells. Use several smaller selections for larger jobs.

## With the keyboard

| Action | Mac | Windows and Linux |
|---|---|---|
| Pick up formatting | Command+Option+C | Ctrl+Alt+C |
| Apply to the current selection | Command+Option+V | Ctrl+Alt+V |
| Stop painting | Escape | Escape |

The keyboard method keeps the source until you stop. Choose the target with the mouse or keyboard, then use the second shortcut or **Apply to selection**. Clicking a cell alone in this mode moves the selection. The Mac shortcuts leave Control+Option available for VoiceOver. Where AltGr is in use, use left Alt.

See the [packaged Mac exercise](NATIVE_CHECKS_2026-12.md#format-painter) for the saved-file checks, including how to verify the report and worksheet independently.
