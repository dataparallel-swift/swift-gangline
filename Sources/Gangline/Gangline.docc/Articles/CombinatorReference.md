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

`zip` combines two through six sources into a flat tuple. Ordinary `map` accepts
one closure parameter per tuple component, including
`zip(a, b, c, d, e, f).map { a, b, c, d, e, f in ... }`; no nested tuples or
arity-specific mapping adapters are needed. Sources must have identical shapes
and failure types. At each requested index, operands are produced once, from
left to right; a failure skips later operands and the mapping closure.
`contrazip` combines two through six sinks, routing flat tuple components from
left to right. If a sink fails, later sinks are skipped; earlier consumption is
not rolled back.

`sink.contramap(with: ...)` accepts one through five auxiliary sources, giving
the transform two through six arguments including the incoming value first.
Auxiliaries are produced from left to right, then the transform runs, then the
sink consumes its result. A failure skips all later stages. The auxiliary
sources and sink must have identical shapes and failure types.

For inference-heavy expressions, bind the zipped source to a local value before
mapping or draining it. This separates type-checking work without materialising
any elements.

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

``gather(_:at:)`` and ``scatter(into:at:)`` take that map as a separate
`Pull` of indices. Its shape gives the result domain of gather and the
incoming domain of scatter; its elements are coordinates in the supplied
source or sink. Holding the routes fixed, the transpose of gather is scatter
into an additive sink on the original source shape. Repeated routes add
their cotangents; an overwrite sink would lose contributions.

@Snippet(path: "IndexRouting", slice: "gatherTranspose")

``scatter(into:shape:)`` instead consumes `(destinationIndex, payload)` pairs.
The destination comes from each value rather than its source coordinate, so
computed contributions do not need to reproduce their source to recover a
route. Its `shape` is the contribution domain, not the destination shape.

Only the closure-based scatter can drop an element by returning `nil`.
All scatter forms require valid destination coordinates and leave repeated-write
behaviour to the destination and backend. Neither provides accumulation or
atomicity. `Push.init(into:combining:)` supplies non-atomic updates through a
``MutableStorageView`` without changing routing. For example, a weighted
histogram can use a combining sink with sequential execution:

@Snippet(path: "IndexRouting", slice: "histogram")

The repeated bins in this example are not safe with a concurrent backend:
reading and updating a bin is not atomic. Use unique destinations or a sink
that supports concurrent repeated writes for concurrent execution. Fan-out
after routing, or fan-out of the contribution sink with `&&&`, composes without
reproducing the source for each branch.
See <doc:TerminalStorage> for update ordering, typed failures and storage
responsibilities.

### Adapt Failures

`setFailureType(to:)` widens a nonthrowing pipeline without introducing a
failure. `mapError(_:)` maps an existing typed failure. Combined operands must
use the same failure type.

### Fold One Axis

`source.reduce(along:_:_:)` sequentially folds each line along an axis, removing
that dimension. It defaults to the last logical axis and returns a lazy `Pull`;
later element transformations and routing can still fuse with its final value.
See <doc:Reductions> for ordering, empty axes and result-rank inference.

`source.reduce(along:segments:_:_:)` instead folds the ranges of a ``Segments``
descriptor. It preserves rank, replacing that axis extent with the segment
count. Each segment is an ordered fold; metadata contents are caller-validated
and no intermediate storage or internal backend launch is introduced.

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
- ``Segments``

### Pointwise Sources

- ``Pull/map(_:)``
- ``Pull/indexed()``
- ``zip(_:_:)``
- ``zip(_:_:_:)``
- ``zip(_:_:_:_:)``
- ``zip(_:_:_:_:_:)``
- ``zip(_:_:_:_:_:_:)``

### Pointwise Sinks

- ``Push/init(into:combining:)``
- ``Push/contramap(_:)``
- ``Push/contramap(with:_:)``
- ``Push/contramap(with:_:_:)``
- ``Push/contramap(with:_:_:_:)``
- ``Push/contramap(with:_:_:_:_:)``
- ``Push/contramap(with:_:_:_:_:_:)``
- ``contrazip(_:_:)``
- ``contrazip(_:_:_:)``
- ``contrazip(_:_:_:_:)``
- ``contrazip(_:_:_:_:_:)``
- ``contrazip(_:_:_:_:_:_:)``
- ``Push/alongside(_:)``
- ``&&&(_:_:)``

### Failure Adapters

- ``Pull/mapError(_:)``
- ``Push/mapError(_:)``
- ``Pull/setFailureType(to:)``
- ``Push/setFailureType(to:)``

### Domain Views

- ``Pull/slice(from:shape:)``
- ``Pull/slice(_:)``
- ``Push/shifted(by:shape:)``
- ``Push/shifted(by:count:)``
- ``Pull/reshape(to:)``
- ``Push/reshape(to:)``
- ``Pull/flatten()``
- ``Push/flatten()``
- ``Pull/transposed(axes:)``
- ``Push/transposed(axes:)``
- ``Pull/transposed()``
- ``Push/transposed()``
- ``transpose(_:axes:)``
- ``transpose(_:)``
- ``Pull/reversed(along:)``
- ``Push/reversed(along:)``
- ``Pull/reversed()``
- ``Push/reversed()``
- ``Pull/broadcast(to:)``

### Join And Split Domains

- ``concat(_:_:along:)``
- ``concat(_:_:)``
- ``Pull/split(along:at:)``
- ``Push/split(along:at:)``
- ``Pull/split(at:)``
- ``Push/split(at:)``

### Index Routing

- ``gather(_:shape:index:)``
- ``gather(_:at:)``
- ``Pull/expand(along:offsets:to:)``
- ``Pull/expand(along:offsets:into:using:with:)``
- ``scatter(into:shape:index:)``
- ``scatter(into:at:)``
- ``scatter(into:shape:)``

## See Also

- <doc:PullAndPush>
- <doc:ShapesAndIndices>
- <doc:FusionAndExecution>
