# Compose checked transformation laws before unfolding the functions
# themselves. Only try observed heads, with small terms and local guards.
+ AnalyticSearch
  -> new(@prover)
    @k = @prover.k
    @d = @prover.d
    @session = @prover.session

  # Specialize a dimension-parametric limit before trying to unfold
  # a finite sum or product at a literal dimension.
  -> indexed_limit(goal, hints)
    sequence = goal.concl.a.b
    if sequence.tag != :app || goal.hyps.size + hints.size > 8 || !@prover.auto_small_term?(goal.concl, [128])
      return nil
    spine = strip_app(sequence)
    head = spine[0]
    if head.tag != :const || @k.defs[head.name] == nil || !spine[1].any?(-> (arg) arg.tag == :lit && arg.ty == TY_NAT_SINGLETON)
      return nil
    related = @session.selected_premises(goal).select -> (th)
      limit = dest_binop(premise_conclusion(th.concl), "tends_to")
      limit != nil && tm_eq(spine_head(limit[0]), head)
    # Fold only literal arguments when fitting the result. Full definitional
    # equality here can expand every integral in a product of length d.
    facts = @prover.hyp_thms(goal) + hints
    related.each -> (th)
      begin
        rule = make_rule(@d, th, "indexed limit")
        mt = Matcher.new(rule.pvars, rule.tvs, true)
        if !mt.m(rule.lhs, goal.concl, 0)
          next
        proof = @k.inst(@k.inst_type(rule.th, mt.ty), mt.pairs)
        rule.conds.each -> (cond)
          premise = proof.concl.a.b
          guard = facts.find -> (fact) tm_eq(fact.concl, premise)
          if guard == nil
            raise "unproved limit guard"
          proof = @k.mp(proof, guard)
        simp = Simp.new(@d, [])
        simp.step_limit = 256
        conv = simp.simp_conv(proof.concl)
        if tm_eq(conv.concl.b, goal.concl)
          return @k.eq_mp(conv, proof)
      rescue mismatch
        0
    nil

  # A definition of the form L t = rlim (a t) needs a proof of the
  # actual limit. Never rewrite an arbitrary rlim as a convergent series.
  -> limit_value(goal, hints)
    left = goal.concl.a.b
    law = @prover.auto_loaded_rule("rlim.eq_of_tends_to")
    if law == nil
      return nil
    step = @k.refl(left)
    if dest_unop(left, "rlim") == nil
      head = spine_head(left)
      limit = @k.mk_const("rlim", ty_fun(ty_fun(ty_nat, ty_real), ty_real))
      if head.tag != :const || @k.defs[head.name] == nil || !tm_contains?(@k.defs[head.name].concl, limit)
        return nil
      rules = @session.eqns_of(head.name).map -> (eq) make_rule(@d, eq, head.name)
      step = Simp.new(@d, rules).rewrite_top(left, 0)
      if step == nil || dest_unop(step.concl.b, "rlim") == nil
        return nil
    law = @k.spec(goal.concl.b, @k.spec(step.concl.b.b, law))
    sub = goal.with_concl(law.concl.a.b)
    proof = @prover.auto_hint_proof(sub, hints + @session.selected_premises(sub), hints, [10, 1], [])
    if proof != nil
      return @k.trans(step, @k.mp(law, proof))
    nil

  -> polynomial(left, right)
    recurrence_ring_cost(left, "real", [192], 16)
    recurrence_ring_cost(right, "real", [192], 16)
    @k.ring_eq(left, right)

  # Split off pairs of square roots by a checked ring identity, then
  # eliminate each pair only after proving the radicand nonnegative.
  -> even_root(t)
    if binop_opcode(t) != OP_POW || t.b.tag != :lit || t.b.val < 2 || t.b.val > 16 || t.b.val % 2 != 0
      return nil
    base = t.a.b
    other = nil
    if binop_opcode(base) == OP_MUL
      other = base.b
      base = base.a.b
      if dest_unop(base, "sqrt") == nil
        base = other
        other = t.a.b.a.b
    if dest_unop(base, "sqrt") == nil
      return nil
    sq = @prover.auto_loaded_rule("sq_sqrt")
    if sq == nil
      return nil
    sq = @k.spec(base.b, sq)
    guard = @prover.find_assumption(@goal.with_concl(sq.concl.a.b))
    if guard == nil
      guard = @prover.try_arith_discharge(@goal, sq.concl.a.b)
    if guard == nil
      return nil
    sq = @k.mp(sq, guard)
    step = @d.ap_thm(@d.ap_term(t.a.a, sq), mk_nat(t.b.val / 2))
    if other != nil
      step = @d.ap_thm(@d.ap_term(t.a.b.a.a, step), mk_apps(t.a.a, [other, t.b]))
    @k.trans(polynomial(t, step.concl.a.b), step)

  # Match outer powers before rewriting their bases. This preserves
  # stronger transformation laws that already absorb square roots.
  -> transform(t, simp, fuel)
    if t.tag != :app || fuel[0] <= 0
      return nil
    fuel[0] -= 1
    if ty_eq(type_of(t), ty_real)
      step = even_root(t)
      if step == nil
        step = simp.rewrite_top(t, 0)
      if step != nil
        return step
    a = transform(t.a, simp, fuel)
    b = transform(t.b, simp, fuel)
    if a == nil && b == nil
      return nil
    @k.mk_comb(a == nil ? @k.refl(t.a) : a, b == nil ? @k.refl(t.b) : b)

  -> prove(goal, hints)
    t = goal.concl
    if goal.hyps.size + hints.size > 8 || !@prover.auto_small_term?(t, [128])
      return nil
    begin
      @goal = goal
      proof = limit_value(goal, hints)
      if proof != nil
        return proof
      if (t.search_ops & TERM_POWER) == 0
        return nil
      rules = []
      candidates = hints + @session.selected_premises(goal, false, 16)
      candidates.each -> (th)
        body = premise_conclusion(th.concl)
        if binop_opcode(body) == OP_EQ && ty_eq(type_of(body.b), ty_real) &&
            body.a.b.tag == :app && @prover.auto_small_term?(th.concl, [128])
          head = spine_head(body.a.b)
          if head.tag == :const && (head.op == OP_NONE || head.op == OP_POW)
            rules.push(make_rule(@d, th, "transformation"))
      simp = Simp.new(@d, rules)
      simp.step_limit = 128
      simp.hyp_rules = @prover.hyp_thms(goal) + hints
      conv = @k.refl(t.a.b)
      fuel = [96]
      3.times ->
        step = transform(conv.concl.b, simp, fuel)
        if step == nil || !@prover.auto_small_term?(step.concl.b, [192])
          return nil
        conv = @k.trans(conv, step)
        if tm_eq(conv.concl.b, t.b)
          return conv
        begin
          return @k.trans(conv, polynomial(conv.concl.b, t.b))
        rescue different
          0
    rescue unsupported
      return nil
    nil
