use coefficient_relations
use quadratic_discovery
use product_decomposition
use fraction_discovery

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

  -> collect(t, fractions = nil)
    if binop_opcode(t) == OP_AND
      return collect(t.a.b, fractions) && collect(t.b, fractions)
    binder = dest_unop_op(t, OP_ALL)
    if binder != nil && binder.tag == :lam && ty_eq(binder.ty, @ty)
      return collect(dest_lam_fresh(binder, [t])[1], fractions)
    if binop_opcode(t) != OP_EQ || !ty_eq(type_of(t.b), @ty)
      return false
    a = @probe.d.beta_eta_term(tm_subst(t.a.b, @model))
    b = @probe.d.beta_eta_term(tm_subst(t.b, @model))
    recurrence_ring_cost(a, @ty.name, @budget, 6, 512)
    recurrence_ring_cost(b, @ty.name, @budget, 6, 512)
    lhs = ring_norm(a, @ty.name, @ctx)
    rhs = ring_norm(b, @ty.name, @ctx)
    if fractions != nil
      fractions.record(lhs, rhs)
    delta = poly_add(lhs, poly_scale(rhs, Q_NEG_ONE))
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
        return [var, quadratic_roots(a, b, c)]
    if free == nil
      values.each_with_index -> (v, i)
        if v == nil
          free = i+1
          break
    [free, [Q_ZERO, Q_ONE, Q_NEG_ONE, [2, 1], [-2, 1], [1, 2], [-1, 2]]]

  -> quadratic_roots(a, b, c)
    d = q_sub(q_mul(b, b), q_mul([4, 1], q_mul(a, c)))
    if d[0] < 0
      return []
    r = q_make(d[0].isqrt, d[1].isqrt)
    if q_mul(r, r) != d
      return []
    den = q_add(a, a)
    [q_div(q_sub(r, b), den), q_div(q_neg(q_add(b, r)), den)].uniq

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
  ro :route

  -> new(@probe)
    @route = []

  -> propose(ex)
    @route = []
    unknowns = []
    arities = []
    @ty = nil
    body = nil
    while ex != nil && ex.tag == :lam && unknowns.size < 8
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
    scalar = arities.all?(-> (n) n == 0)
    if (unknowns.size > 4 && !scalar) || !shallow?(body, unknowns, 0)
      return []
    @plus = @probe.k.mk_const("+", ty_funs([@ty, @ty], @ty))
    @times = @probe.k.mk_const("*", ty_funs([@ty, @ty], @ty))
    @answers = []
    if arities.size <= 3 && arities.all?(-> (n) n == 2)
      law = QuadraticLawWitness.new(@ty, unknowns)
      begin
        quad = law.find(body, [])
        if quad != nil
          proposal = law_witness(law.ctx, quad, unknowns, body)
          if proposal != nil
            return [proposal]
      rescue err
        if !err.to_s.starts_with?("action: ") && !err.to_s.starts_with?("recurrence: ")
          raise err
    limit = arities.include?(2) ? 3 : 5
    if scalar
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
      @fractions = scalar && @count >= 2 ? FractionDiscovery.new(@ctx, @count, self) : nil
      if collect(body, @fractions) && !@equations.empty?()
        if unknowns.size > 4 && @fractions.plans.empty?()
          return []
        @grammar = ActionGrammar.new(1, @ctx)
        eliminate()
        if !@answers.empty?()
          return @answers.uniq
      degree += 1
    []

  # Reuse the ordinary equation collector with no coefficient variables
  # left. A candidate must meet the whole specification, including the
  # normalization and any side conditions, before it can displace search.
  -> law_witness(ctx, quad, functions, body)
    args = []
    2.times -> (i) args.push(mk_var(fresh_name("§law" + i.to_s, [body]), @ty))
    polys = [quad[0]] + quad[1]
    terms = polys.map -> (p)
      sum = nil
      p.each -> (id, q)
        term = mk_lit(q, @ty)
        m = ctx.monos[id]
        j = 0
        while j < m.size
          m[j+1].times -> (_) term = mk_apps(@times, [term, args[m[j]-1]])
          j += 2
        sum = sum == nil ? term : mk_apps(@plus, [sum, term])
      mk_lams(args, sum || mk_lit(Q_ZERO, @ty))
    orders = [[0]]
    if functions.size == 2
      orders = [[1, 2], [2, 1]]
    elsif functions.size == 3
      orders = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [2, 0, 1], [1, 2, 0], [2, 1, 0]]
    orders.each -> (order)
      @count = 0
      @ctx = RingCtx.new(@ty.name)
      @equations = []
      @model = {}
      @budget = [1024]
      functions.each_with_index -> (f, i) @model[f.vkey] = terms[order[i]]
      if collect(body) && @equations.empty?()
        return "use " + order.map(-> (i) discovery_function(polys[i], ctx, @ty, 2)).join(", ")
    nil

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

  -> admissible?(rows)
    rows.each -> (p)
      @work -= p.size
      if @work < 0 || (p.size == 1 && p.has_key?(0)) || p.keys.any?(-> (id) @grammar.degree(id) > 12)
        return false
    true

  # Each route carries its own reconstruction script. Two orders that
  # reach the same residual system can therefore share a search, even if
  # they express the eliminated coefficients in different ways.
  -> eliminate()
    if !admissible?(@equations)
      return
    @states = []
    @ids = {}
    @moves = []
    @vars = @grammar.vars(@count)
    script = DiscoveryFrontier.new(self).solve(system_goal(@equations))
    if script == nil
      return
    result = @grammar.zero(@count)
    script.reverse.each -> (edge)
      # A basis change can mix all axes. Evaluate the whole map in
      # the child's coordinates before overwriting any of them.
      values = @grammar.subst(edge[1].map(-> (rule) rule[1]), result)
      edge[1].each_with_index -> (rule, i) result[rule[0]-1] = values[i]
    if @grammar.subst(@equations, result).all?(-> (row) row.empty?())
      @route = script.map(-> (edge) edge[0])
      emit_polynomials(result)

  -> same_goal?(a, b)
    tm_eq(a.concl, b.concl)

  -> system_goal(rows)
    key = rows.map(-> (row) poly_key(row)).sort.join("|")
    if @ids[key] == nil
      @ids[key] = @states.size
      @states.push(rows)
    Goal.new([], [], mk_nat(@ids[key]))

  -> offer(out, weight, move)
    out.push([@moves.size.to_s, weight])
    @moves.push(move)

  # Solve for an axis only when it occurs once with constant multiplier.
  # Charge for both degree growth and the number of terms duplicated.
  -> pivots(rows)
    candidates = []
    rows.each -> (p)
      possible = {}
      blocked = {}
      degree = 1
      p.each -> (id, q)
        m = @ctx.monos[id]
        if m.size == 2 && m[1] == 1
          possible[m[0]] = id
        else
          k = 0
          while k < m.size
            blocked[m[k]] = true
            k += 2
          degree = [degree, @grammar.degree(id)].max
      possible.each -> (axis, id)
        if !blocked.has_key?(axis)
          candidates.push([p.size + 3*(degree-1), axis, id, p])
    candidates.sort_by(-> (c) c[0])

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
      return [m[0], power_roots(q, n)]
    nil

  -> power_roots(q, n)
    if n == 1 || q_zero?(q)
      return [q]
    if n > 8 || (q[0] < 0 && n % 2 == 0)
      return []
    a = exact_root(q[0].abs, n)
    b = exact_root(q[1], n)
    if a == nil || b == nil
      return []
    root = q_make(q[0] < 0 ? -a : a, b)
    n % 2 == 0 ? [root, q_neg(root)] : [root]

  # Clear denominators into a primitive integer polynomial. By the
  # rational root theorem only divisors of the endpoints need testing.
  # Deflate an exact root and recurse down to the quadratic formula.
  -> divisors(n)
    out = []
    i = 1
    while i*i <= n
      if n % i == 0
        out.push(i)
        if i*i != n
          out.push(n / i)
      i += 1
    out

  -> rational_roots(c)
    if c.size > 3
      if q_zero?(c[c.size-1])
        return rational_roots(c[0...c.size-1])
      if q_zero?(c[0])
        return ([Q_ZERO] + rational_roots(c[1...c.size])).uniq
      den = 1
      c.each -> (q) den = zmul(den / int_gcd(den, q[1]), q[1])
      coeffs = c.map(-> (q) zmul(q[0], den / q[1]))
      content = 0
      coeffs.each -> (n) content = int_gcd(content, n)
      constant = coeffs[0].abs / content
      leading = coeffs[c.size-1].abs / content
      if constant > 1048576 || leading > 1048576
        return []
      nums = divisors(constant)
      dens = divisors(leading)
      if nums.size * dens.size > 1024
        return []
      dens.each -> (d)
        nums.each -> (n)
          if int_gcd(n, d) == 1
            [q_make(n, d), q_make(-n, d)].each -> (root)
              rem = c[c.size-1]
              k = c.size-2
              while k >= 0
                rem = q_add(c[k], q_mul(rem, root))
                k -= 1
              if q_zero?(rem)
                quotient = coefficient_deflate(c, root)[0]
                return ([root] + rational_roots(quotient)).uniq
      return []
    if !q_zero?(c[2])
      return quadratic_roots(c[2], c[1], c[0])
    q_zero?(c[1]) ? [] : [q_div(q_neg(c[0]), c[1])]

  -> cubic_choice(rows)
    rows.each -> (p)
      axis = nil
      coeffs = [p[0] || Q_ZERO, Q_ZERO, Q_ZERO, Q_ZERO]
      valid = true
      p.each -> (id, q)
        if id == 0
          next
        m = @ctx.monos[id]
        if m.size != 2 || m[1] > 3 || (axis != nil && axis != m[0])
          valid = false
          next
        axis = m[0]
        coeffs[m[1]] = q
      if valid && !q_zero?(coeffs[3])
        roots = rational_roots(coeffs)
        if !roots.empty?()
          return [axis, roots]
    nil

  # Match an entry of X^2 + p X = B, allowing either orientation and
  # independent rescaling of each equation. All entries must agree on p.
  -> matrix_entry(rows, x, y, linear, shift)
    rows.each -> (row)
      scale = row[x]
      if scale == nil || scale != row[y]
        next
      if row.keys.any?(-> (id) id != 0 && id != x && id != y && id != linear)
        next
      p = q_div(row[linear] || Q_ZERO, scale)
      if shift == nil || shift == p
        return [p, q_div(q_neg(row[0] || Q_ZERO), scale)]
    nil

  -> matrix_roots(rows)
    # Transposition and exchanging the two basis vectors preserve the
    # pattern. Only the choice of the two diagonal positions matters.
    axes = [1, 2, 3, 4]
    axes.each -> (i)
      axes.each -> (j)
        if i >= j
          next
        order = [i] + axes.select(-> (k) k != i && k != j) + [j]
        ids = order.map -> (k) @vars[k-1].keys[0]
        terms = [[0, 0, 1, 2], [0, 1, 1, 3], [0, 2, 2, 3], [1, 2, 3, 3]]
        entries = []
        shift = nil
        terms.each_with_index -> (t, k)
          if entries.size == k
            x = @ctx.mono_mul(ids[t[0]], ids[t[1]])
            y = @ctx.mono_mul(ids[t[2]], ids[t[3]])
            match = matrix_entry(rows, x, y, ids[k], shift)
            if match != nil
              shift = match[0]
              entries.push(match[1])
        if entries.size == 4
          return characteristic_roots(order, entries, q_mul(shift, [1, 2]))
    []

  # Complete the square with Y = X + h I, C = B + h^2 I. For Y^2 = C
  # the characteristic polynomial gives t Y = C + d I, where d = det Y
  # and t = tr Y. Both signs matter at each of the two square roots.
  -> characteristic_roots(order, entries, h)
    a = q_add(entries[0], q_mul(h, h))
    b = entries[1]
    c = entries[2]
    e = q_add(entries[3], q_mul(h, h))
    det = q_sub(q_mul(a, e), q_mul(b, c))
    out = []
    quadratic_roots(Q_ONE, Q_ZERO, q_neg(det)).each -> (d)
      trace2 = q_add(q_add(a, e), q_add(d, d))
      quadratic_roots(Q_ONE, Q_ZERO, q_neg(trace2)).each -> (t)
        if q_zero?(t)
          # Trace zero requires C = -d I. Use a companion matrix so
          # even a negative or nonsquare scalar has a rational root.
          if !q_zero?(b) || !q_zero?(c) || a != e || a != q_neg(d)
            next
          values = [q_neg(h), a, Q_ONE, q_neg(h)]
        else
          values = [q_sub(q_div(q_add(a, d), t), h), q_div(b, t),
            q_div(c, t), q_sub(q_div(q_add(e, d), t), h)]
        rules = []
        order.each_with_index -> (axis, k) rules.push([axis, poly_const(values[k])])
        out.push(rules)
    out

  # Recognize a quadratic in an unknown monomial m. Replace just that
  # equation by m = r for each exact root, preserving the obligation to
  # realize r as a power or product of the original coefficients.
  -> auxiliary(rows)
    rows.each_with_index -> (p, index)
      if p.size > 3
        next
      ids = p.keys.select(-> (id) id != 0)
      if ids.size != 2
        next
      ids = ids.sort_by(-> (id) @grammar.degree(id))
      m = ids[0]
      if @ctx.mono_mul(m, m) == ids[1]
        return [index, m, quadratic_roots(p[ids[1]], p[m], p[0] || Q_ZERO)]
    nil

  -> assignments(out, axis, roots, weight)
    roots.each -> (q) offer(out, weight, [:assign, axis, poly_const(q)])
    out

  # Structural moves are hints. Retain ordinary elimination routes,
  # in particular for singular pencils and unconstrained zero vectors.
  -> structural_offers(out, rows)
    if @count > 4 || rows.size > 12 || rows.any?(-> (p) p.size > 12)
      return
    cubic = cubic_choice(rows)
    if cubic != nil
      assignments(out, cubic[0], cubic[1], 1)
    if rows.size < 2 || @count < 2
      return
    relations = CoefficientRelations.new(@ctx, rows)
    # Once a factor has a forced pure power, finish that reduction
    # before interleaving the same norm choices for other factors.
    derived = power_choice(relations.basis.values)
    if derived != nil
      assignments(out, derived[0], derived[1], 1)
      return :forced
    chart = relations.affine_chart()
    if !chart.empty?()
      offer(out, 1, [:chart, chart])
    if @count >= 3 && rows.size >= 3
      parts = ProductDecomposition.new(@grammar, self, rows, @vars).discover()
      if parts != nil
        offer(out, 1, [:split, parts[0], parts[1]])
    # First derive N(z)^k = N(target). A later search state can use
    # this norm to determine tr(z), then eliminate one coordinate.
    # No input equation is removed when adding a necessary condition.
    quadratic_power_maps(@grammar, rows).each -> (model)
      if model.translation != nil
        offer(out, 2, [:translate, model.translation])
        next
      form = model.norm_form()
      known = relations.value(form)
      if known == nil
        power_roots(model.norm(model.target), model.degree).each -> (n)
          equation = poly_add(form, poly_const(q_neg(n)))
          offer(out, 2, [:norm, equation])
      else
        rational_roots(model.trace_equation(known)).each -> (trace)
          offer(out, 2, [:trace, model.x, model.recover_x(trace)])
    ratio = relations.proportional()
    if ratio != nil
      offer(out, 1, [:assign, ratio[0], ratio[1]])
    moments = relations.moments()
    if moments != nil
      m = moments[0]
      roots = []
      rational_roots(moments[2]).each -> (q)
        roots = roots + power_roots(q_div(q, moments[1]), m[1])
      assignments(out, m[0], roots.uniq, 2)
    if @count == 4 && rows.size >= 4
      factor = relations.diagonalization()
      if factor != nil
        axes = factor[0]
        quadratic_roots(Q_ONE, q_neg(factor[1]), factor[2]).each -> (r)
          s = q_sub(factor[1], r)
          offer(out, 1, [:assign_many, [[axes[0], poly_const(r)], [axes[1], poly_const(s)]]])
    if @count >= 3
      @count.times -> (i)
        c = relations.spectrum(i+1)
        if c != nil
          assignments(out, i+1, rational_roots(c), 2)

  # Find coefficient sign changes preserving every nonlinear equation
  # up to an overall sign. Express each sign as a linear form over F₂.
  # Equating two monomial signs eliminates one free bit at a time.
  -> monomial_sign(id, signs)
    m = @ctx.monos[id]
    mask = 0
    i = 0
    while i < m.size
      if m[i+1] % 2 == 1
        mask = mask ^ signs[m[i]-1]
      i += 2
    mask

  -> fixed_spaces(out, rows)
    signs = []
    @count.times -> (i) signs.push(1 << i)
    rows.each -> (row)
      if row.size < 2 || !row.keys.any?(-> (id) @grammar.degree(id) > 1)
        next
      base = row.keys[0]
      row.each -> (id, _)
        diff = monomial_sign(base, signs) ^ monomial_sign(id, signs)
        if diff != 0
          bit = diff & (-diff)
          @count.times -> (i)
            if (signs[i] & bit) != 0
              signs[i] = signs[i] ^ diff
    # Only try small symmetry groups. The linear normalizations may
    # break the symmetry, so a fixed subspace is always optional.
    flips = [0]
    @count.times -> (i)
      mask = 0
      @count.times -> (j)
        if (signs[j] & (1 << i)) != 0
          mask = mask | (1 << j)
      if mask != 0
        if flips.size >= 16
          return
        flips = flips + flips.map(-> (f) f ^ mask)
    flips.each -> (mask)
      if mask == 0
        next
      rules = []
      @count.times -> (i)
        if (mask & (1 << i)) != 0
          rules.push([i+1, poly_const(Q_ZERO)])
      if rules.size >= 2 && rules.size < @count
        offer(out, 3, [:assign_many, rules])

  -> offers(goal, unfolds)
    rows = @states[goal.concl.val]
    if @fuel <= 0 || @work <= 0
      return []
    out = []
    if goal.concl.val == 0 && @fractions != nil
      @fractions.plans.each_with_index -> (plan, i)
        offer(out, 1 + 2*i, [:poles, plan[0], plan[1]])
      if @count > 4
        return out
    if goal.concl.val == 0 && @count > 4
      fixed_spaces(out, rows)
    if goal.concl.val == 0 && @count == 4 && rows.size >= 4
      matrix_roots(rows).each -> (rules) offer(out, 1, [:assign_many, rules])
    optional = out.size
    linear = linear_choice(rows)
    if linear != nil
      return assignments(out, linear[0], linear[1], 1)
    power = power_choice(rows)
    if power != nil
      # A unique power root is forced. Substituting it first cannot
      # increase support and avoids racing permutations of the same work.
      if power[1].size <= 1
        return assignments(out, power[0], power[1], 1)
      assignments(out, power[0], power[1], 1)
    aux = auxiliary(rows)
    if aux != nil
      if aux[2].empty?()
        return []
      m = aux[1]
      if @grammar.degree(m) == 1
        assignments(out, @ctx.monos[m][0], aux[2], 1)
      else
        aux[2].each -> (root)
          row = poly_const(q_neg(root))
          row[m] = Q_ONE
          offer(out, 2, [:reduce, aux[0], row])
    allow_guess = out.size == optional
    if allow_guess
      if structural_offers(out, rows) == :forced
        return out
    # Keep the frontier narrow on large systems. An exact root can
    # compete with an elimination that might otherwise hide that root.
    candidates = pivots(rows)
    candidates.each_with_index -> (candidate, i)
      if i >= 3
        return out
      p = candidate[3]
      id = candidate[2]
      rhs = p.dup()
      rhs.delete(id)
      # Stagger alternate pivots so a chain of forced substitutions
      # can finish before tied pivots consume the entire probe budget.
      offer(out, candidate[0] + 3*i, [:assign, candidate[1], poly_scale(rhs, q_div(Q_NEG_ONE, p[id]))])
    if allow_guess && candidates.empty?()
      choice = choose(rows, [])
      assignments(out, choice[0], choice[1], out.size == optional ? 8 : 16)
    out

  -> try_step(goal, step)
    if @fuel <= 0 || @work <= 0
      return nil
    @fuel -= 1
    rows = @states[goal.concl.val]
    move = @moves[step.to_i]
    script = []
    begin
      if move[0] == :norm
        reduced = rows + [move[1]]
      elsif move[0] == :split
        script = move[1]
        reduced = move[2].select(-> (p) !p.empty?())
      elsif move[0] == :reduce
        reduced = rows.dup()
        reduced[move[1]] = move[2]
      else
        if move[0] == :poles
          rows = move[2] + rows
        script = [:assign_many, :translate, :chart, :poles].include?(move[0]) ? move[1] : [[move[1], move[2]]]
        vars = @vars.dup()
        script.each -> (rule) vars[rule[0]-1] = rule[1]
        reduced = @grammar.subst(rows, vars).select -> (p) !p.empty?()
    rescue err
      if !err.to_s.starts_with?("action: ")
        raise err
      return nil
    if !admissible?(reduced)
      return nil
    [[[move[0], script]], reduced.empty?() ? [] : [system_goal(reduced)]]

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
