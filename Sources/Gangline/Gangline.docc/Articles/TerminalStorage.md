# Terminal Storage

Choose owned materialisation, storage-view sinks or explicit raw-buffer terminals.

## Overview

For ordinary host-side use, materialise a source with
`Array.init(_:using:with:)`. Elements are returned in row-major order.
Synchronous execution writes directly into the Array's final storage;
asynchronous execution owns temporary storage across the backend call.

```swift
let values = Array(source, using: .sequential())
```

When execution can fail and elements need destruction, Array tracks which
slots were initialised so it can clean up after a failure. It skips tracking
when the backend's **execution** failure type (`B.Failure`) is `Never`, or when
`Element` is `BitwiseCopyable`. An infallible backend alone is not enough:
a throwing producer can still leave partially initialised storage.

### Array Materialisation Cost

`Array.init(unsafeUninitializedCapacity:initializingWith:)` provides access to
final storage only for the duration of a synchronous closure. A synchronous
backend fits within that scope, so `using: .sequential()` writes directly into
the final allocation with no temporary element buffer or move. When tracking is
needed, it uses an O(*n*) Boolean initialisation map.

An asynchronous backend cannot run within that initialisation scope. Its
materialisation path allocates O(*n*) temporary element storage, awaits execution,
then moves every element into the Array in a second pass. Omitting the
initialisation map does not remove the element scratch allocation or move.
Empty sources return `[]` without allocating scratch or launching the backend.

Use `Pull.drain(into:using:with:)` or
`Pull.drain(initializing:using:with:)` with suitably managed storage when this
asynchronous staging allocation and pass matter. Storage adapters can also provide owned
materialisation directly into their own final allocation, without an Array
staging buffer or move.

### Read Borrowed Storage

`Pull.init(shape:from:)` exposes an initialised `UnsafeBufferPointer` as a
row-major source without copying it. The buffer count must equal `shape.size`.
The rank-one `Pull.init(from:)` form derives its shape from the buffer count.

The source captures only the pointer: it does not own or extend the storage
lifetime. Keep the storage initialised and valid whenever the source may be
evaluated, and do not mutate or deinitialise it while an operation may read it.
Multiple evaluations observe the current contents rather than a snapshot.

### Assign Initialised Storage

`Pull.drain(into:using:with:)` assigns into a buffer that already contains
exactly `shape.size` initialised elements. Assignment is not initialisation,
including for primitive types. If execution fails, some slots may contain new
values and others their previous values, but normal destruction of the entire
buffer remains valid.

### Initialise Raw Storage

`Pull.drain(initializing:using:with:)` initialises an uninitialised buffer
exactly once per element on success. On failure, an unspecified subset may have
been initialised.

The caller must not read the whole buffer as initialised after failure.
Nontrivial elements require external per-slot tracking so exactly the initialised
elements can be destroyed. `BitwiseCopyable` storage may be discarded without
element destruction.

The corresponding `Pull` and `Push` raw-buffer initialisers capture their buffer
pointers and carry explicit lifetime and concurrent-access contracts. The
initialising `Push` additionally carries the partial-initialisation contract.

> Warning: Raw terminals are deliberately low-level performance escape hatches.
> Gangline does not extend pointer lifetimes or enforce exclusivity after a
> `Pull` or `Push` captures the storage.

### Endpoint Sendability And Referenced Values

A `Pull` or `Push` is a transferable description of an indexed operation. Its
`Sendable` conformance does not make `Element` conform to `Sendable`, copy
referenced objects, or establish exclusive ownership of the values produced or
consumed. A producer can create a fresh non-Sendable object for local use in one
body; that is different from sharing an existing mutable object between bodies.

At raw-buffer boundaries the caller supplies the lifetime, aliasing and
synchronisation guarantees that Swift cannot check through the pointer.
Those obligations extend to mutable state reachable through elements, not just
the buffer slots. For example, two distinct slots can hold the same class
instance. Transforms that mutate that instance may race even when the source
only reads its buffer and the output slots are disjoint. Other aliases held by
the caller can conflict in the same way.

Use disjoint mutable state, synchronisation, or an ordering that prevents
conflicting accesses. The completion barrier orders finished work before
subsequent reuse; it does not make conflicting accesses during execution safe.
An unsafe pointer capture is not a checked ownership transfer, and retaining
the allocation does not resolve aliases to its elements or referenced objects.

### Paired Mutable Storage

``MutableStorageView`` pairs a nonthrowing source and sink over the same
initialised logical storage. Use `MutableStorageView(buffer)` for a rank-one
view of an initialised mutable buffer, or `MutableStorageView(shape:buffer:)`
for an explicit shape whose element count equals the buffer count. The two
endpoints use the same row-major mapping.

@Snippet(path: "MutableStorage", slice: "example")

Use `init(source:sink:)` for custom endpoints. It checks equal shapes, but
the caller must ensure that a completed write through `sink` is visible to a
subsequent read through `source` at that index. A snapshot source does not
satisfy this contract.

The view is a copyable handle, not an owning collection with value semantics.
Copies share the endpoints and their backing storage; no copy-on-write or
exclusive-access scope is introduced. It is suitable for initialised reusable
scratch, not for tracking partially initialised allocations.

Endpoint factories determine ownership. A retained adapter must capture its
owner independently in each endpoint, so an extracted source or sink remains
valid after the view is discarded. Raw-buffer endpoints capture only pointers:
wrapping them in a view does not extend the allocation's lifetime. Keep borrowed
storage initialised and valid for every operation that may use either endpoint.
If the pointer comes from `withUnsafeMutableBufferPointer`, finish using both
endpoints within that closure.

`Sendable` allows the endpoints to cross concurrency boundaries; it does not
make shared mutable storage generally thread-safe. Concurrent reads are
permitted. Writes must address disjoint logical storage or be synchronised;
reads overlapping writes also require synchronisation or a defined ordering.
Different indices alone do not prove disjoint storage if an adapter aliases
them, or disjoint mutable state if elements reference the same object. The
referenced-value obligations above still apply when an adapter retains its owner.
Join all outstanding work before conflicting reuse or deallocation.
The view does not enforce these access responsibilities, and even a sequential
backend cannot make an arbitrary overlapping in-place transformation correct.

Gangline does not prescribe an allocator or concrete buffer owner. The separate
[GanglineMultiArray adapter](https://github.com/dataparallel-swift/swift-gangline-multiarray)
provides endpoints backed by retained `MultiArrayBuffer` SoA storage from
MultiArray 3.0.0. Its storage contract is independent of Gangline's collective
algorithms. <doc:Reductions> describes tree and chunk reductions and their
algorithm-specific scratch queries; the paired view does not promise a generic
scratch layout.

### Combine Into Existing Storage

`Push.init(into:combining:)` constructs an updating sink from a
``MutableStorageView``. Its shape comes from the view. For each consumption,
the sink reads the current destination value once, computes
`combining(current, incoming)`, then writes the result back. The stored and
incoming types may differ. Construction does not evaluate the endpoints,
allocate an element buffer, snapshot contents or change their ownership
behaviour.

For example, use `Push(into: view, combining: +)` to add contributions to existing
values, or `combining: -` to subtract them. Routing remains independent: scatter
can send indexed contributions to the resulting ordinary `Push`.

The weighted histogram in <doc:CombinatorReference> demonstrates repeated
destinations with sequential execution. `Seq` applies updates in row-major
contribution order. The combiner need not be associative or commutative for
this ordered use. Untouched destinations keep their previous values; the
endpoint neither initialises nor clears storage.

> Warning: A combining sink is not atomic. Concurrent execution requires
> disjoint updates or external synchronisation of the complete read-modify-write
> sequence. Different coordinates can still alias storage or mutable referenced
> objects. Replacing a sequential backend with a concurrent one does not make
> repeated destinations safe.

Use ``Push/synchronized(using:)`` with an explicit ``LockTable`` to protect the
destination before scatter routing. <doc:SynchronizedUpdates> shows parallel
updates and explains lock layout, ordering and aliasing responsibilities.

For performance-sensitive rank-two pipelines, check the generated code. Swift
6.2.4, 6.3.3 and 6.4.3 can retain indirect calls through a paired view even when
both endpoints are visible. For replacing writes, pass `Push(shape:into:)` directly
instead of constructing a view just to access its `sink`. For a combining
update, keep the read, operation and write in one `Push(shape:consume:)`
closure. The closure must preserve the storage lifetime and synchronisation
requirements above.

The combiner throws the sink's typed `Failure`. If it throws, that consumption
does not call the replacing sink. Earlier writes remain, and combiner side
effects are not rolled back. In particular, a current value containing a
reference is not a deep copy: mutation through that reference can affect
storage even when the combiner subsequently throws. With concurrent execution,
other already-started updates may also finish before the terminal reports a
failure.

## See Also

- <doc:FusionAndExecution>
