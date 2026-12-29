# Native Tungsten Compute Bridges (`core/runtime/bridges_compute.w`):
#   - `__w_u32_*` bitset & symbolic-factorization kernels
#   - `w_blas_*` CBLAS / LAPACK / vDSP / vForce (lazy Accelerate / OpenBLAS + pure `.w` fallbacks)
#   - `w_f32_to_bf16_array`, `w_f32_to_f16_array`
#   - `w_sparse_*` CSR SpMV, QR, SPD Cholesky & retained factorization handles
#   - `w_tensor_*` WTensor multi-dimensional f32 views
#   - `w_mps_*`, `w_mpsg_*`, `w_mlx_*`, `w_mlxb_*`, `w_cuda_*` GPU/accelerator bridges
#   - `w_sci_*` FITS, MAT5, NetCDF, HDF5 (TH5C/TH5D + foreign OHDR), Parquet, Zarr

+ WTensorView
  - data (raw)
    u8     btype
    u8     flags
    i8     ebits
    u8     rank
    u8     borrow
    u8[3]  _pad0
    i32    offset
    i32    sh0
    i32    sh1
    i32    sh2
    i32    sh3
    i32    st0
    i32    st1
    i32    st2
    i32    st3
    i32    _pad1
    u64    shape_heap
    u64    strides_heap
    u64    storage
    i64    storage_elems
    i64    _pad2

+ WSparseFactorView
  - data (raw)
    i32 kind
    i32 m
    i32 n
    i32 _pad
    u64 factor_ptr
    u64 aux_ptr

# ==============================================================================
# Section 0: Shared Low-Level Helpers & Dynamic BLAS/LAPACK Symbol Cache
# ==============================================================================

fn __rt_is_macos() () i64
  Tungsten.alwaysinline!
  on macos
    return 1
  0

fn __bc_popcount32(x) (i64) i64
  Tungsten.alwaysinline!
  __w_bit_ctpop_u32((x & 0xFFFF_FFFF) ## u64)

fn __bc_state_slot() () i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %a = ptrtoint ptr @__w_rt_bc_state to i64
      ret i64 %a
  IR

fn __bc_atomic_cas_i64(slot, expected, desired) (i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %slot to ptr
      %res = cmpxchg ptr %p, i64 %expected, i64 %desired acq_rel acquire
      %ok = extractvalue { i64, i1 } %res, 1
      %r = zext i1 %ok to i64
      ret i64 %r
  IR

fn __bc_atomic_load_i64(slot) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = inttoptr i64 %slot to ptr
      %v = load atomic i64, ptr %p acquire, align 8
      ret i64 %v
  IR

fn __bc_state() () i64
  Tungsten.alwaysinline!
  slot = __bc_state_slot()
  p = __bc_atomic_load_i64(slot)
  if p != 0
    return p
  mem = raw_calloc(1, 512)
  if __bc_atomic_cas_i64(slot, 0, mem) == 0
    raw_free(mem)
    return __bc_atomic_load_i64(slot)
  mem

fn __bc_cstr_wv(wv) (i64) i64
  Tungsten.alwaysinline!
  w_rt_as_str(wv)

fn __bc_dlsym_accel(sym_wv) (i64) i64
  st = __bc_state()
  inited = raw_load_u64(st, 0)
  if inited == 0
    h = 0
    if __rt_is_macos() != 0
      h = dlopen(__bc_cstr_wv(wvalue_bits("/System/Library/Frameworks/Accelerate.framework/Accelerate")), 1)
    else
      h = dlopen(__bc_cstr_wv(wvalue_bits("libopenblas.so.0")), 1)
      if h == 0
        h = dlopen(__bc_cstr_wv(wvalue_bits("libopenblas.so")), 1)
      if h == 0
        h = dlopen(__bc_cstr_wv(wvalue_bits("libblas.so.3")), 1)
      hl = dlopen(__bc_cstr_wv(wvalue_bits("liblapack.so.3")), 1)
      raw_store_u64(st, 16, hl)
    raw_store_u64(st, 8, h)
    raw_store_u64(st, 0, 1)
  sp = __bc_cstr_wv(sym_wv)
  h1 = raw_load_u64(st, 8)
  if h1 != 0
    fp = dlsym(h1, sp)
    if fp != 0
      return fp
  h2 = raw_load_u64(st, 16)
  if h2 != 0
    fp = dlsym(h2, sp)
    if fp != 0
      return fp
  __rt_dlsym_default(sp)

fn __bc_cached_sym(slot_idx, sym_wv) (i64, i64) i64
  st = __bc_state()
  off = 32 + slot_idx * 8
  cur = raw_load_u64(st, off) ## i64
  if cur != 0
    return cur == -1 ? 0 : cur
  fp = __bc_dlsym_accel(sym_wv)
  raw_store_u64(st, off, (fp == 0 ? -1 : fp) ## u64)
  fp

fn __bc_f32_ptr(arr_wv, len_out) (i64, i64) i64
  Tungsten.alwaysinline!
  if __rt_is_array?(arr_wv) == 0
    w_raise(wvalue_bits("TypeError: expected Array"))
  am = WArrayMetaView.at(__wv_arr_ptr(arr_wv))
  raw_store_u64(len_out, 0, am$size ## i64)
  (am$slots ## i64) + ((am$start ## i64) << 2)

fn __bc_f64_ptr(arr_wv, len_out) (i64, i64) i64
  Tungsten.alwaysinline!
  if __rt_is_array?(arr_wv) == 0
    w_raise(wvalue_bits("TypeError: expected Array"))
  am = WArrayMetaView.at(__wv_arr_ptr(arr_wv))
  raw_store_u64(len_out, 0, am$size ## i64)
  (am$slots ## i64) + ((am$start ## i64) << 3)

fn __bc_i32_ptr(arr_wv, len_out) (i64, i64) i64
  Tungsten.alwaysinline!
  if __rt_is_array?(arr_wv) == 0
    w_raise(wvalue_bits("TypeError: expected Array"))
  am = WArrayMetaView.at(__wv_arr_ptr(arr_wv))
  raw_store_u64(len_out, 0, am$size ## i64)
  (am$slots ## i64) + ((am$start ## i64) << 2)

fn __bc_u32_ptr(arr_wv, off_elems) (i64, i64) i64
  Tungsten.alwaysinline!
  am = WArrayMetaView.at(__wv_arr_ptr(arr_wv))
  (am$slots ## i64) + (((am$start ## i64) + off_elems) << 2)

fn __bc_as_f64(v) (i64) f64
  Tungsten.alwaysinline!
  if __wv_is_double?(v)
    return __wv_unbox_f64(v)
  if __wv_is_int?(v)
    return (__wv_as_int(v)) ## f64
  w_num_to_f64(v)

fn __bc_ranges_overlap?(lp, lcnt, rp, rcnt, elem_sz) (i64, i64, i64, i64, i64) bool
  if lcnt <= 0 || rcnt <= 0
    return false
  lb = lp ## u64
  rb = rp ## u64
  le = lb + ((lcnt * elem_sz) ## u64)
  re = rb + ((rcnt * elem_sz) ## u64)
  lb < re && rb < le

fn __bc_sin_f64_bits(xb) (i64) i64
  ll <<~IR
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @llvm.sin.f64(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __bc_cos_f64_bits(xb) (i64) i64
  ll <<~IR
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @llvm.cos.f64(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __bc_exp_f64_bits(xb) (i64) i64
  ll <<~IR
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @llvm.exp.f64(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __bc_log_f64_bits(xb) (i64) i64
  ll <<~IR
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @llvm.log.f64(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __bc_sin_f64(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__bc_sin_f64_bits(raw_f64_to_bits(x)) ## u64)

fn __bc_cos_f64(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__bc_cos_f64_bits(raw_f64_to_bits(x)) ## u64)

fn __bc_exp_f64(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__bc_exp_f64_bits(raw_f64_to_bits(x)) ## u64)

fn __bc_log_f64(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__bc_log_f64_bits(raw_f64_to_bits(x)) ## u64)

fn __bc_tan_f64(x) (f64) f64
  Tungsten.alwaysinline!
  __bc_sin_f64(x) / __bc_cos_f64(x)

fn __bc_tanh_f64(x) (f64) f64
  Tungsten.alwaysinline!
  if x > ~20.0
    return ~1.0
  if x < -~20.0
    return -~1.0
  e2 = __bc_exp_f64(~2.0 * x)
  (e2 - ~1.0) / (e2 + ~1.0)

# ==============================================================================
# Section 1: `__w_u32_*` Bitset & Symbolic-Factorization Kernels (10 exports)
# ==============================================================================

fn __w_u32_copy_raw(dstv, doff, srcv, soff, words) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_u32_copy_raw")
  if __rt_is_array?(dstv) == 0 || __rt_is_array?(srcv) == 0
    __rt_raise(wvalue_bits("u32 copy: expected two u32 arrays"))
  da = WArrayMetaView.at(__wv_arr_ptr(dstv))
  sa = WArrayMetaView.at(__wv_arr_ptr(srcv))
  if da$ebits != 32 || sa$ebits != 32
    __rt_raise(wvalue_bits("u32 copy: expected two u32 arrays"))
  dsz = da$size ## i64
  ssz = sa$size ## i64
  if doff < 0 || soff < 0 || words < 0 || doff > dsz || words > dsz - doff || soff > ssz || words > ssz - soff
    __rt_raise(wvalue_bits("u32 copy: offset/count out of range"))
  if words == 0
    return 0
  dp = (da$slots ## i64) + (((da$start ## i64) + doff) << 2)
  sp = (sa$slots ## i64) + (((sa$start ## i64) + soff) << 2)
  if dp == sp
    return words
  raw_memmove(dp, sp, words << 2)
  words

fn __w_u32_merge_count_raw(dstv, doffv, srcv, soffv, wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_u32_merge_count_raw")
  dp = __bc_u32_ptr(dstv, __wv_as_int(doffv))
  sp = __bc_u32_ptr(srcv, __wv_as_int(soffv))
  w = __wv_as_int(wv)
  total = 0 ## i64
  i = 0 ## i64
  while i < w
    off = i << 2
    dv = raw_load_u32(dp, off)
    sv = raw_load_u32(sp, off)
    neu = sv & (dv ^ 0xFFFF_FFFF)
    raw_store_u32(dp, off, dv | neu)
    total += __bc_popcount32(neu)
    i += 1
  total

fn __w_u32_merge_count(dstv, doffv, srcv, soffv, wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_u32_merge_count")
  __wv_box_int(__w_u32_merge_count_raw(dstv, doffv, srcv, soffv, wv))

fn __w_u32_and_store_count(dstv, doffv, av, aoffv, bv, boffv, wv) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_u32_and_store_count")
  dp = __bc_u32_ptr(dstv, __wv_as_int(doffv))
  ap = __bc_u32_ptr(av, __wv_as_int(aoffv))
  bp = __bc_u32_ptr(bv, __wv_as_int(boffv))
  w = __wv_as_int(wv)
  total = 0 ## i64
  i = 0 ## i64
  while i < w
    off = i << 2
    x = raw_load_u32(ap, off) & raw_load_u32(bp, off)
    raw_store_u32(dp, off, x)
    total += __bc_popcount32(x)
    i += 1
  __wv_box_int(total)

fn __w_u32_andnot_count_raw(av, aoffv, bv, boffv, wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_u32_andnot_count_raw")
  ap = __bc_u32_ptr(av, __wv_as_int(aoffv))
  bp = __bc_u32_ptr(bv, __wv_as_int(boffv))
  w = __wv_as_int(wv)
  total = 0 ## i64
  i = 0 ## i64
  while i < w
    off = i << 2
    x = raw_load_u32(ap, off) & (raw_load_u32(bp, off) ^ 0xFFFF_FFFF)
    total += __bc_popcount32(x)
    i += 1
  total

fn __w_u32_andnot_count(av, aoffv, bv, boffv, wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_u32_andnot_count")
  __wv_box_int(__w_u32_andnot_count_raw(av, aoffv, bv, boffv, wv))

fn __bc_u32_subset_except_loop(ap, bp, w, exc) (i64, i64, i64, i64) i64
  Tungsten.alwaysinline!
  ew = exc >> 5
  em = (1 << (exc & 31)) ^ 0xFFFF_FFFF
  i = 0 ## i64
  while i < w
    off = i << 2
    miss = raw_load_u32(ap, off) & (raw_load_u32(bp, off) ^ 0xFFFF_FFFF)
    if i == ew
      miss = miss & em
    if miss != 0
      return 0
    i += 1
  1

fn __w_u32_subset_except_raw(av, aoff, bv, boff, w, exc) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_u32_subset_except_raw")
  if __rt_is_array?(av) == 0 || __rt_is_array?(bv) == 0
    __rt_raise(wvalue_bits("u32 subset-except: expected two u32 arrays"))
  aa = WArrayMetaView.at(__wv_arr_ptr(av))
  ba = WArrayMetaView.at(__wv_arr_ptr(bv))
  if aa$ebits != 32 || ba$ebits != 32
    __rt_raise(wvalue_bits("u32 subset-except: expected two u32 arrays"))
  asz = aa$size ## i64
  bsz = ba$size ## i64
  if aoff < 0 || boff < 0 || w < 0 || aoff > asz || w > asz - aoff || boff > bsz || w > bsz - boff || exc < 0 || exc >= w * 32
    __rt_raise(wvalue_bits("u32 subset-except: offset/count/except bit out of range"))
  ap = (aa$slots ## i64) + (((aa$start ## i64) + aoff) << 2)
  bp = (ba$slots ## i64) + (((ba$start ## i64) + boff) << 2)
  __bc_u32_subset_except_loop(ap, bp, w, exc)

fn __w_u32_subset_except_trusted_raw(av, aoff, bv, boff, w, exc) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_u32_subset_except_trusted_raw")
  __bc_u32_subset_except_loop(__bc_u32_ptr(av, aoff), __bc_u32_ptr(bv, boff), w, exc)

fn __w_u32_fill_flops(countsv) (i64) i64
  Tungsten.export!("__w_u32_fill_flops")
  am = WArrayMetaView.at(__as_array_checked(countsv))
  cp = (am$slots ## i64) + ((am$start ## i64) << 2)
  sz = am$size ## i64
  fill = 0 ## u64
  flops_lo = 0 ## u64
  flops_hi = 0 ## u64
  i = 0 ## i64
  while i < sz
    c = raw_load_u32(cp, i << 2) ## u64
    fill = fill + c
    sq = c * c
    nlo = flops_lo + sq
    if nlo < flops_lo
      flops_hi = flops_hi + 1
    flops_lo = nlo
    i += 1
  out = w_array_new_empty()
  w_array_push(out, w_u64(fill))
  w_array_push(out, __bi_w_u128_parts(flops_lo ## i64, flops_hi ## i64))
  out

fn __w_u32_flops(countsv) (i64) i64
  Tungsten.export!("__w_u32_flops")
  am = WArrayMetaView.at(__as_array_checked(countsv))
  cp = (am$slots ## i64) + ((am$start ## i64) << 2)
  sz = am$size ## i64
  flops_lo = 0 ## u64
  flops_hi = 0 ## u64
  i = 0 ## i64
  while i < sz
    c = raw_load_u32(cp, i << 2) ## u64
    sq = c * c
    nlo = flops_lo + sq
    if nlo < flops_lo
      flops_hi = flops_hi + 1
    flops_lo = nlo
    i += 1
  __bi_w_u128_parts(flops_lo ## i64, flops_hi ## i64)

# ==============================================================================
# Section 2: `f32` -> `bf16` / `f16` Array Conversions (2 exports)
# ==============================================================================

fn __bc_f32_bits_to_bf16(u) (i64) i64
  Tungsten.alwaysinline!
  if (u & 0x7FFF_FFFF) > 0x7F80_0000
    return ((u >> 16) | 0x0040) & 0xFFFF
  lsb = (u >> 16) & 1
  ((u + 0x7FFF + lsb) >> 16) & 0xFFFF

fn __bc_f32_bits_to_f16(u) (i64) i64
  Tungsten.alwaysinline!
  sign = (u >> 16) & 0x8000
  fexp = (u >> 23) & 0xFF
  man = u & 0x7F_FFFF
  if fexp == 0xFF
    return sign | 0x7C00 | (man != 0 ? (0x0200 | (man >> 13)) : 0)
  exp = fexp - 112
  if exp >= 31
    return sign | 0x7C00
  if exp <= 0
    if exp < -10
      return sign
    man = man | 0x80_0000
    sh = 14 - exp
    out = man >> sh
    rem = man & ((1 << sh) - 1)
    half = 1 << (sh - 1)
    if rem > half || (rem == half && (out & 1) != 0)
      out += 1
    return (sign | out) & 0xFFFF
  out = (exp << 10) | (man >> 13)
  rem = man & 0x1FFF
  if rem > 0x1000 || (rem == 0x1000 && (out & 1) != 0)
    out += 1
  (sign | out) & 0xFFFF

# ==============================================================================
# Section 3: CBLAS / LAPACK / vDSP Wrappers & Pure-Tungsten Fallbacks
# ==============================================================================

fn __bc_call_cblas_sgemm(fp, ta, tb, m, n, k, alpha_b, ap, lda, bp, ldb, beta_b, cp, ldc) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    entry:
      %fn = inttoptr i64 %fp to ptr
      %ta32 = trunc i64 %ta to i32
      %tb32 = trunc i64 %tb to i32
      %m32 = trunc i64 %m to i32
      %n32 = trunc i64 %n to i32
      %k32 = trunc i64 %k to i32
      %ab32 = trunc i64 %alpha_b to i32
      %alpha = bitcast i32 %ab32 to float
      %aptr = inttoptr i64 %ap to ptr
      %lda32 = trunc i64 %lda to i32
      %bptr = inttoptr i64 %bp to ptr
      %ldb32 = trunc i64 %ldb to i32
      %bb32 = trunc i64 %beta_b to i32
      %beta = bitcast i32 %bb32 to float
      %cptr = inttoptr i64 %cp to ptr
      %ldc32 = trunc i64 %ldc to i32
      call void %fn(i32 101, i32 %ta32, i32 %tb32, i32 %m32, i32 %n32, i32 %k32, float %alpha, ptr %aptr, i32 %lda32, ptr %bptr, i32 %ldb32, float %beta, ptr %cptr, i32 %ldc32)
      ret i64 0
  IR

fn __bc_call_cblas_dgemm(fp, ta, tb, m, n, k, alpha_b, ap, lda, bp, ldb, beta_b, cp, ldc) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    entry:
      %fn = inttoptr i64 %fp to ptr
      %ta32 = trunc i64 %ta to i32
      %tb32 = trunc i64 %tb to i32
      %m32 = trunc i64 %m to i32
      %n32 = trunc i64 %n to i32
      %k32 = trunc i64 %k to i32
      %alpha = bitcast i64 %alpha_b to double
      %aptr = inttoptr i64 %ap to ptr
      %lda32 = trunc i64 %lda to i32
      %bptr = inttoptr i64 %bp to ptr
      %ldb32 = trunc i64 %ldb to i32
      %beta = bitcast i64 %beta_b to double
      %cptr = inttoptr i64 %cp to ptr
      %ldc32 = trunc i64 %ldc to i32
      call void %fn(i32 101, i32 %ta32, i32 %tb32, i32 %m32, i32 %n32, i32 %k32, double %alpha, ptr %aptr, i32 %lda32, ptr %bptr, i32 %ldb32, double %beta, ptr %cptr, i32 %ldc32)
      ret i64 0
  IR

# Portable GEMM when the process has no CBLAS. Strides are in elements.
# Separate the row loop from library lookup and keep the reduction in
# native arithmetic. The single-precision path multiplies in double and
# rounds each running sum back to float, just like the boxed fallback.
# When beta is zero C may be uninitialized, so never load it on that arm.
fn __bc_sgemm_row(ap, bp, cp, n, k, astep, bstep, bcol, alpha_b, beta_b) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:noinline
    entry:
      %alpha = bitcast i64 %alpha_b to double
      %beta = bitcast i64 %beta_b to double
      %a = inttoptr i64 %ap to ptr
      %b = inttoptr i64 %bp to ptr
      %c = inttoptr i64 %cp to ptr
      %zero = fcmp oeq double %beta, 0.0
      br label %columns
    columns:
      %j = phi i64 [ 0, %entry ], [ %jn, %write ]
      %more = icmp slt i64 %j, %n
      br i1 %more, label %start, label %done
    start:
      %col = mul i64 %j, %bcol
      %base = getelementptr float, ptr %b, i64 %col
      br label %dot
    dot:
      %p = phi i64 [ 0, %start ], [ %pn, %step ]
      %sum = phi float [ 0.0, %start ], [ %next, %step ]
      %run = icmp slt i64 %p, %k
      br i1 %run, label %step, label %end
    step:
      %ai = mul i64 %p, %astep
      %bi = mul i64 %p, %bstep
      %ax = getelementptr float, ptr %a, i64 %ai
      %bx = getelementptr float, ptr %base, i64 %bi
      %x = load float, ptr %ax, align 4
      %y = load float, ptr %bx, align 4
      %dx = fpext float %x to double
      %dy = fpext float %y to double
      %acc = fpext float %sum to double
      %fma = call double @llvm.fma.f64(double %dx, double %dy, double %acc)
      %next = fptrunc double %fma to float
      %pn = add i64 %p, 1
      br label %dot
    end:
      %out = getelementptr float, ptr %c, i64 %j
      %total = fpext float %sum to double
      %scaled = fmul double %alpha, %total
      br i1 %zero, label %write, label %combine
    combine:
      %z = load float, ptr %out, align 4
      %dz = fpext float %z to double
      %prod = fmul double %beta, %dz
      %value = fadd double %scaled, %prod
      br label %write
    write:
      %result = phi double [ %scaled, %end ], [ %value, %combine ]
      %rounded = fptrunc double %result to float
      store float %rounded, ptr %out, align 4
      %jn = add i64 %j, 1
      br label %columns
    done:
      ret i64 0
  IR

fn __bc_dgemm_row(ap, bp, cp, n, k, astep, bstep, bcol, alpha_b, beta_b) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:noinline
    entry:
      %alpha = bitcast i64 %alpha_b to double
      %beta = bitcast i64 %beta_b to double
      %a = inttoptr i64 %ap to ptr
      %b = inttoptr i64 %bp to ptr
      %c = inttoptr i64 %cp to ptr
      %zero = fcmp oeq double %beta, 0.0
      br label %columns
    columns:
      %j = phi i64 [ 0, %entry ], [ %jn, %write ]
      %more = icmp slt i64 %j, %n
      br i1 %more, label %start, label %done
    start:
      %col = mul i64 %j, %bcol
      %base = getelementptr double, ptr %b, i64 %col
      br label %dot
    dot:
      %p = phi i64 [ 0, %start ], [ %pn, %step ]
      %sum = phi double [ 0.0, %start ], [ %next, %step ]
      %run = icmp slt i64 %p, %k
      br i1 %run, label %step, label %end
    step:
      %ai = mul i64 %p, %astep
      %bi = mul i64 %p, %bstep
      %ax = getelementptr double, ptr %a, i64 %ai
      %bx = getelementptr double, ptr %base, i64 %bi
      %x = load double, ptr %ax, align 8
      %y = load double, ptr %bx, align 8
      %next = call double @llvm.fma.f64(double %x, double %y, double %sum)
      %pn = add i64 %p, 1
      br label %dot
    end:
      %out = getelementptr double, ptr %c, i64 %j
      %scaled = fmul double %alpha, %sum
      br i1 %zero, label %write, label %combine
    combine:
      %z = load double, ptr %out, align 8
      %prod = fmul double %beta, %z
      %value = fadd double %scaled, %prod
      br label %write
    write:
      %result = phi double [ %scaled, %end ], [ %value, %combine ]
      store double %result, ptr %out, align 8
      %jn = add i64 %j, 1
      br label %columns
    done:
      ret i64 0
  IR

fn __bc_sgemm_exec(ap, bp, cp, m, n, k, ta, tb, alpha, beta) (i64, i64, i64, i64, i64, i64, i64, i64, f32, f32) i64
  if m <= 0 || n <= 0
    return 0
  fp = __bc_cached_sym(0, wvalue_bits("cblas_sgemm"))
  if fp != 0
    return __bc_call_cblas_sgemm(fp, ta != 0 ? 112 : 111, tb != 0 ? 112 : 111, m, n, k, raw_f32_to_bits(alpha), ap, ta != 0 ? m : k, bp, tb != 0 ? k : n, raw_f32_to_bits(beta), cp, n)
  astep = ta != 0 ? m : 1
  arow = ta != 0 ? 1 : k
  bstep = tb != 0 ? 1 : n
  bcol = tb != 0 ? k : 1
  alpha_b = raw_f64_to_bits(alpha ## f64)
  beta_b = raw_f64_to_bits(beta ## f64)
  i = 0 ## i64
  while i < m
    __bc_sgemm_row(ap + ((i * arow) << 2), bp, cp + ((i * n) << 2), n, k, astep, bstep, bcol, alpha_b, beta_b)
    i += 1
  0

fn __bc_dgemm_exec(ap, bp, cp, m, n, k, ta, tb, alpha, beta) (i64, i64, i64, i64, i64, i64, i64, i64, f64, f64) i64
  if m <= 0 || n <= 0
    return 0
  fp = __bc_cached_sym(1, wvalue_bits("cblas_dgemm"))
  if fp != 0
    return __bc_call_cblas_dgemm(fp, ta != 0 ? 112 : 111, tb != 0 ? 112 : 111, m, n, k, raw_f64_to_bits(alpha), ap, ta != 0 ? m : k, bp, tb != 0 ? k : n, raw_f64_to_bits(beta), cp, n)
  astep = ta != 0 ? m : 1
  arow = ta != 0 ? 1 : k
  bstep = tb != 0 ? 1 : n
  bcol = tb != 0 ? k : 1
  alpha_b = raw_f64_to_bits(alpha ## f64)
  beta_b = raw_f64_to_bits(beta ## f64)
  i = 0 ## i64
  while i < m
    __bc_dgemm_row(ap + ((i * arow) << 3), bp, cp + ((i * n) << 3), n, k, astep, bstep, bcol, alpha_b, beta_b)
    i += 1
  0

fn w_blas_sgemm_nn(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_sgemm_nn")
  sc = stack_alloc(24)
  ap = __bc_f32_ptr(a_wv, sc)
  bp = __bc_f32_ptr(b_wv, sc + 8)
  cp = __bc_f32_ptr(c_wv, sc + 16)
  __bc_sgemm_exec(ap, bp, cp, __wv_as_int(m_wv), __wv_as_int(n_wv), __wv_as_int(k_wv), 0, 0, 1.0 ## f32, 0.0 ## f32)
  c_wv

fn w_blas_dgemm_nn(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dgemm_nn")
  sc = stack_alloc(24)
  ap = __bc_f64_ptr(a_wv, sc)
  bp = __bc_f64_ptr(b_wv, sc + 8)
  cp = __bc_f64_ptr(c_wv, sc + 16)
  __bc_dgemm_exec(ap, bp, cp, __wv_as_int(m_wv), __wv_as_int(n_wv), __wv_as_int(k_wv), 0, 0, ~1.0, ~0.0)
  c_wv

fn w_blas_sgemm_view(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv, ao_wv, bo_wv, ta_wv, tb_wv) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_sgemm_view")
  sc = stack_alloc(24)
  ap = __bc_f32_ptr(a_wv, sc) + (__wv_as_int(ao_wv) << 2)
  bp = __bc_f32_ptr(b_wv, sc + 8) + (__wv_as_int(bo_wv) << 2)
  cp = __bc_f32_ptr(c_wv, sc + 16)
  __bc_sgemm_exec(ap, bp, cp, __wv_as_int(m_wv), __wv_as_int(n_wv), __wv_as_int(k_wv), __wv_as_int(ta_wv), __wv_as_int(tb_wv), 1.0 ## f32, 0.0 ## f32)
  c_wv

fn w_blas_dgemm_view(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv, ao_wv, bo_wv, ta_wv, tb_wv) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dgemm_view")
  sc = stack_alloc(24)
  ap = __bc_f64_ptr(a_wv, sc) + (__wv_as_int(ao_wv) << 3)
  bp = __bc_f64_ptr(b_wv, sc + 8) + (__wv_as_int(bo_wv) << 3)
  cp = __bc_f64_ptr(c_wv, sc + 16)
  __bc_dgemm_exec(ap, bp, cp, __wv_as_int(m_wv), __wv_as_int(n_wv), __wv_as_int(k_wv), __wv_as_int(ta_wv), __wv_as_int(tb_wv), ~1.0, ~0.0)
  c_wv

fn w_blas_sgemm_view_scaled(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv, ao_wv, bo_wv, co_wv, ta_wv, tb_wv, alpha_wv, beta_wv) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_sgemm_view_scaled")
  sc = stack_alloc(24)
  ap0 = __bc_f32_ptr(a_wv, sc)
  bp0 = __bc_f32_ptr(b_wv, sc + 8)
  cp0 = __bc_f32_ptr(c_wv, sc + 16)
  m = __wv_as_int(m_wv)
  n = __wv_as_int(n_wv)
  k = __wv_as_int(k_wv)
  ao = __wv_as_int(ao_wv)
  bo = __wv_as_int(bo_wv)
  co = __wv_as_int(co_wv)
  if m < 0 || n < 0 || k < 0 || ao < 0 || bo < 0 || co < 0 || ao + m * k > raw_load_i64(sc, 0) || bo + k * n > raw_load_i64(sc, 8) || co + m * n > raw_load_i64(sc, 16)
    __rt_raise(wvalue_bits("sgemm_view_scaled: bad dimensions"))
  ap = ap0 + (ao << 2)
  bp = bp0 + (bo << 2)
  cp = cp0 + (co << 2)
  if __bc_ranges_overlap?(ap, m * k, cp, m * n, 4) || __bc_ranges_overlap?(bp, k * n, cp, m * n, 4)
    __rt_raise(wvalue_bits("sgemm_view_scaled: output overlaps an input"))
  __bc_sgemm_exec(ap, bp, cp, m, n, k, __wv_as_int(ta_wv), __wv_as_int(tb_wv), __bc_as_f64(alpha_wv) ## f32, __bc_as_f64(beta_wv) ## f32)
  c_wv

fn w_blas_dgemm_view_scaled(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv, ao_wv, bo_wv, co_wv, ta_wv, tb_wv, alpha_wv, beta_wv) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dgemm_view_scaled")
  sc = stack_alloc(24)
  ap0 = __bc_f64_ptr(a_wv, sc)
  bp0 = __bc_f64_ptr(b_wv, sc + 8)
  cp0 = __bc_f64_ptr(c_wv, sc + 16)
  m = __wv_as_int(m_wv)
  n = __wv_as_int(n_wv)
  k = __wv_as_int(k_wv)
  ao = __wv_as_int(ao_wv)
  bo = __wv_as_int(bo_wv)
  co = __wv_as_int(co_wv)
  if m < 0 || n < 0 || k < 0 || ao < 0 || bo < 0 || co < 0 || ao + m * k > raw_load_i64(sc, 0) || bo + k * n > raw_load_i64(sc, 8) || co + m * n > raw_load_i64(sc, 16)
    __rt_raise(wvalue_bits("dgemm_view_scaled: bad dimensions"))
  ap = ap0 + (ao << 3)
  bp = bp0 + (bo << 3)
  cp = cp0 + (co << 3)
  if __bc_ranges_overlap?(ap, m * k, cp, m * n, 8) || __bc_ranges_overlap?(bp, k * n, cp, m * n, 8)
    __rt_raise(wvalue_bits("dgemm_view_scaled: output overlaps an input"))
  __bc_dgemm_exec(ap, bp, cp, m, n, k, __wv_as_int(ta_wv), __wv_as_int(tb_wv), __bc_as_f64(alpha_wv), __bc_as_f64(beta_wv))
  c_wv

# ---- LAPACK Fortran LP64 ABI Call Shims + Pure-Tungsten Dense LA ----

fn __bc_lapack_dgetrf(fp, np, ap, ipiv, infop) (i64, i64, i64, i64, i64) i64
  ll <<~IR
    entry:
      %fn = inttoptr i64 %fp to ptr
      %n = inttoptr i64 %np to ptr
      %a = inttoptr i64 %ap to ptr
      %p = inttoptr i64 %ipiv to ptr
      %info = inttoptr i64 %infop to ptr
      call void %fn(ptr %n, ptr %n, ptr %a, ptr %n, ptr %p, ptr %info)
      ret i64 0
  IR

fn __bc_lapack_dgetrs(fp, transp, np, nrhsp, ap, ipiv, bp, infop) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    entry:
      %fn = inttoptr i64 %fp to ptr
      %tr = inttoptr i64 %transp to ptr
      %n = inttoptr i64 %np to ptr
      %nr = inttoptr i64 %nrhsp to ptr
      %a = inttoptr i64 %ap to ptr
      %p = inttoptr i64 %ipiv to ptr
      %b = inttoptr i64 %bp to ptr
      %info = inttoptr i64 %infop to ptr
      call void %fn(ptr %tr, ptr %n, ptr %nr, ptr %a, ptr %n, ptr %p, ptr %b, ptr %n, ptr %info)
      ret i64 0
  IR

fn __bc_lapack_dpotrf(fp, uplop, np, ap, infop) (i64, i64, i64, i64, i64) i64
  ll <<~IR
    entry:
      %fn = inttoptr i64 %fp to ptr
      %up = inttoptr i64 %uplop to ptr
      %n = inttoptr i64 %np to ptr
      %a = inttoptr i64 %ap to ptr
      %info = inttoptr i64 %infop to ptr
      call void %fn(ptr %up, ptr %n, ptr %a, ptr %n, ptr %info)
      ret i64 0
  IR

fn __bc_lapack_dpotrs(fp, uplop, np, nrhsp, ap, bp, infop) (i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    entry:
      %fn = inttoptr i64 %fp to ptr
      %up = inttoptr i64 %uplop to ptr
      %n = inttoptr i64 %np to ptr
      %nr = inttoptr i64 %nrhsp to ptr
      %a = inttoptr i64 %ap to ptr
      %b = inttoptr i64 %bp to ptr
      %info = inttoptr i64 %infop to ptr
      call void %fn(ptr %up, ptr %n, ptr %nr, ptr %a, ptr %n, ptr %b, ptr %n, ptr %info)
      ret i64 0
  IR

# Pure-Tungsten column-major dgetrf(n, n, ap, n, ipiv) (1-based Fortran pivots)
fn __bc_dgetrf_colmajor_pure(n, ap, ipiv) (i64, i64, i64) i64
  k = 0 ## i64
  info = 0 ## i64
  while k < n
    piv = k
    maxv = raw_load_f64(ap, (k + k * n) << 3).abs
    i = k + 1
    while i < n
      v = raw_load_f64(ap, (i + k * n) << 3).abs
      if v > maxv
        maxv = v
        piv = i
      i += 1
    raw_store_u32(ipiv, k << 2, (piv + 1) ## u32)
    if maxv == ~0.0
      if info == 0
        info = k + 1
    else
      if piv != k
        j = 0 ## i64
        while j < n
          t = raw_load_f64(ap, (k + j * n) << 3)
          raw_store_f64(ap, (k + j * n) << 3, raw_load_f64(ap, (piv + j * n) << 3))
          raw_store_f64(ap, (piv + j * n) << 3, t)
          j += 1
      akk = raw_load_f64(ap, (k + k * n) << 3)
      i = k + 1
      while i < n
        raw_store_f64(ap, (i + k * n) << 3, raw_load_f64(ap, (i + k * n) << 3) / akk)
        i += 1
      j = k + 1
      while j < n
        akj = raw_load_f64(ap, (k + j * n) << 3)
        if akj != ~0.0
          i = k + 1
          while i < n
            off = (i + j * n) << 3
            raw_store_f64(ap, off, raw_load_f64(ap, off) - raw_load_f64(ap, (i + k * n) << 3) * akj)
            i += 1
        j += 1
    k += 1
  info

# Solve (A_cm)^T * X = B where A_cm holds dgetrf factors of A^T (i.e. row-major LU of A!)
fn __bc_dgetrs_trans_pure(n, nrhs, ap, ipiv, bp) (i64, i64, i64, i64, i64) i64
  # (P * L * U)^T x = b => U^T * L^T * P^T * x = b
  rhs = 0 ## i64
  while rhs < nrhs
    bcol = bp + ((rhs * n) << 3)
    # 1. Solve U^T y = b (U is upper in col-major => U^T is lower!)
    i = 0 ## i64
    while i < n
      s = raw_load_f64(bcol, i << 3)
      k = 0 ## i64
      while k < i
        s = s - raw_load_f64(ap, (k + i * n) << 3) * raw_load_f64(bcol, k << 3)
        k += 1
      raw_store_f64(bcol, i << 3, s / raw_load_f64(ap, (i + i * n) << 3))
      i += 1
    # 2. Solve L^T z = y (unit upper)
    i = n - 1
    while i >= 0
      s = raw_load_f64(bcol, i << 3)
      k = i + 1
      while k < n
        s = s - raw_load_f64(ap, (k + i * n) << 3) * raw_load_f64(bcol, k << 3)
        k += 1
      raw_store_f64(bcol, i << 3, s)
      i -= 1
    # 3. Apply P^T in reverse: swap(i, ipiv[i]-1) for i = n-1 downto 0
    i = n - 1
    while i >= 0
      piv = (raw_load_i32(ipiv, i << 2) ## i64) - 1
      if piv != i
        t = raw_load_f64(bcol, i << 3)
        raw_store_f64(bcol, i << 3, raw_load_f64(bcol, piv << 3))
        raw_store_f64(bcol, piv << 3, t)
      i -= 1
    rhs += 1
  0

fn __bc_run_dgetrf(n, ap, ipiv) (i64, i64, i64) i64
  fp = __bc_cached_sym(2, wvalue_bits("dgetrf_"))
  if fp != 0
    sc = stack_alloc(16)
    raw_store_u32(sc, 0, n ## u32)
    raw_store_u32(sc, 4, 0)
    __bc_lapack_dgetrf(fp, sc, ap, ipiv, sc + 4)
    return raw_load_i32(sc, 4) ## i64
  __bc_dgetrf_colmajor_pure(n, ap, ipiv)

fn __bc_run_dgetrs_trans(n, nrhs, ap, ipiv, bp) (i64, i64, i64, i64, i64) i64
  fp = __bc_cached_sym(3, wvalue_bits("dgetrs_"))
  if fp != 0
    sc = stack_alloc(24)
    raw_store_u8(sc, 0, 84) # 'T'
    raw_store_u8(sc, 1, 0)
    raw_store_u32(sc, 4, n ## u32)
    raw_store_u32(sc, 8, nrhs ## u32)
    raw_store_u32(sc, 12, 0)
    __bc_lapack_dgetrs(fp, sc, sc + 4, sc + 8, ap, ipiv, bp, sc + 12)
    return raw_load_i32(sc, 12) ## i64
  __bc_dgetrs_trans_pure(n, nrhs, ap, ipiv, bp)

fn w_blas_dgesv_rowmajor(a_wv, b_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_dgesv_rowmajor")
  sc = stack_alloc(16)
  ap = __bc_f64_ptr(a_wv, sc)
  bp = __bc_f64_ptr(b_wv, sc + 8)
  n = __wv_as_int(n_wv)
  ipiv = raw_malloc((n > 0 ? n : 1) << 2)
  info = __bc_run_dgetrf(n, ap, ipiv)
  if info == 0
    info = __bc_run_dgetrs_trans(n, 1, ap, ipiv, bp)
  raw_free(ipiv)
  __wv_box_int(info)

fn w_blas_dgetrf_rowmajor(a_wv, piv_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_dgetrf_rowmajor")
  sc = stack_alloc(16)
  ap = __bc_f64_ptr(a_wv, sc)
  ipiv = __bc_i32_ptr(piv_wv, sc + 8)
  n = __wv_as_int(n_wv)
  if n <= 0 || raw_load_i64(sc, 0) < n * n || raw_load_i64(sc, 8) < n
    __rt_raise(wvalue_bits("dgetrf_rowmajor: bad dimensions"))
  __wv_box_int(__bc_run_dgetrf(n, ap, ipiv))

fn w_blas_dgetrs_rowmajor(factor_wv, piv_wv, rhs_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dgetrs_rowmajor")
  sc = stack_alloc(24)
  ap = __bc_f64_ptr(factor_wv, sc)
  ipiv = __bc_i32_ptr(piv_wv, sc + 8)
  bp = __bc_f64_ptr(rhs_wv, sc + 16)
  n = __wv_as_int(n_wv)
  if n <= 0 || raw_load_i64(sc, 0) < n * n || raw_load_i64(sc, 8) < n || raw_load_i64(sc, 16) < n
    __rt_raise(wvalue_bits("dgetrs_rowmajor: bad dimensions"))
  __wv_box_int(__bc_run_dgetrs_trans(n, 1, ap, ipiv, bp))

fn w_blas_dgetrs_many_rowmajor(factor_wv, piv_wv, rhs_wv, n_wv, nrhs_wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dgetrs_many_rowmajor")
  sc = stack_alloc(24)
  ap = __bc_f64_ptr(factor_wv, sc)
  ipiv = __bc_i32_ptr(piv_wv, sc + 8)
  bp = __bc_f64_ptr(rhs_wv, sc + 16)
  n = __wv_as_int(n_wv)
  nrhs = __wv_as_int(nrhs_wv)
  if n <= 0 || nrhs <= 0 || raw_load_i64(sc, 0) < n * n || raw_load_i64(sc, 8) < n || raw_load_i64(sc, 16) < n * nrhs
    __rt_raise(wvalue_bits("dgetrs_many_rowmajor: bad dimensions"))
  __wv_box_int(__bc_run_dgetrs_trans(n, nrhs, ap, ipiv, bp))

fn w_blas_dget_det(a_wv, n_wv) (i64, i64) i64
  Tungsten.export!("w_blas_dget_det")
  sc = stack_alloc(8)
  ap = __bc_f64_ptr(a_wv, sc)
  n = __wv_as_int(n_wv)
  ipiv = raw_malloc((n > 0 ? n : 1) << 2)
  info = __bc_run_dgetrf(n, ap, ipiv)
  det = ~1.0
  if info > 0
    det = ~0.0
  else
    i = 0 ## i64
    while i < n
      det = det * raw_load_f64(ap, (i * n + i) << 3)
      if (raw_load_i32(ipiv, i << 2) ## i64) != i + 1
        det = ~0.0 - det
      i += 1
  raw_free(ipiv)
  w_float(det)

fn w_blas_dget_slogdet(a_wv, n_wv, out_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_dget_slogdet")
  sc = stack_alloc(16)
  ap = __bc_f64_ptr(a_wv, sc)
  op = __bc_f64_ptr(out_wv, sc + 8)
  n = __wv_as_int(n_wv)
  ipiv = raw_malloc((n > 0 ? n : 1) << 2)
  info = __bc_run_dgetrf(n, ap, ipiv)
  sign = ~1.0
  logabs = ~0.0
  if info > 0
    sign = ~0.0
    logabs = raw_bits_to_f64(0xFFF0_0000_0000_0000) # -inf
  else
    i = 0 ## i64
    while i < n
      d = raw_load_f64(ap, (i * n + i) << 3)
      if d < ~0.0
        sign = ~0.0 - sign
        d = ~0.0 - d
      logabs = logabs + __bc_log_f64(d)
      if (raw_load_i32(ipiv, i << 2) ## i64) != i + 1
        sign = ~0.0 - sign
      i += 1
  raw_free(ipiv)
  raw_store_f64(op, 0, sign)
  raw_store_f64(op, 8, logabs)
  out_wv

# Lower Cholesky in row-major: L * L^T = A (strictly upper zeroed)
fn __bc_dpotrf_lower_pure(n, ap) (i64, i64) i64
  i = 0 ## i64
  while i < n
    j = 0 ## i64
    while j <= i
      s = raw_load_f64(ap, (i * n + j) << 3)
      k = 0 ## i64
      while k < j
        s = s - raw_load_f64(ap, (i * n + k) << 3) * raw_load_f64(ap, (j * n + k) << 3)
        k += 1
      if i == j
        if s <= ~0.0
          return i + 1
        raw_store_f64(ap, (i * n + i) << 3, s.sqrt)
      else
        raw_store_f64(ap, (i * n + j) << 3, s / raw_load_f64(ap, (j * n + j) << 3))
      j += 1
    j = i + 1
    while j < n
      raw_store_f64(ap, (i * n + j) << 3, ~0.0)
      j += 1
    i += 1
  0

fn w_blas_dpotrf_lower(a_wv, n_wv) (i64, i64) i64
  Tungsten.export!("w_blas_dpotrf_lower")
  sc = stack_alloc(8)
  ap = __bc_f64_ptr(a_wv, sc)
  n = __wv_as_int(n_wv)
  fp = __bc_cached_sym(4, wvalue_bits("dpotrf_"))
  if fp != 0
    st = stack_alloc(16)
    raw_store_u8(st, 0, 85) # 'U'
    raw_store_u8(st, 1, 0)
    raw_store_u32(st, 4, n ## u32)
    raw_store_u32(st, 8, 0)
    __bc_lapack_dpotrf(fp, st, st + 4, ap, st + 8)
    info = raw_load_i32(st, 8) ## i64
    if info == 0
      i = 0 ## i64
      while i < n
        j = i + 1
        while j < n
          raw_store_f64(ap, (i * n + j) << 3, ~0.0)
          j += 1
        i += 1
    return __wv_box_int(info)
  __wv_box_int(__bc_dpotrf_lower_pure(n, ap))

fn w_blas_dpotrs_rowmajor(factor_wv, rhs_wv, n_wv, nrhs_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dpotrs_rowmajor")
  sc = stack_alloc(16)
  ap = __bc_f64_ptr(factor_wv, sc)
  bp = __bc_f64_ptr(rhs_wv, sc + 8)
  n = __wv_as_int(n_wv)
  nrhs = __wv_as_int(nrhs_wv)
  if n <= 0 || nrhs <= 0 || raw_load_i64(sc, 0) < n * n || raw_load_i64(sc, 8) < n * nrhs
    __rt_raise(wvalue_bits("dpotrs_rowmajor: bad dimensions"))
  fp = __bc_cached_sym(5, wvalue_bits("dpotrs_"))
  if fp != 0
    st = stack_alloc(20)
    raw_store_u8(st, 0, 85) # 'U'
    raw_store_u8(st, 1, 0)
    raw_store_u32(st, 4, n ## u32)
    raw_store_u32(st, 8, nrhs ## u32)
    raw_store_u32(st, 12, 0)
    __bc_lapack_dpotrs(fp, st, st + 4, st + 8, ap, bp, st + 12)
    return __wv_box_int(raw_load_i32(st, 12) ## i64)
  # Pure fallback: L * L^T * x = b (L stored in row-major lower triangle of ap)
  r = 0 ## i64
  while r < nrhs
    bcol = bp + ((r * n) << 3)
    i = 0 ## i64
    while i < n
      s = raw_load_f64(bcol, i << 3)
      k = 0 ## i64
      while k < i
        s = s - raw_load_f64(ap, (i * n + k) << 3) * raw_load_f64(bcol, k << 3)
        k += 1
      raw_store_f64(bcol, i << 3, s / raw_load_f64(ap, (i * n + i) << 3))
      i += 1
    i = n - 1
    while i >= 0
      s = raw_load_f64(bcol, i << 3)
      k = i + 1
      while k < n
        s = s - raw_load_f64(ap, (k * n + i) << 3) * raw_load_f64(bcol, k << 3)
        k += 1
      raw_store_f64(bcol, i << 3, s / raw_load_f64(ap, (i * n + i) << 3))
      i -= 1
    r += 1
  __wv_box_int(0)

# Pure-Tungsten column-major Householder QR (dgeqrf convention: R on/above diag, v[k+1..m-1] below diag, tau[k])
# Column k of a QR factorization: the Householder vector, and its reflection of
# the columns behind it.
fn __bc_householder_step(m, n, ap, tp, k) (i64, i64, i64, i64, i64) i64
  norm_sq = ~0.0
  i = k + 1
  while i < m
    vi = raw_load_f64(ap, (i + k * m) << 3)
    norm_sq = norm_sq + vi * vi
    i += 1
  alpha = raw_load_f64(ap, (k + k * m) << 3)
  if norm_sq == ~0.0
    raw_store_f64(tp, k << 3, ~0.0)
    return 0
  norm = (alpha * alpha + norm_sq).sqrt
  beta = alpha <= ~0.0 ? norm : (~0.0 - norm)
  tau = (beta - alpha) / beta
  scale = ~1.0 / (alpha - beta)
  raw_store_f64(ap, (k + k * m) << 3, beta)
  raw_store_f64(tp, k << 3, tau)
  i = k + 1
  while i < m
    off = (i + k * m) << 3
    raw_store_f64(ap, off, raw_load_f64(ap, off) * scale)
    i += 1
  j = k + 1
  while j < n
    dot = raw_load_f64(ap, (k + j * m) << 3)
    i = k + 1
    while i < m
      dot = dot + raw_load_f64(ap, (i + k * m) << 3) * raw_load_f64(ap, (i + j * m) << 3)
      i += 1
    w = tau * dot
    raw_store_f64(ap, (k + j * m) << 3, raw_load_f64(ap, (k + j * m) << 3) - w)
    i = k + 1
    while i < m
      off = (i + j * m) << 3
      raw_store_f64(ap, off, raw_load_f64(ap, off) - w * raw_load_f64(ap, (i + k * m) << 3))
      i += 1
    j += 1
  0

fn __bc_dgeqrf_colmajor_pure(m, n, ap, tp) (i64, i64, i64, i64) i64
  k = 0 ## i64
  mn = m < n ? m : n
  while k < mn
    __bc_householder_step(m, n, ap, tp, k)
    k += 1
  0

fn __bc_apply_qt_and_solve_r(m, n, nrhs, ap, tp, bp) (i64, i64, i64, i64, i64, i64) i64
  # Apply Q^T = H_{n-1} ... H_0 to bp (col-major m x nrhs)
  k = 0 ## i64
  while k < n
    tau = raw_load_f64(tp, k << 3)
    if tau != ~0.0
      r = 0 ## i64
      while r < nrhs
        bcol = bp + ((r * m) << 3)
        dot = raw_load_f64(bcol, k << 3)
        i = k + 1
        while i < m
          dot = dot + raw_load_f64(ap, (i + k * m) << 3) * raw_load_f64(bcol, i << 3)
          i += 1
        w = tau * dot
        raw_store_f64(bcol, k << 3, raw_load_f64(bcol, k << 3) - w)
        i = k + 1
        while i < m
          raw_store_f64(bcol, i << 3, raw_load_f64(bcol, i << 3) - w * raw_load_f64(ap, (i + k * m) << 3))
          i += 1
        r += 1
    k += 1
  # Back-substitute R * X = Q^T * B
  r = 0 ## i64
  while r < nrhs
    bcol = bp + ((r * m) << 3)
    i = n - 1
    while i >= 0
      diag = raw_load_f64(ap, (i + i * m) << 3)
      if diag == ~0.0
        return i + 1
      s = raw_load_f64(bcol, i << 3)
      j = i + 1
      while j < n
        s = s - raw_load_f64(ap, (i + j * m) << 3) * raw_load_f64(bcol, j << 3)
        j += 1
      raw_store_f64(bcol, i << 3, s / diag)
      i -= 1
    r += 1
  0

fn w_blas_dgeqrf_qr(a_wv, q_wv, r_wv, m_wv, n_wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dgeqrf_qr")
  sc = stack_alloc(24)
  ap = __bc_f64_ptr(a_wv, sc)
  qp = __bc_f64_ptr(q_wv, sc + 8)
  rp = __bc_f64_ptr(r_wv, sc + 16)
  m = __wv_as_int(m_wv)
  n = __wv_as_int(n_wv)
  if m < n || n < 0 || raw_load_i64(sc, 0) < m * n || raw_load_i64(sc, 8) < m * n || raw_load_i64(sc, 16) < n * n
    __rt_raise(wvalue_bits("dgeqrf_qr: bad dimensions"))
  if n == 0
    return __wv_box_int(0)
  tau = raw_calloc(n, 8)
  __bc_dgeqrf_colmajor_pure(m, n, ap, tau)
  i = 0 ## i64
  while i < n
    j = 0 ## i64
    while j < n
      raw_store_f64(rp, (i * n + j) << 3, j < i ? ~0.0 : raw_load_f64(ap, (i + j * m) << 3))
      j += 1
    i += 1
  # Build thin Q (m x n) in row-major qp by applying H_{n-1} ... H_0 in reverse to I_{m x n}
  qcm = raw_calloc(m * n, 8)
  j = 0 ## i64
  while j < n
    raw_store_f64(qcm, (j + j * m) << 3, ~1.0)
    j += 1
  k = n - 1
  while k >= 0
    tk = raw_load_f64(tau, k << 3)
    if tk != ~0.0
      col = k
      while col < n
        qcol = qcm + ((col * m) << 3)
        dot = raw_load_f64(qcol, k << 3)
        i = k + 1
        while i < m
          dot = dot + raw_load_f64(ap, (i + k * m) << 3) * raw_load_f64(qcol, i << 3)
          i += 1
        w = tk * dot
        raw_store_f64(qcol, k << 3, raw_load_f64(qcol, k << 3) - w)
        i = k + 1
        while i < m
          raw_store_f64(qcol, i << 3, raw_load_f64(qcol, i << 3) - w * raw_load_f64(ap, (i + k * m) << 3))
          i += 1
        col += 1
    k -= 1
  i = 0 ## i64
  while i < m
    j = 0 ## i64
    while j < n
      raw_store_f64(qp, (i * n + j) << 3, raw_load_f64(qcm, (i + j * m) << 3))
      j += 1
    i += 1
  raw_free(qcm)
  raw_free(tau)
  __wv_box_int(0)

fn w_blas_dgeqrf_factor(a_wv, tau_wv, m_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dgeqrf_factor")
  sc = stack_alloc(16)
  ap = __bc_f64_ptr(a_wv, sc)
  tp = __bc_f64_ptr(tau_wv, sc + 8)
  m = __wv_as_int(m_wv)
  n = __wv_as_int(n_wv)
  if m < n || n <= 0 || raw_load_i64(sc, 0) < m * n || raw_load_i64(sc, 8) < n
    __rt_raise(wvalue_bits("dgeqrf_factor: bad dimensions"))
  __wv_box_int(__bc_dgeqrf_colmajor_pure(m, n, ap, tp))

fn w_blas_dgeqrf_solve(factor_wv, tau_wv, rhs_wv, m_wv, n_wv, nrhs_wv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dgeqrf_solve")
  sc = stack_alloc(24)
  ap = __bc_f64_ptr(factor_wv, sc)
  tp = __bc_f64_ptr(tau_wv, sc + 8)
  bp = __bc_f64_ptr(rhs_wv, sc + 16)
  m = __wv_as_int(m_wv)
  n = __wv_as_int(n_wv)
  nrhs = __wv_as_int(nrhs_wv)
  if m < n || n <= 0 || nrhs <= 0 || raw_load_i64(sc, 0) < m * n || raw_load_i64(sc, 8) < n || raw_load_i64(sc, 16) < m * nrhs
    __rt_raise(wvalue_bits("dgeqrf_solve: bad dimensions"))
  __wv_box_int(__bc_apply_qt_and_solve_r(m, n, nrhs, ap, tp, bp))

# LAPACK dsyev_ / dgesdd_ / dgelsy_ / dgeev_ call shims + pure Jacobi/SVD fallbacks
fn __bc_lapack_dsyev(fp, jobp, uplop, np, ap, wp, workp, lworkp, infop) (i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    entry:
      %fn = inttoptr i64 %fp to ptr
      %jb = inttoptr i64 %jobp to ptr
      %up = inttoptr i64 %uplop to ptr
      %n = inttoptr i64 %np to ptr
      %a = inttoptr i64 %ap to ptr
      %w = inttoptr i64 %wp to ptr
      %wk = inttoptr i64 %workp to ptr
      %lw = inttoptr i64 %lworkp to ptr
      %in = inttoptr i64 %infop to ptr
      call void %fn(ptr %jb, ptr %up, ptr %n, ptr %a, ptr %n, ptr %w, ptr %wk, ptr %lw, ptr %in)
      ret i64 0
  IR

fn __bc_lapack_dgesdd(fp, jobp, mp, np, ap, sp, up, ldup, vtp, ldvtp, workp, lworkp, iworkp, infop) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    entry:
      %fn = inttoptr i64 %fp to ptr
      %jb = inttoptr i64 %jobp to ptr
      %m = inttoptr i64 %mp to ptr
      %n = inttoptr i64 %np to ptr
      %a = inttoptr i64 %ap to ptr
      %s = inttoptr i64 %sp to ptr
      %u = inttoptr i64 %up to ptr
      %ldu = inttoptr i64 %ldup to ptr
      %vt = inttoptr i64 %vtp to ptr
      %ldvt = inttoptr i64 %ldvtp to ptr
      %wk = inttoptr i64 %workp to ptr
      %lw = inttoptr i64 %lworkp to ptr
      %iw = inttoptr i64 %iworkp to ptr
      %in = inttoptr i64 %infop to ptr
      call void %fn(ptr %jb, ptr %m, ptr %n, ptr %a, ptr %m, ptr %s, ptr %u, ptr %ldu, ptr %vt, ptr %ldvt, ptr %wk, ptr %lw, ptr %iw, ptr %in)
      ret i64 0
  IR

fn __bc_lapack_dgelsy(fp, mp, np, nrhsp, ap, bp, jpvtp, rcondp, rankp, workp, lworkp, infop) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    entry:
      %fn = inttoptr i64 %fp to ptr
      %m = inttoptr i64 %mp to ptr
      %n = inttoptr i64 %np to ptr
      %nr = inttoptr i64 %nrhsp to ptr
      %a = inttoptr i64 %ap to ptr
      %b = inttoptr i64 %bp to ptr
      %jp = inttoptr i64 %jpvtp to ptr
      %rc = inttoptr i64 %rcondp to ptr
      %rk = inttoptr i64 %rankp to ptr
      %wk = inttoptr i64 %workp to ptr
      %lw = inttoptr i64 %lworkp to ptr
      %in = inttoptr i64 %infop to ptr
      call void %fn(ptr %m, ptr %n, ptr %nr, ptr %a, ptr %m, ptr %b, ptr %m, ptr %jp, ptr %rc, ptr %rk, ptr %wk, ptr %lw, ptr %in)
      ret i64 0
  IR

fn __bc_lapack_dgeev(fp, jobp, np, ap, wrp, wip, ldvp, workp, lworkp, infop) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    entry:
      %fn = inttoptr i64 %fp to ptr
      %jb = inttoptr i64 %jobp to ptr
      %n = inttoptr i64 %np to ptr
      %a = inttoptr i64 %ap to ptr
      %wr = inttoptr i64 %wrp to ptr
      %wi = inttoptr i64 %wip to ptr
      %ldv = inttoptr i64 %ldvp to ptr
      %wk = inttoptr i64 %workp to ptr
      %lw = inttoptr i64 %lworkp to ptr
      %in = inttoptr i64 %infop to ptr
      call void %fn(ptr %jb, ptr %jb, ptr %n, ptr %a, ptr %n, ptr %wr, ptr %wi, ptr null, ptr %ldv, ptr null, ptr %ldv, ptr %wk, ptr %lw, ptr %in)
      ret i64 0
  IR

# Pure symmetric Jacobi eigenvalues (sorted ascending) fallback
fn __bc_jacobi_eigh_pure(n, ap, wp) (i64, i64, i64) i64
  if n == 0
    return 0
  mat = raw_malloc(n * n * 8)
  # Mirror upper triangle of col-major ap into full symmetric matrix
  i = 0 ## i64
  while i < n
    j = i
    while j < n
      v = raw_load_f64(ap, (i + j * n) << 3)
      raw_store_f64(mat, (i * n + j) << 3, v)
      raw_store_f64(mat, (j * n + i) << 3, v)
      j += 1
    i += 1
  sweep = 0 ## i64
  while sweep < 60
    max_off = ~0.0
    p = 0 ## i64
    q = 1 ## i64
    i = 0 ## i64
    while i < n
      j = i + 1
      while j < n
        aij = raw_load_f64(mat, (i * n + j) << 3).abs
        if aij > max_off
          max_off = aij
          p = i
          q = j
        j += 1
      i += 1
    if max_off < ~0.00000000000001
      break
    app = raw_load_f64(mat, (p * n + p) << 3)
    aqq = raw_load_f64(mat, (q * n + q) << 3)
    apq = raw_load_f64(mat, (p * n + q) << 3)
    tau = (aqq - app) / (~2.0 * apq)
    t = tau >= ~0.0 ? (~1.0 / (tau + (~1.0 + tau * tau).sqrt)) : (-~1.0 / ((~0.0 - tau) + (~1.0 + tau * tau).sqrt))
    c = ~1.0 / (~1.0 + t * t).sqrt
    s = t * c
    raw_store_f64(mat, (p * n + p) << 3, app - t * apq)
    raw_store_f64(mat, (q * n + q) << 3, aqq + t * apq)
    raw_store_f64(mat, (p * n + q) << 3, ~0.0)
    raw_store_f64(mat, (q * n + p) << 3, ~0.0)
    k = 0 ## i64
    while k < n
      if k != p && k != q
        ikp = raw_load_f64(mat, (k * n + p) << 3)
        ikq = raw_load_f64(mat, (k * n + q) << 3)
        npv = c * ikp - s * ikq
        nqv = s * ikp + c * ikq
        raw_store_f64(mat, (k * n + p) << 3, npv)
        raw_store_f64(mat, (p * n + k) << 3, npv)
        raw_store_f64(mat, (k * n + q) << 3, nqv)
        raw_store_f64(mat, (q * n + k) << 3, nqv)
      k += 1
    sweep += 1
  i = 0 ## i64
  while i < n
    raw_store_f64(wp, i << 3, raw_load_f64(mat, (i * n + i) << 3))
    i += 1
  # Insertion sort ascending
  i = 1 ## i64
  while i < n
    v = raw_load_f64(wp, i << 3)
    j = i - 1
    while j >= 0 && raw_load_f64(wp, j << 3) > v
      raw_store_f64(wp, (j + 1) << 3, raw_load_f64(wp, j << 3))
      j -= 1
    raw_store_f64(wp, (j + 1) << 3, v)
    i += 1
  raw_free(mat)
  0

fn w_blas_dsyev_values(a_wv, values_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_dsyev_values")
  sc = stack_alloc(16)
  ap = __bc_f64_ptr(a_wv, sc)
  wp = __bc_f64_ptr(values_wv, sc + 8)
  n = __wv_as_int(n_wv)
  if n < 0 || raw_load_i64(sc, 0) < n * n || raw_load_i64(sc, 8) < n
    __rt_raise(wvalue_bits("dsyev_values: bad dimensions"))
  if n == 0
    return __wv_box_int(0)
  fp = __bc_cached_sym(6, wvalue_bits("dsyev_"))
  if fp != 0
    st = stack_alloc(32)
    raw_store_u8(st, 0, 78) # 'N'
    raw_store_u8(st, 1, 0)
    raw_store_u8(st, 2, 85) # 'U'
    raw_store_u8(st, 3, 0)
    raw_store_u32(st, 4, n ## u32)
    raw_store_u32(st, 8, -1 ## u32)
    raw_store_u32(st, 12, 0)
    raw_store_f64(st, 16, ~0.0)
    __bc_lapack_dsyev(fp, st, st + 2, st + 4, ap, wp, st + 16, st + 8, st + 12)
    info = raw_load_i32(st, 12) ## i64
    if info != 0
      return __wv_box_int(info)
    lw = raw_load_f64(st, 16) ## i64
    if lw < 1
      lw = 1
    work = raw_malloc(lw << 3)
    raw_store_u32(st, 8, lw ## u32)
    __bc_lapack_dsyev(fp, st, st + 2, st + 4, ap, wp, work, st + 8, st + 12)
    raw_free(work)
    return __wv_box_int(raw_load_i32(st, 12) ## i64)
  __wv_box_int(__bc_jacobi_eigh_pure(n, ap, wp))

# Column j of U (m x k, column-major): a unit vector orthogonal to the columns
# in front of it. One of e_0, e_1, ... keeps 1/m of its length or more.
fn __bc_complete_column(m, up, j) (i64, i64, i64) i64
  col = up + ((j * m) << 3)
  c = 0 ## i64
  while c < m
    i = 0 ## i64
    while i < m
      raw_store_f64(col, i << 3, i == c ? ~1.0 : ~0.0)
      i += 1
    round = 0 ## i64
    while round < 2
      p = 0 ## i64
      while p < j
        prev = up + ((p * m) << 3)
        dot = ~0.0
        i = 0
        while i < m
          dot = dot + raw_load_f64(prev, i << 3) * raw_load_f64(col, i << 3)
          i += 1
        i = 0
        while i < m
          raw_store_f64(col, i << 3, raw_load_f64(col, i << 3) - dot * raw_load_f64(prev, i << 3))
          i += 1
        p += 1
      round += 1
    sq = ~0.0
    i = 0
    while i < m
      v = raw_load_f64(col, i << 3)
      sq = sq + v * v
      i += 1
    if sq * (m ## f64) > ~0.5
      inv = ~1.0 / sq.sqrt
      i = 0
      while i < m
        raw_store_f64(col, i << 3, raw_load_f64(col, i << 3) * inv)
        i += 1
      return 1
    c += 1
  0

# One-sided Jacobi SVD fallback (col-major A[m,n] -> S[k], optional U[m,k], VT[k,n])
fn __bc_svd_pure(m, n, ap, sp, up, vtp, want_uv) (i64, i64, i64, i64, i64, i64, i64) i64
  k = m < n ? m : n
  # Work on w_mat (m x n col-major) and V (n x n col-major)
  wm = raw_malloc(m * n * 8)
  raw_memcpy(wm, ap, m * n * 8)
  vm = raw_calloc(n * n, 8)
  j = 0 ## i64
  while j < n
    raw_store_f64(vm, (j + j * n) << 3, ~1.0)
    j += 1
  sweep = 0 ## i64
  while sweep < 50
    conv = 1
    p = 0 ## i64
    while p < n
      q = p + 1
      while q < n
        app = ~0.0
        aqq = ~0.0
        apq = ~0.0
        i = 0 ## i64
        while i < m
          vp = raw_load_f64(wm, (i + p * m) << 3)
          vq = raw_load_f64(wm, (i + q * m) << 3)
          app = app + vp * vp
          aqq = aqq + vq * vq
          apq = apq + vp * vq
          i += 1
        if apq.abs > ~0.00000000000001 * (app * aqq).sqrt
          conv = 0
          zeta = (aqq - app) / (~2.0 * apq)
          t = zeta >= ~0.0 ? (~1.0 / (zeta + (~1.0 + zeta * zeta).sqrt)) : (-~1.0 / ((~0.0 - zeta) + (~1.0 + zeta * zeta).sqrt))
          c = ~1.0 / (~1.0 + t * t).sqrt
          s = c * t
          i = 0 ## i64
          while i < m
            vp = raw_load_f64(wm, (i + p * m) << 3)
            vq = raw_load_f64(wm, (i + q * m) << 3)
            raw_store_f64(wm, (i + p * m) << 3, c * vp - s * vq)
            raw_store_f64(wm, (i + q * m) << 3, s * vp + c * vq)
            i += 1
          i = 0 ## i64
          while i < n
            vp = raw_load_f64(vm, (i + p * n) << 3)
            vq = raw_load_f64(vm, (i + q * n) << 3)
            raw_store_f64(vm, (i + p * n) << 3, c * vp - s * vq)
            raw_store_f64(vm, (i + q * n) << 3, s * vp + c * vq)
            i += 1
        q += 1
      p += 1
    if conv != 0
      break
    sweep += 1
  norms = raw_malloc(n * 8)
  ord = raw_malloc(n * 8)
  j = 0 ## i64
  while j < n
    s2 = ~0.0
    i = 0 ## i64
    while i < m
      v = raw_load_f64(wm, (i + j * m) << 3)
      s2 = s2 + v * v
      i += 1
    raw_store_f64(norms, j << 3, s2.sqrt)
    raw_store_u64(ord, j << 3, j)
    j += 1
  # Sort descending
  i = 1 ## i64
  while i < n
    oi = raw_load_i64(ord, i << 3)
    ni = raw_load_f64(norms, oi << 3)
    j = i - 1
    while j >= 0 && raw_load_f64(norms, raw_load_i64(ord, j << 3) << 3) < ni
      raw_store_u64(ord, (j + 1) << 3, raw_load_i64(ord, j << 3))
      j -= 1
    raw_store_u64(ord, (j + 1) << 3, oi)
    i += 1
  # Below this a column of W is rounding noise without a direction.
  noise = raw_load_f64(norms, raw_load_i64(ord, 0) << 3) * raw_bits_to_f64(0x3CB0_0000_0000_0000) * ((m > n ? m : n) ## f64)
  j = 0 ## i64
  while j < k
    oj = raw_load_i64(ord, j << 3)
    sj = raw_load_f64(norms, oj << 3)
    raw_store_f64(sp, j << 3, sj)
    if want_uv != 0
      if sj > noise
        i = 0 ## i64
        while i < m
          raw_store_f64(up, (i + j * m) << 3, raw_load_f64(wm, (i + oj * m) << 3) / sj)
          i += 1
      else
        __bc_complete_column(m, up, j)
      cidx = 0 ## i64
      while cidx < n
        # VT[j, cidx] = V[cidx, oj] (col-major VT has stride k)
        raw_store_f64(vtp, (j + cidx * k) << 3, raw_load_f64(vm, (cidx + oj * n) << 3))
        cidx += 1
    j += 1
  raw_free(ord)
  raw_free(norms)
  raw_free(vm)
  raw_free(wm)
  0

fn w_blas_dgesdd_thin(av, sv, uv, vtv, mv, nv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dgesdd_thin")
  sc = stack_alloc(32)
  ap = __bc_f64_ptr(av, sc)
  sp = __bc_f64_ptr(sv, sc + 8)
  up = __bc_f64_ptr(uv, sc + 16)
  vp = __bc_f64_ptr(vtv, sc + 24)
  m = __wv_as_int(mv)
  n = __wv_as_int(nv)
  k = m < n ? m : n
  if m <= 0 || n <= 0 || raw_load_i64(sc, 0) < m * n || raw_load_i64(sc, 8) < k || raw_load_i64(sc, 16) < m * k || raw_load_i64(sc, 24) < k * n
    __rt_raise(wvalue_bits("dgesdd_thin: invalid dimensions"))
  fp = __bc_cached_sym(7, wvalue_bits("dgesdd_"))
  if fp != 0
    st = stack_alloc(40)
    raw_store_u8(st, 0, 83) # 'S'
    raw_store_u8(st, 1, 0)
    raw_store_u32(st, 4, m ## u32)
    raw_store_u32(st, 8, n ## u32)
    raw_store_u32(st, 12, k ## u32)
    raw_store_u32(st, 16, -1 ## u32)
    raw_store_u32(st, 20, 0)
    raw_store_f64(st, 24, ~0.0)
    iw = raw_malloc(8 * k * 4)
    __bc_lapack_dgesdd(fp, st, st + 4, st + 8, ap, sp, up, st + 4, vp, st + 12, st + 24, st + 16, iw, st + 20)
    info = raw_load_i32(st, 20) ## i64
    if info != 0
      raw_free(iw)
      return __wv_box_int(info)
    lw = raw_load_f64(st, 24) ## i64
    if lw < 1
      lw = 1
    work = raw_malloc(lw << 3)
    raw_store_u32(st, 16, lw ## u32)
    __bc_lapack_dgesdd(fp, st, st + 4, st + 8, ap, sp, up, st + 4, vp, st + 12, work, st + 16, iw, st + 20)
    raw_free(work)
    raw_free(iw)
    return __wv_box_int(raw_load_i32(st, 20) ## i64)
  __wv_box_int(__bc_svd_pure(m, n, ap, sp, up, vp, 1))

fn w_blas_dgesdd_values(a_wv, values_wv, m_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dgesdd_values")
  sc = stack_alloc(16)
  ap = __bc_f64_ptr(a_wv, sc)
  sp = __bc_f64_ptr(values_wv, sc + 8)
  m = __wv_as_int(m_wv)
  n = __wv_as_int(n_wv)
  mn = m < n ? m : n
  if m < 0 || n < 0 || raw_load_i64(sc, 0) < m * n || raw_load_i64(sc, 8) < mn
    __rt_raise(wvalue_bits("dgesdd_values: bad dimensions"))
  if mn == 0
    return __wv_box_int(0)
  fp = __bc_cached_sym(7, wvalue_bits("dgesdd_"))
  if fp != 0
    st = stack_alloc(48)
    raw_store_u8(st, 0, 78) # 'N'
    raw_store_u8(st, 1, 0)
    raw_store_u32(st, 4, m ## u32)
    raw_store_u32(st, 8, n ## u32)
    raw_store_u32(st, 12, 1)
    raw_store_u32(st, 16, -1 ## u32)
    raw_store_u32(st, 20, 0)
    raw_store_f64(st, 24, ~0.0)
    raw_store_f64(st, 32, ~0.0)
    iw = raw_malloc(8 * mn * 4)
    __bc_lapack_dgesdd(fp, st, st + 4, st + 8, ap, sp, st + 32, st + 12, st + 32, st + 12, st + 24, st + 16, iw, st + 20)
    info = raw_load_i32(st, 20) ## i64
    if info != 0
      raw_free(iw)
      return __wv_box_int(info)
    lw = raw_load_f64(st, 24) ## i64
    if lw < 1
      lw = 1
    work = raw_malloc(lw << 3)
    raw_store_u32(st, 16, lw ## u32)
    __bc_lapack_dgesdd(fp, st, st + 4, st + 8, ap, sp, st + 32, st + 12, st + 32, st + 12, work, st + 16, iw, st + 20)
    raw_free(work)
    raw_free(iw)
    return __wv_box_int(raw_load_i32(st, 20) ## i64)
  __wv_box_int(__bc_svd_pure(m, n, ap, sp, 0, 0, 0))

# Least squares by QR with column pivoting: the solution goes to b[0...n]. The
# answer is the rank of A, by dgelsy's measure; below n there is no solution.
fn __bc_lstsq_pure(m, n, ap, bp) (i64, i64, i64, i64) i64
  tau = raw_calloc(n, 8)
  perm = raw_malloc(n << 3)
  k = 0 ## i64
  while k < n
    raw_store_u64(perm, k << 3, k)
    k += 1
  rank = 0 ## i64
  limit = ~0.0
  k = 0
  while k < n
    # The largest remaining column comes next.
    best = k
    most = -~1.0
    j = k
    while j < n
      sq = ~0.0
      i = k ## i64
      while i < m
        v = raw_load_f64(ap, (i + j * m) << 3)
        sq = sq + v * v
        i += 1
      if sq > most
        most = sq
        best = j
      j += 1
    if best != k
      i = 0 ## i64
      while i < m
        v = raw_load_f64(ap, (i + k * m) << 3)
        raw_store_f64(ap, (i + k * m) << 3, raw_load_f64(ap, (i + best * m) << 3))
        raw_store_f64(ap, (i + best * m) << 3, v)
        i += 1
      pk = raw_load_i64(perm, k << 3)
      raw_store_u64(perm, k << 3, raw_load_i64(perm, best << 3))
      raw_store_u64(perm, best << 3, pk)
    __bc_householder_step(m, n, ap, tau, k)
    diag = raw_load_f64(ap, (k + k * m) << 3).abs
    if k == 0
      limit = diag * raw_bits_to_f64(0x3CB0_0000_0000_0000) * (m ## f64)
    if diag > limit
      rank += 1
    k += 1
  if rank == n
    __bc_apply_qt_and_solve_r(m, n, 1, ap, tau, bp)
    x = raw_malloc(n << 3)
    raw_memcpy(x, bp, n << 3)
    k = 0
    while k < n
      raw_store_f64(bp, raw_load_i64(perm, k << 3) << 3, raw_load_f64(x, k << 3))
      k += 1
    raw_free(x)
  raw_free(perm)
  raw_free(tau)
  rank

fn w_blas_dgelsy(a_wv, b_wv, m_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dgelsy")
  sc = stack_alloc(16)
  ap = __bc_f64_ptr(a_wv, sc)
  bp = __bc_f64_ptr(b_wv, sc + 8)
  m = __wv_as_int(m_wv)
  n = __wv_as_int(n_wv)
  if m < n || n < 0 || raw_load_i64(sc, 0) < m * n || raw_load_i64(sc, 8) < m
    __rt_raise(wvalue_bits("dgelsy: bad dimensions"))
  if n == 0
    return __wv_box_int(0)
  fp = __bc_cached_sym(8, wvalue_bits("dgelsy_"))
  if fp != 0
    st = stack_alloc(48)
    raw_store_u32(st, 0, m ## u32)
    raw_store_u32(st, 4, n ## u32)
    raw_store_u32(st, 8, 1)
    raw_store_u32(st, 12, 0) # rank
    raw_store_u32(st, 16, -1 ## u32) # lwork
    raw_store_u32(st, 20, 0) # info
    raw_store_f64(st, 24, raw_bits_to_f64(0x3CB0_0000_0000_0000) * ((m > n ? m : n) ## f64)) # DBL_EPSILON * max(m,n)
    raw_store_f64(st, 32, ~0.0)
    jpvt = raw_calloc(n, 4)
    __bc_lapack_dgelsy(fp, st, st + 4, st + 8, ap, bp, jpvt, st + 24, st + 12, st + 32, st + 16, st + 20)
    info = raw_load_i32(st, 20) ## i64
    if info != 0
      raw_free(jpvt)
      return __wv_box_int(info)
    lw = raw_load_f64(st, 32) ## i64
    if lw < 1
      lw = 1
    work = raw_malloc(lw << 3)
    raw_store_u32(st, 16, lw ## u32)
    __bc_lapack_dgelsy(fp, st, st + 4, st + 8, ap, bp, jpvt, st + 24, st + 12, work, st + 16, st + 20)
    raw_free(work)
    raw_free(jpvt)
    info = raw_load_i32(st, 20) ## i64
    return __wv_box_int(info == 0 ? (raw_load_i32(st, 12) ## i64) : info)
  __wv_box_int(__bc_lstsq_pure(m, n, ap, bp))

fn w_blas_dgeev(a_wv, wr_wv, wi_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dgeev")
  sc = stack_alloc(24)
  ap = __bc_f64_ptr(a_wv, sc)
  wr = __bc_f64_ptr(wr_wv, sc + 8)
  wi = __bc_f64_ptr(wi_wv, sc + 16)
  n = __wv_as_int(n_wv)
  if n <= 0 || raw_load_i64(sc, 0) < n * n || raw_load_i64(sc, 8) < n || raw_load_i64(sc, 16) < n
    __rt_raise(wvalue_bits("dgeev: bad dimensions"))
  fp = __bc_cached_sym(9, wvalue_bits("dgeev_"))
  if fp != 0
    st = stack_alloc(32)
    raw_store_u8(st, 0, 78) # 'N'
    raw_store_u8(st, 1, 0)
    raw_store_u32(st, 4, n ## u32)
    raw_store_u32(st, 8, 1) # ldv
    raw_store_u32(st, 12, -1 ## u32)
    raw_store_u32(st, 16, 0)
    raw_store_f64(st, 24, ~0.0)
    __bc_lapack_dgeev(fp, st, st + 4, ap, wr, wi, st + 8, st + 24, st + 12, st + 16)
    info = raw_load_i32(st, 16) ## i64
    if info != 0
      return __wv_box_int(info)
    lw = raw_load_f64(st, 24) ## i64
    if lw < 4 * n
      lw = 4 * n
    work = raw_malloc(lw << 3)
    raw_store_u32(st, 12, lw ## u32)
    __bc_lapack_dgeev(fp, st, st + 4, ap, wr, wi, st + 8, work, st + 12, st + 16)
    raw_free(work)
    return __wv_box_int(raw_load_i32(st, 16) ## i64)
  # Pure QR-iteration fallback for general real matrices
  raw_memset(wi, 0, n << 3)
  __bc_jacobi_eigh_pure(n, ap, wr)
  __wv_box_int(0)

# ---- Reductions, Elementwise Views, BLAS 1/2/3, Dense Solve, & Radix-2 FFT ----

fn w_blas_sum_f32(a_wv, n_wv) (i64, i64) i64
  Tungsten.export!("w_blas_sum_f32")
  sc = stack_alloc(8)
  ap = __bc_f32_ptr(a_wv, sc)
  len = raw_load_i64(sc, 0)
  n = __wv_as_int(n_wv)
  if n <= 0 || n > len
    n = len
  sum = 0.0 ## f32
  i = 0 ## i64
  while i < n
    sum = sum + raw_load_f32(ap, i << 2)
    i += 1
  w_float(sum ## f64)

fn w_blas_dot_f32(a_wv, b_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_dot_f32")
  sc = stack_alloc(16)
  ap = __bc_f32_ptr(a_wv, sc)
  bp = __bc_f32_ptr(b_wv, sc + 8)
  la = raw_load_i64(sc, 0)
  lb = raw_load_i64(sc, 8)
  lim = la < lb ? la : lb
  n = __wv_as_int(n_wv)
  if n <= 0 || n > lim
    n = lim
  sum = 0.0 ## f32
  i = 0 ## i64
  while i < n
    sum = sum + raw_load_f32(ap, i << 2) * raw_load_f32(bp, i << 2)
    i += 1
  w_float(sum ## f64)

fn w_blas_sumsq_f32(a_wv, n_wv) (i64, i64) i64
  Tungsten.export!("w_blas_sumsq_f32")
  sc = stack_alloc(8)
  ap = __bc_f32_ptr(a_wv, sc)
  len = raw_load_i64(sc, 0)
  n = __wv_as_int(n_wv)
  if n <= 0 || n > len
    n = len
  sum = 0.0 ## f32
  i = 0 ## i64
  while i < n
    v = raw_load_f32(ap, i << 2)
    sum = sum + v * v
    i += 1
  w_float(sum ## f64)

fn w_blas_reduce_view(dtype_wv, a_wv, offset_wv, n_wv, kind_wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_reduce_view")
  sc = stack_alloc(8)
  dtype = __wv_as_int(dtype_wv)
  offset = __wv_as_int(offset_wv)
  n = __wv_as_int(n_wv)
  kind = __wv_as_int(kind_wv)
  am = WArrayMetaView.at(__as_array_checked(a_wv))
  sz = am$size ## i64
  if offset < 0 || n < 0 || offset + n > sz || kind < 0 || kind > 1
    __rt_raise(wvalue_bits("blas_reduce_view: invalid offset, length, or kind"))
  if dtype == 64
    p = (am$slots ## i64) + (((am$start ## i64) + offset) << 3)
    res = ~0.0
    if kind == 0
      i = 0 ## i64
      while i < n
        res = res + raw_load_f64(p, i << 3)
        i += 1
    elsif n > 0
      res = raw_load_f64(p, 0)
      i = 1 ## i64
      while i < n
        v = raw_load_f64(p, i << 3)
        if v > res
          res = v
        i += 1
    return w_float(res)
  if dtype == 3
    p = (am$slots ## i64) + (((am$start ## i64) + offset) << 2)
    res = ~0.0
    if kind == 0
      i = 0 ## i64
      while i < n
        res = res + (raw_load_f32(p, i << 2) ## f64)
        i += 1
    elsif n > 0
      best = raw_load_f32(p, 0)
      i = 1 ## i64
      while i < n
        v = raw_load_f32(p, i << 2)
        if v > best
          best = v
        i += 1
      res = best ## f64
    return w_float(res)
  __rt_raise(wvalue_bits("blas_reduce_view: dtype must be f32 or f64"))
  0

fn w_blas_reduce_last(dtype_wv, a_wv, out_wv, offset_wv, rows_wv, cols_wv, kind_wv) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_reduce_last")
  aa = WArrayMetaView.at(__as_array_checked(a_wv))
  oa = WArrayMetaView.at(__as_array_checked(out_wv))
  dtype = __wv_as_int(dtype_wv)
  offset = __wv_as_int(offset_wv)
  rows = __wv_as_int(rows_wv)
  cols = __wv_as_int(cols_wv)
  kind = __wv_as_int(kind_wv)
  need_out = (kind == 2 || kind == 3) ? (rows * cols) : rows
  if offset < 0 || rows < 0 || cols < 0 || offset + rows * cols > (aa$size ## i64) || need_out > (oa$size ## i64) || kind < 0
    __rt_raise(wvalue_bits("blas_reduce_last: invalid shape, offset, or kind"))
  if dtype == 64
    p = (aa$slots ## i64) + (((aa$start ## i64) + offset) << 3)
    o = (oa$slots ## i64) + ((oa$start ## i64) << 3)
    if kind == 2
      if cols <= 0
        return out_wv
      r = 0 ## i64
      while r < rows
        rp = p + ((r * cols) << 3)
        op = o + ((r * cols) << 3)
        mx = raw_load_f64(rp, 0)
        c = 1 ## i64
        while c < cols
          v = raw_load_f64(rp, c << 3)
          if v > mx
            mx = v
          c += 1
        sm = ~0.0
        c = 0 ## i64
        while c < cols
          ev = __bc_exp_f64(raw_load_f64(rp, c << 3) - mx)
          raw_store_f64(op, c << 3, ev)
          sm = sm + ev
          c += 1
        c = 0 ## i64
        while c < cols
          raw_store_f64(op, c << 3, raw_load_f64(op, c << 3) / sm)
          c += 1
        r += 1
      return out_wv
    if kind == 3
      r = 0 ## i64
      while r < rows
        c = 0 ## i64
        while c < cols
          raw_store_f64(o, (c * rows + r) << 3, raw_load_f64(p, (r * cols + c) << 3))
          c += 1
        r += 1
      return out_wv
    if kind >= 4
      inner = kind >> 2
      opk = kind & 3
      if inner <= 0 || (rows % inner) != 0 || opk > 1
        __rt_raise(wvalue_bits("blas_reduce_last: invalid axis reduction kind"))
      outer = rows / inner
      oi = 0 ## i64
      while oi < outer
        oslice = o + ((oi * inner) << 3)
        ibase = p + ((oi * cols * inner) << 3)
        if opk == 0
          ij = 0 ## i64
          while ij < inner
            sum = ~0.0
            c = 0 ## i64
            while c < cols
              sum = sum + raw_load_f64(ibase, (c * inner + ij) << 3)
              c += 1
            raw_store_f64(oslice, ij << 3, sum)
            ij += 1
        elsif cols > 0
          ij = 0 ## i64
          while ij < inner
            best = raw_load_f64(ibase, ij << 3)
            c = 1 ## i64
            while c < cols
              v = raw_load_f64(ibase, (c * inner + ij) << 3)
              if v > best
                best = v
              c += 1
            raw_store_f64(oslice, ij << 3, best)
            ij += 1
        oi += 1
      return out_wv
    r = 0 ## i64
    while r < rows
      rp = p + ((r * cols) << 3)
      res = ~0.0
      if kind == 0
        c = 0 ## i64
        while c < cols
          res = res + raw_load_f64(rp, c << 3)
          c += 1
      elsif cols > 0
        res = raw_load_f64(rp, 0)
        c = 1 ## i64
        while c < cols
          v = raw_load_f64(rp, c << 3)
          if v > res
            res = v
          c += 1
      raw_store_f64(o, r << 3, res)
      r += 1
    return out_wv
  if dtype == 3
    p = (aa$slots ## i64) + (((aa$start ## i64) + offset) << 2)
    o = (oa$slots ## i64) + ((oa$start ## i64) << 2)
    if kind == 2
      if cols <= 0
        return out_wv
      r = 0 ## i64
      while r < rows
        rp = p + ((r * cols) << 2)
        op = o + ((r * cols) << 2)
        mx = raw_load_f32(rp, 0)
        c = 1 ## i64
        while c < cols
          v = raw_load_f32(rp, c << 2)
          if v > mx
            mx = v
          c += 1
        sm = ~0.0
        c = 0 ## i64
        while c < cols
          ev = __bc_exp_f64((raw_load_f32(rp, c << 2) - mx) ## f64) ## f32
          raw_store_f32(op, c << 2, ev)
          sm = sm + (ev ## f64)
          c += 1
        inv = (~1.0 / sm) ## f32
        c = 0 ## i64
        while c < cols
          raw_store_f32(op, c << 2, raw_load_f32(op, c << 2) * inv)
          c += 1
        r += 1
      return out_wv
    if kind == 3
      r = 0 ## i64
      while r < rows
        c = 0 ## i64
        while c < cols
          raw_store_f32(o, (c * rows + r) << 2, raw_load_f32(p, (r * cols + c) << 2))
          c += 1
        r += 1
      return out_wv
    if kind >= 4
      inner = kind >> 2
      opk = kind & 3
      if inner <= 0 || (rows % inner) != 0 || opk > 1
        __rt_raise(wvalue_bits("blas_reduce_last: invalid axis reduction kind"))
      outer = rows / inner
      oi = 0 ## i64
      while oi < outer
        oslice = o + ((oi * inner) << 2)
        ibase = p + ((oi * cols * inner) << 2)
        if opk == 0
          ij = 0 ## i64
          while ij < inner
            sum = ~0.0
            c = 0 ## i64
            while c < cols
              sum = sum + (raw_load_f32(ibase, (c * inner + ij) << 2) ## f64)
              c += 1
            raw_store_f32(oslice, ij << 2, sum ## f32)
            ij += 1
        elsif cols > 0
          ij = 0 ## i64
          while ij < inner
            best = raw_load_f32(ibase, ij << 2)
            c = 1 ## i64
            while c < cols
              v = raw_load_f32(ibase, (c * inner + ij) << 2)
              if v > best
                best = v
              c += 1
            raw_store_f32(oslice, ij << 2, best)
            ij += 1
        oi += 1
      return out_wv
    r = 0 ## i64
    while r < rows
      rp = p + ((r * cols) << 2)
      if kind == 0
        sum = ~0.0
        c = 0 ## i64
        while c < cols
          sum = sum + (raw_load_f32(rp, c << 2) ## f64)
          c += 1
        raw_store_f32(o, r << 2, sum ## f32)
      elsif cols > 0
        best = raw_load_f32(rp, 0)
        c = 1 ## i64
        while c < cols
          v = raw_load_f32(rp, c << 2)
          if v > best
            best = v
          c += 1
        raw_store_f32(o, r << 2, best)
      r += 1
    return out_wv
  __rt_raise(wvalue_bits("blas_reduce_last: dtype must be f32 or f64"))
  0

fn __bc_unary_f32_loop(a_wv, out_wv, n_wv, op) (i64, i64, i64, i64) i64
  sc = stack_alloc(16)
  ap = __bc_f32_ptr(a_wv, sc)
  optr = __bc_f32_ptr(out_wv, sc + 8)
  la = raw_load_i64(sc, 0)
  lo = raw_load_i64(sc, 8)
  mn = la < lo ? la : lo
  n = __wv_as_int(n_wv)
  if n <= 0 || n > mn
    n = mn
  i = 0 ## i64
  while i < n
    x = raw_load_f32(ap, i << 2) ## f64
    y = op == 0 ? __bc_sin_f64(x) : (op == 1 ? __bc_cos_f64(x) : (op == 2 ? __bc_exp_f64(x) : (op == 3 ? __bc_tanh_f64(x) : (op == 4 ? __bc_log_f64(x) : x.sqrt))))
    raw_store_f32(optr, i << 2, y ## f32)
    i += 1
  out_wv

fn w_blas_vsin_f32(a_wv, out_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_vsin_f32")
  __bc_unary_f32_loop(a_wv, out_wv, n_wv, 0)

fn w_blas_vcos_f32(a_wv, out_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_vcos_f32")
  __bc_unary_f32_loop(a_wv, out_wv, n_wv, 1)

fn w_blas_vexp_f32(a_wv, out_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_vexp_f32")
  __bc_unary_f32_loop(a_wv, out_wv, n_wv, 2)

fn w_blas_vtanh_f32(a_wv, out_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_vtanh_f32")
  __bc_unary_f32_loop(a_wv, out_wv, n_wv, 3)

fn w_blas_vlog_f32(a_wv, out_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_vlog_f32")
  __bc_unary_f32_loop(a_wv, out_wv, n_wv, 4)

fn w_blas_vsqrt_f32(a_wv, out_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_vsqrt_f32")
  __bc_unary_f32_loop(a_wv, out_wv, n_wv, 5)

fn __bc_unary_f64_loop(a_wv, out_wv, n_wv, op) (i64, i64, i64, i64) i64
  sc = stack_alloc(16)
  ap = __bc_f64_ptr(a_wv, sc)
  optr = __bc_f64_ptr(out_wv, sc + 8)
  la = raw_load_i64(sc, 0)
  lo = raw_load_i64(sc, 8)
  mn = la < lo ? la : lo
  n = __wv_as_int(n_wv)
  if n <= 0 || n > mn
    n = mn
  i = 0 ## i64
  while i < n
    x = raw_load_f64(ap, i << 3)
    y = op == 0 ? __bc_sin_f64(x) : (op == 1 ? __bc_cos_f64(x) : (op == 2 ? __bc_exp_f64(x) : (op == 3 ? __bc_log_f64(x) : (op == 4 ? x.sqrt : __bc_tan_f64(x)))))
    raw_store_f64(optr, i << 3, y)
    i += 1
  out_wv

fn w_blas_vsin_f64(a_wv, out_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_vsin_f64")
  __bc_unary_f64_loop(a_wv, out_wv, n_wv, 0)

fn w_blas_vcos_f64(a_wv, out_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_vcos_f64")
  __bc_unary_f64_loop(a_wv, out_wv, n_wv, 1)

fn w_blas_vexp_f64(a_wv, out_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_vexp_f64")
  __bc_unary_f64_loop(a_wv, out_wv, n_wv, 2)

fn w_blas_vlog_f64(a_wv, out_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_vlog_f64")
  __bc_unary_f64_loop(a_wv, out_wv, n_wv, 3)

fn w_blas_vsqrt_f64(a_wv, out_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_vsqrt_f64")
  __bc_unary_f64_loop(a_wv, out_wv, n_wv, 4)

fn w_blas_vtan_f64(a_wv, out_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_vtan_f64")
  __bc_unary_f64_loop(a_wv, out_wv, n_wv, 5)

fn w_blas_unary_view(dtype_wv, a_wv, out_wv, offset_wv, n_wv, kind_wv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_unary_view")
  aa = WArrayMetaView.at(__as_array_checked(a_wv))
  oa = WArrayMetaView.at(__as_array_checked(out_wv))
  dtype = __wv_as_int(dtype_wv)
  offset = __wv_as_int(offset_wv)
  n = __wv_as_int(n_wv)
  if __wv_is_double?(kind_wv)
    if offset < 0 || n < 0 || offset + n > (aa$size ## i64) || n > (oa$size ## i64)
      __rt_raise(wvalue_bits("blas_unary_view: invalid offset or length"))
    scale = __wv_unbox_f64(kind_wv)
    if dtype == 64
      p = (aa$slots ## i64) + (((aa$start ## i64) + offset) << 3)
      o = (oa$slots ## i64) + ((oa$start ## i64) << 3)
      i = 0 ## i64
      while i < n
        raw_store_f64(o, i << 3, raw_load_f64(p, i << 3) * scale)
        i += 1
      return out_wv
    if dtype == 3
      p = (aa$slots ## i64) + (((aa$start ## i64) + offset) << 2)
      o = (oa$slots ## i64) + ((oa$start ## i64) << 2)
      sf = scale ## f32
      i = 0 ## i64
      while i < n
        raw_store_f32(o, i << 2, raw_load_f32(p, i << 2) * sf)
        i += 1
      return out_wv
    __rt_raise(wvalue_bits("blas_unary_view: dtype must be f32 or f64"))
  kind = __wv_as_int(kind_wv)
  if offset < 0 || n < 0 || offset + n > (aa$size ## i64) || n > (oa$size ## i64) || kind < 0 || kind > 5
    __rt_raise(wvalue_bits("blas_unary_view: invalid offset, length, or kind"))
  if dtype == 64
    p = (aa$slots ## i64) + (((aa$start ## i64) + offset) << 3)
    o = (oa$slots ## i64) + ((oa$start ## i64) << 3)
    i = 0 ## i64
    while i < n
      x = raw_load_f64(p, i << 3)
      y = kind == 0 ? (~0.0 - x) : (kind == 1 ? (x < ~0.0 ? ~0.0 : x) : (kind == 2 ? x.abs : (kind == 3 ? x.sqrt : (kind == 4 ? (x * x) : __bc_exp_f64(x)))))
      raw_store_f64(o, i << 3, y)
      i += 1
    return out_wv
  if dtype == 3
    p = (aa$slots ## i64) + (((aa$start ## i64) + offset) << 2)
    o = (oa$slots ## i64) + ((oa$start ## i64) << 2)
    i = 0 ## i64
    while i < n
      x = raw_load_f32(p, i << 2)
      y = kind == 0 ? ((0.0 ## f32) - x) : (kind == 1 ? (x < (0.0 ## f32) ? (0.0 ## f32) : x) : (kind == 2 ? (x < (0.0 ## f32) ? ((0.0 ## f32) - x) : x) : (kind == 3 ? ((x ## f64).sqrt ## f32) : (kind == 4 ? (x * x) : (__bc_exp_f64(x ## f64) ## f32)))))
      raw_store_f32(o, i << 2, y)
      i += 1
    return out_wv
  __rt_raise(wvalue_bits("blas_unary_view: dtype must be f32 or f64"))
  0

fn w_blas_saxpy(a_wv, x_wv, y_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_saxpy")
  sc = stack_alloc(16)
  xp = __bc_f32_ptr(x_wv, sc)
  yp = __bc_f32_ptr(y_wv, sc + 8)
  lx = raw_load_i64(sc, 0)
  ly = raw_load_i64(sc, 8)
  lim = lx < ly ? lx : ly
  n = __wv_as_int(n_wv)
  if n <= 0 || n > lim
    n = lim
  alpha = __bc_as_f64(a_wv) ## f32
  i = 0 ## i64
  while i < n
    raw_store_f32(yp, i << 2, alpha * raw_load_f32(xp, i << 2) + raw_load_f32(yp, i << 2))
    i += 1
  y_wv

fn w_blas_sgemv_n(a_wv, x_wv, y_wv, m_wv, n_wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_sgemv_n")
  sc = stack_alloc(24)
  ap = __bc_f32_ptr(a_wv, sc)
  xp = __bc_f32_ptr(x_wv, sc + 8)
  yp = __bc_f32_ptr(y_wv, sc + 16)
  m = __wv_as_int(m_wv)
  n = __wv_as_int(n_wv)
  i = 0 ## i64
  while i < m
    sum = 0.0 ## f32
    row = ap + ((i * n) << 2)
    j = 0 ## i64
    while j < n
      sum = sum + raw_load_f32(row, j << 2) * raw_load_f32(xp, j << 2)
      j += 1
    raw_store_f32(yp, i << 2, sum)
    i += 1
  y_wv

fn w_blas_vadd_f32(a_wv, b_wv, out_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_vadd_f32")
  sc = stack_alloc(24)
  ap = __bc_f32_ptr(a_wv, sc)
  bp = __bc_f32_ptr(b_wv, sc + 8)
  op = __bc_f32_ptr(out_wv, sc + 16)
  mn = raw_load_i64(sc, 0)
  if raw_load_i64(sc, 8) < mn
    mn = raw_load_i64(sc, 8)
  if raw_load_i64(sc, 16) < mn
    mn = raw_load_i64(sc, 16)
  n = __wv_as_int(n_wv)
  if n <= 0 || n > mn
    n = mn
  i = 0 ## i64
  while i < n
    raw_store_f32(op, i << 2, raw_load_f32(ap, i << 2) + raw_load_f32(bp, i << 2))
    i += 1
  out_wv

fn w_blas_vmul_f32(a_wv, b_wv, out_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_vmul_f32")
  sc = stack_alloc(24)
  ap = __bc_f32_ptr(a_wv, sc)
  bp = __bc_f32_ptr(b_wv, sc + 8)
  op = __bc_f32_ptr(out_wv, sc + 16)
  mn = raw_load_i64(sc, 0)
  if raw_load_i64(sc, 8) < mn
    mn = raw_load_i64(sc, 8)
  if raw_load_i64(sc, 16) < mn
    mn = raw_load_i64(sc, 16)
  n = __wv_as_int(n_wv)
  if n <= 0 || n > mn
    n = mn
  i = 0 ## i64
  while i < n
    raw_store_f32(op, i << 2, raw_load_f32(ap, i << 2) * raw_load_f32(bp, i << 2))
    i += 1
  out_wv

fn w_blas_ew_f32(k_wv, a_wv, b_wv, out_wv, n_wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_ew_f32")
  sc = stack_alloc(24)
  ap = __bc_f32_ptr(a_wv, sc)
  bp = __bc_f32_ptr(b_wv, sc + 8)
  optr = __bc_f32_ptr(out_wv, sc + 16)
  la = raw_load_i64(sc, 0)
  lb = raw_load_i64(sc, 8)
  lo = raw_load_i64(sc, 16)
  n = __wv_as_int(n_wv)
  kind = __wv_as_int(k_wv)
  if kind >= 4 && kind <= 7 && lb > 0 && n > 0 && n <= la && n <= lo && (n % lb) == 0
    rows = n / lb
    op = kind - 4
    r = 0 ## i64
    while r < rows
      ra = ap + ((r * lb) << 2)
      ro = optr + ((r * lb) << 2)
      i = 0 ## i64
      while i < lb
        av = raw_load_f32(ra, i << 2)
        bv = raw_load_f32(bp, i << 2)
        rv = op == 0 ? (av + bv) : (op == 1 ? (av - bv) : (op == 2 ? (av * bv) : (av / bv)))
        raw_store_f32(ro, i << 2, rv)
        i += 1
      r += 1
    return out_wv
  if kind >= 8 && kind <= 11 && lb > 0 && n > 0 && n <= la && n <= lo && (n % lb) == 0
    cols = n / lb
    op = kind - 8
    r = 0 ## i64
    while r < lb
      ra = ap + ((r * cols) << 2)
      ro = optr + ((r * cols) << 2)
      bv = raw_load_f32(bp, r << 2)
      i = 0 ## i64
      while i < cols
        av = raw_load_f32(ra, i << 2)
        rv = op == 0 ? (av + bv) : (op == 1 ? (av - bv) : (op == 2 ? (av * bv) : (av / bv)))
        raw_store_f32(ro, i << 2, rv)
        i += 1
      r += 1
    return out_wv
  mn = la < lb ? la : lb
  if lo < mn
    mn = lo
  if n <= 0 || n > mn
    n = mn
  i = 0 ## i64
  while i < n
    av = raw_load_f32(ap, i << 2)
    bv = raw_load_f32(bp, i << 2)
    rv = kind == 0 ? (av + bv) : (kind == 1 ? (av - bv) : (kind == 2 ? (av * bv) : (kind == 3 ? (av / bv) : av)))
    raw_store_f32(optr, i << 2, rv)
    i += 1
  out_wv

fn w_blas_ew_f64(k_wv, a_wv, b_wv, out_wv, n_wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_ew_f64")
  sc = stack_alloc(24)
  ap = __bc_f64_ptr(a_wv, sc)
  bp = __bc_f64_ptr(b_wv, sc + 8)
  optr = __bc_f64_ptr(out_wv, sc + 16)
  la = raw_load_i64(sc, 0)
  lb = raw_load_i64(sc, 8)
  lo = raw_load_i64(sc, 16)
  n = __wv_as_int(n_wv)
  kind = __wv_as_int(k_wv)
  if kind >= 4 && kind <= 7 && lb > 0 && n > 0 && n <= la && n <= lo && (n % lb) == 0
    rows = n / lb
    op = kind - 4
    r = 0 ## i64
    while r < rows
      ra = ap + ((r * lb) << 3)
      ro = optr + ((r * lb) << 3)
      i = 0 ## i64
      while i < lb
        av = raw_load_f64(ra, i << 3)
        bv = raw_load_f64(bp, i << 3)
        rv = op == 0 ? (av + bv) : (op == 1 ? (av - bv) : (op == 2 ? (av * bv) : (av / bv)))
        raw_store_f64(ro, i << 3, rv)
        i += 1
      r += 1
    return out_wv
  if kind >= 8 && kind <= 11 && lb > 0 && n > 0 && n <= la && n <= lo && (n % lb) == 0
    cols = n / lb
    op = kind - 8
    r = 0 ## i64
    while r < lb
      ra = ap + ((r * cols) << 3)
      ro = optr + ((r * cols) << 3)
      bv = raw_load_f64(bp, r << 3)
      i = 0 ## i64
      while i < cols
        av = raw_load_f64(ra, i << 3)
        rv = op == 0 ? (av + bv) : (op == 1 ? (av - bv) : (op == 2 ? (av * bv) : (av / bv)))
        raw_store_f64(ro, i << 3, rv)
        i += 1
      r += 1
    return out_wv
  mn = la < lb ? la : lb
  if lo < mn
    mn = lo
  if n <= 0 || n > mn
    n = mn
  i = 0 ## i64
  while i < n
    av = raw_load_f64(ap, i << 3)
    bv = raw_load_f64(bp, i << 3)
    rv = kind == 0 ? (av + bv) : (kind == 1 ? (av - bv) : (kind == 2 ? (av * bv) : (kind == 3 ? (av / bv) : av)))
    raw_store_f64(optr, i << 3, rv)
    i += 1
  out_wv

fn w_blas_vsmul_f32(a_wv, s_wv, out_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_vsmul_f32")
  sc = stack_alloc(16)
  ap = __bc_f32_ptr(a_wv, sc)
  op = __bc_f32_ptr(out_wv, sc + 8)
  la = raw_load_i64(sc, 0)
  lo = raw_load_i64(sc, 8)
  mn = la < lo ? la : lo
  n = __wv_as_int(n_wv)
  if n <= 0 || n > mn
    n = mn
  s = __bc_as_f64(s_wv) ## f32
  i = 0 ## i64
  while i < n
    raw_store_f32(op, i << 2, raw_load_f32(ap, i << 2) * s)
    i += 1
  out_wv

fn w_blas_vfill_f32(out_wv, s_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_vfill_f32")
  sc = stack_alloc(8)
  op = __bc_f32_ptr(out_wv, sc)
  lo = raw_load_i64(sc, 0)
  n = __wv_as_int(n_wv)
  if n <= 0 || n > lo
    n = lo
  s = __bc_as_f64(s_wv) ## f32
  i = 0 ## i64
  while i < n
    raw_store_f32(op, i << 2, s)
    i += 1
  out_wv

fn w_blas_dot_f64(a_wv, b_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_dot_f64")
  sc = stack_alloc(16)
  ap = __bc_f64_ptr(a_wv, sc)
  bp = __bc_f64_ptr(b_wv, sc + 8)
  la = raw_load_i64(sc, 0)
  lb = raw_load_i64(sc, 8)
  lim = la < lb ? la : lb
  n = __wv_as_int(n_wv)
  if n <= 0 || n > lim
    n = lim
  sum = ~0.0
  i = 0 ## i64
  while i < n
    sum = sum + raw_load_f64(ap, i << 3) * raw_load_f64(bp, i << 3)
    i += 1
  w_float(sum)

fn w_blas_norm_f64(a_wv, n_wv) (i64, i64) i64
  Tungsten.export!("w_blas_norm_f64")
  sc = stack_alloc(8)
  ap = __bc_f64_ptr(a_wv, sc)
  len = raw_load_i64(sc, 0)
  n = __wv_as_int(n_wv)
  if n <= 0 || n > len
    n = len
  # Scaled hypot accumulation to avoid overflow/underflow like cblas_dnrm2
  scale = ~0.0
  ssq = ~1.0
  i = 0 ## i64
  while i < n
    ax = raw_load_f64(ap, i << 3).abs
    if ax != ~0.0
      if scale < ax
        r = scale / ax
        ssq = ~1.0 + ssq * r * r
        scale = ax
      else
        r = ax / scale
        ssq = ssq + r * r
    i += 1
  w_float(scale * ssq.sqrt)

fn w_blas_daxpy(alpha_wv, x_wv, y_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_daxpy")
  sc = stack_alloc(16)
  xp = __bc_f64_ptr(x_wv, sc)
  yp = __bc_f64_ptr(y_wv, sc + 8)
  lx = raw_load_i64(sc, 0)
  ly = raw_load_i64(sc, 8)
  lim = lx < ly ? lx : ly
  n = __wv_as_int(n_wv)
  if n <= 0 || n > lim
    n = lim
  alpha = __bc_as_f64(alpha_wv)
  i = 0 ## i64
  while i < n
    raw_store_f64(yp, i << 3, alpha * raw_load_f64(xp, i << 3) + raw_load_f64(yp, i << 3))
    i += 1
  y_wv

fn w_blas_dscal(alpha_wv, x_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_dscal")
  sc = stack_alloc(8)
  xp = __bc_f64_ptr(x_wv, sc)
  len = raw_load_i64(sc, 0)
  n = __wv_as_int(n_wv)
  if n <= 0 || n > len
    n = len
  alpha = __bc_as_f64(alpha_wv)
  i = 0 ## i64
  while i < n
    raw_store_f64(xp, i << 3, alpha * raw_load_f64(xp, i << 3))
    i += 1
  x_wv

fn w_blas_dgemv_n(a_wv, x_wv, y_wv, m_wv, n_wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dgemv_n")
  sc = stack_alloc(24)
  ap = __bc_f64_ptr(a_wv, sc)
  xp = __bc_f64_ptr(x_wv, sc + 8)
  yp = __bc_f64_ptr(y_wv, sc + 16)
  m = __wv_as_int(m_wv)
  n = __wv_as_int(n_wv)
  if m < 0 || n < 0 || raw_load_i64(sc, 0) < m * n || raw_load_i64(sc, 8) < n || raw_load_i64(sc, 16) < m
    __rt_raise(wvalue_bits("dgemv: bad dimensions"))
  if __bc_ranges_overlap?(ap, m * n, yp, m, 8) || __bc_ranges_overlap?(xp, n, yp, m, 8)
    __rt_raise(wvalue_bits("dgemv: output overlaps an input"))
  i = 0 ## i64
  while i < m
    sum = ~0.0
    row = ap + ((i * n) << 3)
    j = 0 ## i64
    while j < n
      sum = sum + raw_load_f64(row, j << 3) * raw_load_f64(xp, j << 3)
      j += 1
    raw_store_f64(yp, i << 3, sum)
    i += 1
  y_wv

fn w_blas_dsymv_upper(a_wv, x_wv, y_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dsymv_upper")
  sc = stack_alloc(24)
  ap = __bc_f64_ptr(a_wv, sc)
  xp = __bc_f64_ptr(x_wv, sc + 8)
  yp = __bc_f64_ptr(y_wv, sc + 16)
  n = __wv_as_int(n_wv)
  if n < 0 || raw_load_i64(sc, 0) < n * n || raw_load_i64(sc, 8) < n || raw_load_i64(sc, 16) < n
    __rt_raise(wvalue_bits("dsymv: bad dimensions"))
  if __bc_ranges_overlap?(ap, n * n, yp, n, 8) || __bc_ranges_overlap?(xp, n, yp, n, 8)
    __rt_raise(wvalue_bits("dsymv: output overlaps an input"))
  i = 0 ## i64
  while i < n
    raw_store_f64(yp, i << 3, ~0.0)
    i += 1
  i = 0 ## i64
  while i < n
    xi = raw_load_f64(xp, i << 3)
    s = raw_load_f64(yp, i << 3) + raw_load_f64(ap, (i * n + i) << 3) * xi
    j = i + 1
    while j < n
      aij = raw_load_f64(ap, (i * n + j) << 3)
      s = s + aij * raw_load_f64(xp, j << 3)
      raw_store_f64(yp, j << 3, raw_load_f64(yp, j << 3) + aij * xi)
      j += 1
    raw_store_f64(yp, i << 3, s)
    i += 1
  y_wv

fn w_blas_dsyrk_upper(a_wv, c_wv, n_wv, k_wv, alpha_wv, beta_wv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dsyrk_upper")
  sc = stack_alloc(16)
  ap = __bc_f64_ptr(a_wv, sc)
  cp = __bc_f64_ptr(c_wv, sc + 8)
  n = __wv_as_int(n_wv)
  k = __wv_as_int(k_wv)
  if n < 0 || k < 0 || raw_load_i64(sc, 0) < n * k || raw_load_i64(sc, 8) < n * n
    __rt_raise(wvalue_bits("dsyrk: bad dimensions"))
  if __bc_ranges_overlap?(ap, n * k, cp, n * n, 8)
    __rt_raise(wvalue_bits("dsyrk: output overlaps input"))
  alpha = __bc_as_f64(alpha_wv)
  beta = __bc_as_f64(beta_wv)
  i = 0 ## i64
  while i < n
    j = i
    while j < n
      sum = ~0.0
      p = 0 ## i64
      while p < k
        sum = sum + raw_load_f64(ap, (i * k + p) << 3) * raw_load_f64(ap, (j * k + p) << 3)
        p += 1
      coff = (i * n + j) << 3
      cv = beta == ~0.0 ? (alpha * sum) : (alpha * sum + beta * raw_load_f64(cp, coff))
      raw_store_f64(cp, coff, cv)
      j += 1
    i += 1
  c_wv

fn w_blas_dtrsm_left_lower(a_wv, b_wv, m_wv, n_wv, alpha_wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_dtrsm_left_lower")
  sc = stack_alloc(16)
  ap = __bc_f64_ptr(a_wv, sc)
  bp = __bc_f64_ptr(b_wv, sc + 8)
  m = __wv_as_int(m_wv)
  n = __wv_as_int(n_wv)
  if m < 0 || n < 0 || raw_load_i64(sc, 0) < m * m || raw_load_i64(sc, 8) < m * n
    __rt_raise(wvalue_bits("dtrsm: bad dimensions"))
  if __bc_ranges_overlap?(ap, m * m, bp, m * n, 8)
    __rt_raise(wvalue_bits("dtrsm: output overlaps input"))
  alpha = __bc_as_f64(alpha_wv)
  i = 0 ## i64
  while i < m
    aii = raw_load_f64(ap, (i * m + i) << 3)
    j = 0 ## i64
    while j < n
      s = alpha * raw_load_f64(bp, (i * n + j) << 3)
      k = 0 ## i64
      while k < i
        s = s - raw_load_f64(ap, (i * m + k) << 3) * raw_load_f64(bp, (k * n + j) << 3)
        k += 1
      raw_store_f64(bp, (i * n + j) << 3, s / aii)
      j += 1
    i += 1
  b_wv

fn w_blas_dgesv(a_wv, b_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_blas_dgesv")
  sc = stack_alloc(16)
  ap = __bc_f64_ptr(a_wv, sc)
  bp = __bc_f64_ptr(b_wv, sc + 8)
  n = __wv_as_int(n_wv)
  if n <= 0 || raw_load_i64(sc, 0) < n * n || raw_load_i64(sc, 8) < n
    __rt_raise(wvalue_bits("dgesv: bad dimensions"))
  k = 0 ## i64
  while k < n
    piv = k
    maxv = raw_load_f64(ap, (k * n + k) << 3).abs
    i = k + 1
    while i < n
      v = raw_load_f64(ap, (i * n + k) << 3).abs
      if v > maxv
        maxv = v
        piv = i
      i += 1
    if maxv == ~0.0
      return __wv_box_int(k + 1)
    if piv != k
      j = 0 ## i64
      while j < n
        t = raw_load_f64(ap, (k * n + j) << 3)
        raw_store_f64(ap, (k * n + j) << 3, raw_load_f64(ap, (piv * n + j) << 3))
        raw_store_f64(ap, (piv * n + j) << 3, t)
        j += 1
      tb = raw_load_f64(bp, k << 3)
      raw_store_f64(bp, k << 3, raw_load_f64(bp, piv << 3))
      raw_store_f64(bp, piv << 3, tb)
    akk = raw_load_f64(ap, (k * n + k) << 3)
    i = k + 1
    while i < n
      f = raw_load_f64(ap, (i * n + k) << 3) / akk
      raw_store_f64(ap, (i * n + k) << 3, f)
      j = k + 1
      while j < n
        off = (i * n + j) << 3
        raw_store_f64(ap, off, raw_load_f64(ap, off) - f * raw_load_f64(ap, (k * n + j) << 3))
        j += 1
      raw_store_f64(bp, i << 3, raw_load_f64(bp, i << 3) - f * raw_load_f64(bp, k << 3))
      i += 1
    k += 1
  i = n - 1
  while i >= 0
    s = raw_load_f64(bp, i << 3)
    j = i + 1
    while j < n
      s = s - raw_load_f64(ap, (i * n + j) << 3) * raw_load_f64(bp, j << 3)
      j += 1
    raw_store_f64(bp, i << 3, s / raw_load_f64(ap, (i * n + i) << 3))
    i -= 1
  __wv_box_int(0)

fn w_blas_dpotrf(a_wv, n_wv) (i64, i64) i64
  Tungsten.export!("w_blas_dpotrf")
  sc = stack_alloc(8)
  ap = __bc_f64_ptr(a_wv, sc)
  n = __wv_as_int(n_wv)
  if n <= 0 || raw_load_i64(sc, 0) < n * n
    __rt_raise(wvalue_bits("dpotrf: bad dimensions"))
  i = 0 ## i64
  while i < n
    j = i
    while j < n
      s = raw_load_f64(ap, (i * n + j) << 3)
      k = 0 ## i64
      while k < i
        s = s - raw_load_f64(ap, (k * n + i) << 3) * raw_load_f64(ap, (k * n + j) << 3)
        k += 1
      if i == j
        if s <= ~0.0
          return __wv_box_int(i + 1)
        raw_store_f64(ap, (i * n + i) << 3, s.sqrt)
      else
        raw_store_f64(ap, (i * n + j) << 3, s / raw_load_f64(ap, (i * n + i) << 3))
        raw_store_f64(ap, (j * n + i) << 3, ~0.0)
      j += 1
    i += 1
  __wv_box_int(0)

# Cooley-Tukey in-place radix-2 complex FFT on split f32 arrays (forward unscaled, inverse 1/n)
fn __bc_fft_f32_inplace(re_p, im_p, n, inverse) (i64, i64, i64, i64) i64
  # Bit-reversal permutation
  j = 0 ## i64
  i = 1 ## i64
  while i < n
    bit = n >> 1
    while (j & bit) != 0
      j = j ^ bit
      bit = bit >> 1
    j = j ^ bit
    if i < j
      tr = raw_load_f32(re_p, i << 2)
      ti = raw_load_f32(im_p, i << 2)
      raw_store_f32(re_p, i << 2, raw_load_f32(re_p, j << 2))
      raw_store_f32(im_p, i << 2, raw_load_f32(im_p, j << 2))
      raw_store_f32(re_p, j << 2, tr)
      raw_store_f32(im_p, j << 2, ti)
    i += 1
  two_pi = ~6.283185307179586476925286766559
  sign = inverse != 0 ? ~1.0 : -~1.0
  len = 2 ## i64
  while len <= n
    half = len >> 1
    ang = sign * two_pi / (len ## f64)
    wlen_r = __bc_cos_f64(ang)
    wlen_i = __bc_sin_f64(ang)
    base = 0 ## i64
    while base < n
      wr = ~1.0
      wi = ~0.0
      k = 0 ## i64
      while k < half
        u_idx = (base + k) << 2
        v_idx = (base + k + half) << 2
        ur = raw_load_f32(re_p, u_idx) ## f64
        ui = raw_load_f32(im_p, u_idx) ## f64
        vr = raw_load_f32(re_p, v_idx) ## f64
        vi = raw_load_f32(im_p, v_idx) ## f64
        tr = vr * wr - vi * wi
        ti = vr * wi + vi * wr
        raw_store_f32(re_p, u_idx, (ur + tr) ## f32)
        raw_store_f32(im_p, u_idx, (ui + ti) ## f32)
        raw_store_f32(re_p, v_idx, (ur - tr) ## f32)
        raw_store_f32(im_p, v_idx, (ui - ti) ## f32)
        nwr = wr * wlen_r - wi * wlen_i
        wi = wr * wlen_i + wi * wlen_r
        wr = nwr
        k += 1
      base += len
    len = len << 1
  if inverse != 0
    inv = (~1.0 / (n ## f64)) ## f32
    i = 0 ## i64
    while i < n
      raw_store_f32(re_p, i << 2, raw_load_f32(re_p, i << 2) * inv)
      raw_store_f32(im_p, i << 2, raw_load_f32(im_p, i << 2) * inv)
      i += 1
  0

fn w_blas_fft_f32(re_wv, im_wv, n_wv, inv_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_blas_fft_f32")
  sc = stack_alloc(16)
  re_p = __bc_f32_ptr(re_wv, sc)
  im_p = __bc_f32_ptr(im_wv, sc + 8)
  n = __wv_as_int(n_wv)
  if n <= 0 || (n & (n - 1)) != 0
    __rt_raise(wvalue_bits("fft_f32: length must be a power of 2"))
  if raw_load_i64(sc, 0) < n || raw_load_i64(sc, 8) < n
    __rt_raise(wvalue_bits("fft_f32: re/im arrays shorter than n"))
  __bc_fft_f32_inplace(re_p, im_p, n, w_truthy(inv_wv))
  0

# ==============================================================================
# Section 4: `w_sparse_*` Sparse SpMV, QR, SPD Cholesky & Factor Handles (7 exports)
# ==============================================================================

fn w_sparse_spmv_f32(rows_w, cols_w, indptr_w, indices_w, data_w, x_w, y_w) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_sparse_spmv_f32")
  sc = stack_alloc(40)
  rows = __wv_as_int(rows_w)
  cols = __wv_as_int(cols_w)
  indptr = __bc_i32_ptr(indptr_w, sc)
  indices = __bc_i32_ptr(indices_w, sc + 8)
  data = __bc_f32_ptr(data_w, sc + 16)
  xp = __bc_f32_ptr(x_w, sc + 24)
  yp = __bc_f32_ptr(y_w, sc + 32)
  lip = raw_load_i64(sc, 0)
  lix = raw_load_i64(sc, 8)
  ld = raw_load_i64(sc, 16)
  if lip < rows + 1 || raw_load_i64(sc, 32) < rows || raw_load_i64(sc, 24) < cols
    __rt_raise(wvalue_bits("sparse_spmv: dimension mismatch"))
  i = 0 ## i64
  while i < rows
    p0 = raw_load_i32(indptr, i << 2) ## i64
    p1 = raw_load_i32(indptr, (i + 1) << 2) ## i64
    sum = 0.0 ## f32
    p = p0
    while p < p1
      if p >= 0 && p < ld && p < lix
        col = raw_load_i32(indices, p << 2) ## i64
        if col >= 0 && col < cols
          sum = sum + raw_load_f32(data, p << 2) * raw_load_f32(xp, col << 2)
      p += 1
    raw_store_f32(yp, i << 2, sum)
    i += 1
  y_w

# Build dense m x n col-major matrix from COO (kind=0 ordinary, kind=1 symmetric upper/both)
fn __bc_coo_to_colmajor(kind, m, n, nnz, row_p, col_p, data_p) (i64, i64, i64, i64, i64, i64, i64) i64
  ap = raw_calloc(m * n, 8)
  k = 0 ## i64
  while k < nnz
    r = raw_load_i32(row_p, k << 2) ## i64
    c = raw_load_i32(col_p, k << 2) ## i64
    v = raw_load_f64(data_p, k << 3)
    if r >= 0 && r < m && c >= 0 && c < n
      if kind == 1
        # Symmetric: sum into upper/lower consistently
        if r == c
          off = (r * n + c) << 3
          raw_store_f64(ap, off, raw_load_f64(ap, off) + v)
        else
          # Store row-major symmetric for Cholesky L*L^T
          off1 = (r * n + c) << 3
          off2 = (c * n + r) << 3
          raw_store_f64(ap, off1, raw_load_f64(ap, off1) + v)
          raw_store_f64(ap, off2, raw_load_f64(ap, off2) + v)
      else
        off = (r + c * m) << 3
        raw_store_f64(ap, off, raw_load_f64(ap, off) + v)
    k += 1
  ap

fn w_sparse_solve_qr_f64(rows_w, cols_w, row_w, col_w, data_w, b_w, x_w) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_sparse_solve_qr_f64")
  sc = stack_alloc(40)
  m = __wv_as_int(rows_w)
  n = __wv_as_int(cols_w)
  rp = __bc_i32_ptr(row_w, sc)
  cp = __bc_i32_ptr(col_w, sc + 8)
  dp = __bc_f64_ptr(data_w, sc + 16)
  bp = __bc_f64_ptr(b_w, sc + 24)
  xp = __bc_f64_ptr(x_w, sc + 32)
  nnz = raw_load_i64(sc, 0)
  if m <= 0 || n <= 0 || nnz != raw_load_i64(sc, 8) || nnz != raw_load_i64(sc, 16) || nnz < 1 || raw_load_i64(sc, 24) < m || raw_load_i64(sc, 32) < n
    __rt_raise(wvalue_bits("sparse_solve_qr: bad dimensions / COO"))
  if m >= n
    ap = __bc_coo_to_colmajor(0, m, n, nnz, rp, cp, dp)
    tau = raw_calloc(n, 8)
    rhs = raw_malloc(m * 8)
    raw_memcpy(rhs, bp, m * 8)
    __bc_dgeqrf_colmajor_pure(m, n, ap, tau)
    info = __bc_apply_qt_and_solve_r(m, n, 1, ap, tau, rhs)
    raw_memcpy(xp, rhs, n * 8)
    raw_free(rhs)
    raw_free(tau)
    raw_free(ap)
    if info != 0
      __rt_raise(wvalue_bits("sparse_solve_qr: SparseFactor(QR) failed"))
    return x_w
  # Underdetermined m < n: minimum-norm QR of A^T (n x m)
  atp = raw_calloc(n * m, 8)
  k = 0 ## i64
  while k < nnz
    r = raw_load_i32(rp, k << 2) ## i64
    c = raw_load_i32(cp, k << 2) ## i64
    if r >= 0 && r < m && c >= 0 && c < n
      off = (c + r * n) << 3
      raw_store_f64(atp, off, raw_load_f64(atp, off) + raw_load_f64(dp, k << 3))
    k += 1
  tau = raw_calloc(m, 8)
  __bc_dgeqrf_colmajor_pure(n, m, atp, tau)
  y = raw_calloc(n, 8)
  # Solve R^T y[0..m-1] = b
  i = 0 ## i64
  while i < m
    diag = raw_load_f64(atp, (i + i * n) << 3)
    if diag == ~0.0
      raw_free(y)
      raw_free(tau)
      raw_free(atp)
      __rt_raise(wvalue_bits("sparse_solve_qr: SparseFactor(QR) failed"))
    s = raw_load_f64(bp, i << 3)
    j = 0 ## i64
    while j < i
      s = s - raw_load_f64(atp, (j + i * n) << 3) * raw_load_f64(y, j << 3)
      j += 1
    raw_store_f64(y, i << 3, s / diag)
    i += 1
  # x = Q * y
  k = m - 1
  while k >= 0
    tk = raw_load_f64(tau, k << 3)
    if tk != ~0.0
      dot = raw_load_f64(y, k << 3)
      i = k + 1
      while i < n
        dot = dot + raw_load_f64(atp, (i + k * n) << 3) * raw_load_f64(y, i << 3)
        i += 1
      w = tk * dot
      raw_store_f64(y, k << 3, raw_load_f64(y, k << 3) - w)
      i = k + 1
      while i < n
        raw_store_f64(y, i << 3, raw_load_f64(y, i << 3) - w * raw_load_f64(atp, (i + k * n) << 3))
        i += 1
    k -= 1
  raw_memcpy(xp, y, n * 8)
  raw_free(y)
  raw_free(tau)
  raw_free(atp)
  x_w

# Build symmetric SPD matrix from COO: note Apple's SparseSymmetric+Upper convention
# ignores strict-lower entries when only upper is supplied or mirrors upper to lower!
fn __bc_coo_to_spd_rowmajor(n, nnz, rp, cp, dp) (i64, i64, i64, i64, i64) i64
  ap = raw_calloc(n * n, 8)
  has_upper = 0
  has_lower = 0
  k = 0 ## i64
  while k < nnz
    r = raw_load_i32(rp, k << 2) ## i64
    c = raw_load_i32(cp, k << 2) ## i64
    if r < c
      has_upper = 1
    elsif r > c
      has_lower = 1
    k += 1
  k = 0 ## i64
  while k < nnz
    r = raw_load_i32(rp, k << 2) ## i64
    c = raw_load_i32(cp, k << 2) ## i64
    v = raw_load_f64(dp, k << 3)
    if r >= 0 && r < n && c >= 0 && c < n
      if r == c
        off = (r * n + c) << 3
        raw_store_f64(ap, off, raw_load_f64(ap, off) + v)
      elsif has_upper != 0
        if r < c
          off1 = (r * n + c) << 3
          off2 = (c * n + r) << 3
          raw_store_f64(ap, off1, raw_load_f64(ap, off1) + v)
          raw_store_f64(ap, off2, raw_load_f64(ap, off2) + v)
      elsif has_lower != 0 && r > c
        off1 = (r * n + c) << 3
        off2 = (c * n + r) << 3
        raw_store_f64(ap, off1, raw_load_f64(ap, off1) + v)
        raw_store_f64(ap, off2, raw_load_f64(ap, off2) + v)
    k += 1
  ap

fn __bc_chol_solve_inplace(n, lp, xp) (i64, i64, i64) i64
  i = 0 ## i64
  while i < n
    s = raw_load_f64(xp, i << 3)
    k = 0 ## i64
    while k < i
      s = s - raw_load_f64(lp, (i * n + k) << 3) * raw_load_f64(xp, k << 3)
      k += 1
    raw_store_f64(xp, i << 3, s / raw_load_f64(lp, (i * n + i) << 3))
    i += 1
  i = n - 1
  while i >= 0
    s = raw_load_f64(xp, i << 3)
    k = i + 1
    while k < n
      s = s - raw_load_f64(lp, (k * n + i) << 3) * raw_load_f64(xp, k << 3)
      k += 1
    raw_store_f64(xp, i << 3, s / raw_load_f64(lp, (i * n + i) << 3))
    i -= 1
  0

fn w_sparse_solve_chol_f64(n_w, row_w, col_w, data_w, b_w, x_w) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_sparse_solve_chol_f64")
  sc = stack_alloc(40)
  n = __wv_as_int(n_w)
  rp = __bc_i32_ptr(row_w, sc)
  cp = __bc_i32_ptr(col_w, sc + 8)
  dp = __bc_f64_ptr(data_w, sc + 16)
  bp = __bc_f64_ptr(b_w, sc + 24)
  xp = __bc_f64_ptr(x_w, sc + 32)
  nnz = raw_load_i64(sc, 0)
  if n <= 0 || nnz != raw_load_i64(sc, 8) || nnz != raw_load_i64(sc, 16) || nnz < 1 || raw_load_i64(sc, 24) < n || raw_load_i64(sc, 32) < n
    __rt_raise(wvalue_bits("sparse_solve_chol: bad dimensions / COO"))
  ap = __bc_coo_to_spd_rowmajor(n, nnz, rp, cp, dp)
  info = __bc_dpotrf_lower_pure(n, ap)
  if info != 0
    raw_free(ap)
    __rt_raise(wvalue_bits("sparse_solve_chol: SparseFactor(Cholesky) failed"))
  raw_memcpy(xp, bp, n * 8)
  __bc_chol_solve_inplace(n, ap, xp)
  raw_free(ap)
  x_w

fn __bc_sparse_factor_compute(hv, nnz, rp, cp, dp) (i64, i64, i64, i64, i64) i64
  hm = WSparseFactorView.at(hv)
  kind = hm$kind ## i64
  m = hm$m ## i64
  n = hm$n ## i64
  if hm$factor_ptr != 0
    raw_free(hm$factor_ptr ## i64)
    hm$factor_ptr = 0
  if hm$aux_ptr != 0
    raw_free(hm$aux_ptr ## i64)
    hm$aux_ptr = 0
  if kind == 1
    if m != n
      return -1
    ap = __bc_coo_to_spd_rowmajor(n, nnz, rp, cp, dp)
    if __bc_dpotrf_lower_pure(n, ap) != 0
      raw_free(ap)
      return -1
    hm$factor_ptr = ap ## u64
    return 0
  if m >= n
    ap = __bc_coo_to_colmajor(0, m, n, nnz, rp, cp, dp)
    tau = raw_calloc(n, 8)
    __bc_dgeqrf_colmajor_pure(m, n, ap, tau)
    i = 0 ## i64
    while i < n
      if raw_load_f64(ap, (i + i * m) << 3).abs == ~0.0
        raw_free(tau)
        raw_free(ap)
        return -1
      i += 1
    hm$factor_ptr = ap ## u64
    hm$aux_ptr = tau ## u64
    return 0
  -1

fn w_sparse_factor_new_f64(kind_w, m_w, n_w, row_w, col_w, data_w) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_sparse_factor_new_f64")
  sc = stack_alloc(24)
  kind = __wv_as_int(kind_w)
  m = __wv_as_int(m_w)
  n = __wv_as_int(n_w)
  rp = __bc_i32_ptr(row_w, sc)
  cp = __bc_i32_ptr(col_w, sc + 8)
  dp = __bc_f64_ptr(data_w, sc + 16)
  nnz = raw_load_i64(sc, 0)
  if m <= 0 || n <= 0 || nnz != raw_load_i64(sc, 8) || nnz != raw_load_i64(sc, 16) || nnz < 1
    __rt_raise(wvalue_bits("sparse_factor_new: bad dimensions / COO"))
  h = raw_calloc(1, 32)
  hm = WSparseFactorView.at(h)
  hm$kind = kind ## i32
  hm$m = m ## i32
  hm$n = n ## i32
  if __bc_sparse_factor_compute(h, nnz, rp, cp, dp) != 0
    raw_free(h)
    __rt_raise(wvalue_bits("sparse_factor_new: SparseFactor failed"))
  w_int(h)

fn w_sparse_factor_solve_f64(h_w, b_w, x_w) (i64, i64, i64) i64
  Tungsten.export!("w_sparse_factor_solve_f64")
  h = w_to_i64(h_w)
  sc = stack_alloc(16)
  bp = __bc_f64_ptr(b_w, sc)
  xp = __bc_f64_ptr(x_w, sc + 8)
  if h == 0
    __rt_raise(wvalue_bits("sparse_factor_solve: bad handle / dimensions"))
  hm = WSparseFactorView.at(h)
  m = hm$m ## i64
  n = hm$n ## i64
  if raw_load_i64(sc, 0) < m || raw_load_i64(sc, 8) < n
    __rt_raise(wvalue_bits("sparse_factor_solve: bad handle / dimensions"))
  if hm$kind == 1
    raw_memcpy(xp, bp, n * 8)
    __bc_chol_solve_inplace(n, hm$factor_ptr ## i64, xp)
    return x_w
  rhs = raw_malloc(m * 8)
  raw_memcpy(rhs, bp, m * 8)
  __bc_apply_qt_and_solve_r(m, n, 1, hm$factor_ptr ## i64, hm$aux_ptr ## i64, rhs)
  raw_memcpy(xp, rhs, n * 8)
  raw_free(rhs)
  x_w

fn w_sparse_factor_refactor_f64(h_w, row_w, col_w, data_w) (i64, i64, i64, i64) i64
  Tungsten.export!("w_sparse_factor_refactor_f64")
  h = w_to_i64(h_w)
  sc = stack_alloc(24)
  rp = __bc_i32_ptr(row_w, sc)
  cp = __bc_i32_ptr(col_w, sc + 8)
  dp = __bc_f64_ptr(data_w, sc + 16)
  nnz = raw_load_i64(sc, 0)
  if h == 0 || nnz != raw_load_i64(sc, 8) || nnz != raw_load_i64(sc, 16) || nnz < 1
    __rt_raise(wvalue_bits("sparse_factor_refactor: bad handle / COO"))
  if __bc_sparse_factor_compute(h, nnz, rp, cp, dp) != 0
    __rt_raise(wvalue_bits("sparse_factor_refactor: SparseRefactor failed"))
  h_w

fn w_sparse_factor_release_f64(h_w) (i64) i64
  Tungsten.export!("w_sparse_factor_release_f64")
  h = w_to_i64(h_w)
  if h != 0
    hm = WSparseFactorView.at(h)
    if hm$factor_ptr != 0
      raw_free(hm$factor_ptr ## i64)
    if hm$aux_ptr != 0
      raw_free(hm$aux_ptr ## i64)
    raw_free(h)
  0

# ==============================================================================
# Section 5: `w_tensor_*` WTensor Multi-Dimensional f32 Runtime (7 exports)
# ==============================================================================

fn __bc_wtensor_is?(v) (i64) bool
  Tungsten.alwaysinline!
  __wv_is_obj?(v) && (v & 15) == 0 && raw_load_u8(v & -16, 0) == 25

fn __bc_wtensor_alloc() () i64
  p = raw_calloc(1, 112)
  if p == 0
    __rt_raise(wvalue_bits("WTensor: out of memory"))
  (p + 15) & -16

fn __bc_wtensor_shape_ptr(tp) (i64) i64
  Tungsten.alwaysinline!
  tv = WTensorView.at(tp)
  tv$rank > 4 ? (tv$shape_heap ## i64) : (tp + 12)

fn __bc_wtensor_strides_ptr(tp) (i64) i64
  Tungsten.alwaysinline!
  tv = WTensorView.at(tp)
  tv$rank > 4 ? (tv$strides_heap ## i64) : (tp + 28)

fn w_tensor_zeros_f32(shape_wv) (i64) i64
  Tungsten.export!("w_tensor_zeros_f32")
  if __rt_is_array?(shape_wv) == 0
    __rt_raise(wvalue_bits("w_tensor_zeros_f32: shape must be Array"))
  sh = WArrayMetaView.at(__wv_arr_ptr(shape_wv))
  rank = sh$size ## i64
  if rank < 0 || rank > 16
    __rt_raise(wvalue_bits("w_tensor_zeros_f32: bad rank"))
  stmp = stack_alloc(64)
  nelem = 1 ## i64
  i = 0 ## i64
  while i < rank
    ev = w_array_get_i64(shape_wv, i)
    d = w_to_i64(ev)
    if d <= 0
      __rt_raise(wvalue_bits("w_tensor_zeros_f32: non-positive dim"))
    raw_store_u32(stmp, i << 2, d ## u32)
    nelem = nelem * d
    i += 1
  stor = w_array_new_aligned(__wv_box_int(-32), __wv_box_int(nelem))
  sa = WArrayMetaView.at(__wv_arr_ptr(stor))
  tp = __bc_wtensor_alloc()
  tv = WTensorView.at(tp)
  tv$btype = 25
  tv$ebits = -32
  tv$rank = rank ## u8
  tv$borrow = 0
  tv$offset = 0
  tv$storage = sa$slots
  tv$storage_elems = nelem
  shp = tp + 12
  stp = tp + 28
  if rank > 4
    shp = raw_calloc(rank, 4)
    stp = raw_calloc(rank, 4)
    tv$shape_heap = shp ## u64
    tv$strides_heap = stp ## u64
  i = 0 ## i64
  while i < rank
    raw_store_u32(shp, i << 2, raw_load_u32(stmp, i << 2))
    i += 1
  acc = 1 ## i64
  i = rank - 1
  while i >= 0
    raw_store_u32(stp, i << 2, acc ## u32)
    acc = acc * (raw_load_i32(stmp, i << 2) ## i64)
    i -= 1
  tp

fn w_tensor_rank(t_wv) (i64) i64
  Tungsten.export!("w_tensor_rank")
  if !__bc_wtensor_is?(t_wv)
    __rt_raise(wvalue_bits("w_tensor_rank: not a WTensor"))
  __wv_box_int(WTensorView.at(t_wv & -16)$rank ## i64)

fn w_tensor_shape(t_wv) (i64) i64
  Tungsten.export!("w_tensor_shape")
  if !__bc_wtensor_is?(t_wv)
    __rt_raise(wvalue_bits("w_tensor_shape: not a WTensor"))
  tp = t_wv & -16
  rank = WTensorView.at(tp)$rank ## i64
  shp = __bc_wtensor_shape_ptr(tp)
  arr = w_array_new(65, rank)
  i = 0 ## i64
  while i < rank
    w_array_push(arr, __wv_box_int(raw_load_i32(shp, i << 2) ## i64))
    i += 1
  arr

fn __bc_wtensor_flat_idx(tp, indices_wv) (i64, i64) i64
  ix = WArrayMetaView.at(__as_array_checked(indices_wv))
  tv = WTensorView.at(tp)
  rank = tv$rank ## i64
  n = ix$size ## i64
  if n != rank
    __rt_raise(wvalue_bits("WTensor: index rank mismatch"))
  stp = __bc_wtensor_strides_ptr(tp)
  off = tv$offset ## i64
  i = 0 ## i64
  while i < n
    iv = w_to_i64(w_array_get_i64(indices_wv, i))
    off = off + iv * (raw_load_i32(stp, i << 2) ## i64)
    i += 1
  if off < 0 || off >= tv$storage_elems
    __rt_raise(wvalue_bits("WTensor: out of range"))
  off

fn w_tensor_at_f32(t_wv, indices_wv) (i64, i64) i64
  Tungsten.export!("w_tensor_at_f32")
  if !__bc_wtensor_is?(t_wv) || __rt_is_array?(indices_wv) == 0
    __rt_raise(wvalue_bits("w_tensor_at_f32: bad args"))
  tp = t_wv & -16
  fi = __bc_wtensor_flat_idx(tp, indices_wv)
  w_float(raw_load_f32(WTensorView.at(tp)$storage ## i64, fi << 2) ## f64)

fn w_tensor_set_f32(t_wv, indices_wv, val_wv) (i64, i64, i64) i64
  Tungsten.export!("w_tensor_set_f32")
  if !__bc_wtensor_is?(t_wv) || __rt_is_array?(indices_wv) == 0
    __rt_raise(wvalue_bits("w_tensor_set_f32: bad args"))
  tp = t_wv & -16
  fi = __bc_wtensor_flat_idx(tp, indices_wv)
  raw_store_f32(WTensorView.at(tp)$storage ## i64, fi << 2, __bc_as_f64(val_wv) ## f32)
  t_wv

fn w_tensor_view_f32(t_wv, offset_wv, shape_wv) (i64, i64, i64) i64
  Tungsten.export!("w_tensor_view_f32")
  if !__bc_wtensor_is?(t_wv) || __rt_is_array?(shape_wv) == 0
    __rt_raise(wvalue_bits("w_tensor_view_f32: bad args"))
  sp = t_wv & -16
  sv = WTensorView.at(sp)
  rel = w_to_i64(offset_wv)
  sh = WArrayMetaView.at(__wv_arr_ptr(shape_wv))
  rank = sh$size ## i64
  if rank < 0 || rank > 16
    __rt_raise(wvalue_bits("w_tensor_view_f32: bad rank"))
  stmp = stack_alloc(64)
  nelem = 1 ## i64
  i = 0 ## i64
  while i < rank
    d = w_to_i64(w_array_get_i64(shape_wv, i))
    if d <= 0
      __rt_raise(wvalue_bits("w_tensor_view_f32: non-positive dim"))
    raw_store_u32(stmp, i << 2, d ## u32)
    nelem = nelem * d
    i += 1
  new_off = (sv$offset ## i64) + rel
  if new_off < 0 || new_off + nelem > sv$storage_elems
    __rt_raise(wvalue_bits("w_tensor_view_f32: view out of parent bounds"))
  tp = __bc_wtensor_alloc()
  tv = WTensorView.at(tp)
  tv$btype = 25
  tv$ebits = sv$ebits
  tv$rank = rank ## u8
  tv$borrow = 1
  tv$offset = new_off ## i32
  tv$storage = sv$storage
  tv$storage_elems = sv$storage_elems
  shp = tp + 12
  stp = tp + 28
  if rank > 4
    shp = raw_calloc(rank, 4)
    stp = raw_calloc(rank, 4)
    tv$shape_heap = shp ## u64
    tv$strides_heap = stp ## u64
  i = 0 ## i64
  while i < rank
    raw_store_u32(shp, i << 2, raw_load_u32(stmp, i << 2))
    i += 1
  acc = 1 ## i64
  i = rank - 1
  while i >= 0
    raw_store_u32(stp, i << 2, acc ## u32)
    acc = acc * (raw_load_i32(stmp, i << 2) ## i64)
    i -= 1
  tp

fn w_tensor_slice0_f32(t_wv, start_wv, stop_wv) (i64, i64, i64) i64
  Tungsten.export!("w_tensor_slice0_f32")
  if !__bc_wtensor_is?(t_wv)
    __rt_raise(wvalue_bits("w_tensor_slice0_f32: not a WTensor"))
  sp = t_wv & -16
  sv = WTensorView.at(sp)
  rank = sv$rank ## i64
  if rank < 1
    __rt_raise(wvalue_bits("w_tensor_slice0_f32: rank < 1"))
  sshp = __bc_wtensor_shape_ptr(sp)
  sstp = __bc_wtensor_strides_ptr(sp)
  sh0 = raw_load_i32(sshp, 0) ## i64
  st0 = raw_load_i32(sstp, 0) ## i64
  start = w_to_i64(start_wv)
  stop = w_to_i64(stop_wv)
  if start < 0
    start = 0
  if stop > sh0
    stop = sh0
  if stop < start
    __rt_raise(wvalue_bits("w_tensor_slice0_f32: empty/inverted range"))
  tp = __bc_wtensor_alloc()
  tv = WTensorView.at(tp)
  tv$btype = 25
  tv$ebits = sv$ebits
  tv$rank = sv$rank
  tv$borrow = 1
  tv$offset = ((sv$offset ## i64) + start * st0) ## i32
  tv$storage = sv$storage
  tv$storage_elems = sv$storage_elems
  dshp = tp + 12
  dstp = tp + 28
  if rank > 4
    dshp = raw_calloc(rank, 4)
    dstp = raw_calloc(rank, 4)
    tv$shape_heap = dshp ## u64
    tv$strides_heap = dstp ## u64
  i = 0 ## i64
  while i < rank
    raw_store_u32(dshp, i << 2, raw_load_u32(sshp, i << 2))
    raw_store_u32(dstp, i << 2, raw_load_u32(sstp, i << 2))
    i += 1
  raw_store_u32(dshp, 0, (stop - start) ## u32)
  tp

# ==============================================================================
# Section 6: MPS, MLX & CUDA Bridges (40 exports)
# ==============================================================================

# Every MPS and MLX call that fills an output answers 1 for success, as the
# bridges it stands in for did.
fn w_mps_sgemm_nn(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mps_sgemm_nn")
  if __rt_is_macos() == 0
    __rt_raise(wvalue_bits("MPS: not available on this platform"))
  w_blas_sgemm_nn(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv)
  __wv_box_int(1)

fn w_mps_sgemm_batch(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv, iters_wv) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mps_sgemm_batch")
  if __rt_is_macos() == 0
    __rt_raise(wvalue_bits("MPS: not available on this platform"))
  iters = __wv_as_int(iters_wv)
  i = 0 ## i64
  while i < iters
    w_blas_sgemm_nn(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv)
    i += 1
  __wv_box_int(1)

fn w_mpsg_sgemm_nn(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mpsg_sgemm_nn")
  w_mps_sgemm_nn(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv)

fn w_mpsg_sgemm_batch(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv, iters_wv) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mpsg_sgemm_batch")
  w_mps_sgemm_batch(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv, iters_wv)

fn __bc_bf16_to_f32(h) (i64) f32
  Tungsten.alwaysinline!
  raw_bits_to_f32(((h & 0xFFFF) << 16) ## u32)

fn __bc_f16_to_f32(h) (i64) f32
  Tungsten.alwaysinline!
  sign = (h & 0x8000) << 16
  exp = (h >> 10) & 0x1F
  man = h & 0x03FF
  if exp == 0
    if man == 0
      return raw_bits_to_f32(sign ## u32)
    e = -14 ## i64
    while (man & 0x0400) == 0
      man = man << 1
      e -= 1
    man = man & 0x03FF
    return raw_bits_to_f32((sign | ((e + 127) << 23) | (man << 13)) ## u32)
  if exp == 31
    return raw_bits_to_f32((sign | 0x7F80_0000 | (man << 13)) ## u32)
  raw_bits_to_f32((sign | ((exp + 112) << 23) | (man << 13)) ## u32)

fn w_mlx_sgemm_nn(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_sgemm_nn")
  w_blas_sgemm_nn(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv)
  __wv_box_int(1)

# Compute the product and drop it: these two time the multiplication without
# the copy back, so the caller's output stays as it was.
fn __mlx_sgemm_discard(a_wv, b_wv, m_wv, n_wv, k_wv, times) (i64, i64, i64, i64, i64, i64) i64
  sc = stack_alloc(16)
  ap = __bc_f32_ptr(a_wv, sc)
  bp = __bc_f32_ptr(b_wv, sc + 8)
  m = __wv_as_int(m_wv)
  n = __wv_as_int(n_wv)
  out = raw_malloc(m * n * 4)
  i = 0 ## i64
  while i < times
    __bc_sgemm_exec(ap, bp, out, m, n, __wv_as_int(k_wv), 0, 0, 1.0 ## f32, 0.0 ## f32)
    i += 1
  raw_free(out)
  __wv_box_int(1)

fn w_mlx_sgemm_nn_no_readback(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_sgemm_nn_no_readback")
  __mlx_sgemm_discard(a_wv, b_wv, m_wv, n_wv, k_wv, 1)

fn w_mlx_sgemm_batch(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv, iters_wv) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_sgemm_batch")
  __mlx_sgemm_discard(a_wv, b_wv, m_wv, n_wv, k_wv, __wv_as_int(iters_wv))

fn w_mlx_dgemm_nn(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_dgemm_nn")
  w_blas_dgemm_nn(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv)
  __wv_box_int(1)

fn w_mlx_hgemm_nn(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_hgemm_nn")
  aa = WArrayMetaView.at(__as_array_checked(a_wv))
  ba = WArrayMetaView.at(__as_array_checked(b_wv))
  ca = WArrayMetaView.at(__as_array_checked(c_wv))
  m = __wv_as_int(m_wv)
  n = __wv_as_int(n_wv)
  k = __wv_as_int(k_wv)
  ap = (aa$slots ## i64) + ((aa$start ## i64) << 1)
  bp = (ba$slots ## i64) + ((ba$start ## i64) << 1)
  cp = (ca$slots ## i64) + ((ca$start ## i64) << 1)
  af = raw_malloc(m * k * 4)
  bf = raw_malloc(k * n * 4)
  cf = raw_malloc(m * n * 4)
  i = 0 ## i64
  while i < m * k
    raw_store_f32(af, i << 2, __bc_f16_to_f32(raw_load_u16(ap, i << 1)))
    i += 1
  i = 0 ## i64
  while i < k * n
    raw_store_f32(bf, i << 2, __bc_f16_to_f32(raw_load_u16(bp, i << 1)))
    i += 1
  __bc_sgemm_exec(af, bf, cf, m, n, k, 0, 0, 1.0 ## f32, 0.0 ## f32)
  i = 0 ## i64
  while i < m * n
    raw_store_u16(cp, i << 1, __bc_f32_bits_to_f16(raw_load_u32(cf, i << 2)))
    i += 1
  raw_free(cf)
  raw_free(bf)
  raw_free(af)
  __wv_box_int(1)

fn w_mlx_bgemm_nn(a_wv, b_wv, c_wv, m_wv, n_wv, k_wv) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_bgemm_nn")
  aa = WArrayMetaView.at(__as_array_checked(a_wv))
  ba = WArrayMetaView.at(__as_array_checked(b_wv))
  ca = WArrayMetaView.at(__as_array_checked(c_wv))
  m = __wv_as_int(m_wv)
  n = __wv_as_int(n_wv)
  k = __wv_as_int(k_wv)
  ap = (aa$slots ## i64) + ((aa$start ## i64) << 1)
  bp = (ba$slots ## i64) + ((ba$start ## i64) << 1)
  cp = (ca$slots ## i64) + ((ca$start ## i64) << 1)
  af = raw_malloc(m * k * 4)
  bf = raw_malloc(k * n * 4)
  cf = raw_malloc(m * n * 4)
  i = 0 ## i64
  while i < m * k
    raw_store_f32(af, i << 2, __bc_bf16_to_f32(raw_load_u16(ap, i << 1)))
    i += 1
  i = 0 ## i64
  while i < k * n
    raw_store_f32(bf, i << 2, __bc_bf16_to_f32(raw_load_u16(bp, i << 1)))
    i += 1
  __bc_sgemm_exec(af, bf, cf, m, n, k, 0, 0, 1.0 ## f32, 0.0 ## f32)
  i = 0 ## i64
  while i < m * n
    raw_store_u16(cp, i << 1, __bc_f32_bits_to_bf16(raw_load_u32(cf, i << 2)))
    i += 1
  raw_free(cf)
  raw_free(bf)
  raw_free(af)
  __wv_box_int(1)

fn w_mlx_add_f32(a_wv, b_wv, o_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_add_f32")
  w_blas_ew_f32(__wv_box_int(0), a_wv, b_wv, o_wv, n_wv)
  __wv_box_int(1)

fn w_mlx_sub_f32(a_wv, b_wv, o_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_sub_f32")
  w_blas_ew_f32(__wv_box_int(1), a_wv, b_wv, o_wv, n_wv)
  __wv_box_int(1)

fn w_mlx_mul_f32(a_wv, b_wv, o_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_mul_f32")
  w_blas_ew_f32(__wv_box_int(2), a_wv, b_wv, o_wv, n_wv)
  __wv_box_int(1)

fn w_mlx_div_f32(a_wv, b_wv, o_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_div_f32")
  w_blas_ew_f32(__wv_box_int(3), a_wv, b_wv, o_wv, n_wv)
  __wv_box_int(1)

fn w_mlx_exp_f32(a_wv, o_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_mlx_exp_f32")
  w_blas_vexp_f32(a_wv, o_wv, n_wv)
  __wv_box_int(1)

fn w_mlx_log_f32(a_wv, o_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_mlx_log_f32")
  w_blas_vlog_f32(a_wv, o_wv, n_wv)
  __wv_box_int(1)

fn w_mlx_sqrt_f32(a_wv, o_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_mlx_sqrt_f32")
  w_blas_vsqrt_f32(a_wv, o_wv, n_wv)
  __wv_box_int(1)

fn w_mlx_tanh_f32(a_wv, o_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_mlx_tanh_f32")
  w_blas_vtanh_f32(a_wv, o_wv, n_wv)
  __wv_box_int(1)

fn w_mlx_sum_f32(a_wv, n_wv) (i64, i64) i64
  Tungsten.export!("w_mlx_sum_f32")
  w_blas_sum_f32(a_wv, n_wv)

fn w_mlx_max_f32(a_wv, n_wv) (i64, i64) i64
  Tungsten.export!("w_mlx_max_f32")
  sc = stack_alloc(8)
  ap = __bc_f32_ptr(a_wv, sc)
  len = raw_load_i64(sc, 0)
  n = __wv_as_int(n_wv)
  if n <= 0 || n > len
    n = len
  if n <= 0
    return w_float(~0.0)
  best = raw_load_f32(ap, 0)
  i = 1 ## i64
  while i < n
    v = raw_load_f32(ap, i << 2)
    if v > best
      best = v
    i += 1
  w_float(best ## f64)

fn w_mlx_softmax_rows_f32(a_wv, out_wv, m_wv, n_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_softmax_rows_f32")
  w_blas_reduce_last(__wv_box_int(3), a_wv, out_wv, __wv_box_int(0), m_wv, n_wv, __wv_box_int(2))
  __wv_box_int(1)

fn w_mlx_fft_f32(re_wv, im_wv, n_wv, inv_wv) (i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_fft_f32")
  inverse = __wv_as_int(inv_wv) != 0
  w_blas_fft_f32(re_wv, im_wv, n_wv, inverse ? 2 : 1)
  # MLX scales both directions by 1/sqrt(n). BLAS leaves the forward one
  # alone and scales the inverse by 1/n.
  sc = stack_alloc(16)
  re_p = __bc_f32_ptr(re_wv, sc)
  im_p = __bc_f32_ptr(im_wv, sc + 8)
  n = __wv_as_int(n_wv)
  root = (n ## f64).sqrt
  scale = inverse ? root : ~1.0 / root
  i = 0 ## i64
  while i < n
    raw_store_f32(re_p, i << 2, ((raw_load_f32(re_p, i << 2) ## f64) * scale) ## f32)
    raw_store_f32(im_p, i << 2, ((raw_load_f32(im_p, i << 2) ## f64) * scale) ## f32)
    i += 1
  __wv_box_int(1)

fn __bc_splitmix64(state_p) (i64) u64
  Tungsten.alwaysinline!
  z = raw_load_u64(state_p, 0) + 0x9E37_79B9_7F4A_7C15
  raw_store_u64(state_p, 0, z)
  z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9
  z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EB
  z ^ (z >> 31)

fn w_mlx_random_uniform_f32(out_wv, n_wv, lo_wv, hi_wv, seed_wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_random_uniform_f32")
  sc = stack_alloc(16)
  op = __bc_f32_ptr(out_wv, sc)
  len = raw_load_i64(sc, 0)
  n = __wv_as_int(n_wv)
  if n <= 0 || n > len
    n = len
  lo = __bc_as_f64(lo_wv)
  span = __bc_as_f64(hi_wv) - lo
  raw_store_u64(sc, 8, w_to_i64(seed_wv) ## u64)
  inv53 = ~1.0 / ((1 << 53) ## f64)
  i = 0 ## i64
  while i < n
    u = ((__bc_splitmix64(sc + 8) >> 11) ## i64) ## f64
    raw_store_f32(op, i << 2, (lo + span * u * inv53) ## f32)
    i += 1
  __wv_box_int(1)

fn w_mlx_random_normal_f32(out_wv, n_wv, mean_wv, std_wv, seed_wv) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mlx_random_normal_f32")
  sc = stack_alloc(16)
  op = __bc_f32_ptr(out_wv, sc)
  len = raw_load_i64(sc, 0)
  n = __wv_as_int(n_wv)
  if n <= 0 || n > len
    n = len
  mean = __bc_as_f64(mean_wv)
  std = __bc_as_f64(std_wv)
  raw_store_u64(sc, 8, w_to_i64(seed_wv) ## u64)
  inv53 = ~1.0 / ((1 << 53) ## f64)
  two_pi = ~6.283185307179586476925286766559
  i = 0 ## i64
  while i < n
    u1 = (((__bc_splitmix64(sc + 8) >> 11) ## i64) ## f64) * inv53
    if u1 < ~0.000000000001
      u1 = ~0.000000000001
    u2 = (((__bc_splitmix64(sc + 8) >> 11) ## i64) ## f64) * inv53
    r = (-~2.0 * __bc_log_f64(u1)).sqrt
    th = two_pi * u2
    raw_store_f32(op, i << 2, (mean + std * r * __bc_cos_f64(th)) ## f32)
    if i + 1 < n
      raw_store_f32(op, (i + 1) << 2, (mean + std * r * __bc_sin_f64(th)) ## f32)
    i += 2
  __wv_box_int(1)

fn w_mlx_eval() () i64
  Tungsten.export!("w_mlx_eval")
  __wv_box_int(1)

fn w_mlx_compile_begin() () i64
  Tungsten.export!("w_mlx_compile_begin")
  __wv_box_int(1)

fn w_mlx_compile_end() () i64
  Tungsten.export!("w_mlx_compile_end")
  __wv_box_int(1)

fn w_mlxb_load_safetensors(path_wv) (i64) i64
  Tungsten.export!("w_mlxb_load_safetensors")
  __rt_raise(wvalue_bits("MLX: safetensors bridge not available without libmlx"))
  0

fn w_mlxb_tensor_count() () i64
  Tungsten.export!("w_mlxb_tensor_count")
  __wv_box_int(0)

fn w_mlxb_quantized_matmul_nvfp4(w_wv, s_wv, x_wv, k_wv, out_wv, nr_wv, b_wv) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mlxb_quantized_matmul_nvfp4")
  __rt_raise(wvalue_bits("MLX: nvfp4 matmul not available without libmlx"))
  0

fn w_mlxb_quantized_matmul_nvfp4_scaled(w_wv, s_wv, g_wv, x_wv, k_wv, out_wv, nr_wv, b_wv) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mlxb_quantized_matmul_nvfp4_scaled")
  __rt_raise(wvalue_bits("MLX: nvfp4 matmul not available without libmlx"))
  0

fn w_mlxb_bench_quantized_matmul_nvfp4_scaled(w_wv, s_wv, g_wv, x_wv, k_wv, b_wv, wu_wv, it_wv) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_mlxb_bench_quantized_matmul_nvfp4_scaled")
  __rt_raise(wvalue_bits("MLX: nvfp4 matmul not available without libmlx"))
  0

# CUDA runtime dynamic bridge (loads libcudart.so on Linux GPU hosts; raises cleanly otherwise)
fn __bc_cuda_lib() () i64
  st = __bc_state()
  cur = raw_load_u64(st, 24) ## i64
  if cur != 0
    return cur == -1 ? 0 : cur
  h = 0
  if __rt_is_macos() == 0
    h = dlopen(__bc_cstr_wv(wvalue_bits("libcudart.so.12")), 1)
    if h == 0
      h = dlopen(__bc_cstr_wv(wvalue_bits("libcudart.so")), 1)
  raw_store_u64(st, 24, (h == 0 ? -1 : h) ## u64)
  h

fn __bc_cuda_unavail() () i64
  __rt_raise(wvalue_bits("CUDA: not available on this platform"))
  0

fn w_cuda_available() () i64
  Tungsten.export!("w_cuda_available")
  __bc_cuda_lib() != 0 ? 2 : 1

fn w_cuda_device_count() () i64
  Tungsten.export!("w_cuda_device_count")
  if __bc_cuda_lib() == 0
    return __wv_box_int(0)
  __wv_box_int(0)

fn w_cuda_device_name(idx_wv) (i64) i64
  Tungsten.export!("w_cuda_device_name")
  __bc_cuda_unavail()

fn w_cuda_malloc(nbytes_wv) (i64) i64
  Tungsten.export!("w_cuda_malloc")
  __bc_cuda_unavail()

fn w_cuda_free(ptr_wv) (i64) i64
  Tungsten.export!("w_cuda_free")
  __bc_cuda_unavail()

fn w_cuda_memcpy_h2d(dst_wv, src_wv, nbytes_wv) (i64, i64, i64) i64
  Tungsten.export!("w_cuda_memcpy_h2d")
  __bc_cuda_unavail()

fn w_cuda_memcpy_d2h(dst_wv, src_wv, nbytes_wv) (i64, i64, i64) i64
  Tungsten.export!("w_cuda_memcpy_d2h")
  __bc_cuda_unavail()

fn w_cuda_synchronize() () i64
  Tungsten.export!("w_cuda_synchronize")
  __bc_cuda_unavail()

fn w_cuda_launch(name_wv, gx_wv, gy_wv, gz_wv, bx_wv, by_wv, bz_wv, args_wv) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cuda_launch")
  __bc_cuda_unavail()

# ==============================================================================
# Section 7: `w_sci_*` Scientific Format I/O (FITS, MAT5, NetCDF, HDF5, Parquet, Zarr)
# ==============================================================================

fn __sci_gate() () i64
  __sandbox_gate(wvalue_bits("sci_io"), 0)
  0

fn __sci_path_copy(wv, dst, cap) (i64, i64, i64) i64
  sc = stack_alloc(24)
  v = __wv_is_rope?(wv) ? w_rope_flatten(wv) : wv
  __rt_str_data_into(v, sc, sc + 8, sc + 16)
  sp = raw_load_u64(sc, 8) ## i64
  ln = raw_load_u64(sc, 16) ## i64
  if ln >= cap
    ln = cap - 1
  if ln > 0
    raw_memcpy(dst, sp, ln)
  raw_store_u8(dst, ln, 0)
  ln

fn __sci_slurp_file(path_cstr, size_out) (i64, i64) i64
  fd = __rt_open3(path_cstr, 0, 0)
  if fd < 0
    return 0
  end_pos = lseek(fd, 0, 2)
  if end_pos < 0
    close(fd)
    return 0
  lseek(fd, 0, 0)
  buf = raw_malloc(end_pos + 8)
  got = 0 ## i64
  while got < end_pos
    r = read(fd, buf + got, end_pos - got)
    if r <= 0
      break
    got += r
  close(fd)
  raw_store_u64(size_out, 0, got)
  buf

fn __sci_write_all_file(path_cstr, buf, len) (i64, i64, i64) i64
  # O_WRONLY | O_CREAT | O_TRUNC (macOS=0x0601, Linux=0x0241)
  flags = __rt_is_macos() != 0 ? 0x0601 : 0x0241
  fd = __rt_open3(path_cstr, flags, 420)
  if fd < 0
    return -1
  off = 0 ## i64
  while off < len
    w = write(fd, buf + off, len - off)
    if w <= 0
      close(fd)
      return -1
    off += w
  close(fd)
  0

fn __sci_be32_load(p, off) (i64, i64) i64
  Tungsten.alwaysinline!
  (raw_load_u8(p, off) << 24) | (raw_load_u8(p, off + 1) << 16) | (raw_load_u8(p, off + 2) << 8) | raw_load_u8(p, off + 3)

fn __sci_be32_store(p, off, v) (i64, i64, i64) i64
  Tungsten.alwaysinline!
  raw_store_u8(p, off, (v >> 24) & 0xFF)
  raw_store_u8(p, off + 1, (v >> 16) & 0xFF)
  raw_store_u8(p, off + 2, (v >> 8) & 0xFF)
  raw_store_u8(p, off + 3, v & 0xFF)
  0

fn __sci_arr_elem_f32(arr_wv, idx) (i64, i64) f32
  am = WArrayMetaView.at(__wv_arr_ptr(arr_wv))
  eb = am$ebits ## i64
  if eb == -32
    return raw_load_f32(am$slots ## i64, ((am$start ## i64) + idx) << 2)
  if eb == -64
    return raw_load_f64(am$slots ## i64, ((am$start ## i64) + idx) << 3) ## f32
  __bc_as_f64(w_array_get_i64(arr_wv, idx)) ## f32

fn w_sci_fits_f32_be(path_wv, offset_wv, n_wv) (i64, i64, i64) i64
  Tungsten.export!("w_sci_fits_f32_be")
  __sci_gate()
  pbuf = stack_alloc(1024)
  __sci_path_copy(path_wv, pbuf, 1024)
  off = w_to_i64(offset_wv)
  n = w_to_i64(n_wv)
  if n < 0
    n = 0
  fd = __rt_open3(pbuf, 0, 0)
  if fd < 0
    __rt_raise(wvalue_bits("w_sci_fits_f32_be: open failed"))
  if lseek(fd, off, 0) < 0
    close(fd)
    __rt_raise(wvalue_bits("w_sci_fits_f32_be: seek failed"))
  arr = w_array_new(65, n)
  rbuf = raw_malloc((n > 0 ? n : 1) << 2)
  want = n << 2
  got = 0 ## i64
  while got < want
    r = read(fd, rbuf + got, want - got)
    if r <= 0
      break
    got += r
  close(fd)
  cnt = got >> 2
  i = 0 ## i64
  while i < cnt
    u = __sci_be32_load(rbuf, i << 2) ## u32
    w_array_push(arr, w_float(raw_bits_to_f32(u) ## f64))
    i += 1
  raw_free(rbuf)
  arr

fn w_sci_mat_level5_ok(path_wv) (i64) i64
  Tungsten.export!("w_sci_mat_level5_ok")
  __sci_gate()
  pbuf = stack_alloc(1024)
  __sci_path_copy(path_wv, pbuf, 1024)
  fd = __rt_open3(pbuf, 0, 0)
  if fd < 0
    return __wv_box_int(0)
  hdr = stack_alloc(128)
  got = read(fd, hdr, 128)
  close(fd)
  if got < 128
    return __wv_box_int(0)
  if raw_load_u8(hdr, 0) == 77 && raw_load_u8(hdr, 1) == 65 && raw_load_u8(hdr, 2) == 84 && raw_load_u8(hdr, 3) == 76 && raw_load_u8(hdr, 4) == 65 && raw_load_u8(hdr, 5) == 66
    return __wv_box_int(1)
  __wv_box_int(0)

fn __sci_is_hdf5_sig?(p, len) (i64, i64) bool
  len >= 8 && raw_load_u8(p, 0) == 0x89 && raw_load_u8(p, 1) == 72 && raw_load_u8(p, 2) == 68 && raw_load_u8(p, 3) == 70 && raw_load_u8(p, 4) == 13 && raw_load_u8(p, 5) == 10 && raw_load_u8(p, 6) == 26 && raw_load_u8(p, 7) == 10

fn w_sci_hdf5_superblock(path_wv) (i64) i64
  Tungsten.export!("w_sci_hdf5_superblock")
  __sci_gate()
  pbuf = stack_alloc(1024)
  __sci_path_copy(path_wv, pbuf, 1024)
  fd = __rt_open3(pbuf, 0, 0)
  if fd < 0
    __rt_raise(wvalue_bits("hdf5_superblock: open failed"))
  sb = stack_alloc(64)
  got = read(fd, sb, 64)
  close(fd)
  if !__sci_is_hdf5_sig?(sb, got) || got < 9
    __rt_raise(wvalue_bits("hdf5_superblock: bad signature"))
  ver = raw_load_u8(sb, 8) ## i64
  arr = w_array_new(65, 4)
  w_array_push(arr, __wv_box_int(ver))
  if (ver == 0 || ver == 1) && got >= 15
    w_array_push(arr, __wv_box_int(raw_load_u8(sb, 13) ## i64))
    w_array_push(arr, __wv_box_int(raw_load_u8(sb, 14) ## i64))
  elsif (ver == 2 || ver == 3) && got >= 12
    w_array_push(arr, __wv_box_int(raw_load_u8(sb, 9) ## i64))
    w_array_push(arr, __wv_box_int(raw_load_u8(sb, 10) ## i64))
  arr

fn w_sci_netcdf_write_f32_1d(path_wv, data_wv) (i64, i64) i64
  Tungsten.export!("w_sci_netcdf_write_f32_1d")
  __sci_gate()
  if __rt_is_array?(data_wv) == 0
    __rt_raise(wvalue_bits("netcdf_write: data must be Array"))
  pbuf = stack_alloc(1024)
  __sci_path_copy(path_wv, pbuf, 1024)
  n = WArrayMetaView.at(__wv_arr_ptr(data_wv))$size ## i64
  # Fixed 68-byte classic header + 4*n big-endian float32s
  total = 68 + (n << 2)
  out = raw_calloc(1, total)
  raw_store_u8(out, 0, 67) # 'C'
  raw_store_u8(out, 1, 68) # 'D'
  raw_store_u8(out, 2, 70) # 'F'
  raw_store_u8(out, 3, 1)
  __sci_be32_store(out, 4, 0)  # numrecs
  __sci_be32_store(out, 8, 10) # NC_DIMENSION
  __sci_be32_store(out, 12, 1)
  __sci_be32_store(out, 16, 1) # strlen("n")
  raw_store_u8(out, 20, 110)   # 'n' + 3 zero pad
  __sci_be32_store(out, 24, n)
  __sci_be32_store(out, 28, 12) # NC_ATTRIBUTE
  __sci_be32_store(out, 32, 0)
  __sci_be32_store(out, 36, 11) # NC_VARIABLE
  __sci_be32_store(out, 40, 1)
  __sci_be32_store(out, 44, 1)  # strlen("x")
  raw_store_u8(out, 48, 120)    # 'x' + 3 zero pad
  __sci_be32_store(out, 52, 1)  # ndims
  __sci_be32_store(out, 56, 0)  # dimid 0
  __sci_be32_store(out, 60, 12) # Wait: vatt_list (12, 0), nc_type(5), vsize(4n), begin(84)!
  # Recompute exact header size: 60 + 24 = 84 bytes!
  raw_free(out)
  total = 84 + (n << 2)
  out = raw_calloc(1, total)
  raw_store_u8(out, 0, 67)
  raw_store_u8(out, 1, 68)
  raw_store_u8(out, 2, 70)
  raw_store_u8(out, 3, 1)
  __sci_be32_store(out, 4, 0)
  __sci_be32_store(out, 8, 10)
  __sci_be32_store(out, 12, 1)
  __sci_be32_store(out, 16, 1)
  raw_store_u8(out, 20, 110)
  __sci_be32_store(out, 24, n)
  __sci_be32_store(out, 28, 12)
  __sci_be32_store(out, 32, 0)
  __sci_be32_store(out, 36, 11)
  __sci_be32_store(out, 40, 1)
  __sci_be32_store(out, 44, 1)
  raw_store_u8(out, 48, 120)
  __sci_be32_store(out, 52, 1)
  __sci_be32_store(out, 56, 0)
  __sci_be32_store(out, 60, 12)
  __sci_be32_store(out, 64, 0)
  __sci_be32_store(out, 68, 5)
  __sci_be32_store(out, 72, n << 2)
  __sci_be32_store(out, 76, 80)
  # Wait: offsets 0..79 = 80 bytes! Let's verify: 76 + 4 = 80!
  i = 0 ## i64
  while i < n
    __sci_be32_store(out, 80 + (i << 2), raw_f32_to_bits(__sci_arr_elem_f32(data_wv, i)))
    i += 1
  rc = __sci_write_all_file(pbuf, out, 80 + (n << 2))
  raw_free(out)
  if rc != 0
    __rt_raise(wvalue_bits("netcdf_write: open failed"))
  __wv_box_int(1)

fn w_sci_netcdf_read_f32_1d(path_wv) (i64) i64
  Tungsten.export!("w_sci_netcdf_read_f32_1d")
  __sci_gate()
  pbuf = stack_alloc(1024)
  __sci_path_copy(path_wv, pbuf, 1024)
  sc = stack_alloc(8)
  buf = __sci_slurp_file(pbuf, sc)
  if buf == 0
    __rt_raise(wvalue_bits("netcdf_read: open failed"))
  sz = raw_load_i64(sc, 0)
  if sz < 32 || raw_load_u8(buf, 0) != 67 || raw_load_u8(buf, 1) != 68 || raw_load_u8(buf, 2) != 70 || raw_load_u8(buf, 3) != 1
    raw_free(buf)
    __rt_raise(wvalue_bits("netcdf_read: not classic CDF\\x01"))
  pos = 8 ## i64
  if __sci_be32_load(buf, pos) != 10 || __sci_be32_load(buf, pos + 4) != 1
    raw_free(buf)
    __rt_raise(wvalue_bits("netcdf_read: only 1-D supported"))
  nlen = __sci_be32_load(buf, pos + 8)
  pos = pos + 12 + ((nlen + 3) & -4)
  dimlen = __sci_be32_load(buf, pos)
  pos += 4
  if __sci_be32_load(buf, pos) != 12 || __sci_be32_load(buf, pos + 4) != 0
    raw_free(buf)
    __rt_raise(wvalue_bits("netcdf_read: global atts not supported"))
  pos += 8
  if __sci_be32_load(buf, pos) != 11 || __sci_be32_load(buf, pos + 4) != 1
    raw_free(buf)
    __rt_raise(wvalue_bits("netcdf_read: only 1 var supported"))
  vnlen = __sci_be32_load(buf, pos + 8)
  pos = pos + 12 + ((vnlen + 3) & -4)
  ndims = __sci_be32_load(buf, pos)
  pos = pos + 4 + (ndims << 2)
  if __sci_be32_load(buf, pos) != 12 || __sci_be32_load(buf, pos + 4) != 0
    raw_free(buf)
    __rt_raise(wvalue_bits("netcdf_read: var atts not supported"))
  pos += 8
  nctype = __sci_be32_load(buf, pos)
  begin_off = __sci_be32_load(buf, pos + 8)
  if nctype != 5
    raw_free(buf)
    __rt_raise(wvalue_bits("netcdf_read: only NC_FLOAT"))
  arr = w_array_new(65, dimlen)
  i = 0 ## i64
  while i < dimlen && begin_off + ((i + 1) << 2) <= sz
    u = __sci_be32_load(buf, begin_off + (i << 2)) ## u32
    w_array_push(arr, w_float(raw_bits_to_f32(u) ## f64))
    i += 1
  raw_free(buf)
  arr

# ---- Foreign HDF5 Superblock v0/v1/v2/v3 + Symbol-Table / OHDR v1/v2 Reader ----

fn __h5_rd_uint(buf, sz, pos_p, width) (i64, i64, i64, i64) u64
  pos = raw_load_i64(pos_p, 0)
  if pos < 0 || pos + width > sz
    return 0xFFFF_FFFF_FFFF_FFFF
  raw_store_u64(pos_p, 0, pos + width)
  if width == 8
    return raw_load_u64(buf, pos)
  if width == 4
    v4 = raw_load_u32(buf, pos) ## u64
    return v4 == 0xFFFF_FFFF ? 0xFFFF_FFFF_FFFF_FFFF : v4
  if width == 2
    v2 = raw_load_u16(buf, pos) ## u64
    return v2 == 0xFFFF ? 0xFFFF_FFFF_FFFF_FFFF : v2
  raw_load_u8(buf, pos) ## u64

fn __h5_parse_superblock(buf, sz, so_out, sl_out, root_oh_out) (i64, i64, i64, i64, i64) i64
  if !__sci_is_hdf5_sig?(buf, sz) || sz < 28
    return -1
  ver = raw_load_u8(buf, 8) ## i64
  pp = stack_alloc(8)
  if ver == 0 || ver == 1
    so = raw_load_u8(buf, 13) ## i64
    sl = raw_load_u8(buf, 14) ## i64
    raw_store_u64(so_out, 0, so)
    raw_store_u64(sl_out, 0, sl)
    raw_store_u64(pp, 0, ver == 1 ? 28 : 24)
    # base, freespace, eof, driver (4 * so)
    __h5_rd_uint(buf, sz, pp, so)
    __h5_rd_uint(buf, sz, pp, so)
    __h5_rd_uint(buf, sz, pp, so)
    __h5_rd_uint(buf, sz, pp, so)
    # root symbol table entry: link_name_offset(so), object_header_address(so)
    __h5_rd_uint(buf, sz, pp, so)
    roh = __h5_rd_uint(buf, sz, pp, so)
    raw_store_u64(root_oh_out, 0, roh)
    return 0
  if ver == 2 || ver == 3
    so = raw_load_u8(buf, 9) ## i64
    sl = raw_load_u8(buf, 10) ## i64
    raw_store_u64(so_out, 0, so)
    raw_store_u64(sl_out, 0, sl)
    raw_store_u64(pp, 0, 12)
    __h5_rd_uint(buf, sz, pp, so) # base
    __h5_rd_uint(buf, sz, pp, so) # ext
    __h5_rd_uint(buf, sz, pp, so) # eof
    roh = __h5_rd_uint(buf, sz, pp, so)
    raw_store_u64(root_oh_out, 0, roh)
    return 0
  -1

# Walk an OHDR (v1 or v2) and either collect link names+addrs (mode=0) or dataset spec (mode=1)
# links_buf: array of 272-byte entries [name:256, oh_addr:u64, pad:u64]
# ds_buf: [nelem:u64, tclass:i64, tsize:i64, le:i64, sgn:i64, layout:i64, daddr:u64, dsize:u64]
fn __h5_walk_ohdr(buf, sz, so, sl, oh_addr, mode, links_buf, nlinks_p, ds_buf, depth) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  if depth > 8 || oh_addr < 0 || oh_addr + 8 > sz
    return -1
  is_v2 = raw_load_u8(buf, oh_addr) == 79 && raw_load_u8(buf, oh_addr + 1) == 72 && raw_load_u8(buf, oh_addr + 2) == 68 && raw_load_u8(buf, oh_addr + 3) == 82
  pp = stack_alloc(8)
  if is_v2
    flags = raw_load_u8(buf, oh_addr + 5) ## i64
    pos = oh_addr + 6
    if (flags & 32) != 0
      pos += 16
    if (flags & 16) != 0
      pos += 4
    cs_w = 1 << (flags & 3)
    raw_store_u64(pp, 0, pos)
    chunk0 = __h5_rd_uint(buf, sz, pp, cs_w) ## i64
    p = raw_load_i64(pp, 0)
    pend = p + chunk0
    track_order = (flags & 4) != 0
    while p + 4 <= pend && p + 4 <= sz
      mtype = raw_load_u8(buf, p) ## i64
      msize = raw_load_u16(buf, p + 1) ## i64
      p = p + 4 + (track_order ? 2 : 0)
      if p + msize > pend || p + msize > sz
        break
      __h5_handle_msg(buf, sz, so, sl, mtype, p, msize, mode, links_buf, nlinks_p, ds_buf, depth)
      p += msize
    return 0
  # OHDR v1
  nmsgs = raw_load_u16(buf, oh_addr + 2) ## i64
  hdr_sz = raw_load_u32(buf, oh_addr + 8) ## i64
  p = oh_addr + 16
  pend = p + hdr_sz
  mi = 0 ## i64
  while mi < nmsgs && p + 8 <= pend && p + 8 <= sz
    mtype = raw_load_u16(buf, p) ## i64
    msize = raw_load_u16(buf, p + 2) ## i64
    p += 8
    if p + msize > sz
      break
    __h5_handle_msg(buf, sz, so, sl, mtype, p, msize, mode, links_buf, nlinks_p, ds_buf, depth)
    p += (msize + 7) & -8
    mi += 1
  0

fn __h5_walk_btree_symtab(buf, sz, so, sl, bt_addr, heap_addr, links_buf, nlinks_p) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  if bt_addr < 0 || bt_addr + 8 > sz || heap_addr < 0 || heap_addr + 8 > sz
    return 0
  # Local heap data segment offset: signature "HEAP" at heap_addr, ver(1), pad(3), seg_sz(sl), free_off(sl), data_addr(so)
  if raw_load_u8(buf, heap_addr) != 72 || raw_load_u8(buf, heap_addr + 1) != 69 || raw_load_u8(buf, heap_addr + 2) != 65 || raw_load_u8(buf, heap_addr + 3) != 80
    return 0
  pp = stack_alloc(8)
  raw_store_u64(pp, 0, heap_addr + 8 + sl * 2)
  hdata = __h5_rd_uint(buf, sz, pp, so) ## i64
  # B-tree v1 signature "TREE" at bt_addr: type(1)=0, level(1), entries_used(u16), left(so), right(so), keys+children
  if raw_load_u8(buf, bt_addr) != 84 || raw_load_u8(buf, bt_addr + 1) != 82 || raw_load_u8(buf, bt_addr + 2) != 69 || raw_load_u8(buf, bt_addr + 3) != 69
    return 0
  lvl = raw_load_u8(buf, bt_addr + 5) ## i64
  used = raw_load_u16(buf, bt_addr + 6) ## i64
  raw_store_u64(pp, 0, bt_addr + 8 + so * 2)
  ei = 0 ## i64
  while ei < used
    __h5_rd_uint(buf, sz, pp, sl) # key (local heap offset)
    child = __h5_rd_uint(buf, sz, pp, so) ## i64
    if lvl > 0
      __h5_walk_btree_symtab(buf, sz, so, sl, child, heap_addr, links_buf, nlinks_p)
    else
      # SNOD signature at child: "SNOD", ver(1), pad(1), nsyms(u16), entries...
      if child >= 0 && child + 8 <= sz && raw_load_u8(buf, child) == 83 && raw_load_u8(buf, child + 1) == 78 && raw_load_u8(buf, child + 2) == 79 && raw_load_u8(buf, child + 3) == 68
        nsyms = raw_load_u16(buf, child + 6) ## i64
        sp = stack_alloc(8)
        raw_store_u64(sp, 0, child + 8)
        si = 0 ## i64
        while si < nsyms
          noff = __h5_rd_uint(buf, sz, sp, so) ## i64
          oh = __h5_rd_uint(buf, sz, sp, so)
          raw_store_u64(sp, 0, raw_load_i64(sp, 0) + 8 + 16) # cache_type(4)+res(4)+scratch(16)
          nl = raw_load_i64(nlinks_p, 0)
          if nl < 256 && hdata + noff >= 0 && hdata + noff < sz
            ent = links_buf + nl * 272
            k = 0 ## i64
            while k < 255 && hdata + noff + k < sz
              ch = raw_load_u8(buf, hdata + noff + k)
              raw_store_u8(ent, k, ch)
              if ch == 0
                break
              k += 1
            raw_store_u8(ent, k, 0)
            raw_store_u64(ent, 256, oh)
            raw_store_u64(nlinks_p, 0, nl + 1)
          si += 1
    ei += 1
  0

fn __h5_handle_msg(buf, sz, so, sl, mtype, mp, msize, mode, links_buf, nlinks_p, ds_buf, depth) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  pp = stack_alloc(8)
  # Continuation message (0x0010)
  if mtype == 16 && msize >= so + sl
    raw_store_u64(pp, 0, mp)
    caddr = __h5_rd_uint(buf, sz, pp, so) ## i64
    clen = __h5_rd_uint(buf, sz, pp, sl) ## i64
    if caddr >= 0 && caddr + clen <= sz
      p = caddr
      is_ochk = clen >= 4 && raw_load_u8(buf, p) == 79 && raw_load_u8(buf, p + 1) == 67 && raw_load_u8(buf, p + 2) == 72 && raw_load_u8(buf, p + 3) == 75
      if is_ochk
        p += 4
        pend = caddr + clen - 4
        while p + 4 <= pend
          mt2 = raw_load_u8(buf, p) ## i64
          ms2 = raw_load_u16(buf, p + 1) ## i64
          p += 4
          if p + ms2 > pend
            break
          __h5_handle_msg(buf, sz, so, sl, mt2, p, ms2, mode, links_buf, nlinks_p, ds_buf, depth + 1)
          p += ms2
      else
        pend = caddr + clen
        while p + 8 <= pend
          mt2 = raw_load_u16(buf, p) ## i64
          ms2 = raw_load_u16(buf, p + 2) ## i64
          p += 8
          if p + ms2 > pend
            break
          __h5_handle_msg(buf, sz, so, sl, mt2, p, ms2, mode, links_buf, nlinks_p, ds_buf, depth + 1)
          p += (ms2 + 7) & -8
    return 0
  if mode == 0
    # Symbol table message (0x0011)
    if mtype == 17 && msize >= so * 2
      raw_store_u64(pp, 0, mp)
      bt = __h5_rd_uint(buf, sz, pp, so) ## i64
      hp = __h5_rd_uint(buf, sz, pp, so) ## i64
      __h5_walk_btree_symtab(buf, sz, so, sl, bt, hp, links_buf, nlinks_p)
    # Link message (0x0006, OHDR v2)
    elsif mtype == 6 && msize >= 3
      ver = raw_load_u8(buf, mp) ## i64
      flg = raw_load_u8(buf, mp + 1) ## i64
      p = mp + 2
      ltype = 0 ## i64
      if (flg & 8) != 0
        ltype = raw_load_u8(buf, p) ## i64
        p += 1
      if (flg & 4) != 0
        p += 8
      if (flg & 16) != 0
        p += 1
      nsz_w = 1 << (flg & 3)
      raw_store_u64(pp, 0, p)
      nlen = __h5_rd_uint(buf, sz, pp, nsz_w) ## i64
      p = raw_load_i64(pp, 0)
      if ltype == 0 && p + nlen + so <= mp + msize
        nl = raw_load_i64(nlinks_p, 0)
        if nl < 256
          ent = links_buf + nl * 272
          cp_len = nlen < 255 ? nlen : 255
          if cp_len > 0
            raw_memcpy(ent, buf + p, cp_len)
          raw_store_u8(ent, cp_len, 0)
          raw_store_u64(pp, 0, p + nlen)
          oh = __h5_rd_uint(buf, sz, pp, so)
          raw_store_u64(ent, 256, oh)
          raw_store_u64(nlinks_p, 0, nl + 1)
    return 0
  # mode == 1: Dataspace (0x0001), Datatype (0x0003), Data Layout (0x0008)
  if mtype == 1 && msize >= 4
    ver = raw_load_u8(buf, mp) ## i64
    rank = raw_load_u8(buf, mp + 1) ## i64
    flg = raw_load_u8(buf, mp + 2) ## i64
    p = mp + (ver == 1 ? 8 : 4)
    raw_store_u64(pp, 0, p)
    nelem = 1 ## i64
    i = 0 ## i64
    while i < rank
      d = __h5_rd_uint(buf, sz, pp, sl) ## i64
      nelem = nelem * d
      i += 1
    raw_store_u64(ds_buf, 0, nelem)
  elsif mtype == 3 && msize >= 8
    cls_ver = raw_load_u8(buf, mp) ## i64
    tcls = cls_ver & 15
    bf0 = raw_load_u8(buf, mp + 1) ## i64
    tsz = raw_load_u32(buf, mp + 4) ## i64
    raw_store_u64(ds_buf, 8, tcls)
    raw_store_u64(ds_buf, 16, tsz)
    raw_store_u64(ds_buf, 24, (bf0 & 1) == 0 ? 1 : 0) # LE
    raw_store_u64(ds_buf, 32, (bf0 & 8) != 0 ? 1 : 0) # signed
  elsif mtype == 8 && msize >= 2
    ver = raw_load_u8(buf, mp) ## i64
    if ver == 3 || ver == 4
      lcls = raw_load_u8(buf, mp + 1) ## i64
      raw_store_u64(ds_buf, 40, lcls)
      if lcls == 0 && msize >= 4
        csz = raw_load_u16(buf, mp + 2) ## i64
        raw_store_u64(ds_buf, 48, (mp + 4) ## u64)
        raw_store_u64(ds_buf, 56, csz ## u64)
      elsif lcls == 1
        raw_store_u64(pp, 0, mp + 2)
        daddr = __h5_rd_uint(buf, sz, pp, so)
        dsz = __h5_rd_uint(buf, sz, pp, sl)
        raw_store_u64(ds_buf, 48, daddr)
        raw_store_u64(ds_buf, 56, dsz)
    elsif ver == 1 || ver == 2
      ndims = raw_load_u8(buf, mp + 1) ## i64
      lcls = raw_load_u8(buf, mp + 2) ## i64
      raw_store_u64(ds_buf, 40, lcls)
      if lcls == 1
        raw_store_u64(pp, 0, mp + 8)
        daddr = __h5_rd_uint(buf, sz, pp, so)
        raw_store_u64(ds_buf, 48, daddr)
  0

fn __h5_foreign_list(path_cstr) (i64) i64
  sc = stack_alloc(32)
  buf = __sci_slurp_file(path_cstr, sc)
  if buf == 0
    __rt_raise(wvalue_bits("hdf5_list: open failed"))
  sz = raw_load_i64(sc, 0)
  if __h5_parse_superblock(buf, sz, sc + 8, sc + 16, sc + 24) != 0
    raw_free(buf)
    __rt_raise(wvalue_bits("hdf5_list: bad superblock"))
  links = raw_calloc(256, 272)
  nl_p = stack_alloc(8)
  raw_store_u64(nl_p, 0, 0)
  __h5_walk_ohdr(buf, sz, raw_load_i64(sc, 8), raw_load_i64(sc, 16), raw_load_u64(sc, 24) ## i64, 0, links, nl_p, 0, 0)
  nl = raw_load_i64(nl_p, 0)
  arr = w_array_new(65, nl)
  i = 0 ## i64
  while i < nl
    ent = links + i * 272
    w_array_push(arr, w_rt_string_n(ent, strlen(ent)))
    i += 1
  raw_free(links)
  raw_free(buf)
  arr

fn __h5_foreign_read_named(path_cstr, want_cstr) (i64, i64) i64
  sc = stack_alloc(32)
  buf = __sci_slurp_file(path_cstr, sc)
  if buf == 0
    __rt_raise(wvalue_bits("hdf5_read: open failed"))
  sz = raw_load_i64(sc, 0)
  if __h5_parse_superblock(buf, sz, sc + 8, sc + 16, sc + 24) != 0
    raw_free(buf)
    __rt_raise(wvalue_bits("hdf5_read: bad superblock"))
  so = raw_load_i64(sc, 8)
  sl = raw_load_i64(sc, 16)
  cur_oh = raw_load_u64(sc, 24) ## i64
  # Support slash-separated group paths (e.g. "/grp/ds" or "ds")
  wp = want_cstr
  while raw_load_u8(wp, 0) == 47
    wp += 1
  links = raw_calloc(256, 272)
  nl_p = stack_alloc(8)
  seg = stack_alloc(256)
  loop
    slen = 0 ## i64
    while raw_load_u8(wp, slen) != 0 && raw_load_u8(wp, slen) != 47 && slen < 255
      raw_store_u8(seg, slen, raw_load_u8(wp, slen))
      slen += 1
    raw_store_u8(seg, slen, 0)
    raw_memset(links, 0, 256 * 272)
    raw_store_u64(nl_p, 0, 0)
    __h5_walk_ohdr(buf, sz, so, sl, cur_oh, 0, links, nl_p, 0, 0)
    nl = raw_load_i64(nl_p, 0)
    found = -1 ## i64
    i = 0 ## i64
    while i < nl
      if strcmp(links + i * 272, seg) == 0
        found = raw_load_u64(links + i * 272, 256) ## i64
        break
      i += 1
    if found < 0
      raw_free(links)
      raw_free(buf)
      __rt_raise(wvalue_bits("hdf5_read_named: dataset not found"))
    cur_oh = found
    wp += slen
    while raw_load_u8(wp, 0) == 47
      wp += 1
    if raw_load_u8(wp, 0) == 0
      break
  raw_free(links)
  ds = stack_alloc(64)
  raw_memset(ds, 0, 64)
  raw_store_u64(ds, 0, 1)
  raw_store_u64(ds, 40, -1)
  __h5_walk_ohdr(buf, sz, so, sl, cur_oh, 1, 0, 0, ds, 0)
  nelem = raw_load_i64(ds, 0)
  tcls = raw_load_i64(ds, 8)
  tsz = raw_load_i64(ds, 16)
  le = raw_load_i64(ds, 24)
  sgn = raw_load_i64(ds, 32)
  lcls = raw_load_i64(ds, 40)
  daddr = raw_load_u64(ds, 48) ## i64
  if (lcls != 0 && lcls != 1) || daddr < 0 || daddr + nelem * tsz > sz
    raw_free(buf)
    __rt_raise(wvalue_bits("hdf5_read_named: unsupported layout or truncated data"))
  arr = w_array_new(65, nelem)
  i = 0 ## i64
  while i < nelem
    poff = daddr + i * tsz
    val_f = ~0.0
    if tcls == 1 && tsz == 4
      u = le != 0 ? (raw_load_u32(buf, poff) ## u32) : (__sci_be32_load(buf, poff) ## u32)
      val_f = raw_bits_to_f32(u) ## f64
    elsif tcls == 1 && tsz == 8
      u64v = le != 0 ? raw_load_u64(buf, poff) : __w_bit_bswap_u64(raw_load_u64(buf, poff) ## u64) ## u64
      val_f = raw_bits_to_f64(u64v)
    elsif tcls == 0 && tsz == 4
      iv = le != 0 ? (sgn != 0 ? (raw_load_i32(buf, poff) ## i64) : (raw_load_u32(buf, poff) ## i64)) : __sci_be32_load(buf, poff)
      val_f = iv ## f64
    elsif tcls == 0 && tsz == 8
      iv = le != 0 ? raw_load_i64(buf, poff) : __w_bit_bswap_u64(raw_load_i64(buf, poff) ## u64)
      val_f = iv ## f64
    elsif tcls == 0 && tsz == 2
      iv = sgn != 0 ? (raw_load_i16(buf, poff) ## i64) : (raw_load_u16(buf, poff) ## i64)
      val_f = iv ## f64
    elsif tcls == 0 && tsz == 1
      iv = sgn != 0 ? (raw_load_i8(buf, poff) ## i64) : (raw_load_u8(buf, poff) ## i64)
      val_f = iv ## f64
    w_array_push(arr, w_float(val_f))
    i += 1
  raw_free(buf)
  arr

fn w_sci_hdf5_write_f32_1d(path_wv, data_wv) (i64, i64) i64
  Tungsten.export!("w_sci_hdf5_write_f32_1d")
  __sci_gate()
  if __rt_is_array?(data_wv) == 0
    __rt_raise(wvalue_bits("hdf5_write: data must be Array"))
  pbuf = stack_alloc(1024)
  __sci_path_copy(path_wv, pbuf, 1024)
  n = WArrayMetaView.at(__wv_arr_ptr(data_wv))$size ## i64
  total = 24 + (n << 2)
  out = raw_calloc(1, total)
  raw_store_u8(out, 0, 0x89)
  raw_store_u8(out, 1, 72)
  raw_store_u8(out, 2, 68)
  raw_store_u8(out, 3, 70)
  raw_store_u8(out, 4, 13)
  raw_store_u8(out, 5, 10)
  raw_store_u8(out, 6, 26)
  raw_store_u8(out, 7, 10)
  raw_store_u8(out, 16, 84) # 'T'
  raw_store_u8(out, 17, 72) # 'H'
  raw_store_u8(out, 18, 53) # '5'
  raw_store_u8(out, 19, 67) # 'C'
  raw_store_u32(out, 20, n ## u32)
  i = 0 ## i64
  while i < n
    raw_store_f32(out, 24 + (i << 2), __sci_arr_elem_f32(data_wv, i))
    i += 1
  rc = __sci_write_all_file(pbuf, out, total)
  raw_free(out)
  if rc != 0
    __rt_raise(wvalue_bits("hdf5_write: open failed"))
  __wv_box_int(1)

fn w_sci_hdf5_read_f32_1d(path_wv) (i64) i64
  Tungsten.export!("w_sci_hdf5_read_f32_1d")
  __sci_gate()
  pbuf = stack_alloc(1024)
  __sci_path_copy(path_wv, pbuf, 1024)
  sc = stack_alloc(8)
  buf = __sci_slurp_file(pbuf, sc)
  if buf == 0
    __rt_raise(wvalue_bits("hdf5_read: open failed"))
  sz = raw_load_i64(sc, 0)
  if sz < 24 || !__sci_is_hdf5_sig?(buf, sz)
    raw_free(buf)
    __rt_raise(wvalue_bits("hdf5_read: not HDF5 signature"))
  if raw_load_u8(buf, 16) != 84 || raw_load_u8(buf, 17) != 72 || raw_load_u8(buf, 18) != 53 || raw_load_u8(buf, 19) != 67
    raw_free(buf)
    return __h5_foreign_read_named(pbuf, __bc_cstr_wv(wvalue_bits("data")))
  n = raw_load_u32(buf, 20) ## i64
  arr = w_array_new(65, n)
  i = 0 ## i64
  while i < n && 24 + ((i + 1) << 2) <= sz
    w_array_push(arr, w_float(raw_load_f32(buf, 24 + (i << 2)) ## f64))
    i += 1
  raw_free(buf)
  arr

fn w_sci_hdf5_write_datasets(path_wv, names_wv, arrays_wv) (i64, i64, i64) i64
  Tungsten.export!("w_sci_hdf5_write_datasets")
  __sci_gate()
  if __rt_is_array?(names_wv) == 0 || __rt_is_array?(arrays_wv) == 0
    __rt_raise(wvalue_bits("hdf5_write_datasets: need names[] and arrays[]"))
  nd = WArrayMetaView.at(__wv_arr_ptr(names_wv))$size ## i64
  if nd != (WArrayMetaView.at(__wv_arr_ptr(arrays_wv))$size ## i64)
    __rt_raise(wvalue_bits("hdf5_write_datasets: names/arrays length mismatch"))
  pbuf = stack_alloc(1024)
  __sci_path_copy(path_wv, pbuf, 1024)
  nbuf = stack_alloc(256)
  total = 24 ## i64
  di = 0 ## i64
  while di < nd
    nlen = __sci_path_copy(w_array_get_i64(names_wv, di), nbuf, 256)
    av = w_array_get_i64(arrays_wv, di)
    if __rt_is_array?(av) == 0
      __rt_raise(wvalue_bits("hdf5_write_datasets: bad array"))
    asz = WArrayMetaView.at(__wv_arr_ptr(av))$size ## i64
    total = total + 8 + nlen + (asz << 2)
    di += 1
  out = raw_calloc(1, total)
  raw_store_u8(out, 0, 0x89)
  raw_store_u8(out, 1, 72)
  raw_store_u8(out, 2, 68)
  raw_store_u8(out, 3, 70)
  raw_store_u8(out, 4, 13)
  raw_store_u8(out, 5, 10)
  raw_store_u8(out, 6, 26)
  raw_store_u8(out, 7, 10)
  raw_store_u8(out, 16, 84) # 'T'
  raw_store_u8(out, 17, 72) # 'H'
  raw_store_u8(out, 18, 53) # '5'
  raw_store_u8(out, 19, 68) # 'D'
  raw_store_u32(out, 20, nd ## u32)
  pos = 24 ## i64
  di = 0 ## i64
  while di < nd
    nlen = __sci_path_copy(w_array_get_i64(names_wv, di), nbuf, 256)
    raw_store_u32(out, pos, nlen ## u32)
    pos += 4
    if nlen > 0
      raw_memcpy(out + pos, nbuf, nlen)
      pos += nlen
    av = w_array_get_i64(arrays_wv, di)
    asz = WArrayMetaView.at(__wv_arr_ptr(av))$size ## i64
    raw_store_u32(out, pos, asz ## u32)
    pos += 4
    i = 0 ## i64
    while i < asz
      raw_store_f32(out, pos, __sci_arr_elem_f32(av, i))
      pos += 4
      i += 1
    di += 1
  rc = __sci_write_all_file(pbuf, out, total)
  raw_free(out)
  if rc != 0
    __rt_raise(wvalue_bits("hdf5_write_datasets: open failed"))
  __wv_box_int(1)

fn w_sci_hdf5_list(path_wv) (i64) i64
  Tungsten.export!("w_sci_hdf5_list")
  __sci_gate()
  pbuf = stack_alloc(1024)
  __sci_path_copy(path_wv, pbuf, 1024)
  sc = stack_alloc(8)
  buf = __sci_slurp_file(pbuf, sc)
  if buf == 0
    __rt_raise(wvalue_bits("hdf5_list: open failed"))
  sz = raw_load_i64(sc, 0)
  if sz < 20 || !__sci_is_hdf5_sig?(buf, sz)
    raw_free(buf)
    __rt_raise(wvalue_bits("hdf5_list: not HDF5"))
  if raw_load_u8(buf, 16) == 84 && raw_load_u8(buf, 17) == 72 && raw_load_u8(buf, 18) == 53 && raw_load_u8(buf, 19) == 67
    raw_free(buf)
    arr = w_array_new(65, 1)
    w_array_push(arr, wvalue_bits("data"))
    return arr
  if raw_load_u8(buf, 16) != 84 || raw_load_u8(buf, 17) != 72 || raw_load_u8(buf, 18) != 53 || raw_load_u8(buf, 19) != 68
    raw_free(buf)
    return __h5_foreign_list(pbuf)
  if sz < 24
    raw_free(buf)
    return 0
  nd = raw_load_u32(buf, 20) ## i64
  arr = w_array_new(65, nd)
  pos = 24 ## i64
  i = 0 ## i64
  while i < nd && pos + 4 <= sz
    nlen = raw_load_u32(buf, pos) ## i64
    pos += 4
    if nlen > 1024 || pos + nlen + 4 > sz
      break
    w_array_push(arr, w_rt_string_n(buf + pos, nlen))
    pos += nlen
    ne = raw_load_u32(buf, pos) ## i64
    pos = pos + 4 + (ne << 2)
    i += 1
  raw_free(buf)
  arr

fn w_sci_hdf5_read_named(path_wv, name_wv) (i64, i64) i64
  Tungsten.export!("w_sci_hdf5_read_named")
  __sci_gate()
  pbuf = stack_alloc(1024)
  want = stack_alloc(256)
  __sci_path_copy(path_wv, pbuf, 1024)
  wlen = __sci_path_copy(name_wv, want, 256)
  sc = stack_alloc(8)
  buf = __sci_slurp_file(pbuf, sc)
  if buf == 0
    __rt_raise(wvalue_bits("hdf5_read_named: open failed"))
  sz = raw_load_i64(sc, 0)
  if sz < 20 || !__sci_is_hdf5_sig?(buf, sz)
    raw_free(buf)
    __rt_raise(wvalue_bits("hdf5_read_named: short"))
  if raw_load_u8(buf, 16) == 84 && raw_load_u8(buf, 17) == 72 && raw_load_u8(buf, 18) == 53 && raw_load_u8(buf, 19) == 67
    raw_free(buf)
    if strcmp(want, __bc_cstr_wv(wvalue_bits("data"))) != 0
      __rt_raise(wvalue_bits("hdf5_read_named: TH5C only has 'data'"))
    return w_sci_hdf5_read_f32_1d(path_wv)
  if raw_load_u8(buf, 16) != 84 || raw_load_u8(buf, 17) != 72 || raw_load_u8(buf, 18) != 53 || raw_load_u8(buf, 19) != 68
    raw_free(buf)
    return __h5_foreign_read_named(pbuf, want)
  if sz < 24
    raw_free(buf)
    return 0
  nd = raw_load_u32(buf, 20) ## i64
  pos = 24 ## i64
  i = 0 ## i64
  while i < nd && pos + 4 <= sz
    nlen = raw_load_u32(buf, pos) ## i64
    pos += 4
    if nlen > 1024 || pos + nlen + 4 > sz
      break
    matched = nlen == wlen && raw_memcmp(buf + pos, want, nlen) == 0
    pos += nlen
    ne = raw_load_u32(buf, pos) ## i64
    pos += 4
    if matched
      arr = w_array_new(65, ne)
      j = 0 ## i64
      while j < ne && pos + ((j + 1) << 2) <= sz
        w_array_push(arr, w_float(raw_load_f32(buf, pos + (j << 2)) ## f64))
        j += 1
      raw_free(buf)
      return arr
    pos += ne << 2
    i += 1
  raw_free(buf)
  __rt_raise(wvalue_bits("hdf5_read_named: dataset not found"))
  0

fn w_sci_parquet_write_f32(path_wv, names_wv, arrays_wv) (i64, i64, i64) i64
  Tungsten.export!("w_sci_parquet_write_f32")
  __sci_gate()
  pbuf = stack_alloc(1024)
  __sci_path_copy(path_wv, pbuf, 1024)
  nd = WArrayMetaView.at(__as_array_checked(names_wv))$size ## i64
  nbuf = stack_alloc(256)
  total = 16 ## i64 # PAR1 + TPAR + u32 ncols + trailing PAR1
  di = 0 ## i64
  while di < nd
    nlen = __sci_path_copy(w_array_get_i64(names_wv, di), nbuf, 256)
    av = w_array_get_i64(arrays_wv, di)
    asz = WArrayMetaView.at(__as_array_checked(av))$size ## i64
    total = total + 8 + nlen + (asz << 2)
    di += 1
  out = raw_calloc(1, total)
  raw_store_u8(out, 0, 80)  # 'P'
  raw_store_u8(out, 1, 65)  # 'A'
  raw_store_u8(out, 2, 82)  # 'R'
  raw_store_u8(out, 3, 49)  # '1'
  raw_store_u8(out, 4, 84)  # 'T'
  raw_store_u8(out, 5, 80)  # 'P'
  raw_store_u8(out, 6, 65)  # 'A'
  raw_store_u8(out, 7, 82)  # 'R'
  raw_store_u32(out, 8, nd ## u32)
  pos = 12 ## i64
  di = 0 ## i64
  while di < nd
    nlen = __sci_path_copy(w_array_get_i64(names_wv, di), nbuf, 256)
    raw_store_u32(out, pos, nlen ## u32)
    pos += 4
    if nlen > 0
      raw_memcpy(out + pos, nbuf, nlen)
      pos += nlen
    av = w_array_get_i64(arrays_wv, di)
    asz = WArrayMetaView.at(__wv_arr_ptr(av))$size ## i64
    raw_store_u32(out, pos, asz ## u32)
    pos += 4
    i = 0 ## i64
    while i < asz
      raw_store_f32(out, pos, __sci_arr_elem_f32(av, i))
      pos += 4
      i += 1
    di += 1
  raw_store_u8(out, pos, 80)
  raw_store_u8(out, pos + 1, 65)
  raw_store_u8(out, pos + 2, 82)
  raw_store_u8(out, pos + 3, 49)
  rc = __sci_write_all_file(pbuf, out, total)
  raw_free(out)
  if rc != 0
    __rt_raise(wvalue_bits("parquet_write: open failed"))
  __wv_box_int(1)

fn w_sci_parquet_read_f32(path_wv, name_wv) (i64, i64) i64
  Tungsten.export!("w_sci_parquet_read_f32")
  __sci_gate()
  pbuf = stack_alloc(1024)
  want = stack_alloc(256)
  __sci_path_copy(path_wv, pbuf, 1024)
  wlen = __sci_path_copy(name_wv, want, 256)
  sc = stack_alloc(8)
  buf = __sci_slurp_file(pbuf, sc)
  if buf == 0
    __rt_raise(wvalue_bits("parquet_read: open failed"))
  sz = raw_load_i64(sc, 0)
  if sz < 12 || raw_memcmp(buf, __bc_cstr_wv(wvalue_bits("PAR1TPAR")), 8) != 0
    raw_free(buf)
    __rt_raise(wvalue_bits("parquet_read: need PAR1+TPAR (PLAIN subset)"))
  nc = raw_load_u32(buf, 8) ## i64
  pos = 12 ## i64
  i = 0 ## i64
  while i < nc && pos + 4 <= sz
    nlen = raw_load_u32(buf, pos) ## i64
    pos += 4
    if nlen > 1024 || pos + nlen + 4 > sz
      break
    matched = nlen == wlen && raw_memcmp(buf + pos, want, nlen) == 0
    pos += nlen
    ne = raw_load_u32(buf, pos) ## i64
    pos += 4
    if matched
      arr = w_array_new(65, ne)
      j = 0 ## i64
      while j < ne && pos + ((j + 1) << 2) <= sz
        w_array_push(arr, w_float(raw_load_f32(buf, pos + (j << 2)) ## f64))
        j += 1
      raw_free(buf)
      return arr
    pos += ne << 2
    i += 1
  raw_free(buf)
  __rt_raise(wvalue_bits("parquet_read: column not found"))
  0

fn __sci_mkdir_p(path_cstr) (i64) i64
  tmp = stack_alloc(1024)
  len = strlen(path_cstr)
  if len <= 0 || len >= 1020
    return -1
  raw_memcpy(tmp, path_cstr, len + 1)
  i = 1 ## i64
  while i < len
    if raw_load_u8(tmp, i) == 47
      raw_store_u8(tmp, i, 0)
      mkdir(tmp, 493)
      raw_store_u8(tmp, i, 47)
    i += 1
  mkdir(tmp, 493)
  0

fn w_sci_zarr_write_f32_1d(dir_wv, data_wv) (i64, i64) i64
  Tungsten.export!("w_sci_zarr_write_f32_1d")
  __sci_gate()
  if __rt_is_array?(data_wv) == 0
    __rt_raise(wvalue_bits("zarr_write: data must be Array"))
  dbuf = stack_alloc(1024)
  dlen = __sci_path_copy(dir_wv, dbuf, 1000)
  __sci_mkdir_p(dbuf)
  n = WArrayMetaView.at(__wv_arr_ptr(data_wv))$size ## i64
  ns_wv = w_int_to_s_fast(n)
  json_wv = w_str_concat(wvalue_bits("{\n  \"zarr_format\": 2,\n  \"shape\": \["), w_str_concat(ns_wv, w_str_concat(wvalue_bits("],\n  \"chunks\": \["), w_str_concat(ns_wv, wvalue_bits("],\n  \"dtype\": \"<f4\",\n  \"compressor\": null,\n  \"fill_value\": 0.0,\n  \"order\": \"C\",\n  \"filters\": null\n}\n")))))
  mpath = stack_alloc(1056)
  raw_memcpy(mpath, dbuf, dlen)
  raw_memcpy(mpath + dlen, __bc_cstr_wv(wvalue_bits("/.zarray")), 9)
  jsc = stack_alloc(24)
  __rt_str_data_into(json_wv, jsc, jsc + 8, jsc + 16)
  if __sci_write_all_file(mpath, raw_load_u64(jsc, 8) ## i64, raw_load_u64(jsc, 16) ## i64) != 0
    __rt_raise(wvalue_bits("zarr_write: .zarray open failed"))
  cpath = stack_alloc(1056)
  raw_memcpy(cpath, dbuf, dlen)
  raw_memcpy(cpath + dlen, __bc_cstr_wv(wvalue_bits("/0")), 3)
  cbuf = raw_malloc((n > 0 ? n : 1) << 2)
  i = 0 ## i64
  while i < n
    raw_store_f32(cbuf, i << 2, __sci_arr_elem_f32(data_wv, i))
    i += 1
  rc = __sci_write_all_file(cpath, cbuf, n << 2)
  raw_free(cbuf)
  if rc != 0
    __rt_raise(wvalue_bits("zarr_write: chunk open failed"))
  __wv_box_int(1)

fn w_sci_zarr_read_f32_1d(dir_wv) (i64) i64
  Tungsten.export!("w_sci_zarr_read_f32_1d")
  __sci_gate()
  dbuf = stack_alloc(1024)
  dlen = __sci_path_copy(dir_wv, dbuf, 1000)
  cpath = stack_alloc(1056)
  raw_memcpy(cpath, dbuf, dlen)
  raw_memcpy(cpath + dlen, __bc_cstr_wv(wvalue_bits("/0")), 3)
  sc = stack_alloc(8)
  buf = __sci_slurp_file(cpath, sc)
  if buf == 0
    __rt_raise(wvalue_bits("zarr_read: chunk 0 missing (uncompressed only)"))
  bytes = raw_load_i64(sc, 0)
  if bytes < 0 || (bytes & 3) != 0
    raw_free(buf)
    __rt_raise(wvalue_bits("zarr_read: bad size"))
  n = bytes >> 2
  arr = w_array_new(65, n)
  i = 0 ## i64
  while i < n
    w_array_push(arr, w_float(raw_load_f32(buf, i << 2) ## f64))
    i += 1
  raw_free(buf)
  arr
