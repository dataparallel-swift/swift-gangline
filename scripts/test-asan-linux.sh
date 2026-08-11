#!/bin/bash

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REPOSITORY_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
readonly BACKEND_CONFORMANCE_ITERATIONS="${GANGLINE_BACKEND_CONFORMANCE_ITERATIONS:-1000}"

# Swift 6.3.3's empty XCTest compatibility run leaks in libXCTest. This package
# uses Swift Testing exclusively, so skip that phase without disabling leak detection.
podman run --rm \
  --volume "$REPOSITORY_ROOT:/workspace" \
  --workdir /workspace \
  --env GANGLINE_BACKEND_CONFORMANCE_ITERATIONS="$BACKEND_CONFORMANCE_ITERATIONS" \
  docker.io/library/swift:6.3.3-jammy \
  swift test \
    --sanitize address \
    --disable-xctest \
    --scratch-path /tmp/swift-gangline-asan
