# spec: compiled -- calls the native multiplication and squaring dispatchers
# (B^n - 1)(B^m - 1) has a borrow at m and a second one at n.
# Check every limb and both guards across the transform thresholds.
fn check_transform(n, m, square) (i64 i64 i64) i64
  a = raw_malloc(n * 8)
  b = raw_malloc(m * 8)
  raw_memset(a, 255, n * 8)
  raw_memset(b, 255, m * 8)
  size = (n + m) * 8
  buf = raw_malloc(size + 16)
  raw_memset(buf, 0x5a, size + 16)
  out = buf + 8
  if square != 0
    ccall_nobox("w_rt_bigint_sqr_dispatch", out, a, n)
  else
    ccall_nobox("w_rt_bigint_mul_dispatch", out, a, n, b, m)
  guard = 0x5a5a5a5a5a5a5a5a ## i64
  bad = 0 ## i64
  if raw_load_u64(buf, 0) != guard || raw_load_u64(out, size) != guard
    bad = 1
  i = 0 ## i64
  while i < n + m
    word = i == 0 ? 1 : (i < m ? 0 : (i == n ? -2 : -1))
    if raw_load_u64(out, i * 8) != word
      bad = 1
    i += 1
  raw_free(buf)
  raw_free(b)
  raw_free(a)
  bad

[2047, 2048, 2049, 4095, 4096, 4097, 8192, 8193, 16383, 16384, 16385].each ->(width)
  n = width ## i64
  if check_transform(n, n, 1) != 0 || check_transform(n, n, 0) != 0
    raise "transform square or equal-size product mismatch"
  if check_transform(n, n - 1, 0) != 0
    raise "unequal transform product mismatch"
<< "bigint_transform_spec: all checks passed"
