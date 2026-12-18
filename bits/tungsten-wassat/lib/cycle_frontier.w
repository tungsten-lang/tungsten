# Model proposals for directed tour encodings. Consecutive pairs of
# variables represent the two directions of an edge. Recover vertices
# from the outgoing choices after the repeated counter-domain clauses.
# The actual counter transition can vary. Leave it to propagation, and
# check every clause before accepting a tour.
use model_proposal
use solver

-> wassat_tour_vertices(lits, offs, lens, nc) (i64[] i64[] i64[] i64) i64
  ci = 0 ## i64
  while ci+4 < nc && lens[ci] == 2 && lens[ci+1] == 2 && lens[ci+2] == 2 && lens[ci+3] == 3
    break if lits[offs[ci]] <= 0 || lits[offs[ci+1]] >= 0 || lits[offs[ci+2]] >= 0 || lits[offs[ci+3]] <= 0
    ci += 4
  ci / 4

-> wassat_tour_graph(lits, offs, lens, nc, n, start, arcs, owner) (i64[] i64[] i64[] i64 i64 i32[] i32[] i32[]) bool
  ci = 4*n ## i64
  v = 0 ## i64
  size = 0 ## i64
  while v < n
    return false if ci >= nc
    degree = lens[ci] ## i64
    return false if degree < 2 || degree > 15 || size+degree > arcs.size
    i = 0 ## i64
    while i < degree
      e = lits[offs[ci]+i] ## i64
      return false if e < 1 || e >= owner.size || owner[e] != 0
      arcs[size] = e
      owner[e] = v+1
      size += 1
      i += 1
    # Pairwise exclusions and counter-based at-most-one encodings
    # both place their binary clauses before the next choice.
    ci += 1
    while ci < nc && lens[ci] == 2 && (lits[offs[ci]] < 0 || lits[offs[ci]+1] < 0)
      ci += 1
    v += 1
    start[v] = size
  return false if size%2 != 0 || size >= owner.size || ci >= nc
  e = 1 ## i64
  while e <= size
    return false if owner[e] == 0 || owner[e] == owner[1+((e-1)^1)]
    e += 1
  true

# Keep a stable slot for each edge from its first endpoint to its
# second. Release old slots only after allocating the new ones, so a
# transition never confuses an outgoing edge with an incoming one.
-> wassat_tour_order(n, root, start, arcs, owner, order, rank, slot) (i64 i64 i32[] i32[] i32[] i32[] i32[] i32[]) i64
  i = 0 ## i64
  while i < n
    rank[i] = 0
    i += 1
  front = 0 ## i64
  last = 1 ## i64
  order[0] = root
  rank[root] = 1
  used = 0 ## i64
  width = 0 ## i64
  while front < last
    v = order[front] ## i64
    free = 0 ## i64
    j = start[v] ## i64
    while j < start[v+1]
      e = arcs[j] ## i64
      rev = 1+((e-1)^1) ## i64
      u = owner[rev]-1 ## i64
      if rank[u] == 0
        order[last] = u
        last += 1
        rank[u] = last
      if rank[u] <= front
        free |= 1 << slot[e]
      else
        return 0 if used == 32767
        pos = ctz(used ^ 32767) ## i64
        used |= 1 << pos
        slot[e] = pos
        slot[rev] = pos
        width = pos+1 if pos >= width
      j += 1
    used ^= free
    front += 1
  last == n ? width : 0

# Each nonzero nibble points to the other endpoint of a partial path
# (slot plus one). Join the two edges selected here, rejecting any
# choice that drops a path or closes a cycle before the last vertex.
-> wassat_tour_join(state, choice, v, start, arcs, owner, rank, slot, final) (i64 i64 i64 i32[] i32[] i32[] i32[] i32[] bool) i64
  left = -1 ## i64
  right = -1 ## i64
  j = start[v] ## i64
  while j < start[v+1]
    e = arcs[j] ## i64
    pos = slot[e] ## i64
    paired = ((state >> (4*pos)) & 15)-1 ## i64
    take = (choice & (1 << (j-start[v]))) != 0
    if rank[owner[1+((e-1)^1)]-1] < rank[v]
      return -1 if take != (paired >= 0)
    if take
      tip = paired < 0 ? pos : paired ## i64
      if left < 0
        left = tip
      else
        return final ? 0 : -1 if left == pos
        right = tip
      state &= (15 << (4*pos)) ^ -1
    j += 1
  return -1 if final || right < 0
  state &= ((15 << (4*left)) | (15 << (4*right))) ^ -1
  state | ((right+1) << (4*left)) | ((left+1) << (4*right))

# Iterative search, one stack frame per vertex. A bounded memo table
# stores the most recent partial path matching at a given depth. A
# collision evicts an entry and can only cause repeated work.
-> wassat_tour_search(n, start, arcs, owner, order, rank, slot, chosen, stats, deadline) (i64 i32[] i32[] i32[] i32[] i32[] i32[] i32[] i64[] i64) bool
  size = 1024 ## i64
  while size < 256*n
    size *= 2
  keys = i64[size]
  levels = i32[size]
  stack = i64[n]
  d = 0 ## i64
  while d >= 0
    v = order[d] ## i64
    state = stack[d] ## i64
    if chosen[v] == 0
      if (stats[2] & 1023) == 0
        return false if stats[2] >= 8000000 || clock_ms() >= deadline
      stats[2] += 1
      h = state ^ (state >> 30) ## i64
      h ^= h >> 15
      h = ((h & (size-1))*1000003+d*65537) & (size-1)
      if levels[h] == d+1 && keys[h] == state
        d -= 1
        next
      levels[h] = d+1
      keys[h] = state
    choice = chosen[v]+1 ## i64
    stop = 1 << (start[v+1]-start[v]) ## i64
    while choice < stop && popcount(choice) != 2
      choice += 1
    if choice == stop
      chosen[v] = 0
      d -= 1
      next
    chosen[v] = choice
    result = wassat_tour_join(state,choice,v,start,arcs,owner,rank,slot,d+1 == n)
    if result >= 0
      d += 1
      return true if d == n
      stack[d] = result
  false

-> wassat_tour_orient(n, direction, start, arcs, owner, chosen, values) (i64 i64 i32[] i32[] i32[] i32[] i8[]) bool
  e = 1 ## i64
  while e <= start[n]
    values[e] = -1
    e += 1
  v = 0 ## i64
  back = 0 ## i64
  step = 0 ## i64
  while step < n
    j = start[v] ## i64
    while j < start[v+1]
      if (chosen[v] & (1 << (j-start[v]))) != 0 && arcs[j] != back
        break if direction == 0
        direction -= 1
      j += 1
    return false if j == start[v+1]
    e = arcs[j]
    values[e] = 1
    back = 1+((e-1)^1)
    v = owner[back]-1
    step += 1
    return false if v == 0 && step < n
  v == 0

# A connected region with just two exits must be traversed as a
# single path. Close the exits through a temporary vertex, then use
# the narrow-frontier solver on the region in isolation. Local arc
# order is unchanged, so the resulting choices map back directly.
-> wassat_tour_region(start, arcs, owner, vertices, index, size, deadline)
  n = size+1
  first = i32[n+1]
  count = 2+size*(start[vertices[0]+1]-start[vertices[0]])
  local = i32[count]
  source = i32[count+1]
  reverse = i32[owner.size]
  exit_count = 0
  used = 0
  pos = 2
  i = 1
  while i < n
    v = vertices[i-1]
    first[i] = pos
    j = start[v]
    while j < start[v+1]
      e = arcs[j]
      rev = 1+((e-1)^1)
      id = reverse[e]
      if id == 0
        id = used+1
        used += 2
        return nil if used > count
        if index[owner[rev]-1] == 0
          return nil if exit_count >= 2
          local[exit_count] = id+1
          source[id+1] = 1
          exit_count += 1
        else
          reverse[rev] = id+1
      local[pos] = id
      source[id] = i+1
      j += 1
      pos += 1
    i += 1
  first[n] = pos
  return nil if exit_count != 2 || used != count || pos != count
  order = i32[n]
  rank = i32[n]
  slot = i32[count+1]
  chosen = i32[n]
  return nil if wassat_tour_order(n,0,first,local,source,order,rank,slot) == 0
  return nil unless wassat_tour_search(n,first,local,source,order,rank,slot,chosen,i64[3],deadline)
  chosen

# Equal vertex degree is only a cheap way to propose regions.
-> wassat_tour_paths(n, start, arcs, owner, clauses, deadline)
  marked = i8[n]
  index = i32[n]
  vertices = i32[n]
  root = 0
  while root < n && clock_ms() < deadline
    degree = start[root+1]-start[root]
    if marked[root] == 0 && degree >= 3
      marked[root] = 1
      vertices[0] = root
      index[root] = 1
      size = 1
      at = 0
      exits = 0
      while at < size
        v = vertices[at]
        at += 1
        j = start[v]
        while j < start[v+1]
          u = owner[1+((arcs[j]-1)^1)]-1
          if start[u+1]-start[u] != degree
            exits += 1
          elsif marked[u] == 0
            marked[u] = 1
            vertices[size] = u
            size += 1
            index[u] = size
          j += 1
      if exits == 2 && size >= 3
        path = wassat_tour_region(start,arcs,owner,vertices,index,size,deadline)
        if path != nil
          i = 0
          while i < size
            v = vertices[i]
            j = start[v]
            while j < start[v+1]
              if (path[i+1] & (1 << (j-start[v]))) != 0
                clauses.push([(arcs[j]+1) / 2])
              j += 1
            i += 1
      i = 0
      while i < size
        index[vertices[i]] = 0
        i += 1
    root += 1

# A wide frontier can still have small separating cuts. Start with the
# undirected degree-two relaxation, one Boolean per pair of opposite
# arcs. A proper subtour must have at least two edges crossing its cut
# in any Hamiltonian cycle. Add these constraints incrementally.
-> wassat_tour_relax(n, start, arcs)
  clauses = []
  v = 0
  while v < n
    lo = start[v]
    hi = start[v+1]
    i = lo
    while i < hi
      positive = []
      j = lo
      while j < hi
        positive.push((arcs[j]+1) / 2) if i != j
        k = j+1
        while i < j && k < hi
          clauses.push([-((arcs[i]+1) / 2),-((arcs[j]+1) / 2),-((arcs[k]+1) / 2)])
          k += 1
        j += 1
      clauses.push(positive)
      i += 1
    v += 1
  clauses

# Mark the component of each vertex in this two-factor. Keep its
# local arc mask for the existing orientation and replay checks.
-> wassat_tour_components(n, start, arcs, owner, selected, chosen, parts, queue) (i64 i32[] i32[] i32[] i8[] i32[] i32[] i32[]) i64
  v = 0 ## i64
  while v < n
    parts[v] = 0
    chosen[v] = 0
    j = start[v] ## i64
    while j < start[v+1]
      if selected[(arcs[j]-1) / 2] != 0
        chosen[v] |= 1 << (j-start[v])
      j += 1
    return 0 if popcount(chosen[v]) != 2
    v += 1
  count = 0 ## i64
  v = 0
  while v < n
    if parts[v] == 0
      count += 1
      parts[v] = count
      queue[0] = v
      at = 0 ## i64
      size = 1 ## i64
      while at < size
        u = queue[at] ## i64
        at += 1
        bits = chosen[u] ## i64
        while bits != 0
          e = arcs[start[u]+ctz(bits)] ## i64
          bits &= bits-1
          other = owner[1+((e-1)^1)]-1 ## i64
          if parts[other] == 0
            parts[other] = count
            queue[size] = other
            size += 1
    v += 1
  count

-> wassat_tour_cuts(n, start, arcs, owner, chosen, stats, deadline)
  return false if start[n] > 32000 || clock_ms() >= deadline
  # Bound the number of ternary at-most-two clauses before allocation.
  triples = 0
  n.times -> (v)
    d = start[v+1]-start[v]
    triples += d*(d-1)*(d-2) / 6
  return false if triples > 200000
  clauses = wassat_tour_relax(n,start,arcs)
  wassat_tour_paths(n,start,arcs,owner,clauses,deadline)
  solver = Wassat.new(start[n] / 2,clauses,0,0)
  solver.disable_walk
  parts = i32[n]
  queue = i32[n]
  selected = i8[start[n] / 2]
  added = 0
  while stats[2] < 12000 && added < 300000 && clock_ms() < deadline
    stats[2] += 1
    result = solver.solve_assuming_budget([],50000)
    return false unless result["status"] == 1
    model = result["model"]
    e = 0
    while e < selected.size
      selected[e] = model[e] > 0 ? 1 : 0
      e += 1
    count = wassat_tour_components(n,start,arcs,owner,selected,chosen,parts,queue)
    return false if count == 0
    return true if count == 1
    cuts = []
    loops = []
    count.times ->
      cuts.push([])
      loops.push([])
    v = 0
    while v < n
      j = start[v]
      while j < start[v+1]
        e = arcs[j]
        other = owner[1+((e-1)^1)]-1
        if parts[v] != parts[other]
          cuts[parts[v]-1].push((e+1) / 2)
        elsif v < other && selected[(e-1) / 2] != 0
          loops[parts[v]-1].push(-((e+1) / 2))
        j += 1
      v += 1
    # A short subtour can also be forbidden by one small clause.
    loops.each -> (cycle)
      if cycle.size <= 128
        solver.install_pruning_clause(cycle,false,true)
        added += 1
    i = 0
    while i < count
      cut = cuts[i]
      return false if cut.size < 2 || cut.size > 2048
      if cut.size > 24
        # Use only the weaker, nonempty cut for a large boundary.
        solver.install_pruning_clause(cut,false,true)
        added += 1
      else
        cut.each -> (skip)
          row = []
          cut.each -> (x) row.push(x) if x != skip
          solver.install_pruning_clause(row,false,true)
          added += 1
      i += 1
      break if count == 2
  false

-> wassat_tour_model(formula, deadline, stats)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if formula["flat_lits_bits"] == 32 || nc < 32 || nv > 200000 || nc > 2000000
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  n = wassat_tour_vertices(lits,offs,lens,nc)
  return nil if n < 3 || n > 8192 || 2*n > nv
  start = i32[n+1]
  owner = i32[nv+1]
  arcs = i32[nv]
  return nil unless wassat_tour_graph(lits,offs,lens,nc,n,start,arcs,owner)
  stats[0] = n
  order = i32[n]
  rank = i32[n]
  slot = i32[nv+1]
  chosen = i32[n]
  root = 0
  while root < n && root < 16 && stats[1] == 0
    stats[1] = wassat_tour_order(n,root,start,arcs,owner,order,rank,slot)
    root += 1
  if stats[1] == 0
    return nil unless wassat_tour_cuts(n,start,arcs,owner,chosen,stats,deadline)
  else
    return nil unless wassat_tour_search(n,start,arcs,owner,order,rank,slot,chosen,stats,deadline)
  direction = 0
  while direction < 2 && clock_ms() < deadline
    values = i8[nv+1]
    if wassat_tour_orient(n,direction,start,arcs,owner,chosen,values)
      model = wassat_proposal_complete(formula,values,deadline,n+2)
      return model if model != nil && wassat_model_satisfies?(formula,model)
    direction += 1
  nil
