use algebra/groebner_certificates

IDEAL_MAX_AXES = 8
# One divisor never triggers dense basis completion. Allow extra
# spectator coordinates while retaining the same sparse work budget.
DIVISION_MAX_AXES = 16
IDEAL_MAX_EQUATIONS = 12
QUOTIENT_MAX_DIMENSION = 32

# An untrusted source of polynomial combinations. Convert to core's
# dense exponent vectors only for overlapping leading monomials. Bring
# back each basis element's expression in the original equations, so
# neither the completion nor the normal form has to be trusted.
+ PolynomialIdeal
  ro :elimination_order, :block_sizes

  -> new(@order, @arity, @generators)
    @ctx = @order.ctx
    @rules = []
    @fuel = 16384
    @products = {}
    @elimination_order = []
    @block_sizes = []
    @work = 65536
    limit = @generators.size == 1 ? DIVISION_MAX_AXES : IDEAL_MAX_AXES
    if @arity > limit || @generators.size > IDEAL_MAX_EQUATIONS
      raise "basis input limit"
    used = {}
    overlap = false
    @generators.each_with_index -> (p, index)
      head = @order.leading(p)
      if head == 0
        raise "expected a nonconstant relation"
      # Triangularize before starting Buchberger. Eliminate a shared
      # pivot once, carrying the combination of the original inputs
      # through every subtraction. Redundant rows may disappear.
      repr = {index => poly_const(Q_ONE)}
      if @rules.any?(-> (r) @order.quotient(@ctx.monos[head], @ctx.monos[r[1]]) != nil)
        reduced = divide(p)
        p = reduced[0]
        if p.empty?()
          next
        head = @order.leading(p)
        if head == 0
          raise "inconsistent polynomial relations"
        reduced[1].each_with_index -> (q, j)
          if !q.empty?()
            repr[j] = poly_scale(q, Q_NEG_ONE)
      m = @ctx.monos[head]
      i = 0
      while i < m.size
        if used[m[i]]
          overlap = true
        used[m[i]] = true
        i += 2
      @rules.push([p, head, repr])
    if overlap
      complete()

  -> export_poly(p, ring)
    if p.size > 10
      raise "too many terms for basis completion"
    terms = []
    highest = 0
    p.each -> (id, q)
      exps = @zeros.dup
      m = @ctx.monos[id]
      i = 0
      degree = 0
      while i < m.size
        degree += m[i+1]
        exps[@positions[m[i]]] = m[i+1]
        i += 2
      if degree > highest
        highest = degree
      if degree > 4
        raise "basis degree limit"
      terms.push([Rational.new(q[0], q[1]), exps])
    @degree_product *= highest
    if @degree_product > 64
      raise "basis degree product limit"
    Polynomial.new(ring, terms)

  -> import_poly(p)
    if p.terms.size > 64
      raise "basis certificate too large"
    result = {}
    p.terms.each -> (term)
      result[import_mono(term[1])] = q_make(term[0].numerator, term[0].denominator)
    result

  # Restore the original atom order, including in the basis labels.
  -> import_mono(exps)
    m = []
    axis = 1
    while axis <= @arity
      pos = @positions[axis]
      if pos != nil && exps[pos] > 0
        m.push(axis)
        m.push(exps[pos])
      axis += 1
    @ctx.intern_mono(m)

  # Track each reduced equation as a combination of the inputs.
  # A single-use variable costs nothing to remove. For shared pivots
  # prefer a small right side and few substitutions of low degree.
  -> pivot(rows)
    usage = {}
    pivots = []
    rows.each_with_index -> (row, index)
      local = {}
      powers = {}
      row[0].each -> (id, _q)
        m = @ctx.monos[id]
        if m.size == 2
          powers[m[0]] = id
        i = 0
        while i < m.size
          axis = m[i]
          usage[axis] = (usage[axis] || 0) + m[i+1]
          local[axis] = (local[axis] || 0) + m[i+1]
          i += 2
      powers.each -> (axis, id)
        if local[axis] == @ctx.monos[id][1]
          pivots.push([index, axis, id])
    best = nil
    cost = nil
    pivots.each -> (item)
      size = rows[item[0]][0].size
      # A pure power occurring nowhere else is also a triangular
      # pivot. It introduces no S-pair with the remaining equations.
      exponent = @ctx.monos[item[2]][1]
      uses = usage[item[1]] - exponent
      if uses > 0 && (size > 4 || exponent > 1)
        next
      score = uses * size * size
      if cost == nil || score < cost
        cost = score
        best = item
    best

  -> reduced_rows(active)
    rows = []
    active.each -> (index)
      reduced = divide(@generators[index])
      p = reduced[0]
      if !p.empty?()
        if @order.leading(p) == 0
          raise "inconsistent polynomial relations"
        repr = {index => poly_const(Q_ONE)}
        reduced[1].each_with_index -> (factor, j)
          if !factor.empty?()
            repr[j] = poly_scale(factor, Q_NEG_ONE)
        rows.push([p, repr, index])
    rows

  # Relations over disjoint sets of variables have coprime leading
  # monomials across blocks. Complete each block independently.
  -> partition(rows)
    blocks = []
    rows.each -> (row)
      axes = {}
      row[0].each -> (id, _q)
        m = @ctx.monos[id]
        i = 0
        while i < m.size
          axes[m[i]] = (axes[m[i]] || 0) + m[i+1]
          i += 2
      group = [row]
      i = blocks.size - 1
      while i >= 0
        block = blocks[i]
        if block[0].keys.any?(-> (axis) axes.has_key?(axis))
          block[0].each -> (axis, weight) axes[axis] = (axes[axis] || 0) + weight
          group = block[1] + group
          blocks.delete_at(i)
        i -= 1
      blocks.push([axes, group])
    blocks

  -> complete()
    @rules = []
    active = []
    @generators.size.times -> (i) active.push(i)
    rows = reduced_rows(active)
    while !rows.empty?()
      entry = pivot(rows)
      if entry == nil
        break
      row = rows.delete_at(entry[0])
      @elimination_order.push(entry[1])
      @rules.push([row[0], entry[2], row[1]])
      rows = reduced_rows(rows.map(-> (r) r[2]))
    partition(rows).each -> (block)
      complete_block(block[0], block[1])

  -> complete_block(axes, rows)
    @block_sizes.push(rows.size)
    if rows.size == 1
      row = rows[0]
      @rules.push([row[0], @order.leading(row[0]), row[1]])
      return
    # Low-occurrence variables first. Tie-break in source order.
    ids = axes.keys.sort_by(-> (id) axes[id] * (@arity+1) + id)
    @positions = {}
    ids.each_with_index -> (id, i) @positions[id] = i
    @elimination_order = @elimination_order + ids
    @degree_product = 1
    names = [:x, :y, :z, :w, :v, :u, :s, :t][0...ids.size]
    @zeros = names.map -> (_name) 0
    ring = PolynomialRing.new(names, RationalField.new, :lex)
    inputs = rows.map -> (row) export_poly(row[0], ring)
    basis = CertifiedGroebnerBasis.new(inputs, 64)
    basis.basis.each_with_index -> (poly, i)
      p = import_poly(poly)
      head = import_mono(poly.leading_term[1])
      if head == 0
        raise "inconsistent polynomial relations"
      repr = {}
      basis.representations[i].each_with_index -> (r, j)
        if !r.zero?()
          factor = import_poly(r)
          rows[j][1].each -> (index, label)
            if repr[index] == nil
              repr[index] = {}
            if factor.size * label.size > 256
              raise "basis label limit"
            poly_add_scaled!(repr[index], poly_mul(factor, label, @ctx), Q_ONE)
      @rules.push([p, head, repr])

  # Write p = remainder + sum_i D_i * Q_i. A term with no divisor
  # stays in the remainder even when later terms reduce. During rank
  # tests only remainders are needed.
  -> divide(p, trace = true)
    rest = p.dup
    remainder = {}
    factors = []
    if trace
      @generators.each -> (_p) factors.push({})
    while !rest.empty?()
      @fuel -= 1
      if @fuel < 0 || rest.size > 96
        raise "polynomial reduction limit"
      id = @order.leading(rest)
      i = 0
      while i < @rules.size
        rule = @rules[i]
        head = rule[1]
        term = @order.quotient(@ctx.monos[id], @ctx.monos[head])
        if term != nil
          coeff = q_div(rest[id], rule[0][head])
          multiple = {@ctx.intern_mono(term) => coeff}
          if trace
            rule[2].each -> (index, r)
              poly_add_scaled!(factors[index], poly_mul(multiple, r, @ctx), Q_ONE)
          poly_add_scaled!(rest, poly_mul(multiple, rule[0], @ctx), Q_NEG_ONE)
          break
        i += 1
      if i == @rules.size
        # A peeled substitution can reintroduce an earlier lex term.
        poly_add_scaled!(remainder, {id => rest[id]}, Q_ONE)
        rest.delete(id)
    [remainder, factors]

  # The product table is sparse and local to this ideal. Two trials
  # with different coefficients reuse the same monomial reductions.
  -> multiply(left, right)
    @work -= left.size * right.size
    if @work < 0
      raise "quotient multiplication limit"
    result = {}
    left.each -> (a, x)
      right.each -> (b, y)
        id = @ctx.mono_mul(a, b)
        normal = @products[id]
        if normal == nil
          normal = divide({id => Q_ONE}, false)[0]
          @products[id] = normal
        poly_add_scaled!(result, normal, q_mul(x, y))
    result

  # The standard monomials are a divisor-closed set. Grow it from 1,
  # stopping also on positive-dimensional quotients.
  -> standard_monomials(limit)
    queue = [0]
    i = 0
    while i < queue.size
      axis = 1
      while axis <= @arity
        id = @ctx.mono_mul(queue[i], @ctx.intern_mono([axis, 1]))
        if !queue.include?(id) && !@rules.any?(-> (r) @order.quotient(@ctx.monos[id], @ctx.monos[r[1]]) != nil)
          queue.push(id)
          if queue.size > limit
            return nil
        axis += 1
      i += 1
    queue
