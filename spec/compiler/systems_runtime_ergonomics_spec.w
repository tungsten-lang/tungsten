# spec: fast
# Focused cross-engine spec for systems/runtime ergonomics & codegen upgrades:
#   1. Zero-trampoline Tungsten.export! + inline!/alwaysinline!/cold!/noinline!
#   2. Zero-cost `- data (raw)` pointer struct views (`ClassName.at(ptr)`)
#   3. Unboxed `f64`/`f32` top-level `fn` signatures & bare 64-bit hex masks
#   4. Direct `raw_*`, `ptr_*`, atomic, memory, bitcast, and `bswap*` intrinsics
#   5. Inline fast paths for `w_value_release_loop` & `w_bigint_add_mut`/`sub_mut`

-> assert_eq(name, got, want)
  if got != want
    raise "FAIL " + name + ": got " + got.to_s() + ", expected " + want.to_s()

# --- 1. Directives: export!, inline!, alwaysinline!, cold!, noinline! ---

fn sys_exported_mix(a, b) (i64 i64) i64
  Tungsten.export!("w_sys_erg_test_mix")
  (a * 31) + b

-> sys_exported_kept(x)
  Tungsten.export!("w_sys_erg_test_kept", "i64", keep: true)
  Tungsten.inline!
  x + 7

-> sys_exported_dead(x)
  Tungsten.export!("w_sys_erg_test_dead", "i64")
  x + 999

fn sys_exported_void_cabi(tag, p0, p1, p2) (i64 i64 i64 i64) i64
  Tungsten.export!("w_sys_erg_test_void_cabi", "void(i64,ptr,ptr,ptr)", keep: true)
  raw_store_u64(p0, tag + raw_load_u64(p1) + raw_load_u64(p2))
  0

fn sys_exported_i32_cabi(pa, pb) (i64 i64) i64
  Tungsten.export!("w_sys_erg_test_i32_cabi", "i32(ptr,ptr)", keep: true)
  raw_load_i32(pa, 0) - raw_load_i32(pb, 0)

fn sys_always_inline_add(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  a + b * 3

-> sys_cold_fallback(msg_code)
  Tungsten.cold!
  msg_code * 10 + 1

-> sys_noinline_helper(v)
  Tungsten.noinline!
  v - 4

-> sys_alwaysinline_nonleaf(v)
  Tungsten.alwaysinline!
  sys_noinline_helper(v) + 10

assert_eq("export.direct_fn", sys_exported_mix(10, 5), 315)
assert_eq("export.inline_kept", sys_exported_kept(35), 42)
assert_eq("directive.alwaysinline", sys_always_inline_add(4, 9), 31)
assert_eq("directive.alwaysinline_nonleaf", sys_alwaysinline_nonleaf(20), 26)
assert_eq("directive.cold", sys_cold_fallback(6), 61)
assert_eq("directive.noinline", sys_noinline_helper(20), 16)

cabi_buf = raw_calloc(3, 8)
raw_store_u64(cabi_buf + 8, 100)
raw_store_u64(cabi_buf + 16, 23)
sys_exported_void_cabi(7, cabi_buf, cabi_buf + 8, cabi_buf + 16)
assert_eq("export.void_cabi", raw_load_u64(cabi_buf), 130)
raw_store_u32(cabi_buf, 500)
raw_store_u32(cabi_buf + 8, 125)
assert_eq("export.i32_cabi", sys_exported_i32_cabi(cabi_buf, cabi_buf + 8), 375)
raw_free(cabi_buf)

# --- 2. Zero-cost `- data (raw)` pointer struct views ---

+ RawEventView
  - data (raw)
    u64 ident
    i32 filter
    u16 flags
    u8 fflags
    i8 pad
    f64 weight
    u64[2] udata

  -> write_header(id, flt, flg, ff, pd)
    $ident = id
    $filter = flt
    $flags = flg
    $fflags = ff
    $pad = pd
    self

  -> set_udata(i, v)
    $udata[i] = v

  -> get_udata(i)
    $udata[i]

  -> bump_flags(delta)
    $flags += delta

  -> summary
    $filter + $flags + $fflags + $pad + $udata[0] + $udata[1]

raw_buf = raw_calloc(1, 64)
ev = RawEventView.at(raw_buf)
ev.write_header(0x1234_5678_9ABC_DEF0 ## u64, -42, 0x1002, 0x7F, -5)
ev$weight = ~6.5
ev.set_udata(0, 1000)
ev$udata[1] = 2345
ev.bump_flags(3)

assert_eq("raw_view.ident_field", ev$ident, 0x1234_5678_9ABC_DEF0 ## u64)
assert_eq("raw_view.ident_getter", ev.ident, 0x1234_5678_9ABC_DEF0 ## u64)
assert_eq("raw_view.filter_signed", ev.filter, -42)
assert_eq("raw_view.flags_bumped", ev.flags, 0x1005)
assert_eq("raw_view.fflags_u8", ev.fflags, 127)
assert_eq("raw_view.pad_i8", ev.pad, -5)
assert_eq("raw_view.weight_f64", ev.weight, ~6.5)
assert_eq("raw_view.udata_0", ev.get_udata(0), 1000)
assert_eq("raw_view.udata_1", ev$udata[1], 2345)
assert_eq("raw_view.summary", ev.summary(), -42 + 0x1005 + 127 - 5 + 1000 + 2345)
assert_eq("raw_view.mem_layout_u32", raw_load_i32(raw_buf, 8), -42)
assert_eq("raw_view.mem_layout_u16", ptr_load_u16(raw_buf, 12), 0x1005)
assert_eq("raw_view.mem_layout_f64", raw_load_f64(raw_buf, 16), ~6.5)
assert_eq("raw_view.chained_at", RawEventView.at(raw_buf).get_udata(1), 2345)
raw_free(raw_buf)

# --- 3. Raw `f64`/`f32` top-level `fn` signatures & bare 64-bit hex masks ---

fn hypot_sq_f64(x, y) (f64 f64) f64
  x * x + y * y

fn f64_to_scaled_i64(x) (f64) i64
  if x < ~0.0
    return (x * ~10.0).to_i()
  (x * ~100.0).to_i()

fn i64_to_half_f64(n) (i64) f64
  (n ## f64) * ~0.5

fn mix_f32_scalar(a, b, k) (f32 f32 i64) f32
  a * b + (k ## f32)

fn mask_high_hex(x) (u64) u64
  kept = x & 0xFFFA_0000_0000_0000
  flipped = kept ^ 0x0005_0000_0000_0001
  flipped | 0x0000_0000_0000_00F0

fn hex_width_tag(x) (u8) i64
  8
fn hex_width_tag(x) (u16) i64
  16
fn hex_width_tag(x) (u32) i64
  32
fn hex_width_tag(x) (u64) i64
  64

fn widen_to_u64(x) (u64) u64
  x ^ 0xFFFA_0000_0000_0000

fn float_intrinsics_f64(x) (f64) i64
  fl = x.floor
  cl = x.ceil
  rn = x.round
  ab = x.abs
  sq = ab.sqrt
  tr = sq.truncate
  fl + cl + rn + tr.to_i + (x.finite? ? 10 : 0) + (x.nan? ? 100 : 0) + (x.infinite? ? 1000 : 0)

assert_eq("raw_float.f64_f64", hypot_sq_f64(~3.0, ~4.0), ~25.0)
assert_eq("raw_float.f64_to_i64_pos", f64_to_scaled_i64(~2.75), 275)
assert_eq("raw_float.f64_to_i64_neg", f64_to_scaled_i64(~-1.5), -15)
assert_eq("raw_float.i64_to_f64", i64_to_half_f64(19), ~9.5)
assert_eq("raw_float.f32_mix", mix_f32_scalar(~1.5 ## f32, ~2.0 ## f32, 4), ~7.0)
assert_eq("raw_float.intrinsics", float_intrinsics_f64(~-9.25), -10 + -9 + -9 + 3 + 10)
assert_eq("hex_mask.u64_no_hint", mask_high_hex(0xFFFA_1234_5678_9ABC), 0xFFFF_0000_0000_00F1)
assert_eq("hex_width.u8", hex_width_tag(0xFF), 8)
assert_eq("hex_width.u16", hex_width_tag(0x1005), 16)
assert_eq("hex_width.u32", hex_width_tag(0x89AB_CDEF), 32)
assert_eq("hex_width.u64", hex_width_tag(0xFFFA_0000_0000_0000), 64)
assert_eq("hex_widen.u8_to_u64", widen_to_u64(0xFF), 0xFFFA_0000_0000_00FF)
assert_eq("hex_widen.u16_to_u64", widen_to_u64(0x1234), 0xFFFA_0000_0000_1234)
assert_eq("hex_widen.u32_to_u64", widen_to_u64(0x89AB_CDEF), 0xFFFA_0000_89AB_CDEF)

# --- 4. Direct raw pointer, memory, allocator, atomic, bitcast, bswap ops ---

mem = raw_malloc(32)
raw_memset(mem, 0xAA, 32)
assert_eq("raw.u8_1arg", raw_load_u8(mem), 0xAA)
raw_store_u8(mem, 0xFE)
assert_eq("raw.i8_1arg", raw_load_i8(mem), -2)
raw_store_u8(mem, 1, 0x80)
assert_eq("raw.i8_2arg", raw_load_i8(mem, 1), -128)

raw_store_u16(mem, 3, 0xFF80)
assert_eq("raw.u16_unaligned", raw_load_u16(mem, 3), 0xFF80)
assert_eq("raw.i16_unaligned", raw_load_i16(mem, 3), -128)

raw_store_u32(mem, 5, 0xFFFF_FF00)
assert_eq("raw.u32_unaligned", raw_load_u32(mem, 5), 0xFFFF_FF00)
assert_eq("raw.i32_unaligned", raw_load_i32(mem, 5), -256)

raw_store_u64(mem, 7, -123456789)
assert_eq("raw.u64_unaligned", raw_load_u64(mem, 7), -123456789)

raw_store_f32(mem, 9, ~-3.5)
assert_eq("raw.f32_unaligned", raw_load_f32(mem, 9), ~-3.5)
raw_store_f64(mem, 13, ~123.125)
assert_eq("raw.f64_unaligned", raw_load_f64(mem, 13), ~123.125)

# Aligned ptr_load_* / ptr_store_* (both offset and 0-offset forms)
ptr_store_u16(mem, 0xBEEF)
assert_eq("ptr.u16_0off", ptr_load_u16(mem), 0xBEEF)
ptr_store_u32(mem, 4, 0x89AB_CDEF)
assert_eq("ptr.u32_off", ptr_load_u32(mem, 4), 0x89AB_CDEF)
ptr_store_u64(mem, 8, 9876543210)
assert_eq("ptr.u64_off", ptr_load_u64(mem, 8), 9876543210)

# Realloc + memcpy + overlapping memmove + memcmp
mem = raw_realloc(mem, 64)
mem2 = raw_calloc(1, 64)
i = 0
while i < 16
  raw_store_u8(mem, i, i + 1)
  i += 1
raw_memcpy(mem2, mem, 16)
assert_eq("raw.memcmp_eq", raw_memcmp(mem, mem2, 16), 0)
raw_memmove(mem2 + 4, mem2, 12)
assert_eq("raw.memmove_overlap_0", raw_load_u8(mem2, 4), 1)
assert_eq("raw.memmove_overlap_11", raw_load_u8(mem2, 15), 12)
assert_eq("raw.memcmp_lt", raw_memcmp(mem2, mem, 16) < 0, true)

# Atomics (u32 & u64, CAS, fetch_add)
raw_atomic_store_u32(mem, 0x1357_2468)
assert_eq("atomic.u32", raw_atomic_load_u32(mem), 0x1357_2468)
raw_atomic_store_u64(mem + 8, 100)
assert_eq("atomic.u64_load", raw_atomic_load_u64(mem + 8), 100)
assert_eq("atomic.cas_fail", raw_atomic_cas_u64(mem + 8, 99, 200), 0)
assert_eq("atomic.cas_unchanged", raw_atomic_load_u64(mem + 8), 100)
assert_eq("atomic.cas_ok", raw_atomic_cas_u64(mem + 8, 100, 250), 1)
assert_eq("atomic.fetch_add_old", raw_atomic_fetch_add_u64(mem + 8, 25), 250)
assert_eq("atomic.fetch_add_new", raw_atomic_load_u64(mem + 8), 275)

raw_free(mem)
raw_free(mem2)

# Float bitcasts & bswap16/32/64
f64_bits = raw_f64_to_bits(~1.0)
assert_eq("bitcast.f64_1", f64_bits, 0x3FF0_0000_0000_0000)
assert_eq("bitcast.f64_rt", raw_bits_to_f64(f64_bits), ~1.0)
f32_bits = raw_f32_to_bits(~-2.0)
assert_eq("bitcast.f32_neg2", f32_bits, 0xC000_0000)
assert_eq("bitcast.f32_rt", raw_bits_to_f32(f32_bits), ~-2.0)
assert_eq("bswap.16", bswap16(0x1234), 0x3412)
assert_eq("bswap.32", bswap32(0x1234_5678), 0x7856_3412)
assert_eq("bswap.64", bswap64(0x0102_0304_0506_0708), 0x0807_0605_0403_0201)

# --- 5. Loop ownership (`w_value_release_loop`) & mutating add/sub fast paths ---

+ BumpCounter
  -> new(@v) rw
  -> bump(d)
    @v += d

-> loop_inline_fast(n)
  b = BumpCounter.new(0)
  h = {a: 3, d: 1}
  acc = 0
  i = 0
  while i < n
    acc += b.bump(1)
    acc += h[:a] - h[:d]
    i += 1
  acc

assert_eq("fastpath.inline_loop", loop_inline_fast(1000), 500500 + 2000)

# Cross the signed i48 boundary (2^47 - 1 = 140737488355327) both upward into
# heap BigInt and downward back into inline i48 inside a mutating loop.
-> loop_i48_boundary_crossover(n)
  h = {}
  h[:a] = 140737488355300
  h[:d] = 10
  acc = 0
  i = 0
  while i < n
    if i > 0
      h[:a] = 0
    acc += h[:a] + h[:d]
    i += 1
  peak = acc
  j = 0
  while j < n - 1
    h[:a] = 0
    acc -= h[:a] + h[:d]
    j += 1
  [peak, acc]

pair = loop_i48_boundary_crossover(9)
assert_eq("fastpath.bigint_promote", pair[0], 140737488355390)
assert_eq("fastpath.bigint_demote", pair[1], 140737488355310)

<< "ALL SYSTEMS RUNTIME ERGONOMICS CHECKS PASSED"
