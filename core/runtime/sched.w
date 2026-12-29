# Idiomatic Native Tungsten Concurrency, Event Loop, Goroutines, Channels & Sockets
# Replaces runtime/runtime_sched.c, runtime/event_kqueue.c, runtime/event_epoll.c,
# runtime/event_iouring.c, and the C context-switch/unwind/sigaction shims in runtime.c.

# ---- Low-Level Atomic, Frame, Variadic fcntl, & Indirect Call Helpers ----

fn __sched_fcntl3(fd, cmd, arg) (i64, i64, i64) i64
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

fn __sched_frame_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = call ptr @llvm.frameaddress.p0(i32 0)
      %r = ptrtoint ptr %fp to i64
      ret i64 %r
  IR

fn __sched_gc_blk_enter(jb, sp_anchor) (i64, i64) i64
  ll <<~IR
    ; tungsten:noinline
    entry:
      %p = inttoptr i64 %jb to ptr
      %sp = inttoptr i64 %sp_anchor to ptr
      %rc = call i32 @_setjmp(ptr %p)
      call void @w_gc_blocking_enter_slow(ptr %p, ptr %sp)
      ret i64 0
  IR

fn __sched_atomic_xchg_i64(ptr, val) (i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %ptr to ptr
      %old = atomicrmw xchg ptr %p, i64 %val seq_cst, align 8
      ret i64 %old
  IR

fn __sched_atomic_cas_val_i32(ptr, expected, desired) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %ptr to ptr
      %exp = trunc i64 %expected to i32
      %des = trunc i64 %desired to i32
      %cx = cmpxchg ptr %p, i32 %exp, i32 %des acq_rel acquire, align 4
      %obs = extractvalue { i32, i1 } %cx, 0
      %r = sext i32 %obs to i64
      ret i64 %r
  IR

fn __sched_atomic_cas_ok_i32(ptr, expected, desired) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %ptr to ptr
      %exp = trunc i64 %expected to i32
      %des = trunc i64 %desired to i32
      %cx = cmpxchg ptr %p, i32 %exp, i32 %des acq_rel acquire, align 4
      %ok = extractvalue { i32, i1 } %cx, 1
      %r = zext i1 %ok to i64
      ret i64 %r
  IR

fn __sched_call_closure0(fn_ptr, caps_ptr) (i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f = inttoptr i64 %fn_ptr to ptr
      %c = inttoptr i64 %caps_ptr to ptr
      %r = call i64 %f(ptr %c)
      ret i64 %r
  IR

fn __sched_call_root_fn(fn_ptr, wv, ctx) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f = inttoptr i64 %fn_ptr to ptr
      %c = inttoptr i64 %ctx to ptr
      call void %f(i64 %wv, ptr %c)
      ret i64 0
  IR

fn __sched_call_range_fn(fn_ptr, lo, hi, ctx) (i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f = inttoptr i64 %fn_ptr to ptr
      %lp = inttoptr i64 %lo to ptr
      %hp = inttoptr i64 %hi to ptr
      %cp = inttoptr i64 %ctx to ptr
      call void %f(ptr %lp, ptr %hp, ptr %cp)
      ret i64 0
  IR

fn __sched_call_vdsp_setup(fn_ptr, lg, radix) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f = inttoptr i64 %fn_ptr to ptr
      %r32 = trunc i64 %radix to i32
      %p = call ptr %f(i64 %lg, i32 %r32)
      %res = ptrtoint ptr %p to i64
      ret i64 %res
  IR

fn __sched_call_vdsp_zip(fn_ptr, setup, sc_ptr, stride, lg, dir) (i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f = inttoptr i64 %fn_ptr to ptr
      %s = inttoptr i64 %setup to ptr
      %sc = inttoptr i64 %sc_ptr to ptr
      %d32 = trunc i64 %dir to i32
      call void %f(ptr %s, ptr %sc, i64 %stride, i64 %lg, i32 %d32)
      ret i64 0
  IR

fn __sched_call_vdsp_vsmul(fn_ptr, src, s1, scale_ptr, dst, s2, n) (i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f = inttoptr i64 %fn_ptr to ptr
      %srcp = inttoptr i64 %src to ptr
      %scp = inttoptr i64 %scale_ptr to ptr
      %dstp = inttoptr i64 %dst to ptr
      call void %f(ptr %srcp, i64 %s1, ptr %scp, ptr %dstp, i64 %s2, i64 %n)
      ret i64 0
  IR

on arm64
  fn __sched_cpu_relax_arm64(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        call void asm sideeffect "yield", "~{memory}"()
        ret i64 0
    IR

on x86_64
  fn __sched_cpu_relax_x86(dummy) (i64) i64
    ll <<~IR
      ; tungsten:alwaysinline
      entry:
        call void asm sideeffect "pause", "~{memory}"()
        ret i64 0
    IR

fn __sched_debug_sig_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_sched_debug_sig_handler to i64
      ret i64 %p
  IR

fn __sched_g_body_entry_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_sched_g_body_entry to i64
      ret i64 %p
  IR

fn __sched_p_thread_entry_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_sched_p_thread_entry to i64
      ret i64 %p
  IR

fn __sched_thread_entry_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_sched_thread_entry to i64
      ret i64 %p
  IR

fn __sched_thread_stopped_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_sched_thread_stopped to i64
      ret i64 %p
  IR

fn __sched_sig_trampoline_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_sched_sig_trampoline to i64
      ret i64 %p
  IR

fn __sched_interrupt_latch_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_sched_interrupt_latch to i64
      ret i64 %p
  IR

# ---- Pure-Tungsten Goroutine Context Switch (arm64 & x86_64) ----

on arm64
  fn __ctx_swap_asm(save_p, restore_p) (i64, i64) i64
    asm <<~ASM
      stp x19, x20, [x0, #0]
      stp x21, x22, [x0, #16]
      stp x23, x24, [x0, #32]
      stp x25, x26, [x0, #48]
      stp x27, x28, [x0, #64]
      stp x29, x30, [x0, #80]
      mov x9, sp
      str x9, [x0, #96]
      stp d8,  d9,  [x0, #104]
      stp d10, d11, [x0, #120]
      stp d12, d13, [x0, #136]
      stp d14, d15, [x0, #152]
      ldp x19, x20, [x1, #0]
      ldp x21, x22, [x1, #16]
      ldp x23, x24, [x1, #32]
      ldp x25, x26, [x1, #48]
      ldp x27, x28, [x1, #64]
      ldp x29, x30, [x1, #80]
      ldr x9, [x1, #96]
      mov sp, x9
      ldp d8,  d9,  [x1, #104]
      ldp d10, d11, [x1, #120]
      ldp d12, d13, [x1, #136]
      ldp d14, d15, [x1, #152]
      mov x0, #0
      ret
    ASM

  fn __sched_ctx_size(dummy) (i64) i64
    Tungsten.alwaysinline!
    168

  fn __sched_cpu_relax(dummy) (i64) i64
    __sched_cpu_relax_arm64(dummy)

  fn w_ctx_swap(save_p, restore_p) (i64, i64) i64
    Tungsten.export!("w_ctx_swap", "void(ptr,ptr)")
    Tungsten.noinline!
    __ctx_swap_asm(save_p, restore_p)

  fn w_rt_ctx_make(ctx, stack, stack_size, entry) (i64, i64, i64, i64) i64
    Tungsten.export!("w_rt_ctx_make", "void(ptr,ptr,i64,ptr)")
    sp = (stack + stack_size) & -16
    memset(ctx, 0, 168)
    ptr_store_u64(ctx, 80, 0 ## u64)        # x29 = 0
    ptr_store_u64(ctx, 88, entry ## u64)    # x30 = entry
    ptr_store_u64(ctx, 96, sp ## u64)       # sp
    0

  fn w_rt_ctx_sp(ctx) (i64) i64
    Tungsten.export!("w_rt_ctx_sp", "i64(ptr)")
    ptr_load_u64(ctx, 96) ## i64

on x86_64
  # The context is one word, the saved stack pointer; the rest is on the stack
  # it points to: the x87 and SSE control words, the six callee-saved
  # registers, then the return address. w_rt_ctx_make lays out the same frame.
  fn __ctx_swap_asm(save_p, restore_p) (i64, i64) i64
    asm <<~ASM
      pushq %rbp
      pushq %rbx
      pushq %r15
      pushq %r14
      pushq %r13
      pushq %r12
      subq $8, %rsp
      stmxcsr 4(%rsp)
      fnstcw (%rsp)
      movq %rsp, (%rdi)
      movq (%rsi), %rsp
      fldcw (%rsp)
      ldmxcsr 4(%rsp)
      addq $8, %rsp
      popq %r12
      popq %r13
      popq %r14
      popq %r15
      popq %rbx
      popq %rbp
      ret
    ASM

  fn __sched_ctx_size(dummy) (i64) i64
    Tungsten.alwaysinline!
    8

  fn __sched_cpu_relax(dummy) (i64) i64
    __sched_cpu_relax_x86(dummy)

  fn w_ctx_swap(save_p, restore_p) (i64, i64) i64
    Tungsten.export!("w_ctx_swap", "void(ptr,ptr)")
    Tungsten.noinline!
    __ctx_swap_asm(save_p, restore_p)

  fn w_rt_ctx_make(ctx, stack, stack_size, entry) (i64, i64, i64, i64) i64
    Tungsten.export!("w_rt_ctx_make", "void(ptr,ptr,i64,ptr)")
    sp = (stack + stack_size) & -16
    sp -= 16
    ptr_store_u64(sp, 0, entry ## u64)
    sp -= 48
    memset(sp, 0, 48)
    sp -= 8
    raw_store_u16(sp, 0, 0x037F)
    raw_store_u32(sp, 4, 0x1F80)
    ptr_store_u64(ctx, 0, sp ## u64)
    0

  fn w_rt_ctx_sp(ctx) (i64) i64
    Tungsten.export!("w_rt_ctx_sp", "i64(ptr)")
    ptr_load_u64(ctx, 0) ## i64

# ---- Platform Constants, Signals, & Event Loop Backend (kqueue / epoll) ----

on macos
  fn __sched_mutex_size(dummy) (i64) i64
    64
  fn __sched_sol_socket(dummy) (i64) i64
    65535
  fn __sched_so_reuseaddr(dummy) (i64) i64
    4
  fn __sched_so_reuseport(dummy) (i64) i64
    512
  fn __sched_so_sndbuf(dummy) (i64) i64
    4097
  fn __sched_so_sndtimeo(dummy) (i64) i64
    4101
  fn __sched_so_rcvtimeo(dummy) (i64) i64
    4102
  fn __sched_so_error(dummy) (i64) i64
    4103
  fn __sched_so_nosigpipe(dummy) (i64) i64
    4130
  fn __sched_tcp_fastopen(dummy) (i64) i64
    261
  fn __sched_o_nonblock(dummy) (i64) i64
    4
  fn __sched_eagain(dummy) (i64) i64
    35
  fn __sched_einprogress(dummy) (i64) i64
    36
  fn __sched_ealready(dummy) (i64) i64
    37
  fn __sched_econnreset(dummy) (i64) i64
    54
  fn __sched_clock_monotonic(dummy) (i64) i64
    6
  fn __sched_ai_addr_off(dummy) (i64) i64
    32
  fn __sched_is_apple(dummy) (i64) i64
    1
  fn __sched_map_anon_flags(dummy) (i64) i64
    4098
  fn __sched_sc_pagesize(dummy) (i64) i64
    29
  fn __sched_sc_nprocs(dummy) (i64) i64
    58
  fn __sched_sigusr1(dummy) (i64) i64
    30

  # What pthread_cleanup_push and _pop of <pthread.h> expand to: `hook` is a
  # record of routine, argument and next record, in the list at +8 of pthread_t.
  fn __sched_exit_hook_push(hook, t) (i64, i64) i64
    list = pthread_self_raw(0) + 8
    ptr_store_u64(hook, 0, __sched_thread_stopped_addr(0) ## u64)
    ptr_store_u64(hook, 8, t ## u64)
    ptr_store_u64(hook, 16, ptr_load_u64(list))
    ptr_store_u64(list, hook ## u64)
    0

  fn __sched_exit_hook_pop(hook) (i64) i64
    ptr_store_u64(pthread_self_raw(0) + 8, ptr_load_u64(hook, 16))
    0

  fn __sched_cond_timedwait_rel(cond, mutex, wait_ns) (i64, i64, i64) i64
    ts = stack_alloc(16)
    ptr_store_u64(ts, 0, (wait_ns / 1_000_000_000) ## u64)
    ptr_store_u64(ts, 8, (wait_ns % 1_000_000_000) ## u64)
    ccall_nobox("pthread_cond_timedwait_relative_np", cond, mutex, ts)
    0

  fn __sched_tb_ensure_plat(tls) (i64) i64
    denom = raw_load_u32(tls, 124) ## i64
    if denom != 0
      return denom
    ccall_nobox("mach_timebase_info", tls + 120)
    raw_load_u32(tls, 124) ## i64

  fn __sched_deadline_ticks_after_ms_plat(now, ms, tls) (i64, i64, i64) i64
    denom = __sched_tb_ensure_plat(tls)
    numer = raw_load_u32(tls, 120) ## i64
    tpm = ((1_000_000 * denom) ## u64) / (numer ## u64)
    now + ms * (tpm ## i64)

  fn __sched_ticks_delta_to_ns_plat(delta, tls) (i64, i64) i64
    denom = __sched_tb_ensure_plat(tls) ## u64
    numer = raw_load_u32(tls, 120) ## u64
    du = delta ## u64
    (((du / denom) * numer) + (((du % denom) * numer) / denom)) ## i64

  fn __sched_sockaddr_init_in4(addr) (i64) i64
    raw_store_u8(addr, 0, 16)
    raw_store_u8(addr, 1, 2)
    0

  fn __sched_timeval_store(tv, ms) (i64, i64) i64
    ptr_store_u64(tv, 0, (ms / 1000) ## u64)
    raw_store_u32(tv, 8, ((ms % 1000) * 1000) ## u32)
    0

  fn __sched_install_sig_plat(sig, handler, restart) (i64, i64, i64) i64
    # Darwin struct sigaction (16 bytes): +0 __sigaction_u (ptr), +8 sa_mask (u32), +12 sa_flags (i32); SA_RESTART = 2
    sa = stack_alloc(32)
    memset(sa, 0, 32)
    ptr_store_u64(sa, 0, handler ## u64)
    raw_store_u32(sa, 12, (restart != 0 ? 2 : 0) ## u32)
    r = ccall_nobox("sigaction", sig, sa, 0 ## i64)
    ((r << 32) >> 32)

  fn __sched_set_affinity_plat(core_id) (i64) i64
    pol = stack_alloc(16)
    raw_store_u32(pol, 0, (core_id + 1) ## u32)
    mth = ccall_nobox("pthread_mach_thread_np", pthread_self_raw(0))
    ccall_nobox("thread_policy_set", mth, 4 ## i64, pol, 1 ## i64)
    0

  # ---- kqueue WEventLoop: +0 kq(i32), +8 deadlines(96B) ----
  # Darwin struct kevent (32 bytes, #pragma pack(4)):
  #   +0 ident(u64), +8 filter(i16), +10 flags(u16), +12 fflags(u32), +16 data(i64), +24 udata(u64)
  fn __kev_set(kev, ident, filter, flags, fflags, data, udata) (i64, i64, i64, i64, i64, i64, i64) i64
    Tungsten.alwaysinline!
    raw_store_u64(kev, 0, ident ## u64)
    raw_store_u16(kev, 8, (filter & 0xFFFF) ## u16)
    raw_store_u16(kev, 10, (flags & 0xFFFF) ## u16)
    raw_store_u32(kev, 12, (fflags & 0xFFFF_FFFF) ## u32)
    raw_store_u64(kev, 16, data ## u64)
    raw_store_u64(kev, 24, udata ## u64)
    0

  fn w_event_deadline_queue(el) (i64) i64
    Tungsten.export!("w_event_deadline_queue", "ptr(ptr)")
    el + 8

  fn w_event_init() i64
    Tungsten.export!("w_event_init", "ptr")
    kq = ((ccall_nobox("kqueue") << 32) >> 32)
    if kq < 0
      return 0
    el = calloc(1, 112) ## i64
    if el == 0
      close(kq ## i32)
      return 0
    raw_store_u32(el, 0, kq ## u32)
    if w_event_deadline_queue_init(el + 8) != 0
      close(kq ## i32)
      free(el)
      return 0
    wake = stack_alloc(32)
    # EVFILT_USER = -10 (0xFFF6), EV_ADD | EV_CLEAR = 0x0001 | 0x0020 = 0x0021
    __kev_set(wake, 0, -10, 0x21, 0, 0, 0)
    rc = ((ccall_nobox("kevent", kq, wake, 1 ## i64, 0 ## i64, 0 ## i64, 0 ## i64) << 32) >> 32)
    if rc < 0
      w_event_destroy(el)
      return 0
    el

  fn w_event_destroy(el) (i64) i64
    Tungsten.export!("w_event_destroy", "void(ptr)")
    if el == 0
      return 0
    close(raw_load_i32(el, 0) ## i32)
    w_event_deadline_queue_destroy(el + 8)
    free(el)
    0

  fn w_event_wake(el) (i64) i64
    Tungsten.export!("w_event_wake", "i32(ptr)")
    wake = stack_alloc(32)
    # EVFILT_USER = -10, NOTE_TRIGGER = 0x01000000
    __kev_set(wake, 0, -10, 0, 0x0100_0000, 0, 0)
    kq = raw_load_i32(el, 0) ## i64
    while true
      rc = ((ccall_nobox("kevent", kq, wake, 1 ## i64, 0 ## i64, 0 ## i64, 0 ## i64) << 32) >> 32)
      if rc >= 0 || __sched_errno_get() != 4
        return rc
    0

  fn w_event_register(el, fd, events, g) (i64, i64, i64, i64) i64
    Tungsten.export!("w_event_register", "void(ptr,i32,i32,ptr)")
    changes = stack_alloc(64)
    nch = 0 ## i64
    # EVFILT_READ = -1, EVFILT_WRITE = -2, EV_ADD | EV_ONESHOT = 0x0001 | 0x0010 = 0x11
    if (events & 1) != 0
      __kev_set(changes + (nch << 5), fd, -1, 0x11, 0, 0, g)
      nch += 1
    if (events & 2) != 0
      __kev_set(changes + (nch << 5), fd, -2, 0x11, 0, 0, g)
      nch += 1
    ccall_nobox("kevent", raw_load_i32(el, 0) ## i64, changes, nch, 0 ## i64, 0 ## i64, 0 ## i64)
    0

  fn w_event_unregister(el, fd) (i64, i64) i64
    Tungsten.export!("w_event_unregister", "void(ptr,i32)")
    changes = stack_alloc(64)
    # EV_DELETE = 0x0002
    __kev_set(changes, fd, -1, 2, 0, 0, 0)
    __kev_set(changes + 32, fd, -2, 2, 0, 0, 0)
    ccall_nobox("kevent", raw_load_i32(el, 0) ## i64, changes, 2 ## i64, 0 ## i64, 0 ## i64, 0 ## i64)
    0

  fn w_event_poll(el, timeout_ms_in, out_arr, max_out_in) (i64, i64, i64, i64) i64
    Tungsten.export!("w_event_poll", "i32(ptr,i32,ptr,i32)")
    max_out = ((max_out_in << 32) >> 32)
    if max_out <= 0
      return 0
    req_timeout = ((timeout_ms_in << 32) >> 32)
    evs = stack_alloc(2048) # 64 * 32B
    dl_slot = stack_alloc(16)
    ts = stack_alloc(16)
    nev = max_out < 64 ? max_out : 64
    tms = w_event_deadline_prepare_poll(el, req_timeout, dl_slot)
    tsp = 0 ## i64
    if tms >= 0
      ptr_store_u64(ts, 0, (tms / 1000) ## u64)
      ptr_store_u64(ts, 8, ((tms % 1000) * 1_000_000) ## u64)
      tsp = ts
    dl = ptr_load_u64(dl_slot) ## i64
    if dl > 0
      now = ccall_nobox("__w_clock_ticks_raw") ## i64
      ns = dl <= now ? 0 : __sched_ticks_delta_to_ns_plat(dl - now, __sched_tls_get(0))
      if tsp == 0 || (ns ## u64) < ((tms ## u64) * 1_000_000)
        ptr_store_u64(ts, 0, (ns / 1_000_000_000) ## u64)
        ptr_store_u64(ts, 8, (ns % 1_000_000_000) ## u64)
        tsp = ts
    gc_blk = req_timeout != 0 ? __rt_gc_blocking_enter() : 0
    n = ((ccall_nobox("kevent", raw_load_i32(el, 0) ## i64, 0 ## i64, 0 ## i64, evs, nev, tsp) << 32) >> 32)
    perr = __sched_errno_get()
    __rt_gc_blocking_leave(gc_blk)
    w_event_deadline_finish_poll(el, req_timeout)
    if n < 0
      __sched_errno_set(perr)
      return perr == 4 ? 0 : -1
    count = 0 ## i64
    i = 0 ## i64
    while i < n && count < max_out
      g = raw_load_u64(evs + (i << 5), 24) ## i64
      if g != 0
        dup = 0
        j = 0
        while j < count
          if (ptr_load_u64(out_arr, j << 3) ## i64) == g
            dup = 1
            break
          j += 1
        if dup == 0
          ptr_store_u64(out_arr, count << 3, g ## u64)
          count += 1
      i += 1
    count

on linux
  fn __sched_mutex_size(dummy) (i64) i64
    40
  fn __sched_sol_socket(dummy) (i64) i64
    1
  fn __sched_so_reuseaddr(dummy) (i64) i64
    2
  fn __sched_so_reuseport(dummy) (i64) i64
    15
  fn __sched_so_sndbuf(dummy) (i64) i64
    7
  fn __sched_so_sndtimeo(dummy) (i64) i64
    21
  fn __sched_so_rcvtimeo(dummy) (i64) i64
    20
  fn __sched_so_error(dummy) (i64) i64
    4
  fn __sched_so_nosigpipe(dummy) (i64) i64
    0
  fn __sched_tcp_fastopen(dummy) (i64) i64
    23
  fn __sched_o_nonblock(dummy) (i64) i64
    2048
  fn __sched_eagain(dummy) (i64) i64
    11
  fn __sched_einprogress(dummy) (i64) i64
    115
  fn __sched_ealready(dummy) (i64) i64
    114
  fn __sched_econnreset(dummy) (i64) i64
    104
  fn __sched_clock_monotonic(dummy) (i64) i64
    1
  fn __sched_ai_addr_off(dummy) (i64) i64
    24
  fn __sched_is_apple(dummy) (i64) i64
    0
  fn __sched_map_anon_flags(dummy) (i64) i64
    34
  fn __sched_sc_pagesize(dummy) (i64) i64
    30
  fn __sched_sc_nprocs(dummy) (i64) i64
    84
  fn __sched_sigusr1(dummy) (i64) i64
    10

  # glibc's pthread_cleanup_push needs a setjmp frame, so the hook is the
  # destructor of a thread-specific key, which also runs when a thread is
  # cancelled. State +1352 holds the key + 1.
  fn __sched_exit_hook_key(dummy) (i64) i64
    st = __sched_state_get(0)
    key = raw_atomic_load_u64(st + 1352) ## i64
    if key == 0
      made = stack_alloc(8) ## i64
      raw_store_u64(made, 0, 0)
      pthread_mutex_lock(st + 1280)
      key = raw_load_u64(st, 1352) ## i64
      if key == 0 && ((ccall_nobox("pthread_key_create", made, __sched_thread_stopped_addr(0)) ## i64) << 32) == 0
        key = (raw_load_u32(made, 0) ## i64) + 1
        raw_atomic_store_u64(st + 1352, key ## u64)
      pthread_mutex_unlock(st + 1280)
    key - 1

  fn __sched_exit_hook_push(hook, t) (i64, i64) i64
    key = __sched_exit_hook_key(0)
    if key >= 0
      ccall_nobox("pthread_setspecific", key, t)
    0

  fn __sched_exit_hook_pop(hook) (i64) i64
    __sched_exit_hook_push(hook, 0)

  fn __sched_cond_timedwait_rel(cond, mutex, wait_ns) (i64, i64, i64) i64
    ts = stack_alloc(32)
    ccall_nobox("clock_gettime", 0 ## i64, ts + 16)
    sec = (ptr_load_u64(ts, 16) ## i64) + (wait_ns / 1_000_000_000)
    nsec = (ptr_load_u64(ts, 24) ## i64) + (wait_ns % 1_000_000_000)
    if nsec >= 1_000_000_000
      sec += 1
      nsec -= 1_000_000_000
    ptr_store_u64(ts, 0, sec ## u64)
    ptr_store_u64(ts, 8, nsec ## u64)
    pthread_cond_timedwait(cond, mutex, ts)
    0

  fn __sched_deadline_ticks_after_ms_plat(now, ms, tls) (i64, i64, i64) i64
    now + ms * 1_000_000

  fn __sched_ticks_delta_to_ns_plat(delta, tls) (i64, i64) i64
    delta

  fn __sched_sockaddr_init_in4(addr) (i64) i64
    raw_store_u16(addr, 0, 2)
    0

  fn __sched_timeval_store(tv, ms) (i64, i64) i64
    ptr_store_u64(tv, 0, (ms / 1000) ## u64)
    ptr_store_u64(tv, 8, ((ms % 1000) * 1000) ## u64)
    0

  fn __sched_install_sig_plat(sig, handler, restart) (i64, i64, i64) i64
    # Linux struct sigaction (152 bytes): +0 sa_handler (ptr), +8 sa_flags (u64), SA_RESTART = 0x10000000
    sa = stack_alloc(160)
    memset(sa, 0, 160)
    ptr_store_u64(sa, 0, handler ## u64)
    ptr_store_u64(sa, 8, (restart != 0 ? 0x1000_0000 : 0) ## u64)
    r = ccall_nobox("sigaction", sig, sa, 0 ## i64)
    ((r << 32) >> 32)

  fn __sched_set_affinity_plat(core_id) (i64) i64
    if core_id >= 0 && core_id < 1024
      cs = stack_alloc(128)
      memset(cs, 0, 128)
      woff = (core_id >> 6) << 3
      ptr_store_u64(cs, woff, (1 ## u64) << ((core_id & 63) ## u64))
      ccall_nobox("pthread_setaffinity_np", pthread_self_raw(0), 128 ## i64, cs)
    0

  # ---- epoll WEventLoop: +0 epfd(i32), +4 wake_fd(i32), +8 deadlines(80B) ----
  # struct epoll_event: 12B packed on x86_64, 16B on arm64 -> check arch!
  fn __epoll_ev_stride() i64
    on x86_64
      return 12
    16

  fn __epoll_ev_data_off() i64
    on x86_64
      return 4
    8

  fn w_event_deadline_queue(el) (i64) i64
    Tungsten.export!("w_event_deadline_queue", "ptr(ptr)")
    el + 8

  fn w_event_init() i64
    Tungsten.export!("w_event_init", "ptr")
    # EPOLL_CLOEXEC = 0x80000
    epfd = ((ccall_nobox("epoll_create1", 0x80000 ## i64) << 32) >> 32)
    if epfd < 0
      return 0
    el = calloc(1, 96) ## i64
    if el == 0
      close(epfd ## i32)
      return 0
    raw_store_u32(el, 0, epfd ## u32)
    raw_store_u32(el, 4, 0xFFFF_FFFF)
    if w_event_deadline_queue_init(el + 8) != 0
      close(epfd ## i32)
      free(el)
      return 0
    # EFD_NONBLOCK(0x800) | EFD_CLOEXEC(0x80000) = 0x80800
    wfd = ((ccall_nobox("eventfd", 0 ## i64, 0x80800 ## i64) << 32) >> 32)
    raw_store_u32(el, 4, wfd ## u32)
    ev = stack_alloc(16)
    raw_store_u32(ev, 0, 1) # EPOLLIN
    raw_store_u64(ev, __epoll_ev_data_off(), el ## u64)
    if wfd < 0 || ((ccall_nobox("epoll_ctl", epfd, 1 ## i64, wfd, ev) << 32) >> 32) < 0
      w_event_destroy(el)
      return 0
    el

  fn w_event_destroy(el) (i64) i64
    Tungsten.export!("w_event_destroy", "void(ptr)")
    if el == 0
      return 0
    wfd = raw_load_i32(el, 4)
    if wfd >= 0
      close(wfd)
    close(raw_load_i32(el, 0))
    w_event_deadline_queue_destroy(el + 8)
    free(el)
    0

  fn w_event_wake(el) (i64) i64
    Tungsten.export!("w_event_wake", "i32(ptr)")
    one = stack_alloc(8)
    ptr_store_u64(one, 0, 1 ## u64)
    wfd = raw_load_i32(el, 4)
    while true
      r = write(wfd, one, 8)
      if r == 8
        return 0
      err = __sched_errno_get()
      if r < 0 && err == 4
        next
      return (r < 0 && err == 11) ? 0 : -1
    0

  fn w_event_register(el, fd, events, g) (i64, i64, i64, i64) i64
    Tungsten.export!("w_event_register", "void(ptr,i32,i32,ptr)")
    ev = stack_alloc(16)
    # EPOLLONESHOT = 0x40000000, EPOLLIN = 1, EPOLLOUT = 4
    mask = 0x4000_0000
    if (events & 1) != 0
      mask |= 1
    if (events & 2) != 0
      mask |= 4
    raw_store_u32(ev, 0, mask ## u32)
    raw_store_u64(ev, __epoll_ev_data_off(), g ## u64)
    epfd = raw_load_i32(el, 0) ## i64
    if ((ccall_nobox("epoll_ctl", epfd, 3 ## i64, fd, ev) << 32) >> 32) < 0
      ccall_nobox("epoll_ctl", epfd, 1 ## i64, fd, ev)
    0

  fn w_event_unregister(el, fd) (i64, i64) i64
    Tungsten.export!("w_event_unregister", "void(ptr,i32)")
    ccall_nobox("epoll_ctl", raw_load_i32(el, 0) ## i64, 2 ## i64, fd, 0 ## i64)
    0

  fn w_event_poll(el, timeout_ms_in, out_arr, max_out_in) (i64, i64, i64, i64) i64
    Tungsten.export!("w_event_poll", "i32(ptr,i32,ptr,i32)")
    max_out = ((max_out_in << 32) >> 32)
    if max_out <= 0
      return 0
    req_timeout = ((timeout_ms_in << 32) >> 32)
    evs = stack_alloc(1024)
    tmp = stack_alloc(8)
    nev = max_out < 64 ? max_out : 64
    tms = w_event_deadline_prepare_poll(el, req_timeout, 0)
    gc_blk = req_timeout != 0 ? __rt_gc_blocking_enter() : 0
    n = ((ccall_nobox("epoll_wait", raw_load_i32(el, 0) ## i64, evs, nev, tms) << 32) >> 32)
    perr = __sched_errno_get()
    __rt_gc_blocking_leave(gc_blk)
    w_event_deadline_finish_poll(el, req_timeout)
    if n < 0
      __sched_errno_set(perr)
      return perr == 4 ? 0 : -1
    stride = __epoll_ev_stride()
    doff = __epoll_ev_data_off()
    wfd = raw_load_i32(el, 4)
    count = 0 ## i64
    i = 0 ## i64
    while i < n && count < max_out
      g = raw_load_u64(evs + i * stride, doff) ## i64
      if g == el
        while read(wfd, tmp, 8) < 0 && __sched_errno_get() == 4
          count = count
      elsif g != 0
        dup = 0
        j = 0
        while j < count
          if (ptr_load_u64(out_arr, j << 3) ## i64) == g
            dup = 1
            break
          j += 1
        if dup == 0
          ptr_store_u64(out_arr, count << 3, g ## u64)
          count += 1
      i += 1
    count

# Completion API stubs (io_uring optional interface)
fn w_event_submit_recv(el, fd, buf, len, g) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_event_submit_recv", "i32(ptr,i32,ptr,i64,ptr)")
  -1
fn w_event_submit_send(el, fd, buf, len, g) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_event_submit_send", "i32(ptr,i32,ptr,i64,ptr)")
  -1
fn w_event_submit_accept(el, fd, addr, addrlen, g) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_event_submit_accept", "i32(ptr,i32,ptr,ptr,ptr)")
  -1
fn w_event_submit_recv_multishot(el, fd, g) (i64, i64, i64) i64
  Tungsten.export!("w_event_submit_recv_multishot", "i32(ptr,i32,ptr)")
  -1
fn w_event_submit_send_zc(el, fd, buf, len, g) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_event_submit_send_zc", "i32(ptr,i32,ptr,i64,ptr)")
  -1
fn w_event_return_buf(el, buf_id) (i64, i64) i64
  Tungsten.export!("w_event_return_buf", "void(ptr,i32)")
  0
fn w_event_send_buf_alloc(el) (i64) i64
  Tungsten.export!("w_event_send_buf_alloc", "i32(ptr)")
  -1
fn w_event_send_buf_free(el, buf_id) (i64, i64) i64
  Tungsten.export!("w_event_send_buf_free", "void(ptr,i32)")
  0
fn w_event_send_buf_ptr(el, buf_id) (i64, i64) i64
  Tungsten.export!("w_event_send_buf_ptr", "ptr(ptr,i32)")
  0
fn w_event_submit_send_fixed(el, fd, buf_id, len, g) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_event_submit_send_fixed", "i32(ptr,i32,i32,i64,ptr)")
  -1
fn w_event_submit_accept_multishot(el, fd, addr, addrlen, g) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_event_submit_accept_multishot", "i32(ptr,i32,ptr,ptr,ptr)")
  -1
fn w_event_submit_recv_timeout(el, fd, buf, len, g, tms) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_event_submit_recv_timeout", "i32(ptr,i32,ptr,i64,ptr,i32)")
  -1
fn w_event_submit_send_and_close(el, fd, buf, len, g) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_event_submit_send_and_close", "i32(ptr,i32,ptr,i64,ptr)")
  -1

# ---- Pure-Tungsten Runtime TLS, Unwind Swap, & Signal Helpers ----
# `@__w_rt_sched_tls` layout (2576 bytes):
#   +0   : held_mutex_head (u64)
#   +8   : fft_re_buf (u64)
#   +16  : fft_im_buf (u64)
#   +24  : fft_cap (u64)
#   +32  : coop_event_loop (u64)
#   +40  : ctx_locals (u64)
#   +48  : g_pool_local_arr (u64)
#   +56  : g_pool_local_cnt (u64)
#   +64  : local_runq_head (u64)
#   +72  : local_runq_tail (u64)
#   +80  : coop_live_goroutines (u64)
#   +88  : scheduler_persistent (u64)
#   +96  : chan_pair_reuse_wv (u64)
#   +104 : as_str_ring_idx (u64)
#   +112 : as_str_ring[8] (8 * 8B = 64B, +112..+175)
#   +120 : timebase { numer(u32), denom(u32) } -- moved to +176!
#   +184 : g_current (u64)
#   +192 : p_current (u64)
#   +200 : g_scheduler_ctx (168B, +200..+367)
#   +368 : cooperative test seed, logical tick and event count
#   +392 : last eight test wake events (8 * 8B)
#   +512 : inline string ring (256 slots)
#   +2560: cooperative socket waits in flight
#   +2568: cooperative dispatch count during socket waits

fn __sched_errno_get() i64
  Tungsten.alwaysinline!
  __rt_errno_val()

fn __sched_errno_set(e) (i64) i64
  Tungsten.alwaysinline!
  ptr_store_u32(__ll_errno_ptr(0), (e & 0xFFFF_FFFF) ## u32)
  0

fn __sched_sext32(v) (i64) i64
  Tungsten.alwaysinline!
  ((v << 32) >> 32)

fn __sched_bswap16(v) (i64) i64
  Tungsten.alwaysinline!
  (((v & 0xFF) << 8) | ((v >> 8) & 0xFF))

fn __sched_state_get(dummy) (i64) i64
  slot = __ll_sched_state_slot()
  p = raw_atomic_load_u64(slot) ## i64
  if p != 0
    return p
  nb = calloc(1, 1360) ## i64
  if nb == 0
    return 0
  pthread_mutex_init(nb + 0, 0)
  pthread_mutex_init(nb + 536, 0)
  pthread_mutex_init(nb + 616, 0)
  pthread_mutex_init(nb + 752, 0)
  pthread_mutex_init(nb + 816, 0)
  pthread_mutex_init(nb + 896, 0)
  pthread_mutex_init(nb + 976, 0)
  pthread_mutex_init(nb + 1080, 0)
  pthread_mutex_init(nb + 1192, 0)
  pthread_mutex_init(nb + 1280, 0)
  if raw_atomic_cas_u64(slot, 0 ## u64, nb ## u64) != 0
    return nb
  pthread_mutex_destroy(nb + 1280)
  pthread_mutex_destroy(nb + 1192)
  pthread_mutex_destroy(nb + 1080)
  pthread_mutex_destroy(nb + 976)
  pthread_mutex_destroy(nb + 896)
  pthread_mutex_destroy(nb + 816)
  pthread_mutex_destroy(nb + 752)
  pthread_mutex_destroy(nb + 616)
  pthread_mutex_destroy(nb + 536)
  pthread_mutex_destroy(nb + 0)
  free(nb)
  raw_atomic_load_u64(slot) ## i64

fn __sched_tls_get(dummy) (i64) i64
  Tungsten.noinline!
  slot = __ll_sched_tls_slot()
  t = ptr_load_u64(slot) ## i64
  if t != 0
    return t
  t = calloc(1, 2576) ## i64
  ptr_store_u64(slot, t ## u64)
  t

# Thread-local 256-slot inline NUL-terminated C string ring (replaces runtime.c `as_str`)
fn w_rt_as_str(wv_in) (i64) i64
  Tungsten.export!("w_rt_as_str", "ptr(i64)")
  wv = __wv_is_rope?(wv_in) ? w_rope_flatten(wv_in) : wv_in
  if !__wv_is_stringy?(wv)
    wv = w_to_s(wv)
    if __wv_is_rope?(wv)
      wv = w_rope_flatten(wv)
  mode = ((wv ## u64) >> 1) & 7
  if mode == 7
    return (wv & 0x0000_FFFF_FFFF_FFF0) + 16
  if mode == 6
    idx = (((wv ## u64) >> 4) & 0xFFFFFF) ## i64
    base = WStringSlabView.at(ccall_nobox("__rt_string_slab_addr"))$base ## i64
    return base + (idx << 5) + 2
  # SSO (mode 0..5): copy into 256-slot inline TLS ring (8B per slot at tls + 512)
  tls = __sched_tls_get(0)
  ridx = (ptr_load_u64(tls, 104) ## i64) & 255
  ptr_store_u64(tls, 104, ((ridx + 1) & 255) ## u64)
  slot_p = tls + 512 + (ridx << 3)
  ptr_store_u64(slot_p, 0, ((wv ## u64) >> 4))
  raw_store_u8(slot_p, mode ## i64, 0)
  slot_p

fn w_rt_get_g_current() i64
  Tungsten.export!("w_rt_get_g_current", "ptr")
  ptr_load_u64(__sched_tls_get(0), 184) ## i64

fn w_rt_set_g_current(g) (i64) i64
  Tungsten.export!("w_rt_set_g_current", "void(ptr)")
  ptr_store_u64(__sched_tls_get(0), 184, g ## u64)
  0

fn w_rt_get_p_current() i64
  Tungsten.export!("w_rt_get_p_current", "ptr")
  ptr_load_u64(__sched_tls_get(0), 192) ## i64

fn w_rt_set_p_current(p) (i64) i64
  Tungsten.export!("w_rt_set_p_current", "void(ptr)")
  ptr_store_u64(__sched_tls_get(0), 192, p ## u64)
  0

fn w_rt_scheduler_ctx_ptr() i64
  Tungsten.export!("w_rt_scheduler_ctx_ptr", "ptr")
  __sched_tls_get(0) + 200

fn w_rt_get_slab_needs_lock() i64
  Tungsten.export!("w_rt_get_slab_needs_lock", "i32")
  WRtCoreState.at(__rt_state())$slab_needs_lock ## i64

fn w_rt_enable_slab_lock() i64
  Tungsten.export!("w_rt_enable_slab_lock", "void")
  if WStringSlabView.at(ccall_nobox("__rt_string_slab_addr"))$base == 0
    w_slab_init()
  WRtCoreState.at(__rt_state())$slab_needs_lock = 1
  0

fn w_rt_clear_exception_stack() i64
  Tungsten.export!("w_rt_clear_exception_stack", "void")
  ccall_nobox("__rt_exc_stack_set", 0 ## i64)
  0

fn w_rt_release_thread_tls() i64
  Tungsten.export!("w_rt_release_thread_tls", "void")
  ccall_nobox("w_rt_bigint_release_thread_tls")
  ctls_slot = ccall_nobox("__rt_tls_slot_addr")
  ctls_p = ptr_load_u64(ctls_slot) ## i64
  if ctls_p != 0
    ct = WRtCoreTls.at(ctls_p)
    if ct$cleanup_buf_ptr != 0
      free(ct$cleanup_buf_ptr ## i64)
    free(ctls_p)
    ptr_store_u64(ctls_slot, 0 ## u64)
  0

# Each 48-byte unwind slot holds the exception and block-return stacks,
# cleanup buffer and depth, context locals (managed by __sched_unwind_enter
# and __sched_unwind_leave), and the capacity of that same cleanup buffer.
fn w_rt_unwind_swap_in(slot_ptr, save_ptr) (i64, i64) i64
  Tungsten.export!("w_rt_unwind_swap_in", "void(ptr,ptr)")
  ct = WRtCoreTls.at(__rt_tls())
  ptr_store_u64(save_ptr, 0, ccall_nobox("__rt_exc_stack_get") ## u64)
  ptr_store_u64(save_ptr, 8, ct$block_return_stack)
  ptr_store_u64(save_ptr, 16, ct$cleanup_buf_ptr)
  ptr_store_u64(save_ptr, 24, ct$cleanup_top ## u64)
  ptr_store_u64(save_ptr, 40, ct$cleanup_cap ## u64)
  ccall_nobox("__rt_exc_stack_set", ptr_load_u64(slot_ptr, 0) ## i64)
  ct$block_return_stack = ptr_load_u64(slot_ptr, 8)
  ct$cleanup_buf_ptr = ptr_load_u64(slot_ptr, 16)
  ct$cleanup_top = ptr_load_u64(slot_ptr, 24) ## i64
  ct$cleanup_cap = ptr_load_u64(slot_ptr, 40) ## i64
  0

fn w_rt_unwind_swap_out(slot_ptr, save_ptr) (i64, i64) i64
  Tungsten.export!("w_rt_unwind_swap_out", "void(ptr,ptr)")
  ct = WRtCoreTls.at(__rt_tls())
  ptr_store_u64(slot_ptr, 0, ccall_nobox("__rt_exc_stack_get") ## u64)
  ptr_store_u64(slot_ptr, 8, ct$block_return_stack)
  ptr_store_u64(slot_ptr, 16, ct$cleanup_buf_ptr)
  ptr_store_u64(slot_ptr, 24, ct$cleanup_top ## u64)
  ptr_store_u64(slot_ptr, 40, ct$cleanup_cap ## u64)
  ccall_nobox("__rt_exc_stack_set", ptr_load_u64(save_ptr, 0) ## i64)
  ct$block_return_stack = ptr_load_u64(save_ptr, 8)
  ct$cleanup_buf_ptr = ptr_load_u64(save_ptr, 16)
  ct$cleanup_top = ptr_load_u64(save_ptr, 24) ## i64
  ct$cleanup_cap = ptr_load_u64(save_ptr, 40) ## i64
  0

fn w_rt_install_sig_handler(sig, handler, restart) (i64, i64, i64) i64
  Tungsten.export!("w_rt_install_sig_handler", "i32(i32,ptr,i32)")
  __sched_install_sig_plat(__sched_sext32(sig), handler, __sched_sext32(restart))

fn w_rt_sigusr1_num() i64
  Tungsten.export!("w_rt_sigusr1_num", "i32")
  __sched_sigusr1(0)

fn w_rt_ignore_sigpipe() i64
  Tungsten.export!("w_rt_ignore_sigpipe", "void")
  ccall_nobox("signal", 13 ## i64, 1 ## i64)
  0

fn w_rt_set_thread_affinity(core_id) (i64) i64
  Tungsten.export!("w_rt_set_thread_affinity", "void(i32)")
  __sched_set_affinity_plat(__sched_sext32(core_id))

# ---- Monotonic Ticks / Deadlines ----

fn __sched_deadline_ticks_after_ms_impl(ms) (i64) i64
  now = ccall_nobox("__w_clock_ticks_raw") ## i64
  tls = __sched_tls_get(0)
  # Pass tls + 56 offset so timebase lives at tls + 176 (176 - 120 = 56)
  __sched_deadline_ticks_after_ms_plat(now, ms, tls + 56)

fn __sched_deadline_timeout_ms(deadline_ticks, default_ms) (i64, i64) i64
  if deadline_ticks <= 0
    return default_ms
  now = ccall_nobox("__w_clock_ticks_raw") ## i64
  if now >= deadline_ticks
    return 0
  ns = __sched_ticks_delta_to_ns_plat(deadline_ticks - now, __sched_tls_get(0) + 56)
  ms = ((ns + 999_999) ## u64) / 1_000_000
  ms > 0x7FFF_FFFF ? 0x7FFF_FFFF : (ms ## i64)

fn __sched_deadline_expired?(deadline_ticks) (i64) i64
  if deadline_ticks <= 0
    return 0
  (ccall_nobox("__w_clock_ticks_raw") ## i64) >= deadline_ticks ? 1 : 0

fn w_rt_deadline_ticks_after_ms(ms) (i64) i64
  Tungsten.export!("w_rt_deadline_ticks_after_ms")
  __sched_deadline_ticks_after_ms_impl(ms)

fn w_socket_read_deadline_ticks(s) (i64) i64
  Tungsten.export!("w_socket_read_deadline_ticks", "i64(ptr)")
  ms = raw_load_u64(s, 32) ## i64
  ms <= 0 ? 0 : __sched_deadline_ticks_after_ms_impl(ms)

# ---- Event Deadline Queue (WEventDeadlineQueue) ----

fn w_event_deadline_queue_init(q) (i64) i64
  Tungsten.export!("w_event_deadline_queue_init", "i32(ptr)")
  msz = __sched_mutex_size(0)
  memset(q, 0, msz + 32)
  pthread_mutex_init(q, 0)

fn w_event_deadline_queue_destroy(q) (i64) i64
  Tungsten.export!("w_event_deadline_queue_destroy", "void(ptr)")
  msz = __sched_mutex_size(0)
  csz = __sched_ctx_size(0)
  cnt = raw_load_u64(q, msz + 8) ## i64
  heap = raw_load_u64(q, msz + 0) ## i64
  i = 0
  while i < cnt
    g = raw_load_u64(heap, i << 3) ## i64
    raw_store_u32(g, csz + 52, 0)
    raw_store_u64(g, csz + 72, 0)
    raw_store_u64(g, csz + 64, 0)
    raw_store_u8(g, csz + 87, 0)
    i += 1
  if heap != 0
    free(heap)
  pthread_mutex_destroy(q)
  0

fn __sched_deadline_up(q, idx_in) (i64, i64) i64
  msz = __sched_mutex_size(0)
  csz = __sched_ctx_size(0)
  heap = raw_load_u64(q, msz + 0) ## i64
  i = idx_in
  g = raw_load_u64(heap, i << 3) ## i64
  gticks = raw_load_u64(g, csz + 56) ## i64
  while i > 0
    parent = (i - 1) >> 1
    pg = raw_load_u64(heap, parent << 3) ## i64
    if (raw_load_u64(pg, csz + 56) ## i64) <= gticks
      break
    raw_store_u64(heap, i << 3, pg ## u64)
    raw_store_u64(pg, csz + 72, i ## u64)
    i = parent
  raw_store_u64(heap, i << 3, g ## u64)
  raw_store_u64(g, csz + 72, i ## u64)
  0

fn __sched_deadline_down(q, idx_in) (i64, i64) i64
  msz = __sched_mutex_size(0)
  csz = __sched_ctx_size(0)
  heap = raw_load_u64(q, msz + 0) ## i64
  cnt = raw_load_u64(q, msz + 8) ## i64
  half = cnt >> 1
  i = idx_in
  g = raw_load_u64(heap, i << 3) ## i64
  gticks = raw_load_u64(g, csz + 56) ## i64
  while i < half
    child = (i << 1) + 1
    cg = raw_load_u64(heap, child << 3) ## i64
    cticks = raw_load_u64(cg, csz + 56) ## i64
    if child + 1 < cnt
      rg = raw_load_u64(heap, (child + 1) << 3) ## i64
      rticks = raw_load_u64(rg, csz + 56) ## i64
      if rticks < cticks
        child += 1
        cg = rg
        cticks = rticks
    if gticks <= cticks
      break
    raw_store_u64(heap, i << 3, cg ## u64)
    raw_store_u64(cg, csz + 72, i ## u64)
    i = child
  raw_store_u64(heap, i << 3, g ## u64)
  raw_store_u64(g, csz + 72, i ## u64)
  0

fn __sched_deadline_remove(q, g) (i64, i64) i64
  msz = __sched_mutex_size(0)
  csz = __sched_ctx_size(0)
  heap = raw_load_u64(q, msz + 0) ## i64
  i = raw_load_u64(g, csz + 72) ## i64
  ncnt = (raw_load_u64(q, msz + 8) ## i64) - 1
  raw_store_u64(q, msz + 8, ncnt ## u64)
  tail = raw_load_u64(heap, ncnt << 3) ## i64
  if i < ncnt
    raw_store_u64(heap, i << 3, tail ## u64)
    raw_store_u64(tail, csz + 72, i ## u64)
    if i > 0 && (raw_load_u64(tail, csz + 56) ## i64) < (raw_load_u64(raw_load_u64(heap, ((i - 1) >> 1) << 3) ## i64, csz + 56) ## i64)
      __sched_deadline_up(q, i)
    else
      __sched_deadline_down(q, i)
  raw_store_u32(g, csz + 52, 0)
  raw_store_u64(g, csz + 72, 0)
  0

fn w_event_deadline_set(el, g, ticks) (i64, i64, i64) i64
  Tungsten.export!("w_event_deadline_set", "i32(ptr,ptr,i64)")
  if el == 0 || g == 0 || ticks <= 0
    __sched_errno_set(22)
    return -1
  msz = __sched_mutex_size(0)
  csz = __sched_ctx_size(0)
  q = w_event_deadline_queue(el)
  pthread_mutex_lock(q)
  linked = raw_load_i32(g, csz + 52) ## i64
  if linked != 0 && (linked != 1 || (raw_load_u64(g, csz + 64) ## i64) != el)
    pthread_mutex_unlock(q)
    __sched_errno_set(22)
    return -1
  cnt = raw_load_u64(q, msz + 8) ## i64
  heap = raw_load_u64(q, msz + 0) ## i64
  old_first = cnt != 0 ? (raw_load_u64(raw_load_u64(heap, 0) ## i64, csz + 56) ## i64) : 0
  if linked == 0
    cap = raw_load_u64(q, msz + 16) ## i64
    if cnt == cap
      ncap = cap != 0 ? (cap << 1) : 16
      nheap = realloc(heap, ncap << 3) ## i64
      if nheap == 0
        pthread_mutex_unlock(q)
        __sched_errno_set(12)
        return -1
      heap = nheap
      raw_store_u64(q, msz + 0, heap ## u64)
      raw_store_u64(q, msz + 16, ncap ## u64)
    raw_store_u64(g, csz + 64, el ## u64)
    raw_store_u8(g, csz + 87, 1)
    raw_store_u64(g, csz + 56, ticks ## u64)
    raw_store_u32(g, csz + 52, 1)
    raw_store_u64(g, csz + 72, cnt ## u64)
    raw_store_u64(heap, cnt << 3, g ## u64)
    raw_store_u64(q, msz + 8, (cnt + 1) ## u64)
    __sched_deadline_up(q, cnt)
  else
    old = raw_load_u64(g, csz + 56) ## i64
    raw_store_u64(g, csz + 56, ticks ## u64)
    didx = raw_load_u64(g, csz + 72) ## i64
    if ticks < old
      __sched_deadline_up(q, didx)
    elsif ticks > old
      __sched_deadline_down(q, didx)
  new_first = raw_load_u64(raw_load_u64(raw_load_u64(q, msz + 0) ## i64, 0) ## i64, csz + 56) ## i64
  wake = (raw_load_i32(q, msz + 24) != 0 && old_first != new_first) ? 1 : 0
  pthread_mutex_unlock(q)
  if wake != 0
    w_event_wake(el)
  0

fn w_event_deadline_cancel(el, g) (i64, i64) i64
  Tungsten.export!("w_event_deadline_cancel", "i32(ptr,ptr)")
  if el == 0 || g == 0
    return 0
  msz = __sched_mutex_size(0)
  csz = __sched_ctx_size(0)
  q = w_event_deadline_queue(el)
  pthread_mutex_lock(q)
  found = (raw_load_i32(g, csz + 52) == 1 && (raw_load_u64(g, csz + 64) ## i64) == el) ? 1 : 0
  wake = (found != 0 && raw_load_u64(g, csz + 72) == 0 && raw_load_i32(q, msz + 24) != 0) ? 1 : 0
  if found != 0
    __sched_deadline_remove(q, g)
  pthread_mutex_unlock(q)
  if wake != 0
    w_event_wake(el)
  found

fn w_event_deadline_next(el) (i64) i64
  Tungsten.export!("w_event_deadline_next", "i64(ptr)")
  msz = __sched_mutex_size(0)
  csz = __sched_ctx_size(0)
  q = w_event_deadline_queue(el)
  pthread_mutex_lock(q)
  cnt = raw_load_u64(q, msz + 8) ## i64
  nxt = cnt != 0 ? (raw_load_u64(raw_load_u64(raw_load_u64(q, msz + 0) ## i64, 0) ## i64, csz + 56) ## i64) : 0
  pthread_mutex_unlock(q)
  nxt

fn w_event_deadline_pop(el, now) (i64, i64) i64
  Tungsten.export!("w_event_deadline_pop", "ptr(ptr,i64)")
  msz = __sched_mutex_size(0)
  csz = __sched_ctx_size(0)
  q = w_event_deadline_queue(el)
  pthread_mutex_lock(q)
  cnt = raw_load_u64(q, msz + 8) ## i64
  g = cnt != 0 ? (raw_load_u64(raw_load_u64(q, msz + 0) ## i64, 0) ## i64) : 0
  if g != 0 && (raw_load_u64(g, csz + 56) ## i64) <= now
    __sched_deadline_remove(q, g)
  else
    g = 0
  pthread_mutex_unlock(q)
  g

fn w_event_deadline_prepare_poll(el, timeout_ms_in, deadline_out) (i64, i64, i64) i64
  Tungsten.export!("w_event_deadline_prepare_poll", "i32(ptr,i32,ptr)")
  timeout_ms = __sched_sext32(timeout_ms_in)
  if deadline_out != 0
    ptr_store_u64(deadline_out, 0, 0 ## u64)
  if timeout_ms == 0
    return 0
  msz = __sched_mutex_size(0)
  csz = __sched_ctx_size(0)
  q = w_event_deadline_queue(el)
  pthread_mutex_lock(q)
  raw_store_u32(q, msz + 24, 1)
  cnt = raw_load_u64(q, msz + 8) ## i64
  nxt = cnt != 0 ? (raw_load_u64(raw_load_u64(raw_load_u64(q, msz + 0) ## i64, 0) ## i64, csz + 56) ## i64) : 0
  pthread_mutex_unlock(q)
  if deadline_out != 0
    ptr_store_u64(deadline_out, 0, nxt ## u64)
    return timeout_ms
  res = timeout_ms
  if nxt != 0
    dms = __sched_deadline_timeout_ms(nxt, -1)
    if res < 0 || dms < res
      res = dms
  res

fn w_event_deadline_finish_poll(el, timeout_ms_in) (i64, i64) i64
  Tungsten.export!("w_event_deadline_finish_poll", "void(ptr,i32)")
  if __sched_sext32(timeout_ms_in) == 0
    return 0
  msz = __sched_mutex_size(0)
  q = w_event_deadline_queue(el)
  pthread_mutex_lock(q)
  raw_store_u32(q, msz + 24, 0)
  pthread_mutex_unlock(q)
  0

# ---- Goroutine Park / Wake & Cooperative / M:P Work-Stealing Scheduler ----

fn __sched_g_deadline_add(g) (i64) i64
  csz = __sched_ctx_size(0)
  ticks = raw_load_u64(g, csz + 56) ## i64
  if ticks <= 0
    return 0
  if w_rt_get_p_current() == 0
    if w_event_deadline_set(raw_load_u64(g, csz + 64) ## i64, g, ticks) < 0
      raw_atomic_store_u32(g + csz + 8, 2)
      w_raise_cstr_msg("RuntimeError: event deadline allocation failed")
    return 0
  raw_store_u8(g, csz + 87, 2)
  st = __sched_state_get(0)
  pthread_mutex_lock(st + 536)
  if raw_load_i32(g, csz + 52) == 0
    head = raw_load_u64(st, 600) ## i64
    raw_store_u64(g, csz + 32, 0)
    raw_store_u64(g, csz + 72, head ## u64)
    if head != 0
      raw_store_u64(head, csz + 32, g ## u64)
    raw_store_u64(st, 600, g ## u64)
    raw_store_u32(g, csz + 52, 2)
  pthread_mutex_unlock(st + 536)
  0

fn __sched_g_deadline_remove_locked(st, g) (i64, i64) i64
  csz = __sched_ctx_size(0)
  prev = raw_load_u64(g, csz + 32) ## i64
  nxt = raw_load_u64(g, csz + 72) ## i64
  if prev != 0
    raw_store_u64(prev, csz + 72, nxt ## u64)
  else
    raw_store_u64(st, 600, nxt ## u64)
  if nxt != 0
    raw_store_u64(nxt, csz + 32, prev ## u64)
  raw_store_u64(g, csz + 32, 0)
  raw_store_u64(g, csz + 72, 0)
  raw_store_u32(g, csz + 52, 0)
  0

fn __sched_g_deadline_cancel(g) (i64) i64
  csz = __sched_ctx_size(0)
  if (raw_load_u64(g, csz + 56) ## i64) <= 0
    return 0
  kind = raw_load_u8(g, csz + 87) ## i64
  if kind == 1
    w_event_deadline_cancel(raw_load_u64(g, csz + 64) ## i64, g)
    return 0
  if kind == 2
    st = __sched_state_get(0)
    pthread_mutex_lock(st + 536)
    if raw_load_i32(g, csz + 52) != 0
      __sched_g_deadline_remove_locked(st, g)
    pthread_mutex_unlock(st + 536)
  0

fn __sched_g_finish_wait(g, deadline_locked) (i64, i64) i64
  csz = __sched_ctx_size(0)
  if deadline_locked == 0
    __sched_g_deadline_cancel(g)
  if raw_load_i32(g, csz + 48) != 0
    el = raw_load_u64(g, csz + 64) ## i64
    wfd = raw_load_i32(g, csz + 40) ## i64
    if el != 0 && wfd >= 0
      w_event_unregister(el, wfd)
  raw_atomic_store_u32(g + csz + 8, 1)
  0

fn __sched_g_try_wake_impl(g, timed_out, deadline_locked) (i64, i64, i64) i64
  if g == 0
    return 0
  csz = __sched_ctx_size(0)
  state_ptr = g + csz + 8
  state = __sched_sext32(raw_atomic_load_u32(state_ptr) ## i64)
  while true
    if state != 3 && state != 6
      return 0
    claimed = state == 3 ? 9 : 7
    obs = __sched_atomic_cas_val_i32(state_ptr, state, claimed)
    if obs == state
      raw_store_u32(g, csz + 48, timed_out ## u32)
      if claimed == 7
        obs2 = __sched_atomic_cas_val_i32(state_ptr, 7, 8)
        if obs2 == 7
          return 0
      __sched_g_finish_wait(g, deadline_locked)
      return 1
    state = obs
  0

fn __sched_g_commit_park(g) (i64) i64
  csz = __sched_ctx_size(0)
  state_ptr = g + csz + 8
  state = __sched_sext32(raw_atomic_load_u32(state_ptr) ## i64)
  while true
    if state == 6
      obs = __sched_atomic_cas_val_i32(state_ptr, 6, 3)
      if obs == 6
        return 0
      state = obs
    elsif state == 7
      obs2 = __sched_atomic_cas_val_i32(state_ptr, 7, 9)
      if obs2 == 7
        return 0
      state = obs2
    elsif state == 8
      __sched_g_finish_wait(g, 0)
      return 1
    else
      return 0
  0

fn __sched_g_wake_expired_deadlines(ev_loop, out_arr, max_out, test_now) (i64, i64, i64, i64) i64
  if max_out <= 0
    return 0
  count = 0 ## i64
  now = test_now > 0 ? test_now : (ccall_nobox("__w_clock_ticks_raw") ## i64)
  csz = __sched_ctx_size(0)
  if ev_loop != 0
    msz = __sched_mutex_size(0)
    q = w_event_deadline_queue(ev_loop)
    pthread_mutex_lock(q)
    while raw_load_u64(q, msz + 8) != 0 && count < max_out
      g = raw_load_u64(raw_load_u64(q, msz + 0) ## i64, 0) ## i64
      if (raw_load_u64(g, csz + 56) ## i64) > now
        break
      __sched_deadline_remove(q, g)
      if __sched_g_try_wake_impl(g, 1, 1) != 0
        ptr_store_u64(out_arr, count << 3, g ## u64)
        count += 1
    pthread_mutex_unlock(q)
    return count
  st = __sched_state_get(0)
  pthread_mutex_lock(st + 536)
  g = raw_load_u64(st, 600) ## i64
  while g != 0 && count < max_out
    nxt = raw_load_u64(g, csz + 72) ## i64
    state = __sched_sext32(raw_atomic_load_u32(g + csz + 8) ## i64)
    waiting = (state == 3 || state == 6) ? 1 : 0
    dticks = raw_load_u64(g, csz + 56) ## i64
    expired = now >= dticks ? 1 : 0
    if waiting == 0 || dticks <= 0 || expired != 0
      __sched_g_deadline_remove_locked(st, g)
      if waiting != 0 && dticks > 0 && expired != 0
        if __sched_g_try_wake_impl(g, 1, 1) != 0
          ptr_store_u64(out_arr, count << 3, g ## u64)
          count += 1
    g = nxt
  pthread_mutex_unlock(st + 536)
  count

fn __sched_poll_fd_blocking(fd, events, deadline_ticks) (i64, i64, i64) i64
  pfd = stack_alloc(16)
  raw_store_u32(pfd, 0, fd ## u32)
  pev = ((events & 1) != 0 ? 1 : 0) | ((events & 2) != 0 ? 4 : 0)
  raw_store_u16(pfd, 4, pev ## u16)
  raw_store_u16(pfd, 6, 0)
  tms = __sched_deadline_timeout_ms(deadline_ticks, 100)
  gc_blk = __rt_gc_blocking_enter()
  rc = __sched_sext32(poll(pfd, 1, tms ## i32) ## i64)
  __rt_gc_blocking_leave(gc_blk)
  rc > 0 ? 1 : 0

fn w_socket_park_until(fd_raw, events_raw, deadline_ticks) (i64, i64, i64) i64
  Tungsten.export!("w_socket_park_until")
  Tungsten.noinline!
  if deadline_ticks > 0
    test_now = raw_load_u64(__sched_tls_get(0), 376) ## i64
    if test_now > 0 ? test_now >= deadline_ticks : __sched_deadline_expired?(deadline_ticks) != 0
      return 0
  fd = __sched_sext32(fd_raw)
  events = __sched_sext32(events_raw)
  g = w_rt_get_g_current()
  if g != 0
    el = 0 ## i64
    p = w_rt_get_p_current()
    if p != 0
      el = raw_load_u64(p, 40) ## i64
    if el == 0
      el = raw_load_u64(__sched_tls_get(0), 32) ## i64
    if el == 0
      return __sched_poll_fd_blocking(fd, events, deadline_ticks)
    csz = __sched_ctx_size(0)
    raw_store_u32(g, csz + 40, fd ## u32)
    raw_store_u32(g, csz + 44, events ## u32)
    raw_store_u32(g, csz + 48, 0)
    raw_store_u64(g, csz + 56, deadline_ticks ## u64)
    raw_store_u64(g, csz + 64, el ## u64)
    raw_atomic_store_u32(g + csz + 8, 6)
    __sched_g_deadline_add(g)
    w_event_register(el, fd, events, g)
    # A stolen task can resume on a different worker. Charge the original
    # poller until resume. Its P lives in the process-wide worker array.
    if p != 0
      raw_atomic_fetch_add_u64(p + 48, 1 ## u64)
    else
      tls = __sched_tls_get(0)
      raw_store_u64(tls, 2560, raw_load_u64(tls, 2560) + 1)
    w_ctx_swap(g, w_rt_scheduler_ctx_ptr())
    if p != 0
      raw_atomic_fetch_add_u64(p + 48, 0xFFFF_FFFF_FFFF_FFFF)
    else
      tls = __sched_tls_get(0)
      raw_store_u64(tls, 2560, raw_load_u64(tls, 2560) - 1)
    timed_out = raw_load_i32(g, csz + 48)
    raw_store_u32(g, csz + 40, 0xFFFF_FFFF)
    raw_store_u32(g, csz + 44, 0)
    raw_store_u64(g, csz + 64, 0)
    raw_store_u64(g, csz + 56, 0)
    return timed_out == 0 ? 1 : 0
  __sched_poll_fd_blocking(fd, events, deadline_ticks)

fn w_socket_park(fd_raw, events_raw) (i64, i64) i64
  Tungsten.export!("w_socket_park")
  w_socket_park_until(fd_raw, events_raw, 0)
  0

fn w_rt_socket_park_uring() i64
  Tungsten.export!("w_rt_socket_park_uring")
  Tungsten.noinline!
  g = w_rt_get_g_current()
  if g != 0
    raw_atomic_store_u32(g + __sched_ctx_size(0) + 8, 6)
    w_ctx_swap(g, w_rt_scheduler_ctx_ptr())
  0

# ---- Context Locals (ThreadLocal, 256 slots) ----

fn __sched_ctx_locals_ensure(dummy) (i64) i64
  tls = __sched_tls_get(0)
  a = raw_load_u64(tls, 40) ## i64
  if a != 0
    return a
  a = calloc(256, 8) ## i64
  raw_store_u64(tls, 40, a ## u64)
  st = __sched_state_get(0)
  cn = calloc(1, 16) ## i64
  if cn != 0 && st != 0
    raw_store_u64(cn, 0, a ## u64)
    pthread_mutex_lock(st + 616)
    raw_store_u64(cn, 8, raw_load_u64(st, 680))
    raw_store_u64(st, 680, cn ## u64)
    pthread_mutex_unlock(st + 616)
  a

fn w_ctx_local_alloc(n) (i64) i64
  Tungsten.export!("w_ctx_local_alloc")
  k = __wv_is_int?(n) ? __wv_as_int(n) : 1
  if k < 1
    k = 1
  st = __sched_state_get(0)
  base = raw_atomic_fetch_add_u64(st + 608, k ## u64) ## i64
  if base + k > 256
    w_raise_cstr_msg("RuntimeError: ThreadLocal: out of context-local slots")
  __wv_box_int(base)

fn w_ctx_local_get(i) (i64) i64
  Tungsten.export!("w_ctx_local_get")
  k = __wv_as_int(i)
  if (k ## u64) >= 256
    return 0
  ptr_load_u64(__sched_ctx_locals_ensure(0), k << 3) ## i64

fn w_ctx_local_set(i, v) (i64, i64) i64
  Tungsten.export!("w_ctx_local_set")
  k = __wv_as_int(i)
  if (k ## u64) < 256
    ptr_store_u64(__sched_ctx_locals_ensure(0), k << 3, v ## u64)
  v

# ---- Goroutine Arena, Pool, Unwind Slot, & Scheduler ----

fn __sched_arena_init(st) (i64) i64
  if raw_atomic_load_u64(st + 720) == 2
    return 0
  pthread_mutex_lock(st + 752)
  if raw_atomic_load_u64(st + 720) != 2
    pg = sysconf(__sched_sc_pagesize(0) ## i32)
    if pg <= 0
      pg = 4096
    hint = raw_load_u64(st, 688) ## i64
    req = hint > 524288 ? hint : 524288
    stk = (req + pg - 1) & (0 - pg)
    slot_sz = stk + pg
    total = slot_sz * 10000
    base = mmap(0, total, 0, __sched_map_anon_flags(0) ## i32, -1, 0) ## i64
    if base == -1
      pthread_mutex_unlock(st + 752)
      w_raise_cstr_msg("RuntimeError: goroutine arena mmap failed")
    raw_store_u64(st, 696, pg ## u64)
    raw_store_u64(st, 704, stk ## u64)
    raw_store_u64(st, 712, slot_sz ## u64)
    raw_store_u64(st, 728, base ## u64)
    raw_store_u64(st, 736, total ## u64)
    raw_store_u64(st, 744, 0)
    raw_atomic_store_u64(st + 720, 2 ## u64)
  pthread_mutex_unlock(st + 752)
  0

fn w_goroutine_stack_size_hint(bytes) (i64) i64
  Tungsten.export!("w_goroutine_stack_size_hint")
  st = __sched_state_get(0)
  if raw_atomic_load_u64(st + 720) != 0 || !__wv_is_int?(bytes) || __wv_as_int(bytes) <= 0
    return 1
  raw_store_u64(st, 688, __wv_as_int(bytes) ## u64)
  2

fn __sched_unwind_slot(st, g) (i64, i64) i64
  (raw_load_u64(g, __sched_ctx_size(0)) ## i64) + (raw_load_u64(st, 704) ## i64) - 48

fn __sched_unwind_enter(st, g, save_buf) (i64, i64, i64) i64
  u = __sched_unwind_slot(st, g)
  w_rt_unwind_swap_in(u, save_buf)
  tls = __sched_tls_get(0)
  raw_store_u64(save_buf, 32, raw_load_u64(tls, 40))
  raw_store_u64(tls, 40, raw_load_u64(u, 32))
  0

fn __sched_unwind_leave(st, g, save_buf) (i64, i64, i64) i64
  u = __sched_unwind_slot(st, g)
  w_rt_unwind_swap_out(u, save_buf)
  tls = __sched_tls_get(0)
  raw_store_u64(u, 32, raw_load_u64(tls, 40))
  raw_store_u64(tls, 40, raw_load_u64(save_buf, 32))
  0

fn __sched_stack_free(st, stack) (i64, i64) i64
  pthread_mutex_lock(st + 896)
  farr = raw_load_u64(st, 968) ## i64
  if farr == 0
    farr = calloc(4096, 8) ## i64
    raw_store_u64(st, 968, farr ## u64)
  fcnt = raw_load_u64(st, 960) ## i64
  if fcnt < 4096
    ptr_store_u64(farr, fcnt << 3, stack ## u64)
    raw_store_u64(st, 960, (fcnt + 1) ## u64)
  pthread_mutex_unlock(st + 896)
  0

fn __sched_pool_return(st, g) (i64, i64) i64
  tls = __sched_tls_get(0)
  lcnt = raw_load_u64(tls, 56) ## i64
  if lcnt < 2048
    larr = raw_load_u64(tls, 48) ## i64
    if larr == 0
      larr = calloc(2048, 8) ## i64
      raw_store_u64(tls, 48, larr ## u64)
    ptr_store_u64(larr, lcnt << 3, g ## u64)
    raw_store_u64(tls, 56, (lcnt + 1) ## u64)
    return 0
  pthread_mutex_lock(st + 816)
  gcnt = raw_load_u64(st, 880) ## i64
  if gcnt < 8192
    garr = raw_load_u64(st, 888) ## i64
    if garr == 0
      garr = calloc(8192, 8) ## i64
      raw_store_u64(st, 888, garr ## u64)
    ptr_store_u64(garr, gcnt << 3, g ## u64)
    raw_store_u64(st, 880, (gcnt + 1) ## u64)
  else
    u = __sched_unwind_slot(st, g)
    cstack = raw_load_u64(u, 16) ## i64
    if cstack != 0
      free(cstack)
    __sched_stack_free(st, raw_load_u64(g, __sched_ctx_size(0)) ## i64)
    free(g)
  pthread_mutex_unlock(st + 816)
  0

fn __sched_pool_get(st) (i64) i64
  tls = __sched_tls_get(0)
  lcnt = raw_load_u64(tls, 56) ## i64
  if lcnt > 0
    larr = raw_load_u64(tls, 48) ## i64
    raw_store_u64(tls, 56, (lcnt - 1) ## u64)
    return ptr_load_u64(larr, (lcnt - 1) << 3) ## i64
  pthread_mutex_lock(st + 816)
  gcnt = raw_load_u64(st, 880) ## i64
  if gcnt > 0
    garr = raw_load_u64(st, 888) ## i64
    larr2 = raw_load_u64(tls, 48) ## i64
    if larr2 == 0
      larr2 = calloc(2048, 8) ## i64
      raw_store_u64(tls, 48, larr2 ## u64)
    steal = gcnt < 32 ? gcnt : 32
    i = 0
    while i < steal
      gcnt -= 1
      ptr_store_u64(larr2, i << 3, ptr_load_u64(garr, gcnt << 3))
      i += 1
    raw_store_u64(st, 880, gcnt ## u64)
    pthread_mutex_unlock(st + 816)
    raw_store_u64(tls, 56, (steal - 1) ## u64)
    return ptr_load_u64(larr2, (steal - 1) << 3) ## i64
  pthread_mutex_unlock(st + 816)
  0

fn __sched_arena_alloc_stack(st) (i64) i64
  pthread_mutex_lock(st + 896)
  fcnt = raw_load_u64(st, 960) ## i64
  if fcnt > 0
    farr = raw_load_u64(st, 968) ## i64
    raw_store_u64(st, 960, (fcnt - 1) ## u64)
    stk = ptr_load_u64(farr, (fcnt - 1) << 3) ## i64
    pthread_mutex_unlock(st + 896)
    return stk
  pthread_mutex_unlock(st + 896)
  pthread_mutex_lock(st + 752)
  slot = raw_load_u64(st, 744) ## i64
  if slot >= 10000
    pthread_mutex_unlock(st + 752)
    return 0
  raw_store_u64(st, 744, (slot + 1) ## u64)
  pthread_mutex_unlock(st + 752)
  stack_base = (raw_load_u64(st, 728) ## i64) + slot * (raw_load_u64(st, 712) ## i64) + (raw_load_u64(st, 696) ## i64)
  if mprotect(stack_base, raw_load_u64(st, 704) ## i64, 3) != 0
    return 0
  stack_base

fn __sched_debug_register_goroutine(st, g) (i64, i64) i64
  pthread_mutex_lock(st + 1080)
  cnt = raw_load_u64(st, 1152) ## i64
  cap = raw_load_u64(st, 1160) ## i64
  arr = raw_load_u64(st, 1144) ## i64
  if cnt < 10000
    if cnt == cap
      ncap = cap != 0 ? (cap << 1) : 64
      narr = realloc(arr, ncap << 3) ## i64
      if narr != 0
        arr = narr
        raw_store_u64(st, 1144, arr ## u64)
        raw_store_u64(st, 1160, ncap ## u64)
        cap = ncap
    if cnt < cap
      ptr_store_u64(arr, cnt << 3, g ## u64)
      raw_store_u64(st, 1152, (cnt + 1) ## u64)
  pthread_mutex_unlock(st + 1080)
  0

fn __w_sched_debug_sig_handler(signum) (i64) i64
  Tungsten.export!("__w_sched_debug_sig_handler", "void(i32)")
  st = __sched_state_get(0)
  if st != 0
    raw_atomic_store_u32(st + 1168, 1)
  0

fn w_scheduler_install_debug_signal() i64
  Tungsten.export!("w_scheduler_install_debug_signal")
  __sched_state_get(0)
  sig = __sched_sigusr1(0)
  if sig > 0
    w_rt_install_sig_handler(sig, __sched_debug_sig_addr(0), 1)
  0

fn __sched_mark_queued(g) (i64) i64
  __sched_atomic_cas_ok_i32(g + __sched_ctx_size(0) + 12, 0, 1)

fn __sched_mark_dequeued(g) (i64) i64
  raw_atomic_store_u32(g + __sched_ctx_size(0) + 12, 0)
  0

fn __sched_claim_running(g) (i64) i64
  __sched_atomic_cas_ok_i32(g + __sched_ctx_size(0) + 8, 1, 2)
  0

fn __sched_claim_running_local(st, g) (i64, i64) i64
  if raw_atomic_load_u32(st + 1056) != 0
    return __sched_claim_running(g)
  raw_atomic_store_u32(g + __sched_ctx_size(0) + 8, 2)
  0

fn __sched_after_switch(g) (i64) i64
  csz = __sched_ctx_size(0)
  state = __sched_sext32(raw_atomic_load_u32(g + csz + 8) ## i64)
  if state == 5
    raw_atomic_store_u32(g + csz + 8, 1)
    return 1
  if state == 4
    return -1
  __sched_g_commit_park(g)

fn __sched_enqueue_local_claimed(g) (i64) i64
  csz = __sched_ctx_size(0)
  raw_store_u64(g, csz + 32, 0)
  tls = __sched_tls_get(0)
  tail = raw_load_u64(tls, 72) ## i64
  if tail != 0
    raw_store_u64(tail, csz + 32, g ## u64)
  else
    raw_store_u64(tls, 64, g ## u64)
  raw_store_u64(tls, 72, g ## u64)
  0

fn __sched_enqueue_claimed(st, g) (i64, i64) i64
  csz = __sched_ctx_size(0)
  raw_store_u64(g, csz + 32, 0)
  if raw_atomic_load_u32(st + 1056) != 0
    pthread_mutex_lock(st + 976)
    tail = raw_load_u64(st, 1048) ## i64
    if tail != 0
      raw_store_u64(tail, csz + 32, g ## u64)
    else
      raw_store_u64(st, 1040, g ## u64)
    raw_store_u64(st, 1048, g ## u64)
    pthread_mutex_unlock(st + 976)
  else
    __sched_enqueue_local_claimed(g)
  0

fn __sched_enqueue(st, g) (i64, i64) i64
  csz = __sched_ctx_size(0)
  if raw_atomic_load_u32(st + 1056) != 0
    if __sched_mark_queued(g) == 0
      return 0
    __sched_enqueue_claimed(st, g)
  else
    if raw_atomic_load_u32(g + csz + 12) != 0
      return 0
    raw_atomic_store_u32(g + csz + 12, 1)
    __sched_enqueue_local_claimed(g)
  0

# Internal, opt-in cooperative scheduling tests. A zero seed restores
# normal FIFO dispatch. Replay never changes another thread's clock or the
# shared worker queues. Supply deadlines in absolute test ticks to park.
fn __w_sched_test_mode(seed, now) (i64 i64) i64
  Tungsten.export!("__w_sched_test_mode")
  tls = __sched_tls_get(0)
  if raw_load_u64(tls, 2560) != 0 || raw_atomic_load_u32(__sched_state_get(0) + 1056) != 0
    return -1
  if seed != 0 && (seed < 0 || seed > 2147483647 || now <= 0)
    return -1
  raw_store_u64(tls, 368, seed ## u64)
  raw_store_u64(tls, 376, (seed == 0 ? 0 : now) ## u64)
  raw_store_u64(tls, 384, 0)
  raw_store_u64(tls, 2568, 0)
  0

# The worker owns these eight most recent events. Zero means unavailable,
# positive fd+1 means ready and negative -(fd+1) means timeout.
fn __w_sched_test_event(age) (i64) i64
  Tungsten.export!("__w_sched_test_event")
  tls = __sched_tls_get(0)
  count = raw_load_u64(tls, 384) ## i64
  if age < 0 || age >= count || age >= 8
    return 0
  raw_load_u64(tls, 392 + (((count - age - 1) & 7) << 3)) ## i64

fn __sched_test_record(tls, g, sign) (i64 i64 i64) i64
  idx = raw_load_u64(tls, 384) ## i64
  event = sign * ((raw_load_i32(g, __sched_ctx_size(0) + 40) ## i64) + 1)
  raw_store_u64(tls, 392 + ((idx & 7) << 3), event ## u64)
  raw_store_u64(tls, 384, (idx + 1) ## u64)
  0

# Move one seeded selection to the front. Keep the order of the other
# tasks and use the regular dequeue path to clear the queued flag.
fn __sched_test_choose(tls, first) (i64 i64) i64
  csz = __sched_ctx_size(0)
  seed = raw_load_u64(tls, 368) ## i64
  seed = (seed * 1103515245 + 12345) & 2147483647
  raw_store_u64(tls, 368, (seed == 0 ? 1 : seed) ## u64)
  pos = (seed >> 8) % w_scheduler_queue_depth()
  if pos == 0
    return first
  prev = first
  while pos > 1
    prev = raw_load_u64(prev, csz + 32) ## i64
    pos -= 1
  chosen = raw_load_u64(prev, csz + 32) ## i64
  after = raw_load_u64(chosen, csz + 32) ## i64
  raw_store_u64(prev, csz + 32, after ## u64)
  if after == 0
    raw_store_u64(tls, 72, prev ## u64)
  raw_store_u64(chosen, csz + 32, first ## u64)
  chosen

fn __sched_dequeue(st) (i64) i64
  csz = __sched_ctx_size(0)
  if raw_atomic_load_u32(st + 1056) != 0
    pthread_mutex_lock(st + 976)
    g = raw_load_u64(st, 1040) ## i64
    if g != 0
      nxt = raw_load_u64(g, csz + 32) ## i64
      raw_store_u64(st, 1040, nxt ## u64)
      if nxt == 0
        raw_store_u64(st, 1048, 0)
      raw_store_u64(g, csz + 32, 0)
      __sched_mark_dequeued(g)
    pthread_mutex_unlock(st + 976)
    return g
  tls = __sched_tls_get(0)
  g = raw_load_u64(tls, 64) ## i64
  if g != 0
    if raw_load_u64(tls, 368) != 0
      g = __sched_test_choose(tls, g)
    nxt = raw_load_u64(g, csz + 32) ## i64
    raw_store_u64(tls, 64, nxt ## u64)
    if nxt == 0
      raw_store_u64(tls, 72, 0)
    raw_store_u64(g, csz + 32, 0)
    __sched_mark_dequeued(g)
  g

fn w_goroutine_count_set_enabled(enabled) (i64) i64
  Tungsten.export!("w_goroutine_count_set_enabled")
  st = __sched_state_get(0)
  en = __sched_sext32(enabled) != 0 ? 1 : 0
  raw_store_u64(st, 1184, en ## u64)
  if en == 0
    raw_atomic_store_u64(st + 1176, 0 ## u64)
  0

fn w_goroutine_count_inc() i64
  Tungsten.export!("w_goroutine_count_inc", "void")
  st = __sched_state_get(0)
  if raw_load_u64(st, 1184) != 0
    raw_atomic_fetch_add_u64(st + 1176, 1 ## u64)
  0

fn w_goroutine_count_dec() i64
  Tungsten.export!("w_goroutine_count_dec", "void")
  st = __sched_state_get(0)
  if raw_load_u64(st, 1184) != 0
    raw_atomic_fetch_add_u64(st + 1176, 0xFFFF_FFFF_FFFF_FFFF)
  0

fn w_goroutine_count() i64
  Tungsten.export!("w_goroutine_count")
  raw_atomic_load_u64(__sched_state_get(0) + 1176) ## i64

fn w_scheduler_queue_depth() i64
  Tungsten.export!("w_scheduler_queue_depth")
  csz = __sched_ctx_size(0)
  depth = 0 ## i64
  g = raw_load_u64(__sched_tls_get(0), 64) ## i64
  while g != 0
    depth += 1
    g = raw_load_u64(g, csz + 32) ## i64
  depth

fn __w_sched_g_body_entry() i64
  Tungsten.export!("__w_sched_g_body_entry", "void")
  g = w_rt_get_g_current()
  w_rt_clear_exception_stack()
  csz = __sched_ctx_size(0)
  cl = (raw_load_u64(g, csz + 16) ## i64) & -16
  res = __sched_call_closure0(raw_load_u64(cl, 0) ## i64, raw_load_u64(cl, 8) ## i64)
  raw_store_u64(g, csz + 24, res ## u64)
  raw_atomic_store_u32(g + csz + 8, 4)
  if w_rt_get_p_current() == 0
    tls = __sched_tls_get(0)
    live = raw_load_u64(tls, 80) ## i64
    if live > 0
      raw_store_u64(tls, 80, (live - 1) ## u64)
  w_goroutine_count_dec()
  w_ctx_swap(g, w_rt_scheduler_ctx_ptr())
  0

fn w_scheduler_init() i64
  Tungsten.export!("w_scheduler_init")
  st = __sched_state_get(0)
  if raw_load_u32(st, 1060) == 0
    __sched_arena_init(st)
    raw_store_u32(st, 1060, 1)
  0

fn w_goroutine_spawn(closure) (i64) i64
  Tungsten.export!("w_goroutine_spawn")
  st = __sched_state_get(0)
  if raw_load_u32(st, 1060) == 0
    w_scheduler_init()
  if !__wv_is_closure?(closure)
    w_raise_cstr_msg("TypeError: go requires a closure")
  csz = __sched_ctx_size(0)
  g = __sched_pool_get(st)
  if g != 0
    raw_atomic_store_u32(g + csz + 8, 0)
    raw_atomic_store_u32(g + csz + 12, 0)
    raw_store_u64(g, csz + 16, closure ## u64)
    raw_store_u64(g, csz + 24, 0)
    raw_store_u64(g, csz + 32, 0)
    raw_store_u32(g, csz + 40, 0xFFFF_FFFF)
    raw_store_u32(g, csz + 44, 0)
    raw_store_u32(g, csz + 48, 0)
    raw_store_u32(g, csz + 52, 0)
    raw_store_u64(g, csz + 56, 0)
    raw_store_u64(g, csz + 64, 0)
    raw_store_u64(g, csz + 72, 0)
    raw_store_u32(g, csz + 80, 0)
    raw_store_u16(g, csz + 84, 0xFFFF)
    raw_store_u8(g, csz + 86, 0)
    raw_store_u8(g, csz + 87, 0)
    u = __sched_unwind_slot(st, g)
    raw_store_u64(u, 0, 0)
    raw_store_u64(u, 8, 0)
    # Pool reuse preserves the cleanup allocation and its capacity.
    raw_store_u64(u, 24, 0)
    raw_store_u64(u, 32, __sched_ctx_locals_ensure(0) ## u64)
  else
    stack = __sched_arena_alloc_stack(st)
    if stack == 0
      w_raise_cstr_msg("RuntimeError: goroutine limit exceeded")
    g = calloc(1, csz + 88) ## i64
    __sched_debug_register_goroutine(st, g)
    raw_store_u64(g, csz + 0, stack ## u64)
    raw_atomic_store_u32(g + csz + 8, 0)
    raw_atomic_store_u32(g + csz + 12, 0)
    raw_store_u64(g, csz + 16, closure ## u64)
    raw_store_u32(g, csz + 40, 0xFFFF_FFFF)
    raw_store_u16(g, csz + 84, 0xFFFF)
    u2 = __sched_unwind_slot(st, g)
    memset(u2, 0, 48)
    raw_store_u64(u2, 32, __sched_ctx_locals_ensure(0) ## u64)
  usable = (raw_load_u64(st, 704) ## i64) - 48
  w_rt_ctx_make(g, raw_load_u64(g, csz + 0) ## i64, usable, __sched_g_body_entry_addr(0))
  w_goroutine_count_inc()
  if raw_atomic_load_u32(st + 1056) == 0
    tls = __sched_tls_get(0)
    raw_store_u64(tls, 80, raw_load_u64(tls, 80) + 1)
  raw_atomic_store_u32(g + csz + 8, 1)
  __sched_enqueue(st, g)
  g

fn w_goroutine_yield() i64
  Tungsten.export!("w_goroutine_yield", "void")
  Tungsten.noinline!
  g = w_rt_get_g_current()
  if g != 0
    raw_atomic_store_u32(g + __sched_ctx_size(0) + 8, 5)
    w_ctx_swap(g, w_rt_scheduler_ctx_ptr())
  0

fn w_goroutine_current() i64
  Tungsten.export!("w_goroutine_current")
  Tungsten.noinline!
  w_rt_get_g_current()

# Readiness wins a simultaneous deadline. The cooperative scheduler uses
# the loop's heap, while the worker pool shares a deadline list.
fn __sched_poll_waiters(st, p, el, timeout_ms, woken) (i64 i64 i64 i64 i64) i64
  Tungsten.noinline!
  tls = p == 0 ? __sched_tls_get(0) : 0
  test_now = tls != 0 ? (raw_load_u64(tls, 376) ## i64) : 0
  if test_now > 0
    # A quiescent executor advances to the next pending deadline. Probe
    # real readiness first at that tick, just like an ordinary wakeup.
    if raw_load_u64(tls, 64) == 0
      first = w_event_deadline_next(el)
      if first > test_now
        test_now = first
        raw_store_u64(tls, 376, test_now ## u64)
    timeout_ms = 0
  n = w_event_poll(el, timeout_ms, woken, 256)
  i = 0
  while i < n
    wg = ptr_load_u64(woken, i << 3) ## i64
    if __sched_g_try_wake_impl(wg, 0, 0) != 0
      if test_now > 0
        __sched_test_record(tls, wg, 1)
      if p == 0
        __sched_enqueue(st, wg)
      else
        __sched_p_local_push(st, p, wg)
    i += 1
  exp = __sched_g_wake_expired_deadlines(p == 0 ? el : 0, woken, 256, test_now)
  i = 0
  while i < exp
    wg = ptr_load_u64(woken, i << 3) ## i64
    if test_now > 0
      __sched_test_record(tls, wg, -1)
    if p == 0
      __sched_enqueue(st, wg)
    else
      __sched_p_local_push(st, p, wg)
    i += 1
  0

# A task yielding back to the run queue must not starve parked sockets.
# Use the same budget while main pumps tasks in a channel or mutex wait.
fn __sched_coop_poll_due(tls, idle) (i64 i64) i64
  Tungsten.alwaysinline!
  if raw_load_u64(tls, 2560) == 0
    return 0
  ticks = raw_load_u64(tls, 2568) + 1
  raw_store_u64(tls, 2568, ticks)
  idle != 0 || (ticks & 63) == 0 ? 1 : 0

fn __sched_run_one(st, save_buf) (i64, i64) i64
  g = __sched_dequeue(st)
  tls = __sched_tls_get(0)
  if g != 0 && raw_load_u64(tls, 32) == 0
    raw_store_u64(tls, 32, w_event_init() ## u64)
  if __sched_coop_poll_due(tls, g == 0 ? 1 : 0) != 0
    el = raw_load_u64(tls, 32) ## i64
    if el != 0
      __sched_poll_waiters(st, 0, el, 0, stack_alloc(2048))
      if g == 0
        g = __sched_dequeue(st)
  if g == 0
    return 0
  __sched_claim_running_local(st, g)
  w_rt_set_g_current(g)
  __sched_unwind_enter(st, g, save_buf)
  w_ctx_swap(w_rt_scheduler_ctx_ptr(), g)
  __sched_unwind_leave(st, g, save_buf)
  w_rt_set_g_current(0)
  action = __sched_after_switch(g)
  if action > 0
    __sched_enqueue(st, g)
  elsif action < 0
    __sched_pool_return(st, g)
  1

fn w_scheduler_run() i64
  Tungsten.export!("w_scheduler_run", "void")
  st = raw_atomic_load_u64(__ll_sched_state_slot()) ## i64
  if st == 0
    return 0
  tls0 = __sched_tls_get(0)
  if raw_atomic_load_u64(st + 720) == 0 && raw_load_u64(tls0, 64) == 0
    return 0
  if raw_load_u64(tls0, 32) == 0
    raw_store_u64(tls0, 32, w_event_init() ## u64)
  save_buf = calloc(1, 48) ## i64
  woken = malloc(2048) ## i64
  while true
    g = __sched_dequeue(st)
    if g == 0
      tls = __sched_tls_get(0)
      if raw_load_u64(tls, 88) == 0 && raw_load_u64(tls, 80) == 0
        break
      el = raw_load_u64(tls, 32) ## i64
      if el != 0
        __sched_poll_waiters(st, 0, el, -1, woken)
      next
    if __sched_coop_poll_due(tls0, 0) != 0
      el = raw_load_u64(tls0, 32) ## i64
      if el != 0
        __sched_poll_waiters(st, 0, el, 0, woken)
    __sched_claim_running_local(st, g)
    w_rt_set_g_current(g)
    __sched_unwind_enter(st, g, save_buf)
    w_ctx_swap(w_rt_scheduler_ctx_ptr(), g)
    __sched_unwind_leave(st, g, save_buf)
    w_rt_set_g_current(0)
    action = __sched_after_switch(g)
    if action > 0
      __sched_enqueue(st, g)
    elsif action < 0
      __sched_pool_return(st, g)
  free(woken)
  free(save_buf)
  0

fn w_scheduler_run_w() i64
  Tungsten.export!("w_scheduler_run_w")
  w_scheduler_run()

fn w_scheduler_set_event_loop(el) (i64) i64
  Tungsten.export!("w_scheduler_set_event_loop")
  raw_store_u64(__sched_tls_get(0), 32, el ## u64)
  0

fn w_scheduler_set_persistent(val) (i64) i64
  Tungsten.export!("w_scheduler_set_persistent")
  raw_store_u64(__sched_tls_get(0), 88, (__sched_sext32(val) != 0 ? 1 : 0) ## u64)
  0

fn w_rt_get_coop_event_loop() i64
  Tungsten.export!("w_rt_get_coop_event_loop")
  raw_load_u64(__sched_tls_get(0), 32) ## i64

fn w_rt_set_coop_event_loop(el) (i64) i64
  Tungsten.export!("w_rt_set_coop_event_loop")
  raw_store_u64(__sched_tls_get(0), 32, el ## u64)
  0

fn w_rt_set_scheduler_persistent(val) (i64) i64
  Tungsten.export!("w_rt_set_scheduler_persistent")
  raw_store_u64(__sched_tls_get(0), 88, (__sched_sext32(val) != 0 ? 1 : 0) ## u64)
  0

# ---- M:P Work-Stealing Scheduler ----

fn __sched_p_local_push_claimed(st, p, g) (i64, i64, i64) i64
  tail = raw_atomic_load_u64(p + 16)
  head = raw_atomic_load_u64(p + 8)
  if tail - head >= 256
    __sched_enqueue_claimed(st, g)
    return 0
  slot_idx = (tail & 255) ## i64
  raw_atomic_store_u64(p + 64 + (slot_idx << 3), g ## u64)
  raw_atomic_store_u64(p + 16, tail + 1)
  0

fn __sched_p_local_push(st, p, g) (i64, i64, i64) i64
  if __sched_mark_queued(g) == 0
    return 0
  __sched_p_local_push_claimed(st, p, g)

fn __sched_p_fifo_take(p) (i64) i64
  head = raw_atomic_load_u64(p + 8)
  while true
    tail = raw_atomic_load_u64(p + 16)
    if head == tail
      return 0
    if tail - head > 256
      head = raw_atomic_load_u64(p + 8)
      next
    slot_idx = (head & 255) ## i64
    g = raw_atomic_load_u64(p + 64 + (slot_idx << 3)) ## i64
    if raw_atomic_cas_u64(p + 8, head, head + 1) != 0
      __sched_mark_dequeued(g)
      return g
    head = raw_atomic_load_u64(p + 8)
  0

fn __sched_nanosleep_ns(sec, nsec) (i64, i64) i64
  ts = stack_alloc(16)
  ptr_store_u64(ts, 0, sec ## u64)
  ptr_store_u64(ts, 8, nsec ## u64)
  nanosleep(ts, 0)
  0

fn __w_sched_p_thread_entry(p) (i64) i64
  Tungsten.export!("__w_sched_p_thread_entry", "ptr(ptr)")
  w_rt_set_p_current(p)
  pid = raw_load_i32(p, 0) ## i64
  w_rt_set_thread_affinity(pid)
  if ccall_nobox("__rt_gc_track_active") != 0
    ccall_nobox("w_gc_thread_enter", __sched_frame_addr(0))
  st = __sched_state_get(0)
  procs = raw_load_u64(st, 1072) ## i64
  save_buf = calloc(1, 48) ## i64
  woken = malloc(2048) ## i64
  dispatches = 0
  while raw_atomic_load_u32(st + 1064) != 0
    g = 0 ## i64
    if (dispatches & 63) == 0
      g = __sched_dequeue(st)
    dispatches += 1
    if g == 0
      g = __sched_p_fifo_take(p)
    if g == 0
      g = __sched_dequeue(st)
    if g == 0
      nprocs = raw_load_i32(st, 1068) ## i64
      i = 0
      while i < nprocs && g == 0
        if i != pid
          g = __sched_p_fifo_take(procs + i * 2112)
        i += 1
    if g != 0
      if (dispatches & 63) == 0 && raw_atomic_load_u64(p + 48) != 0
        el = raw_load_u64(p, 40) ## i64
        if el != 0
          __sched_poll_waiters(st, p, el, 0, woken)
      __sched_claim_running(g)
      w_rt_set_g_current(g)
      __sched_unwind_enter(st, g, save_buf)
      w_ctx_swap(w_rt_scheduler_ctx_ptr(), g)
      __sched_unwind_leave(st, g, save_buf)
      w_rt_set_g_current(0)
      action = __sched_after_switch(g)
      if action > 0
        __sched_p_local_push(st, p, g)
      elsif action < 0
        __sched_pool_return(st, g)
    else
      el = raw_load_u64(p, 40) ## i64
      if el != 0
        __sched_poll_waiters(st, p, el, 1, woken)
      else
        __sched_nanosleep_ns(0, 100_000)
  free(woken)
  free(save_buf)
  ccall_nobox("w_gc_thread_leave")
  __sched_release_local_tls(0)
  w_rt_release_thread_tls()
  0

fn w_scheduler_start(num_procs_wv) (i64) i64
  Tungsten.export!("w_scheduler_start")
  w_scheduler_init()
  st = __sched_state_get(0)
  nprocs = __wv_is_int?(num_procs_wv) ? __wv_as_int(num_procs_wv) : num_procs_wv
  if nprocs <= 0
    nprocs = sysconf(__sched_sc_nprocs(0) ## i32)
  if nprocs <= 0
    nprocs = 1
  if nprocs > 64
    nprocs = 64
  procs = raw_load_u64(st, 1072) ## i64
  if procs == 0
    procs = calloc(64, 2112) ## i64
    raw_store_u64(st, 1072, procs ## u64)
  raw_store_u32(st, 1068, nprocs ## u32)
  w_rt_enable_slab_lock()
  raw_atomic_store_u32(st + 1064, 1)
  raw_atomic_store_u32(st + 1056, 1)
  i = 0
  while i < nprocs
    p = procs + i * 2112
    raw_store_u32(p, 0, i ## u32)
    raw_atomic_store_u64(p + 8, 0 ## u64)
    raw_atomic_store_u64(p + 16, 0 ## u64)
    raw_store_u32(p, 24, 0)
    raw_store_u32(p, 28, 1)
    raw_store_u64(p, 40, w_event_init() ## u64)
    i += 1
  entry = __sched_p_thread_entry_addr(0)
  i = 0
  while i < nprocs
    p = procs + i * 2112
    pthread_create(p + 32, 0, entry, p)
    i += 1
  0

fn w_scheduler_wait() i64
  Tungsten.export!("w_scheduler_wait")
  st = __sched_state_get(0)
  procs = raw_load_u64(st, 1072) ## i64
  nprocs = raw_load_i32(st, 1068) ## i64
  i = 0
  while i < nprocs
    pthread_join(raw_load_u64(procs + i * 2112, 32) ## i64, 0)
    i += 1
  0

fn w_scheduler_stop() i64
  Tungsten.export!("w_scheduler_stop")
  st = __sched_state_get(0)
  raw_atomic_store_u32(st + 1064, 0)
  procs = raw_load_u64(st, 1072) ## i64
  nprocs = raw_load_i32(st, 1068) ## i64
  i = 0
  while i < nprocs
    pthread_join(raw_load_u64(procs + i * 2112, 32) ## i64, 0)
    i += 1
  i = 0
  while i < nprocs
    p = procs + i * 2112
    raw_store_u32(p, 28, 0)
    el = raw_load_u64(p, 40) ## i64
    if el != 0
      w_event_destroy(el)
      raw_store_u64(p, 40, 0)
    i += 1
  raw_atomic_store_u32(st + 1056, 0)
  raw_store_u32(st, 1068, 0)
  0

# ---- Mutexes (WMutex, W_TYPE_MUTEX = 2) ----

fn __sched_as_mutex(v) (i64) i64
  if !__wv_is_obj?(v) || (v & 15) != 0 || raw_load_u8(v & -16, 0) != 2
    w_raise_cstr_msg("TypeError: expected Mutex")
  v & -16

fn __sched_mutex_owned_by_current?(mutex, self_g) (i64, i64) i64
  if raw_load_u8(mutex, 1) == 0
    return 0
  msz = __sched_mutex_size(0)
  if self_g != 0
    return (raw_load_u8(mutex, 2) != 0 && (raw_load_u64(mutex, 16 + msz) ## i64) == self_g) ? 1 : 0
  if raw_load_u8(mutex, 2) != 0
    return 0
  __sched_sext32(ccall_nobox("pthread_equal", raw_load_u64(mutex, 8 + msz) ## i64, pthread_self_raw(0))) != 0 ? 1 : 0

fn __sched_mutex_track_thread(mutex) (i64) i64
  tls = __sched_tls_get(0)
  msz = __sched_mutex_size(0)
  raw_store_u64(mutex, 24 + msz, raw_load_u64(tls, 0))
  raw_store_u64(tls, 0, mutex ## u64)
  0

fn __sched_mutex_untrack_thread(mutex) (i64) i64
  tls = __sched_tls_get(0)
  msz = __sched_mutex_size(0)
  cur = raw_load_u64(tls, 0) ## i64
  prev = 0 ## i64
  while cur != 0
    nxt = raw_load_u64(cur, 24 + msz) ## i64
    if cur == mutex
      if prev != 0
        raw_store_u64(prev, 24 + msz, nxt ## u64)
      else
        raw_store_u64(tls, 0, nxt ## u64)
      raw_store_u64(mutex, 24 + msz, 0)
      return 0
    prev = cur
    cur = nxt
  0

fn __sched_mutex_take(mutex, self_g) (i64, i64) i64
  msz = __sched_mutex_size(0)
  raw_store_u8(mutex, 1, 1)
  raw_store_u8(mutex, 2, (self_g != 0 ? 1 : 0) ## u8)
  raw_store_u64(mutex, 16 + msz, self_g ## u64)
  if self_g == 0
    raw_store_u64(mutex, 8 + msz, pthread_self_raw(0) ## u64)
    __sched_mutex_track_thread(mutex)
  0

fn __sched_mutex_pause(self_g) (i64) i64
  Tungsten.noinline!
  if self_g != 0
    w_goroutine_yield()
    return 0
  st = __sched_state_get(0)
  if raw_atomic_load_u32(st + 1056) == 0
    save_buf = stack_alloc(48)
    memset(save_buf, 0, 48)
    if __sched_run_one(st, save_buf) != 0
      return 0
  if raw_atomic_load_u32(__ll_gc_safepoint_addr()) != 0
    w_gc_safepoint_slow()
  ccall_nobox("sched_yield")
  0

fn w_mutex_new() i64
  Tungsten.export!("w_mutex_new")
  mutex = calloc(1, 96) ## i64
  if mutex == 0
    w_raise_cstr_msg("RuntimeError: Mutex allocation failed")
  raw_store_u8(mutex, 0, 2)
  if pthread_mutex_init(mutex + 8, 0) != 0
    free(mutex)
    w_raise_cstr_msg("RuntimeError: Mutex initialization failed")
  mutex

fn w_mutex_lock(value) (i64) i64
  Tungsten.export!("w_mutex_lock")
  mutex = __sched_as_mutex(value)
  self_g = w_rt_get_g_current()
  while true
    pthread_mutex_lock(mutex + 8)
    if raw_load_u8(mutex, 1) == 0
      __sched_mutex_take(mutex, self_g)
      pthread_mutex_unlock(mutex + 8)
      return value
    if __sched_mutex_owned_by_current?(mutex, self_g) != 0
      pthread_mutex_unlock(mutex + 8)
      w_raise_cstr_msg("RuntimeError: Mutex is not reentrant")
    pthread_mutex_unlock(mutex + 8)
    __sched_mutex_pause(self_g)
  value

fn w_mutex_try_lock(value) (i64) i64
  Tungsten.export!("w_mutex_try_lock")
  mutex = __sched_as_mutex(value)
  self_g = w_rt_get_g_current()
  pthread_mutex_lock(mutex + 8)
  if raw_load_u8(mutex, 1) != 0
    pthread_mutex_unlock(mutex + 8)
    return 1
  __sched_mutex_take(mutex, self_g)
  pthread_mutex_unlock(mutex + 8)
  2

fn w_mutex_unlock(value) (i64) i64
  Tungsten.export!("w_mutex_unlock")
  mutex = __sched_as_mutex(value)
  self_g = w_rt_get_g_current()
  pthread_mutex_lock(mutex + 8)
  if raw_load_u8(mutex, 1) == 0
    pthread_mutex_unlock(mutex + 8)
    w_raise_cstr_msg("RuntimeError: unlock of unlocked Mutex")
  if __sched_mutex_owned_by_current?(mutex, self_g) == 0
    pthread_mutex_unlock(mutex + 8)
    w_raise_cstr_msg("RuntimeError: Mutex unlocked by non-owner")
  if raw_load_u8(mutex, 2) == 0
    __sched_mutex_untrack_thread(mutex)
  msz = __sched_mutex_size(0)
  raw_store_u8(mutex, 1, 0)
  raw_store_u8(mutex, 2, 0)
  raw_store_u64(mutex, 16 + msz, 0)
  pthread_mutex_unlock(mutex + 8)
  value

fn w_mutex_locked(value) (i64) i64
  Tungsten.export!("w_mutex_locked")
  mutex = __sched_as_mutex(value)
  pthread_mutex_lock(mutex + 8)
  locked = raw_load_u8(mutex, 1) != 0 ? 2 : 1
  pthread_mutex_unlock(mutex + 8)
  locked

# ---- Channels (WChan, W_TYPE_CHANNEL = 4) ----

fn __sched_as_chan(v) (i64) i64
  if !__wv_is_obj?(v) || (v & 15) != 0 || raw_load_u8(v & -16, 0) != 4
    w_raise_cstr_msg("TypeError: expected Channel")
  v & -16

fn __sched_chan_lock(ch) (i64) i64
  if w_rt_get_slab_needs_lock() != 0
    pthread_mutex_lock(ch + 88)
  0

fn __sched_chan_unlock(ch) (i64) i64
  if w_rt_get_slab_needs_lock() != 0
    pthread_mutex_unlock(ch + 88)
  0

fn __sched_chan_wake_locked(ch) (i64) i64
  msz = __sched_mutex_size(0)
  if (raw_load_u64(ch, 136 + msz) ## i64) > 0
    pthread_cond_broadcast(ch + 88 + msz)
  0

fn __sched_chan_native_sleep(ch, deadline_ns) (i64, i64) i64
  if w_rt_get_slab_needs_lock() == 0 || w_rt_get_g_current() != 0
    return 0
  st = __sched_state_get(0)
  cap_ns = raw_atomic_load_u32(st + 1056) != 0 ? 100_000_000 : 1_000_000
  wait_ns = cap_ns
  if deadline_ns != 0x7FFF_FFFF_FFFF_FFFF
    left = deadline_ns - (ccall_nobox("__w_clock_ns_raw") ## i64)
    if left <= 0
      return 1
    if left < wait_ns
      wait_ns = left
  msz = __sched_mutex_size(0)
  gc_blk = __rt_gc_blocking_enter()
  cancel = __rt_cancel_hold()
  pthread_mutex_lock(ch + 88)
  if raw_load_u64(ch, 24) == 0 && raw_load_u8(ch, 1) == 0
    raw_store_u64(ch, 136 + msz, raw_load_u64(ch, 136 + msz) + 1)
    __sched_cond_timedwait_rel(ch + 88 + msz, ch + 88, wait_ns)
    raw_store_u64(ch, 136 + msz, raw_load_u64(ch, 136 + msz) - 1)
  pthread_mutex_unlock(ch + 88)
  __rt_cancel_release(cancel)
  ccall_nobox("pthread_testcancel")
  __rt_gc_blocking_leave(gc_blk)
  1

fn __sched_chan_allocate(cap, unbounded) (i64, i64) i64
  ch = calloc(1, 208) ## i64
  if ch == 0
    w_raise_cstr_msg("RuntimeError: Channel allocation failed")
  msz = __sched_mutex_size(0)
  raw_store_u8(ch, 0, 4)
  raw_store_u8(ch, 2, (unbounded != 0 ? 1 : 0) ## u8)
  raw_store_u64(ch, 16, cap ## u64)
  pthread_mutex_init(ch + 88, 0)
  pthread_cond_init(ch + 88 + msz, 0)
  slots = cap > 0 ? cap : 1
  buf = calloc(slots, 8) ## i64
  if buf == 0
    pthread_cond_destroy(ch + 88 + msz)
    pthread_mutex_destroy(ch + 88)
    free(ch)
    w_raise_cstr_msg("RuntimeError: Channel buffer allocation failed")
  raw_store_u64(ch, 8, buf ## u64)
  st = __sched_state_get(0)
  cn = calloc(1, 16) ## i64
  if cn != 0
    raw_store_u64(cn, 0, ch ## u64)
    pthread_mutex_lock(st + 1192)
    raw_store_u64(cn, 8, raw_load_u64(st, 1256))
    raw_store_u64(st, 1256, cn ## u64)
    pthread_mutex_unlock(st + 1192)
  ch

fn w_chan_new(capacity_wv) (i64) i64
  Tungsten.export!("w_chan_new")
  if !__wv_is_int?(capacity_wv)
    w_raise_cstr_msg("TypeError: Channel capacity must be an Integer")
  cap = __wv_as_int(capacity_wv)
  if cap < 0
    w_raise_cstr_msg("ArgumentError: Channel capacity must be non-negative")
  __sched_chan_allocate(cap, 0)

fn w_chan_new_unbounded() i64
  Tungsten.export!("w_chan_new_unbounded")
  __sched_chan_allocate(8, 1)

fn __sched_chan_grow_unbounded(ch) (i64) i64
  cap = raw_load_u64(ch, 16) ## i64
  if cap > 0x07FF_FFFF_FFFF_FFFF
    return 0
  ncap = cap << 1
  nbuf = malloc(ncap << 3) ## i64
  if nbuf == 0
    return 0
  cnt = raw_load_u64(ch, 24) ## i64
  obuf = raw_load_u64(ch, 8) ## i64
  if cnt > 0
    head = raw_load_u64(ch, 32) ## i64
    first = cap - head
    if first > cnt
      first = cnt
    memcpy(nbuf, obuf + (head << 3), first << 3)
    if cnt > first
      memcpy(nbuf + (first << 3), obuf, (cnt - first) << 3)
  free(obuf)
  raw_store_u64(ch, 8, nbuf ## u64)
  raw_store_u64(ch, 16, ncap ## u64)
  raw_store_u64(ch, 32, 0)
  raw_store_u64(ch, 40, cnt ## u64)
  1

fn __sched_chan_idle_sleep(s) (i64) i64
  if s < 16
    if raw_atomic_load_u32(__ll_gc_safepoint_addr()) != 0
      w_gc_safepoint_slow()
    ccall_nobox("sched_yield")
    return 0
  k = s - 16
  us = k >= 7 ? 1000 : (10 << k)
  if us > 1000
    us = 1000
  gc_blk = __rt_gc_blocking_enter()
  __sched_nanosleep_ns(0, us * 1000)
  __rt_gc_blocking_leave(gc_blk)
  0

fn __sched_chan_pause_spin(spin_in) (i64) i64
  Tungsten.noinline!
  if w_rt_get_g_current() != 0
    w_goroutine_yield()
    return spin_in
  st = __sched_state_get(0)
  if raw_atomic_load_u32(st + 1056) == 0
    save_buf = stack_alloc(48)
    memset(save_buf, 0, 48)
    if __sched_run_one(st, save_buf) != 0
      return 0
  __sched_chan_idle_sleep(spin_in)
  spin_in + 1

fn __sched_chan_sender_pause(ch, ticket, spin_in) (i64, i64, i64) i64
  Tungsten.noinline!
  if w_rt_get_g_current() != 0
    w_goroutine_yield()
    return spin_in
  st = __sched_state_get(0)
  if raw_atomic_load_u32(st + 1056) == 0
    save_buf = stack_alloc(48)
    memset(save_buf, 0, 48)
    if __sched_run_one(st, save_buf) != 0
      return 0
  k = 0
  while k < 4096
    if (raw_atomic_load_u32(ch) & 0xFF00) != 0
      return 0
    if ticket != 0
      if raw_atomic_load_u64(ch + 56) >= (ticket ## u64)
        return 0
    elsif raw_load_u64(ch, 16) == 0
      if raw_atomic_load_u64(ch + 24) == 0
        return 0
    else
      if raw_atomic_load_u64(ch + 24) < raw_load_u64(ch, 16)
        return 0
    __sched_cpu_relax(0)
    k += 1
  __sched_chan_idle_sleep(spin_in)
  spin_in + 1

fn __sched_chan_receiver_wait_core(ch, spin_in) (i64, i64) i64
  Tungsten.noinline!
  if w_rt_get_g_current() != 0
    w_goroutine_yield()
    return spin_in
  st = __sched_state_get(0)
  if raw_atomic_load_u32(st + 1056) == 0
    save_buf = stack_alloc(48)
    memset(save_buf, 0, 48)
    if __sched_run_one(st, save_buf) != 0
      return 0
  spins = spin_in >= 16 ? 0 : 4096
  k = 0
  while k < spins
    if (raw_atomic_load_u64(ch + 24) ## i64) > 0 || (raw_atomic_load_u32(ch) & 0xFF00) != 0
      return 0
    __sched_cpu_relax(0)
    k += 1
  __sched_chan_idle_sleep(spin_in)
  spin_in + 1

fn __sched_chan_receiver_pause(ch, spin_in) (i64, i64) i64
  Tungsten.noinline!
  if raw_load_u64(ch, 16) != 0
    return __sched_chan_receiver_wait_core(ch, spin_in)
  __sched_chan_lock(ch)
  raw_store_u64(ch, 64, raw_load_u64(ch, 64) + 1)
  __sched_chan_unlock(ch)
  out_spin = spin_in
  if w_rt_get_g_current() != 0
    w_goroutine_yield()
  else
    # A thread killed in the wait must withdraw the receiver it advertised, or
    # try_send hands a value to nobody. A goroutine can move to another thread
    # while it waits, so only a native receiver leaves a note.
    tls = __sched_tls_get(0)
    raw_store_u64(tls, 400, ch ## u64)
    out_spin = __sched_chan_receiver_wait_core(ch, spin_in)
    raw_store_u64(tls, 400, 0)
  __sched_chan_receiver_left(ch)
  out_spin

fn __sched_chan_receiver_left(ch) (i64) i64
  __sched_chan_lock(ch)
  rw = raw_load_u64(ch, 64) ## i64
  if rw > 0
    raw_store_u64(ch, 64, (rw - 1) ## u64)
  __sched_chan_unlock(ch)
  0

fn __sched_chan_timeout_deadline(milliseconds) (i64) i64
  if !__wv_is_int?(milliseconds) || __wv_as_int(milliseconds) < 0
    w_raise_cstr_msg("ArgumentError: Channel timeout must be a non-negative Integer in milliseconds")
  ms = __wv_as_int(milliseconds)
  now = ccall_nobox("__w_clock_ns_raw") ## i64
  if ms > (0x7FFF_FFFF_FFFF_FFFF - now) / 1_000_000
    return 0x7FFF_FFFF_FFFF_FFFF
  now + ms * 1_000_000

fn __sched_chan_pair_result(v0, v1) (i64, i64) i64
  tls = __sched_tls_get(0)
  wv = raw_load_u64(tls, 96) ## i64
  if wv == 0
    wv = w_array_new_inline(65, 2)
    raw_store_u64(tls, 96, wv ## u64)
    if ccall_nobox("__rt_gc_track_active") != 0
      ccall_nobox("w_gc_register_reuse_slot_slow", tls + 96)
  am = WArrayMetaView.at(__wv_arr_ptr(wv))
  slots = am$slots ## i64
  ptr_store_u64(slots, 0, v0 ## u64)
  ptr_store_u64(slots, 8, v1 ## u64)
  am$size = 2
  wv

fn __sched_chan_take_locked(ch, out_slot) (i64, i64) i64
  cnt = raw_load_u64(ch, 24) ## i64
  if cnt <= 0
    return 0
  buf = raw_load_u64(ch, 8) ## i64
  head = raw_load_u64(ch, 32) ## i64
  ptr_store_u64(out_slot, 0, ptr_load_u64(buf, head << 3))
  cap = raw_load_u64(ch, 16) ## i64
  if cap == 0
    raw_store_u64(ch, 24, 0)
    raw_store_u64(ch, 56, raw_load_u64(ch, 48))
    raw_store_u8(ch, 3, 0)
  else
    nxt = head + 1
    raw_store_u64(ch, 32, (nxt == cap ? 0 : nxt) ## u64)
    raw_store_u64(ch, 24, (cnt - 1) ## u64)
  1

fn __sched_chan_try_send_status(channel, val) (i64, i64) i64
  ch = __sched_as_chan(channel)
  __sched_chan_lock(ch)
  if raw_load_u8(ch, 1) != 0
    __sched_chan_unlock(ch)
    return -1
  cap = raw_load_u64(ch, 16) ## i64
  cnt = raw_load_u64(ch, 24) ## i64
  if raw_load_u8(ch, 2) != 0
    if cnt == cap && __sched_chan_grow_unbounded(ch) == 0
      __sched_chan_unlock(ch)
      w_raise_cstr_msg("RuntimeError: Channel buffer allocation failed")
    cap = raw_load_u64(ch, 16) ## i64
    tail = raw_load_u64(ch, 40) ## i64
    ptr_store_u64(raw_load_u64(ch, 8) ## i64, tail << 3, val ## u64)
    nxt = tail + 1
    raw_store_u64(ch, 40, (nxt == cap ? 0 : nxt) ## u64)
    raw_store_u64(ch, 24, (cnt + 1) ## u64)
    __sched_chan_wake_locked(ch)
    __sched_chan_unlock(ch)
    return 1
  if cap == 0
    if (raw_load_u64(ch, 64) ## i64) <= 0 || cnt != 0
      __sched_chan_unlock(ch)
      return 0
    ptr_store_u64(raw_load_u64(ch, 8) ## i64, 0, val ## u64)
    raw_store_u64(ch, 24, 1)
    __sched_chan_wake_locked(ch)
    raw_store_u64(ch, 48, raw_load_u64(ch, 48) + 1)
    raw_store_u8(ch, 3, 1)
    __sched_chan_unlock(ch)
    return 1
  if cnt >= cap
    __sched_chan_unlock(ch)
    return 0
  tail2 = raw_load_u64(ch, 40) ## i64
  ptr_store_u64(raw_load_u64(ch, 8) ## i64, tail2 << 3, val ## u64)
  nxt2 = tail2 + 1
  raw_store_u64(ch, 40, (nxt2 == cap ? 0 : nxt2) ## u64)
  raw_store_u64(ch, 24, (cnt + 1) ## u64)
  __sched_chan_wake_locked(ch)
  __sched_chan_unlock(ch)
  1

fn w_chan_try_send(channel, val) (i64, i64) i64
  Tungsten.export!("w_chan_try_send")
  st = __sched_chan_try_send_status(channel, val)
  if st == -1
    w_raise_cstr_msg("RuntimeError: send on closed channel")
  st == 1 ? 2 : 1

fn w_chan_try_send_result(channel, val) (i64, i64) i64
  Tungsten.export!("w_chan_try_send_result")
  __wv_box_int(__sched_chan_try_send_status(channel, val))

fn w_chan_send_timeout(channel, val, milliseconds) (i64, i64, i64) i64
  Tungsten.export!("w_chan_send_timeout")
  deadline = __sched_chan_timeout_deadline(milliseconds)
  spin = 0
  while true
    if w_chan_try_send(channel, val) == 2
      return 2
    if (ccall_nobox("__w_clock_ns_raw") ## i64) >= deadline
      return 1
    spin = __sched_chan_pause_spin(spin)
  1

fn w_chan_send(channel, val) (i64, i64) i64
  Tungsten.export!("w_chan_send")
  ch = __sched_as_chan(channel)
  __sched_chan_lock(ch)
  if raw_load_u8(ch, 1) != 0
    __sched_chan_unlock(ch)
    w_raise_cstr_msg("RuntimeError: send on closed channel")
  cap = raw_load_u64(ch, 16) ## i64
  cnt = raw_load_u64(ch, 24) ## i64
  if cap > 0 && cnt < cap
    tail = raw_load_u64(ch, 40) ## i64
    ptr_store_u64(raw_load_u64(ch, 8) ## i64, tail << 3, val ## u64)
    nxt = tail + 1
    raw_store_u64(ch, 40, (nxt == cap ? 0 : nxt) ## u64)
    raw_store_u64(ch, 24, (cnt + 1) ## u64)
    __sched_chan_wake_locked(ch)
    __sched_chan_unlock(ch)
    return 0
  if raw_load_u8(ch, 2) != 0
    if cnt == cap && __sched_chan_grow_unbounded(ch) == 0
      __sched_chan_unlock(ch)
      w_raise_cstr_msg("RuntimeError: Channel buffer allocation failed")
    cap = raw_load_u64(ch, 16) ## i64
    tail2 = raw_load_u64(ch, 40) ## i64
    ptr_store_u64(raw_load_u64(ch, 8) ## i64, tail2 << 3, val ## u64)
    nxt2 = tail2 + 1
    raw_store_u64(ch, 40, (nxt2 == cap ? 0 : nxt2) ## u64)
    raw_store_u64(ch, 24, (cnt + 1) ## u64)
    __sched_chan_wake_locked(ch)
    __sched_chan_unlock(ch)
    return 0
  if cap == 0
    ticket = 0 ## i64
    spin = 0
    while ticket == 0
      if raw_load_u8(ch, 1) != 0
        __sched_chan_unlock(ch)
        w_raise_cstr_msg("RuntimeError: send on closed channel")
      if raw_load_u64(ch, 24) == 0
        ptr_store_u64(raw_load_u64(ch, 8) ## i64, 0, val ## u64)
        raw_store_u64(ch, 24, 1)
        __sched_chan_wake_locked(ch)
        raw_store_u8(ch, 3, 0)
        ticket = (raw_load_u64(ch, 48) ## i64) + 1
        raw_store_u64(ch, 48, ticket ## u64)
        __sched_chan_unlock(ch)
        break
      __sched_chan_unlock(ch)
      spin = __sched_chan_sender_pause(ch, 0, spin)
      __sched_chan_lock(ch)
    spin = 0
    while true
      __sched_chan_lock(ch)
      if raw_load_u64(ch, 56) >= (ticket ## u64)
        __sched_chan_unlock(ch)
        return 0
      if raw_load_u8(ch, 1) != 0
        __sched_chan_unlock(ch)
        w_raise_cstr_msg("RuntimeError: send on closed channel")
      __sched_chan_unlock(ch)
      spin = __sched_chan_sender_pause(ch, ticket, spin)
  __sched_chan_unlock(ch)
  spin = 0
  while true
    __sched_chan_lock(ch)
    if raw_load_u8(ch, 1) != 0
      __sched_chan_unlock(ch)
      w_raise_cstr_msg("RuntimeError: send on closed channel")
    cap3 = raw_load_u64(ch, 16) ## i64
    cnt3 = raw_load_u64(ch, 24) ## i64
    if cap3 > 0 && cnt3 < cap3
      tail3 = raw_load_u64(ch, 40) ## i64
      ptr_store_u64(raw_load_u64(ch, 8) ## i64, tail3 << 3, val ## u64)
      nxt3 = tail3 + 1
      raw_store_u64(ch, 40, (nxt3 == cap3 ? 0 : nxt3) ## u64)
      raw_store_u64(ch, 24, (cnt3 + 1) ## u64)
      __sched_chan_wake_locked(ch)
      __sched_chan_unlock(ch)
      return 0
    __sched_chan_unlock(ch)
    spin = __sched_chan_sender_pause(ch, 0, spin)
  0

fn __sched_chan_recv_impl(channel, out_slot) (i64, i64) i64
  ch = __sched_as_chan(channel)
  spin = 0
  while true
    __sched_chan_lock(ch)
    if __sched_chan_take_locked(ch, out_slot) != 0
      __sched_chan_unlock(ch)
      return 1
    if raw_load_u8(ch, 1) != 0
      __sched_chan_unlock(ch)
      ptr_store_u64(out_slot, 0, 0 ## u64)
      return 0
    __sched_chan_unlock(ch)
    if raw_load_u64(ch, 16) != 0 && spin > 0 && __sched_chan_native_sleep(ch, 0x7FFF_FFFF_FFFF_FFFF) != 0
      next
    spin = __sched_chan_receiver_pause(ch, spin)
  0

fn w_chan_recv(channel) (i64) i64
  Tungsten.export!("w_chan_recv")
  slot = stack_alloc(8)
  ptr_store_u64(slot, 0, 0 ## u64)
  __sched_chan_recv_impl(channel, slot)
  ptr_load_u64(slot) ## i64

fn w_chan_recv_result(channel) (i64) i64
  Tungsten.export!("w_chan_recv_result")
  slot = stack_alloc(8)
  ptr_store_u64(slot, 0, 0 ## u64)
  recvd = __sched_chan_recv_impl(channel, slot)
  __sched_chan_pair_result(ptr_load_u64(slot) ## i64, recvd != 0 ? 2 : 1)

fn w_chan_try_recv_result(channel) (i64) i64
  Tungsten.export!("w_chan_try_recv_result")
  ch = __sched_as_chan(channel)
  slot = stack_alloc(8)
  ptr_store_u64(slot, 0, 0 ## u64)
  __sched_chan_lock(ch)
  if __sched_chan_take_locked(ch, slot) != 0
    __sched_chan_unlock(ch)
    return __sched_chan_pair_result(ptr_load_u64(slot) ## i64, __wv_box_int(1))
  status = raw_load_u8(ch, 1) != 0 ? -1 : 0
  __sched_chan_unlock(ch)
  __sched_chan_pair_result(0, __wv_box_int(status))

fn w_chan_recv_timeout_result(channel, milliseconds) (i64, i64) i64
  Tungsten.export!("w_chan_recv_timeout_result")
  ch = __sched_as_chan(channel)
  deadline = __sched_chan_timeout_deadline(milliseconds)
  slot = stack_alloc(8)
  ptr_store_u64(slot, 0, 0 ## u64)
  spin = 0
  while true
    __sched_chan_lock(ch)
    if __sched_chan_take_locked(ch, slot) != 0
      __sched_chan_unlock(ch)
      return __sched_chan_pair_result(ptr_load_u64(slot) ## i64, __wv_box_int(1))
    if raw_load_u8(ch, 1) != 0
      __sched_chan_unlock(ch)
      return __sched_chan_pair_result(0, __wv_box_int(-1))
    if (ccall_nobox("__w_clock_ns_raw") ## i64) >= deadline
      __sched_chan_unlock(ch)
      return __sched_chan_pair_result(0, __wv_box_int(0))
    __sched_chan_unlock(ch)
    if raw_load_u64(ch, 16) != 0 && spin > 0 && __sched_chan_native_sleep(ch, deadline) != 0
      next
    spin = __sched_chan_receiver_pause(ch, spin)
  0

fn w_chan_close(channel) (i64) i64
  Tungsten.export!("w_chan_close")
  ch = __sched_as_chan(channel)
  __sched_chan_lock(ch)
  raw_store_u8(ch, 1, 1)
  if raw_load_u64(ch, 16) == 0 && raw_load_u8(ch, 3) == 0
    raw_store_u64(ch, 24, 0)
  __sched_chan_wake_locked(ch)
  __sched_chan_unlock(ch)
  0

# ---- OS Threads, Sleep, & Signals ----

fn __sched_mutex_release_owned_by_current_thread(dummy) (i64) i64
  tls = __sched_tls_get(0)
  mutex = raw_load_u64(tls, 0) ## i64
  raw_store_u64(tls, 0, 0)
  msz = __sched_mutex_size(0)
  self_thr = pthread_self_raw(0)
  while mutex != 0
    nxt = raw_load_u64(mutex, 24 + msz) ## i64
    pthread_mutex_lock(mutex + 8)
    if raw_load_u8(mutex, 1) != 0 && raw_load_u8(mutex, 2) == 0
      owner_thr = raw_load_u64(mutex, 8 + msz) ## i64
      if __sched_sext32(ccall_nobox("pthread_equal", owner_thr, self_thr)) != 0
        raw_store_u8(mutex, 1, 0)
        raw_store_u64(mutex, 16 + msz, 0)
    raw_store_u64(mutex, 24 + msz, 0)
    pthread_mutex_unlock(mutex + 8)
    mutex = nxt
  0

fn __sched_release_local_tls(dummy) (i64) i64
  slot = __ll_sched_tls_slot()
  tls = ptr_load_u64(slot) ## i64
  if tls == 0
    return 0
  re = raw_load_u64(tls, 8) ## i64
  im = raw_load_u64(tls, 16) ## i64
  if re != 0
    free(re)
    raw_store_u64(tls, 8, 0)
  if im != 0
    free(im)
    raw_store_u64(tls, 16, 0)
  raw_store_u64(tls, 24, 0)
  ri = 0
  while ri < 8
    rp = ptr_load_u64(tls, 112 + (ri << 3)) ## i64
    if rp != 0
      free(rp)
      ptr_store_u64(tls, 112 + (ri << 3), 0 ## u64)
    ri += 1
  lpool = raw_load_u64(tls, 48) ## i64
  if lpool != 0
    lcnt = raw_load_u64(tls, 56) ## i64
    if lcnt > 0
      st = __sched_state_get(0)
      pthread_mutex_lock(st + 816)
      garr = raw_load_u64(st, 888) ## i64
      if garr == 0
        garr = calloc(8192, 8) ## i64
        raw_store_u64(st, 888, garr ## u64)
      gcnt = raw_load_u64(st, 880) ## i64
      i = 0
      while i < lcnt && gcnt < 8192
        ptr_store_u64(garr, gcnt << 3, ptr_load_u64(lpool, i << 3))
        gcnt += 1
        i += 1
      raw_store_u64(st, 880, gcnt ## u64)
      pthread_mutex_unlock(st + 816)
    free(lpool)
    raw_store_u64(tls, 48, 0)
    raw_store_u64(tls, 56, 0)
  free(tls)
  ptr_store_u64(slot, 0 ## u64)
  0

fn w_init_parallel() i64
  Tungsten.export!("w_init_parallel", "void")
  0

fn w_thread_register() i64
  Tungsten.export!("w_thread_register", "void")
  if ccall_nobox("__rt_gc_track_active") != 0
    ccall_nobox("w_gc_thread_enter", __sched_frame_addr(0))
  0

fn w_thread_unregister() i64
  Tungsten.export!("w_thread_unregister", "void")
  ccall_nobox("w_gc_thread_leave")
  0

fn __sched_spawned_thread_register(t) (i64) i64
  st = __sched_state_get(0)
  nd = calloc(1, 16) ## i64
  if nd == 0
    return 0
  raw_store_u64(nd, 0, t ## u64)
  pthread_mutex_lock(st + 1280)
  raw_store_u64(nd, 8, raw_load_u64(st, 1344))
  raw_store_u64(st, 1344, nd ## u64)
  pthread_mutex_unlock(st + 1280)
  0

fn __sched_spawned_thread_unlink_locked(st, t) (i64, i64) i64
  prev = 0 ## i64
  cur = raw_load_u64(st, 1344) ## i64
  while cur != 0
    nxt = raw_load_u64(cur, 8) ## i64
    if (raw_load_u64(cur, 0) ## i64) == t
      if prev == 0
        raw_store_u64(st, 1344, nxt ## u64)
      else
        raw_store_u64(prev, 8, nxt ## u64)
      free(cur)
      return 0
    prev = cur
    cur = nxt
  0

fn w_rt_gc_scan_spawned_threads(root_fn, ctx) (i64, i64) i64
  Tungsten.export!("w_rt_gc_scan_spawned_threads", "void(ptr,ptr)")
  st = raw_atomic_load_u64(__ll_sched_state_slot()) ## i64
  if st == 0
    return 0
  pthread_mutex_lock(st + 1280)
  prev = 0 ## i64
  cur = raw_load_u64(st, 1344) ## i64
  while cur != 0
    nxt = raw_load_u64(cur, 8) ## i64
    t = raw_load_u64(cur, 0) ## i64
    alive = raw_atomic_load_u32(t + 24) ## i64
    cl_wv = raw_load_u64(t, 16) ## i64
    joined = raw_load_i32(t, 32) ## i64
    res = raw_load_u64(t, 40) ## i64
    if alive == 0 && cl_wv == 0 && (joined != 0 || res == 0)
      if prev == 0
        raw_store_u64(st, 1344, nxt ## u64)
      else
        raw_store_u64(prev, 8, nxt ## u64)
      free(cur)
      cur = nxt
      next
    if res != 0
      __sched_call_root_fn(root_fn, res, ctx)
    if cl_wv != 0 && __wv_is_closure?(cl_wv)
      cl = cl_wv & -16
      cnt = raw_load_i32(cl, 16) ## i64
      caps = raw_load_u64(cl, 8) ## i64
      if cnt > 0 && caps != 0
        i = 0
        while i < cnt
          __sched_call_root_fn(root_fn, ptr_load_u64(caps, i << 3) ## i64, ctx)
          __sched_call_root_fn(root_fn, ptr_load_u64(caps, (cnt + i) << 3) ## i64, ctx)
          i += 1
    prev = cur
    cur = nxt
  pthread_mutex_unlock(st + 1280)
  0

# Thread#kill cancels the thread, which unwinds past the end of its entry
# function, so a hook runs the epilogue then.
fn __w_sched_thread_entry(t) (i64) i64
  Tungsten.export!("__w_sched_thread_entry", "ptr(ptr)")
  w_rt_clear_exception_stack()
  if ccall_nobox("__rt_gc_track_active") != 0
    ccall_nobox("w_gc_thread_enter", __sched_frame_addr(0))
  hook = stack_alloc(24) ## i64
  __sched_exit_hook_push(hook, t)
  cl = (raw_load_u64(t, 16) ## i64) & -16
  res = __sched_call_closure0(raw_load_u64(cl, 0) ## i64, raw_load_u64(cl, 8) ## i64)
  raw_store_u64(t, 40, res ## u64)
  __sched_exit_hook_pop(hook)
  __w_sched_thread_stopped(t)
  0

fn __w_sched_thread_stopped(t) (i64) i64
  Tungsten.export!("__w_sched_thread_stopped", "void(ptr)")
  Tungsten.noinline!
  tls = ptr_load_u64(__ll_sched_tls_slot()) ## i64
  waiting = tls != 0 ? (raw_load_u64(tls, 400) ## i64) : 0
  if waiting != 0
    raw_store_u64(tls, 400, 0)
    __sched_chan_receiver_left(waiting)
  ccall_nobox("w_gc_thread_leave")
  __sched_mutex_release_owned_by_current_thread(0)
  __sched_release_local_tls(0)
  w_rt_release_thread_tls()
  st = __sched_state_get(0)
  pthread_mutex_lock(st + 1280)
  __sched_thread_release_snapshot(t)
  raw_atomic_store_u32(t + 24, 0)
  if raw_load_u64(t, 40) == 0 || raw_load_i32(t, 32) != 0
    __sched_spawned_thread_unlink_locked(st, t)
  pthread_mutex_unlock(st + 1280)
  0

fn __sched_capture_looks_like_slot?(entry) (i64) i64
  if entry == 0 || (entry & 7) != 0 || (entry ## u64) < 4096
    return 0
  exp = ((entry ## u64) >> 52) & 4095
  (exp == 2047 || exp == 4095) ? 0 : 1

fn __sched_thread_capture_snapshot(closure, captures_are_slots) (i64, i64) i64
  src = closure & -16
  dst = calloc(1, 32) ## i64
  raw_store_u64(dst, 0, raw_load_u64(src, 0))
  count = raw_load_i32(src, 16) ## i64
  raw_store_u32(dst, 16, count ## u32)
  raw_store_u32(dst, 20, raw_load_u32(src, 20))
  raw_store_u32(dst, 24, raw_load_u32(src, 24))
  src_caps = raw_load_u64(src, 8) ## i64
  if count > 0 && src_caps != 0
    storage = calloc(count << 1, 8) ## i64
    caps = storage
    cells = storage + (count << 3)
    i = 0
    while i < count
      entry = ptr_load_u64(src_caps, i << 3) ## i64
      if captures_are_slots != 0 || __sched_capture_looks_like_slot?(entry) != 0
        ptr_store_u64(cells, i << 3, ptr_load_u64(entry, 0))
        ptr_store_u64(caps, i << 3, (cells + (i << 3)) ## u64)
      else
        ptr_store_u64(caps, i << 3, entry ## u64)
        ptr_store_u64(cells, i << 3, 0 ## u64)
      i += 1
    raw_store_u64(dst, 8, caps ## u64)
  dst | 6

fn __sched_thread_release_snapshot(t) (i64) i64
  cl_wv = raw_load_u64(t, 16) ## i64
  if cl_wv == 0 || !__wv_is_closure?(cl_wv)
    return 0
  cl = cl_wv & -16
  if raw_load_i32(cl, 16) > 0
    caps = raw_load_u64(cl, 8) ## i64
    if caps != 0
      free(caps)
  free(cl)
  raw_store_u64(t, 16, 0)
  0

fn __sched_thread_spawn_impl(closure, captures_are_slots) (i64, i64) i64
  if !__wv_is_closure?(closure)
    w_raise_cstr_msg("TypeError: Thread.new requires a closure")
  w_rt_enable_slab_lock()
  t = calloc(1, 48) ## i64
  raw_store_u8(t, 0, 1)
  raw_store_u64(t, 16, __sched_thread_capture_snapshot(closure, captures_are_slots) ## u64)
  raw_atomic_store_u32(t + 24, 1)
  raw_atomic_store_u32(t + 28, 0)
  raw_store_u32(t, 32, 0)
  raw_store_u64(t, 40, 0)
  __sched_spawned_thread_register(t)
  if pthread_create(t + 8, 0, __sched_thread_entry_addr(0), t) != 0
    st = __sched_state_get(0)
    pthread_mutex_lock(st + 1280)
    __sched_spawned_thread_unlink_locked(st, t)
    __sched_thread_release_snapshot(t)
    pthread_mutex_unlock(st + 1280)
    free(t)
    w_raise_cstr_msg("RuntimeError: Thread.new: pthread_create failed")
  t

fn w_thread_spawn(closure) (i64) i64
  Tungsten.export!("w_thread_spawn")
  __sched_thread_spawn_impl(closure, 0)

fn w_thread_spawn_slots(closure) (i64) i64
  Tungsten.export!("w_thread_spawn_slots")
  __sched_thread_spawn_impl(closure, 1)

fn __sched_is_thread?(v) (i64) bool
  Tungsten.alwaysinline!
  __wv_is_obj?(v) && (v & 15) == 0 && raw_load_u8(v & -16, 0) == 1

fn w_thread_join(thread) (i64) i64
  Tungsten.export!("w_thread_join")
  if !__sched_is_thread?(thread)
    w_raise_cstr_msg("TypeError: Thread.join requires a thread")
  t = thread & -16
  if raw_load_i32(t, 32) == 0
    gc_blk = __rt_gc_blocking_enter()
    pthread_join(raw_load_u64(t, 8) ## i64, 0)
    __rt_gc_blocking_leave(gc_blk)
    st = __sched_state_get(0)
    pthread_mutex_lock(st + 1280)
    raw_store_u32(t, 32, 1)
    __sched_thread_release_snapshot(t)
    __sched_spawned_thread_unlink_locked(st, t)
    pthread_mutex_unlock(st + 1280)
  raw_load_u64(t, 40) ## i64

fn w_thread_join_release(thread) (i64) i64
  Tungsten.export!("w_thread_join_release")
  res = w_thread_join(thread)
  t = thread & -16
  st = __sched_state_get(0)
  pthread_mutex_lock(st + 1280)
  __sched_spawned_thread_unlink_locked(st, t)
  pthread_mutex_unlock(st + 1280)
  free(t)
  res

fn w_thread_join_timeout(thread, ms) (i64, i64) i64
  Tungsten.export!("w_thread_join_timeout")
  if !__sched_is_thread?(thread)
    w_raise_cstr_msg("TypeError: Thread.join requires a thread")
  t = thread & -16
  sc = stack_alloc(48)
  clk = __sched_clock_monotonic(0)
  ccall_nobox("clock_gettime", clk, sc)
  start_sec = ptr_load_u64(sc, 0) ## i64
  start_ns = ptr_load_u64(sc, 8) ## i64
  interval = 1 ## i64
  while raw_atomic_load_u32(t + 24) != 0 && ms > 0
    ccall_nobox("clock_gettime", clk, sc + 16)
    elapsed_ns = ((ptr_load_u64(sc, 16) ## i64) - start_sec) * 1_000_000_000 + (ptr_load_u64(sc, 24) ## i64) - start_ns
    elapsed_ms = elapsed_ns / 1_000_000
    if elapsed_ms >= ms
      break
    rem_ms = ms - elapsed_ms
    sleep_ns = interval * 1_000_000
    if rem_ms <= interval
      sleep_ns = rem_ms * 1_000_000 - (elapsed_ns % 1_000_000)
    if sleep_ns > 0
      ptr_store_u64(sc, 32, 0 ## u64)
      ptr_store_u64(sc, 40, sleep_ns ## u64)
      gc_blk = __rt_gc_blocking_enter()
      nanosleep(sc + 32, 0)
      __rt_gc_blocking_leave(gc_blk)
    if interval < 10
      interval += 1
  if raw_atomic_load_u32(t + 24) != 0
    return 1
  if raw_load_i32(t, 32) == 0
    gc_blk2 = __rt_gc_blocking_enter()
    pthread_join(raw_load_u64(t, 8) ## i64, 0)
    __rt_gc_blocking_leave(gc_blk2)
    st = __sched_state_get(0)
    pthread_mutex_lock(st + 1280)
    raw_store_u32(t, 32, 1)
    __sched_thread_release_snapshot(t)
    __sched_spawned_thread_unlink_locked(st, t)
    pthread_mutex_unlock(st + 1280)
  2

fn __sched_sleep_ns_blocking(sec, nsec) (i64, i64) i64
  gc_blk = __rt_gc_blocking_enter()
  __sched_nanosleep_ns(sec, nsec)
  __rt_gc_blocking_leave(gc_blk)
  0

fn w_thread_sleep_ms(ms) (i64) i64
  Tungsten.export!("w_thread_sleep_ms")
  m = ms < 0 ? 0 : ms
  __sched_sleep_ns_blocking(m / 1000, (m % 1000) * 1_000_000)

fn __w_sleep(duration) (i64) i64
  Tungsten.export!("__w_sleep")
  if duration == 0
    gc_blk = __rt_gc_blocking_enter()
    while true
      ccall_nobox("pause")
    __rt_gc_blocking_leave(gc_blk)
  if __wv_is_int?(duration)
    s = __wv_as_int(duration)
    if s > 0
      __sched_sleep_ns_blocking(s, 0)
    return duration
  secs = w_num_to_f64(duration)
  if secs > ~0.0
    whole = secs ## i64
    nsec = ((secs - (whole ## f64)) * ~1_000_000_000.0) ## i64
    if nsec < 0
      nsec = 0
    if nsec > 999_999_999
      nsec = 999_999_999
    __sched_sleep_ns_blocking(whole, nsec)
  duration

fn __w_sleep_ms(milliseconds) (i64) i64
  Tungsten.export!("__w_sleep_ms")
  m = milliseconds < 0 ? 0 : milliseconds
  __sched_sleep_ns_blocking(m / 1000, (m % 1000) * 1_000_000)

fn w_thread_alive(thread) (i64) i64
  Tungsten.export!("w_thread_alive")
  if !__sched_is_thread?(thread)
    w_raise_cstr_msg("TypeError: Thread.alive? requires a thread")
  raw_atomic_load_u32((thread & -16) + 24) != 0 ? 2 : 1

fn w_thread_kill(thread) (i64) i64
  Tungsten.export!("w_thread_kill")
  if !__sched_is_thread?(thread)
    w_raise_cstr_msg("TypeError: Thread.kill requires a thread")
  t = thread & -16
  raw_atomic_store_u32(t + 28, 1)
  ccall_nobox("pthread_cancel", raw_load_u64(t, 8) ## i64)
  0

fn __w_sched_sig_trampoline(signum_raw) (i64) i64
  Tungsten.export!("__w_sched_sig_trampoline", "void(i32)")
  signum = __sched_sext32(signum_raw)
  st = __sched_state_get(0)
  if st != 0 && signum >= 0 && signum < 32
    cl_wv = raw_load_u64(st, 72 + (signum << 3)) ## i64
    if cl_wv != 0
      cl = cl_wv & -16
      __sched_call_closure0(raw_load_u64(cl, 0) ## i64, raw_load_u64(cl, 8) ## i64)
  0

fn __w_sched_interrupt_latch(signum_raw) (i64) i64
  Tungsten.export!("__w_sched_interrupt_latch", "void(i32)")
  st = __sched_state_get(0)
  if st != 0
    prev = raw_atomic_fetch_add_u64(st + 328, 1 ## u64) ## i64
    if prev + 1 >= 2
      ccall_nobox("_exit", 130 ## i64)
  0

fn __w_trap_interrupts() i64
  Tungsten.export!("__w_trap_interrupts")
  __sched_state_get(0)
  h = __sched_interrupt_latch_addr(0)
  w_rt_install_sig_handler(2, h, 1)
  w_rt_install_sig_handler(15, h, 1)
  2

fn __w_interrupted() i64
  Tungsten.export!("__w_interrupted")
  st = __sched_state_get(0)
  cnt = st != 0 ? (raw_atomic_load_u64(st + 328) ## i64) : 0
  w_int(cnt)

fn w_signal_trap(sig_raw, closure) (i64, i64) i64
  Tungsten.export!("w_signal_trap")
  signum = __sched_sext32(sig_raw)
  if signum < 0 || signum >= 32
    w_raise_cstr_msg("ArgumentError: Signal.trap: invalid signal number")
  st = __sched_state_get(0)
  raw_store_u64(st, 72 + (signum << 3), closure ## u64)
  w_rt_install_sig_handler(signum, __sched_sig_trampoline_addr(0), 1)
  0

# ---- Atomics (WAtomic, W_SUBTAG_ATOMIC = 1) & Array Element Atomics ----

fn __sched_as_atomic(v) (i64) i64
  if !__wv_is_obj?(v) || (v & 15) != 1
    w_raise_cstr_msg("TypeError: expected Atomic")
  v & -16

fn __sched_is_int_any?(v) (i64) bool
  __wv_is_int?(v) || __wv_is_bigint?(v)

fn w_atomic_new(initial) (i64) i64
  Tungsten.export!("w_atomic_new")
  if !__sched_is_int_any?(initial)
    w_raise_cstr_msg("TypeError: Atomic.new expects an Integer")
  a = calloc(1, 16) ## i64
  raw_atomic_store_u64(a, w_numeric_to_i64(initial) ## u64)
  a | 1

fn w_atomic_get(a) (i64) i64
  Tungsten.export!("w_atomic_get")
  w_int(raw_atomic_load_u64(__sched_as_atomic(a)) ## i64)

fn w_atomic_set(a, val) (i64, i64) i64
  Tungsten.export!("w_atomic_set")
  if !__sched_is_int_any?(val)
    w_raise_cstr_msg("TypeError: Atomic.store expects an Integer")
  raw_atomic_store_u64(__sched_as_atomic(a), w_numeric_to_i64(val) ## u64)
  val

fn w_atomic_exchange(a, val) (i64, i64) i64
  Tungsten.export!("w_atomic_exchange")
  if !__sched_is_int_any?(val)
    w_raise_cstr_msg("TypeError: Atomic.exchange expects an Integer")
  w_int(__sched_atomic_xchg_i64(__sched_as_atomic(a), w_numeric_to_i64(val)))

fn w_atomic_add(a, delta) (i64, i64) i64
  Tungsten.export!("w_atomic_add")
  if !__sched_is_int_any?(delta)
    w_raise_cstr_msg("TypeError: Atomic.fetch_add expects an Integer")
  w_int(raw_atomic_fetch_add_u64(__sched_as_atomic(a), w_numeric_to_i64(delta) ## u64) ## i64)

fn w_atomic_fetch_sub(a, delta) (i64, i64) i64
  Tungsten.export!("w_atomic_fetch_sub")
  if !__sched_is_int_any?(delta)
    w_raise_cstr_msg("TypeError: Atomic.fetch_sub expects an Integer")
  w_int(raw_atomic_fetch_add_u64(__sched_as_atomic(a), (0 - w_numeric_to_i64(delta)) ## u64) ## i64)

fn w_atomic_add_raw(a, delta) (i64, i64) i64
  Tungsten.export!("w_atomic_add_raw")
  raw_atomic_fetch_add_u64(__sched_as_atomic(a), delta ## u64)
  0

fn w_atomic_cas(a, expected, desired) (i64, i64, i64) i64
  Tungsten.export!("w_atomic_cas")
  if !__sched_is_int_any?(expected) || !__sched_is_int_any?(desired)
    w_raise_cstr_msg("TypeError: Atomic.compare_exchange expects Integer values")
  raw_atomic_cas_u64(__sched_as_atomic(a), w_numeric_to_i64(expected) ## u64, w_numeric_to_i64(desired) ## u64) != 0 ? 2 : 1

fn w_atomic_increment(a) (i64) i64
  Tungsten.export!("w_atomic_increment")
  w_int((raw_atomic_fetch_add_u64(__sched_as_atomic(a), 1 ## u64) ## i64) + 1)

fn w_atomic_decrement(a) (i64) i64
  Tungsten.export!("w_atomic_decrement")
  w_int((raw_atomic_fetch_add_u64(__sched_as_atomic(a), 0xFFFF_FFFF_FFFF_FFFF) ## i64) - 1)

fn __sched_i64_slot_addr(arr_val, idx_val) (i64, i64) i64
  am = WArrayMetaView.at(__wv_arr_ptr(arr_val))
  (am$slots ## i64) + (((am$start ## i64) + __wv_as_int(idx_val)) << 3)

fn __w_arr_load_acq(arr_val, idx_val) (i64, i64) i64
  Tungsten.export!("__w_arr_load_acq")
  w_int(raw_atomic_load_u64(__sched_i64_slot_addr(arr_val, idx_val)) ## i64)

fn __w_arr_store_rel(arr_val, idx_val, v) (i64, i64, i64) i64
  Tungsten.export!("__w_arr_store_rel")
  raw_atomic_store_u64(__sched_i64_slot_addr(arr_val, idx_val), __wv_as_int(v) ## u64)
  0

fn __w_arr_fetch_add(arr_val, idx_val, delta) (i64, i64, i64) i64
  Tungsten.export!("__w_arr_fetch_add")
  w_int(raw_atomic_fetch_add_u64(__sched_i64_slot_addr(arr_val, idx_val), __wv_as_int(delta) ## u64) ## i64)

fn __w_arr_compare_exchange(arr_val, idx_val, expected_val, desired_val) (i64, i64, i64, i64) i64
  Tungsten.export!("__w_arr_compare_exchange")
  ok = raw_atomic_cas_u64(__sched_i64_slot_addr(arr_val, idx_val), __wv_as_int(expected_val) ## u64, __wv_as_int(desired_val) ## u64) != 0 ? 1 : 0
  __wv_box_int(ok)

fn __w_arr_try_inc_below(arr_val, idx_val, limit_val) (i64, i64, i64) i64
  Tungsten.export!("__w_arr_try_inc_below")
  slot = __sched_i64_slot_addr(arr_val, idx_val)
  limit = __wv_as_int(limit_val)
  cur = raw_atomic_load_u64(slot) ## i64
  while cur < limit
    nxt = cur + 1
    if raw_atomic_cas_u64(slot, cur ## u64, nxt ## u64) != 0
      return w_int(nxt)
    cur = raw_atomic_load_u64(slot) ## i64
  __wv_box_int(0)

# ---- TCP Sockets (WSocket, W_SUBTAG_SOCKET = 10 or generic type = 3) ----

fn __sched_as_socket(v) (i64) i64
  if __wv_is_obj?(v)
    p = v & -16
    sub = v & 15
    if sub == 10 || (sub == 0 && raw_load_u8(p, 0) == 3)
      return p
  w_raise_cstr_msg("TypeError: expected Socket")
  0

fn w_rt_fd_set_nonblocking(fd_raw) (i64) i64
  Tungsten.export!("w_rt_fd_set_nonblocking")
  fd = __sched_sext32(fd_raw)
  flags = __sched_fcntl3(fd, 3, 0)
  onb = __sched_o_nonblock(0)
  if flags >= 0
    if (flags & onb) != 0
      return 0
    if __sched_fcntl3(fd, 4, flags | onb) == 0
      return 0
  -1

fn __sched_setsockopt_i32(fd, level, optname, val) (i64, i64, i64, i64) i64
  slot = stack_alloc(8)
  raw_store_u32(slot, 0, val ## u32)
  setsockopt(fd ## i32, level ## i32, optname ## i32, slot, 4)
  0

fn __sched_alloc_socket(fd, listening) (i64, i64) i64
  s = calloc(1, 48) ## i64
  raw_store_u8(s, 0, 3)
  raw_store_u32(s, 4, fd ## u32)
  raw_store_u32(s, 8, listening ## u32)
  s | 10

fn w_socket_tcp_listen(host, port, backlog) (i64, i64, i64) i64
  Tungsten.export!("w_socket_tcp_listen", "i64(ptr,i32,i32)")
  __sandbox_gate(wvalue_bits("socket_listen"), host)
  w_rt_ignore_sigpipe()
  fd = __sched_sext32(socket(2, 1, 0) ## i64)
  if fd < 0
    w_raise_cstr_msg("IOError: socket: creation failed")
  sol = __sched_sol_socket(0)
  __sched_setsockopt_i32(fd, sol, __sched_so_reuseaddr(0), 1)
  __sched_setsockopt_i32(fd, sol, __sched_so_reuseport(0), 1)
  __sched_setsockopt_i32(fd, 6, __sched_tcp_fastopen(0), 5)
  addr = stack_alloc(16)
  memset(addr, 0, 16)
  __sched_sockaddr_init_in4(addr)
  raw_store_u16(addr, 2, __sched_bswap16(port & 0xFFFF) ## u16)
  is_any = host == 0 || (raw_load_u8(host, 0) == 48 && raw_load_u8(host, 1) == 46 && raw_load_u8(host, 2) == 48 && raw_load_u8(host, 3) == 46 && raw_load_u8(host, 4) == 48 && raw_load_u8(host, 5) == 46 && raw_load_u8(host, 6) == 48 && raw_load_u8(host, 7) == 0)
  if !is_any
    inet_pton(2, host, addr + 4)
  if bind(fd ## i32, addr, 16) < 0
    close(fd ## i32)
    w_raise_cstr_msg("IOError: socket: bind failed")
  if listen(fd ## i32, backlog ## i32) < 0
    close(fd ## i32)
    w_raise_cstr_msg("IOError: socket: listen failed")
  if w_rt_fd_set_nonblocking(fd) < 0
    close(fd ## i32)
    w_raise_cstr_msg("IOError: socket: listen nonblocking failed")
  __sched_alloc_socket(fd, 1)

fn w_socket_accept(listener) (i64) i64
  Tungsten.export!("w_socket_accept")
  __sandbox_gate(wvalue_bits("socket_accept"), 0)
  ls = __sched_as_socket(listener)
  if raw_load_i32(ls, 8) == 0
    w_raise_cstr_msg("IOError: socket: accept on non-listening socket")
  ls_fd = raw_load_i32(ls, 4) ## i64
  sc = stack_alloc(32)
  eagain = __sched_eagain(0)
  nosig = __sched_so_nosigpipe(0)
  sol = __sched_sol_socket(0)
  while true
    raw_store_u32(sc, 16, 16)
    fd = __sched_sext32(accept(ls_fd ## i32, sc, sc + 16) ## i64)
    if fd >= 0
      if w_rt_fd_set_nonblocking(fd) < 0
        close(fd ## i32)
        w_raise_cstr_msg("IOError: socket: accept nonblocking failed")
      __sched_setsockopt_i32(fd, 6, 1, 1)
      if nosig != 0
        __sched_setsockopt_i32(fd, sol, nosig, 1)
      return __sched_alloc_socket(fd, 0)
    err = __sched_errno_get()
    if err == 4
      next
    if err == eagain
      w_socket_park(ls_fd, 1)
      next
    if err == 24 || err == 23
      w_raise_cstr_msg("IOError: socket: accept failed (too many open files)")
    w_raise_cstr_msg("IOError: socket: accept failed")
  0

fn __sched_heap_string_set_meta(ws, bytes, ascii) (i64, i64, i64) i64
  lf = (bytes & 0x7FFF_FFFF) | (ascii != 0 ? 0x8000_0000 : 0)
  raw_store_u32(ws, 8, lf ## u32)
  raw_store_u8(ws, 12, 0)
  raw_store_u8(ws, 13, 0)
  raw_store_u8(ws, 16 + bytes, 0)
  if ccall_nobox("__rt_gc_track_active") != 0
    ccall_nobox("w_gc_register_slow", ws, 6 ## i64, 17 + bytes)
  0

fn w_rt_socket_read_string(ws, bytes) (i64, i64) i64
  Tungsten.export!("w_rt_socket_read_string")
  ascii = __sched_sext32(w_rt_bytes_ascii_p(ws + 16, bytes))
  if bytes <= 5
    pay = 0 ## u64
    k = 0
    while k < bytes
      pay |= (raw_load_u8(ws, 16 + k) ## u64) << ((k << 3) ## u64)
      k += 1
    free(ws)
    return (0xFFF9_0000_0000_0000 | ((bytes ## u64) << 1) | (pay << 4)) ## i64
  __sched_heap_string_set_meta(ws, bytes, ascii)
  (0xFFF9_0000_0000_000E | ((ws ## u64) & 0x0000_FFFF_FFFF_FFF0)) ## i64

fn w_socket_read(sock, buf_size) (i64, i64) i64
  Tungsten.export!("w_socket_read")
  s = __sched_as_socket(sock)
  if raw_load_i32(s, 12) != 0
    return 0
  n = __wv_is_int?(buf_size) ? __wv_as_int(buf_size) : 4096
  if n <= 0
    n = 4096
  if (n ## u64) > 0x7FFF_FFFF
    w_raise_cstr_msg("ArgumentError: socket read buffer exceeds 31-bit string limit")
  dl = w_socket_read_deadline_ticks(s)
  ws = malloc(16 + n + 1) ## i64
  if raw_load_u64(s, 16) != 0
    bytes = ccall_nobox("w_tls_read", s, ws + 16, n) ## i64
    if bytes > 0
      return w_rt_socket_read_string(ws, bytes)
    free(ws)
    return 0
  fd = raw_load_i32(s, 4) ## i64
  eagain = __sched_eagain(0)
  ereset = __sched_econnreset(0)
  while true
    bytes = read(fd ## i32, ws + 16, n)
    if bytes > 0
      return w_rt_socket_read_string(ws, bytes)
    if bytes == 0
      free(ws)
      return 0
    err = __sched_errno_get()
    if err == 4
      next
    if err == eagain
      if w_socket_park_until(fd, 1, dl) == 0
        free(ws)
        return 0
      next
    if err == ereset
      free(ws)
      return 0
    free(ws)
    w_raise_cstr_msg("IOError: socket: read failed")
  0

fn w_socket_read_ptr(sock, data_ptr, len) (i64, i64, i64) i64
  Tungsten.export!("w_socket_read_ptr")
  s = __sched_as_socket(sock)
  if raw_load_i32(s, 12) != 0 || len <= 0
    return 0
  if raw_load_u64(s, 16) != 0
    tb = ccall_nobox("w_tls_read", s, data_ptr, len) ## i64
    return tb > 0 ? tb : 0
  fd = raw_load_i32(s, 4) ## i64
  eagain = __sched_eagain(0)
  ereset = __sched_econnreset(0)
  while true
    bytes = read(fd ## i32, data_ptr, len)
    if bytes > 0
      return bytes
    if bytes == 0
      return 0
    err = __sched_errno_get()
    if err == 4
      next
    if err == eagain
      w_socket_park(fd, 1)
      next
    if err == ereset
      return 0
    w_raise_cstr_msg("IOError: socket: read failed")
  0

fn __sched_socket_write_buf(s, ptr, total) (i64, i64, i64) i64
  if raw_load_i32(s, 12) != 0
    w_raise_cstr_msg("IOError: socket: write to closed socket")
  written = 0 ## i64
  if raw_load_u64(s, 16) != 0
    while written < total
      n = ccall_nobox("w_tls_write", s, ptr + written, total - written) ## i64
      if n > 0
        written += n
      else
        return __wv_box_int(written)
    return __wv_box_int(written)
  fd = raw_load_i32(s, 4) ## i64
  eagain = __sched_eagain(0)
  ereset = __sched_econnreset(0)
  while written < total
    n = write(fd ## i32, ptr + written, total - written)
    if n > 0
      written += n
      next
    if n < 0
      err = __sched_errno_get()
      if err == 4
        next
      if err == eagain
        w_socket_park(fd, 2)
        next
      if err == 32 || err == ereset
        return __wv_box_int(written)
      w_raise_cstr_msg("IOError: socket: write failed")
  __wv_box_int(written)

fn w_socket_write(sock, data) (i64, i64) i64
  Tungsten.export!("w_socket_write")
  s = __sched_as_socket(sock)
  sc = stack_alloc(32)
  d = __wv_is_rope?(data) ? w_rope_flatten(data) : data
  w_str_data(d, sc, sc + 8, sc + 16)
  __sched_socket_write_buf(s, ptr_load_u64(sc, 8) ## i64, ptr_load_u64(sc, 16) ## i64)

fn w_socket_write_ptr(sock, data_ptr, len) (i64, i64, i64) i64
  Tungsten.export!("w_socket_write_ptr")
  __sched_socket_write_buf(__sched_as_socket(sock), data_ptr, len < 0 ? 0 : len)

fn w_socket_set_timeout(sock, ms) (i64, i64) i64
  Tungsten.export!("w_socket_set_timeout")
  s = __sched_as_socket(sock)
  fd = raw_load_i32(s, 4)
  tv = stack_alloc(16)
  memset(tv, 0, 16)
  __sched_timeval_store(tv, ms)
  sol = __sched_sol_socket(0) ## i32
  setsockopt(fd, sol, __sched_so_rcvtimeo(0) ## i32, tv, 16)
  setsockopt(fd, sol, __sched_so_sndtimeo(0) ## i32, tv, 16)
  raw_store_u64(s, 32, (ms > 0 ? ms : 0) ## u64)
  0

fn w_socket_shutdown(sock, how) (i64, i64) i64
  Tungsten.export!("w_socket_shutdown", "i64(i64,i32)")
  s = __sched_as_socket(sock)
  ccall_nobox("shutdown", raw_load_i32(s, 4) ## i64, __sched_sext32(how))
  0

fn w_socket_close(sock) (i64) i64
  Tungsten.export!("w_socket_close")
  s = __sched_as_socket(sock)
  if raw_load_i32(s, 12) == 0
    ccall_nobox("w_tls_socket_cleanup", s)
    close(raw_load_i32(s, 4))
    raw_store_u32(s, 12, 1)
  0

fn __sched_as_bytes_arr(v) (i64) i64
  if !__wv_is_array?(v) || WArrayMetaView.at(__wv_arr_ptr(v))$ebits != 8
    w_raise_cstr_msg("TypeError: expected ByteArray (WArray<u8>)")
  __wv_arr_ptr(v)

fn w_socket_read_exact(sock, n_val) (i64, i64) i64
  Tungsten.export!("w_socket_read_exact")
  s = __sched_as_socket(sock)
  if raw_load_i32(s, 12) != 0
    return 0
  n = __wv_as_int(n_val)
  if n <= 0
    return w_bytes_new(0)
  buf = malloc(n) ## i64
  total = 0 ## i64
  ssl = raw_load_u64(s, 16) ## i64
  fd = raw_load_i32(s, 4) ## i64
  eagain = __sched_eagain(0)
  ereset = __sched_econnreset(0)
  while total < n
    bytes = ssl != 0 ? (ccall_nobox("w_tls_read", s, buf + total, n - total) ## i64) : read(fd ## i32, buf + total, n - total)
    if bytes > 0
      total += bytes
      next
    if bytes == 0
      if total == 0
        free(buf)
        return 0
      out0 = w_bytes_from_data(buf, total)
      free(buf)
      return out0
    err = __sched_errno_get()
    if err == 4
      next
    if err == eagain
      w_socket_park(fd, 1)
      next
    if err == ereset
      if total == 0
        free(buf)
        return 0
      out1 = w_bytes_from_data(buf, total)
      free(buf)
      return out1
    free(buf)
    w_raise_cstr_msg("IOError: socket: read_exact failed")
  out = w_bytes_from_data(buf, n)
  free(buf)
  out

fn w_socket_read_into(sock, buf_val, off_val, n_val) (i64, i64, i64, i64) i64
  Tungsten.export!("w_socket_read_into")
  s = __sched_as_socket(sock)
  if raw_load_i32(s, 12) != 0
    return 0
  am = WArrayMetaView.at(__sched_as_bytes_arr(buf_val))
  off = __wv_as_int(off_val)
  n = __wv_as_int(n_val)
  if n <= 0
    return __wv_box_int(0)
  if off < 0 || off + n > (am$size ## i64)
    w_raise_cstr_msg("IndexError: socket: read_into out of range")
  total = 0 ## i64
  fd = raw_load_i32(s, 4) ## i64
  eagain = __sched_eagain(0)
  ereset = __sched_econnreset(0)
  while total < n
    dst = (am$slots ## i64) + (am$start ## i64) + off + total
    bytes = raw_load_u64(s, 16) != 0 ? (ccall_nobox("w_tls_read", s, dst, n - total) ## i64) : read(fd ## i32, dst, n - total)
    if bytes > 0
      total += bytes
      next
    if bytes == 0
      return total == 0 ? 0 : __wv_box_int(total)
    err = __sched_errno_get()
    if err == 4
      next
    if err == eagain
      w_socket_park(fd, 1)
      next
    if err == ereset
      return total == 0 ? 0 : __wv_box_int(total)
    w_raise_cstr_msg("IOError: socket: read_into failed")
  __wv_box_int(n)

fn w_socket_write_bytes(sock, bytes_val) (i64, i64) i64
  Tungsten.export!("w_socket_write_bytes")
  s = __sched_as_socket(sock)
  am = WArrayMetaView.at(__sched_as_bytes_arr(bytes_val))
  __sched_socket_write_buf(s, (am$slots ## i64) + (am$start ## i64), am$size ## i64)

fn w_socket_write_slice(sock, bytes_val, off_val, len_val) (i64, i64, i64, i64) i64
  Tungsten.export!("w_socket_write_slice")
  s = __sched_as_socket(sock)
  am = WArrayMetaView.at(__sched_as_bytes_arr(bytes_val))
  off = __wv_as_int(off_val)
  len = __wv_as_int(len_val)
  if len <= 0
    return __wv_box_int(0)
  if off < 0 || off + len > (am$size ## i64)
    w_raise_cstr_msg("IndexError: socket: write_slice out of range")
  __sched_socket_write_buf(s, (am$slots ## i64) + (am$start ## i64) + off, len)

fn __sched_format_u64_dec(buf, val_in) (i64, i64) i64
  u = val_in ## u64
  if u == 0
    raw_store_u8(buf, 0, 48)
    raw_store_u8(buf, 1, 0)
    return 1
  tmp = stack_alloc(24)
  n = 0
  while u > 0
    raw_store_u8(tmp, n, (48 + ((u % 10) ## i64)) ## u8)
    n += 1
    u /= 10
  i = 0
  while i < n
    raw_store_u8(buf, i, raw_load_u8(tmp, n - 1 - i))
    i += 1
  raw_store_u8(buf, n, 0)
  n

fn __sched_connect_fd_impl(host, port, deadline_ticks, raise_errors) (i64, i64, i64, i64) i64
  __sandbox_gate(wvalue_bits("socket_connect"), host)
  sc = stack_alloc(96)
  memset(sc, 0, 96)
  __sched_format_u64_dec(sc + 64, port)
  raw_store_u32(sc, 4, 2) # AF_INET
  raw_store_u32(sc, 8, 1) # SOCK_STREAM
  gai_rc = __dns_resolve(host, sc + 64, sc, sc + 48, 0, 0, deadline_ticks)
  if gai_rc != 0
    if raise_errors != 0
      w_raise_cstr_msg("IOError: socket: DNS resolution failed")
    return -1
  res = ptr_load_u64(sc, 48) ## i64
  fd = __sched_sext32(socket(raw_load_i32(res, 4), raw_load_i32(res, 8), raw_load_i32(res, 12)) ## i64)
  if fd < 0
    freeaddrinfo(res)
    if raise_errors != 0
      w_raise_cstr_msg("IOError: socket: creation failed")
    return -1
  if w_rt_fd_set_nonblocking(fd) < 0
    close(fd ## i32)
    freeaddrinfo(res)
    if raise_errors != 0
      w_raise_cstr_msg("IOError: socket: connect nonblocking failed")
    return -1
  sol = __sched_sol_socket(0)
  nosig = __sched_so_nosigpipe(0)
  if nosig != 0
    __sched_setsockopt_i32(fd, sol, nosig, 1)
  __sched_setsockopt_i32(fd, sol, __sched_so_sndbuf(0), 262144)
  __sched_setsockopt_i32(fd, 6, 1, 1)
  sa = raw_load_u64(res, __sched_ai_addr_off(0)) ## i64
  salen = raw_load_u32(res, 16) ## i32
  ret = connect(fd ## i32, sa, salen)
  freeaddrinfo(res)
  if ret < 0
    ce = __sched_errno_get()
    if ce != __sched_einprogress(0) && ce != __sched_ealready(0) && ce != __sched_eagain(0)
      close(fd ## i32)
      if raise_errors != 0
        w_raise_cstr_msg("IOError: socket: connect failed")
      return -1
    ready = 0
    so_error_opt = __sched_so_error(0) ## i32
    while true
      if w_socket_park_until(fd, 2, deadline_ticks) != 0
        ready = 1
        break
      if deadline_ticks > 0 || __sched_deadline_expired?(deadline_ticks) != 0
        break
      raw_store_u32(sc, 80, 0)
      raw_store_u32(sc, 84, 4)
      if getsockopt(fd ## i32, sol ## i32, so_error_opt, sc + 80, sc + 84) == 0 && raw_load_i32(sc, 80) != 0
        ready = 1
        break
    if ready == 0
      close(fd ## i32)
      if raise_errors != 0
        w_raise_cstr_msg("IOError: socket: connect timed out")
      return -1
    raw_store_u32(sc, 80, 0)
    raw_store_u32(sc, 84, 4)
    getsockopt(fd ## i32, sol ## i32, so_error_opt, sc + 80, sc + 84)
    if raw_load_i32(sc, 80) != 0
      close(fd ## i32)
      if raise_errors != 0
        w_raise_cstr_msg("IOError: socket: connect failed (async)")
      return -1
  fd

fn w_socket_tcp_connect(host, port) (i64, i64) i64
  Tungsten.export!("w_socket_tcp_connect", "i64(ptr,i32)")
  fd = __sched_connect_fd_impl(host, __sched_sext32(port), 0, 1)
  if fd < 0
    w_raise_cstr_msg("IOError: socket: connect failed")
  __sched_alloc_socket(fd, 0)

fn w_socket_connect_raw(host, port) (i64, i64) i64
  Tungsten.export!("w_socket_connect_raw")
  w_socket_tcp_connect(w_rt_as_str(host), __sched_sext32(port))

fn w_socket_connect_timeout(host, port, timeout_ms) (i64, i64, i64) i64
  Tungsten.export!("w_socket_connect_timeout")
  ms = __wv_is_int?(timeout_ms) ? __wv_as_int(timeout_ms) : 0
  dl = ms > 0 ? __sched_deadline_ticks_after_ms_impl(ms) : 0
  fd = __sched_connect_fd_impl(w_rt_as_str(host), __wv_as_int(port), dl, 1)
  if fd < 0
    w_raise_cstr_msg("IOError: socket: connect failed")
  __sched_alloc_socket(fd, 0)

fn w_socket_connect_fd(host, port) (i64, i64) i64
  Tungsten.export!("w_socket_connect_fd")
  __sched_connect_fd_impl(w_rt_as_str(host), __sched_sext32(port), 0, 1)

fn w_socket_connect_fd_until(host, port, deadline_ticks) (i64, i64, i64) i64
  Tungsten.export!("w_socket_connect_fd_until")
  __sched_connect_fd_impl(w_rt_as_str(host), __sched_sext32(port), deadline_ticks, 0)

fn w_socket_read_fd_until(fd_value, data_ptr, len, deadline_ticks) (i64, i64, i64, i64) i64
  Tungsten.export!("w_socket_read_fd_until")
  if len <= 0
    return 0
  fd = __sched_sext32(fd_value)
  eagain = __sched_eagain(0)
  ereset = __sched_econnreset(0)
  while true
    if __sched_deadline_expired?(deadline_ticks) != 0
      return 0
    bytes = read(fd ## i32, data_ptr, len)
    if bytes > 0
      return bytes
    if bytes == 0
      return 0
    err = __sched_errno_get()
    if err == 4
      next
    if err == eagain
      if w_socket_park_until(fd, 1, deadline_ticks) == 0
        return 0
      next
    if err == ereset
      return 0
    w_raise_cstr_msg("IOError: socket: read failed")
  0

fn w_socket_read_fd(fd_value, data_ptr, len) (i64, i64, i64) i64
  Tungsten.export!("w_socket_read_fd")
  w_socket_read_fd_until(fd_value, data_ptr, len, 0)

fn w_socket_write_fd_until(fd_value, data_ptr, len, deadline_ticks) (i64, i64, i64, i64) i64
  Tungsten.export!("w_socket_write_fd_until")
  fd = __sched_sext32(fd_value)
  total = len < 0 ? 0 : len
  written = 0 ## i64
  eagain = __sched_eagain(0)
  ereset = __sched_econnreset(0)
  while written < total
    if __sched_deadline_expired?(deadline_ticks) != 0
      return written
    n = write(fd ## i32, data_ptr + written, total - written)
    if n > 0
      written += n
      next
    if n < 0
      err = __sched_errno_get()
      if err == 4
        next
      if err == eagain
        if w_socket_park_until(fd, 2, deadline_ticks) == 0
          return written
        next
      if err == 32 || err == ereset
        return written
      w_raise_cstr_msg("IOError: socket: write failed")
  written

fn w_socket_write_fd(fd_value, data_ptr, len) (i64, i64, i64) i64
  Tungsten.export!("w_socket_write_fd")
  w_socket_write_fd_until(fd_value, data_ptr, len, 0)

fn w_socket_close_fd(fd_value) (i64) i64
  Tungsten.export!("w_socket_close_fd")
  close(__sched_sext32(fd_value) ## i32)
  0

fn w_raw_malloc(size) (i64) i64
  Tungsten.export!("w_raw_malloc")
  p = malloc(size <= 0 ? 1 : size) ## i64
  if p == 0
    w_raise_cstr_msg("RuntimeError: raw malloc failed")
  p

fn w_raw_free(ptr) (i64) i64
  Tungsten.export!("w_raw_free")
  if ptr != 0
    free(ptr)
  0

fn w_raw_memmove(dst, src, len) (i64, i64, i64) i64
  Tungsten.export!("w_raw_memmove")
  if len > 0
    memmove(dst, src, len)
  0

# ---- w_array_memmove_f64 (vDSP FFT, CSR SpMV, 2D Flatten, & Fast Float Box/Unbox) ----

fn __sched_box_floats_fast(src_ptr, dst_ptr, n) (i64, i64, i64) i64
  i = 0
  while i < n
    ptr_store_u64(dst_ptr, i << 3, (ptr_load_u64(src_ptr, i << 3) + 0x0001_0000_0000_0000))
    i += 1
  0

fn __sched_wv_to_f64_bits(v) (i64) u64
  if __wv_is_double?(v)
    return (v ## u64) - 0x0001_0000_0000_0000
  if __wv_is_int?(v)
    return raw_f64_to_bits((__wv_as_int(v)) ## f64)
  raw_f64_to_bits(w_num_to_f64(v))

fn __sched_unpack_numeric_f64(a, dst_ptr, n) (i64, i64, i64) i64
  am = WArrayMetaView.at(a)
  eb = am$ebits ## i64
  start = am$start ## i64
  slots = am$slots ## i64
  if eb == -64
    if n > 0
      memcpy(dst_ptr, slots + (start << 3), n << 3)
    return 1
  if eb == 65
    xs = slots + (start << 3)
    j = 0
    while j < n
      v = ptr_load_u64(xs, j << 3) ## i64
      if __wv_is_double?(v)
        ptr_store_u64(dst_ptr, j << 3, (v ## u64) - 0x0001_0000_0000_0000)
      elsif __wv_is_int?(v)
        ptr_store_u64(dst_ptr, j << 3, raw_f64_to_bits((__wv_as_int(v)) ## f64))
      else
        return 0
      j += 1
    return 1
  0

fn __sched_ensure_vdsp(st) (i64) i64
  init = raw_load_u64(st, 336) ## i64
  if init == 1
    return 1
  if init == -1
    return 0
  p_acc = w_rt_as_str(wvalue_bits("/System/Library/Frameworks/Accelerate.framework/Accelerate"))
  h = dlopen(p_acc, 5) ## i64
  if h == 0
    h = -2
  f1 = dlsym(h, w_rt_as_str(wvalue_bits("vDSP_create_fftsetupD"))) ## i64
  f2 = dlsym(h, w_rt_as_str(wvalue_bits("vDSP_fft_zipD"))) ## i64
  f3 = dlsym(h, w_rt_as_str(wvalue_bits("vDSP_vsmulD"))) ## i64
  if f1 != 0 && f2 != 0 && f3 != 0
    raw_store_u64(st, 344, f1 ## u64)
    raw_store_u64(st, 352, f2 ## u64)
    raw_store_u64(st, 360, f3 ## u64)
    raw_store_u64(st, 336, 1)
    return 1
  raw_store_u64(st, 336, 0xFFFF_FFFF_FFFF_FFFF)
  0

fn __sched_vdsp_fft(src, dst, count) (i64, i64, i64) i64
  sa = WArrayMetaView.at(src)
  da = WArrayMetaView.at(dst)
  n = sa$size ## i64
  if n != (da$size ## i64) || n < 2 || (n & (n - 1)) != 0 || n > 1_048_576
    return 0
  st = __sched_state_get(0)
  if __sched_ensure_vdsp(st) == 0
    return 0
  lg = ctz(n ## u64) ## i64
  setup = raw_load_u64(st, 368 + (lg << 3)) ## i64
  if setup == 0
    setup = __sched_call_vdsp_setup(raw_load_u64(st, 344) ## i64, lg, 0)
    if setup == 0
      return 0
    raw_store_u64(st, 368 + (lg << 3), setup ## u64)
  tls = __sched_tls_get(0)
  if (raw_load_u64(tls, 24) ## i64) < n
    if raw_load_u64(tls, 8) != 0
      free(raw_load_u64(tls, 8) ## i64)
    if raw_load_u64(tls, 16) != 0
      free(raw_load_u64(tls, 16) ## i64)
    raw_store_u64(tls, 8, malloc(n << 3) ## u64)
    raw_store_u64(tls, 16, malloc(n << 3) ## u64)
    raw_store_u64(tls, 24, n ## u64)
  s_re = raw_load_u64(tls, 8) ## i64
  s_im = raw_load_u64(tls, 16) ## i64
  if __sched_unpack_numeric_f64(src, s_re, n) == 0 || __sched_unpack_numeric_f64(dst, s_im, n) == 0
    return 0
  inv = (count == -3 || count == -5) ? 1 : 0
  sc = stack_alloc(32)
  ptr_store_u64(sc, 0, s_re ## u64)
  ptr_store_u64(sc, 8, s_im ## u64)
  __sched_call_vdsp_zip(raw_load_u64(st, 352) ## i64, setup, sc, 1, lg, inv != 0 ? -1 : 1)
  if inv != 0
    ptr_store_u64(sc, 16, raw_f64_to_bits(~1.0 / (n ## f64)))
    vsmul = raw_load_u64(st, 360) ## i64
    __sched_call_vdsp_vsmul(vsmul, s_re, 1, sc + 16, s_re, 1, n)
    __sched_call_vdsp_vsmul(vsmul, s_im, 1, sc + 16, s_im, 1, n)
  if count == -2 || count == -3
    out_re = w_array_new_uninit_sized(65, n)
    out_im = w_array_new_uninit_sized(65, n)
    __sched_box_floats_fast(s_re, WArrayMetaView.at(__wv_arr_ptr(out_re))$slots ## i64, n)
    __sched_box_floats_fast(s_im, WArrayMetaView.at(__wv_arr_ptr(out_im))$slots ## i64, n)
    pair = w_array_new_uninit_sized(65, 2)
    pslots = WArrayMetaView.at(__wv_arr_ptr(pair))$slots ## i64
    ptr_store_u64(pslots, 0, out_re ## u64)
    ptr_store_u64(pslots, 8, out_im ## u64)
    return pair
  seb = sa$ebits ## i64
  deb = da$ebits ## i64
  if seb == 65 && deb == 65
    __sched_box_floats_fast(s_re, (sa$slots ## i64) + ((sa$start ## i64) << 3), n)
    __sched_box_floats_fast(s_im, (da$slots ## i64) + ((da$start ## i64) << 3), n)
    return __wv_box_int(1)
  if seb == -64 && deb == -64
    memcpy((sa$slots ## i64) + ((sa$start ## i64) << 3), s_re, n << 3)
    memcpy((da$slots ## i64) + ((da$start ## i64) << 3), s_im, n << 3)
    return __wv_box_int(1)
  0

fn __sched_csr_spmv(src, dst) (i64, i64) i64
  sa = WArrayMetaView.at(src)
  da = WArrayMetaView.at(dst)
  sslots = (sa$slots ## i64) + ((sa$start ## i64) << 3)
  ip_a = WArrayMetaView.at(__wv_arr_ptr(ptr_load_u64(sslots, 0) ## i64))
  ix_a = WArrayMetaView.at(__wv_arr_ptr(ptr_load_u64(sslots, 8) ## i64))
  dv_a = WArrayMetaView.at(__wv_arr_ptr(ptr_load_u64(sslots, 16) ## i64))
  xv_a = WArrayMetaView.at(__wv_arr_ptr(ptr_load_u64(sslots, 24) ## i64))
  nrows = (ip_a$size ## i64) - 1
  ncols = xv_a$size ## i64
  deb = da$ebits ## i64
  dsz = da$size ## i64
  x_ptr = 0 ## i64
  if deb == -64 && dsz >= ncols
    x_ptr = (da$slots ## i64) + ((da$start ## i64) << 3)
  elsif deb == 65 && dsz >= ncols
    xv_ptr = xv_a$slots ## i64
    if __sched_unpack_numeric_f64(dst, xv_ptr, ncols) == 0
      return 0
    x_ptr = xv_ptr
  else
    return 0
  dv = (dv_a$slots ## i64) + ((dv_a$start ## i64) << 3)
  out_v = w_array_new_uninit_sized(65, nrows)
  dslots = WArrayMetaView.at(__wv_arr_ptr(out_v))$slots ## i64
  ipeb = ip_a$ebits ## i64
  ixeb = ix_a$ebits ## i64
  if ipeb == 33 && ixeb == 33
    ip = (ip_a$slots ## i64) + ((ip_a$start ## i64) << 2)
    ix = (ix_a$slots ## i64) + ((ix_a$start ## i64) << 2)
    i = 0
    while i < nrows
      s0 = ~0.0
      s1 = ~0.0
      p = raw_load_i32(ip, i << 2) ## i64
      pend = raw_load_i32(ip, (i + 1) << 2) ## i64
      while pend - p >= 4
        s0 += raw_bits_to_f64(ptr_load_u64(dv, (p + 0) << 3)) * raw_bits_to_f64(ptr_load_u64(x_ptr, (raw_load_i32(ix, (p + 0) << 2) ## i64) << 3))
        s1 += raw_bits_to_f64(ptr_load_u64(dv, (p + 1) << 3)) * raw_bits_to_f64(ptr_load_u64(x_ptr, (raw_load_i32(ix, (p + 1) << 2) ## i64) << 3))
        s0 += raw_bits_to_f64(ptr_load_u64(dv, (p + 2) << 3)) * raw_bits_to_f64(ptr_load_u64(x_ptr, (raw_load_i32(ix, (p + 2) << 2) ## i64) << 3))
        s1 += raw_bits_to_f64(ptr_load_u64(dv, (p + 3) << 3)) * raw_bits_to_f64(ptr_load_u64(x_ptr, (raw_load_i32(ix, (p + 3) << 2) ## i64) << 3))
        p += 4
      while p < pend
        s0 += raw_bits_to_f64(ptr_load_u64(dv, p << 3)) * raw_bits_to_f64(ptr_load_u64(x_ptr, (raw_load_i32(ix, p << 2) ## i64) << 3))
        p += 1
      ptr_store_u64(dslots, i << 3, __wv_box_double(s0 + s1) ## u64)
      i += 1
    return out_v
  ip64 = (ip_a$slots ## i64) + ((ip_a$start ## i64) << 3)
  ix64 = (ix_a$slots ## i64) + ((ix_a$start ## i64) << 3)
  i = 0
  while i < nrows
    s0 = ~0.0
    s1 = ~0.0
    p = ptr_load_u64(ip64, i << 3) ## i64
    pend = ptr_load_u64(ip64, (i + 1) << 3) ## i64
    while p < pend - 1
      s0 += raw_bits_to_f64(ptr_load_u64(dv, p << 3)) * raw_bits_to_f64(ptr_load_u64(x_ptr, (ptr_load_u64(ix64, p << 3) ## i64) << 3))
      s1 += raw_bits_to_f64(ptr_load_u64(dv, (p + 1) << 3)) * raw_bits_to_f64(ptr_load_u64(x_ptr, (ptr_load_u64(ix64, (p + 1) << 3) ## i64) << 3))
      p += 2
    if p < pend
      s0 += raw_bits_to_f64(ptr_load_u64(dv, p << 3)) * raw_bits_to_f64(ptr_load_u64(x_ptr, (ptr_load_u64(ix64, p << 3) ## i64) << 3))
    ptr_store_u64(dslots, i << 3, __wv_box_double(s0 + s1) ## u64)
    i += 1
  out_v

fn w_array_memmove_f64(src_v, dst_v, count_v) (i64, i64, i64) i64
  Tungsten.export!("w_array_memmove_f64")
  if dst_v == 0 && __wv_is_array?(src_v)
    src0 = WArrayMetaView.at(__wv_arr_ptr(src_v))
    cnt0 = (count_v ## u64) < 0x0001_0000_0000_0000 ? count_v : w_to_i64(count_v)
    if (src0$ebits ## i64) == -64 && cnt0 >= 0 && cnt0 <= (src0$size ## i64)
      out_v = w_array_new_uninit_sized(65, cnt0)
      __sched_box_floats_fast((src0$slots ## i64) + ((src0$start ## i64) << 3), WArrayMetaView.at(__wv_arr_ptr(out_v))$slots ## i64, cnt0)
      return out_v
  if !__wv_is_array?(src_v) || !__wv_is_array?(dst_v)
    w_raise_cstr_msg("TypeError: array_memmove_f64: expected typed arrays")
  src = __wv_arr_ptr(src_v)
  dst = __wv_arr_ptr(dst_v)
  count = ((count_v >= -8 && count_v < 0) || (count_v ## u64) < 0x0001_0000_0000_0000) ? count_v : w_to_i64(count_v)
  if __sched_is_apple(0) != 0 && count <= -2 && count >= -5
    return __sched_vdsp_fft(src, dst, count)
  sa = WArrayMetaView.at(src)
  da = WArrayMetaView.at(dst)
  seb = sa$ebits ## i64
  deb = da$ebits ## i64
  ssz = sa$size ## i64
  dsz = da$size ## i64
  if count == -1 && seb == 65 && ssz >= 4
    return __sched_csr_spmv(src, dst)
  if count == 0 && deb == -64 && dsz > 0 && seb == 65 && ssz > 0
    sslots0 = (sa$slots ## i64) + ((sa$start ## i64) << 3)
    if __wv_is_array?(ptr_load_u64(sslots0, 0) ## i64)
      dst_ptr0 = (da$slots ## i64) + ((da$start ## i64) << 3)
      idx = 0
      r = 0
      while r < ssz && idx < dsz
        rv = ptr_load_u64(sslots0, r << 3) ## i64
        if !__wv_is_array?(rv)
          break
        row = WArrayMetaView.at(__wv_arr_ptr(rv))
        rlen = row$size ## i64
        if idx + rlen > dsz
          rlen = dsz - idx
        reb = row$ebits ## i64
        if reb == -64
          if rlen > 0
            memcpy(dst_ptr0 + (idx << 3), (row$slots ## i64) + ((row$start ## i64) << 3), rlen << 3)
        elsif reb == 65
          rslots = (row$slots ## i64) + ((row$start ## i64) << 3)
          j = 0
          while j < rlen
            ptr_store_u64(dst_ptr0, (idx + j) << 3, __sched_wv_to_f64_bits(ptr_load_u64(rslots, j << 3) ## i64))
            j += 1
        else
          j = 0
          while j < rlen
            ptr_store_u64(dst_ptr0, (idx + j) << 3, __sched_wv_to_f64_bits(w_array_get(rv, __wv_box_int(j))))
            j += 1
        idx += rlen
        r += 1
      return dst_v
  if deb == 65 && seb == -64 && count >= 0 && count <= ssz && count <= dsz
    __arr_writable(dst)
    __sched_box_floats_fast((sa$slots ## i64) + ((sa$start ## i64) << 3), (da$slots ## i64) + ((da$start ## i64) << 3), count)
    return dst_v
  if deb != -64 || count < 0 || count > ssz || count > dsz
    w_raise_cstr_msg("ArgumentError: array_memmove_f64: bad type or length")
  dst_ptr = (da$slots ## i64) + ((da$start ## i64) << 3)
  if seb == -64 && count > 0
    memmove(dst_ptr, (sa$slots ## i64) + ((sa$start ## i64) << 3), count << 3)
  elsif seb == 65
    sslots = (sa$slots ## i64) + ((sa$start ## i64) << 3)
    i = 0
    while i < count
      ptr_store_u64(dst_ptr, i << 3, __sched_wv_to_f64_bits(ptr_load_u64(sslots, i << 3) ## i64))
      i += 1
  else
    i = 0
    while i < count
      ptr_store_u64(dst_ptr, i << 3, __sched_wv_to_f64_bits(w_array_get(src_v, __wv_box_int(i))))
      i += 1
  dst_v

# ---- Base64, ASCII Case/Squeeze/Camelize/Underscore, & HTTP Fast Response Parser ----

fn w_base64_encode_input(data) (i64) i64
  Tungsten.export!("w_base64_encode_input")
  (__wv_is_array?(data) && WArrayMetaView.at(__wv_arr_ptr(data))$ebits == 8) ? data : w_string_bytes_view(data)

fn w_base64_decode_input(text) (i64) i64
  Tungsten.export!("w_base64_decode_input")
  w_string_bytes_view(text)

# kind: 0 = downcase, 1 = upcase, 2 = capitalize, 3 = swapcase
fn __sched_ascii_case(recv_in, kind) (i64, i64) i64
  recv = __wv_is_rope?(recv_in) ? w_rope_flatten(recv_in) : recv_in
  sc = stack_alloc(32)
  w_str_data(recv, sc, sc + 8, sc + 16)
  str = ptr_load_u64(sc, 8) ## i64
  len = ptr_load_u64(sc, 16) ## i64
  if len == 0
    return recv & -2
  dst = malloc(len + 1) ## i64
  i = 0
  while i < len
    b = raw_load_u8(str, i) ## i64
    if kind == 1
      if b >= 97 && b <= 122
        b -= 32
    elsif kind == 0
      if b >= 65 && b <= 90
        b += 32
    elsif kind == 2
      if i == 0
        if b >= 97 && b <= 122
          b -= 32
      elsif b >= 65 && b <= 90
        b += 32
    else
      if b >= 97 && b <= 122
        b -= 32
      elsif b >= 65 && b <= 90
        b += 32
    raw_store_u8(dst, i, b ## u8)
    i += 1
  raw_store_u8(dst, len, 0)
  res = w_rt_string_n_known_ascii(dst, len, 1)
  free(dst)
  res

fn __sched_ascii_squeeze(recv_in) (i64) i64
  recv = __wv_is_rope?(recv_in) ? w_rope_flatten(recv_in) : recv_in
  sc = stack_alloc(32)
  w_str_data(recv, sc, sc + 8, sc + 16)
  str = ptr_load_u64(sc, 8) ## i64
  len = ptr_load_u64(sc, 16) ## i64
  if len <= 1
    return recv & -2
  dst = malloc(len + 1) ## i64
  w = 0
  prev = -1
  i = 0
  while i < len
    b = raw_load_u8(str, i) ## i64
    if b != prev
      raw_store_u8(dst, w, b ## u8)
      w += 1
      prev = b
    i += 1
  if w == len
    free(dst)
    return recv & -2
  raw_store_u8(dst, w, 0)
  res = w_rt_string_n_known_ascii(dst, w, 1)
  free(dst)
  res

fn __sched_ascii_camelize(recv_in) (i64) i64
  recv = __wv_is_rope?(recv_in) ? w_rope_flatten(recv_in) : recv_in
  sc = stack_alloc(32)
  w_str_data(recv, sc, sc + 8, sc + 16)
  str = ptr_load_u64(sc, 8) ## i64
  len = ptr_load_u64(sc, 16) ## i64
  if len == 0
    return recv & -2
  dst = malloc(len + 1) ## i64
  w = 0
  up = 1
  i = 0
  while i < len
    b = raw_load_u8(str, i) ## i64
    if b == 95 || b == 45 || b == 32
      up = 1
    else
      if up != 0
        if b >= 97 && b <= 122
          b -= 32
        up = 0
      raw_store_u8(dst, w, b ## u8)
      w += 1
    i += 1
  raw_store_u8(dst, w, 0)
  res = w_rt_string_n_known_ascii(dst, w, 1)
  free(dst)
  res

fn __sched_ascii_underscore(recv_in) (i64) i64
  recv = __wv_is_rope?(recv_in) ? w_rope_flatten(recv_in) : recv_in
  sc = stack_alloc(32)
  w_str_data(recv, sc, sc + 8, sc + 16)
  str = ptr_load_u64(sc, 8) ## i64
  len = ptr_load_u64(sc, 16) ## i64
  if len == 0
    return recv & -2
  dst = malloc((len << 1) + 1) ## i64
  w = 0
  i = 0
  while i < len
    o = raw_load_u8(str, i) ## i64
    if o >= 65 && o <= 90
      if i > 0
        prev = raw_load_u8(str, i - 1) ## i64
        nxt = (i + 1 < len) ? (raw_load_u8(str, i + 1) ## i64) : 0
        prev_soft = ((prev >= 97 && prev <= 122) || (prev >= 48 && prev <= 57)) ? 1 : 0
        prev_upper = (prev >= 65 && prev <= 90) ? 1 : 0
        next_lower = (nxt >= 97 && nxt <= 122) ? 1 : 0
        if prev_soft != 0 || (prev_upper != 0 && next_lower != 0)
          raw_store_u8(dst, w, 95)
          w += 1
      raw_store_u8(dst, w, (o + 32) ## u8)
      w += 1
    elsif o == 45
      raw_store_u8(dst, w, 95)
      w += 1
    else
      raw_store_u8(dst, w, o ## u8)
      w += 1
    i += 1
  raw_store_u8(dst, w, 0)
  res = w_rt_string_n_known_ascii(dst, w, 1)
  free(dst)
  res

fn __sched_b64_encode_char(idx, url_safe) (i64, i64) i64
  if idx < 26
    return 65 + idx
  if idx < 52
    return 97 + (idx - 26)
  if idx < 62
    return 48 + (idx - 52)
  if idx == 62
    return url_safe != 0 ? 45 : 43
  url_safe != 0 ? 95 : 47

fn __sched_b64_encode_fast(data, url_safe, padded) (i64, i64, i64) i64
  sc = stack_alloc(32)
  src = 0 ## i64
  n = 0 ## i64
  if __wv_is_array?(data) && WArrayMetaView.at(__wv_arr_ptr(data))$ebits == 8
    am = WArrayMetaView.at(__wv_arr_ptr(data))
    src = (am$slots ## i64) + (am$start ## i64)
    n = am$size ## i64
  else
    d = __wv_is_rope?(data) ? w_rope_flatten(data) : data
    w_str_data(d, sc, sc + 8, sc + 16)
    src = ptr_load_u64(sc, 8) ## i64
    n = ptr_load_u64(sc, 16) ## i64
  if n == 0
    return 0xFFF9_0000_0000_0000
  rem = n % 3
  out_n = padded != 0 ? (((n + 2) / 3) << 2) : (((n / 3) << 2) + (rem != 0 ? (rem + 1) : 0))
  ws = 0 ## i64
  dst = 0 ## i64
  if out_n > 61
    ws = malloc(16 + out_n + 1) ## i64
    dst = ws + 16
  else
    dst = stack_alloc(72)
  i = 0
  j = 0
  while i + 3 <= n
    t = ((raw_load_u8(src, i) ## i64) << 16) | ((raw_load_u8(src, i + 1) ## i64) << 8) | (raw_load_u8(src, i + 2) ## i64)
    raw_store_u8(dst, j, __sched_b64_encode_char((t >> 18) & 63, url_safe) ## u8)
    raw_store_u8(dst, j + 1, __sched_b64_encode_char((t >> 12) & 63, url_safe) ## u8)
    raw_store_u8(dst, j + 2, __sched_b64_encode_char((t >> 6) & 63, url_safe) ## u8)
    raw_store_u8(dst, j + 3, __sched_b64_encode_char(t & 63, url_safe) ## u8)
    i += 3
    j += 4
  if i < n
    t2 = (raw_load_u8(src, i) ## i64) << 16
    if i + 1 < n
      t2 |= (raw_load_u8(src, i + 1) ## i64) << 8
    raw_store_u8(dst, j, __sched_b64_encode_char((t2 >> 18) & 63, url_safe) ## u8)
    raw_store_u8(dst, j + 1, __sched_b64_encode_char((t2 >> 12) & 63, url_safe) ## u8)
    if i + 1 < n
      raw_store_u8(dst, j + 2, __sched_b64_encode_char((t2 >> 6) & 63, url_safe) ## u8)
    elsif padded != 0
      raw_store_u8(dst, j + 2, 61)
    if padded != 0
      raw_store_u8(dst, j + 3, 61)
  if ws != 0
    __sched_heap_string_set_meta(ws, out_n, 1)
    return (0xFFF9_0000_0000_000E | ((ws ## u64) & 0x0000_FFFF_FFFF_FFF0)) ## i64
  w_rt_string_n_known_ascii(dst, out_n, 1)

fn __sched_b64_decode_digit(b, url_safe) (i64, i64) i64
  if b >= 65 && b <= 90
    return b - 65
  if b >= 97 && b <= 122
    return b - 71
  if b >= 48 && b <= 57
    return b + 4
  if url_safe != 0
    return b == 45 ? 62 : (b == 95 ? 63 : -1)
  b == 43 ? 62 : (b == 47 ? 63 : -1)

fn __sched_b64_decode_fast(text, url_safe) (i64, i64) i64
  sc = stack_alloc(32)
  src = 0 ## i64
  n = 0 ## i64
  if __wv_is_array?(text) && WArrayMetaView.at(__wv_arr_ptr(text))$ebits == 8
    am = WArrayMetaView.at(__wv_arr_ptr(text))
    src = (am$slots ## i64) + (am$start ## i64)
    n = am$size ## i64
  else
    d = __wv_is_rope?(text) ? w_rope_flatten(text) : text
    w_str_data(d, sc, sc + 8, sc + 16)
    src = ptr_load_u64(sc, 8) ## i64
    n = ptr_load_u64(sc, 16) ## i64
  while n > 0 && raw_load_u8(src, n - 1) == 61
    n -= 1
  out_n = (n * 3) >> 2
  arr_v = w_array_new_uninit_sized(8, out_n > 0 ? out_n : 1)
  out_am = WArrayMetaView.at(__wv_arr_ptr(arr_v))
  out_am$size = out_n ## i32
  dst = out_am$slots ## i64
  i = 0
  j = 0
  while i + 4 <= n
    d0 = __sched_b64_decode_digit(raw_load_u8(src, i) ## i64, url_safe)
    d1 = __sched_b64_decode_digit(raw_load_u8(src, i + 1) ## i64, url_safe)
    d2 = __sched_b64_decode_digit(raw_load_u8(src, i + 2) ## i64, url_safe)
    d3 = __sched_b64_decode_digit(raw_load_u8(src, i + 3) ## i64, url_safe)
    if (d0 | d1 | d2 | d3) < 0
      w_raise_cstr_msg(url_safe != 0 ? "ArgumentError: base64url: invalid character" : "ArgumentError: base64: invalid character")
    t = (d0 << 18) | (d1 << 12) | (d2 << 6) | d3
    raw_store_u8(dst, j, ((t >> 16) & 255) ## u8)
    raw_store_u8(dst, j + 1, ((t >> 8) & 255) ## u8)
    raw_store_u8(dst, j + 2, (t & 255) ## u8)
    i += 4
    j += 3
  if i < n
    d0 = __sched_b64_decode_digit(raw_load_u8(src, i) ## i64, url_safe)
    d1 = (i + 1 < n) ? __sched_b64_decode_digit(raw_load_u8(src, i + 1) ## i64, url_safe) : 0
    d2 = (i + 2 < n) ? __sched_b64_decode_digit(raw_load_u8(src, i + 2) ## i64, url_safe) : 0
    if (d0 | d1 | d2) < 0
      w_raise_cstr_msg(url_safe != 0 ? "ArgumentError: base64url: invalid character" : "ArgumentError: base64: invalid character")
    t2 = (d0 << 18) | (d1 << 12) | (d2 << 6)
    if j < out_n
      raw_store_u8(dst, j, ((t2 >> 16) & 255) ## u8)
      j += 1
    if j < out_n
      raw_store_u8(dst, j, ((t2 >> 8) & 255) ## u8)
      j += 1
    if j < out_n
      raw_store_u8(dst, j, (t2 & 255) ## u8)
  arr_v

fn __sched_http_is_tchar?(b) (i64) i64
  if (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || (b >= 48 && b <= 57)
    return 1
  if b == 45 || b == 95 || b == 46 || b == 33 || b == 35 || b == 36 || b == 37 || b == 38 || b == 39 || b == 42 || b == 43 || b == 94 || b == 96 || b == 124 || b == 126
    return 1
  0

fn __sched_http_field_end(p, n, k_in) (i64, i64, i64) i64
  k = k_in
  while k + 1 < n
    b = raw_load_u8(p, k) ## i64
    if b == 13 && raw_load_u8(p, k + 1) == 10
      return k
    if !(b == 9 || (b >= 32 && b != 127))
      return -1
    k += 1
  -1

fn __sched_http_name_colon(p, n, k_in) (i64, i64, i64) i64
  start = k_in
  k = k_in
  while k < n && raw_load_u8(p, k) != 58
    b = raw_load_u8(p, k) ## i64
    if b >= 128 || __sched_http_is_tchar?(b) == 0
      return -1
    k += 1
  (k < n && k != start) ? k : -1

fn __sched_http_parse_fast(raw_in) (i64) i64
  raw = __wv_is_rope?(raw_in) ? w_rope_flatten(raw_in) : raw_in
  sc = stack_alloc(32)
  w_str_data(raw, sc, sc + 8, sc + 16)
  p = ptr_load_u64(sc, 8) ## i64
  n = ptr_load_u64(sc, 16) ## i64
  if n < 16
    return 0
  if raw_load_u8(p, 0) != 72 || raw_load_u8(p, 1) != 84 || raw_load_u8(p, 2) != 84 || raw_load_u8(p, 3) != 80 || raw_load_u8(p, 4) != 47 || raw_load_u8(p, 5) != 49 || raw_load_u8(p, 6) != 46 || (raw_load_u8(p, 7) != 49 && raw_load_u8(p, 7) != 48) || raw_load_u8(p, 8) != 32
    return 0
  d0 = (raw_load_u8(p, 9) ## i64) - 48
  d1 = (raw_load_u8(p, 10) ## i64) - 48
  d2 = (raw_load_u8(p, 11) ## i64) - 48
  if d0 < 0 || d0 > 9 || d1 < 0 || d1 > 9 || d2 < 0 || d2 > 9
    return 0
  status = d0 * 100 + d1 * 10 + d2
  if status < 200 || status == 204 || status == 304
    return 0
  line_end = 0 ## i64
  if raw_load_u8(p, 12) == 32
    line_end = __sched_http_field_end(p, n, 13)
    if line_end < 0
      return 0
  elsif raw_load_u8(p, 12) == 13 && raw_load_u8(p, 13) == 10
    line_end = 12
  else
    return 0
  pos = line_end + 2
  has_cl = 0
  expected_len = 0 ## i64
  while pos + 1 < n
    if raw_load_u8(p, pos) == 13 && raw_load_u8(p, pos + 1) == 10
      sep = pos - 2
      if sep >= 262143 || line_end >= 65535
        return 0
      body_len = n - (pos + 2)
      if has_cl != 0 && body_len != expected_len
        return 0
      is_11 = raw_load_u8(p, 7) == 49 ? 1 : 0
      is_ok = (line_end == 15 && raw_load_u8(p, 13) == 79 && raw_load_u8(p, 14) == 75) ? 1 : 0
      packed = status | (is_11 << 10) | (is_ok << 11) | (line_end << 12) | (sep << 28)
      return w_int(packed)
    colon = __sched_http_name_colon(p, n, pos)
    if colon < 0
      return 0
    key_len = colon - pos
    k = colon + 1
    while k < n && (raw_load_u8(p, k) == 32 || raw_load_u8(p, k) == 9)
      k += 1
    val_start = k
    next_crlf = __sched_http_field_end(p, n, val_start)
    if next_crlf < 0
      return 0
    val_end = next_crlf
    while val_end > val_start && (raw_load_u8(p, val_end - 1) == 32 || raw_load_u8(p, val_end - 1) == 9)
      val_end -= 1
    if key_len == 14 && ((raw_load_u8(p, pos) | 32) == 99) && ((raw_load_u8(p, pos + 8) | 32) == 108)
      if ((raw_load_u8(p, pos + 1) | 32) == 111) && ((raw_load_u8(p, pos + 2) | 32) == 110) && ((raw_load_u8(p, pos + 3) | 32) == 116) && ((raw_load_u8(p, pos + 4) | 32) == 101) && ((raw_load_u8(p, pos + 5) | 32) == 110) && ((raw_load_u8(p, pos + 6) | 32) == 116) && raw_load_u8(p, pos + 7) == 45 && ((raw_load_u8(p, pos + 9) | 32) == 101) && ((raw_load_u8(p, pos + 10) | 32) == 110) && ((raw_load_u8(p, pos + 11) | 32) == 103) && ((raw_load_u8(p, pos + 12) | 32) == 116) && ((raw_load_u8(p, pos + 13) | 32) == 104)
        if has_cl != 0 || val_start == val_end || val_end - val_start > 18
          return 0
        cl_v = 0 ## i64
        m = val_start
        while m < val_end
          d = (raw_load_u8(p, m) ## i64) - 48
          if d < 0 || d > 9
            return 0
          cl_v = cl_v * 10 + d
          m += 1
        has_cl = 1
        expected_len = cl_v
    elsif key_len == 17 && ((raw_load_u8(p, pos) | 32) == 116)
      if ((raw_load_u8(p, pos + 1) | 32) == 114) && ((raw_load_u8(p, pos + 2) | 32) == 97) && ((raw_load_u8(p, pos + 3) | 32) == 110) && ((raw_load_u8(p, pos + 4) | 32) == 115) && ((raw_load_u8(p, pos + 5) | 32) == 102) && ((raw_load_u8(p, pos + 6) | 32) == 101) && ((raw_load_u8(p, pos + 7) | 32) == 114) && raw_load_u8(p, pos + 8) == 45 && ((raw_load_u8(p, pos + 9) | 32) == 101) && ((raw_load_u8(p, pos + 10) | 32) == 110) && ((raw_load_u8(p, pos + 11) | 32) == 99) && ((raw_load_u8(p, pos + 12) | 32) == 111) && ((raw_load_u8(p, pos + 13) | 32) == 100) && ((raw_load_u8(p, pos + 14) | 32) == 105) && ((raw_load_u8(p, pos + 15) | 32) == 110) && ((raw_load_u8(p, pos + 16) | 32) == 103)
        return 0
    pos = next_crlf + 2
  0

fn w_string_take_byte_array(bytes, len_wv) (i64, i64) i64
  Tungsten.export!("w_string_take_byte_array")
  mode = __wv_as_int(len_wv)
  if mode <= -8 && mode >= -14
    if mode == -8
      return __sched_b64_encode_fast(bytes, 0, 1)
    if mode == -9
      return __sched_b64_encode_fast(bytes, 1, 0)
    if mode == -10
      return __sched_b64_encode_fast(bytes, 1, 1)
    if mode == -11
      return __sched_b64_encode_fast(bytes, 0, 0)
    if mode == -12
      return __sched_b64_decode_fast(bytes, 0)
    if mode == -13
      return __sched_b64_decode_fast(bytes, 1)
    return __sched_http_parse_fast(bytes)
  if __wv_is_stringy?(bytes) || __wv_is_rope?(bytes)
    if mode == -1
      return __sched_ascii_case(bytes, 1)
    if mode == -2
      return __sched_ascii_case(bytes, 0)
    if mode == -3
      return __sched_ascii_case(bytes, 3)
    if mode == -4
      return __sched_ascii_case(bytes, 2)
    if mode == -5
      return __sched_ascii_squeeze(bytes)
    if mode == -6
      return __sched_ascii_camelize(bytes)
    if mode == -7
      return __sched_ascii_underscore(bytes)
  ap = __sched_as_bytes_arr(bytes)
  am = WArrayMetaView.at(ap)
  len = mode < 0 ? 0 : mode
  sz = am$size ## i64
  if len > sz
    len = sz
  start = am$start ## i64
  flags = am$flags ## i64
  slots = am$slots ## i64
  if len >= sz || start != 0 || (flags & 94) != 2 || slots == (ap + 24) || w_rt_array_has_views(bytes) != 0
    return w_rt_string_n(slots + start, len)
  raw_store_u8(slots, len, 0)
  am$slots = 0
  am$size = 0
  am$cap = 0
  w_rt_string_take(slots, len)

# ---- GC Root Scan Across Signal Traps, Context Locals, Channels, & Goroutines ----

# If the thread with the scheduler state `tls` runs a goroutine and `sp` is on
# that goroutine's stack, scan the stack from there, and the registers the
# scheduler saved when it switched, and return the thread's own stack pointer
# from before the switch. Otherwise return `sp`.
fn w_rt_gc_scan_running_goroutine(tls, sp, range_fn, ctx) (i64, i64, i64, i64) i64
  Tungsten.export!("w_rt_gc_scan_running_goroutine", "i64(ptr,i64,ptr,ptr)")
  g = raw_load_u64(tls, 184) ## i64
  if g == 0
    return sp
  csz = __sched_ctx_size(0)
  lo = raw_load_u64(g, csz) ## i64
  hi = lo + (raw_load_u64(__sched_state_get(0), 704) ## i64)
  if (sp ## u64) < (lo ## u64) || (sp ## u64) >= (hi ## u64)
    return sp
  __sched_call_range_fn(range_fn, sp, hi, ctx)
  __sched_call_range_fn(range_fn, tls + 200, tls + 200 + csz, ctx)
  w_rt_ctx_sp(tls + 200)

fn w_rt_gc_scan_goroutines(root_fn, range_fn, ctx) (i64, i64, i64) i64
  Tungsten.export!("w_rt_gc_scan_goroutines", "void(ptr,ptr,ptr)")
  st = raw_atomic_load_u64(__ll_sched_state_slot()) ## i64
  if st == 0
    return 0
  i = 0
  while i < 32
    sig_cl = raw_load_u64(st, 72 + (i << 3)) ## i64
    if sig_cl != 0
      __sched_call_root_fn(root_fn, sig_cl, ctx)
    i += 1
  nctx = raw_atomic_load_u64(st + 608) ## i64
  if nctx > 0
    pthread_mutex_lock(st + 616)
    if nctx > 256
      nctx = 256
    cn = raw_load_u64(st, 680) ## i64
    while cn != 0
      slots = raw_load_u64(cn, 0) ## i64
      k = 0
      while k < nctx
        sv = ptr_load_u64(slots, k << 3) ## i64
        if sv != 0
          __sched_call_root_fn(root_fn, sv, ctx)
        k += 1
      cn = raw_load_u64(cn, 8) ## i64
    pthread_mutex_unlock(st + 616)
  pthread_mutex_lock(st + 1192)
  cn2 = raw_load_u64(st, 1256) ## i64
  while cn2 != 0
    ch = raw_load_u64(cn2, 0) ## i64
    if ch != 0
      pthread_mutex_lock(ch + 88)
      buf = raw_load_u64(ch, 8) ## i64
      cnt = raw_load_u64(ch, 24) ## i64
      if buf != 0 && cnt > 0
        cap2 = raw_load_u64(ch, 16) ## i64
        if cap2 == 0
          __sched_call_root_fn(root_fn, ptr_load_u64(buf, 0) ## i64, ctx)
        else
          idx = raw_load_u64(ch, 32) ## i64
          k = 0
          while k < cnt
            __sched_call_root_fn(root_fn, ptr_load_u64(buf, idx << 3) ## i64, ctx)
            idx += 1
            if idx == cap2
              idx = 0
            k += 1
      pthread_mutex_unlock(ch + 88)
    cn2 = raw_load_u64(cn2, 8) ## i64
  pthread_mutex_unlock(st + 1192)
  pthread_mutex_lock(st + 1080)
  stk_sz = raw_load_u64(st, 704) ## i64
  gcnt = raw_load_u64(st, 1152) ## i64
  garr = raw_load_u64(st, 1144) ## i64
  csz = __sched_ctx_size(0)
  k = 0
  while k < gcnt
    g = ptr_load_u64(garr, k << 3) ## i64
    if g != 0
      gst = __sched_sext32(raw_atomic_load_u32(g + csz + 8) ## i64)
      if gst != 4
        gcl = raw_load_u64(g, csz + 16) ## i64
        gres = raw_load_u64(g, csz + 24) ## i64
        if gcl != 0
          __sched_call_root_fn(root_fn, gcl, ctx)
        if gres != 0
          __sched_call_root_fn(root_fn, gres, ctx)
        __sched_call_range_fn(range_fn, g, g + csz, ctx)
        stk_lo = raw_load_u64(g, csz + 0) ## i64
        if stk_lo != 0 && stk_sz > 0
          stk_hi = stk_lo + stk_sz
          gsp = w_rt_ctx_sp(g)
          if gst != 2 && (gsp ## u64) >= (stk_lo ## u64) && (gsp ## u64) < (stk_hi ## u64)
            __sched_call_range_fn(range_fn, gsp, stk_hi, ctx)
          else
            __sched_call_range_fn(range_fn, stk_lo, stk_hi, ctx)
    k += 1
  pthread_mutex_unlock(st + 1080)
  0
