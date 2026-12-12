# Sparse models for positive covers with forbidden pairs and triples.
# Several positive clauses of width k with a union of size k+1 can
# be represented by one demand. Pick a member of their intersection,
# or pick any two distinct members of their union. Each clause omits
# only one member, so the second choice always finishes the group.
# The grouping need not be unique. We only ever return a checked model.

WASSAT_GROUPED_MAX_VARS = 640
WASSAT_GROUPED_MAX_GROUPS = 32
WASSAT_GROUPED_MAX_CLAUSES = 1500000
WASSAT_GROUPED_NODES = 5000000
WASSAT_GROUPED_MS = 1500

# Reject unrelated inputs before allocating the pair-to-exclusions index.
# A positive row can join a group only while the union bound still holds.
-> wassat_grouped_decode(lits, offs, lens, nc, nv, words, rows, common, widths, pairs, triples, deadline) (i64[] i64[] i64[] i64 i64 i64 i64[] i64[] i64[] i64[] i64[] i64) i64
  row = i64[words]
  groups = 0
  positives = 0
  ci = 0
  while ci < nc
    return 0 if (ci & 8191) == 0 && clock_ms() >= deadline
    off = offs[ci]
    n = lens[ci]
    return 0 if n < 2 || n > 62
    if n <= 3
      j = 0
      while j < n
        v = 0 - lits[off+j] - 1
        return 0 if v < 0 || v >= nv
        if n == 2
          pairs[v] += 1
        else
          triples[v] += 1
        j += 1
    else
      positives += 1
      return 0 if positives > 2048
      w = 0
      while w < words
        row[w] = 0
        w += 1
      j = 0
      while j < n
        v = lits[off+j] - 1
        return 0 if v < 0 || v >= nv
        bit = 1 << (v & 63)
        return 0 if (row[v >> 6] & bit) != 0
        row[v >> 6] = row[v >> 6] | bit
        j += 1
      g = 0
      while g < groups
        if widths[g] == n
          size = 0
          w = 0
          while w < words
            size += popcount(rows[g*words+w] | row[w])
            w += 1
          break if size <= n + 1
        g += 1
      return 0 if g == WASSAT_GROUPED_MAX_GROUPS
      w = 0
      while w < words
        k = g*words+w
        rows[k] = rows[k] | row[w]
        common[k] = g == groups ? row[w] : (common[k] & row[w])
        w += 1
      widths[g] = n
      groups += 1 if g == groups
    ci += 1
  return 0 if positives <= groups || positives == nc
  groups

# ban[(a,b)] contains every c excluded by selecting a and b. The extra
# column b=nv holds the unconditional neighbors of a in negative pairs.
fn wassat_grouped_ban(ban, base, v) (i64[] i64 i64) i64
  k = base + (v >> 6)
  ban[k] = ban[k] | (1 << (v & 63))
  0

-> wassat_grouped_index(lits, offs, lens, nc, nv, words, ban, deadline) (i64[] i64[] i64[] i64 i64 i64 i64[] i64) bool
  stride = (nv+1)*words
  ci = 0
  while ci < nc
    return false if (ci & 8191) == 0 && clock_ms() >= deadline
    if lens[ci] <= 3
      off = offs[ci]
      a = 0 - lits[off] - 1
      b = 0 - lits[off+1] - 1
      return false if a == b
      if lens[ci] == 2
        wassat_grouped_ban(ban, a*stride + nv*words, b)
        wassat_grouped_ban(ban, b*stride + nv*words, a)
      else
        c = 0 - lits[off+2] - 1
        return false if c == a || c == b
        wassat_grouped_ban(ban, a*stride + b*words, c)
        wassat_grouped_ban(ban, b*stride + a*words, c)
        wassat_grouped_ban(ban, a*stride + c*words, b)
        wassat_grouped_ban(ban, c*stride + a*words, b)
        wassat_grouped_ban(ban, b*stride + c*words, a)
        wassat_grouped_ban(ban, c*stride + b*words, a)
    ci += 1
  true

# Give each restart a structural variable order. Break equal degrees by
# looking at triples shared with a high-degree variable. This keeps a
# renumbering from arbitrarily scrambling symmetric pairs of choices.
-> wassat_grouped_order(nv, words, pairs, triples, ban, order) (i64 i64 i64[] i64[] i64[] i64[]) i64
  pivot = 0
  v = 1
  while v < nv
    pivot = v if triples[v] > triples[pivot]
    v += 1
  weight = i64[nv]
  v = 0
  while v < nv
    base = (v*(nv+1)+pivot)*words
    weight[v] = 1 if v == pivot
    w = 0
    while w < words
      bits = ban[base+w]
      while bits != 0
        weight[v] += triples[w*64 + ctz(bits)] + 1
        bits = bits & (bits-1)
      w += 1
    k = v
    while k > 0
      u = order[k-1]
      break if triples[u] < triples[v]
      if triples[u] == triples[v]
        break if pairs[u] < pairs[v] || (pairs[u] == pairs[v] && weight[u] <= weight[v])
      order[k] = u
      k -= 1
    order[k] = v
    v += 1
  0

# Each variable has a mask of groups it touches and the subset it can
# satisfy alone. Try the most constrained groups first on domain-size ties.
-> wassat_grouped_demands(nv, words, groups, rows, common, widths, pairs, triples, hit, single, priority, shortcut) (i64 i64 i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[]) i64
  score = i64[groups]
  # Give the highest-scoring group the low bit, so the search can
  # iterate just the outstanding demands in priority order.
  g = 0
  while g < groups
    w = 0
    while w < words
      bits = rows[g*words+w]
      while bits != 0
        v = w*64 + ctz(bits)
        # A pair blocks a choice immediately, a triple needs another hit.
        score[g] += triples[v] + 16*pairs[v]
        bits = bits & (bits-1)
      w += 1
    k = g
    while k > 0 && score[priority[k-1]] < score[g]
      priority[k] = priority[k-1]
      k -= 1
    priority[k] = g
    g += 1
  twice = 0
  i = 0
  while i < groups
    g = priority[i]
    mask = 1 << i
    size = 0
    shared = 0
    w = 0
    while w < words
      k = g*words+w
      bits = rows[k]
      while bits != 0
        v = w*64 + ctz(bits)
        size += 1
        hit[v] = hit[v] | mask
        if (common[k] & (1 << (v & 63))) != 0
          single[v] = single[v] | mask
          shortcut[g] = v
          shared += 1
        bits = bits & (bits-1)
      w += 1
    if size > widths[g]
      return 0 if shared > 1
      twice = twice | mask
      shortcut[g] = nv if shared == 0
    i += 1
  twice

# need marks unfinished groups. twice marks those that still need either
# a shared member or two hits. Every step removes at least one demand,
# so the stack has at most two levels per group. Work records visited
# nodes, the restart limit, the deadline and the resulting path length.
-> wassat_grouped_visit(nv, words, rows, hit, single, priority, shortcut, ban, rank, live, choices, path, work, need, twice, depth) (i64 i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64) bool
  if need == 0
    work[3] = depth
    return true
  work[0] += 1
  return false if work[0] >= work[1]
  if (work[0] & 2047) == 0 && clock_ms() >= work[2]
    work[1] = work[0]
    return false
  base = depth*words
  best = 0
  least = 64
  pending = need
  while pending != 0
    i = ctz(pending)
    g = priority[i]
    mask = 1 << i
    count = 0
    w = 0
    while w < words
      count += popcount(live[base+w] & rows[g*words+w])
      w += 1
    if (twice & mask) != 0
      v = shortcut[g]
      count -= 1 if v == nv || (live[base+(v >> 6)] & (1 << (v & 63))) == 0
    return false if count <= 0
    if count < least
      least = count
      best = g
    pending = pending & (pending-1)
  start = depth*64
  last = start
  w = 0
  while w < words
    bits = live[base+w] & rows[best*words+w]
    while bits != 0
      choices[last] = w*64 + ctz(bits)
      last += 1
      bits = bits & (bits-1)
    w += 1
  i = start
  while i < last
    pick = i
    j = i+1
    while j < last
      pick = j if rank[choices[j]] < rank[choices[pick]]
      j += 1
    v = choices[pick]
    choices[pick] = choices[i]
    path[depth] = v
    # Exclude v from all later siblings, avoiding duplicate subsets.
    k = base+(v >> 6)
    live[k] = live[k] ^ (1 << (v & 63))
    child = base+words
    offset = v*(nv+1)*words
    w = 0
    while w < words
      live[child+w] = ban[offset+nv*words+w]
      w += 1
    p = 0
    while p+1 < depth
      first = offset+path[p]*words
      second = offset+path[p+1]*words
      w = 0
      while w < words
        live[child+w] = live[child+w] | ban[first+w] | ban[second+w]
        w += 1
      p += 2
    if p < depth
      pair = offset+path[p]*words
      w = 0
      while w < words
        live[child+w] = live[child+w] | ban[pair+w]
        w += 1
    w = 0
    while w < words
      live[child+w] = live[base+w] & (live[child+w] ^ -1)
      w += 1
    more = twice & (hit[v] ^ -1)
    left = need & ((hit[v] ^ -1) | (twice & (single[v] ^ -1)))
    return true if wassat_grouped_visit(
      nv, words, rows, hit, single, priority, shortcut, ban, rank,
      live, choices, path, work, left, more, depth+1
    )
    return false if work[0] >= work[1]
    i += 1
  false

-> wassat_grouped_search(nv, words, groups, rows, hit, single, priority, shortcut, ban, order, pairs, path, work, twice, limit) (i64 i64 i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64) bool
  live = i64[(2*groups+1)*words]
  choices = i64[2*groups*64]
  rank = i64[nv]
  need = (1 << groups)-1
  # Cycle through three doubling restart lengths. With no ordinary
  # single-hit row to start from, explore more of each opening pair
  # and bias alternate restarts toward fewer binary conflicts.
  opening = twice == need ? 4096 : 1024
  seed = 123
  attempt = 0
  while work[0] < limit && clock_ms() < work[2]
    i = 0
    while i < nv
      v = order[i]
      w = v >> 6
      live[w] = live[w] | (1 << (v & 63))
      seed = (seed*1664525+1013904223) & 4294967295
      key = seed >> 17
      key += 1000*pairs[v] if twice == need && (attempt & 1) != 0
      rank[v] = key*1024+i
      i += 1
    work[1] = work[0] + (opening << (attempt % 3))
    work[1] = limit if work[1] > limit
    return true if wassat_grouped_visit(
      nv, words, rows, hit, single, priority, shortcut, ban, rank,
      live, choices, path, work, need, twice, 0
    )
    return false if work[0] < work[1]
    attempt += 1
  false

-> wassat_grouped_cover(formula, result, deadline, limit = WASSAT_GROUPED_NODES)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return result if nv < 4 || nv > WASSAT_GROUPED_MAX_VARS || nc > WASSAT_GROUPED_MAX_CLAUSES || limit <= 0
  words = (nv+63) >> 6
  lits = formula["flat_lits"] ## i64[]
  offs = formula["flat_offs"] ## i64[]
  lens = formula["flat_lens"] ## i64[]
  rows = i64[WASSAT_GROUPED_MAX_GROUPS*words]
  common = i64[WASSAT_GROUPED_MAX_GROUPS*words]
  widths = i64[WASSAT_GROUPED_MAX_GROUPS]
  pairs = i64[nv]
  triples = i64[nv]
  groups = wassat_grouped_decode(lits, offs, lens, nc, nv, words, rows, common, widths, pairs, triples, deadline)
  return result if groups == 0
  hit = i64[nv]
  single = i64[nv]
  priority = i64[groups]
  shortcut = i64[groups]
  twice = wassat_grouped_demands(nv, words, groups, rows, common, widths, pairs, triples, hit, single, priority, shortcut)
  return result if twice == 0
  ban = i64[nv*(nv+1)*words]
  return result unless wassat_grouped_index(lits, offs, lens, nc, nv, words, ban, deadline)
  order = i64[nv]
  wassat_grouped_order(nv, words, pairs, triples, ban, order)
  path = i64[2*groups]
  work = i64[4]
  work[2] = deadline
  return result unless wassat_grouped_search(
    nv, words, groups, rows, hit, single, priority, shortcut, ban, order,
    pairs, path, work, twice, limit
  )
  selected = i8[nv]
  i = 0
  while i < work[3]
    selected[path[i]] = 1
    i += 1
  model = []
  v = 1
  while v <= nv
    model.push(selected[v-1] == 1 ? v : 0 - v)
    v += 1
  return result unless wassat_model_satisfies?(formula, model)
  result["model"] = model
  result["status"] = 1
  result["recognized"] = true
  result["bits"] = work[3]
  result["samples"] = groups
  result["trials"] = work[0]
  result
