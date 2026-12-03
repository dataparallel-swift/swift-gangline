# Getting Started

Create, transform, and materialise a lazy Gangline source.

## Overview

Add a package dependency using the Git repository URL from which you have
access to the release. This requirement accepts patches in the 0.1 series:

```swift
.package(
    url: "<repository-url>",
    .upToNextMinor(from: "0.1.0")
)
```

Add the `Gangline` product for the user-facing API and a backend product to
the target that executes the pipeline:

```swift
.executableTarget(
    name: "Example",
    dependencies: [
        .product(name: "Gangline", package: "swift-gangline"),
        .product(name: "GanglineSequential", package: "swift-gangline"),
    ]
)
```

### Create a Source

A `Pull` stores a `Shape` and a function that produces one element for an
index. Construction is lazy: the producer has not run when the `Pull` is
returned.

### Compose the Pipeline

Methods such as `Pull.map(_:)` create new producers by function composition.
Source ``zip(_:_:)`` combines values at the same index, while indexing
combinators change which coordinate is requested.

### Select a Backend

A terminal operation chooses a backend at the call site.
`Seq` is the serial reference backend; it is useful while developing a pipeline
and in contexts that do not need parallel execution. `Par`, provided by the
`GanglineMulticore` product, divides the index domain into structured child
tasks for synchronous CPU-bound work.

The following example is compiled and its result is checked by the package test
suite:

@Snippet(path: "GettingStarted", slice: "example")

`Array.init(_:using:with:)` is the normal owned materialisation boundary. It
produces elements in the source shape's row-major order.

## See Also

- <doc:PullAndPush>
- <doc:CombinatorReference>
- <doc:FusionAndExecution>
