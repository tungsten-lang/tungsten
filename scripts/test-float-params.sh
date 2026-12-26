#!/usr/bin/env bash
# Declared float parameters are converted once per loop
# (compiler/lib/lowering/float_params.w) only in release builds, which the
# spec suite does not make. Build the two specs with --release and check that
#   - no conversion is left inside the loops of float_params_spec.w, and
#     float_params_refused_spec.w keeps all it has with the transformation off;
#   - a build with bounds checks or with TUNGSTEN_FLOAT_PARAMS=0 keeps every
#     one;
#   - both pass with either backend, with the transformation on and off.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-float-params.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
TAKEN="$ROOT/spec/compiler/float_params_spec.w"
REFUSED="$ROOT/spec/compiler/float_params_refused_spec.w"
unset TUNGSTEN_BACKEND TUNGSTEN_FLOAT_PARAMS

# The functions between the two marks of a spec.
marked() {
  sed -n '/^# --- loops begin/,/^# --- loops end/s/^-> \([a-z_0-9]*\).*/\1/p' "$1"
}

# conversions FILE FLAGS... prints, for the marked functions, how many there
# are, how many convert a parameter inside a loop, and how often.
conversions() {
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
        if (line[i] ~ /^define /) { split(line[i], part, "@"); sub(/\(.*/, "", part[2]); inside = ("@" part[2]) in symbol; found += inside; loop = 0; seen = 0 }
        if (line[i] ~ /^while\.cond/) loop = 1
        if (line[i] ~ /^while\.end/) loop = 0
        if (inside && loop && line[i] ~ /call double @[a-z_]*num_to_f64[a-z_]*\(i64 %\./) { count++; if (!seen) functions++; seen = 1 }
      }
      print found + 0, functions + 0, count + 0
    }' "$TMP/names" "$TMP/ir.ll"
}

expect() {
  if [[ "$2" != "$3" ]]; then
    echo "FAIL $1: functions, those converting in a loop and conversions are $2, expected $3" >&2
    exit 1
  fi
}

taken="$(marked "$TAKEN" | wc -l | tr -d ' ')"
off="$(TUNGSTEN_FLOAT_PARAMS=0 conversions "$TAKEN" --release)"
kept="$(TUNGSTEN_FLOAT_PARAMS=0 conversions "$REFUSED" --release)"
expect "converted ahead" "$(conversions "$TAKEN" --release)" "$taken 0 0"
expect "refused" "$(conversions "$REFUSED" --release)" "$kept"
if [[ "$off" != "$taken $taken "* ]]; then
  echo "FAIL turned off: $off, expected all $taken functions to convert in a loop" >&2
  exit 1
fi
expect "bounds checks" "$(conversions "$TAKEN")" "$(TUNGSTEN_FLOAT_PARAMS=0 conversions "$TAKEN")"

for backend in cinder clang; do
  for spec in "$TAKEN" "$REFUSED"; do
    for switch in 1 0; do
      TUNGSTEN_BACKEND="$backend" TUNGSTEN_FLOAT_PARAMS="$switch" "$TUNGSTEN" -o "$TMP/spec" --release "$spec" >/dev/null
      "$TMP/spec" >"$TMP/spec.txt" || { echo "FAIL $backend, transformation $switch: $(cat "$TMP/spec.txt")" >&2; exit 1; }
    done
  done
done
echo "PASS float parameters ($taken functions; refused ones keep: $kept)"
