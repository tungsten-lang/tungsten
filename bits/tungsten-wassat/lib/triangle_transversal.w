# A square-free graph in which every vertex lies in a triangle.
# Seek an independent set meeting every triangle. If one always exists
# within the sizes forbidden by the CNF, the original formula is UNSAT.
# Symmetry reduction uses only the checked, permutation-invariant premises.

# Endpoints of a new triangle must have pairwise distance >= 4. A shared
# edge gives two triangles on an edge (hence a square), and paths of
# length two or three close a square with two or one of the new edges.
-> wassat_tt_far(g,v,all) (i64[] i64 i64) i64
  near = g[v] | (1 << v)
  pass = 0
  while pass < 2
    scan = near
    while scan != 0
      near |= g[ctz(scan)]
      scan &= scan-1
    pass += 1
  all ^ near

-> wassat_tt_hit(g,tri,m,i,avail,chosen,left) (i64[] i64[] i64 i64 i64 i64 i64) i64
  while i < m && (tri[i] & chosen) != 0
    i += 1
  return chosen if i == m
  return 0 if left == 0
  options = avail & tri[i]
  while options != 0
    v = ctz(options)
    options &= options-1
    answer = wassat_tt_hit(g,tri,m,i+1,avail & (0-1-g[v]),chosen | (1 << v),left-1)
    return answer if answer != 0
  0

# If there can be edges outside triangles, a counterexample must
# destroy the current transversal with at least one such edge. Try
# every pair that would create neither a triangle nor a square.
-> wassat_tt_check(g,tri,m,work) (i64[] i64[] i64 i64[]) bool
  work[1] += 1
  return false if work[1] > 20000000
  if (work[1] & 8191) == 0 && work[5] != 0 && clock_ms() >= work[5]
    return false
  all = work[2]
  chosen = wassat_tt_hit(g,tri,m,0,all,0,work[3])
  return false if chosen == 0
  return true if work[4] == 1
  while chosen != 0
    v = ctz(chosen)
    chosen &= chosen-1
    possible = chosen & wassat_tt_far(g,v,all)
    while possible != 0
      w = ctz(possible)
      possible &= possible-1
      g[v] |= 1 << w
      g[w] |= 1 << v
      ok = wassat_tt_check(g,tri,m,work)
      g[v] ^= 1 << w
      g[w] ^= 1 << v
      return false unless ok
  true

# Put a vertex incident to the most triangles first. Finish all triangles
# at v before moving on. Its new pairs are disjoint, so visit them in
# increasing order of their lower endpoint. New vertices can be named
# in order of introduction, also when starting a disconnected component.
-> wassat_tt_extend(g,tri,m,n,v,used,lo,cap,work) (i64[] i64[] i64 i64 i64 i64 i64 i64 i64[]) bool
  work[0] += 1
  return false if work[0] > 30000000
  if (work[0] & 8191) == 0 && work[5] != 0 && clock_ms() >= work[5]
    return false
  return wassat_tt_check(g,tri,m,work) if v == n
  used = v+1 if used <= v
  degree = popcount(g[v])
  if degree != 0 && (v != 0 || degree == cap)
    return false unless wassat_tt_extend(g,tri,m,n,v+1,used,v+2,cap,work)
  return true if degree >= cap
  far = wassat_tt_far(g,v,work[2])
  a = lo
  while a < n-1 && a <= used
    av = 1 << a
    if (far & av) != 0 && popcount(g[a]) < cap
      pair = far & wassat_tt_far(g,a,work[2])
      b = a+1
      limit = a == used ? used+1 : used
      while b < n && b <= limit
        bv = 1 << b
        if (pair & bv) != 0 && popcount(g[b]) < cap
          tv = (1 << v) | av | bv
          tri[m] = tv
          g[v] |= av | bv
          g[a] |= tv ^ av
          g[b] |= tv ^ bv
          count = b >= used ? b+1 : used
          ok = wassat_tt_extend(g,tri,m+1,n,v,count,a+1,cap,work)
          g[v] ^= av | bv
          g[a] ^= tv ^ av
          g[b] ^= tv ^ bv
          return false unless ok
        b += 1
    a += 1
  true

# Record one of the three distinct four-cycles on a vertex set. Four
# distinct edges on four vertices with even degrees must form a cycle.
-> wassat_tt_square(lits,p,edges,mask,squares) (i64[] i64 i64 i64[] i8[]) i64
  vs = 0
  odd = 0
  j = 0
  while j < 4
    e = 0-lits[p+j]
    return 0 if e < 1 || e > edges
    k = 0
    while k < j
      return 0 if lits[p+k] == lits[p+j]
      k += 1
    vs |= mask[e]
    odd ^= mask[e]
    j += 1
  return 0 if odd != 0 || popcount(vs) != 4
  first = vs & (0-vs)
  opposite = vs ^ first
  j = 0
  while j < 4
    edge = mask[0-lits[p+j]]
    opposite &= 0-1-edge if (first & edge) != 0
    j += 1
  return 0 if (squares[vs] & (1 << popcount(vs & (opposite-1)))) != 0
  squares[vs] |= 1 << popcount(vs & (opposite-1))
  1

# Edge variables use triangular indexing. The next variables enumerate
# triples in lexicographic order. Only the triangle -> edge implications
# are needed, since the transversal hits even unmarked graph triangles.
-> wassat_tt_premises(lits,offs,lens,nc,n,work) (i64[] i64[] i64[] i64 i64 i64[]) bool
  edges = n*(n-1)/2
  last = edges + edges*(n-2)/3
  mask = i64[last+1]
  a = 0
  t = edges
  while a < n
    b = a+1
    while b < n
      pair = (1 << a) | (1 << b)
      mask[b*(b-1)/2+a+1] = pair
      c = b+1
      while c < n
        t += 1
        mask[t] = pair | (1 << c)
        c += 1
      b += 1
    a += 1
  all = (1 << n)-1
  squares = i8[all+1]
  forbidden = i8[all+1]
  pins = i64[last+1]
  guarded = i8[edges+1]
  active = 0
  covered = 0
  cycles = 0
  i = 0
  while i < nc
    if (i & 2047) == 0 && work[5] != 0 && clock_ms() >= work[5]
      return false
    p = offs[i]
    width = lens[i]
    i += 1
    if width == 2
      x = lits[p]
      y = lits[p+1]
      if x > 0
        y = x
        x = lits[p+1]
      t = 0-x
      if t > edges && t <= last && y > 0 && y <= edges && (mask[t] & mask[y]) == mask[y]
        pins[t] |= mask[t] ^ mask[y]
    elsif width >= 1
      if width == 4 && lits[p] < 0
        cycles += wassat_tt_square(lits,p,edges,mask,squares)
      # Each positive clause forbids selecting all its edge endpoints
      # and missing all its triangles. Also recognize incident-edge and
      # incident-triangle requirements, and e -> some triangle on e.
      positive = 0
      triangles = 0
      common = all
      guard = 0
      j = 0
      while j < width
        x = lits[p+j]
        if x < 0 && x >= 0-edges && guard == 0
          guard = 0-x
        elsif x > 0 && x <= last
          common &= mask[x]
          if x <= edges
            positive |= mask[x]
          else
            triangles |= mask[x]
        else
          break
        j += 1
      if j == width
        if guard != 0
          guarded[guard] = 1 if positive == 0 && (common & mask[guard]) == mask[guard]
        else
          active |= common if triangles == 0
          covered |= common if positive == 0
          forbidden[all ^ triangles] = 1 if (positive & triangles) == 0
  return false unless cycles == n*(n-1)*(n-2)*(n-3)/8
  t = edges+1
  while t <= last
    return false if pins[t] != mask[t]
    t += 1
  tight = 1
  i = 1
  while i <= edges
    tight = 0 if guarded[i] == 0
    i += 1
  covered |= active if tight == 1
  return false unless covered == all
  k = n
  i = 1
  while i <= all
    if forbidden[i] == 0 && popcount(i) <= k
      k = popcount(i)-1
    i += 1
  work[2] = all
  work[3] = k
  work[4] = tight
  k > 0

-> wassat_triangle_transversal(formula,deadline,work)
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  nc = formula["flat_ncl"]
  return false if nc < 30 || lens[0] != 4
  # Infer the graph size from the first triangle definition.
  i = 0
  while i < nc && lens[i] == 4
    i += 1
  return false if i >= nc || lens[i] != 2
  first = lits[offs[i]]
  first = lits[offs[i]+1] if first > 0
  n = 4
  while n <= 18 && n*(n-1)/2+1 < 0-first
    n += 1
  return false if n > 18 || n*(n-1)/2+1 != 0-first
  work[5] = deadline
  return false unless wassat_tt_premises(lits,offs,lens,nc,n,work)
  g = i64[n]
  tri = i64[n*n]
  d = 2
  while d < n
    return false unless wassat_tt_extend(g,tri,0,n,0,0,1,d,work)
    d += 2
  true
