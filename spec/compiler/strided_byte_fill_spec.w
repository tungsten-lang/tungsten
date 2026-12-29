# The next match must be read after any writes by the previous hit.
# In particular, a single probe may originally contain several zeroes.
-> count_primes(limit) (i64)
  flags = u8[limit]
  count = 0 ## i64
  i = 2 ## i64
  while i < limit
    if flags[i] == 0
      count += 1
      j = i * i
      while j < limit
        flags[j] = 1
        j += i
    i += 1
  count

raise "no candidates" if count_primes(2) != 0
raise "short sieve" if count_primes(17) != 6
raise "cross a window" if count_primes(19) != 7
raise "composite revisited" if count_primes(1000) != 168

-> scan_bytes(data, first, limit) (u8[] i64 i64)
  i = first ## i64
  sum = 0 ## i64
  while i < limit
    if data[i] == 255
      sum += i + 1
      if i + 1 < limit
        data[i + 1] = 254
    i += 1
  [sum, i]

-> set_bytes(data, first, limit, step) (u8[] i64 i64 i64)
  i = first ## i64
  while i < limit
    data[i] = 255
    i += step
  i

-> other_arms(data, limit) (u8[] i64)
  i = 0 ## i64
  score = 0 ## i64
  while i < limit
    if data[i] == 255
      score += 10
    elsif data[i] == 254
      score += 1
    i += 1
  score

# Exercise every possible lane of both words, a final partial read,
# a nonzero view start, and false matches caused by a borrow into 01.
i = 0
while i < 34
  buf = u8[43]
  view = buf.slice_view(3, 37)
  raise "no hit [i]" if scan_bytes(view, 0, i) != [0, i]
  view[i] = 255
  view[i + 1] = 255
  view[i + 2] = 254
  raise "first match [i]" if scan_bytes(view, 0, 37) != [i + 1, 37]
  raise "mutation [i]" if view[i + 1] != 254
  raise "observable miss [i]" if other_arms(view, 37) != 12
  i += 1

storage = u8[82]
window = storage.slice_view(5, 73)
raise "zero trips" if set_bytes(window, 9, 5, 2) != 9 || scan_bytes(window, 9, 5) != [0, 9]
raise "overshoot" if set_bytes(window, 2, 73, 4) != 74
raise "view and tail" if scan_bytes(window, 1, 73) != [666, 73]
raise "outside range" if storage[4] != 0 || storage[78] != 0
<< "PASS strided byte stores and guarded scans"
