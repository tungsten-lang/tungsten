# A callee, or another local, can write through an alias of the collection
# named in the loop condition. The next test must see that write.
-> append_five(xs, item)
  if item == 3
    xs.push(5)
  item

-> count_indirect(xs, other)
  i = 0
  while i < xs.size()
    append_five(other, xs[i])
    i += 1
  i

-> count_direct(xs, other)
  i = 0
  while i < xs.size()
    if i == 0
      other.push(5)
    i += 1
  i

-> indexed_bound(xs, other)
  i = 0
  while i < xs[0]
    other[0] = 1
    i += 1
  i

data = [3, 4]
if count_indirect(data, data) != 3
  raise "size cached across a call through an alias"
data = [3, 4]
if count_direct(data, data) != 3
  raise "length cached across push through an alias"
data = [3]
if indexed_bound(data, data) != 1
  raise "element cached across an indexed write through an alias"

<< "PASS loop alias checks"
