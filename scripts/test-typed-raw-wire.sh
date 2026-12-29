#!/usr/bin/env bash
# Typed code must lower to raw machine ops: a typed fn in
# spec/fixtures/typed/raw_probe.w that calls a boxed arithmetic helper
# (__w_add_fast, __w_shl_fast, __w_mul_fast, w_bigint_*_mut, __w_int_fast, ...)
# has regressed to the boxed path. Float functions still take and return boxed
# floats (the raw ABI covers integer and typed-array parameters only), so the
# param unbox __w_to_i64_fast is allowed in the float-returning fns.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten}"
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
"$TUNGSTEN" --wire "$ROOT/spec/fixtures/typed/raw_probe.w" >"$tmp" 2>&1
fail=0
for fn in fa fc gc hc band mixf elemf elemf2 loopshl early clip useclip wid tern2 flt gtab iteach itzip itmap manual_n; do
  body=$(awk -v f="$fn" '$1 == "function" && index($2, "__w_" f "__") == 1 {on=1; next} on && /^$/ {on=0} on {print}' "$tmp")
  if [[ -z "$body" ]]; then
    echo "typed-raw: no WIRE for $fn" >&2; fail=1; continue
  fi
  bad=$(printf '%s\n' "$body" | grep -E '@(__w_(add|sub|mul|shl|shr|band|bor|bxor|int|div|mod|gte|gt|lt|lte)_fast|w_bigint_[a-z_]*mut|w_(add|sub|mul)\b|w_index_raw_i64)' || true)
  if [[ "$fn" != mixf && "$fn" != elemf && "$fn" != elemf2 && "$fn" != flt ]]; then
    bad="$bad$(printf '%s\n' "$body" | grep -E '@__w_to_i64_fast' || true)"
  fi
  # Typed-array iterators: raw index loops, no closure, no bounds check.
  # (itzip keeps the generic zip as its unequal-size fallback.)
  if [[ "$fn" == it* ]]; then
    pat='closure_new|call_method_i64|@__w_ta_bounds_check'
    [[ "$fn" == itzip ]] && pat='@__w_ta_bounds_check'
    bad="$bad$(printf '%s\n' "$body" | grep -E "$pat" || true)"
  fi
  if [[ -n "$bad" ]]; then
    echo "typed-raw: $fn boxes:" >&2; printf '%s\n' "$bad" >&2; fail=1
  fi
done
(( fail == 0 )) && echo "typed raw wire: ok"
(( fail == 0 )) || exit "$fail"

# Both arithmetic and dynamic dispatch can return the right small value
# after an accidental box. Check the instructions before either backend.
"$TUNGSTEN" --wire "$ROOT/spec/compiler/raw_view_arithmetic_spec.w" >"$tmp"
awk '
  /^function / { raw = $2 ~ /^__w_(advance_view|view_high_bit)__/ }
  raw && /view_load_field/ { loads++ }
  raw && /view_store_field/ { stores++ }
  raw && /add_i64/ { adds++ }
  raw && /icmp_i64/ { compares++ }
  raw && /lshr_i64/ { shift++ }
  raw && /call_|nanbox|unbox/ { print "boxed view:", $0; bad = 1 }
  END {
    if (bad || loads < 3 || !stores || adds < 2 || !compares || !shift) {
      print "unexpected raw view WIRE", loads, stores, adds, compares, shift
      exit 1
    }
  }
' "$tmp"

"$TUNGSTEN" --wire "$ROOT/spec/compiler/known_callback_spec.w" >"$tmp"
awk '
  /^function / {
    loopfn = $2 ~ /^__callback_[0-9]+_apply_steps\(/
    closed = $2 ~ /^__w_(closed_steps|biased_steps|param_steps|repeat_direct|pair_test|call_direct)[_(]/
    plain = $2 ~ /^__w_CallbackOwner_independent__/
    inner = 0
    if (loopfn && /\(count, initial\)/) stateless++
    if (loopfn && /\(count, initial, __capture\./) captured++
    if (closed) callers++
  }
  loopfn && /while.body\./ { inner = 1 }
  loopfn && /while.end\./ { inner = 0 }
  inner && /@__w_bump_word__/ { direct++ }
  inner && /call_method|@(__w_(int|cast_i64|to_i64)_fast|w_closure_call)/ { bad = 1 }
  closed && /closure_new|call_method|@w_closure_call/ { bad = 1 }
  plain && /null_ptr/ { empty++ }
  plain && /alloca_array|store_ptr/ { bad = 1 }
  END {
    if (bad || !stateless || captured < 2 || callers != 6 || direct < 3 || !empty) {
      print "unexpected callback WIRE", bad, stateless, captured, callers, direct, empty
      exit 1
    }
  }
' "$tmp"
echo "raw views and specialized callbacks: ok"

# The same semantic checks can pass if every append silently falls back.
"$TUNGSTEN" --wire "$ROOT/spec/compiler/short_literal_append_spec.w" >"$tmp"
awk '
  /^function / {
    fill = $2 ~ /^__w_fill_literal__/
    pattern = $2 ~ /^__w_fill_pattern__/
    wide = $2 ~ /^__w_wide_literals__/
    parity = $2 ~ /^__w_alternating_literals__/
    observed = $2 ~ /^__w_(observed_appends|separate_buffers)__/
  }
  /@w_strbuf_try_fill/ { if (fill) guards++; if (pattern) patterns++; if (observed) bad = 1 }
  /@w_strbuf_try_fill_pair / { if (wide) pairs++; if (parity) alternating++ }
  /@w_strbuf_append/ { if (fill) fallback++; if (pattern) writes++; if (observed) ordinary++ }
  END {
    if (bad || guards != 3 || fallback < 3 || patterns != 3 || pairs != 1 || alternating != 3 || writes < 7 || ordinary < 6) {
      print "unexpected literal append WIRE", bad, guards, fallback, patterns, writes, ordinary, pairs, alternating
      exit 1
    }
  }
' "$tmp"
echo "guarded literal fills: ok"

# ARM64 Cinder recognizes these patterns during instruction selection.
# Clang needs the explicit WIRE version, including the scalar fallback.
TUNGSTEN_BACKEND=clang "$TUNGSTEN" --wire "$ROOT/spec/compiler/bounded_loops_spec.w" >"$tmp"
awk '
  /^function / {
    sparse = $2 ~ /^__w_sparse_value__/
    eligible = $2 ~ /^__w_((bounded_sum|periodic_xor)__|growing_bound\()/
    unsafe = $2 ~ /^__w_(changing_sum|strided_sum)__/
    fast = 0
  }
  sparse && /case\.probe\.[0-9]+:/ { probes++ }
  sparse && /switch_i64/ { exact++ }
  /@w_array_try_decode_period/ { if (eligible) guards++; if (unsafe) bad = 1 }
  eligible && /period\.body\.[0-9]+:/ { fast = 1 }
  eligible && /@__w_array_get_i64_fast/ { if (fast) bad = 1; fallback++ }
  fast && /load_i64_at/ { cached++ }
  END {
    if (bad || probes != 1 || exact != 1 || guards != 3 || cached != 3 || fallback < 3) {
      print "unexpected bounded loop WIRE", bad, probes, exact, guards, cached, fallback
      exit 1
    }
  }
' "$tmp"
if [[ "$(uname -m)" == arm64 || "$(uname -m)" == aarch64 ]]; then
  TUNGSTEN_BACKEND=cinder "$TUNGSTEN" --wire "$ROOT/spec/compiler/bounded_loops_spec.w" >"$tmp"
  if grep -Eq '@w_array_try_decode_period|^  case\.probe\.[0-9]+:' "$tmp"; then
    echo "ARM64 Cinder should select its own cyclic reads and sparse switches" >&2
    exit 1
  fi
fi
echo "guarded cyclic reads and sparse switches: ok"

# Ownership runs after the WIRE dump. Pure conversions must be included
# in the prefilter even in functions with no boxed arithmetic. Returning
# the value, on the other hand, transfers it to the caller.
TUNGSTEN_LL_PATH="$tmp" "$TUNGSTEN" compile "$ROOT/spec/compiler/decimal_groups_spec.w" --release --emit-ll >/dev/null
awk '
  /^define / {
    read = $0 ~ /\(i64 %\.receiver\)/
    cycle = $0 ~ /\(i64 %\.items, i64 %\.n\)/
    escape = $0 ~ /\(i64 %\.value\)/
    parse = cast = 0
  }
  /call i64 @__w_fast_to_i\(/ { parse = 1 }
  parse && /call i64 @__w_(cast|to)_i64_fast\(/ { cast = 1 }
  parse && /call void @__w_parsed_int_release\(/ {
    if (escape) bad = 1
    if (read && cast) single++
    if (cycle && cast) repeated++
  }
  escape && parse && /ret i64 / { returned++ }
  END {
    if (bad || single != 1 || repeated != 1 || !returned) {
      print "unexpected parsed integer releases", bad, single, repeated, returned
      exit 1
    }
  }
' "$tmp"
echo "guarded integer conversion releases: ok"

# Different period widths must share the largest scratch allocation.
TUNGSTEN_BACKEND=clang TUNGSTEN_LL_PATH="$tmp" "$TUNGSTEN" compile "$ROOT/spec/compiler/disjoint_scratch_spec.w" --release --emit-ll >/dev/null
awk '
  /^define / { target = /\(i64 %\.n, i64 %\.m\)/ }
  target && /alloca \[[0-9]+ x i64\]/ {
    arrays++
    if (/alloca \[8 x i64\]/) storage = $1
  }
  target && /ptrtoint ptr/ && $5 == storage { pointers[$1] = 1 }
  target && /call i64 @w_array_try_decode_period/ {
    sub(/\)$/, "", $NF)
    if (pointers[$NF]) guards++
  }
  END { if (arrays != 1 || guards != 2) exit 1 }
' "$tmp"
echo "disjoint scratch reuse: ok"

TUNGSTEN_BACKEND=clang "$TUNGSTEN" --wire "$ROOT/spec/compiler/contiguous_copy_spec.w" >"$tmp"
if grep -q '@w_array_try_copy_disjoint' "$tmp"; then
  echo "Clang should retain its inline vector copy" >&2
  exit 1
fi
if [[ "$(uname -m)" == arm64 || "$(uname -m)" == aarch64 ]]; then
  TUNGSTEN_BACKEND=cinder "$TUNGSTEN" --wire "$ROOT/spec/compiler/contiguous_copy_spec.w" >"$tmp"
  awk '
    /@w_array_try_copy_disjoint/ { guards++ }
    /^  copy\.slow\./ { fallbacks++ }
    END { if (guards != 2 || fallbacks != 2) exit 1 }
  ' "$tmp"
fi
echo "disjoint copy guards: ok"

# One factory call, two closure literals in a local table (including
# another factory result), and one in a mixed table. A returned table
# and a returned element must both keep their owning constructors.
TUNGSTEN_LL_PATH="$tmp" "$TUNGSTEN" compile "$ROOT/spec/compiler/borrowed_blocks_spec.w" --release --emit-ll >/dev/null
awk '
  /^define / { borrowed = owning = stores = 0 }
  /call i64 @w_closure_borrow\(/ { borrowed++; total++ }
  /call i64 @w_closure_new_a\(/ { owning++ }
  /call i64 @__w_array_lit_store\(/ { stores++ }
  /^}/ && stores == 2 {
    if (borrowed == 2 && !owning) local++
    if (borrowed == 1 && owning == 1) mixed++
    if (!borrowed && owning) escaped++
  }
  END { if (total != 4 || local != 1 || mixed != 1 || escaped < 2) exit 1 }
' "$tmp"
echo "borrowed and escaping blocks: ok"
