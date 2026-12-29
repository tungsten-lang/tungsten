# A line that starts with an operator sign after an indented block is a statement
# of its own; one that starts with a dot goes on with the call.
[1].each -> (x)
  << x
*a, b = [1, 2, 3]
<< [a, b]
if true
  << 1
*c, d = [4, 5]
<< [c, d]
e, *g = [1, 2, 3]
<< [e, g]
-> t(x)
  [x].each -> (y)
    << y
  *p, q = [x, 2, 3]
  p.size + q
<< t(1)
h = [1, 2].map -> (z)
  z * 2
*i, j = h
<< [i, j]
-> u1(a)
  a.each -> (x)
    x
  -a.size
-> t2(a)
  a.each -> (x)
    x
  [a.size, 1]
-> t3(a)
  a.each -> (x)
    x
  (a.size + 1)
-> t4(a)
  a.each -> (x)
    x
  :sym
-> t5(a)
  a.each -> (x)
    x
  !a.empty?
-> t6(a)
  a.each -> (x)
    x
  /b/
-> t7(a)
  a.each -> (x)
    x
  .size
-> t8(a)
  b = a.map -> (x)
    x * 2
  .size
  b
-> t9(a)
  a.each -> (x)
    x
  << "p"
-> t11(a)
  x = if a.size > 1
    5
  else
    6
  -x
<< u1([1, 2])
<< t2([1, 2])
<< t3([1, 2])
<< t4([1, 2])
<< t5([1, 2])
<< t6([1, 2])
<< t7([1, 2])
<< t8([1, 2])
t9([1, 2])
<< t11([1, 2])
