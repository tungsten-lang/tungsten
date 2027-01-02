-> check_discovery_script(session, text)
  parse_program(text).each -> (cmd)
    session.elab.reset_counter
    session.exec(cmd)
    if cmd.kind == :theorem
      proof = session.theorems[cmd.name]
      if proof == nil || !proof.hyps.empty?() || !proof.concl.cl || auto_registration_error(proof.tags) != nil
        raise "failed to certify " + cmd.name
  text

# Bounded, statement-only search. Probe a tactic on a detached goal so a
# failed alternative can't fill a sibling's proof hole. Only scripts survive
# the search, and the ordinary prover reconstructs the complete theorem.
+ ProofDiscovery
  ro :refinements, :shared_goals, :lemma_refinements

  -> new(@session)
    @nodes = {}
    @refinements = 0
    @shared_goals = 0
    @lemma_refinements = 0

  -> tactic(step)
    if @nodes[step] == nil
      @nodes[step] = TacNode.new(lex_source(step)[0].toks, [], 1)
    @nodes[step]

  -> refine_goal(goal, step, witnesses = nil)
    p = Prover.new(@session)
    p.auto_witnesses = witnesses
    root = GoalRef.new(goal, nil, 0)
    p.goals = [root]
    begin
      p.run_node(tactic(step))
    rescue _e
      return nil
    if p.goals.empty?() && (root.thm == nil || auto_registration_error(root.thm.tags) != nil)
      return nil
    p.goals.map -> (g) g.goal

  -> same_goal?(a, b)
    if a.hyps.size != b.hyps.size || a.fixes.size != b.fixes.size || !tm_eq(a.concl, b.concl)
      return false
    i = 0
    while i < a.hyps.size
      if a.hyps[i][0] != b.hyps[i][0] || !tm_eq(a.hyps[i][1], b.hyps[i][1])
        return false
      i += 1
    i = 0
    while i < a.fixes.size
      if a.fixes[i][0] != b.fixes[i][0] || !tm_eq(a.fixes[i][1], b.fixes[i][1])
        return false
      i += 1
    true

  # For ∃ y, R inputs y, infer an expression for y from checked rules
  # R a A → R b B → R (op a b) (combine A B). Recurse only on inputs
  # fixed by matching. Nothing inferred here is accepted as a proof.
  -> relation_value(goal, prefix, path)
    if @values <= 0 || path.size >= 10 || path.any?(-> (p) tm_eq(p, prefix))
      return nil
    @values -= 1
    goal.hyps.each -> (hyp)
      if hyp[1].tag == :app && tm_eq(hyp[1].a, prefix)
        return hyp[1].b
    head = spine_head(prefix)
    if head.tag != :const || head.op != OP_NONE
      return nil
    query = goal.with_concl(mk_app(prefix, mk_var("§out", type_of(prefix).dom)))
    names = @session.selected_premises(query, false, 16, true)
    names.each -> (name)
      th = @session.theorems[name]
      if !tm_eq(spine_head(premise_conclusion(th.concl)), head)
        next
      rule = make_rule(@probe.d, th, name)
      if rule.lhs.tag != :app || !rule.tvs.empty?()
        next
      mt = Matcher.new(rule.pvars, rule.tvs)
      if !mt.m(rule.lhs.a, prefix, 0, true)
        next
      complete = true
      rule.conds.each -> (premise)
        if !complete
          next
        if premise.tag != :app || premise.b.tag != :var || mt.tm.has_key?(premise.b.vkey)
          # A side condition must already follow from this context. Don't
          # generate a vacuous choice term with an unproved existence guard.
          guard = tm_subst(premise, mt.tm)
          complete = goal.hyps.any?(-> (h) tm_eq(h[1], guard))
          if !complete && arithmetic_guard?(guard)
            result = refine_goal(goal.with_concl(guard), "decide")
            complete = result != nil && result.empty?()
          next
        if tm_frees(premise.a).any?(-> (v) !mt.tm.has_key?(v.vkey))
          complete = false
          next
        inputs = @probe.d.beta_eta_term(tm_subst(premise.a, mt.tm))
        val = relation_value(goal, inputs, path + [prefix])
        complete = val != nil && mt.bind(premise.b, val)
      if complete && tm_frees(rule.lhs.b).all?(-> (v) mt.tm.has_key?(v.vkey))
        return @probe.d.beta_eta_term(tm_subst(rule.lhs.b, mt.tm))
    # Expand one defined input at a time, keeping its operands visible
    # for the next rule. In particular, don't normalize finite sums here.
    parts = strip_app(prefix)
    i = 0
    while i < parts[1].size
      arg = parts[1][i]
      app = strip_app(arg)
      if app[0].tag == :const && @session.k.defs.has_key?(app[0].name)
        rhs = @session.k.defs[app[0].name].concl.b
        if !rhs.tv && ty_eq(type_of(rhs), type_of(app[0]))
          parts[1][i] = @probe.d.beta_eta_term(mk_apps(rhs, app[1]))
          expanded = mk_apps(head, parts[1])
          parts[1][i] = arg
          if @probe.auto_small_term?(expanded, [512])
            val = relation_value(goal, expanded, path + [prefix])
            if val != nil
              return val
      i += 1
    nil

  -> arithmetic_guard?(term)
    # A high-degree polynomial evaluated at a closed point can have
    # hundreds of nodes. Scan the whole bounded term.
    if !term.cl || !@probe.auto_small_term?(term, [512])
      return false
    symbols = []
    premise_symbols(term, symbols, [512])
    symbols.empty?()

  -> matches_equation?(name, c)
    rule = make_rule(@probe.d, @session.theorems[name], name)
    mt = Matcher.new(rule.pvars, rule.tvs, true)
    mt.m(rule.lhs, c.a.b, 0, true) && mt.m(rule.rhs, c.b, 0, true)

  # Compare the operation under matching lambdas as well as the head
  # itself. A named definition on either side can hide the other head.
  -> compatible_head?(actual, pattern)
    while actual.tag == :lam && pattern.tag == :lam
      actual = actual.b
      pattern = pattern.b
    a = spine_head(actual)
    p = spine_head(pattern)
    if a.tag != :const || p.tag != :const || a.name == p.name
      return true
    left = @session.k.defs[a.name]
    right = @session.k.defs[p.name]
    (left != nil && tm_contains?(left.concl.b, p)) || (right != nil && tm_contains?(right.concl.b, a))

  # In R inputs output both ends constrain the rule. For example,
  # an additive output cannot use the product rule for a series.
  -> compatible_input?(result, c)
    actual = strip_app(c)[1]
    pattern = strip_app(result)[1]
    if actual.empty?() || pattern.empty?()
      return true
    if !compatible_head?(actual[0], pattern[0])
      return false
    actual.size < 2 || spine_head(c).op != OP_NONE || compatible_head?(actual.last, pattern.last)

  # Many identities share an outer operation (e.g. a power). Count
  # only rewrites with a matching subterm against the branching limit.
  -> rewrite_site?(rule, head, term)
    if term.tag == :lam
      return rewrite_site?(rule, head, term.b)
    if term.tag == :app
      if rewrite_site?(rule, head, term.a) || rewrite_site?(rule, head, term.b)
        return true
    tm_eq(spine_head(term), head) && Matcher.new(rule.pvars, rule.tvs, true).m(rule.lhs, term, 0, true)

  # Ring normalization treats a power with a variable exponent as
  # an atom. Distribute it over a product first, optionally using a
  # local equation for a sum or product of the individual powers.
  -> product_power?(t)
    if t.tag != :app || (t.search_ops & TERM_POWER) == 0
      return false
    if binop_opcode(t) == OP_POW && t.b.tag != :lit && binop_opcode(t.a.b) == OP_MUL
      return true
    product_power?(t.a) || product_power?(t.b)

  -> product_power_steps(goal, steps)
    c = goal.concl
    if !product_power?(c)
      return
    rule = "mul_pow." + type_of(c.b).name
    if @session.theorems[rule] == nil
      return
    steps.push("simp only \[" + rule + "]")
    count = 0
    goal.hyps.each -> (h)
      if binop_opcode(h[1]) == OP_EQ
        lhs = h[1].a.b
        if (lhs.search_ops & TERM_POWER) != 0 && tm_contains?(c, lhs)
          steps.push("simp only \[" + rule + ", " + h[0] + "]")
          count += 1
          if count >= 2
            break

  # fps.initial f n c requires every earlier coefficient to vanish
  # and c to be nonzero. Refuse to jump over an undecidable coefficient.
  -> series_head(goal, f, depth)
    if depth > 6
      return nil
    goal.hyps.each -> (h)
      args = strip_app(h[1])
      if is_const?(args[0], "fps.initial") && args[1].size == 3 && tm_eq(args[1][0], f)
        return [tm_show(args[1][1]), tm_show(args[1][2])]
    if f.cl
      i = 0
      while i < 13
        c = @probe.k.compute(mk_app(f, mk_nat(i))).concl.b
        if c.tag != :lit
          return nil
        if !q_zero?(c.val)
          return [i.to_s, tm_show(c)]
        i += 1
      return nil
    pair = dest_binop(f, "fps.mul")
    if pair == nil
      return nil
    a = series_head(goal, pair[0], depth+1)
    b = series_head(goal, pair[1], depth+1)
    if a == nil || b == nil
      return nil
    ["(" + a[0] + ") + (" + b[0] + ")", "(" + a[1] + ") * (" + b[1] + ")"]

  -> series_witness(goal, outer)
    inner = dest_unop_op(outer.b, OP_EX)
    if inner == nil || inner.tag != :lam || !ty_eq(inner.ty, TY_REAL_SINGLETON)
      return nil
    body = inner.b
    args = strip_app(binop_opcode(body) == OP_AND ? body.a.b : body)
    if !is_const?(args[0], "fps.initial") || args[1].size != 3
      return nil
    f = args[1][0]
    n = args[1][1]
    c = args[1][2]
    if f.mx != 0 || n.tag != :bnd || n.idx != 1 || c.tag != :bnd || c.idx != 0
      return nil
    begin
      result = series_head(goal, f, 0)
      if result != nil
        return "use " + result.join(", ")
    rescue _err
      return nil
    nil

  # Complex ring normalization already simplifies both projections.
  # Unfolding a projected operation separately duplicates that work
  # and exposes the same expensive rewrites on its components.
  -> projected_operation?(name)
    ["complex.re", "complex.im"].all? -> (projection)
      rules = @session.simp_by_head[projection]
      rules != nil && rules.any?(-> (r) r.conds.empty?() && r.lhs.tag == :app && rule_head_const_name(r.lhs.b) == name)

  # Fit the known side of a checked identity, then match in the other
  # direction to recover a missing operation. Its value must be in scope
  # outside every opened binder. Any guards on the rule remain to prove.
  -> missing_operation(goal, ex)
    opened = dest_lam_fresh(ex, goal.all_terms)
    f = opened[0]
    body = opened[1]
    args = []
    while args.size < 6
      binder = dest_unop_op(body, OP_ALL)
      if binder == nil || binder.tag != :lam
        break
      opened = dest_lam_fresh(binder, goal.all_terms + args + [f])
      args.push(opened[0])
      body = opened[1]
    if binop_opcode(body) != OP_EQ || tm_free_in?(f, body.a.b) == tm_free_in?(f, body.b)
      return []
    left = tm_free_in?(f, body.a.b)
    out = []
    @session.selected_premises(goal.with_concl(body), false, 16, true).each -> (name)
      rule = make_rule(@probe.d, @session.theorems[name], name)
      if !rule.is_eq
        next
      m = Matcher.new(rule.pvars, rule.tvs, true)
      if !m.m(left ? rule.rhs : rule.lhs, left ? body.b : body.a.b, 0, true)
        next
      other = tm_inst_types(tm_subst(left ? rule.lhs : rule.rhs, m.tm), m.ty)
      infer = Matcher.new({f.vkey => true}, {})
      if infer.m(left ? body.a.b : body.b, other, 0, true)
        value = infer.tm[f.vkey]
        if value != nil && tm_frees(value).all?(-> (v) goal.fixes.any?(-> (fix) tm_eq(fix[1], v)))
          out.push("use " + tm_show(value))
    out.uniq

  # All children with the same local context can reuse the term index.
  -> bridges(goal)
    if @bridge_goal == nil || !same_goal?(@bridge_goal, goal.with_concl(@bridge_goal.concl))
      @bridge_goal = goal
      @bridges = DiscoveryBridges.new(goal, @probe, @objects)
    @bridges

  # Translations preserve injectivity on naturals. Shift past literal
  # range exclusions, then let the original constraints test the map.
  -> translation_bound(t,f)
    if t.tag == :app
      if binop_opcode(t) == OP_EQ || binop_opcode(t) == OP_LT || binop_opcode(t) == OP_LE
        a = t.a.b
        b = t.b
        if b.tag == :app && tm_eq(b.a,f) && a.tag == :lit
          return a.val
        if a.tag == :app && tm_eq(a.a,f) && b.tag == :lit
          return b.val
        return 0
      left = translation_bound(t.a,f)
      right = translation_bound(t.b,f)
      return left > right ? left : right
    if t.tag == :lam
      return translation_bound(t.b,f)
    0

  -> candidates(goal)
    c = goal.concl
    head = spine_head(c)
    op = head.tag == :const ? head.op : OP_NONE
    if op == OP_EX && c.b.tag == :lam
      if !goal.hyps.empty?()
        choices = bridges(goal).witnesses(c.b)
        if !choices.empty?()
          return choices
      if !c.b.ty.fun?() || c.b.ty.cod.fun?()
        begin
          objects = @objects.propose(goal, c.b)
          if !objects.empty?()
            return objects
        rescue unsupported
          # An unsupported observable still permits other witness routes.
          objects = []
      if c.b.ty.fun?() && !goal.hyps.empty?()
        transport = @objects.transport(goal, c.b)
        if transport != nil
          return [transport]
      if ty_eq(c.b.ty, ty_nat)
        head_step = series_witness(goal, c.b)
        if head_step != nil
          return [head_step]
      if c.b.ty.fun?() && (dest_unop_op(c.b.b, OP_EX) != nil || !c.b.ty.cod.fun?())
        begin
          inverse = InverseWitness.new().propose(c.b)
          if inverse != nil
            return [inverse]
        rescue unsupported
          # Exceeding a composition limit leaves the other routes available.
          inverse = nil
      if c.b.ty.fun?() && c.b.ty.cod.fun?() && dest_unop_op(c.b.b, OP_EX) != nil
        begin
          forms = FormWitness.new().propose(c.b)
          if !forms.empty?()
            return forms
        rescue unsupported
          # A nonlinear invariant need not admit a norm composition.
          forms = []
        begin
          maps = SymmetryWitness.new(@probe).propose(c.b)
          if !maps.empty?()
            return maps
        rescue unsupported
          # Larger or non-polynomial invariants can still use other routes.
          maps = []
      if (dest_unop_op(c.b.b, OP_EX) != nil && !ty_eq(c.b.ty, ty_nat)) ||
          (c.b.ty.fun?() && c.b.ty.cod.fun?() && dest_unop_op(c.b.b, OP_ALL) != nil)
        begin
          factors = SeparatedProduct.new().propose(c.b)
          if !factors.empty?()
            return factors
          proposal = CoordinateWitness.new().synthesize(c.b)
          if proposal != nil && !proposal.empty?()
            return proposal
          if dest_unop_op(c.b.b, OP_EX) != nil
            proposal = NormWitness.new(@probe).synthesize(c.b)
            if proposal != nil
              return [proposal]
        rescue _err
          # Unsupported ring expressions can still match other rules.
          proposal = nil
      if c.b.ty.fun?() && c.b.ty.cod.fun?() && dest_unop_op(c.b.b, OP_EX) == nil
        begin
          exchange = ExchangeWitness.new().propose(c.b)
          if !exchange.empty?()
            return exchange
        rescue unsupported
          # Outside the bounded polynomial model.
          exchange = []
      if c.b.ty.fun?()
        begin
          action = ActionWitness.new().propose(c.b)
          if action != nil
            return [action]
        rescue unsupported
          # Outside the bounded linear observation model.
          action = nil
      if c.b.ty.fun?() || (ty_eq(c.b.ty, ty_nat) && dest_unop_op(c.b.b, OP_EX) != nil)
        synthesis = PolynomialWitness.new(@probe)
        candidate = synthesis.synthesize(c.b)
        @refinements += synthesis.refinements
        if candidate != nil
          return [candidate]
        if c.b.ty.fun?() && c.b.ty.cod.fun?()
          begin
            product = CoordinateWitness.new().from_roots(c.b)
            if product != nil
              return [product]
          rescue unsupported
            # Other existential rules may still apply.
            product = nil
      if c.b.ty.fun?()
        begin
          chart = CoordinateSpan.new().propose(c.b)
          if !chart.empty?()
            return chart
        rescue unsupported
          chart = nil
      if c.b.ty.fun?() || ["real", "rat"].include?(c.b.ty.name)
        begin
          fitted = CoefficientWitness.new(@probe).propose(c.b)
          if !fitted.empty?()
            return fitted
        rescue unsupported
          # Unsupported equations and expansion limits leave auto available.
          fitted = nil
      if c.b.ty.fun?()
        ops = missing_operation(goal, c.b)
        if !ops.empty?()
          return ops
      body = c.b.b
      if body.tag == :app && body.b.tag == :bnd && body.b.idx == 0 && body.a.mx == 0
        val = relation_value(goal, body.a, [])
        if val != nil
          return ["use " + tm_show(val)]
      if c.b.ty.fun?() && c.b.ty.dom == TY_NAT_SINGLETON && c.b.ty.cod == TY_NAT_SINGLETON &&
          quantified_formula?(body) && @probe.auto_small_term?(body,[192])
        pair = dest_lam_fresh(c.b,goal.all_terms)
        bound = translation_bound(pair[1],pair[0])
        shifts = [bound+1,1,0].uniq
        return shifts.map(-> (n) "use fun x => x + " + n.to_s)
    if op == OP_ALL || op == OP_IMP
      return ["intro _"]
    if op == OP_AND
      # A joint rule may let one invariant establish the other.
      steps = ["constructor"]
      if binop_opcode(c.a.b) == OP_EQ && tm_contains?(c.b, c.a.b.a.b)
        @session.selected_premises(goal, false, 8, true).each -> (name)
          rule = make_rule(@probe.d, @session.theorems[name], name)
          if binop_opcode(rule.lhs) == OP_AND && Matcher.new(rule.pvars, rule.tvs).m(rule.lhs, c, 0, true)
            steps.push("apply " + name)
      return steps
    steps = []
    if is_const?(c, "⊥") || head.tag == :var
      steps = bridges(goal).routes(c)
    if op == OP_EQ
      if tm_eq(c.a.b, c.b)
        return ["rfl"]
      steps.push("ring")
      product_power_steps(goal, steps)
      steps = steps + @objects.rewrites(goal)
      local = @objects.local_rewrite(goal)
      if local != nil
        steps.push(local)
    if (op == OP_EQ || op == OP_LT || op == OP_LE) && (c.search_ops & TERM_DIVMOD) != 0
      # For inequalities field_simp must justify the sign of each denominator.
      ty = type_of(c.b)
      if ["real", "rat"].include?(ty.name) && @session.theorems["eq_div_iff." + ty.name] != nil
        steps.push("field_simp")
    if arithmetic_guard?(c) || (c.cl && is_const?(head, "fps.initial"))
      steps.push("decide")
    if op == OP_LT || op == OP_LE || (op == OP_NOT && @probe.comparison?(c.b))
      steps.push("linarith")
    if op == OP_LT && c.a.b.tag == :lit && binop_opcode(c.b) == OP_MUL
      # Core product positivity is a foundational rule and is absent
      # from the index of derived arithmetic facts.
      kind = type_of(c.b).name
      name = "mul_pos." + kind
      th = @session.theorems[name]
      if th != nil && auto_registration_error(th.tags) == nil && q_zero?(ring_lit_q(c.a.b, kind))
        steps.push("apply " + name)
    if @probe.comparison?(c)
      # Cheap alternatives to normalization, e.g. a sign lemma
      # whose only obligations are local assumptions.
      count = 0
      @session.arithmetic_premises(c).each -> (entry)
        name = entry[0]
        if @session.theorems[name] != entry[1]
          next
        rule = make_rule(@probe.d, entry[1], name)
        mt = Matcher.new(rule.pvars, rule.tvs, true)
        if op == OP_EQ
          if !mt.m(rule.lhs, c.a.b, 0, true) || !mt.m(rule.rhs, c.b, 0, true)
            next
        elsif !mt.m(rule.lhs, c, 0, true)
          next
        # Positivity of a product or power can reduce to positivity
        # of its proper subterms, even when the facts are not yet local.
        guarded = rule.conds.all? -> (p)
          need = tm_subst(p, mt.tm)
          goal.hyps.any?(-> (h) tm_eq(h[1], need)) ||
            (op == OP_LT && binop_opcode(need) == OP_LT && tm_eq(c.a.b, need.a.b) &&
              !tm_eq(c.b, need.b) && tm_contains?(c.b, need.b))
        if guarded
          steps.push("apply " + name)
          count += 1
          if count >= 3
            break
    rewrites = []
    names = @session.selected_premises(goal, false, 16, true)
    if head.tag == :const && head.op == OP_NONE && !is_const?(c, "⊥") && !goal.hyps.empty?()
      steps = steps + DiscoveryBridges.new(goal, @probe, @objects).discharge(@session, names)
    names.each -> (name)
      result = premise_conclusion(@session.theorems[name].concl)
      if tm_eq(spine_head(result), head)
        # Don't ask apply to unfold both sides of an unrelated equation
        # (which can include limits or integrals) to test a speculative fit.
        if op == OP_EQ
          if matches_equation?(name, c)
            steps.push("apply " + name)
        elsif compatible_input?(result, c)
          steps.push("apply " + name)
      if binop_opcode(result) == OP_EQ && rewrites.size < 4
        lhs = spine_head(result.a.b)
        if lhs.tag == :const && lhs.op == OP_NONE && tm_contains?(c, lhs) &&
            rewrite_site?(make_rule(@probe.d, @session.theorems[name], name), lhs, c)
          rewrites.push("rw \[" + name + "]")
    steps = steps + rewrites
    # Expose an abbreviation in a predicate's argument before expanding
    # the predicate itself. Limit unfolding along any one path.
    projections = op == OP_EQ && type_of(c.b).name == "complex" && @session.theorems["complex.ext"] != nil
    args = []
    while c.tag == :app
      key = rule_head_const_name(c.b)
      if key != nil && @session.k.defs.has_key?(key) && !args.include?(key)
        args.push(key)
      c = c.a
    args.reverse.each -> (name)
      if @session.eqns_of(name).size <= 1 && !(projections && projected_operation?(name))
        steps.push("unfold " + name)
    if head.tag == :const && @session.k.defs.has_key?(head.name)
      steps.push("unfold " + head.name)
    steps

  # Static tactic costs measure expected work in relative units. Keep
  # recursive cut invention as one bounded, expensive portfolio action.
  -> weight(step, goal)
    if step == "nlinarith"
      return 8
    if step == "field_simp"
      return 9
    if step.starts_with?("simp only ")
      return 5
    if step == "linarith"
      return 4
    if step.starts_with?("unfold ")
      # Traversing a large goal and then exploring the expanded body
      # costs more than a structural reduction at its outermost node.
      nodes = [256]
      @probe.auto_small_term?(goal.concl, nodes)
      return 5 + (256 - nodes[0]) / 4
    if step == "ring" && type_of(goal.concl.b).name == "complex"
      return 10
    if step == "ring" || step.starts_with?("rw ")
      return 3
    if step.starts_with?("use ") && (step.include?("fun ") || step.include?(" ("))
      # Charge for arithmetic in the proposed functions. Independent
      # side conditions and the identity itself are separate child costs.
      cost = 2
      tactic(step).toks.each -> (token)
        if token.text == "+" || token.text == "*" || token.text == "^"
          cost += 1
      return cost
    if step.starts_with?("apply ") || step.starts_with?("use ") || step == "decide"
      return 2
    1

  # A matrix of cofactors can exceed the ordinary search size even
  # before beta reduction. Only try structural steps and ring replay
  # on large certificates, avoiding general premise and cut search.
  -> certificate_offers(goal)
    c = goal.concl
    if !@probe.auto_small_term?(c, [8192])
      return []
    if @certificate_terms[c.h] != nil && tm_eq(@certificate_terms[c.h], c)
      if dest_unop_op(c, OP_ALL) != nil
        return [["intro _", 1]]
      if binop_opcode(c) == OP_AND
        return [["constructor", 1]]
      if binop_opcode(c) == OP_EQ && ["real", "rat"].include?(type_of(c.b).name)
        return [["ring", weight("ring", goal)]]
    ex = dest_unop_op(c, OP_EX)
    if ex != nil
      begin
        steps = SeparatedProduct.new().propose(ex)
        if !steps.empty?()
          return steps.map(-> (step) [step, weight(step, goal)])
        steps = CoordinateWitness.new().synthesize(ex)
        if steps != nil
          return steps.map(-> (step) [step, weight(step, goal)])
      rescue unsupported
        return []
    []

  -> offers(goal, unfolds)
    if @fuel <= 0
      return []
    if !@probe.auto_small_term?(goal.concl, [768])
      return certificate_offers(goal)
    if @probe.find_assumption(goal) != nil
      return [["assumption", 1]]
    routes = []
    candidates(goal).uniq.each -> (step)
      if unfolds < 1 || !step.starts_with?("unfold ")
        routes.push([step, weight(step, goal)])
    if dest_cmp_rel(goal.concl) != nil && @probe.numeric_type?(type_of(goal.concl.b))
      routes.push(["nlinarith", weight("nlinarith", goal)])
      routes.push(["§cut", 12])
    routes

  -> try_step(goal, step)
    if @fuel <= 0
      return nil
    if step == "§cut"
      proof = prove_with_cut(goal)
      return proof == nil ? nil : [proof, []]
    if step != "assumption"
      @fuel -= 1
    children = refine_goal(goal, step)
    if children == nil || children.size > 8 || children.any?(-> (g) same_goal?(g, goal))
      return nil
    if (step.starts_with?("use ") && step.include?("fun ")) ||
        ((step == "intro _" || step == "constructor") && @certificate_terms.has_key?(goal.concl.h))
      children.each -> (child) @certificate_terms[child.concl.h] = child.concl
    [[step], children]

  # A recurrence can need an invariant stronger than its goal. Proposals
  # and refutations are local to the sequent. Only tactic replay can add a fact.
  -> conserved_cut(goal)
    if goal.hyps.size < 4 || goal.hyps.size > 16
      return nil
    begin
      search = Conservation.new(@probe,goal)
      proposals = search.propose()
      @lemma_refinements += search.refinements
      valid = []
      proposals.each -> (proposal)
        if @fuel < 3
          return nil
        header,body,at = proposal
        lemma = header+"\n  "+body.join("\n  ")
        @nodes[lemma] = TacNode.new(lex_source(header)[0].toks,body.map(-> (step) tactic(step)),1)
        after = specialize_cut(goal,lemma,at)
        if after != nil
          @fuel -= 1
          done = refine_goal(after,"nlinarith")
          if done != nil && done.empty?()
            return [lemma,at,"nlinarith"]
          valid.push([lemma,at,after])
      # Sometimes the target compares two independent conserved quantities.
      # Reuse the first checked branch and try small conjunctions only.
      if valid.size > 1
        script = [valid[0][0],valid[0][1]]
        after = valid[0][2]
        i = 1
        while i < valid.size && i < 4 && @fuel >= 3
          lemma,at = valid[i]
          i += 1
          updated = specialize_cut(after,lemma,at)
          if updated != nil
            after = updated
            script.push(lemma)
            script.push(at)
            @fuel -= 1
            done = refine_goal(after,"nlinarith")
            if done != nil && done.empty?()
              return script + ["nlinarith"]
    rescue unsupported
      return nil
    nil

  -> specialize_cut(goal,lemma,at)
    @fuel -= 1
    next_goals = refine_goal(goal,lemma)
    if next_goals == nil || next_goals.size != 1
      return nil
    @fuel -= 1
    rest = refine_goal(next_goals[0],at)
    rest != nil && rest.size == 1 ? rest[0] : nil

  # A cut has two obligations. Its proof can require smaller lemmas,
  # and the original goal can require additional facts after the cut.
  # No proposed fact enters the context until the prover accepts it.
  -> prove_with_cut(goal, depth = 0, path = [])
    if depth >= 3 || @fuel < 3
      return nil
    if depth == 0
      learned = conserved_cut(goal)
      if learned != nil
        return learned
    pending = []
    AlgebraicCuts.new(@probe).propose(goal).each -> (claim)
      if @fuel < 3
        return nil
      begin
        prop = @probe.elab_term(goal, lex_source(claim)[0].toks, ty_bool)
      rescue _err
        next
      if tm_eq(prop, goal.concl) || path.any?(-> (c) tm_eq(c, prop)) || goal.hyps.any?(-> (h) tm_eq(h[1], prop))
        next
      name = @probe.fresh_hyp_name(goal)
      header = "have " + name + " : " + claim
      step = header + " := by nlinarith"
      @fuel -= 1
      children = refine_goal(goal, step)
      if children == nil && depth < 2
        sub = prove_with_cut(goal.with_concl(prop), depth + 1, path + [goal.concl])
        if sub == nil || @fuel < 3
          next
        # Keep the script and the nested tactic tree in sync. In
        # particular the inner hypotheses must stay local to the lemma.
        block = sub.map -> (s) tactic(s)
        step = header + "\n  " + sub.join("\n").replace("\n", "\n  ")
        @nodes[step] = TacNode.new(lex_source(header)[0].toks, block, 1)
        @fuel -= 1
        children = refine_goal(goal, step)
      if children == nil || children.size != 1
        next
      after = children[0]
      ["linarith", "nlinarith"].each -> (finish)
        @fuel -= 1
        result = refine_goal(after, finish)
        if result != nil && result.empty?()
          return [step, finish]
      if binop_opcode(prop) == OP_EQ && @fuel > 1
        rewrite = "rw \[" + name + "]"
        @fuel -= 1
        changed = refine_goal(after, rewrite)
        if changed != nil && changed.size == 1 && !tm_eq(changed[0].concl, goal.concl)
          @fuel -= 1
          result = refine_goal(changed[0], "nlinarith")
          if result != nil && result.empty?()
            return [step, rewrite, "nlinarith"]
          pending.push([[step, rewrite], changed[0]])
          next
      pending.push([[step], after])
    pending.each -> (branch)
      rest = prove_with_cut(branch[1], depth + 1, path)
      if rest != nil
        return branch[0] + rest
    nil

  # Re-elaborate the trace in the goal's scope. If a witness depends on a
  # private choice variable or a failed branch, keep the original auto proof.
  -> export_auto(goal, witnesses, depth = 0)
    ex = dest_unop_op(goal.concl, OP_EX)
    if ex == nil || ex.tag != :lam || depth >= 8
      return nil
    # Re-elaboration can turn a negative literal into unary negation
    # and change the next goal's syntax. Follow the original chain of
    # literal witnesses and recheck the entire tuple in one step.
    if depth == 0 && goal.concl.cl && dest_unop_op(ex.b,OP_EX) != nil
      target = goal.concl
      values = []
      witnesses.reverse.each -> (pair)
        if pair[1].tag == :lit && tm_eq(target,pair[0])
          values.push(tm_show(pair[1]))
          target = tm_instantiate(target.b.b,pair[1],0)
      if values.size > 1 && dest_unop_op(target,OP_EX) == nil
        step = "use " + values.join(", ")
        children = refine_goal(goal,step)
        if children != nil && children.empty?()
          return [step]
    offers = []
    witnesses.reverse.each -> (pair)
      if tm_eq(goal.concl, pair[0])
        offers.push("use " + tm_show(pair[1]))
    offers.uniq.each -> (step)
      children = refine_goal(goal, step)
      if children == nil
        next
      if children.empty?()
        return [step]
      if children.size == 1
        child = children[0]
        if dest_unop_op(child.concl, OP_EX) != nil
          tail = export_auto(child, witnesses, depth+1)
          if tail != nil
            return [step] + tail
        else
          rest = refine_goal(child, "auto")
          if rest != nil && rest.empty?()
            return [step, "auto"]
    nil

  -> discover(c)
    if c.kind != :theorem || c.body != nil || !c.tactics.empty?() || @session.theorems[c.name] != nil
      raise "expected a fresh theorem statement without a proof"
    @session.elab.reset_counter
    @session.elab.begin_decl_shapes
    r = @session.elab.elab_prop(c.ty, c.binders, true)
    @probe = Prover.new(@session)
    @objects = AuxiliaryObjects.new(@session, @probe, self)
    @bridge_goal = nil
    cur = GoalRef.new(Goal.new([], [], r[0]), nil, 0)
    @probe.goals = [cur]
    r[1].each -> (nm) cur = @probe.intro1(cur, nm)
    if @probe.sparse_equation_counterexample(cur.goal,[])
      return nil
    target = cur.goal.concl
    steps = nil
    if binop_opcode(target) == OP_EQ && @probe.numeric_type?(type_of(target.b)) &&
        cur.goal.hyps.size <= 12 && @probe.auto_small_term?(target,[192]) &&
        cur.goal.hyps.any?(-> (h) dest_unop_op(h[1],OP_ALL) != nil)
      begin
        identities = IdentityClosure.new(@probe,type_of(target.b))
        if identities.prove(cur.goal,[],true) != nil
          # auto uses the same closure. Replay it once below, without
          # exploring unrelated rewrites or running a second probe.
          steps = ["auto"]
        if identities.refuted
          return nil
      rescue unsupported_identity
        0
    @certificate_terms = {}
    @values = 64
    @fuel = 256
    if steps == nil
      frontier = DiscoveryFrontier.new(self)
      steps = frontier.solve(cur.goal)
      @shared_goals += frontier.reused
    if steps == nil
      # Run the full portfolio only once. Calling auto at each failed
      # rewrite duplicates its own unfolding and counterexample search.
      witnesses = []
      result = refine_goal(cur.goal, "auto", witnesses)
      if result == nil || !result.empty?()
        return nil
      steps = export_auto(cur.goal, witnesses) || ["auto"]
    script = steps.map -> (step) tactic(step)
    proof = @session.prove_with_tactics(r[0], r[1], script)
    if !proof.hyps.empty?() || !proof.concl.cl || !tm_eq(proof.concl, r[0]) || auto_registration_error(proof.tags) != nil
      raise "invalid reconstructed proof for " + c.name
    steps

  # No earlier solution is added to the search context. Keep the original
  # multiline headers, definitions and imports in the emitted proof file.
  -> complete(src)
    lines = src.split("\n")
    cmds = parse_program(src)
    output = []
    missing = []
    seen = {}
    at = 0
    i = 0
    while i < cmds.size
      c = cmds[i]
      i += 1
      if [:import, :opaque, :def].include?(c.kind)
        @session.elab.reset_counter
        @session.exec(c)
        if @session.failures != 0
          raise "failed to load " + c.name
        next
      if c.kind != :theorem || seen.has_key?(c.name)
        raise "expected a distinct problem at line " + c.line.to_s
      seen[c.name] = true
      steps = discover(c)
      if steps == nil
        missing.push(c.name)
        next
      stop = i < cmds.size ? cmds[i].line - 1 : lines.size
      # Leave any introductory comments with the next declaration.
      while stop > at
        line = lines[stop - 1].strip
        if line != "" && !line.starts_with?("--")
          break
        stop -= 1
      while at < stop
        output.push(lines[at])
        at += 1
      steps.each -> (step) output.push("  " + step.replace("\n", "\n  "))
    if seen.empty?()
      raise "no problems supplied"
    if !missing.empty?()
      raise "open goals: " + missing.join(", ")
    while at < lines.size
      output.push(lines[at])
      at += 1
    output.join("\n")

-> satori_prove(root, args)
  if args.size != 2
    << "usage: satori prove FILE.sat"
    return 1
  begin
    s = Session.new(root)
    s.quiet = true
    s.suppress_stdout = true
    s.load_prelude
    s.current_dir = path_dirname(args[1])
    << ProofDiscovery.new(s).complete(File.read(args[1]))
    0
  rescue err
    << "-- prove: " + err.to_s
    1
