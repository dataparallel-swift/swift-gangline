#!/usr/bin/env bash

set -euo pipefail

readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ $# -eq 0 ]]; then
  echo "usage: scripts/run-linux.sh <command> [args...]" >&2
  exit 2
fi

cd "${ROOT_DIR}"
case "$(uname -s)" in
  Linux) exec "$@" ;;
  Darwin) ;;
  *)
    echo "error: run-linux.sh supports only Linux and macOS hosts" >&2
    exit 1
    ;;
esac

readonly SWIFT_IMAGE="${SWIFT_IMAGE:-docker.io/library/swift:6.3.3-noble}"
container_args=(
  run --rm
  --hostname "${CONTAINER_HOSTNAME:-swift-gangline-builder}"
  --volume "${ROOT_DIR}:/workspace"
  --workdir /workspace
)
for name in \
  SWIFT_BUILD_CONFIGURATION SWIFT_SCRATCH_PATH \
  GANGLINE_TEST_SCRATCH_PATH GANGLINE_TSAN_SCRATCH_PATH \
  GANGLINE_ASAN_SCRATCH_PATH \
  GANGLINE_CODEGEN_SCRATCH_PATH GANGLINE_CONSUMER_SCRATCH_PATH \
  GANGLINE_BACKEND_CONFORMANCE_ITERATIONS ASAN_OPTIONS TSAN_OPTIONS; do
  if [[ -n "${!name:-}" ]]; then
    container_args+=(--env "${name}=${!name}")
  fi
done

exec podman "${container_args[@]}" \
  "${SWIFT_IMAGE}" \
  "$@"
