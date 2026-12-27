# Linear arithmetic by Fourier-Motzkin elimination. Untrusted search; the
# result is a Farkas certificate checked by KKernel.farkas.

use core/blas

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
  c.coef.empty?() && lin_excludes_zero?(c)

-> lin_excludes_zero?(c)
  if c.rel == :eq
    return c.c0[0] != 0
  if c.rel == :gt
    return c.c0[0] <= 0
  c.c0[0] < 0

# Assigning zero to every monomial can rule out a certificate in this
# linear relaxation. It says nothing about the original nonlinear goal.
-> lin_zero_feasible?(cons)
  i = 0
  while i < cons.size
    if lin_excludes_zero?(cons[i])
      return false
    i += 1
  true

-> cmp_rel?(t)
  op = binop_opcode(t)
  op == OP_LT || op == OP_LE || op == OP_EQ

# Extracts [rel_str, lhs, rhs] for callers that need all three.
-> dest_cmp_rel(t)
  if cmp_rel?(t)
    return [t.a.a.name, t.a.b, t.b]
  nil

# One declaration can reach the same comparison problem from several tactics
# or diagnostics. Cache polynomials and certificates, never proofs. Replay
# against the current assumptions and trust tags even for identical rows.
+ ArithmeticCache
  ro :unchanged

  -> new
    @entries = {}
    @misses = nil
    @unchanged = nil
    @miss_budget = 1024
    @rows = nil
    @remaining = 4096

  -> rows_for(kind)
    if @rows == nil || @rows.kind != kind || @rows.full?()
      @rows = ArithmeticRows.new(kind)
    @rows

  -> row_key(thms, seed)
    key = seed
    thms.each -> (th)
      key = (key * 31 + th.concl.h) % HASH_MOD
    key

  -> same_rows?(terms, thms)
    if terms.size != thms.size
      return false
    i = 0
    while i < terms.size
      if !tm_eq(terms[i], thms[i].concl)
        return false
      i += 1
    true

  # Remember only exhausted attempts, before simplification and nonlinear
  # expansion. The goal guides relevance selection and row order affects
  # bounded search. A hash match alone cannot rule out another attempt.
  -> missed?(key, goal, thms, mode)
    if @misses == nil
      return false
    entry = @misses[key]
    entry != nil && entry[0] == mode && tm_eq(entry[1], goal) && same_rows?(entry[2], thms)

  -> record_miss(key, goal, thms, mode)
    cost = 2 + thms.size
    if cost <= @miss_budget
      if @misses == nil
        @misses = {}
        @unchanged = Array.new(256)
      @miss_budget -= cost
      @misses[key] = [mode, goal, thms.map(-> (th) th.concl)]

  -> search(thms, kind, integer = false)
    key = row_key(thms, integer ? 1 : 0)
    entry = @entries[key]
    if entry != nil && entry[0] == kind && entry[1] == integer && same_rows?(entry[2], thms)
      return entry[3]
    rows = rows_for(kind)
    # nil includes reaching the search limits. Other solvers and strengthened
    # row sets still get their turn.
    result = integer ? int_fm_certificate(thms, kind, rows) : fm_certificate(thms, kind, rows)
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

  # A normalized unit bound can have a constant on either side, e.g.
  # x + 1 ≤ 4. Recover the actual atom for a proof by cases on x.
  -> fill_atoms(terms)
    @ctx.atoms.each -> (_hash, bucket)
      bucket.each -> (pair)
        term = pair[0]
        v = @ctx.atom_mono(term)
        if terms.has_key?(v)
          terms[v] = term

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

# A dense system can have a unique way to cancel the final comparison.
# Fix its multiplier at one and ask LAPACK for the other columns' weights.
# A floating-point result is a proposal only. Require exact cancellation
# before returning it, so a rounding error never displaces exact search.
-> dense_certificate(cons)
  n = cons.size - 1
  nonzero = 0
  cons.each -> (row) nonzero += row.coef.size
  if nonzero < 4 * n
    return nil
  atoms = {}
  cons.each -> (row)
    row.coef.each -> (v, q)
      if q[0].abs > 4503599627370496 || q[1] > 4503599627370496
        return nil
      if !atoms.has_key?(v)
        if atoms.size >= 4 * n
          return nil
        atoms[v] = atoms.size
  m = atoms.size
  if m < n || 8 * nonzero < m * n
    return nil
  begin
    # DGELSY expects column-major storage and overwrites both buffers.
    a = f64_array(m * n)
    b = f64_array(m)
    cons.each_with_index -> (row, j)
      row.coef.each -> (v, q)
        value = q[0].to_f / q[1].to_f
        if j == n
          b[atoms[v]] = -value
        else
          a[j*m + atoms[v]] = value
    if lapack_least_squares(a, b, m, n) != n
      return nil
    weights = []
    total = {}
    constant = Q_ZERO
    strict = false
    cons.each_with_index -> (row, j)
      weight = j == n ? Q_ONE : small_rational_weight(b[j])
      if weight == nil || (weight[0] < 0 && row.rel != :eq)
        return nil
      weights.push(weight)
      if weight[0] != 0
        poly_add_scaled!(total, row.coef, weight)
        constant = q_add(constant, q_mul(weight, row.c0))
        if row.rel == :gt
          strict = true
    if total.empty?() && (constant[0] < 0 || (constant[0] == 0 && strict))
      return weights
  rescue unavailable
    return nil
  nil

-> small_rational_weight(x)
  if !(x >= ~-1000000.0 && x <= ~1000000.0)
    return nil
  d = 1
  while d <= 32
    scaled = x * d.to_f
    num = scaled.round
    if (scaled - num.to_f).abs < ~0.0000001
      return q_make(num, d)
    d += 1
  nil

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
  if lin_zero_feasible?(cons)
    return nil
  if n >= 13 && n <= 257
    direct = dense_certificate(cons)
    if direct != nil
      return direct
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
  has_pivot = false
  one_sided = nil
  # Break ties in matrix order, independent of the monomial cache history.
  columns.each -> (v, col)
    eq = col[2]
    if eq == nil && (col[0] == 0 || col[1] == 0)
      if one_sided == nil
        one_sided = {}
      one_sided[v] = true
    elsif eq != nil
      # Substitute equations before projecting inequalities, even for
      # coefficients larger than any plausible matrix size.
      cost = integer ? eq.coef[v][0].abs : 0
      if !has_pivot || cost < best_cost
        has_pivot = true
        best = v
        best_cost = cost
    elsif !has_pivot && (best == nil || col[0] * col[1] < best_cost)
      best = v
      best_cost = col[0] * col[1]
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
  [best, columns[best][2], columns]

# A hash hit is only a candidate. Coefficients are reduced rationals and
# the sparse rows need not list their variables in the same order.
-> fm_same_terms(a, b, opposite)
  if a.size != b.size
    return false
  a.each -> (v, q)
    r = b[v]
    if r == nil || q[1] != r[1] || q[0] != (opposite ? zsub(0, r[0]) : r[0])
      return false
  true

# Keep the strongest bound per coefficient vector before forming products
# of upper and lower bounds. Smaller constants are stronger in p + c ≥ 0.
# Always keep an original row, including its proof and strictness.
-> fm_bounds(cons, integer)
  kept = []
  index = {}
  has_eq = false
  cons.each -> (row)
    if row.coef.empty?()
      next
    if row.rel == :eq
      has_eq = true
      kept.push(row)
      next
    # Commutative in the entries, with opposite rows in opposite slots.
    h = 0
    row.coef.each -> (v, q)
      h = (h + ((v * v + 31) % HASH_MOD) * (q[0] % HASH_MOD)) % HASH_MOD
    if h < 0
      h += HASH_MOD
    bucket = index[h]
    if bucket == nil
      bucket = []
      index[h] = bucket
    i = nil
    bucket.each -> (candidate)
      if fm_same_terms(kept[candidate].coef, row.coef, false)
        i = candidate
        break
    if i != nil
      cmp = q_cmp(row.c0, kept[i].c0)
      if cmp < 0 || (cmp == 0 && row.rel == :gt && kept[i].rel != :gt)
        kept[i] = row
    else
      bucket.push(kept.size)
      kept.push(row)
  # Opposite primitive integer rows either conflict immediately or fix
  # an expression when their constants sum to zero. Keep both proofs.
  if integer && !has_eq
    fixed = nil
    index.each -> (h, bucket)
      opposite = index[h == 0 ? 0 : HASH_MOD - h]
      if opposite != nil
        bucket.each -> (i)
          opposite.each -> (j)
            if i < j && fm_same_terms(kept[i].coef, kept[j].coef, true)
              gap = zadd(kept[i].c0[0], kept[j].c0[0])
              if gap < 0
                return [kept, [i, j]]
              if gap == 0 && fixed == nil
                fixed = [i, j]
    return [kept, fixed]
  [kept, nil]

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
  fixed = nil
  if nc >= 16 || integer
    bounds = fm_bounds(cons, integer)
    cons = bounds[0]
    fixed = bounds[1]
    nc = cons.size
    if fixed != nil && zadd(cons[fixed[0]].c0[0], cons[fixed[1]].c0[0]) < 0
      return lin_combine(cons[fixed[0]], Q_ONE, cons[fixed[1]], Q_ONE, nth, steps)
  choice = fm_choice(cons, rounds, nth, steps)
  if choice == nil
    return nil
  v = choice[0]
  if v == nil
    return fm_solve(choice[1], rounds + 1, nth, steps)
  if nc > limit
    return :limit
  eqc = choice[1]
  if fixed != nil
    eqc = cons[fixed[0]]
    v = eqc.coef.keys[0]
  if eqc != nil
    out = []
    if integer && eqc.coef[v][0].abs > 1
      pivot = int_unit_pivot(cons, eqc, v)
      cons = pivot[0]
      eqc = pivot[1]
    reverse = fixed == nil ? nil : cons[fixed[1]]
    a = eqc.coef[v]
    ci = 0
    while ci < nc
      c = cons[ci]
      if c != eqc && c != reverse
        cv = c.coef[v]
        if cv != nil
          # c - (c_v / a) * eqc
          q = q_neg(q_div(cv, a))
          if reverse != nil && q[0] < 0
            comb = lin_combine(c, Q_ONE, reverse, q_neg(q), nth, steps)
          else
            comb = lin_combine(c, Q_ONE, eqc, q, nth, steps)
          if lin_contradiction?(comb)
            return comb
          out.push(comb)
        else
          out.push(c)
      ci += 1
    return fm_solve(out, rounds + 1, nth, steps)
  mark = integer ? steps.size : 0
  projected = fm_project(cons, v, nth, steps, limit)
  if projected == nil
    return :limit
  result = fm_solve(projected, rounds + 1, nth, steps)
  if result == nil && integer && choice[2].size == 2 && nc <= 32
    # Discard only the speculative proof steps from this projection.
    while steps.size > mark
      steps.pop
    ids = choice[2].keys
    return int_plane_cut(cons, ids[0], ids[1], nth, steps)
  result

-> fm_project(cons, v, nth, steps, limit = nil)
  out = []
  pos = []
  neg = []
  nc = cons.size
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
  # The next round cannot use an oversized projection. Integer rows
  # are primitive, so fm_bounds already checked every pair that could
  # cancel to a constant. The rational solver can go straight to simplex.
  if limit != nil && np * nn + out.size > limit
    return nil
  pi = 0
  while pi < np
    p = pos[pi]
    pv = p.coef[v]
    ni = 0
    while ni < nn
      n = neg[ni]
      comb = lin_combine(p, q_neg(n.coef[v]), n, pv, nth, steps)
      if lin_contradiction?(comb)
        return [comb]
      out.push(comb)
      ni += 1
    pi += 1
  out

# ---------------------------------------------------------------------------
# Complete fallback: the Farkas multipliers as a linear program, solved by an exact two-phase simplex (Bland's rule).

-> q0()
  Q_ZERO

-> q1()
  Q_ONE

-> simplex_init_rc(t, basis, cost, ncol, rc)
  m = t.size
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
  # Only the column numbers and membership flags are machine values.
  # Reuse the same pivot list and reduced costs through both phases.
  basis = u32[m]
  in_basis = bool[ncol]
  nz = u32[ncol]
  rc = Array.new(ncol)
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
  cost = Array.new(ncol, Q_ZERO)
  j = nv
  while j < ncol
    cost[j] = Q_ONE
    j += 1
  if !simplex_run(t, rhs, basis, in_basis, cost, ncol, ncol, rc, nz)
    return nil
  v1 = Q_ZERO
  i = 0
  while i < m
    v1 = q_add(v1, q_mul(cost[basis[i]], rhs[i]))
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
          simplex_pivot(t, rhs, basis, in_basis, nil, i, j, ncol, nz)
          break
        j += 1
    i += 1
  j = 0
  while j < ncol
    cost[j] = j < nv ? c[j] : Q_ZERO
    j += 1
  if !simplex_run(t, rhs, basis, in_basis, cost, ncol, nv, rc, nz)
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

-> simplex_pivot(t, rhs, basis, in_basis, rc, r, j, ncol, nz)
  row_r = t[r]
  p = row_r[j]
  # The normalized pivot row stays unchanged while eliminating the other
  # rows. Read its coefficients directly instead of copying them per pivot.
  nnz = 0
  unit_pivot = p[0] == 1 && p[1] == 1
  inv_p = unit_pivot ? nil : q_div(Q_ONE, p)
  k = 0
  while k < ncol
    rk = row_r[k]
    if rk[0] != 0
      if !unit_pivot
        row_r[k] = q_mul(rk, inv_p)
      nz[nnz] = k
      nnz += 1
    k += 1
  if !unit_pivot && rhs[r][0] != 0
    rhs[r] = q_mul(rhs[r], inv_p)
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
          col = nz[idx]
          row_i[col] = q_sub(row_i[col], q_mul(f, row_r[col]))
          idx += 1
        if rhs_r_nz
          rhs[i] = q_sub(rhs[i], q_mul(f, rhs_r))
    i += 1
  if rc != nil
    rcj = rc[j]
    if rcj[0] != 0
      idx = 0
      while idx < nnz
        col = nz[idx]
        rc[col] = q_sub(rc[col], q_mul(rcj, row_r[col]))
        idx += 1
      rc[j] = Q_ZERO
  old_b = basis[r]
  in_basis[old_b] = false
  basis[r] = j
  in_basis[j] = true
  0

# Bland's rule; columns ≥ allowed may not enter. Returns false when unbounded or out of pivots.
-> simplex_run(t, rhs, basis, in_basis, cost, ncol, allowed, rc, nz)
  m = t.size
  simplex_init_rc(t, basis, cost, ncol, rc)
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
    simplex_pivot(t, rhs, basis, in_basis, rc, leave, enter, ncol, nz)
  false

# Find a point satisfying affine rows (coefficients followed by a
# constant, compared with zero). Only the first n axes are active.
# Each variable is a difference of two nonnegative variables. Strict
# inequalities share a positive margin capped at one.
-> affine_feasible(n,inputs)
  rows = []
  rhs = []
  slack = 2*n
  margin = slack
  strict = false
  inputs.each -> (entry)
    if entry[1] != OP_EQ
      margin += 1
      strict = strict || entry[1] == OP_LT
  width = margin + (strict ? 2 : 0)
  inputs.each -> (entry)
    input = entry[0]
    op = entry[1]
    row = Array.new(width, Q_ZERO)
    flip = input.last[0] > 0
    i = 0
    while i < n
      row[2*i] = flip ? q_neg(input[i]) : input[i]
      row[2*i+1] = q_neg(row[2*i])
      i += 1
    if op != OP_EQ
      row[slack] = flip ? Q_NEG_ONE : Q_ONE
      if op == OP_LT
        row[margin] = row[slack]
      slack += 1
    rows.push(row)
    rhs.push(flip ? input.last : q_neg(input.last))
  cost = Array.new(width, Q_ZERO)
  if strict
    cap = Array.new(width, Q_ZERO)
    cap[margin] = Q_ONE
    cap[margin+1] = Q_ONE
    rows.push(cap)
    rhs.push(Q_ONE)
    cost[margin] = Q_NEG_ONE
  result = simplex_min(rows, rhs, cost, width)
  if result == nil || (strict && q_zero?(result[0][margin]))
    return nil
  x = Array.new(n)
  i = 0
  while i < n
    x[i] = q_sub(result[0][2*i], result[0][2*i+1])
    i += 1
  x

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
  colcon = u32[0]
  colsign = i8[0]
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

# A thin feasible strip can miss every lattice point even when its
# projections onto both axes contain integers. Try a direction with small
# coefficients across the rows. Lagrange reduction needs only the three
# dot products of the two columns and keeps the basis unimodular.
-> int_plane_cut(cons, x, y, nth, steps)
  a = 0
  b = 0
  c = 0
  cons.each -> (row)
    r = (row.coef[x] || Q_ZERO)[0]
    s = (row.coef[y] || Q_ZERO)[0]
    a = zadd(a, zmul(r, r))
    b = zadd(b, zmul(r, s))
    c = zadd(c, zmul(s, s))
  u = [1, 0]
  v = [0, 1]
  i = 0
  while i < 16
    if c < a
      a, c = c, a
      u, v = v, u
    if a == 0 || zmul(2, b.abs) <= a
      break
    m = int_fdiv(zadd(zmul(2, b), a), zmul(2, a))
    v = [zsub(v[0], zmul(m, u[0])), zsub(v[1], zmul(m, u[1]))]
    # Replace the longer column V by V - m*U.
    next_b = zsub(b, zmul(m, a))
    c = zsub(c, zmul(m, zadd(b, next_b)))
    b = next_b
    i += 1
  rotated = int_change_basis(cons, x, y, u, v)
  # Project along the short direction first. Feed the rounded bounds
  # on the remaining coordinate into the next projection, then try the
  # first direction once more. Each pass adds at most two unit bounds.
  cuts = []
  [x, y, x].each -> (col)
    projected = fm_project(rotated + cuts, col, nth, steps)
    if projected.size == 1 && lin_contradiction?(projected[0])
      return projected[0]
    cuts = fm_bounds(projected, false)[0]
    if cuts.size == 2
      width = zadd(cuts[0].c0[0], cuts[1].c0[0])
      if width < 0
        return lin_combine(cuts[0], Q_ONE, cuts[1], Q_ONE, nth, steps)
      if width < 8
        other = col == x ? y : x
        return int_strip_cut(rotated, col, other, cuts, nth, steps)
  nil

# At the lower endpoint y = k, find the tightest integer bounds on ±x.
# If they conflict, turn them into a stronger lower bound on y. Each
# iteration eliminates at least one value, even when projecting the two
# axes independently would leave both ranges unchanged.
-> int_strip_cut(cons, x, y, cuts, nth, steps)
  i = cuts[0].coef[y][0] > 0 ? 0 : 1
  lower = cuts[i]
  upper = cuts[1 - i]
  while zadd(lower.c0[0], upper.c0[0]) >= 0
    best = [nil, nil]
    rows = [nil, nil]
    cons.each -> (row)
      if row.coef[x] != nil
        a = row.coef[x][0]
        b = (row.coef[y] || Q_ZERO)[0]
        bound = int_fdiv(zsub(row.c0[0], zmul(b, lower.c0[0])), a.abs)
        side = a > 0 ? 0 : 1
        if best[side] == nil || bound < best[side]
          best[side] = bound
          rows[side] = row
    if best[0] == nil || best[1] == nil || zadd(best[0], best[1]) >= 0
      return nil
    # Add m*(y-k) so |a| divides both coefficients. Rounding then
    # gives exactly the computed bound at k, and is valid for all y ≥ k.
    rows.each_with_index -> (row, j)
      b = (row.coef[y] || Q_ZERO)[0]
      m = int_fmod(zsub(0, b), row.coef[x][0].abs)
      if m > 0
        rows[j] = lin_combine(row, Q_ONE, lower, [m, 1], nth, steps)
    cut = lin_combine(rows[0], Q_ONE, rows[1], Q_ONE, nth, steps)
    if cut.coef.empty?()
      return cut
    if cut.coef[y][0] < 0
      return lin_combine(cut, Q_ONE, lower, Q_ONE, nth, steps)
    lower = cut
  lin_combine(lower, Q_ONE, upper, Q_ONE, nth, steps)

# Solving a*x + rest = k for x by division loses rest ≡ k (mod a).
# Combine columns until the pivot is the gcd of the whole row, which
# tightening made 1. Only rotate when the gcd strictly decreases.
-> int_unit_pivot(cons, eqc, x)
  pivot = cons.index(eqc)
  eqc.coef.keys.each -> (y)
    a = eqc.coef[x][0]
    if a.abs == 1
      break
    if y != x
      b = eqc.coef[y][0]
      g = int_gcd(a, b)
      if g < a.abs
        # The reduced pair is coprime. Choose a*u + b*v = 1.
        a = int_fdiv(a, g)
        b = int_fdiv(b, g)
        u = a.invmod(b.abs)
        v = int_fdiv(zsub(1, zmul(a, u)), b)
        cons = int_change_basis(cons, x, y, [u, v], [zsub(0, b), a])
        eqc = cons[pivot]
  [cons, eqc]

# Both callers supply columns with determinant ±1. This preserves
# coefficient gcds, so every step replays on the original kernel rows.
-> int_change_basis(cons, x, y, u, v)
  out = []
  cons.each -> (row)
    if row.coef[x] == nil && row.coef[y] == nil
      out.push(row)
    else
      r = (row.coef[x] || Q_ZERO)[0]
      s = (row.coef[y] || Q_ZERO)[0]
      cx = zadd(zmul(r, u[0]), zmul(s, u[1]))
      cy = zadd(zmul(r, v[0]), zmul(s, v[1]))
      coef = {}
      row.coef.each -> (id, q)
        if id != x && id != y
          coef[id] = q
      if cx != 0
        coef[x] = [cx, 1]
      if cy != 0
        coef[y] = [cy, 1]
      out.push(IntCon.new(coef, row.c0, row.rel, row.row_id))
  out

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

# Elimination can derive thousands of inequalities before two of them
# conflict. Only the ancestors of the final row belong in the certificate.
# Hypothesis ids stay fixed. Renumber the surviving steps in proof order.
-> int_trim_steps(steps, nth)
  if steps.size < 8
    return steps
  # Initial hypotheses need no entry. A nonzero mark becomes the
  # one-based output position once its step has been emitted.
  needed = u32[steps.size]
  needed[steps.size - 1] = 1
  i = steps.size - 1
  while i >= 0
    if needed[i] != 0
      step = steps[i]
      if step[0] == :div
        if step[1] >= nth
          needed[step[1] - nth] = 1
      else
        step[1].each -> (pair)
          if pair[0] >= nth
            needed[pair[0] - nth] = 1
    i -= 1
  out = []
  steps.each_with_index -> (step, j)
    if needed[j] != 0
      needed[j] = out.size + 1
      if step[0] == :div
        if step[1] >= nth
          step[1] = nth + needed[step[1] - nth] - 1
      else
        step[1].each -> (pair)
          if pair[0] >= nth
            pair[0] = nth + needed[pair[0] - nth] - 1
      out.push(step)
  out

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
      return int_trim_steps(steps, nth)
    i += 1
  if lin_zero_feasible?(cons)
    return nil
  res = fm_solve(cons, 0, nth, steps)
  if res == nil || res == :limit
    return nil
  if res.row_id < nth
    w = (res.rel == :eq && res.c0[0] > 0) ? Q_NEG_ONE : Q_ONE
    steps.push([:comb, [[res.row_id, w]]])
  elsif res.row_id != nth + steps.size - 1
    steps.push([:comb, [[res.row_id, Q_ONE]]])
  int_trim_steps(steps, nth)
