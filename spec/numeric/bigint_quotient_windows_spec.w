# Each step of the half-width division consumes one new dividend word.
# Construct known answers close to a quotient boundary, including a
# high quotient digit of zero and a low digit of all ones.
-> check_quotient(numerator, divisor, expected)
  a = numerator ## big
  b = divisor ## big
  q = a / b
  raise "quotient digit" if q != expected

[2, 3, 4, 7, 8, 9, 16, 32, 64, 65].each ->(words)
  unit = 1 << (64 * words)
  [0, 1, 31, 63].each ->(shift)
    divisor = (unit >> shift) - 17
    quotient = unit - 1
    product = divisor * quotient
    check_quotient(product - 1, divisor, quotient - 1)
    check_quotient(product, divisor, quotient)
    check_quotient(product + divisor - 1, divisor, quotient)
    check_quotient(product + divisor, divisor, unit)
    check_quotient(product + divisor + 1, divisor, unit)

# Reuse both inline reciprocal slots, then evict them repeatedly with
# divisors whose leading pairs collide in the shared table. The second
# leading word changes, and the lower limbs also vary independently.
prefix = (1 << 63) + 29
j = 0
while j < 36
  k = j % 12
  divisor = (prefix << 448) + (((k % 6) << 54) << 384) + (1 << 319) + k + 1
  quotient = (1 << 511) + (1 << 327) + j
  product = divisor * quotient
  check_quotient(product - 1, divisor, quotient - 1)
  check_quotient(product + 37, divisor, quotient)
  check_quotient(product + divisor, divisor, quotient + 1)
  j += 1
<< "PASS shrinking quotient windows"
