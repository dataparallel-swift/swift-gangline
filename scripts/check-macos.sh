#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH_ROOT="${GANGLINE_CHECK_SCRATCH_PATH:-/tmp/swift-gangline-check-macos}"

printf '\n==> Checking formatting\n'
swiftformat --lint \
  "${ROOT_DIR}/Package.swift" \
  "${ROOT_DIR}/Sources" \
  "${ROOT_DIR}/Tests" \
  "${ROOT_DIR}/Snippets" \
  "${ROOT_DIR}/Benchmarks" \
  --cache ignore

printf '\n==> Testing debug configuration\n'
swift test \
  --package-path "${ROOT_DIR}" \
  --scratch-path "${SCRATCH_ROOT}/debug"

printf '\n==> Testing release configuration\n'
GANGLINE_TEST_SCRATCH_PATH="${SCRATCH_ROOT}/release" \
  "${ROOT_DIR}/scripts/test-macos.sh"

printf '\n==> Testing external consumers\n'
GANGLINE_CONSUMER_SCRATCH_PATH="${SCRATCH_ROOT}/consumers" \
  "${ROOT_DIR}/scripts/test-consumers.sh"

printf '\n==> Checking optimized code generation\n'
GANGLINE_CODEGEN_SCRATCH_PATH="${SCRATCH_ROOT}/codegen" \
  "${ROOT_DIR}/scripts/check-codegen.sh"

printf '\n==> Running benchmark smoke suite\n'
SWIFT_SCRATCH_PATH="${SCRATCH_ROOT}/benchmarks" \
  "${ROOT_DIR}/scripts/run-benchmarks-macos.sh" --smoke
