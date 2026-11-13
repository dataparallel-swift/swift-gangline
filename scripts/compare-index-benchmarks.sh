#!/usr/bin/env bash

set -euo pipefail

if [[ $# -lt 3 || $# -gt 5 ]]; then
  echo "Usage: $0 ALIAS_CAPTURE WRAPPER_CAPTURE OUTPUT [SAMPLES=31] [ROUNDS=5]" >&2
  exit 2
fi
ALIAS="$1"
WRAPPER="$2"
OUTPUT="$3"
SAMPLES="${4:-31}"
ROUNDS="${5:-5}"
for count in "${SAMPLES}" "${ROUNDS}"; do
  [[ "${count}" =~ ^[1-9][0-9]*$ ]] || { echo "error: counts must be positive integers" >&2; exit 2; }
done
[[ ! -e "${OUTPUT}" ]] || { echo "error: output already exists: ${OUTPUT}" >&2; exit 2; }
# Compare the complete captured workload, including added or removed files.
diff -r "${ALIAS}/sources/Benchmarks/Sources/GanglineBenchmarks" \
  "${WRAPPER}/sources/Benchmarks/Sources/GanglineBenchmarks"
if command -v sha256sum >/dev/null 2>&1; then
  checksum=(sha256sum)
else
  checksum=(shasum -a 256)
fi
mkdir -p "${OUTPUT}"
swiftc --version >"${OUTPUT}/runtime-toolchain.txt"
"${checksum[@]}" "${ALIAS}/GanglineBenchmarks" "${WRAPPER}/GanglineBenchmarks" >"${OUTPUT}/executables.sha256"
printf 'samples=%s\nrounds=%s\n' "${SAMPLES}" "${ROUNDS}" >"${OUTPUT}/configuration.txt"
for ((round = 1; round <= ROUNDS; round++)); do
  roles=(alias wrapper)
  if ((round % 2 == 0)); then roles=(wrapper alias); fi
  for role in "${roles[@]}"; do
    binary="${ALIAS}/GanglineBenchmarks"
    if [[ "${role}" == wrapper ]]; then binary="${WRAPPER}/GanglineBenchmarks"; fi
    "${binary}" --filter 'index /' --samples "${SAMPLES}" | tee "${OUTPUT}/${role}-${round}.log"
  done
done
"${checksum[@]}" --check "${OUTPUT}/executables.sha256"
for role in alias wrapper; do
  awk -v role="${role}" '/^index \/ / {
    key=$0; value=$(NF-1)
    sub(/[[:space:]]+[0-9.]+ ns\/element$/, "", key)
    print key "\t" role "\t" value
  }' "${OUTPUT}/${role}-"*.log
done | sort -t $'\t' -k1,1 -k2,2 -k3,3n | awk -F '\t' '
  function emit() {
    if (n) print key "\t" role "\t" values[1] "\t" values[int(n/2)+1] "\t" values[n]
  }
  BEGIN { print "case\tvariant\tmin_ns_per_element\tmedian_ns_per_element\tmax_ns_per_element" }
  $1 != key || $2 != role { emit(); key=$1; role=$2; n=0 }
  { values[++n]=$3 }
  END { emit() }
' | tee "${OUTPUT}/summary.tsv"
