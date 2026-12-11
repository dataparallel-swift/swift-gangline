# Local and CI Validation

Noble Linux is authoritative for development and CI. Native macOS validation
is supported too. Documentation can be strictly checked with Linux DocC;
the local HTML preview continues to use Xcode's DocC on macOS.
For script responsibilities and retained boundaries, see
[Validation Script Layers](VALIDATION-LAYERS.md).

## Linux entry points

For repeatable, logged checks, use:

```console
scripts/check-linux.sh tests codegen consumers docs
scripts/check-linux.sh --swift 6.2.4 --log-dir .build/validation tests codegen
scripts/check-linux.sh --configuration debug tests -- --filter ArrayTests
scripts/check-linux.sh asan tsan
scripts/check-linux.sh benchmarks
```

With no checks specified, `check-linux.sh` runs release tests with warnings as
errors. It stops on failure. Output is both printed and saved, including stderr;
logging preserves a failing command's status. `--log-dir` selects a host log
root, with a toolchain subdirectory to avoid overwriting another compiler's logs.
Default logs live under `.build/checks/TOOLCHAIN/logs/`. Names include the check
and configuration; repeated identical checks replace their previous logs.

`--scratch-root` selects a repository-relative root (default `.build/checks`).
Each toolchain/check/configuration has its own directory. Sanitisers, consumers
and docs use debug; codegen and benchmark smoke always use release. TSan
serialises test scheduling
to avoid unrelated overlap-probe timing failures, but backend work stays
concurrent. Arguments after `--` are forwarded only to the `tests` check.
Checks run sequentially; do not run concurrent invocations sharing scratch paths.

The existing single-purpose scripts remain available:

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
scripts/run-linux.sh --configuration debug scripts/test-linux.sh --filter TransposeTests
scripts/run-linux.sh --swift 6.4.3 --log .build/swift-6.4-tests.log scripts/test-linux.sh
```

`SWIFT_IMAGE` selects a container image only; native Linux continues to use its
installed compiler. To force a particular compiler on Linux, invoke Podman
explicitly or select the installed toolchain. The Linux CI jobs already run
inside pinned Noble images and call the scripts directly, without nested Podman.
The `--swift` shorthand and `--image` option have the same container-only
meaning. On native Linux, the check entry point derives its scratch/log key from
the installed Swift version rather than from an unused container image setting.

`run-linux.sh` also accepts `--scratch-path` and `--log`. Runner options must
precede the command; command arguments are preserved verbatim. A relative log
path is resolved from the repository root on the host, not inside the container.
Existing environment-based invocations continue to work.

## Strict documentation checks

```console
scripts/check-linux.sh docs
scripts/check-linux.sh --swift 6.4.3 docs
scripts/check-docs-linux.sh --help
```

The maintained check runs documentation snippet tests with warnings as errors,
then emits fresh per-target symbol graphs and converts all five catalogs with
DocC warnings as errors. Only each target's graph and extension graphs are fed
to its converter; Core is supplied separately as an archive dependency. Matching
compiler scratch state is cleared with graph output to prevent stale or missing
graphs on repeated runs. This does not add swift-docc-plugin or any package
dependency, merge archives, or start a server.

The standard Noble Swift image includes DocC but not `snippet-extract`. On macOS,
the check uses Xcode's standalone extractor before dispatching compilation and
DocC conversion to Linux. No host Swift build/test/run is needed. An explicit
`SNIPPET_EXTRACT` executable overrides extractor selection.

On native Linux, install a compatible `snippet-extract` on PATH (or set
`SNIPPET_EXTRACT`), or supply a freshly generated graph:

```console
scripts/extract-snippets.sh .build/snippets.symbols.json
scripts/check-linux.sh --snippet-graph .build/snippets.symbols.json docs
```

Extraction itself requires that tool; the second command can consume a graph
created on another machine. Keep it synchronised with the current `Snippets/`.
`check-docs-linux.sh --snippet-graph PATH --output-dir PATH` also works as a
standalone container-aware entry point. From macOS its output and supplied graph
must be on the repository mount. The existing `build-docs.sh --serve` workflow
is unchanged.

## Configuration and scratch paths

`SWIFT_BUILD_CONFIGURATION` defaults to `release` for build, ordinary test and
benchmark scripts, and `debug` for ASan/TSan. Additional arguments are forwarded
unchanged: build/test arguments go to SwiftPM, benchmark arguments go to the
benchmark executable.

Linux defaults keep reusable build artifacts under `.build/linux/` with
different directories for configuration, benchmarks and each sanitiser. macOS
host scripts retain their separate host scratch defaults. A container uses
`/workspace/.build/linux/`, so its artifacts persist between invocations.

`SWIFT_SCRATCH_PATH` overrides the Linux wrapper's scratch path, the native
consumer/codegen checks and the macOS benchmark scratch path. For example,
`scripts/run-linux.sh --scratch-path .build/my-consumers scripts/test-consumers.sh`
selects consumer scratch without a check-specific environment variable.
Existing `GANGLINE_TEST_SCRATCH_PATH`,
`GANGLINE_TSAN_SCRATCH_PATH` and `GANGLINE_ASAN_SCRATCH_PATH` remain fallbacks.
Use separate directories for different toolchains and sanitiser configurations.
On macOS, overrides are paths **inside the container**; use `/workspace/...` to
persist them on the repository mount, or `/tmp/...` for disposable scratch.
Relative paths are resolved from the repository root on both platforms.

```console
SWIFT_SCRATCH_PATH=/workspace/.build/linux/swift-6.4-release \
  SWIFT_IMAGE=docker.io/library/swift:6.4.3-noble scripts/test-linux.sh
```

`CONTAINER_HOSTNAME` overrides the container hostname. The runner forwards the
scratch/configuration overrides, codegen/consumer scratch overrides,
`GANGLINE_BACKEND_CONFORMANCE_ITERATIONS`, `ASAN_OPTIONS` and `TSAN_OPTIONS`.
Other environment variables can be supplied explicitly through `env` as the
command, for example `scripts/run-linux.sh env NAME=value command ...`.
Sanitiser scripts default to 1000 generated backend-conformance iterations.
ASan skips the empty XCTest compatibility phase to avoid its known Swift 6.3.3
leak; Swift Testing cases and leak detection remain enabled.

## Formatting and macOS

```console
scripts/preflight.sh
scripts/format.sh
scripts/lint.sh
scripts/test-macos.sh
scripts/check-macos.sh
scripts/build-docs.sh
```

Preflight requires ripgrep, SwiftFormat and SwiftLint. It checks formatting and
lint without caches, shell syntax, staged/unstaged diff whitespace and
untracked-file whitespace.
It does not build, run tests or modify source files. `format.sh` applies the
repository's SwiftFormat configuration. `.swiftformat-version` pins the formatter
for both local checks and CI, so updating the formatter is a deliberate formatting change rather
than a side effect of a runner image update. Both linting and formatting reject
a different version. A matching `swiftformat` on PATH works; otherwise run:

```console
scripts/install-swiftformat.sh
scripts/install-swiftlint.sh
# Or install inside the Linux container for container-based preflight:
scripts/run-linux.sh scripts/install-swiftformat.sh
scripts/run-linux.sh scripts/install-swiftlint.sh
```

The installer checks the upstream tag against `.swiftformat-revision` and rejects
modified source checkouts before building into `.build/tools/`, separately
for each host OS and architecture. Update both version and revision pins when
upgrading the formatter. `format.sh` prefers this local installation
over PATH. It is tooling only, not a package dependency.

`.swiftlint-version` pins SwiftLint independently. Its installer downloads the
upstream macOS or Linux release binary and verifies the checked-in SHA-256
checksum before extraction. It requires curl and unzip, which CI provisions;
install these in a custom Linux container before using the installer there.
`lint.sh` prefers the host-specific `.build/tools/` installation, otherwise
requires a matching executable on PATH. By default it does not autocorrect, and treats
warnings as failures. Neither tool is a library package dependency.

The scope and rationale of both configurations are documented in
[Style Checks](STYLE-CHECKS.md).

`check-macos.sh` runs preflight through the pinned format/lint wrappers, then
debug/release tests with warnings as errors, external consumers, optimised code
generation and a benchmark smoke run. A passing macOS check does not replace
authoritative Linux validation.

## CI hosts

The [GitHub Actions workflow](../.github/workflows/ci.yml) defines a Noble
Swift matrix for debug/release tests, external consumers and codegen. A
designated toolchain runs benchmark smoke tests and separate ASan and TSan
jobs. Preflight runs the dependency-free validation-script tests with fake
native and container dispatchers.

Linux jobs call `check-linux.sh` with the same warnings-as-errors and serial
TSan test scheduling used locally. Backend child tasks still run concurrently.
Jobs upload per-check logs from `.build/ci-logs/`, including on failure. No
nested container runtime is needed. Debug and release checks use separate
scratch paths and log names.

The hosted TSan job sets `vm.mmap_rnd_bits=28` on its disposable Linux VM
before starting the Noble container. This allows TSan to reserve its shadow
memory without weakening the container sandbox. Local scripts do not change
kernel settings.

The codegen entry point checks Index/Shape constructor inference and expected
compile-time rejections, erased/scalar Index calling conventions at ranks zero
through three, and whole-module rank-two/three coordinate and transpose/reverse
pipeline fusion via the nested `check-index-codegen.sh` gate. Four- through
six-source zip/map/drain probes require mapped arithmetic and output writes
without intermediate storage, indirect calls or closure ownership overhead;
these are visible synchronous pipelines, not a claim about opaque or Par fusion.
Matching contrazip probes require four through six component writes, and
contramap probes require three through five auxiliary reads to fuse into the
final mapped write under the same no-storage/no-closure gate.
View-based combining sinks must expose their update and serial scatter loops
without closure overhead. Numeric update operation counts match a direct loop;
replacement combiners erase the unused numeric read and match direct reference
assignment's old-value load, store and ownership counts. These gates do not
measure throughput or claim fusion through opaque endpoints.
The nested `check-slot-lock-codegen.sh` gate qualifies public atomic-cell and
bitmap lock scopes and synchronised Push drains against separate raw controls.
It requires visible acquire/update/release operations and rejects per-loop ARC,
allocation and indirect calls; owner retention around an entire drain is allowed.
External consumer checks also compile and execute a pipeline with one gathered
and five aligned SIMD sources and an ordinary
six-parameter mapping closure. Rank-two/three lazy
axis-fold probes additionally require the
ordered fold and mapped final write to remain visible without closure overhead.
Segmented-fold probes impose the same gate on borrowed-offset and computed-range
adapters, covering both the default last axis and an explicit outer axis.
Synchronous routing probes require slice/split/concat/shifted, value-directed
scatter and broadcast pipelines to expose their output writes without indirect
calls, closure allocation or ownership overhead.
Matched sequential gather and scatter-add probes use Array-owning and borrowed
`Int` routes. Both must expose the indexed load and output write in the loop
without closure calls or allocation. The Array versions may retain and release
their storage outside the loop.
The whole-module check builds the benchmark target and inspects its
synchronous workload IR without collecting timings. Temporary whole-module
captures are removed after success and retained with a diagnostic path on failure
under the selected codegen scratch directory; timing comparisons remain informational.

The workflow also defines native macOS tests, consumer and codegen checks,
and a documentation build with Xcode. Strict Linux DocC conversion is
available locally with snippet extraction or a supplied graph. The workflow
owns runner setup and matrices; shared scripts own validation behaviour.
