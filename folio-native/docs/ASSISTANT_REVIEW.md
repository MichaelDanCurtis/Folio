# Reviewing a connected report

## What to try

1. In the workbook put 15000 in A1, 12000 in B1 and `=A1-B1` in C1.
2. Write “Explain the variance.” in the document. Place the caret inside that paragraph, attach A1:C1 and ask for a sourced explanation.
3. Inspect the proposal. Each range the assistant read has a worksheet link, revision, sample values, formulas and any calculation errors. Select the link to inspect the source in the grid. Nothing has changed yet.
4. Before applying, change B1 to 14500. The old proposal should show the change from 3000 to 500 at C1 and disable Apply. Return to the intended paragraph or place the caret elsewhere deliberately.
5. Choose **Use current context**. From a source sheet this returns to the document for a writing request. Check the selection, figures and prompt before sending again. Refresh does not contact the model. Dismissing a proposal leaves the file alone.
6. Review a fresh proposal and apply it. Combined paragraph and cell edits share one Undo and Redo step. An attachment to an earlier revision must be refreshed before reuse.

## Check grammar with AI

Choose the current selection, click in a paragraph, or request the entire document. The dedicated grammar action starts a fresh ephemeral Codex thread. It sends the prompt, revision and eligible blocks. Its tool catalog only allows a scoped read and a correction proposal. Workbook reads, workspace samples, A2UI surfaces and unrelated edits are rejected in that thread. The next general chat request starts a new thread. A general chat request for proofreading still uses the general workspace tools.

Links, code, URLs, inline objects and overlong passages can limit coverage. Folio flags partial coverage. Check each proposed change and its reason, then clear individual boxes or use **Clear all** and **Select all**. **Apply selected** recomputes only the checked edits against the original scope. One Undo reverses the group. **Dismiss** leaves the text untouched.

Folio checks the proposed changes and the surrounding paragraphs for changes to numeric expressions, common currency signs, dates, percentages, bracketed citations and common author-year references. It rejects ambiguous text, no-op changes, overlapping edits and stale revisions. This safeguard does not establish that names, verbal amounts or meaning are unchanged. Review those manually. The held-out proofreading evaluation in the roadmap is still required.

## Review rules

Each turn records the workspace, document session, revision, calculation generation, attachment and selected text or cell. Moving a caret alone cannot retarget a running edit. The source comparison checks the entire requested rectangle, up to 2,000 cells, and shows up to six differences per range. Error status comes from the calculator so a literal "#N/A" remains text. An original passage and the text now at that position are a comparison aid. Folio never guesses the new location of a deleted passage.

The tool schema restricts calls to the four advertised operations and rejects extra engine commands, file paths and hidden replacements. Folio constructs exact text edits locally. The engine checks the revision, calculation generation, protected source files, duplicate cell targets and spill or array ranges. A proposal can only be applied once through the review control. Outer file permission and save checks still apply.

An open proposal belongs to one tab and one file session. It expires when that file is replaced or the app closes. The edits you explicitly apply participate in normal history and recovery. The proposal itself is transient. Source reads are evidence of the data the assistant saw. They cannot guarantee that every claim in generated prose follows from those values.

## When the connection drops

Stop releases the pending request immediately. Folio rejects late stream events and tool calls unless both the thread and turn IDs match an active request. Acknowledged turns get an interrupt. Before acknowledgement or after a missed interrupt, Folio closes that connection. A new request starts a fresh conversation after Stop. Existing proposals still require explicit review.

A request has 45 seconds to receive its protocol reply. A running turn has a two-minute idle limit. On disconnection, Folio leaves local editing available and restores an unsent draft for review if there is no newer draft or pending proposal. The grammar action keeps its scope for a retry of the original prompt. Check the current paragraph and attached numbers before resending. Reconnection never resends a request on its own. Diagnostic messages omit the server response and sign-in URL.

The scripted stdio peer exercises event order, double connection, wrong IDs, refused tools, dropped connections, stalled and malformed replies, interruption before and after acknowledgement, account sign-out and retries. The live Stop check uses two synthetic prompts and an existing signed-in session. It requires the interrupt to be acknowledged, closes the peer, reconnects and verifies streamed text from a fresh turn. First-time interactive sign-in and account switching remain separate checks.

## Verification

Run from the native project directory with the Rust library built. The additional offline command is `flutter test --no-pub test/assistant_transport_test.dart` on macOS or Linux with Python 3.

```sh
cargo test --manifest-path rust/Cargo.toml --locked --lib workspace::assistant
flutter test --no-pub test/grammar_review_test.dart test/assistant_conflict_test.dart test/contextual_ai_test.dart test/workspace_view_test.dart test/delta_snapshot_test.dart
```

The Flutter tests drive a disposable workspace with the actual editor, calculator and review controls. They call the tool boundary directly. They cover a late reply, source navigation, removal of an attachment, editing, recalculation without a revision change, one-step undo and redo, and opening another file. The delta test compares the result after 120 operations with the full engine state.

The opt-in provider checks in `test/live_agent_test.dart` and `test/live_grammar_test.dart` use synthetic data. They are separate from this repeatable D10.05 check. Native interaction, screen-reader access and reference Office comparisons remain separate gates.

### Live App Server check on 2026-12-27

With the pinned Codex 0.154.0 runtime the signed-in account listed a different default from the unavailable model selected at thread startup. Folio now retains configured models listed by OpenAI and uses the account catalog's visible default when necessary. Other providers are left alone. This applies only to this assistant thread. It does not edit account or CLI settings.

All four live tests passed together with the bundled App Server and Rust library in the Flutter test harness on 27 December. They covered a connected report, a workbook change, selection grammar, and Stop followed by reconnect. This used an existing development sign-in. Packaged UI sign-in and screen-reader use are still open. The budget sample called all four tools, created the preview surface, kept the workspace unchanged before Apply, moved the total from 20,000 to 20,600 and restored it on Undo. The grammar sample corrected a spelling error and an article while keeping bold text, $25,000 and the untouched paragraph. This checks one example of each workflow. A larger, independently reviewed quality corpus is still needed.

```sh
FOLIO_CODEX_PATH="$PWD/runtime/package/vendor/aarch64-apple-darwin/bin/codex" \
  flutter test --no-pub --dart-define=FOLIO_LIVE_TEST=true --concurrency=1 \
  test/live_connected_report_test.dart test/live_agent_test.dart test/live_grammar_test.dart test/live_stop_test.dart
```

## What changes in the workbook

A proposal that edits cells runs through an isolated copy of Folio's calculation engine. The preview counts changed values across sheets and shows up to 20 examples, with changed errors first and dependent results ahead of inputs. Click a result to inspect its cell. The numbers are raw calculated values. Random and time-dependent results can change on another calculation. Input edits are also listed under **Review changes**. A linked table in this view shows the current live source until Apply.

Folio checks the candidate as a group, including worksheet validation, protected cells, spill and array boundaries. A validation alert blocks a proposed edit even when manual entry would allow an explicit override. Dismiss makes no edit. Replacing the passage, inserting a table and editing the budget form one history entry, including the embedded object's position in the document. This matters for comments and bookmarks after the paragraph.

Use **Forms** at the top of the assistant to see A2UI forms while a response is streaming. Use **Latest reply** to return to the current proposal. If several forms are open, scroll through the list or close the ones you no longer need.

## Connected report check

The deterministic workflow uses Flutter's macOS test variant, real local Rust sessions and a disposable data folder. It calls the same tools as the assistant. It verifies the A2UI comparison, opens a dependent result, dismisses once and applies the revised proposal. Undo restores the original numbers and text. Redo, a restart and a clean open of the saved workspace reproduce the approved document, live table and workbook. Office exports contain a static table and a formula with its cached result. The Word table has no live link back to Folio. Session messages and pending proposals expire.

Use a fresh directory for each run. The read-only verifier needs python-docx and openpyxl.

```sh
export FOLIO_CORE_PATH="$PWD/rust/target/release/libfolio_core.dylib"
FOLIO_CONNECTED_OUTPUT="$PWD/build/connected-check" flutter test --no-pub test/connected_report_test.dart
python3 scripts/verification/verify_connected_report.py build/connected-check
```

The sample uses planned spending of 15,000. Updating actuals from 12,000 to 14,500 moves the variance from 3,000 to 500. The independent readers found 500 in the revised paragraph, the Word table and the result of `=A2-B2` in C2. Microsoft's Open XML validator reported zero errors in both files. Actual Office interactions, editability and layout remain open.


The live connected-report test used a synthetic 15,000 plan, 12,000 actuals and the selected paragraph. Through the workspace screen, the real provider read the source, generated a native Flutter A2UI form, and staged a 14,500 input and replacement prose citing C2. The test switched between the form and the reply, checked the 3,000 to 500 preview and verified Apply and Undo. This is a Flutter widget run with a live provider, separate from a packaged desktop interaction. The deterministic test covers the linked block, restart and exports.

## Runtime scope

The pinned App Server child receives per-process options disabling the shell, web search, plugins, hooks, personal memories, browser and computer use, image tools and additional agents. The application requests no execution environments. The Code Mode dispatcher remains available because the provider used it to reach Folio's dynamic tools in the live tests. Disabling that dispatcher prevented model-driven edits even though text-only responses worked. Folio checks the schema for every incoming tool and declines external approval requests. These options do not edit the user's global settings. They have been tested with the bundled runtime and the current account. They do not establish isolation on every provider or a full review of all possible integrations.
