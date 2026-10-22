#!/usr/bin/env bash

set -euo pipefail
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ $# -ne 1 || -z "$1" ]]; then echo 'usage: scripts/extract-snippets.sh OUTPUT.json' >&2; exit 2; fi
cd "${ROOT_DIR}"
extractor="${SNIPPET_EXTRACT:-}"
if [[ -z "${extractor}" ]]; then
  if [[ "$(uname -s)" == Darwin ]]; then
    # Prefer Xcode over a Swiftly shim that may name an unavailable executable.
    extractor="$(dirname "$(xcrun --find swiftc)")/snippet-extract"
  elif command -v snippet-extract >/dev/null 2>&1; then
    extractor="$(command -v snippet-extract)"
  fi
fi
if [[ ! -x "${extractor}" ]]; then
  echo 'error: snippet-extract is required; set SNIPPET_EXTRACT or supply --snippet-graph to the docs check' >&2
  exit 1
fi
mkdir -p "$(dirname "$1")"
"${extractor}" --output "$1" --module-name swift-gangline "${ROOT_DIR}/Snippets/"*.swift
