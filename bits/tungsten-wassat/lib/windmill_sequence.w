# Recover a compressed allowable sequence from the windmill encoding.
# This decoder uses clause order for the grid axes. Variable numbers and
# the order of literals inside each clause can change independently.
use windmill_order
use windmill_decode

# The first row fixes one unit per pair and fixes the side of each
# point at the two ends (except the last median). Each interior median
# is the conjunction of two successive line memberships. Recover those
# memberships from the ternary definition and its two implications.
-> wassat_order_grid(lits, offs, lens, nc, shape, guards, seen) (i64[] i64[] i64[] i64 i64[] i32[] i8[]) bool
  units = 0 ## i64
  while units < nc && lens[units] == 1
    units += 1
  n = 7 ## i64
  while n <= 161 && n*(n-1) / 2+2*n-1 < units
    n += 2
  return false if n > 161 || n*(n-1) / 2+2*n-1 != units
  # Search just the prefix preceding the swap ladders.
  ci = units ## i64
  count = 0 ## i64
  while ci+2 < nc && ci < units+7*n*62+8192
    if lens[ci] == 3 && lens[ci+1] == 2 && lens[ci+2] == 2
      i = offs[ci+1] ## i64
      j = offs[ci+2] ## i64
      a = lits[i] > 0 ? lits[i] : lits[i+1] ## i64
      b = lits[j] > 0 ? lits[j] : lits[j+1] ## i64
      m = a-lits[i]-lits[i+1] ## i64
      if a > 0 && b > 0 && a != b && m > 0 && b-lits[j]-lits[j+1] == m
        found = 0 ## i64
        k = offs[ci] ## i64
        while k < offs[ci]+3
          x = lits[k] ## i64
          found |= 1 if x == -a
          found |= 2 if x == -b
          found |= 4 if x == m
          k += 1
        if found == 7
          return false if count+n >= guards.size
          return false if count >= n && guards[count] != a
          guards[count] = a
          guards[count+n] = b
          count += 1
          ci += 3
          next
    break if count >= n
    count = 0
    ci += 1
  return false if count%n != 0 || count < 2*n
  steps = count / n+1 ## i64
  return false if steps > 60
  i = 0
  while i < steps*n
    x = guards[i]
    return false if x <= 0 || seen[x] != 0
    seen[x] = 1
    i += 1
  # Each three-state cell contributes an exactly-one row and three
  # binary exclusions. The row-mode circuit lies between these cells
  # and the first median definition.
  first = units+4*n*(steps+2) ## i64
  last = ci-3*count ## i64
  return false if last < first+12 || last-first > 8192
  shape[0] = n
  shape[1] = steps
  shape[2] = first
  shape[3] = last
  true

# Run two nearby distributions of wide blocks. The more order changes
# each block requires, the fewer chances there are to use it again.
-> wassat_order_worker(n, steps, odd, wide, misses, path, meta, stop, deadline)
  if wassat_order_trial(n,steps,odd,wide,misses,path,meta,stop,deadline)
    meta[5] = wassat_stop_publish(stop,1)
  0

-> wassat_order_model(formula, max_width, deadline)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if nv < 1 || nv > 1200000 || nc < 100 || nc > 20000000
  shape = i64[6]
  guards = i32[161*60]
  limit = nc < 300000 ? nc : 300000
  if formula["flat_lits_bits"] == 32
    return nil if formula["flat_offs"][1] != 1
    lits = i64[6*limit]
    offs = i64[limit]
    lens = i64[limit]
    return nil unless wassat_orbit_prefix(lits,offs,lens,formula["flat_lits"],formula["flat_offs"],limit)
  else
    lits = formula["flat_lits"]
    offs = formula["flat_offs"]
    lens = formula["flat_lens"]
  return nil unless wassat_order_grid(lits,offs,lens,limit,shape,guards,i8[nv+1])
  if max_width > 5
    return wassat_orbit_model(formula,max_width,shape,guards,lits,offs,lens,limit,deadline)
  return nil if shape[0] > 61 || shape[1] > 40 || formula["flat_lits_bits"] == 32
  return nil unless wassat_order_modes(formula,shape,deadline)
  n = shape[0]
  steps = shape[1]
  odd = shape[5]
  stop = i64[2]
  meta = i64[6]
  path = i64[steps]
  if shape[4] == 2
    wassat_order_worker(n,steps,odd,0,0,path,meta,stop,deadline)
  else
    other_path = i64[steps]
    other = i64[6]
    if System.cpu_count < 2 || wassat_sequential?
      split = (clock_ms()+deadline) / 2
      wassat_order_worker(n,steps,odd,2,0,path,meta,stop,split)
      if meta[5] == 0
        wassat_order_worker(n,steps,odd,1,steps / 6,other_path,other,stop,deadline)
    else
      worker = Thread.new -> wassat_order_worker(n,steps,odd,1,steps / 6,other_path,other,stop,deadline)
      wassat_order_worker(n,steps,odd,2,0,path,meta,stop,deadline)
      z = worker.join
    if other[5] != 0
      path = other_path
      meta = other
  return nil if meta[5] == 0 || clock_ms() >= deadline
  values = i8[nv+1]
  i = 0
  while i < n*steps
    values[guards[i]] = (path[i / n] & (1<<(i%n))) != 0 ? 1 : -1
    i += 1
  model = wassat_residual_model(formula,values,deadline)
  return nil if model == nil
  {"lane": "windmill_order", "model": model, "meta": [n,steps,odd,meta[3]]}
