# Refute small three-depth lock charts. A key selects one depth at
# each position. A lock accepts the Cartesian product of the depth
# sets contributed by its authorized keys. A denied key must have at
# least one position outside that product.
#
# The search is only a necessary condition. It can ignore extra CNF
# constraints, but every restriction it uses must follow from the input.
-> wassat_chart_pair(lits, offs, lens, ci, a, b) (i64[] i64[] i64[] i64 i64 i64) bool
  lens[ci] == 2 && lits[offs[ci]] == a && lits[offs[ci]+1] == b

# Each key has contiguous one-hot triples. The width of a denial row
# determines the full word length. For every authorized key, verify all
# implications to the corresponding lock bits. A reverse definition
# marks the end of a group, but we need only the forward implications.
-> wassat_chart_read(lits, offs, lens, nc, grants, st) (i64[] i64[] i64[] i64 i64[] i64[]) bool
  ci = 0 ## i64
  while ci < nc && lens[ci] == 3 && lits[offs[ci]] == 3*ci+1
    p = offs[ci] ## i64
    return false if lits[p+1] != 3*ci+2 || lits[p+2] != 3*ci+3
    ci += 1
  primary = 3*ci ## i64
  return false if primary < 12 || primary > 12*grants.size || ci+primary >= nc
  v = 1 ## i64
  while v <= primary
    return false unless wassat_chart_pair(lits,offs,lens,ci,-v,-v-1)
    return false unless wassat_chart_pair(lits,offs,lens,ci+1,-v,-v-2)
    return false unless wassat_chart_pair(lits,offs,lens,ci+2,-v-1,-v-2)
    v += 3
    ci += 3
  start = ci ## i64
  while ci < nc && lens[ci] > 0 && lits[offs[ci]] < 0
    ci += 1
  return false if ci >= nc
  stride = lens[ci] ## i64
  return false if stride < 6 || stride > 12 || stride%3 != 0 || primary%stride != 0
  keys = primary / stride ## i64
  return false if keys > grants.size
  first = ci ## i64
  ci = start
  locks = 0 ## i64
  while ci < first
    return false if locks >= 40
    count = 0 ## i64
    while ci+count < first && lens[ci+count] == 2
      count += 1
    return false if count < 2 || count > keys || ci+stride*(count+1) > first
    j = 0 ## i64
    while j < count
      id = 0-lits[offs[ci+j]]-1 ## i64
      return false if id < 0 || id >= primary || id%stride != 0
      key = id / stride ## i64
      return false if (grants[key] & (1 << locks)) != 0
      grants[key] |= 1 << locks
      d = 0 ## i64
      while d < stride
        flag = primary+locks*stride+d+1 ## i64
        return false unless wassat_chart_pair(lits,offs,lens,ci+d*(count+1)+j,-id-d-1,flag)
        d += 1
      j += 1
    ci += stride*(count+1)
    locks += 1
  return false if locks == 0

  # For every denial, some witness must be true. Check both of its
  # consequences at every depth, including the key and lock indices.
  key = 0 ## i64
  while key < keys
    ci += locks-popcount(grants[key])
    key += 1
  row = first ## i64
  lock = 0 ## i64
  while lock < locks
    key = 0
    while key < keys
      if (grants[key] & (1 << lock)) == 0
        return false if ci+2*stride > nc || lens[row] != stride
        d = 0
        while d < stride
          w = lits[offs[row]+d] ## i64
          return false if w <= 0
          return false unless wassat_chart_pair(lits,offs,lens,ci,-w,key*stride+d+1)
          return false unless wassat_chart_pair(lits,offs,lens,ci+1,-w,-primary-lock*stride-d-1)
          ci += 2
          d += 1
        row += 1
      key += 1
    lock += 1

  # Adjacent depths zero and two are incompatible in either order.
  key = 0
  while key < keys
    v = key*stride+1
    while v+3 <= (key+1)*stride
      return false if ci+2 > nc
      return false unless wassat_chart_pair(lits,offs,lens,ci,-v,-v-5)
      return false unless wassat_chart_pair(lits,offs,lens,ci+1,-v-2,-v-3)
      ci += 2
      v += 3
    key += 1

  # One representative per distinct set of grants suffices. Different
  # grant sets cannot use the same word, since some lock separates them.
  used = 0 ## i64
  key = 0
  while key < keys
    i = 0 ## i64
    while i < used && grants[i] != grants[key]
      i += 1
    if i == used
      st[8+used] = key if st.size >= 8+keys
      grants[used] = grants[key]
      used += 1
    key += 1
  st[7] = primary if st.size >= 8+keys
  st[0] = used
  st[1] = locks
  st[2] = stride
  true

# Enumerate legal words as bit masks. The catalog fits in one machine
# word for at most four positions. Reversing the positions or reflecting
# all depths preserves both the jump rule and the product test. Only
# the first choice can use the reduced list of orbit representatives.
-> wassat_chart_words(stride, words, st) (i64 i64[] i64[]) i64
  count = 0 ## i64
  bits = 0 ## i64
  first = 0 ## i64
  while bits < (1 << stride)
    j = 0 ## i64
    prev = 1 ## i64
    mirror = 0 ## i64
    reverse = 0 ## i64
    both = 0 ## i64
    while j < stride
      part = (bits >> j) & 7 ## i64
      break if popcount(part) != 1
      d = ctz(part) ## i64
      break if d-prev > 1 || prev-d > 1
      mirror |= 1 << (j+2-d)
      reverse |= 1 << (stride-j-3+d)
      both |= 1 << (stride-j-1-d)
      prev = d
      j += 3
    if j == stride
      words[count] = bits
      first |= 1 << count if bits <= mirror && bits <= reverse && bits <= both
      count += 1
    bits += 1
  st[3] = count
  first

# A row of state per depth avoids copying or undoing the search tree.
# For each lock, open records the union of admitted depths and denied
# the set of rejected words already assigned. A future member must not
# supply all missing bits of any denied word. A nonmember must remain
# outside the current union. These tests only remove impossible values.
-> wassat_chart_extend(st, words, grants, inside, supersets, open, denied, domains, left, level, key, index) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64) bool
  n = st[0] ## i64
  locks = st[1] ## i64
  base = level*n ## i64
  prev = level*locks ## i64
  rest = left ## i64
  bit = 1 << index ## i64
  while rest != 0
    x = base+ctz(rest) ## i64
    rest &= rest-1
    domains[x+n] = domains[x] & (bit ^ -1)
  i = 0 ## i64
  while i < locks
    slot = prev+i ## i64
    mask = open[slot] ## i64
    bad = denied[slot] ## i64
    flag = 1 << i ## i64
    forbid = 0 ## i64
    covered = 0 ## i64
    if (grants[key] & flag) != 0
      mask |= words[index]
      covered = inside[mask]
      return false if (covered & bad) != 0
      t = bad ## i64
      while t != 0
        forbid |= supersets[words[ctz(t)] & (mask ^ -1)]
        t &= t-1
    else
      bad |= bit
      forbid = supersets[words[index] & (mask ^ -1)]
    open[slot+locks] = mask
    denied[slot+locks] = bad
    rest = left
    while rest != 0
      k = ctz(rest) ## i64
      rest &= rest-1
      addr = base+n+k ## i64
      remove = (grants[k] & flag) != 0 ? forbid : covered ## i64
      domains[addr] &= remove ^ -1
      return false if domains[addr] == 0
    i += 1
  true

-> wassat_chart_pick(st, grants, domains, left, level, hall) (i64[] i64[] i64[] i64 i64 bool) i64
  base = level*st[0] ## i64
  best = 10000 ## i64
  key = 0 ## i64
  rest = left ## i64
  union_bits = 0 ## i64
  while rest != 0
    i = ctz(rest) ## i64
    rest &= rest-1
    options = domains[base+i] ## i64
    union_bits |= options
    score = 64*popcount(options)-popcount(grants[i]) ## i64
    if score < best
      key = i
      best = score
  return -1 if hall && popcount(union_bits) < popcount(left)
  key

# Return -1 only after every branch fails. A time cutoff or a feasible
# relaxation gives no verdict on the original CNF.
-> wassat_chart_search(st, words, grants, inside, supersets, open, denied, domains, left, level, first) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64) i64
  return 0 if left == 0
  if (st[4] & 4095) == 0 && clock_ms() >= st[5]
    st[6] = 1
    return 0
  st[4] += 1
  key = wassat_chart_pick(st,grants,domains,left,level,true)
  return -1 if key < 0
  base = level*st[0] ## i64
  choices = domains[base+key] ## i64
  choices &= first if level == 0
  left ^= 1 << key
  while choices != 0
    index = ctz(choices) ## i64
    choices &= choices-1
    if wassat_chart_extend(st,words,grants,inside,supersets,open,denied,domains,left,level,key,index)
      return 0 if wassat_chart_search(st,words,grants,inside,supersets,open,denied,domains,left,level+1,first) == 0
  -1

-> wassat_chart_subsets(st, words, inside, supersets)
  count = st[3]
  width = inside.size
  mask = 0
  while mask < width
    i = 0
    while i < count
      code = words[i]
      inside[mask] |= 1 << i if (code & mask) == code
      supersets[mask] |= 1 << i if (code & mask) == mask
      i += 1
    mask += 1
  0

-> wassat_chart_refute(formula, deadline, st)
  return 0 if formula["flat_lits_bits"] == 32 || clock_ms() >= deadline || st.size < 7
  nc = formula["flat_ncl"]
  return 0 if nc < 32 || nc > 100000
  grants = i64[48]
  return 0 unless wassat_chart_read(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],nc,grants,st)
  words = i64[64]
  first = wassat_chart_words(st[2],words,st)
  n = st[0]
  locks = st[1]
  count = st[3]
  width = 1 << st[2]
  inside = i64[width]
  supersets = i64[width]
  wassat_chart_subsets(st,words,inside,supersets)
  domains = i64[n*(n+1)]
  i = 0
  while i < n
    domains[i] = (1 << count)-1
    i += 1
  st[5] = deadline
  wassat_chart_search(st,words,grants,inside,supersets,i64[(n+1)*locks],i64[(n+1)*locks],domains,(1 << n)-1,0,first)
