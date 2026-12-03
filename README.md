# swift-gangline

> Gangline (n): the towline a sled-dog team pulls on together.

Gangline is a Swift library for fused data-parallel computations. In a sled-dog
team, every dog's harness clips into the gangline, and their separate pulls
combine into a single force that moves the load. Here, independent indexed
computations combine into one pipeline and are driven by a selected backend.

> [!IMPORTANT]
> Gangline is under active development. The core model, index-local combinators,
> ordered axis folds, and whole-source tree and chunk reductions are in place.
> Further collectives and compiler-lowered accelerator backends remain future work.

## Products

- `Gangline` is the user-facing API and re-exports `GanglineCore`.
- `GanglineCore` defines shapes, indices, `Pull`, `Push`, and the backend
  execution contract.
- `GanglineMulticore` provides the structured-concurrency backend, `Par`.
- `GanglineSequential` provides the serial reference backend, `Seq`.
- `GanglineTestKit` provides reusable conformance checks for backend authors.

## Requirements

- Swift 6.2 or later
- macOS 26 or Linux

## Adding Gangline

Until the package has a tagged release, depend on `main`:

```swift
dependencies: [
    .package(
        url: "https://github.com/dataparallel-swift/swift-gangline.git",
        branch: "main"
    ),
]
```

Add the user-facing library and an execution backend to your target:

```swift
.executableTarget(
    name: "Example",
    dependencies: [
        .product(name: "Gangline", package: "swift-gangline"),
        .product(name: "GanglineSequential", package: "swift-gangline"),
    ]
)
```

## Documentation

The DocC documentation is the canonical guide to Gangline's model, combinators,
execution semantics, and storage contracts. Build and serve all package modules
with the DocC included in Xcode:

```console
scripts/build-docs.sh --serve
```

The script selects an available local port and prints the package and module
URLs. It also compiles and runs every source example before building the
documentation.

## Development

Linux is the authoritative development environment. The Linux scripts run
directly on Linux and use a pinned Noble Swift container through Podman on macOS:

```console
scripts/preflight.sh
scripts/build-linux.sh
scripts/test-linux.sh
```

Check the five public products from an external package boundary with:

```console
scripts/test-consumers.sh
```

Run informational release benchmarks and structural optimised-IR checks with:

```console
scripts/run-benchmarks-macos.sh
scripts/run-benchmarks-linux.sh
scripts/check-codegen.sh
```

Run the complete local macOS check used during development with:

```console
scripts/check-macos.sh
```

Run the release and sanitiser suites on native Linux, or in their Linux
containers from macOS, with:

```console
scripts/test-linux.sh
scripts/test-tsan-linux.sh
scripts/test-asan-linux.sh
```

Native macOS builds and tests remain supported. See the
[validation instructions](docs/VALIDATION.md) for shared configuration, scratch
paths, container commands and the macOS checks.

The [CI workflow](.github/workflows/ci.yml) defines Linux and macOS debug
and release tests, Linux sanitiser jobs, external consumer checks, optimised
code generation, benchmark smoke tests, preflight and documentation builds.
See the [CI coverage](docs/VALIDATION.md#ci-hosts).

Gangline is available under the [Apache License 2.0](LICENSE).
