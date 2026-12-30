# jsn/gc — Precise mark-sweep garbage collector for the jsn JavaScript engine.
#
# Uses 47-bit unboxed pointer keys (js_gc_key) so mark/sweep allocates ZERO WBigints,
# supports ephemeron WeakMap marking, WeakMap/WeakSet/WeakRef clearing,
# FinalizationRegistry cleanup scheduling, JS_AEXT pruning, and page teardown cleanup.

# A host that started tracking before loading JS owns all subsequently
# registered allocations, even while automatic collections are paused.
# A late GC.enable cannot make that guarantee for existing objects.
JS_NATIVE_HEAP = GC.tracking?
JS_GC_IVARS = {}
JS_GC_SENTINEL = ["gc-probe"]
JS_GC_VP = [nil]
JS_GC_VFROM = [0]
JS_GC_VLBL = [""]
JS_GC_VFAIL = [0]
JS_GC_LOG_CLS = [nil]
JS_GC_LOG_COUNTS = [0, 0, 0, 0]  # [0]=popped, [1]=hash_n, [2]=arr_n, [3]=refl_n
JS_GC_VALUE_TYPES = {}
["Array", "BigDecimal", "BigInt", "Boolean", "Char", "Class", "Color", "Complex", "Currency", "Date", "Decimal", "Duration", "Float", "Hash", "Instant", "Int", "IPv4", "IPv6", "MAC", "Mmap", "Nil", "Point2D", "Quantity", "Range", "Rational", "SockAddr", "Socket", "String", "StringBuffer", "Symbol", "Unknown", "UUID", "Vec2f", "Vec2i", "Vec3f"].each ->(t) JS_GC_VALUE_TYPES[t] = true

-> js_gc_add_realm(r)
  if !JS_GC_REALM_SET.has_key?(r)
    JS_GC_REALMS.push(r)
    JS_GC_REALM_SET[r] = true
  nil

-> js_gc_remove_realm(r)
  JS_GC_REALMS.delete(r)
  JS_GC_REALM_SET.delete(r)
  # These short raw arrays are also scanned by the native collector.
  # A VM temporary or the last promise result can retain the whole
  # document after its last realm exits. Leave active drains alone.
  if JS_GC_REALMS.size == 0 && JS_CUR_ACT[0] == nil && JS_CALL_DEPTH[0] == 0
    JS_LIVE[0] = 0
    JS_PROM_DRAIN_OUT[0] = 0
    JS_PROM_DRAIN_OUT[1] = 0
    JS_PROM_DRAIN_OUT[2] = 0
    JS_PROM_DRAIN_OUT[3] = 0
  JS_REALM[0] = nil if JS_REALM[0] == r
  if r != nil
    JS_FIRST_REALM[0] = nil if JS_FIRST_REALM[0] == r
    r.eval_result = nil
    r.discard_profiles()
    r.static_proto_keys.each ->(key) JS_ROOTS.delete(key)
    r.static_proto_keys.clear
    js_poly_ic_clear()
    if JIT_PRISTINE_AT[1] == r
      JIT_PRISTINE_AT[0] = -1
      JIT_PRISTINE_AT[1] = nil
  # Drop multi-realm side-table entries referencing this closed realm (prevents closed
  # realms with iframes — e.g. YouTube — from remaining permanently pinned via JS_RX_REALM
  # or JS_ARR_REALM_PROTO!).
  if r != nil && JS_RX_REALM.size > 0
    dead_rx = []
    JS_RX_REALM.each ->(k, v) dead_rx.push(k) if v == r
    ri = 0
    while ri < dead_rx.size
      JS_RX_REALM.delete(dead_rx[ri])
      ri += 1
    ccall("w_value_free_w", dead_rx)
  if r != nil && JS_ARR_REALM_PROTO.size > 0
    ap = r.array_proto
    if ap != nil
      dead_ap = []
      JS_ARR_REALM_PROTO.each ->(k, v) dead_ap.push(k) if v == ap
      ai = 0
      while ai < dead_ap.size
        JS_ARR_REALM_PROTO.delete(dead_ap[ai])
        ai += 1
      ccall("w_value_free_w", dead_ap)
  nil

# Pure-LLVM unboxed flat open-addressing pointer mark table (reused across GC cycles!).
# Stores (ptr_key | state_bits) in i64[], where ptr_key is 16-byte aligned (bits 0..3 == 0):
#   0 = empty / unmarked
#   1 = marked (live)
#   2 = kept (live & deduplicated in JS_GC_HEAP)
#   3 = dead (unreachable / freed)
#   4 = heap_unmarked (in JS_GC_HEAP, not yet reached; used for ephemeron WeakMap check)
# Eliminates 200K+ WHash allocations/rehashes and polymorphic is_a? dispatch on every slot!

# 16-byte aligned 47-bit pointer key if v is a traceable heap container:
#   Object instance: (v & 0xFFFF_0000_0000_000F) == 4 && v >= 16
#   Hash:            (v & 0xFFFF_0000_0000_000F) == 5 && v >= 16
#   Array:           (v & 0xFFFF_0000_0000_0000) == 0xFFF4_0000_0000_0000
# Returns 0 for all atomic values (nil, bool, Float, Int, String, Symbol, DOM handle, etc.).
fn js_gc_trace_key(v) (i64) i64
  u = v ## u64
  lo = u & 0xFFFF_0000_0000_000F
  if (lo == 4 || lo == 5) && u >= 16
    return (u & 0x0000_7FFF_FFFF_FFF0) ## i64
  if (u >> 48) == 0xFFF4
    return (u & 0x0000_7FFF_FFFF_FFF0) ## i64
  0

fn js_gc_mt_hash(key, mask) (i64 i64) i64
  h = ((key ## u64) >> 4) ^ ((key ## u64) >> 20)
  h = h * 0x9E37_79B9_7F4A_7C15
  ((h ^ (h >> 16)) & (mask ## u64)) ## i64

# Lookup state (0..4) for 16-byte-aligned non-zero key k in flat table.
fn js_gc_mt_get(tbl_p, mask, key) (i64 i64 i64) i64
  idx = js_gc_mt_hash(key, mask)
  while true
    slot = jit_load64(tbl_p, idx << 3)
    return 0 if slot == 0
    return slot & 15 if (slot & -16) == key
    idx = (idx + 1) & mask
  0

# Mark key as state 1 (live):
#   returns 0 if already marked (state 1 or 2)
#   returns 1 if transitioned existing slot (e.g. state 4 -> 1; no new slot used)
#   returns 2 if inserted new slot (0 -> 1; caller increments count)
fn js_gc_mt_mark(tbl_p, mask, key) (i64 i64 i64) i64
  idx = js_gc_mt_hash(key, mask)
  while true
    off = idx << 3
    slot = jit_load64(tbl_p, off)
    if slot == 0
      jit_store64(tbl_p, off, key | 1)
      return 2
    if (slot & -16) == key
      st = slot & 15
      return 0 if st == 1 || st == 2
      jit_store64(tbl_p, off, key | 1)
      return 1
    idx = (idx + 1) & mask
  0

# Set key to state st (1..4); returns 1 if a new slot was allocated, 0 if updated in place.
fn js_gc_mt_set(tbl_p, mask, key, st) (i64 i64 i64 i64) i64
  idx = js_gc_mt_hash(key, mask)
  nv = key | st
  while true
    off = idx << 3
    slot = jit_load64(tbl_p, off)
    if slot == 0
      jit_store64(tbl_p, off, nv)
      return 1
    if (slot & -16) == key
      jit_store64(tbl_p, off, nv)
      return 0
    idx = (idx + 1) & mask
  0

# Insert key as state 4 (heap_unmarked) ONLY if absent; returns 1 if inserted else 0.
fn js_gc_mt_mark_heap(tbl_p, mask, key) (i64 i64 i64) i64
  idx = js_gc_mt_hash(key, mask)
  while true
    off = idx << 3
    slot = jit_load64(tbl_p, off)
    if slot == 0
      jit_store64(tbl_p, off, key | 4)
      return 1
    return 0 if (slot & -16) == key
    idx = (idx + 1) & mask
  0

# Rehash all non-zero entries from old_p[0..old_cap) into new_p[0..new_mask].
fn js_gc_mt_rehash(old_p, old_cap, new_p, new_mask) (i64 i64 i64 i64) i64
  i = 0
  while i < old_cap
    slot = jit_load64(old_p, i << 3)
    if slot != 0
      key = slot & -16
      idx = js_gc_mt_hash(key, new_mask)
      while jit_load64(new_p, idx << 3) != 0
        idx = (idx + 1) & new_mask
      jit_store64(new_p, idx << 3, slot)
    i = i + 1
  0

JS_GC_MT_META = i64[4] # [0]=ptr, [1]=mask, [2]=cap, [3]=count
JS_GC_MT_META_P = [0 ## i64]
JS_GC_KEEP_BLOOM = i64[1024] # 65536-bit (8KB) bloom filter for JS_GC_KEEP keys (<0.1% FP even at keep=1000!)
JS_GC_KEEP_BLOOM_P = [0 ## i64]
JS_GC_SCAN_BUF = i64[4096]
JS_GC_SCAN_BUF_P = [0 ## i64]
JS_GC_NSTK_ARR = [nil]
JS_GC_NSTK_META = i64[3] # [0]=ptr, [1]=cap, [2]=top
JS_GC_NSTK_META_P = [0 ## i64]
JS_GC_CIDS = i64[8]      # [0]=Object, [1]=Env, [2]=Function, [3]=EnvN, [4]=Shape, [5]=Code, [6]=NativeFunction, [7]=Method
JS_GC_CIDS_P = [0 ## i64]
JS_GC_TRACE_PATH = [Env.get("BLADE_JS_GC_TRACE_PATH", "") == "1"]

fn js_gc_keep_bloom_clear(bp) (i64) i64
  jsr_memset_zero(bp, 8192)
  0

fn js_gc_keep_bloom_add(bp, key) (i64 i64) i64
  h = ((key ## u64) >> 4) * 0x9E37_79B9_7F4A_7C15
  b1 = ((h >> 48) & 65535) ## i64
  b2 = ((h >> 32) & 65535) ## i64
  o1 = (b1 >> 6) << 3
  jit_store64(bp, o1, jit_load64(bp, o1) | (1 << (b1 & 63)))
  o2 = (b2 >> 6) << 3
  jit_store64(bp, o2, jit_load64(bp, o2) | (1 << (b2 & 63)))
  0

fn js_gc_keep_bloom_has(bp, key) (i64 i64) i64
  h = ((key ## u64) >> 4) * 0x9E37_79B9_7F4A_7C15
  b1 = ((h >> 48) & 65535) ## i64
  return 0 if (jit_load64(bp, (b1 >> 6) << 3) & (1 << (b1 & 63))) == 0
  b2 = ((h >> 32) & 65535) ## i64
  return 0 if (jit_load64(bp, (b2 >> 6) << 3) & (1 << (b2 & 63))) == 0
  1

# Combined trace_key + mt_mark + count update in one native call:
#   0 = nil/atomic or already marked
#   1 = newly marked (push to stack)
#   2 = newly marked + needs js_gc_mt_grow()
fn js_gc_try_mark(meta_p, v_bits) (i64 i64) i64
  xk = js_gc_trace_key(v_bits)
  return 0 if xk == 0
  tbl_p = jit_load64(meta_p, 0)
  mask = jit_load64(meta_p, 8)
  res = js_gc_mt_mark(tbl_p, mask, xk)
  return 0 if res == 0
  if res == 2
    cnt = jit_load64(meta_p, 24) + 1
    jit_store64(meta_p, 24, cnt)
    return 2 if (cnt << 1) >= jit_load64(meta_p, 16)
  1

# Pure-ARM64 chunked heap pre-mark (state 4 = heap_unmarked) for ephemeron WeakMap pass.
fn js_gc_mark_heap_chunk(slots_p, start_i, hn, meta_p) (i64 i64 i64 i64) i64
  tbl_p = jit_load64(meta_p, 0)
  mask = jit_load64(meta_p, 8)
  lim = jit_load64(meta_p, 16) >> 1
  cnt = jit_load64(meta_p, 24)
  i = start_i
  while i < hn
    v = jit_load64(slots_p, i << 3)
    hk = js_gc_trace_key(v)
    if hk != 0
      added = js_gc_mt_mark_heap(tbl_p, mask, hk)
      if added != 0
        cnt = cnt + 1
        if cnt >= lim
          jit_store64(meta_p, 24, cnt)
          return i + 1
    i = i + 1
  jit_store64(meta_p, 24, cnt)
  i

# Pure-ARM64 chunked Array element scanner: marks all newly-reached traceable elements into out_p[0..out_cap),
# returning packed (next_i << 16) | (need_grow << 15) | out_n.
fn js_gc_scan_arr_chunk(slots_p, start_i, n, meta_p, out_p, out_cap) (i64 i64 i64 i64 i64 i64) i64
  tbl_p = jit_load64(meta_p, 0)
  mask = jit_load64(meta_p, 8)
  lim = jit_load64(meta_p, 16) >> 1
  cnt = jit_load64(meta_p, 24)
  i = start_i
  on = 0
  while i < n && on < out_cap
    v = jit_load64(slots_p, i << 3)
    if v != 0
      xk = js_gc_trace_key(v)
      if xk != 0
        res = js_gc_mt_mark(tbl_p, mask, xk)
        if res != 0
          jit_store64(out_p, on << 3, v)
          on = on + 1
          if res == 2
            cnt = cnt + 1
            if cnt >= lim
              jit_store64(meta_p, 24, cnt)
              return ((i + 1) << 16) | 32768 | on
    i = i + 1
  jit_store64(meta_p, 24, cnt)
  (i << 16) | on

# Inline-able native mark+push helper for js_gc_mark_native.
fn js_gc_mark_push_one(x, tbl_p, mask, stk_p, meta_p, top) (i64 i64 i64 i64 i64 i64) i64
  return top if x == 0
  xk = js_gc_trace_key(x)
  return top if xk == 0
  res = js_gc_mt_mark(tbl_p, mask, xk)
  return top if res == 0
  jit_store64(meta_p, 24, jit_load64(meta_p, 24) + 1) if res == 2
  jit_store64(stk_p, top << 3, x)
  top + 1

# Pure-ARM64 native mark loop over i64[] stack: traces JS:Object, JS:Env, JS:Function,
# JS:Method, JS:EnvN, JS:NativeFunction, JS:Shape, JS:Code, and plain polymorphic Arrays
# with ZERO is_a? / dynamic ivar dispatch / boxed stack overhead (~15x faster!).
# Returns:
#   0 = native stack completely empty (done!)
#   1 = needs mark-table or native-stack growth (caller grows and re-enters)
#   other v_bits = rare/bloom-hit/large-array object to trace via Tungsten js_gc_trace
fn js_gc_mark_native(meta_p, stk_meta_p, cids_p, keep_bp, has_keep) (i64 i64 i64 i64 i64) i64
  tbl_p = jit_load64(meta_p, 0)
  mask = jit_load64(meta_p, 8)
  lim = jit_load64(meta_p, 16) >> 1
  stk_p = jit_load64(stk_meta_p, 0)
  stk_cap = jit_load64(stk_meta_p, 8)
  top = jit_load64(stk_meta_p, 16)
  cid_obj = jit_load64(cids_p, 0)
  cid_env = jit_load64(cids_p, 8)
  cid_fn = jit_load64(cids_p, 16)
  cid_envn = jit_load64(cids_p, 24)
  cid_sh = jit_load64(cids_p, 32)
  cid_cd = jit_load64(cids_p, 40)
  cid_nf = jit_load64(cids_p, 48)
  cid_meth = jit_load64(cids_p, 56)
  while top > 0
    if top + 20 >= stk_cap || jit_load64(meta_p, 24) + 20 >= lim
      jit_store64(stk_meta_p, 16, top)
      return 1
    top = top - 1
    v = jit_load64(stk_p, top << 3)
    u = v ## u64
    if (u & 0xFFFF_0000_0000_000F) == 4 && u >= 16
      vk = (u & 0x0000_7FFF_FFFF_FFF0) ## i64
      cid = jit_load64(vk, 0) & 65535
      if cid == cid_obj
        if has_keep != 0 && js_gc_keep_bloom_has(keep_bp, vk) != 0
          jit_store64(stk_meta_p, 16, top)
          return v
        sh = jit_load64(vk, 8)
        shu = sh ## u64
        if (shu & 0xFFFF_0000_0000_000F) == 4 && shu >= 16
          pr = jit_load64((shu & 0x0000_7FFF_FFFF_FFF0) ## i64, 8)
          top = js_gc_mark_push_one(pr, tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 16), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 24), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 32), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 40), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 48), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 56), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 64), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 72), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 80), tbl_p, mask, stk_p, meta_p, top)
      elsif cid == cid_env
        top = js_gc_mark_push_one(jit_load64(vk, 8), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 16), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 24), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 32), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 40), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 48), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 56), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 64), tbl_p, mask, stk_p, meta_p, top)
      elsif cid == cid_fn || cid == cid_meth
        if has_keep != 0 && js_gc_keep_bloom_has(keep_bp, vk) != 0
          jit_store64(stk_meta_p, 16, top)
          return v
        sh = jit_load64(vk, 8)
        shu = sh ## u64
        if (shu & 0xFFFF_0000_0000_000F) == 4 && shu >= 16
          pr = jit_load64((shu & 0x0000_7FFF_FFFF_FFF0) ## i64, 8)
          top = js_gc_mark_push_one(pr, tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 16), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 32), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 40), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 48), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 56), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 64), tbl_p, mask, stk_p, meta_p, top)
        if cid == cid_meth
          top = js_gc_mark_push_one(jit_load64(vk, 72), tbl_p, mask, stk_p, meta_p, top)
          top = js_gc_mark_push_one(jit_load64(vk, 80), tbl_p, mask, stk_p, meta_p, top)
          top = js_gc_mark_push_one(jit_load64(vk, 88), tbl_p, mask, stk_p, meta_p, top)
          top = js_gc_mark_push_one(jit_load64(vk, 96), tbl_p, mask, stk_p, meta_p, top)
      elsif cid == cid_envn
        top = js_gc_mark_push_one(jit_load64(vk, 8), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 16), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 24), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 32), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 40), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 48), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 56), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 64), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 72), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 80), tbl_p, mask, stk_p, meta_p, top)
      elsif cid == cid_nf
        if has_keep != 0 && js_gc_keep_bloom_has(keep_bp, vk) != 0
          jit_store64(stk_meta_p, 16, top)
          return v
        sh = jit_load64(vk, 8)
        shu = sh ## u64
        if (shu & 0xFFFF_0000_0000_000F) == 4 && shu >= 16
          pr = jit_load64((shu & 0x0000_7FFF_FFFF_FFF0) ## i64, 8)
          top = js_gc_mark_push_one(pr, tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 16), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 48), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 56), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 64), tbl_p, mask, stk_p, meta_p, top)
        top = js_gc_mark_push_one(jit_load64(vk, 72), tbl_p, mask, stk_p, meta_p, top)
      elsif cid != cid_sh && cid != cid_cd
        jit_store64(stk_meta_p, 16, top)
        return v
    elsif (u >> 48) == 0xFFF4
      vk = (u & 0x0000_7FFF_FFFF_FFF0) ## i64
      if jb_ld_u8(vk + 1) == 65
        if (jb_ld_u8(vk + 2) & 4) != 0
          jit_store64(stk_meta_p, 16, top)
          return v
        sz = jit_load32(vk, 8)
        if sz > 0
          cnt = jit_load64(meta_p, 24)
          if sz > (stk_cap - top - 20) || sz > (lim - cnt - 20)
            jit_store64(stk_meta_p, 16, top)
            return v
          st = jit_load32(vk, 4)
          sl = jit_load64(vk, 16) + (st << 3)
          ai = 0
          while ai < sz
            top = js_gc_mark_push_one(jit_load64(sl, ai << 3), tbl_p, mask, stk_p, meta_p, top)
            ai = ai + 1
    else
      jit_store64(stk_meta_p, 16, top)
      return v
  jit_store64(stk_meta_p, 16, 0)
  0

# Combined single-probe sweep transition for heap key vk:
#   1 = live (transitioned 1 -> 2, keep in live list)
#   2 = already kept/dead duplicate (skip)
#   3 = dead (marked 3 in place)
#   4 = dead + newly inserted as 3 (caller should grow if needed)
fn js_gc_mt_sweep_one(meta_p, vk) (i64 i64) i64
  tbl_p = jit_load64(meta_p, 0)
  mask = jit_load64(meta_p, 8)
  idx = js_gc_mt_hash(vk, mask)
  while true
    off = idx << 3
    slot = jit_load64(tbl_p, off)
    if slot == 0
      jit_store64(tbl_p, off, vk | 3)
      cnt = jit_load64(meta_p, 24) + 1
      jit_store64(meta_p, 24, cnt)
      return (cnt << 1) >= jit_load64(meta_p, 16) ? 4 : 3
    if (slot & -16) == vk
      st = slot & 15
      if st == 1
        jit_store64(tbl_p, off, vk | 2)
        return 1
      if st == 4
        jit_store64(tbl_p, off, vk | 3)
        return 3
      return 2
    idx = (idx + 1) & mask
  2

-> js_gc_nstk_grow(need)
  old_arr = JS_GC_NSTK_ARR[0]
  old_p = JS_GC_NSTK_META[0]
  old_cap = JS_GC_NSTK_META[1]
  top = JS_GC_NSTK_META[2]
  nc = old_cap > 0 ? old_cap * 2 : 65536
  nc = nc * 2 while nc < need
  new_arr = i64[nc]
  new_p = jit_arr_slots_ptr(wvalue_bits(new_arr) ## i64)
  i = 0 ## i64
  while i < top
    jit_store64(new_p, i << 3, jit_load64(old_p, i << 3))
    i += 1
  JS_GC_NSTK_ARR[0] = new_arr
  JS_GC_NSTK_META[0] = new_p
  JS_GC_NSTK_META[1] = nc
  ccall("w_value_free_w", old_arr) if old_arr != nil
  nil

-> js_gc_mt_init(min_cap = 262144)
  JS_GC_MT_META_P[0] = jit_arr_slots_ptr(wvalue_bits(JS_GC_MT_META) ## i64) if JS_GC_MT_META_P[0] == 0
  JS_GC_KEEP_BLOOM_P[0] = jit_arr_slots_ptr(wvalue_bits(JS_GC_KEEP_BLOOM) ## i64) if JS_GC_KEEP_BLOOM_P[0] == 0
  JS_GC_SCAN_BUF_P[0] = jit_arr_slots_ptr(wvalue_bits(JS_GC_SCAN_BUF) ## i64) if JS_GC_SCAN_BUF_P[0] == 0
  JS_GC_NSTK_META_P[0] = jit_arr_slots_ptr(wvalue_bits(JS_GC_NSTK_META) ## i64) if JS_GC_NSTK_META_P[0] == 0
  if JS_GC_NSTK_ARR[0] == nil
    ns = i64[65536]
    JS_GC_NSTK_ARR[0] = ns
    JS_GC_NSTK_META[0] = jit_arr_slots_ptr(wvalue_bits(ns) ## i64)
    JS_GC_NSTK_META[1] = 65536
  JS_GC_NSTK_META[2] = 0
  if JS_GC_CIDS_P[0] == 0
    JS_GC_CIDS_P[0] = jit_arr_slots_ptr(wvalue_bits(JS_GC_CIDS) ## i64)
    d0 = JS:Object.new(nil)
    d1 = JS:Env.new(nil)
    d2 = JS:Function.new(nil, nil, nil)
    d3 = JS:EnvN.new(nil, 0)
    d4 = JS:Shape.new(nil, nil, nil, 0, 0, 0, 0)
    d5 = JS:Code.new("", 0, 0, 0)
    d6 = JS:NativeFunction.new(nil, nil, "", 0)
    d7 = JS:Method.new(nil, nil, nil)
    JS_GC_CIDS[0] = jit_obj_clsid(wvalue_bits(d0) ## i64)
    JS_GC_CIDS[1] = jit_obj_clsid(wvalue_bits(d1) ## i64)
    JS_GC_CIDS[2] = jit_obj_clsid(wvalue_bits(d2) ## i64)
    JS_GC_CIDS[3] = jit_obj_clsid(wvalue_bits(d3) ## i64)
    JS_GC_CIDS[4] = jit_obj_clsid(wvalue_bits(d4) ## i64)
    JS_GC_CIDS[5] = jit_obj_clsid(wvalue_bits(d5) ## i64)
    JS_GC_CIDS[6] = jit_obj_clsid(wvalue_bits(d6) ## i64)
    JS_GC_CIDS[7] = jit_obj_clsid(wvalue_bits(d7) ## i64)
    ccall("w_value_free_w", d0)
    ccall("w_value_free_w", d1)
    ccall("w_value_free_w", d2)
    ccall("w_value_free_w", d3)
    ccall("w_value_free_w", d4)
    ccall("w_value_free_w", d5)
    ccall("w_value_free_w", d6)
    ccall("w_value_free_w", d7)
  cap = JS_GC_MT_META[2]
  if cap == 0 || cap < min_cap
    nc = cap > 0 ? cap : 262144
    nc = nc * 2 while nc < min_cap
    js_gc_mt_replace(nc, false)
  else
    jsr_memset_zero(JS_GC_MT_META[0], cap * 8)
  JS_GC_MT_META[3] = 0
  nil

# The table holds address keys and state bits, never owning references.
# Charging it to the nursery can trigger a native collection during JS
# marking, before we have released any of the unreachable JS objects.
# Keep one zero-filled scratch buffer per engine, as for the old array.
fn js_gc_mt_alloc(cap) (i64) i64
  ccall_nobox("calloc", cap, 8 ## i64) ## i64

fn js_gc_mt_free(ptr) (i64) i64
  ccall_nobox("free", ptr)
  0

-> js_gc_mt_replace(nc, preserve)
  old_p = JS_GC_MT_META[0]
  new_p = js_gc_mt_alloc(nc)
  raise "Cannot allocate JavaScript mark table" if new_p == 0
  js_gc_mt_rehash(old_p, JS_GC_MT_META[2], new_p, nc - 1) if preserve
  JS_GC_MT_META[0] = new_p
  JS_GC_MT_META[1] = nc - 1
  JS_GC_MT_META[2] = nc
  js_gc_mt_free(old_p) if old_p != 0
  nil

-> js_gc_mt_grow
  js_gc_mt_replace(JS_GC_MT_META[2] * 2, true)

-> js_gc_mt_release
  ptr = JS_GC_MT_META[0]
  JS_GC_MT_META[0] = 0
  JS_GC_MT_META[1] = 0
  JS_GC_MT_META[2] = 0
  JS_GC_MT_META[3] = 0
  js_gc_mt_free(ptr) if ptr != 0
  nil

-> js_gc_mt_set_checked(key, st)
  added = js_gc_mt_set(JS_GC_MT_META[0], JS_GC_MT_META[1], key, st)
  if added != 0
    cnt = JS_GC_MT_META[3] + 1
    JS_GC_MT_META[3] = cnt
    js_gc_mt_grow() if cnt * 2 >= JS_GC_MT_META[2]
  nil

-> js_gc_atomic?(v)
  js_gc_trace_key(wvalue_bits(v) ## i64) == 0

-> js_gc_push(stack, x)
  return nil if x == nil
  if JS_GC_VP[0] == nil
    res = js_gc_try_mark(JS_GC_MT_META_P[0], wvalue_bits(x) ## i64)
    return nil if res == 0
    js_gc_mt_grow() if res == 2
    stack.push(x)
    return nil
  xk = js_gc_trace_key(wvalue_bits(x) ## i64)
  return nil if xk == 0
  res = js_gc_mt_mark(JS_GC_MT_META[0], JS_GC_MT_META[1], xk)
  return nil if res == 0
  if res == 2
    cnt = JS_GC_MT_META[3] + 1
    JS_GC_MT_META[3] = cnt
    js_gc_mt_grow() if cnt * 2 >= JS_GC_MT_META[2]
  vp = JS_GC_VP[0]
  vp[xk] = [JS_GC_VFROM[0], JS_GC_VLBL[0]] if !vp.has_key?(xk)
  stack.push(x)
  nil

-> js_gc_push_root(stack, x, lbl)
  if JS_GC_VP[0] != nil
    JS_GC_VFROM[0] = 0
    JS_GC_VLBL[0] = lbl
  js_gc_push(stack, x)
  nil

-> js_gc_jobs_safe?(r)
  return true if r == nil
  q = r.jobs
  return true if q == nil
  h = q.head
  t = q.tail
  m = q.mask
  while h != t
    return false if q.kinds[h] == JOB_LAMBDA
    h = (h + 1) & m
  true

JS_GC_BACKEDGE_ON = [Env.get("BLADE_JS_GC_BACKEDGE", "") == "1"]

# Safepoint between browser tasks / scripts.
-> js_gc_idle(extra)
  return nil if !JS_GC_ON[0] || JS_GC_HEAP.size < JS_GC_NEXT[0]
  return nil if JS_CUR_ACT[0] != nil || JS_CALL_DEPTH[0] != 0
  r = JS_REALM[0]
  return nil if r != nil && !js_gc_jobs_safe?(r)
  js_gc_collect(extra, "idle")

# Forced collection on page teardown / tab close (when no JS frame is active).
-> js_gc_force
  return nil if !JS_GC_ON[0] || JS_GC_HEAP.size == 0
  return nil if JS_CUR_ACT[0] != nil || JS_CALL_DEPTH[0] != 0
  r = JS_REALM[0]
  return nil if r != nil && !js_gc_jobs_safe?(r)
  js_gc_collect(nil, "force")

# Safepoint at a top-level script loop back-edge (opt-in: nested for-of/for-in hold native stack refs).
-> js_gc_backedge(act)
  return nil if !JS_GC_BACKEDGE_ON[0] || !JS_GC_ON[0] || JS_GC_HEAP.size < JS_GC_NEXT[0]
  return nil if JS_CALL_DEPTH[0] != 0 || act == nil || act.caller != nil || act.f == nil || !act.f.script || act.f.analysis.eval_mode
  r = JS_REALM[0]
  return nil if r != nil && !js_gc_jobs_safe?(r)
  js_gc_collect(act, "backedge")

# Native-accelerated mark drain loop (uses pure-ARM64 js_gc_mark_native when VP tracing is off).
-> js_gc_drain_mark(stack, live_wms)
  if JS_GC_VP[0] != nil
    while stack.size > 0
      JS_GC_LOG_COUNTS[0] = JS_GC_LOG_COUNTS[0] + 1 if JS_GC_LOG[0]
      js_gc_trace(stack.pop, stack, live_wms)
    return nil
  mp = JS_GC_MT_META_P[0]
  sp = JS_GC_NSTK_META_P[0]
  cp = JS_GC_CIDS_P[0]
  bp = JS_GC_KEEP_BLOOM_P[0]
  hk = JS_GC_KEEP.size > 0 ? (1 ## i64) : (0 ## i64)
  while stack.size > 0 || JS_GC_NSTK_META[2] > 0
    sn = stack.size
    if sn > 0
      top = JS_GC_NSTK_META[2]
      js_gc_nstk_grow(top + sn + 64) if top + sn + 64 >= JS_GC_NSTK_META[1]
      dst_p = JS_GC_NSTK_META[0]
      si = 0
      while si < sn
        jit_store64(dst_p, (top + si) << 3, wvalue_bits(stack[si]) ## i64)
        si += 1
      JS_GC_NSTK_META[2] = top + sn
      stack.clear
    rv = js_gc_mark_native(mp, sp, cp, bp, hk)
    if rv == 0
      break
    elsif rv == 1
      js_gc_mt_grow() if JS_GC_MT_META[3] * 2 + 64 >= JS_GC_MT_META[2]
      js_gc_nstk_grow(JS_GC_NSTK_META[2] + 64) if JS_GC_NSTK_META[2] + 64 >= JS_GC_NSTK_META[1]
    else
      JS_GC_LOG_COUNTS[0] = JS_GC_LOG_COUNTS[0] + 1 if JS_GC_LOG[0]
      js_gc_trace(wvalue_from_bits(rv), stack, live_wms)
  nil

# Run a full mark-sweep cycle (also callable from $262.gc() when BLADE_JS_GC=1).
-> js_gc_collect(extra = nil, why = "manual")
  return nil if !JS_GC_ON[0]
  t0 = clock() * ~1000.0
  # Pre-size flat mark table so typical cycles do ZERO resizes (heap * 3 rounded up, min 262144).
  hn0 = JS_GC_HEAP.size
  js_gc_mt_init(hn0 * 3 > 262144 ? hn0 * 3 : 262144)
  bp = JS_GC_KEEP_BLOOM_P[0]
  if JS_GC_KEEP.size > 0
    js_gc_keep_bloom_clear(bp)
    JS_GC_KEEP.each ->(kk, _) js_gc_keep_bloom_add(bp, kk ## i64)
  stack = []
  live_wms = []
  JS_GC_VP[0] = (JS_GC_VERIFY[0] && JS_GC_TRACE_PATH[0]) ? {} : nil
  JS_GC_VFAIL[0] = 0
  if JS_GC_LOG[0]
    JS_GC_LOG_CLS[0] = {}
    JS_GC_LOG_COUNTS[0] = 0
    JS_GC_LOG_COUNTS[1] = 0
    JS_GC_LOG_COUNTS[2] = 0
    JS_GC_LOG_COUNTS[3] = 0
  # ---- 1. Push roots ----
  js_gc_push_root(stack, extra, "ROOT:extra") if extra != nil
  js_gc_push_root(stack, JS_CUR_ACT[0], "ROOT:JS_CUR_ACT") if JS_CUR_ACT[0] != nil
  js_gc_push_root(stack, JS_REALM[0], "ROOT:JS_REALM") if JS_REALM[0] != nil
  i = 0
  while i < JS_GC_REALMS.size
    js_gc_push_root(stack, JS_GC_REALMS[i], "ROOT:REALM\[" + i.to_s + "]")
    i += 1
  i = 0
  while i < JS_GC_ROOTS.size
    rt_v = JS_GC_ROOTS[i]
    js_gc_push_root(stack, rt_v, JS_GC_VERIFY[0] ? ("ROOT:GC_ROOT\[" + i.to_s + ":" + ccall("w_class_name", rt_v).to_s + "]") : "ROOT:GC_ROOT")
    i += 1
  js_gc_push_root(stack, JS_UNHANDLED, "ROOT:JS_UNHANDLED")
  js_gc_push_root(stack, JS_LEXICAL, "ROOT:JS_LEXICAL")
  js_gc_push_root(stack, JS_GLOBAL_VARS, "ROOT:JS_GLOBAL_VARS")
  js_gc_push_root(stack, JS_POLY_KEEP, "ROOT:JS_POLY_KEEP")
  js_gc_push_root(stack, JS_RX_REALM, "ROOT:JS_RX_REALM")
  js_gc_push_root(stack, JIT_CODE_KEEP, "ROOT:JIT_CODE_KEEP")
  js_gc_push_root(stack, JIT_RT_KEEP, "ROOT:JIT_RT_KEEP")
  js_gc_push_root(stack, JS_WAITERS, "ROOT:JS_WAITERS")
  js_gc_push_root(stack, WK_TC, "ROOT:WK_TC")
  js_gc_push_root(stack, JS_NEW_TARGET, "ROOT:JS_NEW_TARGET")
  js_gc_push_root(stack, JS_ARR_REALM_PROTO, "ROOT:JS_ARR_REALM_PROTO")
  js_gc_push_root(stack, JS_RX_STR_KEEP, "ROOT:JS_RX_STR_KEEP")
  js_gc_push_root(stack, JS_MODULES, "ROOT:JS_MODULES")
  # ---- 2. Mark ----
  js_gc_drain_mark(stack, live_wms)
  t_mark_done = clock() * ~1000.0
  # ---- 3. Ephemeron WeakMap fixed-point (pure-ARM64 heap pre-mark, ZERO WHash!) ----
  if live_wms.size > 0
    hn = JS_GC_HEAP.size
    if hn > 0
      hb = wvalue_bits(JS_GC_HEAP) ## i64
      hsl = jit_arr_slots_ptr(hb) + jb_arr_start(hb) * 8
      mp = JS_GC_MT_META_P[0]
      hi = 0 ## i64
      while hi < (hn ## i64)
        hi = js_gc_mark_heap_chunk(hsl, hi, hn ## i64, mp)
        js_gc_mt_grow() if hi < (hn ## i64)
    changed = true
    while changed
      changed = false
      wi = 0
      while wi < live_wms.size
        wm = live_wms[wi]
        wi += 1
        if wm.cls == "WeakMap" && wm.internal.is_a?(JS:MapData)
          d = wm.internal
          ki = 0
          kn = d.keys.size
          while ki < kn
            k = d.keys[ki]
            if k != JS_HOLE
              kb = wvalue_bits(k) ## i64
              is_dh = jsr_is_dom(kb) != 0
              kk = is_dh ? 0 : js_gc_trace_key(kb)
              if is_dh || kk != 0
                kst = is_dh ? 1 : js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], kk)
                # Live if: DOM handle, marked (1), or non-heap static object (0; not state 4).
                if is_dh || kst == 1 || kst == 0
                  val = d.vals[ki]
                  if val != nil
                    res = js_gc_try_mark(JS_GC_MT_META_P[0], wvalue_bits(val) ## i64)
                    if res != 0
                      js_gc_mt_grow() if res == 2
                      stack.push(val)
                      changed = true
            ki += 1
      js_gc_drain_mark(stack, live_wms)
  mark_end = clock() * ~1000.0
  # Verify no previously-freed JS_GC_DEAD object was resurrected (works with native mark loop too!).
  if JS_GC_VERIFY[0] && JS_GC_DEAD.size > 0
    mp_v = JS_GC_MT_META[0]
    mm_v = JS_GC_MT_META[1]
    resurrected = []
    JS_GC_DEAD.each ->(dk, info)
      if js_gc_mt_get(mp_v, mm_v, dk ## i64) == 1
        resurrected.push([dk, info])
    ri_v = 0
    while ri_v < resurrected.size
      dk = resurrected[ri_v][0]
      info = resurrected[ri_v][1]
      cn = info.is_a?(Array) ? info[1].to_s : info.to_s
      killed_at = info.is_a?(Array) && info.size > 2 ? info[2].to_s : "?"
      JS_GC_VFAIL[0] = JS_GC_VFAIL[0] + 1
      ccall("w_eputs", "\[jsn gc VERIFY FAIL] resurrected dead " + cn + " (killed@" + killed_at + ")") if JS_GC_VFAIL[0] <= 25
      JS_GC_DEAD.delete(dk)
      ri_v += 1
    ccall("w_value_free_w", resurrected)
  # Prune JS_GC_KEEP for any object (including non-heap JS:NativeFunction!) not reached during Mark.
  if JS_GC_KEEP.size > 0
    dead_keep = []
    mp = JS_GC_MT_META[0]
    mm = JS_GC_MT_META[1]
    JS_GC_KEEP.each ->(kk, _)
      st_k = js_gc_mt_get(mp, mm, kk ## i64)
      dead_keep.push(kk) if st_k != 1
    ki = 0
    while ki < dead_keep.size
      JS_GC_KEEP.delete(dead_keep[ki])
      ki += 1
    ccall("w_value_free_w", dead_keep)
  # Partition heap: single-probe native transition (1->2 keep; 0/4->3 dead)!
  has_weak = live_wms.size > 0 || JS_GC_WEAK_REFS.size > 0 || JS_GC_FIN_REGS.size > 0 || JS_AEXT_KEEP.size > 0 || JS_ROOT_KEEP.size > 0
  # Compact the registry in place. Only an already visited slot can
  # be overwritten. Keep deferred objects alive until weak processing
  # has finished, and leave the mark table's duplicate handling intact.
  live_n = 0
  # Native collection retains the registry until compaction and traces
  # the weak side tables until cleanup. No manual release list is needed
  # in that mode. Verification still records every unreachable object.
  release = !JS_NATIVE_HEAP || JS_GC_VERIFY[0]
  dead = has_weak && release ? [] : nil
  freed = 0
  hn = JS_GC_HEAP.size
  hi = 0
  meta_p = JS_GC_MT_META_P[0]
  while hi < hn
    v = JS_GC_HEAP[hi]
    hi += 1
    vk = js_gc_key(wvalue_bits(v) ## i64)
    rc = js_gc_mt_sweep_one(meta_p, vk)
    if rc == 1
      JS_GC_HEAP[live_n] = v if live_n != hi - 1
      live_n += 1
    elsif rc == 3 || rc == 4
      js_gc_mt_grow() if rc == 4
      if release
        if has_weak
          dead.push(v)
        elsif JS_GC_VERIFY[0]
          JS_GC_DEAD[vk] = [v, ccall("w_class_name", v), why + "#" + JS_GC_STATS[0].to_s]
        else
          js_gc_free(v)
      freed += 1
  # The private registry is an owned, unshifted WValue array. Shrink
  # its logical length only. No live entries move during weak callbacks.
  jsr_arr_set_size_raw(wvalue_bits(JS_GC_HEAP) ## i64, live_n ## i64)
  # Prune JS_RX_REALM and JS_ARR_REALM_PROTO once over their tiny tables (not 150K per-object deletes!).
  if JS_RX_REALM.size > 0
    dead_rx = []
    mp = JS_GC_MT_META[0]
    mm = JS_GC_MT_META[1]
    JS_RX_REALM.each ->(kk, _) dead_rx.push(kk) if js_gc_mt_get(mp, mm, kk ## i64) == 3
    ri = 0
    while ri < dead_rx.size
      JS_RX_REALM.delete(dead_rx[ri])
      ri += 1
    ccall("w_value_free_w", dead_rx)
  if JS_ARR_REALM_PROTO.size > 0
    dead_ap = []
    mp = JS_GC_MT_META[0]
    mm = JS_GC_MT_META[1]
    JS_ARR_REALM_PROTO.each ->(kk, _) dead_ap.push(kk) if js_gc_mt_get(mp, mm, kk ## i64) == 3
    ai = 0
    while ai < dead_ap.size
      JS_ARR_REALM_PROTO.delete(dead_ap[ai])
      ai += 1
    ccall("w_value_free_w", dead_ap)
  # ---- 4. Weak clearing (while dead objects are still intact so MapData removal works!) ----
  if has_weak
    wi = 0
    while wi < live_wms.size
      wm = live_wms[wi]
      wi += 1
      d = wm.internal
      if d.is_a?(JS:MapData)
        ki = 0
        kn = d.keys.size
        while ki < kn
          k = d.keys[ki]
          if k != JS_HOLE
            kk = js_gc_trace_key(wvalue_bits(k) ## i64)
            js_map_remove(d, k) if kk != 0 && js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], kk) == 3
          ki += 1
    # WeakRef and FinalizationRegistry are Special objects. An
    # unregistered wrapper may never get a sweep entry (state 3).
    # Keep only a marked wrapper (1), or one kept by sweep (2).
    if JS_GC_WEAK_REFS.size > 0
      keep_wr = []
      wi = 0
      while wi < JS_GC_WEAK_REFS.size
        wr = JS_GC_WEAK_REFS[wi]
        wi += 1
        wrk = js_gc_key(wvalue_bits(wr) ## i64)
        wrapper_state = js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], wrk)
        if wrapper_state == 1 || wrapper_state == 2
          t = wr.internal
          if t != nil
            tk = js_gc_trace_key(wvalue_bits(t) ## i64)
            wr.internal = nil if tk != 0 && js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], tk) == 3
          keep_wr.push(wr) if wr.internal != nil
      JS_GC_WEAK_REFS.clear
      keep_wr.each ->(x) JS_GC_WEAK_REFS.push(x)
      ccall("w_value_free_w", keep_wr)
    if JS_GC_FIN_REGS.size > 0
      r_cur = JS_REALM[0]
      keep_fr = []
      fi = 0
      while fi < JS_GC_FIN_REGS.size
        fr = JS_GC_FIN_REGS[fi]
        fi += 1
        frk = js_gc_key(wvalue_bits(fr) ## i64)
        wrapper_state = js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], frk)
        if wrapper_state == 1 || wrapper_state == 2
          recs = fr.s0
          if recs.is_a?(Array) && recs.size > 0
            rem = []
            ri = 0
            while ri < recs.size
              rec = recs[ri]
              ri += 1
              tk = js_gc_key(wvalue_bits(rec[0]) ## i64)
              if js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], tk) == 3
                cb = fr.internal
                held = rec[1]
                r_cur.jobs.push_rx_prom(nil, cb, held, 0) if r_cur != nil && cb != nil
              else
                rem.push(rec)
            fr.s0 = rem
          keep_fr.push(fr)
      JS_GC_FIN_REGS.clear
      keep_fr.each ->(x) JS_GC_FIN_REGS.push(x)
      ccall("w_value_free_w", keep_fr)
    if JS_AEXT_KEEP.size > 0
      dead_aext = []
      JS_AEXT_KEEP.each ->(k, a)
        ak = js_gc_key(wvalue_bits(a) ## i64)
        dead_aext.push(k) if js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], ak) == 3
      di = 0
      while di < dead_aext.size
        dk = dead_aext[di]
        di += 1
        ext = JS_AEXT[dk]
        JS_AEXT.delete(dk)
        JS_AEXT_KEEP.delete(dk)
        if ext != nil
          ek = js_gc_key(wvalue_bits(ext) ## i64)
          st_e = js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], ek)
          ccall("w_value_free_w", ext) if (st_e == 0 || st_e == 4) && !JS_GC_VERIFY[0]
      ccall("w_value_free_w", dead_aext)
    if JS_ROOT_KEEP.size > 0
      keep_rk = []
      ri = 0
      while ri < JS_ROOT_KEEP.size
        pr = JS_ROOT_KEEP[ri]
        ri += 1
        pk = js_gc_key(wvalue_bits(pr) ## i64)
        # A built-in prototype first used after boot isn't in the JS
        # allocation list. It can be unmarked (0) without being swept (3).
        state = js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], pk)
        if state == 0 || state == 3
          h = JS_ROOTS[pk]
          JS_ROOTS.delete(pk)
          ccall("w_value_free_w", h) if h != nil && !JS_GC_VERIFY[0]
        else
          keep_rk.push(pr)
      JS_ROOT_KEEP.clear
      keep_rk.each ->(x) JS_ROOT_KEEP.push(x)
      ccall("w_value_free_w", keep_rk)
    if dead != nil
      # Free deferred dead objects now that weak references have been cleared!
      di = 0
      while di < dead.size
        if JS_GC_VERIFY[0]
          dv = dead[di]
          JS_GC_DEAD[js_gc_key(wvalue_bits(dv) ## i64)] = [dv, ccall("w_class_name", dv), why + "#" + JS_GC_STATS[0].to_s]
        else
          js_gc_free(dead[di])
        di += 1
      ccall("w_value_free_w", dead)
  js_poly_ic_clear()
  # ---- 5. Free scratch tables ----
  js_gc_mt_release() if live_n == 0 && JS_GC_REALMS.size == 0
  wm_count = live_wms.size
  ccall("w_value_free_w", live_wms)
  ccall("w_value_free_w", stack)
  if JS_GC_VP[0] != nil
    ccall("w_value_free_w", JS_GC_VP[0])
    JS_GC_VP[0] = nil
  finish = clock() * ~1000.0
  dt = (finish - t0).to_i
  JS_GC_STATS[0] += 1
  JS_GC_STATS[1] += freed
  JS_GC_STATS[2] = dt
  JS_GC_STATS[3] = live_n
  JS_GC_NEXT[0] = live_n + (live_n > JS_GC_BASE[0] ? live_n : JS_GC_BASE[0])
  observer = JS_GC_OBSERVER[0]
  observer.call(why, [((finish - t0) * ~1000.0).round, ((mark_end - t0) * ~1000.0).round, ((finish - mark_end) * ~1000.0).round, live_n, freed]) if observer != nil
  js_prof_gc_done(why, finish - t0, freed, live_n) if JS_PROF_ON[0]
  ccall("w_eputs", "\[jsn gc " + why + "] freed " + freed.to_s + " live " + live_n.to_s + " in " + dt.to_s + " ms (mark=" + (t_mark_done - t0).round(1).to_s + " ephem=" + (mark_end - t_mark_done).round(1).to_s + " sweep=" + (finish - mark_end).round(1).to_s + " mt=" + JS_GC_MT_META[3].to_s + "/" + JS_GC_MT_META[2].to_s + " pop=" + JS_GC_LOG_COUNTS[0].to_s + " refl=" + JS_GC_LOG_COUNTS[3].to_s + " wms=" + wm_count.to_s + " keep=" + JS_GC_KEEP.size.to_s + ")") if JS_GC_LOG[0]
  if JS_GC_LOG[0] && JS_GC_LOG_CLS[0] != nil
    pairs = []
    JS_GC_LOG_CLS[0].each ->(k, v) pairs.push([v, k])
    pairs = pairs.sort_by(->(p) 0 - p[0])
    top_s = ""
    pi = 0
    while pi < pairs.size && pi < 10
      top_s = top_s + " " + pairs[pi][1].to_s + "=" + pairs[pi][0].to_s
      pi += 1
    ccall("w_eputs", "\[jsn gc refl-top]" + top_s) if top_s.size > 0
    JS_GC_LOG_CLS[0] = nil
  nil

-> js_gc_trace(v, stack, live_wms)
  vk = js_gc_key(wvalue_bits(v) ## i64)
  if JS_GC_VERIFY[0] && JS_GC_DEAD.has_key?(vk)
    info = JS_GC_DEAD[vk]
    cn = info.is_a?(Array) ? info[1].to_s : info.to_s
    killed_at = info.is_a?(Array) && info.size > 2 ? info[2].to_s : "?"
    JS_GC_VFAIL[0] = JS_GC_VFAIL[0] + 1
    if JS_GC_VFAIL[0] <= 25
      chain = cn
      vp = JS_GC_VP[0]
      if vp != nil
        cur = vk
        hops = 0
        while hops < 16 && vp.has_key?(cur)
          pe = vp[cur]
          chain = chain + " <- " + pe[1].to_s
          cur = pe[0]
          break if cur == 0
          hops += 1
      ccall("w_eputs", "\[jsn gc VERIFY FAIL] resurrected dead " + cn + " (killed@" + killed_at + ") path: " + chain)
    JS_GC_DEAD.delete(vk)
  if JS_GC_VP[0] != nil
    JS_GC_VFROM[0] = vk
    lbl = ccall("w_class_name", v).to_s
    if v.is_a?(JS:Function) && v.code != nil && v.code.node != nil
      lbl = lbl + "(" + v.code.node.name.to_s + ")"
    JS_GC_VLBL[0] = lbl
  # Every JS:Base object carries its [[Prototype]] inside @shape.proto — trace it so custom
  # prototypes (class/Object.create) are never collected while live instances still point to them!
  if v.is_a?(JS:Base)
    sh = v.shape
    js_gc_push(stack, sh.proto) if sh != nil && sh.proto != nil
    if JS_GC_KEEP.size > 0 && js_gc_keep_bloom_has(JS_GC_KEEP_BLOOM_P[0], vk) != 0
      kp = JS_GC_KEEP[vk]
      js_gc_push(stack, kp[1]) if kp != nil && kp[0] == v
  # Fast direct-ivar dispatch ordered by real-world frequency (ZERO reflection overhead, skip nil inline!)
  if v.is_a?(JS:Object)
    js_gc_push(stack, v.ext) if v.ext != nil
    js_gc_push(stack, v.s0) if v.s0 != nil
    js_gc_push(stack, v.s1) if v.s1 != nil
    js_gc_push(stack, v.s2) if v.s2 != nil
    js_gc_push(stack, v.s3) if v.s3 != nil
    js_gc_push(stack, v.s4) if v.s4 != nil
    js_gc_push(stack, v.s5) if v.s5 != nil
    js_gc_push(stack, v.s6) if v.s6 != nil
    js_gc_push(stack, v.s7) if v.s7 != nil
    return nil
  if v.is_a?(JS:Env)
    js_gc_push(stack, v.up) if v.up != nil
    js_gc_push(stack, v.v0) if v.v0 != nil
    js_gc_push(stack, v.v1) if v.v1 != nil
    js_gc_push(stack, v.v2) if v.v2 != nil
    js_gc_push(stack, v.v3) if v.v3 != nil
    js_gc_push(stack, v.v4) if v.v4 != nil
    js_gc_push(stack, v.v5) if v.v5 != nil
    js_gc_push(stack, v.v6) if v.v6 != nil
    return nil
  if v.is_a?(JS:Function)
    js_gc_push(stack, v.env) if v.env != nil
    js_gc_push(stack, v.ext) if v.ext != nil
    js_gc_push(stack, v.s0) if v.s0 != nil
    js_gc_push(stack, v.s1) if v.s1 != nil
    js_gc_push(stack, v.s2) if v.s2 != nil
    js_gc_push(stack, v.s3) if v.s3 != nil
    if v.is_a?(JS:Method)
      js_gc_push(stack, v.home) if v.home != nil
      js_gc_push(stack, v.fields) if v.fields != nil
      js_gc_push(stack, v.privs) if v.privs != nil
      js_gc_push(stack, v.inits) if v.inits != nil
    return nil
  if v.is_a?(Array)
    # Only polymorphic WValue arrays (ebits == 65) can hold heap references; skip ByteArray / i64[] / f64[] in O(1)!
    return nil if jb_ld_u8(vk + 1) != 65
    vb = wvalue_bits(v) ## i64
    n = v.size
    if n > 0
      if JS_GC_VP[0] == nil
        sl = jit_arr_slots_ptr(vb) + jb_arr_start(vb) * 8
        mp = JS_GC_MT_META_P[0]
        sp = JS_GC_SCAN_BUF_P[0]
        ai = 0 ## i64
        while ai < (n ## i64)
          rv = js_gc_scan_arr_chunk(sl, ai, n ## i64, mp, sp, 4096)
          on = rv & 32767
          js_gc_mt_grow() if (rv & 32768) != 0
          ai = rv >> 16
          k = 0
          while k < on
            stack.push(wvalue_from_bits(JS_GC_SCAN_BUF[k]))
            k += 1
      else
        i = 0
        while i < n
          el = v[i]
          js_gc_push(stack, el) if el != nil
          i += 1
    if (jsr_aflags(vb) & JS_AF_EXT) != 0
      ext = JS_AEXT[vk]
      js_gc_push(stack, ext) if ext != nil
    return nil
  if v.is_a?(Hash)
    v.each ->(k, x)
      js_gc_push(stack, k)
      js_gc_push(stack, x)
    return nil
  if v.is_a?(JS:EnvN)
    js_gc_push(stack, v.up) if v.up != nil
    js_gc_push(stack, v.v0) if v.v0 != nil
    js_gc_push(stack, v.v1) if v.v1 != nil
    js_gc_push(stack, v.v2) if v.v2 != nil
    js_gc_push(stack, v.v3) if v.v3 != nil
    js_gc_push(stack, v.v4) if v.v4 != nil
    js_gc_push(stack, v.v5) if v.v5 != nil
    js_gc_push(stack, v.v6) if v.v6 != nil
    js_gc_push(stack, v.vars) if v.vars != nil
    js_gc_push(stack, v.dyn) if v.dyn != nil
    return nil
  if v.is_a?(JS:NativeFunction)
    js_gc_push(stack, v.ext) if v.ext != nil
    js_gc_push(stack, v.data) if v.data != nil
    js_gc_push(stack, v.s0) if v.s0 != nil
    js_gc_push(stack, v.s1) if v.s1 != nil
    js_gc_push(stack, v.realm) if v.realm != nil
    return nil
  if v.is_a?(JS:Shape) || v.is_a?(JS:Code)
    return nil
  if v.is_a?(JS:Promise)
    js_gc_push(stack, v.ext) if v.ext != nil
    js_gc_push(stack, v.value) if v.value != nil
    js_gc_push(stack, v.reactions) if v.reactions != nil
    js_gc_push(stack, v.rx_target) if v.rx_target != nil
    js_gc_push(stack, v.rx_on_f) if v.rx_on_f != nil
    js_gc_push(stack, v.rx_on_r) if v.rx_on_r != nil
    return nil
  if v.is_a?(JS:GlobalCell)
    js_gc_push(stack, v.fast) if v.fast != nil
    js_gc_push(stack, v.store) if v.store != nil
    return nil
  if v.is_a?(JS:WithEnv)
    js_gc_push(stack, v.up) if v.up != nil
    js_gc_push(stack, v.obj) if v.obj != nil
    return nil
  if v.is_a?(JS:GlobalObject)
    js_gc_push(stack, v.cells) if v.cells != nil
    js_gc_push(stack, v.ext) if v.ext != nil
    js_gc_push(stack, v.internal) if v.internal != nil
    js_gc_push(stack, v.priv_handlers) if v.priv_handlers != nil
    return nil
  if v.is_a?(JS:Generator)
    js_gc_push(stack, v.ext) if v.ext != nil
    js_gc_push(stack, v.frame) if v.frame != nil
    js_gc_push(stack, v.s0) if v.s0 != nil
    js_gc_push(stack, v.s1) if v.s1 != nil
    js_gc_push(stack, v.s2) if v.s2 != nil
    js_gc_push(stack, v.s3) if v.s3 != nil
    return nil
  if v.is_a?(JS:AsyncGen)
    js_gc_push(stack, v.ext) if v.ext != nil
    js_gc_push(stack, v.frame) if v.frame != nil
    js_gc_push(stack, v.queue) if v.queue != nil
    js_gc_push(stack, v.s0) if v.s0 != nil
    js_gc_push(stack, v.s1) if v.s1 != nil
    js_gc_push(stack, v.s2) if v.s2 != nil
    js_gc_push(stack, v.s3) if v.s3 != nil
    return nil
  if v.is_a?(JS:SmFrame)
    js_gc_push(stack, v.act)
    js_gc_push(stack, v.vstack)
    js_gc_push(stack, v.tries)
    js_gc_push(stack, v.pendings)
    js_gc_push(stack, v.env_stack)
    js_gc_push(stack, v.iters)
    js_gc_push(stack, v.temps)
    js_gc_push(stack, v.disps)
    js_gc_push(stack, v.disp_awaiting)
    js_gc_push(stack, v.promise)
    js_gc_push(stack, v.async_gen)
    js_gc_push(stack, v.ystar_rec)
    js_gc_push(stack, v.result_val)
    return nil
  if v.is_a?(JS:Realm)
    js_gc_push(stack, v.global)
    js_gc_push(stack, v.intrinsics)
    js_gc_push(stack, v.jobs)
    js_gc_push(stack, v.host)
    js_gc_push(stack, v.symbol_registry)
    js_gc_push(stack, v.template_cache)
    js_gc_push(stack, v.modules)
    js_gc_push(stack, v.errors)
    js_gc_push(stack, v.lexical)
    js_gc_push(stack, v.global_vars)
    js_gc_push(stack, v.unhandled)
    js_gc_push(stack, v.promise_species_acc)
    js_gc_push(stack, v.rx_parens)
    js_gc_push(stack, v.jit_keep)
    js_gc_push(stack, v.eval_result)
    return nil
  if v.is_a?(JS:JobQueue)
    h = v.head
    t = v.tail
    m = v.mask
    while h != t
      js_gc_push(stack, v.qa[h])
      js_gc_push(stack, v.qb[h])
      js_gc_push(stack, v.qc[h])
      h = (h + 1) & m
    return nil
  if v.is_a?(JS:Proxy)
    js_gc_push(stack, v.ext)
    js_gc_push(stack, v.target)
    js_gc_push(stack, v.handler)
    return nil
  if v.is_a?(JS:BoundFunction)
    js_gc_push(stack, v.ext)
    js_gc_push(stack, v.target)
    js_gc_push(stack, v.bthis)
    js_gc_push(stack, v.args)
    js_gc_push(stack, v.s0)
    js_gc_push(stack, v.s1)
    js_gc_push(stack, v.s2)
    return nil
  if v.is_a?(JS:Accessor)
    js_gc_push(stack, v.getter)
    js_gc_push(stack, v.setter)
    return nil
  if v.is_a?(JS:Reaction)
    js_gc_push(stack, v.cap)
    js_gc_push(stack, v.handler)
    js_gc_push(stack, v.keep)
    return nil
  if v.is_a?(JS:Capability)
    js_gc_push(stack, v.promise)
    js_gc_push(stack, v.resolve)
    js_gc_push(stack, v.reject)
    return nil
  if v.is_a?(JS:MapData)
    js_gc_push(stack, v.keys)
    js_gc_push(stack, v.vals)
    return nil
  if v.is_a?(JS:Special)
    c = v.cls
    if c == "WeakRef"
      js_gc_push(stack, v.ext)
      js_gc_push(stack, v.s0)
      js_gc_push(stack, v.s1)
      js_gc_push(stack, v.s2)
      js_gc_push(stack, v.s3)
      return nil
    if c == "WeakMap" || c == "WeakSet"
      js_gc_push(stack, v.ext)
      js_gc_push(stack, v.s0)
      js_gc_push(stack, v.s1)
      js_gc_push(stack, v.s2)
      js_gc_push(stack, v.s3)
      live_wms.push(v)
      return nil
    if c == "FinalizationRegistry"
      js_gc_push(stack, v.ext)
      js_gc_push(stack, v.internal)
      js_gc_push(stack, v.s1)
      js_gc_push(stack, v.s2)
      js_gc_push(stack, v.s3)
      recs = v.s0
      if recs.is_a?(Array)
        ri = 0
        while ri < recs.size
          js_gc_push(stack, recs[ri][1])
          js_gc_push(stack, recs[ri][2])
          ri += 1
      return nil
    if !v.is_a?(JsObject) && !v.is_a?(JS:TypedArray) && !v.is_a?(JS:DataView) && !v.is_a?(JS:ArrayBuffer) && !v.is_a?(JS:Arguments)
      js_gc_push(stack, v.ext)
      js_gc_push(stack, v.internal)
      js_gc_push(stack, v.s0)
      js_gc_push(stack, v.s1)
      js_gc_push(stack, v.s2)
      js_gc_push(stack, v.s3)
      return nil
  if v.is_a?(WkAct)
    js_gc_push(stack, v.fobj)
    js_gc_push(stack, v.fe)
    js_gc_push(stack, v.this)
    js_gc_push(stack, v.locals)
    js_gc_push(stack, v.env)
    js_gc_push(stack, v.args)
    js_gc_push(stack, v.a0)
    js_gc_push(stack, v.a1)
    js_gc_push(stack, v.a2)
    js_gc_push(stack, v.a3)
    js_gc_push(stack, v.disp)
    js_gc_push(stack, v.coro)
    js_gc_push(stack, v.nt)
    js_gc_push(stack, v.rv)
    js_gc_push(stack, v.env_at_entry)
    js_gc_push(stack, v.caller)
    return nil
  cn = ccall("w_class_name", v)
  if JS_GC_LOG[0] && JS_GC_LOG_CLS[0] != nil
    JS_GC_LOG_COUNTS[3] = JS_GC_LOG_COUNTS[3] + 1
    JS_GC_LOG_CLS[0][cn] = (JS_GC_LOG_CLS[0][cn] || 0) + 1
  return nil if JS_GC_VALUE_TYPES.has_key?(cn)
  return nil if cn == "JS:Shape" || cn == "JS:Code" || cn == "JS:Regex" || cn == "JS:RxNode" || cn == "JS:PrivateName" || cn == "JS:Symbol" || cn == "JS:Hole" || cn == "JS:Null" || cn == "JsNode" || cn == "JaRef" || cn == "JaFunc" || cn == "JaScope" || cn == "JaBinding" || cn == "JsProgram" || cn == "Node"
  return nil if !(cn.starts_with?("JS:") || cn.starts_with?("Js") || JS_GC_HOST_CLASSES.has_key?(cn))
  n = js_gc_ivar_count(v, cn)
  i = 0
  while i < n
    js_gc_push(stack, ccall("w_ivar_get_idx", v, (i ## int)))
    i += 1
  nil

-> js_gc_ivar_count(v, cn)
  n = JS_GC_IVARS[cn]
  return n if n != nil
  k = 0
  while k < 256
    old = ccall("w_ivar_get_idx", v, (k ## int))
    r = ccall("w_ivar_set_idx", v, (k ## int), JS_GC_SENTINEL)
    break if r != JS_GC_SENTINEL
    ccall("w_ivar_set_idx", v, (k ## int), old)
    k += 1
  JS_GC_IVARS[cn] = k
  k

-> js_gc_free(v)
  if v.is_a?(JS:Base) && v.ext != nil
    ek = js_gc_key(wvalue_bits(v.ext) ## i64)
    st_e = js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], ek)
    if st_e == 0 || st_e == 4
      js_gc_mt_set_checked(ek, 3)
      ccall("w_value_free_w", v.ext)
  if v.is_a?(JS:ArrayBuffer) && !v.shared && v.data != nil
    dk = js_gc_key(wvalue_bits(v.data) ## i64)
    st_d = js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], dk)
    if st_d == 0 || st_d == 4
      js_gc_mt_set_checked(dk, 3)
      ccall("w_value_free_w", v.data)
  elsif v.is_a?(JS:Promise) && v.reactions.is_a?(Array)
    rk = js_gc_key(wvalue_bits(v.reactions) ## i64)
    st_r = js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], rk)
    if st_r == 0 || st_r == 4
      js_gc_mt_set_checked(rk, 3)
      ccall("w_value_free_w", v.reactions)
  elsif v.is_a?(JS:Special) && v.internal.is_a?(JS:MapData)
    d = v.internal
    dk = js_gc_key(wvalue_bits(d) ## i64)
    st_d = js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], dk)
    if st_d == 0 || st_d == 4
      js_gc_mt_set_checked(dk, 3)
      if d.keys != nil
        kk = js_gc_key(wvalue_bits(d.keys) ## i64)
        st_k = js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], kk)
        if st_k == 0 || st_k == 4
          js_gc_mt_set_checked(kk, 3)
          ccall("w_value_free_w", d.keys)
      if d.vals != nil
        vlk = js_gc_key(wvalue_bits(d.vals) ## i64)
        st_v = js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], vlk)
        if st_v == 0 || st_v == 4
          js_gc_mt_set_checked(vlk, 3)
          ccall("w_value_free_w", d.vals)
      ccall("w_value_free_w", d)
  elsif v.is_a?(JS:EnvN)
    ccall("w_value_free_w", v.vars) if v.vars != nil
    ccall("w_value_free_w", v.dyn) if v.dyn != nil
    ccall("w_value_free_w", v.evals) if v.evals != nil
  ccall("w_value_free_w", v)
  nil
