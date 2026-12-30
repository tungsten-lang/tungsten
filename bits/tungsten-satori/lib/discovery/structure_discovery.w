# Infer a finite grammar of polynomial actions from a family of updates.
# Internal axes are state first, parameters second. No distinguished state
# monomials, law for combining parameters or number of generators is given.
+ ActionGrammar
  ro :ctx, :dim, :arity, :input, :basis, :initial, :rounds

  -> new(@dim, ctx = nil)
    @ctx = ctx || RingCtx.new("real")
    @basis = []
    @pivots = []
    @input = []
    @arity = nil
    @rounds = 0
    # Intern single axes before products, in input order.
    12.times -> (i) @ctx.intern_mono([i+1, 1])
    @states = vars(@dim)

  -> vars(n, start = 0)
    out = []
    n.times -> (i) out.push({@ctx.intern_mono([start+i+1, 1]) => Q_ONE})
    out

  -> zero(n)
    out = []
    n.times -> (_) out.push({})
    out

  -> read(body)
    axes = []
    while body.tag == :lam && axes.size < 6 && ty_eq(body.ty, ty_real)
      opened = dest_lam_fresh(body, axes)
      body = opened[1]
      axes.push(opened[0])
    n = axes.size - @dim
    if n < 1 || n > 3 || (@arity != nil && @arity != n) || !ty_eq(type_of(body), ty_real)
      return false
    @arity = n
    # Local numbering also handles components with different binder names.
    local = RingCtx.new("real")
    @dim.times -> (j) local.atom(axes[n+j])
    n.times -> (j) local.atom(axes[j])
    recurrence_ring_cost(body, "real", [256], 5, 128)
    poly = {}
    ring_norm(body, "real", local).each -> (id, q)
      m = local.monos[id]
      if !m.empty?() && m[m.size-2] > axes.size
        return false
      poly[@ctx.intern_mono(m)] = q
    @input.push(poly)
    true

  -> degree(id)
    m = @ctx.monos[id]
    d = 0
    i = 1
    while i < m.size
      d += m[i]
      i += 2
    d

  # Compose symbolically, with a work bound before multiplying. Truncated
  # compositions are used only to propose a change of coordinates or inverse.
  -> subst(polys, args, cutoff = nil)
    fuel = 16384
    out = []
    polys.each -> (p)
      acc = {}
      p.each -> (id, q)
        m = @ctx.monos[id]
        term = poly_const(q)
        i = 0
        while i < m.size
          r = args[m[i]-1]
          m[i+1].times -> (_)
            fuel -= term.size*r.size + 1
            if fuel < 0
              raise "action: expansion limit"
            term = poly_mul(term, r, @ctx)
            if cutoff != nil
              term.keys.each -> (k)
                if degree(k) > cutoff
                  term.delete(k)
          i += 2
        poly_add_scaled!(acc, term, Q_ONE)
        if acc.size > 256
          raise "action: term limit"
      out.push(acc)
    out

  # Split by parameter monomial, keeping all output components in the
  # SAME vector. Splitting them independently loses coupled generators.
  -> columns(rows, state_size)
    cols = {}
    rows.each_with_index -> (row, j)
      row.each -> (id, q)
        m = @ctx.monos[id]
        state = []
        params = []
        i = 0
        while i < m.size
          if m[i] <= state_size
            state.push(m[i])
            state.push(m[i+1])
          else
            params.push(m[i]-state_size)
            params.push(m[i+1])
          i += 2
        key = @ctx.intern_mono(params)
        if cols[key] == nil
          cols[key] = zero(@dim)
        cols[key][j][@ctx.intern_mono(state)] = q
    cols

  # Exact elimination on (output, state monomial) pivots. A residual
  # introduces a new independent production, never a dropped constraint.
  -> project(action)
    delta = []
    action.each_with_index -> (p, j)
      delta.push(poly_add(p, poly_scale(@states[j], Q_NEG_ONE)))
    reduce_columns(columns(delta, @dim))

  -> reduce_columns(cols)
    coeffs = zero(@basis.size)
    cols.keys.sort.each -> (key)
      v = cols[key]
      @pivots.each_with_index -> (pivot, k)
        j = pivot[0]
        id = pivot[1]
        if v[j][id] != nil
          a = q_div(v[j][id], @basis[k][j][id])
          coeffs[k][key] = a
          @dim.times -> (i) poly_add_scaled!(v[i], @basis[k][i], q_neg(a))
      i = 0
      while i < @dim && v[i].empty?()
        i += 1
      if i < @dim
        if @basis.size >= 4 || v.any?(-> (r) r.keys.any?(-> (id) degree(id) > 4))
          raise "action: grammar limit"
        id = v[i].keys.sort[0]
        # Keep the observed generators' scale. Give invented generators
        # a monic pivot so discovery order cannot change their sign.
        scale = @rounds == 0 ? Q_ONE : v[i][id]
        @pivots.push([i, id])
        @basis.push(v.map(-> (r) poly_scale(r, q_div(Q_ONE, scale))))
        coeffs.push({key => scale})
    coeffs

  # Consume fresh columns to solve U*c = v. Each column of U holds state
  # polynomials. Elimination expresses U in the pivot basis by a unit
  # upper triangular matrix. Recover c by back-substitution.
  -> solve_columns(unknown, known)
    change = reduce_columns(unknown)
    if change.size != unknown.size
      return nil
    coeffs = reduce_columns(known)
    if coeffs.size != unknown.size
      return nil
    i = unknown.size - 1
    while i >= 0
      change[i].each -> (j, q)
        if j > i
          poly_add_scaled!(coeffs[i], coeffs[j], q_neg(q))
      i -= 1
    coeffs

  -> family()
    p = vars(@basis.size, @dim)
    out = @states.map -> (v) v.dup()
    @basis.each_with_index -> (v, k)
      @dim.times -> (i) poly_add_scaled!(out[i], poly_mul(v[i], p[k], @ctx), Q_ONE)
    out

  # Recompose the entire enlarged family, allowing two newly discovered
  # generators to interact on the next round. At stability, projection
  # gives the composition law itself, including orientation and scale.
  -> close()
    if @input.size != @dim
      return nil
    seed = project(@input)
    @initial = seed.size
    if @initial == 0
      return nil
    while true
      @rounds += 1
      n = @basis.size
      action = family()
      inner = subst(action, @states + vars(n, @dim+n))
      law = project(subst(action, inner + vars(n, @dim)))
      if @basis.size == n
        return ActionStructure.new(self, "closure", seed + zero(n-@initial), action, law, zero(n))

# A proposal consists of an embedding of the supplied updates, an action,
# an ordered composition law and a unit. All are ordinary polynomials.
+ ActionStructure
  ro :route, :seed, :action, :law, :unit, :n

  -> new(@g, @route, @seed, @action, @law, @unit)
    @n = @law.size
    @x = @g.vars(@g.dim)
    @p = @g.vars(@n)
    @q = @g.vars(@n, @n)

  -> add(a, b, scale = Q_ONE)
    out = []
    a.each_with_index -> (p, i) out.push(poly_add(p, poly_scale(b[i], scale)))
    out

  -> at(polys, args)
    @g.subst(polys, args)

  -> same_vector?(a, b)
    if a.size != b.size
      return false
    a.each_with_index -> (p, i)
      if !poly_eq?(p, b[i])
        return false
    true

  # Can we dispense with the extra generators? Recover the old parameters
  # from independent coordinates of the embedding. Projection alone does
  # not imply closure. The action equation below must still hold.
  -> restrict()
    k = @g.arity
    if k >= @n
      return nil
    p = @g.vars(k)
    indices = []
    p.each -> (axis)
      i = 0
      while i < @n && !poly_eq?(@seed[i], axis)
        i += 1
      if i < @n
        indices.push(i)
    if indices.size != k
      return nil
    product = at(@law, @seed + at(@seed, @g.vars(k, k)))
    law = indices.map -> (i) product[i]
    ActionStructure.new(@g, "parameters", p, @g.input, law, @g.zero(k))

  -> bilinear?(polys)
    polys.each -> (p)
      p.each -> (id, _)
        m = @g.ctx.monos[id]
        if m.size != 4 || m[1] != 1 || m[3] != 1 || m[0] > @n || m[2] <= @n || m[2] > 2*@n
          return false
    true

  -> axis(i)
    e = @g.zero(@n)
    e[i] = poly_const(Q_ONE)
    e

  # For C(p,q) = p+q+B(p,q), a unit of B gives a translation that
  # removes both linear terms. Solve the left and right equations jointly,
  # even when the unit lies on an oblique axis.
  -> find_unit()
    bilinear_unit(add(@law, add(@p, @q), Q_NEG_ONE))

  -> bilinear_unit(b)
    if !bilinear?(b)
      return nil
    unknown = {}
    @n.times -> (i)
      e = axis(i)
      unknown[i] = at(b, e + @p) + at(b, @p + e)
    target = (@p + @p).map -> (p) p.dup()
    ActionGrammar.new(2*@n, @g.ctx).solve_columns(unknown, {0 => target})

  -> translate()
    shift = find_unit()
    if shift == nil
      # Even without a global unit, a self-interaction c*p_i*q_i can
      # expose a multiplicative factor acting on a translation.
      shift = @g.zero(@n)
      @law.each_with_index -> (p, i)
        c = p[@g.ctx.intern_mono([i+1, 1, @n+i+1, 1])]
        if c != nil
          shift[i] = poly_const(q_div(Q_ONE, c))
    if shift.all?(-> (p) p.empty?())
      return nil
    left = add(@p, shift, Q_NEG_ONE)
    right = add(@q, shift, Q_NEG_ONE)
    law = add(at(@law, left + right), shift)
    action = at(@action, @x + add(@g.vars(@n, @g.dim), shift, Q_NEG_ONE))
    ActionStructure.new(@g, "translated", add(@seed, shift), action, law, shift)

  # Infer a formal logarithm L from doubling D(p) = p*p. At homogeneous
  # degree d, adding h to L changes L(D)-2L by (2^d-2)h. Revert the
  # resulting series one degree at a time. Neither finite exactness nor
  # additivity on distinct arguments follows from the diagonal test.
  -> logarithm()
    double = at(@law, @p + @p)
    log = @p
    [2, 3, 4].each -> (d)
      residual = add(@g.subst(log, double, d), log, [-2, 1])
      scale = q_make(-1, (2**d)-2)
      log = add(log, residual, scale)
    if same_vector?(log, @p)
      return nil
    nonlinear = add(log, @p, Q_NEG_ONE)
    exp = @p
    [2, 3, 4].each -> (d)
      exp = add(@p, @g.subst(nonlinear, exp, d), Q_NEG_ONE)
    action = at(@action, @x + at(exp, @g.vars(@n, @g.dim)))
    ActionStructure.new(@g, "logarithm", at(log, @seed), action, add(@p, @q), @g.zero(@n))

  # In rank two the trace and determinant of left multiplication
  # recover conjugation and a multiplicative quadratic form.
  -> quadratic()
    if @n != 2 || !bilinear?(@law)
      return nil
    l = at(@law, @p + axis(0))
    r = at(@law, @p + axis(1))
    det = poly_mul(l[0], r[1], @g.ctx)
    poly_add_scaled!(det, poly_mul(r[0], l[1], @g.ctx), Q_NEG_ONE)
    trace = poly_add(l[0], r[1])
    diag = @unit.map -> (v) poly_mul(v, trace, @g.ctx)
    [det, add(diag, @p, Q_NEG_ONE)]

  -> commute?()
    same_vector?(@law, at(@law, @q + @p))

  -> inverse()
    if !@unit.all?(-> (p) p.empty?())
      return nil
    # A large approximate inverse must not disqualify a verified monoid.
    begin
      return polynomial_inverse()
    rescue err
      if !err.to_s.starts_with?("action: ")
        raise err
    nil

  -> polynomial_inverse()
    neg = @p.map -> (p) poly_scale(p, Q_NEG_ONE)
    cross = add(@law, add(@p, @q), Q_NEG_ONE)
    inv = neg
    [2, 3, 4].each -> (d)
      inv = add(neg, @g.subst(cross, @p + inv, d), Q_NEG_ONE)
    if same_vector?(at(@law, @p + inv), @unit) && same_vector?(at(@law, inv + @p), @unit)
      return inv
    nil

  -> valid?(part)
    if part == "embedding"
      params = @g.vars(@g.arity, @g.dim)
      return same_vector?(@g.input, at(@action, @x + at(@seed, params)))
    if part == "unit"
      return same_vector?(@x, at(@action, @x + @unit)) &&
        same_vector?(@p, at(@law, @p + @unit)) && same_vector?(@p, at(@law, @unit + @p))
    if part == "composition"
      p = @g.vars(@n, @g.dim)
      q = @g.vars(@n, @g.dim+@n)
      inner = at(@action, @x + q)
      return same_vector?(at(@action, inner + p), at(@action, @x + at(@law, p + q)))
    if part == "associativity"
      r = @g.vars(@n, 2*@n)
      return same_vector?(at(@law, @law + r), at(@law, @p + at(@law, @q + r)))
    raise "unknown action obligation"

  -> complexity(polys)
    cost = 0
    polys.each -> (p)
      p.each -> (id, _) cost += 1 + @g.degree(id)
    cost

# Race complete structures. The cost counts parameter slots and expanded
# terms, charging all four nested calls in the associativity equation.
# A failed child cancels the proposal, even when it is the cheapest.
+ ActionSearch
  ro :frontier, :rejected, :candidates

  -> new(base)
    @candidates = {base.route => base}
    @rejected = []
    @frontier = DiscoveryFrontier.new(self)
    @jobs = [nil]
    @ids = {}
    ["restrict", "translate", "log"].each -> (mode)
      begin
        if mode == "restrict"
          alt = base.restrict()
        elsif mode == "translate"
          alt = base.translate()
        else
          alt = base.logarithm()
        if alt != nil
          @candidates[alt.route] = alt
      rescue err
        if !err.to_s.starts_with?("action: ")
          raise err

  -> same_goal?(a, b)
    tm_eq(a.concl, b.concl)

  -> offers(goal, unfolds)
    id = goal.concl.val
    if id == 0
      out = []
      @candidates.each -> (name, model) out.push([name, model.n])
      return out
    job = @jobs[id]
    [[job[1], job[2]+1]]

  -> obligation(goal, model, part, polys)
    key = part + ":" + polys.map(-> (p) poly_key(p)).join("|")
    if @ids[key] == nil
      @ids[key] = @jobs.size
      uses = part == "associativity" ? 4 : 1
      @jobs.push([model, part, uses * model.complexity(polys)])
    goal.with_concl(mk_nat(@ids[key]))

  -> try_step(goal, step)
    if goal.concl.val == 0
      m = @candidates[step]
      return [[step], [
        obligation(goal, m, "embedding", m.action + m.seed),
        obligation(goal, m, "unit", m.unit + m.action + m.law),
        obligation(goal, m, "composition", m.action + m.law),
        obligation(goal, m, "associativity", m.law)
      ]]
    model = @jobs[goal.concl.val][0]
    begin
      if model.valid?(step)
        return [[step], []]
    rescue err
      if !err.to_s.starts_with?("action: ")
        raise err
    @rejected.push(model.route + "." + step)
    nil

  -> select()
    proof = @frontier.solve(Goal.new([], [], mk_nat(0)))
    proof == nil ? nil : @candidates[proof[0]]

# Replay scalar components to keep the inferred representation independent
# of any record, group or matrix library.
+ PolynomialCertificate
  -> labels(base, n)
    out = []
    n.times -> (i) out.push(base + (i+1).to_s)
    out

  -> define(label, args, polys, axes)
    names = labels(@name + "." + label, polys.size)
    @functions[label] = names
    polys.each_with_index -> (p, i)
      expr = discovery_named_expression(p, @g.ctx, @ty, axes)
      @lines.push("-> " + names[i] + " (" + args.join(" ") + " : [@field]) : [@field] := " + expr)

  -> call(label, args)
    @functions[label].map -> (name) "(" + name + " " + args.join(" ") + ")"

  -> law(label, args, lhs, rhs, defs)
    names = []
    defs.each -> (key) names += @functions[key]
    lhs.each_with_index -> (l, i)
      @lines.push("+ " + @name + "." + label + (i+1).to_s + " (" + args.join(" ") + " : [@field]) : " + l + " = " + rhs[i])
      @lines.push("  simp only \[" + names.join(", ") + "] <;> ring")

+ ActionCertificate < PolynomialCertificate
  -> new(@name, @g, @m)
    @ty = ty_real
    @field = "ℝ"
    @lines = []
    @functions = {}
    @x = labels("x", @g.dim)
    @a = labels("a", @g.arity)
    @p = labels("p", @m.n)
    @q = labels("q", @m.n)
    @r = labels("r", @m.n)
    @functions["input"] = ["x", "y", "z"][0...@g.dim].map(-> (axis) @name + "." + axis)

  -> distribute(label, args, left, right)
    sum = []
    @m.n.times -> (i) sum.push(left[i] + " + " + right[i])
    law(label, @p + @q + @r, call("mul", args), sum, ["mul"])

  -> emit(search)
    cost = search.frontier.cost
    @lines.push("-- [@name] generators [@g.initial] -> [@g.basis.size], rounds [@g.rounds], DETOUR [@m.route], dimension [@m.n], cost [cost]")
    define("encode", @a, @m.seed, @a)
    define("act", @p + @x, @m.action, @x + @p)
    define("mul", @p + @q, @m.law, @p + @q)
    unit = @m.unit.map -> (p) "(" + discovery_named_expression(p, @g.ctx, ty_real, []) + ")"
    prod = call("mul", @p + @q)
    law("embed", @a + @x, call("input", @a + @x), call("act", call("encode", @a) + @x), ["input", "act", "encode"])
    law("identity", @x, call("act", unit + @x), @x, ["act"])
    law("compose", @p + @q + @x, call("act", @p + call("act", @q + @x)), call("act", prod + @x), ["act", "mul"])
    law("left", @p, call("mul", unit + @p), @p, ["mul"])
    law("right", @p, call("mul", @p + unit), @p, ["mul"])
    law("assoc", @p + @q + @r, call("mul", prod + @r), call("mul", @p + call("mul", @q + @r)), ["mul"])
    if @m.bilinear?(@m.law)
      sum = []
      @m.n.times -> (i) sum.push("(" + @q[i] + " + " + @r[i] + ")")
      distribute("distLeft", @p + sum, prod, call("mul", @p + @r))
      distribute("distRight", sum + @p, call("mul", @q + @p), call("mul", @r + @p))
      quad = @m.quadratic()
      if quad != nil
        define("norm", @p, [quad[0]], @p)
        define("conj", @p, quad[1], @p)
        norm = call("norm", @p)[0]
        scaled = unit.map -> (u) u + " * " + norm
        law("adjoint", @p, call("mul", @p + call("conj", @p)), scaled, ["mul", "conj", "norm"])
        law("involution", @p, call("conj", call("conj", @p)), @p, ["conj"])
        law("normMul", @p+@q, call("norm", prod), [norm + " * " + call("norm", @q)[0]], ["mul", "norm"])
    if @m.commute?()
      law("comm", @p + @q, prod, call("mul", @q + @p), ["mul"])
    inv = @m.inverse()
    if inv != nil
      define("inv", @p, inv, @p)
      law("undo", @p, call("mul", @p + call("inv", @p)), unit, ["mul", "inv"])
      law("cancel", @p, call("mul", call("inv", @p) + @p), unit, ["mul", "inv"])
    @lines.join("\n")

+ StructureDiscovery
  -> new(@session)
    nil

  -> infer(name, axes)
    if axes.size > 3 || axes != ["x", "y", "z"][0...axes.size]
      return nil
    g = ActionGrammar.new(axes.size)
    begin
      axes.each -> (axis)
        if !g.read(@session.k.defs[name + "." + axis].concl.b)
          return nil
      model = g.close()
      if model == nil
        return nil
      search = ActionSearch.new(model)
      best = search.select()
      if best == nil
        return nil
      ActionCertificate.new(name, g, best).emit(search)
    rescue err
      if err.to_s.starts_with?("action: ") || err.to_s.starts_with?("recurrence: ")
        return nil
      raise err

  -> complete(src)
    groups = {}
    commands = parse_program(src)
    if commands.empty?() || commands.size > 48
      raise "expected one to 48 polynomial components"
    commands.each -> (cmd)
      if cmd.kind != :def || !cmd.eqns.empty?()
        raise "expected only polynomial definitions"
      parts = cmd.name.split(".")
      if parts.size != 2
        raise "expected polynomial definitions named family.x, family.y, family.z"
      if groups[parts[0]] == nil
        groups[parts[0]] = []
      groups[parts[0]].push(parts[1])
      @session.elab.reset_counter
      @session.exec(cmd)
    out = [src.strip]
    failed = []
    groups.each -> (name, axes)
      script = infer(name, axes.sort)
      if script == nil
        failed.push(name)
      else
        out.push(check_discovery_script(@session, script))
    if !failed.empty?()
      raise "unsupported action: " + failed.join(", ")
    if @session.failures != 0
      raise "failed to certify action"
    out.join("\n\n")

-> satori_discover_structure(root, args)
  if args.size != 2
    << "usage: satori discover-structure FILE.sat"
    return 1
  begin
    s = Session.new(root)
    s.quiet = true
    s.suppress_stdout = true
    s.load_prelude
    << StructureDiscovery.new(s).complete(File.read(args[1]))
    0
  rescue err
    << "-- discover-structure: " + err.to_s
    1

# Statement route. The unknown functions of the first k arguments act
# linearly on state polynomials. Recover their complete supports and
# coefficients together, without a degree template for the witnesses.
+ ActionWitness
  -> propose(ex)
    fs = []
    body = nil
    while ex != nil && ex.tag == :lam && fs.size < 4
      opened = dest_lam_fresh(ex, fs)
      fs.push(opened[0])
      body = opened[1]
      ex = dest_unop_op(body, OP_EX)
    if ex != nil || fs.empty?()
      return nil
    ty = fs[0].ty
    k = 0
    while ty.fun?() && k < 8
      k += 1
      ty = ty.cod
    expected = ty_funs(Array.new(k, ty), ty)
    if k < 1 || !["real", "rat"].include?(ty.name) || !fs.all?(-> (f) ty_eq(f.ty, expected))
      return nil
    if binop_opcode(body) == OP_AND
      body = body.a.b
    axes = []
    binder = dest_unop_op(body, OP_ALL)
    while binder != nil && binder.tag == :lam && ty_eq(binder.ty, ty) && axes.size < k+3
      opened = dest_lam_fresh(binder, fs + axes)
      axes.push(opened[0])
      body = opened[1]
      binder = dest_unop_op(body, OP_ALL)
    d = axes.size - k
    # With no extra state variables, solve for the values at each point.
    # This constructs lambdas even where auto would prove only existence
    # by choice. Keep coupled functions in the same linear solve.
    if d < 0 || binder != nil
      return nil
    rows = []
    while binop_opcode(body) == OP_AND && rows.size < 4
      rows.push(body.a.b)
      body = body.b
    rows.push(body)
    if rows.size > 4
      return nil
    g = ActionGrammar.new(rows.size)
    ctx = g.ctx
    params = axes[0...k]
    axes[k...axes.size].each -> (x) ctx.atom(x)
    params.each -> (x) ctx.atom(x)
    unknown = {}
    fs.each_with_index -> (f, i)
      ctx.atom(mk_apps(f, params))
      unknown[i] = g.zero(rows.size)
    known = g.zero(rows.size)
    budget = [512]
    rows.each_with_index -> (eq, j)
      if binop_opcode(eq) != OP_EQ || !ty_eq(type_of(eq.b), ty)
        return nil
      recurrence_ring_cost(eq.a.b, ty.name, budget, 6, 256)
      recurrence_ring_cost(eq.b, ty.name, budget, 6, 256)
      delta = poly_add(ring_norm(eq.a.b, ty.name, ctx), poly_scale(ring_norm(eq.b, ty.name, ctx), Q_NEG_ONE))
      delta.each -> (id, q)
        m = ctx.monos[id]
        if m.empty?() || m[m.size-2] <= axes.size
          known[j][id] = q_neg(q)
        else
          i = m[m.size-2]-axes.size-1
          if i >= fs.size || m[m.size-1] != 1 || (m.size > 2 && m[m.size-4] > d)
            return nil
          unknown[i][j][ctx.intern_mono(m[0...m.size-2])] = q
    coeffs = g.solve_columns(unknown, g.columns(known, d))
    if coeffs == nil
      return nil
    values = coeffs.map -> (p) discovery_function(p, ctx, ty, k)
    "use " + values.join(", ")

# Recover a square polynomial coordinate change from either G(F(x)) = x
# or F(G(x)) = x. The search is bounded. A truncated series is never a
# certificate, even if it happens to satisfy one direction to high order.
+ InverseWitness
  -> propose(ex)
    fs = []
    body = nil
    while ex != nil && ex.tag == :lam && fs.size < 4
      opened = dest_lam_fresh(ex, fs)
      fs.push(opened[0])
      body = opened[1]
      ex = dest_unop_op(body, OP_EX)
    @n = fs.size
    if ex != nil || @n == 0 || !fs[0].ty.fun?()
      return nil
    @ty = fs[0].ty.dom
    expected = ty_funs(Array.new(@n, @ty), @ty)
    if !["real", "rat"].include?(@ty.name) || !fs.all?(-> (f) ty_eq(f.ty, expected))
      return nil
    axes = []
    @n.times -> (_)
      q = dest_unop_op(body, OP_ALL)
      if q == nil || q.tag != :lam || !ty_eq(q.ty, @ty)
        return nil
      opened = dest_lam_fresh(q, fs + axes)
      axes.push(opened[0])
      body = opened[1]
    # Index the equations by their target coordinates. The input order,
    # equation order and order of the existential binders may all differ.
    rows = Array.new(@n, nil)
    @n.times -> (i)
      eq = body
      if i+1 < @n
        if binop_opcode(body) != OP_AND
          return nil
        eq = body.a.b
        body = body.b
      if binop_opcode(eq) != OP_EQ
        return nil
      j = position(axes, eq.b)
      other = eq.a.b
      if j == nil
        j = position(axes, eq.a.b)
        other = eq.b
      if j == nil || rows[j] != nil
        return nil
      rows[j] = other
    @ctx = RingCtx.new(@ty.name)
    @g = ActionGrammar.new(@n, @ctx)
    order = []
    args = nil
    rows.each -> (row)
      parts = strip_app(row)
      idx = position(fs, parts[0])
      if idx == nil || parts[1].size != @n || order.include?(idx)
        break
      if args == nil
        args = parts[1]
      elsif !same_terms?(args, parts[1])
        break
      order.push(idx)
    if order.size == @n
      axes.each -> (x) @ctx.atom(x)
      map = read_map(args)
    else
      # In a right inverse equation only the identical calls f_i(x) may
      # be treated as unknown coordinates. Any other atom rejects the map.
      fs.each -> (f) @ctx.atom(mk_apps(f, axes))
      map = read_map(rows)
      order = []
      @n.times -> (i) order.push(i)
    if map == nil
      return nil
    inverse = invert(map)
    if inverse == nil
      return nil
    result = Array.new(@n, nil)
    order.each_with_index -> (j, i) result[j] = discovery_function(inverse[i], @ctx, @ty, @n)
    "use " + result.join(", ")

  -> position(vars, term)
    vars.each_with_index -> (v, i)
      if tm_eq(v, term)
        return i
    nil

  -> same_terms?(a, b)
    a.each_with_index -> (x, i)
      if !tm_eq(x, b[i])
        return false
    true

  -> read_map(args)
    fuel = [512]
    out = []
    args.each -> (term)
      recurrence_ring_cost(term, @ty.name, fuel, 8, 256)
      poly = ring_norm(term, @ty.name, @ctx)
      poly.each -> (id, _)
        m = @ctx.monos[id]
        if !m.empty?() && m[m.size-2] > @n
          return nil
      out.push(poly)
    out

  -> subtract(a, b)
    out = []
    a.each_with_index -> (p, i) out.push(poly_add(p, poly_scale(b[i], Q_NEG_ONE)))
    out

  -> same_polys?(polys, expected)
    polys.each_with_index -> (p, i)
      if !poly_eq?(p, expected[i])
        return false
    true

  # Write F = c + Lx + H, with H of order at least two. Solve once for
  # L^-1, then each iteration fixes another homogeneous degree of V in
  # V(y) = L^-1(y - H(V(y))). Translate back only after convergence.
  -> invert(map)
    @vars = @g.vars(@n)
    linear = {}
    @n.times -> (i) linear[i] = @g.zero(@n)
    high = @g.zero(@n)
    offset = @g.zero(@n)
    map.each_with_index -> (p, j)
      p.each -> (id, q)
        if id == 0
          offset[j][0] = q
        elsif @g.degree(id) == 1
          linear[@ctx.monos[id][0]-1][j][0] = q
        else
          high[j][id] = q
    inv = @g.solve_columns(linear, @g.columns(@vars, 0))
    if inv == nil
      return nil
    v = inv
    shifted = subtract(@vars, offset)
    degree = 1
    while degree <= 8
      residual = @g.subst(high, v)
      next_v = @g.subst(inv, subtract(@vars, residual))
      if same_polys?(next_v, v)
        answer = @g.subst(v, shifted)
        if same_polys?(@g.subst(answer, map), @vars) && same_polys?(@g.subst(map, answer), @vars)
          return answer
        return nil
      degree += 1
      next_v.each -> (p)
        p.keys.each -> (id)
          if @g.degree(id) > degree
            p.delete(id)
      v = next_v
    nil
