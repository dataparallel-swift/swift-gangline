# Shapes and Indices

Work with fixed-rank, row-major multidimensional index domains.

## Overview

`Index` is an `InlineArray` of integer coordinates whose rank is part of its
type. `Shape` stores one nonnegative extent for each axis and the checked
product of those extents.

```swift
let matrix = Shape<2>([2, 3])

matrix.rank                 // 2
matrix.size                 // 6
matrix.linearize([1, 0])    // 3
matrix.delinearize(5)       // [1, 2]
```

Axes are ordered from outermost to innermost. Gangline uses row-major order, so
the last coordinate varies fastest. A shape of `[2, 3]` visits `[0, 0]`,
`[0, 1]`, `[0, 2]`, `[1, 0]`, `[1, 1]`, and `[1, 2]`.

### Scalar and Empty Domains

Rank zero is valid. `Shape<0>([])` has size one and its only index is `[]`,
representing a scalar computation.

An extent may be zero. Any zero extent makes the shape empty with `size == 0`,
and there is no valid coordinate to linearize or delinearize.

Use `Shape.contains(_:)` when a coordinate must be validated without trapping.
It returns `false` for negative and out-of-range components and for every
coordinate of an empty shape. The rank-zero scalar shape contains its sole
coordinate, `[]`.

### Preconditions and External Data

Violating a documented precondition, such as passing an invalid extent, axis,
index, or statically described region, is a programmer error and may trap.
Values read from files, networks, or other external sources should be validated
before they are passed to those APIs.

Gangline checks some operation boundaries, but its low-level computation and
routing primitives deliberately avoid implicit per-element bounds, collision,
lifetime, and synchronization checks. This keeps validation policy explicit and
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

View combinators derive one index domain from another without materializing
elements. Gather maps each output index back to a source index. Scatter maps
each source index forward to an optional sink index.

![Gather maps requested output indexes back to a source, while scatter routes source indexes forward to a sink.](gangline-index-routing.svg)

Gather indexes must be in bounds. Non-`nil` scatter indexes must be in bounds
and unique unless the destination explicitly supports concurrent repeated
writes. These low-level operations add neither per-element bounds checks nor
collision synchronization.

@Snippet(path: "IndexRouting", slice: "example")

## Topics

### Index Domains

- ``indices(shape:)``

### Arbitrary Routing

- ``gather(_:shape:index:)``
- ``scatter(into:shape:index:)``

## See Also

- <doc:CombinatorReference>
