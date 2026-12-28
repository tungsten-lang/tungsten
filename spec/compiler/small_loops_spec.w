# Small loops with a constant number of turns (lowering/small_loops.w).
# --release builds write them out. scripts/test-small-loops.sh builds this
# file that way and expects no loop to be left in the functions between the
# two marks. The expected values were computed separately, in Python.

$failures = 0

-> check(label, got, want)
  if got.to_s() != want.to_s()
    << "FAIL [label]: got [got], want [want]"
    $failures = $failures + 1
  nil

# --- loops begin ---

-> counted(a) (i64[]) i64
  i = 0 ## i64
  while i < 5
    a[i] = i * 10 + a[i]
    i += 1
  i

-> up_to_and_with(a) (i64[]) i64
  s = 0
  i = 1
  while i <= 4
    s += a[i]
    i = i + 1
  s * 100 + i

-> by_three(a) (i64[]) i64
  s = 0
  i = 0 ## i32
  while i < 8
    s = s * 10 + a[i]
    i += 3
  s

-> no_turn(a) (i64[]) i64
  i = 6
  j = 0
  while j < 1
    while i < 3
      a[i] = 0
      i += 1
    a[j] = i
    j += 1
  a[0]

# The inner loop starts at a value that depends on the outer counter.
-> pairs(x) (i64[]) i64
  s = 0
  i = 0
  while i < 4
    j = i + 1
    while j < 4
      s = s * 3 + x[i] * x[j]
      j += 1
    i += 1
  s

-> matrix(a, b, c) (f64[] f64[] f64[]) i64
  i = 0
  while i < 3
    j = 0
    while j < 3
      s = ~0.0
      k = 0
      while k < 3
        s += a[i * 3 + k] * b[k * 3 + j]
        k += 1
      c[i * 3 + j] = s
      j += 1
    i += 1
  0

# The counter is read by more than indices, in either branch and in a call.
-> read_elsewhere(a) (i64[]) i64
  s = 0
  i = 0
  while i < 6
    if a[i] % 2 == 0
      s += i * a[i]
    elsif i > 3
      s -= i
    else
      s += twice(i)
    i += 1
  s

# The turns run in order: each reads what the one before wrote.
-> chained(a) (i64[]) i64
  i = 0
  while i < 6
    a[i + 1] = a[i] + a[i + 1]
    i += 1
  a[6]

# The same counter again, first with another start.
-> twice_over(a) (i64[]) i64
  s = 0
  i = 2
  while i < 5
    s += a[i]
    i += 1
  i = 0
  while i < 2
    s = s * 7 + a[i]
    i += 1
  s

-> plain_array(items)
  out = ""
  i = 0
  while i < 3
    out += "[i]:[items[i]] "
    i += 1
  out

# --- loops end ---

-> twice(n)
  n * 2

-> ints(list)
  a = i64[list.size]
  i = 0
  while i < list.size
    a[i] = list[i]
    i += 1
  a

-> floats(list)
  a = f64[list.size]
  i = 0
  while i < list.size
    a[i] = list[i].to_f
    i += 1
  a

-> joined(a)
  out = []
  a.each -> (v) out.push(v.to_s)
  out.join(" ")

a = ints([1, 2, 3, 4, 5, 6])
check("counter after the loop", counted(a), 5)
check("counted", joined(a), "1 12 23 34 45 6")
check("up to and with", up_to_and_with(ints([9, 1, 2, 3, 4, 9])), 1005)
check("steps of three", by_three(ints([1, 0, 0, 2, 0, 0, 3, 0])), 123)
check("no turn", no_turn(ints([1, 2, 3, 4, 5, 6, 7])), 6)
check("triangular nest", pairs(ints([1, 2, 3, 4])), 927)
c = f64[9]
matrix(floats([1, 2, 3, 4, 5, 6, 7, 8, 9]), floats([9, 8, 7, 6, 5, 4, 3, 2, 1]), c)
check("matrix", joined(c.map -> (v) v.to_i), "30 24 18 84 69 54 138 114 90")
check("counter read elsewhere", read_elsewhere(ints([3, 4, 5, 6, 7, 8])), 62)
check("turns in order", chained(ints([1, 2, 3, 4, 5, 6, 7])), 28)
check("same counter again", twice_over(ints([1, 2, 3, 4, 5])), 597)
check("objects", plain_array(["a", nil, 2.5]), "0:a 1: 2:2.5 ")

if $failures > 0
  exit(1)
<< "small loops ok"
