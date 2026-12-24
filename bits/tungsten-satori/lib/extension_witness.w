# Search a small polynomial quotient using exact power coordinates.
# A basis is only a search aid. Every emitted function comes with a
# ring identity in the original equations, including repeated roots.
+ ExtensionWitness
  -> new(@order, @ty, @arity, divisors)
    @ctx = @order.ctx
    @ideal = PolynomialIdeal.new(@order, @arity, divisors)
    @fuel = [2048]

  -> cofactors(p)
    result = @ideal.divide(p)
    if !result[0].empty?()
      return nil
    result[1].map -> (q) discovery_function(q, @ctx, @ty, @arity)

  # Reduce between multiplications. Keep rows in terms of powers of H,
  # deferring construction of the cofactors until we have a solution.
  -> powers(generator, limit, target = nil)
    basis = {}
    power = poly_const(Q_ONE)
    n = 0
    while true
      row = @order.eliminate(power, {n => Q_ONE}, basis, @fuel)
      if row[0].empty?()
        return [basis, target == nil ? row[1] : nil]
      basis[@order.leading(row[0])] = row
      if target != nil
        answer = inverse(basis, target)
        if answer != nil
          return [basis, answer]
      if n == limit
        return [basis, nil]
      power = @ideal.divide(poly_mul(power, generator, @ctx), false)[0]
      n += 1

  -> inverse(basis, reduced)
    row = @order.eliminate(reduced, {}, basis, @fuel)
    if !row[0].empty?()
      return nil
    poly_scale(row[1], Q_NEG_ONE)

  -> witness(generator, coeffs, target)
    if coeffs == nil
      return nil
    # Horner evaluation in the ambient polynomial ring. The final
    # division supplies a single identity P(H) - T = sum_i U_i D_i.
    p = {}
    i = 8
    while i >= 0
      if p.size * generator.size > 192
        return nil
      p = poly_mul(p, generator, @ctx)
      if coeffs[i] != nil
        p = poly_add(p, poly_const(coeffs[i]))
      i -= 1
    if target != nil
      p = poly_add(p, poly_scale(target, Q_NEG_ONE))
    factors = cofactors(p)
    if factors == nil
      return nil
    [discovery_univariate(coeffs, @ctx, @ty), factors]

  -> synthesize(generator, target)
    if @order.leading(generator) == 0
      return nil
    reduced = target == nil ? nil : @ideal.divide(target, false)[0]
    rows = powers(generator, 8, reduced)
    choice = witness(generator, rows[1], target)
    if choice == nil
      return nil
    "use " + ([choice[0]] + choice[1]).join(", ")

  # With n standard monomials, H generates the quotient precisely when
  # 1,H,...,H^(n-1) have rank n. For H of parameter degree d their
  # determinant has degree at most d*n*(n-1)/2. Test distinct integers
  # up to that bound plus one, even if the first six all collide.
  -> primitive(family, targets, free)
    n = @ideal.dimension(8)
    if n == nil && free
      return []
    # A specified family may only ask for one projection. Preserve
    # bounded inverse search even outside finite, monogenic quotients.
    bound = n == nil ? 6 : (family.size - 1) * n * (n-1) / 2 + 1
    reduced = targets.map -> (t) @ideal.divide(t, false)[0]
    choices = []
    k = free ? 0 : 1
    while k <= bound && choices.size < 3
      generator = {}
      power = 1
      family.each -> (p)
        poly_add_scaled!(generator, p, [power, 1])
        power *= k
      if @order.leading(generator) != 0
        begin
          step = represent(generator, k, n, free, targets, reduced)
        rescue limit
          # Keep earlier solutions if a later trial exceeds the budget.
          break
        if step != nil
          choices.push(step)
      k += 1
    choices

  -> represent(generator, k, n, free, targets, reduced)
    basis = powers(generator, n == nil ? 8 : n-1)[0]
    if free && basis.size != n
      return nil
    first = free ? discovery_function(generator, @ctx, @ty, @arity) : k.to_s
    functions = [first]
    factors = []
    targets.each_with_index -> (t, i)
      result = witness(generator, inverse(basis, reduced[i]), t)
      if result == nil
        return nil
      functions.push(result[0])
      factors = factors + result[1]
    "use " + (functions + factors).join(", ")
