# Transfer limits along a forward index map and prove that a sum has
# stabilized by splitting off and checking the omitted terms.
+ TailSearch
  -> new(@prover)
    @d = @prover.d
    @k = @prover.k

  # Infer the reindexing from b n itself or a local equation on its tail.
  # The index still needs a checked lower bound, even for a direct match.
  -> limit(goal, hints)
    begin
      transfer(goal, hints)
    rescue unsupported
      nil

  -> transfer(goal, hints)
    rule = @prover.auto_loaded_rule("tends_to.of_tail_map")
    if rule == nil || goal.hyps.size + hints.size > 12 || !@prover.auto_small_term?(goal.concl, [128])
      return nil
    facts = @prover.hyp_thms(goal) + hints
    nodes = [1024]
    if !facts.all?(-> (h) @prover.auto_small_term?(h.concl, nodes))
      return nil
    avoid = goal.all_terms
    hints.each -> (h) avoid = avoid + h.hyps + [h.concl]
    n = mk_var(fresh_name("n", avoid), ty_nat)
    b = goal.concl.a.b
    limit = goal.concl.b
    value = @d.beta_norm_term(mk_app(b, n))
    sources = facts.select -> (h)
      dest_binop(h.concl, "tends_to") != nil && tm_eq(h.concl.b, limit)
    matches = [[mk_lit(0, ty_nat), @k.refl(value)]]
    growth = []
    facts.each -> (h)
      q = dest_unop_op(h.concl, OP_ALL)
      if q == nil || q.tag != :lam || q.ty != TY_NAT_SINGLETON || !@prover.auto_small_term?(q.b, [128])
        next
      if binop_opcode(q.b) == OP_LE && q.b.a.b.tag == :bnd && q.b.a.b.idx == 0
        growth.push(@k.spec(n, h))
        next
      if binop_opcode(q.b) != OP_IMP || binop_opcode(q.b.b) != OP_EQ
        next
      inst = @d.beta_norm_thm(@k.spec(n, h))
      guard = inst.concl.a.b
      if binop_opcode(guard) != OP_LE || !tm_eq(guard.b, n) || tm_free_in?(n, guard.a.b)
        next
      eq = @k.mp(inst, @k.assume(guard))
      if tm_eq(eq.concl.b, value)
        eq = @k.sym(eq)
      if tm_eq(eq.concl.a.b, value)
        matches.push([guard.a.b, eq])
    if dest_binop(limit, "sum_below") != nil
      fixed = constant_sum(value, limit, n, facts)
      if fixed != nil
        matches.push([limit.a.b, fixed])
    if matches.any?(-> (pair) tm_eq(pair[1].concl.b, limit))
      constant = @prover.auto_loaded_rule("tends_to.const")
      if constant != nil
        sources.push(@k.spec(limit, constant))
    sources.each -> (ha)
      a = ha.concl.a.b
      matches.each -> (pair)
        rhs = pair[1].concl.b
        if rhs.tag == :app && tm_eq(rhs.a, a)
          index = rhs.b
        elsif a.tag == :lam && tm_eq(@d.beta_norm_term(mk_app(a, n)), rhs)
          index = n
        else
          next
        begin
          proof = rule
          [a, b, limit, mk_lam(n, index), pair[0]].each -> (arg) proof = @k.spec(arg, proof)
          proof = @d.beta_norm_thm(@k.mp(proof, ha))
          later_for_all = dest_unop_op(proof.concl.a.b, OP_ALL)
          step = tm_instantiate(later_for_all.b, n, 0)
          guard = step.a.b
          later = growth.find(-> (h) tm_eq(h.concl, step.b))
          if later == nil
            later = @prover.omega_proof(Goal.new([], [], step.b), [@k.assume(guard)])
          proof = @k.mp(proof, @k.gen(n, @k.disch(guard, later)))
          same = @k.gen(n, @k.disch(guard, pair[1]))
          return @prover.fit_concl(@k.mp(proof, same), goal.concl)
        rescue mismatch
          0
    nil

  -> constant_sum(value, limit, n, facts)
    conv = @prover.auto_sum_alias_top(value, [128, 1, 1])
    sum = conv == nil ? value : conv.concl.b
    if dest_binop(sum, "sum_below") == nil
      return nil
    le = @k.mk_const("≤", ty_funs([ty_nat, ty_nat], ty_bool))
    guard = @k.assume(mk_apps(le, [limit.a.b, n]))
    eq = equal_sums(sum, limit, facts + [guard])
    if eq == nil || conv == nil
      return eq
    @k.trans(conv, eq)

  -> equal_sums(left, right, facts)
    if !@prover.numeric_type?(type_of(left)) || !@prover.auto_small_term?(left, [128]) ||
        !@prover.auto_small_term?(right, [128])
      return nil
    # Sum notation elaborates f to (fun i => f i). Retain both conversions
    # so callers receive the exact equality they asked for.
    lhs = @d.beta_eta_conv(left)
    rhs = @d.beta_eta_conv(right)
    f = lhs.concl.b.b
    if !tm_eq(f, rhs.concl.b.b)
      return nil
    ty = type_of(left)
    zero_value = mk_lit(ty == ty_rat || ty == ty_real ? Q_ZERO : 0, ty)
    off = facts.find -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      if q == nil || q.tag != :lam || q.ty != TY_NAT_SINGLETON || binop_opcode(q.b) != OP_IMP ||
          !@prover.auto_small_term?(q.b, [128])
        next false
      eq = @k.dest_eq(q.b.b)
      binop_opcode(q.b.a.b) == OP_LE && eq != nil && eq[0].tag == :app &&
        tm_eq(eq[0].a, f) && eq[0].b.tag == :bnd && eq[0].b.idx == 0 && tm_eq(eq[1], zero_value)
    if off == nil
      return nil
    kind = ty.name
    split = @prover.auto_loaded_rule("sum_below.split." + kind)
    zero = @prover.auto_loaded_rule("sum_below.eq_zero." + kind)
    if split == nil || zero == nil
      return nil
    bounds = facts.select -> (th)
      cmp_rel?(th.concl) && type_of(th.concl.b) == TY_NAT_SINGLETON
    [false, true].each -> (reverse)
      begin
        large = reverse ? rhs.concl.b : lhs.concl.b
        small = reverse ? lhs.concl.b : rhs.concl.b
        proof = split_sum(large, small, off, bounds, split, zero)
        return @k.trans(lhs, @k.trans(reverse ? @k.sym(proof) : proof, @k.sym(rhs)))
      rescue mismatch
        0
    nil

  # Prove n = m + (n - m) before using the split. In particular, a
  # truncated subtraction alone cannot justify dropping any terms.
  -> split_sum(large, small, off, bounds, split, zero)
    n = large.a.b
    m = small.a.b
    minus = @k.mk_const("-", ty_funs([ty_nat, ty_nat], ty_nat))
    count = mk_apps(minus, [n, m])
    [large.b, m, count].each -> (arg) split = @k.spec(arg, split)
    expanded = split.concl.a.b
    index = @prover.omega_proof(Goal.new([], [], @k.eq_tm(n, expanded.a.b)), bounds)
    rewrite = @d.ap_thm(@d.ap_term(large.a.a, index), large.b)
    tail = split.concl.b.b
    zero = @d.beta_norm_thm(@k.spec(count, @k.spec(tail.b, zero)))
    premise = dest_unop_op(zero.concl.a.b, OP_ALL)
    opened = dest_lam_fresh(premise, [large, small, off.concl] + off.hyps)
    j = opened[0]
    plus = @k.mk_const("+", ty_funs([ty_nat, ty_nat], ty_nat))
    item = @k.spec(mk_apps(plus, [m, j]), off)
    guard = @prover.omega_proof(Goal.new([], [], item.concl.a.b), [])
    terms = @k.gen(j, @k.disch(opened[1].a.b, @k.mp(item, guard)))
    empty = @k.mp(zero, terms)
    reduced = @d.ap_term(split.concl.b.a, empty)
    result = @k.trans(rewrite, @k.trans(split, reduced))
    @k.trans(result, @k.ring_eq(result.concl.b, small))

  # Turn a comparison with a convergent sequence into a uniform bound.
  # At n+N both monotonicity and the epsilon=1 tail estimate apply.
  -> bounded_by_limit(mono, comparison, limit, upper, n)
    one = mk_lit(Q_ONE, ty_real)
    eps = @k.eq_mp(@prover.proof_head_conv(limit.concl, ["∀"], 1), limit)
    witness = @k.spec(one, eps)
    witness = @k.mp(witness, @d.eqt_elim(@k.compute(witness.concl.a.b)))
    opened = dest_lam_fresh(witness.concl.b, [n, mono.concl, comparison.concl] + @avoid)
    k = opened[0]
    index = mk_apps(@k.mk_const("+", ty_funs([ty_nat, ty_nat], ty_nat)), [n, k])
    near = @k.spec(index, @k.assume(opened[1]))
    near = @k.mp(near, @prover.omega_proof(Goal.new([], [], near.concl.a.b), []))
    mono_rule = @k.eq_mp(@prover.proof_head_conv(mono.concl, ["∀"], 1), mono)
    later = @k.spec(index, @k.spec(n, mono_rule))
    later = @k.mp(later, @prover.omega_proof(Goal.new([], [], later.concl.a.b), []))
    plus = @k.mk_const("+", ty_funs([ty_real, ty_real], ty_real))
    bound = mk_apps(plus, [limit.concl.b, one])
    rule = @k.mp(@k.spec(bound, @k.spec(mono.concl.b, upper)), mono)
    target = tm_instantiate(rule.concl.a.b.b.b, n, 0)
    abs_rule = @prover.auto_loaded_rule("abs_lt.real")
    split = @k.spec(one, @k.spec(near.concl.a.b.b, abs_rule))
    below = @k.conj2(@k.eq_mp(split, near))
    proof = @prover.linarith_proof(Goal.new([], [], target), [later, @k.spec(index, comparison), below])
    @k.choose(k, witness, @k.mp(rule, @k.gen(n, proof)))

  -> monotonicity(a, facts)
    known = facts.find(-> (h) dest_unop(h.concl, "monotone_seq") != nil && tm_eq(h.concl.b, a))
    if known != nil
      return known
    f = dest_unop(a, "partial_sum")
    rule = @prover.auto_loaded_rule("partial_sum.monotone")
    if f != nil && rule != nil
      rule = @k.spec(f, rule)
      pos = facts.find(-> (h) tm_eq(h.concl, rule.concl.a.b))
      if pos != nil
        return @k.mp(rule, pos)
    nil

  # Lift a pointwise comparison once, and only when both sequences are
  # partial sums. A summability hypothesis supplies an existential limit.
  -> convergence(goal, hints)
    upper = @prover.auto_loaded_rule("monotone_seq.converges_of_upper_bound")
    if upper == nil || goal.hyps.size + hints.size > 12
      return nil
    begin
      conversion = @prover.proof_head_conv(goal.concl, ["converges"], 1)
      a = conversion == nil ? goal.concl.b : conversion.concl.b.b
      facts = @prover.hyp_thms(goal) + hints
      nodes = [512]
      @avoid = goal.all_terms
      facts.each -> (h)
        if !@prover.auto_small_term?(h.concl, nodes)
          return nil
        @avoid = @avoid + h.hyps + [h.concl]
      mono = monotonicity(a, facts)
      if mono == nil
        return nil
      n = mk_var(fresh_name("i", @avoid), ty_nat)
      lift = @prover.auto_loaded_rule("partial_sum.le_of_le")
      facts.each -> (h)
        q = dest_unop_op(h.concl, OP_ALL)
        if q == nil || q.tag != :lam || q.ty != ty_nat || binop_opcode(q.b) != OP_LE
          next
        comparison = h
        if dest_unop(a, "partial_sum") != nil && lift != nil && q.b.b.tag == :app &&
            q.b.b.b.tag == :bnd && q.b.b.b.idx == 0 && tm_closed_bound?(q.b.b.a)
          instance = @k.spec(n, @k.spec(q.b.b.a, @k.spec(a.b, lift)))
          if tm_eq(h.concl, instance.concl.a.b)
            comparison = @k.gen(n, @k.mp(instance, h))
        term = @k.spec(n, comparison).concl
        if !tm_eq(term.a.b, mk_app(a, n))
          next
        if !tm_free_in?(n, term.b)
          proof = @k.mp(@k.mp(@k.spec(term.b, @k.spec(a, upper)), mono), comparison)
        else
          proof = comparison_limit(mono, comparison, facts, n, term.b, upper)
        if proof != nil
          return conversion == nil ? proof : @k.eq_mp(@k.sym(conversion), proof)
      nil
    rescue unsupported
      nil

  -> comparison_limit(mono, comparison, facts, n, rhs, upper)
    facts.each -> (th)
      begin
        if dest_binop(th.concl, "tends_to") != nil && tm_eq(rhs, mk_app(th.concl.a.b, n))
          return bounded_by_limit(mono, comparison, th, upper, n)
        if dest_unop(th.concl, "summable") != nil || dest_unop(th.concl, "converges") != nil
          exists = @k.eq_mp(@prover.proof_head_conv(th.concl, ["∃"], 2), th)
          opened = dest_lam_fresh(exists.concl.b, @avoid + [n])
          if tm_eq(rhs, mk_app(opened[1].a.b, n))
            proof = bounded_by_limit(mono, comparison, @k.assume(opened[1]), upper, n)
            return @k.choose(opened[0], exists, proof)
      rescue mismatch
        0
    nil
