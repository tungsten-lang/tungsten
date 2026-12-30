# Separate lifetime microbenchmarks. The measured unit is one table
# construction and eight calls, or one copy of width 32-bit words.
-> increment
  -> (x) x + 1

-> closed_table(seed)
  Tungsten.noinline!
  f = increment()
  g = -> (x) x + 3
  table = [f, g]
  x = seed
  i = 0 ## i64
  while i < 8
    op = table[i & 1]
    x = op.call(x)
    i += 1
  x

-> mixed_table(seed, delta)
  Tungsten.noinline!
  f = increment()
  g = -> (x) x + delta
  table = [f, g]
  x = seed
  i = 0 ## i64
  while i < 8
    op = table[i & 1]
    x = op.call(x)
    i += 1
  x

-> transfer(dst, src, n) (u32[] u32[] i64)
  Tungsten.noinline!
  i = 0 ## i64
  while i < n
    dst[i] = src[i]
    i += 1

-> time_storage(kind, n, width) (String i64 i64)
  a = u32[width]
  b = u32[width]
  k = 0 ## i64
  while k < width
    a[k] = k
    k += 1
  i = 0 ## i64
  sum = 0 ## i64
  start = clock()
  if kind == "closed"
    while i < n
      sum += closed_table(i) ## i64
      i += 1
  elsif kind == "mixed"
    while i < n
      sum += mixed_table(i, 3) ## i64
      i += 1
  else
    while i < n
      j = i & (width - 1)
      a[j] = i
      transfer(b, a, width)
      sum += b[j]
      i += 1
  elapsed = clock() - start
  << "[((elapsed * ~1000000000.0) ## i64)] [sum]"

args = argv()
time_storage(args[0], args[1].to_i(), args[2].to_i())
