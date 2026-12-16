# spec: compiled -- the raw release hook is a native recycler operation
# Each mark adds an alias. Dropping the last alias leaves the original
# owner live. A saturated count can never establish unique ownership.
-> check_shared(x, expected)
  if ccall("w_bigint_shared_value", x) != expected
    raise "unexpected BigInt alias count"

x = (1 << 191) + 37
check_shared(x, false)
ccall("w_bigint_mark_shared_value", x)
ccall("w_bigint_mark_shared_value", x)
ccall_nobox("w_bigint_release_dead_raw", x)
check_shared(x, true)
ccall_nobox("w_bigint_release_dead_raw", x)
check_shared(x, false)

i = 0 ## i64
while i < 255
  ccall("w_bigint_mark_shared_value", x)
  i += 1
while i > 0
  ccall_nobox("w_bigint_release_dead_raw", x)
  i -= 1
check_shared(x, true)
if x != (1 << 191) + 37
  raise "release changed the surviving BigInt"
<< "bigint_alias_release_spec: all checks passed"
