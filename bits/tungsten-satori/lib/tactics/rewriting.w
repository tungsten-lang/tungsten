# Rewriting, simp, unfold, decide, norm_num, and ring entrypoints.

+ Prover
  # rw [h1, ← h2, foo a] (at h | at *)?
  -> tac_rw(g, args)
    at = find_top(args, "at", 0)
    targets = [nil]
    everywhere = false
    rs = args
    if at >= 0
      # `rw [...] at h1 h2 ⊢` rewrites every listed hypothesis (and the goal for ⊢); `at *` rewrites all
      targets = []
      if at + 2 == args.size && args[at + 1].text == "*"
        everywhere = true
      else
        k = at + 1
        while k < args.size
          if args[k].text == "⊢"
            targets.push(nil)
          else
            targets.push(args[k].text)
          k += 1
      rs = arr_sub(args, 0, at)
    if rs.size > 0 && rs[0].text == "\["
      rs = arr_sub(rs, 1, rs.size - 2)
    cur = g
    if everywhere
      split_top(rs, ",").each -> (r)
        rtoks = r
        rev = false
        if rtoks.size > 0 && (rtoks[0].text == "←" || rtoks[0].text == "<-")
          rev = true
          rtoks = arr_sub(rtoks, 1, rtoks.size - 1)
        self_hyp = (rtoks.size == 1 && cur.goal.hyp(rtoks[0].text) != nil) ? rtoks[0].text : nil
        by_asts = []
        base_goal = cur.goal
        th = rule_theorem(base_goal, rtoks, by_asts)
        if rev
          th = sym_rule(th)
        rule = make_rule(@d, th, "rw")
        any_hit = false
        hs = []
        cur.goal.hyps.each -> (h)
          if h[0] != self_hyp
            hs.push(h[0])
        hs.push(nil)
        hs.each -> (th_name)
          term = th_name == nil ? cur.goal.concl : hyp_or_fail(cur.goal, th_name)
          eqth = rewrite_once(rule, term, cur.goal, by_asts)
          if eqth != nil
            any_hit = true
            rhs = dest_binop(eqth.concl, "=")[1]
            if (rhs.search_ops & TERM_LAMBDA) != 0
              bconv = @d.beta_norm_opt(rhs)
              if bconv != nil
                eqth = @k.trans(eqth, bconv)
                rhs = dest_binop(eqth.concl, "=")[1]
            if th_name == nil
              cur = refine(cur, [cur.goal.with_concl(rhs)], ->(ts) @k.eq_mp(@k.sym(eqth), ts[0]))[0]
            else
              old = hyp_or_fail(cur.goal, th_name)
              ng = cur.goal.without_hyp(th_name).add_hyp(th_name, rhs)
              cur = refine(cur, [ng], ->(ts) @d.prove_hyp(@k.eq_mp(eqth, @k.assume(old)), ts[0]))[0]
        if !any_hit
          fail("rw: pattern " + tm_show(rule.lhs) + " not found")
    else
      targets.each -> (target_h)
        split_top(rs, ",").each -> (r)
          cur = rw_one(cur, r, target_h)
    # close goals of the form a = a or True
    begin
      c = cur.goal.concl
      e = dest_binop(c, "=")
      if (e != nil && tm_eq(e[0], e[1])) || is_const?(c, "⊤")
        tac_trivial(cur)
      elsif e != nil
        th = try_eta_fit(@k.refl(e[0]), c)
        if th != nil
          close(cur, th)
    rescue e
      0
    cur

  -> rw_one(g, rtoks, target_h)
    goal = g.goal
    rev = false
    if rtoks[0].text == "←" || rtoks[0].text == "<-"
      rev = true
      rtoks = arr_sub(rtoks, 1, rtoks.size - 1)
    by_asts = []
    th = rule_theorem(goal, rtoks, by_asts)
    if rev
      th = sym_rule(th)
    rule = make_rule(@d, th, "rw")
    term = goal.concl
    if target_h != nil
      term = hyp_or_fail(goal, target_h)
    eqth = rewrite_once(rule, term, goal, by_asts)
    if eqth == nil
      fail("rw: pattern " + tm_show(rule.lhs) + " not found")
    rhs = dest_binop(eqth.concl, "=")[1]
    if (rhs.search_ops & TERM_LAMBDA) != 0
      bconv = @d.beta_norm_opt(rhs)
      if bconv != nil
        eqth = @k.trans(eqth, bconv)
        rhs = dest_binop(eqth.concl, "=")[1]
    if target_h == nil
      refine(g, [goal.with_concl(rhs)], ->(ts) @k.eq_mp(@k.sym(eqth), ts[0]))[0]
    else
      old = hyp_or_fail(goal, target_h)
      ng = goal.without_hyp(target_h).add_hyp(target_h, rhs)
      refine(g, [ng], ->(ts) @d.prove_hyp(@k.eq_mp(eqth, @k.assume(old)), ts[0]))[0]

  -> rule_theorem(goal, toks, deferred_rw_by = nil)
    e = parse_expr_toks(toks)
    if e.kind == :id
      th = lookup_proof(goal, e.s)
      if th == nil
        fail("unknown rule '" + e.s + "'")
      return th
    proj_sp = extract_projected_thm(goal, e)
    if proj_sp != nil && proj_sp[2]
      return instantiate_to(goal, proj_sp[0], proj_sp[1], nil, true, [], false, deferred_rw_by)[0]
    hd = @session.elab.ast_spine(e)[0]
    if hd.kind != :id
      return proof_ast(goal, e, nil)
    base = lookup_proof(goal, hd.s)
    if base == nil
      fail("unknown rule '" + hd.s + "'")
    r = instantiate_to(goal, base, shape_thm_args(goal, hd.s, @session.elab.ast_spine(e)[1]), nil, true, [], false, deferred_rw_by, hyp_names_for(goal, hd.s))
    r[0]

  -> sym_rule(th)
    # ∀xs. c → l = r  ~>  ∀xs. c → r = l
    t = @d.spec_all(th)
    vars = tm_frees(t.concl)
    c = t.concl
    conds = []
    while dest_binop(c, "⇒") != nil
      pq = dest_binop(c, "⇒")
      conds.push(pq[0])
      c = pq[1]
    u = t
    conds.each -> (p)
      u = @k.mp(u, @k.assume(p))
    if dest_binop(u.concl, "=") == nil
      fail("← needs an equation")
    u = @k.sym(u)
    i = conds.size - 1
    while i >= 0
      u = @k.disch(conds[i], u)
      i -= 1
    gen_free(u, t, th)

  -> gen_free(u, t, th)
    out = u
    fv = []
    # variables already free in the original rule (an instantiation such as `← sqa b`) stay fixed
    pre = {}
    tm_frees(th.concl).each -> (v)
      pre[var_key(v)] = true
    tm_frees(u.concl).each -> (v)
      inhyp = false
      u.hyps.each -> (h)
        if tm_free_in?(v, h)
          inhyp = true
      if !inhyp && !pre.has_key?(var_key(v))
        fv.push(v)
    i = fv.size - 1
    while i >= 0
      out = @k.gen(fv[i], out)
      i -= 1
    out

  -> attach_rw_by_tactics(rule, goal, by_asts)
    if by_asts == nil || by_asts.size == 0
      rule.cond_tactics = nil
      return
    prover = self
    tacs = Array.new(by_asts.size)
    i = 0
    while i < by_asts.size
      ba = by_asts[i]
      if ba != nil
        tacs[i] = ->(cond_tm)
          res_th = nil
          begin
            res_th = prover.proof_ast(goal, ba, cond_tm)
          rescue _e
            res_th = nil
          res_th
      i += 1
    rule.cond_tactics = tacs

  # Rewrites all occurrences of the first instance of the rule found in term
  # (including beneath λ/∀/∃/∑ binders using @k.abs_rule).
  -> rewrite_once(rule, term, goal, by_asts = nil)
    s = Simp.new(@d, [rule])
    s.hyp_rules = hyp_thms(goal)
    s.infer_conditions = true
    attach_rw_by_tactics(rule, goal, by_asts)
    inst = find_instance_with_simp(s, rule, term)
    if inst != nil
      lhs = dest_binop(inst.concl, "=")[0]
      conv = replace_conv_opt(term, lhs, inst)
      if conv == nil
        return @k.refl(term)
      return conv
    if (term.search_ops & TERM_LAMBDA) != 0
      avoid = [term, rule.th.concl] + rule.th.hyps + goal.all_terms
      return rewrite_under_binders_opt(rule, term, goal, by_asts, avoid)
    nil

  -> rewrite_under_binders_opt(rule, t, goal, by_asts, avoid)
    case t.tag
    when :app
      if (t.a.search_ops & TERM_LAMBDA) != 0
        a = rewrite_under_binders_opt(rule, t.a, goal, by_asts, avoid)
        if a != nil
          return @k.mk_comb(a, @k.refl(t.b))
      if (t.b.search_ops & TERM_LAMBDA) != 0
        b = rewrite_under_binders_opt(rule, t.b, goal, by_asts, avoid)
        if b != nil
          return @k.mk_comb(@k.refl(t.a), b)
      nil
    when :lam
      p = dest_lam_fresh(t, avoid)
      v = p[0]
      body = p[1]
      sub_goal = goal.add_fix(v.name, v)
      inner = rewrite_once(rule, body, sub_goal, by_asts)
      if inner == nil
        return nil
      bad = false
      inner.hyps.each -> (h)
        if tm_free_in?(v, h)
          bad = true
      if bad
        return nil
      return @k.abs_rule(v, inner)
    nil

  -> find_instance_with_simp(s, rule, t)
    # Search beneath binders too, but never instantiate a rule with a loose
    # de Bruijn index. Closed subterms there (such as a free variable) are safe.
    if tm_closed_bound?(t)
      th = s.apply_rule(rule, t, 0)
      if th != nil
        return th
    case t.tag
    when :app
      r = find_instance_with_simp(s, rule, t.a)
      if r != nil
        return r
      return find_instance_with_simp(s, rule, t.b)
    when :lam
      return find_instance_with_simp(s, rule, t.b)
    nil

  # Returns nil when lhs does not occur in t, else ⊢ t = t[rhs/lhs].
  -> replace_conv_opt(t, lhs, eqth)
    if tm_eq(t, lhs)
      return eqth
    case t.tag
    when :app
      a = replace_conv_opt(t.a, lhs, eqth)
      b = replace_conv_opt(t.b, lhs, eqth)
      if a == nil && b == nil
        return nil
      ath = a == nil ? @k.refl(t.a) : a
      bth = b == nil ? @k.refl(t.b) : b
      return @k.mk_comb(ath, bth)
    when :lam
      p = dest_lam_fresh(t, [t, eqth.concl] + eqth.hyps)
      inner = replace_conv_opt(p[1], lhs, eqth)
      if inner == nil
        return nil
      bad = false
      inner.hyps.each -> (h)
        if tm_free_in?(p[0], h)
          bad = true
      if bad
        return nil
      return @k.abs_rule(p[0], inner)
    nil

  -> replace_conv(t, lhs, eqth)
    conv = replace_conv_opt(t, lhs, eqth)
    if conv == nil
      return @k.refl(t)
    conv

  -> hyp_thms(goal)
    out = Array.new(goal.hyps.size)
    i = 0
    while i < goal.hyps.size
      out[i] = @k.assume(goal.hyps[i][1])
      i += 1
    out

  -> named_equation(eqth, name)
    @d.named_equation(eqth,name)

  # An equation like a = f a reintroduces its own redex on every descent.
  # Orient automatically collected equations toward the contained term.
  # Explicit rewrites keep the direction the user supplied.
  -> automatic_simp_rule(th, name, rewrite_head = true)
    rule = make_rule(@d, th, name, rewrite_head)
    if rule.is_eq && !tm_eq(rule.rhs, rule.lhs) && tm_contains?(rule.rhs, rule.lhs)
      return make_rule(@d, sym_rule(th), name, rewrite_head)
    rule

  -> simp_extra_rules_from(goal, toks)
    rules = []
    if toks.size > 0
      inner = toks
      if inner[0].text == "\["
        inner = arr_sub(inner, 1, inner.size - 2)
      split_top(inner, ",").each -> (r)
        if r.size > 0
          if r[0].text == "*"
            goal.hyps.each -> (h)
              rules.push(automatic_simp_rule(@k.assume(h[1]), h[0]))
          else
            rev = false
            if r[0].text == "←"
              rev = true
              r = arr_sub(r, 1, r.size - 1)
            nm = r[0].text
            res_nm = @session.elab.resolve_const_name(nm)
            if r.size == 1 && @session.k.defs.has_key?(res_nm)
              rules.push(@d.definition_rule(res_nm, false))
              @session.eqns_of(res_nm).each -> (eqth)
                rules.push(named_equation(eqth, res_nm))
            else
              by_asts = []
              th = rule_theorem(goal, r, by_asts)
              if rev
                th = sym_rule(th)
              rl = make_rule(@d, th, nm)
              attach_rw_by_tactics(rl, goal, by_asts)
              rules.push(rl)
    rules

  -> goal_simplifier(goal, rs, all = false)
    only = false
    if rs.size > 0 && rs[0].text == "only"
      only = true
      rs = arr_sub(rs, 1, rs.size - 1)
    rules = simp_extra_rules_from(goal, rs)
    if all
      goal.hyps.each -> (h)
        rules.push(automatic_simp_rule(@k.assume(h[1]), h[0]))
    s = only ? Simp.new(@d, rules) : Simp.new(@d, rules, @session.simp_by_head, @session.simp_general)
    if only && !all
      s.index_definitions(rules)
    s.hyp_rules = hyp_thms(goal)
    prover = self
    s.discharger = ->(c) prover.try_arith_discharge(goal, c)
    s

  -> tac_simpa(g, args)
    goal = g.goal
    using = find_top(args, "using", 0)
    rs = using < 0 ? args : arr_sub(args, 0, using)
    if find_top(rs, "at", 0) >= 0
      fail("simpa closes the goal; use simp for hypothesis locations")
    th = nil
    if using >= 0
      if using + 1 == args.size
        fail("simpa: expected a proof after 'using'")
      # Check the supplied proof even when simplification could close the goal alone.
      th = proof_expr(goal, arr_sub(args, using + 1, args.size - using - 1))
    s = goal_simplifier(goal, rs)
    goal_eq = s.simp_conv(goal.concl, 0)
    target = dest_binop(goal_eq.concl, "=")[1]
    if th != nil
      source_eq = goal_simplifier(goal, rs).simp_conv(th.concl, 0)
      th = @k.eq_mp(source_eq, th)
      th = instantiate_to(goal, th, [], target, false)[0]
      th = fit_concl(th, target)
    elsif target.op == OP_TRUE
      th = @k.truth
    else
      th = find_assumption(goal.with_concl(target))
      if th == nil
        fail("simpa did not close the goal: " + tm_show(target))
    close(g, fit(g, @k.eq_mp(@k.sym(goal_eq), th)))

  -> tac_simp(g, args, all)
    goal = g.goal
    at = find_top(args, "at", 0)
    rs = args
    targets = [nil]
    everywhere = false
    if at >= 0
      rs = arr_sub(args, 0, at)
      locations = arr_sub(args, at + 1, args.size - at - 1)
      if locations.size == 0
        fail("simp: expected a location after 'at'")
      targets = []
      if locations.any?(-> (t) t.text == "*")
        if locations.size != 1
          fail("simp: '*' already selects every hypothesis and the goal")
        everywhere = true
        goal.hyps.each -> (h) targets.push(h[0])
        targets.push(nil)
      else
        locations.each -> (t)
          if t.text == "⊢"
            targets.push(nil)
          else
            hyp_or_fail(goal, t.text)
            targets.push(t.text)
    # Resolve rules before rewriting hypotheses that may supply those rules.
    s = goal_simplifier(goal, rs, all)
    cur = g
    targets.each -> (target)
      r = simp_at_goal(cur, s, target, everywhere)
      if r.size == 0 || r[0].thm != nil
        return []
      cur = r[0]
    [cur]

  -> simp_at_goal(g, s, target_h = nil, allow_unchanged = false)
    goal = g.goal
    if target_h != nil
      old = hyp_or_fail(goal, target_h)
      if is_const?(old, "⊥")
        return close(g, @k.false_elim(@k.assume(old), goal.concl))
      eqth = s.simp_conv_opt(old, 0)
      if eqth == nil
        return [g]
      newp = dest_binop(eqth.concl, "=")[1]
      if newp.op == OP_FALSE
        f = @k.eq_mp(eqth, @k.assume(old))
        return close(g, @k.false_elim(f, goal.concl))
      ng = goal.without_hyp(target_h).add_hyp(target_h, newp)
      return refine(g, [ng], ->(ts) @d.prove_hyp(@k.eq_mp(eqth, @k.assume(old)), ts[0]))
    eqth = s.simp_conv_opt(goal.concl, 0)
    if eqth == nil
      th = find_assumption(goal)
      if th != nil
        return close(g, th)
      if allow_unchanged
        return [g]
      fail("simp made no progress")
    rhs = dest_binop(eqth.concl, "=")[1]
    if rhs.op == OP_TRUE
      return close(g, @d.eqt_elim(eqth))
    if tm_eq(rhs, goal.concl)
      th = find_assumption(goal)
      if th != nil
        return close(g, th)
      if allow_unchanged
        return [g]
      fail("simp made no progress")
    ng = goal.with_concl(rhs)
    refs = refine(g, [ng], ->(ts) @k.eq_mp(@k.sym(eqth), ts[0]))
    th = find_assumption(ng)
    if th != nil
      close(refs[0], th)
    refs

  -> hyp_or_fail(goal, name)
    h = goal.hyp(name)
    if h == nil
      fail("unknown hypothesis " + name)
    h

  -> try_arith_discharge(goal, c)
    begin
      sub = Prover.new(@session)
      root = GoalRef.new(goal.with_concl(c), nil, 0)
      sub.goals = [root]
      sub.tac_linarith(root, [], false)
      return root.thm
    rescue e
      return nil

  -> tac_unfold(g, args)
    at = find_top(args, "at", 0)
    if at >= 0 && args.size - at - 1 == 1 && args[at + 1].text == "⊢"
      return tac_unfold(g, arr_sub(args, 0, at))
    target_h = nil
    everywhere = false
    names = args
    if at >= 0
      if args.size - at - 1 == 1 && args[at + 1].text == "*"
        everywhere = true
        names = arr_sub(args, 0, at)
      elsif args.size - at - 1 > 1
        # `unfold f at h1 h2` unfolds in each listed hypothesis
        cur = g
        k = at + 1
        while k < args.size
          if args[k].text == "⊢"
            cur = tac_unfold(cur, arr_sub(args, 0, at))[0]
          else
            cur = tac_unfold(cur, arr_sub(args, 0, at + 1) + [args[k]])[0]
          k += 1
        return [cur]
      else
        target_h = args[at + 1].text
        names = arr_sub(args, 0, at)
    rules = []
    names.each -> (t)
      nm = @session.elab.resolve_const_name(t.text)
      eqs = @session.eqns_of(nm)
      if eqs.size > 0
        eqs.each -> (e)
          rules.push(named_equation(e, nm))
      # Applied equations do not match a bare function passed as an argument.
      # Its defining equality also unfolds that higher-order occurrence.
      if @k.defs.has_key?(nm)
        rules.push(make_rule(@d, @k.defs[nm], nm, false))
      elsif eqs.size == 0
        fail("unfold: " + t.text + " is not a definition")
    s = Simp.new(@d, rules)
    if everywhere
      cur = g
      hs = []
      cur.goal.hyps.each -> (h) hs.push(h[0])
      hs.each -> (hn)
        old = hyp_or_fail(cur.goal, hn)
        eqth = s.simp_conv_opt(old, 0)
        if eqth != nil
          newp = dest_binop(eqth.concl, "=")[1]
          ng = cur.goal.without_hyp(hn).add_hyp(hn, newp)
          cur = refine(cur, [ng], ->(ts) @d.prove_hyp(@k.eq_mp(eqth, @k.assume(old)), ts[0]))[0]
      eqth = s.simp_conv_opt(cur.goal.concl, 0)
      if eqth != nil
        rhs = dest_binop(eqth.concl, "=")[1]
        cur = refine(cur, [cur.goal.with_concl(rhs)], ->(ts) @k.eq_mp(@k.sym(eqth), ts[0]))[0]
      return [cur]
    goal = g.goal
    if target_h != nil
      old = hyp_or_fail(goal, target_h)
      eqth = s.simp_conv(old, 0)
      newp = dest_binop(eqth.concl, "=")[1]
      ng = goal.without_hyp(target_h).add_hyp(target_h, newp)
      return refine(g, [ng], ->(ts) @d.prove_hyp(@k.eq_mp(eqth, @k.assume(old)), ts[0]))
    eqth = s.simp_conv(goal.concl, 0)
    rhs = dest_binop(eqth.concl, "=")[1]
    refine(g, [goal.with_concl(rhs)], ->(ts) @k.eq_mp(@k.sym(eqth), ts[0]))

  -> tac_decide(g)
    c = g.goal.concl
    lam = dest_unop_op(c, OP_EX)
    if lam != nil
      witness = residue_witness(lam)
      if witness != nil
        checked = @k.compute(tm_instantiate(lam.b, witness, 0))
        if is_const?(checked.concl.b, "⊤")
          return close(g, auto_exists_intro(c, witness, @d.eqt_elim(checked)))
    th = @k.compute(c)
    r = dest_binop(th.concl, "=")[1]
    if !is_const?(r, "⊤")
      fail("decide: proposition evaluates to " + tm_show(r))
    close(g, @d.eqt_elim(th))

  # norm_num: closed numerals by evaluation; otherwise a ring identity, then linear
  # arithmetic, and finally simp (which may leave a simplified goal)
  -> tac_norm_num(g, args)
    begin
      return tac_decide(g)
    rescue e
      0
    if dest_binop(g.goal.concl, "=") != nil || dest_binop(g.goal.concl, "∧") != nil
      begin
        return tac_ring(g)
      rescue e2
        0
    begin
      return tac_linarith(g, [])
    rescue e3
      0
    tac_simp(g, args, false)

  -> tac_ring(g, args = [])
    c = g.goal.concl
    if !args.empty?()
      if args[0].text != "\[" || args.last.text != "]"
        fail("ring: expected a list of definitions")
      rules = []
      split_top(arr_sub(args,1,args.size-2),",").each -> (part)
        if part.size != 1
          fail("ring: expected a definition name")
        nm = @session.elab.resolve_const_name(part[0].text)
        th = nm == nil ? nil : @k.defs[nm]
        if th == nil
          fail("ring: " + part[0].text + " is not a definition")
        rules.push(@d.definition_rule(nm))
      delta = Simp.new(@d,rules).delta_once(c)
      if delta != nil
        # Keep the conversion. Fitting the expanded proof back to the
        # goal would otherwise repeat normalization of the entire tree.
        conversion = @k.trans(delta,@d.beta_eta_conv(delta.concl.b))
        proof = prove_conjuncts(conversion.concl.b, -> (leaf) ring_equality_proof(leaf))
        return close(g,@k.eq_mp(@k.sym(conversion),proof))
    normalized = @d.beta_eta_term(c)
    proof = prove_conjuncts(normalized, -> (leaf) ring_equality_proof(leaf))
    close(g,fit_concl(proof,c))

  # Each leaf gets the same context. Build the original conjunction only
  # after both proofs return, so a failure cannot partly close the goal.
  -> prove_conjuncts(c, prove, conjunct = false)
    parts = dest_binop(c, "∧")
    if parts != nil
      return @k.conj(prove_conjuncts(parts[0], prove, true), prove_conjuncts(parts[1], prove, true))
    begin
      return prove.call(c)
    rescue e
      if conjunct
        fail(e.to_s + "\n  failed conjunct " + tm_show(c))
      raise e

