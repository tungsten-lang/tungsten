# Idiomatic Native Tungsten Generational Parallel/Concurrent Garbage Collector
#   - Tracking and automatic collection are independently switchable
#   - Lock-free 2048-entry thread-local nursery registration buffers
#   - 48-bit VA radix bitmap with 16-byte granules and empty branch removal
#   - Generational Minor/Major collection (`W_GC_OLD`, `W_GC_DIRTY` Hash write
#     barriers, remembered mutable Old containers, `W_GC_KEEP` immortal space)
#   - Pre-GC container adoption on first `GC.enable`
#   - Parallel mark worker pool + concurrent background sweeper with recycled dead-list

+ WGcEntryView
  - data (raw)
    u64 ptr
    u32 init_bytes
    u8  kind
    u8[3] _pad

+ WGcVecView
  - data (raw)
    u64 items
    u64 count
    u64 cap

+ WThreadGcView
  - data (raw)
    u64 tid
    u64 stack_top
    u64 saved_sp
    u32 state
    u32 internal_no_auto
    u64 nursery_count
    u64 nursery_bytes
    u64 reuse_slots
    u64 reuse_count
    u64 reuse_cap
    u64 next_ptr
    u64 exc_tls_slot
    u64 core_tls_slot
    u8[320] saved_regs
    u8[32768] nursery_buf
    u64 parked_arr_ptr
    u32 parked_arr_cap
    u64 sched_tls_slot

+ WGcGrayChunkView
  - data (raw)
    u64 next_ptr
    u64 count
    u8[4096] items_buf

+ WGcMarkBufView
  - data (raw)
    u64 count
    u64 st_ptr
    u8[4096] items_buf

+ WGcSweepBatchView
  - data (raw)
    u64 items
    u64 count
    u64 cap

+ WGcStateView
  - data (raw)
    u8[64] stw_lock
    u8[64] park_cond
    u8[64] resume_cond
    u8[64] alloc_lock
    u8[64] work_lock
    u8[64] work_cond
    u8[64] work_done_cond
    u8[64] sweep_lock
    u8[64] sweep_cond
    u8[64] sweep_done_cond
    u64 l1_ptr
    u64 min_addr
    u64 max_addr
    u64 threads_head
    u64 initialized
    u64 in_collection
    u64 young_items
    u64 young_count
    u64 young_cap
    u64 old_items
    u64 old_count
    u64 old_cap
    u64 old_mut_items
    u64 old_mut_count
    u64 old_mut_cap
    u64 keep_all_items
    u64 keep_all_count
    u64 keep_all_cap
    u64 keep_root_items
    u64 keep_root_count
    u64 keep_root_cap
    u64 dirty_hashes
    u64 dirty_count
    u64 dirty_cap
    u64 young_bytes
    u64 old_bytes
    u64 keep_bytes
    u64 young_threshold
    u64 old_threshold
    u64 young_defer_floor
    u64 minor_count
    u64 major_count
    u64 swept_objects
    u64 swept_bytes
    u64 worker_count
    u64 gray_head
    u64 gray_free
    u64 active_workers
    u64 mark_epoch
    u64 mark_minor
    u64 sweep_started
    u64 sweep_head
    u64 sweep_waiting
    u64 sweep_busy
    u64 dead_recycle_ptr
    u64 dead_recycle_cap
    u64[4] workers
    u64 sweep_thread
    u64 scan_items          # remembered Old containers the mark threads share out
    u64 scan_count
    u64 scan_next           # +1064: the first one no thread has claimed
    u64 old_floor           # +1072, within the existing 1152-byte state
    u64 radix_dirs
    u64 radix_leaves
    u64 radix_entries
    u64 allocator
    u64 stress_every        # TUNGSTEN_GC_STRESS: collect on every Nth allocation, 0 = off
    u64 stress_count        # +1120: allocations seen while it is on
    u64 stress_bias         # keeps nursery_bytes over the flush limit while it is on
    u64 nano_region         # +1136: the last nano-zone region found mapped (macOS)
    u64 heap_ranges         # +1144: __gc_read_heap_ranges, while GC.enable adopts (Linux)

# ---- Low-Level Atomic / Register / Callback Helpers ----

fn __gc_atomic_fetch_or_u8(fp, mask) (i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %fp to ptr
      %m = trunc i64 %mask to i8
      %old = atomicrmw or ptr %p, i8 %m acq_rel, align 1
      %r = zext i8 %old to i64
      ret i64 %r
  IR

fn __gc_atomic_fetch_and_u8(fp, mask) (i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %fp to ptr
      %m = trunc i64 %mask to i8
      %old = atomicrmw and ptr %p, i8 %m acq_rel, align 1
      %r = zext i8 %old to i64
      ret i64 %r
  IR

fn __gc_fence_seq_cst() () i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      fence seq_cst
      ret i64 0
  IR

fn __gc_atomic_load_u8(fp) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %fp to ptr
      %v = load atomic i8, ptr %p acquire, align 1
      %r = zext i8 %v to i64
      ret i64 %r
  IR

fn __gc_capture_regs_and_sp(saved_regs_dst, out_sp_slot) (i64, i64) i64
  ll <<~IR
    ; tungsten:noinline
    entry:
      %jb = alloca [320 x i8], align 16
      %rc = call i32 @_setjmp(ptr %jb)
      %dst = inttoptr i64 %saved_regs_dst to ptr
      call void @llvm.memcpy.p0.p0.i64(ptr align 8 %dst, ptr align 16 %jb, i64 320, i1 false)
      %sp = ptrtoint ptr %jb to i64
      %sp_slot = inttoptr i64 %out_sp_slot to ptr
      store i64 %sp, ptr %sp_slot, align 8
      ret i64 0
  IR

fn __gc_exc_tls_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %tp = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @w_exception_stack)
      %i = ptrtoint ptr %tp to i64
      ret i64 %i
  IR

fn __gc_mark_worker_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_gc_mark_worker_fn to i64
      ret i64 %p
  IR

fn __gc_sweep_worker_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_gc_sweep_worker_fn to i64
      ret i64 %p
  IR

fn __gc_visit_root_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_gc_visit_root to i64
      ret i64 %p
  IR

fn __gc_visit_range_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_gc_visit_range to i64
      ret i64 %p
  IR

fn __gc_adopt_range_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_gc_adopt_range to i64
      ret i64 %p
  IR

fn __gc_adopt_root_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_gc_adopt_root to i64
      ret i64 %p
  IR

fn __gc_call_root_cb(cb, val, ctx) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %cb to ptr
      %cp = inttoptr i64 %ctx to ptr
      call void %fp(i64 %val, ptr %cp)
      ret i64 0
  IR

on macos
  fn __gc_pthread_stackaddr(th) (i64) i64
    Tungsten.alwaysinline!
    ccall_nobox("pthread_get_stackaddr_np", th)

  # malloc's nano zone hands out addresses 0x6000_0000_0000 and up, in regions
  # of 512 MB that it maps whole and never gives back. A word that only looks
  # like a pointer can name a region that does not exist, and macOS 15's
  # malloc_size then reads that region's block table and faults.
  fn __gc_nano_region_missing?(p) (i64) i64
    Tungsten.noinline!
    region = p & -0x2000_0000
    st = WGcStateView.at(__gc_state())
    if (st$nano_region ## i64) == region
      return 0
    # mach_vm_region reports the first mapping that ends above the address.
    q = stack_alloc(64)
    ptr_store_u64(q, 0, region ## u64)     # in: the address, out: where the mapping starts
    ptr_store_u64(q, 8, 0 ## u64)          # its size
    raw_store_u32(q, 16, 9)                # VM_REGION_BASIC_INFO_COUNT_64
    raw_store_u32(q, 20, 0)                # object name
    task = ccall_nobox("mach_task_self") & 0xFFFF_FFFF
    kr = ccall_nobox("mach_vm_region", task, q, q + 8, 9 ## i64, q + 24, q + 16, q + 20) & 0xFFFF_FFFF   # VM_REGION_BASIC_INFO_64
    if kr != 0 || (ptr_load_u64(q, 0) ## i64) > region
      return 1
    st$nano_region = region ## u64
    0

  # The size of the malloc block that starts at `p`, or 0 when none does.
  fn __gc_malloc_size(p) (i64) i64
    Tungsten.alwaysinline!
    if (p >> 44) == 6 && __gc_nano_region_missing?(p) != 0
      return 0
    ccall_nobox("malloc_size", p)

  fn __gc_dyld_image_count(dummy) (i64) i64
    Tungsten.alwaysinline!
    ccall_nobox("_dyld_image_count") & 0xFFFF_FFFF

  fn __gc_dyld_get_image_name(idx) (i64) i64
    Tungsten.alwaysinline!
    ccall_nobox("_dyld_get_image_name", idx)

  fn __gc_dyld_get_image_header(idx) (i64) i64
    Tungsten.alwaysinline!
    ccall_nobox("_dyld_get_image_header", idx)

  fn __gc_getsectiondata(hdr, seg, sec, sz_out) (i64, i64, i64, i64) i64
    Tungsten.alwaysinline!
    ccall_nobox("getsectiondata", hdr, seg, sec, sz_out)

  fn __gc_cond_timedwait_rel(c, m, ts) (i64, i64, i64) i64
    Tungsten.alwaysinline!
    r = ccall_nobox("pthread_cond_timedwait_relative_np", c, m, ts)
    ((r << 32) >> 32)

  fn __gc_sysconf_ncpu(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %r = call i64 @sysconf(i32 58)
        ret i64 %r
    IR

  fn __gc_park_wait_100us(st_addr, ts_buf) (i64, i64) i64
    ptr_store_u64(ts_buf, 0, 0 ## u64)
    ptr_store_u64(ts_buf, 8, 100_000 ## u64)
    __gc_cond_timedwait_rel(st_addr + 64, st_addr + 0, ts_buf)

on linux
  # The number at buf[pos_slot] in hex, and pos_slot moved past the character
  # after it.
  fn __gc_scan_hex(buf, len, pos_slot) (i64, i64, i64) i64
    i = ptr_load_u64(pos_slot) ## i64
    n = 0 ## i64
    while i < len
      c = raw_load_u8(buf, i) ## i64
      i += 1
      if c >= 48 && c <= 57
        n = (n << 4) + c - 48
      elsif c >= 97 && c <= 102
        n = (n << 4) + c - 87
      else
        break
    ptr_store_u64(pos_slot, i ## u64)
    n

  # The process's readable and writable memory, from /proc/self/maps: a count,
  # then the start and end of each range. 0 when that cannot be read. The caller
  # frees it.
  fn __gc_read_heap_ranges(dummy) (i64) i64
    Tungsten.cold!
    Tungsten.noinline!
    path = stack_alloc(16)
    ptr_store_u64(path, 0, 0x6573_2F63_6F72_702F ## u64)   # "/proc/se"
    ptr_store_u64(path, 8, 0x0073_7061_6D2F_666C ## u64)   # "lf/maps"
    fd = __ll_open2(path, 0x80000)   # O_RDONLY | O_CLOEXEC
    if fd < 0
      return 0
    cap = 65536 ## i64
    len = 0 ## i64
    buf = malloc(cap) ## i64
    while buf != 0
      got = read(fd, buf + len, cap - len) ## i64
      if got <= 0
        break
      len += got
      if len == cap
        cap = cap << 1
        buf = realloc(buf, cap) ## i64
    close(fd)
    if buf == 0
      return 0
    # "aaaac0ff0000-aaaac1011000 rw-p 00000000 00:00 0    [heap]" and so on. The
    # table grows over the lines already read, which are longer than its entries.
    count = 0 ## i64
    pos_slot = stack_alloc(8)
    ptr_store_u64(pos_slot, 0 ## u64)
    while (ptr_load_u64(pos_slot) ## i64) < len
      lo = __gc_scan_hex(buf, len, pos_slot)
      hi = __gc_scan_hex(buf, len, pos_slot)
      i = ptr_load_u64(pos_slot) ## i64
      usable = i + 1 < len && raw_load_u8(buf, i) == 114 && raw_load_u8(buf, i + 1) == 119
      while i < len && raw_load_u8(buf, i) != 10
        i += 1
      ptr_store_u64(pos_slot, (i + 1) ## u64)
      if usable && hi > lo
        if count > 0 && (ptr_load_u64(buf, count << 4) ## i64) == lo
          ptr_store_u64(buf, count << 4, hi ## u64)
        else
          ptr_store_u64(buf, (count << 4) + 8, lo ## u64)
          ptr_store_u64(buf, (count << 4) + 16, hi ## u64)
          count += 1
    ptr_store_u64(buf, 0, count ## u64)
    buf

  # The size of the malloc block that starts at `p`, or 0 when none does. glibc
  # keeps a block's size in the word before it, and the lowest bit of the next
  # block's size word says whether this one is in use. `p` may be any word that
  # looks like a pointer, so nothing outside `ranges` is read.
  fn __gc_malloc_size(ranges, p) (i64, i64) i64
    count = ptr_load_u64(ranges) ## i64
    i = 0 ## i64
    while i < count
      lo = ptr_load_u64(ranges, (i << 4) + 8) ## i64
      hi = ptr_load_u64(ranges, (i << 4) + 16) ## i64
      if p >= lo + 16 && p < hi
        head = ptr_load_u64(p - 8) ## i64
        size = head & -8
        if size < 32 || (size & 15) != 0 || size > hi - p + 16
          return 0
        # A large block has a mapping of its own. The word before its size says
        # how far into that mapping it starts.
        if (head & 2) != 0
          return ((size + (ptr_load_u64(p - 16) ## i64)) & 4095) == 0 ? size - 16 : 0
        if size > hi - p || (ptr_load_u64(p + size - 8) & 1) == 0
          return 0
        return size - 8
      i += 1
    0

  fn __gc_sysconf_ncpu(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %r = call i64 @sysconf(i32 84)
        ret i64 %r
    IR

  fn __gc_park_wait_100us(st_addr, ts_buf) (i64, i64) i64
    ccall_nobox("clock_gettime", 0 ## i64, ts_buf)
    ns = (ptr_load_u64(ts_buf, 8) ## i64) + 100_000
    sec = ptr_load_u64(ts_buf, 0) ## i64
    if ns >= 1_000_000_000
      sec += 1
      ns -= 1_000_000_000
    ptr_store_u64(ts_buf, 0, sec ## u64)
    ptr_store_u64(ts_buf, 8, ns ## u64)
    pthread_cond_timedwait(st_addr + 64, st_addr + 0, ts_buf)

# ---- Global GC State Initialization ----

fn __gc_state_init_slow() i64
  Tungsten.cold!
  Tungsten.noinline!
  slot = __ll_gc_state_slot()
  cur = raw_atomic_load_u64(slot) ## i64
  if cur != 0
    return cur
  mapped = __gc_mapped_requested()
  nb = calloc(1, mapped != 0 ? 1344 : 1152) ## i64
  if nb == 0
    return 0
  pthread_mutex_init(nb + 0, 0)
  pthread_cond_init(nb + 64, 0)
  pthread_cond_init(nb + 128, 0)
  pthread_mutex_init(nb + 192, 0)
  pthread_mutex_init(nb + 256, 0)
  pthread_cond_init(nb + 320, 0)
  pthread_cond_init(nb + 384, 0)
  pthread_mutex_init(nb + 448, 0)
  pthread_cond_init(nb + 512, 0)
  pthread_cond_init(nb + 576, 0)
  st = WGcStateView.at(nb)
  if mapped != 0
    # WGcBufferPool is 176 bytes in a separate 192-byte tail.
    if pthread_mutex_init(nb + 1152, 0) != 0
      abort()
    st$allocator = (nb + 1152) ## u64
  st$min_addr = 0x7FFF_FFFF_FFFF_FFFF ## u64
  st$young_threshold = 25_165_824 ## u64    # 24 MiB
  st$old_threshold = 100_663_296 ## u64     # 96 MiB
  st$old_floor = 67_108_864 ## u64          # 64 MiB after the first major
  every = __gc_stress_requested()
  if every > 0
    st$stress_every = every ## u64
    st$stress_bias = 0x0100_0000_0000 ## u64
  if raw_atomic_cas_u64(slot, 0 ## u64, nb ## u64) != 0
    return nb
  if mapped != 0
    pthread_mutex_destroy(nb + 1152)
  pthread_cond_destroy(nb + 576)
  pthread_cond_destroy(nb + 512)
  pthread_mutex_destroy(nb + 448)
  pthread_cond_destroy(nb + 384)
  pthread_cond_destroy(nb + 320)
  pthread_mutex_destroy(nb + 256)
  pthread_mutex_destroy(nb + 192)
  pthread_cond_destroy(nb + 128)
  pthread_cond_destroy(nb + 64)
  pthread_mutex_destroy(nb + 0)
  free(nb)
  raw_atomic_load_u64(slot) ## i64

# TUNGSTEN_GC_STRESS=N, read once with the collector state: while automatic
# collection is on, every Nth allocation collects, a minor and a full collection
# in turn, and the collecting thread frees the garbage itself before it goes on.
# An object that some root or write barrier misses is then gone at the next
# allocation instead of some megabytes later.
#
# The mode costs nothing while it is off because the allocation path does not
# test for it. A nursery is flushed when it holds 4 MiB, and stress_bias, which
# every flush puts back, makes each one look that full, so each allocation takes
# the slow path. That is where they are counted.
fn __gc_stress_requested() i64
  Tungsten.cold!
  key = stack_alloc(24) ## i64
  raw_store_u64(key, 0, 0x4E45_5453_474E_5554)
  raw_store_u64(key, 8, 0x4552_5453_5F43_475F)
  raw_store_u64(key, 16, 0x5353)
  v = getenv(key)
  n = 0 ## i64
  if v != 0
    i = 0 ## i64
    while i < 12
      c = raw_load_u8(v, i) ## i64
      if c < 48 || c > 57
        break
      n = n * 10 + (c - 48)
      i += 1
  n

fn __gc_stress_due?(st_addr) (i64) bool
  Tungsten.noinline!
  every = WGcStateView.at(st_addr)$stress_every ## i64
  n = (raw_atomic_fetch_add_u64(st_addr + 1120, 1 ## u64) ## i64) + 1
  n % every == 0

fn __gc_state() i64
  Tungsten.alwaysinline!
  slot = __ll_gc_state_slot()
  p = ptr_load_u64(slot) ## i64
  p != 0 ? p : __gc_state_init_slow()

fn __gc_allocator() i64
  Tungsten.inline!
  WGcStateView.at(__gc_state())$allocator ## i64

# Bit 7 of the GC byte is reserved on boxed arrays, closures and cells
# for allocator provenance. The public layout flags are independent.
# Pre-GC arrays, views, foreign buffers and
# thread-local runtime scratch keep their original allocator after enable.
fn __gc_new_owner() i64
  Tungsten.inline!
  if __rt_gc_track_active() == 0 || (ptr_load_u64(__ll_gc_tls_slot()) ## i64) == 1
    return 0
  __gc_allocator()

fn __gc_new_array_owner(eb) (i64) i64
  Tungsten.inline!
  eb == 65 ? __gc_new_owner() : 0

fn __gc_array_owner(ap) (i64) i64
  Tungsten.inline!
  if (raw_load_u8(ap, 3) & 128) != 0
    return __gc_allocator()
  0

# ---- 2-Level 48-Bit Radix Page Bitmap (16B Granules, 1 MiB Chunks) ----

# Under alloc_lock, keep one trailing occupancy word per directory and
# per leaf. Publish a new branch only after all its allocations succeed.
# The bitmap and kind offsets used by the parallel readers stay unchanged.
fn __gc_radix_get_or_create_chunk(st_addr, a) (i64, u64) i64
  Tungsten.inline!
  st = WGcStateView.at(st_addr)
  l1 = st$l1_ptr ## i64
  i1 = ((a >> 34) & 0x3FFF) ## i64
  i2 = ((a >> 20) & 0x3FFF) ## i64
  l2 = 0 ## i64
  if l1 != 0
    l2 = ptr_load_u64(l1, i1 << 3) ## i64
    if l2 != 0
      found = ptr_load_u64(l2, i2 << 3) ## i64
      if found != 0
        return found
  ch = __gc_buffer_alloc(st$allocator ## i64, 73736, true)
  if ch == 0
    return 0
  if l2 == 0
    l2 = __gc_buffer_alloc(st$allocator ## i64, 131080, true)
    if l2 == 0
      __gc_buffer_free(st$allocator ## i64, ch)
      return 0
    if l1 == 0
      l1 = __gc_buffer_alloc(st$allocator ## i64, 131072, true)
      if l1 == 0
        __gc_buffer_free(st$allocator ## i64, l2)
        __gc_buffer_free(st$allocator ## i64, ch)
        return 0
      st$l1_ptr = l1 ## u64
    ptr_store_u64(l1, i1 << 3, l2 ## u64)
    st$radix_dirs = st$radix_dirs + 1
  ptr_store_u64(l2, i2 << 3, ch ## u64)
  ptr_store_u64(l2, 131072, (ptr_load_u64(l2, 131072) ## u64) + 1)
  st$radix_leaves = st$radix_leaves + 1
  ch

fn __gc_radix_set(st_addr, ch, a, kind) (i64, i64, u64, i64) i64
  Tungsten.alwaysinline!
  gr = ((a >> 4) & 0xFFFF) ## i64
  woff = (gr >> 6) << 3
  mask = (1 ## u64) << ((gr & 63) ## u64)
  old = ptr_load_u64(ch, woff) ## u64
  if (old & mask) == 0
    ptr_store_u64(ch, woff, old | mask)
    ptr_store_u64(ch, 73728, (ptr_load_u64(ch, 73728) ## u64) + 1)
    st = WGcStateView.at(st_addr)
    st$radix_entries = st$radix_entries + 1
  raw_store_u8(ch + 8192, gr, kind)
  0

fn __gc_radix_insert(st_addr, ptr_i, kind) (i64, i64, i64) i64
  Tungsten.inline!
  a = ptr_i ## u64
  if (a & 15) != 0 || (a >> 48) != 0
    return 0
  ch = __gc_radix_get_or_create_chunk(st_addr, a)
  if ch == 0
    return 0
  __gc_radix_set(st_addr, ch, a, kind)
  st = WGcStateView.at(st_addr)
  if a < st$min_addr
    st$min_addr = a
  if a > st$max_addr
    st$max_addr = a
  0

fn __gc_radix_lookup_chunk(l1, a) (i64, u64) i64
  Tungsten.alwaysinline!
  l2 = ptr_load_u64(l1, (((a >> 34) & 0x3FFF) ## i64) << 3) ## i64
  if l2 == 0
    return 0
  ptr_load_u64(l2, (((a >> 20) & 0x3FFF) ## i64) << 3) ## i64

# All parallel markers are quiescent before partition starts. Drop each
# parent edge before releasing its target. Never keep a cached chunk
# across removal, even across the old-to-young partition boundary.
fn __gc_radix_drop_leaf(st_addr, a, ch) (i64, u64, i64) i64
  Tungsten.noinline!
  st = WGcStateView.at(st_addr)
  l1 = st$l1_ptr ## i64
  i1 = ((a >> 34) & 0x3FFF) ## i64
  i2 = ((a >> 20) & 0x3FFF) ## i64
  l2 = ptr_load_u64(l1, i1 << 3) ## i64
  ptr_store_u64(l2, i2 << 3, 0 ## u64)
  __gc_buffer_free(st$allocator ## i64, ch)
  st$radix_leaves = st$radix_leaves - 1
  n = (ptr_load_u64(l2, 131072) ## u64) - 1
  ptr_store_u64(l2, 131072, n)
  if n == 0
    ptr_store_u64(l1, i1 << 3, 0 ## u64)
    __gc_buffer_free(st$allocator ## i64, l2)
    st$radix_dirs = st$radix_dirs - 1
    if st$radix_dirs == 0
      st$l1_ptr = 0
      st$min_addr = 0x7FFF_FFFF_FFFF_FFFF ## u64
      st$max_addr = 0
      __gc_buffer_free(st$allocator ## i64, l1)
  0

fn __gc_radix_remove(st_addr, ptr_i) (i64, i64) i64
  Tungsten.inline!
  a = ptr_i ## u64
  if (a & 15) != 0 || (a >> 48) != 0
    return 0
  st = WGcStateView.at(st_addr)
  l1 = st$l1_ptr ## i64
  if l1 == 0 || a < st$min_addr || a > st$max_addr
    return 0
  ch = __gc_radix_lookup_chunk(l1, a)
  if ch == 0
    return 0
  gr = ((a >> 4) & 0xFFFF) ## i64
  woff = (gr >> 6) << 3
  mask = (1 ## u64) << ((gr & 63) ## u64)
  bits = ptr_load_u64(ch, woff) ## u64
  if (bits & mask) == 0
    return 0
  ptr_store_u64(ch, woff, bits ^ mask)
  raw_store_u8(ch + 8192, gr, 0)
  st$radix_entries = st$radix_entries - 1
  n = (ptr_load_u64(ch, 73728) ## u64) - 1
  ptr_store_u64(ch, 73728, n)
  if n == 0
    __gc_radix_drop_leaf(st_addr, a, ch)
  0

fn __gc_radix_lookup(st_addr, ptr_i) (i64, i64) i64
  Tungsten.alwaysinline!
  a = ptr_i ## u64
  if (a & 15) != 0 || (a >> 48) != 0
    return 0
  st = WGcStateView.at(st_addr)
  l1 = st$l1_ptr ## i64
  if l1 == 0 || a < st$min_addr || a > st$max_addr
    return 0
  ch = __gc_radix_lookup_chunk(l1, a)
  if ch == 0
    return 0
  gr = ((a >> 4) & 0xFFFF) ## i64
  w = ptr_load_u64(ch, (gr >> 6) << 3) ## u64
  if (w & ((1 ## u64) << ((gr & 63) ## u64))) == 0
    return 0
  raw_load_u8(ch + 8192, gr) ## i64

# Kind of a block for a heap-guard report, 0 when the collector does not track
# it. The process is about to abort, so no lock is taken.
fn __gc_kind_of_block(p) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  st_addr = ptr_load_u64(__ll_gc_state_slot()) ## i64
  if st_addr == 0
    return 0
  kind = __gc_radix_lookup(st_addr, p)
  if kind != 0
    return kind
  # Not flushed yet: it is still in some thread's nursery.
  tp = WGcStateView.at(st_addr)$threads_head ## i64
  while tp != 0
    tv = WThreadGcView.at(tp)
    n = tv$nursery_count ## i64
    i = 0 ## i64
    while i < n
      ev = WGcEntryView.at(tp + 416 + (i << 4))
      if (ev$ptr ## i64) == p
        return ev$kind ## i64
      i += 1
    tp = tv$next_ptr ## i64
  0

# ---- Object Header `gc_flags` & Metadata ----

fn __gc_ebits_signed(p) (i64) i64
  Tungsten.alwaysinline!
  b = raw_load_u8(p, 1) ## i64
  b >= 128 ? (b - 256) : b

fn __gc_storage_bits(bits) (i64) i64
  Tungsten.alwaysinline!
  if bits == 65 || bits == 66 || bits == -64
    return 64
  if bits == 33 || bits == -32
    return 32
  if bits == 116 || bits == -116 || bits == -16
    return 16
  if bits == 108 || bits == -108 || bits == -109
    return 8
  if bits == -104
    return 4
  bits < 0 ? -bits : bits

fn __gc_flags_ptr(p, kind) (i64, i64) i64
  Tungsten.alwaysinline!
  if kind == 2 || kind == 11
    return p + 3
  if kind == 1
    return p + 7
  if kind == 6
    return p + 13
  if kind == 3
    return p + 10
  if kind == 4
    return p + 28
  if kind == 5
    return p + 16
  if kind == 7
    return p + 1
  if kind == 8
    return p + 2
  if kind == 10
    eb = ((raw_load_u8(p, 0) ## i64) << 56) >> 56
    sz = raw_load_u8(p, 1) ## i64
    return p + 2 + ((__gc_storage_bits(eb) * sz + 7) >> 3)
  0

fn __gc_set_no_pool_flag(p, kind) (i64, i64) i64
  Tungsten.alwaysinline!
  if kind == 2
    raw_store_u8(p, 0, (raw_load_u8(p, 0) ## i64) | 128)
  elsif kind == 1
    raw_store_u8(p, 3, (raw_load_u8(p, 3) ## i64) | 128)
  elsif kind == 3
    raw_store_u8(p, 8, (raw_load_u8(p, 8) ## i64) | 128)
  elsif kind == 7
    raw_store_u8(p, 0, (raw_load_u8(p, 0) ## i64) | 128)
  0

fn __gc_kind_is_leaf?(p, kind) (i64, i64) i64
  Tungsten.alwaysinline!
  if kind == 6 || kind == 7
    return 1
  if kind == 2
    eb = __gc_ebits_signed(p)
    if eb == 65
      return 0
    if eb == 64 || eb == 66
      sz = WArrayMetaView.at(p)$size ## i64
      if sz > 0 && sz <= 64
        return 0
    return 1
  if kind == 10
    return (((raw_load_u8(p, 0) ## i64) << 56) >> 56) != 65 ? 1 : 0
  if kind == 11
    return __gc_ebits_signed(p) != 65 ? 1 : 0
  0

fn __gc_kind_needs_old_remembered?(p, kind) (i64, i64) i64
  Tungsten.inline!
  if kind == 6 || kind == 7 || kind == 3
    return 0
  if kind == 2
    am = WArrayMetaView.at(p)
    if (am$flags & 32) != 0
      return 0
    eb = am$ebits ## i64
    if eb == 65
      return 1
    if (eb == 64 || eb == 66) && (am$cap ## i64) <= 64
      return 1
    return 0
  if kind == 1
    om = WObjectMetaView.at(p)
    if (om$flags & 1) != 0
      return 0
    return om$ivar_count > 0 ? 1 : 0
  if kind == 10
    return (((raw_load_u8(p, 0) ## i64) << 56) >> 56) == 65 ? 1 : 0
  if kind == 11
    return __gc_ebits_signed(p) == 65 ? 1 : 0
  if kind == 4 || kind == 5 || kind == 8 || kind == 9
    return 1
  0

fn __gc_estimate_bytes(p, kind, init_b) (i64, i64, i64) i64
  Tungsten.inline!
  if kind == 2
    am = WArrayMetaView.at(p)
    fl = am$flags ## i64
    slot_b = 0 ## i64
    if (fl & 2) != 0 && (fl & 68) == 0
      slot_b = (__gc_storage_bits(am$ebits ## i64) * (am$cap ## i64)) >> 3
    return (init_b > 0 ? init_b : 24) + slot_b
  if kind == 3
    cap_h = WHashMetaView.at(p)$cap ## i64
    return 40 + cap_h * 20
  if kind == 7
    cap_sb = WStrBufView.at(p)$cap
    return 32 + (cap_sb > 0 ? cap_sb : 0)
  init_b > 0 ? init_b : 32

fn __gc_vec_push(vec_addr, ptr_i, init_b, kind) (i64, i64, i64, i64) i64
  Tungsten.inline!
  vv = WGcVecView.at(vec_addr)
  cnt = vv$count ## i64
  cap = vv$cap ## i64
  items = vv$items ## i64
  if cnt == cap
    ncap = cap > 0 ? (cap << 1) : 65536
    ni = __gc_buffer_resize(__gc_allocator(), items, ncap << 4)
    if ni == 0
      return 0
    items = ni
    vv$items = items ## u64
    vv$cap = ncap ## u64
  ev = WGcEntryView.at(items + (cnt << 4))
  ev$ptr = ptr_i ## u64
  ev$init_bytes = init_b ## u32
  ev$kind = kind ## u8
  vv$count = (cnt + 1) ## u64
  0

fn __gc_extract_cand(w) (i64) i64
  Tungsten.alwaysinline!
  u = w ## u64
  hi = u >> 48
  if hi == 0
    return u >= 16 ? ((u & 0xFFFF_FFFF_FFF0) ## i64) : 0
  if hi == 0xFFF4
    return (u & 0xFFFF_FFFF_FFF0) ## i64
  if hi == 0xFFF9 && ((u >> 1) & 7) == 7
    return (u & 0xFFFF_FFFF_FFF0) ## i64
  0

# ---- Per-Thread GC State & Stack Discovery ----

on macos
  fn __gc_discover_stack_top(fallback_anchor) (i64) i64
    top = __gc_pthread_stackaddr(pthread_self_raw(0))
    top != 0 ? top : fallback_anchor

on linux
  fn __gc_discover_stack_top(fallback_anchor) (i64) i64
    sc = calloc(1, 128) ## i64
    if sc != 0
      th = pthread_self_raw(0)
      if ((ccall_nobox("pthread_getattr_np", th, sc) ## i64) << 32) == 0
        if ((ccall_nobox("pthread_attr_getstack", sc, sc + 96, sc + 104) ## i64) << 32) == 0
          stk = ptr_load_u64(sc, 96) ## i64
          sz = ptr_load_u64(sc, 104) ## i64
          ccall_nobox("pthread_attr_destroy", sc)
          free(sc)
          if stk != 0 && sz > 0
            return stk + sz
        ccall_nobox("pthread_attr_destroy", sc)
      free(sc)
    fallback_anchor

fn __gc_get_or_create_tgc_slow(st_addr, anchor) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  tls_slot = __ll_gc_tls_slot()
  v = ptr_load_u64(tls_slot) ## i64
  if v == 1
    return 0
  if v >= 16
    return v
  tp = calloc(1, 33280) ## i64
  if tp == 0
    return 0
  tv = WThreadGcView.at(tp)
  tv$tid = pthread_self_raw(0) ## u64
  init_a = anchor != 0 ? anchor : tp
  tv$stack_top = __gc_discover_stack_top(init_a) ## u64
  tv$saved_sp = init_a ## u64
  tv$exc_tls_slot = __gc_exc_tls_addr(0) ## u64
  tv$core_tls_slot = __rt_tls_slot_addr() ## u64
  tv$sched_tls_slot = __ll_sched_tls_slot() ## u64
  tv$nursery_bytes = WGcStateView.at(st_addr)$stress_bias
  raw_atomic_store_u32(tp + 24, 0)
  ptr_store_u64(tls_slot, tp ## u64)
  req_addr = __ll_gc_safepoint_addr()
  cancel = __rt_cancel_hold()
  pthread_mutex_lock(st_addr + 0)
  while raw_atomic_load_u32(req_addr) != 0
    pthread_cond_wait(st_addr + 128, st_addr + 0)
  pthread_mutex_lock(st_addr + 192)
  st = WGcStateView.at(st_addr)
  tv$next_ptr = st$threads_head
  st$threads_head = tp ## u64
  pthread_mutex_unlock(st_addr + 192)
  pthread_mutex_unlock(st_addr + 0)
  __rt_cancel_release(cancel)
  tp

fn __gc_get_or_create_tgc(st_addr, anchor) (i64, i64) i64
  Tungsten.alwaysinline!
  v = ptr_load_u64(__ll_gc_tls_slot()) ## i64
  if v >= 16
    return v
  if v == 1
    return 0
  __gc_get_or_create_tgc_slow(st_addr, anchor)

fn __gc_flush_nursery_locked(st_addr, tp) (i64, i64) i64
  if tp == 0
    return 0
  tv = WThreadGcView.at(tp)
  ncnt = tv$nursery_count ## i64
  if ncnt == 0
    return 0
  st = WGcStateView.at(st_addr)
  y_vec = st_addr + 688
  yv = WGcVecView.at(y_vec)
  ycnt = yv$count ## i64
  ycap = yv$cap ## i64
  yitems = yv$items ## i64
  if ycnt + ncnt > ycap
    ncap = ycap > 0 ? (ycap << 1) : 65536
    while ncap < ycnt + ncnt
      ncap <<= 1
    ni = __gc_buffer_resize(st$allocator ## i64, yitems, ncap << 4)
    if ni == 0
      return 0
    yitems = ni
    yv$items = yitems ## u64
    yv$cap = ncap ## u64

  # Copy all 16-byte nursery entries into g_gc_young in one memcpy, then set radix bits
  # with L1 chunk caching (consecutive heap pointers share the same 1 MiB chunk 99.9% of the time!).
  nbase = tp + 416
  memcpy(yitems + (ycnt << 4), nbase, ncnt << 4)
  yv$count = (ycnt + ncnt) ## u64

  min_a = st$min_addr ## i64
  max_a = st$max_addr ## i64
  last_hi28 = -1
  last_ch = 0 ## i64
  i = 0
  while i < ncnt
    ev = WGcEntryView.at(nbase + (i << 4))
    a = ev$ptr ## i64
    if a > 0 && (a & 15) == 0 && ((a >> 48) & 0xFFFF) == 0
      hi28 = (a >> 20) & 0x0FFF_FFFF
      if hi28 != last_hi28
        last_ch = __gc_radix_get_or_create_chunk(st_addr, a ## u64)
        last_hi28 = hi28
      if last_ch != 0
        __gc_radix_set(st_addr, last_ch, a ## u64, ev$kind ## i64)
        if a < min_a
          min_a = a
        if a > max_a
          max_a = a
    i += 1
  st$min_addr = min_a ## u64
  st$max_addr = max_a ## u64
  bias = st$stress_bias ## i64
  st$young_bytes = ((st$young_bytes ## i64) + (tv$nursery_bytes ## i64) - bias) ## u64
  tv$nursery_count = 0 ## u64
  tv$nursery_bytes = bias ## u64
  0

fn w_gc_thread_enter(stack_anchor) (i64) i64
  Tungsten.export!("w_gc_thread_enter", "void(ptr)")
  st = __gc_state()
  if st != 0
    __gc_get_or_create_tgc(st, stack_anchor)
  0

fn w_gc_thread_leave() i64
  Tungsten.export!("w_gc_thread_leave", "void")
  tls_slot = __ll_gc_tls_slot()
  tp = ptr_load_u64(tls_slot) ## i64
  if tp < 16
    return 0
  st = __gc_state()
  # A thread killed in a blocking call still counts as stopped, and a collection
  # may be reading its stack.
  if raw_atomic_load_u32(tp + 24) == 1
    w_gc_blocking_leave_slow()
  elsif raw_atomic_load_u32(__ll_gc_safepoint_addr()) != 0
    w_gc_safepoint_slow()
  pthread_mutex_lock(st + 192)
  __gc_flush_nursery_locked(st, tp)
  pthread_mutex_unlock(st + 192)

  raw_atomic_store_u32(tp + 24, 3)
  __gc_fence_seq_cst()
  if raw_atomic_load_u32(__ll_gc_safepoint_addr()) != 0
    pthread_mutex_lock(st + 0)
    pthread_cond_broadcast(st + 64)
    pthread_mutex_unlock(st + 0)
  ptr_store_u64(tls_slot, 0 ## u64)
  0

# ---- Foreign-Thread Callbacks ----
# An OS thread that runs a runtime callback (Core Audio's render thread, a VideoToolbox output
# queue, a dispatch_apply worker) becomes a GC mutator the first time the callback allocates, e.g.
# on the first use of a string literal. Between callbacks it sits in OS code and never reaches a
# safepoint, so left registered as running it makes every stop-the-world wait time out: no
# collection completes again, memory grows without bound, and each attempt holds every Tungsten
# thread for 250 ms. (YouTube froze Blade within a minute of playing a video.) Callbacks bracket
# themselves with these two: a thread the callback registered leaves again (status 3, nursery
# flushed) before it returns to the OS, and a thread that was already a mutator is left alone.
fn w_gc_foreign_enter(dummy) (i64) i64
  Tungsten.alwaysinline!
  (ptr_load_u64(__ll_gc_tls_slot()) ## i64) >= 16 ? 1 : 0

fn w_gc_foreign_leave(was_registered) (i64) i64
  if was_registered == 0 && (ptr_load_u64(__ll_gc_tls_slot()) ## i64) >= 16
    w_gc_thread_leave()
  0

# ---- Safepoint & Blocking Syscall Protocol ----

fn w_gc_safepoint_slow() i64
  Tungsten.export!("w_gc_safepoint_slow", "void")
  Tungsten.cold!
  Tungsten.noinline!
  tp = ptr_load_u64(__ll_gc_tls_slot()) ## i64
  if tp < 16
    return 0
  req_addr = __ll_gc_safepoint_addr()
  if raw_atomic_load_u32(req_addr) == 0
    return 0
  st = __gc_state()
  __gc_capture_regs_and_sp(tp + 96, tp + 16)
  cancel = __rt_cancel_hold()
  pthread_mutex_lock(st + 0)
  while raw_atomic_load_u32(req_addr) != 0
    raw_atomic_store_u32(tp + 24, 2)
    pthread_cond_broadcast(st + 64)
    pthread_cond_wait(st + 128, st + 0)
  raw_atomic_store_u32(tp + 24, 0)
  pthread_mutex_unlock(st + 0)
  __rt_cancel_release(cancel)
  0

fn w_gc_blocking_enter_slow(jb_ptr, sp_anchor) (i64, i64) i64
  Tungsten.export!("w_gc_blocking_enter_slow", "void(ptr,ptr)")
  st = __gc_state()
  tp = __gc_get_or_create_tgc(st, sp_anchor)
  if tp == 0
    return 0
  jb_sz = __jmpbuf_bytes()
  memcpy(tp + 96, jb_ptr, jb_sz)
  WThreadGcView.at(tp)$saved_sp = sp_anchor ## u64
  raw_atomic_store_u32(tp + 24, 1)
  __gc_fence_seq_cst()
  if raw_atomic_load_u32(__ll_gc_safepoint_addr()) != 0
    pthread_mutex_lock(st + 0)
    pthread_cond_broadcast(st + 64)
    pthread_mutex_unlock(st + 0)
  0

# The end of the thread's own stack to scan up from. That is `sp`, unless the
# thread runs a goroutine: then `sp` is on the goroutine's stack, which is
# scanned here, and the thread's own stack ends where the scheduler left it.
fn __gc_native_sp(tp, sp, range_fn, ctx) (i64, i64, i64, i64) i64
  slot = WThreadGcView.at(tp)$sched_tls_slot ## i64
  tls = slot != 0 ? (ptr_load_u64(slot) ## i64) : 0
  if sp == 0 || tls == 0
    return sp
  ccall_nobox("w_rt_gc_scan_running_goroutine", tls, sp, range_fn, ctx) ## i64

fn w_gc_blocking_leave_slow() i64
  Tungsten.export!("w_gc_blocking_leave_slow", "void")
  tp = ptr_load_u64(__ll_gc_tls_slot()) ## i64
  if tp < 16
    return 0
  req_addr = __ll_gc_safepoint_addr()
  if raw_atomic_load_u32(req_addr) == 0
    raw_atomic_store_u32(tp + 24, 0)
    __gc_fence_seq_cst()
    if raw_atomic_load_u32(req_addr) == 0
      return 0
    raw_atomic_store_u32(tp + 24, 1)
    __gc_fence_seq_cst()
  st = __gc_state()
  cancel = __rt_cancel_hold()
  pthread_mutex_lock(st + 0)
  while raw_atomic_load_u32(req_addr) != 0
    raw_atomic_store_u32(tp + 24, 2)
    pthread_cond_broadcast(st + 64)
    pthread_cond_wait(st + 128, st + 0)
  raw_atomic_store_u32(tp + 24, 0)
  pthread_mutex_unlock(st + 0)
  __rt_cancel_release(cancel)
  0

fn __rt_gc_blocking_enter() () i64
  ll <<~IR
    ; tungsten:noinline
    entry:
      %t = load i32, ptr @g_gc_track, align 4
      %on = icmp ne i32 %t, 0
      br i1 %on, label %enter, label %ret0
    enter:
      %jb = alloca [320 x i8], align 16
      %rc = call i32 @_setjmp(ptr %jb)
      %fp = call ptr @llvm.frameaddress.p0(i32 0)
      call void @w_gc_blocking_enter_slow(ptr %jb, ptr %fp)
      ret i64 1
    ret0:
      ret i64 0
  IR

fn __rt_gc_blocking_leave(entered) (i64) i64
  Tungsten.alwaysinline!
  if entered != 0
    w_gc_blocking_leave_slow()
  0

# ---- Parallel Mark Work Queue ----

fn __gc_alloc_gray_chunk_locked(st_addr) (i64) i64
  st = WGcStateView.at(st_addr)
  c = st$gray_free ## i64
  if c != 0
    cv = WGcGrayChunkView.at(c)
    st$gray_free = cv$next_ptr
    cv$next_ptr = 0
    cv$count = 0
    return c
  __gc_buffer_alloc(st$allocator ## i64, 4112, true)

fn __gc_mark_buf_flush(mb) (i64) i64
  mv = WGcMarkBufView.at(mb)
  cnt = mv$count ## i64
  if cnt == 0
    return 0
  st_addr = mv$st_ptr ## i64
  pthread_mutex_lock(st_addr + 256)
  c = __gc_alloc_gray_chunk_locked(st_addr)
  if c != 0
    cv = WGcGrayChunkView.at(c)
    cv$count = cnt ## u64
    memcpy(c + 16, mb + 16, cnt << 4)
    st = WGcStateView.at(st_addr)
    cv$next_ptr = st$gray_head
    st$gray_head = c ## u64
    pthread_cond_signal(st_addr + 320)
  pthread_mutex_unlock(st_addr + 256)
  mv$count = 0
  0

fn __gc_mark_buf_push(mb, ptr_i, kind) (i64, i64, i64) i64
  Tungsten.inline!
  mv = WGcMarkBufView.at(mb)
  cnt = mv$count ## i64
  if cnt == 256
    __gc_mark_buf_flush(mb)
    cnt = 0
  off = 16 + (cnt << 4)
  ptr_store_u64(mb, off, ptr_i ## u64)
  ptr_store_u64(mb, off + 8, kind ## u64)
  mv$count = (cnt + 1) ## u64
  0

fn __gc_mark_known(mb, ptr_i, kind) (i64, i64, i64) i64
  Tungsten.inline!
  if ptr_i == 0 || kind == 0 || kind == 9
    return 0
  fp = __gc_flags_ptr(ptr_i, kind)
  if fp == 0
    return 0
  cur = __gc_atomic_load_u8(fp)
  if (cur & 18) != 0
    return 0
  st_addr = WGcMarkBufView.at(mb)$st_ptr ## i64
  if WGcStateView.at(st_addr)$mark_minor != 0 && (cur & 4) != 0
    return 0
  prev = __gc_atomic_fetch_or_u8(fp, 2)
  if (prev & 2) != 0
    return 0
  if __gc_kind_is_leaf?(ptr_i, kind) == 0
    __gc_mark_buf_push(mb, ptr_i, kind)
  0

fn __gc_mark_word(mb, w) (i64, i64) i64
  Tungsten.inline!
  cand = __gc_extract_cand(w)
  if cand == 0
    return 0
  st_addr = WGcMarkBufView.at(mb)$st_ptr ## i64
  kind = __gc_radix_lookup(st_addr, cand)
  if kind != 0
    __gc_mark_known(mb, cand, kind)
  0

fn __gc_trace_children(mb, p, kind) (i64, i64, i64) i64
  st_addr = WGcMarkBufView.at(mb)$st_ptr ## i64
  if kind == 1
    om1 = WObjectMetaView.at(p)
    n = om1$ivar_count ## i64
    if n == 255
      kp1 = ptr_load_u64(ccall_nobox("__rt_class_table_addr"), (om1$class_id ## i64) << 3) ## i64
      if kp1 != 0
        n = WClassView.at(kp1)$ivar_count ## i64
    i = 0
    while i < n
      __gc_mark_word(mb, ptr_load_u64(p + 8, i << 3) ## i64)
      i += 1
    return 0
  if kind == 2
    am = WArrayMetaView.at(p)
    eb = am$ebits ## i64
    sz = am$size ## i64
    slots = am$slots ## i64
    if slots != 0 && sz > 0 && (eb == 65 || ((eb == 64 || eb == 66) && sz <= 64))
      st_i = am$start ## i64
      i = 0
      while i < sz
        __gc_mark_word(mb, ptr_load_u64(slots, (st_i + i) << 3) ## i64)
        i += 1
    return 0
  if kind == 3
    hv = WHashMetaView.at(p)
    keys = hv$keys ## i64
    vals = hv$values ## i64
    if keys != 0 && vals != 0
      u = hv$used ## i64
      i = 0
      while i < u
        k = ptr_load_u64(keys, i << 3) ## i64
        if k != 4
          __gc_mark_word(mb, k)
          __gc_mark_word(mb, ptr_load_u64(vals, i << 3) ## i64)
        i += 1
    return 0
  if kind == 4
    cv = WClosureMetaView.at(p)
    cnt = cv$capture_count ## i64
    caps = cv$captures ## i64
    if cnt > 0 && caps != 0
      i = 0
      while i < cnt
        entry = ptr_load_u64(caps, i << 3) ## i64
        if __gc_radix_lookup(st_addr, entry) != 0
          __gc_mark_word(mb, entry)
        elsif entry == caps + ((cnt + i) << 3)
          __gc_mark_word(mb, ptr_load_u64(entry) ## i64)
        else
          __gc_mark_word(mb, entry)
        i += 1
    return 0
  if kind == 5
    __gc_mark_word(mb, ptr_load_u64(p) ## i64)
    __gc_mark_word(mb, ptr_load_u64(p, 8) ## i64)
    return 0
  if kind == 8
    rv = WRopeView.at(p)
    __gc_mark_word(mb, rv$left ## i64)
    __gc_mark_word(mb, rv$right ## i64)
    if rv$flat != 0
      __gc_mark_word(mb, rv$flat ## i64)
    return 0
  if kind == 10
    eb_s = ((raw_load_u8(p, 0) ## i64) << 56) >> 56
    sz_s = raw_load_u8(p, 1) ## i64
    if eb_s == 65 && sz_s > 0
      i = 0
      while i < sz_s
        __gc_mark_word(mb, raw_load_u64(p + 2, i << 3) ## i64)
        i += 1
    return 0
  if kind == 11
    bm = WBigArrayMetaView.at(p)
    if (bm$ebits ## i64) == 65 && bm$slots != 0 && bm$size > 0
      bslots = bm$slots ## i64
      bstart = bm$start
      bsz = bm$size
      i = 0
      while i < bsz
        __gc_mark_word(mb, ptr_load_u64(bslots, (bstart + i) << 3) ## i64)
        i += 1
    return 0
  0

# The Keep vector stays fixed from the mutator stop until
# parallel mark has drained. Entries already name live containers. Scan
# their children without trying to mark the containers themselves.
fn __gc_trace_roots(mb, items, n) (i64, i64, i64) i64
  i = 0
  while i < n
    entry = WGcEntryView.at(items + (i << 4))
    __gc_trace_children(mb, entry$ptr ## i64, entry$kind ## i64)
    i += 1
  0

fn __gc_seed_roots(st_addr, mb, items, n) (i64, i64, i64, i64) i64
  st = WGcStateView.at(st_addr)
  # Leave the tail for this thread. Avoid queue traffic on small heaps.
  if st$worker_count != 0 && n >= 8192
    while n > 2048
      pthread_mutex_lock(st_addr + 256)
      c = __gc_alloc_gray_chunk_locked(st_addr)
      if c != 0
        cv = WGcGrayChunkView.at(c)
        # A regular gray buffer never publishes an empty chunk. Count
        # zero denotes a borrowed range of WGcEntryView records.
        cv$count = 0
        ptr_store_u64(c, 16, items ## u64)
        ptr_store_u64(c, 24, 2048 ## u64)
        cv$next_ptr = st$gray_head
        st$gray_head = c ## u64
        pthread_cond_signal(st_addr + 320)
      pthread_mutex_unlock(st_addr + 256)
      break if c == 0
      items += 2048 << 4
      n -= 2048
  __gc_trace_roots(mb, items, n)

# Trace the remembered Old containers of a minor collection, a run at a time, with every other
# mark thread. A thread counts as active before it claims any, so __gc_run_parallel_mark waits
# for the last run.
fn __gc_scan_remembered(st_addr, mb) (i64, i64) i64
  st = WGcStateView.at(st_addr)
  pthread_mutex_lock(st_addr + 256)
  items = st$scan_items ## i64
  cnt = st$scan_count ## i64
  pending = (st$scan_next ## i64) < cnt ? 1 : 0
  if pending != 0
    st$active_workers = st$active_workers + 1
  pthread_mutex_unlock(st_addr + 256)
  if pending == 0
    return 0

  while true
    i = raw_atomic_fetch_add_u64(st_addr + 1064, 1024 ## u64) ## i64
    if i >= cnt
      break
    hi = i + 1024 < cnt ? i + 1024 : cnt
    while i < hi
      ev = WGcEntryView.at(items + (i << 4))
      __gc_trace_children(mb, ev$ptr ## i64, ev$kind ## i64)
      i += 1
  __gc_mark_buf_flush(mb)

  pthread_mutex_lock(st_addr + 256)
  act = st$active_workers - 1
  st$active_workers = act
  if st$gray_head == 0 && act == 0
    pthread_cond_broadcast(st_addr + 384)
  pthread_mutex_unlock(st_addr + 256)
  0

fn __gc_drain_gray_work(st_addr) (i64) i64
  mb = stack_alloc(4112)
  mv = WGcMarkBufView.at(mb)
  mv$count = 0
  mv$st_ptr = st_addr ## u64
  st = WGcStateView.at(st_addr)

  __gc_scan_remembered(st_addr, mb)

  while true
    pthread_mutex_lock(st_addr + 256)
    chunk = st$gray_head ## i64
    if chunk != 0
      st$gray_head = WGcGrayChunkView.at(chunk)$next_ptr
      st$active_workers = st$active_workers + 1
    pthread_mutex_unlock(st_addr + 256)
    if chunk == 0
      break

    n = WGcGrayChunkView.at(chunk)$count ## i64
    if n == 0
      __gc_trace_roots(mb, ptr_load_u64(chunk, 16) ## i64, ptr_load_u64(chunk, 24) ## i64)
    else
      i = 0
      while i < n
        off = 16 + (i << 4)
        __gc_trace_children(mb, ptr_load_u64(chunk, off) ## i64, ptr_load_u64(chunk, off + 8) ## i64)
        i += 1
    __gc_mark_buf_flush(mb)

    pthread_mutex_lock(st_addr + 256)
    WGcGrayChunkView.at(chunk)$next_ptr = st$gray_free
    st$gray_free = chunk ## u64
    act = st$active_workers - 1
    st$active_workers = act
    if st$gray_head == 0 && act == 0
      pthread_cond_broadcast(st_addr + 384)
    pthread_mutex_unlock(st_addr + 256)
  0

fn __w_gc_mark_worker_fn(arg) (i64) i64
  Tungsten.export!("__w_gc_mark_worker_fn", "ptr(ptr)")
  ptr_store_u64(__ll_gc_tls_slot(), 1 ## u64)
  st_addr = arg
  st = WGcStateView.at(st_addr)
  seen_epoch = 0 ## u64
  while true
    pthread_mutex_lock(st_addr + 256)
    while st$mark_epoch == seen_epoch && st$gray_head == 0
      pthread_cond_wait(st_addr + 320, st_addr + 256)
    seen_epoch = st$mark_epoch
    pthread_mutex_unlock(st_addr + 256)
    __gc_drain_gray_work(st_addr)
  0

fn __gc_run_parallel_mark(st_addr) (i64) i64
  st = WGcStateView.at(st_addr)
  pthread_mutex_lock(st_addr + 256)
  if st$gray_head != 0 || st$scan_next < st$scan_count
    st$mark_epoch = st$mark_epoch + 1
    pthread_cond_broadcast(st_addr + 320)
  pthread_mutex_unlock(st_addr + 256)

  __gc_drain_gray_work(st_addr)

  pthread_mutex_lock(st_addr + 256)
  while st$gray_head != 0 || st$active_workers > 0
    pthread_cond_wait(st_addr + 384, st_addr + 256)
  pthread_mutex_unlock(st_addr + 256)
  0

# ---- Concurrent Background Sweeper ----

fn __gc_free_one_dead_raw(ep, ib, kind) (i64, i64, i64) i64
  Tungsten.alwaysinline!
  est = __gc_estimate_bytes(ep, kind, ib)
  if kind == 1 || kind == 6 || kind == 8 || kind == 10
    free(ep)
  elsif kind == 5
    cell_owner = (raw_load_u8(ep, 16) & 128) != 0 ? __gc_allocator() : 0
    __gc_buffer_free(cell_owner, ep)
  elsif kind == 2
    am = WArrayMetaView.at(ep)
    fl = am$flags ## i64
    sl = am$slots ## i64
    owner = __gc_array_owner(ep)
    if (fl & 68) == 68
      ccall_nobox("w_rt_array_release_shared", ep)
    elsif (fl & 8) != 0 && sl != 0
      ab = (__gc_storage_bits(am$ebits ## i64) * (am$cap ## i64) + 7) >> 3
      aligned_b = (ab + 16383) & -16384
      munmap(sl, aligned_b)
    elsif (fl & 64) == 0 && (fl & 2) != 0 && sl != 0 && sl != (ep + 24)
      __gc_buffer_free(owner, sl)
    __gc_buffer_free(owner, ep)
  elsif kind == 3
    free(WHashMetaView.at(ep)$keys ## i64)
    free(ep)
  elsif kind == 4
    cv = WClosureMetaView.at(ep)
    closure_owner = (cv$gc_flags & 128) != 0 ? __gc_allocator() : 0
    if cv$capture_count > 0 && cv$captures != 0
      __gc_buffer_free(closure_owner, cv$captures ## i64)
    __gc_buffer_free(closure_owner, ep)
  elsif kind == 7
    free(WStrBufView.at(ep)$data ## i64)
    free(ep)
  elsif kind == 11
    bm = WBigArrayMetaView.at(ep)
    if (bm$flags & 2) != 0 && (bm$flags & 4) == 0 && bm$slots != 0
      free(bm$slots ## i64)
    free(ep)
  est

fn __gc_free_one_dead(st_addr, ep, ib, kind) (i64, i64, i64, i64) i64
  Tungsten.inline!
  est = __gc_free_one_dead_raw(ep, ib, kind)
  raw_atomic_fetch_add_u64(st_addr + 896, 1 ## u64)
  raw_atomic_fetch_add_u64(st_addr + 904, est ## u64)
  0

fn __gc_sweep_batch_now(st_addr, b) (i64, i64) i64
  bv = WGcSweepBatchView.at(b)
  items = bv$items ## i64
  cnt = bv$count ## i64
  bcap = bv$cap ## i64
  swept_bytes = 0 ## i64
  i = 0
  while i < cnt
    ev = WGcEntryView.at(items + (i << 4))
    swept_bytes += __gc_free_one_dead_raw(ev$ptr ## i64, ev$init_bytes ## i64, ev$kind ## i64)
    i += 1
  if cnt > 0
    raw_atomic_fetch_add_u64(st_addr + 896, cnt ## u64)
    raw_atomic_fetch_add_u64(st_addr + 904, swept_bytes ## u64)
  # Recycle dead_items buffer for the next collection if slot is free!
  pthread_mutex_lock(st_addr + 448)
  st = WGcStateView.at(st_addr)
  if (st$dead_recycle_ptr ## i64) == 0 && bcap > 0
    st$dead_recycle_ptr = items ## u64
    st$dead_recycle_cap = bcap ## u64
    items = 0
  pthread_mutex_unlock(st_addr + 448)
  if items != 0
    __gc_buffer_free(st$allocator ## i64, items)
  __gc_buffer_free(st$allocator ## i64, b)
  0

fn __w_gc_sweep_worker_fn(arg) (i64) i64
  Tungsten.export!("__w_gc_sweep_worker_fn", "ptr(ptr)")
  ptr_store_u64(__ll_gc_tls_slot(), 1 ## u64)
  st_addr = arg
  st = WGcStateView.at(st_addr)
  while true
    pthread_mutex_lock(st_addr + 448)
    while (st$sweep_head ## i64) == 0
      st$sweep_busy = 0 ## u64
      pthread_cond_broadcast(st_addr + 576)
      pthread_cond_wait(st_addr + 512, st_addr + 448)
    b = st$sweep_head ## i64
    st$sweep_head = 0 ## u64
    st$sweep_busy = 1 ## u64
    if st$sweep_waiting != 0
      pthread_cond_broadcast(st_addr + 576)
    pthread_mutex_unlock(st_addr + 448)
    __gc_sweep_batch_now(st_addr, b)
  0

fn __gc_enqueue_concurrent_sweep(st_addr, items, count, cap) (i64, i64, i64, i64) i64
  owner = WGcStateView.at(st_addr)$allocator ## i64
  if count == 0
    if items != 0
      pthread_mutex_lock(st_addr + 448)
      st0 = WGcStateView.at(st_addr)
      if st0$dead_recycle_ptr == 0 && cap > 0
        st0$dead_recycle_ptr = items ## u64
        st0$dead_recycle_cap = cap ## u64
        items = 0
      pthread_mutex_unlock(st_addr + 448)
      if items != 0
        __gc_buffer_free(owner, items)
    return 0
  b = __gc_buffer_alloc(owner, 24, true)
  if b == 0
    i = 0
    while i < count
      ev = WGcEntryView.at(items + (i << 4))
      __gc_free_one_dead(st_addr, ev$ptr ## i64, ev$init_bytes ## i64, ev$kind ## i64)
      i += 1
    __gc_buffer_free(owner, items)
    return 0
  bv = WGcSweepBatchView.at(b)
  bv$items = items ## u64
  bv$count = count ## u64
  bv$cap = cap ## u64
  st = WGcStateView.at(st_addr)
  if st$sweep_started != 0 && st$stress_every == 0
    pthread_mutex_lock(st_addr + 448)
    # One pending batch behind the active sweep. A fast allocator used
    # to queue arbitrarily many batches that no longer counted as live.
    # The collector has already resumed mutators and dropped its locks.
    # Waiting releases the sweep lock, so the worker can take the slot.
    if st$sweep_head != 0
      st$sweep_waiting = st$sweep_waiting + 1
      while st$sweep_head != 0
        pthread_cond_wait(st_addr + 576, st_addr + 448)
      st$sweep_waiting = st$sweep_waiting - 1
    st$sweep_head = b ## u64
    st$sweep_busy = 1
    pthread_cond_signal(st_addr + 512)
    pthread_mutex_unlock(st_addr + 448)
    return 0
  __gc_sweep_batch_now(st_addr, b)

# ---- Conservative & Exact Root Scanning ----

fn __gc_scan_memory_range(mb, lo_in, hi_in) (i64, i64, i64) i64
  if lo_in == 0 || hi_in == 0
    return 0
  start_a = (lo_in + 7) & -8
  end_a = hi_in & -8
  if end_a <= start_a
    return 0
  if end_a - start_a > 67_108_864
    start_a = end_a - 67_108_864
  st_addr = WGcMarkBufView.at(mb)$st_ptr ## i64
  st = WGcStateView.at(st_addr)
  l1 = st$l1_ptr ## i64
  if l1 == 0
    return 0
  min_a = st$min_addr ## i64
  max_a = st$max_addr ## i64
  cur = start_a
  while cur < end_a
    w = ptr_load_u64(cur) ## i64
    cand = __gc_extract_cand(w)
    if cand >= min_a && cand <= max_a
      ch = __gc_radix_lookup_chunk(l1, cand ## u64)
      if ch != 0
        gr = (cand >> 4) & 0xFFFF
        bw = ptr_load_u64(ch, (gr >> 6) << 3) ## i64
        if (bw & (1 << (gr & 63))) != 0
          __gc_mark_known(mb, cand, raw_load_u8(ch + 8192, gr) ## i64)
        elsif w == cand
          # Runtime code often keeps only the address of a string's characters,
          # 16 bytes into its block, as from w_rt_as_str("...").
          own = __gc_radix_lookup(st_addr, cand - 16)
          if own == 6
            __gc_mark_known(mb, cand - 16, own)
    cur += 8
  0

fn __w_gc_visit_root(val, ctx) (i64, i64) i64
  Tungsten.export!("__w_gc_visit_root", "void(i64,ptr)")
  __gc_mark_word(ctx, val)

fn __w_gc_visit_range(lo, hi, ctx) (i64, i64, i64) i64
  Tungsten.export!("__w_gc_visit_range", "void(ptr,ptr,ptr)")
  __gc_scan_memory_range(ctx, lo, hi)

fn w_rt_gc_scan_runtime_globals(root_cb, ctx) (i64, i64) i64
  Tungsten.export!("w_rt_gc_scan_runtime_globals", "void(ptr,ptr)")
  st_core_p = ptr_load_u64(__rt_state_slot_addr()) ## i64
  if st_core_p != 0
    cs = WRtCoreState.at(st_core_p)
    if cs$argv_val != 0
      __gc_call_root_cb(root_cb, cs$argv_val ## i64, ctx)
    mn = raw_atomic_load_u64(st_core_p + 376) ## i64
    while mn != 0
      mtp = ptr_load_u64(mn, 0) ## i64
      if mtp != 0
        mtv = WMemoTableView.at(mtp)
        mkeys = mtv$keys ## i64
        mvals = mtv$values ## i64
        mcap = mtv$cap ## i64
        if mkeys != 0 && mvals != 0 && mcap > 0
          mar = mtv$arity > 0 ? (mtv$arity ## i64) : 1
          mi2 = 0
          while mi2 < mcap
            if ptr_load_u64(mkeys, (mi2 * mar) << 3) != 3
              mj = 0
              while mj < mar
                __gc_call_root_cb(root_cb, ptr_load_u64(mkeys, (mi2 * mar + mj) << 3) ## i64, ctx)
                mj += 1
              __gc_call_root_cb(root_cb, ptr_load_u64(mvals, mi2 << 3) ## i64, ctx)
            mi2 += 1
      mn = ptr_load_u64(mn, 8) ## i64
    ccnt = cs$class_count ## i64
    ctbl = __rt_class_table_addr()
    cid = 1
    while cid <= ccnt
      kp = ptr_load_u64(ctbl, cid << 3) ## i64
      if kp != 0
        kv = WClassView.at(kp)
        mc = kv$method_count ## i64
        mp = kv$methods ## i64
        mi = 0
        while mi < mc && mp != 0
          mn = ptr_load_u64(mp, mi * 40) ## i64
          if mn != 0
            __gc_call_root_cb(root_cb, mn, ctx)
          mi += 1
        smc = kv$static_method_count ## i64
        smp = kv$static_methods ## i64
        smi = 0
        while smi < smc && smp != 0
          smn = ptr_load_u64(smp, smi * 40) ## i64
          if smn != 0
            __gc_call_root_cb(root_cb, smn, ctx)
          smi += 1
        __gc_visit_table(root_cb, ctx, kv$ivar_names ## i64, kv$ivar_count ## i64, 8)
      cid += 1
  ast_p = __rt_ast_store_addr()
  if ast_p != 0
    av = WAstStoreView.at(ast_p)
    # Interned nodes hold numeric IDs. The off-heap table owns the strings,
    # including identifiers first interned after GC was enabled.
    ibase = av$intern_values ## i64
    iend = av$intern_next_id ## i64
    if ibase != 0
      ii = 1
      while ii < iend
        iv = ptr_load_u64(ibase, ii << 3) ## i64
        if iv != 0
          __gc_call_root_cb(root_cb, iv, ctx)
        ii += 1
    ncur = av$node_cursor ## i64
    nbase = av$node_base ## i64
    if ncur > 1 && nbase != 0
      ni = 1
      while ni < ncur
        nv = ptr_load_u64(nbase, ni << 3) ## i64
        if nv != 0
          __gc_call_root_cb(root_cb, nv, ctx)
        ni += 1
    bcur = av$body_cursor ## i64
    bbase = av$body_base ## i64
    if bcur > 0 && bbase != 0
      bi = 0
      while bi < bcur
        bv = ptr_load_u64(bbase, bi << 3) ## i64
        if bv != 0
          __gc_call_root_cb(root_cb, bv, ctx)
        bi += 1
    scur = av$sparse_rec_cursor ## i64
    srec = av$sparse_records ## i64
    if scur > 0 && srec != 0
      si = 0
      while si < scur
        sv = ptr_load_u64(srec, (si * 24) + 16) ## i64
        if sv != 0
          __gc_call_root_cb(root_cb, sv, ctx)
        si += 1
    # Facts that the compiler's passes attach to nodes, and class layouts
    # (WAstLayoutValView: ivar_offsets, ivar_count). Unused entries are 0.
    __gc_visit_table(root_cb, ctx, av$analysis_values ## i64, av$analysis_cap ## i64, 8)
    __gc_visit_table(root_cb, ctx, av$layout_values ## i64, av$layout_cap ## i64, 24)
    __gc_visit_table(root_cb, ctx, (av$layout_values ## i64) + 8, av$layout_cap ## i64, 24)
  # WIRE instructions, and the fields that did not fit in theirs.
  wa = WWireArenaView.at(__ll_wire_arena_addr(0))
  if wa$cursor > 1
    __gc_visit_table(root_cb, ctx, (wa$base ## i64) + 8, (wa$cursor ## i64) - 1, 8)
  arenas = ptr_load_u64(__ll_arena_state_slot_addr(0)) ## i64
  if arenas != 0
    ca = WCompilerArenasState.at(arenas)
    __gc_visit_table(root_cb, ctx, (ca$wire_ovf_nodes ## i64) + 16, ca$wire_ovf_count ## i64, 24)
  0

# Visit `count` words, `step` bytes apart. A word whose low half is 0 is empty or
# the header of a WIRE instruction, and no value.
fn __gc_visit_table(root_cb, ctx, first, count, step) (i64, i64, i64, i64, i64) i64
  i = 0 ## i64
  while i < count
    v = ptr_load_u64(first, i * step) ## i64
    if (v & 0xFFFF_FFFF) != 0
      __gc_call_root_cb(root_cb, v, ctx)
    i += 1
  0

# The runtime's process-wide state. In C it was static variables, which the scan
# of the data sections covers; here only a pointer to each block is there, and a
# value that nothing but a block holds, such as the empty array ast_children
# returns, would be collected. The sizes are those of the callocs.
fn __gc_scan_state_blocks(mb) (i64) i64
  __gc_scan_state_block(mb, __rt_state_slot_addr(), 512)
  __gc_scan_state_block(mb, __ll_arena_state_slot_addr(0), 86016)
  __gc_scan_state_block(mb, __ll_arrays_state_slot(), 832)
  __gc_scan_state_block(mb, __ll_sched_state_slot(), 1360)
  __gc_scan_state_block(mb, __ll_os_state_slot(), 512)
  __gc_scan_state_block(mb, __ll_term_state_slot(), 1312)
  __gc_scan_state_block(mb, __ll_http_state_slot(), 64)
  __gc_scan_state_block(mb, __ll_dns_state_slot(), 160)
  __gc_scan_state_block(mb, __ll_unicode_state_slot(), 2048)
  __gc_scan_state_block(mb, __ll_bc_state_slot(), 512)
  __gc_scan_state_block(mb, __ll_mg_state_slot(), 8192)
  __gc_scan_state_block(mb, __ll_qm_state_slot(), 16384)

fn __gc_scan_state_block(mb, slot, size) (i64, i64, i64) i64
  p = ptr_load_u64(slot) ## i64
  if p != 0
    __gc_scan_memory_range(mb, p, p + size)
  0

on macos
  fn __gc_scan_binary_data_sections(mb) (i64) i64
    cnt = __gc_dyld_image_count(0)
    sc = stack_alloc(80)
    # "__DATA\0\0" (0x0000415441445F5F), "__data\0\0" (0x0000617461645F5F), "__bss\0\0\0" (0x0000007373625F5F), "__common\0"
    raw_store_u64(sc + 16, 0x0000_4154_4144_5F5F)
    raw_store_u64(sc + 24, 0x0000_6174_6164_5F5F)
    raw_store_u64(sc + 32, 0x0000_0073_7362_5F5F)
    raw_store_u64(sc + 40, 0x6E6F_6D6D_6F63_5F5F)
    raw_store_u8(sc + 48, 0)
    raw_store_u64(sc + 56, 0x2F6D_6574_7379_532F) # "/System/"
    raw_store_u64(sc + 64, 0x6269_6C2F_7273_752F) # "/usr/lib"
    i = 0
    while i < cnt
      skip = 0
      if i != 0
        nm = __gc_dyld_get_image_name(i)
        if nm == 0
          skip = 1
        elsif strncmp(nm, sc + 56, 8) == 0 || (strncmp(nm, sc + 64, 8) == 0 && raw_load_u8(nm, 8) == 47)
          skip = 1
        elsif raw_load_u8(nm, 0) == 47 && raw_load_u8(nm, 1) == 76 && raw_load_u8(nm, 9) == 65
          skip = 1
      if skip == 0
        hdr = __gc_dyld_get_image_header(i)
        if hdr != 0 && (raw_load_u32(hdr, 0) ## u64) == 0xFEED_FACF
          ptr_store_u64(sc, 0 ## u64)
          s1 = __gc_getsectiondata(hdr, sc + 16, sc + 24, sc)
          z1 = ptr_load_u64(sc) ## i64
          if s1 != 0 && z1 >= 8
            __gc_scan_memory_range(mb, s1, s1 + z1)
          ptr_store_u64(sc, 0 ## u64)
          s2 = __gc_getsectiondata(hdr, sc + 16, sc + 32, sc)
          z2 = ptr_load_u64(sc) ## i64
          if s2 != 0 && z2 >= 8
            __gc_scan_memory_range(mb, s2, s2 + z2)
          ptr_store_u64(sc, 0 ## u64)
          s3 = __gc_getsectiondata(hdr, sc + 16, sc + 40, sc)
          z3 = ptr_load_u64(sc) ## i64
          if s3 != 0 && z3 >= 8
            __gc_scan_memory_range(mb, s3, s3 + z3)
      i += 1
    0

on linux
  # The ELF main module supplies a null-terminated table of addresses.
  # Reload each value at collection time so reassigned globals are traced.
  fn __gc_program_slots(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %p = load ptr, ptr @g_gc_program_slots, align 8
        %addr = ptrtoint ptr %p to i64
        ret i64 %addr
    IR

  fn __gc_visit_program_slots(cb, ctx) (i64, i64) i64
    table = __gc_program_slots(0)
    while table != 0
      slot = ptr_load_u64(table) ## i64
      if slot == 0
        break
      __gc_call_root_cb(cb, ptr_load_u64(slot) ## i64, ctx)
      table += 8
    0

  fn __gc_scan_binary_data_sections(mb) (i64) i64
    __gc_visit_program_slots(__gc_visit_root_fn_addr(0), mb)

fn w_gc_is_live_marked(v) (i64) i64
  Tungsten.export!("w_gc_is_live_marked", "i32(i64)")
  cand = __gc_extract_cand(v)
  if cand == 0
    return 1
  st_addr = __gc_state()
  kind = __gc_radix_lookup(st_addr, cand)
  if kind == 0
    return 1
  fp = __gc_flags_ptr(cand, kind)
  if fp == 0
    return 1
  fl = __gc_atomic_load_u8(fp)
  if (fl & 18) != 0
    return 1
  if WGcStateView.at(st_addr)$mark_minor != 0 && (fl & 4) != 0
    return 1
  0

# ---- Pre-GC Container Adoption (Soundness on Late `GC.enable`) ----

fn __gc_promote_to_keep_locked(st_addr, ptr_i, init_b, kind) (i64, i64, i64, i64) i64
  fp = __gc_flags_ptr(ptr_i, kind)
  if fp == 0
    return 0
  fl = raw_load_u8(fp, 0) ## i64
  if (fl & 16) != 0
    return 0
  raw_store_u8(fp, 0, (fl & 245) | 17)
  if kind == 3
    raw_store_u8(ptr_i, 8, (raw_load_u8(ptr_i, 8) ## i64) & 191)
  __gc_set_no_pool_flag(ptr_i, kind)
  __gc_vec_push(st_addr + 760, ptr_i, init_b, kind)
  st = WGcStateView.at(st_addr)
  st$keep_bytes = st$keep_bytes + (__gc_estimate_bytes(ptr_i, kind, init_b) ## u64)
  if __gc_kind_is_leaf?(ptr_i, kind) == 0
    __gc_vec_push(st_addr + 784, ptr_i, init_b, kind)
  0

# Is `cand` a malloc block of at least `min_sz` bytes? It is only a word that looks
# like a pointer: from the stack, or from a table that holds other things too.
on macos
  fn __gc_valid_heap_size?(st_addr, cand, min_sz, trusted) (i64, i64, i64, i64) i64
    __gc_malloc_size(cand) >= min_sz ? 1 : 0

on linux
  fn __gc_valid_heap_size?(st_addr, cand, min_sz, trusted) (i64, i64, i64, i64) i64
    ranges = WGcStateView.at(st_addr)$heap_ranges ## i64
    if ranges == 0
      return trusted
    __gc_malloc_size(ranges, cand) >= min_sz ? 1 : 0

fn __gc_adopt_word_locked(st_addr, w, exact_slot) (i64, i64, i64) i64
  hi = (w >> 48) & 0xFFFF
  cand = 0 ## i64
  kind = 0 ## i64
  min_sz = 0 ## i64
  is_tagged = 0 ## i64
  if hi == 0xFFF4
    cand = w & 0x0000_FFFF_FFFF_FFF0
    kind = 2
    min_sz = 24
    is_tagged = 1
  elsif hi == 0xFFF9 && ((w >> 1) & 7) == 7
    cand = w & 0x0000_FFFF_FFFF_FFF0
    kind = 6
    min_sz = 16
    is_tagged = 1
  elsif hi == 0 && w >= 0x10000
    sub = w & 15
    cand = w & 0x0000_FFFF_FFFF_FFF0
    if sub == 4
      kind = 1
      min_sz = 8
    elsif sub == 5
      kind = 3
      min_sz = 40
    elsif sub == 6
      kind = 4
      min_sz = 32
    elsif sub == 11
      kind = 7
      min_sz = 32
    elsif sub == 9
      kind = 10
      min_sz = 3
    elsif sub == 0
      min_sz = 16
    else
      return 0
  else
    return 0

  if (cand & 15) != 0 || cand < 0x10000 || ((cand >> 48) & 0xFFFF) != 0
    return 0
  if __gc_radix_lookup(st_addr, cand) != 0
    return 0
  if __gc_valid_heap_size?(st_addr, cand, min_sz, exact_slot | is_tagged) == 0
    return 0

  if kind == 0
    gt = raw_load_u8(cand, 0) ## i64
    if __gc_valid_heap_size?(st_addr, cand, 24, exact_slot) != 0 && ((ptr_load_u64(cand, 16) ## i64) & -256) == 0x5743_454C_4C21_2100
      # The cell of a captured variable (w_closure_cell_new)
      kind = 5
    elsif gt == 9
      if __gc_valid_heap_size?(st_addr, cand, 40, exact_slot) == 0
        return 0
      kind = 8
    elsif gt == 18
      if __gc_valid_heap_size?(st_addr, cand, 48, exact_slot) == 0
        return 0
      kind = 11
    else
      return 0

  if kind == 4 && (WClosureMetaView.at(cand)$gc_flags & 1) != 0
    # A borrowed block may occur inside a local array during GC.enable.
    return 0
  if kind == 2
    am = WArrayMetaView.at(cand)
    if am$size < 0 || am$cap < 0 || am$start < 0 || am$start + am$size > am$cap
      return 0
  elsif kind == 3
    hv = WHashMetaView.at(cand)
    if hv$used > hv$cap || (hv$cap != 0 && (hv$cap & (hv$cap - 1)) != 0)
      return 0
  elsif kind == 1
    om = WObjectMetaView.at(cand)
    ccnt = WRtCoreState.at(__rt_state())$class_count
    if om$class_id == 0 || (om$class_id ## u64) > ccnt
      return 0

  __gc_radix_insert(st_addr, cand, kind)
  __gc_promote_to_keep_locked(st_addr, cand, 0, kind)

  if kind == 1
    n = WObjectMetaView.at(cand)$ivar_count ## i64
    i = 0
    while i < n
      __gc_adopt_word_locked(st_addr, ptr_load_u64(cand + 8, i << 3) ## i64, 1)
      i += 1
  elsif kind == 2
    am2 = WArrayMetaView.at(cand)
    if (am2$ebits ## i64) == 65 && am2$slots != 0 && am2$size > 0
      sl = am2$slots ## i64
      st_i = am2$start ## i64
      sz = am2$size ## i64
      i = 0
      while i < sz
        __gc_adopt_word_locked(st_addr, ptr_load_u64(sl, (st_i + i) << 3) ## i64, 1)
        i += 1
  elsif kind == 3
    hv2 = WHashMetaView.at(cand)
    keys = hv2$keys ## i64
    vals = hv2$values ## i64
    if keys != 0 && vals != 0
      u2 = hv2$used ## i64
      i = 0
      while i < u2
        kw = ptr_load_u64(keys, i << 3) ## i64
        if kw != 4
          __gc_adopt_word_locked(st_addr, kw, 1)
          __gc_adopt_word_locked(st_addr, ptr_load_u64(vals, i << 3) ## i64, 1)
        i += 1
  elsif kind == 4
    cv = WClosureMetaView.at(cand)
    cnt = cv$capture_count ## i64
    caps = cv$captures ## i64
    if cnt > 0 && caps != 0
      i = 0
      while i < cnt
        entry = ptr_load_u64(caps, i << 3) ## i64
        if __gc_radix_lookup(st_addr, entry) != 0
          __gc_adopt_word_locked(st_addr, entry, 1)
        elsif entry == caps + ((cnt + i) << 3)
          __gc_adopt_word_locked(st_addr, ptr_load_u64(entry) ## i64, 1)
        else
          __gc_adopt_word_locked(st_addr, entry, 1)
        i += 1
  elsif kind == 5
    __gc_adopt_word_locked(st_addr, ptr_load_u64(cand) ## i64, 1)
  elsif kind == 8
    rv = WRopeView.at(cand)
    __gc_adopt_word_locked(st_addr, rv$left ## i64, 1)
    __gc_adopt_word_locked(st_addr, rv$right ## i64, 1)
    if rv$flat != 0
      __gc_adopt_word_locked(st_addr, rv$flat ## i64, 1)
  0

fn __gc_adopt_range_locked(st_addr, lo_in, hi_in) (i64, i64, i64) i64
  if lo_in == 0 || hi_in == 0
    return 0
  start_a = ((lo_in + 7) & -8) ## u64
  end_a = (hi_in & -8) ## u64
  if end_a <= start_a
    return 0
  if end_a - start_a > 67_108_864
    start_a = end_a - 67_108_864
  cur = start_a
  while cur < end_a
    __gc_adopt_word_locked(st_addr, ptr_load_u64(cur ## i64) ## i64, 0)
    cur += 8
  0

on macos
  fn __gc_adopt_binary_sections_locked(st_addr) (i64) i64
    cnt = __gc_dyld_image_count(0)
    sc = stack_alloc(80)
    raw_store_u64(sc + 16, 0x0000_4154_4144_5F5F)
    raw_store_u64(sc + 24, 0x0000_6174_6164_5F5F)
    raw_store_u64(sc + 32, 0x0000_0073_7362_5F5F)
    raw_store_u64(sc + 40, 0x6E6F_6D6D_6F63_5F5F)
    raw_store_u8(sc + 48, 0)
    raw_store_u64(sc + 56, 0x2F6D_6574_7379_532F)
    raw_store_u64(sc + 64, 0x6269_6C2F_7273_752F)
    i = 0
    while i < cnt
      skip = 0
      if i != 0
        nm = __gc_dyld_get_image_name(i)
        if nm == 0
          skip = 1
        elsif strncmp(nm, sc + 56, 8) == 0 || (strncmp(nm, sc + 64, 8) == 0 && raw_load_u8(nm, 8) == 47)
          skip = 1
        elsif raw_load_u8(nm, 0) == 47 && raw_load_u8(nm, 1) == 76 && raw_load_u8(nm, 9) == 65
          skip = 1
      if skip == 0
        hdr = __gc_dyld_get_image_header(i)
        if hdr != 0 && (raw_load_u32(hdr, 0) ## u64) == 0xFEED_FACF
          ptr_store_u64(sc, 0 ## u64)
          s1 = __gc_getsectiondata(hdr, sc + 16, sc + 24, sc)
          z1 = ptr_load_u64(sc) ## i64
          if s1 != 0 && z1 >= 8
            __gc_adopt_range_locked(st_addr, s1, s1 + z1)
          ptr_store_u64(sc, 0 ## u64)
          s2 = __gc_getsectiondata(hdr, sc + 16, sc + 32, sc)
          z2 = ptr_load_u64(sc) ## i64
          if s2 != 0 && z2 >= 8
            __gc_adopt_range_locked(st_addr, s2, s2 + z2)
          ptr_store_u64(sc, 0 ## u64)
          s3 = __gc_getsectiondata(hdr, sc + 16, sc + 40, sc)
          z3 = ptr_load_u64(sc) ## i64
          if s3 != 0 && z3 >= 8
            __gc_adopt_range_locked(st_addr, s3, s3 + z3)
      i += 1
    0

on linux
  fn __gc_adopt_binary_sections_locked(st_addr) (i64) i64
    __gc_visit_program_slots(__gc_adopt_root_fn_addr(0), st_addr)

fn __w_gc_adopt_root(val, ctx) (i64, i64) i64
  Tungsten.export!("__w_gc_adopt_root", "void(i64,ptr)")
  __gc_adopt_word_locked(ctx, val, 1)

fn __w_gc_adopt_range(lo, hi, ctx) (i64, i64, i64) i64
  Tungsten.export!("__w_gc_adopt_range", "void(ptr,ptr,ptr)")
  __gc_adopt_range_locked(ctx, lo, hi)

fn __gc_adopt_pre_gc_roots(st_addr, stack_anchor) (i64, i64) i64
  tp = __gc_get_or_create_tgc(st_addr, stack_anchor)
  pthread_mutex_lock(st_addr + 192)
  on linux
    WGcStateView.at(st_addr)$heap_ranges = __gc_read_heap_ranges(0) ## u64
  if tp != 0
    # A caller's variable may still be in a register.
    __gc_capture_regs_and_sp(tp + 96, tp + 16)
    __gc_adopt_range_locked(st_addr, tp + 96, tp + 416)
    top = WThreadGcView.at(tp)$stack_top ## i64
    sp = __gc_native_sp(tp, stack_anchor, __gc_adopt_range_fn_addr(0), st_addr)
    if top != 0 && sp != 0
      if (sp ## u64) <= (top ## u64)
        __gc_adopt_range_locked(st_addr, sp, top)
      else
        __gc_adopt_range_locked(st_addr, top, sp)
  __gc_adopt_binary_sections_locked(st_addr)
  a_root = __gc_adopt_root_fn_addr(0)
  w_rt_gc_scan_runtime_globals(a_root, st_addr)
  ccall_nobox("w_rt_gc_scan_os_thread_roots", a_root, st_addr)
  on linux
    free(WGcStateView.at(st_addr)$heap_ranges ## i64)
    WGcStateView.at(st_addr)$heap_ranges = 0
  pthread_mutex_unlock(st_addr + 192)
  0

# ---- Core Collection Driver ----

fn __gc_ensure_initialized(st_addr, stack_anchor) (i64, i64) i64
  st = WGcStateView.at(st_addr)
  if st$initialized != 0
    return 0
  st$initialized = 1
  __gc_get_or_create_tgc(st_addr, stack_anchor)

  ncpu = __gc_sysconf_ncpu(0)
  nw = ncpu > 1 ? (ncpu > 4 ? 4 : (ncpu - 1)) : 0
  i = 0
  while i < nw
    w_cnt = st$worker_count ## i64
    tid_slot = st_addr + 1008 + (w_cnt << 3)
    if pthread_create(tid_slot, 0, __gc_mark_worker_fn_addr(0), st_addr) == 0
      pthread_detach(ptr_load_u64(tid_slot) ## i64)
      st$worker_count = (w_cnt + 1) ## u64
    i += 1
  sw_slot = st_addr + 1040
  if pthread_create(sw_slot, 0, __gc_sweep_worker_fn_addr(0), st_addr) == 0
    pthread_detach(ptr_load_u64(sw_slot) ## i64)
    st$sweep_started = 1
  0

fn __gc_all_mutators_stopped_locked?(st_addr, caller) (i64, i64) i64
  tp = WGcStateView.at(st_addr)$threads_head ## i64
  while tp != 0
    if tp != caller && raw_atomic_load_u32(tp + 24) == 0
      return 0
    tp = WThreadGcView.at(tp)$next_ptr ## i64
  1

fn __gc_scan_thread_runtime_stacks(mb, tp) (i64, i64) i64
  tv = WThreadGcView.at(tp)
  jb = __jmpbuf_bytes()
  exc_slot = tv$exc_tls_slot ## i64
  if exc_slot != 0
    ef = ptr_load_u64(exc_slot) ## i64
    while ef != 0
      ft = WExceptionFrameTail.at(ef + jb)
      if ft$error != 0
        __gc_mark_word(mb, ft$error ## i64)
      ef = ft$prev ## i64
  ctls_slot = tv$core_tls_slot ## i64
  if ctls_slot != 0
    ctls_p = ptr_load_u64(ctls_slot) ## i64
    if ctls_p != 0
      ct = WRtCoreTls.at(ctls_p)
      bf = ct$block_return_stack ## i64
      while bf != 0
        bt = WBlockReturnTail.at(bf + jb)
        if bt$val != 0
          __gc_mark_word(mb, bt$val ## i64)
        bf = bt$prev ## i64
      cbuf = ct$cleanup_buf_ptr ## i64
      ctop = ct$cleanup_top
      if cbuf != 0 && ctop > 0
        ci = 0
        while ci < ctop
          cv = WCleanupEntryView.at(cbuf + (ci << 4))$val ## i64
          if cv != 0
            __gc_mark_word(mb, cv)
          ci += 1
      if ct$generic_ctor_recv != 0
        __gc_mark_word(mb, ct$generic_ctor_recv ## i64)
      if ct$wire_temp_arr != 0
        __gc_mark_word(mb, ct$wire_temp_arr ## i64)
      # Keyword arguments on their way to a method (__kwargs_slots_ptr).
      __gc_scan_memory_range(mb, ctls_p + 256, ctls_p + 352)
  0

fn __gc_promote_young_slow(st_addr, ep, ib, ek, fp, fl, add_old_p) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  raw_store_u8(fp, 0, (fl & 245) | 4)
  if ek == 3
    WHashMetaView.at(ep)$flags = WHashMetaView.at(ep)$flags | 64
  __gc_vec_push(st_addr + 712, ep, ib, ek)
  ptr_store_u64(add_old_p, (ptr_load_u64(add_old_p) ## u64) + (__gc_estimate_bytes(ep, ek, ib) ## u64))
  if __gc_kind_needs_old_remembered?(ep, ek) != 0
    __gc_vec_push(st_addr + 736, ep, ib, ek)
  0

fn __gc_partition_young_fast(st_addr, y_items, y_cnt, dead_items, dead_count_in, add_old_p) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.noinline!
  dead_count = dead_count_in
  p = y_items
  ep_end = y_items + (y_cnt << 4)
  while p < ep_end
    ep = ptr_load_u64(p) ## i64
    meta = ptr_load_u64(p, 8) ## i64
    ek = (meta >> 32) & 255
    fp = ek == 6 ? (ep + 13) : (ek == 2 ? (ep + 3) : __gc_flags_ptr(ep, ek))
    fl = fp != 0 ? (raw_load_u8(fp, 0) ## i64) : 2
    if (fl & 18) == 0
      __gc_radix_remove(st_addr, ep)
      if dead_items != 0
        dp = dead_items + (dead_count << 4)
        ptr_store_u64(dp, ep ## u64)
        ptr_store_u64(dp, 8, meta ## u64)
        dead_count += 1
      else
        __gc_free_one_dead(st_addr, ep, meta & 0xFFFF_FFFF, ek)
    elsif (fl & 16) == 0
      __gc_promote_young_slow(st_addr, ep, meta & 0xFFFF_FFFF, ek, fp, fl, add_old_p)
    p += 16
  dead_count

fn __gc_collect_internal(st_addr, full_major_in, pinned_new_ptr, promote_keep) (i64, i64, i64, i64) i64
  Tungsten.noinline!
  st = WGcStateView.at(st_addr)
  if st$initialized == 0
    return 0
  ts_buf = stack_alloc(32)
  root_mb = stack_alloc(4112)
  caller = __gc_get_or_create_tgc(st_addr, ts_buf)
  if caller != 0
    __gc_capture_regs_and_sp(caller + 96, caller + 16)

  pthread_mutex_lock(st_addr + 0)
  if raw_atomic_load_u64(st_addr + 680) != 0
    pthread_mutex_unlock(st_addr + 0)
    w_gc_safepoint_slow()
    return 0
  raw_atomic_store_u64(st_addr + 680, 1 ## u64)
  req_addr = __ll_gc_safepoint_addr()
  raw_atomic_store_u32(req_addr, 1)
  __gc_fence_seq_cst()

  waited = 0
  while __gc_all_mutators_stopped_locked?(st_addr, caller) == 0 && waited < 2500
    __gc_park_wait_100us(st_addr, ts_buf)
    waited += 1

  if __gc_all_mutators_stopped_locked?(st_addr, caller) == 0
    pthread_mutex_lock(st_addr + 192)
    st$young_defer_floor = ((st$young_bytes ## i64) + 8_388_608) ## u64
    pthread_mutex_unlock(st_addr + 192)
    raw_atomic_store_u32(req_addr, 0)
    raw_atomic_store_u64(st_addr + 680, 0 ## u64)
    pthread_cond_broadcast(st_addr + 128)
    pthread_mutex_unlock(st_addr + 0)
    return 0

  w_mem_guard_check(256)
  pthread_mutex_lock(st_addr + 192)

  # 1. Flush thread-local nursery buffers into g_gc_young + radix map.
  tp = st$threads_head ## i64
  while tp != 0
    if tp == caller || raw_atomic_load_u32(tp + 24) != 3
      __gc_flush_nursery_locked(st_addr, tp)
    tp = WThreadGcView.at(tp)$next_ptr ## i64

  full_major = full_major_in
  if full_major == 0 && (st$old_bytes ## i64) >= (st$old_threshold ## i64)
    full_major = 1
  st$mark_minor = (full_major != 0 ? 0 : 1) ## u64

  # 2. Seed roots into gray work queue.
  rmv = WGcMarkBufView.at(root_mb)
  rmv$count = 0
  rmv$st_ptr = st_addr ## u64

  if pinned_new_ptr != 0
    pk = __gc_radix_lookup(st_addr, pinned_new_ptr)
    if pk != 0
      __gc_mark_known(root_mb, pinned_new_ptr, pk)

  # 2a. Thread stacks, saved register snapshots, reuse slots, and unwind stacks.
  tp = st$threads_head ## i64
  while tp != 0
    tv = WThreadGcView.at(tp)
    if raw_atomic_load_u32(tp + 24) != 3
      __gc_scan_memory_range(root_mb, tp + 96, tp + 416)
      sp = __gc_native_sp(tp, tv$saved_sp ## i64, __gc_visit_range_fn_addr(0), root_mb)
      top = tv$stack_top ## i64
      if sp != 0 && top != 0
        if (sp ## u64) <= (top ## u64)
          __gc_scan_memory_range(root_mb, sp, top)
        else
          __gc_scan_memory_range(root_mb, top, sp)
      rcnt = tv$reuse_count ## i64
      rslots = tv$reuse_slots ## i64
      ri = 0
      while ri < rcnt
        sp_slot = ptr_load_u64(rslots, ri << 3) ## i64
        if sp_slot != 0
          __gc_mark_word(root_mb, ptr_load_u64(sp_slot) ## i64)
        ri += 1
      __gc_scan_thread_runtime_stacks(root_mb, tp)
    tp = tv$next_ptr ## i64

  # 2b. Binary __DATA / .bss globals.
  __gc_scan_binary_data_sections(root_mb)
  __gc_scan_state_blocks(root_mb)

  # 2c. Goroutines, runtime globals, and OS thread roots.
  v_root = __gc_visit_root_fn_addr(0)
  v_range = __gc_visit_range_fn_addr(0)
  ccall_nobox("w_rt_gc_scan_goroutines", v_root, v_range, root_mb)
  w_rt_gc_scan_runtime_globals(v_root, root_mb)
  ccall_nobox("w_rt_gc_scan_os_thread_roots", v_root, root_mb)

  # 2d. Mutable Keep roots.
  __gc_seed_roots(st_addr, root_mb, st$keep_root_items ## i64, st$keep_root_count ## i64)

  # 2e. Minor GC: remembered Old->Young containers + dirty Old Hashes.
  d_hashes = st$dirty_hashes ## i64
  d_cnt = st$dirty_count ## i64
  if st$mark_minor != 0
    pthread_mutex_lock(st_addr + 256)
    st$scan_items = st$old_mut_items
    st$scan_next = 0
    st$scan_count = st$old_mut_count
    st$mark_epoch = st$mark_epoch + 1
    pthread_cond_broadcast(st_addr + 320)
    pthread_mutex_unlock(st_addr + 256)
    i = 0
    while i < d_cnt
      dh = ptr_load_u64(d_hashes, i << 3) ## i64
      dhv = WHashMetaView.at(dh)
      dfl = __gc_atomic_load_u8(dh + 10)
      if (dfl & 16) == 0
        __gc_atomic_fetch_and_u8(dh + 10, 247)
        dhv$flags = dhv$flags | 64
        __gc_trace_children(root_mb, dh, 3)
      i += 1
    st$dirty_count = 0
  else
    i = 0
    while i < d_cnt
      dh = ptr_load_u64(d_hashes, i << 3) ## i64
      __gc_atomic_fetch_and_u8(dh + 10, 247)
      i += 1
    st$dirty_count = 0

  __gc_mark_buf_flush(root_mb)

  # 3. Parallel Mark to fixpoint (including zero-copy view -> parent retention).
  while true
    __gc_run_parallel_mark(st_addr)
    added = w_rt_gc_propagate_views(v_root, root_mb)
    __gc_mark_buf_flush(root_mb)
    if added == 0
      break

  w_rt_gc_prune_views()

  # 4. Partition survivors vs dead objects & clear radix bits with L1 chunk caching.
  y_cnt = st$young_count ## i64
  o_cnt = st$old_count ## i64
  max_dead = y_cnt + (full_major != 0 ? o_cnt : 0)
  dead_items = 0 ## i64
  dead_cap = 0 ## i64
  if max_dead > 0
    pthread_mutex_lock(st_addr + 448)
    if st$dead_recycle_ptr != 0 && (st$dead_recycle_cap ## i64) >= max_dead
      dead_items = st$dead_recycle_ptr ## i64
      dead_cap = st$dead_recycle_cap ## i64
      st$dead_recycle_ptr = 0
      st$dead_recycle_cap = 0
    pthread_mutex_unlock(st_addr + 448)
    if dead_items == 0
      dead_cap = max_dead < 65536 ? 65536 : max_dead
      dead_items = __gc_buffer_alloc(st$allocator ## i64, dead_cap << 4, false)
      if dead_items == 0
        dead_cap = 0
  dead_count = 0 ## i64

  if full_major != 0
    out_old = 0 ## i64
    new_old_bytes = 0 ## i64
    st$old_mut_count = 0 ## u64
    o_items = st$old_items ## i64
    i = 0
    while i < o_cnt
      oev2 = WGcEntryView.at(o_items + (i << 4))
      ep = oev2$ptr ## i64
      ib = oev2$init_bytes ## i64
      ek = oev2$kind ## i64
      fp = __gc_flags_ptr(ep, ek)
      fl = fp != 0 ? (raw_load_u8(fp, 0) ## i64) : 2
      if (fl & 16) == 0
        if (fl & 2) != 0
          raw_store_u8(fp, 0, (fl & 245) | 4)
          if ek == 3
            WHashMetaView.at(ep)$flags = WHashMetaView.at(ep)$flags | 64
          dout = WGcEntryView.at(o_items + (out_old << 4))
          dout$ptr = ep ## u64
          dout$init_bytes = ib ## u32
          dout$kind = ek ## u8
          out_old += 1
          new_old_bytes += __gc_estimate_bytes(ep, ek, ib)
          if __gc_kind_needs_old_remembered?(ep, ek) != 0
            __gc_vec_push(st_addr + 736, ep, ib, ek)
        else
          __gc_radix_remove(st_addr, ep)
          if dead_items != 0
            dev = WGcEntryView.at(dead_items + (dead_count << 4))
            dev$ptr = ep ## u64
            dev$init_bytes = ib ## u32
            dev$kind = ek ## u8
            dead_count += 1
          else
            __gc_free_one_dead(st_addr, ep, ib, ek)
      i += 1
    st$old_count = out_old ## u64
    st$old_bytes = new_old_bytes ## u64

  y_items = st$young_items ## i64
  add_old_p = stack_alloc(8)
  ptr_store_u64(add_old_p, 0 ## u64)
  dead_count = __gc_partition_young_fast(st_addr, y_items, y_cnt, dead_items, dead_count, add_old_p)
  st$old_bytes = st$old_bytes + (ptr_load_u64(add_old_p) ## u64)
  st$young_count = 0
  st$young_bytes = 0
  st$young_defer_floor = 0

  if full_major != 0
    next_th = (st$old_bytes ## i64) << 1
    # An explicit old threshold supplies the floor for subsequent cycles.
    # Still leave headroom for genuinely reachable long-lived data.
    floor_bytes = st$old_floor ## i64
    if next_th < floor_bytes
      next_th = floor_bytes
    st$old_threshold = next_th ## u64
    raw_atomic_fetch_add_u64(st_addr + 888, 1 ## u64)
  else
    raw_atomic_fetch_add_u64(st_addr + 880, 1 ## u64)

  promoted = 0 ## i64
  if promote_keep != 0
    o_items_k = st$old_items ## i64
    o_cnt_k = st$old_count ## i64
    ki = 0
    while ki < o_cnt_k
      kev = WGcEntryView.at(o_items_k + (ki << 4))
      __gc_promote_to_keep_locked(st_addr, kev$ptr ## i64, kev$init_bytes ## i64, kev$kind ## i64)
      promoted += 1
      ki += 1
    st$old_count = 0
    st$old_bytes = 0
    st$old_mut_count = 0

  pthread_mutex_unlock(st_addr + 192)

  # 5. Resume mutator threads immediately before concurrent background sweep!
  raw_atomic_store_u32(req_addr, 0)
  raw_atomic_store_u64(st_addr + 680, 0 ## u64)
  pthread_cond_broadcast(st_addr + 128)
  pthread_mutex_unlock(st_addr + 0)

  # 6. Hand dead list to concurrent background sweeper thread.
  __gc_enqueue_concurrent_sweep(st_addr, dead_items, dead_count, dead_cap)
  promoted

# ---- Runtime Fast-Path Nursery Registration & Barriers ----

fn __gc_register_flush_slow(st_addr, tp, ptr_i, ib, kind, bytes) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  trigger_auto = 0
  pthread_mutex_lock(st_addr + 192)
  st = WGcStateView.at(st_addr)
  if tp != 0
    __gc_flush_nursery_locked(st_addr, tp)
  else
    __gc_radix_insert(st_addr, ptr_i, kind)
    __gc_vec_push(st_addr + 688, ptr_i, ib, kind)
    st$young_bytes = st$young_bytes + (bytes ## u64)
  yth = st$young_threshold ## i64
  ydf = st$young_defer_floor ## i64
  eff_thresh = yth > ydf ? yth : ydf
  auto_on = raw_load_u8(__ll_gc_auto_addr(), 0) ## i64
  no_auto = tp != 0 ? (WThreadGcView.at(tp)$internal_no_auto ## i64) : 0
  stress = st$stress_every ## i64
  full = 0 ## i64
  if auto_on != 0 && no_auto == 0 && (raw_atomic_load_u64(st_addr + 680) ## i64) == 0
    if (st$young_bytes ## i64) >= eff_thresh
      trigger_auto = 1
    elsif stress != 0 && __gc_stress_due?(st_addr)
      trigger_auto = 1
      full = (((st$stress_count ## i64) / stress) & 1) == 0 ? 1 : 0
  pthread_mutex_unlock(st_addr + 192)

  if raw_atomic_load_u32(__ll_gc_safepoint_addr()) != 0
    w_gc_safepoint_slow()
  elsif trigger_auto != 0
    __gc_collect_internal(st_addr, full, ptr_i, 0)
  0

fn __gc_alloc_fresh_array_flush(tls_val, ap, total_bytes) (i64, i64, i64) i64
  Tungsten.noinline!
  __gc_register_flush_slow(__gc_state(), tls_val, ap, total_bytes, 2, total_bytes)
  0

fn w_gc_try_pop_nursery_array(ap) (i64) i64
  Tungsten.export!("w_gc_try_pop_nursery_array")
  Tungsten.inline!
  tls_val = ptr_load_u64(__ll_gc_tls_slot()) ## i64
  if tls_val >= 16 && raw_load_u8(ap, 0) == 194
    tv = WThreadGcView.at(tls_val)
    ncnt = tv$nursery_count ## i64
    if ncnt > 0
      ev = WGcEntryView.at(tls_val + 416 + ((ncnt - 1) << 4))
      if (ev$ptr ## i64) == ap && ev$kind == 2
        tv$nursery_count = (ncnt - 1) ## u64
        nb = (tv$nursery_bytes ## i64) - (ev$init_bytes ## i64)
        tv$nursery_bytes = (nb > 0 ? nb : 0) ## u64
        owner = __gc_array_owner(ap)
        raw_store_u8(ap, 3, owner != 0 ? 128 : 0)
        # w_gc_alloc_fresh_wval_array rewrites a parked block as `cap` 8-byte
        # slots, so only a block allocated for 8-byte slots may be parked.
        if tv$parked_arr_ptr == 0 && raw_load_u8(ap, 1) == 65
          tv$parked_arr_ptr = ap ## u64
          tv$parked_arr_cap = raw_load_u32(ap, 12)
          __guard_scrub(ap, 24)
        else
          __gc_buffer_free(owner, ap)
        return 1
  0

fn w_gc_alloc_fresh_wval_array(n) (i64) i64
  Tungsten.export!("w_gc_alloc_fresh_wval_array")
  Tungsten.inline!
  tls_val = ptr_load_u64(__ll_gc_tls_slot()) ## i64
  if tls_val < 16
    return 0
  total_bytes = 24 + (n << 3)
  tv = WThreadGcView.at(tls_val)
  ap = 0 ## i64
  owner = __gc_allocator()
  if tv$parked_arr_ptr != 0 && (tv$parked_arr_cap ## i64) == n
    ap = tv$parked_arr_ptr ## i64
    tv$parked_arr_ptr = 0
    owner = __gc_array_owner(ap)
  else
    ap = __gc_buffer_alloc(owner, total_bytes, false)
  ptr_store_u64(ap, (owner != 0 ? 0x8100_41C2 : 0x0100_41C2) ## u64)
  nu = n ## u64
  ptr_store_u64(ap, 8, nu | (nu << 32))
  ptr_store_u64(ap, 16, (ap + 24) ## u64)
  ncnt = tv$nursery_count ## i64
  if ncnt < 2048
    ev = WGcEntryView.at(tls_val + 416 + (ncnt << 4))
    ev$ptr = ap ## u64
    ev$init_bytes = total_bytes ## u32
    ev$kind = 2
    ncnt2 = ncnt + 1
    nbytes2 = (tv$nursery_bytes ## i64) + total_bytes
    tv$nursery_count = ncnt2 ## u64
    tv$nursery_bytes = nbytes2 ## u64
    if ncnt2 < 2048
      if nbytes2 < 4_194_304
        if raw_atomic_load_u32(__ll_gc_safepoint_addr()) == 0
          return (((ap ## u64) & 0x0000_FFFF_FFFF_FFFF) | 0xFFF4_0000_0000_0000) ## i64
  __gc_alloc_fresh_array_flush(tls_val, ap, total_bytes)
  (((ap ## u64) & 0x0000_FFFF_FFFF_FFFF) | 0xFFF4_0000_0000_0000) ## i64

fn w_gc_register_fresh_array(ap, bytes) (i64, i64) i64
  Tungsten.export!("w_gc_register_fresh_array")
  tls_val = ptr_load_u64(__ll_gc_tls_slot()) ## i64
  if tls_val >= 16
    tv = WThreadGcView.at(tls_val)
    ncnt = tv$nursery_count ## i64
    if ncnt < 2048
      ev = WGcEntryView.at(tls_val + 416 + (ncnt << 4))
      ev$ptr = ap ## u64
      ev$init_bytes = bytes ## u32
      ev$kind = 2
      ncnt2 = ncnt + 1
      nbytes2 = (tv$nursery_bytes ## i64) + bytes
      tv$nursery_count = ncnt2 ## u64
      tv$nursery_bytes = nbytes2 ## u64
      if ncnt2 < 2048 && nbytes2 < 4_194_304 && raw_atomic_load_u32(__ll_gc_safepoint_addr()) == 0
        return 0
    __gc_register_flush_slow(__gc_state(), tls_val, ap, bytes, 2, bytes)
    return 0
  if tls_val == 1
    raw_store_u8(ap, 3, 0)
    return 0
  raw_store_u8(ap, 3, 0)
  w_gc_register_slow(ap, 2, bytes)

fn w_gc_register_slow(ptr_i, kind_raw, bytes) (i64, i64, i64) i64
  Tungsten.export!("w_gc_register_slow", "void(ptr,i32,i64)", keep: true)
  Tungsten.inline!
  if ptr_i == 0
    return 0
  tls_val = ptr_load_u64(__ll_gc_tls_slot()) ## i64
  if tls_val == 1
    return 0
  kind = kind_raw & 255
  if kind == 6
    fl6 = raw_load_u8(ptr_i, 13) ## i64
    if (fl6 & 1) != 0
      return 0
    raw_store_u8(ptr_i, 13, fl6 | 1)
  else
    fp = __gc_flags_ptr(ptr_i, kind)
    if fp != 0
      fl = raw_load_u8(fp, 0) ## i64
      if (fl & 1) != 0
        return 0
      raw_store_u8(fp, 0, fl | 1)
    __gc_set_no_pool_flag(ptr_i, kind)

  ib = bytes > (0xFFFF_FFFF ## i64) ? (0xFFFF_FFFF ## i64) : bytes
  if tls_val >= 16
    tv = WThreadGcView.at(tls_val)
    ncnt = tv$nursery_count ## i64
    if ncnt < 2048
      ev = WGcEntryView.at(tls_val + 416 + (ncnt << 4))
      ev$ptr = ptr_i ## u64
      ev$init_bytes = ib ## u32
      ev$kind = kind ## u8
      ncnt2 = ncnt + 1
      nbytes2 = (tv$nursery_bytes ## i64) + bytes
      tv$nursery_count = ncnt2 ## u64
      tv$nursery_bytes = nbytes2 ## u64
      if ncnt2 < 2048 && nbytes2 < 4_194_304 && raw_atomic_load_u32(__ll_gc_safepoint_addr()) == 0
        return 0

  st_addr = __gc_state()
  reg_anch = stack_alloc(8)
  tp = tls_val >= 16 ? tls_val : __gc_get_or_create_tgc(st_addr, reg_anch)
  if tp != 0 && tls_val < 16
    tv2 = WThreadGcView.at(tp)
    ncnt0 = tv2$nursery_count ## i64
    if ncnt0 < 2048
      ev2 = WGcEntryView.at(tp + 416 + (ncnt0 << 4))
      ev2$ptr = ptr_i ## u64
      ev2$init_bytes = ib ## u32
      ev2$kind = kind ## u8
      tv2$nursery_count = (ncnt0 + 1) ## u64
      tv2$nursery_bytes = tv2$nursery_bytes + (bytes ## u64)
      if ncnt0 + 1 < 2048 && raw_atomic_load_u32(__ll_gc_safepoint_addr()) == 0
        return 0
  __gc_register_flush_slow(st_addr, tp, ptr_i, ib, kind, bytes)

fn w_gc_write_barrier_hash_slow(hp) (i64) i64
  Tungsten.export!("w_gc_write_barrier_hash_slow", "void(ptr)")
  Tungsten.cold!
  if hp == 0
    return 0
  hv = WHashMetaView.at(hp)
  hv$flags = hv$flags & 191
  if (hv$gc_flags & 24) != 0
    return 0
  st_addr = __gc_state()
  pthread_mutex_lock(st_addr + 192)
  fl = hv$gc_flags ## i64
  if (fl & 28) == 4
    hv$gc_flags = (fl | 8) ## u8
    hv$flags = hv$flags & 191
    st = WGcStateView.at(st_addr)
    dcnt = st$dirty_count ## i64
    dcap = st$dirty_cap ## i64
    darr = st$dirty_hashes ## i64
    if dcnt == dcap
      ncap = dcap > 0 ? (dcap << 1) : 256
      nd = __gc_buffer_resize(st$allocator ## i64, darr, ncap << 3)
      if nd != 0
        darr = nd
        dcap = ncap
        st$dirty_hashes = darr ## u64
        st$dirty_cap = dcap ## u64
    if dcnt < dcap
      ptr_store_u64(darr, dcnt << 3, hp ## u64)
      st$dirty_count = (dcnt + 1) ## u64
  pthread_mutex_unlock(st_addr + 192)
  0

fn w_gc_register_reuse_slot_slow(slot) (i64) i64
  Tungsten.export!("w_gc_register_reuse_slot_slow", "void(ptr)")
  Tungsten.cold!
  if slot == 0
    return 0
  st_addr = __gc_state()
  tp = __gc_get_or_create_tgc(st_addr, slot)
  if tp == 0
    return 0
  tv = WThreadGcView.at(tp)
  rcnt = tv$reuse_count ## i64
  rcap = tv$reuse_cap ## i64
  rslots = tv$reuse_slots ## i64
  i = 0
  while i < rcnt
    if (ptr_load_u64(rslots, i << 3) ## i64) == slot
      return 0
    i += 1
  if rcnt == rcap
    ncap = rcap > 0 ? (rcap << 1) : 16
    ns = __gc_buffer_resize(__gc_allocator(), rslots, ncap << 3)
    if ns == 0
      return 0
    rslots = ns
    tv$reuse_slots = rslots ## u64
    tv$reuse_cap = ncap ## u64
  ptr_store_u64(rslots, rcnt << 3, slot ## u64)
  tv$reuse_count = (rcnt + 1) ## u64
  0

fn w_gc_mark_roots() i64
  Tungsten.export!("w_gc_mark_roots", "void")
  0

# ---- Public User-Facing GC API (core/gc.w) ----

fn w_gc_enable() i64
  Tungsten.export!("w_gc_enable")
  anch = stack_alloc(8)
  auto_p = __ll_gc_auto_addr()
  track_p = __ll_gc_track_addr()
  was_disabled = raw_load_u8(auto_p, 0) == 0
  first_track = raw_load_u8(track_p, 0) == 0
  st_addr = __gc_state()
  __gc_ensure_initialized(st_addr, anch)
  if first_track
    __gc_adopt_pre_gc_roots(st_addr, anch)
  raw_store_u32(track_p, 0, 1)
  raw_store_u32(auto_p, 0, 1)
  was_disabled ? 2 : 1

fn w_gc_disable() i64
  Tungsten.export!("w_gc_disable")
  auto_p = __ll_gc_auto_addr()
  was_disabled = raw_load_u8(auto_p, 0) == 0
  raw_store_u32(auto_p, 0, 0)
  was_disabled ? 2 : 1

fn w_gc_enabled_p() i64
  Tungsten.export!("w_gc_enabled_p")
  raw_load_u8(__ll_gc_auto_addr(), 0) != 0 ? 2 : 1

fn w_gc_tracking_p() i64
  Tungsten.export!("w_gc_tracking_p")
  raw_load_u8(__ll_gc_track_addr(), 0) != 0 ? 2 : 1

fn w_gc_start(full_mark) (i64) i64
  Tungsten.export!("w_gc_start")
  st_addr = __gc_state()
  if WGcStateView.at(st_addr)$initialized != 0
    full = (full_mark != 1 && full_mark != 0) ? 1 : 0
    __gc_collect_internal(st_addr, full, 0, 0)
  0

fn w_gc_minor() i64
  Tungsten.export!("w_gc_minor")
  st_addr = __gc_state()
  if WGcStateView.at(st_addr)$initialized != 0
    __gc_collect_internal(st_addr, 0, 0, 0)
  0

fn w_gc_major() i64
  Tungsten.export!("w_gc_major")
  st_addr = __gc_state()
  if WGcStateView.at(st_addr)$initialized != 0
    __gc_collect_internal(st_addr, 1, 0, 0)
  0

fn w_gc_wait_sweep() i64
  Tungsten.export!("w_gc_wait_sweep")
  st_addr = __gc_state()
  st = WGcStateView.at(st_addr)
  if st$sweep_started == 0
    return 0
  pthread_mutex_lock(st_addr + 448)
  while st$sweep_head != 0 || st$sweep_busy != 0 || st$sweep_waiting != 0
    pthread_cond_wait(st_addr + 576, st_addr + 448)
  pthread_mutex_unlock(st_addr + 448)
  0

fn w_gc_keep(val) (i64) i64
  Tungsten.export!("w_gc_keep")
  cand = __gc_extract_cand(val)
  if cand == 0
    return val
  st_addr = __gc_state()
  tp = ptr_load_u64(__ll_gc_tls_slot()) ## i64
  pthread_mutex_lock(st_addr + 192)
  if tp >= 16
    __gc_flush_nursery_locked(st_addr, tp)
  kind = __gc_radix_lookup(st_addr, cand)
  if kind != 0
    __gc_promote_to_keep_locked(st_addr, cand, 0, kind)
  pthread_mutex_unlock(st_addr + 192)
  val

fn w_gc_keep_all() i64
  Tungsten.export!("w_gc_keep_all")
  st_addr = __gc_state()
  st = WGcStateView.at(st_addr)
  if st$initialized == 0
    return 0xFFFA_0000_0000_0000
  promoted = __gc_collect_internal(st_addr, 1, 0, 1)
  w_int(promoted)

fn w_gc_count() i64
  Tungsten.export!("w_gc_count")
  st_addr = __gc_state()
  c = raw_atomic_load_u64(st_addr + 880) + raw_atomic_load_u64(st_addr + 888)
  w_int(c ## i64)

fn w_gc_young_threshold_get() i64
  Tungsten.export!("w_gc_young_threshold_get")
  w_int(WGcStateView.at(__gc_state())$young_threshold ## i64)

fn w_gc_young_threshold_set(bytes_wv) (i64) i64
  Tungsten.export!("w_gc_young_threshold_set")
  st = WGcStateView.at(__gc_state())
  v = w_to_i64(bytes_wv)
  if v >= 65536
    st$young_threshold = v ## u64
  w_int(st$young_threshold ## i64)

fn w_gc_old_threshold_get() i64
  Tungsten.export!("w_gc_old_threshold_get")
  w_int(WGcStateView.at(__gc_state())$old_threshold ## i64)

fn w_gc_old_threshold_set(bytes_wv) (i64) i64
  Tungsten.export!("w_gc_old_threshold_set")
  st = WGcStateView.at(__gc_state())
  v = w_to_i64(bytes_wv)
  if v >= 262144
    st$old_floor = v ## u64
    st$old_threshold = v ## u64
  w_int(st$old_threshold ## i64)

-> __gc_stats_set_sym_int(h, sym_lit, val_i)
  w_hash_set(h ## i64, wvalue_bits(sym_lit), w_int(val_i ## i64))

fn w_gc_stats() i64
  Tungsten.export!("w_gc_stats")
  st_addr = __gc_state()
  st = WGcStateView.at(st_addr)
  young_objs = 0 ## i64
  young_b = 0 ## i64
  pthread_mutex_lock(st_addr + 192)
  tp = st$threads_head ## i64
  while tp != 0
    tv = WThreadGcView.at(tp)
    young_objs += (tv$nursery_count ## i64)
    young_b += (tv$nursery_bytes ## i64) - (st$stress_bias ## i64)
    tp = tv$next_ptr ## i64
  young_objs += (st$young_count ## i64)
  old_objs = st$old_count ## i64
  keep_objs = st$keep_all_count ## i64
  young_b += (st$young_bytes ## i64)
  old_b = st$old_bytes ## i64
  keep_b = st$keep_bytes ## i64
  dirs = st$radix_dirs ## i64
  leaves = st$radix_leaves ## i64
  indexed = st$radix_entries ## i64
  table_bytes = (st$l1_ptr != 0 ? 131072 : 0) + dirs * 131080 + leaves * 73736
  pthread_mutex_unlock(st_addr + 192)

  owner = st$allocator ## i64
  reserved = 0 ## i64
  peak = 0 ## i64
  blocks = 0 ## i64
  payload = 0 ## i64
  maps = 0 ## i64
  unmaps = 0 ## i64
  if owner != 0
    pool = WGcBufferPool.at(owner)
    pthread_mutex_lock(owner)
    reserved = pool$mapped ## i64
    peak = pool$peak ## i64
    blocks = pool$blocks ## i64
    payload = pool$payload ## i64
    maps = pool$maps ## i64
    unmaps = pool$unmaps ## i64
    pthread_mutex_unlock(owner)

  minor_c = raw_atomic_load_u64(st_addr + 880) ## i64
  major_c = raw_atomic_load_u64(st_addr + 888) ## i64
  swept_o = raw_atomic_load_u64(st_addr + 896) ## i64
  swept_b = raw_atomic_load_u64(st_addr + 904) ## i64

  self_t = ptr_load_u64(__ll_gc_tls_slot()) ## i64
  if self_t >= 16
    WThreadGcView.at(self_t)$internal_no_auto = 1
  h = w_hash_new()
  w_hash_set(h, wvalue_bits(:enabled), raw_load_u8(__ll_gc_auto_addr(), 0) != 0 ? 2 : 1)
  w_hash_set(h, wvalue_bits(:tracking), raw_load_u8(__ll_gc_track_addr(), 0) != 0 ? 2 : 1)
  __gc_stats_set_sym_int(h, :count, minor_c + major_c)
  __gc_stats_set_sym_int(h, :minor_count, minor_c)
  __gc_stats_set_sym_int(h, :major_count, major_c)
  __gc_stats_set_sym_int(h, :live_objects, young_objs + old_objs + keep_objs)
  __gc_stats_set_sym_int(h, :young_objects, young_objs)
  __gc_stats_set_sym_int(h, :old_objects, old_objs)
  __gc_stats_set_sym_int(h, :keep_objects, keep_objs)
  __gc_stats_set_sym_int(h, :live_bytes, young_b + old_b + keep_b)
  __gc_stats_set_sym_int(h, :young_bytes, young_b)
  __gc_stats_set_sym_int(h, :old_bytes, old_b)
  __gc_stats_set_sym_int(h, :keep_bytes, keep_b)
  __gc_stats_set_sym_int(h, :swept_objects, swept_o)
  __gc_stats_set_sym_int(h, :swept_bytes, swept_b)
  __gc_stats_set_sym_int(h, :young_threshold, st$young_threshold ## i64)
  __gc_stats_set_sym_int(h, :old_threshold, st$old_threshold ## i64)
  __gc_stats_set_sym_int(h, :worker_threads, st$worker_count ## i64)
  __gc_stats_set_sym_int(h, :radix_entries, indexed)
  __gc_stats_set_sym_int(h, :radix_directories, dirs)
  __gc_stats_set_sym_int(h, :radix_leaves, leaves)
  __gc_stats_set_sym_int(h, :radix_bytes, table_bytes)
  w_hash_set(h, wvalue_bits(:mapped_allocator), owner != 0 ? 2 : 1)
  __gc_stats_set_sym_int(h, :mapped_bytes, reserved)
  __gc_stats_set_sym_int(h, :mapped_peak_bytes, peak)
  __gc_stats_set_sym_int(h, :mapped_blocks, blocks)
  __gc_stats_set_sym_int(h, :mapped_payload_bytes, payload)
  __gc_stats_set_sym_int(h, :mapped_allocations, maps)
  __gc_stats_set_sym_int(h, :mapped_releases, unmaps)
  if self_t >= 16
    WThreadGcView.at(self_t)$internal_no_auto = 0
  h
