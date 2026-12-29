# spec: compiled -- direct native magnitude division with a padded dividend
# The boxed 8-by-4 shortcut can assume at least four quotient words.
# The raw interface also takes an eight-word buffer holding a smaller value.
fn check_padded_division(factor) (i64) i64
  u = raw_calloc(8, 8)
  v = raw_calloc(4, 8)
  slot = raw_calloc(1, 8)
  # D = 2^192 + 1, U = factor * D + 1.
  raw_store_u64(v, 0, 1)
  raw_store_u64(v, 24, 1)
  raw_store_u64(u, 0, factor + 1)
  raw_store_u64(u, 24, factor)
  ccall_nobox("w_rt_mag_divmod", u, 8, v, 4, slot, 0)
  q = raw_load_u64(slot, 0)
  n = raw_load_i32(q, 4)
  ok = factor == 0 ? n == 0 : (n == 1 && raw_load_u64(q, 16) == factor)
  ccall_nobox("w_rt_bigint_release", q)
  raw_free(slot)
  raw_free(v)
  raw_free(u)
  ok ? 1 : 0

if check_padded_division(0) != 1 || check_padded_division(7) != 1
  raise "wrong length for padded 8-by-4 quotient"
<< "PASS padded 8-by-4 division"

# More than eight distinct normalized prefixes promote the reciprocal
# table. Releasing it must work even without a general division workspace.
# U = D * 2^256 - 1 forces the quotient to end in four saturated words.
fn check_division_cache() i64
  ccall_nobox("w_rt_bigint_release_thread_tls")
  u = raw_calloc(8, 8)
  v = raw_calloc(4, 8)
  slot = raw_calloc(1, 8)
  raw_store_u64(v, 0, 19)
  raw_store_u64(u, 32, 18)
  i = 0
  while i < 4
    raw_store_u64(u, 8 * i, -1)
    i += 1
  cycle = 0
  while cycle < 2
    # Repeat a prefix with a nonzero reciprocal correction, then
    # vary both prefix words to exercise promotion and cleanup.
    i = 0
    while i < 48
      high = (1 << 62) + (i < 16 ? 0 : (i & 15))
      middle = i < 16 ? (1 << 62) : (1 << 62) + i
      raw_store_u64(v, 16, middle)
      raw_store_u64(u, 48, middle)
      raw_store_u64(v, 24, high)
      raw_store_u64(u, 56, high)
      ccall_nobox("w_rt_mag_divmod", u, 8, v, 4, slot, 0)
      q = raw_load_u64(slot, 0)
      if raw_load_i32(q, 4) != 4
        return 0
      j = 0
      while j < 4
        if raw_load_u64(q, 16 + j * 8) != (-1 ## u64)
          return 0
        j += 1
      ccall_nobox("w_rt_bigint_release", q)
      i += 1
    ccall_nobox("w_rt_bigint_div_release_recip_thread", 0)
    ccall_nobox("w_rt_bigint_div_release_recip_thread", 0)
    cycle += 1
  raw_free(slot)
  raw_free(v)
  raw_free(u)
  ccall_nobox("w_rt_bigint_release_thread_tls")
  1

if check_division_cache() != 1
  raise "wrong quotient after four-limb table promotion or release"
<< "PASS four-limb division cache release"
