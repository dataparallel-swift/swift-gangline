#!/bin/bash

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REPOSITORY_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
readonly DOCC_BUILD_DIR="${DOCC_BUILD_DIR:-"$REPOSITORY_ROOT/.build/docc"}"
readonly SYMBOL_GRAPH_DIR="$DOCC_BUILD_DIR/symbol-graphs"
readonly CATALOG_DIR="$DOCC_BUILD_DIR/Empty.docc"
readonly OUTPUT_DIR="$DOCC_BUILD_DIR/html"
readonly SCRATCH_DIR="$DOCC_BUILD_DIR/swiftpm"
readonly DOCC_PORT="${DOCC_PORT:-0}"
readonly DOCUMENTATION_TARGETS=("Gangline" "GanglineSequential")
readonly DOCUMENTATION_MODULES=("gangline" "ganglinecore" "ganglinesequential")

usage() {
  cat <<EOF
Usage: scripts/build-docs.sh [--serve]

Build Gangline's documentation with the DocC included in Xcode.

Options:
  --serve  Serve the generated documentation on 127.0.0.1.
  --help   Show this help.

Environment:
  DOCC_BUILD_DIR  Build and output directory. Defaults to .build/docc.
  DOCC_PORT       Local server port. Defaults to an available port selected by
                  the operating system.
EOF
}

serve=0
case "${1:-}" in
  "")
    ;;
  --serve)
    serve=1
    ;;
  --help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

if [[ $# -gt 1 ]]; then
  usage >&2
  exit 2
fi

if [[ -z "$DOCC_BUILD_DIR" || "$DOCC_BUILD_DIR" == "/" ]]; then
  echo "error: refusing to use unsafe DOCC_BUILD_DIR '$DOCC_BUILD_DIR'" >&2
  exit 2
fi

if ! xcrun --find docc >/dev/null; then
  echo "error: DocC was not found in the active Xcode toolchain" >&2
  exit 1
fi

# Symbol graphs are emitted during compilation, so their scratch state must be
# cleared with them to prevent an incremental build from producing an empty archive.
rm -rf "$SYMBOL_GRAPH_DIR" "$CATALOG_DIR" "$OUTPUT_DIR" "$SCRATCH_DIR"
mkdir -p "$SYMBOL_GRAPH_DIR" "$CATALOG_DIR"

for target in "${DOCUMENTATION_TARGETS[@]}"; do
  swift build \
    --package-path "$REPOSITORY_ROOT" \
    --scratch-path "$SCRATCH_DIR" \
    --target "$target" \
    -Xswiftc -emit-symbol-graph \
    -Xswiftc -emit-symbol-graph-dir \
    -Xswiftc "$SYMBOL_GRAPH_DIR"
done

xcrun docc convert "$CATALOG_DIR" \
  --additional-symbol-graph-dir "$SYMBOL_GRAPH_DIR" \
  --fallback-display-name Gangline \
  --fallback-bundle-identifier org.dataparallel-swift.gangline \
  --fallback-default-module-kind framework \
  --output-dir "$OUTPUT_DIR" \
  --transform-for-static-hosting \
  --warnings-as-errors

echo "Generated documentation at $OUTPUT_DIR"

if [[ $serve -eq 1 ]]; then
  if ! command -v python3 >/dev/null; then
    echo "error: python3 is required to serve the generated documentation" >&2
    exit 1
  fi

  exec python3 - \
    "$OUTPUT_DIR" \
    "$DOCC_PORT" \
    "${DOCUMENTATION_MODULES[@]}" <<'PYTHON'
import sys
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer


class NoCacheHandler(SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


directory = sys.argv[1]
port = int(sys.argv[2])
modules = sys.argv[3:]
handler = partial(NoCacheHandler, directory=directory)

with ThreadingHTTPServer(("127.0.0.1", port), handler) as server:
    host, selected_port = server.server_address
    print("Serving documentation:", flush=True)
    for module in modules:
        print(
            f"  http://{host}:{selected_port}/documentation/{module}/",
            flush=True,
        )

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
PYTHON
fi
