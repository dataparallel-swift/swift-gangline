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

The Linux wrapper runs natively on Linux and starts the pinned Noble container
from macOS through `scripts/run-linux.sh`. `SWIFT_IMAGE` overrides the container
image; `SWIFT_BUILD_CONFIGURATION` defaults to release. `SWIFT_SCRATCH_PATH`
overrides the build directory on either platform.
Container scratch paths are interpreted inside the container. See
[validation instructions](../docs/VALIDATION.md) for examples.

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
