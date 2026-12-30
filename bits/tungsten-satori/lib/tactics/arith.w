# Linear/polynomial arithmetic, linarith, casts, omega, and residues.

+ Prover
  # Lift a polynomial identity through matching applications and binders.
  # A fresh variable opens both functions; eta also admits an unapplied side.
  -> ring_congruence(left, right, fuel, try_ring = true)
    if tm_eq(left, right)
      return @k.refl(left)
    fuel[0] -= 1
    if fuel[0] <= 0 || !ty_eq(type_of(left), type_of(right))
      return nil
    if left.tag == :lam || right.tag == :lam
      v = mk_var(fresh_name("x", [left, right]), type_of(left).dom)
      a = left.tag == :lam ? tm_instantiate(left.b, v, 0) : mk_app(left, v)
      b = right.tag == :lam ? tm_instantiate(right.b, v, 0) : mk_app(right, v)
      body = ring_congruence(a, b, fuel)
      if body == nil
        return nil
      return funext_proof(left, right, v, body)
    if left.tag == :app && right.tag == :app && tm_eq(spine_head(left), spine_head(right))
      head_eq = ring_congruence(left.a, right.a, fuel)
      if head_eq != nil
        arg = ring_congruence(left.b, right.b, fuel)
        if arg != nil
          return @k.mk_comb(head_eq, arg)
    if try_ring && fuel[0] > 0 && numeric_type?(type_of(left))
      begin
        recurrence_ring_cost(left, type_of(left).name, fuel)
        recurrence_ring_cost(right, type_of(right).name, fuel)
        return @k.ring_eq(left, right)
      rescue err
        return nil
    nil

  # A polynomial certificate written as a sum of scaled equality proofs.
  # Subtraction reverses an equality, so it also works over ℕ without using
  # truncated subtraction. Every leaf and coefficient is checked before use.
  -> combination_binop(op, ty, a, b)
    operator = @k.mk_const(op, ty_funs([ty, ty], ty))
    @k.mk_comb(@k.mk_comb(@k.refl(operator), a), b)

  -> combination_proof(goal, e, ty)
    if e.kind == :unop && e.s == "neg"
      return @k.sym(combination_proof(goal, e.kids[0], ty))
    if e.kind == :binop && (e.s == "+" || e.s == "-")
      a = combination_proof(goal, e.kids[0], ty)
      b = combination_proof(goal, e.kids[1], ty)
      if e.s == "-"
        b = @k.sym(b)
      return combination_binop("+", ty, a, b)
    if e.kind == :binop && e.s == "*"
      coefficient = nil
      begin
        coefficient = elab_term_ast(goal, e.kids[0], ty)
      rescue err
        0
      if coefficient != nil
        return combination_binop("*", ty, @k.refl(coefficient), combination_proof(goal, e.kids[1], ty))
      coefficient = elab_term_ast(goal, e.kids[1], ty)
      return combination_binop("*", ty, combination_proof(goal, e.kids[0], ty), @k.refl(coefficient))
    th = proof_ast(goal, e)
    th = fit_concl(th, @d.beta_eta_term(th.concl))
    eq = dest_binop(th.concl, "=")
    if eq == nil || !ty_eq(type_of(eq[0]), ty)
      fail("linear_combination: expected an equality at " + ty_show(ty))
    th

  -> tac_linear_combination(g, args)
    if args.size == 0
      return tac_ring(g)
    target = dest_binop(@d.beta_eta_term(g.goal.concl), "=")
    if target == nil || !numeric_type?(type_of(target[0]))
      fail("linear_combination: goal must be an equality over ℕ, ℤ, ℚ or ℝ")
    ty = type_of(target[0])
    th = combination_proof(g.goal, parse_expr_toks(args), ty)
    th = fit_concl(th, @d.beta_eta_term(th.concl))
    close(g, fit(g, finish_combination(target, ty, th)))

  -> finish_combination(target, ty, th)
    eq = dest_binop(th.concl, "=")
    add = @k.mk_const("+", ty_funs([ty, ty], ty))
    if ty_eq(ty, ty_nat)
      # Ring checks the proposed combination; arithmetic only cancels the
      # common additive term. It sees this certificate, not unrelated hypotheses.
      left = mk_apps(add, [target[0], eq[1]])
      right = mk_apps(add, [target[1], eq[0]])
      balanced = @k.trans(@k.ring_eq(left, right), @k.mk_comb(@k.refl(mk_app(add, target[1])), th))
      le = @k.mk_const("≤", ty_funs([ty, ty], ty_bool))
      forward = mk_apps(le, [target[0], target[1]])
      backward = mk_apps(le, [target[1], target[0]])
      a = arith_prove_core(Goal.new([], [], forward), [balanced])
      b = arith_prove_core(Goal.new([], [], backward), [balanced])
      anti = @session.lemma_at("le_antisymm", ty)
      result = @k.mp(@k.mp(@k.spec(target[1], @k.spec(target[0], anti)), a), b)
    else
      # A - B = L - R gives A = L + (B - R) = R + (B - R) = B.
      sub = @k.mk_const("-", ty_funs([ty, ty], ty))
      pad = mk_apps(sub, [target[1], eq[1]])
      shifted = combination_binop("+", ty, th, @k.refl(pad))
      ends = dest_binop(shifted.concl, "=")
      result = @k.trans(@k.trans(@k.ring_eq(target[0], ends[0]), shifted), @k.ring_eq(ends[1], target[1]))
    result

  # Natural subtraction is opaque to ring. Only expose its defining
  # equation when a bound justifies cancellation and that difference
  # actually occurs in the system.
  -> polynomial_subtractions(target, facts, bounds)
    sub = @k.mk_const("-",ty_funs([ty_nat,ty_nat],ty_nat))
    terms = target + facts.map(-> (f) f.concl)
    bounds.each -> (bound)
      if facts.size >= 8
        break
      cmp = dest_cmp_rel(bound.concl)
      if cmp == nil || cmp[0] == "=" || type_of(cmp[1]) != TY_NAT_SINGLETON
        next
      diff = mk_apps(sub,[cmp[2],cmp[1]])
      if !terms.any?(-> (t) tm_contains?(t,diff))
        next
      le = bound
      if cmp[0] == "<"
        le = @k.mp(@k.spec(cmp[2],@k.spec(cmp[1],auto_loaded_rule("le_of_lt.nat"))),bound)
      law = auto_loaded_rule("sub_add_cancel.nat")
      th = @k.mp(@k.spec(cmp[1],@k.spec(cmp[2],law)),le)
      if !facts.any?(-> (f) tm_eq(f.concl,th.concl))
        facts.push(th)

  -> auto_polynomial_equation(goal, target, hints)
    if !numeric_type?(type_of(target[0])) || goal.hyps.size + hints.size > 16
      return nil
    ty = type_of(target[0])
    available = hints + goal.hyps.map(-> (h) @k.assume(h[1]))
    facts = available.select -> (th)
      eq = @k.dest_eq(th.concl)
      eq != nil && ty_eq(type_of(eq[0]),ty)
    if ty == TY_NAT_SINGLETON && facts.size < 8
      polynomial_subtractions(target,facts,available)
    if facts.empty?() || facts.size > 8
      return nil
    begin
      proof = PolynomialReduction.new(ty).prove(self, target, facts)
      if proof != nil
        return proof
    rescue unsupported
      0
    guards = available.select(-> (th) dest_unop(th.concl,"¬") != nil)
    guards += available.select(-> (th) binop_opcode(th.concl) == OP_LT)
    if guards.empty?()
      return nil
    begin
      cross = nil
      if ty.name == "int" || ty.name == "nat"
        cross = auto_loaded_rule("eq_or_eq_of_cross_sum." + ty.name)
        if cross == nil
          return nil
      zero = mk_lit(cross == nil ? Q_ZERO : 0,ty)
      factors = []
      guards.each -> (th)
        # Strict comparisons also guard differences. Orient a zero on
        # the right and derive the disequality only during replay.
        lt = dest_binop(th.concl,"<")
        eq = lt == nil ? @k.dest_eq(th.concl.b) : (tm_eq(lt[0],zero) ? [lt[1],lt[0]] : lt)
        if eq == nil || !ty_eq(type_of(eq[0]),ty)
          next
        factor = eq[0]
        right = eq[1]
        if cross == nil && !tm_eq(right,zero)
          factor = mk_apps(@k.mk_const("-",ty_funs([ty,ty],ty)),eq)
          right = zero
        if factors.size < 4 && !factors.any?(-> (f) tm_eq(f[0],factor) && tm_eq(f[1],right))
          factors.push([factor,right,th])
      if !factors.empty?()
        return PolynomialReduction.new(ty).guarded(self,target,facts,factors,cross)
    rescue unsupported
      0
    nil

  # For integer and natural guards, the cross-sum premise is precisely
  # the scaled equality, expressed without division or subtraction.
  -> cancel_polynomial_factor(target,ty,scaled,guard,law)
    nz = guard[2]
    lt = dest_binop(nz.concl,"<")
    if lt != nil
      reverse = tm_eq(lt[0],mk_lit(law == nil ? Q_ZERO : 0,ty))
      eq = reverse ? @k.eq_tm(lt[1],lt[0]) : @k.eq_tm(lt[0],lt[1])
      bot = @k.farkas([nz,@k.assume(eq)],[Q_ONE,reverse ? Q_ONE : Q_NEG_ONE])
      nz = @k.not_intro(eq,bot)
    if law != nil
      split = @k.mp(law,scaled)
      goal = @k.eq_tm(target[0],target[1])
      impossible = @k.not_elim(nz,@k.assume(nz.concl.b))
      return @k.disj_cases(split,@k.false_elim(impossible,goal),@k.assume(goal))
    # The guard must prove the inverse law's premise.
    factor = guard[0]
    zero = @k.eq_tm(factor,guard[1])
    if !tm_eq(nz.concl.b,zero)
      eq = finish_combination(@k.dest_eq(nz.concl.b),ty,@k.assume(zero))
      nz = @k.not_intro(zero,@k.not_elim(nz,eq))
    unit = @k.mp(@k.spec(factor,@session.lemma_at("mul_inv_cancel",ty)),nz)
    inv = unit.concl.a.b.b
    product = combination_binop("*",ty,scaled,@k.refl(inv))
    diff = mk_apps(@k.mk_const("-",ty_funs([ty,ty],ty)),target)
    correction = combination_binop("*",ty,@k.sym(unit),@k.refl(diff))
    finish_combination(target,ty,combination_binop("+",ty,product,correction))

  # Select an equality from each arm. The checked cross-sum lemma is the
  # zero-product law written without subtraction, including on ℕ.
  -> polynomial_case_guards(term, out)
    if out.size == 2
      return out
    pair = dest_binop(term, "∧")
    if pair != nil
      polynomial_case_guards(pair[0], out)
      polynomial_case_guards(pair[1], out)
    else
      eq = @k.dest_eq(term)
      if eq != nil && numeric_type?(type_of(eq[0])) && !hyps_has?(out, term)
        out.push(term)
    out

  -> polynomial_case_leaf(goal, leaf, guard, hints)
    if tm_eq(leaf, guard.concl)
      return guard
    local = goal.with_concl(leaf)
    fact = find_assumption(local)
    if fact == nil
      fact = hints.find -> (th) tm_eq(th.concl, leaf)
    if fact != nil
      return fact
    if !comparison?(leaf)
      fail("polynomial cases: unresolved branch")
    facts = [guard] + hints
    begin
      return linarith_proof(local, facts)
    rescue missed
      eq = @k.dest_eq(leaf)
      if eq != nil
        proof = auto_polynomial_equation(local, eq, facts)
        if proof != nil
          return proof
      raise missed

  -> auto_polynomial_cases(goal, arms, hints)
    if goal.hyps.size + hints.size > 16 || !auto_small_term?(goal.concl, [192])
      return nil
    lefts = polynomial_case_guards(arms[0], [])
    rights = polynomial_case_guards(arms[1], [])
    lefts.each -> (left)
      a = @k.dest_eq(left)
      ty = type_of(a[0])
      rule = auto_loaded_rule("eq_or_eq_of_cross_sum." + ty.name)
      if rule == nil
        next
      rights.each -> (right)
        b = @k.dest_eq(right)
        if !ty_eq(ty, type_of(b[0]))
          next
        begin
          law = @k.spec(b[1], @k.spec(b[0], @k.spec(a[1], @k.spec(a[0], rule))))
          cross = dest_binop(law.concl, "⇒")[0]
          local = goal.with_concl(cross)
          proof = find_assumption(local)
          if proof == nil
            proof = auto_polynomial_equation(local, @k.dest_eq(cross), hints)
          if proof != nil
            split = @k.mp(law, proof)
            if !tm_eq(split.concl, @k.bin("∨", left, right))
              next
            if tm_eq(split.concl, goal.concl)
              return split
            lhs = @k.assume(left)
            rhs = @k.assume(right)
            yes = prove_conjuncts(arms[0], -> (leaf) polynomial_case_leaf(goal, leaf, lhs, hints))
            no = prove_conjuncts(arms[1], -> (leaf) polynomial_case_leaf(goal, leaf, rhs, hints))
            return @k.disj_cases(split, @k.disj1(yes, arms[1]), @k.disj2(arms[0], no))
        rescue missed
          0
    nil

  # Linear arithmetic over hypotheses and the negated goal.
  -> tac_linarith(g, args, with_casts = true)
    goal = g.goal
    extra = []
    if args.size > 0
      inner = args
      if inner[0].text == "\["
        inner = arr_sub(inner, 1, inner.size - 2)
      split_top(inner, ",").each -> (p)
        if p.size > 0
          extra.push(proof_expr(goal, p))
    # Names are needed to elaborate hints, but arithmetic uses propositions.
    # A single assumption proves every identical copy, even after splitting.
    if goal.hyps.size >= 8
      seen = {}
      unique = []
      goal.hyps.each -> (h)
        if tm_set_add?(seen, h[1])
          unique.push(h)
      if unique.size < goal.hyps.size
        goal = Goal.new(goal.fixes, unique, goal.concl)
    original = nil
    if @omega_mode
      if goal.hyps.any?(-> (h) binop_opcode(h[1]) == OP_OR) || extra.any?(-> (t) binop_opcode(t.concl) == OP_OR)
        proof = FiniteChoices.new(@d, goal.concl).prove(goal.hyps, extra)
        if proof != nil
          return close(g, proof)
      # Expose divisibility before collecting quotient/remainder constraints.
      # Use the actual definition, preserving dependencies of every hint.
      if @k.defs.has_key?("dvd")
        facts = []
        goal.hyps.each -> (h)
          if omega_dvd?(h[1])
            facts.push(@k.assume(h[1]))
        extra.each -> (th)
          if omega_dvd?(th.concl)
            facts.push(th)
        if facts.size > 0 || omega_dvd?(goal.concl)
          unfold = Simp.new(@d, [make_rule(@d, @k.defs["dvd"], "dvd")])
          facts.each -> (th)
            conv = unfold.simp_conv_opt(th.concl, 0)
            if conv != nil
              extra.push(@k.eq_mp(conv, th))
          if omega_dvd?(goal.concl)
            original = unfold.simp_conv_opt(goal.concl, 0)
            if original != nil
              goal = goal.with_concl(original.concl.b)
    solve = -> (c) linarith_leaf(goal.with_concl(c), extra, with_casts)
    begin
      proof = prove_conjuncts(goal.concl, solve)
    rescue failure
      if with_casts && binop_opcode(g.goal.concl) == OP_OR && auto_numeric_counterexample(g.goal, extra)
        note = arithmetic_feedback(g.goal, extra, @numeric_candidate)
        if note != nil
          fail(failure.to_s + "\n" + note)
      elsif @omega_mode
        note = arithmetic_feedback(g.goal, extra, @omega_candidate)
        if note != nil
          fail(failure.to_s + "\n" + note)
      raise failure
    close(g, original == nil ? proof : @k.eq_mp(@k.sym(original), proof))

  -> omega_dvd?(p)
    if p.tag != :app
      return false
    if p.a.op == OP_NOT
      return omega_dvd?(p.b)
    if p.a.tag != :app
      return false
    op = p.a.a.op
    if op == OP_AND || op == OP_OR
      return omega_dvd?(p.a.b) || omega_dvd?(p.b)
    is_const?(p.a.a, "dvd")

  -> linarith_leaf(goal, extra, with_casts)
    if goal.concl.op == OP_TRUE
      return @k.truth
    if @omega_mode && (goal.concl.search_ops & TERM_OMEGA_SPLIT) != 0 && omega_counterexample?(goal, extra)
      fail("linarith failed")
    if @nl_mode
      direct = square_certificate(goal, extra)
      if direct != nil
        return direct
      if power_counterexample?(goal, extra)
        fail("linarith failed")
    # If a cast law alone transports a known fact, keep that proof instead
    # of asking the arithmetic checker to rediscover it by normalization.
    if goal.concl.has_widening_cast? && !@nl_mode && !@omega_mode
      direct = cast_arithmetic_proof(goal, extra, true)
      if direct != nil
        return direct
    begin
      return linarith_proof(goal, extra)
    rescue e
      if with_casts
        proof = cast_arithmetic_proof(goal, extra)
        if proof != nil
          return proof
      # Like auto, explicit nlinarith can scale affine equalities by
      # factors in the target. The multiplier need not have a known sign.
      if @nl_mode && comparison?(goal.concl)
        comparisons = []
        goal.hyps.each -> (h) normalize_comparisons(@k.assume(h[1]), comparisons)
        extra.each -> (th) normalize_comparisons(th, comparisons)
        products = equality_products(goal, comparisons, [64])
        if products.size > 0
          return linarith_proof(goal, extra + products)
      raise e

  # Put comparisons in a common domain already present in the problem.
  # Every transport is a checked equivalence. In particular a natural
  # subtraction remains inside its cast and a rational need never be rounded.
  -> cast_arithmetic_proof(goal, extra, direct = false)
    if !goal.concl.has_widening_cast? && !goal.hyps.any?(-> (h) h[1].has_widening_cast?)
      if !extra.any?(-> (th) th.concl.has_widening_cast?)
        return nil
    negated = dest_unop(goal.concl, "¬")
    if negated != nil
      if direct
        return nil
      refutation = cast_arithmetic_proof(goal.with_concl(@k.false_tm), extra + [@k.assume(negated)])
      return refutation == nil ? nil : @k.not_intro(negated, refutation)
    target = dest_cmp_rel(goal.concl)
    if goal.concl.op != OP_FALSE && (target == nil || !numeric_type?(type_of(target[1])))
      return nil
    facts = []
    if direct && target != nil && target[0] == "≤" && target[1].tag == :lit
      n = field_extract_nat_cast(target[2])
      if n != nil && q_zero?(ring_lit_q(target[1], target[1].ty.name))
        nonneg = @session.theorems["zero_le.nat"]
        if nonneg != nil && nonneg.tags.empty?()
          facts.push(@k.spec(n, nonneg))
    goal.hyps.each -> (h) normalize_comparisons(@k.assume(h[1]), facts, true)
    extra.each -> (th) normalize_comparisons(th, facts, true)
    if direct && facts.empty?()
      return nil
    domain = target == nil ? TY_NAT_SINGLETON : type_of(target[1])
    facts.each -> (th)
      cmp = th.concl.a.op == OP_NOT ? th.concl.b : th.concl
      ty = type_of(cmp.a.b)
      if th.concl.has_widening_cast? && @session.elab.coercion(domain, ty) != nil
        domain = ty
    # Reuse just the cast homomorphisms. Simplifying the comparison itself
    # with the full simp set would immediately strip both casts again.
    rules = []
    ["int_of_nat", "rat_of_int", "real_of_rat"].each -> (cast)
      bucket = @session.simp_by_head[cast]
      if bucket != nil
        bucket.each -> (rule)
          if (rule.name == cast + "_add" || rule.name == cast + "_mul") && rule.th.tags.size == 0
            rules.push(rule)
    folder = Simp.new(@d, rules)
    begin
      eq = target == nil ? @k.refl(goal.concl) : comparison_at_type(goal.concl, domain, folder)
      if eq == nil
        return nil
      conclusion = eq.concl.b
      changed = !tm_eq(goal.concl, conclusion)
      if conclusion.op == OP_TRUE
        return @k.eq_mp(@k.sym(eq), @k.truth)
      # Preserve the unit gap of strict natural and integer bounds on widening.
      gaps = []
      facts.each -> (th)
        if th.concl.a.tag == :app && th.concl.a.a.op == OP_LT
          ty = type_of(th.concl.a.b)
          if ty == domain || (ty != TY_NAT_SINGLETON && ty != TY_INT_SINGLETON)
            next
          bound = integer_strengthen([th], ty)[0]
          if bound != th
            gaps.push(bound)
      lifted = []
      (facts + gaps).each -> (th)
        conv = comparison_at_type(th.concl, domain, folder)
        if conv != nil
          fact = @k.eq_mp(conv, th)
          changed = changed || !tm_eq(fact.concl, th.concl)
          if tm_eq(fact.concl, conclusion)
            return @k.eq_mp(@k.sym(eq), fact)
          lifted.push(fact)
      if direct || !changed
        return nil
      th = Prover.new(@session).linarith_proof(Goal.new(goal.fixes, [], conclusion), lifted)
      return @k.eq_mp(@k.sym(eq), th)
    rescue e
      nil

  -> comparison_at_type(term, domain, folder)
    body = dest_unop(term, "¬")
    if body != nil
      eq = comparison_at_type(body, domain, folder)
      return eq == nil ? nil : @k.mk_comb(@k.refl(term.a), eq)
    cmp = dest_cmp_rel(term)
    ty = type_of(cmp[1])
    if ty == domain
      return folder.simp_conv(term)
    if @session.elab.coercion(ty, domain) == nil
      return nil
    prefix = ty == TY_NAT_SINGLETON ? "cast_" : ty.name + "_cast_"
    suffix = {"≤" => "le", "<" => "lt", "=" => "inj"}[cmp[0]]
    lem = @session.theorems[prefix + suffix + "." + domain.name]
    if lem == nil || lem.tags.size != 0
      return nil
    eq = @k.sym(@k.spec(cmp[2], @k.spec(cmp[1], lem)))
    @k.trans(eq, folder.simp_conv(eq.concl.b))

  # Derive each leaf's negation from a single assumption ¬(P ∨ Q).
  # A disequality contributes an equality by double-negation elimination.
  # Traversal order and parenthesization do not select a privileged arm.
  -> arithmetic_denials(denial, out)
    if out.size >= 32
      return false
    p = denial.concl.b
    if binop_opcode(p) == OP_OR
      a = p.a.b
      b = p.b
      left = @k.not_intro(a, @k.not_elim(denial, @k.disj1(@k.assume(a), b)))
      if !arithmetic_denials(left, out)
        return false
      right = @k.not_intro(b, @k.not_elim(denial, @k.disj2(a, @k.assume(b))))
      return arithmetic_denials(right, out)
    if p.tag == :app && p.a.op == OP_NOT
      denial = classical_by_contra(p.b, @k.not_elim(denial, @k.assume(p)))
    out.push(denial)
    true

  -> arithmetic_refutation(goal, extra)
    c = goal.concl
    if auto_small_term?(c, [512]) && auto_has_arithmetic(c)
      denials = []
      if arithmetic_denials(@k.assume(@k.neg_tm(c)), denials)
        begin
          absurd = arith_prove(goal.with_concl(@k.false_tm), extra + denials)
          return classical_by_contra(c, absurd)
        rescue _open
          0
    nil

  -> linarith_proof(goal, extra)
    c = goal.concl
    if binop_opcode(c) == OP_OR
      # Keep a residue equation as the target for omega. Negating both
      # arms first can force unnecessary splits on the remainders.
      residue = @omega_mode && (c.search_ops & TERM_DIVMOD) != 0
      if !residue
        proof = arithmetic_refutation(goal, extra)
        if proof != nil
          return proof
      if @omega_mode
        pq = dest_binop(c, "∨")
        begin
          neg_l = @k.neg_tm(pq[0])
          rhs_th = linarith_proof(Goal.new(goal.fixes, goal.hyps + [["_not_or_l", neg_l]], pq[1]), extra)
          em = @k.excluded_middle(pq[0])
          return @k.disj_cases(em, @k.disj1(@k.assume(pq[0]), pq[1]), @k.disj2(pq[0], rhs_th))
        rescue _e
          0
        if residue
          proof = arithmetic_refutation(goal, extra)
          if proof != nil
            return proof
    e = dest_binop(c, "=")
    if e != nil && numeric_type?(type_of(e[0]))
      # prove ≤ both ways then antisymmetry
      begin
        ty = type_of(e[0])
        le = @k.mk_const("≤", ty_funs([ty, ty], ty_bool))
        a = mk_apps(le, [e[0], e[1]])
        b = mk_apps(le, [e[1], e[0]])
        t1 = arith_prove(goal.with_concl(a), extra)
        t2 = arith_prove(goal.with_concl(b), extra)
        anti = @session.lemma_at("le_antisymm", ty)
        return @k.mp(@k.mp(@k.spec(e[1], @k.spec(e[0], anti)), t1), t2)
      rescue eq_err
        if @omega_mode
          res_th = omega_residue_fallback(goal, extra)
          if res_th != nil
            return res_th
        raise eq_err
    begin
      arith_prove(goal, extra)
    rescue ord_err
      if @omega_mode
        res_th = omega_residue_fallback(goal, extra)
        if res_th != nil
          return res_th
      raise ord_err

  -> omega_residue_fallback(goal, extra)
    begin
      facts = []
      goal.hyps.each -> (h)
        facts.push(@k.assume(h[1]))
      extra.each -> (th)
        facts.push(th)
      target = literal_residue(goal.concl)
      r = auto_residue_facts(goal.concl, target, facts)
      if r != nil
        return r
      if goal.concl.op != OP_FALSE
        neg_g = @k.neg_tm(goal.concl)
        bot = auto_residue_facts(@k.false_tm, nil, facts + [@k.assume(neg_g)])
        if bot != nil
          return classical_by_contra(goal.concl, bot)
    rescue _e
      0
    nil

  -> numeric_type?(ty)
    ty.tag == :c && (ty.name == "nat" || ty.name == "int" || ty.name == "rat" || ty.name == "real")

  -> comparison?(p)
    cmp_rel?(p) && numeric_type?(type_of(p.a.b))

  -> arith_prove(goal, extra, exclusions = nil)
    c = goal.concl
    # ¬P: assume P and refute
    np = dest_unop(c, "¬")
    if np != nil
      inner = arith_prove(Goal.new(goal.fixes, goal.hyps + [["_neg", np]], @k.false_tm), extra)
      return @k.not_intro(np, inner)
    # Try the linear certificate first. Only split a disequality when the
    # unsplit facts do not suffice, retaining the proof that supplied it.
    begin
      return arith_prove_order(goal, extra)
    rescue failure
      if @split_ne.size >= 4 || extra.size >= 100
        raise failure
      # A numeric split adds only strict bounds. All its children can
      # share the same grouping of the original disequality proofs.
      if exclusions == nil
        facts = []
        goal.hyps.each -> (h)
          if numeric_disequality?(h[1]) || dest_binop(h[1], "∧") != nil
            collect_disequalities(@k.assume(h[1]), facts)
        extra.each -> (th) collect_disequalities(th, facts)
        goal_vars = {}
        tm_frees(goal.concl).each -> (v)
          goal_vars[var_key(v)] = true
        rel_facts = []
        other_facts = []
        facts.each -> (th)
          if tm_frees(th.concl).any?(-> (v) goal_vars.has_key?(var_key(v)))
            rel_facts.push(th)
          else
            other_facts.push(th)
        if !facts.empty?()
          exclusions = ArithmeticExclusions.new(self, rel_facts + other_facts)
          exclusions.collect_bounds(goal, extra)
          path = exclusions.solve_differences(goal, extra)
          if path == :counterexample
            raise failure
          if path != nil
            return path
          if exclusions.counterexample?(goal, extra)
            raise failure
          stronger = exclusions.strengthen
          direct = exclusions.finish(goal.concl)
          if direct != nil
            return direct
          if exclusions.counterexample?(goal, extra, true)
            raise failure
          if !stronger.empty?()
            extra = extra + stronger
            begin
              return arith_prove_order(goal, extra)
            rescue _miss
              0
      if exclusions != nil
        exclusions.groups.each -> (family)
          points = family.points
          if points.empty?()
            next
          key = tm_key(points[0].fact.concl)
          if !@split_ne.include?(key)
            @split_ne.push(key)
            proof = nil
            begin
              proof = exclusions.prove(points, goal, extra)
            rescue _ne_err
              0
            ensure
              @split_ne.pop
            if proof != nil
              return proof
      if @omega_mode
        or_facts = []
        goal.hyps.each -> (h)
          collect_disjunctions(@k.assume(h[1]), or_facts)
        extra.each -> (th)
          collect_disjunctions(th, or_facts)
        # Eliminate forced arms before charging the generic split budget.
        # Prove each exclusion with the linear checker alone. The surviving
        # theorem retains the disjunction and the constraints actually used.
        if @split_ne.empty?() && or_facts.size > 4 && or_facts.size <= 32
          forced = []
          remaining = []
          if !propagate_alternatives(goal, extra, or_facts, forced, remaining)
            raise failure
          if !forced.empty?()
            extra = extra + forced
            or_facts = remaining
            begin
              return arith_prove_order(goal, extra)
            rescue _open
              0
        or_facts.each -> (dth)
          key = "or:" + tm_key(dth.concl)
          if !@split_ne.include?(key)
            pq = dest_binop(dth.concl, "∨")
            @split_ne.push(key)
            ok_or = false
            left = nil
            right = nil
            begin
              left = linarith_proof(goal.add_hyp("_or_l", pq[0]), extra)
              right = linarith_proof(goal.add_hyp("_or_r", pq[1]), extra)
              ok_or = true
            rescue _or_err
              ok_or = false
            ensure
              @split_ne.pop
            if ok_or
              return @k.disj_cases(dth, left, right)
      raise failure

  # Probe only original endpoints. A feasible arm can refute a tight goal
  # right away, but only after evaluating the entire sequent. Each arm costs
  # at most one linear refutation, without recursive splitting.
  -> propagate_alternatives(goal, extra, disjunctions, forced, remaining)
    refute = goal.with_concl(@k.false_tm)
    disjunctions.each -> (dth)
      pq = dest_binop(dth.concl, "∨")
      result = nil
      i = 0
      while i < 2 && result == nil
        arm = pq[i]
        if comparison?(arm)
          begin
            absurd = arith_prove_core(refute, extra + forced + [@k.assume(arm)])
            other = @k.assume(pq[1 - i])
            impossible = @k.false_elim(absurd, other.concl)
            result = i == 0 ? @k.disj_cases(dth, impossible, other) : @k.disj_cases(dth, other, impossible)
          rescue _open
            a = arm.a.b
            b = arm.b
            v = a.tag == :var ? a : b
            value = a.tag == :lit ? a : b
            if v.tag == :var && value.tag == :lit
              choices = {}
              choices[v.vkey] = value
              if omega_counterexample?(goal, extra, choices, 128)
                return false
        i += 1
      if result == nil
        remaining.push(dth)
      else
        forced.push(result)
    true

  -> collect_disjunctions(th, out)
    if dest_binop(th.concl, "∨") != nil
      out.push(th)
    elsif dest_binop(th.concl, "∧") != nil
      collect_disjunctions(@k.conj1(th), out)
      collect_disjunctions(@k.conj2(th), out)
    0

  -> collect_disequalities(th, out)
    if numeric_disequality?(th.concl)
      out.push(th)
    elsif dest_binop(th.concl, "∧") != nil
      collect_disequalities(@k.conj1(th), out)
      collect_disequalities(@k.conj2(th), out)
    0

  -> numeric_disequality?(term)
    if term.tag != :app || term.a.op != OP_NOT
      return false
    binop_opcode(term.b) == OP_EQ && numeric_type?(type_of(term.b.a.b))

  -> arith_prove_order(goal, extra)
    c = goal.concl
    if @omega_mode && @omega_splits.size < 5
      has_facts = goal.hyps.any?(-> (h) (h[1].search_ops & TERM_OMEGA_SPLIT) != 0) || extra.any?(-> (th) (th.concl.search_ops & TERM_OMEGA_SPLIT) != 0)
      if (c.search_ops & TERM_OMEGA_SPLIT) == 0 && !has_facts
        return arith_prove_with_divmod(goal, extra)
      seen = {}
      terms = omega_candidates(goal, extra, seen, has_facts)
      if terms.empty?()
        return arith_prove_with_divmod(goal, extra)
      cases = nil
      if @omega_splits.empty?()
        # For several explicit conditionals, check for a complete
        # reduction before deriving subtotal bounds. Keep the existing
        # prelude bounds first for subtraction, abs and min/max.
        if terms.size > 1 && terms.size <= 32 && goal.hyps.size + extra.size >= terms.size && terms.all?(-> (t) omega_conditional?(t))
          cases = OmegaGuards.new(@session, goal.hyps, extra)
          cases.collect(terms)
        if cases == nil || cases.disjunction != nil || cases.left.size != terms.size
          proof = nil
          begin
            proof = omega_bound_proof(goal, extra, terms, seen)
          rescue _miss
            0
          if proof == :refuted
            fail("linarith failed")
          if proof != nil
            return proof
      if cases == nil
        cases = OmegaGuards.new(@session, goal.hyps, extra)
        cases.collect(terms)
      if !cases.left.empty?()
        @omega_splits.push(cases.assigned)
        begin
          return omega_case_proof(goal, extra, cases)
        ensure
          @omega_splits.pop
    arith_prove_with_divmod(goal, extra)

  -> omega_case_proof(goal, extra, cases)
    disj = cases.disjunction
    if disj == nil
      return omega_reduce(goal, extra, cases.left)
    p = disj.concl.a.b
    q = disj.concl.b
    left = omega_reduce(goal.add_hyp("_case_l", p), extra, cases.left)
    if !hyps_has?(left.hyps, p)
      return left
    right = omega_reduce(goal.add_hyp("_case_r", q), extra, cases.right)
    @k.disj_cases(disj, left, right)

  -> omega_reduce(goal, extra, equations)
    red = OmegaReduction.new(@k, equations)
    eq = red.convert(goal.concl)
    hyps = []
    facts = []
    goal.hyps.each -> (h)
      conv = red.convert(h[1])
      if conv == nil
        hyps.push(h)
      else
        facts.push(@k.eq_mp(conv, @k.assume(h[1])))
    extra.each -> (th) facts.push(red.reduce_fact(th))
    red.facts.each -> (th) facts.push(red.reduce_fact(th))
    target = eq == nil ? goal.concl : eq.concl.b
    begin
      proof = arith_prove(Goal.new(goal.fixes, hyps, target), facts)
    rescue failure
      # A branch can equate arguments of an opaque function, e.g.
      # b ≤ a gives (a-b)+b = a. Lift that equality through the call.
      if binop_opcode(target) != OP_LE || target.a.b.tag != :app || target.b.tag != :app || !tm_eq(spine_head(target.a.b), spine_head(target.b))
        raise failure
      hyps.each -> (h) facts.push(@k.assume(h[1]))
      bridge = auto_equal(target.a.b, target.b, facts, 8)
      if bridge == nil
        raise failure
      proof = arith_prove_core(Goal.new([], [], target), [bridge])
    eq == nil ? proof : @k.eq_mp(@k.sym(eq), proof)

  # Keep the split order stable when several facts mention the goal.
  -> prioritized_omega_facts(goal, extra)
    gvars = {}
    tm_frees(goal.concl).each -> (v)
      gvars[var_key(v)] = true
    if gvars.size == 0
      ts = []
      goal.hyps.each -> (h) ts.push(h[1])
      extra.each -> (t) ts.push(t.concl)
      return ts
    rel = []
    other = []
    hi = goal.hyps.size - 1
    while hi >= 0
      h = goal.hyps[hi]
      hi -= 1
      if (h[1].search_ops & TERM_OMEGA_SPLIT) == 0
        next
      if tm_frees(h[1]).any?(-> (v) gvars.has_key?(var_key(v)))
        rel.push(h[1])
      else
        other.push(h[1])
    ei = extra.size - 1
    while ei >= 0
      t = extra[ei]
      ei -= 1
      if (t.concl.search_ops & TERM_OMEGA_SPLIT) == 0
        next
      if tm_frees(t.concl).any?(-> (v) gvars.has_key?(var_key(v)))
        rel.push(t.concl)
      else
        other.push(t.concl)
    rel + other

  # Collect each piecewise term once, including repetitions in hints.
  # Keep the conclusion ahead of facts and the existing split order within
  # each group. The presence flag skips subtrees with no possible splits.
  -> omega_collect(t, groups, seen)
    if t.tag != :app || (t.search_ops & TERM_OMEGA_SPLIT) == 0 || !tm_set_add?(seen, t)
      return
    f = t.a
    if !already_split?(t)
      if f.op == OP_ABS && type_of(t) == TY_INT_SINGLETON
        groups[1].push(t)
      elsif f.tag == :app
        h = f.a
        if h.op == OP_SUB && type_of(t) == TY_NAT_SINGLETON
          groups[0].push(t)
        elsif h.tag == :const && (h.name == "min" || h.name == "max") && @k.defs.has_key?(h.name) && numeric_type?(type_of(t))
          groups[2].push(t)
        elsif h.tag == :app && h.a.op == OP_ITE && numeric_type?(type_of(t))
          groups[2].push(t)
    omega_collect(f, groups, seen)
    omega_collect(t.b, groups, seen)

  -> omega_candidates(goal, extra, seen, has_facts)
    terms = [[], [], []]
    omega_collect(goal.concl, terms, seen)
    out = terms[0] + terms[1] + terms[2]
    if has_facts
      facts = [[], [], []]
      prioritized_omega_facts(goal, extra).each -> (t)
        omega_collect(t, facts, seen)
      out = out + facts[0] + facts[1] + facts[2]
    out

  # Try one bounded linear certificate before branching. The subterms
  # remain opaque atoms. Prelude lemmas and checked proofs by cases
  # relate them to their operands. Missing lemmas during prelude loading or
  # an unsuccessful relaxation leave the original split search intact.
  -> omega_bound_proof(goal, extra, terms, seen)
    if (goal.concl.search_ops & TERM_OMEGA_SPLIT) == 0
      begin
        return arith_prove_core(goal, extra)
      rescue _linear
        0
    bounds = []
    first_guard = nil
    multiple = false
    terms.each -> (t)
      if bounds.size >= 64
        break
      f = t.a
      if f.op == OP_ABS
        names = ["le_abs_self", "neg_le_abs"]
      elsif f.a.op == OP_SUB
        names = ["le_sub_add", "sub_le_self"]
      elsif f.a.name == "min"
        names = ["min_le_left", "min_le_right"]
      elsif f.a.name == "max"
        # When both occur, the min bounds and the sum identity already
        # imply both max bounds. Avoid feeding redundant rows to Farkas.
        other = mk_apps(@k.mk_const("min", f.a.ty), [f.b, t.b])
        names = tm_set_has?(seen, other) ? ["min_add_max"] : ["le_max_left", "le_max_right"]
      else
        if first_guard == nil
          first_guard = omega_guard(t)
        elsif !multiple && !tm_eq(first_guard, omega_guard(t))
          multiple = true
        next
      names.each -> (name)
        rule = auto_loaded_rule(name + "." + type_of(t).name)
        if rule != nil
          if f.op != OP_ABS
            rule = @k.spec(f.b, rule)
          bounds.push(@k.spec(t.b, rule))
    if multiple
      choices = {}
      direct = OmegaSums.new(self, goal, extra).bounds(bounds, choices)
      if direct != nil
        return direct
      # The worst endpoints suggest a mixed assignment. The bounds
      # alone never establish that those choices are attainable.
      if !choices.empty?()
        values = choices.values
        mixed = values.include?(@k.false_tm) && values.include?(@k.truth_tm)
        if (mixed || values.any?(-> (v) v.tag == :lit)) && omega_counterexample?(goal, extra, choices)
          return :refuted
    if !bounds.empty?()
      return arith_prove_core(goal, extra + bounds)
    nil

  # Each active decision covers a set of structurally distinct terms.
  -> already_split?(t)
    i = 0
    while i < @omega_splits.size
      if tm_set_has?(@omega_splits[i], t)
        return true
      i += 1
    false

  # Check an explicit guard before invoking linear arithmetic. Use the
  # core solver directly so proving the guard cannot collect the same
  # quotient again, even when k itself contains a division.
  -> divisor_positive(goal, extra, ty, k)
    if k.tag == :lit && k.val <= 0
      return nil
    lt = @k.mk_const("<", ty_funs([ty, ty], TY_BOOL_SINGLETON))
    pos = mk_apps(lt, [mk_lit(0, ty), k])
    if k.tag == :lit
      return arith_prove_core(Goal.new([], [], pos), [])
    goal.hyps.each -> (h)
      if tm_eq(h[1], pos)
        return @k.assume(pos)
    extra.each -> (th)
      if tm_eq(th.concl, pos)
        return th
    begin
      Prover.new(@session).arith_prove_core(goal.with_concl(pos), extra)
    rescue e
      nil

  # Every divisor has the reconstruction identity. A positive divisor
  # also gives a bounded remainder. Share one sign proof across dividends.
  -> arith_prove_with_divmod(goal, extra)
    seen = {}
    terms = []
    collect_divmod(goal.concl, seen, terms)
    goal.hyps.each -> (h) collect_divmod(h[1], seen, terms)
    extra.each -> (t) collect_divmod(t.concl, seen, terms)
    if terms.empty?()
      return arith_prove_core(goal, extra)
    # A division-free target often follows from the original comparisons
    # alone. Avoid proving a sign and adding three rows per unrelated pair.
    if (goal.concl.search_ops & TERM_DIVMOD) == 0
      begin
        return arith_prove_core(goal, extra)
      rescue direct_error
        0
    out = []
    signs = {}
    terms.each -> (quot)
      ty = type_of(quot)
      k = quot.b
      x = quot.a.b
      dam = @session.lemma_at("div_add_mod", ty)
      if dam != nil
        out.push(@k.spec(k, @k.spec(x, dam)))
      guard = signs[k.h]
      if guard == nil || !tm_eq(guard[0], k)
        guard = [k, divisor_positive(goal, extra, ty, k)]
        signs[k.h] = guard
      if guard[1] != nil
        ["mod_nonneg", "mod_lt"].each -> (name)
          lemma = @session.lemma_at(name, ty)
          if lemma != nil
            out.push(@k.mp(@k.spec(k, @k.spec(x, lemma)), guard[1]))
    arith_prove_core(goal, extra + out)

  # Orient a literal remainder equation. For odd/even, unfold only the head
  # so the dividend keeps exactly the spelling it has in the branch fact.
  -> literal_residue(prop)
    conversion = nil
    if prop.tag == :app && (is_const?(prop.a, "odd") || is_const?(prop.a, "even"))
      head = @k.compute(prop.a)
      if head.concl.b.tag != :lam
        return nil
      applied = @d.ap_thm(head, prop.b)
      conversion = @k.trans(applied, @k.beta(applied.concl.b))
      prop = conversion.concl.b
    if (prop.search_ops & TERM_DIVMOD) == 0
      return nil
    sides = dest_binop(prop, "=")
    if sides == nil
      return nil
    reversed = sides[0].tag == :lit
    rem = reversed ? sides[1] : sides[0]
    value = reversed ? sides[0] : sides[1]
    if value.tag != :lit || rem.tag != :app || rem.a.tag != :app || rem.a.a.op != OP_MOD || rem.b.tag != :lit
      return nil
    ty = type_of(rem)
    if (ty != TY_NAT_SINGLETON && ty != TY_INT_SINGLETON) || rem.b.val <= 0
      return nil
    [rem, value, reversed, conversion]

  -> residue_from_fact(rem, source, fact, expected = nil)
    if source == nil
      return nil
    dividend = source[0].a.b
    if !tm_eq(dividend, rem.a.b)
      return nil
    modulus = source[0].b
    divisor = rem.b
    if modulus.val % divisor.val != 0 || (expected != nil && int_fmod(source[1].val, divisor.val) != expected.val)
      return nil
    begin
      equation = source[3] == nil ? fact : @k.eq_mp(source[3], fact)
      proof = source[2] ? @k.sym(equation) : equation
      if !tm_eq(modulus, divisor)
        ty = type_of(divisor)
        rule = auto_loaded_rule("mod_of_factor." + ty.name)
        if rule == nil
          return nil
        factor = mk_lit(modulus.val / divisor.val, ty)
        [dividend, modulus, divisor, factor, source[1]].each -> (arg) rule = @k.spec(arg, rule)
        # Compute the factorization and positivity guards inside the kernel.
        rule = @k.mp(rule, @d.eqt_elim(@k.compute(rule.concl.a.b)))
        if ty == TY_INT_SINGLETON
          rule = @k.mp(rule, @d.eqt_elim(@k.compute(rule.concl.a.b)))
        proof = @k.mp(rule, proof)
        proof = @k.trans(proof, @k.compute(proof.concl.b))
      sides = @k.dest_eq(proof.concl)
      if sides != nil && tm_eq(sides[0], rem) && sides[1].tag == :lit
        return proof
      nil
    rescue e
      nil

  -> finish_residue(target, proof)
    if proof == nil || !tm_eq(proof.concl, @k.eq_tm(target[0], target[1]))
      return nil
    oriented = target[2] ? @k.sym(proof) : proof
    target[3] == nil ? oriented : @k.eq_mp(@k.sym(target[3]), oriented)

  -> residue_operation(t)
    if t.tag == :app && t.a.tag == :app
      op = t.a.a.op
      if op == OP_ADD || op == OP_MUL || op == OP_POW
        return op
    OP_NONE

  # An idempotent residue survives positive powers. If the exponent might
  # vanish, the lemma also requires the residue of the zeroth power.
  -> residue_power(power, modulus, base, facts)
    if base == nil
      return nil
    ty = type_of(modulus)
    rule = auto_loaded_rule("pow_mod_idempotent." + ty.name)
    if rule == nil
      return nil
    residue = base.concl.b
    [power.a.b, modulus, residue, power.b].each -> (arg) rule = @k.spec(arg, rule)
    if ty == TY_INT_SINGLETON
      rule = @k.mp(rule, @d.eqt_elim(@k.compute(rule.concl.a.b)))
    rule = @k.mp(rule, base)
    square = @k.compute(rule.concl.a.b)
    if square.concl.b.op != OP_TRUE
      return nil
    rule = @k.mp(rule, @d.eqt_elim(square))
    initial = dest_binop(rule.concl.a.b, "⇒")
    unit = @k.compute(initial[1])
    if unit.concl.b.op == OP_TRUE
      zero_case = @d.eqt_elim(unit)
    else
      impossible = auto_arithmetic_proof(Goal.new([], [], @k.false_tm), facts + [@k.assume(initial[0])], [1])
      if impossible == nil
        return nil
      zero_case = @k.false_elim(impossible, initial[1])
    @k.mp(rule, @k.disch(initial[0], zero_case))

  # Each visited subterm yields a theorem t % k = r at the goal's modulus.
  # The fact index and node budget belong to this branch alone.
  -> residue_expression(rem, known, facts, fuel)
    if fuel[0] <= 0
      return nil
    fuel[0] -= 1
    t = rem.a.b
    if t.tag == :lit || (t.tag == :app && t.a.op == OP_NEG && t.b.tag == :lit)
      return @k.compute(rem)
    bucket = known[t.h]
    if bucket != nil
      bucket.each -> (entry)
        proof = residue_from_fact(rem, entry[0], entry[1])
        if proof != nil
          return proof
    op = residue_operation(t)
    if op == OP_POW
      base = mk_apps(rem.a.a, [t.a.b, rem.b])
      return residue_power(t, rem.b, residue_expression(base, known, facts, fuel), facts)
    if op == OP_NONE
      return nil
    modulus = rem.b
    mod_op = rem.a.a
    lhs = mk_apps(mod_op, [t.a.b, modulus])
    rhs = mk_apps(mod_op, [t.b, modulus])
    left = residue_expression(lhs, known, facts, fuel)
    if left == nil && op == OP_ADD
      return nil
    right = tm_eq(lhs, rhs) ? left : residue_expression(rhs, known, facts, fuel)
    ty = type_of(modulus)
    if left != nil && right != nil
      reduced = @k.mk_comb(@d.ap_term(t.a.a, left), right)
    else
      # One zero residue determines a product even with an unknown cofactor.
      zero = left == nil ? right : left
      if op != OP_MUL || zero == nil || zero.concl.b.val != 0
        return nil
      other = left == nil ? lhs : rhs
      law = auto_loaded_rule((left == nil ? "mul_zero." : "zero_mul.") + ty.name)
      if law == nil
        return nil
      change = left == nil ? @d.ap_term(mk_app_raw(t.a.a, lhs), right) : @d.ap_thm(@d.ap_term(t.a.a, left), rhs)
      reduced = @k.trans(change, @k.spec(other, law))
    rule = auto_loaded_rule((op == OP_ADD ? "add_mod." : "mul_mod.") + ty.name)
    if rule == nil
      return nil
    rule = @k.spec(modulus, @k.spec(t.b, @k.spec(t.a.b, rule)))
    if ty == TY_INT_SINGLETON
      rule = @k.mp(rule, @d.eqt_elim(@k.compute(rule.concl.a.b)))
    step = @d.ap_thm(@d.ap_term(mod_op, reduced), modulus)
    @k.trans(@k.trans(rule, step), @k.compute(step.concl.b))

  -> residue_expression_head?(t)
    if t.tag != :app
      return false
    residue_operation(t) != OP_NONE || (t.a.tag == :app && t.a.a.op == OP_SUB && type_of(t) == TY_INT_SINGLETON)

  # Write the dividend as c + d*q, where d divides the modulus and every
  # nonconstant coefficient. The kernel checks the reconstructed polynomial
  # and add_mul_mod before the residue can close a goal or refute a fact.
  -> polynomial_residue(source, refuting)
    rem = source[0]
    t = rem.a.b
    if !residue_expression_head?(t) || (t.search_ops & TERM_POWER) != 0
      return nil
    ty = type_of(t)
    begin
      recurrence_ring_cost(t, ty.name, [64])
      ctx = RingCtx.new(ty.name)
      poly = ring_norm(t, ty.name, ctx)
      d = rem.b.val
      poly.each -> (mid, coeff)
        if mid != 0
          d = int_gcd(d, coeff[0])
      constant = poly[0] == nil ? 0 : poly[0][0]
      r = int_fmod(constant, d)
      if refuting
        if d == 1 || r == int_fmod(source[1].val, d)
          return nil
      elsif d != rem.b.val || r != source[1].val
        return nil
      atoms = {}
      ctx.atoms.each -> (_key, entries)
        entries.each -> (entry) atoms[entry[1]] = entry[0]
      plus = @k.mk_const("+", ty_funs([ty, ty], ty))
      times = @k.mk_const("*", ty_funs([ty, ty], ty))
      quotient = mk_lit(0, ty)
      poly.each -> (mid, coeff)
        if mid != 0
          term = mk_lit(coeff[0] / d, ty)
          mono = ctx.monos[mid]
          i = 0
          while i < mono.size
            mono[i + 1].times -> term = mk_apps(times, [term, atoms[mono[i]]])
            i += 2
          quotient = mk_apps(plus, [quotient, term])
      divisor = mk_lit(d, ty)
      offset = mk_lit(constant, ty)
      law = auto_loaded_rule("add_mul_mod." + ty.name)
      if law == nil
        return nil
      law = @k.spec(divisor, @k.spec(quotient, @k.spec(offset, law)))
      if ty == TY_INT_SINGLETON
        law = @k.mp(law, @d.eqt_elim(@k.compute(law.concl.a.b)))
      rewrite = @k.ring_eq(t, mk_apps(plus, [offset, mk_apps(times, [divisor, quotient])]))
      lifted = @d.ap_thm(@d.ap_term(rem.a.a, rewrite), divisor)
      @k.trans(@k.trans(lifted, law), @k.compute(law.concl.b))
    rescue e
      nil

  # The host gcd proposes a common divisor. Each projection checks its
  # factorization, and kernel evaluation refutes the resulting literal equality.
  -> residue_conflict(source, fact, previous)
    other = previous[0]
    rem = source[0]
    if !tm_eq(rem.a.b, other[0].a.b)
      return nil
    d = int_gcd(rem.b.val, other[0].b.val)
    if d == 1 || int_fmod(source[1].val, d) == int_fmod(other[1].val, d)
      return nil
    common = mk_app_raw(rem.a, mk_lit(d, type_of(rem)))
    left = residue_from_fact(common, source, fact)
    right = residue_from_fact(common, other, previous[1])
    residue_disagreement(left, right)

  -> residue_disagreement(left, right)
    if left == nil || right == nil || tm_eq(left.concl.b, right.concl.b)
      return nil
    equality = @k.trans(@k.sym(left), right)
    @k.eq_mp(@k.compute(equality.concl), equality)

