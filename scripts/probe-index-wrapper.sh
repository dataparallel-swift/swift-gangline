#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH="${SWIFT_SCRATCH_PATH:-${ROOT_DIR}/.build/index-wrapper}"
mkdir -p "${SCRATCH}/cache"
swiftc --version
flags=(-swift-version 6 -O -parse-as-library -module-cache-path "${SCRATCH}/cache")
swiftc "${flags[@]}" -module-name IndexWrapperFixture \
  -emit-module -emit-object \
  "${ROOT_DIR}/Benchmarks/Codegen/IndexWrapper.swift" \
  -emit-module-path "${SCRATCH}/IndexWrapperFixture.swiftmodule" \
  -o "${SCRATCH}/fixture.o"
swiftc "${flags[@]}" -I "${SCRATCH}" -emit-ir \
  "${ROOT_DIR}/Benchmarks/Codegen/IndexWrapperClient.swift" \
  -o "${SCRATCH}/client.ll"
swiftc "${flags[@]}" -I "${SCRATCH}" \
  "${ROOT_DIR}/Benchmarks/Codegen/IndexWrapperClient.swift" \
  "${ROOT_DIR}/Benchmarks/Codegen/IndexWrapperChecks.swift" \
  "${SCRATCH}/fixture.o" -o "${SCRATCH}/checks"
"${SCRATCH}/checks"
for diagnostic in WRONG_INLINE_COUNT WRONG_ARGUMENT_COUNT MISSING_LITERAL_RANK; do
  if swiftc -swift-version 6 -typecheck -I "${SCRATCH}" \
    -module-cache-path "${SCRATCH}/cache" -D "${diagnostic}" \
    "${ROOT_DIR}/Benchmarks/Codegen/IndexWrapperDiagnostics.swift" \
    >"${SCRATCH}/${diagnostic}.log" 2>&1; then
    printf 'Expected compile-time rejection: %s\n' "${diagnostic}" >&2
    exit 1
  fi
done
swiftc -swift-version 6 -typecheck -I "${SCRATCH}" \
  -module-cache-path "${SCRATCH}/cache" -D WRONG_LITERAL_COUNT \
  "${ROOT_DIR}/Benchmarks/Codegen/IndexWrapperDiagnostics.swift"
printf 'Diagnostics: inline count, argument rank and missing literal rank rejected; literal count accepted\n'

for marker in index_wrapper_inline index_wrapper_arguments index_wrapper_literal \
  index_wrapper_opaque_inline index_wrapper_opaque_arguments index_wrapper_opaque_literal \
  index_alias_opaque index_wrapper_generic index_wrapper_loop index_alias_loop; do
  body="$(sed -n "/^define .*@${marker}(/,/^}/p" "${SCRATCH}/client.ll")"
  [[ -n "${body}" ]] || { printf 'Missing IR marker: %s\n' "${marker}" >&2; exit 1; }
  printf '%s\n' "${body}" >"${SCRATCH}/${marker}.ll"
  printf '%s: stack slots=%s, heap allocations=%s, stack objects=%s\n' \
    "${marker}" \
    "$(grep -c 'alloca ' <<<"${body}" || true)" \
    "$(grep -c 'call .*@swift_allocObject' <<<"${body}" || true)" \
    "$(grep -c 'call .*@swift_initStackObject' <<<"${body}" || true)"
done
printf 'Optimized external-client IR: %s\n' "${SCRATCH}/client.ll"
