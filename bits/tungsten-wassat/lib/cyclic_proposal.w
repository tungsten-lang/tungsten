# SAT-only circular labelling before the general solver allocates its arenas.
# The compact parser has no length vector. Read either representation once,
# keeping implications at the front and exclusions at the back of one buffer.
# Columns in encounter order also give a matrix after variable renumbering.
use cyclic_decode
use label_swaps

-> wassat_cycle_collect(lits, offs, lens, short_lits, short_offs, n, nv, nc,
                        cells, pairs, m, deadline) (i64[] i64[] i64[] i32[] i32[] i64 i64 i64 i32[] i32[] i64[] i64) bool
  compact = short_offs.size != 0
  if compact
    return false if short_offs.size <= nc
  else
    return false if offs.size < nc || lens.size < nc
  limit = (compact ? short_lits.size : lits.size) ## i64
  count = 0 ## i64
  front = 0 ## i64
  back = pairs.size ## i64
  ci = 0 ## i64
  while ci < nc
    if (ci & 65535) == 0
      return false if clock_ms() >= deadline || (ci != 0 && count == 0)
    off = (compact ? short_offs[ci] : offs[ci]) ## i64
    k = (compact ? short_offs[ci+1] - off : lens[ci]) ## i64
    return false if k < 1 || k > n || off < 0 || off > limit - k
    a = (compact ? short_lits[off] : lits[off]) ## i64
    return false if a == 0 || a < -nv || a > nv
    if k == n
      return false if count >= n
      j = 0 ## i64
      while j < n
        x = (compact ? short_lits[off+j] : lits[off+j]) ## i64
        return false if x <= 0 || x > nv
        cells[j*n+count] = x
        j += 1
      count += 1
    elsif k == 2
      b = (compact ? short_lits[off+1] : lits[off+1]) ## i64
      return false if b == 0 || b < -nv || b > nv
      if a < 0 && b < 0
        back -= 2
        pairs[back] = -a
        pairs[back+1] = -b
      elsif a < 0 || b < 0
        pairs[front] = a < 0 ? -a : -b
        pairs[front+1] = a > 0 ? a : b
        front += 2
    elsif k == 1
      return false if a > 0
      m[6] = -a
    ci += 1
  m[4] = front
  m[5] = back
  count == n && back < pairs.size

# A row-local flag represents some subset of its row's labels. Propagate
# interval endpoints along the implication DAG. A mixed flag cannot recover
# an edge. Endpoints only suggest a width, never a refutation.
-> wassat_cycle_spans(n, cells, pairs, owner, lo, hi, matrix, m, deadline) (i64 i32[] i32[] i32[] i32[] i32[] i8[] i64[] i64) bool
  i = 0 ## i64
  while i < cells.size
    v = cells[i] ## i64
    return false if owner[v] != 0
    owner[v] = i / n + 1
    lo[v] = i%n
    hi[v] = i%n
    i += 1
  pass = 0 ## i64
  changed = true
  while pass < 8 && changed
    changed = false
    i = 0
    while i < m[4]
      return false if (i & 131071) == 0 && clock_ms() >= deadline
      a = pairs[i] ## i64
      b = pairs[i+1] ## i64
      if owner[a] != 0 && owner[b] >= 0
        if owner[b] == 0
          owner[b] = owner[a]
          lo[b] = lo[a]
          hi[b] = hi[a]
          changed = true
        elsif owner[a] != owner[b]
          owner[b] = -1
          changed = true
        else
          if lo[a] < lo[b]
            lo[b] = lo[a]
            changed = true
          if hi[a] > hi[b]
            hi[b] = hi[a]
            changed = true
      i += 2
    pass += 1
  return false if changed
  width = 0 ## i64
  ne = 0 ## i64
  i = m[5]
  while i < pairs.size
    return false if (i & 131071) == 0 && clock_ms() >= deadline
    a = pairs[i] ## i64
    b = pairs[i+1] ## i64
    u = owner[a]-1 ## i64
    v = owner[b]-1 ## i64
    if u >= 0 && v >= 0 && u != v
      key = (u < v ? u*n+v : v*n+u) ## i64
      if matrix[key] == 0
        ne += 1
        matrix[key] = 1
      # cost with width n is the complement of circular distance.
      x = n - wassat_cycle_cost(lo[a], hi[b], n, n) ## i64
      y = n - wassat_cycle_cost(hi[a], lo[b], n, n) ## i64
      width = x+1 if x >= width
      width = y+1 if y >= width
    i += 2
  m[1] = n
  m[2] = ne
  m[3] = width
  ne > 0 && ne <= 32*n && width >= 2 && width <= n / 2

-> wassat_cycle_anneal(n, width, left, right, heads, occ, perm, m, deadline, stop, worker) (i64 i64 i32[] i32[] i32[] i32[] i32[] i64[] i64 i64[] i64) bool
  adj = i32[occ.size]
  cost = i32[n]
  at = i32[n]
  rng = i64[1]
  rng[0] = worker+1
  u = 0 ## i64
  while u < n
    cost[u] = wassat_cycle_cost(0,u,width,n)
    t = heads[u] ## i64
    while t < heads[u+1]
      e = occ[t] ## i64
      adj[t] = left[e] ^ right[e] ^ u
      t += 1
    u += 1
  steps = 3000000*(1+worker) ## i64
  heat = (width*10 < n ? ~0.15 : ~0.25) * width ## f64
  colored = worker == 0 && width*10 >= n
  round = 0 ## i64
  while round < 3
    score = 0 ## i64
    if colored && round < 2 && wassat_cycle_color_order(n,heads,adj,at,rng,stop,deadline)
      score = wassat_label_refine(n,heads,adj,perm,cost,at,rng,steps / 2,~4.0,stop,deadline,m)
    else
      score = wassat_label_swaps(n,heads,adj,perm,cost,at,rng,steps,heat,stop,deadline,m)
    return false if score < 0
    return true if score == 0
    if score <= n / 4 && clock_ms() < deadline
      ne = left.size ## i64
      stats = i64[26]
      hit = wassat_cycle_trial_mode(n,ne,width,left,right,heads,occ,perm,
        i32[n],i32[ne],i32[ne],i32[ne],rng,stats,stop,deadline,1,4096,0,stats,1)
      m[8] += stats[7]
      return true if hit == 1
    round += 1
  false

# Each trajectory owns its permutation and counters. Only the winner
# copies its labels, and the coordinator waits for every join before lift.
-> wassat_cycle_trajectory(n, width, left, right, heads, occ, perm, m, deadline, stop, worker)
  trial = i32[n]
  stats = i64[24]
  if wassat_cycle_anneal(n,width,left,right,heads,occ,trial,stats,deadline,stop,worker)
    if wassat_stop_publish(stop,1) == 1
      i = 0
      while i < n
        perm[i] = trial[i]
        i += 1
      m[7] = stats[7]
      m[8] = stats[8]
  0

-> wassat_cycle_trajectories(n, width, left, right, heads, occ, perm, m, deadline)
  stop = i64[2]
  if System.cpu_count < 2 || wassat_sequential?
    return wassat_cycle_anneal(n,width,left,right,heads,occ,perm,m,deadline,stop,0)
  long = Thread.new -> wassat_cycle_trajectory(n,width,left,right,heads,occ,perm,m,deadline,stop,1)
  wassat_cycle_trajectory(n,width,left,right,heads,occ,perm,m,deadline,stop,0)
  z = long.join
  wassat_stop_status(stop) == 1

-> wassat_cycle_proposal(formula, n, deadline)
  return nil if n < 4 || n > WASSAT_CYCLE_MAX_N
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if nv < n*n || nv > 6*n*n || nv > 2000000 || nc < n || nc > 20000000
  return nil if clock_ms() >= deadline
  scratch = 8*nc + 22*(nv+1) + 8*n*n + 1048576
  return nil if scratch > wassat_cycle_memory_limit(env("TUNGSTEN_MEMORY_LIMIT")) / 4
  m = i64[24]
  pairs = i32[2*nc]
  cells = i32[n*n]
  if formula["flat_lits_bits"] == 32
    return nil unless formula["offs_sentinel"] == true
    ok = wassat_cycle_collect(i64[0], i64[0], i64[0], formula["flat_lits"], formula["flat_offs"], n, nv, nc, cells, pairs, m, deadline)
  else
    ok = wassat_cycle_collect(formula["flat_lits"], formula["flat_offs"], formula["flat_lens"], i32[0], i32[0], n, nv, nc, cells, pairs, m, deadline)
  return nil unless ok
  matrix = i8[n*n]
  owner = i32[nv+1]
  return nil unless wassat_cycle_spans(n,cells,pairs,owner,i32[nv+1],i32[nv+1],matrix,m,deadline)
  ne = m[2]
  left = i32[ne]
  right = i32[ne]
  heads = i32[n+1]
  occ = i32[2*ne]
  wassat_cycle_graph(n,matrix,left,right,heads,occ,i32[n])
  perm = i32[n]
  if wassat_cycle_order(n,ne,m[3],left,right,heads,matrix,perm,m,i64[8],i64[2],deadline) != 1
    return nil unless wassat_cycle_trajectories(n,m[3],left,right,heads,occ,perm,m,deadline)
  # Rotate a symmetry-breaking row to the first column. Reconstruct flags
  # by forward implication, then require every original clause to hold.
  shift = 0
  anchor = owner[m[6]]
  shift = perm[anchor-1] if anchor > 0
  model = i64[nv]
  i = 0
  while i < nv
    model[i] = -1-i
    i += 1
  i = 0
  while i < n
    v = cells[i*n+(perm[i]+n-shift)%n]
    model[v-1] = v
    i += 1
  changed = true
  pass = 0
  while pass < 8 && changed
    return nil if clock_ms() >= deadline
    changed = false
    i = 0
    while i < m[4]
      v = pairs[i+1]
      if model[pairs[i]-1] > 0 && model[v-1] < 0
        model[v-1] = v
        changed = true
      i += 2
    pass += 1
  return nil unless wassat_model_satisfies?(formula,model)
  { "lane": "cyclic_proposal", "model": model, "meta": m }
