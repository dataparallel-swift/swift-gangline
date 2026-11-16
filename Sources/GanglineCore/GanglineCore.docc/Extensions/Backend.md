# ``GanglineCore/AsynchronousBackend``

## Implementation Requirements

A backend owns scheduling and completion but not the body beyond one
``parallelFor(_:with:_:)`` call. Preserve body and backend failures in the correct
origin, including when several failures race. Its error policy chooses a direct
error type or the ``GanglineCore/ExecutionError`` tagged sum.

The value passed to `using:` is a selection token; execution still calls static
requirements. Prefer contextual selectors such as `.sequential()` and `.parallel()`.
``GanglineCore/SynchronousBackend`` refines this interface with synchronous
execution and inherits a default async bridge. The bridge invokes the synchronous
requirement inline, without creating tasks or making a blocking backend
cooperative. Swift's normal async executor and isolation rules still apply.

## Configuring Errors

A backend configuration accepts one body error type. Use
``GanglineCore/BodyErrors`` for executors that cannot fail independently,
``GanglineCore/BackendErrors`` for nonthrowing bodies on a fallible executor,
and ``GanglineCore/CombinedErrors`` when either origin can fail. A fallible
backend can expose overloaded contextual selectors that choose its policy from
the pipeline type, so each terminal needs only sync and async forms.

Inject errors with `Errors.body` or `Errors.backend`. `Errors.classify` must
recover the unchanged error and its origin. Tests can normalize any policy
through that operation; normal execution need not construct a tagged sum.
The backend aliases mirror its policy: `BodyFailure` and `BackendFailure` name
the two origins, while `Failure` is the error actually thrown by execution.
Keep shared context types outside error-generic backend types so contexts can
be reused across different pipeline error configurations.

On Swift 6.2/6.3, a concrete non-generic witness with `BodyFailure == Never` and
a rank-generic `Index` closure can crash SILGen during witness reabstraction.
Keeping the backend generic over its body error or policy avoids that compiler
bug, even when instantiated with `Never`. The built-in backends use this form.

The backend type is a static implementation identity selected at the terminal.
Runtime state belongs in ``Context`` so multiple pools, devices, streams, or
other configurations of the same backend can coexist. Gangline passes the
selected context as an explicit operand to the static requirement, keeping the
compiler-lowering boundary monomorphic without forcing runtime state into
globals or type-level configuration.

Every backend supplies ``defaultContext``. Stateless backends normally accept
the associated type default `Context == Void` and inherit its empty default
value. A stateful backend may return a shared handle or lightweight descriptor;
resource activation that can fail belongs inside `parallelFor` and is reported
as a backend failure. Callers pass a different context with a terminal's `with:`
argument.

The context and body are scoped to one execution. A backend may use them while
scheduling or running work, but must not retain either after `parallelFor`
returns or throws. A shared default context must be safe when terminal calls
overlap.

## Performance Requirements

A production backend must make its `parallelFor` witness available for
cross-module specialization, normally with `@inlinable`. This lets the compiler
inline the fused body into the backend loop or kernel boundary instead of
retaining a closure call and typed-error check for every element.

This requirement cannot be expressed by the `Backend` protocol itself:
`@inlinable` applies to a conformance's witness, not to the protocol requirement.
Correctness-only reference backends may deliberately omit it.

## Cancellation

Task cancellation is cooperative and observing it is an optional backend
policy. A cancellation-aware backend includes cancellation in `BackendFailure`,
reports it through `Errors.backend`, and may skip indexed bodies
that have not begun. `BackendFailure == Never` excludes backend-origin
cancellation failures: cancellation alone must not truncate successful execution.
It does not imply shielding the body from task cancellation state. Bodies may
observe that state and throw their own cancellation error, which remains a
body failure. A backend must document the task scope in which it invokes bodies.

Cancellation never weakens the completion barrier. Every body that began must
finish, every submitted operation must reach a terminal state, and completed
writes must be visible before `parallelFor` returns or throws. A cancellation
request may race with successful completion, so success is valid when all work
finishes before the request is observed.

GPU cancellation is commonly bounded by submission granularity. A backend may
avoid a launch, stop submitting later chunks, or lower a cooperative device
flag that skips bodies before they begin. It need not preempt an already
submitted command, and it must not return while device work can still access
captured storage.

## Topics

### Requirements

- ``GanglineCore/AsynchronousBackend/Errors``
- ``GanglineCore/AsynchronousBackend/BodyFailure``
- ``GanglineCore/AsynchronousBackend/BackendFailure``
- ``GanglineCore/AsynchronousBackend/Failure``
- ``GanglineCore/AsynchronousBackend/Context``
- ``GanglineCore/AsynchronousBackend/defaultContext``
- ``GanglineCore/AsynchronousBackend/parallelFor(_:with:_:)``

### Default Execution

- ``GanglineCore/AsynchronousBackend/parallelFor(_:_:)``
- ``GanglineCore/SynchronousBackend``

### Error Classification

- ``GanglineCore/ExecutionError``
- ``GanglineCore/ExecutionErrorPolicy``
- ``GanglineCore/BodyErrors``
- ``GanglineCore/BackendErrors``
- ``GanglineCore/CombinedErrors``
