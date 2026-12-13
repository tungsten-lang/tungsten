# Search for an independent set covering the positive clauses. Inserting
# a variable evicts *all* its conflicting neighbors. Score the whole move
# before making it, including rows that lose their last two witnesses at
# once. Mixed clauses are left for replay, so misses cannot refute the CNF.
use backdoor

# A positive row is a star when one member conflicts with every other
# member. Choosing that center settles the row with a single witness.
# Ambiguous rows keep the ordinary score. Read the exclusion matrix
# before it is compacted into adjacency lists.
-> wassat_cover_center(lits, off, width, adj, stride) (i64[] i64 i64 i32[] i64) i64
  return 0 if width < 3
  found = 0 ## i64
  i = 0 ## i64
  while i < width
    v = lits[off+i] ## i64
    j = 0 ## i64
    while j < width
      break if i != j && adj[v*stride+lits[off+j]] == 0
      j += 1
    if j == width
      return 0 if found != 0
      found = v
    i += 1
  found

# hits and adj store fixed-width incidence lists. The first entry in each
# list gives its length. During decoding the adjacency lists are bitmaps,
# compacted after duplicate edges are removed.
-> wassat_cover_walk_decode(lits, offs, lens, nv, nc, rows, hits, adj, stride, centers, m) (i64[] i64[] i64[] i64 i64 i32[] i32[] i32[] i64 i32[] i64[]) bool
  g = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    off = offs[ci] ## i64
    k = lens[ci] ## i64
    return false if k < 1 || k > 96
    a = lits[off] ## i64
    b = (k > 1 ? lits[off+1] : 0) ## i64
    return false if a == 0 || (k == 1 && a < 0)
    if a < 0 && b < 0
      return false if k != 2 || a == b || a < -nv || b < -nv
      adj[(-a)*stride-b] = 1
      adj[(-b)*stride-a] = 1
      m[1] += 1
    elsif a > 0
      return false if g == nv
      g += 1
      rows[g] = ci
      j = 0 ## i64
      while j < k
        v = lits[off+j] ## i64
        return false if v < 1 || v > nv
        base = v*stride ## i64
        num = hits[base] ## i64
        return false if hits[base+num] == g && num > 0
        hits[base] = num+1
        hits[base+num+1] = g
        j += 1
      m[2] += k
    else
      # Only skip implications with an all-positive consequent.
      j = 1 ## i64
      while j < k
        return false if lits[off+j] <= 0
        j += 1
    ci += 1
  return false if g != nv || m[1] < nv || m[2] < 3*nv
  order = i32[stride]
  row_order = false
  if m[2] < 16*nv
    # In closed-neighborhood encodings each vertex heads one row. Evict
    # neighbors in row order when possible so renumbering the variables
    # doesn't change which neighbor gets which random tabu tenure.
    seen = i8[stride]
    distinct = true
    g = 1
    while g <= nv
      ci = rows[g]
      centers[g] = wassat_cover_center(lits,offs[ci],lens[ci],adj,stride)
      m[4] += 1 if centers[g] != 0
      head = lits[offs[ci]] ## i64
      distinct = false if seen[head] != 0
      seen[head] = 1
      order[g] = head
      g += 1
    row_order = distinct && 2*m[4] > nv
  neighbors = i32[stride]
  v = 1 ## i64
  while v <= nv
    base = v*stride ## i64
    j = 1 ## i64
    num = 0 ## i64
    while j <= nv
      w = row_order ? order[j] : j ## i64
      if adj[base+w] != 0
        num += 1
        neighbors[num] = w
      j += 1
    j = 1
    while j <= num
      adj[base+j] = neighbors[j]
      j += 1
    adj[base] = num
    v += 1
  true

-> wassat_cover_walk_score(v, stride, hits, adj, selected, counts, weight, evict) (i64 i64 i32[] i32[] i8[] i32[] i32[] i32[]) i64
  delta = 0 ## i64
  base = v*stride ## i64
  n = 0 ## i64
  j = 1 ## i64
  while j <= adj[base]
    w = adj[base+j] ## i64
    if selected[w] != 0
      b = w*stride ## i64
      evict[n] = b
      n += 1
      k = 1 ## i64
      while k <= hits[b]
        g = hits[b+k] ## i64
        counts[g] -= 1
        delta += weight[g] if counts[g] == 0
        k += 1
    j += 1
  j = 1
  while j <= hits[base]
    g = hits[base+j] ## i64
    delta -= weight[g] if counts[g] == 0
    j += 1
  while n > 0
    n -= 1
    b = evict[n] ## i64
    k = 1
    while k <= hits[b]
      counts[hits[b+k]] += 1
      k += 1
  delta

# The inverse index maps uncovered rows into a dense, unordered set.
-> wassat_cover_walk_update(v, change, stride, hits, selected, counts, bad, index, size) (i64 i64 i64 i32[] i8[] i32[] i32[] i32[] i64) i64
  selected[v] += change
  base = v*stride ## i64
  j = 1 ## i64
  while j <= hits[base]
    g = hits[base+j] ## i64
    counts[g] += change
    if counts[g] == 0
      size += 1
      bad[size] = g
      index[g] = size
    elsif index[g] > 0
      u = bad[size] ## i64
      index[u] = index[g]
      bad[index[g]] = u
      index[g] = 0
      size -= 1
    j += 1
  size

-> wassat_cover_walk_trial(lits, offs, lens, nv, rows, hits, adj, stride, selected, centers, m, deadline) (i64[] i64[] i64[] i64 i32[] i32[] i32[] i64 i8[] i32[] i64[] i64) bool
  counts = i32[stride]
  bad = i32[stride]
  index = i32[stride]
  weight = i32[stride]
  evict = i32[stride]
  tabu = i32[stride]
  rng = i64[1]
  rng[0] = 1
  size = nv ## i64
  i = 1 ## i64
  while i <= nv
    bad[i] = i
    index[i] = i
    weight[i] = 1
    i += 1
  # Close unit rows before the walk. A chosen variable with no alternative
  # excludes its neighbors permanently, which can force another row.
  changed = true
  while changed
    return false if clock_ms() >= deadline
    changed = false
    i = 1
    while i <= nv
      if counts[i] == 0
        ci = rows[i] ## i64
        off = offs[ci] ## i64
        pick = 0 ## i64
        j = 0 ## i64
        while j < lens[ci]
          v = lits[off+j] ## i64
          if tabu[v] == 0
            if pick != 0
              pick = -1
              break
            pick = v
          j += 1
        return false if pick == 0
        if pick > 0
          size = wassat_cover_walk_update(pick,1,stride,hits,selected,counts,bad,index,size)
          base = pick*stride ## i64
          j = 1
          while j <= adj[base]
            tabu[adj[base+j]] = 1000000000
            j += 1
          changed = true
      i += 1
  # Lengthen the ban on reinsertion as the average row gets wider.
  tenure = 1 + m[2] / (16*nv) ## i64
  interval = tenure + 3 ## i64
  # On sparse stars, the alternatives can evict several witnesses.
  # Prefer the center, discourage immediate reversals and let the walk
  # make up to a sweep before increasing the penalties on uncovered rows.
  stars = 2*m[4] > nv
  if stars
    tenure = 3
    interval = nv < 500 ? nv : 500
  step = 1 ## i64
  while size > 0 && step <= 250000
    return false if (step & 127) == 1 && clock_ms() >= deadline
    row = bad[1+wassat_xorshift32(rng)%size] ## i64
    ci = rows[row] ## i64
    off = offs[ci] ## i64
    best = 1000000000 ## i64
    ties = 0 ## i64
    pick = 0 ## i64
    j = 0 ## i64
    while j < lens[ci]
      v = lits[off+j] ## i64
      if tabu[v] <= step
        delta = wassat_cover_walk_score(v,stride,hits,adj,selected,counts,weight,evict) ## i64
        delta -= 2*weight[row] if stars && v == centers[row]
        if delta < best
          best = delta
          ties = 0
        if delta == best
          ties += 1
          pick = v if wassat_xorshift32(rng)%ties == 0
      j += 1
    if pick != 0
      base = pick*stride ## i64
      j = 1
      while j <= adj[base]
        w = adj[base+j] ## i64
        if selected[w] != 0
          size = wassat_cover_walk_update(w,-1,stride,hits,selected,counts,bad,index,size)
          tabu[w] = step + 1 + wassat_xorshift32(rng)%tenure
        j += 1
      size = wassat_cover_walk_update(pick,1,stride,hits,selected,counts,bad,index,size)
    if step%interval == 0
      j = 1
      while j <= size
        weight[bad[j]] += 1
        j += 1
      if step%(200*interval) == 0
        j = 1
        while j <= nv
          weight[j] = (weight[j] >> 1)+1
          j += 1
    step += 1
  m[3] = step-1
  size == 0

-> wassat_cover_walk(formula, result, deadline)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return result if nv < 3 || nv > 1024 || nc < 2*nv || nc > 100000
  return result if formula["flat_lits_bits"] == 32 || clock_ms() >= deadline
  stride = nv+1
  rows = i32[stride]
  hits = i32[stride*stride]
  adj = i32[stride*stride]
  centers = i32[stride]
  m = i64[5]
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  return result unless wassat_cover_walk_decode(lits,offs,lens,nv,nc,rows,hits,adj,stride,centers,m)
  selected = i8[stride]
  return result unless wassat_cover_walk_trial(lits,offs,lens,nv,rows,hits,adj,stride,selected,centers,m,deadline)
  model = i64[nv]
  v = 1
  while v <= nv
    model[v-1] = selected[v] == 1 ? v : -v
    v += 1
  return result unless wassat_model_satisfies?(formula,model)
  result["model"] = model
  result["status"] = 1
  result["recognized"] = true
  result["bits"] = nv
  result["samples"] = nv
  result["trials"] = m[3]
  result
