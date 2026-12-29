# On AArch64 the shift count in a bit test wraps modulo 64. A set bit
# alone must never select the corresponding case for an aliasing key.
-> sparse_value(key) (i64) i64
  result = 0 ## i64
  case key
  when 0
    result = 2
  when 7
    result = 4
  when 21
    result = 6
  when 58
    result = 8
  when 63
    result = 10
  else
    result = 99
  result

-> count_unmarked(n) (i64)
  mark = u8[n]
  i = 2 ## i64
  count = 0 ## i64
  while i < n
    if mark[i] == 0
      count += 1
      j = i * i
      while j < n
        mark[j] = 1
        j += i
    i += 1
  [count, mark]

-> bounded_sum(source, start, limit) (Array i64 i64) i64
  # A local boxed array takes the checked array-get path. Keep a
  # nonzero start in its backing storage after the prefix is removed.
  xs = []
  xs.push(0)
  k = 0 ## i64
  while k < source.size()
    xs.push(source[k])
    k += 1
  xs.shift()
  i = start ## i64
  sum = 0 ## i64
  while i < limit
    j = i & 3
    item = xs[j] ## big
    value = item ## i64
    sum += value & 65535
    i += 1
  sum

-> changing_sum(source, n) (Array i64) i64
  xs = []
  k = 0 ## i64
  while k < source.size()
    xs.push(source[k])
    k += 1
  i = 0 ## i64
  sum = 0 ## i64
  while i < n
    j = i & 3
    item = xs[j] ## big
    value = item ## i64
    sum += value
    xs[j] = value + 1
    i += 1
  sum

# Use the last masked index after the loop and a different reduction.
# The bound lives in a local slot. Each outer trip needs fresh values.
-> periodic_xor(start, length) (i64 i64)
  xs = []
  k = 0 ## i64
  while k < 8
    xs.push((1 << 240) + k + 1)
    k += 1
  pass = 0 ## i64
  while pass < 3
    xs[1] = -((1 << 250) + 21 + pass)
    limit = start + length
    i = start ## i64
    j = -1 ## i64
    result = 42 ## i64
    while i < limit
      j = i & 7
      big = xs[j] ## big
      result = result ^ ((big ## i64) & 255)
      i += 1
    expected = 42
    index = -1
    t = start
    while t < limit
      index = t & 7
      expected = expected ^ (index == 1 ? 235 - pass : index + 1)
      t += 1
    raise "periodic xor" if result != expected || j != index || i != t
    pass += 1

# The inner induction variable survives the back edge of the outer
# loop. Each new bound should resume after the previous last element.
-> growing_bound
  xs = []
  k = 0 ## i64
  while k < 4
    xs.push((1 << 192) + k + 1)
    k += 1
  i = 0 ## i64
  limit = 0 ## i64
  result = 0 ## i64
  while limit < 100
    limit += 5
    while i < limit
      item = xs[i & 3] ## big
      result += (item ## i64) & 255
      i += 1
    tail = limit & 3
    expected = (limit >> 2) * 10 + ((tail * (tail + 1)) >> 1)
    raise "resumed cycle" if i != limit || result != expected

# A non-unit step must not be treated as covering one full period.
-> strided_sum(n) (i64)
  xs = [1, 2, 4, 8]
  i = 0 ## i64
  result = 0 ## i64
  while i < n
    a = xs[i & 3] ## big
    result += a ## i64
    i += 2
  result

keys = [0, 7, 21, 58, 63]
keys.each_with_index ->(key, index)
  raise "lost sparse key" if sparse_value(key) != 2 * (index + 1)
  raise "positive alias" if sparse_value(key + 64) != 99
  raise "negative alias" if sparse_value(key - 64) != 99
raise "default" if sparse_value(19) != 99
# An AArch64 sparse hit may be spaced with a wrapping multiply.
raise "overflowing positive alias" if sparse_value(9223372036854775807) != 99
raise "overflowing negative alias" if sparse_value(-9223372036854775808) != 99
[-3, -1, 0, 1, 8].each ->(first)
  [0, 1, 7, 8, 9, 16, 69].each ->(length)
    periodic_xor(first, length)
growing_bound()
raise "stride" if strided_sum(12) != 15

# A data-dependent continue edge bypasses the body, including its
# accumulator update. The last trip may take either path.
[2, 3, 4, 5, 6, 9, 10, 31, 32, 33, 100].each ->(n)
  result = count_unmarked(n)
  count = result[0]
  mark = result[1]
  expected = 0
  i = 2
  while i < n
    composite = 0
    j = 2
    while j * j <= i
      composite = 1 if i % j == 0
      j += 1
    raise "sieve mark" if mark[i] != composite
    expected += 1 - composite
    i += 1
  raise "continue count" if count != expected

large = (1 << 200) + 37
xs = [large, -large, 65538, -1]
low = [37, 65499, 2, 65535]
[-5, 0, 1, 4].each ->(start)
  [0, 1, 3, 4, 5, 39].each ->(length)
    want = 0
    k = start
    while k < start + length
      want += low[k & 3]
      k += 1
    raise "cyclic read" if bounded_sum(xs, start, start + length) != want
raise "zero trips" if bounded_sum([], 5, 2) != 0
raise "partial period" if bounded_sum([10, 21], 0, 2) != 31
raise "float fallback" if bounded_sum([1, 2, ~3.0, 4], 0, 12) != 30
raise "array changed" if changing_sum([1, 2, 3, 4], 12) != 42
<< "PASS bounded loops"
