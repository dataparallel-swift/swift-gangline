# Synchronised Updates

Protect destination updates with an explicit lock table and layout.

## Update Repeated Destinations

``Push/init(into:combining:)`` reads current initialised storage, combines the
incoming value, then replaces the stored value. It does not synchronise those
steps. Wrap that destination with ``Push/synchronized(using:)`` before routing
parallel contributions into it:

@Snippet(path: "SynchronizedUpdates", slice: "example")

Each destination's read, combination and write run in one critical section.
The combiner executes once per contribution, including when acquisition retries.
If it throws, no replacement occurs, and the lock is released before propagation.
Earlier writes and other side effects are not rolled back. The underlying
terminal's join and failure contract is unchanged.

Wrap the destination, not the scatter: wrapping scatter locks contribution
coordinates, which need not identify colliding destination slots. Outer sources
and transformations are outside the protected scope. For example, an outer
contramap that reads the same storage can still race with protected updates.

## Choose A CPU Layout

Gangline supplies compact baseline defaults, not a universally fastest layout.
`AtomicLockTable(count:)` uses native-word cells without extra inter-cell padding;
`BitmapLockTable(count:)` packs native backing words without extra inter-word
padding. Selecting byte cells without a stride uses compact byte storage.
Choose explicit widths and strides when tuning, and measure with your
application's data and contention:

@Snippet(path: "SynchronizedUpdates", slice: "layouts")

| Table | Storage | Tradeoff |
| --- | --- | --- |
| ``AtomicLockTable`` with byte cells | One atomic byte per slot, separated by `stride` bytes | Small footprint; neighbouring cells can still share cache lines. |
| ``AtomicLockTable`` with word cells | One native atomic word per slot, separated by `stride` bytes | Independent cells; architecture and layout determine whether words beat bytes. |
| ``BitmapLockTable`` | One bit per slot in native atomic words, separated by `wordStride` bytes | Smallest compact footprint; operations on different bits still contend on the same word. |

Strides are byte distances, not extra padding counts. Word cells and bitmap words
must fit and align a native atomic `UInt`. Padding bitmap words separates words,
not individual bits. Padding locks does not separate cache lines of the protected
values. A `128`-byte stride is an example, not a portable cache-line-size promise.

For `n` logical slots, cell storage occupies `n * stride` bytes. Bitmap storage
occupies `ceil(n / UInt.bitWidth) * wordStride` bytes. These figures exclude the
owner object and allocator overhead; empty tables reserve no lock cells.
Tables allocate once at construction, rather than per update. References and
captured sinks share the same lock allocation, without copy-on-write.

Keep the concrete table type and sink graph visible when specialisation matters.
Erasing a provider to `any LockTable`, or hiding the graph behind an opaque
factory, can retain dispatch or closure overhead. As with other Gangline graphs,
qualify the actual composition rather than assuming every factory boundary fuses.

Compact layouts can be useful when footprint matters and collisions are rare.
Padding can reduce false sharing between independent cells or words, but increases
memory and cache footprint. Hot destinations still serialise regardless of padding.
Private partial results followed by a merge, or explicitly grouped contributions,
may be better than locking for heavily contended workloads.

## Concurrency Responsibilities

The adapter maps valid destination coordinates to row-major logical slots and
checks capacity at construction. Lock acquisition does not repeat bounds checks;
direct ``LockTable/withLock(at:_:)`` calls require a valid slot. Table capacity
and mappings remain stable while sinks use them.

All accesses to shared mutable storage must participate in a coherent locking
scheme, including reads and aliases outside the sink. Aliased views must map
the same physical destination to the same logical lock key; equal shapes or
capacities alone do not establish that. Distinct elements that reference the
same mutable object can require a shared key as well. A custom ``LockTable`` can
remap keys, including to explicit stripes. See <doc:TerminalStorage> for storage
lifetimes and referenced-element obligations.

Combiner order among contenders is unspecified. No associativity is required for
exclusion, but the chosen serial order can affect results. For example, string
concatenation can produce `"ab"` or `"ba"`; floating-point addition can differ by
rounding. Locking does not promise deterministic reduction grouping.

These CPU tables spin while waiting, do not check task cancellation, and promise
neither fairness nor recursive acquisition. Bodies are synchronous, cannot suspend,
and should be short. A body still observes its caller's cancellation state; the
table does not mask it. Avoid acquiring further locks without a consistent ordering;
custom tables may also map different keys to the same physical lock. Reacquiring
an already-held physical lock deadlocks. Holding a spinlock while waiting for
other tasks can prevent progress. No GPU scheduling or progress guarantee is made.

## Supply A Different Table

``LockTable`` separates indexed exclusion from lock representation and data
updates. Implement its scoped operation with stable shared state and the
documented acquire/release visibility. Invoke the borrowed, nonescaping body
exactly once in the caller's execution context, releasing on success or typed
failure. The body and result need not be `Sendable`, and the result need not be
copyable. Keep owned lock storage alive through release even if the body discards
the caller's other handles. The concrete atomic cells and acquire/release
primitives are not public.
