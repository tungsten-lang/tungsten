# A parameter declared with a machine width keeps it in the body: operators and
# compound assignments wrap there, and the type of a shift count does not
# change the sign of what is shifted.
fn check(label, actual, expected)
  if actual != expected
    << label
    << expected
    << actual
    raise label

-> added(a) (u64) w64
  a += 1
  a
-> tripled(a) (u64) w64
  a *= 3
  a
-> doubled(a) (u64) w64
  a <<= 1
  a
-> lowered(a) (u64) w64
  a -= 1
  a
-> shifted(a, n) (u64 i64) w64
  a >>= n
  a
-> counted(a, n) (u64 u64) w64
  zeros = n ## i64
  a >>= zeros
  a
-> signed(a) (i64) w64
  a += 1
  a
-> untyped_shift(a, n)
  count = n ## i64
  [a >> count, a << count, a | count, a ^ count]

check("u64 += 1", added(18446744073709551615 ## u64), 0)
check("u64 *= 3", tripled(12845375810077459765 ## u64), 1642639282813276063)
check("u64 <<= 1", doubled(12845375810077459765 ## u64), 7244007546445367914)
check("u64 -= 1", lowered(0 ## u64), 18446744073709551615)
check("u64 >>= 0", shifted(12845375810077459765 ## u64, 0), 12845375810077459765)
check("u64 >>= 1", shifted(12845375810077459765 ## u64, 1), 6422687905038729882)
check("u64 >>= i64 local", counted(12845375810077459765 ## u64, 0 ## u64), 12845375810077459765)
check("i64 += 1", signed(9223372036854775807), -9223372036854775808)
check("BigInt with an i64", untyped_shift(12845375810077459765, 1), [6422687905038729882, 25690751620154919530, 12845375810077459765, 12845375810077459764])

<< "typed parameter arithmetic passed"
