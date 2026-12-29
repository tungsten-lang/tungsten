# Alternate carried and carry-free results in the shared 32-limb pool.
# Check every output bit, including the high word after buffer reuse.
-> check_wide_add(a, b, expected)
  left = a ## big
  right = b ## big
  actual = left + right
  raise "incorrect sum" if actual != expected
  raise "mutated input or bad length" if actual - a != b || actual - b != a

[16, 24, 24, 16].each ->(n)
  top = 1 << (64 * n)
  half = top >> 1
  word = 1 << (64 * (n - 1))
  check_wide_add(top - 1, top - 1, (top << 1) - 2)
  check_wide_add(word + 1, word + 7, (word << 1) + 8)
  check_wide_add(half + 13, half - 13, top)
  check_wide_add(half - 17, half + 16, top - 1)
  check_wide_add(top - 1, word + 1, top + word)
  check_wide_add(-half, -(half + 1), -top - 1)
# Cross the fixed and out-of-line subtraction boundary in both orders.
# Exercise a full borrow chain, a surviving top word and demotion.
[4, 24, 25, 26, 32].each ->(n)
  unit = 1 << (64 * (n - 1))
  a = (unit << 1) ## big
  b = (unit + 1) ## big
  c = (unit + 2) ## big
  raise "borrow chain [n]" if a - b != unit - 1 || b - a != 1 - unit
  raise "signed length [n]" if (a + 9) - c != unit + 7 || c - (a + 9) != -unit - 7
  raise "cancellation [n]" if b - c != -1 || c - b != 1 || a - a != 0
  raise "input changed [n]" if a != unit << 1 || b != unit + 1
<< "PASS 16 and 24 limb addition carries"
