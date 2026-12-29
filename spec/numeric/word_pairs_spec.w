# Check both words independently, including values with bit 63 set.
-> check_pair(pair, low, high)
  if pair[0] != low || pair[1] != high
    raise "expected [low], [high], got [pair]"

mask = 18446744073709551615
half = 9223372036854775808
check_pair(BitOps.mul_wide_u64(0, mask), 0, 0)
check_pair(BitOps.mul_wide_u64(mask, mask), 1, mask - 1)
check_pair(BitOps.mul_wide_u64(half, 3), half, 1)
check_pair(BitOps.add_carry_u64(mask, 0, 0), mask, 0)
check_pair(BitOps.add_carry_u64(mask, 0, 1), 0, 1)
check_pair(BitOps.add_carry_u64(mask, mask, 9), mask, 1)
check_pair(BitOps.sub_borrow_u64(0, 0, 1), mask, 1)
check_pair(BitOps.sub_borrow_u64(mask, mask, 0), 0, 0)
check_pair(BitOps.sub_borrow_u64(0, mask, 2), 0, 1)
check_pair(BitOps.sub_borrow_u64(half, 1, 1), half - 2, 0)
<< "word pairs OK"
