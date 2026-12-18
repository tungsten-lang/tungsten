# A layered design of odd side n contains concentric squares of sides
# n, n-2, ... , 1. A cell has one label shared across all its layers.
# Each layer also labels its rows and columns. A cell in a layer gives
# one unordered triple of labels (repetitions allowed). The sum of the
# square areas is exactly the number of such triples on n labels.
use residual_model
use xorshift
use layered_ring

# Read the first family of indicator gates, those testing for three
# zero labels. Each gate has three strings of n-1 unary thresholds.
# The binary implications are followed by the reverse implication,
# four clauses for the output comparator and its negative unit.
# Return the first threshold of each string as its identifier.
-> wassat_layer_gates(lits, offs, lens, nc, n, triples, pins, degree, ids) (i64[] i64[] i64[] i64 i64 i32[] i32[] i32[] i32[]) bool
  span = 3*(n-1) ## i64
  count = triples.size / 3 ## i64
  return false if count*(span+6) > nc
  ci = 0 ## i64
  row = 0 ## i64
  total = 0 ## i64
  while row < count
    gate = 0 ## i64
    j = 0 ## i64
    id = 0 ## i64
    while j < span
      return false if lens[ci] != 2
      a = lits[offs[ci]] ## i64
      b = lits[offs[ci]+1] ## i64
      return false if (a < 0) == (b < 0)
      x = a < 0 ? -a : -b ## i64
      y = a < 0 ? b : a ## i64
      gate = y if j == 0
      return false if gate != y
      k = j%(n-1) ## i64
      if k == 0
        if ids[x] == 0
          total += 1
          return false if total >= degree.size
          ids[x] = total
        id = ids[x]
        triples[3*row+j / (n-1)] = id
        degree[id] += 1
      slot = (n-1)*id+k ## i64
      return false if pins[slot] != 0 && pins[slot] != x
      pins[slot] = x
      j += 1
      ci += 1
    return false if lens[ci] != span+1 || lens[ci+5] != 1 || lits[offs[ci+5]] >= 0
    j = 1
    while j <= 4
      return false if lens[ci+j] != 3
      j += 1
    ci += 6
    row += 1
  total == degree.size-1

# An axis label occurs once per cell along its side. Its frequency
# identifies the layer. The outer square locates every cell label.
# Verify that inner squares reuse the corresponding cells.
-> wassat_layer_layout(n, triples, degree, layout) (i64 i32[] i32[] i32[]) bool
  h = (n+1) / 2 ## i64
  cells = 2*h*n ## i64
  where = i32[degree.size]
  seen = i8[degree.size]
  used = i32[2*h]
  filled = i8[h*n*n]
  pass = 0 ## i64
  while pass < 2
    row = 0 ## i64
    while row < triples.size
      a = triples[row] ## i64
      b = triples[row+1] ## i64
      c = triples[row+2] ## i64
      size = degree[a] ## i64
      return false if size%2 == 0 || size > n || degree[b] != size
      d = (n-size) / 2 ## i64
      side = 0 ## i64
      while side < 2
        id = triples[row+side] ## i64
        if seen[id] == 0
          section = side*h+d ## i64
          return false if used[section] >= size
          where[id] = d+used[section]
          used[section] += 1
          layout[section*n+where[id]] = id
          seen[id] = side+1
        return false if seen[id] != side+1
        side += 1
      cell = where[a]*n+where[b] ## i64
      if pass == 0
        return false if filled[d*n*n+cell] != 0
        filled[d*n*n+cell] = 1
        if d == 0
          return false if seen[c] != 0
          seen[c] = 3
          layout[cells+cell] = c
      else
        return false if layout[cells+cell] != c
      row += 3
    pass += 1
  true

# Dancing links for the exact cover. Each row chooses a label for a
# cell and covers one triple per layer containing the cell. The headers
# are the cells followed by the triples. Zero is the list sentinel.
-> wassat_layer_hide(l, r, up, down, col, sizes, k) (i32[] i32[] i32[] i32[] i32[] i32[] i64)
  l[r[k]] = l[k]
  r[l[k]] = r[k]
  i = down[k] ## i64
  while i != k
    j = r[i] ## i64
    while j != i
      down[up[j]] = down[j]
      up[down[j]] = up[j]
      sizes[col[j]] -= 1
      j = r[j]
    i = down[i]

-> wassat_layer_restore(l, r, up, down, col, sizes, k) (i32[] i32[] i32[] i32[] i32[] i32[] i64)
  i = up[k] ## i64
  while i != k
    j = l[i] ## i64
    while j != i
      down[up[j]] = j
      up[down[j]] = j
      sizes[col[j]] += 1
      j = l[j]
    i = up[i]
  r[l[k]] = k
  l[r[k]] = k

-> wassat_layer_search(l, r, up, down, col, sizes, rows, grid, n, m) (i32[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i64 i64[]) bool
  k = r[0] ## i64
  return true if k == 0
  m[1] += 1
  if m[1] > m[2] || ((m[1] & 1023) == 0 && clock_ms() >= m[0])
    m[3] = 1
    return false
  best = sizes[k] ## i64
  j = r[k] ## i64
  while j != 0
    if sizes[j] < best
      k = j
      best = sizes[j]
      return false if best == 0
    j = r[j]
  wassat_layer_hide(l,r,up,down,col,sizes,k)
  i = down[k] ## i64
  while i != k
    j = r[i]
    while j != i
      wassat_layer_hide(l,r,up,down,col,sizes,col[j])
      j = r[j]
    if wassat_layer_search(l,r,up,down,col,sizes,rows,grid,n,m)
      # A free apex adds a pair of axis labels to the center row.
      choice = rows[i] ## i64
      if choice >= n*n*n
        m[5] = choice / (n*n*n)-1
        choice %= n*n*n
      grid[choice / n] = choice%n
      return true
    return false if m[3] != 0
    j = l[i]
    while j != i
      wassat_layer_restore(l,r,up,down,col,sizes,col[j])
      j = l[j]
    i = down[i]
  wassat_layer_restore(l,r,up,down,col,sizes,k)
  false

# Rank a multiset by its sorted labels. Construct the same rank table
# for all permutations so row generation needs no comparisons.
-> wassat_layer_codes(n) (i64)
  codes = i32[n*n*n]
  k = n*n ## i64
  a = 0 ## i64
  while a < n
    b = a ## i64
    while b < n
      c = b ## i64
      while c < n
        k += 1
        codes[(a*n+b)*n+c] = k
        codes[(a*n+c)*n+b] = k
        codes[(b*n+a)*n+c] = k
        codes[(b*n+c)*n+a] = k
        codes[(c*n+a)*n+b] = k
        codes[(c*n+b)*n+a] = k
        c += 1
      b += 1
    a += 1
  codes

# Shuffle the axes independently. Fix the first one by color symmetry.
# A repeated unordered pair in a cell would repeat a triple regardless
# of its label, so reject that placement before building the cover.
-> wassat_layer_axes(n, axes, pairs, rng, ring) (i64 i32[] i32[] i64[] bool) bool
  width = (n+1) / 2*n ## i64
  start = ring ? 2*width : 0 ## i64
  while start < 2*width
    j = 0 ## i64
    while j < n
      axes[start+j] = j
      j += 1
    if start > 0
      j = n-1
      while j > 0
        i = (wassat_xorshift32(rng)*(j+1))>>32 ## i64
        tmp = axes[start+j] ## i64
        axes[start+j] = axes[start+i]
        axes[start+i] = tmp
        j -= 1
    start += n
  cell = 0 ## i64
  while cell < n*n
    pairs[cell] = -1
    cell += 1
  cell = 0
  while cell < n*n
    i = cell / n ## i64
    j = cell%n ## i64
    d = 0 ## i64
    while d <= i && d <= j && i+d < n && j+d < n
      break if ring && 2*d == n-1
      a = axes[d*n+i] ## i64
      b = axes[width+d*n+j] ## i64
      p = a < b ? a*n+b : b*n+a ## i64
      return false if pairs[p] == cell
      pairs[p] = cell
      d += 1
    cell += 1
  true

-> wassat_layer_build(n, axes, codes, l, r, up, down, col, sizes, rows, ring, high = -1, vertical = -1) (i64 i32[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] bool i64 i64) bool
  width = (n+1) / 2*n ## i64
  headers = sizes.size-1 ## i64
  j = 0 ## i64
  while j <= headers
    l[j] = j-1
    r[j] = j+1
    up[j] = j
    down[j] = j
    sizes[j] = 0
    j += 1
  l[0] = headers
  r[headers] = 0
  next_node = headers+1 ## i64
  # Replace each ordinary center row with one per possible apex pair.
  count = n*n*n ## i64
  cursor = 0 ## i64
  while cursor < (ring ? 2*count : count)
    row = cursor ## i64
    cursor += 1
    apex = row >= count
    top = 0 ## i64
    if apex
      top = (row-count) / n
      row = ((n*n) / 2)*n+row%n
    cell = row / n ## i64
    i = cell / n ## i64
    j = cell%n
    value = row%n ## i64
    next if ring && !apex && cell == (n*n) / 2
    next if ring && (i == 0 || j == 0 || i+1 == n || j+1 == n) && value != j
    if apex
      # All unordered pairs are possible on the one-cell layer.
      # A pair already used lower down repeats the same triple.
      a = top / n ## i64
      b = top%n ## i64
      next if high >= 0 && (value != vertical || a > high+1 || b > (a > high ? a : high)+1)
      d = 0 ## i64
      while 2*d < n-1
        x = axes[d*n+i] ## i64
        y = axes[width+d*n+j] ## i64
        break if (a == x && b == y) || (a == y && b == x)
        d += 1
      next if a > b || 2*d < n-1
    tag = apex ? row+(top+1)*count : row ## i64
    first = next_node ## i64
    d = -1 ## i64
    while d <= i && d <= j && i+d < n && j+d < n
      k = cell+1 ## i64
      if d >= 0
        a = axes[d*n+i] ## i64
        b = axes[width+d*n+j] ## i64
        if apex && 2*d == n-1
          a = top / n
          b = top%n
        k = codes[(n*a+b)*n+value]
      sizes[k] += 1
      col[next_node] = k
      rows[next_node] = tag
      up[next_node] = up[k]
      down[next_node] = k
      down[up[k]] = next_node
      up[k] = next_node
      l[next_node] = next_node-1
      r[next_node] = next_node+1
      next_node += 1
      d += 1
    l[first] = next_node-1
    r[next_node-1] = first
  j = 1
  while j <= headers
    return false if sizes[j] == 0
    j += 1
  true

# Swapping reflected rows (or columns) through every layer preserves
# the triples. Put each outer pair in ascending order for encodings
# that break the reflection symmetry.
-> wassat_layer_orient(n, axes, grid) (i64 i32[] i32[])
  side = 0 ## i64
  while side < 2
    start = side*((n+1) / 2)*n ## i64
    i = 0 ## i64
    while i < n / 2
      j = n-1-i ## i64
      if axes[start+i] > axes[start+j]
        d = 0 ## i64
        while d <= i
          base = start+d*n ## i64
          tmp = axes[base+i] ## i64
          axes[base+i] = axes[base+j]
          axes[base+j] = tmp
          d += 1
        k = 0 ## i64
        while k < n
          a = side == 0 ? i*n+k : k*n+i ## i64
          b = side == 0 ? j*n+k : k*n+j ## i64
          tmp = grid[a]
          grid[a] = grid[b]
          grid[b] = tmp
          k += 1
      i += 1
    side += 1

# m holds the deadline, visited nodes, current node limit, stop flag
# for this placement, number of attempts and the selected apex pair.
-> wassat_layer_design(n, axes, grid, m, ring, split = false, vertical = -1) (i64 i32[] i32[] i64[] bool bool i64) bool
  headers = n*n+n*(n+1)*(n+2) / 6 ## i64
  # One node per header, plus n incident options for every cell and
  # n options for every cell occurrence over all layers.
  cap = 1+(n+1)*headers ## i64
  cap += n*n*n*((n+1) / 2+1) if ring
  l = i32[cap]
  r = i32[cap]
  up = i32[cap]
  down = i32[cap]
  col = i32[cap]
  rows = i32[cap]
  sizes = i32[headers+1]
  codes = wassat_layer_codes(n)
  pairs = i32[n*n]
  rng = i64[1]
  rng[0] = 1
  # Off-center entries permute independently on the two five-cell
  # axes, the two three-cell axes and the interior of the base row.
  stride = 24*24*24*2*2 ## i64
  used = i32[headers+1]
  high = -1 ## i64
  index = 0 ## i64
  while (split || m[4] < 20000) && clock_ms() < m[0]
    if vertical >= 0
      return false unless wassat_ring_center_axes(n,axes,index / stride,index%stride,vertical)
      if index%stride == 0
        high = wassat_ring_center_prefix(n,axes,codes,used,vertical)
        if high < 0
          index += stride
          next
      index += 1
      # These pairs are interchangeable under reflection.
      next if axes[1] > axes[n-2] || axes[2] > axes[n-3]
    elsif split
      return false unless wassat_ring_split_axes(n,axes,m[4])
    elsif ring
      return false unless wassat_ring_axes(n,axes,m[4])
    m[4] += 1
    if wassat_layer_axes(n,axes,pairs,rng,ring) && wassat_layer_build(n,axes,codes,l,r,up,down,col,sizes,rows,ring,high,vertical)
      m[2] = m[1]+8192
      m[3] = 0
      if wassat_layer_search(l,r,up,down,col,sizes,rows,grid,n,m)
        if ring
          axes[(n*n) / 2] = m[5] / n
          axes[axes.size / 2+(n*n) / 2] = m[5]%n
        next if split && vertical < 0 && !wassat_ring_first_use(n,axes,grid)
        wassat_layer_orient(n,axes,grid)
        return true
  false

-> wassat_layer_model(formula, deadline)
  nc = formula["flat_ncl"]
  nv = formula["nvars"]
  return nil if nc < 100 || nv < 32 || nv > 1000000 || nc > 8000000 || formula["flat_lits_bits"] == 32
  lens = formula["flat_lens"]
  span = 0
  while span <= 24 && lens[span] == 2
    span += 1
  if span >= 4 && span <= 12 && span%4 == 0 && lens[span] == span+1 && lens[span+6] == 1
    n = span / 2+1
    layout = i32[n*(n+1)+n*n]
    pins = i32[(layout.size+1)*(n-1)]
    if wassat_ring_gates(formula["flat_lits"],formula["flat_offs"],lens,nc,n,layout,pins)
      return wassat_layer_complete(formula,deadline,n,layout,pins,true)
  return nil if span < 6 || span > 24 || span%6 != 0 || lens[span] != span+1
  n = span / 3+1
  h = (n+1) / 2
  labels = n*n+2*h*h
  triples = i32[n*(n+1)*(n+2) / 2]
  pins = i32[(labels+1)*(n-1)]
  degree = i32[labels+1]
  return nil unless wassat_layer_gates(formula["flat_lits"],formula["flat_offs"],lens,nc,n,
    triples,pins,degree,i32[nv+1])
  layout = i32[2*n*h+n*n]
  return nil unless wassat_layer_layout(n,triples,degree,layout)
  wassat_layer_complete(formula,deadline,n,layout,pins,false)

-> wassat_layer_complete(formula, deadline, n, layout, pins, ring, split = false, vertical = -1)
  nv = formula["nvars"]
  axes = i32[n*(n+1)]
  grid = i32[n*n]
  m = i64[6]
  m[0] = deadline
  return nil unless wassat_layer_design(n,axes,grid,m,ring,split,vertical)
  values = i8[nv+1]
  i = 0
  while i < layout.size
    id = layout[i]
    if id != 0
      x = i < axes.size ? axes[i] : grid[i-axes.size]
      k = 0
      while k < n-1
        values[pins[id*(n-1)+k]] = k < x ? 1 : -1
        k += 1
    i += 1
  model = wassat_residual_model(formula,values,deadline)
  return nil if model == nil
  {"lane": "layered_triples", "model": model, "meta": [n,m[4],m[1]]}

# A fixed center changes the base axes. With a free center try
# ordered axes, propagating them before searching the interior.
-> wassat_split_ring(formula, deadline)
  nc = formula["flat_ncl"]; nv = formula["nvars"]
  return nil if nc < 100 || nv < 32 || nv > 1000000 || nc > 8000000 || formula["flat_lits_bits"] == 32
  n = 7
  width = n*(n+1) / 2
  layout = i32[2*width+n*n]
  pins = i32[(layout.size+1)*(n-1)]
  ls = formula["flat_lits"]; cs = formula["flat_offs"]; cl = formula["flat_lens"]
  return nil unless wassat_ring_gates(ls,cs,cl,nc,n,layout,pins)
  if layout[2*width+(n*n) / 2] == 0
    return wassat_layer_complete(formula,deadline,n,layout,pins,true,true,0)
  values = i8[nv+1]
  i = 0
  while i < 2*n
    id = layout[i < n ? i : width+i-n]
    if id != 0
      k = 0
      while k < n-1
        values[pins[id*(n-1)+k]] = k < i%n ? 1 : -1
        k += 1
    i += 1
  if wassat_residual_reduce(ls,cs,cl,i32[0],i32[0],nc,values,i32[nc],deadline) >= 0
    ordered = wassat_layer_complete(formula,deadline,n,layout,pins,true,true)
    return ordered if ordered != nil
  wassat_layer_complete(formula,deadline,n,layout,pins,true,true,2)
