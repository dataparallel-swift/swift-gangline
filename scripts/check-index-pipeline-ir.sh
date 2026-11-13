#!/usr/bin/env bash

set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 || ( $# == 2 && "${2:-}" != --require-fusion ) ]]; then
  echo "Usage: $0 CAPTURE_DIRECTORY [--require-fusion]" >&2
  exit 2
fi
CAPTURE="$1"
awk -v output="${CAPTURE}" -v required="${2:-}" '
  BEGIN { print "rank\tstack_slots\theap_allocations\tdrain_calls\tproducer_calls\tindirect_calls\tfadd" }
  /^define .*library[23].*CtF.*\{/ {
    rank=($0 ~ /library2/ ? 2 : 3)
    active=1; stack=0; heap=0; drain=0; producer=0; indirect=0; fadd=0
    file=output "/library" rank "-sync.ll"
    functions++
  }
  active {
    print >file
    if ($0 ~ /alloca /) stack++
    if ($0 ~ /call .*@swift_allocObject/) heap++
    if ($0 ~ /call .*PullV.*drain/) drain++
    if ($0 ~ /call .*source[23].*cfU_/) producer++
    if ($0 ~ /call [^@]* %[[:alnum:]_.]+\(/) indirect++
    if ($0 ~ /fadd double/) fadd++
  }
  active && /^}/ {
    print rank "\t" stack "\t" heap "\t" drain "\t" producer "\t" indirect "\t" fadd
    close(file); active=0
    if (required && (stack || heap || drain || producer || indirect || !fadd)) bad=1
  }
  END {
    if (functions != 2) { print "error: expected two synchronous workload functions" >"/dev/stderr"; exit 1 }
    if (bad) { print "error: synchronous workload fusion requirement failed" >"/dev/stderr"; exit 1 }
  }
' "${CAPTURE}/benchmarks.ll" | tee "${CAPTURE}/ir-summary.tsv"
