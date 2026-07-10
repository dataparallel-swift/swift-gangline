#!/bin/bash

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REPOSITORY_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

podman run --rm \
  --volume "$REPOSITORY_ROOT:/workspace" \
  --workdir /workspace \
  docker.io/library/swift:6.3.3-jammy \
  swift test \
    --configuration release \
    --scratch-path /tmp/swift-gangline-release
