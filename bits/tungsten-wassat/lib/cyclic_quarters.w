# A four-clique on a circle of size 4q with minimum separation k has
# four gaps in [k, k + 4(q-k)]. Thus each ordered edge in that clique
# advances r quarters, 1 <= r <= 3, with error at most 3(q-k). The
# nearest quarter is unique when 6(q-k) < q.
#
# Only propose an obstruction. The caller must independently establish
# the row capacities and every graph edge from the original clauses.
use cyclic_bound

# Check the four-clique premise for every edge. Pick a high-degree
# clique as the anchor for color propagation.
-> wassat_quarter_cliques(n,left,right,heads,occ,adj,anchor,m,stop,deadline) (i64 i32[] i32[] i32[] i32[] i8[] i32[] i64[] i64[] i64) bool
  best = 0
  e = 0
  while e < left.size
    a = left[e]; b = right[e]
    adj[a*n+b] = 1
    adj[b*n+a] = 1
    e += 1
  e = 0
  while e < left.size
    return false if (e & 63) == 0 && wassat_cycle_bound_poll(m,stop,deadline) != 0
    a = left[e]; b = right[e]
    found = false
    i = heads[a] ## i64
    while i < heads[a+1]
      c = left[occ[i]] ^ right[occ[i]] ^ a
      i += 1
      j = i
      while adj[b*n+c] != 0 && j < heads[a+1]
        d = left[occ[j]] ^ right[occ[j]] ^ a
        j += 1
        m[14] += 1
        return false if m[14] > 16000000
        if adj[b*n+d] != 0 && adj[c*n+d] != 0
          found = true
          score = heads[a+1]-heads[a]+heads[b+1]-heads[b]+heads[c+1]-heads[c]+heads[d+1]-heads[d]
          if score > best
            best = score
            anchor[0] = a; anchor[1] = b; anchor[2] = c; anchor[3] = d
    return false unless found
    e += 1
  best > 0

# A closed walk of length L with L*3(q-k) < q has net quarter advance
# zero modulo four. Define colors along a spanning tree. A further edge
# respects those same colors if a short enough path of already checked
# edges closes the walk. A long cycle on its own would not suffice.
-> wassat_quarter_consistent(n,limit,left,right,heads,occ,adj,queue,dist,m,stop,deadline) (i64 i64 i32[] i32[] i32[] i32[] i8[] i32[] i32[] i64[] i64[] i64) bool
  checked = 0
  root = -1
  while root < n
    return false if wassat_cycle_bound_poll(m,stop,deadline) != 0
    i = 0
    while i < n
      dist[i] = -1
      i += 1
    start = root < 0 ? 0 : root
    queue[0] = start; dist[start] = 0
    take = 0; tail = 1
    while take < tail
      a = queue[take]
      take += 1
      i = heads[a] ## i64
      while (root < 0 || dist[a]+1 < limit) && i < heads[a+1]
        b = left[occ[i]] ^ right[occ[i]] ^ a
        i += 1
        if dist[b] < 0 && (root < 0 || adj[a*n+b] == 2)
          if root < 0
            adj[a*n+b] = 2; adj[b*n+a] = 2
            checked += 1
          queue[tail] = b; tail += 1
          dist[b] = dist[a]+1
      m[14] += heads[a+1]-heads[a]
    if root < 0
      return false if tail != n
    else
      i = heads[root] ## i64
      while i < heads[root+1]
        b = left[occ[i]] ^ right[occ[i]] ^ root
        if adj[root*n+b] == 1 && dist[b] >= 0
          adj[root*n+b] = 2; adj[b*n+root] = 2
          checked += 1
        i += 1
    return true if checked == left.size
    root += 1
  false

# Up to permutation the four anchor colors are fixed. Only proceed
# when singleton elimination determines all other colors.
-> wassat_quarter_force(n,left,right,heads,occ,anchor,queue,color) (i64 i32[] i32[] i32[] i32[] i32[] i32[] i32[]) bool
  i = 0
  while i < n
    color[i] = 15
    i += 1
  i = 0
  while i < 4
    color[anchor[i]] = 1 << i
    queue[i] = anchor[i]
    i += 1
  tail = 4; take = 0
  while take < tail
    a = queue[take]
    take += 1
    i = heads[a] ## i64
    while i < heads[a+1]
      b = left[occ[i]] ^ right[occ[i]] ^ a
      i += 1
      if (color[a] & color[b]) != 0
        mask = color[b] ^ color[a]
        return false if mask == 0
        color[b] = mask
        if (mask & (mask-1)) == 0
          queue[tail] = b; tail += 1
  return false if tail != n
  i = 0
  while i < n
    color[i] = wassat_cycle_bound_ctz(color[i])
    i += 1
  true

-> wassat_quarter_dist(root,step,n,left,right,heads,occ,color,queue,dist,m) (i64 i64 i64 i32[] i32[] i32[] i32[] i32[] i32[] i32[] i64[]) i64
  i = 0
  while i < n
    dist[i] = n
    i += 1
  dist[root] = 0; queue[0] = root
  take = 0; tail = 1
  while take < tail
    a = queue[take]
    take += 1
    i = heads[a] ## i64
    while i < heads[a+1]
      b = left[occ[i]] ^ right[occ[i]] ^ a
      i += 1
      if dist[b] == n && ((color[b]-color[a]) & 3) == step
        dist[b] = dist[a]+1
        queue[tail] = b; tail += 1
    m[14] += heads[a+1]-heads[a]
  tail

# Along a +1 edge the label increases by at least q-slack. Paths of
# length <= d in BOTH directions confine the displacement to within
# d*slack of the color difference times q, modulo n. Distinct vertices
# of the same color therefore need distinct positions in one short arc.
-> wassat_quarter_crowded(n,slack,left,right,heads,occ,color,queue,outward,inward,counts,m,stop,deadline) (i64 i64 i32[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i64[] i64[] i64) bool
  root = 0
  while root < n
    return false if wassat_cycle_bound_poll(m,stop,deadline) != 0
    wassat_quarter_dist(root,1,n,left,right,heads,occ,color,queue,outward,m)
    wassat_quarter_dist(root,3,n,left,right,heads,occ,color,queue,inward,m)
    i = 0
    while i < 4*n
      counts[i] = 0
      i += 1
    i = 0
    while i < n
      d = outward[i] > inward[i] ? outward[i] : inward[i]
      counts[4*d+color[i]] += 1 if d < n
      i += 1
    i = 4
    while i < 4*n
      cap = 2*(i / 4)*slack+1
      break if cap >= n
      counts[i] += counts[i-4]
      if counts[i] > cap
        m[1] = root; m[3] = counts[i]; m[4] = cap
        return true
      i += 1
    root += 1
  false

-> wassat_cycle_bound_quarters(n,k,left,right,heads,occ,needed,m,stop,deadline) (i64 i64 i32[] i32[] i32[] i32[] i8[] i64[] i64[] i64) i64
  return 0 if n < 4 || n%4 != 0 || k < 1 || 4*k > n
  q = n / 4; slack = q-k
  return 0 if 9*slack >= q || wassat_cycle_bound_poll(m,stop,deadline) != 0
  limit = slack == 0 ? n : (q-1) / (3*slack)
  adj = i8[n*n]; anchor = i32[4]; queue = i32[n]
  return 0 unless wassat_quarter_cliques(n,left,right,heads,occ,adj,anchor,m,stop,deadline)
  classes = i32[n]
  return 0 unless wassat_quarter_force(n,left,right,heads,occ,anchor,queue,classes)
  outward = i32[n]; inward = i32[n]
  return 0 unless wassat_quarter_consistent(n,limit,left,right,heads,occ,adj,queue,outward,m,stop,deadline)
  # Rotation fixes class zero. Reflection exchanges its two neighbors,
  # leaving three possible choices for the opposite class.
  color = i32[n]; counts = i32[4*n]
  opposite = 1
  while opposite <= 3
    i = 0
    while i < n
      c = classes[i]
      color[i] = c == opposite ? 2 : (c == 2 ? opposite : c)
      i += 1
    return 0 unless wassat_quarter_crowded(n,slack,left,right,heads,occ,color,queue,outward,inward,counts,m,stop,deadline)
    m[5+opposite] = m[3]; m[8+opposite] = m[4]
    opposite += 1
  e = 0
  while e < left.size
    needed[left[e]*n+right[e]] = 1
    e += 1
  m[0] = 1; m[2] = -2; m[5] = left.size
  1
