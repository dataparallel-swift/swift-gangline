#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH="${SWIFT_SCRATCH_PATH:-${ROOT_DIR}/.build/index-ablation-6.4}"
[[ "${SCRATCH}" == /* ]] || SCRATCH="${ROOT_DIR}/${SCRATCH}"
WORKSPACE="${SCRATCH}/workspace"
case "${1:-}" in
  prepare)
    [[ ! -e "${WORKSPACE}" ]] || { echo "error: workspace already exists" >&2; exit 2; }
    mkdir -p "${WORKSPACE}/Benchmarks" "${WORKSPACE}/scripts"
    cp "${ROOT_DIR}/Package.swift" "${WORKSPACE}/"
    cp -R "${ROOT_DIR}/Sources" "${ROOT_DIR}/Tests" "${ROOT_DIR}/Snippets" "${WORKSPACE}/"
    cp "${ROOT_DIR}/Benchmarks/Package.swift" "${WORKSPACE}/Benchmarks/"
    cp -R "${ROOT_DIR}/Benchmarks/Sources" "${WORKSPACE}/Benchmarks/"
    cp "${ROOT_DIR}/scripts/capture-index-baseline.sh" "${WORKSPACE}/scripts/"
    mkdir -p "${SCRATCH}/base"
    cp -R "${WORKSPACE}/Sources" "${WORKSPACE}/Benchmarks" "${SCRATCH}/base/"
    printf 'Prepared disposable workspace: %s\n' "${WORKSPACE}"
    ;;
  build)
    label="${2:-}"
    [[ "${label}" =~ ^[a-zA-Z0-9_-]+$ ]] || { echo "error: build requires a simple label" >&2; exit 2; }
    SWIFT_SCRATCH_PATH="${SCRATCH}/build" bash "${WORKSPACE}/scripts/capture-index-baseline.sh" \
      --output "${SCRATCH}/${label}" --build-only
    for directory in Sources Benchmarks/Sources; do
      name="${directory//\//-}"
      if diff -ru "${SCRATCH}/base/${directory}" "${WORKSPACE}/${directory}" \
        >"${SCRATCH}/${label}/${name}.diff"; then
        :
      else
        [[ $? == 1 ]] || exit 1
      fi
    done
    bash "${ROOT_DIR}/scripts/check-index-pipeline-ir.sh" "${SCRATCH}/${label}"
    ;;
  *) echo "Usage: $0 prepare | build LABEL" >&2; exit 2 ;;
esac
