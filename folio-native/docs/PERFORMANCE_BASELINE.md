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

## History storage

December 28, 2026 UTC. The [package history test](../rust/src/workspace/package_history_tests.rs)
adds an 8 MiB opaque part to a workbook, renames a sheet 20 times, undoes all
20 changes, then starts a different branch. It counts unique buffers for that
part across all reachable package versions. A full compressed ZIP can still be
needed for each version, and a changed part needs its own bytes.

| Stage | Versions reachable | Before sharing | With sharing |
| --- | ---: | ---: | ---: |
| 20 renames | 21 | 168 MiB | 8 MiB |
| Undo 20 times | 21 | 168 MiB | 8 MiB |
| New edit after Undo | 1 | 8 MiB | 8 MiB |

The initial comparison already included [history cleanup](DOCUMENT_HISTORY_INPUT.md#office-files-and-history-memory).
These are live buffer sizes for a single part. The reduction does not apply
to every file or to total app RSS. The 387-file compatibility report had
identical results before and after this change when import timings were
removed. Of those, 376 completed stable round trips and 11 were refused.

```sh
cargo +1.98.1 test --locked --release --manifest-path rust/Cargo.toml --lib \
  repeated_package_history_retention -- --ignored --nocapture
```

## Opening and saving the standard files

The [file generator](../scripts/verification/create_file_workload.py) creates
two synthetic Office files in a fresh directory. Both use fixed ZIP member
times. The test copies each file into a disposable folder for each edit.

| Input | Bytes | SHA-256 |
| --- | ---: | --- |
| Report.docx | 4,808 | `33dfbf148a468734b7a59fa9cb013ca66ae58b7cd99106927f06b373702ca808` |
| Budget.xlsx | 811,676 | `954f60604559e95a13d12d9d07d1952ebc5da30c54aca0fe4cef6f057ee6f434` |

Each report page contains a numbered heading, two short paragraphs and
one fixed-width table of five rows and three columns. The workbook has
20 sheets, each with 2,500 input numbers in A and a dependent formula
in B on every row. It contains 100,000 populated cells and 50,000 formulas.
The operations prepend `Checked. ` to the first heading and change Sheet 1
A1 from 1 to 4,001. B1 must recalculate from 2 to 8,002.

The [headless desktop test](../test/file_workload_test.dart) starts with
a blank tab and measures Open in New Tab, edit and flush, Save, then Close
Tab, separately for the two formats. The clock runs from command invocation
through settled Flutter test frames. It includes recovery, hashing and file
I/O. File preparation, independent checks and the final reopen are outside
the measured intervals. Both files must save to consistent bytes on every
cycle. Each original and edited report must lay out in 50 pages, with the
expected heading and a table on each page.

The first three pairs warm the process. Results use nearest-rank percentiles
over the following 20 pairs. The memory sample for each pair is taken with
only the blank tab open, after 250 ms of real time and settled test frames.
Retained change compares the last sample with the last warm sample. Peak is
the high-water mark for the complete test process through the last pair.
The benchmark neither forces garbage collection nor disables accessibility.

### Reproduce the file checks

Run from `folio-native` on a quiet Mac. Use a fresh output directory every
time. The independent reader used python-docx 1.2.0 and openpyxl 3.1.5.

```sh
cargo +1.98.1 build --locked --release --manifest-path rust/Cargo.toml
flutter pub get --enforce-lockfile
run=$(mktemp -d "$PWD/build/file-check.XXXXXX")
python3 scripts/verification/create_file_workload.py "$run/inputs"
FOLIO_CORE_PATH="$PWD/rust/target/release/libfolio_core.dylib" \
  FOLIO_FILE_WORKLOAD="$run/inputs" FOLIO_FILE_RESULTS="$run/results" \
  flutter test --no-pub -r expanded test/file_workload_test.dart
python3 scripts/verification/test_file_workload.py
python3 scripts/verification/verify_file_workload.py "$run/inputs" "$run/results"
```

The reader checks order, sample count, original and saved digests, positive
finite timings, and the final successful reopen before reporting results.
It compares all 150 paragraphs, table data, page breaks, sheet names,
values, formulas and cached results. It does not run Word or Excel.
`FOLIO_FILE_WARMUP` and `FOLIO_FILE_CYCLES` can be reduced for development.
Short runs are labeled separately.

### Why closed tabs accumulated

With the accessibility tree enabled, the Flutter 3.44.7 Material slider’s
overlay retained an editor through a traversal identifier even after the
screen unmounted. After opening and closing four files, a Dart allocation
profile following collection showed five workspace models and five editor
screens. Removing that overlay in a diagnostic run left one of each.
The [inline slider](../lib/src/inline_slider.dart) draws the track and
thumb in place and exposes the value, increase and decrease actions on one
accessibility node. With the replacement in both the zoom control and the
gradient editor, the same profile showed just the open workspace and its
screen. The Dart heap after the second pair went from 583,032,672 to
184,039,440 bytes. The [collection test](../test/closed_tabs_test.dart)
checks weak references after two collections while the original tab stays
open. This separate diagnostic deliberately collects and is excluded from
the timing figures.

There was another retention path specific to closing the first tab.
[Closing it](WORKING_FILES.md#releasing-a-closed-tab) now releases its
engine and clears the decoded snapshot. The repeated-file measurement
keeps the first tab open, so the effect of this second fix is outside the
comparison.

### Measured file runs

The December 28, 2026 and January 1, 2027 UTC runs used the same M4 Max
with 128 GiB of RAM, macOS 27.3 (26C62), Flutter 3.44.7, Dart 3.12.2
and an optimized Rust 1.98.1 library. Flutter ran in the debug test shell
with system panels replaced. The first run was built on Portable, the
second on Main External. Other processes were active, so these timings
do not isolate the effect of the code changes. Neither run measures a
cold launch, visible response, power-loss behavior or reference hardware.

| p95 over 20 pairs, in ms | DOCX before | DOCX after | XLSX before | XLSX after |
| --- | ---: | ---: | ---: | ---: |
| Open | 4,041 | 2,022 | 3,369 | 2,322 |
| Edit and flush | 1,386 | 979 | 818 | 674 |
| Save | 1,448 | 975 | 1,155 | 1,066 |
| Close tab | 2,357 | 1,066 | 681 | 524 |

| Whole test process | Before | After |
| --- | ---: | ---: |
| Blank RSS, MiB | 392.33 | 394.45 |
| Peak RSS, MiB | 6,548.61 | 1,926.19 |
| After three warm pairs, MiB | 2,077.69 | 1,520.38 |
| After another 20 pairs, MiB | 6,164.67 | 1,536.08 |
| Change from warm to final | +196.71% | +1.03% |

The second run ended within the 5% retained-growth target. Blank and peak
RSS in the test shell exceeded the roadmap figures. D09.05–07 still need
checks on the packaged build with the 16 GiB reference configuration.
Both runs produced byte-identical edited files. The independent readers
checked all table entries, formulas and cached values. Open XML SDK 3.5.1
reported zero schema errors for both inputs and both outputs.

A repeat with the `d423fa2` Mac package's Rust library in the test shell
used the same inputs and produced the same bytes. After three warm pairs,
20 additional pairs grew RSS from 1,643.59 MiB to 1,669.12 MiB (+1.55%).
Blank RSS was 398.34 MiB and peak was 1,981.17 MiB. The DOCX and XLSX
p95 times were 2.22 and 2.42 seconds to open and 1.04 and 1.12 seconds
to save. Other builds were active. These are repeatability checks.
The reference Mac and visible UI gates are still open.

| SHA-256 | Digest |
| --- | --- |
| December engine | `4591d99b6dc3d6b1af604e72c23b1f674e4e1ebbf4d3967dda07f46a3735a502` |
| January engine | `c2b52461592df83010b86060481fedc7cbf2da2d577aace5421966c36840e2d7` |
| Arial | `525979822591a3447cfc49d943d6f7683508e25543407871c0ed8fed05fd2bd9` |
| SFNS | `44890958f3e0b997028121ed7c7a789f3f5cce227c7a93ce8f86ec0db26da571` |
| Edited DOCX | `1ca2c462e7c87c83f898f315fd2b0ac54cc4978408d7c84aca6e46c2189885f2` |
| Edited XLSX | `c2625822eda3214581726b9e8a24bee628f5e0fde601945a87f43dbfbe0be753` |
