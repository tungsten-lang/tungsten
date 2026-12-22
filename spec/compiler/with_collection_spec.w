# A non-range source used to become an unbounded loop starting at zero.
-> with_expect(label, got, want)
  if got != want
    << "FAIL " + label + " got=" + got.to_s() + " want=" + want.to_s()
    exit(1)

visits = 0
with den in [[2]]
  visits += 1
  with_expect("nested array", 12 / den[0], 6)
  with_expect("tight division", 12/den[0], 6)
with_expect("one nested row", visits, 1)

with unused in []
  with_expect("empty collection entered", 1, 0)

-> with_items(calls)
  calls.push(1)
  [7, 1, 9, 4, 6]

calls = []
digits = 0
with item in with_items(calls)
  if item == 1
    next
  if item == 4
    break
  digits = digits * 10 + item
with_expect("source evaluated once", calls.size(), 1)
with_expect("next and break", digits, 79)

items = i64[2]
items[0] = 5
items[1] = 8
pairs = []
with tens in 1..2, ones in items
  pairs.push(tens * 10 + ones)
with_expect("mixed product", pairs, [15, 18, 25, 28])

growing = [3, 4]
seen = []
with value in growing
  seen.push(value)
  if value == 3
    growing.push(5)
with_expect("live length", seen, [3, 4, 5])

span = 2...5
values = []
with n in span
  values.push(n)
with_expect("stored range", values, [2, 3, 4])

# A previously numeric local must still be readable on both exit paths.
-> with_reused_local(rows, enabled, want)
  row = ~1.5
  if enabled
    with row in rows
      with_expect("reused float local inside loop", row[0], 4)
  with_expect("reused float local after loop", row, want)

with_reused_local([[4]], true, [4])
with_reused_local([], true, ~1.5)
with_reused_local([[4]], false, ~1.5)

-> with_reused_param(value, items) (i64 Array) i64
  with value in items
    with_expect("reused parameter", value, 9)
  value

with_expect("empty keeps parameter", with_reused_param(3, []), 3)
with_expect("nonempty replaces parameter", with_reused_param(3, [9]), 9)

-> with_float_hint(items, want)
  item = ~1.5 ## f64
  with item in items
    with_expect("reused float hint", item, 8)
  with_expect("float hint after loop", item, want)

with_float_hint([], ~1.5)
with_float_hint([8], 8)

# A function tail uses expression lowering, even when callers ignore the result.
-> with_tail(xs, seen)
  with x in xs
    seen.push(x)
    x * 2

seen_tail = []
with_tail([7, 9], seen_tail)
with_expect("tail side effects", seen_tail, [7, 9])
with_expect("last completed value", with_tail([1, 4], []), 8)
with_expect("empty result", with_tail([], []), nil)

-> with_branch(n)
  if n > 0
    with x in 1...n
      "item [x]"
  else
    "none"

with_expect("conditional tail", with_branch(4), "item 3")
with_expect("empty range", with_branch(1), nil)
with_expect("other branch", with_branch(0), "none")

-> with_stop(xs)
  with x in xs
    if x == 5
      return 101
    if x == 4
      break
    x + 1

with_expect("explicit return", with_stop([1, 5, 9]), 101)
with_expect("bare break clears result", with_stop([1, 4, 9]), nil)

-> with_product(xs, visits)
  with row in 1..2, x in xs
    visits.push(row * 10 + x)
    if x == 6
      break
    if row == 2
      next
    row * 10 + x

with_expect("skipped final row", with_product([4, 5], []), 15)
visited_pairs = []
with_expect("break in product", with_product([4, 6], visited_pairs), nil)
with_expect("break exits product", visited_pairs, [14, 16])

-> with_nested(xs)
  with row in 1..2
    with x in xs
      row * 10 + x

with_expect("nested tail", with_nested([4, 5]), 25)

tail_block = ->(xs)
  with x in xs
    if x == 5
      next
    x * 10

with_expect("next in a block", tail_block.call([4, 5]), 40)
with_expect("all skipped", tail_block.call([5]), nil)

<< "PASS with collections"
