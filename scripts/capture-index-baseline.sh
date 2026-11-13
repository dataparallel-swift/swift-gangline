#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH="${SWIFT_SCRATCH_PATH:-${ROOT_DIR}/.build/index-baseline}"
OUTPUT="${SCRATCH}/capture"
SAMPLES=31
RUNS=3
BUILD_ONLY=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --build-only) BUILD_ONLY=true; shift ;;
    --output|--samples|--runs)
      [[ $# -ge 2 ]] || { echo "error: $1 requires a value" >&2; exit 2; }
      case "$1" in
        --output) OUTPUT="$2" ;;
        --samples) SAMPLES="$2" ;;
        --runs) RUNS="$2" ;;
      esac
      shift 2
      ;;
    *) echo "Usage: $0 [--output DIR] [--samples N] [--runs N] [--build-only]" >&2; exit 2 ;;
  esac
done
for value in "${SAMPLES}" "${RUNS}"; do
  [[ "${value}" =~ ^[1-9][0-9]*$ ]] || { echo "error: counts must be positive integers" >&2; exit 2; }
done
[[ ! -e "${OUTPUT}" ]] || { echo "error: output already exists: ${OUTPUT}" >&2; exit 2; }
mkdir -p "${OUTPUT}/sources" "${SCRATCH}/ir-cache"
cd "${ROOT_DIR}"
swiftc --version >"${OUTPUT}/compiler.txt"
uname -a >"${OUTPUT}/host.txt"
git rev-parse HEAD >"${OUTPUT}/revision.txt"
git status --short >"${OUTPUT}/status.txt"
git diff -- Sources Benchmarks scripts >"${OUTPUT}/working.patch"
for source in \
  Benchmarks/Sources/GanglineBenchmarks/main.swift \
  Benchmarks/Sources/GanglineBenchmarks/Multidimensional.swift \
  scripts/capture-index-baseline.sh \
  Sources/GanglineCore/Index.swift Sources/GanglineCore/Shape.swift \
  Sources/GanglineCore/Pull.swift Sources/Gangline/Combinators/Transpose.swift \
  Sources/Gangline/Combinators/Reverse.swift Sources/Gangline/Combinators/Map.swift \
  Sources/GanglineMulticore/Multicore.swift Sources/GanglineSequential/Sequential.swift; do
  mkdir -p "${OUTPUT}/sources/$(dirname "${source}")"
  cp "${source}" "${OUTPUT}/sources/${source}"
done
swift build --package-path "${ROOT_DIR}/Benchmarks" --scratch-path "${SCRATCH}" \
  -c release >"${OUTPUT}/build.log" 2>&1
BIN_PATH="$(swift build --package-path "${ROOT_DIR}/Benchmarks" --scratch-path "${SCRATCH}" -c release --show-bin-path)"
MODULE_PATH="${BIN_PATH}/Modules"
[[ -d "${MODULE_PATH}" ]] || MODULE_PATH="${BIN_PATH}"
swiftc -swift-version 6 -O -whole-module-optimization -module-name GanglineBenchmarks \
  -module-cache-path "${SCRATCH}/ir-cache" -I "${MODULE_PATH}" -emit-ir \
  "${ROOT_DIR}/Benchmarks/Sources/GanglineBenchmarks/main.swift" \
  "${ROOT_DIR}/Benchmarks/Sources/GanglineBenchmarks/Multidimensional.swift" \
  -o "${OUTPUT}/benchmarks.ll"
cp "${BIN_PATH}/GanglineBenchmarks" "${OUTPUT}/GanglineBenchmarks"
if command -v sha256sum >/dev/null 2>&1; then
  sha256sum "${OUTPUT}/GanglineBenchmarks" >"${OUTPUT}/executable.sha256"
else
  shasum -a 256 "${OUTPUT}/GanglineBenchmarks" >"${OUTPUT}/executable.sha256"
fi
printf 'samples=%s\nruns=%s\nfilter=index /\n' "${SAMPLES}" "${RUNS}" >"${OUTPUT}/configuration.txt"
if [[ "${BUILD_ONLY}" == true ]]; then
  printf 'Build-only artifacts: %s\n' "${OUTPUT}"
  exit 0
fi
# Build and IR generation finish before sampling; repeat fresh processes.
for ((run = 1; run <= RUNS; run++)); do
  "${OUTPUT}/GanglineBenchmarks" --filter 'index /' --samples "${SAMPLES}" \
    | tee "${OUTPUT}/run-${run}.log"
done
printf 'Baseline artifacts: %s\n' "${OUTPUT}"
