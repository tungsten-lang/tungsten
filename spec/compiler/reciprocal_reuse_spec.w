# spec: compiled -- exercise the runtime reciprocal and reused product buffers
# Each dividend has an independently constructed quotient and remainder.
# Rotate divisors, then evict both entries. Include an unnormalized top
# word, exact multiples, dense carries, and a nearly maximal residue.
-> exercise_reciprocal(d, q, r) (BigInt BigInt BigInt)
  v = d ## big
  u = q * v + r
  i = 0 ## i64
  while i < 7
    actual = u % v
    raise "reused residue" if actual != r
    raise "dividend clobbered" if u != q * v + r
    i += 1

one = 1 ## big
[7, 8, 9, 16, 24, 25, 32, 46, 47, 64].each ->(n)
  radix = one << (64 * n)
  q = radix - 1
  a = radix - 3
  b = (radix >> 1) + (radix >> 3) + 1
  exercise_reciprocal(a, q, a - 1)
  exercise_reciprocal(b, q - 73, b - 2)
  exercise_reciprocal(a, q, one - 1)
  exercise_reciprocal(b, q, one)
  exercise_reciprocal(radix - 1, q, radix - 2)
  exercise_reciprocal((radix >> 1) - 9, q, one)
  exercise_reciprocal(a, q - 11, a - 3)
<< "PASS reciprocal reuse"
