# A lambda writes the variables around it, a method hands its block on with
# `&block`, and nil for a parameter with a default takes the default.
-> set_local(n)
  g = 1
  set = -> (k)
    g = k
  set.call(n)
  g
-> count_calls
  n = 0
  inc = -> ()
    n += 1
  inc.call()
  inc.call()
  n
-> nested
  x = 1
  a = -> ()
    b = -> ()
      x = 7
    b.call()
  a.call()
  x
-> own_parameter
  x = 5
  g = -> (x)
    x = 9
    x
  g.call(1)
  x
-> counter
  n = 0
  -> ()
    n += 1
    n
g = 1
set = -> (k) g = k
set.call(5)
a = counter()
b = counter()
a.call()
a.call()
<< "lambda [g] [set_local(5)] [count_calls()] [nested()] [own_parameter()] [a.call()] [b.call()]"

-> two(n, &block)
  block(n)
-> hand_map(&block)
  [1, 2].map(&block)
-> hand_two(&block)
  two(5, &block)
-> hand_sort(&block)
  [3, 1, 2].sort_by(&block)
-> hand_reduce(&block)
  [1, 2].reduce(0, &block)
+ Box
  -> new(@xs)
  -> each(&block)
    @xs.each(&block)
  -> all(&block)
    each(&block)
<< hand_map() -> (x) x + 1
<< hand_two() -> (x) x + 1
<< hand_sort() -> (x) 0 - x
<< hand_reduce() -> (a, b) a + b
t = 0
Box.new([1, 2]).all -> (x)
  t += x
<< "sum [t]"

-> one(n = 7)
  n
-> pair(a = 1, b = a + 1)
  [a, b]
-> rest(*xs, n = 7)
  [xs, n]
+ Named
  ro :n
  -> new(@n = 7)
  -> f(n = 8)
    n
<< "default [one(nil)] [one()] [one(3)] [one(false)] [pair(nil, nil)] [pair(5, nil)] [pair(nil, 5)] [rest(1, nil)]"
<< "default [Named.new(nil).n] [Named.new.f(nil)]"
<< "literal [~2.0 == 2] [~1.0e20 == 100000000000000000000] [~1.0e19 != 10000000000000000000] [~-8.0 ** 0.5] [1.5 ** 2]"
