# Loops in which lowering/float_params.w must not convert a parameter ahead,
# because the program could tell. scripts/test-float-params.sh builds this
# file with --release and expects as many conversions inside the loops as with
# the transformation turned off.

$failures = 0
$log = ""

-> check(label, got, want)
  if got.to_s() != want.to_s()
    << "FAIL [label]: got [got], want [want]"
    $failures = $failures + 1
  nil

-> note(word)
  $log = $log + word
  ~1.0

# --- loops begin ---

# An element is written before the parameter is needed.
-> after_a_store(a, b, n, k) (f64[] f64[] i64 f64) i64
  i = 0
  while i < n
    b[i] = ~7.0
    a[i] = a[i] * k
    i += 1
  0

# Something is called before.
-> after_a_call(a, n, k) (f64[] i64 f64) i64
  i = 0
  while i < n
    note("x")
    a[i] = a[i] * k
    i += 1
  0

# Only some turns need it.
-> in_a_branch(a, n, k) (f64[] i64 f64) i64
  i = 0
  while i < n
    if a[i] > ~100.0
      a[i] = a[i] * k
    i += 1
  0

-> behind_and(a, n, k) (f64[] i64 f64) i64
  count = 0
  i = 0
  while i < n
    if a[i] > ~100.0 && a[i] < k
      count += 1
    i += 1
  count

-> after_leaving(a, n, k) (f64[] i64 f64) i64
  i = 0
  while i < n
    return i if a[i] < ~3.0
    a[i] = a[i] * k
    i += 1
  0 - 1

# The condition has an effect.
-> asked_twice(a, n, k) (f64[] i64 f64) i64
  i = 0
  while note("c") > ~0.0 && i < n
    a[i] = a[i] * k
    i += 1
  i

# The method sees the error, and the locals it left behind.
-> rescued(a, n, k) (f64[] i64 f64) i64
  t = ~0.0
  i = 0
  begin
    while i < n
      t = a[i] + ~5.0
      a[i] = t * k
      i += 1
  rescue e
    return (t * ~10.0).to_i
  0

# --- loops end ---

# The parameter itself, not its value as a float.
-> as_passed(a, n, k) (f64[] i64 f64)
  seen = []
  i = 0
  while i < n
    a[i] = a[i] * k
    seen.push(k) if i > 7
    i += 1
  seen

# The loop changes it.
-> assigned(a, n, k) (f64[] i64 f64) f64
  i = 0
  while i < n
    a[i] = a[i] * k
    k = k * ~0.5
    i += 1
  k

# Two loops: the second converts again, or not at all.
-> two_loops(a, n, m, k) (f64[] i64 i64 f64) i64
  i = 0
  while i < n
    a[i] = a[i] + k
    i += 1
  i = 0
  while i < m
    a[i] = a[i] * k
    i += 1
  0

-> filled(n)
  a = f64[n]
  i = 0
  while i < n
    a[i] = (i + 1).to_f
    i += 1
  a

-> raises?(work)
  begin
    work.call(0)
    false
  rescue e
    true

a = filled(10)
b = filled(10)
check("store first, raises", raises?(-> (z) after_a_store(a, b, 10, nil)), true)
check("store first", [a[0].to_i, b[0].to_i, b[1].to_i], [1, 7, 2])
check("call first, raises", raises?(-> (z) after_a_call(a, 10, nil)), true)
check("call first", $log, "x")
$log = ""
check("branch never taken", raises?(-> (z) in_a_branch(a, 10, nil)), false)
check("behind and", behind_and(a, 10, nil), 0)
check("after leaving", after_leaving(a, 10, nil), 0)
check("condition with an effect", asked_twice(filled(9), 9, 2), 9)
check("condition with an effect, calls", $log, "cccccccccc")
check("rescued", rescued(a, 10, nil), 60)
check("rescued, no error", rescued(a, 10, 2), 0)
check("as passed", as_passed(filled(10), 10, 3), [3, 3])
a = filled(10)
check("assigned", assigned(a, 10, 1024), 1)
check("assigned, elements", [a[0].to_i, a[1].to_i, a[9].to_i], [1024, 1024, 20])
a = filled(10)
two_loops(a, 10, 10, 2)
check("two loops", [a[0].to_i, a[9].to_i], [6, 24])
check("two loops without a turn", raises?(-> (z) two_loops(a, 0, 0, nil)), false)
check("only the second", raises?(-> (z) two_loops(a, 0, 1, nil)), true)

if $failures > 0
  exit(1)
<< "float parameters refused ok"
