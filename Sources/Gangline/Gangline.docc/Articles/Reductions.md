# Reductions

Reduce a source with fixed grouping, reusable scratch, and a composable final sink.

## Overview

`Pull.reduceTree(_:_:into:scratch:using:with:)` is an explicit-sink terminal.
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
results; synchronize any shared side effects.

### Initialized Workspace

Use ``treeReductionScratchCount(_:)`` with `source.shape.size` to allocate or
reuse sufficient initialized rank-one scratch. Pass it as a
``MutableStorageView``. Zero and one input elements need zero scratch slots.
Larger scratch is accepted; its initial values do not contribute to the result.
This is an algorithm-specific query, not a generic collective workspace size.

Source storage, scratch, and destination storage must not overlap. Scratch
indices must address disjoint logical slots. Keep allocations initialized and
valid until completion; a borrowed paired view does not extend their lifetime.
The operation allocates no element buffers. It uses O(*n*) caller-provided
scratch and O(log *n*) intermediate backend passes, plus the final scalar pass.
It is a reference strategy, not an optimized serial fold or adaptive multicore
implementation.

### Contiguous Chunk Reduction

Use `Pull.reduceChunks(_:_:into:scratch:chunkCount:using:with:)` for a CPU-oriented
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
operand order, failure origins, joined completion and sink-fusion behavior as
the tree operation; the parenthesization differs.

Use ``chunkReductionScratchCount(_:chunkCount:)`` to size initialized scratch.
It requires O(*k*) slots for *k* nonempty chunks, instead of the tree's O(*n*)
storage. Its final fold is O(*k*) sequential work. As with the tree, scratch
values are replaced, not initialized, and remain destructible after failures.

Chunk count is explicit rather than inferred from a generic backend. For
uniform multicore work, roughly one or two chunks per active processor is a
useful measurement starting point. A `MulticoreContext(maximumTaskCount:)`
independently bounds task submissions: it can schedule multiple reduction
chunks in one task. Neither value is a physical thread count. Measure small
inputs as well: task submission can cost more than a serial fold. The library
does not automatically select a cutoff or change algorithms behind `reduceTree`.

### Fuse The Final Commit

Contramap the output sink to perform final arithmetic or change its stored
type. Reindex the sink to route the result directly to its destination.
Neither requires an additional result buffer or terminal pass.

This example writes an integer sum as a Double mean into slot zero, then reuses
the same scratch and writes a sum through a reversed destination into the last
slot. All borrowed allocations remain valid across the awaited terminals.

@Snippet(path: "ReductionFusion", slice: "example")

For an empty input, an average needs an explicit policy; division by the element
count is not generally a suitable empty-input result. Axis-wise reduction is
not provided by this operation: it reduces the entire source to one scalar.

### Failures And Cancellation

Producer, combining, and output-sink failures are body failures; launch failures
are backend failures. All pipeline components share the source's `Failure`.
The selected backend policy exposes direct body errors, direct backend errors,
or the `ExecutionError` tagged sum. There is no `try` when execution cannot fail.
Use `.sequential()` for synchronous reduction or `await` with `.parallel()` for
asynchronous execution. Both forms complete every pass before returning.

Each pass joins before the next starts; all launched work has joined when the
operation returns or throws. Scratch remains fully initialized but may contain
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
