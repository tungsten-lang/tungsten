# cinder/par — process primitives for multi-process per-function code generation (`ll_a64.w`).
#
# The compile of one function reads the module (source text, symbol table, IPA summaries) and writes
# nothing another function's compile reads, so functions can be compiled in any order by any process.
# Workers are forked after the module scan: each inherits the whole module copy-on-write, takes
# function indices from a counter in shared memory and leaves its results (code bytes, relocations)
# in a shared mapping of its own. The parent then emits the results in the order a single process
# would have compiled the functions, so the object file is byte for byte the single-process one.
#
# Only the `cinder` command turns this on (`CinderOptConfig#jobs`): `fork` is not safe in a host with
# threads, and a program that embeds Cinder for its JIT must never be forked behind its back.

use ./buf
use ./jit_mem

# `atomicrmw add`: the old value at `addr`, which then holds old + v.
fn cinder_atomic_add64(addr, v) (i64 i64) i64
  ll <<~IR
    %p = inttoptr i64 %addr to ptr
    %old = atomicrmw add ptr %p, i64 %v seq_cst, align 8
    ret i64 %old
  IR

# libc entry points, resolved once: [0] state (0 unresolved, 1 usable, -1 not available), [1] fork,
# [2] waitpid, [3] _exit, [4] mmap, [5] munmap, [6] fflush, [7] getppid, [8] getpid, [9] open, [10] dup2,
# [11] sysconf, [12] kill, [13] usleep
CINDER_PAR_FNS = i64[14]

-> cinder_par_available?
  return CINDER_PAR_FNS[0] == 1 if CINDER_PAR_FNS[0] != 0
  os = cinder_host_os()
  if os != "macos" && os != "linux"
    CINDER_PAR_FNS[0] = -1
    return false
  CINDER_PAR_FNS[1] = cinder_resolve_c_sym("fork")
  CINDER_PAR_FNS[2] = cinder_resolve_c_sym("waitpid")
  CINDER_PAR_FNS[3] = cinder_resolve_c_sym("_exit")
  CINDER_PAR_FNS[4] = cinder_resolve_c_sym("mmap")
  CINDER_PAR_FNS[5] = cinder_resolve_c_sym("munmap")
  CINDER_PAR_FNS[6] = cinder_resolve_c_sym("fflush")
  CINDER_PAR_FNS[7] = cinder_resolve_c_sym("getppid")
  CINDER_PAR_FNS[8] = cinder_resolve_c_sym("getpid")
  CINDER_PAR_FNS[9] = cinder_resolve_c_sym("open")
  CINDER_PAR_FNS[10] = cinder_resolve_c_sym("dup2")
  CINDER_PAR_FNS[11] = cinder_resolve_c_sym("sysconf")
  CINDER_PAR_FNS[12] = cinder_resolve_c_sym("kill")
  CINDER_PAR_FNS[13] = cinder_resolve_c_sym("usleep")
  ok = true
  i = 1
  while i <= 8
    ok = false if CINDER_PAR_FNS[i] == 0
    i += 1
  CINDER_PAR_FNS[0] = ok ? 1 : -1
  ok

# A zero-filled mapping shared with every process forked after it, or 0.
-> cinder_par_map_shared(nbytes)
  flags = cinder_host_os() == "macos" ? 4097 : 33   # MAP_SHARED | MAP_ANON
  p = cinder_raw_call6(CINDER_PAR_FNS[4], 0, nbytes, 3, flags, -1, 0)
  (p == -1 || p == 0) ? 0 : p

-> cinder_par_unmap(addr, nbytes)
  cinder_raw_call2(CINDER_PAR_FNS[5], addr, nbytes) if addr != 0
  nil

# `fork`: 0 in the child, the child's pid in the parent, -1 on failure. Buffered output is flushed
# first so that no process inherits another's unwritten text.
-> cinder_par_fork
  cinder_raw_call1(CINDER_PAR_FNS[6], 0)
  r = cinder_raw_call0(CINDER_PAR_FNS[1]) & 0xFFFFFFFF
  r == 0xFFFFFFFF ? -1 : r

# Block until child `pid` has exited (its status is not used: workers report through shared memory).
-> cinder_par_wait(pid, status_addr)
  r = cinder_raw_call3(CINDER_PAR_FNS[2], pid, status_addr, 0) & 0xFFFFFFFF
  tries = 0
  while r == 0xFFFFFFFF && tries < 64   # EINTR
    r = cinder_raw_call3(CINDER_PAR_FNS[2], pid, status_addr, 0) & 0xFFFFFFFF
    tries += 1
  nil

# Has child `pid` exited? Reaps it if so. A `waitpid` that fails counts as exited: there is nothing left to wait for.
-> cinder_par_reaped?(pid, status_addr)
  r = cinder_raw_call3(CINDER_PAR_FNS[2], pid, status_addr, 1) & 0xFFFFFFFF   # WNOHANG
  r != 0

-> cinder_par_kill(pid)
  cinder_raw_call2(CINDER_PAR_FNS[12], pid, 9) if CINDER_PAR_FNS[12] != 0
  nil

-> cinder_par_sleep_us(us)
  cinder_raw_call1(CINDER_PAR_FNS[13], us) if CINDER_PAR_FNS[13] != 0
  nil

# Leave a forked worker at once: no `at_exit` work, no flush of buffers copied from the parent.
-> cinder_par_exit_child(code)
  cinder_raw_call1(CINDER_PAR_FNS[3], code)
  nil

-> cinder_par_parent_pid
  cinder_raw_call0(CINDER_PAR_FNS[7]) & 0xFFFFFFFF

-> cinder_par_own_pid
  cinder_raw_call0(CINDER_PAR_FNS[8]) & 0xFFFFFFFF

# A worker has nothing of its own to print; an internal error in one must not reach the terminal
# (the parent compiles whatever a worker did not deliver, and reports the error itself if it recurs).
-> cinder_par_silence_stderr
  return nil if CINDER_PAR_FNS[9] == 0 || CINDER_PAR_FNS[10] == 0
  path = cinder_str_to_cstr_u8("/dev/null")
  fd = cinder_raw_call2(CINDER_PAR_FNS[9], cinder_raw_u8_ptr(wvalue_bits(path) ## i64), 1) & 0xFFFFFFFF
  cinder_raw_call2(CINDER_PAR_FNS[10], fd, 2) if fd != 0xFFFFFFFF
  nil

# CPUs online on this host (1 if it cannot be told).
-> cinder_par_cpu_count
  n = 0
  on macos
    v = ccall("w_sysctl_int", "hw.ncpu")
    n = v if v != nil && v > 0
  if n == 0 && cinder_par_available?() && CINDER_PAR_FNS[11] != 0
    sc = cinder_host_os() == "macos" ? 58 : 84   # _SC_NPROCESSORS_ONLN
    v = cinder_raw_call1(CINDER_PAR_FNS[11], sc)
    n = v if v > 0 && v < 4096
  n < 1 ? 1 : n

# Worker count for the `cinder` command. `CINDER_JOBS=N` decides when set (1 = single process). Otherwise one
# worker per CPU, at most 12 (and at most `TUNGSTEN_SHARD_JOBS`, which `tungsten build` sets when it builds
# several bits at once), on macOS; elsewhere a single process until asked, the forked path having been
# exercised on macOS only.
-> cinder_par_default_jobs
  raw = env("CINDER_JOBS")
  if raw != nil && raw != ""
    j = raw.to_i()
    return 1 if j < 1
    return j > 64 ? 64 : j
  return 1 if cinder_host_os() != "macos"
  n = cinder_par_cpu_count()
  n = 12 if n > 12
  # A build that runs several compiles at once tells each how many CPUs it may use.
  share = env("TUNGSTEN_SHARD_JOBS")
  if share != nil && share != ""
    sj = share.to_i()
    n = sj if sj >= 1 && sj < n
  n

# Copy string `s` to raw memory at `addr`; its byte length.
-> cinder_par_put_str(addr, s)
  n = cinder_blen(s)
  if n > 16
    cinder_raw_memcpy(addr, cinder_heap_str_ptr(wvalue_bits(s) ## i64), n)
  else
    i = 0
    while i < n
      cinder_store8(addr, i, s.byte_at(i))
      i += 1
  n

# The `n` bytes at `addr` as a String.
-> cinder_par_get_str(addr, n)
  return "" if n <= 0
  arr = u8[n + 1]
  cinder_raw_memcpy(cinder_raw_u8_ptr(wvalue_bits(arr) ## i64), addr, n)
  ccall("w_string_take_byte_array", arr, n)
