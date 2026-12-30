# Keep the pages resident and repeat the recognized fill many times.
# Include clear and a read of the size on every iteration.
-> measure(n, rounds) (i64 i64)
  buf = StringBuffer(n + 16)
  i = 0 ## i64
  while i < n
    buf << "x"
    i += 1
  sum = 0 ## i64
  j = 0 ## i64
  start = clock()
  while j < rounds
    buf.clear()
    i = 0 ## i64
    while i < n
      buf << "a"
      i += 1
    sum += (buf.size() ## i64)
    j += 1
  elapsed = clock() - start
  raise "reused fill" if buf.to_s() != "a" * n
  << "[((elapsed * ~1000000000.0) ## i64)] [sum]"

args = argv()
measure(args[0].to_i(), args[1].to_i())
