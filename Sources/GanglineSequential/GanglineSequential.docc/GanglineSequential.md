# ``GanglineSequential``

Execute Gangline pipelines serially with the semantic reference backend.

## Overview

``Seq`` visits every index synchronously in row-major order on the calling thread. It provides a
deterministic implementation of the `Backend` contract for examples, tests,
debugging, and comparison with parallel backends.

`Seq` does not fail independently of the body, so its backend failure is `Never`.
Use `using: .sequential()` to infer the pipeline error type. No `await` is needed,
and no `try` is needed for a nonthrowing pipeline. Its inherited async interface
allows generic async code to use the same implementation without offloading it.
Terminals therefore expose only the pipeline's typed failure, or are
nonthrowing when the pipeline also has `Failure == Never`.

The backend does not stop work or report a backend failure due to task
cancellation. Bodies execute in the calling task, when present, and can observe
its cancellation state; no cancellation shielding is installed. An error thrown
by the body, including cancellation, stops execution and is reported directly.

## Topics

### Reference Backend

- ``Seq``
