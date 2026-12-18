#!/bin/bash
# (the repository: two folders up from this script, in web/scripts or web/build)
GTA4_ROOT=${GTA4_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}
# Rebuilds the whole GTA IV web build into this folder (survives restarts,
# unlike /private/tmp): game code, runtime, glue, crypto, then the link.
# Usage: rebuild.sh   (JOBS=n for parallel compiles, default 8)
# GTA4_WEB_REUSE_RUNTIME=1 reuses a verified local platform-prep archive.
set -u
B=$(cd "$(dirname "$0")" && pwd)
R=$GTA4_ROOT/glue/rexglue-sdk-main
TPB=$GTA4_ROOT/web/build-tp
source ${EMSDK_DIR:-$GTA4_ROOT/../emsdk}/emsdk_env.sh >/dev/null 2>&1
export JOBS=${JOBS:-8}
# Validate the public platform archive before spending time in later stages.
if [ "${GTA4_WEB_REUSE_RUNTIME:-0}" = 1 ]; then
  summary="$B/ios-platform-logs/runtime-summary.txt"
  expected=$(awk 'NF{n++} END{print n+0}' "$B/rt-list.txt")
  if [ ! -s "$B/librexruntime.a" ] || [ ! -s "$summary" ] ||
     grep -q '^FAIL ' "$summary" || [ "$(grep -c '^OK ' "$summary")" -ne "$expected" ]; then
    echo "Runtime archive is missing or not verified. Run prepare-webkit-platform.sh first." >&2
    exit 1
  fi
fi
echo "== game code $(date +%T)"
# Existing upstream inputs only; check every object instead of accepting
# a directory with a partial count of objects.
gen="$R/gta4-recomp/generated"
shopt -s nullglob
sources=("$gen"/gta4_recomp.*.cpp "$gen/gta4_register.cpp" "$gen/gta4_init.cpp")
if [ "${#sources[@]}" -lt 3 ]; then
  echo "The existing port's input files are missing." >&2
  exit 1
fi
check_objects() {
  for src in "${sources[@]}"; do
    [ -s "$src" ] && [ -s "$B/wasm/$(basename "$src" .cpp).o" ] || return 1
  done
}
if ! check_objects; then
  bash "$B/wasm-build.sh" "$gen" "$B/wasm" || exit $?
fi
if ! check_objects; then
  echo "One or more existing input objects failed to compile; inspect $B/wasm/*.err" >&2
  exit 1
fi
echo "== runtime $(date +%T)"
if [ "${GTA4_WEB_REUSE_RUNTIME:-0}" = 1 ]; then
  echo "Reusing verified platform runtime archive."
else
  bash "$B/rt-build.sh" "$R" "$B/rt-list.txt" "$B/rt-obj" "$TPB" || exit $?
  if [ ! -s "$B/rt-obj/summary.txt" ] || grep -q '^FAIL ' "$B/rt-obj/summary.txt"; then
    echo "Runtime compilation failed; inspect $B/rt-obj/summary.txt" >&2
    exit 1
  fi
  emar rcs "$B/librexruntime.a.new" "$B"/rt-obj/*.o || exit $?
  mv -f "$B/librexruntime.a.new" "$B/librexruntime.a" || exit $?
fi
echo "== glue $(date +%T)"
EXTRA="-I$R/gta4-recomp/src -I$R/gta4-recomp/generated -I$R/gta4-recomp -I$R/src/graphics -I$R/thirdparty/crypto -I$R/../../thirdparty/json/include -sUSE_ZLIB=1 -include $B/rt-gen/web_glue_paths.h" \
  bash "$B/rt-build.sh" "$R" "$B/glue-list.txt" "$B/glue-obj" "$TPB" || exit $?
if [ ! -s "$B/glue-obj/summary.txt" ] || grep -q '^FAIL ' "$B/glue-obj/summary.txt"; then
  echo "Adapter compilation failed; inspect $B/glue-obj/summary.txt" >&2
  exit 1
fi
echo "== crypto $(date +%T)"
mkdir -p "$B/crypto-obj" || exit 1
while IFS= read -r f || [ -n "$f" ]; do
  [ -n "$f" ] || continue
  f="$GTA4_ROOT/$f"
  n=$(basename "$f"); n=${n%.*}
  case "$f" in
    *.c) emcc -O2 -sMEMORY64 -pthread -c "$f" -o "$B/crypto-obj/$n.o" ;;
    *) em++ -std=c++20 -O2 -sMEMORY64 -pthread -c "$f" -o "$B/crypto-obj/$n.o" ;;
  esac || { echo "FAIL $f" >&2; exit 1; }
done < "$B/crypto-list.txt"
echo "== link $(date +%T)"
bash "$B/link.sh" "$TPB" -g2 -sASSERTIONS=1 -sWASMFS -sPROXY_TO_PTHREAD -sEXIT_RUNTIME=0 -sFORCE_FILESYSTEM \
  -sENVIRONMENT=web,worker -sPTHREAD_POOL_SIZE_STRICT=0 -sEXPORTED_RUNTIME_METHODS=FS,ENV,callMain -sOFFSCREENCANVAS_SUPPORT=1
link_status=$?
if [ "$link_status" -ne 0 ]; then
  echo "Link failed; see $B/link/link.log. Previous linked output was not replaced by a failed compile." >&2
  exit "$link_status"
fi
grep -m 20 "undefined symbol\|error:" $B/link/link.log
echo "== done $(date +%T)"
