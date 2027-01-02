# spec: compiled -- check the price against the actual instruction count
use ../lib/cinder

-> check_constant(v, want)
  a = CinderA64.new()
  a.mov_imm64(R_X0, v)
  cost = a64_materialization_cost(v ## i64)
  raise "cost mismatch [v]" if cost * 4 != a.buf.len || (want != 0 && want != cost)

check_constant(0x3030303030303030, 1)
check_constant(0x4646464646464646, 2)
check_constant(0x1234000000010002, 3)
check_constant(0x1234567812345678, 4)
check_constant(-1, 1)
i = 0
while i < 256
  check_constant((i ## i64) * 0x0101010101010101, 0)
  i += 1
<< "PASS ARM64 immediate costs"
