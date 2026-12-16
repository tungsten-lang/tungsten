# Circular labelling before the general solver allocates its arenas.
# The compact parser has no length vector. Read either representation once,
# keeping implications at the front and exclusions at the back of one buffer.
# Columns in encounter order also give a matrix after variable renumbering.
use cyclic_decode
use label_swaps
use cyclic_hubs
use cyclic_coloring
use cyclic_quarters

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

-> wassat_cycle_anneal(n, width, left, right, heads, occ, perm, m, deadline, stop, worker, project) (i64 i64 i32[] i32[] i32[] i32[] i32[] i64[] i64 i64[] i64 bool) bool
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
  if worker == 0 && n >= 128 && wassat_hub_order(n,width,heads,adj,perm,cost,at,stop,deadline,m)
    return true
  if project && n >= 128 && wassat_cycle_color_refine(n,width,left,right,heads,adj,perm,cost,at,stop,deadline,m)
    return true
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
-> wassat_cycle_trajectory(n, width, left, right, heads, occ, perm, m, deadline, stop, worker, project)
  trial = i32[n]
  stats = i64[24]
  if wassat_cycle_anneal(n,width,left,right,heads,occ,trial,stats,deadline,stop,worker,project)
    if wassat_stop_publish(stop,1) == 1
      i = 0
      while i < n
        perm[i] = trial[i]
        i += 1
      m[7] = stats[7]
      m[8] = stats[8]
  0

-> wassat_cycle_trajectories(n, width, left, right, heads, occ, perm, m, deadline, project)
  stop = i64[2]
  if System.cpu_count < 2 || wassat_sequential?
    return wassat_cycle_anneal(n,width,left,right,heads,occ,perm,m,deadline,stop,0,project)
  long = Thread.new -> wassat_cycle_trajectory(n,width,left,right,heads,occ,perm,m,deadline,stop,1,false)
  wassat_cycle_trajectory(n,width,left,right,heads,occ,perm,m,deadline,stop,0,project)
  z = long.join
  wassat_stop_status(stop) == 1

# Every bit starts at a literal in a checked positive column. Propagate
# only through original (-a,b) clauses. One pass in clause order can miss
# implications but never invents one. Span endpoints do not enter the proof.
-> wassat_cycle_gathered_bound(n,k,owner,cells,pairs,front,back,needed,proof,stop,deadline) (i64 i64 i32[] i32[] i32[] i64 i64 i8[] i64[] i64[] i64) i64
  words = (n+63) / 64 ## i64
  nv = owner.size-1 ## i64
  support = i64[(nv+1)*words]
  # Number each row's flags locally so one small table can serve every
  # pair of rows. Reserve the first n slots for the primary variables.
  slot = i32[nv+1]
  counts = i32[n]
  links = i32[pairs.size / 2]
  arrows = i32[n]
  groups = i32[n*n]
  one = 1 ## i64
  i = 0 ## i64
  while i < n*n
    v = cells[i] ## i64
    return 0 if owner[v] != i / n + 1
    col = i%n ## i64
    slot[v] = col+1
    support[v*words+col/64] = one << (col & 63)
    i += 1
  largest = n ## i64
  v = 1
  while v <= nv
    return 0 if (v & 65535) == 0 && wassat_cycle_bound_poll(proof,stop,deadline) != 0
    x = owner[v]-1 ## i64
    if x >= 0 && slot[v] == 0
      counts[x] += 1
      slot[v] = n+counts[x]
      largest = slot[v] if slot[v] > largest
    v += 1
  return 0 if largest > 32*n
  i = 0
  while i < front
    return 0 if (i & 8191) == 0 && wassat_cycle_bound_poll(proof,stop,deadline) != 0
    a = pairs[i] ## i64
    b = pairs[i+1] ## i64
    if owner[a] > 0 && owner[a] == owner[b]
      x = owner[a]-1
      links[i / 2] = arrows[x]
      arrows[x] = i+1
      w = 0 ## i64
      while w < words
        support[b*words+w] |= support[a*words+w]
        w += 1
      proof[14] += words; proof[15] += words
    i += 2
  i = back
  while i < pairs.size
    return 0 if (i & 8191) == 0 && wassat_cycle_bound_poll(proof,stop,deadline) != 0
    x = owner[pairs[i]]-1
    y = owner[pairs[i+1]]-1 ## i64
    if x >= 0 && y >= 0
      key = (x < y ? x*n+y : y*n+x) ## i64
      if x == y || needed[key] != 0
        links[i / 2] = groups[key]
        groups[key] = i+1
    i += 2

  # (-a,-b) excludes all labels reaching b whenever a holds. Propagate
  # those exclusions backwards over (-p,a) once per flag, instead of
  # expanding the Cartesian product of the flags' label sets.
  cover = i64[largest*words]
  required = i64[n*words]
  wassat_cycle_bound_close(n,k,words,required)
  x = 0
  while x < n
    y = x
    while y < n
      if x == y || needed[x*n+y] != 0
        return 0 if wassat_cycle_bound_poll(proof,stop,deadline) != 0
        i = 0
        while i < (n+counts[x])*words
          cover[i] = 0
          i += 1
        i = groups[x*n+y]-1
        while i >= 0
          a = pairs[i]; b = pairs[i+1]
          if owner[a] > owner[b]
            tmp = a ## i64
            a = b; b = tmp
          base = (slot[a]-1)*words ## i64
          w = 0
          while w < words
            cover[base+w] |= support[b*words+w]
            w += 1
          if x == y
            base = (slot[b]-1)*words
            w = 0
            while w < words
              cover[base+w] |= support[a*words+w]
              w += 1
          proof[14] += words
          return 0 if proof[14] >= proof[23] && wassat_cycle_bound_poll(proof,stop,deadline) != 0
          i = links[i / 2]-1
        i = arrows[x]-1
        while i >= 0
          dst = (slot[pairs[i]]-1)*words ## i64
          src = (slot[pairs[i+1]]-1)*words ## i64
          w = 0
          while w < words
            cover[dst+w] |= cover[src+w]
            w += 1
          proof[14] += words
          return 0 if proof[14] >= proof[23] && wassat_cycle_bound_poll(proof,stop,deadline) != 0
          i = links[i / 2]-1
        return 0 unless wassat_cycle_bound_complete(n,words,x==y,cover,required,proof,stop,deadline)
        if x == y
          proof[18] += 1
        else
          proof[19] += 1
      y += 1
    x += 1
  return 0 if proof[18] != n || proof[19] != proof[5] || wassat_cycle_bound_poll(proof,stop,deadline) != 0
  proof[0] = -1
  -1

# A DRAT count of occupied labels needs explicit column exclusions.
# Reuse the row verifier with the primary matrix transposed, tracing
# only flags reached from a single column.
-> wassat_cycle_column_amos(n,nv,cells,pairs,front,back,stop,deadline) (i64 i64 i32[] i32[] i64 i64 i64[] i64) bool
  transposed = i32[n*n]; owner = i32[nv+1]
  i = 0 ## i64
  while i < n*n
    v = cells[i] ## i64
    transposed[(i%n)*n+i / n] = v
    owner[v] = i%n+1
    i += 1
  i = 0
  while i < front
    a = pairs[i] ## i64
    b = pairs[i+1] ## i64
    if owner[a] > 0
      owner[b] = owner[a] if owner[b] == 0
      owner[b] = -1 if owner[b] != owner[a]
    i += 2
  wassat_cycle_gathered_bound(n,1,owner,transposed,pairs,front,back,i8[n*n],i64[24],stop,deadline) == -1

-> wassat_cycle_proposal(formula, n, deadline, project = true, allow_bound = false, bound_only = false)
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
  if allow_bound && env("WASSAT_CYCLIC_BOUND") != "0"
    proof = i64[24]; stop = i64[4]; needed = i8[n*n]
    candidate = 0
    if env("WASSAT_CYCLIC_CLIQUE") != "0"
      candidate = wassat_cycle_bound_clique(n,m[3],matrix,heads,needed,proof,stop,deadline)
    if candidate == 0 && 2*(n-2*m[3])+1 < n
      if bound_only
        candidate = wassat_cycle_ball_excess(n,m[3],left,right,heads,occ,needed,proof,stop,deadline,20)
      if candidate == 0
        candidate = wassat_cycle_bound_ball(n,m[3],left,right,heads,occ,needed,proof,stop,deadline)
    if candidate == 0 && env("WASSAT_CYCLIC_QUARTERS") != "0"
      candidate = wassat_cycle_bound_quarters(n,m[3],left,right,heads,occ,needed,proof,stop,deadline)
    if candidate == 1
      words = (n+63)/64
      extra = (8*words+4)*(nv+1)+4*nc+6*n*n+8*33*n*words+128*n
      if scratch+extra <= wassat_cycle_memory_limit(env("TUNGSTEN_MEMORY_LIMIT"))/4
        status = wassat_cycle_gathered_bound(n,m[3],owner,cells,pairs,m[4],m[5],needed,proof,stop,deadline)
        if env("WASSAT_PROFILE") == "1"
          wassat_prof_note("early.cyclic_bound status=[status] vertices=[proof[3]] capacity=[proof[4]] row_amos=[proof[18]] edges=[proof[19]] work=[proof[14]] stop=[proof[22]]")
        if status == -1
          if bound_only
            if proof[2] != -1
              return nil unless wassat_cycle_column_amos(n,nv,cells,pairs,m[4],m[5],stop,deadline)
            if proof[2] == -2
              return {"cells": cells, "edges": needed, "gap": m[3], "meta": proof, "pairs": pairs,
                      "owner": owner, "front": m[4], "back": m[5], "left": left, "right": right,
                      "heads": heads, "occ": occ}
            return {"cells": cells, "edges": needed, "gap": m[3], "meta": proof}
          return {"lane": "cyclic_bound", "meta": proof}
  return nil if bound_only
  perm = i32[n]
  if wassat_cycle_order(n,ne,m[3],left,right,heads,matrix,perm,m,i64[8],i64[2],deadline) != 1
    return nil unless wassat_cycle_trajectories(n,m[3],left,right,heads,occ,perm,m,deadline,project)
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
