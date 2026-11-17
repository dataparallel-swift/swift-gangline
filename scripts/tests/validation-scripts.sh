#!/usr/bin/env bash

set -euo pipefail
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "${ROOT_DIR}"
mkdir -p .build
scratch="$(mktemp -d "${ROOT_DIR}/.build/script-tests.XXXXXX")"
trap 'rm -rf "${scratch}"' EXIT
mkdir -p "${scratch}/bin"
for name in uname swift podman snippet-extract; do
  ln -s "${ROOT_DIR}/scripts/tests/fixtures/tool.sh" "${scratch}/bin/${name}"
done
export PATH="${scratch}/bin:${PATH}"
export MOCK_OS=Linux MOCK_TRACE="${scratch}/trace"
export SNIPPET_EXTRACT="${scratch}/bin/snippet-extract"

expect_status() {
  local expected="$1" status
  shift
  if "$@"; then status=0; else status=$?; fi
  if [[ "${status}" -ne "${expected}" ]]; then
    printf 'expected status %s, received %s: %s\n' "${expected}" "${status}" "$*" >&2
    exit 1
  fi
}
expect_trace() {
  if ! grep -Fq -- "$1" "${MOCK_TRACE}"; then echo "missing trace: $1" >&2; exit 1; fi
}

expect_status 2 bash scripts/run-linux.sh
expect_status 2 bash scripts/run-linux.sh --image
expect_status 2 bash scripts/run-linux.sh --swift --help
expect_status 2 bash scripts/run-linux.sh --configuration other true
expect_status 2 bash scripts/run-linux.sh --unknown true
expect_status 2 bash scripts/check-linux.sh --scratch-root ../outside tests
expect_status 2 bash scripts/check-linux.sh --configuration other
expect_status 2 bash scripts/check-linux.sh codegen -- --filter ArrayTests
expect_status 2 bash scripts/check-linux.sh --unknown
expect_status 2 bash scripts/check-docs-linux.sh --output-dir
expect_status 2 bash scripts/check-docs-linux.sh --output-dir .

expect_status 17 bash scripts/run-linux.sh --log "${scratch}/log dir/failure.log" -- \
  bash -c 'printf "stdout\n"; printf "stderr\n" >&2; exit 17'
grep -Fxq stdout "${scratch}/log dir/failure.log"
grep -Fxq stderr "${scratch}/log dir/failure.log"
expect_status 0 bash scripts/run-linux.sh --configuration debug --scratch-path 'a path' -- \
  bash -c 'test "$SWIFT_BUILD_CONFIGURATION" = debug && test "$SWIFT_SCRATCH_PATH" = "a path"'
(
  cd "${scratch}"
  expect_status 0 bash "${ROOT_DIR}/scripts/run-linux.sh" --log "${scratch}/outside.log" -- pwd
)
grep -Fxq "${ROOT_DIR}" "${scratch}/outside.log"
expect_status 0 bash scripts/check-linux.sh --log-dir "${scratch}/native logs" --configuration debug tests
expect_trace '<test><--package-path>'
expect_trace '<--configuration><debug>'
expect_trace '<-Xswiftc><-warnings-as-errors>'
expect_status 0 bash scripts/check-linux.sh --log-dir "${scratch}/native logs" build
expect_trace '<build><--package-path>'
expect_trace '<--configuration><release>'

# Exercise leaf defaults and overrides independently of aggregate dispatch.
(
  unset SWIFT_BUILD_CONFIGURATION SWIFT_SCRATCH_PATH GANGLINE_TEST_SCRATCH_PATH
  unset GANGLINE_ASAN_SCRATCH_PATH GANGLINE_TSAN_SCRATCH_PATH
  unset GANGLINE_CONSUMER_SCRATCH_PATH
  unset GANGLINE_BACKEND_CONFORMANCE_ITERATIONS
  for script in build-linux test-linux test-asan-linux test-tsan-linux run-benchmarks-linux; do
    expect_status 0 bash "scripts/${script}.sh" --help
  done
  expect_trace "<--scratch-path><${ROOT_DIR}/.build/linux/release><--help>"
  expect_trace "<--sanitize><address><--disable-xctest><--scratch-path><${ROOT_DIR}/.build/linux/asan-debug><--help>"
  expect_trace "<--sanitize><thread><--scratch-path><${ROOT_DIR}/.build/linux/tsan-debug><--help>"
  expect_trace "<--scratch-path><${ROOT_DIR}/.build/linux/benchmarks-release><GanglineBenchmarks><--help>"
  expect_trace 'stress-iterations<1000>'
  export GANGLINE_BACKEND_CONFORMANCE_ITERATIONS=7
  expect_status 0 bash scripts/test-tsan-linux.sh
  expect_trace 'stress-iterations<7>'
  export GANGLINE_CONSUMER_SCRATCH_PATH="${scratch}/legacy consumers"
  expect_status 0 bash scripts/test-consumers.sh
  expect_trace "<--scratch-path><${GANGLINE_CONSUMER_SCRATCH_PATH}>"
  export SWIFT_SCRATCH_PATH="${scratch}/selected scratch" SWIFT_BUILD_CONFIGURATION=release
  for script in build-linux test-linux test-asan-linux test-tsan-linux; do
    expect_status 0 bash "scripts/${script}.sh" --filter 'a b; c'
  done
  expect_trace "<--configuration><release><--sanitize><thread><--scratch-path><${SWIFT_SCRATCH_PATH}><--filter><a b; c>"
  before="$(wc -l < "${MOCK_TRACE}")"
  expect_status 0 bash scripts/test-consumers.sh
  tail -n +"$((before + 1))" "${MOCK_TRACE}" > "${scratch}/consumer.trace"
  [[ "$(grep -Fc "<--scratch-path><${SWIFT_SCRATCH_PATH}>" "${scratch}/consumer.trace")" -eq 6 ]]
  if grep -Fq -- "${GANGLINE_CONSUMER_SCRATCH_PATH}" "${scratch}/consumer.trace"; then exit 1; fi
  export MOCK_SWIFT_STATUS=19
  for script in build-linux test-linux test-asan-linux test-tsan-linux run-benchmarks-linux test-consumers; do
    expect_status 19 bash "scripts/${script}.sh"
  done
)
expect_status 0 bash scripts/check-linux.sh --log-dir "${scratch}/native logs" consumers
expect_trace '/consumers-debug>'

export MOCK_OS=Darwin
for script in build-linux test-linux test-asan-linux test-tsan-linux run-benchmarks-linux; do
  expect_status 0 bash "scripts/${script}.sh" --filter 'a b; c'
  expect_trace "<scripts/${script}.sh><--filter><a b; c>"
done
expect_status 0 bash scripts/run-linux.sh --swift 6.2.4 --configuration release --scratch-path 'a path' -- swift test --filter 'a b; c'
expect_trace '<docker.io/library/swift:6.2.4-noble><swift><test><--filter><a b; c>'
expect_trace '<SWIFT_SCRATCH_PATH=a path>'
expect_trace '<SWIFT_BUILD_CONFIGURATION=release>'
export MOCK_CONTAINER_STATUS=23
expect_status 23 bash scripts/run-linux.sh --log "${scratch}/container.log" swift --version
grep -Fxq 'container stderr' "${scratch}/container.log"
unset MOCK_CONTAINER_STATUS

relative="${scratch#"${ROOT_DIR}/"}"
expect_status 0 bash scripts/check-linux.sh --swift 6.4.0 --scratch-root "${relative}/builds" \
  --log-dir "${scratch}/logs" tests build codegen consumers asan tsan benchmarks docs
expect_trace '<bash><scripts/test-linux.sh><-Xswiftc><-warnings-as-errors>'
expect_trace '<bash><scripts/build-linux.sh><-Xswiftc><-warnings-as-errors>'
expect_trace '<bash><scripts/test-asan-linux.sh>'
expect_trace '<bash><scripts/test-tsan-linux.sh><--no-parallel>'
expect_trace '<bash><scripts/run-benchmarks-linux.sh><--smoke>'
expect_trace '<bash><scripts/check-docs-linux.sh><--output-dir>'
expect_trace '/tests-release'
expect_trace '/asan-debug'
expect_trace '/tsan-debug'
expect_trace '<docker.io/library/swift:6.4.0-noble>'
expect_status 0 bash scripts/check-linux.sh --log-dir "${scratch}/logs" tests -- --filter 'test name'
expect_trace '<--filter><test name>'
before="$(grep -Fc 'scripts/run-benchmarks-linux.sh' "${MOCK_TRACE}")"
export MOCK_CONTAINER_STATUS=23
expect_status 23 bash scripts/check-linux.sh --log-dir "${scratch}/logs" tests benchmarks
after="$(grep -Fc 'scripts/run-benchmarks-linux.sh' "${MOCK_TRACE}")"
[[ "${before}" == "${after}" ]]
unset MOCK_CONTAINER_STATUS
export SNIPPET_EXTRACT="${scratch}/absent"
expect_status 1 bash scripts/check-linux.sh --log-dir "${scratch}/logs" docs
grep -Fq 'snippet-extract is required' "${scratch}/logs/docker.io_library_swift_6.3.3-noble/docs-debug.log"

bash "${ROOT_DIR}/scripts/tests/validation-defects.sh"
printf 'Validation script tests passed\n'
