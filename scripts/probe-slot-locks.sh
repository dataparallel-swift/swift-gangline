#!/usr/bin/env bash

set -euo pipefail

readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"
native=false
log_path=
sanitizer=
tests=false
codegen=false
arguments=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --native) native=true; shift ;;
    --log|--sanitize)
      if [[ $# -lt 2 || -z "$2" || "$2" == --* ]]; then echo "error: $1 requires a value" >&2; exit 2; fi
      case "$1" in --log) log_path="$2" ;; --sanitize) sanitizer="$2" ;; esac
      shift 2 ;;
    --tests) tests=true; shift ;;
    --codegen) codegen=true; shift ;;
    --smoke|--reverse|--composition) arguments+=("$1"); shift ;;
    --help)
      echo 'Usage: scripts/probe-slot-locks.sh [--native] [--log PATH] [--sanitize address|thread] [--tests|--codegen] [--smoke] [--reverse] [--composition]'
      exit 0 ;;
    *) echo "error: unknown option '$1'" >&2; exit 2 ;;
  esac
done
case "${sanitizer}" in ''|address|thread) ;; *) echo 'error: sanitizer must be address or thread' >&2; exit 2 ;; esac
if [[ "${tests}" == true && "${codegen}" == true ]]; then echo 'error: choose tests or codegen, not both' >&2; exit 2; fi
if [[ "${codegen}" == true && -n "${sanitizer}" ]]; then echo 'error: codegen checks require an unsanitized build' >&2; exit 2; fi
if [[ ( "${tests}" == true || "${codegen}" == true ) && ${#arguments[@]} -gt 0 ]]; then
  echo 'error: timing options require benchmark mode' >&2; exit 2
fi
forward=()
if [[ "${native}" == true ]]; then forward+=(--native); fi
if [[ -n "${sanitizer}" ]]; then forward+=(--sanitize "${sanitizer}"); fi
if [[ "${tests}" == true ]]; then forward+=(--tests); fi
if [[ "${codegen}" == true ]]; then forward+=(--codegen); fi
if [[ ${#arguments[@]} -gt 0 ]]; then forward+=("${arguments[@]}"); fi
if [[ -n "${log_path}" ]]; then
  mkdir -p "$(dirname "${log_path}")"
  bash "${ROOT_DIR}/scripts/probe-slot-locks.sh" ${forward[@]+"${forward[@]}"} 2>&1 | tee "${log_path}"
  exit $?
fi
if [[ "${native}" != true && "$(uname -s)" != Linux ]]; then
  exec bash "${ROOT_DIR}/scripts/run-linux.sh" bash scripts/probe-slot-locks.sh ${forward[@]+"${forward[@]}"}
fi
readonly SCRATCH_PATH="${SWIFT_SCRATCH_PATH:-${ROOT_DIR}/.build/slot-locks-$(uname -s)-$(uname -m)}"
swift --version
build_arguments=(--package-path "${ROOT_DIR}/Benchmarks" --scratch-path "${SCRATCH_PATH}/package"
  -c release -Xswiftc -warnings-as-errors)
if [[ -n "${sanitizer}" ]]; then build_arguments+=(--sanitize "${sanitizer}"); fi
if [[ "${sanitizer}" == thread ]]; then build_arguments+=(-Xswiftc -DGANGLINE_LOCK_PROBE_TSAN); fi
if [[ "${tests}" == true ]]; then
  root_arguments=(--package-path "${ROOT_DIR}" --scratch-path "${SCRATCH_PATH}/root"
    -c release -Xswiftc -warnings-as-errors)
  if [[ -n "${sanitizer}" ]]; then root_arguments+=(--sanitize "${sanitizer}"); fi
  swift test "${root_arguments[@]}" --disable-xctest --filter LockTableTests
  exec swift test "${build_arguments[@]}" --disable-xctest --filter StandardMutexSubstitutionTests
fi
swift build "${build_arguments[@]}" --product GanglineSlotLockProbe
BIN_PATH="$(swift build "${build_arguments[@]}" --show-bin-path)"
if [[ "${codegen}" == true ]]; then
  exec bash "${ROOT_DIR}/scripts/check-slot-lock-codegen.sh" "${BIN_PATH}" "${SCRATCH_PATH}"
fi
exec "${BIN_PATH}/GanglineSlotLockProbe" ${arguments[@]+"${arguments[@]}"}
