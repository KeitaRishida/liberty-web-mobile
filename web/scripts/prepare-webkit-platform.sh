#!/usr/bin/env bash
# Prepare only the public WebAssembly platform libraries and runtime locally.
# This does not use a disc, generate game code, link a game, or package assets.
set -eo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
SDK="${EMSDK_DIR:-${EMSDK:-$HOME/emsdk}}"
JOBS="${JOBS:-2}"
if ! [[ "$JOBS" =~ ^[1-9][0-9]*$ ]]; then
  echo "JOBS must be a positive integer." >&2
  exit 2
fi
if [ ! -f "$SDK/emsdk_env.sh" ]; then
  echo "Emscripten SDK not found at $SDK. Install and activate 7.0.5 first." >&2
  exit 1
fi
source "$SDK/emsdk_env.sh"
export EMSDK_DIR="$SDK" JOBS
for cmd in git python3 cmake ninja em++ emar emcmake emconfigure; do
  command -v "$cmd" >/dev/null || { echo "Missing tool: $cmd" >&2; exit 1; }
done
build="$ROOT/web/build"
tp="$ROOT/web/build-tp"
logs="$build/ios-platform-logs"
mkdir -p "$logs"
exec > >(tee "$logs/full-build.log") 2>&1
em++ --version

echo "=== 1/4 Initialize public library submodules ==="
base=glue/rexglue-sdk-main/thirdparty
libs=(cli11 libmspack FFmpeg tomlplusplus simde xxHash spdlog fmt snappy utfcpp imgui sdl3 o1heap vulkan-headers inja)
paths=()
for lib in "${libs[@]}"; do paths+=("$base/$lib"); done
git submodule update --init --depth 1 --jobs 4 -- thirdparty/json "${paths[@]}"
python3 tools/setup_repo.py --prepare-only --only libmspack-xmem
mspack="$ROOT/$base/libmspack"
grep -q 'uncompressed_block_padding' "$mspack/cabextract/mspack/lzx.h"
grep -q 'uncompressed_block_padding = 1' "$mspack/cabextract/mspack/lzxd.c"

echo "=== 2/4 Configure FFmpeg for wasm64 ==="
(
  cd "$ROOT/$base/FFmpeg"
  trap 'if test -f ffbuild/config.log; then cp ffbuild/config.log "$logs/ffmpeg-probes.log"; fi' EXIT
  emconfigure ./configure \
    --arch=wasm64 --target-os=none --enable-cross-compile \
    --cc=emcc --cxx=em++ --ar=emar --ranlib=emranlib --nm=emnm \
    --extra-cflags="-m64 -pthread -msimd128" \
    --extra-ldflags="-m64 -pthread" \
    --disable-asm --disable-inline-asm --disable-x86asm \
    --disable-autodetect --disable-programs --disable-doc --disable-network \
    --disable-avdevice --disable-avformat --disable-avfilter \
    --disable-swresample --disable-swscale --disable-postproc \
    --disable-symver --disable-everything \
    --enable-avcodec --enable-avutil --enable-pthreads \
    --enable-decoder=mp3float,mp3,wmapro,wmav2,xmaframes \
    --enable-parser=mpegaudio --enable-bsf=null \
    2>&1 | tee "$logs/ffmpeg-configure.log"
  cp config.h "$logs/ffmpeg-config.h"
  cp libavutil/avconfig.h "$logs/ffmpeg-avconfig.h"
  grep -q '^#define CONFIG_XMAFRAMES_DECODER 1' config.h
  grep -q '^#define CONFIG_WMAPRO_DECODER 1' config.h
)

echo "=== 3/4 Build platform libraries ==="
emcmake cmake -S "$ROOT/web/thirdparty" -B "$tp" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DCMAKE_C_FLAGS="-m64 -pthread -msimd128" \
  -DCMAKE_CXX_FLAGS="-m64 -pthread -msimd128 -fno-char8_t -DFMT_USE_CONSTEVAL=0" \
  2>&1 | tee "$logs/configure.log"
cmake --build "$tp" --parallel "$JOBS" 2>&1 | tee "$logs/build.log"
find "$tp" -name '*.a' -print | tee "$logs/static-libraries.txt"
test -s "$logs/static-libraries.txt"

echo "=== 4/4 Compile public compatibility runtime ==="
cp -a "$ROOT/web/scripts/." "$build/"
# Fresh output paths avoid silently accepting stale objects from prior attempts.
objects=$(mktemp -d "$build/rt-platform.XXXXXX")
bash "$build/rt-build.sh" "$ROOT/glue/rexglue-sdk-main" "$build/rt-list.txt" "$objects" "$tp"
test -s "$objects/summary.txt"
cp "$objects/summary.txt" "$logs/runtime-summary.txt"
if grep -q '^FAIL ' "$objects/summary.txt"; then
  while read -r status src; do
    test "$status" = FAIL || continue
    name=$(echo "$src" | tr '/' '_' | sed 's/\.cpp$//')
    printf '\n=== %s ===\n' "$src"
    cat "$objects/$name.err"
  done < "$objects/summary.txt" | tee "$logs/runtime-errors.txt"
  exit 1
fi
expected=$(awk 'NF{n++} END{print n+0}' "$build/rt-list.txt")
actual=$(grep -c '^OK ' "$objects/summary.txt")
test "$actual" -eq "$expected"
archives=("$objects"/*.o)
test "${#archives[@]}" -eq "$expected"
emar rcs "$objects/librexruntime.a" "${archives[@]}"
test -s "$objects/librexruntime.a"
mv -f "$objects/librexruntime.a" "$build/librexruntime.a"
printf '\nPLATFORM BUILD PASSED: %s/%s runtime sources.\n' "$actual" "$expected"
printf 'Runtime archive: %s\nLogs: %s\n' "$build/librexruntime.a" "$logs"
printf 'This is not a complete or playable game engine.\n'
