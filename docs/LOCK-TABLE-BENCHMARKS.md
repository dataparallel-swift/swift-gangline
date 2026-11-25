# CPU lock-table measurements

## Purpose

Qualify the public LockTable abstraction against matched low-level controls and
distinguish representation, lock spacing, data spacing and contention costs.
API usage and contracts belong in
[Synchronised Updates](../Sources/Gangline/Gangline.docc/Articles/SynchronizedUpdates.md).
This report does not select a universally fastest layout.

## Method

Measured 2026-11-25 on the same M4 Max/macOS arm64 host as the preceding
experiments, using native Apple Swift 6.2.1. The benchmark module and ordinary
Gangline dependency use release optimisation. Only the separate raw-control
fixture enables testable access; public providers require no internal access.

```console
scripts/probe-slot-locks.sh --native --composition --log .build/col09-public/native-forward.csv
scripts/probe-slot-locks.sh --native --composition --reverse --log .build/col09-public/native-reverse.csv
```

Each pass has 216 cases. One warm-up precedes seven samples of 65,536 updates.
The second pass reverses case order. All results are checked against independently
computed counts. No other build or benchmark ran while these samples were taken.
TaskGroup workers are unpinned; overlap counters observe concurrency, not core
placement. No performance-core selection, affinity or QoS policy is applied.

Raw acquisition/release, scoped withLock and synchronised Push use the same
routing and data owner. The raw byte/word and bitmap implementations are separate
matched controls, not calls back into the public provider. Scoped and Push modes
use actual AtomicLockTable or BitmapLockTable instances. Both owners are allocated
outside timing; only the selected owner participates in updates. Both controls
and public providers use natural atomic alignment and validated-index wrapping
offset arithmetic. Allocations,
expected counts, resets and validation are outside each timed window. TaskGroup
scheduling/allocation, chunk-boundary overlap tracking, route calculation, graph
construction per child and updates are inside. No runtime allocation-count run
was performed; the visible synchronous codegen probes separately reject loop
allocation. Empty-group and unlocked controls are not subtracted as exact costs.

Routes include adjacent private keys, private keys separated by UInt.bitWidth,
hashed keys across 4096 slots, a 90%-hot distribution and one shared hot key.
Separating private keys distinguishes sharing a bitmap word from sharing cache
lines between words. Values normally have 128-byte spacing; an additional
adjacent-private-key case uses dense eight-byte values. Cell spacing is compact
(one/eight bytes for byte/word cells) or 128 bytes. Bitmap word spacing is eight
or 128 bytes. Every benchmark case specifies its layout explicitly; the compact
constructor conveniences are baseline layouts, not performance-tuning choices.

The benchmark-only graph factory remains always-inlined to expose the graph
inside each child. This is not an opaque graph passed through Par's task boundary
and does not test fusion across that boundary. Correctness tests separately execute real Par drains.

## Representative Results

Four workers, 128-byte value spacing. Ranges span the two pass medians in
ns/completed update, **not confidence intervals or individual acquisition latency**:

| Keys | Representation/stride | Raw | Scoped | Push |
| --- | --- | ---: | ---: | ---: |
| Adjacent private | Byte/128 | 0.647-0.674 | 0.657-0.670 | 0.671-0.811 |
| Adjacent private | Word/128 | 0.631-0.657 | 0.671-0.699 | 0.647-0.717 |
| Adjacent private | Bitmap/8 | 17.714-17.776 | 16.145-16.718 | 16.794-16.830 |
| Adjacent private | Bitmap/128 | 17.160-17.440 | 16.619-16.854 | 16.313-21.187 |
| Separate words | Word/128 | 0.609-0.697 | 0.610-0.662 | 0.609-0.638 |
| Separate words | Bitmap/8 | 19.985-21.323 | 15.603-17.278 | 15.195-15.796 |
| Separate words | Bitmap/128 | 1.233-1.233 | 1.233-1.234 | 1.230-1.239 |

Four adjacent private bits occupy one word regardless of word stride. Padding
that word cannot separate those operations. Separate-word keys still share
cache lines with compact words; padding those words changes the observed cost
substantially. A bitmap also needs an atomic release read-modify-write rather
than the standalone cell's release store. Do not attribute that algorithmic
difference to the scoped abstraction.

These cases do not establish an overhead percentage. Scheduling and case-order
drift are substantial elsewhere, including within the medians. For example,
the four-worker padded-bitmap hashed scoped case is 25.471 versus 11.192 ns/update
across passes; neither result is discarded or assigned a confirmed cause.
The reverse hot-key padded-word Push case is 1.239 ns/update with peak overlap
one in every sample, versus 86.138 with peak overlap four in the forward pass:
four requested workers did not imply contending execution in that reverse case.
Full minima/maxima and peak overlap remain in the CSV logs; these observations
are not an overhead bound or evidence of a faster contended-lock algorithm.

The footprint tradeoff is deterministic even when timings vary. With 4096
logical slots, compact byte cells occupy 4096 bytes, compact words 32768 bytes,
and compact bitmap words 512 bytes. At 128-byte spacing, individual cells occupy
524288 bytes and bitmap words 8192 bytes. These exclude owner/allocator overhead.
Padding locks does not remove protected-value sharing or hot-key serialisation.

## Code Generation

The normal `scripts/check-codegen.sh` entry point runs the lock gate, so hosted
CI covers it on each supported compiler and runner architecture. Local Noble
arm64 checks pass Swift 6.2.4, 6.3.3 and 6.4.0; native 6.2.1 is an additional
diagnostic, not a replacement for those supported-toolchain checks.

Separate raw, scoped and Push loops expose acquire CAS/release store for atomic
cells, or acquiring atomic OR/releasing atomic AND for bitmap words, plus the
protected floating-point addition and store. The checker follows merged direct
helpers, rejects allocation/indirect or unexpected direct calls, and rejects ARC
in CFG cycles. Its negative self-tests cover missing operations, unexpected calls
and loop ARC.

Raw and scoped loops contain no ARC. The Push loops have one provider retain
and release around the whole drain on Swift 6.2/6.3; 6.4 eliminates those too.
There is no per-update ARC, allocation or indirect dispatch in these fixtures.
The qualified scopes include the explicit owner-lifetime fence through unlocking.
AtomicLockTable's explicit runtime width may leave a byte/word selection branch;
the check does not pretend width is a type-level choice or forbid that branch.

## Limits

This is a CPU comparison of the stated algorithms, not a best-possible histogram
or aggregation benchmark. Larger working sets, application-specific VJP routes,
x86_64 throughput, backoff and grouped/private-partial alternatives need separate
measurements before recommending an application policy. No GPU forward-progress
guarantee or atomic floating-point arithmetic is implied.
