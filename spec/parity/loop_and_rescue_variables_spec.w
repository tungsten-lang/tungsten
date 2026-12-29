# The variable of a `with` loop keeps its last value, and the variable of a
# rescue the error, in a function and at the top level. A function that reads a
# top-level variable sees a swap, a rescue and a loop variable.
-> f1
  x = 5
  begin
    raise "boom"
  rescue x
    << "r [x]"
  x
-> f2
  x = ~1.5
  begin
    raise "boom"
  rescue x
    << "r [x]"
  x
-> f3
  x = 5
  with x in ["a", "b"]
    << x
  x
-> f4
  x = 5
  y = 0
  with x in 1..3
    y += x
  [x, y]
-> f5
  x = "abc"
  with x in 1..3
    << x + 1
  x
-> f6
  x = 1
  s = 0
  while x < 3
    begin
      raise "e" if x == 2
      s += x
    rescue x
      s += 100
      x = 5
    x += 1
  [x, s]
<< f1()
<< f2()
<< f3()
<< f4()
<< f5()
<< f6()
v = 5
begin
  raise "boom"
rescue v
  << v
<< v
w = ~2.5
begin
  raise "boom"
rescue w
  << w
<< w
-> g1
  with x in 1..3
    1
  x
-> g2(n)
  i = 0
  s = 0
  while i < n
    s += i
    i += 1
  with i in 0...n
    s += i
  [s, i]
-> g3(a)
  with a in 1..3
    a
  a
-> g4
  with x in 1..3
    1
  with x in ["q"]
    2
  x
-> g5
  with x in ["q", "r"]
    2
  with x in 1..3
    1
  x
<< g2(5)
<< g3("p")
<< g4()
<< g5()
<< g1()
a = 5
b = 7
c = 9
-> digits
  a * 10 + b
-> next_c
  c + 1
-> next_k
  k + 1
<< digits()
a, b = b, a
<< digits()
begin
  raise "x"
rescue c
  << "caught"
begin
  << next_c()
rescue e
  << "raises"
k = 3
with k in [10, 20]
  << next_k()
-> once(n)
  yield n
<< once(1) -> (x) x * 3
