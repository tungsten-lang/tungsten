# A local that first holds a float may hold anything later. The compiler
# gave it a raw double slot for the whole function, so storing a string or
# nil in it raised, and storing an Int turned the Int into a Float.

x = ~1.5
<< x
x = "abc"
<< x

y = ~1.5
y = nil if y > ~1.0
<< y == nil

-> from_argument(v)
  x = ~1.5
  x = v
  x
<< from_argument("abc")
<< type(from_argument(5))

-> either(v)
  if v > 1
    x = ~1.5
  else
    x = "small"
  x
<< either(1)
<< either(2)

# The value of each branch goes on to be used in it.
-> branches(flag, v)
  if flag
    f = v ## f64
    twice = f * ~2.0
    rest = twice - f
  else
    twice = v + v
    rest = v
  [twice, rest]
<< branches(true, ~1.5)
<< branches(false, "ab")

-> in_block(items)
  best = ~0.0
  items.each -> (item)
    best = item
  best
<< in_block([~2.5, "last"])

-> parallel_assignment(v)
  a = ~1.0
  b = ~2.0
  a, b = b, v
  [a, b]
<< parallel_assignment(:sym)

# A float accumulator over unknown numbers stays a float.
-> total(items)
  sum = ~0.0
  i = 0
  while i < items.size
    sum = sum + items[i]
    i += 1
  sum
<< total([1, 2])
<< type(total([1, 2]))

# So does one fed by another local that only ever holds floats.
-> largest(items)
  best = ~0.0
  i = 0
  while i < items.size
    half = items[i] * ~0.5
    best = half if half > best
    i += 1
  best
<< largest([3, 9, 4])
