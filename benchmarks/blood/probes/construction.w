# Time the work excluded from the lookup controls. Build one map
# per call. Visit one row and the size so both data and shape matter.
-> populate(step, seed) (i64 i64) i64
  h = {}
  i = 0 ## i64
  while i < 4096
    key = i ^ (i >> 1)
    h[8193 + step * key] = key * seed
    i += 1
  h.size() + h[8193 + step * 2048]

-> measure(n, step) (i64 i64)
  i = 0 ## i64
  total = 0 ## i64
  start = clock()
  while i < n
    total += populate(step, i + 1)
    i += 1
  elapsed = clock() - start
  << "[((elapsed * ~1000000000.0) ## i64)] [total]"

args = argv()
measure(args[0].to_i(), args[1].to_i())
