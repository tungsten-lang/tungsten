# Auto abs bounds, countermodel sampling, and arithmetic models.

+ Prover
  -> auto_abs_bounds(th)
    cmp = dest_cmp_rel(th.concl)
    if cmp == nil || (cmp[0] != "≤" && cmp[0] != "<")
      return nil
    value = dest_unop(cmp[1], "abs")
    if value == nil || !["int", "rat", "real"].include?(type_of(value).name)
      return nil
    name = cmp[0] == "≤" ? "abs_le." : "abs_lt."
    rule = auto_loaded_rule(name + type_of(value).name)
    if rule == nil
      return nil
    begin
      return @k.eq_mp(@k.spec(cmp[2], @k.spec(value, rule)), th)
    rescue e
      nil

  # Supply checked endpoint bounds only for min/max terms already present in
  # a comparison. Closed-term collection and the existing fact cap bound this
  # enrichment; no new min/max applications or branch assumptions are invented.
  -> auto_minmax_facts(conclusion, facts)
    if (conclusion.search_ops & TERM_MINMAX) == 0
      return false
    cmp = dest_cmp_rel(conclusion)
    if cmp == nil
      return false
    terms = []
    auto_collect_terms(cmp[1], terms)
    auto_collect_terms(cmp[2], terms)
    added = false
    terms.each -> (term)
      spine = strip_app(term)
      if spine[0].tag == :const && ["min", "max"].include?(spine[0].name) && spine[1].size == 2
        suffix = type_of(term).name
        if ["nat", "int", "rat", "real"].include?(suffix)
          prefix = spine[0].name == "min" ? "min_le_" : "le_max_"
          ["left", "right"].each -> (side)
            rule = auto_loaded_rule(prefix + side + "." + suffix)
            if rule != nil
              begin
                th = @k.spec(spine[1][1], @k.spec(spine[1][0], rule))
                if auto_add_fact(facts, th)
                  added = true
              rescue e
                0
    added

  -> auto_introduce_search(goal, facts, terms, used, depth, budget, arithmetic)
    if depth <= 0 || budget[0] <= 0
      return nil
    if dest_unop(goal.concl, "∀") != nil || dest_binop(goal.concl, "⇒") != nil
      facts.each -> (known)
        if tm_eq(known.concl, goal.concl)
          return known
    universal = dest_unop(goal.concl, "∀")
    if universal != nil && universal.tag == :lam && budget[0] > 0
      budget[0] -= 1
      v = auto_fresh(goal, facts, terms, universal.ty)
      body = tm_instantiate(universal.b, v, 0)
      proof = auto_search(goal.with_concl(body), facts + [], terms + [v], used, depth - 1, budget, arithmetic)
      if proof != nil
        return @k.gen(v, proof)
    implication_goal = dest_binop(goal.concl, "⇒")
    if implication_goal != nil && budget[0] > 0
      budget[0] -= 1
      proof = auto_search(goal.with_concl(implication_goal[1]), facts + [@k.assume(implication_goal[0])], terms, used, depth - 1, budget, arithmetic)
      if proof != nil
        return @k.disch(implication_goal[0], proof)
    nil

  # A concrete assignment can rule out a comparison before auto starts
  # applying lemmas backwards. Only evaluate small, first-order arithmetic
  # expressions. Never unfold definitions or evaluate arbitrary powers.
  -> small_model_term?(t, fuel, guarded = false)
    fuel[0] -= 1
    if fuel[0] < 0
      return false
    if guarded && (t.op == OP_TRUE || t.op == OP_FALSE)
      return true
    if t.tag == :lit
      n = t.val.is_a?(Integer) ? t.val : t.val[0]
      if n > fuel[1] && n < 256
        fuel[1] = n
      return numeric_type?(t.ty)
    if t.tag == :var
      return numeric_type?(t.ty) || (guarded && t.ty == TY_BOOL_SINGLETON)
    if t.tag != :app
      return false
    if guarded && omega_conditional?(t)
      return small_model_term?(t.a.a.b, fuel, true) && small_model_term?(t.a.b, fuel, true) && small_model_term?(t.b, fuel, true)
    # Only fully applied free functions over numeric coordinates. A model
    # must choose one function for all its occurrences, including in hints.
    if t.a.tag == :var || (t.a.tag == :app && t.a.a.tag == :var)
      if !numeric_type?(type_of(t)) || !numeric_type?(type_of(t.b)) || !small_model_term?(t.b, fuel, guarded)
        return false
      fuel[2] = true
      return t.a.tag == :var || (numeric_type?(type_of(t.a.b)) && small_model_term?(t.a.b, fuel, guarded))
    case t.a.op
    when OP_NEG, OP_ABS, OP_NOT, OP_INT_OF_NAT, OP_RAT_OF_INT, OP_REAL_OF_RAT, OP_NAT_OF_INT, OP_FLOOR
      return small_model_term?(t.b, fuel, guarded)
    if t.a.tag != :app
      return false
    case t.a.a.op
    when OP_POW
      limit = fuel.size > 3 ? fuel[3] : 2
      t.b.tag == :lit && t.b.val >= 2 && t.b.val <= limit && (t.a.b.search_ops & TERM_POWER) == 0 && small_model_term?(t.a.b, fuel, guarded)
    when OP_ADD, OP_SUB, OP_MUL, OP_DIV, OP_MOD, OP_LT, OP_LE, OP_EQ, OP_AND, OP_OR, OP_IMP
      small_model_term?(t.a.b, fuel, guarded) && small_model_term?(t.b, fuel, guarded)
    else
      false

  # The bounded fragment of KEval: ∀ i, i < n → P i or ∃ i, i < n ∧ P i,
  # with either a strict or an inclusive upper bound.
  -> model_range_guard(t)
    if t.tag != :app || (t.a.op != OP_ALL && t.a.op != OP_EX)
      return nil
    lam = t.b
    if lam.tag != :lam || lam.ty != ty_nat || binop_opcode(lam.b) != (t.a.op == OP_ALL ? OP_IMP : OP_AND)
      return nil
    guard = lam.b.a.b
    op = binop_opcode(guard)
    if (op != OP_LT && op != OP_LE) || guard.a.b.tag != :bnd || guard.a.b.idx != 0
      return nil
    guard

  # KEval can check a bounded natural quantifier exhaustively. Limit the
  # domain before evaluation, including when replaying an assignment from
  # a different branch. The grid assigns scalar variables only 0 or 1.
  -> small_model_formula?(t, fuel, assignment = nil)
    if (t.search_ops & TERM_LAMBDA) == 0
      return small_model_term?(t, fuel, true)
    fuel[0] -= 1
    if fuel[0] < 0 || t.tag != :app
      return false
    case binop_opcode(t)
    when OP_AND, OP_OR, OP_IMP
      return small_model_formula?(t.a.b, fuel, assignment) && small_model_formula?(t.b, fuel, assignment)
    guard = model_range_guard(t)
    if guard == nil
      return false
    limit = guard.b
    if limit.tag == :var && assignment != nil
      limit = assignment[limit.vkey]
    if limit == nil
      return false
    if limit.tag == :lit
      if limit.val > 16
        return false
    elsif limit.tag != :var || assignment != nil
      return false
    # Inspect the open body with the ordinary first-order term checker.
    # The evaluator receives the original binder, never a sampled instance.
    if !auto_small_term?(t.b.b, [fuel[0]])
      return false
    fuel[2] = true
    small_model_term?(dest_lam_fresh(t.b, [])[1], fuel)

  # Test the origin with all propositions true, then all false. A free
  # numeric function has one interpretation across the entire sequent.
  # Only a verified counterexample can rule out a proof.
  -> omega_counterexample?(goal, extra, choices = nil, fact_limit = 32)
    # A difference path may name one intermediate variable per step.
    # Larger explicit searches also need space to check their witnesses.
    capacity = fact_limit > 128 ? fact_limit : 128
    if (goal.concl.op != OP_FALSE && !comparison?(goal.concl)) || goal.hyps.size + extra.size > fact_limit || goal.fixes.size > capacity
      return false
    assignment = {}
    guards = []
    goal.fixes.each -> (entry)
      v = entry[1]
      ty = v.ty
      if ty == TY_BOOL_SINGLETON
        if choices == nil
          guards.push(v.vkey)
        assignment[v.vkey] = choices != nil && choices.has_key?(v.vkey) ? choices[v.vkey] : @k.truth_tm
      elsif numeric_type?(ty)
        assignment[v.vkey] = choices != nil && choices.has_key?(v.vkey) ? choices[v.vkey] : model_integer(ty, 0)
      elsif ty.fun? && numeric_type?(ty.dom)
        # Match both arities accepted by small_model_term?. The nested
        # lambdas denote the same zero function at every pair of inputs.
        result = ty.cod
        if numeric_type?(result)
          assignment[v.vkey] = mk_lam_raw("x", ty.dom, model_integer(result, 0))
        elsif result.fun? && numeric_type?(result.dom) && numeric_type?(result.cod)
          row = mk_lam_raw("y", result.dom, model_integer(result.cod, 0))
          assignment[v.vkey] = mk_lam_raw("x", ty.dom, row)
    begin
      if omega_witness?(goal, extra, assignment, capacity)
        return true
      if guards.empty?() || goal.hyps.any?(-> (h) h[1].tag == :var && h[1].ty == TY_BOOL_SINGLETON)
        return false
      guards.each -> (key) assignment[key] = @k.false_tm
      omega_witness?(goal, extra, assignment, capacity)
    rescue unsupported
      false

  -> omega_witness?(goal, extra, assignment, capacity)
    # A 32-group sum can contain four binary calls per group, each with
    # two conditional arguments. Share one budget across the sequent.
    budget = [12 * capacity, 1, false]
    evaluator = KEval.new(@k)
    if goal.concl.op != OP_FALSE && !omega_value?(goal.concl, OP_FALSE, assignment, budget, evaluator)
      return false
    goal.hyps.each -> (h)
      if !omega_value?(h[1], OP_TRUE, assignment, budget, evaluator)
        return false
    if !extra.all?(-> (th) omega_value?(th.concl, OP_TRUE, assignment, budget, evaluator))
      return false
    if @omega_mode
      @omega_candidate = assignment
    true

  # A search branch can have a different goal and extra assumptions.
  # Only report assignments checked again against the original sequent.
  -> arithmetic_feedback(goal, hints, candidate)
    if !comparison?(goal.concl) && binop_opcode(goal.concl) != OP_OR
      return nil
    if candidate == nil
      edge = goal.concl.b
      if edge.tag != :lit
        return nil
      candidate = {}
      goal.fixes.each -> (entry)
        if ty_eq(entry[1].ty, edge.ty)
          candidate[entry[1].vkey] = edge
    checked_assignment(goal, hints, candidate)

  # Each propositional solver can suggest a valuation. Only a checked
  # counterexample for the original goal can stop the other tactics.
  -> try_propositions(goal, hints, solver, limit = 32)
    proof = solver.prove(goal, hints)
    if proof == nil && solver.assignment != nil
      note = checked_assignment(goal, hints, solver.assignment, limit)
      if note != nil
        fail("auto failed\n" + note)
    proof

  -> checked_assignment(goal, hints, candidate, limit = 16)
    if goal.fixes.empty?() || goal.fixes.size > limit
      return nil
    begin
      values = []
      goal.fixes.each -> (entry)
        v = candidate[entry[1].vkey]
        if v == nil || !ty_eq(type_of(v), entry[1].ty)
          return nil
        values.push(entry[0] + " = " + tm_show(v))
      # Lookahead can resolve an entire Boolean expression in a premise.
      # Replay still checks every node. Allow twelve more per premise
      # on wide propositional problems, with a total cap of 3,072.
      capacity = 128
      facts = goal.hyps.size + hints.size
      if facts > PROP_TABLE_FACTS && facts <= PROP_WITNESS_FACTS && goal.fixes.all?(-> (e) e[1].ty == TY_BOOL_SINGLETON)
        capacity += facts
      if omega_witness?(goal, hints, candidate, capacity)
        return "  checked counterexample: " + values.join(", ")
    rescue _unsupported
      0
    nil

  -> omega_value?(term, expected, assignment, budget, evaluator)
    if !small_model_formula?(term, budget, assignment)
      return false
    ground = tm_subst(term, assignment)
    ground.cl && tm_closed_bound?(ground) && evaluator.ev(ground, nil).op == expected

  # Propose an integral endpoint for x, x + d, x * k or x / k. The quotient
  # formulas suggest a value for positive k. Callers always check the
  # original comparisons, including any sign and truncation effects.
  -> integer_endpoint(cmp, v)
    lower = tm_free_in?(v, cmp[2])
    lhs = lower ? cmp[2] : cmp[1]
    rhs = lower ? cmp[1] : cmp[2]
    if tm_free_in?(v, rhs)
      return nil
    shift = nil
    scale = nil
    if !tm_eq(lhs, v)
      # For positive k the quotient q occupies [q*k, (q+1)*k).
      # Equality supplies a lower endpoint, since x need not equal q*k.
      quotient = dest_binop(lhs, "/")
      if quotient != nil && tm_eq(quotient[0], v) && !tm_free_in?(v, quotient[1])
        ops = ty_funs([v.ty, v.ty], v.ty)
        one = mk_lit(1, v.ty)
        if cmp[0] == "="
          lower = true
        elsif (lower && cmp[0] == "<") || (!lower && cmp[0] == "≤")
          rhs = mk_apps(@k.mk_const("+", ops), [rhs, one])
        edge = mk_apps(@k.mk_const("*", ops), [rhs, quotient[1]])
        if lower
          return [:lower, edge]
        return [:upper, mk_apps(@k.mk_const("-", ops), [edge, one])]
      if lhs.tag != :app || lhs.a.tag != :app || (lhs.a.a.op != OP_ADD && lhs.a.a.op != OP_MUL)
        return nil
      if tm_eq(lhs.a.b, v)
        other = lhs.b
      elsif tm_eq(lhs.b, v)
        other = lhs.a.b
      else
        return nil
      if lhs.a.a.op == OP_ADD && tm_eq(other, v)
        scale = mk_lit(2, v.ty)
      elsif tm_free_in?(v, other)
        return nil
      elsif lhs.a.a.op == OP_MUL
        scale = other
      else
        shift = other
    ops = ty_funs([v.ty, v.ty], v.ty)
    one = mk_lit(1, v.ty)
    # For k > 0, k*x < a rounds down from (a-1)/k, while a < k*x
    # rounds up to a/k + 1. A weak lower bound uses ceiling division.
    if cmp[0] == "<" && !lower
      rhs = mk_apps(@k.mk_const("-", ops), [rhs, one])
    if scale != nil
      if lower && cmp[0] == "≤"
        rhs = mk_apps(@k.mk_const("+", ops), [rhs, mk_apps(@k.mk_const("-", ops), [scale, one])])
      rhs = mk_apps(@k.mk_const("/", ops), [rhs, scale])
    if cmp[0] == "<" && lower
      rhs = mk_apps(@k.mk_const("+", ops), [rhs, one])
    if shift != nil
      rhs = mk_apps(@k.mk_const("-", ops), [rhs, shift])
    [cmp[0] == "=" ? :fixed : (lower ? :lower : :upper), rhs]

  # Sparse higher powers can make both product saturation and a full
  # sampling grid expensive. Try the all-ones point, the origin and unit
  # vectors. A hit must evaluate every premise and hint to true at the
  # very same assignment that makes the original conclusion false.
  -> power_counterexample?(goal, hints)
    c = goal.concl
    if (c.search_ops & TERM_POWER) == 0 || goal.hyps.size + hints.size > 8
      return false
    op = binop_opcode(c)
    if op != OP_LT && op != OP_LE
      return false
    fuel = [96, 1, false, 8]
    tests = [c] + (goal.hyps.map -> (h) h[1]) + (hints.map -> (th) th.concl)
    vars = []
    seen = {}
    tests.each -> (t)
      if !small_model_term?(t, fuel) || fuel[2]
        return false
      tm_frees_into(t, vars, seen)
    if vars.size < 2 || vars.size > 5
      return false
    begin
      terms = tests.map -> (t) bind_model_term(t, vars, vars.size)
      zeros = vars.map -> (v) model_integer(v.ty, 0)
      ones = vars.map -> (v) model_integer(v.ty, 1)
      evaluator = KEval.new(@k)
      point = -2
      while point < vars.size
        env = nil
        vars.each_with_index -> (_v, i)
          env = KEnv.new(point == -2 || point == i ? ones[i] : zeros[i], env)
        i = 0
        while i < terms.size && evaluator.ev(terms[i], env).op == (i == 0 ? OP_FALSE : OP_TRUE)
          i += 1
        if i == terms.size
          return true
        point += 1
    rescue unsupported
      return false
    false

  # A singular linear system often has a counterexample supported on
  # one or two coordinates. Set the requested coordinate to one, vary
  # the variables in simple separation guards, then turn on at most
  # one other coordinate. Verify every premise under the same assignment.
  -> sparse_equation_counterexample(goal,hints)
    c = goal.concl
    if binop_opcode(c) != OP_EQ || c.a.b.tag != :var || !numeric_type?(c.a.b.ty) ||
        (c.b.tag != :var && c.b.tag != :lit) || goal.hyps.empty?() || goal.hyps.size + hints.size > 12
      return false
    ty = c.a.b.ty
    zero = model_integer(ty,0)
    one = model_integer(ty,1)
    if c.b.tag == :lit && !tm_eq(c.b,zero)
      return false
    vars = []
    seen = {}
    tm_frees_into(c,vars,seen)
    fixed = vars.size
    tests = [[bind_model_term(c,vars,fixed),fixed,OP_FALSE]]
    rows = []
    fuel = [256,1,false,4]
    facts = goal.hyps.map(-> (h) h[1]) + hints.map(-> (th) th.concl)
    facts.each -> (t)
      if !small_model_term?(t,fuel) || fuel[2]
        return false
      if binop_opcode(t) == OP_EQ
        rows.push(t)
      elsif t.tag == :app && t.a.op == OP_NOT && binop_opcode(t.b) == OP_EQ
        tm_frees_into(t,vars,seen)
        if vars.size > fixed+4
          return false
        tests.push([bind_model_term(t,vars,vars.size),vars.size,OP_TRUE])
      else
        return false
    guarded = vars.size
    rows.each -> (row)
      tm_frees_into(row,vars,seen)
      if vars.size > 24
        return false
      tests.push([bind_model_term(row,vars,vars.size),vars.size,OP_TRUE])
    if rows.empty?() || vars.size < 4 || !vars.all?(-> (v) ty_eq(v.ty,ty))
      return false
    grid = Array.new(vars.size,[zero])
    grid[0] = [one]
    i = fixed
    while i < guarded
      grid[i] = [zero,one]
      i += 1
    begin
      evaluator = KEval.new(@k)
      probes = 216 / (1 << (guarded-fixed))
      if numeric_model?(tests,vars,nil,nil,0,0,evaluator,grid)
        return true
      i = guarded
      while i < vars.size && probes > 1
        grid[i] = [one]
        if numeric_model?(tests,vars,nil,nil,0,0,evaluator,grid)
          return true
        grid[i] = [zero]
        i += 1
        probes -= 1
    rescue unsupported
      return false
    false

  # Limit the grid to 216 assignments. A miss leaves the search budget intact.
  # A hit requires every hypothesis and hint to hold at the same point
  # where the kernel evaluator reduces the conclusion to false.
  -> auto_numeric_counterexample(goal, hints)
    if goal.fixes.size > 7 && sparse_equation_counterexample(goal,hints)
      return true
    # Remaining nodes, largest small literal, and need for a finite grid.
    fuel = [48, 1, false]
    if goal.hyps.size + hints.size > 8
      return false
    target_term = goal.concl
    types = nil
    if target_term.tv && binop_opcode(target_term) == OP_EQ
      # A countermodel at one concrete result type suffices for a
      # polymorphic identity. Instantiate every premise at the same type.
      ty = type_of(target_term.a.b)
      if ty.tag == :v
        types = {ty.name => TY_NAT_SINGLETON}
        target_term = tm_inst_types(target_term, types)
    if !small_model_formula?(target_term, fuel)
      return false
    vars = []
    seen = {}
    tests = []
    anchors = Array.new(3)
    premises = goal.hyps.map(-> (h) h[1]) + hints.map(-> (th) th.concl)
    if types != nil
      premises = premises.map -> (term) tm_inst_types(term, types)
    # Give constant bounds priority over constraints between variables.
    if premises.size > 1
      premises = premises.sort_by -> (p)
        p.tag == :app && p.a.tag == :app && (p.a.b.cl || p.b.cl) ? 0 : 1
    (premises + [target_term]).each -> (t)
      target = tests.size == premises.size
      if !target && !small_model_formula?(t, fuel)
        return false
      negated = t.tag == :app && t.a.op == OP_NOT
      cmp = dest_cmp_rel(negated ? t.b : t)
      # Bind dependencies first, so an endpoint like a = k*b can use
      # the actual values chosen for k and b.
      if cmp != nil && cmp[1].tag == :var
        tm_frees_into(cmp[2], vars, seen)
      tm_frees_into(t, vars, seen)
      if vars.size > 7
        return false
      if !fuel[2] && vars.size > 0 && vars.size <= 3
        if cmp != nil
          model_bound(anchors, vars, cmp, target != negated)
        elsif (target && binop_opcode(t) == OP_OR) || (!target && binop_opcode(t) == OP_AND)
          model_endpoints(anchors, vars, t, target)
      # Bind once. The most recently assigned variable is at index zero
      # in the evaluator's environment when we test this comparison.
      body = bind_model_term(t, vars, vars.size)
      expected = target ? OP_FALSE : OP_TRUE
      tests.push([body, vars.size, expected])
    begin
      grid = nil
      if fuel[2] || vars.any?(-> (v) v.ty == TY_BOOL_SINGLETON)
        grid = model_grid(vars, fuel[1])
        if grid == nil
          return false
      numeric_model?(tests, vars, anchors, nil, 0, 0, KEval.new(@k), grid)
    rescue e
      false

  # Test constants and simple functions that separate two index values.
  # Every candidate is a total lambda, evaluated by KEval in the same
  # environment as the scalars. In particular equal arguments stay equal.
  -> model_grid(vars, edge)
    # Reserve the original separating functions before spending spare slots
    # on a negative constant. Count the product before allocating lambdas.
    size = 1
    vars.each -> (v)
      size *= v.ty.fun? ? (v.ty.cod.fun? ? 6 : 4) : 2
      if size > 216
        return nil
    grid = []
    vars.each -> (v)
      ty = v.ty
      if ty == TY_BOOL_SINGLETON
        grid.push([@k.false_tm, @k.truth_tm])
        next
      if !ty.fun?
        grid.push([model_integer(ty, 0), model_integer(ty, 1)])
        next
      args = [mk_var("i", ty.dom)]
      ty = ty.cod
      if ty.fun?
        args.push(mk_var("j", ty.dom))
        ty = ty.cod
      zero = model_integer(ty, 0)
      high = model_integer(ty, edge + 1)
      ite = @k.mk_const("ite", ty_funs([ty_bool, ty, ty], ty))
      samples = [mk_lams(args, zero)]
      args.each -> (x)
        test = @k.eq_tm(x, model_integer(x.ty, 0))
        samples.push(mk_lams(args, mk_apps(ite, [test, zero, high])))
        samples.push(mk_lams(args, mk_apps(ite, [test, high, zero])))
      samples.push(mk_lams(args, model_integer(ty, edge)))
      if ty != TY_NAT_SINGLETON && size + size / samples.size <= 216
        size += size / samples.size
        samples.push(mk_lams(args, model_integer(ty, -1)))
      grid.push(samples)
    grid

  -> bind_model_term(t, vars, n)
    i = n - 1
    while i >= 0
      t = tm_abstract(t, vars[i], n - 1 - i)
      i -= 1
    t

  # All arms of a refuted disjunction must be false simultaneously.
  # Their endpoints are only candidate values. The original formula
  # remains one test, evaluated under a single assignment.
  -> model_endpoints(anchors, vars, t, reverse)
    if binop_opcode(t) == (reverse ? OP_OR : OP_AND)
      model_endpoints(anchors, vars, t.a.b, reverse)
      model_endpoints(anchors, vars, t.b, reverse)
    elsif t.tag == :app && t.a.op == OP_NOT
      model_endpoints(anchors, vars, t.b, !reverse)
    elsif comparison?(t)
      model_bound(anchors, vars, dest_cmp_rel(t), reverse)

  # A negated comparison (or the conclusion we want to falsify) gives
  # the opposite bound.
  -> model_bound(anchors, vars, cmp, reverse)
    unequal = reverse && cmp[0] == "="
    if reverse && !unequal
      cmp = [cmp[0] == "<" ? "≤" : "<", cmp[2], cmp[1]]
    i = vars.size - 1
    # Other premises may have introduced unrelated variables between the
    # two ends of an interval. Use the last variable in this comparison.
    while i >= 0 && !tm_free_in?(vars[i], cmp[1]) && !tm_free_in?(vars[i], cmp[2])
      i -= 1
    if i < 0
      return
    v = vars[i]
    if v.ty == TY_NAT_SINGLETON || v.ty == TY_INT_SINGLETON
      # The first bound need not be the tight one. Keep the endpoints of
      # later constraints, especially the negated conclusion. For a
      # disequality either strict side may be feasible.
      sides = unequal ? [["<", cmp[1], cmp[2]], ["<", cmp[2], cmp[1]]] : [cmp]
      sides.each -> (side)
        endpoint = integer_endpoint(side, v)
        if endpoint != nil
          if anchors[i] == nil
            anchors[i] = []
          anchors[i].push(bind_model_term(endpoint[1], vars, i))
      return
    if unequal
      return
    lower = tm_eq(cmp[2], v)
    if !lower && !tm_eq(cmp[1], v)
      return
    rhs = lower ? cmp[1] : cmp[2]
    if tm_free_in?(v, rhs)
      return
    if anchors[i] == nil
      anchors[i] = []
    kind = cmp[0] == "=" ? :fixed : (lower ? :lower : :upper)
    anchors[i].push([kind, bind_model_term(rhs, vars, i)])

  # Rational samples work for both fields. Between two strict bounds the
  # midpoint is interior even when the gap is smaller than any fixed step.
  -> field_model_samples(bounds, env, evaluator)
    lo = nil
    hi = nil
    bounds.each -> (bound)
      point = evaluator.ev(bound[1], env).val
      if bound[0] == :fixed
        return [point]
      if bound[0] == :lower
        if lo == nil || q_cmp(point, lo) > 0
          lo = point
      elsif hi == nil || q_cmp(point, hi) < 0
        hi = point
    if lo != nil && hi != nil
      if q_cmp(lo, hi) >= 0
        return [lo]
      return [lo, hi, q_mul(q_add(lo, hi), [1, 2])]
    edge = lo == nil ? hi : lo
    step = lo == nil ? Q_NEG_ONE : Q_ONE
    samples = [edge, q_add(edge, step), q_add(edge, [step[0], 2])]
    # For a one-sided bound such as x < 1/17 also try the interval
    # toward zero. The other side may be implicit in a cast or product.
    q_zero?(edge) ? samples : samples + [Q_ZERO, q_mul(edge, [1, 2]), step]

  # Variables appear in premise order. Test each premise as soon as its
  # last variable has a value, pruning the rest of that branch on a miss.
  -> numeric_model?(tests, vars, anchors, env, i, at, evaluator, grid)
    while at < tests.size && tests[at][1] == i
      if evaluator.ev(tests[at][0], env).op != tests[at][2]
        return false
      at += 1
    if at == tests.size
      # Keep the successful environment only. The tactic boundary rechecks
      # it against the original sequent before displaying a counterexample.
      candidate = {}
      while i > 0
        i -= 1
        candidate[vars[i].vkey] = env.v
        env = env.up
      @numeric_candidate = candidate
      return true
    v = vars[i]
    field = v.ty == TY_RAT_SINGLETON || v.ty == TY_REAL_SINGLETON
    # Above three scalar variables restrict samples to the unit cube.
    if grid != nil
      samples = grid[i]
    elsif vars.size > 3
      samples = field ? [Q_ZERO, Q_ONE] : [0, 1]
    elsif field
      if anchors[i] != nil
        samples = field_model_samples(anchors[i], env, evaluator)
      else
        samples = vars.size == 3 ? [Q_ZERO, Q_ONE, Q_NEG_ONE] : [Q_ZERO, Q_ONE, Q_NEG_ONE, [1, 2], [-1, 2]]
    else
      samples = v.ty == TY_NAT_SINGLETON ? [0, 1, 2] : [0, 1, -1, 2, -2]
      if anchors[i] != nil
        # Later endpoints take priority. Preserve the six-sample ceiling
        # per variable, hence at most 6^3 complete scalar assignments.
        anchors[i].each -> (anchor)
          point = evaluator.ev(anchor, env)
          if point.tag == :lit && !samples.include?(point.val)
            if samples.size == 6
              samples.pop
            samples.unshift(point.val)
    samples.each -> (n)
      child = KEnv.new(grid == nil ? mk_lit(n, v.ty) : n, env)
      if numeric_model?(tests, vars, anchors, child, i + 1, at, evaluator, grid)
        return true
    false

  -> model_has_quantifier?(goal, hints)
    goal.hyps.any?(-> (h) model_quantified?(h[1])) || hints.any?(-> (th) model_quantified?(th.concl))

  # Quantified bounds can generate a Cartesian product of instances. Before
  # saturating, try the origin and signed coordinate unit vectors. An assignment
  # prunes this forward search only when it satisfies every supplied fact and
  # falsifies the goal. Universal premises need symbolic justification.
  -> model_quantified?(t)
    dest_unop_op(t, OP_ALL) != nil || (binop_opcode(t) == OP_IMP && dest_unop_op(t.b, OP_ALL) != nil)

  -> auto_arithmetic_counterexample(goal, facts, probe = false)
    if facts.size == 0 || facts.size > 12 || goal.fixes.size > 8 || !comparison?(goal.concl)
      return false
    if !facts.any?(-> (th) model_quantified?(th.concl))
      return false
    nodes = [1024]
    if !auto_small_term?(goal.concl, nodes) || !facts.all?(-> (th) auto_small_term?(th.concl, nodes))
      return false
    vars = []
    goal.fixes.each -> (entry)
      vars.push(entry[1]) if numeric_type?(entry[1].ty)
    assignment = {}
    vars.each -> (v) assignment[v.vkey] = model_integer(v.ty, 0)
    begin
      if model_witness?(goal, facts, assignment)
        return true
      vars.each -> (v)
        values = v.ty.name == "nat" ? [1] : [1, -1]
        values.each -> (n)
          assignment[v.vkey] = model_integer(v.ty, n)
          if model_witness?(goal, facts, assignment)
            return true
        assignment[v.vkey] = model_integer(v.ty, 0)
      # Quotient guards may be vacuous at the origin. Try nonzero
      # denominators and perturb one coordinate at a time.
      if probe && (goal.concl.search_ops & TERM_DIVMOD) != 0
        vars.each -> (v) assignment[v.vkey] = model_integer(v.ty, 1)
        if model_witness?(goal, facts, assignment, true)
          return true
        vars.each -> (v)
          assignment[v.vkey] = model_integer(v.ty, 2)
          if model_witness?(goal, facts, assignment, true)
            return true
          assignment[v.vkey] = model_integer(v.ty, 1)
    rescue e
      return false
    false

  -> model_witness?(goal, facts, assignment, squares = false)
    fuel = [96, squares]
    model_truth(goal.concl, assignment, fuel) == false && facts.all?(-> (th) model_truth(th.concl, assignment, fuel) == true)

  -> model_integer(ty, n)
    mk_lit(ty.name == "nat" || ty.name == "int" ? n : [n, 1], ty)

  -> model_truth(term, assignment, fuel)
    fuel[0] -= 1
    if fuel[0] < 0
      return nil
    # Try the all-false assignment for propositional variables. This
    # falsifies a supplied guard too, so it cannot justify ignoring one.
    if term.tag == :var && term.ty == TY_BOOL_SINGLETON
      return false
    guard = dest_binop(term, "⇒")
    if guard != nil
      conclusion = model_truth(guard[1], assignment, fuel)
      if conclusion == true
        return true
      premise = model_truth(guard[0], assignment, fuel)
      if premise == false
        return true
      return premise == true ? conclusion : nil
    body = term
    types = []
    binder = dest_unop(body, "∀")
    while binder != nil && binder.tag == :lam && numeric_type?(binder.ty)
      types.push(binder.ty)
      body = binder.b
      binder = dest_unop(body, "∀")
    result = model_comparison(body, assignment)
    if result != nil || types.size == 0 || types.size > 4
      return result
    # Prove a remaining universal polynomial symbolically, with a fresh
    # variable for each binder. Only a closed proof can validate the premise.
    if fuel[1]
      opened = tm_subst(term, assignment)
      avoid = tm_frees(opened)
      types.each -> (_ty)
        pair = dest_lam_fresh(opened.b, avoid)
        avoid.push(pair[0])
        opened = pair[1]
      proved = square_certificate(Goal.new([], [], opened), [])
      if proved != nil && proved.hyps.empty?() && proved.tags == ["oracle:arith"]
        return true
    # One exact false instance refutes a universal. Finite successes leave it
    # unknown.
    unit = -1
    while unit < types.size
      instance = body
      i = types.size - 1
      while i >= 0
        instance = tm_instantiate(instance, model_integer(types[i], i == unit ? 1 : 0), types.size - 1 - i)
        i -= 1
      if model_comparison(instance, assignment) == false
        return false
      unit += 1
    nil

  -> model_comparison(term, assignment)
    cmp = dest_cmp_rel(term)
    if cmp == nil || !numeric_type?(type_of(cmp[1]))
      return nil
    kind = type_of(cmp[1]).name
    if (term.search_ops & TERM_DIVMOD) != 0 && tm_closed_bound?(term) && small_model_term?(term, [48, 1, false])
      ground = tm_subst(term, assignment)
      if ground.cl
        decided = @k.compute(ground).concl.b
        if decided.op == OP_TRUE || decided.op == OP_FALSE
          return decided.op == OP_TRUE
    nodes = [128]
    recurrence_ring_cost(cmp[1], kind, nodes)
    recurrence_ring_cost(cmp[2], kind, nodes)
    ctx = RingCtx.new("rat")
    left = ring_norm(tm_subst(cmp[1], assignment), kind, ctx)
    right = ring_norm(tm_subst(cmp[2], assignment), kind, ctx)
    diff = poly_add(right, poly_scale(left, Q_NEG_ONE))
    if diff.size > 0 && (diff.size != 1 || diff[0] == nil)
      return nil
    sign = diff.size == 0 ? 0 : diff[0][0]
    case cmp[0]
    when "<"
      sign > 0
    when "≤"
      sign >= 0
    else
      sign == 0

  # Read n = m*q + r under an existential. Only q may refer to the binder.
  -> quotient_pattern(ex)
    if ex.ty != TY_NAT_SINGLETON && ex.ty != TY_INT_SINGLETON
      return nil
    sides = dest_binop(ex.b, "=")
    if sides == nil
      return nil
    reversed = !tm_closed_bound?(sides[0])
    n = reversed ? sides[1] : sides[0]
    body = reversed ? sides[0] : sides[1]
    remainder = mk_lit(0, ex.ty)
    sum = dest_binop(body, "+")
    if sum != nil
      offset_first = tm_closed_bound?(sum[0])
      remainder = offset_first ? sum[0] : sum[1]
      body = offset_first ? sum[1] : sum[0]
    product = dest_binop(body, "*")
    if product == nil
      return nil
    witness_first = product[0].tag == :bnd
    witness = witness_first ? product[0] : product[1]
    modulus = witness_first ? product[1] : product[0]
    if witness.tag != :bnd || witness.idx != 0 || !tm_closed_bound?(n) || !tm_closed_bound?(modulus) || !tm_closed_bound?(remainder)
      return nil
    [n, modulus, remainder]

  # Only discovery's detached auto probe requests a trace. Record terms,
  # never proof authority. Search can backtrack, so the caller must match
  # the exact conclusion and replay each use in the original scope.
  -> auto_exists_intro(target, value, proof)
    th = @k.exists_intro(target, value, proof)
    if @auto_witnesses != nil && @auto_witnesses.size < 32
      @auto_witnesses.push([target, value])
    th

  -> auto_quotient_witness(goal, ex, facts, terms, budget)
    pattern = quotient_pattern(ex)
    if pattern == nil || budget[0] <= 0
      return nil
    division = auto_loaded_rule("div_add_mod." + ex.ty.name)
    if division == nil
      return nil
    begin
      operators = ty_funs([ex.ty, ex.ty], ex.ty)
      n = pattern[0]
      modulus = pattern[1]
      rem = mk_apps(@k.mk_const("%", operators), [n, modulus])
      required = @k.eq_tm(rem, pattern[2])
      budget[0] -= 1
      # The enclosing search already saturated the facts. A shallow residue
      # check leaves other witnesses available if n/m does not fit.
      residue = auto_search(goal.with_concl(required), facts + [], terms, [], 0, [1])
      if residue == nil
        return nil
      quotient = mk_apps(@k.mk_const("/", operators), [n, modulus])
      body = tm_instantiate(ex.b, quotient, 0)
      division = @k.spec(modulus, @k.spec(n, division))
      proof = auto_arithmetic_proof(goal.with_concl(body), [division, residue], [1])
      proof == nil ? nil : auto_exists_intro(goal.concl, quotient, proof)
    rescue e
      nil

  -> auto_search_root(goal, facts, terms, arithmetic = false)
    # Every round retries the guards it could not prove. A function from ℕ to ℕ
    # has many, since each of its values can also be an index.
    proof = auto_search(goal, facts, terms, [], 3, [24], arithmetic ? [32] : nil)
    target = dest_unop(goal.concl, "∃")
    if proof != nil || target == nil || target.tag != :lam
      return proof
    # After ordinary witness search, the root facts include proved instances
    # of hints. Open one existential and try its witness directly in the goal.
    budget = [12]
    solver = arithmetic ? [12] : nil
    facts.each -> (th)
      source = dest_unop(th.concl, "∃")
      if source != nil && source.tag == :lam && ty_eq(source.ty, target.ty) && budget[0] > 0
        budget[0] -= 1
        witness = auto_fresh(goal, facts, terms, source.ty)
        given = tm_instantiate(source.b, witness, 0)
        required = tm_instantiate(target.b, witness, 0)
        body = auto_search(goal.with_concl(required), facts + [@k.assume(given)], [witness] + terms, [th.concl], 2, budget, solver)
        if body != nil
          return @k.choose(witness, th, @k.exists_intro(goal.concl, witness, body))
    auto_interval_witness(goal, target, facts)

  # Publish a checked equality to the current branch when the last
  # bound arrives. No search through unrelated pairs of logical facts.
  -> auto_opposite_bounds(th, facts, stop)
    a = th.concl.a.b
    b = th.concl.b
    if tm_eq(a, b) || !numeric_type?(type_of(a))
      return
    j = 0
    while j < stop
      other = facts[j]
      if binop_opcode(other.concl) == OP_LE && tm_eq(a, other.concl.b) && tm_eq(b, other.concl.a.b)
        anti = @session.lemma_at("le_antisymm", type_of(a))
        if anti != nil
          auto_add_fact(facts, @k.mp(@k.mp(@k.spec(b, @k.spec(a, anti)), th), other))
        return
      j += 1

  -> auto_search(goal, facts, terms, used, depth, budget, arithmetic = nil)
    if auto_arithmetic_counterexample(goal, facts)
      return nil
    # Guard goals introduce their binders before spending arithmetic fuel on
    # unrelated instances of the surrounding range hypotheses.
    if arithmetic != nil
      proof = auto_introduce_search(goal, facts, terms, used, depth, budget, arithmetic)
      if proof != nil
        return proof
    residue = literal_residue(goal.concl)
    focused = u32[0]
    rest = u32[0]
    implications = []
    negations = []
    exclusions = []
    i = 0
    while true
      while i < facts.size
        th = facts[i]
        if tm_eq(th.concl, goal.concl)
          return th
        if residue != nil
          equation = residue_from_fact(residue[0], literal_residue(th.concl), th, residue[1])
          proof = finish_residue(residue, equation)
          if proof != nil
            return proof
        fitted = try_square_fit(th, goal.concl)
        if fitted != nil
          return fitted
        if is_const?(th.concl, "⊥")
          return @k.false_elim(th, goal.concl)
        if dest_binop(th.concl, "∧") != nil
          auto_add_fact(facts, @k.conj1(th))
          auto_add_fact(facts, @k.conj2(th))
        bounds = auto_abs_bounds(th)
        if bounds != nil
          auto_add_fact(facts, bounds)
        if arithmetic != nil
          auto_minmax_facts(th.concl, facts)
        quant = dest_unop(th.concl, "∀")
        if quant != nil && quant.tag == :lam
          auto_specialize_fact(th, quant, terms, facts)
        imp = dest_binop(th.concl, "⇒")
        neg = dest_unop(th.concl, "¬")
        if binop_opcode(th.concl) == OP_LE
          auto_opposite_bounds(th, facts, i)
        if arithmetic != nil && imp != nil
          c = imp[1]
          if comparison?(c) && c.a.b.tag == :app && terms.any?(-> (t) tm_eq(t, c.a.b))
            focused.push(i)
          else
            rest.push(i)
        implications.push(imp)
        negations.push(neg)
        if neg != nil && dest_unop(neg, "∃") != nil
          exclusions.push(th)
        # Check both directions because either premise may have arrived last.
        j = 0
        while j <= i
          other = facts[j]
          if imp != nil && tm_eq(imp[0], other.concl)
            auto_add_fact(facts, @k.mp(th, other))
          imp2 = implications[j]
          if imp2 != nil && tm_eq(imp2[0], th.concl)
            auto_add_fact(facts, @k.mp(other, th))
          if neg != nil && tm_eq(neg, other.concl)
            return @k.false_elim(@k.not_elim(th, other), goal.concl)
          neg2 = negations[j]
          if neg2 != nil && tm_eq(neg2, th.concl)
            return @k.false_elim(@k.not_elim(other, th), goal.concl)
          j += 1
        i += 1
      changed = auto_equal_mp(facts)
      if arithmetic != nil
        proof = auto_arithmetic_proof(goal, facts, arithmetic)
        if proof != nil
          return proof
        # Inner calls supply bounds for outer calls. Prefer guards on
        # applications already present, before trying speculative equalities
        # or instances created solely by specialization.
        attempted = []
        pos = 0
        while pos < focused.size + rest.size
          if changed && !focused.empty?() && pos == focused.size
            break
          idx = pos < focused.size ? focused[focused.size - 1 - pos] : rest[pos - focused.size]
          pos += 1
          rule = facts[idx]
          implication = implications[idx]
          if !facts.any?(->(th) tm_eq(th.concl, implication[1]))
            guard = nil
            facts.each -> (known)
              if tm_eq(known.concl, implication[0])
                guard = known
            if guard == nil && !attempted.any?(->(term) tm_eq(term, implication[0]))
              attempted.push(implication[0])
              guard = auto_arithmetic_proof(goal.with_concl(implication[0]), facts, arithmetic)
              # Induction hypotheses often require a bounded universal premise.
              # Prove it in a detached search, sharing fuel and cycle detection.
              structured = dest_unop(implication[0], "∀") != nil || dest_binop(implication[0], "⇒") != nil || dest_binop(implication[0], "∧") != nil
              if guard == nil && structured && depth > 0 && budget[0] > 0 && !used.any?(-> (old) tm_eq(old, rule.concl))
                budget[0] -= 1
                guard = auto_search(goal.with_concl(implication[0]), facts + [], terms, used + [rule.concl], depth - 1, budget, arithmetic)
            if guard != nil
              auto_add_fact(facts, guard)
              if auto_add_fact(facts, @k.mp(rule, guard))
                changed = true
        if !changed && auto_arithmetic_congruence(terms, facts, arithmetic)
          changed = true
      if !changed
        break
    proof = auto_residue_facts(goal.concl, residue, facts)
    if proof != nil
      return proof
    graph = auto_equality_graph(facts)
    # A negated conjunction contradicts its two known components.
    ni = 0
    while ni < facts.size
      neg_th = facts[ni]
      neg = dest_unop(neg_th.concl, "¬")
      pair = nil
      if neg != nil
        pair = dest_binop(neg, "∧")
      if pair != nil
        left = nil
        right = nil
        facts.each -> (candidate)
          if left == nil
            eq = auto_equal(candidate.concl, pair[0], facts, 16, graph)
            if eq != nil
              left = @k.eq_mp(eq, candidate)
          if right == nil
            eq = auto_equal(candidate.concl, pair[1], facts, 16, graph)
            if eq != nil
              right = @k.eq_mp(eq, candidate)
        if left != nil && right != nil
          return @k.false_elim(@k.not_elim(neg_th, @k.conj(left, right)), goal.concl)
      ni += 1
    target_eq = @k.dest_eq(goal.concl)
    if target_eq != nil
      proof = auto_equal(target_eq[0], target_eq[1], facts, 16, graph)
      if proof != nil
        return proof
    facts.each -> (th)
      proof = auto_equal(th.concl, goal.concl, facts, 16, graph)
      if proof != nil
        return @k.eq_mp(proof, th)
    alternatives = dest_binop(goal.concl, "∨")
    if alternatives != nil
      facts.each -> (th)
        left_eq = auto_equal(th.concl, alternatives[0], facts, 16, graph)
        if left_eq != nil
          return @k.disj1(@k.eq_mp(left_eq, th), alternatives[1])
        right_eq = auto_equal(th.concl, alternatives[1], facts, 16, graph)
        if right_eq != nil
          return @k.disj2(alternatives[0], @k.eq_mp(right_eq, th))
    if depth > 0
      if arithmetic == nil
        proof = auto_introduce_search(goal, facts, terms, used, depth, budget, arithmetic)
        if proof != nil
          return proof
      negation_goal = dest_unop(goal.concl, "¬")
      if negation_goal != nil && budget[0] > 0
        budget[0] -= 1
        proof = auto_search(goal.with_concl(@k.false_tm), facts + [@k.assume(negation_goal)], terms, used, depth - 1, budget, arithmetic)
        if proof != nil
          return @k.not_intro(negation_goal, proof)
      conjunction = dest_binop(goal.concl, "∧")
      if conjunction != nil && budget[0] > 0
        budget[0] -= 1
        left = auto_search(goal.with_concl(conjunction[0]), facts + [], terms, used, depth - 1, budget, arithmetic)
        if left != nil
          right = auto_search(goal.with_concl(conjunction[1]), facts + [], terms, used, depth - 1, budget, arithmetic)
          if right != nil
            return @k.conj(left, right)
      existential = dest_unop(goal.concl, "∃")
      if existential != nil && existential.tag == :lam
        proof = auto_quotient_witness(goal, existential, facts, terms, budget)
        if proof != nil
          return proof
        ti = 0
        while ti < terms.size && budget[0] > 0
          witness = terms[ti]
          if ty_eq(existential.ty, type_of(witness))
            budget[0] -= 1
            body = tm_instantiate(existential.b, witness, 0)
            proof = auto_search(goal.with_concl(body), facts + [], terms, used, depth - 1, budget, arithmetic)
            if proof != nil
              return auto_exists_intro(goal.concl, witness, proof)
          ti += 1
      # Work backwards from a relevant implication, then prove its premise.
      # Remember attempted implications to stop cycles such as p → q → p.
      ii = 0
      while ii < facts.size && budget[0] > 0
        implication = facts[ii]
        imp = dest_binop(implication.concl, "⇒")
        if imp != nil
          seen = false
          used.each -> (old)
            if tm_eq(old, implication.concl)
              seen = true
          if !seen
            consequent_eq = auto_equal(imp[1], goal.concl, facts, 16, graph)
            if consequent_eq != nil
              budget[0] -= 1
              premise = auto_search(goal.with_concl(imp[0]), facts + [], terms, used + [implication.concl], depth - 1, budget, arithmetic)
              if premise != nil
                return @k.eq_mp(consequent_eq, @k.mp(implication, premise))
        ii += 1
      fi = 0
      while fi < facts.size && budget[0] > 0
        th = facts[fi]
        ex = dest_unop(th.concl, "∃")
        if ex != nil && ex.tag == :lam
          seen = false
          used.each -> (old)
            if tm_eq(old, th.concl)
              seen = true
          if !seen
            budget[0] -= 1
            witness = auto_fresh(goal, facts, terms, ex.ty)
            body = tm_instantiate(ex.b, witness, 0)
            proof = auto_search(goal, facts + [@k.assume(body)], terms + [witness], used + [th.concl], depth - 1, budget, arithmetic)
            if proof != nil
              return @k.choose(witness, th, proof)
        fi += 1
      facts.each -> (th)
        disj = dest_binop(th.concl, "∨")
        if disj != nil && budget[0] > 0
          seen = false
          used.each -> (old)
            if tm_eq(old, th.concl)
              seen = true
          if !seen
            budget[0] -= 1
            next_used = used + [th.concl]
            left_facts = facts + [@k.assume(disj[0])]
            left = auto_search(goal, left_facts, terms, next_used, depth - 1, budget, arithmetic)
            if left != nil
              right_facts = facts + [@k.assume(disj[1])]
              right = auto_search(goal, right_facts, terms, next_used, depth - 1, budget, arithmetic)
              if right != nil
                return @k.disj_cases(th, left, right)
      # A checked witness contradicts its exclusion for any conclusion.
      exclusions.each -> (th)
        if budget[0] > 0 && !used.any?(-> (old) tm_eq(old, th.concl))
          budget[0] -= 1
          exists = auto_search(goal.with_concl(th.concl.b), facts + [], terms, used + [th.concl], depth - 1, budget, arithmetic)
          if exists != nil
            return @k.false_elim(@k.not_elim(th, exists), goal.concl)
    nil

  # Expose both directions of a quantified/conditional iff, retaining every
  # binder and guard. These are derived implications, not a rewrite oracle.
  -> auto_hint_rules(goal, hint)
    # A scalar comparison cannot turn into an iff by beta reduction.
    # Avoid opening and rebuilding its entire telescope during indexing.
    raw = auto_rule_comparison(hint.concl)
    if raw != nil && numeric_type?(type_of(raw.a.b))
      return [hint]
    th = @d.beta_norm_thm(hint)
    steps = []
    while true
      quant = dest_unop(th.concl, "∀")
      if quant != nil && quant.tag == :lam
        avoid = goal.all_terms + [th.concl] + th.hyps
        v = mk_var(fresh_name("hint", avoid), quant.ty)
        steps.push([:all, v])
        th = @k.spec(v, th)
      else
        implication = dest_binop(th.concl, "⇒")
        if implication == nil
          break
        steps.push([:imp, implication[0]])
        th = @d.undisch(th)
    equality = @k.dest_eq(th.concl)
    if equality == nil || !ty_eq(type_of(equality[0]), ty_bool)
      return [hint]
    forward = @k.disch(equality[0], @k.eq_mp(th, @k.assume(equality[0])))
    backward = @k.disch(equality[1], @k.eq_mp(@k.sym(th), @k.assume(equality[1])))
    i = steps.size - 1
    while i >= 0
      step = steps[i]
      if step[0] == :all
        forward = @k.gen(step[1], forward)
        backward = @k.gen(step[1], backward)
      else
        forward = @k.disch(step[1], forward)
        backward = @k.disch(step[1], backward)
      i -= 1
    [hint, forward, backward]

  # Index a small set of loaded arithmetic/analysis rules by the relation and
  # outer operand constructors. Bound variables are wildcard operand heads.
  -> auto_operand_head(t)
    head = spine_head(t)
    if head.tag == :const
      return "c:" + head.name
    if head.tag == :lit
      return "literal"
    "*"

  # Follow only the applied head, retaining each spelling for indexed lookup.
  # This selects candidates; their application still reconstructs a checked proof.
  -> auto_operand_heads(t)
    out = []
    steps = 0
    while steps <= 8
      name = auto_operand_head(t)
      if !out.include?(name)
        out.push(name)
      if application_square?(t) && !out.include?("c:^")
        out.push("c:^")
      square = dest_binop(t, "^")
      if square != nil && square[1].tag == :lit && square[1].val == 2 && ["nat", "int", "rat", "real"].include?(type_of(square[0]).name) && !out.include?("c:*")
        out.push("c:*")
      head = spine_head(t)
      if steps == 8 || head.tag != :const || @k.defs[head.name] == nil
        break
      rule = make_rule(@d, @k.defs[head.name], head.name)
      conv = Simp.new(@d, [rule]).rewrite_top(head, 0)
      if conv == nil
        break
      rhs = dest_binop(conv.concl, "=")[1]
      t = @d.beta_norm_term(mk_apps(rhs, strip_app(t)[1]))
      steps += 1
    out

