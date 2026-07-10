# swift-gangline

> Gangline (n): the towline a sled-dog team pulls on together.

Gangline is a Swift library for fused data-parallel computations. In a sled-dog
team, every dog's harness clips into the gangline, and their separate pulls
combine into a single force that moves the load. Here, independent indexed
computations combine into one pipeline and are driven by a selected backend.

## Shapes and indices

Gangline represents fixed-rank index spaces with value generics:

```swift
public typealias Index<let Rank: Int> = InlineArray<Rank, Int>

public struct Shape<let Rank: Int> {
    public let extent: Index<Rank>
    public let size: Int
}
```

`Rank` is part of the type. The extents are runtime values. This lets the same
API describe vectors, matrices, tensors, and rank-0 scalars without storing heap
metadata for the index itself.

```swift
let matrix = Shape<2>([2, 3])
matrix.rank                 // 2
matrix.size                 // 6
```

Gangline uses row-major order: the last dimension is the fast-varying index.

```swift
let matrix = Shape<2>([2, 3])

matrix.linearize([0, 0])    // 0
matrix.linearize([0, 1])    // 1
matrix.linearize([0, 2])    // 2
matrix.linearize([1, 0])    // 3
matrix.linearize([1, 2])    // 5
matrix.delinearize(5)       // [1, 2]
```

Shape invariants:

- extents must be non-negative;
- zero extents are allowed and produce `size == 0`;
- non-empty shape sizes must fit in `Int`;
- `linearize(_:)` requires every index component to be in bounds;
- zero-sized shapes have no valid index.

In optimized builds, low-rank `InlineArray` indices are expected to scalarize to
regular `Int` values.

## Pull and Push

The core is built on two representations of an array-shaped computation:

```swift
Pull<Rank, Failure, Element> = Shape<Rank> + (Index<Rank>) throws(Failure) -> Element
Push<Rank, Failure, Element> = Shape<Rank> + (Index<Rank>, Element) throws(Failure) -> Void
```

A `Pull` is a lazy source. It can be read at an index to produce a value. A
`Push` is a lazy sink. It can consume a value at an index. Neither one performs
work when it is constructed.

`Pull` is re-readable, not memoized. If an expensive producer is consumed twice,
it may recompute twice. The compute-once path is to keep results tupled until a
sink/materialization boundary.

## Terminals and raw storage

A pipeline runs when a terminal drives it with a backend. The core exposes raw
buffer terminals for callers that need direct storage control:

```swift
try await pull.drain(into: initializedBuffer, using: B.self)
try await pull.drain(initializing: uninitializedBuffer, using: B.self)
```

The distinction is:

- `drain(into:)` assigns into already-initialized storage. Assignment is not
  initialization, even for primitive types such as `Float`.
- `drain(initializing:)` initializes uninitialized storage and may be used with
  typed-throwing producers.

This interface is intentionally low-level: it unlocks the highest performance
ceiling, but the caller owns buffer lifetime, exclusivity, and cleanup. If an
initializing drain throws, an unspecified subset may have been initialized and
the whole buffer must not be read. `BitwiseCopyable` storage can be discarded
without element destruction; nontrivial elements require external tracking so
exactly the initialized slots can be destroyed.

## Execution seam

Every backend implements one primitive:

```swift
public protocol Backend {
    static func parallel_for<let Rank: Int, Failure: Error>(
        _ shape: Shape<Rank>,
        _ body: @Sendable @escaping (Index<Rank>) throws(Failure) -> Void
    ) async throws
}
```

Backend contract, in short:

- on success, `body` ran exactly once for every index in the shape;
- on failure, `body` ran at most once for any index and may have skipped
  unstarted indexes;
- calls may run concurrently and in any order;
- returning or throwing is a completion barrier for every body call that did
  start.

`GanglineSequential.Seq` is the reference implementation. It visits indexes in
row-major order on the current task.
