# Multidimensional Index baselines

These library/raw numbers are not alias/wrapper differences. The
[accessor ablations](INDEX-WRAPPER-ABLATIONS.md) describe the source change
that recovered fusion in the wrapper.

## Purpose

Measure representative existing pipelines before replacing the `Index` alias.
These are end-to-end regression benchmarks, not measurements of the cost of
the Index representation alone. No new combinator, reduction algorithm, public
representation or backend implementation is introduced.

The cases live in `Benchmarks/Sources/GanglineBenchmarks/Multidimensional.swift`.
The existing CI benchmark smoke run includes them automatically. Timing numbers
are informational, not CI thresholds; deterministic correctness is mandatory.

## Workloads and controls

Sixteen cases cross rank (2/3), coordinates/routing, Seq/Par and library/raw.
Coordinates feed distinct weighted terms and a bitwise/cross-coordinate term,
rather than simply reconstructing a linear ordinal. A final `map` applies an
affine value transform. Dyadic coefficients make equality checks exact.

Routing uses existing Pull combinators:

- Rank two: transpose `[1, 0]`, then reverse result axis zero.
- Rank three: transpose `[2, 0, 1]`, then reverse result axis one.

Full source shapes are `[1021, 1029]` (1,050,609 elements) and `[125, 133, 65]`
(1,080,625 elements). Asymmetric, non-power-of-two extents exercise carry and
chunk boundaries. Smoke shapes are `[61, 69]` and `[13, 21, 17]`.

Each case has a separate initialised output buffer allocated before timing.
Buffers start as NaN. Every output slot is checked against a linear-offset
routing oracle after warmup and after sampling, outside the timed interval;
each timed sample additionally checks the endpoint checksum. The oracle uses
ordinary integer decomposition, not Gangline traversal or routing combinators.

Raw Seq controls are ordinary nested loops. Raw parallel controls use a
TaskGroup with quotient/remainder contiguous chunks, decode each chunk's first
coordinate once, then advance scalar coordinates with carry. Both parallel
implementations explicitly request one task per active logical processor
(16 here), rather than Par's default eight per processor. The raw controls
do not use a Gangline backend to drive their loops. They share the numeric
value formula with library cases; they are matched computations, not a claim
of the fastest possible implementation.

Timed work includes pipeline/shape construction, routing validation, traversal,
output writes, and launch/join overhead where applicable. No element buffers
are allocated within the timed operation; task/closure/runtime allocations
have not been audited by these measurements. Inputs are generated coordinates,
not a backing-buffer load or a stencil.

## Running

Quick correctness or interactive timing:

```sh
scripts/run-benchmarks-linux.sh --smoke --filter 'index /'
scripts/run-benchmarks-linux.sh --filter 'index /' --samples 31
```

Capture a reusable baseline with a selected compiler:

```sh
scripts/run-linux.sh --swift 6.3.3 --scratch-path .build/index-baseline-6.3.3 bash scripts/capture-index-baseline.sh
```

The helper requires a new output directory (default `SCRATCH/capture`); use
`--output DIR` for another capture, and `--samples N` / `--runs N` to override
31 samples / three fresh processes. Builds and IR generation finish before
sampling. Do not run other builds or benchmarks concurrently.

Artifacts include the retained executable and SHA-256, producing revision and
dirty status/patch, benchmark/index/backend source snapshots, compiler and host
details, configuration, build log, per-process timing logs, and optimised
same-source whole-module LLVM IR. IR is separately emitted with `-O` and the
built dependency modules; executable disassembly remains the authority for
claims about actual machine instructions. The timing harness logs rounded
medians, not individual sample distributions.

## Alias baseline (2026-11-12)

The benchmark and validation hooks were added without changing production
sources, which still used `Index = InlineArray`. Official Noble Swift images, AArch64
Linux under Podman, 16 guest logical processors, no affinity or allocator
overrides. Swift 6.4.0 image reports `swift-6.4-RELEASE`. No experimental
compiler was used. Validation/build jobs did not overlap sampling.

Numbers are **median of three process medians**, each from 31 samples,
in ns/element; each cell is **library / raw control**.

| Case | Swift 6.2.4 | Swift 6.3.3 | Swift 6.4 |
| --- | --- | --- | --- |
| 2D coordinates, Seq | 1.025 / 0.417 | 1.004 / 0.414 | 1.013 / 0.456 |
| 2D coordinates, Par | 0.716 / 0.182 | 0.722 / 0.180 | 0.836 / 0.187 |
| 2D routing, Seq | 1.133 / 0.383 | 1.132 / 0.368 | 1.059 / 0.406 |
| 2D routing, Par | 2.076 / 0.224 | 1.544 / 0.224 | 1.736 / 0.215 |
| 3D coordinates, Seq | 1.558 / 0.538 | 1.502 / 0.548 | 1.550 / 0.549 |
| 3D coordinates, Par | 0.861 / 0.613 | 0.746 / 0.214 | 0.801 / 0.617 |
| 3D routing, Seq | 1.600 / 0.570 | 1.589 / 0.553 | 1.655 / 0.576 |
| 3D routing, Par | 1.910 / 0.231 | 1.869 / 0.227 | 2.130 / 0.254 |

Important variability: the 3D-coordinate Par raw process medians ranged
0.219-0.631 (6.2.4), 0.204-0.628 (6.3.3), and 0.226-0.623 (6.4).
The 6.4 3D-routing raw medians ranged 0.252-0.671. Do not infer precise compiler
speedup percentages from this small, fixed-case-order VM experiment. In 6.3.3,
the 2D-coordinate Seq library range was 1.002-1.007 and 2D-routing Par library
was 1.500-1.674, illustrating more stable and noisier cases respectively.

Local evidence is retained under `.build/index-baseline-VERSION/capture/`:

| Compiler | Executable SHA-256 |
| --- | --- |
| 6.2.4 | `279e21eb6546b625d05de16a4e70b5ce9cb3fdab5eaad3e67bd8034752018770` |
| 6.3.3 | `668b548e149bf0717af2c75c52db7c890baae3bdccedd465dd4e0873852f8bab` |
| 6.4 | `02ab4b3d63c6ec38df54bbefa37ebe184e3a405578a8f7c7f6f9831ce9eb379f` |

All three compilers pass smoke and full-output checks for all new cases.
Swift 6.3.3's complete existing benchmark smoke suite also passes. The new
cases pass a separate Swift 6.3.3 debug ThreadSanitizer smoke run without race
warnings; sanitiser timings are not performance evidence. Pinned Linux
SwiftFormat and SwiftLint checks pass. The aggregate preflight entry point
cannot run in the stock image because it lacks `rg`; shell syntax and diff
checks were run separately on the host.

## Interpretation and wrapper comparison

The existing alias-based library has meaningful overhead relative to the raw
controls; these cases are sensitive workloads, not zero-overhead success
demonstrations. Initial 6.3.3 IR inspection shows scalar coordinates in the
sequential rank-two body, but an out-of-line checked `Shape.linearize` call
inside the loop. That observation does not by itself
explain all gaps, particularly parallel routing. No optimisation change is
included in this baseline slice.

For the wrapper experiment, keep these workloads/control algorithms fixed,
repeat with the same compiler and task count, and compare old/new binaries in
alternating fresh processes. Compare absolute ns/element and the raw controls
as drift indicators. Inspect IR/capture/calling-convention differences even
when timing noise masks a change. An axis fold is not required to make this
comparison.

## Counted Seq traversal (2026-11-25)

Compared the original traversal with the same benchmarks using counted
outermost and innermost loops in Seq and a shorter checked `Shape.delinearize`.
Both release executables used stock Swift 6.3.3 on Noble AArch64 under Podman.
The figures are medians of three process medians, 31 samples per process, with
baseline and candidate processes alternated after both builds completed.

| Seq case | Baseline library | Candidate library | Baseline raw | Candidate raw |
| --- | ---: | ---: | ---: | ---: |
| 2D coordinates | 1.035 | 0.301 | 0.425 | 0.431 |
| 2D routing | 1.165 | 0.310 | 0.388 | 0.487 |
| 3D coordinates | 1.541 | 0.557 | 0.559 | 0.560 |
| 3D routing | 1.637 | 0.623 | 0.575 | 0.580 |

All values are ns/element. The unchanged 2D routing raw control moved between
binaries, so its ratio is not a precise measure of abstraction overhead. The
Seq library gain persists when comparing the absolute timings. Par's traversal
was unchanged; these runs do not establish a parallel gain.

A separate cross-module codegen fixture checks a rank-two buffer load, add and
store using checked indexing. Stock Swift 6.2.4, 6.3.3 and 6.4.0 emit a vector
loop on Linux AArch64. This gate is deliberately target-specific; it does not
assert vectorisation for arbitrary routing workloads or other architectures.

### Supported-toolchain follow-up

The completed traversal comparison used the same shapes, controls and task count
on all three Noble toolchains. Each cell is the **library / raw time ratio**,
from the original traversal to the retained Seq/decoder/chunked-fold changes, using
three process medians of 31 samples each. Smaller is faster.

| Case | Swift 6.2.4 | Swift 6.3.3 | Swift 6.4.0 |
| --- | ---: | ---: | ---: |
| 2D coordinates, Seq | 2.42 → 0.76 | 2.42 → 0.76 | 2.42 → 0.73 |
| 2D routing, Seq | 2.91 → 0.82 | 3.04 → 0.82 | 3.01 → 0.83 |
| 3D coordinates, Seq | 2.78 → 2.31 | 2.88 → 1.00 | 2.81 → 1.00 |
| 3D routing, Seq | 2.82 → 2.51 | 2.79 → 1.07 | 2.85 → 1.08 |
| 2D coordinates, Par | 4.02 → 4.13 | 4.24 → 4.23 | 4.12 → 4.26 |
| 2D routing, Par | 8.32 → 8.49 | 6.78 → 7.19 | 8.22 → 8.41 |
| 3D coordinates, Par | 3.43 → 3.49 | 3.56 → 3.63 | 3.55 → 3.58 |
| 3D routing, Par | 8.18 → 8.86 | 8.42 → 8.42 | 8.20 → 8.87 |

The Par loop is unchanged in the retained build. A trial that visited counted
rows inside each existing chunk did not show a consistent gain: compared with
the decoder/Seq-only baseline, medians ranged from about 6% faster to 9%
slower across the twelve Par cases. Neither these timings nor the Seq gains
establish that the TaskGroup producer/consumer calls are fused. See the
[shaped reduction results](REDUCTION-OPTIMIZATION.md#counted-rows-in-chunked-reductions).

### Recursive coordinate conversion probe

Cross-module release IR on Noble AArch64 showed that the shipped
`Shape.delinearize` body was fully unrolled for ranks one through three on
Swift 6.2.4, 6.3.3 and 6.4.0. The rank-three body remained out of line at the
probe call site on 6.2.4 and 6.3.3. Unrolling the body and inlining it into a
caller are separate decisions.

In matched compact fixtures with the same checks and `@inline(__always)`,
the rank-three iterative decoder and rank-two/three iterative encoders all
became straight-line scalar code on the three compilers. Runtime-axis
recursion specialised away on 6.2.4 but retained recursive calls on 6.3.3
and 6.4.0; the rank-three recursive decoder also retained stack storage.
Rank-one/two recursive decoding simplified on all three. This was a
codegen comparison, not a throughput benchmark. No recursive implementation
was adopted.
