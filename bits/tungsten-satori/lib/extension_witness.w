# Compute in a quotient by one or more polynomial relations. Keep
# explicit cofactors so the final certificate is just a ring identity.
# Nothing here assumes that the quotient is a field.
+ ExtensionWitness
  -> new(@order, @ty, @arity)
    @ctx = @order.ctx
    @fuel = [512]

  # Write p = remainder + sum_i D_i * Q_i. Leading terms that have no
  # divisor must stay in the remainder even when later terms reduce.
  -> divide(p)
    rest = p.dup
    remainder = {}
    factors = []
    @rules.each -> (_rule) factors.push({})
    while !rest.empty?()
      @fuel[0] -= 1
      if @fuel[0] < 0 || rest.size > 96
        raise "extension reduction limit"
      id = @order.leading(rest)
      i = 0
      while i < @rules.size
        rule = @rules[i]
        head = rule[1]
        term = @order.quotient(@ctx.monos[id], @ctx.monos[head])
        if term != nil
          # Several divisors may match. Cancel this leading term once.
          coeff = q_div(rest[id], rule[0][head])
          multiple = {@ctx.intern_mono(term) => coeff}
          poly_add_scaled!(factors[i], multiple, Q_ONE)
          poly_add_scaled!(rest, poly_mul(multiple, rule[0], @ctx), Q_NEG_ONE)
          break
        i += 1
      if i == @rules.size
        remainder[id] = rest[id]
        rest.delete(id)
    [remainder, factors]

  # For a candidate generator H, reduce 1,H,H²,... and seek the first
  # linear dependence. With a target T, instead find the first prefix
  # spanning T. Row operations also track the polynomial in H.
  -> synthesize(generator, divisors, target, prefix = [])
    @rules = []
    divisors.each -> (p)
      head = @order.leading(p)
      if head == 0
        return nil
      @rules.push([p, head])
    if @order.leading(generator) == 0
      return nil
    basis = {}
    columns = []
    desired = target == nil ? nil : divide(target)
    pending = desired == nil ? nil : [desired[0], {}]
    power = poly_const(Q_ONE)
    n = 0
    while n <= 8
      column = divide(power)
      columns.push(column[1])
      row = @order.eliminate(column[0], {n => Q_ONE}, basis, @fuel)
      if row[0].empty?()
        if desired != nil
          return nil
        return script(row[1], columns, nil, prefix)
      basis[@order.leading(row[0])] = row
      if pending != nil
        pending = @order.eliminate(pending[0], pending[1], basis, @fuel)
        if pending[0].empty?()
          return script(poly_scale(pending[1], Q_NEG_ONE), columns, desired[1], prefix)
      if power.size * generator.size > 192
        return nil
      power = poly_mul(power, generator, @ctx)
      n += 1
    nil

  -> script(coeffs, columns, subtract, prefix)
    choices = prefix + [discovery_univariate(coeffs, @ctx, @ty)]
    @rules.each_with_index -> (_rule, i)
      factor = {}
      if subtract != nil
        poly_add_scaled!(factor, subtract[i], Q_NEG_ONE)
      coeffs.each -> (degree, q)
        poly_add_scaled!(factor, columns[degree][i], q)
      choices.push(discovery_function(factor, @ctx, @ty, @arity))
    "use " + choices.join(", ")
