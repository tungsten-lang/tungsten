# spec: compiled -- ordered products, nonzero seed, empty and odd tails
-> sum_products(n) (i64)
  xs = f64[67]
  ys = f64[67]
  j = 0 ## i64
  while j < 67
    xs[j] = (j + 1) ## f64
    ys[j] = ~0.5
    j += 1
  total = ~1.25
  j = 0
  while j < n
    total += xs[j] * ys[j]
    j += 1
  [total, j]

[-1, 0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 66, 67].each ->(n)
  count = n < 0 ? 0 : n
  expected = ~1.25 + (count * (count + 1)).to_f() * ~0.25
  raise "dot length [n]" if sum_products(n) != [expected, count]

-> cancellation
  xs = f64[17]
  ys = f64[17]
  i = 0 ## i64
  while i < 17
    ys[i] = ~1.0
    xs[i] = ~1.0
    i += 1
  xs[0] = ~10000000000000000.0
  xs[2] = -~10000000000000000.0
  total = ~0.0
  i = 0
  while i < 17
    total += xs[i] * ys[i]
    i += 1
  total

# Reassociating the even and odd lanes would recover the lost unit.
raise "dot addition order" if cancellation() != ~14.0

# Check the exact integer fast path, all tails, and a late bail-out.
# Cancellation inside a group must restart that whole group in order.
-> checked_dot(xs, ys, n, seed) (f64[] f64[] i64 f64) f64
  total = seed
  i = 0 ## i64
  while i < n
    total += xs[i] * ys[i]
    i += 1
  total

xs = f64[97]
ys = f64[97]
k = 0 ## i64
while k < 97
  xs[k] = ~2.0
  ys[k] = ~3.0
  k += 1
[0, 1, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 96, 97].each ->(n)
  raise "exact [n]" if checked_dot(xs, ys, n, ~9.0) != (9 + 6 * n).to_f()
xs[44] = -~2.0
raise "exact negative" if checked_dot(xs, ys, 97, ~3.0) != ~573.0
xs[44] = ~0.125
raise "late fractional" if checked_dot(xs, ys, 97, ~3.0) != ~579.375
raise "late fractional group" if checked_dot(xs, ys, 96, ~3.0) != ~573.375
xs[44] = ~2.0
ys[40] = ~1.0
ys[41] = ~1.0
ys[42] = ~1.0
xs[40] = ~10000000000000000.0
xs[41] = ~1.0
xs[42] = -~10000000000000000.0
raise "late cancellation" if checked_dot(xs, ys, 97, ~0.0) != ~564.0
raise "late cancellation group" if checked_dot(xs, ys, 96, ~0.0) != ~558.0
# With a seed at 2^53 each addition of one loses the unit. Summing
# pairs first would return a different answer.
k = 0
while k < 97
  xs[k] = ~1.0
  ys[k] = ~1.0
  k += 1
huge = ~9007199254740992.0
raise "large seed" if checked_dot(xs, ys, 97, huge) != huge
raise "large seed group" if checked_dot(xs, ys, 96, huge) != huge
raise "fractional seed" if checked_dot(xs, ys, 96, ~1.5) != ~97.5

# Every lane in the second group can reject it. The first group must
# be counted exactly once and the rejected group must restart in order.
lane = 0
while lane < 8
  xs[8 + lane] = ~0.25
  raise "fractional lane [lane]" if checked_dot(xs, ys, 35, ~3.0) != ~37.25
  xs[8 + lane] = ~1.0
  lane += 1
xs[0] = ~1000000000.0
xs[8] = -~1000000000.0
xs[24] = ~10000000000000000.0
xs[25] = ~1.0
xs[26] = -~10000000000000000.0
raise "ordered restart after exact groups" if checked_dot(xs, ys, 35, ~0.0) != ~32.0
<< "ordered dot OK"
