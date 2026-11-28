# Native Tungsten Array Sorting, Zero-Copy Fused Sign-Flipping LSD Radix Sort,
# Width-Specialized Aligned PDQ/IPNSort, Counting Sort, Block Mergesort, Shuffle, & Uniq.
# Companion to core/runtime/arrays.w — retires pdqsort.inc, ipnsort.inc,
# radixsort.inc, timsort.inc, skasort.inc, and wolfsort.inc.

# ---- Pooled Scratch Buffer for LSD Radix & Polymorphic Mergesort ----

fn __rdx_scratch_acquire(bytes, pooled_out) (u64, i64) i64
  st = WArraysStateView.at(__arr_state())
  st_addr = __arr_state()
  if bytes <= 33554432 && raw_atomic_cas_u64(st_addr + 680, 0 ## u64, 1 ## u64) == 1
    cap = st$rdx_scratch_cap
    ptr = st$rdx_scratch_ptr ## i64
    if cap < bytes
      np = realloc(ptr, (bytes > 0 ? bytes : 8) ## i64) ## i64
      if np == 0
        raw_atomic_store_u64(st_addr + 680, 0 ## u64)
        ptr_store_u32(pooled_out, 0)
        return malloc(bytes ## i64) ## i64
      st$rdx_scratch_ptr = np ## u64
      st$rdx_scratch_cap = bytes
      ptr = np
    ptr_store_u32(pooled_out, 1)
    return ptr
  ptr_store_u32(pooled_out, 0)
  malloc((bytes > 0 ? bytes : 8) ## i64) ## i64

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

# ---- Zero-Copy Fused Sign-Flipping 4-Way Unrolled LSD Radix Sort (64-bit) ----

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

  # 8 x 256 u32 histograms (8192B) + active[8] (32B) + pooled_flag (8B) on stack
  hist = stack_alloc(8256)
  memset(hist, 0, 8192)
  active = hist + 8192
  pooled_p = hist + 8224
  h0 = hist
  h1 = hist + 1024
  h2 = hist + 2048
  h3 = hist + 3072
  h4 = hist + 4096
  h5 = hist + 5120
  h6 = hist + 6144
  h7 = hist + 7168

  i = 0 ## i64
  if mode == 1
    sbit = 0x8000_0000_0000_0000
    while i < n
      k = __u64_at(src_p, i << 3) ^ sbit
      b0 = ((k & 255) << 2) ## i64
      ptr_store_u32(h0, b0, __u32_at(h0, b0) + 1)
      b1 = (((k >> 8) & 255) << 2) ## i64
      ptr_store_u32(h1, b1, __u32_at(h1, b1) + 1)
      b2 = (((k >> 16) & 255) << 2) ## i64
      ptr_store_u32(h2, b2, __u32_at(h2, b2) + 1)
      b3 = (((k >> 24) & 255) << 2) ## i64
      ptr_store_u32(h3, b3, __u32_at(h3, b3) + 1)
      b4 = (((k >> 32) & 255) << 2) ## i64
      ptr_store_u32(h4, b4, __u32_at(h4, b4) + 1)
      b5 = (((k >> 40) & 255) << 2) ## i64
      ptr_store_u32(h5, b5, __u32_at(h5, b5) + 1)
      b6 = (((k >> 48) & 255) << 2) ## i64
      ptr_store_u32(h6, b6, __u32_at(h6, b6) + 1)
      b7 = (((k >> 56) & 255) << 2) ## i64
      ptr_store_u32(h7, b7, __u32_at(h7, b7) + 1)
      i += 1
  else
    while i < n
      k = __key_encode_64(__u64_at(src_p, i << 3), mode)
      b0 = ((k & 255) << 2) ## i64
      ptr_store_u32(h0, b0, __u32_at(h0, b0) + 1)
      b1 = (((k >> 8) & 255) << 2) ## i64
      ptr_store_u32(h1, b1, __u32_at(h1, b1) + 1)
      b2 = (((k >> 16) & 255) << 2) ## i64
      ptr_store_u32(h2, b2, __u32_at(h2, b2) + 1)
      b3 = (((k >> 24) & 255) << 2) ## i64
      ptr_store_u32(h3, b3, __u32_at(h3, b3) + 1)
      b4 = (((k >> 32) & 255) << 2) ## i64
      ptr_store_u32(h4, b4, __u32_at(h4, b4) + 1)
      b5 = (((k >> 40) & 255) << 2) ## i64
      ptr_store_u32(h5, b5, __u32_at(h5, b5) + 1)
      b6 = (((k >> 48) & 255) << 2) ## i64
      ptr_store_u32(h6, b6, __u32_at(h6, b6) + 1)
      b7 = (((k >> 56) & 255) << 2) ## i64
      ptr_store_u32(h7, b7, __u32_at(h7, b7) + 1)
      i += 1

  fk = __key_encode_64(__u64_at(src_p, 0), mode)
  ap_cnt = 0 ## i64
  nu = n ## u32
  p = 0 ## i64
  while p < 8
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
      memcpy(dst_p, src_p, n << 3)
    return 0

  if ap_cnt == 1
    p0 = __u32_at(active, 0) ## i64
    sh0 = (p0 << 3) ## u64
    hp0 = hist + (p0 << 10)
    out1 = dst_p == src_p ? __rdx_scratch_acquire((n << 3) ## u64, pooled_p) : dst_p
    i = 0 ## i64
    while i < n
      k = __key_encode_64(__u64_at(src_p, i << 3), mode)
      bo = (((k >> sh0) & 255) << 2) ## i64
      pos = __u32_at(hp0, bo) ## i64
      ptr_store_u32(hp0, bo, (pos + 1) ## u32)
      ptr_store_u64(out1, pos << 3, __key_decode_64(k, mode))
      i += 1
    if dst_p == src_p
      memcpy(dst_p, out1, n << 3)
      __rdx_scratch_release(out1, __u32_at(pooled_p, 0))
    return 0

  scratch = __rdx_scratch_acquire((n << 3) ## u64, pooled_p)
  pooled = __u32_at(pooled_p, 0)
  # When dst_p == src_p, pass 0 cannot overwrite dst_p while reading src_p!
  inplace_odd = dst_p == src_p && (ap_cnt & 1) != 0
  cur_dst = (!inplace_odd && (ap_cnt & 1) != 0) ? dst_p : scratch
  nxt_dst = (!inplace_odd && (ap_cnt & 1) != 0) ? scratch : dst_p
  final_dst = inplace_odd ? scratch : dst_p

  # Pass 0: read src_p, encode key in registers, 4-way unrolled scatter to cur_dst
  p0 = __u32_at(active, 0) ## i64
  sh0 = (p0 << 3) ## u64
  hp0 = hist + (p0 << 10)
  i = 0 ## i64
  if mode == 1
    sbit = 0x8000_0000_0000_0000
    while i + 4 <= n
      v0 = __u64_at(src_p, i << 3) ^ sbit
      v1 = __u64_at(src_p, (i + 1) << 3) ^ sbit
      v2 = __u64_at(src_p, (i + 2) << 3) ^ sbit
      v3 = __u64_at(src_p, (i + 3) << 3) ^ sbit
      bo0 = (((v0 >> sh0) & 255) << 2) ## i64
      pos0 = __u32_at(hp0, bo0) ## i64
      ptr_store_u32(hp0, bo0, (pos0 + 1) ## u32)
      ptr_store_u64(cur_dst, pos0 << 3, v0)
      bo1 = (((v1 >> sh0) & 255) << 2) ## i64
      pos1 = __u32_at(hp0, bo1) ## i64
      ptr_store_u32(hp0, bo1, (pos1 + 1) ## u32)
      ptr_store_u64(cur_dst, pos1 << 3, v1)
      bo2 = (((v2 >> sh0) & 255) << 2) ## i64
      pos2 = __u32_at(hp0, bo2) ## i64
      ptr_store_u32(hp0, bo2, (pos2 + 1) ## u32)
      ptr_store_u64(cur_dst, pos2 << 3, v2)
      bo3 = (((v3 >> sh0) & 255) << 2) ## i64
      pos3 = __u32_at(hp0, bo3) ## i64
      ptr_store_u32(hp0, bo3, (pos3 + 1) ## u32)
      ptr_store_u64(cur_dst, pos3 << 3, v3)
      i += 4
    while i < n
      k = __u64_at(src_p, i << 3) ^ sbit
      bo = (((k >> sh0) & 255) << 2) ## i64
      pos = __u32_at(hp0, bo) ## i64
      ptr_store_u32(hp0, bo, (pos + 1) ## u32)
      ptr_store_u64(cur_dst, pos << 3, k)
      i += 1
  else
    while i < n
      k = __key_encode_64(__u64_at(src_p, i << 3), mode)
      bo = (((k >> sh0) & 255) << 2) ## i64
      pos = __u32_at(hp0, bo) ## i64
      ptr_store_u32(hp0, bo, (pos + 1) ## u32)
      ptr_store_u64(cur_dst, pos << 3, k)
      i += 1

  # Middle passes 1 .. ap_cnt - 2: 4-way unrolled pure unsigned scatter
  pi = 1 ## i64
  last_pi = ap_cnt - 1
  while pi < last_pi
    pp = __u32_at(active, pi << 2) ## i64
    sh = (pp << 3) ## u64
    hp = hist + (pp << 10)
    i = 0 ## i64
    while i + 4 <= n
      v0 = __u64_at(cur_dst, i << 3)
      v1 = __u64_at(cur_dst, (i + 1) << 3)
      v2 = __u64_at(cur_dst, (i + 2) << 3)
      v3 = __u64_at(cur_dst, (i + 3) << 3)
      bo0 = (((v0 >> sh) & 255) << 2) ## i64
      pos0 = __u32_at(hp, bo0) ## i64
      ptr_store_u32(hp, bo0, (pos0 + 1) ## u32)
      ptr_store_u64(nxt_dst, pos0 << 3, v0)
      bo1 = (((v1 >> sh) & 255) << 2) ## i64
      pos1 = __u32_at(hp, bo1) ## i64
      ptr_store_u32(hp, bo1, (pos1 + 1) ## u32)
      ptr_store_u64(nxt_dst, pos1 << 3, v1)
      bo2 = (((v2 >> sh) & 255) << 2) ## i64
      pos2 = __u32_at(hp, bo2) ## i64
      ptr_store_u32(hp, bo2, (pos2 + 1) ## u32)
      ptr_store_u64(nxt_dst, pos2 << 3, v2)
      bo3 = (((v3 >> sh) & 255) << 2) ## i64
      pos3 = __u32_at(hp, bo3) ## i64
      ptr_store_u32(hp, bo3, (pos3 + 1) ## u32)
      ptr_store_u64(nxt_dst, pos3 << 3, v3)
      i += 4
    while i < n
      k = __u64_at(cur_dst, i << 3)
      bo = (((k >> sh) & 255) << 2) ## i64
      pos = __u32_at(hp, bo) ## i64
      ptr_store_u32(hp, bo, (pos + 1) ## u32)
      ptr_store_u64(nxt_dst, pos << 3, k)
      i += 1
    tmp_b = cur_dst
    cur_dst = nxt_dst
    nxt_dst = tmp_b
    pi += 1

  # Final pass ap_cnt - 1: 4-way unrolled scatter cur_dst -> dst_p while decoding key in registers!
  pf = __u32_at(active, last_pi << 2) ## i64
  shf = (pf << 3) ## u64
  hpf = hist + (pf << 10)
  i = 0 ## i64
  if mode == 1
    sbit = 0x8000_0000_0000_0000
    while i + 4 <= n
      v0 = __u64_at(cur_dst, i << 3)
      v1 = __u64_at(cur_dst, (i + 1) << 3)
      v2 = __u64_at(cur_dst, (i + 2) << 3)
      v3 = __u64_at(cur_dst, (i + 3) << 3)
      bo0 = (((v0 >> shf) & 255) << 2) ## i64
      pos0 = __u32_at(hpf, bo0) ## i64
      ptr_store_u32(hpf, bo0, (pos0 + 1) ## u32)
      ptr_store_u64(final_dst, pos0 << 3, v0 ^ sbit)
      bo1 = (((v1 >> shf) & 255) << 2) ## i64
      pos1 = __u32_at(hpf, bo1) ## i64
      ptr_store_u32(hpf, bo1, (pos1 + 1) ## u32)
      ptr_store_u64(final_dst, pos1 << 3, v1 ^ sbit)
      bo2 = (((v2 >> shf) & 255) << 2) ## i64
      pos2 = __u32_at(hpf, bo2) ## i64
      ptr_store_u32(hpf, bo2, (pos2 + 1) ## u32)
      ptr_store_u64(final_dst, pos2 << 3, v2 ^ sbit)
      bo3 = (((v3 >> shf) & 255) << 2) ## i64
      pos3 = __u32_at(hpf, bo3) ## i64
      ptr_store_u32(hpf, bo3, (pos3 + 1) ## u32)
      ptr_store_u64(final_dst, pos3 << 3, v3 ^ sbit)
      i += 4
    while i < n
      k = __u64_at(cur_dst, i << 3)
      bo = (((k >> shf) & 255) << 2) ## i64
      pos = __u32_at(hpf, bo) ## i64
      ptr_store_u32(hpf, bo, (pos + 1) ## u32)
      ptr_store_u64(final_dst, pos << 3, k ^ sbit)
      i += 1
  else
    while i < n
      k = __u64_at(cur_dst, i << 3)
      bo = (((k >> shf) & 255) << 2) ## i64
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
  i = 0 ## i64
  while i < n
    if (ptr_load_u64(src_p, i << 3) & 0xFFFF_0000_0000_0000) != 0xFFFA_0000_0000_0000
      all_int48 = false
      break
    i += 1
  if all_int48
    # Sign-extend 48-bit Ints to i64 in dst_p, radix/pdq sort, re-box 0xFFFA in place!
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
  if hi < lo || (hi - lo) > 16777216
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
