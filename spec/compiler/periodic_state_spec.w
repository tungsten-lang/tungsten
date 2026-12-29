# Periods with an unaligned first phase, a partial tail, and a state
# which keeps changing. All the comparisons must preserve the final IV.
-> periodic(seed, start, stop) (f64 i64 i64)
  x = seed ## f64
  i = start ## i64
  while i < stop
    x = x * ~0.5 + ((i & 31) ## f64)
    i += 1
  [x, i]

-> accumulating(seed, start, stop) (f64 i64 i64)
  x = seed ## f64
  i = start ## i64
  while i < stop
    x = x * ~1.0 + (i & 31).to_f()
    i += 1
  [x, i]

-> exposed(seed, start, stop) (f64 i64 i64)
  x = seed ## f64
  i = start ## i64
  visits = 0 ## i64
  while i < stop
    x = x * ~0.5 + ((i & 31) ## f64)
    visits += 1
    i += 1
  [x, visits]

-> period_reference(first, last)
  i = first
  a = ~1.5
  b = ~1.5
  while i < last
    phase = (i & 31).to_f()
    a = (a / ~2.0) + phase
    b += phase
    i += 1
  raise "period and tail" if periodic(~1.5, first, last) != [a, i]
  raise "premature convergence" if accumulating(~1.5, first, last) != [b, i]
  raise "observable steps" if exposed(~1.5, first, last) != [a, i - first]

[-17, 0, 19].each ->(start)
  [-1, 0, 1, 31, 32, 33, 64, 511, 1024, 1035].each ->(n)
    period_reference(start, start + n)

# Even runs of a descent end at an odd value, including at one. A
# stop at three must not advance past two for a power-of-two input.
-> descent(x, initial) (i64 i64)
  n = x ## i64
  count = initial ## i64
  while n > 1
    if (n & 1) == 0
      n = n >> 1
    else
      n = n - 1
    count += 1
  [count, n]

-> stop_at_three(x) (i64)
  n = x ## i64
  count = 0 ## i64
  while n > 3
    if (n & 1) == 0
      n = n >> 1
    else
      n = n - 1
    count += 1
  [count, n]

raise "negative" if descent(-8, 12) != [12, -8]
raise "zero" if descent(0, 0) != [0, 0]
raise "power of two" if descent(1099511627776, 13) != [53, 1]
raise "odd steps" if descent(80, -2) != [5, 1]
raise "different bound" if stop_at_three(16) != [3, 2]
<< "PASS periodic state"
