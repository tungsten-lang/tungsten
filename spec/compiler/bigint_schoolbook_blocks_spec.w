# spec: compiled -- calls the native limb kernels directly
# Check overlapping carry propagation against a row-at-a-time product.
# A zero or one anywhere in a block must leave the whole suffix to the
# sparse row path. Poison the destination so missing stores are visible.
fn check_schoolbook(na, nb, sparse, word) (i64 i64 i64 i64) i64
  a = raw_malloc(na * 8)
  b = raw_malloc(nb * 8)
  size = (na + nb) * 8
  ref = raw_malloc(size)
  buf = raw_malloc(size + 16)
  out = buf + 8
  raw_memset(buf, 0x5a, size + 16)
  i = 0 ## i64
  while i < na
    raw_store_u64(a, i * 8, -1 - i * word)
    i += 1
  j = 0 ## i64
  while j < nb
    v = j == sparse ? word : -1 - 13 * j
    raw_store_u64(b, j * 8, v)
    carry = 0 ## i64
    if j == 0
      carry = ccall_nobox("w_rt_bn_mul_1", ref, a, na, v)
    else
      carry = ccall_nobox("w_rt_bn_addmul_1", ref + j * 8, a, na, v)
    raw_store_u64(ref, (na + j) * 8, carry)
    j += 1
  ccall_nobox("w_rt_bigint_mul_schoolbook_into", out, a, na, b, nb)
  guard = 0x5a5a5a5a5a5a5a5a ## i64
  bad = 0 ## i64
  if raw_load_u64(buf, 0) != guard || raw_load_u64(out, size) != guard
    bad = 1
  i = 0
  while i < size
    if raw_load_u64(out, i) != raw_load_u64(ref, i)
      bad = 1
    i += 8
  raw_free(buf)
  raw_free(ref)
  raw_free(b)
  raw_free(a)
  bad

n = 7 ## i64
while n <= 33
  if check_schoolbook(n, n + 1, -1, 1) != 0
    raise "swapped schoolbook product or buffer boundary mismatch"
  j = -1 ## i64
  while j < n
    if check_schoolbook(n, n, j, 0) != 0 || check_schoolbook(n + 3, n, j, 1) != 0
      raise "schoolbook product or buffer boundary mismatch"
    j += 1
  n += 1
<< "bigint_schoolbook_blocks_spec: all checks passed"
