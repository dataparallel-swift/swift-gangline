#!/usr/bin/env bash

set -euo pipefail
name="$(basename "$0")"
if [[ "${name}" == uname ]]; then printf '%s\n' "${MOCK_OS}"; exit 0; fi
{
  printf '%s' "${name}"
  printf '<%s>' "$@"
  printf '\n'
  if [[ "${name}" == swift ]]; then
    printf 'stress-iterations<%s>\n' "${GANGLINE_BACKEND_CONFORMANCE_ITERATIONS:-}"
  fi
} >> "${MOCK_TRACE}"
case "${name}" in
  swift)
    printf 'Swift version 6.3.3 (test fixture)\n'
    exit "${MOCK_SWIFT_STATUS:-0}" ;;
  snippet-extract)
    while [[ $# -gt 0 ]]; do
      if [[ "$1" == --output ]]; then printf '{}\n' > "$2"; break; fi
      shift
    done ;;
  podman)
    printf 'container stdout\n'
    printf 'container stderr\n' >&2
    exit "${MOCK_CONTAINER_STATUS:-0}" ;;
esac
