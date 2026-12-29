# A local variable may hold values of different types over its scope, and may be
# assigned anywhere: in a condition, an argument, a list, an interpolation, a
# `case` without a subject. Compiled code kept the type of whichever assignment
# it had read last, and missed some assignments to parameters altogether.
-> id(x)
  x
-> item(b)
  b[0]
-> t0(q)
  x = "abcd"
  x = item(q)
  x.size
<< t0([[7, 8, 9]])
-> t1(q)
  x = [1, 2]
  x = item(q)
  x[0]
<< t1(["abc"])
-> t2(q)
  x = [1, 2]
  i = 0
  while i < 2
    << x.size
    x = item(q)
    i += 1
  x
<< t2(["abc"])
-> t3(q)
  x = [1, 2]
  if q.size == 1
    x = item(q)
  x.size
<< t3(["abc"])
-> t4(q)
  x = ~1.5
  x = item(q)
  x + x
<< t4(["abc"])
-> t5(q)
  x = {a: 1}
  x = item(q)
  x[0]
<< t5(["abc"])
-> t6(q)
  x = [1, 2]
  x = "abc"
  x.size
<< t6(["abc"])
top = "abcd"
top = item([[7, 8, 9]])
<< top.size
-> p1(n)
  id(n = 5) if n > 3
  n
-> p2(n, c)
  if c && (n = 9)
    1
  n
-> p3(n, c)
  z = c ? (n = 4) : 0
  n
-> p4(n, c)
  a = [1, c ? (n = 6) : 2]
  n
-> p5(n, c)
  while c && (n = n + 1) < 10
    1
  n
-> p6(n, c)
  h = {k: (c ? (n = 8) : 1)}
  n
-> p7(n, c)
  s = "[c ? (n = 7) : 1]"
  n
-> p8(n, c)
  id(id(c ? (n = 3) : 1))
  n
-> p9(n, c)
  case c
  when true
    n = 12
  n
-> p10(n, c)
  case
  when c
    n = 12
  n
-> p11(n, c)
  return n if !c
  x = n = 5
  n + x
-> p12(n, c)
  c || (n = 6)
  n
-> p13(n, c)
  begin
    raise "x" if c
  rescue n
    1
  n
-> p14(n, c)
  n ||= 4
  n
-> p15(n, c)
  if c
    with n in 1..2
      n
  n
<< [p1(7), p1(2)]
<< [p2(7, true), p2(7, false)]
<< [p3(7, true), p3(7, false)]
<< [p4(7, true), p4(7, false)]
<< [p5(7, true), p5(7, false)]
<< [p6(7, true), p6(7, false)]
<< [p7(7, true), p7(7, false)]
<< [p8(7, true), p8(7, false)]
<< [p9(7, true), p9(7, false)]
<< [p10(7, true), p10(7, false)]
<< [p11(7, true), p11(7, false)]
<< [p12(7, true), p12(7, false)]
<< [p13(7, true), p13(7, false)]
<< [p14(nil, true), p14(7, false)]
<< [p15(7, true), p15(7, false)]
-> q1(c)
  n = "s"
  [1, 2].each -> (k)
    id(n = k) if c
  n
-> q2(c)
  n = "s"
  f = -> (k) id(n = k)
  f(3) if c
  n
-> q3(c)
  n = [1]
  z = 0
  while z < 3 && (c ? (n = z) : true) != nil
    z += 1
  n
-> q4(c)
  n = {a: 1}
  s = "[c ? (n = "t") : 0]"
  [n, s]
-> q5(c)
  n = "abc"
  [1].each -> (k)
    [2].each -> (j)
      n = [k, j] if c
  n.size
-> q6(c)
  n = "abc"
  [1].each -> (k)
    begin
      raise "zz" if c
    rescue n
      k
  n
-> q7(c)
  n = "abc"
  [1].each -> (k)
    case
    when c
      n = 7
    else
      n = 8
  n
-> q8(c)
  n = 5
  m = {}
  m[(n = "k")] = 1 if c
  [n, m.size]
-> q9(c)
  n = "abc"
  r = []
  i = 0
  while i < 3
    r.push(n)
    case i
    when 0
      n = 1 if c
    when 1
      n = [9] if c
    i += 1
  r
-> q10(c)
  a = "x"
  b = [1]
  i = 0
  while i < 3
    a, b = b, a if c
    i += 1
  [a, b]
-> q11(c)
  n = 1
  loop
    n = c ? "e" : 2
    break
  n
-> q12(c)
  n = "abc"
  z = (n = 4 if c)
  [n, z]
-> q13(c)
  n = "abc"
  return [n, 1] if c && (n = 3) == 3
  [n, 2]
-> q14(c)
  t = ""
  n = "ab"
  3.times -> (i)
    t += n.to_s
    n = i if c
  t
<< [q1(true), q1(false)]
<< [q2(true), q2(false)]
<< [q3(true), q3(false)]
<< [q4(true), q4(false)]
<< [q5(true), q5(false)]
<< [q6(true), q6(false)]
<< [q7(true), q7(false)]
<< [q8(true), q8(false)]
<< [q9(true), q9(false)]
<< [q10(true), q10(false)]
<< [q11(true), q11(false)]
<< [q12(true), q12(false)]
<< [q13(true), q13(false)]
<< [q14(true), q14(false)]
-> c1(n)
  case
  when n > 3
    n += 1
  (n + 1)
-> c2(n)
  m = n
  case
  when n > 3
    m += 1
  else
    m = 0
  m
<< c1(7)
<< c2(7)
<< c2(1)
