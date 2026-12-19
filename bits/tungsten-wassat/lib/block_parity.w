# A disjunction can select a block of columns shared by several other
# disjunctions. If d rows must choose distinct columns from the same set
# of size d, the parity of their choices is fixed by that set. Pair the
# rows across blocks using binary exclusions. The XOR of the row bits
# counted by block must equal the XOR of the same bits counted by pair.
#
# Clause order and widths only suggest a projection. Every bit removed
# from its domains below must come from an explicit binary clause.
use solver

# Index the positive, disjoint rows. For each variable keep one mask
# per short row. Bit j means that the variable excludes column j.
-> wassat_block_index(lits, offs, lens, nc, first, sizes, owner, bits, forbidden) (i64[] i64[] i64[] i64 i32[] i32[] i32[] i64[] i64[]) i64
  rows = 0 ## i64
  ci = 0 ## i64
  while ci < nc && lens[ci] > 2
    width = lens[ci] ## i64
    return 0 if width > 256
    if width <= 60
      return 0 if rows >= sizes.size
      sizes[rows] = width
      first[rows] = ci
      j = 0 ## i64
      while j < width
        v = lits[offs[ci]+j] ## i64
        return 0 if v <= 0 || owner[v] != 0
        owner[v] = rows+1
        bits[v] = 1 << j
        j += 1
      rows += 1
    ci += 1
  return 0 if rows < 4
  while ci < nc
    if lens[ci] == 2
      a = 0-lits[offs[ci]] ## i64
      b = 0-lits[offs[ci]+1] ## i64
      if a > 0 && b > 0
        forbidden[a*rows+owner[b]-1] |= bits[b] if owner[b] > 0
        forbidden[b*rows+owner[a]-1] |= bits[a] if owner[a] > 0
    ci += 1
  rows

# A longer selector follows a run of equal-sized rows. Look for the
# rows it restricts, then validate their complete support for every
# selector alternative. A block has two halves of d columns each.
# The column bit is zero in the first half and one in the second.
-> wassat_block_group(lits, offs, lens, first, rows, lo, hi, forbidden, active, base, parity, at) (i64[] i64[] i64[] i32[] i64 i64 i64 i64[] i32[] i64 i8[] i64) i64
  ci = first[hi-1]+1 ## i64
  width = lens[ci-1] ## i64
  all = (1 << width)-1 ## i64
  probe = lits[offs[ci]] ## i64
  return 0 if probe <= 0
  d = 0 ## i64
  i = lo ## i64
  while i < hi
    if forbidden[probe*rows+i] != 0
      active[base+d] = i
      d += 1
    i += 1
  return 0 if d < 2 || width%(2*d) != 0
  i = 0
  while i < d
    row = active[base+i] ## i64
    j = 0 ## i64
    while j < i
      other = active[base+j] ## i64
      col = 0 ## i64
      while col < width
        v = lits[offs[first[row]]+col] ## i64
        return 0 if (forbidden[v*rows+other] & (1 << col)) == 0
        col += 1
      j += 1
    i += 1
  k = 0 ## i64
  while k < lens[ci]
    v = lits[offs[ci]+k] ## i64
    return 0 if v <= 0
    mask = all ^ forbidden[v*rows+active[base]] ## i64
    return 0 if popcount(mask) != d
    i = 1
    while i < d
      return 0 if (all ^ forbidden[v*rows+active[base+i]]) != mask
      i += 1
    block = ctz(mask) / (2*d) ## i64
    mask >>= block*(2*d)
    return 0 if (mask >> (2*d)) != 0
    parity[at+block] |= 1 << (popcount(mask >> d) & 1)
    k += 1
  d

# A mask represents a subset of {0,1}. Combine two sets by XOR.
-> wassat_block_xor(a, b) (i64 i64) i64
  return 0 if a == 0 || b == 0
  return b if a == 1
  return a if b == 1
  return 1 if a == 2 && b == 2
  3

# Choose a perfect pairing of the participating rows. For each pair
# record all possible XORs conditioned only on the two block indices.
# Ignoring the other constraints can only enlarge these sets.
-> wassat_block_pairs(lits, offs, rows, first, sizes, active, total, group, degree, start, forbidden, rel, side, mate) (i64[] i64[] i64 i32[] i32[] i32[] i64 i32[] i32[] i32[] i64[] i8[] i64 i32[]) bool
  paired = i8[total]
  p = 0 ## i64
  while p < total
    if paired[p] == 0
      left = active[p] ## i64
      g = group[p] ## i64
      width = sizes[left] ## i64
      best = -1 ## i64
      cost = 2*width+1 ## i64
      q = p+1 ## i64
      while q < total
        if paired[q] == 0 && group[q] != g
          right = active[q] ## i64
          count = 0 ## i64
          i = 0 ## i64
          while i < width && count < cost
            v = lits[offs[first[left]]+i] ## i64
            count += sizes[right]-popcount(forbidden[v*rows+right])
            i += 1
          if count < cost
            best = q
            cost = count
        q += 1
      return false if best < 0
      paired[best] = 1
      mate[p] = best if mate.size > 0
      right = active[best] ## i64
      h = group[best] ## i64
      a = start[g] ## i64
      while a < start[g+1]
        b = start[h] ## i64
        while b < start[h+1]
          allowed = 0 ## i64
          i = 0 ## i64
          while i < 2*degree[g]
            col = (a-start[g])*2*degree[g]+i ## i64
            v = lits[offs[first[left]]+col] ## i64
            bad = forbidden[v*rows+right] ## i64
            j = 0 ## i64
            while j < 2*degree[h]
              bit = (b-start[h])*2*degree[h]+j ## i64
              if (bad & (1 << bit)) == 0
                allowed |= 1 << ((i / degree[g]) ^ (j / degree[h]))
              j += 1
            i += 1
          rel[b*side+a] = wassat_block_xor(rel[b*side+a],allowed)
          b += 1
        a += 1
    p += 1
  true

# Return true only if every block assignment fails. A timeout or a
# surviving even sum leaves the CNF to the general solver.
-> wassat_block_close(start, groups, parity, rel, choices, g, current, work, deadline) (i32[] i64 i8[] i8[] i32[] i64 i64 i64[] i64) bool
  work[2] += 1
  return false if work[2] > 1000000 || ((work[2] & 1023) == 0 && clock_ms() >= deadline)
  return (current & 1) == 0 if g == groups
  side = start[groups] ## i64
  i = start[g] ## i64
  while i < start[g+1]
    mask = wassat_block_xor(current,parity[i]) ## i64
    j = 0 ## i64
    while j < g && mask != 0
      mask = wassat_block_xor(mask,rel[i*side+choices[j]])
      j += 1
    if mask != 0
      choices[g] = i
      return false unless wassat_block_close(start,groups,parity,rel,choices,g+1,mask,work,deadline)
    i += 1
  true

-> wassat_block_parity_refute(formula, deadline, work, proof = nil)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return false if nv < 8 || nv > 60000 || nc < 6 || nc > 20000000 || formula["flat_lits_bits"] == 32
  lits = formula["flat_lits"] ## i64[]
  offs = formula["flat_offs"] ## i64[]
  lens = formula["flat_lens"] ## i64[]
  return false if lens[0] < 4 || lens[0] > 60 || clock_ms() >= deadline
  count = 0
  prefix = 0
  while prefix < nc && lens[prefix] > 2
    count += 1 if lens[prefix] <= 60
    prefix += 1
    return false if count > 256 || prefix > 4096
  return false if count < 4 || prefix == nc
  first = i32[count]
  sizes = i32[count]
  forbidden = i64[(nv+1)*count]
  rows = wassat_block_index(lits,offs,lens,nc,first,sizes,i32[nv+1],i64[nv+1],forbidden)
  return false if rows == 0 || clock_ms() >= deadline
  active = i32[rows]
  group = i32[rows]
  degree = i32[rows]
  start = i32[rows+1]
  parity = i8[15*rows]
  groups = 0
  total = 0
  selectors = i32[rows]
  lo = 0
  while lo < rows
    hi = lo+1
    while hi < rows && first[hi] == first[hi-1]+1 && sizes[hi] == sizes[lo]
      hi += 1
    if lens[first[hi-1]+1] > sizes[lo]
      d = wassat_block_group(lits,offs,lens,first,rows,lo,hi,forbidden,active,total,parity,start[groups])
      return false if d == 0
      selectors[groups] = first[hi-1]+1
      degree[groups] = d
      start[groups+1] = start[groups]+sizes[lo] / (2*d)
      j = 0
      while j < d
        group[total+j] = groups
        j += 1
      total += d
      groups += 1
    lo = hi
  return false if groups < 2 || groups > 64 || total%2 != 0
  work[0] = groups
  work[1] = total
  side = start[groups]
  rel = i8[side*side]
  i = 0
  while i < rel.size
    rel[i] = 1
    i += 1
  mate = i32[proof == nil ? 0 : total]
  return false unless wassat_block_pairs(lits,offs,rows,first,sizes,active,total,group,degree,start,forbidden,rel,side,mate)
  return false if clock_ms() >= deadline
  return false unless wassat_block_close(start,groups,parity,rel,i32[groups],0,1,work,deadline)
  proof == nil || proof.blocks(first,sizes,active,total,group,degree,start,forbidden,rel,parity,selectors,mate,groups)
