# Proof-term elaboration, projections, and application resolution.

+ Prover
  # ---------------------------------------------------------------------------
  # Proof expressions: hypothesis/theorem names applied to terms and proofs.

  -> elab_term(goal, toks, expected = nil)
    e = parse_expr_toks(toks)
    elab_term_ast(goal, e, expected)

  -> elab_term_ast(goal, e, expected = nil)
    @session.elab.elab_in(e, goal.fixes, expected)

  # Dimension arguments of a theorem stated over shaped binders, read off the
  # matrices it is applied to (shape.w). A local hypothesis of the same name
  # takes its arguments as written.
  -> shape_thm_args(goal, name, args)
    if args.size == 0 || goal.hyp(name) != nil
      return args
    named = []
    plain = []
    args.each -> (a)
      if a.kind == :named
        named.push(a)
      else
        plain.push(a)
    if named.size == 0
      return @session.elab.shape_thm_args(name, goal.fixes, args)
    # a dimension given by name: the arguments are taken as written
    sig = @session.elab.shape_thms[name]
    if sig != nil
      i = 0
      while i < sig.params.size
        if sig.dim[i] && named.any?(->(a) a.s == sig.params[i][0])
          return args
        i += 1
    @session.elab.shape_thm_args(name, goal.fixes, plain) + named

  -> proof_expr(goal, toks, expected = nil)
    e = parse_expr_toks(toks)
    proof_ast(goal, e, expected)

  -> lookup_proof(goal, name)
    p = goal.hyp(name)
    if p != nil
      return @k.assume(p)
    th = @session.theorem(name)
    if th != nil
      return th
    # projections h.1 h.2 h.mp h.mpr h.symm, named prop_structure fields h.field, or bundled structure/class law x.<law>
    if name.include?(".")
      parts = name.split(".")
      prefix_name = arr_sub(parts, 0, parts.size - 1).join(".")
      field = parts[parts.size - 1]
      if ["1", "2", "left", "right", "mp", "mpr", "symm"].include?(field)
        base = lookup_proof(goal, prefix_name)
        if base != nil
          return project_proof(base, field)
      base_p = lookup_proof(goal, prefix_name)
      if base_p != nil && prop_field_applicable?(base_p, field)
        begin
          return project_proof(base_p, field)
        rescue _e1
          rth = project_rule_thm(base_p, field)
          if rth != nil
            return rth
      law_th = lookup_term_law_by_name(goal, prefix_name, field)
      if law_th != nil
        return law_th
    nil

  -> prop_field_head_for(tm, field)
    cur = @d.beta_norm_term(tm)
    while true
      q = dest_unop(cur, "∀")
      if q != nil && q.tag == :lam
        cur = q.b
      elsif dest_binop(cur, "⇒") != nil
        cur = dest_binop(cur, "⇒")[1]
      else
        break
    sp = strip_app(cur)
    if sp[0].tag == :const && @session.elab.prop_fields_of(sp[0].name).include?(field)
      return sp[0].name
    nil

  -> prop_field_applicable?(th, field)
    prop_field_head_for(th.concl, field) != nil

  -> lookup_term_law_by_name(goal, prefix_name, field)
    tm = nil
    goal.fixes.each -> (f)
      if f[0] == prefix_name
        tm = f[1]
    if tm == nil
      begin
        tm = elab_term(goal, [Tok.new(:id, prefix_name, 0, 0)], nil)
      rescue _e
        tm = nil
    if tm == nil
      return nil
    project_term_law(goal, tm, field)

  -> project_term_law(goal, base_tm, field)
    ty = type_of(base_tm)
    if ty.tag != :c || !@session.elab.laws_of(ty.name).include?(field)
      return nil
    law_th = @session.theorem(ty.name + "." + field)
    if law_th == nil
      return nil
    val_th = synth_valid(goal, base_tm, 0)
    if val_th == nil
      return nil
    q = dest_unop(law_th.concl, "∀")
    if q == nil
      return nil
    m = {}
    if !ty_match(q.ty, ty, m)
      return nil
    th_i = m.size > 0 ? @k.inst_type(law_th, m) : law_th
    @d.beta_norm_thm(@k.mp(@k.spec(base_tm, th_i), val_th))

  # Elaborator and proof applications use the same cycle detection,
  # local shadowing and request-local table. Proof variables are rigid.
  -> synth_goal_instance(goal, cty)
    @session.elab.synth_instance(cty, goal.fixes)

  -> implicit_guard(goal, premise, index_bound)
    if premise.tag == :app && premise.a.tag == :const && premise.a.name.ends_with?(".Valid")
      return synth_valid(goal, premise.b, 0)
    if !index_bound || binop_opcode(premise) != OP_LT || type_of(premise.a.b) != ty_nat
      return nil
    goal.hyps.each -> (h)
      if tm_eq(h[1], premise)
        return @k.assume(premise)
    begin
      Prover.new(@session).linarith_proof(goal.with_concl(premise), [])
    rescue _open
      nil

  -> synth_valid(goal, tm, depth = 0)
    if depth > 6
      return nil
    ty = type_of(tm)
    if ty.tag != :c || !@session.elab.has_laws?(ty.name)
      return nil
    want = mk_app(mk_const_raw(ty.name + ".Valid", ty_fun(ty, ty_bool)), tm)
    i = goal.hyps.size - 1
    while i >= 0
      if tm_eq(goal.hyps[i][1], want)
        return @k.assume(want)
      i -= 1
    sp = strip_app(tm)
    hd = sp[0]
    args = sp[1]
    if hd.tag == :const
      vth = @session.theorem(hd.name + ".valid")
      if vth != nil
        m = {}
        if ty_match(@k.const_type(hd.name), hd.ty, m)
          cur = m.size > 0 ? @k.inst_type(vth, m) : vth
          args.each -> (arg)
            if dest_unop(cur.concl, "∀") != nil
              cur = @k.spec(arg, cur)
          ok = true
          while ok && dest_binop(cur.concl, "⇒") != nil
            prem = dest_binop(cur.concl, "⇒")[0]
            if prem.tag == :app && prem.a.tag == :const && prem.a.name.ends_with?(".Valid")
              sv = synth_valid(goal, prem.b, depth + 1)
              if sv == nil
                ok = false
              else
                cur = @k.mp(cur, sv)
            else
              ok = false
          if ok && tm_eq(cur.concl, want)
            return cur
      if hd.name == ty.name + ".mk" && depth <= 2
        begin
          sub = Prover.new(@session)
          root = GoalRef.new(Goal.new(goal.fixes, goal.hyps, want), nil, 0)
          sub.goals = [root]
          sub.auto_prove_valid_state(nil, ty.name)
          if sub.goals.size == 0
            return root.thm
        rescue _e
          0
    nil

  -> auto_prove_valid_state(const_name, sname)
    uf_toks = []
    if const_name != nil
      uf_toks.push(Tok.new(:id, const_name, 0, 0))
    uf_toks.push(Tok.new(:id, sname + ".Valid", 0, 0))
    begin
      tac_unfold(first_goal, uf_toks)
    rescue _e
      0
    begin
      tac_simp(first_goal, [], false)
    rescue _e
      0
    guard = 0
    while @goals.size > 0 && guard < 256
      guard += 1
      g = first_goal
      if dest_binop(g.goal.concl, "∧") != nil
        tac_constructor(g)
        next
      if dest_unop(g.goal.concl, "∀") != nil || dest_binop(g.goal.concl, "⇒") != nil
        intro1(g, "_")
        next
      solved = false
      ["simp", "ring", "omega", "decide", "nlinarith", "auto"].each -> (tname)
        if !solved && @goals.size > 0 && @goals[0] == g
          saved = @goals + []
          begin
            run_tactic([Tok.new(:id, tname, 0, 0)], [], 0)
            if @goals.size == 0 || @goals[0] != g
              solved = true
          rescue _e
            @goals = saved
      if !solved
        break

  # Expose a connective hidden behind a defined predicate. Only reduce the
  # applied head so evidence for its arguments keeps its original spelling.
  -> proof_head_conv(t, connectives, remaining = nil)
    cur = t
    result = nil
    while true
      spine = strip_app(cur)
      head = spine[0]
      if head.tag == :lam && !spine[1].empty?()
        step = @k.refl(head)
      else
        if head.tag != :const
          return nil
        if connectives.include?(head.name)
          return result
        if remaining != nil
          if remaining <= 0 || !auto_small_term?(cur, [256])
            return nil
          remaining -= 1
        rule = @d.definition_rule(head.name)
        if rule == nil
          return nil
        step = Simp.new(@d, [rule]).rewrite_top(head, 0)
        if step == nil
          return nil
      spine[1].each -> (arg)
        step = @d.ap_thm(step, arg)
        if step.concl.b.a.tag == :lam
          step = @k.trans(step, @k.beta(step.concl.b))
      result = result == nil ? step : @k.trans(result, step)
      cur = step.concl.b

  -> project_proof(th, field)
    th = @d.beta_norm_thm(th)
    # Named prop_structure field projection (e.g. `hv.mul`, `hv.add_le`)
    sp = strip_app(th.concl)
    if sp[0].tag == :const && @session.elab.prop_fields_of(sp[0].name).include?(field)
      pfields = @session.elab.prop_fields_of(sp[0].name)
      idx = pfields.index(field)
      conv = proof_head_conv(th.concl, ["∧"])
      if conv != nil
        u = @k.eq_mp(conv, th)
        fi = 0
        while fi < idx
          u = @k.conj2(u)
          fi += 1
        if idx + 1 < pfields.size
          u = @k.conj1(u)
        return u
      elsif pfields.size == 1
        dth = @session.theorem(sp[0].name + ".def")
        if dth != nil
          u = @k.eq_mp(proof_head_conv(th.concl, ["⊤"]) || @k.refl(th.concl), th)
          return u
    connective = ["1", "left", "2", "right"].include?(field) ? "∧" : "="
    if dest_binop(th.concl, connective) == nil
      conv = proof_head_conv(th.concl, [connective])
      if conv != nil
        th = @k.eq_mp(conv, th)
    case field
    when "1", "left"
      @k.conj1(th)
    when "2", "right"
      @k.conj2(th)
    when "mp"
      e = dest_binop(th.concl, "=")
      if e == nil || !ty_eq(type_of(e[0]), ty_bool)
        fail(".mp needs an equivalence")
      @k.disch(e[0], @k.eq_mp(th, @k.assume(e[0])))
    when "mpr"
      e = dest_binop(th.concl, "=")
      if e == nil || !ty_eq(type_of(e[0]), ty_bool)
        fail(".mpr needs an equivalence")
      @k.disch(e[1], @k.eq_mp(@k.sym(th), @k.assume(e[1])))
    when "symm"
      @k.sym(th)
    else
      fail("unknown projection ." + field)

  -> project_rule_thm(th, field)
    if !["1", "2", "left", "right", "mp", "mpr", "symm"].include?(field) && !prop_field_applicable?(th, field)
      return nil
    begin
      used = {}
      tm_free_names_into(th.concl, used)
      th.hyps.each -> (h)
        tm_free_names_into(h, used)
      vars = []
      t = @d.beta_norm_thm(th)
      while true
        q = dest_unop(t.concl, "∀")
        if q == nil || q.tag != :lam
          break
        nm = q.name
        if nm == nil || nm == ""
          nm = "x"
        v = mk_var(fresh_name_from_set(nm, used), q.ty)
        vars.push(v)
        t = @k.spec(v, t)
      c = t.concl
      conds = []
      while dest_binop(c, "⇒") != nil
        pq = dest_binop(c, "⇒")
        conds.push(pq[0])
        c = pq[1]
      u = t
      conds.each -> (p)
        u = @k.mp(u, @k.assume(p))
      u = project_proof(u, field)
      i = conds.size - 1
      while i >= 0
        u = @k.disch(conds[i], u)
        i -= 1
      return @d.gen_all(vars, u)
    rescue _e
      return nil

  # Unfold the definition at the end of a statement's ∀/⇒ telescope until a
  # quantifier, implication or negation appears, so a hypothesis such as
  # `h : all_pos f` (with `all_pos f := ∀ n, 0 < f n`) can be applied to
  # arguments or matched against a goal. Returns nil when nothing is exposed.
  -> expose_telescope(th)
    begin
      used = {}
      tm_free_names_into(th.concl, used)
      th.hyps.each -> (h)
        tm_free_names_into(h, used)
      vars = []
      conds = []
      t = @d.beta_norm_thm(th)
      while true
        q = dest_unop(t.concl, "∀")
        if q != nil && q.tag == :lam
          nm = q.name
          if nm == nil || nm == ""
            nm = "x"
          v = mk_var(fresh_name_from_set(nm, used), q.ty)
          used[v.name] = true
          vars.push([:all, v])
          t = @k.spec(v, t)
        else
          pq = dest_binop(t.concl, "⇒")
          if pq == nil
            break
          vars.push([:imp, pq[0]])
          t = @k.mp(t, @k.assume(pq[0]))
      if dest_unop(t.concl, "¬") != nil
        return nil
      conv = proof_head_conv(t.concl, ["∀", "⇒", "¬"])
      if conv == nil
        return nil
      t = @k.eq_mp(conv, t)
      i = vars.size - 1
      while i >= 0
        if vars[i][0] == :all
          t = @d.gen_all([vars[i][1]], t)
        else
          t = @k.disch(vars[i][1], t)
        i -= 1
      return t
    rescue _e
      return nil

  -> extract_projected_thm(goal, node)
    while node.kind == :paren
      node = node.kids[0]
    if node.kind == :id
      if node.s == "rfl" || node.s == "trivial"
        return nil
      if (goal.hyp(node.s) == nil && goal.fixes.any?(->(f) f[0] == node.s)) || term_def?(goal, node.s)
        return nil
      th = lookup_proof(goal, node.s)
      return th == nil ? nil : [th, [], false]
    if node.kind == :app
      sp = @session.elab.ast_spine(node)
      base = extract_projected_thm(goal, sp[0])
      return base == nil ? nil : [base[0], base[1] + sp[1], base[2]]
    if node.kind == :proj
      base = extract_projected_thm(goal, node.kids[0])
      if base == nil
        return nil
      if ["1", "2", "left", "right", "mp", "mpr", "symm"].include?(node.s) || prop_field_applicable?(base[0], node.s)
        pth = project_rule_thm(base[0], node.s)
        return pth == nil ? nil : [pth, base[1], true]
    nil

  -> proof_name?(goal, e)
    while e.kind == :paren
      e = e.kids[0]
    if e.kind == :anon || e.kind == :by
      return true
    if e.kind == :lam
      return proof_name?(goal, e.kids[0])
    if e.kind == :proj
      if ["mp", "mpr", "symm"].include?(e.s)
        return true
      if ["1", "2", "left", "right"].include?(e.s)
        return proof_name?(goal, e.kids[0])
      if proof_name?(goal, e.kids[0])
        return true
      begin
        btm = elab_term_ast(goal, e.kids[0], nil)
        bty = type_of(btm)
        return bty.tag == :c && @session.elab.laws_of(bty.name).include?(e.s)
      rescue _e
        return false
    if e.kind == :id
      if e.s == "rfl" || e.s == "trivial"
        return true
      if goal.hyp(e.s) == nil && goal.fixes.any?(->(f) f[0] == e.s)
        return false
      return !term_def?(goal, e.s) && lookup_proof(goal, e.s) != nil
    if e.kind == :app
      h = @session.elab.ast_spine(e)[0]
      return proof_name?(goal, h)
    false

  # a defined function or constant (not a theorem or hypothesis): an argument
  # `(f x)` built from it is a term, not a proof
  -> term_def?(goal, name)
    if goal.hyp(name) != nil || @session.theorems.has_key?(name)
      return false
    rn = @session.elab.resolve_const_name(name)
    if rn == nil || @session.theorems.has_key?(rn)
      return false
    @k.defs.has_key?(rn)

  -> proof_lam_untyped(goal, binders, idx, body_ast)
    if idx >= binders.size
      return proof_ast(goal, body_ast, nil)
    b = binders[idx]
    if b.ty == nil
      fail("fun proof term without an expected proposition needs typed binders, e.g. fun (x : ℕ) => ...")
    b_ast = b.ty.kind == :either ? b.ty.kids[0] : b.ty
    if @session.elab.type_expr?(b.ty)
      ty = @session.elab.elab_type(b.ty)
      v = mk_var(fresh_name(b.name, goal.all_terms), ty)
      ng = goal.add_fix(b.name, v)
      return @k.gen(v, proof_lam_untyped(ng, binders, idx + 1, body_ast))
    p = elab_term_ast(goal, b_ast, ty_bool)
    ng = goal.add_hyp(b.name, p)
    @k.disch(p, proof_lam_untyped(ng, binders, idx + 1, body_ast))

  -> proof_ast(goal, e, expected = nil)
    if expected != nil
      conv = @d.beta_norm_opt(expected)
      if conv != nil
        normalized = dest_binop(conv.concl, "=")[1]
        th = fit_concl(proof_ast(goal, e, normalized), normalized)
        return @k.eq_mp(@k.sym(conv), th)
    if e.kind == :by
      if expected == nil
        fail("(by …) needs a known statement here")
      return run_subproof(goal, expected, e.tactics)
    if e.kind == :lam
      if expected == nil
        return proof_lam_untyped(goal, e.binders, 0, e.kids[0])
      return proof_lam(goal, e.binders, 0, e.kids[0], expected)
    if e.kind == :proj
      if !["1", "2", "left", "right", "mp", "mpr", "symm"].include?(e.s)
        begin
          btm = elab_term_ast(goal, e.kids[0], nil)
          lth = project_term_law(goal, btm, e.s)
          if lth != nil
            if expected != nil && !tm_eq(lth.concl, expected)
              return instantiate_to(goal, lth, [], expected, false)[0]
            return lth
        rescue _e
          0
      proj_sp = extract_projected_thm(goal, e)
      if proj_sp != nil && proj_sp[2]
        return instantiate_to(goal, proj_sp[0], proj_sp[1], expected, false)[0]
      return project_proof(proof_ast(goal, e.kids[0], nil), e.s)
    if e.kind == :id && e.s == "rfl" && expected != nil && goal.hyp("rfl") == nil
      return reflexivity(expected)
    if e.kind == :id && e.s == "trivial" && expected != nil && is_const?(expected, "⊤")
      return @k.truth
    if e.kind == :id
      th = lookup_proof(goal, e.s)
      if th == nil
        fail("unknown hypothesis or theorem '" + e.s + "'")
      if expected != nil
        if tm_eq(th.concl, expected)
          return th
        if tm_eq(@d.beta_norm_term(th.concl), @d.beta_norm_term(expected))
          return th
        return instantiate_to(goal, th, [], expected, false)[0]
      return th
    if e.kind == :app
      sp = @session.elab.ast_spine(e)
      head = sp[0]
      if head.kind == :id
        th = lookup_proof(goal, head.s)
        if th == nil
          fail("unknown hypothesis or theorem '" + head.s + "'")
        r = instantiate_to(goal, th, shape_thm_args(goal, head.s, sp[1]), expected, false, [], false, nil, hyp_names_for(goal, head.s))
        return r[0]
      proj_sp = extract_projected_thm(goal, e)
      if proj_sp != nil && proj_sp[2]
        return instantiate_to(goal, proj_sp[0], proj_sp[1], expected, false)[0]
      # `(thm a b).mpr h`: any other head is itself a proof expression
      if head.kind == :proj || head.kind == :paren || head.kind == :app
        r = instantiate_to(goal, proof_ast(goal, head, nil), sp[1], expected, false)
        return r[0]
    if e.kind == :anon
      if expected == nil
        return anon_conj_proof(goal, e.kids)
      return anon_proof(goal, e.kids, expected)
    if e.kind == :app && e.kids[0].kind == :id && e.kids[0].s == "by"
      fail("nested by")
    fail("cannot read proof expression")

  -> anon_conj_proof(goal, items)
    if items.size < 2
      fail("⟨...⟩ needs a known goal")
    a = proof_ast(goal, items[0], nil)
    b = items.size == 2 ? proof_ast(goal, items[1], nil) : anon_conj_proof(goal, arr_sub(items, 1, items.size - 1))
    @k.conj(a, b)

  -> anon_proof(goal, items, expected)
    c = expected
    ex = dest_unop(c, "∃")
    if ex != nil && ex.tag == :lam
      w = elab_term_ast(goal, items[0], ex.ty)
      body = tm_instantiate(ex.b, w, 0)
      rest = nil
      if items.size == 2
        rest = proof_ast(goal, items[1], body)
      else
        rest = anon_proof(goal, arr_sub(items, 1, items.size - 1), body)
      rest = fit_concl(rest, body)
      return @k.exists_intro(c, w, rest)
    pq = dest_binop(c, "∧")
    if pq != nil
      a = fit_concl(proof_ast(goal, items[0], pq[0]), pq[0])
      b = nil
      if items.size == 2
        b = proof_ast(goal, items[1], pq[1])
      else
        b = anon_proof(goal, arr_sub(items, 1, items.size - 1), pq[1])
      return @k.conj(a, fit_concl(b, pq[1]))
    e = dest_binop(c, "=")
    if e != nil && type_of(e[0]).name == "bool" && items.size == 2
      a = fit_concl(proof_ast(goal, items[0], @k.bin("⇒", e[0], e[1])), @k.bin("⇒", e[0], e[1]))
      b = fit_concl(proof_ast(goal, items[1], @k.bin("⇒", e[1], e[0])), @k.bin("⇒", e[1], e[0]))
      return @k.deduct_antisym(@d.undisch(b), @d.undisch(a))
    conv = proof_head_conv(c, ["∃", "∧", "="])
    if conv != nil
      return @k.eq_mp(@k.sym(conv), anon_proof(goal, items, conv.concl.b))
    fail("⟨...⟩: goal is not ∃, ∧ or ↔: " + tm_show(c))

  -> fit_concl(th, target)
    if tm_eq(th.concl, target)
      return th
    th2 = @d.beta_norm_thm(th)
    t2 = @d.beta_norm_term(target)
    if tm_eq(th2.concl, t2)
      return @k.eq_mp(@k.sym(@d.beta_norm_conv(target)), th2)
    th3 = try_eta_fit(th, target)
    if th3 != nil
      return th3
    th3 = try_defeq(th, target)
    if th3 != nil
      return th3
    fail("mismatch: have " + tm_show(th.concl) + " but need " + tm_show(target))

  -> try_eta_fit(th, target)
    from = @d.beta_eta_conv(th.concl)
    to = @d.beta_eta_conv(target)
    if !tm_eq(dest_binop(from.concl, "=")[1], dest_binop(to.concl, "=")[1])
      return nil
    @k.eq_mp(@k.sym(to), @k.eq_mp(from, th))

  # A complete match takes precedence. If the witnesses are spread across
  # relational premises, combine unique partial matches without backtracking.
  -> infer_from_premises(goal, steps, mt, hints, auto = false)
    missing = []
    steps.each -> (step)
      missing.push(step[1]) if step[0] == :all && !mt.tm.has_key?(step[1].vkey)
    if missing.empty?()
      return mt
    facts = goal.hyps.map -> (h) h[1]
    hints.each -> (th)
      facts.push(th.concl)
    premises = []
    steps.each -> (step)
      premises.push(step[1]) if step[0] != :all
    agreed = nil
    ambiguous = nil
    premises.each -> (prem)
      if !missing.all?(-> (v) tm_free_in?(v, prem))
        next
      matches = premise_bindings(mt, prem, facts, missing, false)
      if matches[1]
        ambiguous = [] if ambiguous == nil
        ambiguous.push(prem)
        next
      trial = matches[0]
      if trial != nil
        if agreed != nil && !agreed.same_bindings?(trial)
          return mt
        agreed = trial
    # A broad premise can match several hypotheses. Another premise
    # may fix the whole substitution, but it must also be a match
    # for every deferred premise. Never choose by hypothesis order.
    if ambiguous != nil
      if agreed == nil
        return mt
      ambiguous.each -> (prem)
        check = premise_bindings(agreed, prem, facts, missing, false)
        if check[0] == nil || check[1] || !agreed.same_bindings?(check[0])
          return mt
    # Prefer an actual tail bound. If only an everywhere bound is
    # available, try the same witness search with the cutoff at zero.
    if agreed == nil && auto
      premises.each -> (prem)
        q = dest_unop_op(prem, OP_ALL)
        if q == nil || q.tag != :lam || q.ty != TY_NAT_SINGLETON || binop_opcode(q.b) != OP_IMP
          next
        bound = q.b.a.b
        if binop_opcode(bound) != OP_LE || bound.b.tag != :bnd || bound.b.idx != 0 ||
            bound.a.b.tag != :var || !missing.any?(-> (v) tm_eq(v, bound.a.b))
          next
        trial = mt.clone
        if !trial.m(bound.a.b, mk_nat(0), 0)
          next
        body = mk_app(prem.a, mk_lam_raw(q.name, q.ty, q.b.b))
        matches = premise_bindings(trial, body, facts, missing, false)
        if matches[1] || (matches[0] != nil && agreed != nil && !agreed.same_bindings?(matches[0]))
          return mt
        if matches[0] != nil
          agreed = matches[0]
    if agreed != nil || missing.size < 2
      return agreed == nil ? mt : agreed
    current = mt
    while !missing.empty?()
      before = current.tm.size
      premises.each -> (prem)
        needed = missing.select -> (v) tm_free_in?(v, prem)
        if !needed.empty?()
          matches = premise_bindings(current, prem, facts, needed, true)
          if matches[0] != nil && !matches[1]
            current = matches[0]
            missing = missing.select -> (v) !current.tm.has_key?(v.vkey)
      if current.tm.size == before
        # Rigid premises may have fixed the structure and its maps. With one
        # witness left, an equation can now determine it without guessing.
        if missing.size == 1 && current.tm.size > mt.tm.size
          return infer_from_premises(goal, steps, current, hints, auto)
        return mt
    current

  # Return the common substitution and whether different witnesses matched.
  -> premise_bindings(mt, prem, facts, needed, partial)
    head = spine_head(prem)
    if head.tag == :var && mt.tm.has_key?(head.vkey)
      head = mt.tm[head.vkey]
    if head.tag != :const && head.tag != :var
      return [nil, false]
    # A quantified rule can identify part of the substitution when its
    # leading relation is already fixed by the goal, e.g. ∀ x y, R x y → …
    # Match the whole rule and require agreement across all local facts.
    if partial && head.op == OP_ALL
      body = prem
      while binop_opcode(body) != OP_IMP
        q = dest_unop_op(body, OP_ALL)
        if q == nil || q.tag != :lam
          return [nil, false]
        body = q.b
      rel = spine_head(body.a.b)
      if rel.tag != :var || !mt.tm.has_key?(rel.vkey)
        return [nil, false]
    elsif partial && ["∃", "⇒", "∧", "∨", "¬", "=", "<", "≤"].include?(head.name)
      return [nil, false]
    agreed = nil
    facts.each -> (fact)
      hyp_head = spine_head(fact)
      if hyp_head.tag != head.tag || hyp_head.name != head.name
        next
      if partial && head.op == OP_ALL
        trial = mt.clone
        if !trial.m(prem, fact, 0)
          next
      else
        trial = partial ? match_application_folded(mt, prem, fact) : match_application(mt, prem, fact)
      if trial == nil || !needed.all?(-> (v) trial.tm.has_key?(v.vkey))
        next
      if agreed != nil && !agreed.same_bindings?(trial)
        return [nil, true]
      agreed = trial
    [agreed, false]

  # An earlier polymorphic argument can need the type of a later
  # proof. Reserve its slot, then check the original expression against
  # the inferred type before replaying any theorem application.
  -> match_term_argument(goal, mt, tvs, v, expr, defer)
    vt = ty_subst(v.ty, mt.ty)
    types = {}
    ty_vars(vt).each -> (name)
      if tvs.has_key?(name)
        types[name] = @session.elab.fresh_meta
    term = @session.elab.elab_in(expr, goal.fixes, ty_subst(vt, types), defer && !types.empty?())
    if term == nil
      return nil
    mt.m(v, term, 0)

  # Instantiate theorem th with explicit args and match its conclusion against
  # `target` (if given). Returns [thm, remaining premise props].
  # With allow_open, unproved premises are returned instead of failing.
  # `hyp_names` names the theorem's hypothesis binders in order, so that a
  # premise can be supplied as `(h := proof)`; quantified variables are named
  # by the statement itself.
  -> instantiate_to(goal, th, args, target, allow_open, hints = [], match_result = false, deferred_rw_by = nil, hyp_names = nil)
    k = @k
    # rename type variables to fresh pattern type vars
    tyvars = tm_tyvars(th.concl)
    hv = []
    th.hyps.each -> (h)
      tm_tyvars_into(h, hv)
    # A projection or partially applied theorem can contain fixed local terms
    # even with no hypotheses. Their types were already chosen by the caller.
    tm_frees(th.concl).each -> (v)
      tm_tyvars_into(v, hv)
    ren = {}
    tvs = {}
    tyvars.each -> (x)
      if !hv.include?(x)
        nn = "§" + x
        ren[x] = ty_var(nn)
        tvs[nn] = true
    t = th
    if ren.size > 0
      t = k.inst_type(th, ren)
    # A local `have` can retain an applied predicate at its head. Expose its
    # checked logical form before discovering any arguments to consume.
    t = @d.beta_norm_thm(t)
    # telescope: walk ∀ and ⇒, creating pattern vars
    steps = []
    pvars = {}
    used_names = {}
    goal.all_terms.each -> (gt)
      tm_free_names_into(gt, used_names)
    tm_free_names_into(t.concl, used_names)
    cur = t.concl
    th_cur = t
    curs = [cur]
    snames = []
    nimp = 0
    while true
      q = dest_unop(cur, "∀")
      if q != nil && q.tag == :lam
        nm = q.name
        if nm == nil || nm == ""
          nm = "x"
        v = mk_var(fresh_name_from_set("?" + nm, used_names), q.ty)
        pvars[v.vkey] = true
        steps.push([:all, v])
        snames.push(nm)
        cur = tm_instantiate(q.b, v, 0)
        curs.push(cur)
      else
        pq = dest_binop(cur, "⇒")
        nq = dest_unop(cur, "¬")
        if pq != nil
          hn = hyp_names != nil && nimp < hyp_names.size ? hyp_names[nimp] : nil
          bounded = hn != nil && hn.starts_with?(":fin:")
          steps.push([:imp, pq[0], bounded])
          snames.push(bounded ? hn.slice(5, hn.size - 5) : hn)
          nimp += 1
          cur = pq[1]
          curs.push(cur)
        elsif nq != nil && ((target != nil && is_const?(target, "⊥")) || (target == nil && steps.size == 0 && args.size > 0))
          steps.push([:not, nq])
          snames.push(nil)
          cur = @k.false_tm
          curs.push(cur)
        else
          break
    mt = Matcher.new(pvars, tvs)
    proofs = {}
    deferred_by = {}
    pending_terms = nil
    ai = 0
    si = 0
    # ∀-steps filled out of order: Satori hoists every ∀ binder to the front of a statement, so in
    # `thm L a ha u hu` (declared (L a) (ha) (u) (hu)) the term u arrives while the next step is the premise of ha's kind
    # The same mask reserves named arguments, including deferred proofs.
    claimed = bool[steps.size]
    has_hole = false
    maxused = -1
    # Named arguments `(x := t)` and `(h := proof)`. Named terms are placed
    # first; the other arguments then fill the binders that were not named, in
    # order; named proofs come last, when their premises are known.
    all_args = args
    where = nil
    named = nil
    args.each -> (a0)
      if a0.kind == :named
        if named == nil
          named = []
        named.push(a0)
    if named != nil
      where = u32[0]
      plain = []
      args.each -> (a0)
        if a0.kind != :named
          plain.push(a0)
      args = plain
      named.each -> (na)
        idx = -1
        j = 0
        while j < steps.size
          if snames[j] == na.s && idx < 0
            idx = j
          j += 1
        if idx < 0
          exposed = expose_telescope(th)
          if exposed != nil
            return instantiate_to(goal, exposed, all_args, target, allow_open, hints, match_result, deferred_rw_by, hyp_names)
          fail("no argument named " + na.s + named_argument_hint(snames))
        if claimed[idx]
          fail("argument " + na.s + " is given twice")
        claimed[idx] = true
        where.push(idx)
      ni = 0
      while ni < named.size
        idx = where[ni]
        if steps[idx][0] == :all
          v = steps[idx][1]
          matched = match_term_argument(goal, mt, tvs, v, named[ni].kids[0], true)
          if matched == nil
            if pending_terms == nil
              pending_terms = []
            pending_terms.push([v, named[ni].kids[0]])
          elsif !matched
            fail("argument " + named[ni].s + " has the wrong type")
          if idx > maxused
            maxused = idx
        ni += 1
    while ai < args.size
      a = args[ai]
      a_is_hole = a.kind == :hole || (a.kind == :id && a.s == "_")
      isproof = a_is_hole ? false : proof_name?(goal, a)
      if isproof
        # Synthesize any now-determined leading typeclass dictionaries so `.Valid` guards can be auto-discharged
        steps.each -> (st)
          if st[0] == :all && !mt.tm.has_key?(var_key(st[1]))
            cty = ty_subst(st[1].ty, mt.ty)
            if @session.elab.is_class_ty?(cty) && !ty_vars(cty).any?(-> (tv) tvs.has_key?(tv))
              dict = synth_goal_instance(goal, cty)
              if dict != nil
                mt.m(st[1], dict, 0)
      while si < steps.size
        if claimed[si] || (steps[si][0] == :all && isproof)
          si += 1
        elsif isproof && steps[si][0] == :imp && !proofs.has_key?(si) && !deferred_by.has_key?(si)
          prem_auto = closed_or_nil(tm_subst(steps[si][1], mt.tm), pvars)
          if prem_auto != nil
            prem_auto = tm_inst_types(prem_auto, mt.ty)
          if prem_auto != nil
            vth_auto = implicit_guard(goal, prem_auto, steps[si][2])
            if vth_auto != nil
              proofs[si] = vth_auto
              if si > maxused
                maxused = si
              si += 1
            else
              break
          else
            break
        else
          break
      tstep = si
      if !isproof
        # Check if `a` explicitly supplies a dictionary of a class type
        arg_class_name = nil
        if !a_is_hole
          begin
            probe = elab_term_ast(goal, a, nil)
            pty = type_of(probe)
            if pty.tag == :c && @session.elab.is_class_ty?(pty)
              arg_class_name = pty.name
          rescue _e
            arg_class_name = nil
        # the earliest ∀ binder still unbound (skipping leading typeclass dictionaries unless explicitly passed)
        j = 0
        while j < steps.size
          if steps[j][0] == :all && !claimed[j] && !mt.tm.has_key?(var_key(steps[j][1]))
            sty = steps[j][1].ty
            if !@session.elab.is_class_ty?(sty) || (arg_class_name != nil && sty.tag == :c && sty.name == arg_class_name)
              break
          j += 1
        if j >= steps.size
          j = 0
          while j < steps.size && !(steps[j][0] == :all && !claimed[j] && !mt.tm.has_key?(var_key(steps[j][1])))
            j += 1
        if j < steps.size
          tstep = j
      if tstep >= steps.size
        if ai > 0
          # Instantiating a predicate may expose more logical arguments.
          # Replay the supplied prefix, then continue from its checked beta
          # conversion. Each retry consumes at least one source argument.
          prefix_args = arr_sub(args, 0, ai)
          if named != nil
            prefix_args = named + prefix_args
          prefix = instantiate_to(goal, th, prefix_args, nil, false, [], false, nil, hyp_names)
          resumed = @d.beta_norm_thm(prefix[0])
          return instantiate_to(goal, resumed, arr_sub(args, ai, args.size - ai), target, allow_open, hints, match_result, deferred_rw_by)
        # The remaining arguments belong to a telescope behind a definition.
        exposed = expose_telescope(th)
        if exposed != nil
          return instantiate_to(goal, exposed, all_args, target, allow_open, hints, match_result, deferred_rw_by, hyp_names)
        fail("too many arguments")
      if steps[tstep][0] == :all
        if a_is_hole
          has_hole = true
          if tstep > maxused
            maxused = tstep
          if tstep == si
            si += 1
          claimed[tstep] = true
        else
          v = steps[tstep][1]
          matched = match_term_argument(goal, mt, tvs, v, a, true)
          if matched == nil
            if pending_terms == nil
              pending_terms = []
            pending_terms.push([v, a])
            claimed[tstep] = true
          elsif !matched
            fail("argument has the wrong type")
          if tstep > maxused
            maxused = tstep
          if tstep == si
            si += 1
          else
            claimed[tstep] = true
      else
        if a_is_hole && allow_open
          if si > maxused
            maxused = si
          si += 1
        elsif a_is_hole && !allow_open
          prem = steps[si][1]
          prem_i = closed_or_nil(tm_subst(prem, mt.tm), pvars)
          if prem_i != nil
            prem_i = tm_inst_types(prem_i, mt.ty)
          if prem_i == nil
            fail("_: premise is not yet determined: " + tm_show(prem))
          pth = try_auto_premise(goal, prem_i)
          if pth == nil
            fail("_: could not automatically prove " + tm_show(prem_i))
          if si > maxused
            maxused = si
          proofs[si] = pth
          si += 1
        else
          prem = steps[si][1]
          prem_i = closed_or_nil(tm_subst(prem, mt.tm), pvars)
          if prem_i != nil
            prem_i = tm_inst_types(prem_i, mt.ty)
          if a.kind == :by && prem_i == nil && (target != nil || deferred_rw_by != nil)
            deferred_by[si] = a
            if si > maxused
              maxused = si
            si += 1
          else
            if si > maxused
              maxused = si
            pth = proof_ast(goal, a, prem_i)
            matched = match_application(mt, prem, pth.concl)
            if matched == nil && prem_i != nil
              # A hypothesis or projection can prove a definitionally equal alias.
              # Convert the supplied proof before matching the known premise; the
              # conversion preserves its assumptions and is replayed by the kernel.
              converted = try_defeq(pth, prem_i)
              if converted != nil
                matched = match_application(mt, prem, converted.concl)
                if matched != nil
                  pth = converted
            if matched == nil
              fail("argument proves " + tm_show(pth.concl) + " but the premise is " + tm_show(prem))
            mt = matched
            proofs[si] = pth
            si += 1
      ai += 1
    if named != nil
      ni = 0
      while ni < named.size
        idx = where[ni]
        if steps[idx][0] != :all
          na = named[ni].kids[0]
          prem = steps[idx][1]
          prem_i = closed_or_nil(tm_subst(prem, mt.tm), pvars)
          if prem_i != nil
            prem_i = tm_inst_types(prem_i, mt.ty)
          if na.kind == :by && prem_i == nil && (target != nil || deferred_rw_by != nil)
            deferred_by[idx] = na
          else
            pth = proof_ast(goal, na, prem_i)
            matched = match_application(mt, prem, pth.concl)
            if matched == nil && prem_i != nil
              converted = try_defeq(pth, prem_i)
              if converted != nil
                matched = match_application(mt, prem, converted.concl)
                if matched != nil
                  pth = converted
            if matched == nil
              fail("argument " + named[ni].s + " proves " + tm_show(pth.concl) + " but the premise is " + tm_show(tm_subst(prem, mt.tm)))
            mt = matched
            proofs[idx] = pth
          if idx > maxused
            maxused = idx
        ni += 1
    if pending_terms != nil
      pending_terms = pending_terms.select -> (item)
        matched = match_term_argument(goal, mt, tvs, item[0], item[1], target != nil)
        if matched != nil && !matched
          fail("argument has the wrong type")
        matched == nil
    if target != nil
      # Match the visible conclusions before expanding aliases in the target.
      # A large defined argument can occur under a rigid relation even when a
      # shorter prefix still has an implication at its head.
      # In backwards search an arithmetic rule concludes a comparison. Its
      # quantified and conditional prefixes are premises to open, and fully
      # expanding them can duplicate every definition in a large theorem.
      cmp = match_result ? dest_cmp_rel(target) : nil
      start = cmp != nil && numeric_type?(type_of(cmp[1])) ? steps.size : si
      if named != nil && start < maxused + 1
        # the goal is matched after the last binder a named argument reached
        start = maxused + 1
      found = -1
      [false, true].each -> (aliases)
        j = start
        while j <= steps.size && found < 0
          trial = aliases ? match_application_aliases(mt, curs[j], target) : match_application_folded(mt, curs[j], target)
          if trial != nil
            found = j
            mt = trial
          j += 1
      if found < 0 && args.size > 0 && deferred_by.size == 0
        # Expose a supplied predicate's telescope before definitional fitting
        # can erase a premise such as True. `apply` still opens that premise.
        prefix = instantiate_to(goal, th, all_args, nil, false, [], false, nil, hyp_names)
        resumed = @d.beta_norm_thm(prefix[0])
        if !tm_eq(resumed.concl, th.concl)
          return instantiate_to(goal, resumed, [], target, allow_open, hints)
      if found < 0
        # Preserve ordinary premise matching before trying aliases: computing
        # a whole implication can otherwise erase a trivially true premise.
        j = start
        while j <= steps.size && found < 0
          instantiated = closed_or_nil(tm_subst(curs[j], mt.tm), pvars)
          if instantiated != nil
            instantiated = tm_inst_types(instantiated, mt.ty)
            if try_defeq(k.assume(instantiated), target) != nil
              found = j
          j += 1
      if found < 0 && args.size == 0 && !match_result
        # The statement's conclusion may be a definition whose telescope ends in the goal.
        exposed = expose_telescope(th)
        if exposed != nil
          return instantiate_to(goal, exposed, all_args, target, allow_open, hints, match_result, deferred_rw_by, hyp_names)
      if found < 0
        if match_result
          # The search loop discards failed matches. Pretty-print only
          # when applying a theorem requested by the author.
          fail("auto: rule did not match")
        fail("cannot match " + tm_show(cur) + " with goal " + tm_show(target))
      steps = arr_sub(steps, 0, found)
      if (allow_open || has_hole || deferred_by.size > 0) && mt.tm.size < pvars.size && (goal.hyps.size > 0 || hints.size > 0)
        mt = infer_from_premises(goal, steps, mt, hints, match_result)
    elsif (has_hole || deferred_by.size > 0) && mt.tm.size < pvars.size && (goal.hyps.size > 0 || hints.size > 0)
      mt = infer_from_premises(goal, steps, mt, hints)
    if pending_terms != nil
      pending_terms.each -> (item)
        if !match_term_argument(goal, mt, tvs, item[0], item[1], false)
          fail("argument has the wrong type")
    # Auto-synthesize leading typeclass dictionaries and bundled .Valid guards
    steps.each -> (st)
      if st[0] == :all && !mt.tm.has_key?(var_key(st[1]))
        cty = ty_subst(st[1].ty, mt.ty)
        if @session.elab.is_class_ty?(cty) && !ty_vars(cty).any?(-> (tv) tvs.has_key?(tv))
          dict = synth_goal_instance(goal, cty)
          if dict != nil
            mt.m(st[1], dict, 0)
    vsi = 0
    while vsi < steps.size
      if steps[vsi][0] == :imp && !proofs.has_key?(vsi) && !deferred_by.has_key?(vsi)
        prem_v = closed_or_nil(tm_subst(steps[vsi][1], mt.tm), pvars)
        if prem_v != nil
          prem_v = tm_inst_types(prem_v, mt.ty)
          vth = implicit_guard(goal, prem_v, steps[vsi][2])
          if vth != nil
            proofs[vsi] = vth
            if vsi > maxused
              maxused = vsi
      vsi += 1
    if deferred_by.size > 0 && (target != nil || deferred_rw_by == nil)
      dsi = 0
      while dsi < steps.size
        if deferred_by.has_key?(dsi) && !proofs.has_key?(dsi)
          dprem = closed_or_nil(tm_subst(steps[dsi][1], mt.tm), pvars)
          if dprem == nil
            fail("(by …) needs a known statement here")
          dprem = tm_inst_types(dprem, mt.ty)
          proofs[dsi] = proof_ast(goal, deferred_by[dsi], dprem)
        dsi += 1
    # build the theorem
    thx = t
    if mt.ty.size > 0
      thx = k.inst_type(thx, mt.ty)
    if target == nil && deferred_rw_by != nil && deferred_by.size > 0
      gens_rw = []
      rem_conds = []
      si = 0
      while si < steps.size
        st = steps[si]
        if st[0] == :all
          v = st[1]
          kk = var_key(v)
          if mt.tm.has_key?(kk)
            thx = k.spec(mt.tm[kk], thx)
          else
            fv = mk_var(fresh_name_from_set(v.name.slice(1, v.name.size - 1), used_names), ty_subst(v.ty, mt.ty))
            gens_rw.push(fv)
            thx = k.spec(fv, thx)
        elsif st[0] == :imp
          prem = dest_binop(thx.concl, "⇒")[0]
          if proofs.has_key?(si)
            thx = k.mp(thx, fit_concl(proofs[si], prem))
          else
            rem_conds.push(prem)
            deferred_rw_by.push(deferred_by[si])
            thx = @d.undisch(thx)
        si += 1
      ri = rem_conds.size - 1
      while ri >= 0
        thx = k.disch(rem_conds[ri], thx)
        ri -= 1
      return [regen(thx, gens_rw), []]
    open = []
    gens = []
    kept = []
    si = 0
    while si < steps.size
      st = steps[si]
      if st[0] == :all
        v = st[1]
        kk = var_key(v)
        if !mt.tm.has_key?(kk)
          # partial application (`have k := thm a b`): nothing after this binder was supplied, so keep it quantified
          if target == nil && si > maxused
            return [regen(redischarge(thx, kept), gens), open]
          if target == nil
            # a later premise was supplied: instantiate with a fresh variable and generalize back at the end
            fv = mk_var(fresh_name_from_set(v.name.slice(1, v.name.size - 1), used_names), ty_subst(v.ty, mt.ty))
            gens.push(fv)
            thx = k.spec(fv, thx)
            si += 1
            next
          if target != nil || !allow_open
            fail("cannot infer argument " + v.name.slice(1, v.name.size - 1) + " of the theorem")
          # leave universally quantified: stop here
          return [thx, open]
        val = mt.tm[kk]
        thx = k.spec(val, thx)
      elsif st[0] == :not
        prem = dest_unop(thx.concl, "¬")
        if proofs.has_key?(si)
          thx = k.not_elim(thx, fit_concl(proofs[si], prem))
        else
          if !allow_open
            fail("missing proof of premise " + tm_show(prem))
          open.push(prem)
          thx = k.not_elim(thx, k.assume(prem))
      else
        prem = dest_binop(thx.concl, "⇒")[0]
        if proofs.has_key?(si)
          pth = proofs[si]
          thx = k.mp(thx, fit_concl(pth, prem))
        else
          if !allow_open
            if target == nil
              if si > maxused
                return [regen(redischarge(thx, kept), gens), open]
              # a later binder was named: this premise stays a hypothesis of the result
              kept.push(prem)
              thx = @d.undisch(thx)
              si += 1
              next
            fail("missing proof of premise " + tm_show(prem))
          open.push(prem)
          thx = @d.undisch(thx)
      si += 1
    [regen(redischarge(thx, kept), gens), open]

  -> redischarge(th, kept)
    i = kept.size - 1
    while i >= 0
      th = @k.disch(kept[i], th)
      i -= 1
    th

  -> named_argument_hint(snames)
    known = []
    snames.each -> (n)
      if n != nil && !known.include?(n) && known.size < 16
        known.push(n)
    known.size == 0 ? " (its arguments have no names here)" : " (its arguments are " + known.join(", ") + ")"

  # Names of a theorem's hypothesis binders, for `(h := proof)`; none for a local hypothesis.
  -> hyp_names_for(goal, name)
    if goal.hyp(name) != nil
      return nil
    @session.elab.resolve_candidates(name).each -> (candidate)
      if @session.hyp_names.has_key?(candidate)
        return @session.hyp_names[candidate]
    nil

  # Compress repeated numeric factors without expanding their contents.
  # Prove v*v = v^2 once per type, then instantiate at the actual operand.
  -> application_square?(t)
    pair = dest_binop(t, "*")
    pair != nil && tm_eq(pair[0], pair[1]) && ["nat", "int", "rat", "real"].include?(type_of(pair[0]).name)

  -> application_square_conv(t, budget)
    budget[0] -= 1
    if budget[0] < 0
      fail("application: square normalization limit")
    th = nil
    if t.tag == :app
      f = application_square_conv(t.a, budget)
      x = application_square_conv(t.b, budget)
      if f != nil || x != nil
        th = @k.mk_comb(f == nil ? @k.refl(t.a) : f, x == nil ? @k.refl(t.b) : x)
    elsif t.tag == :lam
      opened = dest_lam_fresh(t, [t])
      body = application_square_conv(opened[1], budget)
      if body != nil
        th = @k.abs_rule(opened[0], body)
    cur = th == nil ? t : dest_binop(th.concl, "=")[1]
    if application_square?(cur)
      base = dest_binop(cur, "*")[0]
      ty = type_of(base)
      rule = @application_squares[ty.name]
      if rule == nil
        v = mk_var("square", ty)
        product = mk_apps(@k.mk_const("*", ty_funs([ty, ty], ty)), [v, v])
        power = mk_apps(@k.mk_const("^", ty_funs([ty, ty_nat], ty)), [v, mk_lit(2, ty_nat)])
        rule = @k.gen(v, @k.ring_eq(product, power))
        @application_squares[ty.name] = rule
      step = @k.spec(base, rule)
      th = th == nil ? step : @k.trans(th, step)
    th

  -> application_square_normalization(t)
    if (t.search_ops & TERM_SQUARE_PRODUCT) == 0
      return nil
    bucket = @application_square_cache[t.h]
    if bucket != nil
      bucket.each -> (entry)
        if tm_eq(entry[0], t)
          return entry[1]
    conv = nil
    begin
      conv = application_square_conv(t, [128])
    rescue e
      0
    if @application_square_cache.size < 256
      if bucket == nil
        bucket = []
        @application_square_cache[t.h] = bucket
      bucket.push([t, conv])
    conv

  -> try_square_fit(th, target)
    if ((th.concl.search_ops | target.search_ops) & TERM_SQUARE_PRODUCT) == 0
      return nil
    left_head = strip_app(th.concl)[0]
    right_head = spine_head(target)
    if [:const, :var].include?(left_head.tag) && [:const, :var].include?(right_head.tag) && !tm_eq(left_head, right_head)
      return nil
    a = application_square_normalization(th.concl)
    b = application_square_normalization(target)
    if a == nil && b == nil
      return nil
    left = a == nil ? th.concl : dest_binop(a.concl, "=")[1]
    right = b == nil ? target : dest_binop(b.concl, "=")[1]
    if !tm_eq(left, right)
      return nil
    result = a == nil ? th : @k.eq_mp(a, th)
    b == nil ? result : @k.eq_mp(@k.sym(b), result)

  -> match_application_squares(mt, pattern, target)
    a = application_square_normalization(pattern)
    b = application_square_normalization(target)
    if a == nil && b == nil
      return nil
    mt.match_instantiated(@d, a == nil ? pattern : dest_binop(a.concl, "=")[1], b == nil ? target : dest_binop(b.concl, "=")[1])

  -> match_application(mt, pattern, target)
    matched = match_application_folded(mt, pattern, target)
    matched == nil ? match_application_aliases(mt, pattern, target) : matched

  -> match_application_folded(mt, pattern, target)
    if distinct_proposition_heads?(pattern, target)
      return nil
    trial = mt.clone
    if trial.m(pattern, target, 0)
      return trial
    trial = mt.clone
    if trial.m(pattern, @d.beta_norm_term(target), 0)
      return trial
    trial = mt.clone
    if trial.m(@d.beta_eta_term(pattern), @d.beta_eta_term(target), 0)
      return trial
    matched = mt.match_instantiated(@d, pattern, target)
    if matched != nil
      return matched
    begin
      matched = mt.match_instantiated(@d, pattern, target, true)
      if matched != nil
        return matched
    rescue e
      0
    match_application_squares(mt, pattern, target)

  -> match_application_aliases(mt, pattern, target)
    # Expose target-side definitions absent from the theorem's vocabulary.
    # Keep shared operations (such as sum_below) folded while inferring args.
    protected = {}
    application_constants(pattern, protected)
    rules = []
    application_aliases(target, protected, {}, rules, [8])
    if rules.empty?()
      return nil
    begin
      # Infer arguments before a reflexive equality or other outer proposition
      # simplifies to True and loses the structure needed by the theorem.
      # First try the outer alias alone. Recursively expanding its body
      # can turn a composable function argument (e.g. a Cauchy product)
      # into a recursor before higher-order matching extracts the factors.
      if rules.size > 1 && rules[0].rhs.tag == :lam
        shallow = application_alias_forms(target, [rules[0]])[2]
        if shallow != nil
          matched = mt.match_instantiated(@d, pattern, dest_binop(shallow.concl, "=")[1])
          if matched != nil
            return matched
      forms = application_alias_forms(target, rules)
      inner = forms[2]
      if inner != nil
        expanded = dest_binop(inner.concl, "=")[1]
        matched = mt.match_instantiated(@d, pattern, expanded)
        if matched == nil
          matched = match_application_squares(mt, pattern, expanded)
        if matched != nil
          return matched
      conv = forms[3]
      if conv == nil
        conv = Simp.new(@d, rules).finish_simp_opt(target, 0, inner)
        if conv == nil
          conv = @k.refl(target)
        forms[3] = conv
      expanded = dest_binop(conv.concl, "=")[1]
      matched = mt.match_instantiated(@d, pattern, expanded)
      return matched == nil ? match_application_squares(mt, pattern, expanded) : matched
    rescue err
      # This expansion was speculative. A later premise or conclusion can match.
      return nil

  # The same target is matched against many theorem prefixes. Only the
  # ordered rewrite rules determine its two conversions, not the matcher.
  -> application_alias_forms(target, rules)
    cache = application_conversions.aliases
    slot = target.h
    rules.each -> (rule) slot = (slot * 31 + rule.th.concl.h) % 64
    forms = cache[slot]
    if forms != nil && tm_eq(forms[0], target) && forms[1] == rules
      return forms
    forms = [target, rules, Simp.new(@d, rules).simp_definition_conv(target, true), nil]
    cache[slot] = forms
    forms

  -> application_constants(t, names)
    if t.tag == :const
      names[t.name] = true
    elsif t.tag == :app
      application_constants(t.a, names)
      application_constants(t.b, names)
    elsif t.tag == :lam
      application_constants(t.b, names)

  # Retain a record field as a projection rather than unfolding its recursor.
  # Use only closed, unconditional, kernel-only constructor equations.
  -> application_projection_rules(t)
    if !t.ty.fun?
      return []
    info = @k.inductives[t.ty.dom.name]
    candidates = @session.simp_by_head[t.name]
    if info == nil || info.ctors.size != 1 || candidates == nil
      return []
    out = []
    candidates.each -> (r)
      if r.is_eq && r.conds.size == 0 && r.th.hyps.size == 0 && r.th.tags.size == 0 && r.rhs.tag == :var
        lhs = strip_app(r.lhs)
        if lhs[0].tag == :const && lhs[0].name == t.name && lhs[1].size == 1
          ctor = strip_app(lhs[1][0])
          if ctor[0].tag == :const && ctor[0].name == info.ctors[0][0] && ctor[1].size == info.ctors[0][1].size
            fields = true
            selected = false
            ctor[1].each -> (arg)
              if arg.tag != :var
                fields = false
              if tm_eq(arg, r.rhs)
                selected = true
            if fields && selected
              out.push(r)
    out

  -> application_aliases(t, protected, seen, rules, budget)
    if budget[0] <= 0
      return 0
    if t.tag == :const
      if !protected.has_key?(t.name) && !seen.has_key?(t.name)
        seen[t.name] = true
        projections = application_projection_rules(t)
        if projections.size > 0
          budget[0] -= 1
          projections.each -> (rule) rules.push(rule)
          return 0
        definition = @k.defs[t.name]
        if definition != nil
          budget[0] -= 1
          rule_cache = application_conversions.rules
          rule = rule_cache[t.name]
          if rule == nil
            rule = make_rule(@d, definition, t.name)
            rule_cache[t.name] = rule
          rules.push(rule)
          application_aliases(dest_binop(definition.concl, "=")[1], protected, seen, rules, budget)
    elsif t.tag == :app
      application_aliases(t.a, protected, seen, rules, budget)
      application_aliases(t.b, protected, seen, rules, budget)
    elsif t.tag == :lam
      application_aliases(t.b, protected, seen, rules, budget)
    0

  -> regen(thx, gens)
    i = gens.size - 1
    while i >= 0
      thx = @k.gen(gens[i], thx)
      i -= 1
    thx

