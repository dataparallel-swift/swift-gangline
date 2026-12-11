# CHANGELOG

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Unreleased

## 0.1.0 - 2026-12-11

First pre-1.0 release. Requires Swift 6.2 or later and supports macOS 26 and
Linux. Patch releases are intended to be source-compatible; minor releases
may contain breaking changes.

### Added

- Fixed-rank shapes and indices, lazy `Pull` sources and `Push` sinks with typed
  failures, and synchronous and asynchronous backend interfaces.
- Pointwise composition and index routing, including zip, transpose, broadcast,
  gather and scatter, without intermediate element arrays.
- Ordered axis and segmented folds, segmented expansion, and explicit tree and
  chunked whole-source reductions.
- Array materialisation, borrowed storage views, combining sinks and explicit
  CPU lock tables for synchronised updates.
- Sequential and multicore CPU backends, plus conformance checks for custom
  backends.

### Known Limitations

- Lazy composition avoids intermediate element arrays, but forming a direct
  loop depends on compiler visibility. In particular, multicore task boundaries
  and paired rank-two storage views can retain indirect calls. See
  [Fusion and Execution](Sources/Gangline/Gangline.docc/Articles/FusionAndExecution.md)
  and [the direct-sink alternatives](Sources/Gangline/Gangline.docc/Articles/TerminalStorage.md#combine-into-existing-storage).
- An optimiser bug on affected toolchains can leave an Array-backed
  synchronous reduction result unchanged. Use a toolchain containing the fix
  or a separately allocated result slot as shown in
  [Reductions](Sources/Gangline/Gangline.docc/Articles/Reductions.md#fuse-the-final-commit).
- Combining sinks do not make competing writes safe on their own. Use
  disjoint destinations or synchronise the update as described in
  [Synchronised Updates](Sources/Gangline/Gangline.docc/Articles/SynchronizedUpdates.md).
