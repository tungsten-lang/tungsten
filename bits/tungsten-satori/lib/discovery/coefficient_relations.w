# Look for consequences of a small system of coefficient equations.
# The columns are interned monomials. Row reduction preserves the
# equations even when a change of basis has mixed up their terms.
+ CoefficientRelations
  ro :basis

  -> new(@ctx, @rows, priority = nil)
    @basis = {}
    @rows.each -> (p)
      row = reduce(p)
      keys = row.keys
      if priority != nil
        keys = keys.sort_by(-> (k) -(priority[k] || 0))
      id = keys.find(-> (k) k != 0)
      if id == nil
        next
      row = poly_scale(row, q_div(Q_ONE, row[id]))
      @basis.each -> (_, old)
        if old[id] != nil
          poly_add_scaled!(old, row, q_neg(old[id]))
      @basis[id] = row

  -> reduce(p)
    row = p.dup()
    @basis.each -> (id, pivot)
      if row[id] != nil
        poly_add_scaled!(row, pivot, q_neg(row[id]))
    row

  # If the target expression is constant on the row space, recover it.
  -> value(p)
    rest = reduce(p)
    if rest.empty?()
      return Q_ZERO
    rest.size == 1 ? rest[0] : nil

  # Squared distances to different centers share their quadratic
  # part. Pivot on quadratic columns first, then position coordinates,
  # keeping any purely affine scale as a free parameter when possible.
  # The linear rows now express a whole affine chart in one step.
  -> affine_chart()
    priority = {}
    positions = {}
    count = 0
    @rows.each -> (p)
      quadratic = false
      p.each -> (id, _)
        m = @ctx.monos[id]
        if m.empty?() || (m.size == 2 && m[1] == 1)
          next
        if !((m.size == 2 && m[1] == 2) || (m.size == 4 && m[1] == 1 && m[3] == 1))
          return []
        quadratic = true
        priority[id] = 2
        positions[m[0]] = true
        if m.size == 4
          positions[m[2]] = true
      if quadratic
        count += 1
    if count < 2
      return []
    positions.each -> (i, _) priority[@ctx.intern_mono([i, 1])] = 1
    rules = []
    CoefficientRelations.new(@ctx, @rows, priority).basis.each -> (id, p)
      if p.keys.any?(-> (k) priority[k] == 2)
        next
      rhs = p.dup()
      rhs.delete(id)
      rules.push([@ctx.monos[id][0], poly_scale(rhs, Q_NEG_ONE)])
    rules

  # A nonzero observed product u*v fixes ratios between every pair
  # of factors adjacent to u. This works for both symmetric and
  # rectangular rank-one completions, even with entries missing.
  -> proportional()
    seen = {}
    @basis.each -> (id, p)
      m = @ctx.monos[id]
      if m.size != 4 || m[1] != 1 || m[3] != 1 || p.size != 2 || p[0] == nil
        next
      [0, 2].each -> (i)
        u = m[i]
        v = m[2-i]
        other = seen[u]
        if other != nil
          ratio = q_div(p[0], other[1])
          return [v, {@ctx.intern_mono([other[0], 1]) => ratio}]
        seen[u] = [v, p[0]]
    nil

  # A sum of two or three weighted powers suggests an unordered set
  # of coordinates. Ask the whole system for the corresponding power
  # sums or elementary symmetric functions. Newton's identities recover
  # a single polynomial whose roots include each coordinate.
  -> moments()
    (@basis.values + @rows).each -> (row)
      ids = row.keys.select(-> (id) id != 0)
      if ids.size < 2 || ids.size > 3 || !ids.all?(-> (id) @ctx.monos[id].size == 2)
        next
      if ids.map(-> (id) @ctx.monos[id][0]).uniq.size != ids.size
        next
      first = q_neg(row[0] || Q_ZERO)
      squares = {}
      pairs = {}
      ids.each_with_index -> (id, i)
        squares[@ctx.mono_mul(id, id)] = q_mul(row[id], row[id])
        i.times -> (j)
          pairs[@ctx.mono_mul(id, ids[j])] = q_mul(row[id], row[ids[j]])
      second = value(pairs)
      if second == nil
        sum2 = value(squares)
        if sum2 == nil
          next
        second = q_mul(q_sub(q_mul(first, first), sum2), [1, 2])
      coeffs = [second, q_neg(first), Q_ONE]
      if ids.size == 3
        product = {0 => Q_ONE}
        cubes = {}
        ids.each -> (id)
          product = poly_mul(product, {id => row[id]}, @ctx)
          square = @ctx.mono_mul(id, id)
          cubes[@ctx.mono_mul(square, id)] = q_mul(squares[square], row[id])
        third = value(product)
        if third == nil
          sum3 = value(cubes)
          if sum3 == nil
            next
          sum2 = q_sub(q_mul(first, first), q_add(second, second))
          third = q_mul(q_add(q_sub(sum3, q_mul(first, sum2)), q_mul(second, first)), [1, 3])
        coeffs = [q_neg(third)] + coeffs
      return [@ctx.monos[ids[0]], row[ids[0]], coeffs]
    nil

  # Recognize a symmetric factorization Q diag(r,s) Q^T, where the
  # two orthogonal columns of Q are (x,y) and (-y,x). Their common
  # squared length need not be one. Project the entries against the
  # row space so scaled and mixed measurements are also usable.
  -> diagonalization()
    axes = [1, 2, 3, 4]
    axes.each -> (i)
      axes.each -> (j)
        if i >= j
          next
        xx = @ctx.intern_mono([i, 2])
        yy = @ctx.intern_mono([j, 2])
        norm = value({xx => Q_ONE, yy => Q_ONE})
        if norm == nil || q_zero?(norm)
          next
        xy = @ctx.intern_mono([i, 1, j, 1])
        diag = axes.select(-> (k) k != i && k != j)
        r = @ctx.intern_mono([diag[0], 1])
        s = @ctx.intern_mono([diag[1], 1])
        a = value({@ctx.mono_mul(r, xx) => Q_ONE, @ctx.mono_mul(s, yy) => Q_ONE})
        b = value({@ctx.mono_mul(r, xy) => Q_ONE, @ctx.mono_mul(s, xy) => Q_NEG_ONE})
        d = value({@ctx.mono_mul(r, yy) => Q_ONE, @ctx.mono_mul(s, xx) => Q_ONE})
        if a != nil && b != nil && d != nil
          trace = q_div(q_add(a, d), norm)
          det = q_div(q_sub(q_mul(a, d), q_mul(b, b)), q_mul(norm, norm))
          return [diag, trace, det]
    nil

  # Collect the coefficients of v in (A + t B)v = 0. Both A and B
  # may be dense. Reordering or scaling equations only changes the
  # determinant by a nonzero factor.
  -> pencil_row(row, t)
    entries = {}
    parameter = @ctx.intern_mono([t, 1])
    row.each -> (id, q)
      m = @ctx.monos[id]
      if m.size == 2 && m[1] == 1 && m[0] != t
        axis = m[0]
        power = 0
      elsif m.size == 4 && m[1] == 1 && m[3] == 1 && (m[0] == t || m[2] == t)
        axis = m[0] == t ? m[2] : m[0]
        power = parameter
      else
        return nil
      if entries[axis] == nil
        entries[axis] = {}
      entries[axis][power] = q
    entries

  -> determinant(rows, axes)
    if axes.size == 1
      return rows[0][axes[0]] || {}
    p = {}
    axes.each_with_index -> (axis, i)
      entry = rows[0][axis]
      if entry != nil
        minor = determinant(rows[1...rows.size], axes.select(-> (a) a != axis))
        poly_add_scaled!(p, poly_mul(entry, minor, @ctx), i % 2 == 0 ? Q_ONE : Q_NEG_ONE)
    p

  # A nonzero eigenvector needs a singular pencil. Only propose
  # eigenvalues here. The remaining equations must still construct
  # the eigenvector, satisfy its normalization and pass every guard.
  -> spectrum(t)
    matrix = []
    axes = []
    @rows.each -> (row)
      entries = pencil_row(row, t)
      if entries != nil
        matrix.push(entries)
        axes = (axes + entries.keys).uniq
    if axes.size < 2 || axes.size > 3 || matrix.size != axes.size
      return nil
    det = determinant(matrix, axes)
    if det.size == 0 || (det.size == 1 && det[0] != nil)
      return nil
    coeffs = Array.new(axes.size+1, Q_ZERO)
    det.each -> (id, q)
      k = id == 0 ? 0 : @ctx.monos[id][1]
      coeffs[k] = q
    coeffs
