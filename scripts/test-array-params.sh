#!/usr/bin/env bash
# Two array parameters of one function are separate arrays
# (compiler/lib/array_params.w). Development builds check that on entry to the
# functions that rely on it; release builds must not contain anything of it.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-array-params.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
SPEC="$ROOT/spec/compiler/array_params_spec.w"
unset TUNGSTEN_BACKEND TUNGSTEN_NO_ALIAS_SCOPES

# expect NAME WANT FLAGS...: the functions of the spec that check, and how
# many pairs of parameters each checks
expect() {
  local name=$1 want=$2 got
  shift 2
  TUNGSTEN_LL_PATH="$TMP/ir.ll" "$TUNGSTEN" compile "$SPEC" "$@" --emit-ll --out "$TMP/ir" >/dev/null
  got="$(awk '
    /^define / { split($0, part, "@"); sub(/\(.*/, "", part[2]); inside = "@" part[2] }
    /call i64 @w_array_params_check\(/ { count[inside]++ }
    /^@"w:/ { name = $1; gsub(/^@"w:|"$/, "", name); names[$NF] = name }
    END { for (f in count) print (f in names ? names[f] : f) ":" count[f] }' "$TMP/ir.ll" | LC_ALL=C sort | tr '\n' ' ')"
  if [[ "$got" != "$want" ]]; then
    echo "FAIL $name: '$got', expected '$want'" >&2
    exit 1
  fi
}

expect "development build" "add:2 copy:1 copy_bytes:1 copy_nibbles:1 exchange:1 scale:1 "
expect "release build" "" --release
TUNGSTEN_NO_ALIAS_SCOPES=1 expect "rule turned off" ""

# A second name allows an overlap, so a load through it stays in the loop.
# Only a --release build shows whether that holds.
cat >"$TMP/second.w" <<'EOF'
-> next_to_first(m, a, n) (i64[] i64[] i64) i64
  from = a  # a may be m
  j = 0 ## i64
  while j < n
    m[j] = from[0] + 1
    j += 1
  0

-> next_to_scratch(m, n) (i64[] i64) i64
  scratch = i64[n]
  again = scratch
  j = 0 ## i64
  while j < n
    scratch[j] = again[0] + 1
    m[j] = scratch[j]
    j += 1
  0

x = i64[8]
x[0] = 10
next_to_first(x, x, 8)
<< [x[0], x[1], x[7]].join(" ")
next_to_scratch(x, 8)
<< [x[0], x[1], x[7]].join(" ")
EOF

for backend in cinder clang; do
  TUNGSTEN_BACKEND="$backend" "$TUNGSTEN" "$SPEC" >"$TMP/spec.txt" || { echo "FAIL $backend: $(cat "$TMP/spec.txt")" >&2; exit 1; }
  for flags in "" --release; do
    TUNGSTEN_BACKEND="$backend" "$TUNGSTEN" compile "$TMP/second.w" $flags --out "$TMP/second" >/dev/null
    got="$("$TMP/second" | tr '\n' ' ')"
    if [[ "$got" != "11 12 12 1 2 2 " ]]; then
      echo "FAIL a second name, $backend $flags: '$got', expected '11 12 12 1 2 2 '" >&2
      exit 1
    fi
  done
done
echo "PASS array parameters"
