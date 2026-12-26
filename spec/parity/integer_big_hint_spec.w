# Integers: `## big`, `## bigint` and `## bignum` locals are exact, as `## int`
# locals are.
#
# Cross-engine parity spec (scripts/parity.sh). The interpreter knew only
# `int` and `bigint`, so a `## big` product wrapped at 64 bits there while
# compiled code promoted it.

a = 9223372036854775807 ## big
<< "big.add [a + 1]"
<< "big.sub [0 - a - 2]"
<< "big.mul [a * a]"
b = 9223372036854775807 ## bigint
<< "bigint.add [b + 1]"
c = 9223372036854775807 ## bignum
<< "bignum.add [c + 1]"

-> product(n)
  r = 1 ## big
  i = 1
  while i <= n
    r = r * i
    i += 1
  r

<< "big.loop [product(25)]"
<< "big.loop.fact [product(25) == 25!]"

-> horner(digits)
  value = 0 ## big
  digits.each -> (d) value = value * 1000 + d
  value

<< "big.block [horner([123, 456, 789, 12, 345, 678, 901, 234])]"
