# Repeated scans over consecutive masks. Keep both counters live and
# use an offset view, negative words, a nonzero seed and both orders.
-> scan_masks(a, start, stop, n) (i64[] i64 i64 i64)
  x = 13 ## i64
  y = 13 ## i64
  z = 13 ## i64
  i = start ## i64
  j = 99 ## i64
  while i < stop
    j = 1
    while j < n
      x += a[j] ^ i
      j += 1
    i += 1
  u = i
  v = j
  i = start
  while i < stop
    j = 1
    while j < 6
      y += i & a[j]
      j += 1
    i += 1
  i = start
  while i < stop
    j = 1
    while j < 6
      z += a[j] | i
      j += 1
    i += 1
  [x, y, z, u, v]

a = i64[9]
a[1] = 999
a[2] = -21
a[3] = 7
a[4] = 0
a[5] = 35001
a[6] = -1
a[7] = 2000
b = a.slice_view(1, 6)
raise "aligned masks" if scan_masks(b, 0, 32, 6) != [1119677, 1197, 1120861, 32, 6]
raise "unaligned masks" if scan_masks(b, 5, 38, 6) != [1154472, 1785, 1156244, 38, 6]
raise "carry into high bits" if scan_masks(b, 127, 153, 6) != [906548, 10631, 917166, 153, 6]
raise "empty outer" if scan_masks(b, 4, 2, 6) != [13, 13, 13, 4, 99]
raise "empty inner" if scan_masks(b, 5, 38, 0) != [13, 1785, 1156244, 38, 1]
raise "negative fallback" if scan_masks(b, -1, 12, 6) != [384808, 35187, 419982, 12, 6]
raise "short fallback" if scan_masks(b, 8, 9, 6) != [34991, 37, 35015, 9, 6]

# A long run of one bits can round past the endpoint. Cover both
# directions of correction, including an unaligned start. Compute
# the oracle in reverse order so it cannot use the range shortcut.
[[0, 14], [0, 57], [0, 225], [3, 481], [1017, 1500], [0, 1500]].each ->(bounds)
  first = bounds[0]
  limit = bounds[1]
  x = 13
  y = 13
  z = 13
  mask = limit - 1
  while mask >= first
    j = 5
    while j > 0
      x += b[j] ^ mask
      y += b[j] & mask
      z += b[j] | mask
      j -= 1
    mask -= 1
  raise "rounded interval [bounds]" if scan_masks(b, first, limit, 6) != [x, y, z, limit, 6]

# Rounding this interval up to 16 would wrap a signed endpoint.
# Compare low bits across raw i64 and arbitrary precision engines.
edge = scan_masks(b, 9223372036854775792, 9223372036854775807, 6)
raise "endpoint xor" if (edge[0] & 0xffffff) != 16252436
raise "endpoint and" if (edge[1] & 0xffffff) != 524467
raise "endpoint or" if (edge[2] & 0xffffff) != 16776890

# Cross every scalar remainder after two full groups. Traverse the
# reference in reverse so it cannot use the same range reduction.
words = i64[31]
k = 0
while k < 31
  words[k] = k * 617 - 3181
  k += 1
view = words.slice_view(3, 26)
[16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26].each ->(n)
  expected = 13
  mask = 72
  while mask >= 5
    j = n - 1
    while j > 0
      expected += words[j + 3] ^ mask
      j -= 1
    mask -= 1
  actual = scan_masks(view, 5, 73, n)
  raise "masked sum [n]" if actual[0] != expected || actual[3] != 73 || actual[4] != n
<< "PASS repeated bitwise scans"
