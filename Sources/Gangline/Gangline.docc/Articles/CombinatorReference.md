# Combinator Reference

Choose a lazy combinator by the element or index relationship it describes.

## Overview

Gangline's lazy combinators are non-terminal. They return a new `Pull` or `Push`
without executing the pipeline or allocating intermediate element storage.

Most are index-local; the ordered axis fold reads a line of source elements
for each output rather than just one source coordinate.

### Construct Domains

Use ``fill(shape:repeating:)`` for a constant source,
``indices(shape:)`` for the indexes of a domain, and
``discard(shape:as:)`` for a sink that ignores every value.

### Transform Elements

| Source operation | Sink operation | Relationship |
| --- | --- | --- |
| `map` | `contramap` | Transform one element |
| `zip` | `contrazip` | Join sources or split tuple components |
| `indexed` | `contramap(with:)` | Include index-dependent auxiliary values |
| — | `alongside` / `&&&` | Send one value to multiple sinks |

@Snippet(path: "PointwiseComposition", slice: "example")

Source and sink operands in one pointwise operation must have identical ranks,
shapes, and typed failures. Branches execute from left to right at each index.

### Transform Index Domains

| Operation | Pull | Push | Effect |
| --- | --- | --- | --- |
| Slice/shift | `slice` | `shifted` | Rectangular subdomain |
| Reshape | `reshape`, `flatten` | `reshape`, `flatten` | Preserve row-major order |
| Transpose | `transposed` | `transposed` | Permute axes |
| Reverse | `reversed` | `reversed` | Reverse one axis |
| Broadcast | `broadcast` | — | Replicate singleton or leading axes |
| Concatenate | `concat` | `concat` | Join adjacent domains |
| Split | `split` | `split` | Produce disjoint domain views |

Broadcast is intentionally Pull-only. A Push dual would route several source
indexes to one destination and would need an explicit collision policy.

### Route Arbitrary Indexes

``gather(_:shape:index:)`` maps each output coordinate to the source coordinate
to produce. ``scatter(into:shape:index:)`` maps each source coordinate to an
optional sink coordinate.

Scatter may drop elements by returning `nil`. Non-`nil` destinations must be
unique unless repeated concurrent writes are valid for the destination.

### Adapt Failures

`setFailureType(to:)` widens a nonthrowing pipeline without introducing a
failure. `mapError(_:)` maps an existing typed failure. Combined operands must
use the same failure type.

### Fold One Axis

`source.reduce(along:_:_:)` sequentially folds each line along an axis, removing
that dimension. It defaults to the last logical axis and returns a lazy `Pull`;
later element transformations and routing can still fuse with its final value.
See <doc:Reductions> for ordering, empty axes and result-rank inference.

### Choose Member or Free-Function Syntax

Unary views and adapters with one obvious subject are members. For example,
write `source.map(_:)`, `sink.contramap(_:)`, `source.reshape(to:)`, and
`source.broadcast(to:)`. Free functions construct domains, combine peer
operands, or route between independently shaped domains: examples include
``fill(shape:repeating:)``, ``zip(_:_:)``, ``gather(_:shape:index:)``, and
``scatter(into:shape:index:)``.

Axis permutation intentionally supports both `source.transposed(axes:)` and
``transpose(_:axes:)``. The two spellings preserve Swift's transformed-value
vocabulary and the conventional mathematical free-function vocabulary.

The `&&&` operator is the concise form of `Push.alongside(_:)`. It is
left-associative, so `a &&& b &&& c` consumes each value in that order. Its
precedence is deliberately unrelated to other logical and arithmetic
operators; use parentheses when mixing them. Assignment remains looser than
fan-out.

## Topics

### Construction

- ``fill(shape:repeating:)``
- ``indices(shape:)``
- ``discard(shape:as:)``

### Pointwise Sources

- ``Pull/map(_:)``
- ``zip(_:_:)``
- ``zip(_:_:_:)``

### Pointwise Sinks

- ``Push/contramap(_:)``
- ``Push/contramap(with:_:)``
- ``Push/contramap(with:_:_:)``
- ``contrazip(_:_:)``
- ``contrazip(_:_:_:)``

### Index Routing

- ``gather(_:shape:index:)``
- ``scatter(into:shape:index:)``
- ``Pull/broadcast(to:)``

## See Also

- <doc:PullAndPush>
- <doc:ShapesAndIndices>
- <doc:FusionAndExecution>
