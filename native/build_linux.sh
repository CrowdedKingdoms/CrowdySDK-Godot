#!/usr/bin/env bash
# Builds the Crowdy SDK GDExtension for Linux (x86_64) into addons/crowdy_sdk/bin.
#
# godot-cpp and CrowdyCPP are built from the third_party submodules into the same build tree.
# libcurl (8.13 or newer with WebSockets, which the Game Kit needs), OpenSSL and libopus come
# from vcpkg: vcpkg install curl[websockets] openssl opus --triplet x64-linux
#
# Usage: native/build_linux.sh <vcpkg root> [Release|RelWithDebInfo]
# The vcpkg root defaults to $VCPKG_ROOT. Delete native/build-linux after changing it.
set -euo pipefail

native_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
build_dir="$native_dir/build-linux"
vcpkg_root="${1:-${VCPKG_ROOT:-}}"
config="${2:-Release}"

toolchain="$vcpkg_root/scripts/buildsystems/vcpkg.cmake"
if [[ ! -f "$toolchain" ]]; then
    echo "No vcpkg toolchain at $toolchain" >&2
    exit 1
fi

cmake -S "$native_dir" -B "$build_dir" \
    -DCMAKE_TOOLCHAIN_FILE="$toolchain" \
    -DCMAKE_BUILD_TYPE="$config"
cmake --build "$build_dir" --parallel

echo "Built into $(cd "$native_dir/../addons/crowdy_sdk/bin" && pwd)"
