# Gangline Benchmarks

This nested package keeps performance probes outside Gangline's public package
graph while preserving a real external module boundary.

Run the full release suite on either platform with:

```console
scripts/run-benchmarks-macos.sh
scripts/run-benchmarks-linux.sh
```

Use `--smoke` for a small correctness-oriented CI pass. Every case validates a
deterministic result before reporting median nanoseconds per element. Timings
have no pass/fail thresholds because scheduler, machine, and toolchain variance
make them unsuitable as portable correctness assertions.

List or select individual cases and override their timed sample count with:

```console
scripts/run-benchmarks-macos.sh --list
scripts/run-benchmarks-macos.sh --filter "mapped Pull" --samples 3
scripts/run-benchmarks-linux.sh --filter "reduction chunks" --samples 31
```

The Linux wrapper accepts the same arguments. It runs natively on Linux and
starts the pinned Noble container from macOS through `scripts/run-linux.sh`.
`SWIFT_IMAGE` overrides the container image; `SWIFT_BUILD_CONFIGURATION` defaults
to release. `SWIFT_SCRATCH_PATH` overrides the build directory on either platform.
Container scratch paths are interpreted inside the container. See
[validation instructions](../docs/VALIDATION.md) for examples.

The matrix compares a direct loop with visible one- and four-map pipelines, an
adjacent concrete-versus-generic `Seq` specialisation pair, an opaque
cross-module pipeline, ranks one through three, reshape, bitwise and nontrivial
`Array` materialisation, light and heavier work on `Seq` and `Par`, and tree
reduction. Reduction compares a direct loop with `Seq` and `Par`, separating
per-call scratch allocation from explicit scratch reuse. A focused task-group
matrix also measures empty group overhead, fixed contiguous chunk counts relative
to the active logical processor count, task-returned versus scratch-written
partials, and generated versus buffer-backed input with and without a `Pull`
view. The full suite includes a reduction-size sweep to locate the crossover
between a serial fold and one core-count task group. Task-boundary code-generation
probes compare a direct `Par<Never>.parallelFor` body with the same hand-written task
group, plain element and index closures, a `Pull` constructed before versus
inside each child, flattened closure chains, mapped `Pull` chains, and a
range-body dispatch. These distinguish task-launch cost from indirect calls in
the backend and lazy pipeline. The generic helpers constrain both the body and
execution failures to `Never` and offer synchronous and asynchronous forms.
Concrete and generic Seq comparisons both use the synchronous capability, so
they do not conflate generic specialisation with the inherited async bridge.

The `reduction chunks` group compares the public `reduceAll` chunked strategy with
hand-written raw-buffer and Pull-backed TaskGroup folds at matching chunk/task
counts. All three reuse initialised partial storage and read the same input
buffer. Library timings include the scalar sink launch; hand-written controls
combine their partials directly in the caller. A matching algorithm is not a
guarantee of matching code generation: retain both controls when investigating
the remaining producer-specialisation gap. `--smoke` also checks launch-dominated
small inputs; no machine-independent timing assertion is made.

`--filter "axis reduce /"` compares lazy ordered axis folds with raw strided
loops for every axis of rank-two/three materialised sources, using Seq and
matched-task-count Par controls. Input and output buffers are preallocated;
a final mapped value is written directly to each output. See the
[axis-fold methodology and results](../docs/AXIS-REDUCTION-BENCHMARKS.md).

`--filter "segmented reduce /"` compares the lazy ordered segmented fold with
matching direct-buffer loops, using 128 balanced segments or 127 singleton
segments followed by one long segment. Seq and TaskGroup controls reuse input,
offset and output buffers, preserve grouping, and validate every output.
Times are normalised by total input elements, not segment count. Par distributes
output segments, so the skewed case deliberately exposes the lack of parallelism
within one segment. Metadata/output allocation is outside kernel timing; task
runtime allocations are not excluded. Run `--samples 31` for a longer sample.

`--filter "segmented expand /"` compares binary search and `gather` over
prepared segment IDs against direct segment writes (`fill`), on Seq and Par.
Search and gather recompute the per-segment division at each output; direct
writes produce it once per nonempty segment. ID preparation is measured
separately into an existing buffer: it excludes allocation and initialisation,
and requires one `Int` per output position. Cases cover 128 and 4096 balanced
segments and 4095 singleton segments followed by one long segment. All cases
report time per output element and check every written slot.

`--filter "reduction serial"` compares Seq chunk/tree terminals with exact-grouping
raw-buffer controls and reused initialised scratch. These sources are statically
visible at the terminal. Keep that distinct from runtime-selected stored Pulls
in the sibling probe; see the
[orchestration/allocation investigation](../docs/REDUCTION-OPTIMIZATION.md).

See the [reduction baseline](../docs/REDUCTION-BENCHMARKS.md) for a recorded
full-size run and its limitations, and the
[task-boundary investigation](../docs/TASK-BOUNDARY-FUSION.md) for prior
probes and rejected approaches.

Run the structural optimised-code checks separately:

```console
scripts/check-codegen.sh
```

Those checks compile stable `@_cdecl` probes to LLVM IR. They require
Index ranks zero through three to use erased/scalar arguments across opaque module
boundaries, and require a visible pointwise chain to contain no indirect closure
call or closure allocation. The opaque-pipeline result is diagnostic only.
Four-, five- and six-source zip/map/drain probes additionally require visible
arithmetic and output writes with no intermediate storage, indirect calls or
closure ownership overhead. These qualify synchronous visible pipelines, not
opaque producers or fusion across multicore task boundaries.
Matching contrazip probes require every component write to remain visible;
contramap probes cover three through five auxiliary buffer reads followed by
arithmetic and a final write, under the same no-storage/no-closure gate.
View-based combining sinks are checked both in direct drains and colliding
serial scatters. A matched raw loop has the same numeric load/add/store counts;
a replacement combiner erases its unused numeric read, and reference replacement
has only the old-value load, store, retain and release of direct assignment.
These are structural optimised-IR checks, not throughput measurements.

They also check constructor inference and compile-time rejection of invalid
forms, then build the actual rank-two/three coordinate and transpose/reverse
workloads and assert their synchronous pipelines remain fused. See the
[Index baselines](../docs/INDEX-BASELINE-BENCHMARKS.md) and
[accessor investigation](../docs/INDEX-WRAPPER-ABLATIONS.md) for the motivating
regression, controls and measured alias/wrapper comparisons.

## Slot-Lock Probe

`scripts/probe-slot-locks.sh` runs a standalone CPU lock-storage experiment;
on macOS, pass `--native` to measure the host rather than the Noble container.
It compares compact/padded byte, word and bitmap locks, independent versus shared
destinations, and separate versus densely packed protected values. `--smoke`
checks results with short runs, `--reverse` reverses case order, `--log PATH`
retains output, and `--sanitize address|thread` qualifies the probe's raw storage.
`--composition` compares matched raw controls with scoped and Push updates through
the public AtomicLockTable and BitmapLockTable. `--tests` runs the root lock-table
suite and a separate standard-Mutex substitution control; `--codegen` checks
optimised cross-module loops. Only the raw control module enables testable access;
the public protocol and providers are exercised with ordinary release visibility.
The standard-Mutex substitution control has a narrow Linux TSan exclusion for
[an upstream runtime issue](https://github.com/swiftlang/swift/issues/94511).
Current usage belongs in
[Synchronised Updates](../Sources/Gangline/Gangline.docc/Articles/SynchronizedUpdates.md).
The [public lock-table measurements](../docs/LOCK-TABLE-BENCHMARKS.md) compare
bitmap word sharing, padding and the matched scoped/Push paths.
None of these CPU measurements qualifies GPU progress.
