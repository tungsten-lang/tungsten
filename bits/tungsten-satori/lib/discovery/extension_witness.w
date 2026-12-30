# Search a small polynomial quotient using exact power coordinates.
# A basis is only a search aid. Every emitted function comes with a
# ring identity in the original equations, including repeated roots.
+ ExtensionWitness
  ro :divisors, :primitive_status

  -> new(@order, @ty, @arity, divisors)
    @ctx = @order.ctx
    @ideal = PolynomialIdeal.new(@order, @arity, divisors)
    @fuel = [24576]
    @width = divisors.size
    @divisors = divisors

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
      power = @ideal.multiply(power, generator)
      n += 1

  -> inverse(basis, reduced)
    row = @order.eliminate(reduced, {}, basis, @fuel)
    if !row[0].empty?()
      return nil
    poly_scale(row[1], Q_NEG_ONE)

  -> witness(generator, coeffs, target)
    if coeffs == nil
      return nil
    degree = 0
    coeffs.each -> (i, _q)
      if i > degree
        degree = i
    if generator.size > 1 && (degree > 8 || generator.size > 2)
      return factored_witness(generator, coeffs, target, degree)
    # Sparse certificates are usually shorter after combining like terms.
    p = {}
    i = degree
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
    rows = powers(generator, QUOTIENT_MAX_DIMENSION, reduced)
    choice = witness(generator, rows[1], target)
    if choice == nil
      return nil
    "use " + ([choice[0]] + choice[1]).join(", ")

  # Reduce each Horner step H*R + a_i = R' + sum_j q_ij D_j.
  # Its contribution to the final multiplier is H^i*q_ij. Keep H
  # factored in the script so only the checker needs to expand it.
  -> factored_witness(generator, coeffs, target, degree)
    # Bound the number of products in a power at replay as well.
    terms = 1
    j = 1
    while j < generator.size
      terms = terms * (degree + j) / j
      if terms > 1024
        return nil
      j += 1
    h = "(" + discovery_expression(generator, @ctx, @ty, @arity) + ")"
    factors = []
    @width.times -> (_i) factors.push([])
    remainder = {}
    i = degree
    while i >= 0
      p = poly_mul(remainder, generator, @ctx)
      if coeffs[i] != nil
        p = poly_add(p, poly_const(coeffs[i]))
      if i == 0 && target != nil
        p = poly_add(p, poly_scale(target, Q_NEG_ONE))
      row = @ideal.divide(p)
      remainder = row[0]
      row[1].each_with_index -> (factor, index)
        if !factor.empty?()
          term = discovery_expression(factor, @ctx, @ty, @arity)
          if i > 0
            multiple = h + (i > 1 ? "^" + i.to_s : "")
            if factor.size == 1 && factor[0] == Q_ONE
              term = multiple
            else
              term = (factor.size > 1 ? "(" + term + ")" : term) + "*" + multiple
          factors[index].push(term)
      i -= 1
    if !remainder.empty?()
      return nil
    functions = factors.map -> (parts) discovery_lambda(parts.empty?() ? "0" : parts.join(" + "), @arity)
    [discovery_univariate(coeffs, @ctx, @ty), functions]

  # A supplied family need only recover the requested projection.
  # Bound positive scalar trials by the degree of the power determinant
  # when the quotient is small, retaining the shared work budget.
  -> parameterized(family, target, scalar = nil)
    standard = @ideal.standard_monomials(QUOTIENT_MAX_DIMENSION)
    n = standard == nil ? nil : standard.size
    bound = n == nil ? 6 : (family.size - 1) * n * (n-1) / 2 + 1
    if scalar != nil
      bound = 1
    reduced = @ideal.divide(target, false)[0]
    choices = []
    k = 1
    while k <= bound && choices.size < 3
      generator = {}
      q = scalar == nil ? [k, 1] : scalar
      power = Q_ONE
      family.each -> (p)
        poly_add_scaled!(generator, p, power)
        power = q_mul(power, q)
      if @order.leading(generator) != 0
        begin
          rows = powers(generator, n == nil ? QUOTIENT_MAX_DIMENSION : n-1, reduced)
          choice = witness(generator, rows[1], target)
          if choice != nil
            choices.push("use " + ([show_lit(mk_lit(q, @ty)), choice[0]] + choice[1]).join(", "))
        rescue limit
          break
      k += 1
    choices

  -> primitive(targets, samples)
    standard = @ideal.standard_monomials(QUOTIENT_MAX_DIMENSION)
    if standard == nil
      @primitive_status = :dimension_limit
      return []
    reduced = targets.map -> (t) @ideal.divide(t, false)[0]
    search = PrimitiveSearch.new(self, @ctx, standard)
    choices = search.solve(targets, reduced, samples)
    @primitive_status = search.status
    choices

  -> represent(generator, basis, targets, reduced)
    functions = [discovery_function(generator, @ctx, @ty, @arity)]
    factors = []
    targets.each_with_index -> (t, i)
      result = witness(generator, inverse(basis, reduced[i]), t)
      if result == nil
        return nil
      functions.push(result[0])
      factors = factors + result[1]
    "use " + (functions + factors).join(", ")
