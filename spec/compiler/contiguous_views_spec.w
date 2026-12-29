# Distinct slice headers can name the same backing storage. The forward
# loop propagates a value when the destination starts inside the source.
+ ViewCopy
  -> copy_words(dst, src, first, limit) (u32[] u32[] i64 i64) i64
    i = first ## i64
    while i < limit
      dst[i] = src[i]
      i += 1
    i

-> check_slices(from, to, first, limit)
  a = u32[65]
  expected = u32[65]
  j = 0
  while j < 65
    a[j] = 100 + j
    expected[j] = 100 + j
    j += 1
  k = first
  while k < limit
    expected[to + k] = expected[from + k]
    k += 1
  dst = a.slice_view(to, 32)
  src = a.slice_view(from, 32)
  last = ViewCopy.new().copy_words(dst, src, first, limit)
  raise "lost induction value" if last != k
  j = 0
  while j < 65
    raise "view copy" if a[j] != expected[j]
    j += 1

[0, 1, 3, 31, 32, 33].each ->(from)
  [0, 1, 3, 31, 32, 33].each ->(to)
    check_slices(from, to, 0, 32)
    check_slices(from, to, 3, 27)
    check_slices(from, to, 0, 16)
    check_slices(from, to, 0, 15)
    check_slices(from, to, 2, 7)
    check_slices(from, to, 5, 5)
    check_slices(from, to, 10, 0)

<< "PASS contiguous views"
