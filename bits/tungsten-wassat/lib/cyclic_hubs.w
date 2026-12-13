# Circular labeling on graphs with high-degree vertices. Start by
# coloring each large neighborhood. Vertices of the same color may
# initially occupy the same position. The eventual rank order gives a
# permutation, which still has to pass the distance and CNF checks.
use label_swaps

# Saturation degree, breaking ties by degree in the whole graph. Color
# names are interchangeable, so try at most one new color at a time.
# Each active vertex owns a distinct slice of the edge undo buffer.
-> wassat_hub_color(heads, adj, vertices, degree, limit, seen, colors, undo, budget,
                    depth, used) (i32[] i32[] i32[] i64 i64 i64[] i32[] i64[] i64[] i64 i64) bool
  return true if depth == degree
  budget[0] -= 1
  return false if budget[0] <= 0
  best = -1 ## i64
  pick = depth ## i64
  i = depth ## i64
  while i < degree
    v = vertices[i] ## i64
    priority = popcount(seen[v])*heads.size + heads[v+1]-heads[v] ## i64
    if priority > best
      best = priority
      pick = i
    i += 1
  u = vertices[pick] ## i64
  vertices[pick] = vertices[depth]
  vertices[depth] = u
  j = heads[u] ## i64
  while j < heads[u+1]
    undo[j] = seen[adj[j]]
    j += 1
  c = 0 ## i64
  while c < limit && c <= used
    bit = 1<<c ## i64
    if (seen[u] & bit) == 0
      j = heads[u]
      while j < heads[u+1]
        seen[adj[j]] = undo[j] | bit
        j += 1
      colors[u] = c
      if wassat_hub_color(heads,adj,vertices,degree,limit,seen,colors,undo,budget,
                          depth+1,used == c ? used+1 : used)
        return true
      return false if budget[0] <= 0
    c += 1
  j = heads[u]
  while j < heads[u+1]
    seen[adj[j]] = undo[j]
    j += 1
  false

# Each color class gets an arc opposite the hub. These positions
# are soft preferences, so overlapping neighborhoods can disagree.
-> wassat_hub_arcs(n, width, heads, adj, centers, radius, rng, stop, deadline) (i64 i64 i32[] i32[] i32[] i32[] i64[] i64[] i64) bool
  arcs = n / width ## i64
  return false if arcs < 3 || arcs > 10
  count = 0 ## i64
  u = 0 ## i64
  while u < n
    centers[u] = wassat_xorshift32(rng)%n
    radius[u] = -1
    count += 1 if (heads[u+1]-heads[u])*20 > n
    u += 1
  return false if count == 0 || count > 16
  vertices = i32[n]
  colors = i32[n]
  palette = i32[arcs]
  undo = i64[adj.size]
  budget = i64[1]
  found = false
  u = 0
  while u < n
    degree = heads[u+1]-heads[u] ## i64
    if degree*20 > n && degree <= 160
      i = 0 ## i64
      while i < degree
        j = wassat_xorshift32(rng)%(i+1) ## i64
        vertices[i] = vertices[j]
        vertices[j] = adj[heads[u]+i]
        i += 1
      c = 2 ## i64
      while c < arcs
        return false if wassat_stop_load(stop) != 0 || clock_ms() >= deadline
        budget[0] = 5000
        if wassat_hub_color(heads,adj,vertices,degree,c,i64[n],colors,undo,budget,0,0)
          found = true
          radius[u] = 2
          i = 0
          while i < c
            j = wassat_xorshift32(rng)%(i+1)
            palette[i] = palette[j]
            palette[j] = i+1
            i += 1
          i = 0
          while i < degree
            v = vertices[i] ## i64
            centers[v] = (centers[u]+palette[colors[v]]*n / (c+1))%n
            radius[v] = (n / (arcs-1)-width) / 2
            i += 1
          break
        c += 1
    u += 1
  found

# Early moves stay close to the proposed arcs. As the temperature
# falls, phase out that preference and increase the penalty for each
# pair sharing a position. Finally sort by position, breaking ties by
# vertex index, and use the usual permutation-preserving swaps.
-> wassat_hub_order(n, width, heads, adj, perm, cost, at, stop, deadline, m) (i64 i64 i32[] i32[] i32[] i32[] i32[] i64[] i64 i64[]) bool
  rng = i64[1]
  rng[0] = 1
  centers = i32[n]
  radius = i32[n]
  return false unless wassat_hub_arcs(n,width,heads,adj,centers,radius,rng,stop,deadline)
  count = i32[n]
  u = 0 ## i64
  while u < n
    perm[u] = centers[u]
    count[perm[u]] += 1
    u += 1
  steps = 3000000 ## i64
  heat = ~0.13*width ## f64
  step = 0 ## i64
  while step < steps
    return false if (step & 2047) == 0 && (wassat_stop_load(stop) != 0 || clock_ms() >= deadline)
    f = ~1.0-step / (steps*~1.0) ## f64
    u = wassat_xorshift32(rng)%n
    x = perm[u] ## i64
    y = 0 ## i64
    if (wassat_xorshift32(rng) & 3) == 0
      y = wassat_xorshift32(rng)%n
    else
      span = 4+((f*f*n*~0.16) ## i64) ## i64
      d = 1+wassat_xorshift32(rng)%span ## i64
      y = (x+((wassat_xorshift32(rng) & 1) != 0 ? d : n-d))%n
    if x != y
      delta = wassat_label_delta(u,y,-1,heads,adj,perm,cost) ## i64
      change = delta+(count[y]-count[x]+1)*(~1.5*(~1.03-f)) ## f64
      if radius[u] >= 0 && f > ~0.27
        a = x-centers[u] ## i64
        b = y-centers[u] ## i64
        a = -a if a < 0
        b = -b if b < 0
        a = (a < n-a ? a : n-a)-radius[u]
        b = (b < n-b ? b : n-b)-radius[u]
        pressure = (f-~0.27)*~8.0 ## f64
        change += ((b > 0 ? b : 0)-(a > 0 ? a : 0))*(pressure < ~2.0 ? pressure : ~2.0)
      take = change <= ~0.0
      unless take
        draw = wassat_xorshift32(rng) / ~4294967296.0 ## f64
        take = draw < Math.exp(-change / (heat*f*f*f*f+~0.08))
      if take
        perm[u] = y
        count[x] -= 1
        count[y] += 1
    step += 1
  m[7] += step
  i = 1 ## i64
  while i < n
    count[i] += count[i-1]
    i += 1
  u = n
  while u > 0
    u -= 1
    count[perm[u]] -= 1
    at[count[perm[u]]] = u
  wassat_label_refine(n,heads,adj,perm,cost,at,rng,steps / 2,~3.0,stop,deadline,m) == 0
