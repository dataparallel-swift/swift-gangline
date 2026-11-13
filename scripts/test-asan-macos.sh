#!/bin/bash

set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
scratch_path="${GANGLINE_ASAN_SCRATCH_PATH:-/tmp/swift-gangline-asan-macos}"

cd "$repo_root"

swift build \
  --build-tests \
  --sanitize address \
  --scratch-path "$scratch_path"

bin_path="$(swift build --show-bin-path --scratch-path "$scratch_path")"

shopt -s nullglob
test_bundles=("$bin_path"/*PackageTests.xctest)
if [[ ${#test_bundles[@]} -ne 1 ]]; then
  echo "expected one package test bundle in $bin_path, found ${#test_bundles[@]}" >&2
  exit 1
fi

test_bundle="${test_bundles[0]}"
product="$(basename "$test_bundle" .xctest)"
link_file_list="$bin_path/$product.product/Objects.LinkFileList"
test_executable="$bin_path/$product-asan"
platform_path="$(xcrun --sdk macosx --show-sdk-platform-path)"
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
framework_path="$platform_path/Developer/Library/Frameworks"
runtime_resource_path="$(swiftc -print-target-info | plutil -extract paths.runtimeResourcePath raw -o - -)"
testing_library_path="$runtime_resource_path/macosx/testing"
testing_link_args=()

if [[ -d "$testing_library_path" ]]; then
  testing_link_args=(
    -I "$testing_library_path"
    -L "$testing_library_path"
    -Xlinker -rpath
    -Xlinker "$testing_library_path"
  )
fi

if [[ ! -f "$link_file_list" ]]; then
  echo "test object file list not found at $link_file_list" >&2
  exit 1
fi

# SwiftPM's signed test helper cannot load a sanitizer runtime on affected
# Xcode releases. Relink its generated runner so ASan is present at launch.
# The optional array expansion below supports empty arrays under Bash 3.2 nounset.
swiftc \
  -sanitize=address \
  -L "$bin_path" \
  -o "$test_executable" \
  -module-name "${product//-/_}" \
  -sdk "$sdk_path" \
  -Xlinker -no_warn_duplicate_libraries \
  @"$link_file_list" \
  ${testing_link_args[@]+"${testing_link_args[@]}"} \
  -F "$framework_path" \
  -F "$platform_path/Developer/Library/PrivateFrameworks" \
  -I "$platform_path/Developer/usr/lib" \
  -L "$platform_path/Developer/usr/lib"

DYLD_FRAMEWORK_PATH="$framework_path${DYLD_FRAMEWORK_PATH:+:$DYLD_FRAMEWORK_PATH}" \
  "$test_executable" \
  --test-bundle-path "$test_executable" \
  --testing-library swift-testing \
  --enable-swift-testing
