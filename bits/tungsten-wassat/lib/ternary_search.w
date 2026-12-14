# Bounded DPLL for compact 3-CNFs. For each signed literal store a
# contiguous list of pairs from its clauses. Only pairs whose third
# literal just became false need propagation. There is no mutable clause
# state to restore on return from a failed branch.
#
# Literal 2*i means variable i+1, 2*i+1 its negation. An entry in truth
# is set iff that literal is on the trail. Work counters are trail length,
# nodes, decisions, propagations, conflicts, deadline and expiry.
-> wassat_tri_propagate(head, pairs, truth, trail, work, lit) (i64[] i64[] i8[] i64[] i64[] i64) bool
  q = work[0] ## i64
  trail[q] = lit
  truth[lit] = 1
  work[0] += 1
  while q < work[0]
    x = trail[q] ^ 1 ## i64
    q += 1
    work[3] += 1
    p = head[x] ## i64
    last = head[x + 1] ## i64
    while p < last
      a = pairs[p] ## i64
      b = pairs[p + 1] ## i64
      p += 2
      next if truth[a] != 0 || truth[b] != 0
      if truth[a ^ 1] != 0
        return false if truth[b ^ 1] != 0
        truth[b] = 1
        trail[work[0]] = b
        work[0] += 1
      elsif truth[b ^ 1] != 0
        truth[a] = 1
        trail[work[0]] = a
        work[0] += 1
  true

# Favor variables whose two polarities both occur in short residual
# clauses. At a propagation fixed point an unassigned literal can have
# at most one false partner in each unsatisfied clause.
-> wassat_tri_weight(head, pairs, truth, x) (i64[] i64[] i8[] i64) i64
  weight = 1 ## i64
  p = head[x] ## i64
  last = head[x + 1] ## i64
  while p < last
    a = pairs[p] ## i64
    b = pairs[p + 1] ## i64
    if truth[a] == 0 && truth[b] == 0
      weight += 1 + 10 * (truth[a ^ 1] + truth[b ^ 1])
    p += 2
  weight

-> wassat_tri_dfs(head, pairs, truth, trail, work) (i64[] i64[] i8[] i64[] i64[]) i64
  if (work[1] & 255) == 0 && work[5] > 0 && clock_ms() >= work[5]
    work[6] = 1
    return 0
  work[1] += 1
  mark = work[0] ## i64
  return 1 if mark == trail.size
  best = 0 ## i64
  pick = 0 ## i64
  x = 0 ## i64
  while x < truth.size
    if truth[x] == 0 && truth[x + 1] == 0
      score = wassat_tri_weight(head, pairs, truth, x) * wassat_tri_weight(head, pairs, truth, x + 1) ## i64
      if score > best
        best = score
        pick = x
    x += 2
  branch = 0 ## i64
  while branch < 2
    work[2] += 1
    if wassat_tri_propagate(head, pairs, truth, trail, work, pick + branch)
      result = wassat_tri_dfs(head, pairs, truth, trail, work)
      return result if result != -1
    else
      work[4] += 1
    while work[0] > mark
      work[0] -= 1
      truth[trail[work[0]]] = 0
    branch += 1
  -1

-> wassat_tri_decode(lits, offs, lens, nv, nc, nl, head, pairs) (i64[] i64[] i64[] i64 i64 i64 i64[] i64[]) bool
  return false if nl != 3 * nc || lits.size < nl || offs.size < nc || lens.size < nc
  ids = i64[nl]
  i = 0 ## i64
  while i < nc
    off = offs[i] ## i64
    return false if lens[i] != 3 || off < 0 || off > nl - 3
    j = 0 ## i64
    while j < 3
      lit = lits[off + j] ## i64
      return false if lit == 0 || lit > nv || lit < 0 - nv
      id = lit > 0 ? 2 * lit - 2 : 0 - 2 * lit - 1 ## i64
      k = 0 ## i64
      while k < j
        return false if ids[3 * i + k] / 2 == id / 2
        k += 1
      ids[3 * i + j] = id
      head[id + 1] += 2
      j += 1
    i += 1
  cursor = i64[2 * nv]
  i = 0
  while i < 2 * nv
    head[i + 1] += head[i]
    cursor[i] = head[i]
    i += 1
  i = 0
  while i < nl
    j = 0
    while j < 3
      id = ids[i + j]
      p = cursor[id] ## i64
      pairs[p] = ids[i + (j + 1) % 3]
      pairs[p + 1] = ids[i + (j + 2) % 3]
      cursor[id] += 2
      j += 1
    i += 3
  true

-> wassat_ternary_search(formula, deadline)
  work = i64[7]
  work[5] = deadline
  result = { "status": 0, "model": [], "work": work }
  return result if formula["flat_lits_bits"] == 32
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return result if nv < 3 || nv > 512 || nc < 1 || nc > 8192
  head = i64[2 * nv + 1]
  pairs = i64[6 * nc]
  return result unless wassat_tri_decode(formula["flat_lits"], formula["flat_offs"], formula["flat_lens"],
    nv, nc, formula["flat_nlits"], head, pairs)
  truth = i8[2 * nv]
  status = wassat_tri_dfs(head, pairs, truth, i64[nv], work)
  if status == 1
    model = []
    v = 1
    while v <= nv
      model.push(truth[2 * v - 2] != 0 ? v : 0 - v)
      v += 1
    return result unless wassat_model_satisfies?(formula, model)
    result["model"] = model
  result["status"] = status
  result
