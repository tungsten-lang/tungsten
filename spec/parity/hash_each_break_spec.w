# A pair iterator owns its break even when nested inside another iterator.
-> scan_pairs(table)
  seen = []
  [10, 20].each -> (base)
    result = table.each -> (key, value)
      if value == 1
        next
      if value == 3
        break
      seen.push(base + value)
    seen.push(result.size)
  seen

table = {a: 1, b: 2, c: 3, d: 4}
<< scan_pairs(table)
seen = []
table.each -> (k, v)
  [1, 2].each -> (i)
    seen.push(i)
    break
  seen.push(v)
  break
<< seen

# Normal results, including false and nil, continue the traversal.
-> dynamic_each(xs)
  seen = []
  xs.each -> (x)
    seen.push(x)
    if x == 3
      break
    false
  seen

<< dynamic_each([1, 2, 3, 4])
<< dynamic_each([4, 2, 1])

-> leave(table)
  table.each -> (k, v)
    if v == 2
      return "returned"
    if v == 3
      break
  "fell through"

<< leave(table)

# A non-inlined iterator may also be defined by the user. Preserve its
# own result when it finishes, and the receiver when the block exits.
+ PairSource
  -> each(&)
    yield 1
    yield 2
    "finished"

-> scan_source(source, stop)
  seen = []
  result = source.each -> (n)
    begin
      if n == stop
        break
      seen.push(n)
    ensure
      seen.push(n + 10)
  << seen
  << (result == source ? "stopped" : result)

scan_source(PairSource.new, 1)
scan_source(PairSource.new, 3)
