-> make_increment
  -> (x) x + 1

## allocations: none
## copies: none
-> via_factory(x)
  f = make_increment()
  f.call(x)

## allocations: 3
## copies: none
-> via_table(n)
  inc = make_increment()
  triple = -> (x) x * 3
  ops = [inc, triple]
  z = 0
  i = 0
  while i < n
    op = ops[i & 1]
    z = op.call(z)
    i += 1
  z

## allocations: 4
## copies: 1
-> mixed_table(n)
  inc = make_increment()
  add = -> (x) x + n
  ops = [inc, add]
  ops[1].call(ops[0].call(4))

-> escape_table
  f = make_increment()
  g = -> (x) x - 1
  [f, g]

-> escape_element(n)
  f = make_increment()
  g = -> (x) x - 1
  table = [f, g]
  table[n]

-> capture_pair(a, b)
  f = -> (x) x + a
  g = -> (x) x * b + a
  [f, g]

# Exercise the owning path first. Its first call also initializes the
# runtime's per-thread state outside the hot function budgets.
ops = escape_table()
raise "initial invocation" if ops[0].call(0) != 1
raise "factory" if via_factory(9) != 10
raise "table" if via_table(6) != 39 || via_table(0) != 0
raise "mixed" if mixed_table(10) != 15
inc = escape_element(0)
dec = escape_element(1)
caps = capture_pair(8, 3)
# Reuse call frames before invoking the returned blocks.
raise "repeat" if mixed_table(20) != 25
raise "escaped array" if ops[0].call(3) != 4 || ops[1].call(3) != 2
raise "escaped element" if inc.call(6) != 7 || dec.call(7) != 6
raise "captured value" if caps[0].call(2) != 10 || caps[1].call(2) != 14
<< "PASS borrowed blocks"
