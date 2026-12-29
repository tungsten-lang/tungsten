# spec: compiled -- typed BigInt dispatch, reciprocal cache and signed views
# Construct the dividend from an independent quotient and remainder.
# Observe both answers and keep the inputs alive across later allocations.
-> check_pair(x, y, q, r) (BigInt BigInt BigInt BigInt)
  a = x ## big
  b = y ## big
  quotient = a / b
  residue = a % b
  raise "quotient" if quotient != q
  raise "remainder" if residue != r
  raise "operands changed" if a != q * b + r

one = 1 ## big
base = one << 64

# A two-word residue may be immediate, one limb, or two. Check
# normalization on either side of the hardware estimate threshold.
[(one << 31) - 1, one << 31, (one << 31) + 1, one << 62].each ->(lead)
  d = (lead + 1) * base - 1
  [0, 1, one << 47, base - 1, base, d - 1].each ->(r)
    x = d * 2 + r
    check_pair(x, d, 2, r)
    check_pair(-x, d, -2, -r)
    check_pair(x, -d, -2, r)
  check_pair(d - 1, d, 0, d - 1)

# Force every correction count at the 32-bit leading divisor threshold.
# The initial estimate is q + k. Test the complete two-limb residue and
# the 512-by-480-bit path that subtracts the certified product directly.
[2, 8].each ->(n)
  unit = one << (64 * (n - 1))
  q = (one << 33) - 8
  r = 9 * unit + 11
  [0, 1, 2, 3, 4].each ->(k)
    tail = k == 0 ? one : k * (unit >> 2) - 1
    d = (unit << 31) + tail
    x = q * d + r
    raise "correction fixture" if (x >> (64 * (n - 1) + 31)) != q + k
    check_pair(x, d, q, r)
    check_pair(-x, d, -q, -r)
    check_pair(x, -d, -q, r)
  # Doubling the leading divisor pair crosses 128 bits here. The
  # estimate is one but the second dividend limb is smaller.
  [(one << 63) - 1, one << 63, base - 1].each ->(lead)
    d = (lead + 1) * unit - 1
    x = d - (unit >> 64)
    check_pair(x, d, 0, x)
    check_pair(-x, d, 0, -x)

# These dividends have identical leading pairs. The omitted low
# word decides between q-1 and q. Check both sign sources and the
# transition from the normalized fallback to the short quotient.
[16, 64, 256].each ->(words)
  place = one << (64 * (words - 1))
  q = (one << 32) + 7
  [(one << 31) - 1, one << 31, (one << 31) + 1].each ->(high)
    d = high * place + (place >> 1) + 29
    edge = d * q
    check_pair(edge - 1, d, q - 1, d - 1)
    check_pair(edge, d, q, 0)
    check_pair(-edge - 1, -d, q, -1)
    check_pair(edge + 1, -d, -q, 1)

# Either side of the top-bit cutoff. A unit quotient can borrow
# through every lower word, or leave exactly one nonzero limb.
[2, 3, 8, 64].each ->(n)
  place = one << (64 * (n - 1))
  halfway = place << 63
  d = halfway + place - 1
  check_pair(halfway + (place - 1), d, 1, 0)
  [1, base - 1, base, place + 3].each ->(r)
    check_pair(d + r, d, 1, r)
    check_pair(0 - (d + r), -d, 1, -r)
  below = halfway - 1
  check_pair(below * 2 + 1, below, 2, 1)
  check_pair(halfway - 1, halfway, 0, halfway - 1)

# The high-word proof for a unit quotient is strict at both ends.
# A borrow can erase all but the low limb. Equal high words or a
# dividend high word exactly twice the divisor's must still compare
# the low limbs. Include both kinds of negative BigInt views.
[25, 63, 64, 65, 256].each ->(n)
  unit = one << ((n - 1) * 64)
  high = unit << 62
  d = high + unit - 1
  x = high + unit
  check_pair(x, d, 1, 1)
  check_pair(-x, d, -1, -1)
  check_pair(x, -d, -1, 1)
  check_pair(d - 1, d, 0, d - 1)
  check_pair(d * 2 - 1, d, 1, d - 1)
  check_pair(d * 2, d, 2, 0)
  check_pair(d * 2 + 1, d, 2, 1)

# The leading two words can imply q == 1 even when the lower words
# make the true quotient zero. A borrowed remainder must stay live.
[3, 4, 16, 64].each ->(n)
  d = ((one << 31) + 1) << (64 * (n - 1))
  d += (one << (64 * (n - 2))) + 99
  x = d - 1
  kept = x % d
  check_pair(x, d, 0, x)
  check_pair(-x, -d, 0, -x)
  check_pair(d * 3 - 1, d, 2, x)
  check_pair(d * 3 + 1, d, 3, 1)
  raise "borrowed remainder changed" if kept != d - 1

# Exercise the unit-quotient subtraction and both borrows of the
# four-limb multiply/subtract with every prefix length. A tiny residue
# forces a borrow across all the high limbs before normalization.
[4, 5, 6, 7, 8, 9, 10, 11, 63, 64, 65, 256].each ->(n)
  limit = one << (64 * (n - 1))
  divisor = limit * ((one << 31) + 1) - 37
  [1, 2, (one << 32) - 1, (one << 33) - 5].each ->(q)
    [0, 7, limit - 1, divisor - 1].each ->(r)
      x = q * divisor + r
      check_pair(x, divisor, q, r)
      check_pair(-x, divisor, -q, -r)
  big = (one << (64 * n - 1)) + limit - 1
  check_pair(big + 1, big, 1, 1)
  check_pair(big + limit, -big, -1, limit)

# Prime a reciprocal without powers, revisit both slots, evict one,
# then alternate shifted and normalized divisors with the same inverse.
d0 = (one << 48) + 31
d1 = (one << 62) + 19
d2 = (one << 63) + 51
[8, 15, 16, 17, 20, 47, 48, 65].each ->(n)
  q = (one << (64 * (n - 1))) - 1
  [d0, d1, d0, d1 << 1, d2, d1, d0, one << 63].each ->(d)
    x = q * d + d - 1
    check_pair(x, d, q, d - 1)
    check_pair(-x, d, -q, 1 - d)
    check_pair(x, -d, -q, d - 1)

# Repeated 2n by n division warms the cached reciprocal. The reduced
# value must normalize correctly even when every high word disappears.
[5, 7, 8, 9, 15, 16, 25, 32, 57].each ->(n)
  limit = one << (64 * n)
  d = limit - (one << 70) - 13
  q = limit - 1
  [1, d - 1, 0, d - 1, 0, 1, base - 1, d - 2].each ->(r)
    check_pair(q * d + r, d, q, r)
  check_pair(-(q * d + 7), d, -q, -7)

# Revisit a large normalized divisor after building its reciprocal.
# Construct the product by shifting so a multiplication error cannot
# cancel a bad reduction. The middle case is 65,536 by 32,768 bits.
[511, 512, 513].each ->(n)
  width = n * 64
  limit = one << width
  d = limit - (one << (width - 87)) - 57
  q = limit - 1
  base_product = (d << width) - d
  [1, d - 1, 0, 1, d - 2, 0, d - 1].each ->(r)
    x = base_product + r
    raise "wide remainder [n]" if x % d != r || (-x) % d != -r
    raise "wide quotient [n]" if x / d != q

# An eight-word divisor uses the nonrecursive reciprocal product.
# After warming that entry, reduction writes straight to the output.
## copies: none
-> warm_residue?(x, d, expected) (BigInt BigInt BigInt)
  x % d == expected

divisor = (one << 512) - 13
expected = divisor - 1
dividend = divisor * ((one << 512) - 1) + expected
i = 0
while i < 4
  raise "warm-up" if dividend % divisor != expected
  i += 1
raise "warm residue" unless warm_residue?(dividend, divisor, expected)
<< "BigInt division paths OK"
