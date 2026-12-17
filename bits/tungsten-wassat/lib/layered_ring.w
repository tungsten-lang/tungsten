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
