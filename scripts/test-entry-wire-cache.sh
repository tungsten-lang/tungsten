#!/usr/bin/env bash
# Exercise raw method snapshots across distinct compiler processes. Always
# compare the full module and symbol map with an independent, cold compile.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
compiler="${TUNGSTEN:-$PWD/bin/tungsten-compiler}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/entry-wire-cache.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
export TUNGSTEN_CORE_DISK_CACHE=1 TUNGSTEN_LIBRARY_WIRE_DISK_CACHE=1
export TUNGSTEN_INCREMENTAL=1 TUNGSTEN_FUNCTION_EMIT_CACHE=0

source_file() {
  local i
  {
    echo 'use factor'
    echo '-> leaf(x) (i64) i64'
    echo '  if x < 0'
    echo '    return x'
    echo '  else'
    echo "    return adjustment(x) + $1"
    echo '-> middle(x) (i64) i64'
    echo '  leaf(x) * 2'
    echo '-> outer(x) (i64) i64'
    echo '  middle(x) + 7'
    for ((i=0; i<40; i++)); do
      echo "-> independent_$i(x) (i64) i64"
      echo "  y = x + $((i + 10))"
      echo '  if (y & 7) == 0'
      echo '    return y - 1'
      echo '  y * 3'
    done
    echo '<< outer(6) + independent_0(9)'
  } >"$tmp/app.w"
}

compile() {
  local label="$1" cache="$2" enabled="$3"
  shift 3
  TUNGSTEN_CACHE_DIR="$cache" TUNGSTEN_ENTRY_WIRE_CACHE="$enabled" TUNGSTEN_LL_PATH="$tmp/$label.ll" \
    "$compiler" compile "$tmp/app.w" --release --emit-ll --verbose --out "$tmp/$label" "$@" \
    >"$tmp/$label.log" 2>&1 || { cat "$tmp/$label.log"; exit 1; }
}

check() {
  local label="$1" hits="$2" misses="$3"
  shift 3
  compile "$label" "$tmp/cache" 1 "$@"
  grep -Fq "entry WIRE cache: $hits hits, $misses misses" "$tmp/$label.log" || {
    echo "unexpected entry reuse for $label"
    cat "$tmp/$label.log"
    exit 1
  }
  compile "$label-ref" "$tmp/cold-$label" 0 "$@"
  if grep -Fq 'entry WIRE cache:' "$tmp/$label-ref.log"; then
    echo 'cache disabled but still used'
    exit 1
  fi
  cmp "$tmp/$label.ll" "$tmp/$label-ref.ll"
  cmp "$tmp/$label.sidemap" "$tmp/$label-ref.sidemap"
}

printf '%s\n' '-> adjustment(x) (i64) i64' '  x * 17' >"$tmp/factor.w"
source_file 13
check cold 0 43 --native
source_file 19
check body 40 3 --native
check warm 43 0 --native
printf '%s\n' '-> adjustment(x) (i64) i64' '  x * 23' >"$tmp/factor.w"
check dependency 40 3 --native

# An unsupported body must be lowered afresh, along with its callers.
source_file 'x % 5'
check unsupported 40 2 --native
source_file 29
check restored 40 3 --native
snapshot=("$tmp"/cache/entry-wire-v1-*.twc)
test "${#snapshot[@]}" = 1 && test -f "${snapshot[0]}" || exit 1
printf 'truncated' >"${snapshot[0]}"
check corrupt 0 43 --native
check repaired 43 0 --native

case "$(uname -m)" in
  arm64|aarch64) cpu=generic ;;
  *) cpu=v2 ;;
esac
check cpu 0 43 --cpu "$cpu"
check target 0 43 --target aarch64-unknown-linux-gnu
check native-again 43 0 --native

# Signature changes invalidate the shared declaration context, including
# methods otherwise independent of this particular callee.
printf '%s\n' '-> adjustment(x, y) (i64 i64) i64' '  x * y' >"$tmp/factor.w"
# A previously reusable body now has the wrong arity. The warm and clean
# lowering paths must both reject it, with the same diagnostic.
for variant in cache cold-invalid; do
  if TUNGSTEN_CACHE_DIR="$tmp/$variant" "$compiler" compile "$tmp/app.w" --release --native --emit-ll --out "$tmp/invalid" >"$tmp/$variant.err" 2>&1; then
    echo 'accepted a stale one-argument call'
    exit 1
  fi
  grep -q adjustment "$tmp/$variant.err"
done
cmp "$tmp/cache.err" "$tmp/cold-invalid.err"
sed 's/adjustment(x)/adjustment(x, 31)/' "$tmp/app.w" >"$tmp/edited.w"
mv "$tmp/edited.w" "$tmp/app.w"
check signature 0 43 --native
check signature-hit 43 0 --native

# Files without an imported prefix still get a consistent cold/warm key.
{ cat "$tmp/factor.w"; tail -n +2 "$tmp/app.w"; } >"$tmp/standalone.w"
mv "$tmp/standalone.w" "$tmp/app.w"
check standalone 0 44 --native
check standalone-hit 44 0 --native
echo 'entry WIRE cache checks passed'
