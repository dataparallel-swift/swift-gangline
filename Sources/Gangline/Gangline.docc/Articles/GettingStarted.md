# Getting Started

Create, transform, and materialize a lazy Gangline source.

## Overview

Add the `Gangline` product for the user-facing API and at least one backend
product for execution. While the package is unreleased, a SwiftPM target can
depend on the development branch:

```swift
.package(
    url: "https://github.com/dataparallel-swift/swift-gangline.git",
    branch: "main"
)
```

Add both products to the target that uses them:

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

`Array.init(_:using:with:)` is the normal owned materialization boundary. It
produces elements in the source shape's row-major order.

## See Also

- <doc:PullAndPush>
- <doc:CombinatorReference>
- <doc:FusionAndExecution>
