# spec: compiled -- exercise the native, nonescaping magnitude ABI
fn check_storage(n) (i64) i64
  # 2n words divided by a single high bit, with a canary after the result.
  u = stack_alloc(64)
  v = stack_alloc(32)
  q = stack_alloc(48)
  i = 0 ## i64
  while i < n
    raw_store_u64(v, i * 8, 0)
    raw_store_u64(u, i * 8, 0)
    raw_store_u64(u, (n + i) * 8, 0)
    i += 1
  raw_store_u64(q, 0, 17)
  raw_store_u64(q, (n + 1) * 8, 37)
  if ccall_nobox("w_rt_bigint_quotient_into", q, n + 1, u, v, n) != -1
    return 0
  raw_store_u64(v, (n - 1) * 8, 1)
  raw_store_u64(u, (n * 2 - 1) * 8, 3)
  if ccall_nobox("w_rt_bigint_quotient_into", q, n, u, v, n) != -1 || raw_load_u64(q, 0) != 17
    return 0
  if ccall_nobox("w_rt_bigint_quotient_into", q, n + 1, u, v, n) != n + 1
    return 0
  if raw_load_u64(q, n * 8) != 3 || raw_load_u64(q, 0) != 0
    return 0
  raw_store_u64(u, (n * 2 - 1) * 8, 0)
  if ccall_nobox("w_rt_bigint_quotient_into", q, n + 1, u, v, n) != 0
    return 0
  raw_load_u64(q, (n + 1) * 8) == 37 ? 1 : 0

raise "caller storage" if check_storage(1) != 1 || check_storage(4) != 1
<< "PASS caller-owned quotient storage"
