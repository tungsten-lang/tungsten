# Search a small set of guard variables instead of walking the individual
# witnesses in large disjunctions. A guard g can require at least one of
# x,y,... via (-g x y ...), and forbid witnesses via (-g -z). Other
# constraints, including any cost bound, are left to residual solving.
use residual_model
use xorshift

# Index guards that occur on multiple demands and have exclusions.
# Positive binary occurrences suggest a benefit for enabling a guard,
# e.g. the number of equal-cost copies fed to a cardinality constraint.
-> wassat_demand_guards(lits, offs, lens, guards, ids, gain) (i64[] i64[] i64[] i32[] i32[] i32[]) i64
  uses = i32[ids.size]
  excludes = i8[ids.size]
  ci = 0 ## i64
  while ci < guards.size
    at = offs[ci] ## i64
    size = lens[ci] ## i64
    if size == 2 && lits[at] < 0 && lits[at+1] < 0
      excludes[-lits[at]] = 1
      excludes[-lits[at+1]] = 1
    elsif size >= 4 && size <= 128
      g = 0 ## i64
      j = 0 ## i64
      while j < size
        p = lits[at+j] ## i64
        if p < 0
          if g != 0
            g = 0
            break
          g = -p
        j += 1
      if g > 0
        guards[ci] = g
        uses[g] += 1
    ci += 1
  n = 0 ## i64
  v = 1 ## i64
  while v < ids.size
    if uses[v] >= 2 && excludes[v] != 0
      n += 1
      return 0 if n > gain.size
      ids[v] = n
    v += 1
  return 0 if n < 2
  ci = 0
  while ci < guards.size
    if lens[ci] == 2
      at = offs[ci]
      a = lits[at] ## i64
      b = lits[at+1] ## i64
      if a > 0 && b > 0
        gain[ids[a]-1] += 1 if ids[a] != 0
        gain[ids[b]-1] += 1 if ids[b] != 0
    ci += 1
  i = 0 ## i64
  while i < n
    gain[i] = 1 if gain[i] == 0
    i += 1
  n

# One mask per witness lists the guards that disable it. Within each
# demand keep only inclusion-minimal masks. A zero mask means that the
# demand always has support in this relaxation.
-> wassat_demand_masks(lits, offs, lens, guards, ids, block, used, owner, start, options) (i64[] i64[] i64[] i32[] i32[] i64[] i8[] i32[] i32[] i64[]) i64
  ci = 0 ## i64
  while ci < guards.size
    if lens[ci] == 2
      a = -lits[offs[ci]] ## i64
      b = -lits[offs[ci]+1] ## i64
      if a > 0 && b > 0
        block[b] |= 1 << (ids[a]-1) if ids[a] > 0
        block[a] |= 1 << (ids[b]-1) if ids[b] > 0
    ci += 1
  count = 0 ## i64
  ci = 0
  while ci < guards.size
    id = ids[guards[ci]] ## i64
    if id > 0
      base = start[count] ## i64
      top = base ## i64
      j = 0 ## i64
      while j < lens[ci]
        p = lits[offs[ci]+j] ## i64
        if p > 0
          return 0 if ids[p] != 0
          used[p] = 1
          mask = block[p] ## i64
          at = base ## i64
          while at < top
            common = options[at] & mask ## i64
            break if common == options[at]
            if common == mask
              top -= 1
              options[at] = options[top]
            else
              at += 1
          if at == top
            options[top] = mask
            top += 1
        j += 1
      if top > base && options[base] != 0
        owner[count] = id-1
        count += 1
        start[count] = top
    ci += 1
  count

# Compute all one-flip changes in one pass. A broken demand can be
# repaired by removing its guard or the sole blocker of any witness.
# To break a supported demand one added guard must block every live
# witness, hence the intersection. An inactive demand only matters
# when its own guard is added, including that guard's own exclusions.
-> wassat_demand_delta(active, count, owner, start, options, delta) (i64 i64 i32[] i32[] i64[] i32[]) i64
  i = 0 ## i64
  while i < delta.size
    delta[i] = 0
    i += 1
  bad = 0 ## i64
  i = 0
  while i < count
    id = owner[i] ## i64
    flag = 1 << id ## i64
    enabled = (active & flag) != 0
    repair = flag ## i64
    common = -1 ## i64
    j = start[i] ## i64
    while j < start[i+1]
      blockers = options[j] & (active | flag) ## i64
      if blockers == 0
        common &= options[j]
        break if common == 0 || !enabled
      elsif (blockers & (blockers-1)) == 0
        repair |= blockers
      j += 1
    if common == -1
      if enabled
        bad += 1
        while repair != 0
          delta[ctz(repair)] -= 1
          repair &= repair-1
      else
        delta[id] += 1
    elsif enabled
      while common != 0
        delta[ctz(common)] += 1
        common &= common-1
    i += 1
  bad

# Resume a tabu walk after each improvement. Varying the penalty lets
# the search trade a temporary violation for higher-weight guards.
-> wassat_demand_walk(n, count, owner, start, options, gain, delta, tabu, rng, state, deadline) (i64 i64 i32[] i32[] i64[] i32[] i32[] i32[] i64[] i64[] i64) bool
  active = state[0] ## i64
  value = state[1] ## i64
  penalty = state[2] ## i64
  step = state[3] ## i64
  while step < 20000
    return false if (step & 31) == 0 && clock_ms() >= deadline
    step += 1
    bad = wassat_demand_delta(active,count,owner,start,options,delta) ## i64
    if bad == 0 && value > state[4]
      state[0] = active
      state[1] = value
      state[2] = penalty
      state[3] = step-1
      state[4] = value
      return true
    penalty = 2+((wassat_xorshift32(rng)*12)>>32) if step%10 == 0
    best = -1 ## i64
    best_score = -1000000000000 ## i64
    move = 0 ## i64
    j = 0 ## i64
    while j < n
      change = (active & (1 << j)) == 0 ? gain[j] : -gain[j] ## i64
      if tabu[j] < step || (bad+delta[j] == 0 && value+change > state[4])
        score = 30*(change-penalty*delta[j])+((wassat_xorshift32(rng)*50)>>32) ## i64
        if score > best_score
          best = j
          best_score = score
          move = change
      j += 1
    return false if best < 0
    tabu[best] = step+3+((wassat_xorshift32(rng)*7)>>32)
    value += move
    active ^= 1 << best
  false

-> wassat_guarded_demand_model(formula, deadline, work)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  nl = formula["flat_nlits"]
  return nil if nv > 100000 || nc > 1000000 || nl > 8000000 || clock_ms() >= deadline
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  guards = i32[nc]
  ids = i32[nv+1]
  gain = i32[60]
  n = wassat_demand_guards(lits,offs,lens,guards,ids,gain)
  return nil if n == 0
  owner = i32[nc]
  start = i32[nc+1]
  options = i64[nl]
  block = i64[nv+1]
  used = i8[nv+1]
  count = wassat_demand_masks(lits,offs,lens,guards,ids,block,used,owner,start,options)
  return nil if count < n
  work[0] = n
  work[1] = count
  delta = i32[n]
  tabu = i32[n]
  rng = i64[1]
  rng[0] = 1
  state = i64[5]
  state[2] = 7
  while wassat_demand_walk(n,count,owner,start,options,gain,delta,tabu,rng,state,deadline)
    return nil if clock_ms() >= deadline
    work[2] = state[3]
    work[3] = state[4]
    # Offer the largest witness set permitted by the selected guards.
    # Only replay of a complete model on the original CNF can succeed.
    active = state[0]
    values = i8[nv+1]
    v = 1
    while v <= nv
      if ids[v] > 0
        values[v] = (active & (1 << (ids[v]-1))) != 0 ? 1 : -1
      elsif used[v] != 0
        values[v] = (active & block[v]) == 0 ? 1 : -1
      v += 1
    model = wassat_residual_model(formula,values,deadline)
    return model if model != nil
  nil
