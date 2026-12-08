# ExactLP — linear programming over the rationals: the simplex method with Bland's rule, exact and certified.
#
#   r = ExactLP.maximize(c, a, b)       # maximize cᵀx  s.t.  A x ≤ b,  x ≥ 0   (entries Integer or Rational)
#   r[:status]                           # :optimal | :infeasible | :unbounded
#   r[:value], r[:x], r[:y]              # the optimum, a primal optimum x, a dual optimum y
#   r[:certified]                        # ExactLP.certify(c, a, b, x, y), checked on the returned pair
#   ExactLP.certify(c, a, b, x, y)       # true iff x ≥ 0, A x ≤ b, y ≥ 0, Aᵀy ≥ c and cᵀx = bᵀy (an exact proof of optimality)
#
# The dual multipliers y are the point for exponent bookkeeping: they are the weights that combine the constraints into
# the bound (weak duality: cᵀx ≤ yᵀA x ≤ yᵀb for every feasible x). Strict inequalities of a source argument are entered as
# non-strict ones; the optimum is then the supremum of the strict problem whenever that problem is feasible.
#
# Phase 1 uses Chvátal's auxiliary variable x₀ (A x − x₀ ≤ b, maximize −x₀) when some b_i < 0. Entering and leaving
# variables follow Bland's rule (least index), so degenerate cycling cannot occur. Dense rational tableau: meant for small
# programs (tens of rows and columns); the cost grows with the size of the numbers. For large floating problems use LinProg.
use core/numeric/rational

+ ExactLP
  -> .q(v)
    Rational.coerce(v)

  -> .zero_row(w)
    row = []
    j = 0
    while j < w
      row.push(Rational.new(0))
      j += 1
    row

  # pivot on (r, col): row r is divided by the pivot and eliminated from every other row
  -> .pivot(t, rhs, basis, r, col)
    m = t.size
    w = t[r].size
    p = t[r][col]
    j = 0
    while j < w
      t[r][j] = t[r][j] / p
      j += 1
    rhs[r] = rhs[r] / p
    i = 0
    while i < m
      if i != r
        f = t[i][col]
        if !f.zero?
          j = 0
          while j < w
            t[i][j] = t[i][j] - f * t[r][j]
            j += 1
          rhs[i] = rhs[i] - f * rhs[r]
      i += 1
    basis[r] = col
    0

  # reduced cost of column j for the objective obj (an array over all columns)
  -> .reduced(t, basis, obj, j)
    d = obj[j]
    i = 0
    while i < t.size
      d = d - obj[basis[i]] * t[i][j]
      i += 1
    d

  # primal simplex from a feasible basis; columns ≥ allowed may not enter. 0 optimal, 1 unbounded.
  -> .run(t, rhs, basis, obj, allowed)
    m = t.size
    while true
      col = -1
      j = 0
      while j < allowed && col < 0
        if !basis.include?(j)
          if ExactLP.reduced(t, basis, obj, j).positive?
            col = j
        j += 1
      if col < 0
        return 0
      r = -1
      i = 0
      while i < m
        if t[i][col].positive?
          ratio = rhs[i] / t[i][col]
          if r < 0
            r = i
          else
            best = rhs[r] / t[r][col]
            if ratio < best || (ratio == best && basis[i] < basis[r])
              r = i
        i += 1
      if r < 0
        return 1
      ExactLP.pivot(t, rhs, basis, r, col)
    0

  -> .maximize(c, a, b)
    n = c.size
    m = b.size
    w = n + m + 1
    t = []
    rhs = []
    basis = []
    i = 0
    while i < m
      row = ExactLP.zero_row(w)
      j = 0
      while j < n
        row[j] = ExactLP.q(a[i][j])
        j += 1
      row[n + i] = Rational.new(1)
      row[n + m] = Rational.new(-1)
      t.push(row)
      rhs.push(ExactLP.q(b[i]))
      basis.push(n + i)
      i += 1
    worst = -1
    i = 0
    while i < m
      if rhs[i].negative?
        if worst < 0
          worst = i
        else
          if rhs[i] < rhs[worst]
            worst = i
      i += 1
    if worst >= 0
      ExactLP.pivot(t, rhs, basis, worst, n + m)
      obj1 = ExactLP.zero_row(w)
      obj1[n + m] = Rational.new(-1)
      ExactLP.run(t, rhs, basis, obj1, w)
      i = 0
      while i < m
        if basis[i] == n + m
          if rhs[i].positive?
            return {:status => :infeasible, :value => nil, :x => nil, :y => nil, :certified => false}
          j = 0
          k = -1
          while j < n + m && k < 0
            if !t[i][j].zero?
              k = j
            j += 1
          if k >= 0
            ExactLP.pivot(t, rhs, basis, i, k)
        i += 1
    obj = ExactLP.zero_row(w)
    j = 0
    while j < n
      obj[j] = ExactLP.q(c[j])
      j += 1
    st = ExactLP.run(t, rhs, basis, obj, n + m)
    if st == 1
      return {:status => :unbounded, :value => nil, :x => nil, :y => nil, :certified => false}
    x = []
    j = 0
    while j < n
      x.push(Rational.new(0))
      j += 1
    value = Rational.new(0)
    i = 0
    while i < m
      if basis[i] < n
        x[basis[i]] = rhs[i]
      value = value + obj[basis[i]] * rhs[i]
      i += 1
    y = []
    i = 0
    while i < m
      y.push(Rational.new(0) - ExactLP.reduced(t, basis, obj, n + i))
      i += 1
    {:status => :optimal, :value => value, :x => x, :y => y, :certified => ExactLP.certify(c, a, b, x, y)}

  -> .certify(c, a, b, x, y)
    n = c.size
    m = b.size
    cx = Rational.new(0)
    by = Rational.new(0)
    j = 0
    while j < n
      if x[j].negative?
        return false
      cx = cx + ExactLP.q(c[j]) * x[j]
      j += 1
    i = 0
    while i < m
      if y[i].negative?
        return false
      s = Rational.new(0)
      j = 0
      while j < n
        s = s + ExactLP.q(a[i][j]) * x[j]
        j += 1
      if ExactLP.q(b[i]) < s
        return false
      by = by + ExactLP.q(b[i]) * y[i]
      i += 1
    j = 0
    while j < n
      s = Rational.new(0)
      i = 0
      while i < m
        s = s + ExactLP.q(a[i][j]) * y[i]
        i += 1
      if s < ExactLP.q(c[j])
        return false
      j += 1
    cx == by
