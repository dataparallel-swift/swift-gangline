# Rank-two storage view fusion

The rank-two paired view can retain endpoint closures even when both endpoints
and the synchronous terminal are visible together. The same shaped buffer
sink used directly fuses. No representation or contract change was needed
for the [direct-sink alternatives](../Sources/Gangline/Gangline.docc/Articles/TerminalStorage.md#combine-into-existing-storage).

## Reproduce the codegen difference

The four external-client functions in
[Probes.swift](../Benchmarks/Codegen/Probes.swift) use a runtime row count and
eight columns. They require no SIMD storage, pointer rebinding, type erasure,
or concurrent backend. Run from the repository root:

```sh
scripts/run-linux.sh --swift 6.3.3 --scratch-path .build/perf19/633 \
  bash scripts/check-codegen.sh
scripts/run-linux.sh --swift 6.4.3 --scratch-path .build/perf19/643 \
  bash scripts/check-codegen.sh
```

In the generated `GanglineCodegen.ll`, compare
`visibleRankTwoBufferSink` with `visibleRankTwoViewSink`, and
`visibleRankTwoDirectCombiningScatter` with `visibleRankTwoViewScatter`.
The guard requires the two direct forms to expose their stores without
indirect calls, closure allocation or ownership overhead. The paired forms
report allocation and indirect-call sites without making the limitation a
test requirement.

On Noble AArch64, using the original paired-view implementation:

| Probe | Swift 6.2.4: allocation / indirect sites | Swift 6.3.3 and 6.4.3 |
|---|---:|---:|
| Direct buffer sink | 0 / 0 | 0 / 0 |
| Paired view sink | 4 / 1 | 4 / 8 |
| Direct combining scatter | 0 / 0 | 0 / 0 |
| Paired view combining scatter | 4 / 2 | 4 / 2 |

These are static call sites, not per-element counts. In the replacing sink,
the eight sites on 6.3.3 and 6.4.3 come from unrolling the eight-column loop.
The combining scatter calls the opaque read and write once each per element.

Optimised SIL on 6.3.3 shows the paired view built in an `alloc_stack`: the
two endpoint closures are partially applied and stored to separate fields,
then the whole view is loaded. The terminal projects the sink's `_consume`
from that loaded value rather than calling a visible closure partial apply.
The emitted thunk and context survive into LLVM IR.

## Aggregate expansion limit

The six-field aggregate expansion limit explains the difference. In the Swift
compiler, `shouldExpand` in `lib/SIL/Utils/InstructionUtils.cpp` compares
`TypeConverter::countNumberOfFields` with `MaxNumFieldsToExpand`. The count
includes each fixed array component as a separate field. A shape contributes
`Rank + 1` fields (extents and cached size) for positive ranks, and each
endpoint adds one closure. The paired view therefore has `2 * (Rank + 2)`
counted fields: six at rank one and eight at rank two. The limit is a
code-size heuristic, not a constraint on the Swift representation.

The stock 6.3.3 pass trace shows stores to both fields followed by a whole-view
load after `EarlyPerfInliner`. The slot survives successive `EarlySROA`,
`SROA` and dead-object passes. With `-Xllvm -enable-expand-all`, the first
`EarlySROA` after that inlining splits the slot. Disabling SROA only for the
probe still allows `Mem2Reg` to remove it with expansion enabled. Moving or
rerunning SROA alone would not bypass the limit.

Recompiling the unchanged client probes with `-Xllvm -enable-expand-all`
eliminates closure ownership, allocations and indirect calls in both
paired probes on 6.2.4, 6.3.3 and 6.4.3. The flag is an internal compiler option,
not a library build requirement. To test it in SwiftPM, add
`.unsafeFlags(["-Xllvm", "-enable-expand-all"])` to the `swiftSettings` of the
consumer target that builds and drains the view. The override applies to
the entire frontend invocation, including unrelated functions and any
inlined library code. It need not be applied to Gangline itself, but measure
its impact on the consumer before relying on it.

`-Xfrontend -disable-aggressive-reg2mem` also removes the indirect calls but
still leaves allocations in these probes on 6.2.4 and 6.3.3.

### Standard-library-only reproduction

[The two-file fixture](../Benchmarks/Codegen/StorageAggregate) isolates the
size difference without Gangline. In a Noble shell with Swift 6.3.3, run
from the repository root:

```sh
src=Benchmarks/Codegen/StorageAggregate
out=.build/storage-aggregate
mkdir -p "$out/slim" "$out/cached"
swiftc -O -parse-as-library -emit-module -module-name StorageAggregate \
  "$src/Endpoints.swift" -emit-module-path "$out/slim/StorageAggregate.swiftmodule"
swiftc -O -parse-as-library -emit-module -module-name StorageAggregate -D CACHED_SIZE \
  "$src/Endpoints.swift" -emit-module-path "$out/cached/StorageAggregate.swiftmodule"
swiftc -O -parse-as-library -emit-ir -I "$out/slim" "$src/Client.swift" -o "$out/slim.ll"
swiftc -O -parse-as-library -emit-ir -I "$out/cached" "$src/Client.swift" -o "$out/cached.ll"
swiftc -O -parse-as-library -emit-ir -I "$out/cached" -Xllvm -enable-expand-all \
  "$src/Client.swift" -o "$out/expanded.ll"
```

`directEndpoint` fuses in all three outputs. In `pairedEndpoint`, the cached
size variant has four closure allocation sites and eight indirect call sites
in the unrolled loop. The other two have neither.

## Downstream impact

A copy of the downstream SIMD-lane probe ran against the unmodified
paired-view implementation on the same Noble AArch64 host. It checks outputs against
the SIMD reference. The figures are best of 40, in ns/lane over 2^20 lanes;
they are a diagnostic, not portable throughput estimates.

| Kernel | 6.3.3 | 6.4.3 |
|---|---:|---:|
| Map into one explicit closure | 0.54 | 0.48 |
| Map into a view of rebound scalars | 1.65 | 5.38 |
| Three routed updates using one explicit closure per sink | 1.48 | 1.52 |
| Same three updates using combining views over rebound scalars | 10.11 | 10.21 |

Custom paired endpoints also retained overhead on both compilers. The
standalone codegen reproducer uses ordinary `Float` buffers to avoid relying
on the memory binding of a particular SIMD type.

## Changes tried on Swift 6.3.3

- Assigning the two fields without delegating, and building explicitly
  nonthrowing buffer closures, both retained the baseline allocation and
  indirect-call sites. The paired shape check and the raw helper forwarding
  are not sufficient explanations.
- `@frozen` alone, rank-two-specific initialisers, borrowing field access and
  tuple-backed storage all left the same sites. Forcing shape equality
  inline did not help and made the existing rank-one combining codegen check
  fail.
- Making both factories `@_transparent` removed the indirect calls in these
  small probes, but still left four allocations and ownership operations.
  That is not equivalent to the direct forms and was not retained.
- An initial two-module sketch using only `InlineArray`, typed closures and
  a paired struct fused. It had six counted fields; the follow-up fixture
  adds the cached sizes to cross the limit.

No experiment that regressed the rank-one path or changed the public layout
was retained.

## Shared-shape prototype

A scratch implementation kept one shape and two closure fields instead of
two complete endpoints. It reconstructed `source` and `sink` on demand;
custom-endpoint initialisation wrapped the supplied endpoints and the combining
sink captured the two actions separately. This version needs no new Core
API. It has five counted fields at rank two and fuses both paired probes
under default optimisation on all three toolchains. The simple rank-one
combining fixture still fuses.

The downstream comparison rebuilt identical client sources against the
stock and compact views. A separate build enabled expansion only in the
consumer. Best-of-40 timings in ns/lane:

| Swift | Operation | Stock | Expand-all control | Shared shape |
|---|---|---:|---:|---:|
| 6.3.3 | Shaped view sink | 1.61–1.76 | 0.60–0.68 | 0.59–0.70 |
| 6.3.3 | Shaped view combining scatter | 9.81–10.83 | 4.34–5.82 | 4.33–5.87 |
| 6.4.3 | Shaped view sink | 6.05 | 0.54 | 0.54 |
| 6.4.3 | Shaped view combining scatter | 10.84 | 1.78 | 1.77 |

Both experiments eliminate all six indirect calls and twelve closure
allocation sites from the Swift 6.3.3 combining scatter. Checked coordinate
conversion in the shaped buffer endpoint is still present where the
compiler cannot prove the routed bounds. The rank-one and direct rank-two
reverse controls timed slower in both altered 6.3.3 builds, but their
disassemblies match apart from relocated address operands. The linked
addresses differ, so these runs cannot establish a rank-one throughput
regression in the prototype or justify a parity claim.

The shared-shape layout is a source workaround, not a general compiler
fix. In a separate external client on 6.3.3, the prototype adds two
allocation sites to pairing opaque custom endpoints. Extracting either
endpoint from a view supplied by the caller adds one site per getter.
Stock pairing and projection have none. A source change should avoid
that cost or explicitly deal with the trade-off; higher ranks can also
exceed the same limit. For a compiler solution, start with the standalone
fixture and a bounded exception for local aggregate construction rather
than raising the global limit.
