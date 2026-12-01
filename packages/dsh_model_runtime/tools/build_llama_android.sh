#!/usr/bin/env bash
# Builds libdsh_llama.so for Android and copies it into the plugin's jniLibs.
#
# Required environment (or edit the defaults below):
#   LLAMA_CPP_DIR   llama.cpp source checkout (master snapshot is fine)
#   NDK             Android NDK root, e.g. .../ndk/28.2.13676358
#   ANDROID_HOME    Android SDK (used to find cmake 3.22.1 and ninja)
#
# Usage:
#   LLAMA_CPP_DIR=/path/to/llama.cpp NDK=/path/to/ndk ./tools/build_llama_android.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

LLAMA_CPP_DIR="${LLAMA_CPP_DIR:-$PLUGIN_DIR/third_party/llama.cpp}"
NDK="${NDK:-${ANDROID_NDK_HOME:-}}"
ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
BUILD_ROOT="${BUILD_ROOT:-$PLUGIN_DIR/build/llama-android}"
ABIS="${ABIS:-arm64-v8a x86_64}"
MIN_API="${MIN_API:-24}"

if [[ -z "$NDK" || ! -d "$NDK" ]]; then
    echo "NDK is not set or missing" >&2
    exit 2
fi
if [[ ! -f "$LLAMA_CPP_DIR/include/llama.h" ]]; then
    echo "LLAMA_CPP_DIR does not look like llama.cpp: $LLAMA_CPP_DIR" >&2
    exit 2
fi

CMAKE="${CMAKE:-}"
if [[ -z "$CMAKE" && -n "$ANDROID_HOME" && -x "$ANDROID_HOME/cmake/3.22.1/bin/cmake" ]]; then
    CMAKE="$ANDROID_HOME/cmake/3.22.1/bin/cmake"
fi
CMAKE="${CMAKE:-cmake}"

NINJA="${NINJA:-}"
if [[ -z "$NINJA" && -n "$ANDROID_HOME" && -x "$ANDROID_HOME/cmake/3.22.1/bin/ninja" ]]; then
    NINJA="$ANDROID_HOME/cmake/3.22.1/bin/ninja"
fi

case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) HOST_TAG=windows-x86_64 ;;
    Darwin*) HOST_TAG=darwin-x86_64 ;;
    *) HOST_TAG=linux-x86_64 ;;
esac
STRIP="$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin/llvm-strip"

OUT_DIR="$PLUGIN_DIR/android/src/main/jniLibs"
mkdir -p "$OUT_DIR"

for abi in $ABIS; do
    build_dir="$BUILD_ROOT/$abi"
    echo "==> $abi"
    "$CMAKE" -S "$PLUGIN_DIR/android/src/main/cpp" -B "$build_dir" -G Ninja \
        ${NINJA:+-DCMAKE_MAKE_PROGRAM="$NINJA"} \
        -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
        -DANDROID_ABI="$abi" \
        -DANDROID_PLATFORM="android-$MIN_API" \
        -DANDROID_STL=c++_static \
        -DCMAKE_BUILD_TYPE=Release \
        -DLLAMA_CPP_DIR="$LLAMA_CPP_DIR"

    if [[ -n "$NINJA" ]]; then
        "$NINJA" -C "$build_dir" dsh_llama
    else
        "$CMAKE" --build "$build_dir" --target dsh_llama
    fi

    "$STRIP" --strip-unneeded "$build_dir/libdsh_llama.so"
    mkdir -p "$OUT_DIR/$abi"
    cp "$build_dir/libdsh_llama.so" "$OUT_DIR/$abi/libdsh_llama.so"
    echo "    -> $OUT_DIR/$abi/libdsh_llama.so"
done

echo
echo "ELFs:"
for abi in $ABIS; do
    file "$OUT_DIR/$abi/libdsh_llama.so" 2>/dev/null || true
done

if command -v python3 >/dev/null 2>&1; then
    python3 "$PLUGIN_DIR/tools/check_elf_alignment.py" "$OUT_DIR" || true
fi
