# 512MB WStringSlab + wyhash64 WInternTable, register-only SSO-5 Int#to_s,
# fast Schubfach/exact f64#to_s, WRope with O(1) concat + prefix-only
# left-spine slice + iterative stack flatten, StringBuffer, and w_inspect.

# Keep the layout of @g_string_slab identical to WStringSlab in runtime.h.
# pthread_mutex_t varies by libc and architecture (48 bytes on glibc AArch64).
# A 40-byte slot lets pthread_mutex_init overwrite frozen and static_slots.
+ WStringSlabView
  - data (raw)
    u64   base
    u32   next_slot
    u32   page_hwm
    u8[64] lock
    i32   frozen
    u32   static_slots
    u8    is_static_ro
    u8    intern_built

+ WInternEntryView
  - data (raw)
    u64 hash
    u32 slab_idx
    u32 byte_len

# Matches runtime/runtime.h WRope (40 bytes), using the 4-byte alignment slot
# at offset 28 for `left_len` so prefix-only left-spine slicing costs 1 load!
+ WRopeView
  - data (raw)
    u8    rtype
    u8    flags
    u8    gc_flags
    u8[5] _pad
    u64   left
    u64   right
    u32   total_len
    u32   left_len
    u64   flat

+ WStrBufView
  - data (raw)
    u8    flags
    u8    gc_flags
    u8[6] _pad
    u64   data
    i64   size
    i64   cap

# ---- Fast Inline String Boxing & ASCII Helpers ----

fn w_string_lit_sso(payload, len) (u64, u64) i64
  Tungsten.alwaysinline!
  (0xFFF9_0000_0000_0000 | (len << 1) | (payload << 4)) ## i64

fn __box_sso_ptr(p, len) (i64, i64) i64
  Tungsten.alwaysinline!
  if len <= 0
    return 0xFFF9_0000_0000_0000
  pay = 0 ## u64
  if len == 1
    pay = raw_load_u8(p) ## u64
  elsif len == 2
    pay = raw_load_u16(p) ## u64
  elsif len == 3
    pay = (raw_load_u16(p) ## u64) | ((raw_load_u8(p, 2) ## u64) << 16)
  elsif len == 4
    pay = raw_load_u32(p) ## u64
  else
    pay = (raw_load_u32(p) ## u64) | ((raw_load_u8(p, 4) ## u64) << 32)
  (0xFFF9_0000_0000_0000 | ((len ## u64) << 1) | (pay << 4)) ## i64

fn __box_slab_str(idx, len) (u64, u64) i64
  Tungsten.alwaysinline!
  cl = len <= 63 ? len : 0
  (0xFFF9_0000_0000_000C | ((idx & 0xFFFFFF) << 4) | (cl << 28)) ## i64

fn __box_heap_str(ws_ptr) (i64) i64
  Tungsten.alwaysinline!
  (0xFFF9_0000_0000_000E | ((ws_ptr ## u64) & 0x0000_FFFF_FFFF_FFF0)) ## i64

fn w_rt_bytes_ascii_p(p, n) (i64, i64) i64
  Tungsten.export!("w_rt_bytes_ascii_p", "i32(ptr,i64)")
  Tungsten.inline!
  i = 0
  acc = 0 ## u64
  while i + 8 <= n
    acc |= raw_load_u64(p, i) ## u64
    i += 8
  if (acc & 0x8080_8080_8080_8080) != 0
    return 0
  tail = 0 ## u64
  while i < n
    tail |= raw_load_u8(p, i) ## u64
    i += 1
  (tail & 0x80) == 0 ? 1 : 0

# ---- 512MB WStringSlab + 64K-bit Absence Filter + WInternTable ----

fn __slab_mmap_anon_rw(bytes) (i64) i64
  Tungsten.cold!
  on macos
    return mmap(0, bytes, 3, 0x1002, -1, 0) ## i64
  on linux
    return mmap(0, bytes, 3, 0x22, -1, 0) ## i64
  0

fn __slab_mmap_anon_none(bytes) (i64) i64
  Tungsten.cold!
  on macos
    return mmap(0, bytes, 0, 0x1002, -1, 0) ## i64
  on linux
    return mmap(0, bytes, 0, 0x22, -1, 0) ## i64
  0

fn __slab_filter_add(filter_ptr, p, len) (i64, i64, i64) i64
  Tungsten.inline!
  if len < 6 || len > 61 || filter_ptr == 0
    return 0
  first = raw_load_u32(p) ## u64
  last = raw_load_u32(p, len - 4) ## u64
  mix = ((first | (last << 32)) ^ ((len ## u64) * 0x9E37_79B9_7F4A_7C15)) * 0xBF58_476D_1CE4_E5B9
  w_off = (((mix >> 52) & 4095) << 3) ## i64
  mask = ((1 ## u64) << ((mix >> 46) & 63)) | ((1 ## u64) << ((mix >> 40) & 63))
  ptr_store_u64(filter_ptr, w_off, ptr_load_u64(filter_ptr, w_off) | mask)
  0

fn __slab_filter_maybe?(filter_ptr, p, len) (i64, i64, i64) bool
  Tungsten.alwaysinline!
  if len < 6 || len > 61 || filter_ptr == 0
    return true
  first = raw_load_u32(p) ## u64
  last = raw_load_u32(p, len - 4) ## u64
  mix = ((first | (last << 32)) ^ ((len ## u64) * 0x9E37_79B9_7F4A_7C15)) * 0xBF58_476D_1CE4_E5B9
  w_off = (((mix >> 52) & 4095) << 3) ## i64
  mask = ((1 ## u64) << ((mix >> 46) & 63)) | ((1 ## u64) << ((mix >> 40) & 63))
  (ptr_load_u64(filter_ptr, w_off) & mask) == mask

fn __slab_ensure_hashes(st_addr) (i64) i64
  st = WRtCoreState.at(st_addr)
  sh = st$slab_hashes ## i64
  if sh != 0
    return sh
  sh = __slab_mmap_anon_rw(16777216 * 8)
  st$slab_hashes = sh ## u64
  if st$slab_filter_ptr == 0
    st$slab_filter_ptr = calloc(4096, 8) ## u64
  sh

fn w_slab_init() i64
  Tungsten.export!("w_slab_init", "void")
  Tungsten.cold!
  Tungsten.noinline!
  slab_addr = ccall_nobox("__rt_string_slab_addr")
  slab = WStringSlabView.at(slab_addr)
  st_addr = __rt_state()
  st = WRtCoreState.at(st_addr)
  __slab_ensure_hashes(st_addr)
  if st$intern_entries == 0
    st$intern_cap = 4096
    st$intern_entries = calloc(4096, 16) ## u64
    st$intern_count = 0
  if slab$base != 0
    return 0
  base = __slab_mmap_anon_none(536870912)
  mprotect(base, 65536, 3)
  slab$base = base ## u64
  slab$next_slot = 1
  slab$page_hwm = 65536
  slab$frozen = 0
  slab$static_slots = 0
  slab$is_static_ro = 0
  slab$intern_built = 1
  pthread_mutex_init(slab_addr + 16, 0)
  0

fn __intern_grow(st_addr, new_cap) (i64, u64) i64
  Tungsten.cold!
  Tungsten.noinline!
  st = WRtCoreState.at(st_addr)
  old_ent = st$intern_entries ## i64
  old_cap = st$intern_cap ## i64
  ncap = new_cap ## i64
  nent = calloc(ncap, 16) ## i64
  mask = ncap - 1
  i = 0
  while i < old_cap
    ev = WInternEntryView.at(old_ent + (i << 4))
    sidx = ev$slab_idx ## i64
    if sidx != 0
      h = ev$hash ## i64
      pos = h & mask
      while (WInternEntryView.at(nent + (pos << 4))$slab_idx ## i64) != 0
        pos = (pos + 1) & mask
      dst = WInternEntryView.at(nent + (pos << 4))
      dst$hash = h ## u64
      dst$slab_idx = sidx ## u32
      dst$byte_len = ev$byte_len
    i += 1
  if old_ent != 0
    free(old_ent)
  st$intern_entries = nent ## u64
  st$intern_cap = ncap ## u64
  0

fn w_slab_rebuild_intern() i64
  Tungsten.cold!
  Tungsten.noinline!
  slab_addr = ccall_nobox("__rt_string_slab_addr")
  slab = WStringSlabView.at(slab_addr)
  if slab$intern_built != 0
    return 0
  st_addr = __rt_state()
  st = WRtCoreState.at(st_addr)
  sh = __slab_ensure_hashes(st_addr)
  flt = st$slab_filter_ptr ## i64
  total = slab$static_slots ## i64
  if total <= 1
    slab$intern_built = 1
    return 0
  cap = 4096
  while cap * 7 <= total * 10
    cap <<= 1
  if st$intern_entries != 0
    free(st$intern_entries ## i64)
  ent = calloc(cap, 16) ## i64
  st$intern_entries = ent ## u64
  st$intern_cap = cap ## u64
  st$intern_count = 0 ## u64
  mask = cap - 1
  base = slab$base ## i64
  icnt = 0
  idx = 1
  while idx < total
    slot = base + (idx << 5)
    blen = raw_load_u8(slot, 1) ## i64
    p = slot + 2
    h = w_rt_hash_wyhash(p, blen) ## i64
    if h == 0
      h = 1
    ptr_store_u64(sh, idx << 3, h ## u64)
    __slab_filter_add(flt, p, blen)
    pos = h & mask
    while (WInternEntryView.at(ent + (pos << 4))$slab_idx ## i64) != 0
      pos = (pos + 1) & mask
    dst = WInternEntryView.at(ent + (pos << 4))
    dst$hash = h ## u64
    dst$slab_idx = idx ## u32
    dst$byte_len = blen ## u32
    icnt += 1
    slots_used = (blen + 3 + 31) >> 5
    if slots_used == 0
      slots_used = 1
    idx += slots_used
  st$intern_count = icnt ## u64
  slab$intern_built = 1
  0

fn w_slab_init_static(ro_base, slot_count) (i64, i64) i64
  Tungsten.export!("w_slab_init_static", "void(ptr,i32)")
  slab_addr = ccall_nobox("__rt_string_slab_addr")
  slab = WStringSlabView.at(slab_addr)
  if slab$base != 0
    return 0
  st_addr = __rt_state()
  __slab_ensure_hashes(st_addr)
  slab$base = ro_base ## u64
  slab$next_slot = slot_count ## u32
  slab$page_hwm = ((slot_count ## u32) << 5)
  slab$frozen = 1
  slab$static_slots = slot_count ## u32
  slab$is_static_ro = 1
  slab$intern_built = 0
  pthread_mutex_init(slab_addr + 16, 0)
  0

fn __slab_promote_writable() i64
  Tungsten.cold!
  Tungsten.noinline!
  slab_addr = ccall_nobox("__rt_string_slab_addr")
  slab = WStringSlabView.at(slab_addr)
  if slab$is_static_ro == 0
    return 0
  w_slab_rebuild_intern()
  ro = slab$base ## i64
  bytes = (slab$next_slot ## i64) << 5
  hwm = (bytes + 65535) & -65536
  if hwm < 65536
    hwm = 65536
  rw = __slab_mmap_anon_none(536870912)
  mprotect(rw, hwm, 3)
  if bytes > 0
    memcpy(rw, ro, bytes)
  slab$base = rw ## u64
  slab$page_hwm = hwm ## u32
  slab$is_static_ro = 0
  0

fn w_slab_freeze() i64
  Tungsten.export!("w_slab_freeze", "void")
  WStringSlabView.at(ccall_nobox("__rt_string_slab_addr"))$frozen = 1
  0

fn w_slab_freeze_safe() i64
  Tungsten.export!("w_slab_freeze_safe")
  WStringSlabView.at(ccall_nobox("__rt_string_slab_addr"))$frozen = 1
  0

fn w_slab_is_frozen() i64
  Tungsten.export!("w_slab_is_frozen")
  WStringSlabView.at(ccall_nobox("__rt_string_slab_addr"))$frozen != 0 ? 1 : 0

fn w_rt_slab_read(idx, len_out) (i64, i64) i64
  Tungsten.export!("w_rt_slab_read", "ptr(i32,ptr)")
  base = WStringSlabView.at(ccall_nobox("__rt_string_slab_addr"))$base ## i64
  slot = base + (idx << 5)
  if len_out != 0
    ptr_store_u64(len_out, raw_load_u8(slot, 1) ## u64)
  slot + 2

# ---- Parked Mode-7 Heap String Allocator (Zero-Malloc Dynamic Temp Strings!) ----

fn __alloc_heap_str_small(p, len, ascii) (i64, i64, i64) i64
  Tungsten.inline!
  tls = WRtCoreTls.at(__rt_tls())
  ws = tls$str_park0 ## i64
  ch = 1 ## u8
  alloc_bytes = 80
  if ws != 0
    tls$str_park0 = tls$str_park1
    tls$str_park1 = 0
  else
    alloc_bytes = 17 + len
    ch = 0 ## u8
    __rt_allocprof(0, alloc_bytes)
    ws = malloc(alloc_bytes) ## i64
  mv = WStringMetaView.at(ws)
  mv$cached_hash = 0
  mv$len_flags = ((len ## u32) & (0x7FFF_FFFF ## u32)) | (ascii != 0 ? (0x8000_0000 ## u32) : (0 ## u32))
  mv$hash_ready = 0
  mv$gc_flags = 0
  mv$cap_hint = ch
  if len < 8
    raw_store_u32(ws + 16, raw_load_u32(p))
    raw_store_u32(ws + 16 + len - 4, raw_load_u32(p, len - 4))
  elsif len <= 16
    raw_store_u64(ws + 16, raw_load_u64(p) ## u64)
    raw_store_u64(ws + 16 + len - 8, raw_load_u64(p, len - 8) ## u64)
  else
    memcpy(ws + 16, p, len)
  raw_store_u8(ws + 16, len, 0)
  __rt_gc_notify(6, ws, alloc_bytes)
  __box_heap_str(ws)

fn __alloc_heap_str_large(p, len, ascii) (i64, i64, i64) i64
  Tungsten.noinline!
  __rt_allocprof(0, 17 + len)
  ws = malloc(17 + len) ## i64
  mv = WStringMetaView.at(ws)
  mv$cached_hash = 0
  mv$len_flags = ((len ## u32) & (0x7FFF_FFFF ## u32)) | (ascii != 0 ? (0x8000_0000 ## u32) : (0 ## u32))
  mv$hash_ready = 0
  mv$gc_flags = 0
  mv$cap_hint = 0
  if len > 0
    memcpy(ws + 16, p, len)
  raw_store_u8(ws + 16, len, 0)
  __rt_gc_notify(6, ws, 17 + len)
  __box_heap_str(ws)

fn __str_release_temp(v) (i64) i64
  Tungsten.alwaysinline!
  if ((v ## u64) & 0xFFFF_0000_0000_000F) == 0xFFF9_0000_0000_000E
    ws = v & 0x0000_FFFF_FFFF_FFF0
    mv = WStringMetaView.at(ws)
    if mv$gc_flags == 0
      if mv$cap_hint == 2
        return 0
      if mv$cap_hint == 1
        tls = WRtCoreTls.at(__rt_tls())
        if tls$str_park0 == 0
          mv$cap_hint = 2
          tls$str_park0 = ws ## u64
          return 0
        if tls$str_park1 == 0
          mv$cap_hint = 2
          tls$str_park1 = ws ## u64
          return 0
      free(ws)
  0

# Lookup [p, len] (6..253 bytes) in slab intern table; returns slab index or 0.
fn __slab_lookup_intern(slab_addr, st_addr, p, len, hash_out) (i64, i64, i64, i64, i64) u32
  slab = WStringSlabView.at(slab_addr)
  if slab$intern_built == 0
    pthread_mutex_lock(slab_addr + 16)
    w_slab_rebuild_intern()
    pthread_mutex_unlock(slab_addr + 16)
  st = WRtCoreState.at(st_addr)
  ent = st$intern_entries ## i64
  if ent == 0
    ptr_store_u64(hash_out, 0 ## u64)
    return 0 ## u32
  h = w_rt_hash_wyhash(p, len) ## i64
  if h == 0
    h = 1
  ptr_store_u64(hash_out, h ## u64)
  mask = (st$intern_cap ## i64) - 1
  base = slab$base ## i64
  pos = h & mask
  while true
    ev = WInternEntryView.at(ent + (pos << 4))
    sidx = ev$slab_idx ## i64
    if sidx == 0
      return 0 ## u32
    if (ev$hash ## i64) == h && (ev$byte_len ## i64) == len
      slot_data = base + (sidx << 5) + 2
      if memcmp(slot_data, p, len) == 0
        return sidx ## u32
    pos = (pos + 1) & mask
  0 ## u32

fn __slab_intern_insert(p, len, ascii, force_slab) (i64, i64, i64, i64) i64
  Tungsten.noinline!
  __addr_h_tmp = stack_alloc(8)
  slab_addr = ccall_nobox("__rt_string_slab_addr")
  slab = WStringSlabView.at(slab_addr)
  if slab$base == 0
    w_slab_init()
  st_addr = __rt_state()
  st = WRtCoreState.at(st_addr)
  if slab$frozen != 0 && force_slab == 0
    if slab$intern_built != 0 && !__slab_filter_maybe?(st$slab_filter_ptr ## i64, p, len)
      return len <= 61 ? __alloc_heap_str_small(p, len, ascii) : __alloc_heap_str_large(p, len, ascii)
    ptr_store_u64(__addr_h_tmp, 0 ## u64)
    found = __slab_lookup_intern(slab_addr, st_addr, p, len, __addr_h_tmp) ## i64
    if found != 0
      return __box_slab_str(found ## u64, len ## u64)
    return len <= 61 ? __alloc_heap_str_small(p, len, ascii) : __alloc_heap_str_large(p, len, ascii)

  pthread_mutex_lock(slab_addr + 16)
  if slab$intern_built == 0
    w_slab_rebuild_intern()
  h = w_rt_hash_wyhash(p, len) ## i64
  if h == 0
    h = 1
  icnt = st$intern_count ## i64
  icap = st$intern_cap ## i64
  if (icnt + 1) * 10 >= icap * 7
    __intern_grow(st_addr, (icap == 0 ? 4096 : icap * 2) ## u64)
    icap = st$intern_cap ## i64
  ent = st$intern_entries ## i64
  mask = icap - 1
  base = slab$base ## i64
  pos = h & mask
  while true
    ev = WInternEntryView.at(ent + (pos << 4))
    sidx = ev$slab_idx ## i64
    if sidx == 0
      break
    if (ev$hash ## i64) == h && (ev$byte_len ## i64) == len
      if memcmp(base + (sidx << 5) + 2, p, len) == 0
        pthread_mutex_unlock(slab_addr + 16)
        return __box_slab_str(sidx ## u64, len ## u64)
    pos = (pos + 1) & mask

  if slab$is_static_ro != 0
    __slab_promote_writable()
    base = slab$base ## i64
  slots_needed = (len + 3 + 31) >> 5
  if slots_needed == 0
    slots_needed = 1
  idx = slab$next_slot ## i64
  end_byte = (idx + slots_needed) << 5
  if end_byte > 536870912
    pthread_mutex_unlock(slab_addr + 16)
    return __alloc_heap_str_large(p, len, ascii)
  hwm = slab$page_hwm ## i64
  if end_byte > hwm
    nhwm = (end_byte + 65535) & -65536
    mprotect(base + hwm, nhwm - hwm, 3)
    slab$page_hwm = nhwm ## u32
  slab$next_slot = (idx + slots_needed) ## u32
  slot = base + (idx << 5)
  asc = ascii >= 0 ? ascii : w_rt_bytes_ascii_p(p, len)
  sflags = (slots_needed == 2 ? 3 : 1) | (asc != 0 ? 8 : 0)
  raw_store_u8(slot, sflags)
  raw_store_u8(slot, 1, len)
  memcpy(slot + 2, p, len)
  raw_store_u8(slot, 2 + len, 0)
  sh = __slab_ensure_hashes(st_addr)
  ptr_store_u64(sh, idx << 3, h ## u64)
  __slab_filter_add(st$slab_filter_ptr ## i64, p, len)
  dst = WInternEntryView.at(ent + (pos << 4))
  dst$hash = h ## u64
  dst$slab_idx = idx ## u32
  dst$byte_len = len ## u32
  st$intern_count = (icnt + 1) ## u64
  pthread_mutex_unlock(slab_addr + 16)
  __box_slab_str(idx ## u64, len ## u64)

fn w_rt_string_n_known_ascii(p, len, ascii) (i64, i64, i64) i64
  Tungsten.export!("w_rt_string_n_known_ascii", "i64(ptr,i64,i32)")
  Tungsten.inline!
  if len <= 5
    return __box_sso_ptr(p, len)
  if len <= 61
    slab_addr = __rt_string_slab_addr()
    slab = WStringSlabView.at(slab_addr)
    if slab$frozen != 0 && slab$intern_built != 0
      st = WRtCoreState.at(__rt_state())
      if !__slab_filter_maybe?(st$slab_filter_ptr ## i64, p, len)
        return __alloc_heap_str_small(p, len, ascii)
    return __slab_intern_insert(p, len, ascii, 0)
  __alloc_heap_str_large(p, len, ascii)

fn w_rt_string_n(p, len) (i64, i64) i64
  Tungsten.export!("w_rt_string_n", "i64(ptr,i64)")
  Tungsten.inline!
  if len <= 5
    return __box_sso_ptr(p, len)
  w_rt_string_n_known_ascii(p, len, w_rt_bytes_ascii_p(p, len))

fn w_string(cstr) (i64) i64
  Tungsten.export!("w_string", "i64(ptr)")
  if cstr == 0
    return 0xFFF9_0000_0000_0000
  len = strlen(cstr)
  w_rt_string_n(cstr, len)

fn w_rt_string_take(owned_buf, len) (i64, i64) i64
  Tungsten.export!("w_rt_string_take", "i64(ptr,i64)")
  res = w_rt_string_n(owned_buf, len)
  free(owned_buf)
  res

fn w_rt_string_n_cstr_6(u64_chars) (u64) i64
  Tungsten.noinline!
  __addr_tmp = stack_alloc(8)
  tmp = u64_chars
  ptr_store_u64(__addr_tmp, tmp ## u64)
  w_rt_string_n_known_ascii(__addr_tmp, 6, 1)

fn w_rt_string_from_u64x2(w0, w1, len) (u64, u64, i64) i64
  Tungsten.noinline!
  buf = malloc(24) ## i64
  ptr_store_u64(buf, w0)
  ptr_store_u64(buf, 8, w1)
  raw_store_u8(buf, len, 0)
  r = w_rt_string_n_known_ascii(buf, len, 1)
  free(buf)
  r

fn w_symbol(cstr) (i64) i64
  Tungsten.export!("w_symbol", "i64(ptr)")
  if cstr == 0
    return 0xFFF9_0000_0000_0001
  len = strlen(cstr)
  if len <= 5
    return __box_sso_ptr(cstr, len) | 1
  if len <= 253
    s = __slab_intern_insert(cstr, len, w_rt_bytes_ascii_p(cstr, len), 1)
    # Canonical slab symbol clears cached length bits 28..33 for raw WIRE/AST compares
    if (((s ## u64) >> 1) & 7) == 6
      return (((s ## u64) & 0xFFFF_FFFC_0FFF_FFFF) | 1) ## i64
    return s | 1
  w_rt_string_n(cstr, len) | 1

fn w_str_to_sym(v) (i64) i64
  Tungsten.export!("w_str_to_sym")
  if __wv_is_rope?(v)
    v = w_rope_flatten(v)
  if __wv_is_symbol?(v)
    return v
  if !__wv_is_string?(v)
    return 0xFFF9_0000_0000_0001
  mode = ((v ## u64) >> 1) & 7
  if mode <= 5
    return v | 1
  if mode == 6
    return (((v ## u64) & 0xFFFF_FFFC_0FFF_FFFF) | 1) ## i64
  ws = v & 0x0000_FFFF_FFFF_FFF0
  mv = WStringMetaView.at(ws)
  len = (mv$len_flags & 0x7FFF_FFFF) ## i64
  if len <= 253
    asc = (mv$len_flags >> 31) ## i64
    s = __slab_intern_insert(ws + 16, len, asc, 1)
    if (((s ## u64) >> 1) & 7) == 6
      return (((s ## u64) & 0xFFFF_FFFC_0FFF_FFFF) | 1) ## i64
    return s | 1
  v | 1

fn w_symbol_name(sym) (i64) i64
  Tungsten.export!("w_symbol_name")
  Tungsten.alwaysinline!
  sym & -2

fn w_string_from_bits(bits_v) (i64) i64
  Tungsten.export!("w_string_from_bits")
  bits = w_to_i64(bits_v)
  if ((bits ## u64) & 0xFFFF_0000_0000_0000) != 0xFFF9_0000_0000_0000 || (bits & 1) != 0
    w_raise_cstr_msg("w_string_from_bits expects String WValue bits")
  bits

# ---- String Data Extraction & Length ----

fn __str_ptr_len_fast(v, mode, sso_scratch_ptr, ptr_out) (i64, u64, i64, i64) i64
  Tungsten.alwaysinline!
  if mode <= 5
    ptr_store_u64(sso_scratch_ptr, (v ## u64) >> 4)
    ptr_store_u64(ptr_out, sso_scratch_ptr ## u64)
    return mode ## i64
  if mode == 6
    idx = (((v ## u64) >> 4) & 0xFFFFFF) ## i64
    base = WStringSlabView.at(__rt_string_slab_addr())$base ## i64
    slot = base + (idx << 5)
    ptr_store_u64(ptr_out, (slot + 2) ## u64)
    cl = (((v ## u64) >> 28) & 63) ## i64
    return cl != 0 ? cl : (raw_load_u8(slot, 1) ## i64)
  ws = v & 0x0000_FFFF_FFFF_FFF0
  ptr_store_u64(ptr_out, (ws + 16) ## u64)
  (WStringMetaView.at(ws)$len_flags & 0x7FFF_FFFF) ## i64

fn __str_bytes_view(v_in, buf16) (i64, i64) i64
  Tungsten.alwaysinline!
  v = __wv_is_rope?(v_in) ? w_rope_flatten(v_in) : v_in
  __str_ptr_len_fast(v, ((v ## u64) >> 1) & 7, buf16 + 8, buf16)

fn w_str_data(v, inline_buf, out_ptr, out_len) (i64, i64, i64, i64) i64
  Tungsten.export!("w_str_data", "void(i64,ptr,ptr,ptr)")
  Tungsten.inline!
  __addr_p = stack_alloc(8)
  if __wv_is_rope?(v)
    v = w_rope_flatten(v)
  mode = ((v ## u64) >> 1) & 7
  if mode <= 5
    pay = (v ## u64) >> 4
    i = 0 ## u64
    while i < mode
      raw_store_u8(inline_buf, i ## i64, ((pay >> (i << 3)) & 0xFF) ## i64)
      i += 1
    raw_store_u8(inline_buf, mode ## i64, 0)
    ptr_store_u64(out_ptr, inline_buf ## u64)
    ptr_store_u64(out_len, mode)
    return 0
  p = 0
  ptr_store_u64(__addr_p, p ## u64)
  len = __str_ptr_len_fast(v, mode, inline_buf, __addr_p)
  p = ptr_load_u64(__addr_p) ## i64
  ptr_store_u64(out_ptr, p ## u64)
  ptr_store_u64(out_len, len ## u64)
  0

fn w_string_byte_length(v) (i64) i64
  Tungsten.export!("w_string_byte_length")
  Tungsten.alwaysinline!
  if __wv_is_stringy?(v)
    mode = ((v ## u64) >> 1) & 7
    if mode <= 5
      return mode ## i64
    if mode == 6
      cl = (((v ## u64) >> 28) & 63) ## i64
      if cl != 0
        return cl
      base = WStringSlabView.at(__rt_string_slab_addr())$base ## i64
      return raw_load_u8(base + (((((v ## u64) >> 4) & 0xFFFFFF) ## i64) << 5), 1) ## i64
    ws = v & 0x0000_FFFF_FFFF_FFF0
    return (WStringMetaView.at(ws)$len_flags & 0x7FFF_FFFF) ## i64
  if __wv_is_rope?(v)
    return WRopeView.at(v & -16)$total_len ## i64
  0

# Decimal observers for unboxed machine integers. Unsigned magnitude
# handles INT64_MIN. Exponents are bounded by 19, so 10^k fits a u64.
fn __decimal_scale(k) (i64) u64
  Tungsten.alwaysinline!
  # Pack 10^0 through 10^3 into four 16-bit lanes. The low two
  # bits of k select a lane and the remaining bits select a power
  # of 10000. Keep the two smallest factors on the short path.
  lanes = (0x03e8_0064_000a_0001 ## u64) >> ((k & 3) << 4)
  small = (lanes & 65535) ## u64
  if k < 8
    return small * (1 + ((k >> 2) * 9999))
  if k >= 16
    return small * 10000000000000000
  small * (k < 12 ? 100000000 : 1000000000000)

fn w_decimal_width_i64(n) (i64) i64
  Tungsten.export!("w_decimal_width_i64")
  magnitude = n < 0 ? (0 ## u64) - (n ## u64) : (n ## u64)
  # For short values the comparisons are independent. Keep the
  # bit-length estimate below for wider integers.
  if magnitude < 10000000
    digits = 1 + ((magnitude >= 10) ? 1 : 0) + ((magnitude >= 100) ? 1 : 0) + ((magnitude >= 1000) ? 1 : 0)
    digits += ((magnitude >= 10000) ? 1 : 0) + ((magnitude >= 100000) ? 1 : 0) + ((magnitude >= 1000000) ? 1 : 0)
    return n < 0 ? digits + 1 : digits
  # floor(bits * log10(2)) for all 1..64. The actual length is
  # either k or k+1. Treat zero as a one-bit value for this estimate.
  bits = 64 - (__w_bit_ctlz_u64(magnitude | 1) ## i64)
  k = (bits * 1233) >> 12
  digits = (magnitude | 1) < __decimal_scale(k) ? k : k + 1
  n < 0 ? digits + 1 : digits

fn w_decimal_byte_i64(n, width, index) (i64 i64 i64) i64
  Tungsten.export!("w_decimal_byte_i64")
  i = index < 0 ? index + width : index
  if (i ## u64) >= (width ## u64)
    return 0
  if n < 0 && i == 0
    return __wv_box_int(45)
  magnitude = n < 0 ? (0 ## u64) - (n ## u64) : (n ## u64)
  q = magnitude / __decimal_scale(width - 1 - i)
  # A leading minus was handled above. At byte zero q is a digit.
  if i == 0
    return __wv_box_int(48 + (q ## i64))
  __wv_box_int(48 + ((q % 10) ## i64))

# ---- Register-Only SSO-5 Int#to_s (0..99_999 & -9_999..-1) + 2-Digit Table i64 ----

fn __int_to_s_large(n) (i64) i64
  Tungsten.noinline!
  # Fast division-free 6-digit path (100_000..999_999): direct write into fresh 24B WString
  if n >= 100000 && n < 1000000
    u = n ## u64
    hi2 = (u * 429497) >> 32      # u / 10000 (10..99)
    rem4 = u - hi2 * 10000
    mid2 = (rem4 * 42949673) >> 32 # rem4 / 100 (0..99)
    lo2 = rem4 - mid2 * 100
    d0 = (hi2 * 103) >> 10
    d1 = hi2 - d0 * 10
    d2 = (mid2 * 103) >> 10
    d3 = mid2 - d2 * 10
    d4 = (lo2 * 103) >> 10
    d5 = lo2 - d4 * 10
    pay = (d0 + 48) | ((d1 + 48) << 8) | ((d2 + 48) << 16) | ((d3 + 48) << 24) | ((d4 + 48) << 32) | ((d5 + 48) << 40)
    tls = WRtCoreTls.at(__rt_tls())
    ws = tls$str_park0 ## i64
    ch = 1 ## u8
    alloc_bytes = 80
    if ws != 0
      tls$str_park0 = tls$str_park1
      tls$str_park1 = 0
    else
      alloc_bytes = 24
      ch = 0 ## u8
      __rt_allocprof(0, 24)
      ws = malloc(24) ## i64
    mv = WStringMetaView.at(ws)
    mv$cached_hash = 0
    mv$len_flags = 0x8000_0006 ## u32
    mv$hash_ready = 0
    mv$gc_flags = 0
    mv$cap_hint = ch
    raw_store_u64(ws + 16, pay)
    __rt_gc_notify(6, ws, alloc_bytes)
    return __box_heap_str(ws)
  buf = stack_alloc(32)
  neg = n < 0
  u = (neg ? (0 ## u64) - (n ## u64) : (n ## u64))
  pos = 31
  raw_store_u8(buf, pos, 0)
  while u >= 100
    q = (u / 100)
    r = (u - q * 100)
    q10 = (r * 103) >> 10
    r10 = r - q10 * 10
    pos -= 2
    raw_store_u8(buf, pos, (q10 + 48) ## i64)
    raw_store_u8(buf, pos + 1, (r10 + 48) ## i64)
    u = q
  if u >= 10
    q10 = (u * 103) >> 10
    r10 = u - q10 * 10
    pos -= 2
    raw_store_u8(buf, pos, (q10 + 48) ## i64)
    raw_store_u8(buf, pos + 1, (r10 + 48) ## i64)
  else
    pos -= 1
    raw_store_u8(buf, pos, (u + 48) ## i64)
  if neg
    pos -= 1
    raw_store_u8(buf, pos, 45)
  len = 31 - pos
  len <= 5 ? __box_sso_ptr(buf + pos, len) : __alloc_heap_str_small(buf + pos, len, 1)

# Zero stack writes, zero heap allocations, pure register reciprocal-multiply!
fn w_int_to_s_fast(n) (i64) i64
  Tungsten.export!("w_int_to_s_fast")
  Tungsten.alwaysinline!
  if (n ## u64) < 100000
    u = n ## u64
    if u < 10
      return (0xFFF9_0000_0000_0002 | ((u + 48) << 4)) ## i64
    if u < 100
      q = (u * 103) >> 10
      r = u - q * 10
      pay = (q + 48) | ((r + 48) << 8)
      return (0xFFF9_0000_0000_0004 | (pay << 4)) ## i64
    if u < 1000
      hi = (u * 42949673) >> 32
      lo = u - hi * 100
      q = (lo * 103) >> 10
      r = lo - q * 10
      pay = (hi + 48) | ((q + 48) << 8) | ((r + 48) << 16)
      return (0xFFF9_0000_0000_0006 | (pay << 4)) ## i64
    if u < 10000
      hi = (u * 42949673) >> 32
      lo = u - hi * 100
      q1 = (hi * 103) >> 10
      r1 = hi - q1 * 10
      q0 = (lo * 103) >> 10
      r0 = lo - q0 * 10
      pay = (q1 + 48) | ((r1 + 48) << 8) | ((q0 + 48) << 16) | ((r0 + 48) << 24)
      return (0xFFF9_0000_0000_0008 | (pay << 4)) ## i64
    top = (u * 429497) >> 32
    rem = u - top * 10000
    hi = (rem * 42949673) >> 32
    lo = rem - hi * 100
    q1 = (hi * 103) >> 10
    r1 = hi - q1 * 10
    q0 = (lo * 103) >> 10
    r0 = lo - q0 * 10
    pay = (top + 48) | ((q1 + 48) << 8) | ((r1 + 48) << 16) | ((q0 + 48) << 24) | ((r0 + 48) << 32)
    return (0xFFF9_0000_0000_000A | (pay << 4)) ## i64
  if n < 0 && n > -10000
    u = (0 - n) ## u64
    if u < 10
      pay = 45 | ((u + 48) << 8)
      return (0xFFF9_0000_0000_0004 | (pay << 4)) ## i64
    if u < 100
      q = (u * 103) >> 10
      r = u - q * 10
      pay = 45 | ((q + 48) << 8) | ((r + 48) << 16)
      return (0xFFF9_0000_0000_0006 | (pay << 4)) ## i64
    if u < 1000
      hi = (u * 42949673) >> 32
      lo = u - hi * 100
      q = (lo * 103) >> 10
      r = lo - q * 10
      pay = 45 | ((hi + 48) << 8) | ((q + 48) << 16) | ((r + 48) << 24)
      return (0xFFF9_0000_0000_0008 | (pay << 4)) ## i64
    hi = (u * 42949673) >> 32
    lo = u - hi * 100
    q1 = (hi * 103) >> 10
    r1 = hi - q1 * 10
    q0 = (lo * 103) >> 10
    r0 = lo - q0 * 10
    pay = 45 | ((q1 + 48) << 8) | ((r1 + 48) << 16) | ((q0 + 48) << 24) | ((r0 + 48) << 32)
    return (0xFFF9_0000_0000_000A | (pay << 4)) ## i64
  __int_to_s_large(n)

fn w_int_to_str_boxed(v) (i64) i64
  Tungsten.export!("w_int_to_str_boxed")
  Tungsten.alwaysinline!
  if __wv_is_int?(v)
    return w_int_to_s_fast(__wv_as_int(v))
  w_bigint_to_s_extern(v)

fn w_int_to_s(r) (i64) i64
  Tungsten.export!("w_int_to_s")
  Tungsten.alwaysinline!
  if __wv_is_int?(r)
    return w_int_to_s_fast(__wv_as_int(r))
  if __wv_is_bigint?(r)
    return w_bigint_to_s_extern(r)
  s = w_to_s(r)
  if ((s ## u64) & 0xFFFF_0000_0000_000F) == 0xFFF9_0000_0000_000E
    ws = s & 0x0000_FFFF_FFFF_FFF0
    mv = WStringMetaView.at(ws)
    return w_rt_string_n_known_ascii(ws + 16, (mv$len_flags & 0x7FFF_FFFF) ## i64, (mv$len_flags >> 31) ## i64)
  s

# ---- Fast Shortest Round-Trip f64#to_s (Unboxed f64 + u64 Arithmetic) ----

fn __fmt_f64_digits(buf, neg, sig, ndig, dec_exp) (i64, bool, u64, i64, i64) i64
  # Trim trailing zeros from sig
  while ndig > 1 && (sig % 10) == 0
    sig /= 10
    ndig -= 1
  # Extract ASCII digits into tmp[0..ndig-1]
  tmp = buf + 32
  k = ndig - 1
  s = sig
  while k >= 0
    q = s / 10
    raw_store_u8(tmp, k, ((s - q * 10) + 48) ## i64)
    s = q
    k -= 1
  pos = 0
  if neg
    raw_store_u8(buf, 0, 45)
    pos = 1
  # Match %.17g style: fixed point when -4 <= dec_exp < 17, else scientific
  if dec_exp >= -4 && dec_exp < 17
    pt = dec_exp + 1
    if pt <= 0
      raw_store_u8(buf, pos, 48)
      raw_store_u8(buf, pos + 1, 46)
      pos += 2
      z = 0
      while z < -pt
        raw_store_u8(buf, pos, 48)
        pos += 1
        z += 1
      memcpy(buf + pos, tmp, ndig)
      pos += ndig
    elsif pt >= ndig
      memcpy(buf + pos, tmp, ndig)
      pos += ndig
      while ndig < pt
        raw_store_u8(buf, pos, 48)
        pos += 1
        ndig += 1
    else
      memcpy(buf + pos, tmp, pt)
      pos += pt
      raw_store_u8(buf, pos, 46)
      pos += 1
      memcpy(buf + pos, tmp + pt, ndig - pt)
      pos += ndig - pt
  else
    raw_store_u8(buf, pos, raw_load_u8(tmp))
    pos += 1
    if ndig > 1
      raw_store_u8(buf, pos, 46)
      pos += 1
      memcpy(buf + pos, tmp + 1, ndig - 1)
      pos += ndig - 1
    raw_store_u8(buf, pos, 101) # 'e'
    pos += 1
    e = dec_exp
    if e < 0
      raw_store_u8(buf, pos, 45)
      e = -e
    else
      raw_store_u8(buf, pos, 43)
    pos += 1
    if e >= 100
      d2 = e / 100
      rem = e - d2 * 100
      raw_store_u8(buf, pos, d2 + 48)
      raw_store_u8(buf, pos + 1, (rem / 10) + 48)
      raw_store_u8(buf, pos + 2, (rem % 10) + 48)
      pos += 3
    else
      raw_store_u8(buf, pos, (e / 10) + 48)
      raw_store_u8(buf, pos + 1, (e % 10) + 48)
      pos += 2
  raw_store_u8(buf, pos, 0)
  pos

# ---- Shortest round-trip decimal digits: Ryu (Ulf Adams, PLDI 2018) ----
#
# __f64_shortest(bits, eptr) takes the bits of a positive finite non-zero double
# and returns the significand of the shortest decimal that reads back as that
# double, storing its power of ten at eptr (value = sig * 10^e). Among equally
# short candidates it takes the one nearest the exact binary value, ties to
# even: the digits of ECMAScript Number::toString, Python repr and Java 19+.
# Exact for every finite double, subnormals included; u64 arithmetic only.
#
# Tables (built once per process, __dtoa_tables): entry i < 342 at tab + 16i is
# floor(2^(bitlen(5^i) + 124) / 5^i) + 1, entry i < 326 at tab + 16(342 + i) is
# 5^i to its top 125 bits; each as (low u64, high u64).

# Limb idx of a little-endian number in 32-bit limbs (one per u64 slot), 0 outside [0, n).
fn __dtoa_limb(lp, n, idx) (i64, i64, i64) u64
  Tungsten.alwaysinline!
  if idx < 0 || idx >= n
    return 0 ## u64
  raw_load_u64(lp + (idx << 3)) ## u64

# floor(V / 2^s) mod 2^64 for the limb number V; a negative s shifts left.
fn __dtoa_window64(lp, n, s) (i64, i64, i64) u64
  q = (s >= 0 ? s / 32 : 0 - ((31 - s) / 32)) ## i64
  r = (s - q * 32) ## i64
  lo = (__dtoa_limb(lp, n, q) | (__dtoa_limb(lp, n, q + 1) << 32)) ## u64
  if r == 0
    return lo
  (lo >> r) | (__dtoa_limb(lp, n, q + 2) << (64 - r))

fn __dtoa_fill_tables(tab) (i64) i64
  Tungsten.cold!
  lp = calloc(40, 8) ## i64
  # 5^i by repeated multiplication
  raw_store_u64(lp, 1 ## u64)
  n = 1 ## i64
  i = 0 ## i64
  while i < 326
    if i > 0
      carry = 0 ## u64
      k = 0 ## i64
      while k < n
        v = ((raw_load_u64(lp + (k << 3)) ## u64) * 5 + carry) ## u64
        raw_store_u64(lp + (k << 3), v & 0xFFFF_FFFF)
        carry = v >> 32
        k += 1
      if carry != 0
        raw_store_u64(lp + (n << 3), carry)
        n += 1
    top = raw_load_u64(lp + ((n - 1) << 3)) ## u64
    bl = ((n - 1) * 32) ## i64
    while top != 0
      bl += 1
      top = top >> 1
    ent = tab + ((342 + i) << 4)
    raw_store_u64(ent, __dtoa_window64(lp, n, bl - 125))
    raw_store_u64(ent + 8, __dtoa_window64(lp, n, bl - 61))
    i += 1
  # floor(2^1024 / 5^i) by repeated division, then the top bits that 2^j / 5^i keeps
  k = 0
  while k < 40
    raw_store_u64(lp + (k << 3), 0 ## u64)
    k += 1
  raw_store_u64(lp + (32 << 3), 1 ## u64)
  n = 33
  i = 0
  while i < 342
    if i > 0
      rem = 0 ## u64
      k = n - 1
      while k >= 0
        cur = ((rem << 32) | (raw_load_u64(lp + (k << 3)) ## u64)) ## u64
        qd = cur / 5
        raw_store_u64(lp + (k << 3), qd)
        rem = cur - qd * 5
        k -= 1
    # j = bitlen(5^i) - 1 + 125; bitlen(5^i) = ((i * 1217359) >> 19) + 1
    s = (1024 - (((i * 1217359) >> 19) + 125)) ## i64
    lo = (__dtoa_window64(lp, n, s) + 1) ## u64
    hi = __dtoa_window64(lp, n, s + 64)
    if lo == 0
      hi += 1
    ent = tab + (i << 4)
    raw_store_u64(ent, lo)
    raw_store_u64(ent + 8, hi)
    i += 1
  free(lp)
  tab

fn __dtoa_tables_init_slow() i64
  Tungsten.cold!
  Tungsten.noinline!
  tab = calloc(668, 16) ## i64
  __dtoa_fill_tables(tab)
  # WRtCoreState.dtoa_tables is field 48 (offset 384)
  slot = __rt_state() + 384
  if raw_atomic_cas_u64(slot, 0 ## u64, tab ## u64) == 0
    free(tab)
    return raw_atomic_load_u64(slot) ## i64
  tab

fn __dtoa_tables() i64
  Tungsten.alwaysinline!
  p = WRtCoreState.at(__rt_state())$dtoa_tables ## i64
  if p != 0
    return p
  __dtoa_tables_init_slow()

# (m * entry) >> j for the 128-bit table entry at ent; 118 <= j <= 125 here.
fn __dtoa_mulshift(m, ent, j) (u64, i64, i64) u64
  Tungsten.alwaysinline!
  lo = raw_load_u64(ent) ## u64
  hi = raw_load_u64(ent + 8) ## u64
  b0 = mulhi(m, lo)
  b2lo = m * hi
  b2hi = mulhi(m, hi)
  sum = b0 + b2lo
  if sum < b0
    b2hi += 1
  d = j - 64
  (b2hi << (64 - d)) | (sum >> d)

fn __dtoa_pow5_factor(v) (u64) i64
  c = 0 ## i64
  x = v
  while x != 0 && x % 5 == 0
    x = x / 5
    c += 1
  c

fn __dtoa_ndigits(v) (u64) i64
  Tungsten.alwaysinline!
  n = 1 ## i64
  t = v
  while t >= 10
    t = t / 10
    n += 1
  n

fn __f64_shortest(bits, eptr) (u64, i64) u64
  ieee_m = bits & 0x000F_FFFF_FFFF_FFFF
  ieee_e = ((bits >> 52) & 0x7FF) ## i64
  # integers in [1, 2^53) print exactly
  if ieee_e >= 1023 && ieee_e <= 1075
    sh = 1075 - ieee_e
    m2s = ieee_m | 0x0010_0000_0000_0000
    if (m2s & (((1 ## u64) << sh) - 1)) == 0
      out = m2s >> sh
      ex = 0 ## i64
      while out % 10 == 0
        out = out / 10
        ex += 1
      raw_store_u64(eptr, ex ## u64)
      return out
  e2 = 0 ## i64
  m2 = 0 ## u64
  if ieee_e == 0
    e2 = -1076
    m2 = ieee_m
  else
    e2 = ieee_e - 1077
    m2 = ieee_m | 0x0010_0000_0000_0000
  even = ((m2 & 1) == 0 ? 1 : 0) ## i64
  mv = m2 << 2
  mm_shift = ((ieee_m != 0 || ieee_e <= 1) ? 1 : 0) ## u64
  vm_tz = 0 ## i64
  vr_tz = 0 ## i64
  tab = __dtoa_tables()
  e10 = 0 ## i64
  vr = 0 ## u64
  vp = 0 ## u64
  vm = 0 ## u64
  if e2 >= 0
    q = (((e2 * 78913) >> 18) - (e2 > 3 ? 1 : 0)) ## i64
    e10 = q
    i = (q + 125 + ((q * 1217359) >> 19) - e2) ## i64
    ent = tab + (q << 4)
    vr = __dtoa_mulshift(mv, ent, i)
    vp = __dtoa_mulshift(mv + 2, ent, i)
    vm = __dtoa_mulshift(mv - 1 - mm_shift, ent, i)
    if q <= 21
      if mv % 5 == 0
        vr_tz = (__dtoa_pow5_factor(mv) >= q ? 1 : 0)
      elsif even != 0
        vm_tz = (__dtoa_pow5_factor(mv - 1 - mm_shift) >= q ? 1 : 0)
      elsif __dtoa_pow5_factor(mv + 2) >= q
        vp -= 1
  else
    q = ((((0 - e2) * 732923) >> 20) - (e2 < -1 ? 1 : 0)) ## i64
    e10 = q + e2
    i = (0 - e2 - q) ## i64
    j = (q - (((i * 1217359) >> 19) + 1 - 125)) ## i64
    ent = tab + ((342 + i) << 4)
    vr = __dtoa_mulshift(mv, ent, j)
    vp = __dtoa_mulshift(mv + 2, ent, j)
    vm = __dtoa_mulshift(mv - 1 - mm_shift, ent, j)
    if q <= 1
      vr_tz = 1
      if even != 0
        vm_tz = (mm_shift == 1 ? 1 : 0)
      else
        vp -= 1
    elsif q < 63
      vr_tz = ((mv & (((1 ## u64) << q) - 1)) == 0 ? 1 : 0)
  removed = 0 ## i64
  out = 0 ## u64
  if vm_tz != 0 || vr_tz != 0
    # general case (~0.7%): track whether the removed digits are all zeros
    last = 0 ## u64
    while vp / 10 > vm / 10
      if vm % 10 != 0
        vm_tz = 0
      if last != 0
        vr_tz = 0
      last = vr % 10
      vr = vr / 10
      vp = vp / 10
      vm = vm / 10
      removed += 1
    if vm_tz != 0
      while vm % 10 == 0
        if last != 0
          vr_tz = 0
        last = vr % 10
        vr = vr / 10
        vp = vp / 10
        vm = vm / 10
        removed += 1
    if vr_tz != 0 && last == 5 && (vr & 1) == 0
      last = 4
    out = vr
    if (vr == vm && (even == 0 || vm_tz == 0)) || last >= 5
      out = vr + 1
  else
    round_up = 0 ## i64
    if vp / 100 > vm / 100
      round_up = (vr % 100 >= 50 ? 1 : 0)
      vr = vr / 100
      vp = vp / 100
      vm = vm / 100
      removed += 2
    while vp / 10 > vm / 10
      round_up = (vr % 10 >= 5 ? 1 : 0)
      vr = vr / 10
      vp = vp / 10
      vm = vm / 10
      removed += 1
    out = vr
    if vr == vm || round_up != 0
      out = vr + 1
  raw_store_u64(eptr, (e10 + removed) ## u64)
  out

# ECMAScript Number::toString(x) (§6.1.6.1.20) of a Float (or Int) value: the
# shortest round-trip digits, whole up to 21 digits, 0.000001 down to 1e-6, else
# d.ddde+N / d.ddde-N; -0 prints "0".
fn w_float_to_js_s(v) (i64) i64
  Tungsten.export!("w_float_to_js_s")
  if __wv_is_int?(v)
    return w_int_to_s_fast(__wv_as_int(v))
  bits = raw_f64_to_bits(__wv_unbox_f64(v)) ## u64
  neg = (bits >> 63) != 0
  buf = stack_alloc(64)
  pos = 0 ## i64
  if ((bits >> 52) & 0x7FF) == 0x7FF
    if (bits & 0x000F_FFFF_FFFF_FFFF) != 0
      return w_string_lit_sso(0x4E614E, 3) # "NaN"
    if neg
      raw_store_u8(buf, 0, 45)
      pos = 1
    raw_store_u64(buf + pos, 0x7974_696E_6966_6E49 ## u64) # "Infinity"
    return w_rt_string_n_known_ascii(buf, pos + 8, 1)
  if (bits & 0x7FFF_FFFF_FFFF_FFFF) == 0
    return w_string_lit_sso(0x30, 1)
  ep = stack_alloc(8)
  sig = __f64_shortest(bits & 0x7FFF_FFFF_FFFF_FFFF, ep)
  k = __dtoa_ndigits(sig)
  n = (raw_load_u64(ep) ## i64) + k
  tmp = buf + 40
  p = k - 1
  t = sig
  while p >= 0
    qd = t / 10
    raw_store_u8(tmp, p, ((t - qd * 10) + 48) ## i64)
    t = qd
    p -= 1
  if neg
    raw_store_u8(buf, 0, 45)
    pos = 1
  if k <= n && n <= 21
    memcpy(buf + pos, tmp, k)
    pos += k
    z = k
    while z < n
      raw_store_u8(buf, pos, 48)
      pos += 1
      z += 1
  elsif n > 0 && n <= 21
    memcpy(buf + pos, tmp, n)
    pos += n
    raw_store_u8(buf, pos, 46)
    pos += 1
    memcpy(buf + pos, tmp + n, k - n)
    pos += k - n
  elsif n > -6 && n <= 0
    raw_store_u8(buf, pos, 48)
    raw_store_u8(buf, pos + 1, 46)
    pos += 2
    z = 0 ## i64
    while z < 0 - n
      raw_store_u8(buf, pos, 48)
      pos += 1
      z += 1
    memcpy(buf + pos, tmp, k)
    pos += k
  else
    raw_store_u8(buf, pos, raw_load_u8(tmp))
    pos += 1
    if k > 1
      raw_store_u8(buf, pos, 46)
      pos += 1
      memcpy(buf + pos, tmp + 1, k - 1)
      pos += k - 1
    raw_store_u8(buf, pos, 101) # 'e'
    e = n - 1
    if e < 0
      raw_store_u8(buf, pos + 1, 45)
      e = 0 - e
    else
      raw_store_u8(buf, pos + 1, 43)
    pos += 2
    if e >= 100
      raw_store_u8(buf, pos, (e / 100) + 48)
      pos += 1
    if e >= 10
      raw_store_u8(buf, pos, ((e / 10) % 10) + 48)
      pos += 1
    raw_store_u8(buf, pos, (e % 10) + 48)
    pos += 1
  w_rt_string_n_known_ascii(buf, pos, 1)

fn __f64_to_s_fast(d) (f64) i64
  Tungsten.noinline!
  bits = raw_f64_to_bits(d) ## u64
  neg = (bits >> 63) != 0
  exp_bits = (bits >> 52) & 0x7FF
  mant = bits & 0x000F_FFFF_FFFF_FFFF
  if exp_bits == 0x7FF
    if mant != 0
      return w_string_lit_sso(0x6E616E, 3) # "nan"
    return neg ? w_string_lit_sso(0x666E692D, 4) : w_string_lit_sso(0x666E69, 3)
  if (bits & 0x7FFF_FFFF_FFFF_FFFF) == 0
    return neg ? w_string_lit_sso(0x302D, 2) : w_string_lit_sso(0x30, 1)
  # Whole-number fast path matching C runtime's `d == (double)(int64_t)d`
  if d >= ~-9e18 && d <= ~9e18
    iv = d ## i64
    if (iv ## f64) == d
      return w_int_to_s_fast(iv)

  # shortest round-trip digits (exact), laid out %.17g-style by __fmt_f64_digits
  buf = stack_alloc(64)
  ep = stack_alloc(8)
  sig = __f64_shortest(bits & 0x7FFF_FFFF_FFFF_FFFF, ep)
  ndig = __dtoa_ndigits(sig)
  len = __fmt_f64_digits(buf, neg, sig, ndig, (raw_load_u64(ep) ## i64) + ndig - 1)
  w_rt_string_n_known_ascii(buf, len, 1)

# ---- WRope O(1) Concat, Left-Spine Prefix Slice & Iterative Flatten ----

fn __alloc_rope(left, right, left_len, total_len) (i64, i64, u32, u32) i64
  Tungsten.inline!
  tls = WRtCoreTls.at(__rt_tls())
  rp = tls$rope_park0 ## i64
  if rp != 0
    tls$rope_park0 = tls$rope_park1
    tls$rope_park1 = 0
  else
    __rt_allocprof(1, 40)
    rp = malloc(40) ## i64
  rv = WRopeView.at(rp)
  rv$rtype = 9
  rv$flags = 0
  rv$gc_flags = 0
  rv$left = left ## u64
  rv$right = right ## u64
  rv$total_len = total_len
  rv$left_len = left_len
  rv$flat = 0
  __rt_gc_notify(8, rp, 40)
  rp

# Iterative two-phase explicit-stack rope flatten (no C recursion!).
fn w_rope_flatten(v) (i64) i64
  Tungsten.export!("w_rope_flatten")
  Tungsten.noinline!
  __addr_cp = stack_alloc(8)
  __addr_sso_tmp = stack_alloc(8)
  if !__wv_is_rope?(v)
    return v
  root = WRopeView.at(v & -16)
  if root$flat != 0
    return root$flat ## i64
  total = root$total_len ## i64
  if total == 0
    empty = 0xFFF9_0000_0000_0000
    root$flat = empty ## u64
    return empty
  ws = malloc(17 + total) ## i64
  dst = ws + 16
  pos = 0
  all_ascii = 1
  # Iterative stack of WValues to visit in-order (push right, then left)
  cap = 64
  stk = malloc(cap << 3) ## i64
  ptr_store_u64(stk, v ## u64)
  sp = 1
  sso_tmp = 0 ## u64
  while sp > 0
    sp -= 1
    cur = ptr_load_u64(stk, sp << 3) ## i64
    if __wv_is_rope?(cur)
      cr = WRopeView.at(cur & -16)
      if cr$flat != 0
        cur = cr$flat ## i64
      else
        if sp + 2 > cap
          cap *= 2
          stk = realloc(stk, cap << 3) ## i64
        ptr_store_u64(stk, sp << 3, cr$right)
        ptr_store_u64(stk, (sp + 1) << 3, cr$left)
        sp += 2
        next
    if __wv_is_stringy?(cur)
      cm = ((cur ## u64) >> 1) & 7
      cp = 0
      ptr_store_u64(__addr_sso_tmp, sso_tmp ## u64)
      ptr_store_u64(__addr_cp, cp ## u64)
      cl = __str_ptr_len_fast(cur, cm, __addr_sso_tmp, __addr_cp)
      sso_tmp = ptr_load_u64(__addr_sso_tmp)
      cp = ptr_load_u64(__addr_cp) ## i64
      if cl > 0
        memcpy(dst + pos, cp, cl)
        if all_ascii != 0 && w_rt_bytes_ascii_p(cp, cl) == 0
          all_ascii = 0
        pos += cl
  free(stk)
  raw_store_u8(dst, pos, 0)
  free(stk & 0) # no-op
  if pos <= 61
    res = w_rt_string_n_known_ascii(dst, pos, all_ascii)
    free(ws)
    root$flat = res ## u64
    return res
  mv = WStringMetaView.at(ws)
  mv$cached_hash = 0
  mv$len_flags = ((pos ## u32) & 0x7FFF_FFFF) | (all_ascii != 0 ? 0x8000_0000 : 0)
  mv$hash_ready = 0
  mv$gc_flags = 0
  mv$cap_hint = 0
  __rt_gc_notify(6, ws, 17 + pos)
  res = __box_heap_str(ws)
  root$flat = res ## u64
  res

fn w_str_concat(a, b) (i64, i64) i64
  Tungsten.export!("w_str_concat")
  Tungsten.inline!
  # Fast SSO + SSO <= 5 bytes in registers!
  # Never alias a Mode-7 heap string operand on empty-side concat: ownership.w
  # treats w_str_concat as a fresh producer that may later be mutated/freed.
  if __wv_is_string?(a) && __wv_is_string?(b)
    ma = ((a ## u64) >> 1) & 7
    mb = ((b ## u64) >> 1) & 7
    if ma == 0 && mb != 7
      return b
    if mb == 0 && ma != 7
      return a
    if ma <= 5 && mb <= 5 && ma + mb <= 5
      pa = ((a ## u64) >> 4) & (((1 ## u64) << (ma << 3)) - 1)
      pb = ((b ## u64) >> 4) & (((1 ## u64) << (mb << 3)) - 1)
      pay = pa | (pb << (ma << 3))
      return (0xFFF9_0000_0000_0000 | ((ma + mb) << 1) | (pay << 4)) ## i64
  __str_concat_body(a, b)

fn __str_concat_body(a, b) (i64, i64) i64
  Tungsten.noinline!
  if __wv_is_stringy?(a) && __wv_is_stringy?(b)
    ma = ((a ## u64) >> 1) & 7
    mb = ((b ## u64) >> 1) & 7
    slab_addr = __rt_string_slab_addr()
    slab = WStringSlabView.at(slab_addr)
    slab_base = slab$base ## i64
    la = 0 ## i64
    pa = 0 ## i64
    asc_a = 1 ## i64
    if ma <= 5
      la = ma ## i64
      if la == 0 && mb != 7
        return __wv_is_symbol?(b) ? (b & -2) : b
      asc_a = (((a ## u64) >> 4) & 0x0080_8080_8080) == 0 ? (1 ## i64) : (0 ## i64)
    elsif ma == 6
      slot_a = slab_base + (((((a ## u64) >> 4) & 0xFFFFFF) ## i64) << 5)
      cl_a = (((a ## u64) >> 28) & 63) ## i64
      la = cl_a != 0 ? cl_a : (raw_load_u8(slot_a, 1) ## i64)
      pa = slot_a + 2
      asc_a = (raw_load_u8(slot_a, 0) & 8) != 0 ? (1 ## i64) : (0 ## i64)
    else
      wa = a & 0x0000_FFFF_FFFF_FFF0
      lfa = WStringMetaView.at(wa)$len_flags
      la = (lfa & 0x7FFF_FFFF) ## i64
      pa = wa + 16
      asc_a = (lfa >> 31) ## i64
    lb = 0 ## i64
    pb = 0 ## i64
    asc_b = 1 ## i64
    if mb <= 5
      lb = mb ## i64
      if lb == 0 && ma != 7
        return __wv_is_symbol?(a) ? (a & -2) : a
      asc_b = (((b ## u64) >> 4) & 0x0080_8080_8080) == 0 ? (1 ## i64) : (0 ## i64)
    elsif mb == 6
      slot_b = slab_base + (((((b ## u64) >> 4) & 0xFFFFFF) ## i64) << 5)
      cl_b = (((b ## u64) >> 28) & 63) ## i64
      lb = cl_b != 0 ? cl_b : (raw_load_u8(slot_b, 1) ## i64)
      pb = slot_b + 2
      asc_b = (raw_load_u8(slot_b, 0) & 8) != 0 ? (1 ## i64) : (0 ## i64)
    else
      wb = b & 0x0000_FFFF_FFFF_FFF0
      lfb = WStringMetaView.at(wb)$len_flags
      lb = (lfb & 0x7FFF_FFFF) ## i64
      pb = wb + 16
      asc_b = (lfb >> 31) ## i64
    total = la + lb
    if total > 61
      if la == 0
        return __alloc_heap_str_large(pb, lb, asc_b)
      if lb == 0
        return __alloc_heap_str_large(pa, la, asc_a)
      return __alloc_rope(a, b, la ## u32, total ## u32)
    tls = WRtCoreTls.at(__rt_tls())
    ws = tls$str_park0 ## i64
    if ws != 0
      tls$str_park0 = tls$str_park1
      tls$str_park1 = 0
    else
      __rt_allocprof(0, 80)
      ws = malloc(80) ## i64
    dst = ws + 16
    if ma <= 5
      raw_store_u64(dst, (a ## u64) >> 4)
    elsif la <= 8
      raw_store_u64(dst, raw_load_u64(pa) ## u64)
    else
      memcpy(dst, pa, la)
    if mb <= 5
      if la <= 56
        raw_store_u64(dst + la, (b ## u64) >> 4)
      else
        pay_b = (b ## u64) >> 4
        bi = 0
        while bi < lb
          raw_store_u8(dst + la, bi, ((pay_b >> ((bi << 3) ## u64)) & 0xFF) ## i64)
          bi += 1
    elsif lb <= 8 && la <= 56
      raw_store_u64(dst + la, raw_load_u64(pb) ## u64)
    else
      memcpy(dst + la, pb, lb)
    raw_store_u8(dst, total, 0)
    asc = asc_a & asc_b
    if slab$frozen != 0 && slab$intern_built != 0
      st_addr = __rt_state()
      st = WRtCoreState.at(st_addr)
      hit_slab = 0 ## u32
      if __slab_filter_maybe?(st$slab_filter_ptr ## i64, dst, total)
        h_tmp = stack_alloc(8)
        hit_slab = __slab_lookup_intern(slab_addr, st_addr, dst, total, h_tmp)
      if hit_slab == 0
        mv = WStringMetaView.at(ws)
        mv$cached_hash = 0
        mv$len_flags = ((total ## u32) & (0x7FFF_FFFF ## u32)) | (asc != 0 ? (0x8000_0000 ## u32) : (0 ## u32))
        mv$hash_ready = 0
        mv$gc_flags = 0
        mv$cap_hint = 1
        __rt_gc_notify(6, ws, 80)
        return __box_heap_str(ws)
      if tls$str_park0 == 0
        WStringMetaView.at(ws)$cap_hint = 2
        tls$str_park0 = ws ## u64
      elsif tls$str_park1 == 0
        WStringMetaView.at(ws)$cap_hint = 2
        tls$str_park1 = ws ## u64
      else
        free(ws)
      return __box_slab_str(hit_slab ## u64, total ## u64)
    res = __slab_intern_insert(dst, total, asc, 0)
    if tls$str_park0 == 0
      WStringMetaView.at(ws)$cap_hint = 2
      tls$str_park0 = ws ## u64
    elsif tls$str_park1 == 0
      WStringMetaView.at(ws)$cap_hint = 2
      tls$str_park1 = ws ## u64
    else
      free(ws)
    return res
  __addr_pa = stack_alloc(8)
  __addr_pb = stack_alloc(8)
  __addr_sso_a = stack_alloc(8)
  __addr_sso_b = stack_alloc(8)
  la = w_string_byte_length(a)
  lb = w_string_byte_length(b)
  if la == 0 && ((b ## u64) & 0xFFFF_0000_0000_000F) != 0xFFF9_0000_0000_000E
    return __wv_is_symbol?(b) ? (b & -2) : b
  if lb == 0 && ((a ## u64) & 0xFFFF_0000_0000_000F) != 0xFFF9_0000_0000_000E
    return __wv_is_symbol?(a) ? (a & -2) : a
  total = la + lb
  if total > 61
    if la == 0 && ((b ## u64) & 0xFFFF_0000_0000_000F) == 0xFFF9_0000_0000_000E
      wb = b & 0x0000_FFFF_FFFF_FFF0
      return __alloc_heap_str_large(wb + 16, lb, (WStringMetaView.at(wb)$len_flags >> 31) ## i64)
    if lb == 0 && ((a ## u64) & 0xFFFF_0000_0000_000F) == 0xFFF9_0000_0000_000E
      wa = a & 0x0000_FFFF_FFFF_FFF0
      return __alloc_heap_str_large(wa + 16, la, (WStringMetaView.at(wa)$len_flags >> 31) ## i64)
    return __alloc_rope(a, b, la ## u32, total ## u32)
  if __wv_is_rope?(a)
    a = w_rope_flatten(a)
  if __wv_is_rope?(b)
    b = w_rope_flatten(b)
  tls = WRtCoreTls.at(__rt_tls())
  ws = tls$str_park0 ## i64
  if ws != 0
    tls$str_park0 = tls$str_park1
    tls$str_park1 = 0
  else
    __rt_allocprof(0, 80)
    ws = malloc(80) ## i64
  dst = ws + 16
  sso_a = 0 ## u64
  sso_b = 0 ## u64
  pa = 0
  pb = 0
  ptr_store_u64(__addr_sso_a, sso_a ## u64)
  ptr_store_u64(__addr_pa, pa ## u64)
  __str_ptr_len_fast(a, ((a ## u64) >> 1) & 7, __addr_sso_a, __addr_pa)
  pa = ptr_load_u64(__addr_pa) ## i64
  ptr_store_u64(__addr_sso_b, sso_b ## u64)
  ptr_store_u64(__addr_pb, pb ## u64)
  __str_ptr_len_fast(b, ((b ## u64) >> 1) & 7, __addr_sso_b, __addr_pb)
  pb = ptr_load_u64(__addr_pb) ## i64
  memcpy(dst, pa, la)
  memcpy(dst + la, pb, lb)
  raw_store_u8(dst, total, 0)
  asc = w_rt_bytes_ascii_p(dst, total)
  slab_addr = __rt_string_slab_addr()
  slab = WStringSlabView.at(slab_addr)
  if slab$frozen != 0 && slab$intern_built != 0
    st = WRtCoreState.at(__rt_state())
    if !__slab_filter_maybe?(st$slab_filter_ptr ## i64, dst, total)
      mv = WStringMetaView.at(ws)
      mv$cached_hash = 0
      mv$len_flags = ((total ## u32) & 0x7FFF_FFFF) | (asc != 0 ? 0x8000_0000 : 0)
      mv$hash_ready = 0
      mv$gc_flags = 0
      mv$cap_hint = 1
      __rt_gc_notify(6, ws, 80)
      return __box_heap_str(ws)
  res = __slab_intern_insert(dst, total, asc, 0)
  if tls$str_park0 == 0
    WStringMetaView.at(ws)$cap_hint = 2
    tls$str_park0 = ws ## u64
  elsif tls$str_park1 == 0
    WStringMetaView.at(ws)$cap_hint = 2
    tls$str_park1 = ws ## u64
  else
    free(ws)
  res

# Owned concatenation: mutates dying 64B-capacity Mode-7 `a` IN PLACE when
# post-freeze bloom filter proves result is absent from the static slab, and
# produces a fresh flat Mode-7 heap string (never retaining dead operands in a
# rope) when total > 61 bytes.
fn w_str_concat_own(a, b, own_mask) (i64, i64, i64) i64
  Tungsten.export!("w_str_concat_own")
  Tungsten.inline!
  if (own_mask & 1) != 0 && a != b
    if ((a ## u64) & 0xFFFF_0000_0000_000F) == 0xFFF9_0000_0000_000E
      ws = a & 0x0000_FFFF_FFFF_FFF0
      mv = WStringMetaView.at(ws)
      if mv$cap_hint == 1 && __wv_is_stringy?(b)
        la = (mv$len_flags & 0x7FFF_FFFF) ## i64
        mb = ((b ## u64) >> 1) & 7
        slab = WStringSlabView.at(__rt_string_slab_addr())
        if slab$frozen != 0 && slab$intern_built != 0
          lb = 0 ## i64
          pb = 0 ## i64
          asc_b = 1 ## i64
          if mb <= 5
            lb = mb ## i64
            asc_b = (((b ## u64) >> 4) & 0x0080_8080_8080) == 0 ? (1 ## i64) : (0 ## i64)
          elsif mb == 6
            slot_b = (slab$base ## i64) + (((((b ## u64) >> 4) & 0xFFFFFF) ## i64) << 5)
            cl_b = (((b ## u64) >> 28) & 63) ## i64
            lb = cl_b != 0 ? cl_b : (raw_load_u8(slot_b, 1) ## i64)
            pb = slot_b + 2
            asc_b = (raw_load_u8(slot_b, 0) & 8) != 0 ? (1 ## i64) : (0 ## i64)
          else
            wb = b & 0x0000_FFFF_FFFF_FFF0
            lfb = WStringMetaView.at(wb)$len_flags
            lb = (lfb & 0x7FFF_FFFF) ## i64
            pb = wb + 16
            asc_b = (lfb >> 31) ## i64
          total = la + lb
          if total <= 61
            dst = ws + 16
            if mb <= 5
              if la <= 56
                raw_store_u64(dst + la, (b ## u64) >> 4)
              else
                pay_b = (b ## u64) >> 4
                bi = 0
                while bi < lb
                  raw_store_u8(dst + la, bi, ((pay_b >> ((bi << 3) ## u64)) & 0xFF) ## i64)
                  bi += 1
            elsif lb <= 8 && la <= 56
              raw_store_u64(dst + la, raw_load_u64(pb) ## u64)
            else
              memcpy(dst + la, pb, lb)
            raw_store_u8(dst, total, 0)
            st_addr = __rt_state()
            st = WRtCoreState.at(st_addr)
            hit_slab = 0 ## u32
            if __slab_filter_maybe?(st$slab_filter_ptr ## i64, dst, total)
              h_tmp = stack_alloc(8)
              hit_slab = __slab_lookup_intern(__rt_string_slab_addr(), st_addr, dst, total, h_tmp)
            if hit_slab == 0
              asc_a = (mv$len_flags >> 31) ## i64
              mv$len_flags = ((total ## u32) & (0x7FFF_FFFF ## u32)) | ((asc_a & asc_b) != 0 ? (0x8000_0000 ## u32) : (0 ## u32))
              mv$hash_ready = 0
              if (own_mask & 2) != 0
                __str_release_temp(b)
              return a
            __str_release_temp(a)
            if (own_mask & 2) != 0
              __str_release_temp(b)
            return __box_slab_str(hit_slab ## u64, total ## u64)
  __str_concat_own_slow(a, b, own_mask)

fn __str_concat_own_slow(a, b, own_mask) (i64, i64, i64) i64
  Tungsten.noinline!
  la = w_string_byte_length(a)
  lb = w_string_byte_length(b)
  total = la + lb
  if total <= 61
    r = w_str_concat(a, b)
    if (own_mask & 1) != 0 && a != r
      __str_release_temp(a)
    if (own_mask & 2) != 0 && b != r && b != a
      __str_release_temp(b)
    return r
  fa = __wv_is_rope?(a) ? w_rope_flatten(a) : a
  fb = __wv_is_rope?(b) ? w_rope_flatten(b) : b
  sc = stack_alloc(32)
  al = __str_bytes_view(fa, sc)
  ap = ptr_load_u64(sc) ## i64
  bl = __str_bytes_view(fb, sc + 16)
  bp = ptr_load_u64(sc + 16) ## i64
  tot = al + bl
  asc = w_rt_string_ascii_p(fa) & w_rt_string_ascii_p(fb)
  if (own_mask & 1) != 0 && a != b && ((a ## u64) & 0xFFFF_0000_0000_000F) == 0xFFF9_0000_0000_000E
    wa = a & 0x0000_FFFF_FFFF_FFF0
    if (WStringMetaView.at(wa)$gc_flags & 1) == 0
      ws = realloc(wa, 17 + tot) ## i64
      mv = WStringMetaView.at(ws)
      mv$cached_hash = 0
      mv$len_flags = ((tot ## u32) & 0x7FFF_FFFF) | (asc != 0 ? 0x8000_0000 : 0)
      mv$hash_ready = 0
      mv$gc_flags = 0
      mv$cap_hint = 0
      if bl > 0
        memcpy(ws + 16 + al, bp, bl)
      raw_store_u8(ws + 16, tot, 0)
      r = __box_heap_str(ws)
      if (own_mask & 2) != 0 && b != r
        __str_release_temp(b)
      return r
  ws = malloc(17 + tot) ## i64
  mv = WStringMetaView.at(ws)
  mv$cached_hash = 0
  mv$len_flags = ((tot ## u32) & 0x7FFF_FFFF) | (asc != 0 ? 0x8000_0000 : 0)
  mv$hash_ready = 0
  mv$gc_flags = 0
  mv$cap_hint = 0
  if al > 0
    memcpy(ws + 16, ap, al)
  if bl > 0
    memcpy(ws + 16 + al, bp, bl)
  raw_store_u8(ws + 16, tot, 0)
  __rt_gc_notify(6, ws, 17 + tot)
  r = __box_heap_str(ws)
  if (own_mask & 1) != 0 && a != r
    __str_release_temp(a)
  if (own_mask & 2) != 0 && b != r && b != a
    __str_release_temp(b)
  r

fn w_str_add_rhs(a, b) (i64, i64) i64
  Tungsten.export!("w_str_add_rhs")
  Tungsten.inline!
  if (__wv_is_string?(a) || __wv_is_rope?(a)) && (__wv_is_string?(b) || __wv_is_rope?(b))
    return w_str_concat(a, b)
  w_add(a, b)

fn w_str_add_rhs_own(a, b) (i64, i64) i64
  Tungsten.export!("w_str_add_rhs_own")
  Tungsten.inline!
  if (__wv_is_string?(a) || __wv_is_rope?(a)) && (__wv_is_string?(b) || __wv_is_rope?(b))
    return w_str_concat_own(a, b, 1)
  w_add(a, b)

fn w_str_add_lhs(a, b) (i64, i64) i64
  Tungsten.export!("w_str_add_lhs")
  Tungsten.inline!
  if (__wv_is_string?(a) || __wv_is_rope?(a)) && (__wv_is_string?(b) || __wv_is_rope?(b))
    return w_str_concat(a, b)
  w_add(a, b)

fn w_str_concat_i64(a, n, own_a) (i64, i64, i64) i64
  Tungsten.export!("w_str_concat_i64")
  Tungsten.inline!
  s = w_int_to_s_fast(n)
  own_a != 0 ? w_str_concat_own(a, s, 3) : w_str_concat_own(a, s, 2)

fn w_i64_concat_str(n, b, own_b) (i64, i64, i64) i64
  Tungsten.export!("w_i64_concat_str")
  Tungsten.inline!
  s = w_int_to_s_fast(n)
  own_b != 0 ? w_str_concat_own(s, b, 3) : w_str_concat_own(s, b, 1)

fn w_str_concat_any(a, b, own_a) (i64, i64, i64) i64
  Tungsten.export!("w_str_concat_any")
  if __wv_is_string?(b) || __wv_is_rope?(b)
    return own_a != 0 ? w_str_concat_own(a, b, 1) : w_str_concat(a, b)
  if __wv_is_int?(b)
    return w_str_concat_i64(a, __wv_as_int(b), own_a)
  if __wv_is_symbol?(b)
    return own_a != 0 ? w_str_concat_own(a, b & -2, 1) : w_str_concat(a, b & -2)
  sb = w_to_s(b)
  # Free the text only when it was built for this call: `to_s` of an object can
  # answer a text that the object keeps.
  own_b = __wv_is_double?(b) || __wv_is_bigint?(b) || __wv_is_array?(b) || __wv_is_hash?(b) ? 2 : 0 ## i64
  w_str_concat_own(a, sb, own_b | (own_a != 0 ? 1 : 0))

fn w_str_concat_free_rhs(a, b) (i64, i64) i64
  Tungsten.export!("w_str_concat_free_rhs")
  r = w_str_concat(a, b)
  if r != b && !__wv_is_rope?(r) && ((b ## u64) & 0xFFFF_0000_0000_000F) == 0xFFF9_0000_0000_000E
    wb = b & 0x0000_FFFF_FFFF_FFF0
    if (WStringMetaView.at(wb)$gc_flags & 1) == 0
      w_value_free(b)
  r

fn w_str_concat_free_lhs(a, b) (i64, i64) i64
  Tungsten.export!("w_str_concat_free_lhs")
  r = w_str_concat(a, b)
  if r != a && !__wv_is_rope?(r) && ((a ## u64) & 0xFFFF_0000_0000_000F) == 0xFFF9_0000_0000_000E
    wa = a & 0x0000_FFFF_FFFF_FFF0
    if (WStringMetaView.at(wa)$gc_flags & 1) == 0
      w_value_free(a)
  r

fn w_str_concat_int_wv(a, b_int, own_a) (i64, i64, i64) i64
  Tungsten.export!("w_str_concat_int_wv")
  if __wv_is_int?(b_int)
    return w_str_concat_i64(a, __wv_as_int(b_int), own_a)
  bs = w_to_s(b_int)
  own_a != 0 ? w_str_concat_own(a, bs, 3) : w_str_concat_own(a, bs, 2)

fn w_int_wv_concat_str(a_int, b, own_b) (i64, i64, i64) i64
  Tungsten.export!("w_int_wv_concat_str")
  if __wv_is_int?(a_int)
    return w_i64_concat_str(__wv_as_int(a_int), b, own_b)
  as_s = w_to_s(a_int)
  own_b != 0 ? w_str_concat_own(as_s, b, 3) : w_str_concat_own(as_s, b, 1)

fn w_str_append(a, b) (i64, i64) i64
  Tungsten.export!("w_str_append")
  if __wv_is_strbuf?(a)
    return w_strbuf_append(a, w_to_s(b))
  w_str_concat(a, w_to_s(b))

fn w_fast_append_str(a, b) (i64, i64) i64
  Tungsten.export!("w_fast_append_str")
  Tungsten.inline!
  if __wv_is_strbuf?(a) && (__wv_is_string?(b) || __wv_is_rope?(b))
    return w_strbuf_append(a, b)
  if __wv_is_array?(a)
    w_array_push(a, b)
    return a
  w_method_call_1(a, __wv_sso_sym2(60, 60), b)

# Prefix-only left-spine WRope slice + zero-alloc parked Mode-7 slice!
fn __string_slice_raw_slow(str_in, start_in, len_in) (i64, i64, i64) i64
  Tungsten.noinline!
  __addr_p = stack_alloc(8)
  __addr_sso_buf = stack_alloc(8)
  cur = str_in ## i64
  start = start_in ## i64
  len = len_in ## i64
  if __wv_is_rope?(cur)
    total_r = WRopeView.at(cur & -16)$total_len ## i64
    if start < 0
      start += total_r
      start = 0 if start < 0
    if start >= total_r
      return 0xFFF9_0000_0000_0000
    if start + len > total_r
      len = total_r - start
    while __wv_is_rope?(cur)
      rv = WRopeView.at(cur & -16)
      if rv$flat != 0
        cur = rv$flat ## i64
        break
      ll = rv$left_len ## i64
      if start + len <= ll
        cur = rv$left ## i64
      elsif start >= ll
        start -= ll
        cur = rv$right ## i64
      else
        cur = w_rope_flatten(cur)
        break
  if !__wv_is_stringy?(cur)
    return 0xFFF9_0000_0000_0000
  mode = ((cur ## u64) >> 1) & 7
  sso_buf = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sso_buf, sso_buf ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  slen = __str_ptr_len_fast(cur, mode, __addr_sso_buf, __addr_p)
  p = ptr_load_u64(__addr_p) ## i64
  if start < 0
    start += slen
    start = 0 if start < 0
  if start >= slen
    return 0xFFF9_0000_0000_0000
  if start + len > slen
    len = slen - start
  if len == slen && __wv_is_string?(cur)
    return cur
  if len <= 5
    return __box_sso_ptr(p + start, len)
  known_ascii = 0
  if mode == 7
    ws_in = cur & 0x0000_FFFF_FFFF_FFF0
    if (WStringMetaView.at(ws_in)$len_flags >> 31) != 0
      known_ascii = 1
  if known_ascii == 0
    known_ascii = w_rt_bytes_ascii_p(p + start, len)
  w_rt_string_n_known_ascii(p + start, len, known_ascii)

# A start before the beginning clamps to it: "abcde".slice(-99, 1) is "a".
fn w_string_slice_raw(str_in, start_in, len_in) (i64, i64, i64) i64
  Tungsten.export!("w_string_slice_raw")
  Tungsten.inline!
  if len_in <= 0
    return 0xFFF9_0000_0000_0000
  if ((str_in ## u64) & 0xFFFF_0000_0000_000F) == 0xFFF9_0000_0000_000E
    ws = str_in & 0x0000_FFFF_FFFF_FFF0
    lf = WStringMetaView.at(ws)$len_flags
    slen = (lf & 0x7FFF_FFFF) ## i64
    start = start_in
    if start < 0
      start += slen
      start = 0 if start < 0
    if start >= slen
      return 0xFFF9_0000_0000_0000
    len = len_in
    if start + len > slen
      len = slen - start
    if len == slen
      return str_in
    p = ws + 16 + start
    if len <= 5
      return __box_sso_ptr(p, len)
    asc = (lf >> 31) ## i64
    if asc == 0
      asc = w_rt_bytes_ascii_p(p, len)
    return w_rt_string_n_known_ascii(p, len, asc)
  __string_slice_raw_slow(str_in, start_in, len_in)

# ---- StringBuffer (`- data` layout via WStrBufView) ----

fn w_strbuf_new(cap_val) (i64) i64
  Tungsten.export!("w_strbuf_new")
  cap = __wv_is_int?(cap_val) ? __wv_as_int(cap_val) : 16
  if cap < 16
    cap = 16
  sb = malloc(32) ## i64
  sv = WStrBufView.at(sb)
  sv$flags = 64
  sv$gc_flags = 0
  data = malloc(cap) ## i64
  raw_store_u8(data, 0)
  sv$data = data ## u64
  sv$size = 0
  sv$cap = cap
  __rt_gc_notify(7, sb, 32 + cap)
  sb | 11

fn w_strbuf_reuse_or_new(slot_ptr, cap_in) (i64, i64) i64
  Tungsten.export!("w_strbuf_reuse_or_new", "i64(ptr,i64)")
  v = ptr_load_u64(slot_ptr) ## i64
  cap = cap_in < 16 ? 16 : cap_in
  if v != 0
    sv = WStrBufView.at(v & -16)
    sv$flags = (sv$flags & 128) | 64
    sv$size = 0
    if cap > sv$cap
      nd = realloc(sv$data ## i64, cap) ## i64
      sv$data = nd ## u64
      sv$cap = cap
    raw_store_u8(sv$data ## i64, 0)
    return v
  v = w_strbuf_new(__wv_box_int(cap))
  ptr_store_u64(slot_ptr, v ## u64)
  w_gc_register_reuse_slot(slot_ptr)
  v

fn w_strbuf_recycle_or_new(cap_in) (i64) i64
  Tungsten.export!("w_strbuf_recycle_or_new")
  tls = WRtCoreTls.at(__rt_tls())
  cnt = tls$strbuf_pool_count
  cap = cap_in < 16 ? 16 : cap_in
  if cnt > 0
    cnt -= 1
    tls$strbuf_pool_count = cnt
    v = ptr_load_u64(tls$strbuf_pool_ptr ## i64, cnt << 3) ## i64
    sv = WStrBufView.at(v & -16)
    sv$flags = 64
    sv$gc_flags = 0
    sv$size = 0
    if cap > sv$cap
      nd = realloc(sv$data ## i64, cap) ## i64
      sv$data = nd ## u64
      sv$cap = cap
    raw_store_u8(sv$data ## i64, 0)
    return v
  w_strbuf_new(__wv_box_int(cap))

fn w_strbuf_recycle(v) (i64) i64
  Tungsten.export!("w_strbuf_recycle", "void")
  if !__wv_is_strbuf?(v)
    return 0
  sv = WStrBufView.at(v & -16)
  if (sv$flags & 129) != 0
    return 0
  tls = WRtCoreTls.at(__rt_tls())
  cnt = tls$strbuf_pool_count
  if cnt < 16
    pool = tls$strbuf_pool_ptr ## i64
    if pool == 0
      pool = calloc(16, 8) ## i64
      tls$strbuf_pool_ptr = pool ## u64
    sv$flags = sv$flags | 1
    ptr_store_u64(pool, cnt << 3, v ## u64)
    tls$strbuf_pool_count = cnt + 1
  0

# The source and destination are disjoint, and total is a positive
# multiple of slen. Grow a complete prefix, never copying overlapping ranges.
fn __str_repeat_bytes(buf, p, slen, total) (i64 i64 i64 i64) i64
  # Two adjacent copies of one byte can use the same bulk fill.
  if slen == 1 || (slen == 2 && raw_load_u8(p, 0) == raw_load_u8(p, 1))
    memset(buf, raw_load_u8(p, 0), total)
    return 0
  memcpy(buf, p, slen)
  copied = slen
  while copied < total
    chunk = copied <= (total - copied) ? copied : (total - copied)
    memcpy(buf + copied, buf, chunk)
    copied += chunk
  0

# Return zero without changing anything if the scalar loop must run.
# A positive signed range may span almost 2^64 iterations. Check the
# unsigned difference before multiplying it, including the terminator.
fn w_strbuf_try_fill(buf, str, first, last) (i64 i64 i64 i64) i64
  Tungsten.export!("w_strbuf_try_fill")
  if first >= last || !__wv_is_strbuf?(buf) || !__wv_is_string?(str)
    return 0
  count = (last ## u64) - (first ## u64) ## u64
  # A single inline byte or a fused pair of identical bytes needs no
  # borrowed view or ASCII scan. Use the ordinary reserve path on growth.
  mode = ((str ## u64) >> 1) & 7
  byte = (str >> 4) & 255
  if mode == 1 || (mode == 2 && byte == ((str >> 12) & 255))
    sv = WStrBufView.at(buf & -16)
    pos = sv$size
    room = sv$cap - pos - 1
    if room >= 0 && count <= ((room ## u64) >> (mode - 1))
      len = (count ## i64) << ((mode ## i64) - 1)
      dest = (sv$data ## i64) + pos
      # Two possibly overlapping stores cover the whole range without
      # touching the prefix or the terminator, even on an unaligned append.
      if len >= 32 && len <= 64
        raw_memset(dest, byte, 32)
        raw_memset(dest + len - 32, byte, 32)
      else
        memset(dest, byte, len)
      raw_store_u8(dest, len, 0)
      sv$size = pos + len
      if byte >= 128
        sv$flags = sv$flags & 0xBF
      return 1
  __strbuf_fill_string(buf, str, count)

# Keep the view, reserve and copy temporaries off the byte-fill path.
fn __strbuf_fill_string(buf, str, count) (i64 i64 u64) i64
  Tungsten.noinline!
  view = stack_alloc(16)
  width = __str_bytes_view(str, view)
  # Only inline and slab strings are independent of the growing buffer.
  independent = (((str ## u64) >> 1) & 7) == 7 ? 0 : 1
  __strbuf_fill_bytes(buf, ptr_load_u64(view) ## i64, width, count, 0, independent)

# Adjacent literals can exceed the static slab limit as a pair. Alternating
# literals form the same two-part pattern, rotated for an odd initial index
# and followed by the first part alone for an odd number of iterations.
fn w_strbuf_try_fill_pair(buf, a, b, first, last, alternating) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_strbuf_try_fill_pair")
  if first >= last || !__wv_is_strbuf?(buf) || !__wv_is_string?(a) || !__wv_is_string?(b)
    return 0
  swap = alternating != 0 && (first & 1) != 0
  views = stack_alloc(32)
  left = __str_bytes_view(swap ? b : a, views)
  right = __str_bytes_view(swap ? a : b, views + 16)
  if left > 61 || right > 61
    return 0
  seed = stack_alloc(128)
  memcpy(seed, ptr_load_u64(views) ## i64, left)
  memcpy(seed + left, ptr_load_u64(views + 16) ## i64, right)
  count = (last ## u64) - (first ## u64) ## u64
  tail = 0 ## i64
  if alternating != 0
    tail = (count & 1) != 0 ? left : 0
    count = count >> 1
  __strbuf_fill_bytes(buf, seed, left + right, count, tail, 1)

# Reserve before the first store so an overflow or failed growth leaves
# the original loop intact. The tail is always a prefix of the pattern.
fn __strbuf_fill_bytes(buf, src, width, count, tail, independent) (i64 i64 i64 u64 i64 i64) i64
  # The single-literal entry has no tail and the pair always owns its seed.
  # Keep these constants visible when specializing each entry.
  Tungsten.alwaysinline!
  if width == 0 || (count == 0 && tail == 0)
    return 1
  sv = WStrBufView.at(buf & -16)
  pos = sv$size
  room = sv$cap - pos - 1
  if room < 0
    return 0
  if room < tail || count > ((room - tail) ## u64) / (width ## u64)
    if independent == 0 || pos > 0x7FFF_FFFF_FFFF_FFFE - tail
      return 0
    if count > ((0x7FFF_FFFF_FFFF_FFFE - pos - tail) ## u64) / (width ## u64)
      return 0
    needed = pos + (count ## i64) * width + tail + 1
    cap = sv$cap
    if cap <= 0x3FFF_FFFF_FFFF_FFFF && needed < cap * 2
      needed = cap * 2
    data_ptr = realloc(sv$data ## i64, needed) ## i64
    if data_ptr == 0
      return 0
    sv$data = data_ptr ## u64
    sv$cap = needed
  total = (count ## i64) * width
  dest = (sv$data ## i64) + pos
  if total != 0
    __str_repeat_bytes(dest, src, width, total)
  if tail != 0
    memcpy(dest + total, src, tail)
  total += tail
  raw_store_u8(dest, total, 0)
  sv$size = pos + total
  if w_rt_bytes_ascii_p(src, count == 0 ? tail : width) == 0
    sv$flags = sv$flags & 0xBF
  1

fn w_strbuf_append(buf, str) (i64, i64) i64
  Tungsten.export!("w_strbuf_append")
  Tungsten.inline!
  sv = WStrBufView.at(buf & -16)
  if __wv_is_string?(str)
    mode = ((str ## u64) >> 1) & 7
    if mode <= 5
      if mode == 0
        return buf
      sz = sv$size
      # A byte and its terminator fit in one unaligned short store,
      # even when there is no room for a full SSO word.
      if mode == 1 && sz + 1 < sv$cap
        byte = ((str ## u64) >> 4) & 255
        raw_store_u16(sv$data ## i64, sz, byte)
        sv$size = sz + 1
        if byte >= 128
          sv$flags = sv$flags & 0xBF
        return buf
      if sz + 8 < sv$cap
        raw_store_u64((sv$data ## i64) + sz, (str ## u64) >> 4)
        nsz = sz + (mode ## i64)
        sv$size = nsz
        raw_store_u8(sv$data ## i64, nsz, 0)
        if ((str ## u64) & 0x0000_0808_0808_0800) != 0
          sv$flags = sv$flags & 0xBF
        return buf
  __strbuf_append_slow(buf, str)

fn __strbuf_append_slow(buf, str) (i64, i64) i64
  Tungsten.noinline!
  __addr_p = stack_alloc(8)
  __addr_sso_b = stack_alloc(8)
  sv = WStrBufView.at(buf & -16)
  if __wv_is_rope?(str)
    str = w_rope_flatten(str)
  if !__wv_is_stringy?(str)
    str = w_to_s(str)
  sso_b = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sso_b, sso_b ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  slen = __str_ptr_len_fast(str, ((str ## u64) >> 1) & 7, __addr_sso_b, __addr_p)
  sso_b = ptr_load_u64(__addr_sso_b)
  p = ptr_load_u64(__addr_p) ## i64
  if slen == 0
    return buf
  if w_rt_bytes_ascii_p(p, slen) == 0
    sv$flags = sv$flags & 0xBF
  sz = sv$size ## i64
  if sz + slen >= sv$cap
    ncap = (sz + slen + 1) * 2
    nd = realloc(sv$data ## i64, ncap) ## i64
    sv$data = nd ## u64
    sv$cap = ncap
  memcpy((sv$data ## i64) + sz, p, slen)
  sv$size = sz + slen
  raw_store_u8(sv$data ## i64, sz + slen, 0)
  buf

# Internal consumer of w_decimal_width_i64. Write from the end of the
# reserved range in pairs. ASCII digits and the sign preserve both
# states of the buffer's ASCII flag, including a prior non-ASCII prefix.
fn w_strbuf_append_decimal(buf, n, width) (i64 i64 i64) i64
  Tungsten.export!("w_strbuf_append_decimal")
  sv = WStrBufView.at(buf & -16)
  start = sv$size
  end_pos = start + width
  if end_pos >= sv$cap
    cap = (end_pos + 1) * 2
    sv$data = realloc(sv$data ## i64, cap) ## u64
    sv$cap = cap
  data_ptr = sv$data ## i64
  pos = end_pos
  u = n < 0 ? (0 ## u64) - (n ## u64) : (n ## u64)
  while u >= 100
    q = u / 100
    pair = u - q * 100
    tens = (pair * 103) >> 10
    pos -= 2
    raw_store_u8(data_ptr, pos, (48 + tens) ## i64)
    raw_store_u8(data_ptr, pos + 1, (48 + pair - tens * 10) ## i64)
    u = q
  tens = (u * 103) >> 10
  raw_store_u8(data_ptr, pos - 1, (48 + u - tens * 10) ## i64)
  if u >= 10
    raw_store_u8(data_ptr, pos - 2, (48 + tens) ## i64)
  if n < 0
    raw_store_u8(data_ptr, start, 45)
  raw_store_u8(data_ptr, end_pos, 0)
  sv$size = end_pos
  buf

fn w_strbuf_append_any(buf, val) (i64, i64) i64
  Tungsten.export!("w_strbuf_append_any")
  if __wv_is_strbuf?(buf)
    if __wv_is_string?(val) || __wv_is_rope?(val)
      return w_strbuf_append(buf, val)
    return w_strbuf_append(buf, w_to_s(val))
  w_method_call_1(buf, __wv_sso_sym2(60, 60), val)

fn w_strbuf_to_s(buf) (i64) i64
  Tungsten.export!("w_strbuf_to_s")
  sv = WStrBufView.at(buf & -16)
  w_rt_string_n_known_ascii(sv$data ## i64, sv$size, (sv$flags & 64) != 0 ? 1 : 0)

# ---- w_to_s, w_inspect_s, w_inspect & Direct String Helpers ----

fn w_float_to_s(d) (f64) i64
  Tungsten.alwaysinline!
  __f64_to_s_fast(d)

fn w_to_s(v) (i64) i64
  Tungsten.export!("w_to_s")
  Tungsten.inline!
  if __wv_is_string?(v)
    return v
  if __wv_is_int?(v)
    return w_int_to_s_fast(__wv_as_int(v))
  if __wv_is_symbol?(v)
    return v & -2
  if __wv_is_strbuf?(v)
    return w_strbuf_to_s(v)
  if __wv_is_rope?(v)
    return w_rope_flatten(v)
  if v == 0
    return 0xFFF9_0000_0000_0000
  if v == 1
    return w_string_lit_sso(0x65736C6166, 5) # "false"
  if v == 2
    return w_string_lit_sso(0x65757274, 4)   # "true"
  __to_s_slow(v)

fn __to_s_slow(v) (i64) i64
  Tungsten.noinline!
  if __wv_is_double?(v)
    return __f64_to_s_fast(__wv_unbox_f64(v))
  if __wv_is_bigint?(v)
    return w_bigint_to_s_extern(v)
  if __wv_is_class?(v)
    nm = ptr_load_u64(v & -16) ## i64
    return w_string(nm)
  dom_s = ccall_nobox("w_rt_domain_to_s", v) ## i64
  if dom_s != 4
    return dom_s
  if __wv_is_instance?(v)
    return ccall_nobox("w_rt_fallback_to_s", v) ## i64
  if __wv_is_array?(v)
    ap = __wv_arr_ptr(v)
    am = WArrayMetaView.at(ap)
    sb = w_strbuf_new(__wv_box_int(128))
    w_strbuf_append(sb, w_string_lit_sso(0x5B, 1))
    n = am$size ## i64
    i = 0
    while i < n
      if i > 0
        w_strbuf_append(sb, w_string_lit_sso(0x202C, 2))
      elt = am$ebits == 65 ? (ptr_load_u64(am$slots ## i64, ((am$start ## i64) + i) << 3) ## i64) : w_rt_array_slot_load_decoded(ap, i)
      w_strbuf_append(sb, w_to_s(elt))
      i += 1
    w_strbuf_append(sb, w_string_lit_sso(0x5D, 1))
    return w_strbuf_to_s(sb)
  if __wv_is_hash?(v)
    hm = WHashMetaView.at(v & -16)
    sb = w_strbuf_new(__wv_box_int(256))
    w_strbuf_append(sb, w_string_lit_sso(0x7B, 1))
    used = hm$used ## i64
    first = true
    i = 0
    while i < used
      k = ptr_load_u64(hm$keys ## i64, i << 3) ## i64
      if k != 4
        if !first
          w_strbuf_append(sb, w_string_lit_sso(0x202C, 2))
        w_strbuf_append(sb, w_to_s(k))
        w_strbuf_append(sb, w_string_lit_sso(0x203A, 2))
        w_strbuf_append(sb, w_to_s(ptr_load_u64(hm$values ## i64, i << 3) ## i64))
        first = false
      i += 1
    w_strbuf_append(sb, w_string_lit_sso(0x7D, 1))
    return w_strbuf_to_s(sb)
  ccall_nobox("w_rt_fallback_to_s", v) ## i64

fn __append_hex16(sb, val) (i64, u64) i64
  buf = malloc(24) ## i64
  raw_store_u8(buf, 0, 91)  # '['
  raw_store_u8(buf, 1, 48)  # '0'
  raw_store_u8(buf, 2, 120) # 'x'
  i = 0
  while i < 16
    nib = (val >> ((15 - i) << 2)) & 15
    raw_store_u8(buf, 3 + i, (nib < 10 ? (nib + 48) : (nib + 55)) ## i64)
    i += 1
  raw_store_u8(buf, 19, 93) # ']'
  raw_store_u8(buf, 20, 32) # ' '
  w_strbuf_append(sb, w_rt_string_n_known_ascii(buf, 21, 1))
  free(buf)
  sb

fn w_inspect_s(v) (i64) i64
  Tungsten.export!("w_inspect_s")
  sb = w_strbuf_new(__wv_box_int(96))
  __append_hex16(sb, v ## u64)
  if v == 0
    w_strbuf_append(sb, w_string_lit_sso(0x6C696E, 3))
  elsif v == 1
    w_strbuf_append(sb, w_string_lit_sso(0x65736C6166, 5))
  elsif v == 2
    w_strbuf_append(sb, w_string_lit_sso(0x65757274, 4))
  elsif __wv_is_int?(v)
    w_strbuf_append(sb, w_string_lit_sso(0x28746E69, 4)) # "int("
    w_strbuf_append(sb, w_int_to_s_fast(__wv_as_int(v)))
    w_strbuf_append(sb, w_string_lit_sso(0x29, 1))
  elsif __wv_is_symbol?(v)
    w_strbuf_append(sb, w_rt_string_from_u64x2(0x3A286C6F626D7973, 0, 8)) # "symbol(:"
    w_strbuf_append(sb, v & -2)
    w_strbuf_append(sb, w_string_lit_sso(0x29, 1))
  elsif __wv_is_string?(v) || __wv_is_rope?(v)
    w_strbuf_append(sb, w_rt_string_from_u64x2(0x2228676E69727473, 0, 8)) # "string(\""
    w_strbuf_append(sb, w_string_slice_raw(v, 0, 40))
    w_strbuf_append(sb, w_string_lit_sso(0x2922, 2)) # "\")"
  else
    w_strbuf_append(sb, w_type_name(v))
  w_strbuf_to_s(sb)

fn w_inspect(v) (i64) i64
  Tungsten.export!("w_inspect", "void")
  s = w_inspect_s(v)
  w_eputs(s)
  0

fn w_string_trim_ascii(v, left_p, right_p) (i64, i64, i64) i64
  Tungsten.export!("w_string_trim_ascii", "i64(i64,i32,i32)")
  __addr_p = stack_alloc(8)
  __addr_sso_b = stack_alloc(8)
  if __wv_is_rope?(v)
    v = w_rope_flatten(v)
  if !__wv_is_stringy?(v)
    return v
  sso_b = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sso_b, sso_b ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  n = __str_ptr_len_fast(v, ((v ## u64) >> 1) & 7, __addr_sso_b, __addr_p)
  sso_b = ptr_load_u64(__addr_sso_b)
  p = ptr_load_u64(__addr_p) ## i64
  lo = 0
  hi = n
  if left_p != 0
    while lo < hi
      c = raw_load_u8(p, lo)
      if c != 32 && (c < 9 || c > 13)
        break
      lo += 1
  if right_p != 0
    while hi > lo
      c = raw_load_u8(p, hi - 1)
      if c != 32 && (c < 9 || c > 13)
        break
      hi -= 1
  if lo == 0 && hi == n && __wv_is_string?(v)
    return v
  w_rt_string_n(p + lo, hi - lo)

# ---- Arguments of the text methods ----
#
# `text.index(x)` and its relatives search for text. Three kinds of argument
# are accepted: text (a String, a Symbol, a Char), and a Regex, which answers
# for itself with the text as its argument: `text.index(/b/, 2)` is
# `/b/.index(text, 2)`. Anything else is a TypeError. Reading the bits of a
# number, nil or an object as the bits of a String gave wrong answers.

fn __wv_is_pattern?(v) (i64) bool
  Tungsten.noinline!
  __wv_is_instance?(v) && w_type_name(v) == wvalue_bits("Regex")

# `no implicit conversion of Int into String`
fn w_text_type_error(v, wanted) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  if w_exception_wants_error() == 0
    return w_raise(0)
  msg = w_str_concat(w_str_concat(wvalue_bits("no implicit conversion of "), w_type_name(v)), w_str_concat(wvalue_bits(" into "), wanted))
  w_raise_error_value(wvalue_bits("TypeError"), msg)

# The flat String in an argument that has to be text.
fn w_text_argument(v) (i64) i64
  Tungsten.export!("w_text_argument")
  if __wv_is_stringy?(v)
    return v & -2
  if __wv_is_rope?(v)
    return w_rope_flatten(v)
  if w_type_name(v) == wvalue_bits("Char")
    return w_to_s(v)
  w_text_type_error(v, wvalue_bits("String"))

# `text.name(arg, rest)` for an argument that is not a String: the answer of a
# pattern, or -1 when the argument is text after all.
fn __ask_pattern(text, name, arg, rest, argc) (i64, i64, i64, i64, i64) i64
  Tungsten.noinline!
  if !__wv_is_pattern?(arg)
    return -1
  slots = stack_alloc(16)
  ptr_store_u64(slots, 0, text ## u64)
  ptr_store_u64(slots, 8, rest ## u64)
  w_method_call_fast(arg, w_str_to_sym(name), slots, argc)

# An index or a length: an integer, or a Float cut to one.
fn __text_position(v) (i64) i64
  if __wv_is_int?(v)
    return __wv_as_int(v)
  if __wv_is_double?(v) || __wv_is_bigint?(v)
    n = __wv_is_double?(v) ? w_float_to_int(v) : v
    # Past the end of every text, on either side.
    return __wv_is_int?(n) ? __wv_as_int(n) : (w_lt(n, __wv_box_int(0)) == 2 ? -0x4000_0000_0000 : 0x4000_0000_0000)
  w_text_type_error(v, wvalue_bits("Int"))
  0

# `text[x]` and `text.slice(x)`: the character at a position, the characters of
# a range, the first match of a pattern, or a piece of text if it is in there.
fn w_string_pick(recv, x) (i64, i64) i64
  if __wv_is_int?(x)
    return w_string_idx_raw(recv, __wv_as_int(x))
  if __index_is_range?(x)
    return __slice_by_range(recv, x)
  found = __ask_pattern(recv, wvalue_bits("slice"), x, 0, 1) ## i64
  if found != -1
    return found
  if __wv_is_stringy?(x) || __wv_is_rope?(x)
    return w_string_index(recv, x, 0) == 0 ? 0 : w_text_argument(x)
  w_string_idx_raw(recv, __text_position(x))

fn w_string_index(recv, needle_v, offset_v) (i64, i64, i64) i64
  Tungsten.export!("w_string_index")
  __addr_np = stack_alloc(8)
  __addr_sb_a = stack_alloc(8)
  __addr_sb_b = stack_alloc(8)
  __addr_sp = stack_alloc(8)
  if __wv_is_rope?(recv)
    recv = w_rope_flatten(recv)
  if !__wv_is_stringy?(needle_v)
    found = __ask_pattern(recv, wvalue_bits("index"), needle_v, offset_v, offset_v == 0 ? 1 : 2) ## i64
    if found != -1
      return found
    needle_v = w_text_argument(needle_v)
  sb_a = 0 ## u64
  sb_b = 0 ## u64
  sp = 0
  np = 0
  ptr_store_u64(__addr_sb_a, sb_a ## u64)
  ptr_store_u64(__addr_sp, sp ## u64)
  slen = __str_ptr_len_fast(recv, ((recv ## u64) >> 1) & 7, __addr_sb_a, __addr_sp)
  sb_a = ptr_load_u64(__addr_sb_a)
  sp = ptr_load_u64(__addr_sp) ## i64
  ptr_store_u64(__addr_sb_b, sb_b ## u64)
  ptr_store_u64(__addr_np, np ## u64)
  nlen = __str_ptr_len_fast(needle_v, ((needle_v ## u64) >> 1) & 7, __addr_sb_b, __addr_np)
  sb_b = ptr_load_u64(__addr_sb_b)
  np = ptr_load_u64(__addr_np) ## i64
  off = offset_v == 0 ? 0 : __text_position(offset_v)
  if off < 0
    off += slen
  if off < 0 || off > slen
    return 0
  if nlen == 0
    return __wv_box_int(off)
  if nlen > slen - off
    return 0
  c0 = raw_load_u8(np) ## i32
  cur = off
  limit = slen - nlen
  while cur <= limit
    hit = memchr(sp + cur, c0, limit - cur + 1) ## i64
    if hit == 0
      return 0
    idx = hit - sp
    if nlen == 1 || memcmp(hit + 1, np + 1, nlen - 1) == 0
      return __wv_box_int(idx)
    cur = idx + 1
  0

fn w_string_rindex(recv, needle_v, offset_v) (i64, i64, i64) i64
  Tungsten.export!("w_string_rindex")
  __addr_np = stack_alloc(8)
  __addr_sb_a = stack_alloc(8)
  __addr_sb_b = stack_alloc(8)
  __addr_sp = stack_alloc(8)
  if __wv_is_rope?(recv)
    recv = w_rope_flatten(recv)
  if !__wv_is_stringy?(needle_v)
    found = __ask_pattern(recv, wvalue_bits("rindex"), needle_v, offset_v, offset_v == 0 ? 1 : 2) ## i64
    if found != -1
      return found
    needle_v = w_text_argument(needle_v)
  sb_a = 0 ## u64
  sb_b = 0 ## u64
  sp = 0
  np = 0
  ptr_store_u64(__addr_sb_a, sb_a ## u64)
  ptr_store_u64(__addr_sp, sp ## u64)
  slen = __str_ptr_len_fast(recv, ((recv ## u64) >> 1) & 7, __addr_sb_a, __addr_sp)
  sb_a = ptr_load_u64(__addr_sb_a)
  sp = ptr_load_u64(__addr_sp) ## i64
  ptr_store_u64(__addr_sb_b, sb_b ## u64)
  ptr_store_u64(__addr_np, np ## u64)
  nlen = __str_ptr_len_fast(needle_v, ((needle_v ## u64) >> 1) & 7, __addr_sb_b, __addr_np)
  sb_b = ptr_load_u64(__addr_sb_b)
  np = ptr_load_u64(__addr_np) ## i64
  max_pos = slen - nlen
  if max_pos < 0
    return 0
  if offset_v != 0
    off = w_to_i64(offset_v)
    if off < 0
      off += slen
    if off < 0
      return 0
    if off < max_pos
      max_pos = off
  if nlen == 0
    return __wv_box_int(max_pos)
  c0 = raw_load_u8(np)
  i = max_pos
  while i >= 0
    if raw_load_u8(sp, i) == c0 && (nlen == 1 || memcmp(sp + i + 1, np + 1, nlen - 1) == 0)
      return __wv_box_int(i)
    i -= 1
  0

fn w_string_count(recv, needle_v) (i64, i64) i64
  Tungsten.export!("w_string_count")
  __addr_np = stack_alloc(8)
  __addr_sb_a = stack_alloc(8)
  __addr_sb_b = stack_alloc(8)
  __addr_sp = stack_alloc(8)
  if __wv_is_rope?(recv)
    recv = w_rope_flatten(recv)
  if !__wv_is_stringy?(needle_v)
    found = __ask_pattern(recv, wvalue_bits("count"), needle_v, 0, 1) ## i64
    if found != -1
      return found
    needle_v = w_text_argument(needle_v)
  sb_a = 0 ## u64
  sb_b = 0 ## u64
  sp = 0
  np = 0
  ptr_store_u64(__addr_sb_a, sb_a ## u64)
  ptr_store_u64(__addr_sp, sp ## u64)
  slen = __str_ptr_len_fast(recv, ((recv ## u64) >> 1) & 7, __addr_sb_a, __addr_sp)
  sb_a = ptr_load_u64(__addr_sb_a)
  sp = ptr_load_u64(__addr_sp) ## i64
  ptr_store_u64(__addr_sb_b, sb_b ## u64)
  ptr_store_u64(__addr_np, np ## u64)
  nlen = __str_ptr_len_fast(needle_v, ((needle_v ## u64) >> 1) & 7, __addr_sb_b, __addr_np)
  sb_b = ptr_load_u64(__addr_sb_b)
  np = ptr_load_u64(__addr_np) ## i64
  if nlen <= 0 || nlen > slen
    return __wv_box_int(0)
  cnt = 0
  c0 = raw_load_u8(np) ## i32
  cur = 0
  limit = slen - nlen
  while cur <= limit
    hit = memchr(sp + cur, c0, limit - cur + 1) ## i64
    if hit == 0
      break
    idx = hit - sp
    if nlen == 1 || memcmp(hit + 1, np + 1, nlen - 1) == 0
      cnt += 1
      cur = idx + nlen
    else
      cur = idx + 1
  __wv_box_int(cnt)

fn w_string_bytes_view(text) (i64) i64
  Tungsten.export!("w_string_bytes_view")
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  if __wv_is_rope?(text)
    text = w_rope_flatten(text)
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  n = __str_ptr_len_fast(text, ((text ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  out = w_bytes_new(n)
  if n > 0
    am = WArrayMetaView.at(__wv_arr_ptr(out))
    memcpy(am$slots ## i64, p, n)
  out

fn w_string_idx_raw(r_in, idx_in) (i64, i64) i64
  Tungsten.export!("w_string_idx_raw")
  r = __wv_is_rope?(r_in) ? w_rope_flatten(r_in) : r_in
  idx = idx_in
  if __wv_is_stringy?(r)
    mode = ((r ## u64) >> 1) & 7
    if mode <= 5 && ((r ## u64) & 0x0000_0808_0808_0800) == 0
      len = mode ## i64
      if idx < 0
        idx += len
      if (idx ## u64) >= (len ## u64)
        return 0
      lane = ((r ## u64) >> ((idx ## u64) << 3)) & 0xFF0
      return (0xFFF9_0000_0000_0002 | lane) ## i64
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  len = __str_ptr_len_fast(r, ((r ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  if w_rt_bytes_ascii_p(p, len) != 0
    if idx < 0
      idx += len
    if idx < 0 || idx >= len
      return 0
    return __box_sso_ptr(p + idx, 1)
  if idx < 0
    cnt = 0
    pos = 0
    while pos < len
      b = raw_load_u8(p, pos)
      w = b >= 0xF0 ? 4 : (b >= 0xE0 ? 3 : (b >= 0xC0 ? 2 : 1))
      if pos + w > len
        w = 1
      pos += w
      cnt += 1
    idx += cnt
  if idx < 0
    return 0
  cur = 0
  pos = 0
  while pos < len && cur < idx
    b = raw_load_u8(p, pos)
    w = b >= 0xF0 ? 4 : (b >= 0xE0 ? 3 : (b >= 0xC0 ? 2 : 1))
    if pos + w > len
      w = 1
    pos += w
    cur += 1
  if pos >= len || cur != idx
    return 0
  b = raw_load_u8(p, pos)
  w = b >= 0xF0 ? 4 : (b >= 0xE0 ? 3 : (b >= 0xC0 ? 2 : 1))
  if pos + w > len
    w = len - pos
  __box_sso_ptr(p + pos, w)

fn w_string_repeat(recv, count_v) (i64, i64) i64
  Tungsten.export!("w_string_repeat")
  r = __wv_is_rope?(recv) ? w_rope_flatten(recv) : recv
  n = w_to_i64(count_v)
  if n < 0
    w_raise_cstr_msg("ArgumentError: repeat count must be non-negative")
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  slen = __str_ptr_len_fast(r, ((r ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  if n == 0 || slen == 0
    return 0xFFF9_0000_0000_0000
  total = slen * n
  buf = malloc(total + 1) ## i64
  __str_repeat_bytes(buf, p, slen, total)
  raw_store_u8(buf, total, 0)
  w_rt_string_take(buf, total)

fn w_int_to_str_base_boxed(r, base_v) (i64, i64) i64
  Tungsten.export!("w_int_to_str_base_boxed")
  n = __wv_as_int(r)
  base = __wv_as_int(base_v)
  if base < 2 || base > 36
    w_raise_cstr_msg("ArgumentError: to_s base must be between 2 and 36")
  tmp = stack_alloc(72)
  out = stack_alloc(72)
  pos = 0
  mag = (n < 0 ? ((0 ## u64) - (n ## u64)) : (n ## u64))
  b_u = base ## u64
  while true
    rem = (mag % b_u) ## i64
    ch = rem < 10 ? (48 + rem) : (87 + rem)
    raw_store_u8(tmp, pos, ch)
    pos += 1
    mag = mag / b_u
    if mag == 0
      break
  if n < 0
    raw_store_u8(tmp, pos, 45)
    pos += 1
  i = 0
  while i < pos
    raw_store_u8(out, i, raw_load_u8(tmp, pos - 1 - i))
    i += 1
  raw_store_u8(out, pos, 0)
  w_rt_string_n_known_ascii(out, pos, 1)

# The first invalid byte sees no carry or borrow from preceding
# digits. Its high bit is set by one of the two range checks.
fn __str_decimal_mask(x) (u64) u64
  Tungsten.alwaysinline!
  ((x - 0x3030_3030_3030_3030) | (x + 0x4646_4646_4646_4646)) & 0x8080_8080_8080_8080

fn __str_decimal_errors(p) (i64) u64
  Tungsten.alwaysinline!
  __str_decimal_mask(raw_load_u64(p, 0) ## u64)

# Eight validated ASCII digits in little-endian byte order. Multiply
# alternate pairs in parallel. The low word sums to at most 9999, so
# the high word holds the weighted sum without any incoming carry.
fn __str_decimal_eight(word) (u64) u64
  Tungsten.alwaysinline!
  x = word & 0x0F0F_0F0F_0F0F_0F0F
  # Each odd byte of the product is ten times the previous
  # digit plus this one. No pair exceeds 99, so no byte carries.
  pairs = x * 2561
  even = (pairs >> 8) & 0x0000_00FF_0000_00FF
  odd = (pairs >> 24) & 0x0000_00FF_0000_00FF
  ((even * 0x000F_4240_0000_0064 + odd * 0x0000_2710_0000_0001) ## u64) >> 32

# String#to_i stops at the first non-digit, including an underscore.
# Unlike the literal reader it can pass a contiguous span to the parser.
fn __str_decimal_integer(start, limit, neg) (i64 i64 i64) i64
  cur = start
  if limit - cur <= 18
    v = 0 ## i64
    # Every 18-digit magnitude fits in i64. Consume complete groups
    # from the validated words and resume bytewise at the first miss.
    while limit - cur >= 8
      word = raw_load_u64(cur, 0) ## u64
      if __str_decimal_mask(word) != 0
        break
      v = v * 100000000 + (__str_decimal_eight(word) ## i64)
      cur += 8
    while cur < limit
      d = raw_load_u8(cur) - 48
      if d < 0 || d > 9
        break
      v = v * 10 + d
      cur += 1
    return w_int(neg != 0 ? (0 - v) : v)
  while limit - cur >= 32
    lo = __str_decimal_errors(cur) | __str_decimal_errors(cur + 8)
    hi = __str_decimal_errors(cur + 16) | __str_decimal_errors(cur + 24)
    if (lo | hi) != 0
      break
    cur += 32
  # Either fewer than 32 bytes remain or the next block has a
  # non-digit. At most one full half-block can still be valid.
  if limit - cur >= 16 && (__str_decimal_errors(cur) | __str_decimal_errors(cur + 8)) == 0
    cur += 16
  if limit - cur >= 8 && __str_decimal_errors(cur) == 0
    cur += 8
  # Validate a short suffix with a final overlapping load. At least
  # 19 bytes are available. On a miss retain prefix semantics below.
  if limit - cur < 8 && (limit == cur || __str_decimal_errors(limit - 8) == 0)
    cur = limit
  while cur < limit
    c = raw_load_u8(cur)
    if c < 48 || c > 57
      break
    cur += 1
  if cur == start
    return __wv_box_int(0)
  ccall_nobox("w_rt_bigint_from_dec_digits", start, cur - start, neg) ## i64

fn w_string_to_i_base(r_in, base) (i64, i64) i64
  r = __wv_is_rope?(r_in) ? w_rope_flatten(r_in) : r_in
  if !__wv_is_stringy?(r)
    return __wv_box_int(0)
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  slen = __str_ptr_len_fast(r, ((r ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  cur = p
  end_p = p + slen
  while cur < end_p
    c = raw_load_u8(cur)
    if c != 32 && (c < 9 || c > 13)
      break
    cur += 1
  neg = false
  if cur < end_p
    c = raw_load_u8(cur)
    if c == 45
      neg = true
      cur += 1
    elsif c == 43
      cur += 1
  if base == 10
    return __str_decimal_integer(cur, end_p, neg ? 1 : 0)
  if base == 16 && cur + 1 < end_p && raw_load_u8(cur) == 48
    nx = raw_load_u8(cur, 1)
    if nx == 120 || nx == 88
      cur += 2
  start_digits = cur
  acc = 0 ## u64
  nd = 0
  overflow = false
  b_u = base ## u64
  max_div = (0xFFFF_FFFF_FFFF_FFFF ## u64) / b_u
  while cur < end_p
    c = raw_load_u8(cur)
    d = -1
    if c >= 48 && c <= 57
      d = c - 48
    elsif c >= 97 && c <= 122
      d = c - 87
    elsif c >= 65 && c <= 90
      d = c - 55
    if d < 0 || d >= base
      break
    du = d ## u64
    if !overflow
      if acc > max_div || (acc == max_div && du > ((0xFFFF_FFFF_FFFF_FFFF ## u64) - acc * b_u))
        overflow = true
      else
        acc = acc * b_u + du
    nd += 1
    cur += 1
  if nd == 0
    return __wv_box_int(0)
  if overflow || (neg && acc > (0x8000_0000_0000_0000 ## u64))
    res_bi = __wv_box_int(0)
    base_wv = __wv_box_int(base)
    p2 = start_digits
    while p2 < cur
      c2 = raw_load_u8(p2)
      d2 = c2 >= 48 && c2 <= 57 ? (c2 - 48) : (c2 >= 97 ? (c2 - 87) : (c2 - 55))
      res_bi = ccall_nobox("w_add", ccall_nobox("w_mul", res_bi, base_wv), __wv_box_int(d2))
      p2 += 1
    return neg ? ccall_nobox("w_neg", res_bi) : res_bi
  if neg
    return w_int(((0 ## u64) - acc) ## i64)
  w_u64(acc)

fn w_string_to_i_direct(r) (i64) i64
  Tungsten.export!("w_string_to_i_direct")
  # Plain heap strings beginning with a decimal digit can go
  # straight to the digit scanner. Other representations, signs
  # and leading whitespace retain the general prefix parser.
  if ((r ## u64) & 0xFFFF_0000_0000_000F) == 0xFFF9_0000_0000_000E
    ws = r & 0x0000_FFFF_FFFF_FFF0
    n = (WStringMetaView.at(ws)$len_flags & 0x7FFF_FFFF) ## i64
    if n > 0 && ((raw_load_u8(ws, 16) - 48) ## u64) < 10
      return __str_decimal_integer(ws + 16, ws + 16 + n, 0)
  w_string_to_i_base(r, 10)

fn w_string_to_f_direct(r_in) (i64) i64
  Tungsten.export!("w_string_to_f_direct")
  r = __wv_is_rope?(r_in) ? w_rope_flatten(r_in) : r_in
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  slen = __str_ptr_len_fast(r, ((r ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  tmp = strndup(p, slen)
  d = strtod(tmp, 0)
  free(tmp)
  __wv_box_f64(d)

fn w_rt_string_ascii_p(v) (i64) i64
  Tungsten.export!("w_rt_string_ascii_p", "i32(i64)")
  Tungsten.inline!
  if __wv_is_rope?(v)
    v = w_rope_flatten(v)
  if !__wv_is_stringy?(v)
    return 0
  mode = ((v ## u64) >> 1) & 7
  if mode <= 5
    return (((v ## u64) >> 4) & 0x8080_8080_80) == 0 ? 1 : 0
  if mode == 6
    slot = __rt_slab_base(0) + ((((v ## u64) >> 4) & 0xFF_FFFF) << 5)
    return (raw_load_u8(slot ## i64, 0) & 8) != 0 ? 1 : 0
  ws = v & 0x0000_FFFF_FFFF_FFF0
  (WStringMetaView.at(ws)$len_flags >> 31) != 0 ? 1 : 0

fn w_string_is_ascii(v) (i64) i64
  Tungsten.export!("w_string_is_ascii")
  w_rt_string_ascii_p(v)

fn w_stringy_c_length(v) (i64) i64
  Tungsten.export!("w_stringy_c_length")
  if w_rt_string_ascii_p(v) != 0
    return w_string_byte_length(v)
  if __wv_is_rope?(v)
    v = w_rope_flatten(v)
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  ptr_store_u64(__addr_sb, 0)
  ptr_store_u64(__addr_p, 0)
  n = __str_ptr_len_fast(v, ((v ## u64) >> 1) & 7, __addr_sb, __addr_p)
  p = ptr_load_u64(__addr_p) ## i64
  cnt = 0
  i = 0
  while i < n
    if (raw_load_u8(p, i) & 0xC0) != 0x80
      cnt += 1
    i += 1
  cnt

fn w_string_content_equal(a_in, b_in) (i64, i64) i64
  Tungsten.export!("w_string_content_equal")
  a = __wv_is_rope?(a_in) ? w_rope_flatten(a_in) : a_in
  b = __wv_is_rope?(b_in) ? w_rope_flatten(b_in) : b_in
  if !__wv_is_stringy?(a) || !__wv_is_stringy?(b)
    return 1
  if (a & -2) == (b & -2)
    return 2
  __addr_pa = stack_alloc(8)
  __addr_pb = stack_alloc(8)
  __addr_sba = stack_alloc(8)
  __addr_sbb = stack_alloc(8)
  ptr_store_u64(__addr_sba, 0)
  ptr_store_u64(__addr_pa, 0)
  na = __str_ptr_len_fast(a, ((a ## u64) >> 1) & 7, __addr_sba, __addr_pa)
  ptr_store_u64(__addr_sbb, 0)
  ptr_store_u64(__addr_pb, 0)
  nb = __str_ptr_len_fast(b, ((b ## u64) >> 1) & 7, __addr_sbb, __addr_pb)
  if na != nb
    return 1
  if na == 0
    return 2
  memcmp(ptr_load_u64(__addr_pa) ## i64, ptr_load_u64(__addr_pb) ## i64, na) == 0 ? 2 : 1

fn w_int_to_hex_str(v_in) (i64) i64
  Tungsten.export!("w_int_to_hex_str")
  u = v_in ## u64
  buf = stack_alloc(24)
  pos = 16
  while pos > 0
    pos -= 1
    nib = (u & 15) ## i64
    ch = nib < 10 ? (48 + nib) : (87 + nib)
    raw_store_u8(buf, pos, ch)
    u = u >> 4
  raw_store_u8(buf, 16, 0)
  w_rt_string_n_known_ascii(buf, 16, 1)

fn w_sso_idx(r, idx) (i64, i64) i64
  Tungsten.export!("w_sso_idx")
  w_string_idx_raw(r, idx)

fn w_string_from_byte(b_v) (i64) i64
  Tungsten.export!("w_string_from_byte")
  b = w_to_i64(b_v) & 255
  (0xFFF9_0000_0000_0002 | ((b ## u64) << 4)) ## i64

fn w_string_from_codepoint(cp_v) (i64) i64
  Tungsten.export!("w_string_from_codepoint")
  cp = w_to_i64(cp_v)
  if cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)
    w_raise_cstr_msg("RangeError: invalid Unicode codepoint")
  if cp < 128
    return (0xFFF9_0000_0000_0002 | ((cp ## u64) << 4)) ## i64
  buf = stack_alloc(8)
  if cp <= 0x7FF
    raw_store_u8(buf, 0, 0xC0 | (cp >> 6))
    raw_store_u8(buf, 1, 0x80 | (cp & 0x3F))
    return __rt_box_inline_str(buf, 2)
  if cp <= 0xFFFF
    raw_store_u8(buf, 0, 0xE0 | (cp >> 12))
    raw_store_u8(buf, 1, 0x80 | ((cp >> 6) & 0x3F))
    raw_store_u8(buf, 2, 0x80 | (cp & 0x3F))
    return __rt_box_inline_str(buf, 3)
  raw_store_u8(buf, 0, 0xF0 | (cp >> 18))
  raw_store_u8(buf, 1, 0x80 | ((cp >> 12) & 0x3F))
  raw_store_u8(buf, 2, 0x80 | ((cp >> 6) & 0x3F))
  raw_store_u8(buf, 3, 0x80 | (cp & 0x3F))
  __rt_box_inline_str(buf, 4)

fn __string_from_code_span(data, n, start_in, len_in) (i64, i64, i64, i64) i64
  st = start_in < 0 ? 0 : start_in
  ln = len_in
  if st >= n || ln <= 0
    return 0xFFF9_0000_0000_0000
  if st + ln > n
    ln = n - st
  if ln <= 5
    v = (0xFFF9_0000_0000_0000 ## u64) | ((ln ## u64) << 1)
    all_cp = 0 ## u64
    k = 0
    while k < ln
      raw_c = ptr_load_u64(data, (st + k) << 3)
      cp = (raw_c >> 25) & 0x1FFFFF
      all_cp |= cp
      v |= (cp & 0xFF) << ((4 + (k << 3)) ## u64)
      k += 1
    if all_cp < 0x80
      return v ## i64
  buf = malloc(ln * 4 + 1) ## i64
  pos = 0
  ascii = 1
  i = 0
  while i < ln
    raw_c = ptr_load_u64(data, (st + i) << 3)
    cp = ((raw_c >> 25) & 0x1FFFFF) ## i64
    if cp < 128
      raw_store_u8(buf, pos, cp)
      pos += 1
    elsif cp <= 0x7FF
      ascii = 0
      raw_store_u8(buf, pos, 0xC0 | (cp >> 6))
      raw_store_u8(buf, pos + 1, 0x80 | (cp & 0x3F))
      pos += 2
    elsif cp <= 0xFFFF
      ascii = 0
      raw_store_u8(buf, pos, 0xE0 | (cp >> 12))
      raw_store_u8(buf, pos + 1, 0x80 | ((cp >> 6) & 0x3F))
      raw_store_u8(buf, pos + 2, 0x80 | (cp & 0x3F))
      pos += 3
    else
      ascii = 0
      raw_store_u8(buf, pos, 0xF0 | (cp >> 18))
      raw_store_u8(buf, pos + 1, 0x80 | ((cp >> 12) & 0x3F))
      raw_store_u8(buf, pos + 2, 0x80 | ((cp >> 6) & 0x3F))
      raw_store_u8(buf, pos + 3, 0x80 | (cp & 0x3F))
      pos += 4
    i += 1
  raw_store_u8(buf, pos, 0)
  res = w_rt_string_n_known_ascii(buf, pos, ascii)
  free(buf)
  res

fn __str_ascii_delete(recv_in, set_in) (i64, i64) i64
  recv = __wv_is_rope?(recv_in) ? w_rope_flatten(recv_in) : recv_in
  set_v = __wv_is_rope?(set_in) ? w_rope_flatten(set_in) : set_in
  sp_out = stack_alloc(8)
  sb_buf = stack_alloc(8)
  ptr_store_u64(sb_buf, 0)
  ptr_store_u64(sp_out, 0)
  str_len = __str_ptr_len_fast(recv, ((recv ## u64) >> 1) & 7, sb_buf, sp_out)
  set_out = stack_alloc(8)
  set_buf = stack_alloc(8)
  ptr_store_u64(set_buf, 0)
  ptr_store_u64(set_out, 0)
  set_len = __str_ptr_len_fast(set_v, ((set_v ## u64) >> 1) & 7, set_buf, set_out)
  if str_len == 0 || set_len == 0
    return recv & -2
  str_p = ptr_load_u64(sp_out) ## i64
  set_p = ptr_load_u64(set_out) ## i64
  has = stack_alloc(256)
  memset(has, 0, 256)
  k = 0
  while k < set_len
    raw_store_u8(has, raw_load_u8(set_p, k) ## i64, 1)
    k += 1
  s_out = stack_alloc(256)
  dst = str_len < 256 ? s_out : (malloc(str_len + 1) ## i64)
  w = 0
  i = 0
  while i < str_len
    b = raw_load_u8(str_p, i) ## i64
    if raw_load_u8(has, b) == 0
      raw_store_u8(dst, w, b ## u8)
      w += 1
    i += 1
  if w == str_len
    if dst != s_out
      free(dst)
    return recv & -2
  raw_store_u8(dst, w, 0)
  res = w_rt_string_n_known_ascii(dst, w, 1)
  if dst != s_out
    free(dst)
  res

fn __str_ascii_squeeze_set(recv_in, set_in) (i64, i64) i64
  recv = __wv_is_rope?(recv_in) ? w_rope_flatten(recv_in) : recv_in
  set_v = __wv_is_rope?(set_in) ? w_rope_flatten(set_in) : set_in
  sp_out = stack_alloc(8)
  sb_buf = stack_alloc(8)
  ptr_store_u64(sb_buf, 0)
  ptr_store_u64(sp_out, 0)
  str_len = __str_ptr_len_fast(recv, ((recv ## u64) >> 1) & 7, sb_buf, sp_out)
  set_out = stack_alloc(8)
  set_buf = stack_alloc(8)
  ptr_store_u64(set_buf, 0)
  ptr_store_u64(set_out, 0)
  set_len = __str_ptr_len_fast(set_v, ((set_v ## u64) >> 1) & 7, set_buf, set_out)
  if str_len <= 1 || set_len == 0
    return recv & -2
  str_p = ptr_load_u64(sp_out) ## i64
  set_p = ptr_load_u64(set_out) ## i64
  has = stack_alloc(256)
  memset(has, 0, 256)
  k = 0
  while k < set_len
    raw_store_u8(has, raw_load_u8(set_p, k) ## i64, 1)
    k += 1
  s_out = stack_alloc(256)
  dst = str_len < 256 ? s_out : (malloc(str_len + 1) ## i64)
  w = 0
  prev = -1
  i = 0
  while i < str_len
    b = raw_load_u8(str_p, i) ## i64
    if !(b == prev && raw_load_u8(has, b) != 0)
      raw_store_u8(dst, w, b ## u8)
      w += 1
      prev = b
    i += 1
  if w == str_len
    if dst != s_out
      free(dst)
    return recv & -2
  raw_store_u8(dst, w, 0)
  res = w_rt_string_n_known_ascii(dst, w, 1)
  if dst != s_out
    free(dst)
  res

fn __str_ascii_tr(recv_in, from_in, to_in) (i64, i64, i64) i64
  recv = __wv_is_rope?(recv_in) ? w_rope_flatten(recv_in) : recv_in
  from_v = __wv_is_rope?(from_in) ? w_rope_flatten(from_in) : from_in
  to_v = __wv_is_rope?(to_in) ? w_rope_flatten(to_in) : to_in
  sp_out = stack_alloc(8)
  sb_buf = stack_alloc(8)
  ptr_store_u64(sb_buf, 0)
  ptr_store_u64(sp_out, 0)
  str_len = __str_ptr_len_fast(recv, ((recv ## u64) >> 1) & 7, sb_buf, sp_out)
  fp_out = stack_alloc(8)
  fb_buf = stack_alloc(8)
  ptr_store_u64(fb_buf, 0)
  ptr_store_u64(fp_out, 0)
  from_len = __str_ptr_len_fast(from_v, ((from_v ## u64) >> 1) & 7, fb_buf, fp_out)
  tp_out = stack_alloc(8)
  tb_buf = stack_alloc(8)
  ptr_store_u64(tb_buf, 0)
  ptr_store_u64(tp_out, 0)
  to_len = __str_ptr_len_fast(to_v, ((to_v ## u64) >> 1) & 7, tb_buf, tp_out)
  if str_len == 0 || from_len == 0
    return recv & -2
  if to_len == 0
    return __str_ascii_delete(recv, from_v)
  str_p = ptr_load_u64(sp_out) ## i64
  from_p = ptr_load_u64(fp_out) ## i64
  to_p = ptr_load_u64(tp_out) ## i64
  map = stack_alloc(256)
  c = 0
  while c < 256
    raw_store_u8(map, c, c ## u8)
    c += 1
  fi = from_len - 1
  while fi >= 0
    fb = raw_load_u8(from_p, fi) ## i64
    ti = fi < to_len ? fi : (to_len - 1)
    raw_store_u8(map, fb, raw_load_u8(to_p, ti))
    fi -= 1
  s_out = stack_alloc(256)
  dst = str_len < 256 ? s_out : (malloc(str_len + 1) ## i64)
  i = 0
  while i < str_len
    raw_store_u8(dst, i, raw_load_u8(map, raw_load_u8(str_p, i) ## i64))
    i += 1
  raw_store_u8(dst, str_len, 0)
  res = w_rt_string_n_known_ascii(dst, str_len, 1)
  if dst != s_out
    free(dst)
  res

fn __str_utf8_decode_u32(p, len, dst) (i64, i64, i64) i64
  off = 0
  n = 0
  while off < len
    b0 = raw_load_u8(p, off) ## i64
    cp = b0
    step = 1
    if b0 < 0x80
      cp = b0
    elsif (b0 & 0xE0) == 0xC0 && off + 1 < len
      cp = ((b0 & 0x1F) << 6) | ((raw_load_u8(p, off + 1) ## i64) & 0x3F)
      step = 2
    elsif (b0 & 0xF0) == 0xE0 && off + 2 < len
      cp = ((b0 & 0x0F) << 12) | (((raw_load_u8(p, off + 1) ## i64) & 0x3F) << 6) | ((raw_load_u8(p, off + 2) ## i64) & 0x3F)
      step = 3
    elsif (b0 & 0xF8) == 0xF0 && off + 3 < len
      cp = ((b0 & 0x07) << 18) | (((raw_load_u8(p, off + 1) ## i64) & 0x3F) << 12) | (((raw_load_u8(p, off + 2) ## i64) & 0x3F) << 6) | ((raw_load_u8(p, off + 3) ## i64) & 0x3F)
      step = 4
    else
      cp = 0xFFFD
    ptr_store_u64(dst, n << 3, cp ## u64)
    n += 1
    off += step
  n

fn __str_levenshtein(a_in, b_in) (i64, i64) i64
  if a_in == b_in
    return __wv_box_int(0)
  a_v = __wv_is_rope?(a_in) ? w_rope_flatten(a_in) : a_in
  b_v = __wv_is_rope?(b_in) ? w_rope_flatten(b_in) : b_in
  ap_out = stack_alloc(8)
  ab_buf = stack_alloc(8)
  ptr_store_u64(ab_buf, 0)
  ptr_store_u64(ap_out, 0)
  la = __str_ptr_len_fast(a_v, ((a_v ## u64) >> 1) & 7, ab_buf, ap_out)
  bp_out = stack_alloc(8)
  bb_buf = stack_alloc(8)
  ptr_store_u64(bb_buf, 0)
  ptr_store_u64(bp_out, 0)
  lb = __str_ptr_len_fast(b_v, ((b_v ## u64) >> 1) & 7, bb_buf, bp_out)
  sa = ptr_load_u64(ap_out) ## i64
  sb = ptr_load_u64(bp_out) ## i64
  if la == lb && (la == 0 || memcmp(sa, sb, la) == 0)
    return __wv_box_int(0)
  if w_rt_string_ascii_p(a_v) != 0 && w_rt_string_ascii_p(b_v) != 0
    while la > 0 && lb > 0 && raw_load_u8(sa, 0) == raw_load_u8(sb, 0)
      sa += 1
      sb += 1
      la -= 1
      lb -= 1
    while la > 0 && lb > 0 && raw_load_u8(sa, la - 1) == raw_load_u8(sb, lb - 1)
      la -= 1
      lb -= 1
    if la == 0
      return __wv_box_int(lb)
    if lb == 0
      return __wv_box_int(la)
    if lb > la
      ts = sa; sa = sb; sb = ts
      tl = la; la = lb; lb = tl
    srow = stack_alloc(2056)
    row = lb <= 256 ? srow : (malloc((lb + 1) << 3) ## i64)
    j = 0
    while j <= lb
      ptr_store_u64(row, j << 3, j ## u64)
      j += 1
    i = 0
    while i < la
      ca_b = raw_load_u8(sa, i) ## i64
      prev_diag = ptr_load_u64(row, 0) ## i64
      ptr_store_u64(row, 0, (i + 1) ## u64)
      j = 0
      while j < lb
        old_rj1 = ptr_load_u64(row, (j + 1) << 3) ## i64
        sub = prev_diag + (ca_b == (raw_load_u8(sb, j) ## i64) ? 0 : 1)
        ins = (ptr_load_u64(row, j << 3) ## i64) + 1
        del = old_rj1 + 1
        m = ins < del ? ins : del
        if sub < m
          m = sub
        ptr_store_u64(row, (j + 1) << 3, m ## u64)
        prev_diag = old_rj1
        j += 1
      i += 1
    ans = ptr_load_u64(row, lb << 3) ## i64
    if row != srow
      free(row)
    return __wv_box_int(ans)
  ca = malloc((la > 0 ? la : 1) << 3) ## i64
  cb = malloc((lb > 0 ? lb : 1) << 3) ## i64
  na = __str_utf8_decode_u32(sa, la, ca)
  nb = __str_utf8_decode_u32(sb, lb, cb)
  pa = 0
  while pa < na && pa < nb && ptr_load_u64(ca, pa << 3) == ptr_load_u64(cb, pa << 3)
    pa += 1
  while na > pa && nb > pa && ptr_load_u64(ca, (na - 1) << 3) == ptr_load_u64(cb, (nb - 1) << 3)
    na -= 1
    nb -= 1
  ma = na - pa
  mb = nb - pa
  if ma == 0 || mb == 0
    free(ca)
    free(cb)
    return __wv_box_int(ma + mb)
  ca_p = ca + (pa << 3)
  cb_p = cb + (pa << 3)
  if mb > ma
    tp = ca_p; ca_p = cb_p; cb_p = tp
    tl = ma; ma = mb; mb = tl
  row = malloc((mb + 1) << 3) ## i64
  j = 0
  while j <= mb
    ptr_store_u64(row, j << 3, j ## u64)
    j += 1
  i = 0
  while i < ma
    c_a = ptr_load_u64(ca_p, i << 3)
    prev_diag = ptr_load_u64(row, 0) ## i64
    ptr_store_u64(row, 0, (i + 1) ## u64)
    j = 0
    while j < mb
      old_rj1 = ptr_load_u64(row, (j + 1) << 3) ## i64
      sub = prev_diag + (c_a == ptr_load_u64(cb_p, j << 3) ? 0 : 1)
      ins = (ptr_load_u64(row, j << 3) ## i64) + 1
      del = old_rj1 + 1
      m = ins < del ? ins : del
      if sub < m
        m = sub
      ptr_store_u64(row, (j + 1) << 3, m ## u64)
      prev_diag = old_rj1
      j += 1
    i += 1
  ans = ptr_load_u64(row, mb << 3) ## i64
  free(row)
  free(ca)
  free(cb)
  __wv_box_int(ans)

fn w_string_from_codes(arr_v, start_v, len_v) (i64, i64, i64) i64
  Tungsten.export!("w_string_from_codes")
  if __wv_is_stringy?(arr_v) || __wv_is_rope?(arr_v)
    if __wv_is_stringy?(len_v) || __wv_is_rope?(len_v)
      return __str_ascii_tr(arr_v, start_v, len_v)
    op = __wv_as_int(len_v)
    if op == -1
      return __str_ascii_delete(arr_v, start_v)
    if op == -2
      return __str_ascii_squeeze_set(arr_v, start_v)
    if op == -3
      return __str_levenshtein(arr_v, start_v)
  if !__wv_is_array?(arr_v)
    return 0xFFF9_0000_0000_0000
  ap = __wv_arr_ptr(arr_v)
  am = WArrayMetaView.at(ap)
  n = am$size ## i64
  data = (am$slots ## i64) + ((am$start ## i64) << 3)
  if __wv_is_array?(start_v)
    sp = __wv_arr_ptr(start_v)
    sm = WArrayMetaView.at(sp)
    saved = (sm$slots ## i64) + ((sm$start ## i64) << 3)
    ncap = w_to_i64(len_v)
    out = w_array_new_uninit_sized(65, ncap)
    oa = WArrayMetaView.at(__wv_arr_ptr(out))
    oslots = (oa$slots ## i64) + ((oa$start ## i64) << 3)
    g = 0
    while g < ncap
      a = ptr_load_u64(saved, (g * 2) << 3) ## i64
      b = ptr_load_u64(saved, (g * 2 + 1) << 3) ## i64
      sv = (a >= 0 && b >= 0) ? __string_from_code_span(data, n, a, b - a) : 0
      ptr_store_u64(oslots, g << 3, sv ## u64)
      g += 1
    return out
  __string_from_code_span(data, n, w_to_i64(start_v), w_to_i64(len_v))

fn w_string_chars(r_in) (i64) i64
  Tungsten.export!("w_string_chars")
  r = __wv_is_rope?(r_in) ? w_rope_flatten(r_in) : r_in
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  ptr_store_u64(__addr_sb, 0)
  ptr_store_u64(__addr_p, 0)
  slen = __str_ptr_len_fast(r, ((r ## u64) >> 1) & 7, __addr_sb, __addr_p)
  if slen == 0
    return w_array_new_empty()
  p = ptr_load_u64(__addr_p) ## i64
  res = w_array_new(65, slen)
  ap = __wv_arr_ptr(res)
  slots = WArrayMetaView.at(ap)$slots ## i64
  if w_rt_string_ascii_p(r) != 0
    i = 0
    while i < slen
      ptr_store_u64(slots, i << 3, 0xFFF9_0000_0000_0002 | ((raw_load_u8(p, i) ## u64) << 4))
      i += 1
    WArrayMetaView.at(ap)$size = slen ## i32
    return res
  off = 0
  idx = 0
  while off < slen
    b0 = raw_load_u8(p, off)
    clen = b0 >= 0xF0 ? 4 : (b0 >= 0xE0 ? 3 : (b0 >= 0xC0 ? 2 : 1))
    if off + clen > slen
      clen = slen - off
    ptr_store_u64(slots, idx << 3, __rt_box_inline_str(p + off, clen) ## u64)
    idx += 1
    off += clen
  WArrayMetaView.at(ap)$size = idx ## i32
  res

fn w_parser_chars_equal_ascii(chars, off, len, lit) (i64, i64, i64, i64) i64
  Tungsten.export!("w_parser_chars_equal_ascii")
  if !__wv_is_array?(chars) || !__wv_is_stringy?(lit) || off < 0 || len < 0
    return 0
  ap = __wv_arr_ptr(chars)
  am = WArrayMetaView.at(ap)
  if (am$ebits ## i64) != 65 || off > (am$size ## i64) || len > (am$size ## i64) - off
    return 0
  __addr_lp = stack_alloc(8)
  __addr_lsb = stack_alloc(8)
  ptr_store_u64(__addr_lsb, 0)
  ptr_store_u64(__addr_lp, 0)
  lit_len = __str_ptr_len_fast(lit, ((lit ## u64) >> 1) & 7, __addr_lsb, __addr_lp)
  if lit_len != len
    return 0
  lp = ptr_load_u64(__addr_lp) ## i64
  slots = am$slots ## i64
  st = am$start ## i64
  i = 0
  while i < len
    exp = raw_load_u8(lp, i)
    if exp >= 0x80
      return 0
    ch = ptr_load_u64(slots, (st + off + i) << 3) ## i64
    chu = ch ## u64
    if (chu & 0xFFFF_C000_0000_0000) == 0xFFFC_4000_0000_0000
      if ((chu >> 25) & 0x1FFFFF) != (exp ## u64)
        return 0
    elsif (chu & 0xFFFF_C000_0000_0000) == 0xFFFC_C000_0000_0000
      if ((chu >> 25) & 0x1FFFFF) != (exp ## u64)
        return 0
    elsif (chu >> 48) == 0xFFF9
      if ((chu >> 1) & 7) == 1
        if ((chu >> 4) & 0xFF) != (exp ## u64)
          return 0
      else
        __addr_cp = stack_alloc(8)
        __addr_csb = stack_alloc(8)
        ptr_store_u64(__addr_csb, 0)
        ptr_store_u64(__addr_cp, 0)
        cl = __str_ptr_len_fast(ch, (chu >> 1) & 7, __addr_csb, __addr_cp)
        if cl != 1 || raw_load_u8(ptr_load_u64(__addr_cp) ## i64, 0) != exp
          return 0
    else
      return 0
    i += 1
  1

fn w_string_reverse(r_in) (i64) i64
  Tungsten.export!("w_string_reverse")
  r = __wv_is_rope?(r_in) ? w_rope_flatten(r_in) : r_in
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  ptr_store_u64(__addr_sb, 0)
  ptr_store_u64(__addr_p, 0)
  slen = __str_ptr_len_fast(r, ((r ## u64) >> 1) & 7, __addr_sb, __addr_p)
  if slen <= 1
    return r & -2
  p = ptr_load_u64(__addr_p) ## i64
  ascii = w_rt_string_ascii_p(r)
  buf = malloc(slen + 1) ## i64
  if ascii != 0
    i = 0
    while i < slen
      raw_store_u8(buf, i, raw_load_u8(p, slen - 1 - i))
      i += 1
  else
    off = 0
    wpos = slen
    while off < slen
      b0 = raw_load_u8(p, off)
      clen = b0 >= 0xF0 ? 4 : (b0 >= 0xE0 ? 3 : (b0 >= 0xC0 ? 2 : 1))
      if off + clen > slen
        clen = slen - off
      wpos -= clen
      memcpy(buf + wpos, p + off, clen)
      off += clen
  raw_store_u8(buf, slen, 0)
  res = w_rt_string_n_known_ascii(buf, slen, ascii)
  free(buf)
  res

fn __str_mem_search(hay, hay_len, needle, needle_len) (i64, i64, i64, i64) i64
  Tungsten.inline!
  if needle_len == 0
    return hay
  if needle_len > hay_len
    return 0
  c0 = raw_load_u8(needle, 0) ## i32
  cur = 0
  limit = hay_len - needle_len
  while cur <= limit
    hit = memchr(hay + cur, c0, limit - cur + 1) ## i64
    if hit == 0
      return 0
    if needle_len == 1 || memcmp(hit + 1, needle + 1, needle_len - 1) == 0
      return hit
    cur = (hit - hay) + 1
  0

fn w_string_split(r_in, sep_v, has_sep) (i64, i64, i64) i64
  Tungsten.export!("w_string_split")
  r = __wv_is_rope?(r_in) ? w_rope_flatten(r_in) : r_in
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  ptr_store_u64(__addr_sb, 0)
  ptr_store_u64(__addr_p, 0)
  slen = __str_ptr_len_fast(r, ((r ## u64) >> 1) & 7, __addr_sb, __addr_p)
  str = ptr_load_u64(__addr_p) ## i64
  __addr_sp = stack_alloc(8)
  __addr_ssb = stack_alloc(8)
  sep = 0 ## i64
  sep_len = 1 ## i64
  space_buf = stack_alloc(8)
  if has_sep != 0 && sep_v != 0
    sv = w_text_argument(sep_v)
    ptr_store_u64(__addr_ssb, 0)
    ptr_store_u64(__addr_sp, 0)
    sep_len = __str_ptr_len_fast(sv, ((sv ## u64) >> 1) & 7, __addr_ssb, __addr_sp)
    sep = ptr_load_u64(__addr_sp) ## i64
  else
    raw_store_u8(space_buf, 0, 32)
    sep = space_buf
    sep_len = 1
  if sep_len == 0
    return w_string_chars(r)
  ascii = w_rt_string_ascii_p(r)
  res = w_array_new_empty()
  start = 0
  while start < slen
    found = __str_mem_search(str + start, slen - start, sep, sep_len)
    if found == 0
      if start == 0
        w_array_push(res, r & -2)
        break
      tail = slen - start
      w_array_push(res, ascii != 0 ? w_rt_string_n_known_ascii(str + start, tail, 1) : w_rt_string_n(str + start, tail))
      break
    chunk = found - (str + start)
    w_array_push(res, ascii != 0 ? w_rt_string_n_known_ascii(str + start, chunk, 1) : w_rt_string_n(str + start, chunk))
    start += chunk + sep_len
    if start == slen
      w_array_push(res, 0xFFF9_0000_0000_0000)
  res

fn w_string_replace(r_in, old_in, new_in) (i64, i64, i64) i64
  Tungsten.export!("w_string_replace")
  r = __wv_is_rope?(r_in) ? w_rope_flatten(r_in) : r_in
  old_v = w_text_argument(old_in)
  new_v = __wv_is_rope?(new_in) ? w_rope_flatten(new_in) : new_in
  sc = stack_alloc(48)
  ptr_store_u64(sc, 0, 0)
  ptr_store_u64(sc, 8, 0)
  slen = __str_ptr_len_fast(r, ((r ## u64) >> 1) & 7, sc, sc + 8)
  str = ptr_load_u64(sc, 8) ## i64
  ptr_store_u64(sc, 16, 0)
  ptr_store_u64(sc, 24, 0)
  old_len = __str_ptr_len_fast(old_v, ((old_v ## u64) >> 1) & 7, sc + 16, sc + 24)
  old_s = ptr_load_u64(sc, 24) ## i64
  if old_len == 0 || old_len > slen
    return r & -2
  ptr_store_u64(sc, 32, 0)
  ptr_store_u64(sc, 40, 0)
  new_len = __str_ptr_len_fast(new_v, ((new_v ## u64) >> 1) & 7, sc + 32, sc + 40)
  new_s = ptr_load_u64(sc, 40) ## i64
  offs = stack_alloc(512)
  count = 0
  pos = 0
  while pos + old_len <= slen
    found = __str_mem_search(str + pos, slen - pos, old_s, old_len)
    if found == 0
      break
    m = found - str
    if count < 64
      ptr_store_u64(offs, count << 3, m ## u64)
    count += 1
    pos = m + old_len
  if count == 0
    return r & -2
  res_len = slen + count * new_len - count * old_len
  known_ascii = (w_rt_string_ascii_p(r) != 0 && w_rt_string_ascii_p(new_v) != 0) ? 1 : 0
  buf = malloc(res_len + 1) ## i64
  out = buf
  src_pos = 0
  cached = count <= 64 ? count : 64
  k = 0
  while k < cached
    m = ptr_load_u64(offs, k << 3) ## i64
    chunk = m - src_pos
    if chunk > 0
      memcpy(out, str + src_pos, chunk)
      out += chunk
    if new_len > 0
      memcpy(out, new_s, new_len)
      out += new_len
    src_pos = m + old_len
    k += 1
  if count > 64
    while src_pos + old_len <= slen
      found = __str_mem_search(str + src_pos, slen - src_pos, old_s, old_len)
      if found == 0
        break
      m = found - str
      chunk = m - src_pos
      if chunk > 0
        memcpy(out, str + src_pos, chunk)
        out += chunk
      if new_len > 0
        memcpy(out, new_s, new_len)
        out += new_len
      src_pos = m + old_len
  if src_pos < slen
    tail = slen - src_pos
    memcpy(out, str + src_pos, tail)
  raw_store_u8(buf, res_len, 0)
  ascii = known_ascii != 0 ? 1 : w_rt_bytes_ascii_p(buf, res_len)
  res = w_rt_string_n_known_ascii(buf, res_len, ascii)
  free(buf)
  res

fn w_string_codes(r_in) (i64) i64
  Tungsten.export!("w_string_codes")
  r = __wv_is_rope?(r_in) ? w_rope_flatten(r_in) : r_in
  sc = stack_alloc(16)
  ptr_store_u64(sc, 0, 0)
  ptr_store_u64(sc, 8, 0)
  slen = __str_ptr_len_fast(r, ((r ## u64) >> 1) & 7, sc, sc + 8)
  str = ptr_load_u64(sc, 8) ## i64
  if w_rt_string_ascii_p(r) != 0
    res = w_array_new(64, slen)
    ap = __wv_arr_ptr(res)
    data = WArrayMetaView.at(ap)$slots ## i64
    i = 0
    while i < slen
      ptr_store_u64(data, i << 3, ccall_nobox("w_box_char", raw_load_u8(str, i)) ## u64)
      i += 1
    WArrayMetaView.at(ap)$size = slen ## i32
    return res
  cnt = 0
  off = 0
  while off < slen
    b0 = raw_load_u8(str, off)
    clen = b0 < 0x80 ? 1 : (b0 < 0xE0 ? 2 : (b0 < 0xF0 ? 3 : 4))
    if off + clen > slen
      clen = slen - off
    off += clen
    cnt += 1
  res = w_array_new(64, cnt)
  ap = __wv_arr_ptr(res)
  data = WArrayMetaView.at(ap)$slots ## i64
  off = 0
  idx = 0
  while off < slen
    b0 = raw_load_u8(str, off) ## u64
    cp = 0 ## u64
    clen = 1
    if b0 < 0x80
      cp = b0
      clen = 1
    elsif b0 < 0xE0
      cp = (b0 & 0x1F) << 6
      clen = 2
    elsif b0 < 0xF0
      cp = (b0 & 0x0F) << 12
      clen = 3
    else
      cp = (b0 & 0x07) << 18
      clen = 4
    k = 1
    while k < clen && off + k < slen
      cp = cp | (((raw_load_u8(str, off + k) ## u64) & 0x3F) << (6 * (clen - 1 - k)))
      k += 1
    if off + clen > slen
      clen = slen - off
    ptr_store_u64(data, idx << 3, ccall_nobox("w_box_char", cp ## i64) ## u64)
    idx += 1
    off += clen
  WArrayMetaView.at(ap)$size = idx ## i32
  res
