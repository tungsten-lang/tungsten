# Counted loop with a direct call, parity-dependent result and a live
# induction variable at exit. Both incoming paths can enter the header.
fn advance_alternating(x) (i64) i64
  Tungsten.noinline!
  ((x * 97) + 11) & 65535

fn alternate(n, x) (i64 i64) i64
  Tungsten.noinline!
  i = 0 ## i64
  while i < n
    x = advance_alternating(x)
    if (i & 1) != 0
      x = x ^ 37
    i += 1
  x + i

fn from_odd(n, x) (i64 i64) i64
  Tungsten.noinline!
  i = 1 ## i64
  while i < n
    x = advance_alternating(x)
    if (i & 1) != 0
      x = x ^ 37
    i += 1
  x

[0, 1, 43, 65535].each ->(seed)
  first = seed
  second = seed
  n = -2
  while n < 140
    raise "wrong pair or tail" if alternate(n, seed) != first + (n > 0 ? n : 0)
    raise "odd entry" if from_odd(n, seed) != second
    if n >= 0
      first = ((first * 97 + 11) & 65535) ^ ((n % 2) * 37)
    if n >= 1
      second = ((second * 97 + 11) & 65535) ^ ((n % 2) * 37)
    n += 1
<< "PASS alternating calls"
