# Gangline Benchmarks

This nested package keeps performance probes outside Gangline's public package
graph while preserving a real external module boundary.

Run the full release suite with:

```console
scripts/run-benchmarks.sh
```

Use `--smoke` for a small correctness-oriented CI pass. Every case validates a
deterministic result before reporting median nanoseconds per element. Timings
have no pass/fail thresholds because scheduler, machine, and toolchain variance
make them unsuitable as portable correctness assertions.

The matrix compares a direct loop with visible one- and four-map pipelines, an
adjacent concrete-versus-generic `Seq` specialization pair, an opaque
cross-module pipeline, ranks one through three, reshape, bitwise and nontrivial
`Array` materialization, and light and heavier work on `Seq` and `Par`. The
generic helpers require `Backend.Failure == Never`, preserving the nonthrowing
terminal overload used by both included backends.

Run the structural optimized-code checks separately:

```console
scripts/check-codegen.sh
```

Those checks compile stable `@_cdecl` probes to LLVM IR. They require
`Index<2>` to use scalar arguments both visibly and across an opaque module
boundary, and require a visible pointwise chain to contain no indirect closure
call or closure allocation. The opaque-pipeline result is diagnostic only.
