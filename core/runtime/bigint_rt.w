# Native Tungsten BigInt Allocator, Recycler, ARM64 Limb Kernels, Multiply/Square
# Ladder, Source Kernel Seams, Mutate-in-Place Ops, & Polymorphic Arithmetic
# Replaces the BigInt + arithmetic portions of runtime/runtime.c (~18,000 lines of C).

# ==============================================================================
# 1. Thread-Local BigInt Pool, Preinv Cache, & Scratch Workspaces
#    @__w_rt_bigint_cache is a zero-filled 72-byte thread-local block.
#      +0:           optional pool pointer
#      +8:           one-limb hot pointer, capacity implicit
#      +16:          wide hot pointer
#      +24:          count of spare one-limb blocks (u8)
#      +25:          four-limb misses before pool creation (u8)
#      +26:          correction to the second reciprocal (u8)
#      +28:          capacity of the wide hot pointer when present (u32)
#      +32..+47:     odd word and exact inverse, or even key and reciprocal
#                    with key zero, +40 may hold the second divisor word
#      +48..+63:     previous key and inverse or reciprocal
#      +64:          head of the stack of up to eight spare one-limb blocks
#    The optional 2000-byte pool holds wider buckets and scratch storage.
#      +0:           optional ARM64 eight-limb inverse table pointer
#      +16..+31:     count[16] (bucket zero lives in the inline cache)
#      +32:          optional division and transform workspace pointer
#      +64..+1023:   eight pointers each for buckets 1..15
#      +1024..+1183: decimal reciprocals [4..13] (ptr, precision in limbs)
#      +1184..+1199: Mersenne workspace pointer and capacity
#      +1240:        toom_no_spin (i64)
#      +1248:        toom_par_depth (i64)
#      +1256:        div_recip_diff28_depth (i64)
#      +1264:        bn_ws (u64), +1272: bn_ws_cap (u64)
#      +1280:        linear_ws (u64), +1288: linear_ws_cap (u64)
#      +1296:        toom_mem (u64), +1304: toom_mem_cap (u64)
#      +1312..+1567: rect_ws[32] (u64), +1568..+1823: rect_ws_cap[32] (u64)
#      +1824:        rect_depth (i64)
#      +1832..+1935: decimal power pointers [0..12]
#      +1936:        four-limb reciprocal miss count
#      +1944..+1991: two normalized divisor prefixes and reciprocals
#      +1992:        optional four-limb reciprocal table pointer
# ==============================================================================

fn __bi_pool() i64
  Tungsten.alwaysinline!
  __bi_pool_from_cache(__bi_tls_slot(0))

fn __bi_pool_from_cache(tls) (i64) i64
  Tungsten.alwaysinline!
  pool = raw_load_u64(tls, 0)
  if pool != 0
    return pool
  __bi_init_storage(tls, 2000)

# Only levels 4 through 13 have persistent decimal reciprocals.
fn __bi_dec_recip_slot(pool, level) (i64 i64) i64
  Tungsten.alwaysinline!
  pool + 1024 + (level - 4) * 16

# Keep initialization and the allocation failure path off pool and workspace hits.
fn __bi_init_storage(slot, bytes) (i64 i64) i64
  Tungsten.noinline!
  mem = raw_calloc(1, bytes)
  if mem == 0
    w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("out of memory allocating bigint storage")))
  raw_store_u64(slot, 0, mem)
  mem

fn __bi_box(b) (i64) i64
  Tungsten.alwaysinline!
  (0xFFFB_0000_0000_0000 ## i64) | (b & 0x0000_FFFF_FFFF_FFFE)

fn __bi_ptr(v) (i64) i64
  Tungsten.alwaysinline!
  v & 0x0000_FFFF_FFFF_FFFE

fn __bi_signed_size(v) (i64) i64
  Tungsten.alwaysinline!
  b = v & 0x0000_FFFF_FFFF_FFFE
  s = raw_load_i32(b, 4)
  (v & 1) != 0 ? (0 - s) : s

fn __bi_mark_shared_ptr(b) (i64) i64
  Tungsten.alwaysinline!
  sh = raw_load_u8(b, 1)
  if sh != 255
    raw_store_u8(b, 1, sh + 1)
  0

fn __bi_bucket(cap) (i64) i64
  Tungsten.alwaysinline!
  if cap <= 1
    return 0
  63 - (__w_bit_ctlz_u64(cap ## u64) ## i64)

fn __bi_bucket_byte(cap) (i64) i64
  Tungsten.alwaysinline!
  if cap > 0 && cap <= 32768
    return __bi_bucket(cap)
  255

fn w_rt_bigint_alloc_capacity(req_in) (i64) i64
  Tungsten.export!("w_rt_bigint_alloc_capacity")
  Tungsten.alwaysinline!
  req = req_in & 0xFFFF_FFFF
  if req > 1 && req <= 32768
    if req <= 32
      sh = 64 - (__w_bit_ctlz_u64((req - 1) ## u64) ## i64)
      return 1 << sh
    rounded = ((req + 31) >> 5) << 5
    return rounded <= 32768 ? rounded : 32768
  req

fn w_rt_bigint_backing_free(b) (i64) i64
  Tungsten.export!("w_rt_bigint_backing_free")
  Tungsten.inline!
  if b != 0
    raw_free(b)
  0

fn __bi_release_cold(tls, b) (i64 i64) i64
  Tungsten.cold!
  bucket = raw_load_u8(b, 3)
  if bucket >= 16
    raw_free(b)
    return 0
  if bucket == 0
    # Only single-limb buffers may enter the unchecked word stack.
    if raw_load_u32(b, 8) != 1
      return __bi_discard_block(b)
    return __bi_push_spare_word(tls, b)
  pool = __bi_pool_from_cache(tls)
  cnt = raw_load_u8(pool, 16 + bucket)
  if cnt >= 8
    raw_free(b)
    return 0
  raw_store_u8(b, 0, 0)
  raw_store_u32(b, 4, 0)
  raw_store_u64(pool, (bucket * 8 + cnt) * 8, b)
  raw_store_u8(pool, 16 + bucket, cnt + 1)
  0

# One-word results and wider temporaries frequently alternate. Both
# have a hot slot in the thread cache. A one-word hit needs no capacity check.
# Keep the wide pointer independent of its capacity so the next allocation
# can use the address without waiting for the capacity load at release.
# Only the pointer marks occupancy. A take leaves the old capacity at +28.
fn __bi_hot_slot(tls, cap) (i64 i64) i64
  Tungsten.alwaysinline!
  cap == 1 ? tls + 8 : tls + 16

fn w_rt_bigint_release(b) (i64) i64
  Tungsten.export!("w_rt_bigint_release")
  if b == 0
    return 0
  cap = raw_load_u32(b, 8)
  if cap == 0 || cap > 32768
    raw_free(b)
    return 0
  tls = __bi_tls_slot(0)
  slot = __bi_hot_slot(tls, cap)
  hw = raw_load_u64(slot, 0)
  if hw == b
    return 0
  if hw == 0
    # Unconditional release can also return an unfinished allocation.
    # Keep the hot slot live and unshared, just like release_if_live.
    raw_store_u16(b, 0, 1)
    if cap != 1
      raw_store_u32(tls, 28, cap)
    raw_store_u64(slot, 0, b)
    return 0
  __bi_release_cold(tls, b)

# A live header other than 1 has an outstanding alias. Consume just
# that reference, keeping the saturated shared count sticky and
# leaving parked buffers untouched. The caller already read both bytes.
fn __bi_drop_alias(b, head16) (i64 i64) i64
  Tungsten.alwaysinline!
  if (head16 & 255) == 1 && head16 != 0xFF01
    raw_store_u8(b, 1, (head16 >> 8) - 1)
  0

fn w_rt_bigint_release_if_live(b) (i64) i64
  Tungsten.export!("w_rt_bigint_release_if_live")
  Tungsten.inline!
  if b == 0
    return 0
  head16 = raw_load_u16(b, 0)
  if head16 != 1
    return __bi_drop_alias(b, head16)
  cap = raw_load_u32(b, 8)
  if cap <= 32768
    return __bi_park_live(__bi_tls_slot(0), b, cap)
  w_rt_bigint_release(b)

# The hot word is always one limb. Push its predecessor directly
# to bucket zero without decoding the bucket or rechecking ownership.
fn __bi_park_word(tls, b) (i64 i64) i64
  Tungsten.alwaysinline!
  old = raw_load_u64(tls, 8)
  raw_store_u64(tls, 8, b)
  if old == 0 || old == b
    return 0
  __bi_push_spare_word(tls, old)

fn __bi_push_spare_word(tls, b) (i64 i64) i64
  Tungsten.alwaysinline!
  count = raw_load_u8(tls, 24)
  if count >= 8
    return __bi_discard_block(b)
  raw_store_u8(b, 0, 0)
  raw_store_u32(b, 4, 0)
  # A spare has no live aliases and its length is zero. Use its
  # single unused limb for the link until it becomes live again.
  raw_store_u64(b, 16, raw_load_u64(tls, 64))
  raw_store_u64(tls, 64, b)
  raw_store_u8(tls, 24, count + 1)
  0

fn __bi_park_live(tls, b, cap) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  if cap == 1
    return __bi_park_word(tls, b)
  __bi_park_wide(tls, b, cap)

fn __bi_park_wide(tls, b, cap) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  displaced = raw_load_u64(tls, 16)
  raw_store_u64(tls, 16, b)
  raw_store_u32(tls, 28, cap)
  if displaced != 0 && displaced != b
    __bi_release_cold(tls, displaced)
  0

# The fast path already accepts compatible spare capacity. On a miss,
# reuse the requested allocation class. Taking a larger buffer here
# can put it back in the hot slot after every operation, forcing the
# next request of the same width through the cold path again.
fn __bi_pool_take(tls, capacity) (i64 i64) i64
  if capacity > 32768
    return 0
  slot = __bi_hot_slot(tls, capacity)
  hw = raw_load_u64(slot, 0)
  if hw != 0 && (capacity == 1 || raw_load_u32(tls, 28) == capacity)
    raw_store_u64(slot, 0, 0)
    raw_store_u32(hw, 4, 0)
    return hw
  if capacity == 1
    return __bi_take_spare_word(tls)
  pool = raw_load_u64(tls, 0)
  if pool == 0
    return 0
  # From 64 limbs up a bucket can contain several rounded capacities.
  bucket = __bi_bucket(capacity)
  cnt = raw_load_u8(pool, 16 + bucket)
  if cnt == 0
    return 0
  base = pool + 64 * bucket
  last = cnt - 1
  i = last
  while i >= 0
    cand = raw_load_u64(base, i * 8)
    if raw_load_u32(cand, 8) == capacity
      raw_store_u8(pool, 16 + bucket, last)
      raw_store_u64(base, i * 8, raw_load_u64(base, last * 8))
      raw_store_u64(base, last * 8, 0)
      raw_store_u16(cand, 0, 1)
      raw_store_u32(cand, 4, 0)
      return cand
    i -= 1
  0

fn w_rt_bigint_alloc_raw(cap_in) (i64) i64
  Tungsten.export!("w_rt_bigint_alloc_raw")
  __bi_alloc_raw_from_tls(__bi_tls_slot(0), cap_in)

# An exact miss has already resolved the thread-local cache. Share the
# capacity normalization without looking up its address a second time.
fn __bi_alloc_raw_from_tls(tls, cap_in) (i64 i64) i64
  Tungsten.alwaysinline!
  req = cap_in < 1 ? 1 : (cap_in & 0x7FFF_FFFF)
  __bi_alloc_from_pool(tls, req)

# Keep bucket selection and new storage off the hot-slot path. Callers
# that already checked the slot can reuse the thread-local address.
fn __bi_alloc_from_pool(tls, req) (i64 i64) i64
  Tungsten.noinline!
  alloc_cap = w_rt_bigint_alloc_capacity(req)
  b = __bi_pool_take(tls, alloc_cap)
  if b != 0
    return b
  __bi_alloc_fresh(alloc_cap)

# Keep error text construction off the allocation path. This helper
# also serves the one-word constructor and spare stack.
fn __bi_no_memory() i64
  Tungsten.noinline!
  w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("out of memory allocating bigint")))
  0

# Allocate a block only after the requested size and pool miss are known.
fn __bi_alloc_fresh(alloc_cap) (i64) i64
  Tungsten.alwaysinline!
  sz = (16 + alloc_cap * 8 + 15) & -16
  __bi_init_fresh(raw_malloc(sz), alloc_cap)

fn __bi_init_fresh(b, alloc_cap) (i64 i64) i64
  Tungsten.alwaysinline!
  if b == 0
    return __bi_no_memory()
  # Zero shared count, sign, length and padding together with the
  # live byte, bucket and capacity on little-endian targets.
  raw_store_u64(b, 0, 1 | (__bi_bucket_byte(alloc_cap) << 24))
  raw_store_u64(b, 8, alloc_cap)
  b

fn w_rt_bigint_alloc(cap_in) (i64) i64
  Tungsten.export!("w_rt_bigint_alloc")
  b = w_rt_bigint_alloc_raw(cap_in)
  raw_memset(b + 16, 0, raw_load_u32(b, 8) * 8)
  b

fn w_rt_bigint_alloc_raw_hot(cap_in) (i64) i64
  Tungsten.export!("w_rt_bigint_alloc_raw_hot")
  Tungsten.alwaysinline!
  req = (cap_in < 1 ? 1 : cap_in) & 0x7FFF_FFFF
  __bi_alloc_hot_from_tls(__bi_tls_slot(0), req)

fn __bi_alloc_hot_from_tls(tls, req) (i64 i64) i64
  Tungsten.alwaysinline!
  if req == 1
    return __bi_alloc_exact_from_tls(tls, 1)
  __bi_alloc_hot_wide(tls, req)

# For a known multi-limb request, the unsigned difference checks
# req <= capacity < 2 * req, including non-power-of-two lengths.
fn __bi_wide_fits(tls, req) (i64 i64) i64
  Tungsten.alwaysinline!
  __rt_ult64(raw_load_u32(tls, 28) - req, req)

fn __bi_alloc_hot_wide(tls, req) (i64 i64) i64
  Tungsten.alwaysinline!
  # Return directly on a hit so the inlined caller needs no second
  # null check on the result of a try-take operation.
  hw = raw_load_u64(tls, 16)
  if hw != 0 && __bi_wide_fits(tls, req) != 0
    raw_store_u64(tls, 16, 0)
    return hw
  __bi_alloc_from_pool(tls, req)

# Several one-word results can be live together. Once the hot slot
# has been taken, try the top of bucket zero without looking up TLS
# and computing the allocation class again.
fn __bi_take_spare_word(tls) (i64) i64
  Tungsten.alwaysinline!
  count = raw_load_u8(tls, 24)
  if count != 0
    b = raw_load_u64(tls, 64)
    raw_store_u8(tls, 24, count - 1)
    raw_store_u64(tls, 64, raw_load_u64(b, 16))
    raw_store_u16(b, 0, 1)
    return b
  __bi_alloc_fresh(1)

fn w_rt_bigint_alloc_raw_hot_exact(exact_cap) (i64) i64
  Tungsten.export!("w_rt_bigint_alloc_raw_hot_exact")
  Tungsten.alwaysinline!
  __bi_alloc_exact_from_tls(__bi_tls_slot(0), exact_cap)

fn __bi_alloc_exact_from_tls(tls, exact_cap) (i64 i64) i64
  Tungsten.alwaysinline!
  if exact_cap == 1
    word = raw_load_u64(tls, 8)
    if word != 0
      raw_store_u64(tls, 8, 0)
      return word
    return __bi_take_spare_word(tls)
  if exact_cap > 1 && exact_cap <= 32768
    hw = raw_load_u64(tls, 16)
    if hw != 0 && raw_load_u32(tls, 28) == exact_cap
      raw_store_u64(tls, 16, 0)
      return hw
    # A power of two is already its own allocation class. With no
    # pool the hot slot was the only possible match. Other requests
    # can still find a parked buffer after rounding up.
    if (exact_cap & (exact_cap - 1)) == 0 && raw_load_u64(tls, 0) == 0
      return __bi_alloc_fresh(exact_cap)
  __bi_alloc_raw_from_tls(tls, exact_cap)

fn w_rt_bigint_alloc_raw_hot_sub1_exact_one() i64
  Tungsten.export!("w_rt_bigint_alloc_raw_hot_sub1_exact_one")
  Tungsten.alwaysinline!
  w_rt_bigint_alloc_raw_hot_exact(1)

fn w_rt_bn_div_preinv_thread_cache() i64
  Tungsten.export!("w_rt_bn_div_preinv_thread_cache")
  Tungsten.alwaysinline!
  __bi_div_cache(__bi_tls(0))

fn __bi_div_cache(tls) (i64) i64
  Tungsten.alwaysinline!
  tls + 8976

fn w_rt_bn_toom_no_spin_ptr() i64
  Tungsten.export!("w_rt_bn_toom_no_spin_ptr")
  Tungsten.alwaysinline!
  __bi_pool() + 1240

fn w_rt_bn_toom_parallel_depth_ptr() i64
  Tungsten.export!("w_rt_bn_toom_parallel_depth_ptr")
  Tungsten.alwaysinline!
  __bi_pool() + 1248

fn w_rt_bn_div_recip_diff28_depth_ptr() i64
  Tungsten.export!("w_rt_bn_div_recip_diff28_depth_ptr")
  Tungsten.alwaysinline!
  __bi_pool() + 1256

fn w_rt_bn_ws_get(limbs) (i64) i64
  Tungsten.export!("w_rt_bn_ws_get")
  pool = __bi_pool()
  ws = raw_load_u64(pool, 1264)
  cap = raw_load_u64(pool, 1272)
  if __rt_ult64(cap, limbs) != 0
    if ws != 0
      raw_free(ws)
    ncap = limbs + __rt_lshr64(limbs, 1) + 64
    ws = raw_malloc(ncap * 8)
    raw_store_u64(pool, 1264, ws)
    raw_store_u64(pool, 1272, ws != 0 ? ncap : 0)
  ws

fn __bi_linear_ws_get(limbs) (i64) i64
  pool = __bi_pool()
  ws = raw_load_u64(pool, 1280)
  cap = raw_load_u64(pool, 1288)
  if __rt_ult64(cap, limbs) != 0
    ncap = cap != 0 ? cap : 8
    while __rt_ult64(ncap, limbs) != 0
      ncap = ncap * 2
    grown = raw_realloc(ws, ncap * 8)
    if grown == 0
      return 0
    raw_store_u64(pool, 1280, grown)
    raw_store_u64(pool, 1288, ncap)
    return grown
  ws

fn __bi_toom_mem_get(limbs) (i64) i64
  pool = __bi_pool()
  ws = raw_load_u64(pool, 1296)
  cap = raw_load_u64(pool, 1304)
  if __rt_ult64(cap, limbs) != 0
    ncap = limbs + __rt_lshr64(limbs, 1) + 64
    nxt = raw_malloc(ncap * 8)
    if nxt == 0
      return 0
    if ws != 0
      raw_free(ws)
    raw_store_u64(pool, 1296, nxt)
    raw_store_u64(pool, 1304, ncap)
    return nxt
  ws

fn w_rt_bn_ws_release_thread() i64
  Tungsten.export!("w_rt_bn_ws_release_thread", "void")
  pool = raw_load_u64(__bi_tls_slot(0), 0)
  if pool == 0
    return 0
  ws = raw_load_u64(pool, 1264)
  if ws != 0
    raw_free(ws)
    raw_store_u64(pool, 1264, 0)
    raw_store_u64(pool, 1272, 0)
  lws = raw_load_u64(pool, 1280)
  if lws != 0
    raw_free(lws)
    raw_store_u64(pool, 1280, 0)
    raw_store_u64(pool, 1288, 0)
  tm = raw_load_u64(pool, 1296)
  if tm != 0
    raw_free(tm)
    raw_store_u64(pool, 1296, 0)
    raw_store_u64(pool, 1304, 0)
  i = 0
  while i < 32
    rws = raw_load_u64(pool, 1312 + i * 8)
    if rws != 0
      raw_free(rws)
      raw_store_u64(pool, 1312 + i * 8, 0)
      raw_store_u64(pool, 1568 + i * 8, 0)
    i += 1
  raw_store_u64(pool, 1824, 0)
  ccall_nobox("w_rt_bigint_div_release_recip_thread", 0)
  0

fn w_bigint_from_bits(bits_v) (i64) i64
  Tungsten.export!("w_bigint_from_bits")
  bits = w_to_i64(bits_v)
  if ((bits ## u64) & 0xFFFF_0000_0000_0000) != 0xFFFB_0000_0000_0000
    __rt_raise(wvalue_bits("w_bigint_from_bits expects BigInt WValue bits"))
  bits

fn w_rt_bigint_release_thread_tls() i64
  Tungsten.export!("w_rt_bigint_release_thread_tls", "void", keep: true)
  slot = __bi_tls_slot(0)
  hw = raw_load_u64(slot, 16)
  if hw != 0
    raw_free(hw)
  word = raw_load_u64(slot, 8)
  if word != 0
    raw_free(word)
  spare = raw_load_u64(slot, 64)
  while spare != 0
    link = raw_load_u64(spare, 16)
    raw_free(spare)
    spare = link
  raw_store_u64(slot, 64, 0)
  # Drop all hot pointers and both inverse keys before releasing
  # workspaces. The workspace cleanup functions still need the pool.
  raw_store_u64(slot, 8, 0)
  raw_store_u64(slot, 16, 0)
  raw_store_u64(slot, 24, 0)
  raw_store_u64(slot, 32, 0)
  raw_store_u64(slot, 40, 0)
  raw_store_u64(slot, 48, 0)
  raw_store_u64(slot, 56, 0)
  pool = raw_load_u64(slot, 0)
  if pool == 0
    return 0
  __bi_release_pool(slot, pool)

# Keep the Mersenne scratch descriptor in the optional pool so threads
# using only the inline cache can skip workspace cleanup entirely.
fn __bi_mersenne_slot(pool) (i64) i64
  Tungsten.alwaysinline!
  pool + 1184

fn __bi_release_mersenne(pool) (i64) i64
  ws = __bi_mersenne_slot(pool)
  p = raw_load_u64(ws, 0)
  if p != 0
    raw_free(p)
    raw_store_u64(ws, 0, 0)
    raw_store_u64(ws, 8, 0)
  0

# Keep the workspace and bucket loops off the small-cache path.
fn __bi_release_pool(slot, pool) (i64 i64) i64
  Tungsten.noinline!
  __bi_release_mersenne(pool)
  b = 1
  while b < 16
    cnt = raw_load_u8(pool, 16 + b)
    i = 0
    while i < cnt
      p = raw_load_u64(pool, (b * 8 + i) * 8)
      if p != 0
        raw_free(p)
        raw_store_u64(pool, (b * 8 + i) * 8, 0)
      i += 1
    raw_store_u8(pool, 16 + b, 0)
    b += 1
  i = 0
  while i <= 12
    power = raw_load_u64(pool, 1832 + 8 * i)
    if power == 0
      break
    raw_free(power)
    raw_store_u64(pool, 1832 + 8 * i, 0)
    i += 1
  i = 4
  while i <= 13
    entry = __bi_dec_recip_slot(pool, i)
    inv = raw_load_u64(entry, 0)
    if inv != 0
      raw_free(inv)
      raw_store_u64(entry, 0, 0)
    raw_store_u64(entry, 8, 0)
    i += 1
  w_rt_bn_ws_release_thread()
  ccall_nobox("w_rt_bigint_fft_release_thread", 0)
  ccall_nobox("w_rt_bigint_div_release_thread", 0)
  workspace = raw_load_u64(pool, 32)
  if workspace != 0
    raw_free(workspace)
  on arm64
    inverses = raw_load_u64(pool, 0)
    if inverses != 0
      raw_free(inverses)
  raw_store_u64(slot, 0, 0)
  raw_free(pool)
  0

fn w_bigint_arena_stats(res_p, bmp_p, out_p) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_arena_stats", "void(ptr,ptr,ptr)")
  if res_p != 0
    raw_store_u64(res_p, 0, 0)
  if bmp_p != 0
    raw_store_u64(bmp_p, 0, 0)
  if out_p != 0
    raw_store_u64(out_p, 0, 0)
  0

fn w_rt_bn_page_hazard(dst, src) (i64 i64) i64
  Tungsten.export!("w_rt_bn_page_hazard")
  Tungsten.alwaysinline!
  0

# ==============================================================================
# 2.Normalization & Magnitude Finishers
# ==============================================================================

fn w_rt_bigint_normalize(b) (i64) i64
  Tungsten.export!("w_rt_bigint_normalize")
  # Sealers just stored the signed size. Keep that value available to
  # the trim loop across changes to the backend's inlining budget.
  Tungsten.alwaysinline!
  sz = raw_load_i32(b, 4)
  neg = sz < 0 ? 1 : 0
  abs_len = neg != 0 ? (0 - sz) : sz
  while abs_len > 0 && raw_load_u64(b + 16, (abs_len - 1) * 8) == 0
    abs_len -= 1
  raw_store_u32(b, 4, neg != 0 ? (0 - abs_len) : abs_len)
  if abs_len == 0
    w_rt_bigint_release(b)
    return __rt_box_int(0)
  if abs_len == 1
    l0 = raw_load_u64(b + 16, 0)
    if __rt_ule64(l0, 0x7FFF_FFFF_FFFF) != 0
      w_rt_bigint_release(b)
      return __rt_box_int(neg != 0 ? (0 - l0) : l0)
    if neg != 0 && l0 == 0x8000_0000_0000
      w_rt_bigint_release(b)
      return __rt_box_int(0 - l0)
  __bi_box(b)

fn __bi_finish_mag_add(b) (i64) i64
  Tungsten.alwaysinline!
  sz = raw_load_i32(b, 4)
  neg = sz < 0 ? 1 : 0
  abs_len = neg != 0 ? (0 - sz) : sz
  if abs_len == 1
    l0 = raw_load_u64(b + 16, 0)
    if __rt_ule64(l0, 0x7FFF_FFFF_FFFF) != 0
      w_rt_bigint_release(b)
      return __rt_box_int(neg != 0 ? (0 - l0) : l0)
    if neg != 0 && l0 == 0x8000_0000_0000
      w_rt_bigint_release(b)
      return __rt_box_int(0 - l0)
  __bi_box(b)

fn w_rt_bigint_finish_mag_sub(b) (i64) i64
  Tungsten.export!("w_rt_bigint_finish_mag_sub")
  Tungsten.alwaysinline!
  sz = raw_load_i32(b, 4)
  neg = sz < 0 ? 1 : 0
  abs_len = neg != 0 ? (0 - sz) : sz
  if abs_len == 0
    w_rt_bigint_release(b)
    return __rt_box_int(0)
  if abs_len == 1
    l0 = raw_load_u64(b + 16, 0)
    if __rt_ule64(l0, 0x7FFF_FFFF_FFFF) != 0
      w_rt_bigint_release(b)
      return __rt_box_int(neg != 0 ? (0 - l0) : l0)
    if neg != 0 && l0 == 0x8000_0000_0000
      w_rt_bigint_release(b)
      return __rt_box_int(0 - l0)
  __bi_box(b)

fn w_rt_bigint_finish_one_limb(mag, negative) (i64 i64) i64
  Tungsten.export!("w_rt_bigint_finish_one_limb")
  Tungsten.alwaysinline!
  __bi_finish_one_limb(mag, negative, 0)

# Reuse a caller's thread-local cache when available. Keep lookup lazy for
# callers that can return an inline integer without touching the pool.
fn __bi_finish_one_limb(mag, negative, cache) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  if mag == 0
    return __rt_box_int(0)
  if __rt_ule64(mag, 0x7FFF_FFFF_FFFF) != 0
    return __rt_box_int(negative != 0 ? (0 - mag) : mag)
  if negative != 0 && mag == 0x8000_0000_0000
    return __rt_box_int(0 - mag)
  slot = cache != 0 ? cache : __bi_tls_slot(0) ## i64
  r = __bi_alloc_exact_from_tls(slot, 1)
  raw_store_u64(r + 16, 0, mag)
  raw_store_u32(r, 4, negative != 0 ? -1 : 1)
  __bi_box(r)

fn w_rt_bigint_finish_div1(b) (i64) i64
  Tungsten.export!("w_rt_bigint_finish_div1")
  Tungsten.alwaysinline!
  sz = raw_load_i32(b, 4)
  neg = sz < 0 ? 1 : 0
  abs_len = neg != 0 ? (0 - sz) : sz
  if abs_len > 1
    return __bi_box(b)
  if abs_len == 0
    w_rt_bigint_release(b)
    return __rt_box_int(0)
  l0 = raw_load_u64(b + 16, 0)
  if __rt_ule64(l0, 0x7FFF_FFFF_FFFF) != 0 || (neg != 0 && l0 == 0x8000_0000_0000)
    w_rt_bigint_release(b)
    return __rt_box_int(neg != 0 ? (0 - l0) : l0)
  __bi_box(b)

fn w_rt_bigint_from_u64(v) (i64) i64
  Tungsten.export!("w_rt_bigint_from_u64")
  Tungsten.alwaysinline!
  if __rt_lshr64(v, 47) == 0
    return __rt_box_int(v)
  # Finish the miss separately so a hit can use the hot pointer directly.
  tls = __bi_tls_slot(0)
  word = raw_load_u64(tls, 8)
  if word == 0
    return __bi_init_word(__bi_take_spare_word(tls), v)
  raw_store_u64(tls, 8, 0)
  __bi_init_word(word, v)

fn __bi_init_word(b, v) (i64 i64) i64
  Tungsten.alwaysinline!
  raw_store_u64(b, 16, v)
  raw_store_u32(b, 4, 1)
  __bi_box(b)

fn w_rt_bigint_abs_alias(v) (i64) i64
  Tungsten.export!("w_rt_bigint_abs_alias")
  Tungsten.alwaysinline!
  __bi_mark_shared_ptr(__bi_ptr(v))
  __bi_signed_size(v) < 0 ? (v ^ 1) : v

fn w_rt_integer_limbs(v, stack_limb, out_len_ptr) (i64 i64 i64) i64
  Tungsten.export!("w_rt_integer_limbs")
  Tungsten.alwaysinline!
  if __rt_is_int?(v) != 0
    iv = __rt_unbox_int(v)
    if iv == 0
      raw_store_u32(out_len_ptr, 0, 0)
      raw_store_u64(stack_limb, 0, 0)
      return stack_limb
    if iv > 0
      raw_store_u64(stack_limb, 0, iv)
      raw_store_u32(out_len_ptr, 0, 1)
      return stack_limb
    raw_store_u64(stack_limb, 0, 0 - iv)
    raw_store_u32(out_len_ptr, 0, -1)
    return stack_limb
  b = __bi_ptr(v)
  raw_store_u32(out_len_ptr, 0, __bi_signed_size(v))
  b + 16

fn w_rt_integer_low_i64(v) (i64) i64
  Tungsten.export!("w_rt_integer_low_i64")
  Tungsten.alwaysinline!
  if __rt_is_int?(v) != 0
    return __rt_unbox_int(v)
  bs = __bi_signed_size(v)
  if bs == 0
    return 0
  lo = raw_load_u64(__bi_ptr(v) + 16, 0)
  bs < 0 ? (0 - lo) : lo

# ==============================================================================
# 3. ARM64 Pipelined Limb Kernels + Portable Fallbacks
# ==============================================================================

on arm64
  # Positive binary operations on at least eight common limbs. For
  # XOR (op 2) on whole 16-limb blocks, select the operation once.
  # Interleave the two inputs and advance once per 32 limbs. If there
  # is a leading half-block, enter at label 7. Its first offset is
  # 128, so the adjusted bases never cause an out-of-range access.
  #
  # For partial groups (label 9), leave 9..16 limbs for two
  # independent loads from the ends. Any overlapping stores agree
  # because the destination is fresh. The last vector supplies the
  # high word without a load dependent on the paired store.
  # Full 32-limb XOR blocks go straight into the unrolled loop.
  fn __asm_bn_bitwise(rp, ap, bp, n, op) (i64 i64 i64 i64 i64) i64
    asm <<~ASM
      tbz x4, #1, 5f
      and x5, x3, #31
      cbz x5, 6f
      cmp x3, #16
      b.lo 3f
      cmp x5, #16
      b.ne 9f
      sub x1, x1, #128
      sub x2, x2, #128
      sub x0, x0, #128
      add x3, x3, #16
      b 7f
    6:
      ldp q0, q1, [x1, #0]
      ldp q4, q5, [x2, #0]
      ldp q2, q3, [x1, #32]
      ldp q6, q7, [x2, #32]
      eor.16b v0, v0, v4
      eor.16b v1, v1, v5
      eor.16b v2, v2, v6
      eor.16b v3, v3, v7
      stp q0, q1, [x0, #0]
      stp q2, q3, [x0, #32]
      ldp q0, q1, [x1, #64]
      ldp q4, q5, [x2, #64]
      ldp q2, q3, [x1, #96]
      ldp q6, q7, [x2, #96]
      eor.16b v0, v0, v4
      eor.16b v1, v1, v5
      eor.16b v2, v2, v6
      eor.16b v3, v3, v7
      stp q0, q1, [x0, #64]
      stp q2, q3, [x0, #96]
    7:
      ldp q0, q1, [x1, #128]
      ldp q4, q5, [x2, #128]
      ldp q2, q3, [x1, #160]
      ldp q6, q7, [x2, #160]
      eor.16b v0, v0, v4
      eor.16b v1, v1, v5
      eor.16b v2, v2, v6
      eor.16b v3, v3, v7
      stp q0, q1, [x0, #128]
      stp q2, q3, [x0, #160]
      ldp q0, q1, [x1, #192]
      ldp q4, q5, [x2, #192]
      ldp q2, q3, [x1, #224]
      ldp q6, q7, [x2, #224]
      eor.16b v0, v0, v4
      eor.16b v1, v1, v5
      eor.16b v2, v2, v6
      eor.16b v3, v3, v7
      stp q0, q1, [x0, #192]
      stp q2, q3, [x0, #224]
      subs x3, x3, #32
      add x1, x1, #256
      add x2, x2, #256
      add x0, x0, #256
      b.ne 6b
      ext.16b v3, v3, v3, #8
      fmov x0, d3
      ret
    9:
      ldp q0, q1, [x1]
      ldp q4, q5, [x2]
      ldp q2, q3, [x1, #32]
      ldp q6, q7, [x2, #32]
      eor.16b v0, v0, v4
      eor.16b v1, v1, v5
      eor.16b v2, v2, v6
      eor.16b v3, v3, v7
      stp q0, q1, [x0]
      stp q2, q3, [x0, #32]
      sub x3, x3, #8
      add x1, x1, #64
      add x2, x2, #64
      add x0, x0, #64
      cmp x3, #16
      b.hi 9b
    3:
      sub x3, x3, #8
      ldp q0, q1, [x1]
      ldp q4, q5, [x2]
      add x5, x1, x3, lsl #3
      add x6, x2, x3, lsl #3
      ldp q2, q3, [x1, #32]
      ldp q6, q7, [x2, #32]
      add x7, x0, x3, lsl #3
      ldp q16, q17, [x5]
      ldp q20, q21, [x6]
      eor.16b v0, v0, v4
      eor.16b v1, v1, v5
      ldp q18, q19, [x5, #32]
      ldp q22, q23, [x6, #32]
      eor.16b v2, v2, v6
      eor.16b v3, v3, v7
      eor.16b v16, v16, v20
      eor.16b v17, v17, v21
      stp q0, q1, [x0]
      stp q2, q3, [x0, #32]
      eor.16b v18, v18, v22
      eor.16b v19, v19, v23
      ext.16b v20, v19, v19, #8
      stp q16, q17, [x7]
      stp q18, q19, [x7, #32]
      fmov x0, d20
      ret
    5:
      and x5, x3, #7
      mov x6, #8
      cmp x5, #0
      csel x5, x6, x5, eq
    1:
      ldp q0, q1, [x1]
      ldp q2, q3, [x1, #32]
      ldp q4, q5, [x2]
      ldp q6, q7, [x2, #32]
      cbnz x4, 2f
      and.16b v0, v0, v4
      and.16b v1, v1, v5
      and.16b v2, v2, v6
      and.16b v3, v3, v7
      b 4f
    2:
      orr.16b v0, v0, v4
      orr.16b v1, v1, v5
      orr.16b v2, v2, v6
      orr.16b v3, v3, v7
    4:
      stp q0, q1, [x0]
      stp q2, q3, [x0, #32]
      subs x3, x3, x5
      add x1, x1, x5, lsl #3
      add x2, x2, x5, lsl #3
      add x0, x0, x5, lsl #3
      mov x5, #8
      b.ne 1b
      ldr x0, [x0, #-8]
      ret
    ASM

  # The numeric library is compiled into both the runtime and the
  # program. Keep the assembly here so full LTO sees a single definition.
  fn __bn_bitwise_wide_raw(rp, ap, bp, n, op) (i64 i64 i64 i64 i64) i64
    Tungsten.export!("w_bigint_bitwise_wide_raw")
    Tungsten.alwaysinline!
    __asm_bn_bitwise(rp, ap, bp, n, op)

  # The caller proved both positive inputs have n > 8 limbs. Keep the
  # allocation and final size store in the same frame as the vector call.
  # A zero high word is the only case needing a scan or demotion.
  fn w_bigint_xor_wide_raw(ap, bp, n) (i64 i64 i64) i64
    Tungsten.export!("w_bigint_xor_wide_raw")
    Tungsten.alwaysinline!
    r = __bi_alloc_hot_wide(__bi_tls_slot(0), n)
    top = __asm_bn_bitwise(r + 16, ap, bp, n, 2)
    raw_store_u32(r, 4, n)
    if top == 0
      return w_rt_bigint_normalize(r)
    __bi_box(r)

  # Equal 5..8-limb products into a 16-limb hot slot. Keep the tail
  # in x4 onward. Zero-extend a seven-limb multiplier to eight,
  # writing one extra zero word within that slot.
  # Add the low halves, commit one word, then add the high halves
  # one word lower. The saved carry joins the final adc. With radix B
  # and width w, tail + a[i] * b < B^(w+1), so it cannot overflow.
  fn __asm_bn_mul_medium(rp, ap, bp, n) (i64 i64 i64 i64) i64
    asm <<~ASM
      cmp x3, #6
      b.hi 3f
      ldp x10, x11, [x2, #0]
      ldp x12, x13, [x2, #16]
      ldr x14, [x2, #32]
      tbz x3, #0, 1f
      ldr x16, [x1], #8
      mul x4, x10, x16
      mul x5, x11, x16
      mul x6, x12, x16
      mul x7, x13, x16
      mul x8, x14, x16
      mov x17, xzr
      b 4f
    2:
      ldr x16, [x1], #8
      mul x2, x10, x16
      adds x4, x4, x2
      mul x2, x11, x16
      adcs x5, x5, x2
      mul x2, x12, x16
      adcs x6, x6, x2
      mul x2, x13, x16
      adcs x7, x7, x2
      mul x2, x14, x16
      adcs x8, x8, x2
      adc x17, xzr, xzr
    4:
      str x4, [x0], #8
      umulh x2, x10, x16
      adds x4, x5, x2
      umulh x2, x11, x16
      adcs x5, x6, x2
      umulh x2, x12, x16
      adcs x6, x7, x2
      umulh x2, x13, x16
      adcs x7, x8, x2
      umulh x2, x14, x16
      adc x8, x17, x2
      subs x3, x3, #1
      b.ne 2b
      stp x4, x5, [x0, #0]
      stp x6, x7, [x0, #16]
      str x8, [x0, #32]
      mov x0, xzr
      ret
    1:
      ldr x15, [x2, #40]
      mov x4, xzr
      mov x5, xzr
      mov x6, xzr
      mov x7, xzr
      mov x8, xzr
      mov x9, xzr
    2:
      ldr x16, [x1], #8
      mul x2, x10, x16
      adds x4, x4, x2
      mul x2, x11, x16
      adcs x5, x5, x2
      mul x2, x12, x16
      adcs x6, x6, x2
      mul x2, x13, x16
      adcs x7, x7, x2
      mul x2, x14, x16
      adcs x8, x8, x2
      mul x2, x15, x16
      adcs x9, x9, x2
      adc x17, xzr, xzr
      str x4, [x0], #8
      umulh x2, x10, x16
      adds x4, x5, x2
      umulh x2, x11, x16
      adcs x5, x6, x2
      umulh x2, x12, x16
      adcs x6, x7, x2
      umulh x2, x13, x16
      adcs x7, x8, x2
      umulh x2, x14, x16
      adcs x8, x9, x2
      umulh x2, x15, x16
      adc x9, x17, x2
      subs x3, x3, #1
      b.ne 2b
      stp x4, x5, [x0, #0]
      stp x6, x7, [x0, #16]
      stp x8, x9, [x0, #32]
      mov x0, xzr
      ret
    3:
      stp x19, x20, [sp, #-32]!
      stp x21, x22, [sp, #16]
      ldp x12, x13, [x2, #0]
      ldp x14, x15, [x2, #16]
      ldp x16, x17, [x2, #32]
      ldr x19, [x2, #48]
      mov x20, xzr
      tbnz x3, #0, 1f
      ldr x20, [x2, #56]
    1:
      mov x4, xzr
      mov x5, xzr
      mov x6, xzr
      mov x7, xzr
      mov x8, xzr
      mov x9, xzr
      mov x10, xzr
      mov x11, xzr
    2:
      ldr x21, [x1], #8
      mul x2, x12, x21
      adds x4, x4, x2
      mul x2, x13, x21
      adcs x5, x5, x2
      mul x2, x14, x21
      adcs x6, x6, x2
      mul x2, x15, x21
      adcs x7, x7, x2
      mul x2, x16, x21
      adcs x8, x8, x2
      mul x2, x17, x21
      adcs x9, x9, x2
      mul x2, x19, x21
      adcs x10, x10, x2
      mul x2, x20, x21
      adcs x11, x11, x2
      adc x22, xzr, xzr
      str x4, [x0], #8
      umulh x2, x12, x21
      adds x4, x5, x2
      umulh x2, x13, x21
      adcs x5, x6, x2
      umulh x2, x14, x21
      adcs x6, x7, x2
      umulh x2, x15, x21
      adcs x7, x8, x2
      umulh x2, x16, x21
      adcs x8, x9, x2
      umulh x2, x17, x21
      adcs x9, x10, x2
      umulh x2, x19, x21
      adcs x10, x11, x2
      umulh x2, x20, x21
      adc x11, x22, x2
      subs x3, x3, #1
      b.ne 2b
      stp x4, x5, [x0, #0]
      stp x6, x7, [x0, #16]
      stp x8, x9, [x0, #32]
      stp x10, x11, [x0, #48]
      ldp x21, x22, [sp, #16]
      ldp x19, x20, [sp], #32
      mov x0, xzr
      ret
    ASM

  fn w_bigint_mul_medium_raw(rp, ap, bp, n) (i64 i64 i64 i64) i64
    Tungsten.export!("w_bigint_mul_medium_raw")
    Tungsten.alwaysinline!
    __asm_bn_mul_medium(rp, ap, bp, n)

  # Multiply b in blocks of eight limbs. Return the number of limbs
  # consumed, leaving a short suffix for the row kernels. Full products
  # also stop before a sparse block to take advantage of cheap rows.
  # x23 advances through b, x24 counts remaining words, x25 counts
  # consumed words and x26 holds the length of a across blocks.
  # The upper 32 bits of x24 hold the per-block length decrement:
  # zero for full products, eight for low products of equal lengths.
  # For low products, stop the wide loop four rows early. Only
  # four output words remain, so finish with the low four columns
  # and discard the carry beyond the requested precision.
  # ADCS saves the carry as 0 or 1 and clears C, so the first block
  # can go straight to the store. Later blocks add the overlapping
  # result word before committing it and fold its carry into the high
  # halves. The sum is at most (B^8-1)*B + B-1 = B^9-1.
  fn __asm_bn_mul_blocks8(rp, ap, bp, na, nb, step) (i64 i64 i64 i64 i64 i64) i64
    asm <<~ASM
      stp x19, x20, [sp, #-64]!
      stp x21, x22, [sp, #16]
      stp x23, x24, [sp, #32]
      stp x25, x26, [sp, #48]
      mov x23, x2
      add x24, x4, x5, lsl #32
      mov x25, xzr
      mov x26, x3
    1:
      ldp x12, x13, [x23]
      ldp x14, x15, [x23, #16]
      ldp x16, x17, [x23, #32]
      ldp x19, x20, [x23, #48]
      tbnz x24, #35, 6f
      cmp x12, #1
      ccmp x13, #1, #0, hi
      ccmp x14, #1, #0, hi
      ccmp x15, #1, #0, hi
      ccmp x16, #1, #0, hi
      ccmp x17, #1, #0, hi
      ccmp x19, #1, #0, hi
      ccmp x20, #1, #0, hi
      b.ls 4f
    6:
      sub x3, x3, x24, lsr #33
      mov x4, xzr
      mov x5, xzr
      mov x6, xzr
      mov x7, xzr
      mov x8, xzr
      mov x9, xzr
      mov x10, xzr
      mov x11, xzr
    2:
      ldr x21, [x1], #8
      mul x2, x12, x21
      adds x4, x4, x2
      mul x2, x13, x21
      adcs x5, x5, x2
      mul x2, x14, x21
      adcs x6, x6, x2
      mul x2, x15, x21
      adcs x7, x7, x2
      mul x2, x16, x21
      adcs x8, x8, x2
      mul x2, x17, x21
      adcs x9, x9, x2
      mul x2, x19, x21
      adcs x10, x10, x2
      mul x2, x20, x21
      adcs x11, x11, x2
      adcs x22, xzr, xzr
      cbz x25, 3f
      ldr x2, [x0]
      adds x4, x4, x2
    3:
      str x4, [x0], #8
      umulh x2, x12, x21
      adcs x4, x5, x2
      umulh x2, x13, x21
      adcs x5, x6, x2
      umulh x2, x14, x21
      adcs x6, x7, x2
      umulh x2, x15, x21
      adcs x7, x8, x2
      umulh x2, x16, x21
      adcs x8, x9, x2
      umulh x2, x17, x21
      adcs x9, x10, x2
      umulh x2, x19, x21
      adcs x10, x11, x2
      umulh x2, x20, x21
      adc x11, x22, x2
      subs x3, x3, #1
      b.ne 2b
      tbnz x24, #35, 7f
      stp x4, x5, [x0, #0]
      stp x6, x7, [x0, #16]
      stp x8, x9, [x0, #32]
      stp x10, x11, [x0, #48]
      b 5f
    7:
      mov x3, #4
    8:
      ldr x21, [x1], #8
      mul x2, x12, x21
      adds x4, x4, x2
      mul x2, x13, x21
      adcs x5, x5, x2
      mul x2, x14, x21
      adcs x6, x6, x2
      mul x2, x15, x21
      adc x7, x7, x2
      cmp x25, #1
      b.lo 9f
      ldr x2, [x0]
      adds x4, x4, x2
    9:
      str x4, [x0], #8
      umulh x2, x12, x21
      adcs x4, x5, x2
      umulh x2, x13, x21
      adcs x5, x6, x2
      umulh x2, x14, x21
      adc x6, x7, x2
      subs x3, x3, #1
      b.ne 8b
    5:
      add x25, x25, #8
      sub x24, x24, #8
      add x23, x23, #64
      sub x1, x1, x26, lsl #3
      sub x0, x0, x26, lsl #3
      add x0, x0, #64
      sub x26, x26, x24, lsr #32
      mov x3, x26
      cmp w24, #8
      b.hs 1b
    4:
      mov x0, x25
      ldp x25, x26, [sp, #48]
      ldp x23, x24, [sp, #32]
      ldp x21, x22, [sp, #16]
      ldp x19, x20, [sp], #64
      ret
    ASM

  # Add up[0..n) * (v0 + v1*B) + seed to rp[0..n). Write the
  # first carry limb to rp[n] and return the next one. Each block
  # loads both the source and the accumulator once for two rows.
  fn __asm_bn_addmul_2s(rp, up, n, v0, v1, seed) (i64 i64 i64 i64 i64 i64) i64
    asm <<~ASM
      mov x7, x2
      mov x2, x3
      mov x3, x4
      mov x16, x5
      mov x17, xzr
      and x6, x7, #3
      cbz x6, 2f
    1:
      ldr x4, [x1], #8
      mul x8, x4, x2
      umulh x9, x4, x2
      mul x10, x4, x3
      umulh x11, x4, x3
      ldr x5, [x0]
      adds x8, x8, x16
      adcs x9, x9, x17
      adc x11, x11, xzr
      adds x8, x8, x5
      adcs x16, x9, x10
      adc x17, x11, xzr
      str x8, [x0], #8
      sub x6, x6, #1
      cbnz x6, 1b
    2:
      lsr x7, x7, #2
      cbz x7, 4f
    3:
      ldp x4, x5, [x1], #32
      mul x8, x4, x2
      umulh x12, x4, x2
      mul x9, x5, x2
      umulh x13, x5, x2
      adds x8, x8, x16
      ldp x6, x16, [x1, #-16]
      mul x10, x6, x2
      umulh x14, x6, x2
      adcs x9, x9, x12
      mul x11, x16, x2
      umulh x15, x16, x2
      adcs x10, x10, x13
      adcs x11, x11, x14
      adc x15, x15, xzr
      mul x12, x4, x3
      umulh x13, x4, x3
      mul x14, x5, x3
      umulh x4, x5, x3
      adds x12, x12, x17
      mul x5, x6, x3
      umulh x17, x6, x3
      adcs x14, x14, x13
      mul x6, x16, x3
      umulh x13, x16, x3
      adcs x5, x5, x4
      adcs x6, x6, x17
      adc x13, x13, xzr
      ldp x4, x16, [x0]
      adds x8, x8, x4
      adcs x9, x9, x16
      ldp x4, x16, [x0, #16]
      adcs x10, x10, x4
      adcs x11, x11, x16
      adc x15, x15, xzr
      adds x9, x9, x12
      adcs x10, x10, x14
      adcs x11, x11, x5
      adcs x16, x6, x15
      adc x17, x13, xzr
      stp x8, x9, [x0], #32
      stp x10, x11, [x0, #-16]
      sub x7, x7, #1
      cbnz x7, 3b
    4:
      str x16, [x0]
      mov x0, x17
      ret
    ASM

  fn __asm_bn_addmul_1(rp, up, n, v) (i64 i64 i64 i64) i64
    asm <<~ASM
      mov x15, xzr
      tbz w2, #0, 1f
      ldr x4, [x1], #8
      mul x8, x4, x3
      umulh x12, x4, x3
      ldr x4, [x0]
      adds x8, x4, x8
      cinc x15, x12, hs
      str x8, [x0], #8
    1:
      tbz w2, #1, 2f
      ldp x4, x5, [x1], #16
      mul x8, x4, x3
      umulh x12, x4, x3
      mul x9, x5, x3
      umulh x13, x5, x3
      adds x8, x8, x15
      adcs x9, x9, x12
      ldp x4, x5, [x0]
      adc x15, x13, xzr
      adds x8, x4, x8
      adcs x9, x5, x9
      cinc x15, x15, hs
      stp x8, x9, [x0], #16
    2:
      ubfx x2, x2, #2, #30
      cbz x2, 5f
      ldp x4, x5, [x1], #32
      ldp x6, x7, [x1, #-16]
      b 4f
    3:
      ldp x4, x5, [x1], #32
      ldp x6, x7, [x1, #-16]
      adds x8, x16, x8
      adcs x9, x17, x9
      stp x8, x9, [x0], #32
      adcs x10, x12, x10
      adcs x11, x13, x11
      stp x10, x11, [x0, #-16]
      cinc x15, x15, hs
    4:
      sub x2, x2, #1
      mul x8, x4, x3
      umulh x12, x4, x3
      mul x9, x5, x3
      umulh x13, x5, x3
      adds x8, x8, x15
      mul x10, x6, x3
      umulh x14, x6, x3
      adcs x9, x9, x12
      mul x11, x7, x3
      umulh x15, x7, x3
      adcs x10, x10, x13
      ldp x16, x17, [x0]
      adcs x11, x11, x14
      ldp x12, x13, [x0, #16]
      adc x15, x15, xzr
      cbnz x2, 3b
      adds x8, x16, x8
      adcs x9, x17, x9
      adcs x10, x12, x10
      adcs x11, x13, x11
      stp x8, x9, [x0]
      stp x10, x11, [x0, #16]
      cinc x0, x15, hs
      ret
    5:
      mov x0, x15
      ret
    ASM

  fn __asm_bn_submul_1(rp, up, n, v) (i64 i64 i64 i64) i64
    asm <<~ASM
      adds x15, xzr, xzr
      tbz w2, #0, 1f
      ldr x4, [x1], #8
      mul x8, x4, x3
      umulh x12, x4, x3
      ldr x4, [x0]
      subs x8, x4, x8
      cinc x15, x12, lo
      str x8, [x0], #8
    1:
      tbz w2, #1, 2f
      ldp x4, x5, [x1], #16
      mul x8, x4, x3
      umulh x12, x4, x3
      mul x9, x5, x3
      umulh x13, x5, x3
      adds x8, x8, x15
      adcs x9, x9, x12
      ldp x4, x5, [x0]
      adc x15, x13, xzr
      subs x8, x4, x8
      sbcs x9, x5, x9
      cinc x15, x15, lo
      stp x8, x9, [x0], #16
    2:
      ubfx x2, x2, #2, #30
      cbz x2, 5f
      ldp x4, x5, [x1], #32
      ldp x6, x7, [x1, #-16]
      b 4f
    5:
      mov x0, x15
      ret
    3:
      ldp x4, x5, [x1], #32
      ldp x6, x7, [x1, #-16]
      subs x8, x16, x8
      sbcs x9, x17, x9
      stp x8, x9, [x0], #32
      sbcs x10, x12, x10
      sbcs x11, x13, x11
      stp x10, x11, [x0, #-16]
      cinc x15, x15, lo
    4:
      sub x2, x2, #1
      mul x8, x4, x3
      umulh x12, x4, x3
      mul x9, x5, x3
      umulh x13, x5, x3
      adds x8, x8, x15
      mul x10, x6, x3
      umulh x14, x6, x3
      adcs x9, x9, x12
      mul x11, x7, x3
      umulh x15, x7, x3
      adcs x10, x10, x13
      ldp x16, x17, [x0]
      adcs x11, x11, x14
      ldp x12, x13, [x0, #16]
      adc x15, x15, xzr
      cbnz x2, 3b
      subs x8, x16, x8
      sbcs x9, x17, x9
      sbcs x10, x12, x10
      sbcs x11, x13, x11
      stp x8, x9, [x0]
      stp x10, x11, [x0, #16]
      cinc x0, x15, lo
      ret
    ASM

  # In a full block subtract the four low products first, then the
  # previous borrow and three high products. Only the second chain
  # depends on x17 from the previous block. Both borrows contribute
  # to the outgoing high word, which is bounded by v. Both loads
  # from each input use the same base. Fetch the dividend low pair
  # first so the borrow chain can start before the high pair arrives.
  fn __asm_bn_submul_from_1(rp, mp, up, n, v) (i64 i64 i64 i64 i64) i64
    asm <<~ASM
      mov x17, xzr
      tbz w3, #0, 1f
      ldr x5, [x2], #8
      mul x9, x5, x4
      umulh x13, x5, x4
      ldr x5, [x1], #8
      adds x9, x9, x17
      adc x17, x13, xzr
      subs x9, x5, x9
      cinc x17, x17, lo
      str x9, [x0], #8
    1:
      tbz w3, #1, 2f
      ldp x5, x6, [x2], #16
      mul x9, x5, x4
      umulh x13, x5, x4
      mul x10, x6, x4
      umulh x14, x6, x4
      adds x9, x9, x17
      adcs x10, x10, x13
      adc x17, x14, xzr
      ldp x5, x6, [x1], #16
      subs x9, x5, x9
      sbcs x10, x6, x10
      cinc x17, x17, lo
      stp x9, x10, [x0], #16
    2:
      lsr w3, w3, #2
      cbz w3, 4f
    3:
      ldp x7, x8, [x2, #16]
      ldp x5, x6, [x2], #32
      mul x9, x5, x4
      umulh x13, x5, x4
      mul x10, x6, x4
      umulh x14, x6, x4
      mul x11, x7, x4
      umulh x15, x7, x4
      mul x12, x8, x4
      umulh x16, x8, x4
      ldp x5, x6, [x1]
      ldp x7, x8, [x1, #16]
      add x1, x1, #32
      subs x9, x5, x9
      sbcs x10, x6, x10
      sbcs x11, x7, x11
      sbcs x12, x8, x12
      cinc x16, x16, lo
      subs x9, x9, x17
      sbcs x10, x10, x13
      sbcs x11, x11, x14
      sbcs x12, x12, x15
      cinc x17, x16, lo
      stp x11, x12, [x0, #16]
      stp x9, x10, [x0], #32
      subs w3, w3, #1
      b.ne 3b
    4:
      mov x0, x17
      ret
    ASM

  # rp = up * v + seed. The high word and carry flag together hold
  # the carry to the next limb, including across the odd prefix.
  fn __asm_bn_mul_1(rp, up, n, v, seed) (i64 i64 i64 i64 i64) i64
    asm <<~ASM
      mov x17, x4
      cmn xzr, xzr
      tbz w2, #0, 1f
      ldr x4, [x1], #8
      mul x8, x4, x3
      adds x8, x8, x17
      umulh x17, x4, x3
      str x8, [x0], #8
    1:
      tbz w2, #1, 2f
      ldp x4, x5, [x1], #16
      mul x8, x4, x3
      umulh x12, x4, x3
      mul x9, x5, x3
      umulh x13, x5, x3
      adcs x8, x8, x17
      adcs x9, x9, x12
      mov x17, x13
      stp x8, x9, [x0], #16
    2:
      tbz w2, #2, 5f
      ldp x4, x5, [x1], #32
      ldp x6, x7, [x1, #-16]
      mul x8, x4, x3
      umulh x12, x4, x3
      mul x9, x5, x3
      umulh x13, x5, x3
      mul x10, x6, x3
      umulh x14, x6, x3
      mul x11, x7, x3
      adcs x8, x8, x17
      umulh x15, x7, x3
      adcs x9, x9, x12
      adcs x10, x10, x13
      adcs x11, x11, x14
      mov x17, x15
      stp x8, x9, [x0], #32
      stp x10, x11, [x0, #-16]
    5:
      ubfx x2, x2, #3, #29
      cbz x2, 4f
    3:
      ldp x4, x5, [x1], #64
      ldp x6, x7, [x1, #-48]
      mul x8, x4, x3
      umulh x12, x4, x3
      mul x9, x5, x3
      umulh x13, x5, x3
      mul x10, x6, x3
      umulh x14, x6, x3
      mul x11, x7, x3
      adcs x8, x8, x17
      umulh x16, x7, x3
      adcs x9, x9, x12
      ldp x4, x5, [x1, #-32]
      adcs x10, x10, x13
      ldp x6, x7, [x1, #-16]
      adcs x11, x11, x14
      stp x8, x9, [x0], #64
      stp x10, x11, [x0, #-48]
      mul x8, x4, x3
      umulh x12, x4, x3
      mul x9, x5, x3
      umulh x13, x5, x3
      mul x10, x6, x3
      umulh x14, x6, x3
      mul x11, x7, x3
      adcs x8, x8, x16
      umulh x17, x7, x3
      adcs x9, x9, x12
      adcs x10, x10, x13
      adcs x11, x11, x14
      stp x8, x9, [x0, #-32]
      stp x10, x11, [x0, #-16]
      sub x2, x2, #1
      cbnz x2, 3b
    4:
      adc x0, x17, xzr
      ret
    ASM

  fn __asm_bn_add_n(r, a, b, m) (i64 i64 i64 i64) i64
    asm <<~ASM
      ubfx x16, x3, #2, #30
      cmn xzr, xzr
      tbz w3, #0, 1f
      ldr x4, [x1], #8
      ldr x8, [x2], #8
      adcs x12, x4, x8
      str x12, [x0], #8
    1:
      tbz w3, #1, 2f
      ldp x4, x5, [x1], #16
      ldp x8, x9, [x2], #16
      adcs x12, x4, x8
      adcs x13, x5, x9
      stp x12, x13, [x0], #16
    2:
      cbz x16, 4f
    3:
      ldp x4, x5, [x1], #32
      ldp x6, x7, [x1, #-16]
      ldp x8, x9, [x2], #32
      ldp x10, x11, [x2, #-16]
      adcs x12, x4, x8
      adcs x13, x5, x9
      adcs x14, x6, x10
      adcs x15, x7, x11
      stp x12, x13, [x0], #32
      stp x14, x15, [x0, #-16]
      sub x16, x16, #1
      cbnz x16, 3b
    4:
      cset x0, hs
      ret
    ASM

  fn __asm_bn_sub_n(r, a, b, m) (i64 i64 i64 i64) i64
    asm <<~ASM
      ubfx x16, x3, #2, #30
      cmp xzr, xzr
      tbz w3, #0, 1f
      ldr x4, [x1], #8
      ldr x8, [x2], #8
      sbcs x12, x4, x8
      str x12, [x0], #8
    1:
      tbz w3, #1, 2f
      ldp x4, x5, [x1], #16
      ldp x8, x9, [x2], #16
      sbcs x12, x4, x8
      sbcs x13, x5, x9
      stp x12, x13, [x0], #16
    2:
      cbz x16, 4f
    3:
      ldp x4, x5, [x1], #32
      ldp x6, x7, [x1, #-16]
      ldp x8, x9, [x2], #32
      ldp x10, x11, [x2, #-16]
      sbcs x12, x4, x8
      sbcs x13, x5, x9
      sbcs x14, x6, x10
      sbcs x15, x7, x11
      stp x12, x13, [x0], #32
      stp x14, x15, [x0, #-16]
      sub x16, x16, #1
      cbnz x16, 3b
    4:
      cset x0, lo
      ret
    ASM

  # Difference for an even Karatsuba split with a positive even
  # number of words per half. Keep the ordering in flags through the
  # pointer swap, then use a single forward borrow chain.
  fn __asm_bn_diff_even(r, a, b, n) (i64 i64 i64 i64) i64
    asm <<~ASM
      mov x17, x3
      lsr x16, x3, #2
    1:
      sub x3, x3, #1
      ldr x4, [x1, x3, lsl #3]
      ldr x5, [x2, x3, lsl #3]
      cmp x4, x5
      b.ne 2f
      cbnz x3, 1b
      mov x0, xzr
      ret
    2:
      mov x4, x1
      csel x1, x1, x2, hi
      csel x2, x2, x4, hi
      mov x3, #1
      cneg x3, x3, lo
      cmp xzr, xzr
      tbz x17, #1, 3f
      ldp x4, x5, [x1], #16
      ldp x8, x9, [x2], #16
      subs x4, x4, x8
      sbcs x5, x5, x9
      stp x4, x5, [x0], #16
      cbz x16, 4f
    3:
      ldp x4, x5, [x1], #32
      ldp x6, x7, [x1, #-16]
      ldp x8, x9, [x2], #32
      ldp x10, x11, [x2, #-16]
      sbcs x4, x4, x8
      sbcs x5, x5, x9
      sbcs x6, x6, x10
      sbcs x7, x7, x11
      stp x4, x5, [x0], #32
      stp x6, x7, [x0, #-16]
      sub x16, x16, #1
      cbnz x16, 3b
    4:
      mov x0, x3
      ret
    ASM

  # Compare long equal prefixes eight words at a time. A widening sum
  # of the OR of XORs is zero iff every pair is equal. Revisit the first
  # mismatching group in pairs, highest word first. With only eight
  # words, go straight to the pairs and allow equality at the end.
  fn __asm_bn_cmp_n(a, b, n) (i64 i64 i64) i64
    asm <<~ASM
      add x0, x0, x2, lsl #3
      add x1, x1, x2, lsl #3
      cmp x2, #8
      b.eq 5f
      ldr x3, [x0, #-8]
      ldr x4, [x1, #-8]
      cmp x3, x4
      b.ne 4f
    1:
      ldp q0, q1, [x0, #-32]
      ldp q2, q3, [x0, #-64]
      ldp q4, q5, [x1, #-32]
      ldp q6, q7, [x1, #-64]
      eor.16b v0, v0, v4
      eor.16b v1, v1, v5
      eor.16b v2, v2, v6
      eor.16b v3, v3, v7
      orr.16b v0, v0, v1
      orr.16b v2, v2, v3
      orr.16b v0, v0, v2
      uaddlv.8h s0, v0
      fmov w5, s0
      cbnz x5, 5f
      sub x2, x2, #8
      sub x0, x0, #64
      sub x1, x1, #64
      cmp x2, #8
      b.hs 1b
      cbz x2, 3f
    2:
      sub x0, x0, #8
      sub x1, x1, #8
      ldr x3, [x0]
      ldr x4, [x1]
      cmp x3, x4
      b.ne 4f
      subs x2, x2, #1
      b.ne 2b
    3:
      mov x0, xzr
      ret
    5:
      ldp x3, x4, [x0, #-16]
      ldp x5, x6, [x1, #-16]
      cmp x4, x6
      b.ne 4f
      cmp x3, x5
      b.ne 4f
      ldp x3, x4, [x0, #-32]
      ldp x5, x6, [x1, #-32]
      cmp x4, x6
      b.ne 4f
      cmp x3, x5
      b.ne 4f
      ldp x3, x4, [x0, #-48]
      ldp x5, x6, [x1, #-48]
      cmp x4, x6
      b.ne 4f
      cmp x3, x5
      b.ne 4f
      ldp x3, x4, [x0, #-64]
      ldp x5, x6, [x1, #-64]
      cmp x4, x6
      b.ne 4f
      cmp x3, x5
    4:
      cset x3, hi
      cset x4, lo
      sub x0, x3, x4
      ret
    ASM

  # Produce n adjacent-word funnels from n+1 input limbs, n >= 5.
  # The left count is 1..63. USHL interprets a negative count as a
  # logical right shift. Both shifts use the same pair of input streams.
  # For 5..8 pairs, process the first and last four. The overlapping
  # stores agree and both loads stay within the n+1 input limbs.
  # For 9+ pairs, walk backwards by eight until the first eight pairs
  # cover what remains. At label 2, x2 is the signed offset from eight
  # (-3..0), so x2 + 4 locates the last four pairs in this window.
  # The buffers may overlap when n <= 8 or when rp is above ap.
  fn __asm_bn_funnel(rp, ap, n, left) (i64 i64 i64 i64) i64
    asm <<~ASM
      sub x4, x3, #64
      dup.2d v16, x3
      dup.2d v17, x4
      add x5, x1, #8
      subs x2, x2, #8
      b.ls 2f
    1:
      add x3, x1, x2, lsl #3
      add x4, x5, x2, lsl #3
      add x6, x0, x2, lsl #3
      ldp q0, q1, [x3]
      ldp q2, q3, [x3, #32]
      ldp q4, q5, [x4]
      ldp q6, q7, [x4, #32]
      subs x2, x2, #8
      ushl.2d v0, v0, v17
      ushl.2d v1, v1, v17
      ushl.2d v2, v2, v17
      ushl.2d v3, v3, v17
      ushl.2d v4, v4, v16
      ushl.2d v5, v5, v16
      ushl.2d v6, v6, v16
      ushl.2d v7, v7, v16
      orr.16b v0, v0, v4
      orr.16b v1, v1, v5
      orr.16b v2, v2, v6
      orr.16b v3, v3, v7
      stp q0, q1, [x6]
      stp q2, q3, [x6, #32]
      b.gt 1b
      mov x2, xzr
    2:
      add x6, x2, #4
      ldp q0, q1, [x1]
      ldp q4, q5, [x5]
      add x1, x1, x6, lsl #3
      add x5, x5, x6, lsl #3
      add x6, x0, x6, lsl #3
      ldp q2, q3, [x1]
      ldp q6, q7, [x5]
      ushl.2d v0, v0, v17
      ushl.2d v1, v1, v17
      ushl.2d v4, v4, v16
      ushl.2d v5, v5, v16
      ushl.2d v2, v2, v17
      ushl.2d v3, v3, v17
      ushl.2d v6, v6, v16
      ushl.2d v7, v7, v16
      orr.16b v0, v0, v4
      orr.16b v1, v1, v5
      orr.16b v2, v2, v6
      orr.16b v3, v3, v7
      stp q0, q1, [x0]
      stp q2, q3, [x6]
      mov x0, xzr
      ret
    ASM

on !arm64
  fn __asm_bn_addmul_1(rp, up, n_in, v) (i64 i64 i64 i64) i64
    n = __rt_sext32(n_in)
    carry = 0 ## u64
    vu = v ## u64
    i = 0
    while i < n
      p = ((raw_load_u64(up, i * 8) ## u64) ## u128) * (vu ## u128) + ((raw_load_u64(rp, i * 8) ## u64) ## u128) + (carry ## u128)
      raw_store_u64(rp, i * 8, (p ## u64) ## i64)
      carry = (p >> 64) ## u64
      i += 1
    carry ## i64

  fn __asm_bn_submul_1(rp, up, n_in, v) (i64 i64 i64 i64) i64
    n = __rt_sext32(n_in)
    borrow = 0 ## u64
    vu = v ## u64
    i = 0
    while i < n
      prod = ((raw_load_u64(up, i * 8) ## u64) ## u128) * (vu ## u128)
      lo = prod ## u64
      hi = (prod >> 64) ## u64
      s = lo + borrow
      c = s < lo ? (1 ## u64) : (0 ## u64)
      m = raw_load_u64(rp, i * 8) ## u64
      raw_store_u64(rp, i * 8, (m - s) ## i64)
      borrow = hi + c + (m < s ? (1 ## u64) : (0 ## u64))
      i += 1
    borrow ## i64

  fn __asm_bn_submul_from_1(rp, mp, up, n_in, v) (i64 i64 i64 i64 i64) i64
    n = __rt_sext32(n_in)
    borrow = 0 ## u64
    vu = v ## u64
    i = 0
    while i < n
      prod = ((raw_load_u64(up, i * 8) ## u64) ## u128) * (vu ## u128)
      lo = prod ## u64
      hi = (prod >> 64) ## u64
      s = lo + borrow
      c = s < lo ? (1 ## u64) : (0 ## u64)
      m = raw_load_u64(mp, i * 8) ## u64
      raw_store_u64(rp, i * 8, (m - s) ## i64)
      borrow = hi + c + (m < s ? (1 ## u64) : (0 ## u64))
      i += 1
    borrow ## i64

  fn __asm_bn_mul_1(rp, up, n_in, v, seed) (i64 i64 i64 i64 i64) i64
    n = __rt_sext32(n_in)
    carry = seed ## u64
    vu = v ## u64
    i = 0
    while i < n
      p = ((raw_load_u64(up, i * 8) ## u64) ## u128) * (vu ## u128) + (carry ## u128)
      raw_store_u64(rp, i * 8, (p ## u64) ## i64)
      carry = (p >> 64) ## u64
      i += 1
    carry ## i64

  fn __asm_bn_add_n(r, a, b, m_in) (i64 i64 i64 i64) i64
    m = __rt_sext32(m_in)
    carry = 0 ## u64
    i = 0
    while i < m
      s = ((raw_load_u64(a, i * 8) ## u64) ## u128) + ((raw_load_u64(b, i * 8) ## u64) ## u128) + (carry ## u128)
      raw_store_u64(r, i * 8, (s ## u64) ## i64)
      carry = (s >> 64) ## u64
      i += 1
    carry ## i64

  fn __asm_bn_sub_n(r, a, b, m_in) (i64 i64 i64 i64) i64
    m = __rt_sext32(m_in)
    borrow = 0 ## u64
    i = 0
    while i < m
      av = raw_load_u64(a, i * 8) ## u64
      bv = raw_load_u64(b, i * 8) ## u64
      t = av - bv
      b1 = av < bv ? (1 ## u64) : (0 ## u64)
      d = t - borrow
      b2 = t < borrow ? (1 ## u64) : (0 ## u64)
      raw_store_u64(r, i * 8, d ## i64)
      borrow = b1 | b2
      i += 1
    borrow ## i64

fn w_rt_bn_addmul_1(rp, up, n, v) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_addmul_1")
  Tungsten.alwaysinline!
  __asm_bn_addmul_1(rp, up, n, v)

fn bn_submul_1(rp, up, n, v) (i64 i64 i64 i64) i64
  Tungsten.export!("bn_submul_1")
  Tungsten.alwaysinline!
  __asm_bn_submul_1(rp, up, n, v)

fn w_rt_bn_submul_from_1(rp, mp, up, n, v) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_submul_from_1")
  Tungsten.alwaysinline!
  __asm_bn_submul_from_1(rp, mp, up, n, v)

fn w_rt_bn_mul_1(rp, up, n, v) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_mul_1")
  Tungsten.alwaysinline!
  __asm_bn_mul_1(rp, up, n, v, 0)

on macos && arm64 with apple_m3_max
  # Whole groups of eight limbs, 1 <= k < 64, distinct buffers.
  # Only the first group needs a zero below the low word. Splice it
  # in registers, then load both streams independently with the carry
  # stream trailing by eight bytes. Never read before or past src.
  fn __asm_bn_shl_groups(dst, src, words, k) (i64 i64 i64 i64) i64
    asm <<~ASM
      add x5, x1, #56
      ldp q2, q3, [x1, #32]
      ldp q0, q1, [x1], #64
      sub x4, x3, #64
      dup.2d v16, x3
      dup.2d v17, x4
      eor.16b v18, v18, v18
      ext.16b v4, v18, v0, #8
      ext.16b v5, v0, v1, #8
      ext.16b v6, v1, v2, #8
      ext.16b v7, v2, v3, #8
      b 2f
    1:
      ldp q2, q3, [x1, #32]
      ldp q6, q7, [x5, #32]
      ldp q0, q1, [x1], #64
      ldp q4, q5, [x5], #64
    2:
      subs x2, x2, #8
      ushl.2d v0, v0, v16
      ushl.2d v1, v1, v16
      ushl.2d v4, v4, v17
      ushl.2d v5, v5, v17
      ushl.2d v2, v2, v16
      ushl.2d v3, v3, v16
      ushl.2d v6, v6, v17
      ushl.2d v7, v7, v17
      orr.16b v0, v0, v4
      orr.16b v1, v1, v5
      orr.16b v2, v2, v6
      orr.16b v3, v3, v7
      stp q2, q3, [x0, #32]
      stp q0, q1, [x0], #64
      b.ne 1b
      ret
    ASM

# M3 Max schedule. Peel 1, 2 and 4 words before the eight-word loop.
# Load both input pairs before storing so exact in-place aliases work.
# The outgoing carry normally depends only on the last two operands.
# CMN or CMP starts the next block independently of the previous chain.
# The exceptions propagate the incoming flag: complementary words for
# addition (xor + 1 wraps to zero), equal words for subtraction. CBZ
# preserves the true ADCS/SBCS flag in these cases, including at exit.
on macos && arm64 with apple_m3_max
  fn __asm_bn_add_blocks(r, a, b, m) (i64 i64 i64 i64) i64
    asm <<~ASM
      ubfx x16, x3, #2, #30
      cmn xzr, xzr
      tbz w3, #0, 1f
      ldr x4, [x1], #8
      ldr x8, [x2], #8
      adcs x12, x4, x8
      str x12, [x0], #8
    1:
      tbz w3, #1, 2f
      ldp x4, x5, [x1], #16
      ldp x8, x9, [x2], #16
      adcs x12, x4, x8
      adcs x13, x5, x9
      stp x12, x13, [x0], #16
    2:
      cbz x16, 4f
      tbnz x16, #0, 6f
    3:
      ldp x4, x5, [x1]
      ldp x6, x7, [x1, #16]
      add x1, x1, #32
      ldp x8, x9, [x2]
      ldp x10, x11, [x2, #16]
      add x2, x2, #32
      adcs x12, x4, x8
      adcs x13, x5, x9
      adcs x14, x6, x10
      adcs x15, x7, x11
      stp x12, x13, [x0]
      stp x14, x15, [x0, #16]
      add x0, x0, #32
      sub x16, x16, #1
    6:
      ldp x4, x5, [x1]
      ldp x6, x7, [x1, #16]
      add x1, x1, #32
      ldp x8, x9, [x2]
      ldp x10, x11, [x2, #16]
      add x2, x2, #32
      eor x17, x7, x11
      add x17, x17, #1
      adcs x12, x4, x8
      adcs x13, x5, x9
      adcs x14, x6, x10
      adcs x15, x7, x11
      stp x12, x13, [x0]
      stp x14, x15, [x0, #16]
      add x0, x0, #32
      cbz x17, 5f
      cmn x7, x11
    5:
      sub x16, x16, #1
      cbnz x16, 3b
    4:
      cset x0, hs
      ret
    ASM

  fn __asm_bn_sub_blocks(r, a, b, m) (i64 i64 i64 i64) i64
    asm <<~ASM
      ubfx x16, x3, #2, #30
      cmp xzr, xzr
      tbz w3, #0, 1f
      ldr x4, [x1], #8
      ldr x8, [x2], #8
      sbcs x12, x4, x8
      str x12, [x0], #8
    1:
      tbz w3, #1, 2f
      ldp x4, x5, [x1], #16
      ldp x8, x9, [x2], #16
      sbcs x12, x4, x8
      sbcs x13, x5, x9
      stp x12, x13, [x0], #16
    2:
      cbz x16, 4f
      tbnz x16, #0, 6f
    3:
      ldp x4, x5, [x1]
      ldp x6, x7, [x1, #16]
      add x1, x1, #32
      ldp x8, x9, [x2]
      ldp x10, x11, [x2, #16]
      add x2, x2, #32
      sbcs x12, x4, x8
      sbcs x13, x5, x9
      sbcs x14, x6, x10
      sbcs x15, x7, x11
      stp x12, x13, [x0]
      stp x14, x15, [x0, #16]
      add x0, x0, #32
      sub x16, x16, #1
    6:
      ldp x4, x5, [x1]
      ldp x6, x7, [x1, #16]
      add x1, x1, #32
      ldp x8, x9, [x2]
      ldp x10, x11, [x2, #16]
      add x2, x2, #32
      eor x17, x7, x11
      sbcs x12, x4, x8
      sbcs x13, x5, x9
      sbcs x14, x6, x10
      sbcs x15, x7, x11
      stp x12, x13, [x0]
      stp x14, x15, [x0, #16]
      add x0, x0, #32
      cbz x17, 5f
      cmp x7, x11
    5:
      sub x16, x16, #1
      cbnz x16, 3b
    4:
      cset x0, lo
      ret
    ASM

fn w_rt_bn_add_n(r, a, b, m) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_add_n")
  Tungsten.alwaysinline!
  on macos && arm64 with apple_m3_max
    return __asm_bn_add_blocks(r, a, b, m)
  __asm_bn_add_n(r, a, b, m)

# The two positive magnitudes have n >= 5 words. Keep the hot pool take
# and result publication in the same frame. A bootstrap runtime can be
# built for a more general CPU than its caller, so select the carry loop
# inside the runtime and always export the entry.
fn w_bigint_add_equal_wide_raw(a, b, n) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_add_equal_wide_raw")
  r = __bi_alloc_hot_wide(__bi_tls_slot(0), n + 1)
  carry = w_rt_bn_add_n(r + 16, __bi_ptr(a) + 16, __bi_ptr(b) + 16, n)
  raw_store_u64(r + 16, n * 8, carry)
  raw_store_u32(r, 4, n + carry)
  __bi_box(r)

fn w_rt_bn_sub_n(r, a, b, m) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_sub_n")
  Tungsten.alwaysinline!
  on macos && arm64 with apple_m3_max
    return __asm_bn_sub_blocks(r, a, b, m)
  __asm_bn_sub_n(r, a, b, m)

fn w_rt_bn_add16_fixed(r, a, b) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_add16_fixed")
  Tungsten.alwaysinline!
  __asm_bn_add_n(r, a, b, 16)

fn w_rt_bn_sub16_fixed(r, a, b) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_sub16_fixed")
  Tungsten.alwaysinline!
  __asm_bn_sub_n(r, a, b, 16)

fn w_rt_bn_addmul_2(rp, up, n_in, v0, v1) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_addmul_2")
  n = __rt_sext32(n_in)
  on arm64
    if n > 0
      return __asm_bn_addmul_2s(rp, up, n ## i64, v0, v1, 0)
  c0 = w_rt_bn_addmul_1(rp, up, n, v0)
  raw_store_u64(rp, n * 8, c0)
  w_rt_bn_addmul_1(rp + 8, up, n, v1)

fn w_rt_bn_mul_2(rp, up, n_in, v0, v1) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_mul_2")
  n = __rt_sext32(n_in)
  c0 = w_rt_bn_mul_1(rp, up, n, v0)
  raw_store_u64(rp, n * 8, c0)
  w_rt_bn_addmul_1(rp + 8, up, n, v1)

fn w_rt_bn_addto(out, room_in, b, n_in) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_addto")
  Tungsten.inline!
  room = __rt_sext32(room_in)
  n = __rt_sext32(n_in)
  cnt = n < room ? n : room
  if cnt <= 0
    return 0
  carry = w_rt_bn_add_n(out, out, b, cnt)
  i = cnt
  while carry != 0 && i < room
    nv = raw_load_u64(out, i * 8) + 1
    raw_store_u64(out, i * 8, nv)
    carry = nv == 0 ? 1 : 0
    i += 1
  0

fn w_rt_bn_cmp_n(a, b, m_in) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_cmp_n")
  Tungsten.inline!
  i = __rt_sext32(m_in) - 1 ## i64
  on arm64
    if i >= 7
      return __asm_bn_cmp_n(a, b, (i + 1) ## i64)
  on !arm64
    if i >= 7
      # Keep the paired scan on targets without the eight-word kernel.
      while i >= 1
        ah = raw_load_u64(a, i * 8) ## i64
        bh = raw_load_u64(b, i * 8) ## i64
        al = raw_load_u64(a, (i - 1) * 8) ## i64
        bl = raw_load_u64(b, (i - 1) * 8) ## i64
        if ((ah ^ bh) | (al ^ bl)) != 0
          if ah != bh
            return __rt_ult64(ah, bh) != 0 ? -1 : 1
          return __rt_ult64(al, bl) != 0 ? -1 : 1
        i -= 2
  while i >= 0
    ai = raw_load_u64(a, i * 8) ## i64
    bi = raw_load_u64(b, i * 8) ## i64
    if ai != bi
      return __rt_ult64(ai, bi) != 0 ? -1 : 1
    i -= 1
  0

fn w_rt_bigint_compare_mag(a, b, len_in) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_compare_mag")
  Tungsten.alwaysinline!
  w_rt_bn_cmp_n(a, b, len_in)

fn w_rt_mag_cmp(a, alen_in, b, blen_in) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_mag_cmp")
  Tungsten.inline!
  alen = __rt_sext32(alen_in)
  blen = __rt_sext32(blen_in)
  while alen > 0 && raw_load_u64(a, (alen - 1) * 8) == 0
    alen -= 1
  while blen > 0 && raw_load_u64(b, (blen - 1) * 8) == 0
    blen -= 1
  if alen != blen
    return alen < blen ? -1 : 1
  w_rt_bn_cmp_n(a, b, alen)

fn w_rt_bigint_compare(a, b) (i64 i64) i64
  Tungsten.export!("w_rt_bigint_compare")
  sc = stack_alloc(32)
  al = w_rt_integer_limbs(a, sc, sc + 16)
  bl = w_rt_integer_limbs(b, sc + 8, sc + 20)
  alen = raw_load_i32(sc, 16)
  blen = raw_load_i32(sc, 20)
  if alen != blen
    return alen < blen ? -1 : 1
  if alen == 0
    return 0
  if alen > 0
    return w_rt_bn_cmp_n(al, bl, alen)
  0 - w_rt_bn_cmp_n(al, bl, 0 - alen)

fn w_rt_bn_modinv_odd(c) (i64) i64
  Tungsten.export!("w_rt_bn_modinv_odd")
  Tungsten.alwaysinline!
  # Each update squares the residual e = 1 - c*inv. Compute
  # e^2 independently while the corresponding inverse advances.
  inv = (3 * c) ^ 2
  e = 1 - c * inv
  inv += inv * e
  e *= e
  inv += inv * e
  e *= e
  inv += inv * e
  e *= e
  inv + inv * e

# ==============================================================================
# 4. Schoolbook (with Sparse-Zero Skip!), Karatsuba, Toom-3, & Transform Ladder
# ==============================================================================

on macos && arm64 with apple_m3_max
  # Multiply n positive-length limbs by four. Keep the four columns
  # in registers, retiring the low word after each input limb. The
  # low-half carry goes into x8, separate from the high-half chain.
  fn __asm_bn_mul4(rp, ap, bp, n) (i64 i64 i64 i64) i64
    asm <<~ASM
      ldp x12, x13, [x2]
      ldp x14, x15, [x2, #16]
      mov x4, xzr
      mov x5, xzr
      mov x6, xzr
      mov x7, xzr
    1:
      ldr x9, [x1], #8
      mul x10, x12, x9
      mul x11, x13, x9
      adds x4, x4, x10
      mul x10, x14, x9
      adcs x5, x5, x11
      mul x11, x15, x9
      adcs x6, x6, x10
      umulh x10, x12, x9
      adcs x7, x7, x11
      umulh x11, x13, x9
      adc x8, xzr, xzr
      str x4, [x0], #8
      adds x4, x5, x10
      umulh x10, x14, x9
      adcs x5, x6, x11
      umulh x11, x15, x9
      adcs x6, x7, x10
      adc x7, x8, x11
      subs x3, x3, #1
      b.ne 1b
      stp x4, x5, [x0]
      stp x6, x7, [x0, #16]
      mov x0, xzr
      ret
    ASM

fn w_rt_bigint_mul_schoolbook_into(out, a_in, na_in, b_in, nb_in) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_mul_schoolbook_into")
  na = __rt_sext32(na_in) ## i64
  nb = __rt_sext32(nb_in) ## i64
  if na <= 0 || nb <= 0
    if na + nb > 0
      raw_memset(out, 0, (na + nb) * 8)
    return 0
  a = a_in ## i64
  b = b_in ## i64
  if na < nb
    a = b_in
    b = a_in
    tmp = na ## i64
    na = nb
    nb = tmp
  __bi_mul_ordered(out, a, na, b, nb)

# The caller has established na >= nb > 0. In particular, the
# equal-width Karatsuba leaves can enter the row kernel directly.
fn __bi_mul_ordered(out, a, na, b, nb) (i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  on macos && arm64 with apple_m3_max
    if nb == 4
      return __asm_bn_mul4(out, a, b, na)
  j = 0 ## i64
  on arm64
    if nb >= 8
      j = __asm_bn_mul_blocks8(out, a, b, na, nb, 0)
      if j == nb
        return 0
      # A full block initialized the accumulator. Finish a two-word
      # tail in one pass without the general row dispatch.
      if j + 2 == nb
        lo = raw_load_u64(b, j * 8) ## i64
        hi = raw_load_u64(b, (j + 1) * 8) ## i64
        carry = __asm_bn_addmul_2s(out + j * 8, a, na ## i64, lo, hi, 0)
        raw_store_u64(out, (na + nb - 1) * 8, carry)
        return 0
  __bi_mul_tail(out, a, na, b, nb, j)

fn __bi_mul_tail(out, a, na, b, nb, start) (i64 i64 i64 i64 i64 i64) i64
  j = start ## i64
  if j == 0
    # A zero prefix only fixes the low j words. Initialize the first
    # contributing row directly instead of adding it to a cleared row.
    while j < nb && raw_load_u64(b, j * 8) == 0
      raw_store_u64(out, j * 8, 0)
      j += 1
    row = out + j * 8
    if j == nb
      raw_memset(row, 0, na * 8)
      return 0
    b0 = raw_load_u64(b, j * 8) ## i64
    if b0 == 1
      raw_memcpy(row, a, na * 8)
      raw_store_u64(row, na * 8, 0)
    else
      raw_store_u64(row, na * 8, w_rt_bn_mul_1(row, a, na, b0))
    j += 1
  high = (out + na * 8) ## i64
  while j < nb
    bj = raw_load_u64(b, j * 8) ## i64
    if bj == 0
      raw_store_u64(high, j * 8, 0)
      j += 1
      next
    dst = (out + j * 8) ## i64
    if bj == 1
      carry = w_rt_bn_add_n(dst, dst, a, na)
    else
      on arm64
        if j + 1 < nb
          next_b = raw_load_u64(b, (j + 1) * 8) ## i64
          if __rt_ult64(1, next_b) != 0
            c = __asm_bn_addmul_2s(dst, a, na, bj, next_b, 0)
            raw_store_u64(high, (j + 1) * 8, c)
            j += 2
            next
      carry = w_rt_bn_addmul_1(dst, a, na, bj)
    raw_store_u64(high, j * 8, carry)
    j += 1
  0

on arm64
  # Double the off-diagonal product and add the squares. Keep the
  # shifted-out bit in the previous word and the independent addition
  # carry in NZCV. Both can be set at the same time.
  fn __asm_bn_sqr_diagonal(out, a, n) (i64 i64 i64) i64
    asm <<~ASM
      adds x3, xzr, xzr
      tbz x2, #0, 1f
      ldr x4, [x1], #8
      ldp x5, x6, [x0]
      mul x7, x4, x4
      umulh x8, x4, x4
      lsl x9, x5, #1
      extr x10, x6, x5, #63
      mov x3, x6
      adds x9, x9, x7
      adcs x10, x10, x8
      stp x9, x10, [x0], #16
    1:
      lsr x2, x2, #1
      cbz x2, 3f
    2:
      ldp x4, x5, [x1], #16
      ldp x6, x7, [x0]
      mul x8, x4, x4
      umulh x9, x4, x4
      ldp x10, x11, [x0, #16]
      mul x12, x5, x5
      umulh x13, x5, x5
      extr x14, x6, x3, #63
      extr x15, x7, x6, #63
      extr x16, x10, x7, #63
      extr x17, x11, x10, #63
      mov x3, x11
      adcs x14, x14, x8
      adcs x15, x15, x9
      adcs x16, x16, x12
      adcs x17, x17, x13
      stp x14, x15, [x0], #32
      stp x16, x17, [x0, #-16]
      sub x2, x2, #1
      cbnz x2, 2b
    3:
      mov x0, xzr
      ret
    ASM

fn __bi_sqr_school(out, a, n) (i64 i64 i64) i64
  if n <= 0
    return 0
  if n == 1
    a0 = raw_load_u64(a, 0) ## u64
    p = (a0 ## u128) * (a0 ## u128)
    raw_store_u64(out, 0, (p ## u64) ## i64)
    raw_store_u64(out, 8, ((p >> 64) ## u64) ## i64)
    return 0
  # Off-diagonal products: sum_{0 <= i < j < n} a[i]*a[j]*B^(i+j)
  raw_store_u64(out, 0, 0)
  a0 = raw_load_u64(a, 0)
  if a0 == 0
    raw_memset(out + 8, 0, n * 8)
  else
    raw_store_u64(out, n * 8, w_rt_bn_mul_1(out + 8, a + 8, n - 1, a0))
  i = 1 ## i64
  while i < n - 1
    ai = raw_load_u64(a, i * 8) ## i64
    on arm64
      # Adjacent rows share the tail starting at i+2. Accumulate the
      # missing corner separately and seed the first carry with its high word.
      if ai != 0 && i + 2 < n
        aj = raw_load_u64(a, (i + 1) * 8) ## i64
        if aj != 0
          pos = (2 * i + 1) * 8 ## i64
          old = raw_load_u64(out, pos) ## i64
          low = old + ai * aj ## i64
          raw_store_u64(out, pos, low)
          corner = ((ai ## u64) ## u128) * ((aj ## u64) ## u128) ## u128
          high = ((corner >> 64) ## u64) ## i64
          seed = high + __rt_ult64(low, old) ## i64
          c = __asm_bn_addmul_2s(out + pos + 8, a + (i + 2) * 8, n - i - 2, ai, aj, seed)
          raw_store_u64(out, (n + i + 1) * 8, c)
          i += 2
          next
    rem = n - 1 - i
    if ai == 0
      raw_store_u64(out, (2 * i + 1 + rem) * 8, 0)
    else
      raw_store_u64(out, (2 * i + 1 + rem) * 8, w_rt_bn_addmul_1(out + (2 * i + 1) * 8, a + (i + 1) * 8, rem, ai))
    i += 1
  raw_store_u64(out, (2 * n - 1) * 8, 0)
  on arm64
    return __asm_bn_sqr_diagonal(out, a, n)
  # Double off-diagonals + add diagonal squares a[i]^2 (carry can be 0, 1, or 2 — must ADD, never OR!)
  carry = 0 ## u64
  i = 0
  while i < n
    ai = raw_load_u64(a, i * 8) ## u64
    sq = (ai ## u128) * (ai ## u128)
    o0 = raw_load_u64(out, (2 * i) * 8) ## u64
    o1 = raw_load_u64(out, (2 * i + 1) * 8) ## u64
    s0 = (sq & (0xFFFF_FFFF_FFFF_FFFF ## u128)) + ((o0 ## u128) << 1) + (carry ## u128)
    raw_store_u64(out, (2 * i) * 8, (s0 ## u64) ## i64)
    s1 = (sq >> 64) + ((o1 ## u128) << 1) + (s0 >> 64)
    raw_store_u64(out, (2 * i + 1) * 8, (s1 ## u64) ## i64)
    carry = (s1 >> 64) ## u64
    i += 1
  0

fn w_rt_bn_mul_eq4_inline(out, a, b) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_mul_eq4_inline")
  Tungsten.alwaysinline!
  w_rt_bigint_mul_schoolbook_into(out, a, 4, b, 4)

fn w_rt_bn_mul_eq6_inline(out, a, b) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_mul_eq6_inline")
  Tungsten.alwaysinline!
  w_rt_bigint_mul_schoolbook_into(out, a, 6, b, 6)

fn w_rt_bn_mul_eq8_inline(out, a, b) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_mul_eq8_inline")
  Tungsten.alwaysinline!
  w_rt_bigint_mul_schoolbook_into(out, a, 8, b, 8)

fn w_rt_bn_sqr4_inline(out, a) (i64 i64) i64
  Tungsten.export!("w_rt_bn_sqr4_inline")
  Tungsten.alwaysinline!
  __bi_sqr_school(out, a, 4)

fn w_rt_bn_sqr6_inline(out, a) (i64 i64) i64
  Tungsten.export!("w_rt_bn_sqr6_inline")
  Tungsten.alwaysinline!
  __bi_sqr_school(out, a, 6)

fn w_rt_bn_sqr8_inline(out, a) (i64 i64) i64
  Tungsten.export!("w_rt_bn_sqr8_inline")
  Tungsten.alwaysinline!
  __bi_sqr_school(out, a, 8)

fn w_rt_bn_sqr16_split(out, a) (i64 i64) i64
  Tungsten.export!("w_rt_bn_sqr16_split")
  __bi_sqr_school(out, a, 16)

# The parent split already knows the child width. Call the base
# case directly so a leaf needs no recursive Karatsuba frame.
fn __bi_mul_child(out, a, b, n, sc) (i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  on macos && arm64 with apple_m3_max
    # The recursive workspace has 64 spare words at a leaf. The
    # fixed split uses 33, including the extra carry in the middle.
    if n == 16
      return __bi_mul16(out, a, b, sc)
  if n <= 24
    return __bi_mul_ordered(out, a, n, b, n)
  __bi_mul_eq(out, a, b, n, sc, 0)

# Write the magnitude of high - low and return its sign. A zero
# difference cancels the entire middle product and needs no output.
fn __bi_mul_difference(out, x, h, hin) (i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  upper = (x + h * 8) ## i64
  on arm64
    if hin == h && (h & 1) == 0
      return __asm_bn_diff_even(out, upper, x, h)
  top = hin > h ? raw_load_u64(upper, h * 8) : 0
  sign = top != 0 ? 1 : w_rt_bn_cmp_n(upper, x, h)
  if sign == 0
    return 0
  borrow = w_rt_bn_sub_n(out, sign < 0 ? x : upper, sign < 0 ? upper : x, h)
  if hin > h
    raw_store_u64(out, h * 8, top - borrow)
  sign

# Difference-form Karatsuba on equal-length n-limb operands:
#   a = a0 + a1*B^h, b = b0 + b1*B^h
#   z0 = a0*b0, z2 = a1*b1
#   da = |a1 - a0|, db = |b1 - b0|, z1 = da*db
#   middle = z0 + z2 +/- z1 (plus when (a1-a0)*(b1-b0) < 0, minus otherwise)
fn __bi_mul_eq(out, a, b, n, sc, stride) (i64 i64 i64 i64 i64 i64) i64
  if n <= 24
    return w_rt_bigint_mul_schoolbook_into(out, a, n, b, n)
  __bi_mul_split(out, a, b, n, sc, stride)

on macos && arm64 with apple_m3_max
  # One full 8-by-8 product. The first row initializes the
  # accumulator, and there are no previous blocks to merge. After
  # the low additions ADCS materializes the carry and clears C.
  fn __asm_bn_mul8(rp, ap, bp) (i64 i64 i64) i64
    asm <<~ASM
      stp x19, x20, [sp, #-32]!
      stp x21, x22, [sp, #16]
      ldp x12, x13, [x2]
      ldp x14, x15, [x2, #16]
      ldp x16, x17, [x2, #32]
      ldp x19, x20, [x2, #48]
      ldr x21, [x1], #8
      mov x3, #8
      mul x4, x12, x21
      mul x5, x13, x21
      mul x6, x14, x21
      mul x7, x15, x21
      mul x8, x16, x21
      mul x9, x17, x21
      mul x10, x19, x21
      mul x11, x20, x21
      adds x22, xzr, xzr
      b 3f
    2:
      ldr x21, [x1], #8
      mul x2, x12, x21
      adds x4, x4, x2
      mul x2, x13, x21
      adcs x5, x5, x2
      mul x2, x14, x21
      adcs x6, x6, x2
      mul x2, x15, x21
      adcs x7, x7, x2
      mul x2, x16, x21
      adcs x8, x8, x2
      mul x2, x17, x21
      adcs x9, x9, x2
      mul x2, x19, x21
      adcs x10, x10, x2
      mul x2, x20, x21
      adcs x11, x11, x2
      adcs x22, xzr, xzr
    3:
      str x4, [x0], #8
      umulh x2, x12, x21
      adcs x4, x5, x2
      umulh x2, x13, x21
      adcs x5, x6, x2
      umulh x2, x14, x21
      adcs x6, x7, x2
      umulh x2, x15, x21
      adcs x7, x8, x2
      umulh x2, x16, x21
      adcs x8, x9, x2
      umulh x2, x17, x21
      adcs x9, x10, x2
      umulh x2, x19, x21
      adcs x10, x11, x2
      umulh x2, x20, x21
      adc x11, x22, x2
      subs x3, x3, #1
      b.ne 2b
      stp x4, x5, [x0, #0]
      stp x6, x7, [x0, #16]
      stp x8, x9, [x0, #32]
      stp x10, x11, [x0, #48]
      ldp x21, x22, [sp, #16]
      ldp x19, x20, [sp], #32
      mov x0, xzr
      ret
    ASM

  # Exact eight-limb halves need neither odd-size handling nor
  # recursive dispatch. Reuse the general split's carry and sign logic.
  fn __bi_mul16(out, a, b, sc) (i64 i64 i64 i64) i64
    Tungsten.alwaysinline!
    da = sc + 128
    db = da + 64
    sign = __asm_bn_diff_even(da, a + 64, a, 8)
    if sign != 0
      sign *= __asm_bn_diff_even(db, b + 64, b, 8)
    __asm_bn_mul8(out, a, b)
    __asm_bn_mul8(out + 128, a + 64, b + 64)
    if sign != 0
      __asm_bn_mul8(sc, da, db)
    __bi_mul_join(out, sc, da, sign, 8, 8)

# Tune a small outermost balanced product. At most 13 limbs per
# half means three schoolbook children and 4*13+2 words of scratch.
fn w_rt_bigint_mul_split_small(out, a, b, n) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_mul_split_small")
  if n < 8 || n > 25
    return w_rt_bigint_mul_dispatch(out, a, n, b, n)
  on macos && arm64 with apple_m3_max
    # Only the paired tail (two words beyond a group of four)
    # benefits from fixing the scratch alignment on this CPU.
    buf = stack_alloc(560) ## i64
    if n == 16
      return __bi_mul16(out, a, b, buf)
    half = ((n + 1) >> 1) ## i64
    if (half & 3) == 2
      buf = (buf + 127) & -128
    return __bi_mul_split(out, a, b, n, buf, 0)
  __bi_mul_split(out, a, b, n, stack_alloc(432), 0)

fn __bi_mul_split(out, a, b, n, sc, stride) (i64 i64 i64 i64 i64 i64) i64
  h = n >> 1
  hin = n - h
  # z0 in out[0..2h), z2 in out[2h..2n)
  # Both differences die when the three products join. Reuse their
  # space for mid, leaving the product beside them.
  z1 = sc
  da = z1 + (2 * hin) * 8
  db = da + hin * 8
  mid = da
  child_sc = mid + (2 * hin + 2) * 8

  sign = __bi_mul_difference(da, a, h, hin)
  if sign != 0
    sign *= __bi_mul_difference(db, b, h, hin)
  if stride == 0 || sign == 0
    __bi_mul_child(out, a, b, h, child_sc)
    __bi_mul_child(out + (2 * h) * 8, a + h * 8, b + h * 8, hin, child_sc)
    if sign != 0
      __bi_mul_child(z1, da, db, hin, child_sc)
  else
    __bi_kara_products(out, a, b, h, hin, da, db, z1, child_sc, stride)

  __bi_mul_join(out, z1, mid, sign, h, hin)

fn __bi_mul_join(out, z1, mid, sign, h, hin) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  n = h + hin
  # mid = z0 + z2 (z0 has 2*h limbs, z2 has 2*hin limbs, 2*h <= 2*hin)
  c_sum = w_rt_bn_add_n(mid, out, out + (2 * h) * 8, 2 * h)
  mlen = 2 * hin
  if hin > h
    k = 2 * h
    while k < mlen
      v = raw_load_u64(out + (2 * h) * 8, k * 8) + c_sum
      raw_store_u64(mid, k * 8, v)
      c_sum = __rt_ult64(v, c_sum)
      k += 1
  # The cross term a0*b1 + a1*b0 is nonnegative and less than
  # 2*B^(2*hin). Its extra word is exactly the adjusted carry.
  if sign < 0
    c_sum += w_rt_bn_add_n(mid, mid, z1, mlen)
  elsif sign > 0
    c_sum -= w_rt_bn_sub_n(mid, mid, z1, mlen)
  raw_store_u64(mid, mlen * 8, c_sum)
  w_rt_bn_addto(out + h * 8, 2 * n - h, mid, mlen + 1)
  0

fn __bi_sqr_eq(out, a, n, sc, stride) (i64 i64 i64 i64 i64) i64
  if n < 48
    return __bi_sqr_school(out, a, n)
  h = n >> 1
  hin = n - h
  # Share the product layout. The difference dies before mid is written.
  z1 = sc
  da = z1 + (2 * hin) * 8
  mid = da
  child_sc = mid + (2 * hin + 2) * 8

  if hin == h
    if w_rt_bn_cmp_n(a + h * 8, a, h) < 0
      w_rt_bn_sub_n(da, a, a + h * 8, h)
    else
      w_rt_bn_sub_n(da, a + h * 8, a, h)
  else
    top_a = raw_load_u64(a + h * 8, h * 8)
    if top_a == 0 && w_rt_bn_cmp_n(a + h * 8, a, h) < 0
      w_rt_bn_sub_n(da, a, a + h * 8, h)
      raw_store_u64(da, h * 8, 0)
    else
      bw = w_rt_bn_sub_n(da, a + h * 8, a, h)
      raw_store_u64(da, h * 8, top_a - bw)

  if stride == 0
    __bi_sqr_eq(out, a, h, child_sc, 0)
    __bi_sqr_eq(out + (2 * h) * 8, a + h * 8, hin, child_sc, 0)
    __bi_sqr_eq(z1, da, hin, child_sc, 0)
  else
    __bi_kara_products(out, a, 0, h, hin, da, 0, z1, child_sc, stride)
  c_sum = w_rt_bn_add_n(mid, out, out + (2 * h) * 8, 2 * h)
  mlen = 2 * hin
  if hin > h
    k = 2 * h
    while k < mlen
      v = raw_load_u64(out + (2 * h) * 8, k * 8) + c_sum
      raw_store_u64(mid, k * 8, v)
      c_sum = __rt_ult64(v, c_sum)
      k += 1
  raw_store_u64(mid, mlen * 8, c_sum)
  raw_store_u64(mid, (mlen + 1) * 8, 0)
  bw_z1 = w_rt_bn_sub_n(mid, mid, z1, mlen)
  if bw_z1 != 0
    raw_store_u64(mid, mlen * 8, raw_load_u64(mid, mlen * 8) - bw_z1)
  w_rt_bn_addto(out + h * 8, 2 * n - h, mid, mlen + 2)
  0

fn __bi_kara_scratch_need(n_in) (i64) i64
  total = 0
  n = n_in
  while n > 24
    hin = n - (n >> 1)
    total = total + 4 * hin + 4
    n = hin
  total + 64

# A nonzero stride reserves three independent child workspaces.
# Only the outermost split can submit jobs. All recursive calls use
# the serial ladder, including the stack-backed small products.
fn __bi_kara_stride(n, threshold) (i64 i64) i64
  Tungsten.alwaysinline!
  on macos && arm64
    if n >= threshold
      return __bi_kara_scratch_need(n - (n >> 1))
  0

fn __bi_kara_job(arg) (i64) i64
  Tungsten.export!("__w_bi_kara_job", "void(ptr)")
  out = raw_load_u64(arg, 0)
  a = raw_load_u64(arg, 8)
  b = raw_load_u64(arg, 16)
  n = raw_load_u64(arg, 24)
  sc = raw_load_u64(arg, 32)
  if b == 0
    return __bi_sqr_eq(out, a, n, sc, 0)
  __bi_mul_eq(out, a, b, n, sc, 0)

fn __bi_kara_job_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %job = ptrtoint ptr @__w_bi_kara_job to i64
      ret i64 %job
  IR

fn __bi_kara_set_job(job, out, a, b, n, sc) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  raw_store_u64(job, 0, out)
  raw_store_u64(job, 8, a)
  raw_store_u64(job, 16, b)
  raw_store_u64(job, 24, n)
  raw_store_u64(job, 32, sc)
  job

fn __bi_kara_products(out, a, b, h, hin, da, db, z1, sc, stride) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  # Three pointers followed by three 40-byte jobs. The pool joins
  # before recombination reads either half of out or the middle term.
  args = stack_alloc(144)
  upper_b = b == 0 ? 0 : b + h * 8
  low = __bi_kara_set_job(args + 24, out, a, b, h, sc)
  high = __bi_kara_set_job(args + 64, out + h * 16, a + h * 8, upper_b, hin, sc + stride * 8)
  middle = __bi_kara_set_job(args + 104, z1, da, db, hin, sc + stride * 16)
  raw_store_u64(args, 0, low)
  raw_store_u64(args, 8, high)
  raw_store_u64(args, 16, middle)
  w_rt_bn_pool_run_tasks(__bi_kara_job_addr(0), args, 3, 0)

fn w_rt_bigint_sqr_dispatch(out, a, na_in) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_sqr_dispatch")
  na = __rt_sext32(na_in)
  if na <= 0
    return 0
  if na < 48
    return __bi_sqr_school(out, a, na)
  if na <= 64
    # One split, no recursive workspace. 5*32+2 words at most.
    return __bi_sqr_eq(out, a, na, stack_alloc(1296), 0)
  if na >= 2048
    top = __rt_sext32(ccall_nobox("w_rt_bn_top_choice", na, na, 1) ## i64)
    if top == 1  # BN_TOP_SSA
      ccall_nobox("w_rt_bn_ssa_mul", out, a, na, 0, 0)
      return 0
    if top == 2  # BN_TOP_NTT
      need_ntt = 2 * na + 4
      ws = w_rt_bn_ws_get(need_ntt)
      owned = 0
      if ws == 0
        ws = raw_calloc(need_ntt, 8)
        owned = 1
      else
        raw_memset(ws, 0, need_ntt * 8)
      ccall_nobox("w_rt_bn_ntt_sqr", ws, a, na)
      raw_memcpy(out, ws, (2 * na) * 8)
      if owned != 0
        raw_free(ws)
      return 0
  # Squares are cheaper and need more work to amortize the join.
  stride = __bi_kara_stride(na, 640)
  need = __bi_kara_scratch_need(na) + 2 * stride
  sc = w_rt_bn_ws_get(need)
  owned = 0
  if sc == 0
    sc = raw_malloc(need * 8)
    owned = 1
  __bi_sqr_eq(out, a, na, sc, stride)
  if owned != 0
    raw_free(sc)
  0

fn __bi_rect_ws_get(limbs, owned_out) (i64 i64) i64
  pool = __bi_pool()
  depth = raw_load_i64(pool, 1824)
  if depth >= 32
    raw_store_u32(owned_out, 0, 1)
    return raw_malloc(limbs * 8)
  raw_store_u32(owned_out, 0, 0)
  ws = raw_load_u64(pool, 1312 + depth * 8)
  cap = raw_load_u64(pool, 1568 + depth * 8)
  if __rt_ult64(cap, limbs) != 0
    if ws != 0
      raw_free(ws)
    ncap = limbs + __rt_lshr64(limbs, 1) + 16
    ws = raw_malloc(ncap * 8)
    raw_store_u64(pool, 1312 + depth * 8, ws)
    raw_store_u64(pool, 1568 + depth * 8, ws != 0 ? ncap : 0)
  ws

# The caller found a zero low word and both inputs exceed 24 words.
# Peel the shift only if the remaining multiplier fits in one leaf.
fn __bi_mul_shifted(out, a, na, b, nb) (i64 i64 i64 i64 i64) i64
  if raw_load_u64(b, (nb - 25) * 8) != 0
    return 0
  zeros = 1 ## i64
  while zeros < nb && raw_load_u64(b, zeros * 8) == 0
    zeros += 1
  if nb - zeros > 24
    return 0
  if zeros == nb
    raw_memset(out, 0, (na + nb) * 8)
  else
    raw_memset(out, 0, zeros * 8)
    __bi_mul_ordered(out + zeros * 8, a, na, b + zeros * 8, nb - zeros)
  1

fn w_rt_bigint_mul_dispatch(out, a, na_in, b, nb_in) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_mul_dispatch")
  na = __rt_sext32(na_in)
  nb = __rt_sext32(nb_in)
  lo = na < nb ? na : nb
  hi = na < nb ? nb : na
  if lo <= 24
    return w_rt_bigint_mul_schoolbook_into(out, a, na, b, nb)

  if raw_load_u64(b, 0) == 0 && __bi_mul_shifted(out, a, na, b, nb) != 0
    return 0
  if raw_load_u64(a, 0) == 0 && __bi_mul_shifted(out, b, nb, a, na) != 0
    return 0

  if na == nb && na <= 64
    sc_stk = stack_alloc(3200)
    return __bi_mul_eq(out, a, b, na, sc_stk, 0)

  if hi > 2 * lo
    big = na >= nb ? a : b
    sml = na >= nb ? b : a
    owned_box = stack_alloc(8)
    prod = __bi_rect_ws_get(2 * lo, owned_box)
    if prod == 0
      return w_rt_bigint_mul_schoolbook_into(out, a, na, b, nb)
    pool = __bi_pool()
    pending = 0
    off = 0
    while off < hi
      clen = (hi - off) < lo ? (hi - off) : lo
      nested = (clen > 24 && lo > 2 * clen) ? 1 : 0
      if nested != 0
        raw_store_u64(pool, 1824, raw_load_i64(pool, 1824) + 1)
      w_rt_bigint_mul_dispatch(prod, big + off * 8, clen, sml, lo)
      if nested != 0
        raw_store_u64(pool, 1824, raw_load_i64(pool, 1824) - 1)
      if off == 0
        raw_memcpy(out, prod, (clen + lo) * 8)
      else
        carry = w_rt_bn_add_n(out + off * 8, out + off * 8, prod, lo)
        raw_memcpy(out + (off + lo) * 8, prod + lo * 8, clen * 8)
        inc = carry + pending
        i = 0
        while inc != 0 && i < clen
          old = raw_load_u64(out, (off + lo + i) * 8)
          nv = old + inc
          raw_store_u64(out, (off + lo + i) * 8, nv)
          inc = __rt_ult64(nv, old)
          i += 1
        pending = inc
      off = off + lo
    if raw_load_i32(owned_box, 0) != 0
      raw_free(prod)
    return 0

  if hi >= 2048
    top = __rt_sext32(ccall_nobox("w_rt_bn_top_choice", na, nb, 0) ## i64)
    if top == 1  # BN_TOP_SSA
      ccall_nobox("w_rt_bn_ssa_mul", out, a, na, b, nb)
      return 0
    if top == 2  # BN_TOP_NTT
      tot_ntt = 2 * hi + 2 * hi + 4
      ws = w_rt_bn_ws_get(tot_ntt)
      owned = 0
      if ws == 0
        ws = raw_calloc(tot_ntt, 8)
        owned = 1
      else
        raw_memset(ws, 0, tot_ntt * 8)
      pa = ws
      pb = pa + hi * 8
      prod = pb + hi * 8
      raw_memcpy(pa, a, na * 8)
      raw_memcpy(pb, b, nb * 8)
      ccall_nobox("w_rt_bn_ntt_mul", prod, pa, pb, hi)
      raw_memcpy(out, prod, (na + nb) * 8)
      if owned != 0
        raw_free(ws)
      return 0

  stride = __bi_kara_stride(hi, 512)
  need = __bi_kara_scratch_need(hi) + 2 * stride
  if na == hi && nb == hi
    sc = w_rt_bn_ws_get(need)
    owned = 0
    if sc == 0
      sc = raw_malloc(need * 8)
      owned = 1
    __bi_mul_eq(out, a, b, hi, sc, stride)
    if owned != 0
      raw_free(sc)
    return 0

  tot = 4 * hi + need
  arena = w_rt_bn_ws_get(tot)
  owned = 0
  if arena == 0
    arena = raw_malloc(tot * 8)
    owned = 1
  pa = arena
  pb = pa + hi * 8
  prod = pb + hi * 8
  sc = prod + (2 * hi) * 8
  raw_memcpy(pa, a, na * 8)
  if na < hi
    raw_memset(pa + na * 8, 0, (hi - na) * 8)
  raw_memcpy(pb, b, nb * 8)
  if nb < hi
    raw_memset(pb + nb * 8, 0, (hi - nb) * 8)
  __bi_mul_eq(prod, pa, pb, hi, sc, stride)
  raw_memcpy(out, prod, (na + nb) * 8)
  if owned != 0
    raw_free(arena)
  0

# ---- Toom/SSA Task Pool Helpers ----

fn w_rt_bn_pool_env_int(name_cstr, fallback) (i64 i64) i64
  Tungsten.export!("w_rt_bn_pool_env_int")
  e = getenv(name_cstr) ## i64
  if e == 0 || raw_load_u8(e, 0) == 0
    return fallback
  __nt_parse_dec_cstr(e)

fn __bi_call_void_task(fn_ptr, arg) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f = inttoptr i64 %fn_ptr to ptr
      %a = inttoptr i64 %arg to ptr
      call void %f(ptr %a)
      ret i64 0
  IR

# Each range owns its scratch and writes a disjoint part of the
# transform. dispatch_apply_f joins before the next stage reuses it.
on macos
  fn __bi_apply_task(ctx, index) (i64 i64) i64
    Tungsten.export!("__w_bi_apply_task", "void(ptr,i64)")
    args = raw_load_u64(ctx, 8)
    __bi_call_void_task(raw_load_u64(ctx, 0), raw_load_u64(args, index * 8))

  fn __bi_apply_tasks(fn_ptr, args_ptr, count) (i64 i64 i64) i64
    ll <<~IR
      entry:
        %tasks = alloca [2 x i64], align 8
        %args = getelementptr i64, ptr %tasks, i64 1
        store i64 %fn_ptr, ptr %tasks, align 8
        store i64 %args_ptr, ptr %args, align 8
        call void @dispatch_apply_f(i64 %count, ptr null, ptr %tasks, ptr @__w_bi_apply_task)
        ret i64 0
    IR

on !macos
  fn __bi_apply_tasks(fn_ptr, args_ptr, count) (i64 i64 i64) i64
    i = 0
    while i < count
      __bi_call_void_task(fn_ptr, raw_load_u64(args_ptr, i * 8))
      i += 1
    0

fn w_rt_bn_pool_run_tasks(fn_ptr, args_ptr, count_in, spin_budget) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_pool_run_tasks")
  cnt = __rt_sext32(count_in)
  if cnt <= 0
    return 0
  if cnt == 1
    return __bi_call_void_task(fn_ptr, raw_load_u64(args_ptr, 0))
  __bi_apply_tasks(fn_ptr, args_ptr, cnt)

fn w_rt_bn_toom_product_set_init(set, capacity_in, thread_limit_in) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_toom_product_set_init")
  raw_memset(set, 0, 352)
  cap = __rt_sext32(capacity_in)
  raw_store_u32(set, 4, 2)
  raw_store_u32(set, 16, cap)
  raw_store_u32(set, 20, 1)
  mem = __bi_toom_mem_get(cap)
  raw_store_u64(set, 48, mem)
  raw_store_u32(set, 0, mem != 0 ? 1 : 0)
  0

fn w_rt_bn_toom_product_set_add(set, out, a, na, b, nb) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_toom_product_set_add")
  i = raw_load_i32(set, 12)
  raw_store_u32(set, 12, i + 1)
  raw_store_u64(set, 64 + i * 8, out)
  raw_store_u64(set, 152 + i * 8, a)
  raw_store_u64(set, 240 + i * 8, b)
  lens = raw_load_u64(set, 48)
  raw_store_u32(lens, (2 * i) * 4, na)
  raw_store_u32(lens, (2 * i + 1) * 4, nb)
  0

fn w_rt_bn_toom_point_set_run(set) (i64) i64
  Tungsten.export!("w_rt_bn_toom_point_set_run")
  cnt = raw_load_i32(set, 12)
  lens = raw_load_u64(set, 48)
  i = 0
  while i < cnt
    w_rt_bigint_mul_dispatch(raw_load_u64(set, 64 + i * 8), raw_load_u64(set, 152 + i * 8), raw_load_i32(lens, (2 * i) * 4), raw_load_u64(set, 240 + i * 8), raw_load_i32(lens, (2 * i + 1) * 4))
    i += 1
  0

# ==============================================================================
# 5. Core Source Kernel Seams (core/numeric/big_int/*.w)
# ==============================================================================

fn __bi_copy_tail(dst, src, n) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  if n <= 0
    return 0
  if n < 4
    i = 0
    while i + 2 <= n
      lo = raw_load_u64(src, i * 8)
      hi = raw_load_u64(src, (i + 1) * 8)
      raw_store_u64(dst, i * 8, lo)
      raw_store_u64(dst, (i + 1) * 8, hi)
      i += 2
    if i < n
      raw_store_u64(dst, i * 8, raw_load_u64(src, i * 8))
    return 0
  raw_memcpy(dst, src, n * 8)
  0

fn w_bigint_alloc_hot(cap) (i64) i64
  Tungsten.export!("w_bigint_alloc_hot")
  Tungsten.alwaysinline!
  c = cap < 1 ? 1 : cap
  __bi_box(w_rt_bigint_alloc_raw_hot(c))

# Fixed power-of-two classes need neither rounding nor a spare-word
# check. Finish the tagged hit here so it can return without crossing
# the cold allocation path.
fn __bi_boxed_exact_wide(cap) (i64) i64
  Tungsten.alwaysinline!
  tls = __bi_tls_slot(0)
  hw = raw_load_u64(tls, 16)
  if hw != 0 && raw_load_u32(tls, 28) == cap
    raw_store_u64(tls, 16, 0)
    return __bi_box(hw)
  __bi_box(__bi_alloc_from_pool(tls, cap))

fn w_bigint_alloc_hot4_raw() i64
  Tungsten.export!("w_bigint_alloc_hot4_raw")
  Tungsten.alwaysinline!
  __bi_boxed_exact_wide(4)

fn w_bigint_alloc_hot8_raw() i64
  Tungsten.export!("w_bigint_alloc_hot8_raw")
  Tungsten.alwaysinline!
  __bi_boxed_exact_wide(8)

fn w_bigint_alloc_hot16_raw() i64
  Tungsten.export!("w_bigint_alloc_hot16_raw")
  Tungsten.alwaysinline!
  __bi_boxed_exact_wide(16)

fn w_bigint_alloc_hot32_raw() i64
  Tungsten.export!("w_bigint_alloc_hot32_raw")
  Tungsten.alwaysinline!
  __bi_box(w_rt_bigint_alloc_raw_hot(32))

fn w_bigint_alloc_hot32_exact_raw() i64
  Tungsten.export!("w_bigint_alloc_hot32_exact_raw")
  Tungsten.alwaysinline!
  __bi_boxed_exact_wide(32)

fn w_bigint_alloc_hot64_raw() i64
  Tungsten.export!("w_bigint_alloc_hot64_raw")
  Tungsten.alwaysinline!
  __bi_box(w_rt_bigint_alloc_raw_hot_exact(64))

fn w_bigint_alloc_hot128_raw() i64
  Tungsten.export!("w_bigint_alloc_hot128_raw")
  Tungsten.alwaysinline!
  __bi_box(w_rt_bigint_alloc_raw_hot_exact(128))

fn w_bigint_alloc_boxed(cap_wv) (i64) i64
  Tungsten.export!("w_bigint_alloc_boxed")
  c = w_to_i64(cap_wv)
  __bi_box(w_rt_bigint_alloc_raw(c < 1 ? 1 : c))

fn w_bigint_copy_tail_raw(res_limbs, src_limbs, start, length) (i64 i64 i64 i64) i64
  Tungsten.export!("w_bigint_copy_tail_raw")
  Tungsten.alwaysinline!
  __bi_copy_tail(res_limbs + start * 8, src_limbs + start * 8, length - start)

fn __bi_add1_n_finish_raw(v, n, carry) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  if carry != 0
    if n >= raw_load_u32(r, 8)
      grown = w_rt_bigint_alloc_raw(n + 1)
      raw_store_u64(grown + 16, 0, raw_load_u64(r + 16, 0))
      if n > 1
        raw_memset(grown + 24, 0, (n - 1) * 8)
      w_rt_bigint_release(r)
      r = grown
    raw_store_u64(r + 16, n * 8, 1)
    raw_store_u32(r, 4, n + 1)
    return __bi_box(r)
  raw_store_u32(r, 4, n)
  __bi_box(r)

fn w_bigint_add1_wide_finish_raw(v, length, carry) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_add1_wide_finish_raw")
  Tungsten.alwaysinline!
  __bi_add1_n_finish_raw(v, length, carry)

fn w_bigint_add1_1_finish_raw(sum, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add1_1_finish_raw")
  Tungsten.alwaysinline!
  if carry != 0
    r = w_rt_bigint_alloc_raw_hot_exact(2)
    raw_store_u64(r + 16, 0, sum)
    raw_store_u64(r + 16, 8, 1)
    raw_store_u32(r, 4, 2)
    return __bi_box(r)
  if __rt_ule64(sum, 0x7FFF_FFFF_FFFF) != 0
    return __rt_box_int(sum)
  r = w_rt_bigint_alloc_raw_hot_sub1_exact_one()
  raw_store_u64(r + 16, 0, sum)
  raw_store_u32(r, 4, 1)
  __bi_box(r)

fn w_bigint_add1_2_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add1_2_finish_raw")
  Tungsten.alwaysinline!
  __bi_add1_n_finish_raw(v, 2, carry)

fn w_bigint_add1_3_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add1_3_finish_raw")
  Tungsten.alwaysinline!
  __bi_add1_n_finish_raw(v, 3, carry)

fn w_bigint_add1_4_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add1_4_finish_raw")
  Tungsten.alwaysinline!
  __bi_add1_n_finish_raw(v, 4, carry)

fn w_bigint_add1_5_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add1_5_finish_raw")
  Tungsten.alwaysinline!
  __bi_add1_n_finish_raw(v, 5, carry)

fn w_bigint_add1_6_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add1_6_finish_raw")
  Tungsten.alwaysinline!
  __bi_add1_n_finish_raw(v, 6, carry)

fn w_bigint_add1_7_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add1_7_finish_raw")
  Tungsten.alwaysinline!
  __bi_add1_n_finish_raw(v, 7, carry)

fn w_bigint_add1_8_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add1_8_finish_raw")
  Tungsten.alwaysinline!
  __bi_add1_n_finish_raw(v, 8, carry)

fn w_bigint_mul1_1_finish_raw(low, high) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_1_finish_raw")
  Tungsten.alwaysinline!
  if high == 0
    return w_rt_bigint_finish_one_limb(low, 0)
  r = w_rt_bigint_alloc_raw_hot_exact(2)
  raw_store_u64(r + 16, 0, low)
  raw_store_u64(r + 16, 8, high)
  raw_store_u32(r, 4, 2)
  __bi_box(r)

fn __bi_set_size_finish(v, size) (i64 i64) i64
  Tungsten.alwaysinline!
  raw_store_u32(__bi_ptr(v), 4, size)
  v

fn w_bigint_sqr2_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_sqr2_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_sqr3_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_sqr3_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_sqr4_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_sqr4_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_sqr5_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_sqr5_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_sqr6_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_sqr6_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_sqr7_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_sqr7_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_sqr8_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_sqr8_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_sqr16_kernel_raw(rp, ap) (i64 i64) i64
  Tungsten.export!("w_bigint_sqr16_kernel_raw")
  Tungsten.alwaysinline!
  __bi_sqr_school(rp, ap, 16)

fn w_bigint_sqr16_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_sqr16_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u32(r, 4, 32 - (raw_load_u64(r + 16, 31 * 8) == 0 ? 1 : 0))
  v

fn w_bigint_mul2_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_mul2_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_mul3_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_mul3_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_mul4_first_row_raw(rp, bp, ap) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul4_first_row_raw")
  Tungsten.alwaysinline!
  w_rt_bn_mul_1(rp, bp, 4, raw_load_u64(ap, 0))

fn w_bigint_mul4_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_mul4_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_mul5_first_row_raw(rp, bp, ap) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul5_first_row_raw")
  Tungsten.alwaysinline!
  raw_store_u64(rp, 5 * 8, w_rt_bn_mul_1(rp, bp, 5, raw_load_u64(ap, 0)))
  0

fn w_bigint_mul5_add_row_raw(rp, bp, ap, row) (i64 i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul5_add_row_raw")
  Tungsten.alwaysinline!
  raw_store_u64(rp, (row + 5) * 8, w_rt_bn_addmul_1(rp + row * 8, bp, 5, raw_load_u64(ap, row * 8)))
  0

fn w_bigint_mul5_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_mul5_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u32(r, 4, 10 - (raw_load_u64(r + 16, 9 * 8) == 0 ? 1 : 0))
  v

fn w_bigint_mul6_first_row_raw(rp, bp, ap) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul6_first_row_raw")
  Tungsten.alwaysinline!
  raw_store_u64(rp, 6 * 8, w_rt_bn_mul_1(rp, bp, 6, raw_load_u64(ap, 0)))
  0

fn w_bigint_mul6_add_row_raw(rp, bp, ap, row) (i64 i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul6_add_row_raw")
  Tungsten.alwaysinline!
  raw_store_u64(rp, (row + 6) * 8, w_rt_bn_addmul_1(rp + row * 8, bp, 6, raw_load_u64(ap, row * 8)))
  0

fn w_bigint_mul6_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_mul6_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u32(r, 4, 12 - (raw_load_u64(r + 16, 11 * 8) == 0 ? 1 : 0))
  v

fn w_bigint_mul7_first_row_raw(rp, bp, ap) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul7_first_row_raw")
  Tungsten.alwaysinline!
  raw_store_u64(rp, 7 * 8, w_rt_bn_mul_1(rp, bp, 7, raw_load_u64(ap, 0)))
  0

fn w_bigint_mul7_add_row_raw(rp, bp, ap, row) (i64 i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul7_add_row_raw")
  Tungsten.alwaysinline!
  raw_store_u64(rp, (row + 7) * 8, w_rt_bn_addmul_1(rp + row * 8, bp, 7, raw_load_u64(ap, row * 8)))
  0

fn w_bigint_mul7_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_mul7_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u32(r, 4, 14 - (raw_load_u64(r + 16, 13 * 8) == 0 ? 1 : 0))
  v

fn w_bigint_mul8_first_row_raw(rp, bp, ap) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul8_first_row_raw")
  Tungsten.alwaysinline!
  raw_store_u64(rp, 8 * 8, w_rt_bn_mul_1(rp, bp, 8, raw_load_u64(ap, 0)))
  0

fn w_bigint_mul8_add_row_raw(rp, bp, ap, row) (i64 i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul8_add_row_raw")
  Tungsten.alwaysinline!
  raw_store_u64(rp, (row + 8) * 8, w_rt_bn_addmul_1(rp + row * 8, bp, 8, raw_load_u64(ap, row * 8)))
  0

fn w_bigint_mul8_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_mul8_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u32(r, 4, 16 - (raw_load_u64(r + 16, 15 * 8) == 0 ? 1 : 0))
  v

fn w_bigint_mul12_kernel_raw(rp, bp, ap) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul12_kernel_raw")
  Tungsten.alwaysinline!
  w_rt_bigint_mul_schoolbook_into(rp, ap, 12, bp, 12)

fn w_bigint_mul12_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_mul12_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u32(r, 4, 24 - (raw_load_u64(r + 16, 23 * 8) == 0 ? 1 : 0))
  v

fn w_bigint_mul15_kernel_raw(rp, bp, ap) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul15_kernel_raw")
  Tungsten.alwaysinline!
  w_rt_bigint_mul_schoolbook_into(rp, ap, 15, bp, 15)

fn w_bigint_mul15_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_mul15_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u32(r, 4, 30 - (raw_load_u64(r + 16, 29 * 8) == 0 ? 1 : 0))
  v

fn w_bigint_mul16_kernel_raw(rp, bp, ap) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul16_kernel_raw")
  Tungsten.alwaysinline!
  w_rt_bigint_mul_schoolbook_into(rp, ap, 16, bp, 16)

fn w_bigint_mul16_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_mul16_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u32(r, 4, 32 - (raw_load_u64(r + 16, 31 * 8) == 0 ? 1 : 0))
  v

fn w_bigint_mul17_kernel_raw(rp, bp, ap) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul17_kernel_raw")
  Tungsten.alwaysinline!
  w_rt_bigint_mul_schoolbook_into(rp, ap, 17, bp, 17)

fn w_bigint_mul17_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_mul17_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u32(r, 4, 34 - (raw_load_u64(r + 16, 33 * 8) == 0 ? 1 : 0))
  v

fn w_bigint_mul21_kernel_raw(rp, bp, ap) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul21_kernel_raw")
  Tungsten.alwaysinline!
  w_rt_bigint_mul_schoolbook_into(rp, ap, 21, bp, 21)

fn w_bigint_mul21_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_mul21_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u32(r, 4, 42 - (raw_load_u64(r + 16, 41 * 8) == 0 ? 1 : 0))
  v

fn w_bigint_mul24_kernel_raw(rp, bp, ap) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul24_kernel_raw")
  Tungsten.alwaysinline!
  w_rt_bigint_mul_schoolbook_into(rp, ap, 24, bp, 24)

fn w_bigint_mul24_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_mul24_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u32(r, 4, 48 - (raw_load_u64(r + 16, 47 * 8) == 0 ? 1 : 0))
  v

fn w_bigint_mul1_2_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_2_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_mul1_3_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_3_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_mul1_4_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_4_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_mul1_5_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_5_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_mul1_6_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_6_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_mul1_7_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_7_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

fn w_bigint_mul1_8_finish_raw(v, size) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_8_finish_raw")
  Tungsten.alwaysinline!
  __bi_set_size_finish(v, size)

# The positive word arm has already checked both signs and widths.
# Consume that proof once for all wide products, including odd widths.
# A nonzero one-word multiplier can grow the result by at most one limb.
fn w_bigint_mul1_wide_raw(a, b, n) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul1_wide_raw")
  ap = __bi_ptr(a)
  bp = __bi_ptr(b)
  src = ap
  scalar = bp
  if raw_load_u32(ap, 4) == 1
    src = bp
    scalar = ap
  word = raw_load_u64(scalar, 16)
  r = __bi_alloc_hot_wide(__bi_tls_slot(0), n + 1)
  carry = w_rt_bn_mul_1(r + 16, src + 16, n, word)
  raw_store_u64(r + 16, n * 8, carry)
  raw_store_u32(r, 4, n + (carry != 0 ? 1 : 0))
  __bi_box(r)

fn w_bigint_mul1_16_kernel_raw(rp, ap, word) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul1_16_kernel_raw")
  Tungsten.alwaysinline!
  w_rt_bn_mul_1(rp, ap, 16, word)

fn w_bigint_mul1_16_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_16_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u64(r + 16, 16 * 8, carry)
  raw_store_u32(r, 4, 16 + (carry != 0 ? 1 : 0))
  v

fn w_bigint_mul1_24_kernel_raw(rp, ap, word) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul1_24_kernel_raw")
  Tungsten.alwaysinline!
  w_rt_bn_mul_1(rp, ap, 24, word)

fn w_bigint_mul1_24_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_24_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u64(r + 16, 24 * 8, carry)
  raw_store_u32(r, 4, 24 + (carry != 0 ? 1 : 0))
  v

fn w_bigint_mul1_32_kernel_raw(rp, ap, word) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul1_32_kernel_raw")
  Tungsten.alwaysinline!
  w_rt_bn_mul_1(rp, ap, 32, word)

fn w_bigint_mul1_32_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_32_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u64(r + 16, 32 * 8, carry)
  raw_store_u32(r, 4, 32 + (carry != 0 ? 1 : 0))
  v

fn w_bigint_mul1_40_kernel_raw(rp, ap, word) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul1_40_kernel_raw")
  Tungsten.alwaysinline!
  w_rt_bn_mul_1(rp, ap, 40, word)

fn w_bigint_mul1_40_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_40_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u64(r + 16, 40 * 8, carry)
  raw_store_u32(r, 4, 40 + (carry != 0 ? 1 : 0))
  v

fn w_bigint_mul1_48_kernel_raw(rp, ap, word) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul1_48_kernel_raw")
  Tungsten.alwaysinline!
  w_rt_bn_mul_1(rp, ap, 48, word)

fn w_bigint_mul1_48_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_48_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u64(r + 16, 48 * 8, carry)
  raw_store_u32(r, 4, 48 + (carry != 0 ? 1 : 0))
  v

fn w_bigint_mul1_64_kernel_raw(rp, ap, word) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul1_64_kernel_raw")
  Tungsten.alwaysinline!
  w_rt_bn_mul_1(rp, ap, 64, word)

fn w_bigint_mul1_64_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_mul1_64_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u64(r + 16, 64 * 8, carry)
  raw_store_u32(r, 4, 64 + (carry != 0 ? 1 : 0))
  v

fn w_bigint_release_unfinished_raw(v) (i64) i64
  Tungsten.export!("w_bigint_release_unfinished_raw")
  w_rt_bigint_release(__bi_ptr(v))
  0

fn w_bigint_release_dead_raw(v) (i64) i64
  Tungsten.export!("w_bigint_release_dead_raw")
  Tungsten.alwaysinline!
  if ((v ## u64) >> 48) != 0xFFFB
    return 0
  __bi_release_tagged(v)

# Only call once the BigInt tag is known. Low payloads are still reserved.
fn __bi_release_tagged(v) (i64) i64
  Tungsten.alwaysinline!
  b = __bi_ptr(v)
  if b < 8
    return 0
  head16 = raw_load_u16(b, 0)
  if head16 != 1
    return __bi_drop_alias(b, head16)
  cap = raw_load_u32(b, 8)
  if cap <= 32768
    return __bi_park_live(__bi_tls_slot(0), b, cap)
  __bi_discard_block(b)

# Keep the libc call outside the functions imported by Cinder LTO.
fn __bi_discard_block(b) (i64) i64
  Tungsten.noinline!
  raw_free(b)
  0

fn w_bigint_release_dead_distinct(old, now) (i64 i64) i64
  Tungsten.export!("w_bigint_release_dead_distinct")
  Tungsten.alwaysinline!
  if __rt_is_bigint?(old) == 0
    return 0
  if __rt_is_bigint?(now) != 0 && __bi_ptr(now) == __bi_ptr(old)
    return 0
  w_rt_bigint_release_if_live(__bi_ptr(old))
  0

fn w_bigint_finish_add(v, signed_size_wv) (i64 i64) i64
  Tungsten.export!("w_bigint_finish_add")
  b = __bi_ptr(v)
  raw_store_u32(b, 4, w_to_i64(signed_size_wv))
  __bi_finish_mag_add(b)

fn w_bigint_finish_add_raw(v, signed_size) (i64 i64) i64
  Tungsten.export!("w_bigint_finish_add_raw")
  Tungsten.alwaysinline!
  b = __bi_ptr(v)
  raw_store_u32(b, 4, signed_size)
  __bi_finish_mag_add(b)

fn __bi_add_eq_finish(v, n, carry) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u64(r + 16, n * 8, carry)
  raw_store_u32(r, 4, n + carry)
  v

fn w_bigint_add2_equal_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add2_equal_finish_raw")
  Tungsten.alwaysinline!
  __bi_add_eq_finish(v, 2, carry)

fn w_bigint_add3_equal_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add3_equal_finish_raw")
  Tungsten.alwaysinline!
  __bi_add_eq_finish(v, 3, carry)

fn w_bigint_add4_equal_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add4_equal_finish_raw")
  Tungsten.alwaysinline!
  __bi_add_eq_finish(v, 4, carry)

fn w_bigint_add8_equal_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add8_equal_finish_raw")
  Tungsten.alwaysinline!
  __bi_add_eq_finish(v, 8, carry)

fn w_bigint_add16_equal_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add16_equal_finish_raw")
  Tungsten.alwaysinline!
  __bi_add_eq_finish(v, 16, carry)

fn w_bigint_add24_equal_finish_raw(v, carry) (i64 i64) i64
  Tungsten.export!("w_bigint_add24_equal_finish_raw")
  Tungsten.alwaysinline!
  __bi_add_eq_finish(v, 24, carry)

fn w_bigint_add_equal_finish_raw(v, len, carry) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_add_equal_finish_raw")
  Tungsten.alwaysinline!
  __bi_add_eq_finish(v, len, carry)

fn w_bigint_uneq_add_finish_raw(v, len, carry, negative) (i64 i64 i64 i64) i64
  Tungsten.export!("w_bigint_uneq_add_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  raw_store_u64(r + 16, len * 8, carry)
  n = len + carry
  raw_store_u32(r, 4, negative != 0 ? (0 - n) : n)
  __bi_finish_mag_add(r)

fn w_bigint_sub_equal_top_finish_raw(v, len, negative, top) (i64 i64 i64 i64) i64
  Tungsten.export!("w_bigint_sub_equal_top_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  if top != 0
    raw_store_u32(r, 4, negative != 0 ? (0 - len) : len)
    return v
  __bi_trim_equal_sub(r, len, negative)

# Keep normalization and demotion out of each inlined fixed-size kernel.
fn __bi_trim_equal_sub(r, len, negative) (i64 i64 i64) i64
  Tungsten.noinline!
  sz = len
  while sz > 0 && raw_load_u64(r + 16, (sz - 1) * 8) == 0
    sz -= 1
  raw_store_u32(r, 4, (negative != 0 && sz > 0) ? (0 - sz) : sz)
  w_rt_bigint_finish_mag_sub(r)

fn w_bigint_sub_equal_finish_raw(v, len, negative) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_sub_equal_finish_raw")
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  w_bigint_sub_equal_top_finish_raw(v, len, negative, raw_load_u64(r + 16, (len - 1) * 8))

# The two inputs point at n magnitude words, with n >= 2 and lp > sp.
# Subtraction cannot need a spare carry limb. Keep the pointer unboxed
# through the borrow chain and let the usual finisher handle cancellation.
fn w_bigint_sub_ordered_raw(lp, sp, n, negative) (i64 i64 i64 i64) i64
  Tungsten.export!("w_bigint_sub_ordered_raw")
  r = __bi_alloc_hot_wide(__bi_tls_slot(0), n)
  w_rt_bn_sub_n(r + 16, lp, sp, n)
  w_bigint_sub_equal_top_finish_raw(__bi_box(r), n, negative, raw_load_u64(r + 16, (n - 1) * 8))

fn w_bigint_sub2_equal_finish_raw(low, high, negative) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_sub2_equal_finish_raw")
  Tungsten.alwaysinline!
  if high == 0
    return w_rt_bigint_finish_one_limb(low, negative != 0 ? 1 : 0)
  r = w_rt_bigint_alloc_raw_hot(2)
  raw_store_u64(r + 16, 0, low)
  raw_store_u64(r + 16, 8, high)
  raw_store_u32(r, 4, negative != 0 ? -2 : 2)
  __bi_box(r)

fn w_bigint_sub1_1_finish_raw(mag, signed_size) (i64 i64) i64
  Tungsten.export!("w_bigint_sub1_1_finish_raw")
  Tungsten.alwaysinline!
  if __rt_ule64(mag, 0x7FFF_FFFF_FFFF) != 0 || (signed_size < 0 && mag == 0x8000_0000_0000)
    return __rt_box_int(signed_size < 0 ? (0 - mag) : mag)
  r = w_rt_bigint_alloc_raw_hot_sub1_exact_one()
  raw_store_u64(r + 16, 0, mag)
  raw_store_u32(r, 4, signed_size)
  __bi_box(r)

fn w_bigint_sub1_2_alloc_hot_raw() i64
  Tungsten.export!("w_bigint_sub1_2_alloc_hot_raw")
  Tungsten.alwaysinline!
  __bi_box(w_rt_bigint_alloc_raw_hot(2))

fn __bi_sub1_n_finish_raw(v, n) (i64 i64) i64
  Tungsten.alwaysinline!
  r = __bi_ptr(v)
  rlen = n - (raw_load_u64(r + 16, (n - 1) * 8) == 0 ? 1 : 0)
  raw_store_u32(r, 4, rlen)
  if rlen < n
    return w_rt_bigint_finish_mag_sub(r)
  __bi_box(r)

fn w_bigint_sub1_2_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_sub1_2_finish_raw")
  Tungsten.alwaysinline!
  __bi_sub1_n_finish_raw(v, 2)

fn w_bigint_sub1_3_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_sub1_3_finish_raw")
  Tungsten.alwaysinline!
  __bi_sub1_n_finish_raw(v, 3)

fn w_bigint_sub1_4_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_sub1_4_finish_raw")
  Tungsten.alwaysinline!
  __bi_sub1_n_finish_raw(v, 4)

fn w_bigint_sub1_5_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_sub1_5_finish_raw")
  Tungsten.alwaysinline!
  __bi_sub1_n_finish_raw(v, 5)

fn w_bigint_sub1_6_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_sub1_6_finish_raw")
  Tungsten.alwaysinline!
  __bi_sub1_n_finish_raw(v, 6)

fn w_bigint_sub1_7_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_sub1_7_finish_raw")
  Tungsten.alwaysinline!
  __bi_sub1_n_finish_raw(v, 7)

fn w_bigint_sub1_8_finish_raw(v) (i64) i64
  Tungsten.export!("w_bigint_sub1_8_finish_raw")
  Tungsten.alwaysinline!
  __bi_sub1_n_finish_raw(v, 8)

fn w_bigint_finish_sub(v, signed_size_wv) (i64 i64) i64
  Tungsten.export!("w_bigint_finish_sub")
  b = __bi_ptr(v)
  raw_store_u32(b, 4, w_to_i64(signed_size_wv))
  w_rt_bigint_finish_mag_sub(b)

fn w_bigint_finish_sub_raw(v, signed_size) (i64 i64) i64
  Tungsten.export!("w_bigint_finish_sub_raw")
  Tungsten.alwaysinline!
  b = __bi_ptr(v)
  raw_store_u32(b, 4, signed_size)
  w_rt_bigint_finish_mag_sub(b)

fn w_bigint_mod63_finish_raw(l0, l1, l2, size) (i64 i64 i64 i64) i64
  Tungsten.export!("w_bigint_mod63_finish_raw", keep: true)
  if __rt_ult64(3, size) != 0
    w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("w_bigint_mod63_finish_raw: size is outside 0..3")))
  b = w_rt_bigint_alloc_raw_hot(3)
  raw_store_u64(b + 16, 0, l0)
  raw_store_u64(b + 16, 8, l1)
  raw_store_u64(b + 16, 16, l2)
  raw_store_u32(b, 4, size)
  w_rt_bigint_finish_mag_sub(b)

fn w_bigint_mod84_finish_raw(l0, l1, l2, l3, size) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_bigint_mod84_finish_raw", keep: true)
  if __rt_ult64(4, size) != 0
    w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("w_bigint_mod84_finish_raw: size is outside 0..4")))
  b = w_rt_bigint_alloc_raw_hot(4)
  raw_store_u64(b + 16, 0, l0)
  raw_store_u64(b + 16, 8, l1)
  raw_store_u64(b + 16, 16, l2)
  raw_store_u64(b + 16, 24, l3)
  raw_store_u32(b, 4, size)
  w_rt_bigint_finish_mag_sub(b)

fn w_bigint_seal(v, signed_size_wv) (i64 i64) i64
  Tungsten.export!("w_bigint_seal")
  b = __bi_ptr(v)
  raw_store_u32(b, 4, w_to_i64(signed_size_wv))
  w_rt_bigint_normalize(b)

fn w_bigint_seal_raw(v, signed_size) (i64 i64) i64
  Tungsten.export!("w_bigint_seal_raw")
  Tungsten.inline!
  b = __bi_ptr(v)
  raw_store_u32(b, 4, signed_size)
  w_rt_bigint_normalize(b)

fn w_bigint_mark_shared_value(v) (i64) i64
  Tungsten.export!("w_bigint_mark_shared_value")
  Tungsten.alwaysinline!
  if __rt_is_bigint?(v) != 0
    __bi_mark_shared_ptr(__bi_ptr(v))
  v

fn w_bigint_shared_value(v) (i64) i64
  Tungsten.export!("w_bigint_shared_value")
  (__rt_is_bigint?(v) != 0 && raw_load_u8(__bi_ptr(v), 1) != 0) ? 2 : 1

fn w_bigint_negate_alias(v) (i64) i64
  Tungsten.export!("w_bigint_negate_alias")
  Tungsten.alwaysinline!
  __bi_mark_shared_ptr(__bi_ptr(v))
  v ^ 1

fn w_bigint_abs_alias(v) (i64) i64
  Tungsten.export!("w_bigint_abs_alias")
  Tungsten.alwaysinline!
  w_rt_bigint_abs_alias(v)

# ==============================================================================
# 6. Boxed BigInt Add, Sub, Mul, Div, Mod, GCD, LCM, Shifts, Bitwise, Pow2
# ==============================================================================

fn w_rt_bigint_add_word_into(al, alen_in, a_neg, w, r_in) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_add_word_into")
  alen = __rt_sext32(alen_in)
  r = r_in
  sum0 = raw_load_u64(al, 0) + w
  carry = __rt_ult64(sum0, w)
  raw_store_u64(r + 16, 0, sum0)
  v1 = raw_load_u64(al, 8) + carry
  carry = __rt_ult64(v1, carry)
  raw_store_u64(r + 16, 8, v1)
  i = 2
  while carry != 0 && i < alen
    vi = raw_load_u64(al, i * 8) + 1
    raw_store_u64(r + 16, i * 8, vi)
    carry = vi == 0 ? 1 : 0
    i += 1
  if i < alen
    __bi_copy_tail(r + 16 + i * 8, al + i * 8, alen - i)
  if carry != 0
    if alen >= raw_load_u32(r, 8)
      g = w_rt_bigint_alloc_raw(alen + 1)
      raw_store_u64(g + 16, 0, raw_load_u64(r + 16, 0))
      raw_memset(g + 24, 0, (alen - 1) * 8)
      w_rt_bigint_release(r)
      r = g
    raw_store_u64(r + 16, alen * 8, 1)
    raw_store_u32(r, 4, a_neg != 0 ? (0 - (alen + 1)) : (alen + 1))
    return __bi_box(r)
  raw_store_u32(r, 4, a_neg != 0 ? (0 - alen) : alen)
  __bi_box(r)

fn w_rt_bigint_sub_word_into(r, al, alen_in, a_neg, w) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_sub_word_into")
  alen = __rt_sext32(alen_in)
  a0 = raw_load_u64(al, 0)
  borrow = __rt_ult64(a0, w)
  raw_store_u64(r + 16, 0, a0 - w)
  v1 = raw_load_u64(al, 8)
  raw_store_u64(r + 16, 8, v1 - borrow)
  borrow = __rt_ult64(v1, borrow)
  i = 2
  while borrow != 0 && i < alen
    vi = raw_load_u64(al, i * 8)
    raw_store_u64(r + 16, i * 8, vi - 1)
    borrow = vi == 0 ? 1 : 0
    i += 1
  if i < alen
    __bi_copy_tail(r + 16 + i * 8, al + i * 8, alen - i)
  top_zero = raw_load_u64(r + 16, (alen - 1) * 8) == 0 ? 1 : 0
  rlen = alen - top_zero
  raw_store_u32(r, 4, a_neg != 0 ? (0 - rlen) : rlen)
  if top_zero != 0
    return w_rt_bigint_finish_mag_sub(r)
  __bi_box(r)

fn __bi_mag_add(al, an_in, bl, bn_in) (i64 i64 i64 i64) i64
  an = an_in
  bn = bn_in
  a = al
  b = bl
  if an < bn
    a = bl
    b = al
    t = an
    an = bn
    bn = t
  r = w_rt_bigint_alloc_raw_hot(an + 1)
  carry = bn > 0 ? w_rt_bn_add_n(r + 16, a, b, bn) : 0
  i = bn
  while carry != 0 && i < an
    vi = raw_load_u64(a, i * 8) + 1
    raw_store_u64(r + 16, i * 8, vi)
    carry = vi == 0 ? 1 : 0
    i += 1
  if i < an
    __bi_copy_tail(r + 16 + i * 8, a + i * 8, an - i)
  raw_store_u64(r + 16, an * 8, carry)
  raw_store_u32(r, 4, an + carry)
  r

fn __bi_mag_sub(al, an, bl, bn) (i64 i64 i64 i64) i64
  r = w_rt_bigint_alloc_raw_hot(an)
  borrow = bn > 0 ? w_rt_bn_sub_n(r + 16, al, bl, bn) : 0
  i = bn
  while borrow != 0 && i < an
    vi = raw_load_u64(al, i * 8)
    raw_store_u64(r + 16, i * 8, vi - 1)
    borrow = vi == 0 ? 1 : 0
    i += 1
  if i < an
    __bi_copy_tail(r + 16 + i * 8, al + i * 8, an - i)
  sz = an
  while sz > 0 && raw_load_u64(r + 16, (sz - 1) * 8) == 0
    sz -= 1
  raw_store_u32(r, 4, sz)
  r

fn __bi_add_one_limb(a, aneg, b, bneg) (i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  if aneg == bneg
    s = a + b
    c = __rt_ult64(s, a)
    if c == 0
      return w_rt_bigint_finish_one_limb(s, aneg)
    r = w_rt_bigint_alloc_raw_hot_exact(2)
    raw_store_u64(r + 16, 0, s)
    raw_store_u64(r + 16, 8, 1)
    raw_store_u32(r, 4, aneg != 0 ? -2 : 2)
    return __bi_box(r)
  if a == b
    return __rt_box_int(0)
  lt = __rt_ult64(a, b)
  mag = lt != 0 ? (b - a) : (a - b)
  w_rt_bigint_finish_one_limb(mag, lt != 0 ? bneg : aneg)

fn __bi_addsub_signed(a, b, flip_b) (i64 i64 i64) i64
  sc = stack_alloc(32)
  al = w_rt_integer_limbs(a, sc, sc + 16)
  bl = w_rt_integer_limbs(b, sc + 8, sc + 20)
  alen = raw_load_i32(sc, 16)
  blen = raw_load_i32(sc, 20)
  if flip_b != 0
    blen = 0 - blen
  aneg = alen < 0 ? 1 : 0
  bneg = blen < 0 ? 1 : 0
  aabs = aneg != 0 ? (0 - alen) : alen
  babs = bneg != 0 ? (0 - blen) : blen
  if aabs == 0
    if flip_b == 0
      return w_bigint_mark_shared_value(b)
    return w_neg(b)
  if babs == 0
    return w_bigint_mark_shared_value(a)
  if aabs == 1 && babs == 1
    return __bi_add_one_limb(raw_load_u64(al, 0), aneg, raw_load_u64(bl, 0), bneg)
  if babs == 1 && aabs >= 2
    r = w_rt_bigint_alloc_raw_hot(aabs)
    return aneg == bneg ? w_rt_bigint_add_word_into(al, aabs, aneg, raw_load_u64(bl, 0), r) : w_rt_bigint_sub_word_into(r, al, aabs, aneg, raw_load_u64(bl, 0))
  if aabs == 1 && babs >= 2
    r = w_rt_bigint_alloc_raw_hot(babs)
    return bneg == aneg ? w_rt_bigint_add_word_into(bl, babs, bneg, raw_load_u64(al, 0), r) : w_rt_bigint_sub_word_into(r, bl, babs, bneg, raw_load_u64(al, 0))
  if aneg == bneg
    r = __bi_mag_add(al, aabs, bl, babs)
    if aneg != 0
      raw_store_u32(r, 4, 0 - raw_load_i32(r, 4))
    return __bi_finish_mag_add(r)
  cmp = w_rt_mag_cmp(al, aabs, bl, babs)
  if cmp == 0
    return __rt_box_int(0)
  if cmp > 0
    r = __bi_mag_sub(al, aabs, bl, babs)
    if aneg != 0 && raw_load_i32(r, 4) > 0
      raw_store_u32(r, 4, 0 - raw_load_i32(r, 4))
    return w_rt_bigint_finish_mag_sub(r)
  r = __bi_mag_sub(bl, babs, al, aabs)
  if bneg != 0 && raw_load_i32(r, 4) > 0
    raw_store_u32(r, 4, 0 - raw_load_i32(r, 4))
  w_rt_bigint_finish_mag_sub(r)

fn bigint_add_any(a, b) (i64 i64) i64
  Tungsten.export!("bigint_add_any")
  __bi_addsub_signed(a, b, 0)

fn bigint_sub_any(a, b) (i64 i64) i64
  Tungsten.export!("bigint_sub_any")
  if a == b
    return __rt_box_int(0)
  __bi_addsub_signed(a, b, 1)

fn w_bigint_add(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_add")
  Tungsten.alwaysinline!
  bigint_add_any(a, b)

fn w_bigint_sub(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_sub")
  Tungsten.alwaysinline!
  bigint_sub_any(a, b)

fn bigint_mul_any(a, b) (i64 i64) i64
  Tungsten.export!("bigint_mul_any")
  sc = stack_alloc(32)
  al = w_rt_integer_limbs(a, sc, sc + 16)
  bl = w_rt_integer_limbs(b, sc + 8, sc + 20)
  alen = raw_load_i32(sc, 16)
  blen = raw_load_i32(sc, 20)
  __bi_mul_limbs(a, b, al, bl, alen, blen)

fn __bi_mul_limbs(a, b, al, bl, alen, blen) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  rneg = ((alen < 0 ? 1 : 0) != (blen < 0 ? 1 : 0)) ? 1 : 0
  aabs = alen < 0 ? (0 - alen) : alen
  babs = blen < 0 ? (0 - blen) : blen
  if aabs == 0 || babs == 0
    return __rt_box_int(0)
  if aabs == 1 && babs == 1
    p = ((raw_load_u64(al, 0) ## u64) ## u128) * ((raw_load_u64(bl, 0) ## u64) ## u128)
    lo = (p ## u64) ## i64
    hi = ((p >> 64) ## u64) ## i64
    if hi == 0
      return w_rt_bigint_finish_one_limb(lo, rneg)
    r = w_rt_bigint_alloc_raw_hot_exact(2)
    raw_store_u64(r + 16, 0, lo)
    raw_store_u64(r + 16, 8, hi)
    raw_store_u32(r, 4, rneg != 0 ? -2 : 2)
    return __bi_box(r)
  if babs == 1
    w = raw_load_u64(bl, 0)
    if w == 1
      return rneg == (alen < 0 ? 1 : 0) ? w_bigint_mark_shared_value(a) : w_neg(a)
    r = w_rt_bigint_alloc_raw_hot(aabs + 1)
    cy = w_rt_bn_mul_1(r + 16, al, aabs, w)
    raw_store_u64(r + 16, aabs * 8, cy)
    sz = aabs + (cy != 0 ? 1 : 0)
    raw_store_u32(r, 4, rneg != 0 ? (0 - sz) : sz)
    return __bi_box(r)
  if aabs == 1
    w = raw_load_u64(al, 0)
    if w == 1
      return rneg == (blen < 0 ? 1 : 0) ? w_bigint_mark_shared_value(b) : w_neg(b)
    r = w_rt_bigint_alloc_raw_hot(babs + 1)
    cy = w_rt_bn_mul_1(r + 16, bl, babs, w)
    raw_store_u64(r + 16, babs * 8, cy)
    sz = babs + (cy != 0 ? 1 : 0)
    raw_store_u32(r, 4, rneg != 0 ? (0 - sz) : sz)
    return __bi_box(r)

  rz = 0
  if raw_load_u64(al, 0) == 0 || raw_load_u64(bl, 0) == 0
    za = 0
    while raw_load_u64(al, za * 8) == 0
      za += 1
    zb = 0
    while raw_load_u64(bl, zb * 8) == 0
      zb += 1
    al = al + za * 8
    aabs = aabs - za
    bl = bl + zb * 8
    babs = babs - zb
    rz = za + zb

  cap = aabs + babs + rz
  r = w_rt_bigint_alloc_raw_hot(cap)
  if rz > 0
    raw_memset(r + 16, 0, rz * 8)
  if aabs == babs && al == bl
    w_rt_bigint_sqr_dispatch(r + 16 + rz * 8, al, aabs)
  else
    w_rt_bigint_mul_dispatch(r + 16 + rz * 8, al, aabs, bl, babs)
  sz = rz + aabs + babs
  while sz > 0 && raw_load_u64(r + 16, (sz - 1) * 8) == 0
    sz -= 1
  raw_store_u32(r, 4, (rneg != 0 && sz > 0) ? (0 - sz) : sz)
  __bi_finish_mag_add(r)

fn w_bigint_mul_builtin_exact(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_mul_builtin_exact")
  Tungsten.alwaysinline!
  # Both operands have passed a BigInt tag check at this boundary.
  # Keep the signed lengths and addresses in registers. Only the generic
  # entry needs stack backing for possible immediate integers.
  __bi_mul_limbs(a, b, __bi_ptr(a) + 16, __bi_ptr(b) + 16, __bi_signed_size(a), __bi_signed_size(b))

fn w_bigint_div(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_div")
  Tungsten.alwaysinline!
  ccall_nobox("bigint_div_any", a, b)

fn w_bigint_mod(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_mod")
  Tungsten.alwaysinline!
  ccall_nobox("bigint_mod_any", a, b)

fn w_bigint_gcd(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_gcd")
  Tungsten.alwaysinline!
  ccall_nobox("bigint_gcd_any", a, b)

fn w_bigint_lcm(r, arg) (i64 i64) i64
  Tungsten.export!("w_bigint_lcm")
  if (__rt_is_int?(arg) == 0 && __rt_is_bigint?(arg) == 0) || (__rt_is_int?(r) == 0 && __rt_is_bigint?(r) == 0)
    w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("lcm requires an integer argument")))
  sc = stack_alloc(48)
  rl = w_rt_integer_limbs(r, sc, sc + 24)
  al = w_rt_integer_limbs(arg, sc + 8, sc + 28)
  rlen = raw_load_i32(sc, 24)
  alen = raw_load_i32(sc, 28)
  rabs = rlen < 0 ? (0 - rlen) : rlen
  aabs = alen < 0 ? (0 - alen) : alen
  if rabs == 0 || aabs == 0
    return __rt_box_int(0)
  if rabs == 1 && aabs == 1
    x = raw_load_u64(rl, 0) ## u64
    y = raw_load_u64(al, 0) ## u64
    g = ccall_nobox("w_rt_bn_gcd_u64_nonzero", x ## i64, y ## i64) ## u64
    q = g == 1 ? x : (x / g)
    prod = (q ## u128) * (y ## u128)
    lo = (prod ## u64) ## i64
    hi = ((prod >> 64) ## u64) ## i64
    if hi == 0
      return w_rt_bigint_finish_one_limb(lo, 0)
    out = w_rt_bigint_alloc_raw_hot_exact(2)
    raw_store_u64(out + 16, 0, lo)
    raw_store_u64(out + 16, 8, hi)
    raw_store_u32(out, 4, 2)
    return __bi_box(out)
  div_v = w_bigint_gcd(r, arg)
  prod_v = 0
  if div_v == __rt_box_int(1)
    prod_v = bigint_mul_any(r, arg)
  else
    dl = w_rt_integer_limbs(div_v, sc + 16, sc + 32)
    dlen = raw_load_i32(sc, 32)
    dabs = dlen < 0 ? (0 - dlen) : dlen
    qb = ccall_nobox("w_rt_mag_divexact", rl, rabs, dl, dabs) ## i64
    qv = w_rt_bigint_finish_mag_sub(qb)
    prod_v = bigint_mul_any(qv, arg)
    if div_v != r && div_v != arg && div_v != qv && div_v != prod_v && __rt_is_bigint?(div_v) != 0
      w_rt_bigint_release_if_live(__bi_ptr(div_v))
    if qv != r && qv != arg && qv != prod_v && __rt_is_bigint?(qv) != 0
      w_rt_bigint_release_if_live(__bi_ptr(qv))
  if __rt_is_int?(prod_v) != 0
    pv = __rt_unbox_int(prod_v)
    return pv < 0 ? __rt_box_int(0 - pv) : prod_v
  if __bi_signed_size(prod_v) < 0
    __bi_mark_shared_ptr(__bi_ptr(prod_v))
    return prod_v ^ 1
  prod_v

# ---- Shifts & Two's-Complement Bitwise ----

fn __bi_funnel(rp, ap, n, left) (i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  on arm64
    if n >= 5
      return __asm_bn_funnel(rp, ap, n, left)
  i = 0 ## i64
  while i < n
    lo = raw_load_u64(ap, i * 8) ## i64
    hi = raw_load_u64(ap, i * 8 + 8) ## i64
    raw_store_u64(rp, i * 8, __rt_lshr64(lo, 64 - left) | (hi << left))
    i += 1
  0

# Keep the extra fragment and variable shifts out of the whole-word
# path. Both paths use the same carry sizing and storage initialization.
fn __bi_shl_partial_word(mag, neg, k) (i64 i64 i64) i64
  Tungsten.noinline!
  __bi_shl_word_wide(mag, neg, k)

# One nonzero word shifted by at least one whole limb always needs
# a heap result. Size it from the actual carry, including when the
# shift ends exactly at an allocation boundary.
fn __bi_shl_word_wide(mag, neg, k) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  words = k >> 6
  # Split at a limb boundary without constructing an i128 shift.
  # A whole-word shift has no upper fragment and never shifts by 64.
  bits = k & 63
  hi = 0
  if bits != 0
    hi = ((mag ## u64) >> (64 - bits)) ## i64
  __bi_shl_fragments(mag << bits, hi, neg, words, words + (hi == 0 ? 1 : 2))

# A constant whole-word shift already has both fragments and an exact
# length. Pass them directly so the inliner sees the allocation class.
fn __bi_shl_fragments(lo, hi, neg, words, len) (i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  tls = __bi_tls_slot(0)
  # A thread doing its first wide shift has neither a parked block
  # nor a pool. Avoid a second TLS lookup and the empty bucket walk.
  parked = raw_load_u64(tls, 16)
  r = 0
  if parked != 0 && __bi_wide_fits(tls, len) != 0
    raw_store_u64(tls, 16, 0)
    r = parked
    raw_memset(r + 16, 0, words * 8)
  elsif parked == 0 && raw_load_u64(tls, 0) == 0
    # A fresh bucket can be nearly twice as wide as the result. Only
    # the low whole words need clearing. The stores below define the top.
    r = __bi_alloc_fresh(w_rt_bigint_alloc_capacity(len))
    raw_memset(r + 16, 0, words * 8)
  else
    r = w_rt_bigint_alloc_raw(len)
    raw_memset(r + 16, 0, words * 8)
  raw_store_u64(r + 16, words * 8, lo)
  if hi != 0
    raw_store_u64(r + 24, words * 8, hi)
  raw_store_u32(r, 4, neg != 0 ? 0 - len : len)
  __bi_box(r)

fn __bi_shl_nonneg(a, k) (i64 i64) i64
  if k == 0
    return w_bigint_mark_shared_value(a)
  sc = stack_alloc(16)
  ma = w_rt_integer_limbs(a, sc, sc + 8)
  la = raw_load_i32(sc, 8)
  if la == 0
    return __rt_box_int(0)
  neg = la < 0 ? 1 : 0
  nmag = neg != 0 ? (0 - la) : la
  limb_sh = k >> 6
  bit_sh = k & 63
  outn = nmag + limb_sh + 1
  if outn > 0x7FFF_FFFF
    w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("shift result too large")))
  if nmag == 1
    # A single input word produces at most two significant words at
    # any displacement. Write them directly after the zero prefix.
    if limb_sh != 0
      return __bi_shl_word_wide(raw_load_u64(ma, 0), neg, k)
    sh = ((raw_load_u64(ma, 0) ## u64) ## u128) << (bit_sh ## u128)
    lo = (sh ## u64) ## i64
    hi = ((sh >> 64) ## u64) ## i64
    if hi == 0
      return w_rt_bigint_finish_one_limb(lo, neg)
    r = w_rt_bigint_alloc_raw_hot_exact(2)
    raw_store_u64(r + 16, 0, lo)
    raw_store_u64(r + 16, 8, hi)
    raw_store_u32(r, 4, neg != 0 ? -2 : 2)
    return __bi_box(r)
  r = w_rt_bigint_alloc_raw_hot(outn)
  if limb_sh > 0
    raw_memset(r + 16, 0, limb_sh * 8)
  if bit_sh == 0
    raw_memcpy(r + 16 + limb_sh * 8, ma, nmag * 8)
    raw_store_u64(r + 16, (limb_sh + nmag) * 8, 0)
  else
    raw_store_u64(r + 16, limb_sh * 8, raw_load_u64(ma, 0) << bit_sh)
    __bi_funnel(r + 24 + limb_sh * 8, ma, nmag - 1, bit_sh)
    raw_store_u64(r + 16, (limb_sh + nmag) * 8, __rt_lshr64(raw_load_u64(ma, (nmag - 1) * 8), 64 - bit_sh))
  res_n = (bit_sh != 0 && raw_load_u64(r + 16, (outn - 1) * 8) != 0) ? outn : (outn - 1)
  raw_store_u32(r, 4, neg != 0 ? (0 - res_n) : res_n)
  __bi_finish_mag_add(r)

fn __bi_shr_nonneg(a, k) (i64 i64) i64
  if k == 0
    return w_bigint_mark_shared_value(a)
  sc = stack_alloc(16)
  ma = w_rt_integer_limbs(a, sc, sc + 8)
  la = raw_load_i32(sc, 8)
  if la == 0
    return __rt_box_int(0)
  neg = la < 0 ? 1 : 0
  nmag = neg != 0 ? (0 - la) : la
  limb_sh = k >> 6
  bit_sh = k & 63
  if limb_sh >= nmag
    return neg != 0 ? __rt_box_int(-1) : __rt_box_int(0)
  if nmag == 1
    mag = __rt_lshr64(raw_load_u64(ma, 0), bit_sh)
    if neg != 0 && bit_sh != 0 && (raw_load_u64(ma, 0) & ((1 << bit_sh) - 1)) != 0
      mag += 1
    return w_rt_bigint_finish_one_limb(mag, neg)
  outn = nmag - limb_sh
  sticky = 0
  if neg != 0
    j = 0
    while j < limb_sh && sticky == 0
      if raw_load_u64(ma, j * 8) != 0
        sticky = 1
      j += 1
    if sticky == 0 && bit_sh != 0 && (raw_load_u64(ma, limb_sh * 8) & ((1 << bit_sh) - 1)) != 0
      sticky = 1
  r = w_rt_bigint_alloc_raw_hot(neg != 0 ? (outn + 1) : outn)
  if bit_sh == 0
    raw_memcpy(r + 16, ma + limb_sh * 8, outn * 8)
  else
    src = ma + limb_sh * 8
    __bi_funnel(r + 16, src, outn - 1, 64 - bit_sh)
    raw_store_u64(r + 16, (outn - 1) * 8, __rt_lshr64(raw_load_u64(src, (outn - 1) * 8), bit_sh))
  if neg != 0
    raw_store_u64(r + 16, outn * 8, 0)
    if sticky != 0
      raw_store_u64(sc, 0, 1)
      w_rt_bn_addto(r + 16, outn + 1, sc, 1)
  res_n = (neg != 0 && raw_load_u64(r + 16, outn * 8) != 0) ? (outn + 1) : outn
  if res_n == outn && raw_load_u64(r + 16, (outn - 1) * 8) == 0
    res_n -= 1
  raw_store_u32(r, 4, neg != 0 ? (0 - res_n) : res_n)
  res_n > 1 ? __bi_box(r) : w_rt_bigint_finish_mag_sub(r)

fn __bi_coerce_bit_val(v) (i64) i64
  if __rt_is_int?(v) != 0 || __rt_is_bigint?(v) != 0
    return v
  if __rt_is_double?(v) != 0
    d = __rt_unbox_f64(v)
    return w_int(d ## i64)
  if (((v ## u64) & 0xFFFF_C000_0000_0000) == 0xFFFC_C000_0000_0000)
    return w_int(((v ## u64) >> 25) & 0x1F_FFFF)
  w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("bitwise operation requires integer arguments")))
  0

fn __bi_bitwise_op(op, a_in, b_in) (i64 i64 i64) i64
  # op: 0 = &, 1 = |, 2 = ^
  if __rt_is_int?(a_in) != 0 && __rt_is_int?(b_in) != 0
    ia = __rt_unbox_int(a_in)
    ib = __rt_unbox_int(b_in)
    iv = op == 0 ? (ia & ib) : (op == 1 ? (ia | ib) : (ia ^ ib))
    return w_int(iv)
  # An object's own operator (Set#&) comes before numeric coercion.
  if __wv_is_instance?(a_in)
    return __bi_call_method_1(a_in, op == 0 ? wvalue_bits("&") : (op == 1 ? wvalue_bits("|") : wvalue_bits("^")), b_in)
  a = __bi_coerce_bit_val(a_in)
  b = __bi_coerce_bit_val(b_in)
  sc = stack_alloc(32)
  al = w_rt_integer_limbs(a, sc, sc + 16)
  bl = w_rt_integer_limbs(b, sc + 8, sc + 20)
  la = raw_load_i32(sc, 16)
  lb = raw_load_i32(sc, 20)
  aneg = la < 0 ? 1 : 0
  bneg = lb < 0 ? 1 : 0
  an = aneg != 0 ? (0 - la) : la
  bn = bneg != 0 ? (0 - lb) : lb

  # Fast path: both non-negative
  if aneg == 0 && bneg == 0
    if an == 0 && bn == 0
      return __rt_box_int(0)
    maxn = an > bn ? an : bn
    if op == 0
      minn = an < bn ? an : bn
      if minn == 0
        return __rt_box_int(0)
      r = w_rt_bigint_alloc_raw_hot(minn)
      i = 0
      while i < minn
        raw_store_u64(r + 16, i * 8, raw_load_u64(al, i * 8) & raw_load_u64(bl, i * 8))
        i += 1
      raw_store_u32(r, 4, minn)
      return w_rt_bigint_normalize(r)
    r = w_rt_bigint_alloc_raw_hot(maxn)
    i = 0
    while i < maxn
      av = i < an ? raw_load_u64(al, i * 8) : 0
      bv = i < bn ? raw_load_u64(bl, i * 8) : 0
      raw_store_u64(r + 16, i * 8, op == 1 ? (av | bv) : (av ^ bv))
      i += 1
    raw_store_u32(r, 4, maxn)
    return w_rt_bigint_normalize(r)

  # General two's-complement path
  n = (an > bn ? an : bn) + 1
  r = w_rt_bigint_alloc_raw_hot(n)
  ca = 1
  cb = 1
  i = 0
  while i < n
    amag = i < an ? raw_load_u64(al, i * 8) : 0
    bmag = i < bn ? raw_load_u64(bl, i * 8) : 0
    aw = amag
    if aneg != 0
      na = amag ^ -1
      aw = na + ca
      ca = __rt_ult64(aw, na)
    bw = bmag
    if bneg != 0
      nb = bmag ^ -1
      bw = nb + cb
      cb = __rt_ult64(bw, nb)
    rw = op == 0 ? (aw & bw) : (op == 1 ? (aw | bw) : (aw ^ bw))
    raw_store_u64(r + 16, i * 8, rw)
    i += 1
  rneg = op == 0 ? (aneg & bneg) : (op == 1 ? (aneg | bneg) : (aneg ^ bneg))
  if rneg != 0
    cr = 1
    i = 0
    while i < n
      notv = raw_load_u64(r + 16, i * 8) ^ -1
      tv = notv + cr
      cr = __rt_ult64(tv, notv)
      raw_store_u64(r + 16, i * 8, tv)
      i += 1
    raw_store_u32(r, 4, 0 - n)
  else
    raw_store_u32(r, 4, n)
  w_rt_bigint_normalize(r)

fn w_bit_and(a, b) (i64 i64) i64
  Tungsten.export!("w_bit_and")
  __bi_bitwise_op(0, a, b)

fn w_bit_or(a, b) (i64 i64) i64
  Tungsten.export!("w_bit_or")
  __bi_bitwise_op(1, a, b)

fn w_bit_xor(a, b) (i64 i64) i64
  Tungsten.export!("w_bit_xor")
  __bi_bitwise_op(2, a, b)

fn w_bigint_and_c(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_and_c")
  __bi_bitwise_op(0, a, b)

fn w_bigint_or_c(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_or_c")
  __bi_bitwise_op(1, a, b)

fn w_bigint_xor_c(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_xor_c")
  __bi_bitwise_op(2, a, b)

fn w_bit_shl(a_in, b_in) (i64 i64) i64
  Tungsten.export!("w_bit_shl")
  Tungsten.alwaysinline!
  # A wide shift of an inline integer needs neither the overloaded
  # dispatcher nor a temporary view of the operand's magnitude.
  if __rt_is_int?(a_in) != 0 && __rt_is_int?(b_in) != 0
    k = __rt_unbox_int(b_in)
    if k >= 64 && (k >> 6) <= 0x7FFF_FFFD
      a = __rt_unbox_int(a_in)
      if a == 0
        return a_in
      mag = a < 0 ? 0 - a : a
      neg = a < 0 ? 1 : 0
      if (k & 63) != 0
        return __bi_shl_partial_word(mag, neg, k)
      words = k >> 6
      return __bi_shl_fragments(mag, 0, neg, words, words + 1)
  __bi_shl_dispatch(a_in, b_in)

# Does the class of an instance define the operator `sym`?
fn __bi_answers?(v, sym) (i64 i64) i64
  cid = WObjectMetaView.at(v & -16)$class_id ## i64
  ct = ccall_nobox("__rt_class_table_addr")
  kp = ptr_load_u64(ct, cid << 3) ## i64
  kp != 0 && __method_lookup_chain(kp, sym, false, -1) != 0 ? 1 : 0

fn __bi_shl_dispatch(a_in, b_in) (i64 i64) i64
  if __rt_is_strbuf?(a_in) != 0
    return w_strbuf_append(a_in, w_to_s(b_in))
  if __rt_is_string?(a_in) != 0 || __rt_is_rope?(a_in) != 0
    return w_str_append(a_in, b_in)
  if __rt_is_array?(a_in) != 0
    w_array_push(a_in, b_in)
    return a_in
  shl_sym = __wv_sso_sym2(60, 60)
  if __wv_is_instance?(a_in) && __bi_answers?(a_in, shl_sym) != 0
    return __bi_call_method_1(a_in, shl_sym, b_in)
  if (__rt_is_int?(a_in) == 0 && __rt_is_bigint?(a_in) == 0) || (__rt_is_int?(b_in) == 0 && __rt_is_bigint?(b_in) == 0)
    # A class without its own `<<` answers through its `+`.
    if __rt_is_obj?(a_in) != 0 && (a_in & 15) == 4
      return w_add(a_in, b_in)
    return __op_type_error(wvalue_bits("cannot shift "), a_in, wvalue_bits(" by "), b_in)
  a = a_in
  b = b_in
  if __rt_is_bigint?(b) != 0
    bs = __bi_signed_size(b)
    if bs < 0
      return __bi_signed_size_or_int_neg(a) != 0 ? __rt_box_int(-1) : __rt_box_int(0)
    if a == __rt_box_int(0)
      return a
    w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("shift count too large")))
    return 0
  k = __rt_unbox_int(b)
  k < 0 ? __bi_shr_nonneg(a, 0 - k) : __bi_shl_nonneg(a, k)

fn __bi_signed_size_or_int_neg(v) (i64) i64
  if __rt_is_int?(v) != 0
    return __rt_unbox_int(v) < 0 ? 1 : 0
  __bi_signed_size(v) < 0 ? 1 : 0

fn w_bit_shr(a_in, b_in) (i64 i64) i64
  Tungsten.export!("w_bit_shr")
  if (__rt_is_int?(a_in) == 0 && __rt_is_bigint?(a_in) == 0) || (__rt_is_int?(b_in) == 0 && __rt_is_bigint?(b_in) == 0)
    # A class without its own `>>` answers through its `-`.
    if __rt_is_obj?(a_in) != 0 && (a_in & 15) == 4
      shr_sym = __wv_sso_sym2(62, 62)
      if __wv_is_instance?(a_in) && __bi_answers?(a_in, shr_sym) != 0
        return __bi_call_method_1(a_in, shr_sym, b_in)
      return w_sub(a_in, b_in)
    return __op_type_error(wvalue_bits("cannot shift "), a_in, wvalue_bits(" by "), b_in)
  a = a_in
  b = b_in
  if __rt_is_bigint?(b) != 0
    bs = __bi_signed_size(b)
    if bs > 0
      return __bi_signed_size_or_int_neg(a) != 0 ? __rt_box_int(-1) : __rt_box_int(0)
    if a == __rt_box_int(0)
      return a
    w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("shift count too large")))
    return 0
  k = __rt_unbox_int(b)
  k < 0 ? __bi_shl_nonneg(a, 0 - k) : __bi_shr_nonneg(a, k)

fn __bi_shl_many(dst, src, n, k) (i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  on macos && arm64 with apple_m3_max
    if (n & 7) == 0
      return __asm_bn_shl_groups(dst, src, n, k)
  __bi_shl_partial(dst, src, n, k)

# Keep the remainder loop and its vector temporaries out of the
# fixed-width and whole-group paths.
fn __bi_shl_partial(dst, src, n, k) (i64 i64 i64 i64) i64
  Tungsten.noinline!
  raw_store_u64(dst, 0, raw_load_u64(src, 0) << k)
  __bi_funnel(dst + 8, src, n - 1, k)

# Lowering proved b is a tagged count in 1..63. A typed BigInt can
# still hold an immediate value, so retain the receiver guard.
fn w_bigint_shl_limb(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_shl_limb")
  Tungsten.alwaysinline!
  if __rt_is_bigint?(a) == 0
    return __bi_shl_dispatch(a, b)
  __bi_shl_limb(a, b & 63)

fn w_bigint_shl(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_shl")
  # Put the typed path in the exported entry. With just an inline
  # hint Clang emits a branch to a separate private implementation.
  Tungsten.alwaysinline!
  if __rt_is_bigint?(a) != 0 && __rt_is_int?(b) != 0
    k = __rt_unbox_int(b)
    # Sub-limb shifts of a multi-limb magnitude cannot shrink to a
    # tagged integer. The source remains borrowed, even on a sign view.
    if __rt_ult64(k - 1, 63) != 0
      return __bi_shl_limb(a, k)
    return k < 0 ? __bi_shr_nonneg(a, 0 - k) : __bi_shl_nonneg(a, k)
  # Keep the inline-integer constructor out of this typed entry.
  # A demoted receiver can use the general shift's one-word path.
  __bi_shl_dispatch(a, b)

# A shift by 1..63 never shrinks a multi-word magnitude.
fn __bi_shl_limb(a, k) (i64 i64) i64
  Tungsten.alwaysinline!
  # Resolve TLS before the sign, endpoints and carry become live.
  tls = __bi_tls_slot(0)
  # A sign view changes the output sign, never the top limb's offset.
  size = raw_load_i32(__bi_ptr(a), 4)
  mask = size >> 63
  n = (size ^ mask) - mask
  sign = mask ^ (0 - (a & 1))
  if __rt_ult64(n - 2, 0x7FFF_FFFF - 2) != 0
    src = __bi_ptr(a) + 16
    top = raw_load_u64(src, (n - 1) * 8)
    carry = __rt_lshr64(top, 64 - k)
    len = carry == 0 ? n : (n + 1)
    # The guard proves 2 <= len <= INT32_MAX, even with a carry.
    # Skip the single-word pool and request normalization.
    r = raw_load_u64(tls, 16)
    if r != 0 && __bi_wide_fits(tls, len) != 0
      raw_store_u64(tls, 16, 0)
      return __bi_shl_write(r, src, n, k, (len ^ sign) - sign, carry, top)
    return __bi_shl_refill(tls, len, src, n, k, sign, carry)
  __bi_shl_nonneg(a, k)

# Keep the allocating call off the hot continuation. Otherwise the
# shift count, endpoints, carry and signed size all need saved registers.
fn __bi_shl_refill(tls, len, src, n, k, sign, carry) (i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.noinline!
  r = __bi_alloc_from_pool(tls, len)
  __bi_shl_write(r, src, n, k, (len ^ sign) - sign, carry, raw_load_u64(src, (n - 1) * 8))

fn __bi_shl_write(r, src, n, k, signed_len, carry, top) (i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  raw_store_u32(r, 4, signed_len)
  # The kernels write exactly n limbs. Commit the disjoint carry
  # first so neither its value nor its offset lives across the call.
  if carry != 0
    raw_store_u64(r + 16, n * 8, carry)
  if n == 4
    low = raw_load_u64(src, 0)
    raw_store_u64(r + 16, 0, low << k)
    # Both endpoints are already live. Load each middle limb once.
    mid1 = raw_load_u64(src, 8)
    mid2 = raw_load_u64(src, 16)
    raw_store_u64(r, 24, __rt_lshr64(low, 64 - k) | (mid1 << k))
    raw_store_u64(r, 32, __rt_lshr64(mid1, 64 - k) | (mid2 << k))
    raw_store_u64(r, 40, __rt_lshr64(mid2, 64 - k) | (top << k))
  else
    __bi_shl_many(r + 16, src, n, k)
  return __bi_box(r)

fn w_bigint_shr(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_shr")
  if __rt_is_bigint?(a) != 0 && __rt_is_int?(b) != 0
    k = __rt_unbox_int(b)
    return k < 0 ? __bi_shl_nonneg(a, 0 - k) : __bi_shr_nonneg(a, k)
  w_bit_shr(a, b)

fn __bi_mod_pow2_impl(a, bits, consume) (i64 i64 i64) i64
  if __rt_is_int?(bits) == 0 || (__rt_is_int?(a) == 0 && __rt_is_bigint?(a) == 0)
    return w_mod(a, w_bit_shl(__rt_box_int(1), bits))
  k = __rt_unbox_int(bits)
  if k < 0
    return w_mod(a, w_bit_shl(__rt_box_int(1), bits))
  if __rt_is_int?(a) != 0
    if k == 0
      return __rt_box_int(0)
    if k >= 47
      return a
    return __rt_box_int(__rt_unbox_int(a) % (1 << k))
  ba = __bi_ptr(a)
  as = __bi_signed_size(a)
  n = as < 0 ? (0 - as) : as
  can_consume = (consume != 0 && (a & 1) == 0 && raw_load_u8(ba, 1) == 0 && raw_load_i32(ba, 4) != 0) ? 1 : 0
  if k == 0
    if can_consume != 0
      w_rt_bigint_release_if_live(ba)
    return __rt_box_int(0)
  full = __rt_lshr64(k, 6)
  rem = k & 63
  ident = full >= n ? 1 : 0
  if ident == 0 && rem != 0 && full == (n - 1)
    ident = __rt_ult64(raw_load_u64(ba + 16, (n - 1) * 8), 1 << rem)
  if ident != 0
    return can_consume != 0 ? a : w_bigint_mark_shared_value(a)
  keep64 = full + (rem != 0 ? 1 : 0)
  keep = keep64 < n ? keep64 : n
  r = can_consume != 0 ? ba : w_rt_bigint_alloc_raw_hot(keep)
  if can_consume == 0
    raw_memcpy(r + 16, ba + 16, keep * 8)
  if rem != 0 && full < keep
    raw_store_u64(r + 16, full * 8, raw_load_u64(r + 16, full * 8) & ((1 << rem) - 1))
  while keep > 0 && raw_load_u64(r + 16, (keep - 1) * 8) == 0
    keep -= 1
  raw_store_u32(r, 4, as < 0 ? (0 - keep) : keep)
  w_rt_bigint_finish_mag_sub(r)

fn __bi_div_pow2_impl(a, bits, consume) (i64 i64 i64) i64
  if __rt_is_int?(bits) == 0 || (__rt_is_int?(a) == 0 && __rt_is_bigint?(a) == 0)
    return w_div(a, w_bit_shl(__rt_box_int(1), bits))
  k = __rt_unbox_int(bits)
  if k < 0
    return w_div(a, w_bit_shl(__rt_box_int(1), bits))
  if __rt_is_int?(a) != 0
    if k >= 47
      return __rt_box_int(0)
    return __rt_box_int(__rt_unbox_int(a) / (1 << k))
  ba = __bi_ptr(a)
  as = __bi_signed_size(a)
  n = as < 0 ? (0 - as) : as
  can_consume = (consume != 0 && (a & 1) == 0 && raw_load_u8(ba, 1) == 0 && raw_load_i32(ba, 4) != 0) ? 1 : 0
  if k == 0
    return can_consume != 0 ? a : w_bigint_mark_shared_value(a)
  if __rt_ult64(k, n * 64) == 0
    if can_consume != 0
      w_rt_bigint_release_if_live(ba)
    return __rt_box_int(0)
  if as >= 0
    res = __bi_shr_nonneg(a, k)
    if can_consume != 0 && res != a
      w_rt_bigint_release_if_live(ba)
    return res
  q = __bi_shr_nonneg(a ^ 1, k)
  if can_consume != 0 && q != a
    w_rt_bigint_release_if_live(ba)
  if __rt_is_int?(q) != 0
    return __rt_box_int(0 - __rt_unbox_int(q))
  bq = __bi_ptr(q)
  raw_store_u32(bq, 4, 0 - raw_load_i32(bq, 4))
  q

fn w_bigint_mod_pow2(a, bits) (i64 i64) i64
  Tungsten.export!("w_bigint_mod_pow2")
  __bi_mod_pow2_impl(a, bits, 0)

fn w_bigint_div_pow2(a, bits) (i64 i64) i64
  Tungsten.export!("w_bigint_div_pow2")
  __bi_div_pow2_impl(a, bits, 0)

# ==============================================================================
# 7. Decimal String Conversion (w_bigint_to_s, w_bigint_from_dec_str, cached)
# ==============================================================================

fn w_bigint_to_f(r) (i64) i64
  Tungsten.export!("w_bigint_to_f")
  __rt_box_f64(w_bigint_to_double_extern(r))

# Split near the middle, at a power of two in base 10^19. The low
# part spans between one and two thirds of the input. A chunk uses
# just over 63 bits, so a limb count is also a suitable estimate.
fn __bi_dec_level(n) (i64) i64
  63 - clz((n * 2) / 3)

# Entry i is 10^(19 * 2^i). Since 10^19 < 2^64, the square fits
# in 2^i limbs. Borrow immutable magnitudes across reads and writes
# on this thread, up to 8191 limbs in total. Powers past level 12
# belong to this conversion alone. No input digits or results persist.
fn __bi_dec_powers(table, level) (i64 i64) i64
  cache = __bi_pool() + 1832
  power = 0
  i = 0
  while i <= level
    sq = i <= 12 ? raw_load_u64(cache, i * 8) : 0
    if sq == 0
      sq = raw_malloc(16 + (8 << i))
      if sq == 0
        w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("out of memory allocating decimal power")))
      if i == 0
        raw_store_u64(sq, 16, 0x8AC7_2304_89E8_0000 ## i64)
        raw_store_u32(sq, 4, 1)
      else
        n = raw_load_i32(power, 4)
        # Each factor of ten contributes one trailing zero bit.
        skip = (19 << (i - 1)) >> 6
        raw_memset(sq + 16, 0, 16 * skip)
        src = power + 16 + 8 * skip
        w_rt_bigint_mul_dispatch(sq + 16 + 16 * skip, src, n - skip, src, n - skip)
        top = raw_load_u64(sq + 16, (2 * n - 1) * 8)
        raw_store_u32(sq, 4, 2 * n - (top == 0 ? 1 : 0))
      if i <= 12
        raw_store_u64(cache, i * 8, sq)
    raw_store_u64(table, i * 8, sq)
    power = sq
    i += 1
  0

fn __bi_dec_release_powers(table, level) (i64 i64) i64
  i = 13
  while i <= level
    raw_free(raw_load_u64(table, i * 8))
    i += 1
  0

# Below 32 limbs, divide by the fixed group radix in place. Its
# normalized reciprocal is floor((2^128 - 1) / 10^19) - 2^64.
fn __bi_dec_chunks_small(limbs, n, chunks) (i64 i64 i64) i64
  d = 0x8AC7_2304_89E8_0000 ## i64
  inv = 0xD83C_94FB_6D2A_C34A ## i64
  rem = stack_alloc(8)
  if n == 2
    top = raw_load_u64(limbs, 8)
    hi = 1 - __rt_ult64(top, d)
    q = __bdiv_qr_preinv(top - (d & (0 - hi)), raw_load_u64(limbs, 0), d, inv, rem)
    raw_store_u64(chunks, 0, raw_load_u64(rem, 0))
    if hi == 0 && __rt_ult64(q, d) != 0
      raw_store_u64(chunks, 8, q)
      return 2
    last = __bdiv_qr_preinv(hi, q, d, inv, rem)
    raw_store_u64(chunks, 8, raw_load_u64(rem, 0))
    raw_store_u64(chunks, 16, last)
    return 3
  work = stack_alloc(256)
  src = limbs
  size = n
  count = 0
  while size > 1
    top = raw_load_u64(src, (size - 1) * 8)
    hi = 1 - __rt_ult64(top, d)
    r = top - (d & (0 - hi))
    raw_store_u64(work, (size - 1) * 8, hi)
    i = size - 2
    while i >= 0
      q = __bdiv_qr_preinv(r, raw_load_u64(src, i * 8), d, inv, rem)
      r = raw_load_u64(rem, 0)
      raw_store_u64(work, i * 8, q)
      i -= 1
    raw_store_u64(chunks, count * 8, r)
    count += 1
    size = size - 1 + hi
    src = work
  last = raw_load_u64(src, 0)
  if __rt_ult64(last, d) == 0
    raw_store_u64(chunks, count * 8, last - d)
    count += 1
    last = 1
  raw_store_u64(chunks, count * 8, last)
  count + 1

# Eight validated ASCII digits in little-endian byte order. Multiply
# alternate pairs in parallel. The low word sums to at most 9999, so
# the high word holds the weighted sum without any incoming carry.
fn __bi_dec_eight(p) (i64) u64
  Tungsten.alwaysinline!
  x = (raw_load_u64(p, 0) ## u64) & 0x0F0F_0F0F_0F0F_0F0F
  # Each odd byte of the product is ten times the previous
  # digit plus this one. No pair exceeds 99, so no byte carries.
  pairs = x * 2561
  even = (pairs >> 8) & 0x0000_00FF_0000_00FF
  odd = (pairs >> 24) & 0x0000_00FF_0000_00FF
  ((even * 0x000F_4240_0000_0064 + odd * 0x0000_2710_0000_0001) ## u64) >> 32

fn __bi_dec_group(p) (i64) u64
  Tungsten.alwaysinline!
  # Form the first pair just as in __bi_dec_eight, then
  # append the third digit. No bytes outside this group are read.
  prefix = (raw_load_u32(p, 0) ## u64) & 0x000F_0F0F
  head = (((prefix * 2561) >> 8) & 255) * 10 + (prefix >> 16)
  # Scale the prefix independently of the middle eight digits. Even
  # the largest 19-digit group fits in a single unsigned word.
  head * 10000000000000000 + __bi_dec_eight(p + 3) * 100000000 + __bi_dec_eight(p + 11)

# The leading group has 1..19 digits. Never load past its last byte.
fn __bi_dec_head(digits, count) (i64 i64) u64
  Tungsten.alwaysinline!
  v = 0 ## u64
  i = 0
  while i < (count & 7)
    v = v * 10 + ((raw_load_u8(digits, i) - 48) ## u64)
    i += 1
  if count >= 16
    return v * 10000000000000000 + __bi_dec_eight(digits + i) * 100000000 + __bi_dec_eight(digits + i + 8)
  if count >= 8
    return v * 100000000 + __bi_dec_eight(digits + i)
  v

on arm64
  # Four Horner steps in base 10^19. Keep the radix in x6 and the
  # partial magnitude in x1..x5. ADCS folds each high product into
  # the next low product without materializing individual carries.
  fn __asm_bn_dec_seed(out, head, a, b, c, d, radix) (i64 u64 u64 u64 u64 u64 u64) i64
    asm <<~ASM
      mul x7, x1, x6
      umulh x8, x1, x6
      adds x1, x7, x2
      adc x2, x8, xzr

      mul x7, x1, x6
      umulh x8, x1, x6
      mul x9, x2, x6
      umulh x10, x2, x6
      adds x1, x7, x3
      adcs x2, x9, x8
      adc x3, x10, xzr

      mul x7, x1, x6
      umulh x8, x1, x6
      mul x9, x2, x6
      umulh x10, x2, x6
      mul x11, x3, x6
      umulh x12, x3, x6
      adds x1, x7, x4
      adcs x2, x9, x8
      adcs x3, x11, x10
      adc x4, x12, xzr

      mul x7, x1, x6
      umulh x8, x1, x6
      mul x9, x2, x6
      umulh x10, x2, x6
      mul x11, x3, x6
      umulh x12, x3, x6
      mul x13, x4, x6
      umulh x14, x4, x6
      adds x1, x7, x5
      adcs x2, x9, x8
      adcs x3, x11, x10
      adcs x4, x13, x12
      adc x5, x14, xzr
      stp x1, x2, [x0]
      stp x3, x4, [x0, #16]
      str x5, [x0, #32]
      ret
    ASM

# Seed the multiply loop from five groups in registers. Each new group
# can add at most one word. Interior nodes can begin with any number
# of zeros, so normalize the seed before handing it to mul_1.
fn __bi_dec_seed(out, first, p) (i64 u64 i64) i64
  Tungsten.alwaysinline!
  on arm64
    __asm_bn_dec_seed(out, first, __bi_dec_group(p), __bi_dec_group(p + 19), __bi_dec_group(p + 38), __bi_dec_group(p + 57), 0x8AC7_2304_89E8_0000 ## u64)
  on !arm64
    radix = (0x8AC7_2304_89E8_0000 ## u64) ## u128
    a = (first ## u128) * radix + (__bi_dec_group(p) ## u128)
    b0 = ((a ## u64) ## u128) * radix + (__bi_dec_group(p + 19) ## u128)
    b1 = (((a >> 64) ## u64) ## u128) * radix + (((b0 >> 64) ## u64) ## u128)
    c0 = ((b0 ## u64) ## u128) * radix + (__bi_dec_group(p + 38) ## u128)
    c1 = ((b1 ## u64) ## u128) * radix + (((c0 >> 64) ## u64) ## u128)
    c2 = (((b1 >> 64) ## u64) ## u128) * radix + (((c1 >> 64) ## u64) ## u128)
    d0 = ((c0 ## u64) ## u128) * radix + (__bi_dec_group(p + 57) ## u128)
    d1 = ((c1 ## u64) ## u128) * radix + (((d0 >> 64) ## u64) ## u128)
    d2 = ((c2 ## u64) ## u128) * radix + (((d1 >> 64) ## u64) ## u128)
    d3 = (((c2 >> 64) ## u64) ## u128) * radix + (((d2 >> 64) ## u64) ## u128)
    raw_store_u64(out, 0, (d0 ## u64) ## i64)
    raw_store_u64(out, 8, (d1 ## u64) ## i64)
    raw_store_u64(out, 16, (d2 ## u64) ## i64)
    raw_store_u64(out, 24, (d3 ## u64) ## i64)
    raw_store_u64(out, 32, ((d3 >> 64) ## u64) ## i64)
  # A nonzero prefix contributes at least 10^76, hence four words.
  if first != 0
    return raw_load_u64(out, 32) == 0 ? 4 : 5
  n = 5
  while n > 0 && raw_load_u64(out, n * 8 - 8) == 0
    n -= 1
  n

fn __bi_dec_parse_small(digits, count) (i64 i64) i64
  cap = (count + 18) / 19
  r = __bi_alloc_hot_from_tls(__bi_tls_slot(0), cap)
  out = r + 16
  first = count - (cap - 1) * 19
  chunk = __bi_dec_head(digits, first) ## u64
  p = first
  n = 0
  if cap >= 5
    n = __bi_dec_seed(out, chunk, digits + p)
    p += 76
  elsif chunk != 0
    raw_store_u64(out, 0, chunk ## i64)
    n = 1
  while p < count
    chunk = __bi_dec_group(digits + p) ## u64
    p += 19
    carry = __asm_bn_mul_1(out, out, n, 0x8AC7_2304_89E8_0000 ## i64, chunk ## i64)
    if carry != 0
      raw_store_u64(out, n * 8, carry ## i64)
      n += 1
  raw_store_u32(r, 4, n)
  r

fn __bi_dec_parse_part(digits, count, table) (i64 i64 i64) i64
  if count <= 1216
    return __bi_dec_parse_small(digits, count)
  level = __bi_dec_level((count + 18) / 19)
  split = count - (19 << level)
  hi = __bi_dec_parse_part(digits, split, table)
  lo = __bi_dec_parse_part(digits + split, count - split, table)
  hn = raw_load_i32(hi, 4)
  if hn == 0
    w_rt_bigint_release(hi)
    return lo
  power = raw_load_u64(table, level * 8)
  pn = raw_load_i32(power, 4)
  # lo < power, so (hi + 1) * power is a strict upper bound.
  # No carry can escape the hn + pn words of the product.
  n = hn + pn
  r = w_rt_bigint_alloc_raw_hot(n)
  # The low whole words of 10^(count - split) are zero. Copy that
  # part of lo directly, and multiply and add only above it.
  skip = (count - split) >> 6
  dst = r + 16 + 8 * skip
  w_rt_bigint_mul_dispatch(dst, hi + 16, hn, power + 16 + 8 * skip, pn - skip)
  ln = raw_load_i32(lo, 4)
  if ln < skip
    raw_memcpy(r + 16, lo + 16, ln * 8)
    raw_memset(r + 16 + ln * 8, 0, (skip - ln) * 8)
  else
    raw_memcpy(r + 16, lo + 16, skip * 8)
    w_rt_bn_addto(dst, n - skip, lo + 16 + 8 * skip, ln - skip)
  if raw_load_u64(r + 16, (n - 1) * 8) == 0
    n -= 1
  raw_store_u32(r, 4, n)
  w_rt_bigint_release(hi)
  w_rt_bigint_release(lo)
  r

fn __bi_dec_parse_large(digits, count) (i64 i64) i64
  table = stack_alloc(256)
  level = __bi_dec_level((count + 18) / 19)
  __bi_dec_powers(table, level)
  r = __bi_dec_parse_part(digits, count, table)
  __bi_dec_release_powers(table, level)
  r

# Pack two four-digit groups in 32-bit lanes, then four pairs in
# 16-bit lanes. The reciprocal multipliers divide exactly for inputs
# in 0..9999 and 0..99. No product can overflow its own lane.
fn __bi_dec_ascii_eight(v) (u64) u64
  Tungsten.alwaysinline!
  hi = v / 10000
  x = hi | ((v - hi * 10000) << 32)
  q = ((x * 5243) >> 19) & 0x0000_007F_0000_007F
  pairs = q | ((x - q * 100) << 16)
  tens = ((pairs * 205) >> 11) & 0x000F_000F_000F_000F
  0x3030_3030_3030_3030 | tens | ((pairs - tens * 10) << 8)

# Write exactly 19 decimal digits. The two unaligned stores cover
# digits 3..10 and 11..18 without touching either adjacent chunk.
fn __bi_dec_write_group(out, v) (i64 u64) i64
  Tungsten.alwaysinline!
  high = v / 100000000
  top = high / 100000000
  a = (top * 5243) >> 19
  tail = top - a * 100
  b = (tail * 205) >> 11
  raw_store_u8(out, 0, (a + 48) ## i64)
  raw_store_u8(out, 1, (b + 48) ## i64)
  raw_store_u8(out, 2, (tail - b * 10 + 48) ## i64)
  raw_store_u64(out, 3, __bi_dec_ascii_eight(high - top * 100000000) ## i64)
  raw_store_u64(out, 11, __bi_dec_ascii_eight(v - high * 100000000) ## i64)
  0

fn __bi_dec_write_head(buf, top, neg) (i64 u64 i64) i64
  Tungsten.alwaysinline!
  start = 2
  if top >= (0x8AC7_2304_89E8_0000 ## u64)
    raw_store_u8(buf, 1, 49)
    __bi_dec_write_group(buf + 2, top - (0x8AC7_2304_89E8_0000 ## u64))
    start = 1
  else
    __bi_dec_write_group(buf + 2, top)
    # Read only the initialized 19 digits. The first differing bit
    # in each little-endian word identifies the first nonzero byte.
    zeros = 0x3030_3030_3030_3030 ## i64
    prefix = raw_load_u64(buf, 2) ^ zeros
    if prefix == 0
      start += 8
      prefix = raw_load_u64(buf, 10) ^ zeros
    if prefix != 0
      start += (ctz(prefix ## u64) ## i64) >> 3
    else
      start = 18
      while start < 20 && raw_load_u8(buf, start) == 48
        start += 1
  if neg != 0
    start -= 1
    raw_store_u8(buf, start, 45)
  start

# Keep the fixed-width digit loop separate from the conversion's
# allocation and sign handling, leaving registers for the reciprocals.
fn __bi_dec_write_tail(out, chunks, count) (i64 i64 i64) i64
  Tungsten.noinline!
  dst = out
  i = count
  while i > 0
    i -= 1
    __bi_dec_write_group(dst, raw_load_u64(chunks, i * 8) ## u64)
    dst += 19
  0

fn __bi_to_s_base10_fast(bi, signed_sz) (i64 i64) i64
  neg = signed_sz < 0 ? 1 : 0
  n = neg != 0 ? (0 - signed_sz) : signed_sz
  if n == 0
    return w_string_from_byte(48)
  head = stack_alloc(24)
  if n == 1
    first = __bi_dec_write_head(head, raw_load_u64(bi, 16) ## u64, neg)
    return w_rt_string_n_known_ascii(head + first, 21 - first, 1)
  # Up to 64 limbs need at most 65 chunks, 1234 digits and a sign.
  chunks = stack_alloc(528)
  nchunks = 0
  if n < 16
    nchunks = __bi_dec_chunks_small(bi + 16, n, chunks)
  else
    if n > 64
      chunks = raw_malloc(((n * 20) / 19 + 2) * 8)
      if chunks == 0
        w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("out of memory allocating decimal groups")))
    nchunks = ccall_nobox("w_rt_bn_decimal_chunks", bi, n, chunks) ## i64
  top = raw_load_u64(chunks, (nchunks - 1) * 8) ## u64
  start = __bi_dec_write_head(head, top, neg)
  pos = 21 - start
  total_len = pos + (nchunks - 1) * 19
  out = stack_alloc(1248)
  if n > 64
    out = raw_malloc(total_len)
    if out == 0
      w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("out of memory formatting decimal digits")))
  raw_memcpy(out, head + start, pos)
  __bi_dec_write_tail(out + pos, chunks, nchunks - 1)
  result = w_rt_string_n_known_ascii(out, total_len, 1)
  if n > 64
    raw_free(chunks)
    raw_free(out)
  result

fn __bi_to_s_base_any(bi, signed_sz, base) (i64 i64 i64) i64
  if base == 10
    return __bi_to_s_base10_fast(bi, signed_sz)
  neg = signed_sz < 0 ? 1 : 0
  n = neg != 0 ? (0 - signed_sz) : signed_sz
  if n == 0
    return w_string_from_byte(48)
  work = raw_malloc(n * 8)
  raw_memcpy(work, bi + 16, n * 8)
  cap = n * 65 + 4
  rev = raw_malloc(cap)
  rlen = 0
  cur_n = n
  rem_box = stack_alloc(8)
  preinv = w_rt_bn_div_preinv_thread_cache()
  while cur_n > 0
    cur_n = __rt_sext32(ccall_nobox("w_rt_mag_div_single_to", work, work, cur_n, base, rem_box, preinv) ## i64)
    dig = raw_load_u64(rem_box, 0)
    ch = dig < 10 ? (48 + dig) : (87 + dig)
    raw_store_u8(rev, rlen, ch)
    rlen += 1
  raw_free(work)
  total = neg + rlen
  out = raw_malloc(total + 1)
  pos = 0
  if neg != 0
    raw_store_u8(out, 0, 45)
    pos = 1
  i = rlen - 1
  while i >= 0
    raw_store_u8(out, pos, raw_load_u8(rev, i))
    pos += 1
    i -= 1
  raw_store_u8(out, total, 0)
  raw_free(rev)
  ccall_nobox("w_rt_string_take", out, total) ## i64

fn w_bigint_to_s(r, base_wv) (i64 i64) i64
  Tungsten.export!("w_bigint_to_s")
  if __rt_is_int?(base_wv) == 0
    w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("to_s base must be an Int")))
  b = __rt_unbox_int(base_wv)
  if b < 2 || b > 36
    w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("to_s base must be between 2 and 36")))
  if __rt_is_int?(r) != 0
    return ccall_nobox("w_int_to_str_base_boxed", r, base_wv) ## i64
  __bi_to_s_base_any(__bi_ptr(r), __bi_signed_size(r), b)

# Callers have validated count contiguous digits. The span is borrowed
# only for this call, including when it points into a source string.
fn w_rt_bigint_from_dec_digits(digits, count, neg) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_from_dec_digits")
  while count > 0 && raw_load_u8(digits, 0) == 48
    count -= 1
    digits += 1
  if count <= 19
    return w_rt_bigint_finish_one_limb(__bi_dec_head(digits, count) ## i64, neg)
  # At least 20 significant digits always need a heap value. Two
  # groups fit in u128, including all 20-digit single-limb results.
  if count <= 38
    prefix = __bi_dec_head(digits, count - 19) ## u128
    suffix = __bi_dec_group(digits + count - 19) ## u128
    value = prefix * ((0x8AC7_2304_89E8_0000 ## u64) ## u128) + suffix
    high = (value >> 64) ## u64
    pair = w_rt_bigint_alloc_raw_hot(2)
    raw_store_u64(pair, 16, (value ## u64) ## i64)
    raw_store_u64(pair, 24, high ## i64)
    n = high == 0 ? 1 : 2
    raw_store_u32(pair, 4, neg != 0 ? (0 - n) : n)
    return __bi_box(pair)
  r = count <= 1216 ? __bi_dec_parse_small(digits, count) : __bi_dec_parse_large(digits, count)
  if neg != 0
    raw_store_u32(r, 4, 0 - raw_load_i32(r, 4))
  __bi_box(r)

fn __bi_from_dec_cstr_n(s, len) (i64 i64) i64
  if s == 0 || len <= 0
    return __rt_box_int(0)
  i = 0
  neg = 0
  c0 = raw_load_u8(s, 0)
  if c0 == 45
    neg = 1
    i = 1
  elsif c0 == 43
    i = 1
  start = i
  count = 0
  has_sep = 0
  k = start
  while k < len
    c = raw_load_u8(s, k)
    if c == 95
      has_sep = 1
    elsif c >= 48 && c <= 57
      count += 1
    else
      break
    k += 1
  if count == 0
    return __rt_box_int(0)
  if has_sep == 0
    return w_rt_bigint_from_dec_digits(s + start, count, neg)
  if count <= 18
    v = 0 ## u64
    k = start
    while k < len
      c = raw_load_u8(s, k)
      if c != 95
        if c < 48 || c > 57
          break
        v = v * 10 + ((c - 48) ## u64)
      k += 1
    return w_rt_bigint_finish_one_limb(v ## i64, neg)

  scratch = raw_malloc(count)
  d = 0
  k = start
  while d < count
    c = raw_load_u8(s, k)
    if c != 95
      raw_store_u8(scratch, d, c)
      d += 1
    k += 1
  result = w_rt_bigint_from_dec_digits(scratch, count, neg)
  raw_free(scratch)
  result

fn w_bigint_from_dec_str(str_wv) (i64) i64
  Tungsten.export!("w_bigint_from_dec_str")
  s = str_wv
  if __rt_is_rope?(s) != 0
    s = w_rope_flatten(s)
  if __rt_is_stringy?(s) == 0
    w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("expected string or symbol")))
  sc = stack_alloc(32)
  __rt_str_data_into(s, sc, sc + 8, sc + 16)
  __bi_from_dec_cstr_n(raw_load_u64(sc, 8), raw_load_u64(sc, 16))

fn __bi_literal_clone(tmpl) (i64) i64
  Tungsten.alwaysinline!
  if __rt_is_bigint?(tmpl) == 0
    return tmpl
  src = __bi_ptr(tmpl)
  ssz = __bi_signed_size(tmpl)
  n = ssz < 0 ? (0 - ssz) : ssz
  dst = w_rt_bigint_alloc_raw_hot(n)
  raw_memcpy(dst + 16, src + 16, n * 8)
  raw_store_u32(dst, 4, ssz)
  __bi_box(dst)

fn w_bigint_literal_cached(text_ptr, slot_ptr) (i64 i64) i64
  Tungsten.export!("w_bigint_literal_cached", "i64(ptr,ptr)")
  cached = raw_atomic_load_u64(slot_ptr)
  if cached != 0
    return __bi_literal_clone(cached)
  cand = __bi_from_dec_cstr_n(text_ptr, __rt_cstr_len(text_ptr))
  if __rt_is_bigint?(cand) != 0
    raw_store_u8(__bi_ptr(cand), 1, 255)
  if raw_atomic_cas_u64(slot_ptr, 0, cand) != 0
    return __bi_literal_clone(cand)
  if __rt_is_bigint?(cand) != 0
    bp = __bi_ptr(cand)
    raw_store_u8(bp, 1, 0)
    w_rt_bigint_release_if_live(bp)
  __bi_literal_clone(raw_atomic_load_u64(slot_ptr))

# ==============================================================================
# 8. 128-bit Integer Bridges (w_i128, w_u128, w_to_i128, w_to_u128, w_numeric_to_i64)
# ==============================================================================

fn __bi_w_i128_parts(lo, hi) (i64 i64) i64
  Tungsten.export!("w_i128", "i64(i128)")
  w_bigint_from_i128_parts(lo, hi)

fn __bi_w_u128_parts(lo, hi) (i64 i64) i64
  Tungsten.export!("w_u128", "i64(i128)")
  if lo == 0 && hi == 0
    return __rt_box_int(0)
  if hi == 0
    return w_rt_bigint_from_u64(lo)
  b = w_rt_bigint_alloc_raw_hot_exact(2)
  raw_store_u64(b + 16, 0, lo)
  raw_store_u64(b + 16, 8, hi)
  raw_store_u32(b, 4, 2)
  __bi_box(b)

# A double (given by its bits) as a 128-bit integer, cut toward zero. Past
# the limits of the type it gives the limit, and NaN gives 0.
fn __bi_f64_to_128_parts(bits, hi_slot, unsigned) (i64 i64 i64) i64
  exponent = (bits >> 52) & 2047
  fraction = bits & 0x000F_FFFF_FFFF_FFFF
  raw_store_u64(hi_slot, 0, 0)
  if exponent < 1023 || (exponent == 2047 && fraction != 0) || (unsigned != 0 && bits < 0)
    return 0
  if exponent >= (unsigned != 0 ? 1151 : 1150)
    if unsigned != 0
      raw_store_u64(hi_slot, 0, -1)
      return -1
    raw_store_u64(hi_slot, 0, bits < 0 ? 0x8000_0000_0000_0000 ## i64 : 0x7FFF_FFFF_FFFF_FFFF)
    return bits < 0 ? 0 : -1
  mantissa = fraction | 0x0010_0000_0000_0000
  shift = exponent - 1075
  lo = 0
  hi = 0
  if shift <= 0
    lo = mantissa >> (0 - shift)
  elsif shift < 64
    lo = mantissa << shift
    hi = mantissa >> (64 - shift)
  else
    hi = mantissa << (shift - 64)
  if bits < 0
    hi = (0 - hi) - (lo != 0 ? 1 : 0)
    lo = 0 - lo
  raw_store_u64(hi_slot, 0, hi)
  lo

fn __bi_to_u128_parts_impl(v, hi_slot, unsigned) (i64 i64 i64) i64
  if __rt_is_int?(v) != 0
    iv = __rt_unbox_int(v)
    raw_store_u64(hi_slot, 0, iv < 0 ? -1 : 0)
    return iv
  if __rt_is_bigint?(v) == 0
    if __rt_is_double?(v) != 0
      return __bi_f64_to_128_parts(v - 0x0001_0000_0000_0000, hi_slot, unsigned)
    if (v ## u64) > 2
      return __bi_to_u128_parts_impl(ccall_nobox("w_fraction_to_int", v) ## i64, hi_slot, unsigned)
    raw_store_u64(hi_slot, 0, 0)
    return w_to_i64(v)
  bs = __bi_signed_size(v)
  abs_len = bs < 0 ? (0 - bs) : bs
  if abs_len == 0
    raw_store_u64(hi_slot, 0, 0)
    return 0
  bp = __bi_ptr(v)
  lo = raw_load_u64(bp + 16, 0)
  hi = abs_len > 1 ? raw_load_u64(bp + 16, 8) : 0
  if bs < 0
    nlo = 0 - lo
    nhi = (0 - hi) - (lo != 0 ? 1 : 0)
    raw_store_u64(hi_slot, 0, nhi)
    return nlo
  raw_store_u64(hi_slot, 0, hi)
  lo

fn __bi_w_to_i128_parts(v, hi_slot) (i64 i64) i64
  Tungsten.export!("w_to_i128", "i128(i64)")
  __bi_to_u128_parts_impl(v, hi_slot, 0)

fn __bi_w_to_u128_parts(v, hi_slot) (i64 i64) i64
  Tungsten.export!("w_to_u128", "i128(i64)")
  __bi_to_u128_parts_impl(v, hi_slot, 1)

fn w_numeric_to_i64(v) (i64) i64
  Tungsten.export!("w_numeric_to_i64")
  if __rt_is_int?(v) != 0
    return __rt_unbox_int(v)
  if __rt_is_bigint?(v) != 0
    low = w_rt_integer_low_i64(v)
    size = __bi_signed_size(v)
    if size > 1 || size < -1 || (size == 1 && low < 0) || (size == -1 && low >= 0)
      __rt_raise(wvalue_bits("integer is out of range for i64"))
    return low
  if __rt_is_double?(v) != 0
    return (__rt_unbox_f64(v)) ## i64
  w_cast_i64(v)

# The integer a double (given by its bits) stands for, cut toward zero: an
# inline Int, or a BigInt with every digit. NaN and the infinities stand for
# no integer. Compiled code converts doubles below 2^47 itself
# (__w_f64_to_int_fast in compiler/lib/emitter/primitives.w).
fn w_f64_bits_to_int(bits) (i64) i64
  Tungsten.export!("w_f64_bits_to_int")
  exponent = (bits >> 52) & 2047
  if exponent < 1086
    return w_int((raw_bits_to_f64(bits ## u64)) ## i64)
  if exponent == 2047
    __f64_no_integer(bits)
  mantissa = (bits & 0x000F_FFFF_FFFF_FFFF) | 0x0010_0000_0000_0000
  magnitude = w_bit_shl(w_int(mantissa), w_int(exponent - 1075))
  bits < 0 ? w_neg(magnitude) : magnitude

fn w_float_to_int(v) (i64) i64
  Tungsten.export!("w_float_to_int")
  w_f64_bits_to_int(v - 0x0001_0000_0000_0000)

fn __f64_no_integer(bits) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  if w_exception_wants_error() == 0
    return w_raise(0)
  msg = wvalue_bits("cannot convert NaN to an integer")
  if (bits & 0x000F_FFFF_FFFF_FFFF) == 0
    msg = bits < 0 ? wvalue_bits("cannot convert -Infinity to an integer") : wvalue_bits("cannot convert Infinity to an integer")
  w_raise_error_value(wvalue_bits("RangeError"), msg)

# `Int#chr` of a number that is not the codepoint of a character.
fn w_chr_range_error(v) (i64) i64
  Tungsten.export!("w_chr_range_error")
  Tungsten.cold!
  Tungsten.noinline!
  if w_exception_wants_error() == 0
    return w_raise(0)
  w_raise_error_value(wvalue_bits("RangeError"), w_str_concat(w_to_s(v), wvalue_bits(" out of char range")))

# ==============================================================================
# 9. Mutate-in-Place & Dying-Destination Entries (preserve_mostcc i64)
# ==============================================================================

fn __bi_mut_safe?(a) (i64) i64
  Tungsten.alwaysinline!
  if __rt_is_bigint?(a) == 0 || (a & 1) != 0
    return 0
  ba = __bi_ptr(a)
  (raw_load_u8(ba, 1) == 0 && raw_load_i32(ba, 4) != 0) ? 1 : 0

fn __bi_addsub_mut_body(a, b, sub_flag) (i64 i64 i64) i64
  if __bi_mut_safe?(a) != 0 && (__rt_is_int?(b) != 0 || __rt_is_bigint?(b) != 0)
    ba = __bi_ptr(a)
    if __rt_is_bigint?(b) == 0 || __bi_ptr(b) != ba
      sc = stack_alloc(16)
      bl = w_rt_integer_limbs(b, sc, sc + 8)
      blen = raw_load_i32(sc, 8)
      if sub_flag != 0
        blen = 0 - blen
      if blen == 0
        return a
      as = raw_load_i32(ba, 4)
      aneg = as < 0 ? 1 : 0
      bneg = blen < 0 ? 1 : 0
      amag = aneg != 0 ? (0 - as) : as
      bmag = bneg != 0 ? (0 - blen) : blen
      if aneg == bneg
        hi = amag > bmag ? amag : bmag
        if hi + 1 <= raw_load_u32(ba, 8)
          if bmag > amag
            raw_memset(ba + 16 + amag * 8, 0, (bmag - amag) * 8)
          cy = w_rt_bn_add_n(ba + 16, ba + 16, bl, bmag)
          i = bmag
          while cy != 0 && i < hi
            nv = raw_load_u64(ba + 16, i * 8) + 1
            raw_store_u64(ba + 16, i * 8, nv)
            cy = nv == 0 ? 1 : 0
            i += 1
          if cy != 0
            raw_store_u64(ba + 16, hi * 8, 1)
            hi += 1
          raw_store_u32(ba, 4, aneg != 0 ? (0 - hi) : hi)
          return a
      else
        cmp = w_rt_mag_cmp(ba + 16, amag, bl, bmag)
        if cmp == 0
          raw_store_u32(ba, 4, 0)
          return w_rt_bigint_normalize(ba)
        if cmp > 0
          bw = w_rt_bn_sub_n(ba + 16, ba + 16, bl, bmag)
          i = bmag
          while bw != 0 && i < amag
            old = raw_load_u64(ba + 16, i * 8)
            raw_store_u64(ba + 16, i * 8, old - 1)
            bw = old == 0 ? 1 : 0
            i += 1
          while amag > 0 && raw_load_u64(ba + 16, (amag - 1) * 8) == 0
            amag -= 1
          raw_store_u32(ba, 4, aneg != 0 ? (0 - amag) : amag)
          return w_rt_bigint_normalize(ba)
  r = sub_flag != 0 ? w_sub(a, b) : w_add(a, b)
  if r == b
    w_bigint_mark_shared_value(r)
  if __rt_is_bigint?(a) != 0 && (__rt_is_bigint?(r) == 0 || __bi_ptr(r) != __bi_ptr(a)) && (__rt_is_bigint?(b) == 0 || __bi_ptr(b) != __bi_ptr(a))
    w_rt_bigint_release_if_live(__bi_ptr(a))
  r

fn __bi_add_mut_impl(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_add_mut", "preserve_mostcc i64()")
  __bi_addsub_mut_body(a, b, 0)

fn __bi_sub_mut_impl(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_sub_mut", "preserve_mostcc i64()")
  __bi_addsub_mut_body(a, b, 1)

# The ownership pass proved the old accumulator dies at this add.
# Keep the (possibly borrowed) seed and every sign alias immutable.
# The existing latch releases an old allocation only on replacement.
fn w_bigint_loop_add(a, b, seed) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_loop_add")
  Tungsten.alwaysinline!
  if __rt_is_bigint?(a) != 0 && (a & 15) == 0 && __bi_ptr(a) >= 16
    if (__rt_is_int?(seed) != 0 || __rt_is_bigint?(seed) != 0) && __rt_is_int?(b) != 0 && __rt_unbox_int(b) > 0
      ba = __bi_ptr(a)
      n = raw_load_i32(ba, 4)
      # The first batch still borrows the seed. Add the known positive
      # word into a fresh result without redispatching both operands.
      if (seed & -2) == a
        if n >= 2
          r = __bi_alloc_hot_wide(__bi_tls_slot(0), n)
          return w_rt_bigint_add_word_into(ba + 16, n, 0, __rt_unbox_int(b), r)
      elsif raw_load_u16(ba, 0) == 1 && n > 0
        low = raw_load_u64(ba + 16, 0)
        sum = low + __rt_unbox_int(b)
        if __rt_ult64(sum, low) == 0
          raw_store_u64(ba + 16, 0, sum)
          return a
  w_add(a, b)

fn w_bigint_add_small_mut(a, mag) (i64 i64) i64
  Tungsten.export!("w_bigint_add_small_mut")
  # A counted loop supplies the whole positive partial as a raw word.
  # Positive length subsumes the nonzero test in __bi_mut_safe?.
  # Test the inline sign alias and the shared bit before writing.
  if __rt_is_bigint?(a) != 0 && (a & 1) == 0
    ba = __bi_ptr(a)
    as = raw_load_i32(ba, 4)
    if as > 0 && raw_load_u8(ba, 1) == 0
      before = raw_load_u64(ba + 16, 0)
      res = before + mag
      if __rt_ult64(res, before) == 0 && (as > 1 || __rt_ule64(res, 0x7FFF_FFFF_FFFF) == 0)
        raw_store_u64(ba + 16, 0, res)
        return a
  __bi_add_small_fallback(a, mag)

fn __bi_add_small_fallback(a, mag) (i64 i64) i64
  Tungsten.noinline!
  delta = w_rt_bigint_from_u64(mag)
  r = __bi_addsub_mut_body(a, delta, 0)
  # The fallback marks a returned delta shared. Drop our reference
  # when a large partial required a temporary heap word.
  if __rt_is_bigint?(delta) != 0
    w_rt_bigint_release_if_live(__bi_ptr(delta))
  r

fn w_bigint_sub_small_mut(a, mag) (i64 i64) i64
  Tungsten.export!("w_bigint_sub_small_mut")
  if (mag == 1 || mag == 2) && __bi_mut_safe?(a) != 0
    ba = __bi_ptr(a)
    as = raw_load_i32(ba, 4)
    if as > 0
      before = raw_load_u64(ba + 16, 0)
      if __rt_ult64(before, mag) == 0
        res = before - mag
        if as > 1 || __rt_ule64(res, 0x7FFF_FFFF_FFFF) == 0
          raw_store_u64(ba + 16, 0, res)
          return a
  __bi_addsub_mut_body(a, w_rt_bigint_from_u64(mag), 1)

fn __bi_mul_mut_impl(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_mul_mut", "preserve_mostcc i64()")
  if __bi_mut_safe?(a) != 0 && __rt_is_int?(b) != 0
    ib = __rt_unbox_int(b)
    if ib == 1
      return a
    ba = __bi_ptr(a)
    if ib != 0
      as = raw_load_i32(ba, 4)
      aneg = as < 0 ? 1 : 0
      amag = aneg != 0 ? (0 - as) : as
      if amag + 1 <= raw_load_u32(ba, 8)
        bneg = ib < 0 ? 1 : 0
        w = bneg != 0 ? (0 - ib) : ib
        cy = w_rt_bn_mul_1(ba + 16, ba + 16, amag, w)
        if cy != 0
          raw_store_u64(ba + 16, amag * 8, cy)
          amag += 1
        raw_store_u32(ba, 4, aneg != bneg ? (0 - amag) : amag)
        return a
  r = w_mul(a, b)
  if r == b
    w_bigint_mark_shared_value(r)
  if __rt_is_bigint?(a) != 0 && (__rt_is_bigint?(r) == 0 || __bi_ptr(r) != __bi_ptr(a)) && (__rt_is_bigint?(b) == 0 || __bi_ptr(b) != __bi_ptr(a))
    w_rt_bigint_release_if_live(__bi_ptr(a))
  r

fn __bi_div_mut_impl(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_div_mut", "preserve_mostcc i64()")
  r = w_div(a, b)
  if r == b
    w_bigint_mark_shared_value(r)
  if __rt_is_bigint?(a) != 0 && (__rt_is_bigint?(r) == 0 || __bi_ptr(r) != __bi_ptr(a)) && (__rt_is_bigint?(b) == 0 || __bi_ptr(b) != __bi_ptr(a))
    w_rt_bigint_release_if_live(__bi_ptr(a))
  r

fn __bi_mod_mut_impl(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_mod_mut", "preserve_mostcc i64()")
  r = w_mod(a, b)
  if r == b
    w_bigint_mark_shared_value(r)
  if __rt_is_bigint?(a) != 0 && (__rt_is_bigint?(r) == 0 || __bi_ptr(r) != __bi_ptr(a)) && (__rt_is_bigint?(b) == 0 || __bi_ptr(b) != __bi_ptr(a))
    w_rt_bigint_release_if_live(__bi_ptr(a))
  r

fn __bi_and_mut_impl(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_and_mut", "preserve_mostcc i64()")
  r = w_bit_and(a, b)
  if r == b
    w_bigint_mark_shared_value(r)
  if __rt_is_bigint?(a) != 0 && (__rt_is_bigint?(r) == 0 || __bi_ptr(r) != __bi_ptr(a)) && (__rt_is_bigint?(b) == 0 || __bi_ptr(b) != __bi_ptr(a))
    w_rt_bigint_release_if_live(__bi_ptr(a))
  r

fn __bi_or_mut_impl(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_or_mut", "preserve_mostcc i64()")
  r = w_bit_or(a, b)
  if r == b
    w_bigint_mark_shared_value(r)
  if __rt_is_bigint?(a) != 0 && (__rt_is_bigint?(r) == 0 || __bi_ptr(r) != __bi_ptr(a)) && (__rt_is_bigint?(b) == 0 || __bi_ptr(b) != __bi_ptr(a))
    w_rt_bigint_release_if_live(__bi_ptr(a))
  r

fn __bi_xor_mut_impl(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_xor_mut", "preserve_mostcc i64()")
  r = w_bit_xor(a, b)
  if r == b
    w_bigint_mark_shared_value(r)
  if __rt_is_bigint?(a) != 0 && (__rt_is_bigint?(r) == 0 || __bi_ptr(r) != __bi_ptr(a)) && (__rt_is_bigint?(b) == 0 || __bi_ptr(b) != __bi_ptr(a))
    w_rt_bigint_release_if_live(__bi_ptr(a))
  r

fn __bi_shl_mut_impl(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_shl_mut", "preserve_mostcc i64()")
  r = w_bit_shl(a, b)
  if r == b
    w_bigint_mark_shared_value(r)
  if __rt_is_bigint?(a) != 0 && (__rt_is_bigint?(r) == 0 || __bi_ptr(r) != __bi_ptr(a)) && (__rt_is_bigint?(b) == 0 || __bi_ptr(b) != __bi_ptr(a))
    w_rt_bigint_release_if_live(__bi_ptr(a))
  r

fn __bi_shr_mut_impl(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_shr_mut", "preserve_mostcc i64()")
  r = w_bit_shr(a, b)
  if r == b
    w_bigint_mark_shared_value(r)
  if __rt_is_bigint?(a) != 0 && (__rt_is_bigint?(r) == 0 || __bi_ptr(r) != __bi_ptr(a)) && (__rt_is_bigint?(b) == 0 || __bi_ptr(b) != __bi_ptr(a))
    w_rt_bigint_release_if_live(__bi_ptr(a))
  r

fn __bi_mod_pow2_mut_impl(a, bits) (i64 i64) i64
  Tungsten.export!("w_bigint_mod_pow2_mut", "preserve_mostcc i64()")
  __bi_mod_pow2_impl(a, bits, 1)

fn __bi_div_pow2_mut_impl(a, bits) (i64 i64) i64
  Tungsten.export!("w_bigint_div_pow2_mut", "preserve_mostcc i64()")
  __bi_div_pow2_impl(a, bits, 1)

fn __bi_add_mod_pow2_mut_impl(a, b, bits) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_add_mod_pow2_mut", "preserve_mostcc i64()")
  s = __bi_addsub_mut_body(a, b, 0)
  __bi_mod_pow2_impl(s, bits, 1)

fn __bi_linear_mut_body(a, x, word, sub_flag) (i64 i64 i64 i64) i64
  prod = w_mul(x, word)
  prod_owned = (__rt_is_bigint?(prod) != 0 && prod != x && prod != word) ? 1 : 0
  res = __bi_addsub_mut_body(a, prod, sub_flag)
  if prod_owned != 0
    if res == prod
      bp = __bi_ptr(prod)
      sh = raw_load_u8(bp, 1)
      if sh != 0 && sh != 255
        raw_store_u8(bp, 1, sh - 1)
    else
      w_rt_bigint_release_if_live(__bi_ptr(prod))
  res

fn __bi_addmul_mut_impl(a, x, word) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_addmul_mut", "preserve_mostcc i64()")
  __bi_linear_mut_body(a, x, word, 0)

fn __bi_submul_mut_impl(a, x, word) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_submul_mut", "preserve_mostcc i64()")
  __bi_linear_mut_body(a, x, word, 1)

fn w_bigint_add_dest(dest, x, y) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_add_dest")
  if __bi_mut_safe?(dest) != 0
    bd = __bi_ptr(dest)
    if __rt_is_bigint?(y) == 0 || __bi_ptr(y) != bd
      sc = stack_alloc(32)
      xp = w_rt_integer_limbs(x, sc, sc + 16)
      yp = w_rt_integer_limbs(y, sc + 8, sc + 20)
      xl = raw_load_i32(sc, 16)
      yl = raw_load_i32(sc, 20)
      if xl > 0 && yl > 0
        lo = xl < yl ? xl : yl
        hi = xl < yl ? yl : xl
        lop = xl < yl ? xp : yp
        hip = xl < yl ? yp : xp
        if hi + 1 <= raw_load_u32(bd, 8)
          cy = w_rt_bn_add_n(bd + 16, lop, hip, lo)
          if bd + 16 != hip && lo < hi
            raw_memmove(bd + 16 + lo * 8, hip + lo * 8, (hi - lo) * 8)
          i = lo
          while cy != 0 && i < hi
            nv = raw_load_u64(bd + 16, i * 8) + 1
            raw_store_u64(bd + 16, i * 8, nv)
            cy = nv == 0 ? 1 : 0
            i += 1
          if cy != 0
            raw_store_u64(bd + 16, hi * 8, 1)
            raw_store_u32(bd, 4, hi + 1)
          else
            raw_store_u32(bd, 4, hi)
          return dest
  bigint_add_any(x, y)

fn w_bigint_sub_dest(dest, x, y) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_sub_dest")
  bigint_sub_any(x, y)

fn __bi_word_dest_fallback(dead, a, b, r) (i64 i64 i64 i64) i64
  if (r == a || r == b) && __rt_is_bigint?(r) != 0
    __bi_mark_shared_ptr(__bi_ptr(r))
  if __rt_is_bigint?(dead) != 0
    bd = __bi_ptr(dead)
    if (__rt_is_bigint?(a) == 0 || __bi_ptr(a) != bd) && (__rt_is_bigint?(b) == 0 || __bi_ptr(b) != bd) && (__rt_is_bigint?(r) == 0 || __bi_ptr(r) != bd)
      w_rt_bigint_release_if_live(bd)
  r

fn __bi_add_word_dest_impl(dead, a, b) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_add_word_dest", "preserve_mostcc i64()")
  __bi_word_dest_fallback(dead, a, b, w_add(a, b))

fn __bi_sub_word_dest_impl(dead, a, b) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_sub_word_dest", "preserve_mostcc i64()")
  __bi_word_dest_fallback(dead, a, b, w_sub(a, b))

fn __bi_mul_word_dest_impl(dead, a, b) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_mul_word_dest", "preserve_mostcc i64()")
  __bi_word_dest_fallback(dead, a, b, w_mul(a, b))

# ==============================================================================
# 10. Polymorphic Operators (w_add, w_sub, w_mul, w_div, w_mod, w_pow, w_neg)
# ==============================================================================

fn __bi_both_ints?(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  (((a ^ (0xFFFA_0000_0000_0000 ## i64)) | (b ^ (0xFFFA_0000_0000_0000 ## i64))) & (0xFFFF_0000_0000_0000 ## i64)) == 0 ? 1 : 0

fn __bi_both_integers_any?(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  ((__rt_is_int?(a) != 0 || __rt_is_bigint?(a) != 0) && (__rt_is_int?(b) != 0 || __rt_is_bigint?(b) != 0)) ? 1 : 0

fn __bi_box_int_checked(v) (i64) i64
  Tungsten.alwaysinline!
  w_int(v)

# An Int, a Float, a BigInt or a packed or boxed domain number.
fn __bi_number?(v) (i64) i64
  Tungsten.alwaysinline!
  if __rt_is_double?(v) != 0 || __rt_is_int?(v) != 0 || __rt_is_bigint?(v) != 0
    return 1
  ((v ## u64) >> 48) == 0xFFFD || (__rt_is_obj?(v) != 0 && (v & 15) == 15) ? 1 : 0

fn __bi_num_to_f64_any(v) (i64) f64
  if __rt_is_double?(v) != 0
    return __rt_unbox_f64(v)
  if __rt_is_int?(v) != 0
    return (__rt_unbox_int(v)) ## f64
  if __rt_is_bigint?(v) != 0
    return w_bigint_to_double_extern(v)
  raw_bits_to_f64((ccall_nobox("w_rt_as_numeric_double_bits", v) ## i64) ## u64)

fn __bi_fmod_f64_bits(xb, yb) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %x = bitcast i64 %xb to double
      %y = bitcast i64 %yb to double
      %r = frem double %x, %y
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __bi_fmod_f64(x, y) (f64 f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__bi_fmod_f64_bits(raw_f64_to_bits(x) ## i64, raw_f64_to_bits(y) ## i64) ## u64)

fn __bi_pow_f64_bits(xb, yb) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %x = bitcast i64 %xb to double
      %y = bitcast i64 %yb to double
      %r = call double @pow(double %x, double %y)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __bi_pow_f64(x, y) (f64 f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__bi_pow_f64_bits(raw_f64_to_bits(x) ## i64, raw_f64_to_bits(y) ## i64) ## u64)

fn __bi_has_domain_operand?(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  ta = (a ## u64) >> 48
  tb = (b ## u64) >> 48
  if ta == 0xFFFD || tb == 0xFFFD || ta == 0xFFFF || tb == 0xFFFF || ta == 0xFFFE || tb == 0xFFFE
    return 1
  if (__rt_is_obj?(a) != 0 && (a & 15) == 15) || (__rt_is_obj?(b) != 0 && (b & 15) == 15)
    return 1
  0

fn __bi_call_method_1(recv, op_wv, arg) (i64 i64 i64) i64
  arg_slot = stack_alloc(8)
  raw_store_u64(arg_slot, 0, arg)
  w_method_call_fast(recv, op_wv, arg_slot, 1)

# `+` on two values that do not add, named by their types.
fn __add_type_error(a, b, a_str, b_str) (i64 i64 i64 i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  if w_exception_wants_error() == 0
    return w_raise(0)
  msg = 0 ## i64
  if a_str != 0
    msg = w_str_concat(w_str_concat(wvalue_bits("no implicit conversion of "), w_type_name(b)), wvalue_bits(" into String"))
  elsif b_str != 0
    msg = w_str_concat(wvalue_bits("String can't be coerced into "), w_type_name(a))
  else
    msg = w_str_concat(w_str_concat(wvalue_bits("cannot add "), w_type_name(a)), w_str_concat(wvalue_bits(" and "), w_type_name(b)))
  w_raise_error_value(wvalue_bits("TypeError"), msg)

# The other operators, on values that are no numbers.
fn __op_type_error(verb, a, joint, b) (i64 i64 i64 i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  if w_exception_wants_error() == 0
    return w_raise(0)
  msg = w_str_concat(verb, w_type_name(a))
  if joint != 0
    msg = w_str_concat(msg, w_str_concat(joint, w_type_name(b)))
  w_raise_error_value(wvalue_bits("TypeError"), msg)

# `r / 2` of a range in a variable: every second value, as `(1..9) / 2` gives.
fn __bi_range_steps(r, step_v) (i64 i64) i64
  Tungsten.noinline!
  step = __rt_unbox_int(step_v)
  if step <= 0
    __rt_raise(wvalue_bits("range step must be positive"))
  cur = (r >> 41) & 1
  stop = (r >> 1) & 0xFF_FFFF_FFFF
  if ((r >> 42) & 1) != 0
    cur = (r << 22) >> 44
    stop = (r << 42) >> 43
  if (r & 1) != 0
    stop -= 1
  out = ccall_nobox("w_array_new_empty") ## i64
  while cur <= stop
    ccall_nobox("w_array_push", out, w_int(cur))
    cur += step
  out

fn w_add(a, b) (i64 i64) i64
  Tungsten.export!("w_add")
  if __bi_both_ints?(a, b) != 0
    return __bi_box_int_checked(__rt_unbox_int(a) + __rt_unbox_int(b))
  if __rt_is_double?(a) != 0 && __rt_is_double?(b) != 0
    return __rt_box_f64(__rt_unbox_f64(a) + __rt_unbox_f64(b))
  if __bi_both_integers_any?(a, b) != 0
    return bigint_add_any(a, b)
  a_str = (__rt_is_string?(a) != 0 || __rt_is_rope?(a) != 0) ? 1 : 0
  b_str = (__rt_is_string?(b) != 0 || __rt_is_rope?(b) != 0) ? 1 : 0
  if a_str != 0 && b_str != 0
    return w_str_concat(a, b)
  if __rt_is_array?(a) != 0
    if __rt_is_array?(b) != 0
      return ccall_nobox("w_array_concat", a, b) ## i64
    if __rt_is_int?(b) != 0 || __rt_is_double?(b) != 0 || __rt_is_bigint?(b) != 0
      return ccall_nobox("w_array_add_elem", a, b) ## i64
  if __rt_is_strbuf?(a) != 0
    return w_strbuf_append(a, w_to_s(b))
  if __bi_has_domain_operand?(a, b) != 0
    r_dom = ccall_nobox("w_rt_domain_binop", 0, a, b) ## i64
    if r_dom != 4
      return r_dom
  if __rt_is_double?(a) != 0 || __rt_is_double?(b) != 0
    if (__rt_is_double?(a) != 0 || __rt_is_int?(a) != 0 || __rt_is_bigint?(a) != 0) && (__rt_is_double?(b) != 0 || __rt_is_int?(b) != 0 || __rt_is_bigint?(b) != 0)
      return __rt_box_f64(__bi_num_to_f64_any(a) + __bi_num_to_f64_any(b))
  if a_str != 0 || b_str != 0
    a_char = (((a ## u64) & 0xFFFF_C000_0000_0000) == 0xFFFC_C000_0000_0000) ? 1 : 0
    b_char = (((b ## u64) & 0xFFFF_C000_0000_0000) == 0xFFFC_C000_0000_0000) ? 1 : 0
    if (a_str != 0 || a_char != 0) && (b_str != 0 || b_char != 0)
      return w_str_concat(a_str != 0 ? a : w_to_s(a), b_str != 0 ? b : w_to_s(b))
    if a_str != 0 || (__rt_is_obj?(a) == 0 || (a & 15) != 4)
      __add_type_error(a, b, a_str, b_str)
  if (((a ## u64) >> 48) == 0xFFF8) && __rt_is_int?(b) != 0
    ms = (((a << 16) >> 16) + __rt_unbox_int(b)) & 0xFFFF_FFFF_FFFF
    return (0xFFF8_0000_0000_0000 ## i64) | ms
  if __rt_is_int?(a) != 0 && (((b ## u64) >> 48) == 0xFFF8)
    ms = (__rt_unbox_int(a) + ((b << 16) >> 16)) & 0xFFFF_FFFF_FFFF
    return (0xFFF8_0000_0000_0000 ## i64) | ms
  if (((a ## u64) >> 48) == 0xFFF8)
    return __bi_call_method_1(a, wvalue_bits("+"), b)
  if (((b ## u64) >> 48) == 0xFFF8)
    return __bi_call_method_1(b, wvalue_bits("+"), a)
  if (((a ## u64) & 0xFFFF_C000_0000_0000) == 0xFFFC_C000_0000_0000) && __rt_is_int?(b) != 0
    cp = ((((a ## u64) >> 25) & 0x1F_FFFF) + __rt_unbox_int(b)) & 0x1F_FFFF
    return __rt_box_char(cp)
  if __rt_is_int?(a) != 0 && (((b ## u64) & 0xFFFF_C000_0000_0000) == 0xFFFC_C000_0000_0000)
    cp = (__rt_unbox_int(a) + (((b ## u64) >> 25) & 0x1F_FFFF)) & 0x1F_FFFF
    return __rt_box_char(cp)
  if __rt_is_obj?(a) != 0 && (a & 15) == 4
    return __bi_call_method_1(a, wvalue_bits("+"), b)
  if __rt_is_obj?(b) != 0 && (b & 15) == 4
    return __bi_call_method_1(b, wvalue_bits("+"), a)
  __add_type_error(a, b, 0, 0)

fn w_sub(a, b) (i64 i64) i64
  Tungsten.export!("w_sub")
  if __bi_both_ints?(a, b) != 0
    return __bi_box_int_checked(__rt_unbox_int(a) - __rt_unbox_int(b))
  if __rt_is_double?(a) != 0 && __rt_is_double?(b) != 0
    return __rt_box_f64(__rt_unbox_f64(a) - __rt_unbox_f64(b))
  if __bi_both_integers_any?(a, b) != 0
    return bigint_sub_any(a, b)
  if __rt_is_array?(a) != 0 && (__rt_is_int?(b) != 0 || __rt_is_double?(b) != 0 || __rt_is_bigint?(b) != 0)
    return ccall_nobox("w_array_sub_elem", a, b) ## i64
  if __bi_has_domain_operand?(a, b) != 0
    r_dom = ccall_nobox("w_rt_domain_binop", 1, a, b) ## i64
    if r_dom != 4
      return r_dom
  if __rt_is_obj?(a) != 0 && (a & 15) == 4
    return __bi_call_method_1(a, wvalue_bits("-"), b)
  if (__rt_is_double?(a) != 0 && __bi_number?(b) != 0) || (__rt_is_double?(b) != 0 && __bi_number?(a) != 0)
    return __rt_box_f64(__bi_num_to_f64_any(a) - __bi_num_to_f64_any(b))
  a_char = (((a ## u64) & 0xFFFF_C000_0000_0000) == 0xFFFC_C000_0000_0000) ? 1 : 0
  b_char = (((b ## u64) & 0xFFFF_C000_0000_0000) == 0xFFFC_C000_0000_0000) ? 1 : 0
  if a_char != 0 && b_char != 0
    return w_int((((a ## u64) >> 25) & 0x1F_FFFF) - (((b ## u64) >> 25) & 0x1F_FFFF))
  if a_char != 0 && __rt_is_int?(b) != 0
    return __rt_box_char(((((a ## u64) >> 25) & 0x1F_FFFF) - __rt_unbox_int(b)) & 0x1F_FFFF)
  if (((a ## u64) >> 48) == 0xFFF8) && (((b ## u64) >> 48) == 0xFFF8)
    diff_ms = ((a << 16) >> 16) - ((b << 16) >> 16)
    return ccall_nobox("w_duration_ns", diff_ms * 1000000) ## i64
  if (((a ## u64) >> 48) == 0xFFF8) && __rt_is_int?(b) != 0
    ms = (((a << 16) >> 16) - __rt_unbox_int(b)) & 0xFFFF_FFFF_FFFF
    return (0xFFF8_0000_0000_0000 ## i64) | ms
  if (((a ## u64) >> 48) == 0xFFF8)
    return __bi_call_method_1(a, wvalue_bits("-"), b)
  __op_type_error(wvalue_bits("cannot subtract "), b, wvalue_bits(" from "), a)

fn w_mul(a, b) (i64 i64) i64
  Tungsten.export!("w_mul")
  if __bi_both_ints?(a, b) != 0
    p = ((__rt_unbox_int(a)) ## i128) * ((__rt_unbox_int(b)) ## i128)
    if p >= (-0x8000_0000_0000 ## i128) && p <= (0x7FFF_FFFF_FFFF ## i128)
      return __rt_box_int((p ## u128) ## i64)
    return w_bigint_from_i128_parts((p ## u128) ## i64, (p >> 64) ## i64)
  if __rt_is_double?(a) != 0 && __rt_is_double?(b) != 0
    return __rt_box_f64(__rt_unbox_f64(a) * __rt_unbox_f64(b))
  if __bi_both_integers_any?(a, b) != 0
    return bigint_mul_any(a, b)
  if __rt_is_array?(a) != 0 && (__rt_is_int?(b) != 0 || __rt_is_double?(b) != 0 || __rt_is_bigint?(b) != 0)
    return ccall_nobox("w_array_mul_elem", a, b) ## i64
  if __bi_has_domain_operand?(a, b) != 0
    r_dom = ccall_nobox("w_rt_domain_binop", 2, a, b) ## i64
    if r_dom != 4
      return r_dom
  if __rt_is_obj?(a) != 0 && (a & 15) == 4
    return __bi_call_method_1(a, wvalue_bits("*"), b)
  if (__rt_is_double?(a) != 0 && __bi_number?(b) != 0) || (__rt_is_double?(b) != 0 && __bi_number?(a) != 0)
    return __rt_box_f64(__bi_num_to_f64_any(a) * __bi_num_to_f64_any(b))
  # Concatenation can produce a rope. Repeat already flattens it, just
  # as it does for statically typed String multiplication.
  if __rt_is_int?(b) != 0 && (__rt_is_stringy?(a) != 0 || __rt_is_rope?(a) != 0)
    return w_string_repeat(a, b)
  if __rt_is_int?(b) != 0 && ((a ## u64) & 0xFFFF_C000_0000_0000) == 0xFFFC_C000_0000_0000
    return w_string_repeat(w_to_s(a), b)
  __op_type_error(wvalue_bits("cannot multiply "), a, wvalue_bits(" by "), b)

fn w_div(a, b) (i64 i64) i64
  Tungsten.export!("w_div")
  if __bi_both_ints?(a, b) != 0
    bv = __rt_unbox_int(b)
    if bv == 0
      w_zero_division()
    return __bi_box_int_checked(__rt_unbox_int(a) / bv)
  if __rt_is_double?(a) != 0 && __rt_is_double?(b) != 0
    return __rt_box_f64(__rt_unbox_f64(a) / __rt_unbox_f64(b))
  if __rt_is_array?(a) != 0 && (__rt_is_int?(b) != 0 || __rt_is_double?(b) != 0 || __rt_is_bigint?(b) != 0)
    return ccall_nobox("w_array_div_elem", a, b) ## i64
  if __bi_has_domain_operand?(a, b) != 0
    r_dom = ccall_nobox("w_rt_domain_binop", 3, a, b) ## i64
    if r_dom != 4
      return r_dom
  if __rt_is_obj?(a) != 0 && (a & 15) == 4
    return __bi_call_method_1(a, wvalue_bits("/"), b)
  if (__rt_is_double?(a) != 0 && __bi_number?(b) != 0) || (__rt_is_double?(b) != 0 && __bi_number?(a) != 0)
    return __rt_box_f64(__bi_num_to_f64_any(a) / __bi_num_to_f64_any(b))
  if __bi_both_integers_any?(a, b) != 0
    return w_bigint_div(a, b)
  if __rt_is_int?(b) != 0 && ((a ## u64) >> 43) == 0x1F_FFDF
    return __bi_range_steps(a, b)
  __op_type_error(wvalue_bits("cannot divide "), a, wvalue_bits(" by "), b)

fn __bi_string_format(fmt_v, arg_v) (i64 i64) i64
  sc = stack_alloc(48)
  f = __rt_is_rope?(fmt_v) != 0 ? w_rope_flatten(fmt_v) : fmt_v
  __rt_str_data_into(f, sc, sc + 8, sc + 16)
  fmt = raw_load_u64(sc, 8)
  fmt_len = raw_load_u64(sc, 16)
  is_arr = __rt_is_array?(arg_v)
  arr_p = is_arr != 0 ? __rt_as_array(arg_v) : 0
  cap = fmt_len + 32
  out = raw_malloc(cap + 1)
  olen = 0
  arg_idx = 0
  i = 0
  while i < fmt_len
    ch = raw_load_u8(fmt, i)
    if ch != 37 || i + 1 >= fmt_len
      if olen + 2 > cap
        cap = cap * 2
        out = raw_realloc(out, cap + 1)
      raw_store_u8(out, olen, ch)
      olen += 1
      i += 1
    else
      spec = raw_load_u8(fmt, i + 1)
      i += 2
      if spec == 37
        if olen + 2 > cap
          cap = cap * 2
          out = raw_realloc(out, cap + 1)
        raw_store_u8(out, olen, 37)
        olen += 1
      elsif spec == 115 || spec == 100 || spec == 105
        val = arg_v
        if is_arr != 0
          if arg_idx >= raw_load_i64(arr_p, 0)
            w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("not enough arguments for string format")))
          val = ccall_nobox("w_array_get_i64", arg_v, arg_idx) ## i64
        elsif arg_idx > 0
          w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("not enough arguments for string format")))
        arg_idx += 1
        ren = w_to_s(val)
        if __rt_is_rope?(ren) != 0
          ren = w_rope_flatten(ren)
        __rt_str_data_into(ren, sc + 24, sc + 32, sc + 40)
        vp = raw_load_u64(sc, 32)
        vl = raw_load_u64(sc, 40)
        if olen + vl + 1 > cap
          while olen + vl + 1 > cap
            cap = cap * 2
          out = raw_realloc(out, cap + 1)
        if vl > 0
          raw_memcpy(out + olen, vp, vl)
          olen += vl
      else
        if olen + 3 > cap
          cap = cap * 2
          out = raw_realloc(out, cap + 1)
        raw_store_u8(out, olen, 37)
        raw_store_u8(out, olen + 1, spec)
        olen += 2
  raw_store_u8(out, olen, 0)
  ccall_nobox("w_rt_string_take", out, olen) ## i64

fn w_mod(a, b) (i64 i64) i64
  Tungsten.export!("w_mod")
  if __bi_both_ints?(a, b) != 0
    bv = __rt_unbox_int(b)
    if bv == 0
      w_zero_division()
    return __bi_box_int_checked(__rt_unbox_int(a) % bv)
  if __rt_is_double?(a) != 0 && __rt_is_double?(b) != 0
    return __rt_box_f64(__bi_fmod_f64(__rt_unbox_f64(a), __rt_unbox_f64(b)))
  if __rt_is_string?(a) != 0 || __rt_is_rope?(a) != 0
    return __bi_string_format(a, b)
  if __rt_is_obj?(a) != 0 && (a & 15) == 4
    return __bi_call_method_1(a, wvalue_bits("%"), b)
  if (__rt_is_double?(a) != 0 && __bi_number?(b) != 0) || (__rt_is_double?(b) != 0 && __bi_number?(a) != 0)
    return __rt_box_f64(__bi_fmod_f64(__bi_num_to_f64_any(a), __bi_num_to_f64_any(b)))
  if __bi_has_domain_operand?(a, b) != 0
    r_dom = ccall_nobox("w_rt_domain_binop", 4, a, b) ## i64
    if r_dom != 4
      return r_dom
  if __bi_both_integers_any?(a, b) != 0
    return w_bigint_mod(a, b)
  __op_type_error(wvalue_bits("cannot take the remainder of "), a, wvalue_bits(" by "), b)

# Exponentiation has already resolved numeric dispatch. Two heap
# operands can bypass the generic multiply and its immediate scratch.
# Keep the mixed and potentially demoted cases on the checked path.
fn __bi_pow_product(a, b) (i64 i64) i64
  Tungsten.noinline!
  if __rt_is_bigint?(a) != 0 && __rt_is_bigint?(b) != 0
    return w_bigint_mul_builtin_exact(a, b)
  w_mul(a, b)

# For exponents 3..5 there are at most two intermediate magnitudes.
# Keep them in disjoint stack ranges. Each normalized product loses at
# most one leading word. With n >= 2 the final result cannot demote.
fn __bi_pow_short(a, n, neg, e) (i64 i64 i64 i64) i64
  Tungsten.noinline!
  square = stack_alloc(768)
  __bi_sqr_school(square, a, n)
  sn = 2 * n
  if raw_load_u64(square, (sn - 1) * 8) == 0
    sn -= 1
  factor = square
  if e == 5
    factor = square + 256
    __bi_sqr_school(factor, square, sn)
    sn *= 2
    if raw_load_u64(factor, (sn - 1) * 8) == 0
      sn -= 1
  len = e == 4 ? 2 * sn : sn + n
  r = __bi_alloc_hot_wide(__bi_tls_slot(0), len)
  if e == 4
    __bi_sqr_school(r + 16, square, sn)
  else
    __bi_mul_ordered(r + 16, factor, sn, a, n)
  if raw_load_u64(r + 16, (len - 1) * 8) == 0
    len -= 1
  raw_store_u32(r, 4, neg != 0 && e != 4 ? (0 - len) : len)
  __bi_box(r)

fn w_pow(base, ex) (i64 i64) i64
  Tungsten.export!("w_pow")
  if __rt_is_int?(ex) != 0
    e = __rt_unbox_int(ex)
    if __bi_has_domain_operand?(base, ex) != 0
      r_dom = ccall_nobox("w_rt_domain_pow", base, ex) ## i64
      if r_dom != 4
        return r_dom
    if e >= 0 && (__rt_is_int?(base) != 0 || __rt_is_bigint?(base) != 0)
      if e == 0
        return __rt_box_int(1)
      if e == 1
        return w_bigint_mark_shared_value(base)
      if e >= 3 && e <= 5 && __rt_is_bigint?(base) != 0
        signed_n = __bi_signed_size(base)
        n = signed_n < 0 ? (0 - signed_n) : signed_n
        # At most 32 words for the square and 64 for the fourth power.
        if n >= 2 && n <= 16
          return __bi_pow_short(__bi_ptr(base) + 16, n, signed_n < 0 ? 1 : 0, e)
      m = e ## u64
      factor = base
      while (m & 1) == 0
        nxt = __bi_pow_product(factor, factor)
        if factor != base && __rt_is_bigint?(factor) != 0
          w_rt_bigint_release_if_live(__bi_ptr(factor))
        factor = nxt
        m = m >> 1
      result = factor
      m = m >> 1
      while m != 0
        nxt = __bi_pow_product(factor, factor)
        if factor != base && factor != result && __rt_is_bigint?(factor) != 0
          w_rt_bigint_release_if_live(__bi_ptr(factor))
        factor = nxt
        if (m & 1) != 0
          merged = __bi_pow_product(result, factor)
          if result != base && result != factor && __rt_is_bigint?(result) != 0
            w_rt_bigint_release_if_live(__bi_ptr(result))
          result = merged
        m = m >> 1
      if factor != result && factor != base && __rt_is_bigint?(factor) != 0
        w_rt_bigint_release_if_live(__bi_ptr(factor))
      return result
  if __rt_is_obj?(base) != 0 && (base & 15) == 4
    return __bi_call_method_1(base, wvalue_bits("**"), ex)
  __rt_box_f64(__bi_pow_f64(__bi_num_to_f64_any(base), __bi_num_to_f64_any(ex)))

fn w_bigint_compare_c(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_compare_c")
  c = w_rt_bigint_compare(a, b)
  __rt_box_int(c < 0 ? -1 : (c > 0 ? 1 : 0))

fn w_neg(v) (i64) i64
  Tungsten.export!("w_neg")
  if __rt_is_bigint?(v) != 0
    __bi_mark_shared_ptr(__bi_ptr(v))
    return v ^ 1
  if __rt_is_int?(v) != 0
    return __bi_box_int_checked(0 - __rt_unbox_int(v))
  if __rt_is_double?(v) != 0
    # From -0.0, so that the negation of 0.0 is -0.0.
    return __rt_box_f64(raw_bits_to_f64(0x8000_0000_0000_0000 ## u64) - __rt_unbox_f64(v))
  if __bi_has_domain_operand?(v, v) != 0
    r_dom = ccall_nobox("w_rt_domain_neg", v) ## i64
    if r_dom != 4
      return r_dom
  if __rt_is_obj?(v) != 0 && (v & 15) == 4
    return w_method_call_fast(v, wvalue_bits("-@"), 0, 0)
  __op_type_error(wvalue_bits("cannot negate "), v, 0, 0)
