# A width-four elimination encoding for hypergraphs where every item
# belongs to two sets. Read the sets as vertices of a graph G and the
# items as edges. The verified order and forward arcs give a chordal
# completion of its line graph. Each elimination bag (an item and its
# later neighbors) has a vertex cover of size at most four in G.
#
# Attach each bag to its earliest later neighbor's bag, joining roots
# arbitrarily. The later neighbors form a clique, hence the bags holding
# each item are connected. Attach a leaf for each nonisolated vertex of
# G to the bag of its earliest incident item. The path between the ends
# of an edge now runs through bags containing that edge. Split high-degree
# tree nodes into binary forks with copies of the same bag. At every
# fork, all edges between the three parts admit a common four-cover.
# Disprove existence of this necessary tree, ignoring other constraints.

-> wassat_edge_row(lits,offs,lens,c,x,y,z,w) (i64[] i64[] i64[] i64 i64 i64 i64 i64) bool
  return false if c < 0 || c >= lens.size || lens[c] != (z == 0 ? 2 : (w == 0 ? 3 : 4))
  p = offs[c]
  lits[p] == x && lits[p+1] == y && (z == 0 || lits[p+2] == z) && (w == 0 || lits[p+3] == w)

# Four unary prefix thresholds, truncated to the prefix length.
# Carry every reached threshold, increment on a selected vertex,
# and forbid selecting another vertex after reaching four.
-> wassat_edge_counts(lits,offs,lens,nc,n,m,first,nv) (i64[] i64[] i64[] i64 i64 i64 i64 i64) bool
  c = nc-n*(9*m-28)
  start = nc-n*(2*m-5)
  stop = nc-n*(m-4)
  at = nv-n*(4*m-10)+1
  i = 0
  while i < n
    x = first+i*m
    j = 0
    while j < m-1
      size = j < 4 ? j+1 : 4
      return false unless wassat_edge_row(lits,offs,lens,start,-x-j,at,0,0)
      start += 1
      if size == 4
        return false unless wassat_edge_row(lits,offs,lens,stop,-x-j-1,-at-3,0,0)
        stop += 1
      if j+2 < m
        k = 0
        while k < size
          return false unless wassat_edge_row(lits,offs,lens,c,-at-k,at+size+k,0,0)
          c += 1; k += 1
        k = 0
        while k < size && k < 3
          return false unless wassat_edge_row(lits,offs,lens,c,-at-k,at+size+k+1,-x-j-1,0)
          c += 1; k += 1
      at += size
      j += 1
    i += 1
  stop == nc && at == nv+1

-> wassat_edge_graph(lits,offs,lens,nc,n,m,adj) (i64[] i64[] i64[] i64 i64 i64 i8[]) bool
  arc = 1+n*(n-1) / 2
  first = arc+n*n
  cover = nc-n*(9*m-28)-n*n
  order = i32[n*n]; one = i32[n]; two = i32[n]
  c = 0
  rank = 0
  i = 0
  while i < n
    j = i+1
    while j < n
      rank += 1
      order[i*n+j] = rank; order[j*n+i] = -rank
      a = arc+i*n+j; b = arc+j*n+i
      return false unless wassat_edge_row(lits,offs,lens,c,-b,-a,0,0)
      return false unless wassat_edge_row(lits,offs,lens,c+1,-rank,-b,0,0)
      return false unless wassat_edge_row(lits,offs,lens,c+2,rank,-a,0,0)
      c += 3; j += 1
    r = cover+i*n
    return false if r < 0 || lens[r] != 2
    u = lits[offs[r]]-first-i*m; v = lits[offs[r]+1]-first-i*m
    return false if u < 0 || v < 0 || u >= m || v >= m || u == v
    one[i] = u; two[i] = v
    adj[u*m+v] = 1; adj[v*m+u] = 1
    i += 1
  i = 0
  while i < n
    r = cover+i*n+1
    j = 0
    while j < n
      if i != j
        a = arc+i*n+j
        return false unless wassat_edge_row(lits,offs,lens,r,-a,first+i*m+one[j],first+i*m+two[j],0)
        r += 1
        k = 0
        while k < n
          if k != i && k != j
            return false unless wassat_edge_row(lits,offs,lens,c,-order[i*n+j],-order[j*n+k],order[i*n+k],0)
            return false unless wassat_edge_row(lits,offs,lens,c+1,-a,-arc-i*n-k,arc+j*n+k,arc+k*n+j)
            c += 2
          k += 1
      j += 1
    i += 1
  # Every pair of items incident to a common set is adjacent.
  forced = i8[arc]
  while c+1 < cover && lens[c] == 2 && lens[c+1] == 2
    x = lits[offs[c]]
    return false if x <= 0 || x >= arc
    a = lits[offs[c+1]+1]-arc
    return false if a < 0 || a >= n*n || order[a] != x
    return false unless wassat_edge_row(lits,offs,lens,c,x,arc+(a%n)*n+a / n,0,0)
    return false if lits[offs[c+1]] != -x
    forced[x] = 1
    c += 2
  i = 0
  while i < n
    j = i+1
    while j < n
      if one[i] == one[j] || one[i] == two[j] || two[i] == one[j] || two[i] == two[j]
        return false if forced[order[i*n+j]] == 0
      j += 1
    i += 1
  true

# Discard leaves and suppress degree-two vertices. In any partition
# of the retained vertices a crossing shortcut has a crossing edge on
# its original path. A cover vertex internal to that path can be moved
# to one of the ends, since shortcut interiors are disjoint.
-> wassat_edge_reduce(adj,m,graph) (i8[] i64 i64[]) i64
  changed = true
  while changed
    changed = false
    i = 0
    while i < m
      u = -1; v = -1
      j = 0
      while j < m
        if adj[i*m+j] != 0
          break if v >= 0
          v = u; u = j
        j += 1
      if j == m && u >= 0
        changed = true
        adj[u*m+i] = 0; adj[i*m+u] = 0
        if v >= 0
          adj[v*m+i] = 0; adj[i*m+v] = 0
          adj[u*m+v] = 1; adj[v*m+u] = 1
      i += 1
  ids = i32[m]
  size = 0
  i = 0
  while i < m
    j = 0
    while j < m && adj[i*m+j] == 0
      j += 1
    if j < m
      return 0 if size >= graph.size
      ids[i] = size
      size += 1
    i += 1
  i = 0
  while i < m
    j = 0
    while j < m
      graph[ids[i]] |= 1 << ids[j] if adj[i*m+j] != 0
      j += 1
    i += 1
  size

# Root at leaf zero. After deleting a four-cover, each component
# must be wholly on one side of a fork. Each deleted vertex may
# independently choose a side. Assign the pieces to the root side
# or one of the two children, modulo exchanging the children.
-> wassat_edge_forks(parts,at,x,y,head,rows,work) (i64[] i64 i64 i64 i32[] i64[] i64[]) bool
  if at == 0
    work[2] += 1
    return false if (work[2] & 65535) == 0 && clock_ms() >= work[0]
    return true if y == 0
    size = popcount(x | y)
    return true if size <= 4
    p = work[3]
    return false if p+3 > rows.size
    rows[p] = x; rows[p+1] = y; rows[p+2] = head[size]
    head[size] = p+1
    work[3] += 3
    return true
  bit = parts[at-1]
  return false unless wassat_edge_forks(parts,at-1,x,y,head,rows,work)
  return false unless wassat_edge_forks(parts,at-1,x | bit,y,head,rows,work)
  x == 0 || wassat_edge_forks(parts,at-1,x,y | bit,head,rows,work)

-> wassat_edge_cut(graph,full,cover,head,rows,work) (i64[] i64 i64 i32[] i64[] i64[]) bool
  parts = i64[12]
  count = 0
  unseen = full ^ cover
  while unseen != 0
    todo = unseen & -unseen
    seen = todo
    while todo != 0
      i = ctz(todo)
      todo &= todo-1
      add = graph[i] & unseen & (-1 ^ seen)
      seen |= add
      todo |= add
    unseen ^= seen
    if (seen & 1) == 0
      return false if count >= parts.size
      parts[count] = seen
      count += 1
  cover &= -2
  while cover != 0
    return false if count >= parts.size
    parts[count] = cover & -cover
    cover &= cover-1
    count += 1
  wassat_edge_forks(parts,count,0,0,head,rows,work)

-> wassat_edge_slot(table,key) (i64[] i64) i64
  h = ((key ^ (key >> 23)) & 4194303)*982451653 & (table.size-1)
  while table[h] != 0 && table[h] != key
    h = (h+1) & (table.size-1)
  h

# A child side is realizable only if some admissible split has two
# realizable children. Grant all sets of size at most four for free.
-> wassat_edge_impossible(graph,n,work) (i64[] i64 i64[]) bool
  return false if n < 6 || n > 40
  full = (1 << n)-1
  head = i32[n+1]; rows = i64[3*1048576]
  work[2] = 0; work[3] = 0
  cover = 15
  while cover <= full
    return false unless wassat_edge_cut(graph,full,cover,head,rows,work)
    bit = cover & -cover
    next_set = cover+bit
    cover = next_set | (((cover ^ next_set) >> 2) / bit)
  # At most one insertion per row, so an empty slot always remains.
  table = i64[2097152]
  size = 5
  while size < n
    link = head[size]
    while link != 0
      x = rows[link-1]; y = rows[link]
      link = rows[link+1]
      next if popcount(x) > 4 && table[wassat_edge_slot(table,x)] != x
      next if popcount(y) > 4 && table[wassat_edge_slot(table,y)] != y
      table[wassat_edge_slot(table,x | y)] = x | y
    size += 1
  table[wassat_edge_slot(table,full-1)] == 0 && clock_ms() < work[0]

-> wassat_edge_cover_tree(f,work)
  nv = f["nvars"]; nc = f["flat_ncl"]
  return false if nc < 1000 || nc > 40000000 || nv > 500000 || f["flat_lits_bits"] == 32
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  return false unless lens[0] == 2 && lens[1] == 2
  n = lits[offs[0]+1]-lits[offs[0]]+1
  return false if n < 6 || n > 256
  first = 1+n*(n-1) / 2+n*n
  m = (nv-first+1-n*(n-1)+10*n) / (5*n)
  return false if m < 6 || m > 192 || first-1+n*(n-1)+n*(5*m-10) != nv
  return false if nc < 3*n*(n-1) / 2+2*n*(n-1)*(n-2)+n*n+n*(9*m-28)
  return false unless wassat_edge_counts(lits,offs,lens,nc,n,m,first,nv)
  adj = i8[m*m]
  return false unless wassat_edge_graph(lits,offs,lens,nc,n,m,adj)
  graph = i64[40]
  work[1] = wassat_edge_reduce(adj,m,graph)
  wassat_edge_impossible(graph,work[1],work)
