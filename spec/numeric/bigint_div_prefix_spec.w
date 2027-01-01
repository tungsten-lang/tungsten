# A high-limb estimate can need as many as four corrections. Straddle
# the proof interval and exact multiples, including unseen lower words.
-> prefix_check(a, b, expected)
  x = a ## big
  y = b ## big
  raise "positive prefix quotient" if x / y != expected
  raise "negative dividend" if (0 - x) / y != 0 - expected
  raise "negative divisor" if x / (0 - y) != 0 - expected
  raise "negative pair" if (0 - x) / (0 - y) != expected

[2, 3, 16, 256].each ->(words)
  unit = 1 << ((words - 1) * 64)
  # Keep the prefix products exact when they cross the signed 64-bit limit.
  top = (1 << 31) ## int
  [top - 1, top, top + 1, (1 << 63) - 1, (1 << 64) - 1].each ->(d)
    b = (d + 1) * unit - 1
    q = d <= top + 1 ? (1 << 33) - 16 : 1
    product = q * b
    prefix_check(product - 1, b, q - 1)
    prefix_check(product, b, q)
    prefix_check(product + 1, b, q)
    prefix_check(product + b - 1, b, q)
  b = top * unit + 1
  q = (1 << 32) + 1
  [0, 1, 2, 3, top - 5, top - 4, top - 3, top - 1].each ->(r)
    prefix_check((top * q + r) * unit, b, r == 0 ? q - 1 : q)
# Keep the high two words identical across an entire tail of borrows.
[3, 4, 8, 64].each ->(words)
  radix = 1 << ((words - 2) * 64)
  d = (1 << ((words - 1) * 64)) + radix - 1
  prefix_check(radix, d, 0)
  [1, 7, (1 << 32) - 1, (1 << 63) - 1].each ->(k)
    p = d * k
    prefix_check(p - 1, d, k - 1)
    prefix_check(p, d, k)
    prefix_check(p + 1, d, k)
# A zero second word needs no reciprocal. Cover the full-width quotient,
# a borrow through the omitted tail and the adjacent nonzero-prefix path.
[2, 3, 4, 16].each ->(words)
  hi = 1 << ((words - 1) * 64)
  next_word = 1 << ((words - 2) * 64)
  tail = words == 2 ? 0 : 37
  [hi + tail, hi + next_word + tail].each ->(d)
    [1000003, (1 << 64) - 1].each ->(k)
      p = d * k
      prefix_check(p - 1, d, k - 1)
      prefix_check(p, d, k)
      prefix_check(p + 1, d, k)
      raise "prefix remainder below" if (p - 1) % d != d - 1
      raise "prefix remainder above" if (p + 1) % d != 1
<< "PASS high-limb quotient bounds"
