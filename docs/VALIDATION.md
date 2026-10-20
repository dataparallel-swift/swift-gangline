# Local and CI Validation

Noble Linux is authoritative for development and CI. Native macOS validation
is supported too; documentation currently uses Xcode's DocC on macOS.

## Linux entry points

Run these from any working directory using the appropriate path to the script:

```console
scripts/build-linux.sh
scripts/test-linux.sh
scripts/test-tsan-linux.sh
scripts/test-asan-linux.sh
scripts/run-benchmarks-linux.sh --smoke
```

On Linux they use the installed Swift toolchain. On macOS they dispatch through
`scripts/run-linux.sh`, which mounts this repository at `/workspace` and runs
the command there using Podman. Podman must be installed and its machine running.
The default image is pinned to `docker.io/library/swift:6.3.3-noble`.

The common runner can also execute arbitrary commands in the same environment:

```console
scripts/run-linux.sh swift --version
scripts/run-linux.sh scripts/test-consumers.sh
scripts/run-linux.sh scripts/check-codegen.sh
SWIFT_BUILD_CONFIGURATION=debug scripts/test-linux.sh --filter TransposeTests
SWIFT_IMAGE=docker.io/library/swift:6.4.0-noble scripts/test-linux.sh
```

`SWIFT_IMAGE` selects a container image only; native Linux continues to use its
installed compiler. To force a particular compiler on Linux, invoke Podman
explicitly or select the installed toolchain. The Linux CI jobs already run
inside pinned Noble images and call the scripts directly, without nested Podman.

## Configuration and scratch paths

`SWIFT_BUILD_CONFIGURATION` defaults to `release` for build, ordinary test and
benchmark scripts, and `debug` for ASan/TSan. Additional arguments are forwarded
unchanged: build/test arguments go to SwiftPM, benchmark arguments go to the
benchmark executable.

Linux defaults keep reusable build artifacts under `.build/linux/` with
different directories for configuration, benchmarks and each sanitizer. macOS
host scripts retain their separate host scratch defaults. A container uses
`/workspace/.build/linux/`, so its artifacts persist between invocations.

`SWIFT_SCRATCH_PATH` overrides the Linux wrapper's scratch path and the macOS
benchmark scratch path. Existing `GANGLINE_TEST_SCRATCH_PATH`,
`GANGLINE_TSAN_SCRATCH_PATH` and `GANGLINE_ASAN_SCRATCH_PATH` remain fallbacks.
Use separate directories for different toolchains and sanitizer configurations.
On macOS, overrides are paths **inside the container**; use `/workspace/...` to
persist them on the repository mount, or `/tmp/...` for disposable scratch.
Relative paths are resolved from the repository root on both platforms.

```console
SWIFT_SCRATCH_PATH=/workspace/.build/linux/swift-6.4-release \
  SWIFT_IMAGE=docker.io/library/swift:6.4.0-noble scripts/test-linux.sh
```

`CONTAINER_HOSTNAME` overrides the container hostname. The runner forwards the
scratch/configuration overrides, codegen/consumer scratch overrides,
`GANGLINE_BACKEND_CONFORMANCE_ITERATIONS`, `ASAN_OPTIONS` and `TSAN_OPTIONS`.
Other environment variables can be supplied explicitly through `env` as the
command, for example `scripts/run-linux.sh env NAME=value command ...`.
Sanitizer scripts default to 1000 generated backend-conformance iterations.
ASan skips the empty XCTest compatibility phase to avoid its known Swift 6.3.3
leak; Swift Testing cases and leak detection remain enabled.

## Formatting and macOS

```console
scripts/preflight.sh
scripts/format.sh
scripts/test-macos.sh
scripts/check-macos.sh
scripts/build-docs.sh
```

Preflight requires ripgrep and SwiftFormat. It checks formatting without a cache,
shell syntax, staged/unstaged diff whitespace and untracked-file whitespace.
It does not build, run tests or modify source files. `format.sh` applies the
repository's SwiftFormat configuration. No SwiftLint policy is configured in
this package. CI uses SwiftFormat 0.62.1.

`check-macos.sh` combines formatting, debug/release tests, external consumers,
optimized code generation and a benchmark smoke run. The Linux and macOS CI
matrices remain complementary; a passing macOS check does not replace Linux
validation.
