# Construct finite-sum equalities from the two endpoints of a recurrence.
# No enumeration and no assumption that addition on an arbitrary type commutes.
+ FiniteReindex
  ro :expanded_goal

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

  # Expose definitions returning a sum before general arithmetic expands
  # the last summand. A difference of two products can expose five sums.
  -> defined_sum(goal, hints)
    t = goal.concl
    head = spine_head(t.a.b)
    if head.tag != :const || head.op != OP_NONE || @k.defs[head.name] == nil ||
        (@k.defs[head.name].concl.search_ops & TERM_FINITE_SUM) == 0 ||
        !@prover.auto_small_term?(t, [192])
      return nil
    begin
      conv = @prover.auto_sum_alias_conv(t, [256, 12, 8])
      if conv == nil
        return nil
      c = conv.concl.b
      left = c.a.b
      if dest_binop(left, "sum_below") == nil
        return nil
      if conv.hyps.empty?() && auto_registration_error(conv.tags) == nil
        @expanded_goal = goal.with_concl(c)
      # Only enumerate the first few coefficients. The successor equation
      # and the arithmetic checker justify every literal index.
      size = left.a.b
      if binop_opcode(size) == OP_ADD && size.a.b.tag == :lit && size.b.tag == :lit
        size = @k.compute(size).concl.b
      if size.tag == :lit && size.val <= 6
        steps = rules(["sum_below_zero", "sum_below_succ"])
        steps[1].literal_patterns = true
        simp = Simp.new(@d, steps)
        simp.step_limit = 256
        expand = simp.simp_conv(c)
        conv = @k.trans(conv, expand)
        c = expand.concl.b
        if c.op == OP_TRUE
          return @d.eqt_elim(conv)
        proof = @prover.sum_ring_identity(c)
      else
        proof = @prover.auto_sum_ring(left, c.b)
        if proof == nil
          proof = prove(goal.with_concl(c), hints)
      if proof != nil
        return @k.eq_mp(@k.sym(conv), proof)
    rescue unsupported
      return nil
    nil

  # Use the two support hypotheses as alternatives. Omega must certify
  # that every other index falls in at least one vanishing range.
  -> zero_factor(factor, facts)
    if factor.tag != :app || type_of(factor.b) != TY_NAT_SINGLETON
      return nil
    facts.each -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      if q == nil || q.tag != :lam || q.ty != TY_NAT_SINGLETON ||
          binop_opcode(q.b) != OP_IMP || binop_opcode(q.b.b) != OP_EQ ||
          !@prover.auto_small_term?(q.b, [48])
        next
      eq = @k.spec(factor.b, th)
      guard = eq.concl.a.b
      if cmp_rel?(guard) && type_of(guard.b) == TY_NAT_SINGLETON &&
          tm_eq(eq.concl.b.a.b, factor) && tm_eq(eq.concl.b.b, mk_lit(Q_ZERO, ty_real))
        return eq
    nil

  -> supported_product(goal, facts)
    sum = goal.concl.a.b
    rhs = goal.concl.b
    single = binop_opcode(rhs) == OP_MUL && rhs.a.b.tag == :app && type_of(rhs.a.b.b) == TY_NAT_SINGLETON
    if !single && !tm_eq(rhs, mk_lit(Q_ZERO, ty_real))
      return nil
    law = @prover.auto_loaded_rule(single ? "sum_below.single_support.real" : "sum_below.eq_zero.real")
    if law == nil
      return nil
    law = @k.spec(sum.a.b, @k.spec(sum.b, law))
    if single
      law = @k.spec(rhs.a.b.b, law)
      inside = @prover.omega_proof(Goal.new([], [], law.concl.a.b), @bounds)
      law = @k.mp(law, inside)
    law = @d.beta_norm_thm(law)
    opened = dest_lam_fresh(law.concl.a.b.b, @avoid)
    body = opened[1]
    target = single ? body.b.b : body.b
    product = target.a.b
    if binop_opcode(product) != OP_MUL
      return nil
    a = zero_factor(product.a.b, facts)
    b = zero_factor(product.b, facts)
    if a == nil || b == nil
      return nil
    split = @k.excluded_middle(a.concl.a.b)
    bounds = @bounds + [@k.assume(body.a.b), @k.assume(split.concl.b)]
    if single
      bounds.push(@k.assume(body.b.a.b))
    second = @prover.omega_proof(Goal.new([], [], b.concl.a.b), bounds)
    yes = @prover.power_rewrite_identity(target, [@k.mp(a, @k.assume(a.concl.a.b))])
    no = @prover.power_rewrite_identity(target, [@k.mp(b, second)])
    proof = @k.disj_cases(split, yes, no)
    if single
      proof = @k.disch(body.b.a.b, proof)
    result = @k.mp(law, @k.gen(opened[0], @k.disch(body.a.b, proof)))
    if single
      return @k.trans(result, pointwise(result.concl.b, rhs, @bounds, [16]))
    result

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

  # Pointwise equality can fail for a square sum when the two orders
  # of each off-diagonal pair compensate. Try their sum once. The
  # imported symmetrization lemma accounts for the diagonal too.
  -> paired(goal, hints, left, right, index, body)
    if dest_binop(left, "sum_below") == nil || !tm_eq(left.a, right.a)
      return nil
    ty = type_of(left)
    law = @prover.auto_loaded_rule("sum_below.symmetrize."+ty.name)
    if law == nil
      return nil
    partials = []
    [body.a.b,body.b].each -> (term)
      part = @prover.collect_sum_conv(term, [12])
      if part == nil
        part = @prover.zero_sum_conv(term, left)
      if part == nil || !tm_eq(part.concl.b.a, left.a)
        return nil
      law = @k.spec(mk_lam(index,part.concl.b.b),law)
      partials.push(@d.ap_term(left.a,@k.abs_rule(index,part)))
    law = @d.beta_norm_thm(@k.spec(left.a.b,law))
    premise = law.concl.a.b
    avoid = goal.all_terms + [premise]
    hints.each -> (th) avoid = avoid + th.hyps + [th.concl]
    outer = dest_lam_fresh(premise.b,avoid)
    inner = dest_lam_fresh(outer[1].b,avoid+[outer[0]])
    eq = inner[1]
    if !@prover.auto_small_term?(eq,[256])
      return nil
    begin
      proof = @prover.sum_ring_identity(eq)
    rescue need_laws
      proof = IdentityClosure.new(@prover,ty).prove(goal.with_concl(eq),hints)
    if proof == nil
      return nil
    summed = @k.mp(law,@k.gen(outer[0],@k.gen(inner[0],proof)))
    mid = @prover.fit_concl(summed,@k.eq_tm(partials[0].concl.b,partials[1].concl.b))
    lifted = @k.trans(partials[0],@k.trans(mid,@k.sym(partials[1])))
    @prover.fit_concl(lifted,@k.eq_tm(left,right))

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
    facts = @bounds + [@k.assume(condition)]
    begin
      step = pointwise(c.a.b, c.b, facts, [16])
    rescue different
      if binop_opcode(c.a.b) == OP_MUL && binop_opcode(c.b) == OP_MUL &&
          tm_eq(spine_head(c.a.b.a.b), spine_head(c.b.b))
        swap = @prover.sum_ring_identity(@k.eq_tm(c.b, mk_apps(c.b.a.a, [c.b.b, c.b.a.b])))
        step = @k.trans(pointwise(c.a.b, swap.concl.b, facts, [16]), @k.sym(swap))
      elsif !@local_rules.empty?()
        simp = Simp.new(@d, @local_rules)
        simp.step_limit = 128
        prover = @prover
        simp.discharger = -> (guard) prover.omega_proof(Goal.new([], [], guard), facts)
        step = @d.eqt_elim(simp.simp_conv(c))
      else
        raise different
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
      product = !same && dest_binop(left, "sum_below") != nil && ty_eq(type_of(left), ty_real) &&
        left.b.tag == :lam && binop_opcode(left.b.b) == OP_MUL && goal.hyps.size + hints.size >= 2
      if !product && !parts && (!same || (t.search_ops & TERM_NAT_SUB) == 0)
        return nil
      facts = @prover.hyp_thms(goal) + hints
      @bounds = facts.select -> (th)
        cmp_rel?(th.concl) && type_of(th.concl.b) == TY_NAT_SINGLETON && @prover.auto_small_term?(th.concl, [64])
      @avoid = goal.all_terms + (hints.map -> (th) th.concl)
      if product && !parts
        return supported_product(goal, facts)
      @local_rules = []
      facts.each -> (fact)
        q = dest_unop_op(fact.concl, OP_ALL)
        if q != nil && q.tag == :lam && q.ty == TY_NAT_SINGLETON && binop_opcode(q.b) == OP_IMP &&
            binop_opcode(q.b.b) == OP_EQ && @prover.auto_small_term?(q.b, [48])
          @local_rules.push(make_rule(@d, fact, "range equality"))
      if parts
        if binop_opcode(right) == OP_ADD
          return split(left, right)
        proof = split(right, left)
        return proof == nil ? nil : @k.sym(proof)
      match_sum(left, right)
    rescue unsupported
      nil
