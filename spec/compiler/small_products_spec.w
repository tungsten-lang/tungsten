# Shift and add is independent of all the equal-length product kernels.
-> reference_product(a, b)
  x = a
  y = b
  z = 0
  while y > 0
    z += x if (y & 1) == 1
    x = x << 1
    y = y >> 1
  z

-> check_product(a, b)
  expected = reference_product(a, b)
  raise "positive" if a * b != expected || b * a != expected
  raise "left sign" if (-a) * b != -expected
  raise "right sign" if a * (-b) != -expected
  raise "both signs" if (-a) * (-b) != expected

[128, 256].each ->(bits)
  top = 1 << bits
  first = 1 << (bits - 64)
  hi = top - 1
  check_product(hi, hi)
  check_product(hi, top - 1)
  check_product(hi, top - 3)
  check_product(first, first + 1)
  check_product(first + 17, hi)
  check_product(first - 1, hi)
  check_product(top + 3, hi)
<< "PASS small products"
