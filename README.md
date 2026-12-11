# swift-gangline

> Gangline (n): the towline a sled-dog team pulls on together.

Gangline is a Swift library for fused data-parallel computations. In a sled-dog
team, every dog's harness clips into the gangline, and their separate pulls
combine into a single force that moves the load.

Computations are *polarised*: a `Pull` source produces an element on demand at an
index, and a `Push` sink consumes an element at an index. Combinators transform
values and indices without allocating intermediate structures. A terminal
operation hands the index space to a backend, which runs the composed pipeline.
See [Pull and Push](Sources/Gangline/Gangline.docc/Articles/PullAndPush.md)
for the model.

## Products

- `Gangline` is the user-facing API and re-exports `GanglineCore`.
- `GanglineCore` defines shapes, indices, `Pull`, `Push`, and the backend
  execution contract.
- `GanglineMulticore` provides the structured-concurrency backend, `Par`.
- `GanglineSequential` provides the serial reference backend, `Seq`.
- `GanglineTestKit` provides reusable conformance checks for backend authors.

## Requirements

- Swift 6.2 or later
- macOS 26 or Linux (Ubuntu 24.04 Noble is the reference Linux environment)

## Adding Gangline

Add the GitHub package URL to track the 0.1 patch series without adopting 0.2:

```swift
dependencies: [
    .package(
        url: "https://github.com/dataparallel-swift/swift-gangline.git",
        .upToNextMinor(from: "0.1.0")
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

The [compiled getting-started example](Snippets/GettingStarted.swift) builds a
rank-two source and materialises it with the sequential backend. See the
[release notes](CHANGELOG.md#010---2026-12-11) for the scope of 0.1.0 and
toolchain caveats.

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

On a supported macOS or Linux toolchain, use `swift build` and `swift test`
for a native build and test run.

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

See [Contributing](CONTRIBUTING.md) to submit changes and the
[security policy](SECURITY.md) to report a vulnerability privately.

Gangline is available under the [Apache License 2.0](LICENSE).
