use algebra/groebner_certificates

# An untrusted source of polynomial combinations. Convert to core's
# dense exponent vectors only for overlapping leading monomials. Bring
# back each basis element's expression in the original equations, so
# neither the completion nor the normal form has to be trusted.
+ PolynomialIdeal
  -> new(@order, @arity, @generators)
    @ctx = @order.ctx
    @rules = []
    @fuel = 4096
    used = {}
    overlap = false
    @generators.each_with_index -> (p, index)
      head = @order.leading(p)
      if head == 0
        raise "expected a nonconstant relation"
      m = @ctx.monos[head]
      i = 0
      while i < m.size
        if used[m[i]]
          overlap = true
        used[m[i]] = true
        i += 2
      @rules.push([p, head, {index => poly_const(Q_ONE)}])
    if overlap
      complete()

  -> export_poly(p, ring)
    if p.size > 10
      raise "too many terms for basis completion"
    terms = []
    p.each -> (id, q)
      exps = [0, 0, 0][0...@arity]
      m = @ctx.monos[id]
      i = 0
      degree = 0
      while i < m.size
        degree += m[i+1]
        exps[m[i]-1] = m[i+1]
        i += 2
      if degree > 4 || (@arity == 3 && degree > 3)
        raise "basis degree limit"
      terms.push([Rational.new(q[0], q[1]), exps])
    Polynomial.new(ring, terms)

  -> import_poly(p)
    if p.terms.size > 64
      raise "basis certificate too large"
    result = {}
    p.terms.each -> (term)
      m = []
      term[1].each_with_index -> (e, i)
        if e > 0
          m.push(i+1)
          m.push(e)
      result[@ctx.intern_mono(m)] = q_make(term[0].numerator, term[0].denominator)
    result

  -> complete()
    if @arity > 3 || @generators.size > 3
      raise "basis input limit"
    ring = PolynomialRing.new([:x, :y, :z][0...@arity], RationalField.new, :lex)
    inputs = @generators.map -> (p) export_poly(p, ring)
    basis = CertifiedGroebnerBasis.new(inputs, 24)
    @rules = []
    basis.basis.each_with_index -> (poly, i)
      p = import_poly(poly)
      head = @order.leading(p)
      if head == 0
        raise "inconsistent polynomial relations"
      repr = {}
      basis.representations[i].each_with_index -> (r, j)
        if !r.zero?()
          repr[j] = import_poly(r)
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
        remainder[id] = rest[id]
        rest.delete(id)
    [remainder, factors]

  # The standard monomials are a divisor-closed set. Grow it from 1,
  # stopping also on positive-dimensional quotients.
  -> dimension(limit)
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
    queue.size
