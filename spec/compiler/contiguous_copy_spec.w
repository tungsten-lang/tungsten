-> copy_offset(dst, src, first, limit) (u32[] u32[] i64 i64) i64
  i = first ## i64
  while i < limit
    dst[i + 1] = src[i - 1]
    i += 1
  i

-> copy_signed(dst, src, n) (i16[] i16[] i64)
  i = 0 ## i64
  while i < n
    dst[i] = src[i]
    i += 1

# A top-level function that writes one array argument requires separate
# storage. Methods may receive the same array twice.
+ OverlappingCopy
  -> copy_offset(dst, src, first, limit) (u32[] u32[] i64 i64) i64
    i = first ## i64
    while i < limit
      dst[i + 1] = src[i - 1]
      i += 1
    i

copy = OverlappingCopy.new()
src = u32[10]
dst = u32[10]
i = 0
while i < 10
  src[i] = i + 1
  i += 1
raise "offset index" if copy_offset(dst, src, 1, 9) != 9
raise "offset endpoints" if dst[1] != 0 || dst[2] != 1 || dst[9] != 8
raise "self index" if copy.copy_offset(src, src, 1, 9) != 9
raise "forward alias" if src[8] != 1 || src[9] != 2
raise "empty" if copy.copy_offset(src, src, 40, 10) != 40
dst[0] = 123
dst[1] = 124
raise "adjacent index" if copy.copy_offset(dst, dst, 1, 3) != 3
raise "adjacent endpoints" if dst[2] != 123 || dst[3] != 124 || dst[4] != 3
large = u32[64]
other = u32[64]
j = 0
while j < 64
  large[j] = j + 1
  j += 1
raise "wide offset" if copy_offset(other, large, 1, 63) != 63
raise "wide endpoints" if other[2] != 1 || other[63] != 62
raise "long overlap" if copy.copy_offset(large, large, 1, 63) != 63
raise "long propagation" if large[62] != 1 || large[63] != 2
sa = i16[32]
sb = i16[32]
sa[0] = -32768
sa[2] = 32767
copy_signed(sb, sa, 32)
raise "signed copy" if sb[0] != -32768 || sb[1] != 0 || sb[2] != 32767
<< "PASS contiguous copies"
