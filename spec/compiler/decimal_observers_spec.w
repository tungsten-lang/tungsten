# The result may be replaced with its width only if every use is a
# length, byte read or typed buffer append. Indices can be negative or out of range.
-> observe_decimal(value, offset, index) (i64 i64 i64)
  text = (value + offset).to_s()
  [text.size(), text.byte_at(index), text.byte_at(0)]

-> retain_decimal(value, offset, sink) (i64 i64 Array)
  text = (value + offset).to_s()
  sink.push(text)
  [text.size(), text.byte_at(0)]

-> append_decimal(value, offset) (i64 i64)
  sink = StringBuffer(1)
  sink << "π"
  text = (value + offset).to_s()
  sink << text
  sink << "/"
  sink << text
  [sink.to_s(), text.size(), text.byte_at(-1)]

-> check_decimal(value)
  want = value.to_s()
  expected_append = ["π[want]/[want]", want.size(), want.byte_at(-1)]
  raise "append [value]" if append_decimal(value, 0) != expected_append
  i = -want.size() - 1
  while i <= want.size()
    expected = [want.size(), want.byte_at(i), want.byte_at(0)]
    raise "decimal [value] index [i]" if observe_decimal(value, 0, i) != expected
    i += 1
  stored = []
  meta = retain_decimal(value, 0, stored)
  raise "escaped [value]" if stored != [want] || meta != [want.size(), want.byte_at(0)]

check_decimal(0)
check_decimal(-9223372036854775808)
check_decimal(9223372036854775807)
# Exercise each packed power with distinct interior digits, including
# the transition to the longer scales and a negative sign.
[57, 321, 4567, 69012, 701234, 8123456, 92345678, 987654321, 1020304050607080901].each ->(sample)
  check_decimal(sample)
  check_decimal(0 - sample)
p = 1
while p <= 1000000000000000000
  check_decimal(p - 1)
  check_decimal(p)
  check_decimal(p + 1)
  check_decimal(-p)
  check_decimal(1 - p)
  p *= 10

-> float_step(x, i) (f64 i64)
  x * ~0.5 + (i & 1023).to_f()

raise "machine to_f" if float_step(~3.0, 1029) != ~6.5
# The common leading-byte observer must not materialize a string.
## allocations: none
## copies: none
-> leading_decimal(x, offset) (i64 i64) i64
  text = (x + offset).to_s()
  text.size() + text.byte_at(0)

raise "positive transition" if leading_decimal(9999999, 1) != 8 + 49
raise "negative transition" if leading_decimal(-9999999, -1) != 9 + 45
raise "zero transition" if leading_decimal(-1, 1) != 1 + 48

# The allocation budget excludes creation of the caller's buffer.
## allocations: none
## copies: none
-> decimal_into(sink, x, y) (StringBuffer i64 i64)
  decimal = (x + y).to_s()
  sink << decimal
  decimal.size()

sink = StringBuffer(128)
width = decimal_into(sink, 999999, 999)
raise "direct append" if width != 7 || sink.to_s() != "1000998"
<< "decimal observers OK"
