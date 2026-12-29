# Two completed reads share one frame slot. Grow to the maximum period
# and refill it after an intervening mutation, even on a failed guard.
-> successive_cycles(n, m) (i64 i64)
  xs = []
  j = 0 ## i64
  while j < 8
    xs.push((1 << 192) + j + 1)
    j += 1
  total = 0 ## i64
  i = 0 ## i64
  while i < n
    a = xs[i & 3] ## big
    total += (a ## i64) & 255
    i += 1
  xs[0] = 21
  i = 0
  while i < m
    b = xs[i & 7] ## big
    total += (b ## i64) & 255
    i += 1
  total

[0, 1, 3, 4, 5, 16, 33].each ->(n)
  [0, 2, 7, 8, 9, 16, 41].each ->(m)
    expected = 0
    j = 0
    while j < n
      expected += (j & 3) + 1
      j += 1
    j = 0
    while j < m
      expected += (j & 7) == 0 ? 21 : (j & 7) + 1
      j += 1
    raise "lost scratch contents" if successive_cycles(n, m) != expected
<< "PASS disjoint scratch"
