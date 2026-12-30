# Check both sides of the eight-word gate, incomplete vector groups,
# and normalization after canceling everything except one low word.
-> check(label, actual, expected)
  if actual != expected
    << "FAIL [label] got [actual], expected [expected]"
    exit 1

-> wide_xor(x, y)
  left = x ## big
  right = y ## big
  left ^ right

[3, 4, 5, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 31, 32, 33, 48, 64, 255, 256].each ->(words)
  bits = words * 64
  top = 1 << (bits - 1)
  high = top + (top >> 1)
  fill = (1 << bits) - 1
  low = (1 << 47) - 1
  check("all words [words]", wide_xor(fill, top), top - 1)
  check("top survives [words]", wide_xor(top + 9, (top >> 1) + 3), high + 10)
  check("heap [words]", wide_xor(top, top + low + 1), low + 1)
  check("inline [words]", wide_xor(top + low, top), low)
  check("full cancellation [words]", wide_xor(top, (top + 1) - 1), 0)
  check("alias [words]", wide_xor(fill, fill), 0)
  check("negative view [words]", wide_xor(top, -top - 1), -1)
  check("both negative [words]", wide_xor(-top - 1, -top - 8), 7)
  check("unequal [words]", wide_xor(top, 1 << bits), 3 << (bits - 1))
  check("inputs preserved [words]", top + top, 1 << bits)

# Cancel the common high word and leave the last nonzero bit at
# either end of each four-word vector group. Alternate these with a
# full-length result so a stale length or unwritten group is visible.
-> typed_xor(a, b) (BigInt BigInt)
  a ^ b

# Each word is different, including the overlap of the final blocks.
# Subtraction supplies an independent complement.
[9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 31, 32, 33, 47, 48, 49, 63, 64, 65, 80, 96].each ->(words)
  pattern = 1
  i = 1
  while i < words
    pattern = (pattern << 64) + i * 257
    i += 1
  full = (1 << (64 * words)) - 1
  check("prefix [words]", typed_xor(full, pattern), full - pattern)
  check("reversed [words]", wide_xor(pattern, full), full - pattern)
  a = full ## big
  b = pattern ## big
  check("shared kernel AND [words]", a & b, pattern)
  check("shared kernel OR [words]", b | a, full)
  pivot = 1 << (64 * (words - 8) - 1)
  check("cancel to overlap [words]", typed_xor(pattern + pivot, pattern), pivot)
  # Alternate a nonzero high lane with full cancellation above bit 40.
  high = 1 << (64 * words - 1)
  check("high lane [words]", wide_xor(pattern + high, pattern), high)
  low_bit = 1 << 40
  check("cancel high lane [words]", wide_xor(pattern + high, pattern + high + low_bit), low_bit)
  check("keep low byte [words]", wide_xor(pattern, pattern ^ 127), 127)

cap = 1 << 1023
first = cap + (1 << 887) + (1 << 671) + (1 << 300) + 27
[0, 255, 256, 511, 512, 767, 768, 959, 960, 1022].each ->(i)
  bit = 1 << i
  second = first + bit
  if i == 0
    second = first - 1
  check("group [i]", wide_xor(first, second), bit)
  check("typed group [i]", typed_xor(first, second), bit)
  check("refill [i]", typed_xor(cap, cap + (1 << 1022) + 3), (1 << 1022) + 3)
  check("preserve [i]", wide_xor(first, first), 0)

# All four limbs are set. Doubling the off-diagonal products produces
# carries through the middle words and can set the eighth word.
-> check_square(x, expected)
  value = x ## big
  check("positive square", value * value, expected)
  negative = -value ## big
  check("negative square", negative * negative, expected)

[128, 256].each ->(bits)
  check_square((1 << bits) - 1, (1 << (2 * bits)) - (1 << (bits + 1)) + 1)
  check_square((1 << (bits - 64)) + 1, (1 << (2 * bits - 128)) + (1 << (bits - 63)) + 1)

unit = (1 << 256) ## big
full = unit - 1 ## big
lo = 1 << 192 ## big
check("four-word carry", full + (full - 1), (1 << 257) - 3)
check("no carry", lo + (lo + 1), (1 << 193) + 1)
check("signed addition", full + (-lo), full - lo)
check_square(full - (1 << 127), (1 << 512) - (1 << 384) - (1 << 257) + (1 << 254) + (1 << 128) + 1)

<< "PASS wide XOR, squares and equal-width addition"
