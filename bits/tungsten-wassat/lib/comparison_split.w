# Split an asserted disjunction of circuit comparisons. One branch has
# the form enable AND (left XOR right), where both sides are conjunctions.
# Cover both values of enable. In its true branch, check the two possible
# disagreements separately, sharing each side's CDCL database across all
# the ways the other side can be false. No conclusion on a partial cover.
use circuit_sweep
use solver
use preprocess

# Returns the enable, the position of the guarded comparison and both
# operands. Only the split heuristic depends on the widths.
-> wassat_cmp_plan(node, args, nv, min_width)
  return nil unless node[3*nv] == -1
  p = node[3*nv+1]
  last = p + node[3*nv+2]
  while p < last
    x = args[p]
    v = x.abs
    if node[3*v+2] == 2 && node[3*v] == (x > 0 ? 1 : -1)
      i = 0
      while i < 2
        y = node[3*v] * args[node[3*v+1]+i]
        if y > 0 && node[3*y] == 2
          a = args[node[3*y+1]]
          b = args[node[3*y+1]+1]
          if a > 0 && b > 0 && node[3*a] == 1 && node[3*b] == 1 && node[3*a+2] >= min_width && node[3*b+2] >= min_width
            return { "enable": node[3*v]*args[node[3*v+1]+1-i],
                     "position": p, "left": a, "right": b }
        i += 1
    p += 1
  nil

# Mark signed roots and expand through OR (including negated AND).
# All representatives and operands precede their uses. The reverse scan
# visits a shared subexpression once per polarity.
-> wassat_cmp_expand(node, args, nv, want) (i64[] i64[] i64 i8[]) i64
  count = 0
  k = 2*nv+1
  while k >= 2
    if want[k] != 0
      v = k >> 1
      s = (k & 1) == 0 ? 1 : -1
      if node[3*v] == -s
        want[k] = 0
        p = node[3*v+1]
        last = p + node[3*v+2]
        while p < last
          x = s*args[p]
          want[2*x.abs + (x < 0 ? 1 : 0)] = 1
          p += 1
      else
        count += 1
    k -= 1
  count

# Retain only definitions feeding the goals and the common assumption.
# Clauses of merged outputs may be dropped: this is a weakening and only
# an UNSAT result is used. Project each retained clause through the proved
# substitution and remove constants, tautologies and repeated literals.
-> wassat_cmp_copy(ls, cs, cl, nc, nv, rep, active, stamp, data, pos, width, meta, deadline) (i64[] i64[] i64[] i64 i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64) bool
  top = nv+1
  c = nc
  while c > 0
    c -= 1
    p = cs[c]
    last = p+cl[c]-1
    if active[ls[last].abs] != 0
      while p < last
        active[rep[ls[p].abs].abs] = 1
        p += 1
  size = 0
  v = 1
  while v <= nv
    if active[v] != 0
      size += 1
      active[v] = size
    v += 1

  m = 0
  w = 0
  c = 0
  while c < nc
    return false if (c & 16383) == 0 && clock_ms() >= deadline
    p = cs[c]
    end_at = p + cl[c]
    c += 1
    next if active[ls[end_at-1].abs] == 0
    start = w
    sat = false
    while p < end_at
      l = wassat_cs_lit(rep, ls[p])
      p += 1
      next if l == -top
      if l == top || stamp[l.abs] == (l > 0 ? -c : c)
        sat = true
        break
      id = l > 0 ? c : -c
      next if stamp[l.abs] == id
      stamp[l.abs] = id
      return false if active[l.abs] < 1 || active[l.abs] > size
      data[w] = wassat_cs_lit(active, l)
      w += 1
    if sat
      w = start
    else
      pos[m] = start
      width[m] = w-start
      m += 1
  pos[m] = w
  meta[0] = size
  meta[1] = m
  meta[2] = w
  true

# Use the incoming wires closest to the current goal as decision hints.
# This index is heuristic. The solver still sees every retained clause.
-> wassat_cmp_promote(solver, data, pos, width, head, link, seen, epoch, goal)
  q = [goal.abs]
  seen[q[0]] = epoch
  i = 0
  while i < q.size && q.size < 512
    c = head[q[i]]
    while c != 0 && q.size < 512
      p = pos[c-1]
      last = p + width[c-1] - 1
      while p < last && q.size < 512
        v = data[p].abs
        if seen[v] != epoch
          seen[v] = epoch
          q.push(v)
        p += 1
      c = link[c]
    i += 1
  solver.promote_control_vars(q)

-> wassat_cmp_check(f, node, args, rep, roots, assume, work, deadline)
  nv = f["nvars"]
  top = nv+1
  return true if assume == -top
  want = i8[2*top+2]
  roots.each -> (x)
    l = wassat_cs_lit(rep, x)
    want[2*l.abs + (l < 0 ? 1 : 0)] = 1
  if want[2*top] != 0
    # The disjunction is true. It remains to refute the common
    # assumption itself, which may still be inconsistent.
    return false if assume == 0 || assume == top
    want = i8[2*top+2]
    want[2*assume.abs + (assume < 0 ? 1 : 0)] = 1
    assume = 0
  count = wassat_cmp_expand(node, args, nv, want)
  return true if count == 0
  work[1] += count
  active = i64[top+1]
  active[assume.abs] = 1 if assume != 0 && assume.abs < top
  k = 2
  while k < 2*top
    active[k >> 1] = 1 if want[k] != 0
    k += 1
  nc = f["flat_ncl"]-1
  stamp = i64[top+1]
  data = i64[f["flat_nlits"]+1]
  pos = i64[nc+2]
  width = i64[nc+1]
  meta = i64[3]
  return false unless wassat_cmp_copy(f["flat_lits"], f["flat_offs"], f["flat_lens"], nc, nv, rep, active, stamp, data, pos, width, meta, deadline)
  n = meta[0]; m = meta[1]
  head = i64[n+1]
  link = i64[m+1]
  c = 0
  while c < m
    if width[c] == 0
      work[2] += count
      return true
    v = data[pos[c]+width[c]-1].abs
    link[c+1] = head[v]
    head[v] = c+1
    c += 1
  if assume != 0 && assume != top
    data[pos[m]] = wassat_cs_lit(active, assume)
    width[m] = 1
    pos[m+1] = pos[m]+1
    m += 1
  reduced = { "nvars": n, "flat_lits": data, "flat_offs": pos, "flat_lens": width,
              "flat_ncl": m, "flat_nlits": pos[m], "clauses": [], "boxed": false }
  solver = Wassat.from_flat_kissat(n, wassat_raw_artifact(reduced, n))
  solver.disable_walk
  solver.disable_inprocess
  solver.enable_focused_only if count > 32
  seen = i64[n+1]
  epoch = 0
  limit = 8000
  before = 0
  decisions = 0
  props = 0
  while count > 0 && limit <= 128000
    k = 2
    while k < 2*top
      if want[k] != 0
        return false if clock_ms() >= deadline
        goal = active[k >> 1]
        goal = 0-goal if (k & 1) != 0
        solver.reset_query
        epoch += 1
        wassat_cmp_promote(solver, data, pos, width, head, link, seen, epoch, goal)
        r = solver.solve_assuming_budget([goal], limit)
        work[3] += r["conflicts"] - before
        work[4] += r["decisions"] - decisions
        work[5] += r["props"] - props
        before = r["conflicts"]
        decisions = r["decisions"]
        props = r["props"]
        return false if r["status"] == 1
        if r["status"] == -1
          solver.reset_query
          solver.add_input_clause([0-goal])
          want[k] = 0
          work[2] += 1
          count -= 1
      k += 1
    limit *= 4
  count == 0

# Work records merges, obligations, completed checks and CDCL counters.
-> wassat_comparison_split(f, deadline, work, min_width = 128)
  return false unless f.has_key?("flat_ncl") && work.size >= 6
  nv = f["nvars"]
  nc = f["flat_ncl"]
  return false if nv < 4 || nv > 800000 || nc < 4 || nc > 3000000 || f["flat_nlits"] > 10000000
  return false if f["flat_lits_bits"] == 32 || clock_ms() >= deadline
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  return false unless cl[nc-1] == 1 && ls[cs[nc-1]] == nv
  return false unless cl[nc-2] >= 3 && ls[cs[nc-2]+cl[nc-2]-1] == -nv
  node = i64[3*nv+6]
  args = i64[f["flat_nlits"]]
  return false unless wassat_cs_decode(ls, cs, cl, nc-1, nv, node, args, deadline)
  plan = wassat_cmp_plan(node, args, nv, min_width)
  return false if plan == nil
  # Keep direct comparisons apart from the large OR trees so their
  # solvers need only make decisions on the relevant parts of the circuit.
  direct = []
  trees = []
  p = node[3*nv+1]
  last = p + node[3*nv+2]
  while p < last
    if p != plan["position"]
      x = args[p]
      if node[3*x.abs] == (x > 0 ? -1 : 1)
        trees.push(x)
      else
        direct.push(x)
    p += 1
  # The guarded term is false when disabled. When enabled, enumerate
  # left & !right and right & !left in addition to the other roots.
  sign = 1
  while sign >= -1
    if sign < 0
      return false unless wassat_cs_decode(ls, cs, cl, nc-1, nv, node, args, deadline)
    rep = i64[nv+2]
    merged = wassat_cs_sweep(node, args, nv, plan["enable"]*sign, rep, deadline)
    return false if merged < 0
    work[0] += merged
    wassat_prof_note("comparison_split control=[sign] merged=[merged]")
    return false unless wassat_cmp_check(f, node, args, rep, direct, 0, work, deadline)
    return false unless wassat_cmp_check(f, node, args, rep, trees, 0, work, deadline)
    wassat_prof_note("comparison_split outputs=[work[2]] conflicts=[work[3]]")
    if sign > 0
      left = plan["left"]
      right = plan["right"]
      return false unless wassat_cmp_check(f, node, args, rep, [0-left], rep[right], work, deadline)
      wassat_prof_note("comparison_split right_implies_left total=[work[2]] conflicts=[work[3]]")
      return false unless wassat_cmp_check(f, node, args, rep, [0-right], rep[left], work, deadline)
      wassat_prof_note("comparison_split left_implies_right total=[work[2]] conflicts=[work[3]]")
    sign -= 2
  true
