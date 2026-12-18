# Small POSIX operations missing from the portable File and Instant APIs.
# Typed arguments here are raw machine words. Only trusted FileHandle streams
# become FILE pointers. Guest descriptor numbers never cross this boundary.
-> rb_posix_uid(unused) (i64) i64
  ccall_nobox("getuid") & 0xffffffff

-> rb_native_posix?
  begin
    rb_posix_uid(0)
  rescue e
    # The tree-walking hosts do not have the native ccall_nobox bindings.
    return false
  true

# libc can retain the identity between openlog and closelog. Keep both calls
# together so no guest string is borrowed across Ruby execution. The native
# call has no variadic arguments. Escape every percent in the formatted data.
-> rb_syslog_write(ident, options, facility, priority, message) (i64 i64 i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  name = ccall_nobox("strdup", ccall_nobox("w_string_byte_ptr", ident)) ## i64
  return -1 if name == 0
  body = ccall_nobox("w_string_byte_ptr", message) ## i64
  ccall_nobox("openlog", name, options, facility)
  ccall_nobox("syslog", priority, body)
  ccall_nobox("closelog")
  ccall_nobox("free", name)
  0

-> rb_wall_clock_ns(unused) (i64) i64
  ts = stack_alloc(16)
  rc = ccall_nobox("clock_gettime", 0 ## i64, ts)
  return 0 if rc != 0
  seconds = ptr_load_u64(ts) ## i64
  nanos = ptr_load_u64(ts + 8) ## i64
  seconds * 1000000000 + nanos

-> rb_stream_fd(handle) (i64) i64
  ccall_nobox("fileno", handle) & 0xffffffff

-> rb_posix_path(p) (i64) i64
  cp = ccall_nobox("w_string_byte_ptr", p) ## i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, cp)
  cp

-> rb_change_owner(p, uid, gid, link) (i64 i64 i64 i64) i64
  cp = rb_posix_path(p)
  if link != 0
    return ccall_nobox("lchown", cp, uid, gid) & 0xffffffff
  ccall_nobox("chown", cp, uid, gid) & 0xffffffff

-> rb_make_fifo(p, mode) (i64 i64) i64
  cp = rb_posix_path(p)
  ccall_nobox("mkfifo", cp, mode) & 0xffffffff

-> rb_change_times(p, asec, ausec, msec, musec, link) (i64 i64 i64 i64 i64 i64) i64
  tv = stack_alloc(32)
  ptr_store_u64(tv, asec)
  ptr_store_u64(tv + 8, ausec)
  ptr_store_u64(tv + 16, msec)
  ptr_store_u64(tv + 24, musec)
  cp = rb_posix_path(p)
  if link != 0
    return ccall_nobox("lutimes", cp, tv) & 0xffffffff
  ccall_nobox("utimes", cp, tv) & 0xffffffff

-> rb_set_umask(value) (i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  ccall_nobox("umask", value) & 0o777

-> rb_truncate(p, length) (i64 i64) i64
  cp = rb_posix_path(p)
  ccall_nobox("truncate", cp, length) & 0xffffffff

-> rb_ftruncate(handle, length) (i64 i64) i64
  fd = rb_stream_fd(handle)
  ccall_nobox("ftruncate", fd, length) & 0xffffffff

-> rb_flock(handle, flags) (i64 i64) i64
  fd = rb_stream_fd(handle)
  ccall_nobox("flock", fd, flags) & 0xffffffff

-> rb_link_mode(p, mode) (i64 i64) i64
  cp = rb_posix_path(p)
  on macos
    return ccall_nobox("lchmod", cp, mode) & 0xffffffff
  -1

# A pipe's native descriptors stay private to RbPipeEnd. The return value
# carries both ends across the unboxed boundary in one small integer.
-> rb_pipe_pair(unused) (i64) i64
  fds = stack_alloc(8)
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  rc = ccall_nobox("pipe", fds)
  return -1 if rc != 0
  r = ptr_load_u32(fds) ## i64
  w = ptr_load_u32(fds + 4) ## i64
  (r << 24) | w

-> rb_poll_fd(fd, flags, timeout) (i64 i64 i64) i64
  fds = stack_alloc(8)
  ptr_store_u64(fds, fd | (flags << 32))
  rc = ccall_nobox("poll", fds, 1 ## i64, timeout)
  return 0 if rc <= 0
  (ptr_load_u64(fds) >> 48) & 65535

-> rb_write_fd(fd, data, start, size) (i64 i64 i64 i64) i64
  p = ccall_nobox("w_string_byte_ptr", data) ## i64
  ccall_nobox("write", fd, p + start, size)

-> rb_read_fd(fd, size) (i64 i64) i64
  buffer = ccall_nobox("malloc", size + 1) ## i64
  return 0 if buffer == 0
  got = ccall_nobox("read", fd, buffer, size) ## i64
  if got <= 0
    ccall_nobox("free", buffer)
    return 0
  ccall_nobox("w_rt_string_take", buffer, got)

-> rb_close_fd(fd) (i64) i64
  ccall_nobox("close", fd) & 0xffffffff

-> rb_fsync(handle) (i64) i64
  ccall_nobox("fsync", rb_stream_fd(handle)) & 0xffffffff

# Duplicate only the requested ends into the child's stdio slots. All
# four pipe ends are then closed in the child before exec.
-> rb_redirect_standard(fd, target) (i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  return -1 if fd < 0 || target < 0 || target > 2
  rb_dup_into(fd, target)

-> rb_dup_into(fd, target) (i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  ccall_nobox("dup2", fd, target) & 0xffffffff

-> rb_spawn_pipe(command, rin, win, rout, wout, replace) (i64 i64 i64 i64 i64 i64) i64
  argv = stack_alloc(64)
  actions = stack_alloc(256)
  cmd = ccall_nobox("w_string_byte_ptr", command) ## i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, cmd)
  ptr_store_u64(argv + 32, 0x0068732f6e69622f ## u64)
  ptr_store_u64(argv + 40, 0x632d ## u64)
  ptr_store_u64(argv, argv + 37)
  ptr_store_u64(argv + 8, argv + 40)
  ptr_store_u64(argv + 16, cmd)
  ptr_store_u64(argv + 24, 0 ## u64)
  envp = rb_child_environ(0)
  if replace != 0
    ccall_nobox("execve", argv + 32, argv, envp)
    return -1
  rc = ccall_nobox("posix_spawn_file_actions_init", actions) ## i64
  return -1 if rc != 0
  if rin >= 0
    rc = ccall_nobox("posix_spawn_file_actions_adddup2", actions, rin, 0 ## i64) ## i64
    rc |= ccall_nobox("posix_spawn_file_actions_addclose", actions, rin)
    rc |= ccall_nobox("posix_spawn_file_actions_addclose", actions, win)
  if wout >= 0
    rc |= ccall_nobox("posix_spawn_file_actions_adddup2", actions, wout, 1 ## i64)
    rc |= ccall_nobox("posix_spawn_file_actions_addclose", actions, wout)
    rc |= ccall_nobox("posix_spawn_file_actions_addclose", actions, rout)
  pid = argv + 48
  if rc == 0
    rc = ccall_nobox("posix_spawn", pid, argv + 32, actions, 0 ## i64, argv, envp) ## i64
  ccall_nobox("posix_spawn_file_actions_destroy", actions)
  return -1 if rc != 0
  ptr_load_u32(pid) ## i64

on macos
  fn rb_child_environ(dummy) (i64) i64
    slot = ccall_nobox("_NSGetEnviron") ## i64
    ptr_load_u64(slot) ## i64

on linux
  fn rb_child_environ(dummy) (i64) i64
    ll <<~IR
      entry:
        %p = load ptr, ptr @environ, align 8
        %i = ptrtoint ptr %p to i64
        ret i64 %i
    IR

-> rb_child_signal(pid, signal) (i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  ccall_nobox("kill", pid, signal) & 0xffffffff

# The "-" form of IO.popen returns to the Ruby program in both processes.
# The child inherits only the ends connected to its standard streams.
-> rb_fork_pipe(rin, win, rout, wout) (i64 i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  pid = ccall_nobox("fork") & 0xffffffff
  return -1 if pid == 0xffffffff
  if pid == 0
    if rin >= 0
      ccall_nobox("dup2", rin, 0 ## i64)
      rb_close_fd(rin)
      rb_close_fd(win)
    if wout >= 0
      ccall_nobox("dup2", wout, 1 ## i64)
      rb_close_fd(wout)
      rb_close_fd(rout)
  pid

-> rb_descriptor_stat(path, fd)
  data = wvalue_from_bits(rb_stat_bits(fd))
  data == nil ? nil : FileStat.new(path, data)

-> rb_stat_bits(fd) (i64) i64
  ccall_nobox("__w_fstat_data", fd)

-> rb_mkdir(p, mode) (i64 i64) i64
  cp = rb_posix_path(p)
  ccall_nobox("mkdir", cp, mode) & 0xffffffff

# These descriptor operations take only a verified live handle from RbFiles.
# Darwin passes variadic arguments on the stack. Use the same ABI as
# __sched_fcntl3 in core/runtime/sched.w.
fn rb_fcntl3(fd, cmd, arg) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fd32 = trunc i64 %fd to i32
      %cmd32 = trunc i64 %cmd to i32
      %arg32 = trunc i64 %arg to i32
      %r = call i32 (i32, i32, ...) @fcntl(i32 %fd32, i32 %cmd32, i32 %arg32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

-> rb_set_cloexec(fd, enable) (i64 i64) i64
  rb_fcntl3(fd, 2, enable)

-> rb_get_fd_flags(fd, op) (i64 i64) i64
  rb_fcntl3(fd, op, 0)

-> rb_dup_fd(original) (i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  fd = ccall_nobox("dup", original) & 0xffffffff
  return -1 if fd == 0xffffffff
  rb_set_cloexec(fd, 1)
  fd

-> rb_dup_stream(handle, mode) (i64 i64) i64
  fd = rb_dup_fd(rb_stream_fd(handle))
  return 0 if fd < 0
  fp = rb_fdopen(fd, mode)
  rb_close_fd(fd) if fp == 0
  fp

# O_TMPFILE requires a creation mode even when O_CREAT is absent.
-> rb_open_anonymous(path, flags, perm) (i64 i64 i64) i64
  on linux
    cp = rb_posix_path(path) ## i64
    fd = ccall_nobox("open", cp, flags | 0x80000, perm) & 0xffffffff
    return -rb_posix_errno(0) if fd == 0xffffffff
    return fd
  -1

-> rb_fdopen(fd, mode) (i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  ptr = ccall_nobox("w_string_byte_ptr", mode) ## i64
  ccall_nobox("fdopen", fd, ptr)

-> rb_posix_errno(dummy) (i64) i64
  on macos
    addr = ccall_nobox("__error") ## i64
    return ptr_load_u32(addr) ## i64
  on linux
    addr = ccall_nobox("__errno_location") ## i64
    return ptr_load_u32(addr) ## i64
  0

# A packed vector of validated NUL-terminated strings, with the executable
# name first. POSIX allows the next element (argv[0]) to differ from it.
-> rb_exec_words(packed, count) (i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  argv = ccall_nobox("calloc", count, 8 ## i64) ## i64
  return 12 if argv == 0
  program = ccall_nobox("w_string_byte_ptr", packed) ## i64
  word = program
  i = 0 ## i64
  while i < count - 1
    length = ccall_nobox("strlen", word) ## i64
    word += length + 1
    ptr_store_u64(argv + i * 8, word)
    i += 1
  ccall_nobox("execvp", program, argv)
  error = rb_posix_errno(0)
  ccall_nobox("free", argv)
  error

-> rb_is_tty(fd) (i64) i64
  ccall_nobox("isatty", fd) & 1

-> rb_pread(fd, size, offset) (i64 i64 i64) i64
  buffer = ccall_nobox("malloc", size + 1) ## i64
  return 0 if buffer == 0
  got = ccall_nobox("pread", fd, buffer, size, offset) ## i64
  if got <= 0
    ccall_nobox("free", buffer)
    return 0
  ccall_nobox("w_rt_string_take", buffer, got)

-> rb_pwrite(fd, data, size, offset) (i64 i64 i64 i64) i64
  ptr = ccall_nobox("w_string_byte_ptr", data) ## i64
  ccall_nobox("pwrite", fd, ptr, size, offset)

-> rb_fadvise(fd, offset, size, advice) (i64 i64 i64 i64) i64
  on linux
    return ccall_nobox("posix_fadvise", fd, offset, size, advice) & 0xffffffff
  # POSIX advice can be ignored on hosts without posix_fadvise.
  0

+ RbCopiedFile < FileHandle
  -> new(@path, @mode, @fp)
    nil

# crypt(3) is part of libSystem on Darwin and a separate library on Linux.
# Copy its static result before control returns to the Ruby scheduler.
fn rb_crypt_invoke(fp, key, salt) (i64 i64 i64) i64
  ll <<~IR
    %f = inttoptr i64 %fp to ptr
    %r = call i64 %f(i64 %key, i64 %salt)
    ret i64 %r
  IR

-> rb_crypt_copy(fn, key, salt) (i64 i64 i64) i64
  # Inline strings share a scratch buffer. Own the salt until crypt returns.
  salt_ptr = ccall_nobox("w_string_byte_ptr", salt) ## i64
  salt_copy = ccall_nobox("strdup", salt_ptr) ## i64
  return 0 if salt_copy == 0
  key_ptr = ccall_nobox("w_string_byte_ptr", key) ## i64
  result = rb_crypt_invoke(fn, key_ptr, salt_copy)
  ccall_nobox("free", salt_copy)
  return 0 if result == 0
  rb_pages_read(result, 0, ccall_nobox("strlen", result) ## i64)

-> rb_crypt_address
  handle = nil
  on macos
    handle = ccall("w_dlopen", "/usr/lib/libSystem.B.dylib")
  on linux
    handle = ccall("w_dlopen", "libcrypt.so.1")
    handle = ccall("w_dlopen", "libcrypt.so.2") if handle == nil || handle == 0
  return nil if handle == nil || handle == 0
  ccall("w_dlsym", handle, "crypt")

-> rb_parent_pid(unused) (i64) i64
  ccall_nobox("getppid") & 0xffffffff

-> rb_current_pid(unused) (i64) i64
  ccall_nobox("getpid") & 0xffffffff

-> rb_group_id(pid) (i64) i64
  ccall_nobox("getpgid", pid) & 0xffffffff

# Preserve waitpid's status bits for Process::Status. Never block the
# scheduler in waitpid. The caller yields between polls unless WNOHANG.
-> rb_wait_child(pid, flags) (i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  slot = stack_alloc(8)
  while true
    result = ccall_nobox("waitpid", pid, slot, flags | 1) & 0xffffffff
    if result == 0xffffffff
      next if rb_posix_errno(0) == 4
      return -1
    return 0 if result == 0
    return (result << 16) | (ptr_load_u32(slot) & 65535)
  -1
