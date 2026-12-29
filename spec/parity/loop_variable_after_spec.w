# A variable that a loop or a `begin` body sets keeps its value behind it,
# also when nothing before the loop mentions it.
+ Named
  -> new(@name) ro
-> mk(n)
  "text number [n] which is long enough"

-> plain_case(k)
  t = 0
  while t < k
    r = mk(t)
    t += 1
  << r

-> read_before_case(k)
  t = 0
  while t < k
    if t > 0
      << prev
    prev = mk(t)
    t += 1
  << prev

-> closure_after_case(k)
  t = 0
  while t < k
    r = mk(t)
    t += 1
  f = -> (z) r + z
  << f.call("!")

-> each_after_case(k)
  t = 0
  while t < k
    r = mk(t)
    t += 1
  [1, 2].each -> (i)
    << "[i] [r]"

-> break_end_case(k)
  t = 0
  while true
    r = mk(t)
    t += 1
    break if t == k
  << r

-> break_mid_case(k)
  t = 0
  while true
    t += 1
    if t == k
      r = mk(t)
      break
  << r

-> break_bare_case(k)
  while true
    r = mk(k)
    break
  << r

-> next_mid_case(k)
  t = 0
  while t < k
    t += 1
    r = mk(t)
    next
  << r

-> next_if_case(k)
  t = 0
  while t < k
    t += 1
    r = mk(t)
    next if t > 1
    << "in"
  << r

-> twice_case(k)
  t = 0
  while t < k
    r = mk(t)
    t += 1
  t = 0
  while t < 2
    << r
    r = mk(t + 50)
    t += 1
  << r

-> push_case(k)
  out = []
  t = 0
  while t < k
    r = mk(t)
    out.push(r)
    t += 1
  << "[r] [out.size] [out[0]] [out[2]]"

-> rescue_case(k)
  t = 0
  begin
    while t < k
      r = mk(t)
      t += 1
      raise "stop" if t == 2
  rescue e
    << "[r] [e]"

-> rescue_plain_case(k)
  begin
    r = mk(k)
    raise "stop"
  rescue e
    << "[r] [e]"

-> after_begin_case(k)
  begin
    r = mk(k)
  rescue e
    << "no"
  << r

-> with_case(k)
  with i in 0...k
    r = mk(i)
  << r

-> with_break_case(k)
  with i in 0...k
    r = mk(i)
    break if i == 1
  << r

-> with_arr_case(k)
  with x in [4, 5]
    r = mk(x)
  << r

-> loop_case(k)
  loop
    r = mk(k)
    k -= 1
    break if k < 1
  << r

-> until_case(k)
  t = 0
  until t >= k
    r = mk(t)
    t += 1
  << r

-> case_case(k)
  t = 0
  while t < k
    case t
    when 0
      r = "zero"
    else
      r = mk(t)
    t += 1
  << r

-> case1_case(k)
  t = 0
  while t < k
    case t
    when 1
      r = mk(t)
    t += 1
  << r

-> cond_assign_case(k)
  t = 0
  while (m = mk(t)) != mk(k)
    t += 1
  << m

-> cond_assign_if_case(k)
  t = 0
  while (m = mk(t)) != mk(k)
    if t == 1
      << "at [m]"
    t += 1
  << m

-> nested_case(k)
  t = 0
  while t < k
    u = 0
    while u < 2
      r = mk(t * 10 + u)
      u += 1
    t += 1
  << r

-> nested_break_case(k)
  t = 0
  while t < k
    u = 0
    while true
      u += 1
      r = mk(t * 10 + u)
      break if u == 2
    t += 1
    << r
  << r

-> multi_case(k)
  t = 0
  while t < k
    a, b = [mk(t), t + 1]
    t += 1
  << "[a] [b]"

-> bool_case(k)
  t = 0
  while t < k
    t += 1
    d = t > 2
  << d

-> float_case(k)
  t = 0
  while t < k
    t += 1
    f = t * ~1.5
  << f

-> int_case(k)
  t = 0
  while t < k
    t += 1
    f = t * 7
  << f

-> typed_case(k)
  t = 0 ## i64
  while t < 3
    t += 1
    f = t * 7 ## i64
  << f

-> array_case(k)
  t = 0
  while t < k
    a = [t, mk(t)]
    t += 1
  << a.join(",")

-> hash_case(k)
  t = 0
  while t < k
    h = {"a" => t, "b" => mk(t)}
    t += 1
  << h["b"]

-> object_case(k)
  t = 0
  while t < k
    o = Named.new(mk(t))
    t += 1
  << o.name

-> big_case(k)
  t = 0
  while t < k
    b = 10 ** (30 + t)
    t += 1
  << b

-> modifier_case(k)
  t = 0
  while t < k
    r = mk(t) if t == 1
    t += 1
  << r

-> alias_case(k)
  t = 0
  while t < k
    r = mk(t)
    s = r
    t += 1
  << s
  << r

-> ret_val_case(k)
  t = 0
  while t < k
    r = mk(t)
    t += 1
  x = r
  << x + "!" + r

-> compound_case(k)
  t = 0
  while t < k
    r = mk(t)
    t += 1
  r += "!"
  << r

-> ensure_case(k)
  t = 0
  while t < k
    begin
      r = mk(t)
    ensure
      t += 1
  << r

-> to_i_case(k)
  t = 0
  while t < k
    n = ("12345678901234567890" + t.to_s).to_i
    t += 1
  << n

-> block_in_loop_case(k)
  t = 0
  while t < k
    r = mk(t)
    [1].each -> (q)
      << r + q.to_s
    t += 1
  << r

plain_case(3)
read_before_case(3)
closure_after_case(3)
each_after_case(3)
break_end_case(3)
break_mid_case(3)
break_bare_case(3)
next_mid_case(3)
next_if_case(3)
twice_case(3)
push_case(3)
rescue_case(3)
rescue_plain_case(3)
after_begin_case(3)
with_case(3)
with_break_case(3)
with_arr_case(3)
loop_case(3)
until_case(3)
case_case(3)
case1_case(3)
cond_assign_case(3)
cond_assign_if_case(3)
nested_case(3)
nested_break_case(3)
multi_case(3)
bool_case(3)
float_case(3)
int_case(3)
typed_case(3)
array_case(3)
hash_case(3)
object_case(3)
big_case(3)
modifier_case(3)
alias_case(3)
ret_val_case(3)
compound_case(3)
ensure_case(3)
to_i_case(3)
block_in_loop_case(3)

t = 0
while t < 3
  last = mk(t)
  t += 1
<< last
