#!/bin/bash
# (the repository: two folders up from this script, in web/scripts or web/build)
GTA4_ROOT=${GTA4_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}
# Link GTA IV's game code, the GTA IV glue, the ReXGlue runtime and the
# third-party libraries into one WebAssembly module (memory64 + pthreads).
# Threads get 4 MiB stacks: with the 64 KiB default a runtime thread overflows
# silently (no guard page in WebAssembly) and corrupts game memory.
# wasmfs_fetch.js replaces WasmFS's fetch backend (parallel, retried reads).
# Usage: link.sh <thirdparty build dir> [extra em++ flags...]
set -u
S=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 1
if [ "$#" -lt 1 ]; then
  echo "Usage: link.sh <thirdparty build dir> [extra em++ flags...]" >&2
  exit 2
fi
B=$(cd "$1" && pwd) || exit 1
shift
# EMSDK unsets EMSDK_DIR during activation. Respect an explicit SDK path,
# otherwise keep an already activated compiler instead of re-sourcing a
# repository-relative path that may not exist in a standalone build directory.
if [ -n "${EMSDK_DIR:-}" ]; then
  source "$EMSDK_DIR/emsdk_env.sh" >/dev/null 2>&1 || {
    echo "Could not activate the specified Emscripten SDK" >&2
    exit 1
  }
elif ! command -v em++ >/dev/null 2>&1; then
  source "${EMSDK:-$GTA4_ROOT/../emsdk}/emsdk_env.sh" >/dev/null 2>&1 || {
    echo "Could not activate Emscripten SDK" >&2
    exit 1
  }
fi
command -v em++ >/dev/null 2>&1 || { echo "em++ was not found" >&2; exit 1; }
# Preserve paths that contain spaces and fail before invoking the linker if
# the prerequisite object sets are missing.
IMGUI=()
while IFS= read -r -d '' f; do IMGUI+=("$f"); done < <(find "$B" -path '*imgui.dir*' -name '*.o' -print0)
LIBS=()
while IFS= read -r -d '' f; do LIBS+=("$f"); done < <(find "$B" -name '*.a' ! -name 'libSDL3_test.a' -print0)
shopt -s nullglob
wasm=("$S"/wasm/*.o)
glue=("$S"/glue-obj/*.o)
crypto=("$S"/crypto-obj/*.o)
if [ -z "${wasm[0]:-}" ] || [ -z "${glue[0]:-}" ] || [ -z "${crypto[0]:-}" ] ||
   [ ! -s "$S/librexruntime.a" ] || [ -z "${LIBS[0]:-}" ]; then
  echo "Missing required object files, runtime archive, or third-party libraries" >&2
  exit 1
fi
mkdir -p "$S/link" || exit 1
# Link next to the output directory without overwriting the previous engine
# on compiler failure. Keep the real output basename for JS/Wasm URLs.
stage=$(mktemp -d "$S/link/.stage.XXXXXX") || exit 1
trap 'rm -rf "$stage"' EXIT
start=$(date +%s)
# Opt-in: Safari 27.3 is the first version observed passing our mobile Memory64 test.
# This targets Safari rather than bypassing the generated browser guard.
compat_flags=()
if [ "${GTA4_WEB_IOS_COMPAT:-0}" = 1 ]; then
  compat_flags+=("-sMIN_SAFARI_VERSION=270300" "-msimd128")
  echo "Experimental Safari target: 27.3+ (runtime compatibility not guaranteed)"
fi
(
  cd "$stage" || exit 1
  em++ -O2 -sMEMORY64 -pthread -sUSE_ZLIB=1 -sALLOW_MEMORY_GROWTH -sINITIAL_MEMORY=256MB \
    -sMAXIMUM_MEMORY=16GB -sPTHREAD_POOL_SIZE=8 -sSTACK_SIZE=8MB -Wl,--error-limit=0 \
    -sDEFAULT_PTHREAD_STACK_SIZE=4MB --js-library "$S/wasmfs_fetch.js" "$@" ${compat_flags[@]+"${compat_flags[@]}"} \
    -o gta4.js "${wasm[@]}" "${glue[@]}" "${crypto[@]}" ${IMGUI[@]+"${IMGUI[@]}"} \
    -Wl,--start-group "$S/librexruntime.a" "${LIBS[@]}" -Wl,--end-group
) > "$S/link/link.log" 2>&1
status=$?
if [ "$status" -eq 0 ]; then
  if [ ! -s "$stage/gta4.js" ] || [ ! -s "$stage/gta4.wasm" ]; then
    echo "Linker returned success but required output files are missing" | tee -a "$S/link/link.log" >&2
    status=1
  else
    for output in "$stage"/*; do
      mv -f "$output" "$S/link/" || exit 1
    done
  fi
fi
echo "link exit $status after $(( $(date +%s) - start ))s"
exit "$status"
