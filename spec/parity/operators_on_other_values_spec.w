# An operator on values that are no numbers raises a TypeError that names them.
# `5 - nil` was 5, `5 * [1, 2]` and `-"5"` were 0.
+ Point
  -> new(@x)
+ Vec
  ro :x
  -> new(@x)
  -> -(o) :sub
  -> *(o) :mul
  -> /(o) :div
  -> %(o) :mod
  -> >>(o) :shr
  -> <<(o) :shl
  -> -@ :neg
-> id(x)
  x
-> try(name, f)
  begin
    << "[name] [f.call(0)]"
  rescue e
    << "[name] [e]"
lm = -> (q) q
re = /b/
values = [7, 2 ** 70, ~2.5, 1.5, 3/4, nil, true, "ab", :ab, [1, 2], {a: 1}, (1..9), re, lm, Point.new(1), Point]
names = ["Int", "BigInt", "Float", "Decimal", "Rational", "Nil", "Boolean", "String", "Symbol", "Array", "Hash", "Range", "Regex", "Closure", "Point", "Class"]
i = 0
while i < values.size
  j = 0
  while j < values.size
    a = values[i]
    b = values[j]
    if i > 4 || j > 4
      label = "[names[i]] [names[j]]"
      try("[label] -", -> (q) a - b)
      try("[label] *", -> (q) type(a * b))
      try("[label] /", -> (q) type(a / b))
      try("[label] %", -> (q) type(a % b)) if i != 7
      try("[label] >>", -> (q) a >> b)
    j += 1
  v = values[i]
  try("-[names[i]]", -> (q) -v)
  i += 1
# What does have a meaning keeps it.
v = id(Vec.new(1))
<< [v - 1, v * 2, v / 3, v % 4, v >> 5, v << 6, -v]
r = id(1..9)
<< r / 2
<< r / 20
<< id(5...6) / 1
<< id(U+0061) * 3
<< id("ab") * 2
<< id(:ab) * 2
<< id([1, 2]) * 3
<< id([1, 2]) - 1
<< -5.to_s.size
