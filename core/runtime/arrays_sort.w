# Native Tungsten Array Sorting, Zero-Copy Fused Sign-Flipping LSD Radix Sort,
# Width-Specialized Aligned PDQ/IPNSort, Counting Sort, Block Mergesort, Shuffle, & Uniq.
# Companion to core/runtime/arrays.w — retires pdqsort.inc, ipnsort.inc,
# radixsort.inc, timsort.inc, skasort.inc, and wolfsort.inc.

# ---- Pooled Scratch Buffer for LSD Radix & Polymorphic Mergesort ----

fn __rdx_scratch_acquire(bytes, pooled_out) (u64, i64) i64
  b_i = bytes ## i64
  st_addr = __arr_state()
  st = WArraysStateView.at(st_addr)
  if b_i >= 0 && b_i <= 33554432 && raw_atomic_cas_u64(st_addr + 680, 0 ## u64, 1 ## u64) == 1
    cap = st$rdx_scratch_cap ## i64
    ptr = st$rdx_scratch_ptr ## i64
    if cap < b_i
      np = realloc(ptr, b_i > 0 ? b_i : 8) ## i64
      if np == 0
        raw_atomic_store_u64(st_addr + 680, 0 ## u64)
        ptr_store_u32(pooled_out, 0)
        return malloc(b_i > 0 ? b_i : 8) ## i64
      st$rdx_scratch_ptr = np ## u64
      st$rdx_scratch_cap = b_i ## u64
      ptr = np
    ptr_store_u32(pooled_out, 1)
    return ptr
  ptr_store_u32(pooled_out, 0)
  malloc(b_i > 0 ? b_i : 8) ## i64

fn __rdx_scratch_release(ptr, pooled) (i64, u32) i64
  if pooled != 0
    raw_atomic_store_u64(__arr_state() + 680, 0 ## u64)
  elsif ptr != 0
    free(ptr)
  0

# ---- Order-Preserving Bitwise Key Transforms (64-bit, 32-bit, 16-bit) ----

fn __key_encode_64(w, mode) (u64, i64) u64
  Tungsten.alwaysinline!
  if mode == 1
    return w ^ 0x8000_0000_0000_0000
  if mode == 2
    if (w & 0x7FF0_0000_0000_0000) == 0x7FF0_0000_0000_0000 && (w & 0x000F_FFFF_FFFF_FFFF) != 0
      return 0xFFFF_FFFF_FFFF_FFFF
    return (w >> 63) != 0 ? (w ^ 0xFFFF_FFFF_FFFF_FFFF) : (w ^ 0x8000_0000_0000_0000)
  w

fn __key_decode_64(k, mode) (u64, i64) u64
  Tungsten.alwaysinline!
  if mode == 1
    return k ^ 0x8000_0000_0000_0000
  if mode == 2
    if k == 0xFFFF_FFFF_FFFF_FFFF
      return 0x7FF8_0000_0000_0000
    return (k >> 63) != 0 ? (k ^ 0x8000_0000_0000_0000) : (k ^ 0xFFFF_FFFF_FFFF_FFFF)
  k

fn __key_encode_32(w, mode) (u64, i64) u64
  Tungsten.alwaysinline!
  u = w & 0xFFFF_FFFF
  if mode == 1
    return u ^ 0x8000_0000
  if mode == 2
    if (u & 0x7F80_0000) == 0x7F80_0000 && (u & 0x007F_FFFF) != 0
      return 0xFFFF_FFFF
    return (u >> 31) != 0 ? ((u ^ 0xFFFF_FFFF) & 0xFFFF_FFFF) : (u ^ 0x8000_0000)
  u

fn __key_decode_32(k, mode) (u64, i64) u64
  Tungsten.alwaysinline!
  if mode == 1
    return k ^ 0x8000_0000
  if mode == 2
    if k == 0xFFFF_FFFF
      return 0x7FC0_0000
    return (k >> 31) != 0 ? (k ^ 0x8000_0000) : ((k ^ 0xFFFF_FFFF) & 0xFFFF_FFFF)
  k

fn __u64_at(base, off) (i64, i64) u64
  Tungsten.alwaysinline!
  ptr_load_u64(base, off) ## u64

fn __u32_at(base, off) (i64, i64) u32
  Tungsten.alwaysinline!
  ptr_load_u32(base, off) ## u32

# ---- Width-Specialized Aligned Insertion & Introsort (64-bit & 32-bit) ----

fn __ins_sort_u64(base, lo, hi) (i64, i64, i64) i64
  Tungsten.inline!
  i = lo + 1
  while i < hi
    v = __u64_at(base, i << 3)
    j = i
    while j > lo
      prev = __u64_at(base, (j - 1) << 3)
      if prev <= v
        break
      ptr_store_u64(base, j << 3, prev)
      j -= 1
    ptr_store_u64(base, j << 3, v)
    i += 1
  0

fn __pdq_u64(base, lo_in, hi_in, depth_in) (i64, i64, i64, i64) i64
  lo = lo_in
  hi = hi_in
  depth = depth_in
  while hi - lo > 24
    if depth <= 0
      n = hi - lo
      i = (n >> 1) - 1
      while i >= 0
        r = i
        while true
          l = (r << 1) + 1
          rr = l + 1
          m = r
          if l < n && __u64_at(base, (lo + m) << 3) < __u64_at(base, (lo + l) << 3)
            m = l
          if rr < n && __u64_at(base, (lo + m) << 3) < __u64_at(base, (lo + rr) << 3)
            m = rr
          if m == r
            break
          tr = __u64_at(base, (lo + r) << 3)
          ptr_store_u64(base, (lo + r) << 3, __u64_at(base, (lo + m) << 3))
          ptr_store_u64(base, (lo + m) << 3, tr)
          r = m
        i -= 1
      e = n - 1
      while e > 0
        t0 = __u64_at(base, lo << 3)
        ptr_store_u64(base, lo << 3, __u64_at(base, (lo + e) << 3))
        ptr_store_u64(base, (lo + e) << 3, t0)
        r = 0 ## i64
        while true
          l = (r << 1) + 1
          rr = l + 1
          m = r
          if l < e && __u64_at(base, (lo + m) << 3) < __u64_at(base, (lo + l) << 3)
            m = l
          if rr < e && __u64_at(base, (lo + m) << 3) < __u64_at(base, (lo + rr) << 3)
            m = rr
          if m == r
            break
          tr = __u64_at(base, (lo + r) << 3)
          ptr_store_u64(base, (lo + r) << 3, __u64_at(base, (lo + m) << 3))
          ptr_store_u64(base, (lo + m) << 3, tr)
          r = m
        e -= 1
      return 0
    depth -= 1
    mid = lo + ((hi - lo) >> 1)
    last = hi - 1
    va = __u64_at(base, lo << 3)
    vb = __u64_at(base, mid << 3)
    vc = __u64_at(base, last << 3)
    if vb < va
      t = va
      va = vb
      vb = t
    if vc < vb
      t = vb
      vb = vc
      vc = t
      if vb < va
        t2 = va
        va = vb
        vb = t2
    ptr_store_u64(base, lo << 3, va)
    ptr_store_u64(base, mid << 3, vb)
    ptr_store_u64(base, last << 3, vc)
    piv = vb
    i = lo + 1
    j = last - 1
    while true
      while __u64_at(base, i << 3) < piv
        i += 1
      while __u64_at(base, j << 3) > piv
        j -= 1
      if i >= j
        break
      ti = __u64_at(base, i << 3)
      ptr_store_u64(base, i << 3, __u64_at(base, j << 3))
      ptr_store_u64(base, j << 3, ti)
      i += 1
      j -= 1
    if i - lo < hi - i
      __pdq_u64(base, lo, i, depth)
      lo = i
    else
      __pdq_u64(base, i, hi, depth)
      hi = i
  __ins_sort_u64(base, lo, hi)

fn __ins_sort_u32(base, lo, hi) (i64, i64, i64) i64
  Tungsten.inline!
  i = lo + 1
  while i < hi
    v = __u32_at(base, i << 2)
    j = i
    while j > lo
      prev = __u32_at(base, (j - 1) << 2)
      if prev <= v
        break
      ptr_store_u32(base, j << 2, prev)
      j -= 1
    ptr_store_u32(base, j << 2, v)
    i += 1
  0

fn __pdq_u32(base, lo_in, hi_in, depth_in) (i64, i64, i64, i64) i64
  lo = lo_in
  hi = hi_in
  depth = depth_in
  while hi - lo > 24
    if depth <= 0
      __ins_sort_u32(base, lo, hi)
      return 0
    depth -= 1
    mid = lo + ((hi - lo) >> 1)
    piv = __u32_at(base, mid << 2)
    i = lo
    j = hi - 1
    while i <= j
      while __u32_at(base, i << 2) < piv
        i += 1
      while __u32_at(base, j << 2) > piv
        j -= 1
      if i <= j
        ti = __u32_at(base, i << 2)
        ptr_store_u32(base, i << 2, __u32_at(base, j << 2))
        ptr_store_u32(base, j << 2, ti)
        i += 1
        j -= 1
    if j - lo < hi - i
      if lo < j + 1
        __pdq_u32(base, lo, j + 1, depth)
      lo = i
    else
      if i < hi
        __pdq_u32(base, i, hi, depth)
      hi = j + 1
  __ins_sort_u32(base, lo, hi)

fn __rdx64_hist16_signed(src_p, n, h16) (i64, i64, i64) i64
  Tungsten.noinline!
  sbit = 0x8000_0000_0000_0000
  p = src_p
  end_p = src_p + (n << 3)
  end2 = end_p - 8
  while p < end2
    k0 = (ptr_load_u64(p) ## u64) ^ sbit
    k1 = (ptr_load_u64(p, 8) ## u64) ^ sbit
    sp0 = h16 + (((k0 >> 48) << 2) ## i64)
    ptr_store_u32(sp0, (ptr_load_u32(sp0) ## u32) + 1)
    sp1 = h16 + (((k1 >> 48) << 2) ## i64)
    ptr_store_u32(sp1, (ptr_load_u32(sp1) ## u32) + 1)
    p += 16
  if p < end_p
    k = (ptr_load_u64(p) ## u64) ^ sbit
    sp = h16 + (((k >> 48) << 2) ## i64)
    ptr_store_u32(sp, (ptr_load_u32(sp) ## u32) + 1)
  0

fn __rdx64_hist16_general(src_p, n, h16, mode) (i64, i64, i64, i64) i64
  Tungsten.noinline!
  p = src_p
  end_p = src_p + (n << 3)
  while p < end_p
    k = __key_encode_64(ptr_load_u64(p) ## u64, mode)
    sp = h16 + (((k >> 48) << 2) ## i64)
    ptr_store_u32(sp, (ptr_load_u32(sp) ## u32) + 1)
    p += 8
  0

fn __rdx64_scatter_top8_signed(src_p, dst_p, n, h8) (i64, i64, i64, i64) i64
  Tungsten.noinline!
  p = src_p
  end_p = src_p + (n << 3)
  end2 = end_p - 8
  while p < end2
    k0 = ptr_load_u64(p) ## u64
    k1 = ptr_load_u64(p, 8) ## u64
    sp0 = h8 + ((((k0 >> 56) ^ 128) << 2) ## i64)
    pos0 = ptr_load_u32(sp0) ## i64
    ptr_store_u32(sp0, (pos0 + 1) ## u32)
    ptr_store_u64(dst_p, pos0 << 3, k0)
    sp1 = h8 + ((((k1 >> 56) ^ 128) << 2) ## i64)
    pos1 = ptr_load_u32(sp1) ## i64
    ptr_store_u32(sp1, (pos1 + 1) ## u32)
    ptr_store_u64(dst_p, pos1 << 3, k1)
    p += 16
  if p < end_p
    k = ptr_load_u64(p) ## u64
    sp = h8 + ((((k >> 56) ^ 128) << 2) ## i64)
    pos = ptr_load_u32(sp) ## i64
    ptr_store_u32(sp, (pos + 1) ## u32)
    ptr_store_u64(dst_p, pos << 3, k)
  0

fn __rdx64_scatter_top8_general(src_p, dst_p, n, h8, mode) (i64, i64, i64, i64, i64) i64
  Tungsten.noinline!
  p = src_p
  end_p = src_p + (n << 3)
  while p < end_p
    k = __key_encode_64(ptr_load_u64(p) ## u64, mode)
    sp = h8 + (((k >> 56) << 2) ## i64)
    pos = ptr_load_u32(sp) ## i64
    ptr_store_u32(sp, (pos + 1) ## u32)
    ptr_store_u64(dst_p, pos << 3, k)
    p += 8
  0

fn __ins_sort_i64_len(base, len) (i64, i64) i64
  Tungsten.noinline!
  prev = ptr_load_u64(base) ## i64
  p = base + 8
  ep = base + (len << 3)
  while p < ep
    v = ptr_load_u64(p) ## i64
    if prev > v
      q = p
      ptr_store_u64(q, prev ## u64)
      q -= 8
      while q > base
        pv = ptr_load_u64(q - 8) ## i64
        if pv <= v
          break
        ptr_store_u64(q, pv ## u64)
        q -= 8
      ptr_store_u64(q, v ## u64)
    else
      prev = v
    p += 8
  0

fn __ins_sort_u64_ptr(base, lo, hi) (i64, i64, i64) i64
  Tungsten.noinline!
  p = base + ((lo + 1) << 3)
  ep = base + (hi << 3)
  lo_p = base + (lo << 3)
  while p < ep
    v = ptr_load_u64(p) ## u64
    prev = ptr_load_u64(p - 8) ## u64
    if prev > v
      q = p
      ptr_store_u64(q, prev)
      q -= 8
      while q > lo_p
        pv = ptr_load_u64(q - 8) ## u64
        if pv <= v
          break
        ptr_store_u64(q, pv)
        q -= 8
      ptr_store_u64(q, v)
    p += 8
  0

# Dedicated zero-spill Pass-2 scatter (6-bit sub-bucket `(k >> 50) & 63` from precomputed `h14` slice!).
fn __rdx64_msd_b6_signed_pdq_fallback(dst_b, blen) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  sbit = 0x8000_0000_0000_0000
  q = dst_b
  q_end = dst_b + (blen << 3)
  while q < q_end
    ptr_store_u64(q, (ptr_load_u64(q) ## u64) ^ sbit)
    q += 8
  __pdq_u64(dst_b, 0, blen, 16)
  q = dst_b
  while q < q_end
    ptr_store_u64(q, (ptr_load_u64(q) ## u64) ^ sbit)
    q += 8
  0

fn __rdx64_sub8_scatter_raw(src_b, dst_b, blen, hsub) (i64, i64, i64, i64) i64
  Tungsten.noinline!
  p = src_b
  ep = src_b + (blen << 3)
  ep2 = ep - 8
  while p < ep2
    k0 = ptr_load_u64(p) ## u64
    k1 = ptr_load_u64(p, 8) ## u64
    sp0 = hsub + ((((k0 >> 48) & 255) << 2) ## i64)
    pos0 = ptr_load_u32(sp0) ## i64
    ptr_store_u32(sp0, (pos0 + 1) ## u32)
    ptr_store_u64(dst_b, pos0 << 3, k0)
    sp1 = hsub + ((((k1 >> 48) & 255) << 2) ## i64)
    pos1 = ptr_load_u32(sp1) ## i64
    ptr_store_u32(sp1, (pos1 + 1) ## u32)
    ptr_store_u64(dst_b, pos1 << 3, k1)
    p += 16
  if p < ep
    k = ptr_load_u64(p) ## u64
    sp = hsub + ((((k >> 48) & 255) << 2) ## i64)
    pos = ptr_load_u32(sp) ## i64
    ptr_store_u32(sp, (pos + 1) ## u32)
    ptr_store_u64(dst_b, pos << 3, k)
  0

fn __rdx64_pass2_signed_all(scratch, dst_p, h8_off, hist, or_sub) (i64, i64, i64, i64, i64) i64
  Tungsten.noinline!
  bi = 0 ## i64
  while bi < 256
    blo = __u32_at(h8_off, bi << 2) ## i64
    bhi = __u32_at(h8_off, (bi + 1) << 2) ## i64
    blen = bhi - blo
    if blen > 0
      db = dst_p + (blo << 3)
      __rdx64_sub8_scatter_raw(scratch + (blo << 3), db, blen, hist + (bi << 10))
      if blen > 1
        orc = __u32_at(or_sub, bi << 2)
        if orc > 1
          if orc < 32
            __ins_sort_i64_len(db, blen)
          else
            __rdx64_msd_b6_signed_pdq_fallback(db, blen)
    bi += 1
  0

# Collapse 65,536-entry `h16` into `h8` + `h8_off` + in-place 256-entry local prefix sums + `or_sub[256]`.
# 4x unrolled inner loop eliminates 75% of loop/PHI overhead across 65,536 buckets!
fn __rdx64_prefix_h16(h16, h8, h8_off, or_sub) (i64, i64, i64, i64) i64
  Tungsten.noinline!
  total = 0 ## u32
  max_b = 0 ## u32
  b = 0 ## i64
  while b < 256
    hp = h16 + (b << 10)
    hp_end = hp + 1024
    sub_sum = 0 ## u32
    orc = 0 ## u32
    while hp < hp_end
      c0 = ptr_load_u32(hp) ## u32
      c1 = ptr_load_u32(hp, 4) ## u32
      c2 = ptr_load_u32(hp, 8) ## u32
      c3 = ptr_load_u32(hp, 12) ## u32
      orc = orc | c0 | c1 | c2 | c3
      ptr_store_u32(hp, sub_sum)
      s1 = sub_sum + c0
      ptr_store_u32(hp, 4, s1)
      s2 = s1 + c1
      ptr_store_u32(hp, 8, s2)
      s3 = s2 + c2
      ptr_store_u32(hp, 12, s3)
      sub_sum = s3 + c3
      hp += 16
    if sub_sum > max_b
      max_b = sub_sum
    ptr_store_u32(h8, b << 2, total)
    ptr_store_u32(h8_off, b << 2, total)
    ptr_store_u32(or_sub, b << 2, orc)
    total += sub_sum
    b += 1
  ptr_store_u32(h8_off, 1024, total)
  max_b ## i64

# ---- 6-Pass 11-Bit Spill-Free LSD Radix Helpers (5x 11-bit + 1x 9-bit = 64 bits) ----

fn __rdx64_hist11_signed(src_p, n, hist) (i64, i64, i64) i64
  Tungsten.noinline!
  h0 = hist
  h1 = hist + 8192
  h2 = hist + 16384
  h3 = hist + 24576
  h4 = hist + 32768
  h5 = hist + 40960
  sbit = 0x8000_0000_0000_0000
  p = src_p
  end_p = src_p + (n << 3)
  while p < end_p
    k = (ptr_load_u64(p) ## u64) ^ sbit
    b0 = ((k & 2047) << 2) ## i64
    ptr_store_u32(h0, b0, __u32_at(h0, b0) + 1)
    b1 = (((k >> 11) & 2047) << 2) ## i64
    ptr_store_u32(h1, b1, __u32_at(h1, b1) + 1)
    b2 = (((k >> 22) & 2047) << 2) ## i64
    ptr_store_u32(h2, b2, __u32_at(h2, b2) + 1)
    b3 = (((k >> 33) & 2047) << 2) ## i64
    ptr_store_u32(h3, b3, __u32_at(h3, b3) + 1)
    b4 = (((k >> 44) & 2047) << 2) ## i64
    ptr_store_u32(h4, b4, __u32_at(h4, b4) + 1)
    b5 = ((k >> 55) << 2) ## i64
    ptr_store_u32(h5, b5, __u32_at(h5, b5) + 1)
    p += 8
  0

fn __rdx64_hist11_general(src_p, n, hist, mode) (i64, i64, i64, i64) i64
  Tungsten.noinline!
  h0 = hist
  h1 = hist + 8192
  h2 = hist + 16384
  h3 = hist + 24576
  h4 = hist + 32768
  h5 = hist + 40960
  p = src_p
  end_p = src_p + (n << 3)
  while p < end_p
    k = __key_encode_64(ptr_load_u64(p) ## u64, mode)
    b0 = ((k & 2047) << 2) ## i64
    ptr_store_u32(h0, b0, __u32_at(h0, b0) + 1)
    b1 = (((k >> 11) & 2047) << 2) ## i64
    ptr_store_u32(h1, b1, __u32_at(h1, b1) + 1)
    b2 = (((k >> 22) & 2047) << 2) ## i64
    ptr_store_u32(h2, b2, __u32_at(h2, b2) + 1)
    b3 = (((k >> 33) & 2047) << 2) ## i64
    ptr_store_u32(h3, b3, __u32_at(h3, b3) + 1)
    b4 = (((k >> 44) & 2047) << 2) ## i64
    ptr_store_u32(h4, b4, __u32_at(h4, b4) + 1)
    b5 = ((k >> 55) << 2) ## i64
    ptr_store_u32(h5, b5, __u32_at(h5, b5) + 1)
    p += 8
  0

fn __rdx64_scatter11_pass(src_p, dst_p, n, hp, sh) (i64, i64, i64, i64, u64) i64
  Tungsten.noinline!
  p = src_p
  end_p = src_p + (n << 3)
  while p < end_p
    k = ptr_load_u64(p) ## u64
    bo = (((k >> sh) & 2047) << 2) ## i64
    pos = __u32_at(hp, bo) ## i64
    ptr_store_u32(hp, bo, (pos + 1) ## u32)
    ptr_store_u64(dst_p, pos << 3, k)
    p += 8
  0

fn __rdx64_scatter11_xor_in(src_p, dst_p, n, hp, sh) (i64, i64, i64, i64, u64) i64
  Tungsten.noinline!
  sbit = 0x8000_0000_0000_0000
  p = src_p
  end_p = src_p + (n << 3)
  while p < end_p
    k = (ptr_load_u64(p) ## u64) ^ sbit
    bo = (((k >> sh) & 2047) << 2) ## i64
    pos = __u32_at(hp, bo) ## i64
    ptr_store_u32(hp, bo, (pos + 1) ## u32)
    ptr_store_u64(dst_p, pos << 3, k)
    p += 8
  0

fn __rdx64_scatter11_xor_out(src_p, dst_p, n, hp, sh) (i64, i64, i64, i64, u64) i64
  Tungsten.noinline!
  sbit = 0x8000_0000_0000_0000
  p = src_p
  end_p = src_p + (n << 3)
  while p < end_p
    k = ptr_load_u64(p) ## u64
    bo = (((k >> sh) & 2047) << 2) ## i64
    pos = __u32_at(hp, bo) ## i64
    ptr_store_u32(hp, bo, (pos + 1) ## u32)
    ptr_store_u64(dst_p, pos << 3, k ^ sbit)
    p += 8
  0

# ---- Zero-Copy Fused Sign-Flipping 6-Pass 11-Bit LSD Radix Sort (64-bit) ----

fn __radix_sort_copy_64(src_p, dst_p, n, mode) (i64, i64, i64, i64) i64
  if n <= 1
    if n == 1
      ptr_store_u64(dst_p, 0, __u64_at(src_p, 0))
    return 0
  if n < 96
    i = 0 ## i64
    while i < n
      ptr_store_u64(dst_p, i << 3, __key_encode_64(__u64_at(src_p, i << 3), mode))
      i += 1
    __pdq_u64(dst_p, 0, n, 16)
    if mode != 0
      i = 0 ## i64
      while i < n
        ptr_store_u64(dst_p, i << 3, __key_decode_64(__u64_at(dst_p, i << 3), mode))
        i += 1
    return 0

  # Fast already-sorted / reverse-sorted pre-checks (bails at element 1 on random data!)
  s = 1 ## i64
  while s < n && __key_encode_64(__u64_at(src_p, (s - 1) << 3), mode) <= __key_encode_64(__u64_at(src_p, s << 3), mode)
    s += 1
  if s == n
    if dst_p != src_p
      memcpy(dst_p, src_p, n << 3)
    return 0
  s = 1 ## i64
  while s < n && __key_encode_64(__u64_at(src_p, (s - 1) << 3), mode) >= __key_encode_64(__u64_at(src_p, s << 3), mode)
    s += 1
  if s == n
    if dst_p == src_p
      li = 0 ## i64
      ri = n - 1
      while li < ri
        tv = __u64_at(dst_p, li << 3)
        ptr_store_u64(dst_p, li << 3, __u64_at(dst_p, ri << 3))
        ptr_store_u64(dst_p, ri << 3, tv)
        li += 1
        ri -= 1
    else
      i = 0 ## i64
      while i < n
        ptr_store_u64(dst_p, i << 3, __u64_at(src_p, (n - 1 - i) << 3))
        i += 1
    return 0

  # Acquire pooled scratch + 262,144B histogram buffer once (used by BOTH 16-bit fused MSD and 11-bit LSD!)
  meta = stack_alloc(3200)
  active = meta
  pooled_p = meta + 32
  h8 = meta + 64
  h8_off = meta + 1088
  or_sub = meta + 2128
  scratch = __rdx_scratch_acquire(((n << 3) + 262144) ## u64, pooled_p)
  pooled = __u32_at(pooled_p, 0)
  hist = scratch + (n << 3)

  # Fused 16-bit (256 x 256) 2-level L1D-resident MSD radix sort:
  # ONE single 256KB histogram pass computes BOTH Pass 1 (256 buckets) and all 256 Pass 2 (256 sub-bucket) tables!
  # Eliminates 256 memsets and 256 count passes (800KB read), while keeping avg sub-bucket size ~1.5 elems!
  if n >= 4096
    memset(hist, 0, 262144)
    if mode == 1
      __rdx64_hist16_signed(src_p, n, hist)
    else
      __rdx64_hist16_general(src_p, n, hist, mode)
    max_b = __rdx64_prefix_h16(hist, h8, h8_off, or_sub)
    if max_b <= 2048 && max_b < n
      if mode == 1
        __rdx64_scatter_top8_signed(src_p, scratch, n, h8)
        __rdx64_pass2_signed_all(scratch, dst_p, h8_off, hist, or_sub)
      else
        __rdx64_scatter_top8_general(src_p, scratch, n, h8, mode)
        bi = 0 ## i64
        while bi < 256
          blo = __u32_at(h8_off, bi << 2) ## i64
          bhi = __u32_at(h8_off, (bi + 1) << 2) ## i64
          blen = bhi - blo
          if blen > 0
            __rdx64_sub8_scatter_raw(scratch + (blo << 3), dst_p + (blo << 3), blen, hist + (bi << 10))
            if blen > 1
              orc = __u32_at(or_sub, bi << 2)
              if orc > 1
                if orc < 32
                  __ins_sort_u64_ptr(dst_p, blo, bhi)
                else
                  __pdq_u64(dst_p, blo, bhi, 16)
            if mode != 0
              p = dst_p + (blo << 3)
              ep = dst_p + (bhi << 3)
              while p < ep
                ptr_store_u64(p, __key_decode_64(ptr_load_u64(p) ## u64, mode))
                p += 8
          bi += 1
      __rdx_scratch_release(scratch, pooled)
      return 0

  # Fallback for skewed / low-entropy distributions: 6-pass 11-bit LSD radix (skips constant digits in O(1)!)
  memset(hist, 0, 43008)

  if mode == 1
    __rdx64_hist11_signed(src_p, n, hist)
  else
    __rdx64_hist11_general(src_p, n, hist, mode)

  fk = __key_encode_64(__u64_at(src_p, 0), mode)
  ap_cnt = 0 ## i64
  nu = n ## u32
  p = 0 ## i64
  while p < 6
    hp = hist + (p << 13)
    sh = (p * 11) ## u64
    nb = p < 5 ? 2048 : 512
    fb = ((fk >> sh) & 2047) ## i64
    if __u32_at(hp, fb << 2) != nu
      sum = 0 ## u32
      bi = 0 ## i64
      while bi < nb
        c = __u32_at(hp, bi << 2)
        ptr_store_u32(hp, bi << 2, sum)
        sum += c
        bi += 1
      ptr_store_u32(active, ap_cnt << 2, p ## u32)
      ap_cnt += 1
    p += 1

  if ap_cnt == 0
    if dst_p != src_p
      memcpy(dst_p, src_p, n << 3)
    __rdx_scratch_release(scratch, pooled)
    return 0

  if ap_cnt == 1
    p0 = __u32_at(active, 0) ## i64
    sh0 = (p0 * 11) ## u64
    hp0 = hist + (p0 << 13)
    out1 = dst_p == src_p ? scratch : dst_p
    i = 0 ## i64
    while i < n
      k = __key_encode_64(__u64_at(src_p, i << 3), mode)
      bo = (((k >> sh0) & 2047) << 2) ## i64
      pos = __u32_at(hp0, bo) ## i64
      ptr_store_u32(hp0, bo, (pos + 1) ## u32)
      ptr_store_u64(out1, pos << 3, __key_decode_64(k, mode))
      i += 1
    if dst_p == src_p
      memcpy(dst_p, out1, n << 3)
    __rdx_scratch_release(scratch, pooled)
    return 0

  # When dst_p == src_p, pass 0 cannot overwrite dst_p while reading src_p!
  inplace_odd = dst_p == src_p && (ap_cnt & 1) != 0
  cur_dst = (!inplace_odd && (ap_cnt & 1) != 0) ? dst_p : scratch
  nxt_dst = (!inplace_odd && (ap_cnt & 1) != 0) ? scratch : dst_p
  final_dst = inplace_odd ? scratch : dst_p

  # Pass 0: read src_p, encode key in registers, scatter to cur_dst
  p0 = __u32_at(active, 0) ## i64
  sh0 = (p0 * 11) ## u64
  hp0 = hist + (p0 << 13)
  if mode == 1
    __rdx64_scatter11_xor_in(src_p, cur_dst, n, hp0, sh0)
  elsif mode == 0
    __rdx64_scatter11_pass(src_p, cur_dst, n, hp0, sh0)
  else
    i = 0 ## i64
    while i < n
      k = __key_encode_64(__u64_at(src_p, i << 3), mode)
      bo = (((k >> sh0) & 2047) << 2) ## i64
      pos = __u32_at(hp0, bo) ## i64
      ptr_store_u32(hp0, bo, (pos + 1) ## u32)
      ptr_store_u64(cur_dst, pos << 3, k)
      i += 1

  # Middle passes 1 .. ap_cnt - 2: spill-free unsigned 11-bit scatter
  pi = 1 ## i64
  last_pi = ap_cnt - 1
  while pi < last_pi
    pp = __u32_at(active, pi << 2) ## i64
    __rdx64_scatter11_pass(cur_dst, nxt_dst, n, hist + (pp << 13), (pp * 11) ## u64)
    tmp_b = cur_dst
    cur_dst = nxt_dst
    nxt_dst = tmp_b
    pi += 1

  # Final pass ap_cnt - 1: scatter cur_dst -> final_dst while decoding key in registers!
  pf = __u32_at(active, last_pi << 2) ## i64
  shf = (pf * 11) ## u64
  hpf = hist + (pf << 13)
  if mode == 1
    __rdx64_scatter11_xor_out(cur_dst, final_dst, n, hpf, shf)
  elsif mode == 0
    __rdx64_scatter11_pass(cur_dst, final_dst, n, hpf, shf)
  else
    i = 0 ## i64
    while i < n
      k = __u64_at(cur_dst, i << 3)
      bo = (((k >> shf) & 2047) << 2) ## i64
      pos = __u32_at(hpf, bo) ## i64
      ptr_store_u32(hpf, bo, (pos + 1) ## u32)
      ptr_store_u64(final_dst, pos << 3, __key_decode_64(k, mode))
      i += 1

  if inplace_odd
    memcpy(dst_p, final_dst, n << 3)
  __rdx_scratch_release(scratch, pooled)
  0

# ---- Zero-Copy Fused LSD Radix Sort (32-bit, 16-bit, & 8-bit Counting Sort) ----

fn __radix_sort_copy_32(src_p, dst_p, n, mode) (i64, i64, i64, i64) i64
  if n <= 1
    if n == 1
      ptr_store_u32(dst_p, 0, __u32_at(src_p, 0))
    return 0
  if n < 96
    i = 0 ## i64
    while i < n
      ptr_store_u32(dst_p, i << 2, __key_encode_32(ptr_load_u32(src_p, i << 2) ## u64, mode) ## u32)
      i += 1
    __pdq_u32(dst_p, 0, n, 16)
    if mode != 0
      i = 0 ## i64
      while i < n
        ptr_store_u32(dst_p, i << 2, __key_decode_32(ptr_load_u32(dst_p, i << 2) ## u64, mode) ## u32)
        i += 1
    return 0

  hist = stack_alloc(4160)
  memset(hist, 0, 4096)
  active = hist + 4096
  pooled_p = hist + 4128
  sorted = true
  prev_k = 0 ## u64
  i = 0 ## i64
  while i < n
    kh = __key_encode_32(ptr_load_u32(src_p, i << 2) ## u64, mode)
    if i > 0 && kh < prev_k
      sorted = false
    prev_k = kh
    p = 0 ## i64
    while p < 4
      hp = hist + (p << 10)
      bo = (((kh >> ((p << 3) ## u64)) & 255) << 2) ## i64
      ptr_store_u32(hp, bo, __u32_at(hp, bo) + 1)
      p += 1
    i += 1
  if sorted
    if dst_p != src_p
      memcpy(dst_p, src_p, n << 2)
    return 0
  fk = __key_encode_32(ptr_load_u32(src_p, 0) ## u64, mode)
  ap_cnt = 0 ## i64
  nu = n ## u32
  p = 0 ## i64
  while p < 4
    hp = hist + (p << 10)
    fb = ((fk >> ((p << 3) ## u64)) & 255) ## i64
    if __u32_at(hp, fb << 2) != nu
      sum = 0 ## u32
      bi = 0 ## i64
      while bi < 256
        c = __u32_at(hp, bi << 2)
        ptr_store_u32(hp, bi << 2, sum)
        sum += c
        bi += 1
      ptr_store_u32(active, ap_cnt << 2, p ## u32)
      ap_cnt += 1
    p += 1
  if ap_cnt == 0
    if dst_p != src_p
      memcpy(dst_p, src_p, n << 2)
    return 0
  if ap_cnt == 1
    p0 = __u32_at(active, 0) ## i64
    sh0 = (p0 << 3) ## u64
    hp0 = hist + (p0 << 10)
    out1 = dst_p == src_p ? __rdx_scratch_acquire((n << 2) ## u64, pooled_p) : dst_p
    i = 0 ## i64
    while i < n
      k1 = __key_encode_32(ptr_load_u32(src_p, i << 2) ## u64, mode)
      bo = (((k1 >> sh0) & 255) << 2) ## i64
      pos = __u32_at(hp0, bo) ## i64
      ptr_store_u32(hp0, bo, (pos + 1) ## u32)
      ptr_store_u32(out1, pos << 2, __key_decode_32(k1, mode) ## u32)
      i += 1
    if dst_p == src_p
      memcpy(dst_p, out1, n << 2)
      __rdx_scratch_release(out1, __u32_at(pooled_p, 0))
    return 0
  scratch = __rdx_scratch_acquire((n << 2) ## u64, pooled_p)
  pooled = __u32_at(pooled_p, 0)
  inplace_odd = dst_p == src_p && (ap_cnt & 1) != 0
  cur_dst = (!inplace_odd && (ap_cnt & 1) != 0) ? dst_p : scratch
  nxt_dst = (!inplace_odd && (ap_cnt & 1) != 0) ? scratch : dst_p
  final_dst = inplace_odd ? scratch : dst_p
  p0 = __u32_at(active, 0) ## i64
  sh0 = (p0 << 3) ## u64
  hp0 = hist + (p0 << 10)
  i = 0 ## i64
  while i < n
    k0 = __key_encode_32(ptr_load_u32(src_p, i << 2) ## u64, mode)
    bo = (((k0 >> sh0) & 255) << 2) ## i64
    pos = __u32_at(hp0, bo) ## i64
    ptr_store_u32(hp0, bo, (pos + 1) ## u32)
    ptr_store_u32(cur_dst, pos << 2, k0 ## u32)
    i += 1
  pi = 1 ## i64
  last_pi = ap_cnt - 1
  while pi < last_pi
    pp = __u32_at(active, pi << 2) ## i64
    sh = (pp << 3) ## u64
    hp = hist + (pp << 10)
    i = 0 ## i64
    while i < n
      km = ptr_load_u32(cur_dst, i << 2) ## u64
      bo = (((km >> sh) & 255) << 2) ## i64
      pos = __u32_at(hp, bo) ## i64
      ptr_store_u32(hp, bo, (pos + 1) ## u32)
      ptr_store_u32(nxt_dst, pos << 2, km ## u32)
      i += 1
    tb = cur_dst
    cur_dst = nxt_dst
    nxt_dst = tb
    pi += 1
  pf = __u32_at(active, last_pi << 2) ## i64
  shf = (pf << 3) ## u64
  hpf = hist + (pf << 10)
  i = 0 ## i64
  while i < n
    kf = ptr_load_u32(cur_dst, i << 2) ## u64
    bo = (((kf >> shf) & 255) << 2) ## i64
    pos = __u32_at(hpf, bo) ## i64
    ptr_store_u32(hpf, bo, (pos + 1) ## u32)
    ptr_store_u32(final_dst, pos << 2, __key_decode_32(kf, mode) ## u32)
    i += 1
  if inplace_odd
    memcpy(dst_p, final_dst, n << 2)
  __rdx_scratch_release(scratch, pooled)
  0

fn __counting_sort_copy_8(src_p, dst_p, n, is_signed) (i64, i64, i64, bool) i64
  if n <= 1
    if n == 1
      raw_store_u8(dst_p, 0, raw_load_u8(src_p, 0))
    return 0
  cnts = stack_alloc(2048)
  memset(cnts, 0, 2048)
  flip = is_signed ? 128 : 0
  i = 0 ## i64
  while i < n
    b = ((raw_load_u8(src_p, i) ## i64) ^ flip) & 255
    ptr_store_u64(cnts, b << 3, ptr_load_u64(cnts, b << 3) + 1)
    i += 1
  pos = 0 ## i64
  b = 0 ## i64
  while b < 256
    c = ptr_load_u64(cnts, b << 3) ## i64
    if c > 0
      memset(dst_p + pos, b ^ flip, c)
      pos += c
    b += 1
  0

# FP8 sorts as its f64 values (decoding is exact, so every value keeps its code).
fn __sort_copy_f8(src_p, dst_p, n, e4m3) (i64, i64, i64, i64) i64
  if n <= 0
    return 0
  tmp = malloc(n << 3) ## i64
  i = 0 ## i64
  while i < n
    ptr_store_u64(tmp, i << 3, __f8_decode_bits(raw_load_u8(src_p, i) ## i64, e4m3) ## u64)
    i += 1
  __radix_sort_copy_64(tmp, tmp, n, 2)
  i = 0 ## i64
  while i < n
    raw_store_u8(dst_p, i, __f8_encode_bits(ptr_load_u64(tmp, i << 3) ## i64, e4m3) ## u8)
    i += 1
  free(tmp)
  0

fn __counting_sort_copy_16(src_p, dst_p, n, eb) (i64, i64, i64, i64) i64
  if n <= 1
    if n == 1
      raw_store_u16(dst_p, 0, raw_load_u16(src_p, 0))
    return 0
  if eb == -16 || eb == -116
    tmp = malloc(n << 3) ## i64
    i = 0 ## i64
    while i < n
      d = eb == -16 ? __ll_f16_to_f64(raw_load_u16(src_p, i << 1) ## i64) : __bf16_to_f64(raw_load_u16(src_p, i << 1) ## i64)
      raw_store_f64(tmp, i << 3, d)
      i += 1
    __radix_sort_copy_64(tmp, tmp, n, 2)
    i = 0 ## i64
    while i < n
      d = raw_load_f64(tmp, i << 3)
      u = eb == -16 ? __ll_f64_to_f16(d) : __f64_to_bf16(d)
      raw_store_u16(dst_p, i << 1, u ## u16)
      i += 1
    free(tmp)
    return 0
  flip = eb == 116 ? 0x8000 : 0
  hist = stack_alloc(2048)
  memset(hist, 0, 2048)
  h0 = hist
  h1 = hist + 1024
  i = 0 ## i64
  while i < n
    k = ((raw_load_u16(src_p, i << 1) ## i64) ^ flip) ## u64
    b0 = ((k & 255) << 2) ## i64
    b1 = (((k >> 8) & 255) << 2) ## i64
    ptr_store_u32(h0, b0, ptr_load_u32(h0, b0) + 1)
    ptr_store_u32(h1, b1, ptr_load_u32(h1, b1) + 1)
    i += 1
  s0 = 0 ## u32
  s1 = 0 ## u32
  bi = 0 ## i64
  while bi < 256
    c0 = ptr_load_u32(h0, bi << 2)
    c1 = ptr_load_u32(h1, bi << 2)
    ptr_store_u32(h0, bi << 2, s0)
    ptr_store_u32(h1, bi << 2, s1)
    s0 += c0
    s1 += c1
    bi += 1
  pooled_p = stack_alloc(8)
  scratch = __rdx_scratch_acquire((n << 1) ## u64, pooled_p)
  pooled = ptr_load_u32(pooled_p) ## u32
  i = 0 ## i64
  while i < n
    k = ((raw_load_u16(src_p, i << 1) ## i64) ^ flip) ## u64
    bo = ((k & 255) << 2) ## i64
    pos = ptr_load_u32(h0, bo) ## i64
    ptr_store_u32(h0, bo, (pos + 1) ## u32)
    raw_store_u16(scratch, pos << 1, k ## u16)
    i += 1
  i = 0 ## i64
  while i < n
    k = raw_load_u16(scratch, i << 1)
    bo = (((k >> 8) & 255) << 2) ## i64
    pos = ptr_load_u32(h1, bo) ## i64
    ptr_store_u32(h1, bo, (pos + 1) ## u32)
    raw_store_u16(dst_p, pos << 1, ((k ## i64) ^ flip) ## u16)
    i += 1
  __rdx_scratch_release(scratch, pooled)
  0

# ---- Polymorphic WValue Array Sort (Homogeneous Fast Path + Stable Mergesort) ----

fn __w_arr_qsort_value_cmp(ap, bp) (i64, i64) i64
  Tungsten.export!("__w_arr_qsort_value_cmp", "i32(ptr,ptr)")
  w_rt_value_compare(ptr_load_u64(ap) ## i64, ptr_load_u64(bp) ## i64)

fn __sort_poly_w64(src_p, dst_p, n) (i64, i64, i64) i64
  if n <= 1
    if n == 1
      ptr_store_u64(dst_p, 0, ptr_load_u64(src_p, 0))
    return 0
  # Fast path: check if all elements are immediate 48-bit Ints (0xFFFA tag)!
  all_int48 = true
  all_nonneg = true
  i = 0 ## i64
  while i < n
    w = ptr_load_u64(src_p, i << 3)
    if (w & 0xFFFF_0000_0000_0000) != 0xFFFA_0000_0000_0000
      all_int48 = false
      break
    if (w & 0x0000_8000_0000_0000) != 0
      all_nonneg = false
    i += 1
  if all_int48
    if all_nonneg
      # Non-negative 48-bit Fixnums have identical raw u64 and signed order: zero unbox/rebox passes!
      __radix_sort_copy_64(src_p, dst_p, n, 0)
      return 0
    # Mixed signed 48-bit Ints: sign-extend to i64 in dst_p, radix/pdq sort, re-box 0xFFFA in place!
    i = 0 ## i64
    while i < n
      w = ptr_load_u64(src_p, i << 3) ## i64
      ptr_store_u64(dst_p, i << 3, ((w << 16) >> 16) ## u64)
      i += 1
    __radix_sort_copy_64(dst_p, dst_p, n, 1)
    i = 0 ## i64
    while i < n
      iv = ptr_load_u64(dst_p, i << 3)
      ptr_store_u64(dst_p, i << 3, 0xFFFA_0000_0000_0000 | (iv & 0x0000_FFFF_FFFF_FFFF))
      i += 1
    return 0

  # General stable bottom-up mergesort using w_rt_value_compare
  memcpy(dst_p, src_p, n << 3)
  pooled_p = stack_alloc(8)
  scratch = __rdx_scratch_acquire((n << 3) ## u64, pooled_p)
  pooled = ptr_load_u32(pooled_p) ## u32
  cur_s = dst_p
  cur_d = scratch
  width = 1 ## i64
  while width < n
    left = 0 ## i64
    while left < n
      mid = left + width
      if mid > n
        mid = n
      right = left + (width << 1)
      if right > n
        right = n
      li = left
      ri = mid
      ki = left
      while li < mid && ri < right
        lv = ptr_load_u64(cur_s, li << 3) ## i64
        rv = ptr_load_u64(cur_s, ri << 3) ## i64
        if w_rt_value_compare(lv, rv) <= 0
          ptr_store_u64(cur_d, ki << 3, lv ## u64)
          li += 1
        else
          ptr_store_u64(cur_d, ki << 3, rv ## u64)
          ri += 1
        ki += 1
      while li < mid
        ptr_store_u64(cur_d, ki << 3, ptr_load_u64(cur_s, li << 3))
        li += 1
        ki += 1
      while ri < right
        ptr_store_u64(cur_d, ki << 3, ptr_load_u64(cur_s, ri << 3))
        ri += 1
        ki += 1
      left += width << 1
    tb = cur_s
    cur_s = cur_d
    cur_d = tb
    width <<= 1
  if cur_s != dst_p
    memcpy(dst_p, cur_s, n << 3)
  __rdx_scratch_release(scratch, pooled)
  0

fn __array_sort_impl(arr) (i64) i64
  sa = WArrayMetaView.at(__as_array_checked(arr))
  n = sa$size ## i64
  eb = sa$ebits ## i64
  res = w_array_new_uninit_sized(eb, n)
  if n == 0
    return res
  da = WArrayMetaView.at(__wv_arr_ptr(res))
  dsl = da$slots ## i64
  ssl = sa$slots ## i64
  st_i = sa$start ## i64
  if eb == 66
    __radix_sort_copy_64(ssl + (st_i << 3), dsl, n, 1)
    return res
  if eb == 64
    __radix_sort_copy_64(ssl + (st_i << 3), dsl, n, 0)
    return res
  if eb == -64
    __radix_sort_copy_64(ssl + (st_i << 3), dsl, n, 2)
    return res
  if eb == 65
    __sort_poly_w64(ssl + (st_i << 3), dsl, n)
    return res
  if eb == 33
    __radix_sort_copy_32(ssl + (st_i << 2), dsl, n, 1)
    return res
  if eb == 32
    __radix_sort_copy_32(ssl + (st_i << 2), dsl, n, 0)
    return res
  if eb == -32
    __radix_sort_copy_32(ssl + (st_i << 2), dsl, n, 2)
    return res
  if eb == 8 || eb == 108
    __counting_sort_copy_8(ssl + st_i, dsl, n, eb == 108)
    return res
  if eb == -108 || eb == -109
    __sort_copy_f8(ssl + st_i, dsl, n, eb == -108 ? 1 : 0)
    return res
  if eb == 16 || eb == 116 || eb == -16 || eb == -116
    __counting_sort_copy_16(ssl + (st_i << 1), dsl, n, eb)
    return res
  # Sub-byte (1-bit / 4-bit): unpack to bytes, counting sort, repack
  tmp = malloc(n) ## i64
  i = 0 ## i64
  while i < n
    raw_store_u8(tmp, i, (__slots_load_raw_i64(ssl, st_i + i, eb) + 16) ## u8)
    i += 1
  __counting_sort_copy_8(tmp, tmp, n, false)
  memset(dsl, 0, __array_byte_size(eb, n))
  i = 0 ## i64
  while i < n
    __slots_store_raw(dsl, i, eb, (raw_load_u8(tmp, i) ## i64) - 16)
    i += 1
  free(tmp)
  res

fn w_array_sort(arr) (i64) i64
  Tungsten.export!("w_array_sort")
  __array_sort_impl(arr)

fn w_array_stable_sort(arr) (i64) i64
  Tungsten.export!("w_array_stable_sort")
  __array_sort_impl(arr)

fn w_array_ipnsort(arr) (i64) i64
  Tungsten.export!("w_array_ipnsort")
  __array_sort_impl(arr)

fn w_array_tsort(arr) (i64) i64
  Tungsten.export!("w_array_tsort")
  __array_sort_impl(arr)

fn w_array_skasort(arr) (i64) i64
  Tungsten.export!("w_array_skasort")
  __array_sort_impl(arr)

fn w_array_wolfsort(arr) (i64) i64
  Tungsten.export!("w_array_wolfsort")
  __array_sort_impl(arr)

fn __csort_impl(arr, lo_in, hi_in, auto_range) (i64, i64, i64, bool) i64
  sa = WArrayMetaView.at(__as_array_checked(arr))
  eb = sa$ebits ## i64
  if __ebits_is_float?(eb)
    return __array_sort_impl(arr)
  n = sa$size ## i64
  if n <= 1
    return __array_sort_impl(arr)
  ssl = sa$slots ## i64
  st_i = sa$start ## i64
  lo = lo_in
  hi = hi_in
  if auto_range
    if eb == 65 && !__wv_is_int?(ptr_load_u64(ssl, st_i << 3) ## i64)
      return __array_sort_impl(arr)
    v0 = __slots_load_raw_i64(ssl, st_i, eb)
    lo = v0
    hi = v0
    i = 1 ## i64
    while i < n
      if eb == 65 && !__wv_is_int?(ptr_load_u64(ssl, (st_i + i) << 3) ## i64)
        return __array_sort_impl(arr)
      vi = __slots_load_raw_i64(ssl, st_i + i, eb)
      if vi < lo
        lo = vi
      if vi > hi
        hi = vi
      i += 1
  # Unsigned: the width of a range over most of i64 does not fit a signed word.
  if hi < lo || ((hi - lo) ## u64) > 16777216
    return __array_sort_impl(arr)
  span = hi - lo + 1
  counts = calloc(span, 4) ## i64
  i = 0 ## i64
  while i < n
    if eb == 65 && !__wv_is_int?(ptr_load_u64(ssl, (st_i + i) << 3) ## i64)
      free(counts)
      return __array_sort_impl(arr)
    vi = __slots_load_raw_i64(ssl, st_i + i, eb)
    if vi < lo || vi > hi
      free(counts)
      return __array_sort_impl(arr)
    off = (vi - lo) << 2
    ptr_store_u32(counts, off, ptr_load_u32(counts, off) + 1)
    i += 1
  res = w_array_new_uninit_sized(eb, n)
  dsl = WArrayMetaView.at(__wv_arr_ptr(res))$slots ## i64
  out_i = 0 ## i64
  k = 0 ## i64
  while k < span
    c = ptr_load_u32(counts, k << 2) ## i64
    val = lo + k
    while c > 0
      if eb == 65
        ptr_store_u64(dsl, out_i << 3, w_int(val) ## u64)
      else
        __slots_store_raw(dsl, out_i, eb, val)
      out_i += 1
      c -= 1
    k += 1
  free(counts)
  res

fn w_array_csort(arr) (i64) i64
  Tungsten.export!("w_array_csort")
  __csort_impl(arr, 0, 0, true)

fn w_array_csort_range(arr, lo_v, hi_v) (i64, i64, i64) i64
  Tungsten.export!("w_array_csort_range")
  __csort_impl(arr, w_to_i64(lo_v), w_to_i64(hi_v), false)

# ---- Comparator Block Sort, Fisher-Yates Shuffle, & Hash-Probed Uniq ----

fn __sort_block_sign(block, x, y) (i64, i64, i64) i64
  v = w_closure_call_2(block, x, y)
  if __wv_is_int?(v)
    s = __wv_as_int(v)
    return s > 0 ? 1 : (s < 0 ? -1 : 0)
  if __wv_is_double?(v)
    d = __wv_unbox_f64(v)
    return d > ~0.0 ? 1 : (d < ~0.0 ? -1 : 0)
  w_raise_cstr_msg("TypeError: sort: comparator block must return a negative/zero/positive number")

fn w_array_sort_block(arr, block) (i64, i64) i64
  Tungsten.export!("w_array_sort_block")
  sa = WArrayMetaView.at(__as_array_checked(arr))
  n = sa$size ## i64
  eb = sa$ebits ## i64
  res = w_array_new_uninit_sized(eb, n)
  if n == 0
    return res
  src = malloc(n << 3) ## i64
  dst = malloc(n << 3) ## i64
  ssl = sa$slots ## i64
  st_i = sa$start ## i64
  i = 0 ## i64
  while i < n
    ptr_store_u64(src, i << 3, __slots_load_decoded(ssl, st_i + i, eb) ## u64)
    i += 1
  cur_s = src
  cur_d = dst
  width = 1 ## i64
  while width < n
    left = 0 ## i64
    while left < n
      mid = left + width
      if mid > n
        mid = n
      right = left + (width << 1)
      if right > n
        right = n
      li = left
      ri = mid
      ki = left
      while li < mid && ri < right
        lv = ptr_load_u64(cur_s, li << 3) ## i64
        rv = ptr_load_u64(cur_s, ri << 3) ## i64
        if __sort_block_sign(block, lv, rv) <= 0
          ptr_store_u64(cur_d, ki << 3, lv ## u64)
          li += 1
        else
          ptr_store_u64(cur_d, ki << 3, rv ## u64)
          ri += 1
        ki += 1
      while li < mid
        ptr_store_u64(cur_d, ki << 3, ptr_load_u64(cur_s, li << 3))
        li += 1
        ki += 1
      while ri < right
        ptr_store_u64(cur_d, ki << 3, ptr_load_u64(cur_s, ri << 3))
        ri += 1
        ki += 1
      left += width << 1
    tb = cur_s
    cur_s = cur_d
    cur_d = tb
    width <<= 1
  dsl = WArrayMetaView.at(__wv_arr_ptr(res))$slots ## i64
  i = 0 ## i64
  while i < n
    __slots_store_wv(dsl, i, eb, ptr_load_u64(cur_s, i << 3) ## i64)
    i += 1
  free(src)
  free(dst)
  res

fn __rand_u64(buf8) (i64) u64
  Tungsten.inline!
  on macos
    arc4random_buf(buf8, 8)
    return ptr_load_u64(buf8)
  on linux
    getentropy(buf8, 8)
    return ptr_load_u64(buf8)
  0

fn __rand_uniform(limit, buf8) (u64, i64) i64
  if limit <= 1
    return 0
  min_v = ((0 ## u64) - limit) % limit
  while true
    r = __rand_u64(buf8)
    if r >= min_v
      return (r % limit) ## i64
  0

fn w_array_shuffle(arr) (i64) i64
  Tungsten.export!("w_array_shuffle")
  sa = WArrayMetaView.at(__as_array_checked(arr))
  n = sa$size ## i64
  eb = sa$ebits ## i64
  res = w_array_new_uninit_sized(eb, n)
  if n == 0
    return res
  buf = malloc(n << 3) ## i64
  ssl = sa$slots ## i64
  st_i = sa$start ## i64
  i = 0 ## i64
  while i < n
    ptr_store_u64(buf, i << 3, __slots_load_decoded(ssl, st_i + i, eb) ## u64)
    i += 1
  rbuf = stack_alloc(8)
  i = n - 1
  while i > 0
    j = __rand_uniform((i + 1) ## u64, rbuf)
    ti = ptr_load_u64(buf, i << 3)
    ptr_store_u64(buf, i << 3, ptr_load_u64(buf, j << 3))
    ptr_store_u64(buf, j << 3, ti)
    i -= 1
  dsl = WArrayMetaView.at(__wv_arr_ptr(res))$slots ## i64
  i = 0 ## i64
  while i < n
    __slots_store_wv(dsl, i, eb, ptr_load_u64(buf, i << 3) ## i64)
    i += 1
  free(buf)
  res

fn w_array_uniq(arr) (i64) i64
  Tungsten.export!("w_array_uniq")
  sa = WArrayMetaView.at(__as_array_checked(arr))
  n = sa$size ## i64
  eb = sa$ebits ## i64
  if n <= 0
    return w_array_new(eb, 0)
  out = w_array_new(eb, n)
  seen = w_rt_hash_new_with_cap(n)
  ssl = sa$slots ## i64
  st_i = sa$start ## i64
  i = 0 ## i64
  while i < n
    v = __slots_load_decoded(ssl, st_i + i, eb)
    if w_hash_has_key(seen, v) == 1
      w_hash_set(seen, v, 2)
      w_array_push(out, v)
    i += 1
  out
