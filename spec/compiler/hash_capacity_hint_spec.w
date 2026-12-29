# spec: compiled -- inspect the compiled WHash allocation and native append
-> storage_capacity(table)
  bits = wvalue_bits(table) ## i64
  raw_load_u32(bits & -16, 4)

# Observe the initial allocation after a single insertion, before
# normal growth could produce the same capacity.
-> seeded(stop, square) (i64 i64)
  h = {}
  i = 0 ## i64
  while i < 4096
    k = i ^ (i >> 1)
    j = square == 1 ? k * k : k
    h[8193 + 16384 * j] = i + 10
    if i == stop
      return h
    i += 1
  h

-> capped()
  h = {}
  i = 0
  while i < 100000000
    h[i] = i
    if i == 0
      return h
    i += 1
  h

-> repeated()
  h = {}
  i = 0
  while i < 4096
    h[77] = i
    i += 1
  h

# Reusing the full SplitMix word after the first probe must not
# allocate a boxed integer, even when the tagged key itself is small.
## allocations: none
## copies: none
-> insert_integer(h, key, value)
  h[key] = value

raise "initial capacity" if storage_capacity(seeded(0, 1)) != 8192
prefix = seeded(4, 1)
insert_integer(prefix, 8193 + 16384 * 49, 15)
raise "missing append" if prefix.size() != 6 || prefix[8193 + 16384 * 49] != 15
raise "unbounded hint" if storage_capacity(capped()) != 8192
single = repeated()
raise "constant key" if storage_capacity(single) != 8 || single[77] != 4095

[0, 1].each -> (square)
  table = seeded(-1, square)
  raise "wrong count" if table.size() != 4096
  keys = table.keys()
  i = 0
  while i < 4096
    k = i ^ (i >> 1)
    j = square == 1 ? k * k : k
    key = 8193 + 16384 * j
    raise "misplaced [i]" if keys[i] != key || table[key] != i + 10
    table[key] = -i
    i += 1
  raise "overwrite" if table.size() != 4096
  table.delete(keys[37])
  table[keys[39]] = 9001
  table[keys[37]] = 7001
  table[:other] = -1
  raise "mixed" if table.size() != 4097 || table[:other] != -1
  i = 0
  while i < 4096
    expected = i == 37 ? 7001 : (i == 39 ? 9001 : -i)
    raise "survivor [i]" if table[keys[i]] != expected
    i += 1
<< "Hash capacity and append OK"
