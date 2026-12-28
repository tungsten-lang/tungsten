#!/usr/bin/env bash
# Stores into typed arrays test for a frozen one only in a program that
# freezes something (compiler/lib/lowering/frozen_arrays.w), and there once
# per loop or call where that is possible. Check that
#   - a program without a freeze contains no test;
#   - with one, each method between the two "twins" marks of
#     frozen_array_stores_spec.w gets a twin, and the twins contain no test;
#   - the spec passes in release builds, with both backends.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten}"
SPEC="$ROOT/spec/compiler/frozen_array_stores_spec.w"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-frozen-arrays.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL $1" >&2; exit 1; }

# The methods alone: nothing here freezes anything.
sed -n '/^# --- twins begin/,/^# --- twins end/p' "$SPEC" >"$TMP/plain.w"
echo 'fill_to(i64[4], 4)' >>"$TMP/plain.w"
{ cat "$TMP/plain.w"; echo '[1].freeze'; } >"$TMP/freezes.w"
"$TUNGSTEN" --ll --release "$TMP/plain.w" >"$TMP/plain.ll"
"$TUNGSTEN" --ll --release "$TMP/freezes.w" >"$TMP/freezes.ll"

grep -q '__w_ta_frozen' "$TMP/plain.ll" && fail "a program without a freeze tests for frozen arrays"

want="$(grep -c '^-> ' "$TMP/plain.w")"
twins="$(sed -n 's/^@"w:[a-z_]*__writable" = .* ptr @\(.*\)$/\1/p' "$TMP/freezes.ll")"
got="$(wc -w <<<"$twins" | tr -d ' ')"
[[ "$got" == "$want" ]] || fail "$got methods have a twin, expected $want"
for twin in $twins; do
  body="$(sed -n "/^define .*@$twin(/,/^}/p" "$TMP/freezes.ll")"
  [[ -n "$body" ]] || fail "no body for $twin"
  grep -q '__w_ta_frozen' <<<"$body" && fail "a twin tests for frozen arrays"
done

for backend in cinder clang; do
  TUNGSTEN_BACKEND="$backend" "$TUNGSTEN" -o "$TMP/spec" --release "$SPEC" >/dev/null
  "$TMP/spec" >"$TMP/spec.txt" || { grep FAIL "$TMP/spec.txt" >&2; exit 1; }
done
echo "PASS frozen arrays ($want twins without a test, none in a program without a freeze)"
