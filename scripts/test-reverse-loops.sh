#!/usr/bin/env bash
# The rewrite of reversing loops (compiler/lib/lowering/reverse_loops.w) works
# only in release builds, which the spec suite does not make. Build its two
# specs with --release and check that
#   - every loop of reverse_loops_spec.w is rewritten, and none of
#     reverse_loops_refused_spec.w is;
#   - both pass, and print the same with the rewrite off;
#   - a build with bounds checks or with TUNGSTEN_REVERSE_LOOPS=0 has none;
#   - a loop that runs past the end of its array, which a release build does
#     not check, touches the same memory with and without the rewrite.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-reverse-loops.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
TAKEN="$ROOT/spec/compiler/reverse_loops_spec.w"
REFUSED="$ROOT/spec/compiler/reverse_loops_refused_spec.w"
export TUNGSTEN_BACKEND=clang

# expect_loops LABEL COUNT FILE FLAGS...
expect_loops() {
  local label="$1" want="$2" file="$3" got
  shift 3
  TUNGSTEN_LL_PATH="$TMP/ir.ll" "$TUNGSTEN" compile "$file" "$@" --emit-ll --out "$TMP/ir" >/dev/null
  got="$(grep -c '^reverse\.[0-9]*:' "$TMP/ir.ll" || true)"
  if [[ "$got" != "$want" ]]; then
    echo "FAIL $label: $got rewritten loops, expected $want" >&2
    exit 1
  fi
}

cat >"$TMP/past_the_end.w" <<'W'
-> ends(a, lo, hi) (i64[] i64 i64) i64
  while lo < hi
    t = a[lo] ## i64
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  0

-> turns(a, c, m) (i64[] i64 i64) i64
  i = 0 ## i64
  while i < m
    t = a[i] ## i64
    a[i] = a[c - i]
    a[c - i] = t
    i += 1
  0

-> show(a, n) (i64[] i64) i64
  line = ""
  i = 0 ## i64
  while i < n
    line = line + a[i].to_s + " "
    i += 1
  << line
  0

# 48 elements of memory, of which the first n count.
-> shrunk(n) (i64)
  a = i64[48]
  i = 0
  while i < 48
    a[i] = i + 1
    i += 1
  a.pop while a.size > n
  a

[[4, 8], [4, 40], [9, 9], [30, 30], [30, 45]].each -> (c)
  a = shrunk(c[0])
  ends(a, 0, c[1])
  show(a, 48)
  a = shrunk(c[0])
  turns(a, c[1], (c[1] + 1) / 2)
  show(a, 48)
W

want="$(sed -n '/^# --- loops begin/,/^# --- loops end/p' "$TAKEN" | grep -c '^-> ')"
expect_loops taken "$want" "$TAKEN" --release
expect_loops refused 0 "$REFUSED" --release
expect_loops "past the end" 2 "$TMP/past_the_end.w" --release
expect_loops "bounds checks" 0 "$TAKEN"
TUNGSTEN_REVERSE_LOOPS=0 expect_loops off 0 "$TAKEN" --release

for spec in "$TAKEN" "$REFUSED" "$TMP/past_the_end.w"; do
  "$TUNGSTEN" -o "$TMP/on" --release "$spec" >/dev/null
  TUNGSTEN_REVERSE_LOOPS=0 "$TUNGSTEN" -o "$TMP/off" --release "$spec" >/dev/null
  "$TMP/on" >"$TMP/on.txt" || { grep FAIL "$TMP/on.txt" >&2; exit 1; }
  "$TMP/off" >"$TMP/off.txt" || { grep FAIL "$TMP/off.txt" >&2; exit 1; }
  cmp "$TMP/on.txt" "$TMP/off.txt"
done
echo "PASS reversing loops ($want loops taken, none of $(grep -c '^check(' "$REFUSED") refusal checks)"
