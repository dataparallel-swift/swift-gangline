#!/bin/bash

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REPOSITORY_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
readonly CONSUMER_PACKAGE="$REPOSITORY_ROOT/Tests/ExternalConsumers"
readonly SCRATCH_PATH="${SWIFT_SCRATCH_PATH:-${GANGLINE_CONSUMER_SCRATCH_PATH:-/tmp/swift-gangline-consumers}}"

swift build \
  --package-path "$CONSUMER_PACKAGE" \
  --scratch-path "$SCRATCH_PATH"

for product in \
  GanglineConsumer \
  GanglineCoreConsumer \
  GanglineMulticoreConsumer \
  GanglineSequentialConsumer; do
  swift run \
    --package-path "$CONSUMER_PACKAGE" \
    --scratch-path "$SCRATCH_PATH" \
    --skip-build \
    "$product"
done

swift test \
  --package-path "$CONSUMER_PACKAGE" \
  --scratch-path "$SCRATCH_PATH"
