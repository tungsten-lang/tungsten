# Compact insertion-ordered WHash runtime with alwaysinline 1st-probe hit
# fast paths in w_hash_get / w_hash_set, pattern matching, and WKwargs.

fn __hash_alloc_storage(hp, cap) (i64, i64) i64
  Tungsten.inline!
  hv = WHashMetaView.at(hp)
  # Single combined block: keys[cap] (8B) + values[cap] (8B) + index[cap] (4B) = cap * 20 bytes
  blk = malloc(cap * 20) ## i64
  vals = blk + (cap << 3)
  idx = vals + (cap << 3)
  memset(idx, 255, cap << 2)
  hv$cap = cap ## u32
  hv$keys = blk ## u64
  hv$values = vals ## u64
  hv$index = idx ## u64
  0

fn w_hash_new() i64
  Tungsten.export!("w_hash_new")
  Tungsten.inline!
  __rt_allocprof(3, 40)
  hp = calloc(1, 40) ## i64
  __hash_alloc_storage(hp, 8)
  __rt_gc_notify(3, hp, 200)
  hp | 5

fn w_rt_hash_new_with_cap(min_entries) (i64) i64
  Tungsten.export!("w_rt_hash_new_with_cap")
  cap = 8
  while cap * 3 <= (min_entries + 1) * 4
    cap <<= 1
  __rt_allocprof(3, 40)
  hp = calloc(1, 40) ## i64
  __hash_alloc_storage(hp, cap)
  __rt_gc_notify(3, hp, 40 + cap * 20)
  hp | 5

fn __hash_reset_ptr(hp) (i64) i64
  Tungsten.inline!
  hv = WHashMetaView.at(hp)
  hv$count = 0
  hv$used = 0
  hv$flags = 0
  hv$iter_depth = 0
  hv$gc_flags = 0
  memset(hv$index ## i64, 255, (hv$cap ## i64) << 2)
  0

fn w_hash_clear_reuse(hash_val) (i64) i64
  Tungsten.export!("w_hash_clear_reuse")
  if __wv_is_hash?(hash_val)
    __hash_reset_ptr(hash_val & -16)
  hash_val

fn w_hash_reuse_or_new(slot_ptr) (i64) i64
  Tungsten.export!("w_hash_reuse_or_new", "i64(ptr)")
  v = ptr_load_u64(slot_ptr) ## i64
  if v != 0
    hp = v & -16
    if (WHashMetaView.at(hp)$flags & 1) != 0
      nv = w_hash_new()
      ptr_store_u64(slot_ptr, nv ## u64)
      w_gc_register_reuse_slot(slot_ptr)
      return nv
    __hash_reset_ptr(hp)
    return v
  v = w_hash_new()
  ptr_store_u64(slot_ptr, v ## u64)
  w_gc_register_reuse_slot(slot_ptr)
  v

fn w_hash_reuse_and_drain_or_new(slot_ptr) (i64) i64
  Tungsten.export!("w_hash_reuse_and_drain_or_new", "i64(ptr)")
  v = ptr_load_u64(slot_ptr) ## i64
  if v != 0
    hp = v & -16
    hv = WHashMetaView.at(hp)
    if (hv$flags & 1) != 0
      nv = w_hash_new()
      ptr_store_u64(slot_ptr, nv ## u64)
      return nv
    used = hv$used ## i64
    keys = hv$keys ## i64
    vals = hv$values ## i64
    i = 0
    while i < used
      k = ptr_load_u64(keys, i << 3) ## i64
      if k != 4
        val = ptr_load_u64(vals, i << 3) ## i64
        if val != v
          if __wv_is_array?(val)
            if WArrayMetaView.at(__wv_arr_ptr(val))$ebits == 65
              ccall_nobox("w_array_recycle_public", val)
            else
              ccall_nobox("w_array_recycle", val)
          elsif __wv_is_hash?(val)
            w_hash_recycle(val)
          elsif __wv_is_strbuf?(val)
            w_strbuf_recycle(val)
      i += 1
    __hash_reset_ptr(hp)
    return v
  w_hash_reuse_or_new(slot_ptr)

fn w_hash_recycle_or_new() i64
  Tungsten.export!("w_hash_recycle_or_new")
  tls = WRtCoreTls.at(__rt_tls())
  cnt = tls$hash_pool_count
  if cnt > 0
    cnt -= 1
    tls$hash_pool_count = cnt
    v = ptr_load_u64(tls$hash_pool_ptr ## i64, cnt << 3) ## i64
    __hash_reset_ptr(v & -16)
    return v
  w_hash_new()

fn w_hash_recycle(v) (i64) i64
  Tungsten.export!("w_hash_recycle", "void")
  if !__wv_is_hash?(v)
    return 0
  hv = WHashMetaView.at(v & -16)
  if (hv$flags & 131) != 0
    return 0
  tls = WRtCoreTls.at(__rt_tls())
  cnt = tls$hash_pool_count
  if cnt < 16
    pool = tls$hash_pool_ptr ## i64
    if pool == 0
      pool = calloc(16, 8) ## i64
      tls$hash_pool_ptr = pool ## u64
    hv$flags = hv$flags | 2
    ptr_store_u64(pool, cnt << 3, v ## u64)
    tls$hash_pool_count = cnt + 1
  0

# Rebuild dense arrays and re-index on load-factor threshold or tombstone purge.
fn __hash_rebuild(hp, new_cap) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  hv = WHashMetaView.at(hp)
  old_cap = hv$cap ## i64
  old_used = hv$used ## i64
  old_count = hv$count ## i64
  old_keys = hv$keys ## i64
  old_vals = hv$values ## i64
  if new_cap != old_cap
    __hash_alloc_storage(hp, new_cap)
    nkeys = hv$keys ## i64
    nvals = hv$values ## i64
    if old_used == old_count
      if old_used > 0
        memcpy(nkeys, old_keys, old_used << 3)
        memcpy(nvals, old_vals, old_used << 3)
      hv$used = old_used ## u32
      hv$count = old_used ## u32
    else
      w = 0
      i = 0
      while i < old_used
        k = ptr_load_u64(old_keys, i << 3)
        if k != 4
          ptr_store_u64(nkeys, w << 3, k)
          ptr_store_u64(nvals, w << 3, ptr_load_u64(old_vals, i << 3))
          w += 1
        i += 1
      hv$used = w ## u32
      hv$count = w ## u32
    free(old_keys)
  else
    w = 0
    i = 0
    while i < old_used
      k = ptr_load_u64(old_keys, i << 3)
      if k != 4
        if w != i
          ptr_store_u64(old_keys, w << 3, k)
          ptr_store_u64(old_vals, w << 3, ptr_load_u64(old_vals, i << 3))
        w += 1
      i += 1
    hv$used = w ## u32
    hv$count = w ## u32
    memset(hv$index ## i64, 255, old_cap << 2)

  mask = ((hv$cap - 1) ## u64)
  idx_base = hv$index ## i64
  keys_base = hv$keys ## i64
  used_now = hv$used ## i64
  d = 0
  while d < used_now
    slot = (w_rt_hash_value_fast(ptr_load_u64(keys_base, d << 3) ## i64) & mask) ## i64
    while (((ptr_load_u32(idx_base, slot << 2) ## i64) << 32) >> 32) != -1
      slot = (((slot + 1) ## u64) & mask) ## i64
    ptr_store_u32(idx_base, slot << 2, d ## u32)
    d += 1
  0

# Probe returning dense index >= 0 or -1.
fn __hash_probe_ptr(hp, key) (i64, i64) i64
  Tungsten.export!("__hash_probe_ptr")
  Tungsten.inline!
  hv = WHashMetaView.at(hp)
  if hv$count == 0
    return -1
  mask = ((hv$cap - 1) ## u64)
  slot = (w_rt_hash_value_fast(key) & mask) ## i64
  idx_base = hv$index ## i64
  keys_base = hv$keys ## i64
  while true
    d = ((ptr_load_u32(idx_base, slot << 2) ## i64) << 32) >> 32
    if d == -1
      return -1
    if d >= 0
      ek = ptr_load_u64(keys_base, d << 3) ## i64
      if w_rt_hash_key_eq(ek, key) != 0
        return d
    slot = (((slot + 1) ## u64) & mask) ## i64
  -1

fn __hash_get_slow(hash_val, key) (i64, i64) i64
  Tungsten.export!("__hash_get_slow")
  Tungsten.noinline!
  if !__wv_is_hash?(hash_val)
    return 0
  hp = hash_val & -16
  d = __hash_probe_ptr(hp, key)
  if d < 0
    return 0
  ptr_load_u64(WHashMetaView.at(hp)$values ## i64, d << 3) ## i64

# Always-inlined 1st-probe hit path for WHash!
# Literal symbols (:a, :b, ...) constant-fold `__splitmix64` to a compile-time immediate!
fn w_hash_get(hash_val, key) (i64, i64) i64
  Tungsten.export!("w_hash_get")
  Tungsten.alwaysinline!
  if ((hash_val ## u64) & 0xFFFF_0000_0000_000F) == 5
    hi = (key ## u64) >> 48
    if hi == 0xFFFA || (hi == 0xFFF9 && (((key ## u64) >> 1) & 7) <= 5)
      hv = WHashMetaView.at(hash_val & -16)
      h = __splitmix64(key ## u64)
      slot = (h & ((hv$cap - 1) ## u64)) ## i64
      d = ((ptr_load_u32(hv$index ## i64, slot << 2) ## i64) << 32) >> 32
      if d >= 0 && (ptr_load_u64(hv$keys ## i64, d << 3) ## i64) == key
        return ptr_load_u64(hv$values ## i64, d << 3) ## i64
      if d == -1
        return 0
  __hash_get_slow(hash_val, key)

fn __hash_set_slow(hash_val, key, val) (i64, i64, i64) i64
  Tungsten.export!("__hash_set_slow")
  Tungsten.noinline!
  if !__wv_is_hash?(hash_val)
    return val
  hp = hash_val & -16
  hv = WHashMetaView.at(hp)
  if (hv$flags & 1) != 0
    w_raise_cstr_msg("FrozenError: cannot modify frozen Hash")
  if hv$iter_depth != 0
    w_raise_cstr_msg("RuntimeError: can't add a new key into hash during iteration")
  if (hv$gc_flags & 28) == 4
    ccall_nobox("w_gc_write_barrier_hash_slow", hp)
  hv$flags = hv$flags & 191
  if __wv_is_rope?(key)
    key = w_rope_flatten(key)
  if ((hv$used + 1) ## i64) * 4 >= (hv$cap ## i64) * 3
    ncap = ((hv$count + 1) ## i64) * 4 >= (hv$cap ## i64) * 3 ? ((hv$cap ## i64) * 2) : (hv$cap ## i64)
    __hash_rebuild(hp, ncap)
  mask = ((hv$cap - 1) ## u64)
  slot = (w_rt_hash_value_fast(key) & mask) ## i64
  idx_base = hv$index ## i64
  keys_base = hv$keys ## i64
  vals_base = hv$values ## i64
  first_tomb = -1
  while true
    d = ((ptr_load_u32(idx_base, slot << 2) ## i64) << 32) >> 32
    if d == -1
      ins_slot = first_tomb >= 0 ? first_tomb : slot
      nd = hv$used ## i64
      hv$used = (nd + 1) ## u32
      hv$count = hv$count + 1
      ptr_store_u64(keys_base, nd << 3, key ## u64)
      ptr_store_u64(vals_base, nd << 3, val ## u64)
      ptr_store_u32(idx_base, ins_slot << 2, nd ## u32)
      return val
    if d == -2
      if first_tomb < 0
        first_tomb = slot
    else
      if w_rt_hash_key_eq(ptr_load_u64(keys_base, d << 3) ## i64, key) != 0
        ptr_store_u64(vals_base, d << 3, val ## u64)
        return val
    slot = (((slot + 1) ## u64) & mask) ## i64
  val

# Always-inlined 1st-probe overwrite fast path for WHash!
fn w_hash_set(hash_val, key, val) (i64, i64, i64) i64
  Tungsten.export!("w_hash_set")
  Tungsten.alwaysinline!
  if ((hash_val ## u64) & 0xFFFF_0000_0000_000F) == 5
    hv = WHashMetaView.at(hash_val & -16)
    if (((hv$flags & 1) | hv$iter_depth) == 0) && ((hv$gc_flags & 28) != 4)
      hi = (key ## u64) >> 48
      if hi == 0xFFFA || (hi == 0xFFF9 && (((key ## u64) >> 1) & 7) <= 5)
        h = __splitmix64(key ## u64)
        slot = (h & ((hv$cap - 1) ## u64)) ## i64
        d = ((ptr_load_u32(hv$index ## i64, slot << 2) ## i64) << 32) >> 32
        if d >= 0 && (ptr_load_u64(hv$keys ## i64, d << 3) ## i64) == key
          ptr_store_u64(hv$values ## i64, d << 3, val ## u64)
          return val
  __hash_set_slow(hash_val, key, val)

fn w_hash_has_key(hash_val, key) (i64, i64) i64
  Tungsten.export!("w_hash_has_key")
  Tungsten.inline!
  if !__wv_is_hash?(hash_val)
    return 1
  __hash_probe_ptr(hash_val & -16, key) >= 0 ? 2 : 1

fn w_hash_delete(hash_val, key) (i64, i64) i64
  Tungsten.export!("w_hash_delete")
  if !__wv_is_hash?(hash_val)
    return 0
  hp = hash_val & -16
  hv = WHashMetaView.at(hp)
  if (hv$flags & 1) != 0
    w_raise_cstr_msg("FrozenError: cannot modify frozen Hash")
  if hv$count == 0
    return 0
  mask = ((hv$cap - 1) ## u64)
  slot = (w_rt_hash_value_fast(key) & mask) ## i64
  idx_base = hv$index ## i64
  keys_base = hv$keys ## i64
  vals_base = hv$values ## i64
  while true
    d = ((ptr_load_u32(idx_base, slot << 2) ## i64) << 32) >> 32
    if d == -1
      return 0
    if d >= 0 && w_rt_hash_key_eq(ptr_load_u64(keys_base, d << 3) ## i64, key) != 0
      old_v = ptr_load_u64(vals_base, d << 3) ## i64
      ptr_store_u64(keys_base, d << 3, 4) # W_MEMO_MISS tombstone
      ptr_store_u64(vals_base, d << 3, 0)
      ptr_store_u32(idx_base, slot << 2, (-2) ## u32)
      hv$count = hv$count - 1
      return old_v
    slot = (((slot + 1) ## u64) & mask) ## i64
  0

fn w_hash_keys(hash_val) (i64) i64
  Tungsten.export!("w_hash_keys")
  hv = WHashMetaView.at(hash_val & -16)
  cnt = hv$count ## i64
  out = w_array_new(65, cnt > 0 ? cnt : 4)
  am = WArrayMetaView.at(__wv_arr_ptr(out))
  slots = am$slots ## i64
  used = hv$used ## i64
  keys = hv$keys ## i64
  w = 0
  i = 0
  while i < used
    k = ptr_load_u64(keys, i << 3)
    if k != 4
      ptr_store_u64(slots, w << 3, k)
      w += 1
    i += 1
  am$size = w ## i32
  out

fn w_hash_values(hash_val) (i64) i64
  Tungsten.export!("w_hash_values")
  hv = WHashMetaView.at(hash_val & -16)
  cnt = hv$count ## i64
  out = w_array_new(65, cnt > 0 ? cnt : 4)
  am = WArrayMetaView.at(__wv_arr_ptr(out))
  slots = am$slots ## i64
  used = hv$used ## i64
  keys = hv$keys ## i64
  vals = hv$values ## i64
  w = 0
  i = 0
  while i < used
    if ptr_load_u64(keys, i << 3) != 4
      ptr_store_u64(slots, w << 3, ptr_load_u64(vals, i << 3))
      w += 1
    i += 1
  am$size = w ## i32
  out

fn __w_hash_match(subj, pat) (i64, i64) i64
  Tungsten.export!("__w_hash_match")
  if !__wv_is_hash?(subj) || !__wv_is_hash?(pat)
    return 1
  hp = pat & -16
  pv = WHashMetaView.at(hp)
  used = pv$used ## i64
  pkeys = pv$keys ## i64
  pvals = pv$values ## i64
  i = 0
  while i < used
    k = ptr_load_u64(pkeys, i << 3) ## i64
    if k != 4
      if w_hash_has_key(subj, k) != 2
        return 1
      if w_eq(w_hash_get(subj, k), ptr_load_u64(pvals, i << 3) ## i64) != 2
        return 1
    i += 1
  2

# ---- Keyword Arguments (WKwargs) ----

fn w_hash_mark_kwargs(h) (i64) i64
  Tungsten.export!("w_hash_mark_kwargs")
  Tungsten.alwaysinline!
  if __wv_is_hash?(h)
    hv = WHashMetaView.at(h & -16)
    hv$flags = hv$flags | 4
  h

fn w_hash_is_kwargs(v) (i64) i64
  Tungsten.export!("w_hash_is_kwargs")
  Tungsten.alwaysinline!
  if !__wv_is_hash?(v)
    return 1
  (WHashMetaView.at(v & -16)$flags & 4) != 0 ? 2 : 1

fn __kwargs_slots_ptr() i64
  Tungsten.alwaysinline!
  # Store 12 thread-local kwargs slots at offset 256..351 of WRtCoreTls (allocated 384 bytes)
  __rt_tls() + 256

fn __kwargs_pick_slot(hp, kw_sym) (i64, i64) u64
  if kw_sym == 0
    return 4 ## u64
  d = __hash_probe_ptr(hp, kw_sym)
  if d < 0
    return 4 ## u64
  ptr_load_u64(WHashMetaView.at(hp)$values ## i64, d << 3)

fn w_kwargs_remap12(kw_hash, n_kw, k0, k1, k2, k3, k4, k5, k6, k7, k8, k9, k10, k11) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_kwargs_remap12", "void")
  sp = __kwargs_slots_ptr()
  if !__wv_is_hash?(kw_hash)
    i = 0
    while i < n_kw && i < 12
      ptr_store_u64(sp, i << 3, 4)
      i += 1
    return 0
  hp = kw_hash & -16
  if n_kw > 0
    ptr_store_u64(sp, 0, __kwargs_pick_slot(hp, k0))
  if n_kw > 1
    ptr_store_u64(sp, 8, __kwargs_pick_slot(hp, k1))
  if n_kw > 2
    ptr_store_u64(sp, 16, __kwargs_pick_slot(hp, k2))
  if n_kw > 3
    ptr_store_u64(sp, 24, __kwargs_pick_slot(hp, k3))
  if n_kw > 4
    ptr_store_u64(sp, 32, __kwargs_pick_slot(hp, k4))
  if n_kw > 5
    ptr_store_u64(sp, 40, __kwargs_pick_slot(hp, k5))
  if n_kw > 6
    ptr_store_u64(sp, 48, __kwargs_pick_slot(hp, k6))
  if n_kw > 7
    ptr_store_u64(sp, 56, __kwargs_pick_slot(hp, k7))
  if n_kw > 8
    ptr_store_u64(sp, 64, __kwargs_pick_slot(hp, k8))
  if n_kw > 9
    ptr_store_u64(sp, 72, __kwargs_pick_slot(hp, k9))
  if n_kw > 10
    ptr_store_u64(sp, 80, __kwargs_pick_slot(hp, k10))
  if n_kw > 11
    ptr_store_u64(sp, 88, __kwargs_pick_slot(hp, k11))
  0

fn w_kwargs_slot_0() i64
  Tungsten.export!("w_kwargs_slot_0")
  Tungsten.alwaysinline!
  ptr_load_u64(__kwargs_slots_ptr(), 0) ## i64

fn w_kwargs_slot_1() i64
  Tungsten.export!("w_kwargs_slot_1")
  Tungsten.alwaysinline!
  ptr_load_u64(__kwargs_slots_ptr(), 8) ## i64

fn w_kwargs_slot_2() i64
  Tungsten.export!("w_kwargs_slot_2")
  Tungsten.alwaysinline!
  ptr_load_u64(__kwargs_slots_ptr(), 16) ## i64

fn w_kwargs_slot_3() i64
  Tungsten.export!("w_kwargs_slot_3")
  Tungsten.alwaysinline!
  ptr_load_u64(__kwargs_slots_ptr(), 24) ## i64

fn w_kwargs_slot_4() i64
  Tungsten.export!("w_kwargs_slot_4")
  Tungsten.alwaysinline!
  ptr_load_u64(__kwargs_slots_ptr(), 32) ## i64

fn w_kwargs_slot_5() i64
  Tungsten.export!("w_kwargs_slot_5")
  Tungsten.alwaysinline!
  ptr_load_u64(__kwargs_slots_ptr(), 40) ## i64

fn w_kwargs_slot_6() i64
  Tungsten.export!("w_kwargs_slot_6")
  Tungsten.alwaysinline!
  ptr_load_u64(__kwargs_slots_ptr(), 48) ## i64

fn w_kwargs_slot_7() i64
  Tungsten.export!("w_kwargs_slot_7")
  Tungsten.alwaysinline!
  ptr_load_u64(__kwargs_slots_ptr(), 56) ## i64

fn w_kwargs_slot_8() i64
  Tungsten.export!("w_kwargs_slot_8")
  Tungsten.alwaysinline!
  ptr_load_u64(__kwargs_slots_ptr(), 64) ## i64

fn w_kwargs_slot_9() i64
  Tungsten.export!("w_kwargs_slot_9")
  Tungsten.alwaysinline!
  ptr_load_u64(__kwargs_slots_ptr(), 72) ## i64

fn w_kwargs_slot_10() i64
  Tungsten.export!("w_kwargs_slot_10")
  Tungsten.alwaysinline!
  ptr_load_u64(__kwargs_slots_ptr(), 80) ## i64

fn w_kwargs_slot_11() i64
  Tungsten.export!("w_kwargs_slot_11")
  Tungsten.alwaysinline!
  ptr_load_u64(__kwargs_slots_ptr(), 88) ## i64
