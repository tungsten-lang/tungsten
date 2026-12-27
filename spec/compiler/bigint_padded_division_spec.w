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
