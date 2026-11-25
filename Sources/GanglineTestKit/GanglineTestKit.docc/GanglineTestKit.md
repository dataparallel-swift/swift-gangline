# ``GanglineTestKit``

Validate custom Gangline backends against the core execution contract.

## Overview

GanglineTestKit provides reusable Swift Testing checks for backend authors.
Each ``BackendConformanceCase`` exercises one semantic requirement of
`Backend.parallelFor(_:with:_:)` over bounded, generated shapes. These cases
cover exact visits, body-failure behaviour and completion barriers at ranks zero
through three, including executions with several failing indexes. Pass a context
in which the backend is expected to succeed unless the test body throws.

Use the cases as arguments to a parameterised Swift Testing test so each
requirement has its own test identity. This compiled example validates `Seq`;
pass a custom backend token value and context to validate another implementation.

@Snippet(path: "BackendConformance", slice: "example")

Configure the backend for ``ConformanceBodyFailure``. Contextual selectors infer
that type from the check; explicit backend tokens may name it directly. The kit
normalises the backend's execution error through its error policy so direct and
combined error representations are tested against the same origin contract.

Set a seed in ``BackendConformanceConfiguration`` for a deterministic run.
When a generated case fails, the TestKit reports the chosen seed and a shrunk
counterexample through Swift Testing.

Backends that can fail independently of the body need an explicit
``BackendFailureConformanceFixture`` because the generic `Backend` protocol has
no operation that can force an implementation-specific failure. Run
``BackendFailureConformanceCase`` with a test context configured to originate
the expected failure:

@Snippet(path: "BackendConformance", slice: "failureExample")

The race and failure-barrier cases require that context to start at least one
body invocation before reporting its backend failure. The TestKit accepts
either correctly classified origin when body and backend failures race.

Use ``BackendConformanceConfiguration/stress(iterationCount:seed:)`` for
sanitiser or longer-running soak tests. Preserve a reported seed to replay a
failure with the ordinary initialiser.

### Exercise Execution Policies

Run the cases separately for each relevant context: for a task-group backend,
include a one-task context, a small task cap, and a cap larger than the domain.
The backend token selects the implementation statically; the explicit context
carries execution settings. The kit does not inspect token instance state.

`maximumShapeSize` is a positive element-count bound, not a 64-element limit.
Increase `maximumExtent` as well when testing larger domains. The stress
configuration uses extents up to 16 and domains up to 256 elements; the ordinary
configuration retains its smaller defaults. A fixed seed makes inputs
reproducible, but does not fix concurrent scheduling or the selected body error
when several invocations fail.

### Understand Barrier Coverage

The barrier checks briefly delay one body per execution, record active work at
the observed return boundary, and watch for body entry during a two-millisecond
post-return observation window. They check both successful and failing paths;
the opt-in backend-failure fixture uses the same observation for its race and
barrier cases. The delay is bounded and does not wait for another task, so it
does not require spare cooperative-executor threads.

Atomic visit and completion tracking lets the checker safely reject duplicate
or unfinished bodies without racing their ordinary buffer writes. Completed
slots are published to the observer before reading them. These checks establish
observed completion and final values, not an independent proof of the backend's
memory-ordering implementation; use Thread Sanitizer alongside them.

Observation is finite: work invoked after the window can escape detection, as
can a retained closure that is never invoked. The marker is set immediately
after the awaited call is observed to finish, not inside the backend at its
exact return instruction. No timing-based checker can prove absence of all
future calls or retention. The kit's own negative tests use a manual scheduler
to exercise late work deterministically rather than relying on elapsed time.

## Topics

### Backend Conformance

- ``BackendConformanceCase``
- ``BackendConformanceConfiguration``
- ``BackendFailureConformanceCase``
- ``BackendFailureConformanceFixture``
- ``ConformanceBodyFailure``
