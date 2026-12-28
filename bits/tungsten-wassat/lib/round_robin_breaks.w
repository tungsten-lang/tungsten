# Each half of a double round robin requires every pair to meet. A team
# with no home/away break has one of two alternating strings. Two teams
# with identical strings cannot meet. Thus each half forces breaks for at
# least n-2 teams, even without using the at-most-one game constraints.
#
# Match variables run through ordered pairs (excluding the diagonal),
# then dates. Side and break indicators run through teams, then dates.
# Numbering only suggests a projection. Check all implications it uses.
-> wassat_break_structure(lits,offs,lens,nc,n) (i64[] i64[] i64[] i64 i64) bool
  half = n-1
  dates = 2*half
  games = n*half*dates
  first = games+n*dates+1
  count = n*(dates-1)
  plays = i8[n*n]
  side = i8[games]
  charge = i8[count]
  ci = 0
  while ci < nc
    p = offs[ci]
    width = lens[ci]
    ci += 1
    next if width < 2
    x = lits[p]; y = lits[p+1]
    if width == 2 && y < 0 && y >= 0-games
      y = x; x = lits[p+1]
    if width == 2 && x < 0 && x >= 0-games
      m = 0-x-1
      t = m % dates
      a = m / dates / half
      b = (m / dates) % half
      b += 1 if b >= a
      side[m] |= 1 if y == games+1+a*dates+t
      side[m] |= 2 if y == 0-(games+1+b*dates+t)
    elsif width == 3 && x >= first && x < first+count
      j = x-first
      v = games+1+j+j/(dates-1)
      z = lits[p+2]
      charge[j] |= 1 if y == v+1 && z == v
      charge[j] |= 2 if y == 0-v-1 && z == 0-v
    elsif width == dates
      key = -1
      part = 0
      i = 0
      while i < width
        m = lits[p+i]-1
        break if m < 0 || m >= games
        a = m / dates / half
        b = (m / dates) % half
        b += 1 if b >= a
        pair = a < b ? a*n+b : b*n+a
        s = 1 << ((m % dates) / half)
        if i == 0
          key = pair
          part = s
        break if key != pair || part != s
        i += 1
      plays[key] |= part if i == width
  i = 0
  while i < games
    return false if side[i] != 3
    i += 1
  i = 0
  while i < count
    return false if charge[i] != 3
    i += 1
  i = 0
  while i < n
    j = i+1
    while j < n
      return false if plays[i*n+j] != 3
      j += 1
    i += 1
  true

# A child table entry t guarantees a signal whenever at least t leaves
# of its subtree are true. For each split, fire original Horn clauses
# on those guarantees. A wire's new threshold is one plus the largest
# total for which it failed to fire, or zero if the bound is too weak.
# Totals above 'need' contain a subset of exactly 'need' true leaves.
-> wassat_break_merge(table,size,stride,node,a,b,c,arcs,used,need) (i8[] i32[] i64 i64 i64 i64 i64 i32[] i64 i64) i64
  sum = size[a]+size[b]+size[c]
  size[node] = sum < need ? sum : need
  off = node*stride
  mark = i8[stride]
  x = 0
  while x <= size[a]
    y = 0
    while y <= size[b] && x+y <= need
      z = 0
      while z <= size[c] && x+y+z <= need
        v = 1
        while v < stride
          l = table[a*stride+v]; m = table[b*stride+v]; r = table[c*stride+v]
          mark[v] = ((l > 0 && l <= x) || (m > 0 && m <= y) || (r > 0 && r <= z)) ? 1 : 0
          v += 1
        # A zero input denotes an omitted antecedent.
        mark[0] = 1
        j = 0
        while j < used
          mark[arcs[j]] |= mark[arcs[j+1]] & mark[arcs[j+2]] & mark[arcs[j+3]]
          j += 4
        v = 1
        while v < stride
          if mark[v] == 0 && table[off+v] <= x+y+z
            table[off+v] = x+y+z+1
          v += 1
        z += 1
      y += 1
    x += 1
  v = 1
  while v < stride
    table[off+v] = 0 if table[off+v] > size[node]
    v += 1
  0

# Unary implications suggest a merge tree for the counter. Only use a
# partition with disjoint children and one root covering all leaves.
# This does not assume any particular totalizer or sorting network.
-> wassat_break_overflow(lits,offs,lens,nc,nv,first,count,need,witness)
  parent = i32[nv+1]
  wire = i32[nv+1]
  arcs = i32[4*nc]
  top = 0
  v = 0
  while v < count
    wire[first+v] = v+1
    v += 1
  stride = count+1
  used = 0
  ci = 0
  while ci < nc
    p = offs[ci]
    width = lens[ci]
    ci += 1
    next if width < 1 || width > 4
    dest = lits[p+width-1]
    if width == 1
      top = 0-dest if dest < 0
      next
    next if dest < first+count
    j = 0
    while j < width-1
      u = 0-lits[p+j]
      break if u < first || u >= dest || wire[u] == 0
      j += 1
    next unless j == width-1
    if wire[dest] == 0
      wire[dest] = stride
      stride += 1
    parent[0-lits[p]] = dest if width == 2
    arcs[used] = wire[dest]
    j = 1
    while j < width
      arcs[used+j] = wire[0-lits[p+j-1]]
      j += 1
    used += 4
  return false if wire[top] == 0 || stride > 10000 || used > 80000
  children = i32[3*(nv+1)]
  size = i32[2*count]
  table = i8[2*count*stride]
  next_node = count
  root = 0
  v = first
  while v <= nv
    node = 0
    if v < first+count
      node = v-first+1
      size[node] = 1
      table[node*stride+node] = 1
    elsif children[3*v] != 0
      node = children[3*v]
      if children[3*v+1] != 0
        next_node += 1
        return false if next_node >= 2*count
        wassat_break_merge(table,size,stride,next_node,node,children[3*v+1],children[3*v+2],arcs,used,need)
        if witness != nil
          witness["joins"].push([node,children[3*v+1],children[3*v+2]])
        node = next_node
    if node != 0
      if parent[v] == 0
        return false if root != 0
        root = node
      else
        off = 3*parent[v]
        off += 1 if children[off] != 0
        off += 1 if children[off] != 0
        return false if children[off] != 0
        children[off] = node
    v += 1
  return false if root == 0 || size[root] != need || table[root*stride+wire[top]] == 0
  if witness != nil
    witness["table"] = table
    witness["wire"] = wire
    witness["stride"] = stride
  true

-> wassat_round_robin_breaks(f,n,witness = nil)
  nv = f["nvars"]
  nc = f["flat_ncl"]
  return false if n < 4 || n > 20 || nv > 100000 || nc > 400000
  first = 2*n*n*(n-1)+1
  count = n*(2*n-3)
  return false if nv < first+count || nc < 2*(first-1)
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  return false unless wassat_break_structure(lits,offs,lens,nc,n)
  wassat_break_overflow(lits,offs,lens,nc,nv,first,count,2*(n-2),witness)
