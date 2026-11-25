# Reduction Orchestration and Allocation Investigation

The historical names `reduceTree` and `reduceChunks` below now correspond to
`reduceAll(..., strategy: .tree, ...)` and
`reduceAll(..., strategy: .chunked(chunkCount: k), ...)`. The rename left
grouping unchanged; the strategy also supplies `scratchCount(for:)`.

> Subsequent client-adapter specialisation removes the earlier full-program
> chunk gap. Measurements below precede that change; see the follow-up at the
> end before interpreting them as current limits of the upstream implementation.

## Counted rows in chunked reductions

The `reduction shaped /` cases use rank-two and rank-three raw-buffer Pulls
with asymmetric, odd-width shapes. The serial library and flat-buffer loops
use identical grouping, initial values and scratch layout. Inputs and working
buffers are preallocated, and every timed result is checked against an exact
integer-valued sum. Run them with:

```sh
scripts/run-benchmarks-linux.sh --filter 'reduction shaped /' --samples 31
```

On Noble AArch64 the following are median ns/element, across three process
medians of 31 samples. The baseline uses the original traversal; the intermediate had the
checked decoder and Seq traversal changes but not the counted chunk fold.
This table captures the initial counted fold; the local-loop recheck follows.

| Swift | Chunked input | Clean | Decoder/Seq only | Counted fold | Flat control |
| --- | --- | ---: | ---: | ---: | ---: |
| 6.2.4 | 2D | 1.032 | 0.831 | 0.584 | 0.574 |
| 6.2.4 | 3D | 1.674 | 1.621 | 1.237 | 0.569 |
| 6.3.3 | 2D | 1.070 | 0.897 | 0.582 | 0.572 |
| 6.3.3 | 3D | 2.110 | 1.822 | 0.589 | 0.569 |
| 6.4.0 | 2D | 1.992 | 2.000 | 0.556 | 0.573 |
| 6.4.0 | 3D | 2.387 | 2.234 | 1.691 | 0.580 |

The fold decodes each chunk's start once and carries between counted row runs
instead of decoding every offset. It keeps the original chunk boundaries,
left-to-right grouping and checked endpoints. A separate trial reused each
tree pair's first coordinate to avoid a second decode. It helped some 3D
cases but regressed the 2D tree on 6.2.4 and 6.3.3; the existing tree
implementation was retained. Timing alone does not identify the cause of the
remaining 6.4.0 gaps.

The helper takes explicit chunk bounds and keeps a direct ordinal path at rank
one. In focused alternating Swift 6.2.4 runs, a first refactor measured 0.622
against a 0.586 ns/element baseline; the direct path measured 0.583 against
0.577 in a second run. The raw loop was about 0.579 in each run.

### Local row loop

The implementation now keeps traversal inside the chunk fold rather than
calling a Core callback helper. Alternating old and new release binaries on
the same Noble host gave the following medians of three 31-sample processes
(ns/element). The matched flat control is from the local-loop binary.

| Swift | Input | Core helper | Local loop | Flat control |
| --- | --- | ---: | ---: | ---: |
| 6.2.4 | 2D | 0.522 | 0.542 | 0.522 |
| 6.2.4 | 3D | 1.074 | 1.099 | 0.506 |
| 6.3.3 | 2D | 0.519 | 0.527 | 0.504 |
| 6.3.3 | 3D | 0.521 | 0.517 | 0.501 |
| 6.4.0 | 2D | 0.551 | 0.535 | 0.522 |
| 6.4.0 | 3D | 1.561 | 0.531 | 0.510 |

Moving the loop did not change grouping, partitions or checked indexing.
The Swift 6.4.0 rank-three result was near the control in this fixture after
the rewrite. This is not evidence of general endpoint fusion on 6.4.

## Method

On 29 October 2026, an external benchmark isolated reduction overhead from the surrounding differentiation program.

Reproduced on stock Swift 6.3.3, Noble Linux/AArch64 through Podman, 16 active
logical processors. Timing and allocation runs are separate. No builds or other
validation jobs overlapped sibling timing samples. Sibling sources were not
edited; only generated `.build` outputs were produced. Before/after snapshots
are retained under upstream `.build/reduction-diagnostic/`.

The isolated probe constructs inputs, runtime-selected Pulls and initialised
scratch outside measurement. Identity, square and gather stages compare exact
tree/chunk grouping with loops and require exact results. Ten warmups precede
51 samples in each of three rounds, with alternate round order reversed.
Tables pool the 153 uninstrumented samples. Allocation runs count glibc calls
on the execution thread and pass the supplied 95-call positive control; these
are neither byte counts nor a complete allocation audit.

Full programs use 21 samples in each of two reversed-order rounds and include
workspace allocations. Tree and 16-chunk variants remain distinct numerical
policies. Do not subtract isolated stages from full-program timings or use
instrumented timing samples as ordinary timings.

## Changes

- `reduceTree` produces only its first level from the original source. Later
  backend passes read/write stable scratch endpoints using captured region
  offsets, rather than rebuilding sliced Pulls, shifted Pushes and a changing
  producer graph for every level.
- `reduceChunks` folds partials directly inside its scalar backend body,
  without slice/flatten/failure wrappers or a final intermediate Pull.
- Both final backend bodies combine the initial result and consume the supplied
  sink directly. Pass counts, error origins, completion barriers, grouping,
  workspace layout and public signatures are unchanged.
- A private rank-aware first-level input helper avoids rank-one remainder work.

There is no reassociation, unchecked buffer access, algorithm switching or
bypass of the backend's scalar launch. Observed zero allocations do not imply
that arbitrary producers, sinks, element types or backends cannot allocate.

## Isolated Results

Median microseconds at 65,536 elements:

| Stage | Before | Direct backend bodies | Matched raw loops after |
| --- | ---: | ---: | ---: |
| Identity tree | 932.040 | 137.916 | 40.458 |
| Square tree | 992.790 | 322.332 | 42.583 |
| Gather tree | 1118.748 | 390.124 | 47.792 |
| Identity chunks, 16 | 131.083 | 145.374 | 31.458 |
| Square chunks, 16 | 305.458 | 334.207 | 32.833 |
| Gather chunks, 16 | 290.874 | 290.624 | 33.959 |

The tree materially improves. There is **no demonstrated large-input chunk
timing improvement** here: removing allocations alone does not remove opaque
source-access cost. Cross-run noise/codegen differences do not establish stable
small chunk gains/losses.

Observed isolated allocation calls become **zero** for both algorithms across
all three source kinds, sizes 1,024/65,536 and chunk counts 1/16/256. Before, tree
records 49/73 calls respectively and chunks eight. Controls also record zero.

The hybrid retains the same stored Pull for its first level and uses direct
scratch loops thereafter. After the rewrite it measures 170.707/374.082/431.290
us for identity/square/gather, versus library 137.916/322.332/390.124. The tree
now matches or beats this source-access control, not the raw-array control.
Runtime-selected closures are distinct from statically visible producers.

## Visible-Source Control

The maintained `reduction serial` group compares exact grouping, common
preinitialised input buffers and reused scratch without task dispatch. Release
medians of 31 samples at 1,048,576 elements, ns/element:

| Algorithm | Library | Matched raw loop |
| --- | ---: | ---: |
| 16 chunks, Seq | 0.538 | 0.533 |
| Adjacent-pair tree, Seq | 0.508 | 0.429 |

The concrete visible chunk terminal reaches the matched loop in this run;
tree retains a smaller residual gap. No portable timing threshold is asserted.
External-client `visibleSynchronousChunkReduction` and
`visibleSynchronousTreeReduction` IR fixtures expose the fold with no indirect
calls, closure allocations or ownership calls on stock 6.2.4/6.3.3.

Swift 6.4 retains generic buffer endpoint reabstraction thunks and eleven
closure allocations per fixture. Codegen checks explicitly report and cap
that ceiling, not claim fusion. Explicit `throws(Failure)` annotations removed
some conversion layers but did not restore fusion; this trial is not retained.
Swift 6 language mode alone did not fix it. Recovering fusion requires weighing the
tradeoff against reintroducing duplicated nonthrowing initialiser bodies.

## Par Sanity Check

The final stock 6.3.3 `reduction chunks` rerun at 16 chunks reports
0.457 ns/element library, 0.133 raw TaskGroup and 0.256 hand-written Pull, versus
the previous 0.461/0.137/0.264 run. This does not demonstrate a chunk throughput
gain or regression. Tree/Par/reused separately reports 2.478 ns/element versus
the earlier 3.510; these are cross-run diagnostics, not an isolated effect size.
Artifacts: `.build/reduction-diagnostic/par-chunks.log` and `par-tree.log`.
Par still needs the separate capture-fusion work; do not extrapolate the Seq
same-thread allocation audit to child-task/backend allocations.

## Complete Program

Median uninstrumented microseconds at 65,536 elements, 42 samples per row:

| Implementation | Primal | Forward | Reverse | Value-and-gradient |
| --- | ---: | ---: | ---: | ---: |
| Tree before | 2390.038 | 2619.703 | 1307.497 | 4031.847 |
| Tree after | 853.038 | 927.017 | 484.498 | 1490.390 |
| Matched tree loops after | 236.125 | 240.561 | 327.686 | 641.956 |
| Chunks before | 739.832 | 883.852 | 361.500 | 1287.789 |
| Chunks after | 724.476 | 853.913 | 358.978 | 1272.162 |
| Matched chunk loops after | 230.270 | 243.791 | 265.519 | 559.936 |

Tree value-and-gradient is about 2.7x faster than before; chunk timings are
substantially unchanged. **Neither complete Gangline program matches its loop
control.** Stored producers, materialisation and other stages still need separate
investigation. Zero isolated reduction allocations do not explain all elapsed
time or establish allocation-free whole programs.

Full-call counts (primal/forward/reverse/combined) become **9/9/6/15** for both
algorithms. Before: tree **155/155/79/234**, chunks **25/25/14/39**. Raw controls
remain **2/2/4/6**. These are directly observed whole-call counts, not subtraction
of separately measured stages.

## Reproduction and Evidence

The external benchmark is not included in this repository. Historical logs were retained under `.build/reduction-diagnostic/`:
`before/`, `direct-final/` (chunk-final-only experiment) and `direct-passes/`.
Each contains isolated `timings.jsonl`/`allocations.jsonl`; whole-program records
use `full-*` names. `serial-visible.log` contains the separate serial control.

Upstream commands:

```sh
python3 scripts/summarize-reduction-probe.py PATH/TO/timings.jsonl PATH/TO/allocations.jsonl
scripts/run-benchmarks-linux.sh --filter 'reduction serial' --samples 31
scripts/check-linux.sh --scratch-root .build/reduction-optimization-checks tests codegen asan tsan
scripts/check-linux.sh --swift 6.2.4 --scratch-root .build/reduction-optimization-checks tests codegen -- --filter ReductionTests
scripts/check-linux.sh --swift 6.4.0 --scratch-root .build/reduction-optimization-checks tests codegen -- --filter ReductionTests
```

The summary helper excludes audit-run timings and reports pooled medians;
time fields are converted to microseconds. Audit control remains the sibling
script's responsibility.

The historical results were measured with the direct scratch passes and final fold described above.

The names below identify the measured snapshots. Live algorithm files are now
`Sources/Gangline/Collectives/Reduce/ReduceTree.swift` and `ReduceChunks.swift`
in the same directory; the recorded historical hashes are not rewritten for
subsequent naming or source cleanup.

Measured SHA-256:

| Final input | SHA-256 |
| --- | --- |
| Upstream Reduce.swift | `c4512e9420d545c6ead3a26733402198dbd9384ce37f506d9b61c2e819ee9c1f` |
| Upstream ReduceChunks.swift | `ecf33f2b7f40ce678ae5a8f444642e8c1634f3460fc728d5ebf4d45f3a705dd1` |
| Sibling ReductionProbe/main.swift | `dc80fc7d15461aa5f3fa68f1b0c458c4db0641cea538504e90aa2eaee41a884e` |
| Sibling ChunkedProgram.swift | `46c55102f38820c751452d9b4b70de3a770ceaf1fcf575a8b252e4d30fa07ca2` |

Correctness gates retain grouping, odd carry, nonidentity seeds, ranks 0-3,
source visit counts, nontrivial cleanup/reuse, typed error origins and joins.
Stock 6.3.3 full release/ASan/TSan suites pass 228 tests; 6.2.4/6.4.0 reduction
filters pass 32. No upstream compiler changes were needed for this orchestration
improvement. The separate Par capture/codegen investigation remains active.

## Follow-Up: Client Adapter Specialisation

Reviewed the sibling's `docs/REDUCTION-SPECIALIZATION.md`, adapter sources,
controlled SpecializationProbe and retained IR summary. These are reported
sibling results, not an independently repeated upstream timing run.

The source change is `@inline(__always)` on the two small storage adapters
`upstreamTreeSum` and `upstreamChunkSum`, not an upstream terminal change.
It preserves visibility of the caller's concrete producer through nested scoped
buffer closures. Merely eliminating allocations, or even inlining the outer
helper while leaving its nested closures outlined, did not establish fusion.

In two complete-program runs at 65,536 elements, tree/control combined times
are 702.14/655.44 and 694.77/648.96 us; chunks/control are 540.89/588.64 and
534.14/557.89 us. Chunk parity is reproduced, not a portable speedup claim.
Full-call allocation counts now match controls at 2/2/4/6. The previous
9/9/6/15 allocation counts and large chunk gap above describe the old adapters,
not an inherent limit of Array ownership, explicit differentiation or reductions.

The controlled Array/buffer versus visible/opaque probe supports that
interpretation: all six visible concrete functions have zero indirect call
sites. Visible Array identity/square match loops and gather is close; visible
buffer inputs are not required for parity. Some outer Array ownership calls
remain without causing the previous large throughput gap. Deliberately opaque
reducers retain per-element source calls; they remain useful negative controls,
not representative of every unannotated helper.

The remaining approximately 7% is **whole-program tree versus its matched tree
control**, not an isolated reduceTree measurement or tree versus chunks.
Different tree/chunk grouping remains intentional. Bounds/overflow checks,
first/later-level specialisation, alias analysis and vectorisation are candidates
for investigation, not established explanations. The Swift 6.4 endpoint issue is separate. Serial results
do not settle Par task capture, async boundaries or GPU/compiler-AD lowering.
