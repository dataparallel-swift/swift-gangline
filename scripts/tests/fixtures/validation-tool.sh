#!/usr/bin/env bash

set -euo pipefail
name="$(basename "$0")"
{
  printf '%s' "${name}"
  printf '<%s>' "$@"
  printf '\n'
} >> "${MOCK_TRACE}"
case "${name}" in
  uname)
    if [[ "${1:-}" == -m ]]; then echo arm64; else echo "${MOCK_OS:-Darwin}"; fi ;;
  git)
    case "$*" in
      *rev-parse*) echo "${MOCK_REVISION}" ;;
      *status*) printf '%s' "${MOCK_DIRTY:-}"; exit "${MOCK_GIT_STATUS:-0}" ;;
    esac ;;
  swift)
    if [[ "$*" == *--show-bin-path* ]]; then echo "${MOCK_BIN}"; fi ;;
  swiftc)
    if [[ "${1:-}" == --version ]]; then
      echo 'Swift version 6.3.3'; exit "${MOCK_VERSION_STATUS:-0}"
    fi
    variant=''
    while [[ $# -gt 0 ]]; do
      case "$1" in
        -D) variant="$2"; shift ;;
        -o) ln -sf /usr/bin/true "$2"; shift ;;
      esac
      shift
    done
    if [[ -n "${variant}" ]]; then
      if [[ "${MOCK_ACCEPT:-}" == "${variant}" ]]; then exit 0; fi
      if [[ "${MOCK_UNRELATED:-}" == "${variant}" ]]; then
        echo "error: no such module 'GanglineCore'" >&2; exit 1
      fi
      case "${variant}" in
        BARE_LITERAL) message="cannot convert value of type '[Int]' to specified type 'Index<2>'" ;;
        WRONG_INLINE_COUNT|WRONG_SHAPE_COUNT) message="expected '2' elements in inline array literal, but got '3'" ;;
        WRONG_RANK_ZERO) message="referencing initializer 'init()' on 'Index' requires the types '1' and '0' be equivalent" ;;
        WRONG_RANK_ONE) message='no exact matches in call to initializer' ;;
        WRONG_RANK_TWO) message="referencing initializer 'init(_:_:)' on 'Index' requires the types '3' and '2' be equivalent" ;;
        WRONG_RANK_THREE) message="referencing initializer 'init(_:_:_:)' on 'Index' requires the types '2' and '3' be equivalent" ;;
        WRONG_SHAPE_RANK) message="cannot convert value of type 'Index<3>' to expected argument type 'Index<2>'" ;;
      esac
      echo "error: ${message}" >&2
      exit "${MOCK_DIAGNOSTIC_STATUS:-1}"
    fi ;;
  xcrun)
    if [[ "$*" == '--find swiftc' ]]; then
      echo "${MOCK_BIN}/swiftc"; exit "${MOCK_XCRUN_STATUS:-0}"
    fi
    echo "${MOCK_BIN}" ;;
  plutil) echo "${MOCK_BIN}/resources" ;;
  swiftformat)
    if [[ "${1:-}" == --version ]]; then echo "${MOCK_FORMAT_VERSION}"; else exit "${MOCK_FORMAT_STATUS:-0}"; fi ;;
  swiftlint)
    if [[ "${1:-}" == version ]]; then echo "${MOCK_LINT_VERSION}"; else exit "${MOCK_LINT_STATUS:-0}"; fi ;;
  capture-index-baseline.sh)
    while [[ $# -gt 0 ]]; do
      if [[ "$1" == --output ]]; then mkdir -p "$2"; break; fi
      shift
    done
    exit "${MOCK_CAPTURE_STATUS:-0}" ;;
  check-index-pipeline-ir.sh) exit "${MOCK_IR_STATUS:-0}" ;;
esac
