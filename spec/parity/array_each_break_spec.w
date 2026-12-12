# A break belongs to the innermost iterator. It must leave the receiver
# as the value of each, and let the enclosing block keep running.
values = [1, 2, 3]
seen = []
[10, 20].each -> (base)
  result = values.each -> (n)
    if n == 2
      break
    seen.push(base + n)
  seen.push(result.size)
<< seen

-> numbers_for_break
  [4, 5, 6]

numbers_for_break().each -> (n)
  if n == 5
    break
  seen.push(n)
<< seen

# Other nonlocal exits still cross the iteration boundary.
-> early_result(items)
  items.each -> (n)
    if n < 0
      break
    if n == 2
      return n
  0

<< early_result(values)
begin
  values.each -> (n)
    if n == 2
      raise "each error"
    if n == 3
      break
rescue error
  << error
