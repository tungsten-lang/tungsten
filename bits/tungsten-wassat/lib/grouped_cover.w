# Sparse models for positive covers with forbidden pairs and triples.
# Several positive clauses of width k with a union of size k+1 can
# be represented by one demand. Pick a member of their intersection,
# or pick any two distinct members of their union. Each clause omits
# only one member, so the second choice always finishes the group.
# The grouping need not be unique. We only ever return a checked model.

use atomic_stop
use grouped_exchange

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

# Write the excluded choices to the next level of the stack. A search
# can estimate the impact of a move here without modifying its parent.
-> wassat_grouped_exclusions(nv, words, ban, live, path, depth, v) (i64 i64 i64[] i64[] i64[] i64 i64) i64
  child = (depth+1)*words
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
  child

# The same exclusions apply when replaying part of a previous branch.
-> wassat_grouped_place(nv, words, ban, live, path, depth, v) (i64 i64 i64[] i64[] i64[] i64 i64) i64
  base = depth*words
  path[depth] = v
  # Exclude v from all later siblings, avoiding duplicate subsets.
  k = base+(v >> 6)
  live[k] = live[k] ^ (1 << (v & 63))
  child = wassat_grouped_exclusions(nv,words,ban,live,path,depth,v)
  w = 0
  while w < words
    live[child+w] = live[base+w] & (live[child+w] ^ -1)
    w += 1
  0

-> wassat_grouped_save(path, depth, work) (i64[] i64 i64[]) i64
  work[4] = depth
  j = 0
  while j < depth
    work[5+j] = path[j]
    j += 1
  0

# need marks unfinished groups. twice marks those that still need either
# a shared member or two hits. Every step removes at least one demand,
# so the stack has at most two levels per group. Work records visited
# nodes, the restart limit, the deadline and the resulting path length.
-> wassat_grouped_visit(nv, words, rows, hit, single, priority, shortcut, ban, rank, live, choices, path, work, stop, need, twice, depth, guide) (i64 i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64[]) bool
  if need == 0
    work[3] = depth
    return true
  work[0] += 1
  return false if work[0] >= work[1]
  if (work[0] & 2047) == 0 && (clock_ms() >= work[2] || wassat_stop_load(stop) != 0)
    work[1] = work[0]
    return false
  # A repair worker saves its deepest consistent prefix in work[5..].
  guided = guide.size > 0
  wassat_grouped_save(path,depth,work) if !guided && depth > work[4]
  score = 12*depth
  base = depth*words
  best = 0
  least = 128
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
    return false if count == 0
    if guided
      # Approximate the number of remaining continuations by a product
      # of domain sizes. Each hit adds up to six bits of uncertainty.
      # Credit one placement for the two demands it usually meets.
      score += guide[count]
    if (twice & mask) != 0
      v = shortcut[g]
      shared = v != nv && (live[base+(v >> 6)] & (1 << (v & 63))) != 0
      return false if count == 1 && !shared
      if guided
        score += guide[count-1]
        count = shared && count <= 2 ? 0 : count + (shared ? 1 : 0)
      else
        count -= 1 unless shared
    elsif guided
      count = count == 1 ? 0 : 2*count
    if count < least
      least = count
      best = g
    pending = pending & (pending-1)
  if guided && score > guide[64]
    guide[64] = score
    wassat_grouped_save(path,depth,work)
  start = depth*64
  last = start
  w = 0
  while w < words
    bits = live[base+w] & rows[best*words+w]
    while bits != 0
      v = w*64 + ctz(bits)
      cost = rank[v]
      if guided && depth > 2
        child = wassat_grouped_exclusions(nv,words,ban,live,path,depth,v)
        lost = 0
        k = 0
        while k < words
          lost += popcount(live[base+k] & live[child+k])
          k += 1
        # Sixteen lost choices span the full shuffle range.
        cost += lost << 16
      choices[last] = (cost << 10) | v
      last += 1
      bits = bits & (bits-1)
    w += 1
  i = start
  while i < last
    pick = i
    j = i+1
    while j < last
      pick = j if choices[j] < choices[pick]
      j += 1
    v = choices[pick] & 1023
    choices[pick] = choices[i]
    wassat_grouped_place(nv, words, ban, live, path, depth, v)
    more = twice & (hit[v] ^ -1)
    left = need & ((hit[v] ^ -1) | (twice & (single[v] ^ -1)))
    return true if wassat_grouped_visit(
      nv, words, rows, hit, single, priority, shortcut, ban, rank,
      live, choices, path, work, stop, left, more, depth+1, guide
    )
    return false if work[0] >= work[1]
    i += 1
  false

# Jump ahead by composing affine maps modulo 2^32. A worker can claim
# any restart and reproduce the corresponding serial shuffle directly.
-> wassat_grouped_skip(draws) (i64) i64
  state = 123 ## i64
  a = 1664525 ## i64
  b = 1013904223 ## i64
  while draws > 0
    state = (state*a+b) & 4294967295 if (draws & 1) != 0
    b = (b*(a+1)) & 4294967295
    a = (a*a) & 4294967295
    draws = draws >> 1
  state

# The first 64 slots hold floor(log2(n)). The last records the best
# score in the current search, reset on each restart.
-> wassat_grouped_guide
  guide = i64[65]
  i = 2
  while i < 64
    guide[i] = guide[i >> 1] + 1
    i += 1
  guide[64] = -1
  guide

# A repair round keeps a random subset of the previous best prefix.
# Start again from the full domain, since omitting even one selection
# can make many of its excluded triples legal again.
-> wassat_grouped_search(nv, words, groups, rows, hit, single, priority, shortcut, ban,
                         order, pairs, triples, twice, limit, deadline, mode, stop, answer)
  live = i64[(2*groups+1)*words]
  choices = i64[2*groups*64]
  rank = i64[nv]
  path = i64[2*groups]
  prior = i64[2*groups]
  work = i64[5+2*groups]
  work[2] = deadline
  need = (1 << groups)-1
  saved = 0
  guided = mode == 4
  guide = guided ? wassat_grouped_guide : i64[0]
  rng = i64[1]
  rng[0] = 10
  best = -1
  repair = mode == 1 || mode == 2 || guided
  # Preserve the full restart schedule on the first worker. Shorter
  # repair rounds favor fewer pair conflicts. The second repair policy
  # also tries high-incidence variables early, before triples accumulate.
  opening = twice == need ? 4096 : 1024
  opening = 512 if mode == 1
  opening = 256 if mode == 2
  seed = 123 ## i64
  attempt = 0
  while work[0] < limit && clock_ms() < deadline && wassat_stop_load(stop) == 0
    budget = opening << (attempt % 3)
    if mode == 3
      # Interleave many cheap starts with progressively deeper searches.
      # Every eighth shuffle gets the largest budget.
      ticket = ccall("__w_arr_fetch_add", stop, 2, 1) ## i64
      seed = wassat_grouped_skip(nv*ticket)
      budget = 256 << ctz((ticket+1) | 8)
    i = 0
    while i < words
      live[i] = -1
      i += 1
    live[words-1] = (1 << (nv & 63))-1 if (nv & 63) != 0
    i = 0
    while !guided && i < nv
      v = order[i]
      seed = (seed*1664525+1013904223) & 4294967295
      key = seed >> 17
      if mode == 0
        key += 1000*pairs[v] if twice == need && (attempt & 1) != 0
      elsif mode == 2
        # Bucket triple incidence in tens so ties follow structural order.
        key += 4000*pairs[v] - 10*(triples[v] / 10)
      else
        key += 1800*pairs[v]
      rank[v] = key*1024+i
      i += 1
    work[4] = repair ? 0 : 2*groups
    left = need
    more = twice
    depth = 0
    if saved > 6 && attempt%256 != 0
      if guided
        keep = saved-3-wassat_grouped_draw(rng,saved / 3+1)
      else
        seed = (seed*1664525+1013904223) & 4294967295
        keep = saved-3-(seed >> 17)%(2+(saved >> 1))
      i = 0
      while i < keep
        if guided
          j = i+wassat_grouped_draw(rng,saved-i)
        else
          seed = (seed*1664525+1013904223) & 4294967295
          j = i+(seed >> 17)%(saved-i)
        v = prior[j]
        prior[j] = prior[i]
        prior[i] = v
        if (left & hit[v]) != 0
          wassat_grouped_place(nv, words, ban, live, path, depth, v)
          left &= (hit[v] ^ -1) | (more & (single[v] ^ -1))
          more &= hit[v] ^ -1
          depth += 1
        i += 1
    else
      saved = 0
      best = -1
    if guided
      guide[64] = -1
      i = 0
      while i < nv
        rank[order[i]] = wassat_grouped_draw(rng,1024)*1024+i
        i += 1
      budget = 2048 << wassat_grouped_draw(rng,3)
    work[1] = work[0] + budget
    work[1] = limit if work[1] > limit
    if wassat_grouped_visit(nv, words, rows, hit, single, priority, shortcut, ban, rank,
                            live, choices, path, work, stop, left, more, depth, guide)
      if wassat_stop_publish(stop,1) == 1
        answer[0] = work[0]
        answer[1] = work[3]
        answer[2] = mode
        i = 0
        while i < work[3]
          answer[3+i] = path[i]
          i += 1
      return 0
    return 0 if depth == 0 && work[0] < work[1]
    if repair
      # Occasionally accept a one-step retreat to leave a local optimum.
      take = work[4] >= saved
      if guided
        take = guide[64] >= best || wassat_grouped_draw(rng,32) == 0
        take = true if !take && guide[64] >= best-3 && wassat_grouped_draw(rng,10) == 0
        best = guide[64] if take
      elsif work[4] == saved-1
        seed = (seed*1664525+1013904223) & 4294967295
        take = ((seed >> 17) & 7) == 0
      if take
        saved = work[4]
        i = 0
        while i < saved
          prior[i] = work[5+i]
          i += 1
    attempt += 1
  0

-> wassat_grouped_cover(formula, result, deadline, limit = WASSAT_GROUPED_NODES)
  tree_deadline = clock_ms()+WASSAT_GROUPED_MS
  tree_deadline = deadline if deadline < tree_deadline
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
  stop = i64[3]
  answer = i64[4+2*groups]
  # Only the immutable decoded constraints and the publication slot
  # are shared. Join every worker before reading or checking a proposal.
  workers = []
  exchanges = []
  target = 0
  count = 1
  if groups >= 8 && limit == WASSAT_GROUPED_NODES && !wassat_sequential? && env("WASSAT_GROUPED_REPAIR") != "0"
    count = System.cpu_count
    if count > 1
      target = wassat_exchange_target(groups,twice,hit,single)
      count -= 1 if target > 0
  count = 8 if count > 8
  offsets = i32[target > 0 ? nv*(nv+1)+1 : 0]
  entries = i16[target > 0 ? 6*nc : 0]
  if target > 0
    return result unless wassat_exchange_index(words,ban,offsets,entries,deadline)
    exchanges.push(wassat_exchange_start(groups,twice,target,hit,single,order,ban,offsets,entries,deadline,1,stop,answer))
  if count > 1
    i = 1
    while i < count
      mode = i <= 2 ? i : 3
      mode = 4 if i == 3
      workers.push(wassat_grouped_start(nv,words,groups,rows,hit,single,priority,shortcut,ban,
        order,pairs,triples,twice,limit,tree_deadline,mode,stop,answer))
      i += 1
  wassat_grouped_search(nv,words,groups,rows,hit,single,priority,shortcut,ban,
    order,pairs,triples,twice,limit,tree_deadline,0,stop,answer)
  workers.each -> (worker) worker.join
  # In a longer run, let the tree workers try independent exchange walks
  # after their usual budgets. The first walk keeps its original stream.
  if target > 0 && deadline > tree_deadline
    i = 1
    while i <= count && wassat_stop_load(stop) == 0 && clock_ms() < deadline
      exchanges.push(wassat_exchange_start(groups,twice,target,hit,single,order,ban,offsets,entries,deadline,i+1,stop,answer))
      i += 1
  exchanges.each -> (worker) worker.join
  return result unless wassat_stop_status(stop) == 1
  selected = i8[nv]
  i = 0
  while i < answer[1]
    selected[answer[3+i]] = 1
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
  result["bits"] = answer[1]
  result["samples"] = groups
  result["trials"] = answer[0]
  wassat_prof_note("grouped_cover winning_policy=[answer[2]]") if env("WASSAT_PROFILE") == "1"
  if answer[2] == 5 && env("WASSAT_PROFILE") == "1"
    stream = answer[3+answer[1]]
    wassat_prof_note("grouped_cover exchange_steps=[answer[0]] stream=[stream]")
  result

-> wassat_grouped_start(nv, words, groups, rows, hit, single, priority, shortcut, ban,
                        order, pairs, triples, twice, limit, deadline, mode, stop, answer)
  Thread.new -> wassat_grouped_search(nv,words,groups,rows,hit,single,priority,shortcut,ban,
    order,pairs,triples,twice,limit,deadline,mode,stop,answer)
