# Find a simultaneous change of coordinates from polynomial identities.
# Replace each unknown function with a row of a symbolic matrix. Equate
# coefficients in the universally quantified variables, leaving polynomial
# equations in the matrix entries. Only the displayed functions leave this
# search. DETOUR checks all invariants and normalization conditions again.
+ SymmetryWitness
  -> new(@probe)
    nil

  -> propose(ex)
    functions = []
    body = nil
    while ex != nil && ex.tag == :lam && functions.size < 3
      opened = dest_lam_fresh(ex, functions)
      functions.push(opened[0])
      body = opened[1]
      ex = dest_unop_op(body, OP_EX)
    @n = functions.size
    if @n < 2 || ex != nil || !functions[0].ty.fun?()
      return []
    @ty = functions[0].ty.dom
    expected = ty_funs(Array.new(@n, @ty), @ty)
    if !["rat", "real"].include?(@ty.name) || !functions.all?(-> (v) ty_eq(v.ty, expected))
      return []
    @answers = []
    @fuel = 512
    @plus = @probe.k.mk_const("+", ty_funs([@ty, @ty], @ty))
    @times = @probe.k.mk_const("*", ty_funs([@ty, @ty], @ty))
    fit(functions, body, @n)
    if @answers.empty?() && @fuel > 0
      fit(functions, body, @n+1)
    @answers

  # Try the linear model before introducing an extra translation column.
  -> fit(functions, body, width)
    @width = width
    @count = @n * width
    @ctx = RingCtx.new(@ty.name)
    @model = {}
    @equations = []
    @budget = [1024]
    args = []
    @n.times -> (i) args.push(mk_var(fresh_name("§x" + i.to_s, [body]), @ty))
    functions.each_with_index -> (f, i)
      row = nil
      width.times -> (j)
        name = "§m" + i.to_s + j.to_s
        c = mk_var(fresh_name(name, [body]), @ty)
        @ctx.atom(c)
        value = j == @n ? c : mk_apps(@times, [c, args[j]])
        row = row == nil ? value : mk_apps(@plus, [row, value])
      @model[f.vkey] = mk_lams(args, row)
    if collect(body) && !@equations.empty?()
      solve(@equations, Array.new(@count, nil))

  -> collect(t)
    if binop_opcode(t) == OP_AND
      return collect(t.a.b) && collect(t.b)
    binder = dest_unop_op(t, OP_ALL)
    if binder != nil && binder.tag == :lam && ty_eq(binder.ty, @ty)
      return collect(dest_lam_fresh(binder, [t])[1])
    if binop_opcode(t) != OP_EQ || !ty_eq(type_of(t.b), @ty)
      return false
    a = @probe.d.beta_eta_term(tm_subst(t.a.b, @model))
    b = @probe.d.beta_eta_term(tm_subst(t.b, @model))
    recurrence_ring_cost(a, @ty.name, @budget, 6, 512)
    recurrence_ring_cost(b, @ty.name, @budget, 6, 512)
    delta = poly_add(ring_norm(a, @ty.name, @ctx), poly_scale(ring_norm(b, @ty.name, @ctx), Q_NEG_ONE))
    groups = {}
    delta.each -> (id, q)
      m = @ctx.monos[id]
      split = 0
      while split < m.size && m[split] <= @count
        split += 2
      key = @ctx.intern_mono(m[split...m.size])
      if groups[key] == nil
        groups[key] = {}
      groups[key][@ctx.intern_mono(m[0...split])] = q
    groups.each -> (_, equation)
      if equation.size == 1 && equation.has_key?(0)
        return false
      @equations.push(equation)
    @equations.size <= 96

  # A coupled linear system can determine the remaining entries even
  # when no equation mentions just one of them. Eliminate before guessing.
  -> linear_choice(rows)
    pivots = {}
    rows.each -> (row)
      if !row.keys.all?(-> (id) id == 0 || (@ctx.monos[id].size == 2 && @ctx.monos[id][1] == 1))
        next
      r = row.dup()
      pivots.each -> (id, pivot)
        if r[id] != nil
          poly_add_scaled!(r, pivot, q_neg(r[id]))
      active = r.keys.select(-> (id) id != 0)
      if active.empty?()
        if r[0] != nil
          return [nil, []]
        next
      id = active[0]
      ratio = q_div(Q_ONE, r[id])
      if active.size == 1
        return [@ctx.monos[id][0], [q_mul(q_neg(r[0] || Q_ZERO), ratio)]]
      pivots[id] = poly_scale(r, ratio)
    nil

  # Pick a forced entry first. With several degrees of freedom, branch
  # on a small rational and propagate exact linear and quadratic roots.
  -> choose(rows, values)
    linear = linear_choice(rows)
    if linear != nil
      return linear
    free = nil
    shortest = nil
    rows.each -> (row)
      var = nil
      single = true
      coeff = [row[0] || Q_ZERO, Q_ZERO, Q_ZERO]
      row.each -> (id, value)
        if id == 0
          next
        m = @ctx.monos[id]
        if free == nil || row.size < shortest
          free = m[0]
          shortest = row.size
        if m.size != 2 || m[1] > 2 || (var != nil && var != m[0])
          single = false
          break
        var = m[0]
        coeff[m[1]] = value
      if single && var != nil
        c = coeff[0]
        b = coeff[1]
        a = coeff[2]
        # Elimination may turn a singleton into a relation among
        # several free entries. The original row still fixes its value.
        if q_zero?(a)
          return [var, [q_div(q_neg(c), b)]]
        d = q_sub(q_mul(b, b), q_mul([4, 1], q_mul(a, c)))
        if d[0] < 0
          return [var, []]
        r = q_make(d[0].isqrt, d[1].isqrt)
        if q_mul(r, r) != d
          return [var, []]
        den = q_add(a, a)
        return [var, [q_div(q_sub(r, b), den), q_div(q_neg(q_add(b, r)), den)].uniq]
    if free == nil
      values.each_with_index -> (v, i)
        if v == nil
          free = i+1
          break
    [free, [Q_ZERO, Q_ONE, Q_NEG_ONE, [2, 1], [-2, 1], [1, 2], [-1, 2]]]

  -> substitute(rows, axis, value)
    out = []
    rows.each -> (row)
      reduced = {}
      row.each -> (id, q)
        m = @ctx.monos[id]
        j = 0
        while j < m.size && m[j] < axis
          j += 2
        if j < m.size && m[j] == axis
          m[j+1].times -> (_) q = q_mul(q, value)
          id = @ctx.intern_mono(m[0...j] + m[j+2...m.size])
        q = q_add(reduced[id] || Q_ZERO, q)
        if q_zero?(q)
          reduced.delete(id)
        else
          reduced[id] = q
      if reduced.size == 1 && reduced.has_key?(0)
        return nil
      if !reduced.empty?()
        out.push(reduced)
    out

  -> solve(rows, values)
    if rows.empty?() && !values.include?(nil)
      emit(values)
      return
    choice = choose(rows, values)
    axis = choice[0]
    choice[1].each -> (q)
      if @fuel <= 0 || @answers.size >= 4
        return
      @fuel -= 1
      reduced = substitute(rows, axis, q)
      if reduced != nil
        values[axis-1] = q
        solve(reduced, values)
        values[axis-1] = nil

  -> minor(v, i, j)
    p = @width * (@n-2)
    q = p + @width
    q_sub(q_mul(v[p+i], v[q+j]), q_mul(v[p+j], v[q+i]))

  -> emit(v)
    det = minor(v, 0, 1)
    if @n == 3
      det = q_add(q_sub(q_mul(v[0], minor(v, 1, 2)), q_mul(v[1], minor(v, 0, 2))), q_mul(v[2], det))
    if q_zero?(det)
      return
    trivial = true
    functions = []
    @n.times -> (i)
      row = {}
      @width.times -> (j)
        q = v[i*@width+j]
        if q != (i == j ? Q_ONE : Q_ZERO)
          trivial = false
        if !q_zero?(q)
          id = j == @n ? 0 : @ctx.intern_mono([j+1, 1])
          row[id] = q
      functions.push(discovery_function(row, @ctx, @ty, @n))
    if !trivial
      @answers.push("use " + functions.join(", "))

# General polynomial specifications share the symmetry solver's coefficient
# extraction, but the unknowns need not be an invertible linear map. Permit
# a mix of scalars, univariate polynomials and binary forms with lower terms.
+ CoefficientWitness < SymmetryWitness
  -> new(@probe)
    nil

  -> propose(ex)
    unknowns = []
    arities = []
    @ty = nil
    body = nil
    while ex != nil && ex.tag == :lam && unknowns.size < 4
      opened = dest_lam_fresh(ex, unknowns)
      f = opened[0]
      body = opened[1]
      ex = dest_unop_op(body, OP_EX)
      ty = f.ty
      arity = 0
      while ty.fun?() && arity < 2
        ty = ty.cod
        arity += 1
      if !["rat", "real"].include?(ty.name) || (@ty != nil && !ty_eq(ty, @ty)) ||
          !ty_eq(f.ty, ty_funs(Array.new(arity, ty), ty))
        return []
      @ty = ty
      unknowns.push(f)
      arities.push(arity)
    if ex != nil || unknowns.empty?() || !@probe.auto_small_term?(body, [256])
      return []
    if !shallow?(body, unknowns, 0)
      return []
    @plus = @probe.k.mk_const("+", ty_funs([@ty, @ty], @ty))
    @times = @probe.k.mk_const("*", ty_funs([@ty, @ty], @ty))
    @answers = []
    limit = arities.include?(2) ? 3 : 5
    if arities.all?(-> (n) n == 0)
      limit = 1
    degree = 1
    while degree <= limit
      @fuel = 96
      @work = 8192
      @ctx = RingCtx.new(@ty.name)
      @count = 0
      @blocks = []
      @model = {}
      @equations = []
      @budget = [1024]
      unknowns.each_with_index -> (f, i)
        if !template(f, arities[i], degree, body)
          return []
      if collect(body) && !@equations.empty?()
        @grammar = ActionGrammar.new(1, @ctx)
        eliminate(@equations, Array.new(@count, nil), [])
        if !@answers.empty?()
          return @answers.uniq
      degree += 1
    []

  # Bound duplication before beta reduction expands a model inside itself.
  -> shallow?(t, unknowns, depth)
    if t.tag == :lam
      return shallow?(t.b, unknowns, depth)
    if t.tag != :app
      return true
    app = strip_app(t)
    if unknowns.any?(-> (v) tm_eq(v, app[0]))
      depth += 1
      if depth > 2
        return false
    app[1].all?(-> (arg) shallow?(arg, unknowns, depth))

  -> template(f, arity, degree, body)
    args = []
    arity.times -> (i) args.push(mk_var(fresh_name("§arg" + i.to_s, [body]), @ty))
    basis = []
    row = nil
    d = 0
    while d <= (arity == 0 ? 0 : degree)
      n = arity == 2 ? d+1 : 1
      n.times -> (j)
        if @count >= 12
          return false
        c = mk_var(fresh_name("§coeff" + @count.to_s, [body]), @ty)
        @count += 1
        @ctx.atom(c)
        term = c
        mono = []
        [d-j, j].each_with_index -> (power, axis)
          if power > 0
            mono.push(axis+1)
            mono.push(power)
            power.times -> (_) term = mk_apps(@times, [term, args[axis]])
        basis.push(@ctx.intern_mono(mono))
        row = row == nil ? term : mk_apps(@plus, [row, term])
      d += 1
    @blocks.push([arity, basis])
    @model[f.vkey] = arity == 0 ? row : mk_lams(args, row)
    true

  # Eliminate an entry whenever its coefficient is a nonzero constant.
  # The remainder may be nonlinear in all the other entries. Prefer
  # sparse rewrites to avoid inflating the next elimination step.
  -> pivot(rows)
    best = nil
    score = 1000
    rows.each -> (p)
      if p.size >= score
        next
      possible = {}
      blocked = {}
      p.each -> (id, q)
        m = @ctx.monos[id]
        if m.size == 2 && m[1] == 1
          possible[m[0]] = id
        else
          k = 0
          while k < m.size
            blocked[m[k]] = true
            k += 2
      axis = possible.keys.find -> (i) !blocked.has_key?(i)
      if axis != nil
        id = possible[axis]
        rhs = p.dup()
        rhs.delete(id)
        best = [axis, poly_scale(rhs, q_div(Q_NEG_ONE, p[id]))]
        score = p.size
      if score == 1
        return best
    best

  # For x^n = r over Q there is no coefficient enumeration. Test the exact
  # numerator and denominator roots separately, including odd negative roots.
  -> exact_root(n, k)
    low = 0
    high = 1
    while high ** k < n
      high *= 2
      if high > 1152921504606846976
        return nil
    while low + 1 < high
      mid = (low+high) / 2
      if mid ** k < n
        low = mid
      else
        high = mid
    high ** k == n ? high : nil

  -> power_choice(rows)
    rows.each -> (p)
      if p.size > 2 || (p.size == 2 && p[0] == nil)
        next
      id = p.keys.find -> (i) i != 0
      if id == nil
        next
      m = @ctx.monos[id]
      if m.size != 2 || m[1] < 2 || m[1] > 8
        next
      n = m[1]
      q = q_div(q_neg(p[0] || Q_ZERO), p[id])
      if q_zero?(q)
        return [m[0], [Q_ZERO]]
      if q[0] < 0 && n % 2 == 0
        return [m[0], []]
      a = exact_root(q[0].abs, n)
      b = exact_root(q[1], n)
      if a == nil || b == nil
        return [m[0], []]
      root = q_make(q[0] < 0 ? -a : a, b)
      return [m[0], n % 2 == 0 ? [root, q_neg(root)] : [root]]
    nil

  -> eliminate(rows, values, pending)
    if @fuel <= 0 || @answers.size >= 4
      return
    @fuel -= 1
    if rows.empty?()
      result = values.map -> (v) poly_const(v || Q_ZERO)
      pending.reverse.each -> (pair)
        result[pair[0]-1] = @grammar.subst([pair[1]], result)[0]
      return emit_polynomials(result)
    rows.each -> (p)
      @work -= p.size
      if @work < 0 || (p.size == 1 && p.has_key?(0)) || p.keys.any?(-> (id) @grammar.degree(id) > 12)
        return
    rule = pivot(rows)
    if rule != nil
      vars = @grammar.vars(@count)
      vars[rule[0]-1] = rule[1]
      reduced = @grammar.subst(rows, vars).select -> (p) !p.empty?()
      return eliminate(reduced, values, pending + [rule])
    choice = power_choice(rows) || choose(rows, values)
    choice[1].each -> (q)
      next_rows = substitute(rows, choice[0], q)
      if next_rows != nil
        values[choice[0]-1] = q
        eliminate(next_rows, values, pending)
        values[choice[0]-1] = nil

  -> emit_polynomials(result)
    values = []
    offset = 0
    @blocks.each -> (block)
      poly = {}
      block[1].each -> (id)
        if result[offset][0] != nil
          poly[id] = result[offset][0]
        offset += 1
      if block[0] == 0
        values.push(show_lit(mk_lit(poly[0] || Q_ZERO, @ty)))
      else
        values.push(discovery_function(poly, @ctx, @ty, block[0]))
    @answers.push("use " + values.join(", "))
