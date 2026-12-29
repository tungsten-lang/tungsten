# NaN-boxing WValue predicates, wyhash64, equality, ordering, public hash,
# exact numeric tower dispatch, freeze/frozen?, and unboxed numeric casts.

+ WObjectMetaView
  - data (raw)
    u16 class_id
    u8  ivar_count
    u8  flags
    u8[3] _pad
    u8  gc_flags

+ WClosureMetaView
  - data (raw)
    u64 fn_ptr
    u64 captures
    i32 capture_count
    i32 arity
    i32 param_count
    u8  gc_flags

+ WStringMetaView
  - data (raw)
    u64 cached_hash
    u32 len_flags
    u8  hash_ready
    u8  gc_flags
    u8  cap_hint
    u8  _pad

+ WBigIntMetaView
  - data (raw)
    u8    type
    u8    shared
    u8    alloc_src
    u8    pool_bucket
    i32   size
    u32   cap
    u32   _pad2

+ WArrayMetaView
  - data (raw)
    u8  flags
    i8  ebits
    u8  encoding_id
    u8  gc_flags
    i32 start
    i32 size
    i32 cap
    u64 slots

+ WHashMetaView
  - data (raw)
    u32 count
    u32 cap
    u8  flags
    u8  iter_depth
    u8  gc_flags
    u8  dir_shift  # Shift in bits 0..5. Bit 7 permits ambiguous slots. 64 selects paired slots.
    u32 used
    u64 keys
    u64 values
    u64 index

+ WDomainHeapView
  - data (raw)
    u8    domain_type
    u8    domain_flags
    u8[6] _pad
    i64   sig
    i32   scale
    i32   extra
    i64   extra2

# ---- Fast Inline NaN-Box Predicates & Boxers ----

fn __wv_hi16(v) (i64) u64
  Tungsten.alwaysinline!
  (v ## u64) >> 48

fn __wv_is_int?(v) (i64) bool
  Tungsten.alwaysinline!
  (((v ## u64) >> 48) == 0xFFFA)

fn __wv_as_int(v) (i64) i64
  Tungsten.alwaysinline!
  (v << 16) >> 16

fn __wv_box_int(n) (i64) i64
  Tungsten.alwaysinline!
  0xFFFA_0000_0000_0000 | (n & 0xFFFF_FFFF_FFFF)

fn __wv_int(n) (i64) i64
  Tungsten.alwaysinline!
  __wv_box_int(n)

fn __wv_is_double?(v) (i64) bool
  Tungsten.alwaysinline!
  (((v ## u64) - 0x0001_0000_0000_0000) <= 0xFFF0_0000_0000_0000)

fn __wv_unbox_f64(v) (i64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(((v ## u64) - 0x0001_0000_0000_0000) ## i64)

fn __wv_box_f64(d) (f64) i64
  Tungsten.alwaysinline!
  bits = raw_f64_to_bits(d) ## u64
  if ((bits & 0x7FF0_0000_0000_0000) == 0x7FF0_0000_0000_0000) && ((bits & 0x000F_FFFF_FFFF_FFFF) != 0)
    bits = 0x7FF8_0000_0000_0000
  ((bits + 0x0001_0000_0000_0000) ## i64)

fn __wv_box_double(d) (f64) i64
  Tungsten.alwaysinline!
  __wv_box_f64(d)

fn __wv_float(d) (f64) i64
  Tungsten.alwaysinline!
  __wv_box_f64(d)

fn __wv_is_mmap?(v) (i64) bool
  Tungsten.alwaysinline!
  ((v ## u64) & 0xFFFF_0000_0000_000F) == 0 && (v ## u64) >= 16 && raw_load_u8(v & -16) == 17

fn __wv_is_obj?(v) (i64) bool
  Tungsten.alwaysinline!
  (((v ## u64) >> 48) == 0) && ((v ## u64) >= 16)

fn __wv_ptr(v) (i64) i64
  Tungsten.alwaysinline!
  v & -16

fn __wv_subtag(v) (i64) i64
  Tungsten.alwaysinline!
  v & 15

fn __wv_is_instance?(v) (i64) bool
  Tungsten.alwaysinline!
  ((v ## u64) & 0xFFFF_0000_0000_000F) == 4 && (v ## u64) >= 16

fn __wv_is_hash?(v) (i64) bool
  Tungsten.alwaysinline!
  ((v ## u64) & 0xFFFF_0000_0000_000F) == 5

fn __wv_is_closure?(v) (i64) bool
  Tungsten.alwaysinline!
  ((v ## u64) & 0xFFFF_0000_0000_000F) == 6

fn __wv_is_small_array?(v) (i64) bool
  Tungsten.alwaysinline!
  ((v ## u64) & 0xFFFF_0000_0000_000F) == 9

# A Range that fits a packed value (w_range_make in numtheory_aks.w).
fn __wv_is_range?(v) (i64) bool
  Tungsten.alwaysinline!
  ((v ## u64) >> 43) == 0x1F_FFDF

fn __wv_is_big_array?(v) (i64) bool
  Tungsten.alwaysinline!
  ((v ## u64) & 0xFFFF_0000_0000_000F) == 0 && (v ## u64) >= 16 && raw_load_u8(v & -16) == 18

fn __wv_is_array?(v) (i64) bool
  Tungsten.alwaysinline!
  (((v ## u64) >> 48) == 0xFFF4)

fn __wv_arr_ptr(v) (i64) i64
  Tungsten.alwaysinline!
  v & 0x0000_FFFF_FFFF_FFF0

fn __wv_is_socket?(v) (i64) bool
  Tungsten.alwaysinline!
  ((v ## u64) & 0xFFFF_0000_0000_000F) == 10 && (v ## u64) >= 16

fn __wv_is_strbuf?(v) (i64) bool
  Tungsten.alwaysinline!
  ((v ## u64) & 0xFFFF_0000_0000_000F) == 11

fn __wv_is_class?(v) (i64) bool
  Tungsten.alwaysinline!
  ((v ## u64) & 0xFFFF_0000_0000_000F) == 12

fn __wv_is_rope?(v) (i64) bool
  Tungsten.alwaysinline!
  if ((v ## u64) & 0xFFFF_0000_0000_000F) != 0 || (v ## u64) < 16
    return false
  raw_load_u8(v & -16) == 9

fn __wv_is_stringy?(v) (i64) bool
  Tungsten.alwaysinline!
  (((v ## u64) >> 48) == 0xFFF9)

fn __wv_is_string?(v) (i64) bool
  Tungsten.alwaysinline!
  ((v ## u64) & 0xFFFF_0000_0000_0001) == 0xFFF9_0000_0000_0000

fn __wv_is_symbol?(v) (i64) bool
  Tungsten.alwaysinline!
  ((v ## u64) & 0xFFFF_0000_0000_0001) == 0xFFF9_0000_0000_0001

fn __wv_is_bigint?(v) (i64) bool
  Tungsten.alwaysinline!
  (((v ## u64) >> 48) == 0xFFFB) && (((v ## u64) & 0xFFFF_FFFF_FFF8) != 0)

fn __wv_bigint_ptr(v) (i64) i64
  Tungsten.alwaysinline!
  v & 0x0000_FFFF_FFFF_FFFE

fn __wv_node_kind(v) (i64) i64
  Tungsten.alwaysinline!
  u = v ## u64
  if (u & 0x1000_0000_0000) != 0
    return ((u >> 39) & 0x1F) ## i64
  ((u >> 36) & 0xFF) ## i64

fn __wv_is_wire?(v) (i64) bool
  Tungsten.alwaysinline!
  (((v ## u64) & 0xFFFF_F040_0000_0000) == 0xFFFE_7040_0000_0000)

fn __wv_is_wire_seq?(v) (i64) bool
  Tungsten.alwaysinline!
  __wv_is_wire?(v) && ((((v ## u64) >> 29) & 0x1FF) == 267)

fn __wv_is_node?(v) (i64) bool
  Tungsten.alwaysinline!
  (((v ## u64) >> 45) == 0x7FFF3) && !__wv_is_wire?(v)

fn __wv_is_body?(v) (i64) bool
  Tungsten.alwaysinline!
  (((v ## u64) >> 45) == 0x7FFF6)

fn __wv_is_location?(v) (i64) bool
  Tungsten.alwaysinline!
  (((v ## u64) >> 45) == 0x7FFF7) && ((((v ## u64) >> 43) & 3) != 3)

fn __wv_sso_sym1(c0) (u64) i64
  Tungsten.alwaysinline!
  (0xFFF9_0000_0000_0003 | (c0 << 4)) ## i64

fn __wv_sso_sym2(c0, c1) (u64, u64) i64
  Tungsten.alwaysinline!
  (0xFFF9_0000_0000_0005 | (c0 << 4) | (c1 << 12)) ## i64

fn __wv_sso_sym3(c0, c1, c2) (u64, u64, u64) i64
  Tungsten.alwaysinline!
  (0xFFF9_0000_0000_0007 | (c0 << 4) | (c1 << 12) | (c2 << 20)) ## i64

fn __wv_sso_sym4(c0, c1, c2, c3) (u64, u64, u64, u64) i64
  Tungsten.alwaysinline!
  (0xFFF9_0000_0000_0009 | (c0 << 4) | (c1 << 12) | (c2 << 20) | (c3 << 28)) ## i64

# ---- Wyhash64 & Fast Hash Key Primitives ----

fn __wymix(a, b) (u64, u64) u64
  Tungsten.alwaysinline!
  lo = a * b
  hi = mulhi(a, b)
  lo ^ hi

fn __wyr3(p, k) (i64, u64) u64
  Tungsten.alwaysinline!
  b0 = raw_load_u8(p) ## u64
  b1 = raw_load_u8(p, (k >> 1) ## i64) ## u64
  b2 = raw_load_u8(p, (k - 1) ## i64) ## u64
  (b0 << 16) | (b1 << 8) | b2

fn w_rt_hash_wyhash(data, len_in) (i64, i64) u64
  Tungsten.export!("w_rt_hash_wyhash")
  Tungsten.inline!
  len = len_in ## u64
  s1 = 0xE703_7ED1_A0B4_28DB ## u64
  s2 = 0x8EBC_6AF0_9C88_C6E3 ## u64
  s3 = 0x5899_65CC_7537_4CC3 ## u64
  seed = 0x1234_5678_90AB_CDEF ## u64
  a = 0 ## u64
  b = 0 ## u64
  p = data
  if len <= 16
    if len >= 4
      d = ((len >> 3) << 2) ## i64
      a = ((raw_load_u32(p) ## u64) << 32) | (raw_load_u32(p, d) ## u64)
      b = ((raw_load_u32(p, (len - 4) ## i64) ## u64) << 32) | (raw_load_u32(p, ((len - 4) ## i64) - d) ## u64)
    elsif len > 0
      a = __wyr3(p, len)
  else
    i = len
    if i > 48
      s0v = seed
      s1v = seed
      s2v = seed
      while i > 48
        s0v = __wymix((raw_load_u64(p) ## u64) ^ s1, (raw_load_u64(p, 8) ## u64) ^ s0v)
        s1v = __wymix((raw_load_u64(p, 16) ## u64) ^ s2, (raw_load_u64(p, 24) ## u64) ^ s1v)
        s2v = __wymix((raw_load_u64(p, 32) ## u64) ^ s3, (raw_load_u64(p, 40) ## u64) ^ s2v)
        p += 48
        i -= 48
      seed = s0v ^ s1v ^ s2v
    while i > 16
      seed = __wymix((raw_load_u64(p) ## u64) ^ s1, (raw_load_u64(p, 8) ## u64) ^ seed)
      i -= 16
      p += 16
    a = raw_load_u64(p, (i - 16) ## i64) ## u64
    b = raw_load_u64(p, (i - 8) ## i64) ## u64
  __wymix(s1 ^ len, __wymix(a ^ s1, b ^ seed))

fn __splitmix64(x_in) (u64) u64
  Tungsten.alwaysinline!
  x = (x_in ^ (x_in >> 30)) * 0xBF58_476D_1CE4_E5B9
  x = (x ^ (x >> 27)) * 0x94D0_49BB_1331_11EB
  x ^ (x >> 31)

fn w_rt_heap_string_wyhash(ws_ptr) (i64) u64
  Tungsten.export!("w_rt_heap_string_wyhash")
  Tungsten.inline!
  ws = WStringMetaView.at(ws_ptr)
  if (raw_atomic_load_u32(ws_ptr + 12) & 0xFF) != 0
    ch = raw_atomic_load_u64(ws_ptr)
    if ch != 0
      return ch
  len = (ws$len_flags & 0x7FFF_FFFF) ## i64
  h = w_rt_hash_wyhash(ws_ptr + 16, len)
  if h == 0
    h = 1
  raw_atomic_store_u64(ws_ptr, h)
  # Store hash_ready = 1 without clobbering gc_flags/cap_hint
  raw_store_u8(ws_ptr, 12, 1)
  h

fn __hash_value_slow(val) (i64) u64
  Tungsten.noinline!
  if __wv_is_stringy?(val)
    mode = ((val ## u64) >> 1) & 7
    sym_mix = ((val & 1) != 0 ? 0x9E37_79B9_7F4A_7C15 : 0) ## u64
    if mode <= 5
      return __splitmix64(val ## u64)
    if mode == 6
      idx = ((val ## u64) >> 4) & 0xFFFFFF
      st = WRtCoreState.at(__rt_state())
      sh = st$slab_hashes ## i64
      if sh != 0
        ch = ptr_load_u64(sh, (idx << 3) ## i64)
        if ch != 0
          return ch ^ sym_mix
      base = ptr_load_u64(ccall_nobox("__rt_string_slab_addr")) ## i64
      slot = base + ((idx << 5) ## i64)
      slen = (((val ## u64) >> 28) & 63) ## i64
      if slen == 0
        slen = raw_load_u8(slot, 1) ## i64
      h = w_rt_hash_wyhash(slot + 2, slen)
      if sh != 0 && h != 0
        ptr_store_u64(sh, (idx << 3) ## i64, h)
      return h ^ sym_mix
    ws_ptr = val & 0x0000_FFFF_FFFF_FFF0
    return w_rt_heap_string_wyhash(ws_ptr) ^ sym_mix
  if __wv_is_rope?(val)
    return __hash_value_slow(w_rope_flatten(val))
  if __wv_is_double?(val)
    d = __wv_unbox_f64(val)
    if d != d
      return __splitmix64(0xFFF8_0000_0000_0000)
    if d == ~0.0
      return __splitmix64(0xFFFA_0000_0000_0000)
    iv = d ## i64
    if (iv ## f64) == d && iv >= -140737488355328 && iv <= 140737488355327
      return __splitmix64((0xFFFA_0000_0000_0000 | (iv & 0xFFFF_FFFF_FFFF)) ## u64)
    return __splitmix64(raw_f64_to_bits(d) ## u64)
  if __wv_is_bigint?(val)
    return (w_bigint_hash_extern(val) ## u64)
  dom_h = ccall_nobox("w_rt_domain_hash_u64", val) ## u64
  if dom_h != 0
    return dom_h
  __splitmix64(val ## u64)

fn w_rt_hash_value_fast(val) (i64) u64
  Tungsten.alwaysinline!
  hi = (val ## u64) >> 48
  if hi == 0xFFFA
    return __splitmix64(val ## u64)
  if hi == 0xFFF9 && (((val ## u64) >> 1) & 7) <= 5
    return __splitmix64(val ## u64)
  __hash_value_slow(val)

fn w_rt_hash_value(val) (i64) u64
  Tungsten.export!("w_rt_hash_value")
  w_rt_hash_value_fast(val)

fn __public_hash_u64(val, depth) (i64, i64) u64
  if depth > 64
    return 0xBB67_AE85_84CA_A73B
  if __wv_is_array?(val)
    ap = __wv_arr_ptr(val)
    am = WArrayMetaView.at(ap)
    n = am$size ## i64
    acc = __splitmix64((n ## u64) ^ 0x243F_6A88_85A3_08D3)
    i = 0
    while i < n
      elt = am$ebits == 65 ? (ptr_load_u64(am$slots ## i64, ((am$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(ap, i)
      eh = __public_hash_u64(elt, depth + 1)
      acc = __splitmix64(acc ^ eh ^ ((i ## u64) * 0x9E37_79B9_7F4A_7C15))
      i += 1
    return acc
  if __wv_is_hash?(val)
    hm = WHashMetaView.at(val & -16)
    used = hm$used ## i64
    keys = hm$keys ## i64
    vals = hm$values ## i64
    sum = 0 ## u64
    xors = 0 ## u64
    i = 0
    while i < used
      k = ptr_load_u64(keys, i << 3) ## i64
      if k != 4
        kh = w_rt_hash_value_fast(k)
        vh = __public_hash_u64(ptr_load_u64(vals, i << 3) ## i64, depth + 1)
        pair = __splitmix64(kh ^ ((vh << 1) | (vh >> 63)) ^ 0x1319_8A2E_0370_7344)
        rot = pair & 31
        sum += pair
        xors ^= (pair << rot) | (pair >> ((64 - rot) & 63))
      i += 1
    return __splitmix64(sum ^ xors ^ (hm$count ## u64) ^ 0xA409_3822_299F_31D0)
  # An object inside a container counts with its class's own hash.
  if __wv_is_instance?(val)
    hv = ccall_nobox("w_rt_instance_custom_hash", val)
    if hv != 4 && __wv_is_int?(hv)
      return __splitmix64(hv ## u64)
  w_rt_hash_value_fast(val)

fn w_public_hash(val) (i64) i64
  Tungsten.export!("w_public_hash")
  h = __public_hash_u64(val, 0)
  (0xFFFA_0000_0000_0000 | (h & 0x7FFF_FFFF_FFFF)) ## i64

# ---- Unboxed Casts & Numeric Coercions ----

fn w_int(n) (i64) i64
  Tungsten.export!("w_int")
  Tungsten.alwaysinline!
  if n >= -140737488355328 && n <= 140737488355327
    return 0xFFFA_0000_0000_0000 | (n & 0xFFFF_FFFF_FFFF)
  w_bigint_from_i128_parts(n, n >> 63)

fn w_u64(n) (u64) i64
  Tungsten.export!("w_u64")
  Tungsten.alwaysinline!
  if n <= 0x7FFF_FFFF_FFFF
    return (0xFFFA_0000_0000_0000 | n) ## i64
  w_bigint_from_i128_parts(n ## i64, 0)

fn w_to_i64(v) (i64) i64
  Tungsten.export!("w_to_i64")
  Tungsten.alwaysinline!
  if __wv_is_int?(v)
    return (v << 16) >> 16
  __to_i64_slow(v)

fn __to_i64_slow(v) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  if __wv_is_bigint?(v)
    bp = (v & 0xFFFF_FFFF_FFF8)
    bm = WBigIntMetaView.at(bp)
    sz = bm$size ## i64
    if (v & 1) != 0
      sz = -sz
    if sz == 0
      return 0
    limb0 = ptr_load_u64(bp, 16)
    if sz < 0
      return ((0 ## u64) - limb0) ## i64
    return limb0 ## i64
  if v == 2
    return 1
  if v == 1
    return 0
  if __wv_is_double?(v)
    return (__wv_unbox_f64(v)) ## i64
  if v == 0
    return 0
  w_to_i64(ccall_nobox("w_fraction_to_int", v) ## i64)

# An integer that compiled code needs as a machine word: a typed parameter, a
# slot of an integer array. Unlike an explicit `## i64`, it converts nothing.
fn w_expect_i64(v) (i64) i64
  Tungsten.export!("w_expect_i64")
  Tungsten.cold!
  Tungsten.noinline!
  if __wv_is_int?(v) || __wv_is_bigint?(v)
    return w_to_i64(v)
  found = __wv_is_double?(v) ? wvalue_bits("double") : ccall_nobox("w_type_name", v) ## i64
  message = ccall_nobox("w_str_concat", wvalue_bits("expected int, got "), found) ## i64
  w_raise_error_named(w_rt_as_str(wvalue_bits("TypeError")), w_rt_as_str(message))
  0

fn w_cast_i64(v) (i64) i64
  Tungsten.export!("w_cast_i64")
  Tungsten.alwaysinline!
  w_to_i64(v)

fn w_to_u64(v) (i64) u64
  Tungsten.export!("w_to_u64")
  Tungsten.alwaysinline!
  if __wv_is_int?(v)
    return (((v << 16) >> 16) ## u64)
  if __wv_is_bigint?(v)
    bp = (v & 0xFFFF_FFFF_FFF8)
    bm = WBigIntMetaView.at(bp)
    sz = bm$size ## i64
    if (v & 1) != 0
      sz = -sz
    if sz == 0
      return 0 ## u64
    limb0 = ptr_load_u64(bp, 16)
    if sz < 0
      return (0 ## u64) - limb0
    return limb0
  if v == 2
    return 1 ## u64
  if __wv_is_double?(v)
    return (__wv_unbox_f64(v)) ## u64
  w_to_i64(v) ## u64

fn w_float(d) (f64) i64
  Tungsten.export!("w_float", "i64(double)")
  Tungsten.alwaysinline!
  __wv_box_f64(d)

fn w_num_to_f64(v) (i64) f64
  Tungsten.export!("w_num_to_f64", "double(i64)")
  Tungsten.alwaysinline!
  if __wv_is_double?(v)
    return __wv_unbox_f64(v)
  if __wv_is_int?(v)
    return ((v << 16) >> 16) ## f64
  __num_to_f64_slow(v)

fn __num_to_f64_slow(v) (i64) f64
  Tungsten.cold!
  Tungsten.noinline!
  if __wv_is_bigint?(v)
    return w_bigint_to_double_extern(v)
  raw_bits_to_f64(ccall_nobox("w_rt_as_numeric_double_bits", v) ## u64)

fn w_num_to_float(v) (i64) i64
  Tungsten.export!("w_num_to_float")
  Tungsten.alwaysinline!
  if __wv_is_double?(v)
    return v
  __wv_box_f64(w_num_to_f64(v))

fn w_bool(cond) (i64) i64
  Tungsten.export!("w_bool")
  Tungsten.alwaysinline!
  cond != 0 ? 2 : 1

fn w_nil() i64
  Tungsten.export!("w_nil")
  Tungsten.alwaysinline!
  0

fn w_truthy(v) (i64) i64
  Tungsten.export!("w_truthy")
  Tungsten.alwaysinline!
  (v ## u64) > 1 ? 1 : 0

# ---- Dispatch Key & Type Name ----

fn __dispatch_key_inline(v) (i64) u64
  Tungsten.alwaysinline!
  u = v ## u64
  if u < 16
    return u == 0 ? 0xF0 : 0
  hi = u >> 48
  if hi == 0xFFF4
    return 0x0A
  if hi == 0
    sub = u & 15
    if sub == 5
      return 5
    if sub == 4
      return 0x1_0000_0000 | (ptr_load_u16(v & -16) ## u64)
    if sub == 12
      return 0x2_0000_0000 | (ptr_load_u16((v & -16) + 16) ## u64)
    if sub == 0
      return 0x80 | (raw_load_u8(v & -16) ## u64)
    if sub == 15
      dt = raw_load_u8(v & -16) ## u64
      if dt == 4
        return 0xE2
      if dt == 1
        return 0xC0
      if dt == 2
        return 0xC1
      return 0xFD
    if sub == 10
      return 0x83
    return sub
  if hi == 0xFFFE
    sub3 = (u >> 45) & 7
    if sub3 == 3
      if __wv_is_wire?(v)
        return 0xE8
      if WRtCoreState.at(__rt_state())$any_node_kind_has_methods != 0
        return 0x4_0000_0000 | (__wv_node_kind(v) ## u64)
      return 0xE3
    if sub3 == 7 && ((u >> 43) & 3) == 3
      return 0x08
    return 0xE0 | sub3
  if hi == 0xFFF9 || hi == 0xFFFA
    return hi & 0xFF
  if hi == 0xFFFB
    return 0x02
  if hi == 0xFFFC
    return 0xD0 | ((u >> 46) & 3)
  if hi == 0xFFFD
    nsub = (u >> 46) & 3
    return nsub == 1 ? 0xC0 : (nsub == 3 ? 0xC1 : 0xFD)
  if hi == 0xFFF2
    return 0xB0 | ((u >> 44) & 15)
  if hi == 0xFFF3
    return 0xB4
  if hi == 0xFFF6
    return 0xB6
  if hi == 0xFFF8
    return 0xF8
  if hi < 0xFFF9
    return 0xFF
  hi & 0xFF

fn w_dispatch_key(v) (i64) u64
  Tungsten.export!("w_dispatch_key")
  Tungsten.alwaysinline!
  __dispatch_key_inline(v)

fn w_type_name(v) (i64) i64
  Tungsten.export!("w_type_name")
  if v == 0
    return w_string_lit_sso(0x6C694E, 3)            # "Nil"
  if v == 1 || v == 2
    return w_rt_string_from_u64x2(0x6E61656C6F6F42, 0, 7) # "Boolean"
  hi = (v ## u64) >> 48
  if hi == 0xFFFA
    return w_string_lit_sso(0x746E49, 3)            # "Int"
  if hi == 0xFFFB
    return w_rt_string_n_cstr_6(0x746E49676942)     # "BigInt"
  if hi == 0xFFF4 || __wv_is_body?(v) || __wv_is_wire_seq?(v)
    return w_string_lit_sso(0x7961727241, 5)        # "Array"
  if __wv_is_double?(v)
    return w_string_lit_sso(0x74616F6C46, 5)        # "Float"
  if hi == 0xFFF9
    if (v & 1) != 0
      return w_rt_string_n_cstr_6(0x6C6F626D7953)   # "Symbol"
    return w_rt_string_n_cstr_6(0x676E69727453)     # "String"
  if __wv_is_rope?(v)
    return w_rt_string_n_cstr_6(0x676E69727453)     # "String"
  if __wv_is_hash?(v)
    return w_string_lit_sso(0x68736148, 4)          # "Hash"
  if __wv_is_small_array?(v)
    return w_rt_string_from_u64x2(0x7272416C6C616D53, 0x7961, 10) # "SmallArray"
  if __wv_is_instance?(v)
    cid = ptr_load_u16(v & -16) ## i64
    ct = ccall_nobox("__rt_class_table_addr")
    kp = ptr_load_u64(ct, cid << 3) ## i64
    if kp != 0
      nm_ptr = ptr_load_u64(kp) ## i64
      if nm_ptr != 0
        return w_string(nm_ptr)
    return w_rt_string_n_cstr_6(0x7463656A624F)     # "Object"
  if __wv_is_closure?(v)
    return w_rt_string_from_u64x2(0x657275736F6C43, 0, 7) # "Closure"
  if __wv_is_class?(v)
    return w_string_lit_sso(0x7373616C43, 5)        # "Class"
  if __wv_is_strbuf?(v)
    return w_rt_string_from_u64x2(0x7542676E69727453, 0x72656666, 12) # "StringBuffer"
  if __wv_is_socket?(v)
    return w_rt_string_n_cstr_6(0x74656B636F53)     # "Socket"
  if hi == 0 && (v ## u64) >= 16
    sub = v & 15
    if sub == 8
      return w_string_lit_sso(0x65676E6152, 5)      # "Range"
    if sub == 13
      return w_string_lit_sso(0x44495555, 4)        # "UUID"
    if sub == 0
      gt = raw_load_u8(v & -16)
      if gt == 18
        return w_rt_string_from_u64x2(0x7961727241676942, 0, 8) # "BigArray"
      if gt == 17
        return w_string_lit_sso(0x70616D4D, 4)      # "Mmap"
      if gt == 6
        return w_string_lit_sso(0x36765049, 4)      # "IPv6"
      if gt == 5
        return w_string_lit_sso(0x43414D, 3)        # "MAC"
      if gt == 3
        return w_rt_string_n_cstr_6(0x74656B636F53) # "Socket"
    if sub == 15
      dt = raw_load_u8(v & -16)
      if dt == 0
        return (raw_load_u8(v & -16, 1) & 1) != 0 ? w_rt_string_from_u64x2(0x6D69636544676942, 0x6C61, 10) : w_rt_string_from_u64x2(0x6C616D69636544, 0, 7)
      if dt == 1
        return w_rt_string_from_u64x2(0x79636E6572727543, 0, 8) # "Currency"
      if dt == 2
        return w_rt_string_from_u64x2(0x797469746E617551, 0, 8) # "Quantity"
      if dt == 3
        return w_rt_string_from_u64x2(0x6E6F697461727544, 0, 8) # "Duration"
      if dt == 4
        return w_rt_string_from_u64x2(0x6C616E6F69746152, 0, 8) # "Rational"
  if hi == 0xFFFC
    return (((v ## u64) >> 46) & 3) == 3 ? w_string_lit_sso(0x72616843, 4) : w_rt_string_from_u64x2(0x6E776F6E6B6E55, 0, 7)
  if hi == 0xFFFD
    nsub = ((v ## u64) >> 46) & 3
    if nsub == 0
      return w_rt_string_from_u64x2(0x6C616D69636544, 0, 7) # "Decimal"
    if nsub == 1
      return w_rt_string_from_u64x2(0x79636E6572727543, 0, 8) # "Currency"
    if nsub == 3
      return w_rt_string_from_u64x2(0x797469746E617551, 0, 8) # "Quantity"
  if hi == 0xFFFE
    psub = ((v ## u64) >> 45) & 7
    if psub == 0
      return w_string_lit_sso(0x726F6C6F43, 5)      # "Color"
    if psub == 1
      return w_rt_string_from_u64x2(0x78656C706D6F43, 0, 7) # "Complex"
    if psub == 2
      return w_rt_string_from_u64x2(0x6C616E6F69746152, 0, 8) # "Rational"
    if psub == 4
      return w_string_lit_sso(0x65746144, 4)        # "Date"
    if psub == 5
      return w_string_lit_sso(0x34765049, 4)        # "IPv4"
    if psub == 7 && (((v ## u64) >> 43) & 3) == 3
      return w_string_lit_sso(0x65676E6152, 5)      # "Range"
  if hi == 0xFFFF
    return w_rt_string_from_u64x2(0x6E6F697461727544, 0, 8) # "Duration"
  if hi == 0xFFF8
    return w_rt_string_from_u64x2(0x746E6174736E49, 0, 7)   # "Instant"
  if hi == 0xFFF2
    s2 = ((v ## u64) >> 44) & 15
    if s2 == 2
      return w_rt_string_from_u64x2(0x4432746E696F50, 0, 7) # "Point2D"
    if s2 == 3
      return w_string_lit_sso(0x6932636556, 5)      # "Vec2i"
    return w_string_lit_sso(0x6632636556, 5)        # "Vec2f"
  if hi == 0xFFF3
    return w_string_lit_sso(0x6633636556, 5)        # "Vec3f"
  if hi == 0xFFF6
    return w_rt_string_from_u64x2(0x726464416B636F53, 0, 8) # "SockAddr"
  w_rt_string_from_u64x2(0x6E776F6E6B6E55, 0, 7)    # "Unknown"

fn __w_type(v) (i64) i64
  Tungsten.export!("__w_type")
  w_type_name(v)

# ---- Equality, Hash Key Equality & Ordering ----

fn __str_bytes_eq?(a, b) (i64, i64) bool
  Tungsten.noinline!
  __addr_buf_a = stack_alloc(8)
  __addr_buf_b = stack_alloc(8)
  __addr_pa = stack_alloc(8)
  __addr_pb = stack_alloc(8)
  if __wv_is_rope?(a)
    a = w_rope_flatten(a)
  if __wv_is_rope?(b)
    b = w_rope_flatten(b)
  if a == b
    return true
  if ((a ^ b) & 1) != 0
    return false
  if !__wv_is_stringy?(a) || !__wv_is_stringy?(b)
    return false
  ma = ((a ## u64) >> 1) & 7
  mb = ((b ## u64) >> 1) & 7
  if ma <= 5 && mb <= 5
    return a == b
  pa = 0
  la = 0
  pb = 0
  lb = 0
  buf_a = 0 ## u64
  buf_b = 0 ## u64
  ptr_store_u64(__addr_buf_a, buf_a ## u64)
  ptr_store_u64(__addr_pa, pa ## u64)
  la = __str_ptr_len_fast(a, ma, __addr_buf_a, __addr_pa)
  buf_a = ptr_load_u64(__addr_buf_a)
  pa = ptr_load_u64(__addr_pa) ## i64
  ptr_store_u64(__addr_buf_b, buf_b ## u64)
  ptr_store_u64(__addr_pb, pb ## u64)
  lb = __str_ptr_len_fast(b, mb, __addr_buf_b, __addr_pb)
  buf_b = ptr_load_u64(__addr_buf_b)
  pb = ptr_load_u64(__addr_pb) ## i64
  if la != lb
    return false
  if la == 0
    return true
  memcmp(pa, pb, la) == 0

# Do two different values, both strings and neither a rope, hold the same bytes? It calls nothing,
# so it needs no frame: hash lookups with a copied key ask this for every hit.
fn __str_flat_eq?(a, b) (i64, i64) bool
  Tungsten.noinline!
  if ((a ^ b) & 1) != 0
    return false
  ma = ((a ## u64) >> 1) & 7
  mb = ((b ## u64) >> 1) & 7
  if ma <= 5 || mb <= 5
    if ma <= 5 && mb <= 5
      return false
    return __str_bytes_eq?(a, b)
  pa = 0 ## i64
  pb = 0 ## i64
  la = 0 ## i64
  lb = 0 ## i64
  if ma == 6
    pa = (WStringSlabView.at(__rt_string_slab_addr())$base ## i64) + (((((a ## u64) >> 4) & 0xFFFFFF) ## i64) << 5)
    la = (((a ## u64) >> 28) & 63) ## i64
    if la == 0
      la = raw_load_u8(pa, 1) ## i64
    pa += 2
  else
    pa = a & 0x0000_FFFF_FFFF_FFF0
    la = (WStringMetaView.at(pa)$len_flags & 0x7FFF_FFFF) ## i64
    pa += 16
  if mb == 6
    pb = (WStringSlabView.at(__rt_string_slab_addr())$base ## i64) + (((((b ## u64) >> 4) & 0xFFFFFF) ## i64) << 5)
    lb = (((b ## u64) >> 28) & 63) ## i64
    if lb == 0
      lb = raw_load_u8(pb, 1) ## i64
    pb += 2
  else
    pb = b & 0x0000_FFFF_FFFF_FFF0
    lb = (WStringMetaView.at(pb)$len_flags & 0x7FFF_FFFF) ## i64
    pb += 16
  if la != lb
    return false
  if la >= 64
    return memcmp(pa, pb, la) == 0
  i = 0 ## i64
  while i + 8 <= la
    if raw_load_u64(pa, i) != raw_load_u64(pb, i)
      return false
    i += 8
  if i == la
    return true
  if la >= 8
    return raw_load_u64(pa, la - 8) == raw_load_u64(pb, la - 8)
  while i < la
    if raw_load_u8(pa, i) != raw_load_u8(pb, i)
      return false
    i += 1
  true

# Arrays, hashes and objects are keyed by identity, so changing one never
# loses its entry. Their table hash is their address, and calling == on them
# here would merge equal ones whenever their probes happened to meet.
fn __hash_key_by_identity?(v) (i64) bool
  Tungsten.alwaysinline!
  __wv_is_array?(v) || __wv_is_hash?(v) || __wv_is_instance?(v)

fn w_rt_hash_key_eq(a, b) (i64, i64) i64
  Tungsten.export!("w_rt_hash_key_eq", "i32(i64,i64)")
  Tungsten.inline!
  if a == b
    if __wv_is_double?(a)
      d = __wv_unbox_f64(a)
      return d == d ? 1 : 0
    return 1
  if __wv_is_stringy?(a) && __wv_is_stringy?(b)
    if ((a ^ b) & 1) != 0
      return 0
    ma = ((a ## u64) >> 1) & 7
    mb = ((b ## u64) >> 1) & 7
    if ma <= 5 && mb <= 5
      return 0
    return __str_flat_eq?(a, b) ? 1 : 0
  if __hash_key_by_identity?(a) || __hash_key_by_identity?(b)
    return 0
  w_eq(a, b) == 2 ? 1 : 0

fn __eq_instance(a, b) (i64, i64) i64
  Tungsten.inline!
  cid = ptr_load_u16(a & -16) ## i64
  ct = ccall_nobox("__rt_class_table_addr")
  kp = ptr_load_u64(ct, cid << 3) ## i64
  if kp != 0 && raw_load_u8(kp, 18) != 0
    return w_method_call_1(a, __wv_sso_sym2(61, 61), b) # :==
  1

fn __eq_slow(a, b) (i64, i64) i64
  Tungsten.noinline!
  if __wv_is_stringy?(a) && __wv_is_stringy?(b)
    return __str_flat_eq?(a, b) ? 2 : 1
  # An object equals only itself, unless its class defines ==.
  if __wv_is_instance?(a)
    return __eq_instance(a, b)
  if __wv_is_instance?(b)
    return 1
  if (__wv_is_stringy?(a) || __wv_is_rope?(a)) && (__wv_is_stringy?(b) || __wv_is_rope?(b))
    return __str_bytes_eq?(a, b) ? 2 : 1
  if __wv_is_double?(a)
    da = __wv_unbox_f64(a)
    if da != da
      return 1
    if __wv_is_double?(b)
      db = __wv_unbox_f64(b)
      return da == db ? 2 : 1
    return 1
  if __wv_is_double?(b)
    return 1
  # Instances have their own tag, disjoint from every domain value.
  # Keep left-hand == dispatch (even against nil), but avoid running
  # numeric conversions and container checks on identity misses.
  if __wv_is_instance?(a)
    cid = ptr_load_u16(a & -16) ## i64
    ct = ccall_nobox("__rt_class_table_addr")
    kp = ptr_load_u64(ct, cid << 3) ## i64
    if kp != 0 && raw_load_u8(kp, 18) != 0
      return w_method_call_1(a, __wv_sso_sym2(61, 61), b) # :==
    return 1
  if __wv_is_instance?(b)
    return 1
  if __wv_is_bigint?(a)
    if __wv_is_bigint?(b)
      return w_bigint_cmp_extern(a, b) == 0 ? 2 : 1
    if __wv_is_int?(b)
      return w_bigint_eq_i64_extern(a, __wv_as_int(b)) != 0 ? 2 : 1
  if __wv_is_bigint?(b) && __wv_is_int?(a)
    return w_bigint_eq_i64_extern(b, __wv_as_int(a)) != 0 ? 2 : 1
  dom_eq = ccall_nobox("w_rt_domain_eq", a, b) ## i64
  if dom_eq != 4
    return dom_eq
  if (__wv_is_array?(a) && __wv_is_array?(b)) || (__wv_is_hash?(a) && __wv_is_hash?(b))
    return __eq_containers(a, b, 0)
  1

fn __eq_nested(a, b, path) (i64, i64, i64) i64
  if (__wv_is_array?(a) && __wv_is_array?(b)) || (__wv_is_hash?(a) && __wv_is_hash?(b))
    return __eq_containers(a, b, path)
  w_eq(a, b)

# Track ordered pairs on this comparison's stack only. Revisiting a
# pair closes a cycle, but the caller still checks its remaining keys
# or elements. There is no global state to unwind on a user == error.
fn __eq_containers(a, b, path) (i64, i64, i64) i64
  Tungsten.noinline!
  if a == b
    return 2
  cursor = path
  while cursor != 0
    if raw_load_i64(cursor, 0) == a && raw_load_i64(cursor, 8) == b
      return 2
    cursor = raw_load_i64(cursor, 16)
  pair = stack_alloc(24)
  ptr_store_u64(pair, 0, a ## u64)
  ptr_store_u64(pair, 8, b ## u64)
  ptr_store_u64(pair, 16, path ## u64)
  if __wv_is_array?(a) && __wv_is_array?(b)
    ap = __wv_arr_ptr(a)
    bp = __wv_arr_ptr(b)
    aa = WArrayMetaView.at(ap)
    ab = WArrayMetaView.at(bp)
    n = aa$size ## i64
    if n != (ab$size ## i64)
      return 1
    i = 0
    while i < n
      va = aa$ebits == 65 ? (ptr_load_u64(aa$slots ## i64, ((aa$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(ap, i)
      vb = ab$ebits == 65 ? (ptr_load_u64(ab$slots ## i64, ((ab$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(bp, i)
      if __eq_nested(va, vb, pair) != 2
        return 1
      i += 1
    return 2
  if __wv_is_hash?(a) && __wv_is_hash?(b)
    ha = WHashMetaView.at(a & -16)
    hb = WHashMetaView.at(b & -16)
    if ha$count != hb$count
      return 1
    used = ha$used ## i64
    keys = ha$keys ## i64
    vals = ha$values ## i64
    i = 0
    while i < used
      k = ptr_load_u64(keys, i << 3) ## i64
      if k != 4
        if w_hash_has_key(b, k) != 2
          return 1
        if __eq_nested(ptr_load_u64(vals, i << 3) ## i64, w_hash_get(b, k), pair) != 2
          return 1
      i += 1
    return 2
  1

fn w_eq(a, b) (i64, i64) i64
  Tungsten.export!("w_eq")
  Tungsten.alwaysinline!
  if a == b
    if __wv_is_double?(a)
      d = __wv_unbox_f64(a)
      return d == d ? 2 : 1
    return 2
  # Fast reject when both are inline i48 or both are SSO-5 strings/symbols
  ha = (a ## u64) >> 48
  hb = (b ## u64) >> 48
  if ha == 0xFFFA && hb == 0xFFFA
    return 1
  if ha == 0xFFF9 && hb == 0xFFF9 && (((a ## u64) >> 1) & 7) <= 5 && (((b ## u64) >> 1) & 7) <= 5
    return 1
  __eq_slow(a, b)

fn w_neq(a, b) (i64, i64) i64
  Tungsten.export!("w_neq")
  Tungsten.alwaysinline!
  # A class's own == can return any value; only true makes != false.
  w_eq(a, b) == 2 ? 1 : 2

fn w_eq_lit(a, b) (i64, i64) i64
  Tungsten.export!("w_eq_lit")
  Tungsten.alwaysinline!
  if a == b
    if __wv_is_double?(a)
      d = __wv_unbox_f64(a)
      return d == d ? 2 : 1
    return 2
  if __wv_is_double?(a) || __wv_is_double?(b)
    lit_eq = ccall_nobox("w_rt_domain_eq_lit", a, b) ## i64
    if lit_eq != 4
      return lit_eq
  w_eq(a, b)

fn w_neq_lit(a, b) (i64, i64) i64
  Tungsten.export!("w_neq_lit")
  Tungsten.alwaysinline!
  # Preserve the exact numeric literal conversions and NaN semantics of ==.
  w_eq_lit(a, b) == 2 ? 1 : 2

# Compare returning: -1 (<), 0 (==), 1 (>), 2 (unordered / NaN / incomparable)
fn w_rt_value_compare(a, b) (i64, i64) i64
  Tungsten.export!("w_rt_value_compare", "i32(i64,i64)")
  Tungsten.inline!
  if __wv_is_int?(a) && __wv_is_int?(b)
    ia = __wv_as_int(a)
    ib = __wv_as_int(b)
    return ia < ib ? -1 : (ia > ib ? 1 : 0)
  if __wv_is_double?(a) && __wv_is_double?(b)
    da = __wv_unbox_f64(a)
    db = __wv_unbox_f64(b)
    if da != da || db != db
      return 2
    return da < db ? -1 : (da > db ? 1 : 0)
  __cmp_slow(a, b)

# Two arrays order lexicographically by content, element by element and then by length, as the C
# runtime's w_array_lex_compare did. sort_by decorates its keys as [key, index, item] and relies on
# this: without it two arrays compared as incomparable (2), and every sort_by with Float or String
# keys, and [[k, v], ...].sort, came out in an arbitrary order (Blade's media buffered ranges with it).
fn __cmp_array_lex(a, b) (i64, i64) i64
  Tungsten.noinline!
  ap = __wv_arr_ptr(a)
  bp = __wv_arr_ptr(b)
  na = WArrayMetaView.at(ap)$size ## i64
  nb = WArrayMetaView.at(bp)$size ## i64
  n = na < nb ? na : nb
  i = 0 ## i64
  while i < n
    c = w_rt_value_compare(w_rt_array_slot_load_decoded(ap, i), w_rt_array_slot_load_decoded(bp, i))
    if c != 0
      return c
    i += 1
  na < nb ? -1 : (na > nb ? 1 : 0)

# The order sort, min and max use. It must place every pair, so values that
# `<=>` cannot compare follow a fixed one: nil, false, true, numbers with NaN
# last, then the rest. Answering "incomparable" made [3, nil, 1].sort return
# its input half sorted.
fn w_rt_sort_compare(a, b) (i64, i64) i64
  Tungsten.inline!
  if __wv_is_array?(a) && __wv_is_array?(b)
    return __sort_compare_arrays(a, b)
  c = w_rt_value_compare(a, b)
  c == 2 ? __sort_compare_unrelated(a, b) : c

fn __sort_compare_arrays(a, b) (i64, i64) i64
  Tungsten.noinline!
  ap = __wv_arr_ptr(a)
  bp = __wv_arr_ptr(b)
  na = WArrayMetaView.at(ap)$size ## i64
  nb = WArrayMetaView.at(bp)$size ## i64
  n = na < nb ? na : nb
  i = 0 ## i64
  while i < n
    c = w_rt_sort_compare(w_rt_array_slot_load_decoded(ap, i), w_rt_array_slot_load_decoded(bp, i))
    if c != 0
      return c
    i += 1
  na < nb ? -1 : (na > nb ? 1 : 0)

fn __sort_rank(v) (i64) i64
  if v == 0 || v == 1 || v == 2
    return v
  if __wv_is_double?(v)
    d = __wv_unbox_f64(v)
    return d == d ? 3 : 4
  if __wv_is_int?(v) || __wv_is_bigint?(v) || ((v ## u64) >> 48) == 0xFFFD
    return 3
  5

fn __sort_compare_unrelated(a, b) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  ra = __sort_rank(a)
  rb = __sort_rank(b)
  if ra != rb
    return ra < rb ? -1 : 1
  if ra == 4
    return 0
  ua = a ## u64
  ub = b ## u64
  ua < ub ? -1 : (ua > ub ? 1 : 0)

fn __cmp_slow(a, b) (i64, i64) i64
  Tungsten.noinline!
  __addr_buf_a = stack_alloc(8)
  __addr_buf_b = stack_alloc(8)
  __addr_pa = stack_alloc(8)
  __addr_pb = stack_alloc(8)
  if (__wv_is_int?(a) || __wv_is_bigint?(a) || __wv_is_double?(a)) && (__wv_is_int?(b) || __wv_is_bigint?(b) || __wv_is_double?(b))
    if __wv_is_double?(a) || __wv_is_double?(b)
      da = w_num_to_f64(a)
      db = w_num_to_f64(b)
      if da != da || db != db
        return 2
      return da < db ? -1 : (da > db ? 1 : 0)
    if __wv_is_bigint?(a) && __wv_is_bigint?(b)
      c = w_bigint_cmp_extern(a, b) ## i64
      return c < 0 ? -1 : (c > 0 ? 1 : 0)
    c = ccall_nobox("w_rt_bigint_compare", a, b) ## i64
    return c < 0 ? -1 : (c > 0 ? 1 : 0)
  if (__wv_is_string?(a) || __wv_is_rope?(a)) && (__wv_is_string?(b) || __wv_is_rope?(b))
    if __wv_is_rope?(a)
      a = w_rope_flatten(a)
    if __wv_is_rope?(b)
      b = w_rope_flatten(b)
    if a == b
      return 0
    buf_a = 0 ## u64
    buf_b = 0 ## u64
    pa = 0
    pb = 0
    ptr_store_u64(__addr_buf_a, buf_a ## u64)
    ptr_store_u64(__addr_pa, pa ## u64)
    la = __str_ptr_len_fast(a, ((a ## u64) >> 1) & 7, __addr_buf_a, __addr_pa)
    buf_a = ptr_load_u64(__addr_buf_a)
    pa = ptr_load_u64(__addr_pa) ## i64
    ptr_store_u64(__addr_buf_b, buf_b ## u64)
    ptr_store_u64(__addr_pb, pb ## u64)
    lb = __str_ptr_len_fast(b, ((b ## u64) >> 1) & 7, __addr_buf_b, __addr_pb)
    buf_b = ptr_load_u64(__addr_buf_b)
    pb = ptr_load_u64(__addr_pb) ## i64
    min_l = la < lb ? la : lb
    if min_l > 0
      mc = memcmp(pa, pb, min_l) ## i64
      if mc != 0
        return mc < 0 ? -1 : 1
    return la < lb ? -1 : (la > lb ? 1 : 0)
  if __wv_is_symbol?(a) && __wv_is_symbol?(b)
    return __cmp_slow(a & -2, b & -2)
  if __wv_is_array?(a) && __wv_is_array?(b)
    return __cmp_array_lex(a, b)
  dom_c = ccall_nobox("w_rt_domain_cmp", a, b, 0) ## i64
  if dom_c != 2
    return dom_c
  if __wv_is_instance?(a)
    rv = ccall_nobox("w_rt_instance_custom_cmp", a, b)
    if rv == 4 || rv == 0
      return 2
    if __wv_is_int?(rv)
      iv = __wv_as_int(rv)
      return iv < 0 ? -1 : (iv > 0 ? 1 : 0)
  2

# w_rt_value_compare for the ordering operators: when only the right operand is
# an object, its `<=>` decides, so `1 < x` agrees with `x > 1`. 3 means that the
# class of `a` has an operator `op` of its own, which answers instead.
fn __cmp_ordered(a, b, op) (i64, i64, i64) i64
  Tungsten.inline!
  if __wv_is_double?(a) && __wv_is_double?(b)
    da = __wv_unbox_f64(a)
    db = __wv_unbox_f64(b)
    if da != da || db != db
      return 2
    return da < db ? -1 : (da > db ? 1 : 0)
  if __wv_is_instance?(a) && __class_orders?(a, op)
    return 3
  c = __cmp_slow(a, b)
  c == 2 ? __cmp_reversed(a, b) : c

fn __class_orders?(a, op) (i64, i64) bool
  Tungsten.noinline!
  kp = ptr_load_u64(ccall_nobox("__rt_class_table_addr"), ptr_load_u16(a & -16) << 3) ## i64
  while kp != 0
    if raw_load_u8(kp, 20) != 0
      return ccall_nobox("w_rt_class_has_method", kp, op) != 0
    kp = ptr_load_u64(kp, 8) ## i64
  false

fn __cmp_reversed(a, b) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  if __wv_is_instance?(a) || !__wv_is_instance?(b)
    return 2
  c = __cmp_slow(b, a)
  c == 2 ? 2 : 0 - c

fn w_lt(a, b) (i64, i64) i64
  Tungsten.export!("w_lt")
  Tungsten.inline!
  if __wv_is_int?(a) && __wv_is_int?(b)
    return __wv_as_int(a) < __wv_as_int(b) ? 2 : 1
  c = __cmp_ordered(a, b, __wv_sso_sym1(60))
  c == 3 ? w_method_call_1(a, __wv_sso_sym1(60), b) : (c == -1 ? 2 : 1)

fn w_lte(a, b) (i64, i64) i64
  Tungsten.export!("w_lte")
  Tungsten.inline!
  if __wv_is_int?(a) && __wv_is_int?(b)
    return __wv_as_int(a) <= __wv_as_int(b) ? 2 : 1
  c = __cmp_ordered(a, b, __wv_sso_sym2(60, 61))
  c == 3 ? w_method_call_1(a, __wv_sso_sym2(60, 61), b) : ((c == -1 || c == 0) ? 2 : 1)

fn w_gt(a, b) (i64, i64) i64
  Tungsten.export!("w_gt")
  Tungsten.inline!
  if __wv_is_int?(a) && __wv_is_int?(b)
    return __wv_as_int(a) > __wv_as_int(b) ? 2 : 1
  c = __cmp_ordered(a, b, __wv_sso_sym1(62))
  c == 3 ? w_method_call_1(a, __wv_sso_sym1(62), b) : (c == 1 ? 2 : 1)

fn w_gte(a, b) (i64, i64) i64
  Tungsten.export!("w_gte")
  Tungsten.inline!
  if __wv_is_int?(a) && __wv_is_int?(b)
    return __wv_as_int(a) >= __wv_as_int(b) ? 2 : 1
  c = __cmp_ordered(a, b, __wv_sso_sym2(62, 61))
  c == 3 ? w_method_call_1(a, __wv_sso_sym2(62, 61), b) : ((c == 1 || c == 0) ? 2 : 1)

fn w_spaceship(a, b) (i64, i64) i64
  Tungsten.export!("w_spaceship")
  if __wv_is_int?(a) && __wv_is_int?(b)
    ia = __wv_as_int(a)
    ib = __wv_as_int(b)
    return __wv_box_int(ia < ib ? -1 : (ia > ib ? 1 : 0))
  dom_sp = ccall_nobox("w_rt_domain_cmp", a, b, 1) ## i64
  if dom_sp != 2
    return __wv_box_int(dom_sp)
  c = w_rt_value_compare(a, b)
  if c == 2
    # Values without an order can still be equal: nil, true, two hashes.
    return !__wv_is_instance?(a) && w_eq(a, b) == 2 ? __wv_box_int(0) : 0
  __wv_box_int(c)

fn w_approx_eq(a, b) (i64, i64) i64
  Tungsten.export!("w_approx_eq")
  ccall_nobox("w_rt_domain_approx_eq", a, b) ## i64

# ---- Freeze / Frozen? / Assert Frozen ----

fn __freeze_mark_visited?(tls_addr, ptr_val) (i64, u64) bool
  Tungsten.noinline!
  tls = WRtCoreTls.at(tls_addr)
  cnt = tls$freeze_visited_count
  vp = tls$freeze_visited_ptr ## i64
  i = 0
  while i < cnt
    if ptr_load_u64(vp, i << 3) == ptr_val
      return true
    i += 1
  cap = tls$freeze_visited_cap
  if cnt >= cap
    ncap = cap == 0 ? 32 : cap * 2
    vp = realloc(vp, ncap << 3) ## i64
    tls$freeze_visited_ptr = vp ## u64
    tls$freeze_visited_cap = ncap
  ptr_store_u64(vp, cnt << 3, ptr_val)
  tls$freeze_visited_count = cnt + 1
  false

fn __freeze_recursive(tls_addr, v) (i64, i64) i64
  Tungsten.noinline!
  if __wv_is_array?(v)
    ap = __wv_arr_ptr(v)
    if ap == 0 || __freeze_mark_visited?(tls_addr, ap ## u64)
      return 0
    am = WArrayMetaView.at(ap)
    am$flags = am$flags | 32
    if am$ebits == 65
      n = am$size ## i64
      st = am$start ## i64
      slots = am$slots ## i64
      i = 0
      while i < n
        __freeze_recursive(tls_addr, ptr_load_u64(slots, (st + i) << 3) ## i64)
        i += 1
    return 0
  if __wv_is_big_array?(v)
    bm = WBigArrayMetaView.at(v)
    bm$flags = bm$flags | 32
    return 0
  if !__wv_is_obj?(v)
    return 0
  p = v & -16
  if p == 0 || __freeze_mark_visited?(tls_addr, p ## u64)
    return 0
  sub = v & 15
  if sub == 5
    hm = WHashMetaView.at(p)
    hm$flags = hm$flags | 1
    used = hm$used ## i64
    keys = hm$keys ## i64
    vals = hm$values ## i64
    i = 0
    while i < used
      k = ptr_load_u64(keys, i << 3) ## i64
      if k != 4
        __freeze_recursive(tls_addr, k)
        __freeze_recursive(tls_addr, ptr_load_u64(vals, i << 3) ## i64)
      i += 1
    return 0
  if sub == 4
    om = WObjectMetaView.at(p)
    om$flags = om$flags | 1
    icnt = om$ivar_count ## i64
    i = 0
    while i < icnt
      __freeze_recursive(tls_addr, ptr_load_u64(p + 8, i << 3) ## i64)
      i += 1
    return 0
  if sub == 6
    cm = WClosureMetaView.at(p)
    ccnt = cm$capture_count ## i64
    caps = cm$captures ## i64
    i = 0
    while i < ccnt
      __freeze_recursive(tls_addr, ptr_load_u64(caps, i << 3) ## i64)
      i += 1
  0

fn w_freeze(obj) (i64) i64
  Tungsten.export!("w_freeze")
  if !__wv_is_obj?(obj) && !__wv_is_array?(obj) && !__wv_is_big_array?(obj)
    return obj
  tls_addr = __rt_tls()
  tls = WRtCoreTls.at(tls_addr)
  tls$freeze_visited_count = 0
  __freeze_recursive(tls_addr, obj)
  obj

fn w_frozen_p(obj) (i64) i64
  Tungsten.export!("w_frozen_p")
  Tungsten.inline!
  if __wv_is_array?(obj)
    return (WArrayMetaView.at(__wv_arr_ptr(obj))$flags & 32) != 0 ? 2 : 1
  if __wv_is_big_array?(obj)
    return (WBigArrayMetaView.at(obj)$flags & 32) != 0 ? 2 : 1
  if !__wv_is_obj?(obj)
    return 2
  sub = obj & 15
  if sub == 5
    return (WHashMetaView.at(obj & -16)$flags & 1) != 0 ? 2 : 1
  if sub == 4
    return (WObjectMetaView.at(obj & -16)$flags & 1) != 0 ? 2 : 1
  1

fn w_assert_frozen(obj) (i64) i64
  Tungsten.export!("w_assert_frozen")
  if w_frozen_p(obj) == 1
    w_raise_cstr_msg("RuntimeError: value must be frozen before sharing across goroutines")
  2
