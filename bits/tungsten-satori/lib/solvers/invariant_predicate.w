# Instantiate an induction or generation principle with an invariant
# inferred from the seed. Keep the entire quantified observation: for
# example the argument tested after a bracket can differ from the one
# in the goal. For a separation goal its denial supplies the seed.
-> predicate_principle?(t)
  q = dest_unop_op(t,OP_ALL)
  q != nil && q.tag == :lam && q.ty.fun?() && q.ty.cod == TY_BOOL_SINGLETON &&
    binop_opcode(q.b) == OP_IMP

+ InvariantPredicate
  -> new(@prover)
    @d = @prover.d
    @k = @prover.k

  -> equation(t)
    q = dest_unop_op(t,OP_ALL)
    while q != nil && q.tag == :lam
      t = q.b
      q = dest_unop_op(t,OP_ALL)
    if binop_opcode(t) == OP_EQ && t.a.b.tag == :app
      return t
    nil

  # Cyclic trace laws and skew sums have no useful rewrite direction.
  # Try a linear combination of their instances before rewriting.
  -> consequence(t,guards)
    ty = type_of(t.b)
    if ty == TY_RAT_SINGLETON || ty == TY_REAL_SINGLETON || ty == TY_INT_SINGLETON
      begin
        pf = IdentityClosure.new(@prover,ty).prove(Goal.new([],[],t),guards + @equations)
        if pf != nil
          return pf
      rescue unsupported_identity
        0
    rules = guards.map(-> (th) make_rule(@d,th,"invariant"))
    simp = Simp.new(@d,rules + @laws)
    simp.step_limit = 128
    conv = simp.simp_conv(t)
    reduced = conv.concl.b
    if is_const?(reduced,"⊤")
      return @d.eqt_elim(conv)
    if binop_opcode(reduced) == OP_EQ
      a = reduced.a.b
      b = reduced.b
      return @k.eq_mp(@k.sym(conv),tm_eq(a,b) ? @k.refl(a) : @k.ring_eq(a,b))
    nil

  # Introduce just the binders and guards of one closure condition.
  # Never recurse into auto with a larger context.
  -> closure(t)
    trail = []
    guards = []
    avoid = @avoid
    while trail.size < 12
      q = dest_unop_op(t,OP_ALL)
      if q != nil && q.tag == :lam
        opened = dest_lam_fresh(q,avoid)
        trail.push([true,opened[0]])
        avoid = avoid + [opened[0]]
        t = opened[1]
      elsif binop_opcode(t) == OP_IMP
        p = t.a.b
        if equation(p) == nil
          return nil
        trail.push([false,p])
        guards.push(@k.assume(p))
        t = t.b
      else
        break
    if binop_opcode(t) != OP_EQ
      return nil
    th = consequence(t,guards)
    if th == nil
      return nil
    trail.reverse.each -> (step)
      th = step[0] ? @k.gen(step[1],th) : @k.disch(step[1],th)
    th

  -> apply_predicate(principle,x,seed,target)
    pred = mk_lam(x,seed.concl)
    th = @d.beta_norm_thm(@k.spec(pred,principle))
    used = false
    while binop_opcode(th.concl) == OP_IMP
      premise = th.concl.a.b
      if tm_eq(premise,seed.concl)
        pf = seed
        used = true
      else
        pf = closure(premise)
        if pf == nil
          return nil
      th = @k.mp(th,pf)
    if !used
      return nil
    r = make_rule(@d,th,"generated")
    mt = Matcher.new(r.pvars,r.tvs)
    if mt.m(r.th.concl,target,0) && mt.ty.empty?()
      return @k.inst(r.th,mt.pairs)
    nil

  -> propagate(seed,target)
    eq = equation(seed.concl)
    if eq == nil || !tm_eq(spine_head(eq.a.b),spine_head(target.a.b))
      return nil
    @principles.each -> (rule)
      # A required P x identifies the argument to abstract. Never
      # abstract other parameters of the same type in the observation.
      t = rule.concl.b.b
      while binop_opcode(t) == OP_IMP
        p = t.a.b
        if p.tag == :app && p.a.tag == :bnd && p.a.idx == 0 && p.b.tag == :var && tm_free_in?(p.b,seed.concl)
          begin
            result = apply_predicate(rule,p.b,seed,target)
            if result != nil
              return result
          rescue unsupported_closure
            0
        t = t.b
    nil

  -> prove(goal,hints)
    facts = @prover.hyp_thms(goal) + hints
    @avoid = goal.all_terms + hints.map(-> (th) th.concl)
    @laws = []
    @equations = []
    @principles = []
    facts.each -> (th)
      if predicate_principle?(th.concl) && @prover.auto_small_term?(th.concl,[192])
        @principles.push(th)
      elsif dest_unop_op(th.concl,OP_ALL) != nil && equation(th.concl) != nil && @prover.auto_small_term?(th.concl,[128])
        @equations.push(th)
        @laws.push(make_rule(@d,th,"closure"))
    target = goal.concl
    if @principles.empty?() || !@prover.auto_small_term?(target,[128])
      return nil
    if binop_opcode(target) == OP_EQ
      facts.each -> (seed)
        if @prover.auto_small_term?(seed.concl,[128])
          pf = propagate(seed,target)
          if pf != nil
            return pf
      return nil
    ex = dest_unop_op(target,OP_EX)
    if ex == nil || ex.tag != :lam
      return nil
    opened = dest_lam_fresh(ex,@avoid)
    eq = dest_unop_op(opened[1],OP_NOT)
    if eq == nil || equation(eq) == nil
      return nil
    denial = @k.assume(@k.neg_tm(target))
    bot = @k.not_elim(denial,@k.exists_intro(target,opened[0],@k.assume(opened[1])))
    seed = @k.gen(opened[0],@prover.classical_by_contra(eq,bot))
    facts.each -> (live)
      test = dest_unop_op(live.concl,OP_NOT)
      if test != nil && binop_opcode(test) == OP_EQ
        pf = propagate(seed,test)
        if pf != nil
          return @prover.classical_by_contra(target,@k.not_elim(live,pf))
    nil
