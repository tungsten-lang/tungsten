# A use inside an `elsif` arm, a hash literal, an interpolation or a `with`
# range counts like any other use: the object, closure or range is still made,
# and a `return`, `raise` or `break` there still leaves the body.
+ Pt
  -> new(@x, @y) ro
+ A
  -> go
    "A"
+ B
  -> go
    "B"

-> object_hash_f
  p = Pt.new(1, 2)
  h = {"a" => p}
  << p.x
  << h["a"].y
object_hash_f()

-> object_interp_f
  p = Pt.new(1, 2)
  << "[p.x] [p.y]"
object_interp_f()

-> object_elsif_f(k)
  p = Pt.new(1, 2)
  if k == 1
    << p.x
  elsif k == 2
    << p.y
    q = p
    << q.x
object_elsif_f(2)

-> object_with_f
  p = Pt.new(1, 3)
  with i in p.x..p.y
    << i
object_with_f()

-> closure_elsif_f(k)
  g = -> (v) v * 2
  << [1, 2].map(g).join(",")
  if k == 1
    << "no"
  elsif g.call(4) == 8
    << "eight"
closure_elsif_f(2)

-> closure_hash_f
  g = -> (v) v * 3
  h = {"f" => g}
  << [1, 2].map(g).join(",")
  << h["f"].call(5)
closure_hash_f()

-> closure_interp_f
  g = -> (v) v * 3
  << [1, 2].map(g).join(",")
  << "[g.call(2)] x"
closure_interp_f()

fs7 = []
-> closure_hash_each_g(fs)
  [1, 2, 3].each -> (i)
    fs.push({"f" => -> (x) x * i})
closure_hash_each_g(fs7)
<< fs7[0]["f"].call(10)
<< fs7[2]["f"].call(10)

-> closure_elsif_each_g(fs)
  [1, 2, 3].each -> (i)
    if i == 9
      fs.push(nil)
    elsif i > 0
      fs.push(-> (x) x * i)
fs8 = []
closure_elsif_each_g(fs8)
<< fs8[0].call(10)
<< fs8[2].call(10)

-> range_hash_f(n)
  r = 1..n
  t = 0
  r.each -> (i)
    t += i
  h = {"r" => r}
  << "[r] [t]"
  << h["r"].size
range_hash_f(4)

-> range_elsif_f(n)
  r = 1..n
  t = 0
  r.each -> (i)
    t += i
  if n == 0
    << "zero"
  elsif r.size == 4
    << "four"
  << t
range_elsif_f(4)

-> range_bound_elsif_f(n, k)
  m = n
  r = 1..m
  if k == 1
    m = 1
  elsif k == 2
    m = 2
  t = 0
  r.each -> (i)
    t += i
  << t
range_bound_elsif_f(4, 2)

-> break_elsif_each_g(xs)
  xs.each -> (i)
    if i == 9
      << "nine"
    elsif i == 2
      break
    << i
  << "end"
break_elsif_each_g([1, 2, 3])

-> break_elsif_range_g(n)
  (1..n).each -> (i)
    if i == 9
      << "nine"
    elsif i == 2
      break
    << i
  << "end"
break_elsif_range_g(3)

-> rescue_elsif_f(k)
  begin
    if k == 1
      x = 1
    elsif k == 2
      raise "two"
    "none"
  rescue e
    "caught [e]"
<< rescue_elsif_f(1)
<< rescue_elsif_f(2)

-> rescue_elsif_cond_bad(k)
  raise "bad [k]"
-> rescue_elsif_cond_f(k)
  begin
    if k == 1
      1
    elsif rescue_elsif_cond_bad(k)
      2
  rescue e
    << "caught [e]"
rescue_elsif_cond_f(1)
rescue_elsif_cond_f(2)

-> rescue_interp_f(k)
  begin
    r = "abc" + k.to_s + " long enough for the heap"
    raise "stop"
  rescue e
    << "x [r]"
rescue_interp_f(3)

-> return_elsif_f(k)
  if k == 1
    return 1
  elsif k == 2
    return "two"
  3
<< return_elsif_f(1)
<< return_elsif_f(2)
<< return_elsif_f(3) + 1
<< return_elsif_f(2) + "!"

-> return_elsif_nil_f(k)
  if k == 1
    return 1
  elsif k == 2
    return nil
  3
found = return_elsif_nil_f(2)
<< found == nil
<< return_elsif_nil_f(3) * 2

-> return_elsif_float_f(k) (i64)
  if k == 1
    return 1
  elsif k == 2
    return 2.5
  3
<< return_elsif_float_f(2)
<< return_elsif_float_f(3)

-> hash_block_return_f(xs)
  xs.each -> (x)
    if x == 9
      0
    elsif x == 2
      return "two"
  5
<< hash_block_return_f([1, 2])
<< hash_block_return_f([1])

-> class_elsif_f(k)
  o = A.new
  if k == 1
    o = A.new
  elsif k == 2
    o = B.new
  o.go
<< class_elsif_f(1)
<< class_elsif_f(2)

-> class_ret_elsif_mk(k)
  if k == 1
    return A.new
  elsif k == 2
    return B.new
  A.new
<< class_ret_elsif_mk(1).go
<< class_ret_elsif_mk(2).go

-> loop_break_elsif_class_f(k)
  o = A.new
  i = 0
  while i < 3
    if k == 9
      i += 0
    elsif i == 1
      o = B.new
      break
    i += 1
  o.go
<< loop_break_elsif_class_f(1)

-> alias_elsif_g(a, b, k) (i64[] i64[] i64)
  if k == 0
    b[0] = 1
  elsif k == 1
    b = a
  b[0] = 7
  a[0]
left = i64[2]
right = i64[2]
left[0] = 3
<< alias_elsif_g(left, right, 1)
