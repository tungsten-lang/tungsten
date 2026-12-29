# spec: compiled -- reopened division can return a borrowed heap value
+ BigInt
  -> /(other)
    self

-> consume(x, y) (BigInt BigInt)
  a = x ## big
  b = y ## big
  quotient = a / b
  (quotient ## i64) & 255

x = (1 << 200) + 17
y = (1 << 201) + 29
raise "wrong reopened result" if consume(x, y) != 17
# Another result in the same size class must not overwrite x.
other = y + 32
raise "borrowed operand recycled" if x != (1 << 200) + 17
raise "wrong second value" if other != (1 << 201) + 61
<< "reopened division ownership OK"
