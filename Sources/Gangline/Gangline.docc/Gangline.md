# ``Gangline``

Compose lazy, fixed-rank array computations and execute them with a selected
data-parallel backend.

## Overview

Gangline represents array-shaped computations as lazy indexed sources (`Pull`)
and sinks (`Push`). Combinators transform their element and index functions
without allocating intermediate arrays. A terminal operation supplies the
index domain to a `Backend`, which drives the fused pipeline.

![A backend drives indexes through a fused Pull pipeline and into a Push sink.](gangline-pipeline.svg)

Use `Gangline` as the normal API entry point. It re-exports `GanglineCore` and
adds source construction, pointwise composition, index routing, reductions, and
owned `Array` materialisation. Import a backend module separately when executing
a pipeline.

@Snippet(path: "GettingStarted", slice: "example")

> Important: Gangline is under active development. Lazy combinators, ordered axis
> and segmented folds, and whole-source tree and chunk reductions are in place. Further
> collectives and compiler-lowered accelerator backends remain future work.

Combining and synchronised sinks, indexed gather and scatter, and segmented
expansion are early APIs. Review their storage and routing contracts before
using them in parallel pipelines.

## Topics

### Essentials

- <doc:GettingStarted>
- <doc:PullAndPush>
- <doc:ShapesAndIndices>

### Composition and Execution

- <doc:CombinatorReference>
- <doc:FusionAndExecution>
- <doc:TerminalStorage>
- <doc:SynchronizedUpdates>
- <doc:Reductions>
- ``MutableStorageView``
- ``Segments``
- ``ReduceAllStrategy``

### Synchronisation

- ``LockTable``
- ``AtomicLockTable``
- ``BitmapLockTable``
