# Memory watch: TUNGSTEN_MEMORY_LIMIT and the check for a machine that is nearly
# out of memory.
#
# A leak in a compiled program grows until the machine runs out of memory, and on
# macOS that ends in a kernel panic instead of a killed process. A detached
# thread reads this process's physical footprint ten times a second (compressed
# and swapped pages count, unlike in the resident size) and ends the process with
# status 137 when
#   - it is past the limit: TUNGSTEN_MEMORY_LIMIT, or what the program itself set
#     with Process.memory_limit=. There is no limit by default.
#   - it holds 1 GiB or more and under 5% of the system's memory is available, so
#     that many processes, each within its limit, cannot use up the machine. On
#     Linux, free swap counts as available.
# TUNGSTEN_MEMORY_LIMIT=off starts no thread, which turns both checks off.
#
# w_preflight starts the thread, so every program with a main has it: compiled
# programs, the compiler, and the interpreter. Nothing on the allocation paths
# changes. The thread allocates nothing and takes no lock, because it has to work
# while the rest of the process is stuck or stopped for a collection. Its text
# comes from __rt_text.

fn __watch_put(at, cstr) (i64, i64) i64
  n = strlen(cstr)
  memcpy(at, cstr, n)
  at + n

fn __watch_put_num(at, v) (i64, i64) i64
  digits = stack_alloc(24) ## i64
  i = 24 ## i64
  while true
    i -= 1
    raw_store_u8(digits, i, 48 + v % 10)
    v = v / 10
    if v == 0
      break
  memcpy(at, digits + i, 24 - i)
  at + 24 - i

# "812.5 MiB", or "3.4 GiB" from 1 GiB on.
fn __watch_put_size(at, bytes) (i64, i64) i64
  small = bytes < 1_073_741_824
  tenths = (small ? bytes >> 10 : bytes >> 20) * 10 / 1024
  at = __watch_put_num(at, tenths / 10)
  raw_store_u8(at, 0, 46)
  __watch_put(__watch_put_num(at + 1, tenths % 10), __rt_text(small ? 29 : 30))

# ---- Readings ----

on macos
  # The port is asked for once per thread: each request adds a reference to it.
  fn __watch_task() i64
    ccall_nobox("task_self_trap") & 0xFFFF_FFFF

  # phys_footprint of TASK_VM_INFO, 0 when the kernel does not say.
  fn __watch_footprint(task) (i64) i64
    info = stack_alloc(400) ## i64
    count = stack_alloc(8) ## i64
    raw_store_u32(count, 0, 93)
    if ((ccall_nobox("task_info", task, 22 ## i64, info, count) ## i64) << 32) != 0
      return 0
    raw_load_u64(info, 144) ## i64

  # Percent of the system's memory that is available, -1 when unknown. Some
  # sandboxes deny the sysctl but allow the same gauge through
  # memorystatus_get_level, which is what memory_pressure -Q reads.
  fn __watch_available_pct() i64
    level = stack_alloc(8) ## i64
    size = stack_alloc(8) ## i64
    raw_store_u64(level, 0, 0)
    ok = ((ccall_nobox("memorystatus_get_level", level) ## i64) << 32) == 0
    if !ok || raw_load_u32(level, 0) > 100
      raw_store_u64(level, 0, 0)
      raw_store_u64(size, 0, 4)
      ok = ((ccall_nobox("sysctlbyname", __rt_text(31), level, size, 0 ## i64, 0 ## i64) ## i64) << 32) == 0
    pct = raw_load_u32(level, 0) ## i64
    ok && pct <= 100 ? pct : -1

  fn __watch_block_signals() i64
    set = stack_alloc(8) ## i64
    raw_store_u64(set, 0, -1)
    ccall_nobox("pthread_sigmask", 1 ## i64, set, 0 ## i64)
    0

on linux
  fn __watch_task() i64
    0

  # The kB value of the line of a /proc file that starts with `key`, or -1.
  fn __watch_proc_kb(path, key) (i64, i64) i64
    fd = __ll_open2(path, 0x80000)
    if fd < 0
      return -1
    buf = stack_alloc(4096) ## i64
    n = 0 ## i64
    while n < 4095
      got = read(fd, buf + n, 4095 - n) ## i64
      if got <= 0
        break
      n += got
    close(fd)
    raw_store_u8(buf, n, 0)
    klen = strlen(key)
    i = 0 ## i64
    while i + klen < n
      if memcmp(buf + i, key, klen) == 0
        i += klen
        while raw_load_u8(buf, i) == 32 || raw_load_u8(buf, i) == 9
          i += 1
        kb = 0 ## i64
        while raw_load_u8(buf, i) >= 48 && raw_load_u8(buf, i) <= 57
          kb = kb * 10 + raw_load_u8(buf, i) - 48
          i += 1
        return kb
      while i < n && raw_load_u8(buf, i) != 10
        i += 1
      i += 1
    -1

  fn __watch_footprint(task) (i64) i64
    resident = __watch_proc_kb(__rt_text(32), __rt_text(33))
    if resident < 0
      return 0
    swapped = __watch_proc_kb(__rt_text(32), __rt_text(34))
    (resident + (swapped > 0 ? swapped : 0)) << 10

  # Free swap counts: the kernel can still move pages there, and stopping a
  # large build on a small machine with swap to spare would be wrong.
  fn __watch_available_pct() i64
    total = __watch_proc_kb(__rt_text(35), __rt_text(36))
    available = __watch_proc_kb(__rt_text(35), __rt_text(37))
    if total <= 0 || available < 0
      return -1
    swap_free = stack_alloc(16) ## i64
    raw_store_u64(swap_free, 0, 0x6565_7246_7061_7753)
    raw_store_u64(swap_free, 8, 0x3A)
    swap = __watch_proc_kb(__rt_text(35), swap_free)
    (available + (swap > 0 ? swap : 0)) * 100 / total

  fn __watch_block_signals() i64
    set = stack_alloc(128) ## i64
    memset(set, 0xFF, 128)
    ccall_nobox("pthread_sigmask", 0 ## i64, set, 0 ## i64)
    0

# ---- The Thread ----

fn __watch_exit(text, at) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  at = __watch_put(at, __rt_text(28))
  write(2, text, at - text)
  ccall_nobox("_exit", 137 ## i64)
  0

fn __w_memory_watch(arg) (i64) i64
  Tungsten.export!("__w_memory_watch", "ptr(ptr)")
  # Like the collector's own threads: never stopped, never scanned.
  ptr_store_u64(__ll_gc_tls_slot(), 1 ## u64)
  __watch_block_signals()
  st = WRtCoreState.at(arg)
  task = __watch_task()
  text = stack_alloc(1024) ## i64
  while true
    ccall_nobox("usleep", 100_000 ## i64)
    used = __watch_footprint(task)
    limit = st$memwatch_limit ## i64
    if limit > 0 && used > limit
      at = __watch_put_size(__watch_put(text, __rt_text(24)), used)
      at = __watch_put_size(__watch_put(at, __rt_text(25)), limit)
      raw_store_u8(at, 0, 41)
      __watch_exit(text, at + 1)
    if used >= 1_073_741_824
      pct = __watch_available_pct()
      if pct >= 0 && pct < 5
        at = __watch_put_num(__watch_put(text, __rt_text(26)), pct)
        __watch_exit(text, __watch_put_size(__watch_put(at, __rt_text(27)), used))
  0

fn __watch_thread_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_memory_watch to i64
      ret i64 %p
  IR

# ---- The Limit ----

# Whether the C string `s` is `word`, which is in lower case.
fn __watch_word?(s, word) (i64, i64) bool
  i = 0 ## i64
  while raw_load_u8(word, i) != 0
    if (raw_load_u8(s, i) | 32) != raw_load_u8(word, i)
      return false
    i += 1
  raw_load_u8(s, i) == 0

# Bytes of "8G", "512M", "1.5T", "16GiB" or "65536" (MiB). 0 for "off", "none",
# "unlimited" and "0". -1 when the text is malformed.
fn __watch_parse(s) (i64) i64
  if __watch_word?(s, __rt_text(41)) || __watch_word?(s, __rt_text(42)) || __watch_word?(s, __rt_text(43))
    return 0
  whole = 0 ## i64
  part = 0 ## i64
  scale = 1 ## i64
  digits = 0 ## i64
  point = false
  i = 0 ## i64
  while true
    c = raw_load_u8(s, i) ## i64
    if c >= 48 && c <= 57
      digits += 1
      if !point
        # Capped far above any machine, so that no product below overflows.
        whole = whole * 10 + c - 48 if whole < 100_000_000
      elsif scale < 1_000_000
        part = part * 10 + c - 48
        scale *= 10
    elsif c == 46 && !point
      point = true
    else
      break
    i += 1
  if digits == 0
    return -1
  shift = 20 ## i64
  c = raw_load_u8(s, i) | 32 ## i64
  if c == 107
    shift = 10
  elsif c == 103
    shift = 30
  elsif c == 116
    shift = 40
  if c == 107 || c == 109 || c == 103 || c == 116
    i += 1
  if raw_load_u8(s, i) == 105
    i += 1
  if (raw_load_u8(s, i) | 32) == 98
    i += 1
  if raw_load_u8(s, i) != 0
    return -1
  most = 0x7FFF_FFFF_FFFF ## i64
  if whole > (most >> shift) - 1
    return most
  (whole << shift) + (part << shift) / scale

# Called once by w_preflight. The string slab does not exist yet.
fn w_memory_watch_start() i64
  Tungsten.cold!
  Tungsten.noinline!
  state = __rt_state()
  limit = 0 ## i64
  setting = getenv(__rt_text(38)) ## i64
  if setting != 0 && raw_load_u8(setting, 0) != 0
    limit = __watch_parse(setting)
    if limit == 0
      return 0
    if limit < 0
      __rt_write_cstr_fd(2, __rt_text(39))
      __rt_write_cstr_fd(2, setting)
      __rt_write_cstr_fd(2, __rt_text(40))
      limit = 0
  WRtCoreState.at(state)$memwatch_limit = limit ## u64
  thread = stack_alloc(8) ## i64
  if pthread_create(thread, 0, __watch_thread_addr(0), state) == 0
    pthread_detach(ptr_load_u64(thread) ## i64)
  0

# ---- Process.memory_footprint, Process.memory_limit ----

fn w_memwatch_get_footprint() i64
  Tungsten.export!("w_memwatch_get_footprint")
  __wv_box_int(__watch_footprint(__watch_task()))

fn w_memwatch_get_limit() i64
  Tungsten.export!("w_memwatch_get_limit")
  __wv_box_int(WRtCoreState.at(__rt_state())$memwatch_limit ## i64)

fn w_memwatch_set_limit(bytes_v) (i64) i64
  Tungsten.export!("w_memwatch_set_limit")
  if ((bytes_v >> 48) & 0xFFFF) == 0xFFFA
    limit = (bytes_v << 16) >> 16
    WRtCoreState.at(__rt_state())$memwatch_limit = (limit > 0 ? limit : 0) ## u64
  0
