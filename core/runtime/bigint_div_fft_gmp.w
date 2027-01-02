# ============================================================================
# Source section: bigint_fft.w
# ============================================================================

# Native Tungsten BigInt FFT/NTT & Schönhage–Strassen Multiplication Runtime
# Replaces runtime/runtime_bigint_fft.c with zero C wrapper overhead.
#
# Optional workspace layout (16384 bytes, zero-initialized on first use):
#   +0:         w_ssa_ws (u64 ptr)
#   +8:         w_ssa_ws_cap (u64 limbs)
#   +16..+24:   w_ntt_workspace[0..1] (2 * u64 ptr)
#   +32..+40:   w_ntt_workspace_cap[0..1] (2 * i64)
#   +48..+312:  w_ntt_plan_cache[0..32] (33 * u64 ptr; WNTTPlan = 40B: +0 len, +8 half, +16 ninv, +24 tw_fwd, +32 tw_inv)
#   +320:       bz_ws (u64 ptr)
#   +328:       bz_ws_cap (u64 limbs)
#   +336:       bn_sqrt_ws (u64 ptr)
#   +344:       bn_sqrt_ws_cap (u64 limbs)
#   +352:       gcd_ws (u64 ptr)
#   +360:       gcd_ws_cap (u64 limbs)
#   +368:       bn_div_recip_cache_mru (i64)
#   +376..+535: bn_div_recip_caches[0..1] (2 * 80B)
#   +600:       w_mod1_plan_next (u64)
#   +608..+8895: w_mod1_plans[0..1] (2 * 4144B)
#   +8896..+8927: exact division buffer, capacity, width, reuse count
#   +8928..+8943: wide divisor count and replacement cursor
#   +8944..+8975: reuse counts for up to 32 wide divisors
#   +8976..+9159: div_preinv (184B BnDivPreinvCache)
#   +9216..+16383: temporary division scratch

fn __bi_tls_slot(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @__w_rt_bigint_cache)
      %r = ptrtoint ptr %p to i64
      ret i64 %r
  IR

fn __bi_state_slot(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__w_rt_bigint_state to i64
      ret i64 %r
  IR

fn __bi_tls(dummy) (i64) i64
  Tungsten.alwaysinline!
  __bi_workspace(__bi_pool())

fn __bi_workspace(pool) (i64) i64
  Tungsten.alwaysinline!
  p = raw_load_u64(pool, 32)
  if p != 0
    return p
  __bi_init_storage(pool + 32, 16384)

fn __bi_existing_workspace() i64
  Tungsten.alwaysinline!
  pool = raw_load_u64(__bi_tls_slot(0), 0)
  if pool == 0
    return 0
  raw_load_u64(pool, 32)

fn __bi_state(dummy) (i64) i64
  Tungsten.alwaysinline!
  slot = __bi_state_slot(dummy)
  p = raw_atomic_load_u64(slot)
  if p != 0
    return p
  mem = raw_calloc(1, 2048)
  i = 0
  while i < 256
    raw_store_u16(mem, 64 + i * 2, __bdiv_seed9(256 + i))
    i += 1
  # Precompute F_0..F_93 at mem + 576 (94 * 8 = 752B)
  raw_store_u64(mem, 576, 0)
  raw_store_u64(mem, 584, 1)
  fi = 2
  while fi < 94
    fval = raw_load_u64(mem, 576 + (fi - 1) * 8) + raw_load_u64(mem, 576 + (fi - 2) * 8)
    raw_store_u64(mem, 576 + fi * 8, fval)
    fi += 1
  if raw_atomic_cas_u64(slot, 0, mem) == 0
    raw_free(mem)
    return raw_atomic_load_u64(slot)
  mem

# Goldilocks prime P = 2^64 - 2^32 + 1 = 0xFFFFFFFF00000001 = -4294967295 (signed i64)
# GOLD_EP = 2^32 - 1 = 4294967295
fn __fft_gold_mul(a, b) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %a128 = zext i64 %a to i128
      %b128 = zext i64 %b to i128
      %prod = mul nuw i128 %a128, %b128
      %lo = trunc i128 %prod to i64
      %hi128 = lshr i128 %prod, 64
      %hi = trunc i128 %hi128 to i64
      %hihi = lshr i64 %hi, 32
      %hilo = and i64 %hi, 4294967295
      %t0.raw = sub i64 %lo, %hihi
      %u0 = icmp ult i64 %lo, %hihi
      %t0.adj = sub i64 %t0.raw, 4294967295
      %t0 = select i1 %u0, i64 %t0.adj, i64 %t0.raw
      %hl32 = shl i64 %hilo, 32
      %t1 = sub i64 %hl32, %hilo
      %res.raw = add i64 %t0, %t1
      %ov = icmp ult i64 %res.raw, %t0
      %res.adj = add i64 %res.raw, 4294967295
      %res1 = select i1 %ov, i64 %res.adj, i64 %res.raw
      %ge = icmp uge i64 %res1, -4294967295
      %res2 = sub i64 %res1, -4294967295
      %res = select i1 %ge, i64 %res2, i64 %res1
      ret i64 %res
  IR

fn __fft_gold_add(a, b) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r0 = add i64 %a, %b
      %ov = icmp ult i64 %r0, %a
      %r0.adj = add i64 %r0, 4294967295
      %r1 = select i1 %ov, i64 %r0.adj, i64 %r0
      %ge = icmp uge i64 %r1, -4294967295
      %r2 = sub i64 %r1, -4294967295
      %r = select i1 %ge, i64 %r2, i64 %r1
      ret i64 %r
  IR

fn __fft_gold_sub(a, b) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r0 = sub i64 %a, %b
      %lt = icmp ult i64 %a, %b
      %r1 = add i64 %r0, -4294967295
      %r = select i1 %lt, i64 %r1, i64 %r0
      ret i64 %r
  IR

# The NTT packer tests widths 8..24. The squared digit fits in
# 48 bits, but its product with the coefficient count needs i128.
fn __fft_choose_b_ok(ncoef, bbits) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %one = shl i64 1, %bbits
      %m = sub i64 %one, 1
      %sq64 = mul nuw i64 %m, %m
      %sq = zext i64 %sq64 to i128
      %n128 = zext i64 %ncoef to i128
      %mx = mul nuw i128 %n128, %sq
      %p128 = zext i64 -4294967295 to i128
      %ok = icmp ult i128 %mx, %p128
      %r = zext i1 %ok to i64
      ret i64 %r
  IR

fn __fft_f64_pow_bits(bb, eb) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %base = bitcast i64 %bb to double
      %exp = bitcast i64 %eb to double
      %r = call double @pow(double %base, double %exp)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __fft_i64_to_f64_u_bits(x) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = uitofp i64 %x to double
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __fft_f64_pow(base, exp) (f64 f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__fft_f64_pow_bits(raw_f64_to_bits(base) ## i64, raw_f64_to_bits(exp) ## i64) ## u64)

fn __fft_i64_to_f64_u(x) (i64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__fft_i64_to_f64_u_bits(x) ## u64)

fn __fft_ssa_fwd_range_task_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__w_fft_ssa_fwd_range_task to i64
      ret i64 %r
  IR

fn __fft_ssa_point_task_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__w_fft_ssa_point_task to i64
      ret i64 %r
  IR

fn __fft_ssa_inv_range_task_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__w_fft_ssa_inv_range_task to i64
      ret i64 %r
  IR

fn __fft_ssa_fwd_range_worker_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__w_fft_ssa_fwd_range_worker to i64
      ret i64 %r
  IR

fn __fft_ssa_fwd_worker_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__w_fft_ssa_fwd_worker to i64
      ret i64 %r
  IR

fn __fft_ssa_point_worker_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__w_fft_ssa_point_worker to i64
      ret i64 %r
  IR

fn __fft_ssa_inv_range_worker_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__w_fft_ssa_inv_range_worker to i64
      ret i64 %r
  IR

-> __fft_gold_pow(base, e) (i64 i64) i64
  r = 1
  b = base
  ex = e
  while ex != 0
    if (ex & 1) != 0
      r = __fft_gold_mul(r, b)
    b = __fft_gold_mul(b, b)
    ex = __rt_lshr64(ex, 1)
  r

-> __fft_ntt_ws_buf(slot, length) (i64 i64) i64
  tls = __bi_tls(0)
  cap_off = 32 + slot * 8
  ptr_off = 16 + slot * 8
  cur_cap = raw_load_u64(tls, cap_off)
  cur_ptr = raw_load_u64(tls, ptr_off)
  if cur_cap < length
    nxt = raw_realloc(cur_ptr, length * 8)
    if nxt == 0
      __alg_die("out of memory allocating NTT workspace")
    raw_store_u64(tls, ptr_off, nxt)
    raw_store_u64(tls, cap_off, length)
    cur_ptr = nxt
  raw_memset(cur_ptr, 0, length * 8)
  cur_ptr

-> __fft_ntt_choose_b(n) (i64) i64
  # ceil(64*n/b) * (2^b - 1)^2 < P iff
  # n <= floor(b * floor((P-1)/(2^b - 1)^2) / 64).
  # Skip the divisions for the common widths, preserving the exact
  # strict bound at the Goldilocks prime P = 2^64 - 2^32 + 1.
  return 24 if n <= 24576
  return 23 if n <= 94208
  return 22 if n <= 360448
  return 21 if n <= 1376256
  bits = n * 64
  bbits = 20
  while bbits >= 8
    ncoef = (bits + bbits - 1) / bbits
    if __fft_choose_b_ok(ncoef, bbits) != 0
      return bbits
    bbits -= 1
  8

-> __fft_ntt_choose_klog(ncoef) (i64) i64
  need = 2 * ncoef
  klog = 1
  while ((1 ## i64) << klog) < need
    klog += 1
  klog

-> __fft_ntt_pack(a, n, fa, ncoef, bbits) (i64 i64 i64 i64 i64) i64
  mask = bbits >= 64 ? -1 : (((1 ## i64) << bbits) - 1)
  bitpos = 0
  j = 0
  while j < ncoef
    limb = bitpos >> 6
    sh = bitpos & 63
    window = 0
    if sh == 0
      window = raw_load_u64(a, limb * 8) & mask
    else
      lowbits = 64 - sh
      lowpart = __rt_lshr64(raw_load_u64(a, limb * 8), sh)
      hipart = 0
      if limb + 1 < n
        hipart = raw_load_u64(a, (limb + 1) * 8) << lowbits
      window = (lowpart | hipart) & mask
    raw_store_u64(fa, j * 8, window)
    bitpos += bbits
    j += 1
  0

-> __fft_ntt_recompose(fc, nc, out, outlen, bbits) (i64 i64 i64 i64 i64) i64
  raw_memset(out, 0, outlen * 8)
  bitpos = 0
  k = 0
  while k < nc
    val = raw_load_u64(fc, k * 8)
    limb = bitpos >> 6
    sh = bitpos & 63
    lo = val << sh
    oc = raw_load_u64(out, limb * 8)
    ns = oc + lo
    raw_store_u64(out, limb * 8, ns)
    cc = __rt_ult64(ns, oc)
    pp2 = limb + 1
    while cc != 0
      oc2 = raw_load_u64(out, pp2 * 8)
      ns2 = oc2 + cc
      raw_store_u64(out, pp2 * 8, ns2)
      cc = __rt_ult64(ns2, oc2)
      pp2 += 1
    if sh > 0
      hi = __rt_lshr64(val, 64 - sh) & (((1 ## i64) << sh) - 1)
      oc3 = raw_load_u64(out, (limb + 1) * 8)
      ns3 = oc3 + hi
      raw_store_u64(out, (limb + 1) * 8, ns3)
      cc2 = __rt_ult64(ns3, oc3)
      pp3 = limb + 2
      while cc2 != 0
        oc4 = raw_load_u64(out, pp3 * 8)
        ns4 = oc4 + cc2
        raw_store_u64(out, pp3 * 8, ns4)
        cc2 = __rt_ult64(ns4, oc4)
        pp3 += 1
    bitpos += bbits
    k += 1
  0

-> __fft_ntt_build_tw(tw, half, rt) (i64 i64 i64) i64
  raw_store_u64(tw, 0, 1)
  j = 1
  while j < half
    raw_store_u64(tw, j * 8, __fft_gold_mul(raw_load_u64(tw, (j - 1) * 8), rt))
    j += 1
  0

# WNTTPlan (40B): +0 length, +8 half, +16 ninv, +24 tw_forward, +32 tw_inverse
-> __fft_ntt_plan_for_klog(klog) (i64) i64
  if klog < 1 || klog > 32
    __alg_die("unsupported NTT length")
  tls = __bi_tls(0)
  plan_off = 48 + klog * 8
  plan = raw_load_u64(tls, plan_off)
  if plan != 0
    return plan
  plan = raw_calloc(1, 40)
  if plan == 0
    __alg_die("out of memory allocating NTT plan")
  length = (1 ## i64) << klog
  half = length >> 1
  tw_fwd = raw_malloc(half * 8)
  tw_inv = raw_malloc(half * 8)
  if tw_fwd == 0 || tw_inv == 0
    __alg_die("out of memory allocating NTT twiddles")
  raw_store_u64(plan, 0, length)
  raw_store_u64(plan, 8, half)
  raw_store_u64(plan, 24, tw_fwd)
  raw_store_u64(plan, 32, tw_inv)
  exp = (4294967295 ## i64) << (32 - klog)
  pm2 = -4294967297 # GOLD_P - 2 = 0xFFFFFFFEFFFFFFFF
  wn = __fft_gold_pow(7, exp)
  winv = __fft_gold_pow(wn, pm2)
  raw_store_u64(plan, 16, __fft_gold_pow(length, pm2))
  __fft_ntt_build_tw(tw_fwd, half, wn)
  __fft_ntt_build_tw(tw_inv, half, winv)
  raw_store_u64(tls, plan_off, plan)
  plan

-> __fft_ntt_dif(v, length, tw) (i64 i64 i64) i64
  len = length
  while len >= 2
    half = len >> 1
    stride = length / len
    i = 0
    while i < length
      base = v + i * 8
      tidx = 0
      j = 0
      while j < half
        u = raw_load_u64(base, j * 8)
        x = raw_load_u64(base, (j + half) * 8)
        raw_store_u64(base, j * 8, __fft_gold_add(u, x))
        raw_store_u64(base, (j + half) * 8, __fft_gold_mul(__fft_gold_sub(u, x), raw_load_u64(tw, tidx * 8)))
        tidx += stride
        j += 1
      i += len
    len = len >> 1
  0

-> __fft_ntt_dit(v, length, tw) (i64 i64 i64) i64
  len = 2
  while len <= length
    half = len >> 1
    stride = length / len
    i = 0
    while i < length
      base = v + i * 8
      tidx = 0
      j = 0
      while j < half
        t = __fft_gold_mul(raw_load_u64(base, (j + half) * 8), raw_load_u64(tw, tidx * 8))
        u = raw_load_u64(base, j * 8)
        raw_store_u64(base, j * 8, __fft_gold_add(u, t))
        raw_store_u64(base, (j + half) * 8, __fft_gold_sub(u, t))
        tidx += stride
        j += 1
      i += len
    len = len << 1
  0

-> __fft_bn_ntt_mul(out, a, b, n) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_ntt_mul", "void(ptr,ptr,ptr,i32)")
  bbits = __fft_ntt_choose_b(n)
  ncoef = (n * 64 + bbits - 1) / bbits
  klog = __fft_ntt_choose_klog(ncoef)
  plan = __fft_ntt_plan_for_klog(klog)
  length = raw_load_u64(plan, 0)
  ninv = raw_load_u64(plan, 16)
  tw_fwd = raw_load_u64(plan, 24)
  tw_inv = raw_load_u64(plan, 32)
  fa = __fft_ntt_ws_buf(0, length)
  fb = __fft_ntt_ws_buf(1, length)
  __fft_ntt_pack(a, n, fa, ncoef, bbits)
  __fft_ntt_pack(b, n, fb, ncoef, bbits)
  __fft_ntt_dif(fa, length, tw_fwd)
  __fft_ntt_dif(fb, length, tw_fwd)
  k = 0
  while k < length
    raw_store_u64(fa, k * 8, __fft_gold_mul(__fft_gold_mul(raw_load_u64(fa, k * 8), raw_load_u64(fb, k * 8)), ninv))
    k += 1
  __fft_ntt_dit(fa, length, tw_inv)
  __fft_ntt_recompose(fa, 2 * ncoef, out, n + n + 2, bbits)
  0

-> __fft_bn_ntt_sqr(out, a, n) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_ntt_sqr", "void(ptr,ptr,i32)")
  bbits = __fft_ntt_choose_b(n)
  ncoef = (n * 64 + bbits - 1) / bbits
  klog = __fft_ntt_choose_klog(ncoef)
  plan = __fft_ntt_plan_for_klog(klog)
  length = raw_load_u64(plan, 0)
  ninv = raw_load_u64(plan, 16)
  tw_fwd = raw_load_u64(plan, 24)
  tw_inv = raw_load_u64(plan, 32)
  fa = __fft_ntt_ws_buf(0, length)
  __fft_ntt_pack(a, n, fa, ncoef, bbits)
  __fft_ntt_dif(fa, length, tw_fwd)
  k = 0
  while k < length
    fk = raw_load_u64(fa, k * 8)
    raw_store_u64(fa, k * 8, __fft_gold_mul(__fft_gold_mul(fk, fk), ninv))
    k += 1
  __fft_ntt_dit(fa, length, tw_inv)
  __fft_ntt_recompose(fa, 2 * ncoef, out, n + n + 2, bbits)
  0

# ---- Schönhage–Strassen (Fermat ring Z/(2^K + 1)) ----

-> __fft_ssa_ws_get(limbs) (i64) i64
  tls = __bi_tls(0)
  cap = raw_load_u64(tls, 8)
  ws = raw_load_u64(tls, 0)
  if __rt_ult64(cap, limbs) != 0
    if ws != 0
      raw_free(ws)
    ncap = limbs + (limbs >> 2) + 64
    ws = raw_malloc(ncap * 8)
    raw_store_u64(tls, 0, ws)
    raw_store_u64(tls, 8, ws != 0 ? ncap : 0)
  ws

-> __fft_ssa_fix(e, m, c) (i64 i64 i64) i64
  raw_store_u64(e, m * 8, 0)
  if c > 0
    bw = c
    i = 0
    while i < m && bw != 0
      old = raw_load_u64(e, i * 8)
      raw_store_u64(e, i * 8, old - bw)
      bw = __rt_ult64(old, bw)
      i += 1
    if bw != 0
      cy = 1
      i = 0
      while i < m && cy != 0
        nv = raw_load_u64(e, i * 8) + 1
        raw_store_u64(e, i * 8, nv)
        cy = nv == 0 ? 1 : 0
        i += 1
      if cy != 0
        raw_store_u64(e, m * 8, 1)
  elsif c < 0
    cy = 0 - c
    i = 0
    while i < m && cy != 0
      old = raw_load_u64(e, i * 8)
      nv = old + cy
      raw_store_u64(e, i * 8, nv)
      cy = __rt_ult64(nv, old)
      i += 1
    if cy != 0
      z = 0
      while z < m && raw_load_u64(e, z * 8) == 0
        z += 1
      if z == m
        raw_store_u64(e, m * 8, 1)
      else
        bw = 1
        i = 0
        while i < m && bw != 0
          old = raw_load_u64(e, i * 8)
          raw_store_u64(e, i * 8, old - 1)
          bw = old == 0 ? 1 : 0
          i += 1
  0

-> __fft_ssa_sub(r, a, b, m) (i64 i64 i64 i64) i64
  at = raw_load_u64(a, m * 8)
  bt = raw_load_u64(b, m * 8)
  bo = (ccall_nobox("w_rt_bn_sub_n", r ## i64, a ## i64, b ## i64, m ## i64) ## i64) + 0
  __fft_ssa_fix(r, m, at - bt - bo)

on arm64
  fn __fft_ssa_addsub_core(u, dout, v, m) (i64 i64 i64 i64) i64
    asm <<~ASM
      mov x16, xzr
      mov x17, xzr
      cmp w3, #4
      b.lt 2f
    1:
      ldp x4, x5, [x0]
      ldp x6, x7, [x0, #16]
      ldp x8, x9, [x2], #32
      ldp x10, x11, [x2, #-16]
      cmp x16, #1
      adcs x12, x4, x8
      adcs x13, x5, x9
      adcs x14, x6, x10
      adcs x15, x7, x11
      cset x16, cs
      cmp xzr, x17
      sbcs x4, x4, x8
      sbcs x5, x5, x9
      sbcs x6, x6, x10
      sbcs x7, x7, x11
      cset x17, cc
      stp x12, x13, [x0], #32
      stp x14, x15, [x0, #-16]
      stp x4, x5, [x1], #32
      stp x6, x7, [x1, #-16]
      sub w3, w3, #4
      cmp w3, #4
      b.ge 1b
    2:
      cbz w3, 4f
    3:
      ldr x4, [x0]
      ldr x8, [x2], #8
      cmp x16, #1
      adcs x12, x4, x8
      cset x16, cs
      cmp xzr, x17
      sbcs x4, x4, x8
      cset x17, cc
      str x12, [x0], #8
      str x4, [x1], #8
      subs w3, w3, #1
      b.ne 3b
    4:
      orr x0, x16, x17, lsl #1
      ret
    ASM

on x86_64
  -> __fft_ssa_addsub_core(u, dout, v, m) (i64 i64 i64 i64) i64
    cy = 0
    bw = 0
    i = 0
    while i < m
      uv = raw_load_u64(u, i * 8)
      vv = raw_load_u64(v, i * 8)
      s0 = uv + vv
      c1 = __rt_ult64(s0, uv)
      s1 = s0 + cy
      c2 = __rt_ult64(s1, s0)
      raw_store_u64(u, i * 8, s1)
      cy = c1 | c2
      t = uv - vv
      b1 = __rt_ult64(uv, vv)
      d = t - bw
      b2 = __rt_ult64(t, bw)
      raw_store_u64(dout, i * 8, d)
      bw = b1 | b2
      i += 1
    cy | (bw << 1)

-> __fft_ssa_addsub(u, dout, v, m) (i64 i64 i64 i64) i64
  ut = raw_load_u64(u, m * 8)
  vt = raw_load_u64(v, m * 8)
  flags = __fft_ssa_addsub_core(u, dout, v, m)
  cy = flags & 1
  bw = __rt_lshr64(flags, 1)
  __fft_ssa_fix(u, m, cy + ut + vt)
  __fft_ssa_fix(dout, m, ut - vt - bw)

-> __fft_ssa_neg(e, m) (i64 i64) i64
  if raw_load_u64(e, m * 8) != 0
    raw_store_u64(e, m * 8, 0)
    raw_store_u64(e, 0, 1)
    return 0
  z = 0
  while z < m && raw_load_u64(e, z * 8) == 0
    z += 1
  if z == m
    return 0
  i = 0
  while i < m
    raw_store_u64(e, i * 8, raw_load_u64(e, i * 8) ^ -1)
    i += 1
  __fft_ssa_fix(e, m, -2)

-> __fft_ssa_shl(r, x, s_in, m, kbits) (i64 i64 i64 i64 i64) i64
  neg = 0
  s = s_in
  if __rt_ule64(kbits, s) != 0
    s -= kbits
    neg = 1
  if s == 0
    raw_memcpy(r, x, (m + 1) * 8)
    if neg != 0
      __fft_ssa_neg(r, m)
    return 0
  q = __rt_lshr64(s, 6)
  rb = s & 63
  # In Z/(2^K + 1), subtract the part shifted across bit K.
  # The source and destination are separate transform buffers. Split
  # at the wrap so both streams can use the ordinary limb funnel.
  part = m - q
  high = 0 ## i64
  wrapped = x + part * 8
  if rb == 0
    raw_memcpy(r + q * 8, x, part * 8)
  else
    __bi_funnel(r, wrapped - 8, q, rb)
    wrapped = r
    high = __rt_lshr64(raw_load_u64(x, (m - 1) * 8), 64 - rb)
    raw_store_u64(r, q * 8, raw_load_u64(x, 0) << rb)
    __bi_funnel(r + (q + 1) * 8, x, part - 1, rb)

  # The bottom q limbs of the positive term are zero. Negate the
  # wrapped low limbs and take the borrow into the boundary word.
  j = 0
  while j < q && raw_load_u64(wrapped, j * 8) == 0
    raw_store_u64(r, j * 8, 0)
    j += 1
  if j < q
    raw_store_u64(r, j * 8, 0 - raw_load_u64(wrapped, j * 8))
    high += 1
    j += 1
    while j < q
      raw_store_u64(r, j * 8, raw_load_u64(wrapped, j * 8) ^ -1)
      j += 1
  # The canonical extra bit represents -1. The high bits plus
  # borrow are at most 2^rb and rb is strictly less than 64.
  if raw_load_u64(x, m * 8) != 0
    high += (1 ## i64) << rb
  while j < m && high != 0
    old = raw_load_u64(r, j * 8)
    raw_store_u64(r, j * 8, old - high)
    high = __rt_ult64(old, high)
    j += 1
  __fft_ssa_fix(r, m, 0 - high)
  if neg != 0
    __fft_ssa_neg(r, m)
  0

-> __fft_ssa_shl_half(r, x, th, m, kbits, t3) (i64 i64 i64 i64 i64 i64) i64
  twok = 2 * kbits
  if (th & 1) == 0
    return __fft_ssa_shl(r, x, __rt_urem64(__rt_lshr64(th, 1), twok), m, kbits)
  hb = __rt_lshr64(th, 1)
  qtr = __rt_lshr64(kbits, 2)
  __fft_ssa_shl(r, x, __rt_urem64(hb + 3 * qtr, twok), m, kbits)
  __fft_ssa_shl(t3, x, __rt_urem64(hb + qtr, twok), m, kbits)
  __fft_ssa_sub(r, r, t3, m)

-> __fft_ssa_pointwise(dst, a, b, m, prod, tsave) (i64 i64 i64 i64 i64 i64) i64
  at = raw_load_u64(a, m * 8)
  bt = b != 0 ? raw_load_u64(b, m * 8) : at
  blo = b != 0 ? b : a
  an = m
  while an > 0 && raw_load_u64(a, (an - 1) * 8) == 0
    an -= 1
  bl2 = m
  while bl2 > 0 && raw_load_u64(blo, (bl2 - 1) * 8) == 0
    bl2 -= 1
  if at != 0 || bt != 0
    raw_memcpy(tsave, a, m * 8)
  plen = 0
  if an > 0 && bl2 > 0
    if b != 0
      ccall_nobox("w_rt_bigint_mul_dispatch", prod ## i64, a ## i64, an ## i64, blo ## i64, bl2 ## i64)
      plen = an + bl2
    else
      ccall_nobox("w_rt_bigint_sqr_dispatch", prod ## i64, a ## i64, an ## i64)
      plen = 2 * an
  if plen < 2 * m
    raw_memset(prod + plen * 8, 0, (2 * m - plen) * 8)
  bkeep = b != 0 ? blo : tsave
  raw_memcpy(dst, prod, m * 8)
  bo = (ccall_nobox("w_rt_bn_sub_n", dst ## i64, dst ## i64, (prod + m * 8) ## i64, m ## i64) ## i64) + 0
  c = 0 - bo
  if at != 0
    b2 = (ccall_nobox("w_rt_bn_sub_n", dst ## i64, dst ## i64, bkeep ## i64, m ## i64) ## i64) + 0
    c -= b2
  if bt != 0
    b3 = (ccall_nobox("w_rt_bn_sub_n", dst ## i64, dst ## i64, tsave ## i64, m ## i64) ## i64) + 0
    c -= b3
  if at != 0 && bt != 0
    c -= 1
  __fft_ssa_fix(dst, m, c)

-> __fft_ssa_ceil_log2(v) (i64) i64
  k = 0
  while ((1 ## i64) << k) < v
    k += 1
  k

-> __fft_ssa_mul_est(m) (f64) f64
  if m <= (48.0 ## f64)
    return (0.35 ## f64) * m * m
  (0.35 ## f64) * (48.0 ## f64) * (48.0 ## f64) * __fft_f64_pow(m / (48.0 ## f64), (1.585 ## f64))

# Writes (best_w, best_L, best_K) into out_params[0..2] (3 * i64 = 24B), returns cost (f64)
fn __fft_ssa_choose(na, nb, out_params) (i64 i64 i64) f64
  best_w = 0
  best_l = 0
  best_k = 0
  best_cost = (1.0e30 ## f64)
  w = 2
  while w <= 256
    pa = (na + w - 1) / w
    pb = (nb + w - 1) / w
    need = pa + pb
    if need >= 8
      k = __fft_ssa_ceil_log2(need)
      len_l = (1 ## i64) << k
      # The transform needs a power-of-two length, but the pieces
      # need only be whole limbs. Minimize the width for this length.
      # Separate rounding of both operands matters for unequal sizes.
      low = (na + nb + len_l - 1) / len_l
      fit = w
      while low < fit
        mid = (low + fit) >> 1
        if (na + mid - 1) / mid + (nb + mid - 1) / mid <= len_l
          fit = mid
        else
          low = mid + 1
      fam = 0
      while fam < 2
        granv = fam != 0 ? (len_l >> 2) : (len_l >> 1)
        if granv < 64
          granv = 64
        kb = ((128 * fit + k + 2 + granv - 1) / granv) * granv
        md = __fft_i64_to_f64_u(kb >> 6)
        fl = __fft_i64_to_f64_u(len_l)
        fk = __fft_i64_to_f64_u(k)
        cost = (3.0 ## f64) * (fl * (0.5 ## f64)) * fk * (md + (1.0 ## f64)) * (0.7 ## f64) + fl * __fft_ssa_mul_est(md) + (3.0 ## f64) * fl * (md + (1.0 ## f64)) * (0.5 ## f64)
        if (__rt_udiv64(4 * kb, len_l) & 1) != 0
          cost = cost + (3.0 ## f64) * (fl * (0.25 ## f64)) * (2.0 ## f64) * (md + (1.0 ## f64)) * (0.7 ## f64)
        if fam != 0 && len_l >= 2048
          cost = cost * (1.10 ## f64)
        cost = cost * (1.6 ## f64)
        if best_w == 0 || cost < best_cost
          best_w = fit
          best_l = len_l
          best_k = kb
          best_cost = cost
        fam += 1
    w *= 2
  raw_store_u64(out_params, 0, best_w)
  raw_store_u64(out_params, 8, best_l)
  raw_store_u64(out_params, 16, best_k)
  best_cost

-> __fft_ntt_cost_est(n) (i64) f64
  bbits = __fft_ntt_choose_b(n)
  ncoef = (n * 64 + bbits - 1) / bbits
  k0 = __fft_ssa_ceil_log2(2 * ncoef)
  l0 = (1 ## i64) << k0
  fl0 = __fft_i64_to_f64_u(l0)
  ((3.0 ## f64) * (fl0 * (0.5 ## f64)) * __fft_i64_to_f64_u(k0) + fl0) * (4.8 ## f64)

# BN_TOP_TOOM=0, BN_TOP_SSA=1, BN_TOP_NTT=2
# BN_SSA_THRESHOLD=2048, BN_NTT_THRESHOLD=2048, BN_PAR_TOOM_LIMIT=16384
-> __fft_bn_top_choice(na, nb, square) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_top_choice", "i32(i32,i32,i32)")
  na32 = __rt_sext32(na)
  nb32 = __rt_sext32(nb)
  sq = __rt_sext32(square) != 0
  n = na32 > nb32 ? na32 : nb32
  if n < 16384
    # The parallel Karatsuba split carries balanced inputs up to
    # the transform crossover. Keep short operands on that ladder.
    on macos && arm64
      if n > 7168 && na32 >= 4096 && nb32 >= 4096 && __fft_ssa_pool_enabled(0) != 0
        return 1
    return 0
  toom = (sq ? (5.0 ## f64) : (6.7 ## f64)) * __fft_f64_pow(__fft_i64_to_f64_u(n), (1.403677461 ## f64))
  params = stack_alloc(24)
  ssa = __fft_ssa_choose(na32, nb32, params)
  sw = raw_load_u64(params, 0)
  if sw == 0
    ssa = (1.0e30 ## f64)
  elsif sq
    ssa = ssa * (sw <= 8 ? (0.92 ## f64) : (0.66 ## f64))
  elsif sw <= 8
    ssa = ssa * (1.45 ## f64)
  ntt = __fft_ntt_cost_est(n) * (sq ? (1.15 ## f64) : (1.65 ## f64))
  if ssa < toom && ssa <= ntt
    return 1
  if ntt < toom
    return 2
  0

# WSSAForwardJob (56B): +0 a, +8 length, +16 m, +24 kbits, +32 t1, +40 t2, +48 parallel
# WSSAForwardRangeJob (40B): +0 job, +8 start, +16 end, +24 first_len, +32 last_len
-> __fft_ssa_fwd_range(job, start_idx, end_idx, first_len, last_len) (i64 i64 i64 i64 i64) i64
  arr = raw_load_u64(job, 0)
  m = raw_load_u64(job, 16)
  stride = m + 1
  kbits = raw_load_u64(job, 24)
  t1 = raw_load_u64(job, 32)
  t2 = raw_load_u64(job, 40)
  fourk = 4 * kbits
  len = first_len
  while len >= last_len
    steph = __rt_udiv64(2 * kbits, len)
    base = start_idx
    while base < end_idx
      j = 0
      while j < len
        u = arr + (base + j) * stride * 8
        v = arr + (base + j + len) * stride * 8
        __fft_ssa_addsub(u, t1, v, m)
        __fft_ssa_shl_half(v, t1, __rt_urem64(steph * j, fourk), m, kbits, t2)
        j += 1
      base += 2 * len
    len = len >> 1
  0

-> __fft_ssa_fwd_range_task(arg) (i64) i64
  Tungsten.export!("__w_fft_ssa_fwd_range_task", "void(ptr)")
  __fft_ssa_fwd_range(raw_load_u64(arg, 0), raw_load_u64(arg, 8), raw_load_u64(arg, 16), raw_load_u64(arg, 24), raw_load_u64(arg, 32))

-> __fft_ssa_fwd_range_worker(arg) (i64) i64
  Tungsten.export!("__w_fft_ssa_fwd_range_worker", "ptr(ptr)")
  __fft_ssa_fwd_range_task(arg)
  0

-> __fft_ssa_fwd_transform(job) (i64) i64
  len_l = raw_load_u64(job, 8)
  if raw_load_u64(job, 48) == 0 || len_l < 4
    return __fft_ssa_fwd_range(job, 0, len_l, len_l >> 1, 1)
  __fft_ssa_fwd_range(job, 0, len_l, len_l >> 1, len_l >> 1)
  m = raw_load_u64(job, 16)
  stride_bytes = (m + 1) * 8
  # Allocate [other_job (56B) | right_range (40B) | worker_thr (8B) | right_t1 | right_t2]
  frame = raw_malloc(104 + 2 * stride_bytes)
  other = frame
  right = frame + 56
  thr_slot = frame + 96
  rt1 = frame + 104
  rt2 = rt1 + stride_bytes
  raw_memcpy(other, job, 56)
  raw_store_u64(other, 32, rt1)
  raw_store_u64(other, 40, rt2)
  raw_store_u64(right, 0, other)
  raw_store_u64(right, 8, len_l >> 1)
  raw_store_u64(right, 16, len_l)
  raw_store_u64(right, 24, len_l >> 2)
  raw_store_u64(right, 32, 1)
  rc = __rt_pthread_create(thr_slot ## i64, 0 ## i64, __fft_ssa_fwd_range_worker_addr(0) ## i64, right ## i64)
  __fft_ssa_fwd_range(job, 0, len_l >> 1, len_l >> 2, 1)
  if rc == 0
    __rt_pthread_join(raw_load_u64(thr_slot, 0) ## i64, 0 ## i64)
  else
    __fft_ssa_fwd_range(other, len_l >> 1, len_l, len_l >> 2, 1)
  raw_free(frame)
  0

-> __fft_ssa_fwd_worker(arg) (i64) i64
  Tungsten.export!("__w_fft_ssa_fwd_worker", "ptr(ptr)")
  __fft_ssa_fwd_transform(arg)
  0

# WSSAInverseRangeJob (72B): +0 a, +8 start, +16 end, +24 first_len, +32 last_len, +40 m, +48 kbits, +56 t1, +64 t2
-> __fft_ssa_inv_range(job) (i64) i64
  arr = raw_load_u64(job, 0)
  start_idx = raw_load_u64(job, 8)
  end_idx = raw_load_u64(job, 16)
  first_len = raw_load_u64(job, 24)
  last_len = raw_load_u64(job, 32)
  m = raw_load_u64(job, 40)
  kbits = raw_load_u64(job, 48)
  t1 = raw_load_u64(job, 56)
  t2 = raw_load_u64(job, 64)
  stride = m + 1
  fourk = 4 * kbits
  len = first_len
  while len <= last_len
    steph = __rt_udiv64(2 * kbits, len)
    base = start_idx
    while base < end_idx
      j = 0
      while j < len
        u = arr + (base + j) * stride * 8
        v = arr + (base + j + len) * stride * 8
        rem = __rt_urem64(steph * j, fourk)
        sh = rem == 0 ? 0 : (fourk - rem)
        __fft_ssa_shl_half(t1, v, sh, m, kbits, t2)
        __fft_ssa_addsub(u, v, t1, m)
        j += 1
      base += 2 * len
    len = len << 1
  0

-> __fft_ssa_inv_range_task(arg) (i64) i64
  Tungsten.export!("__w_fft_ssa_inv_range_task", "void(ptr)")
  __fft_ssa_inv_range(arg)

-> __fft_ssa_inv_range_worker(arg) (i64) i64
  Tungsten.export!("__w_fft_ssa_inv_range_worker", "ptr(ptr)")
  __fft_ssa_inv_range(arg)
  0

# WSSAPointJob (48B): +0 a, +8 b, +16 start, +24 end, +32 m, +40 scratch
-> __fft_ssa_point_range(job) (i64) i64
  arr = raw_load_u64(job, 0)
  barr = raw_load_u64(job, 8)
  start_idx = raw_load_u64(job, 16)
  end_idx = raw_load_u64(job, 24)
  m = raw_load_u64(job, 32)
  prod = raw_load_u64(job, 40)
  tsave = prod + (2 * m + 2) * 8
  stride_bytes = (m + 1) * 8
  i = start_idx
  while i < end_idx
    ai = arr + i * stride_bytes
    bi = barr != 0 ? (barr + i * stride_bytes) : 0
    __fft_ssa_pointwise(ai, ai, bi, m, prod, tsave)
    i += 1
  0

-> __fft_ssa_point_task(arg) (i64) i64
  Tungsten.export!("__w_fft_ssa_point_task", "void(ptr)")
  __fft_ssa_point_range(arg)

-> __fft_ssa_point_worker(arg) (i64) i64
  Tungsten.export!("__w_fft_ssa_point_worker", "ptr(ptr)")
  __fft_ssa_point_range(arg)
  ccall_nobox("w_rt_bn_ws_release_thread")
  0

-> __fft_ssa_pool_enabled(dummy) (i64) i64
  st = __bi_state(0)
  v = raw_atomic_load_u64(st)
  if v != 0
    return v == 2 ? 1 : 0
  # "TUNGSTEN_BN_SSA_POOL\0" (21 bytes)
  nbuf = raw_malloc(24)
  raw_store_u32(nbuf, 0, 1196315988)   # "TUNG"
  raw_store_u32(nbuf, 4, 1313166419)   # "STEN"
  raw_store_u32(nbuf, 8, 1598964319)   # "_BN_"
  raw_store_u32(nbuf, 12, 1598116691)  # "SSA_"
  raw_store_u32(nbuf, 16, 1280266064)  # "POOL"
  raw_store_u32(nbuf, 20, 0)
  en = __rt_sext32(ccall_nobox("w_rt_bn_pool_env_int", nbuf ## i64, 1 ## i64) ## i64) != 0 ? 2 : 1
  raw_free(nbuf)
  raw_atomic_store_u64(st, en)
  en == 2 ? 1 : 0

-> __fft_ssa_pack_zero_padded(dst, len_l, stride, src, n, piece_limbs) (i64 i64 i64 i64 i64 i64) i64
  pieces = (n + piece_limbs - 1) / piece_limbs
  piece = 0
  while piece < pieces
    off = piece * piece_limbs
    live = (n - off < piece_limbs) ? (n - off) : piece_limbs
    slot = dst + piece * stride * 8
    if live > 0
      raw_memcpy(slot, src + off * 8, live * 8)
    if live < stride
      raw_memset(slot + live * 8, 0, (stride - live) * 8)
    piece += 1
  if pieces < len_l
    raw_memset(dst + pieces * stride * 8, 0, (len_l - pieces) * stride * 8)
  0

-> __fft_fill_fwd_job(dst, arr, len_l, m, kbits, t1, t2, par) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  raw_store_u64(dst, 0, arr)
  raw_store_u64(dst, 8, len_l)
  raw_store_u64(dst, 16, m)
  raw_store_u64(dst, 24, kbits)
  raw_store_u64(dst, 32, t1)
  raw_store_u64(dst, 40, t2)
  raw_store_u64(dst, 48, par)
  0

-> __fft_fill_fwd_range(dst, job, s, e, fl, ll_lim) (i64 i64 i64 i64 i64 i64) i64
  raw_store_u64(dst, 0, job)
  raw_store_u64(dst, 8, s)
  raw_store_u64(dst, 16, e)
  raw_store_u64(dst, 24, fl)
  raw_store_u64(dst, 32, ll_lim)
  0

-> __fft_fill_inv_range(dst, arr, s, e, fl, ll_lim, m, kbits, t1, t2) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  raw_store_u64(dst, 0, arr)
  raw_store_u64(dst, 8, s)
  raw_store_u64(dst, 16, e)
  raw_store_u64(dst, 24, fl)
  raw_store_u64(dst, 32, ll_lim)
  raw_store_u64(dst, 40, m)
  raw_store_u64(dst, 48, kbits)
  raw_store_u64(dst, 56, t1)
  raw_store_u64(dst, 64, t2)
  0

on macos && arm64
  -> __fft_ssa_par_threads(dummy) (i64) i64
    8
on macos && x86_64
  -> __fft_ssa_par_threads(dummy) (i64) i64
    4
on linux
  -> __fft_ssa_par_threads(dummy) (i64) i64
    4

-> __fft_bn_ssa_mul(out, a, na_in, b, nb_in) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_ssa_mul", "void(ptr,ptr,i32,ptr,i32)")
  na = __rt_sext32(na_in)
  nb = b != 0 ? __rt_sext32(nb_in) : na
  outlen = na + nb
  params = stack_alloc(24)
  __fft_ssa_choose(na, nb, params)
  w = raw_load_u64(params, 0)
  len_l = raw_load_u64(params, 8)
  kbits = raw_load_u64(params, 16)
  if w == 0
    ccall_nobox("w_rt_bigint_mul_schoolbook_into", out ## i64, a ## i64, na ## i64, (b != 0 ? b : a) ## i64, nb ## i64)
    return 0
  klog = __fft_ssa_ceil_log2(len_l)
  m = __rt_lshr64(kbits, 6)
  stride = m + 1
  par_flag = (na >= 8192 && nb >= 8192) ? 1 : 0
  on macos && arm64
    if na >= 4096 && nb >= 4096 && __fft_ssa_pool_enabled(0) != 0
      par_flag = 1
  point_threads = par_flag != 0 ? __fft_ssa_par_threads(0) : 1
  point_stride = 3 * m + 2
  nbufs = b != 0 ? 2 : 1
  total = len_l * stride * nbufs + 4 * stride + point_threads * point_stride + 8 * stride
  ws = __fft_ssa_ws_get(total)
  if ws == 0
    ccall_nobox("w_rt_bigint_mul_schoolbook_into", out ## i64, a ## i64, na ## i64, (b != 0 ? b : a) ## i64, nb ## i64)
    return 0
  fa = ws
  fb = b != 0 ? (fa + len_l * stride * 8) : 0
  t1 = fa + len_l * stride * nbufs * 8
  t2 = t1 + stride * 8
  t3 = t2 + stride * 8
  t4 = t3 + stride * 8
  point_ws = t4 + stride * 8
  quad_ws = point_ws + point_threads * point_stride * 8

  __fft_ssa_pack_zero_padded(fa, len_l, stride, a, na, w)
  if b != 0
    __fft_ssa_pack_zero_padded(fb, len_l, stride, b, nb, w)

  use_pool = (par_flag != 0 && len_l >= 4 && __fft_ssa_pool_enabled(0) != 0) ? 1 : 0
  # Scratch block for job structs (2048B covers all fwd/point/inv descriptors + ssa_one)
  jblk = raw_calloc(1, 2048)
  fa_job = jblk
  fb_job = jblk + 56
  fa_hi = jblk + 112
  fb_hi = jblk + 168
  __fft_fill_fwd_job(fa_job, fa, len_l, m, kbits, t1, t2, use_pool != 0 ? 0 : par_flag)
  __fft_fill_fwd_job(fb_job, fb, len_l, m, kbits, t3, t4, use_pool != 0 ? 0 : par_flag)

  if use_pool != 0
    __fft_fill_fwd_job(fa_hi, fa, len_l, m, kbits, quad_ws, quad_ws + stride * 8, 0)
    rbase = jblk + 224
    abase = jblk + 400
    if b != 0
      __fft_fill_fwd_range(rbase, fa_job, 0, len_l, len_l >> 1, len_l >> 1)
      __fft_fill_fwd_range(rbase + 40, fb_job, 0, len_l, len_l >> 1, len_l >> 1)
      raw_store_u64(abase, 0, rbase)
      raw_store_u64(abase, 8, rbase + 40)
      ccall_nobox("w_rt_bn_pool_run_tasks", __fft_ssa_fwd_range_task_addr(0) ## i64, abase ## i64, 2 ## i64, 32768 ## i64)
      __fft_fill_fwd_job(fb_hi, fb, len_l, m, kbits, quad_ws + 2 * stride * 8, quad_ws + 3 * stride * 8, 0)
      __fft_fill_fwd_range(rbase, fa_job, 0, len_l >> 1, len_l >> 2, 1)
      __fft_fill_fwd_range(rbase + 40, fa_hi, len_l >> 1, len_l, len_l >> 2, 1)
      __fft_fill_fwd_range(rbase + 80, fb_job, 0, len_l >> 1, len_l >> 2, 1)
      __fft_fill_fwd_range(rbase + 120, fb_hi, len_l >> 1, len_l, len_l >> 2, 1)
      raw_store_u64(abase, 0, rbase)
      raw_store_u64(abase, 8, rbase + 40)
      raw_store_u64(abase, 16, rbase + 80)
      raw_store_u64(abase, 24, rbase + 120)
      ccall_nobox("w_rt_bn_pool_run_tasks", __fft_ssa_fwd_range_task_addr(0) ## i64, abase ## i64, 4 ## i64, 32768 ## i64)
    else
      __fft_ssa_fwd_range(fa_job, 0, len_l, len_l >> 1, len_l >> 1)
      __fft_fill_fwd_range(rbase, fa_job, 0, len_l >> 1, len_l >> 2, 1)
      __fft_fill_fwd_range(rbase + 40, fa_hi, len_l >> 1, len_l, len_l >> 2, 1)
      raw_store_u64(abase, 0, rbase)
      raw_store_u64(abase, 8, rbase + 40)
      ccall_nobox("w_rt_bn_pool_run_tasks", __fft_ssa_fwd_range_task_addr(0) ## i64, abase ## i64, 2 ## i64, 32768 ## i64)
  else
    thr_slot = jblk + 224
    fwd_live = 0
    if par_flag != 0 && b != 0
      if __rt_pthread_create(thr_slot ## i64, 0 ## i64, __fft_ssa_fwd_worker_addr(0) ## i64, fb_job ## i64) == 0
        fwd_live = 1
    __fft_ssa_fwd_transform(fa_job)
    if b != 0
      if fwd_live != 0
        __rt_pthread_join(raw_load_u64(thr_slot, 0) ## i64, 0 ## i64)
      else
        __fft_ssa_fwd_transform(fb_job)

  pjobs = jblk + 464       # up to 8 * 48 = 384B
  pargs = jblk + 864       # 8 * 8 = 64B
  pworkers = jblk + 928    # 8 * 8 = 64B
  plive = jblk + 992       # 8 * 8 = 64B
  t = 0
  while t < point_threads
    pj = pjobs + t * 48
    raw_store_u64(pj, 0, fa)
    raw_store_u64(pj, 8, b != 0 ? fb : 0)
    raw_store_u64(pj, 16, (len_l * t) / point_threads)
    raw_store_u64(pj, 24, (len_l * (t + 1)) / point_threads)
    raw_store_u64(pj, 32, m)
    raw_store_u64(pj, 40, point_ws + t * point_stride * 8)
    raw_store_u64(pargs, t * 8, pj)
    t += 1

  if use_pool != 0 && point_threads > 1
    ccall_nobox("w_rt_bn_pool_run_tasks", __fft_ssa_point_task_addr(0) ## i64, pargs ## i64, point_threads ## i64, 32768 ## i64)
  else
    t = 1
    while t < point_threads
      pj = pjobs + t * 48
      ok = __rt_pthread_create((pworkers + t * 8) ## i64, 0 ## i64, __fft_ssa_point_worker_addr(0) ## i64, pj ## i64) == 0 ? 1 : 0
      raw_store_u64(plive, t * 8, ok)
      if ok == 0
        __fft_ssa_point_range(pj)
      t += 1
    __fft_ssa_point_range(pjobs)
    t = 1
    while t < point_threads
      if raw_load_u64(plive, t * 8) != 0
        __rt_pthread_join(raw_load_u64(pworkers, t * 8) ## i64, 0 ## i64)
      t += 1

  ijobs = jblk + 1088      # 3 * 72 = 216B
  iargs = jblk + 1312      # 16B
  ithr = jblk + 1328       # 8B
  if use_pool != 0
    __fft_fill_inv_range(ijobs, fa, 0, len_l >> 1, 1, len_l >> 2, m, kbits, t1, t2)
    __fft_fill_inv_range(ijobs + 72, fa, len_l >> 1, len_l, 1, len_l >> 2, m, kbits, t3, t4)
    raw_store_u64(iargs, 0, ijobs)
    raw_store_u64(iargs, 8, ijobs + 72)
    ccall_nobox("w_rt_bn_pool_run_tasks", __fft_ssa_inv_range_task_addr(0) ## i64, iargs ## i64, 2 ## i64, 0 ## i64)
    __fft_fill_inv_range(ijobs + 144, fa, 0, len_l, len_l >> 1, len_l >> 1, m, kbits, t1, t2)
    __fft_ssa_inv_range(ijobs + 144)
  elsif par_flag != 0
    __fft_fill_inv_range(ijobs, fa, 0, len_l >> 1, 1, len_l >> 2, m, kbits, t1, t2)
    __fft_fill_inv_range(ijobs + 72, fa, len_l >> 1, len_l, 1, len_l >> 2, m, kbits, t3, t4)
    inv_live = __rt_pthread_create(ithr ## i64, 0 ## i64, __fft_ssa_inv_range_worker_addr(0) ## i64, (ijobs + 72) ## i64) == 0 ? 1 : 0
    __fft_ssa_inv_range(ijobs)
    if inv_live != 0
      __rt_pthread_join(raw_load_u64(ithr, 0) ## i64, 0 ## i64)
    else
      __fft_ssa_inv_range(ijobs + 72)
    __fft_fill_inv_range(ijobs + 144, fa, 0, len_l, len_l >> 1, len_l >> 1, m, kbits, t1, t2)
    __fft_ssa_inv_range(ijobs + 144)
  else
    __fft_fill_inv_range(ijobs, fa, 0, len_l, 1, len_l >> 1, m, kbits, t1, t2)
    __fft_ssa_inv_range(ijobs)

  raw_memset(out, 0, outlen * 8)
  one_slot = jblk + 1360
  raw_store_u64(one_slot, 0, 1)
  twok = 2 * kbits
  norm_sh = __rt_urem64(twok - klog, twok)
  i = 0
  while i < len_l
    base = i * w
    if base >= outlen
      break
    __fft_ssa_shl(t1, fa + i * stride * 8, norm_sh, m, kbits)
    room = outlen - base
    cl = m < room ? m : room
    ccall_nobox("w_rt_bn_addto", (out + base * 8) ## i64, room ## i64, t1 ## i64, cl ## i64)
    if raw_load_u64(t1, m * 8) != 0 && base + m < outlen
      ccall_nobox("w_rt_bn_addto", (out + (base + m) * 8) ## i64, (room - m) ## i64, one_slot ## i64, 1 ## i64)
    i += 1
  raw_free(jblk)
  0

-> __fft_release_thread(dummy) (i64) i64
  Tungsten.export!("w_rt_bigint_fft_release_thread", "void")
  tls = __bi_existing_workspace()
  if tls == 0
    return 0
  ssa_ws = raw_load_u64(tls, 0)
  if ssa_ws != 0
    raw_free(ssa_ws)
    raw_store_u64(tls, 0, 0)
    raw_store_u64(tls, 8, 0)
  i = 0
  while i < 2
    ntt_ws = raw_load_u64(tls, 16 + i * 8)
    if ntt_ws != 0
      raw_free(ntt_ws)
      raw_store_u64(tls, 16 + i * 8, 0)
      raw_store_u64(tls, 32 + i * 8, 0)
    i += 1
  i = 0
  while i < 33
    plan = raw_load_u64(tls, 48 + i * 8)
    if plan != 0
      raw_free(raw_load_u64(plan, 24))
      raw_free(raw_load_u64(plan, 32))
      raw_free(plan)
      raw_store_u64(tls, 48 + i * 8, 0)
    i += 1
  0


# ============================================================================
# Source section: bigint_div.w
# ============================================================================

# Native Tungsten BigInt Division Runtime (Single-limb, Triangular/42/63/84, Knuth, Burnikel–Ziegler, Certified Reciprocal, Hensel Exact)
# Replaces the division half of runtime/runtime_bigint_div.c.

# ---- Low-level 128-bit & NaN-box helpers ----

fn __bdiv_qr_preinv(nh, nl, d, dinv, rem_slot) (i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %nh128 = zext i64 %nh to i128
      %di128 = zext i64 %dinv to i128
      %p = mul nuw i128 %nh128, %di128
      %pl = trunc i128 %p to i64
      %ph128 = lshr i128 %p, 64
      %ph = trunc i128 %ph128 to i64
      %ql = add i64 %pl, %nl
      %cy1 = icmp ult i64 %ql, %pl
      %cy = zext i1 %cy1 to i64
      %q0 = add i64 %ph, %nh
      %q1 = add i64 %q0, 1
      %q2 = add i64 %q1, %cy
      %qd = mul i64 %q2, %d
      %r0 = sub i64 %nl, %qd
      %adj = add i64 %r0, %d
      %under = icmp ugt i64 %r0, %ql
      %uz = zext i1 %under to i64
      %q3 = sub i64 %q2, %uz
      %r1 = select i1 %under, i64 %adj, i64 %r0
      %over = icmp uge i64 %r1, %d
      br i1 %over, label %fix, label %done
    fix:
      %rf = sub i64 %r1, %d
      %qf = add i64 %q3, 1
      br label %done
    done:
      %r = phi i64 [ %r1, %entry ], [ %rf, %fix ]
      %q = phi i64 [ %q3, %entry ], [ %qf, %fix ]
      %rp = inttoptr i64 %rem_slot to ptr
      store i64 %r, ptr %rp, align 8
      ret i64 %q
  IR

fn __bdiv_udiv_qr_3by2(n2, n1, n0, d1, d0, dinv, r1_slot, r0_slot) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %n2_128 = zext i64 %n2 to i128
      %di_128 = zext i64 %dinv to i128
      %qq0 = mul nuw i128 %n2_128, %di_128
      %n2_hi = shl i128 %n2_128, 64
      %n1_128 = zext i64 %n1 to i128
      %n21 = or i128 %n2_hi, %n1_128
      %qq = add i128 %qq0, %n21
      %qq_hi = lshr i128 %qq, 64
      %q_init = trunc i128 %qq_hi to i64
      %q0 = trunc i128 %qq to i64
      %d1q = mul i64 %d1, %q_init
      %r_top64 = sub i64 %n1, %d1q
      %r_top128 = zext i64 %r_top64 to i128
      %r_sh = shl i128 %r_top128, 64
      %n0_128 = zext i64 %n0 to i128
      %r_a = or i128 %r_sh, %n0_128
      %d1_128 = zext i64 %d1 to i128
      %d1_sh = shl i128 %d1_128, 64
      %d0_128 = zext i64 %d0 to i128
      %d_128 = or i128 %d1_sh, %d0_128
      %r_b = sub i128 %r_a, %d_128
      %q_128 = zext i64 %q_init to i128
      %qd0 = mul nuw i128 %q_128, %d0_128
      %r_c = sub i128 %r_b, %qd0
      %rc_hi = lshr i128 %r_c, 64
      %r1_c = trunc i128 %rc_hi to i64
      %q_inc = add i64 %q_init, 1
      %ge_q0 = icmp uge i64 %r1_c, %q0
      %mask = select i1 %ge_q0, i64 -1, i64 0
      %q_m = add i64 %q_inc, %mask
      %md1 = and i64 %mask, %d1
      %md0 = and i64 %mask, %d0
      %md1_128 = zext i64 %md1 to i128
      %md1_sh = shl i128 %md1_128, 64
      %md0_128 = zext i64 %md0 to i128
      %md_128 = or i128 %md1_sh, %md0_128
      %r_d = add i128 %r_c, %md_128
      %over = icmp uge i128 %r_d, %d_128
      br i1 %over, label %fix, label %done
    fix:
      %qf = add i64 %q_m, 1
      %rf = sub i128 %r_d, %d_128
      br label %done
    done:
      %q_fin = phi i64 [ %q_m, %entry ], [ %qf, %fix ]
      %r_fin = phi i128 [ %r_d, %entry ], [ %rf, %fix ]
      %rf_hi = lshr i128 %r_fin, 64
      %r1_out = trunc i128 %rf_hi to i64
      %r0_out = trunc i128 %r_fin to i64
      %p1 = inttoptr i64 %r1_slot to ptr
      %p0 = inttoptr i64 %r0_slot to ptr
      store i64 %r1_out, ptr %p1, align 8
      store i64 %r0_out, ptr %p0, align 8
      ret i64 %q_fin
  IR

fn __bdiv_mulhi_u64(a, b) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %a128 = zext i64 %a to i128
      %b128 = zext i64 %b to i128
      %p = mul nuw i128 %a128, %b128
      %hi = lshr i128 %p, 64
      %r = trunc i128 %hi to i64
      ret i64 %r
  IR

fn __bdiv_invert_v4(v3, d) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %v128 = zext i64 %v3 to i128
      %d128 = zext i64 %d to i128
      %p = mul nuw i128 %v128, %d128
      %s = add nuw i128 %p, %d128
      %hi128 = lshr i128 %s, 64
      %hi = trunc i128 %hi128 to i64
      %t = sub i64 %v3, %hi
      %r = sub i64 %t, %d
      ret i64 %r
  IR

fn __bdiv_mod_fold8_step(r_in, bp_top, p, bpow, d, dinv) (i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    entry:
      %pp = inttoptr i64 %p to ptr
      %bp = inttoptr i64 %bpow to ptr
      %p0 = load i64, ptr %pp, align 8
      %g1 = getelementptr inbounds i64, ptr %pp, i64 1
      %p1 = load i64, ptr %g1, align 8
      %g2 = getelementptr inbounds i64, ptr %pp, i64 2
      %p2 = load i64, ptr %g2, align 8
      %g3 = getelementptr inbounds i64, ptr %pp, i64 3
      %p3 = load i64, ptr %g3, align 8
      %g4 = getelementptr inbounds i64, ptr %pp, i64 4
      %p4 = load i64, ptr %g4, align 8
      %g5 = getelementptr inbounds i64, ptr %pp, i64 5
      %p5 = load i64, ptr %g5, align 8
      %g6 = getelementptr inbounds i64, ptr %pp, i64 6
      %p6 = load i64, ptr %g6, align 8
      %g7 = getelementptr inbounds i64, ptr %pp, i64 7
      %p7 = load i64, ptr %g7, align 8
      %b0 = load i64, ptr %bp, align 8
      %bg1 = getelementptr inbounds i64, ptr %bp, i64 1
      %b1 = load i64, ptr %bg1, align 8
      %bg2 = getelementptr inbounds i64, ptr %bp, i64 2
      %b2 = load i64, ptr %bg2, align 8
      %bg3 = getelementptr inbounds i64, ptr %bp, i64 3
      %b3 = load i64, ptr %bg3, align 8
      %bg4 = getelementptr inbounds i64, ptr %bp, i64 4
      %b4 = load i64, ptr %bg4, align 8
      %bg5 = getelementptr inbounds i64, ptr %bp, i64 5
      %b5 = load i64, ptr %bg5, align 8
      %bg6 = getelementptr inbounds i64, ptr %bp, i64 6
      %b6 = load i64, ptr %bg6, align 8
      %p7z = zext i64 %p7 to i128
      %b6z = zext i64 %b6 to i128
      %p0z = zext i64 %p0 to i128
      %s1m = mul nuw i128 %p7z, %b6z
      %s1 = add nuw i128 %s1m, %p0z
      %p6z = zext i64 %p6 to i128
      %b5z = zext i64 %b5 to i128
      %s2 = mul nuw i128 %p6z, %b5z
      %p5z = zext i64 %p5 to i128
      %b4z = zext i64 %b4 to i128
      %s3 = mul nuw i128 %p5z, %b4z
      %p4z = zext i64 %p4 to i128
      %b3z = zext i64 %b3 to i128
      %s4 = mul nuw i128 %p4z, %b3z
      %p3z = zext i64 %p3 to i128
      %b2z = zext i64 %b2 to i128
      %s5 = mul nuw i128 %p3z, %b2z
      %p2z = zext i64 %p2 to i128
      %b1z = zext i64 %b1 to i128
      %s6 = mul nuw i128 %p2z, %b1z
      %p1z = zext i64 %p1 to i128
      %b0z = zext i64 %b0 to i128
      %s7 = mul nuw i128 %p1z, %b0z
      %s1l = and i128 %s1, 18446744073709551615
      %s2l = and i128 %s2, 18446744073709551615
      %s3l = and i128 %s3, 18446744073709551615
      %s4l = and i128 %s4, 18446744073709551615
      %s5l = and i128 %s5, 18446744073709551615
      %s6l = and i128 %s6, 18446744073709551615
      %s7l = and i128 %s7, 18446744073709551615
      %lo0a = add nuw i128 %s1l, %s2l
      %lo0b = add nuw i128 %lo0a, %s3l
      %lo0 = add nuw i128 %lo0b, %s4l
      %lo1a = add nuw i128 %s5l, %s6l
      %lo1 = add nuw i128 %lo1a, %s7l
      %lo0l = and i128 %lo0, 18446744073709551615
      %lo1l = and i128 %lo1, 18446744073709551615
      %lo_a = add nuw i128 %lo0l, %lo1l
      %h1 = lshr i128 %s1, 64
      %h2 = lshr i128 %s2, 64
      %h3 = lshr i128 %s3, 64
      %h4 = lshr i128 %s4, 64
      %h5 = lshr i128 %s5, 64
      %h6 = lshr i128 %s6, 64
      %h7 = lshr i128 %s7, 64
      %hl0 = lshr i128 %lo0, 64
      %hl1 = lshr i128 %lo1, 64
      %hla = lshr i128 %lo_a, 64
      %ha1 = add nuw i128 %h1, %h2
      %ha2 = add nuw i128 %ha1, %h3
      %ha3 = add nuw i128 %ha2, %h4
      %ha4 = add nuw i128 %ha3, %h5
      %ha5 = add nuw i128 %ha4, %h6
      %ha6 = add nuw i128 %ha5, %h7
      %ha7 = add nuw i128 %ha6, %hl0
      %ha8 = add nuw i128 %ha7, %hl1
      %hi_a = add nuw i128 %ha8, %hla
      %rz = zext i64 %r_in to i128
      %btz = zext i64 %bp_top to i128
      %rbt = mul nuw i128 %rz, %btz
      %lo_al = and i128 %lo_a, 18446744073709551615
      %s0 = add nuw i128 %rbt, %lo_al
      %s0h = lshr i128 %s0, 64
      %hi = add nuw i128 %hi_a, %s0h
      %hih128 = lshr i128 %hi, 64
      %hih = trunc i128 %hih128 to i64
      %hil = trunc i128 %hi to i64
      %s0l = trunc i128 %s0 to i64
      %di128 = zext i64 %dinv to i128
      %nh1_z = zext i64 %hih to i128
      %pr1 = mul nuw i128 %nh1_z, %di128
      %pl1 = trunc i128 %pr1 to i64
      %ph1_z = lshr i128 %pr1, 64
      %ph1 = trunc i128 %ph1_z to i64
      %ql1 = add i64 %pl1, %hil
      %cy1_b = icmp ult i64 %ql1, %pl1
      %cy1 = zext i1 %cy1_b to i64
      %q1_a = add i64 %ph1, %hih
      %q1_b = add i64 %q1_a, 1
      %q1 = add i64 %q1_b, %cy1
      %qd1 = mul i64 %q1, %d
      %r1_0 = sub i64 %hil, %qd1
      %r1_a = add i64 %r1_0, %d
      %un1 = icmp ugt i64 %r1_0, %ql1
      %r1_1 = select i1 %un1, i64 %r1_a, i64 %r1_0
      %ov1 = icmp uge i64 %r1_1, %d
      %r1_f = sub i64 %r1_1, %d
      %r_mid = select i1 %ov1, i64 %r1_f, i64 %r1_1
      %nh2_z = zext i64 %r_mid to i128
      %pr2 = mul nuw i128 %nh2_z, %di128
      %pl2 = trunc i128 %pr2 to i64
      %ph2_z = lshr i128 %pr2, 64
      %ph2 = trunc i128 %ph2_z to i64
      %ql2 = add i64 %pl2, %s0l
      %cy2_b = icmp ult i64 %ql2, %pl2
      %cy2 = zext i1 %cy2_b to i64
      %q2_a = add i64 %ph2, %r_mid
      %q2_b = add i64 %q2_a, 1
      %q2 = add i64 %q2_b, %cy2
      %qd2 = mul i64 %q2, %d
      %r2_0 = sub i64 %s0l, %qd2
      %r2_a = add i64 %r2_0, %d
      %un2 = icmp ugt i64 %r2_0, %ql2
      %r2_1 = select i1 %un2, i64 %r2_a, i64 %r2_0
      %ov2 = icmp uge i64 %r2_1, %d
      %r2_f = sub i64 %r2_1, %d
      %r_out = select i1 %ov2, i64 %r2_f, i64 %r2_1
      ret i64 %r_out
  IR

fn __bdiv_as_bigint(v) (i64) i64
  Tungsten.alwaysinline!
  v & 0x0000_FFFF_FFFF_FFFE

fn __bdiv_box_bigint(b) (i64) i64
  Tungsten.alwaysinline!
  -1407374883553280 | (b & 0x0000_FFFF_FFFF_FFFE)

fn __bdiv_view_size(v) (i64) i64
  Tungsten.alwaysinline!
  b = v & 0x0000_FFFF_FFFF_FFFE
  s = raw_load_i32(b, 4)
  (v & 1) != 0 ? (0 - s) : s

-> __bdiv_mark_shared(b) (i64) i64
  sh = raw_load_u8(b, 1)
  if sh != 255
    raw_store_u8(b, 1, sh + 1)
  0

# The shared table uses the nine leading bits of a normalized
# divisor, in the range 256..511.
fn __bdiv_seed9(high) (i64) i64
  Tungsten.alwaysinline!
  __rt_udiv64(523520, high)

fn __bdiv_invert_direct(d) (i64) i64
  Tungsten.alwaysinline!
  # A single hardware divide can supply the second estimate
  # directly. The rounded divisor is in (2^39, 2^40], so v1
  # fits in 21 bits and the residual is less than 2^40.
  d40 = __rt_lshr64(d, 24) + 1
  v1 = __rt_udiv64((1 ## i64) << 60, d40)
  __bdiv_refine_from_v1(d, d40, v1)

fn __bdiv_invert_limb(d) (i64) i64
  Tungsten.alwaysinline!
  st = __bi_state(0)
  v0 = raw_load_u16(st, 64 + (__rt_lshr64(d, 55) - 256) * 2)
  __bdiv_refine_limb(d, v0)

fn __bdiv_refine_limb(d, v0) (i64 i64) i64
  Tungsten.alwaysinline!
  d40 = __rt_lshr64(d, 24) + 1
  v1 = (v0 << 11) - __rt_lshr64(v0 * v0 * d40, 40) - 1
  __bdiv_refine_from_v1(d, d40, v1)

fn __bdiv_refine_from_v1(d, d40, v1) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  v2 = (v1 << 13) + __rt_lshr64(v1 * (((1 ## i64) << 60) - v1 * d40), 47)
  d0 = d & 1
  d63 = __rt_lshr64(d, 1) + d0
  e = (__rt_lshr64(v2, 1) & (0 - d0)) - v2 * d63
  v3 = (v2 << 31) + __rt_lshr64(__bdiv_mulhi_u64(v2, e), 1)
  __bdiv_invert_v4(v3, d)

# BnDivPreinvCache (184B): +0 d[0], +8 d[1], +16 v[0], +24 v[1], +32 bpow[0][0..8], +104 bpow[1][0..8], +176 bpow_ready[0..1], +178 next
# Keep the reciprocal, residue and cache pointers raw across the
# word kernels. Boxing a high-bit residue can allocate a BigInt.
fn __bdiv_preinv_slot(d, cache) (i64 i64) i64
  Tungsten.alwaysinline!
  if cache != 0
    if raw_load_u64(cache, 0) == d
      return 0
    if raw_load_u64(cache, 8) == d
      return 1
  -1

fn __bdiv_preinv_cached(d, cache) (i64 i64) i64
  slot = __bdiv_preinv_slot(d, cache)
  if slot >= 0
    return raw_load_u64(cache, 16 + slot * 8)
  __bdiv_preinv_miss(d, cache)

fn __bdiv_preinv_miss(d, cache) (i64 i64) i64
  if cache == 0
    return __bdiv_invert_limb(d)
  v = __bdiv_invert_limb(d)
  nxt = raw_load_u8(cache, 178)
  slot = nxt & 1
  raw_store_u8(cache, 178, nxt ^ 1)
  raw_store_u64(cache, slot * 8, d)
  raw_store_u64(cache, 16 + slot * 8, v)
  raw_store_u8(cache, 176 + slot, 0)
  v

fn __bdiv_invert_pi1(d1, d0) (i64 i64) i64
  Tungsten.alwaysinline!
  __bdiv_refine_pi1(d1, d0, __bdiv_invert_limb(d1))

fn __bdiv_refine_pi1(d1, d0, v) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  p = d1 * v + d0
  if __rt_ult64(p, d0) != 0
    v -= 1
    mask = 0 - (1 - __rt_ult64(p, d1))
    p -= d1
    v += mask
    p -= mask & d1
  t0 = d0 * v
  t1 = __bdiv_mulhi_u64(d0, v)
  p += t1
  if __rt_ult64(p, t1) != 0
    v -= 1
    if __rt_ult64(p, d1) == 0 && (p != d1 || __rt_ult64(t0, d0) == 0)
      v -= 1
  v

fn __bdiv_preinv_bpow_fill(bpow, d, dinv, rslot) (i64 i64 i64 i64) i64
  # The loop-carried residue can use every bit. Keep it raw even on
  # a cache miss, when building the powers is part of the division.
  r = (0 - d) ## i64
  raw_store_u64(bpow, 0, r)
  raw_store_u64(rslot, 0, r)
  k = 1
  while k < 8
    __bdiv_qr_preinv(r, 0, d, dinv, rslot)
    r = raw_load_u64(rslot, 0) ## i64
    raw_store_u64(bpow, k * 8, r)
    k += 1
  # The two-word fold advances its high word by nine powers.
  # The portable interleaved streams instead advance by sixteen.
  on arm64
    __bdiv_qr_preinv(r, 0, d, dinv, rslot)
  on !arm64
    sq_lo = r * r ## i64
    sq_hi = __bdiv_mulhi_u64(r ## i64, r ## i64) ## i64
    __bdiv_qr_preinv(sq_hi, sq_lo, d, dinv, rslot)
  raw_store_u64(bpow, 64, raw_load_u64(rslot, 0))
  0

fn __bdiv_preinv_bpow_slot(d, dinv, cache, slot, rslot) (i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  bptr = cache + 32 + slot * 72
  if raw_load_u8(cache, 176 + slot) == 0
    __bdiv_preinv_bpow_fill(bptr, d, dinv, rslot)
    raw_store_u8(cache, 176 + slot, 1)
  bptr

fn __bdiv_preinv_bpow_cached(d, dinv, cache, bpow_stack, rslot) (i64 i64 i64 i64 i64) i64
  slot = __bdiv_preinv_slot(d, cache)
  if slot >= 0
    return __bdiv_preinv_bpow_slot(d, dinv, cache, slot, rslot)
  __bdiv_preinv_bpow_fill(bpow_stack, d, dinv, rslot)
  bpow_stack

on arm64
  # For normalized d and a positive number of limbs, keep a
  # two-word residue until the very end. For each block accumulate
  # p[0] + sum(p[i] * (B^i mod d)) + lo*bp8 + hi*bp9 in three
  # words, where B = 2^64. The top word is at most 9. Fold it with
  # bp2. If that overflows, the new high word is tiny, so adding
  # bp1 = B-d fits. One subtraction then suffices to normalize the
  # high word for the final reciprocal reduction.
  fn __bdiv_fold_words(a, n, bp, d, inv) (i64 i64 i64 i64 i64) i64
    asm <<~ASM
      and x8, x1, #7
      sub x1, x1, x8
      add x1, x0, x1, lsl #3
      mov x5, xzr
      mov x6, xzr
      cbz x8, 1f
      ldr x5, [x1]
      mov x7, xzr
      mov x9, x2
      add x11, x1, #8
      sub x8, x8, #1
      cbz x8, 3f
    2:
      ldr x12, [x11], #8
      ldr x13, [x9], #8
      mul x14, x12, x13
      umulh x15, x12, x13
      adds x5, x5, x14
      adcs x6, x6, x15
      adc x7, x7, xzr
      sub x8, x8, #1
      cbnz x8, 2b
      b 3f
    1:
      sub x1, x1, #64
      ldp x11, x12, [x2, #56]
      ldp x8, x9, [x1]
      mul x13, x5, x11
      umulh x14, x5, x11
      mul x15, x6, x12
      umulh x16, x6, x12
      adds x5, x13, x8
      adc x6, x14, xzr
      adds x5, x5, x15
      adcs x6, x6, x16
      adc x7, xzr, xzr
      ldr x10, [x2]
      mul x13, x9, x10
      umulh x14, x9, x10
      adds x5, x5, x13
      adcs x6, x6, x14
      adc x7, x7, xzr
      ldp x8, x9, [x1, #16]
      ldp x11, x12, [x2, #8]
      mul x13, x8, x11
      umulh x14, x8, x11
      mul x15, x9, x12
      umulh x16, x9, x12
      adds x5, x5, x13
      adcs x6, x6, x14
      adc x7, x7, xzr
      adds x5, x5, x15
      adcs x6, x6, x16
      adc x7, x7, xzr
      ldp x8, x9, [x1, #32]
      ldp x11, x12, [x2, #24]
      mul x13, x8, x11
      umulh x14, x8, x11
      mul x15, x9, x12
      umulh x16, x9, x12
      adds x5, x5, x13
      adcs x6, x6, x14
      adc x7, x7, xzr
      adds x5, x5, x15
      adcs x6, x6, x16
      adc x7, x7, xzr
      ldp x8, x9, [x1, #48]
      ldp x11, x12, [x2, #40]
      mul x13, x8, x11
      umulh x14, x8, x11
      mul x15, x9, x12
      umulh x16, x9, x12
      adds x5, x5, x13
      adcs x6, x6, x14
      adc x7, x7, xzr
      adds x5, x5, x15
      adcs x6, x6, x16
      adc x7, x7, xzr
    3:
      ldp x10, x11, [x2]
      mul x13, x7, x11
      umulh x14, x7, x11
      adds x5, x5, x13
      adcs x6, x6, x14
      csel x10, x10, xzr, hs
      add x6, x6, x10
      cmp x1, x0
      b.hi 1b
      subs x7, x6, x3
      csel x6, x7, x6, hs
      mul x8, x6, x4
      umulh x9, x6, x4
      add x6, x6, #1
      adds x8, x8, x5
      adc x9, x9, x6
      msub x5, x9, x3, x5
      add x10, x5, x3
      cmp x8, x5
      csel x5, x10, x5, lo
      subs x10, x5, x3
      csel x0, x10, x5, hs
      ret
    ASM

-> __bdiv_mod_fold_slice(p, len, bpow, d, dinv, rslot) (i64 i64 i64 i64 i64 i64) i64
  cur = p + len * 8
  r = 0
  if len >= 16
    cur -= 128
    r_hi = __bdiv_mod_fold8_step(0, 0, cur + 64, bpow, d, dinv)
    r_lo = __bdiv_mod_fold8_step(0, 0, cur, bpow, d, dinv)
    bp8 = raw_load_u64(bpow, 64)
    while cur - p >= 128
      cur -= 128
      r_hi = __bdiv_mod_fold8_step(r_hi, bp8, cur + 64, bpow, d, dinv)
      r_lo = __bdiv_mod_fold8_step(r_lo, bp8, cur, bpow, d, dinv)
    bp7 = raw_load_u64(bpow, 56)
    p_lo = r_hi * bp7
    p_hi = __bdiv_mulhi_u64(r_hi, bp7)
    c_lo = p_lo + r_lo
    c_hi = p_hi + __rt_ult64(c_lo, p_lo)
    __bdiv_qr_preinv(c_hi, c_lo, d, dinv, rslot)
    r = raw_load_u64(rslot, 0)
  else
    cur -= 64
    r = __bdiv_mod_fold8_step(0, 0, cur, bpow, d, dinv)
  if cur > p
    cur -= 64
    r = __bdiv_mod_fold8_step(r, raw_load_u64(bpow, 56), cur, bpow, d, dinv)
  r

on arm64
  # Process the remaining quotient words from high to low. If split
  # is nonzero, the prefix reduction already supplies the remainder
  # entering the low half. Interleave the two independent recurrences,
  # keeping both remainders in registers. Each stream uses the same
  # reciprocal and two corrections as __bdiv_qr_preinv.
  fn __bdiv_normalized_words(q, a, count, d, inv, r, split, low_r) (i64 i64 i64 i64 i64 i64 i64 i64) i64
    asm <<~ASM
      cbz x6, 2f
      sub x16, x2, x6
    1:
      sub x2, x2, #1
      sub x6, x6, #1
      ldr x8, [x1, x2, lsl #3]
      ldr x9, [x1, x6, lsl #3]
      mul x10, x5, x4
      umulh x12, x5, x4
      mul x11, x7, x4
      umulh x13, x7, x4
      add x14, x5, #1
      add x15, x7, #1
      adds x10, x10, x8
      adc x12, x12, x14
      adds x11, x11, x9
      adc x13, x13, x15
      msub x5, x12, x3, x8
      msub x7, x13, x3, x9
      add x14, x5, x3
      add x15, x7, x3
      cmp x10, x5
      sbc x12, x12, xzr
      csel x5, x14, x5, lo
      cmp x11, x7
      sbc x13, x13, xzr
      csel x7, x15, x7, lo
      subs x14, x5, x3
      cinc x12, x12, hs
      csel x5, x14, x5, hs
      subs x15, x7, x3
      cinc x13, x13, hs
      csel x7, x15, x7, hs
      str x12, [x0, x2, lsl #3]
      str x13, [x0, x6, lsl #3]
      sub x16, x16, #1
      cbnz x16, 1b
      mov x2, x6
      mov x5, x7
    2:
      cbz x2, 5f
    3:
      sub x2, x2, #1
      ldr x8, [x1, x2, lsl #3]
      mul x10, x5, x4
      umulh x12, x5, x4
      add x14, x5, #1
      adds x10, x10, x8
      adc x12, x12, x14
      msub x5, x12, x3, x8
      add x14, x5, x3
      cmp x10, x5
      sbc x12, x12, xzr
      csel x5, x14, x5, lo
      subs x14, x5, x3
      csel x5, x14, x5, hs
      cbz x0, 4f
      cinc x12, x12, hs
      str x12, [x0, x2, lsl #3]
    4:
      cbnz x2, 3b
    5:
      mov x0, x5
      ret
    ASM

  # On a miss the cost of generating the powers must be recovered
  # in this call. A remainder needs fewer limbs to pay for the fold.
  fn __bdiv_fold_cold(q, n) (i64 i64) i64
    Tungsten.alwaysinline!
    on macos && arm64 with apple_m3_max
      return n >= (q == 0 ? 20 : 48) ? 1 : 0
    n >= 64 ? 1 : 0

  # A full-width divisor needs no bit normalization. For recurring
  # divisors, fold the high half once to start a second quotient stream.
  # The high stream excludes the leading word, so it can never be longer
  # than the low one. A cold divisor keeps the linear path for short inputs.
  fn __bdiv_norm_arm(q, a, n, d, cache, sc) (i64 i64 i64 i64 i64 i64) i64
    # Reuse the reciprocal slot on a hit. A hit on a reciprocal without
    # powers can occur when a shorter dividend installed the entry.
    powers = 0 ## i64
    inv = 0 ## i64
    slot = __bdiv_preinv_slot(d, cache) ## i64
    if slot >= 0
      inv = raw_load_u64(cache, 16 + slot * 8)
      if n >= (q == 0 ? 8 : 16)
        powers = __bdiv_preinv_bpow_slot(d, inv, cache, slot, sc)
    else
      inv = __bdiv_preinv_miss(d, cache)
      if __bdiv_fold_cold(q, n) != 0
        powers = __bdiv_preinv_bpow_cached(d, inv, cache, sc + 16, sc)
    # A folded remainder consumes the entire dividend, including its
    # leading limb. Only quotient and linear paths need a separate lead.
    if powers != 0 && q == 0
      return __bdiv_fold_words(a, n, powers, d, inv)
    h = raw_load_u64(a, (n - 1) * 8) ## i64
    lead = 1 - __rt_ult64(h, d) ## i64
    r = h - (d & (0 - lead)) ## i64
    if powers != 0
      m = n >> 1 ## i64
      low_r = __bdiv_fold_words(a + m * 8, n - m, powers, d, inv) ## i64
      raw_store_u64(q, (n - 1) * 8, lead)
      return __bdiv_normalized_words(q, a, n - 1, d, inv, r, m, low_r)
    if q != 0
      raw_store_u64(q, (n - 1) * 8, lead)
    __bdiv_normalized_words(q, a, n - 1, d, inv, r, 0, 0)

  # Merge the short low digit into Q << shift. Read each pair before
  # writing either word and propagate only the top part to the next pair.
  # For shifts 1..63, the low six bits of -shift give 64 - shift.
  fn __bdiv_shift_digit(q, n, shift, digit) (i64 i64 i64 i64) i64
    asm <<~ASM
      sub x4, xzr, x2
      lsr x5, x1, #1
      cbz x5, 2f
    1:
      ldp x6, x7, [x0]
      lsl x8, x6, x2
      lsr x9, x6, x4
      lsl x10, x7, x2
      orr x8, x8, x3
      lsr x3, x7, x4
      orr x10, x10, x9
      stp x8, x10, [x0], #16
      sub x5, x5, #1
      cbnz x5, 1b
    2:
      tbz x1, #0, 3f
      ldr x6, [x0]
      lsl x8, x6, x2
      orr x8, x8, x3
      str x8, [x0]
    3:
      ret
    ASM

  # A = Q * (d << shift) + r. This is also
  # A = ((Q << shift) + floor(r / d)) * d + r % d.
  # The extra digit fits in the low shift bits, so the two-stream
  # kernel can divide the original input and shift its output in
  # place. Remainder alone never needs a shifted input or quotient.
  fn __bdiv_scaled_arm(q, a, n, d, cache, sc) (i64 i64 i64 i64 i64 i64) i64
    shift = clz(d) ## i64
    r = __bdiv_norm_arm(q, a, n, d << shift, cache, sc) ## i64
    digit = shift == 1 ? 1 - __rt_ult64(r, d) : __rt_udiv64(r, d)
    if q != 0
      __bdiv_shift_digit(q, n, shift, digit)
    r - digit * d

  fn __bdiv_word_remainder(src, n, d, tls) (i64 i64 i64 i64) i64
    Tungsten.noinline!
    # Use one normalized remainder path. With zero or one leading zero
    # the residue is below 2*d, so one unsigned correction is sufficient.
    shift = clz(d) ## i64
    r = __bdiv_norm_arm(0, src, n, d << shift, __bi_div_cache(tls), tls + 15360) ## i64
    if shift <= 1
      return __rt_ult64(r, d) != 0 ? r : r - d
    __rt_urem64(r, d)

fn __bdiv_wide_preinv_cached(quotient, a, alen, d, cache) (i64 i64 i64 i64 i64) i64
  if alen <= 0
    return 0
  tls = __bi_tls(0)
  sc = tls + 15360 ## i64
  on arm64
    if d < 0
      return __bdiv_norm_arm(quotient, a, alen, d, cache, sc)
    if alen >= 8 && d > 0
      return __bdiv_scaled_arm(quotient, a, alen, d, cache, sc)
  rslot = sc
  rslot2 = sc + 8
  bpow_stack = sc + 16
  if d < 0 # bit 63 set
    dinv = __bdiv_preinv_cached(d, cache)
    if quotient != 0 && alen >= 32
      bpow = __bdiv_preinv_bpow_cached(d, dinv, cache, bpow_stack, rslot)
      hi_fold = (alen >> 1) & -8
      m = alen - hi_fold
      top = raw_load_u64(a, (alen - 1) * 8)
      q_top = 1 - __rt_ult64(top, d)
      rem_hi = top - (q_top != 0 ? d : 0)
      rem_lo = __bdiv_mod_fold_slice(a + m * 8, hi_fold, bpow, d, dinv, rslot)
      raw_store_u64(quotient, (alen - 1) * 8, q_top)
      raw_store_u64(rslot, 0, rem_hi)
      raw_store_u64(rslot2, 0, rem_lo)
      i_hi = alen - 2
      i_lo = m - 1
      while i_hi >= m + 1
        hi0 = raw_load_u64(a, i_hi * 8)
        lo0 = raw_load_u64(a, i_lo * 8)
        hi1 = raw_load_u64(a, (i_hi - 1) * 8)
        lo1 = raw_load_u64(a, (i_lo - 1) * 8)
        raw_store_u64(quotient, i_hi * 8, __bdiv_qr_preinv(raw_load_u64(rslot, 0), hi0, d, dinv, rslot))
        raw_store_u64(quotient, i_lo * 8, __bdiv_qr_preinv(raw_load_u64(rslot2, 0), lo0, d, dinv, rslot2))
        raw_store_u64(quotient, (i_hi - 1) * 8, __bdiv_qr_preinv(raw_load_u64(rslot, 0), hi1, d, dinv, rslot))
        raw_store_u64(quotient, (i_lo - 1) * 8, __bdiv_qr_preinv(raw_load_u64(rslot2, 0), lo1, d, dinv, rslot2))
        i_hi -= 2
        i_lo -= 2
      if i_hi == m
        raw_store_u64(quotient, m * 8, __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(a, m * 8), d, dinv, rslot))
        raw_store_u64(quotient, i_lo * 8, __bdiv_qr_preinv(raw_load_u64(rslot2, 0), raw_load_u64(a, i_lo * 8), d, dinv, rslot2))
        i_lo -= 1
      while i_lo >= 0
        raw_store_u64(quotient, i_lo * 8, __bdiv_qr_preinv(raw_load_u64(rslot2, 0), raw_load_u64(a, i_lo * 8), d, dinv, rslot2))
        i_lo -= 1
      return raw_load_u64(rslot2, 0)
    top = raw_load_u64(a, (alen - 1) * 8)
    q_top = 1 - __rt_ult64(top, d)
    rem = top - (q_top != 0 ? d : 0)
    raw_store_u64(rslot, 0, rem)
    if quotient != 0
      raw_store_u64(quotient, (alen - 1) * 8, q_top)
      i = alen - 2
      while i >= 1
        low_hi = raw_load_u64(a, i * 8)
        low_lo = raw_load_u64(a, (i - 1) * 8)
        raw_store_u64(quotient, i * 8, __bdiv_qr_preinv(raw_load_u64(rslot, 0), low_hi, d, dinv, rslot))
        raw_store_u64(quotient, (i - 1) * 8, __bdiv_qr_preinv(raw_load_u64(rslot, 0), low_lo, d, dinv, rslot))
        i -= 2
      if i == 0
        raw_store_u64(quotient, 0, __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(a, 0), d, dinv, rslot))
    else
      i = alen - 2
      while i >= 1
        low_hi = raw_load_u64(a, i * 8)
        low_lo = raw_load_u64(a, (i - 1) * 8)
        __bdiv_qr_preinv(raw_load_u64(rslot, 0), low_hi, d, dinv, rslot)
        __bdiv_qr_preinv(raw_load_u64(rslot, 0), low_lo, d, dinv, rslot)
        i -= 2
      if i == 0
        __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(a, 0), d, dinv, rslot)
    return raw_load_u64(rslot, 0)

  shift = clz(d)
  rshift = 64 - shift
  norm_d = d << shift
  dinv = __bdiv_preinv_cached(norm_d, cache)
  raw_store_u64(rslot, 0, __rt_lshr64(raw_load_u64(a, (alen - 1) * 8), rshift))
  i = alen - 1
  while i >= 2
    ai = raw_load_u64(a, i * 8)
    aim1 = raw_load_u64(a, (i - 1) * 8)
    aim2 = raw_load_u64(a, (i - 2) * 8)
    low_hi = (ai << shift) | __rt_lshr64(aim1, rshift)
    low_lo = (aim1 << shift) | __rt_lshr64(aim2, rshift)
    q_hi = __bdiv_qr_preinv(raw_load_u64(rslot, 0), low_hi, norm_d, dinv, rslot)
    q_lo = __bdiv_qr_preinv(raw_load_u64(rslot, 0), low_lo, norm_d, dinv, rslot)
    if quotient != 0
      raw_store_u64(quotient, i * 8, q_hi)
      raw_store_u64(quotient, (i - 1) * 8, q_lo)
    i -= 2
  while i >= 0
    low = raw_load_u64(a, i * 8) << shift
    if i > 0
      low = low | __rt_lshr64(raw_load_u64(a, (i - 1) * 8), rshift)
    qv = __bdiv_qr_preinv(raw_load_u64(rslot, 0), low, norm_d, dinv, rslot)
    if quotient != 0
      raw_store_u64(quotient, i * 8, qv)
    i -= 1
  __rt_lshr64(raw_load_u64(rslot, 0), shift)

fn __bdiv_mag_div_single_to(q, a, alen_in, d, rem_slot, cache) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.inline!
  Tungsten.export!("w_rt_mag_div_single_to", "i32(ptr,ptr,i32,i64,ptr,ptr)")
  alen = __rt_sext32(alen_in)
  if d == 0
    __alg_die_as("ZeroDivisionError", "division by zero")
  if d == 1
    if q != a && alen > 0
      raw_memcpy(q, a, alen * 8)
    raw_store_u64(rem_slot, 0, 0)
  elsif (d & (d - 1)) == 0
    shift = ctz(d)
    raw_store_u64(rem_slot, 0, alen > 0 ? (raw_load_u64(a, 0) & (d - 1)) : 0)
    i = 0
    while i < alen
      hi = i + 1 < alen ? raw_load_u64(a, (i + 1) * 8) : 0
      raw_store_u64(q, i * 8, __rt_lshr64(raw_load_u64(a, i * 8), shift) | (hi << (64 - shift)))
      i += 1
  elsif alen == 2 && d < 0
    high = raw_load_u64(a, 8)
    hq = 1 - __rt_ult64(high, d)
    r = high - (d & (0 - hq))
    dinv = __bdiv_preinv_cached(d, cache)
    raw_store_u64(rem_slot, 0, r)
    raw_store_u64(q, 8, hq)
    raw_store_u64(q, 0, __bdiv_qr_preinv(r, raw_load_u64(a, 0), d, dinv, rem_slot))
  else
    raw_store_u64(rem_slot, 0, __bdiv_wide_preinv_cached(q, a, alen, d, cache))
  if alen > 0 && raw_load_u64(q, (alen - 1) * 8) == 0
    alen -= 1
  alen

-> __bdiv_mag_div_single(a, alen, d, rem_slot) (i64 i64 i64 i64) i64
  cache = (ccall_nobox("w_rt_bn_div_preinv_thread_cache") ## i64) + 0
  q = (ccall_nobox("w_rt_bigint_alloc_raw_hot", alen ## i64) ## i64) + 0
  sz = __bdiv_mag_div_single_to(q + 16, a, alen, d, rem_slot, cache)
  raw_store_u32(q, 4, sz)
  q

# An exact inverse has an odd key. Shift out the leading one of a
# normalized divisor to give its reciprocal a disjoint even key. Zero
# means either an empty entry or a power of two, whose reciprocal
# floor((2^128 - 1) / 2^63) - 2^64 is always 2^64 - 1.
fn __bdiv_small_preinv(tls, d) (i64 i64) i64
  Tungsten.alwaysinline!
  key = d << 1
  if key == 0
    return -1
  first = raw_load_u64(tls, 32)
  if first == key
    return raw_load_u64(tls, 40)
  if raw_load_u64(tls, 48) == key
    return raw_load_u64(tls, 56)
  __bdiv_small_miss(tls, d, key)

# Computing one seed avoids the global state lookup and keeps
# the miss path separate from the caller's two inline probes.
fn __bdiv_small_miss(tls, d, key) (i64 i64 i64) i64
  Tungsten.noinline!
  v = __bdiv_invert_direct(d)
  raw_store_u64(tls, 48, raw_load_u64(tls, 32))
  raw_store_u64(tls, 56, raw_load_u64(tls, 40))
  raw_store_u64(tls, 32, key)
  raw_store_u64(tls, 40, v)
  v

# With high < d the dividend fits two words even after normalization.
# One quotient step suffices and its remainder fits a stack word.
fn __bdiv_small_21(a, d, remainder) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  shift = clz(d)
  norm = d << shift
  inv = __bdiv_small_preinv(__bi_tls_slot(0), norm)
  hi = raw_load_u64(a, 8)
  lo = raw_load_u64(a, 0)
  # Both shifts remain defined when d is already normalized.
  hi = (hi << shift) | __rt_lshr64(__rt_lshr64(lo, 1), 63 - shift)
  lo = lo << shift
  slot = stack_alloc(8)
  q = __bdiv_qr_preinv(hi, lo, norm, inv, slot)
  remainder != 0 ? __rt_lshr64(raw_load_u64(slot, 0), shift) : q

-> __bdiv_mag_div_single_small_norm(a, alen, d) (i64 i64 i64) i64
  cache = (ccall_nobox("w_rt_bn_div_preinv_thread_cache") ## i64) + 0
  cap = alen <= 2 ? 2 : 4
  q = (ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", cap ## i64) ## i64) + 0
  dinv = __bdiv_preinv_cached(d, cache)
  top = alen - 1
  high = raw_load_u64(a, top * 8)
  hq = 1 - __rt_ult64(high, d)
  rslot = __bi_tls(0) + 15360
  raw_store_u64(rslot, 0, high - (d & (0 - hq)))
  raw_store_u64(q + 16, top * 8, hq)
  if alen == 4
    raw_store_u64(q + 16, 16, __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(a, 16), d, dinv, rslot))
  if alen >= 3
    raw_store_u64(q + 16, 8, __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(a, 8), d, dinv, rslot))
  raw_store_u64(q + 16, 0, __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(a, 0), d, dinv, rslot))
  raw_store_u32(q, 4, alen - (hq == 0 ? 1 : 0))
  q

-> __bdiv_reduce_u64_recip(x, d, recip) (i64 i64 i64) i64
  q = __bdiv_mulhi_u64(x, recip)
  r = x - q * d
  if __rt_ult64(r, d) == 0
    r -= d
  r

# WMod1Plan at tls + 608 + idx * 4144: +0 d, +8 recip, +16 bmod, +24 max_power, +32 valid, +40 pow_b[0..512]
-> __bdiv_mod1_plan(d, block) (i64 i64) i64
  tls = __bi_tls(0)
  p0 = tls + 608
  p1 = tls + 4752
  plan = 0
  if raw_load_u64(p0, 32) != 0 && raw_load_u64(p0, 0) == d
    plan = p0
  elsif raw_load_u64(p1, 32) != 0 && raw_load_u64(p1, 0) == d
    plan = p1
  if plan == 0
    nxt = raw_load_u64(tls, 600)
    raw_store_u64(tls, 600, nxt + 1)
    plan = (nxt & 1) == 0 ? p0 : p1
    raw_store_u64(plan, 0, d)
    recip = __rt_udiv64(-1, d)
    rem_max = -1 - recip * d
    if rem_max == d - 1
      recip += 1
    bmod = rem_max + 1
    if bmod == d
      bmod = 0
    raw_store_u64(plan, 8, recip)
    raw_store_u64(plan, 16, bmod)
    raw_store_u64(plan, 40, 1)
    raw_store_u64(plan, 24, 0)
    raw_store_u64(plan, 32, 1)
  mp = raw_load_u64(plan, 24)
  recip = raw_load_u64(plan, 8)
  bmod = raw_load_u64(plan, 16)
  i = mp + 1
  while i <= block
    prev = raw_load_u64(plan, 40 + (i - 1) * 8)
    raw_store_u64(plan, 40 + i * 8, __bdiv_reduce_u64_recip(prev * bmod, d, recip))
    i += 1
  if mp < block
    raw_store_u64(plan, 24, block)
  plan

fn __bdiv_mod1_fold_block(a_base, pow_b, width, r_in) (i64 i64 i64 i64) u128
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %ap = inttoptr i64 %a_base to ptr
      %pp = inttoptr i64 %pow_b to ptr
      %pwg = getelementptr inbounds i64, ptr %pp, i64 %width
      %pw = load i64, ptr %pwg, align 8
      %rz = zext i64 %r_in to i128
      %pwz = zext i64 %pw to i128
      %init = mul nuw i128 %rz, %pwz
      br label %loop
    loop:
      %j = phi i64 [ 0, %entry ], [ %jn, %body ]
      %acc = phi i128 [ %init, %entry ], [ %accn, %body ]
      %cond = icmp slt i64 %j, %width
      br i1 %cond, label %body, label %exit
    body:
      %ag = getelementptr inbounds i64, ptr %ap, i64 %j
      %av = load i64, ptr %ag, align 8
      %pg = getelementptr inbounds i64, ptr %pp, i64 %j
      %pv = load i64, ptr %pg, align 8
      %az = zext i64 %av to i128
      %pz = zext i64 %pv to i128
      %pr = mul nuw i128 %az, %pz
      %accn = add nuw i128 %acc, %pr
      %jn = add i64 %j, 1
      br label %loop
    exit:
      ret i128 %acc
  IR

fn __bdiv_mag_mod_single(a, alen_in, d) (i64 i64 i64) i64
  Tungsten.inline!
  Tungsten.export!("w_rt_mag_mod_single", "i64(ptr,i32,i64)")
  alen = __rt_sext32(alen_in)
  if d == 1
    return 0
  if (d & (d - 1)) == 0
    return alen > 0 ? (raw_load_u64(a, 0) & (d - 1)) : 0
  if __rt_ule64(d, 4294967295) != 0
    if alen >= 8
      block = alen >= 512 ? 512 : (alen >= 256 ? 256 : (alen >= 128 ? 128 : (alen >= 64 ? 64 : (alen >= 32 ? 32 : (alen >= 16 ? 16 : 8)))))
      plan = __bdiv_mod1_plan(d, block)
      recip = raw_load_u64(plan, 8)
      bmod = raw_load_u64(plan, 16)
      pow_b = plan + 40
      r = 0
      pos = alen
      width = pos % block
      if width == 0
        width = block
      while pos > 0
        base = pos - width ## i64
        acc = __bdiv_mod1_fold_block(a + base * 8, pow_b, width, r) ## u128
        lo_u = (acc ## u64) ## i64
        hi_u = ((acc >> 64) ## u64) ## i64
        hi_rem = __bdiv_reduce_u64_recip(hi_u, d, recip)
        lo_rem = __bdiv_reduce_u64_recip(lo_u, d, recip)
        r = __bdiv_reduce_u64_recip(hi_rem * bmod + lo_rem, d, recip)
        pos = base
        width = block
      return r
    recip = __rt_udiv64(-1, d)
    if -1 - recip * d == d - 1
      recip += 1
    r = 0
    i = alen - 1
    while i >= 0
      ai = raw_load_u64(a, i * 8)
      r = __bdiv_reduce_u64_recip((r << 32) | __rt_lshr64(ai, 32), d, recip)
      r = __bdiv_reduce_u64_recip((r << 32) | (ai & 4294967295), d, recip)
      i -= 1
    return r
  on arm64
    if (alen >= 8 && d > 0) || (d < 0 && alen > 0)
      return __bdiv_word_remainder(a, alen ## i64, d, __bi_tls(0))
  cache = (ccall_nobox("w_rt_bn_div_preinv_thread_cache") ## i64) + 0
  if d < 0 && alen >= 16
    # For short inputs the eight reciprocal steps to set up the
    # powers only pay off if the divisor recurs.
    if alen < 64 && (cache == 0 || (raw_load_u64(cache, 0) != d && raw_load_u64(cache, 8) != d))
      return __bdiv_wide_preinv_cached(0, a, alen, d, cache)
    # A normalized divisor allows the same eight-limb fold used for
    # split division. Fold complete groups from the high end, then
    # reduce the remaining low words with the ordinary reciprocal.
    rslot = __bi_tls(0) + 15360
    dinv = __bdiv_preinv_cached(d, cache)
    bpow = __bdiv_preinv_bpow_cached(d, dinv, cache, rslot + 16, rslot)
    tail = alen & 7 ## i64
    rem = __bdiv_mod_fold_slice(a + tail * 8, alen - tail, bpow, d, dinv, rslot)
    while tail > 0
      tail -= 1
      __bdiv_qr_preinv(rem, raw_load_u64(a, tail * 8), d, dinv, rslot)
      rem = raw_load_u64(rslot, 0)
    return rem
  __bdiv_wide_preinv_cached(0, a, alen, d, cache)

# ---- Fixed 4/2, 6/3, 8/4, and Certified Triangular Quotient Kernels ----

# Writes (q0, q1, q2, r0, r1) into out5 (40B)
-> __bdiv_divmod_42_core(u, v, out5) (i64 i64 i64) i64
  v0 = raw_load_u64(v, 0)
  v1 = raw_load_u64(v, 8)
  u0 = raw_load_u64(u, 0)
  u1 = raw_load_u64(u, 8)
  u2 = raw_load_u64(u, 16)
  u3 = raw_load_u64(u, 24)
  shift = clz(v1)
  d0 = v0
  d1 = v1
  un0 = u0
  un1 = u1
  un2 = u2
  r0 = u3
  r1 = 0
  if shift != 0
    rsh = 64 - shift
    d0 = v0 << shift
    d1 = (v1 << shift) | __rt_lshr64(v0, rsh)
    un0 = u0 << shift
    un1 = (u1 << shift) | __rt_lshr64(u0, rsh)
    un2 = (u2 << shift) | __rt_lshr64(u1, rsh)
    r0 = (u3 << shift) | __rt_lshr64(u2, rsh)
    r1 = __rt_lshr64(u3, rsh)
  dinv = __bdiv_invert_pi1(d1, d0)
  sc = __bi_tls(0) + 15360
  r1s = sc
  r0s = sc + 8
  q2 = 0
  if r1 == 0
    if __rt_ult64(d1, r0) != 0 || (r0 == d1 && __rt_ult64(un2, d0) == 0)
      q2 = 1
      bw = __rt_ult64(un2, d0)
      n_r0 = un2 - d0
      r1 = r0 - d1 - bw
      r0 = n_r0
    else
      r1 = r0
      r0 = un2
    raw_store_u64(r1s, 0, r1)
    raw_store_u64(r0s, 0, r0)
  else
    q2 = __bdiv_udiv_qr_3by2(r1, r0, un2, d1, d0, dinv, r1s, r0s)
  q1 = __bdiv_udiv_qr_3by2(raw_load_u64(r1s, 0), raw_load_u64(r0s, 0), un1, d1, d0, dinv, r1s, r0s)
  q0 = __bdiv_udiv_qr_3by2(raw_load_u64(r1s, 0), raw_load_u64(r0s, 0), un0, d1, d0, dinv, r1s, r0s)
  r1 = raw_load_u64(r1s, 0)
  r0 = raw_load_u64(r0s, 0)
  if shift != 0
    r0 = __rt_lshr64(r0, shift) | (r1 << (64 - shift))
    r1 = __rt_lshr64(r1, shift)
  raw_store_u64(out5, 0, q0)
  raw_store_u64(out5, 8, q1)
  raw_store_u64(out5, 16, q2)
  raw_store_u64(out5, 24, r0)
  raw_store_u64(out5, 32, r1)
  0

-> __bdiv_mag_div_42(u, v) (i64 i64) i64
  out5 = __bi_tls(0) + 15488
  __bdiv_divmod_42_core(u, v, out5)
  q0 = raw_load_u64(out5, 0)
  q1 = raw_load_u64(out5, 8)
  q2 = raw_load_u64(out5, 16)
  q = (ccall_nobox("w_rt_bigint_alloc_raw_hot", 3 ## i64) ## i64) + 0
  raw_store_u64(q + 16, 0, q0)
  raw_store_u64(q + 16, 8, q1)
  raw_store_u64(q + 16, 16, q2)
  raw_store_u32(q, 4, q2 != 0 ? 3 : (q1 != 0 ? 2 : (q0 != 0 ? 1 : 0)))
  q

-> __bdiv_mag_mod_42(u, v) (i64 i64) i64
  out5 = __bi_tls(0) + 15488
  __bdiv_divmod_42_core(u, v, out5)
  r0 = raw_load_u64(out5, 24)
  r1 = raw_load_u64(out5, 32)
  r = (ccall_nobox("w_rt_bigint_alloc_raw_hot", 2 ## i64) ## i64) + 0
  raw_store_u64(r + 16, 0, r0)
  raw_store_u64(r + 16, 8, r1)
  raw_store_u32(r, 4, r1 != 0 ? 2 : (r0 != 0 ? 1 : 0))
  r

-> __bdiv_mag_divmod_42(u, v, q_out, r_out) (i64 i64 i64 i64) i64
  if q_out != 0 && r_out == 0
    raw_store_u64(q_out, 0, __bdiv_mag_div_42(u, v))
    return 0
  if r_out != 0 && q_out == 0
    raw_store_u64(r_out, 0, __bdiv_mag_mod_42(u, v))
    return 0
  out5 = __bi_tls(0) + 15488
  __bdiv_divmod_42_core(u, v, out5)
  if q_out != 0
    q0 = raw_load_u64(out5, 0)
    q1 = raw_load_u64(out5, 8)
    q2 = raw_load_u64(out5, 16)
    q = (ccall_nobox("w_rt_bigint_alloc_raw_hot", 3 ## i64) ## i64) + 0
    raw_store_u64(q + 16, 0, q0)
    raw_store_u64(q + 16, 8, q1)
    raw_store_u64(q + 16, 16, q2)
    raw_store_u32(q, 4, q2 != 0 ? 3 : (q1 != 0 ? 2 : (q0 != 0 ? 1 : 0)))
    raw_store_u64(q_out, 0, q)
  if r_out != 0
    r0 = raw_load_u64(out5, 24)
    r1 = raw_load_u64(out5, 32)
    r = (ccall_nobox("w_rt_bigint_alloc_raw_hot", 2 ## i64) ## i64) + 0
    raw_store_u64(r + 16, 0, r0)
    raw_store_u64(r + 16, 8, r1)
    raw_store_u32(r, 4, r1 != 0 ? 2 : (r0 != 0 ? 1 : 0))
    raw_store_u64(r_out, 0, r)
  0

# The caller supplies the active suffix of each operand. Its first
# row - 2 limbs precede the two-word remainder. The top dividend word
# is at un[row], even when the low limbs were skipped. This keeps all
# eight arguments in registers on ARM64, including the scratch address.
fn __bdiv_q_tri_digit(un, vn, row, d1, d0, dinv, cheap01, r1p) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  r0p = r1p + 8
  r1 = raw_load_u64(r1p, 0)
  r0 = raw_load_u64(r0p, 0)
  low = row - 2
  n0 = raw_load_u64(un, low * 8)
  if cheap01 != 0 && r1 == 0
    q = (__rt_ult64(d1, r0) != 0 || (r0 == d1 && __rt_ult64(n0, d0) == 0)) ? 1 : 0
    if q != 0
      bw = low > 0 ? ((ccall_nobox("w_rt_bn_sub_n", un ## i64, un ## i64, vn ## i64, low ## i64) ## i64) + 0) : 0
      rhs0 = d0 + bw
      rhs1 = d1 + __rt_ult64(rhs0, d0)
      # The prefix already compares >= before the lower subtraction.
      # Its borrow can reverse that comparison only on exact equality.
      lt = bw != 0 && r0 == d1 && n0 == d0
      if lt
        if low > 0
          ccall_nobox("w_rt_bn_add_n", un ## i64, un ## i64, vn ## i64, low ## i64)
        q = 0
      else
        b0 = __rt_ult64(n0, rhs0)
        raw_store_u64(r0p, 0, n0 - rhs0)
        raw_store_u64(r1p, 0, r0 - rhs1 - b0)
        return 1
    raw_store_u64(r1p, 0, r0)
    raw_store_u64(r0p, 0, n0)
    return q
  if __rt_ult64(r1, d1) == 0 && (r1 != d1 || __rt_ult64(r0, d0) == 0)
    raw_store_u64(un, row * 8, r1)
    raw_store_u64(un, (row - 1) * 8, r0)
    q = -1
    bw = (ccall_nobox("bn_submul_1", un ## i64, vn ## i64, row ## i64, q ## i64) ## i64) + 0
    top = raw_load_u64(un, row * 8)
    raw_store_u64(un, row * 8, top - bw)
    if __rt_ult64(top, bw) != 0
      q -= 1
      carry = (ccall_nobox("w_rt_bn_add_n", un ## i64, un ## i64, vn ## i64, row ## i64) ## i64) + 0
      raw_store_u64(un, row * 8, raw_load_u64(un, row * 8) + carry)
    raw_store_u64(r1p, 0, raw_load_u64(un, (row - 1) * 8))
    raw_store_u64(r0p, 0, raw_load_u64(un, low * 8))
    return q
  q = __bdiv_udiv_qr_3by2(r1, r0, n0, d1, d0, dinv, r1p, r0p)
  r1 = raw_load_u64(r1p, 0)
  r0 = raw_load_u64(r0p, 0)
  cy = low > 0 ? ((ccall_nobox("bn_submul_1", un ## i64, vn ## i64, low ## i64, q ## i64) ## i64) + 0) : 0
  cy1 = __rt_ult64(r0, cy)
  r0 -= cy
  cy2 = __rt_ult64(r1, cy1)
  r1 -= cy1
  if cy2 != 0
    q -= 1
    carry = low > 0 ? ((ccall_nobox("w_rt_bn_add_n", un ## i64, un ## i64, vn ## i64, low ## i64) ## i64) + 0) : 0
    s0 = r0 + d0
    c0 = __rt_ult64(s0, r0)
    s1 = s0 + carry
    c1 = c0 + __rt_ult64(s1, s0)
    r0 = s1
    r1 += d1 + c1
  raw_store_u64(r1p, 0, r1)
  raw_store_u64(r0p, 0, r0)
  q

-> __bdiv_mag_div_q_tri_cert(u, ulen, v, vlen) (i64 i64 i64 i64) i64
  if vlen < 2 || vlen > 384 || ulen != 2 * vlen
    return 0
  shift = clz(raw_load_u64(v, (vlen - 1) * 8))
  m = ulen - vlen
  d1 = 0
  d0 = 0
  if shift != 0
    rsh = 64 - shift
    d1 = (raw_load_u64(v, (vlen - 1) * 8) << shift) | __rt_lshr64(raw_load_u64(v, (vlen - 2) * 8), rsh)
    d0 = raw_load_u64(v, (vlen - 2) * 8) << shift
    if vlen > 2
      d0 = d0 | __rt_lshr64(raw_load_u64(v, (vlen - 3) * 8), rsh)
  else
    d1 = raw_load_u64(v, (vlen - 1) * 8)
    d0 = raw_load_u64(v, (vlen - 2) * 8)
  cache = __bi_tls_slot(0)
  # The reciprocal depends only on the normalized leading pair. Share
  # the per-thread remainder cache for short divisions. Longer rows
  # amortize the inverse and need no lookup or replacement traffic.
  dinv = vlen < 16 ? __bdiv_mod84_preinv(cache, d1, d0) : __bdiv_invert_pi1(d1, d0)
  # The workspace starts with the transform buffer, not the cache pool.
  workspace = __bi_workspace(__bi_pool_from_cache(cache))
  memory = workspace + 9216 # non-reentrant leaf scratch (6144B >= 193*8)
  memory_owned = 0
  if vlen > 64
    need_limbs = 3 * vlen + 1
    memory = (ccall_nobox("w_rt_bn_ws_get", need_limbs ## i64) ## i64) + 0
    if memory == 0
      memory = raw_malloc(need_limbs * 8)
      if memory == 0
        return 0
      memory_owned = 1
  un = memory
  vn_work = un + (2 * vlen + 1) * 8
  vn = v
  active_lo = vlen - 2
  if shift != 0
    rsh = 64 - shift
    vn = vn_work
    i = vlen - 1
    while i > 0
      raw_store_u64(vn_work, i * 8, (raw_load_u64(v, i * 8) << shift) | __rt_lshr64(raw_load_u64(v, (i - 1) * 8), rsh))
      i -= 1
    raw_store_u64(vn_work, 0, raw_load_u64(v, 0) << shift)
    raw_store_u64(un, ulen * 8, __rt_lshr64(raw_load_u64(u, (ulen - 1) * 8), rsh))
    i = ulen - 1
    while i > active_lo
      raw_store_u64(un, i * 8, (raw_load_u64(u, i * 8) << shift) | __rt_lshr64(raw_load_u64(u, (i - 1) * 8), rsh))
      i -= 1
    if active_lo > 0
      raw_store_u64(un, active_lo * 8, (raw_load_u64(u, active_lo * 8) << shift) | __rt_lshr64(raw_load_u64(u, (active_lo - 1) * 8), rsh))
    else
      raw_store_u64(un, 0, raw_load_u64(u, 0) << shift)
  else
    raw_memcpy(un + active_lo * 8, u + active_lo * 8, (ulen - active_lo) * 8)
    raw_store_u64(un, ulen * 8, 0)
  q = (ccall_nobox("w_rt_bigint_alloc_raw_hot", (m + 1) ## i64) ## i64) + 0
  r1p = workspace + 15360
  raw_store_u64(r1p, 0, raw_load_u64(un, ulen * 8))
  raw_store_u64(r1p, 8, raw_load_u64(un, (ulen - 1) * 8))
  # For j <= m-2 the active dividend starts at m-2 and the
  # divisor advances by one limb per digit. The first two rows
  # are full width. Each window still ends at the same high word.
  j = m
  while j >= 0
    skip = m - 2 - j
    if skip < 0
      skip = 0
    digit = __bdiv_q_tri_digit(un + (j + skip) * 8, vn + skip * 8, vlen - skip, d1, d0, dinv, j == m ? 1 : 0, r1p)
    raw_store_u64(q + 16, j * 8, digit)
    j -= 1
  wtop = raw_load_u64(r1p, 0)
  err_top = vlen - 2
  if __rt_ult64(wtop, err_top) != 0 || __rt_ult64(wtop, raw_load_u64(vn, (vlen - 1) * 8)) == 0
    ccall_nobox("w_rt_bigint_release", q ## i64)
    if memory_owned != 0
      raw_free(memory)
    return 0
  qlen = m + (raw_load_u64(q + 16, m * 8) != 0 ? 1 : 0)
  raw_store_u32(q, 4, qlen)
  if memory_owned != 0
    raw_free(memory)
  q

-> __bdiv_mag_div_q_63_cert(u, v) (i64 i64) i64
  __bdiv_mag_div_q_tri_cert(u, 6, v, 3)

-> __bdiv_mag_mod_63(u, v) (i64 i64) i64
  rslot = __bi_tls(0) + 15536
  __bdiv_knuth(u, 6, v, 3, 0, rslot)
  raw_load_u64(rslot, 0)

# The first 16 KiB hold 1024 aligned pairs of prefix words.
# The last 8 KiB hold their reciprocals at the same indices.
fn __bdiv_mod84_index(d1, d0) (i64 i64) i64
  Tungsten.alwaysinline!
  (d1 ^ d0) & 1023

# Allocate the table after eight misses. The inline pair and
# primary table slot have already missed on this prefix.
fn __bdiv_mod84_fill(pool, d1, d0) (i64 i64 i64) i64
  Tungsten.noinline!
  tab = raw_load_u64(pool, 1992)
  if tab == 0
    tab = __bi_init_storage(pool + 1992, 24576)
  index = __bdiv_mod84_index(d1, d0)
  # Equal low bits in the two prefix words cancel under XOR.
  # On consecutive misses at one index, use the high word alone.
  # The counter has already advanced, so its low bit selects the
  # previous miss. Always verify both words at the alternate slot.
  last = pool + 1944 + (raw_load_u64(pool, 1936) & 1) * 24
  if __bdiv_mod84_index(raw_load_u64(last, 0), raw_load_u64(last, 8)) == index
    index = d1 & 1023
    other = tab + index * 16
    if raw_load_u64(other, 0) == d1 && raw_load_u64(other, 8) == d0
      return raw_load_u64(tab + 16384, index * 8)
  entry = tab + index * 16
  v = __bdiv_refine_pi1(d1, d0, __bdiv_invert_direct(d1))
  raw_store_u64(entry, 0, d1)
  raw_store_u64(entry, 8, d0)
  raw_store_u64(tab + 16384, index * 8, v)
  v

# Before a thread needs its pool, an unused first inverse key lets
# us keep one normalized prefix. The second pair is an ordinary
# one-limb reciprocal. A short or exact miss that replaces it also
# sets the first key, invalidating the saved prefix. Refinement only
# subtracts up to four, so a byte suffices for the difference.
fn __bdiv_mod84_cold(cache, d1, d0) (i64 i64 i64) i64
  Tungsten.noinline!
  misses = raw_load_u8(cache, 25)
  if misses < 2
    base = __bdiv_invert_direct(d1)
    inv = __bdiv_refine_pi1(d1, d0, base)
    if misses == 0 && raw_load_u64(cache, 32) == 0
      raw_store_u64(cache, 40, d0)
      raw_store_u64(cache, 48, d1 << 1)
      raw_store_u64(cache, 56, base)
      raw_store_u8(cache, 26, base - inv)
    raw_store_u8(cache, 25, misses + 1)
    return inv
  pool = __bi_pool_from_cache(cache)
  raw_store_u64(pool, 1936, misses)
  __bdiv_mod84_miss(pool, d1, d0)

fn __bdiv_mod84_preinv(cache, d1, d0) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  pool = raw_load_u64(cache, 0)
  if pool == 0
    # The first key must still be empty for the saved prefix
    # to be valid. Compare all three words before reusing it.
    if raw_load_u8(cache, 25) == 1
      mismatch = raw_load_u64(cache, 48) ^ (d1 << 1)
      if (mismatch | raw_load_u64(cache, 32) | (raw_load_u64(cache, 40) ^ d0)) == 0
        return raw_load_u64(cache, 56) - raw_load_u8(cache, 26)
    return __bdiv_mod84_cold(cache, d1, d0)
  # Keep the two most recent misses cheap for repeated divisors.
  s0 = pool + 1944
  s1 = pool + 1968
  if raw_load_u64(s0, 0) == d1 && raw_load_u64(s0, 8) == d0
    return raw_load_u64(s0, 16)
  if raw_load_u64(s1, 0) == d1 && raw_load_u64(s1, 8) == d0
    return raw_load_u64(s1, 16)
  # A table hit needs no replacement or update to the inline pair.
  # Check both normalized words to distinguish colliding prefixes.
  # The high bit of d1 is set, so an empty entry cannot match.
  tab = raw_load_u64(pool, 1992)
  if tab != 0
    index = __bdiv_mod84_index(d1, d0)
    entry = tab + index * 16
    if raw_load_u64(entry, 0) == d1 && raw_load_u64(entry, 8) == d0
      return raw_load_u64(tab + 16384, index * 8)
  __bdiv_mod84_miss(pool, d1, d0)

# The replacement state and reciprocal computation are only needed
# after all three probes fail. Keep them off the hot path.
fn __bdiv_mod84_miss(pool, d1, d0) (i64 i64 i64) i64
  Tungsten.noinline!
  s0 = pool + 1944
  s1 = pool + 1968
  nxt = raw_load_u64(pool, 1936)
  # Keep the last two misses inline. Alternating divisors can then
  # reuse both reciprocals even if their table indices coincide.
  raw_store_u64(pool, 1936, nxt + 1)
  dst = (nxt & 1) == 0 ? s0 : s1
  dinv = nxt >= 8 ? __bdiv_mod84_fill(pool, d1, d0) : __bdiv_invert_pi1(d1, d0)
  raw_store_u64(dst, 0, d1)
  raw_store_u64(dst, 8, d0)
  raw_store_u64(dst, 16, dinv)
  dinv

on arm64
  # Usually the high word alone proves the partial dividend is
  # smaller than the divisor. On a tie compare the next word at 10
  # before deciding whether to saturate the quotient digit at 4.
  # Keep the remainder destination in x17, or zero for quotient only.
  # At the last digit, the low divisor pair times qhat is below B^3.
  # A nonzero x5 leaves at least B^3, so no borrow is possible and
  # the digit is final. With x5 zero, compare the three remaining
  # words with the low product at 6. Only the borrow matters, so
  # SBC can adjust the digit without constructing a new remainder.
  # The reciprocal estimate frees x4 for the high product.
  # R is x4..x7 (high to low), D is x11..x8. Each step consumes the
  # word at byte offset x2. Skip the fifth digit when the leading
  # words alone prove it is zero. Otherwise start with the carry in x4.
  #
  # Load the upper four words in the order needed for four digits.
  # With a carry or a high word at least as large as the divisor's,
  # label 13 shifts the window up a word for a possible fifth digit.
  # The initial high word is below the normalized divisor's high
  # word, even for a carry (at most 63 bits). On later digits CCMP
  # compares with x16, the high divisor word for an ordinary
  # reciprocal or zero for the complement path. Ordinary digits
  # loop straight to 11. At 10 compare the actual high word to
  # distinguish the complement path from a possible saturation.
  # Only exit has x2 < 0.
  # Label 11 uses the same reciprocal estimate and corrections as
  # __bdiv_udiv_qr_3by2, then subtracts the product of the low pair.
  # For an estimate e and top pair D, form N - (e + 1)D by
  # subtracting D while e is in flight, then subtracting eD.
  # Form the addback candidate before checking the estimate so
  # the first correction is branchless. Usually the high word
  # proves the remainder is below D. At 9 compare the low words
  # only on a tie, and subtract D only for an underestimate.
  # After the comparison consumes x13, load the next dividend word
  # while the estimate is corrected. Both paths into 8 supply x13.
  # Start the high products of the low pair before the low half
  # needed by the final subtraction chain.
  # A zero reciprocal (14) means D = B^2 - c, 0 < c < B, B = 2^64.
  # For high word h and low pair L the numerator is h*D + L + h*c.
  # L + (h+1)*c < B^2 + D, so its carry selects digit h+1
  # and the wrapped sum. Otherwise keep h and subtract c.
  # A borrow means the estimate was one too large (3).
  # When the top pairs match (4), R < D makes the digit B-1, B = 2^64.
  # The new remainder is D + (R-D)*B + next, with R-D in (-B^2, 0).
  fn __bdiv_divmod_84_words(q, un, vn, dinv, top, rem, r_out) (i64 i64 i64 i64 i64 i64 i64) i64
    asm <<~ASM
      ldp x8, x9, [x2]
      ldp x10, x11, [x2, #16]
      cmp x6, #0
      csel x17, x5, xzr, ne
      cmp x3, #0
      csel x16, x11, xzr, ne
      ldp x7, x6, [x1, #32]
      ldp x5, x12, [x1, #48]
      cmp x4, #0
      ccmp x12, x11, #2, eq
      b.hs 13f
      str xzr, [x0, #32]
      mov x4, x12
      mov x2, #24
    15:
      cbz x3, 14f
    11:
      mul x13, x4, x3
      umulh x12, x4, x3
      adds x13, x13, x5
      adc x12, x12, x4
      subs x6, x6, x10
      sbc x5, x5, x11
      mul x14, x12, x10
      msub x5, x12, x11, x5
      umulh x15, x12, x10
      subs x6, x6, x14
      sbc x5, x5, x15
      adds x14, x6, x10
      adc x15, x5, x11
      cmp x5, x13
      ldr x13, [x1, x2]
      cinc x12, x12, lo
      csel x6, x14, x6, hs
      csel x5, x15, x5, hs
      cmp x5, x11
      b.hs 9f
    8:
      orr x14, x17, x2
      cbz x14, 6f
      umulh x15, x12, x8
      mul x14, x12, x9
      umulh x4, x12, x9
      adds x15, x15, x14
      mul x14, x12, x8
      adc x4, x4, xzr
      subs x13, x13, x14
      sbcs x7, x7, x15
      sbcs x6, x6, x4
      sbcs x4, x5, xzr
      mov x5, x6
      mov x6, x7
      mov x7, x13
      b.lo 3f
    2:
      str x12, [x0, x2]
      subs x2, x2, #8
      ccmp x4, x16, #2, hs
      b.lo 11b
      tbz x2, #63, 10f
      cbz x17, 7f
      stp x7, x6, [x17]
      stp x5, x4, [x17, #16]
    7:
      ret
    6:
      cbnz x5, 5f
      umulh x15, x12, x8
      mul x16, x12, x9
      umulh x4, x12, x9
      mul x14, x12, x8
      adds x15, x15, x16
      adc x4, x4, xzr
      subs xzr, x13, x14
      sbcs xzr, x7, x15
      sbcs xzr, x6, x4
      sbc x12, x12, xzr
    5:
      str x12, [x0]
      ret
    3:
      sub x12, x12, #1
      adds x7, x7, x8
      adcs x6, x6, x9
      adcs x5, x5, x10
      adc x4, x4, x11
      b 2b
    13:
      mov x7, x6
      mov x6, x5
      mov x5, x12
      mov x2, #32
      b 15b
    10:
      cmp x4, x11
      b.lo 14f
      b.hi 4f
      cmp x5, x10
      b.lo 15b
    4:
      ldr x13, [x1, x2]
      mov x12, #-1
      subs x14, x7, x8
      sbc x15, x6, x9
      adds x7, x13, x8
      adcs x6, x14, x9
      adcs x5, x15, x10
      adc x4, x11, x12
      b 2b
    9:
      ccmp x6, x10, #2, eq
      b.lo 8b
      add x12, x12, #1
      subs x6, x6, x10
      sbc x5, x5, x11
      b 8b
    14:
      neg x14, x10
      mul x13, x4, x14
      umulh x15, x4, x14
      adds x13, x13, x14
      adc x15, x15, xzr
      adds x13, x13, x6
      adcs x15, x15, x5
      cinc x12, x4, hs
      csel x14, xzr, x14, hs
      subs x6, x13, x14
      sbc x5, x15, xzr
      ldr x13, [x1, x2]
      b 8b
    ASM

on !arm64
  fn __bdiv_submul_2_inline(rp, up, v) (i64 i64 i64) i64
    Tungsten.alwaysinline!
    u0 = raw_load_u64(up, 0)
    lo0 = u0 * v
    hi0 = __bdiv_mulhi_u64(u0, v)
    old0 = raw_load_u64(rp, 0)
    raw_store_u64(rp, 0, old0 - lo0)
    bw = hi0 + __rt_ult64(old0, lo0)
    u1 = raw_load_u64(up, 8)
    lo1 = u1 * v
    hi1 = __bdiv_mulhi_u64(u1, v)
    sub1 = lo1 + bw
    cy1 = __rt_ult64(sub1, lo1)
    old1 = raw_load_u64(rp, 8)
    raw_store_u64(rp, 8, old1 - sub1)
    hi1 + cy1 + __rt_ult64(old1, sub1)

  fn __bdiv_divmod_84_words(q, un, vn, dinv, top, rem, r_out) (i64 i64 i64 i64 i64 i64 i64) i64
    # The portable loop updates its eight-word dividend in place.
    if un != rem
      raw_memcpy(rem, un, 64)
      un = rem
    # Normalization uses the entire caller scratch area. The
    # saturated digit needs five words and the ordinary estimate
    # uses two of those words in the other branch.
    win = stack_alloc(40)
    r1p = win
    r0p = win + 8
    r1 = top
    r0 = raw_load_u64(un, 56)
    d1 = raw_load_u64(vn, 24)
    d0 = raw_load_u64(vn, 16)
    j = 4 ## i64
    if r1 == 0 && __rt_ult64(r0, d1) != 0
      raw_store_u64(q, 32, 0)
      r1 = r0
      r0 = raw_load_u64(un, 48)
      j = 3
    while j >= 0
      qhat = 0 ## i64
      if __rt_ult64(r1, d1) == 0 && (r1 != d1 || __rt_ult64(r0, d0) == 0)
        raw_store_u64(win, 0, raw_load_u64(un, j * 8))
        raw_store_u64(win, 8, raw_load_u64(un, (j + 1) * 8))
        raw_store_u64(win, 16, raw_load_u64(un, (j + 2) * 8))
        raw_store_u64(win, 24, r0)
        raw_store_u64(win, 32, r1)
        qhat = -1
        borrow = (ccall_nobox("bn_submul_1", win ## i64, vn ## i64, 4 ## i64, qhat ## i64) ## i64) + 0
        top = raw_load_u64(win, 32)
        raw_store_u64(win, 32, top - borrow)
        if __rt_ult64(top, borrow) != 0
          qhat -= 1
          carry = (ccall_nobox("w_rt_bn_add_n", win ## i64, win ## i64, vn ## i64, 4 ## i64) ## i64) + 0
          raw_store_u64(win, 32, raw_load_u64(win, 32) + carry)
        raw_store_u64(un, j * 8, raw_load_u64(win, 0))
        raw_store_u64(un, (j + 1) * 8, raw_load_u64(win, 8))
        r0 = raw_load_u64(win, 16)
        r1 = raw_load_u64(win, 24)
      else
        qhat = __bdiv_udiv_qr_3by2(r1, r0, raw_load_u64(un, (j + 2) * 8), d1, d0, dinv, r1p, r0p)
        r1 = raw_load_u64(r1p, 0)
        r0 = raw_load_u64(r0p, 0)
        # As on ARM64, the low product cannot borrow past a nonzero r1.
        if j == 0 && r_out == 0 && r1 != 0
          raw_store_u64(q, 0, qhat)
          return 0
        carry = __bdiv_submul_2_inline(un + j * 8, vn, qhat)
        cy1 = __rt_ult64(r0, carry)
        r0 -= carry
        cy2 = __rt_ult64(r1, cy1)
        r1 -= cy1
        if cy2 != 0
          qhat -= 1
          low_cy = (ccall_nobox("w_rt_bn_add_n", (un + j * 8) ## i64, (un + j * 8) ## i64, vn ## i64, 2 ## i64) ## i64) + 0
          s0 = r0 + d0
          c0 = __rt_ult64(s0, r0)
          s1 = s0 + low_cy
          c1 = c0 + __rt_ult64(s1, s0)
          r0 = s1
          r1 += d1 + c1
      raw_store_u64(q, j * 8, qhat)
      j -= 1
    raw_store_u64(un, 16, r0)
    raw_store_u64(un, 24, r1)
    0

# Normalize an eight-word dividend and a four-word divisor with a
# common shift in 1..63. The workspace holds U at +0 and V at +64.
# Return the ninth word of U. No divisor bits escape its top word.
on arm64
  # Variable shifts use the low six bits of the count, so -shift
  # supplies 64 - shift. Load each input once and combine adjacent
  # words in pairs, starting at the high end used for the estimate.
  fn __bdiv_normalize84(out, u, v, shift) (i64 i64 i64 i64) i64
    asm <<~ASM
      neg x4, x3
      ldp x5, x6, [x2, #0]
      ldp x7, x8, [x2, #16]
      lsl x13, x7, x3
      lsl x14, x8, x3
      lsr x15, x7, x4
      lsr x16, x6, x4
      orr x14, x14, x15
      orr x13, x13, x16
      stp x13, x14, [x0, #80]
      lsl x13, x5, x3
      lsl x14, x6, x3
      lsr x15, x5, x4
      orr x14, x14, x15
      stp x13, x14, [x0, #64]
      ldp x5, x6, [x1, #0]
      ldp x7, x8, [x1, #16]
      ldp x9, x10, [x1, #32]
      ldp x11, x12, [x1, #48]
      lsr x17, x12, x4
      lsl x13, x11, x3
      lsl x14, x12, x3
      lsr x15, x11, x4
      lsr x16, x10, x4
      orr x14, x14, x15
      orr x13, x13, x16
      stp x13, x14, [x0, #48]
      lsl x13, x9, x3
      lsl x14, x10, x3
      lsr x15, x9, x4
      lsr x16, x8, x4
      orr x14, x14, x15
      orr x13, x13, x16
      stp x13, x14, [x0, #32]
      lsl x13, x7, x3
      lsl x14, x8, x3
      lsr x15, x7, x4
      lsr x16, x6, x4
      orr x14, x14, x15
      orr x13, x13, x16
      stp x13, x14, [x0, #16]
      lsl x13, x5, x3
      lsl x14, x6, x3
      lsr x15, x5, x4
      orr x14, x14, x15
      stp x13, x14, [x0, #0]
      mov x0, x17
      ret
    ASM

on !arm64
  # Shift four words by 1..63 bits. Feed the outgoing carry directly
  # into the next group, or use it as the extra high numerator word.
  fn __bdiv_shl4(dst, src, shift, carry) (i64 i64 i64 i64) i64
    Tungsten.alwaysinline!
    rsh = 64 - shift
    a = raw_load_u64(src, 0)
    b = raw_load_u64(src, 8)
    c = raw_load_u64(src, 16)
    d = raw_load_u64(src, 24)
    raw_store_u64(dst, 0, (a << shift) | carry)
    raw_store_u64(dst, 8, (b << shift) | __rt_lshr64(a, rsh))
    raw_store_u64(dst, 16, (c << shift) | __rt_lshr64(b, rsh))
    raw_store_u64(dst, 24, (d << shift) | __rt_lshr64(c, rsh))
    __rt_lshr64(d, rsh)

  fn __bdiv_normalize84(un, u, v, shift) (i64 i64 i64 i64) i64
    Tungsten.alwaysinline!
    __bdiv_shl4(un + 64, v, shift, 0)
    carry = __bdiv_shl4(un, u, shift, 0)
    __bdiv_shl4(un + 32, u + 32, shift, carry)

# Positive magnitude division into nonescaping caller storage. The
# result is never boxed and neither input may overlap the n+1 output
# words. A negative return requests the ordinary general routine.
fn w_rt_bigint_quotient_into(dst, capacity, u, v, n) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_quotient_into")
  if (n != 1 && n != 4) || capacity <= n || dst == 0 || u == 0 || v == 0
    return -1
  d = raw_load_u64(v, (n - 1) * 8)
  if d == 0
    return -1
  shift = clz(d)
  if n == 1
    hi = raw_load_u64(u, 8)
    lo = raw_load_u64(u, 0)
    upper = 0 ## i64
    if __rt_ult64(hi, d) == 0
      upper = __rt_udiv64(hi, d)
      hi -= upper * d
    norm = d << shift
    hi = (hi << shift) | __rt_lshr64(__rt_lshr64(lo, 1), 63 - shift)
    rem = stack_alloc(8)
    lower = __bdiv_qr_preinv(hi, lo << shift, norm, __bdiv_invert_direct(norm), rem)
    raw_store_u64(dst, 0, lower)
    raw_store_u64(dst, 8, upper)
    return upper != 0 ? 2 : (lower != 0 ? 1 : 0)
  scratch = stack_alloc(96)
  un = u
  vn = v
  top = 0 ## i64
  if shift != 0
    un = scratch
    vn = scratch + 64
    top = __bdiv_normalize84(un, u, v, shift)
  high = raw_load_u64(vn, 24)
  inv = __bdiv_refine_pi1(high, raw_load_u64(vn, 16), __bdiv_invert_direct(high))
  __bdiv_divmod_84_words(dst, un, vn, inv, top, scratch, 0)
  size = 5 ## i64
  while size > 0 && raw_load_u64(dst, (size - 1) * 8) == 0
    size -= 1
  size

# With eight and four significant limbs the quotient has four or
# five limbs. Pass a constant null remainder slot so the inliner
# removes the remainder allocation and right shift from this path.
# Resolve TLS in the caller so an inlined release can share the address.
fn __bdiv_quotient_84(u, v, cache) (i64 i64 i64) i64
  __bi_box(__bdiv_core_84(u, v, 0, 1, cache))

# Only shifted inputs need normalization. When requested, the remainder
# goes in the low half of scratch even if the dividend is read directly.
fn __bdiv_mag_div_84(u, v, r_out) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  __bdiv_core_84(u, v, r_out, 0, __bi_tls_slot(0))

fn __bdiv_core_84(u, v, r_out, full_width, cache) (i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  # Eight dividend and four divisor words suffice for normalization
  # and the remainder. No need to initialize the 16 KiB workspace.
  scratch = stack_alloc(96)
  un = u
  vn = v
  top = 0 ## i64
  shift = clz(raw_load_u64(v, 24))
  if shift != 0
    un = scratch
    vn = un + 64
    top = __bdiv_normalize84(un, u, v, shift)
  q = __bi_alloc_exact_from_tls(cache, 8)
  dinv = __bdiv_mod84_preinv(cache, raw_load_u64(vn, 24), raw_load_u64(vn, 16))
  __bdiv_divmod_84_words(q + 16, un, vn, dinv, top, scratch, r_out)
  # Only boxed callers guarantee eight significant words. A raw
  # numerator can have leading zeros even when r_out is null.
  qsz = 5 ## i64
  if full_width != 0
    qsz = raw_load_u64(q, 48) == 0 ? 4 : 5
  else
    while qsz > 0 && raw_load_u64(q, 8 + qsz * 8) == 0
      qsz -= 1
  raw_store_u32(q, 4, qsz)
  if r_out != 0
    r = __bi_alloc_hot_from_tls(cache, 4)
    un = scratch
    r0 = raw_load_u64(un, 16)
    r1 = raw_load_u64(un, 24)
    if shift != 0
      rsh = 64 - shift
      u0f = raw_load_u64(un, 0)
      u1f = raw_load_u64(un, 8)
      raw_store_u64(r + 16, 0, __rt_lshr64(u0f, shift) | (u1f << rsh))
      raw_store_u64(r + 16, 8, __rt_lshr64(u1f, shift) | (r0 << rsh))
      raw_store_u64(r + 16, 16, __rt_lshr64(r0, shift) | (r1 << rsh))
      raw_store_u64(r + 16, 24, __rt_lshr64(r1, shift))
    else
      raw_store_u64(r + 16, 0, raw_load_u64(un, 0))
      raw_store_u64(r + 16, 8, raw_load_u64(un, 8))
      raw_store_u64(r + 16, 16, r0)
      raw_store_u64(r + 16, 24, r1)
    rsz = 4 ## i64
    while rsz > 0 && raw_load_u64(r + 16, (rsz - 1) * 8) == 0
      rsz -= 1
    raw_store_u32(r, 4, rsz)
    raw_store_u64(r_out, 0, r)
  q

-> __bdiv_mag_mod_84(u, v) (i64 i64) i64
  rslot = stack_alloc(8)
  q = __bdiv_mag_div_84(u, v, rslot)
  ccall_nobox("w_rt_bigint_release", q ## i64)
  raw_load_u64(rslot, 0)

# ---- Knuth Algorithm D & Burnikel–Ziegler Recursive Division ----

-> __bdiv_knuth(u, ulen, v, vlen, q_out, r_out) (i64 i64 i64 i64 i64 i64) i64
  if vlen == 0
    __alg_die_as("ZeroDivisionError", "division by zero")
  tls = __bi_tls(0)
  if vlen == 1
    rslot = tls + 15544
    rem = 0
    if q_out != 0
      q = __bdiv_mag_div_single(u, ulen, raw_load_u64(v, 0), rslot)
      raw_store_u64(q_out, 0, q)
      rem = raw_load_u64(rslot, 0)
    else
      rem = __bdiv_mag_mod_single(u, ulen, raw_load_u64(v, 0))
    if r_out != 0
      r = (ccall_nobox("w_rt_bigint_alloc", 1 ## i64) ## i64) + 0
      raw_store_u64(r + 16, 0, rem)
      raw_store_u32(r, 4, rem != 0 ? 1 : 0)
      raw_store_u64(r_out, 0, r)
    return 0
  if ulen < vlen || (ulen == vlen && __rt_sext32(ccall_nobox("w_rt_mag_cmp", u ## i64, ulen ## i64, v ## i64, vlen ## i64) ## i64) < 0)
    if q_out != 0
      q = (ccall_nobox("w_rt_bigint_alloc", 1 ## i64) ## i64) + 0
      raw_store_u32(q, 4, 0)
      raw_store_u64(q_out, 0, q)
    if r_out != 0
      r = (ccall_nobox("w_rt_bigint_alloc", ulen ## i64) ## i64) + 0
      if ulen > 0
        raw_memcpy(r + 16, u, ulen * 8)
      rsz = ulen
      while rsz > 0 && raw_load_u64(r + 16, (rsz - 1) * 8) == 0
        rsz -= 1
      raw_store_u32(r, 4, rsz)
      raw_store_u64(r_out, 0, r)
    return 0

  shift = clz(raw_load_u64(v, (vlen - 1) * 8))
  m = ulen - vlen
  d1 = 0
  d0 = 0
  if shift != 0
    rsh = 64 - shift
    d1 = (raw_load_u64(v, (vlen - 1) * 8) << shift) | __rt_lshr64(raw_load_u64(v, (vlen - 2) * 8), rsh)
    d0 = raw_load_u64(v, (vlen - 2) * 8) << shift
    if vlen > 2
      d0 = d0 | __rt_lshr64(raw_load_u64(v, (vlen - 3) * 8), rsh)
  else
    d1 = raw_load_u64(v, (vlen - 1) * 8)
    d0 = raw_load_u64(v, (vlen - 2) * 8)
  dinv = __bdiv_invert_pi1(d1, d0)

  heap_work = (ulen > 128 || vlen > 64) ? 1 : 0
  un = heap_work != 0 ? raw_malloc((ulen + 1) * 8) : (tls + 9216)
  vn = heap_work != 0 ? raw_malloc(vlen * 8) : (tls + 10248)
  if shift > 0
    rsh = 64 - shift
    i = vlen - 1
    while i > 0
      raw_store_u64(vn, i * 8, (raw_load_u64(v, i * 8) << shift) | __rt_lshr64(raw_load_u64(v, (i - 1) * 8), rsh))
      i -= 1
    raw_store_u64(vn, 0, raw_load_u64(v, 0) << shift)
    raw_store_u64(un, ulen * 8, __rt_lshr64(raw_load_u64(u, (ulen - 1) * 8), rsh))
    i = ulen - 1
    while i > 0
      raw_store_u64(un, i * 8, (raw_load_u64(u, i * 8) << shift) | __rt_lshr64(raw_load_u64(u, (i - 1) * 8), rsh))
      i -= 1
    raw_store_u64(un, 0, raw_load_u64(u, 0) << shift)
  else
    raw_memcpy(vn, v, vlen * 8)
    raw_memcpy(un, u, ulen * 8)
    raw_store_u64(un, ulen * 8, 0)

  q = q_out != 0 ? ((ccall_nobox("w_rt_bigint_alloc_raw_hot", (m + 1) ## i64) ## i64) + 0) : 0
  r1 = raw_load_u64(un, ulen * 8)
  r0 = raw_load_u64(un, (ulen - 1) * 8)
  r1p = tls + 15360
  r0p = tls + 15368
  j = m
  while j >= 0
    qhat = 0
    if __rt_ult64(r1, d1) == 0 && (r1 != d1 || __rt_ult64(r0, d0) == 0)
      raw_store_u64(un, (j + vlen) * 8, r1)
      raw_store_u64(un, (j + vlen - 1) * 8, r0)
      qhat = -1
      bw = (ccall_nobox("bn_submul_1", (un + j * 8) ## i64, vn ## i64, vlen ## i64, qhat ## i64) ## i64) + 0
      top = raw_load_u64(un, (j + vlen) * 8)
      raw_store_u64(un, (j + vlen) * 8, top - bw)
      if __rt_ult64(top, bw) != 0
        qhat -= 1
        carry = (ccall_nobox("w_rt_bn_add_n", (un + j * 8) ## i64, (un + j * 8) ## i64, vn ## i64, vlen ## i64) ## i64) + 0
        raw_store_u64(un, (j + vlen) * 8, raw_load_u64(un, (j + vlen) * 8) + carry)
      r1 = raw_load_u64(un, (j + vlen - 1) * 8)
      r0 = raw_load_u64(un, (j + vlen - 2) * 8)
    else
      qhat = __bdiv_udiv_qr_3by2(r1, r0, raw_load_u64(un, (j + vlen - 2) * 8), d1, d0, dinv, r1p, r0p)
      r1 = raw_load_u64(r1p, 0)
      r0 = raw_load_u64(r0p, 0)
      cy = vlen > 2 ? ((ccall_nobox("bn_submul_1", (un + j * 8) ## i64, vn ## i64, (vlen - 2) ## i64, qhat ## i64) ## i64) + 0) : 0
      cy1 = __rt_ult64(r0, cy)
      r0 -= cy
      cy2 = __rt_ult64(r1, cy1)
      r1 -= cy1
      if cy2 != 0
        qhat -= 1
        carry = vlen > 2 ? ((ccall_nobox("w_rt_bn_add_n", (un + j * 8) ## i64, (un + j * 8) ## i64, vn ## i64, (vlen - 2) ## i64) ## i64) + 0) : 0
        s0 = r0 + d0
        c0 = __rt_ult64(s0, r0)
        s1 = s0 + carry
        c1 = c0 + __rt_ult64(s1, s0)
        r0 = s1
        r1 += d1 + c1
    if q != 0
      raw_store_u64(q + 16, j * 8, qhat)
    j -= 1
  raw_store_u64(un, (vlen - 1) * 8, r1)
  raw_store_u64(un, (vlen - 2) * 8, r0)
  if q_out != 0
    qsz = m + 1
    while qsz > 0 && raw_load_u64(q + 16, (qsz - 1) * 8) == 0
      qsz -= 1
    raw_store_u32(q, 4, qsz)
    raw_store_u64(q_out, 0, q)
  if r_out != 0
    r = (ccall_nobox("w_rt_bigint_alloc_raw_hot", vlen ## i64) ## i64) + 0
    if shift > 0
      rsh = 64 - shift
      i = 0
      while i < vlen - 1
        raw_store_u64(r + 16, i * 8, __rt_lshr64(raw_load_u64(un, i * 8), shift) | (raw_load_u64(un, (i + 1) * 8) << rsh))
        i += 1
      raw_store_u64(r + 16, (vlen - 1) * 8, __rt_lshr64(raw_load_u64(un, (vlen - 1) * 8), shift))
    else
      raw_memcpy(r + 16, un, vlen * 8)
    rsz = vlen
    while rsz > 0 && raw_load_u64(r + 16, (rsz - 1) * 8) == 0
      rsz -= 1
    raw_store_u32(r, 4, rsz)
    raw_store_u64(r_out, 0, r)
  if heap_work != 0
    raw_free(un)
    raw_free(vn)
  0

-> __bdiv_bz_ws_get(limbs) (i64) i64
  tls = __bi_tls(0)
  cap = raw_load_u64(tls, 328)
  ws = raw_load_u64(tls, 320)
  if __rt_ult64(cap, limbs) != 0
    if ws != 0
      raw_free(ws)
    ncap = limbs + (limbs >> 1) + 64
    ws = raw_malloc(ncap * 8)
    raw_store_u64(tls, 320, ws)
    raw_store_u64(tls, 328, ws != 0 ? ncap : 0)
  ws

-> __bdiv_bz_trim(a, n_in) (i64 i64) i64
  n = n_in
  while n > 0 && raw_load_u64(a, (n - 1) * 8) == 0
    n -= 1
  n

-> __bdiv_bz_dec1(q, n) (i64 i64) i64
  i = 0
  while i < n
    old = raw_load_u64(q, i * 8)
    raw_store_u64(q, i * 8, old - 1)
    if old != 0
      break
    i += 1
  0

-> __bdiv_bz_base_div_into(u, ulen_in, v, vlen, q, qw, r, rw, skip_zero_top) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  if qw > 0
    raw_memset(q, 0, qw * 8)
  if rw > 0
    raw_memset(r, 0, rw * 8)
  ulen = __bdiv_bz_trim(u, ulen_in)
  if ulen == 0
    return 0
  if ulen < vlen || (ulen == vlen && __rt_sext32(ccall_nobox("w_rt_mag_cmp", u ## i64, ulen ## i64, v ## i64, vlen ## i64) ## i64) < 0)
    copy_n = ulen < rw ? ulen : rw
    if copy_n > 0
      raw_memcpy(r, u, copy_n * 8)
    return 0
  tls = __bi_tls(0)
  if vlen == 1
    rslot = tls + 15360
    rem = __bdiv_wide_preinv_cached(q, u, ulen, raw_load_u64(v, 0), 0)
    if rw > 0
      raw_store_u64(r, 0, rem)
    return 0

  un_heap = ulen > 260 ? 1 : 0
  vn_heap = vlen > 64 ? 1 : 0
  shift = clz(raw_load_u64(v, (vlen - 1) * 8))
  d1 = 0
  d0 = 0
  if shift != 0
    rsh = 64 - shift
    d1 = (raw_load_u64(v, (vlen - 1) * 8) << shift) | __rt_lshr64(raw_load_u64(v, (vlen - 2) * 8), rsh)
    d0 = raw_load_u64(v, (vlen - 2) * 8) << shift
    if vlen > 2
      d0 = d0 | __rt_lshr64(raw_load_u64(v, (vlen - 3) * 8), rsh)
  else
    d1 = raw_load_u64(v, (vlen - 1) * 8)
    d0 = raw_load_u64(v, (vlen - 2) * 8)
  dinv = __bdiv_invert_pi1(d1, d0)
  un = un_heap != 0 ? raw_malloc((ulen + 1) * 8) : (tls + 9216)     # 261*8 = 2088B
  vn_work = shift != 0 ? (vn_heap != 0 ? raw_malloc(vlen * 8) : (tls + 11312)) : 0
  vn = v
  if shift != 0
    rsh = 64 - shift
    i = vlen - 1
    while i > 0
      raw_store_u64(vn_work, i * 8, (raw_load_u64(v, i * 8) << shift) | __rt_lshr64(raw_load_u64(v, (i - 1) * 8), rsh))
      i -= 1
    raw_store_u64(vn_work, 0, raw_load_u64(v, 0) << shift)
    vn = vn_work
    raw_store_u64(un, ulen * 8, __rt_lshr64(raw_load_u64(u, (ulen - 1) * 8), rsh))
    i = ulen - 1
    while i > 0
      raw_store_u64(un, i * 8, (raw_load_u64(u, i * 8) << shift) | __rt_lshr64(raw_load_u64(u, (i - 1) * 8), rsh))
      i -= 1
    raw_store_u64(un, 0, raw_load_u64(u, 0) << shift)
  else
    raw_memcpy(un, u, ulen * 8)
    raw_store_u64(un, ulen * 8, 0)
  m = ulen - vlen
  if skip_zero_top != 0 && m >= qw
    m = qw - 1
  r1 = raw_load_u64(un, (m + vlen) * 8)
  r0 = raw_load_u64(un, (m + vlen - 1) * 8)
  r1p = tls + 15360
  r0p = tls + 15368
  j = m
  while j >= 0
    qhat = 0
    if __rt_ult64(r1, d1) == 0 && (r1 != d1 || __rt_ult64(r0, d0) == 0)
      raw_store_u64(un, (j + vlen) * 8, r1)
      raw_store_u64(un, (j + vlen - 1) * 8, r0)
      qhat = -1
      bw = (ccall_nobox("bn_submul_1", (un + j * 8) ## i64, vn ## i64, vlen ## i64, qhat ## i64) ## i64) + 0
      top = raw_load_u64(un, (j + vlen) * 8)
      raw_store_u64(un, (j + vlen) * 8, top - bw)
      if __rt_ult64(top, bw) != 0
        qhat -= 1
        carry = (ccall_nobox("w_rt_bn_add_n", (un + j * 8) ## i64, (un + j * 8) ## i64, vn ## i64, vlen ## i64) ## i64) + 0
        raw_store_u64(un, (j + vlen) * 8, raw_load_u64(un, (j + vlen) * 8) + carry)
      r1 = raw_load_u64(un, (j + vlen - 1) * 8)
      r0 = raw_load_u64(un, (j + vlen - 2) * 8)
    else
      qhat = __bdiv_udiv_qr_3by2(r1, r0, raw_load_u64(un, (j + vlen - 2) * 8), d1, d0, dinv, r1p, r0p)
      r1 = raw_load_u64(r1p, 0)
      r0 = raw_load_u64(r0p, 0)
      cy = vlen > 2 ? ((ccall_nobox("bn_submul_1", (un + j * 8) ## i64, vn ## i64, (vlen - 2) ## i64, qhat ## i64) ## i64) + 0) : 0
      cy1 = __rt_ult64(r0, cy)
      r0 -= cy
      cy2 = __rt_ult64(r1, cy1)
      r1 -= cy1
      if cy2 != 0
        qhat -= 1
        carry = vlen > 2 ? ((ccall_nobox("w_rt_bn_add_n", (un + j * 8) ## i64, (un + j * 8) ## i64, vn ## i64, (vlen - 2) ## i64) ## i64) + 0) : 0
        s0 = r0 + d0
        c0 = __rt_ult64(s0, r0)
        s1 = s0 + carry
        c1 = c0 + __rt_ult64(s1, s0)
        r0 = s1
        r1 += d1 + c1
    if j < qw
      raw_store_u64(q, j * 8, qhat)
    j -= 1
  raw_store_u64(un, (vlen - 1) * 8, r1)
  raw_store_u64(un, (vlen - 2) * 8, r0)
  copy_n = vlen < rw ? vlen : rw
  if shift != 0
    rsh = 64 - shift
    i = 0
    while i < copy_n
      hi = i + 1 < vlen ? raw_load_u64(un, (i + 1) * 8) : 0
      raw_store_u64(r, i * 8, __rt_lshr64(raw_load_u64(un, i * 8), shift) | (hi << rsh))
      i += 1
  elsif copy_n > 0
    raw_memcpy(r, un, copy_n * 8)
  if un_heap != 0
    raw_free(un)
  if shift != 0 && vn_heap != 0
    raw_free(vn_work)
  0

-> __bdiv_bz_d2n1n(a, b, n, q, r, sc) (i64 i64 i64 i64 i64 i64) i64
  if (n & 1) != 0 || n <= 24
    return __bdiv_bz_base_div_into(a, 2 * n, b, n, q, n, r, n, 1)
  k = n >> 1
  r1 = sc
  t3 = sc + n * 8
  sc2 = t3 + 3 * k * 8
  __bdiv_bz_d3n2n(a + k * 8, b, n, q + k * 8, r1, sc2)
  raw_memcpy(t3, a, k * 8)
  raw_memcpy(t3 + k * 8, r1, n * 8)
  __bdiv_bz_d3n2n(t3, b, n, q, r, sc2)

-> __bdiv_bz_d3n2n(a, b, n, q, r, sc) (i64 i64 i64 i64 i64 i64) i64
  k = n >> 1
  a0 = a
  a12 = a + k * 8
  blo = b
  bhi = b + k * 8
  r1 = sc
  dd = sc + (k + 1) * 8
  rh = dd + 2 * k * 8
  sc2 = rh + (2 * k + 2) * 8
  a2 = a12 + k * 8
  if __rt_sext32(ccall_nobox("w_rt_mag_cmp", a2 ## i64, __bdiv_bz_trim(a2, k) ## i64, bhi ## i64, k ## i64) ## i64) < 0
    __bdiv_bz_d2n1n(a12, bhi, k, q, r1, sc2)
    raw_store_u64(r1, k * 8, 0)
  else
    raw_memset(q, 255, k * 8)
    cy = (ccall_nobox("w_rt_bn_add_n", r1 ## i64, a12 ## i64, bhi ## i64, k ## i64) ## i64) + 0
    raw_store_u64(r1, k * 8, cy)
  qt = __bdiv_bz_trim(q, k)
  b0t = __bdiv_bz_trim(blo, k)
  dlen = 0
  if qt != 0 && b0t != 0
    ccall_nobox("w_rt_bigint_mul_dispatch", dd ## i64, q ## i64, qt ## i64, blo ## i64, b0t ## i64)
    dlen = qt + b0t
  if dlen < 2 * k
    raw_memset(dd + dlen * 8, 0, (2 * k - dlen) * 8)
  w = 2 * k + 2
  raw_memcpy(rh, a0, k * 8)
  raw_memcpy(rh + k * 8, r1, (k + 1) * 8)
  raw_store_u64(rh, (w - 1) * 8, 0)
  bw = (ccall_nobox("w_rt_bn_sub_n", rh ## i64, rh ## i64, dd ## i64, (2 * k) ## i64) ## i64) + 0
  i = 2 * k
  while bw != 0 && i < w
    old = raw_load_u64(rh, i * 8)
    raw_store_u64(rh, i * 8, old - 1)
    bw = old == 0 ? 1 : 0
    i += 1
  neg = bw
  while neg != 0
    c = (ccall_nobox("w_rt_bn_add_n", rh ## i64, rh ## i64, b ## i64, n ## i64) ## i64) + 0
    i = n
    while c != 0 && i < w
      nv = raw_load_u64(rh, i * 8) + 1
      raw_store_u64(rh, i * 8, nv)
      c = nv == 0 ? 1 : 0
      i += 1
    __bdiv_bz_dec1(q, k)
    if c != 0
      neg = 0
  raw_memcpy(r, rh, n * 8)
  0

-> __bdiv_bz_d2n1n_q(a, b, n, q, sc) (i64 i64 i64 i64 i64) i64
  if (n & 1) != 0 || n <= 24
    return __bdiv_bz_base_div_into(a, 2 * n, b, n, q, n, q, 0, 1)
  k = n >> 1
  r1 = sc
  t3 = sc + n * 8
  sc2 = t3 + 3 * k * 8
  __bdiv_bz_d3n2n(a + k * 8, b, n, q + k * 8, r1, sc2)
  raw_memcpy(t3, a, k * 8)
  raw_memcpy(t3 + k * 8, r1, n * 8)
  __bdiv_bz_d3n2n_q(t3, b, n, q, sc2)

-> __bdiv_bz_d3n2n_q(a, b, n, q, sc) (i64 i64 i64 i64 i64) i64
  k = n >> 1
  a12 = a + k * 8
  bhi = b + k * 8
  a2 = a12 + k * 8
  if __rt_sext32(ccall_nobox("w_rt_mag_cmp", a2 ## i64, __bdiv_bz_trim(a2, k) ## i64, bhi ## i64, k ## i64) ## i64) < 0
    __bdiv_bz_d2n1n_q(a12, bhi, k, q, sc)
  else
    raw_memset(q, 255, k * 8)
  0

-> __bdiv_toom_no_spin_add(delta) (i64) i64
  p = (ccall_nobox("w_rt_bn_toom_no_spin_ptr") ## i64) + 0
  raw_store_u32(p, 0, raw_load_i32(p, 0) + delta)
  0

-> __bdiv_toom_par_depth_get(dummy) (i64) i64
  p = (ccall_nobox("w_rt_bn_toom_parallel_depth_ptr") ## i64) + 0
  raw_load_i32(p, 0)

-> __bdiv_toom_par_depth_add(delta) (i64) i64
  p = (ccall_nobox("w_rt_bn_toom_parallel_depth_ptr") ## i64) + 0
  raw_store_u32(p, 0, raw_load_i32(p, 0) + delta)
  0

-> __bdiv_mag_divmod_bz(u, ulen, v, vlen, q_out, r_out) (i64 i64 i64 i64 i64 i64) i64
  shift = clz(raw_load_u64(v, (vlen - 1) * 8))
  n = vlen
  tmax = (ulen + 1 + n - 1) / n + 2
  total = n + tmax * n + 2 * n + n + tmax * n + (12 * n + 64)
  mem = __bdiv_bz_ws_get(total)
  if mem == 0
    return __bdiv_knuth(u, ulen, v, vlen, q_out, r_out)
  vn_work = mem
  un = vn_work + n * 8
  zbuf = un + tmax * n * 8
  rt = zbuf + 2 * n * 8
  qf = rt + n * 8
  sc = qf + tmax * n * 8
  raw_memset(un + ulen * 8, 0, (tmax * n - ulen) * 8)
  vn = v
  if shift > 0
    rsh = 64 - shift
    i = vlen - 1
    while i > 0
      raw_store_u64(vn_work, i * 8, (raw_load_u64(v, i * 8) << shift) | __rt_lshr64(raw_load_u64(v, (i - 1) * 8), rsh))
      i -= 1
    raw_store_u64(vn_work, 0, raw_load_u64(v, 0) << shift)
    vn = vn_work
    raw_store_u64(un, ulen * 8, __rt_lshr64(raw_load_u64(u, (ulen - 1) * 8), rsh))
    i = ulen - 1
    while i > 0
      raw_store_u64(un, i * 8, (raw_load_u64(u, i * 8) << shift) | __rt_lshr64(raw_load_u64(u, (i - 1) * 8), rsh))
      i -= 1
    raw_store_u64(un, 0, raw_load_u64(u, 0) << shift)
  else
    raw_memcpy(un, u, ulen * 8)
  ut = __bdiv_bz_trim(un, ulen + 1)
  t = (ut + n - 1) / n
  if t < 2
    t = 2
  top_blk = un + (t - 1) * n * 8
  if __rt_sext32(ccall_nobox("w_rt_mag_cmp", top_blk ## i64, __bdiv_bz_trim(top_blk, n) ## i64, vn ## i64, n ## i64) ## i64) >= 0
    t += 1
  __bdiv_toom_no_spin_add(1)
  raw_memcpy(zbuf, un + (t - 2) * n * 8, 2 * n * 8)
  i = t - 2
  while i >= 0
    __bdiv_bz_d2n1n(zbuf, vn, n, qf + i * n * 8, rt, sc)
    if i > 0
      raw_memcpy(zbuf, un + (i - 1) * n * 8, n * 8)
      raw_memcpy(zbuf + n * 8, rt, n * 8)
    i -= 1
  __bdiv_toom_no_spin_add(-1)
  if q_out != 0
    ql = __bdiv_bz_trim(qf, (t - 1) * n)
    qb = (ccall_nobox("w_rt_bigint_alloc_raw_hot", (ql > 0 ? ql : 1) ## i64) ## i64) + 0
    if ql > 0
      raw_memcpy(qb + 16, qf, ql * 8)
    raw_store_u32(qb, 4, ql)
    raw_store_u64(q_out, 0, qb)
  if r_out != 0
    rb = (ccall_nobox("w_rt_bigint_alloc_raw_hot", n ## i64) ## i64) + 0
    if shift > 0
      rsh = 64 - shift
      i = 0
      while i < n - 1
        raw_store_u64(rb + 16, i * 8, __rt_lshr64(raw_load_u64(rt, i * 8), shift) | (raw_load_u64(rt, (i + 1) * 8) << rsh))
        i += 1
      raw_store_u64(rb + 16, (n - 1) * 8, __rt_lshr64(raw_load_u64(rt, (n - 1) * 8), shift))
    else
      raw_memcpy(rb + 16, rt, n * 8)
    rsz = n
    while rsz > 0 && raw_load_u64(rb + 16, (rsz - 1) * 8) == 0
      rsz -= 1
    raw_store_u32(rb, 4, rsz)
    raw_store_u64(r_out, 0, rb)
  0

# ---- Certified Cached Reciprocal & Mulders Short Product ----

-> __bdiv_recip_reserve(mem_slot, cap_slot, need) (i64 i64 i64) i64
  cur_cap = raw_load_u64(cap_slot, 0)
  if __rt_ule64(need, cur_cap) != 0
    return 1
  next_cap = need + (need >> 1) + 16
  nxt = raw_realloc(raw_load_u64(mem_slot, 0), next_cap * 8)
  if nxt == 0
    return 0
  raw_store_u64(mem_slot, 0, nxt)
  raw_store_u64(cap_slot, 0, next_cap)
  1

-> __bdiv_mul_low(rp, rn, a_in, an_in, b_in, bn_in) (i64 i64 i64 i64 i64 i64) i64
  a = a_in
  an = an_in
  b = b_in
  bn = bn_in
  if an > bn
    a = b_in
    an = bn_in
    b = a_in
    bn = an_in
  raw_memset(rp, 0, rn * 8)
  rows = an < rn ? an : rn
  i = 0
  while i < rows
    row = bn < (rn - i) ? bn : (rn - i)
    carry = (ccall_nobox("w_rt_bn_addmul_1", (rp + i * 8) ## i64, b ## i64, row ## i64, raw_load_u64(a, i * 8) ## i64) ## i64) + 0
    p = i + row
    while carry != 0 && p < rn
      old = raw_load_u64(rp, p * 8)
      nv = old + carry
      raw_store_u64(rp, p * 8, nv)
      carry = __rt_ult64(nv, old)
      p += 1
    i += 1
  0

-> __bdiv_mulhi_base(rp, a, b, n) (i64 i64 i64 i64) i64
  # Row zero initializes two words. Each following row accumulates
  # into exactly the initialized prefix, with its carry in a fresh word.
  # Never read the stale high end of a reused reciprocal scratch buffer.
  x = raw_load_u64(a, 0)
  y = raw_load_u64(b, (n - 1) * 8)
  raw_store_u64(rp, 0, x * y)
  raw_store_u64(rp, 8, __bdiv_mulhi_u64(x, y))
  i = 1
  while i < n
    c = (ccall_nobox("w_rt_bn_addmul_1", rp ## i64, (b + (n - 1 - i) * 8) ## i64, (i + 1) ## i64, raw_load_u64(a, i * 8) ## i64) ## i64) + 0
    raw_store_u64(rp, (i + 1) * 8, c)
    i += 1
  0

-> __bdiv_mulhi_approx(rp, a, b, n, sc) (i64 i64 i64 i64 i64) i64
  if n <= 48
    return __bdiv_mulhi_base(rp, a, b, n)
  m = (n * 25) / 100
  if m < 1
    m = 1
  k = n - m
  off = k - m - 1
  ccall_nobox("w_rt_bigint_mul_dispatch", sc ## i64, (a + m * 8) ## i64, k ## i64, (b + m * 8) ## i64, k ## i64)
  raw_memcpy(rp, sc + off * 8, (n + 1) * 8)
  sub = sc
  sc2 = sc + (m + 1) * 8
  __bdiv_mulhi_approx(sub, a, b + k * 8, m, sc2)
  c = (ccall_nobox("w_rt_bn_add_n", rp ## i64, rp ## i64, sub ## i64, (m + 1) ## i64) ## i64) + 0
  p = m + 1
  while c != 0 && p <= n
    old = raw_load_u64(rp, p * 8)
    nv = old + c
    raw_store_u64(rp, p * 8, nv)
    c = __rt_ult64(nv, old)
    p += 1
  __bdiv_mulhi_approx(sub, a + k * 8, b, m, sc2)
  c = (ccall_nobox("w_rt_bn_add_n", rp ## i64, rp ## i64, sub ## i64, (m + 1) ## i64) ## i64) + 0
  p = m + 1
  while c != 0 && p <= n
    old = raw_load_u64(rp, p * 8)
    nv = old + c
    raw_store_u64(rp, p * 8, nv)
    c = __rt_ult64(nv, old)
    p += 1
  0

# WDivReciprocalCache (80B at tls + 376 + idx * 80):
#   +0 key, +8 key_cap, +16 reciprocal, +24 reciprocal_cap,
#   +32 product, +40 product_cap, +48 verification, +56 verification_cap,
#   +64 n, +72 state
-> __bdiv_mag_divmod_recip_cert(u, ulen, v, vlen, q_out, r_out) (i64 i64 i64 i64 i64 i64) i64
  if vlen > 16777216 || ulen != 2 * vlen || raw_load_u64(v, (vlen - 1) * 8) >= 0
    return 0
  if q_out != 0 && vlen < 16
    return 0
  if r_out != 0 && vlen < (q_out != 0 ? 1024 : 4)
    return 0
  tls = __bi_tls(0)
  mru = raw_load_u64(tls, 368)
  cache = tls + 376 + mru * 80
  same = (raw_load_u64(cache, 72) != 0 && raw_load_u64(cache, 64) == vlen && __rt_ule64(vlen, raw_load_u64(cache, 8)) != 0 && raw_memcmp(raw_load_u64(cache, 0), v, vlen * 8) == 0) ? 1 : 0
  if same == 0
    other_idx = mru ^ 1
    other = tls + 376 + other_idx * 80
    if raw_load_u64(other, 72) != 0 && raw_load_u64(other, 64) == vlen && __rt_ule64(vlen, raw_load_u64(other, 8)) != 0 && raw_memcmp(raw_load_u64(other, 0), v, vlen * 8) == 0
      cache = other
      same = 1
      raw_store_u64(tls, 368, other_idx)
    elsif raw_load_u64(cache, 72) != 0
      cache = other
      raw_store_u64(tls, 368, other_idx)
  if same == 0
    if __bdiv_recip_reserve(cache, cache + 8, vlen) == 0
      raw_store_u64(cache, 72, 0)
      return 0
    raw_memcpy(raw_load_u64(cache, 0), v, vlen * 8)
    raw_store_u64(cache, 64, vlen)
    raw_store_u64(cache, 72, 1)
    return 0
  state = raw_load_u64(cache, 72)
  if state < 0
    return 0
  if state == 1
    raw_store_u64(cache, 72, 2)
    return 0

  recip_len = vlen + 2
  prod_len = 3 * vlen + 7
  if __bdiv_recip_reserve(cache + 16, cache + 24, recip_len) == 0 || __bdiv_recip_reserve(cache + 32, cache + 40, prod_len) == 0
    raw_store_u64(cache, 72, -1)
    return 0
  if state == 2
    num_len = 2 * vlen + 2
    pbuf = raw_load_u64(cache, 32)
    raw_memset(pbuf, 0, num_len * 8)
    raw_store_u64(pbuf, (2 * vlen + 1) * 8, 1)
    rc_slot = tls + 15552
    raw_store_u64(rc_slot, 0, 0)
    __bdiv_mag_divmod_bz(pbuf, num_len, v, vlen, rc_slot, 0)
    recip_bi = raw_load_u64(rc_slot, 0)
    rlen = raw_load_i32(recip_bi, 4)
    if rlen <= 0 || rlen > recip_len
      ccall_nobox("w_rt_bigint_release", recip_bi ## i64)
      raw_store_u64(cache, 72, -1)
      return 0
    rbuf = raw_load_u64(cache, 16)
    raw_memcpy(rbuf, recip_bi + 16, rlen * 8)
    if rlen < recip_len
      raw_memset(rbuf + rlen * 8, 0, (recip_len - rlen) * 8)
    ccall_nobox("w_rt_bigint_release", recip_bi ## i64)
    raw_store_u64(cache, 72, 3)

  if r_out != 0 && q_out == 0 && vlen >= 4
    barrett_len = 2 * vlen + 2
    seq_prods = vlen < 768 ? 1 : 0
    on macos && arm64 with apple_m3_max
      # The equal product can use all three Karatsuba jobs at 512
      # words. The truncated upper product still runs serially here.
      seq_prods = vlen < 512 ? 1 : 0
    use_mulhi = (seq_prods != 0 && vlen >= 8) ? 1 : 0
    # The product buffer already has 3*vlen+7 words. At up to 24
    # limbs both products are base cases and cannot spawn Toom tasks.
    guard_depth = seq_prods != 0 && vlen > 24
    if __bdiv_recip_reserve(cache + 48, cache + 56, barrett_len) == 0
      return 0
    if guard_depth
      __bdiv_toom_par_depth_add(1)
    pbuf = raw_load_u64(cache, 32)
    rbuf = raw_load_u64(cache, 16)
    q3 = 0
    if use_mulhi != 0
      __bdiv_mulhi_approx(pbuf, u + (vlen - 2) * 8, rbuf, vlen + 2, pbuf + (vlen + 3) * 8)
      q3 = pbuf + 16
    else
      q1 = u + (vlen - 1) * 8
      mu = rbuf + 8
      if vlen == 4
        ccall_nobox("w_rt_bigint_mul_schoolbook_into", pbuf ## i64, q1 ## i64, 5 ## i64, mu ## i64, 5 ## i64)
      else
        ccall_nobox("w_rt_bigint_mul_dispatch", (pbuf + 16) ## i64, (q1 + 8) ## i64, vlen ## i64, (mu + 8) ## i64, vlen ## i64)
        q1_0 = raw_load_u64(q1, 0)
        mu_0 = raw_load_u64(mu, 0)
        raw_store_u64(pbuf, 0, q1_0 * mu_0)
        raw_store_u64(pbuf, 8, __bdiv_mulhi_u64(q1_0, mu_0))
        c1 = (ccall_nobox("w_rt_bn_addmul_1", (pbuf + 8) ## i64, (mu + 8) ## i64, vlen ## i64, q1_0 ## i64) ## i64) + 0
        c2 = (ccall_nobox("w_rt_bn_addmul_1", (pbuf + 8) ## i64, (q1 + 8) ## i64, vlen ## i64, mu_0 ## i64) ## i64) + 0
        pn1 = raw_load_u64(pbuf, (vlen + 1) * 8)
        s0 = pn1 + c1
        cy = __rt_ult64(s0, pn1)
        s1 = s0 + c2
        cy += __rt_ult64(s1, s0)
        raw_store_u64(pbuf, (vlen + 1) * 8, s1)
        k = vlen + 2
        while cy != 0 && k < 2 * vlen + 2
          old = raw_load_u64(pbuf, k * 8)
          nv = old + cy
          raw_store_u64(pbuf, k * 8, nv)
          cy = __rt_ult64(nv, old)
          k += 1
      q3 = pbuf + (vlen + 1) * 8
    q3_len = vlen + 1
    while q3_len > 0 && raw_load_u64(q3, (q3_len - 1) * 8) == 0
      q3_len -= 1
    vbuf = raw_load_u64(cache, 48)
    if vlen >= 25 && vlen <= 56
      __bdiv_mul_low(vbuf, vlen + 1, q3, q3_len, v, vlen)
    else
      q3_top = raw_load_u64(q3, vlen * 8)
      q3_lo_len = q3_len > vlen ? vlen : q3_len
      while q3_lo_len > 0 && raw_load_u64(q3, (q3_lo_len - 1) * 8) == 0
        q3_lo_len -= 1
      if q3_lo_len > 0
        if vlen == 4
          ccall_nobox("w_rt_bigint_mul_schoolbook_into", vbuf ## i64, q3 ## i64, q3_lo_len ## i64, v ## i64, 4 ## i64)
        else
          ccall_nobox("w_rt_bigint_mul_dispatch", vbuf ## i64, q3 ## i64, q3_lo_len ## i64, v ## i64, vlen ## i64)
      else
        raw_memset(vbuf, 0, (vlen + 1) * 8)
      raw_store_u64(vbuf, vlen * 8, raw_load_u64(vbuf, vlen * 8) + q3_top * raw_load_u64(v, 0))
    if guard_depth
      __bdiv_toom_par_depth_add(-1)
    # Reduce directly into the final n limbs. The extra high word
    # stays in a register, so an exact-size hot buffer is sufficient.
    # Equal-width unsigned comparison includes any leading zeroes.
    r = w_rt_bigint_alloc_raw_hot(vlen) ## i64
    reduced = r + 16 ## i64
    bw = w_rt_bn_sub_n(reduced, u, vbuf, vlen) ## i64
    high = raw_load_u64(u, vlen * 8) - raw_load_u64(vbuf, vlen * 8) - bw ## i64
    corr = 0
    while high != 0 || w_rt_bn_cmp_n(reduced, v, vlen) >= 0
      if corr == 2
        w_rt_bigint_release(r)
        return 0
      high -= w_rt_bn_sub_n(reduced, reduced, v, vlen)
      corr += 1
    rsz = vlen
    while rsz > 0 && raw_load_u64(r + 16, (rsz - 1) * 8) == 0
      rsz -= 1
    raw_store_u32(r, 4, rsz)
    raw_store_u64(r_out, 0, r)
    return 1

  pbuf = raw_load_u64(cache, 32)
  rbuf = raw_load_u64(cache, 16)
  rp = 0
  if vlen < 510 || __bdiv_toom_par_depth_get(0) != 0
    __bdiv_toom_par_depth_add(1)
    __bdiv_mulhi_approx(pbuf, u + (vlen - 2) * 8, rbuf, vlen + 2, pbuf + (vlen + 3) * 8)
    __bdiv_toom_par_depth_add(-1)
    rp = pbuf
  else
    ccall_nobox("w_rt_bigint_mul_dispatch", pbuf ## i64, (u + (vlen - 2) * 8) ## i64, (vlen + 2) ## i64, rbuf ## i64, recip_len ## i64)
    rp = pbuf + (vlen + 1) * 8
  if __rt_ule64(raw_load_u64(rp, 8), (vlen + 8) ^ -1) != 0
    q_limbs = rp + 16
    q_len = vlen + 1
    while q_len > 0 && raw_load_u64(q_limbs, (q_len - 1) * 8) == 0
      q_len -= 1
    if r_out != 0
      ver_len = 2 * vlen + 2
      if __bdiv_recip_reserve(cache + 48, cache + 56, ver_len) == 0
        return 0
      vbuf = raw_load_u64(cache, 48)
      q_lo_len = q_len > vlen ? vlen : q_len
      while q_lo_len > 0 && raw_load_u64(q_limbs, (q_lo_len - 1) * 8) == 0
        q_lo_len -= 1
      if q_lo_len > 0
        ccall_nobox("w_rt_bigint_mul_dispatch", vbuf ## i64, q_limbs ## i64, q_lo_len ## i64, v ## i64, vlen ## i64)
      else
        raw_memset(vbuf, 0, vlen * 8)
      r = (ccall_nobox("w_rt_bigint_alloc_raw_hot", vlen ## i64) ## i64) + 0
      ccall_nobox("w_rt_bn_sub_n", (r + 16) ## i64, u ## i64, vbuf ## i64, vlen ## i64)
      rsz = vlen
      while rsz > 0 && raw_load_u64(r + 16, (rsz - 1) * 8) == 0
        rsz -= 1
      raw_store_u32(r, 4, rsz)
      raw_store_u64(r_out, 0, r)
    if q_out != 0
      q = (ccall_nobox("w_rt_bigint_alloc_raw_hot", (vlen + 1) ## i64) ## i64) + 0
      if q_len > 0
        raw_memcpy(q + 16, q_limbs, q_len * 8)
      raw_store_u32(q, 4, q_len)
      raw_store_u64(q_out, 0, q)
    return 1
  0

# With d1 >= 2^31, q < 2^33. Dropping d0 overestimates by at
# most ceil(q/d1) <= 4. One unsigned divide and a short correction
# replace normalization and the reciprocal. Return the residue high first.
# With rem == 0, certify in registers. Return -1 if normalization or
# a lower-word check is needed. The short quotient cannot be that large.
on arm64
  # Load both leading pairs in the leaf. Keep the hardware divide
  # and correction together so callers only pass the two bases,
  # length and optional remainder slot. x11 retains n for certification.
  # A borrow needs one to four corrections. If adding 2D would
  # still leave a negative residue, take that adjustment first.
  # Keep 2D in x10:x9 so the final candidates r+D and r+2D can
  # be computed independently. Carry from r+D chooses the pair
  # and the quotient. If doubling D overflows, q was at most one,
  # so r+D must carry and the wrapped r+2D is never selected.
  fn __bdiv_short(u, v, n, rem) (i64 i64 i64 i64) i64
    asm <<~ASM
      add x0, x0, x2, lsl #3
      add x1, x1, x2, lsl #3
      mov x11, x2
      mov x4, x3
      ldp x3, x2, [x1, #-16]
      ldp x1, x0, [x0, #-16]
      lsr x7, x2, #31
      cbz x7, 5f
      udiv x5, x0, x2
      msub x6, x5, x2, x0
      umulh x7, x5, x3
      mul x8, x5, x3
      subs x1, x1, x8
      sbcs x6, x6, x7
      b.hs 2f
      sub x5, x5, #1
      adds x9, x3, x3
      adcs x10, x2, x2
      b.hs 6f
      adds x8, x1, x9
      adcs x7, x6, x10
      sub x12, x5, #2
      csel x5, x5, x12, hs
      csel x1, x1, x8, hs
      csel x6, x6, x7, hs
    6:
      adds x8, x1, x9
      adc x7, x6, x10
      adds x1, x1, x3
      adcs x6, x6, x2
      sbc x5, x5, xzr
      csel x1, x1, x8, hs
      csel x6, x6, x7, hs
    2:
      mov x0, x5
      cbz x4, 3f
      stp x6, x1, [x4]
      ret
    3:
      cbnz x6, 4f
      cmp x11, #2
      b.eq 4f
      cmp x1, x5
      b.lo 5f
    4:
      ret
    5:
      mov x0, #-1
      ret
    ASM

on !arm64
  fn __bdiv_short(u, v, n, rem) (i64 i64 i64 i64) i64
    Tungsten.alwaysinline!
    off = (n - 1) * 8
    d1 = raw_load_u64(v, off)
    if __rt_ult64(d1, 2147483648) != 0
      return -1
    d0 = raw_load_u64(v, off - 8)
    u1 = raw_load_u64(u, off)
    u0 = raw_load_u64(u, off - 8)
    q = __rt_udiv64(u1, d1)
    top = u1 - q * d1
    hi = __bdiv_mulhi_u64(d0, q)
    lo = d0 * q
    while __rt_ult64(top, hi) != 0 || (top == hi && __rt_ult64(u0, lo) != 0)
      q -= 1
      top += d1
      hi -= __rt_ult64(lo, d0)
      lo -= d0
    low = u0 - lo
    high = top - hi - __rt_ult64(u0, lo)
    if rem == 0
      return n > 2 && high == 0 && __rt_ult64(low, q) != 0 ? -1 : q
    raw_store_u64(rem, 0, high)
    raw_store_u64(rem, 8, low)
    q

fn __bdiv_normalized(u, v, off, rem) (i64 i64 i64 i64) i64
  Tungsten.noinline!
  d1 = raw_load_u64(v, off)
  d0 = raw_load_u64(v, off - 8)
  u1 = raw_load_u64(u, off)
  u0 = raw_load_u64(u, off - 8)
  # For a small leading divisor the 3-by-2 reciprocal avoids a
  # potentially long correction loop. Zero-extend a two-word input.
  shift = clz(d1)
  back = 64 - shift
  d1 = (d1 << shift) | __rt_lshr64(d0, back)
  d0 = d0 << shift
  u2 = __rt_lshr64(u1, back)
  u1 = (u1 << shift) | __rt_lshr64(u0, back)
  u0 = u0 << shift
  if off > 8
    d0 |= __rt_lshr64(raw_load_u64(v, off - 16), back)
    u0 |= __rt_lshr64(raw_load_u64(u, off - 16), back)
  q = __bdiv_udiv_qr_3by2(u2, u1, u0, d1, d0, __bdiv_invert_pi1(d1, d0), rem, rem + 8)
  if off == 8
    # Undo normalization for the exact two-word remainder.
    high = raw_load_u64(rem, 0)
    low = raw_load_u64(rem, 8)
    raw_store_u64(rem, 0, __rt_lshr64(high, shift))
    raw_store_u64(rem, 8, __rt_lshr64(low, shift) | (high << back))
  q

# With a zero second word the leading divisor pair is exactly d1 * B.
# Compute its quotient and residue before either correction or normalization.
# This estimate can use all 64 bits, including the short path's -1 sentinel.
fn __bdiv_prefix_qr(u, v, n, rem) (i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  off = (n - 1) * 8
  if raw_load_u64(v, off - 8) == 0
    d1 = raw_load_u64(v, off)
    u1 = raw_load_u64(u, off)
    q = __rt_udiv64(u1, d1)
    raw_store_u64(rem, 0, u1 - q * d1)
    raw_store_u64(rem, 8, raw_load_u64(u, off - 8))
    return q
  word = __bdiv_short(u, v, n, rem)
  if word == -1
    return __bdiv_normalized(u, v, off, rem)
  word

# Divide the top two words. In base B = 2^64 the omitted fraction of
# the divisor times q is < q, so a leading remainder >= q certifies q.
# Otherwise subtract the full product and correct at most once.
fn __bdiv_one_quotient(u, v, n, r_out) (i64 i64 i64 i64) i64
  rem = stack_alloc(16)
  q = __bdiv_prefix_qr(u, v, n, rem)
  high = raw_load_u64(rem, 0)
  low = raw_load_u64(rem, 8)
  if n == 2
    # No omitted words. The unnormalized residue is already final.
    if r_out != 0
      pair = w_rt_bigint_alloc_raw_hot(2)
      raw_store_u64(pair, 16, low)
      raw_store_u64(pair, 24, high)
      raw_store_u32(pair, 4, high != 0 ? 2 : (low != 0 ? 1 : 0))
      raw_store_u64(r_out, 0, pair)
  elsif r_out == 0
    # The estimate may use a normalized prefix. Compute the final
    # borrow of u - q*v in the original coordinates, without storing
    # a remainder. Carry <= q, so each product plus carry fits in u128.
    if high == 0 && __rt_ult64(low, q) != 0
      carry = 0 ## u64
      factor = (q ## u64) ## u128
      i = 0
      while i < n
        prod = ((raw_load_u64(v, i * 8) ## u64) ## u128) * factor + (carry ## u128)
        carry = ((prod >> 64) ## u64) + (__rt_ult64(raw_load_u64(u, i * 8), prod ## i64) ## u64)
        i += 1
      if carry != 0
        q -= 1
  else
    r = w_rt_bigint_alloc_raw_hot(n)
    # Read the dividend directly. The output is fresh, and the
    # subtract-from kernel writes every limb even for a zero quotient.
    if w_rt_bn_submul_from_1(r + 16, u, v, n, q) != 0
      q -= 1
      w_rt_bn_add_n(r + 16, r + 16, v, n)
    size = n
    while size > 0 && raw_load_u64(r + 16, (size - 1) * 8) == 0
      size -= 1
    raw_store_u32(r, 4, size)
    raw_store_u64(r_out, 0, r)
  q

# The typed caller handles the small signed result directly.
fn w_rt_bigint_try_div_equal(a, b, n) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_try_div_equal")
  Tungsten.alwaysinline!
  __bdiv_short(__bdiv_as_bigint(a) + 16, __bdiv_as_bigint(b) + 16, n, 0)

# Keep normalization, lower-word correction and a possible heap result
# outside the common short-quotient path.
fn w_rt_bigint_div_equal_slow(a, b, n, negative) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_div_equal_slow")
  Tungsten.noinline!
  u = __bdiv_as_bigint(a) + 16
  v = __bdiv_as_bigint(b) + 16
  w_rt_bigint_finish_one_limb(__bdiv_one_quotient(u, v, n, 0), negative)

# Both typed operators and the generic dispatch have already checked
# the two heap operands and their equal, nonzero lengths (n >= 2).
fn w_rt_bigint_div_equal(a, b, n, negative) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_div_equal")
  Tungsten.alwaysinline!
  word = w_rt_bigint_try_div_equal(a, b, n)
  if word != -1
    return __rt_box_int(negative != 0 ? (0 - word) : word)
  w_rt_bigint_div_equal_slow(a, b, n, negative)

fn w_rt_bigint_mod_equal(a, b, n, negative) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_mod_equal")
  aa = __bdiv_as_bigint(a)
  bb = __bdiv_as_bigint(b)
  if aa == bb
    return __rt_box_int(0)
  u = aa + 16
  v = bb + 16
  if n == 2
    # The high pair is the complete dividend. Demote small remainders
    # without first allocating and releasing a two-limb result.
    rem = stack_alloc(16)
    pair_q = __bdiv_prefix_qr(u, v, n, rem)
    if pair_q == 0
      __bdiv_mark_shared(aa)
      return a
    high = raw_load_u64(rem, 0)
    low = raw_load_u64(rem, 8)
    if high == 0
      return w_rt_bigint_finish_one_limb(low, negative)
    pair = w_rt_bigint_alloc_raw_hot_exact(2)
    raw_store_u64(pair, 16, low)
    raw_store_u64(pair, 24, high)
    raw_store_u32(pair, 4, negative != 0 ? -2 : 2)
    return __bdiv_box_bigint(pair)
  # The certificate proves u >= word * v, so no add-back is needed.
  # Ambiguous estimates still use full subtraction and correction.
  word = __bdiv_short(u, v, n, 0) ## i64
  if word == 0
    __bdiv_mark_shared(aa)
    return a
  if word != -1
    # The two-limb path returned above. Only the wide slot can fit.
    r = __bi_alloc_hot_wide(__bi_tls_slot(0), n) ## i64
    # A single subtraction avoids computing either half of each
    # product for the common equal-bit-width case.
    if word == 1
      w_rt_bn_sub_n(r + 16, u, v, n)
    else
      w_rt_bn_submul_from_1(r + 16, u, v, n, word)
    size = n ## i64
    while size > 0 && raw_load_u64(r + 16, (size - 1) * 8) == 0
      size -= 1
    raw_store_u32(r, 4, negative != 0 ? (0 - size) : size)
    if size > 1
      return __bdiv_box_bigint(r)
    return w_rt_bigint_finish_mag_sub(r)
  __bdiv_mod_equal_slow(a, b, n, negative)

fn __bdiv_mod_equal_slow(a, b, n, negative) (i64 i64 i64 i64) i64
  Tungsten.noinline!
  aa = __bdiv_as_bigint(a)
  u = aa + 16
  v = __bdiv_as_bigint(b) + 16
  off = (n - 1) * 8
  top = raw_load_u64(u, off)
  divisor = raw_load_u64(v, off)
  if __rt_ult64(top, divisor) != 0 || (top == divisor && w_rt_bn_cmp_n(u, v, n) < 0)
    __bdiv_mark_shared(aa)
    return a
  slot = stack_alloc(8)
  __bdiv_one_quotient(u, v, n, slot)
  result = raw_load_u64(slot, 0)
  if negative != 0
    raw_store_u32(result, 4, 0 - raw_load_i32(result, 4))
  w_rt_bigint_finish_mag_sub(result)

-> __bdiv_mag_divmod(u, ulen_in, v, vlen_in, q_out, r_out) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_mag_divmod", "void(ptr,i32,ptr,i32,ptr,ptr)")
  ulen = __rt_sext32(ulen_in)
  vlen = __rt_sext32(vlen_in)
  if ulen == vlen && vlen >= 2
    q = __bdiv_one_quotient(u, v, vlen, r_out)
    if q_out != 0
      result = w_rt_bigint_alloc_raw_hot(1)
      raw_store_u64(result, 16, q)
      raw_store_u32(result, 4, q == 0 ? 0 : 1)
      raw_store_u64(q_out, 0, result)
    return 0
  if raw_load_u64(v, 0) == 0 && raw_load_u64(v, (((vlen + 1) / 2) - 1) * 8) == 0
    z = 1
    while raw_load_u64(v, z * 8) == 0
      z += 1
    if ulen > z && 2 * z >= vlen
      if r_out == 0
        return __bdiv_mag_divmod(u + z * 8, ulen - z, v + z * 8, vlen - z, q_out, 0)
      slots = raw_calloc(2, 8)
      __bdiv_mag_divmod(u + z * 8, ulen - z, v + z * 8, vlen - z, q_out != 0 ? slots : 0, slots + 8)
      r2 = raw_load_u64(slots, 8)
      r2n = raw_load_i32(r2, 4)
      r = (ccall_nobox("w_rt_bigint_alloc_raw_hot", (r2n + z) ## i64) ## i64) + 0
      raw_memcpy(r + 16, u, z * 8)
      if r2n > 0
        raw_memcpy(r + 16 + z * 8, r2 + 16, r2n * 8)
      rn = r2n + z
      while rn > 0 && raw_load_u64(r + 16, (rn - 1) * 8) == 0
        rn -= 1
      raw_store_u32(r, 4, rn)
      ccall_nobox("w_rt_bigint_release", r2 ## i64)
      if q_out != 0
        raw_store_u64(q_out, 0, raw_load_u64(slots, 0))
      raw_store_u64(r_out, 0, r)
      raw_free(slots)
      return 0
  if ulen == 8 && vlen == 4 && r_out != 0 && q_out == 0
    raw_store_u64(r_out, 0, __bdiv_mag_mod_84(u, v))
    return 0
  if ulen == 8 && vlen == 4 && q_out != 0
    raw_store_u64(q_out, 0, __bdiv_mag_div_84(u, v, r_out))
    return 0
  if ulen == 4 && vlen == 2
    return __bdiv_mag_divmod_42(u, v, q_out, r_out)
  if ulen == 6 && vlen == 3 && r_out != 0 && q_out == 0
    raw_store_u64(r_out, 0, __bdiv_mag_mod_63(u, v))
    return 0
  if (q_out != 0 || r_out != 0) && __bdiv_mag_divmod_recip_cert(u, ulen, v, vlen, q_out, r_out) != 0
    return 0
  if q_out != 0 && r_out == 0
    q = __bdiv_mag_div_q_tri_cert(u, ulen, v, vlen)
    if q != 0
      raw_store_u64(q_out, 0, q)
      return 0
  if vlen >= 64 && ulen - vlen >= 24
    return __bdiv_mag_divmod_bz(u, ulen, v, vlen, q_out, r_out)
  __bdiv_knuth(u, ulen, v, vlen, q_out, r_out)

# Scaled remainder tree for decimal output. B = 2^64, D = 10^19.
# A fractional node emits floor(x * D^k / B^(k+1)) in k groups.
# One guard word makes each precision cut cost at most D^k/B^(k+1)
# < 1/B of the final group. Round away from its nearer integer
# boundary. Even k cuts cannot reach the other boundary, at least
# half a unit away. Thus rounding up cannot carry out of the fraction.
fn __bdiv_dec_inc(x, carry) (i64 i64) i64
  Tungsten.alwaysinline!
  while carry != 0
    old = raw_load_u64(x, 0)
    sum = old + carry
    raw_store_u64(x, 0, sum)
    carry = __rt_ult64(sum, old)
    x += 8
  0

# Only the low n words of x * p matter in a fractional split. For
# powers of 10^19 with their zero words removed, n = 2*m + t with
# 0 < t < m. Multiply two full m-word blocks, then only the low
# t words of p against the tail. Scratch after the result shares
# the node's 2*k words and is free before descending either child.
fn __bdiv_dec_product(out, x, n, p, m, k) (i64 i64 i64 i64 i64 i64) i64
  tail = n - 2 * m
  if tail <= 0 || tail >= m || n + 2 * m > 2 * k
    return w_rt_bigint_mul_dispatch(out, x, n, p, m)
  tmp = out + n * 8
  mid = out + m * 8
  top = mid + m * 8
  w_rt_bigint_mul_dispatch(out, x, m, p, m)
  w_rt_bigint_mul_dispatch(tmp, x + m * 8, m, p, m)
  carry = w_rt_bn_add_n(mid, mid, tmp, m)
  # An m-by-m product's high half is at most B^m - 2. Its
  # increment fits, even when all the retained tail words wrap.
  high = tmp + m * 8
  __bdiv_dec_inc(high, carry)
  # This overwrites only the low half of tmp, already added above.
  w_rt_bigint_mul_dispatch(top, x + 2 * m * 8, tail, p, tail)
  w_rt_bn_add_n(top, top, high, tail)
  0

fn __bdiv_dec_half(arg) (i64) i64
  Tungsten.export!("__w_bi_dec_half", "void(ptr)")
  __bdiv_dec_fraction(raw_load_u64(arg, 0), raw_load_u64(arg, 8), raw_load_u64(arg, 16), raw_load_u64(arg, 24), raw_load_u64(arg, 32), raw_load_u64(arg, 40), 0)

fn __bdiv_dec_half_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %job = ptrtoint ptr @__w_bi_dec_half to i64
      ret i64 %job
  IR

fn __bdiv_dec_job(arg, x, level, up, chunks, table, work) (i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  raw_store_u64(arg, 0, x)
  raw_store_u64(arg, 8, level)
  raw_store_u64(arg, 16, up)
  raw_store_u64(arg, 24, chunks)
  raw_store_u64(arg, 32, table)
  raw_store_u64(arg, 40, work)
  arg

fn __bdiv_dec_fraction(x, level, up, chunks, table, work, extra) (i64 i64 i64 i64 i64 i64 i64) i64
  k = 1 << level
  if k <= 128
    d = 0x8AC7_2304_89E8_0000 ## i64
    i = k
    p = x
    # Multiplication by D emits the next digit as carry. Fold the
    # discarded low limb and the rounding direction into the seed.
    while i > 0
      seed = __bdiv_mulhi_u64(raw_load_u64(p, 0), d) + up
      p += 8
      digit = __asm_bn_mul_1(p, p, i, d, seed)
      i -= 1
      raw_store_u64(chunks, i * 8, digit)
    return 0
  h = k >> 1
  power = raw_load_u64(table, (level - 1) * 8)
  # Only the fractional part of x * D^h is needed. Skip whole zero
  # words of D^h and the high words of x that contribute only to its
  # integer part. Keep the h+1 most significant fractional words.
  skip = (19 * h) >> 6
  used = k + 1 - skip
  __bdiv_dec_product(work, x, used, power + 16 + skip * 8, raw_load_i32(power, 4) - skip, k)
  # The leading fractional bit determines how to round the high
  # half. The low half inherits the parent's rounding direction.
  hi_up = raw_load_i64(work, (used - 1) * 8) >= 0 ? 1 : 0
  hi = x + h * 8
  lo = work + (h - skip) * 8
  __bdiv_dec_inc(hi, hi_up)
  __bdiv_dec_inc(lo, up)
  next_work = work + used * 8
  on macos && arm64 with apple_m3_max
    if extra != 0
      # The rounded inputs now occupy disjoint ranges. Each child
      # writes h groups and needs at most 2*h scratch words. Only
      # the powers are shared. Join before reusing the parent buffer.
      jobs = stack_alloc(112)
      raw_store_u64(jobs, 0, __bdiv_dec_job(jobs + 16, hi, level - 1, hi_up, chunks + h * 8, table, next_work))
      raw_store_u64(jobs, 8, __bdiv_dec_job(jobs + 64, lo, level - 1, up, chunks, table, next_work + k * 8))
      return w_rt_bn_pool_run_tasks(__bdiv_dec_half_addr(0), jobs, 2, 0)
  __bdiv_dec_fraction(hi, level - 1, hi_up, chunks + h * 8, table, next_work, 0)
  __bdiv_dec_fraction(lo, level - 1, up, chunks, table, next_work, 0)

# floor(B^(limit+k+1)/D^k) serves every n <= limit by discarding
# limit-n low words. Build only the precision needed on first use.
# One larger input expands the entry to cover its entire size class.
fn __bdiv_dec_recip(slot, level, table, n) (i64 i64 i64 i64) i64
  saved = raw_load_u64(slot, 0)
  k = 1 << level
  limit = n
  if saved != 0
    if raw_load_i64(slot, 8) >= n
      return saved
    limit = k * 2
  power = raw_load_u64(table, level * 8)
  # Keep enough of the low zero words for Burnikel-Ziegler to
  # halve the divisor down to at most 23 words. Removing all of them
  # can leave an odd divisor thousands of words long.
  skip = (19 * k) >> 6
  if k >= 128
    skip = raw_load_i32(power, 4) - 23 * (k >> 5)
  top = limit + k + 1 - skip
  num = raw_calloc(top + 1, 8)
  if num == 0
    w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("out of memory allocating decimal reciprocal")))
  raw_store_u64(num, top * 8, 1)
  qslot = stack_alloc(8)
  __bdiv_mag_divmod(num, top + 1, power + 16 + skip * 8, raw_load_i32(power, 4) - skip, qslot, 0)
  raw_free(num)
  inv = raw_load_u64(qslot, 0)
  if saved != 0
    raw_free(saved)
  raw_store_u64(slot, 0, inv)
  raw_store_u64(slot, 8, limit)
  inv

fn __bdiv_dec_scaled(a, n, chunks, table) (i64 i64 i64 i64) i64
  if n < 16
    return __bi_dec_chunks_small(a, n, chunks)
  level = 63 - clz(n)
  k = 1 << level
  slot = __bi_dec_recip_slot(__bi_pool(), level)
  inv = __bdiv_dec_recip(slot, level, table, n)
  skip = raw_load_i64(slot, 8) - n
  rn = raw_load_i32(inv, 4) - skip
  # Peak scratch beyond the product is bounded by k+1 words for the
  # fractional part plus the workspace for a half-size child.
  extra = 0
  buf = 0
  on_stack = false
  on macos && arm64 with apple_m3_max
    # A leaf consumes the product in place and never touches work.
    # Check the actual reciprocal length after dropping cached words.
    if k <= 128 && n + rn <= 256
      buf = stack_alloc(2048)
      on_stack = true
    # The second half requires its own workspace only at the root.
    # Larger trees can already submit parallel products in each half.
    if k >= 1024 && k < 4096
      extra = k
  if !on_stack
    buf = raw_malloc((n + rn + 2 * k + extra + 16) * 8)
    if buf == 0
      w_rt_die(__alg_non_sso_data_ptr(wvalue_bits("out of memory scaling decimal digits")))
  w_rt_bigint_mul_dispatch(buf, a, n, inv + 16 + 8 * skip, rn)
  # Reciprocal truncation and discarding the low n words each cost
  # less than one ulp. Adding two leaves the quotient exact and the
  # fractional part less than 2/B above the desired last group.
  x = buf + n * 8
  __bdiv_dec_inc(x, 2)
  __bdiv_dec_fraction(x, level, 1, chunks, table, x + rn * 8, extra)
  q = x + (k + 1) * 8
  qn = rn - k - 1
  while qn > 0 && raw_load_u64(q, (qn - 1) * 8) == 0
    qn -= 1
  count = k
  if qn != 0
    count += __bdiv_dec_scaled(q, qn, chunks + k * 8, table)
  if !on_stack
    raw_free(buf)
  count

# Store base-10^19 chunks least significant first. The remainder
# occupies a fixed number of chunks even if all its digits are zero.
fn __bdiv_dec_chunks(bi, n, chunks, table) (i64 i64 i64 i64) i64
  if n == 0
    return 0
  # Bound the per-thread reciprocal table to levels 4 through 13.
  # Larger inputs use ordinary division until both halves fit.
  if n < 16384
    return __bdiv_dec_scaled(bi + 16, n, chunks, table)
  level = __bi_dec_level(n)
  width = (1 ## i64) << level
  power = raw_load_u64(table, level * 8)
  slots = stack_alloc(16)
  __bdiv_mag_divmod(bi + 16, n, power + 16, raw_load_i32(power, 4), slots, slots + 8)
  hi = raw_load_u64(slots, 0)
  lo = raw_load_u64(slots, 8)
  used = __bdiv_dec_chunks(lo, raw_load_i32(lo, 4), chunks, table)
  if used < width
    raw_memset(chunks + used * 8, 0, (width - used) * 8)
  w_rt_bigint_release(lo)
  high = __bdiv_dec_chunks(hi, raw_load_i32(hi, 4), chunks + width * 8, table)
  w_rt_bigint_release(hi)
  width + high

fn w_rt_bn_decimal_chunks(bi, n, chunks) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bn_decimal_chunks")
  if n == 0
    return 0
  if n < 16
    return __bi_dec_chunks_small(bi + 16, n, chunks)
  table = stack_alloc(256)
  level = n < 16384 ? 63 - clz(n) : __bi_dec_level(n)
  if n < 32
    # A first, short conversion costs less than building a power
    # table and a reciprocal. Mark this class as seen with -1.
    # Larger values amortize the reciprocal over more groups.
    slot = __bi_dec_recip_slot(__bi_pool(), level)
    if raw_load_i64(slot, 8) == 0
      raw_store_u64(slot, 8, -1)
      return __bi_dec_chunks_small(bi + 16, n, chunks)
  # A cached power implies that the complete prefix is initialized.
  # Borrow the per-thread table directly for these read-only conversions.
  if level <= 12
    cached = __bi_pool() + 1832
    if raw_load_u64(cached, level * 8) != 0
      return __bdiv_dec_scaled(bi + 16, n, chunks, cached)
  # Level 13 is the first power beyond the persistent power table.
  # Once its reciprocal has sufficient precision, only the half-size
  # powers are needed to split the fraction.
  if n < 16384 && level == 13 && raw_load_i64(__bi_dec_recip_slot(__bi_pool(), 13), 8) >= n
    level -= 1
  __bi_dec_powers(table, level)
  used = __bdiv_dec_chunks(bi, n, chunks, table)
  __bi_dec_release_powers(table, level)
  used

# ---- Hensel / Jebelean Exact Division ----

on arm64
  # Solve D*Q = R modulo B^n for odd D, even n >= 2 and inv = 1/D mod B.
  # The first two residual words give q0 and q1 (x2, x3). Subtracting
  # q0*d0 cancels r0 exactly. Its high word plus q0*d1 is the only
  # correction needed before multiplying r1 by inv. Then q1*d0 cancels
  # that corrected word exactly, so its low half causes no borrow.
  #
  # At 2, x16 and x17 carry the two independent multiply-subtracts.
  # For a residual block starting at j, the first uses d[j..j+3] and
  # the second uses d[j-1..j+2]. Keep d[j-1] in x26 across blocks.
  # At 3 only two words remain. Drop both high halves above precision.
  fn __bdiv_exact_pairs(q, r, d, n, inv) (i64 i64 i64 i64 i64) i64
    asm <<~ASM
      stp x19, x20, [sp, #-64]!
      stp x21, x22, [sp, #16]
      stp x23, x24, [sp, #32]
      stp x25, x26, [sp, #48]
      mov x19, x0
      mov x20, x1
      mov x21, x2
      mov x22, x3
      mov x23, x4
      ldp x24, x25, [x21]
    1:
      ldp x4, x5, [x20], #16
      mul x2, x4, x23
      mov x0, x20
      add x1, x21, #16
      umulh x6, x2, x24
      mul x7, x2, x25
      umulh x16, x2, x25
      adds x6, x6, x7
      adc x16, x16, xzr
      subs x5, x5, x6
      mul x3, x5, x23
      cinc x16, x16, lo
      sub x22, x22, #2
      stp x2, x3, [x19], #16
      cbz x22, 4f
      mov x26, x25
      umulh x17, x3, x24
      lsr x7, x22, #2
      cbz x7, 3f
    2:
      ldp x4, x5, [x1], #32
      mul x8, x4, x2
      umulh x12, x4, x2
      mul x9, x5, x2
      umulh x13, x5, x2
      adds x8, x8, x16
      ldp x6, x16, [x1, #-16]
      mul x10, x6, x2
      umulh x14, x6, x2
      adcs x9, x9, x12
      mul x11, x16, x2
      umulh x15, x16, x2
      adcs x10, x10, x13
      adcs x11, x11, x14
      adc x15, x15, xzr
      mul x12, x26, x3
      umulh x13, x26, x3
      mov x26, x16
      mul x14, x4, x3
      umulh x4, x4, x3
      adds x12, x12, x17
      mul x16, x5, x3
      umulh x17, x5, x3
      adcs x14, x14, x13
      mul x5, x6, x3
      umulh x13, x6, x3
      adcs x16, x16, x4
      adcs x5, x5, x17
      adc x17, x13, xzr
      ldp x4, x6, [x0]
      subs x8, x4, x8
      sbcs x9, x6, x9
      ldp x4, x6, [x0, #16]
      sbcs x10, x4, x10
      sbcs x11, x6, x11
      cinc x15, x15, lo
      subs x8, x8, x12
      sbcs x9, x9, x14
      sbcs x10, x10, x16
      sbcs x11, x11, x5
      cinc x17, x17, lo
      mov x16, x15
      stp x8, x9, [x0], #32
      stp x10, x11, [x0, #-16]
      sub x7, x7, #1
      cbnz x7, 2b
      tbz w22, #1, 1b
    3:
      ldp x4, x5, [x1]
      mul x8, x4, x2
      umulh x9, x4, x2
      mul x10, x26, x3
      umulh x11, x26, x3
      madd x9, x5, x2, x9
      madd x11, x4, x3, x11
      adds x8, x8, x16
      adc x9, x9, xzr
      ldp x4, x5, [x0]
      adds x10, x10, x17
      adc x11, x11, xzr
      subs x4, x4, x8
      sbc x5, x5, x9
      subs x4, x4, x10
      sbc x5, x5, x11
      stp x4, x5, [x0]
      b 1b
    4:
      mov x0, xzr
      ldp x25, x26, [sp, #48]
      ldp x23, x24, [sp, #32]
      ldp x21, x22, [sp, #16]
      ldp x19, x20, [sp], #64
      ret
    ASM

  # Four quotient words from an eight-word dividend. For an even
  # divisor shift both operands in registers before the triangular
  # solve. Only the dividend has a fifth word to shift in.
  #
  # Both kernels normalize before probing the inverse cache. In
  # the four-word kernel, preserve x12 and x1 through the shift.
  # Normalize the low divisor word first so its cache lookup and
  # inverse calculation need not wait for the shifted dividend.
  # On a primary miss, start the inverse seed in x2 while loading
  # the second key. Only a hit needs its inverse. Keep both pairs
  # in place on alternating hits. On a double miss, demote x12,x1
  # and refine (3*d) XOR 2 from five correct bits to 64 with four
  # Newton steps. Separate stores let the next probe read the
  # four-limb key independently of the inverse being computed.
  #
  # Once the second SUBS has canceled a column, start multiplying
  # the next quotient word. MUL preserves the borrow flag for SBCS
  # and the remaining products still use the previous quotient.
  #
  # Both kernels take raw BigInt addresses and fold the header into
  # the offsets. The caller has already checked the low divisor word
  # for zero. Keep it in x4 and load only the remaining divisor words.
  # In this kernel the dividend starts in x8,x5,x6,x7.
  # Pass the four-word divisor first so its address register can
  # hold the inverse while x2 still addresses the fifth input word.
  fn __bdiv_exact_four(q, b, a, tls, low) (i64 i64 i64 i64 i64) i64
    asm <<~ASM
      ldr x9, [x1, #24]
      ldp x10, x11, [x1, #32]
      ldr x12, [x3, #32]
      ldr x1, [x3, #40]
      ldp x8, x5, [x2, #16]
      ldp x6, x7, [x2, #32]
      tbz x4, #0, 2f
    1:
      cmp x12, x4
      b.eq 4f
      ldr x13, [x3, #48]
      add x2, x4, x4, lsl #1
      eor x2, x2, #2
      cmp x13, x4
      b.ne 7f
      ldr x1, [x3, #56]
    4:
      mul x8, x8, x1
      umulh x12, x8, x4
      mul x13, x8, x9
      umulh x14, x8, x9
      mul x15, x8, x10
      umulh x16, x8, x10
      mul x17, x8, x11
      subs x5, x5, x12
      sbcs x6, x6, x14
      sbc x7, x7, x16
      subs x5, x5, x13
      mul x5, x5, x1
      sbcs x6, x6, x15
      sbc x7, x7, x17
      umulh x12, x5, x4
      mul x13, x5, x9
      umulh x14, x5, x9
      mul x15, x5, x10
      stp x8, x5, [x0, #16]
      subs x6, x6, x12
      sbc x7, x7, x14
      subs x6, x6, x13
      mul x6, x6, x1
      sbc x7, x7, x15
      umulh x12, x6, x4
      msub x7, x6, x9, x7
      sub x7, x7, x12
      mul x7, x7, x1
      stp x6, x7, [x0, #32]
      mov x0, x7
      ret
    2:
      rbit x16, x4
      clz x16, x16
      ldr x14, [x2, #48]
      neg x13, x16
      lsr x4, x4, x16
      lsl x15, x9, x13
      orr x4, x4, x15
      lsr x8, x8, x16
      lsl x15, x5, x13
      orr x8, x8, x15
      lsr x5, x5, x16
      lsl x15, x6, x13
      orr x5, x5, x15
      lsr x6, x6, x16
      lsl x15, x7, x13
      orr x6, x6, x15
      lsr x7, x7, x16
      lsl x15, x14, x13
      orr x7, x7, x15
      lsr x9, x9, x16
      lsl x15, x10, x13
      orr x9, x9, x15
      lsr x10, x10, x16
      lsl x15, x11, x13
      orr x10, x10, x15
      lsr x11, x11, x16
      b 1b
    7:
      mov x14, #1
      msub x13, x4, x2, x14
      stp x12, x1, [x3, #48]
      str x4, [x3, #32]
      madd x1, x2, x13, x2
      mul x13, x13, x13
      madd x1, x1, x13, x1
      mul x13, x13, x13
      madd x1, x1, x13, x1
      mul x13, x13, x13
      madd x1, x1, x13, x1
      str x1, [x3, #40]
      b 4b
    ASM

  # Eight-word quotient of a sixteen-word dividend. Keep the residual
  # in x12,x5..x11 and the divisor in x4,x13..x17,x19,x20. Each quotient
  # word cancels the current low word exactly. Subtract the high and
  # low products in separate borrow chains, dropping carries past
  # word seven. For even divisors only the dividend needs a ninth word.
  # For odd divisors, start the inverse lookup before loading the
  # last divisor pair. Even divisors need that pair for normalization.
  # The comparison on x5 survives the odd/even test and normalization.
  # At 5 the inline cache still holds full (key, inverse) pairs. Its
  # second entry holds no odd key or solve8 would have promoted the cache.
  #
  # The promoted table holds only inverses. Bits 4..14 of the normalized
  # divisor select a 16-byte set. A candidate is valid exactly when its
  # product with that odd word is 1 modulo 2^64. This checks the whole
  # word, rejects empty (zero) entries and doubles capacity at 32 KiB.
  # At 6 start the quotient in x22 while checking the first candidate.
  # Keep x12 for the second candidate or a refill. On either kind of
  # miss, demote the old entry and point x3 at the inverse slot for 3.
  # Store the first quotient word independently so a caller can
  # read it without waiting for the second multiply chain.
  # In the two longest rows, issue the low product with x13 alongside
  # the first high product. Keep it in x22 while the high borrow chain
  # runs so the next quotient word can start as soon as that chain ends.
  # From the third quotient word on, the first two words have been
  # stored and the high divisor word is dead. Reuse x12 for the
  # next high product while the previous borrow chain finishes, and
  # x20 for the low product with x13. UMULH preserves the carry flag.
  fn __bdiv_exact_eight(q, a, b, tls, low, table) (i64 i64 i64 i64 i64 i64) i64
    asm <<~ASM
      stp x19, x20, [sp, #-32]!
      stp x21, x22, [sp, #16]
      cmp x5, #0
      add x3, x3, #32
      csel x3, x3, x5, eq
      ldp x12, x5, [x1, #16]
      ldr x13, [x2, #24]
      ldp x6, x7, [x1, #32]
      ldp x14, x15, [x2, #32]
      ldp x8, x9, [x1, #48]
      ldp x16, x17, [x2, #48]
      ldp x10, x11, [x1, #64]
      tbz x4, #0, 2f
      b.eq 9f
      and x1, x4, #32752
      add x3, x3, x1
      ldp x21, x1, [x3]
      ldp x19, x20, [x2, #64]
    6:
      mul x2, x4, x21
      mul x22, x12, x21
      cmp x2, #1
      b.eq 8f
      mul x2, x4, x1
      cmp x2, #1
      b.ne 7f
      mov x21, x1
    4:
      mul x22, x12, x21
    8:
      mov x12, x22
      str x12, [x0, #16]
      umulh x1, x12, x4
      mul x22, x12, x13
      umulh x2, x12, x13
      umulh x3, x12, x14
      subs x5, x5, x1
      sbcs x6, x6, x2
      sbcs x7, x7, x3
      umulh x1, x12, x15
      umulh x2, x12, x16
      umulh x3, x12, x17
      sbcs x8, x8, x1
      sbcs x9, x9, x2
      sbcs x10, x10, x3
      umulh x1, x12, x19
      sbc x11, x11, x1
      mul x1, x12, x14
      mul x2, x12, x15
      mul x3, x12, x16
      subs x5, x5, x22
      mul x5, x5, x21
      sbcs x6, x6, x1
      sbcs x7, x7, x2
      sbcs x8, x8, x3
      mul x1, x12, x17
      mul x2, x12, x19
      mul x3, x12, x20
      sbcs x9, x9, x1
      sbcs x10, x10, x2
      sbc x11, x11, x3
      str x5, [x0, #24]
      umulh x1, x5, x4
      mul x22, x5, x13
      umulh x2, x5, x13
      umulh x3, x5, x14
      subs x6, x6, x1
      sbcs x7, x7, x2
      sbcs x8, x8, x3
      umulh x1, x5, x15
      umulh x2, x5, x16
      umulh x3, x5, x17
      sbcs x9, x9, x1
      sbcs x10, x10, x2
      sbc x11, x11, x3
      mul x1, x5, x14
      mul x2, x5, x15
      mul x3, x5, x16
      subs x6, x6, x22
      mul x6, x6, x21
      umulh x12, x6, x4
      sbcs x7, x7, x1
      sbcs x8, x8, x2
      sbcs x9, x9, x3
      mul x1, x5, x17
      mul x2, x5, x19
      sbcs x10, x10, x1
      sbc x11, x11, x2
      mul x20, x6, x13
      umulh x2, x6, x13
      umulh x3, x6, x14
      umulh x22, x6, x15
      subs x7, x7, x12
      sbcs x8, x8, x2
      sbcs x9, x9, x3
      sbcs x10, x10, x22
      umulh x1, x6, x16
      sbc x11, x11, x1
      mul x2, x6, x14
      mul x3, x6, x15
      mul x22, x6, x16
      subs x7, x7, x20
      mul x7, x7, x21
      umulh x12, x7, x4
      sbcs x8, x8, x2
      sbcs x9, x9, x3
      sbcs x10, x10, x22
      mul x1, x6, x17
      sbc x11, x11, x1
      stp x6, x7, [x0, #32]
      mul x20, x7, x13
      umulh x2, x7, x13
      umulh x3, x7, x14
      umulh x22, x7, x15
      subs x8, x8, x12
      sbcs x9, x9, x2
      sbcs x10, x10, x3
      sbc x11, x11, x22
      mul x2, x7, x14
      mul x3, x7, x15
      mul x22, x7, x16
      subs x8, x8, x20
      mul x8, x8, x21
      umulh x12, x8, x4
      sbcs x9, x9, x2
      sbcs x10, x10, x3
      sbc x11, x11, x22
      mul x20, x8, x13
      umulh x2, x8, x13
      umulh x3, x8, x14
      subs x9, x9, x12
      sbcs x10, x10, x2
      sbc x11, x11, x3
      mul x2, x8, x14
      mul x3, x8, x15
      subs x9, x9, x20
      mul x9, x9, x21
      umulh x12, x9, x4
      sbcs x10, x10, x2
      sbc x11, x11, x3
      stp x8, x9, [x0, #48]
      mul x20, x9, x13
      umulh x2, x9, x13
      subs x10, x10, x12
      sbc x11, x11, x2
      mul x2, x9, x14
      subs x10, x10, x20
      mul x10, x10, x21
      umulh x12, x10, x4
      sbc x11, x11, x2
      msub x11, x10, x13, x11
      sub x11, x11, x12
      mul x11, x11, x21
      stp x10, x11, [x0, #64]
      mov x0, x11
      ldp x21, x22, [sp, #16]
      ldp x19, x20, [sp], #32
      ret
    7:
      add x22, x4, x4, lsl #1
      eor x22, x22, #2
      str x21, [x3, #8]
    3:
      mov x21, #1
      msub x2, x4, x22, x21
      madd x1, x22, x2, x22
      mul x2, x2, x2
      madd x1, x1, x2, x1
      mul x2, x2, x2
      madd x1, x1, x2, x1
      mul x2, x2, x2
      madd x21, x1, x2, x1
      str x21, [x3]
      b 4b
    2:
      ldp x19, x20, [x2, #64]
      rbit x2, x4
      clz x2, x2
      ldr x1, [x1, #80]
      neg x21, x2
      lsr x4, x4, x2
      lsl x22, x13, x21
      orr x4, x4, x22
      lsr x12, x12, x2
      lsl x22, x5, x21
      orr x12, x12, x22
      lsr x5, x5, x2
      lsl x22, x6, x21
      orr x5, x5, x22
      lsr x6, x6, x2
      lsl x22, x7, x21
      orr x6, x6, x22
      lsr x7, x7, x2
      lsl x22, x8, x21
      orr x7, x7, x22
      lsr x8, x8, x2
      lsl x22, x9, x21
      orr x8, x8, x22
      lsr x9, x9, x2
      lsl x22, x10, x21
      orr x9, x9, x22
      lsr x10, x10, x2
      lsl x22, x11, x21
      orr x10, x10, x22
      lsr x11, x11, x2
      lsl x22, x1, x21
      orr x11, x11, x22
      lsr x13, x13, x2
      lsl x22, x14, x21
      orr x13, x13, x22
      lsr x14, x14, x2
      lsl x22, x15, x21
      orr x14, x14, x22
      lsr x15, x15, x2
      lsl x22, x16, x21
      orr x15, x15, x22
      lsr x16, x16, x2
      lsl x22, x17, x21
      orr x16, x16, x22
      lsr x17, x17, x2
      lsl x22, x19, x21
      orr x17, x17, x22
      lsr x19, x19, x2
      lsl x22, x20, x21
      orr x19, x19, x22
      lsr x20, x20, x2
      b.eq 5f
      and x1, x4, #32752
      add x3, x3, x1
      ldp x21, x1, [x3]
      b 6b
    9:
      ldp x19, x20, [x2, #64]
    5:
      ldp x1, x21, [x3]
      cmp x1, x4
      b.eq 4b
      stp x1, x21, [x3, #16]
      add x22, x4, x4, lsl #1
      eor x22, x22, #2
      str x4, [x3]
      add x3, x3, #8
      b 3b
    ASM

  # Low eight words of A * B. Keep columns 0..7 in x3..x10.
  # Each row finalizes its lowest column, then folds the high halves
  # into the remaining columns. Carries above column seven drop out.
  fn __bdiv_exact_low8(out, a, b) (i64 i64 i64) i64
    asm <<~ASM
      ldp x12, x13, [x2]
      ldp x14, x15, [x2, #16]
      ldp x16, x17, [x2, #32]
      ldp x2, x10, [x2, #48]
      ldr x11, [x1, #0]
      mul x3, x11, x12
      mul x4, x11, x13
      mul x5, x11, x14
      mul x6, x11, x15
      mul x7, x11, x16
      mul x8, x11, x17
      mul x9, x11, x2
      mul x10, x11, x10
      str x3, [x0, #0]
      umulh x3, x11, x12
      adds x4, x4, x3
      umulh x3, x11, x13
      adcs x5, x5, x3
      umulh x3, x11, x14
      adcs x6, x6, x3
      umulh x3, x11, x15
      adcs x7, x7, x3
      umulh x3, x11, x16
      adcs x8, x8, x3
      umulh x3, x11, x17
      adcs x9, x9, x3
      umulh x3, x11, x2
      adc x10, x10, x3
      ldr x11, [x1, #8]
      mul x3, x11, x12
      adds x4, x4, x3
      mul x3, x11, x13
      adcs x5, x5, x3
      mul x3, x11, x14
      adcs x6, x6, x3
      mul x3, x11, x15
      adcs x7, x7, x3
      mul x3, x11, x16
      adcs x8, x8, x3
      mul x3, x11, x17
      adcs x9, x9, x3
      mul x3, x11, x2
      adc x10, x10, x3
      str x4, [x0, #8]
      umulh x3, x11, x12
      adds x5, x5, x3
      umulh x3, x11, x13
      adcs x6, x6, x3
      umulh x3, x11, x14
      adcs x7, x7, x3
      umulh x3, x11, x15
      adcs x8, x8, x3
      umulh x3, x11, x16
      adcs x9, x9, x3
      umulh x3, x11, x17
      adc x10, x10, x3
      ldr x11, [x1, #16]
      mul x3, x11, x12
      adds x5, x5, x3
      mul x3, x11, x13
      adcs x6, x6, x3
      mul x3, x11, x14
      adcs x7, x7, x3
      mul x3, x11, x15
      adcs x8, x8, x3
      mul x3, x11, x16
      adcs x9, x9, x3
      mul x3, x11, x17
      adc x10, x10, x3
      str x5, [x0, #16]
      umulh x3, x11, x12
      adds x6, x6, x3
      umulh x3, x11, x13
      adcs x7, x7, x3
      umulh x3, x11, x14
      adcs x8, x8, x3
      umulh x3, x11, x15
      adcs x9, x9, x3
      umulh x3, x11, x16
      adc x10, x10, x3
      ldr x11, [x1, #24]
      mul x3, x11, x12
      adds x6, x6, x3
      mul x3, x11, x13
      adcs x7, x7, x3
      mul x3, x11, x14
      adcs x8, x8, x3
      mul x3, x11, x15
      adcs x9, x9, x3
      mul x3, x11, x16
      adc x10, x10, x3
      str x6, [x0, #24]
      umulh x3, x11, x12
      adds x7, x7, x3
      umulh x3, x11, x13
      adcs x8, x8, x3
      umulh x3, x11, x14
      adcs x9, x9, x3
      umulh x3, x11, x15
      adc x10, x10, x3
      ldr x11, [x1, #32]
      mul x3, x11, x12
      adds x7, x7, x3
      mul x3, x11, x13
      adcs x8, x8, x3
      mul x3, x11, x14
      adcs x9, x9, x3
      mul x3, x11, x15
      adc x10, x10, x3
      str x7, [x0, #32]
      umulh x3, x11, x12
      adds x8, x8, x3
      umulh x3, x11, x13
      adcs x9, x9, x3
      umulh x3, x11, x14
      adc x10, x10, x3
      ldr x11, [x1, #40]
      mul x3, x11, x12
      adds x8, x8, x3
      mul x3, x11, x13
      adcs x9, x9, x3
      mul x3, x11, x14
      adc x10, x10, x3
      str x8, [x0, #40]
      umulh x3, x11, x12
      adds x9, x9, x3
      umulh x3, x11, x13
      adc x10, x10, x3
      ldr x11, [x1, #48]
      mul x3, x11, x12
      adds x9, x9, x3
      mul x3, x11, x13
      adc x10, x10, x3
      str x9, [x0, #48]
      umulh x3, x11, x12
      add x10, x10, x3
      ldr x11, [x1, #56]
      mul x3, x11, x12
      add x10, x10, x3
      str x10, [x0, #56]
      mov x0, xzr
      ret
    ASM

fn __bdiv_exact_quad(q, a, b, tls, low) (i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  on arm64
    return __bdiv_exact_four(q, b, a, tls, low)
  out = q + 16
  np = a + 16
  dp = b + 16
  d0v = low
  d1 = raw_load_u64(dp, 8)
  d2 = raw_load_u64(dp, 16)
  d3 = raw_load_u64(dp, 24)
  r0 = raw_load_u64(np, 0)
  r1 = raw_load_u64(np, 8)
  r2 = raw_load_u64(np, 16)
  r3 = raw_load_u64(np, 24)
  shift = ctz(d0v)
  if shift != 0
    d0v = __bdiv_exact_shift(d0v, d1, shift)
    d1 = __bdiv_exact_shift(d1, d2, shift)
    d2 = __bdiv_exact_shift(d2, d3, shift)
    d3 = __rt_lshr64(d3, shift)
    r0 = __bdiv_exact_shift(r0, r1, shift)
    r1 = __bdiv_exact_shift(r1, r2, shift)
    r2 = __bdiv_exact_shift(r2, r3, shift)
    r3 = __bdiv_exact_shift(r3, raw_load_u64(np, 32), shift)
  inv = __bdiv_exact_inverse(tls, d0v)
  q0 = r0 * inv
  raw_store_u64(out, 0, q0)
  bw = __bdiv_mulhi_u64(q0, d0v)
  p1 = ((q0 ## u64) ## u128) * ((d1 ## u64) ## u128) + ((bw ## u64) ## u128) ## u128
  lo1 = (p1 ## u64) ## i64
  bw = (((p1 >> 64) ## u64) ## i64) + __rt_ult64(r1, lo1)
  r1 -= lo1
  p2 = ((q0 ## u64) ## u128) * ((d2 ## u64) ## u128) + ((bw ## u64) ## u128) ## u128
  lo2 = (p2 ## u64) ## i64
  bw = (((p2 >> 64) ## u64) ## i64) + __rt_ult64(r2, lo2)
  r2 -= lo2
  r3 -= q0 * d3 + bw
  q1 = r1 * inv
  raw_store_u64(out, 8, q1)
  bw = __bdiv_mulhi_u64(q1, d0v)
  p1b = ((q1 ## u64) ## u128) * ((d1 ## u64) ## u128) + ((bw ## u64) ## u128) ## u128
  lo1b = (p1b ## u64) ## i64
  bw = (((p1b >> 64) ## u64) ## i64) + __rt_ult64(r2, lo1b)
  r2 -= lo1b
  r3 -= q1 * d2 + bw
  q2 = r2 * inv
  raw_store_u64(out, 16, q2)
  bw = __bdiv_mulhi_u64(q2, d0v)
  r3 -= q2 * d1 + bw
  q3 = r3 * inv
  raw_store_u64(out, 24, q3)
  q3

# Each input contains at least n words, with n >= 2. Use the
# same base case for short direct quotients and recursive leaves.
fn __bdiv_exact_rows(q, r, d, n, inv) (i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  on arm64
    # Peel one odd row. The paired loop and its two-word tail then
    # need no padding beyond the requested precision.
    if (n & 1) != 0
      digit = raw_load_u64(r, 0) * inv
      raw_store_u64(q, 0, digit)
      bn_submul_1(r, d, n, digit)
      return __bdiv_exact_pairs(q + 8, r + 8, d, n - 1, inv)
    return __bdiv_exact_pairs(q, r, d, n, inv)
  i = 0
  while i < n - 2
    digit = raw_load_u64(r, i * 8) * inv
    raw_store_u64(q, i * 8, digit)
    bn_submul_1(r + i * 8, d, n - i, digit)
    i += 1
  lo = raw_load_u64(r, i * 8) * inv
  hi = raw_load_u64(r, (i + 1) * 8) - __bdiv_mulhi_u64(lo, raw_load_u64(d, 0)) - lo * raw_load_u64(d, 8)
  raw_store_u64(q, i * 8, lo)
  raw_store_u64(q, (i + 1) * 8, hi * inv)
  0

# High half of a product with a known low half. Split q and d in
# radix M = B^m. With z0 = q0*d0 and z2 = q1*d1 the middle term is
# cross = z0 + z2 - (q0 - q1)*(d0 - d1). The saved residue supplies
# z0 mod M, then its second digit gives z0 div M plus cross mod M.
# This recovers the high half with two m-word multiplies instead of
# three. The old residual holds two differences, work has 4*m+1 words.
fn __bdiv_exact_high(work, q, d, low, scratch, m) (i64 i64 i64 i64 i64 i64) i64
  span = m * 8
  da = scratch
  db = scratch + span
  t = work + 2 * span
  upper = t + span
  sa = w_rt_bn_sub_n(da, q, q + span, m)
  sb = w_rt_bn_sub_n(db, d, d + span, m)
  w_rt_bigint_mul_dispatch(work, q + span, m, d + span, m)
  w_rt_bigint_mul_dispatch(t, da, m, db, m)
  # The two signed differences are da - sa*M and db - sb*M.
  top = 0 - w_rt_bn_sub_n(t, work, t, 2 * m) - sa * sb
  if sa != 0
    top += w_rt_bn_add_n(upper, upper, db, m)
  if sb != 0
    top += w_rt_bn_add_n(upper, upper, da, m)
  # t now holds cross - (z0 div M)*M after adding the low digit.
  inc = w_rt_bn_add_n(t, t, low, m)
  inc += w_rt_bn_sub_n(da, low + span, t, m)
  top += w_rt_bn_add_n(upper, upper, da, m)
  # Include both the addition carry and the carry into the high half.
  i = 0
  while inc != 0 && i < m
    old = raw_load_u64(upper, i * 8)
    raw_store_u64(upper, i * 8, old + inc)
    inc = __rt_ult64(old + inc, old)
    i += 1
  raw_store_u64(upper, span, top + inc)
  w_rt_bn_addto(work, 2 * m, upper, m + 1)

# Solve D*Q = R modulo B^n, B = 2^64, for odd D. The low h
# quotient limbs are independent of the high input. Subtract their
# contribution to the high l limbs, then solve that half with the
# same low divisor. The two products share n+1 scratch words.
fn __bdiv_exact_odd(q, r, d, n, inv, work) (i64 i64 i64 i64 i64 i64) i64
  if n <= 128
    return __bdiv_exact_rows(q, r, d, n, inv)
  l = n >> 1
  h = n - l
  high = r + h * 8
  if n >= 256 && n <= 512 && (n & 3) == 0
    # The high quotient is still unwritten. Save the low residue
    # there before the recursive call mutates it.
    saved = q + h * 8
    raw_memcpy(saved, r, h * 8)
    __bdiv_exact_odd(q, r, d, h, inv, work)
    __bdiv_exact_high(work, q, d, saved, r, h >> 1)
    w_rt_bn_sub_n(high, high, work, l)
  else
    __bdiv_exact_odd(q, r, d, h, inv, work)
    w_rt_bigint_mul_dispatch(work, q, h, d, h)
    w_rt_bn_sub_n(high, high, work + h * 8, l)
  # The high divisor starts at B^h, so only l words can contribute.
  __bdiv_exact_product_ws(work, q, d + h * 8, l)
  w_rt_bn_sub_n(high, high, work, l)
  __bdiv_exact_odd(q + h * 8, high, d, l, inv, work)

# Copy the low n words of src >> shift, zero extending a short input.
fn __bdiv_exact_copy(out, src, size, n, shift) (i64 i64 i64 i64 i64) i64
  used = size < n ? size : n
  if shift == 0
    raw_memcpy(out, src, used * 8)
  elsif used > 0
    # The funnel consumes one word beyond its output. Only the
    # truncated case has a real word above the last output word.
    if used < size
      __bi_funnel(out, src, used, 64 - shift)
    else
      __bi_funnel(out, src, used - 1, 64 - shift)
      last = (used - 1) * 8
      raw_store_u64(out, last, __rt_lshr64(raw_load_u64(src, last), shift))
  if used < n
    raw_memset(out + used * 8, 0, (n - used) * 8)
  0

# Only the low n limbs contribute to the Hensel quotient. Trim
# eight rows at a time in the dense base case. Each remaining row
# contributes one fewer word to the low product.
fn __bdiv_exact_product(work, a, b, n) (i64 i64 i64 i64) i64
  on arm64
    if n == 8
      return __bdiv_exact_low8(work, a, b)
    if n > 8 && n <= 128
      return __bdiv_exact_product_tail(work, a, b, n, __asm_bn_mul_blocks8(work, a, b, n, n, 8))
  w_rt_bigint_mul_dispatch(work, a, n, b, n)

# Keep the row index and pointer arithmetic in raw words.
fn __bdiv_exact_product_tail(work, a, b, n, start) (i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  i = start
  while i < n
    w_rt_bn_addmul_1(work + i * 8, a, n - i, raw_load_u64(b, i * 8))
    i += 1
  0

# Low half of an n-by-n product with 2*n words of workspace.
# Split after k words. The high-by-high product starts past n, and
# each cross product contributes only its low n-k words. Retain a
# full Karatsuba multiply for the larger low-by-low block.
fn __bdiv_exact_product_ws(work, a, b, n) (i64 i64 i64 i64) i64
  on !arm64
    return __bdiv_exact_product(work, a, b, n)
  if n >= 128 && n <= 512
    # Round a quarter down to a whole eight-row block. The discarded
    # high half can hold each recursive product since 2*m <= n.
    m = (n >> 2) & -8
    k = n - m
    cross = work + n * 8
    high = work + k * 8
    w_rt_bigint_mul_dispatch(work, a, k, b, k)
    __bdiv_exact_product_ws(cross, a + k * 8, b, m)
    w_rt_bn_add_n(high, high, cross, m)
    __bdiv_exact_product_ws(cross, a, b + k * 8, m)
    w_rt_bn_add_n(high, high, cross, m)
    return 0
  __bdiv_exact_product(work, a, b, n)

# Keep a bounded set of normalized divisors for larger solves. Each
# entry owns n words of D mod B^n and n words of its inverse. Grow
# only on misses, up to 8192 divisor words plus their inverses. Use
# the first word to reject misses, then compare every remaining byte.
# The first three n-word spans are shared scratch. Reallocation
# preserves a shifted divisor in that scratch, but moves its address.
fn __bdiv_exact_index(slot, divisor, n) (i64 i64 i64) i64
  used = raw_load_i64(slot, 32)
  if raw_load_i64(slot, 16) != n
    raw_store_u64(slot, 16, n)
    raw_store_u64(slot, 40, 0)
    used = 0
  entry = raw_load_u64(slot, 0) + 24 * n
  first = raw_load_u64(divisor, 0)
  i = 0
  while i < used
    if raw_load_u64(entry, 0) == first && raw_memcmp(entry + 8, divisor + 8, 8 * (n - 1)) == 0
      return i
    entry += 16 * n
    i += 1
  need = (5 + 2 * used) * n
  if used < 32 && (used + 1) * n <= 8192 && __bdiv_recip_reserve(slot, slot + 8, need) != 0
    raw_store_u64(slot, 32, used + 1)
  else
    # The first entry already fits in the five-span allocation.
    # On a growth failure reuse an existing entry just as at capacity.
    i = raw_load_i64(slot, 40)
    raw_store_u64(slot, 40, i + 1 < used ? i + 1 : 0)
  raw_store_u8(slot, 48 + i, 0)
  i

# A repeated odd divisor needs just one multiply modulo B^n. Retain
# a copy of all n significant words of D modulo B^n, never the caller's
# pointer. A changed numerator can reuse the inverse. A different
# divisor or precision must first solve its own congruence.
fn __bdiv_exact_wide(q, np, nn, dp, dn, n, shift) (i64 i64 i64 i64 i64 i64 i64) i64
  slot = __bi_tls(0) + 8896 ## i64
  on arm64
    if shift == 0 && n >= 8 && n <= 128 && dn >= n && raw_load_i64(slot, 16) == n && raw_load_u8(slot, 24) == 3
      ready = raw_load_u64(slot, 0) + 24 * n ## i64
      if raw_memcmp(dp, ready, n * 8) == 0
        return __bdiv_exact_product(q, np, ready + n * 8, n)
  buf = 0 ## i64
  if n <= 16384 && __bdiv_recip_reserve(slot, slot + 8, 5 * n) != 0
    buf = raw_load_u64(slot, 0)
  if buf == 0
    # Keep very large allocations out of thread-local storage.
    mem = raw_malloc((3 * n + 1) * 8)
    if mem == 0
      __alg_die("divexact: out of memory")
    num = mem + n * 8
    __bdiv_exact_copy(mem, dp, dn, n, shift)
    __bdiv_exact_copy(num, np, nn, n, shift)
    __bdiv_exact_odd(q, num, mem, n, w_rt_bn_modinv_odd(raw_load_u64(mem, 0)), num + n * 8)
    raw_free(mem)
    return 0

  # Keep scratch first so growing the table preserves the normalized
  # divisor at the same offset. Short and very large widths keep a
  # single inverse. The wider table can grow to at least eight keys.
  cache_many = n >= 192 && n <= 1024 ? 1 : 0
  r = buf ## i64
  work = r + n * 8 ## i64
  divisor = dp ## i64
  normalize = shift != 0 || dn < n ? 1 : 0
  if normalize != 0
    __bdiv_exact_copy(work, dp, dn, n, shift)
    divisor = work
  hits_ptr = slot + 24 ## i64
  cached = r + n * 24 ## i64
  if cache_many != 0
    index = __bdiv_exact_index(slot, divisor, n)
    r = raw_load_u64(slot, 0)
    work = r + n * 8
    cached = r + (3 + index * 2) * n * 8
    hits_ptr = slot + 48 + index
    if raw_load_u8(hits_ptr, 0) == 0
      raw_memcpy(cached, normalize != 0 ? work : dp, n * 8)
  elsif raw_load_i64(slot, 16) != n || raw_memcmp(divisor, cached, n * 8) != 0
    raw_memcpy(cached, divisor, n * 8)
    raw_store_u64(slot, 16, n)
    raw_store_u8(hits_ptr, 0, 0)
  inverse = cached + n * 8
  hits = raw_load_u8(hits_ptr, 0)
  # At 512 words, lifting the inverse costs about four times the
  # saving per use. Keep short runs on the direct solver.
  threshold = cache_many != 0 ? 4 : 2
  if hits < threshold
    raw_store_u8(hits_ptr, 0, hits + 1)
    # Odd widths peel one word before the paired loads and stores.
    # The nonrecursive solve can borrow one word from unused work.
    if n <= 128
      r += (n & 1) * 8
    __bdiv_exact_copy(r, np, nn, n, shift)
    return __bdiv_exact_odd(q, r, cached, n, w_rt_bn_modinv_odd(raw_load_u64(cached, 0)), work)
  if hits == threshold
    raw_memset(r, 0, n * 8)
    raw_store_u64(r, 0, 1)
    __bdiv_exact_odd(inverse, r, cached, n, w_rt_bn_modinv_odd(raw_load_u64(cached, 0)), work)
    raw_store_u8(hits_ptr, 0, threshold + 1)
  numerator = np ## i64
  if shift != 0
    __bdiv_exact_copy(r, np, nn, n, shift)
    numerator = r
  on arm64
    if n >= 8 && n <= 128
      return __bdiv_exact_product(q, numerator, inverse, n)
  __bdiv_exact_product_ws(work, numerator, inverse, n)
  raw_memcpy(q, work, n * 8)
  0

-> __bdiv_mag_divexact(np_in, nn_in, dp_in, dn_in) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_mag_divexact", "ptr(ptr,i32,ptr,i32)")
  nn = __rt_sext32(nn_in)
  dn = __rt_sext32(dn_in)
  zl = 0
  while raw_load_u64(dp_in, zl * 8) == 0
    zl += 1
  tz = ctz(raw_load_u64(dp_in, zl * 8))
  np = np_in + zl * 8
  nn -= zl
  dp = dp_in + zl * 8
  dn -= zl
  ge_top = __rt_sext32(ccall_nobox("w_rt_mag_cmp", (np + (nn - dn) * 8) ## i64, dn ## i64, dp ## i64, dn ## i64) ## i64) >= 0 ? 1 : 0
  qn = nn - dn + ge_top
  if qn <= 0
    qn = 1
  if qn == 1
    d0 = __rt_lshr64(raw_load_u64(dp, 0), tz) | (tz != 0 && dn > 1 ? (raw_load_u64(dp, 8) << (64 - tz)) : 0)
    r0 = __rt_lshr64(raw_load_u64(np, 0), tz) | (tz != 0 && nn > 1 ? (raw_load_u64(np, 8) << (64 - tz)) : 0)
    inv = (ccall_nobox("w_rt_bn_modinv_odd", d0 ## i64) ## i64) + 0
    q0 = r0 * inv
    q = (ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 1 ## i64) ## i64) + 0
    raw_store_u64(q + 16, 0, q0)
    raw_store_u32(q, 4, q0 != 0 ? 1 : 0)
    return q
  q = (ccall_nobox("w_rt_bigint_alloc_raw_hot", qn ## i64) ## i64) + 0
  if qn >= 16 && qn <= 2 * dn
    __bdiv_exact_wide(q + 16, np, nn, dp, dn, qn, tz)
    raw_store_u32(q, 4, __bdiv_bz_trim(q + 16, qn))
    return q
  dw = dn < qn ? dn : qn
  tls = __bi_tls(0)
  rstack = tls + 9216      # 128*8 = 1024B
  dstack = tls + 10240     # 64*8 = 512B
  r = qn <= 128 ? rstack : raw_malloc(qn * 8)
  if r == 0
    __alg_die("divexact: out of memory")
  dv = 0
  dsh = dp
  d0v = 0
  if tz == 0
    d0v = raw_load_u64(dp, 0)
    raw_memcpy(r, np, qn * 8)
  else
    rsh = 64 - tz
    dv = dw <= 64 ? dstack : raw_malloc(dw * 8)
    if dv == 0
      __alg_die("divexact: out of memory")
    i = 0
    while i < dw
      hi = i + 1 < dn ? raw_load_u64(dp, (i + 1) * 8) : 0
      raw_store_u64(dv, i * 8, __rt_lshr64(raw_load_u64(dp, i * 8), tz) | (hi << rsh))
      i += 1
    dsh = dv
    d0v = raw_load_u64(dv, 0)
    i = 0
    while i < qn
      hi = i + 1 < nn ? raw_load_u64(np, (i + 1) * 8) : 0
      raw_store_u64(r, i * 8, __rt_lshr64(raw_load_u64(np, i * 8), tz) | (hi << rsh))
      i += 1
  inv = (ccall_nobox("w_rt_bn_modinv_odd", d0v ## i64) ## i64) + 0
  # These short operands fit the TLS buffers. Each row needs at
  # most qn divisor words, including when the divisor was shifted.
  if qn >= 5 && qn < 16 && dw == qn
    __bdiv_exact_rows(q + 16, r, dsh, qn, inv)
    raw_store_u32(q, 4, __bdiv_bz_trim(q + 16, qn))
    return q
  i = 0
  while i < qn
    qi = raw_load_u64(r, i * 8) * inv
    raw_store_u64(q + 16, i * 8, qi)
    if i == qn - 1
      break
    if i == qn - 2
      b = __bdiv_mulhi_u64(qi, d0v)
      sub_t = b + (dw >= 2 ? (qi * raw_load_u64(dsh, 8)) : 0)
      rn1 = raw_load_u64(r, (qn - 1) * 8) - sub_t
      raw_store_u64(r, (qn - 1) * 8, rn1)
      raw_store_u64(q + 16, (qn - 1) * 8, rn1 * inv)
      break
    row = dw < (qn - i) ? dw : (qn - i)
    if row > 1 || (row == 1 && i + 1 < qn)
      bw = (ccall_nobox("bn_submul_1", (r + i * 8) ## i64, dsh ## i64, row ## i64, qi ## i64) ## i64) + 0
      k = i + row
      while bw != 0 && k < qn
        old = raw_load_u64(r, k * 8)
        raw_store_u64(r, k * 8, old - bw)
        bw = __rt_ult64(old, bw)
        k += 1
    i += 1
  if r != rstack
    raw_free(r)
  if dv != 0 && dv != dstack
    raw_free(dv)
  qs = qn
  while qs > 0 && raw_load_u64(q + 16, (qs - 1) * 8) == 0
    qs -= 1
  raw_store_u32(q, 4, qs)
  q

# ---- Boxed Division & Modulo Entry Points ----

-> __bdiv_div_any_generic(a, b) (i64 i64) i64
  # Same nonescaping inline limbs and result slot as the modulo path.
  sc = stack_alloc(32)
  al = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  bl = (ccall_nobox("w_rt_integer_limbs", b ## i64, (sc + 8) ## i64, (sc + 20) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16) ## i64
  blen = raw_load_i32(sc, 20)
  res_neg = ((alen < 0) != (blen < 0)) ? 1 : 0
  a_abs = alen < 0 ? (0 - alen) : alen
  b_abs = blen < 0 ? (0 - blen) : blen
  if b_abs == 0
    __alg_die_as("ZeroDivisionError", "division by zero")
  if a_abs < b_abs
    return __rt_box_int(0)
  q = 0
  if b_abs == 1
    q = __bdiv_mag_div_single(al, a_abs, raw_load_u64(bl, 0), sc + 24)
  elsif a_abs == 4 && b_abs == 2
    q = __bdiv_mag_div_42(al, bl)
  else
    __bdiv_mag_divmod(al, a_abs, bl, b_abs, sc + 24, 0)
    q = raw_load_u64(sc, 24)
  qsz = raw_load_i32(q, 4)
  if res_neg != 0 && qsz > 0
    raw_store_u32(q, 4, 0 - qsz)
  (ccall_nobox("w_rt_bigint_finish_mag_sub", q ## i64) ## i64) + 0

on arm64
  # Non-power-of-two word, n >= 8 for scaled division and n >= 5 for
  # normalized division. A nonzero quotient loses at most one limb
  # and cannot demote. Reuse one TLS lookup for the pool and workspace.
  fn w_rt_bigint_div_word(a, n, d, negative) (i64 i64 i64 i64) i64
    Tungsten.export!("w_rt_bigint_div_word")
    cache = __bi_tls_slot(0) ## i64
    tls = __bi_workspace(__bi_pool_from_cache(cache)) ## i64
    dest = __bi_alloc_hot_from_tls(cache, n) ## i64
    src = __bdiv_as_bigint(a) + 16 ## i64
    if d < 0
      __bdiv_norm_arm(dest + 16, src, n, d, __bi_div_cache(tls), tls + 15360)
    else
      __bdiv_scaled_arm(dest + 16, src, n, d, __bi_div_cache(tls), tls + 15360)
    size = n - (raw_load_u64(dest, 8 + n * 8) == 0 ? 1 : 0) ## i64
    raw_store_u32(dest, 4, negative != 0 ? (0 - size) : size)
    __bdiv_box_bigint(dest)

  fn w_rt_bigint_mod_word(a, n, d, negative) (i64 i64 i64 i64) i64
    Tungsten.export!("w_rt_bigint_mod_word")
    cache = __bi_tls_slot(0) ## i64
    tls = __bi_workspace(__bi_pool_from_cache(cache)) ## i64
    src = __bdiv_as_bigint(a) + 16 ## i64
    r = __bdiv_word_remainder(src, n, d, tls) ## i64
    __bi_finish_one_limb(r, negative, cache)

# Positive 2n by n pairs, n >= 4. The small quotient certificate
# can finish without a general division. Result slots never escape.
fn w_rt_bigint_div_half(a, b, n) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_div_half")
  u = __bdiv_as_bigint(a) + 16
  v = __bdiv_as_bigint(b) + 16
  if n < 16
    qt = __bdiv_mag_div_q_tri_cert(u, n * 2, v, n)
    if qt != 0
      return w_rt_bigint_finish_mag_sub(qt)
  slot = stack_alloc(8)
  __bdiv_mag_divmod(u, n * 2, v, n, slot, 0)
  w_rt_bigint_finish_mag_sub(raw_load_u64(slot, 0))

fn w_rt_bigint_mod_half(a, b, n) (i64 i64 i64) i64
  Tungsten.export!("w_rt_bigint_mod_half")
  slot = stack_alloc(8)
  __bdiv_mag_divmod(__bdiv_as_bigint(a) + 16, n * 2, __bdiv_as_bigint(b) + 16, n, 0, slot)
  w_rt_bigint_finish_mag_sub(raw_load_u64(slot, 0))

-> __bdiv_div_any(a, b) (i64 i64) i64
  Tungsten.export!("bigint_div_any")
  if __rt_is_bigint?(a) != 0 && __rt_is_bigint?(b) != 0
    aa = __bdiv_as_bigint(a) ## i64
    bb = __bdiv_as_bigint(b)
    as_sz = __bdiv_view_size(a)
    bs_sz = __bdiv_view_size(b)
    if bs_sz == 1 || bs_sz == -1
      neg = ((as_sz < 0) != (bs_sz < 0)) ? 1 : 0 ## i64
      alen = as_sz < 0 ? (0 - as_sz) : as_sz ## i64
      d = raw_load_u64(bb, 16) ## i64
      if alen == 0
        return __rt_box_int(0)
      if alen == 1
        av = raw_load_u64(aa, 16)
        if d < 0
          return __rt_box_int(__rt_ult64(av, d) == 0 ? (neg != 0 ? -1 : 1) : 0)
        if d == 0
          __alg_die_as("ZeroDivisionError", "division by zero")
        return (ccall_nobox("w_rt_bigint_finish_one_limb", __rt_udiv64(av, d) ## i64, neg ## i64) ## i64) + 0
      if alen == 2 && __rt_ult64(raw_load_u64(aa, 24), d) != 0
        return w_rt_bigint_finish_one_limb(__bdiv_small_21(aa + 16, d, 0), neg)
      q = 0
      on arm64
        if (alen >= 8 || (alen > 4 && d < 0)) && (d & (d - 1)) != 0
          return w_rt_bigint_div_word(a, alen, d, neg)
      if alen <= 4 && d < 0
        q = __bdiv_mag_div_single_small_norm(aa + 16, alen, d)
      else
        q = __bdiv_mag_div_single(aa + 16, alen, d, __bi_tls(0) + 15544)
      if neg != 0
        raw_store_u32(q, 4, 0 - raw_load_i32(q, 4))
      return (ccall_nobox("w_rt_bigint_finish_div1", q ## i64) ## i64) + 0
    # The quotient fits in a word. Keep it raw through sign handling
    # so a small result needs neither a temporary magnitude nor a release.
    an = as_sz < 0 ? (0 - as_sz) : as_sz
    bn = bs_sz < 0 ? (0 - bs_sz) : bs_sz
    if an < bn
      return __rt_box_int(0)
    if an == bn && an >= 2
      if a == b
        return __rt_box_int(1)
      return w_rt_bigint_div_equal(a, b, an, as_sz != bs_sz ? 1 : 0)
    if as_sz == 4 && bs_sz == 2
      return (ccall_nobox("w_rt_bigint_finish_mag_sub", __bdiv_mag_div_42(aa + 16, bb + 16) ## i64) ## i64) + 0
    if as_sz == 6 && bs_sz == 3
      q63 = __bdiv_mag_div_q_63_cert(aa + 16, bb + 16)
      if q63 != 0
        return (ccall_nobox("w_rt_bigint_finish_mag_sub", q63 ## i64) ## i64) + 0
    if as_sz == 8 && bs_sz == 4
      return __bdiv_quotient_84(aa + 16, bb + 16, __bi_tls_slot(0))
    if bs_sz >= 4 && as_sz == bs_sz * 2
      return w_rt_bigint_div_half(a, b, bs_sz)
  if b == __rt_box_int(1)
    return (ccall_nobox("w_bigint_mark_shared_value", a ## i64) ## i64) + 0
  if b == __rt_box_int(-1)
    return (ccall_nobox("w_neg", a ## i64) ## i64) + 0
  if a == b && __rt_is_bigint?(a) != 0
    return __rt_box_int(1)
  __bdiv_div_any_generic(a, b)

-> __bdiv_mod_any_generic(a, b) (i64 i64) i64
  # Two inline limbs, two lengths and the remainder pointer. All uses
  # (including the single-limb reduction) finish within this call.
  sc = stack_alloc(32)
  al = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  bl = (ccall_nobox("w_rt_integer_limbs", b ## i64, (sc + 8) ## i64, (sc + 20) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  blen = raw_load_i32(sc, 20)
  a_neg = alen < 0 ? 1 : 0
  a_abs = a_neg != 0 ? (0 - alen) : alen
  b_abs = blen < 0 ? (0 - blen) : blen
  if b_abs == 0
    __alg_die_as("ZeroDivisionError", "division by zero")
  if a_abs == 0
    return __rt_box_int(0)
  if b_abs == 1
    d0 = raw_load_u64(bl, 0)
    rem = __bdiv_mag_mod_single(al, a_abs, d0)
    if a_neg == 0 || rem == 0
      return (ccall_nobox("w_rt_bigint_from_u64", rem ## i64) ## i64) + 0
    if __rt_ule64(rem, 140737488355327) != 0
      return __rt_box_int(0 - rem)
    r1 = (ccall_nobox("w_rt_bigint_alloc", 1 ## i64) ## i64) + 0
    raw_store_u64(r1 + 16, 0, rem)
    raw_store_u32(r1, 4, -1)
    return __bdiv_box_bigint(r1)
  r = 0
  if a_abs == 4 && b_abs == 2
    r = __bdiv_mag_mod_42(al, bl)
  else
    __bdiv_mag_divmod(al, a_abs, bl, b_abs, 0, sc + 24)
    r = raw_load_u64(sc, 24)
  rsz = raw_load_i32(r, 4)
  if a_neg != 0 && rsz > 0
    raw_store_u32(r, 4, 0 - rsz)
  (ccall_nobox("w_rt_bigint_finish_mag_sub", r ## i64) ## i64) + 0

-> __bdiv_mod_any(a, b) (i64 i64) i64
  Tungsten.export!("bigint_mod_any")
  if __rt_is_bigint?(a) != 0 && __rt_is_bigint?(b) != 0
    aa = __bdiv_as_bigint(a)
    bb = __bdiv_as_bigint(b)
    as_sz = __bdiv_view_size(a)
    bs_sz = __bdiv_view_size(b)
    if bs_sz == 1 || bs_sz == -1
      alen = as_sz < 0 ? (0 - as_sz) : as_sz
      d = raw_load_u64(bb, 16)
      if alen == 0
        return __rt_box_int(0)
      neg_a = as_sz < 0 ? 1 : 0
      if alen == 1
        v = raw_load_u64(aa, 16)
        if d < 0
          return (ccall_nobox("w_rt_bigint_finish_one_limb", (__rt_ult64(v, d) == 0 ? (v - d) : v) ## i64, neg_a ## i64) ## i64) + 0
        if d == 0
          __alg_die_as("ZeroDivisionError", "division by zero")
        return (ccall_nobox("w_rt_bigint_finish_one_limb", __rt_urem64(v, d) ## i64, neg_a ## i64) ## i64) + 0
      if alen == 2 && __rt_ult64(raw_load_u64(aa, 24), d) != 0
        return w_rt_bigint_finish_one_limb(__bdiv_small_21(aa + 16, d, 1), neg_a)
      if alen <= 4 && d < 0
        cache = (ccall_nobox("w_rt_bn_div_preinv_thread_cache") ## i64) + 0
        dinv = __bdiv_preinv_cached(d, cache)
        top = alen - 1
        high = raw_load_u64(aa + 16, top * 8)
        hq = 1 - __rt_ult64(high, d)
        rslot = __bi_tls(0) + 15360
        raw_store_u64(rslot, 0, high - (d & (0 - hq)))
        if alen == 4
          __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(aa + 16, 16), d, dinv, rslot)
        if alen >= 3
          __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(aa + 16, 8), d, dinv, rslot)
        __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(aa + 16, 0), d, dinv, rslot)
        return (ccall_nobox("w_rt_bigint_finish_one_limb", raw_load_u64(rslot, 0) ## i64, neg_a ## i64) ## i64) + 0
      return (ccall_nobox("w_rt_bigint_finish_one_limb", __bdiv_mag_mod_single(aa + 16, alen, d) ## i64, neg_a ## i64) ## i64) + 0
    if as_sz == 4 && bs_sz == 2
      return (ccall_nobox("w_rt_bigint_finish_mag_sub", __bdiv_mag_mod_42(aa + 16, bb + 16) ## i64) ## i64) + 0
    if as_sz == 6 && bs_sz == 3
      return (ccall_nobox("w_rt_bigint_finish_mag_sub", __bdiv_mag_mod_63(aa + 16, bb + 16) ## i64) ## i64) + 0
    if bs_sz >= 4 && as_sz == bs_sz * 2
      return w_rt_bigint_mod_half(a, b, bs_sz)
    an = as_sz < 0 ? (0 - as_sz) : as_sz
    bn = bs_sz < 0 ? (0 - bs_sz) : bs_sz
    if an == bn && an >= 2
      return w_rt_bigint_mod_equal(a, b, an, as_sz < 0 ? 1 : 0)
    if an < bn
      __bdiv_mark_shared(aa)
      return a
  if b == __rt_box_int(1) || b == __rt_box_int(-1)
    return __rt_box_int(0)
  if a == b && __rt_is_bigint?(a) != 0
    return __rt_box_int(0)
  if __rt_is_int?(a) != 0 && __rt_is_bigint?(b) != 0
    bs_sz = __bdiv_view_size(b)
    bb = __bdiv_as_bigint(b)
    av = __rt_unbox_int(a)
    am = av < 0 ? (0 - av) : av
    if bs_sz > 1 || bs_sz < -1 || __rt_ult64(am, raw_load_u64(bb, 16)) != 0
      return a
  __bdiv_mod_any_generic(a, b)

-> __bdiv_after_cert_fail_63(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_div_63_after_cert_fail")
  aa = __bdiv_as_bigint(a)
  bb = __bdiv_as_bigint(b)
  qslot = __bi_tls(0) + 15560
  if __bdiv_mag_divmod_recip_cert(aa + 16, 6, bb + 16, 3, qslot, 0) != 0
    return (ccall_nobox("w_rt_bigint_finish_mag_sub", raw_load_u64(qslot, 0) ## i64) ## i64) + 0
  qt = __bdiv_mag_div_q_tri_cert(aa + 16, 6, bb + 16, 3)
  if qt != 0
    return (ccall_nobox("w_rt_bigint_finish_mag_sub", qt ## i64) ## i64) + 0
  __bdiv_knuth(aa + 16, 6, bb + 16, 3, qslot, 0)
  (ccall_nobox("w_rt_bigint_finish_mag_sub", raw_load_u64(qslot, 0) ## i64) ## i64) + 0

-> __bdiv_after_cert_fail_84(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_div_84_after_cert_fail")
  aa = __bdiv_as_bigint(a)
  bb = __bdiv_as_bigint(b)
  qslot = __bi_tls(0) + 15560
  __bdiv_knuth(aa + 16, 8, bb + 16, 4, qslot, 0)
  (ccall_nobox("w_rt_bigint_finish_mag_sub", raw_load_u64(qslot, 0) ## i64) ## i64) + 0

-> __bdiv_release_recip_thread(dummy) (i64) i64
  Tungsten.export!("w_rt_bigint_div_release_recip_thread", "void")
  cache = __bi_tls_slot(0)
  raw_store_u8(cache, 25, 0)
  pool = raw_load_u64(cache, 0)
  if pool == 0
    return 0
  # Four-limb division can promote its table without a workspace.
  raw_free(raw_load_u64(pool, 1992))
  raw_memset(pool + 1936, 0, 64)
  tls = raw_load_u64(pool, 32)
  if tls == 0
    return 0
  i = 0
  while i < 2
    c = tls + 376 + i * 80
    raw_free(raw_load_u64(c, 0))
    raw_free(raw_load_u64(c, 16))
    raw_free(raw_load_u64(c, 32))
    raw_free(raw_load_u64(c, 48))
    raw_memset(c, 0, 80)
    i += 1
  raw_store_u64(tls, 368, 0)
  raw_free(raw_load_u64(tls, 8896))
  raw_memset(tls + 8896, 0, 80)
  0

-> __bdiv_release_thread(dummy) (i64) i64
  Tungsten.export!("w_rt_bigint_div_release_thread", "void")
  tls = __bi_existing_workspace()
  if tls == 0
    return 0
  bz = raw_load_u64(tls, 320)
  if bz != 0
    raw_free(bz)
    raw_store_u64(tls, 320, 0)
    raw_store_u64(tls, 328, 0)
  sq = raw_load_u64(tls, 336)
  if sq != 0
    raw_free(sq)
    raw_store_u64(tls, 336, 0)
    raw_store_u64(tls, 344, 0)
  gw = raw_load_u64(tls, 352)
  if gw != 0
    raw_free(gw)
    raw_store_u64(tls, 352, 0)
    raw_store_u64(tls, 360, 0)
  0


# ============================================================================
# Source section: bigint_gcd.w
# ============================================================================

# Native Tungsten BigInt ISQRT (Zimmermann D&C) & GCD (Binary, Lehmer, Moller HGCD2, Recursive HGCD)
# Replaces the square-root and greatest-common-divisor halves of runtime/runtime_bigint_div.c.

fn __bgcd_f64_sqrt_bits(xb) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @llvm.sqrt.f64(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __bgcd_f64_bits_to_u64(db) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %d = bitcast i64 %db to double
      %r = fptoui double %d to i64
      ret i64 %r
  IR

fn __bgcd_f64_sqrt(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__bgcd_f64_sqrt_bits(raw_f64_to_bits(x) ## i64) ## u64)

fn __bgcd_f64_to_u64(d) (f64) i64
  Tungsten.alwaysinline!
  __bgcd_f64_bits_to_u64(raw_f64_to_bits(d) ## i64)

# ---- Zimmermann Divide-and-Conquer Integer Square Root ----

-> __bgcd_sqrtrem1(hi, rp) (i64 i64) i64
  s = __bgcd_f64_to_u64(__bgcd_f64_sqrt(__fft_i64_to_f64_u(hi)))
  if __rt_ult64(4294967295, s) != 0
    s = 4294967295
  r = hi - s * s
  while r < 0
    r += 2 * s - 1
    s -= 1
  while __rt_ult64(2 * s, r) != 0
    r -= 2 * s + 1
    s += 1
  raw_store_u64(rp, 0, r)
  s

fn __bgcd_sqrtrem2_fixup(hi, lo, s_in, sp, np) (i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %hi128 = zext i64 %hi to i128
      %hi_sh = shl i128 %hi128, 64
      %lo128 = zext i64 %lo to i128
      %a = or i128 %hi_sh, %lo128
      %s0_128 = zext i64 %s_in to i128
      %sq0 = mul nuw i128 %s0_128, %s0_128
      %rem0 = sub i128 %a, %sq0
      br label %neg_loop
    neg_loop:
      %sn = phi i64 [ %s_in, %entry ], [ %sn_dec, %neg_body ]
      %rn = phi i128 [ %rem0, %entry ], [ %rn_add, %neg_body ]
      %is_neg = icmp slt i128 %rn, 0
      br i1 %is_neg, label %neg_body, label %pos_loop
    neg_body:
      %sn128 = zext i64 %sn to i128
      %twos = shl i128 %sn128, 1
      %adj = sub i128 %twos, 1
      %rn_add = add i128 %rn, %adj
      %sn_dec = sub i64 %sn, 1
      br label %neg_loop
    pos_loop:
      %spv = phi i64 [ %sn, %neg_loop ], [ %sp_inc, %pos_body ]
      %rpv = phi i128 [ %rn, %neg_loop ], [ %rp_sub, %pos_body ]
      %sp128 = zext i64 %spv to i128
      %twosp = shl i128 %sp128, 1
      %gt = icmp ugt i128 %rpv, %twosp
      br i1 %gt, label %pos_body, label %done
    pos_body:
      %subv = add i128 %twosp, 1
      %rp_sub = sub i128 %rpv, %subv
      %sp_inc = add i64 %spv, 1
      br label %pos_loop
    done:
      %sp_ptr = inttoptr i64 %sp to ptr
      %np_ptr = inttoptr i64 %np to ptr
      %rem_lo = trunc i128 %rpv to i64
      %rem_hi128 = lshr i128 %rpv, 64
      %rem_hi = trunc i128 %rem_hi128 to i64
      store i64 %spv, ptr %sp_ptr, align 8
      store i64 %rem_lo, ptr %np_ptr, align 8
      ret i64 %rem_hi
  IR

fn __bgcd_sqrtrem2(sp, np) (i64 i64) i64
  hi = raw_load_u64(np, 8)
  lo = raw_load_u64(np, 0)
  rslot = __bi_tls(0) + 15576
  s1 = __bgcd_sqrtrem1(hi, rslot)
  r1 = raw_load_u64(rslot, 0)
  num = (r1 << 31) | __rt_lshr64(lo, 33)
  q = __rt_udiv64(num, s1)
  if __rt_lshr64(q, 32) != 0
    q = 4294967295
  s = (s1 << 32) | q
  __bgcd_sqrtrem2_fixup(hi, lo, s, sp, np)

-> __bgcd_isqrt_u128(lo, hi) (i64 i64) i64
  if hi == 0
    if lo == 0
      return 0
    s = __bgcd_f64_to_u64(__bgcd_f64_sqrt(__fft_i64_to_f64_u(lo)))
    if __rt_ult64(4294967295, s) != 0
      s = 4294967295
    while __rt_ult64(lo, s * s) != 0
      s -= 1
    while __rt_ult64(2 * s, lo - s * s) != 0
      s += 1
    return s
  sh = clz(hi) & -2
  an_lo = sh == 0 ? lo : (lo << sh)
  an_hi = sh == 0 ? hi : ((hi << sh) | __rt_lshr64(lo, 64 - sh))
  sc = __bi_tls(0) + 15584
  raw_store_u64(sc, 0, an_lo)
  raw_store_u64(sc, 8, an_hi)
  __bgcd_sqrtrem2(sc + 16, sc)
  __rt_lshr64(raw_load_u64(sc, 16), sh >> 1)

-> __bgcd_sqrt_sub_1(p, n, v_in) (i64 i64 i64) i64
  v = v_in
  i = 0
  while i < n && v != 0
    old = raw_load_u64(p, i * 8)
    raw_store_u64(p, i * 8, old - v)
    v = __rt_ult64(old, v)
    i += 1
  v

-> __bgcd_sqrt_add_1(p, n, v_in) (i64 i64 i64) i64
  v = v_in
  i = 0
  while i < n && v != 0
    old = raw_load_u64(p, i * 8)
    nv = old + v
    raw_store_u64(p, i * 8, nv)
    v = __rt_ult64(nv, old)
    i += 1
  v

-> __bgcd_sqrt_divrem(up, l, h, vp, qp) (i64 i64 i64 i64 i64) i64
  tls = __bi_tls(0)
  if h == 1
    d = raw_load_u64(vp, 0)
    dinv = __bdiv_invert_limb(d)
    r = raw_load_u64(up, l * 8)
    carry = 0
    if __rt_ult64(r, d) == 0
      carry = 1
      r -= d
    rslot = tls + 15360
    raw_store_u64(rslot, 0, r)
    i = l - 1
    while i >= 0
      raw_store_u64(qp, i * 8, __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(up, i * 8), d, dinv, rslot))
      i -= 1
    raw_store_u64(up, 0, raw_load_u64(rslot, 0))
    return carry
  if h == 2
    d1 = raw_load_u64(vp, 8)
    d0 = raw_load_u64(vp, 0)
    dinv = __bdiv_invert_pi1(d1, d0)
    r1 = raw_load_u64(up, (l + 1) * 8)
    r0 = raw_load_u64(up, l * 8)
    carry = 0
    if __rt_ult64(d1, r1) != 0 || (r1 == d1 && __rt_ult64(r0, d0) == 0)
      bw = __rt_ult64(r0, d0)
      r0 -= d0
      r1 -= d1 + bw
      carry = 1
    r1p = tls + 15360
    r0p = tls + 15368
    raw_store_u64(r1p, 0, r1)
    raw_store_u64(r0p, 0, r0)
    i = l - 1
    while i >= 0
      raw_store_u64(qp, i * 8, __bdiv_udiv_qr_3by2(raw_load_u64(r1p, 0), raw_load_u64(r0p, 0), raw_load_u64(up, i * 8), d1, d0, dinv, r1p, r0p))
      i -= 1
    raw_store_u64(up, 0, raw_load_u64(r0p, 0))
    raw_store_u64(up, 8, raw_load_u64(r1p, 0))
    return carry
  ulen = l + h
  while ulen > 0 && raw_load_u64(up, (ulen - 1) * 8) == 0
    ulen -= 1
  if ulen < h || (ulen == h && __rt_sext32(ccall_nobox("w_rt_mag_cmp", up ## i64, ulen ## i64, vp ## i64, h ## i64) ## i64) < 0)
    raw_memset(qp, 0, l * 8)
    return 0
  if h < 64
    carry = 0
    while ulen == l + h && __rt_sext32(ccall_nobox("w_rt_mag_cmp", (up + l * 8) ## i64, __bdiv_bz_trim(up + l * 8, h) ## i64, vp ## i64, h ## i64) ## i64) >= 0
      ccall_nobox("w_rt_bn_sub_n", (up + l * 8) ## i64, (up + l * 8) ## i64, vp ## i64, h ## i64)
      carry += 1
      while ulen > 0 && raw_load_u64(up, (ulen - 1) * 8) == 0
        ulen -= 1
    rbuf = tls + 11840 # 64*8 = 512B (distinct from bz_base_div_into's 9216..11824)
    __bdiv_bz_base_div_into(up, ulen, vp, h, qp, l, rbuf, h, 1)
    raw_memcpy(up, rbuf, h * 8)
    return carry
  if l == h && (h & 1) == 0 && h < 1024
    sc = h > 24 ? __bdiv_bz_ws_get(12 * h + 64) : 0
    if sc != 0
      carry = 0
      while ulen == l + h && __rt_sext32(ccall_nobox("w_rt_mag_cmp", (up + l * 8) ## i64, __bdiv_bz_trim(up + l * 8, h) ## i64, vp ## i64, h ## i64) ## i64) >= 0
        ccall_nobox("w_rt_bn_sub_n", (up + l * 8) ## i64, (up + l * 8) ## i64, vp ## i64, h ## i64)
        carry += 1
        while ulen > 0 && raw_load_u64(up, (ulen - 1) * 8) == 0
          ulen -= 1
      __bdiv_toom_no_spin_add(1)
      __bdiv_bz_d2n1n(up, vp, h, qp, up, sc)
      __bdiv_toom_no_spin_add(-1)
      return carry
  slots = raw_calloc(2, 8)
  __bdiv_mag_divmod(up, ulen, vp, h, slots, slots + 8)
  q = raw_load_u64(slots, 0)
  r = raw_load_u64(slots, 8)
  raw_free(slots)
  rlen = raw_load_i32(r, 4)
  if rlen > 0
    raw_memcpy(up, r + 16, rlen * 8)
  if rlen < h
    raw_memset(up + rlen * 8, 0, (h - rlen) * 8)
  ccall_nobox("w_rt_bigint_release", r ## i64)
  qlen = raw_load_i32(q, 4)
  carry = qlen > l ? raw_load_u64(q + 16, l * 8) : 0
  if qlen > l
    qlen = l
  if qlen > 0
    raw_memcpy(qp, q + 16, qlen * 8)
  if qlen < l
    raw_memset(qp + qlen * 8, 0, (l - qlen) * 8)
  ccall_nobox("w_rt_bigint_release", q ## i64)
  carry

-> __bgcd_dc_sqrtrem(np, sp, n) (i64 i64 i64) i64
  if n == 1
    return __bgcd_sqrtrem2(sp, np)
  l = n >> 1
  h = n - l
  if n >= 1025 && ((n - 1) & (n - 2)) == 0
    l = 1
    h = n - 1
  q = __bgcd_dc_sqrtrem(np + 2 * l * 8, sp + l * 8, h)
  if q != 0
    ccall_nobox("w_rt_bn_sub_n", (np + 2 * l * 8) ## i64, (np + 2 * l * 8) ## i64, (sp + l * 8) ## i64, h ## i64)
  q += __bgcd_sqrt_divrem(np + l * 8, l, h, sp + l * 8, sp)
  c0 = raw_load_u64(sp, 0) & 1
  i = 0
  while i + 1 < l
    raw_store_u64(sp, i * 8, __rt_lshr64(raw_load_u64(sp, i * 8), 1) | (raw_load_u64(sp, (i + 1) * 8) << 63))
    i += 1
  raw_store_u64(sp, (l - 1) * 8, __rt_lshr64(raw_load_u64(sp, (l - 1) * 8), 1) | (q << 63))
  q = __rt_lshr64(q, 1)
  cc = 0
  if c0 != 0
    cc = (ccall_nobox("w_rt_bn_add_n", (np + l * 8) ## i64, (np + l * 8) ## i64, (sp + l * 8) ## i64, h ## i64) ## i64) + 0
  if q != 0
    if 2 * l == n
      cc -= 1
    else
      cc -= __bgcd_sqrt_sub_1(np + 2 * l * 8, n - 2 * l, 1)
    raw_memset(sp, 255, l * 8)
    cc += (ccall_nobox("w_rt_bn_add_n", (np + l * 8) ## i64, (np + l * 8) ## i64, (sp + l * 8) ## i64, h ## i64) ## i64) + 0
    cc += (ccall_nobox("w_rt_bn_add_n", (np + l * 8) ## i64, (np + l * 8) ## i64, (sp + l * 8) ## i64, h ## i64) ## i64) + 0
    cc += __bgcd_sqrt_add_1(np + l * 8, h, 2)
    cc -= __bgcd_sqrt_sub_1(np, n, 1)
  else
    sq = np + n * 8
    if l == 1
      s0 = raw_load_u64(sp, 0)
      raw_store_u64(sq, 0, s0 * s0)
      raw_store_u64(sq, 8, __bdiv_mulhi_u64(s0, s0))
    else
      ccall_nobox("w_rt_bigint_sqr_dispatch", sq ## i64, sp ## i64, l ## i64)
    bw = (ccall_nobox("w_rt_bn_sub_n", np ## i64, np ## i64, sq ## i64, (2 * l) ## i64) ## i64) + 0
    if 2 * l == n
      cc -= bw
    else
      cc -= __bgcd_sqrt_sub_1(np + 2 * l * 8, n - 2 * l, bw)
  while cc < 0
    __bgcd_sqrt_sub_1(sp, n, 1)
    cc += (ccall_nobox("w_rt_bn_add_n", np ## i64, np ## i64, sp ## i64, n ## i64) ## i64) + 0
    cc += (ccall_nobox("w_rt_bn_add_n", np ## i64, np ## i64, sp ## i64, n ## i64) ## i64) + 0
    cc += __bgcd_sqrt_add_1(np, n, 1)
  cc

-> __bgcd_sqrt_divq_guard(up, l1, h, vp, qp) (i64 i64 i64 i64 i64) i64
  tls = __bi_tls(0)
  if h == 1
    d = raw_load_u64(vp, 0)
    dinv = __bdiv_invert_limb(d)
    r = raw_load_u64(up, l1 * 8)
    carry = 0
    if __rt_ult64(r, d) == 0
      carry = 1
      r -= d
    rslot = tls + 15360
    raw_store_u64(rslot, 0, r)
    i = l1 - 1
    while i >= 0
      raw_store_u64(qp, i * 8, __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(up, i * 8), d, dinv, rslot))
      i -= 1
    return carry
  if h == 2
    d1 = raw_load_u64(vp, 8)
    d0 = raw_load_u64(vp, 0)
    dinv = __bdiv_invert_pi1(d1, d0)
    r1 = raw_load_u64(up, (l1 + 1) * 8)
    r0 = raw_load_u64(up, l1 * 8)
    carry = 0
    if __rt_ult64(d1, r1) != 0 || (r1 == d1 && __rt_ult64(r0, d0) == 0)
      bw = __rt_ult64(r0, d0)
      r0 -= d0
      r1 -= d1 + bw
      carry = 1
    r1p = tls + 15360
    r0p = tls + 15368
    raw_store_u64(r1p, 0, r1)
    raw_store_u64(r0p, 0, r0)
    i = l1 - 1
    while i >= 0
      raw_store_u64(qp, i * 8, __bdiv_udiv_qr_3by2(raw_load_u64(r1p, 0), raw_load_u64(r0p, 0), raw_load_u64(up, i * 8), d1, d0, dinv, r1p, r0p))
      i -= 1
    return carry
  ulen = l1 + h
  while ulen > 0 && raw_load_u64(up, (ulen - 1) * 8) == 0
    ulen -= 1
  if ulen < h || (ulen == h && __rt_sext32(ccall_nobox("w_rt_mag_cmp", up ## i64, ulen ## i64, vp ## i64, h ## i64) ## i64) < 0)
    raw_memset(qp, 0, l1 * 8)
    return 0
  q = ulen == 2 * h ? __bdiv_mag_div_q_tri_cert(up, ulen, vp, h) : 0
  if q == 0
    seq = h < 768 ? 1 : 0
    if seq != 0
      __bdiv_toom_par_depth_add(1)
    qslot = raw_calloc(1, 8)
    __bdiv_mag_divmod(up, ulen, vp, h, qslot, 0)
    q = raw_load_u64(qslot, 0)
    raw_free(qslot)
    if seq != 0
      __bdiv_toom_par_depth_add(-1)
  qlen = raw_load_i32(q, 4)
  carry = qlen > l1 ? raw_load_u64(q + 16, l1 * 8) : 0
  if qlen > l1
    qlen = l1
  if qlen > 0
    raw_memcpy(qp, q + 16, qlen * 8)
  if qlen < l1
    raw_memset(qp + qlen * 8, 0, (l1 - qlen) * 8)
  ccall_nobox("w_rt_bigint_release", q ## i64)
  carry

-> __bgcd_dc_sqrt_only(np, sp, qp, n) (i64 i64 i64 i64) i64
  if n <= 2 || n == 4096
    __bgcd_dc_sqrtrem(np, sp, n)
    return 1
  l = n >> 1
  h = n - l
  q = __bgcd_dc_sqrtrem(np + 2 * l * 8, sp + l * 8, h)
  if q != 0
    ccall_nobox("w_rt_bn_sub_n", (np + 2 * l * 8) ## i64, (np + 2 * l * 8) ## i64, (sp + l * 8) ## i64, h ## i64)
  while __rt_sext32(ccall_nobox("w_rt_mag_cmp", (np + 2 * l * 8) ## i64, __bdiv_bz_trim(np + 2 * l * 8, h) ## i64, (sp + l * 8) ## i64, h ## i64) ## i64) >= 0
    ccall_nobox("w_rt_bn_sub_n", (np + 2 * l * 8) ## i64, (np + 2 * l * 8) ## i64, (sp + l * 8) ## i64, h ## i64)
    q += 1
  t = h == l ? 1 : 0
  e = 0
  divided = 0
  exact_q = (n >= 1535 && n <= 4094) ? 1 : 0
  if exact_q == 0 && h + t >= 193
    w = h
    while (w & 1) == 0 && w > 24
      w = w >> 1
    if t != 0 && w == 24
      sc = __bdiv_bz_ws_get(13 * h + 64)
      if sc != 0
        rt = sc + (12 * h + 64) * 8
        dw = np + (l - 1 + h) * 8
        qtop_s = __bi_tls(0) + 15608
        raw_store_u64(qtop_s, 0, 0)
        __bdiv_bz_base_div_into(dw, h + 1, sp + l * 8, h, qtop_s, 1, rt, h, 1)
        raw_memcpy(dw, rt, h * 8)
        __bdiv_toom_no_spin_add(1)
        __bdiv_bz_d2n1n_q(np + (l - 1) * 8, sp + l * 8, h, qp, sc)
        __bdiv_toom_no_spin_add(-1)
        raw_store_u64(qp, h * 8, raw_load_u64(qtop_s, 0))
        divided = 1
    if divided == 0
      p = t
      pad_limbs = n >= 32768 ? 256 : (n >= 16384 ? 128 : (n >= 8192 ? 64 : (n >= 4095 ? 32 : (n >= 1024 ? 16 : 8))))
      while ((h + p) & (pad_limbs - 1)) != 0
        p += 1
      sc = __bdiv_bz_ws_get(12 * (h + p) + 64)
      if sc != 0
        e = h - l - 1 + p
        raw_memset(sp + (l - p) * 8, 0, p * 8)
        __bdiv_toom_no_spin_add(1)
        __bdiv_bz_d2n1n_q(np + (2 * l - h - 2 * p) * 8, sp + (l - p) * 8, h + p, qp, sc)
        __bdiv_toom_no_spin_add(-1)
        divided = 1
  if divided == 0
    pad = (t != 0 && h > 3) ? 1 : 0
    if pad != 0
      raw_store_u64(sp, (l - 1) * 8, 0)
    q += __bgcd_sqrt_divq_guard(np + (l - 1 - pad) * 8, l + 1, h + pad, sp + (l - pad) * 8, qp)
  g_lo = raw_load_u64(qp, e * 8)
  g_hi = raw_load_u64(qp, (e + 1) * 8) & 1
  i = 0
  while i + 1 < l
    raw_store_u64(sp, i * 8, __rt_lshr64(raw_load_u64(qp, (i + e + 1) * 8), 1) | (raw_load_u64(qp, (i + e + 2) * 8) << 63))
    i += 1
  raw_store_u64(sp, (l - 1) * 8, __rt_lshr64(raw_load_u64(qp, (l + e) * 8), 1) | (q << 63))
  q = __rt_lshr64(q, 1)
  if q != 0
    raw_memset(sp, 255, l * 8)
    return 1
  th = (2.0 ## f64)
  if t != 0
    two64 = (18446744073709551616.0 ## f64)
    cd = __fft_i64_to_f64_u(raw_load_u64(sp, (l - 1) * 8)) * two64 + __fft_i64_to_f64_u(raw_load_u64(sp, (l - 2) * 8))
    sd = __fft_i64_to_f64_u(raw_load_u64(sp, (n - 1) * 8)) * two64 + __fft_i64_to_f64_u(raw_load_u64(sp, (n - 2) * 8))
    th = cd * cd / sd / two64
  gd = (g_hi != 0 ? (18446744073709551616.0 ## f64) : (0.0 ## f64)) + __fft_i64_to_f64_u(g_lo)
  diff = gd - th
  if diff > (65536.0 ## f64) && diff < (36893488147419037696.0 ## f64)
    return 1
  if diff < (-65536.0 ## f64)
    __bgcd_sqrt_sub_1(sp, n, 1)
    return 1
  0

-> __bgcd_isqrt_any(a) (i64) i64
  Tungsten.export!("bigint_isqrt_any")
  if __rt_is_int?(a) != 0
    n = __rt_unbox_int(a)
    if n < 0
      __alg_die("Int#isqrt: negative receiver")
    return __rt_box_int(__bgcd_f64_to_u64(__bgcd_f64_sqrt(__fft_i64_to_f64_u(n))))
  tls = __bi_tls(0)
  sc = tls + 15616
  al = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 8) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 8)
  if alen < 0
    __alg_die("Int#isqrt: negative receiver")
  if alen == 0
    return __rt_box_int(0)
  if alen <= 2
    lo = raw_load_u64(al, 0)
    hi = 0
    if alen == 2
      hi = raw_load_u64(al, 8)
    root = __bgcd_isqrt_u128(lo, hi)
    if __rt_ule64(root, 140737488355327) != 0
      return __rt_box_int(root)
    r = (ccall_nobox("w_rt_bigint_alloc_raw_hot", 1 ## i64) ## i64) + 0
    raw_store_u64(r + 16, 0, root)
    raw_store_u32(r, 4, 1)
    return __bdiv_box_bigint(r)
  if alen <= 4
    np = sc + 16 # 32B
    b = clz(raw_load_u64(al, (alen - 1) * 8)) & -2
    if alen == 3
      raw_store_u64(np, 0, 0)
      if b == 0
        raw_memcpy(np + 8, al, 24)
      else
        rsh = 64 - b
        raw_store_u64(np, 8, raw_load_u64(al, 0) << b)
        raw_store_u64(np, 16, (raw_load_u64(al, 8) << b) | __rt_lshr64(raw_load_u64(al, 0), rsh))
        raw_store_u64(np, 24, (raw_load_u64(al, 16) << b) | __rt_lshr64(raw_load_u64(al, 8), rsh))
    elsif b == 0
      raw_memcpy(np, al, 32)
    else
      rsh = 64 - b
      raw_store_u64(np, 0, raw_load_u64(al, 0) << b)
      raw_store_u64(np, 8, (raw_load_u64(al, 8) << b) | __rt_lshr64(raw_load_u64(al, 0), rsh))
      raw_store_u64(np, 16, (raw_load_u64(al, 16) << b) | __rt_lshr64(raw_load_u64(al, 8), rsh))
      raw_store_u64(np, 24, (raw_load_u64(al, 24) << b) | __rt_lshr64(raw_load_u64(al, 16), rsh))
    s1_s = sc + 48
    q = __bgcd_sqrtrem2(s1_s, np + 16)
    s1 = raw_load_u64(s1_s, 0)
    r = raw_load_u64(np, 16)
    if q != 0
      r -= s1
    if __rt_ult64(r, s1) == 0
      q += 1
      r -= s1
    dinv = __bdiv_invert_limb(s1)
    rs = sc + 56
    raw_store_u64(rs, 0, r)
    s0 = __bdiv_qr_preinv(r, raw_load_u64(np, 8), s1, dinv, rs)
    r = raw_load_u64(rs, 0)
    c0 = s0 & 1
    s0 = __rt_lshr64(s0, 1) | __rt_shl64(q, 63)
    q = __rt_lshr64(q, 1)
    if q != 0
      s0 = -1
    else
      r1 = r + (c0 != 0 ? s1 : 0)
      cc = c0 & __rt_ult64(r1, r)
      sq_lo = __rt_mul64(s0, s0)
      sq_hi = __bdiv_mulhi_u64(s0, s0)
      np0 = raw_load_u64(np, 0)
      lt_sq = __rt_ult64(r1, sq_hi) != 0 || (r1 == sq_hi && __rt_ult64(np0, sq_lo) != 0)
      if cc == 0 && lt_sq
        s1 -= (s0 == 0 ? 1 : 0)
        s0 -= 1
    back = ((alen == 3 ? 64 : 0) + b) >> 1
    lo = s0
    if back != 0
      lo = __rt_lshr64(s0, back) | __rt_shl64(s1, 64 - back)
    hi = __rt_lshr64(s1, back)
    res = (ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 2 ## i64) ## i64) + 0
    raw_store_u64(res + 16, 0, lo)
    raw_store_u64(res + 16, 8, hi)
    raw_store_u32(res, 4, 2)
    return __bdiv_box_bigint(res)

  __bdiv_toom_no_spin_add(1)
  m = (alen + 1) >> 1
  wide = 2 * m
  shift = (((wide - alen) << 6) + clz(raw_load_u64(al, (alen - 1) * 8))) & -2
  need = wide + ((m - 1) / 2) + 4
  ws_cap = raw_load_u64(tls, 344)
  np = raw_load_u64(tls, 336)
  if __rt_ult64(ws_cap, need) != 0
    if np != 0
      raw_free(np)
    ncap = need + (need >> 2) + 16
    np = raw_malloc(ncap * 8)
    if np == 0
      raw_store_u64(tls, 344, 0)
      __alg_die("isqrt: out of memory")
    raw_store_u64(tls, 336, np)
    raw_store_u64(tls, 344, ncap)
  off = shift >> 6
  b = shift & 63
  if off != 0
    raw_store_u64(np, 0, 0)
  if b == 0
    raw_memcpy(np + off * 8, al, alen * 8)
  else
    rsh = 64 - b
    raw_store_u64(np, off * 8, raw_load_u64(al, 0) << b)
    i = 1
    while i < alen
      raw_store_u64(np, (off + i) * 8, (raw_load_u64(al, i * 8) << b) | __rt_lshr64(raw_load_u64(al, (i - 1) * 8), rsh))
      i += 1
  res = (ccall_nobox("w_rt_bigint_alloc_raw_hot", m ## i64) ## i64) + 0
  __bdiv_toom_no_spin_add(1)
  cert = __bgcd_dc_sqrt_only(np, res + 16, np + wide * 8, m)
  __bdiv_toom_no_spin_add(-1)
  if cert == 0
    if off != 0
      raw_store_u64(np, 0, 0)
    if b == 0
      raw_memcpy(np + off * 8, al, alen * 8)
    else
      rsh = 64 - b
      raw_store_u64(np, off * 8, raw_load_u64(al, 0) << b)
      i = 1
      while i < alen
        raw_store_u64(np, (off + i) * 8, (raw_load_u64(al, i * 8) << b) | __rt_lshr64(raw_load_u64(al, (i - 1) * 8), rsh))
        i += 1
    __bdiv_toom_no_spin_add(1)
    __bgcd_dc_sqrtrem(np, res + 16, m)
    __bdiv_toom_no_spin_add(-1)
  back = shift >> 1
  if back != 0
    rsh = 64 - back
    i = 0
    while i + 1 < m
      raw_store_u64(res + 16, i * 8, __rt_lshr64(raw_load_u64(res + 16, i * 8), back) | (raw_load_u64(res + 16, (i + 1) * 8) << rsh))
      i += 1
    raw_store_u64(res + 16, (m - 1) * 8, __rt_lshr64(raw_load_u64(res + 16, (m - 1) * 8), back))
  raw_store_u32(res, 4, m)
  __bdiv_toom_no_spin_add(-1)
  __bdiv_box_bigint(res)

# ---- Binary, Lehmer, Moller HGCD2, and Recursive Half-GCD ----

on arm64
  fn __bgcd_u64_binary(a, b) (i64 i64) i64
    asm <<~ASM
      cbz x0, 3f
      cbz x1, 4f
      rbit x2, x0
      rbit x3, x1
      clz x2, x2
      clz x3, x3
      lsr x0, x0, x2
      lsr x1, x1, x3
      cmp x2, x3
      csel x2, x2, x3, lo
      subs x3, x0, x1
      b.eq 2f
      nop
      nop
      nop
    6:
      rbit x4, x3
      clz x4, x4
      cneg x3, x3, lo
      csel x0, x1, x0, hs
      lsr x1, x3, x4
      subs x3, x0, x1
      b.ne 6b
    2:
      lsl x0, x0, x2
      ret
    3:
      mov x0, x1
    4:
      ret
    ASM

  fn __bgcd_odd_22(uh, ul, vh, vl) (i64 i64 i64 i64) u128
    asm <<~ASM
    1:
      subs x4, x1, x3
      cbz x4, 4f
      sbcs x5, x0, x2
      rbit x6, x4
      cneg x4, x4, lo
      cinv x5, x5, lo
      csel x3, x3, x1, hs
      csel x2, x2, x0, hs
      clz x6, x6
      neg x7, x6
      lsr x1, x4, x6
      lsl x7, x5, x7
      lsr x0, x5, x6
      orr x1, x1, x7
      orr x7, x0, x2
      cbnz x7, 1b
    2:
      subs x4, x1, x3
      b.eq 5f
      nop
      nop
    9:
      rbit x5, x4
      clz x5, x5
      cneg x4, x4, lo
      csel x1, x3, x1, hs
      lsr x3, x4, x5
      subs x4, x1, x3
      b.ne 9b
    4:
      subs x5, x0, x2
      b.eq 6f
      cneg x5, x5, lo
      csel x2, x2, x0, hs
      rbit x6, x5
      clz x6, x6
      lsr x1, x5, x6
      mov x0, xzr
      cbnz x2, 1b
      b 2b
    5:
      mov x0, x1
      mov x1, xzr
      ret
    6:
      mov x4, x0
      mov x0, x1
      mov x1, x4
      ret
    ASM

  fn __bgcd_linear_comb_pair_core(rx, ry, n, x, y, coeff) (i64 i64 i64 i64 i64 i64) i64
    asm <<~ASM
      mov x17, x5
      ldp x5, x6, [x17]
      ldp x7, x8, [x17, #16]
      mov x9, xzr
      mov x11, xzr
      cbz w2, 4f
    3:
      ldr x15, [x3], #8
      ldr x16, [x4], #8
      mul x12, x15, x5
      umulh x17, x15, x5
      mul x13, x16, x6
      umulh x14, x16, x6
      subs x12, x12, x13
      sbc x17, x17, x14
      asr x14, x9, #63
      adds x12, x12, x9
      adc x9, x17, x14
      str x12, [x0], #8
      mul x12, x16, x7
      umulh x17, x16, x7
      mul x13, x15, x8
      umulh x14, x15, x8
      subs x12, x12, x13
      sbc x17, x17, x14
      asr x14, x11, #63
      adds x12, x12, x11
      adc x11, x17, x14
      str x12, [x1], #8
      subs w2, w2, #1
      b.ne 3b
    4:
      orr x9, x9, x11
      cmp x9, xzr
      cset w0, eq
      ret
    ASM

on x86_64
  fn __bgcd_u64_binary(a_in, b_in) (i64 i64) i64
    Tungsten.alwaysinline!
    if a_in == 0
      return b_in
    if b_in == 0
      return a_in
    a = a_in
    b = b_in
    common = ctz(a | b)
    a = __rt_lshr64(a, ctz(a))
    while b != 0
      b = __rt_lshr64(b, ctz(b))
      if __rt_ult64(b, a) != 0
        sw = a
        a = b
        b = sw
      b -= a
    a << common

  -> __bgcd_odd_22(uh, ul, vh, vl) (i64 i64 i64 i64) u128
    u = (((uh ## u64) ## u128) << 64) | ((ul ## u64) ## u128) ## u128
    v = (((vh ## u64) ## u128) << 64) | ((vl ## u64) ## u128) ## u128
    while u != v
      if u < v
        t = u ## u128
        u = v
        v = t
      d = u - v ## u128
      d0 = (d ## u64) ## i64
      if d0 != 0
        u = d >> ctz(d0)
      else
        d1 = ((d >> 64) ## u64) ## i64
        u = (d >> 64) >> ctz(d1)
    u

  -> __bgcd_linear_comb_pair_core(rx, ry, n, x, y, coeff) (i64 i64 i64 i64 i64 i64) i64
    ux = (raw_load_u64(coeff, 0) ## u64) ## u128
    vx = (raw_load_u64(coeff, 8) ## u64) ## u128
    uy = (raw_load_u64(coeff, 16) ## u64) ## u128
    vy = (raw_load_u64(coeff, 24) ## u64) ## u128
    cux = 0 ## u128
    cvy = 0 ## u128
    cuy = 0 ## u128
    cvx = 0 ## u128
    bx = 0
    by = 0
    i = 0
    while i < n
      xi = (raw_load_u64(x, i * 8) ## u64) ## u128
      yi = (raw_load_u64(y, i * 8) ## u64) ## u128
      cux = cux + ux * xi
      cvy = cvy + vx * yi
      cuy = cuy + uy * yi
      cvx = cvx + vy * xi
      cux_l = (cux ## u64) ## i64
      cvy_l = (cvy ## u64) ## i64
      x0 = cux_l - cvy_l
      xb0 = __rt_ult64(cux_l, cvy_l)
      x1 = x0 - bx
      xb1 = __rt_ult64(x0, bx)
      raw_store_u64(rx, i * 8, x1)
      bx = xb0 | xb1
      cuy_l = (cuy ## u64) ## i64
      cvx_l = (cvx ## u64) ## i64
      y0 = cuy_l - cvx_l
      yb0 = __rt_ult64(cuy_l, cvx_l)
      y1 = y0 - by
      yb1 = __rt_ult64(y0, by)
      raw_store_u64(ry, i * 8, y1)
      by = yb0 | yb1
      cux = cux >> 64
      cvy = cvy >> 64
      cuy = cuy >> 64
      cvx = cvx >> 64
      i += 1
    (cux == cvy + ((bx ## u64) ## u128) && cuy == cvx + ((by ## u64) ## u128)) ? 1 : 0

-> __bgcd_u64_nonzero(a, b) (i64 i64) i64
  Tungsten.export!("w_rt_bn_gcd_u64_nonzero")
  __bgcd_u64_binary(a, b)

-> __bgcd_22(uh_in, ul_in, vh_in, vl_in) (i64 i64 i64 i64) u128
  us = ul_in != 0 ? ctz(ul_in) : (64 + ctz(uh_in))
  vs = vl_in != 0 ? ctz(vl_in) : (64 + ctz(vh_in))
  common = us < vs ? us : vs
  uh = uh_in
  ul = ul_in
  if us >= 64
    ul = __rt_lshr64(uh, us - 64)
    uh = 0
  elsif us > 0
    ul = __rt_lshr64(ul, us) | (uh << (64 - us))
    uh = __rt_lshr64(uh, us)
  vh = vh_in
  vl = vl_in
  if vs >= 64
    vl = __rt_lshr64(vh, vs - 64)
    vh = 0
  elsif vs > 0
    vl = __rt_lshr64(vl, vs) | (vh << (64 - vs))
    vh = __rt_lshr64(vh, vs)
  odd = __bgcd_odd_22(uh, ul, vh, vl) ## u128
  odd << common

-> __bgcd_cofactor_bound(q1) (i64) i64
  if q1 <= 16
    return __rt_udiv64(2305843009213693951, q1)
  2305843009213693951 / q1

-> __bgcd_iabs(v) (i64) i64
  v < 0 ? (0 - v) : v

# Writes (a, b, c, d) into abcd (32B), returns steps
-> __bgcd_lehmer_sim(xh_in, yh_in, abcd, allow_q2) (i64 i64 i64 i64) i64
  xh = xh_in
  yh = yh_in
  a = 1
  b = 0
  c = 0
  d = 1
  steps = 0
  while true
    # yh, xh < 2^63, |a|,|b|,|c|,|d| < 2^62 -> signed i64 addition never overflows!
    yc = yh + c
    yd = yh + d
    if yc <= 0 || yd <= 0
      break
    xa = xh + a
    xb = xh + b
    if xa < 0 || xb < 0
      break
    if xa < yc || xb < yd
      break
    xr = xa - yc
    yr = xb - yd
    q1 = 0
    q2 = 0
    if xr < yc && yr < yd
      q1 = 1
      q2 = 1
    elsif allow_q2 != 0 && xr >= yc && yr >= yd && xr - yc < yc && yr - yd < yd
      q1 = 2
      q2 = 2
    else
      q1 = __rt_udiv64(xa, yc)
      q2 = __rt_udiv64(xb, yd)
    if q1 != q2 || q1 == 0 || q1 < 0
      break
    bound = __bgcd_cofactor_bound(q1)
    if __rt_ult64(bound, __bgcd_iabs(c)) != 0 || __rt_ult64(bound, __bgcd_iabs(d)) != 0
      break
    t = a - q1 * c
    a = c
    c = t
    t = b - q1 * d
    b = d
    d = t
    r = xh - q1 * yh
    xh = yh
    yh = r
    steps += 1
  raw_store_u64(abcd, 0, a)
  raw_store_u64(abcd, 8, b)
  raw_store_u64(abcd, 16, c)
  raw_store_u64(abcd, 24, d)
  steps

-> __bgcd_lehmer_sim_double(xh, xl, yh, yl, abcd) (i64 i64 i64 i64 i64) i64
  x = (((xh ## u64) ## u128) << 64) | ((xl ## u64) ## u128) ## u128
  y = (((yh ## u64) ## u128) << 64) | ((yl ## u64) ## u128) ## u128
  a = 1
  b = 0
  c = 0
  d = 1
  steps = 0
  round = 0
  while round < 2
    xhi = ((x >> 64) ## u64) ## i64
    yhi = ((y >> 64) ## u64) ## i64
    if xhi == 0 || yhi == 0
      break
    xlo = (x ## u64) ## i64
    ylo = (y ## u64) ## i64
    lz = clz(xhi)
    xt = (xhi << lz) | (lz != 0 ? __rt_lshr64(xlo, 64 - lz) : 0)
    yt = (yhi << lz) | (lz != 0 ? __rt_lshr64(ylo, 64 - lz) : 0)
    # Shift down by 1 so signed i64 window additions cannot wrap
    xt = __rt_lshr64(xt, 1)
    yt = __rt_lshr64(yt, 1)
    if yt == 0
      break
    la = 1
    lb = 0
    lc = 0
    ld = 1
    local_steps = 0
    stalled = 0
    while true
      yc = yt + lc
      yd = yt + ld
      if yc <= 0 || yd <= 0
        break
      xa = xt + la
      xb = xt + lb
      if xa < 0 || xb < 0 || xa < yc || xb < yd
        break
      xr = xa - yc
      yr = xb - yd
      q1 = 0
      q2 = 0
      if xr < yc && yr < yd
        q1 = 1
        q2 = 1
      else
        q1 = __rt_udiv64(xa, yc)
        q2 = __rt_udiv64(xb, yd)
      if q1 != q2 || q1 <= 0
        break
      bound = __bgcd_cofactor_bound(q1)
      if __rt_ult64(bound, __bgcd_iabs(lc)) != 0 || __rt_ult64(bound, __bgcd_iabs(ld)) != 0 || __rt_ult64(bound, __bgcd_iabs(c)) != 0 || __rt_ult64(bound, __bgcd_iabs(d)) != 0
        stalled = 1
        break
      # Check y * q1 <= x without u128 overflow
      q1u = (q1 ## u64) ## u128
      if (y >> 64) != 0 && (((y >> 64) ## u64) ## i64) != 0 && __bdiv_mulhi_u64(((y >> 64) ## u64) ## i64, q1) != 0
        stalled = 1
        break
      prod = y * q1u ## u128
      if __rt_ult64(((prod >> 64) ## u64) ## i64, ((y >> 64) ## u64) ## i64) != 0 || prod > x
        stalled = 1
        break
      t = la - q1 * lc
      la = lc
      lc = t
      t = lb - q1 * ld
      lb = ld
      ld = t
      wr = xt - q1 * yt
      xt = yt
      yt = wr
      t = a - q1 * c
      a = c
      c = t
      t = b - q1 * d
      b = d
      d = t
      r = x - prod ## u128
      x = y
      y = r
      local_steps += 1
      steps += 1
    if local_steps == 0 || stalled != 0
      break
    round += 1
  raw_store_u64(abcd, 0, a)
  raw_store_u64(abcd, 8, b)
  raw_store_u64(abcd, 16, c)
  raw_store_u64(abcd, 24, d)
  steps

fn __bgcd_sim_magnitudes(x, xlen, y, ylen, abcd) (i64 i64 i64 i64 i64) i64
  top = xlen - 1
  lz = clz(raw_load_u64(x, top * 8))
  if xlen >= 32
    x1 = raw_load_u64(x, top * 8)
    x0 = raw_load_u64(x, (top - 1) * 8)
    xm = raw_load_u64(x, (top - 2) * 8)
    y1 = top < ylen ? raw_load_u64(y, top * 8) : 0
    y0 = top - 1 < ylen ? raw_load_u64(y, (top - 1) * 8) : 0
    ym = top - 2 < ylen ? raw_load_u64(y, (top - 2) * 8) : 0
    xh = (x1 << lz) | (lz != 0 ? __rt_lshr64(x0, 64 - lz) : 0)
    xl = (x0 << lz) | (lz != 0 ? __rt_lshr64(xm, 64 - lz) : 0)
    yh = (y1 << lz) | (lz != 0 ? __rt_lshr64(y0, 64 - lz) : 0)
    yl = (y0 << lz) | (lz != 0 ? __rt_lshr64(ym, 64 - lz) : 0)
    return yh != 0 ? __bgcd_lehmer_sim_double(xh, xl, yh, yl, abcd) : 0
  xh = raw_load_u64(x, top * 8) << lz
  if lz != 0 && top > 0
    xh = xh | __rt_lshr64(raw_load_u64(x, (top - 1) * 8), 64 - lz)
  yh = 0
  if ylen > top
    yh = raw_load_u64(y, top * 8) << lz
    if lz != 0 && top > 0
      yh = yh | __rt_lshr64(raw_load_u64(y, (top - 1) * 8), 64 - lz)
  elsif ylen == top && lz != 0
    yh = __rt_lshr64(raw_load_u64(y, (top - 1) * 8), 64 - lz)
  xh = __rt_lshr64(xh, 1)
  yh = __rt_lshr64(yh, 1)
  yh != 0 ? __bgcd_lehmer_sim(xh, yh, abcd, xlen <= 4 ? 1 : 0) : 0

-> __bgcd_hgcd2_magnitudes(x, xlen, y, ylen, m4) (i64 i64 i64 i64 i64) i64
  top = xlen - 1
  lz = clz(raw_load_u64(x, top * 8))
  x1 = raw_load_u64(x, top * 8)
  x0 = raw_load_u64(x, (top - 1) * 8)
  xm = top > 1 ? raw_load_u64(x, (top - 2) * 8) : 0
  y1 = top < ylen ? raw_load_u64(y, top * 8) : 0
  y0 = top - 1 < ylen ? raw_load_u64(y, (top - 1) * 8) : 0
  ym = (top > 1 && top - 2 < ylen) ? raw_load_u64(y, (top - 2) * 8) : 0
  ah = (x1 << lz) | (lz != 0 ? __rt_lshr64(x0, 64 - lz) : 0)
  al = (x0 << lz) | (lz != 0 ? __rt_lshr64(xm, 64 - lz) : 0)
  bh = (y1 << lz) | (lz != 0 ? __rt_lshr64(y0, 64 - lz) : 0)
  bl = (y0 << lz) | (lz != 0 ? __rt_lshr64(ym, 64 - lz) : 0)
  a = (((ah ## u64) ## u128) << 64) | ((al ## u64) ## u128) ## u128
  b = (((bh ## u64) ## u128) << 64) | ((bl ## u64) ## u128) ## u128
  u00 = 1
  u01 = 0
  u10 = 0
  u11 = 1
  steps = 0
  while true
    # Half-step 1: a -= q * b
    if a < b
      break
    g = a - b ## u128
    qv = 0
    if g < b
      qv = 1
    elsif g - b < b
      qv = 2
      g = g - b
    else
      bhi = ((b >> 64) ## u64) ## i64
      if bhi == 0
        break
      ahi = ((a >> 64) ## u64) ## i64
      qv = __rt_udiv64(ahi, bhi)
      if __rt_ult64(bhi, qv) != 0
        break
      qm1 = qv - 1
      p = (((b ## u64) ## u128) * ((qm1 ## u64) ## u128)) + ((((bhi * qm1) ## u64) ## u128) << 64) ## u128
      g = a - p
      if g >= b
        g = g - b
      else
        qv -= 1
    if __bdiv_mulhi_u64(qv, u00) != 0
      break
    c0n = qv * u00 + u01
    if c0n < 0 || __rt_ult64(c0n, u01) != 0
      break
    c1n = qv * u10 + u11
    if (g >> 64) == 0 && __rt_ult64((g ## u64) ## i64, c0n) != 0
      break
    d = b - g ## u128
    if (d >> 64) == 0 && __rt_ult64((d ## u64) ## i64, u10 + c1n) != 0
      break
    a = g
    u01 = c0n
    u11 = c1n
    steps += 1

    # Half-step 2: b -= q * a
    if b < a
      break
    g2 = b - a ## u128
    qv2 = 0
    if g2 < a
      qv2 = 1
    elsif g2 - a < a
      qv2 = 2
      g2 = g2 - a
    else
      ahi2 = ((a >> 64) ## u64) ## i64
      if ahi2 == 0
        break
      bhi2 = ((b >> 64) ## u64) ## i64
      qv2 = __rt_udiv64(bhi2, ahi2)
      if __rt_ult64(ahi2, qv2) != 0
        break
      qm1_2 = qv2 - 1
      p2 = (((a ## u64) ## u128) * ((qm1_2 ## u64) ## u128)) + ((((ahi2 * qm1_2) ## u64) ## u128) << 64) ## u128
      g2 = b - p2
      if g2 >= a
        g2 = g2 - a
      else
        qv2 -= 1
    if __bdiv_mulhi_u64(qv2, u01) != 0
      break
    r0n = qv2 * u01 + u00
    if r0n < 0 || __rt_ult64(r0n, u00) != 0
      break
    r1n = qv2 * u11 + u10
    if (g2 >> 64) == 0 && __rt_ult64((g2 ## u64) ## i64, r1n) != 0
      break
    d2 = a - g2 ## u128
    if (d2 >> 64) == 0 && __rt_ult64((d2 ## u64) ## i64, u01 + r0n) != 0
      break
    b = g2
    u00 = r0n
    u10 = r1n
    steps += 1

  raw_store_u64(m4, 0, u00)
  raw_store_u64(m4, 8, u01)
  raw_store_u64(m4, 16, u10)
  raw_store_u64(m4, 24, u11)
  steps

-> __bgcd_linear_comb_pair(rx, ry, n, x, y, ux, vx, uy, vy, rxlen_s, rylen_s) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  if ux == 1 && uy == 1 && (vx == 0 || vy == 0)
    bw = 0
    if vy == 0
      if vx == 1
        bw = (ccall_nobox("w_rt_bn_sub_n", rx ## i64, x ## i64, y ## i64, n ## i64) ## i64) + 0
      elsif vx != 0
        if n >= 32
          bw = (ccall_nobox("w_rt_bn_submul_from_1", rx ## i64, x ## i64, y ## i64, n ## i64, vx ## i64) ## i64) + 0
        else
          raw_memcpy(rx, x, n * 8)
          bw = (ccall_nobox("bn_submul_1", rx ## i64, y ## i64, n ## i64, vx ## i64) ## i64) + 0
      else
        raw_memcpy(rx, x, n * 8)
      if bw != 0
        return 0
      raw_memcpy(ry, y, n * 8)
    else
      if vy == 1
        bw = (ccall_nobox("w_rt_bn_sub_n", ry ## i64, y ## i64, x ## i64, n ## i64) ## i64) + 0
      else
        if n >= 32
          bw = (ccall_nobox("w_rt_bn_submul_from_1", ry ## i64, y ## i64, x ## i64, n ## i64, vy ## i64) ## i64) + 0
        else
          raw_memcpy(ry, y, n * 8)
          bw = (ccall_nobox("bn_submul_1", ry ## i64, x ## i64, n ## i64, vy ## i64) ## i64) + 0
      if bw != 0
        return 0
      raw_memcpy(rx, x, n * 8)
    raw_store_u64(rxlen_s, 0, __bdiv_bz_trim(rx, n))
    raw_store_u64(rylen_s, 0, __bdiv_bz_trim(ry, n))
    return 1
  if ux == 1 && vx != 0 && vy != 0 && __bdiv_mulhi_u64(vx, vy) == 0 && (vx * vy + 1) == uy && __rt_ult64(vx * vy + 1, 1) == 0
    bw = 0
    if vx == 1
      bw = (ccall_nobox("w_rt_bn_sub_n", rx ## i64, x ## i64, y ## i64, n ## i64) ## i64) + 0
    elsif n >= 32
      bw = (ccall_nobox("w_rt_bn_submul_from_1", rx ## i64, x ## i64, y ## i64, n ## i64, vx ## i64) ## i64) + 0
    else
      raw_memcpy(rx, x, n * 8)
      bw = (ccall_nobox("bn_submul_1", rx ## i64, y ## i64, n ## i64, vx ## i64) ## i64) + 0
    if bw != 0
      return 0
    if vy == 1
      bw = (ccall_nobox("w_rt_bn_sub_n", ry ## i64, y ## i64, rx ## i64, n ## i64) ## i64) + 0
    elsif n >= 32
      bw = (ccall_nobox("w_rt_bn_submul_from_1", ry ## i64, y ## i64, rx ## i64, n ## i64, vy ## i64) ## i64) + 0
    else
      raw_memcpy(ry, y, n * 8)
      bw = (ccall_nobox("bn_submul_1", ry ## i64, rx ## i64, n ## i64, vy ## i64) ## i64) + 0
    if bw != 0
      return 0
    raw_store_u64(rxlen_s, 0, __bdiv_bz_trim(rx, n))
    raw_store_u64(rylen_s, 0, __bdiv_bz_trim(ry, n))
    return 1
  coeff = __bi_tls(0) + 15680 # 32B leaf scratch
  raw_store_u64(coeff, 0, ux)
  raw_store_u64(coeff, 8, vx)
  raw_store_u64(coeff, 16, uy)
  raw_store_u64(coeff, 24, vy)
  if __bgcd_linear_comb_pair_core(rx, ry, n, x, y, coeff) == 0
    return 0
  raw_store_u64(rxlen_s, 0, __bdiv_bz_trim(rx, n))
  raw_store_u64(rylen_s, 0, __bdiv_bz_trim(ry, n))
  1

# ---- Recursive HGCD Matrix Tree & Block Reduction ----

-> __bgcd_hgcd_top_den(n) (i64) i64
  if n < 2048
    return 4
  if n < 3072
    return 8
  if n < 6144
    return 5
  6

-> __bgcd_hgcd_work_den(n) (i64) i64
  n >= 6144 ? 2 : 4

# +96 extra words at end of level workspace hold per-level pointer/length arrays + WToomPointSet (zero malloc!)
-> __bgcd_hgcd_level_ws_need(cap, work_den) (i64 i64) i64
  hcap = (cap + work_den - 1) / work_den
  mcap = (hcap + 1) / 2 + 12
  pcap = cap + mcap + 2
  max_m = 2 * hcap
  depth = 0
  z = max_m
  while z > 1
    z = (z + 1) / 2
    depth += 1
  tree_stride = 12 * mcap + 14
  4 * hcap + 4 * max_m + 12 * mcap + tree_stride * depth + 4 * pcap + 128

-> __bgcd_hgcd_ws_need(cap, work_den) (i64 i64) i64
  total = __bgcd_hgcd_level_ws_need(cap, work_den)
  hcap = (cap + work_den - 1) / work_den
  if hcap >= 512
    total += __bgcd_hgcd_ws_need(hcap, work_den)
  total

-> __bgcd_matrix_product(out, a, an, b, bn) (i64 i64 i64 i64 i64) i64
  if an == 0 || bn == 0
    return 0
  if an == 1 && bn == 1
    a0 = raw_load_u64(a, 0)
    b0 = raw_load_u64(b, 0)
    hi = __bdiv_mulhi_u64(a0, b0)
    raw_store_u64(out, 0, a0 * b0)
    raw_store_u64(out, 8, hi)
    return hi != 0 ? 2 : 1
  if bn == 1
    c = (ccall_nobox("w_rt_bn_mul_1", out ## i64, a ## i64, an ## i64, raw_load_u64(b, 0) ## i64) ## i64) + 0
    raw_store_u64(out, an * 8, c)
    return c != 0 ? (an + 1) : __bdiv_bz_trim(out, an)
  if an == 1
    c = (ccall_nobox("w_rt_bn_mul_1", out ## i64, b ## i64, bn ## i64, raw_load_u64(a, 0) ## i64) ## i64) + 0
    raw_store_u64(out, bn * 8, c)
    return c != 0 ? (bn + 1) : __bdiv_bz_trim(out, bn)
  if an <= 24 || bn <= 24
    ccall_nobox("w_rt_bigint_mul_schoolbook_into", out ## i64, a ## i64, an ## i64, b ## i64, bn ## i64)
    return __bdiv_bz_trim(out, an + bn)
  ccall_nobox("w_rt_bigint_mul_dispatch", out ## i64, a ## i64, an ## i64, b ## i64, bn ## i64)
  __bdiv_bz_trim(out, an + bn)

-> __bgcd_matrix_add_products(out, cap, a, an, b, bn) (i64 i64 i64 i64 i64 i64) i64
  n = an > bn ? an : bn
  if n == 0
    return 0
  if n >= cap
    return -1
  if an < n
    raw_memset(a + an * 8, 0, (n - an) * 8)
  if bn < n
    raw_memset(b + bn * 8, 0, (n - bn) * 8)
  carry = (ccall_nobox("w_rt_bn_add_n", out ## i64, a ## i64, b ## i64, n ## i64) ## i64) + 0
  if carry != 0
    raw_store_u64(out, n * 8, carry)
    n += 1
  n

-> __bgcd_matrix_multiply(out_p, ol_p, left_p, ll_p, right_p, rl_p, cap, p0, p1) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  row = 0
  while row < 2
    col = 0
    while col < 2
      oi = 2 * row + col
      n0 = __bgcd_matrix_product(p0, raw_load_u64(left_p, (2 * row) * 8), raw_load_u64(ll_p, (2 * row) * 8), raw_load_u64(right_p, col * 8), raw_load_u64(rl_p, col * 8))
      n1 = __bgcd_matrix_product(p1, raw_load_u64(left_p, (2 * row + 1) * 8), raw_load_u64(ll_p, (2 * row + 1) * 8), raw_load_u64(right_p, (2 + col) * 8), raw_load_u64(rl_p, (2 + col) * 8))
      res_l = __bgcd_matrix_add_products(raw_load_u64(out_p, oi * 8), cap, p0, n0, p1, n1)
      raw_store_u64(ol_p, oi * 8, res_l)
      if res_l < 0
        return 0
      col += 1
    row += 1
  1

-> __bgcd_matrix_product_tree(leaves, count, out_p, ol_p, cap, scratch) (i64 i64 i64 i64 i64 i64) i64
  if count == 1
    i = 0
    while i < 4
      v = raw_load_u64(leaves, i * 8)
      if v != 0
        raw_store_u64(raw_load_u64(out_p, i * 8), 0, v)
      raw_store_u64(ol_p, i * 8, v != 0 ? 1 : 0)
      i += 1
    return 1
  if count == 2
    l = leaves
    r = leaves + 32
    row = 0
    while row < 2
      col = 0
      while col < 2
        oi = 2 * row + col
        optr = raw_load_u64(out_p, oi * 8)
        pr0 = ((raw_load_u64(l, (2 * row) * 8) ## u64) ## u128) * ((raw_load_u64(r, col * 8) ## u64) ## u128) ## u128
        pr1 = ((raw_load_u64(l, (2 * row + 1) * 8) ## u64) ## u128) * ((raw_load_u64(r, (2 + col) * 8) ## u64) ## u128) ## u128
        sum = pr0 + pr1 ## u128
        c = sum < pr0 ? 1 : 0
        lo = (sum ## u64) ## i64
        hi = ((sum >> 64) ## u64) ## i64
        if c != 0
          if cap < 3
            return 0
          raw_store_u64(optr, 0, lo)
          raw_store_u64(optr, 8, hi)
          raw_store_u64(optr, 16, 1)
          raw_store_u64(ol_p, oi * 8, 3)
        elsif hi != 0
          if cap < 2
            return 0
          raw_store_u64(optr, 0, lo)
          raw_store_u64(optr, 8, hi)
          raw_store_u64(ol_p, oi * 8, 2)
        elsif lo != 0
          if cap < 1
            return 0
          raw_store_u64(optr, 0, lo)
          raw_store_u64(ol_p, oi * 8, 1)
        else
          raw_store_u64(ol_p, oi * 8, 0)
        col += 1
      row += 1
    return 1
  left_cnt = count / 2
  right_cnt = count - left_cnt
  # Layout in scratch (stride = 12*cap + 14 words):
  #   left[0..3] data (4*cap), right[0..3] data (4*cap), p0 (2*cap+1), p1 (2*cap+1), meta (12 words: left_p[4], right_p[4], ll[4].. wait 16 words -> +18 words? No: 4+4+4+4=16 words -> let's make stride 12*cap + 18!)
  p0 = scratch + 8 * cap * 8
  p1 = p0 + (2 * cap + 1) * 8
  meta = p1 + (2 * cap + 1) * 8   # 16 words = 128B (fits in +14? Wait: 2 + 16 = 18 -> let's use raw_malloc(128) for meta!)
  mblk = raw_malloc(128)
  left_p = mblk
  right_p = mblk + 32
  ll_p = mblk + 64
  rl_p = mblk + 96
  i = 0
  while i < 4
    raw_store_u64(left_p, i * 8, scratch + i * cap * 8)
    raw_store_u64(right_p, i * 8, scratch + (4 + i) * cap * 8)
    i += 1
  child = p1 + (2 * cap + 1) * 8
  if __bgcd_matrix_product_tree(leaves, left_cnt, left_p, ll_p, cap, child) == 0 || __bgcd_matrix_product_tree(leaves + 32 * left_cnt, right_cnt, right_p, rl_p, cap, child) == 0
    raw_free(mblk)
    return 0
  ok = __bgcd_matrix_multiply(out_p, ol_p, left_p, ll_p, right_p, rl_p, cap, p0, p1)
  raw_free(mblk)
  ok

-> __bgcd_hgcd_finish_row_low(out, out_cap, p0, n0_in, p1, n1, p, hi, hin, prod_cap, out_len_s) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  n0 = n0_in
  if n0 > prod_cap || n1 > prod_cap
    return 0
  if hin != 0
    hi_end = p + hin
    if hi_end > prod_cap
      return 0
    if n0 < hi_end
      raw_memset(p0 + n0 * 8, 0, (hi_end - n0) * 8)
      n0 = hi_end
    carry = (ccall_nobox("w_rt_bn_add_n", (p0 + p * 8) ## i64, (p0 + p * 8) ## i64, hi ## i64, hin ## i64) ## i64) + 0
    i = p + hin
    while carry != 0
      if i >= n0
        if i >= prod_cap
          return 0
        raw_store_u64(p0, i * 8, carry)
        n0 = i + 1
        break
      s = raw_load_u64(p0, i * 8) + 1
      raw_store_u64(p0, i * 8, s)
      carry = s == 0 ? 1 : 0
      i += 1
  if __rt_sext32(ccall_nobox("w_rt_mag_cmp", p0 ## i64, n0 ## i64, p1 ## i64, n1 ## i64) ## i64) < 0
    return 0
  n = n0 > n1 ? n0 : n1
  if n1 < n
    raw_memset(p1 + n1 * 8, 0, (n - n1) * 8)
  if n0 < n
    raw_memset(p0 + n0 * 8, 0, (n - n0) * 8)
  if (ccall_nobox("w_rt_bn_sub_n", p0 ## i64, p0 ## i64, p1 ## i64, n ## i64) ## i64) != 0
    return 0
  n = __bdiv_bz_trim(p0, n)
  if n > out_cap
    return 0
  if n > 0
    raw_memcpy(out, p0, n * 8)
  if n < out_cap
    raw_memset(out + n * 8, 0, (out_cap - n) * 8)
  raw_store_u64(out_len_s, 0, n)
  1

-> __bgcd_hgcd_apply_row_low(out, out_cap, pc, pcn, pv, nc, ncn, nv, p, hi, hin, p0, p1, prod_cap, out_len_s) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  n0 = __bgcd_matrix_product(p0, pc, pcn, pv, __bdiv_bz_trim(pv, p))
  n1 = __bgcd_matrix_product(p1, nc, ncn, nv, __bdiv_bz_trim(nv, p))
  __bgcd_hgcd_finish_row_low(out, out_cap, p0, n0, p1, n1, p, hi, hin, prod_cap, out_len_s)

-> __bgcd_hgcd_block(x, xlen, y, ylen, rx, min_result, ry, cap, mem, rxlen_s, rylen_s, out_mat_p, out_ml_p, out_det_s, allow_rec, work_den) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  top_den = allow_rec > 0 ? work_den : __bgcd_hgcd_top_den(xlen)
  p = ((top_den - 1) * xlen) / top_den
  h = xlen - p
  hcap = (cap + work_den - 1) / work_den
  mcap = (hcap + 1) / 2 + 12
  prod_cap = cap + mcap + 2
  if h < 8 || ylen <= p
    return 0
  hx = mem ## i64
  hy = hx + hcap * 8 ## i64
  hnx = hy + hcap * 8 ## i64
  hny = hnx + hcap * 8 ## i64
  max_m = 2 * hcap
  leaves = hny + hcap * 8
  matrix = leaves + 32 * max_m
  step_matrix = matrix + 4 * mcap * 8
  tmp_matrix = matrix + 8 * mcap * 8
  depth = 0
  z = max_m
  while z > 1
    z = (z + 1) / 2
    depth += 1
  tree_stride = 12 * mcap + 14
  tree_scratch = matrix + 12 * mcap * 8
  prod0 = tree_scratch + tree_stride * depth * 8
  prod1 = prod0 + prod_cap * 8
  prod2 = prod1 + prod_cap * 8
  prod3 = prod2 + prod_cap * 8
  # Local 128-word (1024B) descriptor area inside this level's workspace!
  loc = prod3 + prod_cap * 8
  child_mem = mem + __bgcd_hgcd_level_ws_need(cap, work_den) * 8

  acc_p = loc            # 32B
  step_p = loc + 32      # 32B
  tmp_p = loc + 64       # 32B
  cur_p = loc + 96       # 32B
  tail_p = loc + 128     # 32B
  al_p = loc + 160       # 32B
  sl_p = loc + 192       # 32B
  fl_p = loc + 224       # 32B
  tl_p = loc + 256       # 32B
  cl_p = loc + 288       # 32B
  sc_s = loc + 320       # 128B (m4, abcd, hnxl, hnyl, step_det)
  toom_set = loc + 448   # 400B WToomPointSet
  raw_memset(loc, 0, 896)
  i = 0
  while i < 4
    raw_store_u64(acc_p, i * 8, matrix + i * mcap * 8)
    raw_store_u64(step_p, i * 8, step_matrix + i * mcap * 8)
    raw_store_u64(tmp_p, i * 8, tmp_matrix + i * mcap * 8)
    i += 1

  raw_memcpy(hx, x + p * 8, (xlen - p) * 8)
  yh = ylen - p
  raw_memcpy(hy, y + p * 8, yh * 8)
  if yh < h
    raw_memset(hy + yh * 8, 0, (h - yh) * 8)
  hxl = __bdiv_bz_trim(hx, h)
  hyl = __bdiv_bz_trim(hy, yh)
  if hyl == 0 || __rt_sext32(ccall_nobox("w_rt_mag_cmp", hx ## i64, hxl ## i64, hy ## i64, hyl ## i64) ## i64) < 0
    return 0

  det = 1
  success = 0
  have_acc = 0
  used_rec = 0
  mat_cnt = 0
  target = h / 2 + 1
  if min_result > p && (min_result - p) > target
    target = min_result - p

  while hxl > target && hyl > (h - hxl + 4)
    if allow_rec > 0 && h >= 512 && hxl > target + 24
      i = 0
      while i < 4
        raw_store_u64(step_p, i * 8, step_matrix + i * mcap * 8)
        i += 1
      if mat_cnt != 0
        if have_acc == 0
          if __bgcd_matrix_product_tree(leaves, mat_cnt, acc_p, al_p, mcap, tree_scratch) == 0
            return 0
          have_acc = 1
        else
          if __bgcd_matrix_product_tree(leaves, mat_cnt, step_p, fl_p, mcap, tree_scratch) == 0
            return 0
          if __bgcd_matrix_multiply(tmp_p, tl_p, acc_p, al_p, step_p, fl_p, mcap, prod0, prod1) == 0
            return 0
          i = 0
          while i < 4
            ht = raw_load_u64(acc_p, i * 8)
            raw_store_u64(acc_p, i * 8, raw_load_u64(tmp_p, i * 8))
            raw_store_u64(tmp_p, i * 8, ht)
            raw_store_u64(al_p, i * 8, raw_load_u64(tl_p, i * 8))
            i += 1
        mat_cnt = 0
      if __bgcd_hgcd_block(hx, hxl, hy, hyl, hnx, target + 2, hny, hcap, child_mem, sc_s + 64, sc_s + 72, step_p, sl_p, sc_s + 80, allow_rec - 1, work_den) != 0
        ht = hx ## i64
        hx = hnx
        hnx = ht
        ht = hy ## i64
        hy = hny
        hny = ht
        hxl = raw_load_u64(sc_s + 64, 0)
        hyl = raw_load_u64(sc_s + 72, 0)
        step_det = raw_load_u64(sc_s + 80, 0)
        if __rt_sext32(ccall_nobox("w_rt_mag_cmp", hx ## i64, hxl ## i64, hy ## i64, hyl ## i64) ## i64) < 0
          ht = hx ## i64
          hx = hy
          hy = ht
          lt = hxl
          hxl = hyl
          hyl = lt
          s0 = raw_load_u64(step_p, 0)
          raw_store_u64(step_p, 0, raw_load_u64(step_p, 8))
          raw_store_u64(step_p, 8, s0)
          s2 = raw_load_u64(step_p, 16)
          raw_store_u64(step_p, 16, raw_load_u64(step_p, 24))
          raw_store_u64(step_p, 24, s2)
          l0 = raw_load_u64(sl_p, 0)
          raw_store_u64(sl_p, 0, raw_load_u64(sl_p, 8))
          raw_store_u64(sl_p, 8, l0)
          l2 = raw_load_u64(sl_p, 16)
          raw_store_u64(sl_p, 16, raw_load_u64(sl_p, 24))
          raw_store_u64(sl_p, 24, l2)
          step_det = 0 - step_det
        if have_acc == 0
          i = 0
          while i < 4
            sli = raw_load_u64(sl_p, i * 8)
            if sli != 0
              raw_memcpy(raw_load_u64(acc_p, i * 8), raw_load_u64(step_p, i * 8), sli * 8)
            raw_store_u64(al_p, i * 8, sli)
            i += 1
          have_acc = 1
        else
          if __bgcd_matrix_multiply(tmp_p, tl_p, acc_p, al_p, step_p, sl_p, mcap, prod0, prod1) == 0
            return 0
          i = 0
          while i < 4
            ht = raw_load_u64(acc_p, i * 8)
            raw_store_u64(acc_p, i * 8, raw_load_u64(tmp_p, i * 8))
            raw_store_u64(tmp_p, i * 8, ht)
            raw_store_u64(al_p, i * 8, raw_load_u64(tl_p, i * 8))
            i += 1
        det *= step_det
        success = 1
        used_rec = 1
        next

    if hxl >= 3
      h2_steps = __bgcd_hgcd2_magnitudes(hx, hxl, hy, hyl, sc_s)
      if h2_steps > 0
        m0 = raw_load_u64(sc_s, 0)
        m1 = raw_load_u64(sc_s, 8)
        m2 = raw_load_u64(sc_s, 16)
        m3 = raw_load_u64(sc_s, 24)
        valid = 0
        if (h2_steps & 1) == 0
          valid = __bgcd_linear_comb_pair(hnx, hny, hxl, hx, hy, m3, m1, m0, m2, sc_s + 64, sc_s + 72)
        else
          valid = __bgcd_linear_comb_pair(hny, hnx, hxl, hx, hy, m3, m1, m0, m2, sc_s + 72, sc_s + 64)
        if valid != 0
          if mat_cnt >= max_m
            return 0
          leaf = leaves + 32 * mat_cnt
          mat_cnt += 1
          if (h2_steps & 1) == 0
            raw_store_u64(leaf, 0, m0)
            raw_store_u64(leaf, 8, m1)
            raw_store_u64(leaf, 16, m2)
            raw_store_u64(leaf, 24, m3)
          else
            raw_store_u64(leaf, 0, m1)
            raw_store_u64(leaf, 8, m0)
            raw_store_u64(leaf, 16, m3)
            raw_store_u64(leaf, 24, m2)
            det = 0 - det
          ht = hx ## i64
          hx = hnx
          hnx = ht
          ht = hy ## i64
          hy = hny
          hny = ht
          hxl = raw_load_u64(sc_s + 64, 0)
          hyl = raw_load_u64(sc_s + 72, 0)
          if __rt_sext32(ccall_nobox("w_rt_mag_cmp", hx ## i64, hxl ## i64, hy ## i64, hyl ## i64) ## i64) < 0
            ht = hx ## i64
            hx = hy
            hy = ht
            lt = hxl
            hxl = hyl
            hyl = lt
            t0 = raw_load_u64(leaf, 0)
            t2 = raw_load_u64(leaf, 16)
            raw_store_u64(leaf, 0, raw_load_u64(leaf, 8))
            raw_store_u64(leaf, 8, t0)
            raw_store_u64(leaf, 16, raw_load_u64(leaf, 24))
            raw_store_u64(leaf, 24, t2)
            det = 0 - det
          success = 1
          next

    steps = __bgcd_sim_magnitudes(hx, hxl, hy, hyl, sc_s + 32)
    if steps == 0
      break
    ca = raw_load_u64(sc_s + 32, 0)
    cb = raw_load_u64(sc_s + 32, 8)
    cc = raw_load_u64(sc_s + 32, 16)
    cd = raw_load_u64(sc_s + 32, 24)
    valid = 0
    if (steps & 1) == 0
      valid = __bgcd_linear_comb_pair(hnx, hny, hxl, hx, hy, ca, 0 - cb, cd, 0 - cc, sc_s + 64, sc_s + 72)
    else
      valid = __bgcd_linear_comb_pair(hnx, hny, hxl, hy, hx, cb, 0 - ca, cc, 0 - cd, sc_s + 64, sc_s + 72)
    if valid == 0
      break
    if mat_cnt >= max_m
      return 0
    leaf = leaves + 32 * mat_cnt
    mat_cnt += 1
    if (steps & 1) == 0
      raw_store_u64(leaf, 0, cd)
      raw_store_u64(leaf, 8, 0 - cb)
      raw_store_u64(leaf, 16, 0 - cc)
      raw_store_u64(leaf, 24, ca)
    else
      raw_store_u64(leaf, 0, 0 - cd)
      raw_store_u64(leaf, 8, cb)
      raw_store_u64(leaf, 16, cc)
      raw_store_u64(leaf, 24, 0 - ca)
      det = 0 - det
    ht = hx ## i64
    hx = hnx
    hnx = ht
    ht = hy ## i64
    hy = hny
    hny = ht
    hxl = raw_load_u64(sc_s + 64, 0)
    hyl = raw_load_u64(sc_s + 72, 0)
    if __rt_sext32(ccall_nobox("w_rt_mag_cmp", hx ## i64, hxl ## i64, hy ## i64, hyl ## i64) ## i64) < 0
      ht = hx ## i64
      hx = hy
      hy = ht
      lt = hxl
      hxl = hyl
      hyl = lt
      t0 = raw_load_u64(leaf, 0)
      t2 = raw_load_u64(leaf, 16)
      raw_store_u64(leaf, 0, raw_load_u64(leaf, 8))
      raw_store_u64(leaf, 8, t0)
      raw_store_u64(leaf, 16, raw_load_u64(leaf, 24))
      raw_store_u64(leaf, 24, t2)
      det = 0 - det
    success = 1

  if success == 0 || hxl > (h - 8)
    return 0
  if mat_cnt != 0
    if have_acc != 0
      i = 0
      while i < 4
        raw_store_u64(tail_p, i * 8, step_matrix + i * mcap * 8)
        i += 1
    else
      raw_memcpy(tail_p, acc_p, 32)
    if __bgcd_matrix_product_tree(leaves, mat_cnt, tail_p, tl_p, mcap, tree_scratch) == 0
      return 0
    if have_acc != 0
      if __bgcd_matrix_multiply(tmp_p, cl_p, acc_p, al_p, tail_p, tl_p, mcap, prod0, prod1) == 0
        return 0
      raw_memcpy(cur_p, tmp_p, 32)
    else
      raw_memcpy(cur_p, acc_p, 32)
      raw_memcpy(cl_p, tl_p, 32)
  else
    if have_acc == 0
      return 0
    raw_memcpy(cur_p, acc_p, 32)
    raw_memcpy(cl_p, al_p, 32)

  c0 = raw_load_u64(cur_p, 0)
  c1 = raw_load_u64(cur_p, 8)
  c2 = raw_load_u64(cur_p, 16)
  c3 = raw_load_u64(cur_p, 24)
  cl0 = raw_load_u64(cl_p, 0)
  cl1 = raw_load_u64(cl_p, 8)
  cl2 = raw_load_u64(cl_p, 16)
  cl3 = raw_load_u64(cl_p, 24)
  ok = 0
  par_done = 0
  if xlen >= 768
    xn = __bdiv_bz_trim(x, p)
    yn = __bdiv_bz_trim(y, p)
    if xn != 0 && yn != 0 && cl0 >= 16 && cl1 >= 16 && cl2 >= 16 && cl3 >= 16
      __bdiv_toom_no_spin_add(1)
      ccall_nobox("w_rt_bn_toom_product_set_init", toom_set ## i64, 4 ## i64, 4 ## i64)
      __bdiv_toom_no_spin_add(-1)
      if raw_load_i32(toom_set, 0) != 0
        if det > 0
          ccall_nobox("w_rt_bn_toom_product_set_add", toom_set ## i64, prod0 ## i64, c3 ## i64, cl3 ## i64, x ## i64, xn ## i64)
          ccall_nobox("w_rt_bn_toom_product_set_add", toom_set ## i64, prod1 ## i64, c1 ## i64, cl1 ## i64, y ## i64, yn ## i64)
          ccall_nobox("w_rt_bn_toom_product_set_add", toom_set ## i64, prod2 ## i64, c0 ## i64, cl0 ## i64, y ## i64, yn ## i64)
          ccall_nobox("w_rt_bn_toom_product_set_add", toom_set ## i64, prod3 ## i64, c2 ## i64, cl2 ## i64, x ## i64, xn ## i64)
          ccall_nobox("w_rt_bn_toom_point_set_run", toom_set ## i64)
          pn0 = __bdiv_bz_trim(prod0, cl3 + xn)
          pn1 = __bdiv_bz_trim(prod1, cl1 + yn)
          pn2 = __bdiv_bz_trim(prod2, cl0 + yn)
          pn3 = __bdiv_bz_trim(prod3, cl2 + xn)
          ok = (__bgcd_hgcd_finish_row_low(rx, cap, prod0, pn0, prod1, pn1, p, hx, hxl, prod_cap, rxlen_s) != 0 && __bgcd_hgcd_finish_row_low(ry, cap, prod2, pn2, prod3, pn3, p, hy, hyl, prod_cap, rylen_s) != 0) ? 1 : 0
        else
          ccall_nobox("w_rt_bn_toom_product_set_add", toom_set ## i64, prod0 ## i64, c1 ## i64, cl1 ## i64, y ## i64, yn ## i64)
          ccall_nobox("w_rt_bn_toom_product_set_add", toom_set ## i64, prod1 ## i64, c3 ## i64, cl3 ## i64, x ## i64, xn ## i64)
          ccall_nobox("w_rt_bn_toom_product_set_add", toom_set ## i64, prod2 ## i64, c2 ## i64, cl2 ## i64, x ## i64, xn ## i64)
          ccall_nobox("w_rt_bn_toom_product_set_add", toom_set ## i64, prod3 ## i64, c0 ## i64, cl0 ## i64, y ## i64, yn ## i64)
          ccall_nobox("w_rt_bn_toom_point_set_run", toom_set ## i64)
          pn0 = __bdiv_bz_trim(prod0, cl1 + yn)
          pn1 = __bdiv_bz_trim(prod1, cl3 + xn)
          pn2 = __bdiv_bz_trim(prod2, cl2 + xn)
          pn3 = __bdiv_bz_trim(prod3, cl0 + yn)
          ok = (__bgcd_hgcd_finish_row_low(rx, cap, prod0, pn0, prod1, pn1, p, hx, hxl, prod_cap, rxlen_s) != 0 && __bgcd_hgcd_finish_row_low(ry, cap, prod2, pn2, prod3, pn3, p, hy, hyl, prod_cap, rylen_s) != 0) ? 1 : 0
        par_done = 1

  if par_done == 0
    if det > 0
      ok = (__bgcd_hgcd_apply_row_low(rx, cap, c3, cl3, x, c1, cl1, y, p, hx, hxl, prod0, prod1, prod_cap, rxlen_s) != 0 && __bgcd_hgcd_apply_row_low(ry, cap, c0, cl0, y, c2, cl2, x, p, hy, hyl, prod0, prod1, prod_cap, rylen_s) != 0) ? 1 : 0
    else
      ok = (__bgcd_hgcd_apply_row_low(rx, cap, c1, cl1, y, c3, cl3, x, p, hx, hxl, prod0, prod1, prod_cap, rxlen_s) != 0 && __bgcd_hgcd_apply_row_low(ry, cap, c2, cl2, x, c0, cl0, y, p, hy, hyl, prod0, prod1, prod_cap, rylen_s) != 0) ? 1 : 0

  if ok == 0 && used_rec != 0
    return __bgcd_hgcd_block(x, xlen, y, ylen, rx, min_result, ry, cap, mem, rxlen_s, rylen_s, out_mat_p, out_ml_p, out_det_s, 0, work_den)
  if ok == 0
    return 0
  rxl_v = raw_load_u64(rxlen_s, 0)
  ryl_v = raw_load_u64(rylen_s, 0)
  out_max = rxl_v > ryl_v ? rxl_v : ryl_v
  if out_max >= xlen && used_rec != 0
    return __bgcd_hgcd_block(x, xlen, y, ylen, rx, min_result, ry, cap, mem, rxlen_s, rylen_s, out_mat_p, out_ml_p, out_det_s, 0, work_den)
  if out_max >= xlen
    return 0
  if out_mat_p != 0
    i = 0
    while i < 4
      cli = raw_load_u64(cl_p, i * 8)
      if cli != 0
        raw_memcpy(raw_load_u64(out_mat_p, i * 8), raw_load_u64(cur_p, i * 8), cli * 8)
      raw_store_u64(out_ml_p, i * 8, cli)
      i += 1
    raw_store_u64(out_det_s, 0, det)
  1

-> __bgcd_mag_sub_shifted(x, xlen, y, ylen, d) (i64 i64 i64 i64 i64) i64
  s = __rt_lshr64(d, 6)
  r = d & 63
  if r == 0
    room = xlen - s
    cnt = ylen < room ? ylen : room
    bw = (ccall_nobox("w_rt_bn_sub_n", (x + s * 8) ## i64, (x + s * 8) ## i64, y ## i64, cnt ## i64) ## i64) + 0
    i = s + cnt
    while bw != 0 && i < xlen
      xi = raw_load_u64(x, i * 8)
      raw_store_u64(x, i * 8, xi - 1)
      bw = xi == 0 ? 1 : 0
      i += 1
    return 0
  bw = 0
  cbits = 0
  i = 0
  while i <= ylen && s + i < xlen
    yl = i < ylen ? raw_load_u64(y, i * 8) : 0
    sub = (yl << r) | cbits
    cbits = __rt_lshr64(yl, 64 - r)
    xi = raw_load_u64(x, (s + i) * 8)
    d1 = xi - sub
    b1 = __rt_ult64(xi, sub)
    d2 = d1 - bw
    b2 = __rt_ult64(d1, bw)
    raw_store_u64(x, (s + i) * 8, d2)
    bw = b1 | b2
    i += 1
  i = s + ylen + 1
  while bw != 0 && i < xlen
    xi = raw_load_u64(x, i * 8)
    raw_store_u64(x, i * 8, xi - 1)
    bw = xi == 0 ? 1 : 0
    i += 1
  0

-> __bgcd_mag_bitlen(p, n) (i64 i64) i64
  if n == 0
    return 0
  (n - 1) * 64 + (64 - clz(raw_load_u64(p, (n - 1) * 8)))

-> __bgcd_mag_mod_knuth_inplace(x, ulen, y, vlen) (i64 i64 i64 i64) i64
  shift = clz(raw_load_u64(y, (vlen - 1) * 8))
  m = ulen - vlen
  d1 = 0
  d0 = 0
  if shift != 0
    rsh = 64 - shift
    d1 = (raw_load_u64(y, (vlen - 1) * 8) << shift) | __rt_lshr64(raw_load_u64(y, (vlen - 2) * 8), rsh)
    d0 = raw_load_u64(y, (vlen - 2) * 8) << shift
    if vlen > 2
      d0 = d0 | __rt_lshr64(raw_load_u64(y, (vlen - 3) * 8), rsh)
  else
    d1 = raw_load_u64(y, (vlen - 1) * 8)
    d0 = raw_load_u64(y, (vlen - 2) * 8)
  dinv = __bdiv_invert_pi1(d1, d0)
  tls = __bi_tls(0)
  heap_work = (ulen > 128 || vlen > 64) ? 1 : 0
  un = heap_work != 0 ? raw_malloc((ulen + 1) * 8) : (tls + 9216)
  vn = heap_work != 0 ? raw_malloc(vlen * 8) : (tls + 10248)
  if shift > 0
    rsh = 64 - shift
    i = vlen - 1
    while i > 0
      raw_store_u64(vn, i * 8, (raw_load_u64(y, i * 8) << shift) | __rt_lshr64(raw_load_u64(y, (i - 1) * 8), rsh))
      i -= 1
    raw_store_u64(vn, 0, raw_load_u64(y, 0) << shift)
    raw_store_u64(un, ulen * 8, __rt_lshr64(raw_load_u64(x, (ulen - 1) * 8), rsh))
    i = ulen - 1
    while i > 0
      raw_store_u64(un, i * 8, (raw_load_u64(x, i * 8) << shift) | __rt_lshr64(raw_load_u64(x, (i - 1) * 8), rsh))
      i -= 1
    raw_store_u64(un, 0, raw_load_u64(x, 0) << shift)
  else
    raw_memcpy(vn, y, vlen * 8)
    raw_memcpy(un, x, ulen * 8)
    raw_store_u64(un, ulen * 8, 0)

  r1 = raw_load_u64(un, ulen * 8)
  r0 = raw_load_u64(un, (ulen - 1) * 8)
  r1p = tls + 15360
  r0p = tls + 15368
  j = m
  while j >= 0
    if __rt_ult64(r1, d1) == 0 && (r1 != d1 || __rt_ult64(r0, d0) == 0)
      raw_store_u64(un, (j + vlen) * 8, r1)
      raw_store_u64(un, (j + vlen - 1) * 8, r0)
      bw = (ccall_nobox("bn_submul_1", (un + j * 8) ## i64, vn ## i64, vlen ## i64, -1 ## i64) ## i64) + 0
      top = raw_load_u64(un, (j + vlen) * 8)
      raw_store_u64(un, (j + vlen) * 8, top - bw)
      if __rt_ult64(top, bw) != 0
        carry = (ccall_nobox("w_rt_bn_add_n", (un + j * 8) ## i64, (un + j * 8) ## i64, vn ## i64, vlen ## i64) ## i64) + 0
        raw_store_u64(un, (j + vlen) * 8, raw_load_u64(un, (j + vlen) * 8) + carry)
      r1 = raw_load_u64(un, (j + vlen - 1) * 8)
      r0 = raw_load_u64(un, (j + vlen - 2) * 8)
    else
      qhat = __bdiv_udiv_qr_3by2(r1, r0, raw_load_u64(un, (j + vlen - 2) * 8), d1, d0, dinv, r1p, r0p)
      r1 = raw_load_u64(r1p, 0)
      r0 = raw_load_u64(r0p, 0)
      cy = vlen > 2 ? ((ccall_nobox("bn_submul_1", (un + j * 8) ## i64, vn ## i64, (vlen - 2) ## i64, qhat ## i64) ## i64) + 0) : 0
      cy1 = __rt_ult64(r0, cy)
      r0 -= cy
      cy2 = __rt_ult64(r1, cy1)
      r1 -= cy1
      if cy2 != 0
        carry = vlen > 2 ? ((ccall_nobox("w_rt_bn_add_n", (un + j * 8) ## i64, (un + j * 8) ## i64, vn ## i64, (vlen - 2) ## i64) ## i64) + 0) : 0
        s0 = r0 + d0
        c0 = __rt_ult64(s0, r0)
        s1 = s0 + carry
        c1 = c0 + __rt_ult64(s1, s0)
        r0 = s1
        r1 += d1 + c1
    j -= 1
  raw_store_u64(un, (vlen - 1) * 8, r1)
  raw_store_u64(un, (vlen - 2) * 8, r0)
  if shift > 0
    rsh = 64 - shift
    i = 0
    while i < vlen - 1
      raw_store_u64(x, i * 8, __rt_lshr64(raw_load_u64(un, i * 8), shift) | (raw_load_u64(un, (i + 1) * 8) << rsh))
      i += 1
    raw_store_u64(x, (vlen - 1) * 8, __rt_lshr64(raw_load_u64(un, (vlen - 1) * 8), shift))
  else
    raw_memcpy(x, un, vlen * 8)
  if ulen > vlen
    raw_memset(x + vlen * 8, 0, (ulen - vlen) * 8)
  if heap_work != 0
    raw_free(un)
    raw_free(vn)
  __bdiv_bz_trim(x, vlen)

-> __bgcd_mag_mod_binary(x, xlen_in, y, ylen) (i64 i64 i64 i64) i64
  xlen = __bdiv_bz_trim(x, xlen_in)
  if xlen < ylen || (xlen == ylen && __rt_sext32(ccall_nobox("w_rt_mag_cmp", x ## i64, xlen ## i64, y ## i64, ylen ## i64) ## i64) < 0)
    return xlen
  if ylen >= 2 && (xlen > ylen || (__bgcd_mag_bitlen(x, xlen) - __bgcd_mag_bitlen(y, ylen)) >= 4)
    return __bgcd_mag_mod_knuth_inplace(x, xlen, y, ylen)
  while true
    xlen = __bdiv_bz_trim(x, xlen)
    if xlen < ylen || (xlen == ylen && __rt_sext32(ccall_nobox("w_rt_mag_cmp", x ## i64, xlen ## i64, y ## i64, ylen ## i64) ## i64) < 0)
      return xlen
    d = __bgcd_mag_bitlen(x, xlen) - __bgcd_mag_bitlen(y, ylen)
    __bgcd_mag_sub_shifted(x, xlen, y, ylen, d > 0 ? (d - 1) : 0)
  0

-> __bgcd_ws_get(limbs) (i64) i64
  tls = __bi_tls(0)
  cap = raw_load_u64(tls, 360)
  ws = raw_load_u64(tls, 352)
  if __rt_ult64(cap, limbs) != 0
    if ws != 0
      raw_free(ws)
    ncap = limbs + (limbs >> 1) + 64
    ws = raw_malloc(ncap * 8)
    raw_store_u64(tls, 352, ws)
    raw_store_u64(tls, 360, ws != 0 ? ncap : 0)
  ws

-> __bgcd_mag(al, an, bl, bn) (i64 i64 i64 i64) i64
  if an <= 1 && bn <= 1
    av = an != 0 ? raw_load_u64(al, 0) : 0
    bv = bn != 0 ? raw_load_u64(bl, 0) : 0
    g = (av != 0 && bv != 0) ? __bgcd_u64_binary(av, bv) : (av | bv)
    return (ccall_nobox("w_rt_bigint_from_u64", g ## i64) ## i64) + 0
  if an == 2 && bn == 2
    g22 = __bgcd_22(raw_load_u64(al, 8), raw_load_u64(al, 0), raw_load_u64(bl, 8), raw_load_u64(bl, 0)) ## u128
    lo = (g22 ## u64) ## i64
    hi = ((g22 >> 64) ## u64) ## i64
    if hi == 0
      return (ccall_nobox("w_rt_bigint_from_u64", lo ## i64) ## i64) + 0
    r22 = (ccall_nobox("w_rt_bigint_alloc_raw_hot", 2 ## i64) ## i64) + 0
    raw_store_u64(r22 + 16, 0, lo)
    raw_store_u64(r22 + 16, 8, hi)
    raw_store_u32(r22, 4, 2)
    return __bdiv_box_bigint(r22)

  cap = an > bn ? an : bn
  work_den = __bgcd_hgcd_work_den(cap)
  hgcd_need = cap >= 768 ? __bgcd_hgcd_ws_need(cap, work_den) : 0
  buf = __bgcd_ws_get(cap * 4 + hgcd_need + 16)
  if buf == 0
    __alg_die("out of memory in bigint gcd")
  x = buf ## i64
  y = buf + cap * 8 ## i64
  nx = buf + 2 * cap * 8 ## i64
  ny = buf + 3 * cap * 8 ## i64
  sc = buf + (4 * cap + hgcd_need) * 8 # 16 words: m4[4], abcd[4], nxl, nyl
  xlen = 0
  ylen = 0
  if an > bn || (an == bn && __rt_sext32(ccall_nobox("w_rt_mag_cmp", al ## i64, an ## i64, bl ## i64, bn ## i64) ## i64) >= 0)
    raw_memcpy(x, al, an * 8)
    raw_memcpy(y, bl, bn * 8)
    xlen = an
    ylen = bn
  else
    raw_memcpy(x, bl, bn * 8)
    raw_memcpy(y, al, an * 8)
    xlen = bn
    ylen = an
  if ylen < cap
    raw_memset(y + ylen * 8, 0, (cap - ylen) * 8)
  hgcd_retry_at = 2147483647
  while ylen > 1
    if xlen >= 768 && xlen <= hgcd_retry_at
      __bdiv_toom_no_spin_add(1)
      ok = __bgcd_hgcd_block(x, xlen, y, ylen, nx, 0, ny, cap, buf + 4 * cap * 8, sc + 64, sc + 72, 0, 0, 0, 8, work_den)
      __bdiv_toom_no_spin_add(-1)
      if ok != 0
        t = x ## i64
        x = nx
        nx = t
        t = y ## i64
        y = ny
        ny = t
        xlen = raw_load_u64(sc + 64, 0)
        ylen = raw_load_u64(sc + 72, 0)
        if xlen < ylen || (xlen == ylen && __rt_sext32(ccall_nobox("w_rt_mag_cmp", x ## i64, xlen ## i64, y ## i64, ylen ## i64) ## i64) < 0)
          t = x ## i64
          x = y
          y = t
          tl = xlen
          xlen = ylen
          ylen = tl
        hgcd_retry_at = 2147483647
        next
      hgcd_retry_at = xlen - 8

    if xlen >= 3
      h2 = __bgcd_hgcd2_magnitudes(x, xlen, y, ylen, sc)
      if h2 > 0
        m0 = raw_load_u64(sc, 0)
        m1 = raw_load_u64(sc, 8)
        m2 = raw_load_u64(sc, 16)
        m3 = raw_load_u64(sc, 24)
        v2 = (h2 & 1) == 0 ? __bgcd_linear_comb_pair(nx, ny, xlen, x, y, m3, m1, m0, m2, sc + 64, sc + 72) : __bgcd_linear_comb_pair(ny, nx, xlen, x, y, m3, m1, m0, m2, sc + 72, sc + 64)
        if v2 != 0
          t = x ## i64
          x = nx
          nx = t
          t = y ## i64
          y = ny
          ny = t
          xlen = raw_load_u64(sc + 64, 0)
          ylen = raw_load_u64(sc + 72, 0)
          if xlen < ylen || (xlen == ylen && __rt_sext32(ccall_nobox("w_rt_mag_cmp", x ## i64, xlen ## i64, y ## i64, ylen ## i64) ## i64) < 0)
            t = x ## i64
            x = y
            y = t
            tl = xlen
            xlen = ylen
            ylen = tl
          next

    steps = __bgcd_sim_magnitudes(x, xlen, y, ylen, sc + 32)
    if steps > 0
      ca = raw_load_u64(sc + 32, 0)
      cb = raw_load_u64(sc + 32, 8)
      cc = raw_load_u64(sc + 32, 16)
      cd = raw_load_u64(sc + 32, 24)
      vl = (steps & 1) == 0 ? __bgcd_linear_comb_pair(nx, ny, xlen, x, y, ca, 0 - cb, cd, 0 - cc, sc + 64, sc + 72) : __bgcd_linear_comb_pair(nx, ny, xlen, y, x, cb, 0 - ca, cc, 0 - cd, sc + 64, sc + 72)
      if vl != 0
        t = x ## i64
        x = nx
        nx = t
        t = y ## i64
        y = ny
        ny = t
        xlen = raw_load_u64(sc + 64, 0)
        ylen = raw_load_u64(sc + 72, 0)
        if xlen < ylen || (xlen == ylen && __rt_sext32(ccall_nobox("w_rt_mag_cmp", x ## i64, xlen ## i64, y ## i64, ylen ## i64) ## i64) < 0)
          t = x ## i64
          x = y
          y = t
          tl = xlen
          xlen = ylen
          ylen = tl
        next

    xlen = __bgcd_mag_mod_binary(x, xlen, y, ylen)
    t = x ## i64
    x = y
    y = t
    tl = xlen
    xlen = ylen
    ylen = tl

  if ylen == 0
    r = (ccall_nobox("w_rt_bigint_alloc_raw", xlen ## i64) ## i64) + 0
    raw_memcpy(r + 16, x, xlen * 8)
    raw_store_u32(r, 4, xlen)
    return (ccall_nobox("w_rt_bigint_normalize", r ## i64) ## i64) + 0
  y0 = raw_load_u64(y, 0)
  g = __bgcd_u64_binary(__bdiv_mag_mod_single(x, xlen, y0), y0)
  (ccall_nobox("w_rt_bigint_from_u64", g ## i64) ## i64) + 0

-> __bgcd_gcd_any(a, b) (i64 i64) i64
  Tungsten.export!("bigint_gcd_any")
  if __rt_is_bigint?(a) != 0 && __rt_is_bigint?(b) != 0
    if a == b
      return (ccall_nobox("w_rt_bigint_abs_alias", a ## i64) ## i64) + 0
    aa = __bdiv_as_bigint(a)
    bb = __bdiv_as_bigint(b)
    as_sz = __bdiv_view_size(a)
    bs_sz = __bdiv_view_size(b)
    an = as_sz < 0 ? (0 - as_sz) : as_sz
    bn = bs_sz < 0 ? (0 - bs_sz) : bs_sz
    if an <= 1 && bn <= 1
      g = __bgcd_u64_binary(an != 0 ? raw_load_u64(aa, 16) : 0, bn != 0 ? raw_load_u64(bb, 16) : 0)
      if __rt_ule64(g, 140737488355327) != 0
        return __rt_box_int(g)
      r1 = (ccall_nobox("w_rt_bigint_alloc_raw_hot", 1 ## i64) ## i64) + 0
      raw_store_u64(r1 + 16, 0, g)
      raw_store_u32(r1, 4, 1)
      return __bdiv_box_bigint(r1)
    if an == 2 && bn == 2
      g22 = __bgcd_22(raw_load_u64(aa, 24), raw_load_u64(aa, 16), raw_load_u64(bb, 24), raw_load_u64(bb, 16)) ## u128
      lo = (g22 ## u64) ## i64
      hi = ((g22 >> 64) ## u64) ## i64
      if hi == 0
        return (ccall_nobox("w_rt_bigint_from_u64", lo ## i64) ## i64) + 0
      r2 = (ccall_nobox("w_rt_bigint_alloc_raw_hot", 2 ## i64) ## i64) + 0
      raw_store_u64(r2 + 16, 0, lo)
      raw_store_u64(r2 + 16, 8, hi)
      raw_store_u32(r2, 4, 2)
      return __bdiv_box_bigint(r2)
    if an > 1 && bn > 1 && raw_load_u64(aa, 16) != 0 && raw_load_u64(bb, 16) != 0
      return __bgcd_mag(aa + 16, an, bb + 16, bn)
  if b == __rt_box_int(0) && __rt_is_bigint?(a) != 0
    return (ccall_nobox("w_rt_bigint_abs_alias", a ## i64) ## i64) + 0
  if a == __rt_box_int(0) && __rt_is_bigint?(b) != 0
    return (ccall_nobox("w_rt_bigint_abs_alias", b ## i64) ## i64) + 0
  if a == __rt_box_int(1) || a == __rt_box_int(-1) || b == __rt_box_int(1) || b == __rt_box_int(-1)
    return __rt_box_int(1)
  sc = stack_alloc(32)
  al = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  bl = (ccall_nobox("w_rt_integer_limbs", b ## i64, (sc + 8) ## i64, (sc + 20) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  blen = raw_load_i32(sc, 20)
  an = alen < 0 ? (0 - alen) : alen
  bn = blen < 0 ? (0 - blen) : blen
  if an > 1 && bn > 1 && (raw_load_u64(al, 0) == 0 || raw_load_u64(bl, 0) == 0)
    za = 0
    while za < an && raw_load_u64(al, za * 8) == 0
      za += 1
    zb = 0
    while zb < bn && raw_load_u64(bl, zb * 8) == 0
      zb += 1
    m = za < zb ? za : zb
    if m > 0
      gv = __bgcd_mag(al + m * 8, an - m, bl + m * 8, bn - m)
      gl = (ccall_nobox("w_rt_integer_limbs", gv ## i64, (sc + 24) ## i64, (sc + 20) ## i64) ## i64) + 0
      lg = raw_load_i32(sc, 20)
      r = (ccall_nobox("w_rt_bigint_alloc_raw", (lg + m) ## i64) ## i64) + 0
      raw_memset(r + 16, 0, m * 8)
      raw_memcpy(r + 16 + m * 8, gl, lg * 8)
      raw_store_u32(r, 4, lg + m)
      if __rt_is_bigint?(gv) != 0
        ccall_nobox("w_rt_bigint_release_if_live", __bdiv_as_bigint(gv) ## i64)
      return (ccall_nobox("w_rt_bigint_normalize", r ## i64) ## i64) + 0
  __bgcd_mag(al, an, bl, bn)


# ============================================================================
# Source section: bigint_gmp.w
# ============================================================================

# Native Tungsten GMP-Complete BigInt & Integer Operations Runtime
# Replaces runtime/runtime_gmp.c (3,649 lines of C) with zero-overhead native Tungsten.

# ---- Math & IEEE-754 Float Helpers ----

fn __bgmp_f64_cbrt_bits(xb) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @cbrt(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __bgmp_f64_pow_bits(xb, yb) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %x = bitcast i64 %xb to double
      %y = bitcast i64 %yb to double
      %r = call double @pow(double %x, double %y)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __bgmp_f64_log_bits(xb) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @log(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __bgmp_f64_floor_bits(xb) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @llvm.floor.f64(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __bgmp_f64_bits_to_i64(db) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %d = bitcast i64 %db to double
      %r = fptosi double %d to i64
      ret i64 %r
  IR

fn __bgmp_i64_to_f64_s_bits(x) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = sitofp i64 %x to double
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __bgmp_f64_cbrt(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__bgmp_f64_cbrt_bits(raw_f64_to_bits(x) ## i64) ## u64)

fn __bgmp_f64_pow(x, y) (f64 f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__bgmp_f64_pow_bits(raw_f64_to_bits(x) ## i64, raw_f64_to_bits(y) ## i64) ## u64)

fn __bgmp_f64_log(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__bgmp_f64_log_bits(raw_f64_to_bits(x) ## i64) ## u64)

fn __bgmp_f64_floor(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__bgmp_f64_floor_bits(raw_f64_to_bits(x) ## i64) ## u64)

fn __bgmp_f64_to_i64(d) (f64) i64
  Tungsten.alwaysinline!
  __bgmp_f64_bits_to_i64(raw_f64_to_bits(d) ## i64)

fn __bgmp_i64_to_f64_s(x) (i64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__bgmp_i64_to_f64_s_bits(x) ## u64)

# Decompose positive normal IEEE-754 double d = m * 2^fexp with m in [0.5, 1.0)
fn __bgmp_frexp_exp(d) (f64) i64
  Tungsten.alwaysinline!
  bits = raw_f64_to_bits(d) ## i64
  (__rt_lshr64(bits, 52) & 2047) - 1022

fn __bgmp_frexp_frac(d) (f64) f64
  Tungsten.alwaysinline!
  bits = raw_f64_to_bits(d) ## i64
  raw_bits_to_f64(((bits & 4503599627370495) | 4602678819172646912) ## u64)

# Exact (uint64_t)ldexp(frexp(d, &e), 53) for positive normal d
fn __bgmp_mant53(d) (f64) i64
  Tungsten.alwaysinline!
  bits = raw_f64_to_bits(d) ## i64
  4503599627370496 | (bits & 4503599627370495)

# Top 2..3 limbs scaled as ldexp(ap[an-1], 64) + ap[an-2] + (an>=3 ? ldexp(ap[an-3], -64) : 0)
fn __bgmp_top_dval(ap, an) (i64 i64) f64
  two64 = raw_bits_to_f64(4895412794951729152 ## u64)
  dval = __fft_i64_to_f64_u(raw_load_u64(ap, (an - 1) * 8)) * two64 + __fft_i64_to_f64_u(raw_load_u64(ap, (an - 2) * 8))
  if an >= 3
    two_m64 = raw_bits_to_f64(4318952042648305664 ## u64)
    dval = dval + __fft_i64_to_f64_u(raw_load_u64(ap, (an - 3) * 8)) * two_m64
  dval

# ---- Core WValue / WBigint Helpers ----

fn __bgmp_both_ints?(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  (((a ^ -1688849860263936) | (b ^ -1688849860263936)) & -281474976710656) == 0 ? 1 : 0

fn __bgmp_is_pos_bigint?(a) (i64) i64
  Tungsten.alwaysinline!
  ((a ^ -1407374883553280) & -281474976710655) == 0 ? 1 : 0

fn __bgmp_both_pos_bigints?(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  (((a ^ -1407374883553280) | (b ^ -1407374883553280)) & -281474976710655) == 0 ? 1 : 0

fn __bgmp_both_any_bigints?(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  (((a ^ -1407374883553280) | (b ^ -1407374883553280)) & -281474976710656) == 0 ? 1 : 0

fn __bgmp_is_integer_any?(v) (i64) i64
  Tungsten.alwaysinline!
  (__rt_is_int?(v) != 0 || __rt_is_bigint?(v) != 0) ? 1 : 0

fn __bgmp_is_string?(v) (i64) i64
  Tungsten.alwaysinline!
  ((v & -281474976710656) == -1970324836974592 && (v & 1) == 0) ? 1 : 0

fn __bgmp_from_i64(x) (i64) i64
  Tungsten.inline!
  if x >= -140737488355328 && x <= 140737488355327
    return __rt_box_int(x)
  if x >= 0
    return (ccall_nobox("w_u64", x ## i64) ## i64) + 0
  mag = 0 - x
  r = (ccall_nobox("w_rt_bigint_alloc_raw_hot", 1 ## i64) ## i64) + 0
  raw_store_u64(r + 16, 0, mag)
  raw_store_u32(r, 4, -1)
  __bdiv_box_bigint(r)

fn __bgmp_from_u128_lh(lo, hi) (i64 i64) i64
  Tungsten.inline!
  if hi == 0
    return (ccall_nobox("w_u64", lo ## i64) ## i64) + 0
  r = (ccall_nobox("w_rt_bigint_alloc_raw_hot", 2 ## i64) ## i64) + 0
  raw_store_u64(r + 16, 0, lo)
  raw_store_u64(r + 16, 8, hi)
  raw_store_u32(r, 4, 2)
  __bdiv_box_bigint(r)

fn __bgmp_from_i128_lh(lo_in, hi_in) (i64 i64) i64
  Tungsten.inline!
  if hi_in >= 0
    return __bgmp_from_u128_lh(lo_in, hi_in)
  v = (((hi_in ## u64) ## u128) << 64) | ((lo_in ## u64) ## u128) ## u128
  uv = (0 ## u128) - v ## u128
  lo = (uv ## u64) ## i64
  hi = ((uv >> 64) ## u64) ## i64
  if hi == 0
    if __rt_ule64(lo, 140737488355328) != 0
      return __rt_box_int(0 - lo)
    r1 = (ccall_nobox("w_rt_bigint_alloc_raw_hot", 1 ## i64) ## i64) + 0
    raw_store_u64(r1 + 16, 0, lo)
    raw_store_u32(r1, 4, -1)
    return __bdiv_box_bigint(r1)
  r2 = (ccall_nobox("w_rt_bigint_alloc_raw_hot", 2 ## i64) ## i64) + 0
  raw_store_u64(r2 + 16, 0, lo)
  raw_store_u64(r2 + 16, 8, hi)
  raw_store_u32(r2, 4, -2)
  __bdiv_box_bigint(r2)

fn __bgmp_share_val(v) (i64) i64
  Tungsten.alwaysinline!
  if __rt_is_bigint?(v) != 0
    return (ccall_nobox("w_bigint_mark_shared_value", v ## i64) ## i64) + 0
  v

fn __bgmp_pair_array(first, second) (i64 i64) i64
  Tungsten.inline!
  arr = __arr_new_inline(65, 2)
  a = __arr_as_array(arr)
  raw_store_u32(a, 8, 2)
  sl = raw_load_u64(a, 16)
  raw_store_u64(sl, 0, __bgmp_share_val(first))
  raw_store_u64(sl, 8, __bgmp_share_val(second))
  arr

fn __bgmp_triple_array(first, second, third) (i64 i64 i64) i64
  Tungsten.inline!
  arr = __arr_new_inline(65, 3)
  a = __arr_as_array(arr)
  raw_store_u32(a, 8, 3)
  sl = raw_load_u64(a, 16)
  raw_store_u64(sl, 0, __bgmp_share_val(first))
  raw_store_u64(sl, 8, __bgmp_share_val(second))
  raw_store_u64(sl, 16, __bgmp_share_val(third))
  arr

fn __bgmp_arg_i64(v) (i64) i64
  Tungsten.alwaysinline!
  if __rt_is_int?(v) != 0
    return __rt_unbox_int(v)
  if __rt_is_bigint?(v) != 0
    return (ccall_nobox("w_to_i64", v ## i64) ## i64) + 0
  v

fn __bgmp_val_sign(v) (i64) i64
  Tungsten.alwaysinline!
  if __rt_is_int?(v) != 0
    x = __rt_unbox_int(v)
    return x > 0 ? 1 : (x < 0 ? -1 : 0)
  if __rt_is_bigint?(v) != 0
    sz = __bdiv_view_size(v)
    return sz > 0 ? 1 : (sz < 0 ? -1 : 0)
  0

fn __bgmp_integer_low_i64(v) (i64) i64
  Tungsten.alwaysinline!
  if __rt_is_int?(v) != 0
    return __rt_unbox_int(v)
  if __rt_is_bigint?(v) != 0
    sz = __bdiv_view_size(v)
    if sz == 0
      return 0
    w0 = raw_load_u64(__bdiv_as_bigint(v), 16)
    return sz < 0 ? (0 - w0) : w0
  0

fn __bgmp_temp_release(v, keep1, keep2) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  if __rt_is_bigint?(v) == 0
    return 0
  vb = __bdiv_as_bigint(v)
  if __rt_is_bigint?(keep1) != 0 && vb == __bdiv_as_bigint(keep1)
    return 0
  if __rt_is_bigint?(keep2) != 0 && vb == __bdiv_as_bigint(keep2)
    return 0
  ccall_nobox("w_rt_bigint_release_if_live", vb ## i64)
  0

fn __bgmp_compare(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  __rt_sext32(ccall_nobox("w_rt_bigint_compare", a ## i64, b ## i64) ## i64)

fn __bgmp_add_any(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  (ccall_nobox("bigint_add_any", a ## i64, b ## i64) ## i64) + 0

fn __bgmp_sub_any(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  (ccall_nobox("bigint_sub_any", a ## i64, b ## i64) ## i64) + 0

fn __bgmp_mul_any(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  (ccall_nobox("bigint_mul_any", a ## i64, b ## i64) ## i64) + 0

fn __bgmp_neg(a) (i64) i64
  Tungsten.alwaysinline!
  (ccall_nobox("w_neg", a ## i64) ## i64) + 0

fn __bgmp_shl(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  (ccall_nobox("w_bigint_shl", a ## i64, b ## i64) ## i64) + 0

fn __bgmp_shr(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  (ccall_nobox("w_bigint_shr", a ## i64, b ## i64) ## i64) + 0

# ---- Truncating Division Pair ----

-> __bgmp_tdivmod_pair(a, b, q_slot, r_slot) (i64 i64 i64 i64) i64
  if __bgmp_both_ints?(a, b) != 0
    av = __rt_unbox_int(a)
    bv = __rt_unbox_int(b)
    if bv == 0
      __alg_die_as("ZeroDivisionError", "division by zero")
    raw_store_u64(q_slot, 0, __bgmp_from_i64(av / bv))
    raw_store_u64(r_slot, 0, __bgmp_from_i64(av % bv))
    return 0
  sc = raw_malloc(48)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  bp = (ccall_nobox("w_rt_integer_limbs", b ## i64, (sc + 8) ## i64, (sc + 20) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  blen = raw_load_i32(sc, 20)
  an = alen < 0 ? (0 - alen) : alen
  bn = blen < 0 ? (0 - blen) : blen
  if bn == 0
    raw_free(sc)
    __alg_die_as("ZeroDivisionError", "division by zero")
  if an == 0 || __rt_sext32(ccall_nobox("w_rt_mag_cmp", ap ## i64, an ## i64, bp ## i64, bn ## i64) ## i64) < 0
    raw_free(sc)
    raw_store_u64(q_slot, 0, __rt_box_int(0))
    raw_store_u64(r_slot, 0, __bgmp_share_val(a))
    return 0
  q_neg = ((alen < 0) != (blen < 0)) ? 1 : 0
  r_neg = alen < 0 ? 1 : 0
  if bn == 1
    d0 = raw_load_u64(bp, 0)
    q_mag = __bdiv_mag_div_single(ap, an, d0, sc + 24)
    rem = raw_load_u64(sc, 24)
    raw_free(sc)
    qsz = raw_load_i32(q_mag, 4)
    if q_neg != 0 && qsz > 0
      raw_store_u32(q_mag, 4, 0 - qsz)
    raw_store_u64(q_slot, 0, (ccall_nobox("w_rt_bigint_normalize", q_mag ## i64) ## i64) + 0)
    if rem == 0
      raw_store_u64(r_slot, 0, __rt_box_int(0))
    elsif r_neg != 0
      raw_store_u64(r_slot, 0, __rt_ule64(rem, 140737488355327) != 0 ? __rt_box_int(0 - rem) : __bgmp_neg((ccall_nobox("w_u64", rem ## i64) ## i64) + 0))
    else
      raw_store_u64(r_slot, 0, (ccall_nobox("w_u64", rem ## i64) ## i64) + 0)
    return 0
  __bdiv_mag_divmod(ap, an, bp, bn, sc + 24, sc + 32)
  q_mag = raw_load_u64(sc, 24)
  r_mag = raw_load_u64(sc, 32)
  raw_free(sc)
  qsz = raw_load_i32(q_mag, 4)
  rsz = raw_load_i32(r_mag, 4)
  if q_neg != 0 && qsz > 0
    raw_store_u32(q_mag, 4, 0 - qsz)
  if r_neg != 0 && rsz > 0
    raw_store_u32(r_mag, 4, 0 - rsz)
  raw_store_u64(q_slot, 0, (ccall_nobox("w_rt_bigint_normalize", q_mag ## i64) ## i64) + 0)
  raw_store_u64(r_slot, 0, (ccall_nobox("w_rt_bigint_normalize", r_mag ## i64) ## i64) + 0)
  0

# Dividing signed 48-bit immediates only overflows the inline range
# for the minimum value divided by minus one.
fn __bgmp_tdiv_immediate(a, b) (i64 i64) i64
  Tungsten.alwaysinline!
  bv = __rt_unbox_int(b)
  if bv == 0
    return __bgmp_div_by_zero()
  q = __rt_sdiv64(__rt_unbox_int(a), bv)
  if q == 140737488355328
    return (ccall_nobox("w_u64", q ## i64) ## i64) + 0
  __rt_box_int(q)

fn __bgmp_div_by_zero() i64
  Tungsten.noinline!
  __alg_die_as("ZeroDivisionError", "division by zero")
  0

-> __bgmp_tdiv(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_tdiv")
  # Expose the fixed-width quotients to LTO callers. The header
  # checks exclude negative sizes before taking either shortcut.
  if __bgmp_both_pos_bigints?(a, b) != 0
    aa = __bi_ptr(a)
    bb = __bi_ptr(b)
    an = raw_load_i32(aa, 4)
    if an == 8 && raw_load_i32(bb, 4) == 4
      return __bdiv_quotient_84(aa + 16, bb + 16, __bi_tls_slot(0))
    if an == 2 && raw_load_i32(bb, 4) == 1
      d = raw_load_u64(bb, 16)
      if __rt_ult64(raw_load_u64(aa, 24), d) != 0
        return w_rt_bigint_from_u64(__bdiv_small_21(aa + 16, d, 0))
  if __bgmp_both_ints?(a, b) != 0
    return __bgmp_tdiv_immediate(a, b)
  __bdiv_div_any(a, b)

-> __bgmp_tmod(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_tmod")
  if __bgmp_both_ints?(a, b) != 0
    bv = __rt_unbox_int(b)
    if bv == 0
      __alg_die_as("ZeroDivisionError", "division by zero")
    return __bgmp_from_i64(__rt_unbox_int(a) % bv)
  __bdiv_mod_any(a, b)

-> __bgmp_tdivmod(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_tdivmod")
  sc = raw_malloc(16)
  __bgmp_tdivmod_pair(a, b, sc, sc + 8)
  q = raw_load_u64(sc, 0)
  r = raw_load_u64(sc, 8)
  raw_free(sc)
  __bgmp_pair_array(q, r)

# ---- Divisibility & Congruence ----

# For a certified floor quotient q, u mod v is nonzero if its low word
# u[0] - q[0]*v[0] is nonzero modulo 2^64. Equality proves nothing:
# the remainder could be a positive multiple of 2^64. In that case
# discard the tentative output and let the caller compute the remainder.
-> __bdiv_inexact_quotient(u, un, v, vn, slot) (i64 i64 i64 i64 i64) i64
  q = 0 ## i64
  if vn < 16
    q = __bdiv_mag_div_q_tri_cert(u, un, v, vn)
    if q == 0
      return 0
  else
    if __bdiv_mag_divmod_recip_cert(u, un, v, vn, slot, 0) == 0
      return 0
    q = raw_load_u64(slot, 0)
  if raw_load_u64(u, 0) != raw_load_u64(q, 16) * raw_load_u64(v, 0)
    return q
  ccall_nobox("w_rt_bigint_release", q ## i64)
  0

-> __bgmp_divisible_p_c(a, d) (i64 i64) i64
  if __bgmp_both_pos_bigints?(a, d) != 0
    aa = __bdiv_as_bigint(a)
    dd = __bdiv_as_bigint(d)
    an = raw_load_i32(aa, 4)
    dn = raw_load_i32(dd, 4)
    if an > 0 && dn > 0
      if an < dn
        return 0
      ap = aa + 16
      dp = dd + 16
      # For d[0] == 0 the mask covers the whole first word.
      low = raw_load_u64(dp, 0) ## i64
      if (raw_load_u64(ap, 0) & ((low & (0 - low)) - 1)) != 0
        return 0
      if dn == 1
        d0 = low
        tz = ctz(d0)
        d_odd = __rt_lshr64(d0, tz)
        inv = (ccall_nobox("w_rt_bn_modinv_odd", d_odd ## i64) ## i64) + 0
        if an == 2
          a0 = tz == 0 ? raw_load_u64(ap, 0) : (__rt_lshr64(raw_load_u64(ap, 0), tz) | (raw_load_u64(ap, 8) << (64 - tz)))
          a1 = __rt_lshr64(raw_load_u64(ap, 8), tz)
          if __rt_ult64(a1, d_odd) == 0
            if d_odd < 0 || __rt_ult64(a1 - d_odd, d_odd) != 0
              a1 -= d_odd
            else
              a1 = __rt_urem64(a1, d_odd)
          q0 = a0 * inv
          hi = __bdiv_mulhi_u64(q0, d_odd)
          return hi == a1 ? 1 : 0
        if an == 1
          a0 = __rt_lshr64(raw_load_u64(ap, 0), tz)
          q0 = a0 * inv
          return (q0 * d_odd == a0 && __bdiv_mulhi_u64(q0, d_odd) == 0) ? 1 : 0
      elsif an == 8 && dn == 4 && (raw_load_u64(dp, 0) & 1) != 0
        r8 = __bi_tls(0) + 15616
        raw_memcpy(r8, ap, 64)
        inv = (ccall_nobox("w_rt_bn_modinv_odd", raw_load_u64(dp, 0) ## i64) ## i64) + 0
        i = 0
        while i < 4
          qi = raw_load_u64(r8, i * 8) * inv
          bw = (ccall_nobox("bn_submul_1", (r8 + i * 8) ## i64, dp ## i64, 4 ## i64, qi ## i64) ## i64) + 0
          k = i + 4
          while bw != 0 && k < 8
            old = raw_load_u64(r8, k * 8)
            raw_store_u64(r8, k * 8, old - bw)
            bw = __rt_ult64(old, bw)
            k += 1
          if bw != 0
            return 0
          i += 1
        q4 = raw_load_u64(r8, 32) * inv
        d3 = raw_load_u64(dp, 24)
        r7 = raw_load_u64(r8, 56)
        if __bdiv_mulhi_u64(q4, d3) != 0 || __rt_ult64(r7, q4 * d3) != 0
          return 0
        if q4 == 0
          return (raw_load_u64(r8, 32) | raw_load_u64(r8, 40) | raw_load_u64(r8, 48) | r7) == 0 ? 1 : 0
        bw4 = (ccall_nobox("bn_submul_1", (r8 + 32) ## i64, dp ## i64, 4 ## i64, q4 ## i64) ## i64) + 0
        return (bw4 == 0 && (raw_load_u64(r8, 32) | raw_load_u64(r8, 40) | raw_load_u64(r8, 48) | raw_load_u64(r8, 56)) == 0) ? 1 : 0
      elsif dn >= 16 && an == 2 * dn
        qt = __bdiv_inexact_quotient(ap, an, dp, dn, __bi_tls(0) + 15696)
        if qt != 0
          ccall_nobox("w_rt_bigint_release", qt ## i64)
          return 0
  if __bgmp_both_ints?(a, d) != 0
    av = __rt_unbox_int(a)
    dv = __rt_unbox_int(d)
    if dv == 0
      return av == 0 ? 1 : 0
    return (av % dv) == 0 ? 1 : 0
  sc = stack_alloc(48)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  dp = (ccall_nobox("w_rt_integer_limbs", d ## i64, (sc + 8) ## i64, (sc + 20) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  dlen = raw_load_i32(sc, 20)
  an = alen < 0 ? (0 - alen) : alen
  dn = dlen < 0 ? (0 - dlen) : dlen
  if an == 0
    return 1
  if dn == 0 || an < dn
    return 0
  zl = 0
  while zl < dn && raw_load_u64(dp, zl * 8) == 0
    if raw_load_u64(ap, zl * 8) != 0
      return 0
    zl += 1
  ap += zl * 8
  an -= zl
  dp += zl * 8
  dn -= zl
  tz = ctz(raw_load_u64(dp, 0))
  a0_init = raw_load_u64(ap, 0)
  if tz > 0 && a0_init != 0 && ctz(a0_init) < tz
    return 0
  if dn == 1
    rem1 = __bdiv_mag_mod_single(ap, an, raw_load_u64(dp, 0))
    return rem1 == 0 ? 1 : 0
  if an == dn
    cmp = __rt_sext32(ccall_nobox("w_rt_mag_cmp", ap ## i64, an ## i64, dp ## i64, dn ## i64) ## i64)
    if cmp <= 0
      return cmp == 0 ? 1 : 0
  if an <= 64
    ws = stack_alloc(1024)
    rw = ws
    dstack = ws + 512
    dsh = dp
    if tz == 0
      raw_memcpy(rw, ap, an * 8)
    else
      i = 0
      while i < dn
        hi = (i + 1 < dn) ? raw_load_u64(dp, (i + 1) * 8) : 0
        raw_store_u64(dstack, i * 8, __rt_lshr64(raw_load_u64(dp, i * 8), tz) | (hi << (64 - tz)))
        i += 1
      if raw_load_u64(dstack, (dn - 1) * 8) == 0
        dn -= 1
      dsh = dstack
      i = 0
      while i < an
        hi = (i + 1 < an) ? raw_load_u64(ap, (i + 1) * 8) : 0
        raw_store_u64(rw, i * 8, __rt_lshr64(raw_load_u64(ap, i * 8), tz) | (hi << (64 - tz)))
        i += 1
      if raw_load_u64(rw, (an - 1) * 8) == 0 && an > dn
        an -= 1
    if dn == 1
      rem_s = __bdiv_mag_mod_single(rw, an, raw_load_u64(dsh, 0))
      return rem_s == 0 ? 1 : 0
    inv = (ccall_nobox("w_rt_bn_modinv_odd", raw_load_u64(dsh, 0) ## i64) ## i64) + 0
    m = an - dn
    i = 0
    while i < m
      qi = raw_load_u64(rw, i * 8) * inv
      if qi != 0
        bw = (ccall_nobox("bn_submul_1", (rw + i * 8) ## i64, dsh ## i64, dn ## i64, qi ## i64) ## i64) + 0
        k = i + dn
        while bw != 0 && k < an
          old = raw_load_u64(rw, k * 8)
          raw_store_u64(rw, k * 8, old - bw)
          bw = __rt_ult64(old, bw)
          k += 1
        if bw != 0
          return 0
      i += 1
    qm = raw_load_u64(rw, m * 8) * inv
    dtop = raw_load_u64(dsh, (dn - 1) * 8)
    rtop = raw_load_u64(rw, (an - 1) * 8)
    if __bdiv_mulhi_u64(qm, dtop) != 0 || __rt_ult64(rtop, qm * dtop) != 0
      return 0
    if qm != 0
      if (ccall_nobox("bn_submul_1", (rw + m * 8) ## i64, dsh ## i64, dn ## i64, qm ## i64) ## i64) != 0
        return 0
    j = m
    while j < an
      if raw_load_u64(rw, j * 8) != 0
        return 0
      j += 1
    return 1
  __bdiv_mag_divmod(ap, an, dp, dn, 0, sc + 32)
  r_bi = raw_load_u64(sc, 32)
  res = raw_load_i32(r_bi, 4) == 0 ? 1 : 0
  ccall_nobox("w_rt_bigint_release", r_bi ## i64)
  res

-> __bgmp_divisible_p(a, d) (i64 i64) i64
  Tungsten.export!("w_bigint_divisible_p")
  __bgmp_divisible_p_c(a, d) != 0 ? 2 : 1

-> __bgmp_congruent_p(a, c, d) (i64 i64 i64) i64
  Tungsten.export!("w_bigint_congruent_p")
  diff = __bgmp_sub_any(a, c)
  res = __bgmp_divisible_p(diff, d)
  __bgmp_temp_release(diff, a, c)
  res

# ---- Roots, Squares, & Perfect Powers ----

-> __bgmp_isqrt_rem(a) (i64) i64
  Tungsten.export!("w_bigint_isqrt_rem")
  if __rt_is_int?(a) != 0
    n = __rt_unbox_int(a)
    if n < 0
      __alg_die_as("DomainError", "isqrt of negative number")
    r0 = __bgcd_f64_to_u64(__bgcd_f64_sqrt(__fft_i64_to_f64_u(n)))
    while r0 * r0 > n
      r0 -= 1
    while (r0 + 1) * (r0 + 1) <= n
      r0 += 1
    return __bgmp_pair_array(__rt_box_int(r0), __rt_box_int(n - r0 * r0))
  if __bgmp_val_sign(a) < 0
    __alg_die_as("DomainError", "isqrt of negative number")
  if __rt_is_bigint?(a) != 0
    ba = __bdiv_as_bigint(a)
    alen = __bdiv_view_size(a)
    if alen <= 2
      if alen == 0
        return __bgmp_pair_array(__rt_box_int(0), __rt_box_int(0))
      lo = raw_load_u64(ba, 16)
      hi = alen == 2 ? raw_load_u64(ba, 24) : 0
      root = __bgcd_isqrt_u128(lo, hi)
      v128 = (((hi ## u64) ## u128) << 64) | ((lo ## u64) ## u128) ## u128
      r128 = (root ## u64) ## u128
      rem128 = v128 - r128 * r128 ## u128
      return __bgmp_pair_array((ccall_nobox("w_u64", root ## i64) ## i64) + 0, __bgmp_from_u128_lh((rem128 ## u64) ## i64, ((rem128 >> 64) ## u64) ## i64))
  s = __bgcd_isqrt_any(a)
  s2 = __bgmp_mul_any(s, s)
  r = __bgmp_sub_any(a, s2)
  __bgmp_temp_release(s2, a, s)
  __bgmp_pair_array(s, r)

-> __bgmp_u64_pow_le(base, expv, target, pow_slot) (i64 i64 i64 i64) i64
  if __rt_ule64(base, 1) != 0
    raw_store_u64(pow_slot, 0, base)
    return 1
  # A product is representable and at most target exactly when
  # its preceding power is at most floor(target / base).
  limit = __rt_udiv64(target, base)
  acc = 1 ## i64
  i = 0
  while i < expv
    if __rt_ult64(limit, acc) != 0
      raw_store_u64(pow_slot, 0, 0)
      return 0
    acc = acc * base
    i += 1
  raw_store_u64(pow_slot, 0, acc)
  1

-> __bgmp_pow_nm1(x, nm1) (i64 i64) i64
  if nm1 == 1
    return x
  if nm1 == 2
    return __bgmp_mul_any(x, x)
  (ccall_nobox("w_pow", x ## i64, __bgmp_from_i64(nm1) ## i64) ## i64) + 0

# Three- and four-limb inputs need at most 86 root bits. Keep
# the common single-word root entirely in 64-bit multiply pairs.
fn __bgmp_u128_cube_5limbs(lo, hi, out) (i64 i64 i64) i64
  s0 = lo * lo
  hh = __bdiv_mulhi_u64(lo, lo)
  c0 = s0 * lo
  c0h = __bdiv_mulhi_u64(s0, lo)
  raw_store_u64(out, 0, c0)
  if hi == 0
    c1 = hh * lo + c0h
    c2 = __bdiv_mulhi_u64(hh, lo) + __rt_ult64(c1, c0h)
    raw_store_u64(out, 8, c1)
    raw_store_u64(out, 16, c2)
    raw_store_u64(out, 24, 0)
    raw_store_u64(out, 32, 0)
    return 0
  # Square the two words, then accumulate one row per root word.
  twice = hi + hi
  s1 = lo * twice + hh
  s2 = hi * hi + __bdiv_mulhi_u64(lo, twice) + __rt_ult64(s1, hh)
  a1 = s1 * lo + c0h
  carry = __bdiv_mulhi_u64(s1, lo) + __rt_ult64(a1, c0h)
  a2 = s2 * lo + carry
  a3 = __bdiv_mulhi_u64(s2, lo) + __rt_ult64(a2, carry)
  c1 = s0 * hi + a1
  carry = __bdiv_mulhi_u64(s0, hi) + __rt_ult64(c1, a1)
  b2 = s1 * hi + carry
  c2 = b2 + a2
  carry = __bdiv_mulhi_u64(s1, hi) + __rt_ult64(b2, carry) + __rt_ult64(c2, a2)
  b3 = s2 * hi + carry
  c3 = b3 + a3
  c4 = __bdiv_mulhi_u64(s2, hi) + __rt_ult64(b3, carry) + __rt_ult64(c3, a3)
  raw_store_u64(out, 8, c1)
  raw_store_u64(out, 16, c2)
  raw_store_u64(out, 24, c3)
  raw_store_u64(out, 32, c4)
  0

-> __bgmp_cube5_le_mag(cube, ap, an) (i64 i64 i64) i64
  i = 4
  while i >= an
    if raw_load_u64(cube, i * 8) != 0
      return 0
    i -= 1
  i = an - 1
  while i >= 0
    ci = raw_load_u64(cube, i * 8)
    ai = raw_load_u64(ap, i * 8)
    if ci != ai
      return __rt_ult64(ci, ai)
    i -= 1
  1

fn __bgmp_cbrt_short(ap, an, rp, cube) (i64 i64 i64 i64) i64
  # Restore the exponent of the leading words before taking cbrt.
  top = __bgmp_top_dval(ap, an)
  scale = raw_bits_to_f64(((1023 + (an - 2) * 64) << 52) ## u64)
  approx = __bgmp_f64_cbrt(top * scale)
  shift = __bgmp_frexp_exp(approx) - 53
  mant = __bgmp_mant53(approx)
  lo = mant
  hi = 0
  if shift > 0
    lo = mant << shift
    hi = __rt_lshr64(mant, 64 - shift)
  elsif shift < 0
    lo = __rt_lshr64(mant, 0 - shift)
  next_cube = cube + 40
  if shift > 0
    # Approximate the Newton step by (a - x^3) * x / (3a). Subtract in
    # integers before converting the residual to double. Ignoring
    # the low limbs changes the scaled residual by less than one.
    # The two exact cube comparisons below certify the result.
    __bgmp_u128_cube_5limbs(lo, hi, cube)
    off = (an - 2) * 8
    al = raw_load_u64(ap, off)
    cl = raw_load_u64(cube, off)
    dl = al - cl
    dh = raw_load_u64(ap, off + 8) - raw_load_u64(cube, off + 8) - __rt_ult64(al, cl)
    # Center the low limb to preserve small negative differences.
    if dl < 0
      dh += 1
    diff = __bgmp_i64_to_f64_s(dh) * raw_bits_to_f64(4895412794951729152 ## u64) + __bgmp_i64_to_f64_s(dl)
    delta = __bgmp_f64_to_i64(__bgmp_f64_floor((diff * approx) / ((3.0 ## f64) * top)))
    new_lo = lo + delta
    hi = hi + __rt_ult64(new_lo, lo) - (delta < 0 ? 1 : 0)
    lo = new_lo
  __bgmp_u128_cube_5limbs(lo, hi, cube)
  if __bgmp_cube5_le_mag(cube, ap, an) == 0
    while true
      if lo == 0
        hi -= 1
      lo -= 1
      __bgmp_u128_cube_5limbs(lo, hi, cube)
      if __bgmp_cube5_le_mag(cube, ap, an) != 0
        break
  else
    while true
      next_lo = lo + 1
      next_hi = hi + (next_lo == 0 ? 1 : 0)
      __bgmp_u128_cube_5limbs(next_lo, next_hi, next_cube)
      if __bgmp_cube5_le_mag(next_cube, ap, an) == 0
        break
      lo = next_lo
      hi = next_hi
      raw_memcpy(cube, next_cube, 40)
  raw_store_u64(rp, 0, lo)
  raw_store_u64(rp, 8, hi)
  0

fn __bgmp_cube_mag(rp, rn, ws) (i64 i64 i64) i64
  prod = ws + rn * 16
  ccall_nobox("w_rt_bigint_sqr_dispatch", ws ## i64, rp ## i64, rn ## i64)
  ccall_nobox("w_rt_bigint_mul_dispatch", prod ## i64, ws ## i64, (2 * rn) ## i64, rp ## i64, rn ## i64)
  prod

# Divide just the residual at large widths. If D = 3*u^2,
# the correction (a-x^3)/(D*2^(2k)) is less than 2^k+1.
# Keep at least k+64 divisor bits, round its denominator down
# and numerator up. This adds under four units in the guard limb.
fn __bgmp_cbrt_correction(ap, an, rp, rn, un, halves, ws, sn) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  prod = ws + (2 * un + 1) * 8
  # When k is a half-limb, the shifted product can need an
  # additional four zero bytes above the last word of u^3.
  residual = prod + (3 * un + 1) * 8
  raw_store_u64(prod, 3 * un * 8, 0)
  raw_store_u64(prod, (3 * un - 1) * 8, 0)
  if un <= 256
    ccall_nobox("w_rt_bigint_mul_schoolbook_into", prod ## i64, ws ## i64, sn ## i64, rp ## i64, un ## i64)
  else
    ccall_nobox("w_rt_bigint_mul_dispatch", prod ## i64, ws ## i64, sn ## i64, rp ## i64, un ## i64)
  raw_memset(residual, 0, halves * 12)
  raw_memcpy(residual + halves * 12, prod, an * 8 - halves * 12)
  ccall_nobox("w_rt_bn_sub_n", residual ## i64, ap ## i64, residual ## i64, an ## i64)
  cy = (ccall_nobox("w_rt_bn_mul_1", ws ## i64, ws ## i64, sn ## i64, 3 ## i64) ## i64) + 0
  dn = sn
  if cy != 0
    raw_store_u64(ws, dn * 8, cy)
    dn += 1
  keep = ((halves + 1) >> 1) + 2
  cut = dn > keep ? dn - keep : 0
  skip = halves - 1 + cut
  num = residual + skip * 8
  size = an - skip
  raw_store_u64(num, size * 8, 0)
  i = 0
  while true
    v = raw_load_u64(num, i * 8) + 1
    raw_store_u64(num, i * 8, v)
    if v != 0
      break
    i += 1
  q = prod
  nn = __bdiv_bz_trim(num, size + 1)
  if dn - cut > 256 && nn - (dn - cut) >= 24
    slot = stack_alloc(8)
    __bdiv_mag_divmod_bz(num, nn, ws + cut * 8, dn - cut, slot, 0)
    quo = raw_load_u64(slot, 0)
    raw_memset(q, 0, (rn + 1) * 8)
    raw_memcpy(q, quo + 16, raw_load_i32(quo, 4) * 8)
    ccall_nobox("w_rt_bigint_release", quo ## i64)
  else
    __bdiv_bz_base_div_into(num, nn, ws + cut * 8, dn - cut, q, rn + 1, 0, 0, 0)
  raw_memset(ws, 0, rn * 8)
  raw_memcpy(ws + halves * 4, rp, un * 8)
  cy = (ccall_nobox("w_rt_bn_add_n", rp ## i64, ws ## i64, (q + 8) ## i64, rn ## i64) ## i64) + 0
  if cy != 0
    raw_memset(rp, 255, rn * 8)
    return 0
  __rt_ult64(raw_load_u64(q, 0), 1 << 56)

# Let c be the real cube root and x its leading bits, truncated at k.
# The prefix is itself the integer cube root of floor(a / 2^(3k)).
# One Newton step t = (2x + a/x^2) / 3 is an upper bound. Its error
# (c-x)^2 (2x+c) / (3x^2) is below 2^-10 because c-x < 2^k,
# x >= 2^(rb-1), and 2k <= rb-12. Check the full cube only when
# that interval may straddle an integer or the caller wants a remainder.
fn __bgmp_cbrt_prefix(ap, an, bits, rp, ws, want_cube) (i64 i64 i64 i64 i64 i64) i64
  if an <= 4
    __bgmp_cbrt_short(ap, an, rp, ws)
    return ws
  rb = (bits + 2) / 3
  rn = (rb + 63) >> 6
  # A finer split lets short inputs finish in one step. Above
  # twelve result limbs, divide only the residual and align 2k.
  large = rn > 12
  k = large ? ((rb - 12) >> 6) * 32 : ((rb - 12) >> 5) * 16
  hb = bits - 3 * k
  hn = (hb + 63) >> 6
  hp = ap + ((3 * k) >> 3)
  child = ws
  if (k & 63) != 0
    # Align the prefix and clear the high padding in its last limb.
    raw_store_u64(ws, (hn - 1) * 8, 0)
    raw_memcpy(ws, hp, (hb + 7) >> 3)
    hp = ws
    child = ws + hn * 8
  __bgmp_cbrt_prefix(hp, hn, hb, rp, child, 0)
  un = (rb - k + 63) >> 6
  ccall_nobox("w_rt_bigint_sqr_dispatch", ws ## i64, rp ## i64, un ## i64)
  sn = __bdiv_bz_trim(ws, un * 2)
  uncertain = false
  if large
    uncertain = __bgmp_cbrt_correction(ap, an, rp, rn, un, k >> 5, ws, sn) != 0
  else
    # Retain either 32 or 64 guard bits of a/x^2. Align the
    # integer part at q+8 before adding twice the root prefix.
    q = ws + un * 16
    skip = (2 * k - 1) >> 6
    __bdiv_bz_base_div_into(ap + skip * 8, an - skip, ws, sn, q, rn + 2, 0, 0, 0)
    if (k & 31) != 0
      raw_memmove(q + 4, q, (rn + 2) * 8 - 4)
      raw_store_u32(q, 0, 0)
    raw_memset(ws, 0, rn * 8)
    raw_memcpy(ws + (k >> 3), rp, (rb - k + 7) >> 3)
    cy = (ccall_nobox("w_rt_bn_addmul_1", (q + 8) ## i64, ws ## i64, rn ## i64, 2 ## i64) ## i64) + 0
    carry = raw_load_u64(q, (rn + 1) * 8) + cy
    if carry >= 3
      # Rounding to B^rn is possible just below its cube.
      raw_memset(rp, 255, rn * 8)
      return want_cube != 0 ? __bgmp_cube_mag(rp, rn, ws) : 0
    # B = 3 * 0x5555... + 1. Divide each limb with the incoming
    # remainder without invoking a double-width quotient helper.
    i = rn
    while i > 0
      word = raw_load_u64(q, i * 8)
      div3 = __rt_lshr64(__bdiv_mulhi_u64(word, 0xAAAA_AAAA_AAAA_AAAB), 1)
      rem3 = word - 3 * div3 + carry
      inc = rem3 >= 3 ? 1 : 0
      i -= 1
      raw_store_u64(rp, i * 8, div3 + carry * 0x5555_5555_5555_5555 + inc)
      carry = rem3 - inc * 3
    uncertain = carry == 0 && __rt_ult64(raw_load_u64(q, 0), 1 << 56) != 0
  if !uncertain && want_cube == 0
    return 0
  prod = __bgmp_cube_mag(rp, rn, ws)
  if uncertain
    pn = __bdiv_bz_trim(prod, 3 * rn)
    if __rt_sext32(ccall_nobox("w_rt_mag_cmp", prod ## i64, pn ## i64, ap ## i64, an ## i64) ## i64) > 0
      __bdiv_bz_dec1(rp, rn)
      if want_cube != 0
        return __bgmp_cube_mag(rp, rn, ws)
  prod

-> __bgmp_iroot_rem_pair(a, n_val, root_slot, rem_slot) (i64 i64 i64 i64) i64
  n = __bgmp_arg_i64(n_val)
  if n <= 0
    __alg_die_as("DomainError", "iroot degree must be positive")
  sign_a = __bgmp_val_sign(a)
  if sign_a < 0 && (n & 1) == 0
    __alg_die_as("DomainError", "even root of negative number")
  if sign_a == 0
    raw_store_u64(root_slot, 0, __rt_box_int(0))
    if rem_slot != 0
      raw_store_u64(rem_slot, 0, __rt_box_int(0))
    return 0
  if n == 1
    raw_store_u64(root_slot, 0, __bgmp_share_val(a))
    if rem_slot != 0
      raw_store_u64(rem_slot, 0, __rt_box_int(0))
    return 0
  sc = stack_alloc(120)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  an = alen < 0 ? (0 - alen) : alen
  if an == 1 && raw_load_u64(ap, 0) == 1
    raw_store_u64(root_slot, 0, __rt_box_int(sign_a < 0 ? -1 : 1))
    if rem_slot != 0
      raw_store_u64(rem_slot, 0, __rt_box_int(0))
    return 0
  if n == 3 && an <= 2
    lo = raw_load_u64(ap, 0)
    hi = an == 2 ? raw_load_u64(ap, 8) : 0
    mag = (((hi ## u64) ## u128) << 64) | ((lo ## u64) ## u128) ## u128
    dv = an == 2 ? __bgmp_top_dval(ap, an) : __fft_i64_to_f64_u(lo)
    r = __bgcd_f64_to_u64(__bgmp_f64_cbrt(dv))
    # The largest root whose cube fits in 128 bits. The next cube
    # may wrap, even though the remainder always fits in 87 bits.
    max_root = 6_981_463_658_331
    if r > max_root
      r = max_root
    x = (r ## u64) ## u128
    cubed = x * x * x ## u128
    while cubed > mag
      x = x - (1 ## u128)
      cubed = x * x * x
    while x < (max_root ## u128)
      y = x + (1 ## u128) ## u128
      next_cubed = y * y * y ## u128
      if next_cubed > mag
        break
      x = y
      cubed = next_cubed
    r = (x ## u64) ## i64
    raw_store_u64(root_slot, 0, __rt_box_int(sign_a < 0 ? (0 - r) : r))
    if rem_slot != 0
      rem = mag - cubed ## u128
      if sign_a < 0
        rem = (0 ## u128) - rem
      raw_store_u64(rem_slot, 0, __bgmp_from_i128_lh((rem ## u64) ## i64, ((rem >> 64) ## u64) ## i64))
    return 0
  if an == 1 && n >= 4
    v = raw_load_u64(ap, 0)
    r = 1
    p = 1
    if n < 64
      dv = __fft_i64_to_f64_u(v)
      r = __bgcd_f64_to_u64(__bgmp_f64_pow(dv, (1.0 ## f64) / __bgmp_i64_to_f64_s(n)))
      if r == 0
        r = 1
      while __bgmp_u64_pow_le(r, n, v, sc + 24) == 0
        r -= 1
      p = raw_load_u64(sc, 24)
      while __bgmp_u64_pow_le(r + 1, n, v, sc + 32) != 0
        r += 1
        p = raw_load_u64(sc, 32)
    raw_store_u64(root_slot, 0, __bgmp_from_i64(sign_a < 0 ? (0 - r) : r))
    if rem_slot != 0
      rem_u = v - p
      raw_store_u64(rem_slot, 0, (ccall_nobox("w_rt_bigint_finish_one_limb", rem_u ## i64, (sign_a < 0 ? 1 : 0) ## i64) ## i64) + 0)
    return 0
  if n == 3
    cube = 0
    heap = 0
    if an <= 4
      cube = sc + 40
      __bgmp_cbrt_short(ap, an, sc + 24, cube)
      rx = __bgmp_from_u128_lh(raw_load_u64(sc, 24), raw_load_u64(sc, 32))
      raw_store_u64(root_slot, 0, sign_a < 0 ? __bgmp_neg(rx) : rx)
    else
      bits = an * 64 - clz(raw_load_u64(ap, (an - 1) * 8))
      rn = (bits + 191) / 192
      root = (ccall_nobox("w_rt_bigint_alloc_raw_hot", rn ## i64) ## i64) + 0
      # Each level can reuse the prefix buffer once recursion has
      # returned. Leave room for the base case and complete product.
      ws = 0
      if an <= 32
        ws = stack_alloc(1792)
      else
        heap = raw_malloc((6 * an + 32) * 8)
        ws = heap
      cube = __bgmp_cbrt_prefix(ap, an, bits, root + 16, ws, rem_slot != 0 ? 1 : 0)
      raw_store_u32(root, 4, sign_a < 0 ? (0 - rn) : rn)
      raw_store_u64(root_slot, 0, __bdiv_box_bigint(root))
    if rem_slot != 0
      rem_bi = (ccall_nobox("w_rt_bigint_alloc_raw_hot", an ## i64) ## i64) + 0
      ccall_nobox("w_rt_bn_sub_n", (rem_bi + 16) ## i64, ap ## i64, cube ## i64, an ## i64)
      rsz = an
      while rsz > 0 && raw_load_u64(rem_bi + 16, (rsz - 1) * 8) == 0
        rsz -= 1
      raw_store_u32(rem_bi, 4, (sign_a < 0 && rsz > 0) ? (0 - rsz) : rsz)
      raw_store_u64(rem_slot, 0, (ccall_nobox("w_rt_bigint_finish_mag_sub", rem_bi ## i64) ## i64) + 0)
    if heap != 0
      raw_free(heap)
    return 0
  abs_a = sign_a < 0 ? __bgmp_neg(a) : a
  if n == 2
    s = __bgcd_isqrt_any(abs_a)
    if rem_slot != 0
      s2 = __bgmp_mul_any(s, s)
      raw_store_u64(rem_slot, 0, __bgmp_sub_any(abs_a, s2))
      __bgmp_temp_release(s2, a, s)
    __bgmp_temp_release(abs_a, a, s)
    raw_store_u64(root_slot, 0, s)
    return 0
  bits = (an - 1) * 64 + (64 - clz(raw_load_u64(ap, (an - 1) * 8)))
  if n >= bits
    raw_store_u64(root_slot, 0, __rt_box_int(sign_a < 0 ? -1 : 1))
    if rem_slot != 0
      r1 = __bgmp_sub_any(abs_a, __rt_box_int(1))
      raw_store_u64(rem_slot, 0, sign_a < 0 ? __bgmp_neg(r1) : r1)
    __bgmp_temp_release(abs_a, a, 0)
    return 0
  dval = __bgmp_top_dval(ap, an)
  fexp = __bgmp_frexp_exp(dval)
  m = __bgmp_frexp_frac(dval)
  total_exp = (an - 2) * 64 + fexp
  q_exp = total_exp / n
  r_exp = total_exp - q_exp * n
  if r_exp < 0
    r_exp += n
    q_exp -= 1
  dn = __bgmp_i64_to_f64_s(n)
  root_m = __bgmp_f64_pow(m, (1.0 ## f64) / dn) * __bgmp_f64_pow((2.0 ## f64), __bgmp_i64_to_f64_s(r_exp) / dn)
  rm_exp = __bgmp_frexp_exp(root_m)
  mant53 = __bgmp_mant53(root_m) + 2
  shift = q_exp + rm_exp - 53
  x_wv = 0
  if shift >= 0
    x_wv = __bgmp_shl((ccall_nobox("w_u64", mant53 ## i64) ## i64) + 0, __bgmp_from_i64(shift))
  else
    rsh = 0 - shift
    sv = rsh >= 64 ? 0 : __rt_lshr64(mant53, rsh)
    x_wv = (ccall_nobox("w_u64", (sv != 0 ? sv : 1) ## i64) ## i64) + 0
  nm1 = n - 1
  nm1_val = __bgmp_from_i64(nm1)
  n_box = __bgmp_from_i64(n)
  x_nm1 = __bgmp_pow_nm1(x_wv, nm1)
  q = __bgmp_tdiv(abs_a, x_nm1)
  if __bgmp_compare(q, x_wv) > 0
    nm1_x = nm1 == 2 ? __bgmp_shl(x_wv, __rt_box_int(1)) : __bgmp_mul_any(nm1_val, x_wv)
    sum = __bgmp_add_any(nm1_x, q)
    x_next = __bgmp_tdiv(sum, n_box)
    __bgmp_temp_release(nm1_x, a, x_next)
    __bgmp_temp_release(sum, a, x_next)
    __bgmp_temp_release(x_nm1, a, x_next)
    __bgmp_temp_release(q, a, x_next)
    __bgmp_temp_release(x_wv, a, x_next)
    x_wv = x_next
    x_nm1 = __bgmp_pow_nm1(x_wv, nm1)
    q = __bgmp_tdiv(abs_a, x_nm1)
  while __bgmp_compare(q, x_wv) < 0
    nm1_x = nm1 == 2 ? __bgmp_shl(x_wv, __rt_box_int(1)) : __bgmp_mul_any(nm1_val, x_wv)
    sum = __bgmp_add_any(nm1_x, q)
    x_next = __bgmp_tdiv(sum, n_box)
    __bgmp_temp_release(nm1_x, a, x_next)
    __bgmp_temp_release(sum, a, x_next)
    if __bgmp_compare(x_next, x_wv) >= 0
      __bgmp_temp_release(x_next, a, x_wv)
      break
    __bgmp_temp_release(x_nm1, a, x_next)
    __bgmp_temp_release(q, a, x_next)
    __bgmp_temp_release(x_wv, a, x_next)
    x_wv = x_next
    x_nm1 = __bgmp_pow_nm1(x_wv, nm1)
    q = __bgmp_tdiv(abs_a, x_nm1)
  __bgmp_temp_release(q, a, x_wv)
  if rem_slot != 0
    xn = __bgmp_mul_any(x_nm1, x_wv)
    r_wv = __bgmp_sub_any(abs_a, xn)
    __bgmp_temp_release(xn, a, r_wv)
    raw_store_u64(rem_slot, 0, sign_a < 0 ? __bgmp_neg(r_wv) : r_wv)
  __bgmp_temp_release(x_nm1, a, x_wv)
  __bgmp_temp_release(abs_a, a, x_wv)
  raw_store_u64(root_slot, 0, sign_a < 0 ? __bgmp_neg(x_wv) : x_wv)
  0

-> __bgmp_iroot(a, n) (i64 i64) i64
  Tungsten.export!("w_bigint_iroot")
  rslot = stack_alloc(8)
  __bgmp_iroot_rem_pair(a, n, rslot, 0)
  raw_load_u64(rslot, 0)

-> __bgmp_iroot_rem(a, n) (i64 i64) i64
  Tungsten.export!("w_bigint_iroot_rem")
  sc = stack_alloc(16)
  __bgmp_iroot_rem_pair(a, n, sc, sc + 8)
  rt = raw_load_u64(sc, 0)
  rm = raw_load_u64(sc, 8)
  __bgmp_pair_array(rt, rm)

# Bit i is set iff i is a square modulo 64. In particular, squares
# of numbers congruent to 4 modulo 8 have residue 16.
fn __bgmp_square_residue(low) (i64) i64
  Tungsten.alwaysinline!
  __rt_lshr64(0x0202_0212_0203_0213, low & 63) & 1

-> __bgmp_perfect_square_p_slow(a) (i64) i64
  sc = stack_alloc(24)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  if alen < 0
    return 0
  if alen == 0
    return 1
  if __bgmp_square_residue(raw_load_u64(ap, 0)) == 0
    return 0
  if alen == 1
    v = raw_load_u64(ap, 0)
    s = __bgcd_f64_to_u64(__bgcd_f64_sqrt(__fft_i64_to_f64_u(v)))
    if __rt_ult64(s * s, v) != 0 && __rt_ule64((s + 1) * (s + 1), v) != 0
      s += 1
    elsif __rt_ult64(v, s * s) != 0
      s -= 1
    return (s * s == v) ? 1 : 0
  if alen == 2
    lo = raw_load_u64(ap, 0)
    hi = raw_load_u64(ap, 8)
    s = __bgcd_isqrt_u128(lo, hi)
    su = (s ## u64) ## u128
    vu = (((hi ## u64) ## u128) << 64) | ((lo ## u64) ## u128) ## u128
    return (su * su == vu) ? 1 : 0
  zl = 0
  while zl < alen && raw_load_u64(ap, zl * 8) == 0
    zl += 1
  tz = ctz(raw_load_u64(ap, zl * 8))
  if (tz & 1) != 0
    return 0
  odd_low = __rt_lshr64(raw_load_u64(ap, zl * 8), tz) | ((tz != 0 && zl + 1 < alen) ? (raw_load_u64(ap, (zl + 1) * 8) << (64 - tz)) : 0)
  if (odd_low & 7) != 1
    return 0
  rem = 0
  i = alen - 1
  while i >= 0
    rem = __rt_urem64((rem << 4) + __rt_urem64(raw_load_u64(ap, i * 8), 45045), 45045)
    i -= 1
  if (__rt_lshr64(147, rem % 9) & 1) == 0
    return 0
  if (__rt_lshr64(19, rem % 5) & 1) == 0
    return 0
  if (__rt_lshr64(23, rem % 7) & 1) == 0
    return 0
  if (__rt_lshr64(571, rem % 11) & 1) == 0
    return 0
  if (__rt_lshr64(5659, rem % 13) & 1) == 0
    return 0
  s_wv = __bgcd_isqrt_any(a)
  s2_wv = __bgmp_mul_any(s_wv, s_wv)
  eq = __bgmp_compare(s2_wv, a) == 0 ? 1 : 0
  __bgmp_temp_release(s2_wv, a, 0)
  __bgmp_temp_release(s_wv, a, 0)
  eq

-> __bgmp_perfect_square_p_c(a) (i64) i64
  Tungsten.export!("bigint_perfect_square_p_c", "i32(i64)")
  if __bgmp_is_pos_bigint?(a) != 0
    ba = __bdiv_as_bigint(a)
    w0 = raw_load_u64(ba, 16)
    if __bgmp_square_residue(w0) == 0
      return 0
    alen = raw_load_i32(ba, 4)
    if alen == 1
      s = __bgcd_f64_to_u64(__bgcd_f64_sqrt(__fft_i64_to_f64_u(w0)))
      if __rt_ult64(s * s, w0) != 0 && __rt_ule64((s + 1) * (s + 1), w0) != 0
        s += 1
      elsif __rt_ult64(w0, s * s) != 0
        s -= 1
      return (s * s == w0) ? 1 : 0
  elsif __rt_is_int?(a) != 0
    n = __rt_unbox_int(a)
    if n < 0
      return 0
    if __bgmp_square_residue(n) == 0
      return 0
    s = __bgcd_f64_to_u64(__bgcd_f64_sqrt(__fft_i64_to_f64_u(n)))
    return (s * s == n) ? 1 : 0
  __bgmp_perfect_square_p_slow(a)

-> __bgmp_perfect_square_p(a) (i64) i64
  Tungsten.export!("w_bigint_perfect_square_p")
  __bgmp_perfect_square_p_c(a) != 0 ? 2 : 1

-> __bgmp_small_prime_at(idx) (i64) i64
  # Primes 2..53, eight per word, least significant byte first.
  if idx < 8
    return (__rt_lshr64(0x1311_0D0B_0705_0302, idx * 8)) & 255
  if idx < 16
    return (__rt_lshr64(0x352F_2B29_251F_1D17, (idx - 8) * 8)) & 255
  idx == 16 ? 59 : 61

# ---- Bit Inspection & Bit Manipulation ----

-> __bgmp_bit_length_c(a) (i64) i64
  if __rt_is_bigint?(a) != 0
    ba = __bdiv_as_bigint(a)
    sz = __bdiv_view_size(a)
    if sz > 0
      hi = raw_load_u64(ba + 16, (sz - 1) * 8)
      return ((sz - 1) << 6) + (64 - clz(hi))
    if sz == 0
      return 0
    an = 0 - sz
    ap = ba + 16
    hi = raw_load_u64(ap, (an - 1) * 8)
    base_bits = ((an - 1) << 6) + (64 - clz(hi))
    if (hi & (hi - 1)) != 0
      return base_bits
    i = 0
    while i < an - 1
      if raw_load_u64(ap, i * 8) != 0
        return base_bits
      i += 1
    return base_bits - 1
  if __rt_is_int?(a) != 0
    x = __rt_unbox_int(a)
    if x < 0
      x = x ^ -1
    if x == 0
      return 0
    return 64 - clz(x)
  0

-> __bgmp_bit_length(a) (i64) i64
  Tungsten.export!("w_bigint_bit_length")
  __rt_box_int(__bgmp_bit_length_c(a))

-> __bgmp_sizeinbase(a, base_val) (i64 i64) i64
  Tungsten.export!("w_bigint_sizeinbase")
  base = __bgmp_arg_i64(base_val)
  if base < 2 || base > 62
    __alg_die_as("DomainError", "sizeinbase requires base in 2..62")
  # The number of digits of |a|, always exact.
  sc = stack_alloc(24)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  an = alen < 0 ? (0 - alen) : alen
  if an == 0
    return __rt_box_int(1)
  hi = raw_load_u64(ap, (an - 1) * 8)
  bits = (an << 6) - clz(hi)
  if (base & (base - 1)) == 0
    k = ctz(base)
    return __bgmp_from_i64((bits + k - 1) / k)
  if an == 1
    n = 0
    while hi != 0
      hi = __rt_udiv64(hi, base)
      n += 1
    return __rt_box_int(n)
  # The leading 64 bits place log(|a|) well within 1e-6 of a digit. Only a
  # number that close to a power of the base is compared with that power.
  lz = clz(hi)
  if lz != 0
    hi = (hi << lz) | __rt_lshr64(raw_load_u64(ap, (an - 2) * 8), 64 - lz)
  ln_b = __bgmp_f64_log(__bgmp_i64_to_f64_s(base))
  ln_a = __bgmp_f64_log(__fft_i64_to_f64_u(hi)) + __bgmp_i64_to_f64_s(bits - 64) * (0.69314718055994530942 ## f64)
  size = ln_a / ln_b
  low = __bgmp_f64_to_i64(__bgmp_f64_floor(size - (0.000001 ## f64)))
  high = __bgmp_f64_to_i64(__bgmp_f64_floor(size + (0.000001 ## f64)))
  if low != high
    power = (ccall_nobox("w_pow", __rt_box_int(base) ## i64, __rt_box_int(high) ## i64) ## i64) + 0
    if __bgmp_cmpabs_c(a, power) < 0
      high = low
    __bgmp_temp_release(power, a, a)
  __bgmp_from_i64(high + 1)

-> __bgmp_trailing_zeros_c(a) (i64) i64
  if __rt_is_bigint?(a) != 0
    ba = __bdiv_as_bigint(a)
    sz = __bdiv_view_size(a)
    an = sz < 0 ? (0 - sz) : sz
    ap = ba + 16
    i = 0
    while i < an
      wi = raw_load_u64(ap, i * 8)
      if wi != 0
        return (i << 6) + ctz(wi)
      i += 1
    return 0
  if __rt_is_int?(a) != 0
    x = __rt_unbox_int(a)
    if x == 0
      return 0
    return ctz(x < 0 ? (0 - x) : x)
  0

-> __bgmp_trailing_zeros(a) (i64) i64
  Tungsten.export!("w_bigint_trailing_zeros")
  __bgmp_from_i64(__bgmp_trailing_zeros_c(a))

-> __bgmp_perfect_power_p(a) (i64) i64
  Tungsten.export!("w_bigint_perfect_power_p")
  sc = stack_alloc(40)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  alen_signed = raw_load_i32(sc, 16)
  if alen_signed == 0
    return 2
  sign_a = alen_signed < 0 ? -1 : 1
  an = alen_signed < 0 ? (0 - alen_signed) : alen_signed
  if an == 1
    v = raw_load_u64(ap, 0)
    if __rt_ule64(v, 1) != 0
      return 2
    tz = ctz(v)
    if tz == 1
      return 1
    bits = 64 - clz(v)
    i = 0
    while i < 18
      p = __bgmp_small_prime_at(i)
      if p > bits
        return 1
      if !(sign_a < 0 && p == 2) && !(tz > 0 && (tz % p) != 0)
        if p == 2
          if __bgmp_square_residue(v) != 0
            s = __bgcd_f64_to_u64(__bgcd_f64_sqrt(__fft_i64_to_f64_u(v)))
            if __rt_ult64(s * s, v) != 0 && __rt_ule64((s + 1) * (s + 1), v) != 0
              s += 1
            elsif __rt_ult64(v, s * s) != 0
              s -= 1
            if s * s == v
              return 2
        else
          dv = __fft_i64_to_f64_u(v)
          r = __bgcd_f64_to_u64(p == 3 ? __bgmp_f64_cbrt(dv) : __bgmp_f64_pow(dv, (1.0 ## f64) / __bgmp_i64_to_f64_s(p)))
          if r == 0
            r = 1
          while __bgmp_u64_pow_le(r, p, v, sc + 24) == 0
            r -= 1
          pw = raw_load_u64(sc, 24)
          while __bgmp_u64_pow_le(r + 1, p, v, sc + 32) != 0
            r += 1
            pw = raw_load_u64(sc, 32)
          if pw == v
            return 2
      i += 1
    return 1
  abs_a = sign_a < 0 ? __bgmp_neg(a) : a
  bits = __bgmp_bit_length_c(abs_a)
  tz = __bgmp_trailing_zeros_c(abs_a)
  if tz == 1
    __bgmp_temp_release(abs_a, a, 0)
    return 1
  i = 0
  while i < 18
    p = __bgmp_small_prime_at(i)
    if p > bits
      __bgmp_temp_release(abs_a, a, 0)
      return 1
    if !(sign_a < 0 && p == 2) && !(tz > 0 && (tz % p) != 0)
      if p == 2
        if __bgmp_perfect_square_p_c(abs_a) != 0
          __bgmp_temp_release(abs_a, a, 0)
          return 2
      else
        __bgmp_iroot_rem_pair(abs_a, __rt_box_int(p), sc + 24, sc + 32)
        rt = raw_load_u64(sc, 24)
        rm = raw_load_u64(sc, 32)
        is_zero = rm == __rt_box_int(0) ? 1 : 0
        __bgmp_temp_release(rt, a, abs_a)
        __bgmp_temp_release(rm, a, abs_a)
        if is_zero != 0
          __bgmp_temp_release(abs_a, a, 0)
          return 2
    i += 1
  pr = 67
  while pr <= bits
    if __nt_prime_test_u64(pr) != 0 && !(tz > 0 && (tz % pr) != 0)
      __bgmp_iroot_rem_pair(abs_a, __rt_box_int(pr), sc + 24, sc + 32)
      rt = raw_load_u64(sc, 24)
      rm = raw_load_u64(sc, 32)
      is_zero = rm == __rt_box_int(0) ? 1 : 0
      __bgmp_temp_release(rt, a, abs_a)
      __bgmp_temp_release(rm, a, abs_a)
      if is_zero != 0
        __bgmp_temp_release(abs_a, a, 0)
        return 2
    pr += 2
  __bgmp_temp_release(abs_a, a, 0)
  1

# ---- Extended GCD & Certified Lehmer Modular Inverse ----

-> __bgmp_gcdext(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_gcdext")
  sc = raw_malloc(40)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  bp = (ccall_nobox("w_rt_integer_limbs", b ## i64, (sc + 8) ## i64, (sc + 20) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  blen = raw_load_i32(sc, 20)
  an = alen < 0 ? (0 - alen) : alen
  bn = blen < 0 ? (0 - blen) : blen
  if an == 0 && bn == 0
    raw_free(sc)
    return __bgmp_triple_array(__rt_box_int(0), __rt_box_int(0), __rt_box_int(0))
  if bn == 0
    raw_free(sc)
    g = alen < 0 ? __bgmp_neg(a) : a
    return __bgmp_triple_array(g, __rt_box_int(alen < 0 ? -1 : 1), __rt_box_int(0))
  if an == 0
    raw_free(sc)
    g = blen < 0 ? __bgmp_neg(b) : b
    return __bgmp_triple_array(g, __rt_box_int(0), __rt_box_int(blen < 0 ? -1 : 1))
  if an == 1 && bn == 1
    r0 = raw_load_u64(ap, 0)
    r1 = raw_load_u64(bp, 0)
    raw_free(sc)
    s0 = 1 ## i128
    s1 = 0 ## i128
    t0 = 0 ## i128
    t1 = 1 ## i128
    while r1 != 0
      q = __rt_udiv64(r0, r1)
      r2 = r0 - q * r1
      r0 = r1
      r1 = r2
      qi = (q ## u64) ## i128
      s2 = s0 - qi * s1 ## i128
      s0 = s1
      s1 = s2
      t2 = t0 - qi * t1 ## i128
      t0 = t1
      t1 = t2
    if alen < 0
      s0 = (0 ## i128) - s0
    if blen < 0
      t0 = (0 ## i128) - t0
    s0_u = s0 ## u128
    t0_u = t0 ## u128
    return __bgmp_triple_array((ccall_nobox("w_u64", r0 ## i64) ## i64) + 0, __bgmp_from_i128_lh((s0_u ## u64) ## i64, ((s0_u >> 64) ## u64) ## i64), __bgmp_from_i128_lh((t0_u ## u64) ## i64, ((t0_u >> 64) ## u64) ## i64))
  old_r = alen < 0 ? __bgmp_neg(a) : a
  r = blen < 0 ? __bgmp_neg(b) : b
  old_s = __rt_box_int(1)
  s = __rt_box_int(0)
  old_t = __rt_box_int(0)
  t = __rt_box_int(1)
  while __bgmp_val_sign(r) != 0
    __bgmp_tdivmod_pair(old_r, r, sc + 24, sc + 32)
    q_wv = raw_load_u64(sc, 24)
    rem_wv = raw_load_u64(sc, 32)
    qs = __bgmp_mul_any(q_wv, s)
    next_s = __bgmp_sub_any(old_s, qs)
    qt = __bgmp_mul_any(q_wv, t)
    next_t = __bgmp_sub_any(old_t, qt)
    __bgmp_temp_release(qs, a, b)
    __bgmp_temp_release(qt, a, b)
    __bgmp_temp_release(q_wv, a, b)
    __bgmp_temp_release(old_r, a, b)
    __bgmp_temp_release(old_s, a, b)
    __bgmp_temp_release(old_t, a, b)
    old_r = r
    r = rem_wv
    old_s = s
    s = next_s
    old_t = t
    t = next_t
  raw_free(sc)
  __bgmp_temp_release(r, a, b)
  __bgmp_temp_release(s, a, b)
  __bgmp_temp_release(t, a, b)
  if alen < 0
    old_s = __bgmp_neg(old_s)
  if blen < 0
    old_t = __bgmp_neg(old_t)
  __bgmp_triple_array(old_r, old_s, old_t)

-> __bgmp_mag_pos_linear_comb(out, a_in, alen_in, a_mul_in, b_in, blen_in, b_mul_in) (i64 i64 i64 i64 i64 i64 i64) i64
  if a_mul_in == 0 || alen_in == 0
    if b_mul_in == 0 || blen_in == 0
      return 0
    if b_mul_in == 1
      raw_memcpy(out, b_in, blen_in * 8)
      return blen_in
    cy = (ccall_nobox("w_rt_bn_mul_1", out ## i64, b_in ## i64, blen_in ## i64, b_mul_in ## i64) ## i64) + 0
    if cy != 0
      raw_store_u64(out, blen_in * 8, cy)
      return blen_in + 1
    return blen_in
  if b_mul_in == 0 || blen_in == 0
    if a_mul_in == 1
      raw_memcpy(out, a_in, alen_in * 8)
      return alen_in
    cy = (ccall_nobox("w_rt_bn_mul_1", out ## i64, a_in ## i64, alen_in ## i64, a_mul_in ## i64) ## i64) + 0
    if cy != 0
      raw_store_u64(out, alen_in * 8, cy)
      return alen_in + 1
    return alen_in
  a = a_in
  alen = alen_in
  a_mul = a_mul_in
  b = b_in
  blen = blen_in
  b_mul = b_mul_in
  if alen < blen
    a = b_in
    alen = blen_in
    a_mul = b_mul_in
    b = a_in
    blen = alen_in
    b_mul = a_mul_in
  top = 0
  if a_mul == 1
    raw_memcpy(out, a, alen * 8)
  else
    top = (ccall_nobox("w_rt_bn_mul_1", out ## i64, a ## i64, alen ## i64, a_mul ## i64) ## i64) + 0
  raw_store_u64(out, alen * 8, top)
  len = alen + (top != 0 ? 1 : 0)
  cy = b_mul == 1 ? ((ccall_nobox("w_rt_bn_add_n", out ## i64, out ## i64, b ## i64, blen ## i64) ## i64) + 0) : ((ccall_nobox("w_rt_bn_addmul_1", out ## i64, b ## i64, blen ## i64, b_mul ## i64) ## i64) + 0)
  i = blen
  while cy != 0 && i < len
    old = raw_load_u64(out, i * 8)
    s = old + cy
    raw_store_u64(out, i * 8, s)
    cy = __rt_ult64(s, old)
    i += 1
  if cy != 0
    raw_store_u64(out, len * 8, cy)
    len += 1
  while len > 0 && raw_load_u64(out, (len - 1) * 8) == 0
    len -= 1
  len

-> __bgmp_invmod_lehmer_sim(u, ulen, v, vlen, m_out) (i64 i64 i64 i64 i64) i64
  if vlen == 0 || vlen < ulen - 1
    return 0
  shift = clz(raw_load_u64(u, (ulen - 1) * 8))
  uh = shift == 0 ? raw_load_u64(u, (ulen - 1) * 8) : ((raw_load_u64(u, (ulen - 1) * 8) << shift) | __rt_lshr64(raw_load_u64(u, (ulen - 2) * 8), 64 - shift))
  vtop = vlen == ulen ? raw_load_u64(v, (ulen - 1) * 8) : 0
  vnext = vlen >= ulen - 1 ? raw_load_u64(v, (ulen - 2) * 8) : 0
  vh = shift == 0 ? vtop : ((vtop << shift) | __rt_lshr64(vnext, 64 - shift))
  m00 = 1
  m01 = 0
  m10 = 0
  m11 = 1
  steps = 0
  while true
    c0 = (steps & 1) != 0 ? m00 : m01
    c1 = (steps & 1) != 0 ? m11 : m10
    d1 = (steps & 1) != 0 ? m10 : m11
    if __rt_ule64(vh, c1) != 0 || __rt_ult64(uh, vh) != 0 || __rt_ult64(uh - vh, c0 + d1) != 0
      break
    q = __rt_udiv64(uh, vh)
    r = uh - q * vh
    nm10 = m00 + q * m10
    nm11 = m01 + q * m11
    if __rt_lshr64(nm10 | nm11, 62) != 0
      break
    next_c0 = (steps & 1) != 0 ? nm10 : nm11
    next_d0 = (steps & 1) != 0 ? nm11 : nm10
    if __rt_ult64(r, next_c0) != 0 || __rt_ule64(vh - r, c1 + next_d0) != 0
      break
    uh = vh
    vh = r
    m00 = m10
    m01 = m11
    m10 = nm10
    m11 = nm11
    steps += 1
  raw_store_u64(m_out, 0, m00)
  raw_store_u64(m_out, 8, m01)
  raw_store_u64(m_out, 16, m10)
  raw_store_u64(m_out, 24, m11)
  steps

-> __bgmp_invmod_lehmer_u128_step(uu_slot, vv_slot, m_out) (i64 i64 i64) i64
  u0 = raw_load_u64(uu_slot, 0)
  u1 = raw_load_u64(uu_slot, 8)
  v0 = raw_load_u64(vv_slot, 0)
  v1 = raw_load_u64(vv_slot, 8)
  if u1 == 0 || (v0 | v1) == 0
    return 0
  shift = clz(u1)
  uh = shift == 0 ? u1 : ((u1 << shift) | __rt_lshr64(u0, 64 - shift))
  vh = shift == 0 ? v1 : ((v1 << shift) | __rt_lshr64(v0, 64 - shift))
  m00 = 1
  m01 = 0
  m10 = 0
  m11 = 1
  steps = 0
  while true
    c0 = (steps & 1) != 0 ? m00 : m01
    c1 = (steps & 1) != 0 ? m11 : m10
    d1 = (steps & 1) != 0 ? m10 : m11
    if __rt_ule64(vh, c1) != 0 || __rt_ult64(uh, vh) != 0 || __rt_ult64(uh - vh, c0 + d1) != 0
      break
    q = __rt_udiv64(uh, vh)
    r = uh - q * vh
    nm10 = m00 + q * m10
    nm11 = m01 + q * m11
    if __rt_lshr64(nm10 | nm11, 62) != 0
      break
    next_c0 = (steps & 1) != 0 ? nm10 : nm11
    next_d0 = (steps & 1) != 0 ? nm11 : nm10
    if __rt_ult64(r, next_c0) != 0 || __rt_ule64(vh - r, c1 + next_d0) != 0
      break
    uh = vh
    vh = r
    m00 = m10
    m01 = m11
    m10 = nm10
    m11 = nm11
    steps += 1
  if steps > 0
    uu = (((u1 ## u64) ## u128) << 64) | ((u0 ## u64) ## u128) ## u128
    vv = (((v1 ## u64) ## u128) << 64) | ((v0 ## u64) ## u128) ## u128
    nu = 0 ## u128
    nv = 0 ## u128
    if (steps & 1) == 0
      nu = ((m00 ## u64) ## u128) * uu - ((m01 ## u64) ## u128) * vv
      nv = ((m11 ## u64) ## u128) * vv - ((m10 ## u64) ## u128) * uu
    else
      nu = ((m01 ## u64) ## u128) * vv - ((m00 ## u64) ## u128) * uu
      nv = ((m10 ## u64) ## u128) * uu - ((m11 ## u64) ## u128) * vv
    raw_store_u64(uu_slot, 0, (nu ## u64) ## i64)
    raw_store_u64(uu_slot, 8, ((nu >> 64) ## u64) ## i64)
    raw_store_u64(vv_slot, 0, (nv ## u64) ## i64)
    raw_store_u64(vv_slot, 8, ((nv >> 64) ## u64) ## i64)
  raw_store_u64(m_out, 0, m00)
  raw_store_u64(m_out, 8, m01)
  raw_store_u64(m_out, 16, m10)
  raw_store_u64(m_out, 24, m11)
  steps

-> __bgmp_invmod_linear_comb_uv(nu, nv, u, ulen, v, vlen, m00, m01, m10, m11, odd_steps, nul_slot, nvl_slot) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  # A successful simulation spans at most one limb of length difference.
  # v is private workspace, so pad its high word for the GCD pair kernel.
  if vlen < ulen
    raw_store_u64(v, vlen * 8, 0)
  if odd_steps != 0
    return __bgcd_linear_comb_pair(nu, nv, ulen, v, u, m01, m00, m10, m11, nul_slot, nvl_slot)
  __bgcd_linear_comb_pair(nu, nv, ulen, u, v, m00, m01, m11, m10, nul_slot, nvl_slot)

on arm64
  # Return the first carry and store the second just past the common
  # prefix. The caller continues both sums over any remaining limbs.
  fn __bgmp_invmod_add_pair(ns0, ns1, n, s0, s1, coeff) (i64 i64 i64 i64 i64 i64) i64
    asm <<~ASM
      mov x17, x5
      ldp x5, x6, [x17]
      ldp x7, x8, [x17, #16]
      mov x9, xzr
      mov x10, xzr
      cbz x2, 2f
    1:
      ldr x11, [x3], #8
      ldr x12, [x4], #8
      mul x13, x11, x5
      umulh x14, x11, x5
      mul x15, x12, x6
      umulh x16, x12, x6
      adds x13, x13, x15
      adc x14, x14, x16
      adds x13, x13, x9
      adc x9, x14, xzr
      str x13, [x0], #8
      mul x13, x11, x7
      umulh x14, x11, x7
      mul x15, x12, x8
      umulh x16, x12, x8
      adds x13, x13, x15
      adc x14, x14, x16
      adds x13, x13, x10
      adc x10, x14, xzr
      str x13, [x1], #8
      subs x2, x2, #1
      b.ne 1b
    2:
      str x10, [x1]
      mov x0, x9
      ret
    ASM

on !arm64
  fn __bgmp_invmod_add_pair(ns0, ns1, min_len, s0, s1, coeff) (i64 i64 i64 i64 i64 i64) i64
    m00_u = (raw_load_u64(coeff, 0) ## u64) ## u128
    m01_u = (raw_load_u64(coeff, 8) ## u64) ## u128
    m10_u = (raw_load_u64(coeff, 16) ## u64) ## u128
    m11_u = (raw_load_u64(coeff, 24) ## u64) ## u128
    c0 = 0 ## u128
    c1 = 0 ## u128
    i = 0
    while i < min_len
      av = (raw_load_u64(s0, i * 8) ## u64) ## u128
      bv = (raw_load_u64(s1, i * 8) ## u64) ## u128
      p0 = av * m00_u + bv * m01_u + c0
      p1 = av * m10_u + bv * m11_u + c1
      raw_store_u64(ns0, i * 8, (p0 ## u64) ## i64)
      c0 = p0 >> 64
      raw_store_u64(ns1, i * 8, (p1 ## u64) ## i64)
      c1 = p1 >> 64
      i += 1
    raw_store_u64(ns1, min_len * 8, (c1 ## u64) ## i64)
    (c0 ## u64) ## i64

# Each output sums two limb products and an incoming carry in u128.
# Only fuse two Lehmer batches when each combined row sum fits in u64.
-> __bgmp_invmod_pos_comb_pair(ns0, ns1, s0, s0len, s1, s1len, m00, m01, m10, m11, need_s1, ns0_slot, ns1_slot) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  if s0len == 0 && s1len == 1 && raw_load_u64(s1, 0) == 1
    raw_store_u64(ns0, 0, m01)
    raw_store_u64(ns0_slot, 0, m01 != 0 ? 1 : 0)
    if need_s1 != 0
      raw_store_u64(ns1, 0, m11)
      raw_store_u64(ns1_slot, 0, m11 != 0 ? 1 : 0)
    else
      raw_store_u64(ns1_slot, 0, 0)
    return 0
  min_len = s0len < s1len ? s0len : s1len
  m00_u = (m00 ## u64) ## u128
  m01_u = (m01 ## u64) ## u128
  c0 = 0 ## u128
  av = 0 ## u128
  bv = 0 ## u128
  p0 = 0 ## u128
  p1 = 0 ## u128
  if need_s1 != 0
    m10_u = (m10 ## u64) ## u128
    m11_u = (m11 ## u64) ## u128
    c1 = 0 ## u128
    i = min_len
    coeff = stack_alloc(32)
    raw_store_u64(coeff, 0, m00)
    raw_store_u64(coeff, 8, m01)
    raw_store_u64(coeff, 16, m10)
    raw_store_u64(coeff, 24, m11)
    carry = __bgmp_invmod_add_pair(ns0, ns1, min_len, s0, s1, coeff) ## i64
    c0 = (carry ## u64) ## u128
    c1 = (raw_load_u64(ns1, min_len * 8) ## u64) ## u128
    while i < s1len
      bv = (raw_load_u64(s1, i * 8) ## u64) ## u128
      p0 = bv * m01_u + c0
      p1 = bv * m11_u + c1
      raw_store_u64(ns0, i * 8, (p0 ## u64) ## i64)
      c0 = p0 >> 64
      raw_store_u64(ns1, i * 8, (p1 ## u64) ## i64)
      c1 = p1 >> 64
      i += 1
    i = min_len
    while i < s0len
      av = (raw_load_u64(s0, i * 8) ## u64) ## u128
      p0 = av * m00_u + c0
      p1 = av * m10_u + c1
      raw_store_u64(ns0, i * 8, (p0 ## u64) ## i64)
      c0 = p0 >> 64
      raw_store_u64(ns1, i * 8, (p1 ## u64) ## i64)
      c1 = p1 >> 64
      i += 1
    n = s0len > s1len ? s0len : s1len
    l0 = n
    c0_64 = (c0 ## u64) ## i64
    if c0_64 != 0
      raw_store_u64(ns0, l0 * 8, c0_64)
      l0 += 1
    while l0 > 0 && raw_load_u64(ns0, (l0 - 1) * 8) == 0
      l0 -= 1
    l1 = n
    c1_64 = (c1 ## u64) ## i64
    if c1_64 != 0
      raw_store_u64(ns1, l1 * 8, c1_64)
      l1 += 1
    while l1 > 0 && raw_load_u64(ns1, (l1 - 1) * 8) == 0
      l1 -= 1
    raw_store_u64(ns0_slot, 0, l0)
    raw_store_u64(ns1_slot, 0, l1)
    return 0
  i = 0
  while i < min_len
    av = (raw_load_u64(s0, i * 8) ## u64) ## u128
    bv = (raw_load_u64(s1, i * 8) ## u64) ## u128
    p0 = av * m00_u + bv * m01_u + c0
    raw_store_u64(ns0, i * 8, (p0 ## u64) ## i64)
    c0 = p0 >> 64
    i += 1
  while i < s1len
    bv = (raw_load_u64(s1, i * 8) ## u64) ## u128
    p0 = bv * m01_u + c0
    raw_store_u64(ns0, i * 8, (p0 ## u64) ## i64)
    c0 = p0 >> 64
    i += 1
  i = min_len
  while i < s0len
    av = (raw_load_u64(s0, i * 8) ## u64) ## u128
    p0 = av * m00_u + c0
    raw_store_u64(ns0, i * 8, (p0 ## u64) ## i64)
    c0 = p0 >> 64
    i += 1
  l0 = s0len > s1len ? s0len : s1len
  c0_64 = (c0 ## u64) ## i64
  if c0_64 != 0
    raw_store_u64(ns0, l0 * 8, c0_64)
    l0 += 1
  while l0 > 0 && raw_load_u64(ns0, (l0 - 1) * 8) == 0
    l0 -= 1
  raw_store_u64(ns0_slot, 0, l0)
  raw_store_u64(ns1_slot, 0, 0)
  0

-> __bgmp_invmod_lehmer_ws(ap0, alen0, an0, mp0, mn0, u_in, v_in, nu_in, nv_in, s0_in, s1_in, ns0_in, ns1_in, sc) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  u = u_in
  v = v_in
  nu = nu_in
  nv = nv_in
  s0 = s0_in
  s1 = s1_in
  ns0 = ns0_in
  ns1 = ns1_in
  raw_memcpy(u, mp0, mn0 * 8)
  ulen = mn0
  vlen = 0
  if an0 < mn0 || (an0 == mn0 && __rt_sext32(ccall_nobox("w_rt_mag_cmp", ap0 ## i64, an0 ## i64, mp0 ## i64, mn0 ## i64) ## i64) < 0)
    if alen0 > 0
      raw_memcpy(v, ap0, an0 * 8)
      vlen = an0
    else
      bw = (ccall_nobox("w_rt_bn_sub_n", v ## i64, mp0 ## i64, ap0 ## i64, an0 ## i64) ## i64) + 0
      i = an0
      while i < mn0
        mi = raw_load_u64(mp0, i * 8)
        raw_store_u64(v, i * 8, mi - bw)
        bw = __rt_ult64(mi, bw)
        i += 1
      vlen = mn0
      while vlen > 0 && raw_load_u64(v, (vlen - 1) * 8) == 0
        vlen -= 1
  elsif an0 == mn0 && alen0 > 0 && __rt_ult64(__rt_lshr64(raw_load_u64(ap0, (mn0 - 1) * 8), 1), raw_load_u64(mp0, (mn0 - 1) * 8)) != 0
    ccall_nobox("w_rt_bn_sub_n", v ## i64, ap0 ## i64, mp0 ## i64, mn0 ## i64)
    vlen = mn0
    while vlen > 0 && raw_load_u64(v, (vlen - 1) * 8) == 0
      vlen -= 1
  else
    __bdiv_mag_divmod(ap0, an0, mp0, mn0, 0, sc)
    rem_bi = raw_load_u64(sc, 0)
    rn = raw_load_i32(rem_bi, 4)
    if rn > 0
      if alen0 > 0
        vlen = rn
        raw_memcpy(v, rem_bi + 16, vlen * 8)
      else
        bw = (ccall_nobox("w_rt_bn_sub_n", v ## i64, mp0 ## i64, (rem_bi + 16) ## i64, rn ## i64) ## i64) + 0
        i = rn
        while i < mn0
          mi = raw_load_u64(mp0, i * 8)
          raw_store_u64(v, i * 8, mi - bw)
          bw = __rt_ult64(mi, bw)
          i += 1
        vlen = mn0
        while vlen > 0 && raw_load_u64(v, (vlen - 1) * 8) == 0
          vlen -= 1
    ccall_nobox("w_rt_bigint_release", rem_bi ## i64)
  if vlen == 0
    return 0
  s0len = 0
  raw_store_u64(s1, 0, 1)
  s1len = 1
  odd = 0
  c00 = 0 ## u128
  c01 = 0 ## u128
  c10 = 0 ## u128
  c11 = 0 ## u128
  uu = 0 ## u128
  while vlen > 0
    if ulen == 2
      raw_store_u64(sc + 80, 0, raw_load_u64(u, 0))
      raw_store_u64(sc + 80, 8, raw_load_u64(u, 8))
      raw_store_u64(sc + 96, 0, raw_load_u64(v, 0))
      raw_store_u64(sc + 96, 8, vlen == 2 ? raw_load_u64(v, 8) : 0)
      steps1 = __bgmp_invmod_lehmer_u128_step(sc + 80, sc + 96, sc + 16)
      if steps1 > 0
        m00 = raw_load_u64(sc + 16, 0)
        m01 = raw_load_u64(sc + 16, 8)
        m10 = raw_load_u64(sc + 16, 16)
        m11 = raw_load_u64(sc + 16, 24)
        steps2 = 0
        if raw_load_u64(sc + 80, 8) != 0 && (raw_load_u64(sc + 96, 0) | raw_load_u64(sc + 96, 8)) != 0
          steps2 = __bgmp_invmod_lehmer_u128_step(sc + 80, sc + 96, sc + 48)
        if steps2 > 0
          a00 = raw_load_u64(sc + 48, 0)
          a01 = raw_load_u64(sc + 48, 8)
          a10 = raw_load_u64(sc + 48, 16)
          a11 = raw_load_u64(sc + 48, 24)
          c00 = ((a00 ## u64) ## u128) * ((m00 ## u64) ## u128) + ((a01 ## u64) ## u128) * ((m10 ## u64) ## u128)
          c01 = ((a00 ## u64) ## u128) * ((m01 ## u64) ## u128) + ((a01 ## u64) ## u128) * ((m11 ## u64) ## u128)
          c10 = ((a10 ## u64) ## u128) * ((m00 ## u64) ## u128) + ((a11 ## u64) ## u128) * ((m10 ## u64) ## u128)
          c11 = ((a10 ## u64) ## u128) * ((m01 ## u64) ## u128) + ((a11 ## u64) ## u128) * ((m11 ## u64) ## u128)
          if (((c00 + c01) | (c10 + c11)) >> 64) == (0 ## u128)
            m00 = (c00 ## u64) ## i64
            m01 = (c01 ## u64) ## i64
            m10 = (c10 ## u64) ## i64
            m11 = (c11 ## u64) ## i64
            steps1 += steps2
            steps2 = 0
        raw_store_u64(u, 0, raw_load_u64(sc + 80, 0))
        raw_store_u64(u, 8, raw_load_u64(sc + 80, 8))
        ulen = raw_load_u64(u, 8) != 0 ? 2 : (raw_load_u64(u, 0) != 0 ? 1 : 0)
        raw_store_u64(v, 0, raw_load_u64(sc + 96, 0))
        raw_store_u64(v, 8, raw_load_u64(sc + 96, 8))
        vlen = raw_load_u64(v, 8) != 0 ? 2 : (raw_load_u64(v, 0) != 0 ? 1 : 0)
        __bgmp_invmod_pos_comb_pair(ns0, ns1, s0, s0len, s1, s1len, m00, m01, m10, m11, (vlen > 0 || steps2 > 0) ? 1 : 0, sc + 112, sc + 120)
        tp = s0
        s0 = ns0
        ns0 = tp
        s0len = raw_load_u64(sc + 112, 0)
        tp = s1
        s1 = ns1
        ns1 = tp
        s1len = raw_load_u64(sc + 120, 0)
        odd = odd ^ (steps1 & 1)
        if steps2 > 0
          a00 = raw_load_u64(sc + 48, 0)
          a01 = raw_load_u64(sc + 48, 8)
          a10 = raw_load_u64(sc + 48, 16)
          a11 = raw_load_u64(sc + 48, 24)
          __bgmp_invmod_pos_comb_pair(ns0, ns1, s0, s0len, s1, s1len, a00, a01, a10, a11, vlen > 0 ? 1 : 0, sc + 112, sc + 120)
          tp = s0
          s0 = ns0
          ns0 = tp
          s0len = raw_load_u64(sc + 112, 0)
          tp = s1
          s1 = ns1
          ns1 = tp
          s1len = raw_load_u64(sc + 120, 0)
          odd = odd ^ (steps2 & 1)
        if vlen == 0
          break
        if ulen > 1
          next
    if ulen == 1
      uh = raw_load_u64(u, 0)
      vh = raw_load_u64(v, 0)
      m00 = 1
      m01 = 0
      m10 = 0
      m11 = 1
      steps = 0
      while vh != 0
        q = __rt_udiv64(uh, vh)
        r = uh - q * vh
        uh = vh
        vh = r
        nm10 = m00 + q * m10
        nm11 = m01 + q * m11
        m00 = m10
        m01 = m11
        m10 = nm10
        m11 = nm11
        steps += 1
      if uh != 1
        return 0
      __bgmp_invmod_pos_comb_pair(ns0, ns1, s0, s0len, s1, s1len, m00, m01, 0, 0, 0, sc + 112, sc + 120)
      s0 = ns0
      s0len = raw_load_u64(sc + 112, 0)
      odd = odd ^ (steps & 1)
      ulen = 1
      raw_store_u64(u, 0, 1)
      break
    steps = __bgmp_invmod_lehmer_sim(u, ulen, v, vlen, sc + 16)
    if steps > 0
      m00 = raw_load_u64(sc + 16, 0)
      m01 = raw_load_u64(sc + 16, 8)
      m10 = raw_load_u64(sc + 16, 16)
      m11 = raw_load_u64(sc + 16, 24)
      if __bgmp_invmod_linear_comb_uv(nu, nv, u, ulen, v, vlen, m00, m01, m10, m11, steps & 1, sc + 112, sc + 120) != 0
        tp = u
        u = nu
        nu = tp
        ulen = raw_load_u64(sc + 112, 0)
        tp = v
        v = nv
        nv = tp
        vlen = raw_load_u64(sc + 120, 0)
        steps2 = 0
        if ulen >= 2 && vlen > 0
          s2 = __bgmp_invmod_lehmer_sim(u, ulen, v, vlen, sc + 48)
          if s2 > 0
            a00 = raw_load_u64(sc + 48, 0)
            a01 = raw_load_u64(sc + 48, 8)
            a10 = raw_load_u64(sc + 48, 16)
            a11 = raw_load_u64(sc + 48, 24)
            if __bgmp_invmod_linear_comb_uv(nu, nv, u, ulen, v, vlen, a00, a01, a10, a11, s2 & 1, sc + 112, sc + 120) != 0
              tp = u
              u = nu
              nu = tp
              ulen = raw_load_u64(sc + 112, 0)
              tp = v
              v = nv
              nv = tp
              vlen = raw_load_u64(sc + 120, 0)
              steps2 = s2
              c00 = ((a00 ## u64) ## u128) * ((m00 ## u64) ## u128) + ((a01 ## u64) ## u128) * ((m10 ## u64) ## u128)
              c01 = ((a00 ## u64) ## u128) * ((m01 ## u64) ## u128) + ((a01 ## u64) ## u128) * ((m11 ## u64) ## u128)
              c10 = ((a10 ## u64) ## u128) * ((m00 ## u64) ## u128) + ((a11 ## u64) ## u128) * ((m10 ## u64) ## u128)
              c11 = ((a10 ## u64) ## u128) * ((m01 ## u64) ## u128) + ((a11 ## u64) ## u128) * ((m11 ## u64) ## u128)
              if (((c00 + c01) | (c10 + c11)) >> 64) == (0 ## u128)
                m00 = (c00 ## u64) ## i64
                m01 = (c01 ## u64) ## i64
                m10 = (c10 ## u64) ## i64
                m11 = (c11 ## u64) ## i64
                steps += steps2
                steps2 = 0
        __bgmp_invmod_pos_comb_pair(ns0, ns1, s0, s0len, s1, s1len, m00, m01, m10, m11, (vlen > 0 || steps2 > 0) ? 1 : 0, sc + 112, sc + 120)
        tp = s0
        s0 = ns0
        ns0 = tp
        s0len = raw_load_u64(sc + 112, 0)
        tp = s1
        s1 = ns1
        ns1 = tp
        s1len = raw_load_u64(sc + 120, 0)
        odd = odd ^ (steps & 1)
        if steps2 > 0
          a00 = raw_load_u64(sc + 48, 0)
          a01 = raw_load_u64(sc + 48, 8)
          a10 = raw_load_u64(sc + 48, 16)
          a11 = raw_load_u64(sc + 48, 24)
          __bgmp_invmod_pos_comb_pair(ns0, ns1, s0, s0len, s1, s1len, a00, a01, a10, a11, vlen > 0 ? 1 : 0, sc + 112, sc + 120)
          tp = s0
          s0 = ns0
          ns0 = tp
          s0len = raw_load_u64(sc + 112, 0)
          tp = s1
          s1 = ns1
          ns1 = tp
          s1len = raw_load_u64(sc + 120, 0)
          odd = odd ^ (steps2 & 1)
        next
    if ulen == vlen && __rt_ult64(__rt_lshr64(raw_load_u64(u, (ulen - 1) * 8), 1), raw_load_u64(v, (vlen - 1) * 8)) != 0
      ccall_nobox("w_rt_bn_sub_n", u ## i64, u ## i64, v ## i64, vlen ## i64)
      while ulen > 0 && raw_load_u64(u, (ulen - 1) * 8) == 0
        ulen -= 1
      __bgmp_invmod_pos_comb_pair(ns0, ns1, s0, s0len, s1, s1len, 1, 1, 0, 0, 0, sc + 112, sc + 120)
      ns0len = raw_load_u64(sc + 112, 0)
      tp = u
      u = v
      v = tp
      tl = ulen
      ulen = vlen
      vlen = tl
      tp = s0
      s0 = s1
      s1 = ns0
      ns0 = tp
      s0len = s1len
      s1len = ns0len
      odd = odd ^ 1
      next
    if ulen == vlen || (ulen == vlen + 1 && __rt_ult64(raw_load_u64(u, (ulen - 1) * 8), raw_load_u64(v, (vlen - 1) * 8)) != 0)
      q = 0
      if vlen == 1
        uu = (raw_load_u64(u, 0) ## u64) ## u128
        if ulen == 2
          uu = uu | (((raw_load_u64(u, 8) ## u64) ## u128) << 64)
        v0_128 = (raw_load_u64(v, 0) ## u64) ## u128
        q128 = uu / v0_128 ## u128
        q = (q128 ## u64) ## i64
        r0 = ((uu - q128 * v0_128) ## u64) ## i64
        raw_store_u64(u, 0, r0)
        ulen = r0 != 0 ? 1 : 0
      else
        sh = clz(raw_load_u64(v, (vlen - 1) * 8))
        v1_top = sh == 0 ? raw_load_u64(v, (vlen - 1) * 8) : ((raw_load_u64(v, (vlen - 1) * 8) << sh) | __rt_lshr64(raw_load_u64(v, (vlen - 2) * 8), 64 - sh))
        u2_w = ulen > vlen ? raw_load_u64(u, vlen * 8) : 0
        u1_w = raw_load_u64(u, (vlen - 1) * 8)
        u0_w = raw_load_u64(u, (vlen - 2) * 8)
        uu_hi = sh == 0 ? u2_w : ((u2_w << sh) | __rt_lshr64(u1_w, 64 - sh))
        uu_lo = sh == 0 ? u1_w : ((u1_w << sh) | __rt_lshr64(u0_w, 64 - sh))
        uu = (((uu_hi ## u64) ## u128) << 64) | ((uu_lo ## u64) ## u128)
        if v1_top == -1
          q = uu_hi
        else
          vd128 = ((v1_top + 1) ## u64) ## u128
          qd128 = uu / vd128 ## u128
          q = (qd128 ## u64) ## i64
        if q != 0
          cy = (ccall_nobox("bn_submul_1", u ## i64, v ## i64, vlen ## i64, q ## i64) ## i64) + 0
          if ulen > vlen
            raw_store_u64(u, vlen * 8, raw_load_u64(u, vlen * 8) - cy)
          while ulen > 0 && raw_load_u64(u, (ulen - 1) * 8) == 0
            ulen -= 1
        while ulen > vlen || (ulen == vlen && __rt_sext32(ccall_nobox("w_rt_mag_cmp", u ## i64, ulen ## i64, v ## i64, vlen ## i64) ## i64) >= 0)
          bw = (ccall_nobox("w_rt_bn_sub_n", u ## i64, u ## i64, v ## i64, vlen ## i64) ## i64) + 0
          if ulen > vlen
            raw_store_u64(u, vlen * 8, raw_load_u64(u, vlen * 8) - bw)
          while ulen > 0 && raw_load_u64(u, (ulen - 1) * 8) == 0
            ulen -= 1
          q += 1
      ns0len = __bgmp_mag_pos_linear_comb(ns0, s0, s0len, 1, s1, s1len, q)
      tp = u
      u = v
      v = tp
      tl = ulen
      ulen = vlen
      vlen = tl
      tp = s0
      s0 = s1
      s1 = ns0
      ns0 = tp
      s0len = s1len
      s1len = ns0len
      odd = odd ^ 1
      next
    __bdiv_mag_divmod(u, ulen, v, vlen, sc, sc + 8)
    q_bi = raw_load_u64(sc, 0)
    r_bi = raw_load_u64(sc, 8)
    qn = raw_load_i32(q_bi, 4)
    ns0len = 0
    if s1len == 0 || qn == 0
      if s0len > 0
        raw_memcpy(ns0, s0, s0len * 8)
      ns0len = s0len
    elsif qn == 1
      ns0len = __bgmp_mag_pos_linear_comb(ns0, s0, s0len, 1, s1, s1len, raw_load_u64(q_bi, 16))
    else
      plen = qn + s1len
      raw_memset(ns0, 0, (plen + 1) * 8)
      ccall_nobox("w_rt_bigint_mul_schoolbook_into", ns0 ## i64, (q_bi + 16) ## i64, qn ## i64, s1 ## i64, s1len ## i64)
      while plen > 0 && raw_load_u64(ns0, (plen - 1) * 8) == 0
        plen -= 1
      if s0len > 0
        add_n = s0len < plen ? s0len : plen
        cy = (ccall_nobox("w_rt_bn_add_n", ns0 ## i64, ns0 ## i64, s0 ## i64, add_n ## i64) ## i64) + 0
        i = add_n
        while i < s0len
          v_i = raw_load_u64(s0, i * 8) + cy
          cy = __rt_ult64(v_i, cy)
          raw_store_u64(ns0, i * 8, v_i)
          i += 1
        top_len = plen > s0len ? plen : s0len
        i = s0len
        while cy != 0 && i < top_len
          old = raw_load_u64(ns0, i * 8)
          ns_i = old + cy
          raw_store_u64(ns0, i * 8, ns_i)
          cy = __rt_ult64(ns_i, old)
          i += 1
        if cy != 0
          raw_store_u64(ns0, top_len * 8, cy)
          top_len += 1
        plen = top_len
      ns0len = plen
    raw_memcpy(u, v, vlen * 8)
    ulen = vlen
    vlen = raw_load_i32(r_bi, 4)
    if vlen > 0
      raw_memcpy(v, r_bi + 16, vlen * 8)
    ccall_nobox("w_rt_bigint_release", q_bi ## i64)
    ccall_nobox("w_rt_bigint_release", r_bi ## i64)
    tp = s0
    s0 = s1
    s1 = ns0
    ns0 = tp
    s0len = s1len
    s1len = ns0len
    odd = odd ^ 1
  if ulen != 1 || raw_load_u64(u, 0) != 1
    return 0
  if s0len == 0
    return __rt_box_int(0)
  res = (ccall_nobox("w_rt_bigint_alloc_raw_hot", mn0 ## i64) ## i64) + 0
  if odd != 0
    raw_memcpy(res + 16, s0, s0len * 8)
    raw_store_u32(res, 4, s0len)
  else
    bw = (ccall_nobox("w_rt_bn_sub_n", (res + 16) ## i64, mp0 ## i64, s0 ## i64, s0len ## i64) ## i64) + 0
    i = s0len
    while i < mn0
      mi = raw_load_u64(mp0, i * 8)
      raw_store_u64(res + 16, i * 8, mi - bw)
      bw = __rt_ult64(mi, bw)
      i += 1
    rsz = mn0
    while rsz > 0 && raw_load_u64(res + 16, (rsz - 1) * 8) == 0
      rsz -= 1
    raw_store_u32(res, 4, rsz)
  (ccall_nobox("w_rt_bigint_finish_mag_sub", res ## i64) ## i64) + 0

# ---- Flooring, Ceiling, & Exact Division ----

-> __bgmp_mag_inc_inplace(qp_slot) (i64) i64
  q = raw_load_u64(qp_slot, 0)
  qsz_s = raw_load_i32(q, 4)
  qs = qsz_s < 0 ? (0 - qsz_s) : qsz_s
  neg = qsz_s < 0 ? 1 : 0
  i = 0
  while i < qs
    nw = raw_load_u64(q + 16, i * 8) + 1
    raw_store_u64(q + 16, i * 8, nw)
    if nw != 0
      break
    i += 1
  if i == qs
    cap = __rt_zext32(raw_load_u32(q, 8))
    if qs >= cap
      q2 = (ccall_nobox("w_rt_bigint_alloc_raw_hot", (qs + 1) ## i64) ## i64) + 0
      raw_memset(q2 + 16, 0, qs * 8)
      raw_store_u64(q2 + 16, qs * 8, 1)
      raw_store_u32(q2, 4, neg != 0 ? (0 - (qs + 1)) : (qs + 1))
      ccall_nobox("w_rt_bigint_release", q ## i64)
      raw_store_u64(qp_slot, 0, q2)
      return 0
    raw_store_u64(q + 16, qs * 8, 1)
    qs += 1
  raw_store_u32(q, 4, neg != 0 ? (0 - qs) : qs)
  0

# |b| - r in the buffer of r, or in a larger one when r has no room for the
# words of b: a remainder is only as wide as the dividend or its own value.
-> __bgmp_mag_complement(r_in, bp, bn, neg) (i64 i64 i64 i64) i64
  r = r_in
  rsz_s = raw_load_i32(r, 4)
  rn = rsz_s < 0 ? (0 - rsz_s) : rsz_s
  if __rt_zext32(raw_load_u32(r, 8)) < bn
    r = (ccall_nobox("w_rt_bigint_alloc_raw_hot", bn ## i64) ## i64) + 0
    raw_memcpy(r + 16, r_in + 16, rn * 8)
    ccall_nobox("w_rt_bigint_release", r_in ## i64)
  bw = (ccall_nobox("w_rt_bn_sub_n", (r + 16) ## i64, bp ## i64, (r + 16) ## i64, rn ## i64) ## i64) + 0
  i = rn
  while i < bn
    bi = raw_load_u64(bp, i * 8)
    raw_store_u64(r + 16, i * 8, bi - bw)
    bw = __rt_ult64(bi, bw)
    i += 1
  nsz = bn
  while nsz > 0 && raw_load_u64(r + 16, (nsz - 1) * 8) == 0
    nsz -= 1
  raw_store_u32(r, 4, (neg != 0 && nsz > 0) ? (0 - nsz) : nsz)
  r

-> __bgmp_fdiv(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_fdiv")
  if __bgmp_both_ints?(a, b) != 0
    av = __rt_unbox_int(a)
    bv = __rt_unbox_int(b)
    if bv == 0
      __alg_die_as("ZeroDivisionError", "division by zero")
    q = av / bv
    r = av % bv
    if r != 0 && ((r < 0) != (bv < 0))
      q -= 1
    return __bgmp_from_i64(q)
  as_s = __bgmp_val_sign(a)
  bs_s = __bgmp_val_sign(b)
  if as_s == 0 || ((as_s < 0) == (bs_s < 0))
    return __bdiv_div_any(a, b)
  if __rt_is_bigint?(a) != 0 && __rt_is_bigint?(b) != 0
    aa = __bdiv_as_bigint(a)
    bb = __bdiv_as_bigint(b)
    alen = __bdiv_view_size(a)
    blen = __bdiv_view_size(b)
    an = alen < 0 ? (0 - alen) : alen
    bn = blen < 0 ? (0 - blen) : blen
    tls = __bi_tls(0)
    if bn == 1
      d = raw_load_u64(bb, 16)
      q = __bdiv_mag_div_single(aa + 16, an, d, tls + 15688)
      rem = raw_load_u64(tls, 15688)
      raw_store_u64(tls, 15696, q)
      # The magnitude grows before it gets its sign: a quotient of 0 has none.
      if rem != 0
        __bgmp_mag_inc_inplace(tls + 15696)
      q = raw_load_u64(tls, 15696)
      raw_store_u32(q, 4, 0 - raw_load_i32(q, 4))
      return (ccall_nobox("w_rt_bigint_finish_div1", q ## i64) ## i64) + 0
    __bdiv_mag_divmod(aa + 16, an, bb + 16, bn, tls + 15696, tls + 15704)
    q = raw_load_u64(tls, 15696)
    r = raw_load_u64(tls, 15704)
    has_rem = raw_load_i32(r, 4) != 0 ? 1 : 0
    ccall_nobox("w_rt_bigint_release", r ## i64)
    if has_rem != 0
      __bgmp_mag_inc_inplace(tls + 15696)
      q = raw_load_u64(tls, 15696)
    raw_store_u32(q, 4, 0 - raw_load_i32(q, 4))
    return (ccall_nobox("w_rt_bigint_finish_mag_sub", q ## i64) ## i64) + 0
  sc = raw_malloc(16)
  __bgmp_tdivmod_pair(a, b, sc, sc + 8)
  q_wv = raw_load_u64(sc, 0)
  r_wv = raw_load_u64(sc, 8)
  raw_free(sc)
  rs = __bgmp_val_sign(r_wv)
  __bgmp_temp_release(r_wv, a, b)
  if rs != 0
    q2 = __bgmp_sub_any(q_wv, __rt_box_int(1))
    __bgmp_temp_release(q_wv, a, b)
    q_wv = q2
  q_wv

-> __bgmp_fmod(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_fmod")
  if __bgmp_both_ints?(a, b) != 0
    av = __rt_unbox_int(a)
    bv = __rt_unbox_int(b)
    if bv == 0
      __alg_die_as("ZeroDivisionError", "division by zero")
    r = av % bv
    if r != 0 && ((r < 0) != (bv < 0))
      r += bv
    return __bgmp_from_i64(r)
  as_s = __bgmp_val_sign(a)
  bs_s = __bgmp_val_sign(b)
  if as_s == 0 || ((as_s < 0) == (bs_s < 0))
    return __bdiv_mod_any(a, b)
  if __rt_is_bigint?(a) != 0 && __rt_is_bigint?(b) != 0
    aa = __bdiv_as_bigint(a)
    bb = __bdiv_as_bigint(b)
    alen = __bdiv_view_size(a)
    blen = __bdiv_view_size(b)
    an = alen < 0 ? (0 - alen) : alen
    bn = blen < 0 ? (0 - blen) : blen
    if bn == 1
      d = raw_load_u64(bb, 16)
      rem = an == 1 ? __rt_urem64(raw_load_u64(aa, 16), d) : __bdiv_mag_mod_single(aa + 16, an, d)
      if rem == 0
        return __rt_box_int(0)
      return (ccall_nobox("w_rt_bigint_finish_one_limb", (d - rem) ## i64, (blen < 0 ? 1 : 0) ## i64) ## i64) + 0
    tls = __bi_tls(0)
    __bdiv_mag_divmod(aa + 16, an, bb + 16, bn, 0, tls + 15704)
    r = raw_load_u64(tls, 15704)
    if raw_load_i32(r, 4) != 0
      r = __bgmp_mag_complement(r, bb + 16, bn, blen < 0 ? 1 : 0)
    return (ccall_nobox("w_rt_bigint_finish_mag_sub", r ## i64) ## i64) + 0
  r_wv = __bdiv_mod_any(a, b)
  if __bgmp_val_sign(r_wv) != 0
    r2 = __bgmp_add_any(r_wv, b)
    __bgmp_temp_release(r_wv, a, b)
    r_wv = r2
  r_wv

-> __bgmp_fdivmod(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_fdivmod")
  sc = raw_malloc(16)
  __bgmp_tdivmod_pair(a, b, sc, sc + 8)
  q = raw_load_u64(sc, 0)
  r = raw_load_u64(sc, 8)
  raw_free(sc)
  rs = __bgmp_val_sign(r)
  if rs != 0
    bs = __bgmp_val_sign(b)
    if (rs < 0) != (bs < 0)
      q2 = __bgmp_sub_any(q, __rt_box_int(1))
      r2 = __bgmp_add_any(r, b)
      __bgmp_temp_release(q, a, b)
      __bgmp_temp_release(r, a, b)
      q = q2
      r = r2
  __bgmp_pair_array(q, r)

-> __bgmp_divmod(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_divmod")
  __bgmp_fdivmod(a, b)

-> __bgmp_cdiv(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_cdiv")
  if __bgmp_both_pos_bigints?(a, b) != 0
    aa = __bdiv_as_bigint(a)
    bb = __bdiv_as_bigint(b)
    as_n = raw_load_i32(aa, 4)
    bs_n = raw_load_i32(bb, 4)
    if as_n > 0 && bs_n > 0
      tls = __bi_tls(0)
      if bs_n == 1
        d = raw_load_u64(bb, 16)
        if as_n == 1
          av = raw_load_u64(aa, 16)
          q0 = d < 0 ? (__rt_ult64(av, d) == 0 ? 1 : 0) : __rt_udiv64(av, d)
          r0 = d < 0 ? (av - (q0 != 0 ? d : 0)) : (av - q0 * d)
          if r0 != 0
            q0 += 1
          return (ccall_nobox("w_rt_bigint_finish_one_limb", q0 ## i64, 0 ## i64) ## i64) + 0
        q = 0
        rem = 0
        if as_n <= 4 && d < 0
          cache = (ccall_nobox("w_rt_bn_div_preinv_thread_cache") ## i64) + 0
          cap = as_n <= 2 ? 2 : 4
          q = (ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", cap ## i64) ## i64) + 0
          dinv = __bdiv_preinv_cached(d, cache)
          top = as_n - 1
          high = raw_load_u64(aa + 16, top * 8)
          hq = 1 - __rt_ult64(high, d)
          rslot = tls + 15688
          raw_store_u64(rslot, 0, high - (d & (0 - hq)))
          raw_store_u64(q + 16, top * 8, hq)
          if as_n == 4
            raw_store_u64(q + 16, 16, __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(aa + 16, 16), d, dinv, rslot))
          if as_n >= 3
            raw_store_u64(q + 16, 8, __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(aa + 16, 8), d, dinv, rslot))
          raw_store_u64(q + 16, 0, __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(aa + 16, 0), d, dinv, rslot))
          raw_store_u32(q, 4, as_n - (hq == 0 ? 1 : 0))
          rem = raw_load_u64(rslot, 0)
        else
          q = __bdiv_mag_div_single(aa + 16, as_n, d, tls + 15688)
          rem = raw_load_u64(tls, 15688)
        raw_store_u64(tls, 15696, q)
        if rem != 0
          __bgmp_mag_inc_inplace(tls + 15696)
        return (ccall_nobox("w_rt_bigint_finish_div1", raw_load_u64(tls, 15696) ## i64) ## i64) + 0
      if as_n < bs_n
        return __rt_box_int(1)
      if as_n == 2 * bs_n && (bs_n == 3 || bs_n >= 5)
        qt = __bdiv_inexact_quotient(aa + 16, as_n, bb + 16, bs_n, tls + 15696)
        if qt != 0
          raw_store_u64(tls, 15696, qt)
          __bgmp_mag_inc_inplace(tls + 15696)
          return (ccall_nobox("w_rt_bigint_finish_mag_sub", raw_load_u64(tls, 15696) ## i64) ## i64) + 0
      q = 0
      r = 0
      if as_n == 8 && bs_n == 4
        q = __bdiv_mag_div_84(aa + 16, bb + 16, tls + 15704)
        r = raw_load_u64(tls, 15704)
      else
        __bdiv_mag_divmod(aa + 16, as_n, bb + 16, bs_n, tls + 15696, tls + 15704)
        q = raw_load_u64(tls, 15696)
        r = raw_load_u64(tls, 15704)
      has_rem = raw_load_i32(r, 4) != 0 ? 1 : 0
      ccall_nobox("w_rt_bigint_release", r ## i64)
      raw_store_u64(tls, 15696, q)
      if has_rem != 0
        __bgmp_mag_inc_inplace(tls + 15696)
      return (ccall_nobox("w_rt_bigint_finish_mag_sub", raw_load_u64(tls, 15696) ## i64) ## i64) + 0
  if __bgmp_both_ints?(a, b) != 0
    av = __rt_unbox_int(a)
    bv = __rt_unbox_int(b)
    if bv == 0
      __alg_die_as("ZeroDivisionError", "division by zero")
    q = av / bv
    r = av % bv
    if r != 0 && ((r < 0) == (bv < 0))
      q += 1
    return __bgmp_from_i64(q)
  as_s = __bgmp_val_sign(a)
  bs_s = __bgmp_val_sign(b)
  if as_s == 0 || ((as_s < 0) != (bs_s < 0))
    return __bdiv_div_any(a, b)
  sc = raw_malloc(16)
  __bgmp_tdivmod_pair(a, b, sc, sc + 8)
  q_wv = raw_load_u64(sc, 0)
  r_wv = raw_load_u64(sc, 8)
  raw_free(sc)
  rs = __bgmp_val_sign(r_wv)
  __bgmp_temp_release(r_wv, a, b)
  if rs != 0
    q2 = __bgmp_add_any(q_wv, __rt_box_int(1))
    __bgmp_temp_release(q_wv, a, b)
    q_wv = q2
  q_wv

-> __bgmp_cmod(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_cmod")
  if __bgmp_both_pos_bigints?(a, b) != 0
    aa = __bdiv_as_bigint(a)
    bb = __bdiv_as_bigint(b)
    as_n = raw_load_i32(aa, 4)
    bs_n = raw_load_i32(bb, 4)
    if as_n > 0 && bs_n > 0
      tls = __bi_tls(0)
      if bs_n == 1
        d = raw_load_u64(bb, 16)
        rem = 0
        if as_n == 1
          av = raw_load_u64(aa, 16)
          rem = d < 0 ? (__rt_ult64(av, d) == 0 ? (av - d) : av) : __rt_urem64(av, d)
        elsif as_n <= 4 && d < 0
          dinv = __bdiv_preinv_cached(d, (ccall_nobox("w_rt_bn_div_preinv_thread_cache") ## i64) + 0)
          top = as_n - 1
          high = raw_load_u64(aa + 16, top * 8)
          rslot = tls + 15688
          raw_store_u64(rslot, 0, high - (d & (0 - (1 - __rt_ult64(high, d)))))
          if as_n == 4
            __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(aa + 16, 16), d, dinv, rslot)
          if as_n >= 3
            __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(aa + 16, 8), d, dinv, rslot)
          __bdiv_qr_preinv(raw_load_u64(rslot, 0), raw_load_u64(aa + 16, 0), d, dinv, rslot)
          rem = raw_load_u64(rslot, 0)
        else
          rem = __bdiv_mag_mod_single(aa + 16, as_n, d)
        if rem == 0
          return __rt_box_int(0)
        return (ccall_nobox("w_rt_bigint_finish_one_limb", (d - rem) ## i64, 1 ## i64) ## i64) + 0
      r = 0
      if as_n == 4 && bs_n == 2
        r = __bdiv_mag_mod_42(aa + 16, bb + 16)
      elsif as_n == 6 && bs_n == 3
        r = __bdiv_mag_mod_63(aa + 16, bb + 16)
      else
        __bdiv_mag_divmod(aa + 16, as_n, bb + 16, bs_n, 0, tls + 15704)
        r = raw_load_u64(tls, 15704)
      if raw_load_i32(r, 4) != 0
        r = __bgmp_mag_complement(r, bb + 16, bs_n, 1)
      return (ccall_nobox("w_rt_bigint_finish_mag_sub", r ## i64) ## i64) + 0
  if __bgmp_both_ints?(a, b) != 0
    av = __rt_unbox_int(a)
    bv = __rt_unbox_int(b)
    if bv == 0
      __alg_die_as("ZeroDivisionError", "division by zero")
    r = av % bv
    if r != 0 && ((r < 0) == (bv < 0))
      r -= bv
    return __bgmp_from_i64(r)
  as_s = __bgmp_val_sign(a)
  bs_s = __bgmp_val_sign(b)
  r_wv = __bdiv_mod_any(a, b)
  if as_s != 0 && ((as_s < 0) == (bs_s < 0)) && __bgmp_val_sign(r_wv) != 0
    r2 = __bgmp_sub_any(r_wv, b)
    __bgmp_temp_release(r_wv, a, b)
    r_wv = r2
  r_wv

-> __bgmp_cdivmod(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_cdivmod")
  sc = raw_malloc(16)
  __bgmp_tdivmod_pair(a, b, sc, sc + 8)
  q = raw_load_u64(sc, 0)
  r = raw_load_u64(sc, 8)
  raw_free(sc)
  rs = __bgmp_val_sign(r)
  if rs != 0
    bs = __bgmp_val_sign(b)
    if (rs < 0) == (bs < 0)
      q2 = __bgmp_add_any(q, __rt_box_int(1))
      r2 = __bgmp_sub_any(r, b)
      __bgmp_temp_release(q, a, b)
      __bgmp_temp_release(r, a, b)
      q = q2
      r = r2
  __bgmp_pair_array(q, r)

# A 2n-word dividend divided exactly by an n-word divisor yields
# at least n words. The leading word comparisons below rule out
# an additional word. Keep the result canonical even if a caller
# violates the exact divisibility precondition.
fn __bdiv_exact_finish(q, n, top) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  if top != 0
    raw_store_u32(q, 4, n)
    return __bi_box(q)
  __bdiv_exact_trim(q, n)

# Keep normalization and small integer conversion out of each inlined solve.
fn __bdiv_exact_trim(q, n) (i64 i64) i64
  Tungsten.noinline!
  raw_store_u32(q, 4, __bdiv_bz_trim(q + 16, n - 1))
  w_rt_bigint_finish_mag_sub(q)

# The count is in 0..63. Split the high shift so the odd-divisor
# case discards the high word without ever shifting by 64.
fn __bdiv_exact_shift(lo, hi, count) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  __rt_lshr64(lo, count) | ((hi << 1) << (63 - count))

# The numerator feeds a multiply that also waits for the inverse.
# Put the one-bit shift last so ARM64 can fold it into ORR. For the
# divisor the one-bit shift runs first, independently of the count.
fn __bdiv_exact_numerator(lo, hi, count) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  __rt_lshr64(lo, count) | ((hi << (63 - count)) << 1)

# Cache odd inverses modulo 2^64 for small exact solves. The low
# word alone determines the inverse, including after normalization.
# No odd key can match an empty, zero-filled thread-local entry.
fn __bdiv_exact_inverse(tls, d) (i64 i64) i64
  Tungsten.alwaysinline!
  if raw_load_u64(tls, 32) == d
    return raw_load_u64(tls, 40)
  # The next lookup can compare keys while the new inverse is computed.
  raw_store_u64(tls, 32, d)
  inv = w_rt_bn_modinv_odd(d)
  raw_store_u64(tls, 40, inv)
  inv

fn __bdiv_exact_solve2(aa, bb, low) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  # Split __bdiv_exact_shift across allocation. The low half can
  # shift during the pool lookup, and the high word need not stay
  # live across a call on a miss. Both shift counts are in 0..63.
  shift = ctz(low)
  base = __rt_lshr64(low, shift)
  pair = w_rt_bigint_alloc_raw_hot_exact(2)
  hi = raw_load_u64(bb, 24)
  d0v = base | ((hi << 1) << (63 - shift))
  mid = raw_load_u64(aa, 24)
  inv = w_rt_bn_modinv_odd(d0v)
  q0 = __bdiv_exact_numerator(raw_load_u64(aa, 16), mid, shift) * inv
  r1 = __bdiv_exact_numerator(mid, raw_load_u64(aa, 32), shift)
  # The multiply-subtract can run alongside the high multiply.
  carry = __bdiv_mulhi_u64(q0, d0v)
  qhi = (r1 - q0 * __rt_lshr64(hi, shift) - carry) * inv
  raw_store_u64(pair, 16, q0)
  raw_store_u64(pair, 24, qhi)
  return __bdiv_exact_finish(pair, 2, qhi)

# A nonzero low word limits normalization to 63 bits. The top
# divisor word shifts in zeros, while the numerator needs bits
# from its fourth word. The quotient still fits in three words.
# Share the allocation lookup and cache the inverse after normalization.
fn __bdiv_exact_solve3(aa, bb, low) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  tls = __bi_tls_slot(0)
  q = __bi_alloc_exact_from_tls(tls, 4)
  d0v = low
  d1 = raw_load_u64(bb, 24)
  d2 = raw_load_u64(bb, 32)
  r0 = raw_load_u64(aa, 16)
  r1 = raw_load_u64(aa, 24)
  r2 = raw_load_u64(aa, 32)
  if (low & 1) == 0
    shift = ctz(low)
    # Both shift counts are in 1..63.
    left = 64 - shift
    d0v = __rt_lshr64(low, shift) | (d1 << left)
    d1 = __rt_lshr64(d1, shift) | (d2 << left)
    d2 = __rt_lshr64(d2, shift)
    r0 = __rt_lshr64(r0, shift) | (r1 << left)
    r1 = __rt_lshr64(r1, shift) | (r2 << left)
    r2 = __rt_lshr64(r2, shift) | (raw_load_u64(aa, 40) << left)
  inv = __bdiv_exact_inverse(tls, d0v)
  q0 = r0 * inv
  raw_store_u64(q, 16, q0)
  # Subtract the high column while the middle product is in flight.
  r2 -= q0 * d2
  bw = __bdiv_mulhi_u64(q0, d0v)
  p1 = ((q0 ## u64) ## u128) * ((d1 ## u64) ## u128) ## u128
  r = (((r2 ## u64) ## u128) << 64) | ((r1 ## u64) ## u128) ## u128
  # Subtract the carry as soon as it is ready. Both subtractions
  # propagate the borrow into the high word modulo 2^128.
  r -= (bw ## u64) ## u128
  r -= p1
  r1 = (r ## u64) ## i64
  r2 = ((r >> 64) ## u64) ## i64
  qm = r1 * inv
  qh = (r2 - qm * d1 - __bdiv_mulhi_u64(qm, d0v)) * inv
  raw_store_u64(q, 24, qm)
  raw_store_u64(q, 32, qh)
  return __bdiv_exact_finish(q, 3, qh)

on arm64
  # Keep the two inline entries until a second distinct key has
  # displaced the first. A thread dividing repeatedly by one value
  # needs neither the wider pool nor a separate table. Zero is an
  # empty key because normalization always produces an odd word.
  fn __bdiv_exact_solve8(a, b, low) (i64 i64 i64) i64
    Tungsten.alwaysinline!
    tls = __bi_tls_slot(0)
    out = __bi_alloc_exact_from_tls(tls, 8)
    # Only a second exact inverse warrants the 32 KiB table. An
    # even key belongs to a short general division or is empty.
    table = 0 ## i64
    if (raw_load_u64(tls, 48) & 1) != 0
      pool = raw_load_u64(tls, 0)
      if pool != 0
        table = raw_load_u64(pool, 0)
      if table == 0
        table = __bdiv_create_table(tls)
    top = __bdiv_exact_eight(out ## i64, a, b, tls ## i64, low, table ## i64)
    return __bdiv_exact_finish(out, 8, top)

  fn __bdiv_create_table(tls) (i64) i64
    Tungsten.noinline!
    # Both index masks in __bdiv_exact_eight are the table size
    # minus one set (32768 - 16). Allocate only after promotion.
    __bi_init_storage(__bi_pool_from_cache(tls), 32768)

on !arm64
  fn __bdiv_exact_solve8(a, b, low) (i64 i64 i64) i64
    np = a + 16
    dp = b + 16
    if (low & 1) == 0
      return __bdiv_exact_short(np, dp, 8, ctz(low))
    q = w_rt_bigint_alloc_raw_hot(8)
    __bdiv_exact_wide(q + 16, np, 16, dp, 8, 8, 0)
    __bdiv_exact_finish(q, 8, raw_load_u64(q, 72))

-> __bgmp_divexact(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_divexact")
  # Clearing the expected tag also decodes both addresses. Reject
  # mismatched tags and sign overlays before reading either header.
  aa = a ^ (0xFFFB_0000_0000_0000 ## i64)
  bb = b ^ (0xFFFB_0000_0000_0000 ## i64)
  if ((aa | bb) & (0xFFFF_0000_0000_0001 ## i64)) == 0
    an = raw_load_i32(aa, 4)
    bn = raw_load_i32(bb, 4)
    # Share the 2n-by-n check across fixed widths. These sizes make the
    # leading-word loads safe and give them constant offsets. A smaller
    # leading numerator word proves that the quotient fits in n limbs.
    # Keep the short one- and two-word solves and the four-word
    # path in place. Test eight before three so the wider kernel
    # skips one comparison on the way to its inverse lookup.
    # The four- and eight-limb kernels normalize by at most 63 bits.
    # Check the low word first to skip the leading-word comparison
    # for whole-word shifts and start normalization sooner otherwise.
    if an == 2 * bn
      if bn == 1
        d = raw_load_u64(bb, 16)
        hi = raw_load_u64(aa, 24)
        if __rt_ult64(hi, d) != 0
          lo = raw_load_u64(aa, 16)
          tz = ctz(d)
          r = __bdiv_exact_numerator(lo, hi, tz)
          q0 = r * w_rt_bn_modinv_odd(__rt_lshr64(d, tz))
          return w_rt_bigint_from_u64(q0)
      elsif bn == 4
        low = raw_load_u64(bb, 16)
        if low != 0
          if __rt_ult64(raw_load_u64(aa, 72), raw_load_u64(bb, 40)) != 0
            tls = __bi_tls_slot(0)
            out4 = __bi_alloc_exact_from_tls(tls, 4)
            top4 = __bdiv_exact_quad(out4, aa, bb, tls, low)
            return __bdiv_exact_finish(out4, 4, top4)
      elsif bn == 2
        low = raw_load_u64(bb, 16)
        if __rt_ult64(raw_load_u64(aa, 40), raw_load_u64(bb, 24)) != 0
          if low != 0
            return __bdiv_exact_solve2(aa, bb, low)
      elsif bn == 8
        low = raw_load_u64(bb, 16)
        if low != 0
          if __rt_ult64(raw_load_u64(aa, 136), raw_load_u64(bb, 72)) != 0
            return __bdiv_exact_solve8(aa ## i64, bb ## i64, low ## i64)
      elsif bn == 3
        if __rt_ult64(raw_load_u64(aa, 56), raw_load_u64(bb, 32)) != 0
          low = raw_load_u64(bb, 16)
          if low != 0
            return __bdiv_exact_solve3(aa, bb, low)
    if an > 0 && bn > 0
      return __bdiv_positive_exact(aa, bb, an, bn)
  __bdiv_exact_signed(a, b)

# Keep variable sizes and the general magnitude fallback out of each
# inlined fixed-width caller. Both inputs have positive, nonzero sizes.
fn __bdiv_positive_exact(aa, bb, an, bn) (i64 i64 i64 i64) i64
  Tungsten.noinline!
  if an < bn
    return __rt_box_int(0)
  if bn == 1
    if an == 1
      return w_rt_bigint_from_u64(__rt_udiv64(raw_load_u64(aa, 16), raw_load_u64(bb, 16)))
  elsif an == 2 * bn && __rt_ult64(raw_load_u64(aa, 8 + an * 8), raw_load_u64(bb, 8 + bn * 8)) != 0
    # A smaller leading word proves the quotient fits in bn words.
    low = raw_load_u64(bb, 16)
    if bn >= 16 && (low & 1) != 0
      out = w_rt_bigint_alloc_raw_hot(bn)
      __bdiv_exact_wide(out + 16, aa + 16, an, bb + 16, bn, bn, 0)
      return __bdiv_exact_finish(out, bn, raw_load_u64(out, 8 + bn * 8))
    elsif bn < 16 && low != 0
      return __bdiv_exact_short(aa + 16, bb + 16, bn, ctz(low))
  q_he = __bdiv_mag_divexact(aa + 16, an, bb + 16, bn)
  return (ccall_nobox("w_rt_bigint_finish_mag_sub", q_he ## i64) ## i64) + 0

# The leading-word comparison proves the quotient fits in n words,
# 3 <= n <= 15. A nonzero low divisor word limits the shift to 63.
# Only the numerator needs an extra input word for normalization.
fn __bdiv_exact_short(np, dp, n, shift) (i64 i64 i64 i64) i64
  Tungsten.noinline!
  r = stack_alloc(256)
  d = dp
  if shift != 0
    d = r + 128
    __bdiv_exact_copy(d, dp, n, n, shift)
  __bdiv_exact_copy(r, np, 2 * n, n, shift)
  q = w_rt_bigint_alloc_raw_hot(n)
  __bdiv_exact_rows(q + 16, r, d, n, w_rt_bn_modinv_odd(raw_load_u64(d, 0)))
  __bdiv_exact_finish(q, n, raw_load_u64(q, 8 + n * 8))

-> __bdiv_exact_signed(a, b) (i64 i64) i64
  Tungsten.noinline!
  if __bgmp_both_ints?(a, b) != 0
    return __bgmp_tdiv_immediate(a, b)
  sc = stack_alloc(32)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  bp = (ccall_nobox("w_rt_integer_limbs", b ## i64, (sc + 8) ## i64, (sc + 20) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  blen = raw_load_i32(sc, 20)
  an = alen < 0 ? (0 - alen) : alen
  bn = blen < 0 ? (0 - blen) : blen
  if bn == 0
    __alg_die_as("ZeroDivisionError", "division by zero")
  if an == 0 || an < bn
    return __rt_box_int(0)
  q_neg = ((alen < 0) != (blen < 0)) ? 1 : 0
  if an == 1 && bn == 1
    q0 = __rt_udiv64(raw_load_u64(ap, 0), raw_load_u64(bp, 0))
    if q0 == 0
      return __rt_box_int(0)
    return (ccall_nobox("w_rt_bigint_finish_one_limb", q0 ## i64, q_neg ## i64) ## i64) + 0
  q_he = __bdiv_mag_divexact(ap, an, bp, bn)
  qsz = raw_load_i32(q_he, 4)
  if q_neg != 0 && qsz > 0
    raw_store_u32(q_he, 4, 0 - qsz)
  (ccall_nobox("w_rt_bigint_finish_mag_sub", q_he ## i64) ## i64) + 0

-> __bgmp_invmod(a, m_val) (i64 i64) i64
  Tungsten.export!("w_bigint_invmod")
  sc = stack_alloc(160)
  ap0 = 0
  mp0 = 0
  alen0 = 0
  mlen0 = 0
  if __bgmp_both_pos_bigints?(a, m_val) != 0
    ba = __bdiv_as_bigint(a)
    bm = __bdiv_as_bigint(m_val)
    alen0 = raw_load_i32(ba, 4)
    mlen0 = raw_load_i32(bm, 4)
    ap0 = ba + 16
    mp0 = bm + 16
  else
    ap0 = (ccall_nobox("w_rt_integer_limbs", a ## i64, (sc + 128) ## i64, (sc + 144) ## i64) ## i64) + 0
    mp0 = (ccall_nobox("w_rt_integer_limbs", m_val ## i64, (sc + 136) ## i64, (sc + 148) ## i64) ## i64) + 0
    alen0 = raw_load_i32(sc, 144)
    mlen0 = raw_load_i32(sc, 148)
  mn0 = mlen0 < 0 ? (0 - mlen0) : mlen0
  if mn0 == 0
    __alg_die("Integer#invmod: modulus must be nonzero")
  if mn0 == 1 && raw_load_u64(mp0, 0) == 1
    return __rt_box_int(0)
  an0 = alen0 < 0 ? (0 - alen0) : alen0
  if an0 == 0
    __alg_die("Integer#invmod: not invertible")
  if mn0 == 1
    m0 = raw_load_u64(mp0, 0)
    r1 = an0 == 1 ? __rt_urem64(raw_load_u64(ap0, 0), m0) : __bdiv_mag_mod_single(ap0, an0, m0)
    if alen0 < 0 && r1 != 0
      r1 = m0 - r1
    if r1 == 0
      __alg_die("Integer#invmod: not invertible")
    r0 = m0
    t0 = 0
    t1 = 1
    odd = 0
    while r1 != 0
      q = __rt_udiv64(r0, r1)
      r2 = r0 - q * r1
      r0 = r1
      r1 = r2
      t2 = t0 + q * t1
      t0 = t1
      t1 = t2
      odd = odd ^ 1
    if r0 != 1
      __alg_die("Integer#invmod: not invertible")
    ans = odd != 0 ? t0 : (m0 - t0)
    return (ccall_nobox("w_u64", ans ## i64) ## i64) + 0
  # Lehmer keeps the two remainders below the modulus. Each absolute
  # Bezout coefficient is at most |m| / gcd(a, m), including the final
  # zero-remainder step. The schoolbook product of a quotient and a
  # coefficient can reserve one extra limb, then clears a carry limb.
  s_b = (mn0 + 2) * 8
  ws = raw_malloc(s_b * 8)
  res_wv = __bgmp_invmod_lehmer_ws(ap0, alen0, an0, mp0, mn0, ws, ws + s_b, ws + 2 * s_b, ws + 3 * s_b, ws + 4 * s_b, ws + 5 * s_b, ws + 6 * s_b, ws + 7 * s_b, sc)
  raw_free(ws)
  if res_wv == 0
    __alg_die("Integer#invmod: not invertible")
  res_wv

# ---- Jacobi & Kronecker Symbols ----

-> __bgmp_jacobi_u64_odd_sign(u_in, v_in, sign_in) (i64 i64 i64) i64
  v = v_in
  sign_bit = sign_in
  if v == 1
    return 1 - ((sign_bit & 1) << 1)
  u = __rt_urem64(u_in, v)
  while u != 0
    tz = ctz(u)
    u = __rt_lshr64(u, tz)
    sign_bit = sign_bit ^ (tz & (__rt_lshr64(v, 1) ^ __rt_lshr64(v, 2)))
    if u == 1
      return 1 - ((sign_bit & 1) << 1)
    sign_bit = sign_bit ^ __rt_lshr64(u & v, 1)
    tmp = u
    u = __rt_urem64(v, u)
    v = tmp
  v == 1 ? (1 - ((sign_bit & 1) << 1)) : 0

-> __bgmp_jacobi_u128_odd(u_lo_in, u_hi_in, v_lo_in, v_hi_in, sign_in) (i64 i64 i64 i64 i64) i64
  u = (((u_hi_in ## u64) ## u128) << 64) | ((u_lo_in ## u64) ## u128) ## u128
  v = (((v_hi_in ## u64) ## u128) << 64) | ((v_lo_in ## u64) ## u128) ## u128
  sign_bit = sign_in
  if u == (0 ## u128)
    return v == (1 ## u128) ? (1 - ((sign_bit & 1) << 1)) : 0
  if ((u ## u64) ## i64) == 0
    u = u >> 64
  u0_init = (u ## u64) ## i64
  tz = ctz(u0_init)
  if tz > 0
    u1_init = ((u >> 64) ## u64) ## i64
    nu0 = __rt_lshr64(u0_init, tz) | (u1_init << (64 - tz))
    nu1 = __rt_lshr64(u1_init, tz)
    u = (((nu1 ## u64) ## u128) << 64) | ((nu0 ## u64) ## u128)
    v0_init = (v ## u64) ## i64
    sign_bit = sign_bit ^ (tz & (__rt_lshr64(v0_init, 1) ^ __rt_lshr64(v0_init, 2)))
  diff = 0 ## u128
  while (u >> 64) != (0 ## u128) && (v >> 64) != (0 ## u128)
    diff = u - v
    d0 = (diff ## u64) ## i64
    lt = u < v ? 1 : 0
    u0_cur = (u ## u64) ## i64
    v0_cur = (v ## u64) ## i64
    sign_bit = sign_bit ^ (lt & __rt_lshr64(u0_cur & v0_cur, 1))
    if lt != 0
      v = u
      u = (0 ## u128) - diff
    else
      u = diff
    v0_new = (v ## u64) ## i64
    if d0 != 0
      tz_d = ctz(d0)
      u0 = (u ## u64) ## i64
      u1 = ((u >> 64) ## u64) ## i64
      u0 = tz_d == 0 ? u0 : (__rt_lshr64(u0, tz_d) | (u1 << (64 - tz_d)))
      u1 = __rt_lshr64(u1, tz_d)
      u = (((u1 ## u64) ## u128) << 64) | ((u0 ## u64) ## u128)
      sign_bit = sign_bit ^ (tz_d & (__rt_lshr64(v0_new, 1) ^ __rt_lshr64(v0_new, 2)))
    else
      if diff == (0 ## u128)
        return 0
      u1 = ((u >> 64) ## u64) ## i64
      tz_hi = ctz(u1)
      u = (__rt_lshr64(u1, tz_hi) ## u64) ## u128
      sign_bit = sign_bit ^ (tz_hi & (__rt_lshr64(v0_new, 1) ^ __rt_lshr64(v0_new, 2)))
  if (u >> 64) != (0 ## u128)
    v64 = (v ## u64) ## i64
    if v64 == 1
      return 1 - ((sign_bit & 1) << 1)
    vp = __bi_tls(0) + 15712
    raw_store_u64(vp, 0, (u ## u64) ## i64)
    raw_store_u64(vp, 8, ((u >> 64) ## u64) ## i64)
    rem = __bdiv_mag_mod_single(vp, 2, v64)
    return __bgmp_jacobi_u64_odd_sign(rem, v64, sign_bit)
  u64_v = (u ## u64) ## i64
  if u64_v == 1
    return 1 - ((sign_bit & 1) << 1)
  sign_bit = sign_bit ^ __rt_lshr64(u64_v & ((v ## u64) ## i64), 1)
  rem = 0
  if (v >> 64) == (0 ## u128)
    rem = __rt_urem64((v ## u64) ## i64, u64_v)
  else
    vp = __bi_tls(0) + 15712
    raw_store_u64(vp, 0, (v ## u64) ## i64)
    raw_store_u64(vp, 8, ((v >> 64) ## u64) ## i64)
    rem = __bdiv_mag_mod_single(vp, 2, u64_v)
  __bgmp_jacobi_u64_odd_sign(rem, u64_v, sign_bit)

-> __bgmp_jacobi_u256_odd(u0_in, u1_in, u2_in, u3_in, v0_in, v1_in, v2_in, v3_in, sign_in) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  u_lo = (((u1_in ## u64) ## u128) << 64) | ((u0_in ## u64) ## u128) ## u128
  u_hi = (((u3_in ## u64) ## u128) << 64) | ((u2_in ## u64) ## u128) ## u128
  v_lo = (((v1_in ## u64) ## u128) << 64) | ((v0_in ## u64) ## u128) ## u128
  v_hi = (((v3_in ## u64) ## u128) << 64) | ((v2_in ## u64) ## u128) ## u128
  sign_bit = sign_in
  if (u_lo | u_hi) == (0 ## u128)
    return (v_hi == (0 ## u128) && v_lo == (1 ## u128)) ? (1 - ((sign_bit & 1) << 1)) : 0
  while ((u_lo ## u64) ## i64) == 0
    u_lo = (u_lo >> 64) | (u_hi << 64)
    u_hi = u_hi >> 64
  tz0 = ctz((u_lo ## u64) ## i64)
  if tz0 > 0
    inv_tz = 64 - tz0
    u0 = (u_lo ## u64) ## i64
    u1 = ((u_lo >> 64) ## u64) ## i64
    u2 = (u_hi ## u64) ## i64
    u3 = ((u_hi >> 64) ## u64) ## i64
    u0 = __rt_lshr64(u0, tz0) | (u1 << inv_tz)
    u1 = __rt_lshr64(u1, tz0) | (u2 << inv_tz)
    u2 = __rt_lshr64(u2, tz0) | (u3 << inv_tz)
    u3 = __rt_lshr64(u3, tz0)
    u_lo = (((u1 ## u64) ## u128) << 64) | ((u0 ## u64) ## u128)
    u_hi = (((u3 ## u64) ## u128) << 64) | ((u2 ## u64) ## u128)
    v0 = (v_lo ## u64) ## i64
    sign_bit = sign_bit ^ (tz0 & (__rt_lshr64(v0, 1) ^ __rt_lshr64(v0, 2)))
  all_ones = (0 ## u128) - (1 ## u128) ## u128
  bw = 0 ## u128
  d_lo = 0 ## u128
  d_hi = 0 ## u128
  nd_lo = 0 ## u128
  nd_hi = 0 ## u128
  while ((u_hi | v_hi) >> 64) != (0 ## u128)
    bw = 0
    if u_lo < v_lo
      bw = 1
    d_lo = u_lo - v_lo
    d_hi = u_hi - v_hi - bw
    d0 = (d_lo ## u64) ## i64
    lt = (u_hi < v_hi || (u_hi == v_hi && bw != (0 ## u128))) ? 1 : 0
    sign_bit = sign_bit ^ (lt & __rt_lshr64(((u_lo ## u64) ## i64) & ((v_lo ## u64) ## i64), 1))
    if lt != 0
      v_lo = u_lo
      v_hi = u_hi
    v0 = (v_lo ## u64) ## i64
    if d0 != 0
      tz = ctz(d0)
      if lt != 0
        u_lo = (0 ## u128) - d_lo
        u_hi = d_hi ^ all_ones
      else
        u_lo = d_lo
        u_hi = d_hi
      if tz > 0
        inv_tz = 64 - tz
        u0 = (u_lo ## u64) ## i64
        u1 = ((u_lo >> 64) ## u64) ## i64
        u2 = (u_hi ## u64) ## i64
        u3 = ((u_hi >> 64) ## u64) ## i64
        u0 = __rt_lshr64(u0, tz) | (u1 << inv_tz)
        u1 = __rt_lshr64(u1, tz) | (u2 << inv_tz)
        u2 = __rt_lshr64(u2, tz) | (u3 << inv_tz)
        u3 = __rt_lshr64(u3, tz)
        u_lo = (((u1 ## u64) ## u128) << 64) | ((u0 ## u64) ## u128)
        u_hi = (((u3 ## u64) ## u128) << 64) | ((u2 ## u64) ## u128)
      sign_bit = sign_bit ^ (tz & (__rt_lshr64(v0, 1) ^ __rt_lshr64(v0, 2)))
    else
      if (d_lo | d_hi) == (0 ## u128)
        return 0
      nd_lo = (0 ## u128) - d_lo
      nd_hi = d_hi ^ all_ones
      if nd_lo == (0 ## u128)
        nd_hi = nd_hi + (1 ## u128)
      if lt != 0
        u_lo = nd_lo
        u_hi = nd_hi
      else
        u_lo = d_lo
        u_hi = d_hi
      while true
        u_lo = (u_lo >> 64) | (u_hi << 64)
        u_hi = u_hi >> 64
        if ((u_lo ## u64) ## i64) != 0
          break
      tz = ctz((u_lo ## u64) ## i64)
      if tz > 0
        inv_tz = 64 - tz
        u0 = (u_lo ## u64) ## i64
        u1 = ((u_lo >> 64) ## u64) ## i64
        u2 = (u_hi ## u64) ## i64
        u3 = ((u_hi >> 64) ## u64) ## i64
        u0 = __rt_lshr64(u0, tz) | (u1 << inv_tz)
        u1 = __rt_lshr64(u1, tz) | (u2 << inv_tz)
        u2 = __rt_lshr64(u2, tz) | (u3 << inv_tz)
        u3 = __rt_lshr64(u3, tz)
        u_lo = (((u1 ## u64) ## u128) << 64) | ((u0 ## u64) ## u128)
        u_hi = (((u3 ## u64) ## u128) << 64) | ((u2 ## u64) ## u128)
        sign_bit = sign_bit ^ (tz & (__rt_lshr64(v0, 1) ^ __rt_lshr64(v0, 2)))
  u2_64 = (u_hi ## u64) ## i64
  v2_64 = (v_hi ## u64) ## i64
  while (u2_64 | v2_64) != 0
    bw64 = u_lo < v_lo ? 1 : 0
    d_lo = u_lo - v_lo
    d2 = u2_64 - v2_64 - bw64
    d0 = (d_lo ## u64) ## i64
    lt = (__rt_ult64(u2_64, v2_64) != 0 || (u2_64 == v2_64 && bw64 != 0)) ? 1 : 0
    sign_bit = sign_bit ^ (lt & __rt_lshr64(((u_lo ## u64) ## i64) & ((v_lo ## u64) ## i64), 1))
    if lt != 0
      v_lo = u_lo
      v2_64 = u2_64
    v0 = (v_lo ## u64) ## i64
    if d0 != 0
      tz = ctz(d0)
      if lt != 0
        u_lo = (0 ## u128) - d_lo
        u2_64 = d2 ^ -1
      else
        u_lo = d_lo
        u2_64 = d2
      if tz > 0
        inv_tz = 64 - tz
        u0 = (u_lo ## u64) ## i64
        u1 = ((u_lo >> 64) ## u64) ## i64
        u0 = __rt_lshr64(u0, tz) | (u1 << inv_tz)
        u1 = __rt_lshr64(u1, tz) | (u2_64 << inv_tz)
        u2_64 = __rt_lshr64(u2_64, tz)
        u_lo = (((u1 ## u64) ## u128) << 64) | ((u0 ## u64) ## u128)
      sign_bit = sign_bit ^ (tz & (__rt_lshr64(v0, 1) ^ __rt_lshr64(v0, 2)))
    else
      if d_lo == (0 ## u128) && d2 == 0
        return 0
      nd_lo = (0 ## u128) - d_lo
      nd2 = (d2 ^ -1) + (nd_lo == (0 ## u128) ? 1 : 0)
      if lt != 0
        u_lo = nd_lo
        u2_64 = nd2
      else
        u_lo = d_lo
        u2_64 = d2
      while true
        u_lo = (u_lo >> 64) | (((u2_64 ## u64) ## u128) << 64)
        u2_64 = 0
        if ((u_lo ## u64) ## i64) != 0
          break
      tz = ctz((u_lo ## u64) ## i64)
      if tz > 0
        inv_tz = 64 - tz
        u0 = (u_lo ## u64) ## i64
        u1 = ((u_lo >> 64) ## u64) ## i64
        u0 = __rt_lshr64(u0, tz) | (u1 << inv_tz)
        u1 = __rt_lshr64(u1, tz) | (u2_64 << inv_tz)
        u2_64 = __rt_lshr64(u2_64, tz)
        u_lo = (((u1 ## u64) ## u128) << 64) | ((u0 ## u64) ## u128)
        sign_bit = sign_bit ^ (tz & (__rt_lshr64(v0, 1) ^ __rt_lshr64(v0, 2)))
  __bgmp_jacobi_u128_odd((u_lo ## u64) ## i64, ((u_lo >> 64) ## u64) ## i64, (v_lo ## u64) ## i64, ((v_lo >> 64) ## u64) ## i64, sign_bit)

# The vector funnel normally overlaps its first two blocks for a
# partial group. An in-place shift must consume each input word once.
# Shift n words right in place. A longer funnel starts at the high end and
# would overwrite the word its next group still needs, so go up in groups of
# at most eight: each reads all of its words before it writes one.
fn __bgmp_jacobi_shift(p, n, left) (i64 i64 i64) i64
  i = 0 ## i64
  while i + 8 <= n
    __bi_funnel(p + i * 8, p + i * 8, 8, left)
    i += 8
  __bi_funnel(p + i * 8, p + i * 8, n - i, left)

# The rows have opposite sign patterns. Swapping the input columns
# after an odd number of exchanges restores the GCD kernel's order
# (+,-) and (-,+). It loads both source words before storing either
# result. A zero high limb takes the carry, since each row's absolute
# coefficient sum is at most 2^shift and shift is at most 60.
-> __bgmp_jacobi_apply(u, v, n, a, b, c, d, shift) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  raw_store_u64(u, n * 8, 0)
  raw_store_u64(v, n * 8, 0)
  coeff = stack_alloc(32)
  if a < 0
    raw_store_u64(coeff, 0, b)
    raw_store_u64(coeff, 8, 0 - a)
    raw_store_u64(coeff, 16, c)
    raw_store_u64(coeff, 24, 0 - d)
    __bgcd_linear_comb_pair_core(u, v, n + 1, v, u, coeff)
  else
    raw_store_u64(coeff, 0, a)
    raw_store_u64(coeff, 8, 0 - b)
    raw_store_u64(coeff, 16, d)
    raw_store_u64(coeff, 24, 0 - c)
    __bgcd_linear_comb_pair_core(u, v, n + 1, u, v, coeff)
  __bgmp_jacobi_shift(u, n, 64 - shift)
  __bgmp_jacobi_shift(v, n, 64 - shift)

# Both magnitudes are odd and occupy n words after zero extension.
# Use their leading bits for order, and the low words for reciprocity
# and trailing zeros. Return 0 on an inconclusive prefix, +1 or -1
# after an exact block of binary Jacobi steps.
-> __bgmp_jacobi_batch(u, v, n) (i64 i64 i64) i64
  top = (n - 1) * 8
  x = raw_load_u64(u, top) ## i64
  y = raw_load_u64(v, top) ## i64
  align = clz(x | y) - 1
  if align < 0
    x = __rt_lshr64(x, 1)
    y = __rt_lshr64(y, 1)
  elsif align > 0
    x = (x << align) | __rt_lshr64(raw_load_u64(u, top - 8), 64 - align)
    y = (y << align) | __rt_lshr64(raw_load_u64(v, top - 8), 64 - align)
  lo = raw_load_u64(u, 0) ## i64
  other = raw_load_u64(v, 0) ## i64
  a = 1 ## i64
  b = 0 ## i64
  c = 0 ## i64
  d = 1 ## i64
  shift = 0 ## i64
  parity = 0 ## i64
  while shift < 60
    # Each leading approximation starts with error <1. Subtracting
    # and halving at least once preserves that bound plus one unit
    # for rounding per step. At most 60 steps means the two errors
    # together stay below 128. Fall back when order is ambiguous.
    delta = x - y
    if delta >= -128 && delta <= 128
      break
    diff = lo - other
    if diff == 0
      break
    tz = ctz(diff)
    # Four exact low bits remain, enough for all mod-8 signs.
    if shift + tz > 60
      break
    if delta < 0
      parity = parity ^ ((lo & other) >> 1)
      other = lo
      y = x
      diff = 0 - diff
      delta = 0 - delta
      temp = a
      a = c
      c = temp
      temp = b
      b = d
      d = temp
    parity = parity ^ (tz & ((other >> 1) ^ (other >> 2)))
    x = delta >> tz
    lo = __rt_lshr64(diff, tz)
    a -= c
    b -= d
    c = c << tz
    d = d << tz
    shift += tz
  if shift == 0
    return 0
  __bgmp_jacobi_apply(u, v, n, a, b, c, d, shift)
  1 - ((parity & 1) << 1)

-> __bgmp_jacobi_odd_large(ap, alen, np, nlen) (i64 i64 i64 i64) i64
  an = alen < 0 ? (0 - alen) : alen
  if an == 0
    return 0
  # Both work buffers need a high carry limb for the batched products.
  stride = (nlen + 1) * 8
  u_alloc = raw_malloc(stride * 2 + 16)
  u = u_alloc
  v = u_alloc + stride
  rslot = v + stride
  raw_memcpy(v, np, nlen * 8)
  vlen = nlen
  ulen = 0
  if an < nlen || (an == nlen && __rt_sext32(ccall_nobox("w_rt_mag_cmp", ap ## i64, an ## i64, np ## i64, nlen ## i64) ## i64) < 0)
    if alen > 0
      raw_memcpy(u, ap, an * 8)
      ulen = an
    else
      bw = (ccall_nobox("w_rt_bn_sub_n", u ## i64, np ## i64, ap ## i64, an ## i64) ## i64) + 0
      i = an
      while i < nlen
        ni = raw_load_u64(np, i * 8)
        raw_store_u64(u, i * 8, ni - bw)
        bw = __rt_ult64(ni, bw)
        i += 1
      ulen = nlen
      while ulen > 0 && raw_load_u64(u, (ulen - 1) * 8) == 0
        ulen -= 1
  elsif an == nlen && alen > 0 && __rt_ult64(__rt_lshr64(raw_load_u64(ap, (nlen - 1) * 8), 1), raw_load_u64(np, (nlen - 1) * 8)) != 0
    ccall_nobox("w_rt_bn_sub_n", u ## i64, ap ## i64, np ## i64, nlen ## i64)
    ulen = nlen
    while ulen > 0 && raw_load_u64(u, (ulen - 1) * 8) == 0
      ulen -= 1
  else
    __bdiv_mag_divmod(ap, an, np, nlen, 0, rslot)
    rem_bi = raw_load_u64(rslot, 0)
    rn = raw_load_i32(rem_bi, 4)
    if rn > 0
      if alen > 0
        ulen = rn
        raw_memcpy(u, rem_bi + 16, ulen * 8)
      else
        bw = (ccall_nobox("w_rt_bn_sub_n", u ## i64, np ## i64, (rem_bi + 16) ## i64, rn ## i64) ## i64) + 0
        i = rn
        while i < nlen
          ni = raw_load_u64(np, i * 8)
          raw_store_u64(u, i * 8, ni - bw)
          bw = __rt_ult64(ni, bw)
          i += 1
        ulen = nlen
        while ulen > 0 && raw_load_u64(u, (ulen - 1) * 8) == 0
          ulen -= 1
    ccall_nobox("w_rt_bigint_release", rem_bi ## i64)
  sign_bit = 0
  while ulen > 0
    if ulen <= 4 && vlen <= 4
      u0_w = raw_load_u64(u, 0)
      u1_w = ulen >= 2 ? raw_load_u64(u, 8) : 0
      u2_w = ulen >= 3 ? raw_load_u64(u, 16) : 0
      u3_w = ulen == 4 ? raw_load_u64(u, 24) : 0
      v0_w = raw_load_u64(v, 0)
      v1_w = vlen >= 2 ? raw_load_u64(v, 8) : 0
      v2_w = vlen >= 3 ? raw_load_u64(v, 16) : 0
      v3_w = vlen == 4 ? raw_load_u64(v, 24) : 0
      res4 = __bgmp_jacobi_u256_odd(u0_w, u1_w, u2_w, u3_w, v0_w, v1_w, v2_w, v3_w, sign_bit)
      raw_free(u_alloc)
      return res4
    if raw_load_u64(u, 0) == 0
      zl = 1
      while zl < ulen && raw_load_u64(u, zl * 8) == 0
        zl += 1
      ulen -= zl
      raw_memmove(u, u + zl * 8, ulen * 8)
    tz = ctz(raw_load_u64(u, 0))
    if tz > 0
      i = 0
      while i < ulen - 1
        raw_store_u64(u, i * 8, __rt_lshr64(raw_load_u64(u, i * 8), tz) | (raw_load_u64(u, (i + 1) * 8) << (64 - tz)))
        i += 1
      utop = __rt_lshr64(raw_load_u64(u, (ulen - 1) * 8), tz)
      raw_store_u64(u, (ulen - 1) * 8, utop)
      if utop == 0
        ulen -= 1
      v0 = raw_load_u64(v, 0)
      sign_bit = sign_bit ^ (tz & (__rt_lshr64(v0, 1) ^ __rt_lshr64(v0, 2)))
    if ulen == 1
      u0 = raw_load_u64(u, 0)
      result = 1 - ((sign_bit & 1) << 1)
      if u0 == 1
        raw_free(u_alloc)
        return result
      if (u0 & raw_load_u64(v, 0) & 2) != 0
        result = 0 - result
      rem = vlen == 1 ? __rt_urem64(raw_load_u64(v, 0), u0) : __bdiv_mag_mod_single(v, vlen, u0)
      tail = __bgmp_jacobi_u64_odd_sign(rem, u0, 0)
      raw_free(u_alloc)
      return result * tail
    if vlen == 1
      v0 = raw_load_u64(v, 0)
      result = 1 - ((sign_bit & 1) << 1)
      if v0 == 1
        raw_free(u_alloc)
        return result
      rem = __bdiv_mag_mod_single(u, ulen, v0)
      tail = __bgmp_jacobi_u64_odd_sign(rem, v0, 0)
      raw_free(u_alloc)
      return result * tail
    # Batch only balanced operands above the four-limb kernels.
    if (ulen >= 5 || vlen >= 5) && ulen <= vlen + 1 && vlen <= ulen + 1
      n = ulen > vlen ? ulen : vlen
      if ulen < n
        raw_store_u64(u, ulen * 8, 0)
      if vlen < n
        raw_store_u64(v, vlen * 8, 0)
      block_sign = __bgmp_jacobi_batch(u, v, n)
      if block_sign != 0
        if block_sign < 0
          sign_bit = sign_bit ^ 1
        ulen = n
        vlen = n
        while ulen > 0 && raw_load_u64(u, (ulen - 1) * 8) == 0
          ulen -= 1
        while vlen > 0 && raw_load_u64(v, (vlen - 1) * 8) == 0
          vlen -= 1
        next
    cmp = ulen != vlen ? (ulen > vlen ? 1 : -1) : __rt_sext32(ccall_nobox("w_rt_mag_cmp", u ## i64, ulen ## i64, v ## i64, vlen ## i64) ## i64)
    if cmp == 0
      raw_free(u_alloc)
      return 0
    if cmp < 0
      sign_bit = sign_bit ^ __rt_lshr64(raw_load_u64(u, 0) & raw_load_u64(v, 0), 1)
      tp = u
      u = v
      v = tp
      tl = ulen
      ulen = vlen
      vlen = tl
    if ulen > vlen + 1
      ulen = __bgcd_mag_mod_binary(u, ulen, v, vlen)
    else
      bw = (ccall_nobox("w_rt_bn_sub_n", u ## i64, u ## i64, v ## i64, vlen ## i64) ## i64) + 0
      if ulen > vlen
        raw_store_u64(u, vlen * 8, raw_load_u64(u, vlen * 8) - bw)
      while ulen > 0 && raw_load_u64(u, (ulen - 1) * 8) == 0
        ulen -= 1
  is_one = (vlen == 1 && raw_load_u64(v, 0) == 1) ? 1 : 0
  raw_free(u_alloc)
  is_one != 0 ? (1 - ((sign_bit & 1) << 1)) : 0

fn __bgmp_jacobi_odd_limbs(ap, alen, np, nlen) (i64 i64 i64 i64) i64
  if nlen == 1
    n0 = raw_load_u64(np, 0)
    if n0 == 1
      return 1
    an = alen < 0 ? (0 - alen) : alen
    if an == 0
      return 0
    rem = an == 1 ? __rt_urem64(raw_load_u64(ap, 0), n0) : __bdiv_mag_mod_single(ap, an, n0)
    if alen < 0 && rem != 0
      rem = n0 - rem
    return __bgmp_jacobi_u64_odd_sign(rem, n0, 0)
  an = alen < 0 ? (0 - alen) : alen
  if an == 0
    return 0
  if nlen <= 4 && an <= 4
    v_lo = ((raw_load_u64(np, 0) ## u64) ## u128) | (((raw_load_u64(np, 8) ## u64) ## u128) << 64) ## u128
    v_hi = 0 ## u128
    if nlen >= 3
      v_hi = (raw_load_u64(np, 16) ## u64) ## u128
    if nlen == 4
      v_hi = v_hi | (((raw_load_u64(np, 24) ## u64) ## u128) << 64)
    u_lo = (raw_load_u64(ap, 0) ## u64) ## u128
    if an >= 2
      u_lo = u_lo | (((raw_load_u64(ap, 8) ## u64) ## u128) << 64)
    u_hi = 0 ## u128
    if an >= 3
      u_hi = (raw_load_u64(ap, 16) ## u64) ## u128
    if an == 4
      u_hi = u_hi | (((raw_load_u64(ap, 24) ## u64) ## u128) << 64)
    if u_hi > v_hi || (u_hi == v_hi && u_lo >= v_lo)
      bw = 0 ## u128
      if u_lo < v_lo
        bw = 1
      u_lo = u_lo - v_lo
      u_hi = u_hi - v_hi - bw
      if u_hi > v_hi || (u_hi == v_hi && u_lo >= v_lo)
        return __bgmp_jacobi_odd_large(ap, alen, np, nlen)
    if alen < 0 && (u_lo | u_hi) != (0 ## u128)
      bw2 = 0 ## u128
      if v_lo < u_lo
        bw2 = 1
      u_lo = v_lo - u_lo
      u_hi = v_hi - u_hi - bw2
    return __bgmp_jacobi_u256_odd((u_lo ## u64) ## i64, ((u_lo >> 64) ## u64) ## i64, (u_hi ## u64) ## i64, ((u_hi >> 64) ## u64) ## i64, (v_lo ## u64) ## i64, ((v_lo >> 64) ## u64) ## i64, (v_hi ## u64) ## i64, ((v_hi >> 64) ## u64) ## i64, 0)
  __bgmp_jacobi_odd_large(ap, alen, np, nlen)

-> __bgmp_jacobi_c(a, n) (i64 i64) i64
  Tungsten.export!("bigint_jacobi_c", "i32(i64,i64)")
  if __bgmp_both_pos_bigints?(a, n) != 0
    ba = __bdiv_as_bigint(a)
    bn = __bdiv_as_bigint(n)
    nlen = raw_load_i32(bn, 4)
    alen = raw_load_i32(ba, 4)
    if nlen > 0 && (raw_load_u64(bn, 16) & 1) != 0
      if nlen == 1 && alen == 1
        return __bgmp_jacobi_u64_odd_sign(raw_load_u64(ba, 16), raw_load_u64(bn, 16), 0)
      return __bgmp_jacobi_odd_limbs(ba + 16, alen, bn + 16, nlen)
  sc = raw_malloc(32)
  np = (ccall_nobox("w_rt_integer_limbs", n ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  nlen = raw_load_i32(sc, 16)
  if nlen <= 0 || (raw_load_u64(np, 0) & 1) == 0
    raw_free(sc)
    __alg_die_as("DomainError", "jacobi requires positive odd modulus")
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, (sc + 8) ## i64, (sc + 20) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 20)
  res = __bgmp_jacobi_odd_limbs(ap, alen, np, nlen)
  raw_free(sc)
  res

-> __bgmp_jacobi(a, n) (i64 i64) i64
  Tungsten.export!("w_bigint_jacobi")
  __rt_box_int(__bgmp_jacobi_c(a, n))

-> __bgmp_kronecker_c(a, b) (i64 i64) i64
  Tungsten.export!("bigint_kronecker_c", "i32(i64,i64)")
  if __bgmp_both_pos_bigints?(a, b) != 0
    ba = __bdiv_as_bigint(a)
    bb = __bdiv_as_bigint(b)
    alen = raw_load_i32(ba, 4)
    blen = raw_load_i32(bb, 4)
    if blen > 0 && (raw_load_u64(bb, 16) & 1) != 0
      if blen == 1 && alen == 1
        return __bgmp_jacobi_u64_odd_sign(raw_load_u64(ba, 16), raw_load_u64(bb, 16), 0)
      return __bgmp_jacobi_odd_limbs(ba + 16, alen, bb + 16, blen)
  sc = raw_malloc(40)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0 ## i64
  bp = (ccall_nobox("w_rt_integer_limbs", b ## i64, (sc + 8) ## i64, (sc + 20) ## i64) ## i64) + 0 ## i64
  alen = raw_load_i32(sc, 16)
  blen = raw_load_i32(sc, 20)
  an = alen < 0 ? (0 - alen) : alen
  bn = blen < 0 ? (0 - blen) : blen
  if bn == 0
    res0 = (an == 1 && raw_load_u64(ap, 0) == 1) ? 1 : 0
    raw_free(sc)
    return res0
  result = (blen < 0 && alen < 0) ? -1 : 1
  if (raw_load_u64(bp, 0) & 1) != 0
    res1 = result * __bgmp_jacobi_odd_limbs(ap, alen, bp, bn)
    raw_free(sc)
    return res1
  if an == 0 || (raw_load_u64(ap, 0) & 1) == 0
    raw_free(sc)
    return 0
  zl = 0
  while zl < bn && raw_load_u64(bp, zl * 8) == 0
    zl += 1
  bp += zl * 8
  bn -= zl
  tz = ctz(raw_load_u64(bp, 0))
  if (tz & 1) != 0
    a8 = raw_load_u64(ap, 0) & 7
    if a8 == 3 || a8 == 5
      result = 0 - result
  if tz == 0
    res2 = result * __bgmp_jacobi_odd_limbs(ap, alen, bp, bn)
    raw_free(sc)
    return res2
  if bn == 1
    raw_store_u64(sc, 24, __rt_lshr64(raw_load_u64(bp, 0), tz))
    res3 = result * __bgmp_jacobi_odd_limbs(ap, alen, sc + 24, 1)
    raw_free(sc)
    return res3
  b_odd = raw_malloc(bn * 8)
  i = 0
  while i < bn - 1
    raw_store_u64(b_odd, i * 8, __rt_lshr64(raw_load_u64(bp, i * 8), tz) | (raw_load_u64(bp, (i + 1) * 8) << (64 - tz)))
    i += 1
  btop = __rt_lshr64(raw_load_u64(bp, (bn - 1) * 8), tz)
  raw_store_u64(b_odd, (bn - 1) * 8, btop)
  if btop == 0
    bn -= 1
  jac = __bgmp_jacobi_odd_limbs(ap, alen, b_odd, bn)
  raw_free(b_odd)
  raw_free(sc)
  result * jac

-> __bgmp_kronecker(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_kronecker")
  __rt_box_int(__bgmp_kronecker_c(a, b))

# ---- Prime Stepping & Factor Removal ----

-> __bgmp_nextprime(a) (i64) i64
  Tungsten.export!("w_bigint_nextprime")
  if __bgmp_compare(a, __rt_box_int(2)) < 0
    return __rt_box_int(2)
  sc = raw_malloc(24)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  w0 = alen == 1 ? raw_load_u64(ap, 0) : 0
  raw_free(sc)
  if alen == 1 && w0 == 2
    return __rt_box_int(3)
  if alen == 1 && __rt_ult64(w0, -4097) != 0
    cand = (w0 + 1) | 1
    while __nt_prime_test_u64(cand) == 0
      cand += 2
    return (ccall_nobox("w_u64", cand ## i64) ## i64) + 0
  cand_wv = __bgmp_add_any(a, __rt_box_int(1))
  if (__bgmp_integer_low_i64(cand_wv) & 1) == 0
    cand_wv = __bgmp_add_any(cand_wv, __rt_box_int(1))
  while __nt_bigint_prime_q(cand_wv) != 2
    cand_wv = __bgmp_add_any(cand_wv, __rt_box_int(2))
  cand_wv

-> __bgmp_prevprime(a) (i64) i64
  Tungsten.export!("w_bigint_prevprime")
  if __bgmp_compare(a, __rt_box_int(2)) <= 0
    __alg_die_as("DomainError", "prevprime requires argument > 2")
  sc = raw_malloc(24)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  w0 = alen == 1 ? raw_load_u64(ap, 0) : 0
  raw_free(sc)
  if alen == 1
    if w0 == 3
      return __rt_box_int(2)
    cand = (w0 - 1) | 1
    if __rt_ult64(cand, w0) == 0
      cand -= 2
    while __rt_ule64(3, cand) != 0 && __nt_prime_test_u64(cand) == 0
      cand -= 2
    return (ccall_nobox("w_u64", cand ## i64) ## i64) + 0
  cand_wv = __bgmp_sub_any(a, __rt_box_int(1))
  if (__bgmp_integer_low_i64(cand_wv) & 1) == 0
    cand_wv = __bgmp_sub_any(cand_wv, __rt_box_int(1))
  while __nt_bigint_prime_q(cand_wv) != 2
    cand_wv = __bgmp_sub_any(cand_wv, __rt_box_int(2))
  cand_wv

-> __bgmp_remove(a, f) (i64 i64) i64
  Tungsten.export!("w_bigint_remove")
  sc = raw_malloc(24)
  fp = (ccall_nobox("w_rt_integer_limbs", f ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  flen = raw_load_i32(sc, 16)
  fn_abs = flen < 0 ? (0 - flen) : flen
  f0 = fn_abs == 1 ? raw_load_u64(fp, 0) : 0
  raw_free(sc)
  if fn_abs == 0 || (fn_abs == 1 && __rt_ule64(f0, 1) != 0)
    __alg_die_as("DomainError", "remove_factor requires |factor| > 1")
  if __bgmp_val_sign(a) == 0
    return __bgmp_pair_array(__rt_box_int(0), __rt_box_int(0))
  if flen == 1 && f0 == 2
    tz = __bgmp_trailing_zeros_c(a)
    if tz == 0
      return __bgmp_pair_array(a, __rt_box_int(0))
    sign_a = __bgmp_val_sign(a)
    abs_a = sign_a < 0 ? __bgmp_neg(a) : a
    shifted = __bgmp_shr(abs_a, __bgmp_from_i64(tz))
    if sign_a < 0
      shifted = __bgmp_neg(shifted)
    return __bgmp_pair_array(shifted, __bgmp_from_i64(tz))
  cur = a
  mult = 0
  while __bgmp_divisible_p_c(cur, f) != 0
    cur = __bgmp_divexact(cur, f)
    mult += 1
  __bgmp_pair_array(cur, __bgmp_from_i64(mult))

# ---- Combinatorics & Recurrence Sequences ----

-> __bgmp_prod_u64_slice(vals, lo, hi) (i64 i64 i64) i64
  count = hi - lo
  if count <= 0
    return __rt_box_int(1)
  if count <= 16
    acc = 1 ## u128
    max_u128 = (0 ## u128) - (1 ## u128) ## u128
    vu = 0 ## u128
    prod = 0
    i = lo
    while i < hi
      v = raw_load_u64(vals, i * 8)
      vu = (v ## u64) ## u128
      if acc <= (max_u128 / vu)
        acc = acc * vu
      else
        chunk = __bgmp_from_u128_lh((acc ## u64) ## i64, ((acc >> 64) ## u64) ## i64)
        prod = prod == 0 ? chunk : __bgmp_mul_any(prod, chunk)
        acc = vu
      i += 1
    tail = __bgmp_from_u128_lh((acc ## u64) ## i64, ((acc >> 64) ## u64) ## i64)
    return prod == 0 ? tail : __bgmp_mul_any(prod, tail)
  mid = lo + (count >> 1)
  left = __bgmp_prod_u64_slice(vals, lo, mid)
  right = __bgmp_prod_u64_slice(vals, mid, hi)
  __bgmp_mul_any(left, right)

-> __bgmp_prod_step_rec(start, step, count) (i64 i64 i64) i64
  if count <= 0
    return __rt_box_int(1)
  if count <= 16
    acc = 1 ## u128
    max_u128 = (0 ## u128) - (1 ## u128) ## u128
    cu = 0 ## u128
    prod = 0
    cur = start
    i = 0
    while i < count
      cu = (cur ## u64) ## u128
      if acc <= (max_u128 / cu)
        acc = acc * cu
      else
        chunk = __bgmp_from_u128_lh((acc ## u64) ## i64, ((acc >> 64) ## u64) ## i64)
        prod = prod == 0 ? chunk : __bgmp_mul_any(prod, chunk)
        acc = cu
      cur += step
      i += 1
    tail = __bgmp_from_u128_lh((acc ## u64) ## i64, ((acc >> 64) ## u64) ## i64)
    return prod == 0 ? tail : __bgmp_mul_any(prod, tail)
  half = count >> 1
  left = __bgmp_prod_step_rec(start, step, half)
  right = __bgmp_prod_step_rec(start + half * step, step, count - half)
  __bgmp_mul_any(left, right)

-> __bgmp_fac_ui(n_val) (i64) i64
  Tungsten.export!("w_bigint_fac_ui")
  n = __bgmp_arg_i64(n_val)
  if n < 0
    __alg_die_as("DomainError", "factorial of negative number")
  if n <= 1
    return __rt_box_int(1)
  if n <= 20
    acc = 1
    i = 2
    while i <= n
      acc = acc * i
      i += 1
    return (ccall_nobox("w_u64", acc ## i64) ## i64) + 0
  __bgmp_prod_step_rec(2, 1, n - 1)

-> __bgmp_2fac_ui(n_val) (i64) i64
  Tungsten.export!("w_bigint_2fac_ui")
  n = __bgmp_arg_i64(n_val)
  if n < -1
    __alg_die_as("DomainError", "double_factorial of negative number < -1")
  if n <= 1
    return __rt_box_int(1)
  if (n & 1) == 0
    k = n >> 1
    return __bgmp_shl(__bgmp_fac_ui(__bgmp_from_i64(k)), __bgmp_from_i64(k))
  __bgmp_prod_step_rec(3, 2, (n - 1) >> 1)

-> __bgmp_mfac_uiui(n_val, m_val) (i64 i64) i64
  Tungsten.export!("w_bigint_mfac_uiui")
  n = __bgmp_arg_i64(n_val)
  m = __bgmp_arg_i64(m_val)
  if n < 0
    __alg_die_as("DomainError", "multifactorial of negative number")
  if m <= 0
    __alg_die_as("DomainError", "multifactorial step must be positive")
  if n <= 1
    return __rt_box_int(1)
  if m == 1
    return __bgmp_fac_ui(__bgmp_from_i64(n))
  if m == 2
    return __bgmp_2fac_ui(__bgmp_from_i64(n))
  rem = n % m
  first = rem == 0 ? m : rem
  if first == 1
    first += m
  if first > n
    return __rt_box_int(1)
  count = __rt_udiv64(n - first, m) + 1
  __bgmp_prod_step_rec(first, m, count)

-> __bgmp_primorial_ui(n_val) (i64) i64
  Tungsten.export!("w_bigint_primorial_ui")
  n = __bgmp_arg_i64(n_val)
  if n < 0
    __alg_die_as("DomainError", "primorial of negative number")
  if n < 2
    return __rt_box_int(1)
  if n == 2
    return __rt_box_int(2)
  odd_cnt = (n - 1) >> 1
  sieve = raw_calloc(odd_cnt, 1)
  if sieve == 0
    __alg_die("primorial: out of memory")
  i = 0
  while (2 * i + 3) * (2 * i + 3) <= n
    if raw_load_u8(sieve, i) == 0
      p = 2 * i + 3
      j = (p * p - 3) >> 1
      while j < odd_cnt
        raw_store_u8(sieve, j, 1)
        j += p
    i += 1
  primes = raw_malloc((odd_cnt + 1) * 8)
  if primes == 0
    raw_free(sieve)
    __alg_die("primorial: out of memory")
  np = 1
  raw_store_u64(primes, 0, 2)
  i = 0
  while i < odd_cnt
    if raw_load_u8(sieve, i) == 0
      raw_store_u64(primes, np * 8, 2 * i + 3)
      np += 1
    i += 1
  raw_free(sieve)
  res = __bgmp_prod_u64_slice(primes, 0, np)
  raw_free(primes)
  res

-> __bgmp_bin_ui(n_in, k_in) (i64 i64) i64
  Tungsten.export!("w_bigint_bin_ui")
  k = __bgmp_arg_i64(k_in)
  n_val = __bgmp_is_integer_any?(n_in) != 0 ? n_in : __bgmp_from_i64(n_in)
  k_val = __bgmp_is_integer_any?(k_in) != 0 ? k_in : __bgmp_from_i64(k)
  if k < 0
    return __rt_box_int(0)
  if k == 0
    return __rt_box_int(1)
  if k == 1
    return n_val
  if __rt_is_int?(n_val) != 0
    n = __rt_unbox_int(n_val)
    if n >= 0
      if k > n
        return __rt_box_int(0)
      if k > n - k
        k = n - k
      if k == 0
        return __rt_box_int(1)
      if k == 1
        return __bgmp_from_i64(n)
      num = __bgmp_prod_step_rec(n - k + 1, 1, k)
      den = __bgmp_fac_ui(__bgmp_from_i64(k))
      return __bgmp_divexact(num, den)
  if __bgmp_val_sign(n_val) >= 0 && __bgmp_compare(k_val, n_val) > 0
    return __rt_box_int(0)
  num = __rt_box_int(1)
  i = 0
  while i < k
    num = __bgmp_mul_any(num, __bgmp_sub_any(n_val, __bgmp_from_i64(i)))
    i += 1
  den = __bgmp_fac_ui(__bgmp_from_i64(k))
  __bgmp_divexact(num, den)

-> __bgmp_fib_tab(idx) (i64) i64
  raw_load_u64(__bi_state(0), 576 + idx * 8)

-> __bgmp_fib_pair_ui(n, fn_slot, fnp1_slot) (i64 i64 i64) i64
  if n <= 92
    raw_store_u64(fn_slot, 0, (ccall_nobox("w_u64", __bgmp_fib_tab(n) ## i64) ## i64) + 0)
    raw_store_u64(fnp1_slot, 0, (ccall_nobox("w_u64", __bgmp_fib_tab(n + 1) ## i64) ## i64) + 0)
    return 0
  s = 0
  while (n >> s) > 92
    s += 1
  top_n = n >> s
  a = (ccall_nobox("w_u64", __bgmp_fib_tab(top_n) ## i64) ## i64) + 0
  b = (ccall_nobox("w_u64", __bgmp_fib_tab(top_n + 1) ## i64) ## i64) + 0
  i = s - 1
  while i >= 0
    two_b = __bgmp_shl(b, __rt_box_int(1))
    c = __bgmp_mul_any(a, __bgmp_sub_any(two_b, a))
    d = __bgmp_add_any(__bgmp_mul_any(a, a), __bgmp_mul_any(b, b))
    if ((n >> i) & 1) != 0
      a = d
      b = __bgmp_add_any(c, d)
    else
      a = c
      b = d
    i -= 1
  raw_store_u64(fn_slot, 0, a)
  raw_store_u64(fnp1_slot, 0, b)
  0

-> __bgmp_fib_ui(n_val) (i64) i64
  Tungsten.export!("w_bigint_fib_ui")
  n = __bgmp_arg_i64(n_val)
  if n < 0
    __alg_die_as("DomainError", "fib of negative index")
  if n <= 93
    return (ccall_nobox("w_u64", __bgmp_fib_tab(n) ## i64) ## i64) + 0
  sc = __bi_tls(0) + 15728
  __bgmp_fib_pair_ui(n, sc, sc + 8)
  raw_load_u64(sc, 0)

-> __bgmp_fib2_ui(n_val) (i64) i64
  Tungsten.export!("w_bigint_fib2_ui")
  n = __bgmp_arg_i64(n_val)
  if n < 0
    __alg_die_as("DomainError", "fib2 of negative index")
  if n == 0
    return __bgmp_pair_array(__rt_box_int(0), __rt_box_int(1))
  if n <= 93
    return __bgmp_pair_array((ccall_nobox("w_u64", __bgmp_fib_tab(n) ## i64) ## i64) + 0, (ccall_nobox("w_u64", __bgmp_fib_tab(n - 1) ## i64) ## i64) + 0)
  sc = raw_malloc(16)
  __bgmp_fib_pair_ui(n, sc, sc + 8)
  fn_v = raw_load_u64(sc, 0)
  fnp1_v = raw_load_u64(sc, 8)
  raw_free(sc)
  __bgmp_pair_array(fn_v, __bgmp_sub_any(fnp1_v, fn_v))

-> __bgmp_lucnum_ui(n_val) (i64) i64
  Tungsten.export!("w_bigint_lucnum_ui")
  n = __bgmp_arg_i64(n_val)
  if n < 0
    __alg_die_as("DomainError", "lucas of negative index")
  if n == 0
    return __rt_box_int(2)
  if n <= 92
    return (ccall_nobox("w_u64", (__bgmp_fib_tab(n + 1) + __bgmp_fib_tab(n - 1)) ## i64) ## i64) + 0
  sc = raw_malloc(16)
  __bgmp_fib_pair_ui(n, sc, sc + 8)
  fn_v = raw_load_u64(sc, 0)
  fnp1_v = raw_load_u64(sc, 8)
  raw_free(sc)
  __bgmp_sub_any(__bgmp_shl(fnp1_v, __rt_box_int(1)), fn_v)

-> __bgmp_lucnum2_ui(n_val) (i64) i64
  Tungsten.export!("w_bigint_lucnum2_ui")
  n = __bgmp_arg_i64(n_val)
  if n < 0
    __alg_die_as("DomainError", "lucas2 of negative index")
  if n == 0
    return __bgmp_pair_array(__rt_box_int(2), __rt_box_int(-1))
  if n == 1
    return __bgmp_pair_array(__rt_box_int(1), __rt_box_int(2))
  if n <= 92
    return __bgmp_pair_array((ccall_nobox("w_u64", (__bgmp_fib_tab(n + 1) + __bgmp_fib_tab(n - 1)) ## i64) ## i64) + 0, (ccall_nobox("w_u64", (__bgmp_fib_tab(n) + __bgmp_fib_tab(n - 2)) ## i64) ## i64) + 0)
  sc = raw_malloc(16)
  __bgmp_fib_pair_ui(n, sc, sc + 8)
  fn_v = raw_load_u64(sc, 0)
  fnp1_v = raw_load_u64(sc, 8)
  raw_free(sc)
  ln = __bgmp_sub_any(__bgmp_shl(fnp1_v, __rt_box_int(1)), fn_v)
  three_fn = __bgmp_add_any(__bgmp_shl(fn_v, __rt_box_int(1)), fn_v)
  lnm1 = __bgmp_sub_any(three_fn, fnp1_v)
  __bgmp_pair_array(ln, lnm1)

# ---- Bitwise NOT, Popcount, Hamdist, Scan, & Bit Mutation ----

-> __bgmp_not_any(a) (i64) i64
  if __bgmp_is_pos_bigint?(a) != 0
    ba = __bdiv_as_bigint(a)
    n = raw_load_i32(ba, 4)
    if n >= 1
      r = (ccall_nobox("w_rt_bigint_alloc_raw_hot", (n + 1) ## i64) ## i64) + 0
      # ~a = -(a + 1). Only a prefix of all-ones words can carry.
      cy = 1
      i = 0
      while cy != 0 && i < n
        s = raw_load_u64(ba + 16, i * 8) + 1
        raw_store_u64(r + 16, i * 8, s)
        cy = s == 0 ? 1 : 0
        i += 1
      if i < n
        raw_memcpy(r + 16 + i * 8, ba + 16 + i * 8, (n - i) * 8)
      osz = n
      if cy != 0
        raw_store_u64(r + 16, n * 8, 1)
        osz = n + 1
      raw_store_u32(r, 4, 0 - osz)
      return __bdiv_box_bigint(r)
  if __rt_is_int?(a) != 0
    return __rt_box_int(__rt_unbox_int(a) ^ -1)
  __bgmp_sub_any(__rt_box_int(-1), a)

-> __bgmp_not(a) (i64) i64
  Tungsten.export!("w_bigint_not")
  __bgmp_not_any(a)

on arm64
  # Eight limbs per group. A null second input selects popcount, otherwise
  # count bits in the XOR. Each group contributes at most 4 * 16 to each
  # halfword after the four streams merge. Limit each reduction to 1023
  # groups so even an all-ones input fits (65472). UADDLV widens to u32.
  fn __bgmp_count_groups(ap, bp, groups) (i64 i64 i64) i64
    asm <<~ASM
      eor.16b v4, v4, v4
      eor.16b v5, v5, v5
      eor.16b v6, v6, v6
      eor.16b v7, v7, v7
    1:
      ldp q0, q1, [x0], #64
      ldp q2, q3, [x0, #-32]
      cbz x1, 2f
      ldp q16, q17, [x1], #64
      ldp q18, q19, [x1, #-32]
      eor.16b v0, v0, v16
      eor.16b v1, v1, v17
      eor.16b v2, v2, v18
      eor.16b v3, v3, v19
    2:
      cnt.16b v0, v0
      cnt.16b v1, v1
      cnt.16b v2, v2
      cnt.16b v3, v3
      uadalp.8h v4, v0
      uadalp.8h v5, v1
      uadalp.8h v6, v2
      uadalp.8h v7, v3
      subs x2, x2, #1
      b.ne 1b
      add.8h v4, v4, v5
      add.8h v6, v6, v7
      add.8h v4, v4, v6
      uaddlv.8h s0, v4
      fmov w0, s0
      ret
    ASM

-> __bgmp_count_limbs(ap, bp, n) (i64 i64 i64) i64
  total = 0 ## i64
  i = 0 ## i64
  on arm64
    while n - i >= 8
      groups = (n - i) >> 3 ## i64
      if groups > 1023
        groups = 1023
      offset = i * 8 ## i64
      chunk = __bgmp_count_groups(ap + offset, (bp == 0 ? 0 : bp + offset) ## i64, groups) ## i64
      total += chunk
      i += groups * 8
  while i < n
    v = raw_load_u64(ap, i * 8)
    if bp != 0
      v = v ^ raw_load_u64(bp, i * 8)
    total += popcount(v)
    i += 1
  total

-> __bgmp_popcount_c(a) (i64) i64
  if __rt_is_bigint?(a) != 0
    ba = __bdiv_as_bigint(a)
    sz = __bdiv_view_size(a)
    an = sz < 0 ? (0 - sz) : sz
    ap = ba + 16
    if an == 1
      return popcount(raw_load_u64(ap, 0))
    if an == 4
      return popcount(raw_load_u64(ap, 0)) + popcount(raw_load_u64(ap, 8)) + popcount(raw_load_u64(ap, 16)) + popcount(raw_load_u64(ap, 24))
    return __bgmp_count_limbs(ap, 0, an)
  if __rt_is_int?(a) != 0
    v = __rt_unbox_int(a)
    return popcount(v < 0 ? (0 - v) : v)
  0

-> __bgmp_popcount(a) (i64) i64
  Tungsten.export!("w_bigint_popcount")
  __rt_box_int(__bgmp_popcount_c(a))

-> __bgmp_distance(ap, bp, alen, blen) (i64 i64 i64 i64) i64
  min_n = alen < blen ? alen : blen ## i64
  dist = __bgmp_count_limbs(ap, bp, min_n) ## i64
  if alen > min_n
    dist += __bgmp_count_limbs(ap + min_n * 8, 0, alen - min_n)
  if blen > min_n
    dist += __bgmp_count_limbs(bp + min_n * 8, 0, blen - min_n)
  dist

-> __bgmp_hamdist_c(a, b) (i64 i64) i64
  if __bgmp_both_pos_bigints?(a, b) != 0
    ba = __bdiv_as_bigint(a)
    bb = __bdiv_as_bigint(b)
    alen = raw_load_i32(ba, 4) ## i64
    blen = raw_load_i32(bb, 4) ## i64
    if alen > 0 && blen > 0
      ap = ba + 16
      bp = bb + 16
      if alen == blen
        if alen == 1
          return popcount(raw_load_u64(ap, 0) ^ raw_load_u64(bp, 0))
        if alen == 4
          return popcount(raw_load_u64(ap, 0) ^ raw_load_u64(bp, 0)) + popcount(raw_load_u64(ap, 8) ^ raw_load_u64(bp, 8)) + popcount(raw_load_u64(ap, 16) ^ raw_load_u64(bp, 16)) + popcount(raw_load_u64(ap, 24) ^ raw_load_u64(bp, 24))
        if alen == 2
          return popcount(raw_load_u64(ap, 0) ^ raw_load_u64(bp, 0)) + popcount(raw_load_u64(ap, 8) ^ raw_load_u64(bp, 8))
        return __bgmp_count_limbs(ap, bp, alen)
      return __bgmp_distance(ap, bp, alen, blen)
  __bgmp_hamdist_general(a, b)

-> __bgmp_hamdist_general(a, b) (i64 i64) i64
  Tungsten.noinline!
  sc = stack_alloc(32)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  bp = (ccall_nobox("w_rt_integer_limbs", b ## i64, (sc + 8) ## i64, (sc + 20) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16) ## i64
  blen = raw_load_i32(sc, 20) ## i64
  if (alen < 0) != (blen < 0)
    return -1
  if alen < 0 && blen < 0
    xr = (ccall_nobox("w_bigint_xor_c", a ## i64, b ## i64) ## i64) + 0
    res = __bgmp_popcount_c(xr) ## i64
    __bgmp_temp_release(xr, a, b)
    return res
  __bgmp_distance(ap, bp, alen, blen)

-> __bgmp_hamdist(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_hamdist")
  __rt_box_int(__bgmp_hamdist_c(a, b))

-> __bgmp_scan1_cold(a, start_in) (i64 i64) i64
  start = start_in < 0 ? 0 : start_in
  sc = stack_alloc(24)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  if alen == 0
    return -1
  idx = start >> 6
  bit = start & 63
  if alen < 0
    an = 0 - alen
    if idx >= an
      return start
    zl = 0
    while zl < an && raw_load_u64(ap, zl * 8) == 0
      zl += 1
    if idx < zl
      idx = zl
      bit = 0
    while idx < an
      w = idx == zl ? (0 - raw_load_u64(ap, zl * 8)) : (raw_load_u64(ap, idx * 8) ^ -1)
      masked = w & (-1 << bit)
      if masked != 0
        return (idx << 6) + ctz(masked)
      idx += 1
      bit = 0
    return an << 6
  if idx >= alen
    return -1
  masked = raw_load_u64(ap, idx * 8) & (-1 << bit)
  if masked != 0
    return (idx << 6) + ctz(masked)
  idx += 1
  while idx < alen
    wi = raw_load_u64(ap, idx * 8)
    if wi != 0
      return (idx << 6) + ctz(wi)
    idx += 1
  -1

-> __bgmp_scan0_cold(a, start_in) (i64 i64) i64
  start = start_in < 0 ? 0 : start_in
  sc = stack_alloc(24)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  if alen == 0
    return start
  idx = start >> 6
  bit = start & 63
  if alen < 0
    an = 0 - alen
    if idx >= an
      return -1
    zl = 0
    while zl < an && raw_load_u64(ap, zl * 8) == 0
      zl += 1
    if idx < zl
      return start
    while idx < an
      w = idx == zl ? (raw_load_u64(ap, zl * 8) - 1) : raw_load_u64(ap, idx * 8)
      masked = w & (-1 << bit)
      if masked != 0
        return (idx << 6) + ctz(masked)
      idx += 1
      bit = 0
    return -1
  if idx >= alen
    return start
  inv = (raw_load_u64(ap, idx * 8) ^ -1) & (-1 << bit)
  if inv != 0
    return (idx << 6) + ctz(inv)
  idx += 1
  while idx < alen
    inv_i = raw_load_u64(ap, idx * 8) ^ -1
    if inv_i != 0
      return (idx << 6) + ctz(inv_i)
    idx += 1
  alen << 6

-> __bgmp_scan1(a, start_val) (i64 i64) i64
  Tungsten.export!("w_bigint_scan1")
  start = __rt_is_int?(start_val) != 0 ? __rt_unbox_int(start_val) : __bgmp_arg_i64(start_val)
  if __bgmp_is_pos_bigint?(a) != 0 && start >= 0
    ba = __bdiv_as_bigint(a)
    ap = ba + 16
    if start == 0
      w0 = raw_load_u64(ap, 0)
      if w0 != 0
        return __rt_box_int(ctz(w0))
    alen = raw_load_i32(ba, 4)
    if alen > 0
      idx = start >> 6
      if idx >= alen
        return __rt_box_int(-1)
      masked = raw_load_u64(ap, idx * 8) & (-1 << (start & 63))
      if masked != 0
        return __rt_box_int((idx << 6) + ctz(masked))
      idx += 1
      while idx < alen
        wi = raw_load_u64(ap, idx * 8)
        if wi != 0
          return __rt_box_int((idx << 6) + ctz(wi))
        idx += 1
      return __rt_box_int(-1)
  __rt_box_int(__bgmp_scan1_cold(a, start))

-> __bgmp_scan0(a, start_val) (i64 i64) i64
  Tungsten.export!("w_bigint_scan0")
  start = __rt_is_int?(start_val) != 0 ? __rt_unbox_int(start_val) : __bgmp_arg_i64(start_val)
  if __bgmp_is_pos_bigint?(a) != 0 && start >= 0
    ba = __bdiv_as_bigint(a)
    alen = raw_load_i32(ba, 4)
    if alen > 0
      ap = ba + 16
      if start == 0
        inv0 = raw_load_u64(ap, 0) ^ -1
        if inv0 != 0
          return __rt_box_int(ctz(inv0))
      idx = start >> 6
      if idx >= alen
        return __rt_box_int(start)
      inv = (raw_load_u64(ap, idx * 8) ^ -1) & (-1 << (start & 63))
      if inv != 0
        return __rt_box_int((idx << 6) + ctz(inv))
      idx += 1
      while idx < alen
        inv_i = raw_load_u64(ap, idx * 8) ^ -1
        if inv_i != 0
          return __rt_box_int((idx << 6) + ctz(inv_i))
        idx += 1
      return __rt_box_int(alen << 6)
  __rt_box_int(__bgmp_scan0_cold(a, start))

-> __bgmp_test_bit_c(a, idx) (i64 i64) i64
  if idx < 0
    return 0
  if __rt_is_bigint?(a) != 0
    ba = __bdiv_as_bigint(a)
    alen = __bdiv_view_size(a)
    w = idx >> 6
    bit = idx & 63
    if alen >= 0
      return w < alen ? (__rt_lshr64(raw_load_u64(ba + 16, w * 8), bit) & 1) : 0
    an = 0 - alen
    if w >= an
      return 1
    zl = 0
    while zl < an && raw_load_u64(ba + 16, zl * 8) == 0
      zl += 1
    if w < zl
      return 0
    tc_limb = w == zl ? (0 - raw_load_u64(ba + 16, w * 8)) : (raw_load_u64(ba + 16, w * 8) ^ -1)
    return __rt_lshr64(tc_limb, bit) & 1
  if __rt_is_int?(a) != 0
    av = __rt_unbox_int(a)
    if idx >= 63
      return av < 0 ? 1 : 0
    return (av >> idx) & 1
  0

-> __bgmp_tstbit(a, idx_val) (i64 i64) i64
  Tungsten.export!("w_bigint_tstbit")
  idx = __rt_is_int?(idx_val) != 0 ? __rt_unbox_int(idx_val) : __bgmp_arg_i64(idx_val)
  __rt_box_int(__bgmp_test_bit_c(a, idx))

-> __bgmp_bit_set_p(a, idx_val) (i64 i64) i64
  Tungsten.export!("w_bigint_bit_set_p")
  idx = __rt_is_int?(idx_val) != 0 ? __rt_unbox_int(idx_val) : __bgmp_arg_i64(idx_val)
  __bgmp_test_bit_c(a, idx) != 0 ? 2 : 1

-> __bgmp_clrbit_pos_mag(a, idx) (i64 i64) i64
  if __rt_is_int?(a) != 0 && idx < 46
    return __rt_box_int(__rt_unbox_int(a) & (((1 ## i64) << idx) ^ -1))
  if __bgmp_test_bit_c(a, idx) == 0
    return __bgmp_share_val(a)
  sc = stack_alloc(24)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  w = idx >> 6
  bit = idx & 63
  res = (ccall_nobox("w_rt_bigint_alloc_raw_hot", alen ## i64) ## i64) + 0
  raw_memcpy(res + 16, ap, alen * 8)
  raw_store_u64(res + 16, w * 8, raw_load_u64(res + 16, w * 8) & (((1 ## i64) << bit) ^ -1))
  sz = alen
  while sz > 0 && raw_load_u64(res + 16, (sz - 1) * 8) == 0
    sz -= 1
  raw_store_u32(res, 4, sz)
  (ccall_nobox("w_rt_bigint_normalize", res ## i64) ## i64) + 0

-> __bgmp_setbit_pos_mag(a, idx) (i64 i64) i64
  if __rt_is_int?(a) != 0 && idx < 46
    return __rt_box_int(__rt_unbox_int(a) | ((1 ## i64) << idx))
  if __bgmp_test_bit_c(a, idx) != 0
    return __bgmp_share_val(a)
  sc = stack_alloc(24)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  w = idx >> 6
  bit = idx & 63
  out_n = alen > (w + 1) ? alen : (w + 1)
  res = (ccall_nobox("w_rt_bigint_alloc_raw_hot", out_n ## i64) ## i64) + 0
  if alen > 0
    raw_memcpy(res + 16, ap, alen * 8)
  if out_n > alen
    raw_memset(res + 16 + alen * 8, 0, (out_n - alen) * 8)
  raw_store_u64(res + 16, w * 8, raw_load_u64(res + 16, w * 8) | ((1 ## i64) << bit))
  raw_store_u32(res, 4, out_n)
  (ccall_nobox("w_rt_bigint_normalize", res ## i64) ## i64) + 0

-> __bgmp_setbit_cold(a, idx) (i64 i64) i64
  if idx < 0
    __alg_die_as("DomainError", "bit index must be non-negative")
  if __bgmp_val_sign(a) < 0
    return __bgmp_not_any(__bgmp_clrbit_pos_mag(__bgmp_not_any(a), idx))
  __bgmp_setbit_pos_mag(a, idx)

-> __bgmp_clrbit_cold(a, idx) (i64 i64) i64
  if idx < 0
    __alg_die_as("DomainError", "bit index must be non-negative")
  if __bgmp_val_sign(a) < 0
    return __bgmp_not_any(__bgmp_setbit_pos_mag(__bgmp_not_any(a), idx))
  __bgmp_clrbit_pos_mag(a, idx)

-> __bgmp_setbit(a, idx_val) (i64 i64) i64
  Tungsten.export!("w_bigint_setbit")
  idx = __rt_is_int?(idx_val) != 0 ? __rt_unbox_int(idx_val) : __bgmp_arg_i64(idx_val)
  if idx >= 0 && __bgmp_is_pos_bigint?(a) != 0
    ba = __bdiv_as_bigint(a)
    alen = raw_load_i32(ba, 4)
    w = idx >> 6
    mask = (1 ## i64) << (idx & 63)
    if alen > 0
      if w < alen
        old = raw_load_u64(ba + 16, w * 8) ## i64
        if (old & mask) != 0
          return __bgmp_share_val(a)
        res = (ccall_nobox("w_rt_bigint_alloc_raw_hot", alen ## i64) ## i64) + 0
        raw_memcpy(res + 16, ba + 16, alen * 8)
        raw_store_u64(res + 16, w * 8, old | mask)
        raw_store_u32(res, 4, alen)
        return __bdiv_box_bigint(res)
      out_n = w + 1
      res = (ccall_nobox("w_rt_bigint_alloc_raw_hot", out_n ## i64) ## i64) + 0
      raw_memcpy(res + 16, ba + 16, alen * 8)
      if w > alen
        raw_memset(res + 16 + alen * 8, 0, (w - alen) * 8)
      raw_store_u64(res + 16, w * 8, mask)
      raw_store_u32(res, 4, out_n)
      return __bdiv_box_bigint(res)
  __bgmp_setbit_cold(a, idx)

-> __bgmp_clrbit(a, idx_val) (i64 i64) i64
  Tungsten.export!("w_bigint_clrbit")
  idx = __rt_is_int?(idx_val) != 0 ? __rt_unbox_int(idx_val) : __bgmp_arg_i64(idx_val)
  if idx >= 0 && __bgmp_is_pos_bigint?(a) != 0
    ba = __bdiv_as_bigint(a)
    alen = raw_load_i32(ba, 4)
    w = idx >> 6
    mask = (1 ## i64) << (idx & 63)
    if alen > 0
      if w < alen
        old = raw_load_u64(ba + 16, w * 8) ## i64
        if (old & mask) == 0
          return __bgmp_share_val(a)
        new_w = old & (mask ^ -1)
        if w < alen - 1 || (new_w != 0 && (alen > 1 || __rt_ult64(140737488355327, new_w) != 0))
          res = (ccall_nobox("w_rt_bigint_alloc_raw_hot", alen ## i64) ## i64) + 0
          raw_memcpy(res + 16, ba + 16, alen * 8)
          raw_store_u64(res + 16, w * 8, new_w)
          raw_store_u32(res, 4, alen)
          return __bdiv_box_bigint(res)
        if alen == 1
          return __rt_box_int(new_w)
        sz = alen - 1
        while sz > 0 && raw_load_u64(ba + 16, (sz - 1) * 8) == 0
          sz -= 1
        if sz == 0
          return __rt_box_int(0)
        if sz == 1 && __rt_ule64(raw_load_u64(ba, 16), 140737488355327) != 0
          return __rt_box_int(raw_load_u64(ba, 16))
        res = (ccall_nobox("w_rt_bigint_alloc_raw_hot", sz ## i64) ## i64) + 0
        raw_memcpy(res + 16, ba + 16, sz * 8)
        raw_store_u32(res, 4, sz)
        return __bdiv_box_bigint(res)
      return __bgmp_share_val(a)
  __bgmp_clrbit_cold(a, idx)

-> __bgmp_combit(a, idx_val) (i64 i64) i64
  Tungsten.export!("w_bigint_combit")
  idx = __rt_is_int?(idx_val) != 0 ? __rt_unbox_int(idx_val) : __bgmp_arg_i64(idx_val)
  if idx < 0
    __alg_die_as("DomainError", "bit index must be non-negative")
  if __bgmp_is_pos_bigint?(a) != 0
    ba = __bdiv_as_bigint(a)
    alen = raw_load_i32(ba, 4)
    w = idx >> 6
    mask = (1 ## i64) << (idx & 63)
    if alen > 0
      if w < alen
        new_w = raw_load_u64(ba + 16, w * 8) ^ mask
        if w < alen - 1 || (new_w != 0 && (alen > 1 || __rt_ult64(140737488355327, new_w) != 0))
          res = (ccall_nobox("w_rt_bigint_alloc_raw_hot", alen ## i64) ## i64) + 0
          raw_memcpy(res + 16, ba + 16, alen * 8)
          raw_store_u64(res + 16, w * 8, new_w)
          raw_store_u32(res, 4, alen)
          return __bdiv_box_bigint(res)
        if alen == 1
          return __rt_box_int(new_w)
        sz = alen - 1
        while sz > 0 && raw_load_u64(ba + 16, (sz - 1) * 8) == 0
          sz -= 1
        if sz == 0
          return __rt_box_int(0)
        if sz == 1 && __rt_ule64(raw_load_u64(ba, 16), 140737488355327) != 0
          return __rt_box_int(raw_load_u64(ba, 16))
        res = (ccall_nobox("w_rt_bigint_alloc_raw_hot", sz ## i64) ## i64) + 0
        raw_memcpy(res + 16, ba + 16, sz * 8)
        raw_store_u32(res, 4, sz)
        return __bdiv_box_bigint(res)
      out_n = w + 1
      res = (ccall_nobox("w_rt_bigint_alloc_raw_hot", out_n ## i64) ## i64) + 0
      raw_memcpy(res + 16, ba + 16, alen * 8)
      if w > alen
        raw_memset(res + 16 + alen * 8, 0, (w - alen) * 8)
      raw_store_u64(res + 16, w * 8, mask)
      raw_store_u32(res, 4, out_n)
      return __bdiv_box_bigint(res)
  if __rt_is_int?(a) != 0 && idx < 46
    return __rt_box_int(__rt_unbox_int(a) ^ ((1 ## i64) << idx))
  __bgmp_test_bit_c(a, idx) != 0 ? __bgmp_clrbit_cold(a, idx) : __bgmp_setbit_cold(a, idx)

# ---- Absolute Magnitude Comparison & Byte Serialization ----

-> __bgmp_cmpabs_c(a, b) (i64 i64) i64
  if __bgmp_both_any_bigints?(a, b) != 0
    aa = __bdiv_as_bigint(a)
    bb = __bdiv_as_bigint(b)
    as_s = raw_load_i32(aa, 4) ## i64
    bs_s = raw_load_i32(bb, 4) ## i64
    an = as_s < 0 ? (0 - as_s) : as_s ## i64
    bn = bs_s < 0 ? (0 - bs_s) : bs_s ## i64
    if an != bn
      return an > bn ? 1 : -1
    if an == 0 || aa == bb
      return 0
    if an == 1
      av = raw_load_u64(aa, 16) ## i64
      bv = raw_load_u64(bb, 16) ## i64
      return av == bv ? 0 : (__rt_ult64(bv, av) != 0 ? 1 : -1)
    return __rt_sext32(ccall_nobox("w_rt_bigint_compare_mag", (aa + 16) ## i64, (bb + 16) ## i64, an ## i64) ## i64)
  sc = stack_alloc(32)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  bp = (ccall_nobox("w_rt_integer_limbs", b ## i64, (sc + 8) ## i64, (sc + 20) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16) ## i64
  blen = raw_load_i32(sc, 20) ## i64
  an = alen < 0 ? (0 - alen) : alen ## i64
  bn = blen < 0 ? (0 - blen) : blen ## i64
  if an != bn
    return an > bn ? 1 : -1
  an == 0 ? 0 : __rt_sext32(ccall_nobox("w_rt_bigint_compare_mag", ap ## i64, bp ## i64, an ## i64) ## i64)

-> __bgmp_cmpabs(a, b) (i64 i64) i64
  Tungsten.export!("w_bigint_cmpabs")
  __rt_box_int(__bgmp_cmpabs_c(a, b))

-> __bgmp_byte_order_is_little(order_val) (i64) i64
  if order_val == 0
    return 0
  if __rt_is_int?(order_val) != 0
    return __rt_unbox_int(order_val) < 0 ? 1 : 0
  if order_val == wvalue_bits(:little) || order_val == wvalue_bits(:le)
    return 1
  if order_val == wvalue_bits(:big) || order_val == wvalue_bits(:be)
    return 0
  if __bgmp_is_string?(order_val) != 0
    sc = __bi_tls(0) + 15744
    __rt_str_data_into(order_val, sc, sc + 8, sc + 16)
    s = raw_load_u64(sc, 8)
    slen = raw_load_u64(sc, 16)
    if slen == 6 && raw_memcmp(s, __alg_non_sso_data_ptr(wvalue_bits("little")), 6) == 0
      return 1
    if slen == 2 && raw_load_u8(s, 0) == 108 && raw_load_u8(s, 1) == 101
      return 1
  0

-> __bgmp_to_bytes(a, order_val) (i64 i64) i64
  Tungsten.export!("w_bigint_to_bytes")
  sc = raw_malloc(24)
  ap = (ccall_nobox("w_rt_integer_limbs", a ## i64, sc ## i64, (sc + 16) ## i64) ## i64) + 0
  alen = raw_load_i32(sc, 16)
  an = alen < 0 ? (0 - alen) : alen
  if an == 0
    raw_free(sc)
    return (ccall_nobox("w_bytes_new", 0 ## i64) ## i64) + 0
  nbits = (an - 1) * 64 + (64 - clz(raw_load_u64(ap, (an - 1) * 8)))
  nbytes = (nbits + 7) >> 3
  out = (ccall_nobox("w_bytes_new", nbytes ## i64) ## i64) + 0
  dst = raw_load_u64(__arr_as_array(out), 16)
  is_le = __bgmp_byte_order_is_little(order_val)
  i = 0
  if is_le != 0
    while i < nbytes
      b = __rt_lshr64(raw_load_u64(ap, (i >> 3) * 8), (i & 7) << 3) & 255
      raw_store_u8(dst, i, b)
      i += 1
  else
    while i < nbytes
      b = __rt_lshr64(raw_load_u64(ap, (i >> 3) * 8), (i & 7) << 3) & 255
      raw_store_u8(dst, nbytes - 1 - i, b)
      i += 1
  raw_free(sc)
  out

-> __bgmp_is_bytes_wv?(v) (i64) i64
  (__arr_is_array(v) != 0 && raw_load_u8(__arr_as_array(v), 1) == 8) ? 1 : 0

-> __bgmp_from_bytes(bytes, order_val) (i64 i64) i64
  Tungsten.export!("w_bigint_from_bytes")
  sc = __bi_tls(0) + 15776
  src = 0
  allocated = 0
  nbytes = 0
  if __bgmp_is_bytes_wv?(bytes) != 0
    arr = __arr_as_array(bytes)
    src = raw_load_u64(arr, 16) + raw_load_i32(arr, 4)
    nbytes = raw_load_i32(arr, 8)
  elsif __bgmp_is_string?(bytes) != 0
    __rt_str_data_into(bytes, sc, sc + 8, sc + 16)
    src = raw_load_u64(sc, 8)
    nbytes = raw_load_u64(sc, 16)
  elsif __arr_is_array(bytes) != 0
    arr = __arr_as_array(bytes)
    nbytes = raw_load_i32(arr, 8)
    if nbytes > 0
      if raw_load_u8(arr, 1) == 8
        src = raw_load_u64(arr, 16) + raw_load_i32(arr, 4)
      else
        allocated = raw_malloc(nbytes)
        if allocated == 0
          __alg_die("from_bytes: out of memory")
        i = 0
        while i < nbytes
          ev = __arr_get_i64(bytes, i)
          raw_store_u8(allocated, i, __bgmp_arg_i64(ev) & 255)
          i += 1
        src = allocated
  else
    __alg_die("from_bytes: expected ByteArray, Array, or String")
  if nbytes <= 0
    if allocated != 0
      raw_free(allocated)
    return __rt_box_int(0)
  is_le = __bgmp_byte_order_is_little(order_val)
  nlimbs = (nbytes + 7) >> 3
  res = (ccall_nobox("w_rt_bigint_alloc_raw_hot", nlimbs ## i64) ## i64) + 0
  raw_memset(res + 16, 0, nlimbs * 8)
  i = 0
  if is_le != 0
    while i < nbytes
      off = (i >> 3) * 8
      raw_store_u64(res + 16, off, raw_load_u64(res + 16, off) | (raw_load_u8(src, i) << ((i & 7) << 3)))
      i += 1
  else
    while i < nbytes
      b = raw_load_u8(src, nbytes - 1 - i)
      off = (i >> 3) * 8
      raw_store_u64(res + 16, off, raw_load_u64(res + 16, off) | (b << ((i & 7) << 3)))
      i += 1
  if allocated != 0
    raw_free(allocated)
  sz = nlimbs
  while sz > 0 && raw_load_u64(res + 16, (sz - 1) * 8) == 0
    sz -= 1
  raw_store_u32(res, 4, sz)
  (ccall_nobox("w_rt_bigint_normalize", res ## i64) ## i64) + 0
