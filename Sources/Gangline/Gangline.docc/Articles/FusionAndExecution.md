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
