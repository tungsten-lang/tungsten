# Small separating sequences for failed sum and limit goals. Every variable
# has one value throughout the original sequent. A universal guard needs a
# proof at an arbitrary index, even if the proposed sum has only one term.
+ SequenceModels
  -> new(@prover)
    @k = @prover.k
    @d = @prover.d

  -> sample(ty, tail)
    i = mk_var("i", ty_nat)
    zero = @prover.model_integer(ty, 0)
    one = @prover.model_integer(ty, 1)
    ite = @k.mk_const("ite", ty_funs([ty_bool, ty, ty], ty))
    mk_lam(i, mk_apps(ite, [@k.eq_tm(i, mk_nat(0)), tail ? zero : one, tail ? one : zero]))

  # Keep arbitrary definitions and large recursors out of the evaluator.
  -> small?(t)
    if t.tag == :lit
      return t.ty != TY_NAT_SINGLETON || t.val <= 3
    if t.tag == :const
      return [OP_ADD, OP_SUB, OP_LE, OP_LT, OP_EQ, OP_ALL, OP_IMP].include?(t.op)
    if t.tag == :app
      return small?(t.a) && small?(t.b)
    t.tag != :lam || small?(t.b)

  # Only the outer sums are evaluated. Neither bounds nor summands may
  # contain another recursor, even if the nested term is syntactically tiny.
  -> supported?(goal, limit)
    nodes = [96]
    if !goal.all_terms.all?(-> (t) @prover.auto_small_term?(t, nodes))
      return false
    t = goal.concl
    if limit && t.a.b.tag == :var
      if !small?(t.b)
        return false
    else
      sums = limit ? [t.b] : [t.a.b, t.b]
      if !sums.all?(-> (sum) dest_binop(sum, "sum_below") != nil && small?(sum.a.b) && small?(sum.b))
        return false
    goal.hyps.all? -> (h)
      p = h[1]
      if limit && dest_binop(p, "tends_to") != nil
        small?(p.a.b) && small?(p.b)
      else
        small?(p)

  -> guard(goal, cond)
    begin
      if dest_unop_op(cond, OP_NOT) != nil
        bot = @prover.omega_proof(goal.with_concl(@k.false_tm), [@k.assume(cond.b)])
        return @k.not_intro(cond.b, bot)
      @prover.omega_proof(goal.with_concl(cond), [])
    rescue mismatch
      nil

  -> universal(t)
    q = dest_unop_op(t, OP_ALL)
    if q == nil || q.tag != :lam || q.ty != TY_NAT_SINGLETON || binop_opcode(q.b) != OP_IMP
      return nil
    x = dest_lam_fresh(q, [])
    cond = x[1].a.b
    body = x[1].b
    goal = Goal.new([[x[0].name, x[0]]], [["h", cond]], body)
    simp = Simp.new(@d, @branches)
    simp.step_limit = 96
    simp.discharger = -> (c) guard(goal, c)
    change = simp.simp_conv(body)
    result = change.concl.b
    if result.op == OP_TRUE
      proof = @k.truth
    elsif result.op == OP_FALSE
      proof = @prover.omega_proof(goal.with_concl(result), [])
    elsif result.cl
      proof = @d.eqt_elim(@k.compute(result, true))
    else
      proof = @prover.omega_proof(goal.with_concl(result), [])
    @k.gen(x[0], @k.disch(cond, @k.eq_mp(@k.sym(change), proof)))

  -> refute_limit(t)
    f = dest_unop(t.a.b, "partial_sum")
    name = f == nil ? "tends_to.not_of_separated" : "partial_sum.not_of_separated"
    law = @prover.auto_loaded_rule(name)
    if law == nil
      return nil
    [f == nil ? t.a.b : f, t.b, mk_lit(Q_ONE, ty_real), mk_nat(1)].each -> (arg) law = @k.spec(arg, law)
    law = @k.mp(law, @d.eqt_elim(@k.compute(law.concl.a.b)))
    law = @d.beta_norm_thm(law)
    law = @k.mp(law, universal(law.concl.a.b))
    if f != nil
      law = @k.mp(law, @d.eqt_elim(@k.compute(law.concl.a.b, true)))
    law

  -> verified?(th, expected)
    th != nil && th.hyps.empty?() && tm_eq(th.concl, expected) && auto_registration_error(th.tags) == nil

  -> check(goal, assignment, limit)
    begin
      target = @d.beta_norm_term(tm_subst(goal.concl, assignment))
      if !target.cl
        return false
      if limit
        proof = refute_limit(target)
      else
        conv = @k.compute(target, true)
        if conv.concl.b.op != OP_FALSE
          return false
        proof = @d.eqf_elim(conv)
      if !verified?(proof, @k.neg_tm(target))
        return false
      goal.hyps.each -> (h)
        t = @d.beta_norm_term(tm_subst(h[1], assignment))
        if !t.cl
          return false
        if dest_unop_op(t, OP_ALL) != nil
          proof = universal(t)
        elsif dest_binop(t, "tends_to") != nil
          law = @prover.auto_loaded_rule("tends_to.const")
          if law == nil
            return false
          proof = @k.spec(t.b, law)
        else
          proof = @d.eqt_elim(@k.compute(t, true))
        if !verified?(proof, t)
          return false
      true
    rescue unsupported
      false

  # After a proved sum expansion, try constant coefficient sequences.
  # Keep products out of index arithmetic and allow no nested summations.
  -> coefficient_term?(t, allow_sum)
    if allow_sum && dest_binop(t, "sum_below") != nil
      return small?(t.a.b) && coefficient_term?(t.b, false)
    if t.tag == :lam
      return coefficient_term?(t.b, false)
    if binop_opcode(t) == OP_MUL && ty_eq(type_of(t), ty_real)
      return coefficient_term?(t.a.b, allow_sum) && coefficient_term?(t.b, allow_sum)
    if binop_opcode(t) == OP_ADD || binop_opcode(t) == OP_SUB
      return coefficient_term?(t.a.b, allow_sum) && coefficient_term?(t.b, allow_sum)
    small?(t)

  -> coefficients(goal)
    if goal.fixes.size > 6 || goal.hyps.size > 4 || !@prover.auto_small_term?(goal.concl, [128]) ||
        !coefficient_term?(goal.concl.a.b, true) || !coefficient_term?(goal.concl.b, true)
      return nil
    fuel = [128]
    if !goal.hyps.all?(-> (h) @prover.auto_small_term?(h[1], fuel) && small?(h[1]))
      return nil
    assignment = {}
    functions = []
    one = mk_lam_raw("i", ty_nat, mk_lit(Q_ONE, ty_real))
    zero = mk_lam_raw("i", ty_nat, mk_lit(Q_ZERO, ty_real))
    goal.fixes.each -> (entry)
      v = entry[1]
      if v.ty == TY_NAT_SINGLETON
        assignment[v.vkey] = mk_nat(0)
      elsif ty_eq(v.ty, ty_fun(ty_nat, ty_real))
        functions.push(v)
        assignment[v.vkey] = one
      else
        return nil
    @branches = []
    if check(goal, assignment, false)
      return assignment
    functions.each -> (v)
      assignment[v.vkey] = zero
      if check(goal, assignment, false)
        return assignment
      assignment[v.vkey] = one
    nil

  -> counterexample(goal, limit)
    if goal.fixes.size > 6 || goal.hyps.size > 4
      return nil
    if !supported?(goal, limit)
      return nil
    assignment = {}
    indices = []
    functions = []
    goal.fixes.each -> (entry)
      v = entry[1]
      if v.ty == TY_NAT_SINGLETON
        indices.push(v)
        assignment[v.vkey] = mk_nat(0)
      elsif @prover.numeric_type?(v.ty)
        assignment[v.vkey] = @prover.model_integer(v.ty, 0)
      elsif v.ty.fun?() && v.ty.dom == TY_NAT_SINGLETON && @prover.numeric_type?(v.ty.cod)
        functions.push(v)
        assignment[v.vkey] = mk_lam_raw("i", ty_nat, @prover.model_integer(v.ty.cod, 0))
      else
        return nil
    if functions.empty?() || functions.size > 2
      return nil
    @branches = []
    ["if_neg", "if_pos"].each -> (name)
      th = @prover.auto_loaded_rule(name)
      if th != nil
        @branches.push(make_rule(@d, th, name))
    tail = limit && goal.concl.a.b.tag == :var
    functions.each -> (f)
      if limit && !tm_eq(f, tail ? goal.concl.a.b : goal.concl.a.b.b)
        next
      saved = assignment[f.vkey]
      assignment[f.vkey] = sample(f.ty.cod, tail)
      trials = tail ? [nil] : [nil] + indices
      trials.each -> (v)
        if v != nil
          assignment[v.vkey] = mk_nat(1)
        if check(goal, assignment, limit)
          return assignment
        if v != nil
          assignment[v.vkey] = mk_nat(0)
      assignment[f.vkey] = saved
    nil
