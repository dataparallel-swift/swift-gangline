# Validation Script Layers

This page explains how the validation scripts fit together. For commands,
prerequisites, overrides and CI matrices, use [Local and CI Validation](VALIDATION.md).

## Call graph

```text
GitHub Actions Linux jobs
  check-linux.sh
    [macOS only: extract-snippets.sh before the docs check]
    run-linux.sh
      Linux: execute command directly
      macOS: Podman -> execute command on Linux
        test-linux.sh / build-linux.sh
        test-asan-linux.sh / test-tsan-linux.sh
        run-benchmarks-linux.sh
        test-consumers.sh
        check-codegen.sh
          check-index-codegen.sh
            capture-index-baseline.sh --build-only
            check-index-pipeline-ir.sh
        check-docs-linux.sh

Direct Linux leaf on macOS
  run-linux.sh -> same leaf on Linux -> SwiftPM

check-macos.sh
  preflight.sh -> format.sh / lint.sh
  debug SwiftPM tests / test-macos.sh (release)
  test-consumers.sh / check-codegen.sh / run-benchmarks-macos.sh

build-docs.sh [--serve]
  native Xcode tools -> merged archives / HTML / optional preview server
```

The leaves listed under the runner are alternative dispatched commands, not a
sequence. The workflow runs the shell regressions and preflight separately
from the Linux test matrix and defines native macOS and documentation jobs.
Consumer and codegen scripts are
host-native tools: invoke them through the runner for Linux execution from macOS.
The strict docs leaf performs its own host extraction/path translation when
called directly from macOS. Re-entry terminates at the Linux branch; a leaf never
calls the aggregate check.

## Policy ownership

| Layer | Responsibility |
| --- | --- |
| Hosting YAML | Toolchain/architecture matrices, provisioning, job timeout, artifact retention |
| `check-linux.sh` | Check selection/order, per-toolchain/check scratch and logs, warnings-as-errors for ordinary builds/tests, serial TSan test scheduling |
| `run-linux.sh` | Host/container choice, image selection, mount and environment forwarding, optional command logging |
| Build/test/benchmark leaves | SwiftPM command, standalone configuration/scratch defaults, argument forwarding |
| Sanitiser leaves | Sanitiser flag, debug default, stress-iteration default, ASan XCTest compatibility workaround |
| Consumer/codegen checks | External-package and generated-code assertions, specialised scratch subdirectories |
| Documentation tools | Snippet extraction, fresh symbol graphs and archives, strict conversion or native preview |

For aggregate checks, configuration is explicit: ordinary build/tests use the
selected configuration; consumers, docs and sanitisers use debug; codegen and
benchmark smoke use release. Standalone defaults are intentionally independent:
ordinary Linux leaves default to release, sanitisers to debug, while consumer
builds use SwiftPM's debug default. The generic runner assigns neither a default
configuration nor a scratch path, so it does not erase these distinctions.

The common `SWIFT_SCRATCH_PATH` takes precedence over legacy consumer/codegen
overrides. The orchestrator passes it once through the runner, rather than
translating it again for those leaves. Individual scripts still own legacy
fallbacks and standalone defaults. Native macOS test and sanitiser commands keep
their existing host-specific conventions.

## Retained boundaries

The small build/test/sanitiser/benchmark entry points remain useful direct
commands. Their repeated root-directory and host-dispatch prologues are plumbing,
not competing implementations of option parsing or backend policy. Replacing
them with a sourced shell framework would add indirection for little benefit.
Serial TSan suite scheduling belongs to the aggregate check; a direct sanitiser
call can deliberately select different test scheduling. Backend task work remains
concurrent in either case.

The runner and aggregate check both offer logging for different scopes: one
arbitrary command versus a separately named log for each check. The aggregate
does not enable runner logging too, avoiding double capture. Both preserve
failure status with `pipefail`; checks stop after the first failure.

Codegen's nested scripts separate constructor/ABI checks, reproducible IR capture
and workload assertions. The capture command also serves manual benchmark
comparison, while the aggregate uses build-only capture without timing samples.
These are reusable operations rather than duplicate gates.

Strict Linux documentation validation and native Xcode HTML preview share graph
emission mechanics, but intentionally differ in tools, warnings policy, snippet
preparation and final outputs. They are not interchangeable aliases. A shared
cross-platform DocC framework is not justified by this bounded audit; retain
their explicit flows and regression coverage rather than coupling preview to
Linux provisioning.

## Regression boundaries

`scripts/tests/validation-scripts.sh` uses fake native/container tools to check
option validation, leaf defaults/overrides, quoted argument forwarding, scratch
isolation, logging and failure propagation without downloading toolchains.
Its nested `validation-defects.sh` covers expected compiler diagnostics, source
verification, macOS helper compatibility and failed-check artifact retention.
Mocks establish dispatch contracts, not actual compiler or sanitiser behaviour;
representative real Linux checks remain necessary after changing those paths.
