# Four exactly-one rows can form a cycle. Write A,B,C,D for the
# intersections of consecutive rows. Then A+B = B+C = C+D = D+A = 1,
# where each letter counts selected variables in a disjoint group.
# Either A and C each contribute one, or B and D do. A variable links
# two cycles. Setting it satisfies one group at each end of that link.
#
# Each group holds up to three candidate bits. Bit 3 means required.
# A selected group holds bit 4 and the chosen bit. Zero is inactive.
# The propagation queue contains empty groups and forced singletons.

-> wassat_pc_decode(lits,offs,lens,nc,nv,rows,peer,labels,state) (i64[] i64[] i64[] i64 i64 i32[] i32[] i32[] i8[]) i64
  stride = nv+1
  conflict = i8[stride*stride]
  m = 0
  i = 0
  while i < nc
    p = offs[i]
    n = lens[i]
    if n == 2 && lits[p] < 0 && lits[p+1] < 0
      x = 0-lits[p]
      y = 0-lits[p+1]
      return 0 if x == y || x > nv || y > nv
      conflict[stride*x+y] = 1
      conflict[stride*y+x] = 1
    else
      return 0 if n < 3 || n > 6 || m == rows.size
      rows[m] = i
      m += 1
    i += 1
  return 0 if m < 8 || (m & 3) != 0
  first = i32[stride]
  i = 0
  while i < m
    prev = rows[(i & -4) + ((i+3) & 3)]
    following = rows[(i & -4) + ((i+1) & 3)]
    ci = rows[i]
    p = offs[ci]
    j = 0
    count = 0
    while j < lens[ci]
      x = lits[p+j]
      return 0 if x < 1 || x > nv
      k = 0
      while k < j
        return 0 if conflict[stride*x+lits[p+k]] == 0
        k += 1
      before = false
      after = false
      k = 0
      while k < lens[prev]
        before = true if lits[offs[prev]+k] == x
        k += 1
      k = 0
      while k < lens[following]
        after = true if lits[offs[following]+k] == x
        k += 1
      return 0 if before == after
      if after
        return 0 if count == 3
        slot = 4*i+count
        labels[slot] = x
        if first[x] == 0
          first[x] = slot+1
        else
          other = first[x]-1
          return 0 if other < 0 || (other >> 4) == (slot >> 4)
          peer[slot] = other
          peer[other] = slot
          first[x] = -1
        count += 1
      j += 1
    return 0 if count < 2
    state[i] = (1 << count)-1
    i += 1
  x = 1
  while x <= nv
    return 0 unless first[x] == -1
    x += 1
  m

# Remove the remaining choices in a group at both ends. There are
# at most three candidate removals and one activation per group.
-> wassat_pc_drop(state,base,peer,queue,tail,p) (i8[] i64 i32[] i32[] i64 i64) i64
  bits = state[base+p] & 7
  state[base+p] = 0
  while bits != 0
    t = peer[4*p+ctz(bits)] ## i64
    bits &= bits-1
    v = t >> 2
    bit = 1 << (t & 3)
    x = state[base+v] ## i64
    if (x & bit) != 0
      x ^= bit
      state[base+v] = x
      if (x & 7) == 0 || x == 9 || x == 10 || x == 12
        queue[tail] = v
        tail += 1
  tail

-> wassat_pc_require(state,base,queue,tail,p) (i8[] i64 i32[] i64 i64) i64
  x = state[base+p] | 8
  state[base+p] = x
  if (x & (x-1) & 7) == 0
    queue[tail] = p
    tail += 1
  tail

-> wassat_pc_take(state,base,peer,queue,tail,t) (i8[] i64 i32[] i32[] i64 i64) i64
  p = t >> 2
  if (state[base+p] & 8) == 0
    tail = wassat_pc_drop(state,base,peer,queue,tail,p ^ 1)
    tail = wassat_pc_drop(state,base,peer,queue,tail,p ^ 3)
    tail = wassat_pc_require(state,base,queue,tail,p ^ 2)
  bit = 1 << (t & 3)
  state[base+p] ^= bit
  tail = wassat_pc_drop(state,base,peer,queue,tail,p)
  state[base+p] = 16 | bit
  tail

-> wassat_pc_apply(state,base,peer,queue,t) (i8[] i64 i32[] i32[] i64) bool
  head = 0
  tail = wassat_pc_take(state,base,peer,queue,0,t)
  tail = wassat_pc_take(state,base,peer,queue,tail,peer[t])
  while head < tail
    p = queue[head] ## i64
    head += 1
    x = state[base+p] ## i64
    return false if x == 8
    if x == 0
      # Neither this group nor its opposite can be chosen. Another
      # event may already have activated the other pair.
      if state[base+(p ^ 1)] < 8
        tail = wassat_pc_drop(state,base,peer,queue,tail,p ^ 2)
        tail = wassat_pc_require(state,base,queue,tail,p ^ 1)
        tail = wassat_pc_require(state,base,queue,tail,p ^ 3)
    elsif x < 16
      t = 4*p+ctz(x)
      tail = wassat_pc_take(state,base,peer,queue,tail,t)
      tail = wassat_pc_take(state,base,peer,queue,tail,peer[t])
  true

# Branch on the shortest required group. If none is required, take
# the shorter group from each orientation of an undecided cycle.
-> wassat_pc_search(state,base,peer,queue,m,work,deadline) (i8[] i64 i32[] i32[] i64 i64[] i64) i64
  work[0] += 1
  return 0 if (work[0] & 8191) == 1 && clock_ms() >= deadline
  p = -1
  i = 0
  while i < m
    x = state[base+i] ## i64
    if (x & 8) != 0
      p = i
      break if x < 15
    i += 1
  ways = 1
  if p < 0
    ways = 2
    best = 7
    i = 0
    while i < m
      if state[base+i] > 0 && state[base+i] < 8
        a = popcount(state[base+i])
        b = popcount(state[base+i+1])
        c = popcount(state[base+i+2])
        d = popcount(state[base+i+3])
        size = (a < c ? a : c) + (b < d ? b : d)
        if size < best
          p = i
          best = size
          break if best == 2
      i += 4
  if p < 0
    work[1] = base
    return 1
  child = base+m
  j = 0
  while j < ways
    v = p+j
    if ways == 2 && popcount(state[base+v+2]) < popcount(state[base+v])
      v += 2
    bits = state[base+v] & 7
    while bits != 0
      t = 4*v+ctz(bits)
      bits &= bits-1
      i = 0
      while i < m
        state[child+i] = state[base+i]
        i += 1
      if wassat_pc_apply(state,child,peer,queue,t)
        status = wassat_pc_search(state,child,peer,queue,m,work,deadline)
        return status if status != -1
    j += 1
  -1

-> wassat_paired_cover(formula,deadline,work)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if nv < 8 || nv > 1024 || nc > 50000
  rows = i32[nv]
  peer = i32[4*nv]
  labels = i32[4*nv]
  state = i8[nv*(1+nv/4)]
  m = wassat_pc_decode(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],nc,nv,rows,peer,labels,state)
  return nil if m == 0
  queue = i32[4*m]
  status = wassat_pc_search(state,0,peer,queue,m,work,deadline)
  model = i64[nv]
  if status == 1
    i = 0
    while i < nv
      model[i] = 0-i-1
      i += 1
    i = 0
    while i < m
      x = state[work[1]+i]
      if (x & 16) != 0
        v = labels[4*i+ctz(x)]
        model[v-1] = v
      i += 1
  { "status": status, "model": model }
