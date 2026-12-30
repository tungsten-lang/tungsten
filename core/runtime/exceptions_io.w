# Idiomatic native Tungsten Exceptions, Block Return, Ownership/Disposal,
# Stdio/CLI, Sandbox, File/FileHandle, Mmap, Digest64, and Source Locations.

# Tail of WExceptionFrame immediately after platform `jmp_buf buf`
# (offset 192 on macOS arm64, 200 on Linux x86_64, 312 on Linux arm64).
+ WExceptionFrameTail
  - data (raw)
    u64 prev
    u64 pool_next
    u64 error
    i32 cleanup_depth
    u32 block_refs
    u8  heap_owned
    u8  on_stack
    u8  discard_error
    u8  runs_ensure
    u8[4] _pad

# Tail of WBlockReturnFrame immediately after `jmp_buf buf`.
+ WBlockReturnTail
  - data (raw)
    u64 prev
    u64 exception_stack
    i32 cleanup_depth
    i32 active
    u64 val
    u32 gen
    u32 mapped

+ WCleanupEntryView
  - data (raw)
    u64 val
    u64 fn_ptr

+ WMmapMetaView
  - data (raw)
    u8  mtype
    u8  closed
    u16 _pad0
    i32 _pad1
    u64 data
    i64 size

+ WLocFileEntryView
  - data (raw)
    u64 path_ptr
    u64 line_at
    u64 col_at
    i64 byte_len

fn __jmpbuf_bytes() i64
  Tungsten.alwaysinline!
  on macos
    return 192
  on linux && x86_64
    return 200
  on linux && arm64
    return 312
  256

fn __as_nul_cstr_alloc(wv) (i64) i64
  Tungsten.inline!
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  if __wv_is_rope?(wv)
    wv = w_rope_flatten(wv)
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  n = __str_ptr_len_fast(wv, ((wv ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  buf = malloc(n + 1) ## i64
  if n > 0
    memcpy(buf, p, n)
  raw_store_u8(buf, n, 0)
  buf

# ---- Recycle Cleanup Stack ----

fn w_cleanup_push(val, fn_ptr) (i64, i64) i64
  Tungsten.export!("w_cleanup_push", "void(i64,ptr)")
  Tungsten.inline!
  tls = WRtCoreTls.at(__rt_tls())
  top = tls$cleanup_top ## i64
  cap = tls$cleanup_cap ## i64
  buf = tls$cleanup_buf_ptr ## i64
  if top >= cap
    ncap = (cap == 0 ? 64 : cap * 2) ## i64
    buf = realloc(buf, ncap << 4) ## i64
    tls$cleanup_buf_ptr = buf ## u64
    tls$cleanup_cap = ncap
  ev = WCleanupEntryView.at(buf + (top << 4))
  ev$val = val ## u64
  ev$fn_ptr = fn_ptr ## u64
  tls$cleanup_top = top + 1
  0

fn w_cleanup_pop() i64
  Tungsten.export!("w_cleanup_pop", "void")
  Tungsten.alwaysinline!
  tls = WRtCoreTls.at(__rt_tls())
  top = tls$cleanup_top
  if top > 0
    tls$cleanup_top = top - 1
  0

fn __cleanup_unwind_to(tls_addr, target_in) (i64, i64) i64
  Tungsten.cold!
  tls = WRtCoreTls.at(tls_addr)
  target = target_in < 0 ? 0 : target_in
  buf = tls$cleanup_buf_ptr ## i64
  while tls$cleanup_top > target
    ntop = (tls$cleanup_top - 1) ## i64
    tls$cleanup_top = ntop
    if buf != 0
      ev = WCleanupEntryView.at(buf + (ntop << 4))
      ccall_nobox("__rt_call_void1", ev$fn_ptr ## i64, ev$val ## i64)
  0

# ---- Exception Frames & Unwinding ----

fn __exc_recycle_frame(tls_addr, jb, frame) (i64, i64, i64) i64
  tls = WRtCoreTls.at(tls_addr)
  ft = WExceptionFrameTail.at(frame + jb)
  ft$heap_owned = 0
  ft$pool_next = tls$exc_frame_pool
  tls$exc_frame_pool = frame ## u64
  0

fn w_exception_frame_push(frame) (i64) i64
  Tungsten.export!("w_exception_frame_push", "void(ptr)")
  Tungsten.inline!
  jb = __jmpbuf_bytes()
  tls = WRtCoreTls.at(__rt_tls())
  ft = WExceptionFrameTail.at(frame + jb)
  ft$prev = ccall_nobox("__rt_exc_stack_get") ## u64
  ft$error = 0
  ft$cleanup_depth = tls$cleanup_top ## i32
  ft$block_refs = 0
  ft$heap_owned = 0
  ft$on_stack = 1
  ft$discard_error = 0
  ft$runs_ensure = 0
  ccall_nobox("__rt_exc_stack_set", frame)
  0

fn w_exception_push() i64
  Tungsten.export!("w_exception_push", "ptr", keep: true)
  Tungsten.inline!
  jb = __jmpbuf_bytes()
  tls_addr = __rt_tls()
  tls = WRtCoreTls.at(tls_addr)
  frame = tls$exc_frame_pool ## i64
  if frame != 0
    tls$exc_frame_pool = WExceptionFrameTail.at(frame + jb)$pool_next
  else
    frame = calloc(1, jb + 40) ## i64
  w_exception_frame_push(frame)
  WExceptionFrameTail.at(frame + jb)$heap_owned = 1
  frame

fn w_exception_push_discard() i64
  Tungsten.export!("w_exception_push_discard", "ptr")
  Tungsten.inline!
  frame = w_exception_push()
  WExceptionFrameTail.at(frame + __jmpbuf_bytes())$discard_error = 1
  frame

# A frame whose handler runs an `ensure` body. A `return` or `break` out of a
# block stops there on its way out (__leave_to).
fn w_exception_push_ensure() i64
  Tungsten.export!("w_exception_push_ensure", "ptr")
  Tungsten.inline!
  frame = w_exception_push()
  WExceptionFrameTail.at(frame + __jmpbuf_bytes())$runs_ensure = 1
  frame

fn w_exception_wants_error() i64
  Tungsten.export!("w_exception_wants_error")
  Tungsten.alwaysinline!
  es = ccall_nobox("__rt_exc_stack_get")
  if es == 0
    return 1
  WExceptionFrameTail.at(es + __jmpbuf_bytes())$discard_error == 0 ? 1 : 0

fn w_exception_error() i64
  Tungsten.export!("w_exception_error")
  Tungsten.alwaysinline!
  es = ccall_nobox("__rt_exc_stack_get")
  if es == 0
    return 0
  WExceptionFrameTail.at(es + __jmpbuf_bytes())$error ## i64

fn w_exception_pop() i64
  Tungsten.export!("w_exception_pop", "void")
  Tungsten.inline!
  es = ccall_nobox("__rt_exc_stack_get")
  if es != 0
    jb = __jmpbuf_bytes()
    ft = WExceptionFrameTail.at(es + jb)
    ccall_nobox("__rt_exc_stack_set", ft$prev ## i64)
    ft$on_stack = 0
    if ft$heap_owned != 0 && ft$block_refs == 0
      __exc_recycle_frame(__rt_tls(), jb, es)
  0

fn __br_deactivate(tls_addr, jb, br) (i64, i64, i64) i64
  bt = WBlockReturnTail.at(br + jb)
  if bt$active == 0
    return 0
  bt$active = 0
  ef = bt$exception_stack ## i64
  if ef != 0
    ft = WExceptionFrameTail.at(ef + jb)
    if ft$block_refs > 0
      nb = ft$block_refs - 1
      ft$block_refs = nb
      if nb == 0 && ft$heap_owned != 0 && ft$on_stack == 0
        __exc_recycle_frame(tls_addr, jb, ef)
  0

# ---- Where an uncaught error happened ----
#
# The compiler emits tables of every function and method call with its source
# file and line (compiler/lib/emitter/analysis.w), and the program registers
# their addresses when it starts. --release programs have none.
#
# A `raise` statement stores its position just before it calls w_raise. For an
# error the runtime raises itself, w_raise keeps the return addresses on the
# stack, and the printer looks them up in the table Cinder wrote
# (bits/tungsten-cinder/lib/ll_sites.w). Only the program's own calls are in
# that table, so the first match is the line of the program that led there.

fn w_trace_tables(tables) (i64) i64
  Tungsten.export!("w_trace_tables", "void(ptr)")
  WRtCoreState.at(__rt_state())$trace_tables = tables ## u64
  0

fn __trace_table(i) (i64) i64
  tables = WRtCoreState.at(__rt_state())$trace_tables ## i64
  tables == 0 ? 0 : (raw_load_u64(tables, i * 8) ## i64)

fn __trace_loc_set(file_cstr, line, col) (i64, i64, i64) i64
  tls = WRtCoreTls.at(__rt_tls())
  tls$current_file = file_cstr ## u64
  tls$current_line = line
  tls$current_col = col
  tls$loc_error = 0
  0

# A method that does not exist: the location is that of the call whose inline
# cache slot missed. Rows are { i32 slot, i32 file, i32 line, i32 col }, sorted by
# slot; a slot is 24 bytes.
fn __trace_loc_from_miss() i64
  Tungsten.cold!
  Tungsten.noinline!
  __trace_loc_set(0, 0, 0)
  slot = WRtCoreTls.at(__rt_tls())$last_miss_slot ## i64
  if slot == 0 || __trace_table(4) == 0
    return 0
  base = __os_call_fn0_i64(__trace_table(7)) ## i64
  if slot < base || (slot - base) % 24 != 0
    return 0
  want = (slot - base) / 24 ## i64
  rows = __trace_table(4) ## i64
  lo = 0 ## i64
  hi = (raw_load_i32(__trace_table(5), 0) ## i64) - 1
  while lo <= hi
    mid = (lo + hi) / 2 ## i64
    row = rows + mid * 16 ## i64
    id = raw_load_i32(row, 0) ## i64
    if id == want
      file = raw_load_u64(__trace_table(6), (raw_load_i32(row, 4) ## i64) * 8) ## i64
      return __trace_loc_set(file, raw_load_i32(row, 8) ## i64, raw_load_i32(row, 12) ## i64)
    if id < want
      lo = mid + 1
    else
      hi = mid - 1
  0

fn __trace_put(wv) (i64) i64
  cstr = __as_nul_cstr_alloc(wv)
  write(2, cstr, strlen(cstr))
  free(cstr)
  0

# "file:line:col", without what is not known (a block's function has no line)
fn __trace_place(file_cstr, line, col) (i64, i64, i64) i64
  if line <= 0
    return w_string(file_cstr)
  s = w_str_concat(w_str_concat(w_string(file_cstr), wvalue_bits(":")), w_int_to_s_fast(line))
  if col > 0
    s = w_str_concat(w_str_concat(s, wvalue_bits(":")), w_int_to_s_fast(col))
  s

# Is `sym` the function `symbol` (__wy_ and its hash), called `name`? It has a
# second symbol at its address, `w:name` or, when the name is taken,
# `w:name [hash]` (profile_symbol_alias_lines in compiler/lib/emitter/artifact.w),
# and dladdr answers either.
fn __trace_symbol?(sym, symbol, name) (i64, i64, i64) i64
  return 1 if strcmp(symbol, sym) == 0
  return 0 if raw_load_u8(sym, 0) != 119 || raw_load_u8(sym, 1) != 58
  n = strlen(name) ## i64
  return 0 if strncmp(sym + 2, name, n) != 0
  rest = sym + 2 + n ## i64
  return 1 if raw_load_u8(rest, 0) == 0
  return 0 if raw_load_u8(rest, 0) != 32 || raw_load_u8(rest, 1) != 91
  strncmp(rest + 2, symbol + 5, strlen(symbol) - 5) == 0 ? 1 : 0

# One "  at name (file:line)" per Tungsten function on the stack, innermost
# first. A frame is known by its symbol: rows are { i32 symbol, i32 name,
# i32 file, i32 line, i32 kind }, the first two offsets into the string table.
# Runtime functions are not in the table and do not print. The innermost
# function is where the error was raised: it shows that place, the others show
# where they are defined.
# macOS only: elsewhere dladdr sees just the dynamic symbols.
fn __trace_print_frames(file_cstr, line, col) (i64, i64, i64) i64
  on macos
    rows = __trace_table(0) ## i64
    if rows == 0
      return 0
    nfns = raw_load_i32(__trace_table(1), 0) ## i64
    strtab = __trace_table(2) ## i64
    pcs = stack_alloc(512) ## i64
    info = stack_alloc(32) ## i64
    n = (ccall_nobox("backtrace", pcs, 64) ## i64) & 0xFFFF_FFFF ## i64
    i = 0 ## i64
    while i < n
      # a return address can be the first byte after the function
      pc = (raw_load_u64(pcs, i * 8) ## i64) - 1 ## i64
      raw_store_u64(info, 16, 0)
      ccall_nobox("dladdr", pc, info)
      sym = raw_load_u64(info, 16) ## i64
      k = 0 ## i64
      while sym != 0 && k < nfns
        row = rows + k * 20 ## i64
        if __trace_symbol?(sym, strtab + (raw_load_u32(row, 0) ## i64), strtab + (raw_load_u32(row, 4) ## i64)) != 0
          # Frame 0 is this runtime function. Under a program function's name,
          # the executable has no local symbols (Cinder) and every name is wrong.
          return 0 if i == 0
          if line > 0
            place = __trace_place(file_cstr, line, col)
            line = 0
          else
            fpath = raw_load_u64(__trace_table(3), (raw_load_i32(row, 8) ## i64) * 8) ## i64
            place = __trace_place(fpath, raw_load_i32(row, 12) ## i64, 0)
          s = w_str_concat(wvalue_bits("  at "), w_string(strtab + (raw_load_u32(row, 4) ## i64)))
          s = w_str_concat(w_str_concat(s, wvalue_bits(" (")), place)
          __trace_put(w_str_concat(s, wvalue_bits(")\n")))
          break
        k += 1
      i += 1
  0

fn __trace_frame_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = call ptr @llvm.frameaddress.p0(i32 0)
      %r = ptrtoint ptr %fp to i64
      ret i64 %r
  IR

# Keep the return addresses of the innermost 32 frames in raise_pcs. A frame
# record is the caller's frame record, then the return address. C code without
# frame pointers can leave anything there, so a record must lie just above the
# one before it, inside the stack.
fn __trace_capture(tls_addr) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  tls = WRtCoreTls.at(tls_addr)
  buf = tls$raise_pcs ## i64
  if buf == 0
    buf = calloc(33, 8) ## i64
    if buf == 0
      return 0
    tls$raise_pcs = buf ## u64
  gc = ptr_load_u64(__ll_gc_tls_slot()) ## i64
  top = gc >= 16 ? (WThreadGcView.at(gc)$stack_top ## i64) : 0 ## i64
  fp = __trace_frame_addr(0) ## i64
  n = 0 ## i64
  while n < 32
    n += 1
    raw_store_u64(buf, n * 8, raw_load_u64(fp, 8))
    up = raw_load_u64(fp, 0) ## i64
    if up <= fp || up - fp > 1048576 || (up & 15) != 0 || (top > fp && up > top - 16)
      break
    fp = up
  raw_store_u64(buf, 0, n)
  0

# The row { u32 offset, u32 line, u32 column, u32 name } of the call that
# returns to `pc`, or 0. ll_sites.w describes the table.
fn __trace_site(pc) (i64) i64
  table = __trace_table(8) ## i64
  if table == 0
    return 0
  nfns = raw_load_u64(table, 0) ## i64
  best = 0 ## i64
  best_addr = 0 ## i64
  i = 0 ## i64
  while i < nfns
    entry = table + 24 + i * 16 ## i64
    addr = raw_load_u64(entry, 0) ## i64
    if addr < pc && addr > best_addr
      best = entry
      best_addr = addr
    i += 1
  if best == 0
    return 0
  row = (raw_load_u64(table, 8) ## i64) + (raw_load_u32(best, 8) ## i64) * 16 ## i64
  n = raw_load_u32(best, 12) ## i64
  while n > 0
    if best_addr + (raw_load_u32(row, 0) ## i64) == pc
      return row
    row += 16
    n -= 1
  0

# The source file of a function, by its symbol, or 0.
fn __trace_file_of(sym) (i64) i64
  rows = __trace_table(0) ## i64
  if rows == 0
    return 0
  n = raw_load_i32(__trace_table(1), 0) ## i64
  strtab = __trace_table(2) ## i64
  while n > 0
    if strcmp(strtab + (raw_load_u32(rows, 0) ## i64), sym) == 0
      return raw_load_u64(__trace_table(3), (raw_load_i32(rows, 8) ## i64) * 8) ## i64
    rows += 20
    n -= 1
  0

# Point current_* at the program's innermost call on the kept stack, if the
# table knows one.
fn __trace_loc_from_pcs(tls_addr) (i64) i64
  buf = WRtCoreTls.at(tls_addr)$raise_pcs ## i64
  if buf == 0
    return 0
  n = raw_load_u64(buf, 0) ## i64
  i = 1 ## i64
  while i <= n
    row = __trace_site(raw_load_u64(buf, i * 8) ## i64) ## i64
    if row != 0
      name = (raw_load_u64(__trace_table(8), 16) ## i64) + (raw_load_u32(row, 12) ## i64) ## i64
      # `=` and a path, or the function whose file it is
      file = raw_load_u8(name) == 61 ? name + 1 : __trace_file_of(name) ## i64
      if file != 0
        return __trace_loc_set(file, raw_load_u32(row, 4) ## i64, raw_load_u32(row, 8) ## i64)
    i += 1
  0

fn __trace_spaces(n) (i64) i64
  while n > 0
    __trace_put(wvalue_bits(" "))
    n -= 1
  0

# "3 | text", or "  | " for the line under it (n = 0)
fn __trace_gutter(n, width) (i64, i64) i64
  if n > 0
    s = w_int_to_s_fast(n) ## i64
    __trace_spaces(width - (w_string_byte_length(s) ## i64))
    __trace_put(s)
  else
    __trace_spaces(width)
  __trace_put(wvalue_bits(" |"))

# The source around the error with a caret under it, laid out like a compile
# error (compiler/lib/error_formatter.w): two lines before, and up to two after
# that are not blank. Nothing when the file cannot be read.
fn __trace_print_source(file_cstr, line, col, width) (i64, i64, i64, i64) i64
  if __sandbox_active?()
    return 0
  text_wv = __w_read_file(w_string(file_cstr)) ## i64
  if text_wv == 0
    return 0
  text = __as_nul_cstr_alloc(text_wv) ## i64
  at = text ## i64
  n = 1 ## i64
  while raw_load_u8(at, 0) != 0 && n <= line + 2
    len = 0 ## i64
    blank = true
    while raw_load_u8(at, len) != 0 && raw_load_u8(at, len) != 10
      blank = false if raw_load_u8(at, len) != 32
      len += 1
    break if n > line && blank
    if n == line || n == line - 1 || n == line - 2 || n > line
      if n == line - 2 || (n == line - 1 && line == 2) || (n == 1 && line == 1)
        __trace_gutter(0, width)
        __trace_put(wvalue_bits("\n"))
      __trace_gutter(n, width)
      __trace_put(wvalue_bits(" "))
      write(2, at, len)
      __trace_put(wvalue_bits("\n"))
      if n == line && col > 0
        __trace_gutter(0, width)
        __trace_spaces(col)
        __trace_put(wvalue_bits("^\n"))
    at += len
    at += 1 if raw_load_u8(at, 0) == 10
    n += 1
  free(text)
  0

fn __trace_print() i64
  Tungsten.cold!
  Tungsten.noinline!
  tls_addr = __rt_tls()
  tls = WRtCoreTls.at(tls_addr)
  __trace_loc_from_pcs(tls_addr)
  file = tls$current_file ## i64
  line = file == 0 ? 0 : (tls$current_line ## i64) ## i64
  col = tls$current_col ## i64
  if line > 0
    width = w_string_byte_length(w_int_to_s_fast(line + 2)) ## i64
    __trace_spaces(width + 1)
    s = w_str_concat(wvalue_bits("--> "), __trace_place(file, line, col))
    __trace_put(w_str_concat(s, wvalue_bits("\n")))
    __trace_print_source(file, line, col, width)
  __trace_print_frames(file, line, col)

# A new error: note where it was raised. The position stays with it, so that
# w_reraise can pass it on from an ensure block or a rescue that does not
# match. (msg is 0 when the handler does not use the error.)
fn __trace_new_error(tls_addr, msg) (i64, i64) i64
  tls = WRtCoreTls.at(tls_addr)
  # current_* still belongs to an earlier error
  if tls$loc_error != 0
    tls$current_line = 0
  err = msg ## u64
  if msg == 0
    err = 1
  tls$loc_error = err
  if tls$raise_pcs != 0
    raw_store_u64(tls$raise_pcs ## i64, 0, 0)
  if msg == 0 || __trace_table(8) == 0
    return 0
  # A `raise` in core shows the call that led there.
  core = stack_alloc(8)
  ptr_store_u64(core, 0, 0x2F65_726F_632F ## u64)   # "/core/", not allocated anew for each raise
  if tls$current_line == 0 || (ccall_nobox("strstr", tls$current_file ## i64, core) ## i64) != 0
    __trace_capture(tls_addr)
  0

fn w_raise(msg) (i64) i64
  Tungsten.export!("w_raise", "void")
  Tungsten.cold!
  Tungsten.noinline!
  __trace_new_error(__rt_tls(), msg)
  __raise(msg)

# Raise a caught error again, from the place it was first raised.
fn w_reraise(msg) (i64) i64
  Tungsten.export!("w_reraise", "void")
  Tungsten.cold!
  Tungsten.noinline!
  w_leave_again(msg)
  tls = WRtCoreTls.at(__rt_tls())
  if msg != 0 && (tls$loc_error ## i64) != msg
    # another error was raised and caught in between
    tls$current_line = 0
    tls$loc_error = msg ## u64
    if tls$raise_pcs != 0
      raw_store_u64(tls$raise_pcs ## i64, 0, 0)
  __raise(msg)

# What to print for an error that nothing rescued: an error object shows its class,
# as the string that stands for it in programs without the class does
# (w_raise_error_value).
fn __uncaught_text(err) (i64) i64
  s = w_to_s(err) ## i64
  if !__wv_is_instance?(err)
    return s
  base = ccall_nobox("w_class_by_name", wvalue_bits("Exception")) ## i64
  if base == 0 || w_value_is_a(err, base) != 2
    return s
  name = w_type_name(err) ## i64
  if (w_string_byte_length(s) ## i64) == 0
    return name
  w_str_concat(w_str_concat(name, wvalue_bits(": ")), s)

fn __raise(msg) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  __addr_nl = stack_alloc(8)
  es = ccall_nobox("__rt_exc_stack_get")
  jb = __jmpbuf_bytes()
  tls_addr = __rt_tls()
  tls = WRtCoreTls.at(tls_addr)
  if es == 0
    fflush(ccall_nobox("__rt_stdout_ptr"))
    s = __uncaught_text(msg)
    cstr = __as_nul_cstr_alloc(s)
    err_fd = 2
    write(err_fd ## i32, cstr, strlen(cstr))
    free(cstr)
    nl = 10 ## u8
    raw_store_u8(__addr_nl, nl ## i64)
    write(err_fd ## i32, __addr_nl, 1)
    nl = raw_load_u8(__addr_nl) ## u8
    __trace_print()
    __c_exit(1)
    return 0
  while tls$block_return_stack != 0
    br = tls$block_return_stack ## i64
    bt = WBlockReturnTail.at(br + jb)
    saved = bt$exception_stack ## i64
    while saved != 0 && saved != es
      saved = WExceptionFrameTail.at(saved + jb)$prev ## i64
    if saved == 0
      break
    __br_deactivate(tls_addr, jb, br)
    tls$block_return_stack = bt$prev
    __br_free(br, jb)
  ft = WExceptionFrameTail.at(es + jb)
  __cleanup_unwind_to(tls_addr, ft$cleanup_depth ## i64)
  ft$error = msg ## u64
  _longjmp(es, 1)
  0

-> w_raise_cstr_msg(msg_str) i64
  Tungsten.cold!
  Tungsten.noinline!
  __raise_tagged(wvalue_bits(msg_str))
  0

fn w_raise_discardable_cstr(cstr_ptr) (i64) i64
  Tungsten.export!("w_raise_discardable_cstr", "void(ptr)")
  Tungsten.cold!
  if w_exception_wants_error() == 0
    return w_raise(0)
  __raise_tagged(w_string(cstr_ptr))

# ---- Non-Local Block Return ----

# A frame can straddle the first GC.enable, including during unwinding.
fn __br_free(frame, jb) (i64, i64) i64
  Tungsten.inline!
  owner = WBlockReturnTail.at(frame + jb)$mapped != 0 ? __gc_allocator() : 0
  __gc_buffer_free(owner, frame)

fn w_block_return_push() i64
  Tungsten.export!("w_block_return_push", "ptr")
  jb = __jmpbuf_bytes()
  tls = WRtCoreTls.at(__rt_tls())
  owner = __gc_new_owner()
  frame = __gc_buffer_alloc(owner, jb + 40, true)
  bt = WBlockReturnTail.at(frame + jb)
  bt$mapped = owner != 0 ? 1 : 0
  count = (tls$block_return_count ## i64) + 1
  tls$block_return_count = count ## u64
  bt$gen = count ## u32
  bt$prev = tls$block_return_stack
  es = ccall_nobox("__rt_exc_stack_get")
  bt$exception_stack = es ## u64
  if es != 0
    ft = WExceptionFrameTail.at(es + jb)
    ft$block_refs = ft$block_refs + 1
  bt$cleanup_depth = tls$cleanup_top ## i32
  bt$val = 0
  bt$active = 1
  tls$block_return_stack = frame ## u64
  frame

fn w_block_return_pop(buf_ptr) (i64) i64
  Tungsten.export!("w_block_return_pop", "void(ptr)")
  if buf_ptr == 0
    return 0
  jb = __jmpbuf_bytes()
  tls_addr = __rt_tls()
  tls = WRtCoreTls.at(tls_addr)
  __br_deactivate(tls_addr, jb, buf_ptr)
  top = tls$block_return_stack ## i64
  if top == buf_ptr
    tls$block_return_stack = WBlockReturnTail.at(buf_ptr + jb)$prev
    __br_free(buf_ptr, jb)
    return 0
  cur = top ## i64
  while cur != 0
    ct = WBlockReturnTail.at(cur + jb)
    if (ct$prev ## i64) == buf_ptr
      ct$prev = WBlockReturnTail.at(buf_ptr + jb)$prev
      __br_free(buf_ptr, jb)
      return 0
    cur = ct$prev ## i64
  0

fn w_block_return_bits(buf_ptr) (i64) i64
  Tungsten.export!("w_block_return_bits", "i64(ptr)")
  if buf_ptr == 0
    return 0
  jb = __jmpbuf_bytes()
  gen16 = (WBlockReturnTail.at(buf_ptr + jb)$gen ## i64) & 0xFFFF
  (buf_ptr & 0xFFFF_FFFF_FFFF) | (gen16 << 48)

fn w_block_return_value(buf_ptr) (i64) i64
  Tungsten.export!("w_block_return_value", "i64(ptr)")
  if buf_ptr == 0
    return 0
  WBlockReturnTail.at(buf_ptr + __jmpbuf_bytes())$val ## i64

fn w_block_return_signal(buf_bits, val) (i64, i64) i64
  Tungsten.export!("w_block_return_signal", "void(i64,i64)")
  Tungsten.cold!
  if buf_bits == 0
    return w_raise_error_value(wvalue_bits("RuntimeError"), wvalue_bits("unexpected return from block"))
  jb = __jmpbuf_bytes()
  tls_addr = __rt_tls()
  tls = WRtCoreTls.at(tls_addr)
  # The frame of a function that has returned is released, and its memory may
  # serve another one by now. So look for it among this thread's frames and
  # compare the number it had (w_block_return_bits).
  tag = ((buf_bits ## u64) >> 48) ## i64
  target = buf_bits & 0xFFFF_FFFF_FFFF
  f = tls$block_return_stack ## i64
  while f != 0 && f != target
    f = WBlockReturnTail.at(f + jb)$prev ## i64
  if f == 0 || ((WBlockReturnTail.at(f + jb)$gen ## i64) & 0xFFFF) != tag
    return w_raise_error_value(wvalue_bits("RuntimeError"), wvalue_bits("cannot return from block after enclosing function has exited"))
  tt = WBlockReturnTail.at(target + jb)
  tt$val = val ## u64
  __leave_to(target)

# Leave every frame above `target` and go on there. Handlers in between that
# run an `ensure` come first: each is entered as for an error, with an exit
# mark in its place (tag 0xFFF7, which no value has), and passes the mark on
# through w_leave_again when its body is done. Handlers that only rescue are
# dropped.
fn __leave_to(target) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  jb = __jmpbuf_bytes()
  tls_addr = __rt_tls()
  tls = WRtCoreTls.at(tls_addr)
  tt = WBlockReturnTail.at(target + jb)
  target_es = tt$exception_stack ## i64
  es = ccall_nobox("__rt_exc_stack_get") ## i64
  while es != target_es && es != 0
    if WExceptionFrameTail.at(es + jb)$runs_ensure != 0
      return __raise((0xFFF7_0000_0000_0000 ## i64) | target)
    w_exception_pop()
    es = ccall_nobox("__rt_exc_stack_get") ## i64
  while tls$block_return_stack != 0 && (tls$block_return_stack ## i64) != target
    cur = tls$block_return_stack ## i64
    __br_deactivate(tls_addr, jb, cur)
    tls$block_return_stack = WBlockReturnTail.at(cur + jb)$prev
    __br_free(cur, jb)
  __cleanup_unwind_to(tls_addr, tt$cleanup_depth ## i64)
  _longjmp(target, 1)
  0

# What a handler caught: an error, for which this does nothing, or the mark of
# an exit that has to go on.
fn w_leave_again(err) (i64) i64
  Tungsten.export!("w_leave_again", "void")
  Tungsten.cold!
  Tungsten.noinline!
  if ((err ## u64) >> 48) == 0xFFF7
    __leave_to(err & 0xFFFF_FFFF_FFFF)
  0

fn w_enable_catchable_die() i64
  Tungsten.export!("w_enable_catchable_die")
  WRtCoreState.at(__rt_state())$die_catchable = 1
  0

# ---- Ownership Seals & Non-Escaping Heap Disposal ----

fn __wv_is_integer_any?(v) (i64) bool
  Tungsten.alwaysinline!
  __wv_is_int?(v) || __wv_is_bigint?(v)

fn w_value_release_loop(extra, init, prev, nxt, t1, t2) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_value_release_loop", "void")
  if extra < 0 || extra > 2
    return 0
  if !__wv_is_integer_any?(prev) || !__wv_is_integer_any?(nxt)
    return 0
  if extra >= 1 && !__wv_is_integer_any?(t1)
    return 0
  if extra >= 2 && !__wv_is_integer_any?(t2)
    return 0
  if extra >= 1 && __wv_is_bigint?(t1) && t1 != init && t1 != nxt && t1 != prev
    w_bigint_release_extern(t1)
  if extra >= 2 && __wv_is_bigint?(t2) && t2 != init && t2 != nxt && t2 != prev && t2 != t1
    w_bigint_release_extern(t2)
  if __wv_is_bigint?(prev) && prev != init && prev != nxt
    w_bigint_release_extern(prev)
  0

fn w_int_temp_release(n, t, w1, w2, w3) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_int_temp_release", "void")
  if !__wv_is_bigint?(t) || n < 0 || n > 3
    return 0
  if n >= 1 && (w1 == t || !__wv_is_integer_any?(w1))
    return 0
  if n >= 2 && (w2 == t || !__wv_is_integer_any?(w2))
    return 0
  if n >= 3 && (w3 == t || !__wv_is_integer_any?(w3))
    return 0
  w_bigint_release_extern(t)
  0

fn w_int_result_seal(r, a, b) (i64, i64, i64) i64
  Tungsten.export!("w_int_result_seal", "void")
  if !__wv_is_bigint?(r)
    return 0
  if __wv_is_integer_any?(a) && __wv_is_integer_any?(b)
    return 0
  w_bigint_mark_shared_extern(r)
  0

fn w_int_alias_seal(v, r) (i64, i64) i64
  Tungsten.export!("w_int_alias_seal", "void")
  if !__wv_is_bigint?(v)
    return 0
  if r != v && __wv_is_integer_any?(r)
    return 0
  w_bigint_mark_shared_extern(v)
  0

fn __w_value_free_slow(v) (i64) i64
  Tungsten.export!("__w_value_free_slow", "void")
  Tungsten.alwaysinline!
  if ((v ## u64) >> 48) == 0xFFFB
    return __bi_release_tagged(v)
  __w_value_free_other(v, 0)

fn __w_value_free_other(v, pop) (i64 i64) i64
  Tungsten.noinline!
  if ((v ## u64) & 0xFFFF_0000_0000_000F) == 0xFFF9_0000_0000_000E
    __str_release_temp(v)
    return 0
  if __wv_is_array?(v)
    return __w_value_free_array(v, pop)
  if !__wv_is_obj?(v)
    return 0
  p = v & -16
  sub = v & 15
  if sub == 5
    hm = WHashMetaView.at(p)
    if (hm$gc_flags & 1) == 0 && (hm$flags & 131) == 0
      free(hm$keys ## i64)
      free(p)
    return 0
  if sub == 11
    sb = WStrBufView.at(p)
    if (sb$gc_flags & 1) == 0 && (sb$flags & 129) == 0
      free(sb$data ## i64)
      free(p)
    return 0
  if sub == 6
    cm = WClosureMetaView.at(p)
    if (cm$gc_flags & 1) == 0
      owner = (cm$gc_flags & 128) != 0 ? __gc_allocator() : 0
      if cm$capture_count > 0 && cm$captures != 0
        __gc_buffer_free(owner, cm$captures ## i64)
      __gc_buffer_free(owner, p)
    return 0
  if sub == 4
    om = WObjectMetaView.at(p)
    if (om$gc_flags & 1) == 0 && (om$flags & 131) == 0
      free(p)
    return 0
  0

fn w_value_free(v) (i64) i64
  Tungsten.export!("w_value_free", "void")
  Tungsten.inline!
  if ((v ## u64) >> 48) == 0xFFFB
    return __bi_release_tagged(v)
  __w_value_free_other(v, 1)

# Keep nursery bookkeeping out of every inlined value release.
# Only a direct release can pop a nursery array. The LTO slow
# entry point already skipped GC-managed arrays.
fn __w_value_free_array(v, pop) (i64 i64) i64
  Tungsten.alwaysinline!
  ap = __wv_arr_ptr(v)
  if (WArrayMetaView.at(ap)$gc_flags & 1) != 0
    if pop != 0
      ccall_nobox("w_gc_try_pop_nursery_array", ap)
    return 0
  ccall_nobox("w_rt_array_park_free", v)
  0

fn w_value_free_w(v) (i64) i64
  Tungsten.export!("w_value_free_w")
  w_value_free(v)
  0

# ---- Stdio, CLI Argv & Executable Paths ----

fn __write_wv_stream(stream_ptr, v, with_newline) (i64, i64, bool) i64
  Tungsten.inline!
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  s = w_to_s(v)
  if __wv_is_rope?(s)
    s = w_rope_flatten(s)
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  n = __str_ptr_len_fast(s, ((s ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  if n > 0
    fwrite(p, 1, n, stream_ptr)
  if with_newline
    fputc(10, stream_ptr)
  0

fn w_puts(v) (i64) i64
  Tungsten.export!("w_puts")
  __write_wv_stream(ccall_nobox("__rt_stdout_ptr"), v, true)

fn w_print(v) (i64) i64
  Tungsten.export!("w_print")
  __write_wv_stream(ccall_nobox("__rt_stdout_ptr"), v, false)

fn w_eputs(v) (i64) i64
  Tungsten.export!("w_eputs")
  err_s = ccall_nobox("__rt_stderr_ptr")
  __write_wv_stream(err_s, v, true)
  fflush(err_s)
  0

fn w_flush() i64
  Tungsten.export!("w_flush")
  fflush(ccall_nobox("__rt_stdout_ptr"))
  0

fn w_read_line_stdin() i64
  Tungsten.export!("w_read_line_stdin")
  __addr_cap = stack_alloc(8)
  __addr_line_p = stack_alloc(8)
  fflush(ccall_nobox("__rt_stdout_ptr"))
  line_p = 0 ## u64
  cap = 0 ## u64
  ptr_store_u64(__addr_line_p, line_p ## u64)
  ptr_store_u64(__addr_cap, cap ## u64)
  n = getline(__addr_line_p, __addr_cap, ccall_nobox("__rt_stdin_ptr"))
  line_p = ptr_load_u64(__addr_line_p)
  cap = ptr_load_u64(__addr_cap)
  lp = line_p ## i64
  if n < 0
    if lp != 0
      free(lp)
    return 0
  if n > 0 && raw_load_u8(lp, n - 1) == 10
    n -= 1
  res = w_rt_string_n(lp, n)
  free(lp)
  res

fn w_int_overflow_trap() i64
  Tungsten.export!("w_int_overflow_trap", "void")
  __ll_trap()
  0

fn w_argv_init(argc, argv_ptr) (i64, i64) i64
  Tungsten.export!("w_argv_init", "void(i32,ptr)")
  st = WRtCoreState.at(__rt_state())
  st$argc_raw = argc
  st$argv_raw = argv_ptr ## u64
  0

fn __w_argv_count() i64
  Tungsten.export!("__w_argv_count")
  ac = WRtCoreState.at(__rt_state())$argc_raw
  __wv_box_int(ac > 1 ? (ac - 1) : 0)

fn __w_argv_at(idx_wv) (i64) i64
  Tungsten.export!("__w_argv_at")
  st = WRtCoreState.at(__rt_state())
  actual = w_to_i64(idx_wv) + 1
  if actual < 1 || actual >= st$argc_raw || st$argv_raw == 0
    return 0
  w_string(ptr_load_u64(st$argv_raw ## i64, actual << 3) ## i64)

fn __w_argv() i64
  Tungsten.export!("__w_argv")
  st = WRtCoreState.at(__rt_state())
  arr = w_array_new_empty()
  i = 1
  while i < st$argc_raw && st$argv_raw != 0
    w_array_push(arr, w_string(ptr_load_u64(st$argv_raw ## i64, i << 3) ## i64))
    i += 1
  arr

fn __w_argv_program() i64
  Tungsten.export!("__w_argv_program")
  st = WRtCoreState.at(__rt_state())
  if st$argc_raw < 1 || st$argv_raw == 0
    return 0
  w_string(ptr_load_u64(st$argv_raw ## i64, 0) ## i64)

fn __w_exit(code_wv) (i64) i64
  Tungsten.export!("__w_exit")
  __c_exit(w_to_i64(code_wv))
  0

fn __exec_path_alloc() i64
  __addr_sz = stack_alloc(8)
  on macos
    ptr_store_u32(__addr_sz, 1024 ## u32)
    buf = malloc(1024) ## i64
    if ccall_nobox("__rt_ns_exec_path", buf, __addr_sz) != 0
      sz = ptr_load_u32(__addr_sz) ## i64
      buf = realloc(buf, sz + 1) ## i64
      if ccall_nobox("__rt_ns_exec_path", buf, __addr_sz) != 0
        free(buf)
        return 0
    rp = realpath(buf, 0) ## i64
    free(buf)
    return rp
  on linux
    buf = malloc(4096) ## i64
    # NUL-terminated /proc/self/exe for readlink, independent of the
    # string slab during runtime startup on little-endian Linux targets.
    proc_exe = stack_alloc(16)
    raw_store_u64(proc_exe, 0, 0x65732F63_6F72702F) # "/proc/se"
    raw_store_u64(proc_exe, 8, 0x00006578_652F666C) # "lf/exe"
    n = readlink(proc_exe, buf, 4095)
    if n <= 0
      free(buf)
      return 0
    raw_store_u8(buf, n, 0)
    rp = realpath(buf, 0) ## i64
    free(buf)
    return rp
  0

fn w_executable_path() i64
  Tungsten.export!("w_executable_path")
  rp = __exec_path_alloc()
  if rp == 0
    return 0xFFF9_0000_0000_0000
  w_rt_string_take(rp, strlen(rp))

fn w_executable_dir() i64
  Tungsten.export!("w_executable_dir")
  rp = __exec_path_alloc()
  if rp == 0
    return 0xFFF9_0000_0000_0000
  sl = strrchr(rp, 47) ## i64
  if sl == 0
    free(rp)
    return 0xFFF9_0000_0000_0000
  if sl == rp
    raw_store_u8(sl, 1, 0)
  else
    raw_store_u8(sl, 0, 0)
  w_rt_string_take(rp, strlen(rp))

fn w_runtime_dir() i64
  Tungsten.export!("w_runtime_dir")
  rp = __exec_path_alloc()
  if rp == 0
    return "runtime/"
  sl = strrchr(rp, 47) ## i64
  if sl == 0 || sl == rp
    free(rp)
    return "runtime/"
  raw_store_u8(sl, 0, 0)
  sl2 = strrchr(rp, 47) ## i64
  if sl2 == 0
    free(rp)
    return "runtime/"
  raw_store_u8(sl2, 1, 0)
  rlen = strlen(rp)
  out = realloc(rp, rlen + 9) ## i64
  raw_store_u64(out, rlen, 0x2F656D69746E7572)   # "runtime/"
  raw_store_u8(out, rlen + 8, 0)
  w_rt_string_take(out, rlen + 8)

fn w_cpu_count() i64
  Tungsten.export!("w_cpu_count")
  on macos
    n = sysconf(58)
    return __wv_box_int(n < 1 ? 1 : n)
  on linux
    n = sysconf(84)
    return __wv_box_int(n < 1 ? 1 : n)
  __wv_box_int(1)

fn w_physical_memory_bytes() i64
  Tungsten.export!("w_physical_memory_bytes")
  on macos
    # _SC_PHYS_PAGES (200) * _SC_PAGESIZE (29); 29 alone times a constant reported 4 GB on every Apple Silicon Mac
    pgs = sysconf(200)
    ps = sysconf(29)
    return __wv_box_int((pgs > 0 && ps > 0) ? (pgs * ps) : 0)
  on linux
    pgs = sysconf(85)
    ps = sysconf(30)
    return __wv_box_int((pgs > 0 && ps > 0) ? (pgs * ps) : 0)
  __wv_box_int(0)

# ---- Sandbox Gate ----

fn __sandbox_active?() bool
  Tungsten.alwaysinline!
  s = WRtCoreState.at(__rt_state())$sandbox_state ## i64
  s >= 0 ? s != 0 : __sandbox_resolve()

# Read TUNGSTEN_SANDBOX and TUNGSTEN_SANDBOX_LOG once.
fn __sandbox_resolve() bool
  Tungsten.cold!
  Tungsten.noinline!
  st = WRtCoreState.at(__rt_state())
  name = __as_nul_cstr_alloc(wvalue_bits("TUNGSTEN_SANDBOX"))
  ev = getenv(name) ## i64
  free(name)
  on_flag = ev != 0 && raw_load_u8(ev) != 0 && !(raw_load_u8(ev) == 48 && raw_load_u8(ev, 1) == 0)
  if on_flag
    name = __as_nul_cstr_alloc(wvalue_bits("TUNGSTEN_SANDBOX_LOG"))
    path = getenv(name) ## i64
    free(name)
    if path != 0 && raw_load_u8(path) != 0
      on macos
        st$sandbox_log_fd = ccall_nobox("__rt_open3", path, 0x0100_0209, 0o644) # O_WRONLY|O_APPEND|O_CREAT|O_CLOEXEC
      on linux
        st$sandbox_log_fd = ccall_nobox("__rt_open3", path, 0x0008_0441, 0o644) # O_WRONLY|O_APPEND|O_CREAT|O_CLOEXEC
  st$sandbox_state = (on_flag ? 1 : 0) ## u64
  on_flag

# Count one attempt and log it as a JSON line, to TUNGSTEN_SANDBOX_LOG or to
# stderr. `action` and `op` are Strings, `detail` is a C string or 0.
fn __sandbox_log(action, op, detail) (i64, i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  st = WRtCoreState.at(__rt_state())
  st$sandbox_attempts = st$sandbox_attempts + 1
  n = detail == 0 ? 0 : (strlen(detail) ## i64) ## i64
  buf = malloc(n * 6 + 1) ## i64
  o = 0 ## i64
  i = 0 ## i64
  while i < n
    c = raw_load_u8(detail, i) ## i64
    if c < 32
      raw_store_u8(buf, o, 92)
      raw_store_u8(buf, o + 1, 117)
      raw_store_u8(buf, o + 2, 48)
      raw_store_u8(buf, o + 3, 48)
      raw_store_u8(buf, o + 4, 48 + (c >> 4))
      low = c & 15 ## i64
      raw_store_u8(buf, o + 5, low < 10 ? 48 + low : 87 + low)
      o += 6
    else
      if c == 34 || c == 92
        raw_store_u8(buf, o, 92)
        o += 1
      raw_store_u8(buf, o, c)
      o += 1
    i += 1
  line = w_str_concat(wvalue_bits("{\"sandbox\":\""), action) ## i64
  line = w_str_concat(line, wvalue_bits("\",\"op\":\""))
  line = w_str_concat(line, op)
  line = w_str_concat(line, wvalue_bits("\",\"detail\":\""))
  line = w_str_concat(line, w_rt_string_n(buf, o))
  line = w_str_concat(line, wvalue_bits("\"}\n"))
  free(buf)
  text = __as_nul_cstr_alloc(line)
  fd = st$sandbox_log_fd ## i64
  write((fd >= 0 ? fd : 2) ## i32, text, strlen(text))
  free(text)
  0

# A blocked action: log the attempt, then raise an error the program can rescue.
fn __sandbox_gate(op, detail) (i64, i64) i64
  if !__sandbox_active?()
    return 0
  __sandbox_log(wvalue_bits("block"), op, detail)
  w_raise(w_str_concat(w_str_concat(wvalue_bits("sandbox: "), op), wvalue_bits(" blocked")))

# An observation: log it and return 1; the caller answers with a benign value.
fn __sandbox_stub(op, detail) (i64, i64) i64
  if !__sandbox_active?()
    return 0
  __sandbox_log(wvalue_bits("stub"), op, detail)
  1

fn w_sandbox_gate(op_cstr, detail_cstr) (i64, i64) i64
  Tungsten.export!("w_sandbox_gate", "void(ptr,ptr)")
  if !__sandbox_active?()
    return 0
  __sandbox_gate(w_string(op_cstr), detail_cstr)

fn w_sandbox_stub(op_cstr, detail_cstr) (i64, i64) i64
  Tungsten.export!("w_sandbox_stub", "i32(ptr,ptr)")
  if !__sandbox_active?()
    return 0
  __sandbox_stub(w_string(op_cstr), detail_cstr)

fn w_sandbox_enabled_p() i64
  Tungsten.export!("w_sandbox_enabled_p")
  __sandbox_active?() ? 2 : 1

fn w_sandbox_latch() i64
  Tungsten.export!("w_sandbox_latch")
  __sandbox_active?()
  WRtCoreState.at(__rt_state())$sandbox_state = 1
  2

fn w_sandbox_attempt_count() i64
  Tungsten.export!("w_sandbox_attempt_count")
  __wv_box_int(WRtCoreState.at(__rt_state())$sandbox_attempts ## i64)

# ---- File, Directory, FileHandle, Mmap & Digest64 ----

fn __stat_mode_u32(st_buf) (i64) u32
  on macos
    return (raw_load_u16(st_buf, 4) ## u32)
  on linux && x86_64
    return raw_load_u32(st_buf, 24)
  on linux && arm64
    return raw_load_u32(st_buf, 16)
  0 ## u32

fn __stat_size_i64(st_buf) (i64) i64
  on macos
    return raw_load_u64(st_buf, 96) ## i64
  on linux && x86_64
    return raw_load_u64(st_buf, 48) ## i64
  on linux && arm64
    return raw_load_u64(st_buf, 48) ## i64
  0

# Filesystems can represent dates beyond the signed 64-bit nanosecond
# range. Widen before scaling seconds so stat and File.mtime_ns agree.
fn __stat_time_ns(sec, nsec) (i64 i64) i64
  Tungsten.alwaysinline!
  ns = (sec ## i128) * (1_000_000_000 ## i128) + (nsec ## i128)
  w_bigint_from_i128_parts((ns ## u128) ## i64, (ns >> 64) ## i64)

fn __stat_timestamp(st, offset) (i64 i64) i64
  Tungsten.alwaysinline!
  __stat_time_ns(raw_load_i64(st + offset, 0), raw_load_i64(st + offset, 8))

fn __stat_mtime_ns(st) (i64) i64
  on macos
    return __stat_timestamp(st, 48)
  on linux
    return __stat_timestamp(st, 88)
  0

fn __w_file_exists(path_val) (i64) i64
  Tungsten.export!("__w_file_exists")
  cp = __as_nul_cstr_alloc(path_val)
  if __sandbox_stub(wvalue_bits("file_exists"), cp) != 0
    free(cp)
    return 1
  st = calloc(1, 256) ## i64
  ok = ccall_nobox("__rt_stat_call", cp, st) == 0
  free(st)
  free(cp)
  ok ? 2 : 1

fn __w_file_directory(path_val) (i64) i64
  Tungsten.export!("__w_file_directory")
  cp = __as_nul_cstr_alloc(path_val)
  if __sandbox_stub(wvalue_bits("file_directory"), cp) != 0
    free(cp)
    return 1
  st = calloc(1, 256) ## i64
  rc = ccall_nobox("__rt_stat_call", cp, st)
  is_dir = rc == 0 && ((__stat_mode_u32(st) & 0xF000) == 0x4000)
  free(st)
  free(cp)
  is_dir ? 2 : 1

fn __w_file_size(path_val) (i64) i64
  Tungsten.export!("__w_file_size")
  cp = __as_nul_cstr_alloc(path_val)
  if __sandbox_stub(wvalue_bits("file_size"), cp) != 0
    free(cp)
    return 0
  st = calloc(1, 256) ## i64
  rc = ccall_nobox("__rt_stat_call", cp, st)
  sz = __stat_size_i64(st)
  free(st)
  free(cp)
  rc == 0 ? w_int(sz) : 0

fn __w_file_mtime_ns(path_val) (i64) i64
  Tungsten.export!("__w_file_mtime_ns")
  cp = __as_nul_cstr_alloc(path_val)
  if __sandbox_stub(wvalue_bits("file_mtime_ns"), cp) != 0
    free(cp)
    return 0
  st = calloc(1, 256) ## i64
  rc = ccall_nobox("__rt_stat_call", cp, st)
  ns = rc == 0 ? __stat_mtime_ns(st) : 0
  free(st)
  free(cp)
  ns

fn __w_read_file(path_val) (i64) i64
  Tungsten.export!("__w_read_file")
  cp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("read_file"), cp)
  fd = ccall_nobox("__rt_open2", cp, 0)
  free(cp)
  if fd < 0
    return 0
  st = calloc(1, 256) ## i64
  rc = ccall_nobox("__rt_fstat_call", fd, st)
  sz = rc == 0 ? __stat_size_i64(st) : 0
  free(st)
  cap = sz > 0 ? sz : 4096
  buf = malloc(cap + 1) ## i64
  off = 0
  while true
    if off >= cap
      cap = cap * 2 + 4096
      buf = realloc(buf, cap + 1) ## i64
    got = read(fd ## i32, buf + off, cap - off)
    if got < 0
      if __rt_errno_val() == 4  # EINTR
        next
      close(fd ## i32)
      free(buf)
      return 0
    if got == 0
      break
    off += got
  close(fd ## i32)
  raw_store_u8(buf, off, 0)
  w_rt_string_take(buf, off)

fn __w_read_file_bytes(path_val) (i64) i64
  Tungsten.export!("__w_read_file_bytes")
  cp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("read_file"), cp)
  fd = ccall_nobox("__rt_open2", cp, 0)
  free(cp)
  if fd < 0
    return 0
  st = calloc(1, 256) ## i64
  rc = ccall_nobox("__rt_fstat_call", fd, st)
  sz = rc == 0 ? __stat_size_i64(st) : 0
  free(st)
  out = w_bytes_new(sz)
  am = WArrayMetaView.at(__wv_arr_ptr(out))
  dp = am$slots ## i64
  off = 0
  while off < sz
    got = read(fd ## i32, dp + off, sz - off)
    if got < 0
      if __rt_errno_val() == 4  # EINTR
        next
      close(fd ## i32)
      w_value_free(out)
      return 0
    if got == 0
      break
    off += got
  am$size = off ## i32
  close(fd ## i32)
  out

fn __w_read_file_prefix(path_val, limit_val) (i64, i64) i64
  Tungsten.export!("__w_read_file_prefix")
  lim = w_to_i64(limit_val)
  if lim < 0
    w_raise_cstr_msg("ArgumentError: File.read_prefix byte count must be nonnegative")
  cp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("read_file"), cp)
  fd = ccall_nobox("__rt_open2", cp, 0)
  free(cp)
  if fd < 0
    return 0
  if lim == 0
    close(fd ## i32)
    # A directory opens, but reading from it fails.
    return __w_file_directory(path_val) == 2 ? 0 : 0xFFF9_0000_0000_0000
  buf = malloc(lim + 1) ## i64
  off = 0
  while off < lim
    got = read(fd ## i32, buf + off, lim - off)
    if got < 0
      if __rt_errno_val() == 4  # EINTR
        next
      close(fd ## i32)
      free(buf)
      return 0
    if got == 0
      break
    off += got
  close(fd ## i32)
  raw_store_u8(buf, off, 0)
  w_rt_string_take(buf, off)

fn __write_file_mode(path_val, content_val, append_p) (i64, i64, bool) i64
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  cp = __as_nul_cstr_alloc(path_val)
  op = wvalue_bits("write_file") ## i64
  if append_p
    op = wvalue_bits("append_file")
  __sandbox_gate(op, cp)
  mode = stack_alloc(8)
  raw_store_u32(mode, append_p ? 0x006261 : 0x006277) # "ab\0" : "wb\0"
  f = fopen(cp, mode) ## i64
  free(cp)
  if f == 0
    return 1
  want = 0 ## i64
  wrote = 0 ## i64
  if __wv_is_array?(content_val) && WArrayMetaView.at(__wv_arr_ptr(content_val))$ebits == 8
    am = WArrayMetaView.at(__wv_arr_ptr(content_val))
    want = am$size ## i64
    if want > 0
      wrote = fwrite((am$slots ## i64) + (am$start ## i64), 1, want, f)
  else
    s = __wv_is_rope?(content_val) ? w_rope_flatten(content_val) : content_val
    sb = 0 ## u64
    p = 0
    ptr_store_u64(__addr_sb, sb ## u64)
    ptr_store_u64(__addr_p, p ## u64)
    want = __str_ptr_len_fast(s, ((s ## u64) >> 1) & 7, __addr_sb, __addr_p)
    sb = ptr_load_u64(__addr_sb)
    p = ptr_load_u64(__addr_p) ## i64
    if want > 0
      wrote = fwrite(p, 1, want, f)
  closed_ok = fclose(f) == 0
  (wrote == want && closed_ok) ? 2 : 1

fn __w_write_file(path_val, content_val) (i64, i64) i64
  Tungsten.export!("__w_write_file")
  __write_file_mode(path_val, content_val, false)

fn __w_append_file(path_val, content_val) (i64, i64) i64
  Tungsten.export!("__w_append_file")
  __write_file_mode(path_val, content_val, true)

fn __w_write_file_n(path_val, bytes_val, n_val) (i64, i64, i64) i64
  Tungsten.export!("__w_write_file_n")
  cp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("write_file"), cp)
  mode = stack_alloc(8)
  raw_store_u32(mode, 0x006277)
  f = fopen(cp, mode) ## i64
  free(cp)
  if f == 0
    return 1
  n = w_to_i64(n_val)
  am = WArrayMetaView.at(__wv_arr_ptr(bytes_val))
  wrote = n > 0 ? fwrite((am$slots ## i64) + (am$start ## i64), 1, n, f) : 0
  ok = fclose(f) == 0 && wrote == n
  ok ? 2 : 1

fn __w_file_rm(path_val) (i64) i64
  Tungsten.export!("__w_file_rm")
  cp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("unlink"), cp)
  ok = remove(cp) == 0
  free(cp)
  ok ? 2 : 1

fn __w_file_unlink_strict(path_val) (i64) i64
  Tungsten.export!("__w_file_unlink_strict")
  cp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("file_unlink"), cp)
  ok = unlink(cp) == 0
  free(cp)
  ok ? 2 : 1

fn __w_file_read_dir(path_val) (i64) i64
  Tungsten.export!("__w_file_read_dir")
  cp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("read_dir"), cp)
  dir = opendir(cp) ## i64
  free(cp)
  if dir == 0
    return 0
  out = w_array_new_empty()
  d_name_off = 19 ## i64
  on macos
    d_name_off = 21 ## i64
  while true
    ent = readdir(dir) ## i64
    if ent == 0
      break
    np = ent + d_name_off
    c0 = raw_load_u8(np)
    c1 = raw_load_u8(np, 1)
    is_dot = c0 == 46 && (c1 == 0 || (c1 == 46 && raw_load_u8(np, 2) == 0))
    if !is_dot
      w_array_push(out, w_string(np))
  closedir(dir)
  out

fn __w_file_pwd() i64
  Tungsten.export!("__w_file_pwd")
  buf = malloc(4096) ## i64
  p = getcwd(buf, 4096) ## i64
  if p == 0
    free(buf)
    return 0
  w_rt_string_take(buf, strlen(buf))

fn __w_file_chdir(path_val) (i64) i64
  Tungsten.export!("__w_file_chdir")
  cp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("file_chdir"), cp)
  ok = chdir(cp) == 0
  free(cp)
  ok ? 2 : 1

fn __w_file_mkdir(path_val, opts) (i64, i64) i64
  Tungsten.export!("__w_file_mkdir")
  if __wv_is_hash?(opts)
    rec_sym = wvalue_bits(:recursive)
    rec_val = w_hash_get(opts, rec_sym)
    if rec_val != 0 && rec_val != 1
      return ccall_nobox("__w_mkdir_p", path_val)
  cp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("file_mkdir"), cp)
  ok = mkdir(cp, 0o777) == 0 || __rt_errno_val() == 17
  free(cp)
  ok ? 2 : 1

fn __w_file_rmdir(path_val) (i64) i64
  Tungsten.export!("__w_file_rmdir")
  cp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("file_rmdir"), cp)
  ok = rmdir(cp) == 0
  free(cp)
  ok ? 2 : 1

fn __w_file_realpath(path_val) (i64) i64
  Tungsten.export!("__w_file_realpath")
  cp = __as_nul_cstr_alloc(path_val)
  rp = realpath(cp, 0) ## i64
  free(cp)
  if rp == 0
    return 0
  w_rt_string_take(rp, strlen(rp))

fn __w_file_readlink(path_val) (i64) i64
  Tungsten.export!("__w_file_readlink")
  cp = __as_nul_cstr_alloc(path_val)
  buf = malloc(4096) ## i64
  n = readlink(cp, buf, 4095)
  free(cp)
  if n < 0
    free(buf)
    return 0
  raw_store_u8(buf, n, 0)
  w_rt_string_take(buf, n)

fn __w_file_symlink(target_val, path_val) (i64, i64) i64
  Tungsten.export!("__w_file_symlink")
  tp = __as_nul_cstr_alloc(target_val)
  pp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("file_symlink"), pp)
  ok = symlink(tp, pp) == 0
  free(tp)
  free(pp)
  ok ? 2 : 1

fn __w_file_link(target_val, link_val) (i64, i64) i64
  Tungsten.export!("__w_file_link")
  tp = __as_nul_cstr_alloc(target_val)
  lp = __as_nul_cstr_alloc(link_val)
  __sandbox_gate(wvalue_bits("file_link"), lp)
  ok = link(tp, lp) == 0
  free(tp)
  free(lp)
  ok ? 2 : 1

fn __w_file_chmod(path_val, mode_val) (i64, i64) i64
  Tungsten.export!("__w_file_chmod")
  cp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("file_chmod"), cp)
  ok = chmod(cp, w_to_i64(mode_val) ## i32) == 0
  free(cp)
  ok ? 2 : 1

fn __w_file_touch(path_val) (i64) i64
  Tungsten.export!("__w_file_touch")
  cp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("file_touch"), cp)
  on macos
    fd = ccall_nobox("__rt_open3", cp, 0x0201, 0o644)
    if fd >= 0
      close(fd ## i32)
  on linux
    fd = ccall_nobox("__rt_open3", cp, 0x0041, 0o644)
    if fd >= 0
      close(fd ## i32)
  ok = utimes(cp, 0) == 0
  free(cp)
  ok ? 2 : 1

fn __w_file_join(a, b) (i64, i64) i64
  Tungsten.export!("__w_file_join")
  __addr_pa = stack_alloc(8)
  __addr_pb = stack_alloc(8)
  __addr_sba = stack_alloc(8)
  __addr_sbb = stack_alloc(8)
  sa = __wv_is_rope?(a) ? w_rope_flatten(a) : a
  sb_v = __wv_is_rope?(b) ? w_rope_flatten(b) : b
  sba = 0 ## u64
  sbb = 0 ## u64
  pa = 0
  pb = 0
  ptr_store_u64(__addr_sba, sba ## u64)
  ptr_store_u64(__addr_pa, pa ## u64)
  la = __str_ptr_len_fast(sa, ((sa ## u64) >> 1) & 7, __addr_sba, __addr_pa)
  sba = ptr_load_u64(__addr_sba)
  pa = ptr_load_u64(__addr_pa) ## i64
  ptr_store_u64(__addr_sbb, sbb ## u64)
  ptr_store_u64(__addr_pb, pb ## u64)
  lb = __str_ptr_len_fast(sb_v, ((sb_v ## u64) >> 1) & 7, __addr_sbb, __addr_pb)
  sbb = ptr_load_u64(__addr_sbb)
  pb = ptr_load_u64(__addr_pb) ## i64
  if la == 0
    return sb_v
  if lb == 0
    return sa
  has_sl = raw_load_u8(pa, la - 1) == 47 || raw_load_u8(pb, 0) == 47
  both_sl = raw_load_u8(pa, la - 1) == 47 && raw_load_u8(pb, 0) == 47
  if both_sl
    la -= 1
  need_sl = !has_sl ? 1 : 0
  total = la + need_sl + lb
  buf = malloc(total + 1) ## i64
  memcpy(buf, pa, la)
  if need_sl == 1
    raw_store_u8(buf, la, 47)
  memcpy(buf + la + need_sl, pb, lb)
  raw_store_u8(buf, total, 0)
  w_rt_string_take(buf, total)

fn __w_file_basename(val) (i64) i64
  Tungsten.export!("__w_file_basename")
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  s = __wv_is_rope?(val) ? w_rope_flatten(val) : val
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  n = __str_ptr_len_fast(s, ((s ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  while n > 1 && raw_load_u8(p, n - 1) == 47
    n -= 1
  i = n - 1
  while i >= 0 && raw_load_u8(p, i) != 47
    i -= 1
  w_rt_string_n(p + i + 1, n - (i + 1))

fn __w_file_dirname(val) (i64) i64
  Tungsten.export!("__w_file_dirname")
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  s = __wv_is_rope?(val) ? w_rope_flatten(val) : val
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  n = __str_ptr_len_fast(s, ((s ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  while n > 1 && raw_load_u8(p, n - 1) == 47
    n -= 1
  i = n - 1
  while i >= 0 && raw_load_u8(p, i) != 47
    i -= 1
  if i < 0
    return 0xFFF9_0000_0000_02E2 # "."
  if i == 0
    return 0xFFF9_0000_0000_02F2 # "/"
  w_rt_string_n(p, i)

fn __w_file_extname(val) (i64) i64
  Tungsten.export!("__w_file_extname")
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  b = __w_file_basename(val)
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  n = __str_ptr_len_fast(b, ((b ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  start = 0
  while start < n && raw_load_u8(p, start) == 46
    start += 1
  i = n - 1
  while i > start
    if raw_load_u8(p, i) == 46
      if i == n - 1
        return 0xFFF9_0000_0000_0000 # ""
      return w_rt_string_n(p + i, n - i)
    i -= 1
  0xFFF9_0000_0000_0000 # ""

fn __w_file_expand_path_cstr(path, path_len) (i64, i64) i64
  prefix = 0 ## i64
  prefix_len = 0 ## i64
  cwd_buf = 0 ## i64
  p_cur = path
  p_len = path_len
  if p_len > 0 && raw_load_u8(p_cur) == 126 && (p_len == 1 || raw_load_u8(p_cur, 1) == 47) # '~'
    h_buf = stack_alloc(8)
    raw_store_u64(h_buf, 0x0000_0000_454D4F48) # "HOME\0"
    hm = getenv(h_buf) ## i64
    if hm != 0
      prefix = hm
      prefix_len = strlen(hm)
    p_cur += 1
    p_len -= 1
  elsif p_len == 0 || raw_load_u8(p_cur) != 47
    cwd_buf = malloc(4096) ## i64
    if getcwd(cwd_buf, 4096) == 0
      free(cwd_buf)
      w_raise_cstr_msg("File.expand_path getcwd failed")
    prefix = cwd_buf
    prefix_len = strlen(cwd_buf)
  tot = prefix_len + p_len + 2
  inp = malloc(tot) ## i64
  out = malloc(tot + 2) ## i64
  pos = 0 ## i64
  if prefix_len > 0
    memcpy(inp, prefix, prefix_len)
    pos = prefix_len
  raw_store_u8(inp, pos, 47)
  pos += 1
  if p_len > 0
    memcpy(inp + pos, p_cur, p_len)
    pos += p_len
  raw_store_u8(inp, pos, 0)
  if cwd_buf != 0
    free(cwd_buf)
  used = 1 ## i64
  raw_store_u8(out, 0, 47)
  raw_store_u8(out, 1, 0)
  i = 0 ## i64
  while i < pos
    while i < pos && raw_load_u8(inp, i) == 47
      i += 1
    if i >= pos
      break
    seg_s = i
    while i < pos && raw_load_u8(inp, i) != 47
      i += 1
    seg_l = i - seg_s
    if seg_l == 1 && raw_load_u8(inp, seg_s) == 46 # "."
      next
    if seg_l == 2 && raw_load_u8(inp, seg_s) == 46 && raw_load_u8(inp, seg_s + 1) == 46 # ".."
      if used > 1
        while used > 1 && raw_load_u8(out, used - 1) != 47
          used -= 1
        if used > 1
          used -= 1
      raw_store_u8(out, used, 0)
      next
    if used > 1
      raw_store_u8(out, used, 47)
      used += 1
    memcpy(out + used, inp + seg_s, seg_l)
    used += seg_l
    raw_store_u8(out, used, 0)
  res = w_rt_string_n(out, used)
  free(inp)
  free(out)
  res

fn __w_file_expand_path(path_val) (i64) i64
  Tungsten.export!("__w_file_expand_path")
  sc = stack_alloc(16)
  ptr_store_u64(sc, 0, 0)
  ptr_store_u64(sc, 8, 0)
  s = __wv_is_rope?(path_val) ? w_rope_flatten(path_val) : path_val
  n = __str_ptr_len_fast(s, ((s ## u64) >> 1) & 7, sc, sc + 8)
  p = ptr_load_u64(sc, 8) ## i64
  __w_file_expand_path_cstr(p, n)

fn __w_file_expand_path_base(path_val, base_val) (i64, i64) i64
  Tungsten.export!("__w_file_expand_path_base")
  if base_val == 0
    return __w_file_expand_path(path_val)
  sc = stack_alloc(16)
  ptr_store_u64(sc, 0, 0)
  ptr_store_u64(sc, 8, 0)
  s = __wv_is_rope?(path_val) ? w_rope_flatten(path_val) : path_val
  n = __str_ptr_len_fast(s, ((s ## u64) >> 1) & 7, sc, sc + 8)
  p = ptr_load_u64(sc, 8) ## i64
  if n > 0 && (raw_load_u8(p) == 47 || (raw_load_u8(p) == 126 && (n == 1 || raw_load_u8(p, 1) == 47)))
    return __w_file_expand_path_cstr(p, n)
  __w_file_expand_path(__w_file_join(base_val, path_val))

# ---- FileHandle & Mmap ----

fn __w_file_handle_open(path_val, mode_val) (i64, i64) i64
  Tungsten.export!("__w_file_handle_open")
  cp = __as_nul_cstr_alloc(path_val)
  mp = __as_nul_cstr_alloc(mode_val)
  writes = strchr(mp, 119) != 0 || strchr(mp, 97) != 0 || strchr(mp, 43) != 0
  op = wvalue_bits("read_file") ## i64
  if writes
    op = wvalue_bits("write_file")
  __sandbox_gate(op, cp)
  f = fopen(cp, mp) ## i64
  free(mp)
  free(cp)
  f == 0 ? 0 : w_int(f)

fn __w_file_handle_write(h_val, data_val) (i64, i64) i64
  Tungsten.export!("__w_file_handle_write")
  f = w_to_i64(h_val)
  p = 0 ## i64
  n = 0 ## i64
  if __wv_is_array?(data_val) && WArrayMetaView.at(__wv_arr_ptr(data_val))$ebits == 8
    am = WArrayMetaView.at(__wv_arr_ptr(data_val))
    p = (am$slots ## i64) + (am$start ## i64)
    n = am$size ## i64
  elsif __wv_is_stringy?(data_val) || __wv_is_rope?(data_val)
    __addr_p = stack_alloc(8)
    __addr_sb = stack_alloc(8)
    s = __wv_is_rope?(data_val) ? w_rope_flatten(data_val) : data_val
    ptr_store_u64(__addr_sb, 0 ## u64)
    ptr_store_u64(__addr_p, 0 ## u64)
    n = __str_ptr_len_fast(s, ((s ## u64) >> 1) & 7, __addr_sb, __addr_p)
    p = ptr_load_u64(__addr_p) ## i64
  else
    return 0
  wrote = n > 0 ? fwrite(p, 1, n, f) : 0
  if wrote != n
    w_raise_cstr_msg("FileHandle#write: short write")
  w_int(wrote)

fn __w_file_handle_read(h_val, len_val) (i64, i64) i64
  Tungsten.export!("__w_file_handle_read")
  f = w_to_i64(h_val)
  if len_val != 0
    want = w_to_i64(len_val)
    if want < 0
      w_raise_cstr_msg("FileHandle#read: negative length")
    if want > 0x7FFF_FFFF
      w_raise_cstr_msg("FileHandle#read: length exceeds string capacity")
    if want == 0
      return 0xFFF9_0000_0000_0000 ## i64
    buf = malloc(want + 1) ## i64
    got = fread(buf, 1, want, f)
    if got <= 0
      free(buf)
      return 0
    raw_store_u8(buf, got, 0)
    return w_rt_string_take(buf, got)
  cap = 4096 ## i64
  len = 0 ## i64
  buf = malloc(cap + 1) ## i64
  while true
    got = fread(buf + len, 1, cap - len, f)
    len += got
    if len < cap
      break
    cap = cap << 1
    buf = realloc(buf, cap + 1) ## i64
  raw_store_u8(buf, len, 0)
  w_rt_string_take(buf, len)

fn __w_file_handle_gets(h_val, chomp_val) (i64, i64) i64
  Tungsten.export!("__w_file_handle_gets")
  __addr_cap = stack_alloc(8)
  __addr_line_p = stack_alloc(8)
  f = w_to_i64(h_val)
  line_p = 0 ## u64
  cap = 0 ## u64
  ptr_store_u64(__addr_line_p, line_p ## u64)
  ptr_store_u64(__addr_cap, cap ## u64)
  n = getline(__addr_line_p, __addr_cap, f)
  line_p = ptr_load_u64(__addr_line_p)
  cap = ptr_load_u64(__addr_cap)
  lp = line_p ## i64
  if n < 0
    if lp != 0
      free(lp)
    return 0
  if chomp_val != 1 && n > 0 && raw_load_u8(lp, n - 1) == 10
    n -= 1
    if n > 0 && raw_load_u8(lp, n - 1) == 13
      n -= 1
  res = w_rt_string_n(lp, n)
  free(lp)
  res

fn __w_file_handle_flush(h_val) (i64) i64
  Tungsten.export!("__w_file_handle_flush")
  fflush(w_to_i64(h_val)) == 0 ? 2 : 1

fn __w_file_handle_close(h_val) (i64) i64
  Tungsten.export!("__w_file_handle_close")
  fclose(w_to_i64(h_val)) == 0 ? 2 : 1

fn __w_file_handle_seek(h_val, off_val, whence_val) (i64, i64, i64) i64
  Tungsten.export!("__w_file_handle_seek")
  fseeko(w_to_i64(h_val), w_to_i64(off_val), w_to_i64(whence_val) ## i32) == 0 ? 2 : 1

fn __w_file_handle_tell(h_val) (i64) i64
  Tungsten.export!("__w_file_handle_tell")
  __wv_box_int(ftello(w_to_i64(h_val)))

fn __w_file_handle_eof(h_val) (i64) i64
  Tungsten.export!("__w_file_handle_eof")
  feof(w_to_i64(h_val)) != 0 ? 2 : 1

fn __w_file_mmap(path_val) (i64) i64
  Tungsten.export!("__w_file_mmap")
  cp = __as_nul_cstr_alloc(path_val)
  __sandbox_gate(wvalue_bits("mmap"), cp)
  fd = ccall_nobox("__rt_open2", cp, 0)
  free(cp)
  if fd < 0
    w_raise_cstr_msg("IOError: File.mmap failed to open file")
  st = calloc(1, 256) ## i64
  rc = ccall_nobox("__rt_fstat_call", fd, st)
  sz = __stat_size_i64(st)
  free(st)
  if rc != 0
    close(fd ## i32)
    w_raise_cstr_msg("IOError: File.mmap fstat failed")
  dp = 0 ## i64
  if sz > 0
    dp = mmap(0, sz, 1, 2, fd ## i32, 0) ## i64
    if dp == -1
      close(fd ## i32)
      w_raise_cstr_msg("IOError: File.mmap failed")
  close(fd ## i32)
  mp = calloc(1, 32) ## i64
  mv = WMmapMetaView.at(mp)
  mv$mtype = 17
  mv$closed = 0
  mv$data = dp ## u64
  mv$size = sz
  mp

fn __w_mmap_length(mmap_val) (i64) i64
  Tungsten.export!("__w_mmap_length")
  __wv_box_int(WMmapMetaView.at(mmap_val & -16)$size)

fn __w_mmap_byte_at(mmap_val, idx_val) (i64, i64) i64
  Tungsten.export!("__w_mmap_byte_at")
  mv = WMmapMetaView.at(mmap_val & -16)
  i = w_to_i64(idx_val)
  if mv$closed != 0 || i < 0 || i >= mv$size
    w_raise_cstr_msg("IndexError: Mmap#byte_at index out of bounds")
  __wv_box_int(raw_load_u8(mv$data ## i64, i) ## i64)

fn __w_mmap_close(mmap_val) (i64) i64
  Tungsten.export!("__w_mmap_close")
  mv = WMmapMetaView.at(mmap_val & -16)
  if mv$closed == 0
    if mv$size > 0 && mv$data != 0
      munmap(mv$data ## i64, mv$size)
    # The size stays readable; only the bytes are gone.
    mv$closed = 1
    mv$data = 0
  0

# An element type's code is not its width: i8 is 108 and i16 is 116.
fn __mmap_element_bytes(ebits) (i64) i64
  bytes = w_array_storage_bits(ebits) >> 3
  bytes > 0 ? bytes : 1

fn __w_mmap_as_typed(mmap_val, ebits) (i64, i64) i64
  Tungsten.export!("__w_mmap_as_typed")
  mv = WMmapMetaView.at(mmap_val & -16)
  if mv$closed != 0
    w_raise_cstr_msg("Mmap#as_typed: mmap is closed")
  w_big_array_view(mv$data ## i64, ebits, mv$size / __mmap_element_bytes(ebits))

fn __w_mmap_view_at(mmap_val, byte_off, ebits, n_elems) (i64, i64, i64, i64) i64
  Tungsten.export!("__w_mmap_view_at")
  mv = WMmapMetaView.at(mmap_val & -16)
  if mv$closed != 0
    w_raise_cstr_msg("Mmap#view_at: mmap is closed")
  esz = __mmap_element_bytes(ebits)
  if byte_off < 0 || n_elems < 0 || byte_off + n_elems * esz > mv$size
    w_raise_cstr_msg("IndexError: Mmap#view_at range out of bounds")
  w_big_array_view((mv$data ## i64) + byte_off, ebits, n_elems)

fn __w_digest_string64(str_val) (i64) i64
  Tungsten.export!("__w_digest_string64")
  __addr_p = stack_alloc(8)
  __addr_sb = stack_alloc(8)
  s = __wv_is_rope?(str_val) ? w_rope_flatten(str_val) : str_val
  sb = 0 ## u64
  p = 0
  ptr_store_u64(__addr_sb, sb ## u64)
  ptr_store_u64(__addr_p, p ## u64)
  n = __str_ptr_len_fast(s, ((s ## u64) >> 1) & 7, __addr_sb, __addr_p)
  sb = ptr_load_u64(__addr_sb)
  p = ptr_load_u64(__addr_p) ## i64
  w_u64(w_rt_hash_wyhash(p, n))

fn __w_digest_bytes64(bytes_val) (i64) i64
  Tungsten.export!("__w_digest_bytes64")
  if __wv_is_array?(bytes_val)
    am = WArrayMetaView.at(__wv_arr_ptr(bytes_val))
    return w_u64(w_rt_hash_wyhash((am$slots ## i64) + (am$start ## i64), am$size ## i64))
  __w_digest_string64(bytes_val)

fn __w_digest_file64(path_val) (i64) i64
  Tungsten.export!("__w_digest_file64")
  bytes = __w_read_file_bytes(path_val) ## i64
  bytes == 0 ? 0 : __w_digest_bytes64(bytes)

# ---- Source Location Registry ----

fn __w_loc_set(file_cstr, line) (i64, i64) i64
  Tungsten.export!("__w_loc_set", "void(ptr,i32)")
  tls = WRtCoreTls.at(__rt_tls())
  tls$current_file = file_cstr ## u64
  tls$current_line = line
  tls$current_col = 0
  tls$loc_error = 0
  0

fn __w_loc_set_col(file_cstr, line, col) (i64, i64, i64) i64
  Tungsten.export!("__w_loc_set_col", "void(ptr,i32,i32)")
  __trace_loc_set(file_cstr, line, col)

fn w_raise_error_named(cls_cstr, msg_cstr) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  if w_exception_wants_error() == 0
    return w_raise(0)
  cls = wvalue_bits("RuntimeError") ## i64
  if cls_cstr != 0
    cls = w_string(cls_cstr)
  msg = wvalue_bits("") ## i64
  if msg_cstr != 0
    msg = w_string(msg_cstr)
  w_raise_error_value(cls, msg)

# The same with the class name and the message as strings.
fn w_raise_error_value(cls_wv, msg_wv) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  klass = ccall_nobox("w_class_by_name", cls_wv) ## i64
  if klass == 0
    klass = ccall_nobox("w_class_by_name", wvalue_bits("Error")) ## i64
  if klass != 0
    arg_slot = stack_alloc(8)
    raw_store_u64(arg_slot, 0, msg_wv)
    return w_raise(w_method_call_fast(klass, wvalue_bits("new"), arg_slot, 1))
  tagged = w_str_concat(w_str_concat(cls_wv, wvalue_bits(": ")), msg_wv)
  w_raise(tagged)

fn w_rt_die(msg_cstr) (i64) i64
  Tungsten.export!("w_rt_die", "void(ptr)")
  Tungsten.cold!
  w_raise_cstr_msg_ptr(msg_cstr)

fn w_rt_die_as(cls_cstr, msg_cstr) (i64, i64) i64
  Tungsten.export!("w_rt_die_as", "void(ptr,ptr)")
  Tungsten.cold!
  w_raise_error_named(cls_cstr, msg_cstr)

# Raised by compiled integer division (emit_int_binop in
# compiler/lib/lowering/ops.w) and by the runtime's boxed / and %.
fn w_zero_division() i64
  Tungsten.export!("w_zero_division", "void")
  Tungsten.cold!
  Tungsten.noinline!
  w_raise_error_named(__alg_non_sso_data_ptr(wvalue_bits("ZeroDivisionError")), __alg_non_sso_data_ptr(wvalue_bits("division by zero")))

# A write to a frozen array, from the runtime or from a typed array's inline
# store (compiler/lib/lowering/frozen_arrays.w).
fn w_frozen_array_error() i64
  Tungsten.export!("w_frozen_array_error", "void")
  Tungsten.cold!
  Tungsten.noinline!
  w_raise_error_named(__alg_non_sso_data_ptr(wvalue_bits("FrozenError")), __alg_non_sso_data_ptr(wvalue_bits("can't modify frozen Array")))

fn w_raise_cstr_msg_ptr(msg_cstr) (i64) i64
  Tungsten.cold!
  if msg_cstr == 0
    w_raise(wvalue_bits("RuntimeError"))
  __raise_tagged(w_string(msg_cstr))

# "TypeError: ..." raises a TypeError, so that a typed rescue finds it. A name
# that is no class stays in the text.
fn __raise_tagged(msg) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  buf = stack_alloc(8)
  at = stack_alloc(8)
  n = __str_ptr_len_fast(msg, ((msg ## u64) >> 1) & 7, buf, at)
  p = ptr_load_u64(at) ## i64
  i = 0
  while i < n && i < 32 && (raw_load_u8(p, i) | 32) >= 97 && (raw_load_u8(p, i) | 32) <= 122
    i += 1
  if i >= 6 && i + 2 < n && raw_load_u8(p, i) == 58 && raw_load_u8(p, i + 1) == 32
    klass = ccall_nobox("w_class_by_name", w_string_slice_raw(msg, 0, i)) ## i64
    if klass != 0
      arg_slot = stack_alloc(8)
      raw_store_u64(arg_slot, 0, w_string_slice_raw(msg, i + 2, n - i - 2))
      return w_raise(w_method_call_fast(klass, wvalue_bits("new"), arg_slot, 1))
  w_raise(msg)

fn w_typed_index_error(index, size) (i64, i64) i64
  Tungsten.export!("w_typed_index_error", "void(i64,i64)")
  Tungsten.cold!
  if w_exception_wants_error() == 0
    return w_raise(0)
  msg = w_str_concat(wvalue_bits("index "), w_int_to_s_fast(index))
  msg = w_str_concat(msg, wvalue_bits(" out of bounds for typed array of size "))
  msg = w_str_concat(msg, w_int_to_s_fast(size))
  cls_buf = stack_alloc(16)
  raw_store_u64(cls_buf, 0x7272457865646E49) # "IndexErr"
  raw_store_u32(cls_buf, 8, 0x00726F)        # "or\0"
  mp = __as_nul_cstr_alloc(msg)
  w_raise_error_named(cls_buf, mp)

# The same for a boxed index. An element of a typed array is a machine number,
# so a range that the compiler did not foresee (range_indices.w) cannot slice.
fn w_typed_index_error_boxed(index, size) (i64, i64) i64
  Tungsten.export!("w_typed_index_error_boxed", "void(i64,i64)")
  Tungsten.cold!
  if !__wv_is_int?(index) && __index_is_range?(index)
    return w_raise_cstr_msg("TypeError: expected an integer as the index of a typed array, got a Range")
  w_typed_index_error(__wv_as_int(index), size)

fn __w_cache_read(path_val) (i64) i64
  Tungsten.export!("__w_cache_read")
  0

fn __w_cache_write(path_val, value) (i64, i64) i64
  Tungsten.export!("__w_cache_write")
  0

fn __stat_type_str(mode) (u64) i64
  ft = mode & 0o170000
  if ft == 0o100000
    return wvalue_bits("file")
  if ft == 0o040000
    return wvalue_bits("directory")
  if ft == 0o120000
    return wvalue_bits("symlink")
  if ft == 0o020000
    return wvalue_bits("characterSpecial")
  if ft == 0o060000
    return wvalue_bits("blockSpecial")
  if ft == 0o010000
    return wvalue_bits("fifo")
  if ft == 0o140000
    return wvalue_bits("socket")
  wvalue_bits("unknown")

fn __w_file_stat_data(path_val, follow_val) (i64, i64) i64
  Tungsten.export!("__w_file_stat_data")
  cp = __as_nul_cstr_alloc(path_val)
  if __sandbox_stub(wvalue_bits("file_stat"), cp) != 0
    free(cp)
    return 0
  st = calloc(1, 256) ## i64
  rc = (follow_val != 0 && follow_val != 1) ? ccall_nobox("__rt_stat_call", cp, st) : ccall_nobox("__rt_lstat_call", cp, st)
  free(cp)
  __stat_result(st, rc)

# An open descriptor may outlive its path, and fdescfs can report the
# device of /dev/fd itself. Use fstat and share the platform layouts
# with stat/lstat. The descriptor is an unboxed POSIX fd.
fn __w_fstat_data(fd) (i64) i64
  Tungsten.export!("__w_fstat_data")
  __sandbox_gate(wvalue_bits("file_stat"), 0)
  st = calloc(1, 256) ## i64
  rc = ccall_nobox("__rt_fstat_call", fd, st)
  __stat_result(st, rc)

fn __stat_result(st, rc) (i64 i64) i64
  if rc != 0
    free(st)
    return 0
  res = w_array_new_empty()
  on macos
    w_array_push(res, w_u64(raw_load_u32(st, 0) ## u64))
    w_array_push(res, w_u64(raw_load_u64(st, 8)))
    mode = raw_load_u16(st, 4) ## u64
    w_array_push(res, w_u64(mode))
    w_array_push(res, w_u64(raw_load_u16(st, 6) ## u64))
    w_array_push(res, w_u64(raw_load_u32(st, 16) ## u64))
    w_array_push(res, w_u64(raw_load_u32(st, 20) ## u64))
    w_array_push(res, w_u64(raw_load_u32(st, 24) ## u64))
    w_array_push(res, w_int(raw_load_u64(st, 96) ## i64))
    w_array_push(res, w_int(raw_load_i32(st, 112) ## i64))
    w_array_push(res, w_int(raw_load_u64(st, 104) ## i64))
    w_array_push(res, __stat_timestamp(st, 32))
    w_array_push(res, __stat_timestamp(st, 48))
    w_array_push(res, __stat_timestamp(st, 64))
    bsec = raw_load_u64(st, 80) ## i64
    bnsec = raw_load_u64(st, 88) ## i64
    w_array_push(res, bsec > 0 ? __stat_time_ns(bsec, bnsec) : 0)
    w_array_push(res, __stat_type_str(mode))
  on linux && arm64
    w_array_push(res, w_u64(raw_load_u64(st, 0)))
    w_array_push(res, w_u64(raw_load_u64(st, 8)))
    mode = raw_load_u32(st, 16) ## u64
    w_array_push(res, w_u64(mode))
    w_array_push(res, w_u64(raw_load_u32(st, 20) ## u64))
    w_array_push(res, w_u64(raw_load_u32(st, 24) ## u64))
    w_array_push(res, w_u64(raw_load_u32(st, 28) ## u64))
    w_array_push(res, w_u64(raw_load_u64(st, 32)))
    w_array_push(res, w_int(raw_load_u64(st, 48) ## i64))
    w_array_push(res, w_int(raw_load_i32(st, 56) ## i64))
    w_array_push(res, w_int(raw_load_u64(st, 64) ## i64))
    w_array_push(res, __stat_timestamp(st, 72))
    w_array_push(res, __stat_timestamp(st, 88))
    w_array_push(res, __stat_timestamp(st, 104))
    w_array_push(res, 0)
    w_array_push(res, __stat_type_str(mode))
  on linux && !arm64
    w_array_push(res, w_u64(raw_load_u64(st, 0)))
    w_array_push(res, w_u64(raw_load_u64(st, 8)))
    w_array_push(res, w_u64(raw_load_u32(st, 24) ## u64))
    w_array_push(res, w_u64(raw_load_u64(st, 16)))
    w_array_push(res, w_u64(raw_load_u32(st, 28) ## u64))
    w_array_push(res, w_u64(raw_load_u32(st, 32) ## u64))
    w_array_push(res, w_u64(raw_load_u64(st, 40)))
    w_array_push(res, w_int(raw_load_u64(st, 48) ## i64))
    w_array_push(res, w_int(raw_load_u64(st, 56) ## i64))
    w_array_push(res, w_int(raw_load_u64(st, 64) ## i64))
    w_array_push(res, __stat_timestamp(st, 72))
    w_array_push(res, __stat_timestamp(st, 88))
    w_array_push(res, __stat_timestamp(st, 104))
    w_array_push(res, 0)
    w_array_push(res, __stat_type_str(raw_load_u32(st, 24) ## u64))
  free(st)
  res
