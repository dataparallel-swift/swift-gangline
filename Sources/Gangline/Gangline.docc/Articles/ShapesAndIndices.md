# Shapes and Indices

Work with fixed-rank, row-major multidimensional index domains.

## Overview

`Index` wraps inline integer coordinates whose rank is part of its type.
`Shape` stores one nonnegative extent for each axis and the checked
product of those extents.

```swift
let matrix = Shape(2, 3)

matrix.rank                 // 2
matrix.size                 // 6
matrix.linearize(Index([1, 0]))    // 3
matrix.delinearize(5)       // Index<2>([1, 2])
```

Construct common coordinates with `Index(x)`, `Index(x, y)` or `Index(x, y, z)`.
`Index([1, 2])` also infers rank two and checks the component count at compile
time. Construct common shapes with `Shape(n)`, `Shape(m, n)` or
`Shape(l, m, n)`. Inline-array and Index-based constructors are also supported.

Bare array literals are not Index values. Ordinary literal conformance would
lose compile-time component-count checking and rank inference; supported Swift
6.2 compilers can also retain temporary array setup in optimised code. Use the
constructors instead. `Index` supports equality, hashing and source-like string
descriptions without allocating coordinate storage.

Axes are ordered from outermost to innermost. Gangline uses row-major order, so
the last coordinate varies fastest. A shape of `[2, 3]` visits `[0, 0]`,
`[0, 1]`, `[0, 2]`, `[1, 0]`, `[1, 1]`, and `[1, 2]`.

### Scalar and Empty Domains

Rank zero is valid. `Index()` infers `Index<0>`, the sole coordinate of a scalar
domain. `Shape()` infers `Shape<0>` and has size one. The general
inline-array spelling `Index([])` is also supported.

An extent may be zero. Any zero extent makes the shape empty with `size == 0`,
and there is no valid coordinate to linearize or delinearize.

Use `Shape.contains(_:)` when a coordinate must be validated without trapping.
It returns `false` for negative and out-of-range components and for every
coordinate of an empty shape. The rank-zero scalar shape contains its sole
coordinate, `Index()`.

### Preconditions and External Data

Violating a documented precondition, such as passing an invalid extent, axis,
index, or statically described region, is a programmer error and may trap.
Values read from files, networks, or other external sources should be validated
before they are passed to those APIs.

Gangline checks some operation boundaries, but its low-level computation and
routing primitives deliberately avoid implicit per-element bounds, collision,
lifetime, and synchronisation checks. This keeps validation policy explicit and
keeps unchecked routing available as the performance primitive.

### Shape Agreement

Pointwise multi-input combinators require exact shape equality. This prevents an
implicit truncation or broadcasting policy from changing a computation without
the caller choosing it.

Use `Shape.intersection(_:)` and explicit slices for truncating zip semantics.
Use `Pull.broadcast(to:)` when singleton axes should replicate. Reshape
preserves row-major element order and requires only that the total element
counts match.

### Index Views and Routes

View combinators derive one index domain from another without materialising
elements. Gather maps each output index back to a source index. Scatter maps
each incoming index forward to a sink index. With the `at:` overloads, the
index source supplies the shared domain of those two views.

![Gather maps requested output indexes back to a source, while scatter routes source indexes forward to a sink.](gangline-index-routing.svg)

Gather and scatter indices must be in bounds. Repeated scatter writes must be
supported by the destination and backend. These low-level operations add
neither per-element bounds checks nor collision synchronisation.

@Snippet(path: "IndexRouting", slice: "example")

## Topics

### Index Domains

- ``indices(shape:)``

### Arbitrary Routing

- ``gather(_:shape:index:)``
- ``gather(_:at:)``
- ``scatter(into:shape:index:)``
- ``scatter(into:at:)``

## See Also

- <doc:CombinatorReference>
