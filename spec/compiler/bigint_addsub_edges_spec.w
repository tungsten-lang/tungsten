# spec: compiled -- check the typed BigInt dispatcher, sign bit, low word and recycler
-> exercise_pair(x, y, expected, low) (BigInt BigInt BigInt i64)
  a = x ## big
  b = y ## big
  i = 0 ## i64
  while i < 12
    difference = a - b
    raise "difference" if difference != expected
    raise "low word" if (difference ## i64) != low
    restored = difference + b
    raise "restored" if restored != a
    reverse = b - a
    raise "reverse" if reverse != -expected
    raise "sign" if (reverse ## i64) != (0 - low)
    i += 1

[2, 3, 4, 5, 8, 16, 24, 32, 64, 65].each -> (words)
  high = 1 << (64 * words - 1)
  x = high + 37
  y = high + 30
  exercise_pair(x, y, 7, 7)
  exercise_pair(y, x, -7, -7)
  exercise_pair(x, x, 0, 0)
  exercise_pair(high + (high / 2) + 7, high, high / 2 + 7, 7)
  exercise_pair(-x, -y, -7, -7)
  exercise_pair(x, -y, high * 2 + 67, 67)
  raise "carried result" if x + y != high * 2 + 67
  raise "operands changed" if x != high + 37 || y != high + 30
# An incoming borrow can clear the only differing high word. Follow
# full-width publication with trimming to n-1 limbs and demotion to one.
[3, 4, 8, 16, 17, 20, 23, 24].each ->(words)
  unit = 1 << ((words - 1) * 64)
  high = unit * 7
  exercise_pair(high + unit * 2, high + 1, unit * 2 - 1, -1)
  exercise_pair(high + unit, high + 1, unit - 1, -1)
  exercise_pair(high + unit, high + unit - 1, 1, 1)

# Alternate 17- and 16-limb results in the same allocation class.
# Keep an earlier sum live across reuse and cross every carry boundary.
-> check_sum(a, b, expected) (BigInt BigInt BigInt)
  x = a ## big
  y = b ## big
  result = x + y
  raise "fixed sum" if result != expected
  raise "sum low word" if (result ## i64) != (expected ## i64)

limit = 1 << 1024
top = 1 << 960
ones = limit - 1
saved = ones + (top + 1)
i = 0
while i < 40
  check_sum(ones, top + 1, limit + top)
  check_sum(top, top, top << 1)
  check_sum(ones, ones, (limit << 1) - 2)
  check_sum(ones, -top, limit - top - 1)
  check_sum(-ones, -top, 1 - limit - top)
  check_sum(-(-ones), top + 1, limit + top)
  i += 1
raise "live sum reused" if saved != limit + top || ones != limit - 1

# Negative decimal inputs have signed headers. Negating those inputs
# produces positive sign views that must reach the same fixed kernels.
[4, 8, 16, 24].each ->(words)
  span = 1 << (64 * words)
  unit = span >> 64
  negative = ("-" + (span - 1).to_s()).to_i()
  positive = -negative
  other = unit + 1
  check_sum(positive, other, span + unit)
  check_sum(other, positive, span + unit)
  check_sum(negative, -other, -(span + unit))
  check_sum(-positive, other, other - span + 1)
  check_sum(unit, unit, unit << 1)
  exercise_pair(positive, other, span - unit - 2, -2)
  exercise_pair(other, positive, unit + 2 - span, 2)
  # Equal top words leave the lower limbs to decide order or cancellation.
  exercise_pair(positive, span - 9, 8, 8)
  exercise_pair(span - 9, positive, -8, -8)
  exercise_pair(positive, span - 1, 0, 0)
  raise "changed header or view" if negative != 1 - span || positive != span - 1

# Generate or clear carry at the bottom, then propagate through every
# block. The analogous borrow chain has equal words above the first.
# Cover every prefix length, exact cancellation, and the final flag.
[25, 26, 27, 28, 29, 30, 31, 32, 63, 64, 65, 256].each -> (n)
  span = 1 << (n * 64)
  half = span >> 1
  check_sum(half, half - 1, span - 1)
  check_sum(half + 1, half - 1, span)
  check_sum(half + 1, half, span + 1)
  exercise_pair(half + (half >> 1), half + 1, (half >> 1) - 1, -1)
  exercise_pair(half, half - 1, 1, 1)
  exercise_pair(half, half, 0, 0)
<< "BigInt add/sub edges OK"
