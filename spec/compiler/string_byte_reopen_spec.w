# spec: compiled -- both the scalar intrinsic and range sum respect a reopen
+ String
  -> byte_at(index)
    17

-> reopened_sum(text, limit) (String i64)
  i = 0 ## i64
  total = 0 ## i64
  while i < limit
    total += text.byte_at(i)
    i += 1
  total

raise "reopened byte_at" if reopened_sum("abc", 3) != 51
<< "reopened byte access OK"
