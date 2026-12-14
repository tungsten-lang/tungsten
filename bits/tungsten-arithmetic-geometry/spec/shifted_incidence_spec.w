use ../lib/shifted_incidence
use ../lib/adjacent_levels

# Reconstruct the shifted rows as subsets. Enumerate one-point extensions
# and take the largest column degrees directly. No gap formula here.
-> recount(model)
  k = model.small-1
  ground = 2*k + model.large
  rows = []
  model.witness.each -> (part)
    mask = 0
    i = 0
    while i < k
      offset = i < part.size ? part[i] : 0
      mask += 2 ** (k-1-i+offset)
      i += 1
    rows.push(mask)
  cols = []
  rows.each -> (row)
    j = 0
    while j < ground
      bit = 2 ** j
      if (row & bit) == 0
        candidate = row+bit
        cols.push(candidate) if !cols.include?(candidate)
      j += 1
  degrees = []
  cols.each -> (col)
    hits = 0
    rows.each -> (row)
      hits += 1 if (col & row) == row
    degrees.push(hits)
  ordered = degrees.sort -> (a,b)
    b <=> a
  total = 0
  j = 0
  while j < model.large
    total += ordered[j]
    j += 1
  total

-> run()
  tab = AdjacentLevels.new(10,10)
  expected = [0,1,3,6,8,11,14,18,21,25,30]
  counts = [0,1,1,2,3,5,8,13,20,32,50]
  m = 1
  while m <= 10
    model = ShiftedIncidence.new(m,m)
    if model.maximum != expected[m] || model.count != counts[m] || model.maximum > tab.bound(m,m)
      raise "wrong maximum or missing ideal [m]"
    raise "witness mismatch" if model.maximum != recount(model)
    m += 1
  raise "empty" if ShiftedIncidence.new(0,5).maximum != 0
  raise "missing obstruction" if tab.bound(4,4) != 9 || ShiftedIncidence.new(4,4).maximum != 8
  long = ShiftedIncidence.new(9,5)
  if long.maximum != recount(long) || long.maximum != ShiftedIncidence.new(5,9).maximum
    raise "transpose"
  << "Exact shifted incidence through 10 by 10, including strict gap 8 < 9"
run()
