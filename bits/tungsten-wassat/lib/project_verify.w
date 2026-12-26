# A checkable relaxation of order-encoded project scheduling formulas.
# All hints are untrusted. Each mode triple must be exactly one, and
# every chain has a first true bit (with a final implicit true). Check
# the induced starts, durations, precedences and resource constraints
# before calling the event search. Ignore clauses only to relax the CNF.
use project_schedule
use project_budget

# The small input clauses are copied into four-literal rows, zero padded.
# Each occurrence has its own link. Trail entry 0 is the current length,
# entry 1 the length after propagating all units.
-> wassat_project_push(val, trail, x) (i8[] i64[] i64) bool
  v = x.abs ## i64
  sign = x > 0 ? 1 : -1 ## i64
  return val[v] == sign if val[v] != 0
  val[v] = sign
  trail[0] += 1
  trail[1 + trail[0]] = x
  true

-> wassat_project_propagate(rows, head, link, val, trail, narrow) (i64[] i64[] i64[] i8[] i64[] i64) bool
  i = trail[1] ## i64
  while i < trail[0]
    x = trail[i + 2] ## i64
    i += 1
    edge = head[narrow * 2 * val.size + val.size - x] ## i64
    while edge != 0
      p = (edge - 1) & -4 ## i64
      edge = link[narrow * rows.size + edge - 1]
      last = 0 ## i64
      j = p ## i64
      while j < p + 4 && rows[j] != 0
        lit = rows[j] ## i64
        v = val[lit.abs] ## i64
        if v == 0
          break if last != 0
          last = lit
        elsif (v > 0) == (lit > 0)
          break
        j += 1
      if j == p + 4 || rows[j] == 0
        return false if last == 0 || !wassat_project_push(val, trail, last)
  true

-> wassat_project_rup(rows, head, link, val, trail, assume, size, work) (i64[] i64[] i64[] i8[] i64[] i64[] i64 i64[]) bool
  work[15] += 1
  if (work[15] & 1023) == 1 && clock_ms() >= work[10]
    work[18] = 1
    return false
  i = 0 ## i64
  while i < size && wassat_project_push(val, trail, assume[i])
    i += 1
  # For simultaneous activities try just the forward totalizer
  # implications before visiting the much larger start-time cones.
  # A miss still gets full propagation from all of the assumptions.
  conflict = i < size
  if !conflict && work[14] == 4
    conflict = !wassat_project_propagate(rows, head, link, val, trail, 1)
  conflict = conflict || !wassat_project_propagate(rows, head, link, val, trail, 0)
  while trail[0] > trail[1]
    val[trail[trail[0] + 1].abs] = 0
    trail[0] -= 1
  conflict

-> wassat_project_starts(jobs, work, rows, head, link, val, trail, infer) (i64[] i64[] i64[] i64[] i64[] i8[] i64[] bool) bool
  assume = i64[4]
  i = 0 ## i64
  while i < work[0]
    p = 24 * i ## i64
    mode = work[6] + 3 * i ## i64
    j = 0 ## i64
    while j < 3
      assume[0] = mode + j
      assume[1] = mode + (j + 1) % 3
      return false unless wassat_project_rup(rows, head, link, val, trail, assume, 2, work)
      j += 1
    assume[0] = -mode
    assume[1] = -mode - 1
    assume[2] = -mode - 2
    return false unless wassat_project_rup(rows, head, link, val, trail, assume, 3, work)
    v = jobs[p] ## i64
    while v <= jobs[p + 1] + 1
      if v < jobs[p + 1]
        assume[0] = v
        assume[1] = -v - 1
        return false unless wassat_project_rup(rows, head, link, val, trail, assume, 2, work)
      offset = v - jobs[p] ## i64
      k = 0 ## i64
      while k < 3
        size = 1 ## i64
        assume[0] = mode + k
        if offset > 0
          assume[size] = 1 - v
          size += 1
        if v <= jobs[p + 1]
          assume[size] = v
          size += 1
        end_at = offset + jobs[p + 9 + k * 5] ## i64
        if end_at > jobs[p + 4] || jobs[p + 2] + end_at > work[1]
          return false unless wassat_project_rup(rows, head, link, val, trail, assume, size, work)
        else
          t = offset ## i64
          while t < end_at
            assume[size] = -(jobs[p + 3] + k * jobs[p + 4] + t)
            return false unless wassat_project_rup(rows, head, link, val, trail, assume, size + 1, work)
            t += 1
          succ = jobs[p + 5] ## i64
          while succ != 0
            q = ctz(succ) * 24 ## i64
            succ &= succ - 1
            early = jobs[q] + jobs[p + 2] + end_at - 1 - jobs[q + 2] ## i64
            next if early < jobs[q]
            assume[size] = early
            unless wassat_project_rup(rows, head, link, val, trail, assume, early > jobs[q + 1] ? size : size + 1, work)
              return false if !infer || work[18] != 0
              # In discovery mode all forward edges start as candidates.
              # A single unproved start/mode removes the entire edge.
              jobs[p + 5] ^= 1 << (q / 24)
        k += 1
      v += 1
    i += 1
  true

# Ordered ternary decision diagrams over mode choices. Terminal IDs are
# 0 and 1. Hashes index candidate nodes, never substitute for equality.
-> wassat_project_node(nodes, index, work, i, a, b, c) (i64[] i32[] i64[] i64 i64 i64 i64) i64
  return -1 if a < 0 || b < 0 || c < 0
  return a if a == b && a == c
  h = (i * 1000003 + a * 49999 + b * 9973 + c * 7919) & 524287 ## i64
  while index[h] != 0
    p = index[h] * 4 ## i64
    return index[h] if nodes[p] == i && nodes[p + 1] == a && nodes[p + 2] == b && nodes[p + 3] == c
    h = (h + 1) & 524287
  v = work[19] ## i64
  return -1 if 4 * v >= nodes.size
  work[19] += 1
  index[h] = v
  nodes[v * 4] = i
  nodes[v * 4 + 1] = a
  nodes[v * 4 + 2] = b
  nodes[v * 4 + 3] = c
  v

-> wassat_project_apply(nodes, index, memo, work, op, a, b) (i64[] i32[] i64[] i64[] i64 i64 i64) i64
  return -1 if a < 0 || b < 0
  return a if a == b
  return op if a == op || b == op
  return b if a == 1 - op
  return a if b == 1 - op
  work[20] += 1
  if (work[20] & 4095) == 0 && clock_ms() >= work[10]
    work[18] = 1
    return -1
  key = (a << 19) | (b << 1) | op ## i64
  h = 2 * ((a * 99991 + b * 49999 + op) & 262143) ## i64
  return memo[h + 1] if memo[h] == key
  level = nodes[4 * a] < nodes[4 * b] ? nodes[4 * a] : nodes[4 * b] ## i64
  first = 0 ## i64
  second = 0 ## i64
  last = 0 ## i64
  j = 1 ## i64
  while j <= 3
    x = nodes[4 * a] == level ? nodes[4 * a + j] : a ## i64
    y = nodes[4 * b] == level ? nodes[4 * b + j] : b ## i64
    last = wassat_project_apply(nodes, index, memo, work, op, x, y)
    return -1 if last < 0
    first = last if j == 1
    second = last if j == 2
    j += 1
  result = wassat_project_node(nodes, index, work, level, first, second, last)
  memo[h] = key
  memo[h + 1] = result
  result

# Each Horn antecedent implies its head. Disjoin the antecedents that
# use only earlier wires to obtain a sufficient condition for the head.
# Check that exceeding either budget entails its forced-false root.
-> wassat_project_budgets(jobs, work, rows, head, link, val, flip, infer) (i64[] i64[] i64[] i64[] i64[] i8[] i8[] bool) bool
  n = work[0] ## i64
  first = work[6] ## i64
  nodes = i64[1048576]
  index = i32[524288]
  memo = i64[524288]
  forced = i64[val.size]
  work[19] = 2
  z = 0 ## i64
  while z < 3 * n
    forced[first + z] = wassat_project_node(nodes, index, work, z / 3, z % 3 == 0 ? 1 : 0, z % 3 == 1 ? 1 : 0, z % 3 == 2 ? 1 : 0)
    z += 1
  # Totalizers number parents after children. Decision diagrams can
  # allocate a parent first, but emit its clauses after the children.
  # In either order only use consequences already established. A
  # missing antecedent weakens the bound and can never strengthen it.
  ordered = flip[work[7]] != 0 || flip[work[8]] != 0
  pos = ordered ? 0 : first + 3 * n ## i64
  limit = work[7] > work[8] ? work[7] : work[8] ## i64
  limit = rows.size - 1 if ordered
  while pos <= limit
    v = pos ## i64
    edge = 0 ## i64
    if ordered
      edge = pos + 1
      v = 0
      j = pos ## i64
      while j < pos + 4 && rows[j] != 0
        v = rows[j] if rows[j] > 0
        j += 1
      pos += 4
      next if v < first + 3 * n
    else
      edge = head[val.size + v]
      pos += 1
    while edge != 0
      p = (edge - 1) & -4 ## i64
      edge = ordered ? 0 : link[edge - 1]
      term = 1 ## i64
      j = p ## i64
      while j < p + 4 && rows[j] != 0
        x = rows[j] ## i64
        j += 1
        next if x == v
        if x > 0 || (!ordered && -x >= v)
          term = 0
          break
        term = wassat_project_apply(nodes, index, memo, work, 0, term, forced[-x])
        return false if term < 0
        break if term == 0
      forced[v] = wassat_project_apply(nodes, index, memo, work, 1, forced[v], term)
      return false if forced[v] < 0
    return false if (pos & 4095) == 0 && clock_ms() >= work[10]
  axis = 0 ## i64
  while axis < 2
    root = work[7 + axis] ## i64
    return false if val[root] != -1
    if infer
      return false unless wassat_project_budget_fit(nodes, forced[root], jobs, work, axis)
    cap = work[4 + axis] ## i64
    bad = i64[cap + 1]
    i = n ## i64
    while i > 0
      i -= 1
      left = cap ## i64
      while left >= 0
        p = 24 * i + 12 + axis ## i64
        a = left - jobs[p] ## i64
        b = left - jobs[p + 5] ## i64
        c = left - jobs[p + 10] ## i64
        bad[left] = wassat_project_node(nodes, index, work, i, a < 0 ? 1 : bad[a], b < 0 ? 1 : bad[b], c < 0 ? 1 : bad[c])
        return false if bad[left] < 0
        left -= 1
    return false if wassat_project_apply(nodes, index, memo, work, 0, bad[cap], forced[root]) != bad[cap]
    axis += 1
  true

# Enumerate antichains in topological order. A resource overload has
# a minimal overloaded subset. For each such subset, prove by unit
# propagation that no slot can contain all its activity literals.
# Compute every price ceiling from scratch on the feasible antichains.
-> wassat_project_patterns(jobs, prices, work, rows, head, link, val, trail, selected, assume, from, depth, mask, a, b) (i64[] i64[] i64[] i64[] i64[] i64[] i8[] i64[] i64[] i64[] i64 i64 i64 i64 i64) bool
  work[17] += 1
  if (work[17] & 255) == 0 && clock_ms() >= work[10]
    work[18] = 1
    return false
  if a > work[2] || b > work[3]
    lo = 0 ## i64
    hi = work[1] ## i64
    j = 0 ## i64
    while j < depth
      z = selected[j] ## i64
      p = 24 * (z / 3) ## i64
      q = p + 9 + (z % 3) * 5 ## i64
      return true if a - jobs[q + 1] > work[2] || b - jobs[q + 2] > work[3]
      lo = jobs[p + 2] if jobs[p + 2] > lo
      hi = jobs[p + 2] + jobs[p + 4] if jobs[p + 2] + jobs[p + 4] < hi
      assume[j] = jobs[p + 3] + (z % 3) * jobs[p + 4] - jobs[p + 2]
      j += 1
    t = lo ## i64
    while t < hi
      j = 0
      while j < depth
        assume[j] += t == lo ? lo : 1
        j += 1
      return false unless wassat_project_rup(rows, head, link, val, trail, assume, depth, work)
      t += 1
    return true
  base = 0 ## i64
  while base < prices.size
    t = 0 ## i64
    while t < work[1]
      sum = 0 ## i64
      j = 0 ## i64
      while j < depth
        pos = base + 82 + selected[j] * WASSAT_PROJECT_TABLE + t ## i64
        sum += prices[pos + 1] - prices[pos]
        j += 1
      prices[base + 17 + t] = sum if sum > prices[base + 17 + t]
      t += 1
    base += work[16]
  i = from ## i64
  while i < work[0]
    if (mask & jobs[24 * i + 7]) == 0
      k = 0 ## i64
      while k < 3
        selected[depth] = i * 3 + k
        p = 24 * i + 9 + k * 5 ## i64
        return false unless wassat_project_patterns(jobs, prices, work, rows, head, link, val, trail, selected, assume,
                                                     i + 1, depth + 1, mask | (1 << i), a + jobs[p + 1], b + jobs[p + 2])
        k += 1
    i += 1
  true

-> wassat_project_index(lits, offs, lens, nv, nc, work, rows, head, link, val, trail, flip) (i64[] i64[] i64[] i64 i64 i64[] i64[] i64[] i64[] i8[] i64[] i8[]) bool
  return false if offs.size < nc || lens.size < nc
  # A positive resource root can mean "allowed". Walk backwards
  # through (child OR !choice OR !parent) to name those nodes by
  # their complements. This is a uniform change of variable polarity
  # on auxiliaries only. Even a wrong guess preserves satisfiability.
  low = work[6] + 3 * work[0] ## i64
  ci = nc ## i64
  while ci > 0
    ci -= 1
    off = offs[ci] ## i64
    len = lens[ci] ## i64
    return false if len < 1 || len > 4 || off < 0 || off + len > lits.size
    last = lits[off + len - 1] ## i64
    return false if last < -nv || last > nv
    if len == 1 && last >= low
      flip[last] = 1
    elsif last < 0 && flip[-last] != 0
      j = 0 ## i64
      while j < len - 1
        x = lits[off + j] ## i64
        flip[x] = 1 if x >= low && x <= nv
        j += 1
  ci = 0
  while ci < nc
    off = offs[ci] ## i64
    len = lens[ci] ## i64
    j = 0 ## i64
    while j < len
      lit = lits[off + j] ## i64
      return false if lit < -nv || lit > nv || lit == 0
      lit = -lit if flip[lit.abs] != 0
      p = 4 * ci + j ## i64
      rows[p] = lit
      link[p] = head[nv + 1 + lit]
      head[nv + 1 + lit] = p + 1
      j += 1
    j = 0
    while j < len
      lit = rows[4 * ci + j] ## i64
      if lit >= work[6] + 3 * work[0]
        k = 0 ## i64
        while k < len
          pos = 4 * ci + k ## i64
          if rows[pos] < 0
            slot = 3 * (nv + 1) + rows[pos] ## i64
            link[4 * nc + pos] = head[slot]
            head[slot] = pos + 1
          k += 1
        break
      j += 1
    if len == 1
      return false unless wassat_project_push(val, trail, rows[4 * ci])
    ci += 1
  return false unless wassat_project_propagate(rows, head, link, val, trail, 0)
  trail[1] = trail[0]
  true

-> wassat_project_verify(lits, offs, lens, nv, nc, jobs, prices, work) (i64[] i64[] i64[] i64 i64 i64[] i64[] i64[]) bool
  rows = i64[nc * 4]
  head = i64[4 * (nv + 1)]
  link = i64[8 * nc]
  val = i8[nv + 1]
  trail = i64[nv + 2]
  flip = i8[nv+1]
  return false unless wassat_project_index(lits, offs, lens, nv, nc, work, rows, head, link, val, trail, flip)
  work[14] = 2
  return false unless wassat_project_starts(jobs, work, rows, head, link, val, trail, false)
  work[14] = 3
  return false unless wassat_project_budgets(jobs, work, rows, head, link, val, flip, false)
  work[14] = 4
  selected = i64[work[0]]
  assume = i64[work[0]]
  return false unless wassat_project_patterns(jobs, prices, work, rows, head, link, val, trail, selected, assume, 0, 0, 0, 0, 0)
  base = 0 ## i64
  while base < prices.size
    t = work[1] ## i64
    while t > 0
      t -= 1
      prices[base + 17 + t] += prices[base + 18 + t]
    base += work[16]
  true

# Parse bounded unsigned decimal fields, never accepting a value that
# could overflow the table dimensions, bit masks or price arithmetic.
-> wassat_project_fields(text, raw) (String i64[]) i64
  count = 0 ## i64
  i = 0 ## i64
  while i < text.size
    if text.byte_at(i) <= 32
      i += 1
      next
    return -1 if count >= raw.size
    x = 0 ## i64
    while i < text.size && text.byte_at(i) > 32
      digit = text.byte_at(i) - 48 ## i64
      return -1 if digit < 0 || digit > 9
      x = 10 * x + digit
      return -1 if x >= 1073741824
      i += 1
    raw[count] = x
    count += 1
  count

-> wassat_project_refute(formula, text, work, deadline, workers)
  nv = formula["nvars"]; nc = formula["flat_ncl"]
  return false if workers < 1 || workers > 12 || work.size < 27 || formula["flat_lits_bits"] == 32 || clock_ms() >= deadline
  return false if nv < 1 || nv > 100000 || nc < 1 || nc > 300000 || text == nil || text.size > 4000000
  # One untrusted library may serve an entire batch. Each proposal must
  # independently pass all the checks. Never combine restrictions, even
  # across two valid projections. The deadline is shared by all attempts.
  proposals = text.split("\n---\n")
  return false if proposals.size > 16
  k = 0
  while k < proposals.size && clock_ms() < deadline
    return true if wassat_project_try(formula, proposals[k], work, deadline, workers)
    k += 1
  false

-> wassat_project_try(formula, text, work, deadline, workers)
  nv = formula["nvars"]; nc = formula["flat_ncl"]
  i = 0
  while i < 27
    work[i] = 0
    i += 1
  fields = i64[text.size < 400000 ? text.size : 400000]
  count = wassat_project_fields(text, fields)
  return false if count < 10
  raw = i64[count]
  i = 0
  while i < count
    raw[i] = fields[i]
    work[i] = raw[i] if i < 10
    i += 1
  n = work[0]
  return false if n < 1 || n > 30 || work[9] < 1 || work[9] > 16
  work[10] = deadline
  work[16] = 82 + 3 * n * WASSAT_PROJECT_TABLE
  jobs = i64[24 * n]
  prices = i64[work[9] * work[16]]
  return false unless wassat_project_load(raw, jobs, prices, work, nv)
  work[14] = 1
  return false unless wassat_project_verify(formula["flat_lits"], formula["flat_offs"], formula["flat_lens"], nv, nc, jobs, prices, work)
  work[14] = 5
  wassat_project_search(jobs, prices, work, workers)
