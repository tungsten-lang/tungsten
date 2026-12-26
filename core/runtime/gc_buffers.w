# Optional storage for the collector, boxed arrays and closure state. Only
# a caller with known ownership may pass a pointer to these routines. Native
# extensions and raw_malloc keep the platform ABI. The allocator lock is
# innermost, and the locked code never calls back into GC or user code.
#
# Each 64 KiB slab holds a single size class. Only non-full slabs are
# linked. A block has a 16-byte prefix (slab pointer, requested bytes).
# The last release unmaps the slab. Larger blocks get a private mapping.

+ WGcBufferPool
  - data (raw)
    u8[64] lock
    u64[8] available
    u64 mapped
    u64 peak
    u64 payload
    u64 blocks
    u64 maps
    u64 unmaps

+ WGcBufferSlab
  - data (raw)
    u64 bytes
    u64 bucket
    u64 prev
    u64 next_ptr
    u64 live
    u64 recycled
    u64 cursor
    u64 stride

fn __gc_mapped_requested() i64
  # Read TUNGSTEN_GC_MAPPED once before publishing the collector state.
  # The heap guard checks blocks from malloc, so it takes precedence.
  if __guard_state() != 0
    return 0
  key = stack_alloc(24)
  raw_store_u64(key, 0x4E455453474E5554)
  raw_store_u64(key, 8, 0x5050414D5F43475F)
  raw_store_u64(key, 16, 0x4445)
  val = getenv(key)
  val != 0 && raw_load_u8(val, 0) == 49 && raw_load_u8(val, 1) == 0 ? 1 : 0

fn __gc_buffer_link(owner, page, bucket) (i64, i64, i64) i64
  Tungsten.inline!
  pool = WGcBufferPool.at(owner)
  slab = WGcBufferSlab.at(page)
  head = pool$available[bucket] ## i64
  slab$prev = 0
  slab$next_ptr = head ## u64
  if head != 0
    WGcBufferSlab.at(head)$prev = page ## u64
  pool$available[bucket] = page ## u64
  0

fn __gc_buffer_unlink(owner, page) (i64, i64) i64
  Tungsten.inline!
  slab = WGcBufferSlab.at(page)
  before = slab$prev ## i64
  after = slab$next_ptr ## i64
  if before == 0
    pool = WGcBufferPool.at(owner)
    pool$available[slab$bucket ## i64] = after ## u64
  else
    WGcBufferSlab.at(before)$next_ptr = after ## u64
  if after != 0
    WGcBufferSlab.at(after)$prev = before ## u64
  0

fn __gc_mapped_alloc(owner, bytes, clear) (i64, i64, bool) i64
  Tungsten.noinline!
  if bytes < 0 || bytes > 0x7FFF_FFFF_FFFE_0000
    abort()
  bucket = 0
  stride = 32
  while bucket < 8 && stride < bytes + 16
    bucket += 1
    stride = stride << 1
  pool = WGcBufferPool.at(owner)
  pthread_mutex_lock(owner)
  page = 0 ## i64
  if bucket < 8
    page = pool$available[bucket] ## i64
  if page == 0
    span = bucket < 8 ? 65536 : ((bytes + 80 + 65535) & -65536)
    page = __slab_mmap_anon_rw(span)
    # All payload addresses must fit the native tag and radix key.
    if page <= 0 || page > 0x1_0000_0000_0000 - span
      pthread_mutex_unlock(owner)
      # Do not fall back to a foreign allocator or continue with missing
      # mark metadata. Collection may already own the world stop lock.
      abort()
    fresh = WGcBufferSlab.at(page)
    fresh$bytes = span ## u64
    fresh$bucket = bucket ## u64
    fresh$cursor = 64
    fresh$stride = stride ## u64
    if bucket < 8
      __gc_buffer_link(owner, page, bucket)
    pool$maps = pool$maps + 1
    pool$mapped = pool$mapped + (span ## u64)
    if pool$mapped > pool$peak
      pool$peak = pool$mapped
  slab = WGcBufferSlab.at(page)
  base = slab$recycled ## i64
  reused = base != 0
  if reused
    slab$recycled = ptr_load_u64(base) ## u64
  else
    base = page + (slab$cursor ## i64)
    slab$cursor = slab$cursor + (stride ## u64)
  if bucket < 8 && slab$recycled == 0 && (slab$cursor ## i64) + stride > 65536
    __gc_buffer_unlink(owner, page)
  slab$live = slab$live + 1
  pool$blocks = pool$blocks + 1
  pool$payload = pool$payload + (bytes ## u64)
  pthread_mutex_unlock(owner)
  ptr_store_u64(base, page ## u64)
  ptr_store_u64(base, 8, bytes ## u64)
  if clear && reused
    memset(base + 16, 0, bytes)
  base + 16

fn __gc_mapped_free(owner, p) (i64, i64) i64
  Tungsten.noinline!
  base = p - 16
  page = ptr_load_u64(base) ## i64
  size = ptr_load_u64(base, 8) ## u64
  pool = WGcBufferPool.at(owner)
  slab = WGcBufferSlab.at(page)
  pthread_mutex_lock(owner)
  bucket = slab$bucket ## i64
  full = slab$recycled == 0 && slab$cursor + slab$stride > 65536
  pool$payload = pool$payload - size
  pool$blocks = pool$blocks - 1
  slab$live = slab$live - 1
  if slab$live == 0
    if bucket < 8 && !full
      __gc_buffer_unlink(owner, page)
    span = slab$bytes ## i64
    if munmap(page, span) != 0
      # A missing release would invalidate the storage accounting.
      abort()
    pool$mapped = pool$mapped - (span ## u64)
    pool$unmaps = pool$unmaps + 1
  else
    if full
      __gc_buffer_link(owner, page, bucket)
    ptr_store_u64(base, slab$recycled)
    slab$recycled = base ## u64
  pthread_mutex_unlock(owner)
  0

fn __gc_buffer_alloc(owner, bytes, clear) (i64, i64, bool) i64
  Tungsten.inline!
  if owner != 0
    return __gc_mapped_alloc(owner, bytes, clear)
  clear ? calloc(1, bytes) : malloc(bytes)

fn __gc_buffer_free(owner, p) (i64, i64) i64
  Tungsten.inline!
  if owner == 0
    return free(p)
  if p != 0
    __gc_mapped_free(owner, p)
  0

fn __gc_buffer_resize(owner, p, bytes) (i64, i64, i64) i64
  Tungsten.inline!
  if owner == 0
    return realloc(p, bytes)
  dst = __gc_mapped_alloc(owner, bytes, false)
  if dst != 0 && p != 0
    old = ptr_load_u64(p - 8) ## i64
    memcpy(dst, p, old < bytes ? old : bytes)
    __gc_mapped_free(owner, p)
  dst
