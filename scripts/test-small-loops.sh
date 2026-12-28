#!/usr/bin/env bash
# Small constant loops are written out (compiler/lib/lowering/small_loops.w)
# only in release builds, which the spec suite does not make. Build the two
# specs with --release and check that
#   - no loop is left in the functions of small_loops_spec.w, and
#     small_loops_refused_spec.w keeps all it has with the rewrite off;
#   - a build with bounds checks or with TUNGSTEN_UNROLL_LOOPS=0 keeps every
#     loop;
#   - both pass with either backend, with the rewrite on and off.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-small-loops.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
TAKEN="$ROOT/spec/compiler/small_loops_spec.w"
REFUSED="$ROOT/spec/compiler/small_loops_refused_spec.w"
unset TUNGSTEN_BACKEND TUNGSTEN_UNROLL_LOOPS

# The functions between the two marks of a spec.
marked() {
  sed -n '/^# --- loops begin/,/^# --- loops end/s/^-> \([a-z_]*\).*/\1/p' "$1"
}

# loops FILE FLAGS... prints the number of loops in the marked functions.
loops() {
  local file="$1"
  shift
  TUNGSTEN_LL_PATH="$TMP/ir.ll" "$TUNGSTEN" compile "$file" "$@" --emit-ll --out "$TMP/ir" >/dev/null
  marked "$file" >"$TMP/names"
  awk '
    FNR == NR { want[$1] = 1; next }
    /^@"w:/ { name = $1; gsub(/^@"w:|"$/, "", name); if (name in want) symbol[$NF] = 1; next }
    { line[++n] = $0 }
    END {
      for (i = 1; i <= n; i++) {
        if (line[i] ~ /^define /) { split(line[i], part, "@"); sub(/\(.*/, "", part[2]); inside = ("@" part[2]) in symbol; if (inside) found++ }
        if (inside && line[i] ~ /^while\.body/) count++
      }
      print found + 0, count + 0
    }' "$TMP/names" "$TMP/ir.ll"
}

expect() {
  if [[ "$2" != "$3" ]]; then
    echo "FAIL $1: functions and loops are $2, expected $3" >&2
    exit 1
  fi
}

taken="$(marked "$TAKEN" | wc -l | tr -d ' ')"
source_loops="$(sed -n '/^# --- loops begin/,/^# --- loops end/p' "$TAKEN" | grep -c '^ *while ')"
kept="$(TUNGSTEN_UNROLL_LOOPS=0 loops "$REFUSED" --release)"
expect "written out" "$(loops "$TAKEN" --release)" "$taken 0"
expect "refused" "$(loops "$REFUSED" --release)" "$kept"
expect "turned off" "$(TUNGSTEN_UNROLL_LOOPS=0 loops "$TAKEN" --release)" "$taken $source_loops"
expect "bounds checks" "$(loops "$TAKEN")" "$taken $source_loops"

for backend in cinder clang; do
  for spec in "$TAKEN" "$REFUSED"; do
    for switch in 1 0; do
      TUNGSTEN_BACKEND="$backend" TUNGSTEN_UNROLL_LOOPS="$switch" "$TUNGSTEN" -o "$TMP/spec" --release "$spec" >/dev/null
      "$TMP/spec" >"$TMP/spec.txt" || { echo "FAIL $backend, rewrite $switch: $(cat "$TMP/spec.txt")" >&2; exit 1; }
    done
  done
done
echo "PASS small loops ($source_loops loops written out; functions and loops kept: $kept)"
