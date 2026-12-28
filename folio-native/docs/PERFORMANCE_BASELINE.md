# Performance baseline

Measured 2026-09-23 on Apple M4 Max, 128 GiB, macOS 27.0; rustc 1.98.1, Flutter 3.44.7; commit 3c12aac. Release build. Median of three runs. The Rust engine numbers are a release build (`cargo test --release`); the Flutter round trip runs under `flutter test` (Dart JIT/debug), so Dart JSON decoding there is slower than it will be in the shipped AOT app.

Workload: 20 sheets × 2,500 rows (A = number, B = `=A{r}*2`), 100,000 populated cells. Each edit changes Sheet 1 A1.

| Measure | Result | ROADMAP §7 target |
|---|---|---|
| Load workspace (`replace`) | 381.7 ms | open ≤ 5 s |
| Engine edit p50 / p95 (200 edits) | 298.0 / 310.3 ms | typing p95 ≤ 50 ms |
| Engine edit, first 10 avg → last 10 avg | 245.4 → 303.1 ms | flat |
| Serialize response p50 / p95 (api::dispatch's `json!({"ok":true,"value":v}).to_string()`) | 69.9 / 72.5 ms | — |
| Engine + response (api::dispatch equivalent) p50 / p95 | 368.1 / 381.6 ms | typing p95 ≤ 50 ms |
| Response size per edit | 7.76 MB | — |
| Flutter round trip p50 / p95 (50 edits) | 448.6 / 461.2 ms | typing p95 ≤ 50 ms |

## Reproduce

    cd folio-native/rust && cargo test --release perf_baseline -- --ignored --nocapture
    cd folio-native && FOLIO_PERF=1 flutter test test/perf_baseline_test.dart

## Known causes (for Phase 2)

- `Core::commit_journal` (`rust/src/workspace.rs`) clones the full workspace into each undo entry and then re-serializes every undo entry to measure total history bytes, so commit cost grows with history length.
- `Core::snapshot` returns the full workspace plus all calculated and formatted values after every edit; `CoreBridge` decodes it in full.

## December 2026 workbook editing measurements

Measured on 2026-12-27 UTC on the reference Apple M4 Max with 128 GiB,
macOS 27.3 (26C62), Rust 1.98.1, Flutter 3.44.7 and Dart 3.12.2. Tests
used the optimized engine. The Flutter test runs the real bridge and the
editor's model, including automatic row measurement. It excludes screen
painting, typing and operating system input latency.

The original 20-sheet, 100,000-cell workload and 50 ms D09.01 threshold
are unchanged. Each column gives the 95th percentile in milliseconds.
The baseline was measured once on the local branch before the optimization.
Each later column comes from a separate run.

| Operation | Baseline | Run 1 | Run 2 | Run 3 | Median after |
| --- | ---: | ---: | ---: | ---: | ---: |
| Engine edit and delta response, 200 edits | 52.40 | 25.71 | 25.49 | 28.44 | 25.71 |
| Prepare and commit with simulated row heights, 50 edits | 67.15 | 31.57 | 31.94 | 34.22 | 31.94 |
| Flutter workspace model with row measurement, 50 edits | 60.84 | 31.91 | 34.96 | 35.36 | 34.96 |
| Undo, 50 operations | 50.74 | 26.72 | 24.98 | 25.65 | 25.65 |
| Direct bridge with full snapshot, 50 edits | 273.09 | 250.31 | 251.13 | 262.62 | 251.13 |
| 1,000 dependent formulas, 50 edits | — | 10.21 | 9.89 | 12.16 | 10.21 |

The final row uses a separate two-column sheet. Each B cell multiplies A2
by its row number. The benchmark changes A2 through the prepare and commit
path, serializes both responses, and checks the final 1,000 results. The
target for this test is 100 ms. Row heights here are supplied by the harness.

IronCalc now collects formula locations and spill anchors in one traversal.
It evaluates formulas in their original order. Folio checks numeric results
while inspecting spill sizes, skipping repeated conversion and publication
when the number did not change. Type transitions, formula replacement,
dynamic arrays that grow or shrink with an unchanged first value, errors and
cross-sheet dependencies have regression coverage. The 387-file corpus
produced identical before and after reports when timings were removed.

The median delta response passes the engine target. Full snapshots still
exceed it. D09.03 needs separate key-to-visible measurements on a packaged
build. The timing here cannot establish that result.

Run the commands above three times in sequence, with no other build or test
running. Set `FOLIO_PERF_OUT` and `FOLIO_PERF_DART_OUT` to different JSON
paths for each run to keep the raw samples separate.

## Mac interaction measurements

On December 28, 2026 UTC, a short diagnostic recording ran on an M4 Max
with 128 GiB of RAM, macOS 27.3 (26C62), Flutter 3.44.7 and Rust 1.98.1.
The packaged Mac app at `bacc17b` used a 1440 × 832 point window on the
built-in display. ZIP SHA-256 was
`4b3c23cb78754a1ca5701e6e8714c2dbee7e5d051f131fef75e5f9adf71058ae`.
The recording used the default blank document and the Mac's installed fonts.
The first observed editable launch includes preview startup, capture setup
and a typed glyph. It does not establish that caches were cold.

| Observed before the change | Recording with two edits and two menus |
| --- | ---: |
| Launch to blank page | 412.94 ms |
| Launch to first visible character | 525.76 ms |
| First key to visible character | 84.69 ms |
| Next key to visible character | 25.32 ms |
| Shift+Left to visible selection | 19.31 and 16.53 ms |
| Shift+F10 to first menu text | 116.88 and 125.83 ms |
| Shift+F10 to last menu action | 291.34 and 308.24 ms |
| Process RSS one second after clearing the text | 339.11 MiB |

A separate three-menu check found first text at 115.73, 123.12 and
112.08 ms. A longer attempt lost foreground focus after 78 complete
edit cycles. It was excluded. These small samples help locate delays.
They cannot establish D09.02, D09.03 or D09.07.

Folio now shows the [spelling and grid menus](KEYBOARD_ACCESS.md) without
staggering individual commands. The widget tests found an animation value
of zero on the first frame before the change. They now require the final
command to be visible and hittable on that frame. This checks a cause of
the delay. The new packaged build still needs a foreground timing run on
the reference machine.

### Reproduce on a dedicated desktop

Use a release candidate in `release/workbook-update`. Quit any other
Folio preview first. Use a dedicated foreground desktop with the Mac
unlocked and the terminal already authorized for Accessibility and Screen
Recording. Do not run this in the background on someone else's desktop.
The tool launches and focuses one disposable preview at a time. It uses a
new recovery folder and private workbook pasteboard. Its own events target
only the child process. Leave the keyboard, window, and display alone while
it runs. It stops if focus is lost during input or the desktop changes.
On interruption, check the one existing preview and its scratch folder
before closing it normally. The harness never force quits an app or
deletes a scratch workspace.

From `folio-native`, compile the [recorder](../scripts/verification/measure_mac_interaction.swift)
and check the [summary tool](../scripts/verification/summarize_mac_interaction.py).

```sh
mkdir -p build/timing
xcrun swiftc -O -parse-as-library scripts/verification/measure_mac_interaction.swift -o build/timing/measure
python3 scripts/verification/test_mac_interaction.py
```

On the designated test desktop, run each batch separately. Archive the
candidate manifest, hardware, display refresh, scale, fonts and cache state
with the two recordings. A fresh process can still use a warm file cache.

```sh
build/timing/measure --foreground 30 1 0 > build/timing/launch.jsonl
python3 scripts/verification/summarize_mac_interaction.py build/timing/launch.jsonl
build/timing/measure --foreground 1 1001 1000 > build/timing/keys.jsonl
python3 scripts/verification/summarize_mac_interaction.py build/timing/keys.jsonl
```

The recorder posts `m`, Shift+Left, Right and Backspace. It finds the page,
visible ink, selection highlight and empty-page hint in frames of the
child window only. It types `recieved` and measures the first text and the
last action of the spelling menu separately. The last action assumes
the English three-suggestion menu and the default ribbon, zoom and page
layout. Check that layout beforehand. A missing target stops the run.
Samples use the WindowServer display timestamp relative to the key event.
The recorder keeps numeric observations and component hashes. It saves
no pictures. After each Quit it checks the child exit, process count,
recovery file and working file associations.

The report uses the nearest-rank 95th percentile. It separates the first
edit of each process from warm cycles. It rejects interrupted recordings,
unexpected event order, changing window dimensions and missing completion
markers. Timing comparisons appear only with at least 30 launches or 1,000
samples of that action. D09.02 also needs a documented cold-start protocol
on the 16 GiB Apple silicon reference. D09.03 requires the complete menu.
Post-edit RSS alone cannot establish idle, peak or retained memory budgets.
