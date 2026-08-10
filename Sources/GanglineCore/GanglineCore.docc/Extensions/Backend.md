# ``GanglineCore/Backend``

## Implementation Requirements

A backend owns scheduling and completion but not the body beyond one
``parallelFor(_:with:_:)`` call. Preserve body and backend failures in the correct
``GanglineCore/ExecutionError`` case, including when several failures race.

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
policy. A cancellation-aware backend includes cancellation in `Failure`,
reports it through `ExecutionError.backend(_:)`, and may skip indexed bodies
that have not begun. A backend with `Failure == Never` ignores task cancellation
and continues to normal completion or a body failure.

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

- ``GanglineCore/Backend/Failure``
- ``GanglineCore/Backend/Context``
- ``GanglineCore/Backend/defaultContext``
- ``GanglineCore/Backend/parallelFor(_:with:_:)``

### Default Execution

- ``GanglineCore/Backend/parallelFor(_:_:)``

### Error Classification

- ``GanglineCore/ExecutionError``
