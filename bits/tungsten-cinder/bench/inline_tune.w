# Calibration workload for `tungsten autotune --cinder`: call-heavy code whose
# speed depends on how much Cinder inlines (small methods, helpers of a few
# blocks, recursion, closures). It prints one checksum, so a threshold that
# miscompiles shows up as a wrong answer rather than a fast time.

+ Vec
  ro :x, :y

  -> new(@x, @y)

  -> add(o)
    Vec.new(@x + o.x, @y + o.y)

  -> dot(o)
    @x * o.x + @y * o.y

-> clamp(v, lo, hi)
  return lo if v < lo
  return hi if v > hi
  v

-> mix(a, b)
  h = (a * 31 + b) & 0xFFFFFF
  h = h ^ (h >> 7)
  clamp(h, 3, 0xFFFFF0)

-> fib(n)
  return n if n < 2
  fib(n - 1) + fib(n - 2)

acc = 0
i = 0
while i < 20000000
  acc = mix(acc, i)
  i += 1

v = Vec.new(1, 2)
step = Vec.new(3, -1)
j = 0
while j < 10000000
  v = v.add(step)
  acc = (acc + v.dot(step)) & 0xFFFFFFF
  j += 1

acc = (acc + fib(32)) & 0xFFFFFFF
xs = [1, 2, 3, 4, 5, 6, 7, 8]
k = 0
while k < 1000000
  acc = (acc + xs.map(->(e) e * k).sum) & 0xFFFFFFF
  k += 1
<< acc
