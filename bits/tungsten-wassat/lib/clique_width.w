# Check the component and label partitions of a clique-width derivation.
# Index by first literal. Reordered clauses may miss the fast path, but
# a match always requires the entire row, with the expected polarities.
-> wassat_width_has(lits,offs,lens,head,link,x,y,z,w) (i64[] i64[] i64[] i32[] i32[] i64 i64 i64 i64) bool
  size = y == 0 ? 1 : (z == 0 ? 2 : (w == 0 ? 3 : 4))
  h = head[head.size/2+x]
  while h != 0
    i = h-1
    h = link[i]
    next unless lens[i] == size
    p = offs[i]
    return true if (size < 2 || lits[p+1] == y) && (size < 3 || lits[p+2] == z) && (size < 4 || lits[p+3] == w)
  false

# A representative is forced at the least vertex in each label class.
# For a same-component pair of representatives (i,j), its indicator
# forces the first bit at i false, propagates each false bit at i to
# the next bit at j, and forces the last bit at j true. A chain of
# k+1 representatives would thus contradict the k-1 bit counter.
-> wassat_width_structure(lits,offs,lens,head,link,adj,n,k,start,steps) (i64[] i64[] i64[] i32[] i32[] i64[] i64 i64 i64 i64) bool
  pairs = n*(n-1)/2
  gap = steps*pairs
  reps = start+2*gap
  flags = reps+steps*n
  counts = flags+gap
  pair = i64[n*n]
  i = 0
  index = 0
  while i < n
    j = i+1
    while j < n
      pair[i*n+j] = index
      pair[j*n+i] = index
      # Propose edges from the first transition, then check all the
      # neighborhood implications for this graph at every transition.
      x = start+index
      if wassat_width_has(lits,offs,lens,head,link,x,0-x-gap-pairs,0,0)
        adj[i] |= 1 << j
        adj[j] |= 1 << i
      index += 1
      j += 1
    i += 1
  s = 0
  while s < steps
    base = start+s*pairs
    i = 0
    while i < n
      r = reps+s*n+i
      x = i == 0 ? r : base+gap+pair[i]
      h = head[head.size/2+x]
      ok = false
      while h != 0
        ci = h-1
        h = link[ci]
        next unless lens[ci] == i+1
        p = offs[ci]
        next unless lits[p+i] == r
        j = 0
        while j < i && lits[p+j] == base+gap+pair[j*n+i]
          j += 1
        if j == i
          ok = true
          break
      return false unless ok
      j = i+1
      while j < n
        a = base+pair[i*n+j]
        g = a+gap
        return false if popcount(adj[i] & adj[j]) > 1
        return false unless wassat_width_has(lits,offs,lens,head,link,a,0-g,0,0)
        if s == 0
          return false unless wassat_width_has(lits,offs,lens,head,link,0-a,0,0,0)
        else
          return false unless wassat_width_has(lits,offs,lens,head,link,pairs-a,a,0,0)
          diff = adj[i] ^ adj[j]
          while diff != 0
            t = ctz(diff)
            diff &= diff-1
            v = (adj[i] & (1 << t)) != 0 ? i : j
            old = base-pairs+pair[v*n+t]
            return false unless wassat_width_has(lits,offs,lens,head,link,old,0-g,0,0)
        if s == steps-1
          return false unless wassat_width_has(lits,offs,lens,head,link,a,0,0,0)
        d = flags+a-start
        return false unless wassat_width_has(lits,offs,lens,head,link,0-a,0-r,0-r-j+i,d)
        u = counts+(s*n+i)*(k-1)
        v = u+(j-i)*(k-1)
        return false unless wassat_width_has(lits,offs,lens,head,link,0-d,0-u,0,0)
        return false unless wassat_width_has(lits,offs,lens,head,link,0-d,v+k-2,0,0)
        t = 0
        while t < k-2
          return false unless wassat_width_has(lits,offs,lens,head,link,0-d,v+t,0-u-t-1,0)
          t += 1
        # Transitivity of both equivalence relations.
        t = j+1
        while t < n
          delta = 0
          while delta <= gap
            x = a+delta
            y = base+pair[i*n+t]+delta
            z = base+pair[j*n+t]+delta
            return false unless wassat_width_has(lits,offs,lens,head,link,0-x,0-y,z,0)
            return false unless wassat_width_has(lits,offs,lens,head,link,0-x,0-z,y,0)
            return false unless wassat_width_has(lits,offs,lens,head,link,0-y,0-z,x,0)
            delta += gap
          t += 1
        j += 1
      i += 1
    s += 1
  true

# Every same-label vertex must see all neighbors of a vertex outside
# its previous component. The same necessity holds when we coarsen
# the children of one step into two sides of a binary merge. Thus an
# arbitrary many-way step gives a binary tree passing these tests.
#
# In graphs with at most one common neighbor per pair, a vertex with
# two external neighbors needs a private label. Distinct singleton
# neighborhoods also require distinct labels, even across sides:
# two vertices sharing a label would see both neighbors. A vertex
# with no external neighbor needs another label if it cannot see
# any singleton target on the opposite side.
-> wassat_width_possible(adj,n,k,deadline) (i64[] i64 i64 i64) bool
  end_mask = 1 << n
  hard = i8[end_mask]
  single = i32[end_mask]
  inside = i32[end_mask]
  empty = i8[end_mask]
  valid = i8[end_mask]
  mask = 1
  while mask < end_mask
    return true if (mask & 4095) == 0 && clock_ms() >= deadline
    m = mask
    while m != 0
      v = ctz(m)
      m &= m-1
      ext = adj[v] & (end_mask-1-mask)
      if ext == 0
        empty[mask] = 1
        inside[mask] |= adj[v]
      elsif (ext & (ext-1)) == 0
        single[mask] |= ext
      else
        hard[mask] += 1
    if popcount(mask) <= k
      valid[mask] = 1
    elsif hard[mask]+popcount(single[mask])+empty[mask] <= k
      a = (mask-1) & mask
      while a > mask/2
        b = mask ^ a
        if valid[a] != 0 && valid[b] != 0
          cost = hard[a]+hard[b]+popcount(single[a] | single[b])
          if (empty[a] != 0 && (inside[a] & single[b]) == 0) || (empty[b] != 0 && (inside[b] & single[a]) == 0)
            cost += 1
          if cost <= k
            valid[mask] = 1
            break
        a = (a-1) & mask
    mask += 1
  valid[end_mask-1] != 0

-> wassat_clique_width(f,n,work)
  nv = f["nvars"]; nc = f["flat_ncl"]
  return false if n < 4 || n > 20 || nv > 100000 || nc > 500000
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  head = i32[2*nv+1]; link = i32[nc]
  start = nv+1
  last = nv+1
  i = 0
  while i < nc
    if lens[i] > 0
      x = lits[offs[i]]
      link[i] = head[nv+x]
      head[nv+x] = i+1
      if lens[i] == 1
        start = 0-x if x < 0 && 0-x < start
        last = x if x > 0 && x < last
    i += 1
  pairs = n*(n-1)/2
  return false if last <= start || last > nv || (last-start) % pairs != 0
  steps = 1+(last-start) / pairs
  left = nv-start+1-steps*(3*pairs+n)
  return false if steps > 32 || left <= 0 || left % (n*steps) != 0
  k = 1+left / (n*steps)
  return false if k >= n
  adj = i64[n]
  return false unless wassat_width_structure(lits,offs,lens,head,link,adj,n,k,start,steps)
  work[0] = k
  !wassat_width_possible(adj,n,k,clock_ms()+15000)
