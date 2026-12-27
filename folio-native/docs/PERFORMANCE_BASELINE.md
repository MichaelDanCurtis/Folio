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
