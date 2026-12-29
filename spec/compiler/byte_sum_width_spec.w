# spec: compiled -- test the maximum 32-bit vector sum and its 64-bit fallback
-> sum_range(a, last, count) (u8[] i64 i64)
  n = last ## i64
  rounds = count ## i64
  total = 0 ## i64
  i = 0 ## i64
  j = 0 ## i64
  while i < rounds
    j = 0
    while j < n
      total += a[j]
      j += 1
    i += 1
  total

# Index zero is relative to the view. Keep the offset even when the
# compiler can use the upper bound directly as the byte count.
small = u8[135]
i = 0 ## i64
while i < 135
  small[i] = i
  i += 1
view = small.slice_view(3, 129)
[-5, 0, 1, 63, 64, 65, 127, 128, 129].each ->(last)
  expected = last > 0 ? last * (last + 5) : 0
  raise "view from zero [last]" if sum_range(view, last, 2) != expected
raise "empty outer loop" if sum_range(view, 129, 0) != 0

# The first two sums exceed INT32_MAX. The last one also exceeds
# UINT32_MAX, even before the outer repeat count is applied.
n = 16909061
a = u8[n]
i = 0 ## i64
while i < n
  a[i] = 255
  i += 1
[16777216, 16777217, 16909061].each ->(last)
  raise "byte reduction width [last]" if sum_range(a, last, 3) != last * 255 * 3
<< "PASS wide byte sums"
