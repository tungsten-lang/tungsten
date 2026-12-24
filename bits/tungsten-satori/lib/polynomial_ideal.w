use algebra/groebner_certificates

IDEAL_MAX_AXES = 6
IDEAL_MAX_EQUATIONS = 8
QUOTIENT_MAX_DIMENSION = 32

# An untrusted source of polynomial combinations. Convert to core's
# dense exponent vectors only for overlapping leading monomials. Bring
# back each basis element's expression in the original equations, so
# neither the completion nor the normal form has to be trusted.
+ PolynomialIdeal
  -> new(@order, @arity, @generators)
    @ctx = @order.ctx
    @rules = []
    @fuel = 16384
    @products = {}
    @work = 65536
    if @arity > IDEAL_MAX_AXES || @generators.size > IDEAL_MAX_EQUATIONS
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
        exps[m[i]-1] = m[i+1]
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
      m = []
      term[1].each_with_index -> (e, i)
        if e > 0
          m.push(i+1)
          m.push(e)
      result[@ctx.intern_mono(m)] = q_make(term[0].numerator, term[0].denominator)
    result

  # A variable that occurs only as c*x in one equation is defined
  # by the remaining variables. Peel it and repeat. These rules are
  # triangular in peel order and independent of the residual ideal.
  -> peel(active)
    counts = {}
    possible = []
    active.each_with_index -> (index, pos)
      @generators[index].each -> (id, _q)
        mono = @ctx.monos[id]
        i = 0
        while i < mono.size
          axis = mono[i]
          counts[axis] = (counts[axis] || 0) + 1
          if mono.size == 2 && mono[i+1] == 1
            possible.push([pos, axis, id])
          i += 2
    possible.each -> (entry)
      if counts[entry[1]] == 1
        index = active.delete_at(entry[0])
        @rules.push([@generators[index], entry[2], {index => poly_const(Q_ONE)}])
        return true
    false

  -> complete()
    @rules = []
    active = []
    @generators.size.times -> (i) active.push(i)
    while peel(active)
      if active.empty?()
        return
    # Bound nonlinear growth separately from the number of equations.
    @degree_product = 1
    names = [:x, :y, :z, :w, :v, :u][0...@arity]
    @zeros = names.map -> (_name) 0
    ring = PolynomialRing.new(names, RationalField.new, :lex)
    inputs = active.map -> (index) export_poly(@generators[index], ring)
    basis = CertifiedGroebnerBasis.new(inputs, 64)
    basis.basis.each_with_index -> (poly, i)
      p = import_poly(poly)
      head = @order.leading(p)
      if head == 0
        raise "inconsistent polynomial relations"
      repr = {}
      basis.representations[i].each_with_index -> (r, j)
        if !r.zero?()
          repr[active[j]] = import_poly(r)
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
