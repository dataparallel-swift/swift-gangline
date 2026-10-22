#!/usr/bin/env bash

set -euo pipefail
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

usage() {
  cat <<'EOF'
Usage: scripts/check-linux.sh [options] [checks...] [-- test-arguments...]

Checks: tests (default), build, codegen, consumers, docs, asan, tsan, benchmarks.
  --swift VERSION         Select swift:VERSION-noble on macOS.
  --image IMAGE           Select a container image on macOS.
  --configuration CONFIG  Debug or release for ordinary builds/tests (default release).
  --scratch-root PATH     Repo-relative build root (default .build/checks).
  --log-dir PATH          Host log root; a toolchain subdirectory is added.
                          Default: SCRATCH_ROOT/TOOLCHAIN/logs.
  --snippet-graph PATH    Supply snippet symbols for native Linux DocC checks.
  --help                  Show this help.

Toolchains and checks get separate scratch directories. ASan/TSan, consumers and
docs use debug; codegen and benchmark smoke use release. Tests treat warnings as
errors. TSan uses serial test scheduling; backend child work stays concurrent.
On native Linux the installed compiler is used, regardless of --swift/--image.
EOF
}

image="${SWIFT_IMAGE:-docker.io/library/swift:6.3.3-noble}"
configuration="${SWIFT_BUILD_CONFIGURATION:-release}"
scratch_root=.build/checks
log_dir=
snippet_graph=
checks=()
test_args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --swift|--image|--configuration|--scratch-root|--log-dir|--snippet-graph)
      if [[ $# -lt 2 || -z "$2" || "$2" == --* ]]; then echo "error: $1 requires a value" >&2; exit 2; fi
      case "$1" in
        --swift) image="docker.io/library/swift:$2-noble" ;;
        --image) image="$2" ;;
        --configuration) configuration="$2" ;;
        --scratch-root) scratch_root="$2" ;;
        --log-dir) log_dir="$2" ;;
        --snippet-graph) snippet_graph="$2" ;;
      esac
      shift 2 ;;
    --help) usage; exit 0 ;;
    --) shift; test_args=("$@"); break ;;
    tests|build|codegen|consumers|docs|asan|tsan|benchmarks) checks+=("$1"); shift ;;
    *) echo "error: unknown option or check '$1'" >&2; exit 2 ;;
  esac
done
case "${configuration}" in debug|release) ;; *) echo 'error: configuration must be debug or release' >&2; exit 2 ;; esac
case "/${scratch_root}/" in
  //*|*/../*|*/./*|//) echo 'error: --scratch-root must be a nonempty repo-relative path without dot segments' >&2; exit 2 ;;
esac
if [[ ${#checks[@]} -eq 0 ]]; then checks=(tests); fi
if [[ ${#test_args[@]} -gt 0 && " ${checks[*]} " != *' tests '* ]]; then
  echo 'error: trailing test arguments require the tests check' >&2
  exit 2
fi

toolchain="${image}"
if [[ "$(uname -s)" == Linux ]]; then toolchain="$(swift --version | sed -n '1p')"; fi
toolchain="$(printf '%s' "${toolchain}" | tr -c '[:alnum:].-' '_')"
scratch="${scratch_root}/${toolchain}"
if [[ -n "${log_dir}" ]]; then log_dir="${log_dir}/${toolchain}"; else log_dir="${scratch}/logs"; fi

run_check() {
  if [[ -n "${prepare_graph}" ]]; then bash scripts/extract-snippets.sh "${prepare_graph}" || return $?; fi
  bash scripts/run-linux.sh --image "${image}" --configuration "${selected_configuration}" \
    --scratch-path "${check_scratch}" -- "${command[@]}"
}

for check in "${checks[@]}"; do
  prepare_graph=
  selected_configuration="${configuration}"
  case "${check}" in asan|tsan|consumers|docs) selected_configuration=debug ;; codegen|benchmarks) selected_configuration=release ;; esac
  check_scratch="${scratch}/${check}-${selected_configuration}"
  case "${check}" in
    tests)
      command=(bash scripts/test-linux.sh -Xswiftc -warnings-as-errors)
      if [[ ${#test_args[@]} -gt 0 ]]; then command+=("${test_args[@]}"); fi
      ;;
    build) command=(bash scripts/build-linux.sh -Xswiftc -warnings-as-errors) ;;
    codegen) command=(env "GANGLINE_CODEGEN_SCRATCH_PATH=${check_scratch}" bash scripts/check-codegen.sh) ;;
    consumers) command=(env "GANGLINE_CONSUMER_SCRATCH_PATH=${check_scratch}" bash scripts/test-consumers.sh) ;;
    benchmarks) command=(bash scripts/run-benchmarks-linux.sh --smoke) ;;
    asan) command=(bash scripts/test-asan-linux.sh) ;;
    tsan) command=(bash scripts/test-tsan-linux.sh --no-parallel) ;;
    docs)
      graph="${snippet_graph}"
      if [[ -z "${graph}" && "$(uname -s)" == Darwin ]]; then
        graph="${check_scratch}/snippets.symbols.json"
        prepare_graph="${graph}"
      fi
      command=(bash scripts/check-docs-linux.sh --output-dir "${check_scratch}")
      if [[ -n "${graph}" ]]; then command+=(--snippet-graph "${graph}"); fi
      ;;
  esac
  printf '\n==> %s (%s); log: %s/%s-%s.log\n' "${check}" "${selected_configuration}" "${log_dir}" "${check}" "${selected_configuration}"
  mkdir -p "${log_dir}"
  run_check 2>&1 | tee "${log_dir}/${check}-${selected_configuration}.log"
done
