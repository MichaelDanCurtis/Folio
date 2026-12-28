# Folio desktop checks for 27 December 2026

These checks used an Apple M4 Max with 128 GiB, macOS 27.3 (26C62), Xcode 27.3, Flutter 3.44.7, Dart 3.12.2 and Rust 1.98.1. The app was a sandboxed, ad hoc signed arm64 build of Folio Native 0.82.0+1. The version was retained during development. Use the source commit and ZIP checksum in [validation](../VALIDATION.md) to identify this build.

All inputs were synthetic. Each launch used an isolated test directory inside Folio’s Mac container and the [one-preview procedure](PREVIEW_WORKFLOW.md). The checks used native menus, save panels and input events targeted at that preview. The screenshots and samples in the local verification folder omit personal settings, access grants and session logs.

## Working files and recovery

| Requirement | Action in the packaged app | Result |
|---|---|---|
| D02.03, D02.04 | Save a DOCX and an XLSX. Quit and relaunch. Use Save As for the workbook, change the second sheet, save in place and quit. Relaunch, edit again and save. | The new destination contained 25 and a formula result of 30. The first workbook retained one sheet, 15,000 minus 12,000 and its original checksum. |
| D02.05 | Choose Don’t Save for one tab and Cancel at the next Quit prompt. Try New on a different unsaved draft, then Open and Close on a restored draft. | Cancel kept the first two tabs editable. New with Don’t Save kept a recovery copy. Cancelling Open retained the restored text. Close with Save wrote a new file before closing. |
| D02.06 | Add “Local edit.” in Folio and append “External edit.” with python-docx on disk. Press Save, cancel the warning, retry and choose Save As. Save again before and after restart. | The external file retained its new bytes. The separate local copy retained all three local edits. The original draft was preserved separately. |
| D02.08 | Search by name, filter DOCX and pinned entries, quit and relaunch, then relocate a pinned test file to a new file identity. Use Locate and remove the entry. | The pin followed the relocated DOCX. Removing the entry left the document’s checksum intact. A separate pinned workbook was visible across tabs and launch. |
| D02.09 | Preview “Recovery draft.”, restore, cancel Save, discard the restored tab, quit and relaunch. Restore the closed draft, then Save from the close prompt. | The recovered workspace had a fresh ID and all the text. The Mac chooser suggested one .folio extension. The three prior snapshot checksums were unchanged. |

The tab strip keeps the Mac window controls clear. With seven tabs open, the menu showed all seven and marked the active one. Choosing the first and then the last revealed the corresponding tab, and closing the two blank tabs returned to the budget. The automated test also reduces the window width and restarts the seven-tab session.

## Document and workbook

- **Spelling and dictionary (W12.02, W12.03).** Right-clicking “recieved” showed suggestions above a divider. Selecting “received” changed the sentence. Command+Z and Shift+Command+Z reversed and reapplied the change. A learned test word remained learned after restart. Ignore once expired with a new review. The second learning could be undone. Shift+F10 opened the keyboard menu. The original DOCX checksum stayed fixed during the dictionary check.
- **Word Count (W12.09, partial).** The annual report showed 472 words and 12 pages. Selection counts and text contributed by notes still need native checks.
- **Worksheet (X03.11, X17.07).** Add sheet selected Sheet 2. The CSV export kept the comma in “Plan, Q1” inside quotes, wrote a UTF-8 byte order mark and exported 20 as the displayed result of 15 plus 5. Subsequent workbook saves left that export intact. Folio restored Sheet 2 through its workspace session.
- **Five-sheet budget (D01.06, X06.02, X07.01).** The Summary sheet showed a plan of 60,000, actual net of 44,400 and variance of −15,600. Sales showed three filtered rows. Entering zero in B2 raised the validation dialog. Cancel kept 20,000. Selecting C2:C4 showed an average of 20,200, a count of three and a sum of 60,600. The status menu added the maximum of 20,300.
- **PDF (D05.04).** The 12-page report preview and native PDF both included two items per month. An independent reader checked all 24 markers beside their tasks and all table values. A separate three-level contents page showed three dot leaders ending at aligned page numbers in the preview and rendered PDF. This rechecks the [September failure](NATIVE_CHECKS_2026-09.md). Exact hanging indents, footnote layout, complex scripts and physical printing are still open.

## Worksheet editing and review

The second packaged build used the same machine and version, application commit
`cf2ceb4d07b6041532996a7f0aa812785fea4faf`. Its ZIP had SHA-256
`17f9d45b54ac4329d36dac4b01016b6066a92e7d5ea5c1b40eaabe6ed34dfe15`.
The synthetic December budget used a private AppKit pasteboard for cells
and an isolated workspace. One preview ran. It exited normally and the
process check returned zero.

| Requirement | Exercise and result |
|---|---|
| X01.06 | F2 opened D4 for caret movement. Arrow keys and Shift selected E5:E6 from F6 in Point mode. Escape cancelled. Starting B8 on Sheet 1, selecting B1 on O'Neill, pressing F4 and returning produced `='O''Neill'!$B$1` and 21. |
| X01.12, X01.07 | Ctrl+D returned 25, 23 and −10 in D2:D4. Copy to E2 adjusted the formulas to −100, −150 and −120 with a thick box, centred bold text and currency. Undo followed by Values Only gave 25, 23 and −10 without formatting. Ctrl+R from D2 through G2 gave −100, −125 and −25. Fill Up and Left from G2 changed B2 to B1 and A2 respectively. Both pointed at text and correctly showed #VALUE! until Undo. |
| X03.06 | Duplicating O'Neill next to its source created O'Neill (3). Name Manager showed the original and copied local UnitCost definitions. Changing only the new A1 to 12 left the three B1 results at 21, 36 and 15. |
| X15.01 | Added a note at D2 and a comment and reply at D4. Resolved, reopened and resolved the thread. Go to cell navigated from the review dialog. Red and purple markers, note, reply and resolved state remained after opening the saved XLSX through Recent files. |
| X08.03, X08.11 | Error Checking proposed 104.3 for the malformed decimal in G2. Apply, Undo and Redo switched between the result and the error. Enabling iteration on `=(D11+10)/2` took 14 steps with a 0.001 tolerance. The link in Calculation Options selected D11. |

The Open XML SDK returned zero validation errors on December budget.xlsx.
The read-only script checks both file formats, including the actual XML
reply relationship, the formula caches and the original input hashes.
The separately tested single-paste regression in [validation](../VALIDATION.md)
was fixed after this Mac run.

## Cut and Paste between worksheets

For X01.10 the packaged preview was built from the code in `450ca80`. Its ZIP SHA-256 was `00e9ef3f8bae009fb32a93fb207fa8c27333c6d418216de5edd7e8654ddb3452`. The native clipboard used a disposable named pasteboard. The app started with a synthetic copy of the December budget, a linked table, a sum at F6 and a placeholder at the destination.

1. Select C2:D4 in Sheet 1. Press Command+X. Check the green outline and use Escape. Cut again from the ribbon. The six cells are still visible.
2. Switch to O'Neill (3), select C3 and press Command+V. The prompt names C3:D5 and one existing cell. Cancel. Select **Paste here** and **Replace**. The new cells retain borders and currency. Command+Z restores the placeholder. Shift+Command+Z reapplies the move.
3. Inspect Sheet 1. C2:D4 are empty. The two totals read 408 and 38 and the formula at F6 points to the new D3:D5. Open the document. Its linked block displays 125, 173 and 110 beside $25, $23 and −$10. The source button selects C3:D5 on the third tab.
4. Save **Moved budget.xlsx** and a **Moved budget.folio** workspace copy. Open the latter from Recent. The title, new source and numbers persist. Quit and verify zero app processes.

The independent [reader](../scripts/verification/verify_cell_moves.py) checks both files, including the ownership of the note, the resolved thread with its reply and the linked report. The SDK found no errors. The reader issued a default style warning for this older workbook. Newly generated styles now include Normal. The narrow ribbon adjustment after this run was tested separately at a width of 1,152 pixels.

```sh
python3 scripts/verification/verify_cell_moves.py "release/workbook-verification/Cell moves"
(cd "release/workbook-verification/Cell moves" && shasum -a 256 -c SHA256SUMS)
```

## Recheck the saved results

Use the [daily workflow](DAILY_WORKFLOW.md) reader environment. From the native project directory, with the local evidence folder present, run the following read-only checks.

```sh
python3 scripts/verification/verify_daily_desktop.py release/verification/Desktop
python3 scripts/verification/verify_workbook_review.py release/workbook-verification
python3 scripts/verification/verify_daily_workflow.py release/verification/Daily
python3 scripts/verification/verify_connected_report.py release/verification/Connected
(cd release/verification && shasum -a 256 -c SHA256SUMS)
```

The local package includes app-only screenshots and synthetic files from successive checks. The first launch used a test folder outside the sandbox and failed before any document opened. The empty error window did not respond to Quit and required ending that one process. The failure screen now offers Quit. Later launches used the correct sandbox path and exited normally. The tab-control overlap, stale tooltips, missing list markers, doubled extension and clipped active tab were fixed and rechecked.

The [live Codex checks](ASSISTANT_REVIEW.md) used the bundled runtime in a Flutter test harness. The native screenshots show the assistant disconnected. Fresh sign-in, VoiceOver, physical printing, the prior Linux save failures and the [reference Office exchange](status/OFFICE_BASELINE.md) remain open.

## Formatted clipboard

The ZIP from `cb72e33` had SHA-256 `ff23768967910775251e5f4e15785499144e6373965501eab6bc7d7906526175`. This test used one packaged Mac preview with an isolated workspace and `FOLIO_PRIVATE_CLIPBOARD=1`. The native reader and writer used a disposable AppKit pasteboard. The general clipboard was untouched.

1. Select the styled “April budget   408” line. Cut, paste, undo and redo. The first run kept its blue 18 pt bold Georgia and the amount kept its green 16 pt italic underline. Shift+Command+V used the destination formatting. Undo removed the plain paste.
2. Copy `Quarterly!A1:B4` to the document. The result was an editable table. Undo and redo, then use **Edit table** to change the second header from Actual to Confirmed. Save both DOCX and a workspace copy. The source still said Actual. The document showed 125 for the calculation and excluded the text in D1.
3. Reopen the DOCX. Select all, right-click and use Cut, then Paste. The heading and table returned. Select the table alone and copy into the spreadsheet at D3. Undo and redo. Save XLSX and reopen. D3:E6 showed the changed header and the three amounts. The formula in B2 and the total 408 survived. Quit normally and confirm zero instances.

The local folder `release/workbook-verification/Formatted clipboard` contains the three files, 16 screenshots, a readback report and hashes. To check another run, use the same file names and a Python environment with python-docx and openpyxl.

```sh
python3 scripts/verification/verify_document_clipboard.py "release/workbook-verification/Formatted clipboard"
```

The independent reader reported a removable worksheet extension on the original XLSX. Follow-up exports omit the tag when no filter could have hidden a row. Separate AppKit tests cover RTF and HTML from outside Folio. Word and Excel were unavailable on this Mac.

## Worksheet transfers

In a single packaged Mac process, two isolated workspaces each had a month tab and a Rates tab. The destination already held 201 on its month tab. Right-clicking April and choosing **Move or copy to workbook…** offered a copy to **April (2)**. The review named Rates and warned about changed results. Confirming changed the total with reserve from 418 to 458. Undo removed the copy and showed the original 201. The source still showed 418.

A move to the same destination removed April from the source, leaving Rates. Undo in the source restored the original total. Undo in the destination removed the received tab. Redo in each restored the move. The self-reference became `='April (2)'!B6`. Both XLSX files, Folio workspace copies and their companion DOCX reports were saved through the native choosers. On restart the data was correct, but the target incorrectly asked for a second save. Saving the synthetic file again produced identical bytes.

After the recovery fix, a new May pair repeated the move, Undo, Redo, save, Quit and restart. Both workbooks reopened marked **Saved** and Quit required no additional save. The [independent check](../scripts/verification/verify_native_sheet_transfer.py) verified the two reports, tabs, formulas and cached 408, 458 and 408 in both runs. The Open XML SDK reported no errors in the four XLSX and four DOCX files. Screenshots and checksums are in the local release folder under `workbook-verification/Worksheet transfer`. The preview guard showed zero processes before launch, one during use and zero after normal Quit. This is Mac evidence for X03.12.

## Cell formatting and document comments

On 28 December UTC, two local 0.82.0+1 sandboxed builds exercised one synthetic budget and report. Each started from zero Folio processes and ended with a normal quit and a zero-process check. File panels wrote to a dedicated folder. The second launch used the first workspace and its saved files.

1. **Font, alignment and numbers (X04.01, X04.03, X04.04).** In `1c1ca32`, set A1:D1 to bold green Georgia 13, centred both ways and wrapped. Apply a pale green solid fill. Use the custom currency code in [Cell formats](CELL_FORMATS.md) on B2:D5. The grid shows a $408.95 budget, $399.00 actual and a red ($9.95) variance. The formulas still calculate.
2. **Fill and borders (X04.07, X04.08).** Apply a medium dashed green line under the heading and above totals and a double green line below totals. In B7:B9 use an orange hatch on cream, a 47° three-stop white, green and blue gradient and a centred white-to-blue gradient. Draw a double green grid across C7:D9, erase the C8/D8 boundary, Undo, then Redo. Save `June formats.xlsx`.
3. **Body comment (W13.01).** Select “June budget” in the first sentence, press Command+Option+A and post a comment. Add a reply, edit, resolve and reopen the thread. Delete the reply and undo. Delete the thread and undo. Resolve and use **Go to text**. Only “June budget” is selected. Save `June formats.docx` and a workspace copy, then quit.
4. **Restart and characters (X04.02).** The resolved comment and reply persisted. In `8350f6d`, shared double edges display as one pair of lines. Select the first three letters of “Approved” in A8 through **Font → Format selected characters** and apply bold green. Draw a second double grid across F7:G9. Save `June details.xlsx` and a second workspace copy. Quit.

The independent reader found the three formulas and caches in both spreadsheets, the erased edge on both sides, and precisely two runs in the second A8. Only “App” has the new formatting. Both workspaces have the same resolved thread. The DOCX has the expected authors, reply link and exact range at offsets 4 through 15 (exclusive). Open XML SDK found zero schema errors in the three Office files. No desktop Office comparison was made.

With python-docx 1.2.0 and openpyxl 3.1.5, run the following against the local exercise archive. The SHA-256 of `SHA256SUMS` is `aa3093c35c4953fa1387ffada4ee2035cb0008789e33afaeb0e804b1456c3e09`.

```sh
folder='release/workbook-verification/Cell formatting'
python3 scripts/verification/verify_native_formats.py "$folder"
(cd "$folder" && shasum -a 256 -c SHA256SUMS)
```

## Document status and proofing

On 28 December UTC, a sandboxed Folio 0.82.0+1 Mac preview used an isolated three-page Harbor report with two explicit page breaks, one six-cell table, a manual line break and a footnote. Preview ZIP SHA-256 was `74f77ada23dbc7aec5de9b07210d565fa092a3bb0fabba8d7d8bc02c02bed81d`. Each run began with zero Folio processes, used one window and ended with a normal Quit and zero processes.

| Requirement | Action | Observed result |
|---|---|---|
| D01.05 | Open Go to page with Ctrl+Alt+G. Enter 9, then 3. Open the bottom preview button. Return and click the counter to go to 2. | The dialog disabled Go to and Preview for 9. The caret moved to Next steps and preview opened on page 3. Page 2 placed the caret at Expenses. |
| W12.09 | Click Word Count with the checkbox on, then off. Select “Please review” and press Ctrl+Shift+G. | Including notes gave 38 words and 14 paragraphs. The body alone gave 35 and 13. Both showed three pages and 14 body lines. The selection had two words, 12 non-space characters and 13 with the space. |
| W17.02, W17.04, W17.07 | Keep the selection and switch to Draft. Toggle ¶, zoom to 125%, choose Whole Page and then Page Width. | Draft expanded the writing area. Spaces, paragraph ends and a line break appeared. The two fit commands restored the paper view at 49% and 118% on this window. The selection survived. Revision stayed at zero. Only Draft was exercised from W17.04. |
| D01.05, W12.01, W12.02 | Switch to UK English, save DOCX and budget, quit and reopen. Right-click “labor”, choose “labour”, Undo, Redo and save. | The restored report showed en-GB, 35 words and three pages. The proofing menu separated suggestions and dictionary actions from editing actions. Clicking the suggestion changed the flagged word. Undo restored the saved state, Redo restored the correction. The report stayed on page 2. |

The local evidence in `release/workbook-verification/Document status` contains 23 screenshots, two Folio snapshots, two DOCX copies and the XLSX, Open XML SDK output, independent readback and checksums. The corrected DOCX SHA-256 was `3aa3a62e73fffa5e7622a705eebc3490d30281e707eb827c7dfe3887397f45ee`. The SDK reported no schema errors for either file. The [reader](../scripts/verification/verify_document_status.py) verified the note, paragraph boundaries, table text and budget formula with a cached 600. It compared the saved workspace content before and after correction. See the [count and navigation limits](DOCUMENT_STATUS.md#what-the-numbers-mean).

```sh
python3 scripts/verification/verify_document_status.py "release/workbook-verification/Document status"
```

A second build with synchronous mouse correction used ZIP SHA-256 `b5ee1afb9f4f177ca0bf19ed632619552e6d26379601e95561e9c3aff8400c1e`. Reopen the saved report, right-click Harbor in the heading and select Harbour. Undo restored Harbor at revision 5. Redo and Save produced `Corrected heading.docx` at revision 6. The independent reader verified both UK spellings and the SDK found no errors. Quit returned the Folio process count to zero.

## Keyboard navigation and accessibility

On 28 December UTC, the 0.82.0 Mac preview built from the sources in `98581ed` opened a disposable **Navigation check** workspace. One instance ran throughout. The [keyboard guide](KEYBOARD_ACCESS.md) describes the controls.

- The selected word “budget” stayed selected while F10 and Down reached Bold. Enter changed the report once. Word Count reported one word and six characters. F6 stayed in that dialog. Undo restored the text style. A draft in the assistant remained unsent when focus returned to the editor.
- The name box selected Budget A2:A3. Values 450 and 150 gave an average of 300 and a sum of 600. Extending to A4 included the sum formula. Shift+F10 opened the cell menu. The status menu added Maximum and reported 600 across the three cells. The Formulas tab exposed Formula inspector.
- A4 contained `=SUM(A2:A3)`. Editing to `=SUM(A2:A3)+25` and leaving with F6 moved focus to Budget and changed revision 2 to 3. The displayed result was 625. Undo restored 600 at revision 4. Shift+Space and Shift+F10 opened the whole-row menu. Cancel in the Quit prompt returned to the same window. F1 worked, a second Quit asked again, and discarding the fixture exited with zero processes and no engine warning.
- The Mac accessibility snapshots contained 73 named application buttons on document Home, 65 on worksheet Home and 71 on Formulas. The count excludes the three system window controls. Zoom reported 100%. The focused formula field exposed its text. The grid sent five [verified announcement payloads](../scripts/verification/verify_grid_announcements.swift) for A3, A4, A3:A4, A2:A4 and the return to the grid. The preview alone exposed its accessibility tree. VoiceOver and global settings were left alone.

Local evidence under `release/workbook-verification/Keyboard access` includes 16 screenshots, 13 Mac accessibility snapshots, the notification log, [readback](../scripts/verification/verify_workspace_focus.py) and checksums. To replay the announcement check, compile the Swift script with `swiftc`, pass the packaged preview PID and follow the six keystrokes at the top of the script while Mac accessibility is active. The test checks the exact values on a synthetic Budget sheet. The broader D04 command audit, VoiceOver speech and custom-action delivery remain open.

## Format Painter

On 28 December UTC, the ad hoc Apple silicon build ran the synthetic **Pier estimates** report and budget with one isolated workspace, a private clipboard and a single app process. These checks cover D03.10 and X04.12. The [instructions](FORMAT_PAINTER.md) describe the commands and limits.

1. Pick up the bold green word **Budget** and paint **Materials** and **Deck**. In keyboard mode drag backwards across the linked word **survey** and apply with Command+Option+V. Undo restores the original italic link. Redo restores its bold green formatting.
2. Copy F2 (`=B2+C2`, orange, three decimals) normally. Select the green and blue source B2:B3. Drag from D6 to C2 and inspect the preview before release. One Undo restores all ten cells. Redo repeats the two-row pattern and stops at row 6. Paste in F4. The result is `=B4+C4` and displays 490.000.
3. Pick up B2 with Command+Option+C. Select B8:C8 with Shift-click and B10:C10 with Shift+Right. Apply with Command+Option+V at each stop. Escape ends the tool. Check that D6 still reads `=C6-B6` and displays -140.00.
4. Save the report as DOCX, the workbook as XLSX and a workspace copy as Folio. Quit and reopen. Check the painted words, hyperlink, alternating styles and formulas. The first run exposed a false save prompt for an unchanged workbook after restart. Saving at the prompt produced an identical XLSX. The regression tests now cover first Paste or Paint, a newly added sheet, a real edit and Undo.

The repeat, saved as **Pier audit** on d91d422, reopened with both files marked Saved and quit without prompting. Both Office files were byte-identical to the first run. All three output checksums were unchanged by the restart. The app process returned to zero after each quit.

The Open XML SDK found zero errors in the DOCX and XLSX. Python-docx and openpyxl independently checked the exact four formatted words, the external hyperlink destination, all 34 populated cells and nine cached results, along with number formats, colours, fills, adjacent unpainted cells and the matching workspace. To replay the readback with the three files together, run the command below with Python, python-docx and openpyxl.

```sh
python3 scripts/verification/verify_native_painter.py "/path/to/Format Painter" --name "Pier audit"
```

The local evidence is in `release/workbook-verification/Format Painter`. Desktop Word and Excel comparison is still open.

## Document Home

[Text formatting](DOCUMENT_HOME.md) was exercised with a synthetic **Garden report** and Budget sheet on the packaged Mac app. All copies and screenshots use isolated test data.

1. Select **Budget**. Check the missing Aptos notice, choose the installed Georgia family and enter 13.5 points. Apply custom text shading `F0AB12` and then a yellow highlight.
2. With the caret in the next line, choose turquoise. Click **Materials**, drag backwards across **Deck costs** and click the italic **survey** hyperlink. Escape stops the pen. Undo drops the last mark and Redo restores it.
3. Capitalize `conTRACT` and clear the bold red formatting. Select **Autumn**, change its size by one point, then use Grow, Shrink and Grow to reach 14 points. Save the DOCX, a workspace copy and the attached workbook.
4. Reopen and check the first drag, Command+Shift+Period and Command+Shift+Comma. **Autumn** grows to 16 and returns to 14. Copy **Budget** and paste it after another paragraph. Remove the copy’s yellow highlight and verify the orange shading reappears. Undo the two edits, save and quit. Confirm the last process exited.
5. On 83cb48f, restart and immediately drag to select **Autumn**. The menu stays closed. Right-click, dismiss with Escape and confirm the word stays selected. Grow and shrink with both shifted punctuation shortcuts, save and quit. The result revalidated with zero processes left.

The Open XML SDK found zero schema errors. Python-docx and openpyxl checked all seven paragraphs, the table, the hyperlink, the exact formatting including both colors, and the 33 cells and eight formula results against the workspace and expected values. The test covers supported content in this fixture. The Office desktop exchange remains open.

```sh
python3 scripts/verification/verify_native_home.py "/path/to/Document Home"
```

## Document links

On 28 December 2026 UTC, the packaged Mac app with the code in f4fb8a4 opened a synthetic two-page Garden links report with one budget sheet. The check used the private clipboard and an isolated data folder, with at most one preview running. The local `release/workbook-verification/Document links` folder contains 28 captures, the original and saved workspaces, DOCX and XLSX files, independent results, manifest and checksums.

1. Select the title. Hover over **survey** and right-click it. The ScreenTip disappears and the menu offers actions for the link. Remove it and Undo. Use Command+K to change just the address and then just the note. Hover after each edit and check that the visible address and note update without changing the italic label.
2. Select **Budget and forecast** backwards. Link it to **Order summary** with a note. Undo and Redo, click the link and press Option+Return. Folio selects the heading on page two. Link **Return to introduction** to the title and Command-click it.
3. Enter `office@example.org` on **Contact the office**. Check the mail address on hover and the bold red first word. Link **Project** in the first table cell to **Order summary**. The draft stays at revision 9 until Apply. Command-click the label on the page and check the page-two selection.
4. In Layout → Headers & footers use the link button to add a site to **Garden team**. Apply. Save Word, workspace and Excel separately. Quit, restart, check both website tips and click **Project** normally to edit the cell. Cancel and Command-click it to jump. Quit and verify zero previews.

The Open XML SDK reported zero errors for both exports. The [independent check](../scripts/verification/verify_native_links.py) covers 22 paragraphs, nine cells, the two exact bookmark ranges, every linked run and note, the header's separate relationship, removal of the former URL, unchanged formatting, the matching Word package inside the workspace and all 33 cells and eight saved formula results in the workbook. The test never opened a browser or mail client. Desktop Word comparison is still open.

```sh
python3 scripts/verification/verify_native_links.py "/path/to/Document links"
```

## Table resizing

On December 28 UTC the packaged Mac app opened a disposable **Deck schedule** with four paragraphs, a four-row table, and the Budget worksheet. The blue heading spans all three columns. No personally authored file or shared clipboard was used.

1. Start dragging the first visible column divider to the left. **Deck timber estimate** wraps. Escape restores the width without a revision. Repeat the drag and release. Check that the adjacent column grows, the far edge stays fixed and one Undo and Redo restore each layout.
2. Drag both outer edges inward on the merged heading and the last row down. Click **Project**, choose **Table properties**, and set **Indent from left** to −3. Check the inline warning. Enter 24.5 instead, apply the draft and choose **Apply changes**. Open page preview.
3. Save Word, the workspace, and Excel separately. Quit normally. Check zero processes, then reopen the saved state in the updated build and cancel another drag. Confirm that the guide stops at the merged heading.

The [independent reader](../scripts/verification/verify_native_resize.py) found the same grid in the workspace and DOCX. Column widths were 89.75, 216.8 and 88.45 pt. The table inset was 24.5 pt and row four had a 67.25 pt minimum. The merged heading, shading, surrounding paragraphs, mixed formatting, link, 33 worksheet cells and eight saved calculations survived. The Open XML SDK returned zero errors for both exports.

```sh
python3 scripts/verification/verify_native_resize.py "/path/to/Table resizing"
```

## Inline pictures

The packaged Mac build on December 28 UTC used a private pasteboard and a disposable report named **Picture study**. Its six paragraphs include a survey hyperlink, a red bold word and the two words **Site photo**. The companion Budget has 33 populated cells.

1. Select **Site photo** from right to left. Choose **Insert picture** on Home. Cancel the picker. The two words stay selected and the revision stays at zero.
2. Choose the 256 × 256 transparent PNG. The picture replaces those words. Undo restores the words, Redo restores the picture. Press Shift+Left, Command+C, Right and Command+V. Two pictures appear next to each other. Undo returns to one.
3. Check the one-page preview. Export PDF and save the DOCX, the workspace and the XLSX separately. Quit normally. Check for zero instances, launch once and check for one. The reopened report shows the picture, revision 5 and **Saved**. Quit without a prompt. The recovery file still matches the workspace copy byte for byte.

The [independent reader](../scripts/verification/verify_native_pictures.py) found one drawing in paragraph five, one image relationship and one media part. The DOCX and workspace kept the original PNG bytes. The PDF had selectable text, one matching RGB image and an identical alpha mask. Comparing all 65,536 pixels over white gave zero channel difference. The hyperlink, red bold text and all eight workbook calculations survived. The Open XML SDK found zero errors in both Office files.

The first run found a restart issue in **Picture report**. Reloading a native picture container added a false Word baseline and a save prompt. The corrected build reopened the affected file, saved it and quit normally. The engine also checks two consecutive reloads and rejects lookalike records with changed content, attributes, source type or Word body. See the [picture guide](DOCUMENT_PICTURES.md) for scope and limitations.

```sh
python3 scripts/verification/verify_native_pictures.py "/path/to/Document pictures" --name "Picture study"
```
