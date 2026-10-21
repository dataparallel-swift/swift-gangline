# Architecture

## Storage and endpoint ownership

Pull and Push describe indexed operations, not allocation layouts. Their
closure-backed representation supports contiguous arrays and unboxed SoA
without propagating an owner or allocator generic through every combinator.
MutableStorageView groups two endpoints; it adds no allocation, synchronization,
or ownership mechanism. The supported usage and concurrency contract is in
[Terminal Storage](../Sources/Gangline/Gangline.docc/Articles/TerminalStorage.md).

Storage adapters retain an initialized owner in each endpoint independently.
This allows either endpoint to escape the paired wrapper without an additional
owner field in Gangline. Borrowed pointer adapters remain possible and do not
gain retention merely by being paired. Storage identity and index mapping are
semantic obligations: shape equality alone cannot establish them.

The prototype owner demonstrated asynchronous initialization and cleanup,
but is not part of the selected architecture. Allocation, initialization state,
and partial-construction cleanup belong to the concrete owner. Gangline retains
its Array materialization convenience; other storage packages can provide
zero-copy materialization in an independent adapter. Gangline has no dependency
on MultiArray. Its adapter can use published MultiArray 3.0.0.

## Collective workspace boundary

Collectives accept caller-supplied initialized scratch and output endpoints.
There is no allocation-owning reduction overload and no generic scratch-count
query. Different algorithms may require different sizes, layouts, or kinds of
workspace. Pull.reduceTree and treeReductionScratchCount expose the initial
fixed-tree algorithm; their usage contract is in
[Tree Reduction](../Sources/Gangline/Gangline.docc/Articles/Reductions.md).

For a level of n elements, the next level contains ceil(n / 2) elements and
occupies the next contiguous region of scratch. Summing these region counts
until the level size reaches one gives the scratch count. Distinct regions
prevent a pass from overwriting operands still being read, and initialized
assignment leaves all slots destructible even after a partial failure. The
completion barrier between passes publishes the preceding region. This simple
O(n) layout deliberately favors transparent ordering and failure safety over
scratch minimization. A chunked CPU reduction would have a different layout and
grouping and is not an implicit optimization of this public algorithm.

The initial result is captured directly under Element: Sendable; there is no
unchecked seed-transfer wrapper. It is applied once in the final scalar body,
which invokes the composed output sink. Contramap and index routing therefore
need neither a separate final-result allocation nor an additional launch.
The explicit-sink terminal avoids a prepared-result descriptor whose validity
would depend on scratch remaining unreused across deferred evaluations. The
single-input operation uses method syntax only; its size query remains a
free-standing function.

Device-only allocations and memory-space capabilities remain deferred until a
backend supplies concrete requirements. Initial GPU exploration assumes unified
memory. Task-boundary fusion is a separate performance concern, not a storage
ownership prerequisite; see [the investigation](TASK-BOUNDARY-FUSION.md).
