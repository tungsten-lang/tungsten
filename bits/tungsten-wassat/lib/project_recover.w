# Order-encoded multi-mode scheduling, inferred from the flat CNF.
# Variable order and Horn cones only suggest a projection. The same
# implication checks as for an external proposal have to justify it.
use project_verify
use project_pricing

# A sequence of disjoint, consecutive, positive triples proposes the
# mode variables. The first chain of threshold bits starts after the
# leading constant. Unrelated encodings can decline at any step.
-> wassat_project_modes(lits, offs, lens, nv, nc, work) (i64[] i64[] i64[] i64 i64 i64[]) bool
  return false if offs.size < nc || lens.size < nc
  triples = i8[nv+1]
  c = 0 ## i64
  while c < nc
    if lens[c] == 3
      p = offs[c] ## i64
      return false if p < 0 || p > lits.size-3
      x = lits[p] ## i64
      if x > 0 && x <= nv-2 && lits[p+1] == x+1 && lits[p+2] == x+2
        triples[x] = 1
    c += 1
  first = 2 ## i64
  while first <= nv && triples[first] == 0
    first += 1
  n = 0 ## i64
  while first+3*n <= nv && triples[first+3*n] != 0
    n += 1
  return false if n < 2 || n > 30 || first+3*n > nv
  work[0] = n
  work[6] = first
  true

# Collect the active-mode leaves of each forced-false totalizer. Two
# resource cones sharing leaves refer to one slot. A new disjoint set
# starts the next slot. The last two outputs constrain all jobs.
-> wassat_project_slots(rows, head, link, nv, low, work, times) (i64[] i64[] i64[] i64 i64 i64[] i32[]) bool
  first = work[6] ## i64
  seen = i32[nv+1]
  pending = i32[nv+1]
  roots = i64[130]
  count = 0 ## i64
  p = 0 ## i64
  while p < rows.size
    if rows[p] < 0 && rows[p+1] == 0
      r = -rows[p] ## i64
      return false if count >= roots.size || r < first+3*work[0]
      j = count ## i64
      while j > 0 && roots[j-1] > r
        roots[j] = roots[j-1]
        j -= 1
      roots[j] = r
      count += 1
    p += 4
  return false if count < 3
  work[7] = roots[count-2]; work[8] = roots[count-1]
  h = 0 ## i64
  i = 0 ## i64
  while i < count-2
    pending[0] = roots[i]
    seen[roots[i]] = i+1
    size = 1 ## i64
    overlap = false
    leaves = 0 ## i64
    while size > 0
      size -= 1
      v = pending[size] ## i64
      edge = head[nv+1+v] ## i64
      while edge != 0
        p = (edge-1) & -4
        edge = link[edge-1]
        j = p
        while j < p+4 && (rows[j] <= 0 || rows[j] == v)
          j += 1
        next if j < p+4
        j = p
        while j < p+4 && rows[j] != 0
          x = -rows[j] ## i64
          j += 1
          next if x < low || seen[x] == i+1
          if x < first
            overlap = true if i > 0 && seen[x] == i
            leaves += 1
          elsif x >= first+3*work[0]
            pending[size] = x
            size += 1
          seen[x] = i+1
    return false if leaves == 0 || clock_ms() >= work[10]
    h += 1 unless overlap
    return false if h > 64
    v = low ## i64
    while v < first
      times[v] = h if seen[v] == i+1
      v += 1
    i += 1
  work[1] = h
  true

# An activity clause has the form active(t) OR !mode OR start>t
# OR start<=t-duration. Count the initial slots where the latter
# threshold is absent. Recover the time origin from the slot cones.
-> wassat_project_layout(jobs, work, rows, head, link, nv) (i64[] i64[] i64[] i64[] i64[] i64) bool
  first = work[6] ## i64
  n = work[0] ## i64
  step = i8[first]
  p = 0 ## i64
  while p < rows.size
    a = -rows[p] ## i64
    step[a] = 1 if a > 0 && a < first && rows[p+1] == a+1 && rows[p+2] == 0
    p += 4
  low = 2 ## i64
  i = 0 ## i64
  while i < n
    jobs[24*i] = low
    while low < first && step[low] != 0
      low += 1
    return false if low >= first || low-jobs[24*i] >= 64
    jobs[24*i+1] = low
    low += 1
    i += 1
  times = i32[first]
  return false unless wassat_project_slots(rows, head, link, nv, low, work, times)
  i = 0
  while i < n
    p = 24*i
    jobs[p+5] = (1 << n) - (2 << i)
    jobs[p+8] = work[1]
    origin = -1 ## i64
    k = 0 ## i64
    while k < 3
      mode = first+3*i+k ## i64
      edge = head[nv+1-mode] ## i64
      base = first ## i64
      width = 0 ## i64
      duration = 0 ## i64
      while edge != 0
        q = (edge-1) & -4 ## i64
        edge = link[edge-1]
        x = rows[q] ## i64
        next if x < low || x >= first || rows[q+1] != -mode
        base = x if x < base
        width += 1
        duration += 1 if rows[q+2] <= 0 && rows[q+3] <= 0
      return false if duration < 1 || width > work[1] || base+width > first
      if k == 0
        jobs[p+3] = base
        jobs[p+4] = width
      return false if width != jobs[p+4] || base != jobs[p+3]+k*width
      jobs[p+9+5*k] = duration
      jobs[p+8] = duration if duration < jobs[p+8]
      t = 0 ## i64
      while t < width
        if times[base+t] > 0
          off = times[base+t]-1-t ## i64
          return false if off < 0 || (origin >= 0 && origin != off)
          origin = off
        t += 1
      k += 1
    return false if origin < 0 || origin+jobs[p+4] > work[1]
    jobs[p+2] = origin
    i += 1
  true

-> wassat_project_ancestors(jobs, n) (i64[] i64) i64
  i = 0 ## i64
  while i < n
    succ = jobs[24*i+5] ## i64
    while succ != 0
      q = 24*ctz(succ) ## i64
      jobs[q+6] |= 1 << i
      jobs[q+7] |= jobs[24*i+7] | (1 << i)
      succ &= succ-1
    i += 1
  0

# A pattern is a set of concurrent modes, with two bits per job.
# Include it unless it is impossible in EVERY common slot. A missed
# implication can only admit more schedules. The search then uses this
# time-independent relaxation, so its earliest-event argument still holds.
-> wassat_project_overlaps(jobs, work, rows, head, link, val, trail, chosen, assume, patterns,
                           from, depth, mask, key, lo, hi) (i64[] i64[] i64[] i64[] i64[] i8[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64) bool
  if depth > 0
    t = lo ## i64
    while t < hi
      j = 0 ## i64
      while j < depth
        assume[j] = chosen[j]+t
        j += 1
      break unless wassat_project_rup(rows, head, link, val, trail, assume, depth, work)
      t += 1
    return false if work[18] != 0 || work[17] >= patterns.size
    return true if t >= hi
  patterns[work[17]] = key
  work[17] += 1
  i = from ## i64
  while i < work[0]
    p = i*24 ## i64
    if (jobs[p+7] & mask) == 0
      start = jobs[p+2] ## i64
      finish = start+jobs[p+4] ## i64
      start = lo if start < lo
      finish = hi if finish > hi
      k = 0 ## i64
      while k < 3 && start < finish
        chosen[depth] = jobs[p+3] + k*jobs[p+4] - jobs[p+2]
        child = key | ((k+1) << (2*i)) ## i64
        return false unless wassat_project_overlaps(jobs, work, rows, head, link, val, trail, chosen, assume, patterns,
                                                     i+1, depth+1, mask | (1 << i), child, start, finish)
        k += 1
    i += 1
  true

# Record a transition for each single-mode addition. Build the table
# backwards, requiring every immediate subset. Zero is the empty pattern
# and also the sentinel for a forbidden addition. Compare entire keys.
-> wassat_project_transitions(patterns, count, arcs, stride) (i64[] i64 i32[] i64) bool
  size = 2 ## i64
  while size < 2*count
    size *= 2
  index = i32[size]
  i = 1 ## i64
  while i < count
    key = patterns[i] ## i64
    h = (((key ^ (key >> 21) ^ (key >> 42)) & (size-1))*982451653) & (size-1) ## i64
    while index[h] != 0
      h = (h+1) & (size-1)
    index[h] = i
    i += 1
  i = 1
  while i < count
    bits = patterns[i] ## i64
    while bits != 0
      shift = ctz(bits) & -2 ## i64
      mode = (bits >> shift) & 3 ## i64
      bits ^= mode << shift
      parent = patterns[i] ^ (mode << shift) ## i64
      h = (((parent ^ (parent >> 21) ^ (parent >> 42)) & (size-1))*982451653) & (size-1) ## i64
      while index[h] != 0 && patterns[index[h]] != parent
        h = (h+1) & (size-1)
      return false if patterns[index[h]] != parent
      arcs[stride*index[h] + 3*(shift >> 1) + mode-1] = i
    i += 1
  true

-> wassat_project_discover(lits, offs, lens, nv, nc, jobs, work, patterns) (i64[] i64[] i64[] i64 i64 i64[] i64[] i64[]) bool
  return false unless wassat_project_modes(lits, offs, lens, nv, nc, work)
  work[14] = 1
  rows = i64[4*nc]; head = i64[4*(nv+1)]; link = i64[8*nc]
  val = i8[nv+1]; trail = i64[nv+2]
  flip = i8[nv+1]
  return false unless wassat_project_index(lits, offs, lens, nv, nc, work, rows, head, link, val, trail, flip)
  return false unless wassat_project_layout(jobs, work, rows, head, link, nv)
  work[14] = 2
  return false unless wassat_project_starts(jobs, work, rows, head, link, val, trail, true)
  z = wassat_project_ancestors(jobs, work[0])
  work[14] = 3
  return false unless wassat_project_budgets(jobs, work, rows, head, link, val, flip, true)
  work[14] = 4
  chosen = i64[work[0]]; assume = i64[work[0]]
  wassat_project_overlaps(jobs, work, rows, head, link, val, trail, chosen, assume, patterns, 0, 0, 0, 0, 0, work[1])

# Search from the deadline. Replacing each interval [s,e) by [h-e,h-s)
# reverses precedences and preserves the simultaneous sets and costs.
# Only the time-independent relaxation can be transformed this way.
# Number the jobs in reverse so that the same topological passes work.
-> wassat_project_reverse(jobs, work, patterns, charges, rev) (i64[] i64[] i64[] i64[] i64[]) i64
  n = work[0] ## i64
  i = 0 ## i64
  while i < n
    p = 24*i ## i64
    q = 24*(n-1-i) ## i64
    k = 8 ## i64
    while k < 24
      rev[q+k] = jobs[p+k]
      k += 1
    # The implication checks can recover many transitive edges. Keep
    # only direct ones for the repeated earliest/latest time passes.
    pred = jobs[p+6] ## i64
    todo = pred ## i64
    while todo != 0
      j = ctz(todo) ## i64
      todo &= todo-1
      pred ^= pred & jobs[24*j+7]
    while pred != 0
      j = ctz(pred) ## i64
      pred &= pred-1
      rev[q+5] |= 1 << (n-1-j)
    i += 1
  i = 0
  while i < n/2
    k = 0 ## i64
    while k < 3
      j = 3*(n-1-i)+k ## i64
      tmp = charges[j] ## i64
      charges[j] = charges[3*i+k]
      charges[3*i+k] = tmp
      k += 1
    i += 1
  i = 1
  while i < work[17]
    bits = patterns[i] ## i64
    key = 0 ## i64
    while bits != 0
      shift = ctz(bits) & -2 ## i64
      mode = (bits >> shift) & 3 ## i64
      bits ^= mode << shift
      key |= mode << (2*n-2-shift)
    patterns[i] = key
    i += 1
  wassat_project_ancestors(rev, n)

# A feasible schedule in the relaxation is only a proposal. Reverse
# the completion times into start thresholds, choose each mode, then
# propagate the input clauses. False is the default for unused gates.
# The CLI must still check every clause before publishing this model.
-> wassat_project_lift(formula,jobs,work,solution,model)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  rows = i64[4*nc]; head = i64[4*(nv+1)]; link = i64[8*nc]
  val = i8[nv+1]; trail = i64[nv+2]
  flip = i8[nv+1]
  return false unless wassat_project_index(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],nv,nc,work,rows,head,link,val,trail, flip)
  i = 0
  while i < work[0]
    p = 24*i
    q = 2*(work[0]-1-i)
    offset = work[1]-solution[q]-jobs[p+2]
    return false if offset < 0 || offset > jobs[p+1]+1-jobs[p]
    return false unless wassat_project_push(val,trail,work[6]+3*i+solution[q+1])
    v = jobs[p]
    while v <= jobs[p+1]
      return false unless wassat_project_push(val,trail,v-jobs[p] < offset ? 0-v : v)
      v += 1
    i += 1
  return false unless wassat_project_propagate(rows,head,link,val,trail,0)
  v = 1
  while v <= nv
    model[v-1] = (val[v] > 0) != (flip[v] != 0) ? v : 0-v
    v += 1
  true

# Build an ordinary uniform price profile, with its ceiling calculated
# over every surviving pattern, including patterns never reached in DFS.
-> wassat_project_auto(formula, work, deadline, workers, trace = nil, model = nil)
  nv = formula["nvars"]; nc = formula["flat_ncl"]
  return false if workers < 1 || workers > 12 || work.size < 27 || formula["flat_lits_bits"] == 32 || clock_ms() >= deadline
  return false if nv < 1 || nv > 100000 || nc < 1 || nc > 300000
  i = 0
  while i < 27
    work[i] = 0
    i += 1
  work[10] = deadline
  inferred = i64[24*30]
  patterns = i64[65536]
  return false unless wassat_project_discover(formula["flat_lits"], formula["flat_offs"], formula["flat_lens"], nv, nc, inferred, work, patterns)
  modes = 3*work[0]
  charges = i64[modes+2]
  return false unless wassat_project_dual(inferred, work, patterns, charges)
  jobs = i64[24*work[0]]
  z = wassat_project_reverse(inferred, work, patterns, charges, jobs)
  arcs = i32[work[17]*modes]
  return false unless wassat_project_transitions(patterns, work[17], arcs, modes)
  ceiling = wassat_project_ceiling(patterns, work[17], charges)
  work[9] = 1
  work[16] = 82 + modes*WASSAT_PROJECT_TABLE
  prices = i64[work[16]]
  raw = i64[modes+5]
  raw[0] = 1
  raw[1] = 1
  raw[3] = charges[modes]
  raw[4] = charges[modes+1]
  i = 0
  while i < modes
    raw[5+i] = charges[i]
    i += 1
  return false unless wassat_project_prices(raw, 0, jobs, prices, work)
  t = 0
  while t < work[1]
    prices[17+t] = ceiling * (work[1]-t)
    t += 1
  work[14] = 5
  wassat_prof_note("project inferred jobs=[work[0]] horizon=[work[1]] patterns=[work[17]] ceiling=[ceiling] multipliers=[raw[3]]/[raw[4]]")
  solution = i64[2*work[0]]
  unless wassat_project_search(jobs, prices, work, workers, arcs, trace != nil, solution)
    if model != nil && solution[0] > 0
      lifted = wassat_project_lift(formula,inferred,work,solution,model)
      wassat_prof_note("project feasible lifted=[lifted]")
    return false
  if trace != nil
    version = 27+work[11] <= work.size ? 1 : 2
    trace << "project [version] [work[0]] [work[1]] [work[6]] [work[4]] [work[5]] [work[7]] [work[8]]\n"
    i = 0
    while i < work[0]
      p = 24*i
      trace << "[inferred[p]] [inferred[p+1]] [inferred[p+2]] [inferred[p+3]] [inferred[p+4]] [inferred[p+5]]"
      k = 0
      while k < 3
        j = p+9+5*k
        trace << " [inferred[j]] [inferred[j+3]] [inferred[j+4]]"
        k += 1
      trace << "\n"
      i += 1
    # Both the simultaneous sets and the price vector use reverse job order.
    i = 0
    while i < charges.size
      trace << "[charges[i]] "
      i += 1
    trace << "\n[work[17]]\n"
    i = 0
    while i < work[17]
      trace << "[patterns[i]] "
      i += 1
    if version == 2
      trace << "\n"
      return true
    trace << "\n[work[11]]\n"
    i = 0
    while i < work[11]
      trace << "[work[27+i]] "
      i += 1
    trace << "\n"
  true
