#!/usr/bin/env bash
# The Mach-O order file is a final link option, never a flag on a shard.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 || "$(sysctl -n machdep.cpu.brand_string)" != "Apple M3 Max" ]]; then
  echo "SKIP Clang dispatch layout needs an Apple M3 Max"
  exit 0
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/tungsten-dispatch.XXXXXX")
trap 'rm -rf "$work"' EXIT
export TUNGSTEN_BACKEND=clang TUNGSTEN_INCREMENTAL=0
unset TUNGSTEN_CLANG_OPT TUNGSTEN_TARGET TUNGSTEN_MARCH_ARGS
probe=spec/compiler/polymorphic_inline_cache_spec.w
for mode in native override; do
  if [[ "$mode" == override ]]; then
    export TUNGSTEN_CLANG_OPT="-O3 -fno-align-loops"
  fi
  bin/tungsten --release -o "$work/$mode" "$probe"
  "$work/$mode" | grep -q 'PASS dispatch and integer boundaries'
  nm -n "$work/$mode" | awk '$2 ~ /^[tT]$/ {print $3}' > "$work/$mode.symbols"
done
# Mach-O may include an image header symbol before the first text atom.
# Check function order without pinning a specific header or stub size.
for mode in native override; do
  awk '/^_w_method_call_pic_/ {print}' "$work/$mode.symbols" > "$work/$mode.pics"
  test -s "$work/$mode.pics"
done
grep -E '^_w_method_call_pic_' runtime/apple-m3-max.order > "$work/order"
cmp "$work/order" "$work/native.pics"
first_pic() { grep -nm1 '^_w_method_call_pic_' "$1" | cut -d: -f1; }
test "$(first_pic "$work/native.symbols")" -le 2
test "$(first_pic "$work/override.symbols")" -gt 2
echo "PASS native Clang dispatch layout and opt-out"
