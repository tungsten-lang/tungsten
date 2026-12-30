# A square map in a finite algebra can be observed in unrelated input
# and output bases. Polarize to obtain B, then try a unit u. If B(u,-)
# is invertible, B(u,-)^(-1) B(x,-) is multiplication by x in a unital
# commutative product. Commuting multiplication matrices imply associativity.
+ ProductDecomposition
  -> new(@g, @solver, @rows, @vars)
    @ctx = @g.ctx

  -> product(a, b)
    a.map -> (row)
      result = {}
      row.each -> (j, q) poly_add_scaled!(result, b[j-1], q)
      result

  -> shift(matrix, q)
    if q_zero?(q)
      return matrix
    out = []
    matrix.each_with_index -> (row, i)
      out.push(poly_add(row, {i+1 => q}))
    out

  -> inverse(matrix)
    # Use positive indices for both halves of the augmented matrix.
    # Column zero is reserved for constants in CoefficientRelations.
    augmented = []
    priority = {}
    matrix.each_with_index -> (row, i)
      priority[i+1] = 1
      augmented.push(poly_add(row, {@n+i+1 => Q_ONE}))
    pivots = CoefficientRelations.new(@ctx, augmented, priority).basis
    out = []
    @n.times -> (i)
      if pivots[i+1] == nil
        return nil
      row = {}
      pivots[i+1].each -> (j, q)
        if j > @n
          row[j-@n] = q
      out.push(row)
    out

  -> operators()
    polar = []
    @n.times -> (_) polar.push(@g.zero(@n))
    @forms.each_with_index -> (p, i)
      p.each -> (id, q)
        if id == 0
          next
        m = @ctx.monos[id]
        a = @slot[m[0]]
        if m.size == 2
          polar[a-1][i][a] = q
        else
          b = @slot[m[2]]
          half = q_mul(q, [1, 2])
          polar[a-1][i][b] = half
          polar[b-1][i][a] = half
    # A supplied axis need not be a unit. Try small generic directions
    # as well, including for a product in an idempotent basis.
    trials = polar.dup()
    [1, 2, -1, 3].each -> (t)
      u = @g.zero(@n)
      polar.each_with_index -> (m, i)
        @n.times -> (j) poly_add_scaled!(u[j], m[j], [t**i, 1])
      trials.push(u)
    trials.each -> (u)
      inv = inverse(u)
      if inv == nil
        next
      ops = polar.map(-> (m) product(inv, m))
      ops.each_with_index -> (a, i)
        i.times -> (j)
          if product(a, ops[j]) != product(ops[j], a)
            return nil
      return ops
    nil

  -> characteristic(m)
    rows = []
    axes = []
    m.each_with_index -> (row, i)
      entries = {}
      row.each -> (k, q) entries[k] = poly_const(q_neg(q))
      entries[i+1] = poly_add(entries[i+1] || {}, @vars[0])
      rows.push(entries)
      axes.push(i+1)
    det = CoefficientRelations.new(@ctx, []).determinant(rows, axes)
    c = Array.new(@n+1, Q_ZERO)
    det.each -> (id, q)
      k = id == 0 ? 0 : @ctx.monos[id][1]
      c[k] = q
    c

  # A quartic can have two rational quadratic factors without a
  # rational eigenvalue. The cubic resolvent gives possible sums of
  # the two constant terms. Check the middle coefficients exactly.
  -> quadratic_factor(c)
    a = c[3]
    b = c[2]
    d = c[0]
    e = c[1]
    four_d = q_mul([4, 1], d)
    r = q_sub(q_mul(b, four_d), q_add(q_mul(q_mul(a, a), d), q_mul(e, e)))
    @solver.rational_roots([r, q_sub(q_mul(a, e), four_d), q_neg(b), Q_ONE]).each -> (sum)
      @solver.quadratic_roots(Q_ONE, q_neg(sum), d).each -> (v)
        @solver.quadratic_roots(Q_ONE, q_neg(a), q_sub(b, sum)).each -> (u)
          if q_add(q_mul(u, q_sub(sum, v)), q_mul(v, q_sub(a, u))) == e
            return [u, v]
    nil

  # The image and kernel of any multiplication polynomial are ideals.
  # Their intersection must be zero. A repeated root can fail this test.
  -> split(m)
    pivots = CoefficientRelations.new(@ctx, m).basis
    if pivots.empty?() || pivots.size == @n
      return nil
    columns = []
    @n.times -> (j)
      if pivots[j+1] == nil
        v = {j+1 => Q_ONE}
        pivots.each -> (k, row)
          if row[j+1] != nil
            v[k] = q_neg(row[j+1])
        columns.push(v)
    cut = columns.size
    pivots.each -> (k, _)
      v = {}
      m.each_with_index -> (row, i)
        if row[k] != nil
          v[i+1] = row[k]
      columns.push(v)
    if CoefficientRelations.new(@ctx, columns).basis.size != @n
      return nil
    vars = @vars.dup()
    rules = []
    @axes.each_with_index -> (axis, i)
      expression = {}
      columns.each_with_index -> (v, j)
        if v[i+1] != nil
          poly_add_scaled!(expression, @vars[@axes[j]-1], v[i+1])
      vars[axis-1] = expression
      rules.push([axis, expression])
    projected = @g.subst(@forms, vars)
    parts = CoefficientRelations.new(@ctx, projected).basis.values
    if parts.size != @n
      return nil
    # Require strict separation before recurring. Retain every guard
    # in the new coordinates, including those coupling the factors.
    parts.each -> (p)
      side = nil
      p.each -> (id, _)
        m = @ctx.monos[id]
        k = 0
        while k < m.size
          left = @slot[m[k]] <= cut
          if side != nil && side != left
            return nil
          side = left
          k += 2
    [rules, parts + @g.subst(@guards, vars)]

  # A second change of basis on an already separated pair of factors
  # can keep rescaling the same search problem forever. Require a
  # connected set of input axes before proposing a split.
  -> connected?(supports)
    seen = supports[0]
    while seen.size < @n
      before = seen.size
      supports.each -> (axes)
        if axes.any?(-> (axis) seen.include?(axis))
          seen = (seen + axes).uniq
      if seen.size == before
        return false
    true

  -> discover()
    @forms = []
    @guards = []
    supports = []
    @rows.each -> (p)
      if p.keys.all?(-> (id) id == 0 || @g.degree(id) == 2)
        @forms.push(p)
        axes = []
        p.each -> (id, _)
          m = @ctx.monos[id]
          k = 0
          while k < m.size
            axes.push(m[k])
            k += 2
        supports.push(axes.uniq)
      else
        @guards.push(p)
    @axes = supports.flatten.uniq.sort
    @n = @axes.size
    if @n < 3 || @n > 4 || @forms.size != @n || !connected?(supports)
      return nil
    @slot = {}
    @axes.each_with_index -> (axis, i) @slot[axis] = i+1
    ops = operators()
    if ops == nil
      return nil
    ops.each -> (m)
      c = characteristic(m)
      @solver.rational_roots(c).each -> (root)
        found = split(shift(m, q_neg(root)))
        if found != nil
          return found
      if @n == 4
        factor = quadratic_factor(c)
        if factor != nil
          f = product(m, m)
          @n.times -> (i) poly_add_scaled!(f[i], m[i], factor[0])
          found = split(shift(f, factor[1]))
          if found != nil
            return found
    nil
