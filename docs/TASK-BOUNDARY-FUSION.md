# Task-Boundary Fusion: Evidence and Rejected Approaches

This focused document preserves the historical task-boundary experiments and technical
model. Local task tracking owns live status, next experiments and open decisions;
this document owns the durable technical evidence. Measurements below are
machine-local historical evidence, not current validation. The adapter has a
separate isolated Par vectorization fixture.

## Goal

There are two related but distinct indirect-call boundaries.

### 1. Backend element callback

`Par.parallelFor` receives an escaping element body and invokes it from each
child task's loop. The current optimized code retains a body callback on every
element.

The benchmark pair is:

- `direct body / Par`
- `direct body / task group`

The hand-written task group is the reference. We want the `Par` result to
converge toward it without weakening `Backend` semantics, typed failures, or
rank-generic traversal.

```console
SWIFT_SCRATCH_PATH=/tmp/gangline-par-benchmark \
  scripts/run-benchmarks-linux.sh --filter "direct body" --samples 10
```

Use the Linux validation wrapper to run checks on the current package.

### 2. Stored `Pull` producer graph

A `Pull` built before task submission stores its producer graph in escaping
closures. When a child task captures that value, the compiler currently fails to
propagate the concrete producer through the nested escaping closure contexts.
The resulting child loop invokes the producer indirectly on every element.

The simplest buffer-backed comparison is:

- `reduction / task group buffer / N tasks`
- `reduction / task group Pull buffer / N tasks`

The mapped-pipeline comparison is:

- `reduction / flattened closure pipeline`
- `reduction / mapped Pull / direct tasks`
- `reduction / mapped Pull / chunk body`

The benchmark runner currently accepts one substring filter. Use separate
commands for the two buffer cases when a full diagnostic run is unnecessary:

```console
scripts/run-benchmarks-linux.sh --filter "task group buffer /" --samples 10
scripts/run-benchmarks-linux.sh --filter "task group Pull buffer /" --samples 10
```

Closing the backend callback gap does not necessarily close the stored-producer
gap. Track both pairs when changing execution boundaries.

## Established Baseline

The following numbers were measured at 1,048,576 `Double` elements on the
original 16-logical-processor development machine. They are evidence about the
relative paths, not portable thresholds.

| Probe | Approximate result | What it establishes |
|---|---:|---|
| Direct serial fold | 0.57-0.60 ns/element | Scalar CPU baseline |
| Direct buffer task group, 16 chunks | 0.11-0.12 ns/element | Practical chunked CPU target |
| Buffer through captured `Pull` | 0.30-0.31 ns/element | Stored producer already loses across the task boundary |
| Direct pointwise `Par.parallelFor`, 16 chunks | 0.22 ns/element | Backend element-callback cost |
| Equivalent hand-written task group | 0.085 ns/element | Backend comparison target |
| Plain captured element/index closure | 0.13-0.14 ns/element | An escaping closure alone is not sufficient to cause the large gap |
| Buffer `Pull` constructed inside each child | About 0.12 ns/element | Reconstructing the producer after the task boundary restores specialization |
| Manually flattened four-closure chain | About 0.13 ns/element | A visible closure chain can be optimized in the child |
| Four-map `Pull` built outside each child | 1.8-2.1 ns/element | Nested stored producer graphs amplify the missed specialization |

Swift 6.3 on Linux reproduced the same qualitative code-generation gaps. Task
launch latency differed, so absolute numbers and crossover sizes differed.

An empty 16-child task group measured about 8.2 microseconds. For a large
reduction, task-group launch and allocation were not the dominant costs:
returning partials, writing a reused partial buffer, and allocating that small
buffer all remained near 0.12 ns/element. This ruled out the need for a private
worker pool as the first response to the observed large-input gap.

## What Has Been Tried

### Direct and serial controls

The benchmark suite first separated the storage and index costs from the task
boundary:

- A direct serial buffer fold and a serial buffer-backed `Pull` fold remain
  within noise of each other.
- Rank-one `Index`, `Shape.linearize`, and `Pull.produce` therefore do not impose
  the observed cost when the full pipeline is visible to one synchronous
  optimizer context.
- `Par` already has a rank-one loop that increments the single index directly,
  avoiding per-element `Shape.delinearize`. The callback remains.

**Conclusion:** index representation and rank-one delinearization are not the
primary problem.

### Task count, allocation, and partial-result transport

The fixed-chunk reduction probe varied task counts and compared reused partial
storage, allocated partial storage, and task-returned partials.

- 8, 16, 32, and 128 chunks measured approximately 0.135, 0.121, 0.110, and
  0.138 ns/element for generated input.
- Allocating the small partial buffer and returning partials from child tasks did
  not materially change the large-input result.
- The serial/task-group crossover was between 16K and 64K elements on the
  original machine.

**Conclusion:** use an adaptive serial cutoff and roughly one or two chunks per
active processor for a future CPU reduction strategy. These choices do not fix
the closure code-generation gap.

### Plain closure controls

The suite captures either `(Int) -> Double` or `(Index<1>) -> Double` before
submitting the tasks, then calls that closure in each child loop.

Both approach direct-buffer performance at about 0.13-0.14 ns/element.

**Conclusion:** Swift can specialize some captured closures across this task
boundary. The failure is more specific to the stored `Pull` producer graph and
its nested closure contexts.

### Constructing `Pull` inside the child

The task-local probe constructs an identical buffer-backed `Pull` inside each
child and then calls `produce(at:)` in that child's loop. It reaches about
0.12 ns/element.

**Conclusion:** `Pull` itself is not inherently expensive. Constructing it after
the escaping task boundary makes the concrete producer visible where the loop is
optimized. This is diagnostic, not a general solution: an arbitrary user
pipeline cannot normally be reconstructed by the backend.

### Manually flattened closure chain

The benchmark builds a visible four-stage closure chain manually and captures
the final closure in each task. This reaches about 0.13 ns/element, while the
equivalent four-map `Pull` built before submission remains at 1.8-2.1.

**Conclusion:** the arithmetic and number of stages are not responsible. The
stored `Pull` representation is not being propagated or flattened through the
nested escaping contexts.

### Once-per-chunk range-body dispatch

`runTaskGroupChunks` accepts a range body and calls that body once from each
child. `runChunkedMappedPullReduction` uses it with a mapped `Pull` captured by
the range body.

This does not improve the mapped `Pull`: the once-per-chunk range callback enters
a function whose loop still calls `pipeline.produce(at:)` indirectly for every
element.

**Conclusion:** a chunk/range boundary can amortize the backend's element-body
callback only if the value passed across that boundary is already a specialized
bulk kernel. Merely moving the existing element loop behind another closure does
not recover or devirtualize the producer graph.

### Extracting the stored producer

A source-level spike exposed and captured `Pull._produce` directly.

- It only partially improved rank-one `Par`.
- It regressed the rank-three `Seq` benchmark from about 1.64 to
  5.4 ns/element.
- An SPI accessor returning the `throws(Never)` producer crashed Swift 6.2
  SILGen while it formed a reabstraction thunk.

The spike was rejected and is not present in the current sources.

**Conclusion:** a raw-producer accessor is not a safe general workaround. The
compiler crash should be minimized and reported independently before revisiting
that shape.

### Historical `Par.worker` spike (2026-08-17)

The experimental worktree moved the rank-one loop into a local helper resembling:

```swift
@inline(never)
func worker(start: Int, count: Int) throws(BodyFailure) {
    for offset in start ..< start + count {
        index[0] = offset
        try body(index)
    }
}
```

The task calls `worker` once per chunk, but `worker` still invokes the original
opaque element `body` inside its loop. Consequently, it adds or exposes a
once-per-chunk worker call without converting the element callback into a bulk
callback. `@inline(never)` also prevents the worker from being cloned into and
specialized with the child closure.

This is the same structural result as the earlier range-body experiment: the
indirection that matters remains inside the element loop. Removing
`@inline(never)` or forcing the helper inline may be useful as a confirmation
probe, but it does not give the optimizer any new concrete representation of
`body`; it should not be expected to solve the general case.

The spike also replaced non-rank-one execution with `fatalError`, so it was
an experiment unsuitable for a backend implementation. This describes the
historical spike, not the present source tree.

**Conclusion:** unsuccessful. A real per-chunk interface must receive or create
a bulk kernel whose loop body is specialized, rather than wrap an opaque
element-wise callback in a helper containing another loop.

## Code-Generation Checks

`scripts/check-codegen.sh` establishes two useful controls:

- visible `Index<2>` values scalarize, including across the existing opaque
  cross-module call; and
- a visible synchronous pointwise `Pull` chain contains no indirect call or
  closure allocation in optimized IR.

The script reports the indirect-call count for an intentionally opaque
cross-module pipeline but does not fail on it. It does not yet pin code
generation across an async task-group boundary because extracting stable async
functions without depending on fragile mangled symbols remains unresolved.

**Conclusion:** ordinary visible fusion works. The missing structural check is
specifically the escaping task boundary.

## Current Model of the Problem

The call structure is approximately:

```text
terminal's specialized pipeline
  -> escaping Backend body
    -> escaping task-group child
      -> per-element Backend body call
        -> stored Pull producer call(s)
```

Inlining and specialization succeed before this nested escaping boundary but do
not reliably clone the concrete closure contexts into the child task. There are
therefore two opportunities:

1. Replace the backend's per-element callback with a once-per-chunk bulk kernel.
2. Ensure that the bulk kernel contains the fully specialized producer/consumer
   graph rather than calls back through a stored `Pull` closure on every element.

The first change is useful but insufficient without the second.


A concrete generic producer
representation would be a broader API/representation spike, while CPU kernel
extraction may share machinery with GPU lowering. A stable async-child IR check
would help qualify these approaches.
