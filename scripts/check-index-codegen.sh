#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH="${SWIFT_SCRATCH_PATH:-${ROOT_DIR}/.build/index-codegen}"
mkdir -p "${SCRATCH}"
# Keep diagnostic captures independent of the benchmark's incremental products.
CAPTURE_ROOT="$(mktemp -d "${SCRATCH}/ir.XXXXXX")"
cleanup() {
  local status=$?
  if [[ "${status}" -eq 0 ]]; then
    rm -rf "${CAPTURE_ROOT}"
  else
    printf 'Index codegen failure artifacts: %s\n' "${CAPTURE_ROOT}" >&2
  fi
}
trap cleanup EXIT
SWIFT_SCRATCH_PATH="${SCRATCH}/package" bash "${ROOT_DIR}/scripts/capture-index-baseline.sh" \
  --output "${CAPTURE_ROOT}/capture" --build-only
bash "${ROOT_DIR}/scripts/check-index-pipeline-ir.sh" "${CAPTURE_ROOT}/capture" --require-fusion
printf '  rank-two/three coordinate and routed pipelines: fused, no aggregate or closure storage\n'
