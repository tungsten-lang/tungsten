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

# Make the upper half of a smaller and the upper half of b larger
# on an even split. This exercises the additive middle product, while
# squaring subtracts its middle product. Odd splits have a longer top.
fn check_split(n, square) (i64 i64) i64
  a = raw_malloc(n * 8)
  b = raw_malloc(n * 8)
  out = raw_malloc(n * 16)
  ref = raw_malloc(n * 16)
  i = 0 ## i64
  while i < n
    raw_store_u64(a, i * 8, -1 - i)
    raw_store_u64(b, i * 8, 7 + i)
    i += 1
  if square != 0
    ccall_nobox("w_rt_bigint_sqr_dispatch", out, a, n)
    ccall_nobox("w_rt_bigint_mul_schoolbook_into", ref, a, n, a, n)
  else
    ccall_nobox("w_rt_bigint_mul_dispatch", out, a, n, b, n)
    ccall_nobox("w_rt_bigint_mul_schoolbook_into", ref, a, n, b, n)
  bad = 0 ## i64
  i = 0
  while i < 2 * n
    if raw_load_u64(out, i * 8) != raw_load_u64(ref, i * 8)
      bad = 1
    i += 1
  raw_free(ref)
  raw_free(out)
  raw_free(b)
  raw_free(a)
  bad

# (B^n - 1) * b has low half -b and high half b - 1. Set b[0] to
# two so the low borrow and high decrement are known at every word.
# Exercise two dense eight-word blocks, then a sparse block and tail.
fn check_mixed_rows(n) (i64) i64
  a = raw_malloc(n * 8)
  b = raw_malloc(n * 8)
  buf = raw_malloc(n * 16 + 16)
  raw_memset(a, 255, n * 8)
  raw_memset(buf, 90, n * 16 + 16)
  out = buf + 8
  i = 0 ## i64
  while i < n
    word = i < 16 ? i + 2 : ((i + 1) & 1)
    if i == 3 || i == 12 || i == 25
      word = -1
    raw_store_u64(b, i * 8, word)
    i += 1
  ccall_nobox("w_rt_bigint_mul_schoolbook_into", out, a, n, b, n)
  guard = 0x5a5a5a5a5a5a5a5a ## i64
  bad = 0 ## i64
  if raw_load_u64(buf, 0) != guard || raw_load_u64(out, n * 16) != guard
    bad = 1
  i = 0
  while i < n
    word = raw_load_u64(b, i * 8)
    lo = i == 0 ? -2 : (-1 - word)
    hi = i == 0 ? 1 : word
    if raw_load_u64(out, i * 8) != lo || raw_load_u64(out, (i + n) * 8) != hi
      bad = 1
    i += 1
  raw_free(buf)
  raw_free(b)
  raw_free(a)
  bad

# A multiplier with one nonzero word moves the product by its
# offset. Multiplication by three forces a carry into the next word.
# Also pass an entirely zero multiplier, as a recursive leaf can do.
fn check_shifted_rows(n, offset, scale, reverse) (i64 i64 i64 i64) i64
  a = raw_malloc(n * 8)
  b = raw_malloc(n * 8)
  buf = raw_malloc(n * 16 + 16)
  raw_memset(a, 255, n * 8)
  raw_memset(b, 0, n * 8)
  raw_store_u64(b, offset * 8, scale)
  raw_memset(buf, 90, n * 16 + 16)
  out = buf + 8
  if reverse == 0
    ccall_nobox("w_rt_bigint_mul_dispatch", out, a, n, b, n)
  else
    ccall_nobox("w_rt_bigint_mul_dispatch", out, b, n, a, n)
  guard = 0x5a5a5a5a5a5a5a5a ## i64
  bad = 0 ## i64
  if raw_load_u64(buf, 0) != guard || raw_load_u64(out, n * 16) != guard
    bad = 1
  i = 0 ## i64
  while i < 2 * n
    expected = 0 ## i64
    if scale != 0 && i >= offset && i < offset + n
      expected = i == offset ? (0 - scale) : -1
    elsif scale != 0 && i == offset + n
      expected = scale - 1
    if raw_load_u64(out, i * 8) != expected
      bad = 1
    i += 1
  raw_free(buf)
  raw_free(b)
  raw_free(a)
  bad

[7, 8, 17, 24, 25, 48, 128, 512].each ->(width)
  n = width ## i64
  if check_shifted_rows(n, 0, 0, 0) != 0 || check_shifted_rows(n, n - 1, 1, 0) != 0
    raise "zero or high unit multiplier mismatch"
  if check_shifted_rows(n, n - 2, 3, 0) != 0 || check_shifted_rows(n, n - 2, 3, 1) != 0
    raise "shifted row or carry mismatch"

if check_mixed_rows(16) != 0 || check_mixed_rows(19) != 0 || check_mixed_rows(27) != 0
  raise "mixed schoolbook block or tail mismatch"

# Cover both sides of the 24-word base case, including odd splits
# where only one child fits. All-ones operands force the middle carry.
[24, 25, 31, 32, 33, 47, 48, 49, 96, 192, 384].each ->(width)
  n = width ## i64
  if check_split(n, 0) != 0 || check_transform(n, n, 0) != 0
    raise "Karatsuba base case or middle carry mismatch"

[511, 512, 513, 639, 640, 641, 1024].each ->(width)
  n = width ## i64
  if check_split(n, 0) != 0 || check_split(n, 1) != 0
    raise "Karatsuba product differs from schoolbook"
  if check_transform(n, n - 1, 0) != 0
    raise "padded Karatsuba product or buffer mismatch"

[2047, 2048, 2049, 4095, 4096, 4097, 7167, 7168, 7169, 7679, 7680, 7681, 8192, 8193, 16383, 16384, 16385].each ->(width)
  n = width ## i64
  if check_transform(n, n, 1) != 0 || check_transform(n, n, 0) != 0
    raise "transform square or equal-size product mismatch"
  if check_transform(n, n - 1, 0) != 0
    raise "unequal transform product mismatch"
<< "bigint_transform_spec: all checks passed"
