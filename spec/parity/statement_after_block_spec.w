# The end of a block swallows the newline after it. A next line that starts like
# the rest of an expression is a statement of its own all the same.

-> while_minus(n)
  while n > 7
    n -= 1
  -n
-> while_array(n)
  while n > 7
    n -= 1
  [n, 1]
-> while_index(n)
  while n > 7
    n -= 1
  [n]
-> until_minus(n)
  until n > 9
    n += 1
  -n
-> until_array(n)
  until n > 9
    n += 1
  [n, 1]
-> until_index(n)
  until n > 9
    n += 1
  [n]
-> loop_minus(n)
  loop
    n += 1
    break if n > 9
  -n
-> loop_array(n)
  loop
    n += 1
    break if n > 9
  [n, 1]
-> loop_index(n)
  loop
    n += 1
    break if n > 9
  [n]
-> if_minus(n)
  if n > 1
    n += 1
  -n
-> if_array(n)
  if n > 1
    n += 1
  [n, 1]
-> if_index(n)
  if n > 1
    n += 1
  [n]
-> if_else_minus(n)
  if n > 9
    n += 1
  else
    n += 2
  -n
-> if_else_array(n)
  if n > 9
    n += 1
  else
    n += 2
  [n, 1]
-> if_else_index(n)
  if n > 9
    n += 1
  else
    n += 2
  [n]
-> unless_minus(n)
  unless n > 9
    n += 1
  -n
-> unless_array(n)
  unless n > 9
    n += 1
  [n, 1]
-> unless_index(n)
  unless n > 9
    n += 1
  [n]
-> rescue_minus(n)
  begin
    n += 1
  rescue e
    n = 0
  -n
-> rescue_array(n)
  begin
    n += 1
  rescue e
    n = 0
  [n, 1]
-> rescue_index(n)
  begin
    n += 1
  rescue e
    n = 0
  [n]
-> ensure_minus(n)
  begin
    n += 1
  ensure
    n += 1
  -n
-> ensure_array(n)
  begin
    n += 1
  ensure
    n += 1
  [n, 1]
-> ensure_index(n)
  begin
    n += 1
  ensure
    n += 1
  [n]
-> case_minus(n)
  case
  when n > 3
    n += 1
  -n
-> case_array(n)
  case
  when n > 3
    n += 1
  [n, 1]
-> case_index(n)
  case
  when n > 3
    n += 1
  [n]
-> with_minus(n)
  with i in 0...n
    i
  -n
-> with_array(n)
  with i in 0...n
    i
  [n, 1]
-> with_index(n)
  with i in 0...n
    i
  [n]
-> parallel_with_minus(n)
  parallel with i in 0...n
    i
  -n
-> parallel_with_array(n)
  parallel with i in 0...n
    i
  [n, 1]
-> parallel_with_index(n)
  parallel with i in 0...n
    i
  [n]
-> each_minus(n)
  [1, 2].each -> (k)
    n += k
  -n
-> each_array(n)
  [1, 2].each -> (k)
    n += k
  [n, 1]
-> each_index(n)
  [1, 2].each -> (k)
    n += k
  [n]
-> times_minus(n)
  2.times ->
    n += 1
  -n
-> times_array(n)
  2.times ->
    n += 1
  [n, 1]
-> times_index(n)
  2.times ->
    n += 1
  [n]
-> assigned_if_minus(n)
  z = if n > 1
    3
  else
    4
  -n
-> assigned_if_array(n)
  z = if n > 1
    3
  else
    4
  [n, 1]
-> assigned_if_index(n)
  z = if n > 1
    3
  else
    4
  [n]

<< "while [while_minus(7)] [while_array(7)] [while_index(7)]"
<< "until [until_minus(7)] [until_array(7)] [until_index(7)]"
<< "loop [loop_minus(7)] [loop_array(7)] [loop_index(7)]"
<< "if [if_minus(7)] [if_array(7)] [if_index(7)]"
<< "if_else [if_else_minus(7)] [if_else_array(7)] [if_else_index(7)]"
<< "unless [unless_minus(7)] [unless_array(7)] [unless_index(7)]"
<< "rescue [rescue_minus(7)] [rescue_array(7)] [rescue_index(7)]"
<< "ensure [ensure_minus(7)] [ensure_array(7)] [ensure_index(7)]"
<< "case [case_minus(7)] [case_array(7)] [case_index(7)]"
<< "with [with_minus(7)] [with_array(7)] [with_index(7)]"
<< "parallel_with [parallel_with_minus(7)] [parallel_with_array(7)] [parallel_with_index(7)]"
<< "each [each_minus(7)] [each_array(7)] [each_index(7)]"
<< "times [times_minus(7)] [times_array(7)] [times_index(7)]"
<< "assigned_if [assigned_if_minus(7)] [assigned_if_array(7)] [assigned_if_index(7)]"

# What cannot begin a statement goes on with the value.
-> goes_on(n)
  if n > 1
    n + 1
  .to_s
-> doubled(n)
  if n > 1
    n + 1
  * 2
<< "goes on [goes_on(7)] [doubled(7)]"
-> swapped(c)
  a, b = 1, 2
  a, b = b, a if c
  [a, b]
<< "swapped [swapped(true)] [swapped(false)]"
