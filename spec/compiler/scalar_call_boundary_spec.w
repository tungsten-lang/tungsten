# A scalar call result used as the second argument, another value live
# through the call, a stack argument, and a cold unwind from the producer.
fn checked_word(x) (i64) i64
  Tungsten.noinline!
  raise "negative input" if x < 0
  x + 11

fn combine_words(a, b, c) (i64 i64 i64) i64
  Tungsten.noinline!
  a + b * 3 - c

fn ninth(a, b, c, d, e, f, g, h, i) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.noinline!
  a - b + c - d + e - f + g - h + i

fn mix(x, y) (i64 i64) i64
  Tungsten.noinline!
  read = checked_word(x)
  result = combine_words(y, (read + 7) << 2, x)
  result + 1

fn pressure(x, y) (i64 i64) i64
  Tungsten.noinline!
  a = x + y
  b = x - y
  c = x * y
  d = y + 3
  e = y - 7
  f = x + 19
  g = x - 23
  h = y + 9
  ninth(h, g, f, e, d, c, b, a, checked_word(x) + 5)

[0, 1, 23, 8193].each ->(x)
  y = x + 1
  raise "outgoing register" if mix(x, y) != 12 * (x + 18) + 2
  expected = (y + 9) - (x - 23) + (x + 19) - (y - 7) + (y + 3) - x * y + (x - y) - (x + y) + (x + 16)
  raise "stack argument" if pressure(x, y) != expected
caught = false
begin
  mix(-1, 111)
rescue e
  caught = true
raise "lost exception" if !caught
raise "after unwind" if mix(7, 8) != 302
<< "PASS scalar calls"
