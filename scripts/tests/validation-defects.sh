#!/usr/bin/env bash

set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
scratch="$(mktemp -d "${ROOT_DIR}/.build/script-defects.XXXXXX")"
trap 'rm -rf "${scratch}"' EXIT
repo="${scratch}/repo"
mkdir -p "${repo}/scripts" "${scratch}/bin" "${scratch}/products/MockPackageTests.xctest" \
  "${scratch}/products/MockPackageTests.product"
cp "${ROOT_DIR}/scripts/"*.sh "${repo}/scripts/"
cp "${ROOT_DIR}/.swiftformat-version" "${ROOT_DIR}/.swiftformat-revision" \
  "${ROOT_DIR}/.swiftlint-version" "${repo}/"
touch "${scratch}/products/MockPackageTests.product/Objects.LinkFileList"
for tool in uname git swift swiftc xcrun plutil swiftformat swiftlint rg; do
  ln -s "${ROOT_DIR}/scripts/tests/fixtures/validation-tool.sh" "${scratch}/bin/${tool}"
done
export PATH="${scratch}/bin:${PATH}" MOCK_TRACE="${scratch}/trace" MOCK_BIN="${scratch}/products"
export MOCK_REVISION
MOCK_REVISION="$(<"${ROOT_DIR}/.swiftformat-revision")"
export MOCK_FORMAT_VERSION MOCK_LINT_VERSION
MOCK_FORMAT_VERSION="$(<"${ROOT_DIR}/.swiftformat-version")"
MOCK_LINT_VERSION="$(<"${ROOT_DIR}/.swiftlint-version")"
export SWIFT_SCRATCH_PATH="${scratch}/codegen"

expect_status() {
  local expected="$1" status
  shift
  if "$@" >"${scratch}/output" 2>&1; then status=0; else status=$?; fi
  if [[ "${status}" -ne "${expected}" ]]; then
    cat "${scratch}/output" >&2
    printf 'expected status %s, received %s: %s\n' "${expected}" "${status}" "$*" >&2
    exit 1
  fi
}
expect_output() { grep -Fq -- "$1" "${scratch}/output"; }

# Each negative must reject unrelated errors, not merely observe compiler failure.
for variant in BARE_LITERAL WRONG_INLINE_COUNT WRONG_RANK_ZERO WRONG_RANK_ONE WRONG_RANK_TWO \
  WRONG_RANK_THREE WRONG_SHAPE_COUNT WRONG_SHAPE_RANK; do
  export MOCK_UNRELATED="${variant}"
  expect_status 1 bash "${repo}/scripts/check-codegen.sh"
  expect_output "unexpected diagnostic for ${variant}"
done
unset MOCK_UNRELATED
export MOCK_ACCEPT=WRONG_SHAPE_RANK
expect_status 1 bash "${repo}/scripts/check-codegen.sh"
expect_output 'unexpectedly accepted WRONG_SHAPE_RANK'
unset MOCK_ACCEPT
export MOCK_DIAGNOSTIC_STATUS=134
expect_status 1 bash "${repo}/scripts/check-codegen.sh"
expect_output 'compiler failed with status 134'
unset MOCK_DIAGNOSTIC_STATUS

# A missing pin must fail before invoking build, download or lint tools.
for pair in 'format swiftformat' 'install-swiftformat swiftformat' 'lint swiftlint' 'install-swiftlint swiftlint'; do
  read -r script tool <<<"${pair}"
  mv "${repo}/.${tool}-version" "${scratch}/version"
  : >"${MOCK_TRACE}"
  expect_status 1 bash "${repo}/scripts/${script}.sh"
  expect_output ".${tool}-version"
  [[ ! -s "${MOCK_TRACE}" ]]
  mv "${scratch}/version" "${repo}/.${tool}-version"
done

formatter="${repo}/.build/tools/swiftformat-${MOCK_FORMAT_VERSION}-Darwin-arm64/.build/release/swiftformat"
mkdir -p "$(dirname "${formatter}")"
ln -s "${scratch}/bin/swiftformat" "${formatter}"
export MOCK_REVISION=incorrect
expect_status 1 bash "${repo}/scripts/install-swiftformat.sh"
expect_output 'does not match pinned revision'
MOCK_REVISION="$(<"${ROOT_DIR}/.swiftformat-revision")"
export MOCK_DIRTY=' M Sources/changed.swift'
expect_status 1 bash "${repo}/scripts/install-swiftformat.sh"
expect_output 'checkout has local changes'
unset MOCK_DIRTY
export MOCK_GIT_STATUS=32
expect_status 32 bash "${repo}/scripts/install-swiftformat.sh"
unset MOCK_GIT_STATUS
expect_status 0 bash "${repo}/scripts/install-swiftformat.sh"

export MOCK_XCRUN_STATUS=31
expect_status 31 bash "${repo}/scripts/build-docs.sh"
unset MOCK_XCRUN_STATUS

# Drive the real relink argument expansion with the system Bash 3.2 on macOS.
export GANGLINE_ASAN_SCRATCH_PATH="${scratch}/asan"
expect_status 0 /bin/bash "${repo}/scripts/test-asan-macos.sh"
mkdir -p "${MOCK_BIN}/resources/macosx/testing"
expect_status 0 /bin/bash "${repo}/scripts/test-asan-macos.sh"
grep -Fq "<-I><${MOCK_BIN}/resources/macosx/testing>" "${MOCK_TRACE}"

# Preflight must propagate either formatter or linter failure.
export MOCK_FORMAT_STATUS=21
expect_status 21 bash "${repo}/scripts/preflight.sh"
unset MOCK_FORMAT_STATUS
export MOCK_LINT_STATUS=22
expect_status 22 bash "${repo}/scripts/preflight.sh"
unset MOCK_LINT_STATUS

# Successful nested IR checks clean their captures; failed checks retain evidence.
cp "${ROOT_DIR}/scripts/tests/fixtures/validation-tool.sh" "${repo}/scripts/capture-index-baseline.sh"
cp "${ROOT_DIR}/scripts/tests/fixtures/validation-tool.sh" "${repo}/scripts/check-index-pipeline-ir.sh"
expect_status 0 bash "${repo}/scripts/check-index-codegen.sh"
[[ -z "$(find "${SWIFT_SCRATCH_PATH}" -name 'ir.*' -type d -print)" ]]
export MOCK_IR_STATUS=24
expect_status 24 bash "${repo}/scripts/check-index-codegen.sh"
expect_output 'Index codegen failure artifacts:'
[[ -n "$(find "${SWIFT_SCRATCH_PATH}" -name 'ir.*' -type d -print)" ]]
unset MOCK_IR_STATUS

# Use an isolated PATH without sha256sum to exercise the macOS shasum fallback
# on either host. No benchmark is timed: the captured executable is a no-op.
minimal="${scratch}/minimal-bin"
mkdir -p "${minimal}"
for tool in bash dirname mkdir diff tee awk sort shasum; do
  ln -s "$(command -v "${tool}")" "${minimal}/${tool}"
done
ln -s "${scratch}/bin/swiftc" "${minimal}/swiftc"
ln -s "$(command -v basename)" "${minimal}/basename"
for capture in alias wrapper; do
  mkdir -p "${scratch}/${capture}/sources/Benchmarks/Sources/GanglineBenchmarks"
  cp /usr/bin/true "${scratch}/${capture}/GanglineBenchmarks"
  touch "${scratch}/${capture}/sources/Benchmarks/Sources/GanglineBenchmarks/AxisReduction.swift"
done
expect_status 0 env PATH="${minimal}" /bin/bash "${repo}/scripts/compare-index-benchmarks.sh" \
  "${scratch}/alias" "${scratch}/wrapper" "${scratch}/comparison" 1 1
printf 'different\n' >"${scratch}/wrapper/sources/Benchmarks/Sources/GanglineBenchmarks/AxisReduction.swift"
expect_status 1 bash "${repo}/scripts/compare-index-benchmarks.sh" \
  "${scratch}/alias" "${scratch}/wrapper" "${scratch}/different" 1 1
[[ ! -e "${scratch}/different" ]]

# The macOS aggregate must use pinned preflight and stop before any build if
# either style tool fails. Remaining checks are no-ops here, not real builds.
for script in test-consumers check-codegen run-benchmarks-macos; do
  cp "${ROOT_DIR}/scripts/tests/fixtures/validation-tool.sh" "${repo}/scripts/${script}.sh"
done
export GANGLINE_CHECK_SCRATCH_PATH="${scratch}/macos"
: >"${MOCK_TRACE}"
export MOCK_FORMAT_STATUS=21
expect_status 21 /bin/bash "${repo}/scripts/check-macos.sh"
! grep -Fq 'swift<test>' "${MOCK_TRACE}"
unset MOCK_FORMAT_STATUS
export MOCK_LINT_STATUS=22
expect_status 22 /bin/bash "${repo}/scripts/check-macos.sh"
! grep -Fq 'swift<test>' "${MOCK_TRACE}"
unset MOCK_LINT_STATUS
expect_status 0 /bin/bash "${repo}/scripts/check-macos.sh"
grep -Fq "<--scratch-path><${scratch}/macos/debug><-Xswiftc><-warnings-as-errors>" "${MOCK_TRACE}"
grep -Fq "<--configuration><release><--scratch-path><${scratch}/macos/release><-Xswiftc><-warnings-as-errors>" "${MOCK_TRACE}"

printf 'Validation defect regression tests passed\n'
