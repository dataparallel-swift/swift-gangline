# Fusion and Execution

See where lazy composition ends and backend-driven work begins.

## Overview

Gangline's non-terminal combinators compose producer and consumer functions.
Mapping, zipping, slicing, reshaping, and routing do not allocate an output
array or launch work. A terminal operation passes the final shape and fused
body to `Backend.parallelFor(_:with:_:)`.

The rule is: **fuse within an index-local pipeline; materialize at a barrier**.
Future collective operations such as reductions, scans, filters, and partitions
will form barriers because one output may depend on work from several indexes.

### Optimization Visibility

Fusion is first a semantic storage property: an index-local pipeline does not
materialize an array between combinators, even when the optimizer cannot see
through its closures. Reducing that pipeline to one direct loop is a separate
optimization property.

The compiler normally needs to see pipeline construction, the terminal, and an
inlinable backend witness in one specialization context to erase the composed
closures. Keep performance-critical composition visible at the call site, or
put a reusable public pipeline-building helper in an `@inlinable` function. An
ordinary public function compiled in another module can return a `Pull` or
`Push` correctly, but its stored closure chain remains opaque to the caller and
may require indirect calls for each element.

Using `@inlinable` exposes a function body as part of a module's public binary
interface. Apply it deliberately: declarations referenced by that body must
also be public or `@usableFromInline`, and later implementation changes may be
constrained by binary compatibility.

`Index` representation is independent of closure visibility. Supported
optimized toolchains currently pass a representative `Index<2>` as two `Int`
values even across an opaque module call. This is compiler behavior rather than
a semantic API guarantee. The repository's `scripts/check-codegen.sh` inspects
optimized LLVM IR to protect that case and a visible pointwise pipeline; the
opaque-pipeline result is reported for diagnosis but is not required to remain
unoptimized.

Benchmark timings are likewise toolchain and machine dependent. The suite in
`Benchmarks` validates every result and reports medians without imposing timing
thresholds.

### Backend Semantics

A backend type is the statically selected implementation identity. Its
associated `Context` carries runtime state such as a CPU pool, scheduling
policy, device, stream, allocator, or cache. This separation lets independently
configured contexts of one backend coexist while preserving an explicit static
boundary for compiler lowering.

Terminals use `Backend.defaultContext` when their trailing `with:` argument is
omitted. Stateless backends use `Context == Void`, so this default carries no
runtime payload. Stateful backends can expose their usual process or device
context while still accepting an explicit context at a call site.

On success, a backend invokes the body exactly once for every index in the
shape. Calls may run concurrently and in any order. On failure, an index is
invoked at most once and work that has not started may be skipped.

Although the closure is `@escaping` in Swift's type system, its lifetime is
scoped to the `parallelFor` call. A backend may retain it while scheduling work,
but no invocation may remain active or begin after the function returns or
throws. Completion is a barrier for all body invocations that did start.

Task cancellation is cooperative and backend-specific. A cancellation-aware
backend may skip work that has not begun and reports cancellation through its
backend failure channel, but it must still wait for all started or submitted
work to reach the completion barrier. Backends with `Failure == Never` ignore
task cancellation. GPU backends may have to wait for an already submitted
command because cancellation does not imply device preemption.

### Typed Failure Channels

A source and sink share one typed pipeline `Failure`. The backend has a separate
associated `Failure` for errors in resource allocation, launch, scheduling, or
synchronization.

`ExecutionError` preserves the origin:

- `.body(error)` contains exactly an error thrown by one body invocation.
- `.backend(error)` contains an error or execution outcome from execution
  machinery outside the body, including cancellation observed by the backend.

If both occur, the backend may select either but must preserve its
classification. Terminal overloads remove impossible alternatives. Both `Seq`
and `Par` have `Backend.Failure == Never`, so a terminal using either backend
throws only the pipeline error; if the pipeline also cannot fail, it is
nonthrowing.

Use `setFailureType(to:)` before adding the first typed failure to a
nonthrowing pipeline. Use `mapError(_:)` to normalize existing failures before
combining sources or sinks.

@Snippet(path: "TypedFailures", slice: "example")

## See Also

- <doc:TerminalStorage>
- <doc:PullAndPush>
