# Reduction Benchmark Baseline

## Run Conditions

Measured on 2026-10-21 using the method-only public tree reduction and the
cross-module benchmark package. Linux Swift 6.3.3 Noble aarch64 container,
16 reported logical processors, 1,048,576 Double elements, nine timed samples
per case. Results below are medians in nanoseconds per element. All deterministic
result checks passed.

```sh
scripts/run-benchmarks-linux.sh --filter 'reduction /' --samples 9
```

No other agent validation jobs ran alongside this measurement. The host was not
otherwise isolated or controlled; these are machine-local observations, not
portable thresholds or a pre/post comparison of API promotion.

## Measurements

| Case | ns/element |
| --- | ---: |
| Direct generated-input serial loop | 0.569 |
| Direct buffer serial loop | 0.501 |
| Direct Pull-buffer serial loop | 0.512 |
| Tree Seq, allocated scratch | 11.064 |
| Tree Seq, reused scratch | 10.877 |
| Tree Par, allocated scratch | 4.523 |
| Tree Par, reused scratch | 3.188 |
| Generated-input task group, 1 chunk | 0.579 |
| Generated-input task group, 8 chunks | 0.144 |
| Generated-input task group, 16 chunks | 0.153 |
| Generated-input task group, 32 chunks | 0.131 |
| Generated-input task group, 128 chunks | 0.225 |
| Generated-input task group, allocated partials | 0.127 |
| Task-returned partials, 16 tasks | 0.157 |
| Captured Pull iota, 16 tasks | 0.270 |
| Buffer-backed task group, 16 tasks | 0.140 |
| Plain element closure | 0.159 |
| Plain index closure | 0.165 |
| Flattened closure pipeline | 0.169 |
| Mapped Pull, direct tasks | 1.893 |
| Mapped Pull, chunk-body helper | 2.186 |
| Task-group Pull method | 0.384 |
| Task-local Pull buffer | 0.149 |
| Task-group bulk closure | 0.143 |
| Captured Pull buffer, 16 tasks | 0.261 |

Generated-input cases compute Double(offset + 1) inside the loop. Buffer-backed
cases read prepopulated input. Allocated cases include their workspace allocation
and teardown. Task-returned partials are combined in completion order rather
than fixed chunk order, so they are a transport probe, not an implementation of
the fixed-tree contract. The filtered run does not include the separate size
sweep or empty-task-group overhead case.

## Interpretation

The tree is a portable reference strategy rather than an efficient CPU sum.
With reused scratch, Seq is about 19 times slower than the generated-input serial
loop. Par is about 3.4 times faster than Seq but about 24 times slower than the
32-chunk generated-input probe. The buffer-backed chunked fold is about 3.6
times faster than the buffer-backed serial fold.

These observations support a separately selected chunked CPU reduction, with
its own workspace needs and operand grouping. They do not justify silently
changing reduceTree's documented tree. Differences between task counts or
allocated/reused medians in a single run do not isolate allocator or scheduler
costs.

The mapped Pull pipeline is about 11 times slower than its equivalent flattened
closure chain. The chunk-body helper does not close the gap. This agrees with
the historical [task-boundary fusion investigation](TASK-BOUNDARY-FUSION.md):
an efficient chunked algorithm and propagation of concrete producer graphs
across escaping task closures are separate concerns.

## Public Chunk Reduction (2026-10-29)

The chunked strategy of `Pull.reduceAll` exposes balanced contiguous chunk folds with explicit
chunk count, reusable initialised O(k) scratch and a final scalar sink. It does
not change the tree strategy. The initial result is incorporated once in the final
ordered fold, not once per chunk. The caller selects the strategy explicitly.
The [reduction guide](../Sources/Gangline/Gangline.docc/Articles/Reductions.md)
owns usage, grouping and failure contracts.

### Reproduce

```sh
scripts/run-linux.sh --log .build/chunk-reduction-stock-benchmark.log \
  --scratch-path .build/linux/chunk-reduction-benchmarks \
  scripts/run-benchmarks-linux.sh --filter 'reduction chunks' --samples 31
scripts/run-benchmarks-linux.sh --smoke --filter 'reduction chunks'
```

Linux AArch64 Noble, 16 active logical processors, release, 1,048,576
preinitialised Double values, reused scratch, median of 31 samples. Each case
checks the exact sum. The raw and Pull controls use one explicit TaskGroup and
fold partials directly in the caller. The library uses Par for the intermediate
pass and the final scalar sink, including that additional launch's overhead.
The grouping differs around zero/first elements, which does not change this
exactly representable input's sum. Case order is fixed, with per-case warmup;
these are machine-local diagnostic medians, not portable thresholds.

| Requested chunks | Stock 6.3.3 library | Raw TaskGroup | Pull TaskGroup |
| ---: | ---: | ---: | ---: |
| 1 | 3.019 | 0.532 | 1.368 |
| 8 | 0.478 | 0.132 | 0.250 |
| 16 | 0.461 | 0.137 | 0.264 |
| 32 | 0.364 | 0.123 | 0.235 |
| 128 | 0.423 | 0.200 | 0.277 |

All values are ns/element. The maintained tree/Par/reused case separately
reported 3.510 ns/element. That tree case generates its input rather than
reading a buffer and uses its default context; it is an algorithm-level
reference, not a controlled one-variable comparison. The chunk implementation
is substantially faster, but **Par does not yet match hand-written throughput**.

The 4,096-element smoke sweep passes all result checks but is launch dominated;
more tasks are not uniformly better. Empty/singleton/uneven shapes, rank 0-3,
single-use source visits, nonidentity initial results, exact grouping, typed
source/combine/sink and backend failures, nontrivial cleanup, scratch reuse and
cancellation are correctness-tested independently. Full release and targeted
ASan/TSan runs pass on stock 6.3.3.

### Orchestration Follow-Up

The subsequent sibling-inspired rewrite removes intermediate source/sink
reconstruction from tree passes and the chunk final pass. The
[allocation investigation](REDUCTION-OPTIMIZATION.md) owns its newer measurements,
source fingerprints, matched serial controls and full-program evidence. Earlier
tables above predate this rewrite; do not use them as current orchestration
measurements. Prepared Seq reductions now eliminate scaffolding allocations on
6.2/6.3, but stored-producer and Par fusion remain separate performance questions.
