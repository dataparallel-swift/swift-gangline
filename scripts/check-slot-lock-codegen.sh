#!/usr/bin/env bash

set -euo pipefail
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly BIN_PATH="${1:?expected benchmark binary directory}"
readonly SCRATCH_PATH="${2:?expected scratch directory}"
MODULE_PATH="${BIN_PATH}/Modules"
if [[ ! -d "${MODULE_PATH}" ]]; then MODULE_PATH="${BIN_PATH}"; fi
mkdir -p "${SCRATCH_PATH}/module-cache"
readonly IR_PATH="${SCRATCH_PATH}/scoped-locks.ll"
swiftc -swift-version 6 -warnings-as-errors -O -parse-as-library -enable-testing \
  -module-name GanglineLockControls -emit-module \
  -module-cache-path "${SCRATCH_PATH}/module-cache" -I "${MODULE_PATH}" \
  "${ROOT_DIR}/Benchmarks/Sources/GanglineLockControls/RawLocks.swift" \
  -emit-module-path "${SCRATCH_PATH}/GanglineLockControls.swiftmodule"
swiftc -swift-version 6 -warnings-as-errors -O -parse-as-library \
  -module-cache-path "${SCRATCH_PATH}/module-cache" -I "${SCRATCH_PATH}" -I "${MODULE_PATH}" \
  -emit-ir "${ROOT_DIR}/Benchmarks/SlotLocks/Codegen.swift" -o "${IR_PATH}"
swiftc -swift-version 6 -warnings-as-errors -O -parse-as-library \
  -module-cache-path "${SCRATCH_PATH}/module-cache" \
  "${ROOT_DIR}/Benchmarks/Codegen/LLVMIR.swift" \
  "${ROOT_DIR}/Benchmarks/Codegen/SlotLockIRCheck.swift" -o "${SCRATCH_PATH}/check-slot-lock-ir"
"${SCRATCH_PATH}/check-slot-lock-ir" --self-test
exec "${SCRATCH_PATH}/check-slot-lock-ir" "${IR_PATH}"
