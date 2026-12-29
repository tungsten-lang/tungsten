#!/usr/bin/env bash
# Run specs with the runtime checking its own memory handling:
#   TUNGSTEN_GC_STRESS=N  collect on every Nth allocation, to expose missing
#                         roots and write barriers
#   TUNGSTEN_GC_GUARD=1   guard zones after heap blocks, and released blocks
#                         filled and held back, to expose overflows and writes
#                         to released memory
#
# First it checks the checks: that each kind of damage is reported, and that
# stress collects as often as asked. Then each spec of the set is compiled with
# the collector on from the start (-DTUNGSTEN_MANAGED_HEAP), unless it calls
# GC.enable itself, and run with both switches.
#
# Usage:
#   scripts/test-gc-stress.sh                 the default set, about half a minute
#   scripts/test-gc-stress.sh SPEC[:N] ...    these specs (N defaults to 11)
# Environment:
#   GC_STRESS_JOBS=2      specs handled at the same time
#   GC_STRESS_TIMEOUT=240 seconds for one run
#   GC_STRESS_MEMORY=2G   memory for one run; past it, it exits with 137
#   GC_STRESS_KEEP=DIR    keep the binaries and logs in DIR
# For function names in a report's stacks, set TUNGSTEN_BACKEND=clang.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNGSTEN="$ROOT/bin/tungsten"
JOBS="${GC_STRESS_JOBS:-2}"
LIMIT="${GC_STRESS_TIMEOUT:-240}"

# Bits come from this checkout, whatever the caller's environment says.
export BIT_HOME="$ROOT/bits"
# Guard zones and held-back blocks take memory, and a run that has gone wrong can
# take all of it. This is for the runs alone: compiling a large spec takes more.
MEMORY="${GC_STRESS_MEMORY:-2G}"

# SPEC:N. A small N finds more and costs more: pick one that keeps the run to a
# few seconds. A spec that bounds its own memory does not belong here, because
# the guard mode holds released blocks back.
DEFAULT_SET=(
  # the collector
  spec/core/gc_spec.w:2003
  spec/core/gc_remembered_ranges_spec.w:200
  spec/core/gc_program_slots_spec.w:5
  spec/core/gc_string_pointer_spec.w:499
  spec/compiler/managed_heap_spec.w:5
  spec/compiler/gc_compiler_arenas_spec.w:499
  spec/compiler/accessor_declaration_loc_spec.w:3
  # goroutines and threads
  spec/core/gc_goroutine_stack_spec.w:97
  spec/core/gc_thread_kill_spec.w:5
  spec/compiler/goroutine_cleanup_capacity_spec.w:1
  spec/core/channel_spec.w:5
  spec/core/channel_timeout_thread_spec.w:5
  spec/core/mutex_thread_spec.w:5
  spec/core/future_promise_spec.w:5
  spec/core/thread_loop_capture_spec.w:5
  spec/core/thread_string_slab_spec.w:5
  # arrays, hashes, strings, JSON
  spec/core/arrays_hashes_spec.w:5
  spec/core/array_dup_spec.w:5
  spec/core/array_insert_spec.w:5
  spec/core/array_slice_view_grow_spec.w:5
  spec/core/hash_custom_spec.w:5
  spec/core/hash_insertion_order_spec.w:5
  spec/core/string_sort_content_spec.w:5
  spec/core/json_encode_rope_spec.w:5
  spec/core/json_parse_spec.w:5
  # integers
  spec/core/string_to_i_bignum_spec.w:5
  spec/compiler/bigint_release_reassign_spec.w:5
  spec/numeric/bigint_divmod_spec.w:5
  spec/numeric/bigint_powmod_spec.w:5
  spec/numeric/bigint_thread_isolation_spec.w:5
  spec/numeric/bigint_to_s_spec.w:5
  # closures and regular expressions
  spec/compiler/closure_capture_stack_spec.w:5
  spec/compiler/nested_closure_counted_capture_spec.w:5
  spec/compiler/regex_capture_storage_spec.w:5
  spec/core/regex_concatenated_subject_spec.w:5
  spec/core/regex_nullable_loop_spec.w:5
)

# Run a command with its output in a file. The alarm survives exec and ends a run
# that hangs with status 142. The braces hide the shell's own "Abort trap" line.
limited() { # file, then VAR=value ... command ...
  local file="$1"
  shift
  { perl -e 'alarm shift; exec "env", @ARGV' "$LIMIT" TUNGSTEN_MEMORY_LIMIT="$MEMORY" "$@" > "$file" 2>&1; } 2>/dev/null
}

# One spec: compile, run, and leave a line in OUT/<name>.result.
if [ "${1:-}" = "--job" ]; then
  OUT="$2"
  spec="${3%:*}"
  every="${3##*:}"
  name="$(basename "${spec%.w}")"
  bin="$OUT/$name"
  log="$OUT/$name.log"
  result() { echo "$1 [$name] $2" > "$OUT/$name.result"; echo "$1 [$name] $2"; }
  failed() { [ "$1" -ne 0 ] || grep -Eq '^FAIL([ :]|$)' "$log"; }
  run() { limited "$log" "$@" "$bin"; }

  managed="-DTUNGSTEN_MANAGED_HEAP"
  if grep -q 'GC\.enable' "$spec"; then managed=""; fi
  if ! "$TUNGSTEN" compile "$spec" --out "$bin" $managed > "$log" 2>&1; then
    cat "$log"
    result FAIL "compile failed"
    exit 0
  fi
  start=$SECONDS
  run TUNGSTEN_GC_GUARD=1 TUNGSTEN_GC_STRESS="$every"
  status=$?
  took=$((SECONDS - start))
  if failed "$status"; then
    grep -v '^PASS' "$log" | head -40
    cp "$log" "$OUT/$name.failed.log"
    # Say whether the switches found this or the spec fails anyway.
    run TUNGSTEN_GC_GUARD=0
    if failed "$?"; then plain="fails without the switches too"; else plain="passes without the switches"; fi
    result FAIL "exit $status with TUNGSTEN_GC_GUARD=1 TUNGSTEN_GC_STRESS=$every, ${took}s ($plain)"
  else
    result PASS "every $every allocations, ${took}s"
    [ -n "${GC_STRESS_KEEP:-}" ] || rm -f "$bin"
  fi
  exit 0
fi

[ -x "$ROOT/bin/tungsten-compiler" ] || { echo "bin/tungsten-compiler is missing: run bin/tungsten build" >&2; exit 1; }
if [ -n "${GC_STRESS_KEEP:-}" ]; then
  OUT="$GC_STRESS_KEEP"
  mkdir -p "$OUT"
  rm -f "$OUT"/*.result
else
  OUT="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-gc-stress.XXXXXX")"
  trap 'rm -rf "$OUT"' EXIT
fi
cd "$ROOT" || exit 1
fail=0

# ── 1. The switches do what they say ─────────────────────────────
cat > "$OUT/damage.w" <<'EOF'
# Damages the heap on purpose: the first argument says how.
fn write_past_end(a) (i64) i64
  raw_store_u64((a & 0x0000_FFFF_FFFF_FFFF) & -8, 40, 1)
  0

how = argv()[0]
if how == "overflow"
  # A header of 24 bytes and four i32 elements: a block of 40 bytes.
  a = i32[4]
  a[0] = 7
  write_past_end(wvalue_bits(a))
  << a[0]
elsif how == "late-write"
  p = ccall_nobox("w_mem_guard_malloc", 48) ## i64
  ccall_nobox("w_mem_guard_free", p)
  raw_store_u64(p, 16, 1)
elsif how == "twice"
  p = ccall_nobox("w_mem_guard_malloc", 48) ## i64
  ccall_nobox("w_mem_guard_free", p)
  ccall_nobox("w_mem_guard_free", p)
elsif how == "collections"
  GC.enable
  i = 0
  while i < 1000
    a = [i, i.to_s + " is long enough for the heap, not the slab, whatever the length of a slab slot is"]
    i += 1
  stat = GC.stat
  << "often" if stat[:minor_count] >= 50 && stat[:major_count] >= 50
<< "end of program"
EOF

check() { # name, wanted exit status, wanted text, environment
  local name="$1" want="$2" text="$3" got
  shift 3
  limited "$OUT/damage.log" "$@" "$OUT/damage" "$name"
  got=$?
  if [ "$got" -eq "$want" ] && grep -Fq "$text" "$OUT/damage.log"; then
    echo "PASS [$name]"
  else
    cat "$OUT/damage.log"
    echo "FAIL [$name] exit $got, wanted $want and \"$text\""
    fail=1
  fi
}

if ! "$TUNGSTEN" compile "$OUT/damage.w" --out "$OUT/damage" > "$OUT/damage.log" 2>&1; then
  cat "$OUT/damage.log"
  echo "FAIL [damage] compile failed"
  exit 1
fi
# 134 is SIGABRT.
check overflow 134 "size 40" TUNGSTEN_GC_GUARD=1
check overflow 134 "first bad byte at offset 40" TUNGSTEN_GC_GUARD=1
check late-write 134 "write to a released block" TUNGSTEN_GC_GUARD=1
check twice 134 "block released twice" TUNGSTEN_GC_GUARD=1
check none 0 "end of program" TUNGSTEN_GC_GUARD=1
check collections 0 "often" TUNGSTEN_GC_STRESS=10

# macOS 15's malloc_size read the region of an address in the nano zone's range
# before anything else, and faulted when there was none. This one does the same.
if [ "$(uname -s)" = Darwin ]; then
  cat > "$OUT/malloc_size.c" <<'EOF'
#include <malloc/malloc.h>
#include <stdint.h>
static size_t strict_malloc_size(const void *p) {
  uintptr_t a = (uintptr_t)p;
  if (a >> 44 == 6) (void)*(volatile char *)(a & ~(uintptr_t)0x1fffffff);
  return malloc_size(p);
}
__attribute__((used, section("__DATA,__interpose"))) static struct { const void *new, *old; } swap = {
    (const void *)strict_malloc_size, (const void *)malloc_size};
EOF
  "$("$ROOT/bin/commands/toolchain.sh" cc)" -dynamiclib -o "$OUT/malloc_size.dylib" "$OUT/malloc_size.c" &&
    "$TUNGSTEN" compile spec/core/gc_pointer_like_words_spec.w --out "$OUT/words" > "$OUT/words.log" 2>&1 &&
    limited "$OUT/words.log" DYLD_INSERT_LIBRARIES="$OUT/malloc_size.dylib" "$OUT/words"
  status=$?
  if [ "$status" -eq 0 ] && grep -q '^PASS pointer-like words' "$OUT/words.log"; then
    echo "PASS [pointer-like words]"
  else
    cat "$OUT/words.log"
    echo "FAIL [pointer-like words] exit $status"
    fail=1
  fi
fi

# ── 2. The specs ─────────────────────────────────────────────────
if [ $# -gt 0 ]; then specs=("$@"); else specs=("${DEFAULT_SET[@]}"); fi
for spec in "${specs[@]}"; do
  case "$spec" in *:*) ;; *) spec="$spec:11" ;; esac
  printf '%s\0' "$spec"
done | xargs -0 -n 1 -P "$JOBS" "${BASH:-bash}" "$ROOT/scripts/test-gc-stress.sh" --job "$OUT"

for spec in "${specs[@]}"; do
  name="$(basename "${spec%:*}" .w)"
  grep -q '^PASS' "$OUT/$name.result" 2>/dev/null || fail=1
done

if [ "$fail" -ne 0 ]; then
  echo "test-gc-stress: FAIL"
  exit 1
fi
echo "test-gc-stress: OK (${#specs[@]} specs, ${SECONDS}s)"
