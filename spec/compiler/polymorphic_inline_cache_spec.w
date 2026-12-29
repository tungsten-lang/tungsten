# The same sends must remain valid after both inline ways are occupied,
# when a third class arrives, and when another receiver inherits a method.
+ CacheFirst
  -> marker
    11
  -> step(a)
    a + 2
  -> pair(a, b)
    a - b
  -> triple(a, b, c)
    a + 2 * b + 3 * c

+ CacheSecond
  -> marker
    22
  -> step(a)
    a - 2
  -> pair(a, b)
    b - a
  -> triple(a, b, c)
    b + 2 * c + 3 * a

+ CacheThird < CacheFirst
  -> marker
    33
  -> step(a, b = 40)
    a + b

+ CacheFourth < CacheSecond
  -> marker
    44

-> check_dispatch(obj, tag, delta, sign, sum)
  raise "no arguments" if obj.marker() != tag
  raise "one argument" if obj.step(91) != 91 + delta
  raise "two arguments" if obj.pair(8, 3) != sign * 5
  raise "three arguments" if obj.triple(5, 11, 3) != sum
  raise "independent site" if obj.step(17) != 17 + delta

a = CacheFirst.new()
b = CacheSecond.new()
c = CacheThird.new()
d = CacheFourth.new()
i = 0
while i < 80
  check_dispatch(a, 11, 2, 1, 36)
  check_dispatch(b, 22, -2, -1, 32)
  if i > 4
    check_dispatch(c, 33, 40, 1, 36)
    check_dispatch(d, 44, -2, -1, 32)
  i += 1
<< "PASS polymorphic inline caches"

# Several selectors share the thread-local base. Warm up the loop with
# one class, change shapes at the same sites, then reuse the first class.
-> step_loop(first, second, start, count)
  Tungsten.noinline!
  x = start ## i64
  n = count ## i64
  i = 0 ## i64
  while i < n
    obj = (i & 1) == 0 ? first : second
    x = obj.step(x) ## i64
    x += obj.marker() ## i64
    i += 1
  x

[0, -7, (1 << 47) - 4, 1 << 48, 0 - (1 << 48)].each ->(seed)
  raise "warm primary" if step_loop(a, a, seed, 10) != seed + 130
  raise "both ways" if step_loop(a, b, seed, 10) != seed + 165
  raise "third class" if step_loop(c, a, seed, 10) != seed + 430
  raise "inherited" if step_loop(d, b, seed, 10) != seed + 310
  raise "rewarm" if step_loop(a, a, seed, 3) != seed + 39
<< "PASS dispatch and integer boundaries"
