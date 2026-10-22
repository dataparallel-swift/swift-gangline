# ``GanglineCore``

Build backends and low-level fused computations from Gangline's explicit
execution primitives.

## Overview

`GanglineCore` defines the fixed-rank index domain, polarized `Pull` and `Push`
representations, and the backend execution contract. It intentionally exposes
raw-buffer terminals and unchecked per-index primitives so backend authors and
performance-sensitive callers can control storage and lifetime directly.

Most applications should import `Gangline`, which re-exports this module and
provides the combinator library and owned materialization conveniences.

Violating a documented precondition, such as supplying an invalid extent, axis,
index, or statically described region, is a programmer error and may trap. Data
from an external source should be validated before it is passed to a
preconditioned API; ``Shape/contains(_:)`` provides a nontrapping coordinate
check.

Core checks some operation boundaries, including shape construction and
terminal shape or buffer agreement. It deliberately does not add bounds,
collision, lifetime, or synchronization checks to each element operation or to
indexes produced by user-supplied routing closures.

## Topics

### Index Domains

- ``Index``
- ``Shape``

### Lazy Computations

- ``Pull``
- ``Push``

### Backend Execution

- ``AsynchronousBackend``
- ``SynchronousBackend``
- ``Backend``
- ``ExecutionError``
- ``ExecutionErrorPolicy``
- ``BodyErrors``
- ``BackendErrors``
- ``CombinedErrors``
