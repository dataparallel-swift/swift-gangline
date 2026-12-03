# Architecture

Gangline separates computation graphs, execution, and allocation ownership.
The owned-storage prototype and a real struct-of-arrays adapter established
that these roles can remain independent without adding a storage generic to
every combinator. This document records the selected decomposition and its
rationale, rather than prototype APIs or a future allocator specification. It
also records the execution/effect decomposition and its compiler constraints.

## Package boundaries

| Role | Responsibility |
| --- | --- |
| GanglineCore | Storage-agnostic Pull/Push endpoints and the backend execution contract |
| Gangline | Combinators, paired mutable views, collectives and Array materialisation |
| Concrete storage package | Allocation layout, initialised ownership and construction cleanup |
| Adapter package | Shape/index mapping, representation conversion and owner-retaining endpoints |

The MultiArray integration is an example, not a required dependency. An
independent adapter connects Gangline to MultiArray 3.0.0's value-semantic
MultiArray and fixed-size, reference-semantic MultiArrayBuffer. Neither upstream
library depends on the other. Contiguous buffers and unboxed SoA storage use
the same Gangline interface.

## Index representation

Index is a frozen, single-field wrapper over `InlineArray<Rank, Int>`. Library
ownership permits value conformances while preserving inline coordinate storage.
The frozen layout and inlinable implementation expose representative fixed-rank
cases to external-client scalarisation; this is a tested compiler property, not
a universal code-generation guarantee. Forwarding subscript accessors preserve
fusion where ordinary get/set accessors inhibited Swift 6.4 optimisation.

Ordinary array-literal conformance is intentionally absent: it weakens static
length checking/rank inference and retained temporary array setup on Swift 6.2.
The constructor and extent validation contracts live in
[Shapes and Indices](../Sources/Gangline/Gangline.docc/Articles/ShapesAndIndices.md).
Permutation specifications remain bare InlineArray, distinct from coordinates.
The [accessor investigation](INDEX-WRAPPER-ABLATIONS.md) records the evidence;
maintained constructor, calling-convention and whole-pipeline IR checks protect
the supported cases in CI.

## Storage and endpoint ownership

Pull and Push describe indexed operations, not allocation layouts. Their
closure-backed representation supports contiguous arrays and unboxed SoA
without propagating an owner or allocator generic through every combinator.
MutableStorageView groups two endpoints; it adds no allocation, synchronisation,
or ownership mechanism. The supported usage and concurrency contract is in
[Terminal Storage](../Sources/Gangline/Gangline.docc/Articles/TerminalStorage.md).

Storage adapters retain an initialised owner in each endpoint independently.
This allows either endpoint to escape the paired wrapper without an additional
owner field in Gangline. Borrowed pointer adapters remain possible and do not
gain retention merely by being paired. Storage identity and index mapping are
semantic obligations: shape equality alone cannot establish them.

`Push(into:combining:)` takes a paired view to construct a read-modify-write
endpoint in Gangline. The resulting value is an ordinary Push: routing and
backends need no storage capability generic or update policy. Construction
requires both read and write capabilities, whereas a replacing Push requires
only its consumer. The adapter composes existing endpoints without another
owner, allocation or synchronisation mechanism; Core's raw-buffer assignment
primitive remains independent. Usage, failures and concurrency requirements
belong in the Terminal Storage guide above.

LockTable adds a separate scoped exclusion capability in Gangline. The Push
adapter wraps consumption rather than changing its element type, storage view,
scatter or backend. Destination-first composition keeps lock identity separate
from contribution routing. Concrete CPU owners allocate stable noncopyable
atomic cells or bitmap words once; captured handles share that allocation.
AtomicLockTable stores one byte or native word per logical slot at an explicit
stride. BitmapLockTable stores one bit per slot, with an explicit stride between
native words. No per-update allocation or synchronisation policy enters Core.
Each scoped owner operation explicitly extends its lifetime through the final
unlock, including when a callback discards the caller's last reference.
The ownership, mapping, failure and concurrency usage contracts belong in
[Synchronised Updates](../Sources/Gangline/Gangline.docc/Articles/SynchronizedUpdates.md).

Endpoint sendability follows the captured `@Sendable` operation rather than an
`Element: Sendable` constraint: producing or consuming a value locally is not
the same operation as transferring that value between tasks. Raw pointer
captures use an internal unchecked descriptor wrapper; ownership and access
cannot be recovered from the descriptor itself. Retention, disjoint slot
mapping and exclusive access to referenced mutable state are separate concerns.
Their caller-facing requirements belong in the Terminal Storage guide linked
above; broader transfer annotations remain a separate design investigation.

The prototype owner demonstrated asynchronous initialisation, arbitrary-progress
cleanup and retained shaped endpoints. Its removal is deliberate: those
capabilities belong to the concrete storage owner, not a second allocation
implementation maintained by Gangline. No allocator protocol is needed to
express the current collective's requirements.

## Segment descriptors and lazy folds

Segment metadata follows the same endpoint decomposition. Segments stores one
rank-one Pull of half-open ranges; its CSR adapter lazily reads adjacent offsets
rather than allocating a converted range buffer. Retention or borrowing comes
from that Pull, not an additional owner or descriptor tag. The descriptor lives
beside the collectives that consume it and exposes only the range source and
Pull-based offsets/ranges factories. Collection and failure adaptation belong
to Pull, not a parallel API on the descriptor. The ordered segmented
fold replaces one axis extent with the segment count and keeps a local coordinate
and accumulator per output. It introduces no intermediate element storage,
internal launch or descriptor-validation pass. Public ordering, range validity,
failure and metadata-lifetime contracts are in
[Reductions](../Sources/Gangline/Gangline.docc/Articles/Reductions.md#ordered-segmented-fold).

## Materialisation and reusable storage

Construction and initialised mutation are different roles. Materialisation
initialises previously uninitialised storage; reusable scratch replaces elements
in an already initialised allocation. MutableStorageView models only the latter.
Keeping those roles distinct prevents an initialisation-only endpoint from
being mistaken for a reusable read/write view.

Parallel construction may complete an arbitrary subset before failure, so an
initialised-prefix count alone cannot describe cleanup. The constructor's owner
must track and destroy exactly the completed elements when destruction is
required. Representations needing no destruction can omit that tracking.
Publication of a completed allocation follows the backend's completion barrier;
construction state is not a Gangline collective concern.

An owner with asynchronous construction can expose its final allocation directly
to a terminal and avoid an intermediate array or final relocation. Gangline
retains the ergonomic Array initialiser, but the standard Array construction
scope cannot span an asynchronous launch. Its different materialisation cost is
documented in [Terminal Storage](../Sources/Gangline/Gangline.docc/Articles/TerminalStorage.md).

Synchronous Array construction uses the standard initialisation closure to expose
the final allocation directly. The initialised count stays zero while the backend
runs: sparse progress is not an initialised prefix. After a successful join, the
full count transfers destruction responsibility to Array; after failure, the
constructor destroys exactly the flagged slots before leaving that closure with
count zero. Bitwise-copyable elements do not need partial destruction. When
the execution failure type is `Never`, the only returning path has completed
every slot. Neither case needs a flag allocation.
The asynchronous path retains temporary element storage and a final move.

The initialisation closure is deliberately nonthrowing. Swift 6.2 erases the
standard initialiser's rethrows to any Error even for a typed-throwing closure.
A typed do/catch records an optional failure inside the closure and rethrows it
afterward, preserving the backend's Failure without a cast. On Swift 6.3/6.4 the
specialised nonthrowing bitwise path reduces to one final Array allocation and a
visible output loop in the maintained codegen fixture, with no scratch allocation,
copy/move pass or closure ownership overhead. The bitwise synchronous initialiser
is explicitly always-inlined to expose the producer graph on 6.4; ordinary
inlinable visibility alone left pipeline closures allocated at this boundary.
Swift 6.2 still leaves the standard Array initialisation scope out of line and
retains pipeline closures. Its gate checks the absence of element scratch/moves
across the fixture module and reports that bounded fusion limitation rather than
claiming the newer compilers' result.

For iterative computations, explicit reusable ownership avoids allocating scratch
on every operation. A reference-semantic, fixed-count buffer provides stable
storage for retained source/sink pairs. Ordinary CoW collection mutation is not
the intended shared sink: it may detach storage rather than update the allocation
observed by the paired source. Merely capturing an owner supplies lifetime, not
an exclusive-access scope or synchronisation. An actor holding scratch must also
account for reentrancy while a launch is suspended.

Zero-copy transfer between a shared mutable owner and a value-semantic snapshot
is not implied by this design. Consuming a copyable wrapper does not establish
that its allocation is unique; freezing or adopting shared storage needs a
separate uniqueness or copy-on-shared design.

## Collective workspace boundary

The lazy axis fold, Pull.reduce(along:_:_:), captures the source, initial
accumulator, combining function and axis extent in a new producer. Each result
coordinate reconstructs the source coordinate by inserting the folded axis,
then iterates that axis locally. It needs no intermediate element storage or
backend launch; a later terminal drives the reduced output domain. Unlike a
prepared whole-source reduction, its deferred result has no scratch lifetime
dependency. Rank arithmetic is validated at construction; the rank-one/two/three
forwarders supply statically known result ranks. Constructor layers stay inline
so their captured source and combiner can specialise into the final consumer;
the [axis-fold benchmarks](AXIS-REDUCTION-BENCHMARKS.md) record the codegen gate.
Ordered-fold usage and failures belong to the
[reduction guide](../Sources/Gangline/Gangline.docc/Articles/Reductions.md).

Multi-pass reduction terminals accept caller-supplied initialised scratch and output endpoints.
There is no allocation-owning reduction overload and no generic scratch-count
query. Different algorithms may require different sizes, layouts, or kinds of
workspace. Pull.reduceAll selects an explicit ReduceAllStrategy, whose
scratchCount(for:) query describes that strategy's workspace. The inlinable
dispatcher forwards to separate internal tree and chunked implementations;
statically known strategies can eliminate the selection branch. The usage contract is in
[Reductions](../Sources/Gangline/Gangline.docc/Articles/Reductions.md).

For a level of n elements, the next level contains ceil(n / 2) elements and
occupies the next contiguous region of scratch. Summing these region counts
until the level size reaches one gives the scratch count. Distinct regions
prevent a pass from overwriting operands still being read, and initialised
assignment leaves all slots destructible even after a partial failure. The
completion barrier between passes publishes the preceding region. This simple
O(n) layout deliberately favors transparent ordering and failure safety over
scratch minimisation.

Tree passes drive direct backend bodies over stable scratch endpoints and
captured region offsets. Only the first level evaluates the original source;
later levels read materialised scratch. Avoiding per-level Pull reconstruction
does not change grouping, region layout or backend launch boundaries.

The chunked strategy instead reserves one initialised
slot per nonempty contiguous chunk, except empty/singleton sources need none.
Each backend body owns a sequential chunk fold and replaces only its own slot.
The completion barrier publishes those partials before one ordered scalar fold
reads them and commits to the sink. Scratch is O(k), and there are at most two
launches. The local fold is directly inside the backend body to avoid introducing
another erased producer boundary around the chunk loop. Explicit chunk count
fixes grouping independently of the backend's task scheduling context; this is
not an implicit optimisation of the tree algorithm. Usage and storage/failure
contracts live in the reduction guide.

Final scalar bodies read/fold scratch and consume the supplied sink directly,
without another intermediate source. Prepared Seq buffer cases eliminate
scaffolding allocations on validated 6.2/6.3 toolchains; this is not an allocation
guarantee for arbitrary closures/backends/toolchains. The
[reduction investigation](REDUCTION-OPTIMIZATION.md) records that boundary and
the separate 6.4 endpoint-thunk limitation.

The initial result is captured directly under Element: Sendable; there is no
unchecked seed-transfer wrapper. It is applied once in the final scalar body,
which invokes the composed output sink. Contramap and index routing therefore
need neither a separate final-result allocation nor an additional launch.
The explicit-sink terminal avoids a prepared-result descriptor whose validity
would depend on scratch remaining unreused across deferred evaluations. The
single-input operation uses method syntax only; its size query remains a
free-standing function.

## Backend and memory-space direction

Backend identity remains static, with a separate explicit context value for
runtime execution state. Collective strategy can depend on both context and
workload; a context-insensitive isParallel flag is not a sufficient selection
mechanism. Static identity also preserves a straightforward target for future
compiler lowering without requiring recovery of a backend from an instance.

Terminals accept statically typed selection-token values, not backend metatypes.
Tokens select static requirements; they do not carry execution state. A selected
backend has one body failure type and an error policy that injects and classifies
body/backend errors without type erasure. Synchronous capability refines the
async-callable interface and supplies a non-offloading bridge. There are two
terminal implementations, not a Cartesian product of error specialisations.
Context types that should be shared across policies are declared independently
of generic backend tokens. See [Fusion and Execution](../Sources/Gangline/Gangline.docc/Articles/FusionAndExecution.md)
for selector usage, generic-call behaviour and the precise completion/error
contracts.

### Execution effects and policy selection

AsynchronousBackend is the general callable interface, also named Backend;
SynchronousBackend refines it. The distinction describes how callers invoke an
executor, not whether bodies run concurrently. The inherited async bridge calls
the synchronous witness through a named synchronous scope, preserving the
borrowed context without capturing or copying it into a forwarding closure.
It neither creates tasks nor makes blocking execution cooperative.

ExecutionError.swift owns the frozen body/backend origin sum and error policies.
Their three aliases separate the accepted BodyFailure, independently occurring
BackendFailure, and the actual thrown Failure. BodyErrors exposes body errors
directly; BackendErrors exposes backend errors for a nonthrowing body;
CombinedErrors preserves both origins in ExecutionError. Selection happens once
when configuring the backend, not dynamically per element. Generic terminals
propagate the chosen Failure instead of recomputing a type-level error union.
This removes the previous four-way Never overload families and rethrow helpers.

One configured backend accepts one body failure type. A generic caller cannot
retroactively select a different policy when specialised with Never: optimiser
specialisation does not change a declaration's thrown type. A nonthrowing-body
overload may select BackendErrors explicitly. Fallible backends can centralise
that choice in overloaded contextual selectors rather than duplicating it in
every terminal. The built-in Seq and Par use BodyErrors.

Contextual selectors are preferred over metatypes or explicit token constructors.
In async scopes, the latter selected synchronous terminal overloads on Swift
6.2/6.3 but asynchronous overloads on 6.4 in the tested cases. The contextual
`.sequential()` member, declared only on SynchronousBackend, consistently selected
synchronous execution on all three. It is intentionally not also declared on
the broader protocol. Independent protocols with an explicit async adapter and
distinct sync/async operation names were viable alternatives, but would sacrifice
implicit async substitutability or require longer terminal names.

### Compiler and optimisation constraints

Backend selectors and empty token initialisers are inlinable as well as execution
witnesses. Making only the loop visible can still retain closure allocation or
metadata/witness/initialiser calls at the selection boundary. The maintained
cross-module codegen gate checks a real synchronous Float pipeline's output loop
for indirect calls and closure allocation/ownership overhead; this is a bounded
code-generation result, not a timing or general zero-overhead claim.

A concrete non-generic Never-body backend with a rank-generic InlineArray index
closure crashed SILGen witness reabstraction on Linux Swift 6.2.4 and 6.3.3
(`removingMoveOnlyWrapper`); the minimised case compiled on 6.4. Making the backend
generic over body error or policy avoids that defect even when instantiated with
Never. This is separate from the earlier throws(Never) producer-accessor issue.
No unsafe cast or non-inlining workaround is required by the selected design.

An exploratory comparison of direct Pull drains against routing through Push
found zero entry-continuation closure allocations for both forms with synchronous
Float rank-one and rank-three assignment/initialisation on Swift 6.3.3 and 6.4.
This superseded extra rank-three allocations observed before synchronous
execution was introduced. It does not establish equivalence for async Par,
throwing bodies, nontrivial elements, or the complete hot call graph. Pull drains
therefore retain direct implementations pending that broader comparison.

The exploratory models are not maintained package code. Production typed-effect
tests, compiled snippets, external consumer fixtures and the codegen gate cover
the selected design. See [validation](VALIDATION.md) for the maintained checks
and their toolchain coverage.

Initial GPU exploration assumes unified memory with runtime allocation
interposition. That does not settle device-only allocations, transfers or
memory-space capabilities, even on integrated hardware. Introduce those only
when a concrete backend supplies requirements. Reference-owner captures still
need validation through GPU lowering; pointer-like storage handles remain an
alternative, not an already supported device representation.

## Evidence and performance implications

The real MultiArray adapter validated retained SoA scratch and scalar output,
including failure cleanup, cancellation and repeated reuse. This demonstrates
the storage-agnostic interface beyond the original hand-written SoA fixture.
It does not establish a generally optimal reduction algorithm or GPU compatibility.

The [recorded reduction baseline](REDUCTION-BENCHMARKS.md) favors contiguous
chunked CPU folds over repeated full tree passes for the measured workload.
Task-group probes do not justify introducing a private worker pool as the first
response. Cutoffs, task counts and workspace policy need workload/context-aware
measurement rather than portable numeric thresholds.

Task-boundary fusion is a separate performance concern, not a storage ownership
prerequisite. Both Par's per-element body callback and the captured Pull producer
graph can retain indirect calls inside child loops. Moving the callback to a
range body alone does not recover producer specialisation; the
[investigation](TASK-BOUNDARY-FUSION.md) records those distinctions and
rejected approaches.
