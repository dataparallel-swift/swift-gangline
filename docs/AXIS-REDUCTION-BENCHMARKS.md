# Ordered axis reduction benchmarks

## Purpose

Compare the lazy `Pull.reduce(along:_:_:)` combinator with direct ordered folds
of materialised input. These are algorithm-matched controls, not fastest-possible
reductions. In particular, neither path regroups floating-point additions or
parallelizes inside a single output's fold.

The cases live in
`Benchmarks/Sources/GanglineBenchmarks/AxisReduction.swift`. Existing CI smoke
runs include all twenty cases: source ranks two and three, every axis, Seq/Par,
and library/raw. Timings are informational; complete-output checks are mandatory.

## Workloads and controls

Full source shapes are `[1021, 1029]` and `[125, 133, 65]`, matching the dimensions
of the [index baselines](INDEX-BASELINE-BENCHMARKS.md). Smoke shapes are `[61, 69]`
and `[13, 21, 17]`. Unlike those generated-coordinate baselines, these cases read
preallocated materialised input buffers. Each case owns a separate output buffer
initialised to NaN before timing.

Each output starts from `3.0`, sums its source line in increasing axis-coordinate
order, then applies `sum * 0.5 + 1` before writing. Inputs use exactly representable
dyadic values. An independent coordinate/linear-offset oracle checks every
output after warmup and after sampling, outside the timed interval. Every timed
sample additionally checks the endpoint checksum.

Raw sequential controls are nested loops over retained coordinates, with a
sequential strided buffer fold for each output. Strides are prepared before
timing. Library cases construct the buffer-backed Pull, reduce an axis, map
the final value and drain. That shape/pipeline construction and validation are
included in library timing, as are checked index conversions during traversal.
The selected axis is a runtime argument to the noinline benchmark entry points,
not a compile-time constant or the default-axis spelling.

Raw parallel controls use TaskGroups and quotient/remainder contiguous output
chunks. A child decodes its first output coordinate once and advances with
scalar carry. Both parallel paths request one task per active logical processor;
neither promises physical core placement. Scheduler overhead, output population
and source stride all affect throughput. No element buffers are allocated within
timed operations; these measurements do not count task/closure/runtime allocations.

## Running

```sh
scripts/run-benchmarks-linux.sh --smoke --filter 'axis reduce /'
scripts/run-benchmarks-linux.sh --filter 'axis reduce /' --samples 31
scripts/run-linux.sh --swift 6.4.0 scripts/run-benchmarks-linux.sh --filter 'axis reduce /' --samples 31
```

Reported ns/element divides by the **source** element count, not the output
count. Run fresh processes without concurrent compilation or other benchmarks
before interpreting small differences.

## Code-generation checks

The maintained `scripts/check-codegen.sh` probes a rank-two innermost fold and
a rank-three outermost fold, both followed by `map` and a synchronous drain.
They require visible scalar additions and final writes without indirect calls,
closure allocation or reference-counting overhead. These fixtures use visible
generated producers; they do not prove raw-buffer endpoint or async-task fusion.

An initial `@inlinable`-only implementation left the shared constructor out of
line on Swift 6.3.3, retaining source and combiner closures. Forcing just that
helper inline moved the boundary to the rank-specific public forwarding method.
Keeping both constructor layers `@inline(__always)` exposed the complete fold
to the caller. This is a constructor-fusion requirement, not permission to
reassociate the ordered inner loop.

## Initial measurements

2026-11-13, stock Swift 6.3.3 Noble, AArch64 Linux Podman VM, sixteen active
logical processors and sixteen requested tasks. The measured source included
the initial axis-fold implementation; no experimental compiler patches. Values
below are median-of-three process medians, 31 samples per process, in ns/input
element. Each pair is **library / raw**, with no concurrent build or sampling.

| Case | Seq | Par |
| --- | --- | --- |
| 2D axis 0 | 0.709 / 0.581 | 0.505 / 0.172 |
| 2D axis 1 | 0.568 / 0.555 | 0.407 / 0.157 |
| 3D axis 0 | 0.866 / 0.494 | 0.478 / 0.153 |
| 3D axis 1 | 0.846 / 0.463 | 0.480 / 0.141 |
| 3D axis 2 | 0.816 / 0.391 | 0.463 / 0.136 |

Across the three processes, library Seq ranges for the five rows respectively
were 0.612-0.732, 0.552-0.573, 0.819-0.934, 0.799-0.864 and 0.765-0.882.
The corresponding raw ranges were 0.569-0.595, 0.549-0.567, 0.455-0.517,
0.460-0.521 and 0.379-0.396. Library Par ranges were 0.501-0.518,
0.402-0.422, 0.470-0.489, 0.477-0.486 and 0.455-0.471; raw Par ranges were
0.158-0.175, 0.150-0.162, 0.151-0.153, 0.139-0.149 and 0.136-0.142.

The 2D innermost sequential case is close to its control, not evidence of
universal parity. Three-dimensional sequential cases retain roughly 1.8-2.1x
overhead by the medians; parallel cases retain roughly 2.6-3.4x. These small
repeated, fixed-case-order VM measurements are a baseline, not a hardware
throughput ceiling or a controlled attribution of the remaining costs.

Inspection of the emitted actual synchronous buffer-backed entry points finds
direct buffer loads and additions, no indirect calls or heap allocations, but
stack coordinate storage for dynamic-axis writes. Rank three also retains an
out-of-line checked output Shape.linearize call. This does not establish which
checks or scheduling costs explain the gaps. Existing index-traversal and
task-boundary investigations own those follow-ups; no backend/indexing contract
was weakened to improve this benchmark.

Local logs: `.build/col05-benchmarks/run-{1,2,3}.log`. Executable SHA-256:
`945f2a179aae6e8405ad828c8fff95dac50f5326031d96f34f0d9648b2cd65fe`.
All complete-output checks pass. All twenty cases also pass stock 6.2.4/6.4.0
smoke runs. Generated-producer fold-fusion guards pass on all three compilers.
