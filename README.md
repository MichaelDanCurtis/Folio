# Folio

The active application is [folio-native](folio-native/) in this Git checkout. From the checkout, run `git rev-parse --show-toplevel` to locate the repository on the mounted drive.

## Active application: folio-native

The desktop-first Flutter and Rust application is in [folio-native](folio-native/).

- [Flutter interface](folio-native/lib/) — application entry point: [main.dart](folio-native/lib/main.dart).
- [Rust engine](folio-native/rust/) — source entry point: [lib.rs](folio-native/rust/src/lib.rs).
- [macOS integration](folio-native/macos/).
- [Product roadmap](folio-native/ROADMAP.md).
- [Daily report and budget](folio-native/docs/DAILY_WORKFLOW.md), [connected report](folio-native/docs/ASSISTANT_REVIEW.md) and [packaged Mac checks](folio-native/docs/NATIVE_CHECKS_2026-12.md).
- [Requirement status](folio-native/docs/STATUS.md) and [test results](folio-native/VALIDATION.md).
- [Execution goal prompt](folio-native/docs/GOAL_PROMPT.md).
- [Build and usage instructions](folio-native/README.md).

Run development commands from `folio-native`. The external drive was originally mounted at `/Volumes/Main External` and the December test checkout was at `/Volumes/Portable/Development/Folio`. Use the checkout on the mounted drive for ongoing work.

## Earlier prototype: folio-desktop

[folio-desktop](folio-desktop/) contains the earlier Electron prototype. Continue product development in `folio-native`.

Migration note: copied build caches may contain absolute paths to the original directory. Regenerate affected caches when building at the new location; copying files does not verify a new build. Historical validation archives retain their original paths as evidence.

## Repository contents

The repository includes application source, vendored source dependencies and their license files, tests and fixtures, build scripts, roadmap, and validation documentation. Generated builds, downloaded runtimes, dependency caches, and local release/validation archives are excluded from Git and retained on disk.

The primary application is Flutter/Dart plus Rust. Start with the [native project README](folio-native/README.md) for toolchain and build instructions. See the [Mac and Linux checks](folio-native/docs/DESKTOP_TESTS.md) and [dated validation](folio-native/VALIDATION.md) for the tested builds.
