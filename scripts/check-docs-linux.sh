#!/usr/bin/env bash

set -euo pipefail
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"
output=.build/linux/docs
snippet_graph=
while [[ $# -gt 0 ]]; do
  case "$1" in
    --output-dir|--snippet-graph)
      if [[ $# -lt 2 || -z "$2" || "$2" == --* ]]; then echo "error: $1 requires a value" >&2; exit 2; fi
      case "$1" in --output-dir) output="$2" ;; --snippet-graph) snippet_graph="$2" ;; esac
      shift 2 ;;
    --help)
      echo 'Usage: scripts/check-docs-linux.sh [--output-dir PATH] [--snippet-graph PATH]'
      echo 'Tests snippets and strictly converts all five catalogs. Uses Xcode snippet-extract on macOS.'
      exit 0 ;;
    *) echo "error: unknown option '$1'" >&2; exit 2 ;;
  esac
done

mkdir -p "${output}"
output="$(cd "${output}" && pwd)"
if [[ "${output}" == / || "${output}" == "${ROOT_DIR}" ]]; then
  echo 'error: documentation output must be a dedicated build directory' >&2
  exit 2
fi
if [[ -z "${snippet_graph}" ]]; then
  snippet_graph="${output}/snippets.symbols.json"
  bash scripts/extract-snippets.sh "${snippet_graph}"
fi
if [[ ! -f "${snippet_graph}" ]]; then echo "error: snippet graph not found: ${snippet_graph}" >&2; exit 2; fi
if [[ "$(uname -s)" != Linux ]]; then
  # Translate repository paths before crossing the host/container mount boundary.
  case "${output}" in "${ROOT_DIR}"/*) output="${output#"${ROOT_DIR}/"}" ;; *) echo 'error: macOS docs output must be inside the repository' >&2; exit 2 ;; esac
  snippet_graph="$(cd "$(dirname "${snippet_graph}")" && pwd)/$(basename "${snippet_graph}")"
  case "${snippet_graph}" in
    "${ROOT_DIR}"/*) snippet_graph="${snippet_graph#"${ROOT_DIR}/"}" ;;
    *) echo 'error: macOS snippet graph must be inside the repository' >&2; exit 2 ;;
  esac
  exec bash scripts/run-linux.sh -- bash scripts/check-docs-linux.sh --output-dir "${output}" --snippet-graph "${snippet_graph}"
fi
command -v docc >/dev/null || { echo 'error: docc is required in the Linux toolchain' >&2; exit 1; }

swift test --package-path "${ROOT_DIR}" --scratch-path "${output}/examples" \
  -Xswiftc -warnings-as-errors --filter GanglineDocumentationTests

modules=(GanglineCore GanglineSequential GanglineMulticore GanglineTestKit Gangline)
mkdir -p "${output}/archives"
for module in "${modules[@]}"; do
  graphs="${output}/symbol-graphs/${module}"
  scratch="${output}/swiftpm/${module}"
  # Graph emission is a compiler side effect. Clear its matching incremental
  # state too, or an up-to-date build may emit no graph (or leave stale symbols).
  rm -rf "${graphs}" "${scratch}"
  mkdir -p "${graphs}"
  swift build --package-path "${ROOT_DIR}" --scratch-path "${scratch}" --target "${module}" \
    -Xswiftc -warnings-as-errors -Xswiftc -emit-symbol-graph \
    -Xswiftc -emit-symbol-graph-dir -Xswiftc "${graphs}"
  find "${graphs}" -type f -name '*.symbols.json' \
    ! -name "${module}.symbols.json" ! -name "${module}@*.symbols.json" -delete
  case "${module}" in
    Gangline|GanglineMulticore|GanglineTestKit) cp "${snippet_graph}" "${graphs}/swift-gangline-snippets.symbols.json" ;;
  esac
  args=()
  if [[ "${module}" != GanglineCore ]]; then args+=(--dependency "${output}/archives/GanglineCore.doccarchive"); fi
  docc convert "${ROOT_DIR}/Sources/${module}/${module}.docc" \
    --additional-symbol-graph-dir "${graphs}" \
    --fallback-display-name "${module}" \
    --fallback-bundle-identifier "org.dataparallel-swift.${module,,}" \
    --fallback-default-module-kind framework \
    --output-dir "${output}/archives/${module}.doccarchive" \
    --enable-experimental-external-link-support --enable-experimental-overloaded-symbol-presentation \
    --warnings-as-errors "${args[@]}"
done
printf 'Strict Linux documentation checks passed: %s/archives\n' "${output}"
