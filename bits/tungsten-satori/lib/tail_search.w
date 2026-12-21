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
