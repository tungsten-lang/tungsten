# Proposal generators for statement-only search. Neither a simplex solution nor
# a guessed intermediate inequality is evidence. The ordinary tactics must
# prove each constraint and every proposed lemma in the original context.

# Match polynomial coefficients in the universally quantified variables.
# A monomial containing one unknown coefficient contributes to its column.
# Other monomials contribute to the constant column of the same equation.
+ PolynomialWitness
  ro :refinements

  -> new(@probe)
    @limit = 7
    @refinements = 0

  # A prefix of unknown natural exponents can accompany the function.
  # Open them as distinct variables and keep their scaling laws separate
  # from the linear coefficient system.
  -> synthesize(ex)
    @fraction = false
    @trials = 128
    @indices = []
    while ex != nil && ex.tag == :lam && ty_eq(ex.ty, ty_nat)
      if @indices.size >= 2
        return nil
      opened = dest_lam_fresh(ex, @indices)
      @indices.push(opened[0])
      ex = dest_unop_op(opened[1], OP_EX)
    if ex == nil || ex.tag != :lam
      return nil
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
    if !@binary && @indices.empty?()
      # P/Q uses a fixed Q(0) = 1 and columns P0,Q1,P1,...,Q4,P4.
      @fraction = true
      @degree = 8
      return fit(ex)
    nil

  -> fit(ex)
    @rows = []
    @checks = []
    @axes = {}
    @points = [Q_ZERO]
    @scaling = @indices.map -> (_) []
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
    denominator = mk_lit(Q_ONE, @ty)
    @times = times
    i = 0
    while i <= @degree
      coeff = mk_var(fresh_name("§coeff" + i.to_s, [ex]), @ty)
      @columns[@ctx.atom(coeff)] = i
      term = coeff
      if @binary && @degree > i
        term = mk_apps(times, [term, mk_apps(power, [x, mk_lit(@degree - i, ty_nat)])])
      exponent = @fraction ? (i+1)/2 : i
      if exponent > 0
        term = mk_apps(times, [term, mk_apps(power, [@binary ? y : x, mk_lit(exponent, ty_nat)])])
      if @fraction && i % 2 == 1
        denominator = mk_apps(plus, [denominator, term])
      else
        model = i == 0 ? term : mk_apps(plus, [model, term])
      i += 1
    begin
      @model = mk_lam(x, @binary ? mk_lam(y, model) : model)
      if @fraction
        @denominator = mk_lam(x, denominator)
      opened = dest_lam_fresh(ex, [@model])
      @unknown = opened[0]
      collect(opened[1])
    rescue _err
      return nil
    if @rows.empty?() && @checks.empty?() && @indices.empty?()
      return nil
    if @scaling.any?(-> (laws) laws.empty?())
      return nil
    result = fit_parameters([], [])
    if result == nil
      return nil
    weights = result[0].map -> (n) n.to_s
    solution = result[1]
    terms = []
    divisor = ["1"]
    i = 0
    while i < solution.size
      a = solution[i]
      if !q_zero?(a)
        coeff = show_lit(mk_lit(a, @ty))
        factors = []
        if @binary && @degree > i
          factors.push(@degree - i == 1 ? "u" : "u^" + (@degree - i).to_s)
        exponent = @fraction ? (i+1)/2 : i
        if exponent > 0
          factors.push(exponent == 1 ? "t" : "t^" + exponent.to_s)
        out = @fraction && i % 2 == 1 ? divisor : terms
        if factors.empty?()
          out.push(coeff)
        else
          out.push((a == Q_ONE ? "" : "(" + coeff + ")*") + factors.join("*"))
      i += 1
    body = terms.empty?() ? "0" : terms.join(" + ")
    if @fraction
      if divisor.size == 1
        return nil
      body = "(" + body + ")/(" + divisor.join(" + ") + ")"
    function = (@binary ? "fun u t => " : "fun t => ") + body
    weights.push(function)
    "use " + weights.join(", ")

  # Substitute one natural exponent at a time and add the resulting
  # identities to this branch's coefficient system. Checking feasibility
  # with the whole basis prunes impossible scales before trying the next
  # exponent. A point fit alone can select the wrong polynomial.
  -> fit_parameters(weights, extra)
    index = weights.size
    if @rows.size + extra.size > 64
      return nil
    if !@indices.empty?() && (!@rows.empty?() || !extra.empty?()) && feasible(@degree + 1, extra) == nil
      return nil
    if index == @indices.size
      solution = solve(extra)
      return solution == nil ? nil : [weights, solution]
    n = 0
    while n <= 24 && @trials > 0
      @trials -= 1
      assigned = weights + [n]
      subst = {}
      assigned.each_with_index -> (v, i) subst[@indices[i].vkey] = mk_lit(v, ty_nat)
      branch = extra + []
      nodes = [1024]
      begin
        @scaling[index].each -> (law)
          rows = coefficient_rows(tm_subst(law[0], subst), tm_subst(law[1], subst), nodes, 24)
          rows.each -> (_key, row) branch.push([row, OP_EQ])
      rescue _err
        n += 1
        next
      answer = fit_parameters(assigned, branch)
      if answer != nil
        return answer
      n += 1
    nil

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
      if t.b.tag == :lit && @points.size < 16 && !@points.include?(t.b.val)
        @points.push(t.b.val)
      return tm_instantiate(@model.b, t.b, 0)
    mk_app(expand(t.a), expand(t.b))

  # Clear one common unknown denominator per equation. Only affine
  # occurrences of f at the same input are allowed. This is a proposal
  # step: field_simp must prove nonvanishing in the actual context.
  -> argument(t)
    if t.tag != :app
      return nil
    if tm_eq(t.a, @unknown)
      return t.b
    x = argument(t.a)
    x == nil ? argument(t.b) : x

  -> cleared(t, x, divisor)
    if !tm_free_in?(@unknown, t)
      return mk_apps(@times, [t, divisor])
    if t.tag != :app
      raise "partial rational function"
    if tm_eq(t.a, @unknown) && tm_eq(t.b, x)
      return tm_instantiate(@model.b, x, 0)
    if t.a.tag == :const && t.a.op == OP_NEG
      return mk_app(t.a, cleared(t.b, x, divisor))
    op = binop_opcode(t)
    if op == OP_ADD || op == OP_SUB
      return mk_apps(t.a.a, [cleared(t.a.b, x, divisor), cleared(t.b, x, divisor)])
    if op == OP_MUL && !tm_free_in?(@unknown, t.a.b)
      return mk_app(t.a, cleared(t.b, x, divisor))
    if (op == OP_MUL || op == OP_DIV) && !tm_free_in?(@unknown, t.b)
      return mk_apps(t.a.a, [cleared(t.a.b, x, divisor), t.b])
    raise "expected an affine rational constraint"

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
      opened = dest_lam_fresh(q, [t])
      if ty_eq(opened[0].ty, @ty)
        @axes[@ctx.atom(opened[0])] = true
      collect(opened[1])
      return
    if !cmp_rel?(t) || !ty_eq(type_of(t.b), @ty)
      return
    a = nil
    b = nil
    if @fraction
      if binop_opcode(t) != OP_EQ
        return
      x = argument(t)
      if x == nil || tm_free_in?(@unknown, x)
        return
      divisor = tm_instantiate(@denominator.b, x, 0)
      a = cleared(t.a.b, x, divisor)
      b = cleared(t.b, x, divisor)
    else
      a = expand(t.a.b)
      b = expand(t.b)
    index = nil
    @indices.each_with_index -> (v, i)
      if tm_free_in?(v, t)
        if binop_opcode(t) != OP_EQ
          raise "expected an exponent identity"
        index = i
    if index != nil
      @scaling[index].push([a, b])
      return
    rows = coefficient_rows(a, b, @budget, @limit)
    op = binop_opcode(t)
    if op != OP_EQ && (rows.size != 1 || !rows.has_key?(0))
      remember_sign(rows, op)
      return
    rows.each -> (_key, row) add_row(row, op)

  -> coefficient_rows(a, b, budget, limit)
    recurrence_ring_cost(a, @ty.name, budget, limit, 512)
    recurrence_ring_cost(b, @ty.name, budget, limit, 512)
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
    rows

  -> add_row(row, op)
    if op != OP_EQ
      @bounds += 1
      @strict = @strict || op == OP_LT
    @rows.push([row, op])

  # A universal comparison in one variable is a polynomial whose
  # coefficients are affine rows in the unknowns. Preserve those rows
  # for both evaluation and generation of new constraints.
  -> remember_sign(rows, op)
    axis = nil
    powers = []
    rows.each -> (mid, row)
      mono = @ctx.monos[mid]
      degree = 0
      if mid != 0
        if mono.size != 2 || !@axes.has_key?(mono[0]) || mono[1] > 16
          return
        if axis != nil && axis != mono[0]
          return
        axis = mono[0]
        degree = mono[1]
      while powers.size <= degree
        powers.push(nil)
      powers[degree] = row
    if axis != nil && @checks.size < 8
      @checks.push([powers, op])

  -> value(row, solution)
    if row == nil
      return Q_ZERO
    v = row.last
    solution.each_with_index -> (x, i) v = q_add(v, q_mul(row[i], x))
    v

  -> point_row(powers, q, derivative = false)
    row = Array.new(@degree + 2, Q_ZERO)
    i = powers.size - 1
    while i >= (derivative ? 1 : 0)
      j = 0
      while j < row.size
        row[j] = q_mul(row[j], q)
        if powers[i] != nil
          coeff = powers[i][j]
          row[j] = q_add(row[j], derivative ? q_mul([i, 1], coeff) : coeff)
        j += 1
      i -= 1
    row

  # A nonnegative polynomial forced to vanish at an interior point
  # also has zero derivative there. This avoids approaching double
  # roots through an endless sequence of nearby rational samples.
  -> contacts(powers)
    @points.each -> (q)
      row = point_row(powers, q)
      neg = row.map -> (v) q_neg(v)
      if @rows.any?(-> (entry) entry[1] == OP_EQ && (entry[0] == row || entry[0] == neg))
        tangent = point_row(powers, q, true)
        if !@rows.any?(-> (entry) entry[1] == OP_EQ && entry[0] == tangent)
          add_row(tangent, OP_EQ)

  -> refine(solution)
    # Consider every sign before resolving. Repeatedly tightening a
    # lower bound alone could starve a conflicting upper bound.
    changed = false
    @checks.each -> (check)
      powers = check[0]
      op = check[1]
      # Stored rows represent lhs - rhs. Sign search wants rhs - lhs.
      cs = powers.map -> (row) q_neg(value(row, solution))
      while cs.size > 1 && q_zero?(cs.last)
        cs.pop
      point = PolynomialSign.new(@probe).violation_point(cs, op == OP_LT, @ty)
      if point == nil
        next
      if @refinements >= 16 || point[0].abs.bit_length > 128 || point[1].bit_length > 128
        return :stop
      row = point_row(powers, point)
      violation = value(row, solution)
      if violation[0] < 0 || (op == OP_LE && q_zero?(violation))
        return :stop
      add_row(row, op)
      if op == OP_LE
        contacts(powers)
      @refinements += 1
      changed = true
    changed ? :retry : :done

  # Retain counterexamples across successively larger bases. Even a
  # candidate with no detected violation must pass ordinary proof search.
  -> solve(extra)
    n = 1
    while n <= @degree + 1 && @rows.size + extra.size <= 64
      answer = @rows.empty?() && extra.empty?() ? Array.new(n, Q_ZERO) : feasible(n, extra)
      if answer == nil
        n += 1
        next
      status = refine(answer)
      if status == :done
        return answer
      if status == :stop
        return nil
    nil

  # A lower degree candidate may violate a bound arbitrarily far out.
  # In this basis the leading row of lhs - rhs must vanish for odd
  # degree, or be nonpositive for even degree. Recompute it when a new
  # monomial is enabled, since a higher power can change the tail.
  -> tail_constraints(n)
    tails = []
    @checks.each -> (check)
      powers = check[0]
      j = powers.size - 1
      while j > 0
        row = powers[j]
        if row != nil
          i = 0
          while i < n && q_zero?(row[i])
            i += 1
          if i < n || !q_zero?(row.last)
            tails.push([row, j % 2 == 0 ? OP_LE : OP_EQ])
            break
        j -= 1
    tails

  # Each coefficient is a difference of two nonnegative variables.
  # Strict inequalities share a positive margin capped at one.
  -> feasible(n, extra)
    rows = []
    rhs = []
    slack = 2*n
    tails = @refinements > 0 ? tail_constraints(n) : []
    margin = slack + @bounds + tails.size
    width = margin + (@strict ? 2 : 0)
    inputs = extra.empty?() ? @rows : @rows + extra
    if !tails.empty?()
      inputs = inputs + tails
    inputs.each -> (entry)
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
        common_factor(cmp)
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

  # Removing an outer scale suggests a smaller comparison. It is
  # useful only if the proof can recover the original direction.
  -> common_factor(cmp)
    left = cmp[1]
    right = cmp[2]
    if binop_opcode(left) != OP_MUL || binop_opcode(right) != OP_MUL
      return
    pairs = [[left.a.b, left.b], [left.b, left.a.b]]
    pairs.each -> (pair)
      other = nil
      if tm_eq(pair[0], right.a.b)
        other = right.b
      elsif tm_eq(pair[0], right.b)
        other = right.a.b
      if other != nil
        @cuts.push("(" + tm_show(pair[1]) + ") " + cmp[0] + " (" + tm_show(other) + ")")

  -> vertex(poly)
    if poly.size > 12
      return
    # Separable quadratics can require several independent shifts.
    poly.each -> (mid, _)
      powers = @ctx.monos[mid]
      if powers.size > 2 || (powers.size == 2 && powers[1] > 2)
        return
    @ctx.atoms.each -> (_key, bucket)
      bucket.each -> (entry)
        id = entry[1]
        a = poly[@ctx.intern_mono([id, 2])]
        b = poly[@ctx.intern_mono([id, 1])]
        if a != nil && a[0] > 0 && b != nil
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
