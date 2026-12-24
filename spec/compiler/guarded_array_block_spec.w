# spec: compiled -- exercise native Array and dynamic fallback at the same call site
+ BlockSource
  -> each(&block)
    block(11)
    29

  -> each_with_index(&block)
    block(7, 3)
    41

-> first_hit(xs, x)
  xs.each -> (value)
    return true if value == x
  false

-> scan_values(xs)
  total = 0
  result = xs.each -> (value)
    total += value
  indexed = xs.each_with_index -> (value, index)
    total += value * index
  [total, result, indexed]

-> append_during_scan(xs)
  calls = 0
  xs.each -> (value)
    xs.push(17) if calls == 0
    calls += 1
  calls

-> callbacks(xs)
  out = []
  xs.each -> (value)
    capture = -> () value
    out.push(capture)
  out

-> stop_at(xs, target)
  count = 0
  xs.each -> (v)
    count += 1
    if v == target
      break
  count

-> search_repeatedly(xs, n)
  hits = 0
  i = 0
  while i < n
    hits += 1 if first_hit(xs, 4) && stop_at(xs, 4) == 2
    xs.each_with_index -> (x, j)
      hits += 1 if x == 6 && j == 2
    i += 1
  hits

xs = [2, 4, 6]
other = BlockSource.new
raise "custom break" if stop_at(other, 11) != 1
raise "custom iterator" if scan_values(other) != [32, 29, 41]
raise "empty array" if scan_values([]) != [0, [], []]
raise "array result" if scan_values(xs) != [28, xs, xs]
raise "dynamic return" if !first_hit(other, 11) || first_hit(other, 0)
raise "array return" if !first_hit(xs, 4) || first_hit(xs, 7)
raise "iteration must snapshot length" if append_during_scan([1, 2]) != 2
saved = callbacks(xs)
raise "captured block arguments" if saved[0].call != 2 || saved[1].call != 4 || saved[2].call != 6

# With tracing paused, a heap closure shows up even if the iterator exits
# through nonlocal return. Subtract GC.stat's own allocation per snapshot.
GC.enable
GC.disable
raise "warmup" if search_repeatedly(xs, 8) != 16
warm = GC.stat
a = GC.stat
b = GC.stat
raise "wrong visits" if search_repeatedly(xs, 512) != 1024
c = GC.stat
if env("TUNGSTEN_AUTO_CLOSED_WORLD") != "0"
  extra = c[:live_objects] - b[:live_objects] - (b[:live_objects] - a[:live_objects])
  raise "unexpected heap objects: " + extra.to_s if extra != 0
GC.major
GC.wait_sweep
raise "lost saved value" if saved[1].call != 4
<< "PASS guarded Array iterators"
