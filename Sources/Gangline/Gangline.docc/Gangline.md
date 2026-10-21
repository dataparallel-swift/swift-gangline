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
adds source construction, pointwise composition, index routing, and owned
`Array` materialization. Import a backend module separately when executing a
pipeline.

@Snippet(path: "GettingStarted", slice: "example")

> Important: Gangline is under active development. The lazy combinator model is
> in place, while collective operations and compiler-lowered accelerator
> backends are still being developed.

## Topics

### Essentials

- <doc:GettingStarted>
- <doc:PullAndPush>
- <doc:ShapesAndIndices>

### Composition and Execution

- <doc:CombinatorReference>
- <doc:FusionAndExecution>
- <doc:TerminalStorage>
- <doc:Reductions>
- ``MutableStorageView``
