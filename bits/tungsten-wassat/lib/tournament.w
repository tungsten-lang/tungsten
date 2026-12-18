# In a tournament every non-transitive set contains a directed triangle.
# Recover a fixed subtournament from implications of triangle indicators,
# then flip arcs to eliminate transitive k-sets. The encoding is a hint
# for a model only. Check every implication and the full original CNF.
use residual_model
use block_csp
use xorshift

-> wassat_tournament_draw(rng, limit) (i64[] i64) i64
  (wassat_xorshift32(rng)*limit) >> 32

# Count transitive k-sets in three successive intervals of a total
# order. Every such set has a unique source, so recurse on its out-
# neighbors, dropping intervals earlier than the chosen source's.
-> wassat_tournament_count(g, k, a, b, c) (i64[] i64 i64 i64 i64) i64
  return 0 if wassat_block_pop64(a|b|c) < k
  t = 0 ## i64
  x = a ## i64
  if k == 2
    p = wassat_block_pop64(a) ## i64
    q = wassat_block_pop64(b) ## i64
    r = wassat_block_pop64(c) ## i64
    t = (p*(p-1)+q*(q-1)+r*(r-1)) / 2
    while x != 0
      t += wassat_block_pop64(g[wassat_block_ctz64(x)] & (b|c))
      x &= x-1
    x = b
    while x != 0
      t += wassat_block_pop64(g[wassat_block_ctz64(x)] & c)
      x &= x-1
    return t
  while x != 0
    adj = g[wassat_block_ctz64(x)] ## i64
    t += wassat_tournament_count(g,k-1,a & adj,b & adj,c & adj)
    x &= x-1
  if wassat_block_pop64(b|c) >= k
    x = b
    while x != 0
      adj = g[wassat_block_ctz64(x)]
      t += wassat_tournament_count(g,k-1,0,b & adj,c & adj)
      x &= x-1
  if wassat_block_pop64(c) >= k
    x = c
    while x != 0
      t += wassat_tournament_count(g,k-1,0,0,c & g[wassat_block_ctz64(x)])
      x &= x-1
  t

# Only sets containing both endpoints change. Common predecessors
# must come before the pair and common successors after it. Flipping
# u -> v exchanges which vertices are eligible to lie between them.
-> wassat_tournament_delta(g, mask, k, u, v) (i64[] i64 i64 i64 i64) i64
  other = mask ^ (1 << u) ^ (1 << v) ## i64
  a = g[u] ## i64
  b = g[v] ## i64
  left = other & ((a|b) ^ -1) ## i64
  right = a & b ## i64
  before = wassat_tournament_count(g,k-2,left,other & a & (b ^ -1),right) ## i64
  wassat_tournament_count(g,k-2,left,other & b & (a ^ -1),right)-before

-> wassat_tournament_conflict(g, rng, order, depth, mask) (i64[] i64[] i64[] i64 i64) bool
  k = order.size-depth ## i64
  return true if k == 0
  return false if wassat_block_pop64(mask) < k
  x = mask ## i64
  while x != 0
    bits = x ## i64
    if k >= 5
      skip = wassat_tournament_draw(rng,wassat_block_pop64(x)) ## i64
      while skip > 0
        bits &= bits-1
        skip -= 1
    v = wassat_block_ctz64(bits) ## i64
    if wassat_tournament_conflict(g,rng,order,depth+1,mask & g[v])
      order[depth] = v
      return true
    x ^= 1 << v
  false

# Tabu tenure prevents immediate reversal unless the move improves
# the global best. Restart with new orientations outside the core.
-> wassat_tournament_search(g, core, k, deadline, work) (i64[] i64 i64 i64 i64[]) bool
  n = g.size ## i64
  mask = (1 << n)-1 ## i64
  rng = i64[1]
  rng[0] = 123
  order = i64[k]
  tabu = i64[n*n]
  best = 100000000 ## i64
  step = 0 ## i64
  while step < 500000 && clock_ms() < deadline
    i = core ## i64
    while i < n
      j = 0 ## i64
      while j < i
        if wassat_tournament_draw(rng,2) == 1
          g[i] |= 1 << j
          g[j] &= ((1 << i) ^ -1)
        else
          g[j] |= 1 << i
          g[i] &= ((1 << j) ^ -1)
        j += 1
      i += 1
    score = wassat_tournament_count(g,k,mask,0,0) ## i64
    stop = step+20000 ## i64
    while step < stop
      return false if (step & 63) == 0 && clock_ms() >= deadline
      best = score if score < best
      work[0] = step
      work[1] = best
      return true if score == 0
      return false unless wassat_tournament_conflict(g,rng,order,0,mask)
      x = -1 ## i64
      y = -1 ## i64
      cost = 100000000 ## i64
      ties = 0 ## i64
      change = 0 ## i64
      i = 0
      while i < k
        j = i+1
        while j < k
          u = order[i] ## i64
          v = order[j] ## i64
          if u >= core || v >= core
            delta = wassat_tournament_delta(g,mask,k,u,v) ## i64
            rank = delta ## i64
            rank += 10000 if tabu[u*n+v] > step && score+delta >= best
            if rank < cost
              cost = rank
              ties = 0
            if rank == cost
              ties += 1
              if wassat_tournament_draw(rng,ties) == 0
                x = u
                y = v
                change = delta
          j += 1
        i += 1
      return false if x < 0
      score += change
      g[x] ^= 1 << y
      g[y] ^= 1 << x
      tabu[x*n+y] = step+5+wassat_tournament_draw(rng,20)
      tabu[y*n+x] = tabu[x*n+y]
      step += 1
  false

# Variables j*(j-1)/2+i+1 encode i -> j, i < j. When a triangle
# implies i -> w and w -> j via two binary clauses, its omitted
# fixed arc must be j -> i. Require every core pair to be covered.
-> wassat_tournament_core(g, lits, offs, lens, nc, nv) (i64[] i64[] i64[] i64[] i64 i64) i64
  n = g.size ## i64
  pairs = n*(n-1) / 2 ## i64
  first = i64[nv+1]
  src = i64[pairs+1]
  dst = i64[pairs+1]
  e = 1 ## i64
  j = 1 ## i64
  while j < n
    i = 0 ## i64
    while i < j
      src[e] = i
      dst[e] = j
      e += 1
      i += 1
    j += 1
  core = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 2
      a = lits[offs[ci]] ## i64
      t = lits[offs[ci]+1] ## i64
      if a < -pairs
        tmp = t ## i64
        t = a
        a = tmp
      return 0 if t >= -pairs || a.abs > pairs
      b = first[-t] ## i64
      if b == 0
        first[-t] = a
      else
        if a < 0
          tmp = a
          a = b
          b = tmp
        return 0 if a <= 0 || b >= 0 || dst[a] != dst[-b]
        u = src[-b] ## i64
        v = src[a] ## i64
        return 0 if u == v || (g[v] & (1 << u)) != 0
        g[u] |= 1 << v
        core = u+1 if u >= core
        core = v+1 if v >= core
    elsif lens[ci] < 3
      return 0
    ci += 1
  count = 0 ## i64
  i = 0
  while i < core
    count += wassat_block_pop64(g[i])
    i += 1
  count == core*(core-1) / 2 ? core : 0

# Enable each indicator whose implications all hold. The remaining
# positive clauses require a cycle somewhere in every forbidden set.
-> wassat_tournament_assign(g, lits, offs, lens, nc, values) (i64[] i64[] i64[] i64[] i64 i8[]) bool
  e = 1 ## i64
  j = 1 ## i64
  while j < g.size
    i = 0 ## i64
    while i < j
      values[e] = (g[i] & (1 << j)) != 0 ? 1 : -1
      i += 1
      e += 1
    j += 1
  i = e
  while i < values.size
    values[i] = 1
    i += 1
  ci = 0 ## i64
  while ci < nc
    if lens[ci] <= 3
      at = offs[ci] ## i64
      last = at+lens[ci] ## i64
      t = 0 ## i64
      satisfied = false
      while at < last
        x = lits[at] ## i64
        if x.abs < e
          satisfied = true if values[x.abs] == (x > 0 ? 1 : -1)
        elsif x > 0 || t > 0
          return false
        else
          t = -x
        at += 1
      return false if t == 0
      values[t] = -1 unless satisfied
    ci += 1
  true

-> wassat_tournament_model(f, width, deadline, work)
  return nil if f["flat_lits_bits"] == 32 || clock_ms() >= deadline
  k = 5
  while k <= 7 && k*(k-1)*(k-2) < width*6
    k += 1
  return nil if k > 7 || k*(k-1)*(k-2) != width*6
  nv = f["nvars"]
  n = k
  while n <= 42 && n*(n-1)*(n+1) < nv*6
    n += 1
  return nil if n > 42 || n*(n-1)*(n+1) != nv*6
  g = i64[n]
  core = wassat_tournament_core(g,f["flat_lits"],f["flat_offs"],f["flat_lens"],f["flat_ncl"],nv)
  return nil if core < 2 || core >= n
  return nil unless wassat_tournament_search(g,core,k,deadline,work)
  values = i8[nv+1]
  return nil unless wassat_tournament_assign(g,f["flat_lits"],f["flat_offs"],f["flat_lens"],f["flat_ncl"],values)
  wassat_residual_model(f,values,deadline)
