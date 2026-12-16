# A small hitting set with a comparator counter. Prove the bound on
# selected vertices by summing local Boolean inequalities, then look
# for a large independent set among the vertices left unselected.
#
# Infer the roles of a comparator from clause widths. Only its truth
# table licenses the inequality sum(inputs) <= sum(outputs) + slack.
# Truncated comparators can have nonzero slack.
-> wassat_even_comparator(lits,offs,lens,ci,nc,bal,wires,signs,scope,state) (i64[] i64[] i64[] i64 i64 i32[] i32[] i64[] i64[] i64[]) i64
  inputs = 2 ## i64
  outputs = 0 ## i64
  count = 0 ## i64
  start = offs[ci] ## i64
  if lens[ci] == 3 && lits[start] < 0 && ci+8 <= nc && lens[ci+1] == 2 && lens[ci+3] == 2 && lens[ci+4] == 4
    inputs = 3
    outputs = 1
    count = 8
    wires[3] = lits[offs[ci+4]].abs
  elsif lens[ci] == 3 && ci+3 < nc
    outputs = 1
    count = 3
    wires[2] = lits[start].abs
    start += 1
    # Consecutive ANDs can each be missing the high output. Only
    # merge with an OR, whose output literal has the opposite sign.
    if lens[ci+3] == 3 && lits[offs[ci+3]] < 0
      outputs = 2
      count = 6
      wires[3] = lits[offs[ci+3]].abs
  elsif lens[ci] == 2
    count = 1
    if ci+10 < nc && lens[ci+1] == 2 && lens[ci+2] == 2 && lens[ci+3] == 4
      inputs = 3
      outputs = 3
      count = 14
      start = offs[ci+3]+1
      wires[3] = lits[offs[ci]].abs
      wires[4] = lits[offs[ci+4]].abs
      wires[5] = lits[offs[ci+10]].abs
    elsif ci+1 < nc && lens[ci+1] == 3 && lits[offs[ci+1]] < 0
      count = 4
      outputs = 1
      wires[2] = lits[offs[ci+1]].abs
  return -1 if count == 0 || ci+count > nc
  size = inputs+outputs ## i64
  j = 0 ## i64
  while j < size
    wires[j] = lits[start+j].abs if j < inputs
    k = 0 ## i64
    while k < j
      return -1 if wires[j] == wires[k]
      k += 1
    j += 1
  j = 0
  while j < count
    signs[j] = 0
    scope[j] = 0
    k = offs[ci+j]
    while k < offs[ci+j]+lens[ci+j]
      x = lits[k] ## i64
      p = 0 ## i64
      while p < size && wires[p] != x.abs
        p += 1
      return -1 if p == size || (scope[j] & (1 << p)) != 0
      scope[j] |= 1 << p
      signs[j] |= 1 << p if x < 0
      k += 1
    j += 1
  slack = 0 ## i64
  mask = 0 ## i64
  while mask < (1 << size)
    j = 0
    while j < count && (mask & scope[j]) != signs[j]
      j += 1
    if j == count
      diff = popcount(mask & ((1 << inputs)-1))-popcount(mask >> inputs) ## i64
      slack = diff if diff > slack
    mask += 1
  state[1] += slack
  if state.size >= 8
    state[6] = inputs
    state[7] = outputs
  j = 0
  while j < size
    bal[wires[j]] += (j < inputs ? 1 : -1)
    j += 1
  ci+count

# Recover a balanced two-coloring from the nullspace of the incidence
# matrix over GF(2). Each edge is monochromatic or splits two and two.
-> wassat_even_color(edges,n) (i64[] i64) i64
  pivots = i64[n]
  i = 0 ## i64
  while i < edges.size
    row = edges[i] ## i64
    while row != 0
      p = ctz(row) ## i64
      if pivots[p] == 0
        pivots[p] = row
        break
      row ^= pivots[p]
    i += 1
  free = 0 ## i64
  i = 0
  while i < n
    free |= 1 << i if pivots[i] == 0
    i += 1
  return 0 if popcount(free) > 10
  choice = free ## i64
  best = 0 ## i64
  fewest = edges.size+1 ## i64
  while choice != 0
    color = choice ## i64
    i = n-1
    while i >= 0
      color |= 1 << i if (popcount(color & pivots[i]) & 1) != 0
      i -= 1
    # Prefer more local constraints to prune both enumeration orders.
    if popcount(color) == n / 2
      mixed = 0 ## i64
      i = 0
      while i < edges.size
        part = edges[i] & color ## i64
        mixed += 1 if part != 0 && part != edges[i]
        i += 1
      if mixed < fewest
        best = color
        fewest = mixed
    choice = (choice-1) & free
  best

# True means a completion is possible OR search was interrupted. Only
# an exhausted search can refute. Branch on a maximum-degree vertex of
# the remaining binary conflicts, updating monochromatic edges on entry.
-> wassat_even_finish(picked,cand,more,adj,heads,bad,state) (i64 i64 i64 i64[] i32[] i64[] i64[]) bool
  return true if more <= 0
  rem = popcount(cand) ## i64
  return false if rem < more
  state[3] += 1
  return true if (state[3] & 65535) == 0 && clock_ms() >= state[4]
  v = 0 ## i64
  best = -1 ## i64
  bits = cand ## i64
  while bits != 0
    u = ctz(bits) ## i64
    degree = popcount(cand & adj[u]) ## i64
    if degree > best
      best = degree
      v = u
    bits &= bits-1
  return false if rem == more && best > 0
  cand ^= 1 << v
  allowed = cand & (-1 ^ adj[v]) ## i64
  j = heads[2*v] ## i64
  while j < heads[2*v+2]
    rest = bad[j] & (-1 ^ picked) ## i64
    break if rest == 0
    allowed &= (-1 ^ rest) if (rest & (rest-1)) == 0
    j += 1
  if j == heads[2*v+2] && wassat_even_finish(picked | (1 << v),allowed,more-1,adj,heads,bad,state)
    return true
  rem > more && wassat_even_finish(picked,cand,more,adj,heads,bad,state)

# For each legal first side, a mixed edge forbids its second pair
# exactly when both of its first vertices are present.
-> wassat_even_first(picked,cand,other,must,heads,bad,cross,adj,state) (i64 i64 i64 i64 i32[] i64[] i64[] i64[] i64[]) bool
  return false if popcount(cand) < must
  state[3] += 1
  return true if (state[3] & 65535) == 0 && clock_ms() >= state[4]
  if cand == 0
    state[2] += 1
    i = 0 ## i64
    while i < adj.size
      adj[i] = 0
      i += 1
    i = 0
    while i < state[5]
      if (cross[i] & picked) == cross[i]
        pair = cross[i+1] ## i64
        a = ctz(pair) ## i64
        b = ctz(pair & (pair-1)) ## i64
        adj[a] |= 1 << b
        adj[b] |= 1 << a
      i += 2
    return wassat_even_finish(0,other,state[0]-state[1]-popcount(picked),adj,heads,bad,state)
  v = ctz(cand) ## i64
  cand &= cand-1
  if wassat_even_first(picked,cand,other,must,heads,bad,cross,adj,state)
    return true
  j = heads[2*v] ## i64
  while j < heads[2*v+1]
    return false if (bad[j] & picked) == bad[j]
    j += 1
  wassat_even_first(picked | (1 << v),cand,other,must-1,heads,bad,cross,adj,state)

# Distribute eight prefix choices among workers. Cycling through
# submasks visits each prefix once. Skip a prefix only if it contains
# an entire forbidden edge. A missing completion flag always declines.
-> wassat_even_worker(side,other,must,heads,bad,cross,edges,state,worker,stride,results)
  Thread.new ->
    local = i64[6]
    local[0] = state[0]; local[1] = state[1]
    local[4] = state[4]; local[5] = state[5]
    adj = i64[state[0]]
    rest = side ## i64
    j = 0 ## i64
    while j < 8
      rest &= rest-1
      j += 1
    prefix = side ^ rest ## i64
    chosen = prefix ## i64
    part = 0 ## i64
    while true
      if part == worker
        j = 0
        while j < edges.size && (edges[j] & chosen) != edges[j]
          j += 1
        if j == edges.size && wassat_even_first(chosen,rest,other,must-popcount(chosen),heads,bad,cross,adj,local)
          break
      if chosen == 0
        results[worker*8] = 1
        break
      chosen = (chosen-1) & prefix
      part = (part+1)%stride
    results[worker*8+1] = local[2]
    results[worker*8+2] = local[3]
    0

-> wassat_even_exhausted(side,other,must,heads,bad,cross,edges,state)
  workers = 1
  if popcount(side) >= 24 && env("WASSAT_SEQUENTIAL") != "1"
    workers = System.cpu_count
    workers = 5 if workers > 5
  if workers <= 1
    return !wassat_even_first(0,side,other,must,heads,bad,cross,i64[state[0]],state)
  results = i64[workers*8]
  handles = []
  i = 0
  while i < workers
    handles.push(wassat_even_worker(side,other,must,heads,bad,cross,edges,state,i,workers,results))
    i += 1
  handles.each -> (handle)
    z = handle.join
  i = 0
  while i < workers
    return false if results[8*i] != 1
    state[2] += results[8*i+1]
    state[3] += results[8*i+2]
    i += 1
  true

-> wassat_even_impossible(edges,all,state) (i64[] i64 i64[]) bool
  n = state[0] ## i64
  side = wassat_even_color(edges,n) ## i64
  return false if side == 0
  heads = i32[2*n+1]; bad = i64[4*edges.size]; cross = i64[2*edges.size]
  # Order each incidence list with edges ending here first. Ascending
  # enumeration needs only that prefix. The second side can branch in
  # any order and therefore needs the entire list.
  i = 0 ## i64
  while i < n
    part = 0 ## i64
    while part < 2
      slot = 2*i+part+1 ## i64
      heads[slot] = heads[slot-1]
      j = 0 ## i64
      while j < edges.size
        e = edges[j] ## i64
        half = e & side ## i64
        if (half == 0 || half == e) && (e & (1 << i)) != 0 && ((e >> i) == 1) == (part == 0)
          bad[heads[slot]] = e ^ (1 << i)
          heads[slot] += 1
        j += 1
      part += 1
    i += 1
  # Both sides take a turn as the first side.
  need = n-state[1] ## i64
  must = need / 2 ## i64
  turn = 0 ## i64
  while turn < 2
    state[5] = 0
    j = 0
    while j < edges.size
      half = edges[j] & side
      if half != 0 && half != edges[j]
        return false if popcount(half) != 2
        cross[state[5]] = half
        cross[state[5]+1] = edges[j] ^ half
        state[5] += 2
      j += 1
    return false unless wassat_even_exhausted(side,all ^ side,must,heads,bad,cross,edges,state)
    # Any witness missed on this turn takes at most must-1 on this
    # side and therefore at least need-must+1 on the other side.
    side ^= all
    must = need-must+1
    turn += 1
  clock_ms() < state[4]

# State: number of vertices, upper bound, first-side leaves, search
# nodes, deadline, length of the mixed-edge table in words.
-> wassat_even_refute(lits,offs,lens,nv,nc,state,deadline) (i64[] i64[] i64[] i64 i64 i64[] i64) bool
  return false if nv > 8192 || nc < 2 || nc > 32768 || lens[nc-1] != 4
  bal = i32[nv+1]; wires = i32[6]; signs = i64[14]; scope = i64[14]
  i = 0 ## i64
  while i < state.size
    state[i] = 0
    i += 1
  state[4] = deadline
  ci = 0 ## i64
  while ci < nc && lens[ci] != 4
    ci = wassat_even_comparator(lits,offs,lens,ci,nc,bal,wires,signs,scope,state)
    return false if ci < 0
  return false if ci == nc || nc-ci > 1024
  # Cancel all intermediate wires. Each negative coefficient can
  # contribute at most its absolute value, since wires are Boolean.
  all = 0 ## i64
  i = 1
  while i <= nv
    if bal[i] > 0
      return false if state[0] >= 63
      all |= 1 << state[0]
      state[0] += 1
      bal[i] = state[0]
    else
      state[1] -= bal[i]
      bal[i] = 0
    i += 1
  return false if state[1] >= state[0] || state[0] < 4 || clock_ms() >= deadline
  edges = i64[nc-ci]
  j = 0 ## i64
  while ci < nc
    return false if lens[ci] != 4
    k = offs[ci] ## i64
    while k < offs[ci]+4
      x = lits[k] ## i64
      return false if x <= 0 || bal[x] == 0
      edges[j] |= 1 << (bal[x]-1)
      k += 1
    return false if popcount(edges[j]) != 4
    ci += 1
    j += 1
  wassat_even_impossible(edges,all,state)
