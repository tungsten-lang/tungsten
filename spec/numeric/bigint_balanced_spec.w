# Construct equal-limb operands from exact expected quotients and
# remainders. Truncation at two leading words must not round q up.
-> verify_div(u, v, q, r)
  raise "quotient" if u / v != q
  raise "remainder" if u % v != r

for_width = [3, 4, 15, 16, 17, 23, 24, 25, 47, 48, 49, 63, 64, 65, 256]
for_width.each ->(n)
  power = (1 ## big) << ((n - 1) * 64)
  v = power + 7
  verify_div(power, v, 0, power)
  verify_div(v, v, 1, 0)
  q = (1 ## big) << 32
  exact = v * q
  verify_div(exact, v, q, 0)
  verify_div(exact - 1, v, q - 1, v - 1)
  verify_div(exact + 9, v, q, 9)
  verify_div(0 - exact, v, 0 - q, 0)
  verify_div(exact, 0 - v, 0 - q, 0)
  verify_div(0 - (exact + 9), 0 - v, q, -9)
  top = power << 63
  verify_div(top + 13, top + 9, 1, 4)
  max = ((1 ## big) << 64) - 1
  verify_div(max * v, v, max, 0)

  # Check the split, the square and their neighbors without depending
  # on a second multiplication of the same width.
  a = top - 11
  b = top + 11
  wide = (1 ## big) << (128 * n - 2)
  raise "balanced product" if a * b != wide - 121
  raise "negative product" if (0 - a) * b != 121 - wide
  raise "square" if b * b != wide + (top * 22) + 121

# The raw two-word estimate can require every one of the four
# corrections when the top limb is exactly 2^31. Exercise both
# sides of that threshold, including a zero low word.
radix = (1 ## big) << 64
cut = (1 ## big) << 31
[2, 3, 16, 64].each ->(n)
  base = (1 ## big) << (64 * (n - 1))
  [1, cut - 1, cut, cut + 1, cut * 2, radix - 1].each ->(lead)
    v = (lead + 1) * base - 1
    q = radix / (lead + 1)
    prod = v * q
    verify_div(prod - 1, v, q - 1, v - 1)
    verify_div(prod, v, q, 0)
    verify_div(prod + 1, v, q, 1)
    check = lead * base
    verify_div(check + 9, check, 1, 9)
    verify_div(check, v, 0, check)
  # The truncated quotient is exact for the leading words alone,
  # but the omitted tail forces a final subtract and add-back.
  v = cut * base + 1
  k = (1 ## big) << 32
  verify_div(k * v - 1, v, k - 1, v - 1)
  verify_div(k * v + 7, v, k, 7)
  verify_div(0 - k * v, v, 0 - k, 0)
exact_q = ((1 ## big) << 33) - 5
verify_div((radix - cut) * radix, (cut + 1) * radix - 1, exact_q, 5 * radix + exact_q)

# The upper pair alone certifies some quotients. Close products force
# a check of the omitted low words. Retain a borrowed smaller dividend
# across another operation and exercise the independent sign bits.
[2, 3, 8, 16, 64, 128].each ->(n)
  base = (1 ## big) << (64 * (n - 1))
  divisor = (base << 31) + (base >> 1) + 17
  smaller = divisor - 2
  saved = smaller % divisor
  verify_div(0 - smaller, divisor, 0, 0 - smaller)
  verify_div(divisor, 0 - divisor, -1, 0)
  verify_div(0 - divisor, 0 - divisor, 1, 0)
  large_q = ((1 ## big) << 33) - 3
  near = (divisor * large_q) - 1
  verify_div(near, divisor, large_q - 1, divisor - 1)
  verify_div(near, 0 - divisor, 1 - large_q, divisor - 1)
  verify_div(0 - near, divisor, 1 - large_q, 1 - divisor)
  raise "remainder alias" if saved + 2 != divisor || smaller != saved
<< "balanced arithmetic OK"
