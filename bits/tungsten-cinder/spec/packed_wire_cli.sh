#!/usr/bin/env bash
# Exercise the actual compiler's packed representation through the object ABI.
set -euo pipefail
if [[ $(uname -sm) != "Darwin arm64" ]]; then
  echo "SKIP packed WIRE objects require macOS arm64"
  exit 0
fi
cd "$(dirname "$0")/../../.."
export TUNGSTEN_ROOT="$PWD"
driver=bits/tungsten-cinder/bin/cinder
tmp=$(mktemp -d "${TMPDIR:-/tmp}/cinder-wire.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
export TUNGSTEN_LL_PATH="$tmp/unexpected.ll"
cat >"$tmp/inputs here.w" <<'W'
-> choose(x, y) (i64 i64) i64
  if x < y
    return x * 3
  else
    return y - 5

-> linear(x, y) (i64 i64) i64
  x * y + 17

-> count_up(n) (i64) i64
  i = 0 ## i64
  while i < n
    i += 1
  i

-> cascade(x, y) (i64 i64) i64
  linear(y, x) - 5

-> divide(x, y) (i64 i64) i64
  x / y

<< choose(7, 12) + linear(3, 7) + count_up(27) + divide(7, 3) + cascade(4, 9)
W
emit() {
  if [[ -n ${CINDER_WIRE_DRIVER:-} ]]; then
    TUNGSTEN_COMPILER=/nonexistent "$CINDER_WIRE_DRIVER" compile --emit-wire --release --native "$tmp/inputs here.w" --out "$tmp/$1.o" -- "$1"
    return
  fi
  "$driver" -c -O3 --no-debug --wire-function "$1" "$tmp/inputs here.w" -o "$tmp/$1.o" "${@:2}"
}
emit __w_linear__i64_i64
emit __w_count_up__i64
emit __w_choose__i64_i64
cat >"$tmp/check.c" <<'C'
#include <assert.h>
extern long __w_linear__i64_i64(long, long), __w_choose__i64_i64(long, long);
extern long __w_count_up__i64(long);
int main(void) {
  for (long i = -128; i <= 128; ++i) {
    assert(__w_count_up__i64(i) == (i < 0 ? 0 : i));
    for (long j = -128; j <= 128; ++j) {
      assert(__w_linear__i64_i64(i, j) == i*j + 17);
      assert(__w_choose__i64_i64(i, j) == (i < j ? i*3 : j-5));
    }
  }
}
C
cc -O3 -flto=full "$tmp/check.c" "$tmp"/*.o -o "$tmp/check"
"$tmp/check"
for symbol in __w_divide__i64_i64 __missing; do
  if emit "$symbol" >"$tmp/err" 2>&1; then exit 1; fi
  grep -Eq "cannot emit direct WIRE object|(unsupported|unknown) WIRE function" "$tmp/err"
  test ! -e "$tmp/$symbol.o"
done
if [[ -z ${CINDER_WIRE_DRIVER:-} ]]; then
  if emit __w_linear__i64_i64 --full-lto >"$tmp/err" 2>&1; then exit 1; fi
  grep -q "no LTO" "$tmp/err"
fi
if [[ -n ${CINDER_WIRE_DRIVER:-} ]]; then
  batch() {
    "$CINDER_WIRE_DRIVER" compile --emit-wire --release --native "$tmp/inputs here.w" --out "$tmp/batch.o" -- "$@"
  }
  if batch __w_cascade__i64_i64 >"$tmp/err" 2>&1; then exit 1; fi
  if batch __w_linear__i64_i64 __w_linear__i64_i64 >"$tmp/err" 2>&1; then exit 1; fi
  test ! -e "$tmp/batch.o"
  batch @module 2>"$tmp/counts"
  grep -q 'module fallback: entry=1' "$tmp/counts"
  nm "$tmp/batch.o" | grep ' T _main$' >/dev/null
  batch __w_cascade__i64_i64 __w_linear__i64_i64
  cat >"$tmp/calls.c" <<'C'
extern long __w_cascade__i64_i64(long, long);
int main(void) {
  return __w_cascade__i64_i64(-7, 13) != -79;
}
C
  cc -O3 -flto=full "$tmp/calls.c" "$tmp/batch.o" -o "$tmp/check"
  "$tmp/check"
fi
test ! -e "$TUNGSTEN_LL_PATH"
test -z "$(find "$tmp" -name '*.wire.*' -print -quit)"
echo "PASS packed WIRE compiler to native object"
