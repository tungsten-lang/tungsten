# A triangular loop has six interactions. The middle pair crosses
# the boundary between rows. Both endpoints receive updates, and
# their order matters when contributions differ in magnitude.
-> accumulate(a, scale)
  i = 0 ## i64
  while i < 4
    j = i + 1 ## i64
    while j < 4
      x = i * 4
      y = j * 4
      dx = (a[x] - a[y]) ## f64
      dy = (a[x + 1] - a[y + 1]) ## f64
      dist = (dx * dx + dy * dy).sqrt ## f64
      ratio = (scale / dist) ## f64
      a[x + 2] = a[x + 2] - dx * ratio
      a[x + 3] = a[x + 3] - dy * ratio
      a[y + 2] = a[y + 2] + dx * ratio
      a[y + 3] = a[y + 3] + dy * ratio
      j = j + 1
    i = i + 1
  k = 0 ## i64
  while k < 4
    o = k * 4
    a[o] = a[o] + scale * a[o + 2]
    a[o + 1] = a[o + 1] + scale * a[o + 3]
    k = k + 1

a = f64[16]
a[0] = ~0.25
a[1] = ~-3.125
a[3] = ~0.0625
a[4] = ~1.75
a[5] = ~4.25
a[6] = ~0.5
a[8] = ~-11.25
a[9] = ~1000.0
a[11] = ~-0.875
a[12] = ~0.3125
a[13] = ~-3.1875
a[14] = ~0.125
n = 0
while n < 32
  accumulate(a, ~0.03125)
  n += 1
i = 0
while i < 16
  << a[i]
  i += 1

# x' = (1 + x) * (1 - x) alternates between zero and one.
# Check zero trips, a remainder after skipping and a nonperiodic prefix.
-> recurrence(seed, n)
  x = seed ## f64
  limit = n ## i64
  i = 0 ## i64
  while i < limit
    x = (~1.0 + x) * (~1.0 - x)
    i += 1
  << x
  << i

recurrence(~-0.0, 0 ## i64)
recurrence(~0.0, 10000 ## i64)
recurrence(~0.0, 10001 ## i64)
recurrence(~0.4375, 17 ## i64)
