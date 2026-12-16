# Exact relaxation for weighted conditional demands. A binary clause
# (label OR leaf) charges one counter input whenever a label is dropped.
# Keep only positive labels. Each demand (-p OR x OR y ...) then needs
# either p dropped, or all labels incompatible with some option dropped.
# Every incompatibility is an actual negative binary in the input.
#
# We may ignore other clauses, but must never add a restriction just
# because the input resembles an encoding. Only return UNSAT or UNKNOWN.
use modulo_totalizer

# Choose a label to keep or drop. Only keeping a label removes options,
# so siblings that drop a label can reuse the same live lists. At most
# 63 labels and 63 options per row fit in positive machine words.
-> wassat_demand_search(weight, order, sets, allow, active, live, m, depth, count, last, undecided, cost, tree) (i64[] i64[] i64[] i64[] i32[] i64[] i64[] i64 i64 i64 i64 i64 u8[]) i64
  # One preorder byte per node. Zero claims a conflict, otherwise
  # record the label and visit both children (keep, then drop).
  node = m[13] ## i64
  if tree.size > 0
    return 0 if node >= tree.size
    m[13] += 1
  return -1 if cost > m[4]
  if (m[9] & 255) == 0 && clock_ms() >= m[0]
    m[11] = 1
    return 0
  m[9] += 1
  rows = m[8] ## i64
  if last >= 0
    base = (depth - 1) * rows ## i64
    dest = base + rows ## i64
    forced = 0 ## i64
    i = 0 ## i64
    kept = 0 ## i64
    while i < count
      s = active[base + i] ## i64
      avail = live[base + i] & allow[last * rows + s] ## i64
      i += 1
      return -1 if avail == 0
      # Any label blocking all options must block the first one. If
      # that option has no undecided blocker, this row is satisfied.
      candidates = sets[64 * s + ctz(avail)] & undecided ## i64
      next if candidates == 0
      while candidates != 0
        bit = candidates & (0 - candidates) ## i64
        candidates ^= bit
        forced |= bit if (avail & allow[ctz(bit) * rows + s]) == 0
      active[dest + kept] = s
      live[dest + kept] = avail
      kept += 1
    count = kept
    undecided ^= forced
    while forced != 0
      cost += weight[ctz(forced)]
      return -1 if cost > m[4]
      m[10] += 1
      forced &= forced - 1
  return 0 if count == 0 || undecided == 0
  i = 0 ## i64
  while i < m[7] && (undecided & (1 << order[i])) == 0
    i += 1
  return 0 if i == m[7]
  x = order[i] ## i64
  rest = undecided ^ (1 << x) ## i64
  tree[node] = x + 1 if tree.size > 0
  return 0 unless wassat_demand_search(weight, order, sets, allow, active, live, m, depth + 1, count, x, rest, cost, tree) == -1
  wassat_demand_search(weight, order, sets, allow, active, live, m, depth, count, -1, rest, cost + weight[x], tree)

-> wassat_demand_rows(lits, offs, lens, nc, base, labels, sets, m) (i64[] i64[] i64[] i64 i64 i64[] i64[] i64[]) bool
  blockers = i64[base + 1]
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 2
      p = offs[ci] ## i64
      a = 0 - lits[p] ## i64
      b = 0 - lits[p + 1] ## i64
      if a > 0 && b > 0 && a <= base && b <= base
        blockers[a] |= labels[b]
        blockers[b] |= labels[a]
    ci += 1
  ci = 0
  while ci < nc
    if (ci & 4095) == 0 && clock_ms() >= m[0]
      return false
    p = offs[ci]
    n = lens[ci] ## i64
    ci += 1
    next if n < 2 || n > 63
    group = 64 * m[8] ## i64
    return false if group + 64 > sets.size
    count = 0 ## i64
    guard = 0 ## i64
    k = 0 ## i64
    while k < n
      v = lits[p + k] ## i64
      if v < 0
        break if guard != 0 || 0 - v > base || labels[0 - v] == 0
        guard = labels[0 - v]
      else
        break if v > base || blockers[v] == 0
        sets[group + count] = blockers[v]
        count += 1
      k += 1
    next if k < n || guard == 0
    sets[group + count] = guard
    count += 1
    # A superset never saves a row that a subset cannot save.
    i = 1 ## i64
    while i < count
      x = sets[group + i] ## i64
      j = i ## i64
      while j > 0 && popcount(sets[group + j - 1]) > popcount(x)
        sets[group + j] = sets[group + j - 1]
        j -= 1
      sets[group + j] = x
      i += 1
    kept = 0 ## i64
    i = 0
    while i < count
      x = sets[group + i]
      j = 0
      while j < kept && (sets[group + j] & x) != sets[group + j]
        j += 1
      if j == kept
        sets[group + kept] = x
        kept += 1
      i += 1
    sets[group + 63] = kept
    m[8] += 1
  m[8] > 0

-> wassat_demand_solve(lits, offs, lens, nv, nc, nl, m, links, tree) (i64[] i64[] i64[] i64 i64 i64 i64[] i64[] u8[]) i64
  return 0 if nv < 4 || nv > 32767 || nc < 4 || nc > 600000
  return 0 if lits.size < nl || offs.size < nc || lens.size < nc
  m[12] = nv
  # A proposed boundary, only. The totalizer verifier must establish
  # a bound on these exact wires before the search can use their cost.
  base = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    if (ci & 4095) == 0 && clock_ms() >= m[0]
      return 0
    n = lens[ci] ## i64
    p = offs[ci] ## i64
    return 0 if n < 1 || n > 4096 || p < 0 || p > nl - n
    j = 0 ## i64
    while j < n
      v = lits[p + j] ## i64
      return 0 if v == 0 || v > nv || v < 0 - nv
      if n > 4
        v = 0 - v if v < 0
        base = v if v > base
      j += 1
    ci += 1
  return 0 if base < 1 || base >= nv - 2
  m[14] = base
  return 0 unless wassat_mod_counter(lits, offs, lens, nc, base, links, m)
  # Count each physical leaf at most once, even if a clause is repeated.
  labels = i64[base + 1]
  weight = i64[63]
  order = i64[63]
  all = 0 ## i64
  i = base + 1 ## i64
  while i <= base + m[5]
    v = links[i]
    if v > 0
      if labels[v] == 0
        return 0 if m[7] >= 63
        labels[v] = 1 << m[7]
        all |= labels[v]
        m[7] += 1
      weight[ctz(labels[v])] += 1
    i += 1
  return 0 if all == 0
  i = 0
  while i < m[7]
    j = i
    while j > 0 && weight[order[j - 1]] < weight[i]
      order[j] = order[j - 1]
      j -= 1
    order[j] = i
    i += 1
  sets = i64[8192 * 64]
  return 0 unless wassat_demand_rows(lits, offs, lens, nc, base, labels, sets, m)
  rows = m[8] ## i64
  active = i32[rows * (m[7] + 1)]
  live = i64[rows * (m[7] + 1)]
  allow = i64[rows * m[7]]
  i = 0
  while i < rows
    if (i & 63) == 0 && clock_ms() >= m[0]
      return 0
    active[i] = i
    j = 0
    while j < sets[64 * i + 63]
      bit = 1 << j ## i64
      live[i] |= bit
      choices = all ^ sets[64 * i + j] ## i64
      while choices != 0
        allow[ctz(choices) * rows + i] |= bit
        choices &= choices - 1
      j += 1
    i += 1
  wassat_demand_search(weight, order, sets, allow, active, live, m, 0, rows, -1, all, 0, tree)

-> wassat_demand_refute(formula, deadline, m, path = nil)
  return 0 if m.size < 16 || formula["flat_lits_bits"] == 32 || deadline <= clock_ms()
  nv = formula["nvars"]
  return 0 if nv < 4 || nv > 32767
  i = 0
  while i < 16
    m[i] = 0
    i += 1
  m[0] = deadline
  links = i64[nv+1]
  tree = u8[path == nil ? 0 : 268435456]
  result = wassat_demand_solve(formula["flat_lits"], formula["flat_offs"], formula["flat_lens"],
    nv, formula["flat_ncl"], formula["flat_nlits"], m, links, tree)
  if path != nil && result == -1
    out = StringBuffer()
    out << "demands 1 [m[14]] [m[5]] [m[2]] [m[3]] [m[4]]\n"
    i = 1
    while i <= m[5]
      out << "[links[m[14]+i]] "
      i += 1
    out << "\n"
    raise "cannot write demand tree" unless write_file(path, out.to_s) && wassat_append_bytes_n(path, tree, m[13])
  result
