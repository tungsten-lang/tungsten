# Loops that reverse a range of a typed array (lowering/reverse_loops.w).
# Each is checked against the same swaps made by one call per turn, which the
# transformation leaves alone. It works only in --release builds:
# scripts/test-reverse-loops.sh builds this file that way and expects one
# rewritten loop per function between the two marks.

$failures = 0

-> check(label, got, want)
  n = want.size
  i = 0
  while i < n
    if got[i] != want[i]
      << "FAIL [label] at [i]: got [got[i]], want [want[i]]"
      $failures = $failures + 1
      return nil
    i += 1
  nil

# --- loops begin ---

-> ends(a, lo, hi) (i64[] i64 i64) i64
  while lo < hi
    t = a[lo] ## i64
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  0

# The other way round in every respect, and the counters are read later.
-> ends_turned(a, lo, hi) (i64[] i64 i64) i64
  while hi > lo
    t = a[hi]
    a[hi] = a[lo]
    a[lo] = t
    hi = hi - 1
    lo = lo + 1
  lo * 1000 + hi

# The textbook form. No hint on the temporary.
-> mirrored(a) (i64[]) i64
  i = 0 ## i64
  while i < a.size / 2
    t = a[i]
    a[i] = a[a.size - 1 - i]
    a[a.size - 1 - i] = t
    i += 1
  i

# Up to and including the middle: an odd length swaps it with itself. The
# temporary is read later.
-> mirrored_through(a, c) (i64[] i64) i64
  t = -5 ## i64
  i = 0 ## i64
  while i <= c >> 1
    t = a[i]
    a[i] = a[c - i]
    a[c - i] = t
    i += 1
  t * 100 + i

# Any number of turns. Fewer than half leave the middle alone, more than half
# swap back: the source loop has to do those.
-> turns(a, c, m) (i64[] i64 i64) i64
  i = 0 ## i64
  while i < m
    t = a[i] ## i64
    a[i] = a[c - i]
    a[c - i] = t
    i += 1
  i

# A window, with the counter counting down.
-> window(a, start, count) (i64[] i64 i64) i64
  k = count / 2 ## i64
  while k > 0
    t = a[start + k - 1] ## i64
    a[start + k - 1] = a[start + count - k]
    a[start + count - k] = t
    k -= 1
  k

-> bytes(a, lo, hi) (u8[] i64 i64) i64
  while lo < hi
    t = a[lo] ## u8
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  0

-> shorts(a, lo, hi) (i16[] i64 i64) i64
  while lo < hi
    t = a[lo]
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  0

-> words(a, lo, hi) (u32[] i64 i64) i64
  while lo < hi
    t = a[lo] ## i64
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  0

-> singles(a, n) (f32[] i64) i64
  i = 0 ## i64
  while i < n / 2
    t = a[i] ## f32
    a[i] = a[n - 1 - i]
    a[n - 1 - i] = t
    i += 1
  0

-> doubles(a, n) (f64[] i64) i64
  i = 0 ## i64
  while i < n / 2
    t = a[i] ## f64
    a[i] = a[n - 1 - i]
    a[n - 1 - i] = t
    i += 1
  0

# --- loops end ---

-> swap(a, i, j)
  t = a[i]
  a[i] = a[j]
  a[j] = t

-> swaps(a, i, j, count)
  k = 0
  while k < count
    swap(a, i + k, j - k)
    k += 1
  a

-> filled(a)
  i = 0
  n = a.size
  while i < n
    a[i] = (i * 37 + 11) % 125
    i += 1
  a

-> wide(n)
  a = i64[n]
  i = 0
  while i < n
    a[i] = i * 4611686018427 - 281474976710656
    i += 1
  a

-> run(n) (i64)
  half = n / 2
  a = wide(n)
  ends(a, 0, n - 1)
  want = swaps(wide(n), 0, n - 1, half)
  check("ends [n]", a, want)
  a = wide(n)
  met = ends_turned(a, 0, n - 1)
  check("ends, turned [n]", a, want)
  check("counters after [n]", [met], [half * 1000 + n - 1 - half])
  a = wide(n)
  met = mirrored(a)
  check("mirrored [n]", a, want)
  check("counter after [n]", [met], [half])
  if n > 0
    a = filled(i64[n])
    met = mirrored_through(a, n - 1)
    want = swaps(filled(i64[n]), 0, n - 1, (n - 1) / 2 + 1)
    check("through the middle [n]", a, want)
    check("temporary after [n]", [met], [filled(i64[n])[(n - 1) / 2] * 100 + (n - 1) / 2 + 1])

  # Every count of turns, from none to a full trip back.
  if n < 20
    m = 0
    while m <= n
      a = wide(n)
      met = turns(a, n - 1, m)
      check("[m] turns on [n]", a, swaps(wide(n), 0, n - 1, m))
      check("counter after [m] turns on [n]", [met], [m])
      m += 1
  else
    [0, 1, half - 9, half - 1, half, half + 1, half + 2, n - 1, n].each -> (m)
      a = wide(n)
      turns(a, n - 1, m)
      check("[m] turns on [n]", a, swaps(wide(n), 0, n - 1, m))

  # Part of an array: the elements around it stay.
  a = wide(n + 7)
  met = window(a, 3, n)
  check("window [n]", a, swaps(wide(n + 7), 3, n + 2, half))
  check("window counter [n]", [met], [0])
  a = wide(n + 7)
  ends(a, 5, n + 4)
  check("ends inside [n]", a, swaps(wide(n + 7), 5, n + 4, half))

  octets = u8[n]
  filled(octets)
  bytes(octets, 0, n - 1)
  check("bytes [n]", octets, swaps(filled(i64[n]), 0, n - 1, half))
  halves = i16[n]
  filled(halves)
  shorts(halves, 0, n - 1)
  check("shorts [n]", halves, swaps(filled(i64[n]), 0, n - 1, half))
  quads = u32[n]
  filled(quads)
  words(quads, 0, n - 1)
  check("words [n]", quads, swaps(filled(i64[n]), 0, n - 1, half))
  x = f32[n]
  y = f64[n]
  want_x = f32[n]
  want_y = f64[n]
  i = 0
  while i < n
    x[i] = i * ~0.5 - ~3.25
    y[i] = i * ~0.1 - ~3.3
    want_x[n - 1 - i] = i * ~0.5 - ~3.25
    want_y[n - 1 - i] = i * ~0.1 - ~3.3
    i += 1
  singles(x, n)
  check("singles [n]", x, want_x)
  doubles(y, n)
  check("doubles [n]", y, want_y)

n = 0
while n <= 17
  run(n)
  n += 1
[22, 23, 24, 25, 26, 31, 32, 33, 39, 40, 41, 42, 57, 64, 100, 257].each -> (n) run(n)

# Ranges that are empty or the wrong way round.
a = wide(9)
ends(a, 5, 5)
ends(a, 6, 2)
ends(a, 0, -1)
turns(a, 8, -3)
turns(a, 8, 0)
check("nothing to swap", a, wide(9))

if $failures > 0
  exit(1)
<< "PASS every length and form"
