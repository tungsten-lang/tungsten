# Recover the fixed directions, line sizes and column exclusions of a
# rotational allowable sequence. Use the row-major circuit layout, while
# allowing arbitrary variable numbers and literal order within clauses.
use windmill_orbit
use windmill_tracks
use residual_model

-> wassat_orbit_prefix(lits, offs, lens, src, starts, nc) (i64[] i64[] i64[] i32[] i32[] i64) bool
  return false if starts[nc] > lits.size
  ci = 0 ## i64
  while ci < nc
    offs[ci] = starts[ci]
    lens[ci] = starts[ci+1]-starts[ci]
    ci += 1
  j = 0 ## i64
  while j < starts[nc]
    lits[j] = src[j]
    j += 1
  true

# Each line chooses a direction and a cardinality. Recover the two
# directions from the exclusions with the same inactive flag. The final
# implications in a row each have a single negative cardinality literal.
-> wassat_orbit_selectors(lits, offs, lens, shape, selectors, directions) (i64[] i64[] i64[] i64[] i32[] i32[]) bool
  steps = shape[1]
  first = shape[2]
  choices = lens[first+5] == 3 ? 2 : (lens[first+7] == 4 ? 3 : 4)
  stride = 6+choices+choices*(choices-1) / 2
  return false if first+stride*(steps+1) > shape[3]
  d = 0
  while d < steps
    ci = first+d*stride
    return false if lens[ci] != 3 || lens[ci+1] != 2 || lens[ci+2] != 2
    i = offs[ci+1]
    j = offs[ci+2]
    a = -lits[i]
    b = -lits[i+1]
    c = -lits[j]
    e = -lits[j+1]
    return false if a <= 0 || b <= 0 || c <= 0 || e <= 0
    common = a == c || a == e ? a : b
    return false if common != c && common != e
    directions[2*d] = a+b-common
    directions[2*d+1] = c+e-common
    k = 0
    while k < choices
      row = ci+stride-choices+k
      return false if lens[row] != 3
      j = offs[row]
      while j < offs[row]+3
        x = lits[j]
        if x < 0
          return false if selectors[d*choices+k] != 0
          selectors[d*choices+k] = -x
        j += 1
      return false if selectors[d*choices+k] == 0
      k += 1
    d += 1
  shape[4] = choices
  true

-> wassat_orbit_fixed(lits, offs, lens, nc, shape, selectors, directions, negative, fixed, modes, meta) (i64[] i64[] i64[] i64 i64[] i32[] i32[] i8[] i8[] i32[] i64[]) bool
  n = shape[0]
  steps = shape[1]
  choices = shape[4]
  longs = 0
  ci = shape[3]
  while ci < nc
    if lens[ci] == 1
      x = lits[offs[ci]]
      if x < 0
        negative[-x] = 1
      else
        fixed[x] = 1
    elsif lens[ci] == n
      longs += 1
    ci += 1
  d = 0
  while d < steps
    a = fixed[directions[2*d]]
    b = fixed[directions[2*d+1]]
    return false if a == 1 && b == 1
    k = 0
    while k < choices
      if fixed[selectors[d*choices+k]] == 1
        return false if modes[d] != 0
        modes[d] = a == 1 ? k+1 : -k-1
      k += 1
    return false if (modes[d] == 0) != (a == b)
    return false if (modes[d] == 0) != (modes[0] == 0)
    d += 1
  # A square of row and column choices encodes the rotation. Additional
  # long clauses require a two-step intersection at every line.
  if longs == steps && modes[0] == 0
    meta[2] = 1
    return true
  return false if longs != 2*n && longs != 2*n+steps
  meta[6] = longs > 2*n ? 1 : 0
  true

# Two zero-threshold units per point start the first pair of counters.
# The binary implications for increasing thresholds run in opposite
# directions. Their final positive literals are the left and right
# totals. Read off the two lower bounds for each size selector.
-> wassat_orbit_ladders(lits, offs, lens, short_lits, starts, nc, shape, selectors, directions,
                         levels, sizes, deadline) (i64[] i64[] i64[] i32[] i32[] i64 i64[] i32[] i32[] i8[] i32[] i64) bool
  compact = starts.size > 0
  n = shape[0] ## i64
  choices = shape[4] ## i64
  ci = shape[3] ## i64
  run = 0 ## i64
  while ci < nc
    len = compact ? starts[ci+1]-starts[ci] : lens[ci] ## i64
    if len == 1 && (compact ? short_lits[starts[ci]] : lits[offs[ci]]) > 0
      run += 1
    else
      break if run >= 2*n && len == 2
      run = 0
    ci += 1
  stride = 2*(n-1) ## i64
  k = 0 ## i64
  while k <= 7 && ci+stride*(k+1) <= nc
    row = ci+stride*(k+1)-2 ## i64
    j = row ## i64
    while j <= row+1
      len = compact ? starts[j+1]-starts[j] : lens[j]
      break if len != 2
      a = compact ? short_lits[starts[j]] : lits[offs[j]] ## i64
      b = compact ? short_lits[starts[j]+1] : lits[offs[j]+1] ## i64
      break if (a > 0) == (b > 0)
      levels[a > 0 ? a : b] = k+1
      j += 1
    break if j <= row+1
    k += 1
  return false if k < 4
  # The first group of four ternaries per choice gives upper/lower
  # bounds for each side under one direction and one size.
  dir = -directions[0] ## i64
  while ci+4*choices <= nc
    return false if (ci & 65535) == 0 && clock_ms() >= deadline
    len = compact ? starts[ci+1]-starts[ci] : lens[ci]
    if len == 3
      off = compact ? starts[ci] : offs[ci] ## i64
      if (
        (compact ? short_lits[off] : lits[off]) == dir ||
         (compact ? short_lits[off+1] : lits[off+1]) == dir ||
         (compact ? short_lits[off+2] : lits[off+2]) == dir
      )
        j = 0
        while j < 4*choices
          row = ci+j
          len = compact ? starts[row+1]-starts[row] : lens[row]
          break if len != 3
          off = compact ? starts[row] : offs[row]
          found = 0 ## i64
          value = 0 ## i64
          i = off ## i64
          while i < off+3
            x = compact ? short_lits[i] : lits[i] ## i64
            found |= 1 if x == dir
            found |= 2 if x == -selectors[j / 4]
            value = levels[x] if x > 0
            i += 1
          break if found != 3 || (j%2 == 1 && value == 0)
          if j%4 == 1
            sizes[j / 4] = value
          elsif j%4 == 3
            sizes[j / 4] += value-1
          j += 1
        return true if j == 4*choices
    ci += 1
  false

# A mode has an inactive flag, two directions and two or three possible
# block sizes. The size selectors imply the same pair of directions.
# Query the small counter circuit to find an admissible number of odd
# blocks. A projection miss is never an assertion about satisfiability.
-> wassat_order_modes(formula, shape, deadline)
  selectors = i32[4*shape[1]]
  return false unless wassat_orbit_selectors(formula["flat_lits"],formula["flat_offs"],
    formula["flat_lens"],shape,selectors,i32[2*shape[1]])
  wassat_order_counter(formula,shape,selectors,deadline)

-> wassat_order_counter(formula, shape, selectors, deadline)
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  steps = shape[1]
  first = shape[2]
  last = shape[3]
  choices = shape[4]
  return false if choices > 3
  # Compact the projection, so the solver does not branch on unused
  # variables from the geometry.
  names = i32[formula["nvars"]+1]
  size = 0
  clauses = []
  ci = first
  while ci < last
    clause = []
    j = offs[ci]
    while j < offs[ci]+lens[ci]
      x = lits[j]
      v = x < 0 ? -x : x
      if names[v] == 0
        size += 1
        names[v] = size
      clause.push(x < 0 ? -names[v] : names[v])
      j += 1
    clauses.push(clause)
    ci += 1
  counter = Wassat.new(size,clauses,0,0)
  counter.disable_walk
  lo = -1
  hi = steps+1
  while hi-lo > 1
    return false if clock_ms() >= deadline
    mid = (lo+hi) / 2
    assumptions = []
    r = 0
    while r < steps
      assumptions.push(names[selectors[r*choices+(r < mid ? 0 : 1)]])
      r += 1
    result = counter.solve_assuming_budget(assumptions,512)
    return false if result["status"] == 0
    if result["status"] == 1
      lo = mid
    else
      hi = mid
  shape[5] = lo
  lo > 0 && lo < steps


-> wassat_orbit_model(formula, n, shape, guards, lits, offs, lens, limit, deadline)
  steps = shape[1]
  return nil if n != shape[0]
  selectors = i32[4*steps]
  directions = i32[2*steps]
  return nil unless wassat_orbit_selectors(lits,offs,lens,shape,selectors,directions)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  meta = i64[25]
  negative = i8[nv+1]
  widths = i32[steps]
  return nil unless wassat_orbit_fixed(lits,offs,lens,limit,shape,selectors,directions,negative,
    i8[nv+1],widths,meta)
  if meta[2] == 1
    return nil if n > 61 || steps > 24 || formula["flat_lits_bits"] == 32
  else
    return nil if n%3 != 0 || steps%3 != 0
  sizes = i32[4]
  if formula["flat_lits_bits"] == 32
    ok = wassat_orbit_ladders(lits,offs,lens,formula["flat_lits"],formula["flat_offs"],nc,shape,
      selectors,directions,i8[nv+1],sizes,deadline)
  else
    ok = wassat_orbit_ladders(lits,offs,lens,i32[0],i32[0],nc,shape,
      selectors,directions,i8[nv+1],sizes,deadline)
  return nil unless ok
  meta[0] = n
  meta[1] = steps
  meta[4] = deadline
  values = i8[nv+1]
  if meta[2] == 1
    return nil unless shape[4] == 3 && sizes[0] == 5 && sizes[1] == 6 && sizes[2] == 8
    return nil unless wassat_order_counter(formula,shape,selectors,deadline)
    meta[6] = shape[5]
    hit = wassat_track_generate(meta,guards,negative,values)
  elsif widths[0] == 0
    meta[2] = 3
    hit = wassat_orbit_generate(meta,sizes,shape[4],widths,guards,negative,values)
  else
    d = 0
    while d < steps
      a = widths[d]
      widths[d] = a > 0 ? sizes[a-1] : -sizes[-a-1]
      d += 1
    meta[2] = 6
    d = 0
    while d < steps / 2
      meta[2] = 3 if widths[d] != widths[steps-1-d]
      d += 1
    blocks = i32[12*steps]
    hit = wassat_orbit_trial(meta,widths,blocks)
    hit = wassat_orbit_relabel(meta,widths,blocks,guards,negative,values) if hit
  if env("WASSAT_PROFILE") == "1"
    wassat_prof_note("windmill_order points=[n] steps=[steps] sectors=[meta[2]] nodes=[meta[3]] hit=[hit] timeout=[meta[5]]")
  return nil unless hit
  odd = 0
  d = 0
  while d < steps
    odd += 1 if (widths[d] & 1) != 0
    d += 1
  odd = meta[11] if meta[2] == 1
  model = wassat_residual_model(formula,values,deadline)
  return nil if model == nil
  {"lane": "windmill_order", "model": model, "meta": [n,steps,odd,meta[3]]}
