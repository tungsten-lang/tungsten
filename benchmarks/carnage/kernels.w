# Use signed machine integers and double precision on both sides.
-> collatz(n) (i64) i64
  steps = 0 ## i64
  i = 1 ## i64
  while i <= n
    x = i
    while x > 1
      if (x & 1) == 0
        x = x >> 1
      else
        x = 3 * x + 1
      steps += 1
    i += 1
  steps

-> sieve(n) (i64) i64
  marked = u8[n]
  count = 0 ## i64
  p = 2 ## i64
  while p < n
    if marked[p] == 0
      count += 1
      j = p * p
      while j < n
        marked[j] = 1
        j += p
    p += 1
  count

-> dot(n) (i64) i64
  x = f64[4096]
  y = f64[4096]
  j = 0 ## i64
  while j < 4096
    x[j] = (j + 17) & 255 ## f64
    y[j] = (j * 17) & 255 ## f64
    j += 1
  sum = ~0.0
  i = 0 ## i64
  while i < n
    x[i & 4095] += ~1.0
    j = 0
    while j < 4096
      sum += x[j] * y[j]
      j += 1
    i += 1
  sum ## i64

args = argv()
n = args[1].to_i() ## i64
if args[0] == "collatz"
  << collatz(n)
elsif args[0] == "sieve"
  << sieve(n)
elsif args[0] == "dot"
  << dot(n)
else
  exit(2)
