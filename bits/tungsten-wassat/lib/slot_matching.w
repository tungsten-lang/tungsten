# All-different filtering for disjunctions of indicator variables. A run of
# positive clauses suggests a rectangular layout. Only the clauses and
# the exclusions proved below give the layout any logical significance.
use solver

# Each row must choose at least one hit. The first row suggests the width,
# later rows can contain several alternatives per slot. A consecutive prefix
# of disjoint clauses makes the variable-to-slot map cheap and unambiguous.
-> wassat_slot_rows(lits, offs, lens, nc, starts, ends) (i64[] i64[] i64[] i64 i32[] i32[]) i64
  ci = 0 ## i64
  while ci < nc
    size = lens[ci] ## i64
    if size >= 2
      pos = offs[ci] ## i64
      v = lits[pos] ## i64
      if v > 0 && v+size <= ends.size && lits[pos+size-1] == v+size-1
        j = 1 ## i64
        while j < size && lits[pos+j] == v+j
          j += 1
        ends[v] = v+size if j == size
    ci += 1
  n = ends[1]-1 ## i64
  return 0 if n < 2 || n >= starts.size
  row = 0 ## i64
  v = 1 ## i64
  while row < n
    starts[row] = v
    return 0 if v >= ends.size || ends[v] <= v || (ends[v]-v)%n != 0
    v = ends[v]
    row += 1
  starts[n] = v
  return 0 if (v-1) / n > 512
  n

# Suggest probe variables from the inputs of the first bank of gates.
# The ordering and even the existence of a gate are never trusted. For
# each variable build a list of (slot, bit) pairs, so a single propagation
# can provide evidence for all the slots that share it.
-> wassat_slot_pins(lits, offs, lens, nc, n, first, link, rank) (i64[] i64[] i64[] i64 i64 i32[] i32[] i32[]) i64
  ci = 0 ## i64
  slot = 0 ## i64
  count = 0 ## i64
  while slot < n
    bit = 0 ## i64
    while ci < nc && lens[ci] == 2
      return 0 if bit >= 60
      x = lits[offs[ci]] ## i64
      # The negative input may come second in the binary implication.
      v = x < 0 ? -x : -lits[offs[ci]+1] ## i64
      return 0 if v <= 0
      id = 1+slot*60+bit ## i64
      link[id] = first[v]
      first[v] = id
      rank[v] += 1
      bit += 1
      ci += 1
      count += 1
    return 0 if ci >= nc || lens[ci] != bit+1
    if bit == 0
      # With all inputs fixed the encoder can emit just the hit unit.
      ci += 1
    else
      return 0 if ci+5 >= nc || lens[ci+5] != 1
      ci += 6
    slot += 1
  count

-> wassat_slot_undo(sign, trail, st, mark) (i8[] i32[] i64[] i64)
  while st[1] > mark
    st[1] -= 1
    p = trail[st[1]] ## i64
    sign[p > 0 ? p : -p] = 0
  st[0] = mark

# Called only on unassigned variables. All branches and all probes share
# private watches. No speculative sign survives a rollback.
-> wassat_slot_set(lits, offs, lens, head, links, sign, trail, st, p) (i64[] i64[] i64[] i32[] i32[] i8[] i32[] i64[] i64) i64
  sign[p > 0 ? p : -p] = p > 0 ? 1 : -1
  trail[st[1]] = p
  st[1] += 1
  wassat_flat_lucky_prop(lits,offs,lens,head,links,sign,trail,st)

# If assuming p rules out hit h, h requires -p. A failed probe fixes
# its opposite at root. Later root strengthening preserves all earlier
# implications. A bit has the same meaning only within one slot.
-> wassat_slot_probe(lits, offs, lens, head, links, sign, trail, st, n, limit, first, link, yes, no, deadline) (i64[] i64[] i64[] i32[] i32[] i8[] i32[] i64[] i64 i64 i32[] i32[] i64[] i64[] i64) bool
  v = 1 ## i64
  while v < first.size
    if first[v] != 0 && sign[v] == 0
      return false if clock_ms() >= deadline
      p = v ## i64
      while true
        mark = st[1] ## i64
        rc = wassat_slot_set(lits,offs,lens,head,links,sign,trail,st,p) ## i64
        if rc == -1
          wassat_slot_undo(sign,trail,st,mark)
          return false if wassat_slot_set(lits,offs,lens,head,links,sign,trail,st,-p) != 0
          break
        return false if rc != 0
        id = first[v] ## i64
        while id > 0
          hit = 1+(id-1) / 60 ## i64
          mask = 1 << ((id-1)%60) ## i64
          while hit < limit
            if sign[hit] < 0
              if p > 0
                no[hit] |= mask
              else
                yes[hit] |= mask
            hit += n
          id = link[id]
        wassat_slot_undo(sign,trail,st,mark)
        break if p < 0
        p = -v
    v += 1
  true

-> wassat_slot_exclusions(lits, offs, lens, head, links, sign, trail, st, n, limit, first, link, rank, deadline, yes, no) (i64[] i64[] i64[] i32[] i32[] i8[] i32[] i64[] i64 i64 i32[] i32[] i32[] i64 i64[] i64[]) bool
  # A later failed literal can strengthen an earlier probe. Revisit
  # the wires once if propagation has enlarged the permanent trail.
  pass = 0 ## i64
  while pass < 2
    mark = st[1] ## i64
    return false unless wassat_slot_probe(lits,offs,lens,head,links,sign,trail,st,n,limit,first,link,yes,no,deadline)
    break if mark == st[1]
    pass += 1

  # Every two live hits of a slot must imply opposite values of some
  # shared variable. Missing evidence means unknown, never an exclusion.
  a = 1 ## i64
  while a < limit
    if sign[a] >= 0
      b = a+n ## i64
      while b < limit
        if sign[b] >= 0 && ((yes[a] & no[b]) | (no[a] & yes[b])) == 0
          return false
        b += n
    a += 1
  # For equally shared wires, prefer a positive branch that eliminates
  # about two thirds of one slot's alternatives. A very lopsided split
  # leaves one branch nearly unchanged.
  total = (limit-1) / n ## i64
  v = 1 ## i64
  while v < first.size
    if first[v] > 0
      id = first[v]-1 ## i64
      bit = 1 << (id%60) ## i64
      hit = 1+id / 60 ## i64
      lost = 0 ## i64
      while hit < limit
        lost += 1 if (no[hit] & bit) != 0
        hit += n
      diff = 3*lost-2*total ## i64
      diff = -diff if diff < 0
      rank[v] = 32*rank[v] - (15*diff) / total
    v += 1
  true

# Augment one row in the graph of still-possible hits. Try free slots
# first. A failed augmenting search proves a Hall deficiency.
-> wassat_slot_augment(row, n, starts, sign, owner, seen, stamp) (i64 i64 i32[] i8[] i32[] i32[] i64) bool
  pass = 0 ## i64
  while pass < 2
    v = starts[row] ## i64
    while v < starts[row+1]
      if sign[v] >= 0
        s = (v-1)%n ## i64
        if seen[s] != stamp && (owner[s] == 0 || pass == 1)
          seen[s] = stamp
          if owner[s] == 0 || wassat_slot_augment(owner[s]-1,n,starts,sign,owner,seen,stamp)
            owner[s] = row+1
            return true
      v += 1
    pass += 1
  false

# Contract each matched row/slot pair. An edge from row a to the slot
# owned by b can occur in a perfect matching only if b can reach a along
# an alternating cycle. Two 60-bit words per row cover the width limit.
-> wassat_slot_filter(n, starts, sign, trail, st, owner, seen, reach) (i64 i32[] i8[] i32[] i64[] i32[] i32[] i64[]) bool
  i = 0 ## i64
  while i < n
    owner[i] = 0
    seen[i] = 0
    reach[2*i] = 0
    reach[2*i+1] = 0
    i += 1
  a = 0 ## i64
  while a < n
    return false unless wassat_slot_augment(a,n,starts,sign,owner,seen,a+1)
    a += 1
  a = 0
  while a < n
    v = starts[a] ## i64
    while v < starts[a+1]
      if sign[v] >= 0
        b = owner[(v-1)%n]-1 ## i64
        reach[2*a+b / 60] |= 1 << (b%60)
      v += 1
    a += 1
  k = 0 ## i64
  while k < n
    bit = 1 << (k%60) ## i64
    a = 0
    while a < n
      if (reach[2*a+k / 60] & bit) != 0
        reach[2*a] |= reach[2*k]
        reach[2*a+1] |= reach[2*k+1]
      a += 1
    k += 1
  a = 0
  while a < n
    bit = 1 << (a%60)
    v = starts[a]
    while v < starts[a+1]
      if sign[v] >= 0
        b = owner[(v-1)%n]-1
        if (reach[2*b+a / 60] & bit) == 0
          return false if sign[v] > 0
          sign[v] = -1
          trail[st[1]] = -v
          st[1] += 1
      v += 1
    a += 1
  true

# Exhaust the first disjunction, then split on high fan-out wires.
# A leaf with a matching but no further split is inconclusive.
-> wassat_slot_search(lits, offs, lens, head, links, sign, trail, st, n, starts, owner, seen, reach, order, depth, deadline, work) (i64[] i64[] i64[] i32[] i32[] i8[] i32[] i64[] i64 i32[] i32[] i32[] i64[] i32[] i64 i64 i64[]) bool
  return false if depth > 128 || clock_ms() >= deadline
  work[2] += 1
  mark = 0 ## i64
  rc = 0 ## i64
  while true
    mark = st[1]
    return true unless wassat_slot_filter(n,starts,sign,trail,st,owner,seen,reach)
    break if mark == st[1]
    work[3] += st[1]-mark
    rc = wassat_flat_lucky_prop(lits,offs,lens,head,links,sign,trail,st)
    return rc == -1 if rc != 0
    return false if clock_ms() >= deadline

  mark = st[1]
  count = n ## i64
  pivot = 0 ## i64
  if depth > 0
    j = 0 ## i64
    while j < order.size && sign[order[j]] != 0
      j += 1
    return false if j >= order.size
    pivot = order[j]
    count = 2
  i = 0 ## i64
  while i < count
    p = i+1 ## i64
    if depth > 0
      p = i == 0 ? pivot : -pivot
    if depth > 0 || sign[p] >= 0
      rc = 0
      if depth > 0 || sign[p] == 0
        rc = wassat_slot_set(lits,offs,lens,head,links,sign,trail,st,p)
      if rc == 0
        return false unless wassat_slot_search(lits,offs,lens,head,links,sign,trail,st,n,starts,owner,seen,reach,order,depth+1,deadline,work)
      elsif rc != -1
        return false
      wassat_slot_undo(sign,trail,st,mark)
    i += 1
  true

# Only the prefix layout is used to decide whether to try the search.
# Copy the flat literals before the watched propagator reorders them.
-> wassat_slot_refute(formula, deadline, work, proof = nil)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  nl = formula["flat_nlits"]
  return false if nv < 4 || nv > 500000 || nc < 4 || nc > 4000000 || nl > 16000000
  original = formula["flat_lits"] ## i64[]
  offs = formula["flat_offs"] ## i64[]
  lens = formula["flat_lens"] ## i64[]
  return false if lens[0] != 2 || clock_ms() >= deadline
  starts = i32[121]
  n = wassat_slot_rows(original,offs,lens,nc,starts,i32[nv+1])
  return false if n == 0
  first = i32[nv+1]
  link = i32[60*n+1]
  rank = i32[nv+1]
  count = wassat_slot_pins(original,offs,lens,nc,n,first,link,rank)
  return false if count == 0
  work[0] = n
  lits = i64[nl]
  i = 0
  while i < nl
    lits[i] = original[i]
    i += 1
  head = i32[2*nv+4]
  links = i32[2*nc]
  sign = i8[nv+1]
  trail = i32[nv+2]
  st = i64[14]
  return false if wassat_flat_lucky_init(lits,offs,lens,head,links,sign,trail,st,nc,nv) != 0
  yes = i64[starts[n]]; no = i64[starts[n]]
  return false unless wassat_slot_exclusions(lits,offs,lens,head,links,sign,trail,st,n,starts[n],first,link,rank,deadline,yes,no)
  work[1] = starts[n]-1
  # Stable counting sort by decreasing fan-out.
  offsets = i32[32*count+1]
  v = 1
  while v <= nv
    offsets[rank[v]] += 1 if rank[v] > 0 && sign[v] == 0
    v += 1
  i = 32*count
  while i > 0
    offsets[i-1] += offsets[i]
    i -= 1
  order = i32[offsets[0]]
  v = nv
  while v > 0
    if rank[v] > 0 && sign[v] == 0
      offsets[rank[v]] -= 1
      order[offsets[rank[v]]] = v
    v -= 1
  if proof != nil
    return proof.prove(lits,offs,lens,head,links,sign,trail,st,n,starts,order,first,link,yes,no)
  wassat_slot_search(lits,offs,lens,head,links,sign,trail,st,n,starts,i32[n],i32[n],i64[2*n],order,0,deadline,work)
