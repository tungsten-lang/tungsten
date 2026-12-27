# Idiomatic Native Tungsten OS, Process, ENV, Monotonic Clocks, DIMACS & Dynamic Loader Runtime
# Replaces runtime/runtime_os.c (2,282 lines of C).

fn __os_call_fn0_i64(fn_ptr) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f = inttoptr i64 %fn_ptr to ptr
      %r = call i64 %f()
      ret i64 %r
  IR

fn __os_call_root_visitor(fn_ptr, wv, ctx) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f = inttoptr i64 %fn_ptr to ptr
      %c = inttoptr i64 %ctx to ptr
      call void %f(i64 %wv, ptr %c)
      ret i64 0
  IR

fn __os_sext32(v) (i64) i64
  Tungsten.alwaysinline!
  ((v << 32) >> 32)

fn __os_errno_get() i64
  Tungsten.alwaysinline!
  __rt_errno_val()

# State layout at `@__w_rt_os_state` (512 bytes):
#   +0..+63:    g_env_lock (pthread_mutex_t, 64 bytes)
#   +64:        g_env_epoch (u64 atomic, starts at 1)
#   +72:        tb_numer (u32) + tb_denom (u32) for mach_timebase_info
#   +80:        cached_runtime_identity (u64 atomic WValue)
#   +128..+383: w_dimacs_cls[256] (u8 table: SPACE=1, NL=2, DIGIT=4)
#   +384:       empty_cstr ("\0"), +388: "*\0", +392: "env\0"
fn __os_state_get(dummy) (i64) i64
  slot = __ll_os_state_slot()
  st = raw_atomic_load_u64(slot) ## i64
  if st != 0
    return st
  mem = calloc(1, 512) ## i64
  pthread_mutex_init(mem, 0)
  raw_store_u64(mem, 64, 1)
  cls = mem + 128
  raw_store_u8(cls, 9, 1)
  raw_store_u8(cls, 13, 1)
  raw_store_u8(cls, 32, 1)
  raw_store_u8(cls, 10, 2)
  d = 48
  while d <= 57
    raw_store_u8(cls, d, 4)
    d += 1
  raw_store_u8(mem, 388, 42)
  raw_store_u8(mem, 392, 101)
  raw_store_u8(mem, 393, 110)
  raw_store_u8(mem, 394, 118)
  if raw_atomic_cas_u64(slot, 0 ## u64, mem ## u64) == 0
    pthread_mutex_destroy(mem)
    free(mem)
    return raw_atomic_load_u64(slot) ## i64
  mem

# TLS layout at `@__w_rt_os_tls` (3104 bytes):
#   +0:         w_repl_state (WValue, 0 = W_NIL)
#   +8:         repl_registered (u64)
#   +16..+3087: 128 * 24-byte WEnvCacheEntry { key: u64, val: u64, epoch: u64 }
fn __os_tls_get(dummy) (i64) i64
  slot = __ll_os_tls_slot()
  p = ptr_load_u64(slot) ## i64
  if p != 0
    return p
  mem = calloc(1, 3104) ## i64
  ptr_store_u64(slot, mem ## u64)
  mem

# ---- Platform Helpers ----

on macos
  fn __os_dlopen_flags(dummy) (i64) i64
    6
  fn __os_wnohang(dummy) (i64) i64
    1
  fn __os_clock_monotonic_id(dummy) (i64) i64
    6
  fn __os_clock_ticks_plat(st) (i64) i64
    ccall_nobox("mach_absolute_time") ## i64
  fn __os_ensure_timebase(st) (i64) i64
    if raw_load_u32(st, 76) == 0
      ccall_nobox("mach_timebase_info", st + 72)
    st + 72
  fn __os_clock_f64_plat(st) (i64) f64
    tb = __os_ensure_timebase(st)
    ticks = ccall_nobox("mach_absolute_time") ## u64
    numer = raw_load_u32(tb, 0) ## f64
    denom = raw_load_u32(tb, 4) ## f64
    ((ticks ## f64) * numer / denom) / ~1_000_000_000.0
  fn __os_deadline_after_sec_plat(st, seconds) (i64, i64) i64
    tb = __os_ensure_timebase(st)
    numer = raw_load_u32(tb, 0) ## i64
    denom = raw_load_u32(tb, 4) ## i64
    tps = (1_000_000_000 * denom) / numer
    (ccall_nobox("mach_absolute_time") ## i64) + seconds * tps
  fn __os_deadline_after_ms_plat(st, ms) (i64, i64) i64
    tb = __os_ensure_timebase(st)
    numer = raw_load_u32(tb, 0) ## i64
    denom = raw_load_u32(tb, 4) ## i64
    tpms = (1_000_000 * denom) / numer
    (ccall_nobox("mach_absolute_time") ## i64) + ms * tpms
  fn __os_clock_ns_plat(st) (i64) i64
    tb = __os_ensure_timebase(st)
    ticks = ccall_nobox("mach_absolute_time") ## u64
    numer = raw_load_u32(tb, 0) ## u64
    denom = raw_load_u32(tb, 4) ## u64
    (((ticks / denom) * numer) + (((ticks % denom) * numer) / denom)) ## i64
  fn __os_elapsed_since_ticks_plat(st, start_ticks) (i64, i64) f64
    tb = __os_ensure_timebase(st)
    now = ccall_nobox("mach_absolute_time") ## i64
    el = (now - start_ticks) ## u64
    numer = raw_load_u32(tb, 0) ## f64
    denom = raw_load_u32(tb, 4) ## f64
    ((el ## f64) * numer / denom) / ~1_000_000_000.0
  fn __os_stat_dev_ino(path_ptr, out_dev_slot, out_ino_slot) (i64, i64, i64) i64
    sb = calloc(1, 256) ## i64
    rc = __os_sext32(ccall_nobox("__rt_stat_call", path_ptr, sb))
    if rc != 0
      free(sb)
      return 0
    ptr_store_u64(out_dev_slot, 0, raw_load_u32(sb, 0) ## u64)
    ptr_store_u64(out_ino_slot, 0, raw_load_u64(sb, 8))
    free(sb)
    1
  fn __os_icache_inv(code, len) (i64, i64) i64
    ccall_nobox("sys_icache_invalidate", code, len)
    0

on linux
  fn __os_dlopen_flags(dummy) (i64) i64
    2
  fn __os_wnohang(dummy) (i64) i64
    1
  fn __os_clock_monotonic_id(dummy) (i64) i64
    1
  fn __os_clock_ns_linux_impl(dummy) (i64) i64
    ts = stack_alloc(16)
    ccall_nobox("clock_gettime", 1 ## i64, ts)
    ((ptr_load_u64(ts, 0) ## i64) * 1_000_000_000) + (ptr_load_u64(ts, 8) ## i64)
  fn __os_clock_ticks_plat(st) (i64) i64
    __os_clock_ns_linux_impl(0)
  fn __os_clock_f64_plat(st) (i64) f64
    ts = stack_alloc(16)
    ccall_nobox("clock_gettime", 1 ## i64, ts)
    (ptr_load_u64(ts, 0) ## f64) + ((ptr_load_u64(ts, 8) ## f64) / ~1_000_000_000.0)
  fn __os_deadline_after_sec_plat(st, seconds) (i64, i64) i64
    __os_clock_ns_linux_impl(0) + seconds * 1_000_000_000
  fn __os_deadline_after_ms_plat(st, ms) (i64, i64) i64
    __os_clock_ns_linux_impl(0) + ms * 1_000_000
  fn __os_clock_ns_plat(st) (i64) i64
    __os_clock_ns_linux_impl(0)
  fn __os_elapsed_since_ticks_plat(st, start_ticks) (i64, i64) f64
    ((__os_clock_ns_linux_impl(0) - start_ticks) ## f64) / ~1_000_000_000.0
  fn __os_stat_dev_ino(path_ptr, out_dev_slot, out_ino_slot) (i64, i64, i64) i64
    sb = calloc(1, 256) ## i64
    rc = __os_sext32(ccall_nobox("__rt_stat_call", path_ptr, sb))
    if rc != 0
      free(sb)
      return 0
    ptr_store_u64(out_dev_slot, 0, raw_load_u64(sb, 0))
    ptr_store_u64(out_ino_slot, 0, raw_load_u64(sb, 8))
    free(sb)
    1
  fn __os_icache_inv(code, len) (i64, i64) i64
    0

# ---- Process API (spawn / exec / wait / kill / alive / run_argv / system / capture) ----

fn __os_strdup_cstr(s) (i64) i64
  len = strlen(s)
  p = malloc(len + 1) ## i64
  if p == 0
    return 0
  memcpy(p, s, len + 1)
  p

fn __os_child_own_group?(dummy) (i64) i64
  inh = getenv(w_rt_as_str(wvalue_bits("TUNGSTEN_INHERIT_PROCESS_GROUP"))) ## i64
  (inh != 0 && raw_load_u8(inh, 0) == 49 && raw_load_u8(inh, 1) == 0) ? 0 : 1

fn __os_build_argv(argv_val, out_argc_slot) (i64, i64) i64
  if !__wv_is_array?(argv_val)
    return 0
  am = WArrayMetaView.at(__wv_arr_ptr(argv_val))
  argc = am$size ## i64
  if argc < 1
    return 0
  start = am$start ## i64
  slots = am$slots ## i64
  argv = calloc(argc + 1, 8) ## i64
  if argv == 0
    return 0
  i = 0
  while i < argc
    elem = ptr_load_u64(slots, (start + i) << 3) ## i64
    dup = __os_strdup_cstr(w_rt_as_str(elem))
    if dup == 0
      j = 0
      while j < i
        free(ptr_load_u64(argv, j << 3) ## i64)
        j += 1
      free(argv)
      return 0
    ptr_store_u64(argv, i << 3, dup ## u64)
    i += 1
  ptr_store_u64(out_argc_slot, 0, argc ## u64)
  argv

fn __os_free_argv(argv, argc) (i64, i64) i64
  i = 0
  while i < argc
    free(ptr_load_u64(argv, i << 3) ## i64)
    i += 1
  free(argv)
  0

fn __os_decode_wait_status(status) (i64) i64
  termsig = status & 127
  if termsig == 0
    return (status >> 8) & 255
  termsig != 127 ? (256 + termsig) : -2

fn __w_proc_spawn(argv_val) (i64) i64
  Tungsten.export!("__w_proc_spawn")
  __sandbox_gate(wvalue_bits("proc_spawn"), 0)
  sc = calloc(1, 544) ## i64
  argv = __os_build_argv(argv_val, sc)
  if argv == 0
    free(sc)
    return __wv_box_int(-1)
  argc = ptr_load_u64(sc, 0) ## i64
  attr = sc + 16
  if __os_sext32(ccall_nobox("posix_spawnattr_init", attr)) != 0
    __os_free_argv(argv, argc)
    free(sc)
    return __wv_box_int(-1)
  own_group = __os_child_own_group?(0)
  flags = own_group != 0 ? 2 : 0
  bad = 0
  if __os_sext32(ccall_nobox("posix_spawnattr_setflags", attr, flags)) != 0
    bad = 1
  if bad == 0 && own_group != 0 && __os_sext32(ccall_nobox("posix_spawnattr_setpgroup", attr, 0 ## i64)) != 0
    bad = 1
  if bad != 0
    ccall_nobox("posix_spawnattr_destroy", attr)
    __os_free_argv(argv, argc)
    free(sc)
    return __wv_box_int(-1)
  pid_slot = sc + 8
  raw_store_u32(pid_slot, 0, 0xFFFF_FFFF)
  prog = ptr_load_u64(argv, 0) ## i64
  err = __os_sext32(ccall_nobox("posix_spawnp", pid_slot, prog, 0 ## i64, attr, argv, __ll_environ_ptr()))
  ccall_nobox("posix_spawnattr_destroy", attr)
  __os_free_argv(argv, argc)
  pid = raw_load_i32(pid_slot, 0) ## i64
  free(sc)
  err != 0 ? __wv_box_int(0 - err) : __wv_box_int(pid)

fn __w_proc_exec(argv_val) (i64) i64
  Tungsten.export!("__w_proc_exec")
  __sandbox_gate(wvalue_bits("proc_exec"), 0)
  sc = stack_alloc(16)
  argv = __os_build_argv(argv_val, sc)
  if argv == 0
    return __wv_box_int(-1)
  argc = ptr_load_u64(sc, 0) ## i64
  ccall_nobox("execvp", ptr_load_u64(argv, 0) ## i64, argv)
  err = __os_errno_get()
  __os_free_argv(argv, argc)
  __wv_box_int(0 - err)

fn __w_proc_wait(pid_val, block_val) (i64, i64) i64
  Tungsten.export!("__w_proc_wait")
  __sandbox_gate(wvalue_bits("proc_wait"), 0)
  pid = __wv_as_int(pid_val)
  blocking = __wv_as_int(block_val) != 0
  opts = blocking ? 0 : __os_wnohang(0)
  sc = stack_alloc(16)
  raw_store_u32(sc, 0, 0)
  gc_blk = blocking ? __rt_gc_blocking_enter() : 0
  while true
    r = __os_sext32(ccall_nobox("waitpid", pid, sc, opts))
    if r == pid
      break
    if r == 0
      __rt_gc_blocking_leave(gc_blk)
      return __wv_box_int(-1)
    if r == -1 && __os_errno_get() == 4
      next
    __rt_gc_blocking_leave(gc_blk)
    return __wv_box_int(-2)
  __rt_gc_blocking_leave(gc_blk)
  __wv_box_int(__os_decode_wait_status(raw_load_i32(sc, 0) ## i64))

fn __w_proc_kill(pid_val, sig_val) (i64, i64) i64
  Tungsten.export!("__w_proc_kill")
  __sandbox_gate(wvalue_bits("proc_kill"), 0)
  pid = __wv_as_int(pid_val)
  sig = __wv_as_int(sig_val)
  if pid <= 1
    return 1
  pgid = __os_sext32(ccall_nobox("getpgid", pid))
  target = pgid == pid ? (0 - pid) : pid
  __os_sext32(ccall_nobox("kill", target, sig)) == 0 ? 2 : 1

fn __w_proc_alive(pid_val) (i64) i64
  Tungsten.export!("__w_proc_alive")
  if __sandbox_stub(wvalue_bits("proc_alive"), 0) != 0
    return 1
  pid = __wv_as_int(pid_val)
  if pid <= 1
    return 1
  __os_sext32(ccall_nobox("kill", pid, 0 ## i64)) == 0 ? 2 : 1

fn w_run_argv(argv_val) (i64) i64
  Tungsten.export!("w_run_argv")
  __sandbox_gate(wvalue_bits("proc_spawn"), 0)
  sc = stack_alloc(24)
  argv = __os_build_argv(argv_val, sc)
  if argv == 0
    return __wv_box_int(-1)
  argc = ptr_load_u64(sc, 0) ## i64
  pid_slot = sc + 8
  raw_store_u32(pid_slot, 0, 0xFFFF_FFFF)
  spawn_err = __os_sext32(ccall_nobox("posix_spawnp", pid_slot, ptr_load_u64(argv, 0) ## i64, 0 ## i64, 0 ## i64, argv, __ll_environ_ptr()))
  __os_free_argv(argv, argc)
  if spawn_err != 0
    return __wv_box_int(0 - spawn_err)
  pid = raw_load_i32(pid_slot, 0) ## i64
  status_slot = sc + 16
  gc_blk = __rt_gc_blocking_enter()
  while __os_sext32(ccall_nobox("waitpid", pid, status_slot, 0 ## i64)) == -1
    if __os_errno_get() != 4
      __rt_gc_blocking_leave(gc_blk)
      return __wv_box_int(-1)
  __rt_gc_blocking_leave(gc_blk)
  code = __os_decode_wait_status(raw_load_i32(status_slot, 0) ## i64)
  __wv_box_int(code == -2 ? -1 : code)

fn __w_system(cmd_val) (i64) i64
  Tungsten.export!("__w_system")
  cmd_src = w_rt_as_str(cmd_val)
  __sandbox_gate(wvalue_bits("system"), cmd_src)
  cmd = __os_strdup_cstr(cmd_src)
  if cmd == 0
    return 1
  sc = calloc(1, 600) ## i64
  sh_str = sc + 32
  raw_store_u8(sh_str, 0, 115)
  raw_store_u8(sh_str, 1, 104)
  dash_c = sc + 36
  raw_store_u8(dash_c, 0, 45)
  raw_store_u8(dash_c, 1, 99)
  ptr_store_u64(sc, 0, sh_str ## u64)
  ptr_store_u64(sc, 8, dash_c ## u64)
  ptr_store_u64(sc, 16, cmd ## u64)
  ptr_store_u64(sc, 24, 0 ## u64)
  attr = sc + 64
  if __os_sext32(ccall_nobox("posix_spawnattr_init", attr)) != 0
    free(cmd)
    free(sc)
    return 1
  own_group = __os_child_own_group?(0)
  flags = own_group != 0 ? 2 : 0
  bad = 0
  if __os_sext32(ccall_nobox("posix_spawnattr_setflags", attr, flags)) != 0
    bad = 1
  if bad == 0 && own_group != 0 && __os_sext32(ccall_nobox("posix_spawnattr_setpgroup", attr, 0 ## i64)) != 0
    bad = 1
  if bad != 0
    ccall_nobox("posix_spawnattr_destroy", attr)
    free(cmd)
    free(sc)
    return 1
  pid_slot = sc + 48
  raw_store_u32(pid_slot, 0, 0xFFFF_FFFF)
  bin_sh = sc + 40
  raw_store_u64(bin_sh, 0, 0x0068732F_6E69622F) # "/bin/sh\0"
  spawn_err = __os_sext32(ccall_nobox("posix_spawn", pid_slot, bin_sh, 0 ## i64, attr, sc, __ll_environ_ptr()))
  ccall_nobox("posix_spawnattr_destroy", attr)
  free(cmd)
  if spawn_err != 0
    free(sc)
    return 1
  pid = raw_load_i32(pid_slot, 0) ## i64
  status_slot = sc + 56
  wait_ok = 0
  gc_blk = __rt_gc_blocking_enter()
  while true
    waited = __os_sext32(ccall_nobox("waitpid", pid, status_slot, 0 ## i64))
    if waited == pid
      wait_ok = 1
      break
    if waited == -1 && __os_errno_get() != 4
      break
  __rt_gc_blocking_leave(gc_blk)
  status = raw_load_i32(status_slot, 0) ## i64
  free(sc)
  (wait_ok != 0 && (status & 127) == 0 && ((status >> 8) & 255) == 0) ? 2 : 1

fn __w_capture(cmd_val) (i64) i64
  Tungsten.export!("__w_capture")
  cmd = w_rt_as_str(cmd_val)
  __sandbox_gate(wvalue_bits("capture"), cmd)
  mode_r = stack_alloc(8)
  raw_store_u16(mode_r, 0, 114) # "r\0"
  gc_blk = __rt_gc_blocking_enter()
  fp = ccall_nobox("popen", cmd, mode_r) ## i64
  if fp == 0
    __rt_gc_blocking_leave(gc_blk)
    return 0xFFF9_0000_0000_0000
  cap = 256 ## i64
  len = 0 ## i64
  buf = malloc(cap) ## i64
  while true
    n = fread(buf + len, 1, cap - len, fp)
    if n <= 0
      break
    len += n
    if len == cap
      cap <<= 1
      buf = realloc(buf, cap) ## i64
  ccall_nobox("pclose", fp)
  __rt_gc_blocking_leave(gc_blk)
  if len == cap
    buf = realloc(buf, cap + 1) ## i64
  raw_store_u8(buf, len, 0)
  w_rt_string_take(buf, len)

# ---- Tempfiles, Rename, Fsync, Mkdir_p, & File ID ----

fn __w_rename(old_val, new_val) (i64, i64) i64
  Tungsten.export!("__w_rename")
  old_dup = __os_strdup_cstr(w_rt_as_str(old_val))
  if old_dup == 0
    return 1
  __sandbox_gate(wvalue_bits("rename"), old_dup)
  rc = rename(old_dup, w_rt_as_str(new_val))
  free(old_dup)
  rc == 0 ? 2 : 1

fn __os_has_slash?(s, len) (i64, i64) bool
  i = 0
  while i < len
    if raw_load_u8(s, i) == 47
      return true
    i += 1
  false

fn __os_build_mktemp_template(dir_ptr, dir_len, prefix_ptr, prefix_len, out_buf) (i64, i64, i64, i64, i64) i64
  sep = (dir_len > 0 && raw_load_u8(dir_ptr, dir_len - 1) == 47) ? 0 : 1
  total = dir_len + sep + prefix_len + 7
  if total >= 4095
    return 0
  memcpy(out_buf, dir_ptr, dir_len)
  pos = dir_len
  if sep != 0
    raw_store_u8(out_buf, pos, 47)
    pos += 1
  memcpy(out_buf + pos, prefix_ptr, prefix_len)
  pos += prefix_len
  raw_store_u64(out_buf + pos, 0, 0x00585858_5858582D) # "-XXXXXX\0"
  pos + 7

fn __os_default_tmpdir(out_len_slot, fallback_buf) (i64, i64) i64
  td_key = stack_alloc(8)
  raw_store_u64(td_key, 0, 0x00005249_44504D54) # "TMPDIR\0"
  env_tmp = getenv(td_key) ## i64
  if env_tmp != 0 && raw_load_u8(env_tmp, 0) != 0
    ptr_store_u64(out_len_slot, 0, strlen(env_tmp) ## u64)
    return env_tmp
  raw_store_u64(fallback_buf, 0, 0x00000000_706D742F) # "/tmp\0"
  ptr_store_u64(out_len_slot, 0, 4 ## u64)
  fallback_buf

fn __w_mkdtemp(prefix_val) (i64) i64
  Tungsten.export!("__w_mkdtemp")
  __sandbox_gate(wvalue_bits("mkdtemp"), 0)
  prefix = w_rt_as_str(prefix_val)
  plen = strlen(prefix)
  if plen == 0 || __os_has_slash?(prefix, plen)
    return 0
  buf = calloc(1, 4128) ## i64
  base = __os_default_tmpdir(buf + 4096, buf + 4104)
  blen = ptr_load_u64(buf, 4096) ## i64
  if __os_build_mktemp_template(base, blen, prefix, plen, buf) == 0
    free(buf)
    return 0
  got = ccall_nobox("mkdtemp", buf) ## i64
  res = got != 0 ? w_string(buf) : 0
  free(buf)
  res

fn __w_mkdtemp_in(parent_val, prefix_val) (i64, i64) i64
  Tungsten.export!("__w_mkdtemp_in")
  parent_src = w_rt_as_str(parent_val)
  dlen = strlen(parent_src)
  if dlen == 0 || dlen >= 3072
    return 0
  buf = calloc(1, 7200) ## i64
  parent_copy = buf + 4100
  memcpy(parent_copy, parent_src, dlen + 1)
  prefix = w_rt_as_str(prefix_val)
  plen = strlen(prefix)
  if plen == 0 || __os_has_slash?(prefix, plen) || __os_build_mktemp_template(parent_copy, dlen, prefix, plen, buf) == 0
    free(buf)
    return 0
  got = ccall_nobox("mkdtemp", buf) ## i64
  res = got != 0 ? w_string(buf) : 0
  free(buf)
  res

fn __w_temp_file_for(destination_val) (i64) i64
  Tungsten.export!("__w_temp_file_for")
  dest = w_rt_as_str(destination_val)
  __sandbox_gate(wvalue_bits("temp_file_for"), dest)
  dlen = strlen(dest)
  if dlen + 11 >= 4095
    return 0
  buf = calloc(1, 4112) ## i64
  memcpy(buf, dest, dlen)
  raw_store_u64(buf + dlen, 0, 0x5858582E_706D742E) # ".tmp.XXX"
  raw_store_u32(buf + dlen + 8, 0, 0x00585858)      # "XXX\0"
  fd = __os_sext32(ccall_nobox("mkstemp", buf))
  if fd < 0
    free(buf)
    return 0
  if close(fd ## i32) != 0
    unlink(buf)
    free(buf)
    return 0
  res = w_string(buf)
  free(buf)
  res

fn __w_tempfile_create(prefix_val, directory_val) (i64, i64) i64
  Tungsten.export!("__w_tempfile_create")
  prefix_src = w_rt_as_str(prefix_val)
  plen = strlen(prefix_src)
  if plen == 0 || plen >= 1024 || __os_has_slash?(prefix_src, plen)
    return 0
  buf = calloc(1, 8256) ## i64
  p_copy = buf + 4128
  memcpy(p_copy, prefix_src, plen + 1)
  dir_ptr = 0 ## i64
  dir_len = 0 ## i64
  if directory_val != 0
    dir_cand = w_rt_as_str(directory_val)
    if dir_cand != 0 && raw_load_u8(dir_cand, 0) != 0
      dir_ptr = dir_cand
      dir_len = strlen(dir_cand)
  if dir_ptr == 0
    dir_ptr = __os_default_tmpdir(buf + 4096, buf + 4104)
    dir_len = ptr_load_u64(buf, 4096) ## i64
  d_copy = buf + 5200
  if dir_len >= 3000
    free(buf)
    return 0
  memcpy(d_copy, dir_ptr, dir_len)
  raw_store_u8(d_copy, dir_len, 0)
  __sandbox_gate(wvalue_bits("tempfile_create"), d_copy)
  if __os_build_mktemp_template(d_copy, dir_len, p_copy, plen, buf) == 0
    free(buf)
    return 0
  fd = __os_sext32(ccall_nobox("mkstemp", buf))
  if fd < 0
    free(buf)
    return 0
  ok = __os_sext32(ccall_nobox("fchmod", fd, 0o600 ## i64)) == 0
  if close(fd ## i32) != 0
    ok = false
  if !ok
    unlink(buf)
    free(buf)
    return 0
  res = w_string(buf)
  free(buf)
  res

fn __w_fsync_path(path_val) (i64) i64
  Tungsten.export!("__w_fsync_path")
  path = w_rt_as_str(path_val)
  __sandbox_gate(wvalue_bits("fsync_path"), path)
  fd = ccall_nobox("__rt_open2", path, 0)
  if fd < 0
    return 1
  ok = __os_sext32(ccall_nobox("fsync", fd)) == 0
  if close(fd ## i32) != 0
    ok = false
  ok ? 2 : 1

fn __w_fsync_parent(path_val) (i64) i64
  Tungsten.export!("__w_fsync_parent")
  src = w_rt_as_str(path_val)
  __sandbox_gate(wvalue_bits("fsync_parent"), src)
  len = strlen(src)
  if len == 0 || len >= 4096
    return 1
  parent = malloc(4096) ## i64
  memcpy(parent, src, len + 1)
  last_slash = -1
  i = len - 1
  while i >= 0
    if raw_load_u8(parent, i) == 47
      last_slash = i
      break
    i -= 1
  if last_slash < 0
    raw_store_u8(parent, 0, 46)
    raw_store_u8(parent, 1, 0)
  elsif last_slash == 0
    raw_store_u8(parent, 1, 0)
  else
    raw_store_u8(parent, last_slash, 0)
  fd = ccall_nobox("__rt_open2", parent, 0)
  free(parent)
  if fd < 0
    return 1
  ok = __os_sext32(ccall_nobox("fsync", fd)) == 0
  if close(fd ## i32) != 0
    ok = false
  ok ? 2 : 1

# Take the exclusive lock on the file at PATH, creating the file if it does
# not exist and waiting while another process holds the lock. Returns the
# descriptor that owns the lock (for __w_file_unlock), or -1 if the file
# cannot be opened or locked. The kernel drops the lock with the descriptor,
# which is close-on-exec: a holder that exits, is killed or execs another
# program has released it, so there is never a stale lock to detect.
fn __w_file_lock(path_val) (i64) i64
  Tungsten.export!("__w_file_lock")
  path = w_rt_as_str(path_val)
  __sandbox_gate(wvalue_bits("file_lock"), path)
  fd = -1 ## i64
  on macos
    fd = ccall_nobox("__rt_open3", path, 0x0100_0202, 0o644) # O_RDWR|O_CREAT|O_CLOEXEC
  on linux
    fd = ccall_nobox("__rt_open3", path, 0x0008_0042, 0o644) # O_RDWR|O_CREAT|O_CLOEXEC
  if fd < 0
    return __wv_box_int(-1)
  gc_blk = __rt_gc_blocking_enter()
  while __os_sext32(ccall_nobox("flock", fd, 2 ## i64)) != 0 # LOCK_EX
    if __os_errno_get() != 4 # EINTR
      __rt_gc_blocking_leave(gc_blk)
      close(fd ## i32)
      return __wv_box_int(-1)
  __rt_gc_blocking_leave(gc_blk)
  __wv_box_int(fd)

# Unlock before closing: a forked child may still hold a copy of the
# descriptor, and the lock would otherwise last until that is closed too.
fn __w_file_unlock(fd_val) (i64) i64
  Tungsten.export!("__w_file_unlock")
  __sandbox_gate(wvalue_bits("file_unlock"), 0)
  fd = __wv_as_int(fd_val)
  if fd < 0
    return 1
  ok = __os_sext32(ccall_nobox("flock", fd, 8 ## i64)) == 0 # LOCK_UN
  if close(fd ## i32) != 0
    ok = false
  ok ? 2 : 1

fn __w_unlink(path_val) (i64) i64
  Tungsten.export!("__w_unlink")
  path = w_rt_as_str(path_val)
  __sandbox_gate(wvalue_bits("unlink"), path)
  (unlink(path) == 0 || __os_errno_get() == 2) ? 2 : 1

fn __w_rmdir(path_val) (i64) i64
  Tungsten.export!("__w_rmdir")
  path = w_rt_as_str(path_val)
  (rmdir(path) == 0 || __os_errno_get() == 2) ? 2 : 1

fn __w_append_file_to(destination_val, source_val) (i64, i64) i64
  Tungsten.export!("__w_append_file_to")
  dest_dup = __os_strdup_cstr(w_rt_as_str(destination_val))
  if dest_dup == 0
    return 1
  __sandbox_gate(wvalue_bits("append_file_to"), dest_dup)
  in_fd = ccall_nobox("__rt_open2", w_rt_as_str(source_val), 0)
  if in_fd < 0
    free(dest_dup)
    return 1
  modes = stack_alloc(8)
  raw_store_u32(modes, 0, 0x006261) # "ab\0"
  out_fp = fopen(dest_dup, modes) ## i64
  free(dest_dup)
  if out_fp == 0
    close(in_fd ## i32)
    return 1
  buf = malloc(65536) ## i64
  ok = true
  while true
    n = read(in_fd ## i32, buf, 65536)
    if n == 0
      break
    if n < 0
      if __os_errno_get() == 4
        next
      ok = false
      break
    if fwrite(buf, 1, n, out_fp) != n
      ok = false
      break
  free(buf)
  if fflush(out_fp) != 0
    ok = false
  if close(in_fd ## i32) != 0
    ok = false
  if fclose(out_fp) != 0
    ok = false
  ok ? 2 : 1

fn __w_mkdir_p(path_val) (i64) i64
  Tungsten.export!("__w_mkdir_p")
  src = w_rt_as_str(path_val)
  __sandbox_gate(wvalue_bits("mkdir_p"), src)
  len = strlen(src)
  if len == 0 || len >= 4096
    return 1
  path = malloc(4096) ## i64
  memcpy(path, src, len + 1)
  while len > 1 && raw_load_u8(path, len - 1) == 47
    len -= 1
    raw_store_u8(path, len, 0)
  i = 1
  while i < len
    if raw_load_u8(path, i) == 47
      raw_store_u8(path, i, 0)
      if mkdir(path, 0o700) != 0 && __os_errno_get() != 17
        free(path)
        return 1
      raw_store_u8(path, i, 47)
    i += 1
  if mkdir(path, 0o700) != 0 && __os_errno_get() != 17
    free(path)
    return 1
  dp = opendir(path) ## i64
  free(path)
  if dp == 0
    return 1
  closedir(dp)
  2

fn __os_write_u64_dec(buf, pos_in, val_in) (i64, i64, u64) i64
  pos = pos_in
  if val_in == 0
    raw_store_u8(buf, pos, 48)
    return pos + 1
  tmp = stack_alloc(24)
  n = 0
  u = val_in
  while u > 0
    raw_store_u8(tmp, n, (48 + ((u % 10) ## i64)) ## u8)
    n += 1
    u /= 10
  i = n - 1
  while i >= 0
    raw_store_u8(buf, pos, raw_load_u8(tmp, i))
    pos += 1
    i -= 1
  pos

fn __w_file_id(path_val) (i64) i64
  Tungsten.export!("__w_file_id")
  path = w_rt_as_str(path_val)
  if __sandbox_stub(wvalue_bits("file_id"), path) != 0
    return 0
  sc = stack_alloc(128)
  if __os_stat_dev_ino(path, sc, sc + 8) == 0
    return 0
  out = sc + 16
  pos = __os_write_u64_dec(out, 0, ptr_load_u64(sc, 0))
  raw_store_u8(out, pos, 58)
  pos = __os_write_u64_dec(out, pos + 1, ptr_load_u64(sc, 8))
  raw_store_u8(out, pos, 0)
  w_rt_string_n_known_ascii(out, pos, 1)

# ---- Environment Variables & 128-Entry Thread-Local Epoch Cache ----

fn __os_env_require_name(val) (i64) i64
  if !__wv_is_stringy?(val) && !__wv_is_rope?(val)
    w_raise_cstr_msg("TypeError: environment variable name must be a String")
  s = __wv_is_rope?(val) ? w_rope_flatten(val) : val
  sc = stack_alloc(32)
  w_str_data(s, sc, sc + 8, sc + 16)
  ptr = ptr_load_u64(sc, 8) ## i64
  sz = ptr_load_u64(sc, 16) ## i64
  if sz == 0 || memchr(ptr, 61, sz) != 0 || memchr(ptr, 0, sz) != 0
    w_raise_cstr_msg("ArgumentError: environment variable name must be non-empty and cannot contain '=' or NUL")
  0

fn __os_env_require_value(val) (i64) i64
  if !__wv_is_stringy?(val) && !__wv_is_rope?(val)
    w_raise_cstr_msg("TypeError: environment variable value must be a String")
  s = __wv_is_rope?(val) ? w_rope_flatten(val) : val
  sc = stack_alloc(32)
  w_str_data(s, sc, sc + 8, sc + 16)
  ptr = ptr_load_u64(sc, 8) ## i64
  sz = ptr_load_u64(sc, 16) ## i64
  if memchr(ptr, 0, sz) != 0
    w_raise_cstr_msg("ArgumentError: environment variable value cannot contain NUL")
  0

fn w_setenv(name_val, value_val) (i64, i64) i64
  Tungsten.export!("w_setenv")
  __os_env_require_name(name_val)
  __os_env_require_value(value_val)
  name_dup = __os_strdup_cstr(w_rt_as_str(name_val))
  __sandbox_gate(wvalue_bits("setenv"), name_dup)
  val_str = w_rt_as_str(value_val)
  st = __os_state_get(0)
  pthread_mutex_lock(st)
  rc = __os_sext32(ccall_nobox("setenv", name_dup, val_str, 1 ## i64))
  raw_atomic_fetch_add_u64(st + 64, 1 ## u64)
  pthread_mutex_unlock(st)
  free(name_dup)
  if rc != 0
    w_raise_cstr_msg("RuntimeError: cannot set environment variable")
  value_val

fn w_unsetenv(name_val) (i64) i64
  Tungsten.export!("w_unsetenv")
  __os_env_require_name(name_val)
  name = w_rt_as_str(name_val)
  __sandbox_gate(wvalue_bits("unsetenv"), name)
  st = __os_state_get(0)
  pthread_mutex_lock(st)
  old = getenv(name) ## i64
  result = old != 0 ? w_string(old) : 0
  rc = __os_sext32(ccall_nobox("unsetenv", name))
  raw_atomic_fetch_add_u64(st + 64, 1 ## u64)
  pthread_mutex_unlock(st)
  if rc != 0
    w_raise_cstr_msg("RuntimeError: cannot delete environment variable")
  result

fn w_env_keys() i64
  Tungsten.export!("w_env_keys")
  result = w_array_new_empty()
  st = __os_state_get(0)
  if __sandbox_active?() && __sandbox_stub(wvalue_bits("env"), __as_nul_cstr_alloc(wvalue_bits("*"))) != 0
    return result
  pthread_mutex_lock(st)
  envp = __ll_environ_ptr()
  if envp != 0
    idx = 0
    while true
      entry = ptr_load_u64(envp, idx << 3) ## i64
      if entry == 0
        break
      eq_p = strchr(entry, 61) ## i64
      if eq_p != 0
        w_array_push(result, w_rt_string_n(entry, eq_p - entry))
      idx += 1
  pthread_mutex_unlock(st)
  result

fn w_env_to_h() i64
  Tungsten.export!("w_env_to_h")
  result = w_hash_new()
  st = __os_state_get(0)
  if __sandbox_active?() && __sandbox_stub(wvalue_bits("env"), __as_nul_cstr_alloc(wvalue_bits("*"))) != 0
    return result
  pthread_mutex_lock(st)
  envp = __ll_environ_ptr()
  if envp != 0
    idx = 0
    while true
      entry = ptr_load_u64(envp, idx << 3) ## i64
      if entry == 0
        break
      eq_p = strchr(entry, 61) ## i64
      if eq_p != 0
        w_hash_set(result, w_rt_string_n(entry, eq_p - entry), w_string(eq_p + 1))
      idx += 1
  pthread_mutex_unlock(st)
  result

fn __w_env(name_val) (i64) i64
  Tungsten.export!("__w_env")
  st = __os_state_get(0)
  tls = __os_tls_get(0)
  cacheable_key = 0
  cache_off = 0 ## i64
  sandbox_off = !__sandbox_active?()
  if __wv_is_string?(name_val)
    mode = ((name_val ## u64) >> 1) & 7
    if mode >= 1 && mode <= 6 && sandbox_off
      cacheable_key = 1
      h = ((name_val ## u64) * 0x9E37_79B9_7F4A_7C15) >> 57
      cache_off = 16 + ((h ## i64) & 127) * 24
      epoch0 = raw_atomic_load_u64(st + 64)
      if (raw_load_u64(tls, cache_off) ## i64) == name_val && raw_load_u64(tls, cache_off + 16) == epoch0
        return raw_load_u64(tls, cache_off + 8) ## i64
  __os_env_require_name(name_val)
  name = w_rt_as_str(name_val)
  if __sandbox_stub(wvalue_bits("env"), name) != 0
    return 0
  pthread_mutex_lock(st)
  epoch = raw_atomic_load_u64(st + 64)
  val_p = getenv(name) ## i64
  result = 0 ## i64
  cacheable_val = 0
  if val_p == 0
    cacheable_val = 1
  else
    result = w_rt_string_n(val_p, strlen(val_p))
    if (((result ## u64) >> 1) & 7) <= 6
      cacheable_val = 1
  pthread_mutex_unlock(st)
  if cacheable_key != 0 && cacheable_val != 0 && !__sandbox_active?()
    raw_store_u64(tls, cache_off, name_val ## u64)
    raw_store_u64(tls, cache_off + 8, result ## u64)
    raw_store_u64(tls, cache_off + 16, epoch)
  result

# ---- Clocks, Runtime Identity, Print, & Fast Exit ----

fn __w_clock_ms() i64
  Tungsten.export!("__w_clock_ms")
  ts = stack_alloc(16)
  ccall_nobox("clock_gettime", __os_clock_monotonic_id(0), ts)
  __wv_box_int((ptr_load_u64(ts, 0) ## i64) * 1000 + (ptr_load_u64(ts, 8) ## i64) / 1_000_000)

fn __w_clock() i64
  Tungsten.export!("__w_clock")
  __wv_box_double(__os_clock_f64_plat(__os_state_get(0)))

fn __w_clock_ticks_raw() i64
  Tungsten.export!("__w_clock_ticks_raw")
  __os_clock_ticks_plat(__os_state_get(0))

fn __w_deadline_ticks_after_seconds(seconds) (i64) i64
  Tungsten.export!("__w_deadline_ticks_after_seconds")
  __os_deadline_after_sec_plat(__os_state_get(0), seconds)

fn __w_deadline_ticks_after_ms(ms) (i64) i64
  Tungsten.export!("__w_deadline_ticks_after_ms")
  __os_deadline_after_ms_plat(__os_state_get(0), ms)

fn __w_clock_ns_raw() i64
  Tungsten.export!("__w_clock_ns_raw")
  __os_clock_ns_plat(__os_state_get(0))

fn __w_elapsed_seconds_since_ns(start_ns) (i64) i64
  Tungsten.export!("__w_elapsed_seconds_since_ns")
  el = __os_clock_ns_plat(__os_state_get(0)) - start_ns
  __wv_box_double((el ## f64) / ~1_000_000_000.0)

fn __w_elapsed_seconds_since_ticks(start_ticks) (i64) i64
  Tungsten.export!("__w_elapsed_seconds_since_ticks")
  __wv_box_double(__os_elapsed_since_ticks_plat(__os_state_get(0), start_ticks))

fn __w_runtime_identity() i64
  Tungsten.export!("__w_runtime_identity")
  st = __os_state_get(0)
  id = raw_atomic_load_u64(st + 80) ## i64
  if id == 0
    id = w_rt_string_n_known_ascii(w_rt_as_str(wvalue_bits("compiled-runtime")), 16, 1)
    if (((id ## u64) >> 1) & 7) <= 6
      raw_atomic_store_u64(st + 80, id ## u64)
  id

fn __w_print(v) (i64) i64
  Tungsten.export!("__w_print")
  w_print(v)

fn __w_eprint(v) (i64) i64
  Tungsten.export!("__w_eprint")
  __write_wv_stream(ccall_nobox("__rt_stderr_ptr"), v, false)
  fflush(ccall_nobox("__rt_stderr_ptr"))
  0

fn __w_fast_exit(code_val) (i64) i64
  Tungsten.export!("__w_fast_exit")
  fflush(0)
  w_mem_guard_check(0x7FFF_FFFF_FFFF_FFFF)
  ccall_nobox("_exit", w_to_i64(code_val))
  0

fn w_read_bytes(count_val) (i64) i64
  Tungsten.export!("w_read_bytes")
  count = w_to_i64(count_val)
  if count <= 0 || count > 67_108_864
    return 0xFFF9_0000_0000_0000
  buf = malloc(count + 1) ## i64
  if buf == 0
    return 0xFFF9_0000_0000_0000
  stdin_fp = ccall_nobox("__rt_stdin_ptr")
  total = 0 ## i64
  while total < count
    n = fread(buf + total, 1, count - total, stdin_fp)
    if n == 0
      break
    total += n
  raw_store_u8(buf, total, 0)
  if total == 0
    free(buf)
    return 0xFFF9_0000_0000_0000
  w_rt_string_take(buf, total)

# ---- Strict & Parallel DIMACS CNF Parser + Model Streamer ----

fn __os_dimacs_text_info(text_val, sso_buf, out_ptr_slot, out_len_slot) (i64, i64, i64, i64) i64
  if __wv_is_obj?(text_val) && (text_val & 15) == 0 && raw_load_u8(text_val & -16, 0) == 17
    mv = WMmapMetaView.at(text_val & -16)
    if mv$closed != 0
      w_raise_cstr_msg("IOError: DIMACS: mmap is closed")
    ptr_store_u64(out_ptr_slot, 0, mv$data)
    ptr_store_u64(out_len_slot, 0, mv$size ## u64)
    return 0
  s = __wv_is_rope?(text_val) ? w_rope_flatten(text_val) : text_val
  w_str_data(s, sso_buf, out_ptr_slot, out_len_slot)
  0

fn __os_dimacs_err(hdr, code, lineno) (i64, i64, i64) i64
  ptr_store_u64(hdr, 32, code ## u64)
  ptr_store_u64(hdr, 40, lineno ## u64)
  0

fn __os_dimacs_scan_ext(tx, tlen, lits, offs, lens, hdr, hdr_cap, lcap, ccap, count_only, bits) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  st = __os_state_get(0)
  cls = st + 128
  nvars = 0 ## i64
  declared = 0 ## i64
  ncl = 0 ## i64
  nlits = 0 ## i64
  cur_off = 0 ## i64
  cur_len = 0 ## i64
  longest = 0 ## i64
  wc0 = 0 ## i64
  wc1 = 0 ## i64
  wc2 = 0 ## i64
  wc3 = 0 ## i64
  wc4 = 0 ## i64
  wc5 = 0 ## i64
  first_empty = 0 ## i64
  have_header = 0
  done = 0
  line_started = 0
  lineno = 1 ## i64
  i = 0 ## i64
  memset(hdr, 0, (hdr_cap >= 14 ? 14 : 6) << 3)
  while i < tlen && done == 0
    c = raw_load_u8(tx, i) ## i64
    k = raw_load_u8(cls, c) ## i64
    if (k & 1) != 0
      i += 1
      next
    if (k & 2) != 0
      i += 1
      lineno += 1
      line_started = 0
      next
    if line_started == 0
      if c == 37
        done = 1
        break
      at_b1 = (i + 1 >= tlen || (raw_load_u8(cls, raw_load_u8(tx, i + 1) ## i64) & 3) != 0) ? 1 : 0
      if c == 99 && at_b1 != 0
        while i < tlen && raw_load_u8(tx, i) != 10
          i += 1
        next
      if c == 112 && at_b1 != 0
        if have_header != 0
          return __os_dimacs_err(hdr, 1, lineno)
        i += 1
        had_sp = 0
        while i < tlen && (raw_load_u8(cls, raw_load_u8(tx, i) ## i64) & 1) != 0
          had_sp = 1
          i += 1
        if had_sp == 0 || i + 3 > tlen || raw_load_u8(tx, i) != 99 || raw_load_u8(tx, i + 1) != 110 || raw_load_u8(tx, i + 2) != 102
          return __os_dimacs_err(hdr, 2, lineno)
        i += 3
        if i >= tlen || (raw_load_u8(cls, raw_load_u8(tx, i) ## i64) & 1) == 0
          return __os_dimacs_err(hdr, 2, lineno)
        vi = 0
        v0 = 0 ## i64
        v1 = 0 ## i64
        while vi < 2
          had_sp = 0
          while i < tlen && (raw_load_u8(cls, raw_load_u8(tx, i) ## i64) & 1) != 0
            had_sp = 1
            i += 1
          if had_sp == 0 || i >= tlen || (raw_load_u8(cls, raw_load_u8(tx, i) ## i64) & 4) == 0
            return __os_dimacs_err(hdr, 2, lineno)
          hv = 0 ## i64
          while i < tlen && (raw_load_u8(cls, raw_load_u8(tx, i) ## i64) & 4) != 0
            hv = hv * 10 + ((raw_load_u8(tx, i) ## i64) - 48)
            if hv > 2_000_000_000
              return __os_dimacs_err(hdr, 2, lineno)
            i += 1
          if vi == 0
            v0 = hv
          else
            v1 = hv
          vi += 1
        while i < tlen && (raw_load_u8(cls, raw_load_u8(tx, i) ## i64) & 1) != 0
          i += 1
        if i < tlen && raw_load_u8(tx, i) != 10
          return __os_dimacs_err(hdr, 2, lineno)
        nvars = v0
        declared = v1
        have_header = 1
        if declared + 2 > ccap || (bits == 32 && declared > 2_147_483_645)
          return __os_dimacs_err(hdr, 7, lineno)
        next
      if have_header == 0
        return __os_dimacs_err(hdr, 1, lineno)
      if c == 120 && at_b1 != 0
        return __os_dimacs_err(hdr, 8, lineno)
    if have_header == 0
      return __os_dimacs_err(hdr, 1, lineno)
    line_started = 1
    neg = 0
    signed_tok = 0
    if c == 45 || c == 43
      neg = c == 45 ? 1 : 0
      signed_tok = 1
      i += 1
    digit_start = i
    v = 0 ## i64
    while i < tlen
      dg = (raw_load_u8(tx, i) ## i64) - 48
      if dg < 0 || dg > 9
        break
      v = v * 10 + dg
      if v > 2_000_000_000
        return __os_dimacs_err(hdr, 4, lineno)
      i += 1
    if i == digit_start || (i < tlen && (raw_load_u8(cls, raw_load_u8(tx, i) ## i64) & 3) == 0)
      return __os_dimacs_err(hdr, 3, lineno)
    if v == 0
      if i - digit_start != 1 || signed_tok != 0
        return __os_dimacs_err(hdr, 3, lineno)
      if ncl >= declared
        return __os_dimacs_err(hdr, 6, lineno)
      if count_only == 0
        if bits == 32
          raw_store_u32(offs, ncl << 2, cur_off ## u32)
          if lens != 0
            raw_store_u32(lens, ncl << 2, cur_len ## u32)
        else
          ptr_store_u64(offs, ncl << 3, cur_off ## u64)
          if lens != 0
            ptr_store_u64(lens, ncl << 3, cur_len ## u64)
      if hdr_cap >= 14
        if cur_len > longest
          longest = cur_len
        if cur_len == 0
          wc0 += 1
          if first_empty == 0
            first_empty = ncl + 1
        elsif cur_len == 1
          wc1 += 1
        elsif cur_len == 2
          wc2 += 1
        elsif cur_len == 3
          wc3 += 1
        elsif cur_len == 4
          wc4 += 1
        elsif cur_len == 5
          wc5 += 1
      ncl += 1
      cur_off = nlits
      cur_len = 0
    else
      if v > nvars
        return __os_dimacs_err(hdr, 4, lineno)
      if nlits + 1 > lcap || (bits == 32 && nlits >= 2_147_483_647)
        return __os_dimacs_err(hdr, 7, lineno)
      if count_only == 0
        sv = neg != 0 ? (0 - v) : v
        if bits == 32
          raw_store_u32(lits, nlits << 2, sv ## u32)
        else
          ptr_store_u64(lits, nlits << 3, sv ## u64)
      nlits += 1
      cur_len += 1
    if i < tlen
      if raw_load_u8(tx, i) == 10
        lineno += 1
        line_started = 0
      i += 1
  if have_header == 0
    return __os_dimacs_err(hdr, 1, lineno)
  if cur_len != 0
    return __os_dimacs_err(hdr, 5, lineno)
  if ncl != declared
    return __os_dimacs_err(hdr, 6, lineno)
  if count_only == 0 && ncl < ccap
    if bits == 32
      raw_store_u32(offs, ncl << 2, nlits ## u32)
    else
      ptr_store_u64(offs, ncl << 3, nlits ## u64)
  ptr_store_u64(hdr, 0, nvars ## u64)
  ptr_store_u64(hdr, 8, declared ## u64)
  ptr_store_u64(hdr, 16, ncl ## u64)
  ptr_store_u64(hdr, 24, nlits ## u64)
  if hdr_cap >= 14
    ptr_store_u64(hdr, 48, longest ## u64)
    ptr_store_u64(hdr, 56, wc0 ## u64)
    ptr_store_u64(hdr, 64, wc1 ## u64)
    ptr_store_u64(hdr, 72, wc2 ## u64)
    ptr_store_u64(hdr, 80, wc3 ## u64)
    ptr_store_u64(hdr, 88, wc4 ## u64)
    ptr_store_u64(hdr, 96, wc5 ## u64)
    ptr_store_u64(hdr, 104, first_empty ## u64)
  0

fn __os_check_dimacs_arr(val, want_bits) (i64, i64) i64
  if !__wv_is_array?(val)
    w_raise_cstr_msg("TypeError: DIMACS: expected typed Array")
  ap = __wv_arr_ptr(val)
  eb = WArrayMetaView.at(ap)$ebits ## i64
  ok = (want_bits == 64 && (eb == 64 || eb == 66)) || (want_bits == 32 && (eb == 32 || eb == 33)) || (want_bits == 8 && (eb == 8 || eb == 108))
  if !ok
    w_raise_cstr_msg("TypeError: DIMACS: wrong typed Array element width")
  ap

fn __w_parse_dimacs(text_val, lits_val, offs_val, lens_val, hdr_val) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_parse_dimacs")
  sc = stack_alloc(32)
  __os_dimacs_text_info(text_val, sc, sc + 8, sc + 16)
  tx = ptr_load_u64(sc, 8) ## i64
  tlen = ptr_load_u64(sc, 16) ## i64
  ha = WArrayMetaView.at(__os_check_dimacs_arr(hdr_val, 64))
  hsz = ha$size ## i64
  if hsz < 6
    w_raise_cstr_msg("ArgumentError: DIMACS: header buffer is too small")
  hdr = (ha$slots ## i64) + ((ha$start ## i64) << 3)
  if lits_val == 0 && offs_val == 0 && lens_val == 0
    return __os_dimacs_scan_ext(tx, tlen, 0, 0, 0, hdr, hsz, 0x3FFF_FFFF_FFFF_FFFF, 0x3FFF_FFFF_FFFF_FFFF, 1, 64)
  la = WArrayMetaView.at(__os_check_dimacs_arr(lits_val, 64))
  oa = WArrayMetaView.at(__os_check_dimacs_arr(offs_val, 64))
  na = WArrayMetaView.at(__os_check_dimacs_arr(lens_val, 64))
  ccap = (oa$size ## i64) < (na$size ## i64) ? (oa$size ## i64) : (na$size ## i64)
  __os_dimacs_scan_ext(tx, tlen, (la$slots ## i64) + ((la$start ## i64) << 3), (oa$slots ## i64) + ((oa$start ## i64) << 3), (na$slots ## i64) + ((na$start ## i64) << 3), hdr, hsz, la$size ## i64, ccap, 0, 64)

fn __w_parse_dimacs_i32(text_val, lits_val, offs_val, lens_val, hdr_val) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_parse_dimacs_i32")
  sc = stack_alloc(32)
  __os_dimacs_text_info(text_val, sc, sc + 8, sc + 16)
  tx = ptr_load_u64(sc, 8) ## i64
  tlen = ptr_load_u64(sc, 16) ## i64
  ha = WArrayMetaView.at(__os_check_dimacs_arr(hdr_val, 64))
  if (ha$size ## i64) < 6
    w_raise_cstr_msg("ArgumentError: DIMACS: header buffer is too small")
  hdr = (ha$slots ## i64) + ((ha$start ## i64) << 3)
  la = WArrayMetaView.at(__os_check_dimacs_arr(lits_val, 32))
  oa = WArrayMetaView.at(__os_check_dimacs_arr(offs_val, 32))
  na_p = lens_val == 0 ? 0 : __os_check_dimacs_arr(lens_val, 32)
  lens = na_p == 0 ? 0 : ((WArrayMetaView.at(na_p)$slots ## i64) + ((WArrayMetaView.at(na_p)$start ## i64) << 2))
  osz = oa$size ## i64
  nsz = na_p == 0 ? osz : (WArrayMetaView.at(na_p)$size ## i64)
  __os_dimacs_scan_ext(tx, tlen, (la$slots ## i64) + ((la$start ## i64) << 2), (oa$slots ## i64) + ((oa$start ## i64) << 2), lens, hdr, 6, la$size ## i64, nsz < osz ? nsz : osz, 0, 32)

fn __w_dimacs_plan(text_val, hdr_val, plan_val) (i64, i64, i64) i64
  Tungsten.export!("__w_dimacs_plan")
  sc = stack_alloc(32)
  __os_dimacs_text_info(text_val, sc, sc + 8, sc + 16)
  ha = WArrayMetaView.at(__os_check_dimacs_arr(hdr_val, 64))
  pa = WArrayMetaView.at(__os_check_dimacs_arr(plan_val, 64))
  if (ha$size ## i64) < 6 || (pa$size ## i64) < 48
    w_raise_cstr_msg("ArgumentError: DIMACS: plan buffer is too small")
  ptr_store_u64((pa$slots ## i64) + ((pa$start ## i64) << 3), 0, 0 ## u64)
  __os_dimacs_scan_ext(ptr_load_u64(sc, 8) ## i64, ptr_load_u64(sc, 16) ## i64, 0, 0, 0, (ha$slots ## i64) + ((ha$start ## i64) << 3), ha$size ## i64, 0x3FFF_FFFF_FFFF_FFFF, 0x3FFF_FFFF_FFFF_FFFF, 1, 64)
  __wv_box_int(0)

fn __w_dimacs_fill_plan(text_val, lits_val, offs_val, lens_val, hdr_val, plan_val, bits_val) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_dimacs_fill_plan")
  sc = stack_alloc(32)
  __os_dimacs_text_info(text_val, sc, sc + 8, sc + 16)
  bits = __wv_as_int(bits_val)
  if bits != 32 && bits != 64
    w_raise_cstr_msg("ArgumentError: DIMACS: invalid element width")
  ha = WArrayMetaView.at(__os_check_dimacs_arr(hdr_val, 64))
  pa = WArrayMetaView.at(__os_check_dimacs_arr(plan_val, 64))
  if (ha$size ## i64) < 6 || (pa$size ## i64) < 48
    w_raise_cstr_msg("ArgumentError: DIMACS: plan buffer is too small")
  la = WArrayMetaView.at(__os_check_dimacs_arr(lits_val, bits))
  oa = WArrayMetaView.at(__os_check_dimacs_arr(offs_val, bits))
  na_p = lens_val == 0 ? 0 : __os_check_dimacs_arr(lens_val, bits)
  esz = bits == 32 ? 4 : 8
  lens = na_p == 0 ? 0 : ((WArrayMetaView.at(na_p)$slots ## i64) + (WArrayMetaView.at(na_p)$start ## i64) * esz)
  osz = oa$size ## i64
  nsz = na_p == 0 ? osz : (WArrayMetaView.at(na_p)$size ## i64)
  __os_dimacs_scan_ext(ptr_load_u64(sc, 8) ## i64, ptr_load_u64(sc, 16) ## i64, (la$slots ## i64) + (la$start ## i64) * esz, (oa$slots ## i64) + (oa$start ## i64) * esz, lens, (ha$slots ## i64) + ((ha$start ## i64) << 3), 6, la$size ## i64, nsz < osz ? nsz : osz, 0, bits)

fn __os_flush_stdout_buf(buf, len) (i64, i64) i64
  off = 0 ## i64
  while off < len
    n = write(1, buf + off, len - off)
    if n <= 0
      break
    off += n
  0

fn __w_write_dimacs_model(src_val, kind_val, nv_val, stride_val) (i64, i64, i64, i64) i64
  Tungsten.export!("__w_write_dimacs_model")
  kind = __wv_as_int(kind_val)
  nv = __wv_as_int(nv_val)
  stride = __wv_as_int(stride_val)
  if nv < 0
    nv = 0
  if !__wv_is_array?(src_val)
    w_raise_cstr_msg("TypeError: model: expected Array")
  arr_ptr = 0 ## i64
  if kind == 0
    sa = WArrayMetaView.at(__os_check_dimacs_arr(src_val, 8))
    arr_ptr = (sa$slots ## i64) + (sa$start ## i64)
  else
    ma = WArrayMetaView.at(__wv_arr_ptr(src_val))
    eb = ma$ebits ## i64
    sl = ma$slots ## i64
    st_idx = ma$start ## i64
    if eb == 64 || eb == -64 || eb == 66
      arr_ptr = sl + (st_idx << 3)
      kind = 1
    elsif eb == 32 || eb == -32 || eb == 33
      arr_ptr = sl + (st_idx << 2)
      kind = 3
    else
      arr_ptr = sl + (st_idx << 3)
      kind = 2
  fflush(0)
  buf = malloc(262272) ## i64
  dig = buf + 262208
  tmp = buf + 262232
  memset(dig, 0, 24)
  raw_store_u8(dig, 0, 49)
  digits = 1 ## i64
  memcpy(buf, w_rt_as_str(wvalue_bits("s SATISFIABLE\nv")), 15)
  pos = 15 ## i64
  line_len = 1 ## i64
  v = 1 ## i64
  while v <= nv
    neg = 0
    fast_v = 1
    lit = v
    if kind == 0
      sb = ((raw_load_u8(arr_ptr, v * stride) ## i64) << 56) >> 56
      neg = sb < 0 ? 1 : 0
    else
      if kind == 1
        lit = ptr_load_u64(arr_ptr, (v - 1) << 3) ## i64
      elsif kind == 3
        lit = raw_load_i32(arr_ptr, (v - 1) << 2) ## i64
      else
        lit = __wv_as_int(ptr_load_u64(arr_ptr, (v - 1) << 3) ## i64)
      neg = lit < 0 ? 1 : 0
      if (neg != 0 ? (0 - lit) : lit) != v
        fast_v = 0
    if fast_v != 0
      tlen = (neg != 0 ? (digits + 1) : digits) + 1
      if line_len > 1 && line_len + tlen + 2 > 4096
        raw_store_u8(buf, pos, 10)
        raw_store_u8(buf, pos + 1, 118)
        pos += 2
        line_len = 1
      raw_store_u8(buf, pos, 32)
      pos += 1
      if neg != 0
        raw_store_u8(buf, pos, 45)
        pos += 1
      memcpy(buf + pos, dig, digits)
      pos += digits
      line_len += tlen
    else
      mag = (neg != 0 ? (0 - lit) : lit) ## u64
      td = 0 ## i64
      while true
        raw_store_u8(tmp, td, (48 + ((mag % 10) ## i64)) ## u8)
        td += 1
        mag /= 10
        if mag == 0
          break
      tlen = (neg != 0 ? (td + 1) : td) + 1
      if line_len > 1 && line_len + tlen + 2 > 4096
        raw_store_u8(buf, pos, 10)
        raw_store_u8(buf, pos + 1, 118)
        pos += 2
        line_len = 1
      raw_store_u8(buf, pos, 32)
      pos += 1
      if neg != 0
        raw_store_u8(buf, pos, 45)
        pos += 1
      r = td - 1
      while r >= 0
        raw_store_u8(buf, pos, raw_load_u8(tmp, r))
        pos += 1
        r -= 1
      line_len += tlen
    if pos >= 262144
      __os_flush_stdout_buf(buf, pos)
      pos = 0
    k = digits - 1
    if raw_load_u8(dig, k) < 57
      raw_store_u8(dig, k, raw_load_u8(dig, k) + 1)
    else
      while k >= 0 && raw_load_u8(dig, k) == 57
        raw_store_u8(dig, k, 48)
        k -= 1
      if k >= 0
        raw_store_u8(dig, k, raw_load_u8(dig, k) + 1)
      else
        raw_store_u8(dig, 0, 49)
        raw_store_u8(dig, digits, 48)
        digits += 1
    v += 1
  raw_store_u8(buf, pos, 32)
  raw_store_u8(buf, pos + 1, 48)
  raw_store_u8(buf, pos + 2, 10)
  __os_flush_stdout_buf(buf, pos + 3)
  free(buf)
  0

# ---- Dynamic Loading, REPL State, & In-Memory arm64 Mach-O Object Loader ----

fn w_dlopen(path_val) (i64) i64
  Tungsten.export!("w_dlopen")
  h = dlopen(w_rt_as_str(path_val), __os_dlopen_flags(0) ## i32) ## i64
  h == 0 ? 0 : w_int(h)

fn w_dlsym(handle_val, name_val) (i64, i64) i64
  Tungsten.export!("w_dlsym")
  sym = dlsym(w_to_i64(handle_val), w_rt_as_str(name_val)) ## i64
  sym == 0 ? 0 : w_int(sym)

fn w_dlclose(handle_val) (i64) i64
  Tungsten.export!("w_dlclose")
  h = w_to_i64(handle_val)
  if h != 0
    dlclose(h)
  0

# sysctlbyname reads by name (macOS), for code generators reading CPU features
# and models: a boxed int (4- or 8-byte values) / a string, or nil when the
# key is absent and on every other OS.
fn w_sysctl_int(name_val) (i64) i64
  Tungsten.export!("w_sysctl_int")
  __os_sysctl_int_plat(name_val)

fn w_sysctl_str(name_val) (i64) i64
  Tungsten.export!("w_sysctl_str")
  __os_sysctl_str_plat(name_val)

on linux
  fn __os_sysctl_int_plat(name_val) (i64) i64
    0

  fn __os_sysctl_str_plat(name_val) (i64) i64
    0

on macos
  fn __os_sysctl_int_plat(name_val) (i64) i64
    sc = raw_calloc(1, 16)
    raw_store_u64(sc, 8, 8)
    rc = __rt_sysctlbyname(w_rt_as_str(name_val) ## i64, sc ## i64, (sc + 8) ## i64, 0 ## i64, 0 ## i64)
    len = raw_load_u64(sc, 8)
    v = len == 4 ? (raw_load_i32(sc, 0) ## i64) : raw_load_u64(sc, 0)
    raw_free(sc)
    (rc == 0 && (len == 4 || len == 8)) ? w_int(v) : 0

  fn __os_sysctl_str_plat(name_val) (i64) i64
    buf = raw_calloc(1, 272)
    raw_store_u64(buf, 264, 256)
    rc = __rt_sysctlbyname(w_rt_as_str(name_val) ## i64, buf ## i64, (buf + 264) ## i64, 0 ## i64, 0 ## i64)
    len = raw_load_u64(buf, 264)
    res = (rc == 0 && len > 0) ? w_string(buf) : 0
    raw_free(buf)
    res

fn w_dlcall_i64(fn_val) (i64) i64
  Tungsten.export!("w_dlcall_i64")
  w_int(__os_call_fn0_i64(w_to_i64(fn_val)))

fn w_dlcall(fn_val) (i64) i64
  Tungsten.export!("w_dlcall")
  __os_call_fn0_i64(w_to_i64(fn_val))

fn __os_cstr_eq?(a, b) (i64, i64) bool
  a != 0 && b != 0 && strcmp(a, b) == 0

fn w_dlfind_fn(handle_val, name_val) (i64, i64) i64
  Tungsten.export!("w_dlfind_fn")
  h = w_to_i64(handle_val)
  want = __os_strdup_cstr(w_rt_as_str(name_val))
  meta = dlsym(h, w_rt_as_str(wvalue_bits("__w_fn_meta"))) ## i64
  cnt_p = dlsym(h, w_rt_as_str(wvalue_bits("__w_fn_meta_count"))) ## i64
  if meta != 0 && cnt_p != 0
    cnt = raw_load_i32(cnt_p, 0) ## i64
    i = 0
    while i < cnt
      if __os_cstr_eq?(raw_load_u64(meta, i * 32 + 16) ## i64, want)
        res = w_int(raw_load_u64(meta, i * 32) ## i64)
        free(want)
        return res
      i += 1
  smeta = dlsym(h, w_rt_as_str(wvalue_bits("__w_fn_sym_meta"))) ## i64
  scnt_p = dlsym(h, w_rt_as_str(wvalue_bits("__w_fn_sym_meta_count"))) ## i64
  if smeta != 0 && scnt_p != 0
    scnt = raw_load_i32(scnt_p, 0) ## i64
    i = 0
    while i < scnt
      sym_cstr = raw_load_u64(smeta, i * 32) ## i64
      if __os_cstr_eq?(raw_load_u64(smeta, i * 32 + 16) ## i64, want) && sym_cstr != 0
        fn_addr = dlsym(h, sym_cstr) ## i64
        if fn_addr != 0
          free(want)
          return w_int(fn_addr)
      i += 1
  free(want)
  0

fn w_repl_state_get(name) (i64) i64
  Tungsten.export!("w_repl_state_get")
  rs = raw_load_u64(__os_tls_get(0), 0) ## i64
  rs == 0 ? 0 : w_hash_get(rs, name)

fn w_repl_state_set(name, value) (i64, i64) i64
  Tungsten.export!("w_repl_state_set")
  tls = __os_tls_get(0)
  rs = raw_load_u64(tls, 0) ## i64
  if rs == 0
    rs = w_hash_new()
    raw_store_u64(tls, 0, rs ## u64)
    if raw_load_u64(tls, 8) == 0
      raw_store_u64(tls, 8, 1)
      ccall_nobox("w_gc_register_reuse_slot_slow", tls)
  w_hash_set(rs, name, value)
  value

fn w_rt_gc_scan_os_thread_roots(root_fn, ctx) (i64, i64) i64
  Tungsten.export!("w_rt_gc_scan_os_thread_roots", "void(ptr,ptr)")
  tls = ptr_load_u64(__ll_os_tls_slot()) ## i64
  if tls != 0
    rs = raw_load_u64(tls, 0) ## i64
    if rs != 0
      __os_call_root_visitor(root_fn, rs, ctx)
  ccall_nobox("w_rt_gc_scan_spawned_threads", root_fn, ctx)
  0

on linux
  fn __os_jit_load_object_plat(path_val, fn_name_val) (i64, i64) i64
    0

on macos
  fn __os_jit_load_object_plat(path_val, fn_name_val) (i64, i64) i64
    path_dup = __os_strdup_cstr(w_rt_as_str(path_val))
    if path_dup == 0
      return 0
    want = __os_strdup_cstr(w_rt_as_str(fn_name_val))
    if want == 0
      free(path_dup)
      return 0
    fd = ccall_nobox("__rt_open2", path_dup, 0)
    free(path_dup)
    if fd < 0
      free(want)
      return 0
    fsz = lseek(fd ## i32, 0, 2)
    lseek(fd ## i32, 0, 0)
    if fsz <= 32
      close(fd ## i32)
      free(want)
      return 0
    fb = malloc(fsz) ## i64
    if fb == 0
      close(fd ## i32)
      free(want)
      return 0
    got = 0 ## i64
    while got < fsz
      nr = read(fd ## i32, fb + got, fsz - got)
      if nr <= 0
        break
      got += nr
    close(fd ## i32)
    if got != fsz || (raw_load_u32(fb, 0) ## u64) != 0xFEED_FACF
      free(fb)
      free(want)
      return 0

    ws = calloc(1, 102400) ## i64
    if ws == 0
      free(fb)
      free(want)
      return 0
    sects = ws
    sect_off = ws + 1024
    sect_code = ws + 2048
    sect_base = ws + 3072
    stub_key = ws + 4096
    stub_idx = ws + 69632

    ncmds = raw_load_u32(fb, 16) ## i64
    nsect = 0 ## i64
    symtab_cmd = 0 ## i64
    lc = fb + 32
    ci = 0
    while ci < ncmds
      cmd = raw_load_u32(lc, 0) ## i64
      cmdsz = raw_load_u32(lc, 4) ## i64
      if cmd == 25
        sg_nsects = raw_load_u32(lc, 64) ## i64
        k = 0
        while k < sg_nsects && nsect < 128
          ptr_store_u64(sects, nsect << 3, (lc + 72 + k * 80) ## u64)
          nsect += 1
          k += 1
      elsif cmd == 2
        symtab_cmd = lc
      lc += cmdsz
      ci += 1
    if symtab_cmd == 0
      free(ws)
      free(fb)
      free(want)
      return 0

    syms = fb + (raw_load_u32(symtab_cmd, 8) ## i64)
    nsyms = raw_load_u32(symtab_cmd, 12) ## i64
    strs = fb + (raw_load_u32(symtab_cmd, 16) ## i64)

    code_sz = 0 ## i64
    data_sz = 0 ## i64
    i = 0
    while i < nsect
      s = ptr_load_u64(sects, i << 3) ## i64
      al_shift = raw_load_u32(s, 52) ## i64
      al = al_shift < 32 ? (1 << al_shift) : 16
      if al == 0
        al = 1
      sflags = raw_load_u32(s, 64) ## u64
      is_code = ((sflags & 0x8000_0000) != 0 || (sflags & 0x400) != 0) ? 1 : 0
      ptr_store_u64(sect_code, i << 3, is_code ## u64)
      ssz = raw_load_u64(s, 40) ## i64
      if is_code != 0
        code_sz = (code_sz + al - 1) & (0 - al)
        ptr_store_u64(sect_off, i << 3, code_sz ## u64)
        code_sz += ssz
      else
        data_sz = (data_sz + al - 1) & (0 - al)
        ptr_store_u64(sect_off, i << 3, data_sz ## u64)
        data_sz += ssz
      i += 1

    code_sz = (code_sz + 15) & -16
    stub_region = code_sz
    code_sz += 65536
    code_pages = (code_sz + 16383) & -16384
    if code_pages == 0
      code_pages = 16384
    data_pages = (data_sz + 16383) & -16384
    if data_pages == 0
      data_pages = 16384
    total_pages = code_pages + data_pages
    code = mmap(0, total_pages, 3, 4098, -1, 0) ## i64
    if code == -1 || code == 0
      free(ws)
      free(fb)
      free(want)
      return 0
    data_reg = code + code_pages

    i = 0
    while i < nsect
      s = ptr_load_u64(sects, i << 3) ## i64
      base_p = (ptr_load_u64(sect_code, i << 3) != 0 ? code : data_reg) + (ptr_load_u64(sect_off, i << 3) ## i64)
      ptr_store_u64(sect_base, i << 3, base_p ## u64)
      styp = (raw_load_u32(s, 64) & 255) ## i64
      if styp != 1 && styp != 12
        ssz = raw_load_u64(s, 40) ## i64
        if ssz > 0
          memcpy(base_p, fb + (raw_load_u32(s, 48) ## i64), ssz)
      i += 1

    stub_base = code + stub_region
    stub_n = 0 ## i64
    ok = 1
    eh_s = w_rt_as_str(wvalue_bits("__eh_frame"))
    i = 0
    while i < nsect && ok != 0
      s = ptr_load_u64(sects, i << 3) ## i64
      seg0 = raw_load_u32(s, 16) ## u64
      skip_s = ((seg0 == 0x444C_5F5F && raw_load_u8(s, 20) == 0) || (seg0 == 0x5744_5F5F && raw_load_u8(s, 20) == 65) || (memcmp(s, eh_s, 10) == 0 && raw_load_u8(s, 10) == 0))
      if !skip_s
        rel_base = fb + (raw_load_u32(s, 56) ## i64)
        nreloc = raw_load_u32(s, 60) ## i64
        k = 0
        while k < nreloc && ok != 0
          r_addr = raw_load_i32(rel_base, k << 3) ## i64
          r_info = raw_load_u32(rel_base, (k << 3) + 4) ## i64
          r_type = (r_info >> 28) & 15
          if r_type != 10
            if ((r_info >> 27) & 1) == 0
              ok = 0
              break
            addend = 0 ## i64
            if k > 0
              p_addr = raw_load_i32(rel_base, (k - 1) << 3) ## i64
              p_info = raw_load_u32(rel_base, ((k - 1) << 3) + 4) ## i64
              if ((p_info >> 28) & 15) == 10 && p_addr == r_addr
                addend = __os_sext32((p_info & 0xFFFFFF) << 8) >> 8
            if addend == 0 && k + 1 < nreloc
              n_addr = raw_load_i32(rel_base, (k + 1) << 3) ## i64
              n_info = raw_load_u32(rel_base, ((k + 1) << 3) + 4) ## i64
              if ((n_info >> 28) & 15) == 10 && n_addr == r_addr
                addend = __os_sext32((n_info & 0xFFFFFF) << 8) >> 8
            sym_idx = r_info & 0xFFFFFF
            ns = syms + (sym_idx << 4)
            nm = strs + (raw_load_u32(ns, 0) ## i64)
            n_type = (raw_load_u8(ns, 4) & 14) ## i64
            n_sect = raw_load_u8(ns, 5) ## i64
            target = 0 ## i64
            if n_type == 0
              target = __rt_dlsym_default(nm + 1) ## i64
              if target == 0
                ok = 0
                break
            elsif n_sect >= 1 && n_sect <= nsect
              si = n_sect - 1
              sec_hdr = ptr_load_u64(sects, si << 3) ## i64
              target = (ptr_load_u64(sect_base, si << 3) ## i64) + ((raw_load_u64(ns, 8) ## i64) - (raw_load_u64(sec_hdr, 32) ## i64))
            else
              ok = 0
              break
            loc = (ptr_load_u64(sect_base, i << 3) ## i64) + r_addr
            tgt = target + addend
            if r_type == 0
              raw_store_u64(loc, 0, (tgt + (raw_load_u64(loc, 0) ## i64)) ## u64)
            elsif r_type == 2
              disp = tgt - loc
              if disp > 134_217_727 || disp < -134_217_728
                hv = ((tgt ## u64) >> 2) * 0x9E37_79B9_7F4A_7C15
                slot = ((hv >> 51) ## i64) & 8191
                while ptr_load_u64(stub_key, slot << 3) != 0 && (ptr_load_u64(stub_key, slot << 3) ## i64) != tgt
                  slot = (slot + 1) & 8191
                stub = 0 ## i64
                if (ptr_load_u64(stub_key, slot << 3) ## i64) == tgt
                  stub = stub_base + ((raw_load_u32(stub_idx, slot << 2) ## i64) << 4)
                else
                  if stub_n >= 4096
                    ok = 0
                    break
                  stub = stub_base + (stub_n << 4)
                  ptr_store_u64(stub_key, slot << 3, tgt ## u64)
                  raw_store_u32(stub_idx, slot << 2, stub_n ## u32)
                  stub_n += 1
                  raw_store_u32(stub, 0, 0x5800_0050)
                  raw_store_u32(stub, 4, 0xD61F_0200)
                  raw_store_u64(stub, 8, tgt ## u64)
                disp = stub - loc
              ins = raw_load_u32(loc, 0) ## u64
              raw_store_u32(loc, 0, ((ins & 0xFC00_0000) | (((disp >> 2) ## u64) & 0x03FF_FFFF)) ## u32)
            elsif r_type == 3
              pd = (tgt & -4096) - (loc & -4096)
              imm = pd >> 12
              if imm < -1_048_576 || imm >= 1_048_576
                ok = 0
                break
              ins = raw_load_u32(loc, 0) ## u64
              raw_store_u32(loc, 0, ((ins & 0x9F00_001F) | (((imm & 3) ## u64) << 29) | ((((imm >> 2) & 0x7FFFF) ## u64) << 5)) ## u32)
            elsif r_type == 4
              off12 = tgt & 4095
              ins = raw_load_u32(loc, 0) ## u64
              if (ins & 0x3B00_0000) == 0x3900_0000
                off12 >>= ((ins >> 30) & 3) ## i64
              raw_store_u32(loc, 0, ((ins & 0xFFC0_03FF) | (((off12 & 4095) ## u64) << 10)) ## u32)
            else
              ok = 0
              break
          k += 1
      i += 1

    if ok == 0 || mprotect(code, code_pages, 5) != 0
      munmap(code, total_pages)
      free(ws)
      free(fb)
      free(want)
      return 0
    __os_icache_inv(code, code_pages)

    meta_a = 0 ## i64
    cnt_a = 0 ## i64
    smeta_a = 0 ## i64
    scnt_a = 0 ## i64
    s_fm = w_rt_as_str(wvalue_bits("___w_fn_meta"))
    s_fmc = w_rt_as_str(wvalue_bits("___w_fn_meta_count"))
    s_fsm = w_rt_as_str(wvalue_bits("___w_fn_sym_meta"))
    s_fsmc = w_rt_as_str(wvalue_bits("___w_fn_sym_meta_count"))
    si = 0
    while si < nsyms
      ns = syms + (si << 4)
      ntype = (raw_load_u8(ns, 4) & 14) ## i64
      nsect_i = raw_load_u8(ns, 5) ## i64
      if ntype != 0 && nsect_i >= 1 && nsect_i <= nsect
        nm = strs + (raw_load_u32(ns, 0) ## i64)
        sec_hdr = ptr_load_u64(sects, (nsect_i - 1) << 3) ## i64
        addr = (ptr_load_u64(sect_base, (nsect_i - 1) << 3) ## i64) + ((raw_load_u64(ns, 8) ## i64) - (raw_load_u64(sec_hdr, 32) ## i64))
        if meta_a == 0 && __os_cstr_eq?(nm, s_fm)
          meta_a = addr
        elsif cnt_a == 0 && __os_cstr_eq?(nm, s_fmc)
          cnt_a = addr
        elsif smeta_a == 0 && __os_cstr_eq?(nm, s_fsm)
          smeta_a = addr
        elsif scnt_a == 0 && __os_cstr_eq?(nm, s_fsmc)
          scnt_a = addr
      si += 1

    result = 0 ## i64
    if meta_a != 0 && cnt_a != 0
      cnt = raw_load_i32(cnt_a, 0) ## i64
      mi = 0
      while mi < cnt
        if __os_cstr_eq?(raw_load_u64(meta_a, mi * 32 + 16) ## i64, want)
          result = w_int(raw_load_u64(meta_a, mi * 32) ## i64)
          break
        mi += 1
    if result == 0 && smeta_a != 0 && scnt_a != 0
      cnt = raw_load_i32(scnt_a, 0) ## i64
      mi = 0
      while mi < cnt && result == 0
        want_sym = raw_load_u64(smeta_a, mi * 32) ## i64
        if __os_cstr_eq?(raw_load_u64(smeta_a, mi * 32 + 16) ## i64, want) && want_sym != 0
          sk = 0
          while sk < nsyms
            ns = syms + (sk << 4)
            ntype = (raw_load_u8(ns, 4) & 14) ## i64
            nsect_i = raw_load_u8(ns, 5) ## i64
            if ntype != 0 && nsect_i >= 1 && nsect_i <= nsect
              nm = strs + (raw_load_u32(ns, 0) ## i64)
              if __os_cstr_eq?(nm, want_sym) || (raw_load_u8(nm, 0) == 95 && __os_cstr_eq?(nm + 1, want_sym))
                sec_hdr = ptr_load_u64(sects, (nsect_i - 1) << 3) ## i64
                addr = (ptr_load_u64(sect_base, (nsect_i - 1) << 3) ## i64) + ((raw_load_u64(ns, 8) ## i64) - (raw_load_u64(sec_hdr, 32) ## i64))
                result = w_int(addr)
                break
            sk += 1
        mi += 1
    if result == 0
      wl = strlen(want)
      sk = 0
      while sk < nsyms && result == 0
        ns = syms + (sk << 4)
        ntype = (raw_load_u8(ns, 4) & 14) ## i64
        nsect_i = raw_load_u8(ns, 5) ## i64
        if ntype != 0 && nsect_i >= 1 && nsect_i <= nsect
          nm = strs + (raw_load_u32(ns, 0) ## i64)
          if raw_load_u8(nm, 0) == 95 && raw_load_u8(nm, 1) == 119 && raw_load_u8(nm, 2) == 58
            if strlen(nm + 3) == wl && memcmp(nm + 3, want, wl) == 0
              sec_hdr = ptr_load_u64(sects, (nsect_i - 1) << 3) ## i64
              addr = (ptr_load_u64(sect_base, (nsect_i - 1) << 3) ## i64) + ((raw_load_u64(ns, 8) ## i64) - (raw_load_u64(sec_hdr, 32) ## i64))
              result = w_int(addr)
        sk += 1

    free(ws)
    free(fb)
    free(want)
    result

fn w_jit_load_object(path_val, fn_name_val) (i64, i64) i64
  Tungsten.export!("w_jit_load_object")
  __os_jit_load_object_plat(path_val, fn_name_val)
