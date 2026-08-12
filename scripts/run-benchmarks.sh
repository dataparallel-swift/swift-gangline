#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH_PATH="${GANGLINE_BENCHMARK_SCRATCH_PATH:-${ROOT_DIR}/.build/benchmarks}"

exec swift run \
  --package-path "${ROOT_DIR}/Benchmarks" \
  --scratch-path "${SCRATCH_PATH}" \
  -c release \
  GanglineBenchmarks \
  "$@"
