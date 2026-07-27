# ``GanglineSequential``

Execute Gangline pipelines serially with the semantic reference backend.

## Overview

``Seq`` visits every index in row-major order on the current task. It provides a
deterministic implementation of the `Backend` contract for examples, tests,
debugging, and comparison with parallel backends.

`Seq` does not fail independently of the body, so `Seq.Failure` is `Never`.
Terminals therefore expose only the pipeline's typed failure, or are
nonthrowing when the pipeline also has `Failure == Never`.

## Topics

### Reference Backend

- ``Seq``
