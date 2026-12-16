# Independent shift/add identities for the diagonal, paired schoolbook rows,
# and equal-width carry and cancellation paths. Include both sides of the
# size-class transitions and each possible short prefix of an eight-word fold.
-> check(label, got, expected)
  if got != expected
    << "FAIL [label] got [got] expected [expected]"
    exit 1

-> signed_compare(a, b)(BigInt BigInt)
  a <=> b

-> equal_product(a, b)(BigInt BigInt)
  a * b

word = 1 << 64
sizes = [3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 15, 16, 17, 21, 23, 24, 25, 31, 32, 33, 39, 40, 41, 63, 64, 65, 95, 96, 97, 127, 128, 129]
sizes.each ->(n)
  bits = n * 64
  power = 1 << bits
  dense = power - 1
  peer = power - 3
  sparse = (1 << (bits - 1)) + word + 1
  check("square [n]", dense * dense, (1 << (bits * 2)) - (power << 1) + 1)
  check("pair [n]", dense * peer, (1 << (bits * 2)) - (power << 2) + 3)
  check("zero rows [n]", dense * sparse, (sparse << bits) - sparse)
  check("sparse square [n]", sparse * sparse, (sparse << (bits - 1)) + (sparse << 64) + sparse)
  check("rectangular [n]", dense * (peer >> 64), (dense << (bits - 64)) - dense)
  check("carry [n]", dense + peer, (power << 1) - 4)
  check("cancel [n]", dense - peer, 2)
  check("negative [n]", peer - dense, -2)
  check("borrow [n]", peer - sparse, (power >> 1) - word - 4)
  check("reverse [n]", sparse - peer, word + 4 - (power >> 1))

  check("and [n]", dense & sparse, sparse)
  check("or [n]", peer | sparse, peer)
  check("xor trim [n]", dense ^ peer, 2)
  check("xor wide [n]", dense ^ sparse, dense - sparse)
  check("low mismatch [n]", peer.cmpabs(dense), -1)
  check("negative mismatch [n]", (0 - dense).cmpabs(peer), 1)
  check("high mismatch [n]", sparse.cmpabs(dense), -1)
  check("signed equal [n]", signed_compare(dense, peer + 2), 0)
  check("signed mismatch [n]", signed_compare(peer, dense), -1)
  check("signed negative [n]", signed_compare(-peer, -dense), 1)
  # Every lane in the first and last groups, including the boundary
  # between the highest differing word and an opposite lower word.
  if n == 8 || n == 17
    k = 0
    while k < n
      larger = dense - (1 << (k * 64)) + 1
      smaller = larger - 1
      check("signed carry [n]/[k]", signed_compare(larger, smaller), 1)
      check("unsigned carry [n]/[k]", smaller.cmpabs(larger), -1)
      k += 1
  shifts = [1, 7, 13, 32, 63, 64, 65, 127]
  shifts.each ->(k)
    check("shift left [n]/[k]", dense << k, (1 << (bits + k)) - (1 << k))
    check("shift right [n]/[k]", peer >> k, (1 << (bits - k)) - (k == 1 ? 2 : 1))
    check("round down [n]/[k]", (0 - dense) >> k, 0 - (1 << (bits - k)))

  # A full-width heap word ensures the one-limb BigInt paths are used.
  # Propagate through the entire suffix and through a shorter run.
  amount = word - 3
  check("word overflow [n]", dense + amount, power + (word - 4))
  top = 1 << (bits - 64)
  # Exercise the fixed-width dispatcher with distinct positive inputs.
  # Check both possible sizes, including a zero low word on either side.
  if n >= 5 && n <= 8
    check("full product [n]", equal_product(dense, peer), (peer << bits) - peer)
    check("short product [n]", equal_product(top, top + 1), (top << (bits - 64)) + top)
    check("zero suffix [n]", equal_product(peer, top), peer << (bits - 64))
  check("word shrink [n]", top - amount, (top - word) + 3)
  # Exercise both sides of the same-width finish. The sum below
  # uses the last bit of the top word without growing a new limb.
  check("word exact fit [n]", (dense - amount) + amount, dense)
  check("word same width [n]", (top + amount) - amount, top)
  middle = 1 << (bits - 128)
  check("partial carry [n]", (top + middle - 1) + amount, top + middle + (word - 4))
  check("partial borrow [n]", (top + middle) - amount, top + (middle - word) + 3)

# Choose a quotient and a remainder independently. None of the expected
# answers use division or reduction. Exercise cold, warm and evicted powers.
divisors = [word - 1, (word >> 1) + 1, word - 57, (word >> 1) - 1]
n = 7
while n <= 35
  scale = 1 << ((n - 1) * 64)
  divisors.each ->(d)
    dividend = (d << ((n - 1) * 64)) - 1
    check("quotient [n]", dividend / d, scale - 1)
    check("remainder [n]", dividend % d, d - 1)
    check("signed quotient [n]", dividend / (0 - d), 1 - scale)
    check("signed remainder [n]", (0 - dividend) % d, 1 - d)
  n += 1

# Warm both quotient paths. The exact case and a nonzero remainder
# divisible by 2^64 have the same low-word product as the dividend.
[3, 4, 5, 15, 16, 17, 32, 33, 64, 65].each ->(n)
  top = 1 << (n * 64)
  divisor = top - 59
  q = top - 1
  product = divisor * q
  i = 0
  while i < 5
    check("ceiling carry [n]", (product + 3).cdiv(divisor), top)
    check("exact ceiling [n]", product.cdiv(divisor), q)
    check("hidden remainder [n]", (product + word).cdiv(divisor), top)
    check("exact divisibility [n]", product.divisible?(divisor), true)
    check("low-word match [n]", (product + word).divisible?(divisor), false)
    check("inexact divisibility [n]", (product + 3).divisible?(divisor), false)
    i += 1
  check("trailing zeros [n]", (product + 1).divisible?(divisor * word), false)
  check("whole limb factor [n]", (product * word).divisible?(divisor * word), true)

# A no-op edit may share the original. Editing its result must not
# modify the other live values, including after shrinking a magnitude.
original = (1 << 260) + 7
set_again = original.setbit(2)
clear_again = original.clrbit(63)
outside = original.clrbit(512)
check("shrink after set", set_again.clrbit(260), 7)
check("grow after clear", clear_again.setbit(64), (1 << 260) + word + 7)
check("flip after clear", outside.combit(2), (1 << 260) + 3)
check("retained input", original, (1 << 260) + 7)
check("retained set", set_again, original)
check("retained clear", clear_again, original)

<< "bigint_limb_boundaries_spec: all checks passed"
