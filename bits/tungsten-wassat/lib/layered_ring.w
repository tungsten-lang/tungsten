# A fixed boundary removes the vertical threshold wires of every edge
# cell. In traversal order (row, column, layer), the all-zero indicator
# on the first column has only the two axis inputs. On the other edges
# the fixed column label already excludes zero, leaving a negative unit.
# Bind the surviving threshold wires directly to the layer layout. This
# only proposes labels. Residual solving and replay check all the gates.
-> wassat_ring_gates(lits, offs, lens, nc, n, layout, pins) (i64[] i64[] i64[] i64 i64 i32[] i32[]) bool
  width = n*(n+1) / 2 ## i64
  ci = 0 ## i64
  row = 0 ## i64
  while row < n
    col = 0 ## i64
    while col < n
      depth = 0 ## i64
      while depth <= row && depth <= col && depth+row < n && depth+col < n
        return false if ci >= nc
        edge = row == 0 || col == 0 || row == n-1 || col == n-1
        if edge && col != 0
          return false if lens[ci] != 1 || lits[offs[ci]] >= 0
          ci += 1
        else
          # Some encoders also fix the central vertical axis to zero.
          center = 2*row == n-1 && 2*col == n-1
          short = edge || (center && ci+2*(n-1) < nc && lens[ci+2*(n-1)] == 2*(n-1)+1)
          span = (short ? 2 : 3)*(n-1) ## i64
          return false if ci+span+6 > nc || lens[ci+span] != span+1
          gate = 0 ## i64
          j = 0 ## i64
          while j < span
            return false if lens[ci+j] != 2
            q = offs[ci+j] ## i64
            a = lits[q] ## i64
            b = lits[q+1] ## i64
            pin = a < 0 ? 0-a : 0-b ## i64
            hit = a < 0 ? b : a ## i64
            return false if pin <= 0 || hit <= 0 || (j > 0 && hit != gate)
            gate = hit
            side = j / (n-1) ## i64
            index = depth*n+row ## i64
            index = width+depth*n+col if side == 1
            index = 2*width+row*n+col if side == 2
            layout[index] = index+1
            slot = (index+1)*(n-1)+j%(n-1) ## i64
            return false if pins[slot] != 0 && pins[slot] != pin
            pins[slot] = pin
            j += 1
          ci += span+1
          j = 0
          while j < 4
            return false if lens[ci+j] != 3
            j += 1
          return false if lens[ci+4] != 1 || lits[offs[ci+4]] >= 0
          ci += 5
        depth += 1
      col += 1
    row += 1
  true

# Choose the first k entries of a permutation, returning the quotient
# for the next choice. Advancing the rank visits each prefix once.
-> wassat_ring_permute(a, start, size, k, rank) (i32[] i64 i64 i64 i64) i64
  j = 0 ## i64
  while j < k
    i = j+rank%(size-j) ## i64
    rank /= size-j
    x = a[start+j] ## i64
    a[start+j] = a[start+i]
    a[start+i] = x
    j += 1
  rank

# As the square shrinks, keep the labels lost from its perimeter in
# play. Cycle one interior axis, put the two ends on the other and
# enumerate injections of the interior labels between them. The next
# layer shares the newly removed pair and splits the outer ends. The
# one-cell apex is free in the cover. This restricted family is only
# a heuristic. Exhaustion leaves the formula to the ordinary solver.
-> wassat_ring_axes(n, axes, rank) (i64 i32[] i64) bool
  width = n*(n+1) / 2 ## i64
  i = 0 ## i64
  while i < n
    axes[i] = i
    axes[width+i] = i
    i += 1
  if n >= 5
    i = 1
    while i < n-1
      axes[n+i] = i
      axes[width+n+i] = i == 1 ? n-2 : i-1
      i += 1
    rank = wassat_ring_permute(axes,n+1,n-2,n-4,rank)
    i = n-4
    while i > 0
      axes[n+i+1] = axes[n+i]
      i -= 1
    axes[n+1] = 0
    axes[2*n-2] = n-1
  if n >= 7
    side = rank%2 ## i64
    rank /= 2
    j = 0 ## i64
    while j < 2
      offset = j*width+2*n+2 ## i64
      axes[offset] = 1
      axes[offset+1] = n-2
      axes[offset+2] = side == j ? 0 : n-1
      rank = wassat_ring_permute(axes,offset,n-4,n-4,rank)
      j += 1
  rank == 0

# In the four-layer design distribute the two ends between the axes
# instead of taking both on the same axis. After removing a pair of
# outer slices, one interior label gives up its spot on each axis.
# The third layer reuses the removed pair and the corresponding end.
-> wassat_ring_split_axes(n, axes, rank) (i64 i32[] i64) bool
  return false if n != 7
  width = axes.size / 2 ## i64
  side = 0 ## i64
  while side < 2
    start = side*width ## i64
    i = 0 ## i64
    while i < n
      axes[start+i] = i
      axes[start+n+i] = i
      i += 1
    offset = start+2*n+2 ## i64
    axes[offset] = 1
    axes[offset+1] = n-2
    axes[offset+2] = side*(n-1)
    rank = wassat_ring_permute(axes,offset,n-4,n-4,rank)
    side += 1
  axes[n+1+rank%(n-2)] = 0
  rank /= n-2
  axes[width+n+1+rank%(n-2)] = n-1
  rank /= n-2
  rank = wassat_ring_permute(axes,n+1,n-2,n-2,rank)
  rank = wassat_ring_permute(axes,width+n+1,n-2,n-2,rank)
  rank == 0

# With both base axes in order the boundary consists of precisely the
# triples with a doubled end label or a doubled interior label plus
# one end. It survives any reflection of label pairs. Transposing
# only the interior also preserves these triples. Look for a symmetry
# that introduces labels in increasing order across the vertical grid.
-> wassat_ring_first_use(n, axes, grid) (i64 i32[] i32[]) bool
  width = axes.size / 2 ## i64
  perm = i32[n]
  rank = 0 ## i64
  limit = 1<<(n / 2) ## i64
  while rank < 2*limit
    transpose = rank >= limit
    i = 0 ## i64
    while i < n
      j = n-1-i ## i64
      bit = i < j ? i : j ## i64
      perm[i] = (rank & (1<<bit)) != 0 ? j : i
      i += 1
    high = 0 ## i64
    j = 1
    ok = true
    while j < n-1 && ok
      high = j if j > high
      i = 1
      while i < n-1
        pos = transpose ? perm[j]*n+perm[i] : perm[i]*n+perm[j] ## i64
        v = perm[grid[pos]] ## i64
        if v > high+1
          ok = false
          break
        high = v if v > high
        i += 1
      j += 1
    if ok
      placed = i32[axes.size]
      labels = i32[n*n]
      i = 0
      while i < n
        d = 0 ## i64
        while d <= i && d+i < n
          x = perm[axes[d*n+perm[i]]] ## i64
          y = perm[axes[width+d*n+perm[i]]] ## i64
          swap = 2*d == n-1 ? x > y : transpose
          placed[d*n+i] = swap ? y : x
          placed[width+d*n+i] = swap ? x : y
          d += 1
        j = 0
        while j < n
          pos = transpose ? perm[j]*n+perm[i] : perm[i]*n+perm[j]
          labels[i*n+j] = i == 0 || j == 0 || i == n-1 || j == n-1 ? j : perm[grid[pos]]
          j += 1
        i += 1
      i = 0
      while i < placed.size
        axes[i] = placed[i]
        i += 1
      i = 0
      while i < labels.size
        grid[i] = labels[i]
        i += 1
      return true
    rank += 1
  false

# Some encodings fix the vertical center to zero and introduce new
# labels in order down the central stack. For four layers, start the
# two base axes there with the next two labels. Repeat the second on
# the column axis and move its mate to the end of the row axis.
#
# The next layer replaces one copy of the repeated label with the
# displaced end. The third splits the ends, restores the missing
# middle label on each axis and tries each other interior label.
# The family selects those sets and their center entries. The rank
# permutes the entries off the center. This is a proposal only.
#
# For the other order the vertical label is third. The first two
# labels on the row ends displace the middle column label to the
# boundary. That label now cannot meet zero anywhere in the interior
# since the perimeter already uses every triple containing the pair.
# Separate them by layer, allowing repeated labels on the shorter axes.
-> wassat_ring_center_axes(n, axes, family, rank, vertical = 0) (i64 i32[] i64 i64 i64) bool
  return false if n != 7 || family < 0 || rank < 0
  width = axes.size / 2 ## i64
  mid = n / 2 ## i64
  i = 0 ## i64
  while i < n
    axes[i] = i
    axes[width+i] = i
    i += 1
  axes[1] = mid
  axes[2] = n-1
  axes[n-1] = 2
  if vertical == 0
    axes[mid] = 1
    axes[width+mid] = 2
  elsif vertical == 2
    axes[0] = 1
    axes[mid] = 0
    axes[width] = mid
    axes[width+mid] = 1
  else
    return false

  # Pick center entries before arranging the shorter rows.
  first = family%((n-2)*(n-2)) ## i64
  family /= (n-2)*(n-2)
  second = family%((n-4)*(n-4)) ## i64
  family /= (n-4)*(n-4)
  return false if family >= (vertical == 0 ? 4*(n-4)*(n-4) : 8)
  side = 0 ## i64
  while side < 2
    base = side*width ## i64
    j = 1 ## i64
    while j+1 < n
      axes[base+n+j] = j
      j += 1
    if vertical == 0
      axes[base+n+2] = n-1 if (family / ((n-4)*(n-4)))%2 == 1-side
      extra = (side == 0 ? family : family / (n-4))%(n-4) ## i64
      axes[base+2*n+2] = mid
      axes[base+2*n+3] = extra == 0 ? 1 : mid+extra
      axes[base+2*n+4] = (family / (2*(n-4)*(n-4)))%2 == side ? n-1 : 0
    else
      # Put zero and the shared interior labels on both axes. Split
      # the other slots between the two row ends and the far end.
      axes[base+n+mid] = 0
      if side == family%2
        axes[base+n+1] = n-1
        axes[base+n+2] = n-1
      # Recover the missing label twice on each inner axis. Try an
      # end of each base axis in the two remaining slots.
      axes[base+2*n+2] = mid
      axes[base+2*n+3] = mid
      axes[base+2*n+4] = side == (family / 2)%2 ? 1+family / 4 : n-1
    depth = 0 ## i64
    while depth < 3
      start = base+depth*n ## i64
      lo = depth == 0 ? 1 : depth ## i64
      hi = n-1-lo ## i64
      center = mid ## i64
      if depth == 1
        center = lo+first%(n-2)
        first /= n-2
      elsif depth == 2
        center = lo+second%(n-4)
        second /= n-4
      # Hold out the center, permute the rest, then put it back.
      if depth > 0 || side == 0
        saved = axes[start+center] ## i64
        axes[start+center] = axes[start+hi]
        rank = wassat_ring_permute(axes,start+lo,hi-lo,hi-lo,rank)
        axes[start+hi] = axes[start+mid]
        axes[start+mid] = saved
      depth += 1
    side += 1
  rank == 0

# The fixed perimeter and the three center triples must be distinct.
# Return the highest introduced label, bounding the two apex labels.
-> wassat_ring_center_prefix(n, axes, codes, used, vertical = 0) (i64 i32[] i32[] i32[] i64) i64
  width = axes.size / 2 ## i64
  mid = n / 2 ## i64
  i = 0 ## i64
  while i < used.size
    used[i] = 0
    i += 1
  i = 0
  while i < n
    j = 0 ## i64
    while j < n
      if i == 0 || j == 0 || i+1 == n || j+1 == n
        k = codes[(axes[i]*n+axes[width+j])*n+j] ## i64
        return -1 if used[k] != 0
        used[k] = 1
      j += 1
    i += 1
  high = vertical == 0 ? 0 : n-1 ## i64
  d = 0 ## i64
  while d < mid
    x = axes[d*n+mid] ## i64
    y = axes[width+d*n+mid] ## i64
    return -1 if x > high+1
    high = x if x > high
    return -1 if y > high+1
    high = y if y > high
    k = codes[(x*n+y)*n+vertical] ## i64
    return -1 if used[k] != 0
    used[k] = 1
    d += 1
  high
