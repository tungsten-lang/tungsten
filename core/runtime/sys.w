# Shared low-level runtime declarations, zero-overhead TLS/process state,
# allocation profiler, and memory ceiling helpers for core/runtime/*.w.

fn malloc(sz) (i64) i64
  Tungsten.alwaysinline!
  raw_malloc(sz)

fn raw_load_i64(p, off) (i64 i64) i64
  Tungsten.alwaysinline!
  raw_load_u64(p, off) ## i64

fn ptr_load_i128(p) (i64) i128
  Tungsten.alwaysinline!
  lo = (raw_load_u64(p, 0) ## u64) ## u128
  hi = (raw_load_u64(p, 8) ## u64) ## u128
  (lo | (hi << 64)) ## i128

fn ptr_store_i128(p, val) (i64 i128) i64
  Tungsten.alwaysinline!
  u = val ## u128
  raw_store_u64(p, 0, (u ## i64))
  raw_store_u64(p, 8, ((u >> 64) ## i64))
  0

fn calloc(n, sz) (i64 i64) i64
  Tungsten.alwaysinline!
  raw_calloc(n, sz)

fn realloc(p, sz) (i64 i64) i64
  Tungsten.alwaysinline!
  raw_realloc(p, sz)

fn free(p) (i64) i64
  Tungsten.alwaysinline!
  raw_free(p)

fn memcpy(d, s, n) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  raw_memcpy(d, s, n)

fn memmove(d, s, n) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  raw_memmove(d, s, n)

fn memset(d, c, n) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  raw_memset(d, c, n)

fn memcmp(a, b, n) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  raw_memcmp(a, b, n)

fn memchr(s, c, n) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %s to ptr
      %c32 = trunc i64 %c to i32
      %r = call ptr @memchr(ptr %p, i32 %c32, i64 %n)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn strlen(s) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %s to ptr
      %r = call i64 @strlen(ptr %p)
      ret i64 %r
  IR

fn strcmp(a, b) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pa = inttoptr i64 %a to ptr
      %pb = inttoptr i64 %b to ptr
      %r = call i32 @strcmp(ptr %pa, ptr %pb)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn strncmp(a, b, n) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pa = inttoptr i64 %a to ptr
      %pb = inttoptr i64 %b to ptr
      %r = call i32 @strncmp(ptr %pa, ptr %pb, i64 %n)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn strdup(s) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %s to ptr
      %r = call ptr @strdup(ptr %p)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn strndup(s, n) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %s to ptr
      %r = call ptr @strndup(ptr %p, i64 %n)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn strchr(s, c) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %s to ptr
      %c32 = trunc i64 %c to i32
      %r = call ptr @strchr(ptr %p, i32 %c32)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn strrchr(s, c) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %s to ptr
      %c32 = trunc i64 %c to i32
      %r = call ptr @strrchr(ptr %p, i32 %c32)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn __c_strtod_bits(s, ep) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %ps = inttoptr i64 %s to ptr
      %pe = inttoptr i64 %ep to ptr
      %d = call double @strtod(ptr %ps, ptr %pe)
      %b = bitcast double %d to i64
      ret i64 %b
  IR

fn strtod(s, ep) (i64 i64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__c_strtod_bits(s, ep) ## u64)

fn getenv(s) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %s to ptr
      %r = call ptr @getenv(ptr %p)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn abort() () i64
  ll <<~IR
    entry:
      call void @abort()
      unreachable
  IR

fn __c_exit(code) (i64) i64
  ll <<~IR
    entry:
      %c32 = trunc i64 %code to i32
      call void @exit(i32 %c32)
      unreachable
  IR

fn fopen(p, m) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %p to ptr
      %mp = inttoptr i64 %m to ptr
      %r = call ptr @fopen(ptr %pp, ptr %mp)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn fclose(f) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %f to ptr
      %r = call i32 @fclose(ptr %fp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn fread(b, sz, nm, f) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %bp = inttoptr i64 %b to ptr
      %fp = inttoptr i64 %f to ptr
      %r = call i64 @fread(ptr %bp, i64 %sz, i64 %nm, ptr %fp)
      ret i64 %r
  IR

fn fwrite(b, sz, nm, f) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %bp = inttoptr i64 %b to ptr
      %fp = inttoptr i64 %f to ptr
      %r = call i64 @fwrite(ptr %bp, i64 %sz, i64 %nm, ptr %fp)
      ret i64 %r
  IR

fn fflush(f) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %f to ptr
      %r = call i32 @fflush(ptr %fp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn fputc(c, f) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %c32 = trunc i64 %c to i32
      %fp = inttoptr i64 %f to ptr
      %r = call i32 @fputc(i32 %c32, ptr %fp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn fseeko(f, off, wh) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %f to ptr
      %w32 = trunc i64 %wh to i32
      %r = call i32 @fseeko(ptr %fp, i64 %off, i32 %w32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn ftello(f) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %f to ptr
      %r = call i64 @ftello(ptr %fp)
      ret i64 %r
  IR

fn feof(f) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %f to ptr
      %r = call i32 @feof(ptr %fp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn getline(lp, np, f) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p1 = inttoptr i64 %lp to ptr
      %p2 = inttoptr i64 %np to ptr
      %fp = inttoptr i64 %f to ptr
      %r = call i64 @getline(ptr %p1, ptr %p2, ptr %fp)
      ret i64 %r
  IR

fn remove(p) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %p to ptr
      %r = call i32 @remove(ptr %pp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn read(fd, b, n) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %bp = inttoptr i64 %b to ptr
      %r = call i64 @read(i32 %f32, ptr %bp, i64 %n)
      ret i64 %r
  IR

fn write(fd, b, n) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %bp = inttoptr i64 %b to ptr
      %r = call i64 @write(i32 %f32, ptr %bp, i64 %n)
      ret i64 %r
  IR

fn close(fd) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %r = call i32 @close(i32 %f32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pipe(fds) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fds to ptr
      %r = call i32 @pipe(ptr %fp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn unlink(p) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %p to ptr
      %r = call i32 @unlink(ptr %pp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn rename(src, dst) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %sp = inttoptr i64 %src to ptr
      %dp = inttoptr i64 %dst to ptr
      %r = call i32 @rename(ptr %sp, ptr %dp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn lseek(fd, off, wh) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %w32 = trunc i64 %wh to i32
      %r = call i64 @lseek(i32 %f32, i64 %off, i32 %w32)
      ret i64 %r
  IR

fn getpid() () i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = call i32 @getpid()
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn getcwd(b, sz) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %bp = inttoptr i64 %b to ptr
      %r = call ptr @getcwd(ptr %bp, i64 %sz)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn chdir(p) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %p to ptr
      %r = call i32 @chdir(ptr %pp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn rmdir(p) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %p to ptr
      %r = call i32 @rmdir(ptr %pp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn readlink(p, b, sz) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %p to ptr
      %bp = inttoptr i64 %b to ptr
      %r = call i64 @readlink(ptr %pp, ptr %bp, i64 %sz)
      ret i64 %r
  IR

fn symlink(t, l) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %tp = inttoptr i64 %t to ptr
      %lp = inttoptr i64 %l to ptr
      %r = call i32 @symlink(ptr %tp, ptr %lp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn link(t, l) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %tp = inttoptr i64 %t to ptr
      %lp = inttoptr i64 %l to ptr
      %r = call i32 @link(ptr %tp, ptr %lp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn chmod(p, m) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %p to ptr
      %m32 = trunc i64 %m to i32
      %r = call i32 @chmod(ptr %pp, i32 %m32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn utimes(p, t) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %p to ptr
      %tp = inttoptr i64 %t to ptr
      %r = call i32 @utimes(ptr %pp, ptr %tp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn realpath(p, rp) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %p to ptr
      %rpp = inttoptr i64 %rp to ptr
      %r = call ptr @realpath(ptr %pp, ptr %rpp)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn sysconf(n) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %n32 = trunc i64 %n to i32
      %r = call i64 @sysconf(i32 %n32)
      ret i64 %r
  IR

fn mkdir(p, m) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %p to ptr
      %m32 = trunc i64 %m to i32
      %r = call i32 @mkdir(ptr %pp, i32 %m32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn opendir(p) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %p to ptr
      %r = call ptr @opendir(ptr %pp)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn readdir(d) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %dp = inttoptr i64 %d to ptr
      %r = call ptr @readdir(ptr %dp)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn closedir(d) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %dp = inttoptr i64 %d to ptr
      %r = call i32 @closedir(ptr %dp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn mmap(a, len, prot, fl, fd, off) (i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %ap = inttoptr i64 %a to ptr
      %p32 = trunc i64 %prot to i32
      %fl32 = trunc i64 %fl to i32
      %fd32 = trunc i64 %fd to i32
      %r = call ptr @mmap(ptr %ap, i64 %len, i32 %p32, i32 %fl32, i32 %fd32, i64 %off)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn munmap(a, len) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %ap = inttoptr i64 %a to ptr
      %r = call i32 @munmap(ptr %ap, i64 %len)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn mprotect(a, len, prot) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %ap = inttoptr i64 %a to ptr
      %p32 = trunc i64 %prot to i32
      %r = call i32 @mprotect(ptr %ap, i64 %len, i32 %p32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_mutex_init(m, at) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %mp = inttoptr i64 %m to ptr
      %ap = inttoptr i64 %at to ptr
      %r = call i32 @pthread_mutex_init(ptr %mp, ptr %ap)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_mutex_lock(m) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %mp = inttoptr i64 %m to ptr
      %r = call i32 @pthread_mutex_lock(ptr %mp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_mutex_unlock(m) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %mp = inttoptr i64 %m to ptr
      %r = call i32 @pthread_mutex_unlock(ptr %mp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_mutex_trylock(m) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %mp = inttoptr i64 %m to ptr
      %r = call i32 @pthread_mutex_trylock(ptr %mp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_mutex_destroy(m) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %mp = inttoptr i64 %m to ptr
      %r = call i32 @pthread_mutex_destroy(ptr %mp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_cond_init(c, at) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %cp = inttoptr i64 %c to ptr
      %ap = inttoptr i64 %at to ptr
      %r = call i32 @pthread_cond_init(ptr %cp, ptr %ap)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_cond_destroy(c) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %cp = inttoptr i64 %c to ptr
      %r = call i32 @pthread_cond_destroy(ptr %cp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_cond_wait(c, m) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %cp = inttoptr i64 %c to ptr
      %mp = inttoptr i64 %m to ptr
      %r = call i32 @pthread_cond_wait(ptr %cp, ptr %mp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_cond_timedwait(c, m, ts) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %cp = inttoptr i64 %c to ptr
      %mp = inttoptr i64 %m to ptr
      %tp = inttoptr i64 %ts to ptr
      %r = call i32 @pthread_cond_timedwait(ptr %cp, ptr %mp, ptr %tp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_cond_signal(c) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %cp = inttoptr i64 %c to ptr
      %r = call i32 @pthread_cond_signal(ptr %cp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_cond_broadcast(c) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %cp = inttoptr i64 %c to ptr
      %r = call i32 @pthread_cond_broadcast(ptr %cp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_create(th_out, attr_p, fn_p, arg_p) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %tp = inttoptr i64 %th_out to ptr
      %ap = inttoptr i64 %attr_p to ptr
      %fp = inttoptr i64 %fn_p to ptr
      %gp = inttoptr i64 %arg_p to ptr
      %r = call i32 @pthread_create(ptr %tp, ptr %ap, ptr %fp, ptr %gp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_join(th, ret_out) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %tp = inttoptr i64 %th to ptr
      %rp = inttoptr i64 %ret_out to ptr
      %r = call i32 @pthread_join(ptr %tp, ptr %rp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_detach(th) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %tp = inttoptr i64 %th to ptr
      %r = call i32 @pthread_detach(ptr %tp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn pthread_self_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = call ptr @pthread_self()
      %r = ptrtoint ptr %p to i64
      ret i64 %r
  IR

# Thread#kill cancels a thread at its next cancellation point, and a condition
# wait is one: a thread cancelled there dies owning the mutex. Waits on a lock
# that other threads need are bracketed with these two.
fn __rt_cancel_hold() i64
  before = stack_alloc(8) ## i64
  raw_store_u64(before, 0, 0)
  ccall_nobox("pthread_setcancelstate", __rt_cancel_disabled(), before)
  raw_load_u32(before, 0) ## i64

fn __rt_cancel_release(before) (i64) i64
  ccall_nobox("pthread_setcancelstate", before, 0 ## i64)
  0

on macos
  fn __rt_cancel_disabled() i64
    0

on linux
  fn __rt_cancel_disabled() i64
    1

fn sched_yield_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = call i32 @sched_yield()
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn nanosleep(req, rem) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %qp = inttoptr i64 %req to ptr
      %mp = inttoptr i64 %rem to ptr
      %r = call i32 @nanosleep(ptr %qp, ptr %mp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn arc4random_buf(buf, n) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %bp = inttoptr i64 %buf to ptr
      call void @arc4random_buf(ptr %bp, i64 %n)
      ret i64 0
  IR

fn getentropy(buf, n) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %bp = inttoptr i64 %buf to ptr
      %r = call i32 @getentropy(ptr %bp, i64 %n)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn _longjmp(jb, v) (i64 i64) i64
  ll <<~IR
    entry:
      %jp = inttoptr i64 %jb to ptr
      %v32 = trunc i64 %v to i32
      call void @_longjmp(ptr %jp, i32 %v32)
      unreachable
  IR

fn isatty(fd) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %r = call i32 @isatty(i32 %f32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn dlopen(path, mode) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %path to ptr
      %m32 = trunc i64 %mode to i32
      %r = call ptr @dlopen(ptr %pp, i32 %m32)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn dlsym(h, sym) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %hp = inttoptr i64 %h to ptr
      %sp = inttoptr i64 %sym to ptr
      %r = call ptr @dlsym(ptr %hp, ptr %sp)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

# Look a symbol up in everything the process has loaded. RTLD_DEFAULT is NULL
# on Linux and -2 on macOS and the BSDs; glibc dereferences any other handle.
fn __rt_dlsym_default(sym) (i64) i64
  on linux
    return dlsym(0, sym)
  dlsym(-2, sym)

fn dlclose(h) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %hp = inttoptr i64 %h to ptr
      %r = call i32 @dlclose(ptr %hp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn poll(fds, nfds, tms) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fds to ptr
      %n32 = trunc i64 %nfds to i32
      %t32 = trunc i64 %tms to i32
      %r = call i32 @poll(ptr %fp, i32 %n32, i32 %t32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn socket(dom, typ, proto) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %d32 = trunc i64 %dom to i32
      %t32 = trunc i64 %typ to i32
      %p32 = trunc i64 %proto to i32
      %r = call i32 @socket(i32 %d32, i32 %t32, i32 %p32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn bind(fd, addr, alen) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %ap = inttoptr i64 %addr to ptr
      %l32 = trunc i64 %alen to i32
      %r = call i32 @bind(i32 %f32, ptr %ap, i32 %l32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn listen(fd, bl) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %b32 = trunc i64 %bl to i32
      %r = call i32 @listen(i32 %f32, i32 %b32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn accept(fd, addr, alenp) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %ap = inttoptr i64 %addr to ptr
      %lp = inttoptr i64 %alenp to ptr
      %r = call i32 @accept(i32 %f32, ptr %ap, ptr %lp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn connect(fd, addr, alen) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %ap = inttoptr i64 %addr to ptr
      %l32 = trunc i64 %alen to i32
      %r = call i32 @connect(i32 %f32, ptr %ap, i32 %l32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn send(fd, buf, len, fl) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %bp = inttoptr i64 %buf to ptr
      %fl32 = trunc i64 %fl to i32
      %r = call i64 @send(i32 %f32, ptr %bp, i64 %len, i32 %fl32)
      ret i64 %r
  IR

fn sendto(fd, buf, len, fl, dst, dlen) (i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %bp = inttoptr i64 %buf to ptr
      %fl32 = trunc i64 %fl to i32
      %dp = inttoptr i64 %dst to ptr
      %dl32 = trunc i64 %dlen to i32
      %r = call i64 @sendto(i32 %f32, ptr %bp, i64 %len, i32 %fl32, ptr %dp, i32 %dl32)
      ret i64 %r
  IR

fn recv(fd, buf, len, fl) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %bp = inttoptr i64 %buf to ptr
      %fl32 = trunc i64 %fl to i32
      %r = call i64 @recv(i32 %f32, ptr %bp, i64 %len, i32 %fl32)
      ret i64 %r
  IR

fn recvfrom(fd, buf, len, fl, src, slenp) (i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %bp = inttoptr i64 %buf to ptr
      %fl32 = trunc i64 %fl to i32
      %sp = inttoptr i64 %src to ptr
      %lp = inttoptr i64 %slenp to ptr
      %r = call i64 @recvfrom(i32 %f32, ptr %bp, i64 %len, i32 %fl32, ptr %sp, ptr %lp)
      ret i64 %r
  IR

fn setsockopt(fd, lvl, opt, val, vlen) (i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %l32 = trunc i64 %lvl to i32
      %o32 = trunc i64 %opt to i32
      %vp = inttoptr i64 %val to ptr
      %vl32 = trunc i64 %vlen to i32
      %r = call i32 @setsockopt(i32 %f32, i32 %l32, i32 %o32, ptr %vp, i32 %vl32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn getsockopt(fd, lvl, opt, val, vlenp) (i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %l32 = trunc i64 %lvl to i32
      %o32 = trunc i64 %opt to i32
      %vp = inttoptr i64 %val to ptr
      %lp = inttoptr i64 %vlenp to ptr
      %r = call i32 @getsockopt(i32 %f32, i32 %l32, i32 %o32, ptr %vp, ptr %lp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn getaddrinfo(node, serv, hints, res) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %np = inttoptr i64 %node to ptr
      %sp = inttoptr i64 %serv to ptr
      %hp = inttoptr i64 %hints to ptr
      %rp = inttoptr i64 %res to ptr
      %r = call i32 @getaddrinfo(ptr %np, ptr %sp, ptr %hp, ptr %rp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn freeaddrinfo(res) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %rp = inttoptr i64 %res to ptr
      call void @freeaddrinfo(ptr %rp)
      ret i64 0
  IR

fn inet_pton(af, src, dst) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %a32 = trunc i64 %af to i32
      %sp = inttoptr i64 %src to ptr
      %dp = inttoptr i64 %dst to ptr
      %r = call i32 @inet_pton(i32 %a32, ptr %sp, ptr %dp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn inet_ntop(af, src, dst, sz) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %a32 = trunc i64 %af to i32
      %sp = inttoptr i64 %src to ptr
      %dp = inttoptr i64 %dst to ptr
      %s32 = trunc i64 %sz to i32
      %r = call ptr @inet_ntop(i32 %a32, ptr %sp, ptr %dp, i32 %s32)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn tcgetattr(fd, tp) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %p = inttoptr i64 %tp to ptr
      %r = call i32 @tcgetattr(i32 %f32, ptr %p)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn tcsetattr(fd, act, tp) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %a32 = trunc i64 %act to i32
      %p = inttoptr i64 %tp to ptr
      %r = call i32 @tcsetattr(i32 %f32, i32 %a32, ptr %p)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

+ WBigintMetaView
  - data (raw)
    u8  btype
    u8  shared
    u8  alloc_src
    u8  pool_bucket
    i32 size
    u32 cap
    u32 _pad2

fn w_gc_alloc_slow(k, p, b) (i64 i64 i64) i64
  Tungsten.export!("w_gc_alloc_slow", "void(i32,ptr,i64)")
  Tungsten.alwaysinline!
  w_gc_register_slow(p, k, b)

fn w_gc_register_reuse_slot(s) (i64) i64
  Tungsten.export!("w_gc_register_reuse_slot", "void(ptr)")
  Tungsten.alwaysinline!
  if __rt_gc_track_active() != 0
    w_gc_register_reuse_slot_slow(s)
  0

fn w_bigint_release_extern(v) (i64) i64
  Tungsten.export!("w_bigint_release_extern", "void(i64)")
  Tungsten.alwaysinline!
  ccall_nobox("w_bigint_release_dead_raw", v)

fn w_bigint_mark_shared_extern(v) (i64) i64
  Tungsten.export!("w_bigint_mark_shared_extern", "i64(i64)")
  Tungsten.alwaysinline!
  bv = WBigintMetaView.at(v & 0x0000_FFFF_FFFF_FFFE)
  if bv$shared != 255
    bv$shared = bv$shared + 1
  v

fn w_bigint_from_i128_parts(lo, hi) (i64 i64) i64
  Tungsten.export!("w_bigint_from_i128_parts", "i64(i64,i64)")
  Tungsten.inline!
  neg = hi < 0
  u_lo = lo ## u64
  u_hi = hi ## u64
  if neg
    u_lo = (0 ## u64) - u_lo
    u_hi = ((0 ## u64) - u_hi) - (u_lo != 0 ? (1 ## u64) : (0 ## u64))
  if u_hi == 0
    if neg
      if u_lo <= 0x8000_0000_0000
        return (0xFFFA_0000_0000_0000 | ((-(u_lo ## i64)) & 0xFFFF_FFFF_FFFF)) ## i64
    else
      if u_lo <= 0x7FFF_FFFF_FFFF
        return (0xFFFA_0000_0000_0000 | u_lo) ## i64
  bv_wv = ccall_nobox("w_bigint_alloc_hot8_raw") ## i64
  bp = bv_wv & 0x0000_FFFF_FFFF_FFFE
  ptr_store_u64(bp + 16, 0, u_lo)
  if u_hi != 0
    ptr_store_u64(bp + 16, 8, u_hi)
    return ccall_nobox("w_bigint_seal_raw", bv_wv, neg ? -2 : 2)
  ccall_nobox("w_bigint_seal_raw", bv_wv, neg ? -1 : 1)

fn w_bigint_to_double_extern(v) (i64) f64
  Tungsten.export!("w_bigint_to_double_extern", "double(i64)")
  Tungsten.inline!
  bp = v & 0x0000_FFFF_FFFF_FFFE
  bv = WBigintMetaView.at(bp)
  raw_sz = bv$size ## i64
  sz = (v & 1) != 0 ? -raw_sz : raw_sz
  if sz == 0
    return ~0.0
  neg = sz < 0
  n = neg ? -sz : sz
  top = ptr_load_u64(bp + 16, (n - 1) << 3) ## u64
  acc = top ## f64
  if n >= 2
    sec = ptr_load_u64(bp + 16, (n - 2) << 3) ## u64
    acc = acc * ~18446744073709551616.0 + (sec ## f64)
    k = 2 ## i64
    while k < n
      acc = acc * ~18446744073709551616.0
      k += 1
  neg ? -acc : acc

fn w_bigint_cmp_extern(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_cmp_extern", "i32(i64,i64)")
  Tungsten.inline!
  ap = a & 0x0000_FFFF_FFFF_FFFE
  bp = b & 0x0000_FFFF_FFFF_FFFE
  asz = WBigintMetaView.at(ap)$size ## i64
  bsz = WBigintMetaView.at(bp)$size ## i64
  if (a & 1) != 0
    asz = -asz
  if (b & 1) != 0
    bsz = -bsz
  if asz != bsz
    return asz < bsz ? -1 : 1
  if asz == 0
    return 0
  neg = asz < 0
  n = neg ? -asz : asz
  i = n - 1
  while i >= 0
    la = ptr_load_u64(ap + 16, i << 3) ## u64
    lb = ptr_load_u64(bp + 16, i << 3) ## u64
    if la != lb
      if la < lb
        return neg ? 1 : -1
      return neg ? -1 : 1
    i -= 1
  0

fn w_bigint_eq_i64_extern(bi_v, iv) (i64 i64) i64
  Tungsten.export!("w_bigint_eq_i64_extern", "i32(i64,i64)")
  Tungsten.inline!
  bp = bi_v & 0x0000_FFFF_FFFF_FFFE
  raw_sz = WBigintMetaView.at(bp)$size ## i64
  sz = (bi_v & 1) != 0 ? -raw_sz : raw_sz
  if iv == 0
    return sz == 0 ? 1 : 0
  if iv > 0
    if sz != 1
      return 0
    return (ptr_load_u64(bp + 16) ## u64) == (iv ## u64) ? 1 : 0
  if sz != -1
    return 0
  mag = (0 ## u64) - (iv ## u64)
  (ptr_load_u64(bp + 16) ## u64) == mag ? 1 : 0

fn w_bigint_hash_extern(v) (i64) i64
  Tungsten.export!("w_bigint_hash_extern", "i64(i64)")
  Tungsten.inline!
  bp = v & 0x0000_FFFF_FFFF_FFFE
  raw_sz = WBigintMetaView.at(bp)$size ## i64
  sz = (v & 1) != 0 ? -raw_sz : raw_sz
  neg = sz < 0
  n = neg ? -sz : sz
  if n == 1
    l0 = ptr_load_u64(bp + 16) ## u64
    if !neg && l0 <= 0x7FFF_FFFF_FFFF_FFFF
      x = l0 ^ (l0 >> 30)
      x = x * 0xBF58_476D_1CE4_E5B9
      x = (x ^ (x >> 27)) * 0x94D0_49BB_1331_11EB
      return (x ^ (x >> 31)) ## i64
    if neg && l0 <= 0x8000_0000_0000_0000
      iv = ((0 ## u64) - l0)
      x = iv ^ (iv >> 30)
      x = x * 0xBF58_476D_1CE4_E5B9
      x = (x ^ (x >> 27)) * 0x94D0_49BB_1331_11EB
      return (x ^ (x >> 31)) ## i64
  h = (sz ## u64) * 0x9E37_79B9_7F4A_7C15
  i = 0 ## i64
  while i < n
    w = ptr_load_u64(bp + 16, i << 3) ## u64
    w ^= w >> 30
    w *= 0xBF58_476D_1CE4_E5B9
    h = (h ^ w) * 0x94D0_49BB_1331_11EB
    i += 1
  (h ^ (h >> 31)) ## i64

fn w_bigint_to_s_extern(v) (i64) i64
  Tungsten.export!("w_bigint_to_s_extern", "i64(i64)")
  Tungsten.alwaysinline!
  ccall_nobox("w_bigint_to_s", v, 0xFFFA_0000_0000_000A)

fn __ll_arena_state_slot_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_arena_state to i64
      ret i64 %i
  IR

fn __rt_arena_state_slot_addr() i64
  Tungsten.export!("__rt_arena_state_slot_addr")
  Tungsten.alwaysinline!
  __ll_arena_state_slot_addr(0)

fn __ll_arrays_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_arrays_state to i64
      ret i64 %i
  IR

fn __ll_arrays_state_slot() i64
  Tungsten.alwaysinline!
  __ll_arrays_state_slot_raw(0)

fn __ll_arrays_tls_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @__w_rt_arrays_tls)
      %i = ptrtoint ptr %p to i64
      ret i64 %i
  IR

fn __ll_arrays_tls_slot() i64
  Tungsten.alwaysinline!
  __ll_arrays_tls_slot_raw(0)

fn __ll_gc_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_gc_state to i64
      ret i64 %i
  IR

fn __ll_gc_state_slot() i64
  Tungsten.alwaysinline!
  __ll_gc_state_slot_raw(0)

fn __ll_gc_tls_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @__w_rt_gc_tls)
      %i = ptrtoint ptr %p to i64
      ret i64 %i
  IR

fn __ll_gc_tls_slot() i64
  Tungsten.alwaysinline!
  __ll_gc_tls_slot_raw(0)

fn __ll_gc_track_addr_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @g_gc_track to i64
      ret i64 %i
  IR

fn __ll_gc_track_addr() i64
  Tungsten.alwaysinline!
  __ll_gc_track_addr_raw(0)

fn __ll_gc_auto_addr_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @g_gc_auto to i64
      ret i64 %i
  IR

fn __ll_gc_auto_addr() i64
  Tungsten.alwaysinline!
  __ll_gc_auto_addr_raw(0)

fn __ll_gc_safepoint_addr_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @g_gc_safepoint_req to i64
      ret i64 %i
  IR

fn __ll_gc_safepoint_addr() i64
  Tungsten.alwaysinline!
  __ll_gc_safepoint_addr_raw(0)

fn __ll_sched_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_sched_state to i64
      ret i64 %i
  IR

fn __ll_sched_state_slot() i64
  Tungsten.alwaysinline!
  __ll_sched_state_slot_raw(0)

fn __ll_sched_tls_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @__w_rt_sched_tls)
      %i = ptrtoint ptr %p to i64
      ret i64 %i
  IR

fn __ll_sched_tls_slot() i64
  Tungsten.alwaysinline!
  __ll_sched_tls_slot_raw(0)

fn __ll_os_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_os_state to i64
      ret i64 %i
  IR

fn __ll_os_state_slot() i64
  Tungsten.alwaysinline!
  __ll_os_state_slot_raw(0)

fn __ll_os_tls_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @__w_rt_os_tls)
      %i = ptrtoint ptr %p to i64
      ret i64 %i
  IR

fn __ll_os_tls_slot() i64
  Tungsten.alwaysinline!
  __ll_os_tls_slot_raw(0)

fn __ll_term_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_term_state to i64
      ret i64 %i
  IR

fn __ll_term_state_slot() i64
  Tungsten.alwaysinline!
  __ll_term_state_slot_raw(0)

fn __ll_http_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_http_state to i64
      ret i64 %i
  IR

fn __ll_http_state_slot() i64
  Tungsten.alwaysinline!
  __ll_http_state_slot_raw(0)

fn __ll_http_tls_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @__w_rt_http_tls)
      %i = ptrtoint ptr %p to i64
      ret i64 %i
  IR

fn __ll_http_tls_slot() i64
  Tungsten.alwaysinline!
  __ll_http_tls_slot_raw(0)

fn __ll_dns_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_dns_state to i64
      ret i64 %i
  IR

fn __ll_dns_state_slot() i64
  Tungsten.alwaysinline!
  __ll_dns_state_slot_raw(0)

fn __ll_bigint_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_bigint_state to i64
      ret i64 %i
  IR

fn __ll_bigint_state_slot() i64
  Tungsten.alwaysinline!
  __ll_bigint_state_slot_raw(0)

fn __ll_bigint_tls_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @__w_rt_bigint_cache)
      %i = ptrtoint ptr %p to i64
      ret i64 %i
  IR

fn __ll_bigint_tls_slot() i64
  Tungsten.alwaysinline!
  __ll_bigint_tls_slot_raw(0)

fn __ll_numtheory_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_numtheory_state to i64
      ret i64 %i
  IR

fn __ll_numtheory_state_slot() i64
  Tungsten.alwaysinline!
  __ll_numtheory_state_slot_raw(0)

fn __ll_units_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_units_state to i64
      ret i64 %i
  IR

fn __ll_units_state_slot() i64
  Tungsten.alwaysinline!
  __ll_units_state_slot_raw(0)

fn __ll_units_tls_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @__w_rt_units_tls)
      %i = ptrtoint ptr %p to i64
      ret i64 %i
  IR

fn __ll_units_tls_slot() i64
  Tungsten.alwaysinline!
  __ll_units_tls_slot_raw(0)

fn __ll_unicode_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_unicode_state to i64
      ret i64 %i
  IR

fn __ll_unicode_state_slot() i64
  Tungsten.alwaysinline!
  __ll_unicode_state_slot_raw(0)

fn __ll_unicode_tls_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @__w_rt_unicode_tls)
      %i = ptrtoint ptr %p to i64
      ret i64 %i
  IR

fn __ll_unicode_tls_slot() i64
  Tungsten.alwaysinline!
  __ll_unicode_tls_slot_raw(0)

fn __ll_bc_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_bc_state to i64
      ret i64 %i
  IR

fn __ll_bc_state_slot() i64
  Tungsten.alwaysinline!
  __ll_bc_state_slot_raw(0)

fn __ll_mg_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_mg_state to i64
      ret i64 %i
  IR

fn __ll_mg_state_slot() i64
  Tungsten.alwaysinline!
  __ll_mg_state_slot_raw(0)

fn __ll_qm_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_qm_state to i64
      ret i64 %i
  IR

fn __ll_qm_state_slot() i64
  Tungsten.alwaysinline!
  __ll_qm_state_slot_raw(0)

fn __ll_crypto_state_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_crypto_state to i64
      ret i64 %i
  IR

fn __ll_crypto_state_slot() i64
  Tungsten.alwaysinline!
  __ll_crypto_state_slot_raw(0)

fn __ll_crypto_tls_slot_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @__w_rt_crypto_tls)
      %i = ptrtoint ptr %p to i64
      ret i64 %i
  IR

fn __ll_crypto_tls_slot() i64
  Tungsten.alwaysinline!
  __ll_crypto_tls_slot_raw(0)

fn __ll_hid_pipe_addr_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @g_hid_pipe to i64
      ret i64 %i
  IR

fn __ll_hid_pipe_addr() i64
  Tungsten.alwaysinline!
  __ll_hid_pipe_addr_raw(0)

fn __ll_environ_ptr_raw(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = load ptr, ptr @environ, align 8
      %i = ptrtoint ptr %p to i64
      ret i64 %i
  IR

fn __ll_environ_ptr() i64
  Tungsten.alwaysinline!
  __ll_environ_ptr_raw(0)

+ WAstStoreView
  - data (raw)
    u64 node_base
    u32 node_cursor
    u32 node_cap
    u64 bool_node0
    u64 bool_node1
    u64 sparse_keys
    u64 sparse_heads
    u32 sparse_cap
    u32 sparse_count
    u64 sparse_records
    u32 sparse_rec_cap
    u32 sparse_rec_cursor
    u64 analysis_keys
    u64 analysis_values
    u32 analysis_cap
    u32 analysis_count
    u64 layout_keys
    u64 layout_values
    u32 layout_cap
    u32 layout_count
    u64 intern_hashes
    u64 intern_ids
    u32 intern_cap
    u32 intern_count
    u64 intern_values
    u32 intern_values_cap
    u32 intern_next_id
    u64 body_base
    u32 body_cursor
    u32 body_cap
    u32 body_count
    u32 _pad_bb
    u64 body_builders
    u32 body_builders_cap
    u32 body_builders_used
    u32 body_builder_free
    u32 generation
    u64 span_pages
    u32 span_pages_cap
    u32 _pad_sp0
    u64 span_pool_pages
    u32 span_pool_count
    u32 span_pool_cap
    u32 span_pool_used
    u32 _pad_sp1
    u64 span_dirty_pages
    u32 span_dirty_count
    u32 span_dirty_cap
    u64 span_ovf
    u32 span_ovf_count
    u32 span_ovf_cap
    u32 span_count
    u32 _pad_sp2

on macos
  fn __ll_ns_exec_path(buf, szp) (i64 i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %bp = inttoptr i64 %buf to ptr
        %sp = inttoptr i64 %szp to ptr
        %r = call i32 @_NSGetExecutablePath(ptr %bp, ptr %sp)
        %rx = sext i32 %r to i64
        ret i64 %rx
    IR

  fn __rt_ns_exec_path(buf, szp) (i64 i64) i64
    Tungsten.export!("__rt_ns_exec_path")
    Tungsten.alwaysinline!
    __ll_ns_exec_path(buf, szp)

  fn __ll_stdin_ptr(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %p = load ptr, ptr @__stdinp, align 8
        %i = ptrtoint ptr %p to i64
        ret i64 %i
    IR

  fn __ll_stdout_ptr(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %p = load ptr, ptr @__stdoutp, align 8
        %i = ptrtoint ptr %p to i64
        ret i64 %i
    IR

  fn __ll_stderr_ptr(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %p = load ptr, ptr @__stderrp, align 8
        %i = ptrtoint ptr %p to i64
        ret i64 %i
    IR

  fn __ll_errno_val(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %p = call ptr @__error()
        %v = load i32, ptr %p, align 4
        %r = sext i32 %v to i64
        ret i64 %r
    IR

  fn __ll_errno_ptr(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %p = call ptr @__error()
        %r = ptrtoint ptr %p to i64
        ret i64 %r
    IR

on linux
  fn __ll_stdin_ptr(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %p = load ptr, ptr @stdin, align 8
        %i = ptrtoint ptr %p to i64
        ret i64 %i
    IR

  fn __ll_stdout_ptr(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %p = load ptr, ptr @stdout, align 8
        %i = ptrtoint ptr %p to i64
        ret i64 %i
    IR

  fn __ll_stderr_ptr(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %p = load ptr, ptr @stderr, align 8
        %i = ptrtoint ptr %p to i64
        ret i64 %i
    IR

  fn __ll_errno_val(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %p = call ptr @__errno_location()
        %v = load i32, ptr %p, align 4
        %r = sext i32 %v to i64
        ret i64 %r
    IR

  fn __ll_errno_ptr(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %p = call ptr @__errno_location()
        %r = ptrtoint ptr %p to i64
        ret i64 %r
    IR

fn __ll_stat_call(path, st) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %path to ptr
      %sp = inttoptr i64 %st to ptr
      %r = call i32 @stat(ptr %pp, ptr %sp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn __ll_lstat_call(path, st) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %path to ptr
      %sp = inttoptr i64 %st to ptr
      %r = call i32 @lstat(ptr %pp, ptr %sp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn __ll_fstat_call(fd, st) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fd32 = trunc i64 %fd to i32
      %sp = inttoptr i64 %st to ptr
      %r = call i32 @fstat(i32 %fd32, ptr %sp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn __rt_stdin_ptr() i64
  Tungsten.export!("__rt_stdin_ptr")
  Tungsten.alwaysinline!
  __ll_stdin_ptr(0)

fn __rt_stdout_ptr() i64
  Tungsten.export!("__rt_stdout_ptr")
  Tungsten.alwaysinline!
  __ll_stdout_ptr(0)

fn __rt_stderr_ptr() i64
  Tungsten.export!("__rt_stderr_ptr")
  Tungsten.alwaysinline!
  __ll_stderr_ptr(0)

fn __rt_errno_val() i64
  Tungsten.export!("__rt_errno_val")
  Tungsten.alwaysinline!
  __ll_errno_val(0)

fn __rt_stat_call(path, st) (i64 i64) i64
  Tungsten.export!("__rt_stat_call")
  Tungsten.alwaysinline!
  __ll_stat_call(path, st)

fn __rt_lstat_call(path, st) (i64 i64) i64
  Tungsten.export!("__rt_lstat_call")
  Tungsten.alwaysinline!
  __ll_lstat_call(path, st)

fn __rt_fstat_call(fd, st) (i64 i64) i64
  Tungsten.export!("__rt_fstat_call")
  Tungsten.alwaysinline!
  __ll_fstat_call(fd, st)

fn __ll_state_slot_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @__w_rt_state_ptr to i64
      ret i64 %i
  IR

fn __rt_state_slot_addr() i64
  Tungsten.export!("__rt_state_slot_addr")
  Tungsten.alwaysinline!
  __ll_state_slot_addr(0)

fn __ll_tls_slot_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @__w_rt_tls_ptr)
      %i = ptrtoint ptr %p to i64
      ret i64 %i
  IR

fn __rt_tls_slot_addr() i64
  Tungsten.export!("__rt_tls_slot_addr")
  Tungsten.alwaysinline!
  __ll_tls_slot_addr(0)

fn __ll_string_slab_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @g_string_slab to i64
      ret i64 %i
  IR

fn __rt_string_slab_addr() i64
  Tungsten.export!("__rt_string_slab_addr")
  Tungsten.alwaysinline!
  __ll_string_slab_addr(0)

fn __ll_class_table_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @g_class_table to i64
      ret i64 %i
  IR

fn __rt_class_table_addr() i64
  Tungsten.export!("__rt_class_table_addr")
  Tungsten.alwaysinline!
  __ll_class_table_addr(0)

fn __ll_ast_store_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @g_ast_store to i64
      ret i64 %i
  IR

fn __rt_ast_store_addr() i64
  Tungsten.export!("__rt_ast_store_addr")
  Tungsten.alwaysinline!
  __ll_ast_store_addr(0)

fn w_body_arena_get(offset, i) (u32 u32) i64
  Tungsten.export!("w_body_arena_get", "i64(i32,i32)")
  Tungsten.alwaysinline!
  base = WAstStoreView.at(__ll_ast_store_addr(0))$body_base ## i64
  ptr_load_u64(base, (((offset ## u64) + (i ## u64)) << 3) ## i64) ## i64

fn __ll_wire_arena_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %i = ptrtoint ptr @g_wire_arena to i64
      ret i64 %i
  IR

fn __rt_wire_arena_addr() i64
  Tungsten.export!("__rt_wire_arena_addr")
  Tungsten.alwaysinline!
  __ll_wire_arena_addr(0)

fn __ll_exc_stack_get(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %tp = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @w_exception_stack)
      %p = load ptr, ptr %tp, align 8
      %i = ptrtoint ptr %p to i64
      ret i64 %i
  IR

fn __rt_exc_stack_get() i64
  Tungsten.export!("__rt_exc_stack_get")
  Tungsten.alwaysinline!
  __ll_exc_stack_get(0)

fn __ll_exc_stack_set(v) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %tp = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @w_exception_stack)
      %p = inttoptr i64 %v to ptr
      store ptr %p, ptr %tp, align 8
      ret i64 %v
  IR

fn __rt_exc_stack_set(v) (i64) i64
  Tungsten.export!("__rt_exc_stack_set")
  Tungsten.alwaysinline!
  __ll_exc_stack_set(v)

fn __ll_gc_track_active(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %v = load i32, ptr @g_gc_track, align 4
      %r = sext i32 %v to i64
      ret i64 %r
  IR

fn __rt_gc_track_active() i64
  Tungsten.export!("__rt_gc_track_active")
  Tungsten.alwaysinline!
  __ll_gc_track_active(0)

fn __ll_open2(path, flags) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %path to ptr
      %f32 = trunc i64 %flags to i32
      %r = call i32 (ptr, i32, ...) @open(ptr %pp, i32 %f32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn __rt_open2(path, flags) (i64 i64) i64
  Tungsten.export!("__rt_open2")
  Tungsten.alwaysinline!
  __ll_open2(path, flags)

fn __ll_open3(path, flags, mode) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %path to ptr
      %f32 = trunc i64 %flags to i32
      %m32 = trunc i64 %mode to i32
      %r = call i32 (ptr, i32, ...) @open(ptr %pp, i32 %f32, i32 %m32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn __rt_open3(path, flags, mode) (i64 i64 i64) i64
  Tungsten.export!("__rt_open3")
  Tungsten.alwaysinline!
  __ll_open3(path, flags, mode)

fn __ll_call_fn0(fn_ptr) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      %r = call i64 %fp()
      ret i64 %r
  IR

fn __rt_call_fn0(fn_ptr) (i64) i64
  Tungsten.export!("__rt_call_fn0")
  Tungsten.alwaysinline!
  __ll_call_fn0(fn_ptr)

fn __ll_call_fn1(fn_ptr, a0) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      %r = call i64 %fp(i64 %a0)
      ret i64 %r
  IR

fn __rt_call_fn1(fn_ptr, a0) (i64 i64) i64
  Tungsten.export!("__rt_call_fn1")
  Tungsten.alwaysinline!
  __ll_call_fn1(fn_ptr, a0)

fn __ll_call_fn2(fn_ptr, a0, a1) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      %r = call i64 %fp(i64 %a0, i64 %a1)
      ret i64 %r
  IR

fn __rt_call_fn2(fn_ptr, a0, a1) (i64 i64 i64) i64
  Tungsten.export!("__rt_call_fn2")
  Tungsten.alwaysinline!
  __ll_call_fn2(fn_ptr, a0, a1)

fn __ll_call_fn3(fn_ptr, a0, a1, a2) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      %r = call i64 %fp(i64 %a0, i64 %a1, i64 %a2)
      ret i64 %r
  IR

fn __rt_call_fn3(fn_ptr, a0, a1, a2) (i64 i64 i64 i64) i64
  Tungsten.export!("__rt_call_fn3")
  Tungsten.alwaysinline!
  __ll_call_fn3(fn_ptr, a0, a1, a2)

fn __ll_call_fn4(fn_ptr, a0, a1, a2, a3) (i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      %r = call i64 %fp(i64 %a0, i64 %a1, i64 %a2, i64 %a3)
      ret i64 %r
  IR

fn __rt_call_fn4(fn_ptr, a0, a1, a2, a3) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("__rt_call_fn4")
  Tungsten.alwaysinline!
  __ll_call_fn4(fn_ptr, a0, a1, a2, a3)

fn __ll_call_fn5(fn_ptr, a0, a1, a2, a3, a4) (i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      %r = call i64 %fp(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4)
      ret i64 %r
  IR

fn __rt_call_fn5(fn_ptr, a0, a1, a2, a3, a4) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("__rt_call_fn5")
  Tungsten.alwaysinline!
  __ll_call_fn5(fn_ptr, a0, a1, a2, a3, a4)

fn __ll_call_fn6(fn_ptr, a0, a1, a2, a3, a4, a5) (i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      %r = call i64 %fp(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5)
      ret i64 %r
  IR

fn __rt_call_fn6(fn_ptr, a0, a1, a2, a3, a4, a5) (i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("__rt_call_fn6")
  Tungsten.alwaysinline!
  __ll_call_fn6(fn_ptr, a0, a1, a2, a3, a4, a5)

fn __ll_call_fn7(fn_ptr, a0, a1, a2, a3, a4, a5, a6) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      %r = call i64 %fp(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6)
      ret i64 %r
  IR

fn __rt_call_fn7(fn_ptr, a0, a1, a2, a3, a4, a5, a6) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("__rt_call_fn7")
  Tungsten.alwaysinline!
  __ll_call_fn7(fn_ptr, a0, a1, a2, a3, a4, a5, a6)

fn __ll_call_fn8(fn_ptr, a0, a1, a2, a3, a4, a5, a6, a7) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      %r = call i64 %fp(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7)
      ret i64 %r
  IR

fn __rt_call_fn8(fn_ptr, a0, a1, a2, a3, a4, a5, a6, a7) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("__rt_call_fn8")
  Tungsten.alwaysinline!
  __ll_call_fn8(fn_ptr, a0, a1, a2, a3, a4, a5, a6, a7)

fn __ll_call_fn9(fn_ptr, a0, a1, a2, a3, a4, a5, a6, a7, a8) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      %r = call i64 %fp(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7, i64 %a8)
      ret i64 %r
  IR

fn __rt_call_fn9(fn_ptr, a0, a1, a2, a3, a4, a5, a6, a7, a8) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("__rt_call_fn9")
  Tungsten.alwaysinline!
  __ll_call_fn9(fn_ptr, a0, a1, a2, a3, a4, a5, a6, a7, a8)

fn __ll_call_fn10(fn_ptr, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      %r = call i64 %fp(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7, i64 %a8, i64 %a9)
      ret i64 %r
  IR

fn __rt_call_fn10(fn_ptr, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("__rt_call_fn10")
  Tungsten.alwaysinline!
  __ll_call_fn10(fn_ptr, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9)

fn __ll_call_fn11(fn_ptr, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      %r = call i64 %fp(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7, i64 %a8, i64 %a9, i64 %a10)
      ret i64 %r
  IR

fn __rt_call_fn11(fn_ptr, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("__rt_call_fn11")
  Tungsten.alwaysinline!
  __ll_call_fn11(fn_ptr, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10)

fn __ll_call_ic_builtin(fn_ptr, recv, args_ptr, argc) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      %ap = inttoptr i64 %args_ptr to ptr
      %c32 = trunc i64 %argc to i32
      %r = call i64 %fp(i64 %recv, ptr %ap, i32 %c32)
      ret i64 %r
  IR

fn __rt_call_ic_builtin(fn_ptr, recv, args_ptr, argc) (i64 i64 i64 i64) i64
  Tungsten.export!("__rt_call_ic_builtin")
  Tungsten.alwaysinline!
  __ll_call_ic_builtin(fn_ptr, recv, args_ptr, argc)

fn __ll_call_void1(fn_ptr, a0) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %fn_ptr to ptr
      call void %fp(i64 %a0)
      ret i64 0
  IR

fn __rt_call_void1(fn_ptr, a0) (i64 i64) i64
  Tungsten.export!("__rt_call_void1")
  Tungsten.alwaysinline!
  __ll_call_void1(fn_ptr, a0)

# Process-wide runtime globals struct (`align 8` GEP loads via `WRtCoreState.at`).
+ WRtCoreState
  - data (raw)
    u64 intern_entries
    u64 intern_cap
    u64 intern_count
    u64 slab_hashes
    u64 slab_filter_ptr
    u64 pic_table_ptr
    u64 class_count
    u64 byte_array_class
    u64 any_node_kind_has_methods
    u64 dispatch_ready
    u64 die_catchable
    u64 sandbox_state
    u64 sandbox_attempts
    i64 sandbox_log_fd
    i64 arity_contracts_state
    u64 argv_val
    i64 argc_raw
    u64 argv_raw
    i64 allocprof_state
    u64 allocprof_ptr
    u64 memwatch_limit
    u64 memwatch_started
    u64 type_class_ptr
    u64 node_kind_class_ptr
    u64 loc_files_ptr
    u64 loc_files_count
    u64 loc_files_cap
    u64 fn_meta_sorted
    u64 trace_tables # what w_trace_tables was given; 0 without tables
    u64 fn_sym_count
    u64 cs_sorted
    u64 meta_inited
    u64 wire_ovf_buckets
    u64 wire_ovf_nodes
    u64 wire_ovf_count
    u64 wire_ovf_cap
    u64 wire_field_cache
    u64 ast_syms_ready
    u64 ast_field_sym_ptr
    u64 ast_kind_sym_ptr
    u64 ast_empty_children
    u64 ast_node_key_sym
    u64 sparse_sym_bloom
    u64 sparse_pair_bloom_ptr
    u64 core_cache_seq
    u64 slab_needs_lock
    u64 type_tables_locked
    u64 memo_list_head
    u64 dtoa_tables

# Per-thread runtime state (`align 8` GEP loads via `WRtCoreTls.at`).
+ WRtCoreTls
  - data (raw)
    u64 str_park0
    u64 str_park1
    u64 rope_park0
    u64 rope_park1
    u64 obj_pool_ptr
    u64 obj_pool_counts_ptr
    u64 hash_pool_ptr
    i64 hash_pool_count
    u64 strbuf_pool_ptr
    i64 strbuf_pool_count
    u64 cleanup_buf_ptr
    i64 cleanup_top
    i64 cleanup_cap
    u64 block_return_stack
    u64 exc_frame_pool
    u64 generic_ctor_selected
    u64 generic_ctor_recv
    u64 last_miss_slot
    u64 current_file
    i64 current_line
    i64 current_col
    u64 gets_buf
    u64 gets_cap
    u64 freeze_visited_ptr
    i64 freeze_visited_count
    i64 freeze_visited_cap
    u64 wire_temp_arr
    u64 pic_table_ptr
    u64 loc_error # the caught error current_* belongs to; 0 when it was set since

+ WAllocProfState
  - data (raw)
    u64 count0
    u64 bytes0
    u64 count1
    u64 bytes1
    u64 count2
    u64 bytes2
    u64 count3
    u64 bytes3
    u64 count4
    u64 bytes4
    u64 count5
    u64 bytes5
    u64 count6
    u64 bytes6
    u64 count7
    u64 bytes7

fn __rt_state_init_slow() i64
  Tungsten.cold!
  Tungsten.noinline!
  slot = __rt_state_slot_addr()
  cur = raw_atomic_load_u64(slot) ## i64
  if cur != 0
    return cur
  mem = calloc(1, 512) ## i64
  st = WRtCoreState.at(mem)
  st$sandbox_state = (-1) ## u64
  st$sandbox_log_fd = -1
  st$arity_contracts_state = -1
  st$allocprof_state = -1
  if raw_atomic_cas_u64(slot, 0 ## u64, mem ## u64) == 0
    free(mem)
    return raw_atomic_load_u64(slot) ## i64
  mem

fn __rt_state() i64
  Tungsten.alwaysinline!
  slot = __rt_state_slot_addr()
  p = ptr_load_u64(slot) ## i64
  if p != 0
    return p
  __rt_state_init_slow()

fn __rt_tls_init_slow() i64
  Tungsten.cold!
  Tungsten.noinline!
  slot = __rt_tls_slot_addr()
  mem = calloc(1, 384) ## i64
  ptr_store_u64(slot, mem ## u64)
  mem

fn __rt_tls() i64
  Tungsten.alwaysinline!
  slot = __rt_tls_slot_addr()
  p = ptr_load_u64(slot) ## i64
  if p != 0
    return p
  __rt_tls_init_slow()

fn __rt_gc_notify(kind, ptr_val, bytes) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  if __rt_gc_track_active() != 0
    w_gc_alloc_slow(kind, ptr_val, bytes)
  0

fn __rt_write_cstr_fd(fd, cstr) (i64 i64) i64
  Tungsten.inline!
  if cstr == 0
    return 0
  len = strlen(cstr)
  if len > 0
    write(fd, cstr, len)
  0

fn __rt_allocprof_init_slow(st_addr) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  st = WRtCoreState.at(st_addr)
  buf = stack_alloc(32)
  raw_store_u64(buf, 0x4E455453474E5554)       # "TUNGSTEN"
  raw_store_u64(buf, 8, 0x505F434F4C4C415F)    # "_ALLOC_P"
  raw_store_u32(buf, 16, 0x00464F52)           # "ROF\0"
  ev = getenv(buf)
  if ev != 0 && raw_load_u8(ev) == 49 && raw_load_u8(ev, 1) == 0
    prof = calloc(1, 128) ## i64
    st$allocprof_ptr = prof ## u64
    st$allocprof_state = 1
    return 1
  st$allocprof_state = 0
  0

fn __rt_allocprof(kind, bytes) (i64 i64) i64
  Tungsten.alwaysinline!
  st_addr = __rt_state()
  st = WRtCoreState.at(st_addr)
  flag = st$allocprof_state
  if flag == 0
    return 0
  if flag < 0
    if __rt_allocprof_init_slow(st_addr) == 0
      return 0
  if kind >= 0 && kind < 8
    ap = st$allocprof_ptr ## i64
    raw_atomic_fetch_add_u64(ap + (kind << 4), 1 ## u64)
    raw_atomic_fetch_add_u64(ap + (kind << 4) + 8, bytes ## u64)
  0

fn w_rt_allocprof(kind, bytes) (i64 i64) i64
  Tungsten.export!("w_rt_allocprof", "void(i32,i64)")
  __rt_allocprof(kind, bytes)

on macos
  fn __rt_macos_phys_footprint(dummy) (i64) i64
    buf = stack_alloc(400)
    cnt = stack_alloc(8)
    raw_store_u32(cnt, 0, 93)
    tself = ccall_nobox("task_self_trap") & 0xFFFF_FFFF
    rc = ccall_nobox("task_info", tself, 22 ## i64, buf, cnt)
    if ((rc << 32) >> 32) != 0
      return 0
    raw_load_u64(buf, 144) ## i64

on linux
  fn __rt_macos_phys_footprint(dummy) (i64) i64
    0

fn w_memwatch_get_footprint() i64
  Tungsten.export!("w_memwatch_get_footprint")
  fp = __rt_macos_phys_footprint(0)
  0xFFFA_0000_0000_0000 | (fp & 0xFFFF_FFFF_FFFF)

fn __rt_parse_memlimit_env(st_addr) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  st = WRtCoreState.at(st_addr)
  st$memwatch_started = 1 ## u64
  # "TUNGSTEN_MEMORY_LIMIT\0"
  buf = stack_alloc(32)
  raw_store_u64(buf, 0x4E455453474E5554)
  raw_store_u64(buf, 8, 0x5F59524F4D454D5F)
  raw_store_u64(buf, 16, 0x00000054494D494C)
  ev = getenv(buf)
  if ev == 0
    return 0
  # Parse integer + optional .frac + suffix (K/M/G/T)
  int_part = 0
  frac_num = 0
  frac_den = 1
  in_frac = 0
  i = 0
  while true
    c = raw_load_u8(ev, i) ## i64
    if c >= 48 && c <= 57
      d = c - 48
      if in_frac == 0
        int_part = int_part * 10 + d
      elsif frac_den < 1000000
        frac_num = frac_num * 10 + d
        frac_den = frac_den * 10
      i += 1
    elsif c == 46 && in_frac == 0
      in_frac = 1
      i += 1
    else
      break
  c = raw_load_u8(ev, i) ## i64
  mult = 1
  if c == 75 || c == 107
    mult = 1024
  elsif c == 77 || c == 109
    mult = 1048576
  elsif c == 71 || c == 103
    mult = 1073741824
  elsif c == 84 || c == 116
    mult = 1099511627776
  tot = int_part * mult + (frac_num * mult) / frac_den
  if tot > 0
    st$memwatch_limit = tot ## u64
  tot

fn w_memwatch_set_limit(bytes_v) (i64) i64
  Tungsten.export!("w_memwatch_set_limit")
  st = WRtCoreState.at(__rt_state())
  st$memwatch_started = 1 ## u64
  if ((bytes_v >> 48) & 0xFFFF) == 0xFFFA
    lim = ((bytes_v << 16) >> 16)
    st$memwatch_limit = (lim > 0 ? lim : 0) ## u64
  0

fn w_memwatch_get_limit() i64
  Tungsten.export!("w_memwatch_get_limit")
  st_addr = __rt_state()
  st = WRtCoreState.at(st_addr)
  if st$memwatch_started == 0
    __rt_parse_memlimit_env(st_addr)
  lim = st$memwatch_limit ## i64
  0xFFFA_0000_0000_0000 | (lim & 0xFFFF_FFFF_FFFF)

# ---- Bit Intrinsics & Zero-Overhead Shared Arithmetic/Tag Helpers ----

fn __w_bit_ctlz_u64(v) (u64) i64
  Tungsten.alwaysinline!
  v == 0 ? 64 : clz(v)

fn __w_bit_cttz_u64(v) (u64) i64
  Tungsten.alwaysinline!
  v == 0 ? 64 : cttz(v)

fn __w_bit_ctpop_u64(v) (u64) i64
  Tungsten.alwaysinline!
  popcount(v)

fn __w_bit_ctlz_u32(v) (u64) i64
  Tungsten.alwaysinline!
  w = v & 0xFFFF_FFFF
  w == 0 ? 32 : (clz(w) - 32)

fn __w_bit_cttz_u32(v) (u64) i64
  Tungsten.alwaysinline!
  w = v & 0xFFFF_FFFF
  w == 0 ? 32 : cttz(w)

fn __w_bit_ctpop_u32(v) (u64) i64
  Tungsten.alwaysinline!
  popcount(v & 0xFFFF_FFFF)

fn __w_bit_bswap_u16(v) (u64) i64
  Tungsten.export!("__w_bit_bswap_u16")
  Tungsten.alwaysinline!
  (((v & 0xFF) << 8) | ((v >> 8) & 0xFF)) ## i64

fn __w_bit_bswap_u32(v) (u64) i64
  Tungsten.export!("__w_bit_bswap_u32")
  Tungsten.alwaysinline!
  u = v & 0xFFFF_FFFF
  (((u & 0xFF) << 24) | (((u >> 8) & 0xFF) << 16) | (((u >> 16) & 0xFF) << 8) | ((u >> 24) & 0xFF)) ## i64

fn __w_bit_bswap_u64(v) (u64) i64
  Tungsten.export!("__w_bit_bswap_u64")
  Tungsten.alwaysinline!
  lo = __w_bit_bswap_u32(v) ## u64
  hi = __w_bit_bswap_u32(v >> 32) ## u64
  ((lo << 32) | hi) ## i64

fn __rt_lshr64(x, sh) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = lshr i64 %x, %sh
      ret i64 %r
  IR

fn __rt_shl64(x, sh) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = shl i64 %x, %sh
      ret i64 %r
  IR

fn __rt_mul64(a, b) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = mul i64 %a, %b
      ret i64 %r
  IR

fn __rt_udiv64(a, b) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = udiv i64 %a, %b
      ret i64 %r
  IR

fn __rt_urem64(a, b) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = urem i64 %a, %b
      ret i64 %r
  IR

fn __rt_ult64(a, b) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %c = icmp ult i64 %a, %b
      %r = zext i1 %c to i64
      ret i64 %r
  IR

fn __rt_ule64(a, b) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %c = icmp ule i64 %a, %b
      %r = zext i1 %c to i64
      ret i64 %r
  IR

fn __rt_mulmod_u64(a, b, m) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %a128 = zext i64 %a to i128
      %b128 = zext i64 %b to i128
      %m128 = zext i64 %m to i128
      %prod = mul nuw i128 %a128, %b128
      %rem = urem i128 %prod, %m128
      %res = trunc i128 %rem to i64
      ret i64 %res
  IR

fn __rt_slab_base(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = load ptr, ptr @g_string_slab, align 8
      %r = ptrtoint ptr %p to i64
      ret i64 %r
  IR

fn __rt_str_data_into(wv, sso_buf, out_ptr_slot, out_len_slot) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %s = inttoptr i64 %sso_buf to ptr
      %pp = inttoptr i64 %out_ptr_slot to ptr
      %lp = inttoptr i64 %out_len_slot to ptr
      call void @w_str_data(i64 %wv, ptr %s, ptr %pp, ptr %lp)
      ret i64 0
  IR

fn __alg_non_sso_data_ptr(src_wv) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %sso = alloca [8 x i8], align 8
      %pp = alloca ptr, align 8
      %lp = alloca i64, align 8
      call void @w_str_data(i64 %src_wv, ptr %sso, ptr %pp, ptr %lp)
      %p = load ptr, ptr %pp, align 8
      %r = ptrtoint ptr %p to i64
      ret i64 %r
  IR

fn __rt_raise(wv) (i64) i64
  ll <<~IR
    entry:
      call void @w_raise(i64 %wv)
      unreachable
  IR

fn __rt_w_string(cstr_ptr) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %cstr_ptr to ptr
      %r = call i64 @w_string(ptr %p)
      ret i64 %r
  IR

fn __rt_sext32(v) (i64) i64
  Tungsten.alwaysinline!
  (v << 32) >> 32

fn __rt_zext32(v) (i64) i64
  Tungsten.alwaysinline!
  v & 0xFFFF_FFFF

fn __rt_bswap16(v) (i64) i64
  Tungsten.alwaysinline!
  ((v & 255) << 8) | ((v >> 8) & 255)

fn __rt_bswap32(v) (i64) i64
  Tungsten.alwaysinline!
  u = v & 0xFFFF_FFFF
  ((u & 255) << 24) | (((u >> 8) & 255) << 16) | (((u >> 16) & 255) << 8) | ((u >> 24) & 255)

fn __rt_errno_get(dummy) (i64) i64
  Tungsten.alwaysinline!
  __ll_errno_val(dummy)

fn __rt_errno_set(val) (i64) i64
  Tungsten.alwaysinline!
  raw_store_u32(__ll_errno_ptr(0), 0, val ## u32)
  0

fn __rt_box_f64_bits(bits) (i64) i64
  Tungsten.alwaysinline!
  if (bits & 0x7FF0_0000_0000_0000) == 0x7FF0_0000_0000_0000 && (bits & 0x000F_FFFF_FFFF_FFFF) != 0
    return 0x7FF9_0000_0000_0000
  bits + 0x0001_0000_0000_0000

fn __rt_box_float_bits(bits) (i64) i64
  Tungsten.alwaysinline!
  __rt_box_f64_bits(bits)

fn __rt_unbox_float_bits(v) (i64) i64
  Tungsten.alwaysinline!
  v - 0x0001_0000_0000_0000

fn __rt_box_f64(d) (f64) i64
  Tungsten.alwaysinline!
  __rt_box_f64_bits(raw_f64_to_bits(d) ## i64)

fn __rt_is_double?(v) (i64) i64
  Tungsten.alwaysinline!
  (((v - 0x0001_0000_0000_0000) ## u64) <= 0xFFF0_0000_0000_0000) ? 1 : 0

fn __rt_unbox_f64(v) (i64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64((v - 0x0001_0000_0000_0000) ## u64)

fn __rt_is_obj?(v) (i64) i64
  Tungsten.alwaysinline!
  (v >= 16 && ((v ## u64) >> 48) == 0) ? 1 : 0

fn __rt_unbox_ptr(v) (i64) i64
  Tungsten.alwaysinline!
  v & -16

fn __rt_box_ptr(p, subtag) (i64 i64) i64
  Tungsten.alwaysinline!
  p | (subtag & 15)

fn __rt_is_hash?(v) (i64) i64
  Tungsten.alwaysinline!
  (__rt_is_obj?(v) != 0 && (v & 15) == 5) ? 1 : 0

fn __rt_is_uuid?(v) (i64) i64
  Tungsten.alwaysinline!
  (__rt_is_obj?(v) != 0 && (v & 15) == 13) ? 1 : 0

fn __rt_is_instant?(v) (i64) i64
  Tungsten.alwaysinline!
  (((v ## u64) >> 48) == 0xFFF8) ? 1 : 0

fn __rt_unbox_instant(v) (i64) i64
  Tungsten.alwaysinline!
  (v << 16) >> 16

fn __rt_is_bigint?(v) (i64) i64
  Tungsten.alwaysinline!
  (((v ## u64) >> 48) == 0xFFFB) ? 1 : 0

fn __rt_is_mac?(v) (i64) i64
  Tungsten.alwaysinline!
  if __rt_is_obj?(v) == 0 || (v & 15) != 0
    return 0
  raw_load_u8(v & -16, 0) == 5 ? 1 : 0

fn __rt_is_mmap?(v) (i64) i64
  Tungsten.alwaysinline!
  if __rt_is_obj?(v) == 0 || (v & 15) != 0
    return 0
  raw_load_u8(v & -16, 0) == 17 ? 1 : 0

fn __rt_as_heap_str(v) (i64) i64
  Tungsten.alwaysinline!
  v & 0xFFFF_FFFF_FFF0

fn __rt_box_heap_str(ws) (i64) i64
  Tungsten.alwaysinline!
  0xFFF9_0000_0000_000E | (ws & 0xFFFF_FFFF_FFF0)

fn __rt_box_int(v) (i64) i64
  Tungsten.alwaysinline!
  0xFFFA_0000_0000_0000 | (v & 0xFFFF_FFFF_FFFF)

fn __rt_unbox_int(v) (i64) i64
  Tungsten.alwaysinline!
  (v << 16) >> 16

fn __rt_is_int?(v) (i64) i64
  Tungsten.alwaysinline!
  (((v ## u64) >> 48) == 0xFFFA) ? 1 : 0

fn __rt_box_inline_str(ptr, len) (i64 i64) i64
  Tungsten.inline!
  v = 0xFFF9_0000_0000_0000 | (((len & 7) ## u64) << 1)
  i = 0
  while i < len
    v = v | ((raw_load_u8(ptr, i) ## u64) << (4 + 8 * i))
    i += 1
  v ## i64

fn __rt_is_array?(v) (i64) i64
  Tungsten.alwaysinline!
  (((v ## u64) >> 48) == 0xFFF4) ? 1 : 0

fn __rt_as_array(v) (i64) i64
  Tungsten.alwaysinline!
  v & 0xFFFF_FFFF_FFF0

fn __arr_is_array(v) (i64) i64
  Tungsten.alwaysinline!
  __rt_is_array?(v)

fn __arr_as_array(v) (i64) i64
  Tungsten.alwaysinline!
  __rt_as_array(v)

fn __arr_new_inline(ebits, cap) (i64 i64) i64
  Tungsten.alwaysinline!
  ccall_nobox("w_array_new", ebits, cap)

fn __arr_get_i64(arr, idx) (i64 i64) i64
  Tungsten.alwaysinline!
  ccall_nobox("w_array_get_i64", arr, idx)

fn __rt_is_bytes?(v) (i64) i64
  Tungsten.alwaysinline!
  if __rt_is_array?(v) == 0
    return 0
  raw_load_u8(__rt_as_array(v), 1) == 8 ? 1 : 0

fn __rt_is_stringy?(v) (i64) i64
  Tungsten.alwaysinline!
  (((v ## u64) >> 48) == 0xFFF9) ? 1 : 0

fn __rt_is_string?(v) (i64) i64
  Tungsten.alwaysinline!
  ((v ## u64) & 0xFFFF_0000_0000_0001) == 0xFFF9_0000_0000_0000 ? 1 : 0

fn __rt_is_rope?(v) (i64) i64
  Tungsten.alwaysinline!
  if __rt_is_obj?(v) == 0 || (v & 15) != 0
    return 0
  raw_load_u8(v & -16, 0) == 9 ? 1 : 0

fn __rt_is_strbuf?(v) (i64) i64
  Tungsten.alwaysinline!
  (__rt_is_obj?(v) != 0 && (v & 15) == 11) ? 1 : 0

fn __rt_is_response?(v) (i64) i64
  Tungsten.alwaysinline!
  if __rt_is_obj?(v) == 0 || (v & 15) != 0
    return 0
  raw_load_u8(v & -16, 0) == 7 ? 1 : 0

fn __rt_cstr_len(s) (i64) i64
  Tungsten.inline!
  if s == 0
    return 0
  strlen(s)

fn __rt_ascii_tolower(c) (i64) i64
  Tungsten.alwaysinline!
  (c >= 65 && c <= 90) ? (c + 32) : c

fn __rt_strncasecmp_lit(p, lit_wv, n) (i64 i64 i64) i64
  Tungsten.inline!
  if n <= 5
    i = 0
    while i < n
      ca = __rt_ascii_tolower(raw_load_u8(p, i))
      cb = __rt_ascii_tolower((lit_wv >> (4 + 8 * i)) & 255)
      if ca != cb
        return 1
      i += 1
    return 0
  lit_p = __alg_non_sso_data_ptr(lit_wv)
  i = 0
  while i < n
    ca = __rt_ascii_tolower(raw_load_u8(p, i))
    cb = __rt_ascii_tolower(raw_load_u8(lit_p, i))
    if ca != cb
      return 1
    i += 1
  0

fn __rt_pthread_create(thr_slot, attr, fn_ptr, arg) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %t = inttoptr i64 %thr_slot to ptr
      %a = inttoptr i64 %attr to ptr
      %f = inttoptr i64 %fn_ptr to ptr
      %g = inttoptr i64 %arg to ptr
      %r = call i32 @pthread_create(ptr %t, ptr %a, ptr %f, ptr %g)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn __rt_pthread_join(thr, ret_slot) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %t = inttoptr i64 %thr to ptr
      %s = inttoptr i64 %ret_slot to ptr
      %r = call i32 @pthread_join(ptr %t, ptr %s)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

on macos
  fn __rt_sysctlbyname(name, oldp, oldlenp, newp, newlen) (i64 i64 i64 i64 i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %n = inttoptr i64 %name to ptr
        %o = inttoptr i64 %oldp to ptr
        %ol = inttoptr i64 %oldlenp to ptr
        %nw = inttoptr i64 %newp to ptr
        %r = call i32 @sysctlbyname(ptr %n, ptr %o, ptr %ol, ptr %nw, i64 %newlen)
        %rx = sext i32 %r to i64
        ret i64 %rx
    IR
  fn __rt_arc4random_buf(buf, len) (i64 i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %b = inttoptr i64 %buf to ptr
        call void @arc4random_buf(ptr %b, i64 %len)
        ret i64 0
    IR
  fn __rt_getifaddrs(out_slot) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %s = inttoptr i64 %out_slot to ptr
        %r = call i32 @getifaddrs(ptr %s)
        %rx = sext i32 %r to i64
        ret i64 %rx
    IR
  fn __rt_freeifaddrs(ifa) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        %p = inttoptr i64 %ifa to ptr
        call void @freeifaddrs(ptr %p)
        ret i64 0
    IR

on !macos
  fn __rt_sysctlbyname(name, oldp, oldlenp, newp, newlen) (i64 i64 i64 i64 i64) i64
    Tungsten.alwaysinline!
    -1
  fn __rt_arc4random_buf(buf, len) (i64 i64) i64
    Tungsten.alwaysinline!
    0
  fn __rt_getifaddrs(out_slot) (i64) i64
    Tungsten.alwaysinline!
    -1
  fn __rt_freeifaddrs(ifa) (i64) i64
    Tungsten.alwaysinline!
    0

fn __cry_hex_nib(c) (i64) i64
  Tungsten.alwaysinline!
  if c >= 48 && c <= 57
    return c - 48
  if c >= 97 && c <= 102
    return c - 87
  if c >= 65 && c <= 70
    return c - 55
  -1

fn __rt_box_char(cp) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %c32 = trunc i64 %cp to i32
      %r = call i64 @w_box_char(i32 %c32)
      ret i64 %r
  IR

-> __alg_die(msg)
  Tungsten.cold!
  sc = raw_calloc(1, 288)
  __rt_str_data_into(wvalue_bits(msg) ## i64, sc, sc + 16, sc + 24)
  s = raw_load_u64(sc, 16)
  n = raw_load_u64(sc, 24)
  if n > 240
    n = 240
  raw_memcpy(sc + 32, s, n)
  raw_store_u8(sc + 32, n, 0)
  ccall_nobox("w_rt_die", (sc + 32) ## i64)
  0

-> __alg_die_as(exc_name, msg)
  Tungsten.cold!
  sc = raw_calloc(1, 544)
  __rt_str_data_into(wvalue_bits(exc_name) ## i64, sc, sc + 16, sc + 24)
  es = raw_load_u64(sc, 16)
  en = raw_load_u64(sc, 24)
  if en > 200
    en = 200
  raw_memcpy(sc + 32, es, en)
  raw_store_u8(sc + 32, en, 0)
  __rt_str_data_into(wvalue_bits(msg) ## i64, sc, sc + 16, sc + 24)
  ms = raw_load_u64(sc, 16)
  mn = raw_load_u64(sc, 24)
  if mn > 240
    mn = 240
  raw_memcpy(sc + 256, ms, mn)
  raw_store_u8(sc + 256, mn, 0)
  ccall_nobox("w_rt_die_as", (sc + 32) ## i64, (sc + 256) ## i64)
  0

fn __cry_decode_hex_u8_table(dst, hex_wv, count) (i64 i64 i64) i64
  Tungsten.inline!
  p = __alg_non_sso_data_ptr(hex_wv)
  i = 0
  while i < count
    hi = __cry_hex_nib(raw_load_u8(p, i * 2))
    lo = __cry_hex_nib(raw_load_u8(p, i * 2 + 1))
    raw_store_u8(dst, i, (hi << 4) | lo)
    i += 1
  0

fn __cry_decode_hex_u32_table(dst, hex_wv, count) (i64 i64 i64) i64
  Tungsten.inline!
  p = __alg_non_sso_data_ptr(hex_wv)
  i = 0
  while i < count
    v = 0
    k = 0
    while k < 8
      v = (v << 4) | __cry_hex_nib(raw_load_u8(p, i * 8 + k))
      k += 1
    raw_store_u32(dst, i * 4, v)
    i += 1
  0

fn __cry_decode_hex_u64_table(dst, hex_wv, count) (i64 i64 i64) i64
  Tungsten.inline!
  p = __alg_non_sso_data_ptr(hex_wv)
  i = 0
  while i < count
    v = 0
    k = 0
    while k < 16
      v = (v << 4) | __cry_hex_nib(raw_load_u8(p, i * 16 + k))
      k += 1
    raw_store_u64(dst, i * 8, v)
    i += 1
  0

# ---- Direct libm f64 wrappers (zero Core stdlib dependency) ----

fn __rt_cos_bits(xb) (u64) u64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @cos(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __rt_cos_f64(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__rt_cos_bits(raw_f64_to_bits(x)))

fn __rt_sin_bits(xb) (u64) u64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @sin(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __rt_sin_f64(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__rt_sin_bits(raw_f64_to_bits(x)))

fn __rt_tan_bits(xb) (u64) u64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @tan(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __rt_tan_f64(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__rt_tan_bits(raw_f64_to_bits(x)))

fn __rt_exp_bits(xb) (u64) u64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @exp(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __rt_exp_f64(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__rt_exp_bits(raw_f64_to_bits(x)))

fn __rt_log_bits(xb) (u64) u64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @log(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __rt_log_f64(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__rt_log_bits(raw_f64_to_bits(x)))

fn __rt_atan2_bits(yb, xb) (u64 u64) u64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %y = bitcast i64 %yb to double
      %x = bitcast i64 %xb to double
      %r = call double @atan2(double %y, double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __rt_atan2_f64(y, x) (f64 f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__rt_atan2_bits(raw_f64_to_bits(y), raw_f64_to_bits(x)))
