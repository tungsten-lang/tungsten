-> repeat_string(s, start, n, count) (String i64 i64 i64)
  i = start ## i64
  j = 71 ## i64
  total = 21 ## i64
  while i < count
    j = 1
    while j < n
      total += s.byte_at(j)
      j += 1
    i += 1
  [total, i, j]

-> repeat_bytes(s, start, n, count) (u8[] i64 i64 i64)
  i = start ## i64
  j = 71 ## i64
  total = 21 ## i64
  while i < count
    j = 1
    while j < n
      total += s[j]
      j += 1
    i += 1
  [total, i, j]

# The inner bound varies with the outer counter.
-> triangular(s, n) (String i64)
  i = 0 ## i64
  j = 0 ## i64
  total = 0 ## i64
  while i < n
    j = 0
    while j < i
      total += s.byte_at(j)
      j += 1
    i += 1
  total

a = u8[8]
a[2] = 2
a[3] = 255
a[4] = 0
a[5] = 12
a[6] = 100
v = a.slice_view(2, 4)
raise "byte view offset" if repeat_bytes(v, -2, 4, 3) != [1356, 3, 4]
raise "empty view range" if repeat_bytes(v, -2, 0, 3) != [21, 3, 1]
raise "no outer byte trips" if repeat_bytes(v, 7, 4, 2) != [21, 7, 71]
raise "nonzero offset" if repeat_string("ABCD", -2, 4, 3) != [1026, 3, 4]
raise "empty string range" if repeat_string("ABCD", 0, 1, 2) != [21, 2, 1]
raise "no outer string trips" if repeat_string("ABCD", 3, 4, 3) != [21, 3, 71]
raise "changing bound" if triangular("ABCD", 4) != 394

# The reduction starts one byte into an unaligned view. Vary both
# the number of complete groups and the scalar tail, with sentinels
# on either side. Compute the reference without a repeated inner loop.
bytes = u8[8262]
i = 0
while i < 8262
  bytes[i] = (i * 37 + 89) & 255
  i += 1
view = bytes.slice_view(3, 8257)
[1, 31, 63, 64, 65, 79, 127, 128, 129, 8192, 8255, 8256].each ->(length)
  expected = 0
  j = 4
  while j < length + 4
    expected += (j * 37 + 89) & 255
    j += 1
  raise "view sum [length]" if repeat_bytes(view, -1, length + 1, 2) != [21 + 3 * expected, 2, length + 1]
raise "skip long inner loop" if repeat_bytes(view, 4, 8193, 4) != [21, 4, 71]
<< "PASS repeated byte sums"
