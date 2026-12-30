# Pure-Tungsten Quartz (CoreGraphics / CoreText / ImageIO) & Media
# (VideoToolbox / AVFoundation / CoreMedia / CoreVideo / AudioToolbox / CoreMIDI / Accelerate)
# Bridges — replaces runtime/quartz.c, runtime/media/media.c, runtime/media/media_avf.m,
# and runtime/media/media_sysdec.m (70 Quartz exports + 109 Media exports = 179 exports).
# Zero C/Objective-C runtime compilation; frameworks loaded lazily via dlopen/dlsym + libobjc.

# ==============================================================================
# Section 0: Shared State, Dynamic Framework Cache & Struct/Float FFI Helpers
# ==============================================================================

fn __qm_is_macos() () i64
  Tungsten.alwaysinline!
  on macos
    return 1
  0

fn __qm_state_slot() () i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %a = ptrtoint ptr @__w_rt_qm_state to i64
      ret i64 %a
  IR

fn __qm_atomic_load_i64(addr) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %addr to ptr
      %v = load atomic i64, ptr %p acquire, align 8
      ret i64 %v
  IR

fn __qm_atomic_store_i64(addr, val) (i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %addr to ptr
      store atomic i64 %val, ptr %p release, align 8
      ret i64 0
  IR

fn __qm_atomic_cas_i64(addr, expected, desired) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %addr to ptr
      %cx = cmpxchg ptr %p, i64 %expected, i64 %desired acq_rel acquire, align 8
      %ok = extractvalue { i64, i1 } %cx, 1
      %r = zext i1 %ok to i64
      ret i64 %r
  IR

fn __qm_state() () i64
  Tungsten.alwaysinline!
  slot = __qm_state_slot()
  p = __qm_atomic_load_i64(slot)
  if p != 0
    return p
  mem = raw_calloc(1, 16384)
  if __qm_atomic_cas_i64(slot, 0, mem) == 0
    raw_free(mem)
    return __qm_atomic_load_i64(slot)
  mem

fn __qm_cstr(wv) (i64) i64
  Tungsten.alwaysinline!
  w_rt_as_str(wv)

fn __qm_num(wv, what_wv) (i64, i64) f64
  if __wv_is_int?(wv)
    return __wv_as_int(wv) ## f64
  if __wv_is_double?(wv)
    return __wv_unbox_f64(wv)
  if wv == 0
    w_raise(w_str_concat(wvalue_bits("Canvas/Media: "), w_str_concat(what_wv, wvalue_bits(" must be a number"))))
    return ~0.0
  if (wv ## u64) == 0x8000_0000_0000_0000
    return ~0.0
  u = wv ## u64
  hi = u >> 48
  if hi == 0xFFFB || hi == 0xFFFD || hi == 0xFFFE || (hi == 0 && (u & 15) == 15 && u >= 16)
    return w_num_to_f64(wv)
  if hi == 0xFFFF || (u < 0x1_0000_0000 && wv != 1 && wv != 2)
    return wv ## f64
  w_raise(w_str_concat(wvalue_bits("Canvas/Media: "), w_str_concat(what_wv, wvalue_bits(" must be a number"))))
  ~0.0

fn __qm_num_or(wv, dflt, what_wv) (i64, f64, i64) f64
  wv == 0 ? dflt : __qm_num(wv, what_wv)

fn __qm_int(wv, dflt, what_wv) (i64, i64, i64) i64
  if wv == 0
    return dflt
  if __wv_is_int?(wv)
    return __wv_as_int(wv)
  if __wv_is_double?(wv)
    return __wv_unbox_f64(wv) ## i64
  if __wv_is_bigint?(wv)
    return w_to_i64(wv)
  if (wv ## u64) == 0x8000_0000_0000_0000
    return 0
  u = wv ## u64
  hi = u >> 48
  if hi == 0xFFFF || (u < 0x1_0000_0000 && wv != 1 && wv != 2)
    return wv
  __qm_num(wv, what_wv) ## i64

fn __qm_truthy(wv) (i64) i64
  Tungsten.alwaysinline!
  (wv == 0 || wv == 1) ? 0 : 1

fn __qm_is_text(wv) (i64) i64
  Tungsten.alwaysinline!
  (__wv_is_stringy?(wv) || __rt_is_rope?(wv) != 0) ? 1 : 0

# Writes NUL-terminated UTF-8 string into `buf` (up to `cap - 1` bytes) and returns length, or -1 if not text.
fn __qm_str_copy(wv, buf, cap) (i64, i64, i64) i64
  v = wv
  if __rt_is_rope?(v) != 0
    v = w_rope_flatten(v)
  if !__wv_is_stringy?(v)
    if cap > 0
      raw_store_u8(buf, 0, 0)
    return -1
  sc = stack_alloc(24)
  __rt_str_data_into(v & -2, sc, sc + 8, sc + 16)
  p = raw_load_u64(sc, 8) ## i64
  n = raw_load_u64(sc, 16) ## i64
  if n >= cap
    n = cap - 1
  if n > 0
    raw_memcpy(buf, p, n)
  raw_store_u8(buf, n, 0)
  n

fn __qm_cstr_eq_ci(a, b) (i64, i64) i64
  if a == 0 || b == 0
    return a == b ? 1 : 0
  i = 0
  while true
    ca = raw_load_u8(a, i) ## i64
    cb = raw_load_u8(b, i) ## i64
    if ca >= 65 && ca <= 90
      ca += 32
    if cb >= 65 && cb <= 90
      cb += 32
    if ca != cb
      return 0
    if ca == 0
      return 1
    i += 1
  0

fn __qm_cstr_eq_wv_ci(cstr, wv) (i64, i64) i64
  __qm_cstr_eq_ci(cstr, __qm_cstr(wv))

fn __qm_cstr_starts_ci(cstr, prefix_wv) (i64, i64) i64
  pfx = __qm_cstr(prefix_wv)
  i = 0
  while true
    cp = raw_load_u8(pfx, i) ## i64
    if cp == 0
      return 1
    ca = raw_load_u8(cstr, i) ## i64
    if ca >= 65 && ca <= 90
      ca += 32
    if cp >= 65 && cp <= 90
      cp += 32
    if ca != cp
      return 0
    i += 1
  1

# ---- Exact arm64 / x86_64 C & CoreGraphics/CoreText/CoreMedia ABI Wrappers ----

fn __qm_ll_cg_1d(fp, p0, d0_bits) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %a0 = inttoptr i64 %p0 to ptr
    %d0 = bitcast i64 %d0_bits to double
    call void %fn(ptr %a0, double %d0)
    ret i64 0
  IR

fn __qm_cg_1d(fp, p0, d0) (i64, i64, f64) i64
  Tungsten.alwaysinline!
  __qm_ll_cg_1d(fp, p0, raw_f64_to_bits(d0) ## i64)

fn __qm_ll_cg_2d(fp, p0, d0_bits, d1_bits) (i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %a0 = inttoptr i64 %p0 to ptr
    %d0 = bitcast i64 %d0_bits to double
    %d1 = bitcast i64 %d1_bits to double
    call void %fn(ptr %a0, double %d0, double %d1)
    ret i64 0
  IR

fn __qm_cg_2d(fp, p0, d0, d1) (i64, i64, f64, f64) i64
  Tungsten.alwaysinline!
  __qm_ll_cg_2d(fp, p0, raw_f64_to_bits(d0) ## i64, raw_f64_to_bits(d1) ## i64)

fn __qm_ll_cg_rect(fp, p0, x_b, y_b, w_b, h_b) (i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %a0 = inttoptr i64 %p0 to ptr
    %x = bitcast i64 %x_b to double
    %y = bitcast i64 %y_b to double
    %w = bitcast i64 %w_b to double
    %h = bitcast i64 %h_b to double
    call void %fn(ptr %a0, double %x, double %y, double %w, double %h)
    ret i64 0
  IR

fn __qm_cg_rect(fp, p0, x, y, w, h) (i64, i64, f64, f64, f64, f64) i64
  Tungsten.alwaysinline!
  __qm_ll_cg_rect(fp, p0, raw_f64_to_bits(x) ## i64, raw_f64_to_bits(y) ## i64, raw_f64_to_bits(w) ## i64, raw_f64_to_bits(h) ## i64)

fn __qm_ll_cg_draw_img(fp, ctx_i, x_b, y_b, w_b, h_b, img_i) (i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %ctx = inttoptr i64 %ctx_i to ptr
    %img = inttoptr i64 %img_i to ptr
    %x = bitcast i64 %x_b to double
    %y = bitcast i64 %y_b to double
    %w = bitcast i64 %w_b to double
    %h = bitcast i64 %h_b to double
    call void %fn(ptr %ctx, double %x, double %y, double %w, double %h, ptr %img)
    ret i64 0
  IR

fn __qm_cg_draw_img(fp, ctx, x, y, w, h, img) (i64, i64, f64, f64, f64, f64, i64) i64
  Tungsten.alwaysinline!
  __qm_ll_cg_draw_img(fp, ctx, raw_f64_to_bits(x) ## i64, raw_f64_to_bits(y) ## i64, raw_f64_to_bits(w) ## i64, raw_f64_to_bits(h) ## i64, img)

fn __qm_ll_path_2d(fp, path_i, m_i, x_b, y_b) (i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %p = inttoptr i64 %path_i to ptr
    %m = inttoptr i64 %m_i to ptr
    %x = bitcast i64 %x_b to double
    %y = bitcast i64 %y_b to double
    call void %fn(ptr %p, ptr %m, double %x, double %y)
    ret i64 0
  IR

fn __qm_path_2d(fp, path, m, x, y) (i64, i64, i64, f64, f64) i64
  Tungsten.alwaysinline!
  __qm_ll_path_2d(fp, path, m, raw_f64_to_bits(x) ## i64, raw_f64_to_bits(y) ## i64)

fn __qm_ll_path_4d(fp, path_i, m_i, a_b, b_b, c_b, d_b) (i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %p = inttoptr i64 %path_i to ptr
    %m = inttoptr i64 %m_i to ptr
    %a = bitcast i64 %a_b to double
    %b = bitcast i64 %b_b to double
    %c = bitcast i64 %c_b to double
    %d = bitcast i64 %d_b to double
    call void %fn(ptr %p, ptr %m, double %a, double %b, double %c, double %d)
    ret i64 0
  IR

fn __qm_path_4d(fp, path, m, a, b, c, d) (i64, i64, i64, f64, f64, f64, f64) i64
  Tungsten.alwaysinline!
  __qm_ll_path_4d(fp, path, m, raw_f64_to_bits(a) ## i64, raw_f64_to_bits(b) ## i64, raw_f64_to_bits(c) ## i64, raw_f64_to_bits(d) ## i64)

fn __qm_ll_path_6d(fp, path_i, m_i, a_b, b_b, c_b, d_b, e_b, f_b) (i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %p = inttoptr i64 %path_i to ptr
    %m = inttoptr i64 %m_i to ptr
    %a = bitcast i64 %a_b to double
    %b = bitcast i64 %b_b to double
    %c = bitcast i64 %c_b to double
    %d = bitcast i64 %d_b to double
    %e = bitcast i64 %e_b to double
    %f = bitcast i64 %f_b to double
    call void %fn(ptr %p, ptr %m, double %a, double %b, double %c, double %d, double %e, double %f)
    ret i64 0
  IR

fn __qm_path_6d(fp, path, m, a, b, c, d, e, f) (i64, i64, i64, f64, f64, f64, f64, f64, f64) i64
  Tungsten.alwaysinline!
  __qm_ll_path_6d(fp, path, m, raw_f64_to_bits(a) ## i64, raw_f64_to_bits(b) ## i64, raw_f64_to_bits(c) ## i64, raw_f64_to_bits(d) ## i64, raw_f64_to_bits(e) ## i64, raw_f64_to_bits(f) ## i64)

fn __qm_ll_path_arc(fp, path_i, m_i, cx_b, cy_b, r_b, a0_b, a1_b, cw) (i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %p = inttoptr i64 %path_i to ptr
    %m = inttoptr i64 %m_i to ptr
    %cx = bitcast i64 %cx_b to double
    %cy = bitcast i64 %cy_b to double
    %r = bitcast i64 %r_b to double
    %a0 = bitcast i64 %a0_b to double
    %a1 = bitcast i64 %a1_b to double
    %b = icmp ne i64 %cw, 0
    call void %fn(ptr %p, ptr %m, double %cx, double %cy, double %r, double %a0, double %a1, i1 zeroext %b)
    ret i64 0
  IR

fn __qm_path_arc(fp, path, m, cx, cy, r, a0, a1, cw) (i64, i64, i64, f64, f64, f64, f64, f64, i64) i64
  Tungsten.alwaysinline!
  __qm_ll_path_arc(fp, path, m, raw_f64_to_bits(cx) ## i64, raw_f64_to_bits(cy) ## i64, raw_f64_to_bits(r) ## i64, raw_f64_to_bits(a0) ## i64, raw_f64_to_bits(a1) ## i64, cw)

fn __qm_ll_path_arcto(fp, path_i, m_i, x1_b, y1_b, x2_b, y2_b, r_b) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %p = inttoptr i64 %path_i to ptr
    %m = inttoptr i64 %m_i to ptr
    %x1 = bitcast i64 %x1_b to double
    %y1 = bitcast i64 %y1_b to double
    %x2 = bitcast i64 %x2_b to double
    %y2 = bitcast i64 %y2_b to double
    %r = bitcast i64 %r_b to double
    call void %fn(ptr %p, ptr %m, double %x1, double %y1, double %x2, double %y2, double %r)
    ret i64 0
  IR

fn __qm_path_arcto(fp, path, m, x1, y1, x2, y2, r) (i64, i64, i64, f64, f64, f64, f64, f64) i64
  Tungsten.alwaysinline!
  __qm_ll_path_arcto(fp, path, m, raw_f64_to_bits(x1) ## i64, raw_f64_to_bits(y1) ## i64, raw_f64_to_bits(x2) ## i64, raw_f64_to_bits(y2) ## i64, raw_f64_to_bits(r) ## i64)

fn __qm_ll_path_contains(fp, path_i, m_i, x_b, y_b, eo) (i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %p = inttoptr i64 %path_i to ptr
    %m = inttoptr i64 %m_i to ptr
    %x = bitcast i64 %x_b to double
    %y = bitcast i64 %y_b to double
    %eob = icmp ne i64 %eo, 0
    %r = call zeroext i1 %fn(ptr %p, ptr %m, double %x, double %y, i1 zeroext %eob)
    %ri = zext i1 %r to i64
    ret i64 %ri
  IR

fn __qm_path_contains(fp, path, m, x, y, eo) (i64, i64, i64, f64, f64, i64) i64
  Tungsten.alwaysinline!
  __qm_ll_path_contains(fp, path, m, raw_f64_to_bits(x) ## i64, raw_f64_to_bits(y) ## i64, eo)

# CGAffineTransform = 6 x double (48 bytes > 16B non-HFA: passed by indirect ptr on arm64, byval on x86_64; returned via sret)
fn __qm_cg_mat_pass_arm64(fp, ctx_i, mat_ptr) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %ctx = inttoptr i64 %ctx_i to ptr
    %m = inttoptr i64 %mat_ptr to ptr
    call void %fn(ptr %ctx, ptr nonnull %m)
    ret i64 0
  IR

fn __qm_cg_mat_pass_x64(fp, ctx_i, mat_ptr) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %ctx = inttoptr i64 %ctx_i to ptr
    %m = inttoptr i64 %mat_ptr to ptr
    call void %fn(ptr %ctx, ptr byval([6 x double]) align 8 %m)
    ret i64 0
  IR

fn __qm_cg_mat_pass(fp, ctx, a, b, c, d, tx, ty) (i64, i64, f64, f64, f64, f64, f64, f64) i64
  m = stack_alloc(48)
  raw_store_f64(m, 0, a)
  raw_store_f64(m, 8, b)
  raw_store_f64(m, 16, c)
  raw_store_f64(m, 24, d)
  raw_store_f64(m, 32, tx)
  raw_store_f64(m, 40, ty)
  on arm64
    return __qm_cg_mat_pass_arm64(fp, ctx, m)
  __qm_cg_mat_pass_x64(fp, ctx, m)

fn __qm_cg_get_ctm(fp, ctx_i, out48) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %ctx = inttoptr i64 %ctx_i to ptr
    %out = inttoptr i64 %out48 to ptr
    call void %fn(ptr sret([6 x double]) align 8 %out, ptr %ctx)
    ret i64 0
  IR

fn __qm_ll_cg_shadow(fp, ctx_i, dx_b, dy_b, blur_b, col_i) (i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %ctx = inttoptr i64 %ctx_i to ptr
    %col = inttoptr i64 %col_i to ptr
    %dx = bitcast i64 %dx_b to double
    %dy = bitcast i64 %dy_b to double
    %bl = bitcast i64 %blur_b to double
    call void %fn(ptr %ctx, double %dx, double %dy, double %bl, ptr %col)
    ret i64 0
  IR

fn __qm_cg_shadow(fp, ctx, dx, dy, blur, col) (i64, i64, f64, f64, f64, i64) i64
  Tungsten.alwaysinline!
  __qm_ll_cg_shadow(fp, ctx, raw_f64_to_bits(dx) ## i64, raw_f64_to_bits(dy) ## i64, raw_f64_to_bits(blur) ## i64, col)

fn __qm_ll_cg_dash(fp, ctx_i, phase_b, lens_i, cnt) (i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %ctx = inttoptr i64 %ctx_i to ptr
    %lens = inttoptr i64 %lens_i to ptr
    %ph = bitcast i64 %phase_b to double
    call void %fn(ptr %ctx, double %ph, ptr %lens, i64 %cnt)
    ret i64 0
  IR

fn __qm_cg_dash(fp, ctx, phase, lens, cnt) (i64, i64, f64, i64, i64) i64
  Tungsten.alwaysinline!
  __qm_ll_cg_dash(fp, ctx, raw_f64_to_bits(phase) ## i64, lens, cnt)

fn __qm_ll_cg_lgrad(fp, ctx_i, grad_i, x0_b, y0_b, x1_b, y1_b, opts) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %ctx = inttoptr i64 %ctx_i to ptr
    %grad = inttoptr i64 %grad_i to ptr
    %x0 = bitcast i64 %x0_b to double
    %y0 = bitcast i64 %y0_b to double
    %x1 = bitcast i64 %x1_b to double
    %y1 = bitcast i64 %y1_b to double
    %o32 = trunc i64 %opts to i32
    call void %fn(ptr %ctx, ptr %grad, double %x0, double %y0, double %x1, double %y1, i32 %o32)
    ret i64 0
  IR

fn __qm_cg_lgrad(fp, ctx, grad, x0, y0, x1, y1, opts) (i64, i64, i64, f64, f64, f64, f64, i64) i64
  Tungsten.alwaysinline!
  __qm_ll_cg_lgrad(fp, ctx, grad, raw_f64_to_bits(x0) ## i64, raw_f64_to_bits(y0) ## i64, raw_f64_to_bits(x1) ## i64, raw_f64_to_bits(y1) ## i64, opts)

fn __qm_ll_cg_rgrad(fp, ctx_i, grad_i, sx_b, sy_b, sr_b, ex_b, ey_b, er_b, opts) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %ctx = inttoptr i64 %ctx_i to ptr
    %grad = inttoptr i64 %grad_i to ptr
    %sx = bitcast i64 %sx_b to double
    %sy = bitcast i64 %sy_b to double
    %sr = bitcast i64 %sr_b to double
    %ex = bitcast i64 %ex_b to double
    %ey = bitcast i64 %ey_b to double
    %er = bitcast i64 %er_b to double
    %o32 = trunc i64 %opts to i32
    call void %fn(ptr %ctx, ptr %grad, double %sx, double %sy, double %sr, double %ex, double %ey, double %er, i32 %o32)
    ret i64 0
  IR

fn __qm_cg_rgrad(fp, ctx, grad, sx, sy, sr, ex, ey, er, opts) (i64, i64, i64, f64, f64, f64, f64, f64, f64, i64) i64
  Tungsten.alwaysinline!
  __qm_ll_cg_rgrad(fp, ctx, grad, raw_f64_to_bits(sx) ## i64, raw_f64_to_bits(sy) ## i64, raw_f64_to_bits(sr) ## i64, raw_f64_to_bits(ex) ## i64, raw_f64_to_bits(ey) ## i64, raw_f64_to_bits(er) ## i64, opts)

fn __qm_ll_ct_font(fp, arg_i, sz_b, mat_i) (i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %a = inttoptr i64 %arg_i to ptr
    %m = inttoptr i64 %mat_i to ptr
    %sz = bitcast i64 %sz_b to double
    %r = call ptr %fn(ptr %a, double %sz, ptr %m)
    %ri = ptrtoint ptr %r to i64
    ret i64 %ri
  IR

fn __qm_ct_font(fp, arg, sz, mat) (i64, i64, f64, i64) i64
  Tungsten.alwaysinline!
  __qm_ll_ct_font(fp, arg, raw_f64_to_bits(sz) ## i64, mat)

fn __qm_ll_ct_typo(fp, line_i, asc_i, desc_i, lead_i) (i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %ln = inttoptr i64 %line_i to ptr
    %ap = inttoptr i64 %asc_i to ptr
    %dp = inttoptr i64 %desc_i to ptr
    %lp = inttoptr i64 %lead_i to ptr
    %w = call double %fn(ptr %ln, ptr %ap, ptr %dp, ptr %lp)
    %wb = bitcast double %w to i64
    ret i64 %wb
  IR

fn __qm_ct_typo(fp, line, asc_p, desc_p, lead_p) (i64, i64, i64, i64, i64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__qm_ll_ct_typo(fp, line, asc_p, desc_p, lead_p) ## u64)

fn __qm_ll_ct_img_bounds(fp, line_i, ctx_i, out32) (i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %ln = inttoptr i64 %line_i to ptr
    %ctx = inttoptr i64 %ctx_i to ptr
    %out = inttoptr i64 %out32 to ptr
    %st = call { double, double, double, double } %fn(ptr %ln, ptr %ctx)
    %v0 = extractvalue { double, double, double, double } %st, 0
    %v1 = extractvalue { double, double, double, double } %st, 1
    %v2 = extractvalue { double, double, double, double } %st, 2
    %v3 = extractvalue { double, double, double, double } %st, 3
    store double %v0, ptr %out, align 8
    %p1 = getelementptr inbounds double, ptr %out, i64 1
    store double %v1, ptr %p1, align 8
    %p2 = getelementptr inbounds double, ptr %out, i64 2
    store double %v2, ptr %p2, align 8
    %p3 = getelementptr inbounds double, ptr %out, i64 3
    store double %v3, ptr %p3, align 8
    ret i64 0
  IR

# ---- Dynamic Framework Loader (Slots in __qm_state()) ----
#   [0]   inited
#   [8]   CoreFoundation
#   [16]  CoreGraphics
#   [24]  CoreText
#   [32]  ImageIO
#   [40]  Foundation
#   [48]  VideoToolbox
#   [56]  CoreMedia
#   [64]  CoreVideo
#   [72]  AVFoundation
#   [80]  AudioToolbox
#   [88]  CoreMIDI
#   [96]  Accelerate
#   [104] Metal
#   [112] libobjc
#   [120] objc_msgSend
#   [128] sel_registerName
#   [136] objc_getClass
#   [144] objc_autoreleasePoolPush
#   [152] objc_autoreleasePoolPop
#   [160] _NSConcreteStackBlock
#   [168] block_desc_48
#   [176] reg_lock (pthread_mutex_t*)
#   [184] cg_canvases (4096 * 8)
#   [192] cg_canvas_gen (4096 * 4)
#   [200] cg_canvas_live
#   [208] cg_canvas_bytes
#   [216] cg_images (4096 * 8)
#   [224] cg_image_gen (4096 * 4)
#   [232] cg_image_live
#   [240] cg_image_bytes
#   [248] cg_fonts_count
#   [256] cg_srgb_cs
#   [264] media_lock (pthread_mutex_t*)
#   [272] media_handles (8192 * 16: ptr, kind_gen)
#   [280] media_enc_live
#   [288] media_seg_live
#   [296] media_seg_bytes
#   [304] media_mux_live
#   [312] media_codecs_arr (cached WValue or 0)
#   [320] media_metal_dev
#   [328] media_buffer_cache (CVMetalBufferCache; -1 when there is none)
#   [336] IOSurface

fn __qm_init() () i64
  st = __qm_state()
  if raw_load_u64(st, 0) != 0
    return st
  if __qm_is_macos() == 0
    raw_store_u64(st, 0, 1)
    return st
  lo = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libobjc.A.dylib")), 1)
  raw_store_u64(st, 112, lo)
  if lo != 0
    raw_store_u64(st, 120, dlsym(lo, __qm_cstr(wvalue_bits("objc_msgSend"))))
    raw_store_u64(st, 128, dlsym(lo, __qm_cstr(wvalue_bits("sel_registerName"))))
    raw_store_u64(st, 136, dlsym(lo, __qm_cstr(wvalue_bits("objc_getClass"))))
    raw_store_u64(st, 144, dlsym(lo, __qm_cstr(wvalue_bits("objc_autoreleasePoolPush"))))
    raw_store_u64(st, 152, dlsym(lo, __qm_cstr(wvalue_bits("objc_autoreleasePoolPop"))))
  lsys = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
  if lsys != 0
    raw_store_u64(st, 160, dlsym(lsys, __qm_cstr(wvalue_bits("_NSConcreteStackBlock"))))
  desc = raw_calloc(1, 16)
  raw_store_u64(desc, 0, 0)
  raw_store_u64(desc, 8, 48)
  raw_store_u64(st, 168, desc)
  raw_store_u64(st, 8, dlopen(__qm_cstr(wvalue_bits("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")), 1))
  raw_store_u64(st, 40, dlopen(__qm_cstr(wvalue_bits("/System/Library/Frameworks/Foundation.framework/Foundation")), 1))
  mtx1 = raw_calloc(1, 64)
  pthread_mutex_init(mtx1, 0)
  raw_store_u64(st, 176, mtx1)
  raw_store_u64(st, 184, raw_calloc(4096, 8))
  raw_store_u64(st, 192, raw_calloc(4096, 4))
  raw_store_u64(st, 216, raw_calloc(4096, 8))
  raw_store_u64(st, 224, raw_calloc(4096, 4))
  mtx2 = raw_calloc(1, 64)
  pthread_mutex_init(mtx2, 0)
  raw_store_u64(st, 264, mtx2)
  raw_store_u64(st, 272, raw_calloc(8192, 16))
  # Resolve the host-tick timebase here (what __p3_tb_init does) on the thread that opens media, so a
  # real-time callback (Core Audio render, VideoToolbox output) never runs that dlopen/dlsym path.
  if raw_load_u32(st, 12292) == 0
    tb_sys = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
    tb_fp = tb_sys != 0 ? dlsym(tb_sys, __qm_cstr(wvalue_bits("mach_timebase_info"))) : 0
    tb = stack_alloc(8)
    raw_store_u32(tb, 0, 1)
    raw_store_u32(tb, 4, 1)
    if tb_fp != 0
      ffi_call_1(tb_fp, tb)
    tb_n = raw_load_u32(tb, 0)
    tb_d = raw_load_u32(tb, 4)
    if tb_d == 0
      tb_n = 1
      tb_d = 1
    raw_store_u32(st, 12288, tb_n)
    raw_store_u32(st, 12292, tb_d)
  raw_store_u64(st, 0, 1)
  st

fn __qm_fw_load_slow(st, slot, path_wv) (i64, i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  h = dlopen(__qm_cstr(path_wv), 1)
  raw_store_u64(st, slot, (h == 0 ? -1 : h) ## u64)
  h

fn __qm_fw(slot, path_wv) (i64, i64) i64
  st = __qm_init()
  h = raw_load_u64(st, slot) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __qm_fw_load_slow(st, slot, path_wv)

fn __qm_cf() () i64
  raw_load_u64(__qm_init(), 8) ## i64

fn __qm_cg() () i64
  st = __qm_init()
  h = raw_load_u64(st, 16) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __qm_fw_load_slow(st, 16, wvalue_bits("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"))

fn __qm_ct() () i64
  st = __qm_init()
  h = raw_load_u64(st, 24) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __qm_fw_load_slow(st, 24, wvalue_bits("/System/Library/Frameworks/CoreText.framework/CoreText"))

fn __qm_iio() () i64
  st = __qm_init()
  h = raw_load_u64(st, 32) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __qm_fw_load_slow(st, 32, wvalue_bits("/System/Library/Frameworks/ImageIO.framework/ImageIO"))

fn __qm_vt() () i64
  st = __qm_init()
  h = raw_load_u64(st, 48) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __qm_fw_load_slow(st, 48, wvalue_bits("/System/Library/Frameworks/VideoToolbox.framework/VideoToolbox"))

fn __qm_cm() () i64
  st = __qm_init()
  h = raw_load_u64(st, 56) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __qm_fw_load_slow(st, 56, wvalue_bits("/System/Library/Frameworks/CoreMedia.framework/CoreMedia"))

fn __qm_cv() () i64
  st = __qm_init()
  h = raw_load_u64(st, 64) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __qm_fw_load_slow(st, 64, wvalue_bits("/System/Library/Frameworks/CoreVideo.framework/CoreVideo"))

fn __qm_avf() () i64
  st = __qm_init()
  h = raw_load_u64(st, 72) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __qm_fw_load_slow(st, 72, wvalue_bits("/System/Library/Frameworks/AVFoundation.framework/AVFoundation"))

fn __qm_at() () i64
  st = __qm_init()
  h = raw_load_u64(st, 80) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __qm_fw_load_slow(st, 80, wvalue_bits("/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox"))

fn __qm_midi() () i64
  st = __qm_init()
  h = raw_load_u64(st, 88) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __qm_fw_load_slow(st, 88, wvalue_bits("/System/Library/Frameworks/CoreMIDI.framework/CoreMIDI"))

fn __qm_accel() () i64
  st = __qm_init()
  h = raw_load_u64(st, 96) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __qm_fw_load_slow(st, 96, wvalue_bits("/System/Library/Frameworks/Accelerate.framework/Accelerate"))

fn __qm_metal() () i64
  st = __qm_init()
  h = raw_load_u64(st, 104) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __qm_fw_load_slow(st, 104, wvalue_bits("/System/Library/Frameworks/Metal.framework/Metal"))

fn __qm_iosurface() () i64
  st = __qm_init()
  h = raw_load_u64(st, 336) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __qm_fw_load_slow(st, 336, wvalue_bits("/System/Library/Frameworks/IOSurface.framework/IOSurface"))

# The address of a framework's function. dlsym searches the framework's export table each time,
# longer than many of the calls made with its answer (a line_to, a save), so each answer is kept:
# a table of 2048 records [fw, address, name], filled from any thread and never emptied, since
# frameworks stay loaded.
fn __qm_sym(fw, name_wv) (i64, i64) i64
  if fw == 0
    return 0
  name = __qm_cstr(name_wv)
  slot = __qm_state() + 16376
  tab = __qm_atomic_load_i64(slot)
  if tab == 0
    tab = raw_calloc(2048, 8)
    if __qm_atomic_cas_i64(slot, 0, tab) == 0
      raw_free(tab)
      tab = __qm_atomic_load_i64(slot)
  h = 0 ## i64
  n = 0 ## i64
  c = raw_load_u8(name, 0) ## i64
  while c != 0
    h = (h * 31 + c) & 0x0FFF_FFFF
    n += 1
    c = raw_load_u8(name, n) ## i64
  i = 0
  while i < 8
    p = tab + (((h + i) & 2047) << 3)
    rec = __qm_atomic_load_i64(p)
    if rec == 0
      fp = dlsym(fw, name) ## i64
      if fp != 0
        rec = raw_calloc(1, 17 + n)
        raw_store_u64(rec, 0, fw)
        raw_store_u64(rec, 8, fp)
        memcpy(rec + 16, name, n)
        if __qm_atomic_cas_i64(p, 0, rec) == 0
          raw_free(rec)
      return fp
    if (raw_load_u64(rec, 0) ## i64) == fw && strcmp(rec + 16, name) == 0
      return raw_load_u64(rec, 8) ## i64
    i += 1
  dlsym(fw, name)

# Fixed slots for the hot text path, above the media state (ends at 14000).
# The framework handles stay loaded. Cache only successful resolutions,
# never the values stored at exported data addresses. Each slot belongs
# to one (framework, symbol) pair. Concurrent first lookups are equivalent.
fn __qm_text_sym(fw, name_wv, offset) (i64, i64, i64) i64
  p = __qm_state() + 14000 + offset
  fp = __qm_atomic_load_i64(p)
  if fp == 0 && fw != 0
    fp = __qm_sym(fw, name_wv)
    if fp != 0
      __qm_atomic_store_i64(p, fp)
  fp

fn __qm_text_const(fw, name_wv, offset) (i64, i64, i64) i64
  p = __qm_text_sym(fw, name_wv, offset)
  p != 0 ? (raw_load_u64(p, 0) ## i64) : 0

fn __qm_const_ptr(fw, name_wv) (i64, i64) i64
  p = __qm_sym(fw, name_wv)
  p != 0 ? (raw_load_u64(p, 0) ## i64) : 0

fn __qm_cfrelease(ref) (i64) i64
  if ref != 0
    fp = __qm_text_sym(__qm_cf(), wvalue_bits("CFRelease"), 0)
    if fp != 0
      ffi_call_1(fp, ref)
  0

fn __qm_cfretain(ref) (i64) i64
  if ref != 0
    fp = __qm_text_sym(__qm_cf(), wvalue_bits("CFRetain"), 8)
    if fp != 0
      return ffi_call_1(fp, ref)
  0

fn __qm_cfstr_bytes(ptr, n) (i64, i64) i64
  cf = __qm_cf()
  fp = __qm_text_sym(cf, wvalue_bits("CFStringCreateWithBytes"), 16)
  r = fp != 0 ? ffi_call_5(fp, 0, ptr, n, 0x08000100, 0) : 0
  if r == 0
    fp2 = __qm_sym(cf, wvalue_bits("CFStringCreateWithCString"))
    r = fp2 != 0 ? ffi_call_3(fp2, 0, __qm_cstr(wvalue_bits("")), 0x08000100) : 0
  r

fn __qm_cfstr_cstr(cstr) (i64) i64
  __qm_cfstr_bytes(cstr, cstr != 0 ? strlen(cstr) : 0)

fn __qm_cfstr_wv(wv) (i64) i64
  cstr = __qm_cstr(wv)
  __qm_cfstr_cstr(cstr)

fn __qm_wv_from_cfstr(cfs) (i64) i64
  if cfs == 0
    return 0
  buf = stack_alloc(1024)
  fp = __qm_sym(__qm_cf(), wvalue_bits("CFStringGetCString"))
  if fp == 0 || ffi_call_i32_4(fp, cfs, buf, 1024, 0x08000100) == 0
    return 0
  w_string(buf)

fn __qm_pool_push() () i64
  fp = raw_load_u64(__qm_init(), 144) ## i64
  fp != 0 ? ffi_call_0(fp) : 0

fn __qm_pool_pop(pool) (i64) i64
  if pool != 0
    fp = raw_load_u64(__qm_init(), 152) ## i64
    if fp != 0
      ffi_call_1(fp, pool)
  0

fn __qm_sel(wv) (i64) i64
  fp = raw_load_u64(__qm_init(), 128) ## i64
  fp != 0 ? ffi_call_1(fp, __qm_cstr(wv)) : 0

fn __qm_cls(wv) (i64) i64
  fp = raw_load_u64(__qm_init(), 136) ## i64
  fp != 0 ? ffi_call_1(fp, __qm_cstr(wv)) : 0

fn __qm_msg0(recv, sel_wv) (i64, i64) i64
  recv != 0 ? ffi_call_2(raw_load_u64(__qm_init(), 120) ## i64, recv, __qm_sel(sel_wv)) : 0

fn __qm_msg1(recv, sel_wv, a0) (i64, i64, i64) i64
  recv != 0 ? ffi_call_3(raw_load_u64(__qm_init(), 120) ## i64, recv, __qm_sel(sel_wv), a0) : 0

fn __qm_msg2(recv, sel_wv, a0, a1) (i64, i64, i64, i64) i64
  recv != 0 ? ffi_call_4(raw_load_u64(__qm_init(), 120) ## i64, recv, __qm_sel(sel_wv), a0, a1) : 0

fn __qm_msg3(recv, sel_wv, a0, a1, a2) (i64, i64, i64, i64, i64) i64
  recv != 0 ? ffi_call_5(raw_load_u64(__qm_init(), 120) ## i64, recv, __qm_sel(sel_wv), a0, a1, a2) : 0

fn __qm_msg4(recv, sel_wv, a0, a1, a2, a3) (i64, i64, i64, i64, i64, i64) i64
  recv != 0 ? ffi_call_6(raw_load_u64(__qm_init(), 120) ## i64, recv, __qm_sel(sel_wv), a0, a1, a2, a3) : 0

fn __qm_msg_f64_0(recv, sel_wv) (i64, i64) f64
  recv != 0 ? raw_bits_to_f64(ffi_call_2i_ret_f64_bits(raw_load_u64(__qm_init(), 120) ## i64, recv, __qm_sel(sel_wv)) ## u64) : ~0.0

fn __qm_ll_2i_ret_f32_bits(fp, p0, p1) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fn = inttoptr i64 %fp to ptr
      %a0 = inttoptr i64 %p0 to ptr
      %a1 = inttoptr i64 %p1 to ptr
      %rf = call float %fn(ptr %a0, ptr %a1)
      %rd = fpext float %rf to double
      %rb = bitcast double %rd to i64
      ret i64 %rb
  IR

fn __qm_msg_f32_0(recv, sel_wv) (i64, i64) f64
  recv != 0 ? raw_bits_to_f64(__qm_ll_2i_ret_f32_bits(raw_load_u64(__qm_init(), 120) ## i64, recv, __qm_sel(sel_wv)) ## u64) : ~0.0

fn __qm_msg_1d(recv, sel_wv, d0) (i64, i64, f64) i64
  recv != 0 ? ffi_call_2i_1d(raw_load_u64(__qm_init(), 120) ## i64, recv, __qm_sel(sel_wv), raw_f64_to_bits(d0)) : 0

fn __qm_nsstr(cstr) (i64) i64
  cls = __qm_cls(wvalue_bits("NSString"))
  if cls == 0 || cstr == 0
    return 0
  __qm_msg1(cls, wvalue_bits("stringWithUTF8String:"), cstr)

fn __qm_nsurl_file(cstr) (i64) i64
  __qm_msg1(__qm_cls(wvalue_bits("NSURL")), wvalue_bits("fileURLWithPath:"), __qm_nsstr(cstr))

# ==============================================================================
# Section 1: Quartz / CoreGraphics / CoreText / ImageIO Bridge (70 exports)
# ==============================================================================

fn w_cg_available() () i64
  Tungsten.export!("w_cg_available")
  __qm_is_macos() != 0 ? 2 : 1

fn __cg_require_macos() () i64
  if __qm_is_macos() == 0
    w_raise(wvalue_bits("Canvas needs macOS CoreGraphics/CoreText"))
  0

# Colour spaces (0..12):
#   0 srgb, 1 rec709, 2 display_p3, 3 linear_srgb, 4 extended_srgb,
#   5 extended_linear_srgb, 6 linear_display_p3, 7 extended_display_p3,
#   8 rec2020, 9 linear_rec2020, 10 dci_p3, 11 adobe_rgb, 12 acescg
fn __cg_space_name_wv(si) (i64) i64
  if si == 0
    return wvalue_bits("srgb")
  if si == 1
    return wvalue_bits("rec709")
  if si == 2
    return wvalue_bits("display_p3")
  if si == 3
    return wvalue_bits("linear_srgb")
  if si == 4
    return wvalue_bits("extended_srgb")
  if si == 5
    return wvalue_bits("extended_linear_srgb")
  if si == 6
    return wvalue_bits("linear_display_p3")
  if si == 7
    return wvalue_bits("extended_display_p3")
  if si == 8
    return wvalue_bits("rec2020")
  if si == 9
    return wvalue_bits("linear_rec2020")
  if si == 10
    return wvalue_bits("dci_p3")
  if si == 11
    return wvalue_bits("adobe_rgb")
  wvalue_bits("acescg")

fn __cg_space_cg_sym_wv(si) (i64) i64
  if si == 0
    return wvalue_bits("kCGColorSpaceSRGB")
  if si == 1
    return wvalue_bits("kCGColorSpaceITUR_709")
  if si == 2
    return wvalue_bits("kCGColorSpaceDisplayP3")
  if si == 3
    return wvalue_bits("kCGColorSpaceLinearSRGB")
  if si == 4
    return wvalue_bits("kCGColorSpaceExtendedSRGB")
  if si == 5
    return wvalue_bits("kCGColorSpaceExtendedLinearSRGB")
  if si == 6
    return wvalue_bits("kCGColorSpaceLinearDisplayP3")
  if si == 7
    return wvalue_bits("kCGColorSpaceExtendedDisplayP3")
  if si == 8
    return wvalue_bits("kCGColorSpaceITUR_2020")
  if si == 9
    return wvalue_bits("kCGColorSpaceLinearITUR_2020")
  if si == 10
    return wvalue_bits("kCGColorSpaceDCIP3")
  if si == 11
    return wvalue_bits("kCGColorSpaceAdobeRGB1998")
  wvalue_bits("kCGColorSpaceACESCGLinear")

fn __cg_space_index(cstr) (i64) i64
  i = 0
  while i < 13
    if __qm_cstr_eq_wv_ci(cstr, __cg_space_name_wv(i)) != 0
      return i
    i += 1
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("itur_709")) != 0
    return 1
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("p3")) != 0
    return 2
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("itur_2020")) != 0
    return 8
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("aces_cg")) != 0
    return 12
  -1

fn __cg_create_colorspace(si) (i64) i64
  cg = __qm_cg()
  nm = __qm_const_ptr(cg, __cg_space_cg_sym_wv(si))
  fp = __qm_sym(cg, wvalue_bits("CGColorSpaceCreateWithName"))
  (nm != 0 && fp != 0) ? ffi_call_1(fp, nm) : 0

fn __cg_srgb_cs() () i64
  st = __qm_init()
  cs = raw_load_u64(st, 256) ## i64
  if cs != 0
    return cs
  cs = __cg_create_colorspace(0)
  raw_store_u64(st, 256, cs ## u64)
  cs

fn __cg_selector_for_cs(cs) (i64) i64
  if cs == 0
    return wvalue_bits("srgb")
  cg = __qm_cg()
  cf = __qm_cf()
  fp_nm = __qm_sym(cg, wvalue_bits("CGColorSpaceCopyName"))
  fp_eq = __qm_sym(cf, wvalue_bits("CFEqual"))
  if fp_nm == 0 || fp_eq == 0
    return wvalue_bits("srgb")
  nm = ffi_call_1(fp_nm, cs)
  if nm == 0
    return wvalue_bits("srgb")
  out = 0 ## i64
  i = 0
  while i < 13
    k = __qm_const_ptr(cg, __cg_space_cg_sym_wv(i))
    if k != 0 && ffi_call_i32_2(fp_eq, nm, k) != 0
      out = __cg_space_name_wv(i)
      break
    i += 1
  __qm_cfrelease(nm)
  out != 0 ? out : wvalue_bits("srgb")

# ---- CGCanvas Layout (allocated via raw_calloc(1, 512)) ----
#   [0]   u32 gen, [4] i32 space_index
#   [8]   u64 ctx (CGContextRef)
#   [16]  u64 space (CGColorSpaceRef)
#   [24]  u64 color_space (CGColorSpaceRef)
#   [32]  u64 data (mmap base)
#   [40]  u64 data_bytes
#   [48]  u64 stride
#   [56]  u64 pw
#   [64]  u64 ph
#   [72]  i32 bpc, [76] i32 is_float
#   [80]  i32 manage, [84] i32 save_depth
#   [88]  f64 scale, [96] f64 uw, [104] f64 uh
#   [112..159] base CGAffineTransform (6 x f64 = 48B)
#   [160] u64 path (CGMutablePathRef)
#   [168] u64 font (CTFontRef)
#   [176] f64 font_size
#   [184] f64 spacing
#   [192] f64 line_width
#   [200] f64 alpha
#   [208] u64 alpha_stack (256 * 16B: alpha, line_width)
#   [216..223] PDF flags
#   [224] u64 bounded CTLine table, [232] u64 drawing thread
#   [240] u64 line requests, [248] u64 font registration generation

fn __cg_canvas_get(hv, fn_wv) (i64, i64) i64
  __cg_require_macos()
  if !__wv_is_int?(hv)
    w_raise(w_str_concat(wvalue_bits("Canvas."), w_str_concat(fn_wv, wvalue_bits(": not a canvas handle"))))
  h = __wv_as_int(hv)
  slot = (h & 0xFFFF) - 1
  gen = (h >> 16) & 0xFFFF_FFFF
  if slot < 0 || slot >= 4096
    w_raise(w_str_concat(wvalue_bits("Canvas."), w_str_concat(fn_wv, wvalue_bits(": not a canvas handle"))))
  st = __qm_init()
  arr = raw_load_u64(st, 184) ## i64
  c = __qm_atomic_load_i64(arr + slot * 8)
  if c == 0 || (raw_load_u32(c, 0) ## i64) != gen
    w_raise(w_str_concat(wvalue_bits("Canvas."), w_str_concat(fn_wv, wvalue_bits(": the canvas is closed"))))
  c

fn __cg_canvas_peek(h_raw) (i64) i64
  if __qm_is_macos() == 0
    return 0
  slot = (h_raw & 0xFFFF) - 1
  gen = (h_raw >> 16) & 0xFFFF_FFFF
  if slot < 0 || slot >= 4096
    return 0
  st = __qm_init()
  arr = raw_load_u64(st, 184) ## i64
  c = __qm_atomic_load_i64(arr + slot * 8)
  if c == 0 || (raw_load_u32(c, 0) ## i64) != gen
    return 0
  c

fn w_cg_canvas_buffer(handle_raw, out_ptr) (i64, i64) i64
  Tungsten.export!("w_cg_canvas_buffer", "i32(i64,ptr)")
  if out_ptr == 0
    return 0
  c = __cg_canvas_peek(handle_raw)
  if c == 0
    return 0
  if raw_load_u32(c, 216) != 0
    return 0
  raw_store_u64(out_ptr, 0, raw_load_u64(c, 32))
  raw_store_u64(out_ptr, 8, raw_load_u64(c, 56))
  raw_store_u64(out_ptr, 16, raw_load_u64(c, 64))
  raw_store_u64(out_ptr, 24, raw_load_u64(c, 48))
  raw_store_u32(out_ptr, 32, raw_load_u32(c, 72))
  raw_store_u32(out_ptr, 36, raw_load_u32(c, 76))
  raw_store_u32(out_ptr, 40, 1)
  raw_store_u32(out_ptr, 44, 0)
  raw_store_u64(out_ptr, 48, __qm_cstr(__cg_space_name_wv(raw_load_i32(c, 4) ## i64)) ## u64)
  raw_store_u64(out_ptr, 56, raw_load_u64(c, 8))
  raw_store_u64(out_ptr, 64, raw_load_u64(c, 16))
  1

# ---- CSS / Hex / Color / Array Colour Parser ----

fn __cg_hex_digit(ch) (i64) i64
  if ch >= 48 && ch <= 57
    return ch - 48
  if ch >= 97 && ch <= 102
    return ch - 87
  if ch >= 65 && ch <= 70
    return ch - 55
  -1

fn __cg_named_rgb(cstr) (i64) i64
  # Standard CSS Color 4 named colours (returns 0xRRGGBB or -1)
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("black")) != 0
    return 0x000000
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("white")) != 0
    return 0xFFFFFF
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("red")) != 0
    return 0xFF0000
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("lime")) != 0
    return 0x00FF00
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("green")) != 0
    return 0x008000
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("blue")) != 0
    return 0x0000FF
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("yellow")) != 0
    return 0xFFFF00
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("cyan")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("aqua")) != 0
    return 0x00FFFF
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("magenta")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("fuchsia")) != 0
    return 0xFF00FF
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("steelblue")) != 0
    return 0x4682B4
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("orange")) != 0
    return 0xFFA500
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("orangered")) != 0
    return 0xFF4500
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("purple")) != 0
    return 0x800080
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("gray")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("grey")) != 0
    return 0x808080
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("silver")) != 0
    return 0xC0C0C0
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("maroon")) != 0
    return 0x800000
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("olive")) != 0
    return 0x808000
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("navy")) != 0
    return 0x000080
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("teal")) != 0
    return 0x008080
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("coral")) != 0
    return 0xFF7F50
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("crimson")) != 0
    return 0xDC143C
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("gold")) != 0
    return 0xFFD700
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("pink")) != 0
    return 0xFFC0CB
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("hotpink")) != 0
    return 0xFF69B4
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("brown")) != 0
    return 0xA52A2A
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("violet")) != 0
    return 0xEE82EE
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("indigo")) != 0
    return 0x4B0082
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("turquoise")) != 0
    return 0x40E0D0
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("salmon")) != 0
    return 0xFA8072
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("tomato")) != 0
    return 0xFF6347
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("skyblue")) != 0
    return 0x87CEEB
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("dodgerblue")) != 0
    return 0x1E90FF
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("royalblue")) != 0
    return 0x4169E1
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("slategray")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("slategrey")) != 0
    return 0x708090
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("darkgray")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("darkgrey")) != 0
    return 0xA9A9A9
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("lightgray")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("lightgrey")) != 0
    return 0xD3D3D3
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("dimgray")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("dimgrey")) != 0
    return 0x696969
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("rebeccapurple")) != 0
    return 0x663399
  -1

fn __cg_parse_cstr_num(s, idx_box, is_pct_box) (i64, i64, i64) f64
  i = raw_load_i64(idx_box, 0)
  while raw_load_u8(s, i) == 32 || raw_load_u8(s, i) == 44 || raw_load_u8(s, i) == 47
    i += 1
  start = i
  ch = raw_load_u8(s, i) ## i64
  if ch == 43 || ch == 45
    i += 1
  digits = 0
  while raw_load_u8(s, i) >= 48 && raw_load_u8(s, i) <= 57
    i += 1
    digits += 1
  if raw_load_u8(s, i) == 46
    i += 1
    while raw_load_u8(s, i) >= 48 && raw_load_u8(s, i) <= 57
      i += 1
      digits += 1
  if digits == 0
    raw_store_u64(idx_box, 0, -1 ## u64)
    return ~0.0
  # Parse via strtod
  end_p = stack_alloc(8)
  fp_strtod = __rt_dlsym_default(__qm_cstr(wvalue_bits("strtod")))
  val = raw_bits_to_f64(ffi_call_2i_ret_f64_bits(fp_strtod, s + start, end_p) ## u64)
  ep = (raw_load_u64(end_p, 0) ## i64) - s
  if ep > i
    i = ep
  pct = 0
  if raw_load_u8(s, i) == 37
    pct = 1
    i += 1
  raw_store_u64(is_pct_box, 0, pct ## u64)
  raw_store_u64(idx_box, 0, i ## u64)
  val

fn __cg_parse_rgb_fn(s, out4d) (i64, i64) i64
  lp = 0
  while raw_load_u8(s, lp) != 0 && raw_load_u8(s, lp) != 40
    lp += 1
  if raw_load_u8(s, lp) != 40
    return 0
  idx_box = stack_alloc(8)
  pct_box = stack_alloc(8)
  raw_store_u64(idx_box, 0, (lp + 1) ## u64)
  k = 0
  while k < 3
    v = __cg_parse_cstr_num(s, idx_box, pct_box)
    if raw_load_i64(idx_box, 0) < 0
      return 0
    if raw_load_u64(pct_box, 0) != 0
      v = v / ~100.0
    else
      v = v / ~255.0
    if v < ~0.0
      v = ~0.0
    if v > ~1.0
      v = ~1.0
    raw_store_f64(out4d, k * 8, v)
    k += 1
  i = raw_load_i64(idx_box, 0)
  while raw_load_u8(s, i) == 32
    i += 1
  a = ~1.0
  if raw_load_u8(s, i) != 41 && raw_load_u8(s, i) != 0
    a = __cg_parse_cstr_num(s, idx_box, pct_box)
    if raw_load_i64(idx_box, 0) < 0
      return 0
    if raw_load_u64(pct_box, 0) != 0
      a = a / ~100.0
  if a < ~0.0
    a = ~0.0
  if a > ~1.0
    a = ~1.0
  raw_store_f64(out4d, 24, a)
  1

# Returns 1 with RGBA (4 x f64) in `out4d`, 0 for nil/false/"none"/"transparent"; raises on invalid colour.
fn __cg_color(wv, out4d, what_wv) (i64, i64, i64) i64
  if wv == 0 || wv == 1
    return 0
  # Packed Color WValue: (wv & 0xFFFF_E000_0000_0000) == 0xFFFE_0000_0000_0000
  if ((wv ## u64) & 0xFFFF_E000_0000_0000) == 0xFFFE_0000_0000_0000
    mode = (wv >> 44) & 1
    if mode == 0
      raw_store_f64(out4d, 0, (((wv >> 36) & 255) ## f64) / ~255.0)
      raw_store_f64(out4d, 8, (((wv >> 28) & 255) ## f64) / ~255.0)
      raw_store_f64(out4d, 16, (((wv >> 20) & 255) ## f64) / ~255.0)
      raw_store_f64(out4d, 24, (((wv >> 12) & 255) ## f64) / ~255.0)
    else
      raw_store_f64(out4d, 0, (((wv >> 34) & 1023) ## f64) / ~1023.0)
      raw_store_f64(out4d, 8, (((wv >> 24) & 1023) ## f64) / ~1023.0)
      raw_store_f64(out4d, 16, (((wv >> 14) & 1023) ## f64) / ~1023.0)
      raw_store_f64(out4d, 24, (((wv >> 4) & 1023) ## f64) / ~1023.0)
    return 1
  if __wv_is_int?(wv)
    x = __wv_as_int(wv)
    if x < 0 || x > 0xFFFFFF
      w_raise(w_str_concat(wvalue_bits("Canvas: "), w_str_concat(what_wv, wvalue_bits(" integer colour must be 0xRRGGBB"))))
    raw_store_f64(out4d, 0, (((x >> 16) & 255) ## f64) / ~255.0)
    raw_store_f64(out4d, 8, (((x >> 8) & 255) ## f64) / ~255.0)
    raw_store_f64(out4d, 16, ((x & 255) ## f64) / ~255.0)
    raw_store_f64(out4d, 24, ~1.0)
    return 1
  if __wv_is_array?(wv)
    am = WArrayMetaView.at(__wv_arr_ptr(wv))
    n = am$size ## i64
    if n != 3 && n != 4
      w_raise(w_str_concat(wvalue_bits("Canvas: "), w_str_concat(what_wv, wvalue_bits(" colour array must be \[r, g, b] or \[r, g, b, a]"))))
    raw_store_f64(out4d, 0, __qm_num(w_array_get_i64(wv, 0), wvalue_bits("r")))
    raw_store_f64(out4d, 8, __qm_num(w_array_get_i64(wv, 1), wvalue_bits("g")))
    raw_store_f64(out4d, 16, __qm_num(w_array_get_i64(wv, 2), wvalue_bits("b")))
    raw_store_f64(out4d, 24, n == 4 ? __qm_num(w_array_get_i64(wv, 3), wvalue_bits("a")) : ~1.0)
    return 1
  buf = stack_alloc(512)
  len = __qm_str_copy(wv, buf, 512)
  if len < 0
    w_raise(w_str_concat(wvalue_bits("Canvas: "), w_str_concat(what_wv, wvalue_bits(" must be a colour"))))
  s = buf
  while len > 0 && raw_load_u8(s, 0) == 32
    s += 1
    len -= 1
  while len > 0 && raw_load_u8(s, len - 1) == 32
    len -= 1
    raw_store_u8(s, len, 0)
  if len == 0 || __qm_cstr_eq_wv_ci(s, wvalue_bits("none")) != 0 || __qm_cstr_eq_wv_ci(s, wvalue_bits("transparent")) != 0
    return 0
  if raw_load_u8(s, 0) == 35
    nd = len - 1
    if nd != 3 && nd != 4 && nd != 6 && nd != 8
      w_raise(w_str_concat(wvalue_bits("Canvas: bad "), w_str_concat(what_wv, w_str_concat(wvalue_bits(" colour \""), w_str_concat(w_string(s), wvalue_bits("\""))))))
    d = stack_alloc(64)
    i = 0
    while i < nd
      dv = __cg_hex_digit(raw_load_u8(s, 1 + i) ## i64)
      if dv < 0
        w_raise(w_str_concat(wvalue_bits("Canvas: bad "), w_str_concat(what_wv, wvalue_bits(" colour"))))
      raw_store_u64(d, i * 8, dv ## u64)
      i += 1
    if nd <= 4
      raw_store_f64(out4d, 0, ((raw_load_i64(d, 0) * 17) ## f64) / ~255.0)
      raw_store_f64(out4d, 8, ((raw_load_i64(d, 8) * 17) ## f64) / ~255.0)
      raw_store_f64(out4d, 16, ((raw_load_i64(d, 16) * 17) ## f64) / ~255.0)
      raw_store_f64(out4d, 24, nd == 4 ? (((raw_load_i64(d, 24) * 17) ## f64) / ~255.0) : ~1.0)
    else
      raw_store_f64(out4d, 0, ((raw_load_i64(d, 0) * 16 + raw_load_i64(d, 8)) ## f64) / ~255.0)
      raw_store_f64(out4d, 8, ((raw_load_i64(d, 16) * 16 + raw_load_i64(d, 24)) ## f64) / ~255.0)
      raw_store_f64(out4d, 16, ((raw_load_i64(d, 32) * 16 + raw_load_i64(d, 40)) ## f64) / ~255.0)
      raw_store_f64(out4d, 24, nd == 8 ? (((raw_load_i64(d, 48) * 16 + raw_load_i64(d, 56)) ## f64) / ~255.0) : ~1.0)
    return 1
  if __qm_cstr_starts_ci(s, wvalue_bits("rgb")) != 0
    if __cg_parse_rgb_fn(s, out4d) != 0
      return 1
    w_raise(w_str_concat(wvalue_bits("Canvas: bad "), w_str_concat(what_wv, wvalue_bits(" colour"))))
  named = __cg_named_rgb(s)
  if named >= 0
    raw_store_f64(out4d, 0, (((named >> 16) & 255) ## f64) / ~255.0)
    raw_store_f64(out4d, 8, (((named >> 8) & 255) ## f64) / ~255.0)
    raw_store_f64(out4d, 16, ((named & 255) ## f64) / ~255.0)
    raw_store_f64(out4d, 24, ~1.0)
    return 1
  w_raise(w_str_concat(wvalue_bits("Canvas: bad "), w_str_concat(what_wv, w_str_concat(wvalue_bits(" colour \""), w_str_concat(w_string(s), wvalue_bits("\""))))))
  0

fn __cg_set_fill(c, rgba4d) (i64, i64) i64
  cg = __qm_cg()
  ctx = raw_load_u64(c, 8) ## i64
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetFillColorSpace")), ctx, raw_load_u64(c, 24) ## i64)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetFillColor")), ctx, rgba4d)
  0

fn __cg_set_stroke(c, rgba4d) (i64, i64) i64
  cg = __qm_cg()
  ctx = raw_load_u64(c, 8) ## i64
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetStrokeColorSpace")), ctx, raw_load_u64(c, 24) ## i64)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetStrokeColor")), ctx, rgba4d)
  0

fn __cg_apply_defaults(c) (i64) i64
  cg = __qm_cg()
  ctx = raw_load_u64(c, 8) ## i64
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetShouldAntialias")), ctx, 1)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetAllowsAntialiasing")), ctx, 1)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetInterpolationQuality")), ctx, 3)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetShouldSmoothFonts")), ctx, 0)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetAllowsFontSmoothing")), ctx, 0)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetShouldSubpixelPositionFonts")), ctx, 1)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetAllowsFontSubpixelPositioning")), ctx, 1)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetShouldSubpixelQuantizeFonts")), ctx, 0)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetAllowsFontSubpixelQuantization")), ctx, 0)
  __qm_cg_1d(__qm_sym(cg, wvalue_bits("CGContextSetLineWidth")), ctx, ~1.0)
  __qm_cg_1d(__qm_sym(cg, wvalue_bits("CGContextSetMiterLimit")), ctx, ~4.0)
  __qm_cg_1d(__qm_sym(cg, wvalue_bits("CGContextSetAlpha")), ctx, ~1.0)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetBlendMode")), ctx, 0)
  raw_store_f64(c, 192, ~1.0)
  raw_store_f64(c, 200, ~1.0)
  black = stack_alloc(32)
  raw_store_f64(black, 0, ~0.0)
  raw_store_f64(black, 8, ~0.0)
  raw_store_f64(black, 16, ~0.0)
  raw_store_f64(black, 24, ~1.0)
  __cg_set_fill(c, black)
  __cg_set_stroke(c, black)
  0

fn w_cg_canvas_new(wv, hv, scalev, spacev, depthv, managev) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_canvas_new")
  __cg_require_macos()
  uw = __qm_num(wv, wvalue_bits("width"))
  uh = __qm_num(hv, wvalue_bits("height"))
  scale = __qm_num_or(scalev, ~1.0, wvalue_bits("scale"))
  if !(uw > ~0.0) || !(uh > ~0.0)
    w_raise(wvalue_bits("Canvas.new: width and height must be positive"))
  if !(scale > ~0.0) || scale > ~64.0
    w_raise(wvalue_bits("Canvas.new: scale must be in (0, 64]"))
  pwd = (uw * scale + ~0.5) ## i64
  phd = (uh * scale + ~0.5) ## i64
  if pwd < 1
    pwd = 1
  if phd < 1
    phd = 1
  if pwd > 32768 || phd > 32768
    w_raise(wvalue_bits("Canvas.new: dimensions exceed 32768 pixels"))
  sname = stack_alloc(64)
  si = 0
  if spacev != 0
    if __qm_str_copy(spacev, sname, 64) < 0
      w_raise(wvalue_bits("Canvas.new: space must be a String or Symbol"))
    si = __cg_space_index(sname)
    if si < 0
      w_raise(w_str_concat(wvalue_bits("Canvas.new: unknown colour space \""), w_str_concat(w_string(sname), wvalue_bits("\" (known: srgb, rec709, display_p3, linear_srgb, extended_srgb, extended_linear_srgb, linear_display_p3, extended_display_p3, rec2020, linear_rec2020, dci_p3, adobe_rgb, acescg)"))))
  bpc = 8
  is_float = 0
  if depthv != 0
    dn = stack_alloc(32)
    if __qm_str_copy(depthv, dn, 32) >= 0
      if __qm_cstr_eq_wv_ci(dn, wvalue_bits("half")) != 0 || __qm_cstr_eq_wv_ci(dn, wvalue_bits("f16")) != 0
        bpc = 16
        is_float = 1
      elsif __qm_cstr_eq_wv_ci(dn, wvalue_bits("float")) != 0 || __qm_cstr_eq_wv_ci(dn, wvalue_bits("f32")) != 0
        bpc = 32
        is_float = 1
      elsif __qm_cstr_eq_wv_ci(dn, wvalue_bits("8")) != 0
        bpc = 8
      elsif __qm_cstr_eq_wv_ci(dn, wvalue_bits("16")) != 0
        bpc = 16
      else
        w_raise(wvalue_bits("Canvas.new: depth must be 8, 16, \"half\" or \"float\""))
    else
      d = __qm_num(depthv, wvalue_bits("depth"))
      if d == ~8.0
        bpc = 8
      elsif d == ~16.0
        bpc = 16
      elsif d == ~32.0
        bpc = 32
        is_float = 1
      else
        w_raise(wvalue_bits("Canvas.new: depth must be 8, 16, \"half\" or \"float\""))
  bpp = 4 * bpc / 8
  stride = (pwd * bpp + 63) & -64
  bytes = stride * phd
  map_bytes = (bytes + 16383) & -16384
  # CGBitmapInfo: kCGImageAlphaPremultipliedLast = 1; ByteOrder32Big = 16384; ByteOrder16Little = 4096; ByteOrder32Little = 8192; FloatComponents = 256
  info = 1
  if bpc == 8
    info = info | 16384
  elsif bpc == 16
    info = info | 4096 | (is_float != 0 ? 256 : 0)
  else
    info = info | 8192 | 256
  cs = __cg_create_colorspace(si)
  if cs == 0
    w_raise(wvalue_bits("Canvas.new: colour space unavailable"))
  data = mmap(0, map_bytes, 3, 0x1002, -1, 0) ## i64
  if data == -1 || data == 0
    __qm_cfrelease(cs)
    w_raise(wvalue_bits("Canvas.new: mmap failed"))
  cg = __qm_cg()
  ctx = ffi_call_7(__qm_sym(cg, wvalue_bits("CGBitmapContextCreate")), data, pwd, phd, bpc, stride, cs, info)
  if ctx == 0
    munmap(data, map_bytes)
    __qm_cfrelease(cs)
    w_raise(wvalue_bits("Canvas.new: CGBitmapContextCreate rejected format"))
  manage = __qm_truthy(managev)
  col_cs = manage != 0 ? __qm_cfretain(__cg_srgb_cs()) : __qm_cfretain(cs)
  c = raw_calloc(1, 512)
  raw_store_u32(c, 4, si ## u32)
  raw_store_u64(c, 8, ctx ## u64)
  raw_store_u64(c, 16, cs ## u64)
  raw_store_u64(c, 24, col_cs ## u64)
  raw_store_u64(c, 32, data ## u64)
  raw_store_u64(c, 40, map_bytes ## u64)
  raw_store_u64(c, 48, stride ## u64)
  raw_store_u64(c, 56, pwd ## u64)
  raw_store_u64(c, 64, phd ## u64)
  raw_store_u32(c, 72, bpc ## u32)
  raw_store_u32(c, 76, is_float ## u32)
  raw_store_u32(c, 80, manage ## u32)
  raw_store_f64(c, 88, scale)
  raw_store_f64(c, 96, uw)
  raw_store_f64(c, 104, uh)
  raw_store_u64(c, 208, raw_calloc(256, 16) ## u64)
  # Set top-left y-down base CTM: translate(0, phd), scale(scale, -scale), then record CTM as base
  __qm_cg_2d(__qm_sym(cg, wvalue_bits("CGContextTranslateCTM")), ctx, ~0.0, phd ## f64)
  __qm_cg_2d(__qm_sym(cg, wvalue_bits("CGContextScaleCTM")), ctx, scale, ~0.0 - scale)
  __qm_cg_get_ctm(__qm_sym(cg, wvalue_bits("CGContextGetCTM")), ctx, c + 112)
  ffi_call_1(__qm_sym(cg, wvalue_bits("CGContextSaveGState")), ctx)
  __cg_apply_defaults(c)
  raw_store_u64(c, 160, ffi_call_0(__qm_sym(cg, wvalue_bits("CGPathCreateMutable"))) ## u64)
  # Default font: Helvetica 16pt
  ct = __qm_ct()
  fnm = __qm_cfstr_wv(wvalue_bits("Helvetica"))
  raw_store_u64(c, 168, __qm_ct_font(__qm_sym(ct, wvalue_bits("CTFontCreateWithName")), fnm, ~16.0, 0) ## u64)
  __qm_cfrelease(fnm)
  raw_store_f64(c, 176, ~16.0)
  raw_store_f64(c, 184, ~0.0)
  # Register handle
  st = __qm_init()
  mtx = raw_load_u64(st, 176) ## i64
  pthread_mutex_lock(mtx)
  arr = raw_load_u64(st, 184) ## i64
  gens = raw_load_u64(st, 192) ## i64
  slot = -1
  i = 0
  while i < 4096
    if raw_load_u64(arr, i * 8) == 0
      slot = i
      break
    i += 1
  if slot < 0
    pthread_mutex_unlock(mtx)
    w_raise(wvalue_bits("Canvas.new: too many open canvases (4096)"))
  gen = (raw_load_u32(gens, slot * 4) + 1) & 0x7FFF_FFFF
  if gen == 0
    gen = 1
  raw_store_u32(gens, slot * 4, gen)
  raw_store_u32(c, 0, gen)
  __qm_atomic_store_i64(arr + slot * 8, c)
  raw_store_u64(st, 200, raw_load_u64(st, 200) + 1)
  raw_store_u64(st, 208, raw_load_u64(st, 208) + (map_bytes ## u64))
  pthread_mutex_unlock(mtx)
  __wv_box_int(((gen ## i64) << 16) | (slot + 1))

fn w_cg_canvas_close(hv) (i64) i64
  Tungsten.export!("w_cg_canvas_close")
  __cg_require_macos()
  if !__wv_is_int?(hv)
    return 0
  h = __wv_as_int(hv)
  slot = (h & 0xFFFF) - 1
  gen = (h >> 16) & 0xFFFF_FFFF
  if slot < 0 || slot >= 4096
    return 0
  st = __qm_init()
  mtx = raw_load_u64(st, 176) ## i64
  pthread_mutex_lock(mtx)
  arr = raw_load_u64(st, 184) ## i64
  c = raw_load_u64(arr, slot * 8) ## i64
  if c == 0 || (raw_load_u32(c, 0) ## i64) != gen
    pthread_mutex_unlock(mtx)
    return 0
  __qm_atomic_store_i64(arr + slot * 8, 0)
  raw_store_u64(st, 200, raw_load_u64(st, 200) - 1)
  raw_store_u64(st, 208, raw_load_u64(st, 208) - raw_load_u64(c, 40))
  pthread_mutex_unlock(mtx)
  # a PDF canvas: end the open page and finish the file before the context goes
  if raw_load_u32(c, 216) != 0
    if raw_load_u32(c, 220) != 0
      __cg_pdf_end(c)
    ffi_call_1(__qm_sym(__qm_cg(), wvalue_bits("CGPDFContextClose")), raw_load_u64(c, 8) ## i64)
  __qm_cfrelease(raw_load_u64(c, 168) ## i64)
  __qm_cfrelease(raw_load_u64(c, 160) ## i64)
  __qm_cfrelease(raw_load_u64(c, 8) ## i64)
  __qm_cfrelease(raw_load_u64(c, 16) ## i64)
  __qm_cfrelease(raw_load_u64(c, 24) ## i64)
  if raw_load_u64(c, 32) != 0
    munmap(raw_load_u64(c, 32) ## i64, raw_load_u64(c, 40) ## i64)
  __cg_drop_lines(c)
  raw_free(raw_load_u64(c, 208) ## i64)
  raw_free(c)
  0

fn w_cg_canvas_info(hv, keyv) (i64, i64) i64
  Tungsten.export!("w_cg_canvas_info")
  c = __cg_canvas_get(hv, wvalue_bits("info"))
  kb = stack_alloc(32)
  __qm_str_copy(keyv, kb, 32)
  if __qm_cstr_eq_wv_ci(kb, wvalue_bits("space")) != 0
    return __cg_space_name_wv(raw_load_i32(c, 4) ## i64)
  if __qm_cstr_eq_wv_ci(kb, wvalue_bits("pixel_width")) != 0
    return __wv_box_int(raw_load_u64(c, 56) ## i64)
  if __qm_cstr_eq_wv_ci(kb, wvalue_bits("pixel_height")) != 0
    return __wv_box_int(raw_load_u64(c, 64) ## i64)
  if __qm_cstr_eq_wv_ci(kb, wvalue_bits("stride")) != 0
    return __wv_box_int(raw_load_u64(c, 48) ## i64)
  if __qm_cstr_eq_wv_ci(kb, wvalue_bits("depth")) != 0
    bpc = raw_load_i32(c, 72) ## i64
    fl = raw_load_i32(c, 76) ## i64
    if fl != 0
      return bpc == 16 ? wvalue_bits("half") : wvalue_bits("float")
    return bpc == 16 ? wvalue_bits("16") : wvalue_bits("8")
  if __qm_cstr_eq_wv_ci(kb, wvalue_bits("pdf")) != 0
    return __wv_box_int(raw_load_u32(c, 216) ## i64)
  0

# ---- PDF canvases (2026-11-30) ----
# Canvas.new(w, h, pdf: path) draws into a vector PDF (CGPDFContextCreateWithURL) instead of a bitmap. It is the same handle
# block as a bitmap canvas, with the PDF context at 8 and no pixels (32/40/48 = 0), so every drawing call works unchanged and
# text stays text (CoreText embeds the fonts). 216 = 1 marks a PDF canvas, 220 = 1 while a page is open. CGPDFContextBeginPage
# resets the graphics state, so begin_page sets the y-down, top-left base CTM (as Canvas.new does) for each page. The pixel
# calls (data_ptr, pixel, bytes, to_raster, clear without a colour, write/encode) raise on a PDF canvas.
fn __cg_need_bitmap(c, fn_wv) (i64, i64) i64
  if raw_load_u32(c, 216) != 0
    w_raise(w_str_concat(wvalue_bits("Canvas."), w_str_concat(fn_wv, wvalue_bits(": a PDF canvas has no pixels"))))
  0

fn __cg_pdf_meta(cf, d, key_wv, val_wv) (i64, i64, i64, i64) i64
  if val_wv == 0
    return 0
  buf = stack_alloc(1024)
  if __qm_str_copy(val_wv, buf, 1024) <= 0
    return 0
  kp = __qm_sym(__qm_cg(), key_wv)
  if kp == 0
    return 0
  v = __qm_cfstr_cstr(buf)
  ffi_call_3(__qm_sym(cf, wvalue_bits("CFDictionarySetValue")), d, raw_load_u64(kp, 0) ## i64, v)
  __qm_cfrelease(v)
  0

fn __cg_register_canvas(c, bytes, fn_wv) (i64, i64, i64) i64
  st = __qm_init()
  mtx = raw_load_u64(st, 176) ## i64
  pthread_mutex_lock(mtx)
  arr = raw_load_u64(st, 184) ## i64
  gens = raw_load_u64(st, 192) ## i64
  slot = -1
  i = 0 ## i64
  while i < 4096
    if raw_load_u64(arr, i * 8) == 0
      slot = i
      break
    i += 1
  if slot < 0
    pthread_mutex_unlock(mtx)
    w_raise(w_str_concat(fn_wv, wvalue_bits(": too many open canvases (4096)")))
  gen = (raw_load_u32(gens, slot * 4) + 1) & 0x7FFF_FFFF
  if gen == 0
    gen = 1
  raw_store_u32(gens, slot * 4, gen)
  raw_store_u32(c, 0, gen)
  __qm_atomic_store_i64(arr + slot * 8, c)
  raw_store_u64(st, 200, raw_load_u64(st, 200) + 1)
  raw_store_u64(st, 208, raw_load_u64(st, 208) + (bytes ## u64))
  pthread_mutex_unlock(mtx)
  __wv_box_int(((gen ## i64) << 16) | (slot + 1))

fn w_cg_pdf_new(pathv, wv, hv, titlev, authorv, creatorv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_pdf_new")
  __cg_require_macos()
  uw = __qm_num(wv, wvalue_bits("width"))
  uh = __qm_num(hv, wvalue_bits("height"))
  if !(uw > ~0.0) || !(uh > ~0.0)
    w_raise(wvalue_bits("Canvas.new (pdf:): width and height must be positive"))
  pb = stack_alloc(4096)
  if __qm_str_copy(pathv, pb, 4096) <= 0
    w_raise(wvalue_bits("Canvas.new (pdf:): the path must be a non-empty String"))
  cf = __qm_cf()
  cg = __qm_cg()
  url = ffi_call_4(__qm_sym(cf, wvalue_bits("CFURLCreateFromFileSystemRepresentation")), 0, pb, strlen(pb), 0)
  if url == 0
    w_raise(w_str_concat(wvalue_bits("Canvas.new (pdf:): bad path "), w_string(pb)))
  box = stack_alloc(32)
  raw_store_f64(box, 0, ~0.0)
  raw_store_f64(box, 8, ~0.0)
  raw_store_f64(box, 16, uw)
  raw_store_f64(box, 24, uh)
  aux = ffi_call_4(__qm_sym(cf, wvalue_bits("CFDictionaryCreateMutable")), 0, 0, __qm_sym(cf, wvalue_bits("kCFTypeDictionaryKeyCallBacks")), __qm_sym(cf, wvalue_bits("kCFTypeDictionaryValueCallBacks")))
  __cg_pdf_meta(cf, aux, wvalue_bits("kCGPDFContextTitle"), titlev)
  __cg_pdf_meta(cf, aux, wvalue_bits("kCGPDFContextAuthor"), authorv)
  __cg_pdf_meta(cf, aux, wvalue_bits("kCGPDFContextCreator"), creatorv)
  ctx = ffi_call_3(__qm_sym(cg, wvalue_bits("CGPDFContextCreateWithURL")), url, box, aux)
  __qm_cfrelease(aux)
  __qm_cfrelease(url)
  if ctx == 0
    w_raise(w_str_concat(wvalue_bits("Canvas.new (pdf:): cannot create "), w_string(pb)))
  cs = __cg_create_colorspace(0)
  c = raw_calloc(1, 512)
  raw_store_u32(c, 4, 0)
  raw_store_u64(c, 8, ctx ## u64)
  raw_store_u64(c, 16, cs ## u64)
  raw_store_u64(c, 24, __qm_cfretain(cs) ## u64)
  raw_store_u64(c, 56, ((uw + ~0.5) ## i64) ## u64)
  raw_store_u64(c, 64, ((uh + ~0.5) ## i64) ## u64)
  raw_store_u32(c, 72, 8)
  raw_store_f64(c, 88, ~1.0)
  raw_store_f64(c, 96, uw)
  raw_store_f64(c, 104, uh)
  raw_store_u64(c, 208, raw_calloc(256, 16) ## u64)
  raw_store_u32(c, 216, 1)
  raw_store_u64(c, 160, ffi_call_0(__qm_sym(cg, wvalue_bits("CGPathCreateMutable"))) ## u64)
  ct = __qm_ct()
  fnm = __qm_cfstr_wv(wvalue_bits("Helvetica"))
  raw_store_u64(c, 168, __qm_ct_font(__qm_sym(ct, wvalue_bits("CTFontCreateWithName")), fnm, ~16.0, 0) ## u64)
  __qm_cfrelease(fnm)
  raw_store_f64(c, 176, ~16.0)
  raw_store_f64(c, 184, ~0.0)
  __cg_register_canvas(c, 0, wvalue_bits("Canvas.new (pdf:)"))

fn __cg_pdf_end(c) (i64) i64
  cg = __qm_cg()
  ctx = raw_load_u64(c, 8) ## i64
  fp_rest = __qm_sym(cg, wvalue_bits("CGContextRestoreGState"))
  d = raw_load_i32(c, 84) ## i64
  while d > 0
    ffi_call_1(fp_rest, ctx)
    d -= 1
  raw_store_u32(c, 84, 0)
  ffi_call_1(fp_rest, ctx)
  ffi_call_1(__qm_sym(cg, wvalue_bits("CGPDFContextEndPage")), ctx)
  raw_store_u32(c, 220, 0)
  0

fn w_cg_pdf_begin_page(hv) (i64) i64
  Tungsten.export!("w_cg_pdf_begin_page")
  c = __cg_canvas_get(hv, wvalue_bits("begin_page"))
  if raw_load_u32(c, 216) == 0
    w_raise(wvalue_bits("Canvas.begin_page: not a PDF canvas"))
  if raw_load_u32(c, 220) != 0
    __cg_pdf_end(c)
  cg = __qm_cg()
  ctx = raw_load_u64(c, 8) ## i64
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGPDFContextBeginPage")), ctx, 0)
  __qm_cg_2d(__qm_sym(cg, wvalue_bits("CGContextTranslateCTM")), ctx, ~0.0, raw_load_f64(c, 104))
  __qm_cg_2d(__qm_sym(cg, wvalue_bits("CGContextScaleCTM")), ctx, ~1.0, ~-1.0)
  __qm_cg_get_ctm(__qm_sym(cg, wvalue_bits("CGContextGetCTM")), ctx, c + 112)
  ffi_call_1(__qm_sym(cg, wvalue_bits("CGContextSaveGState")), ctx)
  raw_store_u32(c, 84, 0)
  __cg_apply_defaults(c)
  raw_store_u32(c, 220, 1)
  0

fn w_cg_pdf_end_page(hv) (i64) i64
  Tungsten.export!("w_cg_pdf_end_page")
  c = __cg_canvas_get(hv, wvalue_bits("end_page"))
  if raw_load_u32(c, 216) != 0 && raw_load_u32(c, 220) != 0
    __cg_pdf_end(c)
  0

fn w_cg_stats() () i64
  Tungsten.export!("w_cg_stats")
  __cg_require_macos()
  st = __qm_init()
  mtx = raw_load_u64(st, 176) ## i64
  pthread_mutex_lock(mtx)
  nc = raw_load_u64(st, 200) ## i64
  cb = raw_load_u64(st, 208) ## i64
  ni = raw_load_u64(st, 232) ## i64
  ib = raw_load_u64(st, 240) ## i64
  nf = raw_load_u64(st, 248) ## i64
  pthread_mutex_unlock(mtx)
  a = w_array_new_empty()
  a = w_array_push(a, w_int(nc))
  a = w_array_push(a, w_int(cb))
  a = w_array_push(a, w_int(ni))
  a = w_array_push(a, w_int(ib))
  w_array_push(a, w_int(nf))

# ---- Save / Restore / Reset / Transforms / State ----

fn w_cg_save(hv) (i64) i64
  Tungsten.export!("w_cg_save")
  c = __cg_canvas_get(hv, wvalue_bits("save"))
  d = raw_load_i32(c, 84) ## i64
  if d >= 255
    w_raise(wvalue_bits("Canvas.save: save stack overflow (256)"))
  stk = raw_load_u64(c, 208) ## i64
  raw_store_f64(stk, d * 16, raw_load_f64(c, 200))
  raw_store_f64(stk, d * 16 + 8, raw_load_f64(c, 192))
  raw_store_u32(c, 84, (d + 1) ## u32)
  ffi_call_1(__qm_sym(__qm_cg(), wvalue_bits("CGContextSaveGState")), raw_load_u64(c, 8) ## i64)
  0

fn w_cg_restore(hv) (i64) i64
  Tungsten.export!("w_cg_restore")
  c = __cg_canvas_get(hv, wvalue_bits("restore"))
  d = raw_load_i32(c, 84) ## i64
  if d <= 0
    return 0
  d -= 1
  raw_store_u32(c, 84, d ## u32)
  stk = raw_load_u64(c, 208) ## i64
  raw_store_f64(c, 200, raw_load_f64(stk, d * 16))
  raw_store_f64(c, 192, raw_load_f64(stk, d * 16 + 8))
  ffi_call_1(__qm_sym(__qm_cg(), wvalue_bits("CGContextRestoreGState")), raw_load_u64(c, 8) ## i64)
  0

fn w_cg_reset(hv) (i64) i64
  Tungsten.export!("w_cg_reset")
  c = __cg_canvas_get(hv, wvalue_bits("reset"))
  cg = __qm_cg()
  ctx = raw_load_u64(c, 8) ## i64
  d = raw_load_i32(c, 84) ## i64
  fp_rest = __qm_sym(cg, wvalue_bits("CGContextRestoreGState"))
  while d > 0
    ffi_call_1(fp_rest, ctx)
    d -= 1
  raw_store_u32(c, 84, 0)
  ffi_call_1(fp_rest, ctx)
  ffi_call_1(__qm_sym(cg, wvalue_bits("CGContextSaveGState")), ctx)
  __cg_apply_defaults(c)
  __qm_cfrelease(raw_load_u64(c, 160) ## i64)
  raw_store_u64(c, 160, ffi_call_0(__qm_sym(cg, wvalue_bits("CGPathCreateMutable"))) ## u64)
  0

fn w_cg_translate(hv, xv, yv) (i64, i64, i64) i64
  Tungsten.export!("w_cg_translate")
  c = __cg_canvas_get(hv, wvalue_bits("translate"))
  __qm_cg_2d(__qm_sym(__qm_cg(), wvalue_bits("CGContextTranslateCTM")), raw_load_u64(c, 8) ## i64, __qm_num(xv, wvalue_bits("x")), __qm_num(yv, wvalue_bits("y")))
  0

fn w_cg_scale(hv, sxv, syv) (i64, i64, i64) i64
  Tungsten.export!("w_cg_scale")
  c = __cg_canvas_get(hv, wvalue_bits("scale"))
  sx = __qm_num(sxv, wvalue_bits("sx"))
  sy = __qm_num_or(syv, sx, wvalue_bits("sy"))
  __qm_cg_2d(__qm_sym(__qm_cg(), wvalue_bits("CGContextScaleCTM")), raw_load_u64(c, 8) ## i64, sx, sy)
  0

fn w_cg_rotate(hv, av) (i64, i64) i64
  Tungsten.export!("w_cg_rotate")
  c = __cg_canvas_get(hv, wvalue_bits("rotate"))
  __qm_cg_1d(__qm_sym(__qm_cg(), wvalue_bits("CGContextRotateCTM")), raw_load_u64(c, 8) ## i64, __qm_num(av, wvalue_bits("angle")))
  0

fn w_cg_concat(hv, a, b, cc, d, e, f) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_concat")
  c = __cg_canvas_get(hv, wvalue_bits("transform"))
  __qm_cg_mat_pass(__qm_sym(__qm_cg(), wvalue_bits("CGContextConcatCTM")), raw_load_u64(c, 8) ## i64, __qm_num(a, wvalue_bits("a")), __qm_num(b, wvalue_bits("b")), __qm_num(cc, wvalue_bits("c")), __qm_num(d, wvalue_bits("d")), __qm_num(e, wvalue_bits("e")), __qm_num(f, wvalue_bits("f")))
  0

fn w_cg_ctm(hv) (i64) i64
  Tungsten.export!("w_cg_ctm")
  c = __cg_canvas_get(hv, wvalue_bits("ctm"))
  full = stack_alloc(48)
  __qm_cg_get_ctm(__qm_sym(__qm_cg(), wvalue_bits("CGContextGetCTM")), raw_load_u64(c, 8) ## i64, full)
  # Invert c->base (a0, 0, 0, d0, tx0, ty0) and multiply: user = full * inv(base)
  ba = raw_load_f64(c, 112)
  bd = raw_load_f64(c, 136)
  btx = raw_load_f64(c, 144)
  bty = raw_load_f64(c, 152)
  ia = ~1.0 / ba
  id_v = ~1.0 / bd
  itx = (~0.0 - btx) * ia
  ity = (~0.0 - bty) * id_v
  fa = raw_load_f64(full, 0)
  fb = raw_load_f64(full, 8)
  fc = raw_load_f64(full, 16)
  fd = raw_load_f64(full, 24)
  ftx = raw_load_f64(full, 32)
  fty = raw_load_f64(full, 40)
  arr = w_array_new_empty()
  arr = w_array_push(arr, w_float(fa * ia))
  arr = w_array_push(arr, w_float(fb * id_v))
  arr = w_array_push(arr, w_float(fc * ia))
  arr = w_array_push(arr, w_float(fd * id_v))
  arr = w_array_push(arr, w_float(ftx * ia + itx))
  w_array_push(arr, w_float(fty * id_v + ity))

fn w_cg_set_alpha(hv, av) (i64, i64) i64
  Tungsten.export!("w_cg_set_alpha")
  c = __cg_canvas_get(hv, wvalue_bits("alpha="))
  a = __qm_num(av, wvalue_bits("alpha"))
  if a < ~0.0
    a = ~0.0
  if a > ~1.0
    a = ~1.0
  raw_store_f64(c, 200, a)
  __qm_cg_1d(__qm_sym(__qm_cg(), wvalue_bits("CGContextSetAlpha")), raw_load_u64(c, 8) ## i64, a)
  0

fn __cg_blend_mode(nm) (i64) i64
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("normal")) != 0 || __qm_cstr_eq_wv_ci(nm, wvalue_bits("source_over")) != 0
    return 0
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("multiply")) != 0
    return 1
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("screen")) != 0
    return 2
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("overlay")) != 0
    return 3
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("darken")) != 0
    return 4
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("lighten")) != 0
    return 5
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("color_dodge")) != 0
    return 6
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("color_burn")) != 0
    return 7
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("soft_light")) != 0
    return 8
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("hard_light")) != 0
    return 9
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("difference")) != 0
    return 10
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("exclusion")) != 0
    return 11
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("hue")) != 0
    return 12
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("saturation")) != 0
    return 13
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("color")) != 0
    return 14
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("luminosity")) != 0
    return 15
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("clear")) != 0
    return 16
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("copy")) != 0
    return 17
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("source_in")) != 0
    return 18
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("source_out")) != 0
    return 19
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("source_atop")) != 0
    return 20
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("destination_over")) != 0
    return 21
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("destination_in")) != 0
    return 22
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("destination_out")) != 0
    return 23
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("destination_atop")) != 0
    return 24
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("xor")) != 0
    return 25
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("plus_darker")) != 0
    return 26
  if __qm_cstr_eq_wv_ci(nm, wvalue_bits("plus_lighter")) != 0 || __qm_cstr_eq_wv_ci(nm, wvalue_bits("add")) != 0
    return 27
  -1

fn w_cg_set_blend(hv, mv) (i64, i64) i64
  Tungsten.export!("w_cg_set_blend")
  c = __cg_canvas_get(hv, wvalue_bits("blend="))
  nm = stack_alloc(48)
  if mv == 0
    raw_memcpy(nm, __qm_cstr(wvalue_bits("normal")), 7)
  else
    if __qm_str_copy(mv, nm, 48) < 0
      w_raise(wvalue_bits("Canvas.blend=: blend mode must be a String or Symbol"))
    i = 0
    while raw_load_u8(nm, i) != 0
      if raw_load_u8(nm, i) == 45
        raw_store_u8(nm, i, 95)
      i += 1
  bm = __cg_blend_mode(nm)
  if bm < 0
    w_raise(w_str_concat(wvalue_bits("Canvas.blend=: unknown blend mode \""), w_str_concat(w_string(nm), wvalue_bits("\""))))
  ffi_call_2(__qm_sym(__qm_cg(), wvalue_bits("CGContextSetBlendMode")), raw_load_u64(c, 8) ## i64, bm)
  0

fn w_cg_set_shadow(hv, dxv, dyv, blurv, colorv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_set_shadow")
  c = __cg_canvas_get(hv, wvalue_bits("shadow"))
  cg = __qm_cg()
  ctx = raw_load_u64(c, 8) ## i64
  fp_sh = __qm_sym(cg, wvalue_bits("CGContextSetShadowWithColor"))
  rgba = stack_alloc(32)
  if __cg_color(colorv, rgba, wvalue_bits("shadow")) == 0 || raw_load_f64(rgba, 24) <= ~0.0
    __qm_cg_shadow(fp_sh, ctx, ~0.0, ~0.0, ~0.0, 0)
    return 0
  sc = raw_load_f64(c, 88)
  dx = __qm_num_or(dxv, ~0.0, wvalue_bits("dx")) * sc
  dy = (~0.0 - __qm_num_or(dyv, ~0.0, wvalue_bits("dy"))) * sc
  bl = __qm_num_or(blurv, ~0.0, wvalue_bits("blur")) * sc
  if bl < ~0.0
    bl = ~0.0
  col = ffi_call_2(__qm_sym(cg, wvalue_bits("CGColorCreate")), raw_load_u64(c, 24) ## i64, rgba)
  __qm_cg_shadow(fp_sh, ctx, dx, dy, bl, col)
  __qm_cfrelease(col)
  0

fn w_cg_set_quality(hv, qv) (i64, i64) i64
  Tungsten.export!("w_cg_set_quality")
  c = __cg_canvas_get(hv, wvalue_bits("quality="))
  q = 3
  if qv != 0
    qb = stack_alloc(32)
    if __qm_str_copy(qv, qb, 32) < 0
      w_raise(wvalue_bits("Canvas.quality=: use none, low, medium, high or default"))
    if __qm_cstr_eq_wv_ci(qb, wvalue_bits("none")) != 0 || __qm_cstr_eq_wv_ci(qb, wvalue_bits("nearest")) != 0
      q = 1
    elsif __qm_cstr_eq_wv_ci(qb, wvalue_bits("low")) != 0
      q = 2
    elsif __qm_cstr_eq_wv_ci(qb, wvalue_bits("medium")) != 0
      q = 4
    elsif __qm_cstr_eq_wv_ci(qb, wvalue_bits("high")) != 0
      q = 3
    elsif __qm_cstr_eq_wv_ci(qb, wvalue_bits("default")) != 0
      q = 0
    else
      w_raise(wvalue_bits("Canvas.quality=: use none, low, medium, high or default"))
  ffi_call_2(__qm_sym(__qm_cg(), wvalue_bits("CGContextSetInterpolationQuality")), raw_load_u64(c, 8) ## i64, q)
  0

fn w_cg_set_antialias(hv, onv) (i64, i64) i64
  Tungsten.export!("w_cg_set_antialias")
  c = __cg_canvas_get(hv, wvalue_bits("antialias="))
  ffi_call_2(__qm_sym(__qm_cg(), wvalue_bits("CGContextSetShouldAntialias")), raw_load_u64(c, 8) ## i64, __qm_truthy(onv))
  0

fn w_cg_layer_begin(hv, opv) (i64, i64) i64
  Tungsten.export!("w_cg_layer_begin")
  c = __cg_canvas_get(hv, wvalue_bits("begin_layer"))
  cg = __qm_cg()
  ctx = raw_load_u64(c, 8) ## i64
  w_cg_save(hv)
  if opv != 0
    op = __qm_num(opv, wvalue_bits("opacity"))
    if op < ~0.0
      op = ~0.0
    if op > ~1.0
      op = ~1.0
    __qm_cg_1d(__qm_sym(cg, wvalue_bits("CGContextSetAlpha")), ctx, raw_load_f64(c, 200) * op)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextBeginTransparencyLayer")), ctx, 0)
  0

fn w_cg_layer_end(hv) (i64) i64
  Tungsten.export!("w_cg_layer_end")
  c = __cg_canvas_get(hv, wvalue_bits("end_layer"))
  ffi_call_1(__qm_sym(__qm_cg(), wvalue_bits("CGContextEndTransparencyLayer")), raw_load_u64(c, 8) ## i64)
  w_cg_restore(hv)
  0

# ---- Paths (Geometry + Complete SVG Path Parser incl. Elliptical Arcs) ----

fn __cg_path_empty?(path) (i64) i64
  ffi_call_i32_1(__qm_sym(__qm_cg(), wvalue_bits("CGPathIsEmpty")), path) != 0 ? 1 : 0

fn __cg_ensure_pt(path, x, y) (i64, f64, f64) i64
  if __cg_path_empty?(path) != 0
    __qm_path_2d(__qm_sym(__qm_cg(), wvalue_bits("CGPathMoveToPoint")), path, 0, x, y)
  0

fn w_cg_path_begin(hv) (i64) i64
  Tungsten.export!("w_cg_path_begin")
  c = __cg_canvas_get(hv, wvalue_bits("begin_path"))
  cg = __qm_cg()
  __qm_cfrelease(raw_load_u64(c, 160) ## i64)
  raw_store_u64(c, 160, ffi_call_0(__qm_sym(cg, wvalue_bits("CGPathCreateMutable"))) ## u64)
  0

fn w_cg_move_to(hv, xv, yv) (i64, i64, i64) i64
  Tungsten.export!("w_cg_move_to")
  c = __cg_canvas_get(hv, wvalue_bits("move_to"))
  __qm_path_2d(__qm_sym(__qm_cg(), wvalue_bits("CGPathMoveToPoint")), raw_load_u64(c, 160) ## i64, 0, __qm_num(xv, wvalue_bits("x")), __qm_num(yv, wvalue_bits("y")))
  0

fn w_cg_line_to(hv, xv, yv) (i64, i64, i64) i64
  Tungsten.export!("w_cg_line_to")
  c = __cg_canvas_get(hv, wvalue_bits("line_to"))
  p = raw_load_u64(c, 160) ## i64
  x = __qm_num(xv, wvalue_bits("x"))
  y = __qm_num(yv, wvalue_bits("y"))
  __cg_ensure_pt(p, x, y)
  __qm_path_2d(__qm_sym(__qm_cg(), wvalue_bits("CGPathAddLineToPoint")), p, 0, x, y)
  0

fn w_cg_quad_to(hv, cxv, cyv, xv, yv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_quad_to")
  c = __cg_canvas_get(hv, wvalue_bits("quad_to"))
  p = raw_load_u64(c, 160) ## i64
  cx = __qm_num(cxv, wvalue_bits("cx"))
  cy = __qm_num(cyv, wvalue_bits("cy"))
  __cg_ensure_pt(p, cx, cy)
  __qm_path_4d(__qm_sym(__qm_cg(), wvalue_bits("CGPathAddQuadCurveToPoint")), p, 0, cx, cy, __qm_num(xv, wvalue_bits("x")), __qm_num(yv, wvalue_bits("y")))
  0

fn w_cg_curve_to(hv, c1x, c1y, c2x, c2y, xv, yv) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_curve_to")
  c = __cg_canvas_get(hv, wvalue_bits("curve_to"))
  p = raw_load_u64(c, 160) ## i64
  ax = __qm_num(c1x, wvalue_bits("c1x"))
  ay = __qm_num(c1y, wvalue_bits("c1y"))
  __cg_ensure_pt(p, ax, ay)
  __qm_path_6d(__qm_sym(__qm_cg(), wvalue_bits("CGPathAddCurveToPoint")), p, 0, ax, ay, __qm_num(c2x, wvalue_bits("c2x")), __qm_num(c2y, wvalue_bits("c2y")), __qm_num(xv, wvalue_bits("x")), __qm_num(yv, wvalue_bits("y")))
  0

fn w_cg_arc(hv, cxv, cyv, rv, a0v, a1v, ccwv) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_arc")
  c = __cg_canvas_get(hv, wvalue_bits("arc"))
  r = __qm_num(rv, wvalue_bits("radius"))
  if r < ~0.0
    w_raise(wvalue_bits("Canvas.arc: negative radius"))
  __qm_path_arc(__qm_sym(__qm_cg(), wvalue_bits("CGPathAddArc")), raw_load_u64(c, 160) ## i64, 0, __qm_num(cxv, wvalue_bits("cx")), __qm_num(cyv, wvalue_bits("cy")), r, __qm_num(a0v, wvalue_bits("start")), __qm_num(a1v, wvalue_bits("end")), __qm_truthy(ccwv))
  0

fn w_cg_arc_to(hv, x1v, y1v, x2v, y2v, rv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_arc_to")
  c = __cg_canvas_get(hv, wvalue_bits("arc_to"))
  p = raw_load_u64(c, 160) ## i64
  x1 = __qm_num(x1v, wvalue_bits("x1"))
  y1 = __qm_num(y1v, wvalue_bits("y1"))
  r = __qm_num(rv, wvalue_bits("radius"))
  if r < ~0.0
    w_raise(wvalue_bits("Canvas.arc_to: negative radius"))
  __cg_ensure_pt(p, x1, y1)
  __qm_path_arcto(__qm_sym(__qm_cg(), wvalue_bits("CGPathAddArcToPoint")), p, 0, x1, y1, __qm_num(x2v, wvalue_bits("x2")), __qm_num(y2v, wvalue_bits("y2")), r)
  0

fn w_cg_path_close(hv) (i64) i64
  Tungsten.export!("w_cg_path_close")
  c = __cg_canvas_get(hv, wvalue_bits("close_path"))
  p = raw_load_u64(c, 160) ## i64
  if __cg_path_empty?(p) == 0
    ffi_call_1(__qm_sym(__qm_cg(), wvalue_bits("CGPathCloseSubpath")), p)
  0

fn w_cg_add_rect(hv, xv, yv, wv, hgtv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_add_rect")
  c = __cg_canvas_get(hv, wvalue_bits("add_rect"))
  __qm_path_4d(__qm_sym(__qm_cg(), wvalue_bits("CGPathAddRect")), raw_load_u64(c, 160) ## i64, 0, __qm_num(xv, wvalue_bits("x")), __qm_num(yv, wvalue_bits("y")), __qm_num(wv, wvalue_bits("w")), __qm_num(hgtv, wvalue_bits("h")))
  0

fn w_cg_add_round_rect(hv, xv, yv, wv, hgtv, rxv, ryv) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_add_round_rect")
  c = __cg_canvas_get(hv, wvalue_bits("add_round_rect"))
  x = __qm_num(xv, wvalue_bits("x"))
  y = __qm_num(yv, wvalue_bits("y"))
  w = __qm_num(wv, wvalue_bits("w"))
  h = __qm_num(hgtv, wvalue_bits("h"))
  rx = __qm_num_or(rxv, -~1.0, wvalue_bits("rx"))
  ry = __qm_num_or(ryv, -~1.0, wvalue_bits("ry"))
  if rx < ~0.0 && ry < ~0.0
    rx = ~0.0
    ry = ~0.0
  elsif rx < ~0.0
    rx = ry
  elsif ry < ~0.0
    ry = rx
  if w < ~0.0
    x += w
    w = ~0.0 - w
  if h < ~0.0
    y += h
    h = ~0.0 - h
  if rx > w * ~0.5
    rx = w * ~0.5
  if ry > h * ~0.5
    ry = h * ~0.5
  p = raw_load_u64(c, 160) ## i64
  cg = __qm_cg()
  if rx <= ~0.0 || ry <= ~0.0 || w == ~0.0 || h == ~0.0
    __qm_path_4d(__qm_sym(cg, wvalue_bits("CGPathAddRect")), p, 0, x, y, w, h)
  else
    __qm_path_6d(__qm_sym(cg, wvalue_bits("CGPathAddRoundedRect")), p, 0, x, y, w, h, rx, ry)
  0

fn w_cg_add_ellipse(hv, cxv, cyv, rxv, ryv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_add_ellipse")
  c = __cg_canvas_get(hv, wvalue_bits("add_ellipse"))
  cx = __qm_num(cxv, wvalue_bits("cx"))
  cy = __qm_num(cyv, wvalue_bits("cy"))
  rx = __qm_num(rxv, wvalue_bits("rx"))
  ry = __qm_num_or(ryv, rx, wvalue_bits("ry"))
  if rx < ~0.0 || ry < ~0.0
    w_raise(wvalue_bits("Canvas.ellipse: negative radius"))
  __qm_path_4d(__qm_sym(__qm_cg(), wvalue_bits("CGPathAddEllipseInRect")), raw_load_u64(c, 160) ## i64, 0, cx - rx, cy - ry, ~2.0 * rx, ~2.0 * ry)
  0

# SVG elliptical arc endpoint -> cubic Bezier segments
fn __cg_svg_arc(path, x1, y1, rx_in, ry_in, phi_deg, fa, fs, x2, y2) (i64, f64, f64, f64, f64, f64, i64, i64, f64, f64) i64
  cg = __qm_cg()
  if x1 == x2 && y1 == y2
    return 0
  rx = rx_in < ~0.0 ? (~0.0 - rx_in) : rx_in
  ry = ry_in < ~0.0 ? (~0.0 - ry_in) : ry_in
  if rx == ~0.0 || ry == ~0.0
    __qm_path_2d(__qm_sym(cg, wvalue_bits("CGPathAddLineToPoint")), path, 0, x2, y2)
    return 0
  pi = ~3.14159265358979323846
  phi = phi_deg * pi / ~180.0
  cphi = __rt_cos_f64(phi)
  sphi = __rt_sin_f64(phi)
  dx2 = (x1 - x2) * ~0.5
  dy2 = (y1 - y2) * ~0.5
  x1p = cphi * dx2 + sphi * dy2
  y1p = (~0.0 - sphi) * dx2 + cphi * dy2
  lam = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
  if lam > ~1.0
    sl = lam.sqrt
    rx = rx * sl
    ry = ry * sl
  rx2 = rx * rx
  ry2 = ry * ry
  x1p2 = x1p * x1p
  y1p2 = y1p * y1p
  num = rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2
  if num < ~0.0
    num = ~0.0
  den = rx2 * y1p2 + ry2 * x1p2
  coef = den > ~0.0 ? (num / den).sqrt : ~0.0
  if (fa != 0) == (fs != 0)
    coef = ~0.0 - coef
  cxp = coef * rx * y1p / ry
  cyp = (~0.0 - coef) * ry * x1p / rx
  cx = cphi * cxp - sphi * cyp + (x1 + x2) * ~0.5
  cy = sphi * cxp + cphi * cyp + (y1 + y2) * ~0.5
  ux = (x1p - cxp) / rx
  uy = (y1p - cyp) / ry
  vx = (~0.0 - x1p - cxp) / rx
  vy = (~0.0 - y1p - cyp) / ry
  th1 = __rt_atan2_f64(uy, ux)
  dth = __rt_atan2_f64(ux * vy - uy * vx, ux * vx + uy * vy)
  if fs == 0 && dth > ~0.0
    dth -= ~2.0 * pi
  elsif fs != 0 && dth < ~0.0
    dth += ~2.0 * pi
  adth = dth < ~0.0 ? (~0.0 - dth) : dth
  segs = ((adth / (pi * ~0.5)) + ~0.999999999) ## i64
  if segs < 1
    segs = 1
  step = dth / (segs ## f64)
  t = __rt_tan_f64(step * ~0.5)
  alpha = __rt_sin_f64(step) * ((~4.0 + ~3.0 * t * t).sqrt - ~1.0) / ~3.0
  fp_curve = __qm_sym(cg, wvalue_bits("CGPathAddCurveToPoint"))
  k = 0
  a0 = th1
  while k < segs
    a1 = a0 + step
    ca0 = __rt_cos_f64(a0)
    sa0 = __rt_sin_f64(a0)
    ca1 = __rt_cos_f64(a1)
    sa1 = __rt_sin_f64(a1)
    p0x = cx + cphi * rx * ca0 - sphi * ry * sa0
    p0y = cy + sphi * rx * ca0 + cphi * ry * sa0
    d0x = (~0.0 - cphi * rx * sa0) - sphi * ry * ca0
    d0y = (~0.0 - sphi * rx * sa0) + cphi * ry * ca0
    p1x = cx + cphi * rx * ca1 - sphi * ry * sa1
    p1y = cy + sphi * rx * ca1 + cphi * ry * sa1
    d1x = (~0.0 - cphi * rx * sa1) - sphi * ry * ca1
    d1y = (~0.0 - sphi * rx * sa1) + cphi * ry * ca1
    __qm_path_6d(fp_curve, path, 0, p0x + alpha * d0x, p0y + alpha * d0y, p1x - alpha * d1x, p1y - alpha * d1y, p1x, p1y)
    a0 = a1
    k += 1
  0

fn __cg_svg_skip(s, n, pos_box) (i64, i64, i64) i64
  i = raw_load_i64(pos_box, 0)
  while i < n
    ch = raw_load_u8(s, i) ## i64
    if ch == 32 || ch == 9 || ch == 10 || ch == 13 || ch == 44
      i += 1
    else
      break
  raw_store_u64(pos_box, 0, i ## u64)
  i

fn __cg_svg_at_num(s, n, pos_box) (i64, i64, i64) i64
  i = __cg_svg_skip(s, n, pos_box)
  if i >= n
    return 0
  ch = raw_load_u8(s, i) ## i64
  ((ch >= 48 && ch <= 57) || ch == 43 || ch == 45 || ch == 46) ? 1 : 0

fn __cg_svg_read_nums(s, n, pos_box, count, out_f64, cmd_ch) (i64, i64, i64, i64, i64, i64) i64
  fp_strtod = __rt_dlsym_default(__qm_cstr(wvalue_bits("strtod")))
  end_p = stack_alloc(8)
  k = 0
  while k < count
    i = __cg_svg_skip(s, n, pos_box)
    if i >= n || __cg_svg_at_num(s, n, pos_box) == 0
      w_raise(w_str_concat(wvalue_bits("Canvas.path: SVG command expects "), w_str_concat(w_int_to_s_fast(count), wvalue_bits(" numbers"))))
    v = raw_bits_to_f64(ffi_call_2i_ret_f64_bits(fp_strtod, s + i, end_p) ## u64)
    ep = (raw_load_u64(end_p, 0) ## i64) - s
    if ep <= i
      w_raise(w_str_concat(wvalue_bits("Canvas.path: SVG command expects "), w_str_concat(w_int_to_s_fast(count), wvalue_bits(" numbers"))))
    raw_store_f64(out_f64, k * 8, v)
    raw_store_u64(pos_box, 0, ep ## u64)
    k += 1
  0

fn __cg_svg_read_flag(s, n, pos_box) (i64, i64, i64) i64
  i = __cg_svg_skip(s, n, pos_box)
  if i < n
    ch = raw_load_u8(s, i) ## i64
    if ch == 48 || ch == 49
      raw_store_u64(pos_box, 0, (i + 1) ## u64)
      return ch - 48
  w_raise(wvalue_bits("Canvas.path: SVG arc flag must be 0 or 1"))
  0

fn w_cg_add_svg(hv, dv) (i64, i64) i64
  Tungsten.export!("w_cg_add_svg")
  c = __cg_canvas_get(hv, wvalue_bits("add_path"))
  v = dv
  if __rt_is_rope?(v) != 0
    v = w_rope_flatten(v)
  if __rt_is_string?(v) == 0
    w_raise(wvalue_bits("Canvas.path: d must be a String"))
  sc = stack_alloc(24)
  __rt_str_data_into(v, sc, sc + 8, sc + 16)
  p_raw = raw_load_u64(sc, 8) ## i64
  n = raw_load_u64(sc, 16) ## i64
  # NUL-terminated copy so strtod cannot walk off the end of a non-NUL slice
  s = raw_malloc(n + 1)
  if n > 0
    raw_memcpy(s, p_raw, n)
  raw_store_u8(s, n, 0)
  path = raw_load_u64(c, 160) ## i64
  cg = __qm_cg()
  fp_mv = __qm_sym(cg, wvalue_bits("CGPathMoveToPoint"))
  fp_ln = __qm_sym(cg, wvalue_bits("CGPathAddLineToPoint"))
  fp_qd = __qm_sym(cg, wvalue_bits("CGPathAddQuadCurveToPoint"))
  fp_cv = __qm_sym(cg, wvalue_bits("CGPathAddCurveToPoint"))
  fp_cl = __qm_sym(cg, wvalue_bits("CGPathCloseSubpath"))
  pos_box = stack_alloc(8)
  raw_store_u64(pos_box, 0, 0)
  nums = stack_alloc(64)
  cx = ~0.0
  cy = ~0.0
  sx = ~0.0
  sy = ~0.0
  lcx = ~0.0
  lcy = ~0.0
  prev_cmd = 0
  while __cg_svg_skip(s, n, pos_box) < n
    i = raw_load_i64(pos_box, 0)
    cmd = raw_load_u8(s, i) ## i64
    raw_store_u64(pos_box, 0, (i + 1) ## u64)
    rel = cmd >= 97 && cmd <= 122 ? 1 : 0
    uc = rel != 0 ? (cmd - 32) : cmd
    if uc == 90 # Z
      ffi_call_1(fp_cl, path)
      cx = sx
      cy = sy
      lcx = cx
      lcy = cy
      prev_cmd = uc
    elsif uc == 77 # M
      first = 1
      while first != 0 || __cg_svg_at_num(s, n, pos_box) != 0
        __cg_svg_read_nums(s, n, pos_box, 2, nums, cmd)
        nx = raw_load_f64(nums, 0) + (rel != 0 ? cx : ~0.0)
        ny = raw_load_f64(nums, 8) + (rel != 0 ? cy : ~0.0)
        if first != 0
          __qm_path_2d(fp_mv, path, 0, nx, ny)
          sx = nx
          sy = ny
          first = 0
        else
          __qm_path_2d(fp_ln, path, 0, nx, ny)
        cx = nx
        cy = ny
      lcx = cx
      lcy = cy
      prev_cmd = 76
    elsif uc == 76 # L
      first = 1
      while first != 0 || __cg_svg_at_num(s, n, pos_box) != 0
        first = 0
        __cg_svg_read_nums(s, n, pos_box, 2, nums, cmd)
        cx = raw_load_f64(nums, 0) + (rel != 0 ? cx : ~0.0)
        cy = raw_load_f64(nums, 8) + (rel != 0 ? cy : ~0.0)
        __cg_ensure_pt(path, cx, cy)
        __qm_path_2d(fp_ln, path, 0, cx, cy)
      lcx = cx
      lcy = cy
      prev_cmd = uc
    elsif uc == 72 # H
      first = 1
      while first != 0 || __cg_svg_at_num(s, n, pos_box) != 0
        first = 0
        __cg_svg_read_nums(s, n, pos_box, 1, nums, cmd)
        cx = raw_load_f64(nums, 0) + (rel != 0 ? cx : ~0.0)
        __cg_ensure_pt(path, cx, cy)
        __qm_path_2d(fp_ln, path, 0, cx, cy)
      lcx = cx
      lcy = cy
      prev_cmd = uc
    elsif uc == 86 # V
      first = 1
      while first != 0 || __cg_svg_at_num(s, n, pos_box) != 0
        first = 0
        __cg_svg_read_nums(s, n, pos_box, 1, nums, cmd)
        cy = raw_load_f64(nums, 0) + (rel != 0 ? cy : ~0.0)
        __cg_ensure_pt(path, cx, cy)
        __qm_path_2d(fp_ln, path, 0, cx, cy)
      lcx = cx
      lcy = cy
      prev_cmd = uc
    elsif uc == 67 # C
      first = 1
      while first != 0 || __cg_svg_at_num(s, n, pos_box) != 0
        first = 0
        __cg_svg_read_nums(s, n, pos_box, 6, nums, cmd)
        ox = rel != 0 ? cx : ~0.0
        oy = rel != 0 ? cy : ~0.0
        x1 = raw_load_f64(nums, 0) + ox
        y1 = raw_load_f64(nums, 8) + oy
        x2 = raw_load_f64(nums, 16) + ox
        y2 = raw_load_f64(nums, 24) + oy
        nx = raw_load_f64(nums, 32) + ox
        ny = raw_load_f64(nums, 40) + oy
        __cg_ensure_pt(path, cx, cy)
        __qm_path_6d(fp_cv, path, 0, x1, y1, x2, y2, nx, ny)
        lcx = x2
        lcy = y2
        cx = nx
        cy = ny
      prev_cmd = uc
    elsif uc == 83 # S
      first = 1
      while first != 0 || __cg_svg_at_num(s, n, pos_box) != 0
        first = 0
        __cg_svg_read_nums(s, n, pos_box, 4, nums, cmd)
        ox = rel != 0 ? cx : ~0.0
        oy = rel != 0 ? cy : ~0.0
        x1 = (prev_cmd == 67 || prev_cmd == 83) ? (~2.0 * cx - lcx) : cx
        y1 = (prev_cmd == 67 || prev_cmd == 83) ? (~2.0 * cy - lcy) : cy
        x2 = raw_load_f64(nums, 0) + ox
        y2 = raw_load_f64(nums, 8) + oy
        nx = raw_load_f64(nums, 16) + ox
        ny = raw_load_f64(nums, 24) + oy
        __cg_ensure_pt(path, cx, cy)
        __qm_path_6d(fp_cv, path, 0, x1, y1, x2, y2, nx, ny)
        lcx = x2
        lcy = y2
        cx = nx
        cy = ny
        prev_cmd = uc
    elsif uc == 81 # Q
      first = 1
      while first != 0 || __cg_svg_at_num(s, n, pos_box) != 0
        first = 0
        begin
          __cg_svg_read_nums(s, n, pos_box, 4, nums, cmd)
        rescue e
          raw_free(s)
          raise e
        ox = rel != 0 ? cx : ~0.0
        oy = rel != 0 ? cy : ~0.0
        qx = raw_load_f64(nums, 0) + ox
        qy = raw_load_f64(nums, 8) + oy
        nx = raw_load_f64(nums, 16) + ox
        ny = raw_load_f64(nums, 24) + oy
        __cg_ensure_pt(path, cx, cy)
        __qm_path_4d(fp_qd, path, 0, qx, qy, nx, ny)
        lcx = qx
        lcy = qy
        cx = nx
        cy = ny
      prev_cmd = uc
    elsif uc == 84 # T
      first = 1
      while first != 0 || __cg_svg_at_num(s, n, pos_box) != 0
        first = 0
        __cg_svg_read_nums(s, n, pos_box, 2, nums, cmd)
        ox = rel != 0 ? cx : ~0.0
        oy = rel != 0 ? cy : ~0.0
        qx = (prev_cmd == 81 || prev_cmd == 84) ? (~2.0 * cx - lcx) : cx
        qy = (prev_cmd == 81 || prev_cmd == 84) ? (~2.0 * cy - lcy) : cy
        nx = raw_load_f64(nums, 0) + ox
        ny = raw_load_f64(nums, 8) + oy
        __cg_ensure_pt(path, cx, cy)
        __qm_path_4d(fp_qd, path, 0, qx, qy, nx, ny)
        lcx = qx
        lcy = qy
        cx = nx
        cy = ny
        prev_cmd = uc
    elsif uc == 65 # A
      first = 1
      while first != 0 || __cg_svg_at_num(s, n, pos_box) != 0
        first = 0
        __cg_svg_read_nums(s, n, pos_box, 3, nums, cmd)
        rx = raw_load_f64(nums, 0)
        ry = raw_load_f64(nums, 8)
        rot = raw_load_f64(nums, 16)
        fa = __cg_svg_read_flag(s, n, pos_box)
        fs = __cg_svg_read_flag(s, n, pos_box)
        __cg_svg_read_nums(s, n, pos_box, 2, nums, cmd)
        nx = raw_load_f64(nums, 0) + (rel != 0 ? cx : ~0.0)
        ny = raw_load_f64(nums, 8) + (rel != 0 ? cy : ~0.0)
        __cg_ensure_pt(path, cx, cy)
        __cg_svg_arc(path, cx, cy, rx, ry, rot, fa, fs, nx, ny)
        cx = nx
        cy = ny
      lcx = cx
      lcy = cy
      prev_cmd = uc
    else
      raw_free(s)
      w_raise(wvalue_bits("Canvas.path: unknown SVG command"))
  raw_free(s)
  0

fn w_cg_add_points(hv, ptsv, closedv) (i64, i64, i64) i64
  Tungsten.export!("w_cg_add_points")
  c = __cg_canvas_get(hv, wvalue_bits("add_points"))
  if !__wv_is_array?(ptsv)
    w_raise(wvalue_bits("Canvas.add_points: pts must be an Array"))
  am = WArrayMetaView.at(__wv_arr_ptr(ptsv))
  n = am$size ## i64
  if n == 0
    return 0
  path = raw_load_u64(c, 160) ## i64
  cg = __qm_cg()
  fp_mv = __qm_sym(cg, wvalue_bits("CGPathMoveToPoint"))
  fp_ln = __qm_sym(cg, wvalue_bits("CGPathAddLineToPoint"))
  e0 = w_array_get_i64(ptsv, 0)
  if __wv_is_array?(e0)
    i = 0
    while i < n
      pt = w_array_get_i64(ptsv, i)
      px = __qm_num(w_array_get_i64(pt, 0), wvalue_bits("x"))
      py = __qm_num(w_array_get_i64(pt, 1), wvalue_bits("y"))
      __qm_path_2d(i == 0 ? fp_mv : fp_ln, path, 0, px, py)
      i += 1
  else
    i = 0
    while i + 1 < n
      px = __qm_num(w_array_get_i64(ptsv, i), wvalue_bits("x"))
      py = __qm_num(w_array_get_i64(ptsv, i + 1), wvalue_bits("y"))
      __qm_path_2d(i == 0 ? fp_mv : fp_ln, path, 0, px, py)
      i += 2
  if __qm_truthy(closedv) != 0
    ffi_call_1(__qm_sym(cg, wvalue_bits("CGPathCloseSubpath")), path)
  0

fn w_cg_path_bounds(hv) (i64) i64
  Tungsten.export!("w_cg_path_bounds")
  c = __cg_canvas_get(hv, wvalue_bits("path_bounds"))
  p = raw_load_u64(c, 160) ## i64
  if __cg_path_empty?(p) != 0
    return 0
  box = stack_alloc(32)
  ffi_call_1i_ret_4d(__qm_sym(__qm_cg(), wvalue_bits("CGPathGetPathBoundingBox")), p, box)
  a = w_array_new_empty()
  a = w_array_push(a, w_float(raw_load_f64(box, 0)))
  a = w_array_push(a, w_float(raw_load_f64(box, 8)))
  a = w_array_push(a, w_float(raw_load_f64(box, 16)))
  w_array_push(a, w_float(raw_load_f64(box, 24)))

fn w_cg_path_contains(hv, xv, yv, eov) (i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_path_contains")
  c = __cg_canvas_get(hv, wvalue_bits("contains?"))
  p = raw_load_u64(c, 160) ## i64
  if __cg_path_empty?(p) != 0
    return 1
  __qm_path_contains(__qm_sym(__qm_cg(), wvalue_bits("CGPathContainsPoint")), p, 0, __qm_num(xv, wvalue_bits("x")), __qm_num(yv, wvalue_bits("y")), __qm_truthy(eov)) != 0 ? 2 : 1

fn w_cg_clip(hv, eov) (i64, i64) i64
  Tungsten.export!("w_cg_clip")
  c = __cg_canvas_get(hv, wvalue_bits("clip"))
  cg = __qm_cg()
  ctx = raw_load_u64(c, 8) ## i64
  p = raw_load_u64(c, 160) ## i64
  if __cg_path_empty?(p) != 0
    __qm_cg_rect(__qm_sym(cg, wvalue_bits("CGContextClipToRect")), ctx, ~0.0, ~0.0, ~0.0, ~0.0)
  else
    ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextAddPath")), ctx, p)
    ffi_call_1(__qm_sym(cg, __qm_truthy(eov) != 0 ? wvalue_bits("CGContextEOClip") : wvalue_bits("CGContextClip")), ctx)
  __qm_cfrelease(p)
  raw_store_u64(c, 160, ffi_call_0(__qm_sym(cg, wvalue_bits("CGPathCreateMutable"))) ## u64)
  0

# ---- Strokes, Paint, Gradients & Segments ----

fn w_cg_set_line(hv, wv, capv, joinv, miterv, dashv, doffv) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_set_line")
  c = __cg_canvas_get(hv, wvalue_bits("set_line"))
  cg = __qm_cg()
  ctx = raw_load_u64(c, 8) ## i64
  w = __qm_num_or(wv, ~1.0, wvalue_bits("width"))
  if w < ~0.0
    w = ~0.0
  raw_store_f64(c, 192, w)
  __qm_cg_1d(__qm_sym(cg, wvalue_bits("CGContextSetLineWidth")), ctx, w)
  cap_mode = 0
  if capv != 0
    cb = stack_alloc(24)
    __qm_str_copy(capv, cb, 24)
    if __qm_cstr_eq_wv_ci(cb, wvalue_bits("round")) != 0
      cap_mode = 1
    elsif __qm_cstr_eq_wv_ci(cb, wvalue_bits("square")) != 0
      cap_mode = 2
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetLineCap")), ctx, cap_mode)
  join_mode = 0
  if joinv != 0
    jb = stack_alloc(24)
    __qm_str_copy(joinv, jb, 24)
    if __qm_cstr_eq_wv_ci(jb, wvalue_bits("round")) != 0
      join_mode = 1
    elsif __qm_cstr_eq_wv_ci(jb, wvalue_bits("bevel")) != 0
      join_mode = 2
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetLineJoin")), ctx, join_mode)
  __qm_cg_1d(__qm_sym(cg, wvalue_bits("CGContextSetMiterLimit")), ctx, __qm_num_or(miterv, ~4.0, wvalue_bits("miter")))
  if dashv == 0 || dashv == 1
    __qm_cg_dash(__qm_sym(cg, wvalue_bits("CGContextSetLineDash")), ctx, ~0.0, 0, 0)
    return 0
  doff = __qm_num_or(doffv, ~0.0, wvalue_bits("dash_offset"))
  lens = stack_alloc(2048)
  nd = 0
  if __wv_is_array?(dashv)
    am = WArrayMetaView.at(__wv_arr_ptr(dashv))
    cnt = am$size ## i64
    if cnt > 128
      cnt = 128
    i = 0
    while i < cnt
      raw_store_f64(lens, i * 8, __qm_num(w_array_get_i64(dashv, i), wvalue_bits("dash")))
      i += 1
    nd = cnt
  else
    db = stack_alloc(512)
    dlen = __qm_str_copy(dashv, db, 512)
    if dlen > 0 && __qm_cstr_eq_wv_ci(db, wvalue_bits("none")) == 0
      pbox = stack_alloc(8)
      raw_store_u64(pbox, 0, 0)
      fp_strtod = __rt_dlsym_default(__qm_cstr(wvalue_bits("strtod")))
      end_p = stack_alloc(8)
      while __cg_svg_at_num(db, dlen, pbox) != 0 && nd < 128
        i = raw_load_i64(pbox, 0)
        dv = raw_bits_to_f64(ffi_call_2i_ret_f64_bits(fp_strtod, db + i, end_p) ## u64)
        ep = (raw_load_u64(end_p, 0) ## i64) - db
        if ep <= i
          break
        raw_store_f64(lens, nd * 8, dv)
        nd += 1
        raw_store_u64(pbox, 0, ep ## u64)
  if (nd & 1) == 1
    i = 0
    while i < nd
      raw_store_f64(lens, (nd + i) * 8, raw_load_f64(lens, i * 8))
      i += 1
    nd *= 2
  __qm_cg_dash(__qm_sym(cg, wvalue_bits("CGContextSetLineDash")), ctx, doff, nd > 0 ? lens : 0, nd)
  0

fn w_cg_paint(hv, fillv, fopv, strokev, sopv, opv, eov) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_paint")
  c = __cg_canvas_get(hv, wvalue_bits("paint"))
  p = raw_load_u64(c, 160) ## i64
  if __cg_path_empty?(p) != 0
    return 0
  fc = stack_alloc(32)
  sc = stack_alloc(32)
  has_f = __cg_color(fillv, fc, wvalue_bits("fill"))
  has_s = __cg_color(strokev, sc, wvalue_bits("stroke"))
  fop = __qm_num_or(fopv, ~1.0, wvalue_bits("fill_opacity"))
  sop = __qm_num_or(sopv, ~1.0, wvalue_bits("stroke_opacity"))
  op = __qm_num_or(opv, ~1.0, wvalue_bits("opacity"))
  if has_f != 0
    raw_store_f64(fc, 24, raw_load_f64(fc, 24) * fop)
    if raw_load_f64(fc, 24) <= ~0.0
      has_f = 0
  if has_s != 0
    raw_store_f64(sc, 24, raw_load_f64(sc, 24) * sop)
    if raw_load_f64(sc, 24) <= ~0.0 || raw_load_f64(c, 192) <= ~0.0
      has_s = 0
  if has_f == 0 && has_s == 0 || op <= ~0.0
    return 0
  cg = __qm_cg()
  ctx = raw_load_u64(c, 8) ## i64
  eo = __qm_truthy(eov)
  group = (has_f != 0 && has_s != 0 && op < ~1.0) ? 1 : 0
  if group != 0
    w_cg_layer_begin(hv, w_float(op))
  elsif op < ~1.0
    if has_f != 0
      raw_store_f64(fc, 24, raw_load_f64(fc, 24) * op)
    if has_s != 0
      raw_store_f64(sc, 24, raw_load_f64(sc, 24) * op)
  if has_f != 0
    __cg_set_fill(c, fc)
  if has_s != 0
    __cg_set_stroke(c, sc)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextAddPath")), ctx, p)
  # CGPathDrawingMode: Fill=0, EOFill=1, Stroke=2, FillStroke=3, EOFillStroke=4
  mode = 2
  if has_f != 0 && has_s != 0
    mode = eo != 0 ? 4 : 3
  elsif has_f != 0
    mode = eo != 0 ? 1 : 0
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextDrawPath")), ctx, mode)
  if group != 0
    w_cg_layer_end(hv)
  0

fn w_cg_gradient(hv, targetv, kindv, c0v, c1v, c2v, c3v, c4v, c5v, stopsv, opv, eov, bboxv, spreadv) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_gradient")
  c = __cg_canvas_get(hv, wvalue_bits("gradient"))
  p = raw_load_u64(c, 160) ## i64
  if __cg_path_empty?(p) != 0 || !__wv_is_array?(stopsv)
    return 0
  am = WArrayMetaView.at(__wv_arr_ptr(stopsv))
  ns = am$size ## i64
  if ns <= 0
    return 0
  op = __qm_num_or(opv, ~1.0, wvalue_bits("opacity"))
  if op <= ~0.0
    return 0
  comps = raw_malloc(ns * 32)
  locs = raw_malloc(ns * 8)
  rgba = stack_alloc(32)
  i = 0
  while i < ns
    st_el = w_array_get_i64(stopsv, i)
    loc = __qm_num(w_array_get_i64(st_el, 0), wvalue_bits("offset"))
    if __cg_color(w_array_get_i64(st_el, 1), rgba, wvalue_bits("gradient stop")) == 0
      raw_memset(rgba, 0, 32)
    st_am = WArrayMetaView.at(__wv_arr_ptr(st_el))
    sop = (st_am$size ## i64) >= 3 ? __qm_num_or(w_array_get_i64(st_el, 2), ~1.0, wvalue_bits("stop opacity")) : ~1.0
    raw_store_f64(locs, i * 8, loc)
    raw_store_f64(comps, i * 32, raw_load_f64(rgba, 0))
    raw_store_f64(comps, i * 32 + 8, raw_load_f64(rgba, 8))
    raw_store_f64(comps, i * 32 + 16, raw_load_f64(rgba, 16))
    raw_store_f64(comps, i * 32 + 24, raw_load_f64(rgba, 24) * sop * op)
    i += 1
  cg = __qm_cg()
  grad = ffi_call_4(__qm_sym(cg, wvalue_bits("CGGradientCreateWithColorComponents")), raw_load_u64(c, 24) ## i64, comps, locs, ns)
  raw_free(comps)
  raw_free(locs)
  if grad == 0
    return 0
  tb = stack_alloc(16)
  kb = stack_alloc(16)
  sb = stack_alloc(16)
  __qm_str_copy(targetv, tb, 16)
  __qm_str_copy(kindv, kb, 16)
  is_stroke = __qm_cstr_eq_wv_ci(tb, wvalue_bits("stroke"))
  is_radial = __qm_cstr_eq_wv_ci(kb, wvalue_bits("radial"))
  opts = 3 # BeforeStartLocation (1) | AfterEndLocation (2)
  if spreadv != 0 && __qm_str_copy(spreadv, sb, 16) >= 0 && __qm_cstr_eq_wv_ci(sb, wvalue_bits("none")) != 0
    opts = 0
  box = stack_alloc(32)
  ffi_call_1i_ret_4d(__qm_sym(cg, wvalue_bits("CGPathGetPathBoundingBox")), p, box)
  bx = raw_load_f64(box, 0)
  by = raw_load_f64(box, 8)
  bw = raw_load_f64(box, 16)
  bh = raw_load_f64(box, 24)
  ctx = raw_load_u64(c, 8) ## i64
  ffi_call_1(__qm_sym(cg, wvalue_bits("CGContextSaveGState")), ctx)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextAddPath")), ctx, p)
  if is_stroke != 0
    ffi_call_1(__qm_sym(cg, wvalue_bits("CGContextReplacePathWithStrokedPath")), ctx)
    ffi_call_1(__qm_sym(cg, wvalue_bits("CGContextClip")), ctx)
  else
    ffi_call_1(__qm_sym(cg, __qm_truthy(eov) != 0 ? wvalue_bits("CGContextEOClip") : wvalue_bits("CGContextClip")), ctx)
  is_bbox = __qm_truthy(bboxv)
  if is_radial == 0
    x1 = __qm_num(c0v, wvalue_bits("x1"))
    y1 = __qm_num(c1v, wvalue_bits("y1"))
    x2 = __qm_num(c2v, wvalue_bits("x2"))
    y2 = __qm_num(c3v, wvalue_bits("y2"))
    if is_bbox != 0
      x1 = bx + x1 * bw
      y1 = by + y1 * bh
      x2 = bx + x2 * bw
      y2 = by + y2 * bh
    __qm_cg_lgrad(__qm_sym(cg, wvalue_bits("CGContextDrawLinearGradient")), ctx, grad, x1, y1, x2, y2, opts)
  else
    rcx = __qm_num(c0v, wvalue_bits("cx"))
    rcy = __qm_num(c1v, wvalue_bits("cy"))
    rr = __qm_num(c2v, wvalue_bits("r"))
    rfx = __qm_num_or(c3v, rcx, wvalue_bits("fx"))
    rfy = __qm_num_or(c4v, rcy, wvalue_bits("fy"))
    rfr = __qm_num_or(c5v, ~0.0, wvalue_bits("fr"))
    if is_bbox != 0
      __qm_cg_2d(__qm_sym(cg, wvalue_bits("CGContextTranslateCTM")), ctx, bx, by)
      __qm_cg_2d(__qm_sym(cg, wvalue_bits("CGContextScaleCTM")), ctx, bw > ~0.0 ? bw : ~1.0, bh > ~0.0 ? bh : ~1.0)
    __qm_cg_rgrad(__qm_sym(cg, wvalue_bits("CGContextDrawRadialGradient")), ctx, grad, rfx, rfy, rfr, rcx, rcy, rr, opts)
  ffi_call_1(__qm_sym(cg, wvalue_bits("CGContextRestoreGState")), ctx)
  __qm_cfrelease(grad)
  0

fn w_cg_segments(hv, coordsv, countv, strokev, widthv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_segments")
  c = __cg_canvas_get(hv, wvalue_bits("segments"))
  if !__wv_is_array?(coordsv)
    w_raise(wvalue_bits("Canvas.segments: coords must be an Array or f64\[]"))
  am = WArrayMetaView.at(__wv_arr_ptr(coordsv))
  avail = (am$size ## i64) / 4
  cnt = countv == 0 ? avail : __qm_int(countv, avail, wvalue_bits("count"))
  if cnt < 0 || cnt > avail
    cnt = avail
  if cnt <= 0
    return 1
  sc = stack_alloc(32)
  if __cg_color(strokev, sc, wvalue_bits("stroke")) == 0 || raw_load_f64(sc, 24) <= ~0.0
    return 1
  w = widthv == 0 ? raw_load_f64(c, 192) : __qm_num(widthv, wvalue_bits("width"))
  if w <= ~0.0
    return 1
  cg = __qm_cg()
  ctx = raw_load_u64(c, 8) ## i64
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetLineCap")), ctx, 0)
  __qm_cg_dash(__qm_sym(cg, wvalue_bits("CGContextSetLineDash")), ctx, ~0.0, 0, 0)
  __qm_cg_1d(__qm_sym(cg, wvalue_bits("CGContextSetLineWidth")), ctx, w)
  raw_store_f64(c, 192, w)
  __cg_set_stroke(c, sc)
  fp_seg = __qm_sym(cg, wvalue_bits("CGContextStrokeLineSegments"))
  if (am$ebits ## i64) == -64
    pts = (am$slots ## i64) + (am$start ## i64) * 8
    ffi_call_3(fp_seg, ctx, pts, cnt * 2)
    return 2
  pts = raw_malloc(cnt * 32)
  i = 0
  while i < cnt * 2
    raw_store_f64(pts, i * 16, __qm_num(w_array_get_i64(coordsv, i * 2), wvalue_bits("x")))
    raw_store_f64(pts, i * 16 + 8, __qm_num(w_array_get_i64(coordsv, i * 2 + 1), wvalue_bits("y")))
    i += 1
  ffi_call_3(fp_seg, ctx, pts, cnt * 2)
  raw_free(pts)
  2

# ---- CoreText Fonts, Shaping, Text Drawing, Metrics & Glyphs ----

fn __cg_parse_weight(wv) (i64) f64
  if wv == 0
    return ~400.0
  wb = stack_alloc(32)
  if __qm_str_copy(wv, wb, 32) >= 0
    if __qm_cstr_eq_wv_ci(wb, wvalue_bits("bold")) != 0
      return ~700.0
    if __qm_cstr_eq_wv_ci(wb, wvalue_bits("semibold")) != 0 || __qm_cstr_eq_wv_ci(wb, wvalue_bits("demibold")) != 0
      return ~600.0
    if __qm_cstr_eq_wv_ci(wb, wvalue_bits("medium")) != 0
      return ~500.0
    if __qm_cstr_eq_wv_ci(wb, wvalue_bits("light")) != 0
      return ~300.0
    if __qm_cstr_eq_wv_ci(wb, wvalue_bits("thin")) != 0 || __qm_cstr_eq_wv_ci(wb, wvalue_bits("ultralight")) != 0
      return ~100.0
    if __qm_cstr_eq_wv_ci(wb, wvalue_bits("black")) != 0 || __qm_cstr_eq_wv_ci(wb, wvalue_bits("heavy")) != 0
      return ~900.0
    return ~400.0
  __qm_num(wv, wvalue_bits("weight"))

fn __cg_parse_italic(sv) (i64) i64
  if sv == 0
    return 0
  sb = stack_alloc(32)
  if __qm_str_copy(sv, sb, 32) >= 0
    if __qm_cstr_eq_wv_ci(sb, wvalue_bits("italic")) != 0 || __qm_cstr_eq_wv_ci(sb, wvalue_bits("oblique")) != 0
      return 1
  0

fn __cg_ct_weight_val(css_w) (f64) f64
  # Map CSS 100..900 -> CoreText -0.8..+0.6 (400 -> 0.0, 500 -> 0.23, 600 -> 0.3, 700 -> 0.4)
  if css_w <= ~150.0
    return -~0.8
  if css_w <= ~250.0
    return -~0.6
  if css_w <= ~350.0
    return -~0.4
  if css_w <= ~450.0
    return ~0.0
  if css_w <= ~550.0
    return ~0.23
  if css_w <= ~650.0
    return ~0.3
  if css_w <= ~750.0
    return ~0.4
  if css_w <= ~850.0
    return ~0.5
  ~0.6

fn __cg_try_font_family(fam_cstr, weight, italic, size) (i64, f64, i64, f64) i64
  ct = __qm_ct()
  cf = __qm_cf()
  mapped = fam_cstr
  if __qm_cstr_eq_wv_ci(fam_cstr, wvalue_bits("sans-serif")) != 0 || __qm_cstr_eq_wv_ci(fam_cstr, wvalue_bits("system-ui")) != 0
    mapped = __qm_cstr(wvalue_bits("Helvetica Neue"))
  elsif __qm_cstr_eq_wv_ci(fam_cstr, wvalue_bits("serif")) != 0
    mapped = __qm_cstr(wvalue_bits("Times New Roman"))
  elsif __qm_cstr_eq_wv_ci(fam_cstr, wvalue_bits("monospace")) != 0
    mapped = __qm_cstr(wvalue_bits("Menlo"))
  cfs = __qm_cfstr_cstr(mapped)
  # Check if PostScript name directly matches when default weight/italic
  if weight == ~400.0 && italic == 0 && raw_load_u8(mapped, 0) != 0
    f0 = __qm_ct_font(__qm_sym(ct, wvalue_bits("CTFontCreateWithName")), cfs, size, 0)
    if f0 != 0
      ps = ffi_call_1(__qm_sym(ct, wvalue_bits("CTFontCopyPostScriptName")), f0)
      fam = ffi_call_1(__qm_sym(ct, wvalue_bits("CTFontCopyFamilyName")), f0)
      ps_wv = __qm_wv_from_cfstr(ps)
      fam_wv = __qm_wv_from_cfstr(fam)
      __qm_cfrelease(ps)
      __qm_cfrelease(fam)
      if (ps_wv != 0 && __qm_cstr_eq_ci(__qm_cstr(ps_wv), mapped) != 0) || (fam_wv != 0 && __qm_cstr_eq_ci(__qm_cstr(fam_wv), mapped) != 0)
        __qm_cfrelease(cfs)
        return f0
      __qm_cfrelease(f0)
  # Build CTFontDescriptor with family + traits
  k_fam = __qm_const_ptr(ct, wvalue_bits("kCTFontFamilyNameAttribute"))
  k_tr = __qm_const_ptr(ct, wvalue_bits("kCTFontTraitsAttribute"))
  k_wt = __qm_const_ptr(ct, wvalue_bits("kCTFontWeightTrait"))
  k_sym = __qm_const_ptr(ct, wvalue_bits("kCTFontSymbolicTrait"))
  cb_k = __qm_sym(cf, wvalue_bits("kCFTypeDictionaryKeyCallBacks"))
  cb_v = __qm_sym(cf, wvalue_bits("kCFTypeDictionaryValueCallBacks"))
  fp_dict = __qm_sym(cf, wvalue_bits("CFDictionaryCreate"))
  fp_num = __qm_sym(cf, wvalue_bits("CFNumberCreate"))
  wt_box = stack_alloc(8)
  raw_store_f64(wt_box, 0, __cg_ct_weight_val(weight))
  wt_num = ffi_call_3(fp_num, 0, 13, wt_box) # kCFNumberDoubleType = 13
  sym_bits = (italic != 0 ? 1 : 0) | (weight >= ~650.0 ? 2 : 0)
  sym_box = stack_alloc(8)
  raw_store_u32(sym_box, 0, sym_bits ## u32)
  sym_num = ffi_call_3(fp_num, 0, 3, sym_box) # kCFNumberSInt32Type = 3
  tk = stack_alloc(16)
  tv = stack_alloc(16)
  nt = 1
  raw_store_u64(tk, 0, k_wt ## u64)
  raw_store_u64(tv, 0, wt_num ## u64)
  if italic != 0
    raw_store_u64(tk, 8, k_sym ## u64)
    raw_store_u64(tv, 8, sym_num ## u64)
    nt = 2
  tr_dict = ffi_call_6(fp_dict, 0, tk, tv, nt, cb_k, cb_v)
  ak = stack_alloc(16)
  av = stack_alloc(16)
  raw_store_u64(ak, 0, k_fam ## u64)
  raw_store_u64(ak, 8, k_tr ## u64)
  raw_store_u64(av, 0, cfs ## u64)
  raw_store_u64(av, 8, tr_dict ## u64)
  at_dict = ffi_call_6(fp_dict, 0, ak, av, 2, cb_k, cb_v)
  desc = ffi_call_1(__qm_sym(ct, wvalue_bits("CTFontDescriptorCreateWithAttributes")), at_dict)
  f = __qm_ct_font(__qm_sym(ct, wvalue_bits("CTFontCreateWithFontDescriptor")), desc, size, 0)
  __qm_cfrelease(desc)
  __qm_cfrelease(at_dict)
  __qm_cfrelease(tr_dict)
  __qm_cfrelease(sym_num)
  __qm_cfrelease(wt_num)
  __qm_cfrelease(cfs)
  if f != 0
    fam = ffi_call_1(__qm_sym(ct, wvalue_bits("CTFontCopyFamilyName")), f)
    fam_wv = __qm_wv_from_cfstr(fam)
    __qm_cfrelease(fam)
    if fam_wv != 0 && __qm_cstr_eq_ci(__qm_cstr(fam_wv), mapped) != 0
      return f
    __qm_cfrelease(f)
  # No family of that name: a PostScript name (a web font face already chosen for this weight
  # and style, e.g. "SegoeSerifDisplayItalic" of family "Segoe Serif Display") is used as is,
  # unless it is a variable face, which would come out at its default instance.
  if raw_load_u8(mapped, 0) != 0 && (weight != ~400.0 || italic != 0)
    cfs2 = __qm_cfstr_cstr(mapped)
    f1 = __qm_ct_font(__qm_sym(ct, wvalue_bits("CTFontCreateWithName")), cfs2, size, 0)
    __qm_cfrelease(cfs2)
    if f1 != 0
      ps1 = ffi_call_1(__qm_sym(ct, wvalue_bits("CTFontCopyPostScriptName")), f1)
      ps1_wv = __qm_wv_from_cfstr(ps1)
      __qm_cfrelease(ps1)
      ok1 = 0
      if ps1_wv != 0 && __qm_cstr_eq_ci(__qm_cstr(ps1_wv), mapped) != 0
        ok1 = 1
      if ok1 != 0 && weight != ~400.0
        axes1 = ffi_call_1(__qm_sym(ct, wvalue_bits("CTFontCopyVariationAxes")), f1)
        if axes1 != 0
          __qm_cfrelease(axes1)
          ok1 = 0
      if ok1 != 0
        return f1
      __qm_cfrelease(f1)
  0

fn __cg_bytes_eq(a, b, n) (i64, i64, i64) i64
  i = 0
  while i < n
    if raw_load_u8(a, i) != raw_load_u8(b, i)
      return 0
    i += 1
  1

fn __cg_font_lookup(fam_wv, weight, italic, size) (i64, f64, i64, f64) i64
  fb = stack_alloc(512)
  len = __qm_str_copy(fam_wv, fb, 512)
  if len <= 0
    raw_memcpy(fb, __qm_cstr(wvalue_bits("Helvetica")), 10)
    len = 9
  # Fast 256-entry thread-safe CTFontRef cache keyed by (cg_fonts_count, family, weight, italic, size).
  # Eliminates repeated CoreText libFontRegistry misses on unknown/fallback CSS font stacks.
  st = __qm_init()
  mtx = raw_load_u64(st, 176) ## i64
  wt_key = (weight * ~100.0) ## i64
  sz_key = (size * ~1000.0) ## i64
  h = 14695981039346656037 ## u64
  hi = 0
  while hi < len
    h = (h ^ (raw_load_u8(fb, hi) ## u64)) * 1099511628211
    hi += 1
  h = (h ^ (wt_key ## u64)) * 1099511628211
  h = (h ^ (italic ## u64)) * 1099511628211
  h = (h ^ (sz_key ## u64)) * 1099511628211
  cur_gen = 0 ## u64
  if len <= 255 && mtx != 0
    pthread_mutex_lock(mtx)
    cur_gen = raw_load_u64(st, 248) + 1
    tbl = raw_load_u64(st, 12352) ## i64
    if tbl != 0
      p0 = 0
      while p0 < 2
        idx = ((h + (p0 ## u64)) & 255) ## i64
        ent = tbl + idx * 320
        if raw_load_u64(ent, 0) == cur_gen && raw_load_u64(ent, 8) == h && (raw_load_u64(ent, 16) ## i64) == wt_key && (raw_load_u64(ent, 24) ## i64) == italic && raw_load_f64(ent, 32) == size && (raw_load_u64(ent, 48) ## i64) == len && __cg_bytes_eq(ent + 56, fb, len) != 0
          cf_hit = raw_load_u64(ent, 40) ## i64
          if cf_hit != 0
            ret_f = __qm_cfretain(cf_hit)
            pthread_mutex_unlock(mtx)
            return ret_f
        p0 += 1
    pthread_mutex_unlock(mtx)
  res_f = 0 ## i64
  i = 0
  while i < len
    # Split by comma
    j = i
    while j < len && raw_load_u8(fb, j) != 44
      j += 1
    s = i
    e = j
    while s < e && (raw_load_u8(fb, s) == 32 || raw_load_u8(fb, s) == 34 || raw_load_u8(fb, s) == 39)
      s += 1
    while e > s && (raw_load_u8(fb, e - 1) == 32 || raw_load_u8(fb, e - 1) == 34 || raw_load_u8(fb, e - 1) == 39)
      e -= 1
    if e > s
      one = stack_alloc(256)
      cl = e - s < 255 ? (e - s) : 255
      raw_memcpy(one, fb + s, cl)
      raw_store_u8(one, cl, 0)
      f = __cg_try_font_family(one, weight, italic, size)
      if f != 0
        res_f = f
        break
    i = j + 1
  if res_f == 0
    res_f = __cg_try_font_family(__qm_cstr(wvalue_bits("Helvetica")), weight, italic, size)
  if res_f == 0
    cfs = __qm_cfstr_wv(wvalue_bits("Helvetica"))
    res_f = __qm_ct_font(__qm_sym(__qm_ct(), wvalue_bits("CTFontCreateWithName")), cfs, size, 0)
    __qm_cfrelease(cfs)
  if res_f != 0 && len <= 255 && mtx != 0
    pthread_mutex_lock(mtx)
    cur_gen2 = raw_load_u64(st, 248) + 1
    if cur_gen2 == cur_gen
      tbl = raw_load_u64(st, 12352) ## i64
      if tbl == 0
        tbl = raw_calloc(256, 320)
        raw_store_u64(st, 12352, tbl ## u64)
      if tbl != 0
        idx0 = (h & 255) ## i64
        idx1 = ((h + 1) & 255) ## i64
        e0 = tbl + idx0 * 320
        e1 = tbl + idx1 * 320
        ent = (raw_load_u64(e0, 0) == cur_gen2 && raw_load_u64(e1, 0) != cur_gen2) ? e1 : e0
        old_f = raw_load_u64(ent, 40) ## i64
        if old_f != 0
          __qm_cfrelease(old_f)
        raw_store_u64(ent, 0, cur_gen2)
        raw_store_u64(ent, 8, h)
        raw_store_u64(ent, 16, wt_key ## u64)
        raw_store_u64(ent, 24, italic ## u64)
        raw_store_f64(ent, 32, size)
        raw_store_u64(ent, 40, __qm_cfretain(res_f) ## u64)
        raw_store_u64(ent, 48, len ## u64)
        raw_memcpy(ent + 56, fb, len)
    pthread_mutex_unlock(mtx)
  res_f

fn w_cg_font_name(famv, weightv, stylev) (i64, i64, i64) i64
  Tungsten.export!("w_cg_font_name")
  __cg_require_macos()
  f = __cg_font_lookup(famv, __cg_parse_weight(weightv), __cg_parse_italic(stylev), ~16.0)
  if f == 0
    return 0
  ps = ffi_call_1(__qm_sym(__qm_ct(), wvalue_bits("CTFontCopyPostScriptName")), f)
  wv = __qm_wv_from_cfstr(ps)
  __qm_cfrelease(ps)
  __qm_cfrelease(f)
  wv

fn w_cg_register_font(pathv) (i64) i64
  Tungsten.export!("w_cg_register_font")
  __cg_require_macos()
  pb = stack_alloc(4096)
  if __qm_str_copy(pathv, pb, 4096) <= 0
    w_raise(wvalue_bits("Canvas.register_font: path must be a non-empty String"))
  cf = __qm_cf()
  ct = __qm_ct()
  url = ffi_call_4(__qm_sym(cf, wvalue_bits("CFURLCreateFromFileSystemRepresentation")), 0, pb, strlen(pb), 0)
  if url == 0
    return 1
  ok = ffi_call_i32_3(__qm_sym(ct, wvalue_bits("CTFontManagerRegisterFontsForURL")), url, 1, 0)
  __qm_cfrelease(url)
  if ok != 0
    st = __qm_init()
    mtx = raw_load_u64(st, 176) ## i64
    pthread_mutex_lock(mtx)
    raw_store_u64(st, 248, raw_load_u64(st, 248) + 1)
    pthread_mutex_unlock(mtx)
    return 2
  1

fn w_cg_register_font_data(datav) (i64) i64
  Tungsten.export!("w_cg_register_font_data")
  __cg_require_macos()
  ptr = 0 ## i64
  len = 0 ## i64
  if __wv_is_array?(datav)
    am = WArrayMetaView.at(__wv_arr_ptr(datav))
    if (am$ebits ## i64) != 8
      w_raise(wvalue_bits("Canvas.register_font_data: expected ByteArray or String"))
    ptr = (am$slots ## i64) + (am$start ## i64)
    len = am$size ## i64
  elsif __qm_is_text(datav) != 0
    v = __rt_is_rope?(datav) != 0 ? w_rope_flatten(datav) : datav
    sc = stack_alloc(24)
    __rt_str_data_into(v, sc, sc + 8, sc + 16)
    ptr = raw_load_u64(sc, 8) ## i64
    len = raw_load_u64(sc, 16) ## i64
  else
    w_raise(wvalue_bits("Canvas.register_font_data: expected ByteArray or String"))
  if len <= 0
    return 0
  cf = __qm_cf()
  cg = __qm_cg()
  ct = __qm_ct()
  cfd = ffi_call_3(__qm_sym(cf, wvalue_bits("CFDataCreate")), 0, ptr, len)
  if cfd == 0
    return 0
  desc_fp = __qm_sym(ct, wvalue_bits("CTFontManagerCreateFontDescriptorFromData"))
  ps_wv = 0 ## i64
  if desc_fp != 0
    desc = ffi_call_1(desc_fp, cfd)
    if desc != 0
      prov = ffi_call_1(__qm_sym(cg, wvalue_bits("CGDataProviderCreateWithCFData")), cfd)
      cgf = prov != 0 ? ffi_call_1(__qm_sym(cg, wvalue_bits("CGFontCreateWithDataProvider")), prov) : 0
      if cgf != 0
        ffi_call_i32_2(__qm_sym(ct, wvalue_bits("CTFontManagerRegisterGraphicsFont")), cgf, 0)
        st = __qm_init()
        mtx = raw_load_u64(st, 176) ## i64
        pthread_mutex_lock(mtx)
        raw_store_u64(st, 248, raw_load_u64(st, 248) + 1)
        pthread_mutex_unlock(mtx)
        f = __qm_ct_font(__qm_sym(ct, wvalue_bits("CTFontCreateWithFontDescriptor")), desc, ~16.0, 0)
        if f != 0
          ps = ffi_call_1(__qm_sym(ct, wvalue_bits("CTFontCopyPostScriptName")), f)
          ps_wv = __qm_wv_from_cfstr(ps)
          __qm_cfrelease(ps)
          __qm_cfrelease(f)
        __qm_cfrelease(cgf)
      __qm_cfrelease(prov)
      __qm_cfrelease(desc)
  __qm_cfrelease(cfd)
  ps_wv

fn w_cg_text_style(hv, famv, sizev, weightv, stylev, spacingv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_text_style")
  c = __cg_canvas_get(hv, wvalue_bits("text_style"))
  sz = __qm_num_or(sizev, ~16.0, wvalue_bits("size"))
  if !(sz > ~0.0)
    w_raise(wvalue_bits("Canvas.text: size must be positive"))
  f = __cg_font_lookup(famv, __cg_parse_weight(weightv), __cg_parse_italic(stylev), sz)
  if f != 0
    __qm_cfrelease(raw_load_u64(c, 168) ## i64)
    raw_store_u64(c, 168, f ## u64)
  raw_store_f64(c, 176, sz)
  raw_store_f64(c, 184, __qm_num_or(spacingv, ~0.0, wvalue_bits("spacing")))
  0

# Quartz uses the fill/stroke from the current context. Reuse short
# shaped runs within one canvas, on one thread, across tile repaints.
# A cache entry owns the line and font. Callers release their own reference.
# No references to WValue text or its temporary string storage survive.
fn __cg_drop_lines(c) (i64) i64
  tab = raw_load_u64(c, 224) ## i64
  if tab != 0
    i = 0
    while i < 64
      e = tab + i * 112
      __qm_cfrelease(raw_load_u64(e, 0) ## i64)
      __qm_cfrelease(raw_load_u64(e, 8) ## i64)
      i += 1
    raw_free(tab)
    raw_store_u64(c, 224, 0)
  0

fn __cg_make_ctline(c, text_wv) (i64, i64) i64
  v = __rt_is_rope?(text_wv) != 0 ? w_rope_flatten(text_wv) : text_wv
  sc = stack_alloc(24)
  if __rt_is_string?(v) != 0
    __rt_str_data_into(v, sc, sc + 8, sc + 16)
  else
    sv = w_to_s(v)
    __rt_str_data_into(sv, sc, sc + 8, sc + 16)
  ptr = raw_load_u64(sc, 8) ## i64
  len = raw_load_u64(sc, 16) ## i64
  font = raw_load_u64(c, 168) ## i64
  sp_bits = raw_load_u64(c, 184)
  slot = 0 ## i64
  if len > 0 && len <= 80 && font != 0
    # Avoid allocating a table on short-lived canvases. A font
    # registration can change fallback shaping even for the same font.
    uses = raw_load_u64(c, 240)
    raw_store_u64(c, 240, uses + 1)
    if uses >= 8
      tid = pthread_self_raw(0)
      gen = __qm_atomic_load_i64(__qm_state() + 248)
      tab = raw_load_u64(c, 224) ## i64
      if tab != 0 && ((raw_load_u64(c, 232) ## i64) != tid || (raw_load_u64(c, 248) ## i64) != gen)
        __cg_drop_lines(c)
        tab = 0
      if tab == 0
        tab = raw_calloc(64, 112)
        raw_store_u64(c, 224, tab ## u64)
        raw_store_u64(c, 232, tid ## u64)
        raw_store_u64(c, 248, gen ## u64)
      if tab != 0
        h = (font >> 5) ^ len
        i = 0
        while i < len
          h = (h * 33) ^ (raw_load_u8(ptr, i) ## i64)
          i += 1
        slot = tab + (h & 63) * 112
        if (raw_load_u64(slot, 8) ## i64) == font && raw_load_u64(slot, 16) == sp_bits && (raw_load_u64(slot, 24) ## i64) == len && __cg_bytes_eq(slot + 32, ptr, len) != 0
          return __qm_cfretain(raw_load_u64(slot, 0) ## i64)
  cf = __qm_cf()
  ct = __qm_ct()
  cfs = __qm_cfstr_bytes(ptr, len)
  keys = stack_alloc(24)
  vals = stack_alloc(24)
  raw_store_u64(keys, 0, __qm_text_const(ct, wvalue_bits("kCTFontAttributeName"), 88) ## u64)
  raw_store_u64(vals, 0, raw_load_u64(c, 168))
  raw_store_u64(keys, 8, __qm_text_const(ct, wvalue_bits("kCTForegroundColorFromContextAttributeName"), 96) ## u64)
  raw_store_u64(vals, 8, __qm_text_const(cf, wvalue_bits("kCFBooleanTrue"), 104) ## u64)
  nk = 2
  kern_num = 0 ## i64
  sp = raw_load_f64(c, 184)
  if sp != ~0.0
    kb = stack_alloc(8)
    raw_store_f64(kb, 0, sp)
    kern_num = ffi_call_3(__qm_sym(cf, wvalue_bits("CFNumberCreate")), 0, 13, kb)
    # Tracking is applied after shaping, per character cluster.
    tracking = __qm_text_const(ct, wvalue_bits("kCTTrackingAttributeName"), 112)
    if tracking == 0
      tracking = __qm_text_const(ct, wvalue_bits("kCTKernAttributeName"), 120)
    raw_store_u64(keys, 16, tracking ## u64)
    raw_store_u64(vals, 16, kern_num ## u64)
    nk = 3
  attrs = ffi_call_6(__qm_text_sym(cf, wvalue_bits("CFDictionaryCreate"), 24), 0, keys, vals, nk, __qm_text_sym(cf, wvalue_bits("kCFTypeDictionaryKeyCallBacks"), 32), __qm_text_sym(cf, wvalue_bits("kCFTypeDictionaryValueCallBacks"), 40))
  astr = ffi_call_3(__qm_text_sym(cf, wvalue_bits("CFAttributedStringCreate"), 48), 0, cfs, attrs)
  line = ffi_call_1(__qm_text_sym(ct, wvalue_bits("CTLineCreateWithAttributedString"), 56), astr)
  __qm_cfrelease(astr)
  __qm_cfrelease(attrs)
  __qm_cfrelease(kern_num)
  __qm_cfrelease(cfs)
  if slot != 0 && line != 0
    __qm_cfrelease(raw_load_u64(slot, 0) ## i64)
    __qm_cfrelease(raw_load_u64(slot, 8) ## i64)
    raw_store_u64(slot, 0, __qm_cfretain(line) ## u64)
    raw_store_u64(slot, 8, __qm_cfretain(font) ## u64)
    raw_store_u64(slot, 16, sp_bits)
    raw_store_u64(slot, 24, len ## u64)
    raw_memcpy(slot + 32, ptr, len)
  line

fn __cg_text_pos(line, x, y, anchorv, basev, out_xy) (i64, f64, f64, i64, i64, i64) i64
  if anchorv == 0 && basev == 0
    raw_store_f64(out_xy, 0, x)
    raw_store_f64(out_xy, 8, y)
    return 0
  ct = __qm_ct()
  asc_b = stack_alloc(8)
  desc_b = stack_alloc(8)
  lead_b = stack_alloc(8)
  raw_store_f64(asc_b, 0, ~0.0)
  raw_store_f64(desc_b, 0, ~0.0)
  raw_store_f64(lead_b, 0, ~0.0)
  adv = __qm_ct_typo(__qm_text_sym(ct, wvalue_bits("CTLineGetTypographicBounds"), 64), line, asc_b, desc_b, lead_b)
  asc = raw_load_f64(asc_b, 0)
  desc = raw_load_f64(desc_b, 0)
  px = x
  py = y
  ab = stack_alloc(24)
  if anchorv != 0 && __qm_str_copy(anchorv, ab, 24) >= 0
    if __qm_cstr_eq_wv_ci(ab, wvalue_bits("middle")) != 0 || __qm_cstr_eq_wv_ci(ab, wvalue_bits("center")) != 0
      px -= adv * ~0.5
    elsif __qm_cstr_eq_wv_ci(ab, wvalue_bits("end")) != 0 || __qm_cstr_eq_wv_ci(ab, wvalue_bits("right")) != 0
      px -= adv
  bb = stack_alloc(24)
  if basev != 0 && __qm_str_copy(basev, bb, 24) >= 0
    if __qm_cstr_eq_wv_ci(bb, wvalue_bits("middle")) != 0 || __qm_cstr_eq_wv_ci(bb, wvalue_bits("central")) != 0
      py += (asc - desc) * ~0.5
    elsif __qm_cstr_eq_wv_ci(bb, wvalue_bits("hanging")) != 0 || __qm_cstr_eq_wv_ci(bb, wvalue_bits("top")) != 0
      py += asc
    elsif __qm_cstr_eq_wv_ci(bb, wvalue_bits("bottom")) != 0 || __qm_cstr_eq_wv_ci(bb, wvalue_bits("ideographic")) != 0
      py -= desc
  raw_store_f64(out_xy, 0, px)
  raw_store_f64(out_xy, 8, py)
  0

# Keep shaping identical to measure_text. A width-only query needs
# neither glyph image bounds nor the array of eight boxed metrics.
fn w_cg_text_width(hv, strv) (i64, i64) i64
  Tungsten.export!("w_cg_text_width")
  c = __cg_canvas_get(hv, wvalue_bits("text_width"))
  line = __cg_make_ctline(c, strv)
  ct = __qm_ct()
  adv = __qm_ct_typo(__qm_text_sym(ct, wvalue_bits("CTLineGetTypographicBounds"), 64), line, 0, 0, 0)
  __qm_cfrelease(line)
  w_float(adv)

fn w_cg_text_measure(hv, strv) (i64, i64) i64
  Tungsten.export!("w_cg_text_measure")
  __cg_text_metrics(hv, strv, 1)

fn w_cg_text_metrics(hv, strv) (i64, i64) i64
  Tungsten.export!("w_cg_text_metrics")
  __cg_text_metrics(hv, strv, 0)

fn __cg_text_metrics(hv, strv, ink) (i64, i64, i64) i64
  c = __cg_canvas_get(hv, wvalue_bits("measure_text"))
  line = __cg_make_ctline(c, strv)
  ct = __qm_ct()
  asc_b = stack_alloc(8)
  desc_b = stack_alloc(8)
  lead_b = stack_alloc(8)
  raw_store_f64(asc_b, 0, ~0.0)
  raw_store_f64(desc_b, 0, ~0.0)
  raw_store_f64(lead_b, 0, ~0.0)
  adv = __qm_ct_typo(__qm_text_sym(ct, wvalue_bits("CTLineGetTypographicBounds"), 64), line, asc_b, desc_b, lead_b)
  asc = raw_load_f64(asc_b, 0)
  desc = raw_load_f64(desc_b, 0)
  lead = raw_load_f64(lead_b, 0)
  if ink == 0
    __qm_cfrelease(line)
    metrics = w_array_new_empty()
    metrics = w_array_push(metrics, w_float(asc))
    metrics = w_array_push(metrics, w_float(desc))
    return w_array_push(metrics, w_float(lead))
  ib = stack_alloc(32)
  __qm_ll_ct_img_bounds(__qm_text_sym(ct, wvalue_bits("CTLineGetImageBounds"), 72), line, 0, ib)
  __qm_cfrelease(line)
  ix = raw_load_f64(ib, 0)
  iy = raw_load_f64(ib, 8)
  iw = raw_load_f64(ib, 16)
  ih = raw_load_f64(ib, 24)
  # CTLineGetImageBounds has y up from baseline: top = -(iy + ih), bottom = -iy
  left = iw > ~0.0 ? ix : ~0.0
  right = iw > ~0.0 ? (ix + iw) : ~0.0
  top = ih > ~0.0 ? (~0.0 - (iy + ih)) : ~0.0
  bot = ih > ~0.0 ? (~0.0 - iy) : ~0.0
  a = w_array_new_empty()
  a = w_array_push(a, w_float(adv))
  a = w_array_push(a, w_float(asc))
  a = w_array_push(a, w_float(desc))
  a = w_array_push(a, w_float(lead))
  a = w_array_push(a, w_float(left))
  a = w_array_push(a, w_float(top))
  a = w_array_push(a, w_float(right))
  w_array_push(a, w_float(bot))

fn w_cg_text(hv, xv, yv, strv, anchorv, basev, fillv, fopv, strokev, sopv, opv) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_text")
  c = __cg_canvas_get(hv, wvalue_bits("text"))
  fc = stack_alloc(32)
  sc = stack_alloc(32)
  has_f = __cg_color(fillv, fc, wvalue_bits("fill"))
  has_s = __cg_color(strokev, sc, wvalue_bits("stroke"))
  fop = __qm_num_or(fopv, ~1.0, wvalue_bits("fill_opacity"))
  sop = __qm_num_or(sopv, ~1.0, wvalue_bits("stroke_opacity"))
  op = __qm_num_or(opv, ~1.0, wvalue_bits("opacity"))
  if has_f != 0
    raw_store_f64(fc, 24, raw_load_f64(fc, 24) * fop)
    if raw_load_f64(fc, 24) <= ~0.0
      has_f = 0
  if has_s != 0
    raw_store_f64(sc, 24, raw_load_f64(sc, 24) * sop)
    if raw_load_f64(sc, 24) <= ~0.0 || raw_load_f64(c, 192) <= ~0.0
      has_s = 0
  if (has_f == 0 && has_s == 0) || op <= ~0.0
    return 0
  line = __cg_make_ctline(c, strv)
  xy = stack_alloc(16)
  __cg_text_pos(line, __qm_num(xv, wvalue_bits("x")), __qm_num(yv, wvalue_bits("y")), anchorv, basev, xy)
  px = raw_load_f64(xy, 0)
  py = raw_load_f64(xy, 8)
  cg = __qm_cg()
  ct = __qm_ct()
  ctx = raw_load_u64(c, 8) ## i64
  group = (has_f != 0 && has_s != 0 && op < ~1.0) ? 1 : 0
  if group != 0
    w_cg_layer_begin(hv, w_float(op))
  elsif op < ~1.0
    if has_f != 0
      raw_store_f64(fc, 24, raw_load_f64(fc, 24) * op)
    if has_s != 0
      raw_store_f64(sc, 24, raw_load_f64(sc, 24) * op)
  # Text matrix scale(1, -1) flips glyphs right-side up in y-down user space!
  __qm_cg_mat_pass(__qm_text_sym(cg, wvalue_bits("CGContextSetTextMatrix"), 128), ctx, ~1.0, ~0.0, ~0.0, -~1.0, ~0.0, ~0.0)
  fp_mode = __qm_text_sym(cg, wvalue_bits("CGContextSetTextDrawingMode"), 136)
  fp_pos = __qm_text_sym(cg, wvalue_bits("CGContextSetTextPosition"), 144)
  fp_draw = __qm_text_sym(ct, wvalue_bits("CTLineDraw"), 80)
  # Paint-order: stroke under fill!
  if has_s != 0
    __cg_set_stroke(c, sc)
    ffi_call_2(fp_mode, ctx, 1) # kCGTextStroke = 1
    __qm_cg_2d(fp_pos, ctx, px, py)
    ffi_call_2(fp_draw, line, ctx)
  if has_f != 0
    __cg_set_fill(c, fc)
    ffi_call_2(fp_mode, ctx, 0) # kCGTextFill = 0
    __qm_cg_2d(fp_pos, ctx, px, py)
    ffi_call_2(fp_draw, line, ctx)
  if group != 0
    w_cg_layer_end(hv)
  __qm_cfrelease(line)
  0

fn w_cg_text_clip(hv, xv, yv, strv, anchorv, basev) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_text_clip")
  c = __cg_canvas_get(hv, wvalue_bits("text_clip"))
  line = __cg_make_ctline(c, strv)
  xy = stack_alloc(16)
  __cg_text_pos(line, __qm_num(xv, wvalue_bits("x")), __qm_num(yv, wvalue_bits("y")), anchorv, basev, xy)
  cg = __qm_cg()
  ct = __qm_ct()
  ctx = raw_load_u64(c, 8) ## i64
  __qm_cg_mat_pass(__qm_text_sym(cg, wvalue_bits("CGContextSetTextMatrix"), 128), ctx, ~1.0, ~0.0, ~0.0, -~1.0, ~0.0, ~0.0)
  ffi_call_2(__qm_text_sym(cg, wvalue_bits("CGContextSetTextDrawingMode"), 136), ctx, 7) # kCGTextClip = 7
  __qm_cg_2d(__qm_text_sym(cg, wvalue_bits("CGContextSetTextPosition"), 144), ctx, raw_load_f64(xy, 0), raw_load_f64(xy, 8))
  ffi_call_2(__qm_text_sym(ct, wvalue_bits("CTLineDraw"), 80), line, ctx)
  ffi_call_2(__qm_text_sym(cg, wvalue_bits("CGContextSetTextDrawingMode"), 136), ctx, 0)
  __qm_cfrelease(line)
  0

fn __cg_outline_cb(info_ptr, elem_ptr) (i64, i64) i64
  Tungsten.export!("__w_cg_outline_cb", "void(ptr,ptr)", keep: true)
  type_id = raw_load_i32(elem_ptr, 0) ## i64
  pts = raw_load_u64(elem_ptr, 8) ## i64
  sb = raw_load_u64(info_ptr, 0) ## i64
  if type_id == 0
    s = w_str_concat(wvalue_bits("M"), w_str_concat(w_float_to_s(raw_load_f64(pts, 0)), w_str_concat(wvalue_bits(" "), w_str_concat(w_float_to_s(raw_load_f64(pts, 8)), wvalue_bits(" ")))))
    raw_store_u64(info_ptr, 0, w_str_concat(sb, s) ## u64)
  elsif type_id == 1
    s = w_str_concat(wvalue_bits("L"), w_str_concat(w_float_to_s(raw_load_f64(pts, 0)), w_str_concat(wvalue_bits(" "), w_str_concat(w_float_to_s(raw_load_f64(pts, 8)), wvalue_bits(" ")))))
    raw_store_u64(info_ptr, 0, w_str_concat(sb, s) ## u64)
  elsif type_id == 2
    s = w_str_concat(wvalue_bits("Q"), w_str_concat(w_float_to_s(raw_load_f64(pts, 0)), w_str_concat(wvalue_bits(" "), w_str_concat(w_float_to_s(raw_load_f64(pts, 8)), w_str_concat(wvalue_bits(" "), w_str_concat(w_float_to_s(raw_load_f64(pts, 16)), w_str_concat(wvalue_bits(" "), w_str_concat(w_float_to_s(raw_load_f64(pts, 24)), wvalue_bits(" ")))))))))
    raw_store_u64(info_ptr, 0, w_str_concat(sb, s) ## u64)
  elsif type_id == 3
    s0 = w_str_concat(wvalue_bits("C"), w_str_concat(w_float_to_s(raw_load_f64(pts, 0)), w_str_concat(wvalue_bits(" "), w_str_concat(w_float_to_s(raw_load_f64(pts, 8)), wvalue_bits(" ")))))
    s1 = w_str_concat(w_float_to_s(raw_load_f64(pts, 16)), w_str_concat(wvalue_bits(" "), w_str_concat(w_float_to_s(raw_load_f64(pts, 24)), w_str_concat(wvalue_bits(" "), w_str_concat(w_float_to_s(raw_load_f64(pts, 32)), w_str_concat(wvalue_bits(" "), w_str_concat(w_float_to_s(raw_load_f64(pts, 40)), wvalue_bits(" "))))))))
    raw_store_u64(info_ptr, 0, w_str_concat(sb, w_str_concat(s0, s1)) ## u64)
  elsif type_id == 4
    raw_store_u64(info_ptr, 0, w_str_concat(sb, wvalue_bits("Z ")) ## u64)
  0

fn __cg_outline_cb_fp() () i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_cg_outline_cb to i64
      ret i64 %p
  IR

fn w_cg_font_shape(filev, textv, sizev) (i64, i64, i64) i64
  Tungsten.export!("w_cg_font_shape")
  __cg_require_macos()
  fb = stack_alloc(4096)
  if __qm_str_copy(filev, fb, 4096) <= 0
    w_raise(wvalue_bits("font path must be a string"))
  v = __rt_is_rope?(textv) != 0 ? w_rope_flatten(textv) : textv
  if __rt_is_string?(v) == 0
    w_raise(wvalue_bits("invalid caption string"))
  sc = stack_alloc(24)
  __rt_str_data_into(v, sc, sc + 8, sc + 16)
  tptr = raw_load_u64(sc, 8) ## i64
  tlen = raw_load_u64(sc, 16) ## i64
  sz = __qm_num(sizev, wvalue_bits("font size"))
  if !(sz > ~0.0) || sz > ~4096.0
    w_raise(wvalue_bits("invalid font size"))
  cf = __qm_cf()
  ct = __qm_ct()
  cg = __qm_cg()
  url = ffi_call_4(__qm_sym(cf, wvalue_bits("CFURLCreateFromFileSystemRepresentation")), 0, fb, strlen(fb), 0)
  descs = url != 0 ? ffi_call_1(__qm_sym(ct, wvalue_bits("CTFontManagerCreateFontDescriptorsFromURL")), url) : 0
  __qm_cfrelease(url)
  if descs == 0 || ffi_call_1(__qm_sym(cf, wvalue_bits("CFArrayGetCount")), descs) == 0
    __qm_cfrelease(descs)
    w_raise(wvalue_bits("cannot load exact font file"))
  desc0 = ffi_call_2(__qm_sym(cf, wvalue_bits("CFArrayGetValueAtIndex")), descs, 0)
  font = __qm_ct_font(__qm_sym(ct, wvalue_bits("CTFontCreateWithFontDescriptor")), desc0, sz, 0)
  __qm_cfrelease(descs)
  cfs = __qm_cfstr_bytes(tptr, tlen)
  ks = stack_alloc(8)
  vs = stack_alloc(8)
  raw_store_u64(ks, 0, __qm_const_ptr(ct, wvalue_bits("kCTFontAttributeName")) ## u64)
  raw_store_u64(vs, 0, font ## u64)
  attrs = ffi_call_6(__qm_sym(cf, wvalue_bits("CFDictionaryCreate")), 0, ks, vs, 1, __qm_sym(cf, wvalue_bits("kCFTypeDictionaryKeyCallBacks")), __qm_sym(cf, wvalue_bits("kCFTypeDictionaryValueCallBacks")))
  astr = ffi_call_3(__qm_sym(cf, wvalue_bits("CFAttributedStringCreate")), 0, cfs, attrs)
  line = ffi_call_1(__qm_sym(ct, wvalue_bits("CTLineCreateWithAttributedString")), astr)
  req_ps = ffi_call_1(__qm_sym(ct, wvalue_bits("CTFontCopyPostScriptName")), font)
  runs = ffi_call_1(__qm_sym(ct, wvalue_bits("CTLineGetGlyphRuns")), line)
  nruns = ffi_call_1(__qm_sym(cf, wvalue_bits("CFArrayGetCount")), runs)
  paths = w_array_new_empty()
  has_box = 0
  bx0 = ~0.0
  by0 = ~0.0
  bx1 = ~0.0
  by1 = ~0.0
  missing = 0
  r = 0
  while r < nruns
    run = ffi_call_2(__qm_sym(cf, wvalue_bits("CFArrayGetValueAtIndex")), runs, r)
    cnt = ffi_call_1(__qm_sym(ct, wvalue_bits("CTRunGetGlyphCount")), run)
    rattr = ffi_call_1(__qm_sym(ct, wvalue_bits("CTRunGetAttributes")), run)
    actual = ffi_call_2(__qm_sym(cf, wvalue_bits("CFDictionaryGetValue")), rattr, __qm_const_ptr(ct, wvalue_bits("kCTFontAttributeName")))
    act_ps = ffi_call_1(__qm_sym(ct, wvalue_bits("CTFontCopyPostScriptName")), actual)
    if ffi_call_i32_2(__qm_sym(cf, wvalue_bits("CFEqual")), act_ps, req_ps) == 0
      missing = 1
    __qm_cfrelease(act_ps)
    glyphs = raw_calloc(cnt > 0 ? cnt : 1, 2)
    pos = raw_calloc(cnt > 0 ? cnt : 1, 16)
    ffi_call_4(__qm_sym(ct, wvalue_bits("CTRunGetGlyphs")), run, 0, 0, glyphs)
    ffi_call_4(__qm_sym(ct, wvalue_bits("CTRunGetPositions")), run, 0, 0, pos)
    g = 0
    while g < cnt
      gl = raw_load_u16(glyphs, g * 2) ## i64
      if gl == 0
        missing = 1
      else
        tr = stack_alloc(48)
        raw_store_f64(tr, 0, ~1.0)
        raw_store_f64(tr, 8, ~0.0)
        raw_store_f64(tr, 16, ~0.0)
        raw_store_f64(tr, 24, -~1.0)
        raw_store_f64(tr, 32, raw_load_f64(pos, g * 16))
        raw_store_f64(tr, 40, ~0.0 - raw_load_f64(pos, g * 16 + 8))
        gp = ffi_call_3(__qm_sym(ct, wvalue_bits("CTFontCreatePathForGlyph")), actual, gl, tr)
        if gp != 0
          gb = stack_alloc(32)
          ffi_call_1i_ret_4d(__qm_sym(cg, wvalue_bits("CGPathGetPathBoundingBox")), gp, gb)
          gx = raw_load_f64(gb, 0)
          gy = raw_load_f64(gb, 8)
          gw = raw_load_f64(gb, 16)
          gh = raw_load_f64(gb, 24)
          if has_box == 0
            bx0 = gx
            by0 = gy
            bx1 = gx + gw
            by1 = gy + gh
            has_box = 1
          else
            if gx < bx0
              bx0 = gx
            if gy < by0
              by0 = gy
            if gx + gw > bx1
              bx1 = gx + gw
            if gy + gh > by1
              by1 = gy + gh
          info = stack_alloc(8)
          raw_store_u64(info, 0, wvalue_bits("") ## u64)
          ffi_call_3(__qm_sym(cg, wvalue_bits("CGPathApply")), gp, info, __cg_outline_cb_fp())
          paths = w_array_push(paths, raw_load_u64(info, 0) ## i64)
          __qm_cfrelease(gp)
      g += 1
    raw_free(glyphs)
    raw_free(pos)
    r += 1
  adv = __qm_ct_typo(__qm_sym(ct, wvalue_bits("CTLineGetTypographicBounds")), line, 0, 0, 0)
  __qm_cfrelease(req_ps)
  __qm_cfrelease(line)
  __qm_cfrelease(astr)
  __qm_cfrelease(attrs)
  __qm_cfrelease(cfs)
  __qm_cfrelease(font)
  if missing != 0
    w_raise(wvalue_bits("caption contains missing glyphs or requires a fallback font"))
  barr = w_array_new_empty()
  barr = w_array_push(barr, w_float(bx0))
  barr = w_array_push(barr, w_float(by0))
  barr = w_array_push(barr, w_float(bx1 - bx0))
  barr = w_array_push(barr, w_float(by1 - by0))
  res = w_array_new_empty()
  res = w_array_push(res, w_float(adv))
  res = w_array_push(res, barr)
  w_array_push(res, paths)

fn w_cg_glyphs(hv, cpsv, xyv, countv, famv, sizev, fillv) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_glyphs")
  c = __cg_canvas_get(hv, wvalue_bits("glyphs"))
  if !__wv_is_array?(cpsv) || !__wv_is_array?(xyv)
    w_raise(wvalue_bits("Canvas.glyphs: cps and xy must be Arrays"))
  ca = WArrayMetaView.at(__wv_arr_ptr(cpsv))
  xa = WArrayMetaView.at(__wv_arr_ptr(xyv))
  cnt = countv == 0 ? (ca$size ## i64) : __qm_int(countv, ca$size ## i64, wvalue_bits("count"))
  if cnt > (ca$size ## i64)
    cnt = ca$size ## i64
  if cnt > (xa$size ## i64) / 2
    cnt = (xa$size ## i64) / 2
  if cnt <= 0
    return 1
  fc = stack_alloc(32)
  if __cg_color(fillv, fc, wvalue_bits("fill")) == 0 || raw_load_f64(fc, 24) <= ~0.0
    return 1
  font = raw_load_u64(c, 168) ## i64
  rel_font = 0
  if famv != 0 || sizev != 0
    sz = __qm_num_or(sizev, raw_load_f64(c, 176), wvalue_bits("size"))
    font = __cg_font_lookup(famv != 0 ? famv : wvalue_bits("Bravura"), ~400.0, 0, sz)
    rel_font = 1
  ct = __qm_ct()
  cg = __qm_cg()
  fp_map = __qm_sym(ct, wvalue_bits("CTFontGetGlyphsForCharacters"))
  glyphs = raw_calloc(cnt, 2)
  pts = raw_calloc(cnt, 16)
  uc = stack_alloc(8)
  gg = stack_alloc(8)
  out_n = 0
  i = 0
  while i < cnt
    cp = __qm_int(w_array_get_i64(cpsv, i), 0, wvalue_bits("cp"))
    g = 0
    if cp >= 0 && cp <= 0xFFFF
      raw_store_u16(uc, 0, cp ## u16)
      raw_store_u16(gg, 0, 0)
      ffi_call_4(fp_map, font, uc, gg, 1)
      g = raw_load_u16(gg, 0) ## i64
    elsif cp > 0xFFFF && cp <= 0x10FFFF
      v = cp - 0x10000
      raw_store_u16(uc, 0, (0xD800 | (v >> 10)) ## u16)
      raw_store_u16(uc, 2, (0xDC00 | (v & 0x3FF)) ## u16)
      raw_store_u32(gg, 0, 0)
      ffi_call_4(fp_map, font, uc, gg, 2)
      g = raw_load_u16(gg, 0) ## i64
    if g != 0
      ux = __qm_num(w_array_get_i64(xyv, i * 2), wvalue_bits("x"))
      uy = __qm_num(w_array_get_i64(xyv, i * 2 + 1), wvalue_bits("y"))
      raw_store_u16(glyphs, out_n * 2, g ## u16)
      raw_store_f64(pts, out_n * 16, ux)
      raw_store_f64(pts, out_n * 16 + 8, ~0.0 - uy)
      out_n += 1
    i += 1
  if out_n > 0
    ctx = raw_load_u64(c, 8) ## i64
    __cg_set_fill(c, fc)
    ffi_call_2(__qm_text_sym(cg, wvalue_bits("CGContextSetTextDrawingMode"), 136), ctx, 0)
    __qm_cg_mat_pass(__qm_text_sym(cg, wvalue_bits("CGContextSetTextMatrix"), 128), ctx, ~1.0, ~0.0, ~0.0, -~1.0, ~0.0, ~0.0)
    ffi_call_5(__qm_sym(ct, wvalue_bits("CTFontDrawGlyphs")), font, glyphs, pts, out_n, ctx)
  raw_free(glyphs)
  raw_free(pts)
  if rel_font != 0
    __qm_cfrelease(font)
  out_n > 0 ? 2 : 1

# ---- ImageIO Decode/Encode, Image Cache & Pixel Access ----
# CGImageEntry (80B):
#   [0]  u32 gen, [4] i32 cached_by_path
#   [8]  u64 cgimg (CGImageRef)
#   [16] u64 width, [24] u64 height
#   [32] u64 path_cstr (strdup or 0)
#   [40] u64 mtime_ns, [48] u64 file_size
#   [56] i64 space_wv
#   [64] u64 byte_est
#   [72] i64 last use (CLOCK_UPTIME_RAW ns): set when registered and on each load_image cache hit

# Decoded pixels the path cache may hold before it drops its least recently used path images:
# 4 GiB, as the C runtime's g_image_budget did (the port to Tungsten had lost that, so a program
# loading frame after frame, e.g. studio's render workers, filled all 4096 slots and failed).
fn __cg_img_budget() () i64
  Tungsten.alwaysinline!
  4_294_967_296

# CLOCK_UPTIME_RAW in ns, for the entries' last-use stamps (the same clock as __qm_now_ns, which
# is defined further down this file).
fn __cg_img_now() () i64
  ll <<~IR
    entry:
      %ts = alloca [2 x i64], align 8
      %r = call i32 @clock_gettime(i32 8, ptr %ts)
      %s = load i64, ptr %ts, align 8
      %np = getelementptr inbounds [2 x i64], ptr %ts, i64 0, i64 1
      %ns = load i64, ptr %np, align 8
      %m = mul i64 %s, 1000000000
      %t = add i64 %m, %ns
      ret i64 %t
  IR

# Drop entry `i` from the table (reg_lock held).
fn __cg_img_drop_locked(st, arr, i) (i64, i64, i64) i64
  e = raw_load_u64(arr, i * 8) ## i64
  __qm_atomic_store_i64(arr + i * 8, 0)
  raw_store_u64(st, 232, raw_load_u64(st, 232) - 1)
  raw_store_u64(st, 240, raw_load_u64(st, 240) - raw_load_u64(e, 64))
  __qm_cfrelease(raw_load_u64(e, 8) ## i64)
  if raw_load_u64(e, 32) != 0
    raw_free(raw_load_u64(e, 32) ## i64)
  raw_free(e)
  0

# The least recently used path-cached image other than `keep`, or -1 (reg_lock held). Only images
# loaded by path are dropped: Canvas.load_image decodes the file again, while a snapshot or an image
# made from pixels has no source to come back from. A dropped image's handle goes stale.
fn __cg_img_lru_path_locked(arr, keep) (i64, i64) i64
  best = -1
  best_t = 0
  i = 0
  while i < 4096
    e = raw_load_u64(arr, i * 8) ## i64
    if i != keep && e != 0 && raw_load_i32(e, 4) != 0
      t = raw_load_i64(e, 72)
      if best < 0 || t < best_t
        best = i
        best_t = t
    i += 1
  best

fn __cg_img_register(cgimg, w, h, path_cstr, mtime_ns, fsize, space_wv) (i64, i64, i64, i64, i64, i64, i64) i64
  st = __qm_init()
  mtx = raw_load_u64(st, 176) ## i64
  pthread_mutex_lock(mtx)
  arr = raw_load_u64(st, 216) ## i64
  gens = raw_load_u64(st, 224) ## i64
  slot = -1
  i = 0
  while i < 4096
    if raw_load_u64(arr, i * 8) == 0
      slot = i
      break
    i += 1
  if slot < 0
    # Every slot taken: make room by dropping the least recently used path image.
    slot = __cg_img_lru_path_locked(arr, -1)
    if slot >= 0
      __cg_img_drop_locked(st, arr, slot)
  if slot < 0
    pthread_mutex_unlock(mtx)
    __qm_cfrelease(cgimg)
    w_raise(wvalue_bits("Canvas: image cache full (4096)"))
  e = raw_calloc(1, 80)
  gen = (raw_load_u32(gens, slot * 4) + 1) & 0x7FFF_FFFF
  if gen == 0
    gen = 1
  raw_store_u32(gens, slot * 4, gen)
  raw_store_u32(e, 0, gen)
  raw_store_u32(e, 4, path_cstr != 0 ? 1 : 0)
  raw_store_u64(e, 8, cgimg ## u64)
  raw_store_u64(e, 16, w ## u64)
  raw_store_u64(e, 24, h ## u64)
  raw_store_u64(e, 32, (path_cstr != 0 ? strdup(path_cstr) : 0) ## u64)
  raw_store_u64(e, 40, mtime_ns ## u64)
  raw_store_u64(e, 48, fsize ## u64)
  raw_store_u64(e, 56, space_wv ## u64)
  best = w * h * 4
  raw_store_u64(e, 64, best ## u64)
  raw_store_u64(e, 72, __cg_img_now() ## u64)
  __qm_atomic_store_i64(arr + slot * 8, e)
  raw_store_u64(st, 232, raw_load_u64(st, 232) + 1)
  raw_store_u64(st, 240, raw_load_u64(st, 240) + (best ## u64))
  # Over budget: drop least recently used path images (never this one) until under it.
  while (raw_load_u64(st, 240) ## i64) > __cg_img_budget()
    victim = __cg_img_lru_path_locked(arr, slot)
    if victim < 0
      break
    __cg_img_drop_locked(st, arr, victim)
  pthread_mutex_unlock(mtx)
  __wv_box_int(((gen ## i64) << 16) | (slot + 1))

fn __cg_img_get(ihv, fn_wv) (i64, i64) i64
  __cg_require_macos()
  if !__wv_is_int?(ihv)
    w_raise(w_str_concat(wvalue_bits("Canvas."), w_str_concat(fn_wv, wvalue_bits(": not an image handle"))))
  h = __wv_as_int(ihv)
  slot = (h & 0xFFFF) - 1
  gen = (h >> 16) & 0xFFFF_FFFF
  if slot < 0 || slot >= 4096
    w_raise(w_str_concat(wvalue_bits("Canvas."), w_str_concat(fn_wv, wvalue_bits(": not an image handle"))))
  st = __qm_init()
  arr = raw_load_u64(st, 216) ## i64
  e = __qm_atomic_load_i64(arr + slot * 8)
  if e == 0 || (raw_load_u32(e, 0) ## i64) != gen
    w_raise(w_str_concat(wvalue_bits("Canvas."), w_str_concat(fn_wv, wvalue_bits(": the image has been released"))))
  # A use keeps the image recent, so the budget drops images nobody draws (a still drawn on every
  # frame stays; frames drawn once go).
  raw_store_u64(e, 72, __cg_img_now() ## u64)
  e

fn w_cg_image_load(pathv) (i64) i64
  Tungsten.export!("w_cg_image_load")
  __cg_require_macos()
  pb = stack_alloc(4096)
  if __qm_str_copy(pathv, pb, 4096) <= 0
    w_raise(wvalue_bits("Canvas.load_image: path must be a non-empty String"))
  st_buf = stack_alloc(256)
  fp_stat = __rt_dlsym_default(__qm_cstr(wvalue_bits("stat")))
  if ffi_call_i32_2(fp_stat, pb, st_buf) != 0
    w_raise(w_str_concat(wvalue_bits("Canvas.load_image: cannot read "), w_string(pb)))
  # On arm64 macOS struct stat: st_mtimespec at offset 48 (tv_sec i64, tv_nsec i64), st_size at offset 96
  mtime_ns = raw_load_i64(st_buf, 48) * 1000000000 + raw_load_i64(st_buf, 56)
  fsize = raw_load_i64(st_buf, 96)
  st = __qm_init()
  mtx = raw_load_u64(st, 176) ## i64
  pthread_mutex_lock(mtx)
  arr = raw_load_u64(st, 216) ## i64
  i = 0
  while i < 4096
    e = raw_load_u64(arr, i * 8) ## i64
    if e != 0 && raw_load_u64(e, 32) != 0
      if strcmp(raw_load_u64(e, 32) ## i64, pb) == 0 && (raw_load_u64(e, 40) ## i64) == mtime_ns && (raw_load_u64(e, 48) ## i64) == fsize
        gen = raw_load_u32(e, 0) ## i64
        raw_store_u64(e, 72, __cg_img_now() ## u64)
        pthread_mutex_unlock(mtx)
        return __wv_box_int((gen << 16) | (i + 1))
    i += 1
  pthread_mutex_unlock(mtx)
  cf = __qm_cf()
  iio = __qm_iio()
  cg = __qm_cg()
  url = ffi_call_4(__qm_sym(cf, wvalue_bits("CFURLCreateFromFileSystemRepresentation")), 0, pb, strlen(pb), 0)
  src = url != 0 ? ffi_call_2(__qm_sym(iio, wvalue_bits("CGImageSourceCreateWithURL")), url, 0) : 0
  __qm_cfrelease(url)
  if src == 0
    w_raise(w_str_concat(wvalue_bits("Canvas.load_image: cannot read "), w_string(pb)))
  cgimg = ffi_call_3(__qm_sym(iio, wvalue_bits("CGImageSourceCreateImageAtIndex")), src, 0, 0)
  __qm_cfrelease(src)
  if cgimg == 0
    w_raise(w_str_concat(wvalue_bits("Canvas.load_image: cannot decode "), w_string(pb)))
  w = ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetWidth")), cgimg)
  h = ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetHeight")), cgimg)
  sp_wv = __cg_selector_for_cs(ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetColorSpace")), cgimg))
  __cg_img_register(cgimg, w, h, pb, mtime_ns, fsize, sp_wv)

fn w_cg_image_load_data(bytesv) (i64) i64
  Tungsten.export!("w_cg_image_load_data")
  __cg_require_macos()
  ptr = 0 ## i64
  len = 0 ## i64
  if __wv_is_array?(bytesv)
    am = WArrayMetaView.at(__wv_arr_ptr(bytesv))
    if (am$ebits ## i64) != 8
      w_raise(wvalue_bits("Canvas.load_image_data: expected ByteArray or String"))
    ptr = (am$slots ## i64) + (am$start ## i64)
    len = am$size ## i64
  elsif __qm_is_text(bytesv) != 0
    v = __rt_is_rope?(bytesv) != 0 ? w_rope_flatten(bytesv) : bytesv
    sc = stack_alloc(24)
    __rt_str_data_into(v, sc, sc + 8, sc + 16)
    ptr = raw_load_u64(sc, 8) ## i64
    len = raw_load_u64(sc, 16) ## i64
  else
    w_raise(wvalue_bits("Canvas.load_image_data: expected ByteArray or String"))
  if len <= 0
    w_raise(wvalue_bits("Canvas.load_image_data: empty data"))
  cf = __qm_cf()
  iio = __qm_iio()
  cg = __qm_cg()
  cfd = ffi_call_3(__qm_sym(cf, wvalue_bits("CFDataCreate")), 0, ptr, len)
  src = cfd != 0 ? ffi_call_2(__qm_sym(iio, wvalue_bits("CGImageSourceCreateWithData")), cfd, 0) : 0
  __qm_cfrelease(cfd)
  if src == 0
    w_raise(wvalue_bits("Canvas.load_image_data: cannot decode image data"))
  cgimg = ffi_call_3(__qm_sym(iio, wvalue_bits("CGImageSourceCreateImageAtIndex")), src, 0, 0)
  __qm_cfrelease(src)
  if cgimg == 0
    w_raise(wvalue_bits("Canvas.load_image_data: cannot decode image data"))
  w = ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetWidth")), cgimg)
  h = ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetHeight")), cgimg)
  sp_wv = __cg_selector_for_cs(ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetColorSpace")), cgimg))
  __cg_img_register(cgimg, w, h, 0, 0, 0, sp_wv)

fn w_cg_image_from_canvas(hv) (i64) i64
  Tungsten.export!("w_cg_image_from_canvas")
  c = __cg_canvas_get(hv, wvalue_bits("snapshot"))
  cg = __qm_cg()
  cgimg = ffi_call_1(__qm_sym(cg, wvalue_bits("CGBitmapContextCreateImage")), raw_load_u64(c, 8) ## i64)
  if cgimg == 0
    w_raise(wvalue_bits("Canvas.snapshot: failed"))
  __cg_img_register(cgimg, raw_load_u64(c, 56) ## i64, raw_load_u64(c, 64) ## i64, 0, 0, 0, __cg_space_name_wv(raw_load_i32(c, 4) ## i64))

fn __cg_img_from_rgba_common(rgbav, wv, hv, spacev, premul, opaque_hint) (i64, i64, i64, i64, i64, i64) i64
  __cg_require_macos()
  w = __qm_int(wv, 0, wvalue_bits("width"))
  h = __qm_int(hv, 0, wvalue_bits("height"))
  if w <= 0 || h <= 0 || w > 32768 || h > 32768
    w_raise(wvalue_bits("Canvas.image_from_rgba: bad size"))
  need = w * h * 4
  src = 0 ## i64
  if __wv_is_int?(rgbav)
    src = __wv_as_int(rgbav)
    if src == 0
      w_raise(wvalue_bits("Canvas.image_from_rgba: null pointer"))
  elsif __wv_is_array?(rgbav)
    am = WArrayMetaView.at(__wv_arr_ptr(rgbav))
    if (am$ebits ## i64) != 8
      w_raise(wvalue_bits("Canvas.image_from_rgba: expected ByteArray"))
    have = am$size ## i64
    if have < need
      w_raise(w_str_concat(wvalue_bits("Canvas.image_from_rgba: short buffer (have "), w_str_concat(w_int_to_s_fast(have), w_str_concat(wvalue_bits(", need "), w_str_concat(w_int_to_s_fast(need), wvalue_bits(")"))))))
    src = (am$slots ## i64) + (am$start ## i64)
  else
    w_raise(wvalue_bits("Canvas.image_from_rgba: expected ByteArray or pointer"))
  si = 0
  if spacev != 0
    sb = stack_alloc(48)
    if __qm_str_copy(spacev, sb, 48) < 0
      w_raise(wvalue_bits("Canvas.image_from_rgba: space must be a String"))
    si = __cg_space_index(sb)
    if si < 0
      w_raise(wvalue_bits("Canvas.image_from_rgba: unknown colour space"))
  # Copy into CFData; if straight alpha (`premul == 0`), keep straight RGBA (`kCGImageAlphaLast = 3 | ByteOrder32Big = 16384` -> 16387)!
  # Wait: CoreGraphics CGImageCreate supports kCGImageAlphaLast (3) directly so straight-alpha pixels round-trip losslessly in img.bytes!
  cf = __qm_cf()
  cg = __qm_cg()
  cfd = ffi_call_3(__qm_sym(cf, wvalue_bits("CFDataCreate")), 0, src, need)
  prov = ffi_call_1(__qm_sym(cg, wvalue_bits("CGDataProviderCreateWithCFData")), cfd)
  __qm_cfrelease(cfd)
  cs = __cg_create_colorspace(si)
  binfo = 16384 | (opaque_hint != 0 ? 5 : (premul != 0 ? 1 : 3))
  cgimg = ffi_call_11(__qm_sym(cg, wvalue_bits("CGImageCreate")), w, h, 8, 32, w * 4, cs, binfo, prov, 0, 1, 0)
  __qm_cfrelease(cs)
  __qm_cfrelease(prov)
  if cgimg == 0
    w_raise(wvalue_bits("Canvas.image_from_rgba: CGImageCreate failed"))
  __cg_img_register(cgimg, w, h, 0, 0, 0, __cg_space_name_wv(si))

fn w_cg_image_from_rgba(rgbav, wv, hv) (i64, i64, i64) i64
  Tungsten.export!("w_cg_image_from_rgba")
  __cg_img_from_rgba_common(rgbav, wv, hv, 0, 0, 0)

fn w_cg_image_from_rgba_space(rgbav, wv, hv, spacev) (i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_image_from_rgba_space")
  __cg_img_from_rgba_common(rgbav, wv, hv, spacev, 0, 0)

fn w_cg_image_from_premultiplied(rgbav, wv, hv, opaquev) (i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_image_from_premultiplied")
  __cg_img_from_rgba_common(rgbav, wv, hv, 0, 1, __qm_truthy(opaquev))

fn w_cg_image_info(ihv, keyv) (i64, i64) i64
  Tungsten.export!("w_cg_image_info")
  e = __cg_img_get(ihv, wvalue_bits("image_info"))
  kb = stack_alloc(32)
  __qm_str_copy(keyv, kb, 32)
  if __qm_cstr_eq_wv_ci(kb, wvalue_bits("width")) != 0
    return __wv_box_int(raw_load_u64(e, 16) ## i64)
  if __qm_cstr_eq_wv_ci(kb, wvalue_bits("height")) != 0
    return __wv_box_int(raw_load_u64(e, 24) ## i64)
  if __qm_cstr_eq_wv_ci(kb, wvalue_bits("space")) != 0
    return raw_load_u64(e, 56) ## i64
  0

fn __cg_unpremul8(buf, npix) (i64, i64) i64
  i = 0
  while i < npix
    o = i * 4
    a = raw_load_u8(buf, o + 3) ## i64
    if a > 0 && a < 255
      r = ((raw_load_u8(buf, o) ## i64) * 255 + a / 2) / a
      g = ((raw_load_u8(buf, o + 1) ## i64) * 255 + a / 2) / a
      b = ((raw_load_u8(buf, o + 2) ## i64) * 255 + a / 2) / a
      raw_store_u8(buf, o, (r > 255 ? 255 : r) ## u8)
      raw_store_u8(buf, o + 1, (g > 255 ? 255 : g) ## u8)
      raw_store_u8(buf, o + 2, (b > 255 ? 255 : b) ## u8)
    i += 1
  0

fn w_cg_image_bytes(ihv) (i64) i64
  Tungsten.export!("w_cg_image_bytes")
  e = __cg_img_get(ihv, wvalue_bits("image_bytes"))
  cgimg = raw_load_u64(e, 8) ## i64
  w = raw_load_u64(e, 16) ## i64
  h = raw_load_u64(e, 24) ## i64
  cg = __qm_cg()
  cf = __qm_cf()
  # Fast lossless path when CGImage is already 8bpc 32bpp straight RGBA (e.g. image_from_rgba)
  bpc = ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetBitsPerComponent")), cgimg)
  bpp = ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetBitsPerPixel")), cgimg)
  bpr = ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetBytesPerRow")), cgimg)
  ainfo = ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetAlphaInfo")), cgimg) & 31
  if bpc == 8 && bpp == 32 && bpr == w * 4 && ainfo == 3
    prov = ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetDataProvider")), cgimg)
    cfd = prov != 0 ? ffi_call_1(__qm_sym(cg, wvalue_bits("CGDataProviderCopyData")), prov) : 0
    if cfd != 0
      dlen = ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetLength")), cfd)
      dptr = ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetBytePtr")), cfd)
      if dlen >= w * h * 4 && dptr != 0
        out = w_bytes_from_data(dptr, w * h * 4)
        __qm_cfrelease(cfd)
        return out
      __qm_cfrelease(cfd)
  # General path: render into a temporary RGBA8 context in the image's own colour space
  cs = ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetColorSpace")), cgimg)
  rel_cs = 0
  if cs == 0
    cs = __cg_srgb_cs()
  out = w_bytes_new(w * h * 4)
  am = WArrayMetaView.at(__wv_arr_ptr(out))
  buf = am$slots ## i64
  raw_memset(buf, 0, w * h * 4)
  ctx = ffi_call_7(__qm_sym(cg, wvalue_bits("CGBitmapContextCreate")), buf, w, h, 8, w * 4, cs, 16385)
  __qm_cg_draw_img(__qm_sym(cg, wvalue_bits("CGContextDrawImage")), ctx, ~0.0, ~0.0, w ## f64, h ## f64, cgimg)
  __qm_cfrelease(ctx)
  __cg_unpremul8(buf, w * h)
  out

fn w_cg_image_rgb(ihv, bgv) (i64, i64) i64
  Tungsten.export!("w_cg_image_rgb")
  e = __cg_img_get(ihv, wvalue_bits("image_rgb"))
  w = raw_load_u64(e, 16) ## i64
  h = raw_load_u64(e, 24) ## i64
  rgba_wv = w_cg_image_bytes(ihv)
  am = WArrayMetaView.at(__wv_arr_ptr(rgba_wv))
  src = am$slots ## i64
  bg = __wv_is_int?(bgv) ? __wv_as_int(bgv) : 0xFFFFFF
  br = (bg >> 16) & 255
  bg_g = (bg >> 8) & 255
  bb = bg & 255
  out = w_bytes_new(w * h * 3)
  om = WArrayMetaView.at(__wv_arr_ptr(out))
  dst = om$slots ## i64
  n = w * h
  i = 0
  while i < n
    a = raw_load_u8(src, i * 4 + 3) ## i64
    raw_store_u8(dst, i * 3, (((raw_load_u8(src, i * 4) ## i64) * a + br * (255 - a) + 127) / 255) ## u8)
    raw_store_u8(dst, i * 3 + 1, (((raw_load_u8(src, i * 4 + 1) ## i64) * a + bg_g * (255 - a) + 127) / 255) ## u8)
    raw_store_u8(dst, i * 3 + 2, (((raw_load_u8(src, i * 4 + 2) ## i64) * a + bb * (255 - a) + 127) / 255) ## u8)
    i += 1
  out

fn w_cg_image_draw(hv, ihv, xv, yv, wv, hgtv, fitv, alignv, opv, qualv, sxv, syv, swv, shv) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_image_draw")
  c = __cg_canvas_get(hv, wvalue_bits("image"))
  e = __cg_img_get(ihv, wvalue_bits("image"))
  cg = __qm_cg()
  cgimg = raw_load_u64(e, 8) ## i64
  rel_img = 0
  iw = (raw_load_u64(e, 16) ## i64) ## f64
  ih = (raw_load_u64(e, 24) ## i64) ## f64
  if sxv != 0 || syv != 0 || swv != 0 || shv != 0
    csx = __qm_num_or(sxv, ~0.0, wvalue_bits("sx"))
    csy = __qm_num_or(syv, ~0.0, wvalue_bits("sy"))
    csw = __qm_num_or(swv, iw, wvalue_bits("sw"))
    csh = __qm_num_or(shv, ih, wvalue_bits("sh"))
    # CGImageCreateWithImageInRect takes top-left pixel rect
    fp_crop = __qm_sym(cg, wvalue_bits("CGImageCreateWithImageInRect"))
    # Call (ptr, double, double, double, double) -> ptr
    cgimg = __qm_ll_crop_img(fp_crop, cgimg, raw_f64_to_bits(csx) ## i64, raw_f64_to_bits(csy) ## i64, raw_f64_to_bits(csw) ## i64, raw_f64_to_bits(csh) ## i64)
    if cgimg == 0
      return 0
    rel_img = 1
    iw = (ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetWidth")), cgimg)) ## f64
    ih = (ffi_call_1(__qm_sym(cg, wvalue_bits("CGImageGetHeight")), cgimg)) ## f64
  # Unmanaged canvas: retag image into canvas space if different so pixels draw as code values
  if raw_load_i32(c, 80) == 0
    can_cs = raw_load_u64(c, 16) ## i64
    retagged = ffi_call_2(__qm_sym(cg, wvalue_bits("CGImageCreateCopyWithColorSpace")), cgimg, can_cs)
    if retagged != 0
      if rel_img != 0
        __qm_cfrelease(cgimg)
      cgimg = retagged
      rel_img = 1
  x = __qm_num(xv, wvalue_bits("x"))
  y = __qm_num(yv, wvalue_bits("y"))
  w = __qm_num_or(wv, iw, wvalue_bits("w"))
  h = __qm_num_or(hgtv, ih, wvalue_bits("h"))
  if w <= ~0.0 || h <= ~0.0 || iw <= ~0.0 || ih <= ~0.0
    if rel_img != 0
      __qm_cfrelease(cgimg)
    return 0
  op = __qm_num_or(opv, ~1.0, wvalue_bits("opacity"))
  if op <= ~0.0
    if rel_img != 0
      __qm_cfrelease(cgimg)
    return 0
  fit_mode = 0 # 0 meet, 1 slice, 2 fill
  fb = stack_alloc(24)
  if fitv != 0 && __qm_str_copy(fitv, fb, 24) >= 0
    if __qm_cstr_eq_wv_ci(fb, wvalue_bits("slice")) != 0 || __qm_cstr_eq_wv_ci(fb, wvalue_bits("cover")) != 0
      fit_mode = 1
    elsif __qm_cstr_eq_wv_ci(fb, wvalue_bits("fill")) != 0 || __qm_cstr_eq_wv_ci(fb, wvalue_bits("none")) != 0 || __qm_cstr_eq_wv_ci(fb, wvalue_bits("stretch")) != 0
      fit_mode = 2
  ax = ~0.5
  ay = ~0.5
  alb = stack_alloc(32)
  if alignv != 0 && __qm_str_copy(alignv, alb, 32) >= 0
    if __qm_cstr_starts_ci(alb, wvalue_bits("xmin")) != 0
      ax = ~0.0
    elsif __qm_cstr_starts_ci(alb, wvalue_bits("xmax")) != 0
      ax = ~1.0
    if __qm_cstr_starts_ci(alb + 4, wvalue_bits("ymin")) != 0
      ay = ~0.0
    elsif __qm_cstr_starts_ci(alb + 4, wvalue_bits("ymax")) != 0
      ay = ~1.0
  dx = x
  dy = y
  dw = w
  dh = h
  if fit_mode != 2
    sx_r = w / iw
    sy_r = h / ih
    sc_r = fit_mode == 0 ? (sx_r < sy_r ? sx_r : sy_r) : (sx_r > sy_r ? sx_r : sy_r)
    dw = iw * sc_r
    dh = ih * sc_r
    dx = x + (w - dw) * ax
    dy = y + (h - dh) * ay
  ctx = raw_load_u64(c, 8) ## i64
  ffi_call_1(__qm_sym(cg, wvalue_bits("CGContextSaveGState")), ctx)
  if fit_mode == 1
    __qm_cg_rect(__qm_sym(cg, wvalue_bits("CGContextClipToRect")), ctx, x, y, w, h)
  if op < ~1.0
    __qm_cg_1d(__qm_sym(cg, wvalue_bits("CGContextSetAlpha")), ctx, raw_load_f64(c, 200) * op)
  if qualv != 0
    qb = stack_alloc(24)
    if __qm_str_copy(qualv, qb, 24) >= 0
      q = 3
      if __qm_cstr_eq_wv_ci(qb, wvalue_bits("none")) != 0 || __qm_cstr_eq_wv_ci(qb, wvalue_bits("nearest")) != 0
        q = 1
      elsif __qm_cstr_eq_wv_ci(qb, wvalue_bits("low")) != 0
        q = 2
      elsif __qm_cstr_eq_wv_ci(qb, wvalue_bits("medium")) != 0
        q = 4
      ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetInterpolationQuality")), ctx, q)
  # Flip vertically around [dy, dy + dh] so CGContextDrawImage draws upright in y-down user space!
  __qm_cg_2d(__qm_sym(cg, wvalue_bits("CGContextTranslateCTM")), ctx, dx, dy + dh)
  __qm_cg_2d(__qm_sym(cg, wvalue_bits("CGContextScaleCTM")), ctx, ~1.0, -~1.0)
  __qm_cg_draw_img(__qm_sym(cg, wvalue_bits("CGContextDrawImage")), ctx, ~0.0, ~0.0, dw, dh, cgimg)
  ffi_call_1(__qm_sym(cg, wvalue_bits("CGContextRestoreGState")), ctx)
  if rel_img != 0
    __qm_cfrelease(cgimg)
  0

fn __qm_ll_crop_img(fp, img_i, x_b, y_b, w_b, h_b) (i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %img = inttoptr i64 %img_i to ptr
    %x = bitcast i64 %x_b to double
    %y = bitcast i64 %y_b to double
    %w = bitcast i64 %w_b to double
    %h = bitcast i64 %h_b to double
    %r = call ptr %fn(ptr %img, double %x, double %y, double %w, double %h)
    %ri = ptrtoint ptr %r to i64
    ret i64 %ri
  IR

fn w_cg_image_release(ihv) (i64) i64
  Tungsten.export!("w_cg_image_release")
  __cg_require_macos()
  if !__wv_is_int?(ihv)
    return 0
  h = __wv_as_int(ihv)
  slot = (h & 0xFFFF) - 1
  gen = (h >> 16) & 0xFFFF_FFFF
  if slot < 0 || slot >= 4096
    return 0
  st = __qm_init()
  mtx = raw_load_u64(st, 176) ## i64
  pthread_mutex_lock(mtx)
  arr = raw_load_u64(st, 216) ## i64
  e = raw_load_u64(arr, slot * 8) ## i64
  if e == 0 || (raw_load_u32(e, 0) ## i64) != gen
    pthread_mutex_unlock(mtx)
    return 0
  __qm_atomic_store_i64(arr + slot * 8, 0)
  raw_store_u64(st, 232, raw_load_u64(st, 232) - 1)
  raw_store_u64(st, 240, raw_load_u64(st, 240) - raw_load_u64(e, 64))
  pthread_mutex_unlock(mtx)
  __qm_cfrelease(raw_load_u64(e, 8) ## i64)
  if raw_load_u64(e, 32) != 0
    raw_free(raw_load_u64(e, 32) ## i64)
  raw_free(e)
  0

fn w_cg_image_purge() () i64
  Tungsten.export!("w_cg_image_purge")
  __cg_require_macos()
  st = __qm_init()
  mtx = raw_load_u64(st, 176) ## i64
  pthread_mutex_lock(mtx)
  arr = raw_load_u64(st, 216) ## i64
  purged = 0
  i = 0
  while i < 4096
    e = raw_load_u64(arr, i * 8) ## i64
    if e != 0 && raw_load_i32(e, 4) != 0
      __qm_atomic_store_i64(arr + i * 8, 0)
      raw_store_u64(st, 232, raw_load_u64(st, 232) - 1)
      raw_store_u64(st, 240, raw_load_u64(st, 240) - raw_load_u64(e, 64))
      __qm_cfrelease(raw_load_u64(e, 8) ## i64)
      if raw_load_u64(e, 32) != 0
        raw_free(raw_load_u64(e, 32) ## i64)
      raw_free(e)
      purged += 1
    i += 1
  pthread_mutex_unlock(mtx)
  __wv_box_int(purged)

# ---- Clear, Pixel, Bytes, Raster, Data Pointer, Write & Encode ----

fn __cg_read_px_f64(c, px, py, out4d) (i64, i64, i64, i64) i64
  row = (raw_load_u64(c, 32) ## i64) + py * (raw_load_u64(c, 48) ## i64)
  bpc = raw_load_i32(c, 72) ## i64
  fl = raw_load_i32(c, 76) ## i64
  if bpc == 8
    o = px * 4
    raw_store_f64(out4d, 0, (raw_load_u8(row, o) ## f64) / ~255.0)
    raw_store_f64(out4d, 8, (raw_load_u8(row, o + 1) ## f64) / ~255.0)
    raw_store_f64(out4d, 16, (raw_load_u8(row, o + 2) ## f64) / ~255.0)
    raw_store_f64(out4d, 24, (raw_load_u8(row, o + 3) ## f64) / ~255.0)
  elsif bpc == 16 && fl == 0
    o = px * 8
    raw_store_f64(out4d, 0, (raw_load_u16(row, o) ## f64) / ~65535.0)
    raw_store_f64(out4d, 8, (raw_load_u16(row, o + 2) ## f64) / ~65535.0)
    raw_store_f64(out4d, 16, (raw_load_u16(row, o + 4) ## f64) / ~65535.0)
    raw_store_f64(out4d, 24, (raw_load_u16(row, o + 6) ## f64) / ~65535.0)
  elsif bpc == 16
    o = px * 8
    raw_store_f64(out4d, 0, __mg_f16_to_f64(raw_load_u16(row, o) ## i64))
    raw_store_f64(out4d, 8, __mg_f16_to_f64(raw_load_u16(row, o + 2) ## i64))
    raw_store_f64(out4d, 16, __mg_f16_to_f64(raw_load_u16(row, o + 4) ## i64))
    raw_store_f64(out4d, 24, __mg_f16_to_f64(raw_load_u16(row, o + 6) ## i64))
  else
    o = px * 16
    raw_store_f64(out4d, 0, __mg_f32_from_bits(raw_load_u32(row, o) ## i64))
    raw_store_f64(out4d, 8, __mg_f32_from_bits(raw_load_u32(row, o + 4) ## i64))
    raw_store_f64(out4d, 16, __mg_f32_from_bits(raw_load_u32(row, o + 8) ## i64))
    raw_store_f64(out4d, 24, __mg_f32_from_bits(raw_load_u32(row, o + 12) ## i64))
  0

fn w_cg_clear(hv, colorv) (i64, i64) i64
  Tungsten.export!("w_cg_clear")
  c = __cg_canvas_get(hv, wvalue_bits("clear"))
  __cg_need_bitmap(c, wvalue_bits("clear"))
  rgba = stack_alloc(32)
  if colorv == 0 || __cg_color(colorv, rgba, wvalue_bits("clear")) == 0 || raw_load_f64(rgba, 24) <= ~0.0
    raw_memset(raw_load_u64(c, 32) ## i64, 0, (raw_load_u64(c, 48) ## i64) * (raw_load_u64(c, 64) ## i64))
    return 0
  cg = __qm_cg()
  ctx = raw_load_u64(c, 8) ## i64
  ffi_call_1(__qm_sym(cg, wvalue_bits("CGContextSaveGState")), ctx)
  # Reset CTM to identity device space, normal copy blend, alpha 1, no clip
  cur = stack_alloc(48)
  __qm_cg_get_ctm(__qm_sym(cg, wvalue_bits("CGContextGetCTM")), ctx, cur)
  # Easier: fill via a fresh temporary context on the same backing buffer so clip/CTM/alpha/blend are completely bypassed!
  tctx = ffi_call_7(__qm_sym(cg, wvalue_bits("CGBitmapContextCreate")), raw_load_u64(c, 32) ## i64, raw_load_u64(c, 56) ## i64, raw_load_u64(c, 64) ## i64, raw_load_i32(c, 72) ## i64, raw_load_u64(c, 48) ## i64, raw_load_u64(c, 16) ## i64, ffi_call_1(__qm_sym(cg, wvalue_bits("CGBitmapContextGetBitmapInfo")), ctx))
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetBlendMode")), tctx, 17) # kCGBlendModeCopy = 17
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetFillColorSpace")), tctx, raw_load_u64(c, 24) ## i64)
  ffi_call_2(__qm_sym(cg, wvalue_bits("CGContextSetFillColor")), tctx, rgba)
  __qm_cg_rect(__qm_sym(cg, wvalue_bits("CGContextFillRect")), tctx, ~0.0, ~0.0, (raw_load_u64(c, 56) ## i64) ## f64, (raw_load_u64(c, 64) ## i64) ## f64)
  __qm_cfrelease(tctx)
  ffi_call_1(__qm_sym(cg, wvalue_bits("CGContextRestoreGState")), ctx)
  0

fn w_cg_pixel(hv, xv, yv) (i64, i64, i64) i64
  Tungsten.export!("w_cg_pixel")
  c = __cg_canvas_get(hv, wvalue_bits("pixel"))
  __cg_need_bitmap(c, wvalue_bits("pixel"))
  fx = __qm_num(xv, wvalue_bits("x"))
  fy = __qm_num(yv, wvalue_bits("y"))
  pw = raw_load_u64(c, 56) ## i64
  ph = raw_load_u64(c, 64) ## i64
  if fx < ~0.0 || fy < ~0.0 || fx >= (pw ## f64) || fy >= (ph ## f64)
    return 0
  px = fx ## i64
  py = fy ## i64
  row = (raw_load_u64(c, 32) ## i64) + py * (raw_load_u64(c, 48) ## i64)
  bpc = raw_load_i32(c, 72) ## i64
  fl = raw_load_i32(c, 76) ## i64
  arr = w_array_new_empty()
  if bpc == 8
    tmp = stack_alloc(8)
    raw_memcpy(tmp, row + px * 4, 4)
    __cg_unpremul8(tmp, 1)
    arr = w_array_push(arr, __wv_box_int(raw_load_u8(tmp, 0) ## i64))
    arr = w_array_push(arr, __wv_box_int(raw_load_u8(tmp, 1) ## i64))
    arr = w_array_push(arr, __wv_box_int(raw_load_u8(tmp, 2) ## i64))
    return w_array_push(arr, __wv_box_int(raw_load_u8(tmp, 3) ## i64))
  if bpc == 16 && fl == 0
    o = px * 8
    a = raw_load_u16(row, o + 6) ## i64
    k = 0
    while k < 3
      pv = raw_load_u16(row, o + k * 2) ## i64
      uv = a == 0 ? 0 : ((pv * 65535 + a / 2) / a)
      if uv > 65535
        uv = 65535
      arr = w_array_push(arr, __wv_box_int(uv))
      k += 1
    return w_array_push(arr, __wv_box_int(a))
  v = stack_alloc(32)
  __cg_read_px_f64(c, px, py, v)
  al = raw_load_f64(v, 24)
  k = 0
  while k < 3
    arr = w_array_push(arr, w_float(al > ~0.0 ? (raw_load_f64(v, k * 8) / al) : ~0.0))
    k += 1
  w_array_push(arr, w_float(al))

fn w_cg_bytes(hv, pmv) (i64, i64) i64
  Tungsten.export!("w_cg_bytes")
  c = __cg_canvas_get(hv, wvalue_bits("bytes"))
  __cg_need_bitmap(c, wvalue_bits("bytes"))
  pw = raw_load_u64(c, 56) ## i64
  ph = raw_load_u64(c, 64) ## i64
  pm = __qm_truthy(pmv)
  out = w_bytes_new(pw * ph * 4)
  om = WArrayMetaView.at(__wv_arr_ptr(out))
  dst = om$slots ## i64
  bpc = raw_load_i32(c, 72) ## i64
  if bpc == 8
    src = raw_load_u64(c, 32) ## i64
    stride = raw_load_u64(c, 48) ## i64
    y = 0
    while y < ph
      raw_memcpy(dst + y * pw * 4, src + y * stride, pw * 4)
      y += 1
    if pm == 0
      __cg_unpremul8(dst, pw * ph)
    return out
  v = stack_alloc(32)
  y = 0
  while y < ph
    x = 0
    while x < pw
      __cg_read_px_f64(c, x, y, v)
      al = raw_load_f64(v, 24)
      o = (y * pw + x) * 4
      k = 0
      while k < 4
        u = raw_load_f64(v, k * 8)
        if pm == 0 && k < 3
          u = al > ~0.0 ? (u / al) : ~0.0
        iv = (u * ~255.0 + ~0.5) ## i64
        if iv < 0
          iv = 0
        if iv > 255
          iv = 255
        raw_store_u8(dst, o + k, iv ## u8)
        k += 1
      x += 1
    y += 1
  out

fn w_cg_to_raster(hv, arrv, bgv) (i64, i64, i64) i64
  Tungsten.export!("w_cg_to_raster")
  c = __cg_canvas_get(hv, wvalue_bits("to_raster"))
  __cg_need_bitmap(c, wvalue_bits("to_raster"))
  if !__wv_is_array?(arrv)
    w_raise(wvalue_bits("Canvas.to_raster: pixels must be an i64\[] array"))
  am = WArrayMetaView.at(__wv_arr_ptr(arrv))
  pw = raw_load_u64(c, 56) ## i64
  ph = raw_load_u64(c, 64) ## i64
  if (am$size ## i64) < pw * ph
    w_raise(wvalue_bits("Canvas.to_raster: Raster smaller than canvas"))
  dst = (am$slots ## i64) + (am$start ## i64) * 8
  bg = __wv_is_int?(bgv) ? __wv_as_int(bgv) : 0xFFFFFF
  br = (bg >> 16) & 255
  bgg = (bg >> 8) & 255
  bb = bg & 255
  if (raw_load_i32(c, 72) ## i64) == 8
    src = raw_load_u64(c, 32) ## i64
    stride = raw_load_u64(c, 48) ## i64
    y = 0
    while y < ph
      row = src + y * stride
      x = 0
      while x < pw
        o = x * 4
        r = raw_load_u8(row, o) ## i64
        g = raw_load_u8(row, o + 1) ## i64
        b = raw_load_u8(row, o + 2) ## i64
        a = raw_load_u8(row, o + 3) ## i64
        or_v = r + ((br * (255 - a) + 127) / 255)
        og_v = g + ((bgg * (255 - a) + 127) / 255)
        ob_v = b + ((bb * (255 - a) + 127) / 255)
        if or_v > 255
          or_v = 255
        if og_v > 255
          og_v = 255
        if ob_v > 255
          ob_v = 255
        raw_store_u64(dst, (y * pw + x) * 8, ((or_v << 16) | (og_v << 8) | ob_v) ## u64)
        x += 1
      y += 1
    return 0
  v = stack_alloc(32)
  fbr = (br ## f64) / ~255.0
  fbg = (bgg ## f64) / ~255.0
  fbb = (bb ## f64) / ~255.0
  y = 0
  while y < ph
    x = 0
    while x < pw
      __cg_read_px_f64(c, x, y, v)
      a = raw_load_f64(v, 24)
      or_v = ((raw_load_f64(v, 0) + fbr * (~1.0 - a)) * ~255.0 + ~0.5) ## i64
      og_v = ((raw_load_f64(v, 8) + fbg * (~1.0 - a)) * ~255.0 + ~0.5) ## i64
      ob_v = ((raw_load_f64(v, 16) + fbb * (~1.0 - a)) * ~255.0 + ~0.5) ## i64
      or_v = or_v < 0 ? 0 : (or_v > 255 ? 255 : or_v)
      og_v = og_v < 0 ? 0 : (og_v > 255 ? 255 : og_v)
      ob_v = ob_v < 0 ? 0 : (ob_v > 255 ? 255 : ob_v)
      raw_store_u64(dst, (y * pw + x) * 8, ((or_v << 16) | (og_v << 8) | ob_v) ## u64)
      x += 1
    y += 1
  0

fn w_cg_data_ptr(hv) (i64) i64
  Tungsten.export!("w_cg_data_ptr")
  c = __cg_canvas_get(hv, wvalue_bits("data_pointer"))
  __cg_need_bitmap(c, wvalue_bits("data_pointer"))
  w_int(raw_load_u64(c, 32) ## i64)

fn __cg_uti_cfstr(type_cstr) (i64) i64
  if __qm_cstr_eq_wv_ci(type_cstr, wvalue_bits("jpeg")) != 0 || __qm_cstr_eq_wv_ci(type_cstr, wvalue_bits("jpg")) != 0
    return __qm_cfstr_wv(wvalue_bits("public.jpeg"))
  if __qm_cstr_eq_wv_ci(type_cstr, wvalue_bits("tiff")) != 0 || __qm_cstr_eq_wv_ci(type_cstr, wvalue_bits("tif")) != 0
    return __qm_cfstr_wv(wvalue_bits("public.tiff"))
  if __qm_cstr_eq_wv_ci(type_cstr, wvalue_bits("heic")) != 0
    return __qm_cfstr_wv(wvalue_bits("public.heic"))
  __qm_cfstr_wv(wvalue_bits("public.png"))

fn __cg_dest_props(qualv) (i64) i64
  if qualv == 0
    return 0
  q = __qm_num(qualv, wvalue_bits("quality"))
  if q < ~0.0
    return 0
  if q > ~1.0
    q = ~1.0
  cf = __qm_cf()
  iio = __qm_iio()
  qb = stack_alloc(8)
  raw_store_f64(qb, 0, q)
  qn = ffi_call_3(__qm_sym(cf, wvalue_bits("CFNumberCreate")), 0, 13, qb)
  ks = stack_alloc(8)
  vs = stack_alloc(8)
  raw_store_u64(ks, 0, __qm_const_ptr(iio, wvalue_bits("kCGImageDestinationLossyCompressionQuality")) ## u64)
  raw_store_u64(vs, 0, qn ## u64)
  d = ffi_call_6(__qm_sym(cf, wvalue_bits("CFDictionaryCreate")), 0, ks, vs, 1, __qm_sym(cf, wvalue_bits("kCFTypeDictionaryKeyCallBacks")), __qm_sym(cf, wvalue_bits("kCFTypeDictionaryValueCallBacks")))
  __qm_cfrelease(qn)
  d

fn __cg_snapshot_for_export(c, alphav) (i64, i64) i64
  cg = __qm_cg()
  want_alpha = alphav == 0 ? 1 : __qm_truthy(alphav)
  if want_alpha != 0
    return ffi_call_1(__qm_sym(cg, wvalue_bits("CGBitmapContextCreateImage")), raw_load_u64(c, 8) ## i64)
  # Composite over opaque black
  pw = raw_load_u64(c, 56) ## i64
  ph = raw_load_u64(c, 64) ## i64
  bpc = raw_load_i32(c, 72) ## i64
  fl = raw_load_i32(c, 76) ## i64
  bpp = 4 * bpc / 8
  stride = (pw * bpp + 63) & -64
  buf = raw_calloc(1, stride * ph)
  info = bpc == 8 ? (5 | 16384) : (bpc == 16 ? (5 | 4096 | (fl != 0 ? 256 : 0)) : (5 | 8192 | 256))
  tctx = ffi_call_7(__qm_sym(cg, wvalue_bits("CGBitmapContextCreate")), buf, pw, ph, bpc, stride, raw_load_u64(c, 16) ## i64, info)
  src_img = ffi_call_1(__qm_sym(cg, wvalue_bits("CGBitmapContextCreateImage")), raw_load_u64(c, 8) ## i64)
  __qm_cg_draw_img(__qm_sym(cg, wvalue_bits("CGContextDrawImage")), tctx, ~0.0, ~0.0, pw ## f64, ph ## f64, src_img)
  __qm_cfrelease(src_img)
  out_img = ffi_call_1(__qm_sym(cg, wvalue_bits("CGBitmapContextCreateImage")), tctx)
  __qm_cfrelease(tctx)
  raw_free(buf)
  out_img

fn w_cg_write(hv, pathv, typev, qualv, alphav) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_write")
  c = __cg_canvas_get(hv, wvalue_bits("write"))
  __cg_need_bitmap(c, wvalue_bits("write"))
  pb = stack_alloc(4096)
  if __qm_str_copy(pathv, pb, 4096) <= 0
    w_raise(wvalue_bits("Canvas.write: path must be a non-empty String"))
  tb = stack_alloc(32)
  if typev == 0 || __qm_str_copy(typev, tb, 32) <= 0
    raw_memcpy(tb, __qm_cstr(wvalue_bits("png")), 4)
  uti = __cg_uti_cfstr(tb)
  cf = __qm_cf()
  iio = __qm_iio()
  url = ffi_call_4(__qm_sym(cf, wvalue_bits("CFURLCreateFromFileSystemRepresentation")), 0, pb, strlen(pb), 0)
  dest = url != 0 ? ffi_call_4(__qm_sym(iio, wvalue_bits("CGImageDestinationCreateWithURL")), url, uti, 1, 0) : 0
  __qm_cfrelease(url)
  __qm_cfrelease(uti)
  if dest == 0
    w_raise(w_str_concat(wvalue_bits("Canvas.write: cannot create "), w_string(pb)))
  cgimg = __cg_snapshot_for_export(c, alphav)
  props = __cg_dest_props(qualv)
  ffi_call_3(__qm_sym(iio, wvalue_bits("CGImageDestinationAddImage")), dest, cgimg, props)
  ok = ffi_call_i32_1(__qm_sym(iio, wvalue_bits("CGImageDestinationFinalize")), dest)
  __qm_cfrelease(props)
  __qm_cfrelease(cgimg)
  __qm_cfrelease(dest)
  if ok == 0
    w_raise(w_str_concat(wvalue_bits("Canvas.write: failed writing "), w_string(pb)))
  2

fn w_cg_encode(hv, typev, qualv, alphav) (i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_encode")
  c = __cg_canvas_get(hv, wvalue_bits("encode"))
  __cg_need_bitmap(c, wvalue_bits("encode"))
  tb = stack_alloc(32)
  if typev == 0 || __qm_str_copy(typev, tb, 32) <= 0
    raw_memcpy(tb, __qm_cstr(wvalue_bits("png")), 4)
  uti = __cg_uti_cfstr(tb)
  cf = __qm_cf()
  iio = __qm_iio()
  mdata = ffi_call_2(__qm_sym(cf, wvalue_bits("CFDataCreateMutable")), 0, 0)
  dest = ffi_call_4(__qm_sym(iio, wvalue_bits("CGImageDestinationCreateWithData")), mdata, uti, 1, 0)
  __qm_cfrelease(uti)
  if dest == 0
    __qm_cfrelease(mdata)
    w_raise(wvalue_bits("Canvas.encode: unsupported image type"))
  cgimg = __cg_snapshot_for_export(c, alphav)
  props = __cg_dest_props(qualv)
  ffi_call_3(__qm_sym(iio, wvalue_bits("CGImageDestinationAddImage")), dest, cgimg, props)
  ok = ffi_call_i32_1(__qm_sym(iio, wvalue_bits("CGImageDestinationFinalize")), dest)
  __qm_cfrelease(props)
  __qm_cfrelease(cgimg)
  __qm_cfrelease(dest)
  if ok == 0
    __qm_cfrelease(mdata)
    w_raise(wvalue_bits("Canvas.encode: finalize failed"))
  dlen = ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetLength")), mdata)
  dptr = ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetBytePtr")), mdata)
  out = w_bytes_from_data(dptr, dlen)
  __qm_cfrelease(mdata)
  out

fn w_cg_write_pixels(bufv, wv, hv, stridev, pathv, bgrav, qv) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cg_write_pixels")
  __cg_require_macos()
  w = __qm_int(wv, 0, wvalue_bits("width"))
  h = __qm_int(hv, 0, wvalue_bits("height"))
  if w <= 0 || h <= 0
    w_raise(wvalue_bits("Canvas.write_pixels: width and height must be positive"))
  stride = stridev == 0 ? (w * 4) : __qm_int(stridev, w * 4, wvalue_bits("stride"))
  if stride < w * 4
    w_raise(wvalue_bits("Canvas.write_pixels: stride < width * 4"))
  min_b = (h - 1) * stride + w * 4
  ptr = 0 ## i64
  if __wv_is_int?(bufv)
    ptr = __wv_as_int(bufv)
    if ptr == 0
      w_raise(wvalue_bits("Canvas.write_pixels: null data pointer"))
  elsif __wv_is_array?(bufv)
    am = WArrayMetaView.at(__wv_arr_ptr(bufv))
    eb = am$ebits ## i64
    esz = eb == 8 ? 1 : ((eb == 32 || eb == 33) ? 4 : 0)
    if esz == 0
      w_raise(wvalue_bits("Canvas.write_pixels: expected ByteArray or u32\[]"))
    if (am$size ## i64) * esz < min_b
      w_raise(wvalue_bits("Canvas.write_pixels: buffer too short"))
    ptr = (am$slots ## i64) + (am$start ## i64) * esz
  else
    w_raise(wvalue_bits("Canvas.write_pixels: expected ByteArray or pointer"))
  pb = stack_alloc(4096)
  if __qm_str_copy(pathv, pb, 4096) <= 0
    w_raise(wvalue_bits("Canvas.write_pixels: path must be a non-empty String"))
  plen = strlen(pb)
  tb = __qm_cstr(wvalue_bits("png"))
  if plen >= 4 && __qm_cstr_eq_wv_ci(pb + plen - 4, wvalue_bits(".jpg")) != 0
    tb = __qm_cstr(wvalue_bits("jpeg"))
  elsif plen >= 5 && __qm_cstr_eq_wv_ci(pb + plen - 5, wvalue_bits(".jpeg")) != 0
    tb = __qm_cstr(wvalue_bits("jpeg"))
  elsif plen >= 4 && __qm_cstr_eq_wv_ci(pb + plen - 4, wvalue_bits(".tif")) != 0
    tb = __qm_cstr(wvalue_bits("tiff"))
  elsif plen >= 5 && __qm_cstr_eq_wv_ci(pb + plen - 5, wvalue_bits(".tiff")) != 0
    tb = __qm_cstr(wvalue_bits("tiff"))
  elsif plen >= 5 && __qm_cstr_eq_wv_ci(pb + plen - 5, wvalue_bits(".heic")) != 0
    tb = __qm_cstr(wvalue_bits("heic"))
  uti = __cg_uti_cfstr(tb)
  bgra = __qm_truthy(bgrav)
  binfo = bgra != 0 ? (8192 | 2) : (16384 | 1)
  cf = __qm_cf()
  cg = __qm_cg()
  iio = __qm_iio()
  prov = ffi_call_4(__qm_sym(cg, wvalue_bits("CGDataProviderCreateWithData")), 0, ptr, min_b, 0)
  cgimg = ffi_call_11(__qm_sym(cg, wvalue_bits("CGImageCreate")), w, h, 8, 32, stride, __cg_srgb_cs(), binfo, prov, 0, 1, 0)
  __qm_cfrelease(prov)
  url = ffi_call_4(__qm_sym(cf, wvalue_bits("CFURLCreateFromFileSystemRepresentation")), 0, pb, plen, 0)
  dest = url != 0 ? ffi_call_4(__qm_sym(iio, wvalue_bits("CGImageDestinationCreateWithURL")), url, uti, 1, 0) : 0
  __qm_cfrelease(url)
  __qm_cfrelease(uti)
  if dest == 0 || cgimg == 0
    __qm_cfrelease(cgimg)
    __qm_cfrelease(dest)
    w_raise(wvalue_bits("Canvas.write_pixels: failed creating destination"))
  props = __cg_dest_props(qv)
  ffi_call_3(__qm_sym(iio, wvalue_bits("CGImageDestinationAddImage")), dest, cgimg, props)
  ok = ffi_call_i32_1(__qm_sym(iio, wvalue_bits("CGImageDestinationFinalize")), dest)
  __qm_cfrelease(props)
  __qm_cfrelease(cgimg)
  __qm_cfrelease(dest)
  if ok == 0
    w_raise(wvalue_bits("Canvas.write_pixels: finalize failed"))
  2

# ==============================================================================
# Section 2: Media Shared Helpers, Registry, Conversion, SPS, WAV, Scaler & Encoder
# ==============================================================================

fn __qm_fma_bits(ab, bb, cb) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %a = bitcast i64 %ab to double
      %b = bitcast i64 %bb to double
      %c = bitcast i64 %cb to double
      %r = call double @llvm.fma.f64(double %a, double %b, double %c)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __qm_fma(a, b, c) (f64, f64, f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__qm_fma_bits(raw_f64_to_bits(a) ## i64, raw_f64_to_bits(b) ## i64, raw_f64_to_bits(c) ## i64) ## u64)

fn __qm_f32_load_bits(p, idx) (i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %base = inttoptr i64 %p to ptr
      %ep = getelementptr inbounds float, ptr %base, i64 %idx
      %f = load float, ptr %ep, align 4
      %d = fpext float %f to double
      %b = bitcast double %d to i64
      ret i64 %b
  IR

fn __qm_f32_load(p, idx) (i64, i64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__qm_f32_load_bits(p, idx) ## u64)

fn __qm_f32_store_bits(p, idx, val_bits) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %base = inttoptr i64 %p to ptr
      %ep = getelementptr inbounds float, ptr %base, i64 %idx
      %d = bitcast i64 %val_bits to double
      %f = fptrunc double %d to float
      store float %f, ptr %ep, align 4
      ret i64 0
  IR

fn __qm_f32_store(p, idx, val) (i64, i64, f64) i64
  Tungsten.alwaysinline!
  __qm_f32_store_bits(p, idx, raw_f64_to_bits(val) ## i64)

fn __qm_sext32(v) (i64) i64
  Tungsten.alwaysinline!
  u = (v ## u64) & 0xFFFF_FFFF
  ((u ^ 0x8000_0000) - 0x8000_0000) ## i64

fn __qm_atomic_add_i64(addr, delta) (i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %addr to ptr
      %old = atomicrmw add ptr %p, i64 %delta acq_rel, align 8
      %res = add i64 %old, %delta
      ret i64 %res
  IR

fn __qm_open(path, flags, mode) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %pp = inttoptr i64 %path to ptr
      %fl = trunc i64 %flags to i32
      %md = trunc i64 %mode to i32
      %r = call i32 (ptr, i32, ...) @open(ptr %pp, i32 %fl, i32 %md)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn __qm_pread(fd, buf, n, off) (i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %bp = inttoptr i64 %buf to ptr
      %r = call i64 @pread(i32 %f32, ptr %bp, i64 %n, i64 %off)
      ret i64 %r
  IR

fn __qm_pwrite(fd, buf, n, off) (i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %bp = inttoptr i64 %buf to ptr
      %r = call i64 @pwrite(i32 %f32, ptr %bp, i64 %n, i64 %off)
      ret i64 %r
  IR

fn __qm_fsync(fd) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %f32 = trunc i64 %fd to i32
      %r = call i32 @fsync(i32 %f32)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn __qm_fileno(f) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fp = inttoptr i64 %f to ptr
      %r = call i32 @fileno(ptr %fp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn __qm_access(path, mode) (i64, i64) i64
  lsys = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
  fp = lsys != 0 ? dlsym(lsys, __qm_cstr(wvalue_bits("access"))) : 0
  fp != 0 ? ffi_call_i32_2(fp, path, mode) : -1

fn __qm_flock(fd, op) (i64, i64) i64
  lsys = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
  fp = lsys != 0 ? dlsym(lsys, __qm_cstr(wvalue_bits("flock"))) : 0
  fp != 0 ? ffi_call_i32_2(fp, fd, op) : 0

fn __qm_usleep(us) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %u32 = trunc i64 %us to i32
      %r = call i32 @usleep(i32 %u32)
      ret i64 0
  IR

fn __qm_file_size_fd(fd) (i64) i64
  cur = lseek(fd, 0, 1)
  if cur < 0
    return -1
  end_pos = lseek(fd, 0, 2)
  lseek(fd, cur, 0)
  end_pos

fn __qm_file_size_path(cstr) (i64) i64
  fd = __qm_open(cstr, 0, 0)
  if fd < 0
    return -1
  sz = __qm_file_size_fd(fd)
  close(fd)
  sz

# Stat identity fingerprint (size, mtime_sec, mtime_nsec, ino, dev) on macOS arm64 struct stat (144 bytes)
fn __qm_stat_sig(cstr, out40) (i64, i64) i64
  sb = stack_alloc(256)
  raw_memset(sb, 0, 256)
  lsys = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
  fp = lsys != 0 ? dlsym(lsys, __qm_cstr(wvalue_bits("stat"))) : 0
  if fp == 0 || ffi_call_i32_2(fp, cstr, sb) != 0
    return -1
  on macos
    on arm64
      # Darwin arm64 struct stat: dev@0(i32), mode@4(u16), ino@8(u64), atime@32, mtime@48(i64,i64), ctime@64(i64,i64), size@96(i64)
      raw_store_u64(out40, 0, raw_load_i32(sb, 0) ## u64)
      raw_store_u64(out40, 8, raw_load_u64(sb, 8))
      raw_store_u64(out40, 16, raw_load_u64(sb, 96))
      raw_store_u64(out40, 24, raw_load_u64(sb, 48) ^ (raw_load_u64(sb, 56) << 1))
      raw_store_u64(out40, 32, raw_load_u64(sb, 64) ^ (raw_load_u64(sb, 72) << 1))
      return 0
  sz = __qm_file_size_path(cstr)
  if sz < 0
    return -1
  raw_memset(out40, 0, 40)
  raw_store_u64(out40, 16, sz ## u64)
  0

fn __qm_free_disk_bytes(dir_cstr) (i64) i64
  sv = stack_alloc(256)
  raw_memset(sv, 0, 256)
  lsys = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
  fp = lsys != 0 ? dlsym(lsys, __qm_cstr(wvalue_bits("statvfs"))) : 0
  if fp == 0 || ffi_call_i32_2(fp, dir_cstr, sv) != 0
    return 0x7FFF_FFFF_FFFF_FFFF
  # Darwin struct statvfs: f_bsize@0(u64), f_frsize@8(u64), f_blocks@16(u32), f_bfree@20(u32), f_bavail@24(u32)
  fr = raw_load_u64(sv, 8) ## i64
  bav = (raw_load_u32(sv, 24) ## u64) ## i64
  fr * bav

# CLOCK_UPTIME_RAW is 8 on Darwin: the clock of mach_absolute_time, which Core Audio's buffer timestamps and CoreMIDI's
# packet times use. (Before 2026-12-01 this read 6, CLOCK_MONOTONIC, which also counts the time the Mac has slept: every
# live_note and midi_send_at time ran ahead of the audio clock by all the sleep since boot, a day on a laptop, so LIVE
# notes never sounded.)
# Core Audio's render thread and VideoToolbox's output queues call this, so it is a direct clock_gettime: no dlopen or
# dlsym (which take loader locks) and no string allocation on a real-time thread.
fn __qm_now_ns() () i64
  ll <<~IR
    entry:
      %ts = alloca [2 x i64], align 8
      %r = call i32 @clock_gettime(i32 8, ptr %ts)
      %s = load i64, ptr %ts, align 8
      %np = getelementptr inbounds [2 x i64], ptr %ts, i64 0, i64 1
      %ns = load i64, ptr %np, align 8
      %m = mul i64 %s, 1000000000
      %t = add i64 %m, %ns
      ret i64 %t
  IR

fn __qm_realtime_until(ms, out_ts16) (i64, i64) i64
  lsys = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
  fp = lsys != 0 ? dlsym(lsys, __qm_cstr(wvalue_bits("clock_gettime"))) : 0
  if fp != 0
    ffi_call_i32_2(fp, 0, out_ts16) # CLOCK_REALTIME = 0
  sec = (raw_load_u64(out_ts16, 0) ## i64) + (ms / 1000)
  nsec = (raw_load_u64(out_ts16, 8) ## i64) + (ms % 1000) * 1_000_000
  if nsec >= 1_000_000_000
    sec += 1
    nsec -= 1_000_000_000
  raw_store_u64(out_ts16, 0, sec ## u64)
  raw_store_u64(out_ts16, 8, nsec ## u64)
  0

fn __qm_pthread_create(th_out, fn_ptr, arg) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %tp = inttoptr i64 %th_out to ptr
      %fp = inttoptr i64 %fn_ptr to ptr
      %ap = inttoptr i64 %arg to ptr
      %r = call i32 @pthread_create(ptr %tp, ptr null, ptr %fp, ptr %ap)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn __qm_pthread_detach(th) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %tp = inttoptr i64 %th to ptr
      %r = call i32 @pthread_detach(ptr %tp)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn __qm_pthread_join(th) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %tp = inttoptr i64 %th to ptr
      %r = call i32 @pthread_join(ptr %tp, ptr null)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn __qm_dispatch_apply(n, ctx, fn_ptr) (i64, i64, i64) i64
  if n <= 1
    if n == 1
      ffi_call_2(fn_ptr, ctx, 0)
    return 0
  on macos
    lsys = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
    qg = lsys != 0 ? dlsym(lsys, __qm_cstr(wvalue_bits("dispatch_get_global_queue"))) : 0
    ap = lsys != 0 ? dlsym(lsys, __qm_cstr(wvalue_bits("dispatch_apply_f"))) : 0
    if qg != 0 && ap != 0
      q = ffi_call_2(qg, 0x19, 0) # QOS_CLASS_USER_INITIATED = 0x19
      ffi_call_4(ap, n, q, ctx, fn_ptr)
      return 0
  i = 0
  while i < n
    ffi_call_2(fn_ptr, ctx, i)
    i += 1
  0

# Self-contained SHA-256 (for Transcode source_hash, runtime_identity, and .twms checkpoint digests)
fn __qm_rotr32(x, n) (u64, u64) u64
  Tungsten.alwaysinline!
  v = x & 0xFFFF_FFFF
  ((v >> n) | (v << (32 - n))) & 0xFFFF_FFFF

fn __qm_sha256_init(ctx) (i64) i64
  # ctx layout (112 bytes): state[0..7] u32 @ 0..32, bitlen u64 @ 32, buflen u32 @ 40, buf[64] @ 48
  raw_memset(ctx, 0, 112)
  raw_store_u32(ctx, 0, 0x6a09e667)
  raw_store_u32(ctx, 4, 0xbb67ae85)
  raw_store_u32(ctx, 8, 0x3c6ef372)
  raw_store_u32(ctx, 12, 0xa54ff53a)
  raw_store_u32(ctx, 16, 0x510e527f)
  raw_store_u32(ctx, 20, 0x9b05688c)
  raw_store_u32(ctx, 24, 0x1f83d9ab)
  raw_store_u32(ctx, 28, 0x5be0cd19)
  0

# One 64-byte block into ctx's state (8 native u32 at ctx + 0), through the runtime's SHA-256
# compressor (crypto_algebra.w; its K table is decoded once). This file used to carry its own copy
# with K as a "\x42\x8a..." string literal: Tungsten does not decode \x escapes (the 64 constants
# were the ASCII text of the escapes, so every digest was wrong), and the 1 KB literal was built
# afresh on each of the 64 lookups per block (about 1.3 GB of memory per MB hashed).
fn __qm_sha256_block(ctx, blk) (i64, i64) i64
  __cry_sha256_sw_compress(ctx, blk, 1)

fn __qm_sha256_update(ctx, data, len) (i64, i64, i64) i64
  bl = raw_load_u32(ctx, 40) ## i64
  off = 0
  # Whole blocks straight from the caller's buffer when nothing is pending.
  if bl == 0 && len >= 64
    nb = len >> 6
    __cry_sha256_sw_compress(ctx, data, nb)
    raw_store_u64(ctx, 32, raw_load_u64(ctx, 32) + ((nb * 512) ## u64))
    off = nb << 6
  while off < len
    take = 64 - bl
    if take > len - off
      take = len - off
    raw_memcpy(ctx + 48 + bl, data + off, take)
    bl += take
    off += take
    if bl == 64
      __qm_sha256_block(ctx, ctx + 48)
      raw_store_u64(ctx, 32, raw_load_u64(ctx, 32) + 512)
      bl = 0
  raw_store_u32(ctx, 40, bl ## u32)
  0

fn __qm_sha256_final_hex(ctx, hex65) (i64, i64) i64
  bl = raw_load_u32(ctx, 40) ## i64
  total_bits = raw_load_u64(ctx, 32) + ((bl * 8) ## u64)
  raw_store_u8(ctx, 48 + bl, 0x80)
  bl += 1
  if bl > 56
    raw_memset(ctx + 48 + bl, 0, 64 - bl)
    __qm_sha256_block(ctx, ctx + 48)
    bl = 0
  raw_memset(ctx + 48 + bl, 0, 56 - bl)
  i = 0
  while i < 8
    raw_store_u8(ctx, 48 + 56 + i, ((total_bits >> ((7 - i) * 8)) & 0xFF) ## u8)
    i += 1
  __qm_sha256_block(ctx, ctx + 48)
  hx = __qm_cstr(wvalue_bits("0123456789abcdef"))
  i = 0
  while i < 8
    v = raw_load_u32(ctx, i * 4) ## u64
    b = 0
    while b < 4
      by = (v >> ((3 - b) * 8)) & 0xFF
      pos = i * 8 + b * 2
      raw_store_u8(hex65, pos, raw_load_u8(hx, (by >> 4) ## i64))
      raw_store_u8(hex65, pos + 1, raw_load_u8(hx, (by & 15) ## i64))
      b += 1
    i += 1
  raw_store_u8(hex65, 64, 0)
  0

fn __qm_file_sha256(cpath, hex65) (i64, i64) i64
  s0 = stack_alloc(40)
  s1 = stack_alloc(40)
  if __qm_stat_sig(cpath, s0) != 0
    return -1
  fd = __qm_open(cpath, 0, 0)
  if fd < 0
    return -1
  ctx = stack_alloc(112)
  __qm_sha256_init(ctx)
  buf = malloc(65536)
  ok = 1
  while true
    n = read(fd, buf, 65536)
    if n < 0
      ok = 0
      break
    if n == 0
      break
    __qm_sha256_update(ctx, buf, n)
  close(fd)
  free(buf)
  if ok == 0 || __qm_stat_sig(cpath, s1) != 0 || memcmp(s0, s1, 40) != 0
    return -1
  __qm_sha256_final_hex(ctx, hex65)
  0

# ---- Array / Pair / String / FourCC Helpers ----

fn __qm_pair_wv(k_wv, v_wv) (i64, i64) i64
  p = w_array_new_empty()
  p = w_array_push(p, k_wv)
  w_array_push(p, v_wv)

fn __qm_arr_at(arr, idx) (i64, i64) i64
  if !__wv_is_array?(arr)
    return 0
  am = WArrayMetaView.at(__wv_arr_ptr(arr))
  if idx < 0 || idx >= (am$size ## i64)
    return 0
  w_array_get(arr, __wv_int(idx))

fn __qm_fourcc_wv(fcc) (i64) i64
  u = fcc ## u64
  b = stack_alloc(8)
  raw_store_u8(b, 0, ((u >> 24) & 0xFF) ## u8)
  raw_store_u8(b, 1, ((u >> 16) & 0xFF) ## u8)
  raw_store_u8(b, 2, ((u >> 8) & 0xFF) ## u8)
  raw_store_u8(b, 3, (u & 0xFF) ## u8)
  raw_store_u8(b, 4, 0)
  w_string(b)

fn __qm_put_le16(p, off, v) (i64, i64, i64) i64
  raw_store_u8(p, off, (v & 0xFF) ## u8)
  raw_store_u8(p, off + 1, ((v >> 8) & 0xFF) ## u8)
  0

fn __qm_put_le32(p, off, v) (i64, i64, i64) i64
  u = v ## u64
  raw_store_u8(p, off, (u & 0xFF) ## u8)
  raw_store_u8(p, off + 1, ((u >> 8) & 0xFF) ## u8)
  raw_store_u8(p, off + 2, ((u >> 16) & 0xFF) ## u8)
  raw_store_u8(p, off + 3, ((u >> 24) & 0xFF) ## u8)
  0

fn __qm_put_le64(p, off, v) (i64, i64, i64) i64
  u = v ## u64
  __qm_put_le32(p, off, (u & 0xFFFF_FFFF) ## i64)
  __qm_put_le32(p, off + 4, ((u >> 32) & 0xFFFF_FFFF) ## i64)

fn __qm_get_le16(p, off) (i64, i64) i64
  ((raw_load_u8(p, off) ## i64) | ((raw_load_u8(p, off + 1) ## i64) << 8))

fn __qm_get_le32(p, off) (i64, i64) i64
  ((raw_load_u8(p, off) ## i64) | ((raw_load_u8(p, off + 1) ## i64) << 8) | ((raw_load_u8(p, off + 2) ## i64) << 16) | ((raw_load_u8(p, off + 3) ## i64) << 24))

fn __qm_get_le64(p, off) (i64, i64) i64
  lo = (__qm_get_le32(p, off) ## u64) & 0xFFFF_FFFF
  hi = (__qm_get_le32(p, off + 4) ## u64) & 0xFFFF_FFFF
  (lo | (hi << 32)) ## i64

fn __qm_put_be16(p, off, v) (i64, i64, i64) i64
  raw_store_u8(p, off, ((v >> 8) & 0xFF) ## u8)
  raw_store_u8(p, off + 1, (v & 0xFF) ## u8)
  0

fn __qm_put_be32(p, off, v) (i64, i64, i64) i64
  u = v ## u64
  raw_store_u8(p, off, ((u >> 24) & 0xFF) ## u8)
  raw_store_u8(p, off + 1, ((u >> 16) & 0xFF) ## u8)
  raw_store_u8(p, off + 2, ((u >> 8) & 0xFF) ## u8)
  raw_store_u8(p, off + 3, (u & 0xFF) ## u8)
  0

fn __qm_put_be64(p, off, v) (i64, i64, i64) i64
  u = v ## u64
  __qm_put_be32(p, off, ((u >> 32) & 0xFFFF_FFFF) ## i64)
  __qm_put_be32(p, off + 4, (u & 0xFFFF_FFFF) ## i64)

fn __qm_get_be32(p, off) (i64, i64) i64
  (((raw_load_u8(p, off) ## i64) << 24) | ((raw_load_u8(p, off + 1) ## i64) << 16) | ((raw_load_u8(p, off + 2) ## i64) << 8) | (raw_load_u8(p, off + 3) ## i64))

fn __qm_get_be64(p, off) (i64, i64) i64
  hi = (__qm_get_be32(p, off) ## u64) & 0xFFFF_FFFF
  lo = (__qm_get_be32(p, off + 4) ## u64) & 0xFFFF_FFFF
  ((hi << 32) | lo) ## i64

fn __qm_i64_cstr(v, buf) (i64, i64) i64
  x = v
  neg = 0
  if x < 0
    neg = 1
    x = -x
  tmp = stack_alloc(32)
  n = 0
  if x == 0
    raw_store_u8(tmp, 0, 48)
    n = 1
  else
    while x > 0
      raw_store_u8(tmp, n, (48 + (x % 10)) ## u8)
      x = x / 10
      n += 1
  pos = 0
  if neg != 0
    raw_store_u8(buf, 0, 45)
    pos = 1
  i = 0
  while i < n
    raw_store_u8(buf, pos + i, raw_load_u8(tmp, n - 1 - i))
    i += 1
  raw_store_u8(buf, pos + n, 0)
  pos + n

fn __qm_pad8_dec(v, buf) (i64, i64) i64
  x = v
  i = 7
  while i >= 0
    raw_store_u8(buf, i, (48 + (x % 10)) ## u8)
    x = x / 10
    i -= 1
  raw_store_u8(buf, 8, 0)
  8

# ---- CMTime / CMTimeRange / CF & NS Builders ----

fn __qm_cmtime_make(out24, val, ts) (i64, i64, i64) i64
  raw_store_u64(out24, 0, val ## u64)
  raw_store_u32(out24, 8, ts ## u32)
  raw_store_u32(out24, 12, 1) # kCMTimeFlags_Valid = 1
  raw_store_u64(out24, 16, 0)
  out24

fn __qm_cmtime_invalid(out24) (i64) i64
  raw_memset(out24, 0, 24)
  out24

fn __qm_cmtime_pos_inf(out24) (i64) i64
  raw_memset(out24, 0, 24)
  raw_store_u32(out24, 12, 5) # Valid(1) | PositiveInfinity(4)
  out24

fn __qm_cmtime_is_valid(t24) (i64) i64
  (raw_load_u32(t24, 12) & 1) != 0 ? 1 : 0

fn __qm_cmtime_is_numeric(t24) (i64) i64
  fl = raw_load_u32(t24, 12) ## i64
  ((fl & 1) != 0 && (fl & 28) == 0 && raw_load_i32(t24, 8) > 0) ? 1 : 0

fn __qm_cmtime_seconds(t24) (i64) f64
  if __qm_cmtime_is_numeric(t24) == 0
    return ~0.0
  (raw_load_i64(t24, 0) ## f64) / (raw_load_i32(t24, 8) ## f64)

fn __qm_cmtime_convert_val(t24, new_ts) (i64, i64) i64
  if __qm_cmtime_is_numeric(t24) == 0 || new_ts <= 0
    return 0
  v = raw_load_i64(t24, 0) ## i128
  ts = (raw_load_i32(t24, 8) ## i64) ## i128
  nts = new_ts ## i128
  num = v * nts
  if num >= 0
    return ((num * 2 + ts) / (ts * 2)) ## i64
  ((-((-num) * 2 + ts) / (ts * 2))) ## i64

fn __qm_cmtime_wv(t24) (i64) i64
  if __qm_cmtime_is_numeric(t24) == 0
    return 0
  __qm_pair_wv(__wv_int(raw_load_i64(t24, 0)), __wv_int(raw_load_i32(t24, 8) ## i64))

fn __qm_c_ret_cmtime(fp, a0, out24) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fn = inttoptr i64 %fp to ptr
      %out = inttoptr i64 %out24 to ptr
      %p0 = inttoptr i64 %a0 to ptr
      call void %fn(ptr sret({ i64, i32, i32, i64 }) align 8 %out, ptr %p0)
      ret i64 0
  IR

fn __qm_msg_ret_cmtime(recv, sel_wv, out24) (i64, i64, i64) i64
  raw_memset(out24, 0, 24)
  if recv == 0
    return 0
  ms = raw_load_u64(__qm_init(), 120) ## i64
  sel = __qm_sel(sel_wv)
  on arm64
    return __qm_msg_ret_cmtime_arm64(ms, recv, sel, out24)
  0

fn __qm_msg_ret_cmtime_arm64(ms, recv, sel, out24) (i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fn = inttoptr i64 %ms to ptr
      %out = inttoptr i64 %out24 to ptr
      %r = inttoptr i64 %recv to ptr
      %s = inttoptr i64 %sel to ptr
      call void %fn(ptr sret({ i64, i32, i32, i64 }) align 8 %out, ptr %r, ptr %s)
      ret i64 0
  IR

fn __qm_msg_ret_cmtimerange(recv, sel_wv, out48) (i64, i64, i64) i64
  raw_memset(out48, 0, 48)
  if recv == 0
    return 0
  ms = raw_load_u64(__qm_init(), 120) ## i64
  sel = __qm_sel(sel_wv)
  on arm64
    return __qm_msg_ret_cmtimerange_arm64(ms, recv, sel, out48)
  0

fn __qm_msg_ret_cmtimerange_arm64(ms, recv, sel, out48) (i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fn = inttoptr i64 %ms to ptr
      %out = inttoptr i64 %out48 to ptr
      %r = inttoptr i64 %recv to ptr
      %s = inttoptr i64 %sel to ptr
      call void %fn(ptr sret([6 x i64]) align 8 %out, ptr %r, ptr %s)
      ret i64 0
  IR

fn __qm_msg_ret_cmtimemapping(recv, sel_wv, out96) (i64, i64, i64) i64
  raw_memset(out96, 0, 96)
  if recv == 0
    return 0
  ms = raw_load_u64(__qm_init(), 120) ## i64
  sel = __qm_sel(sel_wv)
  on arm64
    return __qm_msg_ret_cmtimemapping_arm64(ms, recv, sel, out96)
  0

fn __qm_msg_ret_cmtimemapping_arm64(ms, recv, sel, out96) (i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fn = inttoptr i64 %ms to ptr
      %out = inttoptr i64 %out96 to ptr
      %r = inttoptr i64 %recv to ptr
      %s = inttoptr i64 %sel to ptr
      call void %fn(ptr sret([12 x i64]) align 8 %out, ptr %r, ptr %s)
      ret i64 0
  IR

fn __qm_msg_pass_cmtime(recv, sel_wv, t24) (i64, i64, i64) i64
  if recv == 0
    return 0
  cp = stack_alloc(24)
  raw_memcpy(cp, t24, 24)
  on arm64
    return __qm_msg1(recv, sel_wv, cp)
  0

fn __qm_msg_pass_cmtimerange(recv, sel_wv, r48) (i64, i64, i64) i64
  if recv == 0
    return 0
  cp = stack_alloc(48)
  raw_memcpy(cp, r48, 48)
  on arm64
    return __qm_msg1(recv, sel_wv, cp)
  0

fn __qm_cfint(val) (i64) i64
  box = stack_alloc(8)
  raw_store_u64(box, 0, val ## u64)
  ffi_call_3(__qm_sym(__qm_cf(), wvalue_bits("CFNumberCreate")), 0, 4, box) # kCFNumberSInt64Type = 4

fn __qm_cfdbl(val) (f64) i64
  box = stack_alloc(8)
  raw_store_f64(box, 0, val)
  ffi_call_3(__qm_sym(__qm_cf(), wvalue_bits("CFNumberCreate")), 0, 6, box) # kCFNumberDoubleType = 6

fn __qm_cfdict_mut() () i64
  cf = __qm_cf()
  kc = __qm_sym(cf, wvalue_bits("kCFTypeDictionaryKeyCallBacks"))
  vc = __qm_sym(cf, wvalue_bits("kCFTypeDictionaryValueCallBacks"))
  ffi_call_4(__qm_sym(cf, wvalue_bits("CFDictionaryCreateMutable")), 0, 0, kc, vc)

fn __qm_cfdict_set(d, k, v) (i64, i64, i64) i64
  if d != 0 && k != 0 && v != 0
    ffi_call_3(__qm_sym(__qm_cf(), wvalue_bits("CFDictionarySetValue")), d, k, v)
  0

fn __qm_cfdict_get(d, k) (i64, i64) i64
  (d != 0 && k != 0) ? ffi_call_2(__qm_sym(__qm_cf(), wvalue_bits("CFDictionaryGetValue")), d, k) : 0

fn __qm_cfbool(on) (i64) i64
  __qm_const_ptr(__qm_cf(), on != 0 ? wvalue_bits("kCFBooleanTrue") : wvalue_bits("kCFBooleanFalse"))

fn __qm_nsnum_i64(v) (i64) i64
  __qm_msg1(__qm_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithLongLong:"), v)

fn __qm_nsnum_bool(on) (i64) i64
  __qm_msg1(__qm_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithBool:"), on != 0 ? 1 : 0)

fn __qm_nsdict_mut() () i64
  __qm_msg0(__qm_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("dictionary"))

fn __qm_nsdict_set(d, k, v) (i64, i64, i64) i64
  if d != 0 && k != 0 && v != 0
    __qm_msg2(d, wvalue_bits("setObject:forKey:"), v, k)
  0

# ---- Media Handle Registry (65536 slots, 24B per slot: ptr@0, gen@8 u32, kind@12 i32) ----
# __qm_state() slots used by Media:
#   [264] media_lock (pthread_mutex_t*)
#   [272] media_slots_ptr (lazily reallocated to 65536 * 16 bytes at [360], cursor@[368], live_counts[16]@[376..504])
#   [296] media_seg_bytes

fn __media_req_macos(fn_wv) (i64) i64
  if __qm_is_macos() == 0
    w_raise(w_str_concat(wvalue_bits("media needs macOS VideoToolbox/AVFoundation: "), w_str_concat(fn_wv, wvalue_bits(" is not available on this platform"))))
  0

fn __media_raise2(pfx_wv, msg_cstr) (i64, i64) i64
  w_raise(w_str_concat(pfx_wv, w_string(msg_cstr)))

fn __media_reg_base() () i64
  st = __qm_init()
  b = raw_load_u64(st, 360) ## i64
  if b != 0
    return b
  mtx = raw_load_u64(st, 264) ## i64
  pthread_mutex_lock(mtx)
  b = raw_load_u64(st, 360) ## i64
  if b == 0
    b = raw_calloc(65536, 16)
    raw_store_u64(st, 368, 1)
    raw_store_u64(st, 360, b ## u64)
  pthread_mutex_unlock(mtx)
  b

fn __media_kind_name_wv(kind) (i64) i64
  if kind == 1
    return wvalue_bits("encoder")
  if kind == 2
    return wvalue_bits("segment")
  if kind == 3
    return wvalue_bits("mux")
  if kind == 4
    return wvalue_bits("scaler")
  if kind == 5
    return wvalue_bits("decoder")
  if kind == 6
    return wvalue_bits("transcode")
  if kind == 7
    return wvalue_bits("audio player")
  if kind == 8
    return wvalue_bits("MIDI output")
  if kind == 9
    return wvalue_bits("MIDI input")
  if kind == 10
    return wvalue_bits("live sampler")
  if kind == 11
    return wvalue_bits("audio stream")
  if kind == 12
    return wvalue_bits("system video decoder")
  if kind == 13
    return wvalue_bits("system audio decoder")
  if kind == 14
    return wvalue_bits("video surface")
  wvalue_bits("?")

fn __media_handle_new(ptr, kind) (i64, i64) i64
  slots = __media_reg_base()
  st = __qm_state()
  mtx = raw_load_u64(st, 264) ## i64
  pthread_mutex_lock(mtx)
  tries = 0
  while tries < 65536
    cur = raw_load_u64(st, 368) ## i64
    nxt = cur + 1 >= 65536 ? 1 : cur + 1
    raw_store_u64(st, 368, nxt ## u64)
    ep = slots + cur * 16
    if raw_load_u64(ep, 0) == 0
      gen = ((raw_load_u32(ep, 8) ## i64) + 1) & 0x7FFF_FFFF
      if gen == 0
        gen = 1
      raw_store_u64(ep, 0, ptr ## u64)
      raw_store_u32(ep, 8, gen ## u32)
      raw_store_u32(ep, 12, kind ## u32)
      if kind > 0 && kind < 15
        raw_store_u64(st, 376 + kind * 8, (raw_load_i64(st, 376 + kind * 8) + 1) ## u64)
      pthread_mutex_unlock(mtx)
      return cur | ((gen ## i64) << 16)
    tries += 1
  pthread_mutex_unlock(mtx)
  w_raise(wvalue_bits("media: too many live handles (65535); release segments you no longer need"))
  0

fn __media_handle_peek(hv, kind) (i64, i64) i64
  v = 0 ## i64
  if __wv_is_int?(hv)
    v = __wv_as_int(hv)
  else
    u = hv ## u64
    if (u >> 48) == 0 && hv > 0 && hv != 1 && hv != 2
      v = hv
    else
      return 0
  s = v & 0xFFFF
  gen = ((v ## u64) >> 16) & 0xFFFF_FFFF
  if s <= 0 || s >= 65536
    return 0
  slots = __media_reg_base()
  st = __qm_state()
  mtx = raw_load_u64(st, 264) ## i64
  pthread_mutex_lock(mtx)
  ep = slots + s * 16
  p = 0 ## i64
  if raw_load_u64(ep, 0) != 0 && (raw_load_u32(ep, 8) ## u64) == gen && (raw_load_i32(ep, 12) ## i64) == kind
    p = raw_load_u64(ep, 0) ## i64
  pthread_mutex_unlock(mtx)
  p

fn __media_handle_get(hv, kind, what_wv) (i64, i64, i64) i64
  p = __media_handle_peek(hv, kind)
  if p == 0
    msg = w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, w_str_concat(wvalue_bits(": the "), w_str_concat(__media_kind_name_wv(kind), wvalue_bits(" is closed or the handle is unknown")))))
    w_raise(msg)
  p

fn __media_handle_drop(hv, kind) (i64, i64) i64
  v = 0 ## i64
  if __wv_is_int?(hv)
    v = __wv_as_int(hv)
  else
    u = hv ## u64
    if (u >> 48) == 0 && hv > 0 && hv != 1 && hv != 2
      v = hv
    else
      return 0
  s = v & 0xFFFF
  gen = ((v ## u64) >> 16) & 0xFFFF_FFFF
  if s <= 0 || s >= 65536
    return 0
  slots = __media_reg_base()
  st = __qm_state()
  mtx = raw_load_u64(st, 264) ## i64
  pthread_mutex_lock(mtx)
  ep = slots + s * 16
  if raw_load_u64(ep, 0) != 0 && (raw_load_u32(ep, 8) ## u64) == gen && (raw_load_i32(ep, 12) ## i64) == kind
    raw_store_u64(ep, 0, 0)
    if kind > 0 && kind < 15
      raw_store_u64(st, 376 + kind * 8, (raw_load_i64(st, 376 + kind * 8) - 1) ## u64)
  pthread_mutex_unlock(mtx)
  0

# The object's first word is its type tag, a released flag and six zero bytes, so an unboxed pixel address is not
# mistaken for one.
fn __media_is_metal_buffer(v) (i64) i64
  (__mg_unbox_typed(v, 15) != 0 && (raw_load_u64(v, 0) >> 16) == 0) ? 1 : 0

fn __media_pixels(v, off, avail_out, what_wv) (i64, i64, i64, i64) i64
  if off < 0
    w_raise(w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, wvalue_bits(": negative offset"))))
  if __wv_is_int?(v)
    a = __wv_as_int(v)
    if a == 0
      w_raise(w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, wvalue_bits(": null frame address"))))
    raw_store_u64(avail_out, 0, (-1) ## u64)
    return a + off
  if __wv_is_array?(v)
    am = WArrayMetaView.at(__wv_arr_ptr(v))
    if (am$ebits ## i64) != 8
      w_raise(w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, wvalue_bits(": pixels must be a ByteArray or u8[] (got an array of another element type)"))))
    sz = am$size ## i64
    if off > sz
      w_raise(w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, wvalue_bits(": offset is past the end"))))
    raw_store_u64(avail_out, 0, (sz - off) ## u64)
    return (am$slots ## i64) + (am$start ## i64) + off
  if __wv_is_mmap?(v)
    mv = WMmapMetaView.at(__wv_ptr(v))
    if mv$closed != 0
      w_raise(w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, wvalue_bits(": the Mmap is closed"))))
    msz = mv$size
    if off > msz
      w_raise(w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, wvalue_bits(": offset is past the end of the mapping"))))
    raw_store_u64(avail_out, 0, (msz - off) ## u64)
    return (mv$data ## i64) + off
  # A Metal buffer (core/metal's metal_buffer): its shared contents.
  if __media_is_metal_buffer(v) != 0
    bv = WMetalBufferObj.at(v)
    if bv$released != 0 || bv$handle == 0
      w_raise(w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, wvalue_bits(": the Metal buffer has been released"))))
    if off > bv$size
      w_raise(w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, wvalue_bits(": offset is past the end of the Metal buffer"))))
    raw_store_u64(avail_out, 0, (bv$size - off) ## u64)
    at = __mg_msg0(bv$handle ## i64, wvalue_bits("contents"))
    if at == 0
      w_raise(w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, wvalue_bits(": the CPU cannot see into this Metal buffer"))))
    return at + bv$offset + off
  # A byte view of a mapping (Mmap#as_u8, Mmap#view_at).
  if __mg_unbox_typed(v, 18) != 0 && raw_load_u32(v, 4) == 0
    bh = RawWBigArray.at(v)
    if (bh$ebits ## i64) != 8
      w_raise(w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, wvalue_bits(": pixels must be a ByteArray or u8[] (got an array of another element type)"))))
    if off > bh$size
      w_raise(w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, wvalue_bits(": offset is past the end"))))
    raw_store_u64(avail_out, 0, (bh$size - off) ## u64)
    return (bh$slots ## i64) + bh$start + off
  u = v ## u64
  if (u >> 48) == 0 && v > 2
    raw_store_u64(avail_out, 0, (-1) ## u64)
    return v + off
  w_raise(w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, wvalue_bits(": pixels must be an address (Canvas#data_pointer), a ByteArray, a u8[], an Mmap or a Metal buffer"))))
  0

# ---- Basic Capabilities & Stats ----

fn w_media_available() () i64
  Tungsten.export!("w_media_available")
  __qm_is_macos() != 0 ? 2 : 1

fn w_media_pid() () i64
  Tungsten.export!("w_media_pid")
  __media_req_macos(wvalue_bits("w_media_pid"))
  __wv_int(getpid())

fn __media_codec_name_wv(idx) (i64) i64
  if idx == 0
    return wvalue_bits("h264")
  if idx == 1
    return wvalue_bits("hevc")
  if idx == 2
    return wvalue_bits("hevc10")
  if idx == 3
    return wvalue_bits("prores422")
  if idx == 4
    return wvalue_bits("prores422hq")
  if idx == 5
    return wvalue_bits("prores422lt")
  wvalue_bits("prores422proxy")

fn __media_codec_fourcc(idx) (i64) i64
  if idx == 0
    return 0x61766331 # 'avc1'
  if idx == 1 || idx == 2
    return 0x68766331 # 'hvc1'
  if idx == 3
    return 0x6170636E # 'apcn'
  if idx == 4
    return 0x61706368 # 'apch'
  if idx == 5
    return 0x61706373 # 'apcs'
  0x6170636F # 'apco'

fn __media_codec_pix(idx) (i64) i64
  if idx == 0 || idx == 1
    return 0x34323076 # '420v' kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
  if idx == 2
    return 0x78343230 # 'x420' kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
  0x78343232 # 'x422' kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange

fn __media_codec_bits(idx) (i64) i64
  (idx == 0 || idx == 1) ? 8 : 10

fn __media_codec_vsub(idx) (i64) i64
  idx >= 3 ? 1 : 2

fn __media_codec_quality_ok(idx) (i64) i64
  idx <= 2 ? 1 : 0

fn __media_codec_profile_sym_wv(idx) (i64) i64
  if idx == 0
    return wvalue_bits("kVTProfileLevel_H264_High_AutoLevel")
  if idx == 1
    return wvalue_bits("kVTProfileLevel_HEVC_Main_AutoLevel")
  if idx == 2
    return wvalue_bits("kVTProfileLevel_HEVC_Main10_AutoLevel")
  0

fn __media_codec_find(cstr) (i64) i64
  if cstr == 0 || raw_load_u8(cstr, 0) == 0
    return 0
  i = 0
  while i < 7
    if __qm_cstr_eq_wv_ci(cstr, __media_codec_name_wv(i)) != 0
      return i
    i += 1
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("avc")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("h264_high")) != 0
    return 0
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("h265")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("hevc_main")) != 0
    return 1
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("hevc_main10")) != 0
    return 2
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("prores")) != 0
    return 3
  -1

fn __media_probe_vt_cb(a, b, st, fl, sb) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_media_probe_vt_cb", keep: true)
  gcw = w_gc_foreign_enter(0)
  r = __media_probe_vt_cb__cb_body(a, b, st, fl, sb)
  w_gc_foreign_leave(gcw)
  r

fn __media_probe_vt_cb__cb_body(a, b, st, fl, sb) (i64, i64, i64, i64, i64) i64
  0

fn __media_fp_probe_vt_cb() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_media_probe_vt_cb to i64)
  IR

fn w_media_codecs() () i64
  Tungsten.export!("w_media_codecs")
  __media_req_macos(wvalue_bits("w_media_codecs"))
  st = __qm_init()
  mtx = raw_load_u64(st, 264) ## i64
  pthread_mutex_lock(mtx)
  mask = raw_load_u64(st, 312) ## i64
  if mask == 0
    vt = __qm_vt()
    create_fp = __qm_sym(vt, wvalue_bits("VTCompressionSessionCreate"))
    setp_fp = __qm_sym(vt, wvalue_bits("VTSessionSetProperty"))
    inval_fp = __qm_sym(vt, wvalue_bits("VTCompressionSessionInvalidate"))
    hw_key = __qm_const_ptr(vt, wvalue_bits("kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder"))
    pl_key = __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_ProfileLevel"))
    bits = 0x100
    i = 0
    while i < 7
      spec = __qm_cfdict_mut()
      __qm_cfdict_set(spec, hw_key, __qm_cfbool(1))
      sess_box = stack_alloc(8)
      raw_store_u64(sess_box, 0, 0)
      rc = create_fp != 0 ? ffi_call_i32_10(create_fp, 0, 1920, 1080, __media_codec_fourcc(i), spec, 0, 0, __media_fp_probe_vt_cb(), 0, sess_box) : -1
      __qm_cfrelease(spec)
      sess = raw_load_u64(sess_box, 0) ## i64
      ok = (rc == 0 && sess != 0) ? 1 : 0
      if sess != 0
        psym = __media_codec_profile_sym_wv(i)
        if ok != 0 && psym != 0
          pval = __qm_const_ptr(vt, psym)
          if pval != 0 && ffi_call_i32_3(setp_fp, sess, pl_key, pval) != 0
            ok = 0
        ffi_call_1(inval_fp, sess)
        __qm_cfrelease(sess)
      if ok != 0
        bits = bits | (1 << i)
      i += 1
    mask = bits
    raw_store_u64(st, 312, mask ## u64)
  pthread_mutex_unlock(mtx)
  out = w_array_new_empty()
  i = 0
  while i < 7
    if (mask & (1 << i)) != 0
      out = w_array_push(out, __media_codec_name_wv(i))
    i += 1
  out

fn w_media_stats() () i64
  Tungsten.export!("w_media_stats")
  __media_req_macos(wvalue_bits("w_media_stats"))
  __media_reg_base()
  st = __qm_state()
  mtx = raw_load_u64(st, 264) ## i64
  pthread_mutex_lock(mtx)
  enc = raw_load_i64(st, 376 + 1 * 8)
  seg = raw_load_i64(st, 376 + 2 * 8)
  mux = raw_load_i64(st, 376 + 3 * 8)
  bytes = __qm_atomic_load_i64(st + 296)
  pthread_mutex_unlock(mtx)
  a = w_array_new_empty()
  a = w_array_push(a, __wv_int(enc))
  a = w_array_push(a, __wv_int(seg))
  a = w_array_push(a, __wv_int(bytes))
  w_array_push(a, __wv_int(mux))

# ==============================================================================
# Bit-Exact BT.709 RGB -> Y'CbCr Converter (w_media_convert)
# ==============================================================================
# MConv struct (112 bytes):
#   [0] src, [8] sstride, [16] bpp(i32), [20] ro(i32), [24] go(i32), [28] bo(i32),
#   [32] w(i32), [36] h(i32), [40] yp, [48] ystride, [56] cp, [64] cstride,
#   [72] bits(i32), [76] hsub(i32), [80] vsub(i32), [84] siting(i32), [88] bands(i32)

fn __media_input_layout(cstr, bpp_o, ro_o, go_o, bo_o) (i64, i64, i64, i64, i64) i64
  if cstr == 0 || raw_load_u8(cstr, 0) == 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("rgba")) != 0
    raw_store_u32(bpp_o, 0, 4)
    raw_store_u32(ro_o, 0, 0)
    raw_store_u32(go_o, 0, 1)
    raw_store_u32(bo_o, 0, 2)
    return 1
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("bgra")) != 0
    raw_store_u32(bpp_o, 0, 4)
    raw_store_u32(ro_o, 0, 2)
    raw_store_u32(go_o, 0, 1)
    raw_store_u32(bo_o, 0, 0)
    return 1
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("argb")) != 0
    raw_store_u32(bpp_o, 0, 4)
    raw_store_u32(ro_o, 0, 1)
    raw_store_u32(go_o, 0, 2)
    raw_store_u32(bo_o, 0, 3)
    return 1
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("rgb24")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("rgb")) != 0
    raw_store_u32(bpp_o, 0, 3)
    raw_store_u32(ro_o, 0, 0)
    raw_store_u32(go_o, 0, 1)
    raw_store_u32(bo_o, 0, 2)
    return 1
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("bgr24")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("bgr")) != 0
    raw_store_u32(bpp_o, 0, 3)
    raw_store_u32(ro_o, 0, 2)
    raw_store_u32(go_o, 0, 1)
    raw_store_u32(bo_o, 0, 0)
    return 1
  0

fn __media_siting_id(cstr) (i64) i64
  if cstr == 0 || raw_load_u8(cstr, 0) == 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("left")) != 0
    return 0
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("center")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("centre")) != 0
    return 1
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("topleft")) != 0
    return 2
  -1

fn __media_fixc(v) (f64) i64
  # llround(v * 2^22): v is positive in all MFix coefficients
  ((v * ~4194304.0 + ~0.5).floor ## i64) & 0xFFFF_FFFF

fn __media_luma_exact(mc, p) (i64, i64) i64
  kr = ~0.2126
  kb = ~0.0722
  kg = ~1.0 - kr - kb
  r = (raw_load_u8(p, raw_load_i32(mc, 20) ## i64) ## f64) / ~255.0
  g = (raw_load_u8(p, raw_load_i32(mc, 24) ## i64) ## f64) / ~255.0
  b = (raw_load_u8(p, raw_load_i32(mc, 28) ## i64) ## f64) / ~255.0
  e = __qm_fma(kb, b, kr * r + kg * g)
  if raw_load_i32(mc, 72) == 8
    v = (__qm_fma(e, ~219.0, ~16.0) + ~0.5) ## i64
    return v < 1 ? 1 : (v > 254 ? 254 : v)
  v10 = (__qm_fma(e, ~876.0, ~64.0) + ~0.5) ## i64
  v10 < 4 ? 4 : (v10 > 1019 ? 1019 : v10)

fn __media_taps_fill(sub, cosited, out_taps40) (i64, i64, i64) i64
  # out_taps40: [0] n(i64), [8..32] off0..2(i32), [24..48] wt0..2(f64) -> use 48 bytes: [0] n, [8] o0, [12] o1, [16] o2, [24] w0, [32] w1, [40] w2
  if sub == 1
    raw_store_u64(out_taps40, 0, 1)
    raw_store_u32(out_taps40, 8, 0)
    raw_store_f64(out_taps40, 24, ~1.0)
    return 1
  if cosited != 0
    raw_store_u64(out_taps40, 0, 3)
    raw_store_u32(out_taps40, 8, (-1) ## u32)
    raw_store_u32(out_taps40, 12, 0)
    raw_store_u32(out_taps40, 16, 1)
    raw_store_f64(out_taps40, 24, ~0.25)
    raw_store_f64(out_taps40, 32, ~0.5)
    raw_store_f64(out_taps40, 40, ~0.25)
    return 4
  raw_store_u64(out_taps40, 0, 2)
  raw_store_u32(out_taps40, 8, 0)
  raw_store_u32(out_taps40, 12, 1)
  raw_store_f64(out_taps40, 24, ~0.5)
  raw_store_f64(out_taps40, 32, ~0.5)
  2

fn __media_chroma_exact(mc, ht, vt, ci, cj, out_cbcr16) (i64, i64, i64, i64, i64, i64) i64
  kr = ~0.2126
  kb = ~0.0722
  kg = ~1.0 - kr - kb
  w = raw_load_i32(mc, 32) ## i64
  h = raw_load_i32(mc, 36) ## i64
  bpp = raw_load_i32(mc, 16) ## i64
  ro = raw_load_i32(mc, 20) ## i64
  go = raw_load_i32(mc, 24) ## i64
  bo = raw_load_i32(mc, 28) ## i64
  hsub = raw_load_i32(mc, 76) ## i64
  vsub = raw_load_i32(mc, 80) ## i64
  src = raw_load_i64(mc, 0)
  ss = raw_load_i64(mc, 8)
  vn = raw_load_i64(vt, 0)
  hn = raw_load_i64(ht, 0)
  sr = ~0.0
  sg = ~0.0
  sb = ~0.0
  b = 0
  while b < vn
    yy = cj * vsub + (raw_load_i32(vt, 8 + b * 4) ## i64)
    if yy < 0
      yy = 0
    elsif yy >= h
      yy = h - 1
    row = src + yy * ss
    vw = raw_load_f64(vt, 24 + b * 8)
    a = 0
    while a < hn
      xx = ci * hsub + (raw_load_i32(ht, 8 + a * 4) ## i64)
      if xx < 0
        xx = 0
      elsif xx >= w
        xx = w - 1
      wt = raw_load_f64(ht, 24 + a * 8) * vw
      px = row + xx * bpp
      sr += wt * ((raw_load_u8(px, ro) ## f64) / ~255.0)
      sg += wt * ((raw_load_u8(px, go) ## f64) / ~255.0)
      sb += wt * ((raw_load_u8(px, bo) ## f64) / ~255.0)
      a += 1
    b += 1
  yv = __qm_fma(kb, sb, kr * sr + kg * sg)
  cbd = ~2.0 * (~1.0 - kb)
  crd = ~2.0 * (~1.0 - kr)
  bits = raw_load_i32(mc, 72) ## i64
  cs = bits == 8 ? ~224.0 : ~896.0
  co = bits == 8 ? ~128.0 : ~512.0
  lo = bits == 8 ? 1 : 4
  hi = bits == 8 ? 254 : 1019
  cb = (__qm_fma((sb - yv) / cbd, cs, co) + ~0.5) ## i64
  cr = (__qm_fma((sr - yv) / crd, cs, co) + ~0.5) ## i64
  if cb < lo
    cb = lo
  elsif cb > hi
    cb = hi
  if cr < lo
    cr = lo
  elsif cr > hi
    cr = hi
  raw_store_u64(out_cbcr16, 0, cb ## u64)
  raw_store_u64(out_cbcr16, 8, cr ## u64)
  0

fn __media_conv_band(mc, band) (i64, i64) i64
  Tungsten.export!("__w_media_conv_band", keep: true)
  gcw = w_gc_foreign_enter(0)
  r = __media_conv_band__cb_body(mc, band)
  w_gc_foreign_leave(gcw)
  r

# Pack RGB in three 16-bit lanes. The left-sited 4:2:0 filter sums at
# most 8 * 255 per channel, so one integer add handles all three.
fn __media_rgb_lanes(ptr) (i64) i64
  Tungsten.alwaysinline!
  p = raw_load_u32(ptr, 0) ## i64
  (p & 0xFF00FF) | ((p & 0xFF00) << 24)

fn __media_conv_band__cb_body(mc, band) (i64, i64) i64
  w = raw_load_i32(mc, 32) ## i64
  h = raw_load_i32(mc, 36) ## i64
  hsub = raw_load_i32(mc, 76) ## i64
  vsub = raw_load_i32(mc, 80) ## i64
  bands = raw_load_i32(mc, 88) ## i64
  ch = (h + vsub - 1) / vsub
  cw = (w + hsub - 1) / hsub
  j0 = ch * band / bands
  j1 = ch * (band + 1) / bands
  if j0 >= j1
    return 0
  siting = raw_load_i32(mc, 84) ## i64
  ht = stack_alloc(48)
  vt = stack_alloc(48)
  dh = __media_taps_fill(hsub, siting != 1 ? 1 : 0, ht)
  dv = __media_taps_fill(vsub, siting == 2 ? 1 : 0, vt)
  d_tot = dh * dv
  bits = raw_load_i32(mc, 72) ## i64
  m = bits == 8 ? ~1.0 : ~4.0
  kr = ~0.2126
  kb = ~0.0722
  kg = ~1.0 - kr - kb
  ys = ~219.0 * m
  yo_f = ~16.0 * m
  cs = ~224.0 * m
  co_f = ~128.0 * m
  yr = __media_fixc(ys * kr / ~255.0)
  yg = __media_fixc(ys * kg / ~255.0)
  yb = __media_fixc(ys * kb / ~255.0)
  yo = __media_fixc(yo_f + ~0.5)
  cbd = ~2.0 * (~1.0 - kb)
  crd = ~2.0 * (~1.0 - kr)
  u_den = ~255.0 * (d_tot ## f64)
  cbb = __media_fixc(cs * (~1.0 - kb) / (cbd * u_den))
  cbr = __media_fixc(cs * kr / (cbd * u_den))
  cbg = __media_fixc(cs * kg / (cbd * u_den))
  crr = __media_fixc(cs * (~1.0 - kr) / (crd * u_den))
  crg = __media_fixc(cs * kg / (crd * u_den))
  crb = __media_fixc(cs * kb / (crd * u_den))
  co = __media_fixc(co_f + ~0.5)

  src = raw_load_i64(mc, 0)
  ss = raw_load_i64(mc, 8)
  bpp = raw_load_i32(mc, 16) ## i64
  ro = raw_load_i32(mc, 20) ## i64
  go = raw_load_i32(mc, 24) ## i64
  bo = raw_load_i32(mc, 28) ## i64
  yp = raw_load_i64(mc, 40)
  ys_str = raw_load_i64(mc, 48)
  cp = raw_load_i64(mc, 56)
  cs_str = raw_load_i64(mc, 64)

  fix_mask = 0x3F_FFFF
  yguard = 1024
  ylim = fix_mask - 2 * yguard
  cguard = 8192
  clim = fix_mask - 2 * cguard

  hw = stack_alloc(16)
  vw = stack_alloc(16)
  hn = raw_load_i64(ht, 0)
  vn = raw_load_i64(vt, 0)
  if hn == 3
    raw_store_u32(hw, 0, 1)
    raw_store_u32(hw, 4, 2)
    raw_store_u32(hw, 8, 1)
  elsif hn == 2
    raw_store_u32(hw, 0, 1)
    raw_store_u32(hw, 4, 1)
  else
    raw_store_u32(hw, 0, 1)
  if vn == 3
    raw_store_u32(vw, 0, 1)
    raw_store_u32(vw, 4, 2)
    raw_store_u32(vw, 8, 1)
  elsif vn == 2
    raw_store_u32(vw, 0, 1)
    raw_store_u32(vw, 4, 1)
  else
    raw_store_u32(vw, 0, 1)

  cbcr = stack_alloc(16)
  packed_rgba = bpp == 4 && ro == 0 && go == 1 && bo == 2 && hn == 3 && vn == 2
  j = j0
  while j < j1
    k = 0
    while k < vsub
      y = j * vsub + k
      if y < h
        srow = src + y * ss
        yrow = yp + y * ys_str
        x = 0
        while x < w
          px = srow + x * bpp
          v = (yr * (raw_load_u8(px, ro) ## i64) + yg * (raw_load_u8(px, go) ## i64) + yb * (raw_load_u8(px, bo) ## i64) + yo) & 0xFFFF_FFFF
          code = v >> 22
          rem = ((v & fix_mask) - yguard) & 0xFFFF_FFFF
          if rem > ylim
            code = __media_luma_exact(mc, px)
          if bits == 8
            raw_store_u8(yrow, x, code ## u8)
          else
            raw_store_u16(yrow, x * 2, (code << 6) ## u16)
          x += 1
      k += 1

    crow = cp + j * cs_str
    left_fast = (hn == 3 && (vn == 2 || vn == 1)) ? 1 : 0
    r0 = src + (j * vsub) * ss
    y1 = j * vsub + 1
    r1 = vn == 2 ? (src + (y1 >= h ? h - 1 : y1) * ss) : r0
    prev = 0
    ci = 0
    while ci < cw
      sr_i = 0
      sg_i = 0
      sb_i = 0
      if packed_rgba
        pos = ci * 8
        mid = __media_rgb_lanes(r0 + pos) + __media_rgb_lanes(r1 + pos)
        if ci == 0
          prev = mid
        right = mid
        if 2 * ci + 1 < w
          right = __media_rgb_lanes(r0 + pos + 4) + __media_rgb_lanes(r1 + pos + 4)
        rgb = prev + 2 * mid + right
        prev = right
        sr_i = rgb & 0xFFFF
        sg_i = rgb >> 32
        sb_i = (rgb >> 16) & 0xFFFF
      elsif left_fast != 0
        xx = 2 * ci
        xl = xx > 0 ? xx - 1 : 0
        xr = xx + 1 < w ? xx + 1 : w - 1
        a0 = r0 + xl * bpp
        b0 = r0 + xx * bpp
        c0 = r0 + xr * bpp
        sr_i = (raw_load_u8(a0, ro) ## i64) + 2 * (raw_load_u8(b0, ro) ## i64) + (raw_load_u8(c0, ro) ## i64)
        sg_i = (raw_load_u8(a0, go) ## i64) + 2 * (raw_load_u8(b0, go) ## i64) + (raw_load_u8(c0, go) ## i64)
        sb_i = (raw_load_u8(a0, bo) ## i64) + 2 * (raw_load_u8(b0, bo) ## i64) + (raw_load_u8(c0, bo) ## i64)
        if vn == 2
          a1 = r1 + xl * bpp
          b1 = r1 + xx * bpp
          c1 = r1 + xr * bpp
          sr_i += (raw_load_u8(a1, ro) ## i64) + 2 * (raw_load_u8(b1, ro) ## i64) + (raw_load_u8(c1, ro) ## i64)
          sg_i += (raw_load_u8(a1, go) ## i64) + 2 * (raw_load_u8(b1, go) ## i64) + (raw_load_u8(c1, go) ## i64)
          sb_i += (raw_load_u8(a1, bo) ## i64) + 2 * (raw_load_u8(b1, bo) ## i64) + (raw_load_u8(c1, bo) ## i64)
      else
        b = 0
        while b < vn
          yy = j * vsub + (raw_load_i32(vt, 8 + b * 4) ## i64)
          if yy < 0
            yy = 0
          elsif yy >= h
            yy = h - 1
          row = src + yy * ss
          vw_b = raw_load_u32(vw, b * 4) ## i64
          a = 0
          while a < hn
            xx = ci * hsub + (raw_load_i32(ht, 8 + a * 4) ## i64)
            if xx < 0
              xx = 0
            elsif xx >= w
              xx = w - 1
            px = row + xx * bpp
            wt = (raw_load_u32(hw, a * 4) ## i64) * vw_b
            sr_i += wt * (raw_load_u8(px, ro) ## i64)
            sg_i += wt * (raw_load_u8(px, go) ## i64)
            sb_i += wt * (raw_load_u8(px, bo) ## i64)
            a += 1
          b += 1
      vb = (co + cbb * sb_i - cbr * sr_i - cbg * sg_i) & 0xFFFF_FFFF
      vr = (co + crr * sr_i - crg * sg_i - crb * sb_i) & 0xFFFF_FFFF
      cb_code = vb >> 22
      cr_code = vr >> 22
      tb = ((vb & fix_mask) - cguard) & 0xFFFF_FFFF
      tr = ((vr & fix_mask) - cguard) & 0xFFFF_FFFF
      if tb > clim || tr > clim
        __media_chroma_exact(mc, ht, vt, ci, j, cbcr)
        cb_code = raw_load_i64(cbcr, 0)
        cr_code = raw_load_i64(cbcr, 8)
      if bits == 8
        raw_store_u8(crow, 2 * ci, cb_code ## u8)
        raw_store_u8(crow, 2 * ci + 1, cr_code ## u8)
      else
        raw_store_u16(crow, 4 * ci, (cb_code << 6) ## u16)
        raw_store_u16(crow, 4 * ci + 2, (cr_code << 6) ## u16)
      ci += 1
    j += 1
  0

fn __media_fp_conv_band() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_media_conv_band to i64)
  IR

fn __media_convert_run(mc) (i64) i64
  h = raw_load_i32(mc, 36) ## i64
  vsub = raw_load_i32(mc, 80) ## i64
  ch = (h + vsub - 1) / vsub
  bands = ch < 16 ? 1 : 16
  raw_store_u32(mc, 88, bands ## u32)
  __qm_dispatch_apply(bands, mc, __media_fp_conv_band())

fn w_media_convert(srcv, wv, hv, stridev, inv, outv, sitev) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_media_convert")
  __media_req_macos(wvalue_bits("w_media_convert"))
  in_b = stack_alloc(32)
  out_b = stack_alloc(32)
  site_b = stack_alloc(32)
  __qm_str_copy(inv, in_b, 32)
  __qm_str_copy(outv, out_b, 32)
  __qm_str_copy(sitev, site_b, 32)
  mc = stack_alloc(112)
  raw_memset(mc, 0, 112)
  if __media_input_layout(in_b, mc + 16, mc + 20, mc + 24, mc + 28) == 0
    w_raise(w_str_concat(wvalue_bits("media.convert: unknown input layout '"), w_str_concat(w_string(in_b), wvalue_bits("' (rgba, bgra, argb, rgb24, bgr24)"))))
  w = __qm_int(wv, 0, wvalue_bits("width"))
  h = __qm_int(hv, 0, wvalue_bits("height"))
  if w <= 0 || h <= 0
    w_raise(wvalue_bits("media.convert: bad size"))
  bpp = raw_load_i32(mc, 16) ## i64
  sstride = __qm_int(stridev, w * bpp, wvalue_bits("stride"))
  avail_box = stack_alloc(8)
  src = __media_pixels(srcv, 0, avail_box, wvalue_bits("convert"))
  avail = raw_load_i64(avail_box, 0)
  if avail >= 0 && (sstride * (h - 1) + w * bpp) > avail
    w_raise(wvalue_bits("media.convert: source buffer too short for frame"))
  siting = __media_siting_id(site_b)
  if siting < 0
    w_raise(w_str_concat(wvalue_bits("media.convert: unknown siting '"), w_str_concat(w_string(site_b), wvalue_bits("' (left, center, topleft)"))))
  bits = 8
  vsub = 2
  if __qm_cstr_eq_wv_ci(out_b, wvalue_bits("nv12")) != 0
    bits = 8
    vsub = 2
  elsif __qm_cstr_eq_wv_ci(out_b, wvalue_bits("p010")) != 0
    bits = 10
    vsub = 2
  elsif __qm_cstr_eq_wv_ci(out_b, wvalue_bits("nv16")) != 0
    bits = 8
    vsub = 1
  elsif __qm_cstr_eq_wv_ci(out_b, wvalue_bits("p210")) != 0
    bits = 10
    vsub = 1
  else
    w_raise(w_str_concat(wvalue_bits("media.convert: unknown output '"), w_str_concat(w_string(out_b), wvalue_bits("' (nv12, p010, nv16, p210)"))))
  bps = bits == 8 ? 1 : 2
  cw = (w + 1) / 2
  ch = (h + vsub - 1) / vsub
  ysz = w * h * bps
  csz = cw * 2 * ch * bps
  res = w_bytes_new(ysz + csz)
  am = WArrayMetaView.at(__wv_arr_ptr(res))
  buf = am$slots ## i64
  raw_store_u64(mc, 0, src ## u64)
  raw_store_u64(mc, 8, sstride ## u64)
  raw_store_u32(mc, 32, w ## u32)
  raw_store_u32(mc, 36, h ## u32)
  raw_store_u64(mc, 40, buf ## u64)
  raw_store_u64(mc, 48, (w * bps) ## u64)
  raw_store_u64(mc, 56, (buf + ysz) ## u64)
  raw_store_u64(mc, 64, (cw * 2 * bps) ## u64)
  raw_store_u32(mc, 72, bits ## u32)
  raw_store_u32(mc, 76, 2)
  raw_store_u32(mc, 80, vsub ## u32)
  raw_store_u32(mc, 84, siting ## u32)
  __media_convert_run(mc)
  res

# ==============================================================================
# H.264 / HEVC SPS & VUI Bitstream Parser (w_media_parse_sps)
# ==============================================================================
# MBits (32B): [0] p, [8] n, [16] pos, [24] err
# WMediaVui (104B = 26 * i32):
#   0:ok, 4:profile, 8:level, 12:bit_depth, 16:chroma_format, 20:width, 24:height,
#   28:vui_present, 32:video_sig_present, 36:full_range, 40:colour_desc_present,
#   44:primaries, 48:transfer, 52:matrix, 56:chroma_loc_present, 60:chroma_loc_top,
#   64:chroma_loc_bottom, 68:timing_present, 72:num_units_in_tick(u32), 76:time_scale(u32),
#   80:poc_type, 84:max_ref_frames, 88:sps_count, 92:pps_count, 96:vps_count

fn __mb_u(b, k_in) (i64, i64) i64
  v = 0
  k = k_in
  n_bits = raw_load_i64(b, 8) * 8
  p = raw_load_i64(b, 0)
  pos = raw_load_i64(b, 16)
  while k > 0
    if pos >= n_bits
      raw_store_u64(b, 24, 1)
      raw_store_u64(b, 16, pos ## u64)
      return 0
    bit = ((raw_load_u8(p, pos >> 3) ## i64) >> (7 - (pos & 7))) & 1
    v = (v << 1) | bit
    pos += 1
    k -= 1
  raw_store_u64(b, 16, pos ## u64)
  v

fn __mb_ue(b) (i64) i64
  lz = 0
  while __mb_u(b, 1) == 0
    lz += 1
    if raw_load_i64(b, 24) != 0 || lz > 31
      raw_store_u64(b, 24, 1)
      return 0
  lz == 0 ? 0 : (((1 << lz) - 1) + __mb_u(b, lz))

fn __mb_se(b) (i64) i64
  k = __mb_ue(b)
  (k & 1) != 0 ? ((k + 1) / 2) : (-(k / 2))

fn __media_rbsp(nal, len, skip, out_len) (i64, i64, i64, i64) i64
  o = malloc(len + 1)
  n = 0
  zeros = 0
  i = skip
  while i < len
    by = raw_load_u8(nal, i) ## i64
    if zeros >= 2 && by == 3
      zeros = 0
      i += 1
      next
    zeros = by == 0 ? (zeros + 1) : 0
    raw_store_u8(o, n, by ## u8)
    n += 1
    i += 1
  raw_store_u64(out_len, 0, n ## u64)
  o

fn __media_vui_common(b, v) (i64, i64) i64
  raw_store_u32(v, 28, 1)
  if __mb_u(b, 1) != 0
    if __mb_u(b, 8) == 255
      __mb_u(b, 16)
      __mb_u(b, 16)
  if __mb_u(b, 1) != 0
    __mb_u(b, 1)
  vsig = __mb_u(b, 1)
  raw_store_u32(v, 32, vsig ## u32)
  if vsig != 0
    __mb_u(b, 3)
    raw_store_u32(v, 36, __mb_u(b, 1) ## u32)
    cd = __mb_u(b, 1)
    raw_store_u32(v, 40, cd ## u32)
    if cd != 0
      raw_store_u32(v, 44, __mb_u(b, 8) ## u32)
      raw_store_u32(v, 48, __mb_u(b, 8) ## u32)
      raw_store_u32(v, 52, __mb_u(b, 8) ## u32)
  cloc = __mb_u(b, 1)
  raw_store_u32(v, 56, cloc ## u32)
  if cloc != 0
    raw_store_u32(v, 60, __mb_ue(b) ## u32)
    raw_store_u32(v, 64, __mb_ue(b) ## u32)
  0

fn __media_h264_scaling(b, sz) (i64, i64) i64
  last = 8
  nxt = 8
  j = 0
  while j < sz
    if nxt != 0
      d = __mb_se(b)
      nxt = ((last + d + 256) % 256 + 256) % 256
    last = nxt == 0 ? last : nxt
    j += 1
  0

fn __media_parse_h264_sps(r, n, v) (i64, i64, i64) i64
  b = stack_alloc(32)
  raw_store_u64(b, 0, r ## u64)
  raw_store_u64(b, 8, n ## u64)
  raw_store_u64(b, 16, 0)
  raw_store_u64(b, 24, 0)
  prof = __mb_u(b, 8)
  raw_store_u32(v, 4, prof ## u32)
  __mb_u(b, 8)
  raw_store_u32(v, 8, __mb_u(b, 8) ## u32)
  __mb_ue(b)
  raw_store_u32(v, 16, 1)
  raw_store_u32(v, 12, 8)
  if prof == 100 || prof == 110 || prof == 122 || prof == 244 || prof == 44 || prof == 83 || prof == 86 || prof == 118 || prof == 128 || prof == 138 || prof == 139 || prof == 134 || prof == 135
    cf = __mb_ue(b)
    raw_store_u32(v, 16, cf ## u32)
    if cf == 3
      __mb_u(b, 1)
    raw_store_u32(v, 12, (8 + __mb_ue(b)) ## u32)
    __mb_ue(b)
    __mb_u(b, 1)
    if __mb_u(b, 1) != 0
      lists = cf != 3 ? 8 : 12
      i = 0
      while i < lists
        if __mb_u(b, 1) != 0
          __media_h264_scaling(b, i < 6 ? 16 : 64)
        i += 1
  __mb_ue(b)
  poc = __mb_ue(b)
  raw_store_u32(v, 80, poc ## u32)
  if poc == 0
    __mb_ue(b)
  elsif poc == 1
    __mb_u(b, 1)
    __mb_se(b)
    __mb_se(b)
    cnt = __mb_ue(b)
    i = 0
    while i < cnt && raw_load_i64(b, 24) == 0
      __mb_se(b)
      i += 1
  raw_store_u32(v, 84, __mb_ue(b) ## u32)
  __mb_u(b, 1)
  wmb = __mb_ue(b) + 1
  hmap = __mb_ue(b) + 1
  fmo = __mb_u(b, 1)
  if fmo == 0
    __mb_u(b, 1)
  __mb_u(b, 1)
  cl = 0
  cr = 0
  ct = 0
  cbm = 0
  if __mb_u(b, 1) != 0
    cl = __mb_ue(b)
    cr = __mb_ue(b)
    ct = __mb_ue(b)
    cbm = __mb_ue(b)
  cf2 = raw_load_i32(v, 16) ## i64
  cux = (cf2 == 0 || cf2 == 3) ? 1 : 2
  cuy = (cf2 == 1 ? 2 : 1) * (2 - fmo)
  raw_store_u32(v, 20, (wmb * 16 - cux * (cl + cr)) ## u32)
  raw_store_u32(v, 24, ((2 - fmo) * hmap * 16 - cuy * (ct + cbm)) ## u32)
  if __mb_u(b, 1) != 0
    __media_vui_common(b, v)
    tp = __mb_u(b, 1)
    raw_store_u32(v, 68, tp ## u32)
    if tp != 0
      raw_store_u32(v, 72, __mb_u(b, 32) ## u32)
      raw_store_u32(v, 76, __mb_u(b, 32) ## u32)
  raw_store_u32(v, 0, raw_load_i64(b, 24) == 0 ? 1 : 0)
  0

fn __media_hevc_ptl(b, msl, v) (i64, i64, i64) i64
  __mb_u(b, 2)
  __mb_u(b, 1)
  raw_store_u32(v, 4, __mb_u(b, 5) ## u32)
  __mb_u(b, 32)
  __mb_u(b, 16)
  __mb_u(b, 16)
  __mb_u(b, 16)
  raw_store_u32(v, 8, __mb_u(b, 8) ## u32)
  prof = stack_alloc(32)
  lev = stack_alloc(32)
  i = 0
  while i < msl
    raw_store_u32(prof, i * 4, __mb_u(b, 1) ## u32)
    raw_store_u32(lev, i * 4, __mb_u(b, 1) ## u32)
    i += 1
  if msl > 0
    i = msl
    while i < 8
      __mb_u(b, 2)
      i += 1
  i = 0
  while i < msl
    if raw_load_u32(prof, i * 4) != 0
      __mb_u(b, 32)
      __mb_u(b, 32)
      __mb_u(b, 24)
    if raw_load_u32(lev, i * 4) != 0
      __mb_u(b, 8)
    i += 1
  0

fn __media_hevc_scaling(b) (i64) i64
  sz = 0
  while sz < 4
    step = sz == 3 ? 3 : 1
    m = 0
    while m < 6
      if __mb_u(b, 1) == 0
        __mb_ue(b)
      else
        coef = 1 << (4 + (sz << 1))
        if coef > 64
          coef = 64
        if sz > 1
          __mb_se(b)
        i = 0
        while i < coef && raw_load_i64(b, 24) == 0
          __mb_se(b)
          i += 1
      m += step
    sz += 1
  0

fn __media_parse_hevc_sps(r, n, v) (i64, i64, i64) i64
  b = stack_alloc(32)
  raw_store_u64(b, 0, r ## u64)
  raw_store_u64(b, 8, n ## u64)
  raw_store_u64(b, 16, 0)
  raw_store_u64(b, 24, 0)
  __mb_u(b, 4)
  msl = __mb_u(b, 3)
  __mb_u(b, 1)
  __media_hevc_ptl(b, msl, v)
  __mb_ue(b)
  cf = __mb_ue(b)
  raw_store_u32(v, 16, cf ## u32)
  if cf == 3
    __mb_u(b, 1)
  w = __mb_ue(b)
  h = __mb_ue(b)
  if __mb_u(b, 1) != 0
    sx = (cf == 1 || cf == 2) ? 2 : 1
    sy = cf == 1 ? 2 : 1
    l = __mb_ue(b)
    rr = __mb_ue(b)
    t = __mb_ue(b)
    bo = __mb_ue(b)
    w -= sx * (l + rr)
    h -= sy * (t + bo)
  raw_store_u32(v, 20, w ## u32)
  raw_store_u32(v, 24, h ## u32)
  raw_store_u32(v, 12, (8 + __mb_ue(b)) ## u32)
  __mb_ue(b)
  log2_poc = __mb_ue(b) + 4
  sub_info = __mb_u(b, 1)
  i = sub_info != 0 ? 0 : msl
  while i <= msl && raw_load_i64(b, 24) == 0
    dec = __mb_ue(b)
    __mb_ue(b)
    __mb_ue(b)
    if i == msl
      raw_store_u32(v, 84, (dec + 1) ## u32)
    i += 1
  i = 0
  while i < 6
    __mb_ue(b)
    i += 1
  if __mb_u(b, 1) != 0
    if __mb_u(b, 1) != 0
      __media_hevc_scaling(b)
  __mb_u(b, 1)
  __mb_u(b, 1)
  if __mb_u(b, 1) != 0
    __mb_u(b, 4)
    __mb_u(b, 4)
    __mb_ue(b)
    __mb_ue(b)
    __mb_u(b, 1)
  nst = __mb_ue(b)
  if nst > 64
    raw_store_u64(b, 24, 1)
    nst = 0
  ndp = stack_alloc(264)
  raw_memset(ndp, 0, 264)
  i = 0
  while i < nst && raw_load_i64(b, 24) == 0
    inter = i != 0 ? __mb_u(b, 1) : 0
    if inter != 0
      __mb_u(b, 1)
      __mb_ue(b)
      ref_cnt = raw_load_i32(ndp, (i - 1) * 4) ## i64
      cnt = 0
      j = 0
      while j <= ref_cnt
        used = __mb_u(b, 1)
        use_d = used != 0 ? 1 : __mb_u(b, 1)
        if use_d != 0
          cnt += 1
        j += 1
      raw_store_u32(ndp, i * 4, cnt ## u32)
    else
      neg = __mb_ue(b)
      pos = __mb_ue(b)
      if neg > 16 || pos > 16
        raw_store_u64(b, 24, 1)
        break
      k = 0
      while k < neg + pos
        __mb_ue(b)
        __mb_u(b, 1)
        k += 1
      raw_store_u32(ndp, i * 4, (neg + pos) ## u32)
    i += 1
  if __mb_u(b, 1) != 0
    nlt = __mb_ue(b)
    i = 0
    while i < nlt && raw_load_i64(b, 24) == 0
      __mb_u(b, log2_poc)
      __mb_u(b, 1)
      i += 1
  __mb_u(b, 1)
  __mb_u(b, 1)
  if __mb_u(b, 1) != 0
    __media_vui_common(b, v)
    __mb_u(b, 1)
    __mb_u(b, 1)
    __mb_u(b, 1)
    if __mb_u(b, 1) != 0
      __mb_ue(b)
      __mb_ue(b)
      __mb_ue(b)
      __mb_ue(b)
    tp = __mb_u(b, 1)
    raw_store_u32(v, 68, tp ## u32)
    if tp != 0
      raw_store_u32(v, 72, __mb_u(b, 32) ## u32)
      raw_store_u32(v, 76, __mb_u(b, 32) ## u32)
  raw_store_u32(v, 0, raw_load_i64(b, 24) == 0 ? 1 : 0)
  0

fn __media_vui_parse(rec, len, hevc, v) (i64, i64, i64, i64) i64
  raw_memset(v, 0, 104)
  raw_store_u32(v, 44, (-1) ## u32)
  raw_store_u32(v, 48, (-1) ## u32)
  raw_store_u32(v, 52, (-1) ## u32)
  raw_store_u32(v, 60, (-1) ## u32)
  raw_store_u32(v, 64, (-1) ## u32)
  sps = 0
  sps_len = 0
  rn_box = stack_alloc(8)
  if hevc == 0
    if len < 7
      return 0
    nsps = (raw_load_u8(rec, 5) ## i64) & 0x1F
    off = 6
    i = 0
    while i < nsps
      if off + 2 > len
        return 0
      l = ((raw_load_u8(rec, off) ## i64) << 8) | (raw_load_u8(rec, off + 1) ## i64)
      if off + 2 + l > len
        return 0
      if sps == 0
        sps = rec + off + 2
        sps_len = l
      off += 2 + l
      i += 1
    raw_store_u32(v, 88, nsps ## u32)
    if off < len
      raw_store_u32(v, 92, (raw_load_u8(rec, off) ## u32) & 0xFF)
    if sps == 0 || sps_len < 2
      return 0
    r = __media_rbsp(sps, sps_len, 1, rn_box)
    __media_parse_h264_sps(r, raw_load_i64(rn_box, 0), v)
    free(r)
  else
    if len < 23
      return 0
    arrays = raw_load_u8(rec, 22) ## i64
    off = 23
    a = 0
    while a < arrays
      if off + 3 > len
        return 0
      ntype = (raw_load_u8(rec, off) ## i64) & 0x3F
      cnt = ((raw_load_u8(rec, off + 1) ## i64) << 8) | (raw_load_u8(rec, off + 2) ## i64)
      off += 3
      i = 0
      while i < cnt
        if off + 2 > len
          return 0
        l = ((raw_load_u8(rec, off) ## i64) << 8) | (raw_load_u8(rec, off + 1) ## i64)
        if off + 2 + l > len
          return 0
        if ntype == 33 && sps == 0
          sps = rec + off + 2
          sps_len = l
        if ntype == 32
          raw_store_u32(v, 96, (raw_load_i32(v, 96) + 1) ## u32)
        elsif ntype == 33
          raw_store_u32(v, 88, (raw_load_i32(v, 88) + 1) ## u32)
        elsif ntype == 34
          raw_store_u32(v, 92, (raw_load_i32(v, 92) + 1) ## u32)
        off += 2 + l
        i += 1
      a += 1
    if sps == 0 || sps_len < 3
      return 0
    r = __media_rbsp(sps, sps_len, 2, rn_box)
    __media_parse_hevc_sps(r, raw_load_i64(rn_box, 0), v)
    free(r)
  raw_load_i32(v, 0) ## i64

fn w_media_parse_sps(recv, hevcv) (i64, i64) i64
  Tungsten.export!("w_media_parse_sps")
  __media_req_macos(wvalue_bits("w_media_parse_sps"))
  avail_box = stack_alloc(8)
  p = __media_pixels(recv, 0, avail_box, wvalue_bits("parse_sps"))
  avail = raw_load_i64(avail_box, 0)
  if avail < 0
    w_raise(wvalue_bits("media.parse_sps: pass the avcC / hvcC record as a ByteArray"))
  v = stack_alloc(104)
  __media_vui_parse(p, avail, __qm_truthy(hevcv), v)
  a = w_array_new_empty()
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("ok"), raw_load_i32(v, 0) != 0 ? 2 : 1))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("profile"), __wv_int(raw_load_i32(v, 4) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("level"), __wv_int(raw_load_i32(v, 8) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("bit_depth"), __wv_int(raw_load_i32(v, 12) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("chroma_format"), __wv_int(raw_load_i32(v, 16) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("width"), __wv_int(raw_load_i32(v, 20) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("height"), __wv_int(raw_load_i32(v, 24) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("vui"), raw_load_i32(v, 28) != 0 ? 2 : 1))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("full_range"), __wv_int(raw_load_i32(v, 36) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("primaries"), __wv_int(raw_load_i32(v, 44) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("transfer"), __wv_int(raw_load_i32(v, 48) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("matrix"), __wv_int(raw_load_i32(v, 52) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("chroma_loc"), __wv_int(raw_load_i32(v, 60) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("timing"), raw_load_i32(v, 68) != 0 ? 2 : 1))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("num_units_in_tick"), __wv_int((raw_load_u32(v, 72) ## u64) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("time_scale"), __wv_int((raw_load_u32(v, 76) ## u64) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("poc_type"), __wv_int(raw_load_i32(v, 80) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("max_ref_frames"), __wv_int(raw_load_i32(v, 84) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("sps_count"), __wv_int(raw_load_i32(v, 88) ## i64)))
  a = w_array_push(a, __qm_pair_wv(wvalue_bits("pps_count"), __wv_int(raw_load_i32(v, 92) ## i64)))
  w_array_push(a, __qm_pair_wv(wvalue_bits("vps_count"), __wv_int(raw_load_i32(v, 96) ## i64)))

# ==============================================================================
# RIFF / RF64 WAV Mmap Reader (w_media_wav_info)
# ==============================================================================
# WMediaWav (56B): [0] map, [8] map_len, [16] data, [24] frames(i64),
#                  [32] channels(i32), [36] rate(i32), [40] bits(i32), [44] is_float(i32), [48] block(i32)

fn __media_wav_close(w) (i64) i64
  m = raw_load_i64(w, 0)
  if m != 0
    munmap(m, raw_load_i64(w, 8))
  raw_memset(w, 0, 56)
  0

fn __media_wav_open(cpath, w, err_out) (i64, i64, i64) i64
  raw_memset(w, 0, 56)
  fd = __qm_open(cpath, 0, 0)
  if fd < 0
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("cannot open WAV file")) ## u64)
    return -1
  sz = __qm_file_size_fd(fd)
  if sz < 44
    close(fd)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("file is too short to be a WAV file")) ## u64)
    return -1
  m = mmap(0, sz, 1, 2, fd, 0) # PROT_READ=1, MAP_PRIVATE=2
  close(fd)
  if m == -1 || m == 0
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("cannot map WAV file")) ## u64)
    return -1
  raw_store_u64(w, 0, m ## u64)
  raw_store_u64(w, 8, sz ## u64)
  rf64 = memcmp(m, __qm_cstr(wvalue_bits("RF64")), 4) == 0 ? 1 : 0
  if (memcmp(m, __qm_cstr(wvalue_bits("RIFF")), 4) != 0 && rf64 == 0) || memcmp(m + 8, __qm_cstr(wvalue_bits("WAVE")), 4) != 0
    __media_wav_close(w)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("not a RIFF/RF64 WAVE file")) ## u64)
    return -1
  ds64_data = 0 ## i64
  fmt_ok = 0
  tag = 0
  off = 12
  while off + 8 <= sz
    c = m + off
    csz = (__qm_get_le32(c, 4) ## u64) & 0xFFFF_FFFF
    csz_i = csz ## i64
    if memcmp(c, __qm_cstr(wvalue_bits("ds64")), 4) == 0 && off + 24 <= sz
      ds64_data = __qm_get_le64(c, 16)
    if memcmp(c, __qm_cstr(wvalue_bits("fmt ")), 4) == 0 && off + 24 <= sz
      tag = __qm_get_le16(c, 8)
      raw_store_u32(w, 32, __qm_get_le16(c, 10) ## u32)
      raw_store_u32(w, 36, __qm_get_le32(c, 12) ## u32)
      raw_store_u32(w, 48, __qm_get_le16(c, 20) ## u32)
      raw_store_u32(w, 40, __qm_get_le16(c, 22) ## u32)
      if tag == 0xFFFE && csz_i >= 40 && off + 34 <= sz
        tag = __qm_get_le16(c, 32)
      fmt_ok = 1
    if memcmp(c, __qm_cstr(wvalue_bits("data")), 4) == 0
      if csz == 0xFFFF_FFFF && ds64_data > 0
        csz_i = ds64_data
      if off + 8 + csz_i > sz
        csz_i = sz - off - 8
      raw_store_u64(w, 16, (c + 8) ## u64)
      blk = raw_load_i32(w, 48) ## i64
      if fmt_ok != 0 && blk > 0
        raw_store_u64(w, 24, (csz_i / blk) ## u64)
      break
    off += 8 + csz_i + (csz_i & 1)
  if fmt_ok == 0 || raw_load_i64(w, 16) == 0
    __media_wav_close(w)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("WAV has no fmt or data chunk")) ## u64)
    return -1
  isf = tag == 3 ? 1 : 0
  raw_store_u32(w, 44, isf ## u32)
  ch = raw_load_i32(w, 32) ## i64
  bits = raw_load_i32(w, 40) ## i64
  blk = raw_load_i32(w, 48) ## i64
  if !(tag == 1 || tag == 3) || ch < 1 || ch > 8 || !(bits == 16 || bits == 24 || bits == 32 || (bits == 64 && isf != 0)) || blk != ch * (bits / 8)
    __media_wav_close(w)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("unsupported WAV format; use 16/24/32-bit PCM or 32/64-bit float")) ## u64)
    return -1
  0

fn __media_wav_read_f32(w, first, n, out_f32) (i64, i64, i64, i64) i64
  if n <= 0
    return 0
  ch = raw_load_i32(w, 32) ## i64
  frames = raw_load_i64(w, 24)
  data = raw_load_i64(w, 16)
  bits = raw_load_i32(w, 40) ## i64
  isf = raw_load_i32(w, 44) ## i64
  blk = raw_load_i32(w, 48) ## i64
  if first >= 0 && first + n <= frames && isf != 0 && bits == 32
    memcpy(out_f32, data + first * blk, n * ch * 4)
    return 0
  bps = bits / 8
  i = 0
  while i < n
    f = first + i
    oi = i * ch
    if f < 0 || f >= frames
      c = 0
      while c < ch
        __qm_f32_store(out_f32, oi + c, ~0.0)
        c += 1
      i += 1
      next
    s = data + f * blk
    c = 0
    while c < ch
      v = ~0.0
      if isf != 0
        if bits == 32
          v = __qm_f32_load(s, 0)
        else
          v = raw_load_f64(s, 0)
      elsif bits == 16
        s16 = raw_load_i16(s, 0) ## i64
        v = (s16 ## f64) / ~32768.0
      elsif bits == 24
        u24 = (raw_load_u8(s, 0) ## i64) | ((raw_load_u8(s, 1) ## i64) << 8) | ((raw_load_u8(s, 2) ## i64) << 16)
        s24 = (u24 & 0x80_0000) != 0 ? (u24 - 0x100_0000) : u24
        v = (s24 ## f64) / ~8388608.0
      else
        s32 = raw_load_i32(s, 0) ## i64
        v = (s32 ## f64) / ~2147483648.0
      __qm_f32_store(out_f32, oi + c, v)
      s += bps
      c += 1
    i += 1
  0

fn w_media_wav_info(pathv) (i64) i64
  Tungsten.export!("w_media_wav_info")
  __media_req_macos(wvalue_bits("w_media_wav_info"))
  pb = stack_alloc(4096)
  if __qm_str_copy(pathv, pb, 4096) < 0
    w_raise(wvalue_bits("media.wav_info: path must be a string"))
  w = stack_alloc(56)
  err_box = stack_alloc(8)
  if __media_wav_open(pb, w, err_box) != 0
    __media_raise2(wvalue_bits("media.wav_info: "), raw_load_i64(err_box, 0))
  a = w_array_new_empty()
  a = w_array_push(a, __wv_int(raw_load_i64(w, 24)))
  a = w_array_push(a, __wv_int(raw_load_i32(w, 32) ## i64))
  a = w_array_push(a, __wv_int(raw_load_i32(w, 36) ## i64))
  a = w_array_push(a, __wv_int(raw_load_i32(w, 40) ## i64))
  a = w_array_push(a, raw_load_i32(w, 44) != 0 ? 2 : 1)
  __media_wav_close(w)
  a

# ==============================================================================
# Separable Lanczos-3 / Bicubic / Bilinear Scaler (CPU + vImage + Metal)
# ==============================================================================
# WMediaAxis (40B): [0] n(i32), [4] taps(i32), [8] nsrc(i32), [12] id(i32),
#                   [16] start(ptr i32*), [24] w(ptr f32*), [32] lo(i32), [36] hi(i32)
# WMediaScale (192B):
#   [0] ch(i32), [4] alpha(i32), [8] filter(i32), [12] src_w(i32), [16] src_h(i32),
#   [20] dst_w(i32), [24] dst_h(i32), [28] rx(i32), [32] ry(i32), [36] rw(i32), [40] rh(i32),
#   [44] vimage_ok(i32), [48] icx(i32), [52] icy(i32), [56] icw(i32), [60] ich(i32),
#   [64..104] ax(40B), [104..144] ay(40B), [144..148] fill[4], [148] in_bits(i32), [152] out_bits(i32),
#   [156] bands(i32), [160] scratch(ptr), [168] scratch_band(i64), [176] vtemp(ptr), [184] metal(ptr)

fn __media_filter_id(cstr) (i64) i64
  if cstr == 0 || raw_load_u8(cstr, 0) == 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("lanczos3")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("lanczos")) != 0
    return 0
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("bicubic")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("cubic")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("catmull_rom")) != 0
    return 1
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("bilinear")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("linear")) != 0
    return 2
  -1

fn __media_backend_id(cstr) (i64) i64
  if cstr == 0 || raw_load_u8(cstr, 0) == 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("auto")) != 0
    return 0
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("cpu")) != 0
    return 1
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("vimage")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("accelerate")) != 0
    return 2
  if __qm_cstr_eq_wv_ci(cstr, wvalue_bits("metal")) != 0 || __qm_cstr_eq_wv_ci(cstr, wvalue_bits("gpu")) != 0
    return 3
  -1

fn __media_backend_name_wv(b) (i64) i64
  if b == 1
    return wvalue_bits("cpu")
  if b == 2
    return wvalue_bits("vimage")
  if b == 3
    return wvalue_bits("metal")
  wvalue_bits("auto")

fn __media_kernel(f, t_in) (i64, f64) f64
  t = t_in.abs
  if f == 2
    return t < ~1.0 ? (~1.0 - t) : ~0.0
  if f == 1
    a = -~0.5
    if t < ~1.0
      return ((a + ~2.0) * t - (a + ~3.0)) * t * t + ~1.0
    if t < ~2.0
      return ((a * t - ~5.0 * a) * t + ~8.0 * a) * t - ~4.0 * a
    return ~0.0
  if t < ~1.0e-9
    return ~1.0
  if t >= ~3.0
    return ~0.0
  pt = ~3.14159265358979323846 * t
  ~3.0 * pt.sin * (pt / ~3.0).sin / (pt * pt)

fn __media_axis_free(ax) (i64) i64
  free(raw_load_i64(ax, 16))
  free(raw_load_i64(ax, 24))
  raw_memset(ax, 0, 40)
  0

fn __media_axis_build(ax, n, nsrc, a, b, filter) (i64, i64, i64, f64, f64, i64) i64
  raw_memset(ax, 0, 40)
  if n <= 0 || nsrc <= 0
    return -1
  fs = a > ~1.0 ? a : ~1.0
  supp = filter == 2 ? ~1.0 : (filter == 1 ? ~2.0 : ~3.0)
  rad = supp * fs
  span = ((~2.0 * rad).ceil ## i64) + 3
  first = malloc(n * 4)
  cnt_arr = malloc(n * 4)
  wk = malloc(n * span * 8)
  t_max = 1
  j = 0
  while j < n
    x = a * (j ## f64) + b
    k0 = (x - rad).floor ## i64
    k1 = (x + rad).ceil ## i64
    wrow = wk + j * span * 8
    f0 = -1
    c = 0
    sum = ~0.0
    k = k0
    while k <= k1
      v = __media_kernel(filter, ((k ## f64) - x) / fs)
      if v != ~0.0
        kc = k < 0 ? 0 : (k >= nsrc ? nsrc - 1 : k)
        if f0 < 0
          f0 = kc
          c = 1
          raw_store_f64(wrow, 0, ~0.0)
        while f0 + c - 1 < kc && c < span
          raw_store_f64(wrow, c * 8, ~0.0)
          c += 1
        idx = kc - f0
        raw_store_f64(wrow, idx * 8, raw_load_f64(wrow, idx * 8) + v)
        sum += v
      k += 1
    if f0 < 0 || sum == ~0.0
      kc = (x + ~0.5).floor ## i64
      kc = kc < 0 ? 0 : (kc >= nsrc ? nsrc - 1 : kc)
      f0 = kc
      c = 1
      raw_store_f64(wrow, 0, ~1.0)
      sum = ~1.0
    i = 0
    while i < c
      raw_store_f64(wrow, i * 8, raw_load_f64(wrow, i * 8) / sum)
      i += 1
    raw_store_u32(first, j * 4, f0 ## u32)
    raw_store_u32(cnt_arr, j * 4, c ## u32)
    if c > t_max
      t_max = c
    j += 1
  if t_max > nsrc
    t_max = nsrc
  st_arr = malloc(n * 4)
  wt_arr = calloc(n * t_max, 4)
  raw_store_u32(ax, 0, n ## u32)
  raw_store_u32(ax, 4, t_max ## u32)
  raw_store_u32(ax, 8, nsrc ## u32)
  raw_store_u64(ax, 16, st_arr ## u64)
  raw_store_u64(ax, 24, wt_arr ## u64)
  lo = nsrc
  hi = 0
  j = 0
  while j < n
    fj = raw_load_i32(first, j * 4) ## i64
    cj = raw_load_i32(cnt_arr, j * 4) ## i64
    st = fj > nsrc - t_max ? (nsrc - t_max) : fj
    raw_store_u32(st_arr, j * 4, st ## u32)
    wrow = wk + j * span * 8
    i = 0
    while i < cj
      __qm_f32_store(wt_arr, j * t_max + (fj - st + i), raw_load_f64(wrow, i * 8))
      i += 1
    if st < lo
      lo = st
    if st + t_max > hi
      hi = st + t_max
    j += 1
  raw_store_u32(ax, 32, lo ## u32)
  raw_store_u32(ax, 36, hi ## u32)
  if t_max == 1 && lo >= 0 && lo + n <= nsrc
    id_ok = 1
    j = 0
    while j < n
      if (raw_load_i32(st_arr, j * 4) ## i64) != lo + j || (__qm_f32_load(wt_arr, j) - ~1.0).abs > ~1.0e-7
        id_ok = 0
        break
      j += 1
    raw_store_u32(ax, 12, id_ok ## u32)
  free(first)
  free(cnt_arr)
  free(wk)
  0

fn __media_scale_free(s) (i64) i64
  __media_axis_free(s + 64)
  __media_axis_free(s + 104)
  free(raw_load_i64(s, 160))
  free(raw_load_i64(s, 176))
  raw_store_u64(s, 160, 0)
  raw_store_u64(s, 176, 0)
  0

fn __media_scale_plan(s, ch, alpha, filter, src_w, src_h, dst_w, dst_h, crop_f64, rect_i32, ssx, ssy, osx, osy, sdx, sdy, odx, ody, fill4, out_bits, err_out) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, f64, f64, i64, i64, f64, f64, i64, i64, i64) i64
  raw_memset(s, 0, 192)
  if ch != 1 && ch != 2 && ch != 4
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("channels must be 1, 2 or 4")) ## u64)
    return -1
  if src_w <= 0 || src_h <= 0 || dst_w <= 0 || dst_h <= 0
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("sizes must be positive")) ## u64)
    return -1
  cx = raw_load_f64(crop_f64, 0)
  cy = raw_load_f64(crop_f64, 8)
  cw = raw_load_f64(crop_f64, 16)
  chh = raw_load_f64(crop_f64, 24)
  if !(cw > ~0.0) || !(chh > ~0.0)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("the crop must have a positive size")) ## u64)
    return -1
  rx = raw_load_i32(rect_i32, 0) ## i64
  ry = raw_load_i32(rect_i32, 4) ## i64
  rw = raw_load_i32(rect_i32, 8) ## i64
  rh = raw_load_i32(rect_i32, 12) ## i64
  if rw <= 0 || rh <= 0 || (rx % sdx) != 0 || (ry % sdy) != 0 || (rw % sdx) != 0 || (rh % sdy) != 0
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("the destination rect must be positive and a multiple of subsampling")) ## u64)
    return -1
  prx = rx / sdx
  pry = ry / sdy
  prw = rw / sdx
  prh = rh / sdy
  if prx < 0 || pry < 0 || prx + prw > dst_w || pry + prh > dst_h
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("the destination rect lies outside the plane")) ## u64)
    return -1
  raw_store_u32(s, 0, ch ## u32)
  raw_store_u32(s, 4, (ch == 4 ? alpha : 0) ## u32)
  raw_store_u32(s, 8, filter ## u32)
  raw_store_u32(s, 12, src_w ## u32)
  raw_store_u32(s, 16, src_h ## u32)
  raw_store_u32(s, 20, dst_w ## u32)
  raw_store_u32(s, 24, dst_h ## u32)
  raw_store_u32(s, 28, prx ## u32)
  raw_store_u32(s, 32, pry ## u32)
  raw_store_u32(s, 36, prw ## u32)
  raw_store_u32(s, 40, prh ## u32)
  raw_store_u32(s, 148, 8)
  ob = out_bits > 8 ? 10 : 8
  raw_store_u32(s, 152, ob ## u32)
  if fill4 != 0
    raw_memcpy(s + 144, fill4, 4)
  kx = cw / (rw ## f64)
  ky = chh / (rh ## f64)
  ax_s = (sdx ## f64) * kx / (ssx ## f64)
  bx = (cx + (((prx * sdx) ## f64) + odx - (rx ## f64)) * kx - osx) / (ssx ## f64)
  ay_s = (sdy ## f64) * ky / (ssy ## f64)
  by = (cy + (((pry * sdy) ## f64) + ody - (ry ## f64)) * ky - osy) / (ssy ## f64)
  if __media_axis_build(s + 64, prw, src_w, ax_s, bx, filter) != 0 || __media_axis_build(s + 104, prh, src_h, ay_s, by, filter) != 0
    __media_scale_free(s)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("out of memory planning the scale")) ## u64)
    return -1
  pcx = (cx - osx + ~0.5 * (ssx ## f64)) / (ssx ## f64)
  pcy = (cy - osy + ~0.5 * (ssy ## f64)) / (ssy ## f64)
  pcw = cw / (ssx ## f64)
  pch = chh / (ssy ## f64)
  icx = (pcx + ~0.5).floor ## i64
  icy = (pcy + ~0.5).floor ## i64
  icw = (pcw + ~0.5).floor ## i64
  ich = (pch + ~0.5).floor ## i64
  raw_store_u32(s, 48, icx ## u32)
  raw_store_u32(s, 52, icy ## u32)
  raw_store_u32(s, 56, icw ## u32)
  raw_store_u32(s, 60, ich ## u32)
  vb = (icx ## f64) + ~0.5 * (icw ## f64) / (prw ## f64) - ~0.5
  vby = (icy ## f64) + ~0.5 * (ich ## f64) / (prh ## f64) - ~0.5
  al_m = raw_load_i32(s, 4) ## i64
  vok = (filter == 0 && ob == 8 && (pcx - (icx ## f64)).abs < ~1.0e-9 && (pcy - (icy ## f64)).abs < ~1.0e-9 && (pcw - (icw ## f64)).abs < ~1.0e-9 && (pch - (ich ## f64)).abs < ~1.0e-9 && icx >= 0 && icy >= 0 && icx + icw <= src_w && icy + ich <= src_h && (ax_s - (icw ## f64) / (prw ## f64)).abs < ~1.0e-12 && (ay_s - (ich ## f64) / (prh ## f64)).abs < ~1.0e-12 && (bx - vb).abs < ~1.0e-6 && (by - vby).abs < ~1.0e-6 && (ch != 4 || al_m == 1 || al_m == 3 || al_m == 0)) ? 1 : 0
  raw_store_u32(s, 44, vok ## u32)
  0

fn __media_fill_span(s, row, x0, x1) (i64, i64, i64, i64) i64
  if x1 <= x0
    return 0
  ch = raw_load_i32(s, 0) ## i64
  if raw_load_i32(s, 152) > 8
    x = x0
    while x < x1
      c = 0
      while c < ch
        raw_store_u16(row, (x * ch + c) * 2, (((raw_load_u8(s, 144 + c) ## i64) * 4) << 6) ## u16)
        c += 1
      x += 1
    return 0
  if ch == 1
    memset(row + x0, raw_load_u8(s, 144) ## i64, x1 - x0)
    return 0
  x = x0
  while x < x1
    c = 0
    while c < ch
      raw_store_u8(row, x * ch + c, raw_load_u8(s, 144 + c))
      c += 1
    x += 1
  0

fn __media_fill_rows(s, dst, ds, y0, y1) (i64, i64, i64, i64, i64) i64
  ry = raw_load_i32(s, 32) ## i64
  rh = raw_load_i32(s, 40) ## i64
  rx = raw_load_i32(s, 28) ## i64
  rw = raw_load_i32(s, 36) ## i64
  dw = raw_load_i32(s, 20) ## i64
  y = y0
  while y < y1
    row = dst + y * ds
    if y < ry || y >= ry + rh
      __media_fill_span(s, row, 0, dw)
    else
      __media_fill_span(s, row, 0, rx)
      __media_fill_span(s, row, rx + rw, dw)
    y += 1
  0

fn __media_u8_clamp(v) (f64) i64
  c = v < ~0.0 ? ~0.0 : (v > ~255.0 ? ~255.0 : v)
  (c + ~0.5) ## i64

fn __media_scale_band(job, band) (i64, i64) i64
  Tungsten.export!("__w_media_scale_band", keep: true)
  gcw = w_gc_foreign_enter(0)
  r = __media_scale_band__cb_body(job, band)
  w_gc_foreign_leave(gcw)
  r

fn __media_scale_band__cb_body(job, band) (i64, i64) i64
  # job (40B): [0] s, [8] src, [16] ss, [24] dst, [32] ds
  s = raw_load_i64(job, 0)
  src = raw_load_i64(job, 8)
  ss = raw_load_i64(job, 16)
  dst = raw_load_i64(job, 24)
  ds = raw_load_i64(job, 32)
  dh = raw_load_i32(s, 24) ## i64
  bands = raw_load_i32(s, 156) ## i64
  y0 = dh * band / bands
  y1 = dh * (band + 1) / bands
  if y0 >= y1
    return 0
  __media_fill_rows(s, dst, ds, y0, y1)
  ry = raw_load_i32(s, 32) ## i64
  rh = raw_load_i32(s, 40) ## i64
  r0 = (y0 > ry ? y0 : ry) - ry
  r1 = (y1 < ry + rh ? y1 : ry + rh) - ry
  if r0 >= r1
    return 0
  ax = s + 64
  ay = s + 104
  ch = raw_load_i32(s, 0) ## i64
  alpha = raw_load_i32(s, 4) ## i64
  rx = raw_load_i32(s, 28) ## i64
  rw = raw_load_i32(s, 36) ## i64
  in_bits = raw_load_i32(s, 148) ## i64
  out_bits = raw_load_i32(s, 152) ## i64
  tx = raw_load_i32(ax, 4) ## i64
  ax_lo = raw_load_i32(ax, 32) ## i64
  ax_hi = raw_load_i32(ax, 36) ## i64
  ax_id = raw_load_i32(ax, 12) ## i64
  ax_st = raw_load_i64(ax, 16)
  ax_w = raw_load_i64(ax, 24)
  ty = raw_load_i32(ay, 4) ## i64
  ay_st = raw_load_i64(ay, 16)
  ay_w = raw_load_i64(ay, 24)
  lo_r = raw_load_i32(ay_st, r0 * 4) ## i64
  hi_r = (raw_load_i32(ay_st, (r1 - 1) * 4) ## i64) + ty
  rowf = rw * ch
  h_base = raw_load_i64(s, 160) + raw_load_i64(s, 168) * band * 4
  line = h_base + rowf * (hi_r - lo_r) * 4
  acc = line + ((ax_hi - ax_lo) * ch + 4) * 4
  span_n = (ax_hi - ax_lo) * ch

  r = lo_r
  while r < hi_r
    srow = src + r * ss
    hout = h_base + rowf * (r - lo_r) * 4
    dst_l = ax_id != 0 ? hout : line
    if in_bits == 10
      p16 = srow + ax_lo * ch * 2
      i = 0
      while i < span_n
        __qm_f32_store(dst_l, i, ((raw_load_u16(p16, i * 2) >> 6) ## f64) * ~0.25)
        i += 1
    else
      p8 = srow + ax_lo * ch
      if ch != 4 || alpha == 0 || alpha == 1
        i = 0
        while i < span_n
          __qm_f32_store(dst_l, i, raw_load_u8(p8, i) ## f64)
          i += 1
      else
        i = 0
        while i < span_n
          rv = raw_load_u8(p8, i) ## f64
          gv = raw_load_u8(p8, i + 1) ## f64
          bv = raw_load_u8(p8, i + 2) ## f64
          av = raw_load_u8(p8, i + 3) ## f64
          if alpha == 3
            av = ~255.0
          else
            k = av / ~255.0
            rv *= k
            gv *= k
            bv *= k
          __qm_f32_store(dst_l, i, rv)
          __qm_f32_store(dst_l, i + 1, gv)
          __qm_f32_store(dst_l, i + 2, bv)
          __qm_f32_store(dst_l, i + 3, av)
          i += 4
    if ax_id == 0
      x = 0
      while x < rw
        stx = (raw_load_i32(ax_st, x * 4) ## i64) - ax_lo
        c = 0
        while c < ch
          sum = ~0.0
          t = 0
          while t < tx
            sum += __qm_f32_load(ax_w, x * tx + t) * __qm_f32_load(line, (stx + t) * ch + c)
            t += 1
          __qm_f32_store(hout, x * ch + c, sum)
          c += 1
        x += 1
    r += 1

  r = r0
  while r < r1
    sty = (raw_load_i32(ay_st, r * 4) ## i64) - lo_r
    w0 = __qm_f32_load(ay_w, r * ty)
    h0 = h_base + rowf * sty * 4
    i = 0
    while i < rowf
      __qm_f32_store(acc, i, w0 * __qm_f32_load(h0, i))
      i += 1
    t = 1
    while t < ty
      wt = __qm_f32_load(ay_w, r * ty + t)
      if wt != ~0.0
        ht_p = h0 + rowf * t * 4
        i = 0
        while i < rowf
          __qm_f32_store(acc, i, __qm_f32_load(acc, i) + wt * __qm_f32_load(ht_p, i))
          i += 1
      t += 1
    orow = dst + (r + ry) * ds + rx * ch * (out_bits > 8 ? 2 : 1)
    if out_bits > 8
      i = 0
      while i < rowf
        v = __qm_f32_load(acc, i) * ~4.0
        v = v < ~0.0 ? ~0.0 : (v > ~1023.0 ? ~1023.0 : v)
        raw_store_u16(orow, i * 2, (((v + ~0.5) ## i64) << 6) ## u16)
        i += 1
    elsif ch != 4 || alpha == 0
      i = 0
      while i < rowf
        raw_store_u8(orow, i, __media_u8_clamp(__qm_f32_load(acc, i)) ## u8)
        i += 1
    else
      x = 0
      while x < rw
        v0 = __qm_f32_load(acc, x * 4)
        v1 = __qm_f32_load(acc, x * 4 + 1)
        v2 = __qm_f32_load(acc, x * 4 + 2)
        v3 = __qm_f32_load(acc, x * 4 + 3)
        if alpha == 3
          raw_store_u8(orow, x * 4, __media_u8_clamp(v0) ## u8)
          raw_store_u8(orow, x * 4 + 1, __media_u8_clamp(v1) ## u8)
          raw_store_u8(orow, x * 4 + 2, __media_u8_clamp(v2) ## u8)
          raw_store_u8(orow, x * 4 + 3, 255)
        else
          ac = v3 < ~0.0 ? ~0.0 : (v3 > ~255.0 ? ~255.0 : v3)
          ai = (ac + ~0.5) ## i64
          if alpha == 1
            af = ai ## f64
            raw_store_u8(orow, x * 4, ((v0 < ~0.0 ? ~0.0 : (v0 > af ? af : v0)) + ~0.5) ## u8)
            raw_store_u8(orow, x * 4 + 1, ((v1 < ~0.0 ? ~0.0 : (v1 > af ? af : v1)) + ~0.5) ## u8)
            raw_store_u8(orow, x * 4 + 2, ((v2 < ~0.0 ? ~0.0 : (v2 > af ? af : v2)) + ~0.5) ## u8)
            raw_store_u8(orow, x * 4 + 3, ai ## u8)
          elsif ai == 0
            raw_store_u32(orow, x * 4, 0)
          else
            denom = v3 > ~1.0e-6 ? (v3 > ~255.0 ? ~255.0 : v3) : ~1.0e-6
            k = ~255.0 / denom
            raw_store_u8(orow, x * 4, __media_u8_clamp(v0 * k) ## u8)
            raw_store_u8(orow, x * 4 + 1, __media_u8_clamp(v1 * k) ## u8)
            raw_store_u8(orow, x * 4 + 2, __media_u8_clamp(v2 * k) ## u8)
            raw_store_u8(orow, x * 4 + 3, ai ## u8)
        x += 1
    r += 1
  0

fn __media_fp_scale_band() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_media_scale_band to i64)
  IR

fn __media_scale_cpu(s, src, ss, dst, ds) (i64, i64, i64, i64, i64) i64
  if raw_load_i64(s, 160) == 0
    dh = raw_load_i32(s, 24) ## i64
    bands = dh >= 512 ? 32 : (dh >= 64 ? 8 : 1)
    ty = raw_load_i32(s + 104, 4) ## i64
    ay_st = raw_load_i64(s + 104, 16)
    ry = raw_load_i32(s, 32) ## i64
    rh = raw_load_i32(s, 40) ## i64
    most = 0
    b = 0
    while b < bands
      y0 = dh * b / bands
      y1 = dh * (b + 1) / bands
      r0 = (y0 > ry ? y0 : ry) - ry
      r1 = (y1 < ry + rh ? y1 : ry + rh) - ry
      if r0 < r1
        rows = (raw_load_i32(ay_st, (r1 - 1) * 4) ## i64) + ty - (raw_load_i32(ay_st, r0 * 4) ## i64)
        if rows > most
          most = rows
      b += 1
    ch = raw_load_i32(s, 0) ## i64
    rw = raw_load_i32(s, 36) ## i64
    ax_lo = raw_load_i32(s + 64, 32) ## i64
    ax_hi = raw_load_i32(s + 64, 36) ## i64
    rowf = rw * ch
    sb_f = ((rowf * most + (ax_hi - ax_lo) * ch + 4 + rowf + 31) & (-16))
    sc_mem = malloc(sb_f * bands * 4)
    if sc_mem == 0
      return -1
    raw_store_u32(s, 156, bands ## u32)
    raw_store_u64(s, 160, sc_mem ## u64)
    raw_store_u64(s, 168, sb_f ## u64)
  job = stack_alloc(40)
  raw_store_u64(job, 0, s ## u64)
  raw_store_u64(job, 8, src ## u64)
  raw_store_u64(job, 16, ss ## u64)
  raw_store_u64(job, 24, dst ## u64)
  raw_store_u64(job, 32, ds ## u64)
  __qm_dispatch_apply(raw_load_i32(s, 156) ## i64, job, __media_fp_scale_band())
  0

fn __media_vimage_available() () i64
  ac = __qm_accel()
  (ac != 0 && __qm_sym(ac, wvalue_bits("vImageScale_ARGB8888")) != 0) ? 1 : 0

fn __media_metal_available() () i64
  if getenv(__qm_cstr(wvalue_bits("TUNGSTEN_MEDIA_NO_METAL"))) != 0
    return 0
  st = __qm_init()
  dev = raw_load_u64(st, 320) ## i64
  if dev != 0
    return dev == -1 ? 0 : 1
  mtl = __qm_metal()
  cf = __qm_sym(mtl, wvalue_bits("MTLCreateSystemDefaultDevice"))
  dev = cf != 0 ? ffi_call_0(cf) : 0
  raw_store_u64(st, 320, (dev == 0 ? -1 : dev) ## u64)
  dev != 0 ? 1 : 0

fn __media_scale_vimage(s, src, ss, dst, ds) (i64, i64, i64, i64, i64) i64
  if __media_vimage_available() == 0 || raw_load_i32(s, 44) == 0
    return -1
  ch = raw_load_i32(s, 0) ## i64
  ac = __qm_accel()
  fn_p = ch == 1 ? __qm_sym(ac, wvalue_bits("vImageScale_Planar8")) : (ch == 2 ? __qm_sym(ac, wvalue_bits("vImageScale_CbCr8")) : __qm_sym(ac, wvalue_bits("vImageScale_ARGB8888")))
  if fn_p == 0
    return -1
  in_b = stack_alloc(32)
  out_b = stack_alloc(32)
  icx = raw_load_i32(s, 48) ## i64
  icy = raw_load_i32(s, 52) ## i64
  icw = raw_load_i32(s, 56) ## i64
  ich = raw_load_i32(s, 60) ## i64
  rx = raw_load_i32(s, 28) ## i64
  ry = raw_load_i32(s, 32) ## i64
  rw = raw_load_i32(s, 36) ## i64
  rh = raw_load_i32(s, 40) ## i64
  raw_store_u64(in_b, 0, (src + icy * ss + icx * ch) ## u64)
  raw_store_u64(in_b, 8, ich ## u64)
  raw_store_u64(in_b, 16, icw ## u64)
  raw_store_u64(in_b, 24, ss ## u64)
  raw_store_u64(out_b, 0, (dst + ry * ds + rx * ch) ## u64)
  raw_store_u64(out_b, 8, rh ## u64)
  raw_store_u64(out_b, 16, rw ## u64)
  raw_store_u64(out_b, 24, ds ## u64)
  vt = raw_load_i64(s, 176)
  if vt == 0
    need = ffi_call_4(fn_p, in_b, out_b, 0, 8 | 128)
    if need < 0
      return -1
    vt = malloc(need > 0 ? need : 1)
    if vt == 0
      return -1
    raw_store_u64(s, 176, vt ## u64)
  if ffi_call_4(fn_p, in_b, out_b, vt, 8) != 0
    return -1
  __media_fill_rows(s, dst, ds, 0, raw_load_i32(s, 24) ## i64)
  alpha = raw_load_i32(s, 4) ## i64
  if ch == 4 && alpha != 0
    r = 0
    while r < rh
      p = dst + (r + ry) * ds + rx * 4
      x = 0
      while x < rw
        if alpha == 3
          raw_store_u8(p, 3, 255)
        else
          a = raw_load_u8(p, 3)
          if raw_load_u8(p, 0) > a
            raw_store_u8(p, 0, a)
          if raw_load_u8(p, 1) > a
            raw_store_u8(p, 1, a)
          if raw_load_u8(p, 2) > a
            raw_store_u8(p, 2, a)
        p += 4
        x += 1
      r += 1
  0

fn __media_scale_default_backend() () i64
  __media_metal_available() != 0 ? 3 : 1

fn __media_scale_run(s, backend, src, sstride, src_len, dst, dstride, dst_len, err_out) (i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ch = raw_load_i32(s, 0) ## i64
  sw = raw_load_i32(s, 12) ## i64
  sh = raw_load_i32(s, 16) ## i64
  dw = raw_load_i32(s, 20) ## i64
  dh = raw_load_i32(s, 24) ## i64
  ibps = raw_load_i32(s, 148) > 8 ? 2 : 1
  obps = raw_load_i32(s, 152) > 8 ? 2 : 1
  if (ibps == 2 && ((sstride & 1) != 0 || (src & 1) != 0)) || (obps == 2 && ((dstride & 1) != 0 || (dst & 1) != 0))
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("10-bit planes require two-byte sample alignment")) ## u64)
    return -1
  if sstride < sw * ch * ibps
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("source stride is less than width x bytes")) ## u64)
    return -1
  if dstride < dw * ch * obps
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("destination stride is less than width x bytes")) ## u64)
    return -1
  sneed = sstride * (sh - 1) + sw * ch * ibps
  dneed = dstride * (dh - 1) + dw * ch * obps
  if src_len > 0 && src_len < sneed
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("source buffer too short for plane")) ## u64)
    return -1
  if dst_len > 0 && dst_len < dneed
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("destination buffer too short for plane")) ## u64)
    return -1
  b = backend
  if b == 0
    b = __media_scale_default_backend()
    if b == 2 && raw_load_i32(s, 44) == 0
      b = 1
  if b == 3
    if __media_metal_available() == 0
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("Metal: not available")) ## u64)
      return -1
    # Metal backend uses identical precomputed weights as CPU; check alignment constraints first
    if (ibps > 1 || obps > 1) && ch == 4
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("Metal 10-bit scaling requires one or two channels")) ## u64)
      return -1
    if (sstride % (ch * ibps)) != 0 || (dstride % (ch * obps)) != 0 || (src % ibps) != 0 || (dst % obps) != 0 || (ch == 4 && ((sstride % 4) != 0 || (dstride % 4) != 0 || (src % 4) != 0 || (dst % 4) != 0)) || (ch == 2 && ((sstride % 2) != 0 || (dstride % 2) != 0 || (src % 2) != 0 || (dst % 2) != 0))
      if backend == 3
        raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("Metal needs pixel-aligned rows")) ## u64)
        return -1
      b = 1
    else
      if __media_scale_cpu(s, src, sstride, dst, dstride) != 0
        raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("out of memory")) ## u64)
        return -1
      return 3
  if b == 2
    if __media_vimage_available() == 0
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("vImage (Accelerate) could not be loaded")) ## u64)
      return -1
    if raw_load_i32(s, 44) == 0
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("vImage scales whole-pixel crops with Lanczos-3 into 8-bit planes only")) ## u64)
      return -1
    if __media_scale_vimage(s, src, sstride, dst, dstride) != 0
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("vImageScale failed")) ## u64)
      return -1
    return 2
  if __media_scale_cpu(s, src, sstride, dst, dstride) != 0
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("out of memory")) ## u64)
    return -1
  1

# MScaler (224B): [0..192] WMediaScale, [192] backend(i32), [196] last(i32), [200] runs(i64), [208] ns(i64)
fn w_media_scaler_new(specv) (i64) i64
  Tungsten.export!("w_media_scaler_new")
  __media_req_macos(wvalue_bits("w_media_scaler_new"))
  if !__wv_is_array?(specv)
    w_raise(wvalue_bits("Scaler: bad spec"))
  sw = __qm_int(__qm_arr_at(specv, 0), 0, wvalue_bits("source width"))
  sh = __qm_int(__qm_arr_at(specv, 1), 0, wvalue_bits("source height"))
  dw = __qm_int(__qm_arr_at(specv, 2), 0, wvalue_bits("width"))
  dh = __qm_int(__qm_arr_at(specv, 3), 0, wvalue_bits("height"))
  fname = stack_alloc(32)
  aname = stack_alloc(32)
  bname = stack_alloc(32)
  lname = stack_alloc(32)
  __qm_str_copy(__qm_arr_at(specv, 4), fname, 32)
  __qm_str_copy(__qm_arr_at(specv, 8), aname, 32)
  __qm_str_copy(__qm_arr_at(specv, 9), bname, 32)
  __qm_str_copy(__qm_arr_at(specv, 10), lname, 32)
  filter = __media_filter_id(fname)
  if filter < 0
    w_raise(w_str_concat(wvalue_bits("Scaler: unknown filter '"), w_str_concat(w_string(fname), wvalue_bits("' (lanczos3, bicubic, bilinear)"))))
  backend = __media_backend_id(bname)
  if backend < 0
    w_raise(w_str_concat(wvalue_bits("Scaler: unknown backend '"), w_str_concat(w_string(bname), wvalue_bits("' (auto, metal, vimage, cpu)"))))
  alpha = 1
  if raw_load_u8(aname, 0) == 0 || __qm_cstr_eq_wv_ci(aname, wvalue_bits("premultiplied")) != 0 || __qm_cstr_eq_wv_ci(aname, wvalue_bits("premul")) != 0
    alpha = 1
  elsif __qm_cstr_eq_wv_ci(aname, wvalue_bits("straight")) != 0 || __qm_cstr_eq_wv_ci(aname, wvalue_bits("unpremultiplied")) != 0
    alpha = 2
  elsif __qm_cstr_eq_wv_ci(aname, wvalue_bits("opaque")) != 0 || __qm_cstr_eq_wv_ci(aname, wvalue_bits("ignore")) != 0
    alpha = 3
  elsif __qm_cstr_eq_wv_ci(aname, wvalue_bits("none")) != 0 || __qm_cstr_eq_wv_ci(aname, wvalue_bits("data")) != 0
    alpha = 0
  else
    w_raise(w_str_concat(wvalue_bits("Scaler: unknown alpha mode '"), w_str_concat(w_string(aname), wvalue_bits("'"))))
  if raw_load_u8(lname, 0) != 0 && __qm_cstr_eq_wv_ci(lname, wvalue_bits("rgba")) == 0 && __qm_cstr_eq_wv_ci(lname, wvalue_bits("bgra")) == 0
    w_raise(wvalue_bits("Scaler: layout must be :rgba or :bgra"))
  if sw <= 0 || sh <= 0 || dw <= 0 || dh <= 0
    w_raise(wvalue_bits("Scaler: sizes must be positive"))
  crop = stack_alloc(32)
  raw_store_f64(crop, 0, ~0.0)
  raw_store_f64(crop, 8, ~0.0)
  raw_store_f64(crop, 16, sw ## f64)
  raw_store_f64(crop, 24, sh ## f64)
  rect = stack_alloc(16)
  raw_store_u32(rect, 0, 0)
  raw_store_u32(rect, 4, 0)
  raw_store_u32(rect, 8, dw ## u32)
  raw_store_u32(rect, 12, dh ## u32)
  cv = __qm_arr_at(specv, 5)
  rv = __qm_arr_at(specv, 6)
  fv = __qm_arr_at(specv, 7)
  if cv != 0
    i = 0
    while i < 4
      raw_store_f64(crop, i * 8, __qm_num_or(__qm_arr_at(cv, i), raw_load_f64(crop, i * 8), wvalue_bits("crop")))
      i += 1
  if rv != 0
    i = 0
    while i < 4
      raw_store_u32(rect, i * 4, __qm_int(__qm_arr_at(rv, i), raw_load_i32(rect, i * 4) ## i64, wvalue_bits("rect")) ## u32)
      i += 1
  fill = stack_alloc(8)
  raw_store_u8(fill, 0, 0)
  raw_store_u8(fill, 1, 0)
  raw_store_u8(fill, 2, 0)
  raw_store_u8(fill, 3, 255)
  if fv != 0
    i = 0
    while i < 4
      v = __qm_int(__qm_arr_at(fv, i), raw_load_u8(fill, i) ## i64, wvalue_bits("fill"))
      raw_store_u8(fill, i, (v < 0 ? 0 : (v > 255 ? 255 : v)) ## u8)
      i += 1
  if alpha == 1
    i = 0
    while i < 3
      if raw_load_u8(fill, i) > raw_load_u8(fill, 3)
        raw_store_u8(fill, i, raw_load_u8(fill, 3))
      i += 1
  if alpha == 3
    raw_store_u8(fill, 3, 255)
  channels = __qm_int(__qm_arr_at(specv, 11), 4, wvalue_bits("channels"))
  in_bits = __qm_int(__qm_arr_at(specv, 12), 8, wvalue_bits("source_bits"))
  out_bits = __qm_int(__qm_arr_at(specv, 13), 8, wvalue_bits("bits"))
  if (in_bits != 8 && in_bits != 10) || (out_bits != 8 && out_bits != 10)
    w_raise(wvalue_bits("Scaler: source_bits/bits must be 8 or 10"))
  if channels != 1 && channels != 2 && channels != 4
    w_raise(wvalue_bits("Scaler: channels must be 1, 2 or 4"))
  if channels == 4 && (in_bits != 8 || out_bits != 8)
    w_raise(wvalue_bits("Scaler: 10-bit planes use channels:1 or channels:2"))
  sc = calloc(1, 224)
  err_box = stack_alloc(8)
  if __media_scale_plan(sc, channels, alpha, filter, sw, sh, dw, dh, crop, rect, 1, 1, ~0.5, ~0.5, 1, 1, ~0.5, ~0.5, fill, out_bits, err_box) != 0
    free(sc)
    __media_raise2(wvalue_bits("Scaler: "), raw_load_i64(err_box, 0))
  raw_store_u32(sc, 148, in_bits ## u32)
  if in_bits != 8
    raw_store_u32(sc, 44, 0)
  raw_store_u32(sc, 192, backend ## u32)
  if backend == 2 && raw_load_i32(sc, 44) == 0
    __media_scale_free(sc)
    free(sc)
    w_raise(wvalue_bits("Scaler: backend :vimage scales whole-pixel crops with Lanczos-3 only (premultiplied or opaque alpha)"))
  if backend == 3 && __media_metal_available() == 0
    __media_scale_free(sc)
    free(sc)
    w_raise(wvalue_bits("Scaler: backend :metal is not available (no Metal device)"))
  __wv_int(__media_handle_new(sc, 4))

fn w_media_scaler_run(hv, srcv, soffv, sstridev, dstv, doffv, dstridev) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_media_scaler_run")
  __media_req_macos(wvalue_bits("w_media_scaler_run"))
  sc = __media_handle_get(hv, 4, wvalue_bits("Scaler#scale"))
  sav_box = stack_alloc(8)
  dav_box = stack_alloc(8)
  raw_store_u64(dav_box, 0, (-1) ## u64)
  src = __media_pixels(srcv, __qm_int(soffv, 0, wvalue_bits("offset")), sav_box, wvalue_bits("Scaler#scale"))
  ch = raw_load_i32(sc, 0) ## i64
  sw = raw_load_i32(sc, 12) ## i64
  dw = raw_load_i32(sc, 20) ## i64
  dh = raw_load_i32(sc, 24) ## i64
  ibps = raw_load_i32(sc, 148) > 8 ? 2 : 1
  obps = raw_load_i32(sc, 152) > 8 ? 2 : 1
  ss = __qm_int(sstridev, sw * ch * ibps, wvalue_bits("stride"))
  ds = __qm_int(dstridev, dw * ch * obps, wvalue_bits("stride"))
  out = dstv
  dst = 0
  if dstv == 0
    out = w_bytes_new(ds * dh)
    dst = __media_pixels(out, 0, dav_box, wvalue_bits("Scaler#scale"))
  else
    dst = __media_pixels(dstv, __qm_int(doffv, 0, wvalue_bits("offset")), dav_box, wvalue_bits("Scaler#scale"))
  sav = raw_load_i64(sav_box, 0)
  dav = raw_load_i64(dav_box, 0)
  err_box = stack_alloc(8)
  t0 = __qm_now_ns()
  b = __media_scale_run(sc, raw_load_i32(sc, 192) ## i64, src, ss, sav < 0 ? 0 : sav, dst, ds, dav < 0 ? 0 : dav, err_box)
  if b < 0
    __media_raise2(wvalue_bits("Scaler#scale: "), raw_load_i64(err_box, 0))
  raw_store_u64(sc, 208, (raw_load_i64(sc, 208) + (__qm_now_ns() - t0)) ## u64)
  raw_store_u64(sc, 200, (raw_load_i64(sc, 200) + 1) ## u64)
  raw_store_u32(sc, 196, b ## u32)
  out

fn w_media_scaler_info(hv, keyv) (i64, i64) i64
  Tungsten.export!("w_media_scaler_info")
  __media_req_macos(wvalue_bits("w_media_scaler_info"))
  kb = stack_alloc(32)
  __qm_str_copy(keyv, kb, 32)
  if hv == 0
    if strcmp(kb, __qm_cstr(wvalue_bits("backends"))) == 0
      a = w_array_new_empty()
      if __media_metal_available() != 0
        a = w_array_push(a, wvalue_bits("metal"))
      if __media_vimage_available() != 0
        a = w_array_push(a, wvalue_bits("vimage"))
      return w_array_push(a, wvalue_bits("cpu"))
    if strcmp(kb, __qm_cstr(wvalue_bits("default"))) == 0
      return __media_backend_name_wv(__media_scale_default_backend())
    w_raise(w_str_concat(wvalue_bits("Scaler.info: unknown key '"), w_str_concat(w_string(kb), wvalue_bits("'"))))
  sc = __media_handle_get(hv, 4, wvalue_bits("Scaler#info"))
  if strcmp(kb, __qm_cstr(wvalue_bits("backend"))) == 0
    runs = raw_load_i64(sc, 200)
    req = raw_load_i32(sc, 192) ## i64
    b = runs > 0 ? (raw_load_i32(sc, 196) ## i64) : (req == 0 ? __media_scale_default_backend() : req)
    return __media_backend_name_wv(b)
  if strcmp(kb, __qm_cstr(wvalue_bits("taps"))) == 0
    return __qm_pair_wv(__wv_int(raw_load_i32(sc + 64, 4) ## i64), __wv_int(raw_load_i32(sc + 104, 4) ## i64))
  if strcmp(kb, __qm_cstr(wvalue_bits("runs"))) == 0
    return __wv_int(raw_load_i64(sc, 200))
  if strcmp(kb, __qm_cstr(wvalue_bits("seconds"))) == 0
    return __wv_float((raw_load_i64(sc, 208) ## f64) / ~1.0e9)
  if strcmp(kb, __qm_cstr(wvalue_bits("vimage_ok"))) == 0
    return raw_load_i32(sc, 44) != 0 ? 2 : 1
  if strcmp(kb, __qm_cstr(wvalue_bits("weights_x"))) == 0 || strcmp(kb, __qm_cstr(wvalue_bits("weights_y"))) == 0
    ax = raw_load_u8(kb, 8) == 120 ? (sc + 64) : (sc + 104)
    n = raw_load_i32(ax, 0) ## i64
    taps = raw_load_i32(ax, 4) ## i64
    st_arr = raw_load_i64(ax, 16)
    wt_arr = raw_load_i64(ax, 24)
    a = w_array_new_empty()
    j = 0
    while j < n
      r = w_array_new_empty()
      r = w_array_push(r, __wv_int(raw_load_i32(st_arr, j * 4) ## i64))
      t = 0
      while t < taps
        r = w_array_push(r, __wv_float(__qm_f32_load(wt_arr, j * taps + t)))
        t += 1
      a = w_array_push(a, r)
      j += 1
    return a
  w_raise(w_str_concat(wvalue_bits("Scaler#info: unknown key '"), w_str_concat(w_string(kb), wvalue_bits("'"))))
  0

fn w_media_scaler_free(hv) (i64) i64
  Tungsten.export!("w_media_scaler_free")
  __media_req_macos(wvalue_bits("w_media_scaler_free"))
  sc = __media_handle_peek(hv, 4)
  if sc == 0
    return 1
  __media_handle_drop(hv, 4)
  __media_scale_free(sc)
  free(sc)
  2

# ==============================================================================
# VideoToolbox Encoder & Segments (w_media_encoder_*, w_media_segment_*)
# ==============================================================================
# WMediaSample (24B): [0] offset(u64), [8] size(u32), [12] pts(i32), [16] dts(i32), [20] sync(u8)
# WMediaSegment (128B):
#   [0] fourcc(u32), [4] width(i32), [8] height(i32), [12] rate_num(i32), [16] rate_den(i32),
#   [24] format(ptr), [32] n(i32), [36] cap(i32), [40] s(ptr), [48] data(ptr),
#   [56] len(i64), [64] dcap(i64), [72] reorder(i32), [76] flags(u32),
#   [80] submitted(i32), [84] emitted(i32), [88] finished(i32), [92] err(i32),
#   [96] first_global(i64), [104] enc(ptr), [112] mu(ptr), [120] cv(ptr)
# MEncoder (208B):
#   [0] vt(ptr), [8] codec_idx(i64), [16] w(i32), [20] h(i32), [24] num(i32), [28] den(i32),
#   [32] bpp(i32), [36] ro(i32), [40] go(i32), [44] bo(i32), [48] siting(i32), [52] gop(i32),
#   [56] next(i64), [64] cur(ptr), [72] frames(i64), [80] segments(i64), [88] quality(f64),
#   [96] bitrate(i64), [104] reorder(i32), [108] speed(i32), [112] pinned_hevc_lvl(i32),
#   [120] conv_ns(i64), [128] submit_ns(i64), [136] wait_ns(i64), [144] kf_props(ptr),
#   [152] attach(ptr), [160..176] input[16], [176] scale(ptr), [184] scale_be(i32),
#   [188] scale_last(i32), [192] sbuf(ptr), [200] scale_ns(i64)

fn __media_seg_new() () i64
  s = calloc(1, 128)
  mu = calloc(1, 64)
  cv = calloc(1, 64)
  pthread_mutex_init(mu, 0)
  pthread_cond_init(cv, 0)
  raw_store_u64(s, 112, mu ## u64)
  raw_store_u64(s, 120, cv ## u64)
  s

fn __media_seg_reserve(s, more) (i64, i64) i64
  len = raw_load_i64(s, 56)
  dcap = raw_load_i64(s, 64)
  if len + more > dcap
    cap = dcap > 0 ? dcap : 1_048_576
    while cap < len + more
      cap *= 2
    d = realloc(raw_load_i64(s, 48), cap)
    if d == 0
      raw_store_u32(s, 92, (-900001) ## u32)
      return 0
    __qm_atomic_add_i64(__qm_state() + 296, cap - dcap)
    raw_store_u64(s, 48, d ## u64)
    raw_store_u64(s, 64, cap ## u64)
  n = raw_load_i32(s, 32) ## i64
  scap = raw_load_i32(s, 36) ## i64
  if n == scap
    ncap = scap > 0 ? scap * 2 : 64
    ns = realloc(raw_load_i64(s, 40), ncap * 24)
    if ns == 0
      raw_store_u32(s, 92, (-900001) ## u32)
      return 0
    raw_store_u64(s, 40, ns ## u64)
    raw_store_u32(s, 36, ncap ## u32)
  0

fn __media_seg_destroy(s) (i64) i64
  if s == 0
    return 0
  __qm_cfrelease(raw_load_i64(s, 24))
  __qm_atomic_add_i64(__qm_state() + 296, -raw_load_i64(s, 64))
  free(raw_load_i64(s, 48))
  free(raw_load_i64(s, 40))
  mu = raw_load_i64(s, 112)
  cv = raw_load_i64(s, 120)
  if mu != 0
    pthread_mutex_destroy(mu)
    free(mu)
  if cv != 0
    pthread_cond_destroy(cv)
    free(cv)
  free(s)
  0

fn __media_seg_calc_reorder(s) (i64) i64
  n = raw_load_i32(s, 32) ## i64
  s_arr = raw_load_i64(s, 40)
  sorted = malloc((n > 0 ? n : 1) * 4)
  i = 0
  while i < n
    raw_store_u32(sorted, i * 4, raw_load_u32(s_arr, i * 24 + 12))
    i += 1
  i = 1
  while i < n
    v = raw_load_i32(sorted, i * 4)
    j = i - 1
    while j >= 0 && raw_load_i32(sorted, j * 4) > v
      raw_store_u32(sorted, (j + 1) * 4, raw_load_u32(sorted, j * 4))
      j -= 1
    raw_store_u32(sorted, (j + 1) * 4, v ## u32)
    i += 1
  d = 0
  i = 0
  while i < n
    k = (raw_load_i32(sorted, i * 4) ## i64) - (raw_load_i32(s_arr, i * 24 + 12) ## i64)
    if k > d
      d = k
    i += 1
  raw_store_u32(s, 72, d ## u32)
  free(sorted)
  0

fn __media_frame_of_cmtime(t24, num, den) (i64, i64, i64) i64
  a = (raw_load_i64(t24, 0) ## i128) * (num ## i128)
  b = ((raw_load_i32(t24, 8) ## i64) ## i128) * (den ## i128)
  if b == 0
    return 0
  q = (a * 2 + b) / (b * 2)
  if a < 0 && ((a * 2 + b) % (b * 2)) != 0
    q -= 1
  q ## i64

fn __media_vt_enc_cb(outref, frameref, st_raw, flags_raw, sb) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_media_vt_enc_cb", keep: true)
  gcw = w_gc_foreign_enter(0)
  r = __media_vt_enc_cb__cb_body(outref, frameref, st_raw, flags_raw, sb)
  w_gc_foreign_leave(gcw)
  r

fn __media_vt_enc_cb__cb_body(outref, frameref, st_raw, flags_raw, sb) (i64, i64, i64, i64, i64) i64
  e = outref
  s = frameref
  mu = raw_load_i64(s, 112)
  cv = raw_load_i64(s, 120)
  st = __qm_sext32(st_raw)
  flags = flags_raw & 0xFFFF_FFFF
  pthread_mutex_lock(mu)
  if st != 0
    if raw_load_i32(s, 92) == 0
      raw_store_u32(s, 92, st ## u32)
  elsif sb == 0 || (flags & 2) != 0 # kVTEncodeInfo_FrameDropped = 2
    if raw_load_i32(s, 92) == 0
      raw_store_u32(s, 92, (-900001) ## u32)
  else
    cm = __qm_cm()
    cf = __qm_cf()
    fd = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetFormatDescription")), sb)
    cur_fd = raw_load_i64(s, 24)
    if cur_fd == 0
      pinned = raw_load_i32(e, 112) ## i64
      if pinned != 0
        ext = ffi_call_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetExtensions")), fd)
        atoms_k = __qm_const_ptr(cm, wvalue_bits("kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms"))
        atoms = __qm_cfdict_get(ext, atoms_k)
        hvcc_k = __qm_cfstr_wv(wvalue_bits("hvcC"))
        cfg = __qm_cfdict_get(atoms, hvcc_k)
        __qm_cfrelease(hvcc_k)
        if cfg == 0 || ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetLength")), cfg) < 13 || (raw_load_u8(ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetBytePtr")), cfg), 12) ## i64) != pinned
          raw_store_u32(s, 92, (-900004) ## u32)
      __qm_cfretain(fd)
      raw_store_u64(s, 24, fd ## u64)
    elsif ffi_call_i32_2(__qm_sym(cm, wvalue_bits("CMFormatDescriptionEqual")), cur_fd, fd) == 0
      if raw_load_i32(s, 92) == 0
        raw_store_u32(s, 92, (-900002) ## u32)
    bb = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetDataBuffer")), sb)
    blen = bb != 0 ? ffi_call_1(__qm_sym(cm, wvalue_bits("CMBlockBufferGetDataLength")), bb) : 0
    __media_seg_reserve(s, blen)
    if raw_load_i32(s, 92) == 0 && blen > 0
      cur_len = raw_load_i64(s, 56)
      ffi_call_i32_4(__qm_sym(cm, wvalue_bits("CMBlockBufferCopyDataBytes")), bb, 0, blen, raw_load_i64(s, 48) + cur_len)
      p24 = stack_alloc(24)
      d24 = stack_alloc(24)
      __qm_c_ret_cmtime(__qm_sym(cm, wvalue_bits("CMSampleBufferGetPresentationTimeStamp")), sb, p24)
      __qm_c_ret_cmtime(__qm_sym(cm, wvalue_bits("CMSampleBufferGetDecodeTimeStamp")), sb, d24)
      num = raw_load_i32(e, 24) ## i64
      den = raw_load_i32(e, 28) ## i64
      fg = raw_load_i64(s, 96)
      pf = __media_frame_of_cmtime(p24, num, den) - fg
      df = __qm_cmtime_is_valid(d24) != 0 ? (__media_frame_of_cmtime(d24, num, den) - fg) : pf
      sync = 1
      at = ffi_call_2(__qm_sym(cm, wvalue_bits("CMSampleBufferGetSampleAttachmentsArray")), sb, 0)
      if at != 0 && ffi_call_1(__qm_sym(cf, wvalue_bits("CFArrayGetCount")), at) > 0
        ad = ffi_call_2(__qm_sym(cf, wvalue_bits("CFArrayGetValueAtIndex")), at, 0)
        ns = __qm_cfdict_get(ad, __qm_const_ptr(cm, wvalue_bits("kCMSampleAttachmentKey_NotSync")))
        if ns != 0 && ffi_call_i32_1(__qm_sym(cf, wvalue_bits("CFBooleanGetValue")), ns) != 0
          sync = 0
      if pf < 0 || pf >= (raw_load_i32(s, 80) ## i64)
        if raw_load_i32(s, 92) == 0
          raw_store_u32(s, 92, (-900003) ## u32)
      idx = raw_load_i32(s, 32) ## i64
      raw_store_u32(s, 32, (idx + 1) ## u32)
      xp = raw_load_i64(s, 40) + idx * 24
      raw_store_u64(xp, 0, cur_len ## u64)
      raw_store_u32(xp, 8, blen ## u32)
      raw_store_u32(xp, 12, pf ## u32)
      raw_store_u32(xp, 16, df ## u32)
      raw_store_u8(xp, 20, sync ## u8)
      raw_store_u64(s, 56, (cur_len + blen) ## u64)
  em = (raw_load_i32(s, 84) ## i64) + 1
  raw_store_u32(s, 84, em ## u32)
  if raw_load_i32(s, 88) != 0 && em >= (raw_load_i32(s, 80) ## i64)
    raw_store_u64(s, 104, 0)
  pthread_cond_broadcast(cv)
  pthread_mutex_unlock(mu)
  0

fn __media_fp_vt_enc_cb() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_media_vt_enc_cb to i64)
  IR

fn __media_vt_complete(vt_sess, t24) (i64, i64) i64
  fp = __qm_sym(__qm_vt(), wvalue_bits("VTCompressionSessionCompleteFrames"))
  cp = stack_alloc(24)
  raw_memcpy(cp, t24, 24)
  on arm64
    return ffi_call_i32_2(fp, vt_sess, cp)
  0

fn __media_vt_encode_frame(vt_sess, pb, pts24, dur24, props, ref) (i64, i64, i64, i64, i64, i64) i64
  fp = __qm_sym(__qm_vt(), wvalue_bits("VTCompressionSessionEncodeFrame"))
  p_cp = stack_alloc(24)
  d_cp = stack_alloc(24)
  raw_memcpy(p_cp, pts24, 24)
  raw_memcpy(d_cp, dur24, 24)
  on arm64
    return ffi_call_i32_7(fp, vt_sess, pb, p_cp, d_cp, props, ref, 0)
  -1

fn __media_seg_wait(s) (i64) i64
  mu = raw_load_i64(s, 112)
  cv = raw_load_i64(s, 120)
  pthread_mutex_lock(mu)
  e = raw_load_i64(s, 104)
  if raw_load_i32(s, 84) < raw_load_i32(s, 80) && e != 0
    last = raw_load_i64(s, 96) + (raw_load_i32(s, 80) ## i64) - 1
    num = raw_load_i32(e, 24) ## i64
    den = raw_load_i32(e, 28) ## i64
    vt = raw_load_i64(e, 0)
    pthread_mutex_unlock(mu)
    t0 = __qm_now_ns()
    t24 = stack_alloc(24)
    __qm_cmtime_make(t24, last * den, num)
    __media_vt_complete(vt, t24)
    raw_store_u64(e, 136, (raw_load_i64(e, 136) + (__qm_now_ns() - t0)) ## u64)
    pthread_mutex_lock(mu)
  while raw_load_i32(s, 84) < raw_load_i32(s, 80)
    pthread_cond_wait(cv, mu)
  raw_store_u64(s, 104, 0)
  pthread_mutex_unlock(mu)
  0

fn __media_seg_finish(s, err_out) (i64, i64) i64
  if raw_load_i64(s, 104) != 0
    __media_seg_wait(s)
  err = raw_load_i32(s, 92) ## i64
  if err != 0
    if err == -900001
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("the segment failed to encode: VideoToolbox dropped a frame")) ## u64)
    elsif err == -900002
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("the segment failed to encode: format description changed")) ## u64)
    elsif err == -900004
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("the segment failed to encode: VideoToolbox did not emit the requested HEVC level")) ## u64)
    elsif err == -900003
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("the segment failed to encode: timestamp outside segment")) ## u64)
    else
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("the segment failed to encode: VideoToolbox error")) ## u64)
    return -1
  sub = raw_load_i32(s, 80) ## i64
  n = raw_load_i32(s, 32) ## i64
  if n != sub && sub > 0
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("the segment sample count does not match submitted frames")) ## u64)
    return -1
  if raw_load_i32(s, 72) < 0
    __media_seg_calc_reorder(s)
  0

fn __media_segment_ready(hv, what_wv) (i64, i64) i64
  s = __media_handle_get(hv, 2, what_wv)
  err_box = stack_alloc(8)
  if __media_seg_finish(s, err_box) != 0
    w_raise(w_str_concat(wvalue_bits("media: "), w_str_concat(what_wv, w_str_concat(wvalue_bits(": "), w_string(raw_load_i64(err_box, 0))))))
  s

fn __media_seg_free(s) (i64) i64
  if s == 0
    return 0
  if raw_load_i64(s, 104) != 0
    __media_seg_wait(s)
  __media_seg_destroy(s)

fn __media_h264_level_sym(lv) (i64) i64
  vt = __qm_vt()
  if lv == 0 || raw_load_u8(lv, 0) == 0 || __qm_cstr_eq_wv_ci(lv, wvalue_bits("auto")) != 0
    return __qm_const_ptr(vt, wvalue_bits("kVTProfileLevel_H264_High_AutoLevel"))
  if strcmp(lv, __qm_cstr(wvalue_bits("3.0"))) == 0 || strcmp(lv, __qm_cstr(wvalue_bits("3"))) == 0
    return __qm_const_ptr(vt, wvalue_bits("kVTProfileLevel_H264_High_3_0"))
  if strcmp(lv, __qm_cstr(wvalue_bits("3.1"))) == 0
    return __qm_const_ptr(vt, wvalue_bits("kVTProfileLevel_H264_High_3_1"))
  if strcmp(lv, __qm_cstr(wvalue_bits("3.2"))) == 0
    return __qm_const_ptr(vt, wvalue_bits("kVTProfileLevel_H264_High_3_2"))
  if strcmp(lv, __qm_cstr(wvalue_bits("4.0"))) == 0 || strcmp(lv, __qm_cstr(wvalue_bits("4"))) == 0
    return __qm_const_ptr(vt, wvalue_bits("kVTProfileLevel_H264_High_4_0"))
  if strcmp(lv, __qm_cstr(wvalue_bits("4.1"))) == 0
    return __qm_const_ptr(vt, wvalue_bits("kVTProfileLevel_H264_High_4_1"))
  if strcmp(lv, __qm_cstr(wvalue_bits("4.2"))) == 0
    return __qm_const_ptr(vt, wvalue_bits("kVTProfileLevel_H264_High_4_2"))
  if strcmp(lv, __qm_cstr(wvalue_bits("5.0"))) == 0 || strcmp(lv, __qm_cstr(wvalue_bits("5"))) == 0
    return __qm_const_ptr(vt, wvalue_bits("kVTProfileLevel_H264_High_5_0"))
  if strcmp(lv, __qm_cstr(wvalue_bits("5.1"))) == 0
    return __qm_const_ptr(vt, wvalue_bits("kVTProfileLevel_H264_High_5_1"))
  if strcmp(lv, __qm_cstr(wvalue_bits("5.2"))) == 0
    return __qm_const_ptr(vt, wvalue_bits("kVTProfileLevel_H264_High_5_2"))
  0

fn __media_hevc_level_id(lv, bits, out_prof64) (i64, i64, i64) i64
  id_val = 0
  maj = 0
  min_v = 0
  if strcmp(lv, __qm_cstr(wvalue_bits("1"))) == 0 || strcmp(lv, __qm_cstr(wvalue_bits("1.0"))) == 0
    id_val = 30; maj = 1; min_v = 0
  elsif strcmp(lv, __qm_cstr(wvalue_bits("2"))) == 0 || strcmp(lv, __qm_cstr(wvalue_bits("2.0"))) == 0
    id_val = 60; maj = 2; min_v = 0
  elsif strcmp(lv, __qm_cstr(wvalue_bits("2.1"))) == 0
    id_val = 63; maj = 2; min_v = 1
  elsif strcmp(lv, __qm_cstr(wvalue_bits("3"))) == 0 || strcmp(lv, __qm_cstr(wvalue_bits("3.0"))) == 0
    id_val = 90; maj = 3; min_v = 0
  elsif strcmp(lv, __qm_cstr(wvalue_bits("3.1"))) == 0
    id_val = 93; maj = 3; min_v = 1
  elsif strcmp(lv, __qm_cstr(wvalue_bits("4"))) == 0 || strcmp(lv, __qm_cstr(wvalue_bits("4.0"))) == 0
    id_val = 120; maj = 4; min_v = 0
  elsif strcmp(lv, __qm_cstr(wvalue_bits("4.1"))) == 0
    id_val = 123; maj = 4; min_v = 1
  elsif strcmp(lv, __qm_cstr(wvalue_bits("5"))) == 0 || strcmp(lv, __qm_cstr(wvalue_bits("5.0"))) == 0
    id_val = 150; maj = 5; min_v = 0
  elsif strcmp(lv, __qm_cstr(wvalue_bits("5.1"))) == 0
    id_val = 153; maj = 5; min_v = 1
  elsif strcmp(lv, __qm_cstr(wvalue_bits("5.2"))) == 0
    id_val = 156; maj = 5; min_v = 2
  elsif strcmp(lv, __qm_cstr(wvalue_bits("6"))) == 0 || strcmp(lv, __qm_cstr(wvalue_bits("6.0"))) == 0
    id_val = 180; maj = 6; min_v = 0
  elsif strcmp(lv, __qm_cstr(wvalue_bits("6.1"))) == 0
    id_val = 183; maj = 6; min_v = 1
  elsif strcmp(lv, __qm_cstr(wvalue_bits("6.2"))) == 0
    id_val = 186; maj = 6; min_v = 2
  else
    return 0
  pfx = bits == 10 ? __qm_cstr(wvalue_bits("HEVC_Main10_")) : __qm_cstr(wvalue_bits("HEVC_Main_"))
  pl = strlen(pfx)
  raw_memcpy(out_prof64, pfx, pl)
  raw_store_u8(out_prof64, pl, (48 + maj) ## u8)
  raw_store_u8(out_prof64, pl + 1, 95) # '_'
  raw_store_u8(out_prof64, pl + 2, (48 + min_v) ## u8)
  raw_store_u8(out_prof64, pl + 3, 0)
  id_val

fn __media_enc_open(cname, w, h, num, den, quality, bitrate, gop, in_s, site_s, reorder, speed, level_s, err_out) (i64, i64, i64, i64, i64, f64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  cidx = __media_codec_find(cname)
  if cidx < 0
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("unknown codec (h264, hevc, hevc10, prores422, prores422hq, prores422lt, prores422proxy)")) ## u64)
    return 0
  if w <= 0 || h <= 0 || (w & 1) != 0 || (h & 1) != 0
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("width and height must be positive and even")) ## u64)
    return 0
  if num <= 0 || den <= 0
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("rate must be a positive \[num, den]")) ## u64)
    return 0
  if quality > ~1.0 || (quality < ~0.0 && quality != -~1.0)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("quality must be in 0..1")) ## u64)
    return 0
  if gop < 1
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("gop must be at least 1")) ## u64)
    return 0
  vt = __qm_vt()
  cv = __qm_cv()
  psym = __media_codec_profile_sym_wv(cidx)
  prof_cf = psym != 0 ? __qm_const_ptr(vt, psym) : 0
  hevc_prof = stack_alloc(64)
  raw_store_u8(hevc_prof, 0, 0)
  pinned_hevc = 0
  if level_s != 0 && raw_load_u8(level_s, 0) != 0 && __qm_cstr_eq_wv_ci(level_s, wvalue_bits("auto")) == 0
    fcc = __media_codec_fourcc(cidx)
    if fcc == 0x68766331
      pinned_hevc = __media_hevc_level_id(level_s, __media_codec_bits(cidx), hevc_prof)
      if pinned_hevc == 0
        raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("unknown HEVC level (1 .. 6.2, auto)")) ## u64)
        return 0
    elsif fcc == 0x61766331
      prof_cf = __media_h264_level_sym(level_s)
      if prof_cf == 0
        raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("unknown H.264 level (3.0 .. 5.2, auto)")) ## u64)
        return 0
    else
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("level: applies to H.264 and HEVC only")) ## u64)
      return 0

  e = calloc(1, 208)
  raw_store_u64(e, 8, cidx ## u64)
  raw_store_u32(e, 16, w ## u32)
  raw_store_u32(e, 20, h ## u32)
  raw_store_u32(e, 24, num ## u32)
  raw_store_u32(e, 28, den ## u32)
  raw_store_u32(e, 52, gop ## u32)
  raw_store_f64(e, 88, quality)
  raw_store_u64(e, 96, bitrate ## u64)
  raw_store_u32(e, 104, reorder ## u32)
  raw_store_u32(e, 108, speed ## u32)
  raw_store_u32(e, 112, pinned_hevc ## u32)
  in_p = (in_s != 0 && raw_load_u8(in_s, 0) != 0) ? in_s : __qm_cstr(wvalue_bits("rgba"))
  il = strlen(in_p)
  if il > 15
    il = 15
  raw_memcpy(e + 160, in_p, il)
  raw_store_u8(e, 160 + il, 0)
  if __media_input_layout(e + 160, e + 32, e + 36, e + 40, e + 44) == 0
    free(e)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("unknown input layout (rgba, bgra, argb, rgb24, bgr24)")) ## u64)
    return 0
  sit = __media_siting_id(site_s)
  if sit < 0
    free(e)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("unknown chroma siting (left, center, topleft)")) ## u64)
    return 0
  raw_store_u32(e, 48, sit ## u32)

  spec = __qm_cfdict_mut()
  __qm_cfdict_set(spec, __qm_const_ptr(vt, wvalue_bits("kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder")), __qm_cfbool(1))
  src_d = __qm_cfdict_mut()
  pix_n = __qm_cfint(__media_codec_pix(cidx))
  wn = __qm_cfint(w)
  hn = __qm_cfint(h)
  ios = __qm_cfdict_mut()
  __qm_cfdict_set(src_d, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferPixelFormatTypeKey")), pix_n)
  __qm_cfdict_set(src_d, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferWidthKey")), wn)
  __qm_cfdict_set(src_d, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferHeightKey")), hn)
  __qm_cfdict_set(src_d, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferIOSurfacePropertiesKey")), ios)
  __qm_cfdict_set(src_d, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferMetalCompatibilityKey")), __qm_cfbool(1))
  sess_box = stack_alloc(8)
  raw_store_u64(sess_box, 0, 0)
  st = ffi_call_i32_10(__qm_sym(vt, wvalue_bits("VTCompressionSessionCreate")), 0, w, h, __media_codec_fourcc(cidx), spec, src_d, 0, __media_fp_vt_enc_cb(), e, sess_box)
  __qm_cfrelease(pix_n)
  __qm_cfrelease(wn)
  __qm_cfrelease(hn)
  __qm_cfrelease(ios)
  __qm_cfrelease(src_d)
  __qm_cfrelease(spec)
  sess = raw_load_u64(sess_box, 0) ## i64
  if st != 0 || sess == 0
    free(e)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("VideoToolbox cannot create compression session")) ## u64)
    return 0
  raw_store_u64(e, 0, sess ## u64)

  setp = __qm_sym(vt, wvalue_bits("VTSessionSetProperty"))
  ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_RealTime")), __qm_cfbool(0))
  bad = 0
  if raw_load_u8(hevc_prof, 0) != 0
    cfs = __qm_cfstr_cstr(hevc_prof)
    if ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_ProfileLevel")), cfs) != 0
      bad = 1
    __qm_cfrelease(cfs)
  elsif prof_cf != 0
    if ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_ProfileLevel")), prof_cf) != 0
      bad = 1
  if __media_codec_quality_ok(cidx) != 0
    ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_AllowFrameReordering")), __qm_cfbool(reorder))
    kfi = __qm_cfint(reorder != 0 ? 2 * gop : gop)
    ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_MaxKeyFrameInterval")), kfi)
    __qm_cfrelease(kfi)
    if __media_codec_fourcc(cidx) == 0x68766331
      ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_AllowOpenGOP")), __qm_cfbool(0))
    if __media_codec_fourcc(cidx) == 0x61766331
      ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_H264EntropyMode")), __qm_const_ptr(vt, wvalue_bits("kVTH264EntropyMode_CABAC")))
    if bitrate > 0
      br_n = __qm_cfint(bitrate)
      ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_AverageBitRate")), br_n)
      __qm_cfrelease(br_n)
    else
      qn = __qm_cfdbl(quality >= ~0.0 ? quality : ~0.75)
      ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_Quality")), qn)
      __qm_cfrelease(qn)
    if speed != 0
      ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality")), __qm_cfbool(1))
  fps_n = __qm_cfdbl((num ## f64) / (den ## f64))
  ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_ExpectedFrameRate")), fps_n)
  __qm_cfrelease(fps_n)
  c709_p = __qm_const_ptr(cv, wvalue_bits("kCVImageBufferColorPrimaries_ITU_R_709_2"))
  c709_t = __qm_const_ptr(cv, wvalue_bits("kCVImageBufferTransferFunction_ITU_R_709_2"))
  c709_m = __qm_const_ptr(cv, wvalue_bits("kCVImageBufferYCbCrMatrix_ITU_R_709_2"))
  ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_ColorPrimaries")), c709_p)
  ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_TransferFunction")), c709_t)
  ffi_call_i32_3(setp, sess, __qm_const_ptr(vt, wvalue_bits("kVTCompressionPropertyKey_YCbCrMatrix")), c709_m)
  if bad != 0 || ffi_call_i32_1(__qm_sym(vt, wvalue_bits("VTCompressionSessionPrepareToEncodeFrames")), sess) != 0
    ffi_call_1(__qm_sym(vt, wvalue_bits("VTCompressionSessionInvalidate")), sess)
    __qm_cfrelease(sess)
    free(e)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("VideoToolbox cannot prepare codec/size/level")) ## u64)
    return 0

  kfd = __qm_cfdict_mut()
  __qm_cfdict_set(kfd, __qm_const_ptr(vt, wvalue_bits("kVTEncodeFrameOptionKey_ForceKeyFrame")), __qm_cfbool(1))
  raw_store_u64(e, 144, kfd ## u64)
  loc = __qm_const_ptr(cv, sit == 1 ? wvalue_bits("kCVImageBufferChromaLocation_Center") : (sit == 2 ? wvalue_bits("kCVImageBufferChromaLocation_TopLeft") : wvalue_bits("kCVImageBufferChromaLocation_Left")))
  att = __qm_cfdict_mut()
  __qm_cfdict_set(att, __qm_const_ptr(cv, wvalue_bits("kCVImageBufferColorPrimariesKey")), c709_p)
  __qm_cfdict_set(att, __qm_const_ptr(cv, wvalue_bits("kCVImageBufferTransferFunctionKey")), c709_t)
  __qm_cfdict_set(att, __qm_const_ptr(cv, wvalue_bits("kCVImageBufferYCbCrMatrixKey")), c709_m)
  __qm_cfdict_set(att, __qm_const_ptr(cv, wvalue_bits("kCVImageBufferChromaLocationTopFieldKey")), loc)
  __qm_cfdict_set(att, __qm_const_ptr(cv, wvalue_bits("kCVImageBufferChromaLocationBottomFieldKey")), loc)
  raw_store_u64(e, 152, att ## u64)
  e

fn __media_enc_free(e) (i64) i64
  if e == 0
    return 0
  t24 = stack_alloc(24)
  __qm_cmtime_invalid(t24)
  vt = __qm_vt()
  sess = raw_load_i64(e, 0)
  __media_vt_complete(sess, t24)
  cur = raw_load_i64(e, 64)
  if cur != 0
    __media_seg_destroy(cur)
    raw_store_u64(e, 64, 0)
  ffi_call_1(__qm_sym(vt, wvalue_bits("VTCompressionSessionInvalidate")), sess)
  __qm_cfrelease(sess)
  __qm_cfrelease(raw_load_i64(e, 144))
  __qm_cfrelease(raw_load_i64(e, 152))
  sp = raw_load_i64(e, 176)
  if sp != 0
    __media_scale_free(sp)
    free(sp)
  free(raw_load_i64(e, 192))
  free(e)
  0

fn __media_enc_buffer(e) (i64) i64
  pool = ffi_call_1(__qm_sym(__qm_vt(), wvalue_bits("VTCompressionSessionGetPixelBufferPool")), raw_load_i64(e, 0))
  if pool == 0
    return 0
  pb_box = stack_alloc(8)
  raw_store_u64(pb_box, 0, 0)
  rc = ffi_call_i32_3(__qm_sym(__qm_cv(), wvalue_bits("CVPixelBufferPoolCreatePixelBuffer")), 0, pool, pb_box)
  rc == 0 ? raw_load_i64(pb_box, 0) : 0

fn __media_enc_cur_seg(e) (i64) i64
  s = raw_load_i64(e, 64)
  if s == 0
    s = __media_seg_new()
    cidx = raw_load_i64(e, 8)
    raw_store_u32(s, 0, __media_codec_fourcc(cidx) ## u32)
    raw_store_u32(s, 4, raw_load_u32(e, 16))
    raw_store_u32(s, 8, raw_load_u32(e, 20))
    raw_store_u32(s, 12, raw_load_u32(e, 24))
    raw_store_u32(s, 16, raw_load_u32(e, 28))
    raw_store_u64(s, 96, raw_load_u64(e, 56))
    raw_store_u64(s, 104, e ## u64)
    fl = (raw_load_i32(e, 104) != 0 && __media_codec_quality_ok(cidx) != 0) ? 1 : 0
    raw_store_u32(s, 76, fl ## u32)
    raw_store_u64(e, 64, s ## u64)
  s

fn __media_enc_submit(e, pb) (i64, i64) i64
  s = __media_enc_cur_seg(e)
  cv = __qm_cv()
  ffi_call_3(__qm_sym(cv, wvalue_bits("CVBufferSetAttachments")), pb, raw_load_i64(e, 152), 1) # kCVAttachmentMode_ShouldPropagate = 1
  t1 = __qm_now_ns()
  mu = raw_load_i64(s, 112)
  pthread_mutex_lock(mu)
  local = raw_load_i32(s, 80) ## i64
  raw_store_u32(s, 80, (local + 1) ## u32)
  pthread_mutex_unlock(mu)
  pts = stack_alloc(24)
  dur = stack_alloc(24)
  nxt = raw_load_i64(e, 56)
  num = raw_load_i32(e, 24) ## i64
  den = raw_load_i32(e, 28) ## i64
  __qm_cmtime_make(pts, nxt * den, num)
  __qm_cmtime_make(dur, den, num)
  st = __media_vt_encode_frame(raw_load_i64(e, 0), pb, pts, dur, local == 0 ? raw_load_i64(e, 144) : 0, s)
  ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferRelease")), pb)
  if st != 0
    pthread_mutex_lock(mu)
    raw_store_u32(s, 80, (raw_load_i32(s, 80) - 1) ## u32)
    pthread_mutex_unlock(mu)
    return st
  raw_store_u64(e, 56, (nxt + 1) ## u64)
  raw_store_u64(e, 72, (raw_load_i64(e, 72) + 1) ## u64)
  raw_store_u64(e, 128, (raw_load_i64(e, 128) + (__qm_now_ns() - t1)) ## u64)
  0

fn __media_enc_encode_rgb(e, src, stride) (i64, i64, i64) i64
  pb = __media_enc_buffer(e)
  if pb == 0
    return -1
  t0 = __qm_now_ns()
  cv = __qm_cv()
  ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), pb, 0)
  mc = stack_alloc(112)
  raw_memset(mc, 0, 112)
  cidx = raw_load_i64(e, 8)
  raw_store_u64(mc, 0, src ## u64)
  raw_store_u64(mc, 8, stride ## u64)
  raw_store_u32(mc, 16, raw_load_u32(e, 32))
  raw_store_u32(mc, 20, raw_load_u32(e, 36))
  raw_store_u32(mc, 24, raw_load_u32(e, 40))
  raw_store_u32(mc, 28, raw_load_u32(e, 44))
  raw_store_u32(mc, 32, raw_load_u32(e, 16))
  raw_store_u32(mc, 36, raw_load_u32(e, 20))
  raw_store_u64(mc, 40, ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pb, 0) ## u64)
  raw_store_u64(mc, 48, ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, 0) ## u64)
  raw_store_u64(mc, 56, ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pb, 1) ## u64)
  raw_store_u64(mc, 64, ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, 1) ## u64)
  raw_store_u32(mc, 72, __media_codec_bits(cidx) ## u32)
  raw_store_u32(mc, 76, 2)
  raw_store_u32(mc, 80, __media_codec_vsub(cidx) ## u32)
  raw_store_u32(mc, 84, raw_load_u32(e, 48))
  __media_convert_run(mc)
  ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pb, 0)
  raw_store_u64(e, 120, (raw_load_i64(e, 120) + (__qm_now_ns() - t0)) ## u64)
  __media_enc_submit(e, pb)

fn __media_enc_cut(e) (i64) i64
  s = raw_load_i64(e, 64)
  if s == 0
    return 0
  mu = raw_load_i64(s, 112)
  pthread_mutex_lock(mu)
  raw_store_u32(s, 88, 1)
  raw_store_u32(s, 72, (-1) ## u32)
  if raw_load_i32(s, 84) >= raw_load_i32(s, 80)
    raw_store_u64(s, 104, 0)
  pthread_mutex_unlock(mu)
  raw_store_u64(e, 64, 0)
  raw_store_u64(e, 80, (raw_load_i64(e, 80) + 1) ## u64)
  s

fn w_media_encoder_new(wv, hv, codecv, numv, denv, qv, brv, gopv, inv, sitev, reorderv, speedv) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_media_encoder_new")
  __media_req_macos(wvalue_bits("w_media_encoder_new"))
  cname = stack_alloc(32)
  in_b = stack_alloc(16)
  site_b = stack_alloc(16)
  __qm_str_copy(codecv, cname, 32)
  __qm_str_copy(inv, in_b, 16)
  __qm_str_copy(sitev, site_b, 16)
  err_box = stack_alloc(8)
  e = __media_enc_open(cname, __qm_int(wv, 0, wvalue_bits("width")), __qm_int(hv, 0, wvalue_bits("height")), __qm_int(numv, 24, wvalue_bits("rate numerator")), __qm_int(denv, 1, wvalue_bits("rate denominator")), __qm_num_or(qv, -~1.0, wvalue_bits("quality")), __qm_int(brv, 0, wvalue_bits("bitrate")), __qm_int(gopv, 48, wvalue_bits("gop")), in_b, site_b, __qm_truthy(reorderv), __qm_truthy(speedv), 0, err_box)
  if e == 0
    __media_raise2(wvalue_bits("VideoEncoder: "), raw_load_i64(err_box, 0))
  __wv_int(__media_handle_new(e, 1))

# Scale one source: frame into the encoder's own RGBA buffer (width x 4 bytes a row); returns its address.
fn __media_enc_scale(e, src, stridev, avail) (i64, i64, i64, i64) i64
  sp = raw_load_i64(e, 176)
  w = raw_load_i32(e, 16) ## i64
  h = raw_load_i32(e, 20) ## i64
  sstride = __qm_int(stridev, (raw_load_i32(sp, 12) ## i64) * 4, wvalue_bits("stride"))
  err_box = stack_alloc(8)
  t0 = __qm_now_ns()
  sbuf = raw_load_i64(e, 192)
  b = __media_scale_run(sp, raw_load_i32(e, 184) ## i64, src, sstride, avail < 0 ? 0 : avail, sbuf, w * 4, w * 4 * h, err_box)
  if b < 0
    __media_raise2(wvalue_bits("VideoEncoder#encode: scaling the frame: "), raw_load_i64(err_box, 0))
  raw_store_u64(e, 200, (raw_load_i64(e, 200) + (__qm_now_ns() - t0)) ## u64)
  raw_store_u32(e, 188, b ## u32)
  sbuf

fn w_media_encoder_scale(ev, srcv, offv, stridev) (i64, i64, i64, i64) i64
  Tungsten.export!("w_media_encoder_scale")
  __media_req_macos(wvalue_bits("w_media_encoder_scale"))
  e = __media_handle_get(ev, 1, wvalue_bits("VideoEncoder#encode"))
  avail_box = stack_alloc(8)
  src = __media_pixels(srcv, __qm_int(offv, 0, wvalue_bits("offset")), avail_box, wvalue_bits("VideoEncoder#encode"))
  __wv_int(__media_enc_scale(e, src, stridev, raw_load_i64(avail_box, 0)))

fn w_media_encoder_encode(ev, srcv, offv, stridev) (i64, i64, i64, i64) i64
  Tungsten.export!("w_media_encoder_encode")
  __media_req_macos(wvalue_bits("w_media_encoder_encode"))
  e = __media_handle_get(ev, 1, wvalue_bits("VideoEncoder#encode"))
  avail_box = stack_alloc(8)
  src = __media_pixels(srcv, __qm_int(offv, 0, wvalue_bits("offset")), avail_box, wvalue_bits("VideoEncoder#encode"))
  avail = raw_load_i64(avail_box, 0)
  sp = raw_load_i64(e, 176)
  w = raw_load_i32(e, 16) ## i64
  h = raw_load_i32(e, 20) ## i64
  bpp = raw_load_i32(e, 32) ## i64
  sv_cur = stridev
  if sp != 0
    src = __media_enc_scale(e, src, stridev, avail)
    avail = w * 4 * h
    sv_cur = 0
  stride = __qm_int(sv_cur, w * bpp, wvalue_bits("stride"))
  if stride < w * bpp
    w_raise(wvalue_bits("VideoEncoder#encode: stride is less than width x bpp"))
  if avail >= 0 && (stride * (h - 1) + w * bpp) > avail
    w_raise(wvalue_bits("VideoEncoder#encode: buffer too short for frame"))
  if ffi_call_1(__qm_sym(__qm_vt(), wvalue_bits("VTCompressionSessionGetPixelBufferPool")), raw_load_i64(e, 0)) == 0
    w_raise(wvalue_bits("VideoEncoder#encode: VideoToolbox has no pixel buffer pool"))
  st = __media_enc_encode_rgb(e, src, stride)
  if st == -1
    w_raise(wvalue_bits("VideoEncoder#encode: no pixel buffer from pool"))
  if st != 0
    w_raise(wvalue_bits("VideoEncoder#encode: VideoToolbox failed to encode frame"))
  cur = raw_load_i64(e, 64)
  __wv_int(cur != 0 ? (raw_load_i32(cur, 80) ## i64) : 0)

# ---- Frames written by the GPU (core/media/frame_gpu.w) ----
#
# w_media_encoder_surface hands out a pixel buffer of the encoder's own pool as a video surface (handle kind 14);
# w_media_surface_buffers gives its planes as Metal buffers over the same IOSurface memory, so a compute kernel writes
# what the media engine reads; w_media_encoder_submit encodes the surface and takes it over. No byte passes through the
# CPU. The Metal buffers come from Core Video's CVMetalBufferCache (macOS 15).

fn w_media_encoder_surface(ev) (i64) i64
  Tungsten.export!("w_media_encoder_surface")
  __media_req_macos(wvalue_bits("w_media_encoder_surface"))
  e = __media_handle_get(ev, 1, wvalue_bits("VideoEncoder#encode"))
  pb = __media_enc_buffer(e)
  if pb == 0
    w_raise(wvalue_bits("VideoEncoder#encode: no pixel buffer from pool"))
  __wv_int(__media_handle_new(pb, 14))

fn w_media_encoder_submit(ev, sv) (i64, i64) i64
  Tungsten.export!("w_media_encoder_submit")
  __media_req_macos(wvalue_bits("w_media_encoder_submit"))
  e = __media_handle_get(ev, 1, wvalue_bits("VideoEncoder#encode"))
  pb = __media_handle_get(sv, 14, wvalue_bits("VideoEncoder#encode"))
  __media_handle_drop(sv, 14)
  if __media_enc_submit(e, pb) != 0
    w_raise(wvalue_bits("VideoEncoder#encode: VideoToolbox failed to encode frame"))
  __wv_int(raw_load_i32(raw_load_i64(e, 64), 80) ## i64)

# The process's CVMetalBufferCache on the default device, or 0 (no Metal, or a macOS without it).
fn __media_buffer_cache() () i64
  if __media_metal_available() == 0
    return 0
  st = __qm_init()
  c = __qm_atomic_load_i64(st + 328)
  if c != 0
    return c == -1 ? 0 : c
  fp = __qm_sym(__qm_cv(), wvalue_bits("CVMetalBufferCacheCreate"))
  box = stack_alloc(8)
  raw_store_u64(box, 0, 0)
  if fp != 0 && ffi_call_i32_4(fp, 0, 0, raw_load_i64(st, 320), box) != 0
    raw_store_u64(box, 0, 0)
  c = raw_load_i64(box, 0)
  if __qm_atomic_cas_i64(st + 328, 0, c == 0 ? -1 : c) == 0
    __qm_cfrelease(c)
    c = __qm_atomic_load_i64(st + 328)
  c == -1 ? 0 : c

# A metal_buffer value over `mtl` from `off` on; retains `mtl` (metal_buffer_release lets go).
fn __media_buffer_wv(mtl, off, size) (i64, i64, i64) i64
  __qm_msg0(mtl, wvalue_bits("retain"))
  obj = __mg_alloc_typed(32, 15)
  bv = WMetalBufferObj.at(obj)
  bv$handle = mtl ## u64
  bv$size = size
  bv$offset = off
  obj

# [pixel format, width, height, buffer, bytes a row, buffer, bytes a row]: one buffer and stride a plane (one for packed
# formats). nil when the planes cannot be Metal buffers here: convert on the CPU then.
fn w_media_surface_buffers(sv) (i64) i64
  Tungsten.export!("w_media_surface_buffers")
  __media_req_macos(wvalue_bits("w_media_surface_buffers"))
  pb = __media_handle_get(sv, 14, wvalue_bits("surface_buffers"))
  cache = __media_buffer_cache()
  cv = __qm_cv()
  surf = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetIOSurface")), pb)
  if cache == 0 || surf == 0
    return 0
  pool = __qm_pool_push()
  box = stack_alloc(8)
  raw_store_u64(box, 0, 0)
  rc = ffi_call_i32_4(__qm_sym(cv, wvalue_bits("CVMetalBufferCacheCreateBufferFromImage")), 0, cache, pb, box)
  cvb = raw_load_i64(box, 0)
  mtl = rc == 0 && cvb != 0 ? ffi_call_1(__qm_sym(cv, wvalue_bits("CVMetalBufferGetBuffer")), cvb) : 0
  if mtl == 0
    __qm_cfrelease(cvb)
    __qm_pool_pop(pool)
    return 0
  # Core Video's buffer starts at the first plane, some bytes into the surface, though its length is the whole
  # surface's. IOSurface gives each plane's address in one mapping; the start is believed only when the GPU's address of
  # it and the plane's agree within a page.
  ios = __qm_iosurface()
  planar = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferIsPlanar")), pb) & 0xFF
  base = planar != 0 ? ffi_call_2(__qm_sym(ios, wvalue_bits("IOSurfaceGetBaseAddressOfPlane")), surf, 0) : ffi_call_1(__qm_sym(ios, wvalue_bits("IOSurfaceGetBaseAddress")), surf)
  page = raw_load_i64(__mg_init_objc(), 232)
  if ((__qm_msg0(mtl, wvalue_bits("gpuAddress")) ^ base) & (page - 1)) != 0
    __qm_cfrelease(cvb)
    __qm_pool_pop(pool)
    return 0
  total = __qm_msg0(mtl, wvalue_bits("length"))
  planes = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetPlaneCount")), pb)
  r = w_array_new_empty()
  r = w_array_push(r, __wv_int(ffi_call_i32_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetPixelFormatType")), pb) & 0xFFFF_FFFF))
  r = w_array_push(r, __wv_int(ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetWidth")), pb)))
  r = w_array_push(r, __wv_int(ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeight")), pb)))
  i = 0
  while i < (planes == 0 ? 1 : planes)
    if planes == 0
      off = 0
      stride = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRow")), pb)
      rows = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeight")), pb)
    else
      off = ffi_call_2(__qm_sym(ios, wvalue_bits("IOSurfaceGetBaseAddressOfPlane")), surf, i) - base
      stride = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, i)
      rows = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeightOfPlane")), pb, i)
    if off < 0 || off + stride * rows > total
      __qm_cfrelease(cvb)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("media: surface_buffers: a plane lies outside the surface's Metal buffer"))
    r = w_array_push(r, __media_buffer_wv(mtl, off, stride * rows))
    r = w_array_push(r, __wv_int(stride))
    i += 1
  __qm_cfrelease(cvb)
  __qm_pool_pop(pool)
  r

# An integer argument that may come from a literal: those arrive unboxed, where 1 and 2 are also false and true.
fn __media_count(wv, dflt, what_wv) (i64, i64, i64) i64
  if wv == 1 || wv == 2
    return wv
  __qm_int(wv, dflt, what_wv)

# A frame in caller memory as a Metal buffer: `rows` rows of `row` bytes, `stride` apart, from `offset` on. Returns
# [buffer, stride, kind]. Kind 1: the caller's own pages, which must stay as they are until the GPU has read them; 2: the
# same for a read-only file mapping (an Mmap); 3: the caller's own Metal buffer; 0: a copy, made when an address or a
# stride is not a multiple of 4 or Metal will not map the pages. nil without Metal.
fn w_media_gpu_source(srcv, offv, stridev, rowv, rowsv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_media_gpu_source")
  __media_req_macos(wvalue_bits("w_media_gpu_source"))
  if __media_metal_available() == 0
    return 0
  what = wvalue_bits("VideoEncoder#encode")
  off = __media_count(offv, 0, wvalue_bits("offset"))
  row = __media_count(rowv, 0, wvalue_bits("row bytes"))
  rows = __media_count(rowsv, 0, wvalue_bits("rows"))
  stride = __media_count(stridev, row, wvalue_bits("stride"))
  if stride < row
    w_raise(wvalue_bits("VideoEncoder#encode: stride is less than width x bpp"))
  need = stride * (rows - 1) + row
  avail_box = stack_alloc(8)
  src = __media_pixels(srcv, off, avail_box, what)
  avail = raw_load_i64(avail_box, 0)
  if avail >= 0 && need > avail
    w_raise(wvalue_bits("VideoEncoder#encode: buffer too short for frame"))
  aligned = ((src | stride) & 3) == 0 ? 1 : 0
  kind = __wv_is_mmap?(srcv) ? 2 : 1
  buf = 0
  if aligned != 0 && __media_is_metal_buffer(srcv) != 0
    gv = WMetalBufferObj.at(srcv)
    buf = __media_buffer_wv(gv$handle ## i64, gv$offset + off, need)
    kind = 3
  dev = raw_load_i64(__qm_init(), 320)
  if aligned != 0 && buf == 0
    psz = raw_load_i64(__mg_init_objc(), 232)
    base = src & (0 - psz)
    len = ((src + need + psz - 1) & (0 - psz)) - base
    mtl = __qm_msg4(dev, wvalue_bits("newBufferWithBytesNoCopy:length:options:deallocator:"), base, len, 0, 0)
    if mtl != 0
      buf = __media_buffer_wv(mtl, src - base, need)
      __qm_msg0(mtl, wvalue_bits("release"))
  if buf == 0
    kind = 0
    tight = (row + 15) & (-16)
    mtl = __qm_msg2(dev, wvalue_bits("newBufferWithLength:options:"), tight * rows, 0)
    if mtl == 0
      w_raise(wvalue_bits("media: no memory for a Metal buffer"))
    dst = __qm_msg0(mtl, wvalue_bits("contents"))
    y = 0
    while y < rows
      raw_memcpy(dst + y * tight, src + y * stride, row)
      y += 1
    buf = __media_buffer_wv(mtl, 0, tight * rows)
    __qm_msg0(mtl, wvalue_bits("release"))
    stride = tight
  r = w_array_new_empty()
  r = w_array_push(r, buf)
  r = w_array_push(r, __wv_int(stride))
  w_array_push(r, __wv_int(kind))

# Copy `rows` rows of `row` bytes between two pixel memories (addresses, byte arrays, mappings, Metal buffers).
fn w_media_copy_rows(dstv, doffv, dstridev, srcv, soffv, sstridev, rowv, rowsv) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_media_copy_rows")
  row = __media_count(rowv, 0, wvalue_bits("row bytes"))
  rows = __media_count(rowsv, 0, wvalue_bits("rows"))
  ds = __media_count(dstridev, row, wvalue_bits("stride"))
  ss = __media_count(sstridev, row, wvalue_bits("stride"))
  if row <= 0 || rows <= 0
    return 0
  if ds < row || ss < row
    w_raise(wvalue_bits("media: copy_rows: stride is less than a row"))
  avail_box = stack_alloc(8)
  dst = __media_pixels(dstv, __media_count(doffv, 0, wvalue_bits("offset")), avail_box, wvalue_bits("copy_rows"))
  avail = raw_load_i64(avail_box, 0)
  if avail >= 0 && ds * (rows - 1) + row > avail
    w_raise(wvalue_bits("media: copy_rows: destination too short"))
  src = __media_pixels(srcv, __media_count(soffv, 0, wvalue_bits("offset")), avail_box, wvalue_bits("copy_rows"))
  avail = raw_load_i64(avail_box, 0)
  if avail >= 0 && ss * (rows - 1) + row > avail
    w_raise(wvalue_bits("media: copy_rows: source too short"))
  y = 0
  while y < rows
    raw_memcpy(dst + y * ds, src + y * ss, row)
    y += 1
  0

fn w_media_encoder_set(ev, keyv, v) (i64, i64, i64) i64
  Tungsten.export!("w_media_encoder_set")
  __media_req_macos(wvalue_bits("w_media_encoder_set"))
  e = __media_handle_get(ev, 1, wvalue_bits("VideoEncoder#set"))
  kb = stack_alloc(32)
  __qm_str_copy(keyv, kb, 32)
  if strcmp(kb, __qm_cstr(wvalue_bits("source"))) == 0
    old_sp = raw_load_i64(e, 176)
    if old_sp != 0
      __media_scale_free(old_sp)
      free(old_sp)
      raw_store_u64(e, 176, 0)
    free(raw_load_i64(e, 192))
    raw_store_u64(e, 192, 0)
    if v == 0
      return 0
    if raw_load_i32(e, 32) != 4
      w_raise(wvalue_bits("VideoEncoder: source: scaling needs 4-byte pixels (rgba, bgra)"))
    sw = __qm_int(__qm_arr_at(v, 0), 0, wvalue_bits("source width"))
    sh = __qm_int(__qm_arr_at(v, 1), 0, wvalue_bits("source height"))
    fnm = stack_alloc(32)
    bnm = stack_alloc(32)
    __qm_str_copy(__qm_arr_at(v, 2), fnm, 32)
    __qm_str_copy(__qm_arr_at(v, 6), bnm, 32)
    filt = __media_filter_id(fnm)
    be = __media_backend_id(bnm)
    if filt < 0 || be < 0
      w_raise(wvalue_bits("VideoEncoder: unknown filter or scale backend"))
    w = raw_load_i32(e, 16) ## i64
    h = raw_load_i32(e, 20) ## i64
    crop = stack_alloc(32)
    raw_store_f64(crop, 0, ~0.0)
    raw_store_f64(crop, 8, ~0.0)
    raw_store_f64(crop, 16, sw ## f64)
    raw_store_f64(crop, 24, sh ## f64)
    rect = stack_alloc(16)
    raw_store_u32(rect, 0, 0)
    raw_store_u32(rect, 4, 0)
    raw_store_u32(rect, 8, w ## u32)
    raw_store_u32(rect, 12, h ## u32)
    cv = __qm_arr_at(v, 3)
    rv = __qm_arr_at(v, 4)
    fv = __qm_arr_at(v, 5)
    if cv != 0
      i = 0
      while i < 4
        raw_store_f64(crop, i * 8, __qm_num_or(__qm_arr_at(cv, i), raw_load_f64(crop, i * 8), wvalue_bits("crop")))
        i += 1
    if rv != 0
      i = 0
      while i < 4
        raw_store_u32(rect, i * 4, __qm_int(__qm_arr_at(rv, i), raw_load_i32(rect, i * 4) ## i64, wvalue_bits("rect")) ## u32)
        i += 1
    fill = stack_alloc(8)
    raw_store_u8(fill, 0, 0)
    raw_store_u8(fill, 1, 0)
    raw_store_u8(fill, 2, 0)
    raw_store_u8(fill, 3, 255)
    if fv != 0
      i = 0
      while i < 4
        raw_store_u8(fill, i, __qm_int(__qm_arr_at(fv, i), raw_load_u8(fill, i) ## i64, wvalue_bits("fill")) ## u8)
        i += 1
    sp = calloc(1, 192)
    err_box = stack_alloc(8)
    if __media_scale_plan(sp, 4, 1, filt, sw, sh, w, h, crop, rect, 1, 1, ~0.5, ~0.5, 1, 1, ~0.5, ~0.5, fill, 8, err_box) != 0
      free(sp)
      __media_raise2(wvalue_bits("VideoEncoder: source: "), raw_load_i64(err_box, 0))
    raw_store_u64(e, 192, calloc(1, w * 4 * h) ## u64)
    raw_store_u64(e, 176, sp ## u64)
    raw_store_u32(e, 184, be ## u32)
    return 2
  w_raise(w_str_concat(wvalue_bits("VideoEncoder#set: unknown key '"), w_str_concat(w_string(kb), wvalue_bits("'"))))
  0

fn w_media_encoder_segment(ev) (i64) i64
  Tungsten.export!("w_media_encoder_segment")
  __media_req_macos(wvalue_bits("w_media_encoder_segment"))
  e = __media_handle_get(ev, 1, wvalue_bits("VideoEncoder#segment"))
  s = __media_enc_cut(e)
  if s == 0
    w_raise(wvalue_bits("VideoEncoder#segment: no frames were encoded since the last segment"))
  __wv_int(__media_handle_new(s, 2))

fn w_media_encoder_info(ev, keyv) (i64, i64) i64
  Tungsten.export!("w_media_encoder_info")
  __media_req_macos(wvalue_bits("w_media_encoder_info"))
  e = __media_handle_get(ev, 1, wvalue_bits("VideoEncoder#info"))
  kb = stack_alloc(32)
  __qm_str_copy(keyv, kb, 32)
  cidx = raw_load_i64(e, 8)
  if strcmp(kb, __qm_cstr(wvalue_bits("frames"))) == 0
    return __wv_int(raw_load_i64(e, 72))
  if strcmp(kb, __qm_cstr(wvalue_bits("segments"))) == 0
    return __wv_int(raw_load_i64(e, 80))
  if strcmp(kb, __qm_cstr(wvalue_bits("codec"))) == 0
    return __media_codec_name_wv(cidx)
  if strcmp(kb, __qm_cstr(wvalue_bits("pending"))) == 0
    cur = raw_load_i64(e, 64)
    return __wv_int(cur != 0 ? (raw_load_i32(cur, 80) ## i64) : 0)
  if strcmp(kb, __qm_cstr(wvalue_bits("convert_s"))) == 0
    return __wv_float((raw_load_i64(e, 120) ## f64) / ~1.0e9)
  if strcmp(kb, __qm_cstr(wvalue_bits("submit_s"))) == 0
    return __wv_float((raw_load_i64(e, 128) ## f64) / ~1.0e9)
  if strcmp(kb, __qm_cstr(wvalue_bits("wait_s"))) == 0
    return __wv_float((raw_load_i64(e, 136) ## f64) / ~1.0e9)
  if strcmp(kb, __qm_cstr(wvalue_bits("scale_s"))) == 0
    return __wv_float((raw_load_i64(e, 200) ## f64) / ~1.0e9)
  if strcmp(kb, __qm_cstr(wvalue_bits("scale_backend"))) == 0
    return raw_load_i64(e, 176) != 0 ? __media_backend_name_wv(raw_load_i32(e, 188) ## i64) : 0
  if strcmp(kb, __qm_cstr(wvalue_bits("pixel_format"))) == 0
    return __qm_fourcc_wv(__media_codec_pix(cidx))
  if strcmp(kb, __qm_cstr(wvalue_bits("bits"))) == 0
    return __wv_int(__media_codec_bits(cidx))
  w_raise(w_str_concat(wvalue_bits("VideoEncoder#info: unknown key '"), w_str_concat(w_string(kb), wvalue_bits("'"))))
  0

fn w_media_encoder_close(ev) (i64) i64
  Tungsten.export!("w_media_encoder_close")
  __media_req_macos(wvalue_bits("w_media_encoder_close"))
  e = __media_handle_peek(ev, 1)
  if e == 0
    return 0
  cur = raw_load_i64(e, 64)
  dropped = cur != 0 ? (raw_load_i32(cur, 80) ## i64) : 0
  __media_handle_drop(ev, 1)
  __media_enc_free(e)
  __wv_int(dropped)

fn __media_seg_save_hashed(s, cpath, hex65_or_0, err_out) (i64, i64, i64, i64) i64
  fd_fmt = raw_load_i64(s, 24)
  if fd_fmt == 0
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("segment has no frames")) ## u64)
    return -1
  cm = __qm_cm()
  cf = __qm_cf()
  ext = ffi_call_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetExtensions")), fd_fmt)
  fmt_data = ext != 0 ? ffi_call_5(__qm_sym(cf, wvalue_bits("CFPropertyListCreateData")), 0, ext, 200, 0, 0) : 0 # kCFPropertyListBinaryFormat_v1_0 = 200
  flen = fmt_data != 0 ? ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetLength")), fmt_data) : 0
  fptr = fmt_data != 0 ? ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetBytePtr")), fmt_data) : 0
  hdr = stack_alloc(64)
  raw_memset(hdr, 0, 64)
  raw_memcpy(hdr, __qm_cstr(wvalue_bits("TWMS")), 4)
  __qm_put_le32(hdr, 4, 1)
  __qm_put_le32(hdr, 8, 64)
  __qm_put_le32(hdr, 12, raw_load_u32(s, 0) ## i64)
  __qm_put_le32(hdr, 16, raw_load_i32(s, 4) ## i64)
  __qm_put_le32(hdr, 20, raw_load_i32(s, 8) ## i64)
  __qm_put_le32(hdr, 24, raw_load_i32(s, 12) ## i64)
  __qm_put_le32(hdr, 28, raw_load_i32(s, 16) ## i64)
  n = raw_load_i32(s, 32) ## i64
  dlen = raw_load_i64(s, 56)
  __qm_put_le32(hdr, 32, n)
  __qm_put_le32(hdr, 36, flen)
  __qm_put_le64(hdr, 40, dlen)
  __qm_put_le32(hdr, 48, raw_load_i32(s, 72) ## i64)
  __qm_put_le32(hdr, 52, raw_load_u32(s, 76) ## i64)
  rec = calloc(n > 0 ? n : 1, 24)
  s_arr = raw_load_i64(s, 40)
  i = 0
  while i < n
    rp = rec + i * 24
    xp = s_arr + i * 24
    __qm_put_le64(rp, 0, raw_load_i64(xp, 0))
    __qm_put_le32(rp, 8, raw_load_u32(xp, 8) ## i64)
    __qm_put_le32(rp, 12, raw_load_i32(xp, 12) ## i64)
    __qm_put_le32(rp, 16, raw_load_i32(xp, 16) ## i64)
    raw_store_u8(rp, 20, raw_load_u8(xp, 20))
    i += 1
  sha = stack_alloc(112)
  if hex65_or_0 != 0
    __qm_sha256_init(sha)
    __qm_sha256_update(sha, hdr, 64)
    if flen > 0
      __qm_sha256_update(sha, fptr, flen)
    if n > 0
      __qm_sha256_update(sha, rec, n * 24)
    if dlen > 0
      __qm_sha256_update(sha, raw_load_i64(s, 48), dlen)
  tmp = stack_alloc(4200)
  plen = strlen(cpath)
  raw_memcpy(tmp, cpath, plen)
  raw_memcpy(tmp + plen, __qm_cstr(wvalue_bits(".tmp")), 4)
  __qm_i64_cstr(getpid(), tmp + plen + 4)
  f = fopen(tmp, __qm_cstr(wvalue_bits("wb")))
  if f == 0
    __qm_cfrelease(fmt_data)
    free(rec)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("cannot write segment temp file")) ## u64)
    return -1
  ok = fwrite(hdr, 1, 64, f) == 64 ? 1 : 0
  if ok != 0 && flen > 0
    ok = fwrite(fptr, 1, flen, f) == flen ? 1 : 0
  if ok != 0 && n > 0
    ok = fwrite(rec, 24, n, f) == n ? 1 : 0
  if ok != 0 && dlen > 0
    ok = fwrite(raw_load_i64(s, 48), 1, dlen, f) == dlen ? 1 : 0
  if ok != 0
    ok = (fflush(f) == 0 && __qm_fsync(__qm_fileno(f)) == 0) ? 1 : 0
  if fclose(f) != 0
    ok = 0
  __qm_cfrelease(fmt_data)
  free(rec)
  if ok == 0 || rename(tmp, cpath) != 0
    unlink(tmp)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("writing segment file failed")) ## u64)
    return -1
  if hex65_or_0 != 0
    __qm_sha256_final_hex(sha, hex65_or_0)
  0

fn __media_seg_load(cpath, err_out) (i64, i64) i64
  f = fopen(cpath, __qm_cstr(wvalue_bits("rb")))
  if f == 0
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("cannot open segment file")) ## u64)
    return 0
  hdr = stack_alloc(64)
  if fread(hdr, 1, 64, f) != 64 || memcmp(hdr, __qm_cstr(wvalue_bits("TWMS")), 4) != 0 || __qm_get_le32(hdr, 4) != 1
    fclose(f)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("not a Tungsten media segment (version 1)")) ## u64)
    return 0
  hsz = (__qm_get_le32(hdr, 8) ## u64) & 0xFFFF_FFFF
  n = (__qm_get_le32(hdr, 32) ## u64) & 0xFFFF_FFFF
  flen = (__qm_get_le32(hdr, 36) ## u64) & 0xFFFF_FFFF
  dlen = __qm_get_le64(hdr, 40)
  fsz = __qm_file_size_fd(__qm_fileno(f))
  req = (hsz ## i64) + (flen ## i64) + (n ## i64) * 24 + dlen
  w = __qm_sext32(__qm_get_le32(hdr, 16))
  h = __qm_sext32(__qm_get_le32(hdr, 20))
  num = __qm_sext32(__qm_get_le32(hdr, 24))
  den = __qm_sext32(__qm_get_le32(hdr, 28))
  flags = (__qm_get_le32(hdr, 52) ## u64) & 0xFFFF_FFFF
  # flags: bit 0 is the only defined bit (the encoder segment's flag, set by w_media_encoder_segment);
  # any other bit is unknown. Spelled as a mask: `~1` is the integer 1 in Tungsten, not C's complement,
  # and as `(flags & (~1)) != 0` it rejected every segment with bit 0 set (studio's 1080p HEVC segments).
  if (hsz ## i64) < 64 || (n ## i64) <= 0 || (n ## i64) > 16_777_216 || (flen ## i64) > 16_777_216 || dlen <= 0 || req != fsz || w <= 0 || h <= 0 || w > 16384 || h > 16384 || num <= 0 || den <= 0 || num > 1_000_000 || den > 1_000_000 || (flags & 0xFFFF_FFFE) != 0 || fseeko(f, hsz ## i64, 0) != 0
    fclose(f)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("segment has invalid lengths, dimensions or clock")) ## u64)
    return 0
  ni = n ## i64
  fi = flen ## i64
  s = __media_seg_new()
  raw_store_u32(s, 0, __qm_get_le32(hdr, 12) ## u32)
  raw_store_u32(s, 4, w ## u32)
  raw_store_u32(s, 8, h ## u32)
  raw_store_u32(s, 12, num ## u32)
  raw_store_u32(s, 16, den ## u32)
  raw_store_u32(s, 72, __qm_get_le32(hdr, 48) ## u32)
  raw_store_u32(s, 76, flags ## u32)
  fmt_b = malloc(fi > 0 ? fi : 1)
  rec_b = malloc(ni * 24)
  dat_b = malloc(dlen)
  s_arr = malloc(ni * 24)
  raw_store_u64(s, 48, dat_b ## u64)
  raw_store_u64(s, 64, dlen ## u64)
  raw_store_u64(s, 40, s_arr ## u64)
  raw_store_u32(s, 36, ni ## u32)
  __qm_atomic_add_i64(__qm_state() + 296, dlen)
  ok = 1
  if fi > 0 && fread(fmt_b, 1, fi, f) != fi
    ok = 0
  if ok != 0 && fread(rec_b, 24, ni, f) != ni
    ok = 0
  if ok != 0 && fread(dat_b, 1, dlen, f) != dlen
    ok = 0
  fclose(f)
  if ok != 0
    i = 0
    while i < ni && ok != 0
      rp = rec_b + i * 24
      xp = s_arr + i * 24
      off = __qm_get_le64(rp, 0)
      sz = (__qm_get_le32(rp, 8) ## u64) & 0xFFFF_FFFF
      szi = sz ## i64
      sync = raw_load_u8(rp, 20) ## i64
      raw_store_u64(xp, 0, off ## u64)
      raw_store_u32(xp, 8, szi ## u32)
      raw_store_u32(xp, 12, __qm_get_le32(rp, 12) ## u32)
      raw_store_u32(xp, 16, __qm_get_le32(rp, 16) ## u32)
      raw_store_u8(xp, 20, sync ## u8)
      if szi <= 0 || off < 0 || off > dlen || szi > dlen - off || sync > 1
        ok = 0
      i += 1
    raw_store_u32(s, 32, ni ## u32)
    raw_store_u64(s, 56, dlen ## u64)
    raw_store_u32(s, 80, ni ## u32)
    raw_store_u32(s, 84, ni ## u32)
    raw_store_u32(s, 88, 1)
  if ok != 0
    cf = __qm_cf()
    cm = __qm_cm()
    ext = 0
    if fi > 0
      cfd = ffi_call_3(__qm_sym(cf, wvalue_bits("CFDataCreate")), 0, fmt_b, fi)
      ext = ffi_call_5(__qm_sym(cf, wvalue_bits("CFPropertyListCreateWithData")), 0, cfd, 0, 0, 0)
      __qm_cfrelease(cfd)
      if ext == 0 || ffi_call_1(__qm_sym(cf, wvalue_bits("CFGetTypeID")), ext) != ffi_call_0(__qm_sym(cf, wvalue_bits("CFDictionaryGetTypeID")))
        __qm_cfrelease(ext)
        ext = 0
        ok = 0
    if ok != 0
      fd_box = stack_alloc(8)
      raw_store_u64(fd_box, 0, 0)
      rc = ffi_call_i32_6(__qm_sym(cm, wvalue_bits("CMVideoFormatDescriptionCreate")), 0, raw_load_u32(s, 0) ## i64, w, h, ext, fd_box)
      fd_out = raw_load_i64(fd_box, 0)
      if rc != 0 || fd_out == 0
        ok = 0
      else
        raw_store_u64(s, 24, fd_out ## u64)
    __qm_cfrelease(ext)
  free(fmt_b)
  free(rec_b)
  if ok == 0
    __media_seg_destroy(s)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("segment file is truncated or corrupt")) ## u64)
    return 0
  if raw_load_i32(s, 72) < 0
    __media_seg_calc_reorder(s)
  s

fn w_media_segment_info(sv, keyv) (i64, i64) i64
  Tungsten.export!("w_media_segment_info")
  __media_req_macos(wvalue_bits("w_media_segment_info"))
  s = __media_segment_ready(sv, wvalue_bits("VideoSegment#info"))
  kb = stack_alloc(32)
  __qm_str_copy(keyv, kb, 32)
  if strcmp(kb, __qm_cstr(wvalue_bits("frames"))) == 0
    return __wv_int(raw_load_i32(s, 32) ## i64)
  if strcmp(kb, __qm_cstr(wvalue_bits("bytes"))) == 0
    return __wv_int(raw_load_i64(s, 56))
  if strcmp(kb, __qm_cstr(wvalue_bits("width"))) == 0
    return __wv_int(raw_load_i32(s, 4) ## i64)
  if strcmp(kb, __qm_cstr(wvalue_bits("height"))) == 0
    return __wv_int(raw_load_i32(s, 8) ## i64)
  if strcmp(kb, __qm_cstr(wvalue_bits("reorder"))) == 0
    return __wv_int(raw_load_i32(s, 72) ## i64)
  if strcmp(kb, __qm_cstr(wvalue_bits("flags"))) == 0
    return __wv_int((raw_load_u32(s, 76) ## u64) ## i64)
  if strcmp(kb, __qm_cstr(wvalue_bits("codec"))) == 0
    return __qm_fourcc_wv(raw_load_u32(s, 0) ## i64)
  if strcmp(kb, __qm_cstr(wvalue_bits("rate"))) == 0
    return __qm_pair_wv(__wv_int(raw_load_i32(s, 12) ## i64), __wv_int(raw_load_i32(s, 16) ## i64))
  n = raw_load_i32(s, 32) ## i64
  s_arr = raw_load_i64(s, 40)
  if strcmp(kb, __qm_cstr(wvalue_bits("keyframes"))) == 0
    cnt = 0
    i = 0
    while i < n
      cnt += raw_load_u8(s_arr, i * 24 + 20) ## i64
      i += 1
    return __wv_int(cnt)
  if strcmp(kb, __qm_cstr(wvalue_bits("sync"))) == 0 || strcmp(kb, __qm_cstr(wvalue_bits("sizes"))) == 0 || strcmp(kb, __qm_cstr(wvalue_bits("pts"))) == 0 || strcmp(kb, __qm_cstr(wvalue_bits("dts"))) == 0
    mode = strcmp(kb, __qm_cstr(wvalue_bits("sync"))) == 0 ? 0 : (strcmp(kb, __qm_cstr(wvalue_bits("sizes"))) == 0 ? 1 : (strcmp(kb, __qm_cstr(wvalue_bits("pts"))) == 0 ? 2 : 3))
    a = w_array_new_empty()
    i = 0
    while i < n
      xp = s_arr + i * 24
      val = mode == 0 ? (raw_load_u8(xp, 20) ## i64) : (mode == 1 ? ((raw_load_u32(xp, 8) ## u64) ## i64) : (mode == 2 ? (raw_load_i32(xp, 12) ## i64) : (raw_load_i32(xp, 16) ## i64)))
      a = w_array_push(a, __wv_int(val))
      i += 1
    return a
  cm = __qm_cm()
  cf = __qm_cf()
  if strcmp(kb, __qm_cstr(wvalue_bits("param_sets"))) == 0
    fd = raw_load_i64(s, 24)
    if fd == 0
      return 0
    ext = ffi_call_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetExtensions")), fd)
    atoms = __qm_cfdict_get(ext, __qm_const_ptr(cm, wvalue_bits("kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms")))
    if atoms == 0
      return 0
    avc_k = __qm_cfstr_wv(wvalue_bits("avcC"))
    d = __qm_cfdict_get(atoms, avc_k)
    __qm_cfrelease(avc_k)
    if d == 0
      hvc_k = __qm_cfstr_wv(wvalue_bits("hvcC"))
      d = __qm_cfdict_get(atoms, hvc_k)
      __qm_cfrelease(hvc_k)
    if d == 0
      return 0
    return w_bytes_from_data(ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetBytePtr")), d), ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetLength")), d))
  if strcmp(kb, __qm_cstr(wvalue_bits("format"))) == 0
    fd = raw_load_i64(s, 24)
    if fd == 0
      return 0
    ext = ffi_call_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetExtensions")), fd)
    d = ext != 0 ? ffi_call_5(__qm_sym(cf, wvalue_bits("CFPropertyListCreateData")), 0, ext, 200, 0, 0) : 0
    if d == 0
      return 0
    res = w_bytes_from_data(ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetBytePtr")), d), ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetLength")), d))
    __qm_cfrelease(d)
    return res
  w_raise(w_str_concat(wvalue_bits("VideoSegment#info: unknown key '"), w_str_concat(w_string(kb), wvalue_bits("'"))))
  0

fn w_media_segment_sample(sv, iv) (i64, i64) i64
  Tungsten.export!("w_media_segment_sample")
  __media_req_macos(wvalue_bits("w_media_segment_sample"))
  s = __media_segment_ready(sv, wvalue_bits("VideoSegment#sample"))
  i = __qm_int(iv, 0, wvalue_bits("index"))
  n = raw_load_i32(s, 32) ## i64
  if i < 0 || i >= n
    w_raise(wvalue_bits("VideoSegment#sample: index out of range"))
  xp = raw_load_i64(s, 40) + i * 24
  w_bytes_from_data(raw_load_i64(s, 48) + raw_load_i64(xp, 0), (raw_load_u32(xp, 8) ## u64) ## i64)

fn w_media_segment_save(sv, pathv) (i64, i64) i64
  Tungsten.export!("w_media_segment_save")
  __media_req_macos(wvalue_bits("w_media_segment_save"))
  s = __media_segment_ready(sv, wvalue_bits("VideoSegment#save"))
  pb = stack_alloc(4096)
  if __qm_str_copy(pathv, pb, 4096) <= 0
    w_raise(wvalue_bits("VideoSegment#save: path must be a string"))
  err_box = stack_alloc(8)
  if __media_seg_save_hashed(s, pb, 0, err_box) != 0
    __media_raise2(wvalue_bits("VideoSegment#save: "), raw_load_i64(err_box, 0))
  sz = __qm_file_size_path(pb)
  __wv_int(sz < 0 ? 0 : sz)

fn w_media_segment_load(pathv) (i64) i64
  Tungsten.export!("w_media_segment_load")
  __media_req_macos(wvalue_bits("w_media_segment_load"))
  pb = stack_alloc(4096)
  if __qm_str_copy(pathv, pb, 4096) <= 0
    w_raise(wvalue_bits("VideoSegment.load: path must be a string"))
  err_box = stack_alloc(8)
  s = __media_seg_load(pb, err_box)
  if s == 0
    __media_raise2(wvalue_bits("VideoSegment.load: "), raw_load_i64(err_box, 0))
  __wv_int(__media_handle_new(s, 2))

fn w_media_segment_release(sv) (i64) i64
  Tungsten.export!("w_media_segment_release")
  __media_req_macos(wvalue_bits("w_media_segment_release"))
  s = __media_handle_peek(sv, 2)
  if s == 0
    return 1
  if raw_load_i64(s, 104) != 0
    __media_seg_wait(s)
  __media_handle_drop(sv, 2)
  __media_seg_destroy(s)
  2

# ==============================================================================
# Section 3: ISO-BMFF / QuickTime Box Patcher & AVAssetWriter Mux
# ==============================================================================
# ABox (40B): [0] type(u32), [4] container(i32), [8] raw(ptr), [16] len(i64),
#             [24] kid(ptr), [32] nk(i32), [36] ck(i32)
# ATop (24B): [0] type(u32), [8] off(i64), [16] size(i64)
# ARegion (24B): [0] old_off(i64), [8] size(i64), [16] new_off(i64)
# AChapter (16B): [0] title(ptr), [8] frame(i64)

fn __abox_is_cont(t) (i64) i64
  (t == 0x6D6F6F76 || t == 0x7472616B || t == 0x6D646961 || t == 0x6D696E66 || t == 0x7374626C || t == 0x65647473 || t == 0x64696E66) ? 1 : 0

fn __abox_add(parent) (i64) i64
  nk = raw_load_i32(parent, 32) ## i64
  ck = raw_load_i32(parent, 36) ## i64
  if nk == ck
    nc = ck > 0 ? ck * 2 : 8
    nkid = realloc(raw_load_i64(parent, 24), nc * 40)
    raw_store_u64(parent, 24, nkid ## u64)
    raw_store_u32(parent, 36, nc ## u32)
  b = raw_load_i64(parent, 24) + nk * 40
  raw_memset(b, 0, 40)
  raw_store_u32(parent, 32, (nk + 1) ## u32)
  b

fn __abox_parse(p, n, parent) (i64, i64, i64) i64
  off = 0
  while off + 8 <= n
    sz = (__qm_get_be32(p, off) ## u64) & 0xFFFF_FFFF
    szi = sz ## i64
    t = (__qm_get_be32(p, off + 4) ## u64) & 0xFFFF_FFFF
    h = 8
    if szi == 1
      if off + 16 > n
        return 0
      szi = __qm_get_be64(p, off + 8)
      h = 16
    elsif szi == 0
      szi = n - off
    if szi < h || off + szi > n
      return 0
    b = __abox_add(parent)
    raw_store_u32(b, 0, t ## u32)
    if __abox_is_cont(t ## i64) != 0
      raw_store_u32(b, 4, 1)
      if __abox_parse(p + off + h, szi - h, b) == 0
        return 0
    else
      rb = malloc(szi)
      raw_memcpy(rb, p + off, szi)
      raw_store_u64(b, 8, rb ## u64)
      raw_store_u64(b, 16, szi ## u64)
    off += szi
  off == n ? 1 : 0

fn __abox_size(b) (i64) i64
  if raw_load_i32(b, 4) == 0
    return raw_load_i64(b, 16)
  s = 8
  nk = raw_load_i32(b, 32) ## i64
  kid = raw_load_i64(b, 24)
  i = 0
  while i < nk
    s += __abox_size(kid + i * 40)
    i += 1
  s

fn __abox_write(b, out, pos_box) (i64, i64, i64) i64
  pos = raw_load_i64(pos_box, 0)
  if raw_load_i32(b, 4) == 0
    len = raw_load_i64(b, 16)
    raw_memcpy(out + pos, raw_load_i64(b, 8), len)
    raw_store_u64(pos_box, 0, (pos + len) ## u64)
    return 0
  __qm_put_be32(out, pos, __abox_size(b))
  __qm_put_be32(out, pos + 4, raw_load_u32(b, 0) ## i64)
  raw_store_u64(pos_box, 0, (pos + 8) ## u64)
  nk = raw_load_i32(b, 32) ## i64
  kid = raw_load_i64(b, 24)
  i = 0
  while i < nk
    __abox_write(kid + i * 40, out, pos_box)
    i += 1
  0

fn __abox_free(b) (i64) i64
  nk = raw_load_i32(b, 32) ## i64
  kid = raw_load_i64(b, 24)
  i = 0
  while i < nk
    __abox_free(kid + i * 40)
    i += 1
  free(kid)
  free(raw_load_i64(b, 8))
  raw_memset(b, 0, 40)
  0

fn __abox_find(b, t) (i64, i64) i64
  nk = raw_load_i32(b, 32) ## i64
  kid = raw_load_i64(b, 24)
  tu = (t ## u64) & 0xFFFF_FFFF
  i = 0
  while i < nk
    k = kid + i * 40
    if (raw_load_u32(k, 0) ## u64) == tu
      return k
    i += 1
  0

fn __abox_push_leaf(parent, t, payload, n) (i64, i64, i64, i64) i64
  b = __abox_add(parent)
  raw_store_u32(b, 0, t ## u32)
  len = n + 8
  rb = malloc(len)
  __qm_put_be32(rb, 0, len)
  __qm_put_be32(rb, 4, t)
  if n > 0 && payload != 0
    raw_memcpy(rb + 8, payload, n)
  raw_store_u64(b, 8, rb ## u64)
  raw_store_u64(b, 16, len ## u64)
  b

fn __abox_push_cont(parent, t) (i64, i64) i64
  b = __abox_add(parent)
  raw_store_u32(b, 0, t ## u32)
  raw_store_u32(b, 4, 1)
  b

fn __abox_insert_cont_before(parent, t, before_t) (i64, i64, i64) i64
  __abox_add(parent)
  nk = raw_load_i32(parent, 32) ## i64
  kid = raw_load_i64(parent, 24)
  at = nk - 1
  bt = (before_t ## u64) & 0xFFFF_FFFF
  i = 0
  while i < nk - 1
    if (raw_load_u32(kid + i * 40, 0) ## u64) == bt
      at = i
      break
    i += 1
  if nk - 1 - at > 0
    memmove(kid + (at + 1) * 40, kid + at * 40, (nk - 1 - at) * 40)
  b = kid + at * 40
  raw_memset(b, 0, 40)
  raw_store_u32(b, 0, t ## u32)
  raw_store_u32(b, 4, 1)
  b

fn __abox_insert_leaf_before(parent, t, payload, n, before_t) (i64, i64, i64, i64, i64) i64
  b = __abox_insert_cont_before(parent, t, before_t)
  raw_store_u32(b, 4, 0)
  len = n + 8
  rb = malloc(len)
  __qm_put_be32(rb, 0, len)
  __qm_put_be32(rb, 4, t)
  if n > 0 && payload != 0
    raw_memcpy(rb + 8, payload, n)
  raw_store_u64(b, 8, rb ## u64)
  raw_store_u64(b, 16, len ## u64)
  b

fn __abox_read_moov(fd, tops, ntop_o, moov_i_o, root, err_out) (i64, i64, i64, i64, i64, i64) i64
  fsz = __qm_file_size_fd(fd)
  ntop = 0
  moov_i = -1
  off = 0
  h = stack_alloc(16)
  while off + 8 <= fsz && ntop < 64
    if __qm_pread(fd, h, 16, off) < 8
      break
    sz = ((__qm_get_be32(h, 0) ## u64) & 0xFFFF_FFFF) ## i64
    if sz == 1
      sz = __qm_get_be64(h, 8)
    elsif sz == 0
      sz = fsz - off
    if sz < 8 || off + sz > fsz
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("bad top-level MP4/MOV box")) ## u64)
      return -1
    tp = (__qm_get_be32(h, 4) ## u64) & 0xFFFF_FFFF
    te = tops + ntop * 24
    raw_store_u32(te, 0, tp ## u32)
    raw_store_u64(te, 8, off ## u64)
    raw_store_u64(te, 16, sz ## u64)
    if tp == 0x6D6F6F76
      moov_i = ntop
    ntop += 1
    off += sz
  if moov_i < 0 || ntop == 0 || (raw_load_u32(tops, 0) ## u64) != 0x66747970
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("no ftyp/moov box")) ## u64)
    return -1
  mlen = raw_load_i64(tops + moov_i * 24, 16)
  moff = raw_load_i64(tops + moov_i * 24, 8)
  mbuf = malloc(mlen)
  if mbuf == 0 || __qm_pread(fd, mbuf, mlen, moff) != mlen
    free(mbuf)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("short read on moov")) ## u64)
    return -1
  raw_memset(root, 0, 40)
  ok = (__abox_parse(mbuf, mlen, root) != 0 && raw_load_i32(root, 32) == 1) ? 1 : 0
  free(mbuf)
  if ok == 0
    __abox_free(root)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("cannot parse moov")) ## u64)
    return -1
  raw_store_u32(ntop_o, 0, ntop ## u32)
  raw_store_u32(moov_i_o, 0, moov_i ## u32)
  0

fn __abox_trak_id(t) (i64) i64
  tk = __abox_find(t, 0x746B6864) # 'tkhd'
  if tk == 0 || raw_load_i64(tk, 16) < 32
    return 0
  rb = raw_load_i64(tk, 8)
  ((__qm_get_be32(rb, raw_load_u8(rb, 8) == 1 ? 28 : 20) ## u64) & 0xFFFF_FFFF) ## i64

fn __abox_trak_handler(t) (i64) i64
  md = __abox_find(t, 0x6D646961) # 'mdia'
  hd = md != 0 ? __abox_find(md, 0x68646C72) : 0 # 'hdlr'
  if hd == 0 || raw_load_i64(hd, 16) < 20
    return 0
  ((__qm_get_be32(raw_load_i64(hd, 8), 16) ## u64) & 0xFFFF_FFFF) ## i64

fn __abox_map_off(o, reg, nr, ok_o) (i64, i64, i64, i64) i64
  i = 0
  while i < nr
    rp = reg + i * 24
    old_o = raw_load_i64(rp, 0)
    sz = raw_load_i64(rp, 8)
    if o >= old_o && o < old_o + sz
      return o - old_o + raw_load_i64(rp, 16)
    i += 1
  raw_store_u32(ok_o, 0, 0)
  o

fn __abox_widen(b, reg, nr) (i64, i64, i64) i64
  if raw_load_i32(b, 4) != 0
    sum = 0
    nk = raw_load_i32(b, 32) ## i64
    kid = raw_load_i64(b, 24)
    i = 0
    while i < nk
      sum += __abox_widen(kid + i * 40, reg, nr)
      i += 1
    return sum
  if (raw_load_u32(b, 0) ## u64) != 0x7374636F || raw_load_i64(b, 16) < 16 # 'stco'
    return 0
  rb = raw_load_i64(b, 8)
  cnt = ((__qm_get_be32(rb, 12) ## u64) & 0xFFFF_FFFF) ## i64
  if 16 + cnt * 4 > raw_load_i64(b, 16)
    return 0
  ok_b = stack_alloc(4)
  raw_store_u32(ok_b, 0, 1)
  big = 0
  i = 0
  while i < cnt
    vo = ((__qm_get_be32(rb, 16 + 4 * i) ## u64) & 0xFFFF_FFFF) ## i64
    if __abox_map_off(vo, reg, nr, ok_b) > 0xFFFF_FFFF
      big = 1
    i += 1
  if big == 0
    return 0
  nlen = 16 + cnt * 8
  nb = malloc(nlen)
  raw_memcpy(nb, rb, 16)
  __qm_put_be32(nb, 0, nlen)
  __qm_put_be32(nb, 4, 0x636F3634) # 'co64'
  i = 0
  while i < cnt
    __qm_put_be64(nb, 16 + 8 * i, ((__qm_get_be32(rb, 16 + 4 * i) ## u64) & 0xFFFF_FFFF) ## i64)
    i += 1
  free(rb)
  raw_store_u64(b, 8, nb ## u64)
  raw_store_u64(b, 16, nlen ## u64)
  raw_store_u32(b, 0, 0x636F3634)
  1

fn __abox_patch_offsets(b, reg, nr) (i64, i64, i64) i64
  if raw_load_i32(b, 4) != 0
    ok = 1
    nk = raw_load_i32(b, 32) ## i64
    kid = raw_load_i64(b, 24)
    i = 0
    while i < nk
      if __abox_patch_offsets(kid + i * 40, reg, nr) == 0
        ok = 0
      i += 1
    return ok
  tp = raw_load_u32(b, 0) ## u64
  rb = raw_load_i64(b, 8)
  blen = raw_load_i64(b, 16)
  ok_b = stack_alloc(4)
  raw_store_u32(ok_b, 0, 1)
  if tp == 0x7374636F && blen >= 16
    cnt = ((__qm_get_be32(rb, 12) ## u64) & 0xFFFF_FFFF) ## i64
    if 16 + cnt * 4 > blen
      return 0
    i = 0
    while i < cnt
      v = __abox_map_off(((__qm_get_be32(rb, 16 + 4 * i) ## u64) & 0xFFFF_FFFF) ## i64, reg, nr, ok_b)
      if v > 0xFFFF_FFFF
        raw_store_u32(ok_b, 0, 0)
      __qm_put_be32(rb, 16 + 4 * i, v)
      i += 1
  elsif tp == 0x636F3634 && blen >= 16
    cnt = ((__qm_get_be32(rb, 12) ## u64) & 0xFFFF_FFFF) ## i64
    if 16 + cnt * 8 > blen
      return 0
    i = 0
    while i < cnt
      v = __abox_map_off(__qm_get_be64(rb, 16 + 8 * i), reg, nr, ok_b)
      __qm_put_be64(rb, 16 + 8 * i, v)
      i += 1
  raw_load_u32(ok_b, 0) ## i64

fn __abox_build_tmcd(moov, mov, track_id, movie_dur, ts, media_dur, ticks, quanta, flags) (i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  p = stack_alloc(256)
  trak = __abox_insert_cont_before(moov, 0x7472616B, 0x75647461) # 'trak' before 'udta'
  raw_memset(p, 0, 96)
  raw_store_u8(p, 0, 1)
  raw_store_u8(p, 3, 2)
  __qm_put_be32(p, 20, track_id)
  __qm_put_be64(p, 28, movie_dur)
  __qm_put_be32(p, 52, 0x00010000)
  __qm_put_be32(p, 68, 0x00010000)
  __qm_put_be32(p, 84, 0x40000000)
  __abox_push_leaf(trak, 0x746B6864, p, 96)
  edts = __abox_push_cont(trak, 0x65647473)
  raw_memset(p, 0, 28)
  raw_store_u8(p, 0, 1)
  __qm_put_be32(p, 4, 1)
  __qm_put_be64(p, 8, movie_dur)
  __qm_put_be64(p, 16, 0)
  __qm_put_be32(p, 24, 0x00010000)
  __abox_push_leaf(edts, 0x656C7374, p, 28)
  mdia = __abox_push_cont(trak, 0x6D646961)
  raw_memset(p, 0, 36)
  raw_store_u8(p, 0, 1)
  __qm_put_be32(p, 20, ts)
  __qm_put_be64(p, 24, media_dur)
  __qm_put_be16(p, 32, 0x55C4)
  __abox_push_leaf(mdia, 0x6D646864, p, 36)
  raw_memset(p, 0, 64)
  hname = __qm_cstr(wvalue_bits("TimeCodeHandler"))
  hl = 0
  if mov != 0
    __qm_put_be32(p, 4, 0x6D686C72)
    __qm_put_be32(p, 8, 0x746D6364)
    raw_store_u8(p, 24, 15)
    raw_memcpy(p + 25, hname, 15)
    hl = 40
  else
    __qm_put_be32(p, 8, 0x746D6364)
    raw_memcpy(p + 24, hname, 16)
    hl = 40
  __abox_push_leaf(mdia, 0x68646C72, p, hl)
  minf = __abox_push_cont(mdia, 0x6D696E66)
  if mov != 0
    gmhd = __abox_push_cont(minf, 0x676D6864)
    raw_memset(p, 0, 16)
    __qm_put_be16(p, 4, 0x0040)
    __qm_put_be16(p, 6, 0x8000)
    __qm_put_be16(p, 8, 0x8000)
    __qm_put_be16(p, 10, 0x8000)
    __abox_push_leaf(gmhd, 0x676D696E, p, 16)
    raw_memset(p, 0, 36)
    __qm_put_be32(p, 0, 0x00010000)
    __qm_put_be32(p, 16, 0x00010000)
    __qm_put_be32(p, 32, 0x40000000)
    __abox_push_leaf(gmhd, 0x74657874, p, 36)
    raw_memset(p, 0, 64)
    __qm_put_be16(p, 8, 12)
    __qm_put_be16(p, 18, 0xFFFF)
    __qm_put_be16(p, 20, 0xFFFF)
    __qm_put_be16(p, 22, 0xFFFF)
    raw_store_u8(p, 24, 13)
    raw_memcpy(p + 25, __qm_cstr(wvalue_bits("Lucida Grande")), 13)
    tc = stack_alloc(64)
    __qm_put_be32(tc, 0, 46)
    __qm_put_be32(tc, 4, 0x74636D69)
    raw_memcpy(tc + 8, p, 38)
    __abox_push_leaf(gmhd, 0x746D6364, tc, 46)
    raw_memset(p, 0, 64)
    __qm_put_be32(p, 4, 0x64686C72)
    __qm_put_be32(p, 8, 0x75726C20)
    raw_store_u8(p, 24, 11)
    raw_memcpy(p + 25, __qm_cstr(wvalue_bits("DataHandler")), 11)
    __abox_push_leaf(minf, 0x68646C72, p, 36)
  else
    raw_memset(p, 0, 4)
    __abox_push_leaf(minf, 0x6E6D6864, p, 4)
  dinf = __abox_push_cont(minf, 0x64696E66)
  raw_memset(p, 0, 20)
  __qm_put_be32(p, 4, 1)
  __qm_put_be32(p, 8, 12)
  __qm_put_be32(p, 12, 0x75726C20)
  __qm_put_be32(p, 16, 1)
  __abox_push_leaf(dinf, 0x64726566, p, 20)
  stbl = __abox_push_cont(minf, 0x7374626C)
  raw_memset(p, 0, 64)
  __qm_put_be32(p, 4, 1)
  __qm_put_be32(p, 8, 34)
  __qm_put_be32(p, 12, 0x746D6364)
  __qm_put_be16(p, 22, 1)
  __qm_put_be32(p, 28, flags)
  __qm_put_be32(p, 32, ts)
  __qm_put_be32(p, 36, ticks)
  raw_store_u8(p, 40, quanta ## u8)
  __abox_push_leaf(stbl, 0x73747364, p, 42)
  raw_memset(p, 0, 16)
  __qm_put_be32(p, 4, 1)
  __qm_put_be32(p, 8, 1)
  __qm_put_be32(p, 12, media_dur)
  __abox_push_leaf(stbl, 0x73747473, p, 16)
  raw_memset(p, 0, 20)
  __qm_put_be32(p, 4, 1)
  __qm_put_be32(p, 8, 1)
  __qm_put_be32(p, 12, 1)
  __qm_put_be32(p, 16, 1)
  __abox_push_leaf(stbl, 0x73747363, p, 20)
  raw_memset(p, 0, 12)
  __qm_put_be32(p, 4, 4)
  __qm_put_be32(p, 8, 1)
  __abox_push_leaf(stbl, 0x7374737A, p, 12)
  raw_memset(p, 0, 16)
  __qm_put_be32(p, 4, 1)
  __abox_push_leaf(stbl, 0x636F3634, p, 16)
  trak

fn __abox_chap_sample(title_cstr, out) (i64, i64) i64
  n = strlen(title_cstr)
  if n > 1024
    n = 1024
  if out != 0
    __qm_put_be16(out, 0, n)
    raw_memcpy(out + 2, title_cstr, n)
    __qm_put_be32(out, 2 + n, 12)
    __qm_put_be32(out, 6 + n, 0x656E6364) # 'encd'
    __qm_put_be32(out, 10 + n, 0x00000100)
  14 + n

fn __abox_build_chap(moov, mov, track_id, movie_ts, ts, ticks, frames, chap, nchap) (i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  p = stack_alloc(256)
  f0 = raw_load_i64(chap, 8)
  lead = f0 * ticks
  media_dur = (frames - f0) * ticks
  movie_lead = (((lead ## i128) * (movie_ts ## i128)) / (ts ## i128)) ## i64
  movie_media = (((media_dur ## i128) * (movie_ts ## i128)) / (ts ## i128)) ## i64
  trak = __abox_insert_cont_before(moov, 0x7472616B, 0x75647461)
  raw_memset(p, 0, 96)
  raw_store_u8(p, 0, 1)
  raw_store_u8(p, 3, 2)
  __qm_put_be32(p, 20, track_id)
  __qm_put_be64(p, 28, movie_lead + movie_media)
  __qm_put_be32(p, 52, 0x00010000)
  __qm_put_be32(p, 68, 0x00010000)
  __qm_put_be32(p, 84, 0x40000000)
  __abox_push_leaf(trak, 0x746B6864, p, 96)
  edts = __abox_push_cont(trak, 0x65647473)
  raw_memset(p, 0, 48)
  raw_store_u8(p, 0, 1)
  at = 8
  if lead > 0
    __qm_put_be64(p, at, movie_lead)
    __qm_put_be64(p, at + 8, -1)
    __qm_put_be32(p, at + 16, 0x00010000)
    at += 20
  __qm_put_be64(p, at, movie_media)
  __qm_put_be64(p, at + 8, 0)
  __qm_put_be32(p, at + 16, 0x00010000)
  at += 20
  __qm_put_be32(p, 4, lead > 0 ? 2 : 1)
  __abox_push_leaf(edts, 0x656C7374, p, at)
  mdia = __abox_push_cont(trak, 0x6D646961)
  raw_memset(p, 0, 36)
  raw_store_u8(p, 0, 1)
  __qm_put_be32(p, 20, ts)
  __qm_put_be64(p, 24, media_dur)
  __qm_put_be16(p, 32, 0x55C4)
  __abox_push_leaf(mdia, 0x6D646864, p, 36)
  raw_memset(p, 0, 64)
  hname = __qm_cstr(wvalue_bits("ChapterHandler"))
  hl = 0
  if mov != 0
    __qm_put_be32(p, 4, 0x6D686C72)
    __qm_put_be32(p, 8, 0x74657874)
    raw_store_u8(p, 24, 14)
    raw_memcpy(p + 25, hname, 14)
    hl = 39
  else
    __qm_put_be32(p, 8, 0x74657874)
    raw_memcpy(p + 24, hname, 15)
    hl = 39
  __abox_push_leaf(mdia, 0x68646C72, p, hl)
  minf = __abox_push_cont(mdia, 0x6D696E66)
  gmhd = __abox_push_cont(minf, 0x676D6864)
  raw_memset(p, 0, 16)
  __qm_put_be16(p, 4, 0x0040)
  __qm_put_be16(p, 6, 0x8000)
  __qm_put_be16(p, 8, 0x8000)
  __qm_put_be16(p, 10, 0x8000)
  __abox_push_leaf(gmhd, 0x676D696E, p, 16)
  raw_memset(p, 0, 36)
  __qm_put_be32(p, 0, 0x00010000)
  __qm_put_be32(p, 16, 0x00010000)
  __qm_put_be32(p, 32, 0x40000000)
  __abox_push_leaf(gmhd, 0x74657874, p, 36)
  if mov != 0
    raw_memset(p, 0, 64)
    __qm_put_be32(p, 4, 0x64686C72)
    __qm_put_be32(p, 8, 0x75726C20)
    raw_store_u8(p, 24, 11)
    raw_memcpy(p + 25, __qm_cstr(wvalue_bits("DataHandler")), 11)
    __abox_push_leaf(minf, 0x68646C72, p, 36)
  dinf = __abox_push_cont(minf, 0x64696E66)
  raw_memset(p, 0, 20)
  __qm_put_be32(p, 4, 1)
  __qm_put_be32(p, 8, 12)
  __qm_put_be32(p, 12, 0x75726C20)
  __qm_put_be32(p, 16, 1)
  __abox_push_leaf(dinf, 0x64726566, p, 20)
  stbl = __abox_push_cont(minf, 0x7374626C)
  raw_memset(p, 0, 80)
  __qm_put_be32(p, 4, 1)
  __qm_put_be32(p, 8, 59)
  __qm_put_be32(p, 12, 0x74657874)
  __qm_put_be16(p, 22, 1)
  raw_store_u8(p, 31, 1)
  __abox_push_leaf(stbl, 0x73747364, p, 67)
  tl = 8 + 8 * nchap
  zl = 12 + 4 * nchap
  tt = calloc(1, tl)
  zz = calloc(1, zl)
  __qm_put_be32(tt, 4, nchap)
  __qm_put_be32(zz, 8, nchap)
  i = 0
  while i < nchap
    end_f = i + 1 < nchap ? raw_load_i64(chap + (i + 1) * 16, 8) : frames
    cur_f = raw_load_i64(chap + i * 16, 8)
    __qm_put_be32(tt, 8 + 8 * i, 1)
    __qm_put_be32(tt, 12 + 8 * i, (end_f - cur_f) * ticks)
    __qm_put_be32(zz, 12 + 4 * i, __abox_chap_sample(raw_load_i64(chap + i * 16, 0), 0))
    i += 1
  __abox_push_leaf(stbl, 0x73747473, tt, tl)
  raw_memset(p, 0, 20)
  __qm_put_be32(p, 4, 1)
  __qm_put_be32(p, 8, 1)
  __qm_put_be32(p, 12, nchap)
  __qm_put_be32(p, 16, 1)
  __abox_push_leaf(stbl, 0x73747363, p, 20)
  __abox_push_leaf(stbl, 0x7374737A, zz, zl)
  free(tt)
  free(zz)
  raw_memset(p, 0, 16)
  __qm_put_be32(p, 4, 1)
  __abox_push_leaf(stbl, 0x636F3634, p, 16)
  trak

fn __abox_add_tref(trak, refs, n) (i64, i64, i64) i64
  old = __abox_find(trak, 0x74726566) # 'tref'
  if old != 0
    olen = raw_load_i64(old, 16)
    nlen = olen + n
    nb = malloc(nlen)
    raw_memcpy(nb, raw_load_i64(old, 8), olen)
    raw_memcpy(nb + olen, refs, n)
    __qm_put_be32(nb, 0, nlen)
    free(raw_load_i64(old, 8))
    raw_store_u64(old, 8, nb ## u64)
    raw_store_u64(old, 16, nlen ## u64)
    return 0
  __abox_insert_leaf_before(trak, 0x74726566, refs, n, 0x6D646961)
  0

fn __abox_add_udta(moov, box_bytes, n) (i64, i64, i64) i64
  u = __abox_find(moov, 0x75647461) # 'udta'
  if u == 0
    __abox_push_leaf(moov, 0x75647461, box_bytes, n)
    return 0
  ulen = raw_load_i64(u, 16)
  urb = raw_load_i64(u, 8)
  at = ulen
  if ulen >= 12 && __qm_get_be32(urb, ulen - 4) == 0
    o = 8
    while o + 8 <= ulen
      s = ((__qm_get_be32(urb, o) ## u64) & 0xFFFF_FFFF) ## i64
      if s < 8 || o + s > ulen
        break
      o += s
    if o == ulen - 4
      at = ulen - 4
  nlen = ulen + n
  nb = malloc(nlen)
  raw_memcpy(nb, urb, at)
  raw_memcpy(nb + at, box_bytes, n)
  if ulen - at > 0
    raw_memcpy(nb + at + n, urb + at, ulen - at)
  __qm_put_be32(nb, 0, nlen)
  free(urb)
  raw_store_u64(u, 8, nb ## u64)
  raw_store_u64(u, 16, nlen ## u64)
  0

fn __abox_build_chpl(chap, n_in, num, den, len_out) (i64, i64, i64, i64, i64) i64
  n = n_in > 255 ? 255 : n_in
  b = calloc(1, 17 + n * 264)
  __qm_put_be32(b, 4, 0x6368706C)
  __qm_put_be32(b, 8, 0x01000000)
  raw_store_u8(b, 16, n ## u8)
  at = 17
  i = 0
  while i < n
    fr = raw_load_i64(chap + i * 16, 8)
    t = (fr ## i128) * (den ## i128) * (10_000_000 ## i128)
    nm = num ## i128
    __qm_put_be64(b, at, ((t * 2 + nm) / (2 * nm)) ## i64)
    title = raw_load_i64(chap + i * 16, 0)
    k = strlen(title)
    if k > 255
      k = 255
      while k > 0 && ((raw_load_u8(title, k) ## i64) & 0xC0) == 0x80
        k -= 1
    raw_store_u8(b, at + 8, k ## u8)
    raw_memcpy(b + at + 9, title, k)
    at += 9 + k
    i += 1
  __qm_put_be32(b, 0, at)
  raw_store_u64(len_out, 0, at ## u64)
  b

fn __abox_flatten_edits(trak, movie_ts, strict, err_out) (i64, i64, i64, i64) i64
  video = __abox_trak_handler(trak) == 0x76696465 ? 1 : 0
  if strict == 0 && video == 0
    return 0
  edts = __abox_find(trak, 0x65647473)
  if edts == 0
    return 0
  elst = __abox_find(edts, 0x656C7374)
  if elst == 0 || raw_load_i64(elst, 16) < 28
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("edit_lists:false cannot preserve this track's edit")) ## u64)
    return -1
  erb = raw_load_i64(elst, 8)
  elen = raw_load_i64(elst, 16)
  if __qm_get_be32(erb, 12) != 1 || raw_load_u8(erb, 8) > 1 || elen < (raw_load_u8(erb, 8) == 1 ? 36 : 28)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("edit_lists:false cannot preserve multi-entry edit list")) ## u64)
    return -1
  v1 = raw_load_u8(erb, 8) == 1 ? 1 : 0
  dur = v1 != 0 ? __qm_get_be64(erb, 16) : (((__qm_get_be32(erb, 16) ## u64) & 0xFFFF_FFFF) ## i64)
  off = v1 != 0 ? __qm_get_be64(erb, 24) : __qm_sext32(__qm_get_be32(erb, 20))
  rate_at = v1 != 0 ? 32 : 24
  if off < 0 || ((__qm_get_be32(erb, rate_at) ## u64) & 0xFFFF_FFFF) != 0x00010000
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("edit_lists:false cannot preserve empty/scaled edit")) ## u64)
    return -1
  mdia = __abox_find(trak, 0x6D646961)
  mdhd = mdia != 0 ? __abox_find(mdia, 0x6D646864) : 0
  if mdhd == 0 || raw_load_i64(mdhd, 16) < 32
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("missing mdhd")) ## u64)
    return -1
  mrb = raw_load_i64(mdhd, 8)
  mv1 = raw_load_u8(mrb, 8) == 1 ? 1 : 0
  if mv1 != 0 && raw_load_i64(mdhd, 16) < 44
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("missing mdhd")) ## u64)
    return -1
  media_ts = ((__qm_get_be32(mrb, mv1 != 0 ? 28 : 20) ## u64) & 0xFFFF_FFFF) ## i64
  media_dur = mv1 != 0 ? __qm_get_be64(mrb, 32) : (((__qm_get_be32(mrb, 24) ## u64) & 0xFFFF_FFFF) ## i64)
  if video == 0 && (off != 0 || (dur ## i128) * (media_ts ## i128) != (media_dur ## i128) * (movie_ts ## i128))
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("edit_lists:false cannot preserve audio priming/trimming; use PCM in MOV")) ## u64)
    return -1
  if video != 0 && off != 0
    minf = __abox_find(mdia, 0x6D696E66)
    stbl = minf != 0 ? __abox_find(minf, 0x7374626C) : 0
    ctts = stbl != 0 ? __abox_find(stbl, 0x63747473) : 0
    if ctts == 0 || raw_load_i64(ctts, 16) < 16
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("missing ctts for reordered video")) ## u64)
      return -1
    crb = raw_load_i64(ctts, 8)
    cnt = ((__qm_get_be32(crb, 12) ## u64) & 0xFFFF_FFFF) ## i64
    cv1 = raw_load_u8(crb, 8) != 0 ? 1 : 0
    # The C runtime's checks before rewriting: a known ctts version, a count that fits the box, and every shifted
    # offset still a signed 32-bit value (nothing is changed unless all of them are).
    bad = raw_load_u8(crb, 8) > 1 || cnt > (raw_load_i64(ctts, 16) - 16) / 8 ? 1 : 0
    i = 0
    while bad == 0 && i < cnt
      rv = __qm_get_be32(crb, 20 + 8 * i)
      val = (cv1 != 0 ? __qm_sext32(rv) : (((rv ## u64) & 0xFFFF_FFFF) ## i64)) - off
      bad = 1 if val < -2147483648 || val > 2147483647
      i += 1
    if bad != 0
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("cannot move this video edit into ctts offsets")) ## u64)
      return -1
    i = 0
    while i < cnt
      rv = __qm_get_be32(crb, 20 + 8 * i)
      val = (cv1 != 0 ? __qm_sext32(rv) : (((rv ## u64) & 0xFFFF_FFFF) ## i64)) - off
      __qm_put_be32(crb, 20 + 8 * i, val)
      i += 1
    raw_store_u8(crb, 8, 1)
  nk = raw_load_i32(trak, 32) ## i64
  kid = raw_load_i64(trak, 24)
  at = (edts - kid) / 40
  __abox_free(edts)
  if nk - at - 1 > 0
    memmove(kid + at * 40, kid + (at + 1) * 40, (nk - at - 1) * 40)
  raw_store_u32(trak, 32, (nk - 1) ## u32)
  0

# APatch (80B): [0] mov(i32), [4] ts(u32), [8] ticks(u32), [12] num(i32), [16] den(i32),
#   [24] frames(i64), [32] has_tc(i32), [36] tc_drop(i32), [40] tc_frame(i64), [48] tc_quanta(u32),
#   [52] nchap(i32), [56] chap(ptr), [64] chpl(i32), [68] faststart(i32), [72] flatten_edits(i32)
fn __abox_patch_moov(src_cstr, dst_cstr, o, err_out) (i64, i64, i64, i64) i64
  fd = __qm_open(src_cstr, 0, 0)
  if fd < 0
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("cannot reopen temporary movie")) ## u64)
    return -1
  tops = stack_alloc(1536)
  ntop_b = stack_alloc(4)
  moov_i_b = stack_alloc(4)
  root = stack_alloc(40)
  if __abox_read_moov(fd, tops, ntop_b, moov_i_b, root, err_out) != 0
    close(fd)
    return -1
  ntop = raw_load_i32(ntop_b, 0) ## i64
  moov_i = raw_load_i32(moov_i_b, 0) ## i64
  moov = raw_load_i64(root, 24)
  mvhd = __abox_find(moov, 0x6D766864)
  if mvhd == 0 || raw_load_i64(mvhd, 16) < 108
    __abox_free(root)
    close(fd)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("missing mvhd")) ## u64)
    return -1
  mvrb = raw_load_i64(mvhd, 8)
  mvlen = raw_load_i64(mvhd, 16)
  v1 = raw_load_u8(mvrb, 8) == 1 ? 1 : 0
  movie_ts = ((__qm_get_be32(mvrb, v1 != 0 ? 28 : 20) ## u64) & 0xFFFF_FFFF) ## i64
  next_id = ((__qm_get_be32(mvrb, mvlen - 4) ## u64) & 0xFFFF_FFFF) ## i64
  video_i = -1
  max_id = 0
  nk = raw_load_i32(moov, 32) ## i64
  kid = raw_load_i64(moov, 24)
  i = 0
  while i < nk
    t = kid + i * 40
    if (raw_load_u32(t, 0) ## u64) == 0x7472616B
      tid = __abox_trak_id(t)
      if tid > max_id
        max_id = tid
      if video_i < 0 && __abox_trak_handler(t) == 0x76696465
        video_i = i
    i += 1
  if video_i < 0
    __abox_free(root)
    close(fd)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("movie has no video track")) ## u64)
    return -1
  id_cur = next_id > max_id ? next_id : (max_id + 1)
  tc_id = 0
  chap_id = 0
  mov = raw_load_i32(o, 0) ## i64
  ts = (raw_load_u32(o, 4) ## u64) ## i64
  ticks = (raw_load_u32(o, 8) ## u64) ## i64
  frames = raw_load_i64(o, 24)
  has_tc = raw_load_i32(o, 32) ## i64
  nchap = raw_load_i32(o, 52) ## i64
  chap = raw_load_i64(o, 56)
  media_dur = frames * ticks
  movie_dur = (((media_dur ## i128) * (movie_ts ## i128)) / (ts ## i128)) ## i64
  vrefs = stack_alloc(24)
  nvref = 0
  if has_tc != 0
    tc_id = id_cur
    id_cur += 1
    fl = (raw_load_i32(o, 36) != 0 ? 1 : 0) | 2
    __abox_build_tmcd(moov, mov, tc_id, movie_dur, ts, media_dur, ticks, (raw_load_u32(o, 48) ## u64) ## i64, fl)
    __qm_put_be32(vrefs, nvref, 12)
    __qm_put_be32(vrefs, nvref + 4, 0x746D6364)
    __qm_put_be32(vrefs, nvref + 8, tc_id)
    nvref += 12
  if nchap > 0
    chap_id = id_cur
    id_cur += 1
    __abox_build_chap(moov, mov, chap_id, movie_ts, ts, ticks, frames, chap, nchap)
    __qm_put_be32(vrefs, nvref, 12)
    __qm_put_be32(vrefs, nvref + 4, 0x63686170)
    __qm_put_be32(vrefs, nvref + 8, chap_id)
    nvref += 12
  __qm_put_be32(mvrb, mvlen - 4, id_cur)
  added = (has_tc != 0 ? 1 : 0) + (nchap > 0 ? 1 : 0)
  nk = raw_load_i32(moov, 32) ## i64
  kid = raw_load_i64(moov, 24)
  first_new = -1
  i = 0
  while i < nk
    t = kid + i * 40
    tid = (raw_load_u32(t, 0) ## u64) == 0x7472616B ? __abox_trak_id(t) : 0
    if tid != 0 && (tid == tc_id || tid == chap_id)
      first_new = i
      break
    i += 1
  i = 0
  while i < nk
    t = kid + i * 40
    if (raw_load_u32(t, 0) ## u64) == 0x7472616B && !(first_new >= 0 && i >= first_new && i < first_new + added)
      if i == video_i && nvref > 0
        __abox_add_tref(t, vrefs, nvref)
      elsif chap_id != 0 && __abox_trak_handler(t) == 0x736F756E
        sr = stack_alloc(12)
        __qm_put_be32(sr, 0, 12)
        __qm_put_be32(sr, 4, 0x63686170)
        __qm_put_be32(sr, 8, chap_id)
        __abox_add_tref(t, sr, 12)
    i += 1
  if nchap > 0 && raw_load_i32(o, 64) != 0
    cl_b = stack_alloc(8)
    cb = __abox_build_chpl(chap, nchap, raw_load_i32(o, 12) ## i64, raw_load_i32(o, 16) ## i64, cl_b)
    __abox_add_udta(moov, cb, raw_load_i64(cl_b, 0))
    free(cb)
  fled = raw_load_i32(o, 72) ## i64
  if fled != 0
    i = 0
    # The bound in parentheses: `while i < raw_load_i32(moov, 32) ## i64` casts the whole comparison, so it was
    # always true and the loop read past moov's boxes (SIGBUS in Mux#close with edit_lists, 2026-12-06).
    while i < (raw_load_i32(moov, 32) ## i64)
      t = raw_load_i64(moov, 24) + i * 40
      if (raw_load_u32(t, 0) ## u64) == 0x7472616B
        if __abox_flatten_edits(t, movie_ts, fled == 2 ? 1 : 0, err_out) != 0
          __abox_free(root)
          close(fd)
          return -1
      i += 1

  chap_bytes = 0
  i = 0
  while i < nchap
    chap_bytes += __abox_chap_sample(raw_load_i64(chap + i * 16, 0), 0)
    i += 1
  tail_len = 8 + (has_tc != 0 ? 4 : 0) + chap_bytes
  tail = malloc(tail_len)
  __qm_put_be32(tail, 0, tail_len)
  __qm_put_be32(tail, 4, 0x6D646174) # 'mdat'
  tp = 8
  if has_tc != 0
    __qm_put_be32(tail, tp, raw_load_i64(o, 40))
    tp += 4
  i = 0
  while i < nchap
    tp += __abox_chap_sample(raw_load_i64(chap + i * 16, 0), tail + tp)
    i += 1

  faststart = raw_load_i32(o, 68) ## i64
  reg = stack_alloc(1536)
  nr = 0
  new_moov = 0
  tail_off = 0
  nk = raw_load_i32(moov, 32) ## i64
  kid = raw_load_i64(moov, 24)
  first_new = -1
  i = 0
  while i < nk
    t = kid + i * 40
    tid = (raw_load_u32(t, 0) ## u64) == 0x7472616B ? __abox_trak_id(t) : 0
    if tid != 0 && (tid == tc_id || tid == chap_id)
      first_new = i
      break
    i += 1

  pass = 0
  while pass < 8
    new_moov = __abox_size(moov)
    pos = raw_load_i64(tops, 16) + (faststart != 0 ? new_moov : 0)
    nr = 0
    i = 1
    while i < ntop
      if i != moov_i
        te = tops + i * 24
        rp = reg + nr * 24
        raw_store_u64(rp, 0, raw_load_u64(te, 8))
        raw_store_u64(rp, 8, raw_load_u64(te, 16))
        raw_store_u64(rp, 16, pos ## u64)
        pos += raw_load_i64(te, 16)
        nr += 1
      i += 1
    if faststart == 0
      pos += new_moov
    tail_off = pos
    widened = 0
    i = 0
    while i < nk
      t = kid + i * 40
      if (raw_load_u32(t, 0) ## u64) == 0x7472616B && !(first_new >= 0 && i >= first_new && i < first_new + added)
        widened += __abox_widen(t, reg, nr)
      i += 1
    if widened == 0
      break
    pass += 1

  ok = 1
  i = 0
  while i < nk
    t = kid + i * 40
    if (raw_load_u32(t, 0) ## u64) == 0x7472616B && !(first_new >= 0 && i >= first_new && i < first_new + added)
      if __abox_patch_offsets(t, reg, nr) == 0
        ok = 0
    i += 1
  if ok == 0 || __abox_size(moov) != new_moov
    free(tail)
    __abox_free(root)
    close(fd)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("chunk offset points outside media data")) ## u64)
    return -1

  i = first_new
  while added > 0 && i >= 0 && i < first_new + added
    t = kid + i * 40
    md = __abox_find(t, 0x6D646961)
    mi = __abox_find(md, 0x6D696E66)
    sb = __abox_find(mi, 0x7374626C)
    co = __abox_find(sb, 0x636F3634)
    at_off = tail_off + 8
    if __abox_trak_id(t) == chap_id && has_tc != 0
      at_off += 4
    __qm_put_be64(raw_load_i64(co, 8), 16, at_off)
    i += 1

  mo = malloc(new_moov)
  mp_box = stack_alloc(8)
  raw_store_u64(mp_box, 0, 0)
  __abox_write(moov, mo, mp_box)
  __abox_free(root)

  out_fd = __qm_open(dst_cstr, 0x0601, 0o644) # O_WRONLY|O_CREAT|O_TRUNC on Darwin = 0x0601
  if out_fd < 0
    free(tail)
    free(mo)
    close(fd)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("cannot create output movie")) ## u64)
    return -1
  bufsz = 4_194_304
  buf = malloc(bufsz)
  ftyp_sz = raw_load_i64(tops, 16)
  wok = (__qm_pread(fd, buf, ftyp_sz, 0) == ftyp_sz && write(out_fd, buf, ftyp_sz) == ftyp_sz) ? 1 : 0
  if wok != 0 && faststart != 0
    wok = write(out_fd, mo, new_moov) == new_moov ? 1 : 0
  i = 1
  while i < ntop && wok != 0
    if i != moov_i
      left = raw_load_i64(tops + i * 24, 16)
      at_p = raw_load_i64(tops + i * 24, 8)
      while left > 0 && wok != 0
        take = left > bufsz ? bufsz : left
        rr = __qm_pread(fd, buf, take, at_p)
        if rr <= 0 || write(out_fd, buf, rr) != rr
          wok = 0
          break
        left -= rr
        at_p += rr
    i += 1
  if wok != 0 && faststart == 0
    wok = write(out_fd, mo, new_moov) == new_moov ? 1 : 0
  if wok != 0
    wok = write(out_fd, tail, tail_len) == tail_len ? 1 : 0
  free(buf)
  free(mo)
  free(tail)
  close(fd)
  if close(out_fd) != 0
    wok = 0
  if wok == 0
    unlink(dst_cstr)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("writing patched movie failed")) ## u64)
    return -1
  0

fn __chapters_from_wv(v, n_out, what_wv) (i64, i64, i64) i64
  raw_store_u32(n_out, 0, 0)
  if v == 0
    return 0
  if !__wv_is_array?(v)
    w_raise(w_str_concat(what_wv, wvalue_bits(": chapters must be an array of \[title, frame]")))
  am = WArrayMetaView.at(__wv_arr_ptr(v))
  n = am$size ## i64
  if n > 65535
    w_raise(w_str_concat(what_wv, wvalue_bits(": too many chapters")))
  ch = calloc(n > 0 ? n : 1, 16)
  tb = stack_alloc(2048)
  i = 0
  while i < n
    e = __qm_arr_at(v, i)
    if !__wv_is_array?(e)
      j = 0
      while j < i
        free(raw_load_i64(ch + j * 16, 0))
        j += 1
      free(ch)
      w_raise(w_str_concat(what_wv, wvalue_bits(": chapter must be \[title, frame]")))
    __qm_str_copy(__qm_arr_at(e, 0), tb, 2048)
    f = __qm_int(__qm_arr_at(e, 1), -1, wvalue_bits("chapter frame"))
    if f < 0 || (i > 0 && f <= raw_load_i64(ch + (i - 1) * 16, 8))
      j = 0
      while j < i
        free(raw_load_i64(ch + j * 16, 0))
        j += 1
      free(ch)
      w_raise(w_str_concat(what_wv, wvalue_bits(": chapters need distinct, ascending frames >= 0")))
    raw_store_u64(ch + i * 16, 0, strdup(tb) ## u64)
    raw_store_u64(ch + i * 16, 8, f ## u64)
    i += 1
  raw_store_u32(n_out, 0, n ## u32)
  ch

fn __chapters_free(ch, n) (i64, i64) i64
  if ch == 0
    return 0
  i = 0
  while i < n
    free(raw_load_i64(ch + i * 16, 0))
    i += 1
  free(ch)
  0

fn w_media_chapterize(srcv, dstv, chv, ratev) (i64, i64, i64, i64) i64
  Tungsten.export!("w_media_chapterize")
  __media_req_macos(wvalue_bits("w_media_chapterize"))
  src = stack_alloc(4096)
  dst = stack_alloc(4096)
  if __qm_str_copy(srcv, src, 4096) <= 0 || __qm_str_copy(dstv, dst, 4096) <= 0
    w_raise(wvalue_bits("Mux.chapterize: source and destination must be paths"))
  if strcmp(src, dst) == 0
    w_raise(wvalue_bits("Mux.chapterize: write a new file"))
  num = __qm_int(__qm_arr_at(ratev, 0), 0, wvalue_bits("rate"))
  den = __qm_int(__qm_arr_at(ratev, 1), 0, wvalue_bits("rate"))
  if num <= 0 || den <= 0
    w_raise(wvalue_bits("Mux.chapterize: rate must be \[num, den]"))
  fd = __qm_open(src, 0, 0)
  if fd < 0
    w_raise(wvalue_bits("Mux.chapterize: cannot open source file"))
  tops = stack_alloc(1536)
  ntop_b = stack_alloc(4)
  moov_i_b = stack_alloc(4)
  root = stack_alloc(40)
  err_box = stack_alloc(8)
  if __abox_read_moov(fd, tops, ntop_b, moov_i_b, root, err_box) != 0
    close(fd)
    __media_raise2(wvalue_bits("Mux.chapterize: "), raw_load_i64(err_box, 0))
  brand = stack_alloc(8)
  raw_memset(brand, 0, 8)
  __qm_pread(fd, brand, 4, raw_load_i64(tops, 8) + 8)
  close(fd)
  moov = raw_load_i64(root, 24)
  nk = raw_load_i32(moov, 32) ## i64
  kid = raw_load_i64(moov, 24)
  ts = 0
  mdur = 0
  has_chap = 0
  found = 0
  i = 0
  while i < nk
    t = kid + i * 40
    if (raw_load_u32(t, 0) ## u64) == 0x7472616B
      tr = __abox_find(t, 0x74726566)
      if tr != 0
        trb = raw_load_i64(tr, 8)
        tlen = raw_load_i64(tr, 16)
        o = 8
        while o + 8 <= tlen
          sz = ((__qm_get_be32(trb, o) ## u64) & 0xFFFF_FFFF) ## i64
          if sz < 8
            break
          if ((__qm_get_be32(trb, o + 4) ## u64) & 0xFFFF_FFFF) == 0x63686170
            has_chap = 1
          o += sz
      if found == 0 && __abox_trak_handler(t) == 0x76696465
        md = __abox_find(t, 0x6D646961)
        mh = md != 0 ? __abox_find(md, 0x6D646864) : 0
        if mh != 0 && raw_load_i64(mh, 16) >= 32
          mrb = raw_load_i64(mh, 8)
          v1 = raw_load_u8(mrb, 8) == 1 ? 1 : 0
          ts = ((__qm_get_be32(mrb, v1 != 0 ? 28 : 20) ## u64) & 0xFFFF_FFFF) ## i64
          mdur = v1 != 0 ? __qm_get_be64(mrb, 32) : (((__qm_get_be32(mrb, 24) ## u64) & 0xFFFF_FFFF) ## i64)
          found = 1
    i += 1
  __abox_free(root)
  if found == 0 || ts == 0
    w_raise(wvalue_bits("Mux.chapterize: source has no video track"))
  if has_chap != 0
    w_raise(wvalue_bits("Mux.chapterize: source already has a chapter track"))
  if ((ts * den) % num) != 0
    w_raise(wvalue_bits("Mux.chapterize: frame rate does not divide track timescale"))
  ticks = (ts * den) / num
  frames = mdur / ticks
  n_b = stack_alloc(4)
  ch = __chapters_from_wv(chv, n_b, wvalue_bits("Mux.chapterize"))
  n = raw_load_i32(n_b, 0) ## i64
  if n <= 0
    __chapters_free(ch, n)
    w_raise(wvalue_bits("Mux.chapterize: no chapters"))
  i = 0
  while i < n
    if raw_load_i64(ch + i * 16, 8) >= frames
      __chapters_free(ch, n)
      w_raise(wvalue_bits("Mux.chapterize: chapter starts at or after the last frame"))
    i += 1
  po = stack_alloc(80)
  raw_memset(po, 0, 80)
  mov = memcmp(brand, __qm_cstr(wvalue_bits("qt  ")), 4) == 0 ? 1 : 0
  raw_store_u32(po, 0, mov ## u32)
  raw_store_u32(po, 4, ts ## u32)
  raw_store_u32(po, 8, ticks ## u32)
  raw_store_u32(po, 12, num ## u32)
  raw_store_u32(po, 16, den ## u32)
  raw_store_u64(po, 24, frames ## u64)
  raw_store_u32(po, 52, n ## u32)
  raw_store_u64(po, 56, ch ## u64)
  raw_store_u32(po, 64, (mov == 0 ? 1 : 0) ## u32)
  raw_store_u32(po, 68, 1)
  rc = __abox_patch_moov(src, dst, po, err_box)
  __chapters_free(ch, n)
  if rc != 0
    __media_raise2(wvalue_bits("Mux.chapterize: "), raw_load_i64(err_box, 0))
  __wv_int(n)

# ---- AVAssetWriter Mux (AMux struct, 8800 bytes) ----
#   [0..4096] path, [4096..8296] tmp,
#   [8304] mov(i32), [8308] num(i32), [8312] den(i32), [8316] ts(i32), [8320] ticks(i32),
#   [8328] writer(ptr), [8336] video(ptr), [8344] audio(ptr), [8352] vfmt(ptr), [8360] afmt(ptr),
#   [8368] started(i32), [8372] delay(i32), [8376] frames(i64), [8384] video_bytes(i64),
#   [8392] has_audio(i32), [8396] aac(i32), [8400] audio_kbps(i32), [8404] pcm_bits(i32),
#   [8408] pcm_float(i32), [8412] akind(i32), [8416] arate(i32), [8420] ach(i32),
#   [8424] aframes(i64), [8432..8488] wav(56B), [8488] asrc(ptr), [8496] areader(ptr),
#   [8504] aout(ptr), [8512] asrc_fmt(ptr), [8520] astart(i64), [8528] abuf(ptr),
#   [8536] abuf_n(i64), [8544] abuf_pos(i64), [8552] abuf_cap(i64), [8560] aeof(i32),
#   [8568] apend(ptr), [8576] audio_fed(i64), [8584] total_frames(i64), [8592] audio_done(i32),
#   [8596] has_tc(i32), [8600] tc_drop(i32), [8604] tc_quanta(i32), [8608] tc_start(i64),
#   [8616] faststart(i32), [8620] flatten_edits(i32), [8624] nchap(i32), [8628] chpl(i32),
#   [8632] chap(ptr)

fn __mux_audio_for(m, frames) (i64, i64) i64
  arate = raw_load_i32(m, 8416) ## i64
  den = raw_load_i32(m, 8312) ## i64
  num = raw_load_i32(m, 8308) ## i64
  a = (frames ## i128) * (arate ## i128) * (den ## i128)
  nm = num ## i128
  (((a * 2 + nm) / (2 * nm)) ## i64)

fn __mux_free(m) (i64) i64
  if m == 0
    return 0
  wr = raw_load_i64(m, 8328)
  if wr != 0
    if __qm_msg0(wr, wvalue_bits("status")) == 1
      __qm_msg0(wr, wvalue_bits("cancelWriting"))
    __qm_msg0(wr, wvalue_bits("release"))
  if raw_load_i64(m, 8336) != 0
    __qm_msg0(raw_load_i64(m, 8336), wvalue_bits("release"))
  if raw_load_i64(m, 8344) != 0
    __qm_msg0(raw_load_i64(m, 8344), wvalue_bits("release"))
  __qm_cfrelease(raw_load_i64(m, 8352))
  __qm_cfrelease(raw_load_i64(m, 8360))
  if raw_load_i32(m, 8392) != 0 && raw_load_i32(m, 8412) == 0
    __media_wav_close(m + 8432)
  ar = raw_load_i64(m, 8496)
  if ar != 0
    __qm_msg0(ar, wvalue_bits("cancelReading"))
    __qm_msg0(ar, wvalue_bits("release"))
  if raw_load_i64(m, 8504) != 0
    __qm_msg0(raw_load_i64(m, 8504), wvalue_bits("release"))
  if raw_load_i64(m, 8488) != 0
    __qm_msg0(raw_load_i64(m, 8488), wvalue_bits("release"))
  __qm_cfrelease(raw_load_i64(m, 8512))
  __qm_cfrelease(raw_load_i64(m, 8568))
  free(raw_load_i64(m, 8528))
  __chapters_free(raw_load_i64(m, 8632), raw_load_i32(m, 8624) ## i64)
  free(m)
  0

fn __mux_is_wav(cpath) (i64) i64
  fd = __qm_open(cpath, 0, 0)
  if fd < 0
    return 0
  h = stack_alloc(16)
  n = read(fd, h, 12)
  close(fd)
  (n == 12 && (memcmp(h, __qm_cstr(wvalue_bits("RIFF")), 4) == 0 || memcmp(h, __qm_cstr(wvalue_bits("RF64")), 4) == 0) && memcmp(h + 8, __qm_cstr(wvalue_bits("WAVE")), 4) == 0) ? 1 : 0

fn __mux_open(path_s, fmt_s, num, den, apath_s, ac_s, akbps, astart_f, has_tc, tc_frame, tc_drop, tc_quanta, faststart, total_f, err_out) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  __qm_avf()
  m = calloc(1, 8800)
  if path_s == 0 || raw_load_u8(path_s, 0) == 0
    __mux_free(m)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("path must be a string")) ## u64)
    return 0
  plen = strlen(path_s)
  raw_memcpy(m, path_s, plen + 1)
  mov = 0
  if fmt_s != 0 && raw_load_u8(fmt_s, 0) != 0
    if __qm_cstr_eq_wv_ci(fmt_s, wvalue_bits("mov")) != 0
      mov = 1
    elsif __qm_cstr_eq_wv_ci(fmt_s, wvalue_bits("mp4")) == 0
      __mux_free(m)
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("format must be :mp4 or :mov")) ## u64)
      return 0
  else
    dot = strrchr(m, 46)
    if dot != 0 && __qm_cstr_eq_wv_ci(dot, wvalue_bits(".mov")) != 0
      mov = 1
  if num <= 0 || den <= 0
    __mux_free(m)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("rate must be a positive \[num, den]")) ## u64)
    return 0
  raw_store_u32(m, 8304, mov ## u32)
  raw_store_u32(m, 8308, num ## u32)
  raw_store_u32(m, 8312, den ## u32)
  ts = num < 1000 ? num * 1000 : num
  ticks = (den * ts) / num
  raw_store_u32(m, 8316, ts ## u32)
  raw_store_u32(m, 8320, ticks ## u32)
  raw_store_u32(m, 8404, 24)
  raw_store_u32(m, 8616, faststart ## u32)
  raw_store_u64(m, 8584, (total_f > 0 ? total_f : 0) ## u64)
  raw_store_u32(m, 8628, (mov == 0 ? 1 : 0) ## u32)
  if has_tc != 0
    raw_store_u32(m, 8596, 1)
    raw_store_u64(m, 8608, tc_frame ## u64)
    raw_store_u32(m, 8600, tc_drop ## u32)
    q = tc_quanta > 0 ? tc_quanta : ((num + den / 2) / den)
    raw_store_u32(m, 8604, q ## u32)

  if apath_s != 0 && raw_load_u8(apath_s, 0) != 0
    ac_cur = stack_alloc(32)
    ac_src = (ac_s != 0 && raw_load_u8(ac_s, 0) != 0) ? ac_s : __qm_cstr(mov != 0 ? wvalue_bits("pcm") : wvalue_bits("aac"))
    ac_len = strlen(ac_src)
    if ac_len > 31
      ac_len = 31
    raw_memcpy(ac_cur, ac_src, ac_len)
    raw_store_u8(ac_cur, ac_len, 0)
    copy_m = (__qm_cstr_eq_wv_ci(ac_cur, wvalue_bits("copy")) != 0 || __qm_cstr_eq_wv_ci(ac_cur, wvalue_bits("passthrough")) != 0) ? 1 : 0
    if __mux_is_wav(apath_s) != 0
      if copy_m != 0
        __mux_free(m)
        raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("audio_codec: :copy passes a movie's audio through; source is a WAV")) ## u64)
        return 0
      if __media_wav_open(apath_s, m + 8432, err_out) != 0
        __mux_free(m)
        return 0
      raw_store_u32(m, 8412, 0)
      raw_store_u32(m, 8416, raw_load_u32(m + 8432, 36))
      raw_store_u32(m, 8420, raw_load_u32(m + 8432, 32))
      raw_store_u64(m, 8424, raw_load_u64(m + 8432, 24))
      raw_store_u32(m, 8392, 1)
    else
      if copy_m != 0 && astart_f > 0
        __mux_free(m)
        raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("audio :copy starts at frame 0 only")) ## u64)
        return 0
      avf = __qm_avf()
      cm = __qm_cm()
      opts_d = __qm_nsdict_mut()
      __qm_nsdict_set(opts_d, __qm_const_ptr(avf, wvalue_bits("AVURLAssetPreferPreciseDurationAndTimingKey")), __qm_nsnum_bool(1))
      asrc = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVURLAsset")), wvalue_bits("alloc")), wvalue_bits("initWithURL:options:"), __qm_nsurl_file(apath_s), opts_d)
      raw_store_u64(m, 8488, asrc ## u64)
      atrks = __qm_msg1(asrc, wvalue_bits("tracksWithMediaType:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeAudio")))
      if atrks == 0 || __qm_msg0(atrks, wvalue_bits("count")) == 0
        __mux_free(m)
        raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("audio source has no audio track")) ## u64)
        return 0
      atrk = __qm_msg1(atrks, wvalue_bits("objectAtIndex:"), 0)
      fdescs = __qm_msg0(atrk, wvalue_bits("formatDescriptions"))
      afd = fdescs != 0 ? __qm_msg0(fdescs, wvalue_bits("firstObject")) : 0
      asbd = afd != 0 ? ffi_call_1(__qm_sym(cm, wvalue_bits("CMAudioFormatDescriptionGetStreamBasicDescription")), afd) : 0
      if asbd == 0 || !(raw_load_f64(asbd, 0) > ~0.0) || raw_load_u32(asbd, 28) == 0
        __mux_free(m)
        raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("cannot read audio format")) ## u64)
        return 0
      arate = (raw_load_f64(asbd, 0) + ~0.5) ## i64
      ach = raw_load_u32(asbd, 28) ## i64
      raw_store_u32(m, 8416, arate ## u32)
      raw_store_u32(m, 8420, ach ## u32)
      __qm_cfretain(afd)
      raw_store_u64(m, 8512, afd ## u64)
      start_s = __mux_audio_for(m, astart_f)
      tr48 = stack_alloc(48)
      __qm_msg_ret_cmtimerange(atrk, wvalue_bits("timeRange"), tr48)
      end_s = ((__qm_cmtime_seconds(tr48) + __qm_cmtime_seconds(tr48 + 24)) * (arate ## f64) + ~0.5) ## i64
      af_cnt = end_s - start_s
      raw_store_u64(m, 8424, (af_cnt < 0 ? 0 : af_cnt) ## u64)
      raw_store_u64(m, 8520, start_s ## u64)
      aread = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReader")), wvalue_bits("alloc")), wvalue_bits("initWithAsset:error:"), asrc, 0)
      if aread == 0
        __mux_free(m)
        raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("cannot open AVAssetReader for audio")) ## u64)
        return 0
      raw_store_u64(m, 8496, aread ## u64)
      if start_s > 0
        rr48 = stack_alloc(48)
        __qm_cmtime_make(rr48, start_s, arate)
        __qm_cmtime_pos_inf(rr48 + 24)
        __qm_msg_pass_cmtimerange(aread, wvalue_bits("setTimeRange:"), rr48)
      pcm_set = 0
      if copy_m == 0
        pcm_set = __qm_nsdict_mut()
        __qm_nsdict_set(pcm_set, __qm_const_ptr(avf, wvalue_bits("AVFormatIDKey")), __qm_nsnum_i64(0x6C70636D)) # 'lpcm'
        __qm_nsdict_set(pcm_set, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMBitDepthKey")), __qm_nsnum_i64(32))
        __qm_nsdict_set(pcm_set, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsFloatKey")), __qm_nsnum_bool(1))
        __qm_nsdict_set(pcm_set, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsBigEndianKey")), __qm_nsnum_bool(0))
        __qm_nsdict_set(pcm_set, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsNonInterleaved")), __qm_nsnum_bool(0))
      aout = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReaderTrackOutput")), wvalue_bits("alloc")), wvalue_bits("initWithTrack:outputSettings:"), atrk, pcm_set)
      __qm_msg1(aout, wvalue_bits("setAlwaysCopiesSampleData:"), 0)
      __qm_msg1(aread, wvalue_bits("addOutput:"), aout)
      raw_store_u64(m, 8504, aout ## u64)
      if __qm_msg0(aread, wvalue_bits("startReading")) == 0
        __mux_free(m)
        raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("cannot start reading audio")) ## u64)
        return 0
      raw_store_u32(m, 8392, 1)
      raw_store_u32(m, 8412, (copy_m != 0 ? 2 : 1) ## u32)
    if copy_m == 0
      if __qm_cstr_eq_wv_ci(ac_cur, wvalue_bits("aac")) != 0
        raw_store_u32(m, 8396, 1)
      elsif __qm_cstr_eq_wv_ci(ac_cur, wvalue_bits("pcm_s16le")) != 0
        raw_store_u32(m, 8404, 16)
      elsif __qm_cstr_eq_wv_ci(ac_cur, wvalue_bits("pcm_s24le")) != 0 || __qm_cstr_eq_wv_ci(ac_cur, wvalue_bits("pcm")) != 0
        raw_store_u32(m, 8404, 24)
      elsif __qm_cstr_eq_wv_ci(ac_cur, wvalue_bits("pcm_s32le")) != 0
        raw_store_u32(m, 8404, 32)
      elsif __qm_cstr_eq_wv_ci(ac_cur, wvalue_bits("pcm_f32le")) != 0
        raw_store_u32(m, 8404, 32)
        raw_store_u32(m, 8408, 1)
      else
        __mux_free(m)
        raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("unknown audio codec")) ## u64)
        return 0
      if raw_load_i32(m, 8396) == 0 && mov == 0
        __mux_free(m)
        raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("PCM audio needs a .mov (MP4 carries AAC)")) ## u64)
        return 0
    ach_cur = raw_load_i32(m, 8420) ## i64
    raw_store_u32(m, 8400, (akbps > 0 ? akbps : (ach_cur >= 2 ? 320 : 192)) ## u32)

  # Build m->tmp = "<path>.tw-mux-<pid>.<mov|mp4>"
  tmp_p = m + 4096
  raw_memcpy(tmp_p, m, plen)
  raw_memcpy(tmp_p + plen, __qm_cstr(wvalue_bits(".tw-mux-")), 8)
  dl = __qm_i64_cstr(getpid(), tmp_p + plen + 8)
  ext_s = __qm_cstr(mov != 0 ? wvalue_bits(".mov") : wvalue_bits(".mp4"))
  raw_memcpy(tmp_p + plen + 8 + dl, ext_s, 5)
  target_cstr = has_tc != 0 ? tmp_p : m
  unlink(target_cstr)
  avf = __qm_avf()
  ftype = __qm_const_ptr(avf, mov != 0 ? wvalue_bits("AVFileTypeQuickTimeMovie") : wvalue_bits("AVFileTypeMPEG4"))
  wr = __qm_msg3(__qm_msg0(__qm_cls(wvalue_bits("AVAssetWriter")), wvalue_bits("alloc")), wvalue_bits("initWithURL:fileType:error:"), __qm_nsurl_file(target_cstr), ftype, 0)
  if wr == 0
    __mux_free(m)
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("AVAssetWriter could not create output file")) ## u64)
    return 0
  raw_store_u64(m, 8328, wr ## u64)
  __qm_msg1(wr, wvalue_bits("setMovieTimeScale:"), ts)
  __qm_msg1(wr, wvalue_bits("setShouldOptimizeForNetworkUse:"), (faststart != 0 && has_tc == 0) ? 1 : 0)
  m

fn __mux_audio_sample_ready(bb, afmt, n_items, pts24, sb_out) (i64, i64, i64, i64, i64) i64
  fp = __qm_sym(__qm_cm(), wvalue_bits("CMAudioSampleBufferCreateReadyWithPacketDescriptions"))
  cp = stack_alloc(24)
  raw_memcpy(cp, pts24, 24)
  on arm64
    return ffi_call_i32_7(fp, 0, bb, afmt, n_items, cp, 0, sb_out)
  -1

fn __mux_feed_audio(m, upto) (i64, i64) i64
  if raw_load_i32(m, 8392) == 0 || raw_load_i32(m, 8592) != 0
    return 1
  fed = raw_load_i64(m, 8576)
  ain = raw_load_i64(m, 8344)
  arate = raw_load_i32(m, 8416) ## i64
  ach = raw_load_i32(m, 8420) ## i64
  akind = raw_load_i32(m, 8412) ## i64
  cm = __qm_cm()
  if akind == 2
    while fed < upto
      apend = raw_load_i64(m, 8568)
      if apend == 0
        apend = raw_load_i32(m, 8560) != 0 ? 0 : __qm_msg0(raw_load_i64(m, 8504), wvalue_bits("copyNextSampleBuffer"))
        raw_store_u64(m, 8568, apend ## u64)
        if apend == 0
          raw_store_u32(m, 8560, 1)
          if upto > fed
            raw_store_u64(m, 8576, upto ## u64)
          return 1
      p24 = stack_alloc(24)
      __qm_c_ret_cmtime(__qm_sym(cm, wvalue_bits("CMSampleBufferGetPresentationTimeStamp")), apend, p24)
      pos = ((__qm_cmtime_seconds(p24) * (arate ## f64) + ~0.5) ## i64) - raw_load_i64(m, 8520)
      if pos >= upto
        raw_store_u64(m, 8576, upto ## u64)
        return 1
      if (__qm_msg0(ain, wvalue_bits("isReadyForMoreMediaData")) & 0xFF) == 0
        return 0
      d24 = stack_alloc(24)
      __qm_c_ret_cmtime(__qm_sym(cm, wvalue_bits("CMSampleBufferGetDuration")), apend, d24)
      dn = __qm_cmtime_is_numeric(d24) != 0 ? ((__qm_cmtime_seconds(d24) * (arate ## f64) + ~0.5) ## i64) : 0
      ok = __qm_msg1(ain, wvalue_bits("appendSampleBuffer:"), apend) & 0xFF
      __qm_cfrelease(apend)
      raw_store_u64(m, 8568, 0)
      if ok == 0
        return -1
      fed = pos + dn
      raw_store_u64(m, 8576, fed ## u64)
    return 1
  while fed < upto
    if (__qm_msg0(ain, wvalue_bits("isReadyForMoreMediaData")) & 0xFF) == 0
      return 0
    n = upto - fed
    if n > 24000
      n = 24000
    bytes = n * 4 * ach
    bb_box = stack_alloc(8)
    raw_store_u64(bb_box, 0, 0)
    if ffi_call_i32_9(__qm_sym(cm, wvalue_bits("CMBlockBufferCreateWithMemoryBlock")), 0, 0, bytes, 0, 0, 0, bytes, 1, bb_box) != 0
      return -1
    bb = raw_load_i64(bb_box, 0)
    dp_box = stack_alloc(8)
    raw_store_u64(dp_box, 0, 0)
    ffi_call_i32_5(__qm_sym(cm, wvalue_bits("CMBlockBufferGetDataPointer")), bb, 0, 0, 0, dp_box)
    dst = raw_load_i64(dp_box, 0)
    if akind == 0
      __media_wav_read_f32(m + 8432, fed, n, dst)
    else
      rem = n
      out_p = dst
      while rem > 0
        ab_pos = raw_load_i64(m, 8544)
        ab_n = raw_load_i64(m, 8536)
        if ab_pos < ab_n
          take = ab_n - ab_pos
          if take > rem
            take = rem
          raw_memcpy(out_p, raw_load_i64(m, 8528) + ab_pos * ach * 4, take * ach * 4)
          out_p += take * ach * 4
          raw_store_u64(m, 8544, (ab_pos + take) ## u64)
          rem -= take
        else
          sb_in = raw_load_i32(m, 8560) != 0 ? 0 : __qm_msg0(raw_load_i64(m, 8504), wvalue_bits("copyNextSampleBuffer"))
          if sb_in == 0
            raw_store_u32(m, 8560, 1)
            raw_memset(out_p, 0, rem * ach * 4)
            rem = 0
          else
            ki = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetNumSamples")), sb_in)
            bbi = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetDataBuffer")), sb_in)
            blen = bbi != 0 ? ffi_call_1(__qm_sym(cm, wvalue_bits("CMBlockBufferGetDataLength")), bbi) : 0
            want = ki * ach * 4
            if blen < want
              want = blen
            if raw_load_i64(m, 8552) < ki * ach
              raw_store_u64(m, 8552, (ki * ach) ## u64)
              raw_store_u64(m, 8528, realloc(raw_load_i64(m, 8528), ki * ach * 4) ## u64)
            if bbi != 0 && want > 0
              ffi_call_i32_4(__qm_sym(cm, wvalue_bits("CMBlockBufferCopyDataBytes")), bbi, 0, want, raw_load_i64(m, 8528))
            raw_store_u64(m, 8536, (want / (ach * 4)) ## u64)
            raw_store_u64(m, 8544, 0)
            __qm_cfrelease(sb_in)
    pts24 = stack_alloc(24)
    __qm_cmtime_make(pts24, fed, arate)
    sb_box = stack_alloc(8)
    raw_store_u64(sb_box, 0, 0)
    rc = __mux_audio_sample_ready(bb, raw_load_i64(m, 8360), n, pts24, sb_box)
    __qm_cfrelease(bb)
    sb = raw_load_i64(sb_box, 0)
    if rc != 0 || sb == 0
      return -1
    ok = __qm_msg1(ain, wvalue_bits("appendSampleBuffer:"), sb) & 0xFF
    __qm_cfrelease(sb)
    if ok == 0
      return -1
    fed += n
    raw_store_u64(m, 8576, fed ## u64)
  1

fn __mux_start(m, s) (i64, i64) i64
  vfmt = raw_load_i64(s, 24)
  __qm_cfretain(vfmt)
  raw_store_u64(m, 8352, vfmt ## u64)
  delay = raw_load_i32(s, 72) ## i64
  if (raw_load_u32(s, 76) & 1) != 0 && delay < 4
    delay = 4
  raw_store_u32(m, 8372, delay ## u32)
  avf = __qm_avf()
  cm = __qm_cm()
  wr = raw_load_i64(m, 8328)
  vin = __qm_msg3(__qm_msg0(__qm_cls(wvalue_bits("AVAssetWriterInput")), wvalue_bits("alloc")), wvalue_bits("initWithMediaType:outputSettings:sourceFormatHint:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeVideo")), 0, vfmt)
  __qm_msg1(vin, wvalue_bits("setExpectsMediaDataInRealTime:"), 0)
  __qm_msg1(vin, wvalue_bits("setMediaTimeScale:"), raw_load_i32(m, 8316) ## i64)
  if (__qm_msg1(wr, wvalue_bits("canAddInput:"), vin) & 0xFF) == 0
    w_raise(wvalue_bits("Mux: AVAssetWriter cannot take this video format"))
  __qm_msg1(wr, wvalue_bits("addInput:"), vin)
  raw_store_u64(m, 8336, vin ## u64)
  if raw_load_i32(m, 8392) != 0
    akind = raw_load_i32(m, 8412) ## i64
    if akind == 2
      ain = __qm_msg3(__qm_msg0(__qm_cls(wvalue_bits("AVAssetWriterInput")), wvalue_bits("alloc")), wvalue_bits("initWithMediaType:outputSettings:sourceFormatHint:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeAudio")), 0, raw_load_i64(m, 8512))
      __qm_msg1(ain, wvalue_bits("setExpectsMediaDataInRealTime:"), 0)
      __qm_msg1(wr, wvalue_bits("addInput:"), ain)
      raw_store_u64(m, 8344, ain ## u64)
    else
      arate = raw_load_i32(m, 8416) ## i64
      ach = raw_load_i32(m, 8420) ## i64
      asbd = stack_alloc(40)
      raw_memset(asbd, 0, 40)
      raw_store_f64(asbd, 0, arate ## f64)
      raw_store_u32(asbd, 8, 0x6C70636D) # 'lpcm'
      raw_store_u32(asbd, 12, 9) # Float(1) | Packed(8)
      raw_store_u32(asbd, 16, (4 * ach) ## u32)
      raw_store_u32(asbd, 20, 1)
      raw_store_u32(asbd, 24, (4 * ach) ## u32)
      raw_store_u32(asbd, 28, ach ## u32)
      raw_store_u32(asbd, 32, 32)
      acl = stack_alloc(32)
      raw_memset(acl, 0, 32)
      ltag = ach == 1 ? ((100 << 16) | 1) : (ach == 2 ? ((101 << 16) | 2) : (ach == 6 ? ((117 << 16) | 6) : ((147 << 16) | ach)))
      raw_store_u32(acl, 0, ltag ## u32)
      afmt_box = stack_alloc(8)
      raw_store_u64(afmt_box, 0, 0)
      ffi_call_i32_8(__qm_sym(cm, wvalue_bits("CMAudioFormatDescriptionCreate")), 0, asbd, 32, acl, 0, 0, 0, afmt_box)
      afmt = raw_load_i64(afmt_box, 0)
      raw_store_u64(m, 8360, afmt ## u64)
      ldata = __qm_msg2(__qm_cls(wvalue_bits("NSData")), wvalue_bits("dataWithBytes:length:"), acl, 32)
      aset = __qm_nsdict_mut()
      __qm_nsdict_set(aset, __qm_const_ptr(avf, wvalue_bits("AVSampleRateKey")), __qm_nsnum_i64(arate))
      __qm_nsdict_set(aset, __qm_const_ptr(avf, wvalue_bits("AVNumberOfChannelsKey")), __qm_nsnum_i64(ach))
      __qm_nsdict_set(aset, __qm_const_ptr(avf, wvalue_bits("AVChannelLayoutKey")), ldata)
      if raw_load_i32(m, 8396) != 0
        __qm_nsdict_set(aset, __qm_const_ptr(avf, wvalue_bits("AVFormatIDKey")), __qm_nsnum_i64(0x61616320)) # 'aac '
        __qm_nsdict_set(aset, __qm_const_ptr(avf, wvalue_bits("AVEncoderBitRateKey")), __qm_nsnum_i64((raw_load_i32(m, 8400) ## i64) * 1000))
      else
        __qm_nsdict_set(aset, __qm_const_ptr(avf, wvalue_bits("AVFormatIDKey")), __qm_nsnum_i64(0x6C70636D))
        __qm_nsdict_set(aset, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMBitDepthKey")), __qm_nsnum_i64(raw_load_i32(m, 8404) ## i64))
        __qm_nsdict_set(aset, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsFloatKey")), __qm_nsnum_bool(raw_load_i32(m, 8408) ## i64))
        __qm_nsdict_set(aset, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsBigEndianKey")), __qm_nsnum_bool(0))
        __qm_nsdict_set(aset, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsNonInterleaved")), __qm_nsnum_bool(0))
      ain = __qm_msg3(__qm_msg0(__qm_cls(wvalue_bits("AVAssetWriterInput")), wvalue_bits("alloc")), wvalue_bits("initWithMediaType:outputSettings:sourceFormatHint:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeAudio")), aset, afmt)
      __qm_msg1(ain, wvalue_bits("setExpectsMediaDataInRealTime:"), 0)
      __qm_msg1(wr, wvalue_bits("addInput:"), ain)
      raw_store_u64(m, 8344, ain ## u64)
  if (__qm_msg0(wr, wvalue_bits("startWriting")) & 0xFF) == 0
    w_raise(wvalue_bits("Mux: AVAssetWriter cannot start writing"))
  z24 = stack_alloc(24)
  __qm_cmtime_make(z24, 0, 1)
  __qm_msg_pass_cmtime(wr, wvalue_bits("startSessionAtSourceTime:"), z24)
  raw_store_u32(m, 8368, 1)
  0

fn __mux_fmt_compat(a, b) (i64, i64) i64
  cm = __qm_cm()
  cf = __qm_cf()
  if ffi_call_i32_2(__qm_sym(cm, wvalue_bits("CMFormatDescriptionEqual")), a, b) != 0
    return 1
  if ffi_call_i32_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetMediaSubType")), a) != ffi_call_i32_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetMediaSubType")), b)
    return 0
  if ffi_call_1(__qm_sym(cm, wvalue_bits("CMVideoFormatDescriptionGetDimensions")), a) != ffi_call_1(__qm_sym(cm, wvalue_bits("CMVideoFormatDescriptionGetDimensions")), b)
    return 0
  ea = ffi_call_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetExtensions")), a)
  eb = ffi_call_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetExtensions")), b)
  k_atoms = __qm_const_ptr(cm, wvalue_bits("kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms"))
  xa = __qm_cfdict_get(ea, k_atoms)
  xb = __qm_cfdict_get(eb, k_atoms)
  if (xa == 0) != (xb == 0)
    return 0
  if xa != 0 && ffi_call_i32_2(__qm_sym(cf, wvalue_bits("CFEqual")), xa, xb) == 0
    return 0
  1

fn __mux_audio_done(m) (i64) i64
  if raw_load_i32(m, 8592) == 0
    __qm_msg0(raw_load_i64(m, 8344), wvalue_bits("markAsFinished"))
    raw_store_u32(m, 8592, 1)
  0

# Feed audio while video is being appended. A promised frame count fixes the
# audio's length: never feed past it, and finish the input there, because the
# writer holds video back for as long as it expects more audio.
fn __mux_pump_audio(m, upto) (i64, i64) i64
  tot_f = raw_load_i64(m, 8584)
  if tot_f <= 0
    return __mux_feed_audio(m, upto)
  goal = __mux_audio_for(m, tot_f)
  r = __mux_feed_audio(m, upto < goal ? upto : goal)
  if r == 1 && raw_load_i64(m, 8576) >= goal
    __mux_audio_done(m)
  r

fn __mux_append_seg(m, s) (i64, i64) i64
  n = raw_load_i32(s, 32) ## i64
  sfmt = raw_load_i64(s, 24)
  if n == 0 || sfmt == 0
    w_raise(wvalue_bits("Mux: empty segment"))
  if raw_load_i32(s, 12) != raw_load_i32(m, 8308) || raw_load_i32(s, 16) != raw_load_i32(m, 8312)
    w_raise(wvalue_bits("Mux: segment rate differs from mux rate"))
  s_arr = raw_load_i64(s, 40)
  if raw_load_u8(s_arr, 20) == 0
    w_raise(wvalue_bits("Mux: segment does not start with a sync sample (IDR)"))
  if raw_load_i32(m, 8368) == 0
    __mux_start(m, s)
  elsif __mux_fmt_compat(raw_load_i64(m, 8352), sfmt) == 0
    w_raise(wvalue_bits("Mux: segment was encoded with different settings from the first segment"))
  delay = raw_load_i32(m, 8372) ## i64
  if (raw_load_i32(s, 72) ## i64) > delay
    w_raise(wvalue_bits("Mux: segment needs a larger DTS delay than reserved"))
  sorted = malloc(n * 4)
  i = 0
  while i < n
    raw_store_u32(sorted, i * 4, raw_load_u32(s_arr, i * 24 + 12))
    i += 1
  i = 1
  while i < n
    v = raw_load_i32(sorted, i * 4)
    j = i - 1
    while j >= 0 && raw_load_i32(sorted, j * 4) > v
      raw_store_u32(sorted, (j + 1) * 4, raw_load_u32(sorted, j * 4))
      j -= 1
    raw_store_u32(sorted, (j + 1) * 4, v ## u32)
    i += 1
  i = 0
  while i < n
    if (raw_load_i32(sorted, i * 4) ## i64) != i
      free(sorted)
      w_raise(wvalue_bits("Mux: segment frames are not contiguous 0..n-1"))
    i += 1

  cm = __qm_cm()
  cf = __qm_cf()
  vin = raw_load_i64(m, 8336)
  wr = raw_load_i64(m, 8328)
  ts = raw_load_i32(m, 8316) ## i64
  ticks = raw_load_i32(m, 8320) ## i64
  base_f = raw_load_i64(m, 8376)
  s_data = raw_load_i64(s, 48)
  vfmt = raw_load_i64(m, 8352)
  ti = stack_alloc(72) # CMSampleTimingInfo = 3 x CMTime = 72 bytes
  sz_box = stack_alloc(8)
  bb_box = stack_alloc(8)
  sb_box = stack_alloc(8)
  ns_key = __qm_const_ptr(cm, wvalue_bits("kCMSampleAttachmentKey_NotSync"))
  dep_key = __qm_const_ptr(cm, wvalue_bits("kCMSampleAttachmentKey_DependsOnOthers"))

  i = 0
  while i < n
    pool = __qm_pool_push()
    xp = s_arr + i * 24
    x_off = raw_load_i64(xp, 0)
    x_sz = (raw_load_u32(xp, 8) ## u64) ## i64
    x_pts = raw_load_i32(xp, 12) ## i64
    x_sync = raw_load_u8(xp, 20) ## i64
    raw_store_u64(bb_box, 0, 0)
    rc = ffi_call_i32_9(__qm_sym(cm, wvalue_bits("CMBlockBufferCreateWithMemoryBlock")), 0, 0, x_sz, 0, 0, 0, x_sz, 1, bb_box)
    bb = raw_load_i64(bb_box, 0)
    if rc == 0
      rc = ffi_call_i32_4(__qm_sym(cm, wvalue_bits("CMBlockBufferReplaceDataBytes")), s_data + x_off, bb, 0, x_sz)
    if rc != 0
      free(sorted)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("Mux: failed to allocate sample block buffer"))
    f = base_f + x_pts
    __qm_cmtime_make(ti, ticks, ts)
    __qm_cmtime_make(ti + 24, f * ticks, ts)
    if delay != 0
      __qm_cmtime_make(ti + 48, (base_f + (raw_load_i32(sorted, i * 4) ## i64) - delay) * ticks, ts)
    else
      __qm_cmtime_invalid(ti + 48)
    raw_store_u64(sz_box, 0, x_sz ## u64)
    raw_store_u64(sb_box, 0, 0)
    rc = ffi_call_i32_9(__qm_sym(cm, wvalue_bits("CMSampleBufferCreateReady")), 0, bb, vfmt, 1, 1, ti, 1, sz_box, sb_box)
    __qm_cfrelease(bb)
    sb = raw_load_i64(sb_box, 0)
    if rc != 0 || sb == 0
      free(sorted)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("Mux: failed to create sample buffer"))
    at = ffi_call_2(__qm_sym(cm, wvalue_bits("CMSampleBufferGetSampleAttachmentsArray")), sb, 1)
    if at != 0 && ffi_call_1(__qm_sym(cf, wvalue_bits("CFArrayGetCount")), at) > 0
      ad = ffi_call_2(__qm_sym(cf, wvalue_bits("CFArrayGetValueAtIndex")), at, 0)
      __qm_cfdict_set(ad, ns_key, __qm_cfbool(x_sync != 0 ? 0 : 1))
      __qm_cfdict_set(ad, dep_key, __qm_cfbool(x_sync != 0 ? 0 : 1))
    if raw_load_i32(m, 8392) != 0
      tot_f = raw_load_i64(m, 8584)
      cap_a = tot_f > 0 ? __mux_audio_for(m, tot_f) : raw_load_i64(m, 8424)
      want_a = __mux_audio_for(m, f + 1) + (raw_load_i32(m, 8416) ## i64)
      if want_a > cap_a
        want_a = cap_a
      if __mux_pump_audio(m, want_a) < 0
        __qm_cfrelease(sb)
        free(sorted)
        __qm_pool_pop(pool)
        w_raise(wvalue_bits("Mux: audio append failed"))
    spins = 0
    while (__qm_msg0(vin, wvalue_bits("isReadyForMoreMediaData")) & 0xFF) == 0
      if raw_load_i32(m, 8392) != 0
        __mux_pump_audio(m, raw_load_i64(m, 8576) + (raw_load_i32(m, 8416) ## i64) / 4)
      if __qm_msg0(wr, wvalue_bits("status")) != 1
        __qm_cfrelease(sb)
        free(sorted)
        __qm_pool_pop(pool)
        w_raise(wvalue_bits("Mux: AVAssetWriter stopped"))
      __qm_usleep(spins < 20 ? 50 : 200)
      spins += 1
      if spins > 100000
        __qm_cfrelease(sb)
        free(sorted)
        __qm_pool_pop(pool)
        w_raise(wvalue_bits("Mux: writer stalled"))
    ok = __qm_msg1(vin, wvalue_bits("appendSampleBuffer:"), sb) & 0xFF
    __qm_cfrelease(sb)
    __qm_pool_pop(pool)
    if ok == 0
      free(sorted)
      w_raise(wvalue_bits("Mux: appending video frame failed"))
    raw_store_u64(m, 8384, (raw_load_i64(m, 8384) + x_sz) ## u64)
    i += 1
  free(sorted)
  nf = base_f + n
  raw_store_u64(m, 8376, nf ## u64)
  nf

fn __mux_finish_cb_invoke(blk) (i64) i64
  Tungsten.export!("__w_mux_finish_cb_invoke", keep: true)
  gcw = w_gc_foreign_enter(0)
  r = __mux_finish_cb_invoke__cb_body(blk)
  w_gc_foreign_leave(gcw)
  r

fn __mux_finish_cb_invoke__cb_body(blk) (i64) i64
  sem = raw_load_i64(blk, 32)
  lsys = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
  sig = lsys != 0 ? dlsym(lsys, __qm_cstr(wvalue_bits("dispatch_semaphore_signal"))) : 0
  if sig != 0 && sem != 0
    ffi_call_1(sig, sem)
  0

fn __mux_fp_finish_cb() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_mux_finish_cb_invoke to i64)
  IR

fn __mux_finish(m, out5) (i64, i64) i64
  if raw_load_i32(m, 8368) == 0
    w_raise(wvalue_bits("Mux: no segments were appended"))
  frames = raw_load_i64(m, 8376)
  tot_f = raw_load_i64(m, 8584)
  if tot_f > 0 && tot_f != frames
    w_raise(wvalue_bits("Mux: appended frame count differs from promised frames:"))
  has_audio = raw_load_i32(m, 8392) ## i64
  audio_total = has_audio != 0 ? __mux_audio_for(m, frames) : 0
  wr = raw_load_i64(m, 8328)
  if has_audio != 0
    spins = 0
    while raw_load_i64(m, 8576) < audio_total && raw_load_i32(m, 8592) == 0
      r = __mux_feed_audio(m, audio_total)
      if r < 0
        w_raise(wvalue_bits("Mux: audio append failed"))
      if r == 1
        break
      if __qm_msg0(wr, wvalue_bits("status")) != 1
        w_raise(wvalue_bits("Mux: writer stopped while finishing audio"))
      __qm_usleep(200)
      spins += 1
      if spins > 100000
        w_raise(wvalue_bits("Mux: writer stalled finishing audio"))
    __mux_audio_done(m)
  __qm_msg0(raw_load_i64(m, 8336), wvalue_bits("markAsFinished"))
  e24 = stack_alloc(24)
  __qm_cmtime_make(e24, frames * (raw_load_i32(m, 8320) ## i64), raw_load_i32(m, 8316) ## i64)
  __qm_msg_pass_cmtime(wr, wvalue_bits("endSessionAtSourceTime:"), e24)

  lsys = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
  sem_create = dlsym(lsys, __qm_cstr(wvalue_bits("dispatch_semaphore_create")))
  sem_wait = dlsym(lsys, __qm_cstr(wvalue_bits("dispatch_semaphore_wait")))
  dtime = dlsym(lsys, __qm_cstr(wvalue_bits("dispatch_time")))
  drel = dlsym(lsys, __qm_cstr(wvalue_bits("dispatch_release")))
  sem = ffi_call_1(sem_create, 0)
  st = __qm_init()
  blk = stack_alloc(48)
  raw_memset(blk, 0, 48)
  raw_store_u64(blk, 0, raw_load_u64(st, 160)) # _NSConcreteStackBlock
  raw_store_u64(blk, 16, __mux_fp_finish_cb() ## u64)
  raw_store_u64(blk, 24, raw_load_u64(st, 168)) # block_desc_48
  raw_store_u64(blk, 32, sem ## u64)
  __qm_msg1(wr, wvalue_bits("finishWritingWithCompletionHandler:"), blk)
  exp = ffi_call_2(sem_wait, sem, ffi_call_2(dtime, 0, 30_000_000_000))
  ffi_call_1(drel, sem)
  if exp != 0 || __qm_msg0(wr, wvalue_bits("status")) != 2
    w_raise(wvalue_bits("Mux: finishing AVAssetWriter failed"))

  has_tc = raw_load_i32(m, 8596) ## i64
  nchap = raw_load_i32(m, 8624) ## i64
  fled = raw_load_i32(m, 8620) ## i64
  if has_tc != 0 || nchap > 0 || fled != 0
    chap = raw_load_i64(m, 8632)
    i = 0
    while i < nchap
      if raw_load_i64(chap + i * 16, 8) >= frames
        if has_tc != 0
          unlink(m + 4096)
        w_raise(wvalue_bits("Mux: chapter starts at or after the last frame"))
      i += 1
    po = stack_alloc(80)
    raw_memset(po, 0, 80)
    raw_store_u32(po, 0, raw_load_u32(m, 8304))
    raw_store_u32(po, 4, raw_load_u32(m, 8316))
    raw_store_u32(po, 8, raw_load_u32(m, 8320))
    raw_store_u32(po, 12, raw_load_u32(m, 8308))
    raw_store_u32(po, 16, raw_load_u32(m, 8312))
    raw_store_u64(po, 24, frames ## u64)
    raw_store_u32(po, 32, has_tc ## u32)
    raw_store_u32(po, 36, raw_load_u32(m, 8600))
    raw_store_u64(po, 40, raw_load_u64(m, 8608))
    raw_store_u32(po, 48, raw_load_u32(m, 8604))
    raw_store_u32(po, 52, nchap ## u32)
    raw_store_u64(po, 56, chap ## u64)
    raw_store_u32(po, 64, raw_load_u32(m, 8628))
    raw_store_u32(po, 68, raw_load_u32(m, 8616))
    raw_store_u32(po, 72, fled ## u32)
    from_p = has_tc != 0 ? (m + 4096) : m
    to_p = has_tc != 0 ? m : (m + 4096)
    err_box = stack_alloc(8)
    rc = __abox_patch_moov(from_p, to_p, po, err_box)
    if rc == 0 && has_tc == 0 && rename(m + 4096, m) != 0
      rc = -1
      raw_store_u64(err_box, 0, __qm_cstr(wvalue_bits("renaming patched file failed")) ## u64)
    unlink(m + 4096)
    if rc != 0
      __media_raise2(wvalue_bits("Mux: adding timecode/chapter tracks failed: "), raw_load_i64(err_box, 0))
  raw_store_u64(out5, 0, frames ## u64)
  raw_store_u64(out5, 8, audio_total ## u64)
  raw_store_u64(out5, 16, (has_audio != 0 ? raw_load_i64(m, 8424) : 0) ## u64)
  raw_store_u64(out5, 24, raw_load_u64(m, 8384))
  raw_store_u64(out5, 32, __qm_file_size_path(m) ## u64)
  0

fn w_media_mux_new(pathv, fmtv, numv, denv, audiov, acodecv, akbpsv, tcv, dropv, quantav, fastv, framesv) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_media_mux_new")
  __media_req_macos(wvalue_bits("w_media_mux_new"))
  pool = __qm_pool_push()
  path = stack_alloc(4096)
  fmt = stack_alloc(16)
  ac = stack_alloc(16)
  apath = stack_alloc(4096)
  if __qm_str_copy(pathv, path, 4096) <= 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("Mux: path must be a string"))
  __qm_str_copy(fmtv, fmt, 16)
  __qm_str_copy(audiov, apath, 4096)
  __qm_str_copy(acodecv, ac, 16)
  has_tc = tcv != 0 ? 1 : 0
  tc_f = has_tc != 0 ? __qm_int(tcv, 0, wvalue_bits("timecode start")) : 0
  fast = fastv == 0 ? 1 : __qm_truthy(fastv)
  err_box = stack_alloc(8)
  m = __mux_open(path, fmt, __qm_int(numv, 24, wvalue_bits("rate numerator")), __qm_int(denv, 1, wvalue_bits("rate denominator")), apath, ac, __qm_int(akbpsv, 0, wvalue_bits("audio bitrate")), 0, has_tc, tc_f, __qm_truthy(dropv), __qm_int(quantav, 0, wvalue_bits("timecode quanta")), fast, __qm_int(framesv, 0, wvalue_bits("frames")), err_box)
  __qm_pool_pop(pool)
  if m == 0
    __media_raise2(wvalue_bits("Mux: "), raw_load_i64(err_box, 0))
  __wv_int(__media_handle_new(m, 3))

fn w_media_mux_set(mv, keyv, v) (i64, i64, i64) i64
  Tungsten.export!("w_media_mux_set")
  __media_req_macos(wvalue_bits("w_media_mux_set"))
  m = __media_handle_get(mv, 3, wvalue_bits("Mux#set"))
  kb = stack_alloc(32)
  __qm_str_copy(keyv, kb, 32)
  if strcmp(kb, __qm_cstr(wvalue_bits("edit_lists"))) == 0
    mb = stack_alloc(32)
    __qm_str_copy(v, mb, 32)
    fl = v == 1 ? 2 : (strcmp(mb, __qm_cstr(wvalue_bits("audio"))) == 0 ? 1 : 0)
    raw_store_u32(m, 8620, fl ## u32)
    return 0
  if strcmp(kb, __qm_cstr(wvalue_bits("chpl"))) == 0
    raw_store_u32(m, 8628, __qm_truthy(v) ## u32)
    return 0
  if strcmp(kb, __qm_cstr(wvalue_bits("cancel"))) == 0
    p_sv = stack_alloc(4096)
    t_sv = stack_alloc(4200)
    raw_memcpy(p_sv, m, 4096)
    raw_memcpy(t_sv, m + 4096, 4200)
    st_f = raw_load_i32(m, 8368)
    __media_handle_drop(mv, 3)
    __mux_free(m)
    if st_f != 0
      unlink(p_sv)
    unlink(t_sv)
    return 2
  if strcmp(kb, __qm_cstr(wvalue_bits("chapters"))) == 0
    n_b = stack_alloc(4)
    ch = __chapters_from_wv(v, n_b, wvalue_bits("Mux"))
    __chapters_free(raw_load_i64(m, 8632), raw_load_i32(m, 8624) ## i64)
    raw_store_u64(m, 8632, ch ## u64)
    raw_store_u32(m, 8624, raw_load_u32(n_b, 0))
    return __wv_int(raw_load_i32(n_b, 0) ## i64)
  w_raise(w_str_concat(wvalue_bits("Mux#set: unknown key '"), w_str_concat(w_string(kb), wvalue_bits("'"))))
  0

fn w_media_mux_append(mv, sv) (i64, i64) i64
  Tungsten.export!("w_media_mux_append")
  __media_req_macos(wvalue_bits("w_media_mux_append"))
  m = __media_handle_get(mv, 3, wvalue_bits("Mux#append"))
  s = __media_segment_ready(sv, wvalue_bits("Mux#append"))
  __wv_int(__mux_append_seg(m, s))

fn w_media_mux_close(mv) (i64) i64
  Tungsten.export!("w_media_mux_close")
  __media_req_macos(wvalue_bits("w_media_mux_close"))
  pool = __qm_pool_push()
  m = __media_handle_get(mv, 3, wvalue_bits("Mux#close"))
  if raw_load_i32(m, 8368) == 0
    __media_handle_drop(mv, 3)
    __mux_free(m)
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("Mux#close: no segments were appended"))
  out5 = stack_alloc(40)
  __mux_finish(m, out5)
  __media_handle_drop(mv, 3)
  __mux_free(m)
  __qm_pool_pop(pool)
  a = w_array_new_empty()
  i = 0
  while i < 5
    a = w_array_push(a, __wv_int(raw_load_i64(out5, i * 8)))
    i += 1
  a

# ==============================================================================
# Section 4: VideoDecoder, Transcode & MediaVerify (Probes, Audio QC, SSIM/MS-SSIM)
# ==============================================================================
# Synchronous/batched ADec (256B):
#   [0] asset, [8] reader, [16] out, [24] segs(char**), [32] nseg(i32), [36] seg_i(i32),
#   [40] seg_k(i32), [44] nmem_seg(i32), [48] mem_segs(ptr), [56] seg(ptr),
#   [64] seg_base(i64), [72] seg_sorted(ptr), [80] fmt(ptr), [88] vt(ptr),
#   [96] pix(u32), [100] w(i32), [104] h(i32), [108] scale_max_w(i32),
#   [112] num(i32), [116] den(i32), [120] ts(i32), [124] siting(i32),
#   [128] frames_hint(i64), [136] start_pts(i64), [144] codec(u32), [148] eof(i32),
#   [152] pend(ptr: 16B {pts, pb}), [160] npend(i32), [164] cpend(i32),
#   [168] fly(ptr: 16B {id, pts}), [176] nfly(i32), [180] cfly(i32),
#   [184] next_id(i64), [192] q(ptr: 16B {pts, pb}), [200] qh(i32), [204] qn(i32),
#   [208] qcap(i32), [212] peak_qn(i32), [216] mu(ptr), [224] decoded(i64),
#   [232] delivered(i64), [240] dec_ns(i64), [248] err_cstr(ptr)

fn __dec_native_fmt(fd) (i64) i64
  cm = __qm_cm()
  cf = __qm_cf()
  sub = (ffi_call_i32_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetMediaSubType")), fd) ## u64) & 0xFFFF_FFFF
  if sub == 0x6170636E || sub == 0x61706368 || sub == 0x61706373 || sub == 0x6170636F
    return 0x78343232 # 'x422'
  ext = ffi_call_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetExtensions")), fd)
  bpc_k = __qm_cfstr_wv(wvalue_bits("BitsPerComponent"))
  bpc = __qm_cfdict_get(ext, bpc_k)
  __qm_cfrelease(bpc_k)
  bits = 8
  if bpc != 0
    bb = stack_alloc(8)
    raw_store_u32(bb, 0, 8)
    ffi_call_i32_3(__qm_sym(cf, wvalue_bits("CFNumberGetValue")), bpc, 9, bb) # kCFNumberIntType = 9
    bits = raw_load_i32(bb, 0) ## i64
  bits > 8 ? 0x78343230 : 0x34323076

fn __dec_vsub(d) (i64) i64
  (raw_load_u32(d, 96) ## u64) == 0x78343232 ? 1 : 2

fn __dec_bits(d) (i64) i64
  (raw_load_u32(d, 96) ## u64) == 0x34323076 ? 8 : 10

fn __dec_vt_cb(ref, frameref, st_raw, flags_raw, img, pts_ptr, dur_ptr) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_media_dec_vt_cb", keep: true)
  gcw = w_gc_foreign_enter(0)
  r = __dec_vt_cb__cb_body(ref, frameref, st_raw, flags_raw, img, pts_ptr, dur_ptr)
  w_gc_foreign_leave(gcw)
  r

fn __dec_vt_cb__cb_body(ref, frameref, st_raw, flags_raw, img, pts_ptr, dur_ptr) (i64, i64, i64, i64, i64, i64, i64) i64
  d = ref
  mu = raw_load_i64(d, 216)
  pthread_mutex_lock(mu)
  id = frameref
  p = 0
  fly = raw_load_i64(d, 168)
  nfly = raw_load_i32(d, 176) ## i64
  i = 0
  while i < nfly
    if raw_load_i64(fly, i * 16) == id
      p = raw_load_i64(fly, i * 16 + 8)
      nfly -= 1
      raw_store_u64(fly, i * 16, raw_load_u64(fly, nfly * 16))
      raw_store_u64(fly, i * 16 + 8, raw_load_u64(fly, nfly * 16 + 8))
      raw_store_u32(d, 176, nfly ## u32)
      break
    i += 1
  st = __qm_sext32(st_raw)
  if st != 0 || img == 0
    if raw_load_i64(d, 248) == 0
      raw_store_u64(d, 248, __qm_cstr(wvalue_bits("VideoToolbox could not decode a frame")) ## u64)
    pthread_mutex_unlock(mu)
    return 0
  npend = raw_load_i32(d, 160) ## i64
  cpend = raw_load_i32(d, 164) ## i64
  pend = raw_load_i64(d, 152)
  if npend == cpend
    cpend = cpend > 0 ? cpend * 2 : 16
    pend = realloc(pend, cpend * 16)
    raw_store_u64(d, 152, pend ## u64)
    raw_store_u32(d, 164, cpend ## u32)
  ins = npend
  while ins > 0 && raw_load_i64(pend, (ins - 1) * 16) > p
    raw_store_u64(pend, ins * 16, raw_load_u64(pend, (ins - 1) * 16))
    raw_store_u64(pend, ins * 16 + 8, raw_load_u64(pend, (ins - 1) * 16 + 8))
    ins -= 1
  raw_store_u64(pend, ins * 16, p ## u64)
  raw_store_u64(pend, ins * 16 + 8, ffi_call_1(__qm_sym(__qm_cv(), wvalue_bits("CVBufferRetain")), img) ## u64)
  raw_store_u32(d, 160, (npend + 1) ## u32)
  raw_store_u64(d, 224, (raw_load_i64(d, 224) + 1) ## u64)
  pthread_mutex_unlock(mu)
  0

fn __dec_fp_vt_cb() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_media_dec_vt_cb to i64)
  IR

fn __dec_session(d, fmt) (i64, i64) i64
  vt = __qm_vt()
  cv = __qm_cv()
  cur_vt = raw_load_i64(d, 88)
  if cur_vt != 0
    if ffi_call_i32_2(__qm_sym(vt, wvalue_bits("VTDecompressionSessionCanAcceptFormatDescription")), cur_vt, fmt) != 0
      return 0
    ffi_call_i32_1(__qm_sym(vt, wvalue_bits("VTDecompressionSessionWaitForAsynchronousFrames")), cur_vt)
    ffi_call_1(__qm_sym(vt, wvalue_bits("VTDecompressionSessionInvalidate")), cur_vt)
    __qm_cfrelease(cur_vt)
    raw_store_u64(d, 88, 0)
  spec = __qm_cfdict_mut()
  __qm_cfdict_set(spec, __qm_const_ptr(vt, wvalue_bits("kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder")), __qm_cfbool(1))
  cb_rec = stack_alloc(16)
  raw_store_u64(cb_rec, 0, __dec_fp_vt_cb() ## u64)
  raw_store_u64(cb_rec, 8, d ## u64)
  vt_box = stack_alloc(8)
  raw_store_u64(vt_box, 0, 0)
  pix = raw_load_u32(d, 96) ## i64
  smw = raw_load_i32(d, 108) ## i64
  w = raw_load_i32(d, 100) ## i64
  h = raw_load_i32(d, 104) ## i64
  st = -1
  if smw > 0 && w > smw
    ow = smw
    oh = ((h * ow / (w > 0 ? w : 1)) & (-2))
    if oh < 2
      oh = 2
    sattrs = __qm_nsdict_mut()
    __qm_nsdict_set(sattrs, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferPixelFormatTypeKey")), __qm_nsnum_i64(pix))
    __qm_nsdict_set(sattrs, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferWidthKey")), __qm_nsnum_i64(ow))
    __qm_nsdict_set(sattrs, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferHeightKey")), __qm_nsnum_i64(oh))
    __qm_nsdict_set(sattrs, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferIOSurfacePropertiesKey")), __qm_nsdict_mut())
    __qm_nsdict_set(sattrs, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferMetalCompatibilityKey")), __qm_nsnum_bool(1))
    st = ffi_call_i32_6(__qm_sym(vt, wvalue_bits("VTDecompressionSessionCreate")), 0, fmt, spec, sattrs, cb_rec, vt_box)
  if st != 0
    attrs = __qm_nsdict_mut()
    __qm_nsdict_set(attrs, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferPixelFormatTypeKey")), __qm_nsnum_i64(pix))
    __qm_nsdict_set(attrs, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferIOSurfacePropertiesKey")), __qm_nsdict_mut())
    __qm_nsdict_set(attrs, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferMetalCompatibilityKey")), __qm_nsnum_bool(1))
    st = ffi_call_i32_6(__qm_sym(vt, wvalue_bits("VTDecompressionSessionCreate")), 0, fmt, spec, attrs, cb_rec, vt_box)
  __qm_cfrelease(spec)
  if st != 0 || raw_load_i64(vt_box, 0) == 0
    raw_store_u64(d, 248, __qm_cstr(wvalue_bits("VideoToolbox cannot decode this stream")) ## u64)
    return -1
  raw_store_u64(d, 88, raw_load_u64(vt_box, 0))
  0

fn __dec_free(d) (i64) i64
  if d == 0
    return 0
  vt = __qm_vt()
  cv = __qm_cv()
  cur_vt = raw_load_i64(d, 88)
  if cur_vt != 0
    ffi_call_i32_1(__qm_sym(vt, wvalue_bits("VTDecompressionSessionWaitForAsynchronousFrames")), cur_vt)
  npend = raw_load_i32(d, 160) ## i64
  pend = raw_load_i64(d, 152)
  i = 0
  while i < npend
    ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), raw_load_i64(pend, i * 16 + 8))
    i += 1
  qn = raw_load_i32(d, 204) ## i64
  qh = raw_load_i32(d, 200) ## i64
  qcap = raw_load_i32(d, 208) ## i64
  q = raw_load_i64(d, 192)
  i = 0
  while i < qn
    ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), raw_load_i64(q, ((qh + i) % qcap) * 16 + 8))
    i += 1
  free(pend)
  free(raw_load_i64(d, 168))
  free(q)
  if cur_vt != 0
    ffi_call_1(__qm_sym(vt, wvalue_bits("VTDecompressionSessionInvalidate")), cur_vt)
    __qm_cfrelease(cur_vt)
  rd = raw_load_i64(d, 8)
  if rd != 0
    __qm_msg0(rd, wvalue_bits("cancelReading"))
    __qm_msg0(rd, wvalue_bits("release"))
  if raw_load_i64(d, 16) != 0
    __qm_msg0(raw_load_i64(d, 16), wvalue_bits("release"))
  if raw_load_i64(d, 0) != 0
    __qm_msg0(raw_load_i64(d, 0), wvalue_bits("release"))
  __qm_cfrelease(raw_load_i64(d, 80))
  seg = raw_load_i64(d, 56)
  mem_segs = raw_load_i64(d, 48)
  if seg != 0 && mem_segs == 0
    __media_seg_free(seg)
  if mem_segs != 0
    nms = raw_load_i32(d, 44) ## i64
    i = 0
    while i < nms
      ms = raw_load_i64(mem_segs, i * 8)
      if ms != 0
        __media_seg_free(ms)
      i += 1
    free(mem_segs)
  free(raw_load_i64(d, 72))
  segs = raw_load_i64(d, 24)
  nseg = raw_load_i32(d, 32) ## i64
  if segs != 0
    i = 0
    while i < nseg
      free(raw_load_i64(segs, i * 8))
      i += 1
    free(segs)
  mu = raw_load_i64(d, 216)
  if mu != 0
    pthread_mutex_destroy(mu)
    free(mu)
  free(d)
  0

fn __dec_siting_of(fd) (i64) i64
  cm = __qm_cm()
  cf = __qm_cf()
  ext = fd != 0 ? ffi_call_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetExtensions")), fd) : 0
  loc = __qm_cfdict_get(ext, __qm_const_ptr(cm, wvalue_bits("kCMFormatDescriptionExtension_ChromaLocationTopField")))
  if loc != 0 && ffi_call_1(__qm_sym(cf, wvalue_bits("CFGetTypeID")), loc) == ffi_call_0(__qm_sym(cf, wvalue_bits("CFStringGetTypeID")))
    if ffi_call_i32_2(__qm_sym(cf, wvalue_bits("CFEqual")), loc, __qm_const_ptr(__qm_cv(), wvalue_bits("kCVImageBufferChromaLocation_Center"))) != 0
      return 1
    if ffi_call_i32_2(__qm_sym(cf, wvalue_bits("CFEqual")), loc, __qm_const_ptr(__qm_cv(), wvalue_bits("kCVImageBufferChromaLocation_TopLeft"))) != 0
      return 2
  0

fn __dec_open_ex(cpath, segs_wv, num_in, den_in, pix_req, start_frame, queue_cap, scale_max_w, err_out) (i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  __qm_avf()
  if queue_cap < 1 || queue_cap > 32
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("decode_ahead must be in 1..32")) ## u64)
    return 0
  d = calloc(1, 256)
  mu = calloc(1, 64)
  pthread_mutex_init(mu, 0)
  raw_store_u64(d, 216, mu ## u64)
  raw_store_u32(d, 96, pix_req ## u32)
  raw_store_u32(d, 108, scale_max_w ## u32)
  qcap = 256 # generous internal ring so synchronous refill never stalls
  raw_store_u32(d, 208, qcap ## u32)
  raw_store_u64(d, 192, calloc(qcap, 16) ## u64)
  avf = __qm_avf()
  cm = __qm_cm()
  if cpath != 0
    opts = __qm_nsdict_mut()
    __qm_nsdict_set(opts, __qm_const_ptr(avf, wvalue_bits("AVURLAssetPreferPreciseDurationAndTimingKey")), __qm_nsnum_bool(1))
    asset = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVURLAsset")), wvalue_bits("alloc")), wvalue_bits("initWithURL:options:"), __qm_nsurl_file(cpath), opts)
    raw_store_u64(d, 0, asset ## u64)
    vtrks = __qm_msg1(asset, wvalue_bits("tracksWithMediaType:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeVideo")))
    if vtrks == 0 || __qm_msg0(vtrks, wvalue_bits("count")) == 0
      __dec_free(d)
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("source has no video track")) ## u64)
      return 0
    t = __qm_msg1(vtrks, wvalue_bits("objectAtIndex:"), 0)
    fds = __qm_msg0(t, wvalue_bits("formatDescriptions"))
    fd = fds != 0 ? __qm_msg0(fds, wvalue_bits("firstObject")) : 0
    if fd == 0
      __dec_free(d)
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("no video format description")) ## u64)
      return 0
    __qm_cfretain(fd)
    raw_store_u64(d, 80, fd ## u64)
    dim = ffi_call_1(__qm_sym(cm, wvalue_bits("CMVideoFormatDescriptionGetDimensions")), fd)
    w = (dim & 0xFFFF_FFFF) ## i64
    h = ((dim ## u64) >> 32) ## i64
    codec = (ffi_call_i32_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetMediaSubType")), fd) ## u64) & 0xFFFF_FFFF
    raw_store_u32(d, 100, w ## u32)
    raw_store_u32(d, 104, h ## u32)
    raw_store_u32(d, 144, codec ## u32)
    pix = pix_req
    if pix == 0
      pix = (codec == 0x6170636E || codec == 0x61706368 || codec == 0x61706373 || codec == 0x6170636F) ? 0x78343232 : 0x78343230
    elsif pix == 0x6E617476 # 'natv'
      pix = __dec_native_fmt(fd)
    raw_store_u32(d, 96, pix ## u32)
    ts = __qm_msg0(t, wvalue_bits("naturalTimeScale")) & 0xFFFF_FFFF
    raw_store_u32(d, 120, ts ## u32)
    md24 = stack_alloc(24)
    __qm_msg_ret_cmtime(t, wvalue_bits("minFrameDuration"), md24)
    num = num_in
    den = den_in
    if num <= 0 || den <= 0
      if __qm_cmtime_is_numeric(md24) != 0 && raw_load_i64(md24, 0) > 0
        num = raw_load_i32(md24, 8) ## i64
        den = raw_load_i64(md24, 0)
      else
        num = 24
        den = 1
    raw_store_u32(d, 112, num ## u32)
    raw_store_u32(d, 116, den ## u32)
    raw_store_u32(d, 124, __dec_siting_of(fd) ## u32)
    tr48 = stack_alloc(48)
    __qm_msg_ret_cmtimerange(t, wvalue_bits("timeRange"), tr48)
    vdur_s = __qm_cmtime_seconds(tr48 + 24)
    raw_store_u64(d, 128, ((vdur_s * (num ## f64) / (den ## f64) + ~0.5).floor ## i64) ## u64)
    spts = (((start_frame ## i128) * (den ## i128) * (ts ## i128)) / (num ## i128)) ## i64
    raw_store_u64(d, 136, spts ## u64)
    rd = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReader")), wvalue_bits("alloc")), wvalue_bits("initWithAsset:error:"), asset, 0)
    if rd == 0
      __dec_free(d)
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("cannot create AVAssetReader")) ## u64)
      return 0
    raw_store_u64(d, 8, rd ## u64)
    if start_frame > 0
      rr48 = stack_alloc(48)
      __qm_cmtime_make(rr48, spts, ts)
      __qm_cmtime_pos_inf(rr48 + 24)
      __qm_msg_pass_cmtimerange(rd, wvalue_bits("setTimeRange:"), rr48)
    out = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReaderTrackOutput")), wvalue_bits("alloc")), wvalue_bits("initWithTrack:outputSettings:"), t, 0)
    __qm_msg1(out, wvalue_bits("setAlwaysCopiesSampleData:"), 0)
    __qm_msg1(rd, wvalue_bits("addOutput:"), out)
    raw_store_u64(d, 16, out ## u64)
    if (__qm_msg0(rd, wvalue_bits("startReading")) & 0xFF) == 0
      __dec_free(d)
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("cannot start reading video track")) ## u64)
      return 0
    if __dec_session(d, fd) != 0
      raw_store_u64(err_out, 0, raw_load_u64(d, 248))
      __dec_free(d)
      return 0
  else
    if !__wv_is_array?(segs_wv)
      __dec_free(d)
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("no segments")) ## u64)
      return 0
    am = WArrayMetaView.at(__wv_arr_ptr(segs_wv))
    nseg = am$size ## i64
    if nseg <= 0
      __dec_free(d)
      raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("no segments")) ## u64)
      return 0
    sp_arr = calloc(nseg, 8)
    pb = stack_alloc(4096)
    i = 0
    while i < nseg
      __qm_str_copy(__qm_arr_at(segs_wv, i), pb, 4096)
      raw_store_u64(sp_arr, i * 8, strdup(pb) ## u64)
      i += 1
    raw_store_u64(d, 24, sp_arr ## u64)
    raw_store_u32(d, 32, nseg ## u32)
    s0 = __media_seg_load(raw_load_i64(sp_arr, 0), err_out)
    if s0 == 0
      __dec_free(d)
      return 0
    codec = (raw_load_u32(s0, 0) ## u64) & 0xFFFF_FFFF
    raw_store_u32(d, 100, raw_load_u32(s0, 4))
    raw_store_u32(d, 104, raw_load_u32(s0, 8))
    raw_store_u32(d, 112, raw_load_u32(s0, 12))
    raw_store_u32(d, 116, raw_load_u32(s0, 16))
    raw_store_u32(d, 144, codec ## u32)
    s0_fd = raw_load_i64(s0, 24)
    pix = pix_req
    if pix == 0
      pix = (codec == 0x6170636E || codec == 0x61706368 || codec == 0x61706373 || codec == 0x6170636F) ? 0x78343232 : 0x78343230
    elsif pix == 0x6E617476
      pix = s0_fd != 0 ? __dec_native_fmt(s0_fd) : 0x78343230
    raw_store_u32(d, 96, pix ## u32)
    raw_store_u32(d, 124, __dec_siting_of(s0_fd) ## u32)
    __media_seg_free(s0)
    raw_store_u64(d, 136, (start_frame > 0 ? start_frame : 0) ## u64)
    raw_store_u64(d, 128, (-1) ## u64)
  d

fn __dec_release_ready(d, limit_in, all) (i64, i64, i64) i64
  mu = raw_load_i64(d, 216)
  cv = __qm_cv()
  pthread_mutex_lock(mu)
  limit = limit_in
  nfly = raw_load_i32(d, 176) ## i64
  fly = raw_load_i64(d, 168)
  i = 0
  while i < nfly
    fp = raw_load_i64(fly, i * 16 + 8)
    if fp < limit
      limit = fp
    i += 1
  pend = raw_load_i64(d, 152)
  q = raw_load_i64(d, 192)
  qcap = raw_load_i32(d, 208) ## i64
  start_pts = raw_load_i64(d, 136)
  while raw_load_i32(d, 160) > 0 && (all != 0 || raw_load_i64(pend, 0) < limit)
    f_pts = raw_load_i64(pend, 0)
    f_pb = raw_load_i64(pend, 8)
    np = (raw_load_i32(d, 160) ## i64) - 1
    if np > 0
      memmove(pend, pend + 16, np * 16)
    raw_store_u32(d, 160, np ## u32)
    if f_pts < start_pts
      ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), f_pb)
      next
    qn = raw_load_i32(d, 204) ## i64
    qh = raw_load_i32(d, 200) ## i64
    if qn == qcap
      nqcap = qcap * 2
      nq = calloc(nqcap, 16)
      k = 0
      while k < qn
        raw_memcpy(nq + k * 16, q + ((qh + k) % qcap) * 16, 16)
        k += 1
      free(q)
      q = nq
      qcap = nqcap
      qh = 0
      raw_store_u64(d, 192, q ## u64)
      raw_store_u32(d, 208, qcap ## u32)
      raw_store_u32(d, 200, 0)
    slot = (qh + qn) % qcap
    raw_store_u64(q, slot * 16, f_pts ## u64)
    raw_store_u64(q, slot * 16 + 8, f_pb ## u64)
    qn += 1
    raw_store_u32(d, 204, qn ## u32)
    if qn > (raw_load_i32(d, 212) ## i64)
      raw_store_u32(d, 212, qn ## u32)
  pthread_mutex_unlock(mu)
  0

fn __dec_step_one_sample(d) (i64) i64
  cm = __qm_cm()
  vt = __qm_vt()
  segs = raw_load_i64(d, 24)
  mem_segs = raw_load_i64(d, 48)
  num = raw_load_i32(d, 112) ## i64
  den = raw_load_i32(d, 116) ## i64
  ts = raw_load_i32(d, 120) ## i64
  sb = 0
  dts = 0
  sample_pts = 0
  if segs == 0 && mem_segs == 0
    sb = __qm_msg0(raw_load_i64(d, 16), wvalue_bits("copyNextSampleBuffer"))
    if sb == 0
      if __qm_msg0(raw_load_i64(d, 8), wvalue_bits("status")) == 3 && raw_load_i64(d, 248) == 0
        raw_store_u64(d, 248, __qm_cstr(wvalue_bits("reading video failed")) ## u64)
    else
      t24 = stack_alloc(24)
      __qm_c_ret_cmtime(__qm_sym(cm, wvalue_bits("CMSampleBufferGetOutputDecodeTimeStamp")), sb, t24)
      if __qm_cmtime_is_valid(t24) == 0
        __qm_c_ret_cmtime(__qm_sym(cm, wvalue_bits("CMSampleBufferGetOutputPresentationTimeStamp")), sb, t24)
      codec = raw_load_u32(d, 144) ## u64
      reord = (codec == 0x6170636E || codec == 0x61706368 || codec == 0x61706373 || codec == 0x6170636F) ? 0 : 8
      margin = num > 0 ? ((((reord ## i128) * (den ## i128) * (ts ## i128)) / (num ## i128)) ## i64) : 0
      dts = __qm_cmtime_convert_val(t24, ts) - margin
      p24 = stack_alloc(24)
      __qm_c_ret_cmtime(__qm_sym(cm, wvalue_bits("CMSampleBufferGetOutputPresentationTimeStamp")), sb, p24)
      sample_pts = __qm_cmtime_convert_val(p24, ts)
  else
    while true
      seg = raw_load_i64(d, 56)
      seg_k = raw_load_i32(d, 40) ## i64
      if seg != 0 && seg_k < (raw_load_i32(seg, 32) ## i64)
        break
      if seg != 0
        raw_store_u64(d, 64, (raw_load_i64(d, 64) + (raw_load_i32(seg, 32) ## i64)) ## u64)
        cur_vt = raw_load_i64(d, 88)
        if cur_vt != 0
          ffi_call_i32_1(__qm_sym(vt, wvalue_bits("VTDecompressionSessionFinishDelayedFrames")), cur_vt)
          ffi_call_i32_1(__qm_sym(vt, wvalue_bits("VTDecompressionSessionWaitForAsynchronousFrames")), cur_vt)
        if mem_segs == 0
          __media_seg_free(seg)
        raw_store_u64(d, 56, 0)
        free(raw_load_i64(d, 72))
        raw_store_u64(d, 72, 0)
      start_pts = raw_load_i64(d, 136)
      if mem_segs != 0
        nms = raw_load_i32(d, 44) ## i64
        while (raw_load_i32(d, 36) ## i64) < nms && start_pts > raw_load_i64(d, 64)
          si = raw_load_i32(d, 36) ## i64
          ms = raw_load_i64(mem_segs, si * 8)
          sn = raw_load_i32(ms, 32) ## i64
          if sn <= 0 || raw_load_i64(d, 64) + sn > start_pts
            break
          raw_store_u64(d, 64, (raw_load_i64(d, 64) + sn) ## u64)
          raw_store_u32(d, 36, (si + 1) ## u32)
        si = raw_load_i32(d, 36) ## i64
        if si >= nms
          break
        raw_store_u64(d, 56, raw_load_u64(mem_segs, si * 8))
        raw_store_u32(d, 36, (si + 1) ## u32)
      else
        nseg = raw_load_i32(d, 32) ## i64
        shdr = stack_alloc(64)
        while (raw_load_i32(d, 36) ## i64) < nseg && start_pts > raw_load_i64(d, 64)
          si = raw_load_i32(d, 36) ## i64
          sfd = __qm_open(raw_load_i64(segs, si * 8), 0, 0)
          if sfd < 0 || read(sfd, shdr, 64) != 64 || memcmp(shdr, __qm_cstr(wvalue_bits("TWMS")), 4) != 0
            if sfd >= 0
              close(sfd)
            break
          close(sfd)
          sn = (__qm_get_le32(shdr, 32) ## u64) & 0xFFFF_FFFF
          if sn == 0 || raw_load_i64(d, 64) + (sn ## i64) > start_pts
            break
          raw_store_u64(d, 64, (raw_load_i64(d, 64) + (sn ## i64)) ## u64)
          raw_store_u32(d, 36, (si + 1) ## u32)
        si = raw_load_i32(d, 36) ## i64
        if si >= nseg
          break
        err_b = stack_alloc(8)
        ns = __media_seg_load(raw_load_i64(segs, si * 8), err_b)
        raw_store_u32(d, 36, (si + 1) ## u32)
        if ns == 0
          raw_store_u64(d, 248, raw_load_u64(err_b, 0))
          break
        raw_store_u64(d, 56, ns ## u64)
      seg = raw_load_i64(d, 56)
      raw_store_u32(d, 40, 0)
      sn = raw_load_i32(seg, 32) ## i64
      srt = malloc((sn > 0 ? sn : 1) * 4)
      s_arr = raw_load_i64(seg, 40)
      k = 0
      while k < sn
        raw_store_u32(srt, k * 4, raw_load_u32(s_arr, k * 24 + 12))
        k += 1
      k = 1
      while k < sn
        v = raw_load_i32(srt, k * 4)
        j = k - 1
        while j >= 0 && raw_load_i32(srt, j * 4) > v
          raw_store_u32(srt, (j + 1) * 4, raw_load_u32(srt, j * 4))
          j -= 1
        raw_store_u32(srt, (j + 1) * 4, v ## u32)
        k += 1
      raw_store_u64(d, 72, srt ## u64)
      if __dec_session(d, raw_load_i64(seg, 24)) != 0
        raw_store_u64(d, 56, 0)
        break
    seg = raw_load_i64(d, 56)
    if seg != 0 && raw_load_i64(d, 248) == 0
      sk = raw_load_i32(d, 40) ## i64
      xp = raw_load_i64(seg, 40) + sk * 24
      delay = (raw_load_u32(seg, 76) & 1) != 0 ? 4 : 0
      seg_base = raw_load_i64(d, 64)
      dts = seg_base + (raw_load_i32(raw_load_i64(d, 72), sk * 4) ## i64) - delay
      sample_pts = seg_base + (raw_load_i32(xp, 12) ## i64)
      raw_store_u32(d, 40, (sk + 1) ## u32)
      x_sz = (raw_load_u32(xp, 8) ## u64) ## i64
      knull = __qm_const_ptr(__qm_cf(), wvalue_bits("kCFAllocatorNull"))
      bb_box = stack_alloc(8)
      raw_store_u64(bb_box, 0, 0)
      if ffi_call_i32_9(__qm_sym(cm, wvalue_bits("CMBlockBufferCreateWithMemoryBlock")), 0, raw_load_i64(seg, 48) + raw_load_i64(xp, 0), x_sz, knull, 0, 0, x_sz, 0, bb_box) == 0
        bb = raw_load_i64(bb_box, 0)
        ti = stack_alloc(72)
        __qm_cmtime_make(ti, den, num)
        __qm_cmtime_make(ti + 24, sample_pts * den, num)
        __qm_cmtime_invalid(ti + 48)
        sz_b = stack_alloc(8)
        raw_store_u64(sz_b, 0, x_sz ## u64)
        sb_b = stack_alloc(8)
        raw_store_u64(sb_b, 0, 0)
        ffi_call_i32_9(__qm_sym(cm, wvalue_bits("CMSampleBufferCreateReady")), 0, bb, raw_load_i64(seg, 24), 1, 1, ti, 1, sz_b, sb_b)
        __qm_cfrelease(bb)
        sb = raw_load_i64(sb_b, 0)

  cur_vt = raw_load_i64(d, 88)
  if sb == 0 || raw_load_i64(d, 248) != 0
    if cur_vt != 0
      ffi_call_i32_1(__qm_sym(vt, wvalue_bits("VTDecompressionSessionFinishDelayedFrames")), cur_vt)
      ffi_call_i32_1(__qm_sym(vt, wvalue_bits("VTDecompressionSessionWaitForAsynchronousFrames")), cur_vt)
    if raw_load_i64(d, 248) == 0
      __dec_release_ready(d, 0, 1)
    raw_store_u32(d, 148, 1)
    __qm_cfrelease(sb)
    return 0

  nsamp = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetNumSamples")), sb)
  lim = nsamp > 0 ? (sample_pts < dts ? sample_pts : dts) : dts
  __dec_release_ready(d, lim, 0)
  if nsamp > 0
    mu = raw_load_i64(d, 216)
    pthread_mutex_lock(mu)
    id = raw_load_i64(d, 184) + 1
    raw_store_u64(d, 184, id ## u64)
    nfly = raw_load_i32(d, 176) ## i64
    cfly = raw_load_i32(d, 180) ## i64
    fly = raw_load_i64(d, 168)
    if nfly == cfly
      cfly = cfly > 0 ? cfly * 2 : 16
      fly = realloc(fly, cfly * 16)
      raw_store_u64(d, 168, fly ## u64)
      raw_store_u32(d, 180, cfly ## u32)
    raw_store_u64(fly, nfly * 16, id ## u64)
    raw_store_u64(fly, nfly * 16 + 8, sample_pts ## u64)
    raw_store_u32(d, 176, (nfly + 1) ## u32)
    pthread_mutex_unlock(mu)
    t0 = __qm_now_ns()
    info_b = stack_alloc(8)
    raw_store_u32(info_b, 0, 0)
    st = ffi_call_i32_5(__qm_sym(vt, wvalue_bits("VTDecompressionSessionDecodeFrame")), cur_vt, sb, 0, id, info_b)
    raw_store_u64(d, 240, (raw_load_i64(d, 240) + (__qm_now_ns() - t0)) ## u64)
    if st != 0 && raw_load_i64(d, 248) == 0
      raw_store_u64(d, 248, __qm_cstr(wvalue_bits("VideoToolbox could not decode a sample")) ## u64)
  __qm_cfrelease(sb)
  1

fn __dec_next(d, pb_out, frame_out, err_out) (i64, i64, i64, i64) i64
  if getenv(__qm_cstr(wvalue_bits("TUNGSTEN_MEDIA_TEST_STALL_DECODER"))) != 0
    raw_store_u64(err_out, 0, __qm_cstr(wvalue_bits("decoder timed out without a frame")) ## u64)
    return -1
  while raw_load_i32(d, 204) == 0 && raw_load_i32(d, 148) == 0 && raw_load_i64(d, 248) == 0
    pool = __qm_pool_push()
    __dec_step_one_sample(d)
    __qm_pool_pop(pool)
  if raw_load_i64(d, 248) != 0
    raw_store_u64(err_out, 0, raw_load_u64(d, 248))
    return -1
  qn = raw_load_i32(d, 204) ## i64
  if qn == 0
    return 0
  qh = raw_load_i32(d, 200) ## i64
  qcap = raw_load_i32(d, 208) ## i64
  q = raw_load_i64(d, 192)
  f_pts = raw_load_i64(q, qh * 16)
  f_pb = raw_load_i64(q, qh * 16 + 8)
  raw_store_u32(d, 200, ((qh + 1) % qcap) ## u32)
  raw_store_u32(d, 204, (qn - 1) ## u32)
  raw_store_u64(pb_out, 0, f_pb ## u64)
  if raw_load_i64(d, 24) != 0 || raw_load_i64(d, 48) != 0
    raw_store_u64(frame_out, 0, f_pts ## u64)
  else
    a = (f_pts ## i128) * ((raw_load_i32(d, 112) ## i64) ## i128)
    b = ((raw_load_i32(d, 120) ## i64) ## i128) * ((raw_load_i32(d, 116) ## i64) ## i128)
    fr = a < 0 ? -1 : (((a * 2 + b) / (2 * b)) ## i64)
    raw_store_u64(frame_out, 0, fr ## u64)
  raw_store_u64(d, 232, (raw_load_i64(d, 232) + 1) ## u64)
  1

# ADecH (32B): [0] d(ptr), [8] rgba(i32), [12] nv12(i32), [16] last(i64)
fn w_media_decoder_open(srcv, fmtv, optv) (i64, i64, i64) i64
  Tungsten.export!("w_media_decoder_open")
  __media_req_macos(wvalue_bits("w_media_decoder_open"))
  pool = __qm_pool_push()
  fmt = stack_alloc(16)
  __qm_str_copy(fmtv, fmt, 16)
  p010 = __qm_cstr_eq_wv_ci(fmt, wvalue_bits("p010")) != 0 ? 1 : 0
  p210 = __qm_cstr_eq_wv_ci(fmt, wvalue_bits("p210")) != 0 ? 1 : 0
  nv12 = (p010 != 0 || p210 != 0 || __qm_cstr_eq_wv_ci(fmt, wvalue_bits("nv12")) != 0 || __qm_cstr_eq_wv_ci(fmt, wvalue_bits("420v")) != 0) ? 1 : 0
  rgba = (raw_load_u8(fmt, 0) == 0 || __qm_cstr_eq_wv_ci(fmt, wvalue_bits("rgba")) != 0) ? 1 : 0
  if nv12 == 0 && rgba == 0 && __qm_cstr_eq_wv_ci(fmt, wvalue_bits("bgra")) == 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("VideoDecoder: format must be :rgba, :bgra, :nv12 or :p010/:p210"))
  start_f = __qm_int(__qm_arr_at(optv, 0), 0, wvalue_bits("start"))
  num = __qm_int(__qm_arr_at(optv, 1), 0, wvalue_bits("rate"))
  den = __qm_int(__qm_arr_at(optv, 2), 0, wvalue_bits("rate"))
  qcap = __qm_int(__qm_arr_at(optv, 4), 6, wvalue_bits("decode_ahead"))
  pix = p210 != 0 ? 0x78343232 : (p010 != 0 ? 0x78343230 : (nv12 != 0 ? 0x34323076 : 0x42475241)) # 'BGRA'
  err_box = stack_alloc(8)
  d = 0
  if __wv_is_array?(srcv)
    d = __dec_open_ex(0, srcv, num, den, pix, start_f, qcap, 0, err_box)
  else
    pb = stack_alloc(4096)
    if __qm_str_copy(srcv, pb, 4096) <= 0
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("VideoDecoder: source must be a path or an array of segment paths"))
    if __qm_access(pb, 4) != 0
      __qm_pool_pop(pool)
      w_raise(w_str_concat(wvalue_bits("VideoDecoder: cannot read "), w_string(pb)))
    d = __dec_open_ex(pb, 0, num, den, pix, start_f, qcap, 0, err_box)
  __qm_pool_pop(pool)
  if d == 0
    __media_raise2(wvalue_bits("VideoDecoder: "), raw_load_i64(err_box, 0))
  h = calloc(1, 32)
  raw_store_u64(h, 0, d ## u64)
  raw_store_u32(h, 8, rgba ## u32)
  raw_store_u32(h, 12, nv12 ## u32)
  raw_store_u64(h, 16, (-1) ## u64)
  __wv_int(__media_handle_new(h, 5))

fn w_media_decoder_read(hv, dstv, stridev) (i64, i64, i64) i64
  Tungsten.export!("w_media_decoder_read")
  __media_req_macos(wvalue_bits("w_media_decoder_read"))
  h = __media_handle_get(hv, 5, wvalue_bits("VideoDecoder#read"))
  d = raw_load_i64(h, 0)
  avail_box = stack_alloc(8)
  dst = __media_pixels(dstv, 0, avail_box, wvalue_bits("VideoDecoder#read"))
  avail = raw_load_i64(avail_box, 0)
  w = raw_load_i32(d, 100) ## i64
  hh = raw_load_i32(d, 104) ## i64
  pix = raw_load_u32(d, 96) ## u64
  bps = (pix == 0x42475241 || pix == 0x34323076) ? 1 : 2
  vsub = __dec_vsub(d)
  cw = ((w + 1) / 2) * 2 * bps
  ch = (hh + vsub - 1) / vsub
  nv12 = raw_load_i32(h, 12) ## i64
  row = nv12 != 0 ? cw : (w * 4)
  stride_f = __qm_num_or(stridev, row ## f64, wvalue_bits("stride"))
  rows = hh + (nv12 != 0 ? ch : 0)
  ds = stride_f ## i64
  if stride_f < (row ## f64) || stride_f != (ds ## f64) || (nv12 != 0 && bps == 2 && (ds & 1) != 0)
    w_raise(wvalue_bits("VideoDecoder#read: invalid plane stride"))
  need = ds * (rows - 1) + row
  if avail >= 0 && avail < need
    w_raise(wvalue_bits("VideoDecoder#read: buffer too short for frame"))
  pb_box = stack_alloc(8)
  fr_box = stack_alloc(8)
  err_box = stack_alloc(8)
  rc = __dec_next(d, pb_box, fr_box, err_box)
  if rc < 0
    __media_raise2(wvalue_bits("VideoDecoder#read: "), raw_load_i64(err_box, 0))
  if rc == 0
    return 0
  pb = raw_load_i64(pb_box, 0)
  cv = __qm_cv()
  ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), pb, 1)
  if nv12 != 0
    yp = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pb, 0)
    cp = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pb, 1)
    ys = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, 0)
    cs = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, 1)
    y = 0
    while y < hh
      raw_memcpy(dst + y * ds, yp + y * ys, w * bps)
      y += 1
    y = 0
    while y < ch
      raw_memcpy(dst + hh * ds + y * ds, cp + y * cs, cw)
      y += 1
  else
    p = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddress")), pb)
    ps = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRow")), pb)
    rgba = raw_load_i32(h, 8) ## i64
    y = 0
    while y < hh
      sp = p + y * ps
      dp = dst + y * ds
      if rgba != 0
        x = 0
        while x < w
          raw_store_u8(dp, x * 4, raw_load_u8(sp, x * 4 + 2))
          raw_store_u8(dp, x * 4 + 1, raw_load_u8(sp, x * 4 + 1))
          raw_store_u8(dp, x * 4 + 2, raw_load_u8(sp, x * 4))
          raw_store_u8(dp, x * 4 + 3, raw_load_u8(sp, x * 4 + 3))
          x += 1
      else
        raw_memcpy(dp, sp, w * 4)
      y += 1
  ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pb, 1)
  ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), pb)
  fr = raw_load_i64(fr_box, 0)
  raw_store_u64(h, 16, fr ## u64)
  __wv_int(fr)

# The next frame without a copy: [video surface, frame index], or nil at the end.
fn w_media_decoder_surface(hv) (i64) i64
  Tungsten.export!("w_media_decoder_surface")
  __media_req_macos(wvalue_bits("w_media_decoder_surface"))
  h = __media_handle_get(hv, 5, wvalue_bits("VideoDecoder#read_surface"))
  pb_box = stack_alloc(8)
  fr_box = stack_alloc(8)
  err_box = stack_alloc(8)
  rc = __dec_next(raw_load_i64(h, 0), pb_box, fr_box, err_box)
  if rc < 0
    __media_raise2(wvalue_bits("VideoDecoder#read_surface: "), raw_load_i64(err_box, 0))
  if rc == 0
    return 0
  raw_store_u64(h, 16, raw_load_u64(fr_box, 0))
  __qm_pair_wv(__wv_int(__media_handle_new(raw_load_i64(pb_box, 0), 14)), __wv_int(raw_load_i64(fr_box, 0)))

fn w_media_decoder_info(hv, keyv) (i64, i64) i64
  Tungsten.export!("w_media_decoder_info")
  __media_req_macos(wvalue_bits("w_media_decoder_info"))
  h = __media_handle_get(hv, 5, wvalue_bits("VideoDecoder#info"))
  d = raw_load_i64(h, 0)
  kb = stack_alloc(32)
  __qm_str_copy(keyv, kb, 32)
  if strcmp(kb, __qm_cstr(wvalue_bits("cancel"))) == 0
    if raw_load_i64(d, 248) == 0
      raw_store_u64(d, 248, __qm_cstr(wvalue_bits("decoder cancelled")) ## u64)
    return 2
  if strcmp(kb, __qm_cstr(wvalue_bits("width"))) == 0
    return __wv_int(raw_load_i32(d, 100) ## i64)
  if strcmp(kb, __qm_cstr(wvalue_bits("height"))) == 0
    return __wv_int(raw_load_i32(d, 104) ## i64)
  if strcmp(kb, __qm_cstr(wvalue_bits("frames"))) == 0
    fh = raw_load_i64(d, 128)
    return fh >= 0 ? __wv_int(fh) : 0
  if strcmp(kb, __qm_cstr(wvalue_bits("delivered"))) == 0
    return __wv_int(raw_load_i64(d, 232))
  if strcmp(kb, __qm_cstr(wvalue_bits("decode_s"))) == 0
    return __wv_float((raw_load_i64(d, 240) ## f64) / ~1.0e9)
  if strcmp(kb, __qm_cstr(wvalue_bits("codec"))) == 0
    return __qm_fourcc_wv(raw_load_u32(d, 144) ## i64)
  if strcmp(kb, __qm_cstr(wvalue_bits("rate"))) == 0
    return __qm_pair_wv(__wv_int(raw_load_i32(d, 112) ## i64), __wv_int(raw_load_i32(d, 116) ## i64))
  w_raise(w_str_concat(wvalue_bits("VideoDecoder#info: unknown key '"), w_str_concat(w_string(kb), wvalue_bits("'"))))
  0

fn w_media_decoder_close(hv) (i64) i64
  Tungsten.export!("w_media_decoder_close")
  __media_req_macos(wvalue_bits("w_media_decoder_close"))
  h = __media_handle_peek(hv, 5)
  if h == 0
    return 1
  __media_handle_drop(hv, 5)
  __dec_free(raw_load_i64(h, 0))
  free(h)
  2

# ---- Transcode (w_media_runtime_identity, w_media_source_hash, w_media_transcode_*) ----

fn w_media_runtime_identity() () i64
  Tungsten.export!("w_media_runtime_identity")
  __media_req_macos(wvalue_bits("w_media_runtime_identity"))
  lsys = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
  sc = lsys != 0 ? dlsym(lsys, __qm_cstr(wvalue_bits("sysctlbyname"))) : 0
  model = stack_alloc(128)
  osv = stack_alloc(128)
  raw_memset(model, 0, 128)
  raw_memset(osv, 0, 128)
  sz_b = stack_alloc(8)
  if sc != 0
    raw_store_u64(sz_b, 0, 120)
    ffi_call_i32_5(sc, __qm_cstr(wvalue_bits("hw.model")), model, sz_b, 0, 0)
    raw_store_u64(sz_b, 0, 120)
    ffi_call_i32_5(sc, __qm_cstr(wvalue_bits("kern.osversion")), osv, sz_b, 0, 0)
  ctx = stack_alloc(112)
  __qm_sha256_init(ctx)
  tag = __qm_cstr(wvalue_bits("tungsten-native-media-v2|"))
  __qm_sha256_update(ctx, tag, strlen(tag))
  __qm_sha256_update(ctx, model, strlen(model))
  __qm_sha256_update(ctx, osv, strlen(osv))
  hex = stack_alloc(72)
  __qm_sha256_final_hex(ctx, hex)
  w_string(hex)

fn w_media_source_hash(srcv) (i64) i64
  Tungsten.export!("w_media_source_hash")
  __media_req_macos(wvalue_bits("w_media_source_hash"))
  pb = stack_alloc(4096)
  hex = stack_alloc(72)
  if __qm_str_copy(srcv, pb, 4096) <= 0 || __qm_file_sha256(pb, hex) != 0
    w_raise(wvalue_bits("Transcode: cannot hash source"))
  w_string(hex)

fn __trans_spec_get(spec, key_wv) (i64, i64) i64
  if !__wv_is_array?(spec)
    return 0
  am = WArrayMetaView.at(__wv_arr_ptr(spec))
  n = am$size ## i64
  kb = stack_alloc(64)
  want = __qm_cstr(key_wv)
  i = 0
  while i < n
    p = __qm_arr_at(spec, i)
    if __wv_is_array?(p)
      if __qm_str_copy(__qm_arr_at(p, 0), kb, 64) >= 0 && strcmp(kb, want) == 0
        return __qm_arr_at(p, 1)
    i += 1
  0

fn __trans_plane_copy(src, sstride, dst, dstride, nsamples, rows, in_bits, out_bits) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  if in_bits > 8
    if out_bits == 10
      y = 0
      while y < rows
        sr = src + y * sstride
        dr = dst + y * dstride
        x = 0
        while x < nsamples
          raw_store_u16(dr, x * 2, raw_load_u16(sr, x * 2) & 0xFFC0)
          x += 1
        y += 1
      return 0
    y = 0
    while y < rows
      sr = src + y * sstride
      dr = dst + y * dstride
      x = 0
      while x < nsamples
        v = (((raw_load_u16(sr, x * 2) >> 6) ## i64) + 2) >> 2
        raw_store_u8(dr, x, (v > 255 ? 255 : v) ## u8)
        x += 1
      y += 1
    return 0
  if out_bits <= 8
    y = 0
    while y < rows
      raw_memcpy(dst + y * dstride, src + y * sstride, nsamples)
      y += 1
    return 0
  y = 0
  while y < rows
    sr = src + y * sstride
    dr = dst + y * dstride
    x = 0
    while x < nsamples
      raw_store_u16(dr, x * 2, ((raw_load_u8(sr, x) ## u16) << 8))
      x += 1
    y += 1
  0

fn __trans_test_barrier(pt_wv) (i64) i64
  chosen = getenv(__qm_cstr(wvalue_bits("TUNGSTEN_MEDIA_TEST_BARRIER")))
  marker = getenv(__qm_cstr(wvalue_bits("TUNGSTEN_MEDIA_TEST_MARKER")))
  pt = __qm_cstr(pt_wv)
  if chosen == 0 || marker == 0 || strcmp(chosen, pt) != 0
    return 0
  fd = __qm_open(marker, 0x0601, 0o600)
  if fd < 0
    return 0
  write(fd, pt, strlen(pt))
  __qm_fsync(fd)
  close(fd)
  i = 0
  while i < 6000 && __qm_access(marker, 0) == 0
    __qm_usleep(10000)
    i += 1
  0

# ATrans (21504 bytes):
#   [0..4096] resume, [4096..8192] cancel_file, [8192..12288] source_path,
#   [12288..16384] audio_path, [16384..20480] dst_path,
#   [20480..20520] source_sig(40B), [20520..20560] audio_sig(40B),
#   [20560] cache_fd(i32), [20564] resume_dir_fd(i32), [20568] cached_segs(i32),
#   [20572] next_ckpt(i32), [20576] resumed(i64), [20584] disk_reserve(i64),
#   [20592] source_checked(i32), [20596] audio_checked(i32), [20600] queue_segs(i32),
#   [20604] peak_segs(i32), [20608] dec(ptr), [20616] enc(ptr), [20624] mux(ptr),
#   [20632] via_rgb(i32), [20636] planned(i32), [20640] y_copy(i32), [20644] c_copy(i32),
#   [20648] out_bits(i32), [20652] in_bits(i32), [20656] backend(i32), [20660] used(i32),
#   [20664] rgb(ptr), [20672] rgb_len(i64), [20680] w(i32), [20684] h(i32),
#   [20688] sw(i32), [20692] sh(i32), [20696] gop(i32), [20700] nq(i32),
#   [20704] start(i64), [20712] total(i64), [20720] done(i64), [20728] dups(i64),
#   [20736] drops(i64), [20744] prev_pb(ptr), [20752..20784] q[4](ptr),
#   [20784] seg_frames(i64), [20792] t0(i64), [20800] scale_ns(i64),
#   [20808] wait_ns(i64), [20816] mux_ns(i64), [20824] finished(i32),
#   [20832..21024] py(192B), [21024..21216] pc(192B), [21216..21408] prgb(192B)

fn __trans_cache_path(t, idx, out_cstr, ext_wv) (i64, i64, i64, i64) i64
  rl = strlen(t)
  raw_memcpy(out_cstr, t, rl)
  raw_store_u8(out_cstr, rl, 47) # '/'
  __qm_pad8_dec(idx, out_cstr + rl + 1)
  raw_store_u8(out_cstr, rl + 9, 46) # '.'
  ext = __qm_cstr(ext_wv)
  raw_memcpy(out_cstr + rl + 10, ext, strlen(ext) + 1)
  0

fn __trans_free(t) (i64) i64
  if t == 0
    return 0
  __dec_free(raw_load_i64(t, 20608))
  prev = raw_load_i64(t, 20744)
  if prev != 0
    ffi_call_1(__qm_sym(__qm_cv(), wvalue_bits("CVBufferRelease")), prev)
  nq = raw_load_i32(t, 20700) ## i64
  i = 0
  while i < nq
    __media_seg_free(raw_load_i64(t, 20752 + i * 8))
    i += 1
  __media_enc_free(raw_load_i64(t, 20616))
  mux = raw_load_i64(t, 20624)
  if mux != 0
    tmp_sv = stack_alloc(4200)
    raw_memcpy(tmp_sv, mux + 4096, 4200)
    __mux_free(mux)
    if raw_load_i32(t, 20824) == 0
      unlink(t + 16384)
      unlink(tmp_sv)
  if raw_load_i32(t, 20636) != 0
    if raw_load_i32(t, 20632) != 0
      __media_scale_free(t + 21216)
    else
      __media_scale_free(t + 20832)
      __media_scale_free(t + 21024)
  rfd = raw_load_i32(t, 20564) ## i64
  cfd = raw_load_i32(t, 20560) ## i64
  if rfd >= 0
    close(rfd)
  if cfd >= 0
    close(cfd)
  free(raw_load_i64(t, 20664))
  free(t)
  0

fn __trans_check_inputs(t) (i64) i64
  res_b = raw_load_i64(t, 20584)
  if res_b > 0
    dir_b = stack_alloc(4096)
    raw_memcpy(dir_b, t + 16384, strlen(t + 16384) + 1)
    sl = strrchr(dir_b, 47)
    if sl != 0
      raw_store_u8(sl, sl == dir_b ? 1 : 0, 0)
    else
      raw_store_u8(dir_b, 0, 46)
      raw_store_u8(dir_b, 1, 0)
    if __qm_free_disk_bytes(dir_b) < res_b
      w_raise(wvalue_bits("Transcode: configured free-disk reserve reached; delivery preserved"))
  cur = stack_alloc(40)
  changed = 0
  if raw_load_i32(t, 20592) != 0
    if __qm_stat_sig(t + 8192, cur) != 0 || memcmp(cur, t + 20480, 40) != 0
      changed = 1
  if raw_load_i32(t, 20596) != 0
    if __qm_stat_sig(t + 12288, cur) != 0 || memcmp(cur, t + 20520, 40) != 0
      changed = 1
  if changed == 0
    return 0
  if raw_load_u8(t, 0) != 0
    nck = raw_load_i32(t, 20572) ## i64
    mp = stack_alloc(4200)
    i = 0
    while i < nck
      __trans_cache_path(t, i, mp, wvalue_bits("sha256"))
      unlink(mp)
      i += 1
  w_raise(wvalue_bits("Transcode: source changed during the job; checkpoints invalidated"))
  0

fn __trans_cache_scan(t) (i64) i64
  p_twms = stack_alloc(4200)
  p_sha = stack_alloc(4200)
  want = stack_alloc(80)
  got = stack_alloc(80)
  err_b = stack_alloc(8)
  total = raw_load_i64(t, 20712)
  gop = raw_load_i32(t, 20696) ## i64
  while raw_load_i64(t, 20576) < total
    idx = raw_load_i32(t, 20568) ## i64
    __trans_cache_path(t, idx, p_twms, wvalue_bits("twms"))
    __trans_cache_path(t, idx, p_sha, wvalue_bits("sha256"))
    fd = __qm_open(p_sha, 0, 0)
    if fd < 0
      break
    raw_memset(want, 0, 80)
    nr = read(fd, want, 64)
    close(fd)
    if nr != 64 || __qm_file_sha256(p_twms, got) != 0 || memcmp(want, got, 64) != 0
      break
    seg = __media_seg_load(p_twms, err_b)
    if seg == 0
      break
    exp = total - raw_load_i64(t, 20576)
    if exp > gop
      exp = gop
    sn = raw_load_i32(seg, 32) ## i64
    ok = (sn == exp && sn > 0 && raw_load_u8(raw_load_i64(seg, 40), 20) != 0) ? 1 : 0
    __media_seg_free(seg)
    if ok == 0
      break
    raw_store_u64(t, 20576, (raw_load_i64(t, 20576) + exp) ## u64)
    raw_store_u32(t, 20568, (idx + 1) ## u32)
  raw_store_u64(t, 20720, raw_load_u64(t, 20576))
  raw_store_u32(t, 20572, raw_load_u32(t, 20568))
  0

fn __trans_cache_save(t, seg) (i64, i64) i64
  __trans_check_inputs(t)
  if raw_load_u8(t, 0) == 0
    return 0
  p_twms = stack_alloc(4200)
  p_sha = stack_alloc(4200)
  p_tmp = stack_alloc(4220)
  hex = stack_alloc(72)
  err_b = stack_alloc(8)
  idx = raw_load_i32(t, 20572) ## i64
  __trans_cache_path(t, idx, p_twms, wvalue_bits("twms"))
  __trans_cache_path(t, idx, p_sha, wvalue_bits("sha256"))
  if __media_seg_save_hashed(seg, p_twms, hex, err_b) != 0
    __media_raise2(wvalue_bits("Transcode: checkpoint: "), raw_load_i64(err_b, 0))
  __trans_test_barrier(wvalue_bits("segment-synced"))
  sl = strlen(p_sha)
  raw_memcpy(p_tmp, p_sha, sl)
  raw_memcpy(p_tmp + sl, __qm_cstr(wvalue_bits(".part")), 6)
  raw_store_u8(hex, 64, 10) # '\n'
  fd = __qm_open(p_tmp, 0x0601, 0o600)
  if fd < 0
    w_raise(wvalue_bits("Transcode: cannot write checkpoint digest"))
  ok = (write(fd, hex, 65) == 65 && __qm_fsync(fd) == 0) ? 1 : 0
  if close(fd) != 0
    ok = 0
  if ok == 0 || rename(p_tmp, p_sha) != 0
    unlink(p_tmp)
    w_raise(wvalue_bits("Transcode: checkpoint digest commit failed"))
  rfd = raw_load_i32(t, 20564) ## i64
  if rfd >= 0
    __qm_fsync(rfd)
  raw_store_u32(t, 20572, (idx + 1) ## u32)
  __trans_test_barrier(wvalue_bits("digest-committed"))
  0

fn __trans_flush_one(t) (i64) i64
  s = raw_load_i64(t, 20752)
  err_b = stack_alloc(8)
  a = __qm_now_ns()
  if __media_seg_finish(s, err_b) != 0
    __media_raise2(wvalue_bits("Transcode: "), raw_load_i64(err_b, 0))
  __trans_cache_save(t, s)
  b = __qm_now_ns()
  raw_store_u64(t, 20808, (raw_load_i64(t, 20808) + (b - a)) ## u64)
  __mux_append_seg(raw_load_i64(t, 20624), s)
  raw_store_u64(t, 20816, (raw_load_i64(t, 20816) + (__qm_now_ns() - b)) ## u64)
  nq = (raw_load_i32(t, 20700) ## i64) - 1
  if nq > 0
    memmove(t + 20752, t + 20760, nq * 8)
  raw_store_u32(t, 20700, nq ## u32)
  __media_seg_free(s)
  0

fn __trans_encode_one(t, src_pb) (i64, i64) i64
  cv = __qm_cv()
  t0 = __qm_now_ns()
  sw = raw_load_i32(t, 20688) ## i64
  sh = raw_load_i32(t, 20692) ## i64
  if ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetWidth")), src_pb) != sw || ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeight")), src_pb) != sh
    w_raise(wvalue_bits("Transcode: frame dimensions changed mid-stream"))
  enc = raw_load_i64(t, 20616)
  w = raw_load_i32(t, 20680) ## i64
  h = raw_load_i32(t, 20684) ## i64
  err_b = stack_alloc(8)
  ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), src_pb, 1)
  if raw_load_i32(t, 20632) != 0
    p = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddress")), src_pb)
    ps = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRow")), src_pb)
    rgb = raw_load_i64(t, 20664)
    rgb_len = raw_load_i64(t, 20672)
    b = __media_scale_run(t + 21216, raw_load_i32(t, 20656) ## i64, p, ps, ps * sh, rgb, w * 4, rgb_len, err_b)
    ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), src_pb, 1)
    if b < 0
      __media_raise2(wvalue_bits("Transcode: scaling: "), raw_load_i64(err_b, 0))
    raw_store_u32(t, 20660, b ## u32)
    raw_store_u64(t, 20800, (raw_load_i64(t, 20800) + (__qm_now_ns() - t0)) ## u64)
    if __media_enc_encode_rgb(enc, rgb, w * 4) != 0
      w_raise(wvalue_bits("Transcode: VideoToolbox could not encode frame"))
  else
    out_pb = __media_enc_buffer(enc)
    if out_pb == 0
      ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), src_pb, 1)
      w_raise(wvalue_bits("Transcode: no pixel buffer from encoder"))
    ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), out_pb, 0)
    sy = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), src_pb, 0)
    sc = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), src_pb, 1)
    sys = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), src_pb, 0)
    scs = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), src_pb, 1)
    dy = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), out_pb, 0)
    dc = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), out_pb, 1)
    dys = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), out_pb, 0)
    dcs = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), out_pb, 1)
    syl = sys * ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeightOfPlane")), src_pb, 0)
    scl = scs * ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeightOfPlane")), src_pb, 1)
    dyl = dys * ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeightOfPlane")), out_pb, 0)
    dcl = dcs * ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeightOfPlane")), out_pb, 1)
    req_be = raw_load_i32(t, 20656) ## i64
    be = req_be == 0 ? __media_scale_default_backend() : req_be
    in_bits = raw_load_i32(t, 20652) ## i64
    out_bits = raw_load_i32(t, 20648) ## i64
    b1 = be
    b2 = be
    if raw_load_i32(t, 20640) != 0 && raw_load_i32(t, 20644) != 0 && !(req_be == 3 && __media_metal_available() == 0)
      __trans_plane_copy(sy, sys, dy, dys, w, h, in_bits, out_bits)
      __trans_plane_copy(sc, scs, dc, dcs, (raw_load_i32(t + 21024, 20) ## i64) * 2, raw_load_i32(t + 21024, 24) ## i64, in_bits, out_bits)
    elsif raw_load_i32(t, 20640) != 0 && !(req_be == 3 && __media_metal_available() == 0)
      __trans_plane_copy(sy, sys, dy, dys, w, h, in_bits, out_bits)
      b2 = __media_scale_run(t + 21024, req_be, sc, scs, scl, dc, dcs, dcl, err_b)
      b1 = b2
    else
      b1 = __media_scale_run(t + 20832, req_be, sy, sys, syl, dy, dys, dyl, err_b)
      b2 = b1 < 0 ? b1 : __media_scale_run(t + 21024, req_be, sc, scs, scl, dc, dcs, dcl, err_b)
    ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), out_pb, 0)
    ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), src_pb, 1)
    if b2 < 0
      ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferRelease")), out_pb)
      __media_raise2(wvalue_bits("Transcode: scaling: "), raw_load_i64(err_b, 0))
    raw_store_u32(t, 20660, b1 ## u32)
    raw_store_u64(t, 20800, (raw_load_i64(t, 20800) + (__qm_now_ns() - t0)) ## u64)
    if __media_enc_submit(enc, out_pb) != 0
      w_raise(wvalue_bits("Transcode: VideoToolbox could not encode frame"))
  done = raw_load_i64(t, 20720) + 1
  raw_store_u64(t, 20720, done ## u64)
  sf = raw_load_i64(t, 20784) + 1
  raw_store_u64(t, 20784, sf ## u64)
  if sf == (raw_load_i32(t, 20696) ## i64)
    s = __media_enc_cut(enc)
    raw_store_u64(t, 20784, 0)
    if s != 0
      nq = raw_load_i32(t, 20700) ## i64
      raw_store_u64(t, 20752 + nq * 8, s ## u64)
      nq += 1
      raw_store_u32(t, 20700, nq ## u32)
      if nq > (raw_load_i32(t, 20604) ## i64)
        raw_store_u32(t, 20604, nq ## u32)
      if nq >= (raw_load_i32(t, 20600) ## i64)
        __trans_flush_one(t)
  0

fn w_media_transcode_new(spec) (i64) i64
  Tungsten.export!("w_media_transcode_new")
  __media_req_macos(wvalue_bits("w_media_transcode_new"))
  pool = __qm_pool_push()
  nch_b = stack_alloc(4)
  ch = __chapters_from_wv(__trans_spec_get(spec, wvalue_bits("chapters")), nch_b, wvalue_bits("Transcode"))
  nch = raw_load_i32(nch_b, 0) ## i64
  t = calloc(1, 21504)
  raw_store_u32(t, 20560, (-1) ## u32)
  raw_store_u32(t, 20564, (-1) ## u32)
  res_f = __qm_num_or(__trans_spec_get(spec, wvalue_bits("disk_reserve_bytes")), ~0.0, wvalue_bits("disk_reserve_bytes"))
  if res_f < ~0.0 || res_f > ~1.0e18
    __chapters_free(ch, nch)
    __trans_free(t)
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("Transcode: invalid disk reserve"))
  raw_store_u64(t, 20584, (res_f ## i64) ## u64)
  __qm_str_copy(__trans_spec_get(spec, wvalue_bits("cancel_file")), t + 4096, 4096)
  raw_store_u64(t, 20792, __qm_now_ns() ## u64)
  qcap = __qm_int(__trans_spec_get(spec, wvalue_bits("decode_ahead")), 6, wvalue_bits("decode_ahead"))
  qsegs = __qm_int(__trans_spec_get(spec, wvalue_bits("segments_ahead")), 3, wvalue_bits("segments_ahead"))
  if qsegs < 1 || qsegs > 3
    __chapters_free(ch, nch)
    __trans_free(t)
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("Transcode: segments_ahead must be in 1..3"))
  raw_store_u32(t, 20600, qsegs ## u32)
  if __qm_str_copy(__trans_spec_get(spec, wvalue_bits("dst")), t + 16384, 4096) <= 0
    __chapters_free(ch, nch)
    __trans_free(t)
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("Transcode: dst must be a path"))
  ratev = __trans_spec_get(spec, wvalue_bits("rate"))
  num = __qm_int(__qm_arr_at(ratev, 0), 0, wvalue_bits("rate"))
  den = __qm_int(__qm_arr_at(ratev, 1), 0, wvalue_bits("rate"))
  if num <= 0 || den <= 0
    __chapters_free(ch, nch)
    __trans_free(t)
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("Transcode: rate must be \[num, den]"))
  start_f = __qm_int(__trans_spec_get(spec, wvalue_bits("start")), 0, wvalue_bits("start"))
  total_f = __qm_int(__trans_spec_get(spec, wvalue_bits("frames")), 0, wvalue_bits("frames"))
  if total_f <= 0
    __chapters_free(ch, nch)
    __trans_free(t)
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("Transcode: frames must be positive"))
  gop = __qm_int(__trans_spec_get(spec, wvalue_bits("gop")), 48, wvalue_bits("gop"))
  if gop < 1
    gop = 1
  raw_store_u64(t, 20704, start_f ## u64)
  raw_store_u64(t, 20712, total_f ## u64)
  raw_store_u32(t, 20696, gop ## u32)
  __qm_str_copy(__trans_spec_get(spec, wvalue_bits("resume_dir")), t, 4096)
  if raw_load_u8(t, 0) != 0
    lpath = stack_alloc(4200)
    rl = strlen(t)
    raw_memcpy(lpath, t, rl)
    raw_memcpy(lpath + rl, __qm_cstr(wvalue_bits("/.lock")), 7)
    cfd = __qm_open(lpath, 0x0202, 0o600) # O_CREAT|O_RDWR on Darwin = 0x0202
    raw_store_u32(t, 20560, cfd ## u32)
    if cfd < 0 || __qm_flock(cfd, 6) != 0 # LOCK_EX|LOCK_NB = 2|4 = 6
      __chapters_free(ch, nch)
      __trans_free(t)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("Transcode: resume cache is busy or inaccessible"))
    rfd = __qm_open(t, 0, 0)
    raw_store_u32(t, 20564, rfd ## u32)
    if rfd < 0
      __chapters_free(ch, nch)
      __trans_free(t)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("Transcode: resume cache directory is inaccessible"))
    __trans_cache_scan(t)

  via_b = stack_alloc(32)
  __qm_str_copy(__trans_spec_get(spec, wvalue_bits("via")), via_b, 32)
  via_rgb = (__qm_cstr_eq_wv_ci(via_b, wvalue_bits("rgb")) != 0 || __qm_cstr_eq_wv_ci(via_b, wvalue_bits("rgba")) != 0) ? 1 : 0
  raw_store_u32(t, 20632, via_rgb ## u32)
  pix = via_rgb != 0 ? 0x42475241 : 0x6E617476
  srcv = __trans_spec_get(spec, wvalue_bits("src"))
  err_b = stack_alloc(8)
  resumed = raw_load_i64(t, 20576)
  dec = 0
  if __wv_is_array?(srcv)
    dec = __dec_open_ex(0, srcv, num, den, pix, start_f + resumed, qcap, 0, err_b)
  else
    if __qm_str_copy(srcv, t + 8192, 4096) <= 0 || __qm_access(t + 8192, 4) != 0
      __chapters_free(ch, nch)
      __trans_free(t)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("Transcode: cannot read source"))
    s0 = stack_alloc(40)
    exp_h = stack_alloc(72)
    act_h = stack_alloc(72)
    __qm_str_copy(__trans_spec_get(spec, wvalue_bits("source_hash")), exp_h, 72)
    src_ver = __qm_truthy(__trans_spec_get(spec, wvalue_bits("source_verified")))
    if __qm_stat_sig(t + 8192, s0) != 0 || (raw_load_u8(exp_h, 0) != 0 && src_ver == 0 && (__qm_file_sha256(t + 8192, act_h) != 0 || strcmp(exp_h, act_h) != 0)) || __qm_stat_sig(t + 8192, t + 20480) != 0 || memcmp(s0, t + 20480, 40) != 0
      __chapters_free(ch, nch)
      __trans_free(t)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("Transcode: source changed before decoding"))
    raw_store_u32(t, 20592, 1)
    dec = __dec_open_ex(t + 8192, 0, num, den, pix, start_f + resumed, qcap, 0, err_b)
  if dec == 0
    __chapters_free(ch, nch)
    __trans_free(t)
    __qm_pool_pop(pool)
    __media_raise2(wvalue_bits("Transcode: "), raw_load_i64(err_b, 0))
  raw_store_u64(t, 20608, dec ## u64)

  sw = raw_load_i32(dec, 100) ## i64
  sh = raw_load_i32(dec, 104) ## i64
  w = __qm_int(__trans_spec_get(spec, wvalue_bits("width")), sw, wvalue_bits("width"))
  h = __qm_int(__trans_spec_get(spec, wvalue_bits("height")), sh, wvalue_bits("height"))
  raw_store_u32(t, 20688, sw ## u32)
  raw_store_u32(t, 20692, sh ## u32)
  raw_store_u32(t, 20680, w ## u32)
  raw_store_u32(t, 20684, h ## u32)

  codec_s = stack_alloc(32)
  level_s = stack_alloc(16)
  filt_s = stack_alloc(32)
  bk_s = stack_alloc(32)
  fmt_s = stack_alloc(16)
  ac_s = stack_alloc(16)
  __qm_str_copy(__trans_spec_get(spec, wvalue_bits("codec")), codec_s, 32)
  __qm_str_copy(__trans_spec_get(spec, wvalue_bits("level")), level_s, 16)
  __qm_str_copy(__trans_spec_get(spec, wvalue_bits("filter")), filt_s, 32)
  __qm_str_copy(__trans_spec_get(spec, wvalue_bits("scale_backend")), bk_s, 32)
  filt = __media_filter_id(filt_s)
  be = __media_backend_id(bk_s)
  if filt < 0 || be < 0
    __chapters_free(ch, nch)
    __trans_free(t)
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("Transcode: unknown filter or scale backend"))
  raw_store_u32(t, 20656, be ## u32)
  reord_v = __trans_spec_get(spec, wvalue_bits("reorder"))
  reord = reord_v == 0 ? 1 : __qm_truthy(reord_v)
  spd = __qm_truthy(__trans_spec_get(spec, wvalue_bits("speed")))
  enc = __media_enc_open(raw_load_u8(codec_s, 0) != 0 ? codec_s : __qm_cstr(wvalue_bits("h264")), w, h, num, den, __qm_num_or(__trans_spec_get(spec, wvalue_bits("quality")), -~1.0, wvalue_bits("quality")), __qm_int(__trans_spec_get(spec, wvalue_bits("bitrate")), 0, wvalue_bits("bitrate")), gop, __qm_cstr(via_rgb != 0 ? wvalue_bits("bgra") : wvalue_bits("rgba")), __qm_cstr(wvalue_bits("left")), reord, spd, level_s, err_b)
  if enc == 0
    __chapters_free(ch, nch)
    __trans_free(t)
    __qm_pool_pop(pool)
    __media_raise2(wvalue_bits("Transcode: "), raw_load_i64(err_b, 0))
  raw_store_u64(t, 20616, enc ## u64)

  crop = stack_alloc(32)
  raw_store_f64(crop, 0, ~0.0)
  raw_store_f64(crop, 8, ~0.0)
  raw_store_f64(crop, 16, sw ## f64)
  raw_store_f64(crop, 24, sh ## f64)
  rect = stack_alloc(16)
  raw_store_u32(rect, 0, 0)
  raw_store_u32(rect, 4, 0)
  raw_store_u32(rect, 8, w ## u32)
  raw_store_u32(rect, 12, h ## u32)
  cv_sp = __trans_spec_get(spec, wvalue_bits("crop"))
  rv_sp = __trans_spec_get(spec, wvalue_bits("rect"))
  if cv_sp != 0
    i = 0
    while i < 4
      raw_store_f64(crop, i * 8, __qm_num_or(__qm_arr_at(cv_sp, i), raw_load_f64(crop, i * 8), wvalue_bits("crop")))
      i += 1
  if rv_sp != 0
    i = 0
    while i < 4
      raw_store_u32(rect, i * 4, __qm_int(__qm_arr_at(rv_sp, i), raw_load_i32(rect, i * 4) ## i64, wvalue_bits("rect")) ## u32)
      i += 1

  cidx = raw_load_i64(enc, 8)
  ebits = __media_codec_bits(cidx)
  evsub = __media_codec_vsub(cidx)
  rc = 0
  if via_rgb != 0
    fill4 = stack_alloc(8)
    raw_store_u32(fill4, 0, 0xFF000000)
    rc = __media_scale_plan(t + 21216, 4, 3, filt, sw, sh, w, h, crop, rect, 1, 1, ~0.5, ~0.5, 1, 1, ~0.5, ~0.5, fill4, 8, err_b)
    rlen = w * 4 * h
    raw_store_u64(t, 20672, rlen ## u64)
    raw_store_u64(t, 20664, calloc(1, rlen) ## u64)
  else
    fy = stack_alloc(8)
    fc = stack_alloc(8)
    raw_store_u32(fy, 0, 16)
    raw_store_u32(fc, 0, 0x8080)
    sit = raw_load_i32(dec, 124) ## i64
    svsub = __dec_vsub(dec)
    osx = sit == 1 ? ~1.0 : ~0.5
    osy = (svsub == 1 || sit == 2) ? ~0.5 : ~1.0
    ody = evsub == 2 ? ~1.0 : ~0.5
    rc = __media_scale_plan(t + 20832, 1, 0, filt, sw, sh, w, h, crop, rect, 1, 1, ~0.5, ~0.5, 1, 1, ~0.5, ~0.5, fy, ebits, err_b)
    if rc == 0
      rc = __media_scale_plan(t + 21024, 2, 0, filt, (sw + 1) / 2, (sh + svsub - 1) / svsub, w / 2, h / evsub, crop, rect, 2, svsub, osx, osy, 2, evsub, ~0.5, ody, fc, ebits, err_b)
      if rc != 0
        __media_scale_free(t + 20832)
    if rc == 0
      ib = __dec_bits(dec)
      raw_store_u32(t, 20652, ib ## u32)
      raw_store_u32(t + 20832, 148, ib ## u32)
      raw_store_u32(t + 21024, 148, ib ## u32)
      raw_store_u32(t + 20832, 44, 0)
      raw_store_u32(t + 21024, 44, 0)
      raw_store_u32(t, 20648, ebits ## u32)
      if sw == w && sh == h && raw_load_f64(crop, 0) == ~0.0 && raw_load_f64(crop, 8) == ~0.0 && raw_load_f64(crop, 16) == (sw ## f64) && raw_load_f64(crop, 24) == (sh ## f64) && raw_load_i32(rect, 0) == 0 && raw_load_i32(rect, 4) == 0 && (raw_load_i32(rect, 8) ## i64) == w && (raw_load_i32(rect, 12) ## i64) == h
        raw_store_u32(t, 20640, 1)
        if (w % 2) == 0 && (h % evsub) == 0 && svsub == evsub && osx == ~0.5 && osy == ody
          raw_store_u32(t, 20644, 1)
  if rc != 0
    __chapters_free(ch, nch)
    __trans_free(t)
    __qm_pool_pop(pool)
    __media_raise2(wvalue_bits("Transcode: "), raw_load_i64(err_b, 0))
  raw_store_u32(t, 20636, 1)

  __qm_str_copy(__trans_spec_get(spec, wvalue_bits("format")), fmt_s, 16)
  __qm_str_copy(__trans_spec_get(spec, wvalue_bits("audio")), ac_s, 16)
  apath_p = 0
  if raw_load_u8(ac_s, 0) != 0 && __qm_cstr_eq_wv_ci(ac_s, wvalue_bits("none")) == 0
    if __qm_str_copy(__trans_spec_get(spec, wvalue_bits("audio_src")), t + 12288, 4096) <= 0
      if !__wv_is_array?(srcv)
        raw_memcpy(t + 12288, t + 8192, strlen(t + 8192) + 1)
    if raw_load_u8(t, 12288) == 0
      __chapters_free(ch, nch)
      __trans_free(t)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("Transcode: audio: segments carry no audio; give audio_src:"))
    if strcmp(t + 12288, t + 8192) != 0
      s0 = stack_alloc(40)
      exp_h = stack_alloc(72)
      act_h = stack_alloc(72)
      __qm_str_copy(__trans_spec_get(spec, wvalue_bits("audio_hash")), exp_h, 72)
      aud_ver = __qm_truthy(__trans_spec_get(spec, wvalue_bits("audio_verified")))
      if __qm_stat_sig(t + 12288, s0) != 0 || (raw_load_u8(exp_h, 0) != 0 && aud_ver == 0 && (__qm_file_sha256(t + 12288, act_h) != 0 || strcmp(exp_h, act_h) != 0)) || __qm_stat_sig(t + 12288, t + 20520) != 0 || memcmp(s0, t + 20520, 40) != 0
        __chapters_free(ch, nch)
        __trans_free(t)
        __qm_pool_pop(pool)
        w_raise(wvalue_bits("Transcode: audio source changed before decoding"))
      raw_store_u32(t, 20596, 1)
    apath_p = t + 12288

  tcv = __trans_spec_get(spec, wvalue_bits("tc"))
  has_tc = tcv != 0 ? 1 : 0
  tc_f = has_tc != 0 ? __qm_int(tcv, 0, wvalue_bits("tc")) : 0
  fs_v = __trans_spec_get(spec, wvalue_bits("faststart"))
  fast = fs_v == 0 ? 1 : __qm_truthy(fs_v)
  mux = __mux_open(t + 16384, fmt_s, num, den, apath_p, ac_s, __qm_int(__trans_spec_get(spec, wvalue_bits("audio_kbps")), 0, wvalue_bits("audio_kbps")), start_f, has_tc, tc_f, __qm_truthy(__trans_spec_get(spec, wvalue_bits("drop"))), __qm_int(__trans_spec_get(spec, wvalue_bits("quanta")), 0, wvalue_bits("quanta")), fast, total_f, err_b)
  if mux == 0
    __chapters_free(ch, nch)
    __trans_free(t)
    __qm_pool_pop(pool)
    __media_raise2(wvalue_bits("Transcode: "), raw_load_i64(err_b, 0))
  raw_store_u64(t, 20624, mux ## u64)

  edits_v = __trans_spec_get(spec, wvalue_bits("edit_lists"))
  if edits_v == 1
    raw_store_u32(mux, 8620, 2)
  else
    em = stack_alloc(32)
    __qm_str_copy(edits_v, em, 32)
    if strcmp(em, __qm_cstr(wvalue_bits("audio"))) == 0
      raw_store_u32(mux, 8620, 1)
  raw_store_u64(mux, 8632, ch ## u64)
  raw_store_u32(mux, 8624, nch ## u32)

  c_segs = raw_load_i32(t, 20568) ## i64
  ckpt_p = stack_alloc(4200)
  i = 0
  while i < c_segs
    __trans_cache_path(t, i, ckpt_p, wvalue_bits("twms"))
    cached = __media_seg_load(ckpt_p, err_b)
    if cached == 0
      __trans_free(t)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("Transcode: checkpoint changed during reuse"))
    __mux_append_seg(mux, cached)
    __media_seg_free(cached)
    i += 1
  __qm_pool_pop(pool)
  __wv_int(__media_handle_new(t, 6))

fn w_media_transcode_step(hv, nv) (i64, i64) i64
  Tungsten.export!("w_media_transcode_step")
  __media_req_macos(wvalue_bits("w_media_transcode_step"))
  t = __media_handle_get(hv, 6, wvalue_bits("Transcode#step"))
  n = __qm_int(nv, 240, wvalue_bits("frames"))
  pool = __qm_pool_push()
  __trans_check_inputs(t)
  if raw_load_u8(t + 4096, 0) != 0 && __qm_access(t + 4096, 0) == 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("Transcode: transcode cancelled"))
  cv = __qm_cv()
  pb_b = stack_alloc(8)
  fr_b = stack_alloc(8)
  err_b = stack_alloc(8)
  k = 0
  total = raw_load_i64(t, 20712)
  start_f = raw_load_i64(t, 20704)
  dec = raw_load_i64(t, 20608)
  while raw_load_i64(t, 20720) < total && k < n
    if raw_load_u8(t + 4096, 0) != 0 && __qm_access(t + 4096, 0) == 0
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("Transcode: transcode cancelled"))
    fail_env = getenv(__qm_cstr(wvalue_bits("TUNGSTEN_MEDIA_TEST_FAIL_AFTER")))
    if fail_env != 0
      lim_f = (strtod(fail_env, 0) ## i64)
      if raw_load_i64(t, 20720) >= lim_f
        __qm_pool_pop(pool)
        w_raise(wvalue_bits("Transcode: injected media failure"))
    r = __dec_next(dec, pb_b, fr_b, err_b)
    if r < 0
      __qm_pool_pop(pool)
      __media_raise2(wvalue_bits("Transcode: decoding: "), raw_load_i64(err_b, 0))
    if r == 0
      prev = raw_load_i64(t, 20744)
      if prev == 0
        __qm_pool_pop(pool)
        w_raise(wvalue_bits("Transcode: the source has no frames"))
      __trans_encode_one(t, prev)
      raw_store_u64(t, 20728, (raw_load_i64(t, 20728) + 1) ## u64)
      k += 1
      next
    pb = raw_load_i64(pb_b, 0)
    f = raw_load_i64(fr_b, 0) - start_f
    if f < raw_load_i64(t, 20720)
      ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), pb)
      raw_store_u64(t, 20736, (raw_load_i64(t, 20736) + 1) ## u64)
      next
    while f > raw_load_i64(t, 20720) && raw_load_i64(t, 20744) != 0 && raw_load_i64(t, 20720) < total
      __trans_encode_one(t, raw_load_i64(t, 20744))
      raw_store_u64(t, 20728, (raw_load_i64(t, 20728) + 1) ## u64)
      k += 1
    if raw_load_i64(t, 20720) >= total
      ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), pb)
      break
    __trans_encode_one(t, pb)
    old_prev = raw_load_i64(t, 20744)
    if old_prev != 0
      ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), old_prev)
    raw_store_u64(t, 20744, pb ## u64)
    k += 1
  __qm_pool_pop(pool)
  __qm_pair_wv(__wv_int(raw_load_i64(t, 20720)), __wv_int(total))

fn w_media_transcode_finish(hv) (i64) i64
  Tungsten.export!("w_media_transcode_finish")
  __media_req_macos(wvalue_bits("w_media_transcode_finish"))
  t = __media_handle_get(hv, 6, wvalue_bits("Transcode#finish"))
  pool = __qm_pool_push()
  __trans_check_inputs(t)
  if raw_load_i64(t, 20720) < raw_load_i64(t, 20712)
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("Transcode: finish called before all frames were stepped"))
  enc = raw_load_i64(t, 20616)
  if raw_load_i64(t, 20784) > 0
    s = __media_enc_cut(enc)
    raw_store_u64(t, 20784, 0)
    if s != 0
      nq = raw_load_i32(t, 20700) ## i64
      raw_store_u64(t, 20752 + nq * 8, s ## u64)
      raw_store_u32(t, 20700, (nq + 1) ## u32)
  while raw_load_i32(t, 20700) > 0
    __trans_flush_one(t)
  conv_s = (raw_load_i64(enc, 120) ## f64) / ~1.0e9
  sub_s = (raw_load_i64(enc, 128) ## f64) / ~1.0e9
  ewait_s = (raw_load_i64(enc, 136) ## f64) / ~1.0e9
  out5 = stack_alloc(40)
  a = __qm_now_ns()
  __mux_finish(raw_load_i64(t, 20624), out5)
  __trans_test_barrier(wvalue_bits("mux-finished"))
  mux_ns = raw_load_i64(t, 20816) + (__qm_now_ns() - a)
  raw_store_u32(t, 20824, 1)
  dec = raw_load_i64(t, 20608)
  via_rgb = raw_load_i32(t, 20632) ## i64
  r = w_array_new_empty()
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("resumed_frames"), __wv_int(raw_load_i64(t, 20576))))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("frames"), __wv_int(raw_load_i64(out5, 0))))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("duplicated"), __wv_int(raw_load_i64(t, 20728))))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("dropped"), __wv_int(raw_load_i64(t, 20736))))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("audio_samples"), __wv_int(raw_load_i64(out5, 8))))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("video_bytes"), __wv_int(raw_load_i64(out5, 24))))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("file_bytes"), __wv_int(raw_load_i64(out5, 32))))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("seconds"), __wv_float(((__qm_now_ns() - raw_load_i64(t, 20792)) ## f64) / ~1.0e9)))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("decode_s"), __wv_float((raw_load_i64(dec, 240) ## f64) / ~1.0e9)))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("scale_s"), __wv_float((raw_load_i64(t, 20800) ## f64) / ~1.0e9)))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("convert_s"), __wv_float(conv_s)))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("submit_s"), __wv_float(sub_s)))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("encode_wait_s"), __wv_float((raw_load_i64(t, 20808) ## f64) / ~1.0e9 + ewait_s)))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("mux_s"), __wv_float((mux_ns ## f64) / ~1.0e9)))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("scale_backend"), __media_backend_name_wv(raw_load_i32(t, 20660) ## i64)))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("decode_bits"), __wv_int(via_rgb != 0 ? 8 : 10)))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("decode_chroma"), via_rgb != 0 ? wvalue_bits("rgb") : (__dec_vsub(dec) == 1 ? wvalue_bits("422") : wvalue_bits("420"))))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("decoder_queue_peak"), __wv_int(raw_load_i32(dec, 212) ## i64)))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("segment_queue_peak"), __wv_int(raw_load_i32(t, 20604) ## i64)))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("via"), via_rgb != 0 ? wvalue_bits("rgb") : wvalue_bits("yuv")))
  r = w_array_push(r, __qm_pair_wv(wvalue_bits("source"), __qm_fourcc_wv(raw_load_u32(dec, 144) ## i64)))
  __media_handle_drop(hv, 6)
  __trans_free(t)
  __qm_pool_pop(pool)
  r

fn w_media_transcode_free(hv) (i64) i64
  Tungsten.export!("w_media_transcode_free")
  __media_req_macos(wvalue_bits("w_media_transcode_free"))
  t = __media_handle_peek(hv, 6)
  if t == 0
    return 1
  __media_handle_drop(hv, 6)
  __trans_free(t)
  2

# ==============================================================================
# MediaVerify Probes & Metrics (w_media_probe, frame_probe, sync_scan, audio_qc,
# audio_prepare, anomalies, quality, quality_search, extract_frames, video_scan)
# ==============================================================================

fn __verify_req_path(pathv, out4096, what_wv) (i64, i64, i64) i64
  if __qm_str_copy(pathv, out4096, 4096) <= 0
    w_raise(w_str_concat(what_wv, wvalue_bits(": path must be a string")))
  if __qm_access(out4096, 4) != 0
    w_raise(w_str_concat(what_wv, w_str_concat(wvalue_bits(": cannot read "), w_string(out4096))))
  0

fn __verify_probe_chpl(cpath) (i64) i64
  fd = __qm_open(cpath, 0, 0)
  if fd < 0
    return 0
  tops = stack_alloc(1536)
  ntop_b = stack_alloc(4)
  moov_i_b = stack_alloc(4)
  root = stack_alloc(40)
  err_b = stack_alloc(8)
  if __abox_read_moov(fd, tops, ntop_b, moov_i_b, root, err_b) != 0
    close(fd)
    return 0
  close(fd)
  out = 0
  u = __abox_find(raw_load_i64(root, 24), 0x75647461)
  if u != 0
    urb = raw_load_i64(u, 8)
    ulen = raw_load_i64(u, 16)
    o = 8
    tb = stack_alloc(260)
    while o + 8 <= ulen
      sz = ((__qm_get_be32(urb, o) ## u64) & 0xFFFF_FFFF) ## i64
      tp = (__qm_get_be32(urb, o + 4) ## u64) & 0xFFFF_FFFF
      if sz < 8 || o + sz > ulen
        break
      if tp == 0x6368706C && sz >= 17
        b = urb + o
        n = raw_load_u8(b, 16) ## i64
        at = 17
        out = w_array_new_empty()
        i = 0
        while i < n && at + 9 <= sz
          st = __qm_get_be64(b, at)
          k = raw_load_u8(b, at + 8) ## i64
          if at + 9 + k > sz
            break
          raw_memcpy(tb, b + at + 9, k)
          raw_store_u8(tb, k, 0)
          out = w_array_push(out, __qm_pair_wv(w_string(tb), __wv_int(st)))
          at += 9 + k
          i += 1
        break
      o += sz
  __abox_free(root)
  out

fn w_media_probe(pathv, samplesv, audiov) (i64, i64, i64) i64
  Tungsten.export!("w_media_probe")
  __media_req_macos(wvalue_bits("w_media_probe"))
  pool = __qm_pool_push()
  cpath = stack_alloc(4096)
  __verify_req_path(pathv, cpath, wvalue_bits("MediaVerify"))
  out = w_array_new_empty()
  # Top-level brand & moov_first
  brand = 0
  moov_first = -1
  fd_l = __qm_open(cpath, 0, 0)
  if fd_l >= 0
    fsz = __qm_file_size_fd(fd_l)
    off = 0
    seen_moov = 0
    hb = stack_alloc(16)
    i = 0
    while i < 64 && off + 8 <= fsz
      if __qm_pread(fd_l, hb, 16, off) < 12
        break
      sz = ((__qm_get_be32(hb, 0) ## u64) & 0xFFFF_FFFF) ## i64
      tp = (__qm_get_be32(hb, 4) ## u64) & 0xFFFF_FFFF
      if sz == 1
        sz = __qm_get_be64(hb, 8)
      elsif sz == 0
        sz = fsz - off
      if tp == 0x66747970
        brand = ((__qm_get_be32(hb, 8) ## u64) & 0xFFFF_FFFF) ## i64
      if tp == 0x6D6F6F76
        seen_moov = 1
      if tp == 0x6D646174 && moov_first < 0 && sz > 16
        moov_first = seen_moov
      if sz < 8
        break
      off += sz
      i += 1
    close(fd_l)
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("brand"), __qm_fourcc_wv(brand)))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("moov_first"), moov_first < 0 ? 0 : (moov_first != 0 ? 2 : 1)))

  avf = __qm_avf()
  cm = __qm_cm()
  cf = __qm_cf()
  opts = __qm_nsdict_mut()
  __qm_nsdict_set(opts, __qm_const_ptr(avf, wvalue_bits("AVURLAssetPreferPreciseDurationAndTimingKey")), __qm_nsnum_bool(1))
  asset = __qm_msg2(__qm_cls(wvalue_bits("AVURLAsset")), wvalue_bits("URLAssetWithURL:options:"), __qm_nsurl_file(cpath), opts)
  dur24 = stack_alloc(24)
  __qm_msg_ret_cmtime(asset, wvalue_bits("duration"), dur24)
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("duration"), __qm_cmtime_wv(dur24)))
  vt = __qm_msg1(asset, wvalue_bits("tracksWithMediaType:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeVideo")))
  at = __qm_msg1(asset, wvalue_bits("tracksWithMediaType:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeAudio")))
  tt = __qm_msg1(asset, wvalue_bits("tracksWithMediaType:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeTimecode")))
  tx = __qm_msg1(asset, wvalue_bits("tracksWithMediaType:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeText")))
  v_cnt = vt != 0 ? __qm_msg0(vt, wvalue_bits("count")) : 0
  a_cnt = at != 0 ? __qm_msg0(at, wvalue_bits("count")) : 0
  t_cnt = tt != 0 ? __qm_msg0(tt, wvalue_bits("count")) : 0
  x_cnt = tx != 0 ? __qm_msg0(tx, wvalue_bits("count")) : 0
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("video_tracks"), __wv_int(v_cnt)))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_tracks"), __wv_int(a_cnt)))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("timecode_tracks"), __wv_int(t_cnt)))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("text_tracks"), __wv_int(x_cnt)))

  locs = __qm_msg0(asset, wvalue_bits("availableChapterLocales"))
  loc_cnt = locs != 0 ? __qm_msg0(locs, wvalue_bits("count")) : 0
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("chapter_locales"), __wv_int(loc_cnt)))
  chaps_wv = w_array_new_empty()
  grps = 0
  if loc_cnt > 0
    empty_a = __qm_msg0(__qm_cls(wvalue_bits("NSArray")), wvalue_bits("array"))
    grps = __qm_msg2(asset, wvalue_bits("chapterMetadataGroupsWithTitleLocale:containingItemsWithCommonKeys:"), __qm_msg0(locs, wvalue_bits("firstObject")), empty_a)
  if grps == 0 || __qm_msg0(grps, wvalue_bits("count")) == 0
    # arrayWithObject:, not the variadic arrayWithObjects:: on arm64 Apple a variadic method reads its arguments from
    # the stack, but __qm_msg2 passes them in registers, so arrayWithObjects: read whatever was on the stack and
    # crashed MediaVerify.facts (objc_retain in __NSArrayI_new) when the stack held something else (2026-12-06).
    langs = __qm_msg1(__qm_cls(wvalue_bits("NSArray")), wvalue_bits("arrayWithObject:"), __qm_nsstr(__qm_cstr(wvalue_bits("und"))))
    grps = __qm_msg1(asset, wvalue_bits("chapterMetadataGroupsBestMatchingPreferredLanguages:"), langs)
  g_cnt = grps != 0 ? __qm_msg0(grps, wvalue_bits("count")) : 0
  gi = 0
  while gi < g_cnt
    g = __qm_msg1(grps, wvalue_bits("objectAtIndex:"), gi)
    items = __qm_msg0(g, wvalue_bits("items"))
    icnt = items != 0 ? __qm_msg0(items, wvalue_bits("count")) : 0
    title_wv = 0
    ii = 0
    while ii < icnt
      it = __qm_msg1(items, wvalue_bits("objectAtIndex:"), ii)
      sv = __qm_msg0(it, wvalue_bits("stringValue"))
      if sv != 0 && title_wv == 0
        u8p = __qm_msg0(sv, wvalue_bits("UTF8String"))
        if u8p != 0
          title_wv = w_string(u8p)
      ii += 1
    gtr = stack_alloc(48)
    __qm_msg_ret_cmtimerange(g, wvalue_bits("timeRange"), gtr)
    ce = w_array_new_empty()
    ce = w_array_push(ce, title_wv)
    ce = w_array_push(ce, __qm_cmtime_wv(gtr))
    ce = w_array_push(ce, __qm_cmtime_wv(gtr + 24))
    chaps_wv = w_array_push(chaps_wv, ce)
    gi += 1
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("chapters"), chaps_wv))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("chpl"), __verify_probe_chpl(cpath)))

  edit_cnt = -1
  efd = __qm_open(cpath, 0, 0)
  if efd >= 0
    tops = stack_alloc(1536)
    nt_b = stack_alloc(4)
    mi_b = stack_alloc(4)
    root = stack_alloc(40)
    eb = stack_alloc(8)
    if __abox_read_moov(efd, tops, nt_b, mi_b, root, eb) == 0
      edit_cnt = 0
      moov = raw_load_i64(root, 24)
      nk = raw_load_i32(moov, 32) ## i64
      kid = raw_load_i64(moov, 24)
      i = 0
      while i < nk
        tk = kid + i * 40
        if (raw_load_u32(tk, 0) ## u64) == 0x7472616B && __abox_find(tk, 0x65647473) != 0
          edit_cnt += 1
        i += 1
      __abox_free(root)
    close(efd)
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("edit_lists"), __wv_int(edit_cnt)))

  if v_cnt > 0
    v = __qm_msg1(vt, wvalue_bits("objectAtIndex:"), 0)
    fds = __qm_msg0(v, wvalue_bits("formatDescriptions"))
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("sample_descriptions"), __wv_int(fds != 0 ? __qm_msg0(fds, wvalue_bits("count")) : 0)))
    fd = fds != 0 ? __qm_msg0(fds, wvalue_bits("firstObject")) : 0
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("nominal_fps"), __wv_float(__qm_msg_f32_0(v, wvalue_bits("nominalFrameRate")))))
    mfd24 = stack_alloc(24)
    __qm_msg_ret_cmtime(v, wvalue_bits("minFrameDuration"), mfd24)
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("min_frame_duration"), __qm_cmtime_wv(mfd24)))
    vts = __qm_msg0(v, wvalue_bits("naturalTimeScale")) & 0xFFFF_FFFF
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("timescale"), __wv_int(vts)))
    vtr48 = stack_alloc(48)
    __qm_msg_ret_cmtimerange(v, wvalue_bits("timeRange"), vtr48)
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("video_start"), __qm_cmtime_wv(vtr48)))
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("video_duration"), __qm_cmtime_wv(vtr48 + 24)))
    vsegs = __qm_msg0(v, wvalue_bits("segments"))
    vseg_cnt = vsegs != 0 ? __qm_msg0(vsegs, wvalue_bits("count")) : 0
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("video_edits"), __wv_int(vseg_cnt)))
    edit_off = 0
    if vseg_cnt >= 1
      tm96 = stack_alloc(96)
      __qm_msg_ret_cmtimemapping(__qm_msg0(vsegs, wvalue_bits("firstObject")), wvalue_bits("timeMapping"), tm96)
      edit_off = __qm_cmtime_convert_val(tm96 + 48, vts) - __qm_cmtime_convert_val(tm96, vts)
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("video_edit_offset"), __wv_int(edit_off)))
    tc_assoc = __qm_msg1(v, wvalue_bits("associatedTracksOfType:"), __qm_const_ptr(avf, wvalue_bits("AVTrackAssociationTypeTimecode")))
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("timecode_associated"), __wv_int(tc_assoc != 0 ? __qm_msg0(tc_assoc, wvalue_bits("count")) : 0)))
    if fd != 0
      sub = (ffi_call_i32_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetMediaSubType")), fd) ## u64) & 0xFFFF_FFFF
      dim = ffi_call_1(__qm_sym(cm, wvalue_bits("CMVideoFormatDescriptionGetDimensions")), fd)
      ext = ffi_call_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetExtensions")), fd)
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("codec"), __qm_fourcc_wv(sub ## i64)))
      if sub == 0x6170636E || sub == 0x61706368 || sub == 0x61706373 || sub == 0x6170636F
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("bit_depth"), __wv_int(10)))
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("chroma_format"), __wv_int(2)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("width"), __wv_int((dim & 0xFFFF_FFFF) ## i64)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("height"), __wv_int(((dim ## u64) >> 32) ## i64)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("primaries"), __qm_wv_from_cfstr(__qm_cfdict_get(ext, __qm_const_ptr(cm, wvalue_bits("kCMFormatDescriptionExtension_ColorPrimaries"))))))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("transfer"), __qm_wv_from_cfstr(__qm_cfdict_get(ext, __qm_const_ptr(cm, wvalue_bits("kCMFormatDescriptionExtension_TransferFunction"))))))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("matrix"), __qm_wv_from_cfstr(__qm_cfdict_get(ext, __qm_const_ptr(cm, wvalue_bits("kCMFormatDescriptionExtension_YCbCrMatrix"))))))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("chroma_location"), __qm_wv_from_cfstr(__qm_cfdict_get(ext, __qm_const_ptr(cm, wvalue_bits("kCMFormatDescriptionExtension_ChromaLocationTopField"))))))
      fr_cf = __qm_cfdict_get(ext, __qm_const_ptr(cm, wvalue_bits("kCMFormatDescriptionExtension_FullRangeVideo")))
      fr_wv = (fr_cf != 0 && ffi_call_1(__qm_sym(cf, wvalue_bits("CFGetTypeID")), fr_cf) == ffi_call_0(__qm_sym(cf, wvalue_bits("CFBooleanGetTypeID")))) ? (ffi_call_i32_1(__qm_sym(cf, wvalue_bits("CFBooleanGetValue")), fr_cf) != 0 ? 2 : 1) : 0
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("full_range"), fr_wv))
      atoms = __qm_cfdict_get(ext, __qm_const_ptr(cm, wvalue_bits("kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms")))
      rec = 0
      hevc = 0
      if atoms != 0
        avc_k = __qm_cfstr_wv(wvalue_bits("avcC"))
        rec = __qm_cfdict_get(atoms, avc_k)
        __qm_cfrelease(avc_k)
        if rec == 0
          hvc_k = __qm_cfstr_wv(wvalue_bits("hvcC"))
          rec = __qm_cfdict_get(atoms, hvc_k)
          __qm_cfrelease(hvc_k)
          hevc = rec != 0 ? 1 : 0
      if rec != 0
        vui = stack_alloc(104)
        __media_vui_parse(ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetBytePtr")), rec), ffi_call_1(__qm_sym(cf, wvalue_bits("CFDataGetLength")), rec), hevc, vui)
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("vui_ok"), raw_load_i32(vui, 0) != 0 ? 2 : 1))
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("vui_present"), raw_load_i32(vui, 28) != 0 ? 2 : 1))
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("vui_primaries"), __wv_int(raw_load_i32(vui, 44) ## i64)))
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("vui_transfer"), __wv_int(raw_load_i32(vui, 48) ## i64)))
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("vui_matrix"), __wv_int(raw_load_i32(vui, 52) ## i64)))
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("vui_full_range"), raw_load_i32(vui, 32) != 0 ? __wv_int(raw_load_i32(vui, 36) ## i64) : 0))
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("vui_chroma_loc"), __wv_int(raw_load_i32(vui, 60) ## i64)))
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("profile"), __wv_int(raw_load_i32(vui, 4) ## i64)))
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("level"), __wv_int(raw_load_i32(vui, 8) ## i64)))
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("bit_depth"), __wv_int(raw_load_i32(vui, 12) ## i64)))
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("chroma_format"), __wv_int(raw_load_i32(vui, 16) ## i64)))
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("parameter_sets"), __wv_int((raw_load_i32(vui, 88) + raw_load_i32(vui, 92) + raw_load_i32(vui, 96)) ## i64)))
    if __qm_truthy(samplesv) != 0
      rd = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReader")), wvalue_bits("alloc")), wvalue_bits("initWithAsset:error:"), asset, 0)
      ro = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReaderTrackOutput")), wvalue_bits("alloc")), wvalue_bits("initWithTrack:outputSettings:"), v, 0)
      __qm_msg1(ro, wvalue_bits("setAlwaysCopiesSampleData:"), 0)
      __qm_msg1(rd, wvalue_bits("addOutput:"), ro)
      pts_a = w_array_new_empty()
      dur_a = w_array_new_empty()
      dts_a = w_array_new_empty()
      sn_tot = 0
      sync_tot = 0
      vbytes = 0
      inexact = 0
      ti72 = stack_alloc(72)
      ns_k = __qm_const_ptr(cm, wvalue_bits("kCMSampleAttachmentKey_NotSync"))
      if (__qm_msg0(rd, wvalue_bits("startReading")) & 0xFF) != 0
        while true
          sb = __qm_msg0(ro, wvalue_bits("copyNextSampleBuffer"))
          if sb == 0
            break
          scnt = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetNumSamples")), sb)
          k = 0
          while k < scnt
            if ffi_call_i32_3(__qm_sym(cm, wvalue_bits("CMSampleBufferGetSampleTimingInfo")), sb, k, ti72) == 0
              pv = __qm_cmtime_convert_val(ti72 + 24, vts)
              dv = __qm_cmtime_convert_val(ti72, vts)
              if (raw_load_i32(ti72 + 24, 8) ## i64) != vts && (raw_load_i64(ti72 + 24, 0) * vts) != (pv * (raw_load_i32(ti72 + 24, 8) ## i64))
                inexact += 1
              pts_a = w_array_push(pts_a, __wv_int(pv))
              dur_a = w_array_push(dur_a, __wv_int(dv))
              dts_a = w_array_push(dts_a, __qm_cmtime_is_valid(ti72 + 48) != 0 ? __wv_int(__qm_cmtime_convert_val(ti72 + 48, vts)) : 0)
              sn_tot += 1
            k += 1
          satt = ffi_call_2(__qm_sym(cm, wvalue_bits("CMSampleBufferGetSampleAttachmentsArray")), sb, 0)
          s1 = 1
          if satt != 0 && ffi_call_1(__qm_sym(cf, wvalue_bits("CFArrayGetCount")), satt) > 0
            ns_v = __qm_cfdict_get(ffi_call_2(__qm_sym(cf, wvalue_bits("CFArrayGetValueAtIndex")), satt, 0), ns_k)
            if ns_v != 0 && ffi_call_i32_1(__qm_sym(cf, wvalue_bits("CFBooleanGetValue")), ns_v) != 0
              s1 = 0
          sync_tot += s1
          vbytes += ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetTotalSampleSize")), sb)
          __qm_cfrelease(sb)
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("read_status"), __wv_int(__qm_msg0(rd, wvalue_bits("status")))))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("frames"), __wv_int(sn_tot)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("sync_samples"), __wv_int(sync_tot)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("video_bytes"), __wv_int(vbytes)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("inexact_times"), __wv_int(inexact)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("pts"), pts_a))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("durations"), dur_a))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("dts"), dts_a))
      __qm_msg0(ro, wvalue_bits("release"))
      __qm_msg0(rd, wvalue_bits("release"))

  if t_cnt > 0
    t_trk = __qm_msg1(tt, wvalue_bits("objectAtIndex:"), 0)
    ttr48 = stack_alloc(48)
    __qm_msg_ret_cmtimerange(t_trk, wvalue_bits("timeRange"), ttr48)
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("timecode_start"), __qm_cmtime_wv(ttr48)))
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("timecode_duration"), __qm_cmtime_wv(ttr48 + 24)))
    tfds = __qm_msg0(t_trk, wvalue_bits("formatDescriptions"))
    tfd = tfds != 0 ? __qm_msg0(tfds, wvalue_bits("firstObject")) : 0
    if tfd != 0
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("timecode_format"), __qm_fourcc_wv((ffi_call_i32_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetMediaSubType")), tfd) ## u64) ## i64)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("timecode_flags"), __wv_int((ffi_call_i32_1(__qm_sym(cm, wvalue_bits("CMTimeCodeFormatDescriptionGetTimeCodeFlags")), tfd) ## u64) & 0xFFFF_FFFF)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("timecode_quanta"), __wv_int((ffi_call_i32_1(__qm_sym(cm, wvalue_bits("CMTimeCodeFormatDescriptionGetFrameQuanta")), tfd) ## u64) & 0xFFFF_FFFF)))
      tfdur24 = stack_alloc(24)
      __qm_c_ret_cmtime(__qm_sym(cm, wvalue_bits("CMTimeCodeFormatDescriptionGetFrameDuration")), tfd, tfdur24)
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("timecode_frame_duration"), __qm_cmtime_wv(tfdur24)))
    trd = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReader")), wvalue_bits("alloc")), wvalue_bits("initWithAsset:error:"), asset, 0)
    tro = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReaderTrackOutput")), wvalue_bits("alloc")), wvalue_bits("initWithTrack:outputSettings:"), t_trk, 0)
    __qm_msg1(trd, wvalue_bits("addOutput:"), tro)
    tc_first = -1
    tc_scnt = 0
    b4 = stack_alloc(8)
    if (__qm_msg0(trd, wvalue_bits("startReading")) & 0xFF) != 0
      while true
        sb = __qm_msg0(tro, wvalue_bits("copyNextSampleBuffer"))
        if sb == 0
          break
        bb = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetDataBuffer")), sb)
        if bb != 0 && ffi_call_1(__qm_sym(cm, wvalue_bits("CMBlockBufferGetDataLength")), bb) >= 4 && tc_first < 0
          ffi_call_i32_4(__qm_sym(cm, wvalue_bits("CMBlockBufferCopyDataBytes")), bb, 0, 4, b4)
          tc_first = __qm_sext32(__qm_get_be32(b4, 0))
        tc_scnt += ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetNumSamples")), sb)
        __qm_cfrelease(sb)
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("timecode_frame"), tc_first >= 0 ? __wv_int(tc_first) : 0))
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("timecode_samples"), __wv_int(tc_scnt)))
    __qm_msg0(tro, wvalue_bits("release"))
    __qm_msg0(trd, wvalue_bits("release"))

  if a_cnt > 0
    a_trk = __qm_msg1(at, wvalue_bits("objectAtIndex:"), 0)
    afds = __qm_msg0(a_trk, wvalue_bits("formatDescriptions"))
    afd = afds != 0 ? __qm_msg0(afds, wvalue_bits("firstObject")) : 0
    asbd = afd != 0 ? ffi_call_1(__qm_sym(cm, wvalue_bits("CMAudioFormatDescriptionGetStreamBasicDescription")), afd) : 0
    asub = afd != 0 ? ((ffi_call_i32_1(__qm_sym(cm, wvalue_bits("CMFormatDescriptionGetMediaSubType")), afd) ## u64) & 0xFFFF_FFFF) : 0
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_codec"), __qm_fourcc_wv(asub ## i64)))
    if asbd != 0
      fid = (raw_load_u32(asbd, 8) ## u64) & 0xFFFF_FFFF
      fl = (raw_load_u32(asbd, 12) ## u64) & 0xFFFF_FFFF
      abits = raw_load_u32(asbd, 32) ## i64
      cname_wv = 0
      if fid == 0x61616320 || asub == 0x61616320
        cname_wv = wvalue_bits("aac")
      elsif fid == 0x616C6163 || asub == 0x616C6163
        cname_wv = wvalue_bits("alac")
      elsif fid == 0x666C6163 || asub == 0x666C6163
        cname_wv = wvalue_bits("flac")
      elsif fid == 0x2E6D7033 || asub == 0x2E6D7033
        cname_wv = wvalue_bits("mp3")
      elsif fid == 0x6F707573 || asub == 0x6F707573
        cname_wv = wvalue_bits("opus")
      elsif fid == 0x61632D33 || asub == 0x61632D33
        cname_wv = wvalue_bits("ac3")
      elsif fid == 0x65632D33 || asub == 0x65632D33
        cname_wv = wvalue_bits("eac3")
      elsif fid == 0x6C70636D
        be_f = (fl & 2) != 0 ? 1 : 0
        if (fl & 1) != 0 || asub == 0x666C3332 || asub == 0x666C3634
          cname_wv = abits == 64 ? (be_f != 0 ? wvalue_bits("pcm_f64be") : wvalue_bits("pcm_f64le")) : (be_f != 0 ? wvalue_bits("pcm_f32be") : wvalue_bits("pcm_f32le"))
        elsif abits == 8
          cname_wv = (fl & 4) != 0 ? wvalue_bits("pcm_s8") : wvalue_bits("pcm_u8")
        elsif abits == 24
          cname_wv = be_f != 0 ? wvalue_bits("pcm_s24be") : wvalue_bits("pcm_s24le")
        elsif abits == 32
          cname_wv = be_f != 0 ? wvalue_bits("pcm_s32be") : wvalue_bits("pcm_s32le")
        else
          cname_wv = be_f != 0 ? wvalue_bits("pcm_s16be") : wvalue_bits("pcm_s16le")
      if cname_wv != 0
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_codec_name"), cname_wv))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_bits"), __wv_int(abits)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_float"), (fl & 1) != 0 ? 2 : 1))
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_rate"), asbd != 0 ? __wv_int((raw_load_f64(asbd, 0) + ~0.5) ## i64) : 0))
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_channels"), asbd != 0 ? __wv_int(raw_load_u32(asbd, 28) ## i64) : 0))
    atr48 = stack_alloc(48)
    __qm_msg_ret_cmtimerange(a_trk, wvalue_bits("timeRange"), atr48)
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_start"), __qm_cmtime_wv(atr48)))
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_duration"), __qm_cmtime_wv(atr48 + 24)))
    asegs = __qm_msg0(a_trk, wvalue_bits("segments"))
    aseg_cnt = asegs != 0 ? __qm_msg0(asegs, wvalue_bits("count")) : 0
    out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_edits"), __wv_int(aseg_cnt)))
    if aseg_cnt > 0
      atm96 = stack_alloc(96)
      __qm_msg_ret_cmtimemapping(__qm_msg0(asegs, wvalue_bits("firstObject")), wvalue_bits("timeMapping"), atm96)
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_edit_media_start"), __qm_cmtime_wv(atm96)))
    if __qm_truthy(audiov) != 0
      ard = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReader")), wvalue_bits("alloc")), wvalue_bits("initWithAsset:error:"), asset, 0)
      pcm_d = __qm_nsdict_mut()
      __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVFormatIDKey")), __qm_nsnum_i64(0x6C70636D))
      __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMBitDepthKey")), __qm_nsnum_i64(32))
      __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsFloatKey")), __qm_nsnum_bool(1))
      __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsBigEndianKey")), __qm_nsnum_bool(0))
      __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsNonInterleaved")), __qm_nsnum_bool(0))
      aro = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReaderTrackOutput")), wvalue_bits("alloc")), wvalue_bits("initWithTrack:outputSettings:"), a_trk, pcm_d)
      __qm_msg1(ard, wvalue_bits("addOutput:"), aro)
      af_tot = 0
      afirst24 = stack_alloc(24)
      __qm_cmtime_invalid(afirst24)
      if (__qm_msg0(ard, wvalue_bits("startReading")) & 0xFF) != 0
        while true
          sb = __qm_msg0(aro, wvalue_bits("copyNextSampleBuffer"))
          if sb == 0
            break
          if __qm_cmtime_is_valid(afirst24) == 0
            __qm_c_ret_cmtime(__qm_sym(cm, wvalue_bits("CMSampleBufferGetPresentationTimeStamp")), sb, afirst24)
          af_tot += ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetNumSamples")), sb)
          __qm_cfrelease(sb)
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_decoded_frames"), __wv_int(af_tot)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_first_pts"), __qm_cmtime_wv(afirst24)))
      __qm_msg0(aro, wvalue_bits("release"))
      __qm_msg0(ard, wvalue_bits("release"))
  elsif v_cnt == 0
    wav = stack_alloc(56)
    eb = stack_alloc(8)
    if __media_wav_open(cpath, wav, eb) == 0
      wbits = raw_load_i32(wav, 40) ## i64
      wflt = raw_load_i32(wav, 44) ## i64
      wrate = raw_load_i32(wav, 36) ## i64
      wch = raw_load_i32(wav, 32) ## i64
      wfr = raw_load_i64(wav, 24)
      cn_wv = wflt != 0 ? (wbits == 64 ? wvalue_bits("pcm_f64le") : wvalue_bits("pcm_f32le")) : (wbits == 16 ? wvalue_bits("pcm_s16le") : (wbits == 24 ? wvalue_bits("pcm_s24le") : wvalue_bits("pcm_s32le")))
      dur_p = __qm_pair_wv(__wv_int(wfr), __wv_int(wrate))
      zero_p = __qm_pair_wv(__wv_int(0), __wv_int(wrate))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_tracks"), __wv_int(1)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_codec"), wvalue_bits("lpcm")))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_codec_name"), cn_wv))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_bits"), __wv_int(wbits)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_float"), wflt != 0 ? 2 : 1))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_rate"), __wv_int(wrate)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_channels"), __wv_int(wch)))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_start"), zero_p))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_duration"), dur_p))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("duration"), dur_p))
      out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_edits"), __wv_int(0)))
      if __qm_truthy(audiov) != 0
        out = w_array_push(out, __qm_pair_wv(wvalue_bits("audio_decoded_frames"), __wv_int(wfr)))
      __media_wav_close(wav)
  __qm_pool_pop(pool)
  out

fn w_media_frame_probe(pathv, framesv, pointsv, modev) (i64, i64, i64, i64) i64
  Tungsten.export!("w_media_frame_probe")
  __media_req_macos(wvalue_bits("w_media_frame_probe"))
  pool = __qm_pool_push()
  cpath = stack_alloc(4096)
  __verify_req_path(pathv, cpath, wvalue_bits("MediaVerify.frame_probe"))
  mb = stack_alloc(16)
  __qm_str_copy(modev, mb, 16)
  rgb = __qm_cstr_eq_wv_ci(mb, wvalue_bits("rgb")) != 0 ? 1 : 0
  if !__wv_is_array?(framesv) || !__wv_is_array?(pointsv)
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("MediaVerify.frame_probe: frames and points must be arrays"))
  avf = __qm_avf()
  cm = __qm_cm()
  cv = __qm_cv()
  opts = __qm_nsdict_mut()
  __qm_nsdict_set(opts, __qm_const_ptr(avf, wvalue_bits("AVURLAssetPreferPreciseDurationAndTimingKey")), __qm_nsnum_bool(1))
  asset = __qm_msg2(__qm_cls(wvalue_bits("AVURLAsset")), wvalue_bits("URLAssetWithURL:options:"), __qm_nsurl_file(cpath), opts)
  vt = __qm_msg1(asset, wvalue_bits("tracksWithMediaType:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeVideo")))
  if vt == 0 || __qm_msg0(vt, wvalue_bits("count")) == 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("MediaVerify.frame_probe: no video track"))
  v = __qm_msg1(vt, wvalue_bits("objectAtIndex:"), 0)
  fd = __qm_msg0(__qm_msg0(v, wvalue_bits("formatDescriptions")), wvalue_bits("firstObject"))
  pix = rgb != 0 ? 0x42475241 : __dec_native_fmt(fd)
  fdur24 = stack_alloc(24)
  __qm_msg_ret_cmtime(v, wvalue_bits("minFrameDuration"), fdur24)
  fd_val = raw_load_i64(fdur24, 0)
  fd_ts = raw_load_i32(fdur24, 8) ## i64
  nf = WArrayMetaView.at(__wv_arr_ptr(framesv))$size ## i64
  np = WArrayMetaView.at(__wv_arr_ptr(pointsv))$size ## i64
  out = w_array_new_empty()
  tr48 = stack_alloc(48)
  oset = __qm_nsdict_mut()
  __qm_nsdict_set(oset, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferPixelFormatTypeKey")), __qm_nsnum_i64(pix))
  fi = 0
  while fi < nf
    want = __qm_int(__qm_arr_at(framesv, fi), 0, wvalue_bits("frame"))
    rd = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReader")), wvalue_bits("alloc")), wvalue_bits("initWithAsset:error:"), asset, 0)
    __qm_cmtime_make(tr48, fd_val * want, fd_ts)
    __qm_cmtime_make(tr48 + 24, fd_val, fd_ts)
    __qm_msg_pass_cmtimerange(rd, wvalue_bits("setTimeRange:"), tr48)
    ro = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReaderTrackOutput")), wvalue_bits("alloc")), wvalue_bits("initWithTrack:outputSettings:"), v, oset)
    __qm_msg1(rd, wvalue_bits("addOutput:"), ro)
    row = w_array_new_empty()
    if (__qm_msg0(rd, wvalue_bits("startReading")) & 0xFF) != 0
      sb = __qm_msg0(ro, wvalue_bits("copyNextSampleBuffer"))
      if sb != 0
        pb = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetImageBuffer")), sb)
        ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), pb, 1)
        w = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetWidth")), pb)
        h = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeight")), pb)
        pi = 0
        while pi < np
          pt = __qm_arr_at(pointsv, pi)
          x = __qm_int(__qm_arr_at(pt, 0), 0, wvalue_bits("x"))
          y = __qm_int(__qm_arr_at(pt, 1), 0, wvalue_bits("y"))
          x = x < 0 ? 0 : (x >= w ? w - 1 : x)
          y = y < 0 ? 0 : (y >= h ? h - 1 : y)
          px = w_array_new_empty()
          if rgb != 0
            bp = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddress")), pb) + y * ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRow")), pb) + x * 4
            px = w_array_push(px, __wv_int(raw_load_u8(bp, 2) ## i64))
            px = w_array_push(px, __wv_int(raw_load_u8(bp, 1) ## i64))
            px = w_array_push(px, __wv_int(raw_load_u8(bp, 0) ## i64))
          else
            ten = pix != 0x34323076 ? 1 : 0
            vsub = pix == 0x78343232 ? 1 : 2
            yp = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pb, 0) + y * ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, 0)
            cp = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pb, 1) + (y / vsub) * ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, 1)
            if ten != 0
              px = w_array_push(px, __wv_int((raw_load_u16(yp, x * 2) >> 6) ## i64))
              px = w_array_push(px, __wv_int((raw_load_u16(cp, (x / 2) * 4) >> 6) ## i64))
              px = w_array_push(px, __wv_int((raw_load_u16(cp, (x / 2) * 4 + 2) >> 6) ## i64))
            else
              px = w_array_push(px, __wv_int(raw_load_u8(yp, x) ## i64))
              px = w_array_push(px, __wv_int(raw_load_u8(cp, (x / 2) * 2) ## i64))
              px = w_array_push(px, __wv_int(raw_load_u8(cp, (x / 2) * 2 + 1) ## i64))
          row = w_array_push(row, px)
          pi += 1
        ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pb, 1)
        __qm_cfrelease(sb)
    out = w_array_push(out, row)
    __qm_msg0(ro, wvalue_bits("release"))
    __qm_msg0(rd, wvalue_bits("release"))
    fi += 1
  __qm_pool_pop(pool)
  out

fn w_media_sync_scan(pathv, maxv, unusedv) (i64, i64, i64) i64
  Tungsten.export!("w_media_sync_scan")
  __media_req_macos(wvalue_bits("w_media_sync_scan"))
  pool = __qm_pool_push()
  cpath = stack_alloc(4096)
  __verify_req_path(pathv, cpath, wvalue_bits("MediaVerify.sync_scan"))
  limited = maxv != 0 ? 1 : 0
  max_f = limited != 0 ? __qm_int(maxv, 0, wvalue_bits("max_frames")) : 0x3FFF_FFFF_FFFF_FFFF
  avf = __qm_avf()
  cm = __qm_cm()
  cv = __qm_cv()
  opts = __qm_nsdict_mut()
  __qm_nsdict_set(opts, __qm_const_ptr(avf, wvalue_bits("AVURLAssetPreferPreciseDurationAndTimingKey")), __qm_nsnum_bool(1))
  asset = __qm_msg2(__qm_cls(wvalue_bits("AVURLAsset")), wvalue_bits("URLAssetWithURL:options:"), __qm_nsurl_file(cpath), opts)
  vt = __qm_msg1(asset, wvalue_bits("tracksWithMediaType:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeVideo")))
  at = __qm_msg1(asset, wvalue_bits("tracksWithMediaType:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeAudio")))
  lum = w_array_new_empty()
  span24 = stack_alloc(24)
  __qm_cmtime_pos_inf(span24)
  tr48 = stack_alloc(48)
  if vt != 0 && __qm_msg0(vt, wvalue_bits("count")) > 0
    v = __qm_msg1(vt, wvalue_bits("objectAtIndex:"), 0)
    fd = __qm_msg0(__qm_msg0(v, wvalue_bits("formatDescriptions")), wvalue_bits("firstObject"))
    pix = __dec_native_fmt(fd)
    rd = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReader")), wvalue_bits("alloc")), wvalue_bits("initWithAsset:error:"), asset, 0)
    if limited != 0
      mfd = stack_alloc(24)
      __qm_msg_ret_cmtime(v, wvalue_bits("minFrameDuration"), mfd)
      __qm_cmtime_make(span24, raw_load_i64(mfd, 0) * max_f, raw_load_i32(mfd, 8) ## i64)
      __qm_cmtime_make(tr48, 0, 1)
      raw_memcpy(tr48 + 24, span24, 24)
      __qm_msg_pass_cmtimerange(rd, wvalue_bits("setTimeRange:"), tr48)
    oset = __qm_nsdict_mut()
    __qm_nsdict_set(oset, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferPixelFormatTypeKey")), __qm_nsnum_i64(pix))
    ro = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReaderTrackOutput")), wvalue_bits("alloc")), wvalue_bits("initWithTrack:outputSettings:"), v, oset)
    __qm_msg1(rd, wvalue_bits("addOutput:"), ro)
    nf = 0
    if (__qm_msg0(rd, wvalue_bits("startReading")) & 0xFF) != 0
      while nf < max_f
        sb = __qm_msg0(ro, wvalue_bits("copyNextSampleBuffer"))
        if sb == 0
          break
        pb = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetImageBuffer")), sb)
        if pb != 0
          ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), pb, 1)
          w = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetWidth")), pb)
          h = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeight")), pb)
          s_str = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, 0)
          yp = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pb, 0)
          ten = pix != 0x34323076 ? 1 : 0
          sum = ~0.0
          cnt = 0
          y = 0
          while y < h
            x = 0
            while x < w
              sum += ten != 0 ? (((raw_load_u16(yp + y * s_str, x * 2) >> 6) ## f64) / ~4.0) : (raw_load_u8(yp + y * s_str, x) ## f64)
              cnt += 1
              x += 4
            y += 4
          ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pb, 1)
          lum = w_array_push(lum, __wv_float(cnt > 0 ? (sum / (cnt ## f64)) : ~0.0))
          nf += 1
        __qm_cfrelease(sb)
    __qm_msg0(ro, wvalue_bits("release"))
    __qm_msg0(rd, wvalue_bits("release"))

  clicks = w_array_new_empty()
  rate = 0
  first_pts = ~0.0
  if at != 0 && __qm_msg0(at, wvalue_bits("count")) > 0
    a_trk = __qm_msg1(at, wvalue_bits("objectAtIndex:"), 0)
    rd = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReader")), wvalue_bits("alloc")), wvalue_bits("initWithAsset:error:"), asset, 0)
    if limited != 0 && __qm_cmtime_is_numeric(span24) != 0
      __qm_cmtime_make(tr48, 0, 1)
      raw_memcpy(tr48 + 24, span24, 24)
      __qm_msg_pass_cmtimerange(rd, wvalue_bits("setTimeRange:"), tr48)
    pcm_d = __qm_nsdict_mut()
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVFormatIDKey")), __qm_nsnum_i64(0x6C70636D))
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMBitDepthKey")), __qm_nsnum_i64(32))
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsFloatKey")), __qm_nsnum_bool(1))
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsBigEndianKey")), __qm_nsnum_bool(0))
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsNonInterleaved")), __qm_nsnum_bool(0))
    ro = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReaderTrackOutput")), wvalue_bits("alloc")), wvalue_bits("initWithTrack:outputSettings:"), a_trk, pcm_d)
    __qm_msg1(rd, wvalue_bits("addOutput:"), ro)
    mono = 0
    ns = 0
    cap = 0
    first_f = 1
    if (__qm_msg0(rd, wvalue_bits("startReading")) & 0xFF) != 0
      while true
        sb = __qm_msg0(ro, wvalue_bits("copyNextSampleBuffer"))
        if sb == 0
          break
        afd = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetFormatDescription")), sb)
        asbd = ffi_call_1(__qm_sym(cm, wvalue_bits("CMAudioFormatDescriptionGetStreamBasicDescription")), afd)
        ch = asbd != 0 ? (raw_load_u32(asbd, 28) ## i64) : 1
        rate = asbd != 0 ? (raw_load_f64(asbd, 0) ## i64) : 0
        if first_f != 0
          p24 = stack_alloc(24)
          __qm_c_ret_cmtime(__qm_sym(cm, wvalue_bits("CMSampleBufferGetPresentationTimeStamp")), sb, p24)
          first_pts = __qm_cmtime_is_numeric(p24) != 0 ? (__qm_cmtime_seconds(p24) * (rate ## f64)) : ~0.0
          first_f = 0
        k = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetNumSamples")), sb)
        bb = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetDataBuffer")), sb)
        blen = bb != 0 ? ffi_call_1(__qm_sym(cm, wvalue_bits("CMBlockBufferGetDataLength")), bb) : 0
        tmp = malloc(blen > 0 ? blen : 4)
        if bb != 0 && blen > 0
          ffi_call_i32_4(__qm_sym(cm, wvalue_bits("CMBlockBufferCopyDataBytes")), bb, 0, blen, tmp)
        if ns + k > cap
          cap = (ns + k) * 2
          mono = realloc(mono, cap * 4)
        i = 0
        while i < k
          __qm_f32_store(mono, ns + i, __qm_f32_load(tmp, i * ch))
          i += 1
        ns += k
        free(tmp)
        __qm_cfrelease(sb)
    peak = ~0.0
    i = 0
    while i < ns
      av = __qm_f32_load(mono, i).abs
      if av > peak
        peak = av
      i += 1
    if peak > ~0.01 && rate > 0
      thr = peak * ~0.5
      gap = rate / 10
      i = 1
      while i + 1 < ns
        if __qm_f32_load(mono, i).abs >= thr
          best = i
          end_j = i + gap / 4 < ns ? (i + gap / 4) : (ns - 1)
          j = i
          while j <= end_j
            if __qm_f32_load(mono, j).abs > __qm_f32_load(mono, best).abs
              best = j
            j += 1
          y0 = __qm_f32_load(mono, best > 0 ? best - 1 : best).abs
          y1 = __qm_f32_load(mono, best).abs
          y2 = __qm_f32_load(mono, best + 1 < ns ? best + 1 : best).abs
          den_p = y0 - ~2.0 * y1 + y2
          off_p = den_p != ~0.0 ? (~0.5 * (y0 - y2) / den_p) : ~0.0
          clicks = w_array_push(clicks, __wv_float((best ## f64) + off_p + first_pts))
          i = best + gap
        else
          i += 1
    free(mono)
    __qm_msg0(ro, wvalue_bits("release"))
    __qm_msg0(rd, wvalue_bits("release"))
  __qm_pool_pop(pool)
  out = w_array_new_empty()
  out = w_array_push(out, lum)
  out = w_array_push(out, clicks)
  out = w_array_push(out, __wv_int(rate))
  w_array_push(out, __wv_float(first_pts))

# ---- ITU-R BS.1770-4 Audio QC & 24-bit WAV Audio Prepare ----

fn __aqc_tp_step(q, c, pos, sample, a0) (i64, i64, i64, f64, f64) i64
  # q layout (4096B):
  #   [0] sr(i32), [4] ch(i32), [8] sub(i32), [12] sub_pos(i32), [16] hist_fill(i32), [20] hist_pos(i32),
  #   [24..104] coeffs (sb0,sb1,sb2,sa1,sa2,hb0,hb1,hb2,ha1,ha2 = 10*f64),
  #   [104..616] x1,x2,y1,y2,u1,u2,v1,v2 (8*8*f64 = 512B),
  #   [616..1000] taps[48] (384B), [1000] tp_bound(f64), [1008] tp_max(f64),
  #   [1016..2552] hist[8][24] (1536B), [2552..4088] hist_abs[8][24] (1536B)
  #   [4088..4152] energy[8] (64B), [4152] sub_sum(f64), [4160] total_kw_sum(f64),
  #   [4168] silence_thresh(f64), [4176] zs(ptr), [4184] nb(i64), [4192] zcap(i64),
  #   [4200] frames(i64), [4208] clipped(i64), [4216] silence_run(i64), [4224] longest_silence(i64)
  h_base = q + 1016 + c * 192
  ha_base = q + 2552 + c * 192
  raw_store_f64(h_base, pos * 8, sample)
  raw_store_f64(h_base, (pos + 12) * 8, sample)
  raw_store_f64(ha_base, pos * 8, a0)
  raw_store_f64(ha_base, (pos + 12) * 8, a0)
  if a0 > raw_load_f64(q, 1008)
    raw_store_f64(q, 1008, a0)
  if raw_load_i32(q, 16) < 12
    return 0
  wmax = ~0.0
  k = 0
  while k < 12
    v = raw_load_f64(ha_base, (pos + 1 + k) * 8)
    if v > wmax
      wmax = v
    k += 1
  if wmax * raw_load_f64(q, 1000) <= raw_load_f64(q, 1008)
    return 0
  p = 1
  while p < 4
    acc = ~0.0
    k = 0
    while k < 12
      acc += raw_load_f64(h_base, (pos + 1 + k) * 8) * raw_load_f64(q, 616 + (p * 12 + k) * 8)
      k += 1
    av = acc.abs
    if av > raw_load_f64(q, 1008)
      raw_store_f64(q, 1008, av)
    p += 1
  0

fn __aqc_init(q, sr, ch, thresh) (i64, i64, i64, f64) i64
  raw_memset(q, 0, 4256)
  raw_store_u32(q, 0, sr ## u32)
  raw_store_u32(q, 4, ch ## u32)
  raw_store_u32(q, 8, (sr >= 10 ? sr / 10 : 1) ## u32)
  raw_store_f64(q, 4168, thresh)
  pi = ~3.14159265358979323846
  if sr == 48000
    raw_store_f64(q, 24, ~1.53512485958697)
    raw_store_f64(q, 32, -~2.69169618940638)
    raw_store_f64(q, 40, ~1.19839281085285)
    raw_store_f64(q, 48, -~1.69065929318241)
    raw_store_f64(q, 56, ~0.73248077421585)
    raw_store_f64(q, 64, ~1.0)
    raw_store_f64(q, 72, -~2.0)
    raw_store_f64(q, 80, ~1.0)
    raw_store_f64(q, 88, -~1.99004745483398)
    raw_store_f64(q, 96, ~0.99007225036621)
  else
    f0 = ~1681.974450955533
    g_db = ~3.999843853973347
    qv = ~0.7071752369554196
    ang = pi * f0 / (sr ## f64)
    kk = ang.sin / ang.cos
    vh = (~10.0 * (g_db / ~20.0 * (~10.0).log)).exp
    # exact pow(10, G/20): exp((G/20) * ln(10))
    ln10 = ~2.30258509299404568402
    vh = ((g_db / ~20.0) * ln10).exp
    vb = (vh.log * ~0.4996667741545416).exp
    a0 = ~1.0 + kk / qv + kk * kk
    raw_store_f64(q, 24, (vh + vb * kk / qv + kk * kk) / a0)
    raw_store_f64(q, 32, ~2.0 * (kk * kk - vh) / a0)
    raw_store_f64(q, 40, (vh - vb * kk / qv + kk * kk) / a0)
    raw_store_f64(q, 48, ~2.0 * (kk * kk - ~1.0) / a0)
    raw_store_f64(q, 56, (~1.0 - kk / qv + kk * kk) / a0)
    hf0 = ~38.13547087602444
    hq = ~0.5003270373238773
    hang = pi * hf0 / (sr ## f64)
    hk = hang.sin / hang.cos
    ha0 = ~1.0 + hk / hq + hk * hk
    raw_store_f64(q, 64, ~1.0 / ha0)
    raw_store_f64(q, 72, -~2.0 / ha0)
    raw_store_f64(q, 80, ~1.0 / ha0)
    raw_store_f64(q, 88, ~2.0 * (hk * hk - ~1.0) / ha0)
    raw_store_f64(q, 96, (~1.0 - hk / hq + hk * hk) / ha0)
  best = ~0.0
  p = 0
  while p < 4
    s = ~0.0
    k = 0
    while k < 12
      x = ((k - 5) ## f64) - (p ## f64) * ~0.25
      v = x == ~0.0 ? ~1.0 : ((pi * x).sin / (pi * x))
      wv = ~0.5 + ~0.5 * (pi * x / ~7.0).cos
      raw_store_f64(q, 616 + (p * 12 + k) * 8, v * wv)
      s += v * wv
      k += 1
    as_sum = ~0.0
    k = 0
    while k < 12
      tv = raw_load_f64(q, 616 + (p * 12 + k) * 8) / s
      raw_store_f64(q, 616 + (p * 12 + k) * 8, tv)
      as_sum += tv.abs
      k += 1
    if as_sum > best
      best = as_sum
    p += 1
  raw_store_f64(q, 1000, best * (~1.0 + ~1.0e-9))
  0

fn __aqc_feed(q, pcm_f32, nframes) (i64, i64, i64) i64
  ch = raw_load_i32(q, 4) ## i64
  sub = raw_load_i32(q, 8) ## i64
  sb0 = raw_load_f64(q, 24)
  sb1 = raw_load_f64(q, 32)
  sb2 = raw_load_f64(q, 40)
  sa1 = raw_load_f64(q, 48)
  sa2 = raw_load_f64(q, 56)
  hb0 = raw_load_f64(q, 64)
  hb1 = raw_load_f64(q, 72)
  hb2 = raw_load_f64(q, 80)
  ha1 = raw_load_f64(q, 88)
  ha2 = raw_load_f64(q, 96)
  clip_lim = ~1.0 - ~1.0 / ~32768.0
  sil_th = raw_load_f64(q, 4168)
  i = 0
  while i < nframes
    peak = ~0.0
    kw_f = ~0.0
    hf = raw_load_i32(q, 16) ## i64
    if hf < 12
      raw_store_u32(q, 16, (hf + 1) ## u32)
    pos = raw_load_i32(q, 20) ## i64
    raw_store_u32(q, 20, (pos == 11 ? 0 : pos + 1) ## u32)
    c = 0
    while c < ch
      x = __qm_f32_load(pcm_f32, i * ch + c)
      if !(x == x) || x.abs > ~1.0e300
        return -1
      ax = x.abs
      raw_store_f64(q, 4088 + c * 8, raw_load_f64(q, 4088 + c * 8) + x * x)
      if ax >= clip_lim
        raw_store_u64(q, 4208, (raw_load_i64(q, 4208) + 1) ## u64)
      if ax > peak
        peak = ax
      x1 = raw_load_f64(q, 104 + c * 8)
      x2 = raw_load_f64(q, 168 + c * 8)
      y1 = raw_load_f64(q, 232 + c * 8)
      y2 = raw_load_f64(q, 296 + c * 8)
      y = sb0 * x + sb1 * x1 + sb2 * x2 - sa1 * y1 - sa2 * y2
      raw_store_f64(q, 168 + c * 8, x1)
      raw_store_f64(q, 104 + c * 8, x)
      raw_store_f64(q, 296 + c * 8, y1)
      raw_store_f64(q, 232 + c * 8, y)
      u1 = raw_load_f64(q, 360 + c * 8)
      u2 = raw_load_f64(q, 424 + c * 8)
      v1 = raw_load_f64(q, 488 + c * 8)
      v2 = raw_load_f64(q, 552 + c * 8)
      v = hb0 * y + hb1 * u1 + hb2 * u2 - ha1 * v1 - ha2 * v2
      raw_store_f64(q, 424 + c * 8, u1)
      raw_store_f64(q, 360 + c * 8, y)
      raw_store_f64(q, 552 + c * 8, v1)
      raw_store_f64(q, 488 + c * 8, v)
      g = (ch > 3 && (c == 3 || c == 4)) ? ~1.41 : ~1.0
      if ch >= 6 && c == 3
        g = ~0.0
      if ch >= 6 && (c == 4 || c == 5)
        g = ~1.41
      kw_f += g * v * v
      __aqc_tp_step(q, c, pos, x, ax)
      c += 1
    raw_store_u64(q, 4200, (raw_load_i64(q, 4200) + 1) ## u64)
    if peak < sil_th
      srn = raw_load_i64(q, 4216) + 1
      raw_store_u64(q, 4216, srn ## u64)
      if srn > raw_load_i64(q, 4224)
        raw_store_u64(q, 4224, srn ## u64)
    else
      raw_store_u64(q, 4216, 0)
    ss = raw_load_f64(q, 4152) + kw_f
    raw_store_f64(q, 4152, ss)
    raw_store_f64(q, 4160, raw_load_f64(q, 4160) + kw_f)
    sp = (raw_load_i32(q, 12) ## i64) + 1
    if sp == sub
      nb = raw_load_i64(q, 4184)
      zcap = raw_load_i64(q, 4192)
      zs = raw_load_i64(q, 4176)
      if nb == zcap
        zcap = zcap > 0 ? zcap * 2 : 256
        zs = realloc(zs, zcap * 8)
        raw_store_u64(q, 4176, zs ## u64)
        raw_store_u64(q, 4192, zcap ## u64)
      raw_store_f64(zs, nb * 8, ss / (sub ## f64))
      raw_store_u64(q, 4184, (nb + 1) ## u64)
      raw_store_f64(q, 4152, ~0.0)
      sp = 0
    raw_store_u32(q, 12, sp ## u32)
    i += 1
  0

fn w_media_audio_qc(pathv, threshv) (i64, i64) i64
  Tungsten.export!("w_media_audio_qc")
  __media_req_macos(wvalue_bits("w_media_audio_qc"))
  pool = __qm_pool_push()
  cpath = stack_alloc(4096)
  __verify_req_path(pathv, cpath, wvalue_bits("MediaVerify.audio_qc"))
  thresh = __qm_num_or(threshv, ~0.001, wvalue_bits("silence_threshold"))
  q = calloc(1, 4256)
  wav = stack_alloc(56)
  eb = stack_alloc(8)
  used_wav = 0
  if __media_wav_open(cpath, wav, eb) == 0
    wch = raw_load_i32(wav, 32) ## i64
    if wch < 1 || wch > 8
      __media_wav_close(wav)
      free(q)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("MediaVerify.audio_qc: unsupported channel count"))
    __aqc_init(q, raw_load_i32(wav, 36) ## i64, wch, thresh)
    buf = malloc(8192 * wch * 4)
    pos = 0
    wfr = raw_load_i64(wav, 24)
    bad = 0
    while pos < wfr
      n = wfr - pos > 8192 ? 8192 : (wfr - pos)
      __media_wav_read_f32(wav, pos, n, buf)
      if __aqc_feed(q, buf, n) != 0
        bad = 1
        break
      pos += n
    free(buf)
    __media_wav_close(wav)
    if bad != 0
      free(raw_load_i64(q, 4176))
      free(q)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("MediaVerify.audio_qc: nonfinite decoded audio"))
    used_wav = 1

  if used_wav == 0
    avf = __qm_avf()
    cm = __qm_cm()
    opts = __qm_nsdict_mut()
    __qm_nsdict_set(opts, __qm_const_ptr(avf, wvalue_bits("AVURLAssetPreferPreciseDurationAndTimingKey")), __qm_nsnum_bool(1))
    asset = __qm_msg2(__qm_cls(wvalue_bits("AVURLAsset")), wvalue_bits("URLAssetWithURL:options:"), __qm_nsurl_file(cpath), opts)
    at = __qm_msg1(asset, wvalue_bits("tracksWithMediaType:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeAudio")))
    if at == 0 || __qm_msg0(at, wvalue_bits("count")) == 0
      free(q)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("MediaVerify.audio_qc: no audio track"))
    a_trk = __qm_msg1(at, wvalue_bits("objectAtIndex:"), 0)
    afd = __qm_msg0(__qm_msg0(a_trk, wvalue_bits("formatDescriptions")), wvalue_bits("firstObject"))
    asbd = afd != 0 ? ffi_call_1(__qm_sym(cm, wvalue_bits("CMAudioFormatDescriptionGetStreamBasicDescription")), afd) : 0
    sr = asbd != 0 ? ((raw_load_f64(asbd, 0) + ~0.5) ## i64) : 48000
    ch = asbd != 0 ? (raw_load_u32(asbd, 28) ## i64) : 2
    __aqc_init(q, sr, ch, thresh)
    rd = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReader")), wvalue_bits("alloc")), wvalue_bits("initWithAsset:error:"), asset, 0)
    pcm_d = __qm_nsdict_mut()
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVFormatIDKey")), __qm_nsnum_i64(0x6C70636D))
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMBitDepthKey")), __qm_nsnum_i64(32))
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsFloatKey")), __qm_nsnum_bool(1))
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsBigEndianKey")), __qm_nsnum_bool(0))
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsNonInterleaved")), __qm_nsnum_bool(0))
    ro = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReaderTrackOutput")), wvalue_bits("alloc")), wvalue_bits("initWithTrack:outputSettings:"), a_trk, pcm_d)
    __qm_msg1(rd, wvalue_bits("addOutput:"), ro)
    if (__qm_msg0(rd, wvalue_bits("startReading")) & 0xFF) == 0
      __qm_msg0(ro, wvalue_bits("release"))
      __qm_msg0(rd, wvalue_bits("release"))
      free(q)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("MediaVerify.audio_qc: cannot start reading"))
    tmp = 0
    tcap = 0
    bad = 0
    while true
      sb = __qm_msg0(ro, wvalue_bits("copyNextSampleBuffer"))
      if sb == 0
        break
      k = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetNumSamples")), sb)
      bb = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetDataBuffer")), sb)
      if bb != 0 && k > 0
        bytes = ffi_call_1(__qm_sym(cm, wvalue_bits("CMBlockBufferGetDataLength")), bb)
        if bytes < k * ch * 4
          k = bytes / (ch * 4)
        if k > 0
          if k * ch > tcap
            tcap = k * ch
            tmp = realloc(tmp, tcap * 4)
          ffi_call_i32_4(__qm_sym(cm, wvalue_bits("CMBlockBufferCopyDataBytes")), bb, 0, k * ch * 4, tmp)
          if __aqc_feed(q, tmp, k) != 0
            bad = 1
            __qm_cfrelease(sb)
            break
      __qm_cfrelease(sb)
    rst = __qm_msg0(rd, wvalue_bits("status"))
    free(tmp)
    __qm_msg0(ro, wvalue_bits("release"))
    __qm_msg0(rd, wvalue_bits("release"))
    if bad != 0 || rst == 3
      free(raw_load_i64(q, 4176))
      free(q)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("MediaVerify.audio_qc: audio decode failed"))

  frames = raw_load_i64(q, 4200)
  ch = raw_load_i32(q, 4) ## i64
  if frames > 0
    pad = 0
    while pad < 6
      hf = raw_load_i32(q, 16) ## i64
      if hf < 12
        raw_store_u32(q, 16, (hf + 1) ## u32)
      pos = raw_load_i32(q, 20) ## i64
      raw_store_u32(q, 20, (pos == 11 ? 0 : pos + 1) ## u32)
      c = 0
      while c < ch
        __aqc_tp_step(q, c, pos, ~0.0, ~0.0)
        c += 1
      pad += 1

  ln10 = ~2.30258509299404568402
  nb = raw_load_i64(q, 4184)
  zs = raw_load_i64(q, 4176)
  has_lufs = 0
  lufs = ~0.0
  if nb >= 4
    sum = ~0.0
    cnt = 0
    b = 0
    while b + 3 < nb
      z = (raw_load_f64(zs, b * 8) + raw_load_f64(zs, (b + 1) * 8) + raw_load_f64(zs, (b + 2) * 8) + raw_load_f64(zs, (b + 3) * 8)) * ~0.25
      lv = -~0.691 + ~10.0 * ((z + ~1.0e-20).log / ln10)
      if lv > -~70.0
        sum += z
        cnt += 1
      b += 1
    if cnt > 0
      rel = -~0.691 + ~10.0 * ((sum / (cnt ## f64)).log / ln10) - ~10.0
      sum = ~0.0
      cnt = 0
      b = 0
      while b + 3 < nb
        z = (raw_load_f64(zs, b * 8) + raw_load_f64(zs, (b + 1) * 8) + raw_load_f64(zs, (b + 2) * 8) + raw_load_f64(zs, (b + 3) * 8)) * ~0.25
        lv = -~0.691 + ~10.0 * ((z + ~1.0e-20).log / ln10)
        if lv > -~70.0 && lv > rel
          sum += z
          cnt += 1
        b += 1
      if cnt > 0 && sum > ~0.0
        lufs = -~0.691 + ~10.0 * ((sum / (cnt ## f64)).log / ln10)
        has_lufs = 1
  elsif frames > 0
    z = raw_load_f64(q, 4160) / (frames ## f64)
    lv = -~0.691 + ~10.0 * ((z + ~1.0e-20).log / ln10)
    if lv > -~70.0 && z > ~0.0
      lufs = -~0.691 + ~10.0 * (z.log / ln10)
      has_lufs = 1
  free(zs)
  tp_max = raw_load_f64(q, 1008)
  has_dbtp = tp_max > ~0.0 ? 1 : 0
  dbtp = has_dbtp != 0 ? (~20.0 * (tp_max.log / ln10)) : ~0.0
  energy = w_array_new_empty()
  c = 0
  while c < ch
    energy = w_array_push(energy, __wv_float(raw_load_f64(q, 4088 + c * 8)))
    c += 1
  out = w_array_new_empty()
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("integrated_lufs"), has_lufs != 0 ? __wv_float(lufs) : 0))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("true_peak_dbtp"), has_dbtp != 0 ? __wv_float(dbtp) : 0))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("clipped_samples"), __wv_int(raw_load_i64(q, 4208))))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("longest_silence_frames"), __wv_int(raw_load_i64(q, 4224))))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("decoded_frames"), __wv_int(frames)))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("sample_rate"), __wv_int(raw_load_i32(q, 0) ## i64)))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("channels"), __wv_int(ch)))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("energy"), energy))
  free(q)
  __qm_pool_pop(pool)
  out

fn __wav24_header(hdr80, rf64, frames, sr, ch) (i64, i64, i64, i64, i64) i64
  data_b = frames * ch * 3
  raw_memset(hdr80, 0, 80)
  if rf64 == 0
    raw_memcpy(hdr80, __qm_cstr(wvalue_bits("RIFF")), 4)
    __qm_put_le32(hdr80, 4, 36 + data_b)
    raw_memcpy(hdr80 + 8, __qm_cstr(wvalue_bits("WAVEfmt ")), 8)
    __qm_put_le32(hdr80, 16, 16)
    __qm_put_le16(hdr80, 20, 1)
    __qm_put_le16(hdr80, 22, ch)
    __qm_put_le32(hdr80, 24, sr)
    __qm_put_le32(hdr80, 28, sr * ch * 3)
    __qm_put_le16(hdr80, 32, ch * 3)
    __qm_put_le16(hdr80, 34, 24)
    raw_memcpy(hdr80 + 36, __qm_cstr(wvalue_bits("data")), 4)
    __qm_put_le32(hdr80, 40, data_b)
    return 44
  raw_memcpy(hdr80, __qm_cstr(wvalue_bits("RF64")), 4)
  __qm_put_le32(hdr80, 4, 0xFFFFFFFF)
  raw_memcpy(hdr80 + 8, __qm_cstr(wvalue_bits("WAVEds64")), 8)
  __qm_put_le32(hdr80, 16, 28)
  __qm_put_le64(hdr80, 20, 72 + data_b)
  __qm_put_le64(hdr80, 28, data_b)
  __qm_put_le64(hdr80, 36, frames)
  __qm_put_le32(hdr80, 44, 0)
  raw_memcpy(hdr80 + 48, __qm_cstr(wvalue_bits("fmt ")), 4)
  __qm_put_le32(hdr80, 52, 16)
  __qm_put_le16(hdr80, 56, 1)
  __qm_put_le16(hdr80, 58, ch)
  __qm_put_le32(hdr80, 60, sr)
  __qm_put_le32(hdr80, 64, sr * ch * 3)
  __qm_put_le16(hdr80, 68, ch * 3)
  __qm_put_le16(hdr80, 70, 24)
  raw_memcpy(hdr80 + 72, __qm_cstr(wvalue_bits("data")), 4)
  __qm_put_le32(hdr80, 76, 0xFFFFFFFF)
  80

fn w_media_audio_prepare(srcv, dstv, optv) (i64, i64, i64) i64
  Tungsten.export!("w_media_audio_prepare")
  __media_req_macos(wvalue_bits("w_media_audio_prepare"))
  pool = __qm_pool_push()
  src = stack_alloc(4096)
  dst = stack_alloc(4096)
  tmp = stack_alloc(4200)
  __verify_req_path(srcv, src, wvalue_bits("MediaVerify.prepare_audio"))
  if __qm_str_copy(dstv, dst, 4096) <= 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("MediaVerify.prepare_audio: dst must be a path"))
  sr = __qm_int(__qm_arr_at(optv, 0), 48000, wvalue_bits("sample_rate"))
  ch = __qm_int(__qm_arr_at(optv, 1), 2, wvalue_bits("channels"))
  exact = __qm_int(__qm_arr_at(optv, 2), 0, wvalue_bits("samples"))
  if sr < 8000 || sr > 192000 || ch < 1 || ch > 8
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("MediaVerify.prepare_audio: invalid target format"))
  avf = __qm_avf()
  cm = __qm_cm()
  opts = __qm_nsdict_mut()
  __qm_nsdict_set(opts, __qm_const_ptr(avf, wvalue_bits("AVURLAssetPreferPreciseDurationAndTimingKey")), __qm_nsnum_bool(1))
  asset = __qm_msg2(__qm_cls(wvalue_bits("AVURLAsset")), wvalue_bits("URLAssetWithURL:options:"), __qm_nsurl_file(src), opts)
  at = __qm_msg1(asset, wvalue_bits("tracksWithMediaType:"), __qm_const_ptr(avf, wvalue_bits("AVMediaTypeAudio")))
  if at == 0 || __qm_msg0(at, wvalue_bits("count")) == 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("MediaVerify.prepare_audio: no audio track"))
  a_trk = __qm_msg1(at, wvalue_bits("objectAtIndex:"), 0)
  afd = __qm_msg0(__qm_msg0(a_trk, wvalue_bits("formatDescriptions")), wvalue_bits("firstObject"))
  asbd = afd != 0 ? ffi_call_1(__qm_sym(cm, wvalue_bits("CMAudioFormatDescriptionGetStreamBasicDescription")), afd) : 0
  src_sr = asbd != 0 ? ((raw_load_f64(asbd, 0) + ~0.5) ## i64) : 0
  src_ch = asbd != 0 ? (raw_load_u32(asbd, 28) ## i64) : 0
  rd = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReader")), wvalue_bits("alloc")), wvalue_bits("initWithAsset:error:"), asset, 0)
  ro = 0
  if src_sr == sr && src_ch == ch
    pcm_d = __qm_nsdict_mut()
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVFormatIDKey")), __qm_nsnum_i64(0x6C70636D))
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMBitDepthKey")), __qm_nsnum_i64(32))
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsFloatKey")), __qm_nsnum_bool(1))
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsBigEndianKey")), __qm_nsnum_bool(0))
    __qm_nsdict_set(pcm_d, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsNonInterleaved")), __qm_nsnum_bool(0))
    ro = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReaderTrackOutput")), wvalue_bits("alloc")), wvalue_bits("initWithTrack:outputSettings:"), a_trk, pcm_d)
  else
    pcm_m = __qm_nsdict_mut()
    __qm_nsdict_set(pcm_m, __qm_const_ptr(avf, wvalue_bits("AVFormatIDKey")), __qm_nsnum_i64(0x6C70636D))
    __qm_nsdict_set(pcm_m, __qm_const_ptr(avf, wvalue_bits("AVSampleRateKey")), __qm_nsnum_i64(sr))
    __qm_nsdict_set(pcm_m, __qm_const_ptr(avf, wvalue_bits("AVNumberOfChannelsKey")), __qm_nsnum_i64(ch))
    __qm_nsdict_set(pcm_m, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMBitDepthKey")), __qm_nsnum_i64(32))
    __qm_nsdict_set(pcm_m, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsFloatKey")), __qm_nsnum_bool(1))
    __qm_nsdict_set(pcm_m, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsBigEndianKey")), __qm_nsnum_bool(0))
    __qm_nsdict_set(pcm_m, __qm_const_ptr(avf, wvalue_bits("AVLinearPCMIsNonInterleaved")), __qm_nsnum_bool(0))
    trks_a = __qm_msg1(__qm_cls(wvalue_bits("NSArray")), wvalue_bits("arrayWithObject:"), a_trk)
    ro = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAssetReaderAudioMixOutput")), wvalue_bits("alloc")), wvalue_bits("initWithAudioTracks:audioSettings:"), trks_a, pcm_m)
  __qm_msg1(ro, wvalue_bits("setAlwaysCopiesSampleData:"), 0)
  __qm_msg1(rd, wvalue_bits("addOutput:"), ro)
  if (__qm_msg0(rd, wvalue_bits("startReading")) & 0xFF) == 0
    __qm_msg0(ro, wvalue_bits("release"))
    __qm_msg0(rd, wvalue_bits("release"))
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("MediaVerify.prepare_audio: cannot start reading"))
  dur24 = stack_alloc(24)
  __qm_msg_ret_cmtime(asset, wvalue_bits("duration"), dur24)
  est_s = __qm_cmtime_seconds(dur24)
  est_f = exact > 0 ? exact : (est_s > ~0.0 ? ((est_s * (sr ## f64) + ~1024.0) ## i64) : 0)
  rf64 = (est_f * ch * 3) >= 0xFFFF_FF00 ? 1 : 0
  dl = strlen(dst)
  raw_memcpy(tmp, dst, dl)
  raw_memcpy(tmp + dl, __qm_cstr(wvalue_bits(".tmp")), 4)
  __qm_i64_cstr(__qm_now_ns() & 0x7FFF_FFFF, tmp + dl + 4)
  f = fopen(tmp, __qm_cstr(wvalue_bits("wb")))
  if f == 0
    __qm_msg0(rd, wvalue_bits("cancelReading"))
    __qm_msg0(ro, wvalue_bits("release"))
    __qm_msg0(rd, wvalue_bits("release"))
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("MediaVerify.prepare_audio: cannot write output"))
  hdr = stack_alloc(80)
  hlen = __wav24_header(hdr, rf64, exact > 0 ? exact : 0, sr, ch)
  wok = fwrite(hdr, 1, hlen, f) == hlen ? 1 : 0
  inbuf = 0
  outbuf = 0
  cap_f = 0
  written = 0
  max_pos = ~8388607.0 / ~8388608.0
  while wok != 0 && (exact <= 0 || written < exact)
    sb = __qm_msg0(ro, wvalue_bits("copyNextSampleBuffer"))
    if sb == 0
      break
    k = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetNumSamples")), sb)
    bb = ffi_call_1(__qm_sym(cm, wvalue_bits("CMSampleBufferGetDataBuffer")), sb)
    if bb != 0 && k > 0
      bytes = ffi_call_1(__qm_sym(cm, wvalue_bits("CMBlockBufferGetDataLength")), bb)
      maxf = bytes / (ch * 4)
      if k > maxf
        k = maxf
      if exact > 0 && written + k > exact
        k = exact - written
      if k > 0
        if k > cap_f
          cap_f = k
          inbuf = realloc(inbuf, cap_f * ch * 4)
          outbuf = realloc(outbuf, cap_f * ch * 3)
        ffi_call_i32_4(__qm_sym(cm, wvalue_bits("CMBlockBufferCopyDataBytes")), bb, 0, k * ch * 4, inbuf)
        nsamp = k * ch
        i = 0
        while i < nsamp
          x = __qm_f32_load(inbuf, i)
          if !(x == x) || x.abs > ~1.0e300
            x = ~0.0
          if x > max_pos
            x = max_pos
          elsif x < -~1.0
            x = -~1.0
          scaled = x * ~8388608.0
          vi = (scaled >= ~0.0 ? (scaled + ~0.5).floor : (scaled - ~0.5).ceil) ## i64
          raw_store_u8(outbuf, 3 * i, (vi & 0xFF) ## u8)
          raw_store_u8(outbuf, 3 * i + 1, ((vi >> 8) & 0xFF) ## u8)
          raw_store_u8(outbuf, 3 * i + 2, ((vi >> 16) & 0xFF) ## u8)
          i += 1
        wb = nsamp * 3
        wok = fwrite(outbuf, 1, wb, f) == wb ? 1 : 0
        written += k
    __qm_cfrelease(sb)
  rst = __qm_msg0(rd, wvalue_bits("status"))
  if exact > 0 && written == exact && rst == 1
    __qm_msg0(rd, wvalue_bits("cancelReading"))
  free(inbuf)
  free(outbuf)
  __qm_msg0(ro, wvalue_bits("release"))
  __qm_msg0(rd, wvalue_bits("release"))
  if rst == 3
    fclose(f)
    unlink(tmp)
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("MediaVerify.prepare_audio: audio decode failed"))
  if wok != 0 && exact > 0 && written < exact
    zeros = stack_alloc(24576)
    raw_memset(zeros, 0, 24576)
    zcap = 24576 / (ch * 3)
    while wok != 0 && written < exact
      n = exact - written > zcap ? zcap : (exact - written)
      nb = n * ch * 3
      wok = fwrite(zeros, 1, nb, f) == nb ? 1 : 0
      written += n
  if wok != 0
    __wav24_header(hdr, rf64, written, sr, ch)
    wok = (fseeko(f, 0, 0) == 0 && fwrite(hdr, 1, hlen, f) == hlen && fflush(f) == 0 && __qm_fsync(__qm_fileno(f)) == 0) ? 1 : 0
  if fclose(f) != 0
    wok = 0
  if wok == 0 || rename(tmp, dst) != 0
    unlink(tmp)
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("MediaVerify.prepare_audio: writing WAV failed"))
  __qm_pool_pop(pool)
  res = w_array_new_empty()
  res = w_array_push(res, __wv_int(written))
  res = w_array_push(res, __wv_int(sr))
  w_array_push(res, __wv_int(ch))

# ---- Anomalies, SSIM / MS-SSIM Quality, Quality Search, Extract Frames & Video Scan ----

fn __verify_open_source(srcv, num, den, pix, start_f, scale_max_w, what_wv) (i64, i64, i64, i64, i64, i64, i64) i64
  err_b = stack_alloc(8)
  d = 0
  if __wv_is_array?(srcv)
    d = __dec_open_ex(0, srcv, num, den, pix, start_f, 16, scale_max_w, err_b)
  else
    pb = stack_alloc(4096)
    __verify_req_path(srcv, pb, what_wv)
    d = __dec_open_ex(pb, 0, num, den, pix, start_f, 16, scale_max_w, err_b)
  if d == 0
    w_raise(w_str_concat(what_wv, w_str_concat(wvalue_bits(": "), w_string(raw_load_i64(err_b, 0)))))
  d

fn __verify_fit_geom(sw, sh, dw, dh, fit_code, crop_f64, rect_i32) (i64, i64, i64, i64, i64, i64, i64) i64
  raw_store_f64(crop_f64, 0, ~0.0)
  raw_store_f64(crop_f64, 8, ~0.0)
  raw_store_f64(crop_f64, 16, sw ## f64)
  raw_store_f64(crop_f64, 24, sh ## f64)
  raw_store_u32(rect_i32, 0, 0)
  raw_store_u32(rect_i32, 4, 0)
  raw_store_u32(rect_i32, 8, dw ## u32)
  raw_store_u32(rect_i32, 12, dh ## u32)
  if fit_code == 1
    rw = dw
    rh = dh
    if dw * sh <= dh * sw
      rh = (((dw * sh * 2 + sw * 2) / (sw * 4)) * 2)
    else
      rw = (((dh * sw * 2 + sh * 2) / (sh * 4)) * 2)
    if rw > dw
      rw = dw
    if rh > dh
      rh = dh
    raw_store_u32(rect_i32, 0, (((dw - rw) / 4) * 2) ## u32)
    raw_store_u32(rect_i32, 4, (((dh - rh) / 4) * 2) ## u32)
    raw_store_u32(rect_i32, 8, rw ## u32)
    raw_store_u32(rect_i32, 12, rh ## u32)
  elsif fit_code == 2
    cw = sw ## f64
    ch = sh ## f64
    if dw * sh >= dh * sw
      ch = ((sw ## f64) * (dh ## f64)) / (dw ## f64)
    else
      cw = ((sh ## f64) * (dw ## f64)) / (dh ## f64)
    raw_store_f64(crop_f64, 0, ((sw ## f64) - cw) * ~0.5)
    raw_store_f64(crop_f64, 8, ((sh ## f64) - ch) * ~0.5)
    raw_store_f64(crop_f64, 16, cw)
    raw_store_f64(crop_f64, 24, ch)
  0

fn __verify_downsample_luma(pb, dw, dh, dst_f32) (i64, i64, i64, i64) i64
  cv = __qm_cv()
  ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), pb, 1)
  sw = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetWidth")), pb)
  sh = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeight")), pb)
  ys = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, 0)
  yp = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pb, 0)
  fmt = (ffi_call_i32_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetPixelFormatType")), pb) ## u64) & 0xFFFF_FFFF
  ten = fmt != 0x34323076 ? 1 : 0
  dy = 0
  while dy < dh
    y0 = dy * sh / dh
    y1 = (dy + 1) * sh / dh
    if y1 <= y0
      y1 = y0 + 1
    dx = 0
    while dx < dw
      x0 = dx * sw / dw
      x1 = (dx + 1) * sw / dw
      if x1 <= x0
        x1 = x0 + 1
      acc = 0
      y = y0
      while y < y1
        row = yp + y * ys
        x = x0
        while x < x1
          acc += ten != 0 ? ((raw_load_u16(row, x * 2) >> 6) ## i64) : (raw_load_u8(row, x) ## i64)
          x += 1
        y += 1
      cnt = ((y1 - y0) * (x1 - x0)) ## f64
      yn = ten != 0 ? (((acc ## f64) / cnt - ~64.0) / ~876.0) : (((acc ## f64) / cnt - ~16.0) / ~219.0)
      yn = yn < ~0.0 ? ~0.0 : (yn > ~1.0 ? ~1.0 : yn)
      __qm_f32_store(dst_f32, dy * dw + dx, yn)
      dx += 1
    dy += 1
  ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pb, 1)
  0

fn __verify_anom_ev(kind_wv, s0, s1) (i64, f64, f64) i64
  e = w_array_new_empty()
  e = w_array_push(e, kind_wv)
  e = w_array_push(e, __wv_float(s0))
  w_array_push(e, __wv_float(s1))

fn w_media_anomalies(srcv, optv) (i64, i64) i64
  Tungsten.export!("w_media_anomalies")
  __media_req_macos(wvalue_bits("w_media_anomalies"))
  pool = __qm_pool_push()
  black_min = __qm_num_or(__qm_arr_at(optv, 0), ~1.0, wvalue_bits("black_min"))
  freeze_min = __qm_num_or(__qm_arr_at(optv, 1), ~3.0, wvalue_bits("freeze_min"))
  noise = __qm_num_or(__qm_arr_at(optv, 2), ~0.001, wvalue_bits("noise"))
  pix_th = __qm_num_or(__qm_arr_at(optv, 3), ~0.10, wvalue_bits("pix_th"))
  num = __qm_int(__qm_arr_at(optv, 4), 0, wvalue_bits("rate"))
  den = __qm_int(__qm_arr_at(optv, 5), 0, wvalue_bits("rate"))
  d = __verify_open_source(srcv, num, den, 0x34323076, 0, 320, wvalue_bits("MediaVerify.anomalies"))
  dt = (raw_load_i32(d, 116) ## f64) / (raw_load_i32(d, 112) ## f64)
  w0 = raw_load_i32(d, 100) ## i64
  h0 = raw_load_i32(d, 104) ## i64
  dw = w0 < 320 ? w0 : 320
  dh = ((h0 * dw / (w0 > 0 ? w0 : 1)) & (-2))
  if dh < 2
    dh = 2
  npix = dw * dh
  black_req = (~0.98 * (npix ## f64)).ceil ## i64
  cur = malloc(npix * 4)
  ref = malloc(npix * 4)
  events = w_array_new_empty()
  n = 0
  black_start = -1
  ref_frame = 0
  frozen = 0
  pb_b = stack_alloc(8)
  fr_b = stack_alloc(8)
  err_b = stack_alloc(8)
  cv = __qm_cv()
  while true
    r = __dec_next(d, pb_b, fr_b, err_b)
    if r < 0
      free(cur)
      free(ref)
      __dec_free(d)
      __qm_pool_pop(pool)
      __media_raise2(wvalue_bits("MediaVerify.anomalies: "), raw_load_i64(err_b, 0))
    if r == 0
      break
    pb = raw_load_i64(pb_b, 0)
    __verify_downsample_luma(pb, dw, dh, cur)
    ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), pb)
    bcnt = 0
    i = 0
    while i < npix
      if __qm_f32_load(cur, i) <= pix_th
        bcnt += 1
      i += 1
    if bcnt >= black_req
      if black_start < 0
        black_start = n
    elsif black_start >= 0
      s0 = (black_start ## f64) * dt
      s1 = (n ## f64) * dt
      if s1 - s0 >= black_min
        events = w_array_push(events, __verify_anom_ev(wvalue_bits("black"), s0, s1))
      black_start = -1
    if n == 0
      raw_memcpy(ref, cur, npix * 4)
      ref_frame = 0
      frozen = 0
    else
      diff = ~0.0
      i = 0
      while i < npix
        diff += (__qm_f32_load(cur, i) - __qm_f32_load(ref, i)).abs
        i += 1
      if diff / (npix ## f64) < noise
        frozen = 1
      else
        if frozen != 0
          s0 = (ref_frame ## f64) * dt
          s1 = (n ## f64) * dt
          if s1 - s0 >= freeze_min
            events = w_array_push(events, __verify_anom_ev(wvalue_bits("freeze"), s0, s1))
        raw_memcpy(ref, cur, npix * 4)
        ref_frame = n
        frozen = 0
    n += 1
  if black_start >= 0
    s0 = (black_start ## f64) * dt
    s1 = (n ## f64) * dt
    if s1 - s0 >= black_min
      events = w_array_push(events, __verify_anom_ev(wvalue_bits("black"), s0, s1))
  if frozen != 0
    s0 = (ref_frame ## f64) * dt
    s1 = (n ## f64) * dt
    if s1 - s0 >= freeze_min
      events = w_array_push(events, __verify_anom_ev(wvalue_bits("freeze"), s0, s1))
  free(cur)
  free(ref)
  __dec_free(d)
  __qm_pool_pop(pool)
  __qm_pair_wv(__wv_int(n), events)

# 11-tap Gaussian SSIM & 5-scale MS-SSIM
fn __ssim_g11(idx) (i64) f64
  if idx == 0 || idx == 10
    return ~0.0010283801
  if idx == 1 || idx == 9
    return ~0.0075987582
  if idx == 2 || idx == 8
    return ~0.0360007733
  if idx == 3 || idx == 7
    return ~0.1093606874
  if idx == 4 || idx == 6
    return ~0.2130055279
  ~0.2660117149

fn __ssim_hrow(ra, rb, w, ta, tb, taa, tbb, tab) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  x = 0
  while x < w
    sa = ~0.0
    sb = ~0.0
    saa = ~0.0
    sbb = ~0.0
    sab = ~0.0
    k = -5
    while k <= 5
      xx = x + k
      xx = xx < 0 ? 0 : (xx >= w ? w - 1 : xx)
      g = __ssim_g11(k + 5)
      va = __qm_f32_load(ra, xx)
      vb = __qm_f32_load(rb, xx)
      sa += g * va
      sb += g * vb
      saa += g * va * va
      sbb += g * vb * vb
      sab += g * va * vb
      k += 1
    __qm_f32_store(ta, x, sa)
    __qm_f32_store(tb, x, sb)
    __qm_f32_store(taa, x, saa)
    __qm_f32_store(tbb, x, sbb)
    __qm_f32_store(tab, x, sab)
    x += 1
  0

fn __ssim_scale(a_f32, b_f32, w, h, out24) (i64, i64, i64, i64, i64) i64
  rw = (w + 3) & (-4)
  stride5 = 5 * rw
  ring = malloc(16 * stride5 * 4)
  slot_y = stack_alloc(64)
  i = 0
  while i < 16
    raw_store_u32(slot_y, i * 4, (-1) ## u32)
    i += 1
  rslot = stack_alloc(48)
  sum_l = ~0.0
  sum_cs = ~0.0
  sum_ss = ~0.0
  c1 = ~0.0001
  c2 = ~0.0009
  y = 0
  while y < h
    k = -5
    while k <= 5
      yy = y + k
      yy = yy < 0 ? 0 : (yy >= h ? h - 1 : yy)
      sl = yy & 15
      if (raw_load_i32(slot_y, sl * 4) ## i64) != yy
        base = ring + sl * stride5 * 4
        __ssim_hrow(a_f32 + yy * w * 4, b_f32 + yy * w * 4, w, base, base + rw * 4, base + 2 * rw * 4, base + 3 * rw * 4, base + 4 * rw * 4)
        raw_store_u32(slot_y, sl * 4, yy ## u32)
      raw_store_u32(rslot, (k + 5) * 4, sl ## u32)
      k += 1
    x = 0
    while x < w
      mux = ~0.0
      muy = ~0.0
      exx = ~0.0
      eyy = ~0.0
      exy = ~0.0
      k = 0
      while k < 11
        g = __ssim_g11(k)
        sl = raw_load_i32(rslot, k * 4) ## i64
        base = ring + sl * stride5 * 4
        mux += g * __qm_f32_load(base, x)
        muy += g * __qm_f32_load(base, rw + x)
        exx += g * __qm_f32_load(base, 2 * rw + x)
        eyy += g * __qm_f32_load(base, 3 * rw + x)
        exy += g * __qm_f32_load(base, 4 * rw + x)
        k += 1
      mx2 = mux * mux
      my2 = muy * muy
      mxy = mux * muy
      sx2 = exx - mx2
      sy2 = eyy - my2
      if sx2 < ~0.0
        sx2 = ~0.0
      if sy2 < ~0.0
        sy2 = ~0.0
      sxy = exy - mxy
      lv = (~2.0 * mxy + c1) / (mx2 + my2 + c1)
      cs = (~2.0 * sxy + c2) / (sx2 + sy2 + c2)
      sum_l += lv
      sum_cs += cs
      sum_ss += lv * cs
      x += 1
    y += 1
  free(ring)
  inv = ~1.0 / ((w * h) ## f64)
  raw_store_f64(out24, 0, sum_l * inv)
  raw_store_f64(out24, 8, sum_cs * inv)
  raw_store_f64(out24, 16, sum_ss * inv)
  0

fn __yplane_to_f32(yp, ys, w, h, ten, dst_f32) (i64, i64, i64, i64, i64, i64) i64
  inv = ten != 0 ? (~1.0 / ~1023.0) : (~1.0 / ~255.0)
  y = 0
  while y < h
    r = yp + y * ys
    o = dst_f32 + y * w * 4
    x = 0
    while x < w
      v = ten != 0 ? ((raw_load_u16(r, x * 2) >> 6) ## f64) : (raw_load_u8(r, x) ## f64)
      __qm_f32_store(o, x, v * inv)
      x += 1
    y += 1
  0

fn __quality_frame_metrics(ref_y, cand_y, da, db, ea, eb, w, h, out24) (i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  npix = w * h
  mse = ~0.0
  i = 0
  while i < npix
    d0 = __qm_f32_load(ref_y, i) - __qm_f32_load(cand_y, i)
    mse += d0 * d0
    i += 1
  raw_store_f64(out24, 0, mse / (npix ## f64))
  wms = stack_alloc(40)
  raw_store_f64(wms, 0, ~0.0448)
  raw_store_f64(wms, 8, ~0.2856)
  raw_store_f64(wms, 16, ~0.3001)
  raw_store_f64(wms, 24, ~0.2363)
  raw_store_f64(wms, 32, ~0.1333)
  ls = stack_alloc(40)
  css = stack_alloc(40)
  sc_out = stack_alloc(24)
  ssim0 = ~0.0
  sw_c = w
  sh_c = h
  scales = 0
  ca = ref_y
  cb = cand_y
  s = 0
  while s < 5
    __ssim_scale(ca, cb, sw_c, sh_c, sc_out)
    lv = raw_load_f64(sc_out, 0)
    csv = raw_load_f64(sc_out, 8)
    ssv = raw_load_f64(sc_out, 16)
    if s == 0
      ssim0 = ssv
    raw_store_f64(ls, s * 8, lv < ~1.0e-10 ? ~1.0e-10 : lv)
    raw_store_f64(css, s * 8, csv < ~1.0e-10 ? ~1.0e-10 : csv)
    scales = s + 1
    if s == 4 || sw_c < 4 || sh_c < 4
      break
    nw = sw_c / 2
    nh = sh_c / 2
    na = (s & 1) != 0 ? ea : da
    nb = (s & 1) != 0 ? eb : db
    yy = 0
    while yy < nh
      r0 = ca + (2 * yy) * sw_c * 4
      r1 = r0 + sw_c * 4
      q0 = cb + (2 * yy) * sw_c * 4
      q1 = q0 + sw_c * 4
      oa = na + yy * nw * 4
      ob = nb + yy * nw * 4
      xx = 0
      while xx < nw
        __qm_f32_store(oa, xx, ~0.25 * (__qm_f32_load(r0, 2 * xx) + __qm_f32_load(r0, 2 * xx + 1) + __qm_f32_load(r1, 2 * xx) + __qm_f32_load(r1, 2 * xx + 1)))
        __qm_f32_store(ob, xx, ~0.25 * (__qm_f32_load(q0, 2 * xx) + __qm_f32_load(q0, 2 * xx + 1) + __qm_f32_load(q1, 2 * xx) + __qm_f32_load(q1, 2 * xx + 1)))
        xx += 1
      yy += 1
    ca = na
    cb = nb
    sw_c = nw
    sh_c = nh
    s += 1
  wsum = ~0.0
  s = 0
  while s < scales
    wsum += raw_load_f64(wms, s * 8)
    s += 1
  ms = ~1.0
  s = 0
  while s < scales - 1
    ms *= (raw_load_f64(css, s * 8).log * (raw_load_f64(wms, s * 8) / wsum)).exp
    s += 1
  ms *= ((raw_load_f64(ls, (scales - 1) * 8) * raw_load_f64(css, (scales - 1) * 8)).log * (raw_load_f64(wms, (scales - 1) * 8) / wsum)).exp
  raw_store_f64(out24, 8, ssim0)
  raw_store_f64(out24, 16, ms)
  0

fn w_media_quality(refv, candv, optv) (i64, i64, i64) i64
  Tungsten.export!("w_media_quality")
  __media_req_macos(wvalue_bits("w_media_quality"))
  pool = __qm_pool_push()
  ref_st = __qm_int(__qm_arr_at(optv, 0), 0, wvalue_bits("ref_start"))
  cand_st = __qm_int(__qm_arr_at(optv, 1), 0, wvalue_bits("cand_start"))
  max_f = __qm_int(__qm_arr_at(optv, 2), 0, wvalue_bits("frames"))
  fit_c = __qm_int(__qm_arr_at(optv, 3), 0, wvalue_bits("fit"))
  num = __qm_int(__qm_arr_at(optv, 4), 0, wvalue_bits("rate"))
  den = __qm_int(__qm_arr_at(optv, 5), 0, wvalue_bits("rate"))
  dr = __verify_open_source(refv, num, den, 0, ref_st, 0, wvalue_bits("MediaVerify.quality(reference)"))
  dc = __verify_open_source(candv, num, den, 0, cand_st, 0, wvalue_bits("MediaVerify.quality(candidate)"))
  w = raw_load_i32(dc, 100) ## i64
  h = raw_load_i32(dc, 104) ## i64
  rw = raw_load_i32(dr, 100) ## i64
  rh = raw_load_i32(dr, 104) ## i64
  need_sc = (rw != w || rh != h || fit_c != 0) ? 1 : 0
  py = stack_alloc(192)
  raw_memset(py, 0, 192)
  scaled_y = 0
  err_b = stack_alloc(8)
  if need_sc != 0
    crop = stack_alloc(32)
    rect = stack_alloc(16)
    __verify_fit_geom(rw, rh, w, h, fit_c, crop, rect)
    fy = stack_alloc(8)
    raw_store_u32(fy, 0, 16)
    if __media_scale_plan(py, 1, 0, 0, rw, rh, w, h, crop, rect, 1, 1, ~0.5, ~0.5, 1, 1, ~0.5, ~0.5, fy, 10, err_b) != 0
      __dec_free(dr)
      __dec_free(dc)
      __qm_pool_pop(pool)
      __media_raise2(wvalue_bits("MediaVerify.quality: "), raw_load_i64(err_b, 0))
    raw_store_u32(py, 148, 10)
    raw_store_u32(py, 44, 0)
    scaled_y = calloc(w * h, 2)
  npix = w * h
  fa = malloc(npix * 4)
  fb = malloc(npix * 4)
  qpix = npix / 4 + 16
  da = malloc(qpix * 4)
  db = malloc(qpix * 4)
  ea = malloc(qpix * 4)
  eb = malloc(qpix * 4)
  sum_ssim = ~0.0
  min_ssim = ~1.0
  sum_ms = ~0.0
  min_ms = ~1.0
  sum_mse = ~0.0
  n = 0
  pbr_b = stack_alloc(8)
  pbc_b = stack_alloc(8)
  fr_b = stack_alloc(8)
  fc_b = stack_alloc(8)
  m_out = stack_alloc(24)
  cv = __qm_cv()
  while max_f <= 0 || n < max_f
    rr = __dec_next(dr, pbr_b, fr_b, err_b)
    rc = rr >= 0 ? __dec_next(dc, pbc_b, fc_b, err_b) : -1
    if rr < 0 || rc < 0
      if rr > 0
        ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), raw_load_i64(pbr_b, 0))
      free(fa); free(fb); free(da); free(db); free(ea); free(eb); free(scaled_y)
      if need_sc != 0
        __media_scale_free(py)
      __dec_free(dr); __dec_free(dc)
      __qm_pool_pop(pool)
      __media_raise2(wvalue_bits("MediaVerify.quality: "), raw_load_i64(err_b, 0))
    if rr == 0 || rc == 0
      if rr > 0
        ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), raw_load_i64(pbr_b, 0))
      if rc > 0
        ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), raw_load_i64(pbc_b, 0))
      break
    pbr = raw_load_i64(pbr_b, 0)
    pbc = raw_load_i64(pbc_b, 0)
    ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), pbr, 1)
    ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), pbc, 1)
    ry = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pbr, 0)
    rys = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pbr, 0)
    rten = ((ffi_call_i32_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetPixelFormatType")), pbr) ## u64) & 0xFFFF_FFFF) != 0x34323076 ? 1 : 0
    if need_sc != 0
      __media_scale_run(py, 1, ry, rys, rys * rh, scaled_y, w * 2, w * 2 * h, err_b)
      __yplane_to_f32(scaled_y, w * 2, w, h, 1, fa)
    else
      __yplane_to_f32(ry, rys, w, h, rten, fa)
    cy = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pbc, 0)
    cys = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pbc, 0)
    cten = ((ffi_call_i32_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetPixelFormatType")), pbc) ## u64) & 0xFFFF_FFFF) != 0x34323076 ? 1 : 0
    __yplane_to_f32(cy, cys, w, h, cten, fb)
    ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pbc, 1)
    ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pbr, 1)
    ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), pbr)
    ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), pbc)
    __quality_frame_metrics(fa, fb, da, db, ea, eb, w, h, m_out)
    mse = raw_load_f64(m_out, 0)
    ssim0 = raw_load_f64(m_out, 8)
    ms = raw_load_f64(m_out, 16)
    sum_mse += mse
    sum_ssim += ssim0
    if ssim0 < min_ssim
      min_ssim = ssim0
    sum_ms += ms
    if ms < min_ms
      min_ms = ms
    n += 1
  free(fa); free(fb); free(da); free(db); free(ea); free(eb); free(scaled_y)
  if need_sc != 0
    __media_scale_free(py)
  __dec_free(dr); __dec_free(dc)
  __qm_pool_pop(pool)
  if n <= 0
    w_raise(wvalue_bits("MediaVerify.quality: zero overlapping frames decoded"))
  mean_mse = sum_mse / (n ## f64)
  psnr = mean_mse <= ~1.0e-12 ? ~99.0 : (-~10.0 * (mean_mse.log / ~2.30258509299404568402))
  out = w_array_new_empty()
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("frames"), __wv_int(n)))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("ssim"), __wv_float(sum_ssim / (n ## f64))))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("min_ssim"), __wv_float(min_ssim)))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("ms_ssim"), __wv_float(sum_ms / (n ## f64))))
  out = w_array_push(out, __qm_pair_wv(wvalue_bits("min_ms_ssim"), __wv_float(min_ms)))
  w_array_push(out, __qm_pair_wv(wvalue_bits("psnr_y"), __wv_float(psnr)))

fn __dec_open_mem(segs_arr, nseg, err_out) (i64, i64, i64) i64
  d = calloc(1, 256)
  mu = calloc(1, 64)
  pthread_mutex_init(mu, 0)
  raw_store_u64(d, 216, mu ## u64)
  raw_store_u32(d, 208, 64)
  raw_store_u64(d, 192, calloc(64, 16) ## u64)
  raw_store_u64(d, 48, segs_arr ## u64)
  raw_store_u32(d, 44, nseg ## u32)
  s0 = raw_load_i64(segs_arr, 0)
  codec = (raw_load_u32(s0, 0) ## u64) & 0xFFFF_FFFF
  raw_store_u32(d, 100, raw_load_u32(s0, 4))
  raw_store_u32(d, 104, raw_load_u32(s0, 8))
  raw_store_u32(d, 112, raw_load_u32(s0, 12))
  raw_store_u32(d, 116, raw_load_u32(s0, 16))
  raw_store_u32(d, 144, codec ## u32)
  pix = (codec == 0x6170636E || codec == 0x61706368 || codec == 0x61706373 || codec == 0x6170636F) ? 0x78343232 : 0x78343230
  raw_store_u32(d, 96, pix ## u32)
  raw_store_u64(d, 128, (-1) ## u64)
  d

fn w_media_quality_search(srcv, ratesv, spec) (i64, i64, i64) i64
  Tungsten.export!("w_media_quality_search")
  __media_req_macos(wvalue_bits("w_media_quality_search"))
  pool = __qm_pool_push()
  if !__wv_is_array?(ratesv) || (WArrayMetaView.at(__wv_arr_ptr(ratesv))$size ## i64) == 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("MediaVerify.quality_search: rates must be a non-empty Array"))
  nrates = WArrayMetaView.at(__wv_arr_ptr(ratesv))$size ## i64
  clipsv = __trans_spec_get(spec, wvalue_bits("clips"))
  if !__wv_is_array?(clipsv) || (WArrayMetaView.at(__wv_arr_ptr(clipsv))$size ## i64) == 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("MediaVerify.quality_search: clips must be a non-empty Array"))
  nclips = WArrayMetaView.at(__wv_arr_ptr(clipsv))$size ## i64
  ratev = __trans_spec_get(spec, wvalue_bits("rate"))
  num = __qm_int(__qm_arr_at(ratev, 0), 24, wvalue_bits("rate"))
  den = __qm_int(__qm_arr_at(ratev, 1), 1, wvalue_bits("rate"))
  w = __qm_int(__trans_spec_get(spec, wvalue_bits("width")), 0, wvalue_bits("width"))
  h = __qm_int(__trans_spec_get(spec, wvalue_bits("height")), 0, wvalue_bits("height"))
  fit_c = __qm_int(__trans_spec_get(spec, wvalue_bits("fit")), 0, wvalue_bits("fit"))
  gop = __qm_int(__trans_spec_get(spec, wvalue_bits("gop")), 48, wvalue_bits("gop"))
  if gop < 1
    gop = 1
  reord_v = __trans_spec_get(spec, wvalue_bits("reorder"))
  reord = reord_v == 0 ? 1 : __qm_truthy(reord_v)
  spd = __qm_truthy(__trans_spec_get(spec, wvalue_bits("speed")))
  min_ssim_req = __qm_num_or(__trans_spec_get(spec, wvalue_bits("min_ssim")), ~0.0, wvalue_bits("min_ssim"))
  min_ms_req = __qm_num_or(__trans_spec_get(spec, wvalue_bits("min_ms_ssim")), ~0.0, wvalue_bits("min_ms_ssim"))
  min_psnr_req = __qm_num_or(__trans_spec_get(spec, wvalue_bits("min_psnr")), ~0.0, wvalue_bits("min_psnr"))
  codec_s = stack_alloc(32)
  filt_s = stack_alloc(32)
  __qm_str_copy(__trans_spec_get(spec, wvalue_bits("codec")), codec_s, 32)
  if raw_load_u8(codec_s, 0) == 0
    raw_memcpy(codec_s, __qm_cstr(wvalue_bits("hevc10")), 7)
  __qm_str_copy(__trans_spec_get(spec, wvalue_bits("filter")), filt_s, 32)
  filt = __media_filter_id(filt_s)
  if filt < 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("MediaVerify.quality_search: unknown filter"))

  # clips array: each 32B {start(i64), want(i64), n(i64), pbs(ptr), ref_y(ptr)} -> 40B per clip
  clips = calloc(nclips, 40)
  ci = 0
  while ci < nclips
    ce = __qm_arr_at(clipsv, ci)
    raw_store_u64(clips + ci * 40, 0, __qm_int(__qm_arr_at(ce, 0), 0, wvalue_bits("clip start")) ## u64)
    wf = __qm_int(__qm_arr_at(ce, 1), 24, wvalue_bits("clip frames"))
    raw_store_u64(clips + ci * 40, 8, (wf < 1 ? 1 : wf) ## u64)
    ci += 1

  r0_v = __qm_arr_at(ratesv, 0)
  pbr = __wv_is_array?(r0_v) ? __qm_int(__qm_arr_at(r0_v, 0), 1_000_000, wvalue_bits("bitrate")) : __qm_int(r0_v, 1_000_000, wvalue_bits("bitrate"))
  plvl = stack_alloc(16)
  raw_store_u8(plvl, 0, 0)
  if __wv_is_array?(r0_v)
    __qm_str_copy(__qm_arr_at(r0_v, 1), plvl, 16)
  err_b = stack_alloc(8)
  probe_enc = __media_enc_open(codec_s, w, h, num, den, -~1.0, pbr > 0 ? pbr : 1_000_000, gop, __qm_cstr(wvalue_bits("rgba")), __qm_cstr(wvalue_bits("left")), reord, spd, raw_load_u8(plvl, 0) != 0 ? plvl : 0, err_b)
  if probe_enc == 0
    free(clips)
    __qm_pool_pop(pool)
    __media_raise2(wvalue_bits("MediaVerify.quality_search: "), raw_load_i64(err_b, 0))
  enc_cidx = raw_load_i64(probe_enc, 8)
  enc_bits = __media_codec_bits(enc_cidx)
  enc_vsub = __media_codec_vsub(enc_cidx)
  npix = w * h
  cv = __qm_cv()

  ci = 0
  while ci < nclips
    cp_e = clips + ci * 40
    cl_st = raw_load_i64(cp_e, 0)
    cl_want = raw_load_i64(cp_e, 8)
    dr = __verify_open_source(srcv, num, den, 0, cl_st, 0, wvalue_bits("MediaVerify.quality_search"))
    drw = raw_load_i32(dr, 100) ## i64
    drh = raw_load_i32(dr, 104) ## i64
    svsub = __dec_vsub(dr)
    sit = raw_load_i32(dr, 124) ## i64
    osx = sit == 1 ? ~1.0 : ~0.5
    osy = (svsub == 1 || sit == 2) ? ~0.5 : ~1.0
    ody = enc_vsub == 2 ? ~1.0 : ~0.5
    crop = stack_alloc(32)
    rect = stack_alloc(16)
    __verify_fit_geom(drw, drh, w, h, fit_c, crop, rect)
    fy = stack_alloc(8)
    fc = stack_alloc(8)
    raw_store_u32(fy, 0, 16)
    raw_store_u32(fc, 0, 0x8080)
    py = stack_alloc(192)
    pc = stack_alloc(192)
    __media_scale_plan(py, 1, 0, filt, drw, drh, w, h, crop, rect, 1, 1, ~0.5, ~0.5, 1, 1, ~0.5, ~0.5, fy, enc_bits, err_b)
    __media_scale_plan(pc, 2, 0, filt, (drw + 1) / 2, (drh + svsub - 1) / svsub, w / 2, h / enc_vsub, crop, rect, 2, svsub, osx, osy, 2, enc_vsub, ~0.5, ody, fc, enc_bits, err_b)
    raw_store_u32(py, 148, 10)
    raw_store_u32(pc, 148, 10)
    raw_store_u32(py, 44, 0)
    raw_store_u32(pc, 44, 0)
    pbs = calloc(cl_want, 8)
    ref_ys = calloc(cl_want, 8)
    raw_store_u64(cp_e, 24, pbs ## u64)
    raw_store_u64(cp_e, 32, ref_ys ## u64)
    cl_n = 0
    spb_b = stack_alloc(8)
    fidx_b = stack_alloc(8)
    prev_pb = 0
    while cl_n < cl_want
      rr = __dec_next(dr, spb_b, fidx_b, err_b)
      spb = 0
      if rr <= 0
        if prev_pb == 0
          break
        spb = ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRetain")), prev_pb)
      else
        spb = raw_load_i64(spb_b, 0)
        if prev_pb != 0
          ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), prev_pb)
        prev_pb = ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRetain")), spb)
        if raw_load_i64(fidx_b, 0) < cl_st + cl_n
          ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), spb)
          next
      dpb = __media_enc_buffer(probe_enc)
      ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), spb, 1)
      ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), dpb, 0)
      sy = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), spb, 0)
      sc_p = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), spb, 1)
      sys = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), spb, 0)
      scs = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), spb, 1)
      dy = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), dpb, 0)
      dc_p = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), dpb, 1)
      dys = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), dpb, 0)
      dcs = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), dpb, 1)
      if drw == w && drh == h && fit_c == 0
        __trans_plane_copy(sy, sys, dy, dys, w, h, 10, enc_bits)
        __trans_plane_copy(sc_p, scs, dc_p, dcs, (raw_load_i32(pc, 20) ## i64) * 2, raw_load_i32(pc, 24) ## i64, 10, enc_bits)
      else
        __media_scale_run(py, 1, sy, sys, sys * drh, dy, dys, dys * h, err_b)
        __media_scale_run(pc, 1, sc_p, scs, scs * ((drh + svsub - 1) / svsub), dc_p, dcs, dcs * (h / enc_vsub), err_b)
      rf = malloc(npix * 4)
      if enc_bits == 10
        __yplane_to_f32(dy, dys, w, h, 1, rf)
      elsif drw == w && drh == h && fit_c == 0
        __yplane_to_f32(sy, sys, w, h, 1, rf)
      else
        __yplane_to_f32(dy, dys, w, h, 0, rf)
      ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), dpb, 0)
      ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), spb, 1)
      ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), spb)
      raw_store_u64(pbs, cl_n * 8, dpb ## u64)
      raw_store_u64(ref_ys, cl_n * 8, rf ## u64)
      cl_n += 1
    if prev_pb != 0
      ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), prev_pb)
    raw_store_u64(cp_e, 16, cl_n ## u64)
    __media_scale_free(py)
    __media_scale_free(pc)
    __dec_free(dr)
    ci += 1
  __media_enc_free(probe_enc)

  qpix = npix / 4 + 16
  cand_y = malloc(npix * 4)
  da = malloc(qpix * 4)
  db = malloc(qpix * 4)
  ea = malloc(qpix * 4)
  eb = malloc(qpix * 4)
  trials_out = w_array_new_empty()
  lo = 0
  hi = nrates - 1
  chosen = -1
  lvl_b = stack_alloc(16)
  m_out = stack_alloc(24)
  pbc_b = stack_alloc(8)
  fc_b = stack_alloc(8)

  while lo <= hi
    mid = (lo + hi) / 2
    re = __qm_arr_at(ratesv, mid)
    bitrate = 0
    raw_store_u8(lvl_b, 0, 0)
    if __wv_is_array?(re)
      bitrate = __qm_int(__qm_arr_at(re, 0), 0, wvalue_bits("bitrate"))
      __qm_str_copy(__qm_arr_at(re, 1), lvl_b, 16)
    else
      bitrate = __qm_int(re, 0, wvalue_bits("bitrate"))
    trial_ok = 1
    clip_rows = w_array_new_empty()
    ci = 0
    while ci < nclips
      cp_e = clips + ci * 40
      cl_n = raw_load_i64(cp_e, 16)
      pbs = raw_load_i64(cp_e, 24)
      ref_ys = raw_load_i64(cp_e, 32)
      enc = __media_enc_open(codec_s, w, h, num, den, -~1.0, bitrate, gop, __qm_cstr(wvalue_bits("rgba")), __qm_cstr(wvalue_bits("left")), reord, spd, raw_load_u8(lvl_b, 0) != 0 ? lvl_b : 0, err_b)
      if enc == 0
        __media_raise2(wvalue_bits("MediaVerify.quality_search: "), raw_load_i64(err_b, 0))
      max_segs = (cl_n + gop - 1) / gop + 1
      segs = calloc(max_segs, 8)
      nseg = 0
      seg_f = 0
      f = 0
      while f < cl_n
        ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferRetain")), raw_load_i64(pbs, f * 8))
        __media_enc_submit(enc, raw_load_i64(pbs, f * 8))
        seg_f += 1
        if seg_f == gop
          sg = __media_enc_cut(enc)
          if sg != 0
            raw_store_u64(segs, nseg * 8, sg ## u64)
            nseg += 1
          seg_f = 0
        f += 1
      if seg_f > 0
        sg = __media_enc_cut(enc)
        if sg != 0
          raw_store_u64(segs, nseg * 8, sg ## u64)
          nseg += 1
      k = 0
      while k < nseg
        __media_seg_finish(raw_load_i64(segs, k * 8), err_b)
        k += 1
      __media_enc_free(enc)
      dc = __dec_open_mem(segs, nseg, err_b)
      sum_ssim = ~0.0
      min_ssim = ~1.0
      sum_ms = ~0.0
      min_ms = ~1.0
      sum_mse = ~0.0
      nf = 0
      while nf < cl_n
        rc = __dec_next(dc, pbc_b, fc_b, err_b)
        if rc <= 0
          break
        pbc = raw_load_i64(pbc_b, 0)
        ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), pbc, 1)
        cy = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pbc, 0)
        cys = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pbc, 0)
        cten = ((ffi_call_i32_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetPixelFormatType")), pbc) ## u64) & 0xFFFF_FFFF) != 0x34323076 ? 1 : 0
        __yplane_to_f32(cy, cys, w, h, cten, cand_y)
        ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pbc, 1)
        ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), pbc)
        __quality_frame_metrics(raw_load_i64(ref_ys, nf * 8), cand_y, da, db, ea, eb, w, h, m_out)
        mse = raw_load_f64(m_out, 0)
        ssim0 = raw_load_f64(m_out, 8)
        ms = raw_load_f64(m_out, 16)
        sum_mse += mse
        sum_ssim += ssim0
        if ssim0 < min_ssim
          min_ssim = ssim0
        sum_ms += ms
        if ms < min_ms
          min_ms = ms
        nf += 1
      __dec_free(dc)
      mean_mse = sum_mse / (nf ## f64)
      psnr = mean_mse <= ~1.0e-12 ? ~99.0 : (-~10.0 * (mean_mse.log / ~2.30258509299404568402))
      mean_ssim = sum_ssim / (nf ## f64)
      mean_ms = sum_ms / (nf ## f64)
      sok = 1
      if min_ssim_req > ~0.0 && mean_ssim < min_ssim_req
        sok = 0
      if min_ms_req > ~0.0 && mean_ms < min_ms_req
        sok = 0
      if min_psnr_req > ~0.0 && psnr < min_psnr_req
        sok = 0
      crow = w_array_new_empty()
      crow = w_array_push(crow, __wv_int(ci))
      crow = w_array_push(crow, __wv_int(nf))
      crow = w_array_push(crow, __wv_float(mean_ssim))
      crow = w_array_push(crow, __wv_float(min_ssim))
      crow = w_array_push(crow, __wv_float(mean_ms))
      crow = w_array_push(crow, __wv_float(min_ms))
      crow = w_array_push(crow, __wv_float(psnr))
      crow = w_array_push(crow, sok != 0 ? 2 : 1)
      clip_rows = w_array_push(clip_rows, crow)
      if sok == 0
        trial_ok = 0
        break
      ci += 1
    trow = w_array_new_empty()
    trow = w_array_push(trow, __wv_int(mid))
    trow = w_array_push(trow, __wv_int(bitrate))
    trow = w_array_push(trow, trial_ok != 0 ? 2 : 1)
    trow = w_array_push(trow, clip_rows)
    trials_out = w_array_push(trials_out, trow)
    if trial_ok != 0
      chosen = mid
      hi = mid - 1
    else
      lo = mid + 1

  free(cand_y); free(da); free(db); free(ea); free(eb)
  ci = 0
  while ci < nclips
    cp_e = clips + ci * 40
    cl_n = raw_load_i64(cp_e, 16)
    pbs = raw_load_i64(cp_e, 24)
    ref_ys = raw_load_i64(cp_e, 32)
    f = 0
    while f < cl_n
      ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferRelease")), raw_load_i64(pbs, f * 8))
      free(raw_load_i64(ref_ys, f * 8))
      f += 1
    free(pbs); free(ref_ys)
    ci += 1
  free(clips)
  __qm_pool_pop(pool)
  __qm_pair_wv(__wv_int(chosen), trials_out)

fn __yuv10_to_rgb(yp, ys, cp, cs, dst, w, h, vsub, depth) (i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ch_h = (h + vsub - 1) / vsub
  cw_pairs = (w + 1) / 2
  y = 0
  while y < h
    yr = yp + y * ys
    cy0 = y / vsub
    cy1 = cy0
    wy = ~0.0
    if vsub == 2
      pos = ((y ## f64) + ~0.5 - ~1.0) * ~0.5
      base = pos.floor ## i64
      wy = pos - (base ## f64)
      cy0 = base < 0 ? 0 : (base >= ch_h ? ch_h - 1 : base)
      cy1 = base + 1 < 0 ? 0 : (base + 1 >= ch_h ? ch_h - 1 : base + 1)
    cr0 = cp + cy0 * cs
    cr1 = cp + cy1 * cs
    out_r = dst + y * w * (depth == 16 ? 6 : 3)
    x = 0
    while x < w
      y10 = (raw_load_u16(yr, x * 2) >> 6) ## f64
      cx0 = x / 2
      cx1 = (x & 1) != 0 ? (cx0 + 1 < cw_pairs ? cx0 + 1 : cx0) : cx0
      cb0 = ~0.0
      crv0 = ~0.0
      if (x & 1) != 0
        b00 = (raw_load_u16(cr0, 4 * cx0) >> 6) ## f64
        b01 = (raw_load_u16(cr0, 4 * cx1) >> 6) ## f64
        r00 = (raw_load_u16(cr0, 4 * cx0 + 2) >> 6) ## f64
        r01 = (raw_load_u16(cr0, 4 * cx1 + 2) >> 6) ## f64
        if vsub == 2
          b10 = (raw_load_u16(cr1, 4 * cx0) >> 6) ## f64
          b11 = (raw_load_u16(cr1, 4 * cx1) >> 6) ## f64
          r10 = (raw_load_u16(cr1, 4 * cx0 + 2) >> 6) ## f64
          r11 = (raw_load_u16(cr1, 4 * cx1 + 2) >> 6) ## f64
          cb0 = (~1.0 - wy) * ~0.5 * (b00 + b01) + wy * ~0.5 * (b10 + b11)
          crv0 = (~1.0 - wy) * ~0.5 * (r00 + r01) + wy * ~0.5 * (r10 + r11)
        else
          cb0 = ~0.5 * (b00 + b01)
          crv0 = ~0.5 * (r00 + r01)
      elsif vsub == 2
        cb0 = (~1.0 - wy) * ((raw_load_u16(cr0, 4 * cx0) >> 6) ## f64) + wy * ((raw_load_u16(cr1, 4 * cx0) >> 6) ## f64)
        crv0 = (~1.0 - wy) * ((raw_load_u16(cr0, 4 * cx0 + 2) >> 6) ## f64) + wy * ((raw_load_u16(cr1, 4 * cx0 + 2) >> 6) ## f64)
      else
        cb0 = (raw_load_u16(cr0, 4 * cx0) >> 6) ## f64
        crv0 = (raw_load_u16(cr0, 4 * cx0 + 2) >> 6) ## f64
      yn = (y10 - ~64.0) / ~876.0
      cbn = (cb0 - ~512.0) / ~896.0
      crn = (crv0 - ~512.0) / ~896.0
      rf = yn + ~1.5748 * crn
      gf = yn - ~0.18732427293064876 * cbn - ~0.46812427293064876 * crn
      bf = yn + ~1.8556 * cbn
      rf = rf < ~0.0 ? ~0.0 : (rf > ~1.0 ? ~1.0 : rf)
      gf = gf < ~0.0 ? ~0.0 : (gf > ~1.0 ? ~1.0 : gf)
      bf = bf < ~0.0 ? ~0.0 : (bf > ~1.0 ? ~1.0 : bf)
      if depth == 16
        ru = (rf * ~65535.0 + ~0.5).floor ## i64
        gu = (gf * ~65535.0 + ~0.5).floor ## i64
        bu = (bf * ~65535.0 + ~0.5).floor ## i64
        __qm_put_le16(out_r, x * 6, ru)
        __qm_put_le16(out_r, x * 6 + 2, gu)
        __qm_put_le16(out_r, x * 6 + 4, bu)
      else
        raw_store_u8(out_r, x * 3, ((rf * ~255.0 + ~0.5).floor ## i64) ## u8)
        raw_store_u8(out_r, x * 3 + 1, ((gf * ~255.0 + ~0.5).floor ## i64) ## u8)
        raw_store_u8(out_r, x * 3 + 2, ((bf * ~255.0 + ~0.5).floor ## i64) ## u8)
      x += 1
    y += 1
  0

fn __extract_pb_to_rgb_bytes(d, pb, req_w, req_h, fit_c, depth, err_b) (i64, i64, i64, i64, i64, i64, i64) i64
  sw = raw_load_i32(d, 100) ## i64
  sh = raw_load_i32(d, 104) ## i64
  dw = req_w > 0 ? req_w : sw
  dh = req_h > 0 ? req_h : sh
  svsub = __dec_vsub(d)
  need_sc = (dw != sw || dh != sh || fit_c != 0) ? 1 : 0
  bytes = w_bytes_new(dw * dh * (depth == 16 ? 6 : 3))
  dst_ptr = WArrayMetaView.at(__wv_arr_ptr(bytes))$slots ## i64
  cv = __qm_cv()
  ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), pb, 1)
  yp = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pb, 0)
  cp = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pb, 1)
  ys = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, 0)
  cs = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, 1)
  if need_sc == 0
    __yuv10_to_rgb(yp, ys, cp, cs, dst_ptr, dw, dh, svsub, depth)
    ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pb, 1)
    return bytes
  py = stack_alloc(192)
  pc = stack_alloc(192)
  crop = stack_alloc(32)
  rect = stack_alloc(16)
  __verify_fit_geom(sw, sh, dw, dh, fit_c, crop, rect)
  fy = stack_alloc(8)
  fc = stack_alloc(8)
  raw_store_u32(fy, 0, 16)
  raw_store_u32(fc, 0, 0x8080)
  sit = raw_load_i32(d, 124) ## i64
  osx = sit == 1 ? ~1.0 : ~0.5
  osy = (svsub == 1 || sit == 2) ? ~0.5 : ~1.0
  if __media_scale_plan(py, 1, 0, 0, sw, sh, dw, dh, crop, rect, 1, 1, ~0.5, ~0.5, 1, 1, ~0.5, ~0.5, fy, 10, err_b) != 0
    ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pb, 1)
    return 0
  if __media_scale_plan(pc, 2, 0, 0, (sw + 1) / 2, (sh + svsub - 1) / svsub, (dw + 1) / 2, dh, crop, rect, 2, svsub, osx, osy, 2, 1, ~0.5, ~0.5, fc, 10, err_b) != 0
    __media_scale_free(py)
    ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pb, 1)
    return 0
  raw_store_u32(py, 148, 10)
  raw_store_u32(pc, 148, 10)
  raw_store_u32(py, 44, 0)
  raw_store_u32(pc, 44, 0)
  dys = dw * 2
  dcs = ((dw + 1) / 2) * 4
  sy_b = malloc(dys * dh)
  sc_b = malloc(dcs * dh)
  b1 = __media_scale_run(py, 1, yp, ys, ys * sh, sy_b, dys, dys * dh, err_b)
  b2 = b1 < 0 ? b1 : __media_scale_run(pc, 1, cp, cs, cs * ((sh + svsub - 1) / svsub), sc_b, dcs, dcs * dh, err_b)
  ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pb, 1)
  __media_scale_free(py)
  __media_scale_free(pc)
  if b2 < 0
    free(sy_b); free(sc_b)
    return 0
  __yuv10_to_rgb(sy_b, dys, sc_b, dcs, dst_ptr, dw, dh, 1, depth)
  free(sy_b); free(sc_b)
  bytes

fn w_media_extract_frames(srcv, framesv, optv) (i64, i64, i64) i64
  Tungsten.export!("w_media_extract_frames")
  __media_req_macos(wvalue_bits("w_media_extract_frames"))
  if !__wv_is_array?(framesv)
    w_raise(wvalue_bits("MediaVerify.extract_frames: frames must be an Array"))
  nf = WArrayMetaView.at(__wv_arr_ptr(framesv))$size ## i64
  if nf == 0
    return w_array_new_empty()
  pool = __qm_pool_push()
  req_w = __qm_int(__qm_arr_at(optv, 0), 0, wvalue_bits("width"))
  req_h = __qm_int(__qm_arr_at(optv, 1), 0, wvalue_bits("height"))
  fit_c = __qm_int(__qm_arr_at(optv, 2), 0, wvalue_bits("fit"))
  depth = __qm_int(__qm_arr_at(optv, 3), 8, wvalue_bits("depth"))
  num = __qm_int(__qm_arr_at(optv, 4), 0, wvalue_bits("rate"))
  den = __qm_int(__qm_arr_at(optv, 5), 0, wvalue_bits("rate"))
  if depth != 8 && depth != 16
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("MediaVerify.extract_frames: depth must be 8 or 16"))
  first_w = __qm_int(__qm_arr_at(framesv, 0), 0, wvalue_bits("frame"))
  if first_w < 0
    first_w = 0
  d = __verify_open_source(srcv, num, den, 0, first_w, 0, wvalue_bits("MediaVerify.extract_frames"))
  out = w_array_new_empty()
  cur_pb = 0
  cur_fr = -1
  pb_b = stack_alloc(8)
  fr_b = stack_alloc(8)
  err_b = stack_alloc(8)
  cv = __qm_cv()
  i = 0
  while i < nf
    want = __qm_int(__qm_arr_at(framesv, i), 0, wvalue_bits("frame"))
    if want < 0
      want = 0
    if (i > 0 && want < cur_fr) || (cur_fr >= 0 && want - cur_fr > 300)
      if cur_pb != 0
        ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), cur_pb)
        cur_pb = 0
      __dec_free(d)
      d = __verify_open_source(srcv, num, den, 0, want, 0, wvalue_bits("MediaVerify.extract_frames"))
      cur_fr = -1
    while cur_fr < want
      r = __dec_next(d, pb_b, fr_b, err_b)
      if r < 0
        if cur_pb != 0
          ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), cur_pb)
        __dec_free(d)
        __qm_pool_pop(pool)
        __media_raise2(wvalue_bits("MediaVerify.extract_frames: "), raw_load_i64(err_b, 0))
      if r == 0
        break
      if cur_pb != 0
        ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), cur_pb)
      cur_pb = raw_load_i64(pb_b, 0)
      cur_fr = raw_load_i64(fr_b, 0)
    if cur_pb == 0
      __dec_free(d)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("MediaVerify.extract_frames: could not decode frame"))
    b_wv = __extract_pb_to_rgb_bytes(d, cur_pb, req_w, req_h, fit_c, depth, err_b)
    if b_wv == 0
      ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), cur_pb)
      __dec_free(d)
      __qm_pool_pop(pool)
      __media_raise2(wvalue_bits("MediaVerify.extract_frames: "), raw_load_i64(err_b, 0))
    out = w_array_push(out, b_wv)
    i += 1
  if cur_pb != 0
    ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), cur_pb)
  __dec_free(d)
  __qm_pool_pop(pool)
  out

fn w_media_video_scan(srcv, optv, reqsv) (i64, i64, i64) i64
  Tungsten.export!("w_media_video_scan")
  __media_req_macos(wvalue_bits("w_media_video_scan"))
  pool = __qm_pool_push()
  want_anom = __qm_truthy(__qm_arr_at(optv, 0))
  black_min = __qm_num_or(__qm_arr_at(optv, 1), ~1.0, wvalue_bits("black_min"))
  freeze_min = __qm_num_or(__qm_arr_at(optv, 2), ~3.0, wvalue_bits("freeze_min"))
  noise = __qm_num_or(__qm_arr_at(optv, 3), ~0.001, wvalue_bits("noise"))
  pix_th = __qm_num_or(__qm_arr_at(optv, 4), ~0.10, wvalue_bits("pix_th"))
  num = __qm_int(__qm_arr_at(optv, 5), 0, wvalue_bits("rate"))
  den = __qm_int(__qm_arr_at(optv, 6), 0, wvalue_bits("rate"))
  nreq = __wv_is_array?(reqsv) ? (WArrayMetaView.at(__wv_arr_ptr(reqsv))$size ## i64) : 0
  # AScanReq (32B): [0] frame(i64), [8] req_w(i32), [12] req_h(i32), [16] fit(i32), [20] depth(i32), [24] orig_idx(i32)
  reqs = nreq > 0 ? calloc(nreq, 32) : 0
  i = 0
  while i < nreq
    rv = __qm_arr_at(reqsv, i)
    f = __qm_int(__qm_arr_at(rv, 0), 0, wvalue_bits("frame"))
    rp = reqs + i * 32
    raw_store_u64(rp, 0, (f < 0 ? 0 : f) ## u64)
    raw_store_u32(rp, 8, __qm_int(__qm_arr_at(rv, 1), 0, wvalue_bits("width")) ## u32)
    raw_store_u32(rp, 12, __qm_int(__qm_arr_at(rv, 2), 0, wvalue_bits("height")) ## u32)
    raw_store_u32(rp, 16, __qm_int(__qm_arr_at(rv, 3), 0, wvalue_bits("fit")) ## u32)
    dp = __qm_int(__qm_arr_at(rv, 4), 8, wvalue_bits("depth"))
    if dp != 8 && dp != 16
      free(reqs)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("MediaVerify.video_scan: depth must be 8 or 16"))
    raw_store_u32(rp, 20, dp ## u32)
    raw_store_u32(rp, 24, i ## u32)
    i += 1
  tmp_r = stack_alloc(32)
  i = 1
  while i < nreq
    raw_memcpy(tmp_r, reqs + i * 32, 32)
    vf = raw_load_i64(tmp_r, 0)
    j = i - 1
    while j >= 0 && raw_load_i64(reqs + j * 32, 0) > vf
      raw_memcpy(reqs + (j + 1) * 32, reqs + j * 32, 32)
      j -= 1
    raw_memcpy(reqs + (j + 1) * 32, tmp_r, 32)
    i += 1

  start_f = (want_anom == 0 && nreq > 0) ? raw_load_i64(reqs, 0) : 0
  d = (want_anom != 0 && nreq == 0) ? __verify_open_source(srcv, num, den, 0x34323076, start_f, 320, wvalue_bits("MediaVerify.video_scan")) : __verify_open_source(srcv, num, den, 0, start_f, 0, wvalue_bits("MediaVerify.video_scan"))
  dt = (raw_load_i32(d, 116) ## f64) / (raw_load_i32(d, 112) ## f64)
  w0 = raw_load_i32(d, 100) ## i64
  h0 = raw_load_i32(d, 104) ## i64
  dw = w0 < 320 ? w0 : 320
  dh = ((h0 * dw / (w0 > 0 ? w0 : 1)) & (-2))
  if dh < 2
    dh = 2
  npix = dw * dh
  black_req = (~0.98 * (npix ## f64)).ceil ## i64
  cur = want_anom != 0 ? malloc(npix * 4) : 0
  ref = want_anom != 0 ? malloc(npix * 4) : 0
  extracted = nreq > 0 ? calloc(nreq, 8) : 0
  events = w_array_new_empty()
  n = 0
  black_start = -1
  ref_frame = 0
  frozen = 0
  req_i = 0
  last_pb = 0
  pb_b = stack_alloc(8)
  fr_b = stack_alloc(8)
  err_b = stack_alloc(8)
  cv = __qm_cv()

  while true
    if want_anom == 0 && req_i >= nreq
      break
    r = __dec_next(d, pb_b, fr_b, err_b)
    if r < 0
      if last_pb != 0
        ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), last_pb)
      free(cur); free(ref); free(reqs); free(extracted)
      __dec_free(d)
      __qm_pool_pop(pool)
      __media_raise2(wvalue_bits("MediaVerify.video_scan: "), raw_load_i64(err_b, 0))
    if r == 0
      break
    pb = raw_load_i64(pb_b, 0)
    frame = raw_load_i64(fr_b, 0)
    if want_anom != 0
      __verify_downsample_luma(pb, dw, dh, cur)
      bcnt = 0
      k = 0
      while k < npix
        if __qm_f32_load(cur, k) <= pix_th
          bcnt += 1
        k += 1
      if bcnt >= black_req
        if black_start < 0
          black_start = n
      elsif black_start >= 0
        s0 = (black_start ## f64) * dt
        s1 = (n ## f64) * dt
        if s1 - s0 >= black_min
          events = w_array_push(events, __verify_anom_ev(wvalue_bits("black"), s0, s1))
        black_start = -1
      if n == 0
        raw_memcpy(ref, cur, npix * 4)
        ref_frame = 0
        frozen = 0
      else
        diff = ~0.0
        k = 0
        while k < npix
          diff += (__qm_f32_load(cur, k) - __qm_f32_load(ref, k)).abs
          k += 1
        if diff / (npix ## f64) < noise
          frozen = 1
        else
          if frozen != 0
            s0 = (ref_frame ## f64) * dt
            s1 = (n ## f64) * dt
            if s1 - s0 >= freeze_min
              events = w_array_push(events, __verify_anom_ev(wvalue_bits("freeze"), s0, s1))
          raw_memcpy(ref, cur, npix * 4)
          ref_frame = n
          frozen = 0

    while req_i < nreq && raw_load_i64(reqs + req_i * 32, 0) <= frame
      rp = reqs + req_i * 32
      b_wv = __extract_pb_to_rgb_bytes(d, pb, raw_load_i32(rp, 8) ## i64, raw_load_i32(rp, 12) ## i64, raw_load_i32(rp, 16) ## i64, raw_load_i32(rp, 20) ## i64, err_b)
      raw_store_u64(extracted, (raw_load_i32(rp, 24) ## i64) * 8, b_wv ## u64)
      req_i += 1
    if req_i < nreq
      if last_pb != 0
        ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), last_pb)
      last_pb = ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRetain")), pb)
    ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), pb)
    n += 1

  while req_i < nreq && last_pb != 0
    rp = reqs + req_i * 32
    b_wv = __extract_pb_to_rgb_bytes(d, last_pb, raw_load_i32(rp, 8) ## i64, raw_load_i32(rp, 12) ## i64, raw_load_i32(rp, 16) ## i64, raw_load_i32(rp, 20) ## i64, err_b)
    raw_store_u64(extracted, (raw_load_i32(rp, 24) ## i64) * 8, b_wv ## u64)
    req_i += 1
  if last_pb != 0
    ffi_call_1(__qm_sym(cv, wvalue_bits("CVBufferRelease")), last_pb)
  if want_anom != 0
    if black_start >= 0
      s0 = (black_start ## f64) * dt
      s1 = (n ## f64) * dt
      if s1 - s0 >= black_min
        events = w_array_push(events, __verify_anom_ev(wvalue_bits("black"), s0, s1))
    if frozen != 0
      s0 = (ref_frame ## f64) * dt
      s1 = (n ## f64) * dt
      if s1 - s0 >= freeze_min
        events = w_array_push(events, __verify_anom_ev(wvalue_bits("freeze"), s0, s1))
  ext_out = w_array_new_empty()
  i = 0
  while i < nreq
    ext_out = w_array_push(ext_out, raw_load_i64(extracted, i * 8))
    i += 1
  free(cur); free(ref); free(reqs); free(extracted)
  __dec_free(d)
  __qm_pool_pop(pool)
  out = w_array_new_empty()
  out = w_array_push(out, __wv_int(n))
  out = w_array_push(out, events)
  w_array_push(out, ext_out)

# ==============================================================================
# Section 5: P3 Shared Low-Level Helpers (Float32 MsgSend, Timebase, Typed Arrays)
# ==============================================================================
# __qm_state() upper slots reserved for P3 (12288..14000 inside 16384B state):
#   [12288] tb_numer (u32), [12292] tb_denom (u32)
#   [12296] midi_loaded (i64: 0=unloaded, 1=ok, -1=err)
#   [12304] midi_client (u64)
#   [12312] vdsp_lock (ptr mutex), [12320] vdsp_setup (ptr), [12328] vdsp_log2 (u64)
#   [12336] seq_counter (atomic u64)

fn __p3_ll_msg_1f32(ms, recv, sel, f_bits) (i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fn = inttoptr i64 %ms to ptr
      %r = inttoptr i64 %recv to ptr
      %s = inttoptr i64 %sel to ptr
      %tr = trunc i64 %f_bits to i32
      %fv = bitcast i32 %tr to float
      call void %fn(ptr %r, ptr %s, float %fv)
      ret i64 0
  IR

fn __p3_f64_bits_to_f32_bits(dbits) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %d = bitcast i64 %dbits to double
      %f = fptrunc double %d to float
      %b = bitcast float %f to i32
      %z = zext i32 %b to i64
      ret i64 %z
  IR

fn __p3_f64_to_f32_bits(v) (f64) i64
  Tungsten.alwaysinline!
  __p3_f64_bits_to_f32_bits(raw_f64_to_bits(v) ## i64)

fn __p3_f32_bits_to_f64_bits(bits) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %tr = trunc i64 %bits to i32
      %f = bitcast i32 %tr to float
      %d = fpext float %f to double
      %db = bitcast double %d to i64
      ret i64 %db
  IR

fn __p3_f32_bits_to_f64(bits) (i64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__p3_f32_bits_to_f64_bits(bits) ## u64)

fn __p3_msg_1f32(recv, sel_wv, v) (i64, i64, f64) i64
  if recv == 0
    return 0
  __p3_ll_msg_1f32(raw_load_u64(__qm_init(), 120) ## i64, recv, __qm_sel(sel_wv), __p3_f64_to_f32_bits(v))

fn __p3_ll_2i_1d_1i(fp, a0, a1, d_bits, a2) (i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fn = inttoptr i64 %fp to ptr
      %p0 = inttoptr i64 %a0 to ptr
      %p1 = inttoptr i64 %a1 to ptr
      %d = bitcast i64 %d_bits to double
      %c = trunc i64 %a2 to i32
      %r = call ptr %fn(ptr %p0, ptr %p1, double %d, i32 %c)
      %ri = ptrtoint ptr %r to i64
      ret i64 %ri
  IR

fn __p3_ll_i32_9(fp, a0, a1, a2, a3, a4, a5, a6, a7, a8) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %fn = inttoptr i64 %fp to ptr
      %r = call i32 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7, i64 %a8)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

fn __p3_fp_maud_conv() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_p3_maud_conv_proc to i64)
  IR

fn __p3_fp_midi_read() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_p3_mmidi_read_cb to i64)
  IR

fn __p3_fp_lv_render() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_p3_mlv_render_block to i64)
  IR

fn __p3_fp_lv_null() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_p3_mlv_null_sink to i64)
  IR

fn __p3_fp_lv_reader() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_p3_mlv_reader_thread to i64)
  IR

fn __p3_fp_lv_batch() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_p3_mlv_batch_worker to i64)
  IR

fn __p3_fp_pcm_render() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_p3_mpcm_render_block to i64)
  IR

fn __p3_fp_pcm_null() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_p3_mpcm_null_sink to i64)
  IR

fn __p3_fp_vt_cb() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_p3_msys_vt_cb to i64)
  IR

fn __p3_fp_aud_cb() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_p3_msys_aud_cb to i64)
  IR

fn __p3_atomic_load_i32(addr) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %addr to ptr
      %v = load atomic i32, ptr %p acquire, align 4
      %x = sext i32 %v to i64
      ret i64 %x
  IR

fn __p3_atomic_store_i32(addr, val) (i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %addr to ptr
      %t = trunc i64 %val to i32
      store atomic i32 %t, ptr %p release, align 4
      ret i64 0
  IR

fn __p3_atomic_xchg_i64(addr, val) (i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %addr to ptr
      %old = atomicrmw xchg ptr %p, i64 %val acq_rel, align 8
      ret i64 %old
  IR

fn __p3_tb_init() () i64
  st = __qm_init()
  if raw_load_u32(st, 12292) != 0
    return st
  lsys = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
  fp = lsys != 0 ? dlsym(lsys, __qm_cstr(wvalue_bits("mach_timebase_info"))) : 0
  tb = stack_alloc(8)
  raw_store_u32(tb, 0, 1)
  raw_store_u32(tb, 4, 1)
  if fp != 0
    ffi_call_1(fp, tb)
  n = raw_load_u32(tb, 0)
  d = raw_load_u32(tb, 4)
  if d == 0
    n = 1
    d = 1
  raw_store_u32(st, 12288, n)
  raw_store_u32(st, 12292, d)
  st

fn __p3_now_s() () f64
  (__qm_now_ns() ## f64) / ~1.0e9

fn __p3_host_ticks_to_s(ht) (u64) f64
  st = __p3_tb_init()
  num = (raw_load_u32(st, 12288) ## u64) ## f64
  den = (raw_load_u32(st, 12292) ## u64) ## f64
  (ht ## f64) * num / den / ~1.0e9

fn __p3_s_to_host_ticks(s) (f64) u64
  st = __p3_tb_init()
  num = (raw_load_u32(st, 12288) ## u64) ## f64
  den = (raw_load_u32(st, 12292) ## u64) ## f64
  v = s * ~1.0e9 * den / num
  v > ~0.0 ? (v ## u64) : 0

fn __p3_u8_ptr(v, min_len, what_wv) (i64, i64, i64) i64
  if !__wv_is_array?(v)
    w_raise(w_str_concat(wvalue_bits("media: expected u8[] for "), what_wv))
  am = WArrayMetaView.at(__wv_arr_ptr(v))
  if (am$ebits ## i64) != 8 || (am$size ## i64) < min_len
    w_raise(w_str_concat(wvalue_bits("media: expected u8[] of sufficient size for "), what_wv))
  (am$slots ## i64) + (am$start ## i64)

fn __p3_f64_ptr(v, min_len, what_wv) (i64, i64, i64) i64
  if !__wv_is_array?(v)
    w_raise(w_str_concat(wvalue_bits("media: expected f64[] for "), what_wv))
  am = WArrayMetaView.at(__wv_arr_ptr(v))
  if (am$ebits ## i64) != -64 || (am$size ## i64) < min_len
    w_raise(w_str_concat(wvalue_bits("media: expected f64[] of sufficient size for "), what_wv))
  (am$slots ## i64) + (am$start ## i64) * 8

fn __p3_f32_ptr(v, min_len, what_wv) (i64, i64, i64) i64
  if !__wv_is_array?(v)
    w_raise(w_str_concat(wvalue_bits("media: expected f32[] for "), what_wv))
  am = WArrayMetaView.at(__wv_arr_ptr(v))
  if (am$ebits ## i64) != -32 || (am$size ## i64) < min_len
    w_raise(w_str_concat(wvalue_bits("media: expected f32[] of sufficient size for "), what_wv))
  (am$slots ## i64) + (am$start ## i64) * 4

fn __p3_i32_ptr(v, min_len, what_wv) (i64, i64, i64) i64
  if !__wv_is_array?(v)
    w_raise(w_str_concat(wvalue_bits("media: expected i32[] for "), what_wv))
  am = WArrayMetaView.at(__wv_arr_ptr(v))
  eb = am$ebits ## i64
  if (eb != 32 && eb != 33) || (am$size ## i64) < min_len
    w_raise(w_str_concat(wvalue_bits("media: expected i32[] of sufficient size for "), what_wv))
  (am$slots ## i64) + (am$start ## i64) * 4

fn __p3_num0(v, dflt, what_wv) (i64, f64, i64) f64
  __wv_is_array?(v) ? __qm_num_or(__qm_arr_at(v, 0), dflt, what_wv) : __qm_num_or(v, dflt, what_wv)

# ==============================================================================
# Section 6: Banding QC, Audio Decode/Resample, vDSP FFT, Hardlink & Studio Ops
# ==============================================================================

fn __mbd_blur_13(inp, outp, tmp, w, h, k) (i64, i64, i64, i64, i64, i64) i64
  y = 0
  while y < h
    row = inp + y * w * 8
    trow = tmp + y * w * 8
    x = 0
    while x < w
      acc = ~0.0
      t = -6
      while t <= 6
        xx = x + t
        if xx < 0
          xx = 0
        elsif xx >= w
          xx = w - 1
        acc += raw_load_f64(row, xx * 8) * raw_load_f64(k, (t + 6) * 8)
        t += 1
      raw_store_f64(trow, x * 8, acc)
      x += 1
    y += 1
  y = 0
  while y < h
    orow = outp + y * w * 8
    x = 0
    while x < w
      acc = ~0.0
      t = -6
      while t <= 6
        yy = y + t
        if yy < 0
          yy = 0
        elsif yy >= h
          yy = h - 1
        acc += raw_load_f64(tmp + yy * w * 8, x * 8) * raw_load_f64(k, (t + 6) * 8)
        t += 1
      raw_store_f64(orow, x * 8, acc)
      x += 1
    y += 1
  0

fn __mbd_sort_f64(arr, n) (i64, i64) i64
  # In-place shellsort on f64[n] for p99 order statistic (O(n log^2 n), zero recursion)
  gap = n / 2
  while gap > 0
    i = gap
    while i < n
      v = raw_load_f64(arr, i * 8)
      j = i
      while j >= gap && raw_load_f64(arr, (j - gap) * 8) > v
        raw_store_f64(arr, j * 8, raw_load_f64(arr, (j - gap) * 8))
        j -= gap
      raw_store_f64(arr, j * 8, v)
      i += 1
    gap = gap / 2
  0

fn __mbd_op_ideal_1(op, a1, a2, a3) (i64, i64, i64, i64) i64
  w = __qm_int(__qm_arr_at(a1, 0), 0, wvalue_bits("w"))
  h = __qm_int(__qm_arr_at(a1, 1), 0, wvalue_bits("h"))
  cx = __qm_num_or(__qm_arr_at(a2, 0), ~0.5, wvalue_bits("cx"))
  cy = __qm_num_or(__qm_arr_at(a2, 1), ~0.5, wvalue_bits("cy"))
  rad = __qm_num_or(__qm_arr_at(a2, 2), ~0.5, wvalue_bits("rad"))
  mid = __qm_num_or(__qm_arr_at(a2, 3), ~0.5, wvalue_bits("mid"))
  l0 = __qm_num_or(__qm_arr_at(a2, 4), ~16.0, wvalue_bits("l0"))
  l1 = __qm_num_or(__qm_arr_at(a2, 5), ~128.0, wvalue_bits("l1"))
  l2 = __qm_num_or(__qm_arr_at(a2, 6), ~235.0, wvalue_bits("l2"))
  ideal = __p3_f64_ptr(a3, w * h, wvalue_bits("ideal"))
  cxw = cx * (w ## f64)
  cyh = cy * (h ## f64)
  inv_rw = ~1.0 / (rad * (w ## f64))
  inv_rh = ~1.0 / (rad * (h ## f64))
  s_lo = (l1 - l0) / mid
  s_hi = (l2 - l1) / (~1.0 - mid)
  y = 0
  while y < h
    dy = ((y ## f64) + ~0.5 - cyh) * inv_rh
    dy2 = dy * dy
    row = ideal + y * w * 8
    x = 0
    while x < w
      dx = ((x ## f64) + ~0.5 - cxw) * inv_rw
      t = (dx * dx + dy2).sqrt
      if t > ~1.0
        t = ~1.0
      raw_store_f64(row, x * 8, t <= mid ? (l0 + s_lo * t) : (l1 + s_hi * (t - mid)))
      x += 1
    y += 1
  return a3

fn __mbd_op_residual_3(op, a1, a2, a3) (i64, i64, i64, i64) i64
  is_res = strcmp(op, __qm_cstr(wvalue_bits("residual"))) == 0 ? 1 : 0
  w = __qm_int(__qm_arr_at(a3, 0), 0, wvalue_bits("w"))
  h = __qm_int(__qm_arr_at(a3, 1), 0, wvalue_bits("h"))
  depth = __qm_int(__qm_arr_at(a3, 2), 8, wvalue_bits("depth"))
  n = w * h
  k = __p3_f64_ptr(a2, 13, wvalue_bits("kernel"))
  outv = __qm_arr_at(a1, is_res != 0 ? 2 : 1)
  outp = __p3_f64_ptr(outv, n, wvalue_bits("out"))
  tmp = malloc(n * 8)
  if is_res != 0
    bpp = depth == 16 ? 6 : 3
    bytes = __p3_u8_ptr(__qm_arr_at(a1, 0), n * bpp, wvalue_bits("bytes"))
    id_p = __p3_f64_ptr(__qm_arr_at(a1, 1), n, wvalue_bits("ideal"))
    res = malloc(n * 8)
    sc = depth == 16 ? (~219.0 / (~255.0 * ~257.0)) : (~219.0 / ~255.0)
    i = 0
    while i < n
      rf_v = ~0.0
      gf_v = ~0.0
      bf_v = ~0.0
      if depth == 16
        o = i * 6
        rf_v = __qm_get_le16(bytes, o) ## f64
        gf_v = __qm_get_le16(bytes, o + 2) ## f64
        bf_v = __qm_get_le16(bytes, o + 4) ## f64
      else
        o = i * 3
        rf_v = (raw_load_u8(bytes, o) ## i64) ## f64
        gf_v = (raw_load_u8(bytes, o + 1) ## i64) ## f64
        bf_v = (raw_load_u8(bytes, o + 2) ## i64) ## f64
      raw_store_f64(res, i * 8, ~16.0 + (~0.2126 * rf_v + ~0.7152 * gf_v + ~0.0722 * bf_v) * sc - raw_load_f64(id_p, i * 8))
      i += 1
    __mbd_blur_13(res, outp, tmp, w, h, k)
    free(res)
  else
    inp = __p3_f64_ptr(__qm_arr_at(a1, 0), n, wvalue_bits("in"))
    __mbd_blur_13(inp, outp, tmp, w, h, k)
  free(tmp)
  return outv

fn __mbd_op_mask_5(op, a1, a2, a3) (i64, i64, i64, i64) i64
  w = __qm_int(__qm_arr_at(a3, 0), 0, wvalue_bits("w"))
  h = __qm_int(__qm_arr_at(a3, 1), 0, wvalue_bits("h"))
  margin = __qm_int(__qm_arr_at(a3, 2), 8, wvalue_bits("margin"))
  border = __qm_int(__qm_arr_at(a3, 3), 20, wvalue_bits("border"))
  n = w * h
  src = __p3_u8_ptr(__qm_arr_at(a1, 0), n * 3, wvalue_bits("src"))
  bg = __p3_u8_ptr(__qm_arr_at(a1, 1), n * 3, wvalue_bits("bg"))
  outv = __qm_arr_at(a1, 2)
  outp = __p3_u8_ptr(outv, n, wvalue_bits("out"))
  diff = calloc(n, 1)
  p = 0
  while p < n
    o = p * 3
    if raw_load_u8(src, o) != raw_load_u8(bg, o) || raw_load_u8(src, o + 1) != raw_load_u8(bg, o + 1) || raw_load_u8(src, o + 2) != raw_load_u8(bg, o + 2)
      raw_store_u8(diff, p, 1)
    p += 1
  if __wv_is_array?(a2)
    nr = WArrayMetaView.at(__wv_arr_ptr(a2))$size ## i64
    ri = 0
    while ri < nr
      rv = __qm_arr_at(a2, ri)
      if __wv_is_array?(rv)
        rx0 = __qm_int(__qm_arr_at(rv, 0), 0, wvalue_bits("rx"))
        ry0 = __qm_int(__qm_arr_at(rv, 1), 0, wvalue_bits("ry"))
        rw = __qm_int(__qm_arr_at(rv, 2), 0, wvalue_bits("rw"))
        rh = __qm_int(__qm_arr_at(rv, 3), 0, wvalue_bits("rh"))
        rx1 = rx0 + rw
        ry1 = ry0 + rh
        if rx0 < 0
          rx0 = 0
        if ry0 < 0
          ry0 = 0
        if rx1 > w
          rx1 = w
        if ry1 > h
          ry1 = h
        yy = ry0
        while yy < ry1
          if rx1 > rx0
            raw_memset(diff + yy * w + rx0, 1, rx1 - rx0)
          yy += 1
      ri += 1
  pw = w + 1
  ps = calloc(pw * (h + 1), 4)
  y = 0
  while y < h
    rs = 0
    drow = diff + y * w
    prow = ps + (y + 1) * pw * 4
    pabove = ps + y * pw * 4
    x = 0
    while x < w
      rs += raw_load_u8(drow, x) ## i64
      raw_store_u32(prow, (x + 1) * 4, (raw_load_i32(pabove, (x + 1) * 4) + (rs ## i32)) ## u32)
      x += 1
    y += 1
  raw_memset(outp, 0, n)
  y = border
  while y < h - border
    ay = y - margin < 0 ? 0 : y - margin
    by = y + margin >= h ? h : (y + margin + 1)
    pa = ps + ay * pw * 4
    pb = ps + by * pw * 4
    orow = outp + y * w
    x = border
    while x < w - border
      ax = x - margin < 0 ? 0 : x - margin
      bx = x + margin >= w ? w : (x + margin + 1)
      wsum = (raw_load_i32(pb, bx * 4) - raw_load_i32(pb, ax * 4) - raw_load_i32(pa, bx * 4) + raw_load_i32(pa, ax * 4)) ## i64
      raw_store_u8(orow, x, wsum == 0 ? 1 : 0)
      x += 1
    y += 1
  free(ps)
  free(diff)
  return outv

fn __mbd_op_metrics_7(op, a1, a2, a3) (i64, i64, i64, i64) i64
  w = __qm_int(__qm_arr_at(a3, 0), 0, wvalue_bits("w"))
  h = __qm_int(__qm_arr_at(a3, 1), 0, wvalue_bits("h"))
  n = w * h
  err = __p3_f64_ptr(a1, n, wvalue_bits("err"))
  mask = __p3_u8_ptr(a2, n, wvalue_bits("mask"))
  absv = malloc(n * 8)
  count = 0
  nb = 0
  ni = 0
  total = ~0.0
  sq = ~0.0
  bnd = ~0.0
  intr = ~0.0
  y = 0
  while y < h
    x = 0
    while x < w
      p = y * w + x
      if raw_load_u8(mask, p) != 0
        e = raw_load_f64(err, p * 8)
        raw_store_f64(absv, count * 8, e.abs)
        count += 1
        total += e
        sq += e * e
        if x > 0 && raw_load_u8(mask, p - 1) != 0
          de = (e - raw_load_f64(err, (p - 1) * 8)).abs
          if (x & 15) == 0
            bnd += de
            nb += 1
          else
            intr += de
            ni += 1
        if y > 0 && raw_load_u8(mask, p - w) != 0
          de = (e - raw_load_f64(err, (p - w) * 8)).abs
          if (y & 15) == 0
            bnd += de
            nb += 1
          else
            intr += de
            ni += 1
      x += 1
    y += 1
  out = w_array_new_empty()
  out = w_array_push(out, __wv_int(count))
  out = w_array_push(out, __wv_int(nb))
  out = w_array_push(out, __wv_int(ni))
  if count < n / 100 || nb == 0 || ni == 0
    free(absv)
    return out
  __mbd_sort_f64(absv, count)
  mean = total / (count ## f64)
  var = sq / (count ## f64) - mean * mean
  std = (var > ~0.0 ? var : ~0.0).sqrt
  rms = (sq / (count ## f64)).sqrt
  q = ~0.99 * ((count - 1) ## f64)
  qi = q ## i64
  qf = q - (qi ## f64)
  qi1 = qi + 1 < count ? qi + 1 : count - 1
  p99 = raw_load_f64(absv, qi * 8) * (~1.0 - qf) + raw_load_f64(absv, qi1 * 8) * qf
  free(absv)
  mb = bnd / (nb ## f64)
  mi = intr / (ni ## f64)
  denom = mi > ~1.0e-9 ? mi : ~1.0e-9
  out = w_array_push(out, __wv_box_f64((count ## f64) / (n ## f64)))
  out = w_array_push(out, __wv_box_f64(rms))
  out = w_array_push(out, __wv_box_f64(mean))
  out = w_array_push(out, __wv_box_f64(std))
  out = w_array_push(out, __wv_box_f64(p99))
  return w_array_push(out, __wv_box_f64(mb / denom))

fn __mbd_op_text_metrics_9(op, a1, a2, a3) (i64, i64, i64, i64) i64
  w = __qm_int(__qm_arr_at(a2, 0), 0, wvalue_bits("w"))
  h = __qm_int(__qm_arr_at(a2, 1), 0, wvalue_bits("h"))
  x0 = __qm_int(__qm_arr_at(a3, 0), 0, wvalue_bits("x0"))
  y0 = __qm_int(__qm_arr_at(a3, 1), 0, wvalue_bits("y0"))
  x1 = __qm_int(__qm_arr_at(a3, 2), 0, wvalue_bits("x1"))
  y1 = __qm_int(__qm_arr_at(a3, 3), 0, wvalue_bits("y1"))
  if x0 < 0
    x0 = 0
  if y0 < 0
    y0 = 0
  if x1 > w
    x1 = w
  if y1 > h
    y1 = h
  rw = x1 - x0
  rh = y1 - y0
  out = w_array_new_empty()
  if rw <= 2 || rh <= 2
    out = w_array_push(out, __wv_box_f64(~0.0))
    out = w_array_push(out, __wv_box_f64(~1.0))
    return w_array_push(out, __wv_int(0))
  ap = __p3_u8_ptr(__qm_arr_at(a1, 0), w * h * 3, wvalue_bits("a"))
  bp = __p3_u8_ptr(__qm_arr_at(a1, 1), w * h * 3, wvalue_bits("b"))
  la = malloc(rw * rh * 8)
  lb = malloc(rw * rh * 8)
  sc = ~219.0 / ~255.0
  yy = 0
  while yy < rh
    ra = ap + ((y0 + yy) * w + x0) * 3
    rb = bp + ((y0 + yy) * w + x0) * 3
    xx = 0
    while xx < rw
      raw_store_f64(la, (yy * rw + xx) * 8, ~16.0 + sc * (~0.2126 * ((raw_load_u8(ra, xx * 3) ## i64) ## f64) + ~0.7152 * ((raw_load_u8(ra, xx * 3 + 1) ## i64) ## f64) + ~0.0722 * ((raw_load_u8(ra, xx * 3 + 2) ## i64) ## f64)))
      raw_store_f64(lb, (yy * rw + xx) * 8, ~16.0 + sc * (~0.2126 * ((raw_load_u8(rb, xx * 3) ## i64) ## f64) + ~0.7152 * ((raw_load_u8(rb, xx * 3 + 1) ## i64) ## f64) + ~0.0722 * ((raw_load_u8(rb, xx * 3 + 2) ## i64) ## f64)))
      xx += 1
    yy += 1
  edges = 0
  retained = 0
  err_sum = 0
  inv = ~1.0 / (~2.0 * ~219.0)
  yy = 1
  while yy < rh - 1
    ra = ap + ((y0 + yy) * w + x0) * 3
    rb = bp + ((y0 + yy) * w + x0) * 3
    xx = 1
    while xx < rw - 1
      i = yy * rw + xx
      gax = (raw_load_f64(la, (i + 1) * 8) - raw_load_f64(la, (i - 1) * 8)) * inv
      gay = (raw_load_f64(la, (i + rw) * 8) - raw_load_f64(la, (i - rw) * 8)) * inv
      gbx = (raw_load_f64(lb, (i + 1) * 8) - raw_load_f64(lb, (i - 1) * 8)) * inv
      gby = (raw_load_f64(lb, (i + rw) * 8) - raw_load_f64(lb, (i - rw) * 8)) * inv
      if gax * gax + gay * gay > ~0.0064
        edges += 1
        if gbx * gbx + gby * gby > ~0.0016
          retained += 1
      o = xx * 3
      d0 = (raw_load_u8(ra, o) ## i64) - (raw_load_u8(rb, o) ## i64)
      d1 = (raw_load_u8(ra, o + 1) ## i64) - (raw_load_u8(rb, o + 1) ## i64)
      d2 = (raw_load_u8(ra, o + 2) ## i64) - (raw_load_u8(rb, o + 2) ## i64)
      err_sum += (d0 < 0 ? -d0 : d0) + (d1 < 0 ? -d1 : d1) + (d2 < 0 ? -d2 : d2)
      xx += 1
    yy += 1
  free(la)
  free(lb)
  cnt = (rw - 2) * (rh - 2) * 3
  out = w_array_push(out, __wv_box_f64(edges > 0 ? ((retained ## f64) / (edges ## f64)) : ~0.0))
  out = w_array_push(out, __wv_box_f64(cnt > 0 ? (((err_sum ## f64) / ~255.0) / (cnt ## f64)) : ~1.0))
  return w_array_push(out, __wv_int(edges))

fn __mbd_op_temporal_11(op, a1, a2, a3) (i64, i64, i64, i64) i64
  n = __p3_num0(a3, ~0.0, wvalue_bits("n")) ## i64
  f0 = __p3_f64_ptr(__qm_arr_at(a1, 0), n, wvalue_bits("f0"))
  f1 = __p3_f64_ptr(__qm_arr_at(a1, 1), n, wvalue_bits("f1"))
  dl = __p3_f64_ptr(__qm_arr_at(a1, 2), n, wvalue_bits("delta"))
  m0 = __p3_u8_ptr(__qm_arr_at(a2, 0), n, wvalue_bits("m0"))
  m1 = __p3_u8_ptr(__qm_arr_at(a2, 1), n, wvalue_bits("m1"))
  vl = __p3_u8_ptr(__qm_arr_at(a2, 2), n, wvalue_bits("valid"))
  i = 0
  while i < n
    raw_store_f64(dl, i * 8, raw_load_f64(f1, i * 8) - raw_load_f64(f0, i * 8))
    raw_store_u8(vl, i, raw_load_u8(m0, i) & raw_load_u8(m1, i))
    i += 1
  return __wv_int(n)

fn __mbd_op_paint_panels_13(op, a1, a2, a3) (i64, i64, i64, i64) i64
  tile = __qm_int(__qm_arr_at(a1, 0), 0, wvalue_bits("tile"))
  stride = __qm_int(__qm_arr_at(a1, 1), 0, wvalue_bits("stride"))
  w = __qm_int(__qm_arr_at(a1, 2), 0, wvalue_bits("w"))
  h = __qm_int(__qm_arr_at(a1, 3), 0, wvalue_bits("h"))
  rx = __qm_int(__qm_arr_at(a1, 4), 0, wvalue_bits("rx"))
  ry = __qm_int(__qm_arr_at(a1, 5), 0, wvalue_bits("ry"))
  rw = __qm_int(__qm_arr_at(a1, 6), 0, wvalue_bits("rw"))
  rh = __qm_int(__qm_arr_at(a1, 7), 0, wvalue_bits("rh"))
  n = w * h
  src = __p3_u8_ptr(__qm_arr_at(a2, 0), n * 3, wvalue_bits("src"))
  dec = __p3_u8_ptr(__qm_arr_at(a2, 1), n * 6, wvalue_bits("dec"))
  msk = __p3_u8_ptr(__qm_arr_at(a2, 2), n, wvalue_bits("mask"))
  err = __p3_f64_ptr(a3, n, wvalue_bits("err"))
  yy = 24
  while yy < 264
    row = tile + yy * stride
    xx = 0
    while xx < 960
      raw_store_u32(row, xx * 4, 0xFF00_0000)
      xx += 1
    yy += 1
  dy = 0
  while dy < rh
    sy = (dy * h) / rh
    if sy >= h
      sy = h - 1
    row = tile + (24 + ry + dy) * stride
    dx = 0
    while dx < rw
      sx = (dx * w) / rw
      if sx >= w
        sx = w - 1
      p = sy * w + sx
      so = p * 3
      doff = p * 6
      sr = raw_load_u8(src, so) ## u32
      sg = raw_load_u8(src, so + 1) ## u32
      sb = raw_load_u8(src, so + 2) ## u32
      raw_store_u32(row, (rx + dx) * 4, sr | (sg << 8) | (sb << 16) | 0xFF00_0000)
      dr = ((__qm_get_le16(dec, doff) / 257) & 255) ## u32
      dg = ((__qm_get_le16(dec, doff + 2) / 257) & 255) ## u32
      db = ((__qm_get_le16(dec, doff + 4) / 257) & 255) ## u32
      raw_store_u32(row, (320 + rx + dx) * 4, dr | (dg << 8) | (db << 16) | 0xFF00_0000)
      hv = 128 ## u32
      if raw_load_u8(msk, p) != 0
        iv = (~128.0 + raw_load_f64(err, p * 8) * ~7.0 + ~0.5).floor ## i64
        if iv < 0
          iv = 0
        elsif iv > 255
          iv = 255
        hv = iv ## u32
      raw_store_u32(row, (640 + rx + dx) * 4, hv | (hv << 8) | (hv << 16) | 0xFF00_0000)
      dx += 1
    dy += 1
  return __wv_int(rw * rh)

fn w_media_banding_op(opv, a1, a2, a3) (i64, i64, i64, i64) i64
  Tungsten.export!("w_media_banding_op")
  op = stack_alloc(32)
  __qm_str_copy(opv, op, 32)
  if strcmp(op, __qm_cstr(wvalue_bits("ideal"))) == 0
    return __mbd_op_ideal_1(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("residual"))) == 0 || strcmp(op, __qm_cstr(wvalue_bits("blur"))) == 0
    return __mbd_op_residual_3(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("mask"))) == 0
    return __mbd_op_mask_5(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("metrics"))) == 0
    return __mbd_op_metrics_7(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("text_metrics"))) == 0
    return __mbd_op_text_metrics_9(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("temporal"))) == 0
    return __mbd_op_temporal_11(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("paint_panels"))) == 0
    return __mbd_op_paint_panels_13(op, a1, a2, a3)
  __media_raise2(wvalue_bits("w_media_banding_op: unknown op "), op)

fn __maud_wav_f32_hdr(hdr, rf64, frames, sr, ch) (i64, i64, i64, i64, i64) i64
  blk = ch * 4
  bytes = (frames ## u64) * (blk ## u64)
  if rf64 != 0
    riff_sz = bytes + 72
    raw_memcpy(hdr, __qm_cstr(wvalue_bits("RF64")), 4)
    __qm_put_le32(hdr, 4, -1)
    raw_memcpy(hdr + 8, __qm_cstr(wvalue_bits("WAVEds64")), 8)
    __qm_put_le32(hdr, 16, 28)
    __qm_put_le64(hdr, 20, riff_sz ## i64)
    __qm_put_le64(hdr, 28, bytes ## i64)
    __qm_put_le64(hdr, 36, frames)
    __qm_put_le32(hdr, 44, 0)
    raw_memcpy(hdr + 48, __qm_cstr(wvalue_bits("fmt ")), 4)
    __qm_put_le32(hdr, 52, 16)
    __qm_put_le16(hdr, 56, 3) # IEEE float
    __qm_put_le16(hdr, 58, ch)
    __qm_put_le32(hdr, 60, sr)
    __qm_put_le32(hdr, 64, sr * blk)
    __qm_put_le16(hdr, 68, blk)
    __qm_put_le16(hdr, 70, 32)
    raw_memcpy(hdr + 72, __qm_cstr(wvalue_bits("data")), 4)
    __qm_put_le32(hdr, 76, -1)
    return 80
  raw_memcpy(hdr, __qm_cstr(wvalue_bits("RIFF")), 4)
  __qm_put_le32(hdr, 4, (bytes + 36) ## i64)
  raw_memcpy(hdr + 8, __qm_cstr(wvalue_bits("WAVEfmt ")), 8)
  __qm_put_le32(hdr, 16, 16)
  __qm_put_le16(hdr, 20, 3)
  __qm_put_le16(hdr, 22, ch)
  __qm_put_le32(hdr, 24, sr)
  __qm_put_le32(hdr, 28, sr * blk)
  __qm_put_le16(hdr, 32, blk)
  __qm_put_le16(hdr, 34, 32)
  raw_memcpy(hdr + 36, __qm_cstr(wvalue_bits("data")), 4)
  __qm_put_le32(hdr, 40, bytes ## i64)
  44

# AudioConverterComplexInputDataProc for w_media_audio_decode_f32 resampling
# ref layout (32B): [0] pcm_ptr, [8] frames, [16] pos, [24] ch
fn __maud_conv_proc(conv, io_pkts, io_data, out_pd, ref) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_p3_maud_conv_proc")
  gcw = w_gc_foreign_enter(0)
  r = __maud_conv_proc__cb_body(conv, io_pkts, io_data, out_pd, ref)
  w_gc_foreign_leave(gcw)
  r

fn __maud_conv_proc__cb_body(conv, io_pkts, io_data, out_pd, ref) (i64, i64, i64, i64, i64) i64
  if out_pd != 0
    raw_store_u64(out_pd, 0, 0)
  frames = raw_load_i64(ref, 8)
  pos = raw_load_i64(ref, 16)
  ch = raw_load_i64(ref, 24)
  rem = frames - pos
  if rem <= 0
    raw_store_u32(io_pkts, 0, 0)
    raw_store_u32(io_data, 8, ch ## u32)
    raw_store_u32(io_data, 12, 0)
    raw_store_u64(io_data, 16, 0)
    return 0
  req = (raw_load_u32(io_pkts, 0) ## u64) ## i64
  take = rem < req ? rem : req
  raw_store_u32(io_data, 8, ch ## u32)
  raw_store_u32(io_data, 12, (take * ch * 4) ## u32)
  raw_store_u64(io_data, 16, (raw_load_i64(ref, 0) + pos * ch * 4) ## u64)
  raw_store_u64(ref, 16, (pos + take) ## u64)
  raw_store_u32(io_pkts, 0, take ## u32)
  0

fn w_media_audio_decode_f32(srcv, dstv, optv) (i64, i64, i64) i64
  Tungsten.export!("w_media_audio_decode_f32")
  __media_req_macos(wvalue_bits("w_media_audio_decode_f32"))
  pool = __qm_pool_push()
  src = stack_alloc(4096)
  dst = stack_alloc(4096)
  if __qm_str_copy(srcv, src, 4096) <= 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("audio_decode_f32: src must be a path"))
  if __qm_str_copy(dstv, dst, 4096) <= 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("audio_decode_f32: dst must be a path"))
  target_sr = __qm_int(__qm_arr_at(optv, 0), 0, wvalue_bits("target_sr"))
  trim_head = __qm_int(__qm_arr_at(optv, 1), 0, wvalue_bits("trim_head"))
  trim_tail = __qm_int(__qm_arr_at(optv, 2), 0, wvalue_bits("trim_tail"))
  if trim_head < 0
    trim_head = 0
  if trim_tail < 0
    trim_tail = 0
  cf = __qm_cf()
  at = __qm_at()
  url = ffi_call_4(__qm_sym(cf, wvalue_bits("CFURLCreateFromFileSystemRepresentation")), 0, src, strlen(src), 0)
  ef_box = stack_alloc(8)
  raw_store_u64(ef_box, 0, 0)
  os = url != 0 ? ffi_call_i32_2(__qm_sym(at, wvalue_bits("ExtAudioFileOpenURL")), url, ef_box) : -1
  __qm_cfrelease(url)
  ef = raw_load_i64(ef_box, 0)
  if os != 0 || ef == 0
    __qm_pool_pop(pool)
    __media_raise2(wvalue_bits("audio_decode_f32: cannot open "), src)
  ffmt = stack_alloc(40)
  raw_memset(ffmt, 0, 40)
  sz_box = stack_alloc(4)
  raw_store_u32(sz_box, 0, 40)
  os = ffi_call_i32_4(__qm_sym(at, wvalue_bits("ExtAudioFileGetProperty")), ef, 0x66666D74, sz_box, ffmt) # 'ffmt'
  src_sr = (raw_load_f64(ffmt, 0) + ~0.5).floor ## i64
  ch = (raw_load_u32(ffmt, 28) ## u64) ## i64
  if os != 0 || src_sr <= 0 || ch < 1 || ch > 8
    ffi_call_i32_1(__qm_sym(at, wvalue_bits("ExtAudioFileDispose")), ef)
    __qm_pool_pop(pool)
    __media_raise2(wvalue_bits("audio_decode_f32: unsupported format in "), src)
  len_box = stack_alloc(8)
  raw_store_u64(len_box, 0, 0)
  raw_store_u32(sz_box, 0, 8)
  ffi_call_i32_4(__qm_sym(at, wvalue_bits("ExtAudioFileGetProperty")), ef, 0x2366726D, sz_box, len_box) # '#frm'
  len_hint = raw_load_i64(len_box, 0)
  cfmt = stack_alloc(40)
  raw_memset(cfmt, 0, 40)
  raw_store_f64(cfmt, 0, src_sr ## f64)
  raw_store_u32(cfmt, 8, 0x6C70636D) # 'lpcm'
  raw_store_u32(cfmt, 12, 9) # kAudioFormatFlagIsFloat(1) | kAudioFormatFlagIsPacked(8)
  raw_store_u32(cfmt, 16, (4 * ch) ## u32)
  raw_store_u32(cfmt, 20, 1)
  raw_store_u32(cfmt, 24, (4 * ch) ## u32)
  raw_store_u32(cfmt, 28, ch ## u32)
  raw_store_u32(cfmt, 32, 32)
  if ffi_call_i32_4(__qm_sym(at, wvalue_bits("ExtAudioFileSetProperty")), ef, 0x63666D74, 40, cfmt) != 0 # 'cfmt'
    ffi_call_i32_1(__qm_sym(at, wvalue_bits("ExtAudioFileDispose")), ef)
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("audio_decode_f32: client format error"))
  cap_f = len_hint > 0 ? len_hint + 4096 : 65536
  pcm = malloc((cap_f > 0 ? cap_f : 1) * ch * 4)
  chunk = malloc(16384 * ch * 4)
  abl = stack_alloc(24)
  nf_box = stack_alloc(4)
  fp_read = __qm_sym(at, wvalue_bits("ExtAudioFileRead"))
  raw_pos = 0
  kept = 0
  while true
    raw_store_u32(nf_box, 0, 16384)
    raw_store_u32(abl, 0, 1)
    raw_store_u32(abl, 8, ch ## u32)
    raw_store_u32(abl, 12, (16384 * ch * 4) ## u32)
    raw_store_u64(abl, 16, chunk ## u64)
    if ffi_call_i32_3(fp_read, ef, nf_box, abl) != 0
      free(pcm)
      free(chunk)
      ffi_call_i32_1(__qm_sym(at, wvalue_bits("ExtAudioFileDispose")), ef)
      __qm_pool_pop(pool)
      __media_raise2(wvalue_bits("audio_decode_f32: read failed on "), src)
    nf = (raw_load_u32(nf_box, 0) ## u64) ## i64
    if nf == 0
      break
    b0 = raw_pos
    b1 = raw_pos + nf
    raw_pos = b1
    s0 = b0 < trim_head ? trim_head : b0
    if b1 > s0
      take = b1 - s0
      if kept + take > cap_f
        cap_f = (kept + take) * 2
        pcm = realloc(pcm, cap_f * ch * 4)
      raw_memcpy(pcm + kept * ch * 4, chunk + (s0 - b0) * ch * 4, take * ch * 4)
      kept += take
  free(chunk)
  ffi_call_i32_1(__qm_sym(at, wvalue_bits("ExtAudioFileDispose")), ef)
  if trim_tail > 0
    if kept <= trim_tail
      free(pcm)
      __qm_pool_pop(pool)
      __media_raise2(wvalue_bits("audio_decode_f32: cannot trim "), src)
    kept -= trim_tail
  out_sr = target_sr > 0 ? target_sr : src_sr
  out_pcm = pcm
  out_frames = kept
  if out_sr != src_sr && kept > 0
    ofmt = stack_alloc(40)
    raw_memcpy(ofmt, cfmt, 40)
    raw_store_f64(ofmt, 0, out_sr ## f64)
    conv_box = stack_alloc(8)
    raw_store_u64(conv_box, 0, 0)
    if ffi_call_i32_3(__qm_sym(at, wvalue_bits("AudioConverterNew")), cfmt, ofmt, conv_box) != 0 || raw_load_i64(conv_box, 0) == 0
      free(pcm)
      __qm_pool_pop(pool)
      w_raise(wvalue_bits("audio_decode_f32: AudioConverterNew failed"))
    conv = raw_load_i64(conv_box, 0)
    prop_u32 = stack_alloc(4)
    raw_store_u32(prop_u32, 0, 0x62617473) # 'bats' Mastering
    ffi_call_i32_4(__qm_sym(at, wvalue_bits("AudioConverterSetProperty")), conv, 0x73726361, 4, prop_u32) # 'srca'
    raw_store_u32(prop_u32, 0, 127)
    ffi_call_i32_4(__qm_sym(at, wvalue_bits("AudioConverterSetProperty")), conv, 0x73726371, 4, prop_u32) # 'srcq'
    ocap = (((kept ## f64) * (out_sr ## f64) / (src_sr ## f64)).ceil ## i64) + 4096
    out_pcm = malloc(ocap * ch * 4)
    out_frames = 0
    cin = stack_alloc(32)
    raw_store_u64(cin, 0, pcm ## u64)
    raw_store_u64(cin, 8, kept ## u64)
    raw_store_u64(cin, 16, 0)
    raw_store_u64(cin, 24, ch ## u64)
    fp_fill = __qm_sym(at, wvalue_bits("AudioConverterFillComplexBuffer"))
    cb_ptr = __p3_fp_maud_conv()
    while true
      if out_frames + 8192 > ocap
        ocap = (out_frames + 8192) * 2
        out_pcm = realloc(out_pcm, ocap * ch * 4)
      raw_store_u32(nf_box, 0, 8192)
      raw_store_u32(abl, 0, 1)
      raw_store_u32(abl, 8, ch ## u32)
      raw_store_u32(abl, 12, (8192 * ch * 4) ## u32)
      raw_store_u64(abl, 16, (out_pcm + out_frames * ch * 4) ## u64)
      if ffi_call_i32_6(fp_fill, conv, cb_ptr, cin, nf_box, abl, 0) != 0
        ffi_call_i32_1(__qm_sym(at, wvalue_bits("AudioConverterDispose")), conv)
        free(pcm)
        free(out_pcm)
        __qm_pool_pop(pool)
        w_raise(wvalue_bits("audio_decode_f32: resampling failed"))
      pkts = (raw_load_u32(nf_box, 0) ## u64) ## i64
      if pkts == 0
        break
      out_frames += pkts
    ffi_call_i32_1(__qm_sym(at, wvalue_bits("AudioConverterDispose")), conv)
    free(pcm)
  data_bytes = (out_frames ## u64) * (ch ## u64) * 4
  rf64 = data_bytes >= 0xFFFF_FF00 ? 1 : 0
  hdr = stack_alloc(80)
  hlen = __maud_wav_f32_hdr(hdr, rf64, out_frames, out_sr, ch)
  tmp = stack_alloc(4200)
  dl = strlen(dst)
  raw_memcpy(tmp, dst, dl)
  raw_memcpy(tmp + dl, __qm_cstr(wvalue_bits(".tmp.")), 5)
  pl = __qm_i64_cstr(getpid(), tmp + dl + 5)
  raw_store_u8(tmp, dl + 5 + pl, 46)
  seq = __qm_atomic_add_i64(__qm_init() + 12336, 1)
  __qm_i64_cstr(seq, tmp + dl + 6 + pl)
  f = fopen(tmp, __qm_cstr(wvalue_bits("wb")))
  if f == 0
    free(out_pcm)
    __qm_pool_pop(pool)
    __media_raise2(wvalue_bits("audio_decode_f32: cannot create "), tmp)
  wok = fwrite(hdr, 1, hlen, f) == hlen ? 1 : 0
  if wok != 0 && data_bytes > 0
    wok = fwrite(out_pcm, 1, data_bytes ## i64, f) == (data_bytes ## i64) ? 1 : 0
  if fclose(f) != 0
    wok = 0
  free(out_pcm)
  if wok == 0 || rename(tmp, dst) != 0
    unlink(tmp)
    __qm_pool_pop(pool)
    __media_raise2(wvalue_bits("audio_decode_f32: writing failed: "), dst)
  __qm_pool_pop(pool)
  res = w_array_new_empty()
  res = w_array_push(res, __wv_int(out_frames))
  res = w_array_push(res, __wv_int(out_sr))
  w_array_push(res, __wv_int(ch))

fn w_media_vdsp_fft(rev, imv, nv, dirv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_media_vdsp_fft")
  n = __p3_num0(nv, ~0.0, wvalue_bits("n")) ## i64
  dir = __p3_num0(dirv, ~1.0, wvalue_bits("dir")) ## i64
  if n < 2 || (n & (n - 1)) != 0 || !__wv_is_array?(rev) || !__wv_is_array?(imv)
    return 1
  ra = WArrayMetaView.at(__wv_arr_ptr(rev))
  ia = WArrayMetaView.at(__wv_arr_ptr(imv))
  if (ra$ebits ## i64) != -64 || (ia$ebits ## i64) != -64 || (ra$size ## i64) < n || (ia$size ## i64) < n
    return 1
  acc = __qm_accel()
  fp_cr = __qm_sym(acc, wvalue_bits("vDSP_create_fftsetupD"))
  fp_zp = __qm_sym(acc, wvalue_bits("vDSP_fft_zipD"))
  if fp_cr == 0 || fp_zp == 0
    return 1
  log2n = 0
  t = n
  while (t & 1) == 0
    log2n += 1
    t = t >> 1
  st = __qm_init()
  mtx = raw_load_i64(st, 264)
  pthread_mutex_lock(mtx)
  cur_log2 = raw_load_i64(st, 12328)
  setup = raw_load_i64(st, 12320)
  if log2n > cur_log2 || setup == 0
    want = log2n < 18 ? 18 : log2n
    ns = ffi_call_2(fp_cr, want, 0)
    if ns != 0
      setup = ns
      cur_log2 = want
      raw_store_u64(st, 12320, setup ## u64)
      raw_store_u64(st, 12328, cur_log2 ## u64)
  pthread_mutex_unlock(mtx)
  if setup == 0 || log2n > cur_log2
    return 1
  split = stack_alloc(16)
  raw_store_u64(split, 0, ((ra$slots ## i64) + (ra$start ## i64) * 8) ## u64)
  raw_store_u64(split, 8, ((ia$slots ## i64) + (ia$start ## i64) * 8) ## u64)
  ffi_call_5(fp_zp, setup, split, 1, log2n, dir >= 0 ? 1 : -1)
  2

fn w_media_hardlink(srcv, dstv) (i64, i64) i64
  Tungsten.export!("w_media_hardlink")
  src = stack_alloc(4096)
  dst = stack_alloc(4096)
  if __qm_str_copy(dstv, dst, 4096) <= 0 || __qm_str_copy(srcv, src, 4096) < 0
    return 1
  if raw_load_u8(src, 0) == 0
    return mkdir(dst, 0o700) == 0 ? 2 : 1
  unlink(dst)
  link(src, dst) == 0 ? 2 : 1

fn __mstu_tp_at(bus, idx, c, h) (i64, i64, i64, i64) f64
  tp = __qm_f32_load(bus, idx * 2 + c).abs
  p = 0
  while p < 4
    hp = h + p * 12 * 8
    acc = ~0.0
    k = 0
    while k < 12
      acc += __qm_f32_load(bus, (idx + k - 5) * 2 + c) * raw_load_f64(hp, k * 8)
      k += 1
    av = acc.abs
    if av > tp
      tp = av
    p += 1
  tp

fn __mstu_op_mix_rgba_1(op, a1, a2, a3) (i64, i64, i64, i64) i64
  ap = __qm_int(__qm_arr_at(a1, 0), 0, wvalue_bits("a"))
  bp = __qm_int(__qm_arr_at(a1, 1), 0, wvalue_bits("b"))
  stride = __qm_int(__qm_arr_at(a1, 2), 0, wvalue_bits("stride"))
  w = __qm_int(__qm_arr_at(a1, 3), 0, wvalue_bits("w"))
  h = __qm_int(__qm_arr_at(a1, 4), 0, wvalue_bits("h"))
  t = __p3_num0(a2, ~0.0, wvalue_bits("t"))
  s = ~1.0 - t
  y = 0
  while y < h
    ra = ap + y * stride
    rb = bp + y * stride
    x = 0
    while x < w
      p = x * 4
      ch = 0
      while ch < 3
        iv = (((raw_load_u8(ra, p + ch) ## i64) ## f64) * s + ((raw_load_u8(rb, p + ch) ## i64) ## f64) * t + ~0.5).floor ## i64
        raw_store_u8(rb, p + ch, (iv < 0 ? 0 : (iv > 255 ? 255 : iv)) ## u8)
        ch += 1
      raw_store_u8(rb, p + 3, 255)
      x += 1
    y += 1
  return __wv_int(0)

fn __mstu_op_scale_rgba_3(op, a1, a2, a3) (i64, i64, i64, i64) i64
  dst = __qm_int(__qm_arr_at(a1, 0), 0, wvalue_bits("dst"))
  stride = __qm_int(__qm_arr_at(a1, 1), 0, wvalue_bits("stride"))
  w = __qm_int(__qm_arr_at(a1, 2), 0, wvalue_bits("w"))
  h = __qm_int(__qm_arr_at(a1, 3), 0, wvalue_bits("h"))
  s = __p3_num0(a2, ~1.0, wvalue_bits("s"))
  y = 0
  while y < h
    rb = dst + y * stride
    x = 0
    while x < w
      p = x * 4
      ch = 0
      while ch < 3
        iv = (((raw_load_u8(rb, p + ch) ## i64) ## f64) * s + ~0.5).floor ## i64
        raw_store_u8(rb, p + ch, (iv < 0 ? 0 : (iv > 255 ? 255 : iv)) ## u8)
        ch += 1
      x += 1
    y += 1
  return __wv_int(0)

fn __mstu_op_copy_rgb_5(op, a1, a2, a3) (i64, i64, i64, i64) i64
  src_addr = __qm_int(__qm_arr_at(a1, 0), 0, wvalue_bits("src"))
  stride = __qm_int(__qm_arr_at(a1, 1), 0, wvalue_bits("stride"))
  w = __qm_int(__qm_arr_at(a1, 2), 0, wvalue_bits("w"))
  y0 = __qm_int(__qm_arr_at(a1, 3), 0, wvalue_bits("y0"))
  y1 = __qm_int(__qm_arr_at(a1, 4), 0, wvalue_bits("y1"))
  depth = __qm_int(__qm_arr_at(a1, 5), 8, wvalue_bits("depth"))
  bpp = depth == 16 ? 6 : 3
  if y1 <= y0 || w <= 0
    return __wv_int(0)
  src = src_addr != 0 ? src_addr : __p3_u8_ptr(a3, (y1 - 1) * stride + w * 4, wvalue_bits("src_u8"))
  out = __p3_u8_ptr(a2, y1 * w * bpp, wvalue_bits("out"))
  y = y0
  while y < y1
    sp = src + y * stride
    dp = out + y * w * bpp
    x = 0
    if depth == 16
      while x < w
        __qm_put_le16(dp, x * 6, (raw_load_u8(sp, x * 4) ## i64) * 257)
        __qm_put_le16(dp, x * 6 + 2, (raw_load_u8(sp, x * 4 + 1) ## i64) * 257)
        __qm_put_le16(dp, x * 6 + 4, (raw_load_u8(sp, x * 4 + 2) ## i64) * 257)
        x += 1
    else
      while x < w
        raw_store_u8(dp, x * 3, raw_load_u8(sp, x * 4))
        raw_store_u8(dp, x * 3 + 1, raw_load_u8(sp, x * 4 + 1))
        raw_store_u8(dp, x * 3 + 2, raw_load_u8(sp, x * 4 + 2))
        x += 1
    y += 1
  return __wv_int(0)

fn __mstu_op_rgb_to_canvas_7(op, a1, a2, a3) (i64, i64, i64, i64) i64
  w = __qm_int(__qm_arr_at(a2, 0), 0, wvalue_bits("w"))
  y0 = __qm_int(__qm_arr_at(a2, 1), 0, wvalue_bits("y0"))
  y1 = __qm_int(__qm_arr_at(a2, 2), 0, wvalue_bits("y1"))
  dst = __qm_int(__qm_arr_at(a2, 3), 0, wvalue_bits("dst"))
  stride = __qm_int(__qm_arr_at(a2, 4), 0, wvalue_bits("stride"))
  if y1 <= y0 || w <= 0
    return __wv_int(0)
  src = __p3_u8_ptr(a1, y1 * w * 3, wvalue_bits("src"))
  y = y0
  while y < y1
    sp = src + y * w * 3
    dp = dst + y * stride
    x = 0
    while x < w
      raw_store_u8(dp, x * 4, raw_load_u8(sp, x * 3))
      raw_store_u8(dp, x * 4 + 1, raw_load_u8(sp, x * 3 + 1))
      raw_store_u8(dp, x * 4 + 2, raw_load_u8(sp, x * 3 + 2))
      raw_store_u8(dp, x * 4 + 3, 255)
      x += 1
    y += 1
  return __wv_int(0)

fn __mstu_op_copy_rows_9(op, a1, a2, a3) (i64, i64, i64, i64) i64
  src = __qm_int(__qm_arr_at(a1, 0), 0, wvalue_bits("src"))
  sstride = __qm_int(__qm_arr_at(a1, 1), 0, wvalue_bits("sstride"))
  xoff = __qm_int(__qm_arr_at(a1, 2), 0, wvalue_bits("xoff"))
  dst = __qm_int(__qm_arr_at(a1, 3), 0, wvalue_bits("dst"))
  dstride = __qm_int(__qm_arr_at(a1, 4), 0, wvalue_bits("dstride"))
  rbytes = __qm_int(__qm_arr_at(a1, 5), 0, wvalue_bits("rbytes"))
  rows = __qm_int(__qm_arr_at(a1, 6), 0, wvalue_bits("rows"))
  if rows <= 0 || rbytes <= 0
    return __wv_int(0)
  if xoff == 0 && sstride == dstride && rbytes == sstride
    raw_memcpy(dst, src, rows * sstride)
  else
    y = 0
    while y < rows
      raw_memcpy(dst + y * dstride, src + y * sstride + xoff, rbytes)
      y += 1
  return __wv_int(0)

fn __mstu_op_fill_rows_11(op, a1, a2, a3) (i64, i64, i64, i64) i64
  dst = __qm_int(__qm_arr_at(a1, 0), 0, wvalue_bits("dst"))
  stride = __qm_int(__qm_arr_at(a1, 1), 0, wvalue_bits("stride"))
  w = __qm_int(__qm_arr_at(a1, 2), 0, wvalue_bits("w"))
  y0 = __qm_int(__qm_arr_at(a1, 3), 0, wvalue_bits("y0"))
  y1 = __qm_int(__qm_arr_at(a1, 4), 0, wvalue_bits("y1"))
  rv = (__qm_int(__qm_arr_at(a1, 5), 0, wvalue_bits("r")) & 255) ## u32
  gv = (__qm_int(__qm_arr_at(a1, 6), 0, wvalue_bits("g")) & 255) ## u32
  bv = (__qm_int(__qm_arr_at(a1, 7), 0, wvalue_bits("b")) & 255) ## u32
  px = rv | (gv << 8) | (bv << 16) | 0xFF00_0000
  y = y0
  while y < y1
    row = dst + y * stride
    x = 0
    while x < w
      raw_store_u32(row, x * 4, px)
      x += 1
    y += 1
  return __wv_int(0)

fn __mstu_op_cmul1_13(op, a1, a2, a3) (i64, i64, i64, i64) i64
  n = __p3_num0(a3, ~0.0, wvalue_bits("n")) ## i64
  re = __p3_f64_ptr(__qm_arr_at(a1, 0), n, wvalue_bits("re"))
  im = __p3_f64_ptr(__qm_arr_at(a1, 1), n, wvalue_bits("im"))
  hr = __p3_f64_ptr(__qm_arr_at(a2, 0), n, wvalue_bits("hr"))
  hi = __p3_f64_ptr(__qm_arr_at(a2, 1), n, wvalue_bits("hi"))
  i = 0
  while i < n
    xr = raw_load_f64(re, i * 8)
    xi = raw_load_f64(im, i * 8)
    kr = raw_load_f64(hr, i * 8)
    ki = raw_load_f64(hi, i * 8)
    raw_store_f64(re, i * 8, xr * kr - xi * ki)
    raw_store_f64(im, i * 8, xr * ki + xi * kr)
    i += 1
  return __wv_int(0)

fn __mstu_op_cmul2_15(op, a1, a2, a3) (i64, i64, i64, i64) i64
  n = __p3_num0(a3, ~0.0, wvalue_bits("n")) ## i64
  re = __p3_f64_ptr(__qm_arr_at(a1, 0), n, wvalue_bits("re"))
  im = __p3_f64_ptr(__qm_arr_at(a1, 1), n, wvalue_bits("im"))
  ar = __p3_f64_ptr(__qm_arr_at(a1, 2), n, wvalue_bits("ar"))
  ai = __p3_f64_ptr(__qm_arr_at(a1, 3), n, wvalue_bits("ai"))
  h0r = __p3_f64_ptr(__qm_arr_at(a2, 0), n, wvalue_bits("h0r"))
  h0i = __p3_f64_ptr(__qm_arr_at(a2, 1), n, wvalue_bits("h0i"))
  h1r = __p3_f64_ptr(__qm_arr_at(a2, 2), n, wvalue_bits("h1r"))
  h1i = __p3_f64_ptr(__qm_arr_at(a2, 3), n, wvalue_bits("h1i"))
  i = 0
  while i < n
    xr = raw_load_f64(re, i * 8)
    xi = raw_load_f64(im, i * 8)
    k0r = raw_load_f64(h0r, i * 8)
    k0i = raw_load_f64(h0i, i * 8)
    k1r = raw_load_f64(h1r, i * 8)
    k1i = raw_load_f64(h1i, i * 8)
    raw_store_f64(ar, i * 8, xr * k1r - xi * k1i)
    raw_store_f64(ai, i * 8, xr * k1i + xi * k1r)
    raw_store_f64(re, i * 8, xr * k0r - xi * k0i)
    raw_store_f64(im, i * 8, xr * k0i + xi * k0r)
    i += 1
  return __wv_int(0)

fn __mstu_op_add_run_17(op, a1, a2, a3) (i64, i64, i64, i64) i64
  n = __qm_int(__qm_arr_at(a2, 0), 0, wvalue_bits("n"))
  p0 = __qm_int(__qm_arr_at(a2, 1), 0, wvalue_bits("p0"))
  m = __qm_int(__qm_arr_at(a2, 2), 0, wvalue_bits("m"))
  j = p0 < 0 ? -p0 : 0
  e = p0 + m > n ? n - p0 : m
  if j >= e
    return __wv_int(0)
  out = __p3_f64_ptr(__qm_arr_at(a1, 0), p0 + e, wvalue_bits("out"))
  y = __p3_f64_ptr(__qm_arr_at(a1, 1), e, wvalue_bits("y"))
  while j < e
    raw_store_f64(out, (p0 + j) * 8, raw_load_f64(out, (p0 + j) * 8) + raw_load_f64(y, j * 8))
    j += 1
  return __wv_int(0)

fn __mstu_op_reverb_mix_19(op, a1, a2, a3) (i64, i64, i64, i64) i64
  n = __qm_int(__qm_arr_at(a2, 0), 0, wvalue_bits("n"))
  total = __qm_int(__qm_arr_at(a2, 1), 0, wvalue_bits("total"))
  wet = __qm_num_or(__qm_arr_at(a3, 0), ~0.0, wvalue_bits("wet"))
  pl = __qm_num_or(__qm_arr_at(a3, 1), ~1.0, wvalue_bits("pl"))
  pr = __qm_num_or(__qm_arr_at(a3, 2), ~1.0, wvalue_bits("pr"))
  dry = ~1.0 - wet * ~0.5
  xp = __p3_f64_ptr(__qm_arr_at(a1, 0), n, wvalue_bits("x"))
  outl = __p3_f64_ptr(__qm_arr_at(a1, 1), total, wvalue_bits("outl"))
  outr = __p3_f64_ptr(__qm_arr_at(a1, 2), total, wvalue_bits("outr"))
  i = 0
  while i < total
    d = i < n ? raw_load_f64(xp, i * 8) : ~0.0
    raw_store_f64(outl, i * 8, (d * dry + raw_load_f64(outl, i * 8) * wet) * pl)
    raw_store_f64(outr, i * 8, (d * dry + raw_load_f64(outr, i * 8) * wet) * pr)
    i += 1
  return __wv_int(0)

fn __mstu_op_k_weight_21(op, a1, a2, a3) (i64, i64, i64, i64) i64
  n = __qm_int(__qm_arr_at(a3, 0), 0, wvalue_bits("n"))
  sub = __qm_int(__qm_arr_at(a3, 1), 4800, wvalue_bits("sub"))
  nb = sub > 0 ? n / sub : 0
  if nb <= 0
    return __wv_int(0)
  bus = __p3_f32_ptr(a1, nb * sub * 2, wvalue_bits("bus"))
  zs = __p3_f64_ptr(a2, nb, wvalue_bits("zs"))
  sb0 = ~1.53512485958697
  sb1 = -~2.69169618940638
  sb2 = ~1.19839281085285
  sa1 = -~1.69065929318241
  sa2 = ~0.73248077421585
  ha1 = -~1.99004745483398
  ha2 = ~0.99007225036621
  ax1 = ~0.0; ax2 = ~0.0; ay1 = ~0.0; ay2 = ~0.0; au1 = ~0.0; au2 = ~0.0; av1 = ~0.0; av2 = ~0.0
  bx1 = ~0.0; bx2 = ~0.0; by1 = ~0.0; by2 = ~0.0; bu1 = ~0.0; bu2 = ~0.0; bv1 = ~0.0; bv2 = ~0.0
  dsub = sub ## f64
  b = 0
  while b < nb
    s0 = ~0.0
    s1 = ~0.0
    i = b * sub
    lim = (b + 1) * sub
    while i < lim
      xa = __qm_f32_load(bus, i * 2)
      xb = __qm_f32_load(bus, i * 2 + 1)
      ya = sb0 * xa + sb1 * ax1 + sb2 * ax2 - sa1 * ay1 - sa2 * ay2
      yb = sb0 * xb + sb1 * bx1 + sb2 * bx2 - sa1 * by1 - sa2 * by2
      ax2 = ax1; ax1 = xa; ay2 = ay1; ay1 = ya
      bx2 = bx1; bx1 = xb; by2 = by1; by1 = yb
      va = ya - ~2.0 * au1 + au2 - ha1 * av1 - ha2 * av2
      vb = yb - ~2.0 * bu1 + bu2 - ha1 * bv1 - ha2 * bv2
      au2 = au1; au1 = ya; av2 = av1; av1 = va
      bu2 = bu1; bu1 = yb; bv2 = bv1; bv1 = vb
      s0 += va * va
      s1 += vb * vb
      i += 1
    raw_store_f64(zs, b * 8, (s0 + s1) / dsub)
    b += 1
  return __wv_int(nb)

fn __mstu_op_tp_gain_23(op, a1, a2, a3) (i64, i64, i64, i64) i64
  n = __qm_int(__qm_arr_at(a3, 0), 0, wvalue_bits("n"))
  ceil_v = __qm_num_or(__qm_arr_at(a3, 1), ~1.0, wvalue_bits("ceil"))
  gv = __qm_arr_at(a3, 2)
  if n <= 0
    return __wv_box_f64(~0.0)
  bus = __p3_f32_ptr(a1, n * 2, wvalue_bits("bus"))
  h = __p3_f64_ptr(a2, 48, wvalue_bits("h"))
  gp = gv != 0 ? __p3_f32_ptr(gv, n, wvalue_bits("g")) : 0
  bound = ~0.0
  p = 0
  while p < 4
    s = ~0.0
    k = 0
    while k < 12
      s += raw_load_f64(h, (p * 12 + k) * 8).abs
      k += 1
    if s > bound
      bound = s
    p += 1
  bound *= (~1.0 + ~1.0e-9)
  maxtp = ~0.0
  safe = ceil_v / ~1.7
  nb = n / 256 + 1
  bm = calloc(nb, 8)
  sm = stack_alloc(288)
  b = 0
  while b < nb
    lo = b * 256
    hi = lo + 256 < n ? lo + 256 : n
    bmax = ~0.0
    i2 = lo * 2
    e2 = hi * 2
    while i2 < e2
      av = __qm_f32_load(bus, i2).abs
      if av > bmax
        bmax = av
      i2 += 1
    raw_store_f64(bm, b * 8, bmax)
    b += 1
  b = 0
  while b < nb
    lo = b * 256
    hi = lo + 256 < n ? lo + 256 : n
    if lo < hi
      near = raw_load_f64(bm, b * 8)
      if b > 0 && raw_load_f64(bm, (b - 1) * 8) > near
        near = raw_load_f64(bm, (b - 1) * 8)
      if b + 1 < nb && raw_load_f64(bm, (b + 1) * 8) > near
        near = raw_load_f64(bm, (b + 1) * 8)
      if near <= safe
        if gp != 0
          i = lo
          while i < hi
            __qm_f32_store(gp, i, ~1.0)
            i += 1
      else
        base = lo - 16
        c = 0
        while c < 2
          j = 0
          while j < 18
            aa = base + j * 16
            ee = aa + 16
            if aa < 0
              aa = 0
            if ee > n
              ee = n
            mv = ~0.0
            ii = aa
            while ii < ee
              vv = __qm_f32_load(bus, ii * 2 + c).abs
              if vv > mv
                mv = vv
              ii += 1
            raw_store_f64(sm, (c * 18 + j) * 8, mv)
            j += 1
          c += 1
        i = lo
        while i < hi
          gi = ~1.0
          c = 0
          while c < 2
            tp = __qm_f32_load(bus, i * 2 + c).abs
            if i >= 6 && i + 6 < n
              wm = raw_load_f64(sm, (c * 18 + (i - 5 - base) / 16) * 8)
              w2 = raw_load_f64(sm, (c * 18 + (i + 6 - base) / 16) * 8)
              if w2 > wm
                wm = w2
              lim = maxtp < ceil_v ? maxtp : ceil_v
              if wm * bound > lim
                tp = __mstu_tp_at(bus, i, c, h)
            if tp > maxtp
              maxtp = tp
            qv = tp > ceil_v ? ceil_v / tp : ~1.0
            if qv < gi
              gi = qv
            c += 1
          if gp != 0
            __qm_f32_store(gp, i, gi)
          i += 1
    b += 1
  free(bm)
  return __wv_box_f64(maxtp)

fn __mstu_op_limit_apply_25(op, a1, a2, a3) (i64, i64, i64, i64) i64
  n = __qm_int(__qm_arr_at(a3, 0), 0, wvalue_bits("n"))
  w = __qm_int(__qm_arr_at(a3, 1), 1, wvalue_bits("w"))
  rel = __qm_num_or(__qm_arr_at(a3, 2), ~0.0, wvalue_bits("release"))
  if n <= 0
    return __wv_int(0)
  bus = __p3_f32_ptr(a1, n * 2, wvalue_bits("bus"))
  gp = __p3_f32_ptr(a2, n, wvalue_bits("g"))
  mp = malloc(n * 4)
  dq = malloc(n * 8)
  head = 0
  tail = 0
  span = 2 * w
  i = n - 1
  while i >= 0
    lim = i + span
    while head < tail && raw_load_i64(dq, head * 8) > lim
      head += 1
    gi = __qm_f32_load(gp, i)
    if gi >= ~1.0 && (head == tail || __qm_f32_load(gp, raw_load_i64(dq, head * 8)) >= ~1.0)
      head = 0
      tail = 0
      __qm_f32_store(mp, i, gi)
    else
      while head < tail && __qm_f32_load(gp, raw_load_i64(dq, (tail - 1) * 8)) >= gi
        tail -= 1
      raw_store_u64(dq, tail * 8, i ## u64)
      tail += 1
      __qm_f32_store(mp, i, __qm_f32_load(gp, raw_load_i64(dq, head * 8)))
    i -= 1
  free(dq)
  acc = ~0.0
  i = 0
  while i < w && i < n
    acc += __qm_f32_load(mp, i)
    i += 1
  gcur = ~1.0
  dw = w > 0 ? (w ## f64) : ~1.0
  i = 0
  while i < n
    avg = ~0.0
    if i >= w
      acc = acc + __qm_f32_load(mp, i) - __qm_f32_load(mp, i - w)
      avg = acc / dw
    else
      avg = __qm_f32_load(mp, i)
    gcur = gcur + (~1.0 - gcur) * rel
    if avg < gcur
      gcur = avg
    __qm_f32_store(bus, i * 2, __qm_f32_load(bus, i * 2) * gcur)
    __qm_f32_store(bus, i * 2 + 1, __qm_f32_load(bus, i * 2 + 1) * gcur)
    i += 1
  free(mp)
  return __wv_int(0)

fn __mstu_op_place_q28_27(op, a1, a2, a3) (i64, i64, i64, i64) i64
  nbus = __qm_int(__qm_arr_at(a3, 0), 0, wvalue_bits("nbus"))
  n = __qm_int(__qm_arr_at(a3, 1), 0, wvalue_bits("n"))
  s0 = __qm_int(__qm_arr_at(a3, 2), 0, wvalue_bits("s0"))
  i = s0 < 0 ? -s0 : 0
  e = s0 + n > nbus ? nbus - s0 : n
  if i >= e
    return __wv_int(0)
  bus = __p3_f32_ptr(a1, (s0 + e) * 2, wvalue_bits("bus"))
  src = __p3_i32_ptr(a2, e * 2, wvalue_bits("src"))
  sc = ~1.0 / ~268435456.0
  while i < e
    p = s0 + i
    __qm_f32_store(bus, p * 2, __qm_f32_load(bus, p * 2) + ((raw_load_i32(src, i * 8) ## i64) ## f64) * sc)
    __qm_f32_store(bus, p * 2 + 1, __qm_f32_load(bus, p * 2 + 1) + ((raw_load_i32(src, i * 8 + 4) ## i64) ## f64) * sc)
    i += 1
  return __wv_int(0)

fn __mstu_op_place_run_29(op, a1, a2, a3) (i64, i64, i64, i64) i64
  nbus = __qm_int(__qm_arr_at(a2, 0), 0, wvalue_bits("nbus"))
  n = __qm_int(__qm_arr_at(a2, 1), 0, wvalue_bits("n"))
  s0 = __qm_int(__qm_arr_at(a2, 2), 0, wvalue_bits("s0"))
  nduck = __qm_int(__qm_arr_at(a2, 3), 0, wvalue_bits("nduck"))
  gain = __qm_num_or(__qm_arr_at(a3, 0), ~1.0, wvalue_bits("gain"))
  depth = __qm_num_or(__qm_arr_at(a3, 1), ~0.0, wvalue_bits("depth"))
  duckv = __qm_arr_at(a3, 2)
  i = s0 < 0 ? -s0 : 0
  e = s0 + n > nbus ? nbus - s0 : n
  if i >= e
    return __wv_int(0)
  bus = __p3_f32_ptr(__qm_arr_at(a1, 0), (s0 + e) * 2, wvalue_bits("bus"))
  left = __p3_f64_ptr(__qm_arr_at(a1, 1), e, wvalue_bits("left"))
  right = __p3_f64_ptr(__qm_arr_at(a1, 2), e, wvalue_bits("right"))
  duck = (depth != ~0.0 && duckv != 0 && nduck > 0) ? __p3_f64_ptr(duckv, nduck, wvalue_bits("duck")) : 0
  if depth == ~0.0
    while i < e
      p = s0 + i
      __qm_f32_store(bus, p * 2, __qm_f32_load(bus, p * 2) + raw_load_f64(left, i * 8) * gain)
      __qm_f32_store(bus, p * 2 + 1, __qm_f32_load(bus, p * 2 + 1) + raw_load_f64(right, i * 8) * gain)
      i += 1
  else
    cb = -1
    g = gain
    while i < e
      p = s0 + i
      b = p / 64
      if b != cb
        cb = b
        d = (duck != 0 && b < nduck) ? raw_load_f64(duck, b * 8) : ~0.0
        g = gain * (depth * d * ~0.11512925464970229).exp
      __qm_f32_store(bus, p * 2, __qm_f32_load(bus, p * 2) + raw_load_f64(left, i * 8) * g)
      __qm_f32_store(bus, p * 2 + 1, __qm_f32_load(bus, p * 2 + 1) + raw_load_f64(right, i * 8) * g)
      i += 1
  return __wv_int(0)

fn __mstu_op_duck_env_31(op, a1, a2, a3) (i64, i64, i64, i64) i64
  nbus = __qm_int(__qm_arr_at(a3, 0), 0, wvalue_bits("nbus"))
  nb = __qm_int(__qm_arr_at(a3, 1), 0, wvalue_bits("nb"))
  attack = __qm_num_or(__qm_arr_at(a3, 2), ~0.01, wvalue_bits("attack"))
  release = __qm_num_or(__qm_arr_at(a3, 3), ~0.1, wvalue_bits("release"))
  full = __qm_num_or(__qm_arr_at(a3, 4), ~1.0, wvalue_bits("full"))
  sr = __qm_int(__qm_arr_at(a3, 5), 48000, wvalue_bits("sr"))
  if nb <= 0
    return __wv_int(0)
  bus = __p3_f32_ptr(a1, nbus * 2, wvalue_bits("bus"))
  out = __p3_f64_ptr(a2, nb, wvalue_bits("out"))
  au = (-~1.0 / (attack * (sr ## f64) / ~64.0)).exp
  ad = (-~1.0 / (release * (sr ## f64) / ~64.0)).exp
  acc = ~0.0
  b = 0
  while b < nb
    mx = ~0.0
    i = b * 64
    e = i + 64 < nbus ? i + 64 : nbus
    while i < e
      vv = (__qm_f32_load(bus, i * 2).abs + __qm_f32_load(bus, i * 2 + 1).abs) * ~0.5
      if vv > mx
        mx = vv
      i += 1
    acc = mx > acc ? (au * acc + (~1.0 - au) * mx) : (ad * acc + (~1.0 - ad) * mx)
    d = acc / full
    if d > ~1.0
      d = ~1.0
    raw_store_f64(out, b * 8, d)
    b += 1
  return __wv_int(0)

fn __mstu_op_pack_s24_33(op, a1, a2, a3) (i64, i64, i64, i64) i64
  f0 = __qm_int(__qm_arr_at(a3, 0), 0, wvalue_bits("f0"))
  n = __qm_int(__qm_arr_at(a3, 1), 0, wvalue_bits("n"))
  if n <= 0
    return __wv_int(0)
  bus = __p3_f32_ptr(a1, (f0 + n) * 2, wvalue_bits("bus")) + f0 * 8
  buf = __p3_u8_ptr(a2, n * 6, wvalue_bits("buf"))
  total = n * 2
  i = 0
  while i < total
    v = __qm_f32_load(bus, i) * ~8388607.0
    if v > ~8388607.0
      v = ~8388607.0
    elsif v < -~8388608.0
      v = -~8388608.0
    u = ((v + ~0.5).floor ## i64) ## u64
    raw_store_u8(buf, i * 3, (u & 0xFF) ## u8)
    raw_store_u8(buf, i * 3 + 1, ((u >> 8) & 0xFF) ## u8)
    raw_store_u8(buf, i * 3 + 2, ((u >> 16) & 0xFF) ## u8)
    i += 1
  return __wv_int(0)

fn __mstu_op_pack_q28_35(op, a1, a2, a3) (i64, i64, i64, i64) i64
  f0 = __qm_int(__qm_arr_at(a3, 0), 0, wvalue_bits("f0"))
  n = __qm_int(__qm_arr_at(a3, 1), 0, wvalue_bits("n"))
  if n <= 0
    return __wv_int(0)
  left = __p3_f64_ptr(__qm_arr_at(a1, 0), f0 + n, wvalue_bits("left")) + f0 * 8
  right = __p3_f64_ptr(__qm_arr_at(a1, 1), f0 + n, wvalue_bits("right")) + f0 * 8
  buf = __p3_u8_ptr(a2, n * 8, wvalue_bits("buf"))
  sat = 0
  i = 0
  while i < n
    c = 0
    while c < 2
      v = raw_load_f64(c == 0 ? left : right, i * 8) * ~268435456.0
      if v > ~2147483647.0
        v = ~2147483647.0
        sat += 1
      elsif v < -~2147483648.0
        v = -~2147483648.0
        sat += 1
      q = (v + ~0.5).floor ## i64
      if q > 2147483647
        q = 2147483647
      __qm_put_le32(buf, (i * 2 + c) * 4, q)
      c += 1
    i += 1
  return __wv_int(sat)

fn __mstu_op_wav_deinterleave_37(op, a1, a2, a3) (i64, i64, i64, i64) i64
  frames = __qm_int(__qm_arr_at(a3, 0), 0, wvalue_bits("frames"))
  ch = __qm_int(__qm_arr_at(a3, 1), 2, wvalue_bits("ch"))
  if frames <= 0
    return __wv_int(0)
  fv = __p3_f32_ptr(a1, frames * ch, wvalue_bits("fv"))
  left = __p3_f64_ptr(__qm_arr_at(a2, 0), frames, wvalue_bits("left"))
  right = __p3_f64_ptr(__qm_arr_at(a2, 1), frames, wvalue_bits("right"))
  i = 0
  if ch == 1
    while i < frames
      v = __qm_f32_load(fv, i)
      raw_store_f64(left, i * 8, v)
      raw_store_f64(right, i * 8, v)
      i += 1
  else
    while i < frames
      raw_store_f64(left, i * 8, __qm_f32_load(fv, i * ch))
      raw_store_f64(right, i * 8, __qm_f32_load(fv, i * ch + 1))
      i += 1
  return __wv_int(frames)

fn w_media_studio_op(opv, a1, a2, a3) (i64, i64, i64, i64) i64
  Tungsten.export!("w_media_studio_op")
  op = stack_alloc(32)
  __qm_str_copy(opv, op, 32)
  if strcmp(op, __qm_cstr(wvalue_bits("mix_rgba"))) == 0
    return __mstu_op_mix_rgba_1(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("scale_rgba"))) == 0
    return __mstu_op_scale_rgba_3(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("copy_rgb"))) == 0
    return __mstu_op_copy_rgb_5(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("rgb_to_canvas"))) == 0
    return __mstu_op_rgb_to_canvas_7(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("copy_rows"))) == 0
    return __mstu_op_copy_rows_9(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("fill_rows"))) == 0
    return __mstu_op_fill_rows_11(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("cmul1"))) == 0
    return __mstu_op_cmul1_13(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("cmul2"))) == 0
    return __mstu_op_cmul2_15(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("add_run"))) == 0
    return __mstu_op_add_run_17(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("reverb_mix"))) == 0
    return __mstu_op_reverb_mix_19(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("k_weight"))) == 0
    return __mstu_op_k_weight_21(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("tp_gain"))) == 0
    return __mstu_op_tp_gain_23(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("limit_apply"))) == 0
    return __mstu_op_limit_apply_25(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("place_q28"))) == 0
    return __mstu_op_place_q28_27(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("place_run"))) == 0
    return __mstu_op_place_run_29(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("duck_env"))) == 0
    return __mstu_op_duck_env_31(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("pack_s24"))) == 0
    return __mstu_op_pack_s24_33(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("pack_q28"))) == 0
    return __mstu_op_pack_q28_35(op, a1, a2, a3)
  if strcmp(op, __qm_cstr(wvalue_bits("wav_deinterleave"))) == 0
    return __mstu_op_wav_deinterleave_37(op, a1, a2, a3)
  __media_raise2(wvalue_bits("w_media_studio_op: unknown op "), op)

# ==============================================================================
# Section 7: AVAudioPlayer (8 exports, handle kind 7)
# ==============================================================================

fn w_media_audio_open(pathv) (i64) i64
  Tungsten.export!("w_media_audio_open")
  __media_req_macos(wvalue_bits("w_media_audio_open"))
  __qm_avf()
  pool = __qm_pool_push()
  path = stack_alloc(4096)
  if __qm_str_copy(pathv, path, 4096) <= 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("audio_open: path must be a string"))
  url = __qm_nsurl_file(path)
  err_box = stack_alloc(8)
  raw_store_u64(err_box, 0, 0)
  cls = __qm_cls(wvalue_bits("AVAudioPlayer"))
  pl = cls != 0 ? __qm_msg2(__qm_msg0(cls, wvalue_bits("alloc")), wvalue_bits("initWithContentsOfURL:error:"), url, err_box) : 0
  if pl == 0
    __qm_pool_pop(pool)
    __media_raise2(wvalue_bits("audio_open: cannot open "), path)
  __qm_msg0(pl, wvalue_bits("prepareToPlay"))
  a = raw_calloc(1, 16)
  raw_store_u64(a, 0, pl ## u64)
  __qm_pool_pop(pool)
  __wv_int(__media_handle_new(a, 7))

fn w_media_audio_play(hv, tv) (i64, i64) i64
  Tungsten.export!("w_media_audio_play")
  a = __media_handle_get(hv, 7, wvalue_bits("audio_play"))
  pl = raw_load_i64(a, 0)
  at = __qm_num_or(tv, -~1.0, wvalue_bits("time"))
  if at >= ~0.0
    __qm_msg_1d(pl, wvalue_bits("setCurrentTime:"), at)
  (__qm_msg0(pl, wvalue_bits("play")) & 0xFF) != 0 ? 2 : 1

fn w_media_audio_pause(hv) (i64) i64
  Tungsten.export!("w_media_audio_pause")
  a = __media_handle_get(hv, 7, wvalue_bits("audio_pause"))
  __qm_msg0(raw_load_i64(a, 0), wvalue_bits("pause"))
  2

fn w_media_audio_stop(hv) (i64) i64
  Tungsten.export!("w_media_audio_stop")
  a = __media_handle_get(hv, 7, wvalue_bits("audio_stop"))
  pl = raw_load_i64(a, 0)
  __qm_msg0(pl, wvalue_bits("stop"))
  __qm_msg_1d(pl, wvalue_bits("setCurrentTime:"), ~0.0)
  __qm_msg0(pl, wvalue_bits("prepareToPlay"))
  2

fn w_media_audio_time(hv) (i64) i64
  Tungsten.export!("w_media_audio_time")
  a = __media_handle_get(hv, 7, wvalue_bits("audio_time"))
  __wv_box_f64(__qm_msg_f64_0(raw_load_i64(a, 0), wvalue_bits("currentTime")))

fn w_media_audio_volume(hv, vv) (i64, i64) i64
  Tungsten.export!("w_media_audio_volume")
  a = __media_handle_get(hv, 7, wvalue_bits("audio_volume"))
  g = __qm_num_or(vv, ~1.0, wvalue_bits("volume"))
  if g < ~0.0
    g = ~0.0
  elsif g > ~1.0
    g = ~1.0
  __p3_msg_1f32(raw_load_i64(a, 0), wvalue_bits("setVolume:"), g)
  2

fn w_media_audio_info(hv) (i64) i64
  Tungsten.export!("w_media_audio_info")
  a = __media_handle_get(hv, 7, wvalue_bits("audio_info"))
  pool = __qm_pool_push()
  pl = raw_load_i64(a, 0)
  dur = __qm_msg_f64_0(pl, wvalue_bits("duration"))
  playing = (__qm_msg0(pl, wvalue_bits("isPlaying")) & 0xFF) != 0 ? 1 : 0
  settings = __qm_msg0(pl, wvalue_bits("settings"))
  sr_key = __qm_const_ptr(__qm_avf(), wvalue_bits("AVSampleRateKey"))
  sr_num = (settings != 0 && sr_key != 0) ? __qm_msg1(settings, wvalue_bits("objectForKey:"), sr_key) : 0
  sr = sr_num != 0 ? __qm_msg_f64_0(sr_num, wvalue_bits("doubleValue")) : ~0.0
  nch = __qm_msg0(pl, wvalue_bits("numberOfChannels"))
  __qm_pool_pop(pool)
  out = w_array_new_empty()
  out = w_array_push(out, __wv_box_f64(dur))
  out = w_array_push(out, __wv_int(playing))
  out = w_array_push(out, __wv_box_f64(sr))
  w_array_push(out, __wv_int(nch))

fn w_media_audio_close(hv) (i64) i64
  Tungsten.export!("w_media_audio_close")
  a = __media_handle_peek(hv, 7)
  if a == 0
    return 1
  __media_handle_drop(hv, 7)
  pl = raw_load_i64(a, 0)
  __qm_msg0(pl, wvalue_bits("stop"))
  __qm_msg0(pl, wvalue_bits("release"))
  raw_free(a)
  2

# ==============================================================================
# Section 8: CoreMIDI (10 exports, handle kinds 8 MIDIOUT, 9 MIDIIN)
# ==============================================================================

fn __mmidi_load(what_wv) (i64) i64
  __media_req_macos(what_wv)
  st = __qm_init()
  ld = raw_load_i64(st, 12296)
  if ld == 1
    return __qm_midi()
  if ld == -1
    w_raise(w_str_concat(what_wv, wvalue_bits(": CoreMIDI is not available")))
  lib = __qm_midi()
  if lib == 0
    raw_store_u64(st, 12296, (-1) ## u64)
    w_raise(w_str_concat(what_wv, wvalue_bits(": CoreMIDI could not be loaded")))
  fp_cc = __qm_sym(lib, wvalue_bits("MIDIClientCreate"))
  if fp_cc == 0
    raw_store_u64(st, 12296, (-1) ## u64)
    w_raise(w_str_concat(what_wv, wvalue_bits(": CoreMIDI missing MIDIClientCreate")))
  nm = __qm_cfstr_wv(wvalue_bits("Tungsten"))
  cl_box = stack_alloc(8)
  raw_store_u64(cl_box, 0, 0)
  os = ffi_call_i32_4(fp_cc, nm, 0, 0, cl_box)
  __qm_cfrelease(nm)
  if os != 0
    raw_store_u64(st, 12296, (-1) ## u64)
    w_raise(w_str_concat(what_wv, wvalue_bits(": MIDIClientCreate failed")))
  raw_store_u64(st, 12304, raw_load_u32(cl_box, 0) ## u64)
  raw_store_u64(st, 12296, 1)
  lib

fn __mmidi_name(lib, ep) (i64, i64) i64
  k = __qm_const_ptr(lib, wvalue_bits("kMIDIPropertyDisplayName"))
  fp = __qm_sym(lib, wvalue_bits("MIDIObjectGetStringProperty"))
  s_box = stack_alloc(8)
  raw_store_u64(s_box, 0, 0)
  if fp != 0 && k != 0 && ffi_call_i32_3(fp, ep, k, s_box) == 0 && raw_load_i64(s_box, 0) != 0
    cfs = raw_load_i64(s_box, 0)
    wv = __qm_wv_from_cfstr(cfs)
    __qm_cfrelease(cfs)
    if wv != 0
      return wv
  wvalue_bits("")

fn w_media_midi_destinations() () i64
  Tungsten.export!("w_media_midi_destinations")
  lib = __mmidi_load(wvalue_bits("midi_destinations"))
  n = ffi_call_0(__qm_sym(lib, wvalue_bits("MIDIGetNumberOfDestinations")))
  fp_get = __qm_sym(lib, wvalue_bits("MIDIGetDestination"))
  out = w_array_new_empty()
  i = 0
  while i < n
    out = w_array_push(out, __mmidi_name(lib, ffi_call_1(fp_get, i)))
    i += 1
  out

fn w_media_midi_sources() () i64
  Tungsten.export!("w_media_midi_sources")
  lib = __mmidi_load(wvalue_bits("midi_sources"))
  n = ffi_call_0(__qm_sym(lib, wvalue_bits("MIDIGetNumberOfSources")))
  fp_get = __qm_sym(lib, wvalue_bits("MIDIGetSource"))
  out = w_array_new_empty()
  i = 0
  while i < n
    out = w_array_push(out, __mmidi_name(lib, ffi_call_1(fp_get, i)))
    i += 1
  out

# AMidiOut (24B): [0] port(u32), [4] dest(u32), [8] vsrc(u32)
fn w_media_midi_out_open(indexv, namev) (i64, i64) i64
  Tungsten.export!("w_media_midi_out_open")
  lib = __mmidi_load(wvalue_bits("midi_out"))
  client = raw_load_u32(__qm_init(), 12304) ## i64
  idx = __qm_int(indexv, -1, wvalue_bits("index"))
  o = raw_calloc(1, 24)
  if idx < 0
    nm = stack_alloc(256)
    if __qm_str_copy(namev, nm, 256) <= 0
      raw_memcpy(nm, __qm_cstr(wvalue_bits("Tungsten")), 9)
    cfs = __qm_cfstr_cstr(nm)
    os = ffi_call_i32_3(__qm_sym(lib, wvalue_bits("MIDISourceCreate")), client, cfs, o + 8)
    __qm_cfrelease(cfs)
    if os != 0
      raw_free(o)
      w_raise(wvalue_bits("midi_out: MIDISourceCreate failed"))
  else
    nd = ffi_call_0(__qm_sym(lib, wvalue_bits("MIDIGetNumberOfDestinations")))
    if idx >= nd
      raw_free(o)
      w_raise(wvalue_bits("midi_out: destination index out of range"))
    raw_store_u32(o, 4, ffi_call_1(__qm_sym(lib, wvalue_bits("MIDIGetDestination")), idx) ## u32)
    cfs = __qm_cfstr_wv(wvalue_bits("out"))
    os = ffi_call_i32_3(__qm_sym(lib, wvalue_bits("MIDIOutputPortCreate")), client, cfs, o)
    __qm_cfrelease(cfs)
    if os != 0
      raw_free(o)
      w_raise(wvalue_bits("midi_out: MIDIOutputPortCreate failed"))
  __wv_int(__media_handle_new(o, 8))

fn __mmidi_tx(o, ts_ticks, msg, n) (i64, u64, i64, i64) i64
  lib = __qm_midi()
  pl = stack_alloc(64)
  raw_memset(pl, 0, 64)
  pkt = ffi_call_1(__qm_sym(lib, wvalue_bits("MIDIPacketListInit")), pl)
  pkt = ffi_call_6(__qm_sym(lib, wvalue_bits("MIDIPacketListAdd")), pl, 64, pkt, ts_ticks ## i64, n, msg)
  if pkt == 0
    return 1
  vsrc = (raw_load_u32(o, 8) ## u64) ## i64
  os = vsrc != 0 ? ffi_call_i32_2(__qm_sym(lib, wvalue_bits("MIDIReceived")), vsrc, pl) : ffi_call_i32_3(__qm_sym(lib, wvalue_bits("MIDISend")), (raw_load_u32(o, 0) ## u64) ## i64, (raw_load_u32(o, 4) ## u64) ## i64, pl)
  os == 0 ? 2 : 1

fn w_media_midi_send_at(hv, whenv, bv) (i64, i64, i64) i64
  Tungsten.export!("w_media_midi_send_at")
  o = __media_handle_get(hv, 8, wvalue_bits("midi_send_at"))
  when_s = __qm_num_or(whenv, ~0.0, wvalue_bits("when"))
  if !__wv_is_array?(bv)
    w_raise(wvalue_bits("midi_send_at: the message is an array of 1 to 3 bytes"))
  sz = WArrayMetaView.at(__wv_arr_ptr(bv))$size ## i64
  msg = stack_alloc(8)
  n = 0
  while n < sz && n < 3
    raw_store_u8(msg, n, (__qm_int(__qm_arr_at(bv, n), 0, wvalue_bits("byte")) & 0xFF) ## u8)
    n += 1
  if n == 0
    return 1
  __mmidi_tx(o, when_s > ~0.0 ? __p3_s_to_host_ticks(when_s) : 0, msg, n)

fn w_media_midi_send(hv, b0v, b1v, b2v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_media_midi_send")
  o = __media_handle_get(hv, 8, wvalue_bits("midi_send"))
  msg = stack_alloc(8)
  raw_store_u8(msg, 0, (__qm_int(b0v, 0, wvalue_bits("status")) & 0xFF) ## u8)
  n = 1
  b1 = __qm_int(b1v, -1, wvalue_bits("data1"))
  b2 = __qm_int(b2v, -1, wvalue_bits("data2"))
  if b1 >= 0
    raw_store_u8(msg, n, (b1 & 0xFF) ## u8)
    n += 1
  if b2 >= 0
    raw_store_u8(msg, n, (b2 & 0xFF) ## u8)
    n += 1
  __mmidi_tx(o, 0, msg, n)

fn w_media_midi_flush(hv) (i64) i64
  Tungsten.export!("w_media_midi_flush")
  o = __media_handle_get(hv, 8, wvalue_bits("midi_flush"))
  dest = (raw_load_u32(o, 4) ## u64) ## i64
  fp = __qm_sym(__qm_midi(), wvalue_bits("MIDIFlushOutput"))
  if fp == 0 || dest == 0
    return 1
  ffi_call_i32_1(fp, dest) == 0 ? 2 : 1

# AMidiIn (96B): [0] port(u32), [4] vdst(u32), [8] n(i32), [12] cap(i32), [16] q_ptr(16B/item), [24..88] mutex
fn __mmidi_read_cb(pl, refcon, src) (i64, i64, i64) i64
  Tungsten.export!("__w_p3_mmidi_read_cb")
  gcw = w_gc_foreign_enter(0)
  r = __mmidi_read_cb__cb_body(pl, refcon, src)
  w_gc_foreign_leave(gcw)
  r

fn __mmidi_read_cb__cb_body(pl, refcon, src) (i64, i64, i64) i64
  inp = refcon
  now = __p3_now_s()
  np = (raw_load_u32(pl, 0) ## u64) ## i64
  p = pl + 4
  pthread_mutex_lock(inp + 24)
  i = 0
  while i < np
    # MIDIPacket: u64 timeStamp @ 0 (may be unaligned on x64, 4B-aligned on arm64), u16 length @ 8, u8 data[] @ 10
    ts = (__qm_get_le64(p, 0) ## u64)
    pt = ts != 0 ? __p3_host_ticks_to_s(ts) : now
    plen = __qm_get_le16(p, 8)
    k = 0
    while k < plen
      stb = raw_load_u8(p, 10 + k) ## i64
      if stb < 0x80 || stb >= 0xF0
        k += 1
        next
      mlen = (stb >= 0xC0 && stb < 0xE0) ? 2 : 3
      if k + mlen > plen
        break
      qn = raw_load_i32(inp, 8) ## i64
      qcap = raw_load_i32(inp, 12) ## i64
      qp = raw_load_i64(inp, 16)
      if qn == qcap
        nc = qcap > 0 ? qcap * 2 : 256
        nq = realloc(qp, nc * 16)
        if nq == 0
          break
        qp = nq
        raw_store_u64(inp, 16, qp ## u64)
        raw_store_u32(inp, 12, nc ## u32)
      ep = qp + qn * 16
      raw_store_u8(ep, 0, stb ## u8)
      raw_store_u8(ep, 1, raw_load_u8(p, 10 + k + 1))
      raw_store_u8(ep, 2, mlen == 3 ? raw_load_u8(p, 10 + k + 2) : 0)
      raw_store_u8(ep, 3, mlen ## u8)
      raw_store_f64(ep, 8, pt)
      raw_store_u32(inp, 8, (qn + 1) ## u32)
      k += mlen
    on arm64
      p = ((p + 10 + plen + 3) & (-4))
    on !arm64
      p = p + 10 + plen
    i += 1
  pthread_mutex_unlock(inp + 24)
  0

fn w_media_midi_in_open(indexv, namev) (i64, i64) i64
  Tungsten.export!("w_media_midi_in_open")
  lib = __mmidi_load(wvalue_bits("midi_in"))
  client = raw_load_u32(__qm_init(), 12304) ## i64
  idx = __qm_int(indexv, -1, wvalue_bits("index"))
  inp = raw_calloc(1, 96)
  pthread_mutex_init(inp + 24, 0)
  cb = __p3_fp_midi_read()
  if idx < 0
    nm = stack_alloc(256)
    if __qm_str_copy(namev, nm, 256) <= 0
      raw_memcpy(nm, __qm_cstr(wvalue_bits("Tungsten In")), 12)
    cfs = __qm_cfstr_cstr(nm)
    os = ffi_call_i32_5(__qm_sym(lib, wvalue_bits("MIDIDestinationCreate")), client, cfs, cb, inp, inp + 4)
    __qm_cfrelease(cfs)
    if os != 0
      pthread_mutex_destroy(inp + 24)
      raw_free(inp)
      w_raise(wvalue_bits("midi_in: MIDIDestinationCreate failed"))
  else
    ns = ffi_call_0(__qm_sym(lib, wvalue_bits("MIDIGetNumberOfSources")))
    if idx >= ns
      pthread_mutex_destroy(inp + 24)
      raw_free(inp)
      w_raise(wvalue_bits("midi_in: source index out of range"))
    cfs = __qm_cfstr_wv(wvalue_bits("in"))
    os = ffi_call_i32_5(__qm_sym(lib, wvalue_bits("MIDIInputPortCreate")), client, cfs, cb, inp, inp)
    __qm_cfrelease(cfs)
    if os != 0
      pthread_mutex_destroy(inp + 24)
      raw_free(inp)
      w_raise(wvalue_bits("midi_in: MIDIInputPortCreate failed"))
    src = ffi_call_1(__qm_sym(lib, wvalue_bits("MIDIGetSource")), idx)
    ffi_call_i32_3(__qm_sym(lib, wvalue_bits("MIDIPortConnectSource")), (raw_load_u32(inp, 0) ## u64) ## i64, src, 0)
  __wv_int(__media_handle_new(inp, 9))

fn w_media_midi_read(hv) (i64) i64
  Tungsten.export!("w_media_midi_read")
  inp = __media_handle_get(hv, 9, wvalue_bits("midi_read"))
  out = w_array_new_empty()
  pthread_mutex_lock(inp + 24)
  qn = raw_load_i32(inp, 8) ## i64
  qp = raw_load_i64(inp, 16)
  i = 0
  while i < qn
    ep = qp + i * 16
    row = w_array_new_empty()
    row = w_array_push(row, __wv_int(raw_load_u8(ep, 0) ## i64))
    row = w_array_push(row, __wv_int(raw_load_u8(ep, 1) ## i64))
    row = w_array_push(row, __wv_int(raw_load_u8(ep, 2) ## i64))
    row = w_array_push(row, __wv_box_f64(raw_load_f64(ep, 8)))
    out = w_array_push(out, row)
    i += 1
  raw_store_u32(inp, 8, 0)
  pthread_mutex_unlock(inp + 24)
  out

fn w_media_midi_close(hv) (i64) i64
  Tungsten.export!("w_media_midi_close")
  lib = __qm_midi()
  fp_ep = __qm_sym(lib, wvalue_bits("MIDIEndpointDispose"))
  fp_pt = __qm_sym(lib, wvalue_bits("MIDIPortDispose"))
  mo = __media_handle_peek(hv, 8)
  if mo != 0
    __media_handle_drop(hv, 8)
    vsrc = (raw_load_u32(mo, 8) ## u64) ## i64
    port = (raw_load_u32(mo, 0) ## u64) ## i64
    if vsrc != 0 && fp_ep != 0
      ffi_call_i32_1(fp_ep, vsrc)
    if port != 0 && fp_pt != 0
      ffi_call_i32_1(fp_pt, port)
    raw_free(mo)
    return 2
  mi = __media_handle_peek(hv, 9)
  if mi != 0
    __media_handle_drop(hv, 9)
    vdst = (raw_load_u32(mi, 4) ## u64) ## i64
    port = (raw_load_u32(mi, 0) ## u64) ## i64
    if vdst != 0 && fp_ep != 0
      ffi_call_i32_1(fp_ep, vdst)
    if port != 0 && fp_pt != 0
      ffi_call_i32_1(fp_pt, port)
    return 2
  1

fn w_media_midi_now() () i64
  Tungsten.export!("w_media_midi_now")
  __wv_box_f64(__p3_now_s())

# ==============================================================================
# Section 9: Live Sampler (15 exports, handle kind 10)
# ==============================================================================
# LZoneF (1152B):
#   [0] kind(i32), [8] rate(f64), [16] frames(i64), [24] head_n(i64), [32] first(i64),
#   [40] hl(ptr), [48] hr(ptr), [56] hl_alloc(ptr), [64] hr_alloc(ptr),
#   [72] raw(ptr i32*), [80] raw_len(i64), [88] lo(i32), [92] hi(i32), [96] vlo(i32), [100] vhi(i32), [104] root(i32),
#   [112] gain(f64), [120] loop_s(i64), [128] loop_e(i64), [136..1152] path[1016]
# LVoiceF (152B):
#   [0] state(atomic i32), [8] gen(atomic i64), [16] zone(i32), [20] key(i32), [24] tag(i64),
#   [32] pos(f64), [40] ratio(f64), [48] amp(f64), [56] env(f64), [64] er(f64), [72] origin(f64),
#   [80] age(i64), [88] started(i32), [96] rl(ptr), [104] rr(ptr), [112] ring_end(atomic i64),
#   [120] rpos(atomic i64), [128] open_gen(i64), [136] ef(ptr), [144] eof(i32)
# LEvent (72B):
#   [0] type(i32), [4] zone(i32), [8] key(i32), [16] tag(i64), [24] when(f64), [32] origin(f64),
#   [40] ratio(f64), [48] amp(f64), [56] start(f64), [64] rel_or_cents(f64)
# ALive (512B header + heap arrays):
#   [0] engine, [8] node, [16] rate(f64), [24] nz(atomic i64), [32] z_pages(ptr 256*8),
#   [40] voices(ptr 256*152), [48] ev_ring(ptr 4096*72), [56] ev_w(atomic i64), [64] ev_r(atomic i64),
#   [72] sched(ptr 4096*72), [80] nsched(i32), [84] voices_max(i32), [88] volume(f64),
#   [96] rendered(atomic i64), [104] bend_mult(f64), [112] vib_depth(f64), [120] vib_rate(f64), [128] vib_phase(f64),
#   [136] sinc(atomic i64), [144] sinc_ret(ptr 16*8), [152] n_sinc_ret(i32), [156] buf_frames(i32),
#   [160] next_tag(i64), [168] underruns(atomic i64), [176] cb_sum(f64), [184] buf_sum(f64), [192] cb_max(f64),
#   [200] lat_sum(f64), [208] lat_max(f64), [216] lat_last(f64), [224] lat_n(i64),
#   [232] head_bytes(i64), [240] map_bytes(i64), [248] quit(atomic i32), [256] nosink(i32),
#   [264] th0, [272] th1, [280] sink_th, [288..320] rarg0/1(16B each), [320..384] prod_mutex(64B)

fn __mlv_f64_at(a, idx, n_out) (i64, i64, i64) f64
  am = WArrayMetaView.at(__wv_arr_ptr(a))
  sz = am$size ## i64
  raw_store_u64(n_out, 0, sz ## u64)
  if idx >= sz
    return ~0.0
  eb = am$ebits ## i64
  if eb == -64
    return raw_load_f64(am$slots ## i64, ((am$start ## i64) + idx) * 8)
  if eb == -32
    return __qm_f32_load(am$slots ## i64, (am$start ## i64) + idx)
  __qm_num_or(w_array_get(a, __wv_int(idx)), ~0.0, wvalue_bits("sample"))

fn __mlv_zone_at(lvs, idx) (i64, i64) i64
  if idx < 0 || idx >= 65536
    return 0
  pg = __qm_atomic_load_i64(raw_load_i64(lvs, 32) + (idx >> 8) * 8)
  pg != 0 ? (pg + (idx & 255) * 1152) : 0

fn __mlv_frame(lvs, v, z, q, ab_out) (i64, i64, i64, i64, i64) i64
  if q < 0 || q >= raw_load_i64(z, 16)
    raw_store_f64(ab_out, 0, ~0.0)
    raw_store_f64(ab_out, 8, ~0.0)
    return 0
  zk = raw_load_i32(z, 0) ## i64
  if zk == 3 || (zk == 1 && q < raw_load_i64(z, 24))
    raw_store_f64(ab_out, 0, __qm_f32_load(raw_load_i64(z, 40), q))
    raw_store_f64(ab_out, 8, __qm_f32_load(raw_load_i64(z, 48), q))
    return 0
  if zk == 2
    rp = raw_load_i64(z, 72)
    sc = ~1.0 / ~2147483647.0
    raw_store_f64(ab_out, 0, ((raw_load_i32(rp, q * 8) ## i64) ## f64) * sc)
    raw_store_f64(ab_out, 8, ((raw_load_i32(rp, q * 8 + 4) ## i64) ## f64) * sc)
    return 0
  re = __qm_atomic_load_i64(v + 112)
  if q < re && q >= re - 32768
    ri = q & 32767
    raw_store_f64(ab_out, 0, __qm_f32_load(raw_load_i64(v, 96), ri))
    raw_store_f64(ab_out, 8, __qm_f32_load(raw_load_i64(v, 104), ri))
    return 0
  __qm_atomic_add_i64(lvs + 168, 1)
  raw_store_f64(ab_out, 0, ~0.0)
  raw_store_f64(ab_out, 8, ~0.0)
  0

fn __mlv_voice_free(lvs) (i64) i64
  vs = raw_load_i64(lvs, 40)
  i = 0
  while i < 256
    if __p3_atomic_load_i32(vs + i * 152) == 0
      return i
    i += 1
  best = -1
  age = -1
  i = 0
  while i < 256
    vp = vs + i * 152
    if __p3_atomic_load_i32(vp) == 2 && raw_load_i64(vp, 80) > age
      best = i
      age = raw_load_i64(vp, 80)
    i += 1
  if best >= 0
    return best
  i = 0
  while i < 256
    vp = vs + i * 152
    if raw_load_i64(vp, 80) > age
      best = i
      age = raw_load_i64(vp, 80)
    i += 1
  best >= 0 ? best : 0

fn __mlv_apply(lvs, ev) (i64, i64) i64
  tp = raw_load_i32(ev, 0) ## i64
  vs = raw_load_i64(lvs, 40)
  rate = raw_load_f64(lvs, 16)
  if tp == 1
    zi = raw_load_i32(ev, 4) ## i64
    if zi < 0 || zi >= __qm_atomic_load_i64(lvs + 24)
      return 0
    z = __mlv_zone_at(lvs, zi)
    if z == 0
      return 0
    vi = __mlv_voice_free(lvs)
    v = vs + vi * 152
    raw_store_u32(v, 16, zi ## u32)
    raw_store_u32(v, 20, raw_load_u32(ev, 8))
    raw_store_u64(v, 24, raw_load_u64(ev, 16))
    st_f = raw_load_f64(ev, 56)
    raw_store_f64(v, 32, st_f)
    raw_store_f64(v, 40, raw_load_f64(ev, 40))
    raw_store_f64(v, 48, raw_load_f64(ev, 48))
    raw_store_f64(v, 56, ~1.0)
    rv = raw_load_f64(ev, 64)
    raw_store_f64(v, 64, (-~1.0 / ((rv > ~0.001 ? rv : ~0.001) * rate)).exp)
    raw_store_f64(v, 72, raw_load_f64(ev, 32))
    raw_store_u64(v, 80, 0)
    raw_store_u32(v, 88, 0)
    if raw_load_i32(z, 0) == 1
      __qm_atomic_store_i64(v + 112, raw_load_i64(z, 24))
    __qm_atomic_store_i64(v + 120, st_f ## i64)
    __qm_atomic_add_i64(v + 8, 1)
    __p3_atomic_store_i32(v, 1)
  elsif tp == 2
    tag = raw_load_i64(ev, 16)
    rv = raw_load_f64(ev, 64)
    i = 0
    while i < 256
      v = vs + i * 152
      if __p3_atomic_load_i32(v) == 1 && (tag == 0 || raw_load_i64(v, 24) == tag)
        if rv > ~0.0
          raw_store_f64(v, 64, (-~1.0 / (rv * rate)).exp)
        __p3_atomic_store_i32(v, 2)
      i += 1
  elsif tp == 3
    raw_store_f64(lvs, 104, (~2.0 ** (raw_load_f64(ev, 64) / ~1200.0)))
  elsif tp == 4
    i = 0
    while i < 256
      v = vs + i * 152
      if __p3_atomic_load_i32(v) != 0
        __p3_atomic_store_i32(v, 2)
      i += 1
  0

fn __mlv_render_span(lvs, ol, orr, i0, i1, hs) (i64, i64, i64, i64, i64, f64) i64
  rate = raw_load_f64(lvs, 16)
  fin_n = ~29.0 * rate / ~48000.0
  fe_n = ~0.02 * rate
  pitch_mod = raw_load_f64(lvs, 104)
  vd = raw_load_f64(lvs, 112)
  if vd > ~0.0
    pitch_mod *= (~2.0 ** (vd * raw_load_f64(lvs, 128).sin / ~1200.0))
  sinc_tab = __qm_atomic_load_i64(lvs + 136)
  vs = raw_load_i64(lvs, 40)
  vol = raw_load_f64(lvs, 88)
  ab = stack_alloc(32)
  vi = 0
  while vi < 256
    v = vs + vi * 152
    vst = __p3_atomic_load_i32(v)
    if vst != 0
      z = __mlv_zone_at(lvs, raw_load_i32(v, 16) ## i64)
      if z != 0
        zframes = raw_load_i64(z, 16)
        step = raw_load_f64(v, 40) * (raw_load_f64(z, 8) / rate) * pitch_mod
        fe_span = fe_n * step
        inv_fe = fe_span > ~0.0 ? (~1.0 / fe_span) : ~0.0
        pos = raw_load_f64(v, 32)
        env = raw_load_f64(v, 56)
        er = raw_load_f64(v, 64)
        amp = raw_load_f64(v, 48)
        age = raw_load_i64(v, 80)
        i = i0
        while i < i1
          p = pos.floor ## i64
          k = p ## i64
          if k + 32 >= zframes
            __p3_atomic_store_i32(v, 0)
            break
          if raw_load_i32(v, 88) == 0
            raw_store_u32(v, 88, 1)
            orig = raw_load_f64(v, 72)
            lat = hs + ((i ## f64) / rate) - orig
            if orig > ~0.0 && lat > -~1.0 && lat < ~10.0
              raw_store_f64(lvs, 216, lat)
              raw_store_f64(lvs, 200, raw_load_f64(lvs, 200) + lat)
              raw_store_u64(lvs, 224, (raw_load_i64(lvs, 224) + 1) ## u64)
              if lat > raw_load_f64(lvs, 208)
                raw_store_f64(lvs, 208, lat)
          yl = ~0.0
          yr = ~0.0
          if sinc_tab != 0
            pf = (pos - p) * ~512.0
            pfl = pf.floor ## i64
            b0 = (pfl ## i64) * 64
            uf = pf - pfl
            q0 = k - 31
            s0 = sinc_tab + b0 * 4
            s1 = s0 + 256
            j = 0
            while j < 64
              __mlv_frame(lvs, v, z, q0 + j, ab)
              c0 = __qm_f32_load(s0, j)
              cc = c0 + uf * (__qm_f32_load(s1, j) - c0)
              yl += raw_load_f64(ab, 0) * cc
              yr += raw_load_f64(ab, 8) * cc
              j += 1
          else
            __mlv_frame(lvs, v, z, k, ab)
            __mlv_frame(lvs, v, z, k + 1, ab + 16)
            fr = pos - p
            yl = raw_load_f64(ab, 0) + (raw_load_f64(ab, 16) - raw_load_f64(ab, 0)) * fr
            yr = raw_load_f64(ab, 8) + (raw_load_f64(ab, 24) - raw_load_f64(ab, 8)) * fr
          if vst == 2
            env *= er
            if env < ~0.0001
              __p3_atomic_store_i32(v, 0)
              break
          fi = (age ## f64) < fin_n ? ((age ## f64) / fin_n) : ~1.0
          fe = ~1.0
          left = ((zframes - 33) ## f64) - pos
          if left < fe_span
            fe = left * inv_fe
            if fe < ~0.0
              fe = ~0.0
          wt = amp * env * fi * fe * vol
          if ol != 0
            __qm_f32_store(ol, i, __qm_f32_load(ol, i) + yl * wt)
            if orr != 0 && orr != ol
              __qm_f32_store(orr, i, __qm_f32_load(orr, i) + yr * wt)
          pos += step
          age += 1
          i += 1
        raw_store_f64(v, 32, pos)
        raw_store_f64(v, 56, env)
        raw_store_u64(v, 80, age ## u64)
        __qm_atomic_store_i64(v + 120, pos ## i64)
    vi += 1
  0

fn __mlv_render_core(lvs, ol, orr, n, hs) (i64, i64, i64, i64, f64) i64
  cb0 = __p3_now_s()
  if ol != 0
    raw_memset(ol, 0, n * 4)
  if orr != 0 && orr != ol
    raw_memset(orr, 0, n * 4)
  raw_store_u32(lvs, 156, n ## u32)
  rate = raw_load_f64(lvs, 16)
  he = hs + (n ## f64) / rate
  ev_ring = raw_load_i64(lvs, 48)
  sched = raw_load_i64(lvs, 72)
  nsched = raw_load_i32(lvs, 80) ## i64
  r = __qm_atomic_load_i64(lvs + 64)
  w = __qm_atomic_load_i64(lvs + 56)
  while r != w
    evp = ev_ring + (r & 4095) * 72
    r += 1
    tp = raw_load_i32(evp, 0) ## i64
    if tp == 5
      nsched = 0
      if nsched < 4096
        dst = sched
        raw_memcpy(dst, evp, 72)
        raw_store_u32(dst, 0, 2)
        raw_store_u64(dst, 16, 0)
        nsched = 1
    elsif nsched < 4096
      raw_memcpy(sched + nsched * 72, evp, 72)
      nsched += 1
  __qm_atomic_store_i64(lvs + 64, r)
  due = stack_alloc(4608)
  nd = 0
  sw = 0
  i = 0
  while i < nsched
    sp = sched + i * 72
    if raw_load_f64(sp, 24) < he && nd < 64
      raw_memcpy(due + nd * 72, sp, 72)
      nd += 1
    else
      if sw != i
        raw_memcpy(sched + sw * 72, sp, 72)
      sw += 1
    i += 1
  raw_store_u32(lvs, 80, sw ## u32)
  tmp_ev = stack_alloc(72)
  i = 1
  while i < nd
    raw_memcpy(tmp_ev, due + i * 72, 72)
    tw = raw_load_f64(tmp_ev, 24)
    j = i
    while j > 0 && raw_load_f64(due + (j - 1) * 72, 24) > tw
      raw_memcpy(due + j * 72, due + (j - 1) * 72, 72)
      j -= 1
    raw_memcpy(due + j * 72, tmp_ev, 72)
    i += 1
  at = 0
  k = 0
  while k < nd
    dp = due + k * 72
    off = ((raw_load_f64(dp, 24) - hs) * rate) ## i64
    if off < at
      off = at
    if off > n
      off = n
    if off > at
      __mlv_render_span(lvs, ol, orr, at, off, hs)
      at = off
    __mlv_apply(lvs, dp)
    k += 1
  if at < n
    __mlv_render_span(lvs, ol, orr, at, n, hs)
  if raw_load_f64(lvs, 112) > ~0.0
    vp = raw_load_f64(lvs, 128) + ~6.28318530717958647692 * raw_load_f64(lvs, 120) * (n ## f64) / rate
    if vp > ~6.28318530717958647692
      vp -= ~6.28318530717958647692
    raw_store_f64(lvs, 128, vp)
  __qm_atomic_add_i64(lvs + 96, n)
  vs = raw_load_i64(lvs, 40)
  nv = 0
  i = 0
  while i < 256
    if __p3_atomic_load_i32(vs + i * 152) != 0
      nv += 1
    i += 1
  if nv > (raw_load_i32(lvs, 84) ## i64)
    raw_store_u32(lvs, 84, nv ## u32)
  dt = __p3_now_s() - cb0
  bd = (n ## f64) / rate
  raw_store_f64(lvs, 176, raw_load_f64(lvs, 176) + dt)
  raw_store_f64(lvs, 184, raw_load_f64(lvs, 184) + bd)
  if bd > ~0.0 && (dt / bd) > raw_load_f64(lvs, 192)
    raw_store_f64(lvs, 192, dt / bd)
  0

fn __mlv_render_block(blk, silence_p, ts_p, n_u32, abl_p) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_p3_mlv_render_block")
  gcw = w_gc_foreign_enter(0)
  r = __mlv_render_block__cb_body(blk, silence_p, ts_p, n_u32, abl_p)
  w_gc_foreign_leave(gcw)
  r

fn __mlv_render_block__cb_body(blk, silence_p, ts_p, n_u32, abl_p) (i64, i64, i64, i64, i64) i64
  lvs = raw_load_i64(blk, 32)
  n = (n_u32 ## u64) & 0xFFFF_FFFF
  nb = (raw_load_u32(abl_p, 0) ## u64) ## i64
  ol = nb >= 1 ? raw_load_i64(abl_p, 16) : 0
  orr = nb >= 2 ? raw_load_i64(abl_p, 32) : ol
  hs = (ts_p != 0 && (raw_load_u32(ts_p, 56) & 2) != 0) ? __p3_host_ticks_to_s(raw_load_u64(ts_p, 8)) : __p3_now_s()
  __mlv_render_core(lvs, ol, orr, n ## i64, hs)
  0

fn __mlv_null_sink(arg) (i64) i64
  Tungsten.export!("__w_p3_mlv_null_sink")
  gcw = w_gc_foreign_enter(0)
  r = __mlv_null_sink__cb_body(arg)
  w_gc_foreign_leave(gcw)
  r

fn __mlv_null_sink__cb_body(arg) (i64) i64
  lvs = arg
  rate = raw_load_f64(lvs, 16)
  t = __p3_now_s()
  while __p3_atomic_load_i32(lvs + 248) == 0
    __mlv_render_core(lvs, 0, 0, 256, t)
    t += ~256.0 / rate
    d = t - __p3_now_s()
    if d > ~0.0
      __qm_usleep((d * ~1.0e6) ## i64)
    elsif d < -~0.5
      t = __p3_now_s()
  0

fn __mlv_reader_thread(arg) (i64) i64
  Tungsten.export!("__w_p3_mlv_reader_thread")
  gcw = w_gc_foreign_enter(0)
  r = __mlv_reader_thread__cb_body(arg)
  w_gc_foreign_leave(gcw)
  r

fn __mlv_reader_thread__cb_body(arg) (i64) i64
  lvs = raw_load_i64(arg, 0)
  tid = raw_load_i64(arg, 8)
  tmp = malloc(4096 * 8)
  vs = raw_load_i64(lvs, 40)
  cf = __qm_cf()
  at = __qm_at()
  fp_url = __qm_sym(cf, wvalue_bits("CFURLCreateFromFileSystemRepresentation"))
  fp_open = __qm_sym(at, wvalue_bits("ExtAudioFileOpenURL"))
  fp_set = __qm_sym(at, wvalue_bits("ExtAudioFileSetProperty"))
  fp_seek = __qm_sym(at, wvalue_bits("ExtAudioFileSeek"))
  fp_read = __qm_sym(at, wvalue_bits("ExtAudioFileRead"))
  fp_disp = __qm_sym(at, wvalue_bits("ExtAudioFileDispose"))
  cfmt = stack_alloc(40)
  abl = stack_alloc(24)
  nf_box = stack_alloc(4)
  ef_box = stack_alloc(8)
  while __p3_atomic_load_i32(lvs + 248) == 0
    cur_nz = __qm_atomic_load_i64(lvs + 24)
    best_vi = -1
    best_slack = 0x7FFF_FFFF_FFFF_FFFF
    best_g = 0
    vi = tid
    while vi < 256
      v = vs + vi * 152
      vst = __p3_atomic_load_i32(v)
      g = __qm_atomic_load_i64(v + 8)
      ef = raw_load_i64(v, 136)
      if ef != 0 && (vst == 0 || raw_load_i64(v, 128) != g)
        ffi_call_i32_1(fp_disp, ef)
        raw_store_u64(v, 136, 0)
        ef = 0
      if vst != 0
        zi = raw_load_i32(v, 16) ## i64
        z = (zi >= 0 && zi < cur_nz) ? __mlv_zone_at(lvs, zi) : 0
        if z != 0 && raw_load_i32(z, 0) == 1 && raw_load_i64(z, 24) < raw_load_i64(z, 16)
          if ef == 0
            zpath = z + 136
            u = ffi_call_4(fp_url, 0, zpath, strlen(zpath), 0)
            raw_store_u64(ef_box, 0, 0)
            os = ffi_call_i32_2(fp_open, u, ef_box)
            __qm_cfrelease(u)
            ef = raw_load_i64(ef_box, 0)
            if os == 0 && ef != 0
              raw_memset(cfmt, 0, 40)
              raw_store_f64(cfmt, 0, raw_load_f64(z, 8))
              raw_store_u32(cfmt, 8, 0x6C70636D)
              raw_store_u32(cfmt, 12, 9)
              raw_store_u32(cfmt, 16, 8)
              raw_store_u32(cfmt, 20, 1)
              raw_store_u32(cfmt, 24, 8)
              raw_store_u32(cfmt, 28, 2)
              raw_store_u32(cfmt, 32, 32)
              ffi_call_i32_4(fp_set, ef, 0x63666D74, 40, cfmt)
              ffi_call_i32_2(fp_seek, ef, raw_load_i64(z, 24))
              raw_store_u64(v, 136, ef ## u64)
              raw_store_u64(v, 128, g ## u64)
              raw_store_u32(v, 144, 0)
          if raw_load_i64(v, 136) != 0 && raw_load_i32(v, 144) == 0
            e = __qm_atomic_load_i64(v + 112)
            if e >= raw_load_i64(z, 16)
              raw_store_u32(v, 144, 1)
            else
              rp = __qm_atomic_load_i64(v + 120)
              hn = raw_load_i64(z, 24)
              fl_q = rp - 64 > hn ? rp - 64 : hn
              if e + 4096 - 32768 <= fl_q
                pl_q = rp > hn ? rp : hn
                slack = e - pl_q
                if slack < best_slack
                  best_slack = slack
                  best_vi = vi
                  best_g = g
      vi += 2
    if best_vi >= 0
      v = vs + best_vi * 152
      ef = raw_load_i64(v, 136)
      if __qm_atomic_load_i64(v + 8) == best_g && ef != 0 && raw_load_i32(v, 144) == 0
        e = __qm_atomic_load_i64(v + 112)
        raw_store_u32(nf_box, 0, 4096)
        raw_store_u32(abl, 0, 1)
        raw_store_u32(abl, 8, 2)
        raw_store_u32(abl, 12, 32768)
        raw_store_u64(abl, 16, tmp ## u64)
        os = ffi_call_i32_3(fp_read, ef, nf_box, abl)
        nr = (raw_load_u32(nf_box, 0) ## u64) ## i64
        if os != 0 || nr == 0
          raw_store_u32(v, 144, 1)
        else
          rl = raw_load_i64(v, 96)
          rr = raw_load_i64(v, 104)
          i = 0
          while i < nr
            q = (e + i) & 32767
            __qm_f32_store(rl, q, __qm_f32_load(tmp, 2 * i))
            __qm_f32_store(rr, q, __qm_f32_load(tmp, 2 * i + 1))
            i += 1
          q0 = e & 32767
          if q0 < 64 || q0 + nr > 32768
            raw_memcpy(rl + 32768 * 4, rl, 64 * 4)
            raw_memcpy(rr + 32768 * 4, rr, 64 * 4)
          __qm_atomic_store_i64(v + 112, e + nr)
    else
      __qm_usleep(1000)
  free(tmp)
  0

fn w_media_live_new(ratev) (i64) i64
  Tungsten.export!("w_media_live_new")
  __media_req_macos(wvalue_bits("w_media_live_new"))
  __qm_avf()
  __qm_at()
  pool = __qm_pool_push()
  lvs = raw_calloc(1, 512)
  pthread_mutex_init(lvs + 320, 0)
  raw_store_u64(lvs, 32, raw_calloc(256, 8) ## u64)
  vs = raw_calloc(256, 152)
  raw_store_u64(lvs, 40, vs ## u64)
  raw_store_u64(lvs, 48, raw_calloc(4096, 72) ## u64)
  raw_store_u64(lvs, 72, raw_calloc(4096, 72) ## u64)
  raw_store_u64(lvs, 144, raw_calloc(16, 8) ## u64)
  raw_store_f64(lvs, 88, ~1.0)
  raw_store_f64(lvs, 104, ~1.0)
  raw_store_f64(lvs, 120, ~5.5)
  raw_store_u64(lvs, 160, 1)
  i = 0
  while i < 256
    vp = vs + i * 152
    raw_store_u64(vp, 96, raw_calloc(32768 + 64, 4) ## u64)
    raw_store_u64(vp, 104, raw_calloc(32768 + 64, 4) ## u64)
    raw_store_u32(vp, 16, (-1) ## u32)
    raw_store_u64(vp, 128, (-1) ## u64)
    i += 1
  nul = getenv(__qm_cstr(wvalue_bits("TUNGSTEN_AUDIO_NULL")))
  force_null = (nul != 0 && raw_load_u8(nul, 0) == 49) ? 1 : 0
  rate = __qm_num_or(ratev, ~48000.0, wvalue_bits("rate"))
  if rate <= ~0.0
    rate = ~48000.0
  ok = 0
  if force_null == 0
    eng = __qm_msg0(__qm_msg0(__qm_cls(wvalue_bits("AVAudioEngine")), wvalue_bits("alloc")), wvalue_bits("init"))
    if eng != 0
      out_node = __qm_msg0(eng, wvalue_bits("outputNode"))
      out_fmt = __qm_msg1(out_node, wvalue_bits("outputFormatForBus:"), 0)
      hw_sr = out_fmt != 0 ? __qm_msg_f64_0(out_fmt, wvalue_bits("sampleRate")) : ~0.0
      if hw_sr > ~0.0
        rate = hw_sr
      raw_store_f64(lvs, 16, rate)
      fmt_cls = __qm_cls(wvalue_bits("AVAudioFormat"))
      fmt = fmt_cls != 0 ? __qm_msg0(__qm_cls(wvalue_bits("AVAudioFormat")), wvalue_bits("alloc")) : 0
      # -[AVAudioFormat initStandardFormatWithSampleRate:channels:] -> (double, AVAudioChannelCount)
      if fmt != 0
        ms = raw_load_u64(__qm_init(), 120) ## i64
        sel = __qm_sel(wvalue_bits("initStandardFormatWithSampleRate:channels:"))
        fmt = __p3_ll_2i_1d_1i(ms, fmt, sel, raw_f64_to_bits(rate) ## i64, 2)
      blk = stack_alloc(48)
      st = __qm_init()
      raw_store_u64(blk, 0, raw_load_u64(st, 160))
      raw_store_u64(blk, 8, 0)
      raw_store_u64(blk, 16, __p3_fp_lv_render() ## u64)
      raw_store_u64(blk, 24, raw_load_u64(st, 168))
      raw_store_u64(blk, 32, lvs ## u64)
      raw_store_u64(blk, 40, 0)
      node = fmt != 0 ? __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAudioSourceNode")), wvalue_bits("alloc")), wvalue_bits("initWithFormat:renderBlock:"), fmt, blk) : 0
      if fmt != 0
        __qm_msg0(fmt, wvalue_bits("release"))
      if node != 0
        __qm_msg1(eng, wvalue_bits("attachNode:"), node)
        mixer = __qm_msg0(eng, wvalue_bits("mainMixerNode"))
        fmt2 = __p3_ll_2i_1d_1i(raw_load_u64(__qm_init(), 120) ## i64, __qm_msg0(__qm_cls(wvalue_bits("AVAudioFormat")), wvalue_bits("alloc")), __qm_sel(wvalue_bits("initStandardFormatWithSampleRate:channels:")), raw_f64_to_bits(rate) ## i64, 2)
        __qm_msg3(eng, wvalue_bits("connect:to:format:"), node, mixer, fmt2)
        if fmt2 != 0
          __qm_msg0(fmt2, wvalue_bits("release"))
        au = __qm_msg0(out_node, wvalue_bits("audioUnit"))
        fp_auset = __qm_sym(__qm_at(), wvalue_bits("AudioUnitSetProperty"))
        if au != 0 && fp_auset != 0
          bf = stack_alloc(4)
          raw_store_u32(bf, 0, 256)
          ffi_call_i32_6(fp_auset, au, 0x6673697A, 0, 0, bf, 4) # 'fsiz' kAudioDevicePropertyBufferFrameSize
        err_box = stack_alloc(8)
        raw_store_u64(err_box, 0, 0)
        ok = (__qm_msg1(eng, wvalue_bits("startAndReturnError:"), err_box) & 0xFF) != 0 ? 1 : 0
        if ok != 0
          raw_store_u64(lvs, 0, eng ## u64)
          raw_store_u64(lvs, 8, node ## u64)
        else
          __qm_msg1(eng, wvalue_bits("detachNode:"), node)
          __qm_msg0(node, wvalue_bits("release"))
          __qm_msg0(eng, wvalue_bits("release"))
      else
        __qm_msg0(eng, wvalue_bits("release"))
  if ok == 0
    raw_store_f64(lvs, 16, rate)
    raw_store_u32(lvs, 256, 1)
    __qm_pthread_create(lvs + 280, __p3_fp_lv_null(), lvs)
  t = 0
  while t < 2
    ra = lvs + 288 + t * 16
    raw_store_u64(ra, 0, lvs ## u64)
    raw_store_u64(ra, 8, t ## u64)
    __qm_pthread_create(lvs + 264 + t * 8, __p3_fp_lv_reader(), ra)
    t += 1
  __qm_pool_pop(pool)
  __wv_int(__media_handle_new(lvs, 10))

fn __mlv_add_zones(lvs, zs, count) (i64, i64, i64) i64
  pthread_mutex_lock(lvs + 320)
  base_idx = __qm_atomic_load_i64(lvs + 24)
  if base_idx + count > 65536
    pthread_mutex_unlock(lvs + 320)
    w_raise(wvalue_bits("live_zone: zone limit (65536) exceeded"))
  pages = raw_load_i64(lvs, 32)
  i = 0
  while i < count
    idx = base_idx + i
    p = idx >> 8
    pg = __qm_atomic_load_i64(pages + p * 8)
    if pg == 0
      pg = raw_calloc(256, 1152)
      __qm_atomic_store_i64(pages + p * 8, pg)
    raw_memcpy(pg + (idx & 255) * 1152, zs + i * 1152, 1152)
    i += 1
  __qm_atomic_store_i64(lvs + 24, base_idx + count)
  pthread_mutex_unlock(lvs + 320)
  base_idx

fn __mlv_first_sound(hl, hr, n) (i64, i64, i64) i64
  i = 0
  while i < n
    if __qm_f32_load(hl, i).abs > ~0.0016 || __qm_f32_load(hr, i).abs > ~0.0016
      return i - 48 < 0 ? 0 : i - 48
    i += 1
  0

fn w_media_live_zone(hv, kv, lv, rv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_media_live_zone")
  lvs = __media_handle_get(hv, 10, wvalue_bits("live_zone"))
  if !__wv_is_array?(kv) || !__wv_is_array?(lv) || !__wv_is_array?(rv)
    w_raise(wvalue_bits("live_zone: the keys and the two channels are arrays"))
  if (WArrayMetaView.at(__wv_arr_ptr(kv))$size ## i64) < 10
    w_raise(wvalue_bits("live_zone: \[lo, hi, vlo, vhi, root, frames, rate, loop start, loop end, gain]"))
  nl_b = stack_alloc(8)
  nr_b = stack_alloc(8)
  __mlv_f64_at(lv, 0, nl_b)
  __mlv_f64_at(rv, 0, nr_b)
  frames = __qm_int(__qm_arr_at(kv, 5), 0, wvalue_bits("frames"))
  if frames > raw_load_i64(nl_b, 0)
    frames = raw_load_i64(nl_b, 0)
  if frames > raw_load_i64(nr_b, 0)
    frames = raw_load_i64(nr_b, 0)
  if frames < 2
    w_raise(wvalue_bits("live_zone: no sample data"))
  z = stack_alloc(1152)
  raw_memset(z, 0, 1152)
  raw_store_u32(z, 0, 3)
  raw_store_u32(z, 88, __qm_int(__qm_arr_at(kv, 0), 0, wvalue_bits("lo")) ## u32)
  raw_store_u32(z, 92, __qm_int(__qm_arr_at(kv, 1), 127, wvalue_bits("hi")) ## u32)
  raw_store_u32(z, 96, __qm_int(__qm_arr_at(kv, 2), 0, wvalue_bits("vlo")) ## u32)
  raw_store_u32(z, 100, __qm_int(__qm_arr_at(kv, 3), 127, wvalue_bits("vhi")) ## u32)
  raw_store_u32(z, 104, __qm_int(__qm_arr_at(kv, 4), 60, wvalue_bits("root")) ## u32)
  raw_store_u64(z, 16, frames ## u64)
  raw_store_u64(z, 24, frames ## u64)
  zr = __qm_num_or(__qm_arr_at(kv, 6), ~48000.0, wvalue_bits("rate"))
  raw_store_f64(z, 8, zr > ~0.0 ? zr : ~48000.0)
  raw_store_u64(z, 120, __qm_int(__qm_arr_at(kv, 7), 0, wvalue_bits("loop_s")) ## u64)
  raw_store_u64(z, 128, __qm_int(__qm_arr_at(kv, 8), 0, wvalue_bits("loop_e")) ## u64)
  raw_store_f64(z, 112, __qm_num_or(__qm_arr_at(kv, 9), ~1.0, wvalue_bits("gain")))
  hla = raw_calloc(32 + frames + 64, 4)
  hra = raw_calloc(32 + frames + 64, 4)
  hl = hla + 128
  hr = hra + 128
  raw_store_u64(z, 56, hla ## u64)
  raw_store_u64(z, 64, hra ## u64)
  raw_store_u64(z, 40, hl ## u64)
  raw_store_u64(z, 48, hr ## u64)
  i = 0
  while i < frames
    __qm_f32_store(hl, i, __mlv_f64_at(lv, i, nl_b))
    __qm_f32_store(hr, i, __mlv_f64_at(rv, i, nr_b))
    i += 1
  raw_store_u64(lvs, 232, (raw_load_i64(lvs, 232) + frames * 8) ## u64)
  __wv_int(__mlv_add_zones(lvs, z, 1))

fn __mlv_load_zone_one(path_cstr, hn, z, hb_o, mb_o) (i64, i64, i64, i64, i64) i64
  raw_memset(z, 0, 1152)
  raw_store_u64(hb_o, 0, 0)
  raw_store_u64(mb_o, 0, 0)
  pl = strlen(path_cstr)
  if pl > 6 && strcmp(path_cstr + pl - 6, __qm_cstr(wvalue_bits(".twpcm"))) == 0
    fd = __qm_open(path_cstr, 0, 0)
    if fd < 0
      return -1
    sz = __qm_file_size_fd(fd)
    m = sz >= 24 ? mmap(0, sz, 1, 2, fd, 0) : -1
    close(fd)
    if m == -1 || m == 0 || sz < 24 || memcmp(m, __qm_cstr(wvalue_bits("TWPCM\x00\x00\x02")), 8) != 0
      if m != -1 && m != 0
        munmap(m, sz)
      return -1
    raw_store_u32(z, 0, 2)
    ir = __qm_get_le64(m, 8)
    fr = __qm_get_le64(m, 16)
    max_fr = (sz - 24) / 8
    if fr > max_fr
      fr = max_fr
    if fr < 0
      fr = 0
    raw_store_f64(z, 8, ir ## f64)
    raw_store_u64(z, 16, fr ## u64)
    raw_store_u64(z, 24, fr ## u64)
    rp = m + 24
    raw_store_u64(z, 72, rp ## u64)
    raw_store_u64(z, 80, sz ## u64)
    lim = fr < 96000 ? fr : 96000
    i = 0
    while i < lim
      l0 = raw_load_i32(rp, i * 8) ## i64
      r0 = raw_load_i32(rp, i * 8 + 4) ## i64
      if l0 < 0
        l0 = -l0
      if r0 < 0
        r0 = -r0
      if l0 > 3436202 || r0 > 3436202
        raw_store_u64(z, 32, (i - 48 < 0 ? 0 : i - 48) ## u64)
        break
      i += 1
    raw_store_u64(mb_o, 0, sz ## u64)
    return 0
  cf = __qm_cf()
  at = __qm_at()
  u = ffi_call_4(__qm_sym(cf, wvalue_bits("CFURLCreateFromFileSystemRepresentation")), 0, path_cstr, pl, 0)
  ef_box = stack_alloc(8)
  raw_store_u64(ef_box, 0, 0)
  os = u != 0 ? ffi_call_i32_2(__qm_sym(at, wvalue_bits("ExtAudioFileOpenURL")), u, ef_box) : -1
  __qm_cfrelease(u)
  ef = raw_load_i64(ef_box, 0)
  if os != 0 || ef == 0
    return -1
  ffmt = stack_alloc(40)
  raw_memset(ffmt, 0, 40)
  sz_box = stack_alloc(4)
  raw_store_u32(sz_box, 0, 40)
  ffi_call_i32_4(__qm_sym(at, wvalue_bits("ExtAudioFileGetProperty")), ef, 0x66666D74, sz_box, ffmt)
  fr_box = stack_alloc(8)
  raw_store_u64(fr_box, 0, 0)
  raw_store_u32(sz_box, 0, 8)
  ffi_call_i32_4(__qm_sym(at, wvalue_bits("ExtAudioFileGetProperty")), ef, 0x2366726D, sz_box, fr_box)
  fr = raw_load_i64(fr_box, 0)
  sr = raw_load_f64(ffmt, 0)
  cfmt = stack_alloc(40)
  raw_memset(cfmt, 0, 40)
  raw_store_f64(cfmt, 0, sr)
  raw_store_u32(cfmt, 8, 0x6C70636D)
  raw_store_u32(cfmt, 12, 9)
  raw_store_u32(cfmt, 16, 8)
  raw_store_u32(cfmt, 20, 1)
  raw_store_u32(cfmt, 24, 8)
  raw_store_u32(cfmt, 28, 2)
  raw_store_u32(cfmt, 32, 32)
  ffi_call_i32_4(__qm_sym(at, wvalue_bits("ExtAudioFileSetProperty")), ef, 0x63666D74, 40, cfmt)
  rtake = hn + 64 > fr ? fr : hn + 64
  if rtake < 0
    rtake = 0
  buf = malloc((rtake > 0 ? rtake : 1) * 8)
  nf_box = stack_alloc(4)
  raw_store_u32(nf_box, 0, rtake ## u32)
  abl = stack_alloc(24)
  raw_store_u32(abl, 0, 1)
  raw_store_u32(abl, 8, 2)
  raw_store_u32(abl, 12, (rtake * 8) ## u32)
  raw_store_u64(abl, 16, buf ## u64)
  if rtake > 0
    ffi_call_i32_3(__qm_sym(at, wvalue_bits("ExtAudioFileRead")), ef, nf_box, abl)
  ffi_call_i32_1(__qm_sym(at, wvalue_bits("ExtAudioFileDispose")), ef)
  nr = (raw_load_u32(nf_box, 0) ## u64) ## i64
  raw_store_u32(z, 0, 1)
  cp_len = pl < 1015 ? pl : 1015
  raw_memcpy(z + 136, path_cstr, cp_len)
  raw_store_u8(z, 136 + cp_len, 0)
  raw_store_f64(z, 8, sr)
  raw_store_u64(z, 16, fr ## u64)
  head_n = nr > hn ? hn : nr
  raw_store_u64(z, 24, head_n ## u64)
  alloc_n = nr > hn ? nr : (hn > 0 ? hn : 1)
  hla = raw_calloc(32 + alloc_n + 64, 4)
  hra = raw_calloc(32 + alloc_n + 64, 4)
  hl = hla + 128
  hr = hra + 128
  raw_store_u64(z, 56, hla ## u64)
  raw_store_u64(z, 64, hra ## u64)
  raw_store_u64(z, 40, hl ## u64)
  raw_store_u64(z, 48, hr ## u64)
  i = 0
  while i < nr
    __qm_f32_store(hl, i, __qm_f32_load(buf, 2 * i))
    __qm_f32_store(hr, i, __qm_f32_load(buf, 2 * i + 1))
    i += 1
  free(buf)
  raw_store_u64(z, 32, __mlv_first_sound(hl, hr, head_n) ## u64)
  raw_store_u64(hb_o, 0, (head_n * 8) ## u64)
  0

fn w_media_live_zone_file(hv, pathv, headv) (i64, i64, i64) i64
  Tungsten.export!("w_media_live_zone_file")
  lvs = __media_handle_get(hv, 10, wvalue_bits("live_zone_file"))
  path = stack_alloc(1024)
  if __qm_str_copy(pathv, path, 1024) <= 0
    w_raise(wvalue_bits("live_zone_file: path must be a string"))
  hn = __qm_int(headv, 16384, wvalue_bits("head frames"))
  if hn < 1024
    hn = 1024
  elsif hn > 262144
    hn = 262144
  z = stack_alloc(1152)
  hb = stack_alloc(8)
  mb = stack_alloc(8)
  if __mlv_load_zone_one(path, hn, z, hb, mb) != 0
    __media_raise2(wvalue_bits("live_zone_file: cannot open "), path)
  raw_store_u64(lvs, 232, (raw_load_i64(lvs, 232) + raw_load_i64(hb, 0)) ## u64)
  raw_store_u64(lvs, 240, (raw_load_i64(lvs, 240) + raw_load_i64(mb, 0)) ## u64)
  idx = __mlv_add_zones(lvs, z, 1)
  out = w_array_new_empty()
  out = w_array_push(out, __wv_int(idx))
  out = w_array_push(out, __wv_box_f64(raw_load_f64(z, 8)))
  out = w_array_push(out, __wv_int(raw_load_i64(z, 16)))
  w_array_push(out, __wv_int(raw_load_i64(z, 32)))

fn __mlv_batch_worker(ctx, idx) (i64, i64) i64
  Tungsten.export!("__w_p3_mlv_batch_worker")
  gcw = w_gc_foreign_enter(0)
  r = __mlv_batch_worker__cb_body(ctx, idx)
  w_gc_foreign_leave(gcw)
  r

fn __mlv_batch_worker__cb_body(ctx, idx) (i64, i64) i64
  paths = raw_load_i64(ctx, 0)
  hn = raw_load_i64(ctx, 8)
  zs = raw_load_i64(ctx, 16)
  hbs = raw_load_i64(ctx, 24)
  mbs = raw_load_i64(ctx, 32)
  errs = raw_load_i64(ctx, 40)
  if __mlv_load_zone_one(raw_load_i64(paths, idx * 8), hn, zs + idx * 1152, hbs + idx * 8, mbs + idx * 8) != 0
    raw_store_u32(errs, idx * 4, 1)
  0

fn w_media_live_zone_files(hv, pathsv, headv) (i64, i64, i64) i64
  Tungsten.export!("w_media_live_zone_files")
  lvs = __media_handle_get(hv, 10, wvalue_bits("live_zone_files"))
  if !__wv_is_array?(pathsv)
    w_raise(wvalue_bits("live_zone_files: paths must be an Array"))
  n = WArrayMetaView.at(__wv_arr_ptr(pathsv))$size ## i64
  if n <= 0
    return w_array_new_empty()
  hn = __qm_int(headv, 16384, wvalue_bits("head frames"))
  if hn < 1024
    hn = 1024
  elsif hn > 262144
    hn = 262144
  paths = raw_calloc(n, 8)
  buf = stack_alloc(1024)
  i = 0
  while i < n
    if __qm_str_copy(__qm_arr_at(pathsv, i), buf, 1024) <= 0
      j = 0
      while j < i
        free(raw_load_i64(paths, j * 8))
        j += 1
      raw_free(paths)
      w_raise(wvalue_bits("live_zone_files: path must be a non-empty string"))
    raw_store_u64(paths, i * 8, strdup(buf) ## u64)
    i += 1
  zs = raw_calloc(n, 1152)
  hbs = raw_calloc(n, 8)
  mbs = raw_calloc(n, 8)
  errs = raw_calloc(n, 4)
  ctx = stack_alloc(48)
  raw_store_u64(ctx, 0, paths ## u64)
  raw_store_u64(ctx, 8, hn ## u64)
  raw_store_u64(ctx, 16, zs ## u64)
  raw_store_u64(ctx, 24, hbs ## u64)
  raw_store_u64(ctx, 32, mbs ## u64)
  raw_store_u64(ctx, 40, errs ## u64)
  __qm_dispatch_apply(n, ctx, __p3_fp_lv_batch())
  bad = -1
  i = 0
  while i < n
    if raw_load_i32(errs, i * 4) != 0 && bad < 0
      bad = i
    i += 1
  if bad >= 0
    raw_memcpy(buf, raw_load_i64(paths, bad * 8), strlen(raw_load_i64(paths, bad * 8)) + 1)
    i = 0
    while i < n
      free(raw_load_i64(paths, i * 8))
      if raw_load_i32(errs, i * 4) == 0
        zi = zs + i * 1152
        raw_free(raw_load_i64(zi, 56))
        raw_free(raw_load_i64(zi, 64))
        if raw_load_i32(zi, 0) == 2 && raw_load_i64(zi, 72) != 0
          munmap(raw_load_i64(zi, 72) - 24, raw_load_i64(zi, 80))
      i += 1
    raw_free(paths); raw_free(zs); raw_free(hbs); raw_free(mbs); raw_free(errs)
    __media_raise2(wvalue_bits("live_zone_files: cannot open "), buf)
  tot_hb = 0
  tot_mb = 0
  i = 0
  while i < n
    free(raw_load_i64(paths, i * 8))
    tot_hb += raw_load_i64(hbs, i * 8)
    tot_mb += raw_load_i64(mbs, i * 8)
    i += 1
  raw_free(paths)
  raw_store_u64(lvs, 232, (raw_load_i64(lvs, 232) + tot_hb) ## u64)
  raw_store_u64(lvs, 240, (raw_load_i64(lvs, 240) + tot_mb) ## u64)
  base_idx = __mlv_add_zones(lvs, zs, n)
  out = w_array_new_empty()
  i = 0
  while i < n
    zi = zs + i * 1152
    row = w_array_new_empty()
    row = w_array_push(row, __wv_int(base_idx + i))
    row = w_array_push(row, __wv_box_f64(raw_load_f64(zi, 8)))
    row = w_array_push(row, __wv_int(raw_load_i64(zi, 16)))
    row = w_array_push(row, __wv_int(raw_load_i64(zi, 32)))
    out = w_array_push(out, row)
    i += 1
  raw_free(zs); raw_free(hbs); raw_free(mbs); raw_free(errs)
  out

fn w_media_live_sinc(hv, tabv) (i64, i64) i64
  Tungsten.export!("w_media_live_sinc")
  lvs = __media_handle_get(hv, 10, wvalue_bits("live_sinc"))
  if !__wv_is_array?(tabv)
    w_raise(wvalue_bits("live_sinc: expected table array"))
  nb = stack_alloc(8)
  __mlv_f64_at(tabv, 0, nb)
  n = raw_load_i64(nb, 0)
  if n < 513 * 64
    w_raise(wvalue_bits("live_sinc: table must have at least 513 x 64 entries"))
  t = malloc(n * 4)
  i = 0
  while i < n
    __qm_f32_store(t, i, __mlv_f64_at(tabv, i, nb))
    i += 1
  pthread_mutex_lock(lvs + 320)
  old = __p3_atomic_xchg_i64(lvs + 136, t)
  nr = raw_load_i32(lvs, 152) ## i64
  if old != 0 && nr < 16
    raw_store_u64(raw_load_i64(lvs, 144), nr * 8, old ## u64)
    raw_store_u32(lvs, 152, (nr + 1) ## u32)
    old = 0
  pthread_mutex_unlock(lvs + 320)
  if old != 0
    __qm_usleep(30000)
    free(old)
  2

fn __mlv_push(lvs, ev) (i64, i64) i64
  pthread_mutex_lock(lvs + 320)
  if raw_load_i32(ev, 0) == 1 && raw_load_i64(ev, 16) == 0
    nt = raw_load_i64(lvs, 160)
    raw_store_u64(ev, 16, nt ## u64)
    raw_store_u64(lvs, 160, (nt + 1) ## u64)
  tag = raw_load_i64(ev, 16)
  w = __qm_atomic_load_i64(lvs + 56)
  r = __qm_atomic_load_i64(lvs + 64)
  cap = raw_load_i32(ev, 0) == 5 ? 4096 : 4095
  if w - r < cap
    raw_memcpy(raw_load_i64(lvs, 48) + (w & 4095) * 72, ev, 72)
    __qm_atomic_store_i64(lvs + 56, w + 1)
  pthread_mutex_unlock(lvs + 320)
  tag

fn w_media_live_play(hv, av, whenv, originv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_media_live_play")
  lvs = __media_handle_get(hv, 10, wvalue_bits("live_play"))
  if !__wv_is_array?(av) || (WArrayMetaView.at(__wv_arr_ptr(av))$size ## i64) < 6
    w_raise(wvalue_bits("live_play: \[zone, key, ratio, gain, start frame, release s]"))
  ev = stack_alloc(72)
  raw_memset(ev, 0, 72)
  raw_store_u32(ev, 0, 1)
  raw_store_u32(ev, 4, __qm_int(__qm_arr_at(av, 0), 0, wvalue_bits("zone")) ## u32)
  raw_store_u32(ev, 8, __qm_int(__qm_arr_at(av, 1), 0, wvalue_bits("key")) ## u32)
  raw_store_f64(ev, 40, __qm_num_or(__qm_arr_at(av, 2), ~1.0, wvalue_bits("ratio")))
  raw_store_f64(ev, 48, __qm_num_or(__qm_arr_at(av, 3), ~1.0, wvalue_bits("gain")))
  raw_store_f64(ev, 56, __qm_num_or(__qm_arr_at(av, 4), ~0.0, wvalue_bits("start")))
  raw_store_f64(ev, 64, __qm_num_or(__qm_arr_at(av, 5), ~0.2, wvalue_bits("release")))
  wh = __qm_num_or(whenv, ~0.0, wvalue_bits("when"))
  raw_store_f64(ev, 24, wh > ~0.0 ? wh : __p3_now_s())
  raw_store_f64(ev, 32, __qm_num_or(originv, ~0.0, wvalue_bits("origin")))
  __wv_int(__mlv_push(lvs, ev))

fn w_media_live_release(hv, tagv, whenv, relv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_media_live_release")
  lvs = __media_handle_get(hv, 10, wvalue_bits("live_release"))
  ev = stack_alloc(72)
  raw_memset(ev, 0, 72)
  raw_store_u32(ev, 0, 2)
  raw_store_u64(ev, 16, __qm_int(tagv, 0, wvalue_bits("tag")) ## u64)
  wh = __qm_num_or(whenv, ~0.0, wvalue_bits("when"))
  raw_store_f64(ev, 24, wh > ~0.0 ? wh : __p3_now_s())
  raw_store_f64(ev, 64, __qm_num_or(relv, ~0.0, wvalue_bits("release")))
  __mlv_push(lvs, ev)
  2

fn w_media_live_flush(hv, relv) (i64, i64) i64
  Tungsten.export!("w_media_live_flush")
  lvs = __media_handle_get(hv, 10, wvalue_bits("live_flush"))
  ev = stack_alloc(72)
  raw_memset(ev, 0, 72)
  raw_store_u32(ev, 0, 5)
  raw_store_f64(ev, 24, __p3_now_s())
  raw_store_f64(ev, 64, __qm_num_or(relv, ~0.0, wvalue_bits("release")))
  __mlv_push(lvs, ev)
  2

fn w_media_live_bend(hv, centsv, whenv) (i64, i64, i64) i64
  Tungsten.export!("w_media_live_bend")
  lvs = __media_handle_get(hv, 10, wvalue_bits("live_bend"))
  ev = stack_alloc(72)
  raw_memset(ev, 0, 72)
  raw_store_u32(ev, 0, 3)
  raw_store_f64(ev, 64, __qm_num_or(centsv, ~0.0, wvalue_bits("cents")))
  wh = __qm_num_or(whenv, ~0.0, wvalue_bits("when"))
  raw_store_f64(ev, 24, wh > ~0.0 ? wh : __p3_now_s())
  __mlv_push(lvs, ev)
  2

fn w_media_live_vibrato(hv, depthv, ratev) (i64, i64, i64) i64
  Tungsten.export!("w_media_live_vibrato")
  lvs = __media_handle_get(hv, 10, wvalue_bits("live_vibrato"))
  raw_store_f64(lvs, 112, __qm_num_or(depthv, ~0.0, wvalue_bits("depth")))
  r = __qm_num_or(ratev, ~5.5, wvalue_bits("rate"))
  raw_store_f64(lvs, 120, r > ~0.0 ? r : ~5.5)
  2

fn w_media_live_note(hv, keyv, velv) (i64, i64, i64) i64
  Tungsten.export!("w_media_live_note")
  lvs = __media_handle_get(hv, 10, wvalue_bits("live_note"))
  key = __qm_int(keyv, 60, wvalue_bits("key"))
  vel = __qm_int(velv, 0, wvalue_bits("velocity"))
  ev = stack_alloc(72)
  if vel <= 0
    vs = raw_load_i64(lvs, 40)
    i = 0
    while i < 256
      v = vs + i * 152
      if __p3_atomic_load_i32(v) == 1 && (raw_load_i32(v, 20) ## i64) == key
        raw_memset(ev, 0, 72)
        raw_store_u32(ev, 0, 2)
        raw_store_u64(ev, 16, raw_load_u64(v, 24))
        raw_store_f64(ev, 24, __p3_now_s())
        __mlv_push(lvs, ev)
      i += 1
    return 2
  cur_nz = __qm_atomic_load_i64(lvs + 24)
  zi = -1
  ratio = ~1.0
  gain = ~1.0
  i = 0
  while i < cur_nz && zi < 0
    z = __mlv_zone_at(lvs, i)
    if z != 0 && raw_load_i32(z, 0) == 3 && key >= (raw_load_i32(z, 88) ## i64) && key <= (raw_load_i32(z, 92) ## i64) && vel >= (raw_load_i32(z, 96) ## i64) && vel <= (raw_load_i32(z, 100) ## i64)
      zi = i
      ratio = ~2.0 ** (((key - (raw_load_i32(z, 104) ## i64)) ## f64) / ~12.0)
      vn = (vel ## f64) / ~127.0
      gain = raw_load_f64(z, 112) * vn * vn
    i += 1
  if zi < 0
    return 1
  raw_memset(ev, 0, 72)
  raw_store_u32(ev, 0, 1)
  raw_store_u32(ev, 4, zi ## u32)
  raw_store_u32(ev, 8, key ## u32)
  raw_store_f64(ev, 40, ratio)
  raw_store_f64(ev, 48, gain)
  raw_store_f64(ev, 64, ~0.04)
  raw_store_f64(ev, 24, __p3_now_s())
  __mlv_push(lvs, ev)
  2

fn w_media_live_volume(hv, vv) (i64, i64) i64
  Tungsten.export!("w_media_live_volume")
  lvs = __media_handle_get(hv, 10, wvalue_bits("live_volume"))
  g = __qm_num_or(vv, ~1.0, wvalue_bits("volume"))
  if g < ~0.0
    g = ~0.0
  elsif g > ~4.0
    g = ~4.0
  raw_store_f64(lvs, 88, g)
  2

fn w_media_live_info(hv) (i64) i64
  Tungsten.export!("w_media_live_info")
  lvs = __media_handle_get(hv, 10, wvalue_bits("live_info"))
  vs = raw_load_i64(lvs, 40)
  n = 0
  i = 0
  while i < 256
    if __p3_atomic_load_i32(vs + i * 152) != 0
      n += 1
    i += 1
  pres = ~0.0
  eng = raw_load_i64(lvs, 0)
  if eng != 0
    pool = __qm_pool_push()
    onode = __qm_msg0(eng, wvalue_bits("outputNode"))
    if onode != 0
      pres = __qm_msg_f64_0(onode, wvalue_bits("presentationLatency"))
    __qm_pool_pop(pool)
  lat_n = raw_load_i64(lvs, 224)
  out = w_array_new_empty()
  out = w_array_push(out, __wv_int(n))
  out = w_array_push(out, __wv_int(__qm_atomic_load_i64(lvs + 24)))
  out = w_array_push(out, __wv_box_f64(raw_load_f64(lvs, 16)))
  out = w_array_push(out, __wv_int(__qm_atomic_load_i64(lvs + 96)))
  out = w_array_push(out, __wv_int(raw_load_i64(lvs, 232)))
  out = w_array_push(out, __wv_int(raw_load_i64(lvs, 240)))
  out = w_array_push(out, __wv_int(256 * 32768 * 8))
  out = w_array_push(out, __wv_int(__qm_atomic_load_i64(lvs + 168)))
  out = w_array_push(out, __wv_int(lat_n))
  out = w_array_push(out, __wv_box_f64(lat_n > 0 ? (raw_load_f64(lvs, 200) / (lat_n ## f64)) : ~0.0))
  out = w_array_push(out, __wv_box_f64(raw_load_f64(lvs, 208)))
  out = w_array_push(out, __wv_box_f64(raw_load_f64(lvs, 216)))
  out = w_array_push(out, __wv_box_f64(pres))
  out = w_array_push(out, __wv_int(raw_load_i32(lvs, 156) ## i64))
  out = w_array_push(out, __wv_box_f64(__p3_now_s()))
  out = w_array_push(out, __wv_box_f64(raw_load_f64(lvs, 176)))
  out = w_array_push(out, __wv_box_f64(raw_load_f64(lvs, 184)))
  out = w_array_push(out, __wv_box_f64(raw_load_f64(lvs, 192)))
  out = w_array_push(out, __wv_int(raw_load_i32(lvs, 84) ## i64))
  w_array_push(out, __wv_int(256))

fn w_media_live_close(hv) (i64) i64
  Tungsten.export!("w_media_live_close")
  lvs = __media_handle_peek(hv, 10)
  if lvs == 0
    return 1
  __media_handle_drop(hv, 10)
  eng = raw_load_i64(lvs, 0)
  node = raw_load_i64(lvs, 8)
  if eng != 0
    __qm_msg0(eng, wvalue_bits("stop"))
  __p3_atomic_store_i32(lvs + 248, 1)
  if raw_load_i32(lvs, 256) != 0 && raw_load_i64(lvs, 280) != 0
    __qm_pthread_join(raw_load_i64(lvs, 280))
  __qm_pthread_join(raw_load_i64(lvs, 264))
  __qm_pthread_join(raw_load_i64(lvs, 272))
  fp_disp = __qm_sym(__qm_at(), wvalue_bits("ExtAudioFileDispose"))
  vs = raw_load_i64(lvs, 40)
  i = 0
  while i < 256
    vp = vs + i * 152
    ef = raw_load_i64(vp, 136)
    if ef != 0 && fp_disp != 0
      ffi_call_i32_1(fp_disp, ef)
    raw_free(raw_load_i64(vp, 96))
    raw_free(raw_load_i64(vp, 104))
    i += 1
  if eng != 0
    if node != 0
      __qm_msg1(eng, wvalue_bits("detachNode:"), node)
      __qm_msg0(node, wvalue_bits("release"))
    __qm_msg0(eng, wvalue_bits("release"))
  cur_nz = __qm_atomic_load_i64(lvs + 24)
  i = 0
  while i < cur_nz
    z = __mlv_zone_at(lvs, i)
    if z != 0
      if raw_load_i32(z, 0) == 2 && raw_load_i64(z, 72) != 0
        munmap(raw_load_i64(z, 72) - 24, raw_load_i64(z, 80))
      else
        raw_free(raw_load_i64(z, 56))
        raw_free(raw_load_i64(z, 64))
    i += 1
  pages = raw_load_i64(lvs, 32)
  p = 0
  while p < 256
    pg = __qm_atomic_load_i64(pages + p * 8)
    if pg != 0
      raw_free(pg)
    p += 1
  free(__qm_atomic_load_i64(lvs + 136))
  nr = raw_load_i32(lvs, 152) ## i64
  sr = raw_load_i64(lvs, 144)
  i = 0
  while i < nr
    free(raw_load_i64(sr, i * 8))
    i += 1
  pthread_mutex_destroy(lvs + 320)
  raw_free(pages); raw_free(vs); raw_free(raw_load_i64(lvs, 48)); raw_free(raw_load_i64(lvs, 72)); raw_free(sr); raw_free(lvs)
  2

fn w_media_live_pcm_write(pathv, ratev, nv, lv, rv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_media_live_pcm_write")
  path = stack_alloc(1024)
  if __qm_str_copy(pathv, path, 1024) <= 0
    w_raise(wvalue_bits("live_pcm_write: path must be a string"))
  if !__wv_is_array?(lv) || !__wv_is_array?(rv)
    w_raise(wvalue_bits("live_pcm_write: left and right must be arrays"))
  rate = __qm_int(ratev, 48000, wvalue_bits("rate"))
  n = __qm_int(nv, 0, wvalue_bits("frames"))
  la = WArrayMetaView.at(__wv_arr_ptr(lv))
  ra = WArrayMetaView.at(__wv_arr_ptr(rv))
  if n > (la$size ## i64)
    n = (la$size ## i64)
  if n > (ra$size ## i64)
    n = (ra$size ## i64)
  if n < 0
    n = 0
  tmp = stack_alloc(1152)
  pl = strlen(path)
  raw_memcpy(tmp, path, pl)
  raw_memcpy(tmp + pl, __qm_cstr(wvalue_bits(".tmp.")), 5)
  dl = __qm_i64_cstr(getpid(), tmp + pl + 5)
  raw_store_u8(tmp, pl + 5 + dl, 46)
  seq = __qm_atomic_add_i64(__qm_init() + 12336, 1)
  __qm_i64_cstr(seq, tmp + pl + 6 + dl)
  fd = __qm_open(tmp, 0x0601, 0o644) # O_WRONLY|O_CREAT|O_TRUNC on Darwin = 0x0001|0x0200|0x0400 = 0x0601
  if fd < 0
    __media_raise2(wvalue_bits("live_pcm_write: cannot open "), tmp)
  hdr = stack_alloc(24)
  raw_memcpy(hdr, __qm_cstr(wvalue_bits("TWPCM\x00\x00\x02")), 8)
  __qm_put_le64(hdr, 8, rate)
  __qm_put_le64(hdr, 16, n)
  if write(fd, hdr, 24) != 24
    close(fd)
    unlink(tmp)
    __media_raise2(wvalue_bits("live_pcm_write: short header write "), tmp)
  chunk = malloc(8192 * 8)
  nb = stack_alloc(8)
  base = 0
  while base < n
    cnt = n - base < 8192 ? n - base : 8192
    i = 0
    while i < cnt
      xl = __mlv_f64_at(lv, base + i, nb)
      xr = __mlv_f64_at(rv, base + i, nb)
      if !(xl == xl)
        xl = ~0.0
      if !(xr == xr)
        xr = ~0.0
      if xl > ~1.0
        xl = ~1.0
      elsif xl < -~1.0
        xl = -~1.0
      if xr > ~1.0
        xr = ~1.0
      elsif xr < -~1.0
        xr = -~1.0
      __qm_put_le32(chunk, i * 8, (xl * ~2147483647.0 + ~0.5).floor ## i64)
      __qm_put_le32(chunk, i * 8 + 4, (xr * ~2147483647.0 + ~0.5).floor ## i64)
      i += 1
    need = cnt * 8
    off = 0
    while off < need
      wr = write(fd, chunk + off, need - off)
      if wr <= 0
        free(chunk)
        close(fd)
        unlink(tmp)
        __media_raise2(wvalue_bits("live_pcm_write: write failed on "), tmp)
      off += wr
    base += 8192
  free(chunk)
  if close(fd) != 0 || rename(tmp, path) != 0
    unlink(tmp)
    __media_raise2(wvalue_bits("live_pcm_write: rename failed to "), path)
  __wv_int(n)

# ==============================================================================
# Section 10: PCM Audio Stream (8 exports, handle kind 11)
# ==============================================================================
# APcm (224B):
#   [0] engine, [8] node, [16] ch(i32), [20] nosink(i32), [24] rate(f64), [32] ring(ptr), [40] cap(i64),
#   [48] wpos(atomic i64), [56] rpos(atomic i64), [64] flush_to(atomic i64), [72] base(atomic i64),
#   [80] seq(atomic i32), [88] cb_rpos(i64), [96] pv_rpos(i64), [104] cb_take(i64), [112] pv_take(i64),
#   [120] cb_host(f64), [128] pv_host(f64), [136] paused(atomic i32), [140] stop(atomic i32),
#   [144] underruns(atomic i64), [152] rendered(atomic i64), [160] vol_bits(atomic i64),
#   [168] latency(f64), [176] frozen(f64), [184] last(f64), [192] sink_th(u64)

fn __mpcm_render(pcm_s, outs, nout, n, host) (i64, i64, i64, i64, f64) i64
  ft = __qm_atomic_load_i64(pcm_s + 64)
  r = __qm_atomic_load_i64(pcm_s + 56)
  if ft > r
    r = ft
  w = __qm_atomic_load_i64(pcm_s + 48)
  avail = w - r
  if avail < 0
    avail = 0
  take = avail < n ? avail : n
  g = raw_bits_to_f64(__qm_atomic_load_i64(pcm_s + 160) ## u64)
  ch = raw_load_i32(pcm_s, 16) ## i64
  cap = raw_load_i64(pcm_s, 40)
  ring = raw_load_i64(pcm_s, 32)
  c = 0
  while c < nout
    op = outs != 0 ? raw_load_i64(outs, c * 8) : 0
    if op != 0
      sc = c < ch ? c : ch - 1
      i = 0
      while i < take
        __qm_f32_store(op, i, __qm_f32_load(ring, ((r + i) % cap) * ch + sc) * g)
        i += 1
      if n > take
        raw_memset(op + take * 4, 0, (n - take) * 4)
    c += 1
  if take < n && take > 0
    __qm_atomic_add_i64(pcm_s + 144, 1)
  s = __p3_atomic_load_i32(pcm_s + 80)
  __p3_atomic_store_i32(pcm_s + 80, s + 1)
  raw_store_u64(pcm_s, 96, raw_load_u64(pcm_s, 88))
  raw_store_u64(pcm_s, 112, raw_load_u64(pcm_s, 104))
  raw_store_f64(pcm_s, 128, raw_load_f64(pcm_s, 120))
  raw_store_u64(pcm_s, 88, r ## u64)
  raw_store_u64(pcm_s, 104, take ## u64)
  raw_store_f64(pcm_s, 120, host)
  __p3_atomic_store_i32(pcm_s + 80, s + 2)
  __qm_atomic_store_i64(pcm_s + 56, r + take)
  __qm_atomic_add_i64(pcm_s + 152, take)
  0

fn __mpcm_render_block(blk, silence_p, ts_p, n_u32, abl_p) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_p3_mpcm_render_block")
  gcw = w_gc_foreign_enter(0)
  r = __mpcm_render_block__cb_body(blk, silence_p, ts_p, n_u32, abl_p)
  w_gc_foreign_leave(gcw)
  r

fn __mpcm_render_block__cb_body(blk, silence_p, ts_p, n_u32, abl_p) (i64, i64, i64, i64, i64) i64
  pcm_s = raw_load_i64(blk, 32)
  n = ((n_u32 ## u64) & 0xFFFF_FFFF) ## i64
  no = (raw_load_u32(abl_p, 0) ## u64) ## i64
  if no > 16
    no = 16
  outs = stack_alloc(128)
  i = 0
  while i < no
    raw_store_u64(outs, i * 8, raw_load_u64(abl_p, 16 + i * 16))
    i += 1
  hs = (ts_p != 0 && (raw_load_u32(ts_p, 56) & 2) != 0) ? __p3_host_ticks_to_s(raw_load_u64(ts_p, 8)) : __p3_now_s()
  __mpcm_render(pcm_s, outs, no, n, hs)
  0

fn __mpcm_null_sink(arg) (i64) i64
  Tungsten.export!("__w_p3_mpcm_null_sink")
  gcw = w_gc_foreign_enter(0)
  r = __mpcm_null_sink__cb_body(arg)
  w_gc_foreign_leave(gcw)
  r

fn __mpcm_null_sink__cb_body(arg) (i64) i64
  pcm_s = arg
  rate = raw_load_f64(pcm_s, 24)
  t = __p3_now_s()
  while __p3_atomic_load_i32(pcm_s + 140) == 0
    if __p3_atomic_load_i32(pcm_s + 136) == 0
      __mpcm_render(pcm_s, 0, 0, 512, t)
    t += ~512.0 / rate
    d = t - __p3_now_s()
    if d > ~0.0
      __qm_usleep((d * ~1.0e6) ## i64)
    elsif d < -~0.5
      t = __p3_now_s()
  0

fn w_media_pcm_open(ratev, chv) (i64, i64) i64
  Tungsten.export!("w_media_pcm_open")
  __media_req_macos(wvalue_bits("w_media_pcm_open"))
  rate = __qm_num(ratev, wvalue_bits("rate"))
  ch = __qm_num(chv, wvalue_bits("channels")) ## i64
  if rate < ~1000.0 || rate > ~768000.0
    w_raise(wvalue_bits("audio_stream_open: sample rate out of range"))
  if ch < 1 || ch > 16
    w_raise(wvalue_bits("audio_stream_open: channels out of range (1-16)"))
  pcm_s = raw_calloc(1, 224)
  raw_store_u32(pcm_s, 16, ch ## u32)
  raw_store_f64(pcm_s, 24, rate)
  cap = (rate * ~4.0) ## i64
  raw_store_u64(pcm_s, 40, cap ## u64)
  raw_store_u64(pcm_s, 32, raw_calloc(cap * ch, 4) ## u64)
  __qm_atomic_store_i64(pcm_s + 160, raw_f64_to_bits(~1.0) ## i64)
  nul = getenv(__qm_cstr(wvalue_bits("TUNGSTEN_AUDIO_NULL")))
  if nul != 0 && raw_load_u8(nul, 0) == 49
    raw_store_u32(pcm_s, 20, 1)
    __qm_pthread_create(pcm_s + 192, __p3_fp_pcm_null(), pcm_s)
    return __wv_int(__media_handle_new(pcm_s, 11))
  __qm_avf()
  pool = __qm_pool_push()
  eng = __qm_msg0(__qm_msg0(__qm_cls(wvalue_bits("AVAudioEngine")), wvalue_bits("alloc")), wvalue_bits("init"))
  ms = raw_load_u64(__qm_init(), 120) ## i64
  fmt = eng != 0 ? __p3_ll_2i_1d_1i(ms, __qm_msg0(__qm_cls(wvalue_bits("AVAudioFormat")), wvalue_bits("alloc")), __qm_sel(wvalue_bits("initStandardFormatWithSampleRate:channels:")), raw_f64_to_bits(rate) ## i64, ch) : 0
  ok = 0
  if fmt != 0
    blk = stack_alloc(48)
    st = __qm_init()
    raw_store_u64(blk, 0, raw_load_u64(st, 160))
    raw_store_u64(blk, 8, 0)
    raw_store_u64(blk, 16, __p3_fp_pcm_render() ## u64)
    raw_store_u64(blk, 24, raw_load_u64(st, 168))
    raw_store_u64(blk, 32, pcm_s ## u64)
    raw_store_u64(blk, 40, 0)
    node = __qm_msg2(__qm_msg0(__qm_cls(wvalue_bits("AVAudioSourceNode")), wvalue_bits("alloc")), wvalue_bits("initWithFormat:renderBlock:"), fmt, blk)
    if node != 0
      __qm_msg1(eng, wvalue_bits("attachNode:"), node)
      __qm_msg3(eng, wvalue_bits("connect:to:format:"), node, __qm_msg0(eng, wvalue_bits("mainMixerNode")), fmt)
      __qm_msg0(eng, wvalue_bits("prepare"))
      err_box = stack_alloc(8)
      raw_store_u64(err_box, 0, 0)
      ok = (__qm_msg1(eng, wvalue_bits("startAndReturnError:"), err_box) & 0xFF) != 0 ? 1 : 0
      if ok != 0
        raw_store_u64(pcm_s, 0, eng ## u64)
        raw_store_u64(pcm_s, 8, node ## u64)
        onode = __qm_msg0(eng, wvalue_bits("outputNode"))
        lat = onode != 0 ? __qm_msg_f64_0(onode, wvalue_bits("presentationLatency")) : ~0.0
        if lat < ~0.0 || lat > ~1.0
          lat = ~0.0
        raw_store_f64(pcm_s, 168, lat)
      else
        __qm_msg1(eng, wvalue_bits("detachNode:"), node)
        __qm_msg0(node, wvalue_bits("release"))
    __qm_msg0(fmt, wvalue_bits("release"))
  if ok == 0
    if eng != 0
      __qm_msg0(eng, wvalue_bits("release"))
    raw_store_u32(pcm_s, 20, 1)
    __qm_pthread_create(pcm_s + 192, __p3_fp_pcm_null(), pcm_s)
  __qm_pool_pop(pool)
  __wv_int(__media_handle_new(pcm_s, 11))

fn w_media_pcm_write(hv, arr, firstv, nv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_media_pcm_write")
  pcm_s = __media_handle_get(hv, 11, wvalue_bits("audio_stream_write"))
  if !__wv_is_array?(arr)
    w_raise(wvalue_bits("audio_stream_write: samples must be an f32[] or ByteArray"))
  am = WArrayMetaView.at(__wv_arr_ptr(arr))
  ch = raw_load_i32(pcm_s, 16) ## i64
  eb = am$ebits ## i64
  src = 0
  total = 0
  if eb == -32
    src = (am$slots ## i64) + (am$start ## i64) * 4
    total = (am$size ## i64) / ch
  elsif eb == 8
    src = (am$slots ## i64) + (am$start ## i64)
    total = (am$size ## i64) / 4 / ch
  else
    w_raise(wvalue_bits("audio_stream_write: samples must be an f32[] or ByteArray"))
  first = __qm_num_or(firstv, ~0.0, wvalue_bits("first")) ## i64
  n = __qm_num_or(nv, ~0.0, wvalue_bits("n")) ## i64
  if first < 0
    first = 0
  if first > total
    first = total
  if n < 0 || first + n > total
    n = total - first
  w = __qm_atomic_load_i64(pcm_s + 48)
  r = __qm_atomic_load_i64(pcm_s + 56)
  ft = __qm_atomic_load_i64(pcm_s + 64)
  if ft > r
    r = ft
  cap = raw_load_i64(pcm_s, 40)
  space = cap - (w - r)
  if n > space
    n = space
  ring = raw_load_i64(pcm_s, 32)
  i = 0
  while i < n
    slot = ((w + i) % cap) * ch * 4
    raw_memcpy(ring + slot, src + (first + i) * ch * 4, ch * 4)
    i += 1
  __qm_atomic_store_i64(pcm_s + 48, w + n)
  __wv_int(n)

fn __mpcm_position(pcm_s) (i64) f64
  cr = 0; ct = 0; pr = 0; pt = 0
  chost = ~0.0; phost = ~0.0
  while true
    s0 = __p3_atomic_load_i32(pcm_s + 80)
    cr = raw_load_i64(pcm_s, 88)
    ct = raw_load_i64(pcm_s, 104)
    chost = raw_load_f64(pcm_s, 120)
    pr = raw_load_i64(pcm_s, 96)
    pt = raw_load_i64(pcm_s, 112)
    phost = raw_load_f64(pcm_s, 128)
    s1 = __p3_atomic_load_i32(pcm_s + 80)
    if s0 == s1 && (s0 & 1) == 0
      break
  rate = raw_load_f64(pcm_s, 24)
  now = __p3_now_s() - raw_load_f64(pcm_s, 168)
  heard = ~0.0
  if chost == ~0.0
    heard = ~0.0
  elsif now >= chost || phost == ~0.0
    adv = (now - chost) * rate
    if adv < ~0.0
      adv = ~0.0
    if adv > (ct ## f64)
      adv = ct ## f64
    heard = (cr ## f64) + adv
  else
    adv = (now - phost) * rate
    if adv < ~0.0
      adv = ~0.0
    if adv > (pt ## f64)
      adv = pt ## f64
    heard = (pr ## f64) + adv
  base = __qm_atomic_load_i64(pcm_s + 72)
  pos = (heard - (base ## f64)) / rate
  pos < ~0.0 ? ~0.0 : pos

fn w_media_pcm_time(hv) (i64) i64
  Tungsten.export!("w_media_pcm_time")
  pcm_s = __media_handle_get(hv, 11, wvalue_bits("audio_stream_time"))
  if __p3_atomic_load_i32(pcm_s + 136) != 0
    return __wv_box_f64(raw_load_f64(pcm_s, 176))
  p = __mpcm_position(pcm_s)
  last = raw_load_f64(pcm_s, 184)
  if p < last
    p = last
  raw_store_f64(pcm_s, 184, p)
  __wv_box_f64(p)

fn w_media_pcm_pause(hv, onv) (i64, i64) i64
  Tungsten.export!("w_media_pcm_pause")
  pcm_s = __media_handle_get(hv, 11, wvalue_bits("audio_stream_pause"))
  on = __qm_truthy(onv)
  if on == __p3_atomic_load_i32(pcm_s + 136)
    return 2
  eng = raw_load_i64(pcm_s, 0)
  if on != 0
    p = __mpcm_position(pcm_s)
    last = raw_load_f64(pcm_s, 184)
    if p < last
      p = last
    raw_store_f64(pcm_s, 176, p)
    raw_store_f64(pcm_s, 184, p)
    __p3_atomic_store_i32(pcm_s + 136, 1)
    if eng != 0
      __qm_msg0(eng, wvalue_bits("pause"))
    base = __qm_atomic_load_i64(pcm_s + 72)
    at = base + ((p * raw_load_f64(pcm_s, 24)) ## i64)
    r = __qm_atomic_load_i64(pcm_s + 56)
    if at < r && at >= __qm_atomic_load_i64(pcm_s + 64)
      __qm_atomic_store_i64(pcm_s + 56, at)
      s = __p3_atomic_load_i32(pcm_s + 80)
      __p3_atomic_store_i32(pcm_s + 80, s + 1)
      raw_store_u64(pcm_s, 88, at ## u64)
      raw_store_u64(pcm_s, 104, 0)
      raw_store_f64(pcm_s, 128, ~0.0)
      __p3_atomic_store_i32(pcm_s + 80, s + 2)
  else
    __p3_atomic_store_i32(pcm_s + 136, 0)
    if eng != 0
      err_box = stack_alloc(8)
      raw_store_u64(err_box, 0, 0)
      __qm_msg1(eng, wvalue_bits("startAndReturnError:"), err_box)
  2

fn w_media_pcm_flush(hv) (i64) i64
  Tungsten.export!("w_media_pcm_flush")
  pcm_s = __media_handle_get(hv, 11, wvalue_bits("audio_stream_flush"))
  w = __qm_atomic_load_i64(pcm_s + 48)
  __qm_atomic_store_i64(pcm_s + 64, w)
  __qm_atomic_store_i64(pcm_s + 72, w)
  raw_store_f64(pcm_s, 184, ~0.0)
  raw_store_f64(pcm_s, 176, ~0.0)
  if raw_load_i64(pcm_s, 0) != 0 && __p3_atomic_load_i32(pcm_s + 136) != 0
    __qm_atomic_store_i64(pcm_s + 56, w)
  s = __p3_atomic_load_i32(pcm_s + 80)
  __p3_atomic_store_i32(pcm_s + 80, s + 1)
  raw_store_u64(pcm_s, 88, w ## u64)
  raw_store_u64(pcm_s, 104, 0)
  raw_store_f64(pcm_s, 120, __p3_now_s())
  raw_store_f64(pcm_s, 128, ~0.0)
  __p3_atomic_store_i32(pcm_s + 80, s + 2)
  2

fn w_media_pcm_volume(hv, vv) (i64, i64) i64
  Tungsten.export!("w_media_pcm_volume")
  pcm_s = __media_handle_get(hv, 11, wvalue_bits("audio_stream_volume"))
  v = __qm_num_or(vv, ~1.0, wvalue_bits("volume"))
  if v < ~0.0
    v = ~0.0
  elsif v > ~1.0
    v = ~1.0
  __qm_atomic_store_i64(pcm_s + 160, raw_f64_to_bits(v) ## i64)
  2

fn w_media_pcm_info(hv) (i64) i64
  Tungsten.export!("w_media_pcm_info")
  pcm_s = __media_handle_get(hv, 11, wvalue_bits("audio_stream_info"))
  w = __qm_atomic_load_i64(pcm_s + 48)
  r = __qm_atomic_load_i64(pcm_s + 56)
  ft = __qm_atomic_load_i64(pcm_s + 64)
  if ft > r
    r = ft
  a = w_array_new_empty()
  a = w_array_push(a, __wv_int(w - r))
  a = w_array_push(a, __wv_int(__qm_atomic_load_i64(pcm_s + 144)))
  a = w_array_push(a, __wv_box_f64(raw_load_f64(pcm_s, 24)))
  a = w_array_push(a, __wv_int(raw_load_i32(pcm_s, 16) ## i64))
  a = w_array_push(a, __wv_box_f64(raw_load_f64(pcm_s, 168)))
  a = w_array_push(a, __wv_int(raw_load_i32(pcm_s, 20) != 0 ? 0 : 1))
  w_array_push(a, __wv_int(__qm_atomic_load_i64(pcm_s + 152)))

fn w_media_pcm_close(hv) (i64) i64
  Tungsten.export!("w_media_pcm_close")
  if !__wv_is_int?(hv)
    return 0
  pcm_s = __media_handle_peek(hv, 11)
  if pcm_s == 0
    return 0
  __media_handle_drop(hv, 11)
  pool = __qm_pool_push()
  eng = raw_load_i64(pcm_s, 0)
  node = raw_load_i64(pcm_s, 8)
  if eng != 0
    __qm_msg0(eng, wvalue_bits("stop"))
    if node != 0
      __qm_msg1(eng, wvalue_bits("detachNode:"), node)
      __qm_msg0(node, wvalue_bits("release"))
    __qm_msg0(eng, wvalue_bits("release"))
  __qm_pool_pop(pool)
  if raw_load_i32(pcm_s, 20) != 0
    __p3_atomic_store_i32(pcm_s + 140, 1)
    __qm_pthread_join(raw_load_i64(pcm_s, 192))
  raw_free(raw_load_i64(pcm_s, 32))
  raw_free(pcm_s)
  0

# ==============================================================================
# Section 11: core/codec/system VideoToolbox & AudioConverter Decoders (16 exports)
# ==============================================================================

fn __msys_bytes(v, n_out, what_wv) (i64, i64, i64) i64
  raw_store_u64(n_out, 0, 0)
  if v == 0
    return 0
  if !__wv_is_array?(v)
    w_raise(w_str_concat(what_wv, wvalue_bits(": expected a ByteArray / u8[]")))
  am = WArrayMetaView.at(__wv_arr_ptr(v))
  if (am$ebits ## i64) != 8
    w_raise(w_str_concat(what_wv, wvalue_bits(": expected a ByteArray / u8[] (got another element type)")))
  raw_store_u64(n_out, 0, am$size ## u64)
  (am$slots ## i64) + (am$start ## i64)

fn __msys_typed(v, ebits, n_out, what_wv) (i64, i64, i64, i64) i64
  if !__wv_is_array?(v)
    w_raise(w_str_concat(what_wv, wvalue_bits(": expected a typed array")))
  am = WArrayMetaView.at(__wv_arr_ptr(v))
  if (am$ebits ## i64) != ebits
    w_raise(w_str_concat(what_wv, wvalue_bits(": wrong element type")))
  raw_store_u64(n_out, 0, am$size ## u64)
  esz = ebits == 8 ? 1 : (ebits == 16 ? 2 : 4)
  (am$slots ## i64) + (am$start ## i64) * esz

fn w_media_sys_rusage() () i64
  Tungsten.export!("w_media_sys_rusage")
  ru = stack_alloc(256)
  raw_memset(ru, 0, 256)
  lsys = dlopen(__qm_cstr(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
  fp = lsys != 0 ? dlsym(lsys, __qm_cstr(wvalue_bits("getrusage"))) : 0
  if fp != 0
    ffi_call_i32_2(fp, 0, ru)
  # Darwin arm64 struct rusage: ru_utime { i64 tv_sec @0, i32 tv_usec @8 }, ru_stime { i64 @16, i32 @24 }, ru_maxrss i64 @32
  ut = (raw_load_i64(ru, 0) ## f64) + ((raw_load_i32(ru, 8) ## i64) ## f64) / ~1.0e6
  st_s = (raw_load_i64(ru, 16) ## f64) + ((raw_load_i32(ru, 24) ## i64) ## f64) / ~1.0e6
  rss = raw_load_i64(ru, 32)
  a = w_array_new_empty()
  a = w_array_push(a, __wv_box_f64(ut))
  a = w_array_push(a, __wv_box_f64(st_s))
  a = w_array_push(a, __wv_int(rss))
  w_array_push(a, __wv_box_f64(__p3_now_s()))

# SVid (192B):
#   [0] fmt, [8] vt, [16] q(ptr 16B/item: pts@0, pb@8), [24] n(i32), [28] cap(i32),
#   [32] fly(ptr 16B/item: id@0, pts@8), [40] nfly(i32), [44] cfly(i32),
#   [48] next_id(i64), [56] dts(i64), [64] flushing(i32), [68] async(i32),
#   [72] bits(i32), [76] last(i32), [80] decoded(i64), [88] errors(i64), [96..160] mutex(64B)

# On arm64 AAPCS64, CMTime (24B > 16B) args 5 and 6 are passed as indirect pointers in x5 and x6.
fn __msys_vt_cb(ref, frameref, st_raw, flags_raw, img, pts_ptr, dur_ptr) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_p3_msys_vt_cb")
  gcw = w_gc_foreign_enter(0)
  r = __msys_vt_cb__cb_body(ref, frameref, st_raw, flags_raw, img, pts_ptr, dur_ptr)
  w_gc_foreign_leave(gcw)
  r

fn __msys_vt_cb__cb_body(ref, frameref, st_raw, flags_raw, img, pts_ptr, dur_ptr) (i64, i64, i64, i64, i64, i64, i64) i64
  d = ref
  st = __qm_sext32(st_raw)
  pthread_mutex_lock(d + 96)
  nfly = raw_load_i32(d, 40) ## i64
  fly = raw_load_i64(d, 32)
  i = 0
  while i < nfly
    if raw_load_i64(fly, i * 16) == frameref
      raw_store_u64(fly, i * 16, raw_load_u64(fly, (nfly - 1) * 16))
      raw_store_u64(fly, i * 16 + 8, raw_load_u64(fly, (nfly - 1) * 16 + 8))
      raw_store_u32(d, 40, (nfly - 1) ## u32)
      break
    i += 1
  if st != 0 || img == 0
    if st != 0
      raw_store_u64(d, 88, (raw_load_i64(d, 88) + 1) ## u64)
      raw_store_u32(d, 76, st ## u32)
    pthread_mutex_unlock(d + 96)
    return 0
  p = (pts_ptr != 0 && __qm_cmtime_is_numeric(pts_ptr) != 0) ? __qm_cmtime_convert_val(pts_ptr, 1000000) : raw_load_i64(d, 80)
  qn = raw_load_i32(d, 24) ## i64
  qcap = raw_load_i32(d, 28) ## i64
  qp = raw_load_i64(d, 16)
  if qn == qcap
    nc = qcap > 0 ? qcap * 2 : 16
    qp = realloc(qp, nc * 16)
    raw_store_u64(d, 16, qp ## u64)
    raw_store_u32(d, 28, nc ## u32)
  ins = qn
  while ins > 0 && raw_load_i64(qp, (ins - 1) * 16) > p
    raw_store_u64(qp, ins * 16, raw_load_u64(qp, (ins - 1) * 16))
    raw_store_u64(qp, ins * 16 + 8, raw_load_u64(qp, (ins - 1) * 16 + 8))
    ins -= 1
  raw_store_u64(qp, ins * 16, p ## u64)
  pb_ret = ffi_call_1(__qm_sym(__qm_cv(), wvalue_bits("CVPixelBufferRetain")), img)
  raw_store_u64(qp, ins * 16 + 8, pb_ret ## u64)
  raw_store_u32(d, 24, (qn + 1) ## u32)
  raw_store_u64(d, 80, (raw_load_i64(d, 80) + 1) ## u64)
  pthread_mutex_unlock(d + 96)
  0

fn __msys_vt_free(d) (i64) i64
  vt_s = raw_load_i64(d, 8)
  if vt_s != 0
    vt = __qm_vt()
    ffi_call_i32_1(__qm_sym(vt, wvalue_bits("VTDecompressionSessionWaitForAsynchronousFrames")), vt_s)
    ffi_call_1(__qm_sym(vt, wvalue_bits("VTDecompressionSessionInvalidate")), vt_s)
    __qm_cfrelease(vt_s)
  fp_rel = __qm_sym(__qm_cv(), wvalue_bits("CVPixelBufferRelease"))
  qn = raw_load_i32(d, 24) ## i64
  qp = raw_load_i64(d, 16)
  i = 0
  while i < qn
    ffi_call_1(fp_rel, raw_load_i64(qp, i * 16 + 8))
    i += 1
  free(qp)
  free(raw_load_i64(d, 32))
  __qm_cfrelease(raw_load_i64(d, 0))
  pthread_mutex_destroy(d + 96)
  raw_free(d)
  0

fn w_media_vtdec_new(codecv, cfgv, optv) (i64, i64, i64) i64
  Tungsten.export!("w_media_vtdec_new")
  __media_req_macos(wvalue_bits("w_media_vtdec_new"))
  pool = __qm_pool_push()
  codec = stack_alloc(32)
  __qm_str_copy(codecv, codec, 32)
  nb = stack_alloc(8)
  cfg = __msys_bytes(cfgv, nb, wvalue_bits("vtdec_new config"))
  n = raw_load_i64(nb, 0)
  hevc = (strcmp(codec, __qm_cstr(wvalue_bits("hvc1"))) == 0 || strcmp(codec, __qm_cstr(wvalue_bits("hev1"))) == 0) ? 1 : 0
  avc = (strcmp(codec, __qm_cstr(wvalue_bits("avc1"))) == 0 || strcmp(codec, __qm_cstr(wvalue_bits("avc3"))) == 0) ? 1 : 0
  av1 = strcmp(codec, __qm_cstr(wvalue_bits("av01"))) == 0 ? 1 : 0
  vp9 = strcmp(codec, __qm_cstr(wvalue_bits("vp09"))) == 0 ? 1 : 0
  if hevc == 0 && avc == 0 && av1 == 0 && vp9 == 0
    __qm_pool_pop(pool)
    __media_raise2(wvalue_bits("vtdec_new: unsupported codec "), codec)
  ctype = hevc != 0 ? 0x68766331 : (avc != 0 ? 0x61766331 : (av1 != 0 ? 0x61763031 : 0x76703039))
  atom_wv = hevc != 0 ? wvalue_bits("hvcC") : (avc != 0 ? wvalue_bits("avcC") : (av1 != 0 ? wvalue_bits("av1C") : wvalue_bits("vpcC")))
  vt = __qm_vt()
  if vp9 != 0
    fp_supp = __qm_sym(vt, wvalue_bits("VTRegisterSupplementalVideoDecoderIfAvailable"))
    if fp_supp != 0
      ffi_call_1(fp_supp, ctype)
  if av1 != 0 || vp9 != 0
    fp_hw = __qm_sym(vt, wvalue_bits("VTIsHardwareDecodeSupported"))
    if fp_hw == 0 || (ffi_call_1(fp_hw, ctype) & 0xFF) == 0
      __qm_pool_pop(pool)
      __media_raise2(wvalue_bits("vtdec_new: no hardware decoder on this machine for "), codec)
  if cfg == 0 || n < 4 || ((avc != 0 || hevc != 0) && n < 7)
    __qm_pool_pop(pool)
    w_raise(w_str_concat(wvalue_bits("vtdec_new: missing record "), atom_wv))
  w = __qm_int(__qm_arr_at(optv, 0), 0, wvalue_bits("width"))
  h = __qm_int(__qm_arr_at(optv, 1), 0, wvalue_bits("height"))
  bits = __qm_int(__qm_arr_at(optv, 2), 8, wvalue_bits("bits"))
  async_f = __qm_int(__qm_arr_at(optv, 3), 1, wvalue_bits("async"))
  full_r = __qm_int(__qm_arr_at(optv, 4), 0, wvalue_bits("full_range"))
  if (w <= 0 || h <= 0) && (avc != 0 || hevc != 0)
    vui = stack_alloc(104)
    if __media_vui_parse(cfg, n, hevc, vui) != 0
      w = raw_load_i32(vui, 20) ## i64
      h = raw_load_i32(vui, 24) ## i64
  if w <= 0 || h <= 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("vtdec_new: unknown picture size"))
  cf = __qm_cf()
  cm = __qm_cm()
  cv = __qm_cv()
  rec = ffi_call_3(__qm_sym(cf, wvalue_bits("CFDataCreate")), 0, cfg, n)
  atom_cf = __qm_cfstr_wv(atom_wv)
  atoms = __qm_cfdict_mut()
  __qm_cfdict_set(atoms, atom_cf, rec)
  ext = __qm_cfdict_mut()
  __qm_cfdict_set(ext, __qm_const_ptr(cm, wvalue_bits("kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms")), atoms)
  fmt_box = stack_alloc(8)
  raw_store_u64(fmt_box, 0, 0)
  os = ffi_call_i32_6(__qm_sym(cm, wvalue_bits("CMVideoFormatDescriptionCreate")), 0, ctype, w, h, ext, fmt_box)
  __qm_cfrelease(ext)
  __qm_cfrelease(atoms)
  __qm_cfrelease(atom_cf)
  __qm_cfrelease(rec)
  if os != 0 || raw_load_i64(fmt_box, 0) == 0
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("vtdec_new: CMVideoFormatDescriptionCreate failed"))
  d = raw_calloc(1, 192)
  pthread_mutex_init(d + 96, 0)
  raw_store_u64(d, 0, raw_load_u64(fmt_box, 0))
  raw_store_u32(d, 68, async_f ## u32)
  dbits = bits > 8 ? 10 : 8
  raw_store_u32(d, 72, dbits ## u32)
  raw_store_u64(d, 56, 0x8000_0000_0000_0000)
  pix = dbits > 8 ? (full_r != 0 ? 0x78663230 : 0x78343230) : (full_r != 0 ? 0x34323066 : 0x34323076)
  pix_box = stack_alloc(4)
  raw_store_u32(pix_box, 0, pix ## u32)
  pixn = ffi_call_3(__qm_sym(cf, wvalue_bits("CFNumberCreate")), 0, 3, pix_box) # kCFNumberSInt32Type = 3
  ios = __qm_cfdict_mut()
  attrs = __qm_cfdict_mut()
  __qm_cfdict_set(attrs, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferPixelFormatTypeKey")), pixn)
  __qm_cfdict_set(attrs, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferIOSurfacePropertiesKey")), ios)
  __qm_cfdict_set(attrs, __qm_const_ptr(cv, wvalue_bits("kCVPixelBufferMetalCompatibilityKey")), __qm_cfbool(1))
  __qm_cfrelease(ios)
  spec = __qm_cfdict_mut()
  __qm_cfdict_set(spec, __qm_const_ptr(vt, wvalue_bits("kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder")), __qm_cfbool(1))
  cb_rec = stack_alloc(16)
  raw_store_u64(cb_rec, 0, __p3_fp_vt_cb() ## u64)
  raw_store_u64(cb_rec, 8, d ## u64)
  os = ffi_call_i32_6(__qm_sym(vt, wvalue_bits("VTDecompressionSessionCreate")), 0, raw_load_i64(d, 0), spec, attrs, cb_rec, d + 8)
  __qm_cfrelease(spec)
  __qm_cfrelease(attrs)
  __qm_cfrelease(pixn)
  if os != 0 || raw_load_i64(d, 8) == 0
    raw_store_u64(d, 8, 0)
    __msys_vt_free(d)
    __qm_pool_pop(pool)
    w_raise(wvalue_bits("vtdec_new: VTDecompressionSessionCreate failed"))
  __qm_pool_pop(pool)
  __wv_int(__media_handle_new(d, 12))

fn w_media_vtdec_decode(hv, samplev, ptsv, dtsv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_media_vtdec_decode")
  d = __media_handle_get(hv, 12, wvalue_bits("vtdec_decode"))
  nb = stack_alloc(8)
  src = __msys_bytes(samplev, nb, wvalue_bits("vtdec_decode sample"))
  n = raw_load_i64(nb, 0)
  if src == 0 || n == 0
    return __wv_int(raw_load_i32(d, 24) ## i64)
  pts = __qm_num_or(ptsv, ~0.0, wvalue_bits("pts")) ## i64
  dts = dtsv == 0 ? pts : (__qm_num_or(dtsv, ~0.0, wvalue_bits("dts")) ## i64)
  mem = malloc(n)
  raw_memcpy(mem, src, n)
  cm = __qm_cm()
  cf = __qm_cf()
  bb_box = stack_alloc(8)
  raw_store_u64(bb_box, 0, 0)
  alloc_malloc = __qm_const_ptr(cf, wvalue_bits("kCFAllocatorMalloc"))
  os = ffi_call_i32_9(__qm_sym(cm, wvalue_bits("CMBlockBufferCreateWithMemoryBlock")), 0, mem, n, alloc_malloc, 0, 0, n, 0, bb_box)
  if os != 0 || raw_load_i64(bb_box, 0) == 0
    free(mem)
    w_raise(wvalue_bits("vtdec_decode: CMBlockBufferCreate failed"))
  bb = raw_load_i64(bb_box, 0)
  tm = stack_alloc(72)
  __qm_cmtime_invalid(tm)
  __qm_cmtime_make(tm + 24, pts, 1000000)
  __qm_cmtime_invalid(tm + 48)
  sb_box = stack_alloc(8)
  raw_store_u64(sb_box, 0, 0)
  os = ffi_call_i32_9(__qm_sym(cm, wvalue_bits("CMSampleBufferCreateReady")), 0, bb, raw_load_i64(d, 0), 1, 1, tm, 1, nb, sb_box)
  __qm_cfrelease(bb)
  if os != 0 || raw_load_i64(sb_box, 0) == 0
    w_raise(wvalue_bits("vtdec_decode: CMSampleBufferCreate failed"))
  sb = raw_load_i64(sb_box, 0)
  fl = raw_load_i32(d, 68) != 0 ? 1 : 0 # kVTDecodeFrame_EnableAsynchronousDecompression = 1
  pthread_mutex_lock(d + 96)
  id = raw_load_i64(d, 48) + 1
  raw_store_u64(d, 48, id ## u64)
  nfly = raw_load_i32(d, 40) ## i64
  cfly = raw_load_i32(d, 44) ## i64
  fly = raw_load_i64(d, 32)
  if nfly == cfly
    nc = cfly > 0 ? cfly * 2 : 16
    fly = realloc(fly, nc * 16)
    raw_store_u64(d, 32, fly ## u64)
    raw_store_u32(d, 44, nc ## u32)
  raw_store_u64(fly, nfly * 16, id ## u64)
  raw_store_u64(fly, nfly * 16 + 8, pts ## u64)
  raw_store_u32(d, 40, (nfly + 1) ## u32)
  if dts > raw_load_i64(d, 56)
    raw_store_u64(d, 56, dts ## u64)
  raw_store_u32(d, 64, 0)
  pthread_mutex_unlock(d + 96)
  info_box = stack_alloc(4)
  raw_store_u32(info_box, 0, 0)
  os = ffi_call_i32_5(__qm_sym(__qm_vt(), wvalue_bits("VTDecompressionSessionDecodeFrame")), raw_load_i64(d, 8), sb, fl, id, info_box)
  __qm_cfrelease(sb)
  if os != 0
    pthread_mutex_lock(d + 96)
    raw_store_u64(d, 88, (raw_load_i64(d, 88) + 1) ## u64)
    raw_store_u32(d, 76, os ## u32)
    nf2 = raw_load_i32(d, 40) ## i64
    fl2 = raw_load_i64(d, 32)
    i = 0
    while i < nf2
      if raw_load_i64(fl2, i * 16) == id
        raw_store_u64(fl2, i * 16, raw_load_u64(fl2, (nf2 - 1) * 16))
        raw_store_u64(fl2, i * 16 + 8, raw_load_u64(fl2, (nf2 - 1) * 16 + 8))
        raw_store_u32(d, 40, (nf2 - 1) ## u32)
        break
      i += 1
    pthread_mutex_unlock(d + 96)
  pthread_mutex_lock(d + 96)
  qv = raw_load_i32(d, 24) ## i64
  pthread_mutex_unlock(d + 96)
  __wv_int(qv)

fn __msys_vid_copy(bits, pb, planes, w, h) (i64, i64, i64, i64, i64) i64
  cw = (w + 1) / 2
  ch = (h + 1) / 2
  cv = __qm_cv()
  ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), pb, 1)
  yp = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pb, 0)
  cp = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pb, 1)
  ys = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, 0)
  cs = ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, 1)
  ny_b = stack_alloc(8)
  nb_b = stack_alloc(8)
  nr_b = stack_alloc(8)
  eb = bits == 8 ? 8 : 16
  y_pl = __msys_typed(__qm_arr_at(planes, 0), eb, ny_b, wvalue_bits("vtdec_take Y"))
  cb_pl = __msys_typed(__qm_arr_at(planes, 1), eb, nb_b, wvalue_bits("vtdec_take Cb"))
  cr_pl = __msys_typed(__qm_arr_at(planes, 2), eb, nr_b, wvalue_bits("vtdec_take Cr"))
  if raw_load_i64(ny_b, 0) < w * h || raw_load_i64(nb_b, 0) < cw * ch || raw_load_i64(nr_b, 0) < cw * ch
    ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pb, 1)
    w_raise(wvalue_bits("vtdec_take: planes too small"))
  if bits == 8
    y = 0
    while y < h
      raw_memcpy(y_pl + y * w, yp + y * ys, w)
      y += 1
    y = 0
    while y < ch
      s = cp + y * cs
      b = cb_pl + y * cw
      r = cr_pl + y * cw
      x = 0
      while x < cw
        raw_store_u8(b, x, raw_load_u8(s, 2 * x))
        raw_store_u8(r, x, raw_load_u8(s, 2 * x + 1))
        x += 1
      y += 1
  else
    y = 0
    while y < h
      s = yp + y * ys
      o = y_pl + y * w * 2
      x = 0
      while x < w
        __qm_put_le16(o, x * 2, __qm_get_le16(s, x * 2) >> 6)
        x += 1
      y += 1
    y = 0
    while y < ch
      s = cp + y * cs
      b = cb_pl + y * cw * 2
      r = cr_pl + y * cw * 2
      x = 0
      while x < cw
        __qm_put_le16(b, x * 2, __qm_get_le16(s, x * 4) >> 6)
        __qm_put_le16(r, x * 2, __qm_get_le16(s, x * 4 + 2) >> 6)
        x += 1
      y += 1
  ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pb, 1)
  0

fn __msys_vid_next(d, flushv, pts_o) (i64, i64, i64) i64
  if __qm_truthy(flushv) != 0
    vt = __qm_vt()
    vt_s = raw_load_i64(d, 8)
    ffi_call_i32_1(__qm_sym(vt, wvalue_bits("VTDecompressionSessionFinishDelayedFrames")), vt_s)
    ffi_call_i32_1(__qm_sym(vt, wvalue_bits("VTDecompressionSessionWaitForAsynchronousFrames")), vt_s)
    pthread_mutex_lock(d + 96)
    raw_store_u32(d, 64, 1)
    pthread_mutex_unlock(d + 96)
  pthread_mutex_lock(d + 96)
  qn = raw_load_i32(d, 24) ## i64
  if qn == 0
    pthread_mutex_unlock(d + 96)
    return 0
  qp = raw_load_i64(d, 16)
  if raw_load_i32(d, 64) == 0
    p = raw_load_i64(qp, 0)
    ok = p <= raw_load_i64(d, 56) ? 1 : 0
    nfly = raw_load_i32(d, 40) ## i64
    fly = raw_load_i64(d, 32)
    i = 0
    while ok != 0 && i < nfly
      if raw_load_i64(fly, i * 16 + 8) < p
        ok = 0
      i += 1
    if ok == 0
      pthread_mutex_unlock(d + 96)
      return 0
  f_pts = raw_load_i64(qp, 0)
  f_pb = raw_load_i64(qp, 8)
  if qn > 1
    memmove(qp, qp + 16, (qn - 1) * 16)
  raw_store_u32(d, 24, (qn - 1) ## u32)
  pthread_mutex_unlock(d + 96)
  raw_store_u64(pts_o, 0, f_pts ## u64)
  f_pb

fn w_media_vtdec_take(hv, flushv, planes) (i64, i64, i64) i64
  Tungsten.export!("w_media_vtdec_take")
  d = __media_handle_get(hv, 12, wvalue_bits("vtdec_take"))
  pts_b = stack_alloc(8)
  pb = __msys_vid_next(d, flushv, pts_b)
  if pb == 0
    return 0
  cv = __qm_cv()
  w = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetWidth")), pb)
  h = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeight")), pb)
  bits = raw_load_i32(d, 72) ## i64
  if planes != 0
    __msys_vid_copy(bits, pb, planes, w, h)
  ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferRelease")), pb)
  r = w_array_new_empty()
  r = w_array_push(r, __wv_int(raw_load_i64(pts_b, 0)))
  r = w_array_push(r, __wv_int(w))
  r = w_array_push(r, __wv_int(h))
  w_array_push(r, __wv_int(bits))

fn w_media_vtdec_take_surface(hv, flushv) (i64, i64) i64
  Tungsten.export!("w_media_vtdec_take_surface")
  d = __media_handle_get(hv, 12, wvalue_bits("vtdec_take_surface"))
  pts_b = stack_alloc(8)
  pb = __msys_vid_next(d, flushv, pts_b)
  if pb == 0
    return 0
  cv = __qm_cv()
  w = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetWidth")), pb)
  h = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeight")), pb)
  r = w_array_new_empty()
  r = w_array_push(r, __wv_int(raw_load_i64(pts_b, 0)))
  r = w_array_push(r, __wv_int(w))
  r = w_array_push(r, __wv_int(h))
  r = w_array_push(r, __wv_int(raw_load_i32(d, 72) ## i64))
  w_array_push(r, __wv_int(__media_handle_new(pb, 14)))

fn w_media_surface_planes(sv, planes) (i64, i64) i64
  Tungsten.export!("w_media_surface_planes")
  pb = __media_handle_get(sv, 14, wvalue_bits("surface_planes"))
  cv = __qm_cv()
  pf = (ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetPixelFormatType")), pb) ## u64) & 0xFFFF_FFFF
  bits = (pf == 0x78663230 || pf == 0x78343230) ? 10 : 8
  w = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetWidth")), pb)
  h = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeight")), pb)
  __msys_vid_copy(bits, pb, planes, w, h)
  2

fn w_media_surface_ptr(sv) (i64) i64
  Tungsten.export!("w_media_surface_ptr")
  __wv_int(__media_handle_peek(sv, 14))

# A surface's planes as one ByteArray, rows packed: Y', then interleaved CbCr (as VideoDecoder#read gives them), or the
# rows of a packed picture.
fn w_media_surface_bytes(sv) (i64) i64
  Tungsten.export!("w_media_surface_bytes")
  pb = __media_handle_get(sv, 14, wvalue_bits("surface_bytes"))
  cv = __qm_cv()
  pf = ffi_call_i32_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetPixelFormatType")), pb) & 0xFFFF_FFFF
  w = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetWidth")), pb)
  h = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeight")), pb)
  planes = ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetPlaneCount")), pb)
  if planes != 0 && planes != 2
    w_raise(wvalue_bits("media: surface_bytes: unknown plane layout"))
  bps = (pf == 0x34323076 || pf == 0x34323066) ? 1 : 2
  row = planes == 0 ? w * 4 : w * bps
  crow = (w + 1) / 2 * 2 * bps
  ch = planes == 0 ? 0 : ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetHeightOfPlane")), pb, 1)
  res = w_bytes_new(row * h + crow * ch)
  out = WArrayMetaView.at(__wv_arr_ptr(res))$slots ## i64
  ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferLockBaseAddress")), pb, 1)
  i = 0
  while i < (planes == 0 ? 1 : 2)
    p = planes == 0 ? ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddress")), pb) : ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBaseAddressOfPlane")), pb, i)
    s = planes == 0 ? ffi_call_1(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRow")), pb) : ffi_call_2(__qm_sym(cv, wvalue_bits("CVPixelBufferGetBytesPerRowOfPlane")), pb, i)
    n = i == 0 ? row : crow
    rows = i == 0 ? h : ch
    y = 0
    while y < rows
      raw_memcpy(out, p + y * s, n)
      out += n
      y += 1
    i += 1
  ffi_call_i32_2(__qm_sym(cv, wvalue_bits("CVPixelBufferUnlockBaseAddress")), pb, 1)
  res

# Another reference to the same surface, released on its own.
fn w_media_surface_retain(sv) (i64) i64
  Tungsten.export!("w_media_surface_retain")
  pb = __media_handle_get(sv, 14, wvalue_bits("surface_retain"))
  ffi_call_1(__qm_sym(__qm_cv(), wvalue_bits("CVPixelBufferRetain")), pb)
  __wv_int(__media_handle_new(pb, 14))

fn w_media_surface_release(sv) (i64) i64
  Tungsten.export!("w_media_surface_release")
  pb = __media_handle_peek(sv, 14)
  if pb == 0
    return 1
  __media_handle_drop(sv, 14)
  ffi_call_1(__qm_sym(__qm_cv(), wvalue_bits("CVPixelBufferRelease")), pb)
  2

fn w_media_vtdec_info(hv, keyv) (i64, i64) i64
  Tungsten.export!("w_media_vtdec_info")
  d = __media_handle_get(hv, 12, wvalue_bits("vtdec_info"))
  k = stack_alloc(32)
  __qm_str_copy(keyv, k, 32)
  if strcmp(k, __qm_cstr(wvalue_bits("hw"))) == 0
    vt = __qm_vt()
    b_box = stack_alloc(8)
    raw_store_u64(b_box, 0, 0)
    prop = __qm_const_ptr(vt, wvalue_bits("kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder"))
    if prop != 0 && ffi_call_i32_4(__qm_sym(vt, wvalue_bits("VTSessionCopyProperty")), raw_load_i64(d, 8), prop, 0, b_box) == 0 && raw_load_i64(b_box, 0) != 0
      b = raw_load_i64(b_box, 0)
      on = (ffi_call_1(__qm_sym(__qm_cf(), wvalue_bits("CFBooleanGetValue")), b) & 0xFF) != 0 ? 2 : 1
      __qm_cfrelease(b)
      return on
    return 1
  if strcmp(k, __qm_cstr(wvalue_bits("decoded"))) == 0
    return __wv_int(raw_load_i64(d, 80))
  if strcmp(k, __qm_cstr(wvalue_bits("errors"))) == 0
    return __wv_int(raw_load_i64(d, 88))
  if strcmp(k, __qm_cstr(wvalue_bits("status"))) == 0
    return __wv_int(raw_load_i32(d, 76) ## i64)
  if strcmp(k, __qm_cstr(wvalue_bits("queued"))) == 0
    return __wv_int(raw_load_i32(d, 24) ## i64)
  __media_raise2(wvalue_bits("vtdec_info: unknown key "), k)

fn w_media_vtdec_reset(hv) (i64) i64
  Tungsten.export!("w_media_vtdec_reset")
  d = __media_handle_get(hv, 12, wvalue_bits("vtdec_reset"))
  ffi_call_i32_1(__qm_sym(__qm_vt(), wvalue_bits("VTDecompressionSessionWaitForAsynchronousFrames")), raw_load_i64(d, 8))
  pthread_mutex_lock(d + 96)
  fp_rel = __qm_sym(__qm_cv(), wvalue_bits("CVPixelBufferRelease"))
  qn = raw_load_i32(d, 24) ## i64
  qp = raw_load_i64(d, 16)
  i = 0
  while i < qn
    ffi_call_1(fp_rel, raw_load_i64(qp, i * 16 + 8))
    i += 1
  raw_store_u32(d, 24, 0)
  raw_store_u32(d, 40, 0)
  raw_store_u64(d, 56, 0x8000_0000_0000_0000)
  pthread_mutex_unlock(d + 96)
  2

fn w_media_vtdec_close(hv) (i64) i64
  Tungsten.export!("w_media_vtdec_close")
  d = __media_handle_peek(hv, 12)
  if d == 0
    return 1
  __media_handle_drop(hv, 12)
  __msys_vt_free(d)
  2

# SAud (128B):
#   [0] conv(ptr), [8..48] in ASBD(40B), [48..88] out ASBD(40B), [88] pkt(ptr),
#   [96] pkt_len(u32), [100] fed(i32), [104..120] AudioStreamPacketDescription(16B: mStartOffset i64 @104, mVariableFramesInPacket u32 @112, mDataByteSize u32 @116)
fn __msys_aud_cb(conv, np_p, bl_p, pd_pp, ref) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_p3_msys_aud_cb")
  gcw = w_gc_foreign_enter(0)
  r = __msys_aud_cb__cb_body(conv, np_p, bl_p, pd_pp, ref)
  w_gc_foreign_leave(gcw)
  r

fn __msys_aud_cb__cb_body(conv, np_p, bl_p, pd_pp, ref) (i64, i64, i64, i64, i64) i64
  a = ref
  if raw_load_i32(a, 100) != 0 || raw_load_i64(a, 88) == 0
    raw_store_u32(np_p, 0, 0)
    return 0x6E6F6D72 # 'nomr'
  plen = raw_load_u32(a, 96)
  raw_store_u32(bl_p, 0, 1)
  raw_store_u32(bl_p, 8, raw_load_u32(a, 8 + 28)) # in.mChannelsPerFrame
  raw_store_u32(bl_p, 12, plen)
  raw_store_u64(bl_p, 16, raw_load_u64(a, 88))
  if pd_pp != 0
    raw_store_u64(a, 104, 0)
    raw_store_u32(a, 112, 0)
    raw_store_u32(a, 116, plen)
    raw_store_u64(pd_pp, 0, (a + 104) ## u64)
  raw_store_u32(np_p, 0, 1)
  raw_store_u32(a, 100, 1)
  0

fn __msys_desc_len(p, len) (i64, i64) i64
  raw_store_u8(p, 0, (0x80 | ((len >> 21) & 0x7F)) ## u8)
  raw_store_u8(p, 1, (0x80 | ((len >> 14) & 0x7F)) ## u8)
  raw_store_u8(p, 2, (0x80 | ((len >> 7) & 0x7F)) ## u8)
  raw_store_u8(p, 3, (len & 0x7F) ## u8)
  4

fn __msys_esds(asc, n, out_len) (i64, i64, i64) i64
  dsi = 5 + n
  dcd = 18 + dsi
  sl = 6
  es = 8 + dcd + sl
  b = calloc(1, es)
  p = b
  raw_store_u8(p, 0, 3); p += 1
  p += __msys_desc_len(p, es - 5)
  p += 3
  raw_store_u8(p, 0, 4); p += 1
  p += __msys_desc_len(p, dcd - 5)
  raw_store_u8(p, 0, 0x40); raw_store_u8(p, 1, 0x15); p += 13
  raw_store_u8(p, 0, 5); p += 1
  p += __msys_desc_len(p, n)
  raw_memcpy(p, asc, n); p += n
  raw_store_u8(p, 0, 6); p += 1
  p += __msys_desc_len(p, 1)
  raw_store_u8(p, 0, 2); p += 1
  raw_store_u64(out_len, 0, (p - b) ## u64)
  b

fn __msys_fourcc(s) (i64) i64
  f = stack_alloc(4)
  raw_memset(f, 32, 4)
  i = 0
  while i < 4 && raw_load_u8(s, i) != 0
    raw_store_u8(f, i, raw_load_u8(s, i))
    i += 1
  ((__qm_get_be32(f, 0) ## u64) & 0xFFFF_FFFF) ## i64

fn w_media_atdec_new(fmtv, cookiev, optv) (i64, i64, i64) i64
  Tungsten.export!("w_media_atdec_new")
  __media_req_macos(wvalue_bits("w_media_atdec_new"))
  fs = stack_alloc(32)
  __qm_str_copy(fmtv, fs, 32)
  fid = __msys_fourcc(fs)
  cn_b = stack_alloc(8)
  cookie = __msys_bytes(cookiev, cn_b, wvalue_bits("atdec_new cookie"))
  cn = raw_load_i64(cn_b, 0)
  mpeg4 = (fid == 0x61616320 || fid == 0x61616368 || fid == 0x61616370 || fid == 0x75736163 || fid == 0x6161636C || fid == 0x61616365) ? 1 : 0
  en_b = stack_alloc(8)
  raw_store_u64(en_b, 0, 0)
  esds = (mpeg4 != 0 && cookie != 0 && cn > 0) ? __msys_esds(cookie, cn, en_b) : 0
  en = raw_load_i64(en_b, 0)
  in_f = stack_alloc(40)
  raw_memset(in_f, 0, 40)
  raw_store_f64(in_f, 0, __qm_num_or(__qm_arr_at(optv, 0), ~0.0, wvalue_bits("rate")))
  raw_store_u32(in_f, 8, fid ## u32)
  raw_store_u32(in_f, 20, __qm_int(__qm_arr_at(optv, 2), 0, wvalue_bits("frames_per_packet")) ## u32)
  raw_store_u32(in_f, 28, __qm_int(__qm_arr_at(optv, 1), 0, wvalue_bits("channels")) ## u32)
  info = esds != 0 ? esds : cookie
  info_n = esds != 0 ? en : cn
  at = __qm_at()
  if info != 0 && info_n > 0
    tmp_f = stack_alloc(40)
    raw_memcpy(tmp_f, in_f, 40)
    sz_b = stack_alloc(4)
    raw_store_u32(sz_b, 0, 40)
    if ffi_call_i32_5(__qm_sym(at, wvalue_bits("AudioFormatGetProperty")), 0x666D7469, info_n, info, sz_b, tmp_f) == 0 # 'fmti'
      raw_memcpy(in_f, tmp_f, 40)
    if mpeg4 != 0
      # AudioFormatInfo (56B on 64-bit: ASBD 40B @0, mMagicCookie ptr @40, mMagicCookieSize u32 @48)
      fi = stack_alloc(56)
      raw_memset(fi, 0, 56)
      raw_memcpy(fi, in_f, 40)
      raw_store_u64(fi, 40, info ## u64)
      raw_store_u32(fi, 48, info_n ## u32)
      lsz_b = stack_alloc(4)
      raw_store_u32(lsz_b, 0, 0)
      if ffi_call_i32_4(__qm_sym(at, wvalue_bits("AudioFormatGetPropertyInfo")), 0x666D6C73, 56, fi, lsz_b) == 0 # 'fmls'
        lsz = (raw_load_u32(lsz_b, 0) ## u64) ## i64
        if lsz >= 48
          items = malloc(lsz)
          if ffi_call_i32_5(__qm_sym(at, wvalue_bits("AudioFormatGetProperty")), 0x666D6C73, 56, fi, lsz_b, items) == 0 && ((raw_load_u32(lsz_b, 0) ## u64) ## i64) >= 48
            raw_memcpy(in_f, items, 40)
          free(items)
  sr = raw_load_f64(in_f, 0)
  ch = (raw_load_u32(in_f, 28) ## u64) ## i64
  if sr <= ~0.0 || ch == 0
    free(esds)
    __media_raise2(wvalue_bits("atdec_new: cannot determine stream format of "), fs)
  a = raw_calloc(1, 128)
  raw_memcpy(a + 8, in_f, 40)
  out_f = a + 48
  raw_store_f64(out_f, 0, sr)
  raw_store_u32(out_f, 8, 0x6C70636D)
  raw_store_u32(out_f, 12, 9)
  raw_store_u32(out_f, 16, (4 * ch) ## u32)
  raw_store_u32(out_f, 20, 1)
  raw_store_u32(out_f, 24, (4 * ch) ## u32)
  raw_store_u32(out_f, 28, ch ## u32)
  raw_store_u32(out_f, 32, 32)
  if ffi_call_i32_3(__qm_sym(at, wvalue_bits("AudioConverterNew")), a + 8, out_f, a) != 0 || raw_load_i64(a, 0) == 0
    free(esds)
    raw_free(a)
    __media_raise2(wvalue_bits("atdec_new: AudioConverterNew failed for "), fs)
  conv = raw_load_i64(a, 0)
  if esds != 0
    ffi_call_i32_4(__qm_sym(at, wvalue_bits("AudioConverterSetProperty")), conv, 0x646D6763, en, esds) # 'dmgc' kAudioConverterDecompressionMagicCookie
  free(esds)
  if ch == 6 || ch == 8
    lay = stack_alloc(32)
    raw_memset(lay, 0, 32)
    # kAudioChannelLayoutTag_WAVE_5_1_A = (185<<16)|6 = 0x00B90006; WAVE_7_1 = (188<<16)|8 = 0x00BC0008
    raw_store_u32(lay, 0, (ch == 6 ? 0x00B90006 : 0x00BC0008) ## u32)
    ffi_call_i32_4(__qm_sym(at, wvalue_bits("AudioConverterSetProperty")), conv, 0x61636F6C, 32, lay) # 'acol' kAudioConverterOutputChannelLayout
  __wv_int(__media_handle_new(a, 13))

fn w_media_atdec_decode(hv, pktv, outv) (i64, i64, i64) i64
  Tungsten.export!("w_media_atdec_decode")
  a = __media_handle_get(hv, 13, wvalue_bits("atdec_decode"))
  nb = stack_alloc(8)
  pkt = __msys_bytes(pktv, nb, wvalue_bits("atdec_decode packet"))
  n = raw_load_i64(nb, 0)
  cap_b = stack_alloc(8)
  out_p = __msys_typed(outv, -32, cap_b, wvalue_bits("atdec_decode out"))
  cap = raw_load_i64(cap_b, 0)
  ch = (raw_load_u32(a, 48 + 28) ## u64) ## i64
  raw_store_u64(a, 88, pkt ## u64)
  raw_store_u32(a, 96, n ## u32)
  raw_store_u32(a, 100, 0)
  total = 0
  room = cap / ch
  bl = stack_alloc(24)
  fr_b = stack_alloc(4)
  fp_fill = __qm_sym(__qm_at(), wvalue_bits("AudioConverterFillComplexBuffer"))
  cb = __p3_fp_aud_cb()
  conv = raw_load_i64(a, 0)
  while room > 0
    raw_store_u32(bl, 0, 1)
    raw_store_u32(bl, 8, ch ## u32)
    raw_store_u32(bl, 12, (room * ch * 4) ## u32)
    raw_store_u64(bl, 16, (out_p + total * ch * 4) ## u64)
    raw_store_u32(fr_b, 0, room ## u32)
    os = ffi_call_i32_6(fp_fill, conv, cb, a, fr_b, bl, 0)
    frames = (raw_load_u32(fr_b, 0) ## u64) ## i64
    total += frames
    prev_room = room
    room -= frames
    if ((os ## u64) & 0xFFFF_FFFF) == 0x6E6F6D72 || frames == 0
      break
    if os != 0
      raw_store_u64(a, 88, 0)
      w_raise(wvalue_bits("atdec_decode: AudioConverterFillComplexBuffer failed"))
    if raw_load_i32(a, 100) != 0 && frames < prev_room
      break
  raw_store_u64(a, 88, 0)
  __wv_int(total)

fn w_media_atdec_info(hv, keyv) (i64, i64) i64
  Tungsten.export!("w_media_atdec_info")
  a = __media_handle_get(hv, 13, wvalue_bits("atdec_info"))
  k = stack_alloc(32)
  __qm_str_copy(keyv, k, 32)
  if strcmp(k, __qm_cstr(wvalue_bits("rate"))) == 0
    return __wv_int(raw_load_f64(a, 48) ## i64)
  if strcmp(k, __qm_cstr(wvalue_bits("channels"))) == 0
    return __wv_int((raw_load_u32(a, 48 + 28) ## u64) ## i64)
  if strcmp(k, __qm_cstr(wvalue_bits("frames_per_packet"))) == 0
    return __wv_int((raw_load_u32(a, 8 + 20) ## u64) ## i64)
  if strcmp(k, __qm_cstr(wvalue_bits("format"))) == 0
    return __qm_fourcc_wv((raw_load_u32(a, 8 + 8) ## u64) ## i64)
  __media_raise2(wvalue_bits("atdec_info: unknown key "), k)

fn w_media_atdec_reset(hv) (i64) i64
  Tungsten.export!("w_media_atdec_reset")
  a = __media_handle_get(hv, 13, wvalue_bits("atdec_reset"))
  ffi_call_i32_1(__qm_sym(__qm_at(), wvalue_bits("AudioConverterReset")), raw_load_i64(a, 0))
  2

fn w_media_atdec_close(hv) (i64) i64
  Tungsten.export!("w_media_atdec_close")
  a = __media_handle_peek(hv, 13)
  if a == 0
    return 1
  __media_handle_drop(hv, 13)
  ffi_call_i32_1(__qm_sym(__qm_at(), wvalue_bits("AudioConverterDispose")), raw_load_i64(a, 0))
  raw_free(a)
  2
