# Proposal generators for statement-only search. Neither a simplex solution nor
# a guessed intermediate inequality is evidence. The ordinary tactics must
# prove each constraint and every proposed lemma in the original context.

# Match polynomial coefficients in the universally quantified variables.
# A monomial containing one unknown coefficient contributes to its column.
# Other monomials contribute to the constant column of the same equation.
+ PolynomialWitness
  -> new(@probe)
    @limit = 7

  -> synthesize(ex)
    if !ex.ty.fun? || !["rat", "real"].include?(ex.ty.dom.name)
      return nil
    @ty = ex.ty.dom
    @binary = ex.ty.cod.fun? && ty_eq(ex.ty.cod.dom, @ty) && ty_eq(ex.ty.cod.cod, @ty)
    if !@binary && !ty_eq(ex.ty.cod, @ty)
      return nil
    # Univariate powers share one basis. For binary forms try each
    # homogeneous degree separately, preferring high vanishing at x=0.
    @degree = @binary ? 0 : @limit
    while @degree <= @limit
      answer = fit(ex)
      if answer != nil
        return answer
      @degree += 1
    nil

  -> fit(ex)
    @rows = []
    @bounds = 0
    @strict = false
    @ctx = RingCtx.new(@ty.name)
    @columns = {}
    @budget = [1024]
    x = mk_var(fresh_name("§point", [ex]), @ty)
    y = mk_var(fresh_name("§second", [ex]), @ty)
    plus = @probe.k.mk_const("+", ty_funs([@ty, @ty], @ty))
    times = @probe.k.mk_const("*", ty_funs([@ty, @ty], @ty))
    power = @probe.k.mk_const("^", ty_funs([@ty, ty_nat], @ty))
    model = nil
    i = 0
    while i <= @degree
      coeff = mk_var(fresh_name("§coeff" + i.to_s, [ex]), @ty)
      @columns[@ctx.atom(coeff)] = i
      term = coeff
      if @binary && @degree > i
        term = mk_apps(times, [term, mk_apps(power, [x, mk_lit(@degree - i, ty_nat)])])
      if i > 0
        term = mk_apps(times, [term, mk_apps(power, [@binary ? y : x, mk_lit(i, ty_nat)])])
      model = i == 0 ? term : mk_apps(plus, [model, term])
      i += 1
    begin
      @model = mk_lam(x, @binary ? mk_lam(y, model) : model)
      opened = dest_lam_fresh(ex, [@model])
      @unknown = opened[0]
      collect(opened[1])
    rescue _err
      return nil
    if @rows.empty?() || @rows.size > 64
      return nil
    solution = solve
    if solution == nil
      return nil
    terms = []
    i = 0
    while i < solution.size
      a = solution[i]
      if !q_zero?(a)
        coeff = show_lit(mk_lit(a, @ty))
        factors = []
        if @binary && @degree > i
          factors.push(@degree - i == 1 ? "u" : "u^" + (@degree - i).to_s)
        if i > 0
          factors.push(i == 1 ? "t" : "t^" + i.to_s)
        if factors.empty?()
          terms.push(coeff)
        else
          terms.push((a == Q_ONE ? "" : "(" + coeff + ")*") + factors.join("*"))
      i += 1
    (@binary ? "use fun u t => " : "use fun t => ") + (terms.empty?() ? "0" : terms.join(" + "))

  # Expand only first-order applications. In particular f(f(...)) must
  # not duplicate a large argument many times per nesting level.
  -> expand(t)
    if t.tag != :app || !tm_contains?(t, @unknown)
      return t
    if @binary && t.a.tag == :app && tm_eq(t.a.a, @unknown)
      if tm_contains?(t.a.b, @unknown) || tm_contains?(t.b, @unknown)
        raise "nested unknown"
      return tm_instantiate(tm_instantiate(@model.b, t.a.b, 0).b, t.b, 0)
    if tm_eq(t.a, @unknown)
      if @binary || tm_contains?(t.b, @unknown)
        raise "partial or nested unknown"
      return tm_instantiate(@model.b, t.b, 0)
    mk_app(expand(t.a), expand(t.b))

  -> collect(t)
    @budget[0] -= 1
    if @budget[0] <= 0 || @rows.size > 64
      raise "constraint limit"
    if binop_opcode(t) == OP_AND
      collect(t.a.b)
      collect(t.b)
      return
    q = dest_unop_op(t, OP_ALL)
    if q != nil && q.tag == :lam
      collect(dest_lam_fresh(q, [t])[1])
      return
    if !cmp_rel?(t) || !ty_eq(type_of(t.b), @ty)
      return
    a = expand(t.a.b)
    b = expand(t.b)
    recurrence_ring_cost(a, @ty.name, @budget, @limit, 512)
    recurrence_ring_cost(b, @ty.name, @budget, @limit, 512)
    poly = poly_add(ring_norm(a, @ty.name, @ctx), poly_scale(ring_norm(b, @ty.name, @ctx), Q_NEG_ONE))
    rows = {}
    poly.each -> (mid, value)
      monomial = @ctx.monos[mid]
      rest = []
      column = @degree + 1
      j = 0
      while j < monomial.size
        id = monomial[j]
        if @columns.has_key?(id)
          if column <= @degree || monomial[j+1] != 1
            raise "nonlinear coefficient constraint"
          column = @columns[id]
        else
          rest.push(id)
          rest.push(monomial[j+1])
        j += 2
      key = @ctx.intern_mono(rest)
      if rows[key] == nil
        rows[key] = Array.new(@degree + 2, Q_ZERO)
      rows[key][column] = value
    op = binop_opcode(t)
    if op != OP_EQ
      # Only ground inequalities constrain the LP. A sign condition
      # for all x must be proved on the resulting polynomial itself.
      if rows.size != 1 || !rows.has_key?(0)
        return
      @bounds += 1
      @strict = @strict || op == OP_LT
    rows.each -> (_key, row) @rows.push([row, op])

  # Add basis monomials one by one. Each coefficient is the difference of two
  # nonnegative variables. Give each inequality a slack and maximize a
  # shared margin (capped at one) for strict inequalities.
  -> solve
    n = 1
    while n <= @degree + 1
      answer = feasible(n)
      if answer != nil
        return answer
      n += 1
    nil

  -> feasible(n)
    rows = []
    rhs = []
    slack = 2*n
    margin = slack + @bounds
    width = margin + (@strict ? 2 : 0)
    @rows.each -> (entry)
      input = entry[0]
      op = entry[1]
      row = Array.new(width, Q_ZERO)
      flip = input.last[0] > 0
      i = 0
      while i < n
        row[2*i] = flip ? q_neg(input[i]) : input[i]
        row[2*i+1] = q_neg(row[2*i])
        i += 1
      if op != OP_EQ
        row[slack] = flip ? Q_NEG_ONE : Q_ONE
        if op == OP_LT
          row[margin] = row[slack]
        slack += 1
      rows.push(row)
      rhs.push(flip ? input.last : q_neg(input.last))
    cost = Array.new(width, Q_ZERO)
    if @strict
      cap = Array.new(width, Q_ZERO)
      cap[margin] = Q_ONE
      cap[margin+1] = Q_ONE
      rows.push(cap)
      rhs.push(Q_ONE)
      cost[margin] = Q_NEG_ONE
    result = simplex_min(rows, rhs, cost, width)
    if result == nil || (@strict && q_zero?(result[0][margin]))
      return nil
    x = Array.new(n)
    i = 0
    while i < n
      x[i] = q_sub(result[0][2*i], result[0][2*i+1])
      i += 1
    x

# Invent cuts from the residual polynomial after spending one hypothesis,
# proportional squared quantities, or a binary quadratic form.
+ AlgebraicCuts
  -> new(@probe)

  -> propose(goal)
    c = @probe.d.beta_norm_term(goal.concl)
    cmp = dest_cmp_rel(c)
    if cmp == nil || goal.hyps.size > 12
      return []
    @ty = type_of(cmp[1])
    if !["rat", "real"].include?(@ty.name)
      return []
    @ctx = RingCtx.new(@ty.name)
    @cuts = []
    begin
      target = difference(cmp)
      if cmp[0] == "="
        proportional(goal, c)
      else
        vertex(target)
        goal.hyps.each -> (hyp)
          rel = dest_cmp_rel(hyp[1])
          if rel != nil && ty_eq(type_of(rel[1]), @ty)
            gap = difference(rel)
            vertex(poly_add(target, poly_scale(gap, Q_NEG_ONE)))
            if rel[0] == "="
              multiplier(target, gap, rel)
        form = binary_form_coefficients(@probe.k, cmp)
        if form != nil
          a = "(" + tm_show(form[0]) + ")"
          b = "((" + tm_show(form[1]) + ")/2)"
          d = "(" + tm_show(form[2]) + ")"
          x = "(" + tm_show(form[3]) + ")"
          y = "(" + tm_show(form[4]) + ")"
          @cuts.push("0 ≤ (" + a + "*" + x + " + " + b + "*" + y + ")^2 + (" +
            a + "*" + d + " - " + b + "^2)*" + y + "^2")
    rescue _err
      return []
    @cuts

  -> difference(cmp)
    recurrence_ring_cost(cmp[1], @ty.name, [96])
    recurrence_ring_cost(cmp[2], @ty.name, [96])
    poly_add(ring_norm(cmp[2], @ty.name, @ctx), poly_scale(ring_norm(cmp[1], @ty.name, @ctx), Q_NEG_ONE))

  -> vertex(poly)
    if poly.size > 3
      return
    @ctx.atoms.each -> (_key, bucket)
      bucket.each -> (entry)
        id = entry[1]
        a = poly[@ctx.intern_mono([id, 2])]
        b = poly[@ctx.intern_mono([id, 1])]
        if a != nil && a[0] > 0 && b != nil && (poly.size == 2 || poly.has_key?(0))
          shift = q_div(b, q_add(a, a))
          cut = "0 ≤ ((" + tm_show(entry[0]) + ") + (" + show_lit(mk_lit(shift, @ty)) + "))^2"
          if !@cuts.include?(cut)
            @cuts.push(cut)

  # In a constrained quadratic form, a multiple of a linear equality
  # can remove every mixed term. Infer the scale from a shared term,
  # and propose the product only if the remainder is a sum of squares.
  -> multiplier(target, gap, rel)
    if target.size > 24 || gap.size > 12 || @ctx.atoms.size > 12
      return
    @ctx.atoms.each -> (_key, bucket)
      bucket.each -> (entry)
        mid = @ctx.intern_mono([entry[1], 1])
        atom = {}
        atom[mid] = Q_ONE
        product = poly_mul(gap, atom, @ctx)
        product.each -> (m, value)
          if target[m] != nil && !even_powers?(m)
            scale = q_neg(q_div(target[m], value))
            rest = poly_add(target, poly_scale(product, scale))
            if sum_of_squares?(rest)
              x = "(" + tm_show(entry[0]) + ")"
              @cuts.push(x + " * (" + tm_show(rel[1]) + ") = " + x + " * (" + tm_show(rel[2]) + ")")
            break

  -> sum_of_squares?(p)
    p.each -> (id, value)
      if value[0] < 0 || !even_powers?(id)
        return false
    true

  -> even_powers?(mid)
    powers = @ctx.monos[mid]
    i = 1
    while i < powers.size
      if powers[i] % 2 != 0
        return false
      i += 2
    true

  -> proportional(goal, c)
    squares = []
    goal.hyps.each -> (h)
      p = h[1]
      if binop_opcode(p) == OP_EQ && binop_opcode(p.a.b) == OP_POW && ty_eq(type_of(p.b), @ty) &&
          p.a.b.b.tag == :lit && p.a.b.b.val == 2 && p.b.tag == :lit && p.b.val[0] > 0 &&
          tm_contains?(c, p.a.b.a.b)
        squares.push([p.a.b.a.b, p.b.val])
    squares.each -> (x)
      squares.each -> (y)
        if !tm_eq(x[0], y[0])
          ratio = q_div(y[1], x[1])
          i = 1
          while i <= 32
            if ratio[1] == 1 && ratio[0] == i*i
              @cuts.push(tm_show(y[0]) + " = " + i.to_s + " * (" + tm_show(x[0]) + ")")
              break
            i += 1
