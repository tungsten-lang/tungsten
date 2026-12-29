# Native Tungsten Array, TypedArray, View, BigArray, SmallArray, BoolArray, Bytes,
# Fused Elementwise/Parallel Pipelines, Reductions, & SIMD/Matrix Kernels.
# Replaces runtime/runtime_arrays.c (5,352 lines of C) + runtime.c array pools.

+ WBigArrayMetaView
  - data (raw)
    u8    btype
    i8    ebits
    u8    flags
    u8[5] _pad
    i64   start
    i64   size
    i64   cap
    u64   slots

+ WViewEntryView
  - data (raw)
    u64 view_wv
    i64 elem_offset

+ WViewNodeView
  - data (raw)
    u64 parent
    u64 entries
    i32 count
    i32 cap
    u64 next_ptr

+ WArraysStateView
  - data (raw)
    u64[64] view_buckets
    i64     any_views
    i64     fused_mt_min
    i64     fused_heavy_mt_min
    i64[16] probe_counters
    u64     rdx_scratch_ptr
    u64     rdx_scratch_cap
    u64     rdx_scratch_busy
    u8[64]  view_lock

+ WArraysTlsView
  - data (raw)
    u64[64]   poly_pool
    i32       poly_pool_cnt
    i32[9]    typed_pool_cnt
    u64[576]  typed_pool
    i64       fused_depth
    u64[4]    park_arr
    i32       park_cnt
    i32       _pad_park

+ WFusedTaskView
  - data (raw)
    i64 fn_addr
    i64 blk
    i64 lo
    i64 hi

# ---- State & TLS Accessors + Low-Level FP16/BF16 Primitives ----

fn __arr_state_init_slow(slot) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  nb = calloc(1, 832) ## i64
  st = WArraysStateView.at(nb)
  st$fused_mt_min = 65536
  st$fused_heavy_mt_min = 4096
  pthread_mutex_init(nb + 688, 0)
  if raw_atomic_cas_u64(slot, 0 ## u64, nb ## u64) == 1
    return nb
  pthread_mutex_destroy(nb + 688)
  free(nb)
  raw_atomic_load_u64(slot) ## i64

fn __arr_state() i64
  Tungsten.alwaysinline!
  slot = __ll_arrays_state_slot()
  p = ptr_load_u64(slot) ## i64
  p != 0 ? p : __arr_state_init_slow(slot)

fn __arr_tls_init_slow(slot) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  p = calloc(1, 5248) ## i64
  ptr_store_u64(slot, p ## u64)
  p

fn __arr_tls() i64
  Tungsten.alwaysinline!
  slot = __ll_arrays_tls_slot()
  p = ptr_load_u64(slot) ## i64
  p != 0 ? p : __arr_tls_init_slow(slot)

fn __ll_f16_to_f64_bits(u16_bits) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %t = trunc i64 %u16_bits to i16
      %h = bitcast i16 %t to half
      %d = fpext half %h to double
      %b = bitcast double %d to i64
      ret i64 %b
  IR

fn __ll_f16_to_f64(u16_bits) (i64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__ll_f16_to_f64_bits(u16_bits))

fn __ll_f64_bits_to_f16(d_bits) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %d = bitcast i64 %d_bits to double
      %h = fptrunc double %d to half
      %t = bitcast half %h to i16
      %z = zext i16 %t to i64
      ret i64 %z
  IR

fn __ll_f64_to_f16(d) (f64) i64
  Tungsten.alwaysinline!
  __ll_f64_bits_to_f16(raw_f64_to_bits(d))

fn __bf16_to_f64(u16_bits) (i64) f64
  Tungsten.alwaysinline!
  f32_b = ((u16_bits & 0xFFFF) << 16)
  (raw_bits_to_f32(f32_b) ## f64)

fn __f64_to_bf16(d) (f64) i64
  Tungsten.alwaysinline!
  u = raw_f32_to_bits(d ## f32) ## u64
  if (u & 0x7F80_0000) == 0x7F80_0000 && (u & 0x007F_FFFF) != 0
    return ((u >> 16) | 0x0040) ## i64
  bias = 0x7FFF + ((u >> 16) & 1)
  (((u + bias) >> 16) & 0xFFFF) ## i64

# ---- FP8 (OCP E4M3 / E5M2) ----
# The semantics Apple M6 hardware has (F1CVTL; FCVTXN + FCVTN with FPMR.OSC=0),
# so Cinder can lower these calls to those instructions bit-for-bit:
#   store: round to nearest, ties to even, from the exact f64 (one rounding).
#     Overflow is not saturating: E4M3 has no infinity and gives NaN 0x7F
#     (sign kept), E5M2 gives +-inf (0x7C). +-inf store as those too.
#     A NaN stores as 0x7F (E4M3) / 0x7E (E5M2), sign dropped.
#   load: exact; every NaN code loads as the positive quiet NaN.
# E4M3: 3 mantissa bits, bias 7, max 448 (0x7E), NaN 0x7F.
# E5M2: 2 mantissa bits, bias 15, max 57344 (0x7B), inf 0x7C, NaN 0x7D-0x7F.

fn __f8_decode_bits(code, e4m3) (i64, i64) i64
  c = code & 0xFF
  sign = ((c >> 7) ## u64) << 63
  mb = e4m3 != 0 ? 3 : 2
  bias = e4m3 != 0 ? 7 : 15
  e = (c & 0x7F) >> mb
  m = c & ((1 << mb) - 1)
  if e4m3 != 0
    if (c & 0x7F) == 0x7F
      return 0x7FF8000000000000
  elsif e == 31
    return m == 0 ? ((sign | 0x7FF0000000000000) ## i64) : 0x7FF8000000000000
  if e == 0
    if m == 0
      return sign ## i64
    p = mb - 1
    while ((m >> p) & 1) == 0
      p -= 1
    fexp = (1 - bias) - mb + p + 1023
    frac = ((m - (1 << p)) ## u64) << ((52 - p) ## u64)
    return (sign | ((fexp ## u64) << 52) | frac) ## i64
  fexp = e - bias + 1023
  (sign | ((fexp ## u64) << 52) | ((m ## u64) << ((52 - mb) ## u64))) ## i64

fn __f8_encode_bits(d_bits, e4m3) (i64, i64) i64
  u = d_bits ## u64
  s = ((u >> 63) << 7) ## i64
  exp = ((u >> 52) & 0x7FF) ## i64
  mant = (u & 0x000F_FFFF_FFFF_FFFF) ## i64
  if exp == 0x7FF
    if mant != 0
      return e4m3 != 0 ? 0x7F : 0x7E
    return s | (e4m3 != 0 ? 0x7F : 0x7C)
  if exp == 0
    return s
  mb = e4m3 != 0 ? 3 : 2
  bias = e4m3 != 0 ? 7 : 15
  emin = 1 - bias
  e = exp - 1023
  sig = mant | 0x0010_0000_0000_0000
  shift = 52 - mb
  if e < emin
    shift += emin - e
  if shift > 60
    return s
  q = sig >> (shift ## u64)
  rem = sig & ((1 << shift) - 1)
  half = 1 << (shift - 1)
  if rem > half || (rem == half && (q & 1) != 0)
    q += 1
  code = e < emin ? q : (((e + bias) << mb) + q - (1 << mb))
  if e4m3 != 0
    return code > 0x7E ? (s | 0x7F) : (s | code)
  code > 0x7B ? (s | 0x7C) : (s | code)

# The four entry points compiled code calls (all-i64: FP8 code <-> f64 bits).
# Cinder replaces the calls with F1CVTL / FCVTXN+FCVTN on CPUs with FEAT_FP8.
fn w_f8_e4m3_to_f64(code) (i64) i64
  Tungsten.export!("w_f8_e4m3_to_f64")
  __f8_decode_bits(code, 1)

fn w_f8_e5m2_to_f64(code) (i64) i64
  Tungsten.export!("w_f8_e5m2_to_f64")
  __f8_decode_bits(code, 0)

fn w_f64_to_f8_e4m3(d_bits) (i64) i64
  Tungsten.export!("w_f64_to_f8_e4m3")
  __f8_encode_bits(d_bits, 1)

fn w_f64_to_f8_e5m2(d_bits) (i64) i64
  Tungsten.export!("w_f64_to_f8_e5m2")
  __f8_encode_bits(d_bits, 0)

# ---- Element-Width & Boxing Helpers ----

fn __box_arr_ptr(ap) (i64) i64
  Tungsten.alwaysinline!
  (0xFFF4_0000_0000_0000 | ((ap ## u64) & 0x0000_FFFF_FFFF_FFF0)) ## i64

fn __ebits_valid?(bits) (i64) bool
  Tungsten.alwaysinline!
  bits == 65 || bits == 66 || bits == 64 || bits == -64 || bits == 33 || bits == 32 || bits == -32 || bits == 8 || bits == 108 || bits == 16 || bits == 116 || bits == -16 || bits == -116 || bits == 1 || bits == 4 || bits == -4 || bits == -104 || bits == -108 || bits == -109

fn __ebits_storage_bits(bits) (i64) i64
  Tungsten.alwaysinline!
  if bits == 65 || bits == 66 || bits == 64 || bits == -64
    return 64
  if bits == 33 || bits == 32 || bits == -32
    return 32
  if bits == 16 || bits == 116 || bits == -16 || bits == -116
    return 16
  if bits == 8 || bits == 108 || bits == -108 || bits == -109
    return 8
  if bits == 4 || bits == -4 || bits == -104
    return 4
  if bits == 1
    return 1
  bits < 0 ? -bits : bits

fn w_array_storage_bits(bits) (i64) i64
  Tungsten.export!("w_array_storage_bits")
  __ebits_storage_bits(bits)

fn __ebits_is_float?(bits) (i64) bool
  Tungsten.alwaysinline!
  bits == -64 || bits == -32 || bits == -16 || bits == -116 || bits == -108 || bits == -109 || bits == -104

fn __ebits_is_signed_int?(bits) (i64) bool
  Tungsten.alwaysinline!
  bits == 66 || bits == 33 || bits == 116 || bits == 108 || bits == -4

fn __array_byte_size(ebits, count) (i64, i64) i64
  Tungsten.alwaysinline!
  if count <= 0
    return 0
  sb = __ebits_storage_bits(ebits)
  if sb == 64
    return count << 3
  if sb == 32
    return count << 2
  if sb == 16
    return count << 1
  if sb == 8
    return count
  if sb == 4
    return (count + 1) >> 1
  if sb == 1
    return (count + 7) >> 3
  count * (sb >> 3)

fn __array_next_cap(cap) (i64) i64
  Tungsten.alwaysinline!
  if cap <= 0
    return 8
  if cap >= 0x7FFF_FFFF
    w_raise_cstr_msg("RuntimeError: typed array capacity exceeds INT32_MAX — use BigArray")
  nxt = cap < 16384 ? (cap << 1) : (cap + ((cap + 3) >> 2))
  nxt > 0x7FFF_FFFF ? 0x7FFF_FFFF : nxt

fn __as_array_checked(v) (i64) i64
  Tungsten.alwaysinline!
  if !__wv_is_array?(v)
    w_raise_cstr_msg("TypeError: expected Array")
  __wv_arr_ptr(v)

# ---- Packed Element Load/Store (Decoded WValue & Raw Scalar) ----

fn __slots_load_decoded(slots, abs_idx, ebits) (i64, i64, i64) i64
  Tungsten.inline!
  if ebits == 65
    return ptr_load_u64(slots, abs_idx << 3) ## i64
  if ebits == 66
    return w_int(ptr_load_u64(slots, abs_idx << 3) ## i64)
  if ebits == 64
    return w_u64(ptr_load_u64(slots, abs_idx << 3))
  if ebits == -64
    return w_float(raw_load_f64(slots, abs_idx << 3))
  if ebits == 33
    return __wv_box_int(raw_load_i32(slots, abs_idx << 2))
  if ebits == 32
    return __wv_box_int(raw_load_u32(slots, abs_idx << 2) ## i64)
  if ebits == -32
    return w_float(raw_load_f32(slots, abs_idx << 2) ## f64)
  if ebits == 8
    return __wv_box_int(raw_load_u8(slots, abs_idx) ## i64)
  if ebits == 108
    return __wv_box_int(raw_load_i8(slots, abs_idx))
  if ebits == 16
    return __wv_box_int(raw_load_u16(slots, abs_idx << 1) ## i64)
  if ebits == 116
    return __wv_box_int(raw_load_i16(slots, abs_idx << 1))
  if ebits == -16
    return w_float(__ll_f16_to_f64(raw_load_u16(slots, abs_idx << 1) ## i64))
  if ebits == -116
    return w_float(__bf16_to_f64(raw_load_u16(slots, abs_idx << 1) ## i64))
  if ebits == -108 || ebits == -109
    return w_float(raw_bits_to_f64(__f8_decode_bits(raw_load_u8(slots, abs_idx) ## i64, ebits == -108 ? 1 : 0)))
  if ebits == 1
    b = raw_load_u8(slots, abs_idx >> 3)
    return ((b >> ((abs_idx & 7) ## u64)) & 1) != 0 ? 2 : 1
  if ebits == 4 || ebits == -4
    b = raw_load_u8(slots, abs_idx >> 1) ## i64
    nib = (abs_idx & 1) != 0 ? ((b >> 4) & 15) : (b & 15)
    if ebits == -4 && (nib & 8) != 0
      nib -= 16
    return __wv_box_int(nib)
  0

fn __slots_load_raw_i64(slots, abs_idx, ebits) (i64, i64, i64) i64
  Tungsten.inline!
  if ebits == 66 || ebits == 64 || ebits == 65
    return ptr_load_u64(slots, abs_idx << 3) ## i64
  if ebits == 33
    return raw_load_i32(slots, abs_idx << 2)
  if ebits == 32
    return raw_load_u32(slots, abs_idx << 2) ## i64
  if ebits == 8
    return raw_load_u8(slots, abs_idx) ## i64
  if ebits == 108
    return raw_load_i8(slots, abs_idx)
  if ebits == 16
    return raw_load_u16(slots, abs_idx << 1) ## i64
  if ebits == 116
    return raw_load_i16(slots, abs_idx << 1)
  if ebits == 1
    return ((raw_load_u8(slots, abs_idx >> 3) >> ((abs_idx & 7) ## u64)) & 1) ## i64
  if ebits == 4 || ebits == -4
    b = raw_load_u8(slots, abs_idx >> 1) ## i64
    nib = (abs_idx & 1) != 0 ? ((b >> 4) & 15) : (b & 15)
    return (ebits == -4 && (nib & 8) != 0) ? (nib - 16) : nib
  w_to_i64(__slots_load_decoded(slots, abs_idx, ebits))

fn __slots_load_f64(slots, abs_idx, ebits) (i64, i64, i64) f64
  Tungsten.inline!
  if ebits == -64
    return raw_load_f64(slots, abs_idx << 3)
  if ebits == -32
    return raw_load_f32(slots, abs_idx << 2) ## f64
  if ebits == -16
    return __ll_f16_to_f64(raw_load_u16(slots, abs_idx << 1) ## i64)
  if ebits == -116
    return __bf16_to_f64(raw_load_u16(slots, abs_idx << 1) ## i64)
  if ebits == -108 || ebits == -109
    return raw_bits_to_f64(__f8_decode_bits(raw_load_u8(slots, abs_idx) ## i64, ebits == -108 ? 1 : 0))
  if ebits == 65
    return w_num_to_f64(ptr_load_u64(slots, abs_idx << 3) ## i64)
  if ebits == 64
    return (ptr_load_u64(slots, abs_idx << 3) ## u64) ## f64
  __slots_load_raw_i64(slots, abs_idx, ebits) ## f64

fn __slots_store_raw(slots, abs_idx, ebits, raw_v) (i64, i64, i64, i64) i64
  Tungsten.inline!
  if ebits == 66 || ebits == 64 || ebits == 65
    ptr_store_u64(slots, abs_idx << 3, raw_v ## u64)
    return 0
  if ebits == 33 || ebits == 32
    raw_store_u32(slots, abs_idx << 2, raw_v ## u32)
    return 0
  if ebits == 8 || ebits == 108 || ebits == -108 || ebits == -109
    raw_store_u8(slots, abs_idx, raw_v ## u8)
    return 0
  if ebits == 16 || ebits == 116 || ebits == -16 || ebits == -116
    raw_store_u16(slots, abs_idx << 1, raw_v ## u16)
    return 0
  if ebits == -64
    ptr_store_u64(slots, abs_idx << 3, raw_v ## u64)
    return 0
  if ebits == -32
    raw_store_u32(slots, abs_idx << 2, raw_v ## u32)
    return 0
  if ebits == 1
    bi = abs_idx >> 3
    sh = (abs_idx & 7) ## u64
    cur = raw_load_u8(slots, bi) ## u64
    nb = raw_v != 0 ? (cur | ((1 ## u64) << sh)) : (cur & (((1 ## u64) << sh) ^ 0xFF))
    raw_store_u8(slots, bi, nb ## u8)
    return 0
  if ebits == 4 || ebits == -4
    bi = abs_idx >> 1
    cur = raw_load_u8(slots, bi) ## u64
    nib = (raw_v ## u64) & 15
    nb = (abs_idx & 1) != 0 ? ((cur & 0x0F) | (nib << 4)) : ((cur & 0xF0) | nib)
    raw_store_u8(slots, bi, nb ## u8)
    return 0
  0

fn __slots_store_f64(slots, abs_idx, ebits, d) (i64, i64, i64, f64) i64
  Tungsten.inline!
  if ebits == -64
    raw_store_f64(slots, abs_idx << 3, d)
  elsif ebits == -32
    raw_store_f32(slots, abs_idx << 2, d ## f32)
  elsif ebits == -16
    raw_store_u16(slots, abs_idx << 1, __ll_f64_to_f16(d) ## u16)
  elsif ebits == -116
    raw_store_u16(slots, abs_idx << 1, __f64_to_bf16(d) ## u16)
  elsif ebits == -108 || ebits == -109
    raw_store_u8(slots, abs_idx, __f8_encode_bits(raw_f64_to_bits(d), ebits == -108 ? 1 : 0) ## u8)
  0

fn __slots_store_wv(slots, abs_idx, ebits, val) (i64, i64, i64, i64) i64
  Tungsten.inline!
  if ebits == 65
    ptr_store_u64(slots, abs_idx << 3, val ## u64)
    return val
  if __ebits_is_float?(ebits)
    __slots_store_f64(slots, abs_idx, ebits, w_num_to_f64(val))
    return val
  if ebits == 1
    __slots_store_raw(slots, abs_idx, 1, (val != 0 && val != 1) ? 1 : 0)
    return val
  if ebits == 64 && __wv_is_bigint?(val)
    bp = val & 0x0000_FFFF_FFFF_FFFE
    ptr_store_u64(slots, abs_idx << 3, ptr_load_u64(bp + 16, 0))
    return val
  iv = __wv_is_int?(val) ? __wv_as_int(val) : w_expect_i64(val)
  __slots_store_raw(slots, abs_idx, ebits, iv)
  val

fn w_rt_array_slot_load_decoded(arr_ptr, idx) (i64, i64) i64
  Tungsten.export!("w_rt_array_slot_load_decoded", "i64(ptr,i64)")
  am = WArrayMetaView.at(arr_ptr)
  __slots_load_decoded(am$slots ## i64, (am$start ## i64) + idx, am$ebits ## i64)

fn w_rt_array_release_slots(slots, start, size, ebits) (i64, i64, i64, i64) i64
  Tungsten.export!("w_rt_array_release_slots", "void(ptr,i64,i64,i8)")
  0

# ---- Parent -> View Tracking Table (Thread-Safe + GC-Integrated) ----

fn __arr_call_mark_fn(cb, val, ctx) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %cb to ptr
      %cp = inttoptr i64 %ctx to ptr
      call void %fp(i64 %val, ptr %cp)
      ret i64 0
  IR

fn __view_bucket(v) (i64) i64
  Tungsten.alwaysinline!
  (v >> 4) & 63

fn __view_find_locked(st_addr, parent) (i64, i64) i64
  st = WArraysStateView.at(st_addr)
  cur = st$view_buckets[__view_bucket(parent)] ## i64
  while cur != 0
    nd = WViewNodeView.at(cur)
    if (nd$parent ## i64) == parent
      return cur
    cur = nd$next_ptr ## i64
  0

fn __view_find_or_create_locked(st_addr, parent) (i64, i64) i64
  nd_addr = __view_find_locked(st_addr, parent)
  if nd_addr != 0
    return nd_addr
  st = WArraysStateView.at(st_addr)
  b = __view_bucket(parent)
  nd_addr = calloc(1, 32) ## i64
  if nd_addr == 0
    return 0
  nd = WViewNodeView.at(nd_addr)
  nd$parent = parent ## u64
  nd$cap = 4
  nd$entries = calloc(4, 16) ## u64
  nd$next_ptr = st$view_buckets[b]
  st$view_buckets[b] = nd_addr ## u64
  nd_addr

fn __view_find_root_locked(st_addr, maybe_view) (i64, i64) i64
  st = WArraysStateView.at(st_addr)
  b = 0 ## i64
  while b < 64
    cur = st$view_buckets[b] ## i64
    while cur != 0
      nd = WViewNodeView.at(cur)
      cnt = nd$count ## i64
      ents = nd$entries ## i64
      i = 0 ## i64
      while i < cnt
        if (WViewEntryView.at(ents + (i << 4))$view_wv ## i64) == maybe_view
          return nd$parent ## i64
        i += 1
      cur = nd$next_ptr ## i64
    b += 1
  0

fn __view_unregister(view) (i64) i64
  st_addr = __arr_state()
  if (raw_atomic_load_u64(st_addr + 512) ## i64) == 0
    return 0
  pthread_mutex_lock(st_addr + 688)
  st = WArraysStateView.at(st_addr)
  b = 0 ## i64
  while b < 64
    cur = st$view_buckets[b] ## i64
    while cur != 0
      nd = WViewNodeView.at(cur)
      cnt = nd$count ## i64
      ents = nd$entries ## i64
      i = 0 ## i64
      while i < cnt
        if (WViewEntryView.at(ents + (i << 4))$view_wv ## i64) == view
          last_i = cnt - 1
          if i != last_i
            dst = WViewEntryView.at(ents + (i << 4))
            src = WViewEntryView.at(ents + (last_i << 4))
            dst$view_wv = src$view_wv
            dst$elem_offset = src$elem_offset
          nd$count = last_i ## i32
          pthread_mutex_unlock(st_addr + 688)
          return 1
        i += 1
      cur = nd$next_ptr ## i64
    b += 1
  pthread_mutex_unlock(st_addr + 688)
  0

fn w_rt_array_has_views(parent) (i64) i64
  Tungsten.export!("w_rt_array_has_views", "i32")
  st_addr = __arr_state()
  if (raw_atomic_load_u64(st_addr + 512) ## i64) == 0
    return 0
  pthread_mutex_lock(st_addr + 688)
  nd_addr = __view_find_locked(st_addr, parent)
  res = (nd_addr != 0 && (WViewNodeView.at(nd_addr)$count ## i64) > 0) ? 1 : 0
  pthread_mutex_unlock(st_addr + 688)
  res

# Return the first unoccupied entry. The caller publishes count only
# after filling the reserved range under the same lock.
fn __view_reserve_locked(node, extra) (i64, i64) i64
  if node == 0
    return 0
  nd = WViewNodeView.at(node)
  cnt = nd$count ## i64
  cap = nd$cap ## i64
  need = cnt + extra
  if need > 0x7FFF_FFFF
    return 0
  if need > cap
    ncap = cap > 0 ? (cap << 1) : 4
    if ncap < need || ncap > 0x7FFF_FFFF
      ncap = need
    nents = realloc(nd$entries ## i64, ncap << 4) ## i64
    if nents == 0
      return 0
    nd$entries = nents ## u64
    nd$cap = ncap ## i32
  (nd$entries ## i64) + (cnt << 4)

# On entry to a function that relies on two of its array parameters being
# separate arrays (compiler/lib/array_params.w): raise when their elements
# share memory. A slice or a view shares the memory of its original.
fn w_array_params_check(a, b, function, a_name, b_name) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_array_params_check")
  if !__wv_is_array?(a) || !__wv_is_array?(b)
    return 0
  am = WArrayMetaView.at(__wv_arr_ptr(a))
  bm = WArrayMetaView.at(__wv_arr_ptr(b))
  if (am$size ## i64) == 0 || (bm$size ## i64) == 0
    return 0
  # In bits, since elements can be smaller than a byte.
  abits = __ebits_storage_bits(am$ebits ## i64) ## i64
  bbits = __ebits_storage_bits(bm$ebits ## i64) ## i64
  distance = ((bm$slots ## i64) - (am$slots ## i64)) * 8 + (bm$start ## i64) * bbits - (am$start ## i64) * abits ## i64
  if distance >= (am$size ## i64) * abits || -distance >= (bm$size ## i64) * bbits
    return 0
  __array_params_overlap(function, a_name, b_name)

fn __array_params_overlap(function, a_name, b_name) (i64, i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  text = w_str_concat(wvalue_bits("'"), function) ## i64
  text = w_str_concat(text, wvalue_bits("' takes separate arrays, but '"))
  text = w_str_concat(w_str_concat(text, a_name), wvalue_bits("' and '"))
  text = w_str_concat(w_str_concat(text, b_name), wvalue_bits("' share memory"))
  w_raise_error_value(wvalue_bits("ArgumentError"), text)

fn w_register_view(parent_in, view) (i64, i64) i64
  Tungsten.export!("w_register_view", "void")
  if !__wv_is_array?(parent_in) || !__wv_is_array?(view)
    return 0
  st_addr = __arr_state()
  pthread_mutex_lock(st_addr + 688)
  raw_atomic_store_u64(st_addr + 512, 1 ## u64)
  parent = parent_in
  pa0 = WArrayMetaView.at(__wv_arr_ptr(parent))
  if (pa0$flags & 4) != 0
    root = __view_find_root_locked(st_addr, parent)
    if root != 0
      parent = root
  nd_addr = __view_find_or_create_locked(st_addr, parent)
  entry = __view_reserve_locked(nd_addr, 1)
  if entry != 0
    nd = WViewNodeView.at(nd_addr)
    cnt = nd$count ## i64
    byte_diff = 0 ## i64
    if __wv_is_array?(parent)
      pa = WArrayMetaView.at(__wv_arr_ptr(parent))
      va = WArrayMetaView.at(__wv_arr_ptr(view))
      byte_diff = (va$slots ## i64) - (pa$slots ## i64)
    ev = WViewEntryView.at(entry)
    ev$view_wv = view ## u64
    ev$elem_offset = byte_diff
    nd$count = (cnt + 1) ## i32
  pthread_mutex_unlock(st_addr + 688)
  0

fn w_rt_register_string_view(str_wv, view_wv) (i64, i64) i64
  Tungsten.export!("w_rt_register_string_view", "void")
  if !__wv_is_string?(str_wv) || (((str_wv >> 1) & 7) != 7) || !__wv_is_array?(view_wv)
    return 0
  st_addr = __arr_state()
  pthread_mutex_lock(st_addr + 688)
  raw_atomic_store_u64(st_addr + 512, 1 ## u64)
  nd_addr = __view_find_or_create_locked(st_addr, str_wv)
  if nd_addr != 0
    nd = WViewNodeView.at(nd_addr)
    cnt = nd$count ## i64
    cap = nd$cap ## i64
    if cnt >= cap
      ncap = cap > 0 ? (cap << 1) : 4
      nents = realloc(nd$entries ## i64, ncap << 4) ## i64
      if nents == 0
        pthread_mutex_unlock(st_addr + 688)
        return 0
      nd$entries = nents ## u64
      nd$cap = ncap ## i32
    ev = WViewEntryView.at((nd$entries ## i64) + (cnt << 4))
    ev$view_wv = view_wv ## u64
    ev$elem_offset = 0
    nd$count = (cnt + 1) ## i32
  pthread_mutex_unlock(st_addr + 688)
  0

fn w_views_after_realloc(parent, old_slots, new_slots) (i64, i64, i64) i64
  Tungsten.export!("w_views_after_realloc", "void(i64,ptr,ptr)")
  st_addr = __arr_state()
  if (raw_atomic_load_u64(st_addr + 512) ## i64) == 0
    return 0
  pthread_mutex_lock(st_addr + 688)
  nd_addr = __view_find_locked(st_addr, parent)
  if nd_addr != 0
    nd = WViewNodeView.at(nd_addr)
    cnt = nd$count ## i64
    ents = nd$entries ## i64
    i = 0 ## i64
    while i < cnt
      ev = WViewEntryView.at(ents + (i << 4))
      vw = ev$view_wv ## i64
      if __wv_is_array?(vw)
        va = WArrayMetaView.at(__wv_arr_ptr(vw))
        if (va$flags & 4) != 0
          va$slots = (new_slots + ev$elem_offset) ## u64
      i += 1
  pthread_mutex_unlock(st_addr + 688)
  0

fn w_rt_gc_propagate_views(mark_fn, ctx) (i64, i64) i64
  Tungsten.export!("w_rt_gc_propagate_views", "i32(ptr,ptr)")
  st_addr = ptr_load_u64(__ll_arrays_state_slot()) ## i64
  if st_addr == 0 || (raw_atomic_load_u64(st_addr + 512) ## i64) == 0
    return 0
  added = 0 ## i64
  pthread_mutex_lock(st_addr + 688)
  st = WArraysStateView.at(st_addr)
  b = 0 ## i64
  while b < 64
    cur = st$view_buckets[b] ## i64
    while cur != 0
      nd = WViewNodeView.at(cur)
      par = nd$parent ## i64
      if w_gc_is_live_marked(par) == 0
        cnt = nd$count ## i64
        ents = nd$entries ## i64
        i = 0 ## i64
        while i < cnt
          vw = WViewEntryView.at(ents + (i << 4))$view_wv ## i64
          if w_gc_is_live_marked(vw) != 0
            __arr_call_mark_fn(mark_fn, par, ctx)
            added = 1
            break
          i += 1
      cur = nd$next_ptr ## i64
    b += 1
  pthread_mutex_unlock(st_addr + 688)
  added

fn w_rt_gc_prune_views() i64
  Tungsten.export!("w_rt_gc_prune_views", "void")
  st_addr = ptr_load_u64(__ll_arrays_state_slot()) ## i64
  if st_addr == 0 || (raw_atomic_load_u64(st_addr + 512) ## i64) == 0
    return 0
  pthread_mutex_lock(st_addr + 688)
  st = WArraysStateView.at(st_addr)
  b = 0 ## i64
  while b < 64
    prev = 0 ## i64
    cur = st$view_buckets[b] ## i64
    while cur != 0
      nd = WViewNodeView.at(cur)
      nxt = nd$next_ptr ## i64
      cnt = nd$count ## i64
      ents = nd$entries ## i64
      w = 0 ## i64
      i = 0 ## i64
      while i < cnt
        ev = WViewEntryView.at(ents + (i << 4))
        vw = ev$view_wv ## i64
        if w_gc_is_live_marked(vw) != 0
          if w != i
            dst = WViewEntryView.at(ents + (w << 4))
            dst$view_wv = ev$view_wv
            dst$elem_offset = ev$elem_offset
          w += 1
        i += 1
      nd$count = w ## i32
      if w == 0 && w_gc_is_live_marked(nd$parent ## i64) == 0
        if prev == 0
          st$view_buckets[b] = nxt ## u64
        else
          WViewNodeView.at(prev)$next_ptr = nxt ## u64
        if ents != 0
          free(ents)
        free(cur)
      else
        prev = cur
      cur = nxt
    b += 1
  pthread_mutex_unlock(st_addr + 688)
  0

# Boxed external arrays with bit 4 set have space for an owner pointer
# after the 24-byte WArray header. Only allocate the count on first share.
# The low nibble belongs to JS. Bit 7 excludes escaped mutable pointers.
fn __arr_cow_word(ap) (i64) i64
  Tungsten.alwaysinline!
  ptr_load_u64(ap, 24) ## i64

# Low 32 bits are owners. The upper two 16-bit fields count attempts
# and write detachments. Only writes contribute to the policy, never GC.
# Do not drop a writer's reference until it has finished reading the slots.
fn __arr_release_backing(ap, written) (i64, bool) i64
  Tungsten.inline!
  slots = WArrayMetaView.at(ap)$slots ## i64
  delta = written ? 0x0000_FFFF_FFFF_FFFF : -1
  word = __arr_cow_word(ap)
  old = raw_atomic_fetch_add_u64(word, delta ## u64)
  if (old & 0xFFFF_FFFF) == 1
    owner = __gc_array_owner(ap)
    __gc_buffer_free(owner, word)
    __gc_buffer_free(owner, slots)
  0

fn w_rt_array_release_shared(ap) (i64) i64
  Tungsten.export!("w_rt_array_release_shared")
  __arr_release_backing(ap, false)

fn __arr_cow_detach(ap) (i64) i64
  Tungsten.noinline!
  am = WArrayMetaView.at(ap)
  word = __arr_cow_word(ap)
  if (raw_atomic_load_u64(word) & 0xFFFF_FFFF) == 1
    __gc_buffer_free(__gc_array_owner(ap), word)
  else
    cap = am$cap ## i64
    start = am$start ## i64
    n = am$size ## i64
    data = __gc_buffer_alloc(__gc_array_owner(ap), cap << 3, false)
    if n > 0
      memcpy(data, (am$slots ## i64) + (start << 3), n << 3)
    __arr_release_backing(ap, true)
    am$slots = data ## u64
    am$start = 0
  ptr_store_u64(ap, 24, 0 ## u64)
  am$flags = ((am$flags & 160) | 2) ## u8
  0

fn __arr_writable(ap) (i64) i64
  Tungsten.alwaysinline!
  if (raw_load_u8(ap, 0) & 68) == 68
    __arr_cow_detach(ap)
  ap

# A mutable pointer can outlive the call exposing it. Set the escape
# bit on boxed arrays to keep subsequent duplicates eager.
fn w_array_expose(arr) (i64) i64
  Tungsten.export!("w_array_expose")
  am = WArrayMetaView.at(__arr_writable(__as_array_checked(arr)))
  if am$ebits == 65
    am$encoding_id = am$encoding_id | 128
    # A pointer obtained from a slice can outlive its view registration.
    if (am$flags & 4) != 0
      st = __arr_state()
      pthread_mutex_lock(st + 688)
      root = __view_find_root_locked(st, arr)
      if root != 0 && __wv_is_array?(root)
        owner = WArrayMetaView.at(__wv_arr_ptr(root))
        owner$encoding_id = owner$encoding_id | 128
      pthread_mutex_unlock(st + 688)
  arr

# An older compiler without guarded stores calls this eager entry.
# Boxed values can be copied directly. The range copier handles unpacking
# typed values into a normal, mutable array.
fn w_array_dup(arr) (i64) i64
  Tungsten.export!("w_array_dup")
  src = WArrayMetaView.at(__as_array_checked(arr))
  n = src$size ## i64
  if n == 0
    return w_array_new_empty()
  if src$ebits != 65
    return w_array_copy_range(arr, __wv_box_int(0), __wv_box_int(n), 2)
  result = w_array_new_inline_uninit_sized(65, n)
  memcpy(__wv_arr_ptr(result) + 24, (src$slots ## i64) + ((src$start ## i64) << 3), n << 3)
  result

# For moderate buffers sample eight shared copies per backing. Six or
# more write detachments trigger up to 24 eager copies before resampling.
# Larger arrays benefit from sharing even on the write-heavy benchmark.
fn __arr_try_share(word, n) (i64, i64) bool
  Tungsten.inline!
  if n > 512
    raw_atomic_fetch_add_u64(word, 1 ## u64)
    return true
  state = raw_atomic_load_u64(word)
  attempts = (state >> 32) & 0xFFFF
  if attempts >= 8
    if attempts < 32 && (state >> 48) >= 6
      raw_atomic_fetch_add_u64(word, 0x1_0000_0000 ## u64)
      return false
    # A racing collector or another owner may have changed the count.
    # Losing this reset only delays sampling until the next duplication.
    raw_atomic_cas_u64(word, state, state & 0xFFFF_FFFF)
  raw_atomic_fetch_add_u64(word, 0x1_0000_0001 ## u64)
  true

fn w_array_dup_cow(arr) (i64) i64
  Tungsten.export!("w_array_dup_cow")
  ap = __as_array_checked(arr)
  src = WArrayMetaView.at(ap)
  n = src$size ## i64
  if n < 256 || src$ebits != 65 || src$start != 0
    return w_array_dup(arr)
  # The last owner may be a copy made after a late GC.enable. All
  # owners, the reference count and the backing inherit the same domain.
  owner = __gc_array_owner(ap)
  flags = src$flags ## i64
  layout = flags & 95
  slots = src$slots ## i64
  word = 0 ## i64
  if layout == 68
    word = __arr_cow_word(ap)
    if !__arr_try_share(word, n)
      return w_array_dup(arr)
  elsif layout == 2 && src$encoding_id == 16
    # Only the transition from private to shared must be serialized
    # with registration of write-through views.
    st = __arr_state()
    pthread_mutex_lock(st + 688)
    views = __view_find_locked(st, arr)
    if views != 0 && WViewNodeView.at(views)$count > 0
      pthread_mutex_unlock(st + 688)
      return w_array_dup(arr)
    if (src$flags & 68) == 68
      word = __arr_cow_word(ap)
      raw_atomic_fetch_add_u64(word, 0x1_0000_0001 ## u64)
    else
      word = __gc_buffer_alloc(owner, 8, false)
      raw_atomic_store_u64(word, 0x1_0000_0002 ## u64)
      ptr_store_u64(ap, 24, word ## u64)
      src$flags = ((flags & 160) | 68) ## u8
    pthread_mutex_unlock(st + 688)
  else
    return w_array_dup(arr)
  vp = __gc_buffer_alloc(owner, 32, false)
  copy = WArrayMetaView.at(vp)
  copy$flags = 68
  copy$ebits = 65
  copy$encoding_id = 16
  copy$gc_flags = owner != 0 ? 128 : 0
  copy$start = 0
  copy$size = n ## i32
  copy$cap = n ## i32
  copy$slots = slots ## u64
  ptr_store_u64(vp, 24, word ## u64)
  __rt_gc_notify(2, vp, 32)
  __box_arr_ptr(vp)

fn w_rt_array_park_free(v) (i64) i64
  Tungsten.export!("w_rt_array_park_free", "void")
  ap = __wv_arr_ptr(v)
  am = WArrayMetaView.at(ap)
  fl = am$flags ## i64
  if (am$gc_flags & 1) != 0 || (fl & 177) != 0
    return 0
  if (fl & 68) == 68
    w_rt_array_release_shared(ap)
    free(ap)
    return 0
  if w_rt_array_has_views(v) != 0
    return 0
  if (fl == 2 || fl == 66) && (am$cap ## i64) <= 1048576
    tls = WArraysTlsView.at(__arr_tls())
    pc = tls$park_cnt ## i64
    if pc < 4
      tls$park_arr[pc] = v ## u64
      tls$park_cnt = (pc + 1) ## i32
      return 0
  if (fl & 8) != 0 && am$slots != 0
    aligned_b = (__array_byte_size(am$ebits ## i64, am$cap ## i64) + 16383) & -16384
    munmap(am$slots ## i64, aligned_b)
  elsif (fl & 64) == 0 && (fl & 2) != 0 && am$slots != 0 && (am$slots ## i64) != (ap + 24)
    free(am$slots ## i64)
  free(ap)
  0

# ---- WArray Constructors, Pools, & Reuse ----

fn __arr_try_park_reuse(ebits, alloc_c, bytes, zero_init, init_size) (i64, i64, i64, bool, i64) i64
  Tungsten.noinline!
  tls_p = ptr_load_u64(__ll_arrays_tls_slot()) ## i64
  if tls_p == 0
    return 0
  tls = WArraysTlsView.at(tls_p)
  pc = tls$park_cnt ## i64
  pi = pc - 1
  while pi >= 0
    pv = tls$park_arr[pi] ## i64
    pam = WArrayMetaView.at(__wv_arr_ptr(pv))
    pcap = pam$cap ## i64
    if (pam$ebits ## i64) == ebits && pcap >= alloc_c && pcap <= (alloc_c << 1)
      last_i = pc - 1
      if pi != last_i
        tls$park_arr[pi] = tls$park_arr[last_i]
      tls$park_cnt = last_i ## i32
      if zero_init
        memset(pam$slots ## i64, 0, bytes)
      pam$flags = (pam$flags & 64) | 2
      pam$encoding_id = ebits == 65 ? (pam$encoding_id & 16) : 0
      pam$gc_flags = 0
      pam$start = 0
      pam$size = init_size ## i32
      return pv
    pi -= 1
  0

fn __arr_alloc_impl(ebits, cap, zero_init, init_size) (i64, i64, bool, i64) i64
  Tungsten.inline!
  if !__ebits_valid?(ebits)
    w_raise_cstr_msg("ArgumentError: invalid typed array element bits")
  c = cap < 0 ? 0 : cap
  if c > 0x7FFF_FFFF
    w_raise_cstr_msg("RuntimeError: typed array capacity exceeds INT32_MAX — use BigArray")
  alloc_c = c > 0 ? c : 4
  bytes = __array_byte_size(ebits, alloc_c)
  if bytes <= 0
    bytes = 8 ## i64
  if __rt_gc_track_active() == 0
    reused = __arr_try_park_reuse(ebits, alloc_c, bytes, zero_init, init_size)
    if reused != 0
      return reused
  owner = __gc_new_array_owner(ebits)
  if bytes <= 128
    ap = __gc_buffer_alloc(owner, 24 + bytes, zero_init)
    am = WArrayMetaView.at(ap)
    am$flags = 66
    am$ebits = ebits ## i8
    am$encoding_id = 0
    am$gc_flags = owner != 0 ? 128 : 0
    am$start = 0
    am$size = init_size ## i32
    am$cap = alloc_c ## i32
    am$slots = (ap + 24) ## u64
    __rt_gc_notify(2, ap, 24 + bytes)
    return __box_arr_ptr(ap)
  extra = ebits == 65 ? 8 : 0
  ap = __gc_buffer_alloc(owner, 24 + extra, false)
  slots = __gc_buffer_alloc(owner, bytes, zero_init)
  am = WArrayMetaView.at(ap)
  am$flags = 2
  am$ebits = ebits ## i8
  am$encoding_id = ebits == 65 ? 16 : 0
  am$gc_flags = owner != 0 ? 128 : 0
  am$start = 0
  am$size = init_size ## i32
  am$cap = alloc_c ## i32
  am$slots = slots ## u64
  __rt_gc_notify(2, ap, 24 + extra + bytes)
  __box_arr_ptr(ap)

fn w_array_new(element_bits, cap) (i64, i64) i64
  Tungsten.export!("w_array_new")
  __arr_alloc_impl(element_bits, cap, true, 0)

fn w_array_new_empty() i64
  Tungsten.export!("w_array_new_empty")
  __arr_alloc_impl(65, 8, false, 0)

fn w_array_new_uninit(element_bits, cap) (i64, i64) i64
  Tungsten.export!("w_array_new_uninit")
  __arr_alloc_impl(element_bits, cap, false, 0)

fn __arr_alloc_uninit_sized_slow(element_bits, n) (i64, i64) i64
  Tungsten.export!("__arr_alloc_uninit_sized_slow")
  Tungsten.noinline!
  sz = n < 0 ? 0 : n
  __arr_alloc_impl(element_bits, sz, false, sz)

fn w_array_new_uninit_sized(element_bits, n) (i64, i64) i64
  Tungsten.export!("w_array_new_uninit_sized")
  Tungsten.inline!
  if element_bits == 65
    if ((n - 1) ## u64) < 16
      res = ccall_nobox("w_gc_alloc_fresh_wval_array", n)
      if res != 0
        return res
  __arr_alloc_uninit_sized_slow(element_bits, n)

fn w_array_zeros(element_bits, length) (i64, i64) i64
  Tungsten.export!("w_array_zeros")
  sz = length < 0 ? 0 : length
  __arr_alloc_impl(element_bits, sz, true, sz)

fn w_array_new_inline(element_bits, n) (i64, i64) i64
  Tungsten.export!("w_array_new_inline")
  sz = n < 0 ? 0 : n
  if sz > 0x7FFF_FFFF
    w_raise_cstr_msg("RuntimeError: array size exceeds INT32_MAX")
  cap = sz > 0 ? sz : 8
  bytes = __array_byte_size(element_bits, cap)
  owner = __gc_new_array_owner(element_bits)
  ap = __gc_buffer_alloc(owner, 24 + bytes, true)
  am = WArrayMetaView.at(ap)
  am$flags = 66
  am$ebits = element_bits ## i8
  am$gc_flags = owner != 0 ? 128 : 0
  am$size = sz ## i32
  am$cap = cap ## i32
  am$slots = (ap + 24) ## u64
  __rt_gc_notify(2, ap, 24 + bytes)
  __box_arr_ptr(ap)

fn w_array_new_inline_uninit_sized(element_bits, n) (i64, i64) i64
  Tungsten.export!("w_array_new_inline_uninit_sized")
  sz = n < 0 ? 0 : n
  if sz > 0x7FFF_FFFF
    w_raise_cstr_msg("RuntimeError: array size exceeds INT32_MAX")
  bytes = __array_byte_size(element_bits, sz)
  owner = __gc_new_array_owner(element_bits)
  ap = __gc_buffer_alloc(owner, 24 + bytes, false)
  am = WArrayMetaView.at(ap)
  am$flags = 66
  am$ebits = element_bits ## i8
  am$encoding_id = 0
  am$gc_flags = owner != 0 ? 128 : 0
  am$start = 0
  am$size = sz ## i32
  am$cap = sz ## i32
  am$slots = (ap + 24) ## u64
  __rt_gc_notify(2, ap, 24 + bytes)
  __box_arr_ptr(ap)

fn w_array_new_aligned(element_bits_v, size_v) (i64, i64) i64
  Tungsten.export!("w_array_new_aligned")
  eb = __wv_is_int?(element_bits_v) ? __wv_as_int(element_bits_v) : element_bits_v
  sz = __wv_is_int?(size_v) ? __wv_as_int(size_v) : size_v
  if sz <= 0 || sz > 0x7FFF_FFFF
    w_raise_cstr_msg("ArgumentError: invalid aligned array size")
  bytes = __array_byte_size(eb, sz)
  if bytes <= 0
    w_raise_cstr_msg("ArgumentError: aligned typed array: zero-byte allocation")
  aligned_b = (bytes + 16383) & -16384
  slots = __slab_mmap_anon_rw(aligned_b)
  if slots == -1 || slots == 0
    w_raise_cstr_msg("RuntimeError: aligned typed array: mmap failed")
  ap = calloc(1, 24) ## i64
  am = WArrayMetaView.at(ap)
  am$flags = 10
  am$ebits = eb ## i8
  am$encoding_id = 0
  am$gc_flags = 0
  am$start = 0
  am$size = sz ## i32
  am$cap = sz ## i32
  am$slots = slots ## u64
  __rt_gc_notify(2, ap, 24 + aligned_b)
  __box_arr_ptr(ap)

fn __bits_to_pool_bucket(eb) (i64) i64
  Tungsten.alwaysinline!
  if eb == 4
    return 0
  if eb == 8
    return 1
  if eb == 16
    return 2
  if eb == 32
    return 3
  if eb == 64
    return 4
  if eb == 65
    return 5
  if eb == -64
    return 6
  if eb == 33
    return 7
  if eb == 66
    return 8
  -1

fn w_array_recycle_or_new_empty() i64
  Tungsten.export!("w_array_recycle_or_new_empty")
  tls = WArraysTlsView.at(__arr_tls())
  cnt = tls$poly_pool_cnt ## i64
  if cnt > 0
    idx = cnt - 1
    tls$poly_pool_cnt = idx ## i32
    v = tls$poly_pool[idx] ## i64
    am = WArrayMetaView.at(__wv_arr_ptr(v))
    am$flags = am$flags & 254
    am$start = 0
    am$size = 0
    return v
  w_array_new_empty()

fn w_array_recycle_public(v) (i64) i64
  Tungsten.export!("w_array_recycle_public", "void")
  if !__wv_is_array?(v)
    return 0
  am = WArrayMetaView.at(__wv_arr_ptr(v))
  if (am$flags & 229) != 0 || am$ebits != 65
    return 0
  tls = WArraysTlsView.at(__arr_tls())
  cnt = tls$poly_pool_cnt ## i64
  if cnt < 64
    am$flags = am$flags | 1
    tls$poly_pool[cnt] = v ## u64
    tls$poly_pool_cnt = (cnt + 1) ## i32
  0

fn w_array_recycle_or_new(element_bits, cap) (i64, i64) i64
  Tungsten.export!("w_array_recycle_or_new")
  b = __bits_to_pool_bucket(element_bits)
  if b >= 0
    tls = WArraysTlsView.at(__arr_tls())
    cnt = tls$typed_pool_cnt[b] ## i64
    if cnt > 0
      idx = cnt - 1
      v = tls$typed_pool[b * 64 + idx] ## i64
      am = WArrayMetaView.at(__wv_arr_ptr(v))
      if (am$cap ## i64) >= cap
        tls$typed_pool_cnt[b] = idx ## i32
        am$flags = 2
        am$start = 0
        am$size = 0
        bytes = __array_byte_size(element_bits, cap)
        if bytes > 0
          memset(am$slots ## i64, 0, bytes)
        return v
  w_array_new(element_bits, cap)

fn w_array_recycle(v) (i64) i64
  Tungsten.export!("w_array_recycle", "void")
  if !__wv_is_array?(v)
    return 0
  am = WArrayMetaView.at(__wv_arr_ptr(v))
  if (am$flags & 229) != 0
    return 0
  b = __bits_to_pool_bucket(am$ebits ## i64)
  if b < 0
    return 0
  tls = WArraysTlsView.at(__arr_tls())
  cnt = tls$typed_pool_cnt[b] ## i64
  if cnt < 64
    am$flags = am$flags | 1
    tls$typed_pool[b * 64 + cnt] = v ## u64
    tls$typed_pool_cnt[b] = (cnt + 1) ## i32
  0

fn w_array_reuse_or_new_empty(slot_ptr) (i64) i64
  Tungsten.export!("w_array_reuse_or_new_empty", "i64(ptr)")
  v = ptr_load_u64(slot_ptr) ## i64
  if v != 0 && __wv_is_array?(v)
    am = WArrayMetaView.at(__wv_arr_ptr(v))
    if (am$flags & 36) == 0 && w_rt_array_has_views(v) == 0
      am$start = 0
      am$size = 0
      return v
  nv = w_array_new_empty()
  ptr_store_u64(slot_ptr, nv ## u64)
  w_gc_register_reuse_slot(slot_ptr)
  nv

fn w_array_reuse_or_new(slot_ptr, element_bits, cap) (i64, i64, i64) i64
  Tungsten.export!("w_array_reuse_or_new", "i64(ptr,i64,i64)")
  v = ptr_load_u64(slot_ptr) ## i64
  if v != 0 && __wv_is_array?(v)
    am = WArrayMetaView.at(__wv_arr_ptr(v))
    if (am$ebits ## i64) == element_bits && (am$flags & 100) == 0 && w_rt_array_has_views(v) == 0
      if (am$cap ## i64) < cap
        bytes = __array_byte_size(element_bits, cap)
        am$slots = __gc_buffer_resize(__gc_array_owner(__wv_arr_ptr(v)), am$slots ## i64, bytes > 0 ? bytes : 8) ## u64
        am$cap = cap ## i32
      am$start = 0
      am$size = 0
      bytes = __array_byte_size(element_bits, cap)
      if bytes > 0
        memset(am$slots ## i64, 0, bytes)
      return v
  nv = w_array_new(element_bits, cap)
  ptr_store_u64(slot_ptr, nv ## u64)
  w_gc_register_reuse_slot(slot_ptr)
  nv

fn __big_array_param_view(arr, site_v) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  bp = arr & -16
  bm = WBigArrayMetaView.at(bp)
  if bm$start < 0 || bm$size < 0 || bm$start > 2147483647 || bm$size > (2147483647 - bm$start)
    w_raise(w_str_concat(site_v, wvalue_bits(", but received a BigArray with more than INT32_MAX elements, which a typed-array parameter cannot view")))
  ap = calloc(1, 24) ## i64
  am = WArrayMetaView.at(ap)
  am$flags = 4 | (bm$flags & 32)
  am$ebits = bm$ebits
  am$start = bm$start ## i32
  am$size = bm$size ## i32
  am$cap = (bm$start + bm$size) ## i32
  am$slots = bm$slots
  __rt_gc_notify(2, ap, 24)
  __box_arr_ptr(ap)

fn __check_array_ebits_slow(arr, want_bits, want_poly, site_v) (i64, i64, i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  got_ebits = 0 ## i64
  if __wv_is_array?(arr)
    got_ebits = (WArrayMetaView.at(__wv_arr_ptr(arr))$ebits ## i64)
  elsif __wv_is_small_array?(arr)
    got_ebits = (((raw_load_u8(arr & -16, 0) ## i64) << 56) >> 56)
  elsif __wv_is_big_array?(arr)
    got_ebits = (WBigArrayMetaView.at(arr & -16)$ebits ## i64)
  else
    return arr
  got_poly = got_ebits == 65
  got_bits = __ebits_storage_bits(got_ebits)
  if got_poly == (want_poly != 0) && got_bits == want_bits
    if __wv_is_big_array?(arr)
      return __big_array_param_view(arr, site_v)
    return arr
  if got_poly
    tail = w_str_concat(wvalue_bits(", but received a polymorphic Array — w64 slots hold boxed WValues, not raw "), w_str_concat(w_int_to_s_fast(want_bits), wvalue_bits("-bit elements")))
    w_raise(w_str_concat(site_v, tail))
  elsif want_poly != 0
    tail = w_str_concat(wvalue_bits(", but received a typed array with "), w_str_concat(w_int_to_s_fast(got_bits), wvalue_bits("-bit elements")))
    w_raise(w_str_concat(site_v, tail))
  else
    tail = w_str_concat(wvalue_bits(", but received one with "), w_str_concat(w_int_to_s_fast(got_bits), wvalue_bits("-bit elements — typed array element type mismatch")))
    w_raise(w_str_concat(site_v, tail))
  arr

fn w_check_array_ebits(arr, want_bits, want_poly, site_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_check_array_ebits")
  Tungsten.inline!
  if __wv_is_array?(arr)
    eb = WArrayMetaView.at(__wv_arr_ptr(arr))$ebits ## i64
    if __ebits_valid?(eb) && __ebits_storage_bits(eb) == want_bits && (eb == 65) == (want_poly != 0)
      return arr
  __check_array_ebits_slow(arr, want_bits, want_poly, site_v)

# ---- Views, Slices, Reinterpret, Copy Range, & Raw Data Pointers ----

fn w_array_view_raw(data_ptr, element_bits, length) (i64, i64, i64) i64
  Tungsten.export!("w_array_view_raw")
  sz = length < 0 ? 0 : length
  ap = malloc(24) ## i64
  am = WArrayMetaView.at(ap)
  am$flags = 4
  am$ebits = element_bits ## i8
  am$encoding_id = 0
  am$gc_flags = 0
  am$start = 0
  am$size = sz ## i32
  am$cap = sz ## i32
  am$slots = data_ptr ## u64
  __rt_gc_notify(2, ap, 24)
  __box_arr_ptr(ap)

fn w_array_view(arr, lo_v, len_v) (i64, i64, i64) i64
  Tungsten.export!("w_array_view")
  ap = __as_array_checked(arr)
  am = WArrayMetaView.at(ap)
  sz = am$size ## i64
  lo = __wv_is_int?(lo_v) ? __wv_as_int(lo_v) : w_to_i64(lo_v)
  ln = __wv_is_int?(len_v) ? __wv_as_int(len_v) : w_to_i64(len_v)
  if lo < 0
    lo += sz
  if lo < 0 || ln < 0 || lo > sz
    return 0
  if lo + ln > sz
    ln = sz - lo
  __arr_writable(ap)
  eb = am$ebits ## i64
  sb = __ebits_storage_bits(eb)
  vp = malloc(24) ## i64
  vm = WArrayMetaView.at(vp)
  vm$flags = 4 | (am$flags & 32)
  vm$ebits = eb ## i8
  # This view has a 24-byte header even if the parent has a longer one.
  vm$encoding_id = eb == 65 ? (am$encoding_id & 239) : am$encoding_id
  vm$gc_flags = 0
  if sb >= 8
    bpe = sb >> 3
    vm$start = 0
    vm$size = ln ## i32
    vm$cap = ln ## i32
    vm$slots = ((am$slots ## i64) + ((am$start ## i64) + lo) * bpe) ## u64
  else
    vm$start = ((am$start ## i64) + lo) ## i32
    vm$size = ln ## i32
    vm$cap = ((am$start ## i64) + lo + ln) ## i32
    vm$slots = am$slots
  __rt_gc_notify(2, vp, 24)
  res = __box_arr_ptr(vp)
  w_register_view(arr, res)
  res

# Materialize full-length boxed views into reserved slots. All allocations
# (and possible GC safepoints) precede the single registry lock. The owner
# and destination stay live until publication. A strided destination lets
# a caller interleave independent sources without reordering its result.
fn w_array_fill_views(parent, dest, first, step, count) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_array_fill_views")
  if parent == dest || !__wv_is_array?(parent) || !__wv_is_array?(dest)
    return 0
  src = WArrayMetaView.at(__arr_writable(__wv_arr_ptr(parent)))
  out = WArrayMetaView.at(__wv_arr_ptr(dest))
  if src$ebits != 65 || out$ebits != 65 || (out$flags & 36) != 0
    return 0
  limit = out$size ## i64
  if first < 0 || first >= limit || step < 1 || step > 0x7FFF_FFFF || count < 1 || count > limit
    return 0
  if first + step * (count - 1) >= limit
    return 0
  n = src$size ## i64
  flags = 4 | (src$flags & 32)
  base = (src$slots ## i64) + ((src$start ## i64) << 3)
  slots = (out$slots ## i64) + (((out$start ## i64) + first) << 3)
  stride = step << 3
  i = 0 ## i64
  while i < count
    vp = malloc(24) ## i64
    view = WArrayMetaView.at(vp)
    view$flags = flags ## u8
    view$ebits = 65
    view$encoding_id = 0
    view$gc_flags = 0
    view$start = 0
    view$size = n ## i32
    view$cap = n ## i32
    view$slots = base ## u64
    __rt_gc_notify(2, vp, 24)
    ptr_store_u64(slots + i * stride, __box_arr_ptr(vp) ## u64)
    i += 1
  st_addr = __arr_state()
  pthread_mutex_lock(st_addr + 688)
  raw_atomic_store_u64(st_addr + 512, 1 ## u64)
  root = parent
  if (src$flags & 4) != 0
    found = __view_find_root_locked(st_addr, parent)
    if found != 0
      root = found
  node = __view_find_or_create_locked(st_addr, root)
  entries = __view_reserve_locked(node, count)
  if entries == 0
    pthread_mutex_unlock(st_addr + 688)
    w_raise_cstr_msg("RuntimeError: cannot register array views")
    return 0
  offset = 0 ## i64
  if __wv_is_array?(root)
    offset = base - (WArrayMetaView.at(__wv_arr_ptr(root))$slots ## i64)
  i = 0 ## i64
  while i < count
    ev = WViewEntryView.at(entries + (i << 4))
    ev$view_wv = ptr_load_u64(slots + i * stride)
    ev$elem_offset = offset
    i += 1
  nd = WViewNodeView.at(node)
  nd$count = ((nd$count ## i64) + count) ## i32
  pthread_mutex_unlock(st_addr + 688)
  count

fn __utf8_cp_step(p, rem) (i64, i64) i64
  Tungsten.alwaysinline!
  b0 = raw_load_u8(p, 0)
  if b0 < 0x80
    return 1
  if b0 >= 0xF0 && rem >= 4
    return 4
  if b0 >= 0xE0 && rem >= 3
    return 3
  if b0 >= 0xC2 && rem >= 2
    return 2
  1

fn w_array_view_range(arr, from_v, to_v, exclusive_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_array_view_range")
  if __wv_is_big_array?(arr)
    return w_big_array_view_range(arr, from_v, to_v, exclusive_v)
  if __wv_is_stringy?(arr) || __wv_is_rope?(arr)
    sv = __wv_is_symbol?(arr) ? (arr & -2) : arr
    return w_string_slice_range(sv, from_v, to_v, exclusive_v)
  ap = __as_array_checked(arr)
  sz = WArrayMetaView.at(ap)$size ## i64
  fr = from_v == 0 ? 0 : (__wv_is_int?(from_v) ? __wv_as_int(from_v) : w_to_i64(from_v))
  excl = exclusive_v > 1
  to_i = 0 ## i64
  if to_v == 0
    to_i = sz
    excl = true
  else
    to_i = __wv_is_int?(to_v) ? __wv_as_int(to_v) : w_to_i64(to_v)
    if to_i < 0
      to_i += sz
  if fr < 0
    fr += sz
  if fr < 0
    fr = 0
  if !excl
    to_i += 1
  if to_i > sz
    to_i = sz
  ln = to_i > fr ? (to_i - fr) : 0
  w_array_view(arr, __wv_box_int(fr), __wv_box_int(ln))

# Is this index a range, held in a variable? Asked only about an index that is
# not a small integer. A range whose bounds do not fit the packed value arrives
# as the array of its integers (w_range_make); no other array is an index.
fn __index_is_range?(index) (i64) bool
  Tungsten.noinline!
  if __wv_is_range?(index)
    return true
  if !__wv_is_array?(index)
    return false
  n = WArrayMetaView.at(__wv_arr_ptr(index))$size ## i64
  if n == 0
    return true
  first = w_to_i64(w_array_get_i64(index, 0)) ## i64
  last = w_to_i64(w_array_get_i64(index, n - 1)) ## i64
  last - first == n - 1 && __nt_range_imm_try(first, last + 1, 1) == 0

# `recv[range]` with the range in a variable: the slice that a literal gives.
fn __slice_by_range(recv, range) (i64, i64) i64
  Tungsten.noinline!
  if __wv_is_array?(range)
    n = WArrayMetaView.at(__wv_arr_ptr(range))$size ## i64
    if n == 0
      return 0
    return w_array_view_range(recv, w_array_get_i64(range, 0), w_array_get_i64(range, n - 1), 1)
  # The two encodings of __nt_range_imm_try.
  first = (range >> 41) & 1 ## i64
  last = (range >> 1) & 0xFF_FFFF_FFFF ## i64
  if ((range >> 42) & 1) != 0
    first = (range << 22) >> 44
    last = (range << 42) >> 43
  w_array_view_range(recv, __wv_box_int(first), __wv_box_int(last), (range & 1) + 1)

fn w_string_slice_range(str_in, from_v, to_v, exclusive_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_string_slice_range")
  str_v = __wv_is_rope?(str_in) ? w_rope_flatten(str_in) : str_in
  if __wv_is_symbol?(str_v)
    str_v = str_v & -2
  sbuf = stack_alloc(16)
  blen = __str_bytes_view(str_v, sbuf)
  s = ptr_load_u64(sbuf) ## i64
  ascii = w_rt_string_ascii_p(str_v) != 0
  n = 0 ## i64
  if ascii
    n = blen
  else
    p = 0 ## i64
    while p < blen
      p += __utf8_cp_step(s + p, blen - p)
      n += 1
  fr = from_v == 0 ? 0 : (__wv_is_int?(from_v) ? __wv_as_int(from_v) : w_to_i64(from_v))
  excl = exclusive_v > 1
  to_i = 0 ## i64
  if to_v == 0
    to_i = n
    excl = true
  else
    to_i = __wv_is_int?(to_v) ? __wv_as_int(to_v) : w_to_i64(to_v)
    if to_i < 0
      to_i += n
  if fr < 0
    fr += n
  if fr < 0
    fr = 0
  if !excl
    to_i += 1
  if to_i > n
    to_i = n
  if to_i <= fr
    return 0xFFF9_0000_0000_0000 ## i64
  if ascii
    return w_rt_string_n_known_ascii(s + fr, to_i - fr, 1)
  p = 0 ## i64
  k = 0 ## i64
  while p < blen && k < fr
    p += __utf8_cp_step(s + p, blen - p)
    k += 1
  bstart = p
  while p < blen && k < to_i
    p += __utf8_cp_step(s + p, blen - p)
    k += 1
  w_rt_string_n(s + bstart, p - bstart)

fn w_array_reinterpret(arr, target_ebits) (i64, i64) i64
  Tungsten.export!("w_array_reinterpret")
  ap = __as_array_checked(arr)
  am = WArrayMetaView.at(ap)
  src_eb = am$ebits ## i64
  if src_eb == 65 || target_ebits == 65 || !__ebits_valid?(target_ebits)
    w_raise_cstr_msg("ArgumentError: cannot reinterpret polymorphic array")
  src_sb = __ebits_storage_bits(src_eb)
  dst_sb = __ebits_storage_bits(target_ebits)
  if src_sb < 8 || dst_sb < 8
    w_raise_cstr_msg("ArgumentError: sub-byte reinterpret unsupported")
  total_bytes = (am$size ## i64) * (src_sb >> 3)
  dst_bpe = dst_sb >> 3
  if (total_bytes % dst_bpe) != 0
    w_raise_cstr_msg("ArgumentError: byte length not divisible by target element size")
  new_sz = total_bytes / dst_bpe
  data_p = (am$slots ## i64) + (am$start ## i64) * (src_sb >> 3)
  res = w_array_view_raw(data_p, target_ebits, new_sz)
  w_register_view(arr, res)
  res

fn w_array_copy_range(arr_val, from_val, to_val, exclusive) (i64, i64, i64, i64) i64
  Tungsten.export!("w_array_copy_range")
  ap = __as_array_checked(arr_val)
  am = WArrayMetaView.at(ap)
  sz = am$size ## i64
  fr = __wv_as_int(from_val)
  to_i = __wv_as_int(to_val)
  if fr < 0
    fr += sz
  if to_i < 0
    to_i += sz
  if fr < 0
    fr = 0 ## i64
  if exclusive != 2
    to_i += 1
  if to_i > sz
    to_i = sz
  if fr > sz
    fr = sz
  cnt = to_i > fr ? (to_i - fr) : 0
  res = w_array_new_inline_uninit_sized(65, cnt)
  oa = WArrayMetaView.at(__wv_arr_ptr(res))
  if cnt > 0
    if am$ebits == 65
      memcpy(oa$slots ## i64, (am$slots ## i64) + (((am$start ## i64) + fr) << 3), cnt << 3)
    else
      eb = am$ebits ## i64
      sl = am$slots ## i64
      st_i = am$start ## i64
      dsl = oa$slots ## i64
      i = 0 ## i64
      while i < cnt
        ptr_store_u64(dsl, i << 3, __slots_load_decoded(sl, st_i + fr + i, eb) ## u64)
        i += 1
  res

fn w_array_cap(arr_val) (i64) i64
  Tungsten.export!("w_array_cap")
  __wv_box_int(WArrayMetaView.at(__as_array_checked(arr_val))$cap ## i64)

fn w_array_size(arr) (i64) i64
  Tungsten.export!("w_array_size")
  __wv_box_int(WArrayMetaView.at(__as_array_checked(arr))$size ## i64)

fn w_array_data_ptr(arr_wval) (i64) i64
  Tungsten.export!("w_array_data_ptr")
  Tungsten.alwaysinline!
  WArrayMetaView.at(__wv_arr_ptr(w_array_expose(arr_wval)))$slots ## i64

fn w_typed_array_data_ptr(arr_wval) (i64) i64
  Tungsten.export!("w_typed_array_data_ptr")
  Tungsten.alwaysinline!
  WArrayMetaView.at(__wv_arr_ptr(w_array_expose(arr_wval)))$slots ## i64

fn w_u8_live_data_ptr(arr_wval) (i64) i64
  Tungsten.export!("w_u8_live_data_ptr")
  ap = __as_array_checked(arr_wval)
  am = WArrayMetaView.at(ap)
  if am$ebits != 8
    w_raise_cstr_msg("TypeError: u8 data pointer: expected u8[]")
  if am$size == 0
    return am$slots ## i64
  (am$slots ## i64) + (am$start ## i64)

# ---- Mutation & Indexing: fill, push, pop, shift, unshift, get, set ----

fn __arr_detach_or_grow(arr, ap, min_cap) (i64, i64, i64) i64
  am = WArrayMetaView.at(ap)
  eb = am$ebits ## i64
  sz = am$size ## i64
  st_i = am$start ## i64
  old_slots = am$slots ## i64
  owner = __gc_array_owner(ap)
  # Slices of this array move with it to the new storage: every slot keeps
  # its place, also one before `start` or past the end, which a slice taken
  # before a shift or pop still shows.
  sliced = (am$flags & 4) == 0 && w_rt_array_has_views(arr) != 0
  if sliced
    min_cap += st_i
  ncap = __array_next_cap(am$cap ## i64)
  while ncap < min_cap
    ncap = __array_next_cap(ncap)
  nbytes = __array_byte_size(eb, ncap)
  if nbytes <= 0
    nbytes = 8 ## i64
  if (am$flags & 76) == 0 && (st_i == 0 || sliced)
    nslots = __gc_buffer_resize(owner, old_slots, nbytes)
    am$slots = nslots ## u64
    am$cap = ncap ## i32
    if nslots != old_slots
      w_views_after_realloc(arr, old_slots, nslots)
    return nslots
  nslots = __gc_buffer_alloc(owner, nbytes, true)
  if sliced
    memcpy(nslots, old_slots, __array_byte_size(eb, am$cap ## i64))
    w_views_after_realloc(arr, old_slots, nslots)
  elsif sz > 0
    sb = __ebits_storage_bits(eb)
    if sb >= 8
      bpe = sb >> 3
      memcpy(nslots, old_slots + st_i * bpe, sz * bpe)
    else
      i = 0 ## i64
      while i < sz
        __slots_store_raw(nslots, i, eb, __slots_load_raw_i64(old_slots, st_i + i, eb))
        i += 1
  old_flags = am$flags ## i64
  if (old_flags & 68) == 68
    __arr_release_backing(ap, true)
  elsif (old_flags & 4) != 0
    __view_unregister(arr)
  elsif (old_flags & 78) == 2
    __gc_buffer_free(owner, old_slots)
  # A former inline buffer can reuse its first slot for the owner pointer.
  if eb == 65 && (old_flags & 68) == 64 && old_slots == ap + 24 && am$cap > 0
    am$encoding_id = am$encoding_id | 16
  am$slots = nslots ## u64
  am$start = 0 if !sliced
  am$cap = ncap ## i32
  am$flags = ((old_flags & 160) | 2) ## u8
  nslots

fn w_array_fill(arr, val) (i64, i64) i64
  Tungsten.export!("w_array_fill")
  ap = __as_array_checked(arr)
  am = WArrayMetaView.at(ap)
  if (am$flags & 32) != 0
    w_frozen_array_error()
  __arr_writable(ap)
  sz = am$size ## i64
  if sz <= 0
    return arr
  eb = am$ebits ## i64
  sl = am$slots ## i64
  st_i = am$start ## i64
  if eb == 65
    i = 0 ## i64
    while i < sz
      ptr_store_u64(sl, (st_i + i) << 3, val ## u64)
      i += 1
    return arr
  if (eb == 8 || eb == 108)
    iv = __wv_is_int?(val) ? __wv_as_int(val) : w_to_i64(val)
    memset(sl + st_i, iv & 0xFF, sz)
    return arr
  i = 0 ## i64
  while i < sz
    __slots_store_wv(sl, st_i + i, eb, val)
    i += 1
  arr

fn w_array_new_filled(size_v, fill) (i64, i64) i64
  Tungsten.export!("w_array_new_filled")
  if !__wv_is_int?(size_v) && !__wv_is_bigint?(size_v)
    w_raise_cstr_msg("TypeError: Array size must be an integer")
  sz = __wv_is_int?(size_v) ? __wv_as_int(size_v) : w_to_i64(size_v)
  if sz < 0
    w_raise_cstr_msg("ArgumentError: negative array size")
  arr = w_array_new_uninit_sized(65, sz)
  w_array_fill(arr, fill)

fn w_array_push(arr, val) (i64, i64) i64
  Tungsten.export!("w_array_push")
  ap = __as_array_checked(arr)
  am = WArrayMetaView.at(ap)
  if (am$flags & 32) != 0
    w_frozen_array_error()
  st_i = am$start ## i64
  sz = am$size ## i64
  if (am$flags & 4) != 0 || st_i + sz >= (am$cap ## i64)
    __arr_detach_or_grow(arr, ap, sz + 1)
    st_i = am$start ## i64
  __slots_store_wv(am$slots ## i64, st_i + sz, am$ebits ## i64, val)
  am$size = (sz + 1) ## i32
  arr

fn w_array_pop(arr) (i64) i64
  Tungsten.export!("w_array_pop")
  ap = __as_array_checked(arr)
  am = WArrayMetaView.at(ap)
  if (am$flags & 32) != 0
    w_frozen_array_error()
  sz = am$size ## i64
  if sz <= 0
    return 0
  nsz = sz - 1
  am$size = nsz ## i32
  __slots_load_decoded(am$slots ## i64, (am$start ## i64) + nsz, am$ebits ## i64)

fn w_array_shift(arr) (i64) i64
  Tungsten.export!("w_array_shift")
  ap = __as_array_checked(arr)
  am = WArrayMetaView.at(ap)
  if (am$flags & 32) != 0
    w_frozen_array_error()
  sz = am$size ## i64
  if sz <= 0
    return 0
  st_i = am$start ## i64
  res = __slots_load_decoded(am$slots ## i64, st_i, am$ebits ## i64)
  nsz = sz - 1
  am$size = nsz ## i32
  am$start = nsz == 0 ? 0 : ((st_i + 1) ## i32)
  res

fn w_array_unshift(arr, val) (i64, i64) i64
  Tungsten.export!("w_array_unshift")
  ap = __as_array_checked(arr)
  am = WArrayMetaView.at(ap)
  if (am$flags & 32) != 0
    w_frozen_array_error()
  eb = am$ebits ## i64
  st_i = am$start ## i64
  sz = am$size ## i64
  if (am$flags & 4) == 0 && st_i > 0
    nst = st_i - 1
    am$start = nst ## i32
    am$size = (sz + 1) ## i32
    __slots_store_wv(am$slots ## i64, nst, eb, val)
    return arr
  if (am$flags & 4) != 0 || sz + 1 > (am$cap ## i64)
    __arr_detach_or_grow(arr, ap, sz + 1)
  sl = am$slots ## i64
  sb = __ebits_storage_bits(eb)
  if sz > 0
    if sb >= 8
      bpe = sb >> 3
      memmove(sl + bpe, sl, sz * bpe)
    else
      i = sz
      while i > 0
        i -= 1
        __slots_store_raw(sl, i + 1, eb, __slots_load_raw_i64(sl, i, eb))
  __slots_store_wv(sl, 0, eb, val)
  am$size = (sz + 1) ## i32
  arr

# A forward element loop can propagate a value through overlapping
# ranges. Even memmove would change that result. Compare live payload
# addresses, including both view offsets, before making the first store.
fn w_array_try_copy_disjoint(dest, src, first, limit, to, from, width) (i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_array_try_copy_disjoint")
  if first < 0 || first >= limit || limit > 2147483647
    return 0
  if !__wv_is_array?(dest) || !__wv_is_array?(src)
    return 0
  d = WArrayMetaView.at(__wv_arr_ptr(dest))
  s = WArrayMetaView.at(__wv_arr_ptr(src))
  eb = d$ebits ## i64
  if eb != s$ebits || eb <= 0 || eb == 65 || width < 1 || width > 8 || __ebits_storage_bits(eb) != width * 8
    return 0
  if to < 0 - first || from < 0 - first || to > (d$size ## i64) - limit || from > (s$size ## i64) - limit
    return 0
  dp = (d$slots ## i64) + ((d$start ## i64) + first + to) * width
  sp = (s$slots ## i64) + ((s$start ## i64) + first + from) * width
  bytes = (limit - first) * width
  # Compare distances without forming a possibly wrapping end pointer.
  if ((dp ## u64) - (sp ## u64)) < (bytes ## u64) || ((sp ## u64) - (dp ## u64)) < (bytes ## u64)
    return 0
  memcpy(dp, sp, bytes)
  1

# A byte view may point into a string or have a nonzero logical start.
# Returning -1 requests the ordinary loop, including its bounds behavior.
fn w_array_byte_sum(arr, first, last) (i64 i64 i64) i64
  Tungsten.export!("w_array_byte_sum")
  if first < 0 || first >= last || !__wv_is_array?(arr)
    return -1
  am = WArrayMetaView.at(__wv_arr_ptr(arr))
  if am$ebits != 8 || last > am$size
    return -1
  ptr = (am$slots ## i64) + (am$start ## i64) + first
  n = last - first
  sum = 0
  i = 0
  while i < n
    sum += raw_load_u8(ptr, i)
    i += 1
  sum

# Sum x OP i for a read-only signed word range and consecutive masks i.
# Split the masks into aligned power-of-two intervals. In each interval
# all upper bits of i are constant and every low bit is set half the
# time. XOR therefore contributes half the low mask per term, AND half
# the low bits of x, and OR the sum of the two contributions. All sums
# wrap like raw i64 addition. Failure leaves both indices untouched.
fn w_array_range_bit_sum(arr, first, last, start, stop, mode) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_array_range_bit_sum")
  if first < 0 || first >= last || start < 0 || stop <= start || stop - start < 8 || !__wv_is_array?(arr)
    return -1
  am = WArrayMetaView.at(__wv_arr_ptr(arr))
  if am$ebits != 66 || last > am$size
    return -1
  ptr = (am$slots ## i64) + (((am$start ## i64) + first) << 3)
  n = last - first
  cursor = start
  total = 0
  while cursor != stop
    forward = cursor < stop
    left = forward ? stop - cursor : cursor - stop
    width = 1
    while width <= (left >> 1) && (cursor & width) == 0
      width = width << 1
    # Fold a run of at least three leading ones into a single scan
    # of the next aligned interval, then subtract the excess. Each
    # step strictly shortens the remaining range. Keep both endpoints
    # representable, including when stop is close to INT64_MAX.
    if width >= 4 && (cursor & width) == 0 && left - width >= (width >> 1) + (width >> 2)
      room = forward ? 9223372036854775807 - cursor : cursor
      width = width << 1 if width <= (room >> 1)
    base = forward ? cursor : cursor - width
    mask = width - 1
    high = 0
    low = 0
    j = 0
    if mode == 0
      while j < n
        x = ptr_load_u64(ptr, j << 3) ## i64
        high += (x ^ base) & (0 - width)
        j += 1
      low = mask * n
    elsif mode == 1
      while j < n
        x = ptr_load_u64(ptr, j << 3) ## i64
        high += x & base
        low += x & mask
        j += 1
    else
      while j < n
        x = ptr_load_u64(ptr, j << 3) ## i64
        high += (x | base) & (0 - width)
        low += x & mask
        j += 1
      low += mask * n
    part = high * width + low * (width >> 1)
    if forward
      total += part
      cursor += width
    else
      total -= part
      cursor -= width
  total

# Cache only a complete cycle of boxed integers. No calls to [] or to
# user conversion code may take place on a failed guard. A partial
# decode is harmless since the caller reads scratch only on success.
fn w_array_try_decode_period(arr, first, limit, period, scratch) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_array_try_decode_period")
  if first >= limit || period < 1 || period > 32 || ((limit ## u64) - (first ## u64)) < (period ## u64)
    return 0
  if !__wv_is_array?(arr)
    return 0
  am = WArrayMetaView.at(__wv_arr_ptr(arr))
  if am$ebits != 65 || (am$size ## i64) < period
    return 0
  src = (am$slots ## i64) + (am$start ## i64) * 8
  i = 0 ## i64
  while i < period
    v = ptr_load_u64(src, i * 8) ## i64
    if !__wv_is_int?(v) && !__wv_is_bigint?(v)
      return 0
    ptr_store_u64(scratch, i * 8, w_to_u64(v))
    i += 1
  1

fn w_array_get_i64(arr, idx_in) (i64, i64) i64
  Tungsten.export!("w_array_get_i64")
  if !__wv_is_array?(arr)
    return w_fast_idx_get(arr, w_int(idx_in), 0)
  am = WArrayMetaView.at(__wv_arr_ptr(arr))
  sz = am$size ## i64
  i = idx_in < 0 ? (idx_in + sz) : idx_in
  if i < 0 || i >= sz
    return 0
  __slots_load_decoded(am$slots ## i64, (am$start ## i64) + i, am$ebits ## i64)

fn w_array_get(arr, index) (i64, i64) i64
  Tungsten.export!("w_array_get")
  if __wv_is_int?(index) && __wv_is_array?(arr)
    return w_array_get_i64(arr, __wv_as_int(index))
  __array_get_other(arr, index)

# Kept apart so that the common case stays small enough to be inlined.
fn __array_get_other(arr, index) (i64, i64) i64
  Tungsten.noinline!
  if !__wv_is_array?(arr)
    return w_fast_idx_get(arr, index, 0)
  if __index_is_range?(index)
    return __slice_by_range(arr, index)
  w_array_get_i64(arr, w_to_i64(index))

fn w_array_idx_i64(arr, i) (i64, i64) i64
  Tungsten.export!("w_array_idx_i64")
  am = WArrayMetaView.at(__wv_arr_ptr(arr))
  sz = am$size ## i64
  idx = i < 0 ? (i + sz) : i
  if idx < 0 || idx >= sz
    return 0
  __slots_load_decoded(am$slots ## i64, (am$start ## i64) + idx, am$ebits ## i64)

fn w_array_idx(arr, index) (i64, i64) i64
  Tungsten.export!("w_array_idx")
  if __wv_is_int?(index)
    return w_array_idx_i64(arr, __wv_as_int(index))
  __array_get_other(arr, index)

fn w_array_set_i64(arr, idx_in, val) (i64, i64, i64) i64
  Tungsten.export!("w_array_set_i64")
  ap = __as_array_checked(arr)
  am = WArrayMetaView.at(ap)
  if (am$flags & 32) != 0
    w_frozen_array_error()
  sz = am$size ## i64
  i = idx_in < 0 ? (idx_in + sz) : idx_in
  if i < 0
    w_raise_cstr_msg("IndexError: index too small for array")
  eb = am$ebits ## i64
  if i >= sz
    if eb != 65
      w_raise_cstr_msg("IndexError: index out of bounds for typed array")
    if (am$flags & 4) != 0 || (am$start ## i64) + i + 1 > (am$cap ## i64)
      __arr_detach_or_grow(arr, ap, i + 1)
    sl = am$slots ## i64
    st_i = am$start ## i64
    z = sz
    while z < i
      ptr_store_u64(sl, (st_i + z) << 3, 0)
      z += 1
    ptr_store_u64(sl, (st_i + i) << 3, val ## u64)
    am$size = (i + 1) ## i32
    return val
  __arr_writable(ap)
  __slots_store_wv(am$slots ## i64, (am$start ## i64) + i, eb, val)

fn w_array_set(arr, index, val) (i64, i64, i64) i64
  Tungsten.export!("w_array_set")
  if __wv_is_int?(index) && __wv_is_array?(arr)
    return w_array_set_i64(arr, __wv_as_int(index), val)
  if !__wv_is_array?(arr)
    return w_fast_idx_set(arr, index, val, 0)
  w_array_set_i64(arr, w_to_i64(index), val)

fn w_array_idxset(arr, index, val) (i64, i64, i64) i64
  Tungsten.export!("w_array_idxset")
  w_array_set(arr, index, val)

fn w_array_set_unchecked(arr, i, raw_val) (i64, i64, i64) i64
  Tungsten.export!("w_array_set_unchecked", "void")
  Tungsten.alwaysinline!
  am = WArrayMetaView.at(__arr_writable(__wv_arr_ptr(arr)))
  __slots_store_raw(am$slots ## i64, (am$start ## i64) + i, am$ebits ## i64, raw_val)

fn w_array_get_unchecked_raw(arr, i) (i64, i64) i64
  Tungsten.export!("w_array_get_unchecked_raw")
  Tungsten.alwaysinline!
  am = WArrayMetaView.at(__wv_arr_ptr(arr))
  __slots_load_raw_i64(am$slots ## i64, (am$start ## i64) + i, am$ebits ## i64)

fn w_index_raw_i64(recv, idx_v) (i64, i64) i64
  Tungsten.export!("w_index_raw_i64")
  if __wv_is_hash?(recv)
    # Mirror Cinder's speculative dense hit. An exact key check is
    # essential: the sparse index remains authoritative on a miss.
    if __wv_is_int?(idx_v)
      hv = WHashMetaView.at(recv & -16)
      j = __wv_as_int(idx_v)
      if (j ## u64) < (hv$used ## u64) && (ptr_load_u64(hv$keys ## i64, j << 3) ## i64) == idx_v
        return w_to_i64(ptr_load_u64(hv$values ## i64, j << 3) ## i64)
    value = w_hash_get(recv, idx_v)
    return __wv_is_int?(value) ? __wv_as_int(value) : w_to_i64(value)
  if __wv_is_array?(recv) && __wv_is_int?(idx_v)
    am = WArrayMetaView.at(__wv_arr_ptr(recv))
    sz = am$size ## i64
    i = __wv_as_int(idx_v)
    if i < 0
      i += sz
    if i >= 0 && i < sz
      eb = am$ebits ## i64
      if eb == 65
        wv = ptr_load_u64(am$slots ## i64, ((am$start ## i64) + i) << 3) ## i64
        return __wv_is_int?(wv) ? __wv_as_int(wv) : w_to_i64(wv)
      if eb > 1
        return __slots_load_raw_i64(am$slots ## i64, (am$start ## i64) + i, eb)
  w_to_i64(w_fast_idx_get(recv, idx_v, 0))

fn w_index_raw_u64(recv, idx_v) (i64, i64) i64
  Tungsten.export!("w_index_raw_u64")
  if __wv_is_array?(recv) && __wv_is_int?(idx_v)
    am = WArrayMetaView.at(__wv_arr_ptr(recv))
    sz = am$size ## i64
    i = __wv_as_int(idx_v)
    if i < 0
      i += sz
    if i >= 0 && i < sz
      eb = am$ebits ## i64
      if eb == 65
        wv = ptr_load_u64(am$slots ## i64, ((am$start ## i64) + i) << 3) ## i64
        if __wv_is_int?(wv)
          return __wv_as_int(wv)
        if __wv_is_bigint?(wv)
          return ptr_load_u64((wv & 0x0000_FFFF_FFFF_FFFE) + 16, 0) ## i64
        return w_to_u64(wv) ## i64
      if eb == 64 || eb == 66
        return ptr_load_u64(am$slots ## i64, ((am$start ## i64) + i) << 3) ## i64
      if eb > 1
        return __slots_load_raw_i64(am$slots ## i64, (am$start ## i64) + i, eb)
  v = w_fast_idx_get(recv, idx_v, 0)
  if __wv_is_bigint?(v)
    return ptr_load_u64((v & 0x0000_FFFF_FFFF_FFFE) + 16, 0) ## i64
  w_to_i64(v)

fn w_index_set_raw_i64(recv, idx_v, raw) (i64, i64, i64) i64
  Tungsten.export!("w_index_set_raw_i64")
  if __wv_is_array?(recv) && __wv_is_int?(idx_v)
    am = WArrayMetaView.at(__wv_arr_ptr(recv))
    sz = am$size ## i64
    i = __wv_as_int(idx_v)
    if i < 0
      i += sz
    if i >= 0 && i < sz && (am$flags & 32) == 0 && am$ebits != 65
      __slots_store_raw(am$slots ## i64, (am$start ## i64) + i, am$ebits ## i64, raw)
      return raw
  w_fast_idx_set(recv, idx_v, w_int(raw), 0)
  raw

fn w_index_set_raw_u64(recv, idx_v, raw) (i64, i64, i64) i64
  Tungsten.export!("w_index_set_raw_u64")
  if __wv_is_array?(recv) && __wv_is_int?(idx_v)
    am = WArrayMetaView.at(__wv_arr_ptr(recv))
    sz = am$size ## i64
    i = __wv_as_int(idx_v)
    if i < 0
      i += sz
    if i >= 0 && i < sz && (am$flags & 32) == 0 && am$ebits != 65
      __slots_store_raw(am$slots ## i64, (am$start ## i64) + i, am$ebits ## i64, raw)
      return raw
  w_fast_idx_set(recv, idx_v, w_u64(raw ## u64), 0)
  raw

# ---- BoolArray & Bytes & String-Bytes Helpers ----

fn w_bool_array_new(cap) (i64) i64
  Tungsten.export!("w_bool_array_new")
  w_array_new(1, cap > 0 ? cap : 1)

fn w_bool_array_get(arr, index) (i64, i64) i64
  Tungsten.export!("w_bool_array_get")
  am = WArrayMetaView.at(__wv_arr_ptr(arr))
  i = __wv_as_int(index)
  if i < 0 || i >= (am$size ## i64)
    return 1
  ai = (am$start ## i64) + i
  ((raw_load_u8(am$slots ## i64, ai >> 3) >> ((ai & 7) ## u64)) & 1) != 0 ? 2 : 1

fn w_bool_array_set(arr, index, val) (i64, i64, i64) i64
  Tungsten.export!("w_bool_array_set")
  am = WArrayMetaView.at(__wv_arr_ptr(arr))
  i = __wv_as_int(index)
  if i < 0 || i >= (am$size ## i64)
    return val
  __slots_store_raw(am$slots ## i64, (am$start ## i64) + i, 1, (val != 0 && val != 1) ? 1 : 0)
  val

fn w_bool_array_size(arr) (i64) i64
  Tungsten.export!("w_bool_array_size")
  __wv_box_int(WArrayMetaView.at(__wv_arr_ptr(arr))$size ## i64)

fn w_bytes_new(length) (i64) i64
  Tungsten.export!("w_bytes_new")
  sz = length < 0 ? 0 : length
  arr = w_array_new(8, sz > 0 ? sz : 1)
  WArrayMetaView.at(__wv_arr_ptr(arr))$size = sz ## i32
  arr

fn w_bytes_from_data(data_ptr, length) (i64, i64) i64
  Tungsten.export!("w_bytes_from_data")
  sz = length < 0 ? 0 : length
  arr = w_bytes_new(sz)
  if sz > 0 && data_ptr != 0
    memcpy(WArrayMetaView.at(__wv_arr_ptr(arr))$slots ## i64, data_ptr, sz)
  arr

fn w_bytes_get(bytes_v, index) (i64, i64) i64
  Tungsten.export!("w_bytes_get")
  w_array_get(bytes_v, index)

fn w_bytes_set(bytes_v, index, val) (i64, i64, i64) i64
  Tungsten.export!("w_bytes_set")
  w_array_set(bytes_v, index, val)

fn w_bytes_length(bytes_v) (i64) i64
  Tungsten.export!("w_bytes_length")
  w_array_size(bytes_v)

fn w_bytes_slice(bytes_v, start_v, len_v) (i64, i64, i64) i64
  Tungsten.export!("w_bytes_slice")
  w_array_view(bytes_v, start_v, len_v)

fn w_bytes_concat(a_v, b_v) (i64, i64) i64
  Tungsten.export!("w_bytes_concat")
  aa = WArrayMetaView.at(__as_array_checked(a_v))
  ba = WArrayMetaView.at(__as_array_checked(b_v))
  na = aa$size ## i64
  nb = ba$size ## i64
  out = w_bytes_new(na + nb)
  op = WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64
  if na > 0
    memcpy(op, (aa$slots ## i64) + (aa$start ## i64), na)
  if nb > 0
    memcpy(op + na, (ba$slots ## i64) + (ba$start ## i64), nb)
  out

fn w_string_from_byte_array(bytes_v) (i64) i64
  Tungsten.export!("w_string_from_byte_array")
  am = WArrayMetaView.at(__as_array_checked(bytes_v))
  sz = am$size ## i64
  if sz <= 0
    return 0xFFF9_0000_0000_0000
  w_rt_string_n((am$slots ## i64) + (am$start ## i64), sz)

fn w_string_data_ptr(v_in) (i64) i64
  Tungsten.export!("w_string_data_ptr")
  v = __wv_is_rope?(v_in) ? w_rope_flatten(v_in) : v_in
  if !__wv_is_stringy?(v)
    w_raise_cstr_msg("TypeError: w_string_data_ptr: expected String")
  sbuf = stack_alloc(16)
  __str_bytes_view(v, sbuf)
  ptr_load_u64(sbuf) ## i64

# ---- WBigArray (64-bit Indexed Arrays, Generic Subtag 0, Type = 18) ----

fn __as_big_array_checked(v) (i64) i64
  Tungsten.alwaysinline!
  if !__wv_is_big_array?(v)
    w_raise_cstr_msg("TypeError: expected BigArray")
  v & -16

fn w_big_array_new(ebits, cap) (i64, i64) i64
  Tungsten.export!("w_big_array_new")
  c = cap < 0 ? 0 : cap
  alloc_c = c > 0 ? c : 8
  bytes = __array_byte_size(ebits, alloc_c)
  bp = calloc(1, 48) ## i64
  bm = WBigArrayMetaView.at(bp)
  bm$btype = 18
  bm$ebits = ebits ## i8
  bm$flags = 2
  bm$start = 0
  bm$size = c
  bm$cap = alloc_c
  bm$slots = calloc(1, bytes > 0 ? bytes : 8) ## u64
  __rt_gc_notify(11, bp, 48 + bytes)
  bp

fn w_big_array_view(data_ptr, ebits, length) (i64, i64, i64) i64
  Tungsten.export!("w_big_array_view", "i64(ptr,i64,i64)")
  sz = length < 0 ? 0 : length
  bp = calloc(1, 48) ## i64
  bm = WBigArrayMetaView.at(bp)
  bm$btype = 18
  bm$ebits = ebits ## i8
  bm$flags = 4
  bm$start = 0
  bm$size = sz
  bm$cap = sz
  bm$slots = data_ptr ## u64
  __rt_gc_notify(11, bp, 48)
  bp

fn w_big_array_subview(arr_val, lo, len) (i64, i64, i64) i64
  Tungsten.export!("w_big_array_subview")
  bm = WBigArrayMetaView.at(__as_big_array_checked(arr_val))
  sz = bm$size
  s = lo < 0 ? (lo + sz) : lo
  if s < 0 || len < 0 || s > sz
    return 0
  ln = s + len > sz ? (sz - s) : len
  eb = bm$ebits ## i64
  sb = __ebits_storage_bits(eb)
  # A slice of a frozen array is frozen.
  if sb >= 8
    out = w_big_array_view((bm$slots ## i64) + (bm$start + s) * (sb >> 3), eb, ln)
    WBigArrayMetaView.at(out)$flags = 4 | (bm$flags & 32)
    return out
  vp = calloc(1, 48) ## i64
  vm = WBigArrayMetaView.at(vp)
  vm$btype = 18
  vm$ebits = eb ## i8
  vm$flags = 4 | (bm$flags & 32)
  vm$start = bm$start + s
  vm$size = ln
  vm$cap = bm$start + s + ln
  vm$slots = bm$slots
  vp

fn w_big_array_view_range(arr_val, from_v, to_v, exclusive_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_big_array_view_range")
  sz = WBigArrayMetaView.at(__as_big_array_checked(arr_val))$size
  fr = from_v == 0 ? 0 : w_to_i64(from_v)
  to_i = to_v == 0 ? sz : w_to_i64(to_v)
  excl = exclusive_v == 2 || exclusive_v == 0xFFFA_0000_0000_0001
  if fr < 0
    fr += sz
  if to_v != 0 && to_i < 0
    to_i += sz
  if to_v != 0 && !excl
    to_i += 1
  if fr < 0 || fr > sz
    return 0
  if to_i > sz
    to_i = sz
  w_big_array_subview(arr_val, fr, to_i > fr ? (to_i - fr) : 0)

fn w_big_array_size(arr) (i64) i64
  Tungsten.export!("w_big_array_size")
  w_int(WBigArrayMetaView.at(__as_big_array_checked(arr))$size)

fn w_big_array_get(arr, index) (i64, i64) i64
  Tungsten.export!("w_big_array_get")
  if __wv_is_int?(index)
    return __big_array_at(arr, __wv_as_int(index))
  __big_array_get_other(arr, index)

fn __big_array_get_other(arr, index) (i64, i64) i64
  Tungsten.noinline!
  if __index_is_range?(index)
    return __slice_by_range(arr, index)
  __big_array_at(arr, w_to_i64(index))

fn __big_array_at(arr, index) (i64, i64) i64
  Tungsten.alwaysinline!
  bm = WBigArrayMetaView.at(__as_big_array_checked(arr))
  sz = bm$size
  i = index
  if i < 0
    i += sz
  if i < 0 || i >= sz
    return 0
  __slots_load_decoded(bm$slots ## i64, bm$start + i, bm$ebits ## i64)

fn w_big_array_set(arr, index, val) (i64, i64, i64) i64
  Tungsten.export!("w_big_array_set")
  bm = WBigArrayMetaView.at(__as_big_array_checked(arr))
  sz = bm$size
  i = __wv_is_int?(index) ? __wv_as_int(index) : w_to_i64(index)
  if i < 0
    i += sz
  if i < 0 || i >= sz
    w_raise_cstr_msg("IndexError: BigArray index out of bounds")
  if (bm$flags & 32) != 0
    w_frozen_array_error()
  __slots_store_wv(bm$slots ## i64, bm$start + i, bm$ebits ## i64, val)

fn w_big_array_idx(arr, index) (i64, i64) i64
  Tungsten.export!("w_big_array_idx")
  w_big_array_get(arr, index)

fn w_big_array_idxset(arr, index, val) (i64, i64, i64) i64
  Tungsten.export!("w_big_array_idxset")
  w_big_array_set(arr, index, val)

fn w_big_array_set_unchecked(arr, i, raw_val) (i64, i64, i64) i64
  Tungsten.export!("w_big_array_set_unchecked", "void")
  bm = WBigArrayMetaView.at(arr & -16)
  __slots_store_raw(bm$slots ## i64, bm$start + i, bm$ebits ## i64, raw_val)

fn w_big_array_get_unchecked_raw(arr, i) (i64, i64) i64
  Tungsten.export!("w_big_array_get_unchecked_raw")
  bm = WBigArrayMetaView.at(arr & -16)
  __slots_load_raw_i64(bm$slots ## i64, bm$start + i, bm$ebits ## i64)

fn w_big_array_push(arr, val) (i64, i64) i64
  Tungsten.export!("w_big_array_push")
  bm = WBigArrayMetaView.at(__as_big_array_checked(arr))
  if (bm$flags & 32) != 0
    w_frozen_array_error()
  sz = bm$size
  eb = bm$ebits ## i64
  if bm$start + sz >= bm$cap
    ncap = bm$cap < 16384 ? (bm$cap << 1) : (bm$cap + ((bm$cap + 3) >> 2))
    if ncap <= sz
      ncap = sz + 8
    nbytes = __array_byte_size(eb, ncap)
    bm$slots = realloc(bm$slots ## i64, nbytes > 0 ? nbytes : 8) ## u64
    bm$cap = ncap
  __slots_store_wv(bm$slots ## i64, bm$start + sz, eb, val)
  bm$size = sz + 1
  arr

# ---- WSmallArray (Subtag 9, 2-Byte Header `{ebits, size}` + Inline Slots) ----

fn w_small_array_init(mem, ebits, size) (i64, i64, i64) i64
  Tungsten.export!("w_small_array_init")
  if size < 0 || size > 255
    w_raise_cstr_msg("ArgumentError: SmallArray size must be 0..255")
  raw_store_u8(mem, 0, ebits ## u8)
  raw_store_u8(mem, 1, size ## u8)
  bytes = __array_byte_size(ebits, size)
  if bytes > 0
    memset(mem + 2, 0, bytes)
  (mem & -16) | 9

fn w_small_array_new(ebits, size, bytes_ptr) (i64, i64, i64) i64
  Tungsten.export!("w_small_array_new")
  if size < 0 || size > 255
    w_raise_cstr_msg("ArgumentError: SmallArray size must be 0..255")
  bytes = __array_byte_size(ebits, size)
  tot = (3 + bytes + 15) & -16
  if tot < 16
    tot = 16 ## i64
  mem = calloc(1, tot) ## i64
  raw_store_u8(mem, 0, ebits ## u8)
  raw_store_u8(mem, 1, size ## u8)
  if bytes > 0 && bytes_ptr != 0
    memcpy(mem + 2, bytes_ptr, bytes)
  __rt_gc_notify(10, mem, tot)
  mem | 9

fn __small_array_ebits_from_value(value) (i64) i64
  if __wv_is_int?(value) || __wv_is_bigint?(value)
    bits = __wv_is_int?(value) ? __wv_as_int(value) : w_to_i64(value)
    if bits == 1 || bits == 4 || bits == -4 || bits == 8 || bits == 108 || bits == 16 || bits == 116 || bits == 32 || bits == 33 || bits == 64 || bits == 65 || bits == 66 || bits == -16 || bits == -32 || bits == -64 || bits == -104 || bits == -108 || bits == -109 || bits == -116
      return bits
    w_raise_cstr_msg("ArgumentError: SmallArray has an unsupported element type")
  if !__wv_is_stringy?(value)
    w_raise_cstr_msg("TypeError: SmallArray element type must be a Symbol or ebits Integer")
  nm = w_rt_as_str(value)
  if nm == 0
    w_raise_cstr_msg("ArgumentError: SmallArray has an unsupported element type")
  if strcmp(nm, w_rt_as_str(wvalue_bits("bool"))) == 0 || strcmp(nm, w_rt_as_str(wvalue_bits("u1"))) == 0
    return 1
  if strcmp(nm, w_rt_as_str(wvalue_bits("u4"))) == 0
    return 4
  if strcmp(nm, w_rt_as_str(wvalue_bits("i4"))) == 0
    return -4
  if strcmp(nm, w_rt_as_str(wvalue_bits("u8"))) == 0
    return 8
  if strcmp(nm, w_rt_as_str(wvalue_bits("i8"))) == 0
    return 108
  if strcmp(nm, w_rt_as_str(wvalue_bits("u16"))) == 0
    return 16
  if strcmp(nm, w_rt_as_str(wvalue_bits("i16"))) == 0
    return 116
  if strcmp(nm, w_rt_as_str(wvalue_bits("u32"))) == 0
    return 32
  if strcmp(nm, w_rt_as_str(wvalue_bits("i32"))) == 0
    return 33
  if strcmp(nm, w_rt_as_str(wvalue_bits("u64"))) == 0
    return 64
  if strcmp(nm, w_rt_as_str(wvalue_bits("w64"))) == 0
    return 65
  if strcmp(nm, w_rt_as_str(wvalue_bits("i64"))) == 0
    return 66
  if strcmp(nm, w_rt_as_str(wvalue_bits("f16"))) == 0
    return -16
  if strcmp(nm, w_rt_as_str(wvalue_bits("f32"))) == 0
    return -32
  if strcmp(nm, w_rt_as_str(wvalue_bits("f64"))) == 0
    return -64
  if strcmp(nm, w_rt_as_str(wvalue_bits("f4_e2m1"))) == 0
    return -104
  if strcmp(nm, w_rt_as_str(wvalue_bits("f8_e4m3"))) == 0
    return -108
  if strcmp(nm, w_rt_as_str(wvalue_bits("f8_e5m2"))) == 0
    return -109
  if strcmp(nm, w_rt_as_str(wvalue_bits("bf16"))) == 0
    return -116
  w_raise_cstr_msg("ArgumentError: SmallArray has an unsupported element type")
  0

fn w_small_array_new_value(ebits_v, size_v) (i64, i64) i64
  Tungsten.export!("w_small_array_new_value")
  if !__wv_is_int?(size_v) && !__wv_is_bigint?(size_v)
    w_raise_cstr_msg("TypeError: SmallArray size must be an Integer")
  sz = __wv_is_int?(size_v) ? __wv_as_int(size_v) : w_to_i64(size_v)
  eb = __small_array_ebits_from_value(ebits_v)
  w_small_array_new(eb, sz, 0)

fn w_small_array_size(arr) (i64) i64
  Tungsten.export!("w_small_array_size")
  __wv_box_int(raw_load_u8(arr & -16, 1) ## i64)

fn w_small_array_get(arr, index) (i64, i64) i64
  Tungsten.export!("w_small_array_get")
  if __wv_is_int?(index)
    return __small_array_at(arr, __wv_as_int(index))
  __small_array_get_other(arr, index)

fn __small_array_get_other(arr, index) (i64, i64) i64
  Tungsten.noinline!
  if __index_is_range?(index)
    return __slice_by_range(arr, index)
  __small_array_at(arr, w_to_i64(index))

fn __small_array_at(arr, index) (i64, i64) i64
  Tungsten.alwaysinline!
  p = arr & -16
  sz = raw_load_u8(p, 1) ## i64
  i = index
  if i < 0
    i += sz
  if i < 0 || i >= sz
    return 0
  __slots_load_decoded(p + 2, i, raw_load_i8(p, 0))

fn w_small_array_set(arr, index, val) (i64, i64, i64) i64
  Tungsten.export!("w_small_array_set")
  p = arr & -16
  sz = raw_load_u8(p, 1) ## i64
  i = __wv_is_int?(index) ? __wv_as_int(index) : w_to_i64(index)
  if i < 0
    i += sz
  if i < 0 || i >= sz
    return 0
  __slots_store_wv(p + 2, i, raw_load_i8(p, 0), val)

fn w_small_array_idx(arr, index) (i64, i64) i64
  Tungsten.export!("w_small_array_idx")
  w_small_array_get(arr, index)

fn w_small_array_idxset(arr, index, val) (i64, i64, i64) i64
  Tungsten.export!("w_small_array_idxset")
  w_small_array_set(arr, index, val)

fn w_small_array_set_unchecked(arr, i, raw_val) (i64, i64, i64) i64
  Tungsten.export!("w_small_array_set_unchecked", "void")
  p = arr & -16
  __slots_store_raw(p + 2, i, raw_load_i8(p, 0), raw_val)

fn w_small_array_get_unchecked(arr, i) (i64, i64) i64
  Tungsten.export!("w_small_array_get_unchecked")
  p = arr & -16
  __slots_load_raw_i64(p + 2, i, raw_load_i8(p, 0))

fn w_small_array_set_unchecked_i8(arr, idx_i8, raw_val) (i64, i64, i64) i64
  Tungsten.export!("w_small_array_set_unchecked_i8", "void(i64,i8,i64)")
  p = arr & -16
  __slots_store_raw(p + 2, idx_i8 & 0xFF, raw_load_i8(p, 0), raw_val)

fn w_small_array_get_unchecked_i8(arr, idx_i8) (i64, i64) i64
  Tungsten.export!("w_small_array_get_unchecked_i8", "i64(i64,i8)")
  p = arr & -16
  __slots_load_raw_i64(p + 2, idx_i8 & 0xFF, raw_load_i8(p, 0))

# ---- Float Conversions, Fused Pipelines, & Elementwise Operations ----

fn w_array_to_f64(arr) (i64) i64
  Tungsten.export!("w_array_to_f64")
  am = WArrayMetaView.at(__as_array_checked(arr))
  sz = am$size ## i64
  out = w_array_new_uninit_sized(-64, sz)
  dsl = WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64
  ssl = am$slots ## i64
  st_i = am$start ## i64
  eb = am$ebits ## i64
  if eb == -64
    if sz > 0
      memcpy(dsl, ssl + (st_i << 3), sz << 3)
    return out
  i = 0 ## i64
  while i < sz
    raw_store_f64(dsl, i << 3, __slots_load_f64(ssl, st_i + i, eb))
    i += 1
  out

fn w_array_to_f32(arr) (i64) i64
  Tungsten.export!("w_array_to_f32")
  am = WArrayMetaView.at(__as_array_checked(arr))
  sz = am$size ## i64
  out = w_array_new_uninit_sized(-32, sz)
  dsl = WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64
  ssl = am$slots ## i64
  st_i = am$start ## i64
  eb = am$ebits ## i64
  if eb == -32
    if sz > 0
      memcpy(dsl, ssl + (st_i << 2), sz << 2)
    return out
  i = 0 ## i64
  while i < sz
    raw_store_f32(dsl, i << 2, __slots_load_f64(ssl, st_i + i, eb) ## f32)
    i += 1
  out

fn w_f32_to_bf16_array(src_wv, dst_wv, len_wv) (i64, i64, i64) i64
  Tungsten.export!("w_f32_to_bf16_array")
  sa = WArrayMetaView.at(__as_array_checked(src_wv))
  da = WArrayMetaView.at(__as_array_checked(dst_wv))
  len = __wv_as_int(len_wv)
  if (da$size ## i64) < len
    da$size = len ## i32
  sp = (sa$slots ## i64) + ((sa$start ## i64) << 2)
  dp = (da$slots ## i64) + ((da$start ## i64) << 1)
  i = 0 ## i64
  while i < len
    raw_store_u16(dp, i << 1, __f64_to_bf16(raw_load_f32(sp, i << 2) ## f64) ## u16)
    i += 1
  0xFFFA_0000_0000_0001

fn w_f32_to_f16_array(src_wv, dst_wv, len_wv) (i64, i64, i64) i64
  Tungsten.export!("w_f32_to_f16_array")
  sa = WArrayMetaView.at(__as_array_checked(src_wv))
  da = WArrayMetaView.at(__as_array_checked(dst_wv))
  len = __wv_as_int(len_wv)
  if (da$size ## i64) < len
    da$size = len ## i32
  sp = (sa$slots ## i64) + ((sa$start ## i64) << 2)
  dp = (da$slots ## i64) + ((da$start ## i64) << 1)
  i = 0 ## i64
  while i < len
    raw_store_u16(dp, i << 1, __ll_f64_to_f16(raw_load_f32(sp, i << 2) ## f64) ## u16)
    i += 1
  0xFFFA_0000_0000_0001

fn w_elementwise_size_check(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_elementwise_size_check")
  la = WArrayMetaView.at(__as_array_checked(lhs))
  ra = WArrayMetaView.at(__as_array_checked(rhs))
  if la$size != ra$size
    w_raise_cstr_msg("DimensionError: array sizes do not match for elementwise operation")
  __wv_box_int(la$size ## i64)

fn w_fused_out_reuse_or_new(slot_ptr, element_bits, n) (i64, i64, i64) i64
  Tungsten.export!("w_fused_out_reuse_or_new", "i64(ptr,i64,i64)")
  # A previous output can back several overlapping inputs. Use the same
  # ownership and live-view guard as automatic reuse before resizing or writing.
  v = ptr_load_u64(slot_ptr) ## i64
  nv = w_fused_out_reuse_value_or_new(v, element_bits, n)
  if nv != v
    ptr_store_u64(slot_ptr, nv ## u64)
    w_gc_register_reuse_slot(slot_ptr)
  nv

fn w_fused_out_reuse_value_or_new(old_v, element_bits, n) (i64, i64, i64) i64
  Tungsten.export!("w_fused_out_reuse_value_or_new")
  sz = n < 0 ? 0 : n
  if old_v != 0 && __wv_is_array?(old_v)
    am = WArrayMetaView.at(__wv_arr_ptr(old_v))
    if (am$ebits ## i64) == element_bits && (am$flags & 100) == 0 && w_rt_array_has_views(old_v) == 0
      if (am$cap ## i64) < sz
        bytes = __array_byte_size(element_bits, sz)
        am$slots = __gc_buffer_resize(__gc_array_owner(__wv_arr_ptr(old_v)), am$slots ## i64, bytes > 0 ? bytes : 8) ## u64
        am$cap = sz ## i32
      am$start = 0
      am$size = sz ## i32
      return old_v
  w_array_new_uninit_sized(element_bits, sz)

fn w_fused_should_mt(n, work_class) (i64, i64) i64
  Tungsten.export!("w_fused_should_mt")
  tls = WArraysTlsView.at(__arr_tls())
  if tls$fused_depth > 0
    return 0
  st = WArraysStateView.at(__arr_state())
  thresh = work_class > 0 ? st$fused_heavy_mt_min : st$fused_mt_min
  n >= thresh ? 1 : 0

fn w_fused_parallel_run(fn_addr, blk, n, work_class) (i64, i64, i64, i64) i64
  Tungsten.export!("w_fused_parallel_run")
  if n <= 0
    return 0
  __ll_call_fn3(fn_addr, blk, 0, n)
  0

fn __elem_int_op(op, a, b) (i64, i64, i64) i64
  Tungsten.alwaysinline!
  if op == 0
    return a + b
  if op == 1
    return a - b
  if op == 2
    return a * b
  if op == 3
    # The fused loops (fuse_ew_emit_scalar in lowering/ops.w) give the same
    # results for these two divisions.
    if b == 0
      return 0
    if b == -1
      return 0 - a
    return a / b
  if op == 4
    return a | b
  if op == 5
    return a & b
  if op == 6
    return a ^ b
  op == 7 ? (a << (b & 63)) : (a >> (b & 63))

fn __elem_boxed_op(op, a, b) (i64, i64, i64) i64
  if op == 0
    return ccall_nobox("w_add", a, b) ## i64
  if op == 1
    return ccall_nobox("w_sub", a, b) ## i64
  if op == 2
    return ccall_nobox("w_mul", a, b) ## i64
  if op == 3
    return ccall_nobox("w_div", a, b) ## i64
  if op == 4
    return ccall_nobox("w_bit_or", a, b) ## i64
  if op == 5
    return ccall_nobox("w_bit_and", a, b) ## i64
  if op == 6
    return ccall_nobox("w_bit_xor", a, b) ## i64
  if op == 7
    return ccall_nobox("w_bit_shl", a, b) ## i64
  ccall_nobox("w_bit_shr", a, b) ## i64

# lhs op rhs for each element; a rhs that is not an array is used for every
# element. The result has lhs's element type and wraps to its width: the
# compiler gives the expression that type (infer_type in lowering/inference.w)
# and its fused loops store the same way.
fn __elem_binop_impl(slot_ptr, lhs, rhs, op) (i64, i64, i64, i64) i64
  la = WArrayMetaView.at(__as_array_checked(lhs))
  n = la$size ## i64
  leb = la$ebits ## i64
  rhs_array = __wv_is_array?(rhs)
  rsl = 0 ## i64
  rst = 0 ## i64
  reb = 0 ## i64
  if rhs_array
    ra = WArrayMetaView.at(__wv_arr_ptr(rhs))
    if n != ra$size
      w_raise_cstr_msg("DimensionError: array sizes do not match for elementwise operation")
    rsl = ra$slots ## i64
    rst = ra$start ## i64
    reb = ra$ebits ## i64
  # Boxed elements are computed by calls that can allocate, and elements
  # narrower than a byte are stored by updating one: both need cleared slots.
  out = 0 ## i64
  if slot_ptr != 0
    out = w_fused_out_reuse_or_new(slot_ptr, leb, n)
  elsif leb == 65 || __ebits_storage_bits(leb) < 8
    out = w_array_zeros(leb, n)
  else
    out = w_array_new_uninit_sized(leb, n)
  osl = WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64
  lsl = la$slots ## i64
  lst = la$start ## i64
  i = 0 ## i64
  if leb == 65
    while i < n
      boxed_l = __slots_load_decoded(lsl, lst + i, 65) ## i64
      boxed_r = rhs_array ? __slots_load_decoded(rsl, rst + i, reb) : rhs
      ptr_store_u64(osl, i << 3, __elem_boxed_op(op, boxed_l, boxed_r) ## u64)
      i += 1
    return out
  if __ebits_is_float?(leb)
    scalar = rhs_array ? ~0.0 : w_num_to_f64(rhs)
    if leb == -64 && op <= 3 && (!rhs_array || reb == -64)
      lp = lsl + (lst << 3)
      rp = rsl + (rst << 3)
      if op == 0
        while i < n
          raw_store_f64(osl, i << 3, raw_load_f64(lp, i << 3) + (rhs_array ? raw_load_f64(rp, i << 3) : scalar))
          i += 1
      elsif op == 1
        while i < n
          raw_store_f64(osl, i << 3, raw_load_f64(lp, i << 3) - (rhs_array ? raw_load_f64(rp, i << 3) : scalar))
          i += 1
      elsif op == 2
        while i < n
          raw_store_f64(osl, i << 3, raw_load_f64(lp, i << 3) * (rhs_array ? raw_load_f64(rp, i << 3) : scalar))
          i += 1
      else
        while i < n
          raw_store_f64(osl, i << 3, raw_load_f64(lp, i << 3) / (rhs_array ? raw_load_f64(rp, i << 3) : scalar))
          i += 1
      return out
    while i < n
      lv = __slots_load_f64(lsl, lst + i, leb)
      rv = rhs_array ? __slots_load_f64(rsl, rst + i, reb) : scalar
      res_d = ~0.0
      if op == 0
        res_d = lv + rv
      elsif op == 1
        res_d = lv - rv
      elsif op == 2
        res_d = lv * rv
      elsif op == 3
        res_d = lv / rv
      else
        res_d = __elem_int_op(op, lv ## i64, rv ## i64) ## f64
      __slots_store_f64(osl, i, leb, res_d)
      i += 1
    return out
  scalar_i = rhs_array ? 0 : w_to_i64(rhs)
  while i < n
    li = __slots_load_raw_i64(lsl, lst + i, leb)
    ri = rhs_array ? __slots_load_raw_i64(rsl, rst + i, reb) : scalar_i
    __slots_store_raw(osl, i, leb, __elem_int_op(op, li, ri))
    i += 1
  out

fn w_array_concat(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_array_concat")
  la = WArrayMetaView.at(__wv_arr_ptr(lhs))
  ra = WArrayMetaView.at(__wv_arr_ptr(rhs))
  ln = la$size ## i64
  rn = ra$size ## i64
  total = ln + rn
  if total > 2147483647
    w_raise_cstr_msg("array concat result exceeds INT32_MAX — use BigArray")
  out = w_array_new(65, total)
  oa = WArrayMetaView.at(__wv_arr_ptr(out))
  dst = oa$slots ## i64
  if la$ebits == 65
    if ln > 0
      memcpy(dst, (la$slots ## i64) + ((la$start ## i64) << 3), ln << 3)
  else
    i = 0
    while i < ln
      ptr_store_u64(dst, i << 3, w_array_get_i64(lhs, i) ## u64)
      i += 1
  if ra$ebits == 65
    if rn > 0
      memcpy(dst + (ln << 3), (ra$slots ## i64) + ((ra$start ## i64) << 3), rn << 3)
  else
    j = 0
    while j < rn
      ptr_store_u64(dst, (ln + j) << 3, w_array_get_i64(rhs, j) ## u64)
      j += 1
  oa$size = total ## i32
  out

fn w_array_add_elem(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_array_add_elem")
  __elem_binop_impl(0, lhs, rhs, 0)

fn w_array_sub_elem(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_array_sub_elem")
  __elem_binop_impl(0, lhs, rhs, 1)

fn w_array_mul_elem(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_array_mul_elem")
  __elem_binop_impl(0, lhs, rhs, 2)

fn w_array_div_elem(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_array_div_elem")
  __elem_binop_impl(0, lhs, rhs, 3)

fn w_array_bor_elem(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_array_bor_elem")
  __elem_binop_impl(0, lhs, rhs, 4)

fn w_array_band_elem(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_array_band_elem")
  __elem_binop_impl(0, lhs, rhs, 5)

fn w_array_bxor_elem(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_array_bxor_elem")
  __elem_binop_impl(0, lhs, rhs, 6)

fn w_array_shl_elem(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_array_shl_elem")
  __elem_binop_impl(0, lhs, rhs, 7)

fn w_array_shr_elem(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_array_shr_elem")
  __elem_binop_impl(0, lhs, rhs, 8)

fn w_array_add_elem_reuse(slot, lhs, rhs) (i64, i64, i64) i64
  Tungsten.export!("w_array_add_elem_reuse", "i64(ptr,i64,i64)")
  __elem_binop_impl(slot, lhs, rhs, 0)

fn w_array_sub_elem_reuse(slot, lhs, rhs) (i64, i64, i64) i64
  Tungsten.export!("w_array_sub_elem_reuse", "i64(ptr,i64,i64)")
  __elem_binop_impl(slot, lhs, rhs, 1)

fn w_array_mul_elem_reuse(slot, lhs, rhs) (i64, i64, i64) i64
  Tungsten.export!("w_array_mul_elem_reuse", "i64(ptr,i64,i64)")
  __elem_binop_impl(slot, lhs, rhs, 2)

fn w_array_div_elem_reuse(slot, lhs, rhs) (i64, i64, i64) i64
  Tungsten.export!("w_array_div_elem_reuse", "i64(ptr,i64,i64)")
  __elem_binop_impl(slot, lhs, rhs, 3)

fn w_array_bor_elem_reuse(slot, lhs, rhs) (i64, i64, i64) i64
  Tungsten.export!("w_array_bor_elem_reuse", "i64(ptr,i64,i64)")
  __elem_binop_impl(slot, lhs, rhs, 4)

fn w_array_band_elem_reuse(slot, lhs, rhs) (i64, i64, i64) i64
  Tungsten.export!("w_array_band_elem_reuse", "i64(ptr,i64,i64)")
  __elem_binop_impl(slot, lhs, rhs, 5)

fn w_array_bxor_elem_reuse(slot, lhs, rhs) (i64, i64, i64) i64
  Tungsten.export!("w_array_bxor_elem_reuse", "i64(ptr,i64,i64)")
  __elem_binop_impl(slot, lhs, rhs, 6)

fn w_array_shl_elem_reuse(slot, lhs, rhs) (i64, i64, i64) i64
  Tungsten.export!("w_array_shl_elem_reuse", "i64(ptr,i64,i64)")
  __elem_binop_impl(slot, lhs, rhs, 7)

fn w_array_shr_elem_reuse(slot, lhs, rhs) (i64, i64, i64) i64
  Tungsten.export!("w_array_shr_elem_reuse", "i64(ptr,i64,i64)")
  __elem_binop_impl(slot, lhs, rhs, 8)

# ---- Reductions, Linear Algebra, Complex Arrays, & Mat4/Vec4 ----

fn w_array_min_signed(arr) (i64) i64
  Tungsten.export!("w_array_min_signed")
  am = WArrayMetaView.at(__as_array_checked(arr))
  n = am$size ## i64
  if n == 0
    return 0
  sl = am$slots ## i64
  st_i = am$start ## i64
  eb = am$ebits ## i64
  best = __slots_load_raw_i64(sl, st_i, eb)
  i = 1 ## i64
  while i < n
    v = __slots_load_raw_i64(sl, st_i + i, eb)
    if v < best
      best = v
    i += 1
  w_int(best)

fn w_array_max_signed(arr) (i64) i64
  Tungsten.export!("w_array_max_signed")
  am = WArrayMetaView.at(__as_array_checked(arr))
  n = am$size ## i64
  if n == 0
    return 0
  sl = am$slots ## i64
  st_i = am$start ## i64
  eb = am$ebits ## i64
  best = __slots_load_raw_i64(sl, st_i, eb)
  i = 1 ## i64
  while i < n
    v = __slots_load_raw_i64(sl, st_i + i, eb)
    if v > best
      best = v
    i += 1
  w_int(best)

fn w_array_min_unsigned(arr) (i64) i64
  Tungsten.export!("w_array_min_unsigned")
  am = WArrayMetaView.at(__as_array_checked(arr))
  n = am$size ## i64
  if n == 0
    return 0
  sl = am$slots ## i64
  st_i = am$start ## i64
  eb = am$ebits ## i64
  best = __slots_load_raw_i64(sl, st_i, eb) ## u64
  i = 1 ## i64
  while i < n
    v = __slots_load_raw_i64(sl, st_i + i, eb) ## u64
    if v < best
      best = v
    i += 1
  w_u64(best)

fn w_array_max_unsigned(arr) (i64) i64
  Tungsten.export!("w_array_max_unsigned")
  am = WArrayMetaView.at(__as_array_checked(arr))
  n = am$size ## i64
  if n == 0
    return 0
  sl = am$slots ## i64
  st_i = am$start ## i64
  eb = am$ebits ## i64
  best = __slots_load_raw_i64(sl, st_i, eb) ## u64
  i = 1 ## i64
  while i < n
    v = __slots_load_raw_i64(sl, st_i + i, eb) ## u64
    if v > best
      best = v
    i += 1
  w_u64(best)

# Match the fused minimumNumber/maximumNumber reductions. An ordered
# value replaces a NaN seed. All-NaN inputs still produce NaN.
fn w_array_min_float(arr) (i64) i64
  Tungsten.export!("w_array_min_float")
  am = WArrayMetaView.at(__as_array_checked(arr))
  n = am$size ## i64
  if n == 0
    return 0
  sl = am$slots ## i64
  st_i = am$start ## i64
  eb = am$ebits ## i64
  best = __slots_load_f64(sl, st_i, eb)
  i = 1 ## i64
  while i < n
    v = __slots_load_f64(sl, st_i + i, eb)
    if best != best || v < best
      best = v
    i += 1
  w_float(best)

fn w_array_max_float(arr) (i64) i64
  Tungsten.export!("w_array_max_float")
  am = WArrayMetaView.at(__as_array_checked(arr))
  n = am$size ## i64
  if n == 0
    return 0
  sl = am$slots ## i64
  st_i = am$start ## i64
  eb = am$ebits ## i64
  best = __slots_load_f64(sl, st_i, eb)
  i = 1 ## i64
  while i < n
    v = __slots_load_f64(sl, st_i + i, eb)
    if best != best || v > best
      best = v
    i += 1
  w_float(best)

fn w_array_sum_signed(arr) (i64) i64
  Tungsten.export!("w_array_sum_signed")
  am = WArrayMetaView.at(__as_array_checked(arr))
  n = am$size ## i64
  sl = am$slots ## i64
  st_i = am$start ## i64
  eb = am$ebits ## i64
  lo = 0 ## u64
  hi = 0 ## i64
  i = 0 ## i64
  while i < n
    v = __slots_load_raw_i64(sl, st_i + i, eb)
    vu = v ## u64
    nlo = lo + vu
    carry = nlo < lo ? 1 : 0
    lo = nlo
    hi += (v < 0 ? -1 : 0) + carry
    i += 1
  w_bigint_from_i128_parts(lo ## i64, hi)

fn w_array_sum_unsigned(arr) (i64) i64
  Tungsten.export!("w_array_sum_unsigned")
  am = WArrayMetaView.at(__as_array_checked(arr))
  n = am$size ## i64
  sl = am$slots ## i64
  st_i = am$start ## i64
  eb = am$ebits ## i64
  lo = 0 ## u64
  hi = 0 ## u64
  i = 0 ## i64
  while i < n
    vu = __slots_load_raw_i64(sl, st_i + i, eb) ## u64
    nlo = lo + vu
    if nlo < lo
      hi += 1
    lo = nlo
    i += 1
  if hi == 0
    return w_u64(lo)
  w_bigint_from_i128_parts(lo ## i64, hi ## i64)

fn w_array_sum_float(arr) (i64) i64
  Tungsten.export!("w_array_sum_float")
  am = WArrayMetaView.at(__as_array_checked(arr))
  n = am$size ## i64
  sl = am$slots ## i64
  st_i = am$start ## i64
  eb = am$ebits ## i64
  if eb == -64
    p = sl + (st_i << 3)
    s0 = ~0.0
    s1 = ~0.0
    s2 = ~0.0
    s3 = ~0.0
    i = 0 ## i64
    while i + 4 <= n
      s0 += raw_load_f64(p, i << 3)
      s1 += raw_load_f64(p, (i + 1) << 3)
      s2 += raw_load_f64(p, (i + 2) << 3)
      s3 += raw_load_f64(p, (i + 3) << 3)
      i += 4
    acc = (s0 + s1) + (s2 + s3)
    while i < n
      acc += raw_load_f64(p, i << 3)
      i += 1
    return w_float(acc)
  acc = ~0.0
  i = 0 ## i64
  while i < n
    acc += __slots_load_f64(sl, st_i + i, eb)
    i += 1
  w_float(acc)

fn w_array_fastsum_float(arr) (i64) i64
  Tungsten.export!("w_array_fastsum_float")
  w_array_sum_float(arr)

fn w_array_sumsq_float(arr) (i64) i64
  Tungsten.export!("w_array_sumsq_float")
  am = WArrayMetaView.at(__as_array_checked(arr))
  n = am$size ## i64
  sl = am$slots ## i64
  st_i = am$start ## i64
  eb = am$ebits ## i64
  acc = ~0.0
  i = 0 ## i64
  while i < n
    v = __slots_load_f64(sl, st_i + i, eb)
    acc += v * v
    i += 1
  w_float(acc)

# Same proof as Cinder's emit_exact_groups. The seed is an integer in
# [0, 2^52), excluding negative zero. At most 2^20 rounded products of
# magnitude < 2^30 add at most 2^50 in absolute value. Every grouping is
# therefore exact if every product is integral. -1 encodes a NaN and can
# never be a successful result. No writes precede a failed check.
on arm64
  fn __asm_array_exact_dot(lhs, rhs, count, seed) (i64 i64 i64 i64) i64
    asm <<~ASM
      lsr x4, x3, #52
      cmp x4, #1075
      b.hs 2f
      fmov d0, x3
      frintn d1, d0
      fcmp d0, d1
      b.ne 2f
      mov x4, #0x41d0000000000000
      dup.2d v1, x4
      eor.16b v2, v2, v2
      eor.16b v3, v3, v3
    1:
      ldp q4, q5, [x0], #64
      ldp q16, q17, [x1], #64
      fmul.2d v4, v4, v16
      fmul.2d v5, v5, v17
      ldp q6, q7, [x0, #-32]
      ldp q18, q19, [x1, #-32]
      fmul.2d v6, v6, v18
      fmul.2d v7, v7, v19
      frintn.2d v16, v4
      frintn.2d v17, v5
      frintn.2d v18, v6
      frintn.2d v19, v7
      facgt.2d v20, v1, v4
      facgt.2d v21, v1, v5
      facgt.2d v22, v1, v6
      facgt.2d v23, v1, v7
      fcmeq.2d v16, v16, v4
      fcmeq.2d v17, v17, v5
      fcmeq.2d v18, v18, v6
      fcmeq.2d v19, v19, v7
      and.16b v20, v20, v21
      and.16b v22, v22, v23
      and.16b v16, v16, v17
      and.16b v18, v18, v19
      and.16b v20, v20, v22
      and.16b v16, v16, v18
      and.16b v16, v16, v20
      uminv.16b b16, v16
      fmov w4, s16
      cbz w4, 2f
      fadd.2d v4, v4, v6
      fadd.2d v5, v5, v7
      fadd.2d v2, v2, v4
      fadd.2d v3, v3, v5
      subs x2, x2, #8
      b.ne 1b
      fadd.2d v2, v2, v3
      faddp.2d d2, v2
      fadd d0, d0, d2
      fmov x0, d0
      ret
    2:
      mov x0, #-1
      ret
    ASM

fn w_array_try_exact_dot(lhs, rhs, first, last, seed) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_array_try_exact_dot")
  on arm64
    if first < 0 || first >= last || !__wv_is_array?(lhs) || !__wv_is_array?(rhs)
      return -1
    count = last - first
    if count < 32 || count > 1048576 || (count & 7) != 0
      return -1
    a = WArrayMetaView.at(__wv_arr_ptr(lhs))
    b = WArrayMetaView.at(__wv_arr_ptr(rhs))
    if a$ebits != -64 || b$ebits != -64 || last > a$size || last > b$size
      return -1
    ap = (a$slots ## i64) + (((a$start ## i64) + first) << 3)
    bp = (b$slots ## i64) + (((b$start ## i64) + first) << 3)
    return __asm_array_exact_dot(ap ## i64, bp ## i64, count ## i64, seed)
  -1

fn w_array_dot_float(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_array_dot_float")
  la = WArrayMetaView.at(__as_array_checked(lhs))
  ra = WArrayMetaView.at(__as_array_checked(rhs))
  if la$size != ra$size
    w_raise_cstr_msg("DimensionError: dot product requires equal lengths")
  n = la$size ## i64
  lsl = la$slots ## i64
  rsl = ra$slots ## i64
  lst = la$start ## i64
  rst = ra$start ## i64
  leb = la$ebits ## i64
  reb = ra$ebits ## i64
  acc = ~0.0
  i = 0 ## i64
  while i < n
    acc += __slots_load_f64(lsl, lst + i, leb) * __slots_load_f64(rsl, rst + i, reb)
    i += 1
  w_float(acc)

fn w_array_dot_i8(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_array_dot_i8")
  la = WArrayMetaView.at(__as_array_checked(lhs))
  ra = WArrayMetaView.at(__as_array_checked(rhs))
  if la$size != ra$size
    w_raise_cstr_msg("DimensionError: dot product requires equal lengths")
  n = la$size ## i64
  lp = (la$slots ## i64) + (la$start ## i64)
  rp = (ra$slots ## i64) + (ra$start ## i64)
  acc = 0 ## i64
  i = 0 ## i64
  while i < n
    acc += raw_load_i8(lp, i) * raw_load_i8(rp, i)
    i += 1
  w_int(acc)

fn w_array_matvec_i8(weights_v, x_v, rows_v, cols_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_array_matvec_i8")
  wa = WArrayMetaView.at(__as_array_checked(weights_v))
  xa = WArrayMetaView.at(__as_array_checked(x_v))
  rows = __wv_as_int(rows_v)
  cols = __wv_as_int(cols_v)
  out = w_array_new_uninit_sized(33, rows)
  op = WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64
  wp = (wa$slots ## i64) + (wa$start ## i64)
  xp = (xa$slots ## i64) + (xa$start ## i64)
  r = 0 ## i64
  while r < rows
    row_p = wp + r * cols
    acc = 0 ## i64
    c = 0 ## i64
    while c < cols
      acc += raw_load_i8(row_p, c) * raw_load_i8(xp, c)
      c += 1
    raw_store_u32(op, r << 2, acc ## u32)
    r += 1
  out

fn w_array_matmul_i8(lhs_v, rhs_v, m_v, k_v, n_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_array_matmul_i8")
  la = WArrayMetaView.at(__as_array_checked(lhs_v))
  ra = WArrayMetaView.at(__as_array_checked(rhs_v))
  m = __wv_as_int(m_v)
  k = __wv_as_int(k_v)
  n = __wv_as_int(n_v)
  out = w_array_zeros(33, m * n)
  op = WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64
  lp = (la$slots ## i64) + (la$start ## i64)
  rp = (ra$slots ## i64) + (ra$start ## i64)
  r = 0 ## i64
  while r < m
    kk = 0 ## i64
    while kk < k
      lv = raw_load_i8(lp, r * k + kk)
      if lv != 0
        rrow = rp + kk * n
        orow = op + ((r * n) << 2)
        c = 0 ## i64
        while c < n
          cur = raw_load_i32(orow, c << 2)
          raw_store_u32(orow, c << 2, (cur + lv * raw_load_i8(rrow, c)) ## u32)
          c += 1
      kk += 1
    r += 1
  out

fn w_array_cross_float(lhs, rhs) (i64, i64) i64
  Tungsten.export!("w_array_cross_float")
  la = WArrayMetaView.at(__as_array_checked(lhs))
  ra = WArrayMetaView.at(__as_array_checked(rhs))
  if la$size != 3 || ra$size != 3
    w_raise_cstr_msg("DimensionError: cross product requires 3-element arrays")
  lsl = la$slots ## i64
  rsl = ra$slots ## i64
  lst = la$start ## i64
  rst = ra$start ## i64
  leb = la$ebits ## i64
  reb = ra$ebits ## i64
  ax = __slots_load_f64(lsl, lst, leb)
  ay = __slots_load_f64(lsl, lst + 1, leb)
  az = __slots_load_f64(lsl, lst + 2, leb)
  bx = __slots_load_f64(rsl, rst, reb)
  by = __slots_load_f64(rsl, rst + 1, reb)
  bz = __slots_load_f64(rsl, rst + 2, reb)
  out = w_array_new_uninit_sized(-64, 3)
  op = WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64
  raw_store_f64(op, 0, ay * bz - az * by)
  raw_store_f64(op, 8, az * bx - ax * bz)
  raw_store_f64(op, 16, ax * by - ay * bx)
  out

fn w_array_scale_float(arr, scalar) (i64, i64) i64
  Tungsten.export!("w_array_scale_float")
  am = WArrayMetaView.at(__as_array_checked(arr))
  n = am$size ## i64
  eb = am$ebits ## i64
  sc = w_num_to_f64(scalar)
  out_eb = eb == -32 ? -32 : -64
  out = w_array_new_uninit_sized(out_eb, n)
  op = WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64
  sl = am$slots ## i64
  st_i = am$start ## i64
  i = 0 ## i64
  while i < n
    v = __slots_load_f64(sl, st_i + i, eb) * sc
    if out_eb == -32
      raw_store_f32(op, i << 2, v ## f32)
    else
      raw_store_f64(op, i << 3, v)
    i += 1
  out

fn w_array_scale_float_bang(arr, scalar) (i64, i64) i64
  Tungsten.export!("w_array_scale_float_bang")
  am = WArrayMetaView.at(__as_array_checked(arr))
  if (am$flags & 32) != 0
    w_frozen_array_error()
  n = am$size ## i64
  eb = am$ebits ## i64
  sc = w_num_to_f64(scalar)
  sl = am$slots ## i64
  st_i = am$start ## i64
  i = 0 ## i64
  while i < n
    __slots_store_wv(sl, st_i + i, eb, w_float(__slots_load_f64(sl, st_i + i, eb) * sc))
    i += 1
  arr

fn w_carr_mul_f64(a_v, b_v) (i64, i64) i64
  Tungsten.export!("w_carr_mul_f64")
  aa = WArrayMetaView.at(__as_array_checked(a_v))
  ba = WArrayMetaView.at(__as_array_checked(b_v))
  n2 = aa$size ## i64
  out = w_array_new_uninit_sized(-64, n2)
  op = WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64
  ap = (aa$slots ## i64) + ((aa$start ## i64) << 3)
  bp = (ba$slots ## i64) + ((ba$start ## i64) << 3)
  i = 0 ## i64
  while i + 1 < n2
    ar = raw_load_f64(ap, i << 3)
    ai = raw_load_f64(ap, (i + 1) << 3)
    br = raw_load_f64(bp, i << 3)
    bi = raw_load_f64(bp, (i + 1) << 3)
    raw_store_f64(op, i << 3, ar * br - ai * bi)
    raw_store_f64(op, (i + 1) << 3, ar * bi + ai * br)
    i += 2
  out

fn w_carr_conj_dot_f64(a_v, b_v) (i64, i64) i64
  Tungsten.export!("w_carr_conj_dot_f64")
  aa = WArrayMetaView.at(__as_array_checked(a_v))
  ba = WArrayMetaView.at(__as_array_checked(b_v))
  n2 = aa$size ## i64
  ap = (aa$slots ## i64) + ((aa$start ## i64) << 3)
  bp = (ba$slots ## i64) + ((ba$start ## i64) << 3)
  re = ~0.0
  im = ~0.0
  i = 0 ## i64
  while i + 1 < n2
    ar = raw_load_f64(ap, i << 3)
    ai = raw_load_f64(ap, (i + 1) << 3)
    br = raw_load_f64(bp, i << 3)
    bi = raw_load_f64(bp, (i + 1) << 3)
    re += ar * br + ai * bi
    im += ar * bi - ai * br
    i += 2
  out = w_array_new_uninit_sized(-64, 2)
  op = WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64
  raw_store_f64(op, 0, re)
  raw_store_f64(op, 8, im)
  out

fn w_carr_scale_f64(a_v, re_v, im_v) (i64, i64, i64) i64
  Tungsten.export!("w_carr_scale_f64")
  aa = WArrayMetaView.at(__as_array_checked(a_v))
  n2 = aa$size ## i64
  sr = w_num_to_f64(re_v)
  si = w_num_to_f64(im_v)
  out = w_array_new_uninit_sized(-64, n2)
  op = WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64
  ap = (aa$slots ## i64) + ((aa$start ## i64) << 3)
  i = 0 ## i64
  while i + 1 < n2
    ar = raw_load_f64(ap, i << 3)
    ai = raw_load_f64(ap, (i + 1) << 3)
    raw_store_f64(op, i << 3, ar * sr - ai * si)
    raw_store_f64(op, (i + 1) << 3, ar * si + ai * sr)
    i += 2
  out

fn __mat4_mul_one(ap, bp, cp) (i64, i64, i64) i64
  Tungsten.inline!
  col = 0 ## i64
  while col < 4
    bo = col << 4
    b0 = raw_load_f32(bp, bo)
    b1 = raw_load_f32(bp, bo + 4)
    b2 = raw_load_f32(bp, bo + 8)
    b3 = raw_load_f32(bp, bo + 12)
    row = 0 ## i64
    while row < 4
      r = raw_load_f32(ap, row << 2) * b0 + raw_load_f32(ap, 16 + (row << 2)) * b1 + raw_load_f32(ap, 32 + (row << 2)) * b2 + raw_load_f32(ap, 48 + (row << 2)) * b3
      raw_store_f32(cp, bo + (row << 2), r)
      row += 1
    col += 1
  0

fn w_mat4_mul_f32(a_wv, b_wv, c_wv) (i64, i64, i64) i64
  Tungsten.export!("w_mat4_mul_f32")
  aa = WArrayMetaView.at(__as_array_checked(a_wv))
  ba = WArrayMetaView.at(__as_array_checked(b_wv))
  ca = WArrayMetaView.at(__as_array_checked(c_wv))
  __mat4_mul_one((aa$slots ## i64) + ((aa$start ## i64) << 2), (ba$slots ## i64) + ((ba$start ## i64) << 2), (ca$slots ## i64) + ((ca$start ## i64) << 2))
  c_wv

fn w_mat4_mul_batch_f32(a_wv, b_wv, c_wv, count_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_mat4_mul_batch_f32")
  aa = WArrayMetaView.at(__as_array_checked(a_wv))
  ba = WArrayMetaView.at(__as_array_checked(b_wv))
  ca = WArrayMetaView.at(__as_array_checked(c_wv))
  cnt = __wv_as_int(count_v)
  ap = (aa$slots ## i64) + ((aa$start ## i64) << 2)
  bp = (ba$slots ## i64) + ((ba$start ## i64) << 2)
  cp = (ca$slots ## i64) + ((ca$start ## i64) << 2)
  i = 0 ## i64
  while i < cnt
    __mat4_mul_one(ap + (i << 6), bp + (i << 6), cp + (i << 6))
    i += 1
  c_wv

fn w_vec4_add_f32(a_wv, b_wv, out_wv) (i64, i64, i64) i64
  Tungsten.export!("w_vec4_add_f32")
  aa = WArrayMetaView.at(__as_array_checked(a_wv))
  ba = WArrayMetaView.at(__as_array_checked(b_wv))
  oa = WArrayMetaView.at(__as_array_checked(out_wv))
  ap = (aa$slots ## i64) + ((aa$start ## i64) << 2)
  bp = (ba$slots ## i64) + ((ba$start ## i64) << 2)
  op = (oa$slots ## i64) + ((oa$start ## i64) << 2)
  raw_store_f32(op, 0, raw_load_f32(ap, 0) + raw_load_f32(bp, 0))
  raw_store_f32(op, 4, raw_load_f32(ap, 4) + raw_load_f32(bp, 4))
  raw_store_f32(op, 8, raw_load_f32(ap, 8) + raw_load_f32(bp, 8))
  raw_store_f32(op, 12, raw_load_f32(ap, 12) + raw_load_f32(bp, 12))
  out_wv

fn w_vec4_mul_f32(a_wv, b_wv, out_wv) (i64, i64, i64) i64
  Tungsten.export!("w_vec4_mul_f32")
  aa = WArrayMetaView.at(__as_array_checked(a_wv))
  ba = WArrayMetaView.at(__as_array_checked(b_wv))
  oa = WArrayMetaView.at(__as_array_checked(out_wv))
  ap = (aa$slots ## i64) + ((aa$start ## i64) << 2)
  bp = (ba$slots ## i64) + ((ba$start ## i64) << 2)
  op = (oa$slots ## i64) + ((oa$start ## i64) << 2)
  raw_store_f32(op, 0, raw_load_f32(ap, 0) * raw_load_f32(bp, 0))
  raw_store_f32(op, 4, raw_load_f32(ap, 4) * raw_load_f32(bp, 4))
  raw_store_f32(op, 8, raw_load_f32(ap, 8) * raw_load_f32(bp, 8))
  raw_store_f32(op, 12, raw_load_f32(ap, 12) * raw_load_f32(bp, 12))
  out_wv

fn w_vec4_dot_f32(a_wv, b_wv) (i64, i64) i64
  Tungsten.export!("w_vec4_dot_f32")
  aa = WArrayMetaView.at(__as_array_checked(a_wv))
  ba = WArrayMetaView.at(__as_array_checked(b_wv))
  ap = (aa$slots ## i64) + ((aa$start ## i64) << 2)
  bp = (ba$slots ## i64) + ((ba$start ## i64) << 2)
  d = (raw_load_f32(ap, 0) * raw_load_f32(bp, 0) + raw_load_f32(ap, 4) * raw_load_f32(bp, 4) + raw_load_f32(ap, 8) * raw_load_f32(bp, 8) + raw_load_f32(ap, 12) * raw_load_f32(bp, 12)) ## f64
  w_float(d)

fn w_probe_counter_add(slot_v, delta_v) (i64, i64) i64
  Tungsten.export!("w_probe_counter_add")
  s = __wv_is_int?(slot_v) ? __wv_as_int(slot_v) : slot_v
  d = __wv_is_int?(delta_v) ? __wv_as_int(delta_v) : delta_v
  if s >= 0 && s < 16
    st = WArraysStateView.at(__arr_state())
    st$probe_counters[s] = st$probe_counters[s] + d
  0

fn w_probe_counter_take(slot_v) (i64) i64
  Tungsten.export!("w_probe_counter_take")
  s = __wv_is_int?(slot_v) ? __wv_as_int(slot_v) : slot_v
  if s >= 0 && s < 16
    st = WArraysStateView.at(__arr_state())
    cur = st$probe_counters[s]
    st$probe_counters[s] = 0
    return w_int(cur)
  0xFFFA_0000_0000_0000

# ---- Transcendental Elementwise Math (cos/sin/sqrt/exp/log/tan) ----

fn __ll_libm_unary(x, op) (f64, i64) f64
  if op == 0
    return __rt_cos_f64(x)
  if op == 1
    return __rt_sin_f64(x)
  if op == 2
    return x.sqrt
  if op == 3
    return __rt_exp_f64(x)
  if op == 4
    return __rt_log_f64(x)
  __rt_tan_f64(x)

fn __arr_math_unary(arr, op) (i64, i64) i64
  am = WArrayMetaView.at(__as_array_checked(arr))
  n = am$size ## i64
  eb = am$ebits ## i64
  out_eb = eb == -32 ? -32 : -64
  out = w_array_new_uninit_sized(out_eb, n)
  op_ptr = WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64
  sl = am$slots ## i64
  st_i = am$start ## i64
  i = 0 ## i64
  while i < n
    r = __ll_libm_unary(__slots_load_f64(sl, st_i + i, eb), op)
    if out_eb == -32
      raw_store_f32(op_ptr, i << 2, r ## f32)
    else
      raw_store_f64(op_ptr, i << 3, r)
    i += 1
  out

fn w_array_cos_signed(arr) (i64) i64
  Tungsten.export!("w_array_cos_signed")
  __arr_math_unary(arr, 0)

fn w_array_cos_unsigned(arr) (i64) i64
  Tungsten.export!("w_array_cos_unsigned")
  __arr_math_unary(arr, 0)

fn w_array_cos_float(arr) (i64) i64
  Tungsten.export!("w_array_cos_float")
  __arr_math_unary(arr, 0)

fn w_array_sin_signed(arr) (i64) i64
  Tungsten.export!("w_array_sin_signed")
  __arr_math_unary(arr, 1)

fn w_array_sin_unsigned(arr) (i64) i64
  Tungsten.export!("w_array_sin_unsigned")
  __arr_math_unary(arr, 1)

fn w_array_sin_float(arr) (i64) i64
  Tungsten.export!("w_array_sin_float")
  __arr_math_unary(arr, 1)

fn w_array_sqrt_signed(arr) (i64) i64
  Tungsten.export!("w_array_sqrt_signed")
  __arr_math_unary(arr, 2)

fn w_array_sqrt_unsigned(arr) (i64) i64
  Tungsten.export!("w_array_sqrt_unsigned")
  __arr_math_unary(arr, 2)

fn w_array_sqrt_float(arr) (i64) i64
  Tungsten.export!("w_array_sqrt_float")
  __arr_math_unary(arr, 2)

fn w_array_exp_signed(arr) (i64) i64
  Tungsten.export!("w_array_exp_signed")
  __arr_math_unary(arr, 3)

fn w_array_exp_unsigned(arr) (i64) i64
  Tungsten.export!("w_array_exp_unsigned")
  __arr_math_unary(arr, 3)

fn w_array_exp_float(arr) (i64) i64
  Tungsten.export!("w_array_exp_float")
  __arr_math_unary(arr, 3)

fn w_array_log_signed(arr) (i64) i64
  Tungsten.export!("w_array_log_signed")
  __arr_math_unary(arr, 4)

fn w_array_log_unsigned(arr) (i64) i64
  Tungsten.export!("w_array_log_unsigned")
  __arr_math_unary(arr, 4)

fn w_array_log_float(arr) (i64) i64
  Tungsten.export!("w_array_log_float")
  __arr_math_unary(arr, 4)

fn w_array_tan_signed(arr) (i64) i64
  Tungsten.export!("w_array_tan_signed")
  __arr_math_unary(arr, 5)

fn w_array_tan_unsigned(arr) (i64) i64
  Tungsten.export!("w_array_tan_unsigned")
  __arr_math_unary(arr, 5)

fn w_array_tan_float(arr) (i64) i64
  Tungsten.export!("w_array_tan_float")
  __arr_math_unary(arr, 5)
