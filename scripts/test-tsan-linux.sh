#!/usr/bin/env bash

set -euo pipefail

readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ "$(uname -s)" != "Linux" ]]; then
  exec "${ROOT_DIR}/scripts/run-linux.sh" scripts/test-tsan-linux.sh "$@"
fi

cd "${ROOT_DIR}"

readonly CONFIGURATION="${SWIFT_BUILD_CONFIGURATION:-debug}"
export GANGLINE_BACKEND_CONFORMANCE_ITERATIONS="${GANGLINE_BACKEND_CONFORMANCE_ITERATIONS:-1000}"
exec swift test \
  --package-path "${ROOT_DIR}" \
  --configuration "${CONFIGURATION}" \
  --sanitize thread \
  --scratch-path "${SWIFT_SCRATCH_PATH:-${GANGLINE_TSAN_SCRATCH_PATH:-${ROOT_DIR}/.build/linux/tsan-${CONFIGURATION}}}" \
  "$@"
