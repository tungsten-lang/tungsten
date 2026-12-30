#!/usr/bin/env bash
# Verify the retired C runtime contract and the pure-Tungsten runtime slice:
#   1. Zero stray `.c`/`.m` runtime sources exist in runtime/ outside runtime/sources.txt
#      (and every listed file exists);
#   2. Every `core/runtime/*.w` module (other than the slices themselves) is imported by
#      `core/runtime/program_slice.w`, or is `tls_openssl`, which `program_slice_tls.w`
#      (the slice of a TLS=1 build) imports where program_slice.w imports `tls_stub`:
#      the two slices' import lists differ in that one line and nothing else;
#   3. `runtime/sources.sh` handles empty retired sets cleanly and rejects invalid usage;
#   4. No build path keeps a hand-written list of retired C runtime sources;
#   5. When `bin/tungsten-compiler` is built, compiling a program (`<< 7.prime?`)
#      succeeds on the default zero-C Cinder + pure-Tungsten runtime with ZERO
#      invocations of clang.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMPILER="${TUNGSTEN_COMPILER:-$ROOT/bin/tungsten-compiler}"
SOURCES="$ROOT/runtime/sources.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-runtime-sources.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT INT TERM

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'ok   %s\n' "$*"; }

# 1. runtime/ C/ObjC manifest coverage (now 0 retired C runtime files).
listed="$TMP/listed"
awk '!/^[ \t]*#/ && NF >= 3 { print $1 }' "$ROOT/runtime/sources.txt" | LC_ALL=C sort -u >"$listed"
(cd "$ROOT/runtime" && find . -path ./tests -prune -o -type f \( -name '*.c' -o -name '*.m' \) -print) |
  sed 's|^\./||' | awk '!/^(bench_|test_)/' | LC_ALL=C sort -u >"$TMP/tree"
missing="$(comm -23 "$TMP/tree" "$listed" | tr '\n' ' ')"
[ -z "$missing" ] || fail "runtime sources missing from runtime/sources.txt: $missing"
stale="$(comm -13 "$TMP/tree" "$listed" | tr '\n' ' ')"
[ -z "$stale" ] || fail "runtime/sources.txt lists files that do not exist: $stale"
pass "runtime/ matches runtime/sources.txt ($(wc -l <"$listed" | tr -d ' ') C/ObjC files)"

# 2. Pure-Tungsten runtime slice coverage (`core/runtime/*.w`).
SLICE="$ROOT/core/runtime/program_slice.w"
[ -f "$SLICE" ] || fail "missing core/runtime/program_slice.w"
(cd "$ROOT/core/runtime" && find . -maxdepth 1 -type f -name '*.w' ! -name 'program_slice.w' ! -name 'program_slice_tls.w' ! -name 'tls_openssl.w' ! -name 'objc_ffi.w' -print) |
  sed 's|^\./||; s|\.w$||' | LC_ALL=C sort -u >"$TMP/rt_w_tree"
grep -E '^[[:space:]]*use[[:space:]]+' "$SLICE" |
  awk '{print $2}' | sed 's|^\./||' | LC_ALL=C sort -u >"$TMP/rt_w_used"
rt_missing="$(comm -23 "$TMP/rt_w_tree" "$TMP/rt_w_used" | tr '\n' ' ')"
[ -z "$rt_missing" ] || fail "core/runtime/*.w modules missing from program_slice.w: $rt_missing"
rt_stale="$(comm -13 "$TMP/rt_w_tree" "$TMP/rt_w_used" | tr '\n' ' ')"
[ -z "$rt_stale" ] || fail "core/runtime/program_slice.w imports nonexistent modules: $rt_stale"
pass "core/runtime/program_slice.w covers all $(wc -l <"$TMP/rt_w_tree" | tr -d ' ') pure-Tungsten runtime modules"

# The TLS slice is the same list, in the same order, with tls_openssl for tls_stub.
TLS_SLICE="$ROOT/core/runtime/program_slice_tls.w"
[ -f "$TLS_SLICE" ] || fail "missing core/runtime/program_slice_tls.w"
[ -f "$ROOT/core/runtime/tls_openssl.w" ] || fail "missing core/runtime/tls_openssl.w"
grep -E '^[[:space:]]*use[[:space:]]+' "$SLICE" | sed 's|^use ./tls_stub$|use ./tls_openssl|' >"$TMP/slice_uses"
grep -E '^[[:space:]]*use[[:space:]]+' "$TLS_SLICE" >"$TMP/tls_slice_uses"
grep -q '^use ./tls_openssl$' "$TMP/tls_slice_uses" || fail "program_slice_tls.w does not import tls_openssl"
cmp -s "$TMP/slice_uses" "$TMP/tls_slice_uses" ||
  fail "program_slice_tls.w must be program_slice.w with ./tls_openssl for ./tls_stub: $(diff "$TMP/slice_uses" "$TMP/tls_slice_uses" | head -n 4 | tr '\n' ' ')"
# Both define the same exported surface, so a caller links against either.
for f in tls_stub tls_openssl; do
  sed -n 's/^[[:space:]]*Tungsten\.export!("\([^"]*\)".*/\1/p' "$ROOT/core/runtime/$f.w" | grep -v '^__w_tls_' | LC_ALL=C sort -u >"$TMP/exports_$f"
done
cmp -s "$TMP/exports_tls_stub" "$TMP/exports_tls_openssl" ||
  fail "tls_stub.w and tls_openssl.w export different entry points: $(diff "$TMP/exports_tls_stub" "$TMP/exports_tls_openssl" | grep '^[<>]' | tr '\n' ' ')"
pass "program_slice_tls.w is program_slice.w with tls_openssl for tls_stub ($(wc -l <"$TMP/exports_tls_stub" | tr -d ' ') shared entry points)"

# 3. Shell reader sanity.
[ -z "$(sh "$SOURCES" darwin program event tls-stub)" ] || fail "expected empty C source list after migration"
[ -z "$(sh "$SOURCES" linux program event tls zstd)" ] || fail "expected empty Linux C source list after migration"
if sh "$SOURCES" darwin >/dev/null 2>&1; then fail "sources.sh without a set must fail"; fi
pass "runtime/sources.sh handles retired manifest cleanly"

# The wasm32 build compiled those sources. While there are none it must say
# so before its slow steps, not fail on an empty list after them.
if [ -z "$(sh "$SOURCES" wasm wasm)" ]; then
  if "$ROOT/wasm/build.sh" >"$TMP/wasm.out" 2>&1; then fail "wasm/build.sh succeeded without a runtime"; fi
  grep -q 'this build has no runtime to link' "$TMP/wasm.out" || fail "wasm/build.sh does not say why it stops: $(head -1 "$TMP/wasm.out")"
  ! grep -q '==>' "$TMP/wasm.out" || fail "wasm/build.sh started building without a runtime"
  pass "wasm/build.sh says at once that it has no runtime"
fi

# 4. No second list of retired C runtime files in active build paths.
for f in compiler/lib/driver/link.w compiler/lib/driver/pipeline.w compiler/lib/driver/ir.w \
         bin/commands/build.w bin/commands/bootstrap.sh; do
  if [ -f "$ROOT/$f" ] && grep -n 'event_kqueue\.c\|event_epoll\.c\|tls_stub\.c\|"terminal_input\.c"' "$ROOT/$f" >"$TMP/hits"; then
    fail "$f names retired C runtime sources: $(head -1 "$TMP/hits")"
  fi
done
pass "no build path keeps a retired C runtime source list"

# 4b. No variadic Objective-C method through the fixed-arity message helpers (__qm_msgN, __mg_msgN, ffi_call_N):
#     on arm64 Apple a variadic method reads its variadic arguments from the stack, while the helpers pass every
#     argument in registers. MediaVerify.facts once sent arrayWithObjects: this way and crashed whenever the stack
#     held something else (2026-12-06). Use the fixed-arity form (arrayWithObject:, arrayWithObjects:count:, ...).
variadic='(arrayWithObjects|setWithObjects|orderedSetWithObjects|initWithObjects|dictionaryWithObjectsAndKeys|initWithObjectsAndKeys|stringWithFormat|initWithFormat|localizedStringWithFormat|stringByAppendingFormat|appendFormat|predicateWithFormat|raise:format):'
if grep -nE "\"$variadic\"" "$ROOT"/core/runtime/*.w >"$TMP/variadic"; then
  fail "variadic Objective-C selector sent with fixed-arity arguments: $(head -1 "$TMP/variadic")"
fi
pass "no variadic Objective-C selector goes through the fixed-arity message helpers"

# 4c. No condition whose comparison gets a trailing `## type`: `while i < f(x) ## i64` casts the whole comparison
#     (a boxed true or false, both nonzero as a raw i64), so the condition is always true. The moov patcher's
#     edit-list loop did this and read past its box array (SIGBUS in Mux#close, 2026-12-06). Write `i < (f(x) ## i64)`.
cmpcast='^[[:space:]]*(while|if|elsif|unless|until) .*( < | > | <= | >= | == | != ).*## (i64|u64|i32|u32|i16|u16|i8|u8|f64|f32)[[:space:]]*$'
if grep -nE "$cmpcast" "$ROOT"/core/runtime/*.w | grep -vE '\([^()]*## [a-z0-9]+\)[[:space:]]*$' >"$TMP/cmpcast"; then
  fail "a condition casts its comparison with ##: $(head -1 "$TMP/cmpcast")"
fi
pass "no condition casts its comparison result with ##"

# 5. Zero-C compilation smoke check (`<< 7.prime?`).
if [ ! -x "$COMPILER" ]; then
  printf 'skip compiler checks: no %s\n' "$COMPILER"
  exit 0
fi
cat >"$TMP/forbid-cc" <<'SH'
#!/usr/bin/env bash
printf 'FAIL: clang invoked unexpectedly: %s\n' "$*" >&2
exit 1
SH
chmod +x "$TMP/forbid-cc"
printf '<< 7.prime?\n' >"$TMP/prime.w"
(
  cd "$TMP"
  TUNGSTEN_CC="$TMP/forbid-cc" TUNGSTEN_INCREMENTAL=0 TUNGSTEN_ROOT="$ROOT" \
    "$COMPILER" compile prime.w --out "$TMP/prime" >"$TMP/prime.build" 2>&1
) || { cat "$TMP/prime.build" >&2; fail "zero-C compile of prime.w failed"; }
[ "$("$TMP/prime")" = "true" ] || fail "prime.w output mismatch: $("$TMP/prime")"
pass "default compiler builds and runs prime.w on pure-Tungsten runtime with zero clang invocations"
