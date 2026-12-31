# WClass, WObject, WClosure, alwaysinline ivar slots, monomorphic + 4-way
# polymorphic inline cache (PIC) dispatch, native `.w` IC builtin tables,
# alwaysinline w_fast_* closed-world dispatchers, object recycle pools, and memo.

+ WClassView
  - data (raw)
    u64   name
    u64   superclass
    u16   class_id
    u8    has_custom_eq
    u8    value_class
    u8    has_order_op
    u8[3] _pad0
    u64   methods
    i32   method_count
    i32   method_capacity
    u64   static_methods
    i32   static_method_count
    i32   static_method_capacity
    u64   ivar_names
    u64   ivar_name_hashes
    u64   ivar_lookup_names
    u64   ivar_lookup_indices
    i32   ivar_count
    i32   ivar_capacity
    i32   ivar_lookup_capacity
    i32   _pad1

+ WMethodView
  - data (raw)
    u64   name
    u64   name_hash
    u64   fn_ptr
    i32   arity
    i32   min_arity
    i32   splat_index_plus_one
    u8    kw_count
    u8    has_block
    u8[2] _pad

+ WInlineCacheView
  - data (raw)
    u64   type_key
    i32   arity
    u32   slot_hint
    u64   fn_ptr

# 32-byte way inside a 4-way associative Polymorphic Inline Cache bucket (128B/bucket).
+ WPicWayView
  - data (raw)
    u64   cache_addr
    u64   type_key
    u64   fn_ptr
    i32   arity
    u32   age

+ WMemoTableView
  - data (raw)
    u64    keys
    u64    values
    i32    arity
    i32    count
    i32    cap
    i32    hits
    i32    disabled
    u8[20] sha

# ---- WClass Creation, Method Tables & Ivar Layout ----

fn __ivar_lookup_rebuild(kp) (i64) i64
  kv = WClassView.at(kp)
  icnt = kv$ivar_count ## i64
  lcap = 8
  while lcap < icnt * 2
    lcap <<= 1
  if kv$ivar_lookup_names != 0
    free(kv$ivar_lookup_names ## i64)
  if kv$ivar_lookup_indices != 0
    free(kv$ivar_lookup_indices ## i64)
  lnames = calloc(lcap, 8) ## i64
  lidxs = malloc(lcap << 2) ## i64
  memset(lidxs, 255, lcap << 2)
  kv$ivar_lookup_names = lnames ## u64
  kv$ivar_lookup_indices = lidxs ## u64
  kv$ivar_lookup_capacity = lcap ## i32
  mask = (lcap - 1) ## u64
  inames = kv$ivar_names ## i64
  ihashes = kv$ivar_name_hashes ## i64
  i = 0
  while i < icnt
    nm = ptr_load_u64(inames, i << 3)
    h = ptr_load_u64(ihashes, i << 3)
    slot = (h & mask) ## i64
    while ptr_load_u64(lnames, slot << 3) != 0
      slot = (((slot + 1) ## u64) & mask) ## i64
    ptr_store_u64(lnames, slot << 3, nm)
    ptr_store_u32(lidxs, slot << 2, i ## u32)
    i += 1
  0

fn w_type_tables_lock_safe() i64
  Tungsten.export!("w_type_tables_lock_safe")
  st = WRtCoreState.at(__rt_state())
  st$type_tables_locked = 1 ## u64
  0

fn w_type_tables_are_locked() i64
  Tungsten.export!("w_type_tables_are_locked")
  WRtCoreState.at(__rt_state())$type_tables_locked ## i64

fn w_class_new(name_cstr, super_v) (i64, i64) i64
  Tungsten.export!("w_class_new", "i64(ptr,i64)")
  st = WRtCoreState.at(__rt_state())
  if st$type_tables_locked != 0
    w_raise_cstr_msg("type tables are locked by Tungsten.STOP_THE_PRESS!")
  cid = st$class_count ## i64
  st$class_count = (cid + 1) ## u64
  kp = calloc(1, 104) ## i64
  kv = WClassView.at(kp)
  kv$name = (strdup(name_cstr) ## i64) ## u64
  kv$class_id = cid ## u16
  sp = __wv_is_class?(super_v) ? (super_v & -16) : 0
  kv$superclass = sp ## u64
  kv$method_capacity = 16
  kv$methods = calloc(16, 40) ## u64
  kv$static_method_capacity = 8
  kv$static_methods = calloc(8, 40) ## u64
  if sp != 0
    sv = WClassView.at(sp)
    kv$has_custom_eq = sv$has_custom_eq
    scnt = sv$ivar_count ## i64
    icap = scnt > 4 ? scnt : 4
    kv$ivar_count = scnt ## i32
    kv$ivar_capacity = icap ## i32
    inames = calloc(icap, 8) ## i64
    ihashes = calloc(icap, 8) ## i64
    if scnt > 0
      memcpy(inames, sv$ivar_names ## i64, scnt << 3)
      memcpy(ihashes, sv$ivar_name_hashes ## i64, scnt << 3)
    kv$ivar_names = inames ## u64
    kv$ivar_name_hashes = ihashes ## u64
    if scnt > 0
      __ivar_lookup_rebuild(kp)
  else
    kv$ivar_capacity = 4
    kv$ivar_names = calloc(4, 8) ## u64
    kv$ivar_name_hashes = calloc(4, 8) ## u64
  ct = ccall_nobox("__rt_class_table_addr")
  ptr_store_u64(ct, cid << 3, kp ## u64)
  kp | 12

fn w_class_new_wv(name_wv, super_v) (i64, i64) i64
  Tungsten.export!("w_class_new_wv")
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  n = __str_ptr_len_fast(name_wv, ((name_wv ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  tmp = strndup(p, n) ## i64
  res = w_class_new(tmp, super_v)
  free(tmp)
  res

fn __method_table_grow(old_ptr, old_cap) (i64, i64) i64
  ncap = old_cap * 2
  ntab = calloc(ncap, 40) ## i64
  mask = (ncap - 1) ## u64
  i = 0
  while i < old_cap
    src = WMethodView.at(old_ptr + i * 40)
    if src$name != 0
      slot = (src$name_hash & mask) ## i64
      while WMethodView.at(ntab + slot * 40)$name != 0
        slot = (((slot + 1) ## u64) & mask) ## i64
      memcpy(ntab + slot * 40, old_ptr + i * 40, 40)
    i += 1
  free(old_ptr)
  ntab

fn __class_insert_method(kp, is_static, name_wv, fn_ptr, min_ar, max_ar, splat_idx) (i64, bool, i64, i64, i64, i64, i64) i64
  kv = WClassView.at(kp)
  sym = __wv_is_symbol?(name_wv) ? name_wv : w_str_to_sym(name_wv)
  if !is_static && sym == __wv_sso_sym2(61, 61)
    nm_ptr = kv$name ## i64
    if nm_ptr != 0 && !(raw_load_u8(nm_ptr) == 79 && strcmp(nm_ptr, w_cstr_object()) == 0)
      kv$has_custom_eq = 1
  if !is_static && (sym == __wv_sso_sym1(60) || sym == __wv_sso_sym1(62) || sym == __wv_sso_sym2(60, 61) || sym == __wv_sso_sym2(62, 61))
    kv$has_order_op = 1
  h = w_rt_hash_value_fast(sym)
  tab = (is_static ? kv$static_methods : kv$methods) ## i64
  cap = (is_static ? kv$static_method_capacity : kv$method_capacity) ## i64
  cnt = (is_static ? kv$static_method_count : kv$method_count) ## i64
  if (cnt + 1) * 4 >= cap * 3
    tab = __method_table_grow(tab, cap)
    cap *= 2
    if is_static
      kv$static_methods = tab ## u64
      kv$static_method_capacity = cap ## i32
    else
      kv$methods = tab ## u64
      kv$method_capacity = cap ## i32
  mask = (cap - 1) ## u64
  slot = (h & mask) ## i64
  while true
    mv = WMethodView.at(tab + slot * 40)
    if mv$name == 0
      mv$name = sym ## u64
      mv$name_hash = h
      mv$fn_ptr = fn_ptr ## u64
      mv$arity = max_ar ## i32
      mv$min_arity = min_ar ## i32
      if (splat_idx & 0x10_0000) != 0
        mv$splat_index_plus_one = (splat_idx & 0xFF) ## i32
        mv$kw_count = ((splat_idx >> 8) & 0xFF) ## u8
        mv$has_block = ((splat_idx >> 16) & 1) ## u8
      else
        mv$splat_index_plus_one = splat_idx ## i32
        mv$kw_count = 0
        mv$has_block = 0
      if is_static
        kv$static_method_count = (cnt + 1) ## i32
      else
        kv$method_count = (cnt + 1) ## i32
      return 0
    if mv$name == (sym ## u64) && mv$arity == (max_ar ## i32) && mv$min_arity == (min_ar ## i32)
      mv$fn_ptr = fn_ptr ## u64
      if (splat_idx & 0x10_0000) != 0
        mv$splat_index_plus_one = (splat_idx & 0xFF) ## i32
        mv$kw_count = ((splat_idx >> 8) & 0xFF) ## u8
        mv$has_block = ((splat_idx >> 16) & 1) ## u8
      else
        mv$splat_index_plus_one = splat_idx ## i32
        mv$kw_count = 0
        mv$has_block = 0
      return 0
    slot = (((slot + 1) ## u64) & mask) ## i64
  0

fn w_cstr_object() i64
  Tungsten.cold!
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  st = WRtCoreState.at(__rt_state())
  # Reuse static "Object" slab string data
  s = w_rt_string_from_u64x2(0x7463656A624F, 0, 6)
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  __str_ptr_len_fast(s, ((s ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  p

fn w_class_add_method(klass_v, name_cstr, fn_ptr, arity) (i64, i64, i64, i64) i64
  Tungsten.export!("w_class_add_method", "void(i64,ptr,ptr,i32)")
  __class_insert_method(klass_v & -16, false, w_symbol(name_cstr), fn_ptr, arity, arity, 0)

fn w_class_add_method_wv(klass_v, name_wv, fn_ptr, arity) (i64, i64, i64, i64) i64
  Tungsten.export!("w_class_add_method_wv", "void(i64,i64,ptr,i32)")
  __class_insert_method(klass_v & -16, false, name_wv, fn_ptr, arity, arity, 0)

fn w_class_add_method_range_wv(klass_v, name_wv, fn_ptr, max_ar, min_ar) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_class_add_method_range_wv", "void(i64,i64,ptr,i32,i32)")
  __class_insert_method(klass_v & -16, false, name_wv, fn_ptr, min_ar, max_ar, 0)

fn w_class_add_method_splat_wv(klass_v, name_wv, fn_ptr, max_ar, min_ar, splat_idx) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_class_add_method_splat_wv", "void(i64,i64,ptr,i32,i32,i32)")
  sp = (splat_idx & 0x10_0000) != 0 ? splat_idx : (splat_idx + 1)
  __class_insert_method(klass_v & -16, false, name_wv, fn_ptr, min_ar, max_ar, sp)

fn w_class_add_static_method(klass_v, name_cstr, fn_ptr, arity) (i64, i64, i64, i64) i64
  Tungsten.export!("w_class_add_static_method", "void(i64,ptr,ptr,i32)")
  __class_insert_method(klass_v & -16, true, w_symbol(name_cstr), fn_ptr, arity, arity, 0)

fn w_class_add_static_method_wv(klass_v, name_wv, fn_ptr, arity) (i64, i64, i64, i64) i64
  Tungsten.export!("w_class_add_static_method_wv", "void(i64,i64,ptr,i32)")
  __class_insert_method(klass_v & -16, true, name_wv, fn_ptr, arity, arity, 0)

fn w_class_add_static_method_range_wv(klass_v, name_wv, fn_ptr, max_ar, min_ar) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_class_add_static_method_range_wv", "void(i64,i64,ptr,i32,i32)")
  __class_insert_method(klass_v & -16, true, name_wv, fn_ptr, min_ar, max_ar, 0)

fn w_class_add_static_method_splat_wv(klass_v, name_wv, fn_ptr, max_ar, min_ar, splat_idx) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_class_add_static_method_splat_wv", "void(i64,i64,ptr,i32,i32,i32)")
  sp = (splat_idx & 0x10_0000) != 0 ? splat_idx : (splat_idx + 1)
  __class_insert_method(klass_v & -16, true, name_wv, fn_ptr, min_ar, max_ar, sp)

fn w_method_tables_lock_safe() i64
  Tungsten.export!("w_method_tables_lock_safe")
  0

fn w_type_class_register_wv(key_in, klass_v) (i64, i64) i64
  Tungsten.export!("w_type_class_register_wv", "void(i32,i64)")
  if !__wv_is_class?(klass_v)
    return 0
  st = WRtCoreState.at(__rt_state())
  tc = st$type_class_ptr ## i64
  if tc == 0
    tc = calloc(256, 2) ## i64
    st$type_class_ptr = tc ## u64
  cid = WClassView.at(klass_v & -16)$class_id
  # Float, Decimal, Rational, Date, IPv4, IPv6, Mac, Color
  if key_in == 0xFF || key_in == 0xFD || key_in == 0xE2 || key_in == 0xE4 || key_in == 0xE5 || key_in == 0x86 || key_in == 0x85 || key_in == 0xE0
    WClassView.at(klass_v & -16)$value_class = 1
  if key_in == 0xF9
    knm = WClassView.at(klass_v & -16)$name ## i64
    if knm != 0 && raw_load_u8(knm, 0) == 83 && raw_load_u8(knm, 1) == 121 # "Symbol" -> slot 0xF7 so String keeps 0xF9
      ptr_store_u16(tc, 0xF7 << 1, (cid + 1) ## u16)
      return 0
  if key_in >= 0 && key_in < 256
    ptr_store_u16(tc, key_in << 1, (cid + 1) ## u16)
  elsif key_in == 256
    st$byte_array_class = (cid + 1) ## u64
  0

fn w_node_kind_class_register_wv(kind_id, klass_v) (i64, i64) i64
  Tungsten.export!("w_node_kind_class_register_wv", "void(i32,i64)")
  if !__wv_is_class?(klass_v) || kind_id < 0 || kind_id >= 256
    return 0
  st = WRtCoreState.at(__rt_state())
  nk = st$node_kind_class_ptr ## i64
  if nk == 0
    nk = calloc(256, 2) ## i64
    st$node_kind_class_ptr = nk ## u64
  cid = WClassView.at(klass_v & -16)$class_id
  ptr_store_u16(nk, kind_id << 1, (cid + 1) ## u16)
  if WClassView.at(klass_v & -16)$method_count > 0
    st$any_node_kind_has_methods = 1
  0

fn w_class_add_ivar_wv(klass_v, name_wv) (i64, i64) i64
  Tungsten.export!("w_class_add_ivar_wv", "i32(i64,i64)")
  kp = klass_v & -16
  kv = WClassView.at(kp)
  sym = __wv_is_symbol?(name_wv) ? name_wv : w_str_to_sym(name_wv)
  h = w_rt_hash_value_fast(sym)
  icnt = kv$ivar_count ## i64
  inames = kv$ivar_names ## i64
  i = 0
  while i < icnt
    if (ptr_load_u64(inames, i << 3) ## i64) == sym
      return i
    i += 1
  icap = kv$ivar_capacity ## i64
  ihashes = kv$ivar_name_hashes ## i64
  if icnt >= icap
    ncap = icap > 0 ? icap * 2 : 4
    inames = realloc(inames, ncap << 3) ## i64
    ihashes = realloc(ihashes, ncap << 3) ## i64
    kv$ivar_names = inames ## u64
    kv$ivar_name_hashes = ihashes ## u64
    kv$ivar_capacity = ncap ## i32
  ptr_store_u64(inames, icnt << 3, sym ## u64)
  ptr_store_u64(ihashes, icnt << 3, h)
  kv$ivar_count = (icnt + 1) ## i32
  __ivar_lookup_rebuild(kp)
  icnt

fn w_class_add_ivar(klass_v, name_cstr) (i64, i64) i64
  Tungsten.export!("w_class_add_ivar", "i32(i64,ptr)")
  w_class_add_ivar_wv(klass_v, w_symbol(name_cstr))

# ---- WObject Allocation, Recycle Pools & Always-Inlined Ivar Slots ----

fn __obj_slot_cap(op) (i64) i64
  Tungsten.alwaysinline!
  om = WObjectMetaView.at(op)
  ic = om$ivar_count ## i64
  if ic < 255
    return ic
  kp = ptr_load_u64(ccall_nobox("__rt_class_table_addr"), (om$class_id ## i64) << 3) ## i64
  kp != 0 ? (WClassView.at(kp)$ivar_count ## i64) : 255

fn w_object_new(klass_v) (i64) i64
  Tungsten.export!("w_object_new")
  Tungsten.inline!
  kv = WClassView.at(klass_v & -16)
  icnt = kv$ivar_count ## i64
  slots = icnt > 8 ? icnt : 8
  bytes = 8 + (slots << 3)
  __rt_allocprof(4, bytes)
  op = calloc(1, bytes) ## i64
  om = WObjectMetaView.at(op)
  om$class_id = kv$class_id
  om$ivar_count = (slots >= 255 ? 255 : slots) ## u8
  __rt_gc_notify(1, op, bytes)
  op | 4

# Per-class-id recycle pool in TLS (up to 64 class slots * 16 cached objects = zero malloc!)
fn w_object_recycle_or_new(klass_v) (i64) i64
  Tungsten.export!("w_object_recycle_or_new")
  Tungsten.inline!
  kv = WClassView.at(klass_v & -16)
  cid = kv$class_id ## i64
  if cid < 64
    tls = WRtCoreTls.at(__rt_tls())
    cnts = tls$obj_pool_counts_ptr ## i64
    if cnts != 0
      c = raw_load_u8(cnts, cid) ## i64
      if c > 0
        c -= 1
        raw_store_u8(cnts, cid, c)
        pool = tls$obj_pool_ptr ## i64
        v = ptr_load_u64(pool, ((cid << 4) + c) << 3) ## i64
        op = v & -16
        om = WObjectMetaView.at(op)
        om$flags = 0
        om$gc_flags = 0
        icnt = om$ivar_count ## i64
        if icnt > 0
          memset(op + 8, 0, icnt << 3)
        return v
  w_object_new(klass_v)

fn w_object_recycle(v) (i64) i64
  Tungsten.export!("w_object_recycle", "void")
  Tungsten.inline!
  if !__wv_is_instance?(v)
    return 0
  op = v & -16
  om = WObjectMetaView.at(op)
  if (om$flags & 131) != 0
    return 0
  cid = om$class_id ## i64
  if cid < 64
    tls = WRtCoreTls.at(__rt_tls())
    cnts = tls$obj_pool_counts_ptr ## i64
    pool = tls$obj_pool_ptr ## i64
    if cnts == 0
      cnts = calloc(64, 1) ## i64
      pool = calloc(1024, 8) ## i64
      tls$obj_pool_counts_ptr = cnts ## u64
      tls$obj_pool_ptr = pool ## u64
    c = raw_load_u8(cnts, cid) ## i64
    if c < 16
      om$flags = om$flags | 2
      ptr_store_u64(pool, ((cid << 4) + c) << 3, v ## u64)
      raw_store_u8(cnts, cid, c + 1)
  0

fn w_ivar_get_idx(self_v, idx) (i64, i64) i64
  Tungsten.export!("w_ivar_get_idx", "i64(i64,i32)")
  Tungsten.alwaysinline!
  op = self_v & -16
  if (idx ## u64) >= (__obj_slot_cap(op) ## u64)
    return 0
  ptr_load_u64(op + 8, idx << 3) ## i64

fn w_ivar_set_idx(self_v, idx, val) (i64, i64, i64) i64
  Tungsten.export!("w_ivar_set_idx", "i64(i64,i32,i64)")
  Tungsten.alwaysinline!
  op = self_v & -16
  om = WObjectMetaView.at(op)
  if (om$flags & 1) == 0 && (idx ## u64) < (__obj_slot_cap(op) ## u64)
    ptr_store_u64(op + 8, idx << 3, val ## u64)
    return val
  __ivar_set_idx_slow(self_v, idx, val)

fn __ivar_set_idx_slow(self_v, idx, val) (i64, i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  op = self_v & -16
  om = WObjectMetaView.at(op)
  if (om$flags & 1) != 0
    w_raise_cstr_msg("FrozenError: cannot modify frozen Object")
  if (idx ## u64) < (__obj_slot_cap(op) ## u64)
    ptr_store_u64(op + 8, idx << 3, val ## u64)
  val

fn __ivar_lookup_idx(kp, sym) (i64, i64) i64
  Tungsten.inline!
  kv = WClassView.at(kp)
  lcap = kv$ivar_lookup_capacity ## i64
  if lcap == 0
    return -1
  mask = (lcap - 1) ## u64
  lnames = kv$ivar_lookup_names ## i64
  lidxs = kv$ivar_lookup_indices ## i64
  slot = (w_rt_hash_value_fast(sym) & mask) ## i64
  while true
    nm = ptr_load_u64(lnames, slot << 3) ## i64
    if nm == 0
      return -1
    if nm == sym || w_rt_hash_key_eq(nm, sym) != 0
      return ((ptr_load_u32(lidxs, slot << 2) ## i64) << 32) >> 32
    slot = (((slot + 1) ## u64) & mask) ## i64
  -1

fn w_ivar_get_wv(self_v, name_wv) (i64, i64) i64
  Tungsten.export!("w_ivar_get_wv")
  Tungsten.inline!
  if !__wv_is_instance?(self_v)
    return 0
  op = self_v & -16
  cid = WObjectMetaView.at(op)$class_id ## i64
  kp = ptr_load_u64(ccall_nobox("__rt_class_table_addr"), cid << 3) ## i64
  if kp == 0
    return 0
  sym = __wv_is_symbol?(name_wv) ? name_wv : w_str_to_sym(name_wv)
  idx = __ivar_lookup_idx(kp, sym)
  idx >= 0 ? w_ivar_get_idx(self_v, idx) : 0

fn w_ivar_get(self_v, name_cstr) (i64, i64) i64
  Tungsten.export!("w_ivar_get", "i64(i64,ptr)")
  Tungsten.alwaysinline!
  w_ivar_get_wv(self_v, w_symbol(name_cstr))

fn w_ivar_set_wv(self_v, name_wv, val) (i64, i64, i64) i64
  Tungsten.export!("w_ivar_set_wv")
  Tungsten.inline!
  if !__wv_is_instance?(self_v)
    return val
  op = self_v & -16
  om = WObjectMetaView.at(op)
  if (om$flags & 1) != 0
    w_raise_cstr_msg("FrozenError: cannot modify frozen Object")
  cid = om$class_id ## i64
  kp = ptr_load_u64(ccall_nobox("__rt_class_table_addr"), cid << 3) ## i64
  if kp == 0
    return val
  sym = __wv_is_symbol?(name_wv) ? name_wv : w_str_to_sym(name_wv)
  idx = __ivar_lookup_idx(kp, sym)
  if idx < 0
    idx = w_class_add_ivar_wv(kp | 12, sym)
  if idx >= 0 && idx < __obj_slot_cap(op)
    ptr_store_u64(op + 8, idx << 3, val ## u64)
  val

fn w_ivar_set(self_v, name_cstr, val) (i64, i64, i64) i64
  Tungsten.export!("w_ivar_set", "i64(i64,ptr,i64)")
  Tungsten.alwaysinline!
  w_ivar_set_wv(self_v, w_symbol(name_cstr), val)

# ---- WClosure & Destructuring Helpers ----

# Compiler-proven frame-local, capture-free descriptor. The low gc_flags
# bit keeps release and late GC adoption from taking ownership.
fn w_closure_borrow(storage, code, arity) (i64 i64 i64) i64
  Tungsten.export!("w_closure_borrow")
  Tungsten.alwaysinline!
  cp = (storage + 15) & -16
  cv = WClosureMetaView.at(cp)
  cv$gc_flags = 1
  cv$fn_ptr = code ## u64
  cv$captures = 0
  cv$capture_count = 0
  cv$arity = (arity < 0 ? 0 : arity) ## i32
  cv$param_count = (arity < 0 ? -arity : arity) ## i32
  cp | 6

fn w_closure_new_a(fn_ptr, caps_in, cap_cnt, arity) (i64, i64, i64, i64) i64
  Tungsten.export!("w_closure_new_a", "i64(ptr,ptr,i32,i32)")
  __rt_allocprof(5, 32)
  owner = __gc_new_owner()
  cp = __gc_buffer_alloc(owner, 32, true)
  cv = WClosureMetaView.at(cp)
  cv$gc_flags = owner != 0 ? 128 : 0
  cv$fn_ptr = fn_ptr ## u64
  cv$capture_count = cap_cnt ## i32
  if arity < 0
    cv$arity = 0
    cv$param_count = (-arity) ## i32
  else
    cv$arity = arity ## i32
    cv$param_count = arity ## i32
  if cap_cnt > 0 && caps_in != 0
    cbuf = __gc_buffer_alloc(owner, cap_cnt << 3, false)
    memcpy(cbuf, caps_in, cap_cnt << 3)
    cv$captures = cbuf ## u64
  __rt_gc_notify(4, cp, 32 + (cap_cnt << 3))
  cp | 6

fn w_closure_new(fn_ptr, caps_in, cap_cnt) (i64, i64, i64) i64
  Tungsten.export!("w_closure_new", "i64(ptr,ptr,i32)")
  w_closure_new_a(fn_ptr, caps_in, cap_cnt, 0)

fn w_closure_cell_new() i64
  Tungsten.export!("w_closure_cell_new", "ptr")
  Tungsten.inline!
  if __rt_gc_track_active() != 0
    owner = __gc_new_owner()
    cell = __gc_buffer_alloc(owner, 32, true)
    if owner != 0
      raw_store_u8(cell, 16, 128)
    w_gc_alloc_slow(5, cell, 32)
    return cell
  # Marked, so that GC.enable knows the cell where it meets a pointer to it.
  # The low byte is the collector's.
  early = calloc(1, 24) ## i64
  ptr_store_u64(early, 16, 0x5743_454C_4C21_2100)
  early

# A method that calls its block was called without one, or with a value that
# is none.
fn __closure_no_block() i64
  Tungsten.cold!
  Tungsten.noinline!
  w_raise(wvalue_bits("no block given"))

fn __closure_missing_implicit() i64
  w_raise_cstr_msg("NameError: unbound implicit block parameter")
  0

fn w_closure_call_0(cl_v) (i64) i64
  Tungsten.export!("w_closure_call_0")
  Tungsten.inline!
  if !__wv_is_closure?(cl_v)
    return __closure_no_block()
  cv = WClosureMetaView.at(cl_v & -16)
  caps = cv$captures ## i64
  pc = cv$param_count ## i64
  if pc <= 0
    return ccall_nobox("__rt_call_fn1", cv$fn_ptr ## i64, caps)
  if cv$arity == 0
    return __closure_missing_implicit()
  if pc == 1
    return ccall_nobox("__rt_call_fn2", cv$fn_ptr ## i64, caps, 0)
  if pc == 2
    return ccall_nobox("__rt_call_fn3", cv$fn_ptr ## i64, caps, 0, 0)
  ccall_nobox("__rt_call_fn4", cv$fn_ptr ## i64, caps, 0, 0, 0)

# `x()` on a variable: calls the closure it holds, and answers any other value.
fn w_variable_call(v) (i64) i64
  Tungsten.export!("w_variable_call")
  Tungsten.inline!
  if __wv_is_closure?(v)
    return w_closure_call_0(v)
  v

fn w_closure_call_1(cl_v, a0) (i64, i64) i64
  Tungsten.export!("w_closure_call_1")
  Tungsten.inline!
  if !__wv_is_closure?(cl_v)
    return __closure_no_block()
  cv = WClosureMetaView.at(cl_v & -16)
  caps = cv$captures ## i64
  pc = cv$param_count ## i64
  if pc == 1 || pc == 0
    return ccall_nobox("__rt_call_fn2", cv$fn_ptr ## i64, caps, a0)
  if cv$arity == 0
    return __closure_missing_implicit()
  if pc == 2 && __wv_is_array?(a0)
    return ccall_nobox("__rt_call_fn3", cv$fn_ptr ## i64, caps, w_array_get(a0, 0xFFFA_0000_0000_0000), w_array_get(a0, 0xFFFA_0000_0000_0001))
  if pc == 2
    return ccall_nobox("__rt_call_fn3", cv$fn_ptr ## i64, caps, a0, 0)
  ccall_nobox("__rt_call_fn4", cv$fn_ptr ## i64, caps, a0, 0, 0)

fn w_closure_call_2(cl_v, a0, a1) (i64, i64, i64) i64
  Tungsten.export!("w_closure_call_2")
  Tungsten.inline!
  if !__wv_is_closure?(cl_v)
    return __closure_no_block()
  cv = WClosureMetaView.at(cl_v & -16)
  if cv$param_count > 2 && cv$arity == 0
    return __closure_missing_implicit()
  ccall_nobox("__rt_call_fn3", cv$fn_ptr ## i64, cv$captures ## i64, a0, a1)

fn w_closure_call_3(cl_v, a0, a1, a2) (i64, i64, i64, i64) i64
  Tungsten.export!("w_closure_call_3")
  if !__wv_is_closure?(cl_v)
    return __closure_no_block()
  cv = WClosureMetaView.at(cl_v & -16)
  if cv$param_count > 3 && cv$arity == 0
    return __closure_missing_implicit()
  ccall_nobox("__rt_call_fn4", cv$fn_ptr ## i64, cv$captures ## i64, a0, a1, a2)

fn w_closure_call_4(cl_v, a0, a1, a2, a3) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_closure_call_4")
  if !__wv_is_closure?(cl_v)
    return __closure_no_block()
  cv = WClosureMetaView.at(cl_v & -16)
  if cv$param_count > 4 && cv$arity == 0
    return __closure_missing_implicit()
  ccall_nobox("__rt_call_fn5", cv$fn_ptr ## i64, cv$captures ## i64, a0, a1, a2, a3)

fn w_closure_call_5(cl_v, a0, a1, a2, a3, a4) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_closure_call_5")
  if !__wv_is_closure?(cl_v)
    return __closure_no_block()
  cv = WClosureMetaView.at(cl_v & -16)
  if cv$param_count > 5 && cv$arity == 0
    return __closure_missing_implicit()
  ccall_nobox("__rt_call_fn6", cv$fn_ptr ## i64, cv$captures ## i64, a0, a1, a2, a3, a4)

fn w_closure_call_6(cl_v, a0, a1, a2, a3, a4, a5) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_closure_call_6")
  if !__wv_is_closure?(cl_v)
    return __closure_no_block()
  cv = WClosureMetaView.at(cl_v & -16)
  if cv$param_count > 6 && cv$arity == 0
    return __closure_missing_implicit()
  ccall_nobox("__rt_call_fn7", cv$fn_ptr ## i64, cv$captures ## i64, a0, a1, a2, a3, a4, a5)

fn w_closure_call_7(cl_v, a0, a1, a2, a3, a4, a5, a6) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_closure_call_7")
  if !__wv_is_closure?(cl_v)
    return __closure_no_block()
  cv = WClosureMetaView.at(cl_v & -16)
  if cv$param_count > 7 && cv$arity == 0
    return __closure_missing_implicit()
  ccall_nobox("__rt_call_fn8", cv$fn_ptr ## i64, cv$captures ## i64, a0, a1, a2, a3, a4, a5, a6)

fn w_closure_call_8(cl_v, a0, a1, a2, a3, a4, a5, a6, a7) (i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_closure_call_8")
  if !__wv_is_closure?(cl_v)
    return __closure_no_block()
  cv = WClosureMetaView.at(cl_v & -16)
  if cv$param_count > 8 && cv$arity == 0
    return __closure_missing_implicit()
  ccall_nobox("__rt_call_fn9", cv$fn_ptr ## i64, cv$captures ## i64, a0, a1, a2, a3, a4, a5, a6, a7)

fn w_closure_call_9(cl_v, a0, a1, a2, a3, a4, a5, a6, a7, a8) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_closure_call_9")
  if !__wv_is_closure?(cl_v)
    return __closure_no_block()
  cv = WClosureMetaView.at(cl_v & -16)
  if cv$param_count > 9 && cv$arity == 0
    return __closure_missing_implicit()
  ccall_nobox("__rt_call_fn10", cv$fn_ptr ## i64, cv$captures ## i64, a0, a1, a2, a3, a4, a5, a6, a7, a8)

fn w_closure_call_10(cl_v, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_closure_call_10")
  if !__wv_is_closure?(cl_v)
    return __closure_no_block()
  cv = WClosureMetaView.at(cl_v & -16)
  ccall_nobox("__rt_call_fn11", cv$fn_ptr ## i64, cv$captures ## i64, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9)

fn w_destructure_index(v, idx) (i64, i64) i64
  Tungsten.export!("w_destructure_index")
  if __wv_is_array?(v)
    return w_array_get(v, __wv_box_int(idx))
  idx == 0 ? v : 0

fn w_destructure_rest(v, head_n, tail_n) (i64, i64, i64) i64
  Tungsten.export!("w_destructure_rest")
  if !__wv_is_array?(v)
    out = w_array_new_empty()
    if head_n == 0 && tail_n == 0 && v != 0
      w_array_push(out, v)
    return out
  am = WArrayMetaView.at(__wv_arr_ptr(v))
  sz = am$size ## i64
  cnt = sz - head_n - tail_n
  if cnt <= 0
    return w_array_new_empty()
  out = w_array_new(65, cnt)
  i = 0
  while i < cnt
    w_array_push(out, w_array_get(v, __wv_box_int(head_n + i)))
    i += 1
  out

fn w_destructure_suffix(v, head_n, tail_n, suf_idx) (i64, i64, i64, i64) i64
  Tungsten.export!("w_destructure_suffix")
  if !__wv_is_array?(v)
    return 0
  sz = WArrayMetaView.at(__wv_arr_ptr(v))$size ## i64
  base = sz - tail_n
  if base < head_n
    base = head_n
  pos = base + suf_idx
  pos < sz ? w_array_get(v, __wv_box_int(pos)) : 0

fn __typename_base_eq(cls_cstr, tn_ptr, tn_len) (i64, i64, i64) bool
  i = 0
  while true
    ca = raw_load_u8(cls_cstr, i) ## i64
    cb = i < tn_len ? (raw_load_u8(tn_ptr, i) ## i64) : 0
    if ca == 36
      ca = 0
    if cb == 36
      cb = 0
    if ca != cb
      return false
    if ca == 0
      return true
    i += 1
  false

fn __primitive_isa_name?(v, tn_ptr, tn_len) (i64, i64, i64) bool
  if __wv_is_int?(v)
    return __typename_base_eq(w_rt_as_str(wvalue_bits("Int")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Integer")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Real")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Number")), tn_ptr, tn_len)
  if __wv_is_bigint?(v)
    return __typename_base_eq(w_rt_as_str(wvalue_bits("BigInt")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Int")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Integer")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Real")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Number")), tn_ptr, tn_len)
  if __wv_is_double?(v)
    return __typename_base_eq(w_rt_as_str(wvalue_bits("Float")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Real")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Number")), tn_ptr, tn_len)
  if __wv_is_array?(v)
    if WArrayMetaView.at(__wv_arr_ptr(v))$ebits == 8 && __typename_base_eq(w_rt_as_str(wvalue_bits("ByteArray")), tn_ptr, tn_len)
      return true
    return __typename_base_eq(w_rt_as_str(wvalue_bits("Array")), tn_ptr, tn_len)
  if __wv_is_body?(v) || __wv_is_wire_seq?(v)
    return __typename_base_eq(w_rt_as_str(wvalue_bits("Array")), tn_ptr, tn_len)
  k = __dispatch_key_inline(v)
  if k == 0x09
    return __typename_base_eq(w_rt_as_str(wvalue_bits("SmallArray")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Array")), tn_ptr, tn_len)
  if k == 0x92
    return __typename_base_eq(w_rt_as_str(wvalue_bits("BigArray")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Array")), tn_ptr, tn_len)
  if k == 0xFD
    return __typename_base_eq(w_rt_as_str(wvalue_bits("Decimal")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Real")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Number")), tn_ptr, tn_len)
  if k == 0xE2
    return __typename_base_eq(w_rt_as_str(wvalue_bits("Rational")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Real")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Number")), tn_ptr, tn_len)
  if k == 0xE1
    return __typename_base_eq(w_rt_as_str(wvalue_bits("Complex")), tn_ptr, tn_len) || __typename_base_eq(w_rt_as_str(wvalue_bits("Number")), tn_ptr, tn_len)
  if k == 0xD3
    if __typename_base_eq(w_rt_as_str(wvalue_bits("Codepoint")), tn_ptr, tn_len)
      return true
    if __typename_base_eq(w_rt_as_str(wvalue_bits("Char")), tn_ptr, tn_len)
      return (((v ## u64) >> 25) & 0x1FFFFF) < 128
  tn = w_type_name(v)
  sc = stack_alloc(16)
  ptr_store_u64(sc, 0, 0)
  ptr_store_u64(sc, 8, 0)
  tl = __str_ptr_len_fast(tn, ((tn ## u64) >> 1) & 7, sc, sc + 8)
  tp = ptr_load_u64(sc, 8) ## i64
  tl == tn_len && memcmp(tp, tn_ptr, tl) == 0

# Object is the root of every class but BlankSlate, its own superclass, and the
# classes that inherit from BlankSlate directly.
fn __beside_object?(v, object_kp) (i64, i64) bool
  Tungsten.noinline!
  blank = w_rt_as_str(wvalue_bits("BlankSlate")) ## i64
  cid = WObjectMetaView.at(v & -16)$class_id ## i64
  cur = ptr_load_u64(ccall_nobox("__rt_class_table_addr"), cid << 3) ## i64
  while cur != 0 && cur != object_kp
    name = WClassView.at(cur)$name ## i64
    if name != 0 && strcmp(name, blank) == 0
      return true
    cur = WClassView.at(cur)$superclass ## i64
  false

fn w_value_is_a(v, klass_v) (i64, i64) i64
  Tungsten.export!("w_value_is_a")
  if __wv_is_class?(klass_v)
    target_kp = klass_v & -16
    target_nm = WClassView.at(target_kp)$name ## i64
    if target_nm != 0 && raw_load_u8(target_nm) == 79 && strcmp(target_nm, w_cstr_object()) == 0
      return __wv_is_instance?(v) && __beside_object?(v, target_kp) ? 1 : 2
    if __wv_is_instance?(v)
      cid = WObjectMetaView.at(v & -16)$class_id ## i64
      ct = ccall_nobox("__rt_class_table_addr")
      cur = ptr_load_u64(ct, cid << 3) ## i64
      while cur != 0
        if cur == target_kp
          return 2
        cur = WClassView.at(cur)$superclass ## i64
      return 1
    if __wv_is_class?(v)
      return 1
    return __primitive_isa_name?(v, target_nm, target_nm != 0 ? strlen(target_nm) : 0) ? 2 : 1
  if __wv_is_stringy?(klass_v) || __wv_is_rope?(klass_v)
    kv = __wv_is_rope?(klass_v) ? w_rope_flatten(klass_v) : klass_v
    sc = stack_alloc(16)
    ptr_store_u64(sc, 0, 0)
    ptr_store_u64(sc, 8, 0)
    tn_len = __str_ptr_len_fast(kv, ((kv ## u64) >> 1) & 7, sc, sc + 8)
    tn_ptr = ptr_load_u64(sc, 8) ## i64
    if __wv_is_instance?(v)
      cid = WObjectMetaView.at(v & -16)$class_id ## i64
      ct = ccall_nobox("__rt_class_table_addr")
      cur = ptr_load_u64(ct, cid << 3) ## i64
      while cur != 0
        knm = WClassView.at(cur)$name ## i64
        if knm != 0 && __typename_base_eq(knm, tn_ptr, tn_len)
          return 2
        cur = WClassView.at(cur)$superclass ## i64
      return 1
    if __wv_is_class?(v)
      knm = WClassView.at(v & -16)$name ## i64
      return (knm != 0 && __typename_base_eq(knm, tn_ptr, tn_len)) ? 2 : 1
    return __primitive_isa_name?(v, tn_ptr, tn_len) ? 2 : 1
  1

# ---- Method Lookup, Native `.w` 4-Way PIC & Monomorphic IC Dispatch ----

fn __method_lookup_chain(kp_in, name_wv, is_static, want_arity) (i64, i64, bool, i64) i64
  sym = __wv_is_symbol?(name_wv) ? name_wv : w_str_to_sym(name_wv)
  h = w_rt_hash_value_fast(sym)
  kp = kp_in ## i64
  while kp != 0
    kv = WClassView.at(kp)
    tab = (is_static ? kv$static_methods : kv$methods) ## i64
    cap = (is_static ? kv$static_method_capacity : kv$method_capacity) ## i64
    if tab != 0 && cap > 0
      mask = (cap - 1) ## u64
      slot = (h & mask) ## i64
      fallback = 0
      while true
        mp = tab + slot * 40
        mv = WMethodView.at(mp)
        mn = mv$name ## i64
        if mn == 0
          break
        if mn == sym || w_rt_hash_key_eq(mn, sym) != 0
          if want_arity < 0
            return mp
          if mv$arity == (want_arity ## i32)
            return mp
          if fallback == 0 && want_arity >= (mv$min_arity ## i64) && (mv$splat_index_plus_one != 0 || want_arity <= (mv$arity ## i64))
            fallback = mp
        slot = (((slot + 1) ## u64) & mask) ## i64
      if fallback != 0
        return fallback
    kp = kv$superclass ## i64
  0

# 4-way associative per-thread PIC lookup & publish (thread-safe with zero locks/atomics!)
fn __pic_bucket_ptr(cache) (i64) i64
  Tungsten.alwaysinline!
  tls = WRtCoreTls.at(__rt_tls())
  pt = tls$pic_table_ptr ## i64
  if pt == 0
    return 0
  idx = (((cache ## u64) >> 3) ^ ((cache ## u64) >> 11)) & 1023
  pt + ((idx << 7) ## i64)

fn __pic_lookup(cache, key, arity_out) (i64, u64, i64) i64
  Tungsten.inline!
  bp = __pic_bucket_ptr(cache)
  if bp == 0
    return 0
  c_u = cache ## u64
  w = 0
  while w < 4
    wv = WPicWayView.at(bp + (w << 5))
    if wv$cache_addr == c_u && wv$type_key == key
      ptr_store_u32(arity_out, wv$arity ## u32)
      return wv$fn_ptr ## i64
    w += 1
  0

fn __pic_publish(cache, key, fn_ptr, arity) (i64, u64, i64, i64) i64
  tls = WRtCoreTls.at(__rt_tls())
  pt = tls$pic_table_ptr ## i64
  if pt == 0
    pt = calloc(1024, 128) ## i64
    tls$pic_table_ptr = pt ## u64
  idx = (((cache ## u64) >> 3) ^ ((cache ## u64) >> 11)) & 1023
  bp = pt + ((idx << 7) ## i64)
  c_u = cache ## u64
  # Update existing way or pick next round-robin slot stored in way0$age
  w = 0
  while w < 4
    wv = WPicWayView.at(bp + (w << 5))
    if wv$cache_addr == 0 || (wv$cache_addr == c_u && wv$type_key == key)
      wv$cache_addr = c_u
      wv$type_key = key
      wv$fn_ptr = fn_ptr ## u64
      wv$arity = arity ## i32
      return 0
    w += 1
  w0 = WPicWayView.at(bp)
  vic = (w0$age & 3) ## i64
  w0$age = w0$age + 1
  vw = WPicWayView.at(bp + (vic << 5))
  vw$cache_addr = c_u
  vw$type_key = key
  vw$fn_ptr = fn_ptr ## u64
  vw$arity = arity ## i32
  0

fn __ic_publish(cache, key, fn_ptr, arity) (i64, u64, i64, i64) i64
  k_i = key ## i64
  if cache == 0 || fn_ptr == 0 || k_i == 0 || k_i == -1
    return 0
  cur_i = raw_atomic_load_u64(cache) ## i64
  if cur_i != 0 && cur_i != -1 && cur_i != k_i
    old_fp = ptr_load_u64(cache, 16) ## i64
    old_ar = ((ptr_load_u32(cache, 8) ## i64) << 32) >> 32
    if old_fp != 0 && (raw_atomic_load_u64(cache) ## i64) == cur_i
      __pic_publish(cache, cur_i ## u64, old_fp, old_ar)
  __pic_publish(cache, key, fn_ptr, arity)
  if cur_i == -1
    return 0
  if raw_atomic_cas_u64(cache, cur_i ## u64, (-1) ## u64) == 0
    return 0
  raw_atomic_store_u64(cache + 16, fn_ptr ## u64)
  raw_atomic_store_u32(cache + 8, arity ## u32)
  raw_atomic_store_u64(cache, key)
  0

fn __invoke_spread_fn(fn_ptr, recv, args_ptr, argc, expected_args) (i64, i64, i64, i64, i64) i64
  if expected_args > 8
    if argc >= expected_args
      return ccall_nobox("__rt_call_fn2", fn_ptr, recv, args_ptr)
    sbuf = expected_args <= 64 ? stack_alloc(512) : (malloc(expected_args << 3) ## i64)
    si = 0
    while si < expected_args
      ptr_store_u64(sbuf, si << 3, (si < argc ? ptr_load_u64(args_ptr, si << 3) : (0 ## u64)))
      si += 1
    res = ccall_nobox("__rt_call_fn2", fn_ptr, recv, sbuf)
    if expected_args > 64
      free(sbuf)
    return res
  a0 = argc > 0 ? (ptr_load_u64(args_ptr, 0) ## i64) : 0
  a1 = argc > 1 ? (ptr_load_u64(args_ptr, 8) ## i64) : 0
  a2 = argc > 2 ? (ptr_load_u64(args_ptr, 16) ## i64) : 0
  a3 = argc > 3 ? (ptr_load_u64(args_ptr, 24) ## i64) : 0
  if expected_args == 0
    return ccall_nobox("__rt_call_fn1", fn_ptr, recv)
  if expected_args == 1
    return ccall_nobox("__rt_call_fn2", fn_ptr, recv, a0)
  if expected_args == 2
    return ccall_nobox("__rt_call_fn3", fn_ptr, recv, a0, a1)
  if expected_args == 3
    return ccall_nobox("__rt_call_fn4", fn_ptr, recv, a0, a1, a2)
  if expected_args == 4
    return ccall_nobox("__rt_call_fn5", fn_ptr, recv, a0, a1, a2, a3)
  a4 = argc > 4 ? (ptr_load_u64(args_ptr, 32) ## i64) : 0
  if expected_args == 5
    return ccall_nobox("__rt_call_fn6", fn_ptr, recv, a0, a1, a2, a3, a4)
  a5 = argc > 5 ? (ptr_load_u64(args_ptr, 40) ## i64) : 0
  if expected_args == 6
    return ccall_nobox("__rt_call_fn7", fn_ptr, recv, a0, a1, a2, a3, a4, a5)
  a6 = argc > 6 ? (ptr_load_u64(args_ptr, 48) ## i64) : 0
  if expected_args == 7
    return ccall_nobox("__rt_call_fn8", fn_ptr, recv, a0, a1, a2, a3, a4, a5, a6)
  a7 = argc > 7 ? (ptr_load_u64(args_ptr, 56) ## i64) : 0
  ccall_nobox("__rt_call_fn9", fn_ptr, recv, a0, a1, a2, a3, a4, a5, a6, a7)

fn __construct_cached(recv, fn_ptr, expected, args_ptr) (i64, i64, i64, i64) i64
  Tungsten.noinline!
  obj = w_object_new(recv)
  __invoke_spread_fn(fn_ptr, obj, args_ptr, expected, expected)
  obj

# Native `.w` builtin IC handlers for Hash & StringBuffer & Universal methods!
fn __ic_hash_get_fn(r, a, c) (i64, i64, i64) i64
  w_hash_get(r, ptr_load_u64(a) ## i64)

fn __ic_hash_set_fn(r, a, c) (i64, i64, i64) i64
  w_hash_set(r, ptr_load_u64(a) ## i64, ptr_load_u64(a, 8) ## i64)

fn __ic_hash_has_key_fn(r, a, c) (i64, i64, i64) i64
  w_hash_has_key(r, ptr_load_u64(a) ## i64)

fn __ic_hash_keys_fn(r, a, c) (i64, i64, i64) i64
  w_hash_keys(r)

fn __ic_hash_values_fn(r, a, c) (i64, i64, i64) i64
  w_hash_values(r)

fn __ic_hash_delete_fn(r, a, c) (i64, i64, i64) i64
  w_hash_delete(r, ptr_load_u64(a) ## i64)

fn __ic_strbuf_to_s_fn(r, a, c) (i64, i64, i64) i64
  w_strbuf_to_s(r)

fn __ic_strbuf_append_fn(r, a, c) (i64, i64, i64) i64
  w_strbuf_append(r, w_to_s(ptr_load_u64(a) ## i64))

# Direct typed calls can still see a different receiver at a join.
# Guard before decoding the header and preserve normal lookup on a miss.
fn w_strbuf_size(r) (i64) i64
  Tungsten.export!("w_strbuf_size")
  if !__wv_is_strbuf?(r)
    return w_method_call_0(r, wvalue_bits(:size))
  w_int(WStrBufView.at(r & -16)$size ## i64)

fn w_strbuf_clear(r) (i64) i64
  Tungsten.export!("w_strbuf_clear")
  if !__wv_is_strbuf?(r)
    return w_method_call_0(r, wvalue_bits(:clear))
  sv = WStrBufView.at(r & -16)
  sv$flags = 64
  sv$size = 0
  raw_store_u8(sv$data ## i64, 0)
  r

fn __bind_and_invoke_method(mp, self_wv, src_ptr, argc) (i64, i64, i64, i64) i64
  mv = WMethodView.at(mp)
  expected = (mv$arity ## i64) - 1
  if expected <= 0
    return ccall_nobox("__rt_call_fn1", mv$fn_ptr ## i64, self_wv)
  splat = (mv$splat_index_plus_one ## i64) - 1
  has_block = mv$has_block != 0
  kw_count = mv$kw_count ## i64
  if splat < 0 && !has_block && kw_count == 0 && expected <= 8
    return __invoke_spread_fn(mv$fn_ptr ## i64, self_wv, src_ptr, argc, expected)
  need_heap = expected > 64
  buf = need_heap ? (malloc(expected << 3) ## i64) : stack_alloc(512)
  cap = expected
  trailing_block = 0
  has_tb = false
  eff_argc = argc
  if has_block && eff_argc > 0
    last_v = ptr_load_u64(src_ptr, (eff_argc - 1) << 3) ## i64
    if __wv_is_closure?(last_v) && (splat >= 0 || eff_argc < expected)
      trailing_block = last_v
      has_tb = true
      eff_argc -= 1
  if splat < 0
    pos_exp = has_tb ? (expected - 1) : expected
    i = 0
    while i < pos_exp && i < cap
      ptr_store_u64(buf, i << 3, (i < eff_argc ? ptr_load_u64(src_ptr, i << 3) : (0 ## u64)))
      i += 1
    if has_tb && expected - 1 < cap
      ptr_store_u64(buf, (expected - 1) << 3, trailing_block ## u64)
    r0 = __invoke_spread_fn(mv$fn_ptr ## i64, self_wv, buf, expected, expected)
    if need_heap
      free(buf)
    return r0
  non_blk = has_block ? (expected - 1) : expected
  trailing_pos = non_blk - splat - 1 - kw_count
  if trailing_pos < 0
    trailing_pos = 0
  kwh = 0
  has_kwh = false
  if kw_count > 0 && eff_argc > 0
    cand_kw = ptr_load_u64(src_ptr, (eff_argc - 1) << 3) ## i64
    if __wv_is_hash?(cand_kw) && (WHashMetaView.at(cand_kw & -16)$flags & 4) != 0
      kwh = cand_kw
      has_kwh = true
      eff_argc -= 1
  i = 0
  while i < splat && i < cap
    ptr_store_u64(buf, i << 3, (i < eff_argc ? ptr_load_u64(src_ptr, i << 3) : (0 ## u64)))
    i += 1
  rest_cnt = eff_argc - splat - trailing_pos
  if rest_cnt < 0
    rest_cnt = 0
  rest = w_array_new(65, rest_cnt)
  ri = 0
  while ri < rest_cnt
    w_array_push(rest, ptr_load_u64(src_ptr, (splat + ri) << 3) ## i64)
    ri += 1
  if splat < cap
    ptr_store_u64(buf, splat << 3, rest ## u64)
  t = 0
  while t < trailing_pos
    slot = splat + 1 + t
    src_i = eff_argc - trailing_pos + t
    if slot < cap
      ptr_store_u64(buf, slot << 3, (src_i >= splat && src_i < eff_argc) ? ptr_load_u64(src_ptr, src_i << 3) : (0 ## u64))
    t += 1
  first_kw = splat + 1 + trailing_pos
  ki = 0
  while ki < kw_count
    slot = first_kw + ki
    if slot < cap
      ptr_store_u64(buf, slot << 3, ((ki == 0 && has_kwh) ? kwh : 0) ## u64)
    ki += 1
  if has_block && expected - 1 < cap
    ptr_store_u64(buf, (expected - 1) << 3, (has_tb ? trailing_block : 0) ## u64)
  r1 = __invoke_spread_fn(mv$fn_ptr ## i64, self_wv, buf, expected, expected)
  if need_heap
    free(buf)
  r1

fn __sym_eq_ascii(sym, w0, w1, len) (i64, u64, u64, i64) bool
  Tungsten.inline!
  if ((sym >> 48) & 0xFFFF) != 0xFFF9
    return false
  mode = (sym >> 1) & 7
  if mode == 6
    idx = (sym >> 4) & 0xFFFFFF
    base = WStringSlabView.at(ccall_nobox("__rt_string_slab_addr"))$base ## i64
    slot = base + (idx << 5) ## i64
    if (raw_load_u8(slot, 1) ## i64) != len
      return false
    buf = stack_alloc(16)
    ptr_store_u64(buf, w0)
    ptr_store_u64(buf, 8, w1)
    return memcmp(slot + 2, buf, len) == 0
  if mode == 7
    ws = sym & 0x0000_FFFF_FFFF_FFF0 ## i64
    if ((WStringMetaView.at(ws)$len_flags ## i64) & 0x7FFF_FFFF) != len
      return false
    buf2 = stack_alloc(16)
    ptr_store_u64(buf2, w0)
    ptr_store_u64(buf2, 8, w1)
    return memcmp(ws + 16, buf2, len) == 0
  false

fn __arr_eb_is_float?(eb) (i64) bool
  Tungsten.alwaysinline!
  eb < 0

fn __arr_eb_is_signed_int?(eb) (i64) bool
  Tungsten.alwaysinline!
  eb == 66 || eb == 33 || eb == 104 || eb == 108 || eb == 116

fn __dispatch_ic_array_min_max(ap, recv, is_max) (i64, i64, bool) i64
  am = WArrayMetaView.at(ap)
  eb = am$ebits ## i64
  if eb == 65
    n = am$size ## i64
    if n == 0
      return 0
    sl = (am$slots ## i64) + ((am$start ## i64) << 3)
    best = ptr_load_u64(sl, 0) ## i64
    i = 1 ## i64
    while i < n
      v = ptr_load_u64(sl, i << 3) ## i64
      cmp = w_rt_sort_compare(v, best)
      if is_max ? (cmp > 0) : (cmp < 0)
        best = v
      i += 1
    return best
  if is_max
    if __arr_eb_is_float?(eb)
      return ccall_nobox("w_array_max_float", recv)
    return __arr_eb_is_signed_int?(eb) ? ccall_nobox("w_array_max_signed", recv) : ccall_nobox("w_array_max_unsigned", recv)
  if __arr_eb_is_float?(eb)
    return ccall_nobox("w_array_min_float", recv)
  __arr_eb_is_signed_int?(eb) ? ccall_nobox("w_array_min_signed", recv) : ccall_nobox("w_array_min_unsigned", recv)

fn __dispatch_ic_array_sum(ap, recv, init_v, has_init) (i64, i64, i64, bool) i64
  am = WArrayMetaView.at(ap)
  eb = am$ebits ## i64
  if eb == 65
    n = am$size ## i64
    acc = has_init ? init_v : (0xFFFA_0000_0000_0000 ## i64)
    if n == 0
      return acc
    sl = (am$slots ## i64) + ((am$start ## i64) << 3)
    # 0 has no unit: quantities and money add up from the first of them.
    first = ptr_load_u64(sl, 0) ## i64
    if !has_init && !__wv_is_int?(first) && ccall_nobox("w_rt_has_unit", first) != 0
      acc = first
      i = 1 ## i64
      while i < n
        acc = ccall_nobox("w_add", acc, ptr_load_u64(sl, i << 3) ## i64)
        i += 1
      return acc
    if __wv_is_int?(acc) && __wv_is_int?(ptr_load_u64(sl, 0) ## i64)
      isum = __wv_as_int(acc)
      i = 0 ## i64
      all_fit = true
      while i < n
        v = ptr_load_u64(sl, i << 3) ## i64
        if !__wv_is_int?(v)
          all_fit = false
          break
        vi = __wv_as_int(v)
        # Guard 48-bit immediate overflow before accumulating
        if isum > 0x3FFF_FFFF_FFFF || isum < -0x4000_0000_0000
          all_fit = false
          break
        isum += vi
        i += 1
      acc = w_int(isum)
      if all_fit
        return acc
      while i < n
        acc = ccall_nobox("w_add", acc, ptr_load_u64(sl, i << 3) ## i64)
        i += 1
      return acc
    i = 0 ## i64
    while i < n
      acc = ccall_nobox("w_add", acc, ptr_load_u64(sl, i << 3) ## i64)
      i += 1
    return acc
  tot = __arr_eb_is_float?(eb) ? ccall_nobox("w_array_sum_float", recv) : (__arr_eb_is_signed_int?(eb) ? ccall_nobox("w_array_sum_signed", recv) : ccall_nobox("w_array_sum_unsigned", recv))
  has_init ? ccall_nobox("w_add", init_v, tot) : tot

# ---- Arity contracts ----
#
# A builtin arm of w_method_dispatch answers only a call with an argument count
# it takes; a trailing block counts as one argument. Any other count falls
# through the arms, and before the dispatcher picks a Core method by name alone
# or reports an undefined method, __arity_check raises the ArgumentError the
# compiler (E_LOWER_ARITY) and the interpreter raise. Calls that match never get
# there. TUNGSTEN_ARITY=off drops surplus arguments instead.

fn __arity_unchecked?() bool
  Tungsten.cold!
  Tungsten.noinline!
  mode = getenv(w_rt_as_str(wvalue_bits("TUNGSTEN_ARITY"))) ## i64
  mode != 0 && strcmp(mode, w_rt_as_str(wvalue_bits("off"))) == 0

fn __argc_in?(argc, lo, hi) (i64, i64, i64) bool
  Tungsten.alwaysinline!
  argc >= lo && (argc <= hi || __arity_unchecked?())

# Is the NUL-terminated name one of the space-separated names in list? The list
# is a literal, which the runtime allocates for each call, so it ends here.
fn __arity_names?(list, name) (i64, i64) bool
  Tungsten.cold!
  Tungsten.noinline!
  found = __names_include?(w_rt_as_str(list), name)
  __str_release_temp(list)
  found

fn __names_include?(names, name) (i64, i64) bool
  n = strlen(name)
  word = names ## i64
  while true
    i = 0 ## i64
    while i < n && raw_load_u8(word, i) == raw_load_u8(name, i)
      i += 1
    c = raw_load_u8(word, i) ## i64
    if i == n && (c == 0 || c == 32)
      return true
    while c != 0 && c != 32
      i += 1
      c = raw_load_u8(word, i)
    if c == 0
      return false
    word += i + 1
  false

# The argument counts a runtime-backed method takes, as lo << 8 | hi, or -1 for
# a name with no builtin. compiler/lib/builtin_arity.w states the same counts;
# scripts/check-core-dispatch-contracts.rb compares the two.
fn __builtin_arity(label, name) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  if label == wvalue_bits("WIRE")
    return 0x000 if __arity_names?(wvalue_bits("size"), name)
    return 0x101 if __arity_names?(wvalue_bits("\[]"), name)
    return 0x202 if __arity_names?(wvalue_bits("\[]="), name)
  if label == wvalue_bits("Array")
    return 0x000 if __arity_names?(wvalue_bits("pop shift min max fastsum sumsq cos sin sqrt exp log tan"), name)
    return 0x001 if __arity_names?(wvalue_bits("sort stable_sort sum each any? all? none? count"), name)
    return 0x101 if __arity_names?(wvalue_bits("push \[] has? get include? unshift view dot"), name)
    return 0x101 if __arity_names?(wvalue_bits("find_index index last_index"), name)
    return 0x202 if __arity_names?(wvalue_bits("\[]= set replace_byte! slice"), name)
  if label == wvalue_bits("String")
    return 0x000 if __arity_names?(wvalue_bits("valid_utf8? codes strip ltrim rtrim to_f to_sym"), name)
    return 0x000 if __arity_names?(wvalue_bits("size length to_d"), name)
    return 0x001 if __arity_names?(wvalue_bits("to_i split"), name)
    return 0x002 if __arity_names?(wvalue_bits("lchs"), name)
    return 0x101 if __arity_names?(wvalue_bits("\[] concat append << prepend include? repeat =~ match?"), name)
    return 0x102 if __arity_names?(wvalue_bits("slice index rindex"), name)
    return 0x202 if __arity_names?(wvalue_bits("replace gsub"), name)
  if label == wvalue_bits("Hash")
    return 0x000 if __arity_names?(wvalue_bits("keys values"), name)
    return 0x001 if __arity_names?(wvalue_bits("each"), name)
    return 0x101 if __arity_names?(wvalue_bits("has_key? merge! delete get \[]"), name)
    return 0x202 if __arity_names?(wvalue_bits("set \[]="), name)
  if label == wvalue_bits("Int")
    return 0x000 if __arity_names?(wvalue_bits("to_d"), name)
    return 0x001 if __arity_names?(wvalue_bits("times each"), name)
  if label == wvalue_bits("StringBuffer")
    return 0x000 if __arity_names?(wvalue_bits("to_s clear"), name)
    return 0x101 if __arity_names?(wvalue_bits("include? starts_with? append << \[]"), name)
  if label == wvalue_bits("BigArray")
    return 0x101 if __arity_names?(wvalue_bits("\[] get push"), name)
    return 0x202 if __arity_names?(wvalue_bits("\[]= set subview"), name)
  if label == wvalue_bits("SmallArray")
    return 0x101 if __arity_names?(wvalue_bits("\[] get"), name)
    return 0x202 if __arity_names?(wvalue_bits("\[]= set"), name)
  if label == wvalue_bits("Socket")
    return 0x000 if __arity_names?(wvalue_bits("accept close alpn_protocol"), name)
    return 0x001 if __arity_names?(wvalue_bits("read shutdown"), name)
    return 0x002 if __arity_names?(wvalue_bits("serve_http"), name)
    return 0x101 if __arity_names?(wvalue_bits("read_exact write write_bytes set_timeout"), name)
    return 0x303 if __arity_names?(wvalue_bits("read_into write_slice"), name)
  if label == wvalue_bits("Mmap")
    return 0x000 if __arity_names?(wvalue_bits("close"), name)
    return 0x101 if __arity_names?(wvalue_bits("byte_at \[]"), name)
    return 0x303 if __arity_names?(wvalue_bits("view_at"), name)
  -1

# The runtime-backed class a receiver's builtins belong to, or 0.
fn __builtin_label(recv, key) (i64, u64) i64
  Tungsten.cold!
  return wvalue_bits("WIRE") if __wv_is_wire?(recv)
  return wvalue_bits("String") if __wv_is_stringy?(recv)
  return wvalue_bits("Array") if __wv_is_array?(recv)
  return wvalue_bits("Hash") if __wv_is_hash?(recv)
  return wvalue_bits("Int") if __wv_is_int?(recv)
  return wvalue_bits("StringBuffer") if __wv_is_strbuf?(recv)
  return wvalue_bits("BigArray") if key == 0x92
  return wvalue_bits("SmallArray") if key == 0x09
  return wvalue_bits("Socket") if key == 0x83
  return wvalue_bits("Mmap") if key == 0x91
  0

# Whether a built-in value has the method: from the source of its class, or from
# the runtime itself.
fn __value_responds?(recv, key, name) (i64, u64, i64) bool
  Tungsten.cold!
  Tungsten.noinline!
  tc = WRtCoreState.at(__rt_state())$type_class_ptr ## i64
  if key < 256 && tc != 0
    tkey = (key == 0xF9 && (recv & 1) == 1 && ptr_load_u16(tc, 0xF7 << 1) > 0) ? 0xF7 : (key ## i64)
    cid = ptr_load_u16(tc, tkey << 1) ## i64
    if cid > 0 && __method_lookup_chain(ptr_load_u64(ccall_nobox("__rt_class_table_addr"), (cid - 1) << 3) ## i64, name, false, -1) != 0
      return true
  label = __builtin_label(recv, key)
  label != 0 && __builtin_arity(label, w_rt_as_str(name)) >= 0

# hi < 0 is a rest parameter; label is 0 for a method with Core source.
fn __arity_error(label, sym, lo, hi, argc) (i64, i64, i64, i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  name = sym & -2
  sb = w_strbuf_new(__wv_box_int(192))
  w_strbuf_append(sb, wvalue_bits("'"))
  w_strbuf_append(sb, name)
  w_strbuf_append(sb, wvalue_bits("' takes "))
  if hi < 0
    w_strbuf_append(sb, wvalue_bits("at least "))
  w_strbuf_append(sb, w_int_to_s_fast(lo))
  if hi > lo
    w_strbuf_append(sb, wvalue_bits(".."))
    w_strbuf_append(sb, w_int_to_s_fast(hi))
  noun = wvalue_bits(" arguments") ## i64
  if lo == 1 && hi == 1
    noun = wvalue_bits(" argument")
  w_strbuf_append(sb, noun)
  w_strbuf_append(sb, wvalue_bits(", got "))
  w_strbuf_append(sb, w_int_to_s_fast(argc))
  w_strbuf_append(sb, wvalue_bits(" — arguments are never silently dropped or padded"))
  if label != 0
    w_strbuf_append(sb, wvalue_bits("; "))
    w_strbuf_append(sb, label)
    w_strbuf_append(sb, wvalue_bits("#"))
    w_strbuf_append(sb, name)
    w_strbuf_append(sb, wvalue_bits(" is a runtime builtin with a fixed signature, so fix the call"))
  __trace_loc_from_miss()
  w_raise_error_named(w_rt_as_str(wvalue_bits("ArgumentError")), w_rt_as_str(w_strbuf_to_s(sb)))

# Raise when `recv.sym` exists but takes no call with argc arguments: a builtin,
# a Core method on the class chain from kp (the message gives the union of its
# overloads), or a method every value has. Otherwise return.
fn __arity_check(recv, key, kp_in, sym, argc) (i64, u64, i64, i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  if __arity_unchecked?()
    return 0
  name = w_rt_as_str(sym) ## i64
  label = __builtin_label(recv, key)
  if label != 0
    contract = __builtin_arity(label, name)
    if contract >= 0 && (argc < (contract >> 8) || argc > (contract & 255))
      return __arity_error(label, sym, contract >> 8, contract & 255, argc)
  lo = -1 ## i64
  hi = -1 ## i64
  rest = false
  kp = kp_in ## i64
  while kp != 0
    kv = WClassView.at(kp)
    tab = kv$methods ## i64
    cap = tab != 0 ? (kv$method_capacity ## i64) : 0
    i = 0 ## i64
    while i < cap
      mv = WMethodView.at(tab + i * 40)
      mn = mv$name ## i64
      if mn != 0 && (mn == sym || w_rt_hash_key_eq(mn, sym) != 0)
        min = (mv$min_arity ## i64) - 1
        max = (mv$arity ## i64) - 1
        if lo < 0 || min < lo
          lo = min
        if max > hi
          hi = max
        if mv$splat_index_plus_one != 0
          rest = true
      i += 1
    kp = kv$superclass ## i64
  if lo < 0
    if __arity_names?(wvalue_bits("to_s hash nil?"), name)
      lo = 0
      hi = 0
    elsif __arity_names?(wvalue_bits("== != <=> is_a? respond_to?"), name)
      lo = 1
      hi = 1
  if lo >= 0 && (argc < lo || (argc > hi && !rest))
    return __arity_error(0, sym, lo, rest ? -1 : hi, argc)
  0

# The method a Core class gives a call. One of that name that does not take argc
# arguments is an error; only TUNGSTEN_ARITY=off still pads or truncates.
fn __core_method_lookup(kp, recv, key, sym, argc) (i64, i64, u64, i64, i64) i64
  mp = __method_lookup_chain(kp, sym, false, argc + 1)
  if mp == 0
    mp = __method_lookup_chain(kp, sym, false, -1)
    if mp != 0
      __arity_check(recv, key, kp, sym, argc)
  mp

fn __no_constructor_error(kp, argc) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  cls = w_string(WClassView.at(kp)$name ## i64)
  sb = w_strbuf_new(__wv_box_int(320))
  w_strbuf_append(sb, cls)
  w_strbuf_append(sb, wvalue_bits(".new: no constructor accepts "))
  w_strbuf_append(sb, w_int_to_s_fast(argc))
  w_strbuf_append(sb, wvalue_bits(" argument(s). Define `-> new(@field)` on "))
  w_strbuf_append(sb, cls)
  w_strbuf_append(sb, wvalue_bits(" -- `init`/`initialize` are not constructor hooks in Tungsten, and `ro :field` / `- data` declarations do not generate a constructor."))
  __trace_loc_from_miss()
  w_raise(w_strbuf_to_s(sb))

fn w_method_dispatch(recv_in, name_in, args_arr_ptr, args_arr_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_rt_method_dispatch")
  Tungsten.noinline!
  recv = recv_in ## i64
  if __wv_is_rope?(recv)
    recv = w_rope_flatten(recv)
  sym = __wv_is_symbol?(name_in) ? name_in : w_str_to_sym(name_in)
  am = WArrayMetaView.at(args_arr_ptr)
  argc = am$size ## i64
  slots = (am$slots ## i64) + ((am$start ## i64) << 3)

  # 1. WIRE records & sequences
  if __wv_is_wire?(recv)
    if sym == __wv_sso_sym2(91, 93) && argc == 1
      k = ptr_load_u64(slots) ## i64
      if __wv_is_wire_seq?(recv)
        return __wv_is_int?(k) ? w_wire_sequence_get(recv, __wv_as_int(k)) : 0
      return w_wire_field_load_nil(recv, k)
    if sym == __wv_sso_sym3(91, 93, 61) && argc == 2
      k = ptr_load_u64(slots) ## i64
      val = ptr_load_u64(slots, 8) ## i64
      if __wv_is_wire_seq?(recv)
        return w_wire_sequence_set(recv, __wv_as_int(k), val)
      return w_wire_field_store(recv, k, val)
    if sym == __wv_sso_sym4(115, 105, 122, 101) && argc == 0 && __wv_is_wire_seq?(recv)
      return __wv_box_int(w_wire_sequence_size(recv))

  # 2. Closure#call
  if __wv_is_closure?(recv) && sym == __wv_sso_sym4(99, 97, 108, 108) # :call
    if argc == 0
      return w_closure_call_0(recv)
    if argc == 1
      return w_closure_call_1(recv, ptr_load_u64(slots) ## i64)
    if argc == 2
      return w_closure_call_2(recv, ptr_load_u64(slots) ## i64, ptr_load_u64(slots, 8) ## i64)
    if argc == 3
      return w_closure_call_3(recv, ptr_load_u64(slots) ## i64, ptr_load_u64(slots, 8) ## i64, ptr_load_u64(slots, 16) ## i64)
    return w_closure_call_4(recv, ptr_load_u64(slots) ## i64, ptr_load_u64(slots, 8) ## i64, ptr_load_u64(slots, 16) ## i64, ptr_load_u64(slots, 24) ## i64)

  st = WRtCoreState.at(__rt_state())
  ct = ccall_nobox("__rt_class_table_addr")
  key = __dispatch_key_inline(recv)

  # 3. Builtin IC methods (precede type-class source methods, matching w_method_call_slow!)
  if __wv_is_stringy?(recv)
    if sym == ((0xFFF9_0000_0000_000B | (0x6563696C73 << 4)) ## i64) && __argc_in?(argc, 1, 2) # :slice
      if argc >= 2
        return w_string_slice_raw(recv, __text_position(ptr_load_u64(slots) ## i64), __text_position(ptr_load_u64(slots, 8) ## i64))
      return w_string_pick(recv, ptr_load_u64(slots) ## i64)
    if sym == __wv_sso_sym2(91, 93) && __argc_in?(argc, 1, 1) # :[]
      return w_string_pick(recv, ptr_load_u64(slots) ## i64)
    if (sym == __wv_sso_sym2(60, 60) || __sym_eq_ascii(sym, 0x7461636E6F63, 0, 6) || __sym_eq_ascii(sym, 0x646E65707061, 0, 6)) && __argc_in?(argc, 1, 1)
      return w_str_append(recv, ptr_load_u64(slots) ## i64)
    if __sym_eq_ascii(sym, 0x646E6570657270, 0, 7) && __argc_in?(argc, 1, 1) # :prepend
      return w_str_concat(w_text_argument(ptr_load_u64(slots) ## i64), recv)
    if __sym_eq_ascii(sym, 0x3F6564756C636E69, 0, 8) && __argc_in?(argc, 1, 1) # :include?
      found = __ask_pattern(recv, wvalue_bits("match?"), ptr_load_u64(slots) ## i64, 0, 1) ## i64
      if found != -1
        return found
      return w_string_index(recv, ptr_load_u64(slots) ## i64, 0) != 0 ? 2 : 1
    if __sym_eq_ascii(sym, 0x746165706572, 0, 6) && __argc_in?(argc, 1, 1) # :repeat
      return w_string_repeat(recv, ptr_load_u64(slots) ## i64)
    if sym == ((0xFFF9_0000_0000_000B | (0x7069727473 << 4)) ## i64) && __argc_in?(argc, 0, 0) # :strip
      return w_string_trim_ascii(recv, 1, 1)
    if sym == ((0xFFF9_0000_0000_000B | (0x6D6972746C << 4)) ## i64) && __argc_in?(argc, 0, 0) # :ltrim
      return w_string_trim_ascii(recv, 1, 0)
    if sym == ((0xFFF9_0000_0000_000B | (0x6D69727472 << 4)) ## i64) && __argc_in?(argc, 0, 0) # :rtrim
      return w_string_trim_ascii(recv, 0, 1)
    if sym == __wv_sso_sym4(116, 111, 95, 105) && __argc_in?(argc, 0, 1) # :to_i
      b = (argc >= 1 && __wv_is_int?(ptr_load_u64(slots) ## i64)) ? __wv_as_int(ptr_load_u64(slots) ## i64) : 10
      return w_string_to_i_base(recv, b)
    if sym == __wv_sso_sym4(116, 111, 95, 102) && __argc_in?(argc, 0, 0) # :to_f
      return w_string_to_f_direct(recv)
    if sym == __wv_sso_sym4(116, 111, 95, 100) && __argc_in?(argc, 0, 0) # :to_d
      return ccall_nobox("w_string_to_d_direct", recv)
    if __sym_eq_ascii(sym, 0x6D79735F6F74, 0, 6) && __argc_in?(argc, 0, 0) # :to_sym
      return w_str_to_sym(recv)
    if sym == ((0xFFF9_0000_0000_000B | (0x74696C7073 << 4)) ## i64) && __argc_in?(argc, 0, 1) # :split
      if argc >= 1
        found = __ask_pattern(recv, wvalue_bits("split"), ptr_load_u64(slots) ## i64, 0, 1) ## i64
        if found != -1
          return found
      return w_string_split(recv, argc >= 1 ? (ptr_load_u64(slots) ## i64) : 0, argc >= 1 ? 1 : 0)
    if (__sym_eq_ascii(sym, 0x6563616C706572, 0, 7) || sym == __wv_sso_sym4(103, 115, 117, 98)) && __argc_in?(argc, 2, 2) # :replace / :gsub
      old_v = ptr_load_u64(slots) ## i64
      new_v = ptr_load_u64(slots, 8) ## i64
      if __wv_is_closure?(new_v)
        w_text_type_error(new_v, wvalue_bits("String"))
      if !__wv_is_stringy?(new_v)
        new_v = w_to_s(new_v)
      # A pattern replaces its own matches: Regex#gsub(subject, replacement).
      found = __ask_pattern(recv, wvalue_bits("gsub"), old_v, new_v, 2) ## i64
      if found != -1
        return found
      return w_string_replace(recv, old_v, new_v)
    if sym == ((0xFFF9_0000_0000_000B | (0x7365646F63 << 4)) ## i64) && __argc_in?(argc, 0, 0) # :codes
      return w_string_codes(recv)
    if sym == ((0xFFF9_0000_0000_000B | (0x7372616863 << 4)) ## i64) && __argc_in?(argc, 0, 0) # :chars
      return w_string_chars(recv)
    if __sym_eq_ascii(sym, 0x65737265766572, 0, 7) && __argc_in?(argc, 0, 0) # :reverse
      return w_string_reverse(recv)
    if __sym_eq_ascii(sym, 0x74755F64696C6176, 0x3F3866, 11) && __argc_in?(argc, 0, 0) # :valid_utf8?
      sc = stack_alloc(16)
      ptr_store_u64(sc, 0, 0)
      ptr_store_u64(sc, 8, 0)
      sl = __str_ptr_len_fast(recv, ((recv ## u64) >> 1) & 7, sc, sc + 8)
      return __rt_sext32(ccall_nobox("w_rt_bytes_valid_utf8_p", ptr_load_u64(sc, 8) ## i64, sl) ## i64) != 0 ? 2 : 1
    if sym == __wv_sso_sym4(108, 99, 104, 115) && __argc_in?(argc, 0, 2) # :lchs
      sc = stack_alloc(16)
      ptr_store_u64(sc, 0, 0)
      ptr_store_u64(sc, 8, 0)
      sl = __str_ptr_len_fast(recv, ((recv ## u64) >> 1) & 7, sc, sc + 8)
      sp = ptr_load_u64(sc, 8) ## i64
      if argc > 0 && __wv_is_string?(ptr_load_u64(slots) ## i64)
        lang = w_rt_as_str(ptr_load_u64(slots) ## i64)
        bits = 64
        if argc >= 2
          a1 = ptr_load_u64(slots, 8) ## i64
          if __wv_is_hash?(a1) && (WHashMetaView.at(a1 & -16)$flags & 4) != 0
            bv = w_hash_get(a1, __wv_sso_sym4(98, 105, 116, 115))
            if bv != 0
              a1 = bv
          bits = w_to_i64(a1)
        lflags = ccall_nobox("w_rt_load_lang_flags", lang, bits) ## i64
        if lflags != 0
          if bits == 64
            return ccall_nobox("w_rt_string_to_lexchars_lang", sp, sl, lflags)
          if bits == 32
            return ccall_nobox("w_rt_string_to_lex32_lang", sp, sl, lflags)
          if bits == 16
            lex64 = ccall_nobox("w_rt_load_lang_flags", lang, 64) ## i64
            return ccall_nobox("w_rt_string_to_lex16_lang", sp, sl, lflags, lex64)
      return ccall_nobox("w_rt_string_to_lexchars", sp, sl)
    if sym == ((0xFFF9_0000_0000_000B | (0x7865646E69 << 4)) ## i64) && __argc_in?(argc, 1, 2) # :index
      return w_string_index(recv, ptr_load_u64(slots) ## i64, argc >= 2 ? (ptr_load_u64(slots, 8) ## i64) : 0)
    if __sym_eq_ascii(sym, 0x7865646E6972, 0, 6) && __argc_in?(argc, 1, 2) # :rindex
      return w_string_rindex(recv, ptr_load_u64(slots) ## i64, argc >= 2 ? (ptr_load_u64(slots, 8) ## i64) : 0)
    if (sym == __wv_sso_sym4(115, 105, 122, 101) || __sym_eq_ascii(sym, 0x6874676E656C, 0, 6)) && __argc_in?(argc, 0, 0) # :size / :length
      return __wv_box_int(w_string_byte_length(recv & -2))
    if __sym_eq_ascii(sym, 0x3F7974706D65, 0, 6) && __argc_in?(argc, 0, 0) # :empty?
      return w_string_byte_length(recv & -2) == 0 ? 2 : 1
    if __sym_eq_ascii(sym, 0x775F737472617473, 0x3F687469, 12) && __argc_in?(argc, 1, 1) # :starts_with?
      return w_fast_starts_with(recv & -2, ptr_load_u64(slots) ## i64, 0)
    if __sym_eq_ascii(sym, 0x7469775F73646E65, 0x3F68, 10) && __argc_in?(argc, 1, 1) # :ends_with?
      return w_fast_ends_with(recv & -2, ptr_load_u64(slots) ## i64, 0)
    if (sym == __wv_sso_sym2(61, 126) || __sym_eq_ascii(sym, 0x3F686374616D, 0, 6)) && __argc_in?(argc, 1, 1) # :=~ / :match?
      if !__wv_is_pattern?(ptr_load_u64(slots) ## i64)
        return w_text_type_error(ptr_load_u64(slots) ## i64, wvalue_bits("Regex"))
      return w_method_call_1(ptr_load_u64(slots) ## i64, __wv_sso_sym2(61, 126), recv)

  if __wv_is_array?(recv)
    ap = __wv_arr_ptr(recv)
    am2 = WArrayMetaView.at(ap)
    eb = am2$ebits ## i64
    if argc == 0 && __sym_eq_ascii(sym, 0x6874676E656C, 0, 6) # :length
      return __wv_box_int(am2$size ## i64)
    if (sym == __wv_sso_sym2(91, 93) || sym == __wv_sso_sym3(103, 101, 116)) && __argc_in?(argc, 1, 1)
      return w_array_get(recv, ptr_load_u64(slots) ## i64)
    if (sym == __wv_sso_sym3(91, 93, 61) || sym == __wv_sso_sym3(115, 101, 116)) && __argc_in?(argc, 2, 2)
      return w_array_set(recv, ptr_load_u64(slots) ## i64, ptr_load_u64(slots, 8) ## i64)
    if sym == __wv_sso_sym4(112, 117, 115, 104) && __argc_in?(argc, 1, 1) # :push
      return w_array_push(recv, ptr_load_u64(slots) ## i64)
    if sym == __wv_sso_sym3(112, 111, 112) && __argc_in?(argc, 0, 0) # :pop
      return ccall_nobox("w_array_pop", recv)
    if sym == ((0xFFF9_0000_0000_000B | (0x7466696873 << 4)) ## i64) && __argc_in?(argc, 0, 0) # :shift
      return ccall_nobox("w_array_shift", recv)
    if __sym_eq_ascii(sym, 0x74666968736E75, 0, 7) && __argc_in?(argc, 1, 1) # :unshift
      return ccall_nobox("w_array_unshift", recv, ptr_load_u64(slots) ## i64)
    if sym == __wv_sso_sym4(115, 111, 114, 116) && __argc_in?(argc, 0, 1) # :sort
      if argc >= 1 && __wv_is_closure?(ptr_load_u64(slots, (argc - 1) << 3) ## i64)
        return ccall_nobox("w_array_sort_block", recv, ptr_load_u64(slots, (argc - 1) << 3) ## i64)
      return ccall_nobox("w_array_sort", recv)
    if __sym_eq_ascii(sym, 0x735F656C62617473, 0x74726F, 11) && __argc_in?(argc, 0, 1) # :stable_sort
      if argc >= 1 && __wv_is_closure?(ptr_load_u64(slots, (argc - 1) << 3) ## i64)
        return ccall_nobox("w_array_sort_block", recv, ptr_load_u64(slots, (argc - 1) << 3) ## i64)
      return ccall_nobox("w_array_stable_sort", recv)
    if sym == ((0xFFF9_0000_0000_000B | (0x6563696C73 << 4)) ## i64) && __argc_in?(argc, 2, 2) # :slice
      return w_array_view(recv, ptr_load_u64(slots) ## i64, ptr_load_u64(slots, 8) ## i64)
    if sym == __wv_sso_sym4(118, 105, 101, 119) && __argc_in?(argc, 1, 1) # :view
      return ccall_nobox("w_array_reinterpret", recv, __wv_as_int(ptr_load_u64(slots) ## i64))
    if sym == __wv_sso_sym3(109, 105, 110) && argc == 0 # :min
      return __dispatch_ic_array_min_max(ap, recv, false)
    if sym == __wv_sso_sym3(109, 97, 120) && argc == 0 # :max
      return __dispatch_ic_array_min_max(ap, recv, true)
    if sym == __wv_sso_sym3(115, 117, 109) && argc <= 1 && (argc == 0 || !__wv_is_closure?(ptr_load_u64(slots) ## i64)) # :sum
      return __dispatch_ic_array_sum(ap, recv, argc >= 1 ? (ptr_load_u64(slots) ## i64) : 0, argc >= 1)
    if __sym_eq_ascii(sym, 0x6D757374736166, 0, 7) && __argc_in?(argc, 0, 0) # :fastsum
      if eb == 65
        return __dispatch_ic_array_sum(ap, recv, 0, false)
      return __arr_eb_is_float?(eb) ? ccall_nobox("w_array_fastsum_float", recv) : (__arr_eb_is_signed_int?(eb) ? ccall_nobox("w_array_sum_signed", recv) : ccall_nobox("w_array_sum_unsigned", recv))
    if sym == ((0xFFF9_0000_0000_000B | (0x71736D7573 << 4)) ## i64) && __argc_in?(argc, 0, 0) # :sumsq
      return __arr_eb_is_float?(eb) ? ccall_nobox("w_array_sumsq_float", recv) : 0
    if sym == __wv_sso_sym3(100, 111, 116) && __argc_in?(argc, 1, 1) # :dot
      return (eb == 8 || eb == 108) ? ccall_nobox("w_array_dot_i8", recv, ptr_load_u64(slots) ## i64) : ccall_nobox("w_array_dot_float", recv, ptr_load_u64(slots) ## i64)
    if sym == __wv_sso_sym3(99, 111, 115) && __argc_in?(argc, 0, 0) # :cos
      return __arr_eb_is_float?(eb) ? ccall_nobox("w_array_cos_float", recv) : (__arr_eb_is_signed_int?(eb) ? ccall_nobox("w_array_cos_signed", recv) : ccall_nobox("w_array_cos_unsigned", recv))
    if sym == __wv_sso_sym3(115, 105, 110) && __argc_in?(argc, 0, 0) # :sin
      return __arr_eb_is_float?(eb) ? ccall_nobox("w_array_sin_float", recv) : (__arr_eb_is_signed_int?(eb) ? ccall_nobox("w_array_sin_signed", recv) : ccall_nobox("w_array_sin_unsigned", recv))
    if sym == __wv_sso_sym4(115, 113, 114, 116) && __argc_in?(argc, 0, 0) # :sqrt
      return __arr_eb_is_float?(eb) ? ccall_nobox("w_array_sqrt_float", recv) : (__arr_eb_is_signed_int?(eb) ? ccall_nobox("w_array_sqrt_signed", recv) : ccall_nobox("w_array_sqrt_unsigned", recv))
    if sym == __wv_sso_sym3(101, 120, 112) && __argc_in?(argc, 0, 0) # :exp
      return __arr_eb_is_float?(eb) ? ccall_nobox("w_array_exp_float", recv) : (__arr_eb_is_signed_int?(eb) ? ccall_nobox("w_array_exp_signed", recv) : ccall_nobox("w_array_exp_unsigned", recv))
    if sym == __wv_sso_sym3(108, 111, 103) && __argc_in?(argc, 0, 0) # :log
      return __arr_eb_is_float?(eb) ? ccall_nobox("w_array_log_float", recv) : (__arr_eb_is_signed_int?(eb) ? ccall_nobox("w_array_log_signed", recv) : ccall_nobox("w_array_log_unsigned", recv))
    if sym == __wv_sso_sym3(116, 97, 110) && __argc_in?(argc, 0, 0) # :tan
      return __arr_eb_is_float?(eb) ? ccall_nobox("w_array_tan_float", recv) : (__arr_eb_is_signed_int?(eb) ? ccall_nobox("w_array_tan_signed", recv) : ccall_nobox("w_array_tan_unsigned", recv))
    if sym == __wv_sso_sym4(101, 97, 99, 104) && __argc_in?(argc, 1, 1) # :each
      cl = ptr_load_u64(slots, (argc - 1) << 3) ## i64
      n = am2$size ## i64
      i = 0
      while i < n
        elt = eb == 65 ? (ptr_load_u64(am2$slots ## i64, ((am2$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(ap, i)
        w_closure_call_1(cl, elt)
        i += 1
      return recv
    if (sym == __wv_sso_sym4(104, 97, 115, 63) || __sym_eq_ascii(sym, 0x3F6564756C636E69, 0, 8)) && __argc_in?(argc, 1, 1) # :has? / :include?
      needle = ptr_load_u64(slots) ## i64
      n = am2$size ## i64
      i = 0
      while i < n
        elt = eb == 65 ? (ptr_load_u64(am2$slots ## i64, ((am2$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(ap, i)
        if w_eq(elt, needle) == 2
          return 2
        i += 1
      return 1
    if sym == __wv_sso_sym4(97, 110, 121, 63) && __argc_in?(argc, 0, 1) # :any?
      has_cl = argc >= 1 && __wv_is_closure?(ptr_load_u64(slots, (argc - 1) << 3) ## i64)
      cl = has_cl ? (ptr_load_u64(slots, (argc - 1) << 3) ## i64) : 0
      n = am2$size ## i64
      i = 0
      while i < n
        elt = eb == 65 ? (ptr_load_u64(am2$slots ## i64, ((am2$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(ap, i)
        v = has_cl ? w_closure_call_1(cl, elt) : elt
        if v != 0 && v != 1
          return 2
        i += 1
      return 1
    if sym == __wv_sso_sym4(97, 108, 108, 63) && __argc_in?(argc, 0, 1) # :all?
      has_cl = argc >= 1 && __wv_is_closure?(ptr_load_u64(slots, (argc - 1) << 3) ## i64)
      cl = has_cl ? (ptr_load_u64(slots, (argc - 1) << 3) ## i64) : 0
      n = am2$size ## i64
      i = 0
      while i < n
        elt = eb == 65 ? (ptr_load_u64(am2$slots ## i64, ((am2$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(ap, i)
        v = has_cl ? w_closure_call_1(cl, elt) : elt
        if v == 0 || v == 1
          return 1
        i += 1
      return 2
    if sym == ((0xFFF9_0000_0000_000B | (0x3F656E6F6E << 4)) ## i64) && __argc_in?(argc, 0, 1) # :none?
      has_cl = argc >= 1 && __wv_is_closure?(ptr_load_u64(slots, (argc - 1) << 3) ## i64)
      cl = has_cl ? (ptr_load_u64(slots, (argc - 1) << 3) ## i64) : 0
      n = am2$size ## i64
      i = 0
      while i < n
        elt = eb == 65 ? (ptr_load_u64(am2$slots ## i64, ((am2$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(ap, i)
        v = has_cl ? w_closure_call_1(cl, elt) : elt
        if v != 0 && v != 1
          return 1
        i += 1
      return 2
    if sym == ((0xFFF9_0000_0000_000B | (0x746E756F63 << 4)) ## i64) && __argc_in?(argc, 0, 1) # :count
      n = am2$size ## i64
      if argc == 0
        return __wv_box_int(n)
      if __wv_is_closure?(ptr_load_u64(slots, (argc - 1) << 3) ## i64)
        cl = ptr_load_u64(slots, (argc - 1) << 3) ## i64
        cnt = 0 ## i64
        i = 0
        while i < n
          elt = eb == 65 ? (ptr_load_u64(am2$slots ## i64, ((am2$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(ap, i)
          v = w_closure_call_1(cl, elt)
          if v != 0 && v != 1
            cnt += 1
          i += 1
        return __wv_box_int(cnt)
      needle = ptr_load_u64(slots) ## i64
      cnt = 0 ## i64
      i = 0
      while i < n
        elt = eb == 65 ? (ptr_load_u64(am2$slots ## i64, ((am2$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(ap, i)
        if w_eq(elt, needle) == 2
          cnt += 1
        i += 1
      return __wv_box_int(cnt)
    if (sym == ((0xFFF9_0000_0000_000B | (0x7865646E69 << 4)) ## i64) || __sym_eq_ascii(sym, 0x646E695F646E6966, 0x7865, 10)) && __argc_in?(argc, 1, 1) # :index / :find_index
      n = am2$size ## i64
      if __wv_is_closure?(ptr_load_u64(slots, (argc - 1) << 3) ## i64)
        cl = ptr_load_u64(slots, (argc - 1) << 3) ## i64
        i = 0
        while i < n
          elt = eb == 65 ? (ptr_load_u64(am2$slots ## i64, ((am2$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(ap, i)
          v = w_closure_call_1(cl, elt)
          if v != 0 && v != 1
            return __wv_box_int(i)
          i += 1
        return 0
      needle = ptr_load_u64(slots) ## i64
      i = 0
      while i < n
        elt = eb == 65 ? (ptr_load_u64(am2$slots ## i64, ((am2$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(ap, i)
        if w_eq(elt, needle) == 2
          return __wv_box_int(i)
        i += 1
      return 0
    if __sym_eq_ascii(sym, 0x646E695F7473616C, 0x7865, 10) && __argc_in?(argc, 1, 1) # :last_index
      needle = ptr_load_u64(slots) ## i64
      i = (am2$size ## i64) - 1
      while i >= 0
        elt = eb == 65 ? (ptr_load_u64(am2$slots ## i64, ((am2$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(ap, i)
        if w_eq(elt, needle) == 2
          return __wv_box_int(i)
        i -= 1
      return 0
    if __sym_eq_ascii(sym, 0x5F6563616C706572, 0x2165747962, 13) && __argc_in?(argc, 2, 2) # :replace_byte!
      if (am2$flags & 2) == 0
        w_raise_cstr_msg("replace_byte!: cannot mutate a borrowed view")
      a0 = ptr_load_u64(slots) ## i64
      a1 = ptr_load_u64(slots, 8) ## i64
      if eb == 8 && __wv_is_int?(a0) && __wv_is_int?(a1)
        ob = __wv_as_int(a0)
        nb = __wv_as_int(a1)
        if ob >= 0 && ob <= 255 && nb >= 0 && nb <= 255
          bp = (am2$slots ## i64) + (am2$start ## i64)
          n = am2$size ## i64
          rc = 0 ## i64
          i = 0
          while i < n
            if (raw_load_u8(bp, i) ## i64) == ob
              raw_store_u8(bp, i, nb ## u8)
              rc += 1
            i += 1
          return __wv_box_int(rc)
      w_raise_cstr_msg("replace_byte!: only valid on u8 arrays with byte arguments \[0,255]")

  # BigArray (key 0x92) & SmallArray (key 0x09) builtin IC methods
  if key == 0x92
    if (sym == __wv_sso_sym2(91, 93) || sym == __wv_sso_sym3(103, 101, 116)) && __argc_in?(argc, 1, 1)
      return ccall_nobox("w_big_array_get", recv, ptr_load_u64(slots) ## i64)
    if (sym == __wv_sso_sym3(91, 93, 61) || sym == __wv_sso_sym3(115, 101, 116)) && __argc_in?(argc, 2, 2)
      return ccall_nobox("w_big_array_set", recv, ptr_load_u64(slots) ## i64, ptr_load_u64(slots, 8) ## i64)
    if sym == __wv_sso_sym4(112, 117, 115, 104) && __argc_in?(argc, 1, 1)
      return ccall_nobox("w_big_array_push", recv, ptr_load_u64(slots) ## i64)
    if __sym_eq_ascii(sym, 0x77656976627573, 0, 7) && __argc_in?(argc, 2, 2) # :subview
      return ccall_nobox("w_big_array_subview", recv, ptr_load_u64(slots) ## i64, ptr_load_u64(slots, 8) ## i64)

  if key == 0x09
    if (sym == __wv_sso_sym2(91, 93) || sym == __wv_sso_sym3(103, 101, 116)) && __argc_in?(argc, 1, 1)
      return ccall_nobox("w_small_array_get", recv, ptr_load_u64(slots) ## i64)
    if (sym == __wv_sso_sym3(91, 93, 61) || sym == __wv_sso_sym3(115, 101, 116)) && __argc_in?(argc, 2, 2)
      return ccall_nobox("w_small_array_set", recv, ptr_load_u64(slots) ## i64, ptr_load_u64(slots, 8) ## i64)

  # Mmap (key 0x91) & Socket (key 0x83) builtin IC methods
  if key == 0x91
    if (sym == __wv_sso_sym2(91, 93) || __sym_eq_ascii(sym, 0x74615F65747962, 0, 7)) && __argc_in?(argc, 1, 1) # :[] / :byte_at
      return __w_mmap_byte_at(recv, ptr_load_u64(slots) ## i64)
    if sym == ((0xFFF9_0000_0000_000B | (0x65736F6C63 << 4)) ## i64) && __argc_in?(argc, 0, 0) # :close
      return __w_mmap_close(recv)
    if __sym_eq_ascii(sym, 0x74615F77656976, 0, 7) && __argc_in?(argc, 3, 3) # :view_at
      eb_arg = ptr_load_u64(slots, 8) ## i64
      eb_v = 8 ## i64
      if __wv_is_int?(eb_arg)
        eb_v = __wv_as_int(eb_arg)
      else
        esn = w_rt_as_str(eb_arg)
        if strcmp(esn, w_rt_as_str(wvalue_bits("u1"))) == 0
          eb_v = 1
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("u4"))) == 0
          eb_v = 4
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("i4"))) == 0
          eb_v = -4
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("u8"))) == 0
          eb_v = 8
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("i8"))) == 0
          eb_v = 108
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("u16"))) == 0
          eb_v = 16
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("i16"))) == 0
          eb_v = 116
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("u32"))) == 0
          eb_v = 32
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("i32"))) == 0
          eb_v = 33
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("u64"))) == 0
          eb_v = 64
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("i64"))) == 0
          eb_v = 66
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("f32"))) == 0
          eb_v = -32
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("f64"))) == 0
          eb_v = -64
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("f16"))) == 0
          eb_v = -16
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("bf16"))) == 0
          eb_v = -116
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("f8_e4m3"))) == 0
          eb_v = -108
        elsif strcmp(esn, w_rt_as_str(wvalue_bits("f8_e5m2"))) == 0
          eb_v = -109
      return __w_mmap_view_at(recv, w_to_i64(ptr_load_u64(slots) ## i64), eb_v, w_to_i64(ptr_load_u64(slots, 16) ## i64))

  if key == 0x83
    if __sym_eq_ascii(sym, 0x747065636361, 0, 6) && __argc_in?(argc, 0, 0) # :accept
      return ccall_nobox("w_socket_accept", recv)
    if sym == __wv_sso_sym4(114, 101, 97, 100) && __argc_in?(argc, 0, 1) # :read
      bsz = argc >= 1 ? (ptr_load_u64(slots) ## i64) : __wv_box_int(4096)
      return ccall_nobox("w_socket_read", recv, bsz)
    if __sym_eq_ascii(sym, 0x6178655F64616572, 0x7463, 10) && __argc_in?(argc, 1, 1) # :read_exact
      return ccall_nobox("w_socket_read_exact", recv, ptr_load_u64(slots) ## i64)
    if __sym_eq_ascii(sym, 0x746E695F64616572, 0x6F, 9) && __argc_in?(argc, 3, 3) # :read_into
      return ccall_nobox("w_socket_read_into", recv, ptr_load_u64(slots) ## i64, ptr_load_u64(slots, 8) ## i64, ptr_load_u64(slots, 16) ## i64)
    if sym == ((0xFFF9_0000_0000_000B | (0x6574697277 << 4)) ## i64) && __argc_in?(argc, 1, 1) # :write
      wa0 = ptr_load_u64(slots) ## i64
      if __wv_is_array?(wa0) && WArrayMetaView.at(__wv_arr_ptr(wa0))$ebits == 8
        return ccall_nobox("w_socket_write_bytes", recv, wa0)
      return ccall_nobox("w_socket_write", recv, wa0)
    if __sym_eq_ascii(sym, 0x79625F6574697277, 0x736574, 11) && __argc_in?(argc, 1, 1) # :write_bytes
      return ccall_nobox("w_socket_write_bytes", recv, ptr_load_u64(slots) ## i64)
    if __sym_eq_ascii(sym, 0x6C735F6574697277, 0x656369, 11) && __argc_in?(argc, 3, 3) # :write_slice
      return ccall_nobox("w_socket_write_slice", recv, ptr_load_u64(slots) ## i64, ptr_load_u64(slots, 8) ## i64, ptr_load_u64(slots, 16) ## i64)
    if sym == ((0xFFF9_0000_0000_000B | (0x65736F6C63 << 4)) ## i64) && __argc_in?(argc, 0, 0) # :close
      return ccall_nobox("w_socket_close", recv)
    if __sym_eq_ascii(sym, 0x6E776F6474756873, 0, 8) && __argc_in?(argc, 0, 1) # :shutdown
      how = argc >= 1 ? w_to_i64(ptr_load_u64(slots) ## i64) : 2
      return ccall_nobox("w_socket_shutdown", recv, how)
    if __sym_eq_ascii(sym, 0x656D69745F746573, 0x74756F, 11) && __argc_in?(argc, 1, 1) # :set_timeout
      return ccall_nobox("w_socket_set_timeout", recv, w_to_i64(ptr_load_u64(slots) ## i64))
    if __sym_eq_ascii(sym, 0x74685F6576726573, 0x7074, 10) && __argc_in?(argc, 1, 2) # :serve_http
      wk = argc >= 2 ? w_to_i64(ptr_load_u64(slots, 8) ## i64) : 0
      return ccall_nobox("w_socket_serve_http", recv, ptr_load_u64(slots) ## i64, wk)
    if __sym_eq_ascii(sym, 0x6F72705F6E706C61, 0x6C6F636F74, 13) && __argc_in?(argc, 0, 0) # :alpn_protocol
      return ccall_nobox("w_socket_alpn_protocol", recv)

  # 4. Array & ByteArray source type-class lookup (after builtin IC table)
  if __wv_is_array?(recv)
    ap = __wv_arr_ptr(recv)
    if WArrayMetaView.at(ap)$ebits == 8 && st$byte_array_class != 0
      bkp = ptr_load_u64(ct, ((st$byte_array_class ## i64) - 1) << 3) ## i64
      bmp = __core_method_lookup(bkp, recv, key, sym, argc)
      if bmp != 0
        return __bind_and_invoke_method(bmp, recv, slots, argc)
    tc_arr = st$type_class_ptr ## i64
    if tc_arr != 0
      acid1 = ptr_load_u16(tc_arr, 0x0A << 1) ## i64
      if acid1 > 0
        akp = ptr_load_u64(ct, (acid1 - 1) << 3) ## i64
        amp = __core_method_lookup(akp, recv, key, sym, argc)
        if amp != 0
          return __bind_and_invoke_method(amp, recv, slots, argc)

  if __wv_is_int?(recv)
    if (sym == ((0xFFF9_0000_0000_000B | (0x73656D6974 << 4)) ## i64) || sym == __wv_sso_sym4(101, 97, 99, 104)) && __argc_in?(argc, 1, 1)
      cl = ptr_load_u64(slots, (argc - 1) << 3) ## i64
      n = __wv_as_int(recv)
      i = 0
      while i < n
        w_closure_call_1(cl, __wv_box_int(i))
        i += 1
      return recv
    if sym == __wv_sso_sym4(116, 111, 95, 100) && __argc_in?(argc, 0, 0) # :to_d
      return ccall_nobox("w_rt_int_to_d", recv)

  if key == 0xC1
    qr = ccall_nobox("w_rt_ic_quantity", recv, sym, slots, argc) ## i64
    if qr != 4
      return qr

  if __wv_is_hash?(recv)
    if (sym == __wv_sso_sym2(91, 93) || sym == __wv_sso_sym3(103, 101, 116)) && __argc_in?(argc, 1, 1)
      return w_hash_get(recv, ptr_load_u64(slots) ## i64)
    if (sym == __wv_sso_sym3(91, 93, 61) || sym == __wv_sso_sym3(115, 101, 116)) && __argc_in?(argc, 2, 2)
      return w_hash_set(recv, ptr_load_u64(slots) ## i64, ptr_load_u64(slots, 8) ## i64)
    if sym == w_symbol_cstr_has_key_q() && __argc_in?(argc, 1, 1)
      return w_hash_has_key(recv, ptr_load_u64(slots) ## i64)
    if sym == __wv_sso_sym4(107, 101, 121, 115) && __argc_in?(argc, 0, 0) # :keys
      return w_hash_keys(recv)
    if sym == w_str_to_sym(w_rt_string_n_cstr_6(0x7365756C6176)) && __argc_in?(argc, 0, 0) # :values
      return w_hash_values(recv)
    if sym == w_str_to_sym(w_rt_string_n_cstr_6(0x6574656C6564)) && __argc_in?(argc, 1, 1) # :delete
      return w_hash_delete(recv, ptr_load_u64(slots) ## i64)
    if __sym_eq_ascii(sym, 0x21656772656D, 0, 6) && __argc_in?(argc, 1, 1) # :merge!
      if (WHashMetaView.at(recv & -16)$flags & 1) != 0
        w_raise_cstr_msg("FrozenError: cannot modify frozen Hash")
      other_v = ptr_load_u64(slots) ## i64
      if __wv_is_hash?(other_v)
        ohm = WHashMetaView.at(other_v & -16)
        oused = ohm$used ## i64
        oi = 0
        while oi < oused
          ok = ptr_load_u64(ohm$keys ## i64, oi << 3) ## i64
          if ok != 4
            w_hash_set(recv, ok, ptr_load_u64(ohm$values ## i64, oi << 3) ## i64)
          oi += 1
      return recv
    if sym == __wv_sso_sym4(101, 97, 99, 104) && __argc_in?(argc, 1, 1) # :each
      return w_hash_each(recv, ptr_load_u64(slots) ## i64)
    if sym == __wv_sso_sym4(115, 105, 122, 101) && __argc_in?(argc, 0, 0) # :size
      return __wv_box_int(WHashMetaView.at(recv & -16)$count ## i64)
  if __wv_is_strbuf?(recv)
    if sym == __wv_sso_sym4(116, 111, 95, 115) && __argc_in?(argc, 0, 0) # :to_s
      return w_strbuf_to_s(recv)
    if (sym == __wv_sso_sym2(60, 60) || sym == __wv_sso_sym1(43) || sym == w_str_to_sym(w_rt_string_n_cstr_6(0x646E65707061))) && __argc_in?(argc, 1, 1)
      return w_strbuf_append(recv, w_to_s(ptr_load_u64(slots) ## i64))
    if sym == ((0xFFF9_0000_0000_000B | (0x7261656C63 << 4)) ## i64) && __argc_in?(argc, 0, 0) # :clear
      return w_strbuf_clear(recv)
    if __sym_eq_ascii(sym, 0x3F6564756C636E69, 0, 8) && __argc_in?(argc, 1, 1) # :include?
      sv0 = WStrBufView.at(recv & -16)
      sc0 = stack_alloc(16)
      ptr_store_u64(sc0, 0, 0)
      ptr_store_u64(sc0, 8, 0)
      na0 = ptr_load_u64(slots) ## i64
      na0 = w_text_argument(na0)
      nl0 = __str_ptr_len_fast(na0, ((na0 ## u64) >> 1) & 7, sc0, sc0 + 8)
      return __str_mem_search(sv0$data ## i64, sv0$size ## i64, ptr_load_u64(sc0, 8) ## i64, nl0) != 0 ? 2 : 1
    if __sym_eq_ascii(sym, 0x775F737472617473, 0x3F687469, 12) && __argc_in?(argc, 1, 1) # :starts_with?
      sv1 = WStrBufView.at(recv & -16)
      sc1 = stack_alloc(16)
      ptr_store_u64(sc1, 0, 0)
      ptr_store_u64(sc1, 8, 0)
      na1 = ptr_load_u64(slots) ## i64
      na1 = w_text_argument(na1)
      nl1 = __str_ptr_len_fast(na1, ((na1 ## u64) >> 1) & 7, sc1, sc1 + 8)
      return ((sv1$size ## i64) >= nl1 && memcmp(sv1$data ## i64, ptr_load_u64(sc1, 8) ## i64, nl1) == 0) ? 2 : 1
    if sym == __wv_sso_sym2(91, 93) && __argc_in?(argc, 1, 1)
      sv = WStrBufView.at(recv & -16)
      sz_sb = sv$size ## i64
      si = ptr_load_u64(slots) ## i64
      if !__wv_is_int?(si) && __index_is_range?(si)
        return __slice_by_range(recv, si)
      si = __wv_as_int(si)
      if si < 0
        si += sz_sb
      if si < 0 || si >= sz_sb
        return 0
      return __box_sso_ptr((sv$data ## i64) + si, 1)

  # 5. Per-kind AST node lookup (+ method_missing / method_missing_set fallback for ast.w sparse meta)
  if __wv_is_node?(recv)
    nk = st$node_kind_class_ptr ## i64
    if nk != 0
      nk_cid1 = ptr_load_u16(nk, (__wv_node_kind(recv) & 0xFF) << 1) ## i64
      if nk_cid1 > 0
        nkp = ptr_load_u64(ct, (nk_cid1 - 1) << 3) ## i64
        nmp = __method_lookup_chain(nkp, sym, false, argc + 1)
        if nmp == 0
          nmp = __method_lookup_chain(nkp, sym, false, -1)
        if nmp != 0
          return __bind_and_invoke_method(nmp, recv, slots, argc)
        nm_cs = w_rt_as_str(sym)
        nm_ln = nm_cs != 0 ? strlen(nm_cs) : 0
        is_set = (argc == 1 && nm_ln > 0 && raw_load_u8(nm_cs, nm_ln - 1) == 61)
        mm_wv = 0 ## i64
        if is_set
          mm_wv = wvalue_bits("method_missing_set")
        else
          mm_wv = wvalue_bits("method_missing")
        mm_sym = w_symbol(w_rt_as_str(mm_wv))
        mmp = __method_lookup_chain(nkp, mm_sym, false, -1)
        if mmp != 0
          if is_set && WMethodView.at(mmp)$arity == 3
            fbuf = stack_alloc(256)
            fl = nm_ln - 1 < 255 ? (nm_ln - 1) : 255
            memcpy(fbuf, nm_cs, fl)
            raw_store_u8(fbuf, fl, 0)
            return ccall_nobox("__rt_call_fn3", WMethodView.at(mmp)$fn_ptr ## i64, recv, w_symbol(fbuf), ptr_load_u64(slots) ## i64)
          if !is_set && WMethodView.at(mmp)$arity == 2
            return ccall_nobox("__rt_call_fn2", WMethodView.at(mmp)$fn_ptr ## i64, recv, sym)

  # 6. Instance method lookup
  if __wv_is_instance?(recv)
    cid = WObjectMetaView.at(recv & -16)$class_id ## i64
    kp = ptr_load_u64(ct, cid << 3) ## i64
    mp = __method_lookup_chain(kp, sym, false, argc + 1)
    if mp == 0
      mp = __method_lookup_chain(kp, sym, false, -1)
      # A one-parameter method called with several arguments builds its argument
      # from the receiver's class, if the constructor takes that many:
      # p.distance(2, 3, 4) is p.distance(Point.new(2, 3, 4)).
      if mp != 0 && argc > 1 && (WMethodView.at(mp)$arity ## i64) == 2 && WMethodView.at(mp)$splat_index_plus_one == 0
        new_sym = __wv_sso_sym3(110, 101, 119) ## i64
        if __method_lookup_chain(kp, new_sym, false, argc + 1) != 0
          # The call site's inline cache is for this method, not the constructor.
          tls = WRtCoreTls.at(__rt_tls())
          tls$last_miss_slot = 0
          built = w_method_dispatch(kp | 12, new_sym, args_arr_ptr, args_arr_wv) ## i64
          return ccall_nobox("__rt_call_fn2", WMethodView.at(mp)$fn_ptr ## i64, recv, built)
    if mp != 0
      return __bind_and_invoke_method(mp, recv, slots, argc)

  # 7. Registered builtin type_class lookup (Symbol uses slot 0xF7 first when (recv & 1) == 1)
  if (key ## u64) < 256
    tc = st$type_class_ptr ## i64
    if tc != 0
      tkey = (key == 0xF9 && (recv & 1) == 1 && ptr_load_u16(tc, 0xF7 << 1) > 0) ? 0xF7 : (key ## i64)
      cid1 = ptr_load_u16(tc, tkey << 1) ## i64
      if cid1 > 0
        kp = ptr_load_u64(ct, (cid1 - 1) << 3) ## i64
        mp = __core_method_lookup(kp, recv, key, sym, argc)
        if mp != 0
          return __bind_and_invoke_method(mp, recv, slots, argc)

  # 7b. Float scalar fallback when core/numeric/float.w methods were pruned by reachability
  if __wv_is_double?(recv) && argc == 0
    fd = __wv_unbox_f64(recv)
    if sym == __wv_sso_sym4(115, 113, 114, 116) # :sqrt
      sr = fd.sqrt
      return sr.nan? ? (0x7FF9_0000_0000_0000 ## i64) : __wv_box_f64(sr)
    if sym == __wv_sso_sym3(97, 98, 115) # :abs
      return __wv_box_f64(fd.abs)
    if sym == __wv_sso_sym4(116, 111, 95, 102) # :to_f
      return recv
    if sym == __wv_sso_sym2(115, 113) # :sq
      return __wv_box_f64(fd * fd)
    if sym == ((0xFFF9_0000_0000_000B | (0x726F6F6C66 << 4)) ## i64) # :floor
      return w_int(fd.floor)
    if sym == __wv_sso_sym4(99, 101, 105, 108) # :ceil
      return w_int(fd.ceil)
    if sym == __wv_sso_sym4(110, 97, 110, 63) # :nan?
      return fd.nan? ? 2 : 1
    if __sym_eq_ascii(sym, 0x3F6574696E6966, 0, 7) # :finite?
      return fd.finite? ? 2 : 1

  # 8. Class static method & `.new` constructor dispatch
  if __wv_is_class?(recv)
    kp = recv & -16
    knm_all = WClassView.at(kp)$name ## i64
    if knm_all != 0
      if strcmp(knm_all, w_rt_as_str(wvalue_bits("Socket"))) == 0
        if __sym_eq_ascii(sym, 0x6E657473696C, 0, 6) && argc >= 2 # Socket.listen
          bk = argc >= 3 ? w_to_i64(ptr_load_u64(slots, 16) ## i64) : 128
          return ccall_nobox("w_socket_tcp_listen", w_rt_as_str(ptr_load_u64(slots) ## i64), w_to_i64(ptr_load_u64(slots, 8) ## i64), bk)
        if __sym_eq_ascii(sym, 0x7463656E6E6F63, 0, 7) && argc >= 2 # Socket.connect
          return ccall_nobox("w_socket_tcp_connect", w_rt_as_str(ptr_load_u64(slots) ## i64), w_to_i64(ptr_load_u64(slots, 8) ## i64))
      if strcmp(knm_all, w_rt_as_str(wvalue_bits("TLS"))) == 0
        if sym == __wv_sso_sym4(105, 110, 105, 116)
          return ccall_nobox("w_tls_init")
        if __sym_eq_ascii(sym, 0x7265635F64616F6C, 0x74, 9) && argc >= 2
          return ccall_nobox("w_tls_load_cert", w_rt_as_str(ptr_load_u64(slots) ## i64), w_rt_as_str(ptr_load_u64(slots, 8) ## i64))
        if __sym_eq_ascii(sym, 0x775F746E65696C63, 0x706172, 11) && argc >= 2
          return ccall_nobox("w_tls_client_wrap", ptr_load_u64(slots) ## i64, w_rt_as_str(ptr_load_u64(slots, 8) ## i64))
      if strcmp(knm_all, w_rt_as_str(wvalue_bits("Response"))) == 0 && sym == __wv_sso_sym3(110, 101, 119) && __method_lookup_chain(kp, sym, false, -1) == 0 && argc >= 2
        return ccall_nobox("w_response_new_wv", ptr_load_u64(slots) ## i64, ptr_load_u64(slots, 8) ## i64)
    if sym == __wv_sso_sym3(110, 101, 119) # :new
      knm = WClassView.at(kp)$name ## i64
      if knm != 0
        c0 = raw_load_u8(knm)
        if c0 == 65 && raw_load_u8(knm, 1) == 114 && raw_load_u8(knm, 2) == 114 && raw_load_u8(knm, 3) == 97 && raw_load_u8(knm, 4) == 121 && raw_load_u8(knm, 5) == 0 # "Array"
          sz_v = argc >= 1 ? (ptr_load_u64(slots) ## i64) : (0xFFFA_0000_0000_0000 ## i64)
          fl_v = argc >= 2 ? (ptr_load_u64(slots, 8) ## i64) : 0
          return ccall_nobox("w_array_new_filled", sz_v, fl_v)
        if c0 == 66 && strlen(knm) == 9 && raw_load_u8(knm, 1) == 121 && raw_load_u8(knm, 4) == 65 # "ByteArray"
          if argc >= 1 && __wv_is_array?(ptr_load_u64(slots) ## i64)
            src_v = ptr_load_u64(slots) ## i64
            sn = WArrayMetaView.at(__wv_arr_ptr(src_v))$size ## i64
            out_b = ccall_nobox("w_bytes_new", sn)
            dst_b = WArrayMetaView.at(__wv_arr_ptr(out_b))$slots ## i64
            bi = 0 ## i64
            while bi < sn
              raw_store_u8(dst_b, bi, (w_to_i64(w_array_get(src_v, __wv_box_int(bi))) & 255) ## u8)
              bi += 1
            return out_b
          blen = argc >= 1 ? __wv_as_int(ptr_load_u64(slots) ## i64) : 0
          return ccall_nobox("w_bytes_new", blen)
        if c0 == 66 && strlen(knm) == 9 && raw_load_u8(knm, 1) == 111 && raw_load_u8(knm, 4) == 65 # "BoolArray"
          blen2 = argc >= 1 ? __wv_as_int(ptr_load_u64(slots) ## i64) : 0
          return ccall_nobox("w_bool_array_new", blen2)
        if c0 == 83 && strlen(knm) == 10 && raw_load_u8(knm, 1) == 109 && raw_load_u8(knm, 5) == 65 && argc == 2 # "SmallArray"
          return ccall_nobox("w_small_array_new_value", ptr_load_u64(slots) ## i64, ptr_load_u64(slots, 8) ## i64)
        dom_ctor = ccall_nobox("w_rt_class_new_domain", knm, slots, argc) ## i64
        if dom_ctor != 4
          return dom_ctor
    sm = __method_lookup_chain(kp, sym, true, argc + 1)
    if sm == 0
      sm = __method_lookup_chain(kp, sym, true, -1)
    if sm != 0
      return __bind_and_invoke_method(sm, recv, slots, argc)
    if sym == __wv_sso_sym3(110, 101, 119) # :new
      im = __method_lookup_chain(kp, sym, false, argc + 1)
      if im == 0
        im = __method_lookup_chain(kp, sym, false, -1)
      if im == 0 && argc > 0
        __no_constructor_error(kp, argc)
      obj_wv = w_object_new(recv)
      if im != 0
        __bind_and_invoke_method(im, obj_wv, slots, argc)
        tls = WRtCoreTls.at(__rt_tls())
        if tls$last_miss_slot != 0 && WMethodView.at(im)$splat_index_plus_one == 0 && argc <= 8 && ((WMethodView.at(im)$arity ## i64) - 1) == argc
          __ic_publish(tls$last_miss_slot ## i64, key, WMethodView.at(im)$fn_ptr ## i64, -2 - argc)
      return obj_wv

  # 9. Universal methods
  if sym == __wv_sso_sym4(116, 111, 95, 115) && __argc_in?(argc, 0, 0) # :to_s
    return w_to_s(recv)
  if sym == __wv_sso_sym4(104, 97, 115, 104) && __argc_in?(argc, 0, 0) # :hash
    if __wv_is_instance?(recv)
      return (0xFFFA_0000_0000_0000 | (__splitmix64(recv ## u64) & 0x7FFF_FFFF_FFFF)) ## i64
    return w_public_hash(recv)
  if (recv == 0 || recv == 1 || recv == 2) && __argc_in?(argc, 0, 0) && sym == wvalue_bits(:inspect)
    return recv == 0 ? wvalue_bits("nil") : w_to_s(recv)
  if sym == __wv_sso_sym4(110, 105, 108, 63) && __argc_in?(argc, 0, 0) # :nil?
    return recv == 0 ? 2 : 1
  if sym == __wv_sso_sym2(61, 61) && __argc_in?(argc, 1, 1) # :==
    return w_eq(recv, ptr_load_u64(slots) ## i64)
  if sym == __wv_sso_sym2(33, 61) && __argc_in?(argc, 1, 1) # :!=
    return w_neq(recv, ptr_load_u64(slots) ## i64)
  if sym == __wv_sso_sym3(60, 61, 62) && __argc_in?(argc, 1, 1) # :<=>
    return w_spaceship(recv, ptr_load_u64(slots) ## i64)
  if sym == ((0xFFF9_0000_0000_000B | (0x3F615F7369 << 4)) ## i64) && __argc_in?(argc, 1, 1) # :is_a?
    return w_value_is_a(recv, ptr_load_u64(slots) ## i64)
  if sym == (0xFFF9_0000_000B_7C25 ## i64) && argc == 1 # :· middle-dot multiply
    if __wv_is_int?(recv) || __wv_is_double?(recv) || (((recv ## u64) >> 48) == 0xFFFD) || (__wv_is_obj?(recv) && (recv & 15) == 15)
      return ccall_nobox("w_mul", recv, ptr_load_u64(slots) ## i64)
  if sym == w_str_to_sym(w_rt_string_from_u64x2(0x5F646E6F70736572, 0x3F6F74, 11)) && __argc_in?(argc, 1, 1) # :respond_to?
    mname = ptr_load_u64(slots) ## i64
    if !(__wv_is_stringy?(mname) || __wv_is_rope?(mname))
      return 1
    if __arity_names?(wvalue_bits("to_s hash nil? == != <=> is_a? respond_to? class class_name"), w_rt_as_str(mname))
      return 2
    if __wv_is_instance?(recv)
      cid = WObjectMetaView.at(recv & -16)$class_id ## i64
      return __method_lookup_chain(ptr_load_u64(ct, cid << 3) ## i64, mname, false, -1) != 0 ? 2 : 1
    if __wv_is_class?(recv)
      return __method_lookup_chain(recv & -16, mname, true, -1) != 0 ? 2 : 1
    return __value_responds?(recv, key, mname) ? 2 : 1
  __arity_check(recv, key, 0, sym, argc)

  __trace_loc_from_miss()
  if w_exception_wants_error() == 0
    return w_raise(0)
  err_sb = w_strbuf_new(__wv_box_int(96))
  w_strbuf_append(err_sb, wvalue_bits("undefined method '"))
  w_strbuf_append(err_sb, sym & -2)
  w_strbuf_append(err_sb, w_rt_string_n_cstr_6(0x20726F662027))
  if __wv_is_class?(recv)
    w_strbuf_append(err_sb, wvalue_bits("class "))
    w_strbuf_append(err_sb, w_string(WClassView.at(recv & -16)$name ## i64))
  else
    w_strbuf_append(err_sb, w_type_name(recv))
  near = __near_method(recv, sym) ## i64
  if near != 0
    w_strbuf_append(err_sb, wvalue_bits("\nhelp: did you mean '"))
    w_strbuf_append(err_sb, near)
    w_strbuf_append(err_sb, wvalue_bits("'?"))
  w_raise_error_value(wvalue_bits("NoMethodError"), w_strbuf_to_s(err_sb))

fn w_rt_fallback_to_s(v) (i64) i64
  Tungsten.export!("w_rt_fallback_to_s")
  st = WRtCoreState.at(__rt_state())
  ct = ccall_nobox("__rt_class_table_addr")
  to_s_sym = __wv_sso_sym4(116, 111, 95, 115) # :to_s
  if __wv_is_instance?(v)
    cid = WObjectMetaView.at(v & -16)$class_id ## i64
    if ct != 0 && cid >= 0 && cid < (st$class_count ## i64)
      kp = ptr_load_u64(ct, cid << 3) ## i64
      if kp != 0
        # The to_s of a value class asks the runtime for the text. An object
        # made by `Float.new` holds no value, so asking its class again would
        # never end.
        mp = 0 ## i64
        if WClassView.at(kp)$value_class == 0
          mp = __method_lookup_chain(kp, to_s_sym, false, 1)
          if mp == 0
            mp = __method_lookup_chain(kp, to_s_sym, false, -1)
        if mp != 0
          return __bind_and_invoke_method(mp, v, 0, 0)
        knm = WClassView.at(kp)$name ## i64
        if knm != 0
          klen = strlen(knm)
          buf = stack_alloc(144)
          raw_store_u8(buf, 0, 35) # '#'
          raw_store_u8(buf, 1, 60) # '<'
          clen = klen > 120 ? 120 : klen
          if clen > 0
            memcpy(buf + 2, knm, clen)
          raw_store_u8(buf, 2 + clen, 62) # '>'
          return w_rt_string_n(buf, 3 + clen)
    return w_rt_string_from_u64x2(0x3E7463656A626F3C, 0, 8)
  key = w_dispatch_key(v) ## u64
  tc = st$type_class_ptr ## i64
  if tc != 0 && ct != 0
    tkey = (key == 0xF9 && (v & 1) == 1 && ptr_load_u16(tc, 0xF7 << 1) > 0) ? 0xF7 : (key ## i64)
    if tkey >= 0 && tkey < 256
      cid1 = ptr_load_u16(tc, tkey << 1) ## i64
      if cid1 > 0
        kp = ptr_load_u64(ct, (cid1 - 1) << 3) ## i64
        if kp != 0
          mp = __method_lookup_chain(kp, to_s_sym, false, 1)
          if mp == 0
            mp = __method_lookup_chain(kp, to_s_sym, false, -1)
          if mp != 0
            return __bind_and_invoke_method(mp, v, 0, 0)
  w_rt_string_from_u64x2(0x3E7463656A626F3C, 0, 8)

fn __mcall_slow(recv, name, args_ptr, argc, cache, key) (i64, i64, i64, i64, i64, u64) i64
  Tungsten.noinline!
  # 1. Check 4-way Polymorphic Inline Cache first!
  __addr_pic_ar = stack_alloc(8)
  if cache != 0 && key != 0
    pic_ar = 0 ## u32
    ptr_store_u32(__addr_pic_ar, pic_ar)
    pic_fn = __pic_lookup(cache, key, __addr_pic_ar)
    pic_ar = ptr_load_u32(__addr_pic_ar)
    if pic_fn != 0
      car = ((pic_ar ## i64) << 32) >> 32
      if car == -1
        return ccall_nobox("__rt_call_ic_builtin", pic_fn, recv, args_ptr, argc)
      if car >= 0 && car <= 8
        return __invoke_spread_fn(pic_fn, recv, args_ptr, argc, car)
      if (-car - 2) == argc
        return __construct_cached(recv, pic_fn, argc, args_ptr)

  # 2. Direct user-instance method resolution (bypasses full C cascade!)
  if key >= 0x1_0000_0000 && __wv_is_instance?(recv)
    cid = WObjectMetaView.at(recv & -16)$class_id ## i64
    kp = ptr_load_u64(ccall_nobox("__rt_class_table_addr"), cid << 3) ## i64
    mp = __method_lookup_chain(kp, name, false, argc + 1)
    if mp != 0
      mv = WMethodView.at(mp)
      mar = (mv$arity ## i64) - 1
      if mv$splat_index_plus_one == 0 && !(mv$has_block != 0 && argc < mar) && mar >= 0 && mar <= 8
        __ic_publish(cache, key, mv$fn_ptr ## i64, mar)
        return __invoke_spread_fn(mv$fn_ptr ## i64, recv, args_ptr, argc, mar)

  # 3. Delegate remaining builtin/constructor/method_missing cases to w_method_dispatch
  # Build stack WArray view over [args_ptr, argc]
  stk_arr = stack_alloc(32)
  av = WArrayMetaView.at(stk_arr)
  av$slots = args_ptr ## u64
  av$start = 0
  av$size = argc ## i32
  av$cap = argc ## i32
  av$flags = 0
  av$ebits = 65
  tls = WRtCoreTls.at(__rt_tls())
  tls$last_miss_slot = cache ## u64
  res = w_method_dispatch(recv, name, stk_arr, 0)
  tls$last_miss_slot = 0
  res

fn w_method_call_cached(recv, name, args_ptr, argc, cache) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_method_call_cached", "i64(i64,i64,ptr,i32,ptr)")
  Tungsten.inline!
  if __wv_is_rope?(recv)
    recv = w_rope_flatten(recv)
  key = __dispatch_key_inline(recv)
  if cache != 0 && key != 0
    tk = raw_atomic_load_u64(cache)
    if tk == key
      car = ((ptr_load_u32(cache, 8) ## i64) << 32) >> 32
      fp = ptr_load_u64(cache, 16) ## i64
      if fp != 0 && raw_atomic_load_u64(cache) == key
        if car == -1
          return ccall_nobox("__rt_call_ic_builtin", fp, recv, args_ptr, argc)
        if car >= 0 && car <= 8
          return __invoke_spread_fn(fp, recv, args_ptr, argc, car)
        if (-car - 2) == argc
          return __construct_cached(recv, fp, argc, args_ptr)
  __mcall_slow(recv, name, args_ptr, argc, cache, key)

fn __mcall_0_poly(recv, name, cache) (i64, i64, i64) i64
  Tungsten.export!("__mcall_0_poly", "i64(i64,i64,ptr)")
  Tungsten.noinline!
  # closure.call(...) is the call itself, as in w_method_dispatch
  if name == __wv_sso_sym4(99, 97, 108, 108) && __wv_is_closure?(recv)
    return w_closure_call_0(recv)
  if __wv_is_rope?(recv)
    recv = w_rope_flatten(recv)
  key = __dispatch_key_inline(recv)
  if cache != 0 && key != 0
    tk = raw_atomic_load_u64(cache)
    if tk == key
      car = ((ptr_load_u32(cache, 8) ## i64) << 32) >> 32
      fp = ptr_load_u64(cache, 16) ## i64
      if fp != 0 && raw_atomic_load_u64(cache) == key
        if car == 0
          return ccall_nobox("__rt_call_fn1", fp, recv)
        if car == -1
          return ccall_nobox("__rt_call_ic_builtin", fp, recv, 0, 0)
        if car == -2
          return __construct_cached(recv, fp, 0, 0)
        if car > 0 && car <= 4
          return __invoke_spread_fn(fp, recv, 0, 0, car)
  __mcall_slow(recv, name, 0, 0, cache, key)

# Each generated scalar site has two consecutive WInlineCache ways.
# Keep the first receiver hot and use the second for other instance
# classes. Misses use that way's existing four-way overflow cache.
# Static paired flags keep callers with a single 24-byte slot safe.
fn __mcall_0_inline(recv, name, cache, paired) (i64, i64, i64, i64) i64
  Tungsten.alwaysinline!
  if cache != 0 && ((recv ## u64) & 0xFFFF_0000_0000_000F) == 4 && (recv ## u64) >= 16
    key = 0x1_0000_0000 | (ptr_load_u16(recv & -16) ## u64)
    tk = raw_atomic_load_u64(cache)
    if paired != 0 && tk != key && tk != 0
      cache += 24
      tk = raw_atomic_load_u64(cache)
    if tk == key
      car = raw_atomic_load_u32(cache + 8) ## i64
      fp = raw_atomic_load_u64(cache + 16) ## i64
      if car == 0 && fp != 0 && raw_atomic_load_u64(cache) == key
        return ccall_nobox("__rt_call_fn1", fp, recv)
  __mcall_0_poly(recv, name, cache)

fn w_method_call_cached_0(recv, name, cache) (i64, i64, i64) i64
  Tungsten.export!("w_method_call_cached_0", "i64(i64,i64,ptr)")
  Tungsten.alwaysinline!
  __mcall_0_inline(recv, name, cache, 0)

fn w_method_call_pic_0(recv, name, cache) (i64, i64, i64) i64
  Tungsten.export!("w_method_call_pic_0", "i64(i64,i64,ptr)")
  Tungsten.alwaysinline!
  __mcall_0_inline(recv, name, cache, 1)

fn __mcall_1_poly(recv, name, arg0, cache) (i64, i64, i64, i64) i64
  Tungsten.export!("__mcall_1_poly", "i64(i64,i64,i64,ptr)")
  Tungsten.noinline!
  if name == __wv_sso_sym4(99, 97, 108, 108) && __wv_is_closure?(recv)
    return w_closure_call_1(recv, arg0)
  __addr_a0 = stack_alloc(8)
  if __wv_is_rope?(recv)
    recv = w_rope_flatten(recv)
  a0 = arg0
  key = __dispatch_key_inline(recv)
  if cache != 0 && key != 0
    tk = raw_atomic_load_u64(cache)
    if tk == key
      car = ((ptr_load_u32(cache, 8) ## i64) << 32) >> 32
      fp = ptr_load_u64(cache, 16) ## i64
      if fp != 0 && raw_atomic_load_u64(cache) == key
        if car == 1
          return ccall_nobox("__rt_call_fn2", fp, recv, a0)
        if car == -1
          ptr_store_u64(__addr_a0, a0 ## u64)
          return ccall_nobox("__rt_call_ic_builtin", fp, recv, __addr_a0, 1)
        if car == -3
          ptr_store_u64(__addr_a0, a0 ## u64)
          return __construct_cached(recv, fp, 1, __addr_a0)
  ptr_store_u64(__addr_a0, a0 ## u64)
  __mcall_slow(recv, name, __addr_a0, 1, cache, key)

fn __mcall_1_inline(recv, name, arg0, cache, paired) (i64, i64, i64, i64, i64) i64
  Tungsten.alwaysinline!
  if cache != 0 && ((recv ## u64) & 0xFFFF_0000_0000_000F) == 4 && (recv ## u64) >= 16
    key = 0x1_0000_0000 | (ptr_load_u16(recv & -16) ## u64)
    tk = raw_atomic_load_u64(cache)
    if tk != key
      if paired == 0 || tk == 0
        return __mcall_1_poly(recv, name, arg0, cache)
      cache += 24
      if raw_atomic_load_u64(cache) != key
        return __mcall_1_poly(recv, name, arg0, cache)
    car = raw_atomic_load_u32(cache + 8) ## i64
    fp = raw_atomic_load_u64(cache + 16) ## i64
    if car == 1 && fp != 0 && raw_atomic_load_u64(cache) == key
      return ccall_nobox("__rt_call_fn2", fp, recv, arg0)
  __mcall_1_poly(recv, name, arg0, cache)

fn w_method_call_cached_1(recv, name, arg0, cache) (i64, i64, i64, i64) i64
  Tungsten.export!("w_method_call_cached_1", "i64(i64,i64,i64,ptr)")
  Tungsten.alwaysinline!
  __mcall_1_inline(recv, name, arg0, cache, 0)

fn w_method_call_cached_1_any(recv, name, arg0, cache) (i64, i64, i64, i64) i64
  Tungsten.export!("w_method_call_cached_1_any", "i64(i64,i64,i64,ptr)")
  Tungsten.alwaysinline!
  __mcall_1_inline(recv, name, arg0, cache, 0)

fn w_method_call_pic_1(recv, name, arg0, cache) (i64, i64, i64, i64) i64
  Tungsten.export!("w_method_call_pic_1", "i64(i64,i64,i64,ptr)")
  Tungsten.alwaysinline!
  __mcall_1_inline(recv, name, arg0, cache, 1)

fn w_method_call_pic_1_any(recv, name, arg0, cache) (i64, i64, i64, i64) i64
  Tungsten.export!("w_method_call_pic_1_any", "i64(i64,i64,i64,ptr)")
  Tungsten.alwaysinline!
  __mcall_1_inline(recv, name, arg0, cache, 1)

fn __mcall_2_poly(recv, name, arg0, arg1, cache) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__mcall_2_poly", "i64(i64,i64,i64,i64,ptr)")
  Tungsten.noinline!
  if name == __wv_sso_sym4(99, 97, 108, 108) && __wv_is_closure?(recv)
    return w_closure_call_2(recv, arg0, arg1)
  buf = stack_alloc(16)
  ptr_store_u64(buf, arg0 ## u64)
  ptr_store_u64(buf, 8, arg1 ## u64)
  w_method_call_cached(recv, name, buf, 2, cache)

fn __mcall_2_inline(recv, name, arg0, arg1, cache, paired) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.alwaysinline!
  if cache != 0 && ((recv ## u64) & 0xFFFF_0000_0000_000F) == 4 && (recv ## u64) >= 16
    key = 0x1_0000_0000 | (ptr_load_u16(recv & -16) ## u64)
    tk = raw_atomic_load_u64(cache)
    if paired != 0 && tk != key && tk != 0
      cache += 24
      tk = raw_atomic_load_u64(cache)
    if tk == key
      car = raw_atomic_load_u32(cache + 8) ## i64
      fp = raw_atomic_load_u64(cache + 16) ## i64
      if car == 2 && fp != 0 && raw_atomic_load_u64(cache) == key
        return ccall_nobox("__rt_call_fn3", fp, recv, arg0, arg1)
  __mcall_2_poly(recv, name, arg0, arg1, cache)

fn w_method_call_cached_2(recv, name, arg0, arg1, cache) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_method_call_cached_2", "i64(i64,i64,i64,i64,ptr)")
  Tungsten.alwaysinline!
  __mcall_2_inline(recv, name, arg0, arg1, cache, 0)

fn w_method_call_cached_2_any(recv, name, arg0, arg1, cache) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_method_call_cached_2_any", "i64(i64,i64,i64,i64,ptr)")
  Tungsten.alwaysinline!
  __mcall_2_inline(recv, name, arg0, arg1, cache, 0)

fn w_method_call_pic_2(recv, name, arg0, arg1, cache) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_method_call_pic_2", "i64(i64,i64,i64,i64,ptr)")
  Tungsten.alwaysinline!
  __mcall_2_inline(recv, name, arg0, arg1, cache, 1)

fn w_method_call_pic_2_any(recv, name, arg0, arg1, cache) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_method_call_pic_2_any", "i64(i64,i64,i64,i64,ptr)")
  Tungsten.alwaysinline!
  __mcall_2_inline(recv, name, arg0, arg1, cache, 1)

fn __mcall_3_poly(recv, name, arg0, arg1, arg2, cache) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("__mcall_3_poly", "i64(i64,i64,i64,i64,i64,ptr)")
  Tungsten.noinline!
  if name == __wv_sso_sym4(99, 97, 108, 108) && __wv_is_closure?(recv)
    return w_closure_call_3(recv, arg0, arg1, arg2)
  buf = stack_alloc(24)
  ptr_store_u64(buf, arg0 ## u64)
  ptr_store_u64(buf, 8, arg1 ## u64)
  ptr_store_u64(buf, 16, arg2 ## u64)
  w_method_call_cached(recv, name, buf, 3, cache)

fn __mcall_3_inline(recv, name, arg0, arg1, arg2, cache, paired) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.alwaysinline!
  if cache != 0 && ((recv ## u64) & 0xFFFF_0000_0000_000F) == 4 && (recv ## u64) >= 16
    key = 0x1_0000_0000 | (ptr_load_u16(recv & -16) ## u64)
    tk = raw_atomic_load_u64(cache)
    if paired != 0 && tk != key && tk != 0
      cache += 24
      tk = raw_atomic_load_u64(cache)
    if tk == key
      car = raw_atomic_load_u32(cache + 8) ## i64
      fp = raw_atomic_load_u64(cache + 16) ## i64
      if car == 3 && fp != 0 && raw_atomic_load_u64(cache) == key
        return ccall_nobox("__rt_call_fn4", fp, recv, arg0, arg1, arg2)
  __mcall_3_poly(recv, name, arg0, arg1, arg2, cache)

fn w_method_call_cached_3_any(recv, name, arg0, arg1, arg2, cache) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_method_call_cached_3_any", "i64(i64,i64,i64,i64,i64,ptr)")
  Tungsten.alwaysinline!
  __mcall_3_inline(recv, name, arg0, arg1, arg2, cache, 0)

fn w_method_call_pic_3_any(recv, name, arg0, arg1, arg2, cache) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_method_call_pic_3_any", "i64(i64,i64,i64,i64,i64,ptr)")
  Tungsten.alwaysinline!
  __mcall_3_inline(recv, name, arg0, arg1, arg2, cache, 1)

fn w_method_call_fast(recv, name, args_ptr, argc) (i64, i64, i64, i64) i64
  Tungsten.export!("w_method_call_fast", "i64(i64,i64,ptr,i32)")
  __mcall_slow(recv, name, args_ptr, argc, 0, __dispatch_key_inline(recv))

fn w_method_call_0(recv, name) (i64, i64) i64
  Tungsten.inline!
  w_method_call_fast(recv, name, 0, 0)

fn w_method_call_1(recv, name, a0_in) (i64, i64, i64) i64
  Tungsten.inline!
  __addr_a0 = stack_alloc(8)
  a0 = a0_in
  ptr_store_u64(__addr_a0, a0 ## u64)
  w_method_call_fast(recv, name, __addr_a0, 1)

# `super(...)` in method `name` of class `klass`: the method of that name which
# the class inherits. A class without a constructor is built from no arguments.
fn w_super_call(recv, klass, name, args_arr) (i64, i64, i64, i64) i64
  Tungsten.export!("w_super_call")
  am = WArrayMetaView.at(__wv_arr_ptr(args_arr))
  argc = am$size ## i64
  is_static = __wv_is_class?(recv)
  kp = WClassView.at(klass & -16)$superclass ## i64
  mp = __method_lookup_chain(kp, name, is_static, argc + 1) ## i64
  if mp == 0
    mp = __method_lookup_chain(kp, name, is_static, -1)
    if mp != 0
      __arity_check(recv, __dispatch_key_inline(recv), is_static ? 0 : kp, name, argc)
  if mp == 0
    if argc == 0 && !is_static && name == __wv_sso_sym3(110, 101, 119) # :new
      return 0
    __super_error(klass, kp, name, argc)
  __bind_and_invoke_method(mp, recv, (am$slots ## i64) + ((am$start ## i64) << 3), argc)

fn __super_error(klass, kp, name, argc) (i64, i64, i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  sb = w_strbuf_new(__wv_box_int(96))
  w_strbuf_append(sb, wvalue_bits("super: "))
  if kp == 0
    w_strbuf_append(sb, w_string(WClassView.at(klass & -16)$name ## i64))
    w_strbuf_append(sb, wvalue_bits(" has no superclass"))
  else
    w_strbuf_append(sb, w_string(WClassView.at(kp)$name ## i64))
    w_strbuf_append(sb, wvalue_bits(" has no "))
    w_strbuf_append(sb, name & -2)
    w_strbuf_append(sb, wvalue_bits("/"))
    w_strbuf_append(sb, w_int_to_s_fast(argc))
  __trace_loc_from_miss()
  w_raise_error_named(w_rt_as_str(wvalue_bits("NoMethodError")), w_rt_as_str(w_strbuf_to_s(sb)))

fn w_method_call(recv, name, args_arr) (i64, i64, i64) i64
  Tungsten.export!("w_method_call")
  if __wv_is_array?(args_arr)
    ap = __wv_arr_ptr(args_arr)
    am = WArrayMetaView.at(ap)
    if am$ebits == 65
      return w_method_call_fast(recv, name, (am$slots ## i64) + ((am$start ## i64) << 3), am$size ## i64)
    return w_method_dispatch(recv, name, ap, args_arr)
  w_method_dispatch(recv, name, args_arr & -16, 0)

# ---- Always-Inlined Closed-World `w_fast_*` Dispatchers ----

fn __fast_size_slow(recv, cache) (i64, i64) i64
  Tungsten.export!("__fast_size_slow", "i64(i64,ptr)")
  Tungsten.noinline!
  if __wv_is_string?(recv)
    return __wv_box_int(w_string_byte_length(recv))
  if __wv_is_rope?(recv)
    return __wv_box_int(WRopeView.at(recv & -16)$total_len ## i64)
  if __wv_is_body?(recv)
    return __wv_box_int(((recv ## u64) & 0xFFFF) ## i64)
  if __wv_is_wire_seq?(recv)
    return __wv_box_int(w_wire_sequence_size(recv))
  w_method_call_cached_0(recv, __wv_sso_sym4(115, 105, 122, 101), cache) # :size

fn w_fast_size(recv, cache) (i64, i64) i64
  Tungsten.export!("w_fast_size", "i64(i64,ptr)")
  Tungsten.alwaysinline!
  if __wv_is_array?(recv)
    return __wv_box_int(WArrayMetaView.at(__wv_arr_ptr(recv))$size ## i64)
  if __wv_is_hash?(recv)
    return __wv_box_int(WHashMetaView.at(recv & -16)$count ## i64)
  if __wv_is_string?(recv)
    sm = ((recv ## u64) >> 1) & 7
    if sm <= 5
      return (0xFFFA_0000_0000_0000 | sm) ## i64
    if sm == 6
      sc = ((recv ## u64) >> 28) & 63
      if sc != 0
        return (0xFFFA_0000_0000_0000 | sc) ## i64
      return __wv_box_int(w_string_byte_length(recv))
    return (0xFFFA_0000_0000_0000 | ((WStringMetaView.at(recv & 0x0000_FFFF_FFFF_FFF0)$len_flags & 0x7FFF_FFFF) ## u64)) ## i64
  if __wv_is_rope?(recv)
    return __wv_box_int(WRopeView.at(recv & -16)$total_len ## i64)
  if __wv_is_body?(recv)
    return __wv_box_int(((recv ## u64) & 0xFFFF) ## i64)
  if __wv_is_wire_seq?(recv)
    return __wv_box_int(w_wire_sequence_size(recv))
  w_method_call_cached_0(recv, __wv_sso_sym4(115, 105, 122, 101), cache) # :size

fn w_fast_to_s(recv, cache) (i64, i64) i64
  Tungsten.export!("w_fast_to_s", "i64(i64,ptr)")
  Tungsten.alwaysinline!
  if __wv_is_string?(recv)
    return recv
  if __wv_is_int?(recv)
    return w_int_to_s_fast(__wv_as_int(recv))
  if __wv_is_symbol?(recv)
    return recv & -2
  __fast_to_s_slow(recv, cache)

fn __fast_to_s_slow(recv, cache) (i64, i64) i64
  Tungsten.export!("__fast_to_s_slow", "i64(i64,ptr)")
  Tungsten.noinline!
  if __wv_is_strbuf?(recv)
    return w_strbuf_to_s(recv)
  if __wv_is_rope?(recv)
    return w_rope_flatten(recv)
  if recv == 0
    return 0xFFF9_0000_0000_0000
  if recv == 1
    return w_string_lit_sso(0x65736C6166, 5)
  if recv == 2
    return w_string_lit_sso(0x65757274, 4)
  if __wv_is_bigint?(recv)
    return w_bigint_to_s_extern(recv)
  w_method_call_cached_0(recv, __wv_sso_sym4(116, 111, 95, 115), cache)

fn w_fast_empty(recv, cache) (i64, i64) i64
  Tungsten.export!("w_fast_empty", "i64(i64,ptr)")
  Tungsten.alwaysinline!
  if __wv_is_array?(recv)
    return WArrayMetaView.at(__wv_arr_ptr(recv))$size == 0 ? 2 : 1
  if __wv_is_hash?(recv)
    return WHashMetaView.at(recv & -16)$count == 0 ? 2 : 1
  if __wv_is_string?(recv)
    sm = ((recv ## u64) >> 1) & 7
    if sm <= 5
      return sm == 0 ? 2 : 1
    return w_string_byte_length(recv) == 0 ? 2 : 1
  if __wv_is_rope?(recv)
    return WRopeView.at(recv & -16)$total_len == 0 ? 2 : 1
  w_method_call_cached_0(recv, w_symbol_cstr_empty_q(), cache)

fn w_fast_empty_p(recv, cache) (i64, i64) i64
  Tungsten.export!("w_fast_empty_p", "i64(i64,ptr)")
  Tungsten.alwaysinline!
  w_fast_empty(recv, cache)

fn w_symbol_cstr_empty_q() i64
  Tungsten.cold!
  s = w_rt_string_n_cstr_6(0x3F7974706D65) # "empty?"
  w_str_to_sym(s)

fn __fast_sym_get_nonhash(recv, sym, cache) (i64, i64, i64) i64
  Tungsten.export!("__fast_sym_get_nonhash", "i64(i64,i64,ptr)")
  Tungsten.noinline!
  if __wv_is_wire?(recv) && !__wv_is_wire_seq?(recv)
    return w_wire_field_load_nil(recv, sym)
  w_method_call_cached_1_any(recv, __wv_sso_sym2(91, 93), sym, cache)

fn w_fast_sym_get(recv, sym, cache) (i64, i64, i64) i64
  Tungsten.export!("w_fast_sym_get", "i64(i64,i64,ptr)")
  Tungsten.alwaysinline!
  if __wv_is_hash?(recv)
    hv = WHashMetaView.at(recv & -16)
    ic = WInlineCacheView.at(cache)
    d = ic$slot_hint ## i64
    if (d ## u32) < hv$used && (ptr_load_u64(hv$keys ## i64, d << 3) ## i64) == sym
      return ptr_load_u64(hv$values ## i64, d << 3) ## i64
    dense = __hash_probe_ptr(recv & -16, sym)
    if dense < 0
      return 0
    ic$slot_hint = dense ## u32
    return ptr_load_u64(hv$values ## i64, dense << 3) ## i64
  __fast_sym_get_nonhash(recv, sym, cache)

fn __fast_sym_set_slow(recv, sym, val, cache) (i64, i64, i64, i64) i64
  Tungsten.export!("__fast_sym_set_slow", "i64(i64,i64,i64,ptr)")
  Tungsten.noinline!
  if __wv_is_hash?(recv)
    out = w_hash_set(recv, sym, val)
    dense = __hash_probe_ptr(recv & -16, sym)
    if dense >= 0
      WInlineCacheView.at(cache)$slot_hint = dense ## u32
    return out
  if __wv_is_wire?(recv) && !__wv_is_wire_seq?(recv)
    return w_wire_field_store(recv, sym, val)
  w_method_call_cached_2_any(recv, __wv_sso_sym3(91, 93, 61), sym, val, cache)

fn w_fast_sym_set(recv, sym, val, cache) (i64, i64, i64, i64) i64
  Tungsten.export!("w_fast_sym_set", "i64(i64,i64,i64,ptr)")
  Tungsten.alwaysinline!
  if __wv_is_hash?(recv)
    hv = WHashMetaView.at(recv & -16)
    if (((hv$flags & 1) | hv$iter_depth) == 0) && ((hv$gc_flags & 28) != 4)
      ic = WInlineCacheView.at(cache)
      d = ic$slot_hint ## i64
      if (d ## u32) < hv$used && (ptr_load_u64(hv$keys ## i64, d << 3) ## i64) == sym
        ptr_store_u64(hv$values ## i64, d << 3, val ## u64)
        return val
  __fast_sym_set_slow(recv, sym, val, cache)

fn w_fast_idx_get(recv, key, cache) (i64, i64, i64) i64
  Tungsten.export!("w_fast_idx_get", "i64(i64,i64,ptr)")
  Tungsten.inline!
  if __wv_is_array?(recv) && __wv_is_int?(key)
    ap = __wv_arr_ptr(recv)
    am = WArrayMetaView.at(ap)
    i = __wv_as_int(key)
    if i < 0
      i += (am$size ## i64)
    if (i ## u64) >= (am$size ## u64)
      return 0
    if am$ebits == 65
      return ptr_load_u64(am$slots ## i64, ((am$start ## i64) + i) << 3) ## i64
    return w_rt_array_slot_load_decoded(ap, i)
  if __wv_is_hash?(recv)
    return w_hash_get(recv, key)
  if __wv_is_body?(recv) && __wv_is_int?(key)
    blen = ((recv ## u64) & 0xFFFF) ## i64
    i = __wv_as_int(key)
    if i < 0
      i += blen
    if i < 0 || i >= blen
      return 0
    boff = (((recv ## u64) >> 16) & 0x1FFF_FFFF) ## u32
    return w_body_arena_get(boff, i ## u32)
  if __wv_is_wire?(recv)
    if __wv_is_wire_seq?(recv)
      return __wv_is_int?(key) ? w_wire_sequence_get(recv, __wv_as_int(key)) : 0
    return w_wire_field_load_nil(recv, key)
  w_method_call_cached_1_any(recv, __wv_sso_sym2(91, 93), key, cache)

fn w_fast_idx_set(recv, key, val, cache) (i64, i64, i64, i64) i64
  Tungsten.export!("w_fast_idx_set", "i64(i64,i64,i64,ptr)")
  Tungsten.inline!
  if __wv_is_hash?(recv)
    return w_hash_set(recv, key, val)
  if __wv_is_array?(recv) && __wv_is_int?(key)
    ap = __wv_arr_ptr(recv)
    am = WArrayMetaView.at(ap)
    i = __wv_as_int(key)
    if i < 0
      i += (am$size ## i64)
    if am$ebits == 65 && (am$flags & 36) == 0 && (i ## u64) < (am$size ## u64)
      ptr_store_u64(am$slots ## i64, ((am$start ## i64) + i) << 3, val ## u64)
      return val
    return w_array_set(recv, key, val)
  if __wv_is_wire?(recv)
    if !__wv_is_wire_seq?(recv)
      return w_wire_field_store(recv, key, val)
    if __wv_is_int?(key)
      return w_wire_sequence_set(recv, __wv_as_int(key), val)
  w_method_call_cached_2_any(recv, __wv_sso_sym3(91, 93, 61), key, val, cache)

fn w_fast_push(recv, val, cache) (i64, i64, i64) i64
  Tungsten.export!("w_fast_push", "i64(i64,i64,ptr)")
  Tungsten.inline!
  if __wv_is_array?(recv)
    ap = __wv_arr_ptr(recv)
    am = WArrayMetaView.at(ap)
    idx = (am$start + am$size) ## i64
    if am$ebits == 65 && idx < (am$cap ## i64) && (am$flags & 34) == 2
      ptr_store_u64(am$slots ## i64, idx << 3, val ## u64)
      am$size = am$size + 1
      return recv
    return w_array_push(recv, val)
  w_method_call_cached_1_any(recv, __wv_sso_sym4(112, 117, 115, 104), val, cache)

fn w_fast_has_key(recv, key, cache) (i64, i64, i64) i64
  Tungsten.export!("w_fast_has_key", "i64(i64,i64,ptr)")
  if __wv_is_hash?(recv)
    return w_hash_has_key(recv, key)
  w_method_call_cached_1_any(recv, w_symbol_cstr_has_key_q(), key, cache)

fn w_symbol_cstr_has_key_q() i64
  Tungsten.cold!
  w_str_to_sym(w_rt_string_from_u64x2(0x3F79656B5F736168, 0, 8))

fn w_fast_keys(recv, cache) (i64, i64) i64
  Tungsten.export!("w_fast_keys", "i64(i64,ptr)")
  if __wv_is_hash?(recv)
    return w_hash_keys(recv)
  w_method_call_cached_0(recv, __wv_sso_sym4(107, 101, 121, 115), cache)

fn w_fast_slice2(recv, start_v, len_v, cache) (i64, i64, i64, i64) i64
  Tungsten.export!("w_fast_slice2", "i64(i64,i64,i64,ptr)")
  Tungsten.alwaysinline!
  if (__wv_is_string?(recv) || __wv_is_rope?(recv)) && __wv_is_int?(start_v) && __wv_is_int?(len_v)
    return w_string_slice_raw(recv, __wv_as_int(start_v), __wv_as_int(len_v))
  if __wv_is_array?(recv) && __wv_is_int?(start_v) && __wv_is_int?(len_v)
    return w_array_view(recv, start_v, len_v)
  w_method_call_cached_2_any(recv, (0xFFF9_0000_0000_000B | (0x6563696C73 << 4)) ## i64, start_v, len_v, cache)

fn w_fast_starts_with(recv, prefix, cache) (i64, i64, i64) i64
  Tungsten.export!("w_fast_starts_with", "i64(i64,i64,ptr)")
  __addr_pd = stack_alloc(8)
  __addr_sb1 = stack_alloc(8)
  __addr_sb2 = stack_alloc(8)
  __addr_sd = stack_alloc(8)
  if __wv_is_string?(recv) || __wv_is_rope?(recv)
    if __wv_is_rope?(recv)
      recv = w_rope_flatten(recv)
    if !__wv_is_string?(prefix)
      found = __ask_pattern(recv, wvalue_bits("starts_with?"), prefix, 0, 1) ## i64
      if found != -1
        return found
      prefix = w_text_argument(prefix)
    rm = ((recv ## u64) >> 1) & 7
    pm = ((prefix ## u64) >> 1) & 7
    if pm == 0
      return 2
    if rm <= 5 && pm <= 5
      if pm > rm
        return 1
      mask = ((1 ## u64) << (pm << 3)) - 1
      return ((((recv ## u64) ^ (prefix ## u64)) >> 4) & mask) == 0 ? 2 : 1
    sb1 = 0 ## u64
    sb2 = 0 ## u64
    sd = 0
    pd = 0
    ptr_store_u64(__addr_sb1, sb1 ## u64)
    ptr_store_u64(__addr_sd, sd ## u64)
    sl = __str_ptr_len_fast(recv, rm, __addr_sb1, __addr_sd)
    sb1 = ptr_load_u64(__addr_sb1)
    sd = ptr_load_u64(__addr_sd) ## i64
    ptr_store_u64(__addr_sb2, sb2 ## u64)
    ptr_store_u64(__addr_pd, pd ## u64)
    pl = __str_ptr_len_fast(prefix, pm, __addr_sb2, __addr_pd)
    sb2 = ptr_load_u64(__addr_sb2)
    pd = ptr_load_u64(__addr_pd) ## i64
    if pl > sl
      return 1
    return memcmp(sd, pd, pl) == 0 ? 2 : 1
  w_method_call_cached_1_any(recv, w_str_to_sym(w_rt_string_from_u64x2(0x775F737472617473, 0x3F687469, 12)), prefix, cache)

fn w_fast_ends_with(recv, suffix, cache) (i64, i64, i64) i64
  Tungsten.export!("w_fast_ends_with", "i64(i64,i64,ptr)")
  __addr_pd = stack_alloc(8)
  __addr_sb1 = stack_alloc(8)
  __addr_sb2 = stack_alloc(8)
  __addr_sd = stack_alloc(8)
  if __wv_is_string?(recv) || __wv_is_rope?(recv)
    if __wv_is_rope?(recv)
      recv = w_rope_flatten(recv)
    if !__wv_is_string?(suffix)
      suffix = w_text_argument(suffix)
    rm = ((recv ## u64) >> 1) & 7
    sm = ((suffix ## u64) >> 1) & 7
    if sm == 0
      return 2
    sb1 = 0 ## u64
    sb2 = 0 ## u64
    sd = 0
    pd = 0
    ptr_store_u64(__addr_sb1, sb1 ## u64)
    ptr_store_u64(__addr_sd, sd ## u64)
    sl = __str_ptr_len_fast(recv, rm, __addr_sb1, __addr_sd)
    sb1 = ptr_load_u64(__addr_sb1)
    sd = ptr_load_u64(__addr_sd) ## i64
    ptr_store_u64(__addr_sb2, sb2 ## u64)
    ptr_store_u64(__addr_pd, pd ## u64)
    pl = __str_ptr_len_fast(suffix, sm, __addr_sb2, __addr_pd)
    sb2 = ptr_load_u64(__addr_sb2)
    pd = ptr_load_u64(__addr_pd) ## i64
    if pl > sl
      return 1
    return memcmp(sd + sl - pl, pd, pl) == 0 ? 2 : 1
  w_method_call_cached_1_any(recv, w_str_to_sym(w_rt_string_from_u64x2(0x7469775F73646E65, 0x3F68, 10)), suffix, cache)

# A successful read cannot call user code, resize the string or fail
# halfway through the range. Leave empty and reversed ranges untouched.
fn w_string_byte_sum(recv, first, last) (i64 i64 i64) i64
  Tungsten.export!("w_string_byte_sum")
  if first < 0 || first >= last || !__wv_is_string?(recv)
    return -1
  addr = stack_alloc(8)
  mode = ((recv ## u64) >> 1) & 7
  len = __str_ptr_len_fast(recv, mode, stack_alloc(8), addr)
  if last > len
    return -1
  ptr = raw_load_u64(addr, 0) + first
  n = last - first
  sum = 0
  i = 0
  while i < n
    sum += raw_load_u8(ptr, i)
    i += 1
  sum

fn w_fast_byte_at(recv, idx_v, cache) (i64, i64, i64) i64
  Tungsten.export!("w_fast_byte_at", "i64(i64,i64,ptr)")
  Tungsten.inline!
  if __wv_is_string?(recv) && __wv_is_int?(idx_v)
    return w_string_byte_at_raw(recv, __wv_as_int(idx_v))
  w_method_call_cached_1_any(recv, w_str_to_sym(w_rt_string_from_u64x2(0x74615F65747962, 0, 7)), idx_v, cache)

# Raw index intrinsic. Keep nil and negative indexing in the boxed result.
# A receiver narrowed speculatively can still require normal dispatch.
fn w_string_byte_at_raw(recv, index) (i64 i64) i64
  Tungsten.export!("w_string_byte_at_raw")
  Tungsten.alwaysinline!
  if !__wv_is_string?(recv)
    return w_fast_byte_at(recv, w_int(index), 0)
  mode = ((recv ## u64) >> 1) & 7
  i = index
  if mode <= 5
    if i < 0
      i += mode ## i64
    if (i ## u64) >= mode
      return 0
    return __wv_box_int(((recv ## u64) >> (4 + (i << 3))) & 255)
  ptr = stack_alloc(8)
  len = __str_ptr_len_fast(recv, mode, 0, ptr)
  if i < 0
    i += len
  if i < 0 || i >= len
    return 0
  __wv_box_int(raw_load_u8(raw_load_u64(ptr, 0), i))

fn w_fast_strip(recv, cache) (i64, i64) i64
  Tungsten.export!("w_fast_strip", "i64(i64,ptr)")
  if __wv_is_string?(recv) || __wv_is_rope?(recv)
    return w_string_trim_ascii(recv, 1, 1)
  w_method_call_cached_0(recv, (0xFFF9_0000_0000_000B | (0x7069727473 << 4)) ## i64, cache)

fn w_fast_index(recv, arg, cache) (i64, i64, i64) i64
  Tungsten.export!("w_fast_index", "i64(i64,i64,ptr)")
  if (__wv_is_string?(recv) || __wv_is_rope?(recv)) && (__wv_is_string?(arg) || __wv_is_rope?(arg))
    return w_string_index(recv, arg, 0)
  w_method_call_cached_1_any(recv, (0xFFF9_0000_0000_000B | (0x7865646E69 << 4)) ## i64, arg, cache)

# Binary composition of a masked affine map. For a low-bit mask the
# intermediate products may wrap modulo 2^64. The distance can exceed
# INT64_MAX, so use a logical shift even for a signed induction variable.
fn w_iterate_affine_i64(x, first, limit, a, b, mask) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_iterate_affine_i64")
  if first >= limit
    return x
  count = limit - first
  while count != 0
    if (count & 1) != 0
      x = (a * x + b) & mask
    count = ((count ## u64) >> 1) ## i64
    b = ((a + 1) * b) & mask
    a = (a * a) & mask
  x

# Compose (x, i) -> (a*x + i, i+1) modulo m. The signed remainder
# agrees only while the dividend is nonnegative and cannot overflow.
# With 31-bit factors, two products plus one residue fit in signed i64.
# Out-of-domain inputs return -1 and execute the original signed loop.
fn w_try_iterate_indexed_mod(x, first, limit, scale, m) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_try_iterate_indexed_mod")
  if first < 0 || first >= limit || limit > 4611686018427387904
    return -1
  if x < 0 || x > 2147483647 || scale < 0 || scale > 2147483647 || m < 2 || m > 2147483647
    return -1
  # A block of k steps is (a*x + b*i + c, i+k). Squaring this
  # transformation accounts for the index advance in the second block.
  count = limit - first
  i = first % m
  a = scale % m
  b = 1
  c = 0
  k = 1
  while count > 0
    if (count & 1) != 0
      x = (a * x + b * i + c) % m
      i = (i + k) % m
    count = count >> 1
    c = ((a + 1) * c + b * k) % m
    b = ((a + 1) * b) % m
    a = (a * a) % m
    k = (k + k) % m
  x

fn w_fast_abs(recv, cache) (i64, i64) i64
  Tungsten.export!("w_fast_abs", "i64(i64,ptr)")
  Tungsten.inline!
  if __wv_is_int?(recv)
    x = __wv_as_int(recv)
    return x < 0 ? w_int(-x) : recv
  if __wv_is_double?(recv)
    d = __wv_unbox_f64(recv)
    return __wv_box_f64(d < ~0.0 ? -d : d)
  w_method_call_cached_0(recv, __wv_sso_sym3(97, 98, 115), cache)

# ---- Memoization (`w_memo_*` & `__w_memo_call*_i64`) ----

fn __memo_hash(args_ptr, arity) (i64, i64) u64
  Tungsten.alwaysinline!
  if arity == 1
    x = (ptr_load_u64(args_ptr) ## u64) ^ 0x9E37_79B9_7F4A_7C15
    x = (x ^ (x >> 30)) * 0xBF58_476D_1CE4_E5B9
    return x ^ (x >> 27)
  if arity == 2
    x = ((ptr_load_u64(args_ptr) ## u64) * 0x9E37_79B9_7F4A_7C15) ^ (ptr_load_u64(args_ptr, 8) ## u64)
    x = (x ^ (x >> 30)) * 0xBF58_476D_1CE4_E5B9
    return x ^ (x >> 27)
  w_rt_hash_wyhash(args_ptr, arity << 3)

fn __memo_alloc(tp, cap) (i64, i64) i64
  tv = WMemoTableView.at(tp)
  tv$cap = cap ## i32
  ar = tv$arity > 0 ? (tv$arity ## i64) : 1
  keys = malloc((cap * ar) << 3) ## i64
  i = 0
  while i < cap
    ptr_store_u64(keys, (i * ar) << 3, 3) # W_UNDEF = 3
    i += 1
  tv$keys = keys ## u64
  tv$values = calloc(cap, 8) ## u64
  0

fn __memo_insert_raw(tp, args_ptr, val) (i64, i64, i64) i64
  tv = WMemoTableView.at(tp)
  ar = tv$arity > 0 ? (tv$arity ## i64) : 1
  mask = ((tv$cap - 1) ## u64)
  idx = (__memo_hash(args_ptr, tv$arity ## i64) & mask) ## i64
  keys = tv$keys ## i64
  while ptr_load_u64(keys, (idx * ar) << 3) != 3
    idx = (((idx + 1) ## u64) & mask) ## i64
  if tv$arity > 0
    memcpy(keys + ((idx * ar) << 3), args_ptr, (tv$arity ## i64) << 3)
  else
    ptr_store_u64(keys, idx << 3, 0)
  ptr_store_u64(tv$values ## i64, idx << 3, val ## u64)
  tv$count = tv$count + 1
  0

fn w_memo_init(sha_ptr) (i64) i64
  Tungsten.export!("w_memo_init", "ptr(ptr)")
  tp = calloc(1, 56) ## i64
  if tp != 0
    nd = calloc(1, 16) ## i64
    if nd != 0
      ptr_store_u64(nd, 0, tp ## u64)
      head_slot = __rt_state() + 376
      while true
        old_h = raw_atomic_load_u64(head_slot)
        ptr_store_u64(nd, 8, old_h)
        if raw_atomic_cas_u64(head_slot, old_h, nd ## u64) != 0
          break
  tp

fn w_memo_lookup(tp, args_ptr, arity) (i64, i64, i64) i64
  Tungsten.export!("w_memo_lookup", "i64(ptr,ptr,i32)")
  tv = WMemoTableView.at(tp)
  if tv$disabled != 0
    return 4
  if tv$arity == 0 && arity != 0
    tv$arity = arity ## i32
  if tv$keys == 0
    __memo_alloc(tp, 256)
  ar = tv$arity > 0 ? (tv$arity ## i64) : 1
  mask = ((tv$cap - 1) ## u64)
  idx = (__memo_hash(args_ptr, arity) & mask) ## i64
  keys = tv$keys ## i64
  while ptr_load_u64(keys, (idx * ar) << 3) != 3
    kp = keys + ((idx * ar) << 3)
    matched = true
    j = 0
    while j < arity
      if ptr_load_u64(kp, j << 3) != ptr_load_u64(args_ptr, j << 3)
        matched = false
        break
      j += 1
    if matched
      tv$hits = tv$hits + 1
      return ptr_load_u64(tv$values ## i64, idx << 3) ## i64
    idx = (((idx + 1) ## u64) & mask) ## i64
  4

fn w_memo_store(tp, args_ptr, arity, result) (i64, i64, i64, i64) i64
  Tungsten.export!("w_memo_store", "void(ptr,ptr,i32,i64)")
  tv = WMemoTableView.at(tp)
  if tv$disabled != 0
    return 0
  if tv$arity == 0 && arity != 0
    tv$arity = arity ## i32
  if tv$keys == 0
    __memo_alloc(tp, 256)
  if tv$count >= 4096 && (tv$hits ## i64) * 64 < (tv$count ## i64)
    tv$disabled = 1
    return 0
  if tv$count >= 1048576
    return 0
  if ((tv$count + 1) ## i64) * 4 > (tv$cap ## i64) * 3
    old_cap = tv$cap ## i64
    old_keys = tv$keys ## i64
    old_vals = tv$values ## i64
    ar = tv$arity > 0 ? (tv$arity ## i64) : 1
    tv$count = 0
    __memo_alloc(tp, old_cap * 2)
    i = 0
    while i < old_cap
      if ptr_load_u64(old_keys, (i * ar) << 3) != 3
        __memo_insert_raw(tp, old_keys + ((i * ar) << 3), ptr_load_u64(old_vals, i << 3) ## i64)
      i += 1
    free(old_keys)
    free(old_vals)
  __memo_insert_raw(tp, args_ptr, result)

fn w_memo_save(tp, sha_ptr) (i64, i64) i64
  Tungsten.export!("w_memo_save", "void(ptr,ptr)")
  0

fn __w_memo_call0_i64(tp, fn_ptr) (i64, i64) i64
  Tungsten.export!("__w_memo_call0_i64", "i64(ptr,ptr)")
  __addr_dummy = stack_alloc(8)
  dummy = 0 ## u64
  ptr_store_u64(__addr_dummy, dummy ## u64)
  c = w_memo_lookup(tp, __addr_dummy, 0)
  dummy = ptr_load_u64(__addr_dummy)
  if c != 4
    return c
  r = ccall_nobox("__rt_call_fn0", fn_ptr)
  ptr_store_u64(__addr_dummy, dummy ## u64)
  w_memo_store(tp, __addr_dummy, 0, r)
  dummy = ptr_load_u64(__addr_dummy)
  r

fn __w_memo_call1_i64(tp, fn_ptr, a0_in) (i64, i64, i64) i64
  Tungsten.export!("__w_memo_call1_i64", "i64(ptr,ptr,i64)")
  __addr_a0 = stack_alloc(8)
  if WMemoTableView.at(tp)$disabled != 0
    return ccall_nobox("__rt_call_fn1", fn_ptr, a0_in)
  a0 = a0_in
  ptr_store_u64(__addr_a0, a0 ## u64)
  c = w_memo_lookup(tp, __addr_a0, 1)
  a0 = ptr_load_u64(__addr_a0) ## i64
  if c != 4
    return c
  r = ccall_nobox("__rt_call_fn1", fn_ptr, a0)
  ptr_store_u64(__addr_a0, a0 ## u64)
  w_memo_store(tp, __addr_a0, 1, r)
  a0 = ptr_load_u64(__addr_a0) ## i64
  r

fn __w_memo_call2_i64(tp, fn_ptr, a0, a1) (i64, i64, i64, i64) i64
  Tungsten.export!("__w_memo_call2_i64", "i64(ptr,ptr,i64,i64)")
  if WMemoTableView.at(tp)$disabled != 0
    return ccall_nobox("__rt_call_fn2", fn_ptr, a0, a1)
  buf = malloc(16) ## i64
  ptr_store_u64(buf, a0 ## u64)
  ptr_store_u64(buf, 8, a1 ## u64)
  c = w_memo_lookup(tp, buf, 2)
  if c != 4
    free(buf)
    return c
  r = ccall_nobox("__rt_call_fn2", fn_ptr, a0, a1)
  w_memo_store(tp, buf, 2, r)
  free(buf)
  r

# ---- Switch Canonicalization & Class Introspection ----

fn w_switch_canonical(v_in) (i64) i64
  Tungsten.export!("w_switch_canonical")
  v = __wv_is_rope?(v_in) ? w_rope_flatten(v_in) : v_in
  if !__wv_is_stringy?(v)
    return v
  mode = ((v ## u64) >> 1) & 7
  if mode <= 5
    return v
  if mode == 6
    return ((v ## u64) & 0xFFFF_FFFC_0FFF_FFFF) ## i64
  is_sym = v & 1
  ws = v & 0x0000_FFFF_FFFF_FFF0
  mv = WStringMetaView.at(ws)
  slen = (mv$len_flags & 0x7FFF_FFFF) ## i64
  if slen <= 5
    return __box_sso_ptr(ws + 16, slen) | is_sym
  if slen <= 61
    s = __slab_intern_insert(ws + 16, slen, (mv$len_flags >> 31) ## i64, 0)
    if (((s ## u64) >> 1) & 7) == 6
      return (((s ## u64) & 0xFFFF_FFFC_0FFF_FFFF) | (is_sym ## u64)) ## i64
  v

fn w_class_of(v) (i64) i64
  Tungsten.export!("w_class_of")
  st = WRtCoreState.at(__rt_state())
  ct = ccall_nobox("__rt_class_table_addr")
  if __wv_is_class?(v)
    ncnt = st$class_count ## i64
    i = 0
    while i < ncnt
      kp = ptr_load_u64(ct, i << 3) ## i64
      if kp != 0 && WClassView.at(kp)$name != 0 && strcmp(WClassView.at(kp)$name ## i64, __as_cstr_lit5(0x7373616C43)) == 0
        return kp | 12
      i += 1
    buf = stack_alloc(8)
    ptr_store_u64(buf, 0x7373616C43)
    return w_class_new(buf, 0)
  if __wv_is_instance?(v)
    cid = WObjectMetaView.at(v & -16)$class_id ## i64
    kp = ptr_load_u64(ct, cid << 3) ## i64
    if kp != 0
      return kp | 12
  tn = w_type_name(v)
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  n = __str_ptr_len_fast(tn, ((tn ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  want = strndup(p, n)
  ncnt = st$class_count ## i64
  i = 0
  while i < ncnt
    kp = ptr_load_u64(ct, i << 3) ## i64
    if kp != 0 && WClassView.at(kp)$name != 0 && strcmp(WClassView.at(kp)$name ## i64, want) == 0
      free(want)
      return kp | 12
    i += 1
  res = w_class_new(want, 0)
  free(want)
  res

fn __as_cstr_lit5(u64_chars) (u64) i64
  Tungsten.cold!
  s = w_string_lit_sso(u64_chars, 5)
  w_str_to_sym(s)
  # Return static "Class" cstr on heap once if needed
  buf = stack_alloc(8)
  ptr_store_u64(buf, u64_chars)
  strdup(buf)

fn w_class_name(v) (i64) i64
  Tungsten.export!("w_class_name")
  if __wv_is_class?(v)
    return w_string_lit_sso(0x7373616C43, 5)
  w_type_name(v)

fn w_class_by_name(name_v) (i64) i64
  Tungsten.export!("w_class_by_name")
  nm = w_rt_as_str(name_v)
  if nm == 0
    return 0
  st = WRtCoreState.at(__rt_state())
  ct = ccall_nobox("__rt_class_table_addr")
  ncnt = st$class_count ## i64
  i = 0
  while i < ncnt
    kp = ptr_load_u64(ct, i << 3) ## i64
    if kp != 0 && WClassView.at(kp)$name != 0 && strcmp(WClassView.at(kp)$name ## i64, nm) == 0
      return kp | 12
    i += 1
  0

fn w_rt_instance_custom_hash(val) (i64) i64
  Tungsten.export!("w_rt_instance_custom_hash")
  cid = WObjectMetaView.at(val & -16)$class_id ## i64
  kp = ptr_load_u64(ccall_nobox("__rt_class_table_addr"), cid << 3) ## i64
  if kp == 0
    return 4
  mp = __method_lookup_chain(kp, __wv_sso_sym4(104, 97, 115, 104), false, 1)
  if mp == 0
    mp = __method_lookup_chain(kp, __wv_sso_sym4(104, 97, 115, 104), false, -1)
  if mp == 0
    return 4
  __bind_and_invoke_method(mp, val, 0, 0)

# Whether the class at `kp` has or inherits a one-argument method `sym`.
fn w_rt_class_has_method(kp, sym) (i64, i64) i64
  Tungsten.export!("w_rt_class_has_method")
  __method_lookup_chain(kp, sym, false, 2) != 0 ? 1 : 0

fn w_rt_instance_custom_cmp(a, b) (i64, i64) i64
  Tungsten.export!("w_rt_instance_custom_cmp")
  cid = WObjectMetaView.at(a & -16)$class_id ## i64
  kp = ptr_load_u64(ccall_nobox("__rt_class_table_addr"), cid << 3) ## i64
  if kp == 0
    return 4
  mp = __method_lookup_chain(kp, __wv_sso_sym3(60, 61, 62), false, 2)
  if mp == 0
    mp = __method_lookup_chain(kp, __wv_sso_sym3(60, 61, 62), false, -1)
  if mp == 0
    return 4
  arg_buf = stack_alloc(8)
  ptr_store_u64(arg_buf, b ## u64)
  __bind_and_invoke_method(mp, a, arg_buf, 1)

fn w_sync_handle_kind_support(v) (i64) i64
  Tungsten.export!("w_sync_handle_kind_support")
  if __rt_is_obj?(v) != 0
    sub = v & 15
    if sub == 1
      return __wv_box_int(1)
    if sub == 0
      t = raw_load_u8(v & -16, 0)
      if t == 1
        return __wv_box_int(2)
      if t == 4
        return __wv_box_int(3)
      if t == 2
        return __wv_box_int(4)
  __wv_box_int(0)

fn w_compiler_image_lean_profile() i64
  Tungsten.export!("w_compiler_image_lean_profile")
  0

fn w_native_data_elem(recv, field, idx) (i64, i64, i64) i64
  Tungsten.export!("w_native_data_elem")
  f = w_rt_as_str(field)
  limbs_lit = stack_alloc(8)
  raw_store_u64(limbs_lit, 0x0073626D696C) # "limbs\0"
  if f != 0 && strcmp(f, limbs_lit) == 0 && __wv_is_bigint?(recv)
    bp = recv & 0x0000_FFFF_FFFF_FFFE
    cap = WBigintMetaView.at(bp)$cap ## u64
    i = w_to_i64(idx)
    if i < 0 || (i ## u64) >= cap
      w_raise_cstr_msg("BigInt limb index out of capacity")
    return w_u64(ptr_load_u64(bp + 16, i << 3))
  w_raise_cstr_msg("unsupported native array element read")

fn w_native_data_elem_set(recv, field, idx, val) (i64, i64, i64, i64) i64
  Tungsten.export!("w_native_data_elem_set")
  f = w_rt_as_str(field)
  limbs_lit = stack_alloc(8)
  raw_store_u64(limbs_lit, 0x0073626D696C) # "limbs\0"
  if f != 0 && strcmp(f, limbs_lit) == 0 && __wv_is_bigint?(recv)
    bp = recv & 0x0000_FFFF_FFFF_FFFE
    cap = WBigintMetaView.at(bp)$cap ## u64
    i = w_to_i64(idx)
    if i < 0 || (i ## u64) >= cap
      w_raise_cstr_msg("BigInt limb index out of capacity")
    ptr_store_u64(bp + 16, i << 3, w_to_u64(val))
    return val
  w_raise_cstr_msg("unsupported native array element write")

fn __cstr_eq_lit(cstr, w0, w1) (i64, u64, u64) bool
  buf = stack_alloc(16)
  raw_store_u64(buf, 0, w0)
  raw_store_u64(buf, 8, w1)
  strcmp(cstr, buf) == 0

fn w_native_data_field(recv, name_v) (i64, i64) i64
  Tungsten.export!("w_native_data_field")
  nm = w_rt_as_str(name_v)
  if __wv_is_array?(recv)
    am = WArrayMetaView.at(__wv_arr_ptr(recv))
    if __cstr_eq_lit(nm, 0x007367616C66, 0)        # "flags"
      return w_int(am$flags ## i64)
    if __cstr_eq_lit(nm, 0x007374696265, 0)        # "ebits"
      b = am$ebits ## i64
      return w_int(b >= 128 ? b - 256 : b)
    if __cstr_eq_lit(nm, 0x676E69646F636E65, 0x0064695F) # "encoding_id"
      return w_int(am$encoding_id ## i64)
    if __cstr_eq_lit(nm, 0x007472617473, 0)        # "start"
      return w_int(am$start ## i64)
    if __cstr_eq_lit(nm, 0x00657A6973, 0)          # "size"
      return w_int(am$size ## i64)
    if __cstr_eq_lit(nm, 0x00706163, 0)             # "cap"
      return w_int(am$cap ## i64)
    if __cstr_eq_lit(nm, 0x0073746F6C73, 0)        # "slots"
      return w_int(am$slots ## i64)
  elsif __wv_is_bigint?(recv)
    bp = recv & 0x0000_FFFF_FFFF_FFFE
    bv = WBigintMetaView.at(bp)
    if __cstr_eq_lit(nm, 0x00657A6973, 0)          # "size"
      return w_int(bv$size ## i64)
    if __cstr_eq_lit(nm, 0x0030626D696C, 0)        # "limb0"
      return bv$size == 0 ? __wv_box_int(0) : w_u64(ptr_load_u64(bp + 16))
  elsif __rt_is_hash?(recv) != 0
    hm = WHashMetaView.at(recv & -16)
    if __cstr_eq_lit(nm, 0x00746E756F63, 0)        # "count"
      return w_int(hm$count ## i64)
    if __cstr_eq_lit(nm, 0x7974696361706163, 0)    # "capacity"
      return w_int(hm$cap ## i64)
    if __cstr_eq_lit(nm, 0x007367616C66, 0)        # "flags"
      return w_int(hm$flags ## i64)
  elsif __rt_is_strbuf?(recv) != 0
    sb = WStrBufView.at(recv & -16)
    if __cstr_eq_lit(nm, 0x006874676E656C, 0)      # "length"
      return w_int(sb$size ## i64)
  elsif __rt_is_mmap?(recv) != 0
    mv = WMmapMetaView.at(recv & -16)
    if __cstr_eq_lit(nm, 0x00657A6973, 0)          # "size"
      return w_int(mv$size)
  elsif __rt_is_obj?(recv) != 0
    p = recv & -16
    sub = recv & 15
    if sub == 9
      if __cstr_eq_lit(nm, 0x007374696265, 0)      # "ebits"
        b = raw_load_u8(p, 0)
        return w_int(b >= 128 ? b - 256 : b)
      if __cstr_eq_lit(nm, 0x00657A6973, 0)        # "size"
        return w_int(raw_load_u8(p, 1))
      if __cstr_eq_lit(nm, 0x0073746F6C73, 0)      # "slots"
        return w_int(p + 2)
    elsif sub == 0
      t = raw_load_u8(p, 0)
      if t == 18
        if __cstr_eq_lit(nm, 0x007374696265, 0)    # "ebits"
          b = raw_load_u8(p, 1)
          return w_int(b >= 128 ? b - 256 : b)
        if __cstr_eq_lit(nm, 0x007367616C66, 0)    # "flags"
          return w_int(raw_load_u8(p, 2))
        if __cstr_eq_lit(nm, 0x007472617473, 0)    # "start"
          return w_int(raw_load_u64(p, 8) ## i64)
        if __cstr_eq_lit(nm, 0x00657A6973, 0)      # "size"
          return w_int(raw_load_u64(p, 16) ## i64)
        if __cstr_eq_lit(nm, 0x00706163, 0)         # "cap"
          return w_int(raw_load_u64(p, 24) ## i64)
        if __cstr_eq_lit(nm, 0x0073746F6C73, 0)    # "slots"
          return w_int(raw_load_u64(p, 32) ## i64)
      elsif t == 5 || t == 6
        if __cstr_eq_lit(nm, 0x006E656C, 0)        # "len"
          return w_int(raw_load_u8(p, 1))
        if __cstr_eq_lit(nm, 0x00786966657270, 0)  # "prefix"
          pr = raw_load_u8(p, 2)
          return w_int(pr >= 128 ? pr - 256 : pr)
        if __cstr_eq_lit(nm, 0x006461705F, 0)      # "_pad"
          return w_int(raw_load_u8(p, 3))
  w_raise_cstr_msg("native data field is unavailable")

fn w_native_data_field_set(recv, name_v, value) (i64, i64, i64) i64
  Tungsten.export!("w_native_data_field_set")
  nm = w_rt_as_str(name_v)
  if __wv_is_bigint?(recv) && __cstr_eq_lit(nm, 0x00657A6973, 0)
    n = w_to_i64(value)
    if n < -2147483648 || n > 2147483647
      w_raise_cstr_msg("BigInt size is outside i32")
    WBigintMetaView.at(recv & 0x0000_FFFF_FFFF_FFFE)$size = n ## i32
    return value
  if __wv_is_array?(recv)
    am = WArrayMetaView.at(__wv_arr_ptr(recv))
    if __cstr_eq_lit(nm, 0x676E69646F636E65, 0x0064695F)
      n = w_to_i64(value)
      if n < 0 || n > 255
        w_raise_cstr_msg("ByteArray encoding_id is outside u8")
      am$encoding_id = n ## u8
      return value
    if __cstr_eq_lit(nm, 0x007472617473, 0)
      n = w_to_i64(value)
      if n < 0 || n > 4294967295
        w_raise_cstr_msg("Array header field is outside u32")
      am$start = n ## i32
      return value
    if __cstr_eq_lit(nm, 0x00657A6973, 0)
      n = w_to_i64(value)
      if n < 0 || n > 4294967295
        w_raise_cstr_msg("Array header field is outside u32")
      am$size = n ## i32
      return value
  w_raise_cstr_msg("native data field is read-only")
