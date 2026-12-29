# `next v` ends the block, or the lambda, with the value v; a bare `next` gives
# nil. In a loop the value is computed and dropped. Compiled code and the
# interpreter used to drop the value, and a condition after it.
xs = [1, 2, 3]
<< xs.map -> (x)
  next 5 if x == 2
  x
<< xs.map -> (x)
  if x == 2
    next 7
  x
<< xs.map -> (x)
  next if x == 2
  x
<< xs.select -> (x)
  next true if x == 2
  x > 2
<< xs.find -> (x)
  next x == 3 if x > 1
  false
<< xs.any? -> (x)
  next x == 3 if x > 1
  false
<< xs.all? -> (x)
  next true if x > 1
  x == 1
<< xs.none? -> (x)
  next false if x > 1
  false
<< xs.reduce(0) -> (a, x)
  next a if x == 2
  a + x
f = -> (x)
  next x * 2 if x > 1
  0
<< f.call(1)
<< f.call(4)
<< xs.map(f).to_s
<< xs.map(-> (x) x > 1 ? next : x).to_s
k = 10
g = -> (x)
  next [x, k] if x > 1
  k
<< g.call(3)
<< g.call(0)
t = i64[3]
t[0] = 4
t[1] = 5
t[2] = 6
<< t.map -> (v)
  next 0 if v == 5
  v
<< t.reduce(0) -> (a, v)
  next a if v == 5
  a + v
-> each_twice
  out = []
  out.push(yield 1)
  out.push(yield 2)
  out
<< each_twice() -> (v)
  next "one" if v == 1
  "other"
i = 0
n = 0
while i < 5
  i += 1
  next n += 10 if i == 3
  n += 1
<< n
<< (1..4).map -> (v)
  begin
    next v * v if v.even?
    v
  ensure
    n += 1
<< n
<< (1..4).to_a.map(-> (v) v + 1).map(f).to_s
h = {a: 1, b: 2}
<< h.map -> (key, v)
  next key if v == 1
  v
<< xs.map -> (x)
  r = [10, 20].map -> (y)
    next x if y == 10
    y
  next r if x == 2
  x
