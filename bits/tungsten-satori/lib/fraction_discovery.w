# Synthetic division gives the next Taylor coefficient as remainder.
# The quotient needs independent storage. Other poles use the same input.
-> coefficient_deflate(c, r)
  quotient = Array.new(c.size-1, Q_ZERO)
  v = c[c.size-1]
  k = c.size-2
  while k >= 0
    quotient[k] = v
    v = q_add(c[k], q_mul(r, v))
    k -= 1
  [quotient, v]

# In a cleared partial fraction identity A(x)D(x) = N(x)B(x),
# recover D as the polynomial content of the unknown coefficients
# on one side. Try its rational roots in the pole slots of B. These
# are proposals only. Keep all coefficient equations and guards.
+ FractionDiscovery
  ro :plans

  -> new(@ctx, @count, @solver)
    @plans = []

  # Group by unknown monomial, leaving a dense univariate polynomial
  # in ascending degree for each column. Share the axis across sides.
  -> columns(poly)
    out = {}
    poly.each -> (id, q)
      m = @ctx.monos[id]
      degree = 0
      if m.size > 0 && m[m.size-2] > @count
        axis = m[m.size-2]
        degree = m[m.size-1]
        if degree > 10 || (@axis != nil && axis != @axis) || (m.size > 2 && m[m.size-4] > @count)
          return nil
        @axis = axis
        id = @ctx.intern_mono(m[0...m.size-2])
      if out[id] == nil
        out[id] = []
      c = out[id]
      while c.size <= degree
        c.push(Q_ZERO)
      c[degree] = q
    out

  -> content(cols)
    a = []
    cols.each -> (_, column)
      b = column
      while !b.empty?()
        rem = a.dup()
        while rem.size >= b.size
          offset = rem.size-b.size
          factor = q_div(rem[rem.size-1], b[b.size-1])
          b.each_with_index -> (q, i)
            rem[i+offset] = q_sub(rem[i+offset], q_mul(factor, q))
          while !rem.empty?() && q_zero?(rem[rem.size-1])
            rem.pop()
        a = b
        b = rem
      if a.size < 2
        return []
    a

  # At a pole of order m the cleared identity already has m zero
  # coefficients. Orders m through 2m-1 isolate the principal part.
  -> residues(rows, cols, r, order, sign)
    cols.each -> (id, column)
      c = column
      i = 0
      while i < 2*order && !c.empty?()
        pair = coefficient_deflate(c, r)
        c = pair[0]
        if i >= order && !q_zero?(pair[1])
          poly_add_scaled!(rows[i-order], {id => pair[1]}, sign)
        i += 1

  -> permutations(axes, roots, rules, rows)
    if roots.empty?()
      @plans.push([rules, rows])
      return
    roots.each_with_index -> (r, i)
      rest = roots.dup()
      rest.delete_at(i)
      permutations(axes, rest, rules + [[axes[rules.size], poly_const(r)]], rows)

  -> propose(a, b)
    axes = []
    b.each -> (id, _)
      m = @ctx.monos[id]
      k = 0
      while k < m.size
        if !axes.include?(m[k])
          axes.push(m[k])
        k += 2
    if axes.empty?() || axes.size > 4 || axes.size >= @count
      return
    d = content(a)
    if d.size < axes.size+1 || d.size > 7
      return
    roots = d.size == 2 ? [q_div(q_neg(d[0]), d[1])] : @solver.rational_roots(d)
    if roots.size != axes.size
      return
    rows = []
    i = 0
    while i < roots.size
      r = roots[i]
      block = []
      pair = coefficient_deflate(d, r)
      while d.size > 1 && q_zero?(pair[1])
        d = pair[0]
        block.push({})
        pair = coefficient_deflate(d, r)
      residues(block, a, r, block.size, Q_ONE)
      residues(block, b, r, block.size, Q_NEG_ONE)
      rows = rows + block
      i += 1
    if d.size == 1
      permutations(axes, roots, [], rows)

  -> record(lhs, rhs)
    if !@plans.empty?() || lhs.size < 2 || rhs.size < 2 || lhs.size > 192 || rhs.size > 192
      return
    @axis = nil
    a = columns(lhs)
    b = columns(rhs)
    if @axis == nil || a == nil || b == nil || a.size < 2 || b.size < 2
      return
    propose(a, b)
    propose(b, a)
