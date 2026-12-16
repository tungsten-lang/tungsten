# spec: compiled -- direct native BigInt allocator and recycler boundaries
# A larger parked buffer must remain available for its own width.
# An exact allocation miss must not turn it into the next hot miss.
fn check_reuse(large, small) (i64 i64) i64
  wide = ccall_nobox("w_rt_bigint_alloc_raw", large) ## i64
  ccall_nobox("w_rt_bigint_release_if_live", wide)
  narrow = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", small) ## i64
  cap = raw_load_u32(narrow, 8)
  again = ccall_nobox("w_rt_bigint_alloc_raw", large) ## i64
  reused = again == wide && again != narrow
  ccall_nobox("w_rt_bigint_release", narrow)
  ccall_nobox("w_rt_bigint_release", again)
  if cap != small || !reused
    return 0
  1

# Cross buckets, share a bucket, then return to a previously used size.
if check_reuse(4096, 128) != 1 || check_reuse(96, 64) != 1 || check_reuse(128, 2) != 1
  << "FAIL BigInt allocation class reuse"
  exit 1
<< "PASS BigInt allocation class reuse"
