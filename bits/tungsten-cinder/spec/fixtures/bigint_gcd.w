# Consecutive Fibonacci numbers are coprime and give long quotient runs.
# Verify the answer independently and ensure the inputs remain intact.
-> check_gcd(x, y, expected)
  a = x.to_s()
  b = y.to_s()
  g = x.gcd(y)
  raise "incorrect gcd" if g != expected
  raise "gcd changed an input" if x.to_s() != a || y.to_s() != b
  << g

x = 1 ## int
y = 1 ## int
i = 0
while i < 600
  z = x + y
  x = y
  y = z
  i += 1

check_gcd(x, y, 1)
check_gcd(0 - y * 73, x * 73, 73)
check_gcd(0 - x, 0 - y, 1)
check_gcd(x * 140737488355327, y * 140737488355327, 140737488355327)
check_gcd(x * 140737488355328, y * 140737488355328, 140737488355328)
check_gcd(x * x, y * x, x)
check_gcd(x, x, x)
check_gcd(x, 0, x)
check_gcd(x, x + 1, 1)
check_gcd(y * y, y, y)

# Cross the helper's scratch limit. Both members of each pair
# are odd, so their common divisor divides two and must be one.
p = 2 ** 8192
check_gcd(p - 1, p - 3, 1)
check_gcd(p + 1, p + 3, 1)

# A small difference can be reduced one 32-bit digit at a time, even
# when the divisor is unsigned or the partial remainder vanishes.
base = 2 ** 256
check_gcd(base, base + 2147483648, 2147483648)
check_gcd(0 - (base - 1), base - 1 - 4294967295, 4294967295)
check_gcd(base, base + 4294967296, 4294967296)
# The low limbs differ by three, but the true difference is 2^128 + 3.
check_gcd(base + 2, base + (2 ** 128) + 5, 1)

# Equal inputs may alias. Verify a carry across every limb boundary,
# leaving the previous value intact for the following iteration.
v = 1 ## int
previous = 0 ## int
k = 0
while k < 2049
  previous = v
  v = v + v
  k += 1
raise "doubling changed a source" if previous != 2 ** 2048
raise "incorrect carry" if v != 2 ** 2049
<< y
<< v
