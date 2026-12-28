# Getting around Folio with the keyboard

Press **F1** in the document or worksheet for a short guide to the current editor. On a Mac, hold Fn as well if the top row adjusts the volume or brightness. A dark outline with a light edge marks focused controls. The document keeps its caret or selection, and the worksheet keeps its green active cell.

## Move between areas

| Key | What it does |
|---|---|
| F6 or Shift+F6 | Move forward or backward through the visible areas. From the editor, visit ribbon tabs, name box and formula bar, worksheet tabs, status bar, task pane, quick access, workspace navigation and back to the editor. Skip areas that are absent. |
| F10 | Focus the current ribbon tab. Left and Right switch tabs. Home and End reach the first and last tabs. Down enters the commands. |
| Tab or Shift+Tab | Move between controls. A cell edit still commits with Tab. |
| Space or Enter | Use the focused command. In a menu, use arrow keys to choose an item. |
| Escape | Dismiss the open menu or dialog first. From a workspace control, return to the editor. |
| Ctrl+F6 or Ctrl+Shift+F6 | Switch to the next or previous open file. |
| Command+K on Mac or Ctrl+K | Insert or edit a [hyperlink](DOCUMENT_LINKS.md) in the body, table cell, header or footer. |
| Option+Return on Mac or Alt+Enter | Follow the link at the caret in the document. |
| Shift+F10 | In a worksheet, open the menu for the selected cells, row or column. In the document, open the spelling menu at the selected word. |
| Command+Option+C and Command+Option+V on Mac, Ctrl+Alt+C and Ctrl+Alt+V elsewhere | [Pick up and apply formatting](FORMAT_PAINTER.md) in a document or workbook. Repeat on other selections, then press Escape. |

## Format selected text

Hold Command on a Mac or Ctrl on Windows and Linux. Press Shift+Period for the next larger font size or Shift+Comma for the next smaller one. Press the right or left square bracket with the same modifier to change the size by one point. Shift+F3 cycles case. Escape dismisses an open context menu first and stops a running [highlighter](DOCUMENT_HOME.md) or Format Painter on the next press.

## Try a report and budget

1. Select a word in your report. Press F10, choose Home, press Down to reach Bold and press Enter. Press F6 until the page control is outlined, then Tab and Enter to count the selected text. Escape closes the dialog. A second Escape returns to the document.
2. Move to the assistant with F6. Type a question and press Escape. The draft stays in the pane. Returning to the editor sends nothing. If Find or Writing is open, F6 visits that pane instead.
3. Choose Workbook from workspace navigation. From the grid press F6 twice, enter `A2:A3` in the name box and press Enter. Shift+F10 opens the cell menu. Close it, then move to the status bar and Tab to the selection totals. Enter lets you add Maximum.
4. Use the name box to visit a formula cell. Press F6 twice and Tab into the formula bar. Edit the expression and press F6 to commit once and move to the worksheet tabs. Press Escape and undo the change from the grid.

## What was checked

The [packaged Mac run](NATIVE_CHECKS_2026-12.md#keyboard-navigation-and-accessibility) exercised these paths with synthetic data. The [widget tests](../test/workspace_focus_test.dart) also check both directions, multiple open files, hidden destinations, dialog boundaries, command names, displayed zoom, edit history and selection announcements.

When Mac accessibility is active, the grid sends the current sheet, selection, dimensions and displayed active value. It waits 100 ms for rapid movement to settle. Entering another field, switching worksheets or opening a dialog prevents a pending grid announcement from interrupting that work. [Cell actions](CELL_ACTIONS.md) have a separate native delivery check.

The Mac accessibility tree records button names and the focused formula value. It can expose a group around an unfocused field without reporting its text. The Mac notification check verifies what Folio sent. Hearing and operating the complete workflow with VoiceOver, full command coverage, focus order in every dialog, input methods and very narrow windows remain open.

## Context menus

F7 on a spelling issue and Shift+F10 on a cell now reveal all visible
commands together. The same applies to the document context menu, sheet
tabs, row and column headers and workbook status options. Press Escape
to dismiss without changing the document or selection. The spelling
suggestions keep their divider above the other commands.

The [proofing test](../test/proofreading_desktop_test.dart) and
[grid test](../test/workspace_focus_test.dart) check the first rendered
frame. See [Mac interaction measurements](PERFORMANCE_BASELINE.md#mac-interaction-measurements)
for what was timed on screen.
