# Linear arithmetic by Fourier-Motzkin elimination. Untrusted search; the
# result is a Farkas certificate checked by KKernel.farkas.

+ LinCon
  # Σ coef[v] * v + c0  (rel)  0   where rel ∈ :ge, :gt, :eq
  ro :coef, :c0, :rel, :deriv
  -> new(@coef, @c0, @rel, @deriv)

+ IntCon
  ro :coef, :c0, :rel, :row_id
  -> new(@coef, @c0, @rel, @row_id)

# The same elimination builds either sparse rational multipliers or a
# sequence of integer cuts. The latter must round after each combination.
-> lin_combine(a, qa, b, qb, nth, steps)
  coef = {}
  poly_add_scaled!(coef, a.coef, qa)
  poly_add_scaled!(coef, b.coef, qb)
  c0 = q_add(q_mul(a.c0, qa), q_mul(b.c0, qb))
  rel = :ge
  if (a.rel == :gt && qa[0] > 0) || (b.rel == :gt && qb[0] > 0)
    rel = :gt
  if a.rel == :eq && b.rel == :eq
    rel = :eq
  if steps != nil
    steps.push([:comb, [[a.row_id, qa], [b.row_id, qb]]])
    raw = IntCon.new(coef, c0, rel, nth + steps.size - 1)
    return int_con_tighten(raw, nth, steps)
  deriv = {}
  poly_add_scaled!(deriv, a.deriv, qa)
  poly_add_scaled!(deriv, b.deriv, qb)
  LinCon.new(coef, c0, rel, deriv)

-> lin_contradiction?(c)
  if c.coef.size > 0
    return false
  if c.rel == :eq
    return c.c0[0] != 0
  if c.rel == :gt
    return c.c0[0] <= 0
  c.c0[0] < 0

# Extracts [rel_str, lhs, rhs] for <, ≤, = without intermediate arrays.
-> dest_cmp_rel(t)
  if t.tag == :app && t.a.tag == :app && t.a.a.tag == :const
    op = t.a.a.op
    if op == OP_LT
      return ["<", t.a.b, t.b]
    if op == OP_LE
      return ["≤", t.a.b, t.b]
    if op == OP_EQ
      return ["=", t.a.b, t.b]
  nil

# One declaration can reach the same comparison problem from several tactics
# or diagnostics. Cache polynomials and certificates, never proofs. Replay
# against the current assumptions and trust tags even for identical rows.
+ ArithmeticCache
  -> new
    @entries = {}
    @rows = nil
    @remaining = 4096

  -> search(thms, kind, integer = false)
    key = integer ? 1 : 0
    thms.each -> (th)
      key = (key * 31 + th.concl.h) % HASH_MOD
    entry = @entries[key]
    if entry != nil && entry[0] == kind && entry[1] == integer && entry[2].size == thms.size
      i = 0
      while i < thms.size && tm_eq(entry[2][i], thms[i].concl)
        i += 1
      if i == thms.size
        return entry[3]
    if @rows == nil || @rows.kind != kind || @rows.full?()
      @rows = ArithmeticRows.new(kind)
    # nil includes reaching the search limits. Other solvers and strengthened
    # row sets still get their turn.
    result = integer ? int_fm_certificate(thms, kind, @rows) : fm_certificate(thms, kind, @rows)
    cost = 1 + thms.size + (result == nil ? 0 : result.size)
    if cost <= @remaining && @entries.size < 512
      @remaining -= cost
      @entries[key] = [kind, integer, thms.map(-> (th) th.concl), result]
    result

# Different searches in one theorem often share most of their comparisons.
# Keep the sparse polynomials and their monomial ids together. Row numbers
# and derivations belong to the current search and must always be fresh.
+ ArithmeticRows
  ro :kind
  -> new(@kind)
    @ctx = RingCtx.new(@kind)
    @normalized = {}
    @remaining = 4096

  # Rotate only between searches. A single matrix must use one context.
  -> full?
    @remaining <= 0 || @ctx.monos.size > 2048

  -> row(th, i, integer)
    term = th.concl
    entry = @normalized[term.h]
    if entry == nil || !tm_eq(entry[0], term)
      cmp = dest_cmp_rel(term)
      lhs = ring_norm(cmp[1], @kind, @ctx)
      rhs = ring_norm(cmp[2], @kind, @ctx)
      coef = {}
      poly_add_scaled!(coef, rhs, Q_ONE)
      poly_add_scaled!(coef, lhs, Q_NEG_ONE)
      c0 = coef[0] || Q_ZERO
      coef.delete(0)
      rel = cmp[0] == "<" ? :gt : (cmp[0] == "=" ? :eq : :ge)
      entry = [term, coef, c0, rel]
      if @remaining > 0
        @remaining -= 1 + coef.size
        @normalized[term.h] = entry
    if integer
      return IntCon.new(entry[1], entry[2], entry[3], i)
    deriv = {}
    deriv[i] = Q_ONE
    LinCon.new(entry[1], entry[2], entry[3], deriv)

# thms: comparison theorems at one type. Returns coefficient array or nil.
-> fm_certificate(thms, kind, rows = nil)
  if rows == nil
    rows = ArithmeticRows.new(kind)
  n = thms.size
  cons = Array.new(n)
  i = 0
  while i < n
    cons[i] = rows.row(thms[i], i, false)
    i += 1
  res = fm_solve(cons, 0)
  if res == :limit
    return lp_certificate(cons)
  if res == nil
    return nil
  out = Array.new(n)
  i = 0
  while i < n
    dv = res.deriv[i]
    if dv != nil
      out[i] = dv
    else
      out[i] = Q_ZERO
    i += 1
  # an equality-only contradiction with positive constant: flip sign
  if res.rel == :eq && res.c0[0] > 0
    j = 0
    while j < n
      out[j] = q_neg(out[j])
      j += 1
  out

# In a long chain, independent links can be eliminated in the same round.
# Use only unit pivots occurring in exactly two short rows. Each merge
# replaces two rows with at most one equally short row and preserves the
# integer lattice. Do not use either input in another merge this round.
-> fm_contract_pairs(cons, columns, nth, steps)
  first = {}
  used = {}
  merged = []
  cons.each_with_index -> (row, i)
    if row.coef.size <= 2
      row.coef.each -> (v, q)
        col = columns[v]
        if !used[i] && col[0] + col[1] == 2 && q[0].abs == q[1]
          j = first[v]
          if j == nil
            first[v] = i
          elsif !used[j]
            other = cons[j]
            a = Q_ONE
            b = Q_ONE
            if (q[0] > 0) == (other.coef[v][0] > 0)
              # Only an equality can be subtracted.
              if row.rel == :eq
                a = Q_NEG_ONE
              elsif other.rel == :eq
                b = Q_NEG_ONE
              else
                next
            merged.push(lin_combine(row, a, other, b, nth, steps))
            used[i] = true
            used[j] = true
  if merged.empty?()
    return nil
  cons.each_with_index -> (row, i)
    if !used[i]
      merged.push(row)
  merged

# Both elimination procedures use the same sparse columns. An atom that
# only has lower bounds (or only upper bounds) can satisfy all those rows
# simultaneously. No nonnegative combination can cancel its coefficient,
# so remove the rows in one pass. An equality always permits both signs.
-> fm_choice(cons, rounds, nth, steps)
  integer = steps != nil
  columns = {}
  cons.each -> (row)
    row.coef.each -> (v, q)
      col = columns[v]
      if col == nil
        col = [0, 0, nil]
        columns[v] = col
      if row.rel == :eq
        if col[2] == nil || (integer && q[0].abs < col[2].coef[v][0].abs)
          col[2] = row
      if q[0] > 0
        col[0] += 1
      else
        col[1] += 1
  best = nil
  best_cost = 0
  one_sided = nil
  # Break ties in matrix order, independent of the monomial cache history.
  columns.each -> (v, col)
    eq = col[2]
    if eq == nil && (col[0] == 0 || col[1] == 0)
      if one_sided == nil
        one_sided = {}
      one_sided[v] = true
    else
      cost = col[0] * col[1]
      if eq != nil
        cost = integer ? eq.coef[v][0].abs - 1000000 : -1
      if best == nil || cost < best_cost
        best = v
        best_cost = cost
  if best == nil
    return nil
  if one_sided != nil
    kept = []
    cons.each -> (row)
      discard = false
      row.coef.each -> (v, _q)
        if one_sided[v]
          discard = true
      if !discard
        kept.push(row)
    # Removing a row can expose another one-sided column. Recount before
    # choosing a pivot. Retain original row ids and proof derivations.
    return [nil, kept]
  if columns.size + rounds > 12
    contracted = fm_contract_pairs(cons, columns, nth, steps)
    if contracted != nil
      return [nil, contracted]
  [best, columns[best][2]]

# A contradictory row carries its derivation. No variables left means
# the rational constraints are feasible. Only a cutoff needs simplex.
-> fm_solve(cons, rounds, nth = 0, steps = nil)
  integer = steps != nil
  limit = integer ? 400 : 600
  nc = cons.size
  ci = 0
  while ci < nc
    if lin_contradiction?(cons[ci])
      return cons[ci]
    ci += 1
  if rounds > 12 || (rounds > 0 && nc > limit)
    return :limit
  choice = fm_choice(cons, rounds, nth, steps)
  if choice == nil
    return nil
  v = choice[0]
  if v == nil
    return fm_solve(choice[1], rounds + 1, nth, steps)
  if nc > limit
    return :limit
  out = []
  eqc = choice[1]
  if eqc != nil
    if integer && eqc.coef.size == 2 && eqc.coef[v][0].abs > 1
      pivot = int_unit_pivot(cons, eqc, v)
      cons = pivot[0]
      eqc = pivot[1]
    a = eqc.coef[v]
    ci = 0
    while ci < nc
      c = cons[ci]
      if !(c == eqc)
        cv = c.coef[v]
        if cv != nil
          # c - (c_v / a) * eqc
          q = q_neg(q_div(cv, a))
          comb = lin_combine(c, Q_ONE, eqc, q, nth, steps)
          if lin_contradiction?(comb)
            return comb
          out.push(comb)
        else
          out.push(c)
      ci += 1
    return fm_solve(out, rounds + 1, nth, steps)
  pos = []
  neg = []
  ci = 0
  while ci < nc
    c = cons[ci]
    cv = c.coef[v]
    if cv != nil
      if cv[0] > 0
        pos.push(c)
      else
        neg.push(c)
    else
      out.push(c)
    ci += 1
  np = pos.size
  nn = neg.size
  pi = 0
  while pi < np
    p = pos[pi]
    pv = p.coef[v]
    ni = 0
    while ni < nn
      n = neg[ni]
      comb = lin_combine(p, q_neg(n.coef[v]), n, pv, nth, steps)
      if lin_contradiction?(comb)
        return comb
      out.push(comb)
      ni += 1
    pi += 1
  fm_solve(out, rounds + 1, nth, steps)

# ---------------------------------------------------------------------------
# Complete fallback: the Farkas multipliers as a linear program, solved by an exact two-phase simplex (Bland's rule).

-> q0()
  Q_ZERO

-> q1()
  Q_ONE

-> simplex_init_rc(t, basis, cost, ncol)
  m = t.size
  rc = Array.new(ncol)
  j = 0
  while j < ncol
    rc[j] = cost[j]
    j += 1
  i = 0
  while i < m
    cb = cost[basis[i]]
    if cb[0] != 0
      row = t[i]
      k = 0
      while k < ncol
        rk = row[k]
        if rk[0] != 0
          rc[k] = q_sub(rc[k], q_mul(cb, rk))
        k += 1
    i += 1
  i = 0
  while i < m
    rc[basis[i]] = Q_ZERO
    i += 1
  rc

# min c·x  s.t.  A x = b, x ≥ 0 (b ≥ 0). Returns [x, value] or nil (infeasible, or too many pivots).
-> simplex_min(a, b, c, nv)
  m = a.size
  ncol = nv + m
  t = Array.new(m)
  rhs = Array.new(m)
  basis = Array.new(m)
  in_basis = Array.new(ncol, false)
  i = 0
  while i < m
    row = Array.new(ncol, Q_ZERO)
    ai = a[i]
    j = 0
    while j < nv
      row[j] = ai[j]
      j += 1
    row[nv + i] = Q_ONE
    t[i] = row
    rhs[i] = b[i]
    basis[i] = nv + i
    in_basis[nv + i] = true
    i += 1
  cost1 = Array.new(ncol, Q_ZERO)
  j = nv
  while j < ncol
    cost1[j] = Q_ONE
    j += 1
  if !simplex_run(t, rhs, basis, in_basis, cost1, ncol, ncol)
    return nil
  v1 = Q_ZERO
  i = 0
  while i < m
    v1 = q_add(v1, q_mul(cost1[basis[i]], rhs[i]))
    i += 1
  if v1[0] > 0
    return nil
  # drive zero-level artificials out of the basis where possible
  i = 0
  while i < m
    if basis[i] >= nv
      row_i = t[i]
      j = 0
      while j < nv
        if row_i[j][0] != 0
          simplex_pivot(t, rhs, basis, in_basis, nil, i, j, ncol)
          break
        j += 1
    i += 1
  cost2 = Array.new(ncol, Q_ZERO)
  j = 0
  while j < nv
    cost2[j] = c[j]
    j += 1
  if !simplex_run(t, rhs, basis, in_basis, cost2, ncol, nv)
    return nil
  x = Array.new(nv, Q_ZERO)
  val = Q_ZERO
  i = 0
  while i < m
    bi = basis[i]
    if bi < nv
      x[bi] = rhs[i]
      val = q_add(val, q_mul(c[bi], rhs[i]))
    i += 1
  [x, val]

-> simplex_pivot(t, rhs, basis, in_basis, rc, r, j, ncol)
  row_r = t[r]
  p = row_r[j]
  nz_k = []
  nz_v = []
  if !(p[0] == 1 && p[1] == 1)
    inv_p = q_div(Q_ONE, p)
    k = 0
    while k < ncol
      rk = row_r[k]
      if rk[0] != 0
        nv = q_mul(rk, inv_p)
        row_r[k] = nv
        nz_k.push(k)
        nz_v.push(nv)
      k += 1
    if rhs[r][0] != 0
      rhs[r] = q_mul(rhs[r], inv_p)
  else
    k = 0
    while k < ncol
      rk = row_r[k]
      if rk[0] != 0
        nz_k.push(k)
        nz_v.push(rk)
      k += 1
  nnz = nz_k.size
  rhs_r = rhs[r]
  rhs_r_nz = rhs_r[0] != 0
  m = t.size
  i = 0
  while i < m
    if i != r
      row_i = t[i]
      f = row_i[j]
      if f[0] != 0
        idx = 0
        while idx < nnz
          col = nz_k[idx]
          row_i[col] = q_sub(row_i[col], q_mul(f, nz_v[idx]))
          idx += 1
        if rhs_r_nz
          rhs[i] = q_sub(rhs[i], q_mul(f, rhs_r))
    i += 1
  if rc != nil
    rcj = rc[j]
    if rcj[0] != 0
      idx = 0
      while idx < nnz
        col = nz_k[idx]
        rc[col] = q_sub(rc[col], q_mul(rcj, nz_v[idx]))
        idx += 1
      rc[j] = Q_ZERO
  old_b = basis[r]
  in_basis[old_b] = false
  basis[r] = j
  in_basis[j] = true
  0

# Bland's rule; columns ≥ allowed may not enter. Returns false when unbounded or out of pivots.
-> simplex_run(t, rhs, basis, in_basis, cost, ncol, allowed)
  m = t.size
  rc = simplex_init_rc(t, basis, cost, ncol)
  iter = 0
  while iter < 5000
    iter += 1
    enter = -1
    j = 0
    while j < allowed
      if !in_basis[j] && rc[j][0] < 0
        enter = j
        break
      j += 1
    if enter < 0
      return true
    leave = -1
    best = nil
    i = 0
    while i < m
      te = t[i][enter]
      if te[0] > 0
        ratio = q_div(rhs[i], te)
        if leave < 0
          leave = i
          best = ratio
        else
          cmpv = q_cmp(ratio, best)
          if cmpv < 0 || (cmpv == 0 && basis[i] < basis[leave])
            leave = i
            best = ratio
      i += 1
    if leave < 0
      return false
    simplex_pivot(t, rhs, basis, in_basis, rc, leave, enter, ncol)
  false

# cons: LinCon list. Returns per-constraint weights or nil.
-> lp_certificate(cons)
  atoms = {}
  nc = cons.size
  ci = 0
  while ci < nc
    cons[ci].coef.each -> (v, _qv)
      atoms[v] = true
    ci += 1
  vlist = atoms.keys
  # columns: one per ≥/> constraint, two (y⁺, y⁻) per equality
  colcon = []
  colsign = []
  i = 0
  while i < nc
    colcon.push(i)
    colsign.push(1)
    if cons[i].rel == :eq
      colcon.push(i)
      colsign.push(-1)
    i += 1
  nv = colcon.size
  nv_vars = vlist.size
  rows = Array.new(nv_vars + 1)
  b = Array.new(nv_vars + 1, Q_ZERO)
  vi = 0
  while vi < nv_vars
    v = vlist[vi]
    row = Array.new(nv, Q_ZERO)
    j = 0
    while j < nv
      cf = cons[colcon[j]].coef[v]
      if cf != nil
        if colsign[j] > 0
          row[j] = cf
        else
          row[j] = q_neg(cf)
      j += 1
    rows[vi] = row
    vi += 1
  rows[nv_vars] = Array.new(nv, Q_ONE)
  b[nv_vars] = Q_ONE
  c0 = Array.new(nv)
  j = 0
  while j < nv
    k0 = cons[colcon[j]].c0
    if colsign[j] > 0
      c0[j] = k0
    else
      c0[j] = q_neg(k0)
    j += 1
  res = simplex_min(rows, b, c0, nv)
  if res == nil
    return nil
  y = res[0]
  if res[1][0] > 0
    return nil
  if res[1][0] == 0
    # At zero the certificate needs positive weight on a strict row. Only
    # optimize a second time if such a row exists and the first optimum
    # did not already use one.
    strict = false
    used = false
    cg = Array.new(nv, Q_ZERO)
    j = 0
    while j < nv
      if cons[colcon[j]].rel == :gt
        strict = true
        cg[j] = Q_NEG_ONE
        if y[j][0] > 0
          used = true
          break
      j += 1
    if !strict
      return nil
    if !used
      res2 = simplex_min(rows + [c0], b + [Q_ZERO], cg, nv)
      if res2 == nil || res2[1][0] >= 0
        return nil
      y = res2[0]
  w = Array.new(nc, Q_ZERO)
  j = 0
  while j < nv
    idx = colcon[j]
    if colsign[j] > 0
      w[idx] = q_add(w[idx], y[j])
    else
      w[idx] = q_sub(w[idx], y[j])
    j += 1
  w

# ---------------------------------------------------------------------------
# Integer Chvátal-Gomory cutting-plane search for ℕ and ℤ.
# Emits a DAG of [:comb, ...] and [:div, ...] steps checked by KKernel.int_farkas.

# Solving a*x + b*y = k for x by division would lose the condition
# b*y ≡ k (mod a). Tightening made a,b coprime. Choose a*u + b*v = 1
# and change coordinates to X = a*x + b*y, Y = -v*x + u*y. This gives
# a unit pivot and preserves coefficient gcds (determinant 1), so every
# combination and division replays on the original rows in the kernel.
-> int_unit_pivot(cons, eqc, x)
  ids = eqc.coef.keys
  y = ids[0] == x ? ids[1] : ids[0]
  a = eqc.coef[x][0]
  b = eqc.coef[y][0]
  u = a.invmod(b.abs)
  v = int_fdiv(zsub(1, zmul(a, u)), b)
  out = []
  pivot = nil
  cons.each -> (row)
    if row.coef[x] == nil && row.coef[y] == nil
      out.push(row)
    else
      r = (row.coef[x] || Q_ZERO)[0]
      s = (row.coef[y] || Q_ZERO)[0]
      cx = zadd(zmul(r, u), zmul(s, v))
      cy = zsub(zmul(s, a), zmul(r, b))
      coef = {}
      row.coef.each -> (id, q)
        if id != x && id != y
          coef[id] = q
      if cx != 0
        coef[x] = [cx, 1]
      if cy != 0
        coef[y] = [cy, 1]
      changed = IntCon.new(coef, row.c0, row.rel, row.row_id)
      if row == eqc
        pivot = changed
      out.push(changed)
  [out, pivot]

-> int_con_tighten(c, nth, steps)
  if c.coef.size == 0
    return c
  lcm_d = 1
  c.coef.each -> (_v, qv)
    if qv[1] > 1
      lcm_d = zmul(int_fdiv(lcm_d, int_gcd(lcm_d, qv[1])), qv[1])
  cur = c
  if lcm_d > 1
    q_sc = [lcm_d, 1]
    ncoef = {}
    cur.coef.each -> (v, qv)
      ncoef[v] = q_mul(qv, q_sc)
    nc0 = q_mul(cur.c0, q_sc)
    steps.push([:comb, [[cur.row_id, q_sc]]])
    cur = IntCon.new(ncoef, nc0, cur.rel, nth + steps.size - 1)
  g = 0
  cur.coef.each -> (_v, qv)
    av = qv[0] < 0 ? zsub(0, qv[0]) : qv[0]
    g = g == 0 ? av : int_gcd(g, av)
  if cur.rel == :eq
    if cur.c0[1] != 1 || int_fmod(cur.c0[0], g) != 0
      steps.push([:div, cur.row_id])
      return IntCon.new({}, Q_NEG_ONE, :ge, nth + steps.size - 1)
    if g > 1
      steps.push([:div, cur.row_id])
      dcoef = {}
      cur.coef.each -> (v, qv)
        dcoef[v] = [int_fdiv(qv[0], g), 1]
      dc0 = cur.c0[0] == 0 ? Q_ZERO : [int_fdiv(cur.c0[0], g), 1]
      return IntCon.new(dcoef, dc0, :eq, nth + steps.size - 1)
    return cur
  if g > 1 || cur.c0[1] > 1 || cur.rel == :gt
    steps.push([:div, cur.row_id])
    denom = zmul(cur.c0[1], g)
    num_adj = cur.rel == :gt ? zsub(cur.c0[0], 1) : cur.c0[0]
    fc = int_fdiv(num_adj, denom)
    dcoef = {}
    cur.coef.each -> (v, qv)
      dcoef[v] = [int_fdiv(qv[0], g), 1]
    dc0 = fc == 0 ? Q_ZERO : [fc, 1]
    return IntCon.new(dcoef, dc0, :ge, nth + steps.size - 1)
  cur

-> int_fm_certificate(thms, kind, rows = nil)
  if !(kind == "nat" || kind == "int")
    return nil
  if rows == nil
    rows = ArithmeticRows.new(kind)
  nth = thms.size
  steps = []
  cons = Array.new(nth)
  i = 0
  while i < nth
    raw = rows.row(thms[i], i, true)
    cons[i] = int_con_tighten(raw, nth, steps)
    if lin_contradiction?(cons[i])
      res0 = cons[i]
      if res0.row_id < nth
        w0 = (res0.rel == :eq && res0.c0[0] > 0) ? Q_NEG_ONE : Q_ONE
        steps.push([:comb, [[res0.row_id, w0]]])
      return steps
    i += 1
  res = fm_solve(cons, 0, nth, steps)
  if res == nil || res == :limit
    return nil
  if res.row_id < nth
    w = (res.rel == :eq && res.c0[0] > 0) ? Q_NEG_ONE : Q_ONE
    steps.push([:comb, [[res.row_id, w]]])
  elsif res.row_id != nth + steps.size - 1
    steps.push([:comb, [[res.row_id, Q_ONE]]])
  steps
