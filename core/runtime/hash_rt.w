# Compact insertion-ordered WHash runtime with alwaysinline 1st-probe hit
# fast paths in w_hash_get / w_hash_set, pattern matching, and WKwargs.

# AArch64 Cinder checks bit 3 before a 16-lane integer probe. Keep
# existing dense offsets and insertion order. The first 15 control
# bytes are mirrored so even a probe at cap-1 is one safe vector load.
# A mixed key disables filtering until rebuild, preserving custom equality.
fn __hash_controls(cap) (i64) i64
  Tungsten.alwaysinline!
  on arm64
    if cap >= 16
      return cap + 15
  0

fn __hash_clear_index(hp, idx, cap) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  extra = __hash_controls(cap)
  memset(idx, 255, (cap << 2) + extra)
  if extra != 0
    WHashMetaView.at(hp)$flags = (WHashMetaView.at(hp)$flags & 223) | 24
    WHashMetaView.at(hp)$dir_shift = 0
  0

# A second row in a bucket marks only that bucket ambiguous (-2).
# Count the affected rows in the last, unused key slot. The directory
# already requires occupancy below 3/4, so this lies beyond used too.
# Bit 7 selects this mode. Return zero when too many rows would
# need an unpredictable branch to the full group probe.
fn __hash_ambiguous(keys, dir, cap, shift, off) (i64 i64 i64 i64 i64) i64
  Tungsten.noinline!
  counter = (cap - 1) << 3
  rows = 0 ## i64
  if (shift & 128) != 0
    rows = raw_load_u32(keys, counter) ## i64
  rows += raw_load_u16(dir, off) == 65534 ? 1 : 2
  if rows > 2 && rows > (cap >> 4)
    return 0
  raw_store_u32(keys, counter, rows ## u32)
  raw_store_u16(dir, off, 65534 ## u16)
  shift | 128

# On the first low-bit collision, try skipping the common low bits.
# A live directory implies a dense integer prefix without deletions.
# Rebuild only that prefix, including the insert that collided. Once
# bit 5 is cleared we never retry this scan until the next reindex.
fn __hash_shift_directory(keys, dir, cap, last) (i64 i64 i64 i64) i64
  Tungsten.noinline!
  first = raw_load_u64(keys, 0)
  varied = 0 ## i64
  i = 1
  while i <= last
    varied |= first ^ raw_load_u64(keys, i << 3)
    if (varied & 1) != 0
      # No common suffix. The existing directory is still usable.
      off = (raw_load_u64(keys, last << 3) & (cap - 1)) << 1
      return __hash_ambiguous(keys, dir, cap, 0, off)
    i += 1
  if varied == 0
    return 0
  shift = ctz(varied)
  mode = shift
  memset(dir, 255, cap << 1)
  i = 0
  while i <= last
    off = ((raw_load_u64(keys, i << 3) >> shift) & (cap - 1)) << 1
    if raw_load_u16(dir, off) == 65535
      raw_store_u16(dir, off, i ## u16)
    else
      mode = __hash_ambiguous(keys, dir, cap, mode, off)
      if mode == 0
        return 0
    i += 1
  mode

# Bit 6 certifies a two-choice directory. Put one table in the unused
# quarter of values and the other in the unused quarter of keys. These
# slots no longer need the partial directory's ambiguity counter.
# Cinder's emit_paired uses the same tagged key and disjoint slices of
# the high half of a wrapping Fibonacci hash (up to 15 bits each).
fn __hash_swap_row(dir, mask, bits, row) (i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  off = (bits & mask) << 1
  old = raw_load_u16(dir, off) ## i64
  raw_store_u16(dir, off, row ## u16)
  old

# The caller already has the current key. Only reload keys from
# storage after a collision, when moving a previously inserted row.
fn __hash_place_pair(keys, dir, cap, ordinal, key) (i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  h = __rt_mul64(key, -7046029254386353131)
  displaced = __hash_swap_row(dir, cap - 1, h >> 32, ordinal)
  if displaced == 65535
    return 64
  __hash_displace(keys, dir, cap, displaced)

fn __hash_displace(keys, dir, cap, first) (i64 i64 i64 i64) i64
  Tungsten.noinline!
  displaced = first
  other = dir - (cap << 3)
  mask = cap - 1
  i = 0
  while true
    h = __rt_mul64(raw_load_u64(keys, displaced << 3), -7046029254386353131)
    row = __hash_swap_row(other, mask, h >> 49, displaced)
    if row == 65535
      return 64
    i += 1
    # Stop after 16 pairs of probes. The authoritative index and
    # control bytes remain valid even if the directory has a cycle.
    if i == 16
      return 0
    h = __rt_mul64(raw_load_u64(keys, row << 3), -7046029254386353131)
    displaced = __hash_swap_row(dir, mask, h >> 32, row)
    if displaced == 65535
      return 64
  0

fn __hash_directory_collision(keys, dir, cap, shift, off, last) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.noinline!
  if shift == 0
    mode = __hash_shift_directory(keys, dir, cap, last)
  else
    mode = __hash_ambiguous(keys, dir, cap, shift, off)
  if mode != 0 || cap < 256
    return mode
  # Once per rebuild, after abandoning the partial directory. Include
  # the current insert even when the suffix scan stopped partway.
  memset(dir, 255, cap << 1)
  memset(dir - (cap << 3), 255, cap << 1)
  i = 0
  while i <= last
    if __hash_place_pair(keys, dir, cap, i, raw_load_u64(keys, i << 3)) == 0
      return 0
    i += 1
  64

# Bit 4 certifies keys[i] = keys[0] + i * 2^k in tagged word
# order. Check each append, including reindexing after compaction.
# Deletion and mixed keys revoke the proof until the next rebuild.
fn __hash_control_set(hp, slot, key, tag, ordinal) (i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  on arm64
    hv = WHashMetaView.at(hp)
    if (hv$flags & 8) != 0
      if !__wv_is_int?(key)
        hv$flags = hv$flags & 199
        hv$dir_shift = 0
        return 0
      if (hv$flags & 16) != 0
        if ordinal < 0
          hv$flags = hv$flags & 239
        elsif ordinal > 0
          keys = hv$keys ## i64
          step = (key - (ptr_load_u64(keys, (ordinal - 1) << 3) ## i64)) ## i64
          if ordinal == 1
            if step <= 0 || (step & (step - 1)) != 0
              hv$flags = hv$flags & 239
          elsif step != (ptr_load_u64(keys, 8) ## i64) - (ptr_load_u64(keys, 0) ## i64)
            hv$flags = hv$flags & 239
      cap = hv$cap ## i64
      # Bit 5 certifies a collision-free low-bit directory. Growth
      # before 3/4 occupancy leaves the final quarter of values unused,
      # exactly cap * 2 bytes. GC and iteration stop at used. A signed
      # halfword holds every ordinal through cap=32768, with -1 empty.
      # Initialize only on an integer first insert, including rebuild.
      idx = hv$index ## i64
      if ordinal == 0 && cap <= 32768
        memset(idx - (cap << 1), 255, cap << 1)
        hv$flags = hv$flags | 32
      # Keep bit 5 exclusive to unshifted lookups. Readers without
      # a shift register can still take the normal group probe.
      shift = hv$dir_shift ## i64
      if (hv$flags & 32) != 0 || shift != 0
        dir = idx - (cap << 1)
        off = ((key >> (shift & 63)) & (cap - 1)) << 1
        if ordinal < 0
          hv$flags = hv$flags & 223
          hv$dir_shift = 0
        elsif shift == 64
          hv$dir_shift = __hash_place_pair(hv$keys ## i64, dir, cap, ordinal, key) ## u8
        elsif raw_load_u16(dir, off) == 65535
          raw_store_u16(dir, off, ordinal ## u16)
        else
          hv$flags = hv$flags & 223
          hv$dir_shift = __hash_directory_collision(hv$keys ## i64, dir, cap, shift, off, ordinal) ## u8
      ctrl = idx + (cap << 2)
      raw_store_u8(ctrl, slot, tag ## u8)
      if slot < 15
        raw_store_u8(ctrl, cap + slot, tag ## u8)
  0

fn __hash_alloc_storage(hp, cap) (i64, i64) i64
  Tungsten.inline!
  hv = WHashMetaView.at(hp)
  # One allocation for keys, values, index and optional control bytes.
  blk = malloc(cap * 20 + __hash_controls(cap)) ## i64
  vals = blk + (cap << 3)
  idx = vals + (cap << 3)
  __hash_clear_index(hp, idx, cap)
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
  # The last insertion tests used + 1, which is min_entries.
  while cap * 3 <= min_entries * 4
    cap <<= 1
  __rt_allocprof(3, 40)
  hp = calloc(1, 40) ## i64
  __hash_alloc_storage(hp, cap)
  __rt_gc_notify(3, hp, 40 + cap * 20 + __hash_controls(cap))
  hp | 5

fn __hash_reset_ptr(hp) (i64) i64
  Tungsten.inline!
  hv = WHashMetaView.at(hp)
  hv$count = 0
  hv$used = 0
  hv$flags = hv$flags & 192
  hv$iter_depth = 0
  __hash_clear_index(hp, hv$index ## i64, hv$cap ## i64)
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

# During a rebuild all live keys are distinct and there are no tombstones.
# The high bit distinguishes empty slots from the seven-bit tags. The
# mirrored suffix covers even an unaligned load starting at cap - 1.
fn __hash_open_slot(idx, slot, mask) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  ctrl = idx + ((mask + 1) << 2)
  pos = slot
  while true
    vacancies = (raw_load_u64(ctrl, pos) & 0x8080_8080_8080_8080) ## i64
    if vacancies != 0
      return (pos + ((cttz(vacancies) ## i64) >> 3)) & mask
    pos = (pos + 8) & mask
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
    __hash_clear_index(hp, hv$index ## i64, old_cap)

  mask = ((hv$cap - 1) ## u64)
  idx_base = hv$index ## i64
  keys_base = hv$keys ## i64
  used_now = hv$used ## i64
  d = 0
  while d < used_now
    key = ptr_load_u64(keys_base, d << 3) ## i64
    hash = w_rt_hash_value_fast(key) ## u64
    slot = (hash & mask) ## i64
    # A mixed key turns off controls for the rest of this rebuild.
    on arm64
      controls = (hv$flags & 8) != 0
    on !arm64
      controls = false
    if controls
      slot = __hash_open_slot(idx_base, slot, mask ## i64)
    else
      while (((ptr_load_u32(idx_base, slot << 2) ## i64) << 32) >> 32) != -1
        slot = (((slot + 1) ## u64) & mask) ## i64
    ptr_store_u32(idx_base, slot << 2, d ## u32)
    __hash_control_set(hp, slot, key, (hash >> 57) ## i64, d)
    d += 1
  0

# A collision between two immediate integers needs only word equality.
# Mixed pairs still use the full numeric and user-defined comparisons.
fn __hash_key_match?(a, b) (i64 i64) bool
  Tungsten.alwaysinline!
  if __wv_is_int?(a) && __wv_is_int?(b)
    return a == b
  w_rt_hash_key_eq(a, b) != 0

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
      if __hash_key_match?(ek, key)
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

# w_hash_set and Cinder's first-probe expansion have checked the hash,
# integer tag, mutability, iteration depth and GC barrier. Reuse their
# SplitMix result. Failure must leave *all* storage unchanged.
#
# x5 = flags/iteration/GC/shift, x6 = ordinal, x7 = new count, x8 = cap.
# Require integer controls (8), no stride proof (16), no pending GC flag
# (64), no tombstones and no growth. The general path maintains those.
# x9 = index, x10 = mask, x11 = slot, x12 = controls. Probe eight bytes,
# including the mirror. A possible matching tag anywhere in the group
# goes slow for an exact key check. Otherwise the first high bit marks
# the same empty slot linear probing would find.
#
# Labels 1–3 update a direct, shifted or paired directory. For a pair,
# allow one displacement into an empty alternate slot, exactly like
# __hash_place_pair. The first store commits the append. Label 4 also
# handles tables without a directory. Label 9 always falls back.
on arm64
  fn __asm_hash_append(hp, key, val, h, multiplier) (i64 i64 i64 i64 i64) i64
    asm <<~ASM
      ldr w5, [x0, #8]
      ldr w6, [x0, #12]
      ldr w7, [x0]
      ldr w8, [x0, #4]
      mov w9, #0x58
      and w9, w5, w9
      cmp w9, #8
      b.ne 9f
      cmp w6, w7
      b.ne 9f
      add w7, w7, #1
      add x9, x8, x8, lsl #1
      cmp x9, x7, lsl #2
      b.ls 9f
      ldr x9, [x0, #32]
      sub x10, x8, #1
      and x11, x3, x10
      lsr x3, x3, #57
      add x12, x9, x8, lsl #2
      ldr x13, [x12, x11]
      orr x14, xzr, #0x0101010101010101
      mul x15, x14, x3
      eor x15, x13, x15
      sub x16, x15, x14
      mvn x15, x15
      and x16, x16, x15
      and x16, x16, #0x8080808080808080
      cbnz x16, 9f
      and x13, x13, #0x8080808080808080
      cbz x13, 9f
      rbit x13, x13
      clz x13, x13
      add x11, x11, x13, lsr #3
      and x11, x11, x10
      sub x14, x9, x8, lsl #1
      lsr w13, w5, #24
      cmp w13, #64
      b.eq 2f
      cbnz w13, 1f
      tbz w5, #5, 4f
    1:
      lsr x15, x1, x13
      b 3f
    2:
      mul x15, x1, x4
      lsr x15, x15, #32
    3:
      and x15, x15, x10
      add x14, x14, x15, lsl #1
      ldrh w16, [x14]
      mov w17, #65535
      cmp w16, w17
      b.eq 6f
      cmp w13, #64
      b.ne 9f
      ldr x13, [x0, #16]
      ldr x13, [x13, x16, lsl #3]
      mul x13, x13, x4
      lsr x13, x13, #49
      and x13, x13, x10
      sub x15, x9, x8, lsl #1
      sub x15, x15, x8, lsl #3
      add x15, x15, x13, lsl #1
      ldrh w13, [x15]
      cmp w13, w17
      b.ne 9f
      strh w16, [x15]
    6:
      strh w6, [x14]
    4:
      ldp x14, x15, [x0, #16]
      str w7, [x0]
      str w7, [x0, #12]
      str x1, [x14, x6, lsl #3]
      str x2, [x15, x6, lsl #3]
      str w6, [x9, x11, lsl #2]
      add x13, x12, x11
      strb w3, [x13]
      cmp x11, #15
      b.hs 5f
      add x13, x13, x8
      strb w3, [x13]
    5:
      mov x0, #1
      ret
    9:
      mov x0, #0
      ret
    ASM

fn __hash_append_int(hp, key, val, h) (i64 i64 i64 i64) i64
  Tungsten.export!("__hash_append_int")
  Tungsten.alwaysinline!
  on arm64
    return __asm_hash_append(hp, key, val, h, -7046029254386353131)
  0

fn __hash_set_slow(hash_val, key, val) (i64, i64, i64) i64
  Tungsten.export!("__hash_set_slow")
  Tungsten.noinline!
  if !__wv_is_hash?(hash_val)
    return val
  hp = hash_val & -16
  hv = WHashMetaView.at(hp)
  if (hv$flags & 1) != 0
    w_raise_cstr_msg("FrozenError: cannot modify frozen Hash")
  if (hv$gc_flags & 28) == 4
    ccall_nobox("w_gc_write_barrier_hash_slow", hp)
  # A live key may change its value during iteration. A new one would extend
  # or rebuild the table under the traversal.
  if hv$iter_depth != 0
    existing = __hash_probe_ptr(hp, __wv_is_rope?(key) ? w_rope_flatten(key) : key)
    if existing < 0
      w_raise_cstr_msg("RuntimeError: can't add a new key into hash during iteration")
    ptr_store_u64(hv$values ## i64, existing << 3, val ## u64)
    return val
  hv$flags = hv$flags & 191
  if __wv_is_rope?(key)
    key = w_rope_flatten(key)
  if ((hv$used + 1) ## i64) * 4 >= (hv$cap ## i64) * 3
    ncap = ((hv$count + 1) ## i64) * 4 >= (hv$cap ## i64) * 3 ? ((hv$cap ## i64) * 2) : (hv$cap ## i64)
    __hash_rebuild(hp, ncap)
  mask = ((hv$cap - 1) ## u64)
  hash = w_rt_hash_value_fast(key) ## u64
  slot = (hash & mask) ## i64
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
      __hash_control_set(hp, ins_slot, key, (hash >> 57) ## i64, nd)
      return val
    if d == -2
      if first_tomb < 0
        first_tomb = slot
    else
      if __hash_key_match?(ptr_load_u64(keys_base, d << 3) ## i64, key)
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
      # Both the first probe and the append use these words. Keep them
      # unboxed across the branch, even when the hash needs all 64 bits.
      hi = ((key ## u64) >> 48) ## i64
      if hi == 0xFFFA || (hi == 0xFFF9 && (((key ## u64) >> 1) & 7) <= 5)
        h = __splitmix64(key ## u64) ## u64
        slot = (h & ((hv$cap - 1) ## u64)) ## i64
        d = ((ptr_load_u32(hv$index ## i64, slot << 2) ## i64) << 32) >> 32
        if d >= 0 && (ptr_load_u64(hv$keys ## i64, d << 3) ## i64) == key
          ptr_store_u64(hv$values ## i64, d << 3, val ## u64)
          return val
        on arm64
          if hi == 0xFFFA && __hash_append_int(hash_val & -16, key, val, h ## i64) != 0
            return val
  __hash_set_slow(hash_val, key, val)

fn __w_hash_each_leave(hash_val) (i64) i64
  Tungsten.export!("__w_hash_each_leave", "void(i64)")
  hv = WHashMetaView.at(hash_val & -16)
  if hv$iter_depth != 0
    hv$iter_depth = hv$iter_depth - 1
  0

fn __hash_each_leave_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_hash_each_leave to i64
      ret i64 %p
  IR

# Call the closure with every key and value. The table refuses new keys until
# the outermost traversal ends. The cleanup stack ends it when the block
# raises or returns from its method.
fn w_hash_each(hash_val, cl) (i64, i64) i64
  hv = WHashMetaView.at(hash_val & -16)
  if hv$iter_depth == 255
    w_raise_cstr_msg("RuntimeError: hash iteration nesting is too deep")
  hv$iter_depth = hv$iter_depth + 1
  w_cleanup_push(hash_val, __hash_each_leave_addr(0))
  i = 0
  while i < (hv$used ## i64)
    key = ptr_load_u64(hv$keys ## i64, i << 3) ## i64
    if key != 4
      w_closure_call_2(cl, key, ptr_load_u64(hv$values ## i64, i << 3) ## i64)
    i += 1
  w_cleanup_pop()
  __w_hash_each_leave(hash_val)
  hash_val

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
    if d >= 0 && __hash_key_match?(ptr_load_u64(keys_base, d << 3) ## i64, key)
      old_v = ptr_load_u64(vals_base, d << 3) ## i64
      ptr_store_u64(keys_base, d << 3, 4) # W_MEMO_MISS tombstone
      ptr_store_u64(vals_base, d << 3, 0)
      ptr_store_u32(idx_base, slot << 2, (-2) ## u32)
      __hash_control_set(hp, slot, key, 254, -1)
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

# emit_kwargs_prologue passes "count;slot:name,...;block" followed by
# twelve padded argument slots. A zero result means there was no marked
# group and each reader must pass its original argument through unchanged.
fn w_kwargs_remap12(spec, p0, p1, p2, p3, p4, p5, p6, p7, p8, p9, p10, p11) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_kwargs_remap12")
  args = stack_alloc(96)
  ptr_store_u64(args, 0, p0 ## u64)
  ptr_store_u64(args, 8, p1 ## u64)
  ptr_store_u64(args, 16, p2 ## u64)
  ptr_store_u64(args, 24, p3 ## u64)
  ptr_store_u64(args, 32, p4 ## u64)
  ptr_store_u64(args, 40, p5 ## u64)
  ptr_store_u64(args, 48, p6 ## u64)
  ptr_store_u64(args, 56, p7 ## u64)
  ptr_store_u64(args, 64, p8 ## u64)
  ptr_store_u64(args, 72, p9 ## u64)
  ptr_store_u64(args, 80, p10 ## u64)
  ptr_store_u64(args, 88, p11 ## u64)
  first = 0
  while first < 12 && w_hash_is_kwargs(ptr_load_u64(args, first << 3) ## i64) != 2
    first += 1
  if first == 12
    return 0
  scratch = stack_alloc(16)
  len = __str_ptr_len_fast(spec, ((spec ## u64) >> 1) & 7, scratch, scratch + 8)
  s = ptr_load_u64(scratch, 8) ## i64
  pos = 0
  n = 0
  while pos < len && raw_load_u8(s, pos) != 59
    n = n * 10 + (raw_load_u8(s, pos) ## i64) - 48
    pos += 1
  if n <= first || n > 12
    return 0
  hp = (ptr_load_u64(args, first << 3) ## i64) & -16
  hv = WHashMetaView.at(hp)
  # Preserve the positional prefix. Move post arguments (the appended
  # closure) to the right, leaving nil for the ordinary default guards.
  right = n
  i = n - 1
  while i > first
    v = ptr_load_u64(args, i << 3)
    if v != 0
      right -= 1
      ptr_store_u64(args, right << 3, v)
    i -= 1
  memset(args + (first << 3), 0, (right - first) << 3)
  # Track dense hash indices so extra labels can go to an unmarked options
  # hash without deleting anything from the caller's group.
  consumed = stack_alloc(96)
  used = 0
  reserved = 0
  pos += 1
  while pos < len && raw_load_u8(s, pos) != 59
    slot = 0
    while pos < len && raw_load_u8(s, pos) != 58
      slot = slot * 10 + (raw_load_u8(s, pos) ## i64) - 48
      pos += 1
    pos += 1
    start = pos
    while pos < len && raw_load_u8(s, pos) != 44 && raw_load_u8(s, pos) != 59
      pos += 1
    if slot >= first && slot < n
      reserved = reserved | (1 << slot)
      key = w_str_to_sym(w_rt_string_n(s + start, pos - start))
      index = __hash_probe_ptr(hp, key)
      if index >= 0
        ptr_store_u64(args, slot << 3, ptr_load_u64(hv$values ## i64, index << 3))
        ptr_store_u64(consumed, used << 3, index ## u64)
        used += 1
    if pos < len && raw_load_u8(s, pos) == 44
      pos += 1
  if used < (hv$count ## i64)
    pos += 1
    if pos < len && raw_load_u8(s, pos) != 45
      blk = 0
      while pos < len
        blk = blk * 10 + (raw_load_u8(s, pos) ## i64) - 48
        pos += 1
      reserved = reserved | (1 << blk)
    slot = first
    while slot < right && (reserved & (1 << slot)) != 0
      slot += 1
    if slot < right
      rest = w_hash_new()
      i = 0
      while i < (hv$used ## i64)
        key = ptr_load_u64(hv$keys ## i64, i << 3) ## i64
        j = 0
        while j < used && (ptr_load_u64(consumed, j << 3) ## i64) != i
          j += 1
        if key != 4 && j == used
          w_hash_set(rest, key, ptr_load_u64(hv$values ## i64, i << 3) ## i64)
        i += 1
      ptr_store_u64(args, slot << 3, rest ## u64)
  memcpy(__kwargs_slots_ptr(), args, n << 3)
  1

fn w_kwargs_slot_0(did, original) (i64, i64) i64
  Tungsten.export!("w_kwargs_slot_0")
  Tungsten.alwaysinline!
  did == 0 ? original : (ptr_load_u64(__kwargs_slots_ptr(), 0) ## i64)

fn w_kwargs_slot_1(did, original) (i64, i64) i64
  Tungsten.export!("w_kwargs_slot_1")
  Tungsten.alwaysinline!
  did == 0 ? original : (ptr_load_u64(__kwargs_slots_ptr(), 8) ## i64)

fn w_kwargs_slot_2(did, original) (i64, i64) i64
  Tungsten.export!("w_kwargs_slot_2")
  Tungsten.alwaysinline!
  did == 0 ? original : (ptr_load_u64(__kwargs_slots_ptr(), 16) ## i64)

fn w_kwargs_slot_3(did, original) (i64, i64) i64
  Tungsten.export!("w_kwargs_slot_3")
  Tungsten.alwaysinline!
  did == 0 ? original : (ptr_load_u64(__kwargs_slots_ptr(), 24) ## i64)

fn w_kwargs_slot_4(did, original) (i64, i64) i64
  Tungsten.export!("w_kwargs_slot_4")
  Tungsten.alwaysinline!
  did == 0 ? original : (ptr_load_u64(__kwargs_slots_ptr(), 32) ## i64)

fn w_kwargs_slot_5(did, original) (i64, i64) i64
  Tungsten.export!("w_kwargs_slot_5")
  Tungsten.alwaysinline!
  did == 0 ? original : (ptr_load_u64(__kwargs_slots_ptr(), 40) ## i64)

fn w_kwargs_slot_6(did, original) (i64, i64) i64
  Tungsten.export!("w_kwargs_slot_6")
  Tungsten.alwaysinline!
  did == 0 ? original : (ptr_load_u64(__kwargs_slots_ptr(), 48) ## i64)

fn w_kwargs_slot_7(did, original) (i64, i64) i64
  Tungsten.export!("w_kwargs_slot_7")
  Tungsten.alwaysinline!
  did == 0 ? original : (ptr_load_u64(__kwargs_slots_ptr(), 56) ## i64)

fn w_kwargs_slot_8(did, original) (i64, i64) i64
  Tungsten.export!("w_kwargs_slot_8")
  Tungsten.alwaysinline!
  did == 0 ? original : (ptr_load_u64(__kwargs_slots_ptr(), 64) ## i64)

fn w_kwargs_slot_9(did, original) (i64, i64) i64
  Tungsten.export!("w_kwargs_slot_9")
  Tungsten.alwaysinline!
  did == 0 ? original : (ptr_load_u64(__kwargs_slots_ptr(), 72) ## i64)

fn w_kwargs_slot_10(did, original) (i64, i64) i64
  Tungsten.export!("w_kwargs_slot_10")
  Tungsten.alwaysinline!
  did == 0 ? original : (ptr_load_u64(__kwargs_slots_ptr(), 80) ## i64)

fn w_kwargs_slot_11(did, original) (i64, i64) i64
  Tungsten.export!("w_kwargs_slot_11")
  Tungsten.alwaysinline!
  did == 0 ? original : (ptr_load_u64(__kwargs_slots_ptr(), 88) ## i64)
