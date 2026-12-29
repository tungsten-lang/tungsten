# spec: compiled -- raw integer loops, partial vectors and byte range guards
-> check_streams(n, repeats) (i64 i64)
  words = i64[259]
  bytes = u8[259]
  i = 0 ## i64
  while i < 259
    words[i] = i * 101
    bytes[i] = 255
    i += 1
  sum = 13 ## i64
  small = 9 ## i64
  r = 0 ## i64
  while r < repeats
    j = 0 ## i64
    while j < n
      sum += words[j] ^ r
      j += 1
    j = 0
    while j < n
      small += bytes[j]
      j += 1
    r += 1
  want = 13
  r = 0
  while r < repeats
    j = n
    while j > 0
      j -= 1
      want += (j * 101) ^ r
    r += 1
  raise "wrong word sum for [n]" if sum != want
  raise "wrong byte sum for [n]" if small != 9 + n * repeats * 255

-> bytes_in(s, start, last) (String i64 i64)
  i = start ## i64
  total = 11 ## i64
  while i < last
    total += s.byte_at(i)
    i += 1
  [total, i]

-> byte(s, i) (String i64)
  s.byte_at(i)

[0, 1, 2, 15, 16, 17, 31, 32, 33, 63, 64, 65, 127, 128, 129, 259].each ->(n)
  check_streams(n, 5)
raise "zero trips" if bytes_in("abc", 2, 1) != [11, 2]
raise "negative" if bytes_in("abc", -1, 1) != [207, 1]
raise "sso" if bytes_in("abc", 1, 3) != [208, 3]
raise "slab" if bytes_in("abcdef", 0, 6) != [608, 6]
raise "heap" if bytes_in("x" * 1025, 1, 1025) != [122891, 1025]
raise "UTF-8" if bytes_in("é", 0, 2) != [375, 2]
raise "index" if byte("hello", -2) != 108 || byte("é", 1) != 169
raise "bounds" if byte("abc", -4) != nil || byte("abcdef", 6) != nil || byte("", 0) != nil
<< "stream reductions OK"
