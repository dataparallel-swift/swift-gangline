# Reductions

Fold one axis lazily, or reduce an entire source through an explicit final sink.

## Overview

Choose `Pull.reduce(along:_:_:)` for an ordered fold of one axis that returns a
lazy source. Choose `reduceAll` for a whole-source reduction
driven immediately through a backend and an explicit scalar sink.

### Whole-Source Strategy Selection

`Pull.reduceAll(_:_:into:scratch:strategy:using:with:)` accepts a
``ReduceAllStrategy``. The default is `.chunked(chunkCount: 32)`, a fixed
grouping choice rather than an adaptive processor count. Select `.tree` for
the adjacent-pair tree described below. Strategies determine parenthesization,
not just performance: switching strategies or chunk counts can change
floating-point results. Backend scheduling never changes the selected grouping.

Use the same strategy to size workspace and execute:

```swift
let strategy = ReduceAllStrategy.chunked(chunkCount: 32)
let scratchCount = strategy.scratchCount(for: source.shape.size)
```

Allocate or reuse initialised scratch with at least `scratchCount` elements,
then pass both `scratch` and `strategy` to `reduceAll`.

### Ordered Axis Fold

`Pull.reduce(along:_:_:)` removes the selected axis, leaving the other axes in
their original order. The default is the last logical axis: rows of a matrix
reduce to a vector, and a vector reduces to a rank-zero scalar source. For a
materialised row-major source this is the contiguous axis; after transposition
or other routing it need not be physically contiguous.

Each output is a sequential left fold in increasing coordinate order:

```text
combine(combine(combine(initialResult, x[0]), x[1]), x[2])
```

The initial result is used once per output. It need not be an identity, and
the combining function need not be associative or commutative. An empty reduced
axis yields the initial result at each output coordinate without producing
source elements or invoking the combiner. An empty retained axis yields no
outputs. The accumulator may have a different type from the source element;
it must be `Sendable` because the initial value is captured by the new producer.
`@Sendable` on the combiner constrains its captures independently.

@Snippet(path: "AxisReduction", slice: "example")

Construction does no element work. Producing an output performs its whole fold;
reading it again repeats that fold. Source and combining errors keep the same
typed `Failure`, stopping that output at its first failure. No scratch or
intermediate element array is needed. Arithmetic and routing after the fold
remain lazy, as in the reversed row means above. Draining through a backend can
evaluate different outputs concurrently, but never changes the order within a
fold. The fold itself adds no cancellation checks.

Source rank must be positive and the axis must be in `0..<Rank`. Source ranks
one through three infer result ranks zero through two. Higher ranks use return
type context, since Swift cannot express the rank subtraction in a generic
return type:

```swift
let totals: Pull<3, Never, Double> = rankFourSource.reduce(along: 2, 0, +)
```

The general form checks at construction that result rank equals source rank
minus one. Result shapes follow the normal `Shape` size constraints.

### Reducing a Vector

On a rank-one source, `reduce` returns a scalar `Pull`. It performs one serial
left fold even under a parallel backend, and every read reruns the fold. Keep it
when left-to-right evaluation matters, when the accumulator has a different
type from the elements, or when the scalar should stay lazy for composition.

For a one-shot reduction that can safely regroup its work, use `reduceAll`.
It can parallelise work within the vector, writes once to an explicit scalar
sink, and needs caller-provided scratch. Regrouping can change the result,
including for floating-point addition. See
<doc:Reductions#Whole-Source-Strategy-Selection> for grouping and workspace, and
<doc:Reductions#Fuse-The-Final-Commit> for a compiled example.

### Ordered Segmented Fold

`Pull.reduce(along:segments:_:_:)` folds half-open ranges along an axis. Unlike
the full-axis fold, it preserves rank: the selected extent becomes the number
of segments. All lines along the selected axis share the same descriptor, and
the default axis is again the last logical axis. A matrix with shape `(m, n)`
and `s` column segments produces shape `(m, s)`.

Construct a ``Segments`` descriptor with `.offsets(...)` for adjacent CSR
boundaries or `.ranges(...)` for independent ranges. Both accept rank-one
Pulls; use `Pull(from:)` to adapt collections or borrowed buffers first.
Offsets need at least one boundary;
one boundary describes zero segments, and repeated boundaries describe empties.
Independent ranges may overlap, leave gaps, or be reordered. Neither form
requires full coverage of the selected axis.

@Snippet(path: "SegmentedReduction", slice: "example")

Each output first produces its range and then performs an ordered left fold,
starting with the initial result exactly once. Empty segments yield that value
without producing any source elements or invoking the combiner. Zero segments
or an empty retained axis yield no outputs. Repeated output production repeats
metadata reads and the fold; it does not cache intermediate values. Different
outputs may execute concurrently, but a single segment remains sequential.

Metadata, source and combiner share a typed failure channel. The first metadata
failure stops before any source reads for that output; subsequent source or
combiner failure stops its fold. Adapt failures on the metadata Pull before
constructing a descriptor, using `setFailureType(to:)` or `mapError(_:)`.
For an existing descriptor, adapt its public `ranges` source and wrap it again
with `.ranges(...)`. Segments adds no separate source-adaptation API.

#### Unchecked Metadata And Ownership

Every range must satisfy `0 <= lowerBound <= upperBound <= axisExtent`. Offsets
must be nondecreasing. These are caller obligations: descriptor construction
does not traverse the metadata, and the fold adds no segment-bounds checks.
The supplied source and Swift range construction may still perform their own
checks. Invalid metadata can lead to invalid memory access, not a typed failure.
Axis/rank and structural shape checks still occur at construction.

The descriptor contains a range Pull and inherits its ownership; it allocates
no metadata array. Pull's collection adapters retain the collection value, so Array
inputs share copy-on-write storage rather than eagerly copying it. Borrowed
buffer sources retain no owner: keep their initialised storage alive whenever
the pipeline can be evaluated. Keep metadata consistent throughout each
execution and prevent conflicting accesses under concurrent evaluation.
Borrowed metadata can change between completed executions while its fixed shape
and range obligations remain satisfied.

Overlapping ranges are safe as reads when the underlying source supports those
reads. The transpose of segmented sum then adds cotangent contributions from
all containing segments. This fold does not provide accumulation or
synchronisation for such a reverse operation.

### Expand A Partition

Expansion repeats each segment value over its range. Unlike `broadcast(to:)`,
the number of repetitions can vary by segment. Unlike segmented folding,
expansion needs a full partition with exactly one owner per output coordinate.
Reuse the offsets from the forward fold when they describe a full partition.

Expansion is the transpose of summation over such a partition. To reverse a
mean, divide each segment's incoming cotangent by its length first. Neither
form evaluates the division for empty segments.

#### Use A Lazy View

Use ``Pull/expand(along:offsets:to:)`` when a downstream combinator needs a
source or when only some outputs will be read. Pass the original axis extent
explicitly so the new shape can be formed without reading metadata.

@Snippet(path: "SegmentedExpansion", slice: "example")

Each output binary-searches its segment in O(log *s*) offset reads for *s*
segments. If the partition is reused and lookup dominates, prepare a segment ID
for each coordinate along the expanded axis, share those IDs across lines, and
use `gather` for O(1) lookup. IDs trade preparation and storage for faster lookup;
they do not cache the segment value. If the producer itself is expensive,
materialise the per-segment values separately.

#### Write Directly To A Sink

Use ``Pull/expand(along:offsets:into:using:with:)`` when writing the entire
partition to a sink. The sink supplies the expanded extent and can apply
further transformations or index routing to each write.

@Snippet(path: "SegmentedExpansion", slice: "direct")

This form launches one backend invocation per segment per line. Each invocation
reads the two boundaries even for an empty segment. For nonempty segments, it
produces the value once and writes the entire range. This takes O(*s* + *n*)
work per line for *s* segments and *n* output elements, without an ID buffer.
Producing once helps when the source is expensive. Balanced lengths give a
parallel backend more opportunity to share work; for cheap values, try the
sequential backend too, since scheduling can cost more than writing the ranges.
For highly skewed data, one long segment can dominate parallel execution.
Driving the lazy view or a prepared gather over output indices instead exposes
parallelism within a segment at the cost of repeated value production.

Offsets are an unchecked contract; invalid offsets can cause out-of-bounds or
overlapping writes. Keep metadata consistent during the terminal, and make
sure sink routing and aliased storage do not introduce conflicting accesses.
Disjoint logical output ranges alone do not guarantee disjoint writes after
routing.

### Whole-Source Tree Reduction

`reduceAll(..., strategy: .tree, using: ...)` is an explicit-sink terminal.
It requires `Element: Sendable`: the caller-supplied initial result
is captured by backend work. `@Sendable` on the combining function constrains
its captures, not the sendability of its arguments or result.

This algorithm is a portable multi-pass tree, not a sequential left fold or a
chunked CPU reduction. Selecting Seq rather than Par changes execution, not the
tree's operand grouping.

### Fixed Operand Grouping

Input is flattened in row-major order. Each pass combines adjacent operands,
with the left operand first; an unpaired final operand carries to the next
level unchanged. After reducing the input, one final invocation combines the
initial result on the left with the tree value on the right.

For five elements and initial result `s`, the parenthesization is:

```text
combine(s, combine(combine(combine(a, b), combine(c, d)), e))
```

The initial result need not be a neutral identity: it is incorporated exactly
once, not once per chunk. Empty input writes it directly without calling the
combining function. Singleton input writes `combine(initialResult, element)`.
Even empty input launches the final scalar terminal, so output and backend
failures remain possible.

Associativity is needed for regrouping to preserve a mathematical result;
commutativity is not. Floating-point results may differ from a sequential fold.
The fixed tree determines grouping, not global evaluation order: different
pairs may execute concurrently. Use pure combining functions for deterministic
results; synchronise any shared side effects.

### Initialised Workspace

Use `ReduceAllStrategy.tree.scratchCount(for: source.shape.size)` to allocate or
reuse sufficient initialised rank-one scratch. Pass it as a
``MutableStorageView``. Zero and one input elements need zero scratch slots.
Larger scratch is accepted; its initial values do not contribute to the result.
This is an algorithm-specific query, not a generic collective workspace size.

Source storage, scratch, and destination storage must not overlap. Scratch
indices must address disjoint logical slots. Keep allocations initialised and
valid until completion; a borrowed paired view does not extend their lifetime.
The operation allocates no element buffers. It uses O(*n*) caller-provided
scratch and O(log *n*) intermediate backend passes, plus the final scalar pass.
It is a reference strategy, not an optimised serial fold or adaptive multicore
implementation.

### Contiguous Chunk Reduction

Use `reduceAll(..., strategy: .chunked(chunkCount: k), using: ...)` for a CPU-oriented
alternative to the portable tree. It makes one intermediate backend launch:
each indexed body sequentially folds a contiguous, nonempty row-major chunk.
The final scalar launch folds the partials in chunk order, starting with the
initial result, and commits through the supplied sink.

Request a positive `chunkCount`; at most `min(chunkCount, source.shape.size)`
chunks are formed. Sizes differ by at most one, with earlier chunks receiving
the extra elements. For five elements, two chunks and initial result `s`:

```text
combine(combine(s, combine(combine(a, b), c)), combine(d, e))
```

Changing the backend or its scheduling context does not change this grouping;
changing `chunkCount` does. The initial result is used only in the final fold,
not once per chunk. Empty and singleton inputs skip the intermediate pass and
need no scratch, but still launch the scalar sink. This preserves the same
operand order, failure origins, joined completion and sink-fusion behaviour as
the tree operation; the parenthesization differs.

Use the strategy's ``ReduceAllStrategy/scratchCount(for:)`` to size initialised scratch.
It requires O(*k*) slots for *k* nonempty chunks, instead of the tree's O(*n*)
storage. Its final fold is O(*k*) sequential work. As with the tree, scratch
values are replaced, not initialised, and remain destructible after failures.

Chunk count is explicit rather than inferred from a generic backend. For
uniform multicore work, roughly one or two chunks per active processor is a
useful measurement starting point. A `MulticoreContext(maximumTaskCount:)`
independently bounds task submissions: it can schedule multiple reduction
chunks in one task. Neither value is a physical thread count. Measure small
inputs as well: task submission can cost more than a serial fold. The library
does not automatically select a cutoff or change the requested strategy.

### Fuse The Final Commit

Contramap the output sink to perform final arithmetic or change its stored
type. Reindex the sink to route the result directly to its destination.
Neither requires an additional result buffer or terminal pass.

This example writes an integer sum as a Double mean into slot zero, then reuses
the same scratch and writes a tree sum through a reversed destination into the
last slot. A chunk reduction writes the middle slot. These synchronous terminals
finish before the next statement, so the borrowed allocations remain valid
through all three writes.

@Snippet(path: "ReductionFusion", slice: "example")

> Important: On affected Swift toolchains, an optimised synchronous
> `reduceAll` can leave a local Array's result slot unchanged when the sink
> writes through `Array.withUnsafeMutableBufferPointer`. This is a
> [Swift optimiser bug](https://github.com/swiftlang/swift/pull/92631),
> reproduced with Swift 6.3.3 on Linux. Use a toolchain containing the fix
> (verified with Swift 6.4.3 on Linux), or give the sink separately allocated,
> initialised result storage as in this example. The workaround does not
> require changing how you allocate scratch.

For an empty input, an average needs an explicit policy; division by the element
count is not generally a suitable empty-input result. These terminal algorithms
reduce the entire source to one scalar; use the lazy axis fold above to retain
the other dimensions.

### Failures And Cancellation

Producer, combining, and output-sink failures are body failures; launch failures
are backend failures. All pipeline components share the source's `Failure`.
The selected backend policy exposes direct body errors, direct backend errors,
or the `ExecutionError` tagged sum. There is no `try` when execution cannot fail.
Use `.sequential()` for synchronous reduction or `await` with `.parallel()` for
asynchronous execution. Both forms complete every pass before returning.

Each pass joins before the next starts; all launched work has joined when the
operation returns or throws. Scratch remains fully initialised but may contain
partial intermediate results after failure. It can be reused or destroyed
normally after completion. There is no rollback.

The output sink is invoked only after intermediate passes succeed; its own
computation or write can still fail after performing side effects. Scratch and
output are not transactional.

Reduction adds no cancellation checks between passes. Cancellation follows the
backend and body contracts. Seq and Par do not truncate work merely because the
calling task is cancelled; cancellation represented by a typed body or backend
failure follows the normal joined-failure path.

## See Also

- <doc:TerminalStorage>
- <doc:FusionAndExecution>
