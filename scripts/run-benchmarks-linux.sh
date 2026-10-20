#!/usr/bin/env bash

set -euo pipefail

readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ "$(uname -s)" != "Linux" ]]; then
  exec "${ROOT_DIR}/scripts/run-linux.sh" scripts/run-benchmarks-linux.sh "$@"
fi

cd "${ROOT_DIR}"

readonly CONFIGURATION="${SWIFT_BUILD_CONFIGURATION:-release}"
exec swift run \
  --package-path "${ROOT_DIR}/Benchmarks" \
  --configuration "${CONFIGURATION}" \
  --scratch-path "${SWIFT_SCRATCH_PATH:-${ROOT_DIR}/.build/linux/benchmarks-${CONFIGURATION}}" \
  GanglineBenchmarks \
  "$@"
