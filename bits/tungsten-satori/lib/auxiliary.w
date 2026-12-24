# Invert a polynomial observable of a constructor using weighted homogeneity.
# A rule  obs (build u v w) = P(u,v,w)  supplies the model. No coefficients,
# variable names, roots or domain-specific identities are built into search.
# Only proposals leave this class. DETOUR must still prove every obligation.
+ HomogeneousFit
  -> new(@parameters, @axes, @target, @observable, @scaled)
    @points = [[1, 0], [0, 1]]
    @forms = {}
    @wanted = []
    @answers = []
    @remaining = 18000
    @values = []
    @parameters.times -> (_) @values.push(0)

  -> degree(terms, weights)
    d = nil
    terms.each -> (entry)
      mono = entry[1]
      k = 0
      i = 0
      while i < mono.size
        if mono[i] > weights.size
          return nil
        k += weights[mono[i]-1] * mono[i+1]
        i += 2
      if d != nil && k != d
        return nil
      d = k
    d

  -> evaluate(terms, inputs)
    sum = 0
    terms.each -> (entry)
      value = entry[0]
      m = entry[1]
      i = 0
      while i < m.size
        value = zmul(value, int_pow(inputs[m[i]-1], m[i+1]))
        i += 2
      sum = zadd(sum, value)
    sum

  -> power(name, n)
    n == 1 ? name : name + "^" + n.to_s

  # Enumerate short binary forms. Reuse the evaluations of each monomial
  # across the signed sums and across all constructor arguments of this weight.
  -> forms(d)
    if @forms[d] != nil
      return @forms[d]
    basis = []
    i = 0
    while i <= d
      factors = []
      if i < d
        factors.push(power(@axes[0], d-i))
      if i > 0
        factors.push(power(@axes[1], i))
      values = @points.map -> (p) int_pow(p[0], d-i) * int_pow(p[1], i)
      basis.push([factors.join("*"), values])
      i += 1
    result = [["0", @points.map(-> (_) 0)]]
    basis.each_with_index -> (a, j)
      [-1, 1].each -> (s)
        text = (s < 0 ? "-" : "") + a[0]
        result.push([text, a[1].map(-> (x) s*x)])
        k = j+1
        while k < basis.size
          b = basis[k]
          [1, -1].each -> (t)
            samples = []
            a[1].each_with_index -> (x, n) samples.push(s*x + t*b[1][n])
            result.push([text + (t < 0 ? " - " : " + ") + b[0], samples])
          k += 1
    @forms[d] = result
    result

  -> choose(pools, chosen)
    if chosen.size < pools.size
      pools[chosen.size].each -> (f)
        if @remaining <= 0 || @answers.size >= 8
          break
        chosen.push(f)
        choose(pools, chosen)
        chosen.pop
      return
    @remaining -= 1
    scale = @scaled ? nil : 1
    @wanted.each_with_index -> (wanted, i)
      chosen.each_with_index -> (f, j) @values[j] = f[1][i]
      got = evaluate(@observable, @values)
      if scale == nil && wanted != 0
        if got == 0
          return
        factor = q_make(got, wanted)
        if factor[1] != 1
          return
        scale = factor[0]
      if got != zmul(scale || 0, wanted)
        return
    if scale == nil
      return
    @answers.push([scale, chosen.map(-> (f) "(" + f[0] + ")").join(" ")])

  -> weights(prefix)
    if prefix.size == @parameters
      if degree(@observable, prefix) == @degree
        choose(prefix.map(-> (w) forms(w)), [])
      return
    w = 1
    while w <= @degree && w <= 4 && @remaining > 0 && @answers.size < 8
      weights(prefix + [w])
      w += 1

  -> solve()
    @degree = degree(@target, [1, 1])
    if @degree == nil || @degree < 1 || @degree > 8
      return []
    # d+1 distinct projective points determine a degree-d binary form.
    # Axis samples usually reject most candidates before any mixed point.
    i = 1
    while i < @degree
      @points.push([1, i % 2 == 1 ? (i+1)/2 : -(i/2)])
      i += 1
    @wanted = @points.map -> (p) evaluate(@target, p)
    weights([])
    @answers

+ AuxiliaryObjects
  -> new(@session, @probe, @search)
    @k = @probe.k

  -> terms(t, ctx)
    recurrence_ring_cost(t, @kind, [128], 8, 128)
    result = []
    ring_norm(t, @kind, ctx).each -> (id, q)
      if q[1] != 1
        raise "expected integral coefficients"
      result.push([q[0], ctx.monos[id]])
    result

  # Expose a common power and eliminate one dependent coordinate. Replay
  # can do the same with simp only, using the original named hypothesis.
  -> reductions(goal, target)
    rules = []
    name = "mul_pow." + @kind
    if @search.product_power?(target) && @session.theorems[name] != nil
      rules.push(make_rule(@probe.d, @session.theorems[name], name))
    goal.hyps.each -> (h)
      if binop_opcode(h[1]) != OP_EQ || !ty_eq(type_of(h[1].b), type_of(target)) || !@probe.auto_small_term?(h[1], [128])
        next
      lhs = h[1].a.b
      rhs = h[1].b
      if binop_opcode(lhs) == OP_ADD && (rhs.tag == :var || binop_opcode(rhs) == OP_POW) &&
          !tm_contains?(lhs, rhs) && !tm_contains?(target, lhs)
        rules.push(make_rule(@probe.d, @k.sym(@k.assume(h[1])), "← " + h[0]))
        break
    rules

  -> constructor(rule, ty)
    if !rule.is_eq || !rule.conds.empty?() || !rule.tvs.empty?() ||
        rule.lhs.tag != :app || !ty_eq(type_of(rule.lhs.b), ty) || auto_registration_error(rule.th.tags) != nil
      return nil
    call = strip_app(rule.lhs.b)
    args = call[1]
    if call[0].tag != :const || args.size < 2 || args.size > 3 || args.size != rule.pvars.size
      return nil
    ctx = RingCtx.new(@kind)
    args.each_with_index -> (v, i)
      if v.tag != :var || !rule.pvars[v.vkey] || v.ty.name != @kind || ctx.atom(v) != i+1
        return nil
    [call[0].name, args.size, terms(rule.rhs, ctx)]

  -> propose(goal, ex)
    opened = dest_lam_fresh(ex, goal.all_terms)
    scale = nil
    inner = dest_unop_op(opened[1], OP_EX)
    if inner != nil && inner.tag == :lam && ex.ty.name == "int"
      scale = opened[0]
      opened = dest_lam_fresh(inner, goal.all_terms + [scale])
    unknown = opened[0]
    body = opened[1]
    binders = []
    while binders.size < 2
      binder = dest_unop_op(body, OP_ALL)
      if binder == nil || binder.tag != :lam
        break
      opened = dest_lam_fresh(binder, goal.all_terms + [unknown] + binders)
      binders.push(opened[0])
      body = opened[1]
    if binop_opcode(body) == OP_AND
      body = body.a.b
    if binop_opcode(body) != OP_EQ
      return []
    lhs = body.a.b
    rhs = body.b
    if !tm_free_in?(unknown, lhs)
      lhs = body.b
      rhs = body.a.b
    if lhs.tag != :app || lhs.a.tag != :const || tm_free_in?(unknown, rhs)
      return []
    call = strip_app(lhs.b)
    if !tm_eq(call[0], unknown) || call[1].size != binders.size
      return []
    binders.each_with_index -> (v, i)
      if !tm_eq(v, call[1][i])
        return []
    rules = @session.simp_by_head[lhs.a.name]
    @kind = type_of(rhs).name
    if rules == nil || !["int", "rat", "real"].include?(@kind)
      return []
    if scale != nil
      if binop_opcode(rhs) != OP_MUL
        return []
      if tm_eq(rhs.a.b, scale)
        rhs = rhs.b
      elsif tm_eq(rhs.b, scale)
        rhs = rhs.a.b
      else
        return []
      if tm_free_in?(scale, rhs)
        return []
    ctx = RingCtx.new(@kind)
    binders.each -> (v) ctx.atom(v)
    normal = reductions(goal, rhs)
    if !normal.empty?()
      simp = Simp.new(@probe.d, normal)
      simp.step_limit = 128
      rhs = simp.simp_conv(rhs, 0).concl.b
    target = terms(rhs, ctx)
    axes = [nil, nil]
    ctx.atoms.each -> (_, bucket)
      bucket.each -> (pair)
        if pair[1] > 2 || !ty_eq(type_of(pair[0]), type_of(rhs))
          return []
        axes[pair[1]-1] = pair[0].tag == :var ? tm_show(pair[0]) : "(" + tm_show(pair[0]) + ")"
    if axes.include?(nil)
      return []
    prefix = ""
    if !binders.empty?()
      prefix += "fun " + binders.map(-> (b) tm_show(b)).join(" ") + " => "
    steps = []
    rules.each -> (rule)
      model = constructor(rule, type_of(lhs.b))
      if model != nil
        choices = HomogeneousFit.new(model[1], axes, target, model[2], scale != nil).solve()
        choices.each -> (choice)
          factor = scale == nil ? "" : choice[0].to_s + ", "
          steps.push("use " + factor + prefix + model[0] + " " + choice[1])
        if steps.size >= 8
          break
    steps

  # Keep observable evaluation as its own proof edge. A proposal which
  # fails a second invariant must lose even if its first invariant matched.
  -> rewrites(goal)
    c = goal.concl
    [c.a.b, c.b].each -> (lhs)
      if lhs.tag != :app || lhs.a.tag != :const || lhs.b.tag != :app
        next
      rules = @session.simp_by_head[lhs.a.name]
      if rules == nil
        next
      @kind = type_of(lhs).name
      if !["int", "rat", "real"].include?(@kind)
        next
      rule = rules.find -> (r)
        r.lhs.tag == :app && r.lhs.b.tag == :app && r.conds.empty?() &&
          tm_eq(spine_head(r.lhs.b), spine_head(lhs.b)) && auto_registration_error(r.th.tags) == nil
      if rule != nil
        target = tm_eq(lhs, c.b) ? c.a.b : c.b
        names = [rule.name] + reductions(goal, target).map(-> (r) r.name)
        return ["simp only \[" + names.join(", ") + "]"]
    []

  # A local rule may require an object which is absent from the goal.
  # Recover candidates from equality premises, then push them through
  # conclusions of other rules to find a missing argument of a refutation.
  # For instance, a constructor can give a curve, and a premise about
  # its torsion can expose a representation of a different type.
  -> local_routes(goal)
    c = goal.concl
    refute = is_const?(c, "⊥")
    if !refute && spine_head(c).tag != :var
      return []
    clauses = []
    routes = []
    goal.hyps.each -> (h)
      binder = dest_unop_op(h[1], OP_ALL)
      if binder == nil || binder.tag != :lam || clauses.size >= 24
        next
      opened = dest_lam_fresh(binder, goal.all_terms)
      x = opened[0]
      conclusion = opened[1]
      guards = []
      while binop_opcode(conclusion) == OP_IMP && guards.size < 6
        guards.push(conclusion.a.b)
        conclusion = conclusion.b
      if guards.empty?()
        next
      if refute
        clauses.push([h[0], x, guards, conclusion])
        next
      sides = binop_opcode(conclusion) == OP_AND ? [conclusion.a.b, conclusion.b] : [conclusion]
      sides.each_with_index -> (side, index)
        m = Matcher.new({x.vkey => true}, {})
        if m.m(side, c, 0, true) && m.tm[x.vkey] != nil
          if sides.size == 1
            routes.push("apply " + h[0])
          else
            term = tm_show(m.tm[x.vkey])
            routes.push("apply (" + h[0] + " (" + term + "))." + (index+1).to_s)
    if refute
      return refutations(goal, clauses)
    routes

  -> refutations(goal, clauses)
    ends = clauses.select -> (r) is_const?(r[3], "⊥") && r[2].size == 1
    if ends.empty?()
      return []
    routes = []
    attempts = 0
    clauses.each -> (source)
      x = source[1]
      source[2].each -> (premise)
        if binop_opcode(premise) != OP_EQ || !tm_free_in?(x, premise) || attempts >= 4
          next
        attempts += 1
        begin
          witnesses = propose(goal, mk_lam(x, premise))
        rescue unsupported
          next
        witnesses.each -> (step)
          begin
            arg = @probe.elab_term(goal, lex_source(step[4...step.size])[0].toks, x.ty)
          rescue unsupported
            next
          clauses.each -> (link)
            v = link[1]
            if !ty_eq(v.ty, x.ty) || !tm_free_in?(v, link[3])
              next
            instance = tm_subst(link[3], {v.vkey => arg})
            ends.each -> (last)
              y = last[1]
              m = Matcher.new({y.vkey => true}, {})
              if m.m(last[2][0], instance, 0, true) && m.tm[y.vkey] != nil
                routes.push("apply " + last[0] + " (" + tm_show(m.tm[y.vkey]) + ")")
                if routes.size >= 8
                  return routes
    routes.uniq

  # Transport an operation through a coordinate map. If an argument is
  # encoded, look for a left inverse in the hypotheses and reconstruct
  # the input to the right-hand side. Other laws remain ordinary goals.
  -> transport(goal, ex)
    opened = dest_lam_fresh(ex, goal.all_terms)
    f = opened[0]
    body = opened[1]
    if binop_opcode(body) == OP_AND
      body = body.a.b
    vars = []
    while vars.size < 4
      binder = dest_unop_op(body, OP_ALL)
      if binder == nil || binder.tag != :lam
        break
      opened = dest_lam_fresh(binder, goal.all_terms + vars + [f])
      vars.push(opened[0])
      body = opened[1]
    if vars.empty?() || binop_opcode(body) != OP_EQ || tm_free_in?(f, body.b)
      return nil
    call = strip_app(body.a.b)
    if !tm_eq(call[0], f) || call[1].size != vars.size
      return nil
    params = []
    subst = {}
    changed = false
    call[1].each -> (arg)
      x = arg.tag == :app ? arg.b : arg
      if x.tag != :var || !vars.any?(-> (v) tm_eq(v, x)) || subst.has_key?(x.vkey)
        return nil
      name = fresh_name("u", goal.all_terms + vars + params)
      input = mk_var(name, type_of(arg))
      params.push(input)
      if x == arg
        subst[x.vkey] = input
      else
        goal.hyps.each -> (h)
          inv = dest_unop_op(h[1], OP_ALL)
          if inv == nil || inv.tag != :lam || !ty_eq(inv.ty, x.ty)
            next
          eq = tm_instantiate(inv.b, x, 0)
          if binop_opcode(eq) == OP_EQ && tm_eq(eq.b, x) && eq.a.b.tag == :app &&
              tm_eq(eq.a.b.b, arg) && !tm_free_in?(x, eq.a.b.a)
            subst[x.vkey] = mk_app(eq.a.b.a, input)
            changed = true
            break
        if !subst.has_key?(x.vkey)
          return nil
    if !changed
      return nil
    "use " + tm_show(mk_lams(params, tm_subst(body.b, subst)))

  -> local_rewrite(goal)
    c = goal.concl
    if spine_head(c.a.b).tag != :var && spine_head(c.b).tag != :var
      return nil
    names = []
    goal.hyps.each -> (h)
      if names.size >= 12 || dest_unop_op(h[1], OP_ALL) == nil
        next
      eq = premise_conclusion(h[1])
      if binop_opcode(eq) == OP_EQ
        head = spine_head(eq.a.b)
        if head.tag == :var && tm_contains?(c, head)
          names.push(h[0])
    names.empty?() ? nil : "simp only \[" + names.join(", ") + "]"
