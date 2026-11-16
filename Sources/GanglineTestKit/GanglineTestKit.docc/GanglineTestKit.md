# ``GanglineTestKit``

Validate custom Gangline backends against the core execution contract.

## Overview

GanglineTestKit provides reusable Swift Testing checks for backend authors.
Each ``BackendConformanceCase`` exercises one semantic requirement of
`Backend.parallelFor(_:with:_:)` over bounded, generated shapes. These cases
cover exact visits through rank three, body-failure behavior, completion
barriers, and write visibility. Pass a context in which the backend is expected
to succeed unless the test body throws.

Use the cases as arguments to a parameterized Swift Testing test so each
requirement has its own test identity. This compiled example validates `Seq`;
pass a custom backend token value and context to validate another implementation.

@Snippet(path: "BackendConformance", slice: "example")

Configure the backend for ``ConformanceBodyFailure``. Contextual selectors infer
that type from the check; explicit backend tokens may name it directly. The kit
normalizes the backend's execution error through its error policy so direct and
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
sanitizer or longer-running soak tests. Preserve a reported seed to replay a
failure with the ordinary initializer.

## Topics

### Backend Conformance

- ``BackendConformanceCase``
- ``BackendConformanceConfiguration``
- ``BackendFailureConformanceCase``
- ``BackendFailureConformanceFixture``
- ``ConformanceBodyFailure``
