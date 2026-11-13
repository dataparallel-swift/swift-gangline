#!/bin/bash

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REPOSITORY_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
readonly DOCC_BUILD_DIR="${DOCC_BUILD_DIR:-"$REPOSITORY_ROOT/.build/docc"}"
readonly SYMBOL_GRAPH_DIR="$DOCC_BUILD_DIR/symbol-graphs"
readonly ARCHIVE_DIR="$DOCC_BUILD_DIR/archives"
readonly GANGLINE_CATALOG="$REPOSITORY_ROOT/Sources/Gangline/Gangline.docc"
readonly CORE_CATALOG="$REPOSITORY_ROOT/Sources/GanglineCore/GanglineCore.docc"
readonly MULTICORE_CATALOG="$REPOSITORY_ROOT/Sources/GanglineMulticore/GanglineMulticore.docc"
readonly SEQUENTIAL_CATALOG="$REPOSITORY_ROOT/Sources/GanglineSequential/GanglineSequential.docc"
readonly TEST_KIT_CATALOG="$REPOSITORY_ROOT/Sources/GanglineTestKit/GanglineTestKit.docc"
readonly GANGLINE_ARCHIVE="$ARCHIVE_DIR/Gangline.doccarchive"
readonly CORE_ARCHIVE="$ARCHIVE_DIR/GanglineCore.doccarchive"
readonly MULTICORE_ARCHIVE="$ARCHIVE_DIR/GanglineMulticore.doccarchive"
readonly SEQUENTIAL_ARCHIVE="$ARCHIVE_DIR/GanglineSequential.doccarchive"
readonly TEST_KIT_ARCHIVE="$ARCHIVE_DIR/GanglineTestKit.doccarchive"
readonly MERGED_ARCHIVE="$DOCC_BUILD_DIR/Gangline.doccarchive"
readonly OUTPUT_DIR="$DOCC_BUILD_DIR/html"
readonly SCRATCH_DIR="$DOCC_BUILD_DIR/swiftpm"
readonly EXAMPLE_SCRATCH_DIR="$DOCC_BUILD_DIR/examples-swiftpm"
readonly SNIPPET_DIR="$REPOSITORY_ROOT/Snippets"
readonly DOCC_PORT="${DOCC_PORT:-0}"
readonly DOCUMENTATION_MODULES=(
  "gangline"
  "ganglinecore"
  "ganglinemulticore"
  "ganglinesequential"
  "ganglinetestkit"
)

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

SWIFTC="$(xcrun --find swiftc)"
readonly SNIPPET_EXTRACT="$(dirname "${SWIFTC}")/snippet-extract"
if [[ ! -x "$SNIPPET_EXTRACT" ]]; then
  echo "error: snippet-extract was not found in the active Xcode toolchain" >&2
  exit 1
fi

for catalog in \
  "$GANGLINE_CATALOG" \
  "$CORE_CATALOG" \
  "$MULTICORE_CATALOG" \
  "$SEQUENTIAL_CATALOG" \
  "$TEST_KIT_CATALOG"; do
  if [[ ! -d "$catalog" ]]; then
    echo "error: documentation catalog was not found at $catalog" >&2
    exit 1
  fi
done

# Symbol graphs are emitted during compilation, so their scratch state must be
# cleared with them to prevent an incremental build from producing an empty archive.
rm -rf \
  "$SYMBOL_GRAPH_DIR" \
  "$ARCHIVE_DIR" \
  "$MERGED_ARCHIVE" \
  "$OUTPUT_DIR" \
  "$SCRATCH_DIR" \
  "$EXAMPLE_SCRATCH_DIR"
mkdir -p "$SYMBOL_GRAPH_DIR" "$ARCHIVE_DIR"

swift test \
  --package-path "$REPOSITORY_ROOT" \
  --scratch-path "$EXAMPLE_SCRATCH_DIR" \
  --filter GanglineDocumentationTests

build_symbol_graph() {
  local target="$1"
  local output="$SYMBOL_GRAPH_DIR/$target"
  mkdir -p "$output"
  swift build \
    --package-path "$REPOSITORY_ROOT" \
    --scratch-path "$SCRATCH_DIR/$target" \
    --target "$target" \
    -Xswiftc -emit-symbol-graph \
    -Xswiftc -emit-symbol-graph-dir \
    -Xswiftc "$output"

  find "$output" \
    -type f \
    -name '*.symbols.json' \
    ! -name "$target.symbols.json" \
    ! -name "$target@*.symbols.json" \
    -delete
}

build_symbol_graph GanglineCore
build_symbol_graph GanglineMulticore
build_symbol_graph GanglineSequential
build_symbol_graph GanglineTestKit
build_symbol_graph Gangline

snippet_files=("$SNIPPET_DIR"/*.swift)
if [[ ! -e "${snippet_files[0]}" ]]; then
  echo "error: no documentation snippets were found at $SNIPPET_DIR" >&2
  exit 1
fi

"$SNIPPET_EXTRACT" \
  --output "$SYMBOL_GRAPH_DIR/Gangline/swift-gangline-snippets.symbols.json" \
  --module-name swift-gangline \
  "${snippet_files[@]}"
cp \
  "$SYMBOL_GRAPH_DIR/Gangline/swift-gangline-snippets.symbols.json" \
  "$SYMBOL_GRAPH_DIR/GanglineMulticore/swift-gangline-snippets.symbols.json"
cp \
  "$SYMBOL_GRAPH_DIR/Gangline/swift-gangline-snippets.symbols.json" \
  "$SYMBOL_GRAPH_DIR/GanglineTestKit/swift-gangline-snippets.symbols.json"

convert_module() {
  local catalog="$1"
  local symbol_graphs="$2"
  local display_name="$3"
  local bundle_identifier="$4"
  local output="$5"
  shift 5

  xcrun docc convert "$catalog" \
    --additional-symbol-graph-dir "$symbol_graphs" \
    --fallback-display-name "$display_name" \
    --fallback-bundle-identifier "$bundle_identifier" \
    --fallback-default-module-kind framework \
    --output-dir "$output" \
    --enable-experimental-external-link-support \
    --enable-experimental-overloaded-symbol-presentation \
    --warnings-as-errors \
    "$@"
}

convert_module \
  "$CORE_CATALOG" \
  "$SYMBOL_GRAPH_DIR/GanglineCore" \
  GanglineCore \
  org.dataparallel-swift.ganglinecore \
  "$CORE_ARCHIVE"

convert_module \
  "$MULTICORE_CATALOG" \
  "$SYMBOL_GRAPH_DIR/GanglineMulticore" \
  GanglineMulticore \
  org.dataparallel-swift.ganglinemulticore \
  "$MULTICORE_ARCHIVE" \
  --dependency "$CORE_ARCHIVE"

convert_module \
  "$SEQUENTIAL_CATALOG" \
  "$SYMBOL_GRAPH_DIR/GanglineSequential" \
  GanglineSequential \
  org.dataparallel-swift.ganglinesequential \
  "$SEQUENTIAL_ARCHIVE" \
  --dependency "$CORE_ARCHIVE"

convert_module \
  "$TEST_KIT_CATALOG" \
  "$SYMBOL_GRAPH_DIR/GanglineTestKit" \
  GanglineTestKit \
  org.dataparallel-swift.ganglinetestkit \
  "$TEST_KIT_ARCHIVE" \
  --dependency "$CORE_ARCHIVE"

convert_module \
  "$GANGLINE_CATALOG" \
  "$SYMBOL_GRAPH_DIR/Gangline" \
  Gangline \
  org.dataparallel-swift.gangline \
  "$GANGLINE_ARCHIVE" \
  --dependency "$CORE_ARCHIVE"

xcrun docc merge \
  "$GANGLINE_ARCHIVE" \
  "$CORE_ARCHIVE" \
  "$MULTICORE_ARCHIVE" \
  "$SEQUENTIAL_ARCHIVE" \
  "$TEST_KIT_ARCHIVE" \
  --synthesized-landing-page-name Gangline \
  --synthesized-landing-page-kind Package \
  --synthesized-landing-page-topics-style detailedGrid \
  --output-path "$MERGED_ARCHIVE"

xcrun docc process-archive transform-for-static-hosting \
  "$MERGED_ARCHIVE" \
  --output-path "$OUTPUT_DIR"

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
    print(f"  http://{host}:{selected_port}/documentation/", flush=True)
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
