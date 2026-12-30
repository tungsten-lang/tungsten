# Select a variable by the argument the definition pattern matches.
# A bare parameter in every defining equation is never an induction hint.
+ StructuralInduction
  -> new(@prover)
    @session = @prover.session
    @k = @prover.k
    @d = @prover.d
    @definitions = nil

  -> inspect_call(head, args)
    eqs = @session.eqns_of(head.name)
    if eqs.size < 2 || eqs.size > 8
      return
    fresh = !@heads.has_key?(head.name)
    @heads[head.name] = true
    eqs.each -> (eq)
      if !eq.hyps.empty?() || !eq.tags.empty?()
        next
      c = premise_conclusion(eq.concl)
      if binop_opcode(c) != OP_EQ
        next
      if fresh
        @rules.push(@prover.named_equation(eq, head.name))
      patterns = strip_app(c.a.b)[1]
      i = 0
      while i < patterns.size && i < args.size && @indices.size < 2
        arg = args[i]
        if @arithmetic && binop_opcode(arg) == OP_ADD && arg.b.tag == :lit
          arg = arg.a.b
        if arg.tag == :var && (arg.ty == TY_NAT_SINGLETON || arg.ty.name == "list") &&
            patterns[i].tag != :bnd && !@indices.any?(-> (v) tm_eq(v, arg))
          @indices.push(arg)
        i += 1

  -> collect(t)
    if t.tag == :lam
      collect(t.b)
    elsif t.tag == :app
      sp = strip_app(t)
      head = sp[0]
      if head.tag == :const && head.op == OP_NONE && @k.defs.has_key?(head.name)
        inspect_call(head, sp[1])
      sp[1].each -> (arg) collect(arg)

  # Keep boundary reductions (a literal or a parameter) separate from
  # product identities, which must be tried before recursive unfolding.
  -> boundary_rules(goal)
    @formulas = []
    @guarded = []
    @products = []
    # Leave room for explicitly named copies of the defining equations.
    @session.selected_premises(goal, false, 24).each -> (th)
      guards = []
      c = premise_conclusion(th.concl, guards)
      if binop_opcode(c) != OP_EQ || type_of(c.b) != TY_NAT_SINGLETON ||
          !@prover.auto_small_term?(th.concl, [80]) || guards.size > 1
        next
      head = rule_head_const_name(c.a.b)
      if head == nil || @session.eqns_of(head).any?(-> (e) tm_eq(e.concl, th.concl))
        next
      if c.b.tag != :lit && c.b.tag != :bnd
        symbols = []
        premise_symbols(c, symbols, [80])
        if symbols.empty?()
          next
        product = binop_opcode(c.a.b) == OP_MUL
        if product && guards.empty?()
          @products.push(th)
        known = symbols.all?(-> (name) @heads.has_key?(name))
        if !guards.empty?() && cmp_rel?(guards[0])
          if known || (product && ((goal.concl.search_ops & TERM_NAT_SUB) != 0 || paired_products?(goal.concl)))
            @guarded.push(th)
        elsif known && guards.empty?() && (product || complementary?(c.a.b, c.b))
          @formulas.push(make_rule(@d, th, "recurrence formula"))
        next
      if !@heads.has_key?(head)
        next
      rule = make_rule(@d, th, "boundary")
      if rule.conds.size <= 1 && (rule.rhs.tag == :lit || (rule.rhs.tag == :var && tm_free_in?(rule.rhs, rule.lhs)))
        @rules.push(rule)

  -> paired_products?(t)
    binop_opcode(t) == OP_EQ && binop_opcode(t.a.b) == OP_MUL && binop_opcode(t.b) == OP_MUL

  # A shift can leave complementary indices F(a+b, a) and F(a+b, b).
  # Orient this identity only from the first summand to the second.
  -> complementary?(lhs, rhs)
    if lhs.tag != :app || lhs.a.tag != :app || rhs.tag != :app || !tm_eq(lhs.a, rhs.a)
      return false
    total = lhs.a.b
    binop_opcode(total) == OP_ADD && tm_eq(lhs.b, total.a.b) && tm_eq(rhs.b, total.b)

  # A known closed form can match only after exposing a successor.
  # Apply it before unfolding the recursive calls inside its left side.
  -> formula(t)
    if @formulas.empty?() || binop_opcode(t) != OP_EQ || binop_opcode(t.a.b) != OP_MUL
      return nil
    begin
      simp = Simp.new(@d, @elementary + @formulas)
      simp.step_limit = 96
      conv = simp.simp_conv(t)
      if tm_eq(t, conv.concl.b)
        return nil
      th = @prover.auto_relation_result(conv.concl.b, [2])
      @k.eq_mp(@k.sym(conv), th)
    rescue unsupported
      nil

  # Two product identities may agree after multiplying the target by
  # factors absent from it. A common factor can only be cancelled after
  # proving strict positivity, including for every factor in a product.
  -> cancel_product(goal, facts)
    law = @prover.auto_loaded_rule("mul_right_cancel_pos.nat")
    if law == nil || facts.size < 2
      return nil
    attempts = [2]
    facts.each -> (fact)
      if attempts[0] <= 0
        break
      t = fact.concl.a.b
      if binop_opcode(t) != OP_MUL
        next
      extra = []
      while binop_opcode(t) == OP_MUL && extra.size < 2
        if !tm_contains?(goal.concl, t.b)
          extra.push(t.b)
        t = t.a.b
      if extra.empty?() || !tm_contains?(goal.concl, t)
        next
      begin
        mul = fact.concl.a.b.a.a
        factor = extra.size == 1 ? extra[0] : mk_apps(mul, extra)
        step = @k.spec(factor, @k.spec(goal.concl.b, @k.spec(goal.concl.a.b, law)))
        target = goal.with_concl(step.concl.b.a.b)
        scaled = @prover.auto_arithmetic_proof(target, facts, attempts)
        if scaled == nil && paired_products?(goal.concl)
          scaled = @prover.auto_polynomial_equation(target, @k.dest_eq(target.concl), facts)
        if scaled == nil
          next
        sub = goal.with_concl(step.concl.a.b)
        candidates = @session.selected_premises(sub, false, 16).select -> (th)
          c = premise_conclusion(th.concl)
          binop_opcode(c) == OP_LT && c.a.b.tag == :lit && c.a.b.val == 0
        proofs = @prover.auto_hint_instances(sub, candidates, extra)
        pos = positive(sub.concl, proofs, 2)
        return @k.mp(@k.mp(step, pos), scaled)
      rescue unsupported
        0
    nil

  -> recursive_terms(t)
    terms = []
    @prover.auto_collect_terms(t, terms)
    # Products and partially applied functions are poor triggers. They
    # can consume the match budget before reaching both adjacent calls.
    terms.select -> (term)
      head = spine_head(term)
      term.tag == :app && type_of(term) == TY_NAT_SINGLETON && head.tag == :const && @heads.has_key?(head.name)

  # Match a subterm of a guarded identity and discharge the actual
  # index condition before simplifying offsets in its conclusion.
  -> guarded_identity(goal, hints)
    if @guarded.empty?() || binop_opcode(goal.concl) != OP_EQ
      return nil
    terms = recursive_terms(goal.concl)
    instances = @prover.auto_hint_instances(goal, @guarded, terms)
    direct = guarded_product(goal, hints, terms, instances)
    if direct != nil || !paired_products?(goal.concl)
      return direct
    # A common offset preserves the order of two indices. One case split
    # can unlock both product formulas; on the other side both values may
    # reduce to a known boundary. Each resulting guard is checked afresh.
    instances.each -> (th)
      if binop_opcode(th.concl) != OP_IMP
        next
      guard = th.concl.a.b
      if binop_opcode(guard) != OP_LE || guard.a.b.tag != :var || guard.b.tag != :var ||
          guard.b.ty != TY_NAT_SINGLETON || index_bound(guard, @prover.hyp_thms(goal) + hints) != nil
        next
      begin
        outside = @k.assume(@k.neg_tm(guard))
        simp = Simp.new(@d, @rules)
        simp.step_limit = 256
        simp.discharger = -> (c) index_bound(c, [outside])
        conv = simp.simp_conv(goal.concl)
        if tm_eq(goal.concl, conv.concl.b)
          return nil
        no = @k.eq_mp(@k.sym(conv), @prover.auto_relation_result(conv.concl.b, [2]))
        yes = guarded_product(goal, hints + [@k.assume(guard)], terms, instances)
        if yes == nil
          return nil
        return @k.disj_cases(@k.excluded_middle(guard), yes, no)
      rescue unsupported
        return nil
    nil

  -> guarded_product(goal, hints, terms, instances)
    simp = Simp.new(@d, @elementary)
    simp.step_limit = 256
    simp.discharger = -> (c) @prover.try_arith_discharge(goal, c)
    facts = []
    instances.each -> (th)
      begin
        if binop_opcode(th.concl) != OP_IMP || !@prover.auto_small_term?(th.concl, [128])
          next
        guard = @prover.omega_proof(goal.with_concl(th.concl.a.b), hints)
        eq = @k.mp(th, guard)
        eq = @k.eq_mp(simp.simp_conv(eq.concl), eq)
        if tm_eq(eq.concl, goal.concl)
          return eq
        if binop_opcode(eq.concl) == OP_EQ
          if tm_eq(eq.concl.a.b, goal.concl.b) && tm_eq(eq.concl.b, goal.concl.a.b)
            return @k.sym(eq)
          facts.push(eq)
      rescue mismatch
        0
    if facts.empty?()
      return nil
    direct = @prover.auto_arithmetic_proof(goal, facts, [1])
    if direct != nil
      return direct
    related = @prover.auto_hint_instances(goal, @products, terms).select -> (th)
      binop_opcode(th.concl) == OP_EQ && binop_opcode(th.concl.a.b) == OP_MUL &&
        @prover.auto_small_term?(th.concl, [128]) && tm_contains?(goal.concl, th.concl.a.b.a.b)
    cancel_product(goal, facts + related)

  -> positive(t, facts, depth)
    known = facts.find(-> (th) tm_eq(t, th.concl))
    if known != nil
      return known
    if depth > 0 && binop_opcode(t.b) == OP_MUL
      law = @prover.auto_loaded_rule("mul_pos.nat")
      if law != nil
        step = @k.spec(t.b.b, @k.spec(t.b.a.b, law))
        left = positive(step.concl.a.b, facts, depth-1)
        step = @k.mp(step, left)
        return @k.mp(step, positive(step.concl.a.b, facts, depth-1))
    @prover.omega_proof(Goal.new([], [], t), facts)

  # Reduce f m ≤ f n to one symbolic step and the original index bound.
  # A multiplicative step needs only that its extra factor is at least one.
  -> monotone(goal, hints)
    t = goal.concl
    left = t.a.b
    right = t.b
    if left.tag != :app || right.tag != :app || !tm_eq(left.a, right.a) || type_of(left.b) != TY_NAT_SINGLETON
      return nil
    rule = @prover.auto_loaded_rule("nat.monotone_of_step")
    if rule == nil
      return nil
    begin
      [left.a, left.b, right.b].each -> (arg) rule = @k.spec(arg, rule)
      le = @prover.omega_proof(goal.with_concl(rule.concl.b.a.b), hints)
      opened = dest_lam_fresh(rule.concl.a.b.b, goal.all_terms)
      simp = Simp.new(@d, @rules)
      simp.step_limit = 128
      conv = simp.simp_conv(opened[1])
      step = conv.concl.b
      bounds = []
      if binop_opcode(step) == OP_LE && binop_opcode(step.b) == OP_MUL
        factor = tm_eq(step.b.b, step.a.b) ? step.b.a.b : step.b.b
        mul = @prover.auto_loaded_rule("mul_le_mul_left.nat")
        if mul != nil
          [step.a.b, mk_nat(1), factor].each -> (arg) mul = @k.spec(arg, mul)
          positive = @prover.omega_proof(Goal.new([], [], mul.concl.a.b), [])
          bounds.push(@k.mp(mul, positive))
      th = @prover.linarith_proof(Goal.new([], [], step), bounds)
      all = @k.gen(opened[0], @k.eq_mp(@k.sym(conv), th))
      @k.mp(@k.mp(rule, all), le)
    rescue mismatch
      nil

  -> index_bound(t, facts)
    known = facts.find(-> (th) tm_eq(th.concl, t))
    if known != nil
      return known
    begin
      @prover.omega_proof(Goal.new([], [], t), facts)
    rescue unavailable
      nil

  # A successor can expose two calls F n j and F n (j+1). Normalize
  # both instances and the goal in the same context. Polynomial reduction
  # finds the multipliers and replays their linear combination in the kernel.
  -> weighted_branch(goal, instances, bounds, split, inside = nil)
    rules = @rules + []
    equations = []
    if split != nil
      j = split.a.b.a.b
      n = split.b
      step = @prover.auto_loaded_rule("sub_step.nat")
      if inside != nil && step != nil
        offset = @k.mp(@k.spec(j, @k.spec(n, step)), inside)
        rules.push(make_rule(@d, offset, "successor gap"))
        cancel = @prover.auto_loaded_rule("sub_add_cancel.nat")
        if cancel != nil
          equations.push(@k.mp(@k.spec(split.a.b, @k.spec(n, cancel)), inside))
      else
        edge = index_bound(@k.eq_tm(j, n), bounds)
        if edge != nil
          equations.push(edge)
    simp = Simp.new(@d, rules)
    simp.step_limit = 1024
    simp.discharger = -> (c) index_bound(c, bounds)
    instances.each -> (inst)
      if binop_opcode(inst.concl) == OP_IMP
        proof = index_bound(inst.concl.a.b, bounds)
        if proof == nil
          next
        inst = @k.mp(inst, proof)
      if binop_opcode(inst.concl) == OP_EQ
        eq = @k.eq_mp(simp.simp_conv(inst.concl), inst)
        if binop_opcode(eq.concl) == OP_EQ
          @prover.auto_add_fact(equations, eq)
    conv = simp.simp_conv(goal.concl)
    t = conv.concl.b
    if t.op == OP_TRUE
      return @d.eqt_elim(conv)
    if binop_opcode(t) != OP_EQ || !@prover.auto_small_term?(t, [256])
      return nil
    proof = @prover.auto_polynomial_equation(goal.with_concl(t), @k.dest_eq(t), equations)
    if proof == nil
      return nil
    @k.eq_mp(@k.sym(conv), proof)

  -> weighted(goal, facts)
    t = goal.concl
    if binop_opcode(t.a.b) != OP_MUL && binop_opcode(t.b) != OP_MUL
      return nil
    quantified = facts.select -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      q != nil && q.tag == :lam && q.ty == TY_NAT_SINGLETON && @prover.auto_small_term?(th.concl, [128]) &&
        binop_opcode(premise_conclusion(th.concl)) == OP_EQ
    if quantified.empty?()
      return nil
    terms = recursive_terms(t)
    instances = @prover.auto_hint_instances(goal, quantified, terms).select -> (th)
      @prover.auto_small_term?(th.concl, [160])
    if instances.empty?()
      return nil
    bounds = facts.select(-> (th) cmp_rel?(th.concl) && type_of(th.concl.b) == TY_NAT_SINGLETON)
    instances.each -> (inst)
      if binop_opcode(inst.concl) != OP_IMP
        next
      guard = inst.concl.a.b
      if binop_opcode(guard) != OP_LE || binop_opcode(guard.a.b) != OP_ADD || !tm_eq(guard.a.b.b, mk_nat(1)) ||
          type_of(guard.b) != TY_NAT_SINGLETON
        next
      inside = index_bound(guard, bounds)
      if inside != nil
        return weighted_branch(goal, instances, bounds + [inside], guard, inside)
      inside = @k.assume(guard)
      yes = weighted_branch(goal, instances, bounds + [inside], guard, inside)
      if yes == nil
        return nil
      no = weighted_branch(goal, instances, bounds + [@k.assume(@k.neg_tm(guard))], guard)
      if no == nil
        return nil
      return @k.disj_cases(@k.excluded_middle(guard), yes, no)
    weighted_branch(goal, instances, bounds, nil)

  -> arithmetic_result(t, facts)
    bot = facts.find(-> (th) th.concl.op == OP_FALSE)
    if bot != nil
      return @k.false_elim(bot, t)
    if t.op == OP_FALSE
      return @prover.omega_proof(Goal.new([], [], t), facts)
    if !@prover.comparison?(t) || !@prover.auto_small_term?(t, [192])
      return nil
    if binop_opcode(t) == OP_LT && t.a.b.tag == :lit && t.a.b.val == 0
      return positive(t, facts, 4)
    goal = Goal.new([], [], t)
    proof = @prover.auto_arithmetic_proof(goal, facts, [1])
    if proof == nil && binop_opcode(t) == OP_EQ
      proof = @prover.auto_polynomial_equation(goal, @k.dest_eq(t), facts)
      if proof == nil
        proof = weighted(goal, facts)
    proof

  -> branch(goal, hints)
    facts = @prover.hyp_thms(goal) + hints
    rules = @rules + []
    if @arithmetic
      direct = formula(goal.concl)
      if direct != nil
        return direct
      normalize = Simp.new(@d, rules)
      normalize.step_limit = 512
      facts = facts.map -> (fact)
        if @prover.comparison?(fact.concl) && @prover.auto_small_term?(fact.concl, [128])
          @k.eq_mp(normalize.simp_conv(fact.concl), fact)
        else
          fact
    facts.each -> (fact)
      c = premise_conclusion(fact.concl)
      if binop_opcode(c) == OP_EQ && @prover.auto_small_term?(fact.concl, [256])
        rules.push(@prover.automatic_simp_rule(fact, "induction"))
    simp = Simp.new(@d, rules)
    simp.step_limit = 512
    simp.hyp_rules = facts
    if @arithmetic
      remaining = [6]
      simp.discharger = ->(c)
        if remaining[0] > 0 && @prover.comparison?(c)
          remaining[0] -= 1
          @prover.auto_arithmetic_proof(Goal.new([], [], c), facts, [1]) || @prover.try_arith_discharge(Goal.new([], [], c), c)
        else
          nil
    conv = simp.simp_conv(goal.concl, 0)
    t = conv.concl.b
    result = nil
    if binop_opcode(t) == OP_EQ && ty_eq(type_of(t.b), ty_bool) && @prover.auto_small_term?(t, [128])
      result = PropositionTable.new(@d).check(goal.with_concl(t), [])
    if result == nil
      begin
        result = @prover.auto_relation_result(t, [4])
      rescue unresolved
        if !@arithmetic
          raise unresolved
        result = arithmetic_result(t, facts)
        if result == nil
          raise unresolved
    @k.eq_mp(@k.sym(conv), result)

  -> close_branch(worker, ref, hints, split)
    begin
      worker.close(ref, worker.fit(ref, branch(ref.goal, hints)))
      return
    rescue unresolved
      if !split
        raise unresolved
    # Split a second index into zero and successor only if the first
    # induction left a guarded recursive call stuck on that variable.
    g = ref.goal
    last = g.fixes.last
    if last == nil || last[1].ty != TY_NAT_SINGLETON || !tm_free_in?(last[1], g.concl)
      raise "induction: no secondary index"
    worker.tac_induction_impl(ref, [Tok.new(:id, last[0], 0, 0)], [], false)
    2.times -> (_)
      current = worker.goals[0]
      worker.close(current, worker.fit(current, branch(current.goal, hints)))

  # After an unsuccessful induction, try zero and each unit vector on
  # small unconditional claims. Use only the checked defining equations
  # with a step limit, so an expensive recurrence cannot run unbounded.
  -> counterexample(goal)
    if @definitions == nil || !goal.hyps.empty?() || !cmp_rel?(goal.concl) ||
        goal.fixes.empty?() || goal.fixes.size > 2 || !@prover.auto_small_term?(goal.concl, [64])
      return nil
    assignment = {}
    goal.fixes.each -> (entry)
      if entry[1].ty != TY_NAT_SINGLETON
        return nil
      assignment[entry[1].vkey] = mk_nat(0)
    simp = Simp.new(@d, @definitions)
    simp.step_limit = 1024
    begin
      ([nil] + goal.fixes).each -> (entry)
        if entry != nil
          assignment[entry[1].vkey] = mk_nat(1)
        t = tm_subst(goal.concl, assignment)
        conv = simp.simp_conv(t)
        if t.cl && conv.concl.b.op == OP_FALSE && conv.hyps.empty?() && conv.tags.empty?()
          return assignment
        if entry != nil
          assignment[entry[1].vkey] = mk_nat(0)
    rescue unsupported
      return nil
    nil

  -> prove(goal, hints)
    if goal.hyps.size > 12 || hints.size > 8 || !@prover.auto_small_term?(goal.concl, [192])
      return nil
    body = goal.concl
    while dest_unop_op(body, OP_ALL) != nil && body.b.tag == :lam
      body = body.b.b
    if binop_opcode(body) == OP_IMP
      body = body.b
    @arithmetic = cmp_rel?(body) && type_of(body.b) == TY_NAT_SINGLETON && (body.search_ops & TERM_FINITE_SUM) == 0
    if binop_opcode(body) != OP_EQ && !@arithmetic
      return nil
    @heads = {}
    @indices = []
    @rules = []
    collect(body)
    if @heads.empty?() || @rules.size > 24 || (@indices.empty?() && !@arithmetic)
      return nil
    if @arithmetic
      @definitions = @rules
    @elementary = []
    if @arithmetic || @indices.any?(-> (v) v.ty == TY_NAT_SINGLETON)
      # Put (m + 1) + n in successor form to expose a recursive call.
      ["succ_eq_add_one.nat", "zero_add.nat", "add_zero.nat", "add_one_add.nat", "add_sub_cancel.nat",
          "add_sub_cancel_left.nat", "sub_sub_cancel.nat", "sub_zero.nat", "add_sub_add_right.nat"].each -> (name)
        th = @prover.auto_loaded_rule(name)
        if th != nil
          @elementary.push(make_rule(@d, th, name))
      @rules = @rules + @elementary
    if @arithmetic
      if binop_opcode(goal.concl) == OP_LE
        return monotone(goal, hints)
      assoc = @prover.auto_loaded_rule("add_assoc.nat")
      if assoc != nil
        @rules.push(make_rule(@d, @prover.sym_rule(assoc), "add_assoc.nat"))
      boundary_rules(goal)
      if binop_opcode(goal.concl) == OP_EQ
        direct = formula(goal.concl)
        if direct == nil
          direct = guarded_identity(goal, hints)
        if direct != nil
          return direct
    @indices.each -> (index)
      fix = goal.fixes.find(-> (pair) tm_eq(pair[1], index))
      if fix == nil
        next
      begin
        worker = Prover.new(@session)
        root = GoalRef.new(goal, nil, 0)
        worker.goals = [root]
        worker.tac_induction_impl(root, [Tok.new(:id, fix[0], 0, 0)], [], true)
        branches = worker.goals + []
        if branches.size != 2
          next
        branches.each -> (ref)
          close_branch(worker, ref, hints, @arithmetic && goal.concl.a.op == OP_ALL)
        if root.thm != nil && worker.goals.empty?()
          return worker.fit(root, root.thm)
      rescue mismatch
        0
    nil
