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
<< "PASS high-limb quotient bounds"
