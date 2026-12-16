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
<< "case_switch_result_spec: all checks passed"
