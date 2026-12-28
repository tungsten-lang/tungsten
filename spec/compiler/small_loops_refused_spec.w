# Loops that lowering/small_loops.w must leave as they are, or change only in
# part: every one would compute something else, or could, if it were written
# out. scripts/test-small-loops.sh builds this file with --release and expects
# as many loops as with the transformation turned off.

$failures = 0
$limit = 3

-> check(label, got, want)
  if got.to_s() != want.to_s()
    << "FAIL [label]: got [got], want [want]"
    $failures = $failures + 1
  nil

# --- loops begin ---

-> leaves_early(a, stop) (i64[] i64) i64
  s = 0
  i = 0
  while i < 5
    break if a[i] == stop
    s += a[i]
    i += 1
  s * 10 + i

-> skips(a) (i64[]) i64
  s = 0
  i = 0
  while i < 5
    if a[i] == 3
      i += 1
      next
    s += a[i]
    i += 1
  s

# The body moves the counter as well.
-> jumps(a) (i64[]) i64
  s = 0
  i = 0
  while i < 6
    s = s * 10 + a[i]
    i += 2 if a[i] == 1
    i += 1
  s

# The counter does not move last.
-> moves_first(a) (i64[]) i64
  s = 0
  i = 0
  while i < 4
    i += 1
    s = s * 10 + a[i]
  s

# Where the counter starts is not known.
-> starts_anywhere(a, i) (i64[] i64) i64
  s = 0
  while i < 4
    s = s * 10 + a[i]
    i += 1
  s

-> starts_either_way(a, late) (i64[] bool) i64
  s = 0
  i = 0
  if late
    i = 2
  while i < 4
    s = s * 10 + a[i]
    i += 1
  s

# The bound can change.
-> moving_bound(a) (i64[]) i64
  s = 0
  n = 2
  i = 0
  while i < n
    s = s * 10 + a[i]
    n = 4 if a[i] == 2
    i += 1
  s

-> global_bound(a) (i64[]) i64
  s = 0
  i = 0
  while i < $limit
    $limit = 5
    s = s * 10 + a[i]
    i += 1
  s

-> too_many_turns(a) (i64[]) i64
  s = 0
  i = 0
  while i < 9
    s += a[i % 6]
    i += 1
  s

# A block shares the counter: it has to see every value, and may change it.
-> seen_by_a_block(a) (i64[]) i64
  s = 0
  i = 0
  while i < 6
    s = s * 10 + a[i]
    if a[i] == 2
      [1].each -> (n) i += n
    i += 1
  s

# k is a local of the method, so the blocks share one k.
-> blocks_of_a_turn(a) (i64[])
  made = []
  i = 0
  while i < 3
    k = a[i]
    made.push(-> (n) k * n)
    i += 1
  made.map -> (b) b.call(10)

-> float_counter(a) (i64[]) i64
  s = 0
  i = ~0.0 ## f64
  while i < 3
    s = s * 10 + a[i.to_i]
    i += 1
  s

-> rescued(a) (i64[]) i64
  s = 0
  i = 0
  while i < 4
    begin
      raise "odd" if a[i] % 2 == 1
      s = s * 10 + a[i]
    rescue e
      s = s * 10
    i += 1
  s

# --- loops end ---

-> ints(list)
  a = i64[list.size]
  i = 0
  while i < list.size
    a[i] = list[i]
    i += 1
  a

a = ints([1, 2, 3, 4, 5, 6])
check("break", leaves_early(a, 4), 63)
check("break never taken", leaves_early(a, 9), 155)
check("next", skips(a), 12)
check("counter moved twice", jumps(a), 1456)
check("counter moved first", moves_first(a), 2345)
check("start is a parameter", starts_anywhere(a, 1), 234)
check("start after an if, taken", starts_either_way(a, true), 34)
check("start after an if", starts_either_way(a, false), 1234)
check("moving bound", moving_bound(a), 1234)
check("global bound", global_bound(a), 12345)
check("nine turns", too_many_turns(a), 27)
check("counter shared with a block", seen_by_a_block(a), 12456)
check("blocks made in the turns", blocks_of_a_turn(a), [30, 30, 30])
check("float counter", float_counter(a), 123)
check("rescue", rescued(a), 204)

# The top level, where a function could see the locals of the program.
i = 0
s = 0
while i < 4
  s = s * 10 + a[i]
  i += 1
check("top level", s, 1234)

if $failures > 0
  exit(1)
<< "small loops refused ok"
