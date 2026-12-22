# Construct finite-sum equalities from the two endpoints of a recurrence.
# No enumeration and no assumption that addition on an arbitrary type commutes.
+ FiniteReindex
  -> new(@prover)
    @k = @prover.k
    @d = @prover.d
    @session = @prover.session

  -> rules(names)
    names.map -> (name)
      th = @prover.auto_loaded_rule(name)
      if th == nil
        raise "missing sum rule " + name
      make_rule(@d, th, name)

  # Restrict a pointwise fact to the smaller domain or take the
  # new element. The list case uses membership, including repeated values.
  -> at_index(all, i, bound, list)
    inst = @k.spec(i, all)
    cond = inst.concl.a.b
    if list
      conv = Simp.new(@d, rules(["mem_cons"])).simp_conv(cond)
      p = conv.concl.b
      if p.op == OP_TRUE
        proof = @d.eqt_elim(conv)
      elsif bound != nil && binop_opcode(p) == OP_OR
        proof = @k.eq_mp(@k.sym(conv), @k.disj2(p.a.b, @k.assume(bound)))
      else
        raise "reindex: membership is unproved"
    else
      bounds = bound == nil ? [] : [@k.assume(bound)]
      proof = @prover.omega_proof(Goal.new([], [], cond), bounds)
    @k.mp(inst, proof)

  -> sum_step(t, ih, pointwise, list, addition)
    q = dest_unop_op(ih.concl.a.b, OP_ALL)
    opened = dest_lam_fresh(q, [t, ih.concl, pointwise.concl])
    i = opened[0]
    guard = opened[1].a.b
    rest = @k.gen(i, @k.disch(guard, at_index(pointwise, i, guard, list)))
    smaller = @k.mp(ih, rest)
    lhs = addition == nil ? t.a.b : t.b
    item = list ? lhs.a.b : lhs.b
    endpoint = at_index(pointwise, item.b, nil, list)
    if addition != nil
      combine = @k.spec(lhs.b, @k.spec(lhs.a.b, addition))
      return @k.mp(@k.mp(combine, endpoint), smaller)
    prefix = @d.ap_term(lhs.a.a, list ? endpoint : smaller)
    @k.mk_comb(prefix, list ? smaller : endpoint)

  # The same membership argument transports either an equality or a
  # local invariant with explicit zero and addition cases.
  -> list_closure(goal, hints)
    if goal.hyps.size + hints.size > 12 || !@prover.auto_small_term?(goal.concl, [128])
      return nil
    predicate = goal.concl.a
    facts = @prover.hyp_thms(goal) + hints
    addition = facts.find -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      q != nil && q.tag == :lam && dest_unop_op(q.b, OP_ALL) != nil &&
        @prover.auto_small_term?(th.concl, [64]) && tm_eq(spine_head(premise_conclusion(th.concl)), predicate)
    if addition == nil
      return nil
    begin
      induction(goal, true, addition, hints)
    rescue mismatch
      nil

  # Induct on the common range, reverting its dependent premise.
  -> induction(goal, list, addition = nil, hints = [])
    n = goal.concl.b.a.b
    if n.tag != :var
      return nil
    premise = goal.hyps.find -> (hyp)
      q = dest_unop_op(hyp[1], OP_ALL)
      q != nil && q.tag == :lam && binop_opcode(q.b) == OP_IMP && tm_free_in?(n, q.b.a.b) &&
        @prover.auto_small_term?(hyp[1], [128])
    if premise == nil
      return nil
    fix = goal.fixes.find(-> (v) tm_eq(v[1], n))
    if fix == nil
      return nil
    worker = Prover.new(@session)
    root = GoalRef.new(goal, nil, 0)
    worker.goals = [root]
    worker.tac_induction_impl(root, [Tok.new(:id, fix[0], 0, 0)], [], true)
    steps = list ? rules(["list_sum.nil", "list_sum.cons"]) : rules(["succ_eq_add_one.nat", "sum_below_zero", "sum_below_succ"])
    branches = worker.goals + []
    branches.each -> (ref)
      simp = Simp.new(@d, steps)
      simp.step_limit = 256
      conv = simp.simp_conv(ref.goal.concl)
      t = conv.concl.b
      if t.op == OP_TRUE
        proof = @d.eqt_elim(conv)
      else
        facts = worker.hyp_thms(ref.goal)
        step = (facts + hints).find(-> (h) tm_eq(h.concl, t))
        if step == nil
          ih = facts.find(-> (h) binop_opcode(h.concl) == OP_IMP && dest_unop_op(h.concl.a.b, OP_ALL) != nil)
          local = ref.goal.hyp(premise[0])
          if ih == nil || local == nil
            return nil
          pointwise = @k.eq_mp(simp.simp_conv(local), @k.assume(local))
          step = sum_step(t, ih, pointwise, list, addition)
        proof = @k.eq_mp(@k.sym(conv), @prover.fit_concl(step, t))
      worker.close(ref, worker.fit(ref, proof))
    worker.fit(root, root.thm)

  # Prove the reversal for a fresh function, so the actual summand
  # may itself depend on the upper bound. At k+1 take the first term
  # on the reflected side and the last on the forward side.
  -> reversal(sum)
    ty = type_of(sum)
    first = @prover.auto_loaded_rule("sum_below.succ_front." + ty.name)
    induction = @prover.auto_loaded_rule("nat.induct")
    if first == nil || induction == nil
      return nil
    f = mk_var("f", ty_fun(ty_nat, ty))
    n = mk_var("n", ty_nat)
    i = mk_var("i", ty_nat)
    minus = @k.mk_const("-", ty_funs([ty_nat, ty_nat], ty_nat))
    index = mk_apps(minus, [mk_apps(minus, [n, mk_nat(1)]), i])
    op = mk_app(sum.a.a, n)
    reflected = mk_lam(i, mk_app(f, index))
    pred = mk_lam(n, @k.eq_tm(mk_app(op, reflected), mk_app(op, f)))
    induction = @d.beta_norm_thm(@k.spec(pred, induction))
    base = Simp.new(@d, rules(["sum_below_zero"])).simp_conv(induction.concl.a.b)
    induction = @k.mp(induction, @d.eqt_elim(base))
    step = dest_lam_fresh(induction.concl.a.b.b, [f])
    k = step[0]
    ih = @k.assume(step[1].a.b)
    target = step[1].b
    front = @d.beta_norm_thm(@k.spec(k, @k.spec(target.a.b.b, first)))
    simp = Simp.new(@d, rules(["add_sub_cancel.nat", "sub_zero.nat", "sub_succ_right.nat"]) +
      [make_rule(@d, ih, "reversed prefix")])
    simp.step_limit = 256
    left = @k.trans(front, simp.simp_conv(front.concl.b))
    right = Simp.new(@d, rules(["sum_below_succ"])).simp_conv(target.b)
    # The successor law uses (fun i => f i) for the shorter sum.
    right = @k.trans(right, @d.beta_eta_conv(right.concl.b))
    commute = @k.ring_eq(left.concl.b, right.concl.b)
    proof = @k.trans(left, @k.trans(commute, @k.sym(right)))
    all = @k.mp(induction, @k.gen(k, @k.disch(ih.concl, proof)))
    @d.beta_norm_thm(@k.spec(sum.a.b, @k.spec(sum.b, @k.gen(f, all))))

  # Compare the actual applications under i < n. In particular, moving
  # an offset across truncated subtraction needs this range hypothesis.
  -> pointwise(left, right, facts, fuel)
    if tm_eq(left, right)
      return @k.refl(left)
    fuel[0] -= 1
    if fuel[0] < 0
      raise "reindex: term limit"
    if type_of(left) == TY_NAT_SINGLETON && (left.tag != :app || right.tag != :app ||
        spine_head(left).op != OP_NONE || !tm_eq(spine_head(left), spine_head(right)))
      return @prover.omega_proof(Goal.new([], [], @k.eq_tm(left, right)), facts)
    if left.tag != :app || right.tag != :app || !ty_eq(type_of(left.a), type_of(right.a))
      raise "reindex: incompatible summands"
    head = pointwise(left.a, right.a, facts, fuel)
    @k.mk_comb(head, pointwise(left.b, right.b, facts, fuel))

  -> same_range(left, right)
    if tm_eq(left, right)
      return @k.refl(left)
    if !tm_eq(left.a, right.a)
      raise "reindex: unequal ranges"
    th = @prover.auto_loaded_rule("sum_below.congr")
    if th == nil
      raise "reindex: missing range congruence"
    types = {}
    ty_match(th.concl.b.ty, type_of(left.b), types)
    th = @k.inst_type(th, types)
    [left.b, right.b, left.a.b].each -> (v) th = @k.spec(v, th)
    opened = dest_lam_fresh(th.concl.a.b.b, [left, right] + @avoid)
    condition = opened[1].a.b
    body = opened[1].b
    norm = @d.beta_eta_conv(body)
    c = norm.concl.b
    step = pointwise(c.a.b, c.b, @bounds + [@k.assume(condition)], [16])
    proof = @k.gen(opened[0], @k.disch(condition, @k.eq_mp(@k.sym(norm), step)))
    @k.mp(th, proof)

  -> match_sum(left, right)
    if tm_eq(left, right)
      return @k.refl(left)
    reflected = (left.b.search_ops & TERM_NAT_SUB) != 0
    other = (right.b.search_ops & TERM_NAT_SUB) != 0
    if !reflected && !other
      return same_range(left, right)
    if reflected && other
      begin
        return same_range(left, right)
      rescue different_indices
        0
    rev = reversal(reflected ? right : left)
    if rev == nil
      return nil
    aligned = same_range(reflected ? left : right, rev.concl.a.b)
    proof = @k.trans(aligned, rev)
    reflected ? proof : @k.sym(proof)

  # Infer the cut from the lengths of the proposed pieces, never from
  # an unguarded subtraction. Each piece may count in either direction.
  -> split(whole, parts)
    if dest_binop(whole, "sum_below") == nil || binop_opcode(parts) != OP_ADD ||
        dest_binop(parts.a.b, "sum_below") == nil || dest_binop(parts.b, "sum_below") == nil
      return nil
    rule = @prover.auto_loaded_rule("sum_below.split." + type_of(whole).name)
    if rule == nil
      return nil
    [false, true].each -> (swap)
      begin
        a = swap ? parts.b : parts.a.b
        b = swap ? parts.a.b : parts.b
        step = @k.spec(b.a.b, @k.spec(a.a.b, @k.spec(whole.b, rule)))
        total = step.concl.a.b.a.b
        size = pointwise(whole.a.b, total, @bounds, [8])
        before = @d.ap_thm(@d.ap_term(whole.a.a, size), whole.b)
        cut = step.concl.b
        front = match_sum(cut.a.b, a)
        tail = match_sum(cut.b, b)
        if front == nil || tail == nil
          next
        after = @k.mk_comb(@d.ap_term(cut.a.a, front), tail)
        if swap
          after = @k.trans(after, @k.ring_eq(after.concl.b, parts))
        return @k.trans(before, @k.trans(step, after))
      rescue mismatch
        0
    nil

  # A local map with a proved range and inverse is another way to
  # reindex. Collect candidates from range premises, then check all four
  # premises on the actual maps, in the same direction as the summand.
  -> permutation(left, right, facts)
    maps = []
    facts.each -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      if q == nil || q.tag != :lam || q.ty != TY_NAT_SINGLETON || binop_opcode(q.b) != OP_IMP ||
          binop_opcode(q.b.b) != OP_LT || !@prover.auto_small_term?(th.concl, [64])
        next
      value = q.b.b.a.b
      guard = q.b.a.b
      if binop_opcode(guard) == OP_LT && guard.a.b.tag == :bnd && guard.a.b.idx == 0 &&
          value.tag == :app && value.b.tag == :bnd && value.b.idx == 0 && tm_closed_bound?(value.a) &&
          ty_eq(type_of(value.a), ty_fun(ty_nat, ty_nat))
        maps.push([value.a, guard.b, q.b.b.b, th])
    if maps.empty?() || maps.size > 4
      return nil
    ty = type_of(left)
    single = @prover.auto_loaded_rule("sum_below.single." + ty.name)
    swap = @prover.auto_loaded_rule("sum_below.swap." + ty.name)
    rule = @prover.auto_loaded_rule("sum_below.reindex_of_inverse")
    if rule == nil || single == nil || swap == nil
      return nil
    types = {}
    ty_match(rule.concl.b.ty, type_of(right.b), types)
    rule = @k.inst_type(rule, types)
    [false, true].each -> (reverse)
      a = reverse ? right : left
      b = reverse ? left : right
      maps.each -> (p)
        if !tm_eq(p[1], a.a.b) || !tm_eq(p[2], b.a.b) || !tm_contains?(a.b, p[0])
          next
        maps.each -> (q)
          if !tm_eq(q[1], p[2]) || !tm_eq(q[2], p[1])
            next
          proof = rule
          [b.b, p[0], q[0], a.a.b, b.a.b].each -> (arg) proof = @k.spec(arg, proof)
          proof = @k.mp(@k.mp(proof, single), swap)
          proof = @k.mp(@k.mp(proof, p[3]), q[3])
          undo = facts.find(-> (fact) tm_eq(fact.concl, proof.concl.a.b))
          redo = facts.find(-> (fact) tm_eq(fact.concl, proof.concl.b.a.b))
          if undo == nil || redo == nil
            next
          proof = @k.mp(@k.mp(proof, undo), redo)
          result = @prover.try_eta_fit(proof, @k.eq_tm(a, b))
          if result != nil
            return reverse ? @k.sym(result) : result
    nil

  -> prove(goal, hints)
    t = goal.concl
    if hints.size + goal.hyps.size > 8 || !@prover.auto_small_term?(t, [160])
      return nil
    left = t.a.b
    right = t.b
    list = dest_binop(left, "sum_list") != nil
    same = (list || dest_binop(left, "sum_below") != nil) && right.tag == :app && tm_eq(left.a, right.a)
    parts = binop_opcode(left) == OP_ADD || binop_opcode(right) == OP_ADD
    begin
      # A mapped list and its source share an induction variable. The
      # same argument identifies sum_list with the ordinary list sum.
      if list && !same && (dest_unop(right, "sum") != nil || (dest_binop(right, "sum_list") != nil &&
          (dest_binop(left.a.b, "map") != nil || dest_binop(right.a.b, "map") != nil)))
        return StructuralInduction.new(@prover).prove(goal, hints)
      if same && @session.theorems[list ? "list_sum.congr" : "sum_below.congr"] == nil
        return induction(goal, list)
      if list || !@prover.numeric_type?(type_of(left))
        return nil
      if goal.hyps.size + hints.size >= 2 && dest_binop(left, "sum_below") != nil && dest_binop(right, "sum_below") != nil
        proof = permutation(left, right, @prover.hyp_thms(goal) + hints)
        if proof != nil
          return proof
      if !parts && (!same || (t.search_ops & TERM_NAT_SUB) == 0)
        return nil
      @bounds = (@prover.hyp_thms(goal) + hints).select -> (th)
        cmp_rel?(th.concl) && type_of(th.concl.b) == TY_NAT_SINGLETON && @prover.auto_small_term?(th.concl, [64])
      @avoid = goal.all_terms + (hints.map -> (th) th.concl)
      if parts
        if binop_opcode(right) == OP_ADD
          return split(left, right)
        proof = split(right, left)
        return proof == nil ? nil : @k.sym(proof)
      match_sum(left, right)
    rescue unsupported
      nil
