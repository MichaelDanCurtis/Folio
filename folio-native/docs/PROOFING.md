# Editing with local spelling and grammar

Folio checks English text with its bundled Rust proofreader. No sign-in or network is needed. The Writing panel controls local spelling, grammar, optional style checks and the English dialect. A separate [Check grammar with AI](ASSISTANT_REVIEW.md#check-grammar-with-ai) action sends chosen passages to the provider for review.

## Try it on a document

1. Type **We recieved a letter.** Make the misspelled word bold. Put the caret on the word or right-click it. Keyboard users can press **F7** or **Shift+F10**, then use the arrows and Return. Escape preserves the text.
2. Choose **received**. Check that only that word changed, its formatting survived and one Undo restores the spelling. The divider separates proofing actions from editing commands.
3. Choose **Ignore once** to skip this occurrence in the current review. Editing the document or changing the proofing settings starts another review.
4. Choose **Add to dictionary**. The word disappears from spelling results across open tabs. Choose **Undo** on the confirmation to forget it. A saved word survives restart. Dictionary changes do not change the text or its history.

A click on a correction changes the editor before a following save, Undo or keystroke can reach the engine. A [mouse test](../test/spelling_menu_test.dart) holds an earlier operation open across mouse-up, saves immediately and reads the corrected text back from disk. The test checks the selection, formatting, immediate Undo and typing after a correction.

If a check is already running when you ask for corrections, Folio waits for the current paragraph. Requests for the same version share one check. Results from older text cannot replace current suggestions.

Folio checks the current paragraph first, including when the caret moves into a paragraph beyond the first 100,000 UTF-16 units. The remaining automatic scan covers complete paragraphs in that initial region. A paragraph over 12,000 units is skipped. A partial scan is reported. Code, hyperlinks, addresses, URLs and embedded objects are masked without shifting offsets. Language and paragraph text both participate in the result cache. Settings and the personal dictionary share a single ordered writer with atomic replacement and error reporting. A malformed dictionary is left in place.

The [packaged Mac test](NATIVE_CHECKS_2026-12.md) exercised the right-click replacement and divider, keyboard history, Ignore once and dictionary changes across a restart. See [AI grammar review](ASSISTANT_REVIEW.md#check-grammar-with-ai) for the separate opt-in workflow.

## Table cells, headers and footers

In an editable table cell, header or footer, right-click an underlined word
and choose a replacement above the divider. **Shift+F10** opens suggestions
for the selected word. **F7** also finds a marked passage when the caret is
on clean text. **Next suggestion** moves forward and wraps to the beginning.
Use the arrows and Return to choose a correction or Escape to leave it alone.

The count covers the current draft. **Ignore once** applies to that draft.
**Add to dictionary** updates the shared dictionary immediately. Choose
**Undo** beside its confirmation to forget the word. Canceling a text edit
leaves dictionary changes in place. The Writing panel controls the English
dialect and which local checks are enabled. Open it before starting the edit.

An applied suggestion is one draft Undo. **Cancel** discards the draft.
**Apply** commits your edits as a single document revision. Linked sections
follow the selected header or footer, as described in the dialog. A switch
to another cell retires old suggestions. A protected header, missing review
author or active change recording blocks edits in the header dialog.
The document-wide Writing panel and AI grammar action still check body
text. Open individual cells, headers and footers for these local controls.

### Reproduce the saved file checks

Use a fresh directory and the [test library](../VALIDATION.md).
The independent Python reader requires python-docx 1.2.0.

```sh
export FOLIO_CORE_PATH="$PWD/rust/target/release/libfolio_core.dylib"
export FOLIO_DRAFT_PROOF_OUTPUT="$(mktemp -d)"
flutter test --no-pub test/draft_proofreading_test.dart
python3 scripts/verification/verify_draft_proofreading.py "$FOLIO_DRAFT_PROOF_OUTPUT"
```

The [six draft tests](../test/draft_proofreading_test.dart) use the native
local checker with the Flutter test shell, isolated storage and simulated
file panels. They cover mouse-up, preserved bold text after an emoji, the
menu divider, keyboard activation, a grammar correction, changing cells,
scrolling, Cancel, history, dictionary Undo and reopening. The independent
reader checks the four saved DOCX files, including neighboring cells,
nested tables, section links, affected sections and unrelated ZIP parts.
The clean 47-row table and two section edits had zero Open XML errors.
The older merged-table sample kept its [three existing shading
errors](TABLE_ROW_SPLITTING.md). Word desktop and VoiceOver remain to check.

## Controller measurements on 27 December 2026

The test edits paragraph 120 of a synthetic report and waits for the correct suggestion for the active word. It times the first notification, then 20 different warm edits. The engine uses release mode, the controller runs under Flutter test on an M4 Max with 128 GB, macOS 27.3. All times are milliseconds.

| Metric | Earlier build | Run 1 | Run 2 | Run 3 |
|---|---:|---:|---:|---:|
| First suggestion | 1124.35 | 467.43 | 461.62 | 466.33 |
| Warm suggestion p95 | 663.17 | 185.16 | 185.17 | 186.48 |
| Prepare corrected rich text p95 | 4.76 | 4.70 | 4.96 | 4.91 |

These measurements end before composition and display. They cannot establish the visible underline or click-to-display budget. The automated checks cover long unbroken input, preserving UTF-16 positions and a moved caret, delayed background results, mouse and keyboard use, restart, undo and disk failure. Accuracy and accessibility still require separate evaluation.

```sh
export FOLIO_CORE_PATH="$PWD/rust/target/release/libfolio_core.dylib"
flutter test --no-pub test/proofreading_test.dart test/proofreading_desktop_test.dart test/spelling_menu_test.dart test/grammar_review_test.dart
FOLIO_PERF=1 flutter test --no-pub -r expanded test/proofreading_latency_test.dart
```
