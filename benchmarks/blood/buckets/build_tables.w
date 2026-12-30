# The lookup controls start their clocks after these inserts.
-> populate(squared, seed) (i64 i64) i64
  h = {}
  i = 0 ## i64
  while i < 4096
    k = i ^ (i >> 1)
    j = squared == 1 ? k * k : k
    h[8193 + 16384 * j] = k * seed
    i += 1
  if squared == 0
    i = 8192
    while i < 9216
      h[8193 + 16384 * i] = seed
      i += 1
  mid = squared == 1 ? 2048 * 2048 : 2048
  h.size() + h[8193 + 16384 * mid]

-> measure(n, squared) (i64 i64)
  i = 0 ## i64
  total = 0 ## i64
  start = clock()
  while i < n
    total += populate(squared, i + 1)
    i += 1
  elapsed = clock() - start
  << "[((elapsed * ~1000000000.0) ## i64)] [total]"

args = argv()
measure(args[0].to_i(), args[1].to_i())
