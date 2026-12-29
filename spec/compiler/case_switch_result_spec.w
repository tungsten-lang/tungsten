# Dense integer cases dispatch through switch_i64. Discarding the result
# must preserve the last assignment or call, including the default arm.
-> discarded_switch(n)
  x = 1
  case n
  when 1
    x = 17
  when 2
    x = 18
  when 3
    x = 19
  else
    x = 20
  x * 2

-> consumed_switch(n)
  case n
  when 1
    17
  when 2
    18
  when 3
    19
  else
    20

n = 1
while n <= 4
  expected = n + 16
  if discarded_switch(n) != expected * 2
    raise "discarded case lost a side effect"
  if consumed_switch(n) != expected
    raise "case expression lost its result"
  n += 1

# The sparse membership test shifts by the low six bits of a key.
# A possible hit still has to match the whole key, including its sign.
-> sparse_result(value)
  key = value ## i64
  case key
  when 0
    17
  when 7
    233
  when 12
    47
  when 23
    313
  when 37
    7
  when 45
    199
  when 61
    139
  else
    83

keys = [0, 7, 12, 23, 37, 45, 61]
values = [17, 233, 47, 313, 7, 199, 139]
i = 0
while i < keys.size()
  key = keys[i]
  raise "sparse hit" if sparse_result(key) != values[i]
  raise "sparse miss" if sparse_result(key + 1) != 83
  raise "negative sparse alias" if sparse_result(key - 64) != 83
  raise "positive sparse alias" if sparse_result(key + 64) != 83
  i += 1
<< "case_switch_result_spec: all checks passed"
