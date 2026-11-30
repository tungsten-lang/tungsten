# Idiomatic Native Tungsten Terminal & HID Input Multiplexing Runtime
# Replaces runtime/terminal_input.c (w_term_raw_enable, w_term_raw_disable,
# w_read_key, w_isatty_stdin, w_isatty_stdout, w_term_cols, w_hid_ring_push,
# w_input_poll).

fn __term_ioctl_winsz(fd, req, ws_ptr) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fd32 = trunc i64 %fd to i32
      %p = inttoptr i64 %ws_ptr to ptr
      %r = call i32 (i32, i64, ...) @ioctl(i32 %fd32, i64 %req, ptr %p)
      %r64 = sext i32 %r to i64
      ret i64 %r64
  IR

on macos
  fn __term_configure_raw(work) (i64) i64
    # Darwin struct termios: c_iflag u64 @ 0, c_lflag u64 @ 24, c_cc @ 32, VMIN=16, VTIME=17
    raw_store_u64(work, 24, raw_load_u64(work, 24) & (0xFFFF_FFFF_FFFF_FFFF ^ 0x588))
    raw_store_u64(work, 0, raw_load_u64(work, 0) & (0xFFFF_FFFF_FFFF_FFFF ^ 0x332))
    raw_store_u8(work, 48, 1)
    raw_store_u8(work, 49, 0)
    0

  fn __term_tiocgwinsz() i64
    0x4008_7468

on linux
  fn __term_configure_raw(work) (i64) i64
    # Linux struct termios: c_iflag u32 @ 0, c_lflag u32 @ 12, c_cc @ 17, VMIN=6, VTIME=5
    raw_store_u32(work, 12, (raw_load_u32(work, 12) & (0xFFFF_FFFF ^ 0x800B)) ## u32)
    raw_store_u32(work, 0, (raw_load_u32(work, 0) & (0xFFFF_FFFF ^ 0x532)) ## u32)
    raw_store_u8(work, 23, 1)
    raw_store_u8(work, 22, 0)
    0

  fn __term_tiocgwinsz() i64
    0x5413

# Lazy-allocated 1312-byte state block at `@__w_rt_term_state`:
#   +0..+7      : raw_active (u64)
#   +8..+11     : hid_head (atomic u32)
#   +12..+15    : hid_tail (atomic u32)
#   +16..+143   : saved_termios (128B)
#   +144..+271  : work_termios (128B)
#   +272..+1295 : hid_ring[256] (u32)
fn __term_state_get() i64
  slot = __ll_term_state_slot()
  p = raw_atomic_load_u64(slot) ## i64
  if p != 0
    return p
  nb = calloc(1, 1312) ## i64
  if nb == 0
    return 0
  if raw_atomic_cas_u64(slot, 0 ## u64, nb ## u64) != 0
    return nb
  free(nb)
  raw_atomic_load_u64(slot) ## i64

fn w_term_raw_enable() i64
  Tungsten.export!("w_term_raw_enable")
  if isatty(0) == 0
    return 0
  st = __term_state_get()
  if st == 0 || raw_load_u64(st, 0) != 0
    return 0
  saved = st + 16
  work = st + 144
  if tcgetattr(0, saved) != 0
    return 0
  memcpy(work, saved, 128)
  __term_configure_raw(work)
  if tcsetattr(0, 0, work) != 0
    return 0
  raw_store_u64(st, 0, 1)
  0

fn w_term_raw_disable() i64
  Tungsten.export!("w_term_raw_disable")
  st = __term_state_get()
  if st != 0 && raw_load_u64(st, 0) != 0
    tcsetattr(0, 1, st + 16)
    raw_store_u64(st, 0, 0)
  0

fn w_read_key() i64
  Tungsten.export!("w_read_key")
  w_flush()
  buf = stack_alloc(8)
  n = read(0, buf, 1)
  if n <= 0
    return __wv_box_int(-1)
  __wv_box_int(raw_load_u8(buf, 0) ## i64)

fn w_isatty_stdin() i64
  Tungsten.export!("w_isatty_stdin")
  isatty(0) != 0 ? 2 : 1

fn w_isatty_stdout() i64
  Tungsten.export!("w_isatty_stdout")
  isatty(1) != 0 ? 2 : 1

fn w_term_cols() i64
  Tungsten.export!("w_term_cols")
  ws = stack_alloc(16)
  memset(ws, 0, 16)
  r = __term_ioctl_winsz(1, __term_tiocgwinsz(), ws)
  cols = raw_load_u16(ws, 2) ## i64
  (r == 0 && cols > 0) ? __wv_box_int(cols) : __wv_box_int(80)

fn w_hid_ring_push(ev_packed) (i64) i64
  Tungsten.export!("w_hid_ring_push", "void(i32)")
  st = __term_state_get()
  if st == 0
    return 0
  tail = raw_atomic_load_u32(st + 12) ## i64
  nxt = (tail + 1) & 255
  if nxt == (raw_atomic_load_u32(st + 8) ## i64)
    return 0
  raw_store_u32(st + 272, tail << 2, (ev_packed & 0xFFFF_FFFF) ## u32)
  raw_atomic_store_u32(st + 12, nxt ## u32)
  pipe_p = __ll_hid_pipe_addr()
  wfd = raw_load_i32(pipe_p, 4)
  if wfd >= 0
    raw_store_u8(st, 264, 1)
    write(wfd, st + 264, 1)
  0

fn __term_hid_ring_pop_encoded(st) (i64) i64
  if st == 0
    return -1
  head = raw_atomic_load_u32(st + 8) ## i64
  if head == (raw_atomic_load_u32(st + 12) ## i64)
    return -1
  ev = raw_load_u32(st + 272, head << 2) ## i64
  raw_atomic_store_u32(st + 8, ((head + 1) & 255) ## u32)
  ((ev & 255) << 16) | (((ev >> 8) & 255) << 8) | ((ev >> 16) & 255)

fn w_input_poll(timeout_ms) (i64) i64
  Tungsten.export!("w_input_poll")
  w_flush()
  st = __term_state_get()
  ev = __term_hid_ring_pop_encoded(st)
  if ev >= 0
    return __wv_box_int(ev)
  scratch = stack_alloc(96)
  memset(scratch, 0, 16)
  raw_store_u16(scratch, 4, 1)
  pipe_p = __ll_hid_pipe_addr()
  rfd = raw_load_i32(pipe_p, 0)
  raw_store_u32(scratch, 8, rfd ## u32)
  raw_store_u16(scratch, 12, 1)
  nfds = rfd >= 0 ? 2 : 1
  ms_i = __wv_is_int?(timeout_ms) ? __wv_as_int(timeout_ms) : timeout_ms
  gc_blk = __rt_gc_blocking_enter()
  pr = poll(scratch, nfds, ms_i ## i32)
  __rt_gc_blocking_leave(gc_blk)
  if pr <= 0
    return __wv_box_int(-1)
  if nfds == 2 && (raw_load_u16(scratch, 14) & 1) != 0
    while read(rfd, scratch + 32, 64) > 0
      nfds = nfds
  ev2 = __term_hid_ring_pop_encoded(st)
  if ev2 >= 0
    return __wv_box_int(ev2)
  if (raw_load_u16(scratch, 6) & 1) != 0
    k = read(0, scratch + 24, 1)
    return k <= 0 ? __wv_box_int(-2) : __wv_box_int(raw_load_u8(scratch, 24) ## i64)
  __wv_box_int(-1)
