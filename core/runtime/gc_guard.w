# Checked heap blocks: TUNGSTEN_GC_GUARD=1.
#
# In this mode every block the runtime takes from malloc is followed by a guard
# zone, filled with a pattern when it is handed out, and filled with another one
# when it is released. Guard zones are checked when a block is released, when a
# collection starts and at exit. Released blocks wait in a ring before libc gets
# them back, so a write through a stale pointer shows up as damage to their fill
# and a read through one returns the fill instead of plausible data. Damage is
# reported with the block's address, size, kind and allocation site, and the
# program aborts.
#
# The runtime's raw_malloc, raw_calloc, raw_realloc and raw_free call through the
# words of WRuntimeWord, which hold libc's functions until w_mem_guard_init puts
# the four entry points below there. WRuntimeWord.guard holds the address of
# WGuardState, or 0 while the mode is off.
#
# A block starts where libc put it, and its records live in a table on the side.
# A pointer the table does not know (strdup, getline, a block older than the
# mode, memory of the program's own raw_malloc) goes to libc unchanged. Memory
# from mmap has no guard zones: slabs, goroutine stacks, aligned arrays.
#
# This file must not allocate through the runtime: its lock is not recursive, and
# a report can come in the middle of a collection. A string literal counts,
# because the runtime builds its literals each time they are evaluated, so the
# text of a report comes from __rt_text.

+ WGuardState
  - data (raw)
    u8[64] lock
    u64 records       # live blocks, dense, 128 bytes each
    u64 count
    u64 cap
    u64 index         # u32 slots by address: record number + 1, 0 when empty
    u64 index_mask
    u64 ring          # released blocks, oldest first, same record
    u64 ring_head
    u64 ring_count
    u64 ring_bytes

+ WGuardRecord
  - data (raw)
    u64 ptr
    u64 size
    u64[7] made_at    # return addresses, innermost first, 0 when unknown
    u64[7] freed_at

# ---- Shared Word, libc & Call Stack ----

fn __guard_state_slot(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @cvar.WRuntimeWord.guard to i64
      ret i64 %i
  IR

fn __guard_state() i64
  Tungsten.alwaysinline!
  ptr_load_u64(__guard_state_slot(0)) ## i64

# libc itself: ccall does not go through the raw_* helpers.
fn __guard_libc_malloc(n) (i64) i64
  Tungsten.alwaysinline!
  ccall_nobox("malloc", n)

fn __guard_libc_calloc(count, each) (i64 i64) i64
  Tungsten.alwaysinline!
  ccall_nobox("calloc", count, each)

fn __guard_libc_realloc(p, n) (i64 i64) i64
  Tungsten.alwaysinline!
  ccall_nobox("realloc", p, n)

fn __guard_libc_free(p) (i64) i64
  Tungsten.alwaysinline!
  ccall_nobox("free", p)
  0

# Return address of the function this is inlined into. Reading it from the frame
# instead of llvm.returnaddress is what both backends support.
fn __guard_return_address(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = call ptr @llvm.frameaddress.p0(i32 0)
      %at = getelementptr i8, ptr %fp, i64 8
      %r = load i64, ptr %at, align 8
      ret i64 %r
  IR

# Fill seven return addresses, starting with `ra`. backtrace() walks frame
# pointers on macOS and stops early on a goroutine's stack. Linux needs unwind
# tables that Cinder's output does not carry, so only `ra` is recorded there.
fn __guard_capture(dst, ra) (i64, i64) i64
  Tungsten.noinline!
  memset(dst, 0, 56)
  ptr_store_u64(dst, ra ## u64)
  on macos
    pcs = stack_alloc(128) ## i64
    n = (ccall_nobox("backtrace", pcs, 16) ## i64) & 0xFFFF_FFFF ## i64
    i = 0 ## i64
    while i < n && (ptr_load_u64(pcs, i << 3) ## i64) != ra
      i += 1
    k = 1 ## i64
    i += 1
    while i < n && k < 7
      ptr_store_u64(dst, k << 3, ptr_load_u64(pcs, i << 3))
      k += 1
      i += 1
  0

# ---- Table Of Live Blocks ----

fn __guard_hash(p) (i64) i64
  Tungsten.alwaysinline!
  h = ((p ## u64) >> 4) * 0x9E37_79B9_7F4A_7C15
  (h >> 32) ## i64

fn __guard_record(recs, n) (i64, i64) i64
  Tungsten.alwaysinline!
  recs + (n << 7)

# Index slot of block `p`, or -1.
fn __guard_find(gs, p) (i64, i64) i64
  gv = WGuardState.at(gs)
  index = gv$index ## i64
  mask = gv$index_mask ## i64
  recs = gv$records ## i64
  i = __guard_hash(p) & mask
  while true
    n = raw_load_u32(index, i << 2) ## i64
    if n == 0
      return -1
    if (ptr_load_u64(__guard_record(recs, n - 1)) ## i64) == p
      return i
    i = (i + 1) & mask
  -1

fn __guard_index_put(gs, p, n) (i64, i64, i64) i64
  gv = WGuardState.at(gs)
  index = gv$index ## i64
  mask = gv$index_mask ## i64
  i = __guard_hash(p) & mask
  while raw_load_u32(index, i << 2) != 0
    i = (i + 1) & mask
  raw_store_u32(index, i << 2, n)
  0

fn __guard_map(bytes) (i64) i64
  p = __slab_mmap_anon_rw(bytes)
  if p == 0 || p == -1
    raw_atomic_store_u64(__guard_state_slot(0), 0 ## u64)
    __guard_say(5)
    __guard_say(11)
    abort()
  p

fn __guard_grow(gs) (i64) i64
  Tungsten.noinline!
  gv = WGuardState.at(gs)
  cap = gv$cap ## i64
  cnt = gv$count ## i64
  recs = __guard_map(cap << 8)
  memcpy(recs, gv$records ## i64, cnt << 7)
  munmap(gv$records ## i64, cap << 7)
  munmap(gv$index ## i64, (gv$index_mask ## i64) * 4 + 4)
  gv$records = recs ## u64
  gv$cap = (cap << 1) ## u64
  # Four slots per record: at most a quarter full.
  gv$index = __guard_map(cap << 5) ## u64
  gv$index_mask = ((cap << 3) - 1) ## u64
  i = 0 ## i64
  while i < cnt
    __guard_index_put(gs, ptr_load_u64(__guard_record(recs, i)) ## i64, i + 1)
    i += 1
  0

# Drop the record at index slot `slot`: the last record takes its place, and the
# slots behind it close up so that lookups need no tombstones.
fn __guard_remove(gs, slot) (i64, i64) i64
  gv = WGuardState.at(gs)
  index = gv$index ## i64
  mask = gv$index_mask ## i64
  recs = gv$records ## i64
  n = raw_load_u32(index, slot << 2) ## i64
  last = gv$count ## i64
  if n != last
    from = __guard_record(recs, last - 1)
    raw_store_u32(index, __guard_find(gs, ptr_load_u64(from) ## i64) << 2, n)
    memcpy(__guard_record(recs, n - 1), from, 128)
  gv$count = (last - 1) ## u64
  i = slot
  j = slot
  while true
    j = (j + 1) & mask
    m = raw_load_u32(index, j << 2) ## i64
    if m == 0
      break
    home = __guard_hash(ptr_load_u64(__guard_record(recs, m - 1)) ## i64) & mask
    if ((j - home) & mask) >= ((j - i) & mask)
      raw_store_u32(index, i << 2, m)
      i = j
  raw_store_u32(index, i << 2, 0)
  0

# ---- Report ----

fn __guard_say(n) (i64) i64
  __rt_write_cstr_fd(2, __rt_text(n))

# Up to seven characters packed in a word, for text too short to be a pointer to
# a slab string.
fn __guard_say_word(chars) (i64) i64
  buf = stack_alloc(8) ## i64
  ptr_store_u64(buf, chars ## u64)
  write(2, buf, strlen(buf))
  0

fn __guard_say_num(v, base) (i64, i64) i64
  buf = stack_alloc(32) ## i64
  i = 32 ## i64
  u = v ## u64
  while true
    d = (u % (base ## u64)) ## i64
    i -= 1
    raw_store_u8(buf, i, d < 10 ? (48 + d) : (87 + d))
    u = u / (base ## u64)
    if u == 0
      break
  write(2, buf + i, 32 - i)
  0

# "    name + offset  (image + offset)". Cinder's executables have no local
# symbols: there the image offset is what identifies the code.
fn __guard_say_frames(title, frames) (i64, i64) i64
  if ptr_load_u64(frames) == 0
    return 0
  __guard_say(title)
  info = stack_alloc(32) ## i64
  k = 0 ## i64
  while k < 7
    pc = ptr_load_u64(frames, k << 3) ## i64
    if pc == 0
      break
    memset(info, 0, 32)
    ccall_nobox("dladdr", pc, info)
    image = ptr_load_u64(info) ## i64
    base = ptr_load_u64(info, 8) ## i64
    sym = ptr_load_u64(info, 16) ## i64
    at = ptr_load_u64(info, 24) ## i64
    __guard_say_word(0x20_2020_2020_2020)
    if sym != 0 && at > base
      write(2, sym, strlen(sym))
      __guard_say_word(0x78_3020_2B20)
      __guard_say_num(pc - at, 16)
      __guard_say_word(0x2020_2020)
    if image != 0
      write(2, image, strlen(image))
      __guard_say_word(0x78_3020_2B20)
      __guard_say_num(pc - base, 16)
    else
      __guard_say_word(0x7830)
      __guard_say_num(pc, 16)
    __guard_say_word(0x0A)
    k += 1
  0

# Say what happened to the block of `rec`, an __rt_text of 1 to 4, and abort. `at`
# is the first changed byte, relative to the block, or -1. The guard is off from
# here on, because the report itself may allocate, and the lock stays held so
# that no other thread reports the same damage.
fn __guard_report(gs, rec, what, at) (i64, i64, i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  raw_atomic_store_u64(__guard_state_slot(0), 0 ## u64)
  rv = WGuardRecord.at(rec)
  p = rv$ptr ## i64
  size = rv$size ## i64
  kind = __gc_kind_of_block(p)
  __guard_say(5)
  __guard_say(what)
  __guard_say(6)
  __guard_say_num(p, 16)
  __guard_say_word(0x20_657A_6973_202C)
  __guard_say_num(size, 10)
  __guard_say(12 + kind)
  if at >= 0
    __guard_say(7)
    __guard_say_num(at, 10)
    __guard_say(8)
    lim = size + 32
    i = at
    while i < at + 32 && i < lim
      __guard_say_word(0x20)
      b = raw_load_u8(p, i) ## i64
      __guard_say_num(b >> 4, 16)
      __guard_say_num(b & 15, 16)
      i += 1
  __guard_say_word(0x0A)
  __guard_say_frames(9, rec + 16)
  __guard_say_frames(10, rec + 72)
  fflush(ccall_nobox("__rt_stdout_ptr"))
  abort()
  0

# ---- Fill & Check ----

# First byte of [p, p + n) that is not `b`, or -1.
fn __guard_scan(p, n, b) (i64, i64, i64) i64
  word = b * 0x0101_0101_0101_0101
  i = 0 ## i64
  while i + 8 <= n
    if (raw_load_u64(p, i) ## i64) != word
      break
    i += 8
  while i < n
    if raw_load_u8(p, i) != b
      return i
    i += 1
  -1

fn __guard_check_live(gs, rec, what) (i64, i64, i64) i64
  Tungsten.alwaysinline!
  p = ptr_load_u64(rec) ## i64
  size = ptr_load_u64(rec, 8) ## i64
  z = p + size
  w = 0xFDFD_FDFD_FDFD_FDFD ## u64
  if raw_load_u64(z, 0) != w || raw_load_u64(z, 8) != w || raw_load_u64(z, 16) != w || raw_load_u64(z, 24) != w
    __guard_report(gs, rec, what, size + __guard_scan(z, 32, 0xFD))
  0

fn __guard_check_released(gs, rec, limit) (i64, i64, i64) i64
  p = ptr_load_u64(rec) ## i64
  n = (ptr_load_u64(rec, 8) ## i64) + 32
  bad = __guard_scan(p, n < limit ? n : limit, 0xDD)
  if bad >= 0
    __guard_report(gs, rec, 3, bad)
  0

# ---- The Four Entry Points ----
#
# The runtime calls them from startup on, so they pass requests on to libc once a
# report has cleared the state word.

fn __guard_add(gs, p, n, ra) (i64, i64, i64, i64) i64
  site = stack_alloc(56) ## i64
  __guard_capture(site, ra)
  memset(p + n, 0xFD, 32)
  pthread_mutex_lock(gs)
  gv = WGuardState.at(gs)
  # libc handed out an address the table still lists: something outside the
  # runtime released that block. Its record is stale.
  slot = __guard_find(gs, p)
  if slot >= 0
    __guard_remove(gs, slot)
  if gv$count == gv$cap
    __guard_grow(gs)
  cnt = gv$count ## i64
  rec = __guard_record(gv$records ## i64, cnt)
  rv = WGuardRecord.at(rec)
  rv$ptr = p ## u64
  rv$size = n ## u64
  memcpy(rec + 16, site, 56)
  memset(rec + 72, 0, 56)
  gv$count = (cnt + 1) ## u64
  __guard_index_put(gs, p, cnt + 1)
  pthread_mutex_unlock(gs)
  p

fn __guard_size_ok?(n) (i64) bool
  n >= 0 && n < 0x0000_7FFF_FFFF_0000

fn w_mem_guard_malloc(n) (i64) i64
  Tungsten.export!("w_mem_guard_malloc", "ptr(i64)")
  Tungsten.cold!
  Tungsten.noinline!
  ra = __guard_return_address(0)
  gs = __guard_state()
  if gs == 0
    return __guard_libc_malloc(n)
  p = __guard_size_ok?(n) ? __guard_libc_malloc(n + 32) : 0
  if p == 0
    return 0
  memset(p, 0xCD, n)
  __guard_add(gs, p, n, ra)

fn w_mem_guard_calloc(count, each) (i64 i64) i64
  Tungsten.export!("w_mem_guard_calloc", "ptr(i64,i64)")
  Tungsten.cold!
  Tungsten.noinline!
  ra = __guard_return_address(0)
  gs = __guard_state()
  if gs == 0
    return __guard_libc_calloc(count, each)
  ok = __guard_size_ok?(count) && __guard_size_ok?(each) && (each == 0 || count <= 0x0000_7FFF_FFFF_0000 / each)
  n = count * each
  p = ok ? __guard_libc_calloc(1, n + 32) : 0
  if p == 0
    return 0
  __guard_add(gs, p, n, ra)

# Always moves the block, so an interior pointer kept across a resize is stale
# on the first resize and not only on the one that happens to move.
fn w_mem_guard_realloc(q, n) (i64 i64) i64
  Tungsten.export!("w_mem_guard_realloc", "ptr(ptr,i64)")
  Tungsten.cold!
  Tungsten.noinline!
  ra = __guard_return_address(0)
  gs = __guard_state()
  if gs == 0
    return __guard_libc_realloc(q, n)
  old = 0 ## i64
  if q != 0
    pthread_mutex_lock(gs)
    slot = __guard_find(gs, q)
    if slot >= 0
      rec = __guard_record(WGuardState.at(gs)$records ## i64, (raw_load_u32(WGuardState.at(gs)$index ## i64, slot << 2) ## i64) - 1)
      old = ptr_load_u64(rec, 8) ## i64
    pthread_mutex_unlock(gs)
    if slot < 0
      return __guard_libc_realloc(q, n)
  p = __guard_size_ok?(n) ? __guard_libc_malloc(n + 32) : 0
  if p == 0
    return 0
  keep = old < n ? old : n
  memcpy(p, q, keep)
  memset(p + keep, 0xCD, n - keep)
  __guard_add(gs, p, n, ra)
  if q != 0
    __guard_release(gs, q, ra)
  p

fn w_mem_guard_free(p) (i64) i64
  Tungsten.export!("w_mem_guard_free", "void(ptr)")
  Tungsten.cold!
  Tungsten.noinline!
  ra = __guard_return_address(0)
  gs = __guard_state()
  if gs == 0
    __guard_libc_free(p)
  elsif p != 0
    __guard_release(gs, p, ra)
  0

fn __guard_release(gs, p, ra) (i64, i64, i64) i64
  site = stack_alloc(56) ## i64
  __guard_capture(site, ra)
  pthread_mutex_lock(gs)
  gv = WGuardState.at(gs)
  ring = gv$ring ## i64
  slot = __guard_find(gs, p)
  if slot < 0
    i = 0 ## i64
    while i < (gv$ring_count ## i64)
      old = ring + ((((gv$ring_head ## i64) + i) & 8191) << 7)
      if (ptr_load_u64(old) ## i64) == p
        __guard_report(gs, old, 4, -1)
      i += 1
    pthread_mutex_unlock(gs)
    __guard_libc_free(p)
    return 0
  rec = __guard_record(gv$records ## i64, (raw_load_u32(gv$index ## i64, slot << 2) ## i64) - 1)
  memcpy(rec + 72, site, 56)
  __guard_check_live(gs, rec, 1)
  size = ptr_load_u64(rec, 8) ## i64
  memset(p, 0xDD, size + 32)
  # Up to 8192 blocks and 32 MiB wait in the ring. The oldest go back to libc.
  while (gv$ring_count ## i64) > 0 && ((gv$ring_count ## i64) == 8192 || (gv$ring_bytes ## i64) + size > 33_554_432)
    old = ring + (((gv$ring_head ## i64) & 8191) << 7)
    __guard_check_released(gs, old, 0x7FFF_FFFF_FFFF_FFFF)
    gv$ring_head = gv$ring_head + 1
    gv$ring_count = gv$ring_count - 1
    gv$ring_bytes = gv$ring_bytes - ptr_load_u64(old, 8)
    __guard_libc_free(ptr_load_u64(old) ## i64)
  memcpy(ring + ((((gv$ring_head ## i64) + (gv$ring_count ## i64)) & 8191) << 7), rec, 128)
  gv$ring_count = gv$ring_count + 1
  gv$ring_bytes = gv$ring_bytes + (size ## u64)
  __guard_remove(gs, slot)
  pthread_mutex_unlock(gs)
  0

# ---- Whole-Heap Check & Startup ----

# Check every guard zone, and the first `limit` bytes of each released block.
fn w_mem_guard_check(limit) (i64) i64
  Tungsten.export!("w_mem_guard_check", "i64(i64)")
  Tungsten.cold!
  Tungsten.noinline!
  gs = __guard_state()
  if gs == 0
    return 0
  pthread_mutex_lock(gs)
  gv = WGuardState.at(gs)
  rec = gv$records ## i64
  stop = __guard_record(rec, gv$count ## i64)
  while rec < stop
    __guard_check_live(gs, rec, 2)
    rec += 128
  i = 0 ## i64
  while i < (gv$ring_count ## i64)
    __guard_check_released(gs, (gv$ring ## i64) + ((((gv$ring_head ## i64) + i) & 8191) << 7), limit)
    i += 1
  pthread_mutex_unlock(gs)
  0

# Blocks the runtime keeps for reuse never reach free. Fill them too, so that a
# stale reader sees it. The next user of such a block initializes it.
fn __guard_scrub(p, from) (i64, i64) i64
  Tungsten.alwaysinline!
  if __guard_state() != 0
    __guard_scrub_block(p, from)
  0

fn __guard_scrub_block(p, from) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  gs = __guard_state()
  pthread_mutex_lock(gs)
  gv = WGuardState.at(gs)
  slot = __guard_find(gs, p)
  if slot >= 0
    rec = __guard_record(gv$records ## i64, (raw_load_u32(gv$index ## i64, slot << 2) ## i64) - 1)
    size = ptr_load_u64(rec, 8) ## i64
    if size > from
      memset(p + from, 0xDD, size - from)
  pthread_mutex_unlock(gs)
  0

fn __w_mem_guard_at_exit() i64
  Tungsten.export!("__w_mem_guard_at_exit", "void")
  w_mem_guard_check(0x7FFF_FFFF_FFFF_FFFF)
  0

fn __guard_at_exit_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_mem_guard_at_exit to i64
      ret i64 %p
  IR

# Called once by w_preflight, before anything else in main. The string slab does
# not exist yet, so the name TUNGSTEN_GC_GUARD cannot be a literal.
fn w_mem_guard_init() i64
  Tungsten.cold!
  Tungsten.noinline!
  key = stack_alloc(24) ## i64
  raw_store_u64(key, 0, 0x4E45_5453_474E_5554)
  raw_store_u64(key, 8, 0x5241_5547_5F43_475F)
  raw_store_u64(key, 16, 0x44)
  v = getenv(key)
  if v == 0 || raw_load_u8(v, 0) != 49 || raw_load_u8(v, 1) != 0
    return 0
  gs = __guard_map(65536)
  gv = WGuardState.at(gs)
  pthread_mutex_init(gs, 0)
  gv$cap = 16384
  gv$records = __guard_map(16384 << 7) ## u64
  gv$index = __guard_map(65536 << 2) ## u64
  gv$index_mask = 65535
  gv$ring = __guard_map(8192 << 7) ## u64
  # glibc has atexit only in its static part, which Cinder does not link.
  ccall_nobox("__cxa_atexit", __guard_at_exit_addr(0), 0, 0)
  raw_atomic_store_u64(__guard_state_slot(0), gs ## u64)
  __guard_install(0)
  0

fn __guard_install(dummy) (i64) i64
  ll <<~IR
    entry:
      store ptr @w_mem_guard_malloc, ptr @cvar.WRuntimeWord.malloc, align 8
      store ptr @w_mem_guard_calloc, ptr @cvar.WRuntimeWord.calloc, align 8
      store ptr @w_mem_guard_realloc, ptr @cvar.WRuntimeWord.realloc, align 8
      store ptr @w_mem_guard_free, ptr @cvar.WRuntimeWord.free, align 8
      ret i64 0
  IR
