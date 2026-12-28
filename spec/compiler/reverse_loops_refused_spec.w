# Swap loops that lowering/reverse_loops.w has to leave alone, each for one
# reason. scripts/test-reverse-loops.sh builds this file with --release and
# expects no rewritten loop; the results have to hold in every build.

$failures = 0

-> check(label, got, want)
  same = got.size == want.size
  i = 0
  while same && i < want.size
    same = got[i] == want[i]
    i += 1
  if same
    << "PASS [label]"
  else
    << "FAIL [label]: got [got], want [want]"
    $failures = $failures + 1

# Two blocks changing places: both ends move the same way.
-> exchange(a, i, j, n) (i64[] i64 i64 i64) i64
  while i < n
    t = a[i] ## i64
    a[i] = a[j]
    a[j] = t
    i += 1
    j += 1
  0

# One element travels to the end.
-> bubble(a, n) (i64[] i64) i64
  i = 0 ## i64
  while i < n - 1
    t = a[i] ## i64
    a[i] = a[i + 1]
    a[i + 1] = t
    i += 1
  0

# One end stays.
-> pinned(a, hi) (i64[] i64) i64
  lo = 0 ## i64
  while lo < hi
    t = a[lo] ## i64
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
  0

# Every other element.
-> stride(a, lo, hi) (i64[] i64 i64) i64
  while lo < hi
    t = a[lo] ## i64
    a[lo] = a[hi]
    a[hi] = t
    lo += 2
    hi -= 2
  0

# The index moves by two.
-> pairs(a, n) (i64[] i64) i64
  i = 0 ## i64
  while i < n / 2
    t = a[2 * i] ## i64
    a[2 * i] = a[2 * (n - 1 - i)]
    a[2 * (n - 1 - i)] = t
    i += 1
  0

# Between two arrays.
-> across(a, b, n) (i64[] i64[] i64) i64
  i = 0 ## i64
  while i < n
    t = a[i] ## i64
    a[i] = b[n - 1 - i]
    b[n - 1 - i] = t
    i += 1
  0

# Not a swap: the second store repeats the first.
-> fold(a, lo, hi) (i64[] i64 i64) i64
  while lo < hi
    t = a[lo] ## i64
    a[lo] = a[hi]
    a[hi] = a[lo]
    lo += 1
    hi -= 1
  0

# Not a swap: the element changes on the way.
-> negate(a, lo, hi) (i64[] i64 i64) i64
  while lo < hi
    t = a[lo] ## i64
    a[lo] = 0 - a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  0

# The temporary is narrower than the elements.
-> narrow(a, lo, hi) (i64[] i64 i64) i64
  while lo < hi
    t = a[lo] ## i32
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  0

# Something else happens in the loop.
-> counting(a, lo, hi) (i64[] i64 i64) i64
  moved = 0 ## i64
  while lo < hi
    t = a[lo] ## i64
    a[lo] = a[hi]
    a[hi] = t
    moved += t
    lo += 1
    hi -= 1
  moved

-> note(a) (i64[]) i64
  a[4] = a[4] + 1
  0

-> calling(a, lo, hi) (i64[] i64 i64) i64
  while lo < hi
    t = a[lo] ## i64
    a[lo] = a[hi]
    a[hi] = t
    note(a)
    lo += 1
    hi -= 1
  0

# Stops at a zero.
-> until_zero(a, lo, hi) (i64[] i64 i64) i64
  while lo < hi
    break if a[lo] == 0
    t = a[lo] ## i64
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  0

# The elements decide how long it runs.
-> while_smaller(a, lo, hi) (i64[] i64 i64) i64
  while a[lo] < a[hi]
    t = a[lo] ## i64
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  0

# The counters do not have to meet.
-> until_equal(a, lo, hi) (i64[] i64 i64) i64
  while lo != hi
    t = a[lo] ## i64
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  0

# Counters that are not raw integers.
-> boxed_counters(a, lo, hi)
  while lo < hi
    t = a[lo]
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  0

# Any object can be an element.
-> objects(a, lo, hi) (Array i64 i64) i64
  while lo < hi
    t = a[lo]
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  0

# A block shares a counter.
-> captured(a, hi) (i64[] i64) i64
  lo = 0 ## i64
  at = ->(more) lo + more
  while lo < hi
    t = a[lo] ## i64
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  at.call(0)

# Counters that would promote.
-> promoted(a, n) (i64[] i64) i64
  Math.promote ->
    lo = 0 ## i64
    hi = n - 1 ## i64
    while lo < hi
      t = a[lo] ## i64
      a[lo] = a[hi]
      a[hi] = t
      lo += 1
      hi -= 1
  0

-> digits(n)
  a = i64[n]
  i = 0
  while i < n
    a[i] = i
    i += 1
  a

a = digits(8)
exchange(a, 0, 4, 4)
check("blocks changing places", a, [4, 5, 6, 7, 0, 1, 2, 3])
a = digits(8)
exchange(a, 0, 2, 6)
check("overlapping blocks", a, [2, 3, 4, 5, 6, 7, 0, 1])
a = digits(6)
bubble(a, 6)
check("neighbours", a, [1, 2, 3, 4, 5, 0])
a = digits(5)
pinned(a, 4)
check("one end stays", a, [4, 0, 1, 2, 3])
a = digits(8)
stride(a, 0, 7)
check("steps of two", a, [7, 1, 5, 3, 4, 2, 6, 0])
a = digits(9)
pairs(a, 5)
check("index times two", a, [8, 1, 6, 3, 4, 5, 2, 7, 0])
a = digits(5)
b = digits(5)
across(a, b, 5)
check("two arrays, first", a, [4, 3, 2, 1, 0])
check("two arrays, second", b, [4, 3, 2, 1, 0])
a = digits(5)
fold(a, 0, 4)
check("copy instead of swap", a, [4, 3, 2, 3, 4])
a = digits(5)
negate(a, 0, 4)
check("changed on the way", a, [-4, -3, 2, 1, 0])
a = digits(5)
narrow(a, 0, 4)
check("narrow temporary", a, [4, 3, 2, 1, 0])
a = digits(5)
check("a sum in the loop", [counting(a, 0, 4)], [1])
check("a sum in the loop, elements", a, [4, 3, 2, 1, 0])
a = digits(6)
calling(a, 0, 5)
check("a call in the loop", a, [5, 5, 3, 2, 3, 0])
a = digits(6)
a[2] = 0
a[0] = 9
until_zero(a, 0, 5)
check("an early exit", a, [5, 4, 0, 3, 1, 9])
a = digits(4)
a[1] = 9
while_smaller(a, 0, 3)
check("elements in the condition", a, [3, 9, 2, 0])
a = digits(5)
until_equal(a, 0, 4)
check("not equal", a, [4, 3, 2, 1, 0])
a = digits(5)
boxed_counters(a, 0, 4)
check("boxed counters", a, [4, 3, 2, 1, 0])
b = ["a", nil, 3, "d"]
objects(b, 0, 3)
check("objects", b, ["d", 3, nil, "a"])
a = digits(5)
check("counter shared with a block", [captured(a, 4)], [2])
check("counter shared with a block, elements", a, [4, 3, 2, 1, 0])
a = digits(5)
promoted(a, 5)
check("promoting integers", a, [4, 3, 2, 1, 0])

# The top level, where locals are visible to other functions.
a = digits(5)
lo = 0 ## i64
hi = 4 ## i64
while lo < hi
  t = a[lo] ## i64
  a[lo] = a[hi]
  a[hi] = t
  lo += 1
  hi -= 1
check("top level", a, [4, 3, 2, 1, 0])

if $failures > 0
  exit(1)
