#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH_PATH="${SWIFT_SCRATCH_PATH:-${GANGLINE_CODEGEN_SCRATCH_PATH:-${ROOT_DIR}/.build/codegen}}"
MODULE_CACHE_PATH="${SCRATCH_PATH}/module-cache"
FIXTURE_MODULE_PATH="${SCRATCH_PATH}/GanglineCodegenFixtures.swiftmodule"
IR_PATH="${SCRATCH_PATH}/GanglineCodegen.ll"

mkdir -p "${SCRATCH_PATH}" "${MODULE_CACHE_PATH}"

swift build \
  --package-path "${ROOT_DIR}" \
  --scratch-path "${SCRATCH_PATH}/package" \
  -c release >/dev/null

BIN_PATH="$(
  swift build \
    --package-path "${ROOT_DIR}" \
    --scratch-path "${SCRATCH_PATH}/package" \
    -c release \
    --show-bin-path
)"
if [[ -d "${BIN_PATH}/Modules" ]]; then
  MODULE_PATH="${BIN_PATH}/Modules"
else
  # Swift 6.4's Swift Build layout places module bundles beside the products.
  MODULE_PATH="${BIN_PATH}"
fi

swiftc \
  -swift-version 6 \
  -O \
  -parse-as-library \
  -emit-module \
  -module-name GanglineCodegenFixtures \
  -module-cache-path "${MODULE_CACHE_PATH}" \
  -I "${MODULE_PATH}" \
  "${ROOT_DIR}/Benchmarks/Codegen/GanglineCodegenFixtures.swift" \
  -emit-module-path "${FIXTURE_MODULE_PATH}"

swiftc \
  -swift-version 6 \
  -O \
  -parse-as-library \
  -emit-ir \
  -module-cache-path "${MODULE_CACHE_PATH}" \
  -I "${MODULE_PATH}" \
  -I "${SCRATCH_PATH}" \
  "${ROOT_DIR}/Benchmarks/Codegen/Probes.swift" \
  -o "${IR_PATH}"

swiftc -swift-version 6 -typecheck -module-cache-path "${MODULE_CACHE_PATH}" \
  -I "${MODULE_PATH}" "${ROOT_DIR}/Benchmarks/Codegen/IndexConstructors.swift"
for variant in BARE_LITERAL WRONG_INLINE_COUNT WRONG_RANK_ZERO WRONG_RANK_ONE WRONG_RANK_TWO \
  WRONG_RANK_THREE WRONG_SHAPE_COUNT WRONG_SHAPE_RANK; do
  case "${variant}" in
    BARE_LITERAL) diagnostic="cannot convert value of type '[Int]' to specified type 'Index<2>'" ;;
    WRONG_INLINE_COUNT|WRONG_SHAPE_COUNT) diagnostic="expected '2' elements in inline array literal, but got '3'" ;;
    WRONG_RANK_ZERO) diagnostic="referencing initializer 'init()' on 'Index' requires the types '1' and '0' be equivalent" ;;
    WRONG_RANK_ONE) diagnostic='no exact matches in call to initializer' ;;
    WRONG_RANK_TWO) diagnostic="referencing initializer 'init(_:_:)' on 'Index' requires the types '3' and '2' be equivalent" ;;
    WRONG_RANK_THREE) diagnostic="referencing initializer 'init(_:_:_:)' on 'Index' requires the types '2' and '3' be equivalent" ;;
    WRONG_SHAPE_RANK) diagnostic="cannot convert value of type 'Index<3>' to expected argument type 'Index<2>'" ;;
  esac
  if swiftc -swift-version 6 -typecheck -module-cache-path "${MODULE_CACHE_PATH}" \
    -I "${MODULE_PATH}" -D "${variant}" "${ROOT_DIR}/Benchmarks/Codegen/IndexConstructors.swift" \
    >"${SCRATCH_PATH}/${variant}.log" 2>&1; then
    printf 'Index constructor check unexpectedly accepted %s\n' "${variant}" >&2
    exit 1
  else
    status=$?
  fi
  if [[ "${status}" -ne 1 ]]; then
    printf 'Index constructor compiler failed with status %s for %s\n' "${status}" "${variant}" >&2
    cat "${SCRATCH_PATH}/${variant}.log" >&2
    exit 1
  fi
  if ! grep -Fq "error: ${diagnostic}" "${SCRATCH_PATH}/${variant}.log"; then
    printf 'Index constructor check failed: unexpected diagnostic for %s\n' "${variant}" >&2
    cat "${SCRATCH_PATH}/${variant}.log" >&2
    exit 1
  fi
done

extract_function() {
  local marker="$1"
  sed -n "/define .*@${marker}(/,/^}/p" "${IR_PATH}"
}

extract_mangled_function() {
  local marker="$1"
  sed -n "/define .*${marker}.*(/,/^}/p" "${IR_PATH}"
}

fail() {
  printf 'codegen check failed: %s\n' "$1" >&2
  printf 'inspect %s for the generated optimised IR\n' "${IR_PATH}" >&2
  exit 1
}

VISIBLE_INDEX_IR="$(extract_function gangline_codegen_index_visible)"
CROSS_MODULE_INDEX_IR="$(extract_function gangline_codegen_index_cross_module)"
SCALAR_INDEX_IR="$(extract_function gangline_codegen_index_scalar)"
VECTOR_INDEX_IR="$(extract_function gangline_codegen_index_vector)"
VOLUME_INDEX_IR="$(extract_function gangline_codegen_index_volume)"
VISIBLE_PIPELINE_IMPLEMENTATION_IR="$(extract_mangled_function visiblePipeliney)"
VISIBLE_PIPELINE_IR="$(
  extract_function gangline_codegen_visible_pipeline
  printf '%s\n' "${VISIBLE_PIPELINE_IMPLEMENTATION_IR}"
)"
OPAQUE_PIPELINE_IR="$(extract_function gangline_codegen_opaque_pipeline)"
SYNC_TERMINAL_IR="$(extract_mangled_function visibleSynchronousTerminaly)"
RANK_TWO_DRAIN_IR="$(extract_mangled_function visibleRankTwoDrain)"
RANK_ONE_DECODE_IR="$(extract_mangled_function visibleRankOneDecode)"
COMBINING_UPDATE_IR="$(extract_mangled_function visibleCombiningUpdate)"
DIRECT_UPDATE_IR="$(extract_mangled_function directCombiningUpdate)"
COMBINING_SCATTER_IR="$(extract_mangled_function visibleCombiningScatter)"
COMBINING_REPLACEMENT_IR="$(extract_mangled_function visibleCombiningReplacement)"
COMBINING_REFERENCE_IR="$(extract_mangled_function visibleCombiningReferenceReplacement)"
DIRECT_REFERENCE_IR="$(extract_mangled_function directReferenceReplacement)"
ZIP_FOUR_IR="$(extract_mangled_function visibleZipFour)"
ZIP_FIVE_IR="$(extract_mangled_function visibleZipFive)"
ZIP_SIX_IR="$(extract_mangled_function visibleZipSix)"
CONTRAZIP_FOUR_IR="$(extract_mangled_function visibleContrazipFour)"
CONTRAZIP_FIVE_IR="$(extract_mangled_function visibleContrazipFive)"
CONTRAZIP_SIX_IR="$(extract_mangled_function visibleContrazipSix)"
CONTRAMAP_FOUR_IR="$(extract_mangled_function visibleContramapFour)"
CONTRAMAP_FIVE_IR="$(extract_mangled_function visibleContramapFive)"
CONTRAMAP_SIX_IR="$(extract_mangled_function visibleContramapSix)"
SYNC_ARRAY_IR="$(extract_mangled_function visibleSynchronousArrayy)"
SYNC_REFERENCE_ARRAY_IR="$(extract_mangled_function visibleSynchronousReferenceArrayy)"
SYNC_CHUNKS_IR="$(extract_mangled_function visibleSynchronousChunkReduction)"
SYNC_TREE_IR="$(extract_mangled_function visibleSynchronousTreeReduction)"
AXIS_MATRIX_IR="$(extract_mangled_function visibleMatrixAxisReduction)"
AXIS_VOLUME_IR="$(extract_mangled_function visibleVolumeAxisReduction)"
SEGMENT_OFFSETS_IR="$(extract_mangled_function visibleSegmentOffsetsReduction)"
SEGMENT_RANGES_IR="$(extract_mangled_function visibleSegmentRangesReduction)"
ROUTING_IR="$(extract_mangled_function visibleSynchronousRouting)"
VALUE_SCATTER_IR="$(extract_mangled_function visibleSynchronousValueScatter)"
INDEXED_GATHER_IR="$(extract_mangled_function visibleSynchronousIndexedGather)"
INDEXED_SCATTER_IR="$(extract_mangled_function visibleSynchronousIndexedScatter)"
BROADCAST_IR="$(extract_mangled_function visibleSynchronousBroadcast)"

[[ -n "${VISIBLE_INDEX_IR}" ]] || fail "visible Index probe marker is missing"
[[ -n "${CROSS_MODULE_INDEX_IR}" ]] || fail "cross-module Index probe marker is missing"
[[ -n "${VISIBLE_PIPELINE_IR}" ]] || fail "visible pipeline probe marker is missing"
[[ -n "${VISIBLE_PIPELINE_IMPLEMENTATION_IR}" ]] || fail "visible pipeline implementation is missing"
[[ -n "${OPAQUE_PIPELINE_IR}" ]] || fail "opaque pipeline probe marker is missing"
[[ -n "${SYNC_TERMINAL_IR}" ]] || fail "synchronous terminal implementation is missing"
[[ -n "${SYNC_ARRAY_IR}" ]] || fail "synchronous Array implementation is missing"
[[ -n "${SYNC_REFERENCE_ARRAY_IR}" ]] || fail "synchronous reference Array implementation is missing"
[[ -n "${SYNC_CHUNKS_IR}" ]] || fail "synchronous chunk reduction implementation is missing"
[[ -n "${SYNC_TREE_IR}" ]] || fail "synchronous tree reduction implementation is missing"

if ! grep -Eq 'define .*@gangline_codegen_index_visible\(i64[^,]*, i64' <<<"${VISIBLE_INDEX_IR}"; then
  fail "Index<2> did not lower to two scalar Int arguments"
fi

if grep -Eq 'alloca|llvm\.memcpy|swift_allocObject' <<<"${VISIBLE_INDEX_IR}"; then
  fail "visible Index<2> arithmetic retained aggregate storage or allocation"
fi

if ! grep -Eq 'call swiftcc i64 .*crossModuleIndexSum.*\(i64[^,]*, i64' \
  <<<"${CROSS_MODULE_INDEX_IR}"; then
  fail "the opaque cross-module Index<2> call did not use two scalar Int arguments"
fi

if grep -Eq 'alloca|llvm\.memcpy|swift_allocObject' <<<"${CROSS_MODULE_INDEX_IR}"; then
  fail "the cross-module Index<2> call retained aggregate storage or allocation"
fi

for body in "${SCALAR_INDEX_IR}" "${VECTOR_INDEX_IR}" "${VOLUME_INDEX_IR}"; do
  [[ -n "${body}" ]] || fail "rank-zero/one/three Index probe marker is missing"
  if grep -Eq 'alloca|llvm\.memcpy|swift_allocObject' <<<"${body}"; then
    fail "rank-zero/one/three Index retained aggregate storage or allocation"
  fi
done
grep -Eq 'call swiftcc i64 .*crossModuleScalarIndex.*\(\)' <<<"${SCALAR_INDEX_IR}" \
  || fail "rank-zero Index was not erased at the opaque call boundary"
grep -Eq 'call swiftcc i64 .*crossModuleVectorIndex.*\(i64' <<<"${VECTOR_INDEX_IR}" \
  || fail "rank-one Index was not passed as a scalar Int"
grep -Eq 'call swiftcc i64 .*crossModuleVolumeIndex.*\(i64[^,]*, i64[^,]*, i64' <<<"${VOLUME_INDEX_IR}" \
  || fail "rank-three Index was not passed as three scalar Ints"

if grep -Eq 'call [^@]* %[[:alnum:]_.]+\(' <<<"${VISIBLE_PIPELINE_IR}"; then
  fail "the visible pointwise pipeline retained an indirect call"
fi

if grep -Eq 'llvm\.memcpy|swift_allocObject|swift_retain|swift_release' <<<"${VISIBLE_PIPELINE_IR}"; then
  fail "the visible pointwise pipeline retained closure allocation or copying"
fi

OPAQUE_INDIRECT_CALLS="$(grep -Ec 'call [^@]* %[[:alnum:]_.]+\(' <<<"${OPAQUE_PIPELINE_IR}" || true)"

for updated in "${COMBINING_UPDATE_IR}" "${DIRECT_UPDATE_IR}" "${COMBINING_SCATTER_IR}"; do
  [[ -n "${updated}" ]] || fail "combining update/control/scatter probe marker is missing"
  if grep -Eq 'call [^@]* %[[:alnum:]_.]+\(|alloca|llvm\.memcpy|llvm\.memmove|swift_allocObject|swift_slowAlloc|swift_retain|swift_release' <<<"${updated}"; then
    fail "combining update retained indirect calls, intermediate storage or closure ownership overhead"
  fi
  grep -Eq 'fadd (double|<[0-9]+ x double>)' <<<"${updated}" || fail "combining update did not expose its addition"
  grep -Eq 'store (double|<[0-9]+ x double>)' <<<"${updated}" || fail "combining update did not expose its output write"
done
for operation in load store fadd; do
  actual="$(grep -Ec "${operation} (double|<[0-9]+ x double>)" <<<"${COMBINING_UPDATE_IR}" || true)"
  expected="$(grep -Ec "${operation} (double|<[0-9]+ x double>)" <<<"${DIRECT_UPDATE_IR}" || true)"
  [[ "${actual}" == "${expected}" ]] || fail "combining update has different ${operation} counts from its direct loop control"
done

for marker in visibleRankTwoBufferSink visibleRankTwoDirectCombiningScatter; do
  direct="$(extract_mangled_function "${marker}")"
  [[ -n "${direct}" ]] || fail "${marker} probe marker is missing"
  if grep -Eq 'call [^@]* %[[:alnum:]_.]+\(|swift_allocObject|swift_slowAlloc|swift_retain|swift_release' <<<"${direct}"; then
    fail "${marker} retained indirect calls, closure allocation or ownership overhead"
  fi
  grep -Eq 'store (float|<[0-9]+ x float>)' <<<"${direct}" || fail "${marker} did not expose its output write"
done
RANK_TWO_VIEW_NOTES=()
for marker in visibleRankTwoViewSink visibleRankTwoViewScatter; do
  # See docs/RANK-TWO-STORAGE-FUSION.md. Report surviving closures without
  # requiring that the compiler retain them.
  paired="$(extract_mangled_function "${marker}")"
  [[ -n "${paired}" ]] || fail "${marker} probe marker is missing"
  allocations="$(grep -Ec 'call .*@swift_(allocObject|slowAlloc)' <<<"${paired}" || true)"
  indirect="$(grep -Ec 'call [^@]* %[[:alnum:]_.]+\(' <<<"${paired}" || true)"
  RANK_TWO_VIEW_NOTES+=("${marker}: ${allocations} closure allocation site(s), ${indirect} indirect call site(s)")
done

[[ -n "${COMBINING_REPLACEMENT_IR}" ]] || fail "combining replacement probe marker is missing"
if grep -Eq '[[:space:]]load[[:space:]]|call [^@]* %[[:alnum:]_.]+\(|alloca|swift_allocObject|swift_slowAlloc|swift_retain|swift_release' <<<"${COMBINING_REPLACEMENT_IR}"; then
  fail "numeric combining replacement retained its unused read or closure overhead"
fi
grep -Eq 'store double' <<<"${COMBINING_REPLACEMENT_IR}" || fail "numeric combining replacement lost its assignment"

for replaced in "${COMBINING_REFERENCE_IR}" "${DIRECT_REFERENCE_IR}"; do
  [[ -n "${replaced}" ]] || fail "reference replacement/control probe marker is missing"
  if grep -Eq 'call [^@]* %[[:alnum:]_.]+\(|alloca|swift_allocObject|swift_slowAlloc' <<<"${replaced}"; then
    fail "reference combining replacement retained closure overhead"
  fi
  for operation in 'load ptr' 'store ptr' 'call .*@swift_(retain|unknownObjectRetain)\(' 'call .*@swift_(release|unknownObjectRelease)\('; do
    count="$(grep -Ec "${operation}" <<<"${replaced}" || true)"
    [[ "${count}" == 1 ]] || fail "reference replacement must have one old-value load, store, retain and release, like its direct control"
  done
done

for zipped in "${ZIP_FOUR_IR}" "${ZIP_FIVE_IR}" "${ZIP_SIX_IR}"; do
  [[ -n "${zipped}" ]] || fail "wide zip probe marker is missing"
  if grep -Eq 'call [^@]* %[[:alnum:]_.]+\(|alloca|llvm\.memcpy|llvm\.memmove|swift_allocObject|swift_slowAlloc|swift_retain|swift_release' <<<"${zipped}"; then
    fail "wide zip retained indirect calls, intermediate storage or closure ownership overhead"
  fi
  grep -Eq 'fadd (double|<[0-9]+ x double>)' <<<"${zipped}" || fail "wide zip did not expose its mapped addition"
  grep -Eq 'fmul (double|<[0-9]+ x double>)' <<<"${zipped}" || fail "wide zip did not expose its mapped multiplication"
  grep -Eq 'store (double|<[0-9]+ x double>)' <<<"${zipped}" || fail "wide zip did not expose its output write"
done

for mapped in "${CONTRAMAP_FOUR_IR}" "${CONTRAMAP_FIVE_IR}" "${CONTRAMAP_SIX_IR}"; do
  [[ -n "${mapped}" ]] || fail "wide contramap probe marker is missing"
  if grep -Eq 'call [^@]* %[[:alnum:]_.]+\(|alloca|llvm\.memcpy|llvm\.memmove|swift_allocObject|swift_slowAlloc|swift_retain|swift_release' <<<"${mapped}"; then
    fail "wide contramap retained indirect calls, intermediate storage or closure ownership overhead"
  fi
  grep -Eq 'fadd (double|<[0-9]+ x double>)' <<<"${mapped}" || fail "wide contramap did not expose its addition"
  grep -Eq 'fmul (double|<[0-9]+ x double>)' <<<"${mapped}" || fail "wide contramap did not expose its multiplication"
  grep -Eq 'store (double|<[0-9]+ x double>)' <<<"${mapped}" || fail "wide contramap did not expose its output write"
done

for arity in 4 5 6; do
  case "${arity}" in
    4) zipped="${CONTRAZIP_FOUR_IR}" ;;
    5) zipped="${CONTRAZIP_FIVE_IR}" ;;
    6) zipped="${CONTRAZIP_SIX_IR}" ;;
  esac
  [[ -n "${zipped}" ]] || fail "wide contrazip probe marker is missing"
  if grep -Eq 'call [^@]* %[[:alnum:]_.]+\(|alloca|llvm\.memcpy|llvm\.memmove|swift_allocObject|swift_slowAlloc|swift_retain|swift_release' <<<"${zipped}"; then
    fail "wide contrazip retained indirect calls, intermediate storage or closure ownership overhead"
  fi
  stores="$(grep -Ec 'store (double|<[0-9]+ x double>)' <<<"${zipped}" || true)"
  [[ "${stores}" -ge "${arity}" ]] || fail "wide contrazip did not expose every component write"
  grep -Eq 'fmul (double|<[0-9]+ x double>)' <<<"${zipped}" || fail "wide contrazip did not expose its component arithmetic"
done

if grep -Eq 'call [^@]* %[[:alnum:]_.]+\(|swift_allocObject|swift_retain|swift_release' <<<"${SYNC_TERMINAL_IR}"; then
  fail "the synchronous terminal retained an indirect call or closure ownership overhead"
fi
if ! grep -Eq 'store (double|<[0-9]+ x double>)' <<<"${SYNC_TERMINAL_IR}"; then
  fail "the synchronous terminal did not expose its output loop"
fi

[[ -n "${RANK_ONE_DECODE_IR}" ]] || fail "rank-one decode probe marker is missing"
if grep -Eq '[[:space:]](sdiv|udiv|srem|urem)[[:space:]]|call .*delinearize' <<<"${RANK_ONE_DECODE_IR}"; then
  fail "rank-one decode did not eliminate the outermost division"
fi

[[ -n "${RANK_TWO_DRAIN_IR}" ]] || fail "rank-two synchronous drain probe marker is missing"
RANK_TWO_NOTE='vectorisation not asserted on this target'
if grep -Eq '^target triple = "aarch64[^"]*-linux-' "${IR_PATH}"; then
  grep -Eq 'fadd <[0-9]+ x float>' <<<"${RANK_TWO_DRAIN_IR}" || fail "rank-two synchronous drain lost its vectorised addition"
  grep -Eq 'store <[0-9]+ x float>' <<<"${RANK_TWO_DRAIN_IR}" || fail "rank-two synchronous drain lost its vectorised store"
  RANK_TWO_NOTE='vectorised checked load/add/store loop'
fi

SYNC_REFERENCE_ARRAY_IR+=$'\n'"$(extract_mangled_function 'GanglineE_5using.*ArrayProbeReference')"
ARRAY_BODIES=("${SYNC_ARRAY_IR}" "${SYNC_REFERENCE_ARRAY_IR}")
MAX_ARRAY_ALLOCATIONS=1
ARRAY_NOTE='one final buffer allocation each for bitwise and reference elements, no flags or temporary element storage'
if swiftc --version | grep -Eq 'Swift version 6\.2\.'; then
  # Swift 6.2 outlines the standard Array initialiser, which can be shared by
  # both element types. Check storage across this fixture module.
  ARRAY_BODIES=("$(<"${IR_PATH}")")
  MAX_ARRAY_ALLOCATIONS=2
  ARRAY_NOTE='one final buffer allocation each, no flags or temporary element storage; Swift 6.2 retains pipeline closures'
else
  if grep -Eq 'call [^@]* %[[:alnum:]_.]+\(|swift_allocObject|swift_retain|swift_release' <<<"${SYNC_ARRAY_IR}"; then
    fail "synchronous Array materialization retained closure overhead"
  fi
  if ! grep -Eq 'store (double|<[0-9]+ x double>)' <<<"${SYNC_ARRAY_IR}"; then
    fail "synchronous Array materialization did not expose its output loop"
  fi
fi
for array in "${ARRAY_BODIES[@]}"; do
  if grep -Eq 'swift_slowAlloc|swift_slowDealloc|llvm\.memcpy|llvm\.memmove' <<<"${array}"; then
    fail "synchronous Array materialization retained scratch, flags or an element move"
  fi
  ARRAY_ALLOCATIONS="$(grep -Ec 'call .*allocateBufferUninitialized' <<<"${array}" || true)"
  [[ "${ARRAY_ALLOCATIONS}" -ge 1 && "${ARRAY_ALLOCATIONS}" -le "${MAX_ARRAY_ALLOCATIONS}" ]] ||
    fail "synchronous Array materialization must allocate only its final buffer"
done

REDUCTION_NOTE='visible folds, no indirect calls or closure allocation'
for reduction in "${SYNC_CHUNKS_IR}" "${SYNC_TREE_IR}"; do
  if swiftc --version | grep -Eq 'Swift version 6\.4([. ]|$)'; then
    # Swift 6.4 retains generic raw-buffer endpoint reabstraction thunks.
    # Keep this compiler-specific ceiling visible rather than claiming fusion.
    allocations="$(grep -Ec 'call .*@swift_allocObject' <<<"${reduction}" || true)"
    [[ "${allocations}" -le 11 ]] || fail "Swift 6.4 reduction exceeded its known 11-closure allocation ceiling"
    REDUCTION_NOTE='visible folds; Swift 6.4 retains endpoint thunks (at most 11 closure allocations per fixture)'
  elif grep -Eq 'call [^@]* %[[:alnum:]_.]+\(|swift_allocObject|swift_slowAlloc|swift_retain|swift_release' <<<"${reduction}"; then
    fail "synchronous reduction retained indirect calls, closure allocation or ownership overhead"
  fi
  if ! grep -Eq 'fadd double' <<<"${reduction}"; then
    fail "synchronous reduction did not expose its scalar fold"
  fi
done

for reduction in "${AXIS_MATRIX_IR}" "${AXIS_VOLUME_IR}" "${SEGMENT_OFFSETS_IR}" "${SEGMENT_RANGES_IR}"; do
  [[ -n "${reduction}" ]] || fail "axis/segmented reduction probe marker is missing"
  if grep -Eq 'call [^@]* %[[:alnum:]_.]+\(|swift_allocObject|swift_slowAlloc|swift_retain|swift_release' <<<"${reduction}"; then
    fail "axis/segmented reduction retained indirect calls, closure allocation or ownership overhead"
  fi
  additions="$(grep -Ec 'fadd double|call .*llvm\.vector\.reduce\.fadd' <<<"${reduction}" || true)"
  [[ "${additions}" -ge 2 ]] || fail "axis reduction did not expose both its ordered fold and final map"
  grep -Eq 'store (double|<[0-9]+ x double>)' <<<"${reduction}" || fail "axis reduction did not expose its final mapped write"
done

for routed in "${ROUTING_IR}" "${VALUE_SCATTER_IR}" "${INDEXED_GATHER_IR}" "${INDEXED_SCATTER_IR}" "${BROADCAST_IR}"; do
  [[ -n "${routed}" ]] || fail "index-routing probe marker is missing"
  if grep -Eq 'call [^@]* %[[:alnum:]_.]+\(|swift_allocObject|swift_slowAlloc|swift_retain|swift_release' <<<"${routed}"; then
    fail "index-routing pipeline retained indirect calls, closure allocation or ownership overhead"
  fi
  grep -Eq 'store (double|<[0-9]+ x double>)' <<<"${routed}" || fail "index-routing pipeline did not expose its output write"
done

swiftc -swift-version 6 -warnings-as-errors -O -parse-as-library \
  -module-cache-path "${MODULE_CACHE_PATH}" \
  "${ROOT_DIR}/Benchmarks/Codegen/LLVMIR.swift" \
  "${ROOT_DIR}/Benchmarks/Codegen/RouteIRCheck.swift" \
  -o "${SCRATCH_PATH}/check-route-ir"
"${SCRATCH_PATH}/check-route-ir" "${IR_PATH}" || fail "Array/borrowed route comparison failed"

SWIFT_SCRATCH_PATH="${SCRATCH_PATH}/index-workloads" bash "${ROOT_DIR}/scripts/check-index-codegen.sh"
bash "${ROOT_DIR}/scripts/check-slot-lock-codegen.sh" "${BIN_PATH}" "${SCRATCH_PATH}/slot-locks"
printf 'codegen checks passed\n'
printf '  Index<2>: scalarised in visible and opaque cross-module calls\n'
printf '  Index ranks zero/one/three: erased or scalar opaque-call arguments, no aggregate storage\n'
printf '  visible pointwise pipeline: no indirect calls or closure allocation\n'
printf '  zip arities four through six: mapped writes, no intermediate storage or closure overhead\n'
printf '  contrazip/contramap arities four through six: component writes/auxiliary reads fused, no intermediate storage or closure overhead\n'
printf '  synchronous terminal: visible output loop, no indirect calls or closure ownership overhead\n'
printf '  index conversion: no rank-one division; rank-two synchronous drain: %s\n' "${RANK_TWO_NOTE}"
printf '  combining sinks: fused update/scatter, direct-loop load/add/store counts; numeric unused read erased, reference replacement matches direct ownership counts\n'
printf '  direct rank-two storage sinks: visible writes, no indirect calls or closure overhead\n'
printf '  %s (diagnostic)\n' "${RANK_TWO_VIEW_NOTES[@]}"
printf '  synchronous Array: %s\n' "${ARRAY_NOTE}"
printf '  synchronous reductions: %s\n' "${REDUCTION_NOTE}"
printf '  lazy axis reductions: visible rank-two/three folds and mapped writes, no closure overhead\n'
printf '  lazy segmented reductions: offset/range adapters fused into ordered folds, no closure overhead\n'
printf '  index routing: slice/split/concat/shifted/broadcast, value scatter and indexed gather/scatter, no closure overhead\n'
printf '  Array/borrowed Int routes: sequential gather and scatter-add, no loop ARC or closure calls\n'
printf '  opaque pointwise pipeline: %s indirect call(s), reported only\n' "${OPAQUE_INDIRECT_CALLS}"
printf '  optimised IR: %s\n' "${IR_PATH}"
printf '  Index/Shape constructors: inferred ranks and eight expected compile-time rejections\n'
