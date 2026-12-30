# Repeated batches exclude process startup and the initial cold allocation.
# The dynamic bound and the low result bits keep the reduced addition live.
-> fresh(count)
  Tungsten.noinline!
  n = count ## i64
  acc = 1 << 4096 ## big
  i = 0 ## i64
  while i < n
    acc += 1
    i += 1
  acc

-> borrowed(value, count)
  Tungsten.noinline!
  n = count ## i64
  acc = value ## big
  i = 0 ## i64
  while i < n
    acc += 1
    i += 1
  acc

-> bench(kind, count, reps) (String i64 i64)
  n = count ## i64
  rounds = reps ## i64
  seed = 1 << 4096 ## big
  if kind == "carry"
    seed = seed - 1
  i = 0 ## i64
  total = 0 ## i64
  start = clock()
  if kind == "fresh"
    while i < rounds
      x = fresh(n + (i & 3)) ## big
      total += (x ## i64) & 16777215
      i += 1
  else
    while i < rounds
      y = borrowed(seed, n + (i & 3)) ## big
      total += (y ## i64) & 16777215
      i += 1
  elapsed = clock() - start
  << "[((elapsed * ~1000000000.0) ## i64)] [total] [seed]"

args = argv()
bench(args[0], args[1].to_i(), args[2].to_i())
