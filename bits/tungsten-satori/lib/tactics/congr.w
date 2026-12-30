# Propositional SAT, lambda proofs, try, choose, congr, and gcongr.

# The term when it mentions no pattern variable, else nil.
-> closed_or_nil(t, pvars)
  tm_frees(t).each -> (v)
    if pvars.has_key?(var_key(v))
      return nil
  t

+ Prover
  # Expand bounded quantifiers over the hypotheses-to-goal implication into a
  # propositional formula, then refute its negation with a checked LRAT proof.
  -> tac_sat_prop(g)
    goal = g.goal
    big = goal.concl
    i = goal.hyps.size - 1
    while i >= 0
      big = @k.bin("⇒", goal.hyps[i][1], big)
      i -= 1
    ev = @k.compute(big, false, true)
    psi = dest_binop(ev.concl, "=")[1]
    th = nil
    if is_const?(psi, "⊤")
      th = @d.eqt_elim(ev)
    else
      negpsi = @k.neg_tm(psi)
      cls = tseitin_refutation_cnf(negpsi)
      lrat = sat_solve_lrat(@session, cls)
      nn = @k.prop_refute(negpsi, lrat)
      psi_th = classical_by_contra(psi, @k.not_elim(nn, @k.assume(negpsi)))
      th = @k.eq_mp(@k.sym(ev), psi_th)
    goal.hyps.each -> (h)
      th = @k.mp(th, @k.assume(h[1]))
    close(g, th)

  # ---------------------------------------------------------------------------
  # Proof lambdas, `_` auto-premise discharge, `try`, `choose`, `congr`, `gcongr`

  -> proof_lam(goal, binders, idx, body_ast, expected)
    if idx >= binders.size
      return fit_concl(proof_ast(goal, body_ast, expected), expected)
    b = binders[idx]
    c = @d.beta_norm_term(expected)
    q = dest_unop(c, "∀")
    if q != nil && q.tag == :lam
      v = mk_var(fresh_name(b.name == "_" ? "x" : b.name, goal.all_terms + [c]), q.ty)
      sub_ty = tm_instantiate(q.b, v, 0)
      g2 = goal.add_fix(b.name, v)
      bth = proof_lam(g2, binders, idx + 1, body_ast, sub_ty)
      return fit_concl(@k.gen(v, bth), expected)
    pq = dest_binop(c, "⇒")
    if pq != nil
      g2 = goal.add_hyp(b.name, pq[0])
      bth = proof_lam(g2, binders, idx + 1, body_ast, pq[1])
      return fit_concl(@k.disch(pq[0], bth), expected)
    nq = dest_unop(c, "¬")
    if nq != nil
      g2 = goal.add_hyp(b.name, nq)
      bth = proof_lam(g2, binders, idx + 1, body_ast, @k.false_tm)
      return fit_concl(@k.not_intro(@k.disch(nq, bth)), expected)
    conv = proof_head_conv(c, ["∀", "⇒", "¬"])
    if conv != nil
      sub = proof_lam(goal, binders, idx, body_ast, conv.concl.b)
      return @k.eq_mp(@k.sym(conv), sub)
    fail("fun proof term expects ∀, → or ¬, got " + tm_show(expected))

  -> try_auto_premise(goal, prop)
    ["assumption", "rfl", "trivial", "linarith", "omega", "positivity", "ring"].each -> (tname)
      begin
        sub = Prover.new(@session)
        root = GoalRef.new(goal.with_concl(prop), nil, 0)
        sub.goals = [root]
        sub.run_tactic([Tok.new(:id, tname, 0, 0)], [], 0)
        if sub.goals.size == 0 && root.thm != nil
          return root.thm
      rescue _e
        0
    nil

  -> tac_try(args, block, line)
    if args.size == 0
      return
    saved = @goals + []
    begin
      run_node(TacNode.new(args, block, line))
    rescue _e
      @goals = saved

  # choose f [g ...] hf using h   (also accepts `:=` instead of `using`)
  -> tac_choose(g, args)
    sep = find_top(args, "using", 0)
    if sep < 0
      sep = find_top(args, ":=", 0)
    if sep < 2 || sep + 1 >= args.size
      fail("choose: expected 'choose f hf using h'")
    names = []
    i = 0
    while i < sep
      names.push(args[i].text)
      i += 1
    hf_name = names[names.size - 1]
    fn_names = arr_sub(names, 0, names.size - 1)
    hth = proof_expr(g.goal, arr_sub(args, sep + 1, args.size - sep - 1), nil)
    cur = g
    fi = 0
    while fi < fn_names.size
      fname = fn_names[fi]
      spec_nm = (fi + 1 == fn_names.size) ? hf_name : ("_choose_tmp_" + fi.to_s)
      cur = choose_one_step(cur, hth, fname, spec_nm)
      if fi + 1 < fn_names.size
        hth = @k.assume(cur.goal.hyp(spec_nm))
      fi += 1

  -> choose_one_step(g, hth, fname, spec_nm)
    goal = g.goal
    data = choice_data(hth, goal.all_terms, fname, true)
    subgoal = Goal.new(goal.fixes + [[fname, data.symbol]], goal.hyps + [[spec_nm, data.specification]], goal.concl)
    refs = refine(g, [subgoal], ->(ts) data.eliminate(@d, ts[0]))
    refs[0]

  # Both explicit choose and automatic witness search introduce a fresh
  # function symbol. Substitute its choice term only in a successful proof.
  -> choice_data(hth, avoid, fname, explicit)
    t = @d.beta_norm_thm(hth)
    used = {}
    avoid.each -> (gt)
      tm_free_names_into(gt, used)
    tm_free_names_into(t.concl, used)
    t.hyps.each -> (hyp) tm_free_names_into(hyp, used)
    vars = []
    conds = []
    cur_th = t
    while true
      q = dest_unop(cur_th.concl, "∀")
      if q != nil && q.tag == :lam
        nm = (q.name == nil || q.name == "") ? "x" : q.name
        v = mk_var(fresh_name_from_set(nm, used), q.ty)
        vars.push(v)
        cur_th = @k.spec(v, cur_th)
      elsif dest_binop(cur_th.concl, "⇒") != nil
        pq = dest_binop(cur_th.concl, "⇒")
        conds.push(pq[0])
        cur_th = @k.mp(cur_th, @k.assume(pq[0]))
      else
        break
    ex = dest_unop(cur_th.concl, "∃")
    if ex == nil || ex.tag != :lam
      if !explicit
        return nil
      conv = proof_head_conv(cur_th.concl, ["∃"])
      if conv != nil
        cur_th = @k.eq_mp(conv, cur_th)
        ex = dest_unop(cur_th.concl, "∃")
    if ex == nil || ex.tag != :lam
      fail("choose: expected ∀ ... → ∃ y, P, got " + tm_show(cur_th.concl))
    wty = ex.ty
    fn_tm = mk_lams(vars, @d.choice_term(ex))
    w = mk_var(fresh_name_from_set("witness", used), wty)
    given = @k.assume(tm_instantiate(ex.b, w, 0))
    spec_inner = @k.choose(w, cur_th, @k.select_rule(ex, w, given))
    fvar = mk_var(fresh_name_from_set(fname, used), type_of(fn_tm))
    f_app_v = mk_apps(fvar, vars)
    body_prop = tm_instantiate(ex.b, f_app_v, 0)
    body_prop_sub = tm_instantiate(ex.b, mk_apps(fn_tm, vars), 0)
    # Show `body_prop_sub` from `spec_inner` (both beta-normalize to the same term)
    spec_body = fit_concl(spec_inner, body_prop_sub)
    ci = conds.size - 1
    spec_p = body_prop
    while ci >= 0
      spec_body = @k.disch(conds[ci], spec_body)
      spec_p = @k.bin("⇒", conds[ci], spec_p)
      ci -= 1
    vi = vars.size - 1
    while vi >= 0
      spec_body = @k.gen(vars[vi], spec_body)
      spec_p = @k.quant("∀", vars[vi], spec_p)
      vi -= 1
    FunctionChoice.new(fvar, spec_p, fn_tm, spec_body)

  # congr [depth] : peel matching outer heads/sums/products/lambdas of an equality goal.
  -> tac_congr(g, args)
    depth = 1
    if args.size == 1 && args[0].kind == :num
      depth = args[0].text.to_i
      if depth < 1
        depth = 1
    congr_step(g, depth)

  -> congr_step(g, depth)
    bconv = @d.beta_norm_opt(g.goal.concl)
    if bconv != nil
      bnorm = dest_binop(bconv.concl, "=")[1]
      g = refine(g, [g.goal.with_concl(bnorm)], ->(ts) @k.eq_mp(@k.sym(bconv), ts[0]))[0]
    goal = g.goal
    eq = dest_binop(goal.concl, "=")
    if eq == nil
      fail("congr: goal is not an equality")
    lhs = eq[0]
    rhs = eq[1]
    if tm_eq(lhs, rhs)
      return close(g, @k.refl(lhs))
    if lhs.tag == :lam && rhs.tag == :lam && ty_eq(lhs.ty, rhs.ty)
      vname = (lhs.name == nil || lhs.name == "") ? "x" : lhs.name
      v = mk_var(fresh_name(vname, goal.all_terms + [lhs, rhs]), lhs.ty)
      sub_eq = @k.eq_tm(tm_instantiate(lhs.b, v, 0), tm_instantiate(rhs.b, v, 0))
      subgoal = goal.add_fix(vname, v).with_concl(sub_eq)
      refs = refine(g, [subgoal], ->(ts) funext_proof(lhs, rhs, v, ts[0]))
      if depth > 1
        congr_step(refs[0], depth - 1)
      return
    sp_l = strip_app(lhs)
    sp_r = strip_app(rhs)
    hl = sp_l[0]
    hr = sp_r[0]
    al = sp_l[1]
    ar = sp_r[1]
    # Special congruence for indexed sums/products: `sum_below`, `csum`, `cprod_c`, `prod_below`
    if hl.tag == :const && hr.tag == :const && hl.name == hr.name && al.size == 2 && ar.size == 2 && tm_eq(al[0], ar[0])
      cname = nil
      if hl.name == "sum_below"
        cname = "sum_below.congr"
      elsif hl.name == "csum"
        cname = "csum.congr"
      elsif hl.name == "cprod_c"
        cname = "cprod_c.congr"
      elsif hl.name == "prod_below"
        cname = "prod_below.congr_real"
      if cname != nil && @session.theorem(cname) != nil
        begin
          r = instantiate_to(goal, @session.theorem(cname), [], goal.concl, true)
          if r[1].size == 1
            prems = r[1]
            sub_g = goal.with_concl(@d.beta_norm_term(prems[0]))
            refs = refine(g, [sub_g], ->(ts) fit_concl(apply_open_proof(r[0], prems, ts), goal.concl))
            # Intro index and bound guard if universal
            cur_g = refs[0]
            if dest_unop(cur_g.goal.concl, "∀") != nil
              cur_g = intro1(cur_g, "i")
            if dest_binop(cur_g.goal.concl, "⇒") != nil
              cur_g = intro1(cur_g, "hi")
            if depth > 1
              begin
                congr_step(cur_g, depth - 1)
              rescue _e2
                0
            return
        rescue _e
          0
    if !tm_eq(hl, hr) || al.size != ar.size || al.size == 0
      fail("congr: heads do not match: " + tm_show(lhs) + " vs " + tm_show(rhs))
    # Build subgoals for each differing argument position
    diff_idx = u32[0]
    subgoals = []
    i = 0
    while i < al.size
      if !tm_eq(al[i], ar[i])
        diff_idx.push(i)
        subgoals.push(goal.with_concl(@k.eq_tm(al[i], ar[i])))
      i += 1
    if subgoals.size == 0
      return close(g, @k.refl(lhs))
    refs = refine(g, subgoals, ->(ts) congr_rebuild(hl, al, diff_idx, ts))
    if depth > 1
      refs.each -> (rg)
        begin
          congr_step(rg, depth - 1)
        rescue _e
          0

  -> congr_rebuild(hl, al, diff_idx, ts)
    acc = @k.refl(hl)
    ti = 0
    j = 0
    while j < al.size
      if ti < diff_idx.size && diff_idx[ti] == j
        acc = @k.mk_comb(acc, ts[ti])
        ti += 1
      else
        acc = @k.mk_comb(acc, @k.refl(al[j]))
      j += 1
    acc

  # Helper to discharge remaining open hypotheses of a theorem returned by `instantiate_to`
  -> apply_open_proof(th, prems, sub_thms)
    res = th
    i = 0
    while i < prems.size
      pt = fit_concl(sub_thms[i], prems[i])
      res = @d.prove_hyp(pt, res)
      i += 1
    res

  # gcongr : monotonicity congruence through sums, +, -, *, /, ^, exp, log, sqrt, if.
  -> tac_gcongr(g, args)
    ok = gcongr_step(g, 8, false)
    if !ok
      fail("gcongr: could not make progress on " + tm_show(g.goal.concl))

  -> gcongr_try_close(g)
    th = try_auto_premise(g.goal, g.goal.concl)
    if th != nil
      close(g, fit_concl(th, g.goal.concl))
      return true
    false

  -> gcongr_linarith_combine(goal, target, prem_props, sub_thms)
    # Prove `target` from `prem_props` using linarith, then discharge with `sub_thms`.
    sub = Prover.new(@session)
    g2 = goal.with_concl(target)
    pi = 0
    while pi < prem_props.size
      g2 = g2.add_hyp("_gc_" + pi.to_s, prem_props[pi])
      pi += 1
    root = GoalRef.new(g2, nil, 0)
    sub.goals = [root]
    sub.run_tactic([Tok.new(:id, "linarith", 0, 0)], [], 0)
    if sub.goals.size > 0 || root.thm == nil
      fail("gcongr: linarith combination failed")
    res = root.thm
    pi = sub_thms.size - 1
    while pi >= 0
      res = @d.prove_hyp(sub_thms[pi], res)
      pi -= 1
    res

  -> gcongr_apply_lemma(g, thm, depth, side_only_indices = [])
    goal = g.goal
    r = instantiate_to(goal, thm, [], goal.concl, true)
    prems = r[1]
    if prems.size == 0
      close(g, fit_concl(r[0], goal.concl))
      return true
    subgoals = prems.map -> (p) goal.with_concl(@d.beta_norm_term(p))
    refs = refine(g, subgoals, ->(ts) fit_concl(apply_open_proof(r[0], prems, ts), goal.concl))
    ri = 0
    while ri < refs.size
      rg = refs[ri]
      if side_only_indices.include?(ri)
        gcongr_try_close(rg)
      else
        # Intro binders for universal subgoals (e.g. `∀ i < n, f i ≤ g i`)
        if dest_unop(rg.goal.concl, "∀") != nil
          rg = intro1(rg, "i")
          if dest_binop(rg.goal.concl, "⇒") != nil
            rg = intro1(rg, "hi")
        if !gcongr_try_close(rg) && depth > 0
          gcongr_step(rg, depth - 1, true)
      ri += 1
    true

  -> mk_cmp_tm(rel, ty, l, r)
    mk_apps(@k.mk_const(rel, ty_funs([ty, ty], TY_BOOL_SINGLETON)), [l, r])

  -> gcongr_step(g, depth, allow_leaf_close)
    bconv = @d.beta_norm_opt(g.goal.concl)
    if bconv != nil
      bnorm = dest_binop(bconv.concl, "=")[1]
      g = refine(g, [g.goal.with_concl(bnorm)], ->(ts) @k.eq_mp(@k.sym(bconv), ts[0]))[0]
    goal = g.goal
    c = goal.concl
    if allow_leaf_close && gcongr_try_close(g)
      return true
    cmp = dest_binop(c, "≤")
    is_strict = false
    if cmp == nil
      cmp = dest_binop(c, "<")
      is_strict = true
    if cmp == nil
      return false
    lhs = cmp[0]
    rhs = cmp[1]
    rel = is_strict ? "<" : "≤"
    ty = type_of(lhs)
    if !is_strict && tm_eq(lhs, rhs)
      return gcongr_try_close(g)
    # 1. `sum_below n f ≤ sum_below n g`
    sp_l = strip_app(lhs)
    sp_r = strip_app(rhs)
    if !is_strict && sp_l[0].tag == :const && sp_r[0].tag == :const && sp_l[0].name == "sum_below" && sp_r[0].name == "sum_below" && sp_l[1].size == 2 && sp_r[1].size == 2 && tm_eq(sp_l[1][0], sp_r[1][0])
      lth = @session.lemma_at("sum_le", ty)
      if lth != nil
        return gcongr_apply_lemma(g, lth, depth)
    # 2. Addition `a + b ≤/< c + d`
    al = dest_binop(lhs, "+")
    ar = dest_binop(rhs, "+")
    if al != nil && ar != nil
      if tm_eq(al[0], ar[0])
        p1 = mk_cmp_tm(rel, ty, al[1], ar[1])
        refs = refine(g, [goal.with_concl(p1)], ->(ts) gcongr_linarith_combine(goal, goal.concl, [p1], ts))
        gcongr_step(refs[0], depth - 1, true)
        return true
      if tm_eq(al[1], ar[1])
        p1 = mk_cmp_tm(rel, ty, al[0], ar[0])
        refs = refine(g, [goal.with_concl(p1)], ->(ts) gcongr_linarith_combine(goal, goal.concl, [p1], ts))
        gcongr_step(refs[0], depth - 1, true)
        return true
      if !is_strict
        p1 = mk_cmp_tm("≤", ty, al[0], ar[0])
        p2 = mk_cmp_tm("≤", ty, al[1], ar[1])
        refs = refine(g, [goal.with_concl(p1), goal.with_concl(p2)], ->(ts) gcongr_linarith_combine(goal, goal.concl, [p1, p2], ts))
        gcongr_step(refs[0], depth - 1, true)
        gcongr_step(refs[1], depth - 1, true)
        return true
    # 3. Subtraction `a - b ≤/< c - d` (on ℤ, ℚ, ℝ)
    sl = dest_binop(lhs, "-")
    sr = dest_binop(rhs, "-")
    if sl != nil && sr != nil && ty != TY_NAT_SINGLETON
      if tm_eq(sl[0], sr[0])
        p1 = mk_cmp_tm(rel, ty, sr[1], sl[1])
        refs = refine(g, [goal.with_concl(p1)], ->(ts) gcongr_linarith_combine(goal, goal.concl, [p1], ts))
        gcongr_step(refs[0], depth - 1, true)
        return true
      if tm_eq(sl[1], sr[1])
        p1 = mk_cmp_tm(rel, ty, sl[0], sr[0])
        refs = refine(g, [goal.with_concl(p1)], ->(ts) gcongr_linarith_combine(goal, goal.concl, [p1], ts))
        gcongr_step(refs[0], depth - 1, true)
        return true
      if !is_strict
        p1 = mk_cmp_tm("≤", ty, sl[0], sr[0])
        p2 = mk_cmp_tm("≤", ty, sr[1], sl[1])
        refs = refine(g, [goal.with_concl(p1), goal.with_concl(p2)], ->(ts) gcongr_linarith_combine(goal, goal.concl, [p1, p2], ts))
        gcongr_step(refs[0], depth - 1, true)
        gcongr_step(refs[1], depth - 1, true)
        return true
    # 4. Unary negation `-a ≤/< -b`
    nl = dest_unop(lhs, "neg")
    nr = dest_unop(rhs, "neg")
    if nl != nil && nr != nil && ty != TY_NAT_SINGLETON
      p1 = mk_cmp_tm(rel, ty, nr, nl)
      refs = refine(g, [goal.with_concl(p1)], ->(ts) gcongr_linarith_combine(goal, goal.concl, [p1], ts))
      gcongr_step(refs[0], depth - 1, true)
      return true
    # 5. Multiplication `a * b ≤/< c * d`
    ml = dest_binop(lhs, "*")
    mr = dest_binop(rhs, "*")
    if ml != nil && mr != nil
      if tm_eq(ml[0], mr[0])
        lname = is_strict ? "mul_lt_mul_of_pos_left" : "mul_le_mul_of_nonneg_left"
        lth = @session.lemma_at(lname, ty)
        if lth != nil
          return gcongr_apply_lemma(g, lth, depth, [1])
      if tm_eq(ml[1], mr[1])
        lname = is_strict ? "mul_lt_mul_of_pos_right" : "mul_le_mul_of_nonneg_right"
        lth = @session.lemma_at(lname, ty)
        if lth != nil
          return gcongr_apply_lemma(g, lth, depth, [1])
      if !is_strict
        lth = @session.lemma_at("mul_le_mul", ty)
        if lth != nil
          return gcongr_apply_lemma(g, lth, depth, [2, 3])
    # 6. Division `a / c ≤ b / c` or `a / b ≤ a / c`
    dl = dest_binop(lhs, "/")
    dr = dest_binop(rhs, "/")
    if !is_strict && dl != nil && dr != nil
      if tm_eq(dl[1], dr[1])
        lth = @session.lemma_at("div_le_div_of_nonneg_right", ty) || @session.lemma_at("div_le_div_right", ty)
        if lth != nil
          return gcongr_apply_lemma(g, lth, depth, [1])
      if tm_eq(dl[0], dr[0])
        lth = @session.lemma_at("div_le_div_of_nonneg_left", ty)
        if lth != nil
          return gcongr_apply_lemma(g, lth, depth, [0, 1])
    # 7. Power `a ^ n ≤ b ^ n`
    pl = dest_binop(lhs, "^")
    pr = dest_binop(rhs, "^")
    if !is_strict && pl != nil && pr != nil && tm_eq(pl[1], pr[1])
      lth = @session.lemma_at("pow_le_pow_left", ty)
      if lth != nil
        return gcongr_apply_lemma(g, lth, depth, [0])
    # 8. Real monotone functions: `exp`, `log`, `sqrt`
    if sp_l[0].tag == :const && sp_r[0].tag == :const && sp_l[0].name == sp_r[0].name && sp_l[1].size == 1 && sp_r[1].size == 1
      fn = sp_l[0].name
      if fn == "exp"
        lth = @session.theorem(is_strict ? "exp_lt_exp" : "exp_le_exp")
        if lth != nil
          mpr_th = project_rule_thm(lth, "mpr")
          if mpr_th != nil
            return gcongr_apply_lemma(g, mpr_th, depth)
      elsif fn == "log"
        lth = @session.theorem(is_strict ? "log_lt_log" : "log_le_log")
        if lth != nil
          mpr_th = project_rule_thm(lth, "mpr")
          if mpr_th != nil
            return gcongr_apply_lemma(g, mpr_th, depth, [0, 1])
      elsif fn == "sqrt" && !is_strict
        lth = @session.theorem("sqrt_le_sqrt")
        if lth != nil
          return gcongr_apply_lemma(g, lth, depth, [0])
    false
