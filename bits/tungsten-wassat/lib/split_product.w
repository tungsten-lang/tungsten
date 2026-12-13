# Recover a product even when the multiplier has no explicit output word.
# In a split multiplier an intermediate word contributes at weight 2^k.
# Let that word vary, then evaluate the original prefix on the same inputs.
# The difference in its two values corrects x*y to the requested product.
# This is a proposal only. The cut, order and weight are hypotheses.
use solver
use split_adders

# Look for two adjacent little-endian operands. Their bottom bits have
# positive units and the other bits form a positive nontriviality clause.
# The gate numbers must follow the inputs. Clause order is immaterial.
-> wassat_split_inputs(lits, offs, lens, nc, width, highs, freq) (i64[] i64[] i64[] i64 i64 i64[] i64[]) i64
  units = 0 ## i64
  rows = 0 ## i64
  second = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    n = lens[ci] ## i64
    first = offs[ci] ## i64
    if n == 1
      v = lits[first] ## i64
      return 0 unless v == 1 || v == width+1
      units |= v == 1 ? 1 : 2
    j = first
    hi = 0 ## i64
    mask = 0 ## i64
    while j < first+n
      x = lits[j] ## i64
      v = x < 0 ? -x : x ## i64
      hi = v if v > hi
      freq[v] += 1
      if n >= width-2
        return 0 if x < 2 || x > 2*width
        mask |= 1 << (x-1)
      j += 1
    highs[ci] = hi
    if n >= width-2
      span = (1 << (n+1))-2 ## i64
      if mask == span && n == width-1
        rows |= 1
      elsif mask == span << width
        rows |= 2
        second = n+1
      else
        return 0
    ci += 1
  units == 3 && rows == 3 ? second : 0

# A shared constant is absent during the computation of the middle
# product, then appears again in the final adder. Collect the wires
# crossing that boundary, in increasing gate order. Skip carry gates
# that have no consumers in the final stage.
-> wassat_split_boundary(lits, offs, lens, highs, freq, nv, width, wires) (i64[] i64[] i64[] i64[] i64[] i64 i64 i64[]) i64
  pivot = 2*width+1 ## i64
  v = pivot+1 ## i64
  while v <= nv
    pivot = v if freq[v] > freq[pivot]
    v += 1
  used = i8[nv+1]
  ci = 0 ## i64
  while ci < highs.size
    j = offs[ci] ## i64
    while j < offs[ci]+lens[ci]
      if lits[j] == pivot || lits[j] == -pivot
        used[highs[ci]] = 1
        break
      j += 1
    ci += 1
  last = pivot ## i64
  start = 0 ## i64
  tail = 0 ## i64
  v = pivot+1
  while v <= nv
    if used[v] != 0
      if v-last > width
        start = last+1
        tail = v
      last = v
    v += 1
  return 0 if tail == 0 || nv-tail > 4*width
  ci = 0
  while ci < highs.size
    if highs[ci] >= tail
      j = offs[ci]
      while j < offs[ci]+lens[ci]
        x = lits[j] ## i64
        v = x < 0 ? -x : x
        used[v] = 1 if v >= start && v < tail
        j += 1
    ci += 1
  count = 0 ## i64
  v = start
  while v < tail
    if used[v] != 0
      return 0 if count >= wires.size
      wires[count] = v
      count += 1
    v += 1
  return 0 if count < width-1
  wires[count] = tail if count < wires.size
  count

# Drop the definitions in [lo,hi). A second query drops the entire
# suffix instead. Both queries use private clause storage.
-> wassat_split_query(formula, highs, lo, hi, assumptions, deadline)
  nv = formula["nvars"]
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  clauses = []
  ci = 0
  while ci < highs.size
    if highs[ci] < lo || highs[ci] >= hi
      row = []
      j = offs[ci]
      while j < offs[ci]+lens[ci]
        row.push(lits[j])
        j += 1
      clauses.push(row)
    ci += 1
  wassat_split_assume(nv,clauses,assumptions,deadline)

-> wassat_split_assume(nv,clauses,assumptions,deadline)
  return nil if clock_ms() >= deadline
  solver = Wassat.new(nv,clauses,0,0)
  solver.disable_walk
  solver.set_prop_stop(1500000)
  answer = solver.solve_assuming_budget(assumptions,6000)
  return nil unless answer["status"] == 1
  values = i8[nv+1]
  answer["model"].each -> (x)
    values[x] = 1 if x > 0
  values

# The shorter factor is between ceil(target/xmax) and sqrt(target).
# Only odd factors are possible. Include composite divisors, since a
# prime factor alone may leave a quotient too wide for either operand.
-> wassat_split_divisor(target, a, b, deadline) (i64 i64 i64 i64) i64
  return 0 if target < 9 || (target & 1) == 0 || clock_ms() >= deadline
  xmax = (1 << a)-1 ## i64
  ymax = (1 << b)-1 ## i64
  return 0 if target > xmax*ymax
  y = ((target-1) / xmax+1) | 1 ## i64
  y = 3 if y < 3
  while y <= ymax && y*y <= target
    return y if target%y == 0
    y += 2
    return 0 if (y & 32767) == 1 && clock_ms() >= deadline
  0

-> wassat_split_finish(formula,assumptions,stats)
  nv = formula["nvars"]
  solver = Wassat.from_flat(nv,wassat_raw_artifact(formula,nv),0)
  solver.disable_walk
  solver.set_prop_stop(1000000)
  answer = solver.solve_assuming_budget(assumptions,2048)
  return nil unless answer["status"] == 1 && wassat_model_satisfies?(formula,answer["model"])
  {"lane": "split_product", "model": answer["model"], "meta": stats}

-> wassat_split_read(values,order) (i8[] i32[]) i64
  i = 0; number = 0
  while i < order.size
    number |= 1 << i if values[order[i]] > 0
    i += 1
  number

# Free the two sums feeding the middle product. For base B = 2^k
# and operands x = aB+b and y = cB+d, the relaxed product differs
# from xy by B times the change in (a+b)(c+d).
-> wassat_split_scrambled(formula,width,deadline)
  return nil if width < 12 || width%2 != 0
  nv = formula["nvars"]; nc = formula["flat_ncl"]
  lits = formula["flat_lits"]; offs = formula["flat_offs"]; lens = formula["flat_lens"]
  part = i8[nv+1]; drop = i64[nc]; side = i8[nc]; uses = i32[nv+1]
  split = wassat_adder_cut(lits,offs,lens,nv,width,part,drop,side,uses)
  return nil if split == 0
  k = width/2
  left = i32[width]; right = i32[width]; u = i32[k+1]; v = i32[k+1]
  first_id = 1
  while first_id <= 2*width && part[first_id] == 0
    first_id += 1
  return nil if first_id > 2*width
  first_side = part[first_id]
  return nil if wassat_adder_order(lits,offs,lens,part,side,uses,split,first_side,left,u) == 0
  return nil if wassat_adder_order(lits,offs,lens,part,side,uses,split,3-first_side,right,v) == 0
  clauses = wassat_adder_clauses(lits,offs,lens,nv,drop)
  # Start with full-width factors. Setting one low half to one
  # simplifies the low product. Give a free middle operand a run
  # of high ones and low zeros to cut its partial products in half.
  relaxed = nil; trial = 0
  while relaxed == nil && trial < 4
    return nil if clock_ms() >= deadline
    first = (trial & 1) == 0
    word = first ? left : right
    middle = first ? u : v
    simple = []; i = 1
    while i < k
      simple.push(-word[i]); i += 1
    i = 0
    while i <= k
      simple.push(i < k+1-k/2 ? -middle[i] : middle[i])
      i += 1
    if trial < 2
      simple.push(left[width-1]); simple.push(right[width-1]); simple.push(right[width-2])
    relaxed = wassat_split_assume(nv,clauses,simple,deadline)
    trial += 1
  return nil if relaxed == nil
  x = wassat_split_read(relaxed,left)+1
  y = wassat_split_read(relaxed,right)+1
  mask = (1 << k)-1
  delta = wassat_split_read(relaxed,u)*wassat_split_read(relaxed,v)-((x >> k)+(x & mask))*((y >> k)+(y & mask))
  target = x*y+(delta << k)
  small = wassat_split_divisor(target,width,width,deadline)
  return nil if small == 0
  large = target / small
  fixed = []; i = 1
  while i < width
    fixed.push(((large >> i) & 1) == 1 ? left[i] : -left[i])
    fixed.push(((small >> i) & 1) == 1 ? right[i] : -right[i])
    i += 1
  wassat_split_finish(formula,fixed,[width,width,2*(k+1)])

-> wassat_split_product_model(formula, width, deadline)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if width < 8 || width > 30 || nv <= 2*width || nv > 8192 || nc > 80000
  return nil if formula["flat_lits_bits"] == 32 || clock_ms() >= deadline
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  highs = i64[nc]
  freq = i64[nv+1]
  b = wassat_split_inputs(lits,offs,lens,nc,width,highs,freq)
  return wassat_split_scrambled(formula,width,deadline) if b == 0
  k = (width+1) / 2
  wires = i64[63-k]
  count = wassat_split_boundary(lits,offs,lens,highs,freq,nv,width,wires)
  return nil if count == 0 || count >= wires.size
  tail = wires[count]
  # A low half of one simplifies the low product. It need not be one
  # in the final model. Only the relaxed query gets this constraint.
  simple = []
  i = 2
  while i <= k
    simple.push(-i)
    i += 1
  relaxed = wassat_split_query(formula,highs,wires[0],tail,simple,deadline)
  return nil if relaxed == nil
  fixed = []
  x = 0 ## i64
  y = 0 ## i64
  i = 1
  while i <= width+b
    fixed.push(relaxed[i] == 1 ? i : -i)
    if i <= width
      x |= 1 << (i-1) if relaxed[i] == 1
    else
      y |= 1 << (i-width-1) if relaxed[i] == 1
    i += 1
  evaluated = wassat_split_query(formula,highs,tail,nv+1,fixed,deadline)
  return nil if evaluated == nil
  delta = 0 ## i64
  i = 0
  while i < count
    v = wires[i]
    delta += (relaxed[v]-evaluated[v]) << i
    i += 1
  target = x*y+(delta << k)
  small = wassat_split_divisor(target,width,b,deadline)
  return nil if small == 0
  large = target / small
  assumptions = []
  i = 0
  while i < width+b
    bit = i < width ? (large >> i) & 1 : (small >> (i-width)) & 1
    assumptions.push(bit == 1 ? i+1 : -1-i)
    i += 1
  wassat_split_finish(formula,assumptions,[width,b,count])
