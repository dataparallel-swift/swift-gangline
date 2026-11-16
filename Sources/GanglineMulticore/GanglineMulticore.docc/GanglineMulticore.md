# ``GanglineMulticore``

Execute Gangline pipelines concurrently on Swift's cooperative global executor.

## Overview

``Par`` divides a shape's row-major index domain into contiguous chunks and
submits one structured child task per chunk. It is a standard-library multicore
backend for synchronous, CPU-bound work; it does not own a dedicated thread
pool.

Use ``MulticoreContext`` to bound the number of submitted child tasks. The default
targets eight chunks per active logical processor so the global executor can
balance bodies whose cost varies by index.

@Snippet(path: "MulticoreExecution", slice: "multicoreExecution")

`Par` cannot fail independently of the indexed body and therefore has
`BackendFailure == Never`. It does not stop work or report a backend failure due
to task cancellation, but its child tasks inherit the caller's cancellation
state and bodies can observe it. No cancellation shielding is installed. When a body
throws, the remainder of that chunk is skipped, other submitted chunks are
allowed to finish, and one body failure is selected nondeterministically after
the full completion barrier.

> Note: `maximumTaskCount` bounds submitted Swift tasks, not operating-system
> threads. The global executor ultimately controls where and when those tasks
> run. A large explicit limit can submit one task per element, with substantial
> scheduling overhead even for a small body.

## Topics

### Multicore Execution

- ``Par``
- ``MulticoreContext``
