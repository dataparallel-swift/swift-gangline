# Index wrapper accessor ablations

Follow-up adoption retains these accessors, omits ordinary literal conformance,
and adds rank-zero through rank-three constructors. The strict workload check
is now invoked by the standard CI codegen entry point on 6.2.4/6.3.3/6.4.0.
The [usage guide](../Sources/Gangline/Gangline.docc/Articles/ShapesAndIndices.md)
and [architecture](ARCHITECTURE.md#index-representation) own the selected API
and rationale; the sections below preserve the experiment and its then-open
decisions.

## Question and result

Can source-level changes recover the Swift 6.4 fusion lost by the initial
Index wrapper, without an upstream fix?

**Yes, for the measured workloads.** Forwarding component access through
`_read` / `_modify`, instead of ordinary `get` / `set`, recovers the loops and
removes the large 6.4 throughput regression. No forced-inlining annotation or
public API change beyond the existing candidate is needed:

```swift
@inlinable
public subscript(axis: Int) -> Int {
    _read { yield _components[axis] }
    _modify { yield &_components[axis] }
}
```

These accessors forward a read or mutable access to the underlying component.
The experiment isolates accessor implementation as a sufficient source-level
remedy; it does not identify the precise optimiser pass responsible for the
get/set regression. We should not infer that wrapper layout inherently needs
extra storage, nor that error-convention changes are required.

## Matrix (2026-11-13)

Base: the original InlineArray representation plus the wrapper candidate and its benchmark fixture.
Official Swift 6.4.0 Noble image (`swift-6.4-RELEASE`), AArch64 Linux under
Podman, 16 guest processors. Each variant was changed independently in a
disposable copy under `.build/index-ablation-6.4/workspace`, starting from its
saved base. The working-tree candidate was not used as a scratch editing area.

Builds and optimised same-source IR inspection completed before sampling.
Counts below are **static call sites per synchronous library function**, summed
across its coordinate/routing branches, not allocations per iteration or run.
Both rank-two and rank-three callers have the same counts in this matrix.

| Variant / artifact label | Heap sites | Out-of-line drain calls | Result |
| --- | ---: | ---: | --- |
| `wrapper-control`: unchanged get/set candidate | 4 | 1 | Lost fusion reproduced |
| `shape-direct`: original validation body in InlineArray Shape initialiser | 4 | 1 | No recovery |
| `axes-index`: transpose axes back to Index | 4 | 1 | No recovery |
| `source-typed-never`: explicitly typed source closures | 4 | 1 | No recovery |
| `source-general-init`: generic helper forces general typed initialiser | 5 | 1 | Extra closure; no recovery |
| `produce-inline`: force-inline only produce(at:) | 4 | 1 | No recovery |
| `routing-inline`: force-inline Pull transpose and reverse constructors | 4 | 1 | No recovery |
| `forwarding-accessors`: only _read/_modify | 0 | 0 | Fused loops and arithmetic |
| `explicit-never-adapter`: explicit Swift closure in nonthrowing initialiser | 4 | 1 | No recovery |
| `alias-adapted-control`: alias with candidate Shape/transpose adaptations | 0 | 0 | Fused, independently supporting adaptation controls |

For `shape-direct`, `Shape(extent:)` delegates to the InlineArray initialiser
instead of the reverse; validated storage/count semantics are unchanged.
For `source-general-init`, the helper is generic over Failure and accepts a
typed-throwing producer, so overload selection happens before specialisation.
The adapter variant assigns `{ index throws(Never) in produce(index) }` instead
of implicit function conversion. The alias-adapted control adds an identity
InlineArray initialiser solely to support the candidate's `Index(extent)` calls.

The fused functions have zero IR stack slots, heap sites, drain calls, source
producer calls and indirect calls, with visible floating-point arithmetic
(seven fadds for rank two, eleven for rank three, including both branches and
the checksum). These are caller IR properties, not a whole-program allocation
audit. Parallel launches still allocate runtime/task state as before.

## Checks and reproduction

```sh
scripts/run-linux.sh --swift 6.4.0 bash scripts/probe-index-ablation.sh prepare
# Apply one variant in the printed disposable workspace, then:
scripts/run-linux.sh --swift 6.4.0 bash scripts/probe-index-ablation.sh build LABEL
```

The workspace must be new. Restore its files from the saved `base` between
variants; the helper deliberately does not silently reset experimental edits.
Captures retain producing source snapshots, executable/hash, compiler/build
metadata and IR. Later captures also include source diffs against the saved
base. The first three captures predate that diff addition but retain snapshots.

The analyser extracts the two synchronous workload function bodies and reports
caller-local counters. A strict mode asserts fusion, rather than just reporting:

```sh
bash scripts/check-index-pipeline-ir.sh CAPTURE --require-fusion
```

This assertion passes the final candidate on 6.2.4/6.3.3/6.4 and rejects both
the old wrapper control and the previous partial terminal-inline workaround.
The latter is rejected for its rank-three stack slots, allocation and producer
call, despite recovering the rank-two case. Absence of indirect calls in a
caller with an out-of-line drain is not evidence that its callees are fused.

The strict assertion is available for regression checking; integration into
the standard CI codegen entry point remains part of the final adoption
slice. Existing constructor guards alone are insufficient.

## Throughput confirmation

After the IR checks, the root candidate received only the accessor change and
was rebuilt on all three stock compilers. The benchmark source files remained
identical to the retained alias snapshots. For each compiler, five rounds
alternate alias/wrapper process order, with 31 samples per case per process.
No builds/tests/other benchmarks overlap sampling. Full output is checked
outside timing. No affinity or allocator settings are changed.

**Median of five process medians, ns/element; cells are alias / forwarding wrapper.**

| Case | Swift 6.2.4 | Swift 6.3.3 | Swift 6.4 |
| --- | --- | --- | --- |
| 2D coordinates, Seq | 1.062 / 1.090 | 1.087 / 1.050 | 1.021 / 1.020 |
| 2D coordinates, Par | 0.741 / 0.720 | 0.745 / 0.776 | 0.729 / 0.723 |
| 2D routing, Seq | 1.193 / 1.210 | 1.238 / 1.193 | 1.055 / 1.038 |
| 2D routing, Par | 1.861 / 1.760 | 1.556 / 1.575 | 1.536 / 1.531 |
| 3D coordinates, Seq | 1.570 / 1.572 | 1.581 / 1.593 | 1.539 / 1.557 |
| 3D coordinates, Par | 0.793 / 0.760 | 0.756 / 0.749 | 0.738 / 0.755 |
| 3D routing, Seq | 1.642 / 1.662 | 1.676 / 1.660 | 1.635 / 1.645 |
| 3D routing, Par | 1.901 / 1.937 | 1.883 / 1.897 | 1.867 / 1.887 |

This resolves the large 6.4 failure; it is not a proof of exact universal parity.
All library process ranges overlap between alias and wrapper in these runs.
The earlier 6.3.3 rank-three Par slowdown does not recur (0.756 / 0.749, ranges
0.741-0.768 / 0.744-0.807). Some other medians differ by a few percent in either
direction, and parallel raw controls still have outliers. No precise compiler
ranking or hardware-ceiling claim follows from this small VM experiment.

Root captures: `.build/index-wrapper-forwarding-VERSION/capture/`.
Comparisons: `.build/index-comparison-forwarding-6.2.4/`,
`.build/index-comparison-forwarding-6.3.3/`, and
`.build/index-comparison-forwarding-root-6.4.0/`.
An initial independent clone comparison is retained at
`.build/index-comparison-forwarding-6.4.0/` and supports the same conclusion;
the table uses the root captures consistently.

| Compiler | Root forwarding executable SHA-256 |
| --- | --- |
| 6.2.4 | `5d5d4e75c435fb4997ea1dc1a9afea9ed4ebbc6588eadcd5649d76824d3f2cf8` |
| 6.3.3 | `9cb91970c9bf96bc3ae00b326186e856b0badbea277d693eadadf87b81486e8f` |
| 6.4 | `73ff3e3b2b684387117630e1eb4a9a693af57e1a7937dd59531ca70283d04a38` |

## Validation and remaining decisions

All 232 release tests pass on each compiler. The full 6.3.3 ASan and TSan runs
also pass, with the sanitiser scripts requesting 1,000 backend conformance
iterations. TSan reports no race warnings.
Tests include direct inout mutation through the forwarding accessor and copy
independence. Logs use `.build/index-wrapper-forwarding-tests-VERSION.log` and
`.build/index-wrapper-forwarding-asan.log` and
`.build/index-wrapper-forwarding-tsan.log`. Pinned Linux format/lint and host
shell/diff checks pass. The aggregate preflight still needs rg in the stock
container, as noted in the baseline report.

Ordinary literal construction on 6.2 remains a separate limitation: the existing
opaque bare-literal temporary-storage guard still fails, without being relaxed
(`.build/index-wrapper-forwarding-codegen-6.2.4.log`). Static length checking,
literal policy and CI integration remain separate decisions. They are not
reasons to discard this accessor fix or to require an upstream compiler change
for the demonstrated multidimensional fusion problem. The candidate remains
uncommitted; no forced-inline diagnostics were retained.
