#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 ]]; then
  echo "Usage: ANDROID_NDK_HOME=/path/to/android-ndk $0 <arm64-v8a|armeabi-v7a>" >&2
  exit 2
fi

abi=$1
case "$abi" in
  arm64-v8a)
    elf_class=ELF64
    elf_machine=AArch64
    interpreter=/system/bin/linker64
    ;;
  armeabi-v7a)
    elf_class=ELF32
    elf_machine=ARM
    interpreter=/system/bin/linker
    ;;
  *)
    echo "Unsupported Android ABI: $abi" >&2
    exit 2
    ;;
esac

: "${ANDROID_NDK_HOME:?Set ANDROID_NDK_HOME to the Android NDK r28c directory}"
ndk_dir=$(cd "$ANDROID_NDK_HOME" && pwd)
toolchain="$ndk_dir/build/cmake/android.toolchain.cmake"
ndk_bin="$ndk_dir/toolchains/llvm/prebuilt/linux-x86_64/bin"
if [[ ! -f "$toolchain" || ! -x "$ndk_bin/llvm-strip" ]]; then
  echo "A Linux x86_64 Android NDK is required: $ndk_dir" >&2
  exit 1
fi

cd "$(dirname "${BASH_SOURCE[0]}")/.."
build_dir="build-android-$abi"
output_dir="$build_dir/dist"

cmake -S . -B "$build_dir" \
  -DCMAKE_TOOLCHAIN_FILE="$toolchain" \
  -DANDROID_ABI="$abi" \
  -DANDROID_PLATFORM=android-24 \
  -DCMAKE_BUILD_TYPE=Release \
  -DENABLE_WEB_PLAYER=OFF \
  -DENABLE_VIDEO_SNAPSHOT=OFF
cmake --build "$build_dir" --parallel "$(nproc)"

mkdir -p "$output_dir"
"$ndk_bin/llvm-strip" -o "$output_dir/rtp2httpd" "$build_dir/rtp2httpd"
"$ndk_bin/llvm-readelf" -h -l "$output_dir/rtp2httpd" > "$build_dir/elf.txt"
grep -Eq "Class:[[:space:]]+${elf_class}$" "$build_dir/elf.txt"
grep -Eq "Machine:[[:space:]]+${elf_machine}$" "$build_dir/elf.txt"
grep -Eq 'Type:[[:space:]]+DYN' "$build_dir/elf.txt"
grep -Fq "[Requesting program interpreter: ${interpreter}]" "$build_dir/elf.txt"

cd "$output_dir"
sha256sum rtp2httpd > SHA256SUMS
