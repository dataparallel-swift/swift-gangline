#!/bin/bash

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REPOSITORY_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
readonly SCRATCH_PATH="${GANGLINE_TEST_SCRATCH_PATH:-/tmp/swift-gangline-macos-release}"

swift test \
  --package-path "$REPOSITORY_ROOT" \
  --configuration release \
  --scratch-path "$SCRATCH_PATH" \
  "$@"
