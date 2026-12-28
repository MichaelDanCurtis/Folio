# Desktop tests on macOS and Linux

Run from `folio-native` using Rust 1.98.1 and Flutter 3.44.7. [CI](../../.github/workflows/ci.yml) selects Linux on pushes to development branches. Pull requests and pushes to main use the Mac release engine and native checks. The standard tests do not require a Codex account. Live assistant tests and the large external Office corpus are opt-in.

## Hosted checks

[Run 52203599972](https://github.com/MichaelDanCurtis/Folio/actions/runs/52203599972) on `a7e1bb1` passed the Ubuntu 24.04 branch job on 28 December 2026 UTC. It ran 600 Rust and 583 Flutter tests. Nine Rust tests and eight Flutter tests were excluded by the standard configuration. Both format checks, the engine build and Flutter analysis passed. The Mac job runs on a different trigger. AppKit checks in this branch are local.

## Asynchronous editor checks

Flutter widget time and the native worker clock advance independently. Wait for the dialog, editor content or native completion that matters to the user. Keep pumping widget frames while an export or save waits behind an earlier operation. Use the common driver in [desktop_workflow.dart](../test/desktop_workflow.dart). The test deadline allows ten real seconds per tab during sequential Quit and thirty for a cold dictionary load on a debug runner. These deadlines are separate from the release [performance budgets](../ROADMAP.md#7-performance-and-reliability-budgets).

## Linux

On Debian 12 the test host needs `libglu1-mesa libgtk-3-0 libnss3 libasound2 libgl1 fonts-liberation fonts-dejavu-core fonts-noto-core` in addition to the SDKs, a native build toolchain and normal Flutter CLI dependencies. The workflow lists the corresponding Ubuntu 24.04 package names.

```sh
cargo fmt --check --manifest-path rust/Cargo.toml
cargo test --locked --manifest-path rust/Cargo.toml
cargo build --locked --manifest-path rust/Cargo.toml
export FOLIO_CORE_PATH="$PWD/rust/target/debug/libfolio_core.so"
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub --concurrency=2 --reporter expanded
```

This runs a real Linux Rust library and Flutter's widget test host. It does not create a Linux desktop distribution. The test fonts are local to the host. Linux uses Liberation or DejaVu to exercise wrapping, resizing, pagination and painting. Mac checks use the installed Mac fonts. Differences in line breaks across machines still need a recorded Office baseline.

## Mac

Use the same commands with `cargo build --locked --release --manifest-path rust/Cargo.toml` and `export FOLIO_CORE_PATH="$PWD/rust/target/release/libfolio_core.dylib"`. Also run the six AppKit probes. They exercise the Swift handlers using in-memory events and a private clipboard.

```sh
for probe in scripts/test_macos_*.py; do
  python3 "$probe" || exit 1
done
```

## File operations on both hosts

The app selects its file handling from the OS. A widget test can request the AppKit channel contract explicitly and supply synthetic grants, a picker and menu events. This exercises moving a bookmarked file, denied access, balanced leases, paired document and workbook saves, Save As, outside writes during Save, and menu routing on either host. Native AppKit operation remains a separate [Mac check](NATIVE_CHECKS_2026-12.md).

The standard desktop path uses the selected path directly. Its test fails on any Apple file-access call. It writes two versions, saves a second time without showing the picker, restarts, replaces the working file externally, cancels and saves to a third file. Both previous files must remain byte-identical to their expected versions and the third must reopen with the local text.

```sh
flutter test --no-pub --concurrency=2 --reporter expanded \
  test/standard_files_workspace_test.dart test/working_files*.dart \
  test/recent_files*.dart test/workspace_file_commands_test.dart \
  test/workspace_text_history_test.dart test/untitled_workspace_test.dart \
  test/templates_workspace_test.dart test/document_review_keyboard_workspace_test.dart
```
