# The current engines execute each iteration serially.
# Cross-engine parity spec (scripts/parity.sh).

acc = []
parallel with x in 1..3
  acc.push(x * 2)
<< "parallel.push [acc.sort]"
total = 0
parallel with y in 1..4
  total += y
<< "parallel.sum [total]"

-> parallel_tail(seen)
  parallel with x in 1..3
    seen.push(x)
    x + 5

seen = []
tail = parallel_tail(seen)
if tail != 8 || seen != [1, 2, 3]
  raise "parallel with tail"
<< "parallel.tail [tail]"
