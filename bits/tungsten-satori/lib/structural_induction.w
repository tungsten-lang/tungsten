# Select a variable by the argument the definition pattern matches.
# A bare parameter in every defining equation is never an induction hint.
+ StructuralInduction
  -> new(@prover)
    @session = @prover.session
    @k = @prover.k
    @d = @prover.d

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

  -> branch(goal, hints)
    facts = @prover.hyp_thms(goal) + hints
    rules = @rules + []
    facts.each -> (fact)
      c = premise_conclusion(fact.concl)
      if binop_opcode(c) == OP_EQ && @prover.auto_small_term?(fact.concl, [256])
        rules.push(@prover.automatic_simp_rule(fact, "induction"))
    simp = Simp.new(@d, rules)
    simp.step_limit = 512
    simp.hyp_rules = facts
    conv = simp.simp_conv(goal.concl, 0)
    t = conv.concl.b
    result = nil
    if binop_opcode(t) == OP_EQ && ty_eq(type_of(t.b), ty_bool) && @prover.auto_small_term?(t, [128])
      result = PropositionTable.new(@d).check(goal.with_concl(t), [])
    if result == nil
      result = @prover.auto_relation_result(t, [4])
    @k.eq_mp(@k.sym(conv), result)

  -> prove(goal, hints)
    if goal.hyps.size > 12 || hints.size > 8 || !@prover.auto_small_term?(goal.concl, [192])
      return nil
    body = goal.concl
    while dest_unop_op(body, OP_ALL) != nil && body.b.tag == :lam
      body = body.b.b
    if binop_opcode(body) != OP_EQ
      return nil
    @heads = {}
    @indices = []
    @rules = []
    collect(body)
    if @indices.empty?() || @rules.size > 24
      return nil
    if @indices.any?(-> (v) v.ty == TY_NAT_SINGLETON)
      # Put (m + 1) + n in successor form to expose a recursive call.
      ["succ_eq_add_one.nat", "zero_add.nat", "add_zero.nat", "add_one_add.nat"].each -> (name)
        th = @prover.auto_loaded_rule(name)
        if th != nil
          @rules.push(make_rule(@d, th, name))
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
          worker.close(ref, worker.fit(ref, branch(ref.goal, hints)))
        if root.thm != nil && worker.goals.empty?()
          return worker.fit(root, root.thm)
      rescue mismatch
        0
    nil
