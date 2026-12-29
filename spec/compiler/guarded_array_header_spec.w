# Variable trip counts and an inner loop with a data-dependent stride.
# The array may have a nonzero start. Its header is stable across element
# stores, and the original count must reach the exit on zero trips.
-> count_and_mark(tab, n) (u8[] i64) i64
  i = 2 ## i64
  count = 0 ## i64
  while i < n
    if tab[i] == 0
      count += 1
      j = i * i
      while j < n
        tab[j] = 1
        j += i
    i += 1
  count

-> check_guard(n) (i64)
  a = u8[n + 1]
  a[0] = 99
  a.shift()
  expected = 0 ## i64
  i = 2 ## i64
  while i < n
    j = 2 ## i64
    while j * j <= i && i % j != 0
      j += 1
    if j * j > i
      expected += 1
    i += 1
  result = count_and_mark(a, n)
  raise "first element" if n > 0 && a[0] != 0
  raise "bad count" if result != expected
  raise "bad second count" if count_and_mark(a, n) != expected

# Do not rely on a particular representation of shift. If the start
# were ignored, index 3 would see the mark for index 4 on the second run.
check_guard(0)
check_guard(1)
check_guard(2)
check_guard(3)
check_guard(5)
check_guard(49)
check_guard(1000)
<< "PASS guarded array header loads"
