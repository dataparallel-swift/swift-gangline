# Fusion and Execution

See where lazy composition ends and backend-driven work begins.

## Overview

Gangline's non-terminal combinators compose producer and consumer functions.
Mapping, zipping, slicing, reshaping, and routing do not allocate an output
array or launch work. A terminal operation passes the final shape and fused
body to `Backend.parallelFor(_:with:_:)`.

The rule is: **fuse within an index-local pipeline; materialise at a barrier**.
Future collective operations such as reductions, scans, filters, and partitions
will form barriers because one output may depend on work from several indexes.

### Optimisation Visibility

Fusion is first a semantic storage property: an index-local pipeline does not
materialise an array between combinators, even when the optimiser cannot see
through its closures. Reducing that pipeline to one direct loop is a separate
optimisation property.

The compiler normally needs to see pipeline construction, the terminal, and an
inlinable backend witness in one specialisation context to erase the composed
closures. Keep performance-critical composition visible at the call site.
For reusable public pipeline-building helpers, `@inlinable` makes the body
available to callers but does not guarantee inlining. Even a same-module
initialiser or computed property can remain out of line, hiding the stored
closure chain and requiring indirect calls for each element. Targeted
`@inline(__always)` annotations on small pipeline constructors can recover
fusion; measure the result rather than annotating an entire computation.

Prefer choosing buffers or scalar parameters at run time over choosing between
already-built pipelines. A single drain of a runtime-selected `Pull` or `Push`
can retain indirect calls. Draining inside each branch can instead expose each
concrete composition to the optimiser.

Capturing a storage owner, including `self`, does not inherently prevent
fusion. Keep that ownership when it is needed for buffer lifetime; inspect
constructor and getter visibility before removing captures. For example,
the code generation checks cover visible sequential gather and scatter-add
with `Pull(from: routes).map { Index($0) }` over an existing `[Int]`. Like
the borrowed-buffer versions, these loops have no per-element reference
counting or closure calls. The compiler can still retain the array around
the drain. There is no need to copy routes into raw storage solely to avoid
the Array capture in this case. This does not guarantee fusion across
asynchronous task boundaries, which have additional compiler and backend
constraints.

Fusion does not guarantee bounds-check elimination. For a route that reads
the first `count` entries of an array, use
`Pull(shape: Shape(count), from: routes.prefix(count))`. The initialiser
requires the prefix to contain exactly `count` entries, exposing a shared
bound for sequential traversal and collection access. A separately shaped
producer that forwards to an array-backed source, such as an optional route
with an identity fallback, can retain checks on each read. If measurements show
that those checks matter, use a borrowed buffer-backed source and keep the
entire drain within the buffer's lifetime. Matching the route's shape does
not validate the coordinates stored in it.

Using `@inlinable` exposes a function body as part of a module's public binary
interface. Apply it deliberately: declarations referenced by that body must
also be public or `@usableFromInline`, and later implementation changes may be
constrained by binary compatibility.

`Index` representation is independent of closure visibility. Supported
optimised toolchains currently pass a representative `Index<2>` as two `Int`
values even across an opaque module call. This is compiler behaviour rather than
a semantic API guarantee. The repository's `scripts/check-codegen.sh` inspects
optimised LLVM IR to protect that case and a visible pointwise pipeline; the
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
work to reach the completion barrier. `BackendFailure == Never` excludes
backend-origin cancellation failures, not cancellation visible to or thrown by
the body. GPU backends may have to wait for an already submitted
command because cancellation does not imply device preemption.

### Built-In Backend Policies

| Behaviour | Seq | Par |
| --- | --- | --- |
| Order and task scope | Row-major on the calling thread, in the calling task when present | Contiguous row-major chunks in structured child tasks; chunks may run concurrently and in any order |
| Backend response to cancellation | No cancellation checks or early stop | No cancellation checks or early stop, including before chunk submission |
| Cancellation visible to bodies | Calling task's state; no shielding | Child task's state, inheriting caller cancellation; no shielding |
| Failure policy | BodyErrors: only body failures | BodyErrors: only body failures |
| After a body throws | Stops at that index | Skips the rest of that chunk; other submitted chunks may continue |
| Reported body failure | First in row-major order | One nondeterministically selected failure, with no fairness or uniform sampling guarantee |
| Completion | Every started body has finished before return or throw | Every submitted child has joined before return or throw |

Cancellation alone does not truncate either backend's domain or make execution
throw. This does **not** make the body cancellation-invariant: a producer that
reads `Task.isCancelled` can return different values in a cancelled task. If a
fallible body explicitly throws a cancellation error, it follows the normal body
failure path even though the backend's own failure type is `Never`.

In Par, cancelling the current child task affects later body invocations in the
same chunk, but does not cancel sibling chunks or the caller. The chunk boundary
is a scheduling detail, not an index-local cancellation scope. Keep numerical
producers independent of ambient task state when reproducible values are needed.

Gangline does not install cancellation shields. On Swift 6.4 and compatible
runtimes, callers can explicitly scope shielding with
[`withTaskCancellationShield`](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0504-task-cancellation-shields.md).
This is not available across Gangline's full supported toolchain range, and is
an application policy rather than an implicit backend behaviour.

### Typed Failure Channels

A source and sink share one typed pipeline `Failure`. The backend accepts that
type as `BodyFailure` and has a separate `BackendFailure` for errors in resource
allocation, launch, scheduling, or synchronisation. Its `Failure` alias is the
error actually thrown by execution, as chosen by its error policy.

The selected backend error policy preserves the origin. `CombinedErrors` uses
`ExecutionError`:

- `.body(error)` contains exactly an error thrown by one body invocation.
- `.backend(error)` contains an error or execution outcome from execution
  machinery outside the body, including cancellation observed by the backend.

If both occur, the backend may select either but must preserve its
classification. Contextual selectors choose a policy before execution. Both `Seq`
and `Par` have `Backend.BackendFailure == Never`, so a terminal using either backend
throws only the pipeline error; if the pipeline also cannot fail, it is
nonthrowing.

`BackendErrors` exposes only a backend error for a nonthrowing pipeline on a
fallible executor. Generic selection over an unconstrained body error remains
general even when a caller later instantiates it with `Never`; optimiser
specialisation does not change that function's declared thrown type.

### Synchronous And Asynchronous Calls

Prefer `using: .sequential()` for synchronous execution and `using: .parallel()`
for asynchronous multicore execution. These are statically typed selection
tokens, not runtime dispatch. Each terminal has one synchronous and one
asynchronous form; the selected error policy makes each throwing or nonthrowing.

@Snippet(path: "BackendSelection", slice: "example")

`SynchronousBackend` refines `AsynchronousBackend` (also spelled `Backend`) and
provides a default async bridge. Synchronous means completion without suspension,
not necessarily serial execution. The bridge invokes synchronous work inline
within the async call, subject to Swift's normal executor rules; it does not
create tasks to offload blocking work. Both interfaces preserve the full completion
barrier and the same storage-lifetime requirements.

Prefer the contextual spelling even inside async functions. Explicit tokens
such as `Seq<Never>()` are also supported, but overloaded terminal selection in
async scopes differs across Swift versions: 6.2/6.3 may choose sync where 6.4
chooses async. Contextual `.sequential()` consistently selects the synchronous
capability on the tested compilers.

A helper generic only over `AsynchronousBackend` sees the async interface. It
can accept an explicit `Seq<Failure>()` token through the inherited bridge; to
offer `.sequential()` contextual lookup, expose a `SynchronousBackend` entry
point as terminals do. This is capability lookup, not runtime error inspection.

Use `setFailureType(to:)` before adding the first typed failure to a
nonthrowing pipeline. Use `mapError(_:)` to normalise existing failures before
combining sources or sinks.

@Snippet(path: "TypedFailures", slice: "example")

## See Also

- <doc:TerminalStorage>
- <doc:PullAndPush>
