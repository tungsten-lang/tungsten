# `break` in a block ends the call that the block belongs to, however deep below
# it the block runs. The call then gives nil, and `each` its receiver. In a
# lambda, which belongs to no call, `break` ends the lambda. Compiled code went
# on with the next element in every method but `each`.
-> three(&block)
  block(1)
  block(2)
  block(3)
  :end
-> with_offset(n, &b)
  r = three() -> (q)
    b(q + n)
  [r, :end2]
-> y1
  yield 1
  yield 2
  yield 3
  :yend
-> pass(&b)
  three(&b)
  :passed
+ Src
  ro :log
  -> new
    @log = []
  -> walk(&b)
    begin
      b(1)
      b(2)
      b(3)
    ensure
      @log.push("closed")
    :walked
  -> .make(k, &b)
    b(k)
    b(k + 1)
    b(k + 2)
    :made
  -> self_walk
    out = []
    r = walk() -> (v)
      break if v == 2
      out.push(v)
    [r, out]
  -> via_self
    out = []
    r = self.walk -> (v)
      break if v == 2
      out.push(v)
    [r, out]
out = []
r = three() -> (x)
  break if x == 2
  out.push(x)
<< [r, out]
out = []
r = with_offset(10) -> (x)
  break if x == 12
  out.push(x)
<< [r, out]
out = []
r = y1() -> (x)
  break if x == 2
  out.push(x)
<< [r, out]
out = []
r = pass() -> (x)
  break if x == 2
  out.push(x)
<< [r, out]
s = Src.new()
out = []
r = s.walk -> (x)
  break if x == 2
  out.push(x)
<< [r, out, s.log]
<< s.self_walk
<< s.via_self
out = []
r = Src.make(5) -> (x)
  break if x == 6
  out.push(x)
<< [r, out]
# nested, both break
out = []
r = three() -> (x)
  t = three() -> (z)
    break if z == 2
    out.push([x, z])
  out.push(t)
  break if x == 2
<< [r, out]
# a loop inside the block owns its break
out = []
r = three() -> (x)
  i = 0
  while true
    i += 1
    break if i > x
    out.push(i)
  with q in 1..5
    break if q > x
    out.push(q * 10)
<< [r, out]
# inside a while loop around the call
k = 0
out = []
while k < 3
  k += 1
  r = three() -> (x)
    break if x == k
    out.push([k, x])
  out.push(r)
<< out
# begin, rescue and ensure in the block
out = []
r = three() -> (x)
  begin
    break if x == 2
    out.push(x)
  rescue e
    out.push("rescued")
  ensure
    out.push("e[x]")
<< [r, out]
# a value of the call in an expression
<< (three() -> (x) x) == :end
out = []
t = [1, 2, 3].map -> (x)
  break if x == 9
  x
<< 5 + t.size
# lambdas
out = []
f = -> (x)
  break if x == 2
  out.push(x)
  :kept
<< [f.call(1), f.call(2), f.call(3), out]
<< [1, 2, 3].map(f)
g = -> (x)
  next if x == 2
  :g
<< [g.call(1), g.call(2)]
# recursion
-> rec(n, out)
  [1, 2, 3].each_with_index -> (v, i)
    break if i == 2
    out.push([n, v])
    rec(n - 1, out) if n > 0
  out
<< rec(1, [])
# return and break in one block
-> both(stop)
  three() -> (x)
    return "returned" if x == stop
    break if x == 2
  "after"
<< [both(1), both(2), both(3)]
# captured numbers keep their value
total = 0
count = 0
[5, 6, 7, 8].each_with_index -> (v, i)
  break if v == 7
  total += v
  count = i
<< [total, count]
4.times -> (i)
  break if i == 2
  << i
z = "abcd".each_byte -> (b)
  break if b == 99
  << b
<< z == nil
z = [3, 1, 2].sort_by -> (b)
  break if b == 1
  b
<< z == nil
z = {a: 1, b: 2}.map -> (key, v)
  break if v == 2
  v
<< z == nil
z = (1..5).each -> (v)
  break if v == 2
<< z == nil
rg = (1..5)
z = rg.each -> (v)
  break if v == 2
<< z == nil
# safe navigation
m = [1, 2, 3]
nn = nil
extra = 100
out = []
z = m&.each -> (v)
  break if v == 3
  out.push(v + extra)
<< [z, out]
z = nn&.each -> (v)
  break if v == 3
<< z == nil
z = m&.map -> (v)
  break if v == 3
  v
<< z == nil
saved = nil
-> keep(&b)
  b
saved = keep() -> (x)
  break if x == 2
  x
<< saved.call(1)
begin
  << saved.call(2)
rescue e
  << "ERR [e]"
early = -> (x)
  break if x == 2
  :kept
<< [1, 2, 3].map(early)
r = [1, 2, 3].map(early)
<< r
-> takes(g)
  [g(1), g.call(2), g(3)]
<< takes(early)
-> loops(g)
  out = []
  i = 0
  while i < 3
    i += 1
    out.push(g(i))
  out
<< loops(early)
-> pass_on(&b)
  [b(1), b(2), b(3)]
<< pass_on(&early)
<< pass_on(early)
