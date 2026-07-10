#!/bin/bash

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REPOSITORY_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Swift 6.3.3's empty XCTest compatibility run leaks in libXCTest. This package
# uses Swift Testing exclusively, so skip that phase without disabling leak detection.
podman run --rm \
  --volume "$REPOSITORY_ROOT:/workspace" \
  --workdir /workspace \
  docker.io/library/swift:6.3.3-jammy \
  swift test \
    --sanitize address \
    --disable-xctest \
    --scratch-path /tmp/swift-gangline-asan
