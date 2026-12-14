# Monotone triples and hitting sets. Select a variable by setting it false.
# Each all-negative row needs a selection, and no positive triple may be
# fully selected. A vertex outside every negative row can stay true, often
# removing most triples and splitting the problem into independent parts.
use solver
use model_proposal
use xorshift

# Count negative occurrences and reject duplicate vertices before building
# the incidence lists. Every flip must visit each affected row exactly once.
-> wassat_mwalk_rows(lits, offs, lens, nc, degree, deadline) (i64[] i64[] i64[] i64 i64[] i64) i64
  stamp = i32[degree.size]
  rows = 0
  c = 0
  while c < nc
    return 0 if (c & 16383) == 0 && clock_ms() >= deadline
    w = lens[c]
    p = offs[c]
    return 0 if w < 3 || w > 16 || p < 0 || p > lits.size - w
    neg = lits[p] < 0
    return 0 if !neg && w != 3
    rows += 1 if neg
    last = p + w
    while p < last
      v = neg ? -lits[p] : lits[p]
      return 0 if v < 1 || v >= degree.size || stamp[v] == c + 1
      stamp[v] = c + 1
      degree[v] += 1 if neg
      p += 1
    c += 1
  rows

# Ignore triples already satisfied by a pure literal. Union all remaining
# clauses before choosing a starting row for each component.
-> wassat_mwalk_graph(lits, offs, lens, nc, pos, neg, parent, deadline) (i64[] i64[] i64[] i64 i64[] i64[] i64[] i64) i64
  triples = 0
  c = 0
  while c < nc
    return 0 if (c & 16383) == 0 && clock_ms() >= deadline
    p = offs[c]
    a = lits[p]
    if a < 0
      root = wassat_proposal_root(parent, -a)
      j = 1
      while j < lens[c]
        parent[wassat_proposal_root(parent, -lits[p+j])] = root
        j += 1
    else
      b = lits[p+1]
      d = lits[p+2]
      if neg[a] > 0 && neg[b] > 0 && neg[d] > 0
        triples += 1
        return 0 if triples > 2000000
        pos[a] += 1
        pos[b] += 1
        pos[d] += 1
        root = wassat_proposal_root(parent, a)
        parent[wassat_proposal_root(parent, b)] = root
        parent[wassat_proposal_root(parent, d)] = root
    c += 1
  triples

# Fill backwards from the end offsets to keep the input order at each
# vertex. Each pair packs the clause number above two 16-bit vertex IDs.
# Uncovered negative rows start linked by component, using one-based IDs.
-> wassat_mwalk_index(lits, offs, lens, nc, pos, neg, parent, pairs, rows, first, link, deadline) (i64[] i64[] i64[] i64 i64[] i64[] i64[] i64[] i32[] i32[] i32[] i64) bool
  c = nc
  while c > 0
    c -= 1
    return false if (c & 16383) == 0 && clock_ms() >= deadline
    p = offs[c]
    a = lits[p]
    if a < 0
      r = wassat_proposal_root(parent, -a)
      link[c] = first[r]
      first[r] = c + 1
      j = 0
      while j < lens[c]
        v = -lits[p+j]
        neg[v] -= 1
        rows[neg[v]] = c
        j += 1
    else
      b = lits[p+1]
      d = lits[p+2]
      if parent[a] != 0 && parent[b] != 0 && parent[d] != 0
        pos[a] -= 1
        pos[b] -= 1
        pos[d] -= 1
        pairs[pos[a]] = (c << 32) | (b << 16) | d
        pairs[pos[b]] = (c << 32) | (d << 16) | a
        pairs[pos[d]] = (c << 32) | (a << 16) | b
  true

# The low bit of state[v] is its selection flag. The higher bits count
# the pairs of selected neighbors opposite v. A flip changes both
# neighbors' counts but only adds/removes a full triple if both are set.
-> wassat_mwalk_flip(v, pos, pairs, state, slot, full, nfull) (i64 i64[] i64[] i32[] i32[] i32[] i64) i64
  state[v] ^= 1
  take = (state[v] & 1) != 0
  delta = take ? 2 : -2
  k = pos[v]
  while k < pos[v+1]
    pair = pairs[k]
    a = (pair >> 16) & 65535
    b = pair & 65535
    x = state[a]
    y = state[b]
    state[a] = x + delta * (y & 1)
    state[b] = y + delta * (x & 1)
    if (x & y & 1) != 0
      t = pair >> 32
      if take
        slot[t] = nfull
        full[nfull] = t
        nfull += 1
      else
        nfull -= 1
        ix = slot[t]
        full[ix] = full[nfull]
        slot[full[ix]] = ix
    k += 1
  nfull

# ProbSAT on the violated constraints. When adding v, the cost is the
# number of pairs already selected opposite v. When removing v, count
# the rows it alone covers and weight by the number of triples repaired.
-> wassat_mwalk_search(lits, offs, lens, pos, neg, pairs, rows, state, hits, slot,
                       full, empty, count, prob, work, limit, deadline) (i64[] i64[] i64[] i64[] i64[] i64[] i32[] i32[] i8[] i32[] i32[] i32[] i64 f64[] i64[] i64 i64) bool
  rng = i64[1]
  # Use the same reproducible random stream for each component.
  rng[0] = 13
  cum = f64[16]
  nfull = 0 ## i64
  steps = work[0] ## i64
  while nfull + count > 0
    if steps >= limit || ((steps & 4095) == 0 && clock_ms() >= deadline)
      work[0] = steps
      return false
    steps += 1
    take = nfull == 0 || (count > 0 && ((wassat_xorshift32(rng) * (nfull + count)) >> 32) < count)
    if take
      c = empty[(wassat_xorshift32(rng) * count) >> 32] ## i64
    else
      c = full[(wassat_xorshift32(rng) * nfull) >> 32] ## i64
    p = offs[c]
    w = lens[c]
    sum = ~0.0
    j = 0
    while j < w
      if take
        v = -lits[p+j] ## i64
        sum += prob[state[v] >> 1]
      else
        v = lits[p+j] ## i64
        risk = 0
        k = neg[v]
        while k < neg[v+1]
          risk += hits[rows[k]] == 1 ? 1 : 0
          k += 1
        sum += prob[risk] * ((state[v] >> 1) ## f64)
      cum[j] = sum
      j += 1
    draw = (wassat_xorshift32(rng) ## f64) * (sum / ~4294967296.0)
    j = 0
    while j + 1 < w && cum[j] <= draw
      j += 1
    v = take ? -lits[p+j] : lits[p+j] ## i64
    nfull = wassat_mwalk_flip(v, pos, pairs, state, slot, full, nfull)
    k = neg[v]
    while k < neg[v+1]
      t = rows[k]
      if take
        if hits[t] == 0
          count -= 1
          ix = slot[t]
          empty[ix] = empty[count]
          slot[empty[ix]] = ix
        hits[t] += 1
      else
        hits[t] -= 1
        if hits[t] == 0
          slot[t] = count
          empty[count] = t
          count += 1
      k += 1
  work[0] = steps
  true

# work records total flips, components, retained triples and negative rows.
-> wassat_monochrome_walk(formula, deadline, work, limit = 64000000)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if formula["flat_lits_bits"] == 32 || nv < 3 || nv > 65535 || nc < 2 || nc > 10000000
  return nil if clock_ms() >= deadline || limit <= 0
  lits = formula["flat_lits"] ## i64[]
  offs = formula["flat_offs"] ## i64[]
  lens = formula["flat_lens"] ## i64[]
  return nil if lens.size < nc || offs.size < nc
  pos = i64[nv+2]
  neg = i64[nv+2]
  parent = i64[nv+1]
  nrows = wassat_mwalk_rows(lits, offs, lens, nc, neg, deadline)
  return nil if nrows == 0 || nrows > nv * 4 || nrows == nc
  v = 1
  while v <= nv
    parent[v] = v if neg[v] > 0
    v += 1
  nt = wassat_mwalk_graph(lits, offs, lens, nc, pos, neg, parent, deadline)
  return nil if nt == 0
  work[2] = nt
  work[3] = nrows
  degree = 0
  v = 1
  while v <= nv + 1
    degree = degree.max(pos[v]).max(neg[v])
    pos[v] += pos[v-1]
    neg[v] += neg[v-1]
    v += 1
  return nil if degree > 65535 || clock_ms() >= deadline
  prob = f64[degree+1]
  i = 0
  while i <= degree
    prob[i] = Math.pow(~1.0 + (i ## f64), -~3.18)
    i += 1
  pairs = i64[3*nt]
  rows = i32[neg[nv+1]]
  first = i32[nv+1]
  # Reuse row links as inverse indices once each component starts.
  slot = i32[nc]
  return nil unless wassat_mwalk_index(lits, offs, lens, nc, pos, neg, parent, pairs, rows, first, slot, deadline)
  state = i32[nv+1]
  hits = i8[nc]
  full = i32[nt]
  empty = i32[nrows]
  r = 1
  while r <= nv
    if first[r] != 0
      return nil if clock_ms() >= deadline
      count = 0
      c = first[r] - 1
      while c >= 0
        empty[count] = c
        nxt = slot[c] - 1
        slot[c] = count
        count += 1
        c = nxt
      work[1] += 1
      # A small stuck component should not consume the full budget.
      stop = limit.min(work[0] + count * 65536)
      return nil unless wassat_mwalk_search(lits, offs, lens, pos, neg, pairs, rows, state, hits, slot,
        full, empty, count, prob, work, stop, deadline)
    r += 1
  model = i64[nv]
  v = 1
  while v <= nv
    model[v-1] = (state[v] & 1) == 1 ? -v : v
    v += 1
  return nil if clock_ms() >= deadline || !wassat_model_satisfies?(formula, model)
  model
