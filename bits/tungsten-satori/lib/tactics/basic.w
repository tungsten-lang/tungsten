# Core structural tactics: intro, apply, have, obtain, cases, induction.

+ Prover
  # ---------------------------------------------------------------------------
  # Tactics

  -> tac_intro(g, args, all)
    if all
      count = 0
      while intro_able?(g.goal.concl) && count <= 64
        g = intro1(g, "_")
        count += 1
      return g
    if args.size == 0
      return intro1(g, "_")
    pats = []
    idx = 0
    while idx < args.size
      tk = args[idx].text
      if tk == "⟨" || tk == "("
        close_tk = tk == "⟨" ? "⟩" : ")"
        depth = 1
        j = idx + 1
        while j < args.size && depth > 0
          if args[j].text == tk
            depth += 1
          elsif args[j].text == close_tk
            depth -= 1
          j += 1
        pats.push(arr_sub(args, idx, j - idx))
        idx = j
      else
        pats.push([args[idx]])
        idx += 1
    leaves = [g]
    pats.each -> (pat)
      next_leaves = []
      leaves.each -> (lg)
        if pat.size == 1 && pat[0].text != "rfl"
          next_leaves.push(intro1(lg, pat[0].text))
        else
          tmp = fresh_hyp_name(lg.goal)
          lg1 = intro1(lg, tmp)
          th = @k.assume(lg1.goal.hyp(tmp))
          next_leaves = next_leaves + destruct(lg1, th, pat)
      leaves = next_leaves
    leaves.size > 0 ? leaves[0] : g

  -> intro_able?(c)
    q = dest_unop(c, "∀")
    (q != nil && q.tag == :lam) || dest_binop(c, "⇒") != nil || dest_unop(c, "¬") != nil

  -> intro1(g, nm)
    goal = g.goal
    c = goal.concl
    q = dest_unop(c, "∀")
    if q != nil && q.tag == :lam
      base = nm
      if nm == "_"
        base = q.name
        if base == nil || base == ""
          base = "x"
      vname = fresh_name(base, goal.all_terms)
      v = mk_var(vname, q.ty)
      ng = Goal.new(goal.fixes + [[base, v]], goal.hyps, tm_instantiate(q.b, v, 0))
      refs = refine(g, [ng], ->(ts) @k.gen(v, ts[0]))
      return refs[0]
    pq = dest_binop(c, "⇒")
    if pq != nil
      hn = nm
      if nm == "_"
        hn = fresh_hyp_name(goal)
      p = pq[0]
      ng = Goal.new(goal.fixes, goal.hyps + [[hn, p]], pq[1])
      refs = refine(g, [ng], ->(ts) @k.disch(p, ts[0]))
      return refs[0]
    np = dest_unop(c, "¬")
    if np != nil
      hn = nm
      if nm == "_"
        hn = fresh_hyp_name(goal)
      ng = Goal.new(goal.fixes, goal.hyps + [[hn, np]], @k.false_tm)
      refs = refine(g, [ng], ->(ts) @k.not_intro(np, ts[0]))
      return refs[0]
    conv = proof_head_conv(c, ["∀", "⇒", "¬"], 8)
    if conv != nil
      unfolded = dest_binop(conv.concl, "=")[1]
      refs = refine(g, [goal.with_concl(unfolded)], ->(ts) @k.eq_mp(@k.sym(conv), ts[0]))
      return intro1(refs[0], nm)
    fail("intro: goal is not ∀, → or ¬: " + tm_show(c))

  -> tac_apply(g, args)
    if args.size == 0
      fail("apply needs a theorem")
    e = parse_expr_toks(args)
    proj_sp = extract_projected_thm(g.goal, e)
    r = nil
    if proj_sp != nil && proj_sp[2]
      r = instantiate_to(g.goal, proj_sp[0], proj_sp[1], g.goal.concl, true)
    else
      sp = @session.elab.ast_spine(e)
      head = sp[0]
      if head.kind != :id
        fail("apply: expected a theorem name")
      th = lookup_proof(g.goal, head.s)
      if th == nil
        fail("unknown theorem '" + head.s + "'")
      r = instantiate_to(g.goal, th, shape_thm_args(g.goal, head.s, sp[1]), g.goal.concl, true, [], false, nil, hyp_names_for(g.goal, head.s))
    thx = r[0]
    prems = r[1]
    subs = []
    prems.each -> (p)
      subs.push(g.goal.with_concl(@d.beta_norm_term(p)))
    goalc = g.goal.concl
    just = ->(ts)
      res = thx
      i = 0
      while i < prems.size
        pt = fit_concl(ts[i], prems[i])
        res = @d.prove_hyp(pt, res)
        i += 1
      fit_concl(res, goalc)
    refine(g, subs, just)

  -> tac_assumption(g)
    th = find_assumption(g.goal)
    if th == nil
      fail("assumption: no hypothesis matches the goal")
    close(g, th)

  -> find_assumption(goal)
    c = goal.concl
    goal.hyps.each -> (h)
      if tm_eq(h[1], c)
        return @k.assume(h[1])
    if is_const?(c, "⊤")
      return @k.truth
    goal.hyps.each -> (h)
      if is_const?(h[1], "⊥")
        return @k.false_elim(@k.assume(h[1]), c)
    goal.hyps.each -> (h)
      fitted = try_square_fit(@k.assume(h[1]), c)
      if fitted != nil
        return fitted
    if !goal.hyps.empty?()
      return assumption_under_definition(goal)
    nil

  # A rule may ask for a named property when the caller supplied its
  # defining formula. Unfold just the predicate heads, never their arguments.
  -> assumption_under_definition(goal)
    c = goal.concl
    head = spine_head(c)
    if head.tag != :const
      return nil
    conversion = nil
    if !ASSUMPTION_CONNECTIVES.include?(head.name)
      if @k.defs[head.name] == nil
        return nil
      conversion = proof_head_conv(c, ASSUMPTION_CONNECTIVES, 4)
      if conversion == nil
        return nil
      c = conversion.concl.b
    attempts = 8
    goal.hyps.each -> (h)
      t = h[1]
      step = nil
      if !tm_eq(t, c)
        source = spine_head(t)
        if attempts <= 0 || source.tag != :const || @k.defs[source.name] == nil
          next
        attempts -= 1
        step = proof_head_conv(t, ASSUMPTION_CONNECTIVES, 4)
        if step == nil || !tm_eq(step.concl.b, c)
          next
      proof = @k.assume(t)
      if step != nil
        proof = @k.eq_mp(step, proof)
      return conversion == nil ? proof : @k.eq_mp(@k.sym(conversion), proof)
    nil

  # Tactic and term forms must agree. A named predicate such as
  # singleton membership may expose its equation only after application.
  -> reflexivity(c)
    conversion = nil
    sides = dest_binop(c, "=")
    if sides == nil
      conversion = proof_head_conv(c, ["="], 4)
      if conversion != nil
        sides = dest_binop(conversion.concl.b, "=")
      if sides == nil
        fail("rfl: goal is not an equation")
    if tm_eq(sides[0], sides[1])
      proof = @k.refl(sides[0])
    else
      a = @k.compute(sides[0])
      b = @k.compute(sides[1])
      if !tm_eq(a.concl.b, b.concl.b)
        fail("rfl: sides are not definitionally equal")
      proof = @k.trans(a, @k.sym(b))
    conversion == nil ? proof : @k.eq_mp(@k.sym(conversion), proof)

  -> tac_rfl(g)
    close(g, reflexivity(g.goal.concl))

  -> tac_trivial(g)
    th = find_assumption(g.goal)
    if th != nil
      return close(g, th)
    begin
      return tac_rfl(g)
    rescue e
      0
    tac_decide(g)

  -> tac_constructor(g)
    goal = g.goal
    c = goal.concl
    pq = dest_binop(c, "∧")
    if pq != nil
      return refine(g, [goal.with_concl(pq[0]), goal.with_concl(pq[1])], ->(ts) @k.conj(ts[0], ts[1]))
    e = dest_binop(c, "=")
    if e != nil && type_of(e[0]).name == "bool"
      l = e[0]
      r = e[1]
      return refine(g, [goal.with_concl(@k.bin("⇒", l, r)), goal.with_concl(@k.bin("⇒", r, l))], ->(ts) @k.deduct_antisym(@d.undisch(ts[1]), @d.undisch(ts[0])))
    if is_const?(c, "⊤")
      return close(g, @k.truth)
    conv = proof_head_conv(c, ["∧", "=", "⊤"])
    if conv != nil
      sides = dest_binop(conv.concl.b, "=")
      if sides == nil || type_of(sides[0]).name == "bool"
        refs = refine(g, [goal.with_concl(conv.concl.b)], ->(ts) @k.eq_mp(@k.sym(conv), ts[0]))
        return tac_constructor(refs[0])
    fail("constructor: goal is not ∧, ↔ or True")

  # `refine ⟨h1, ?_, h3⟩`: an anonymous constructor whose `?_` (or bare `_`) items stay open as
  # new goals, left to right. Nested `⟨...⟩` items may hold holes too. Any other argument is `apply`.
  -> tac_refine(g, args)
    e = nil
    begin
      e = parse_expr_toks(args)
    rescue _e
      e = nil
    while e != nil && e.kind == :paren
      e = e.kids[0]
    if e != nil && e.kind == :anon && !refine_has_hole?(e)
      return close(g, fit(g, proof_ast(g.goal, e, g.goal.concl)))
    if e == nil || e.kind != :anon || !refine_has_hole?(e)
      return tac_apply(g, args)
    goal = g.goal
    holes = []
    build = refine_anon(goal, e.kids, goal.concl, holes)
    refine(g, holes.map(->(c) goal.with_concl(c)), build)

  -> refine_has_hole?(e)
    while e.kind == :paren
      e = e.kids[0]
    if refine_hole?(e)
      return true
    if e.kind != :anon
      return false
    e.kids.any?(->(k) refine_has_hole?(k))

  -> refine_hole?(e)
    e.kind == :hole || (e.kind == :id && (e.s == "_" || e.s == "?_"))

  -> refine_item(goal, item, expected, holes)
    while item.kind == :paren
      item = item.kids[0]
    if refine_hole?(item)
      idx = holes.size
      holes.push(expected)
      return ->(ts) ts[idx]
    if item.kind == :anon && refine_has_hole?(item)
      return refine_anon(goal, item.kids, expected, holes)
    th = fit_concl(proof_ast(goal, item, expected), expected)
    ->(ts) th

  -> refine_anon(goal, items, c, holes)
    if items.size < 2
      fail("refine ⟨...⟩ needs at least two components")
    tail = arr_sub(items, 1, items.size - 1)
    ex = dest_unop(c, "∃")
    if ex != nil && ex.tag == :lam
      if refine_hole?(items[0])
        fail("refine ⟨...⟩: an existential witness cannot be a hole")
      w = elab_term_ast(goal, items[0], ex.ty)
      body = tm_instantiate(ex.b, w, 0)
      rest = items.size == 2 ? refine_item(goal, items[1], body, holes) : refine_anon(goal, tail, body, holes)
      return ->(ts) @k.exists_intro(c, w, fit_concl(rest.call(ts), body))
    pq = dest_binop(c, "∧")
    if pq != nil
      a = refine_item(goal, items[0], pq[0], holes)
      b = items.size == 2 ? refine_item(goal, items[1], pq[1], holes) : refine_anon(goal, tail, pq[1], holes)
      return ->(ts) @k.conj(fit_concl(a.call(ts), pq[0]), fit_concl(b.call(ts), pq[1]))
    conv = proof_head_conv(c, ["∃", "∧"])
    if conv != nil
      inner = refine_anon(goal, items, conv.concl.b, holes)
      return ->(ts) @k.eq_mp(@k.sym(conv), inner.call(ts))
    fail("refine ⟨...⟩: goal is not ∃ or ∧: " + tm_show(c))

  -> tac_left_right(g, left)
    goal = g.goal
    pq = dest_binop(goal.concl, "∨")
    if pq == nil
      conv = proof_head_conv(goal.concl, ["∨"])
      if conv != nil
        refs = refine(g, [goal.with_concl(conv.concl.b)], ->(ts) @k.eq_mp(@k.sym(conv), ts[0]))
        return tac_left_right(refs[0], left)
      fail("left/right: goal is not a disjunction")
    if left
      refine(g, [goal.with_concl(pq[0])], ->(ts) @k.disj1(ts[0], pq[1]))
    else
      refine(g, [goal.with_concl(pq[1])], ->(ts) @k.disj2(pq[0], ts[0]))

  -> tac_use(g, args)
    goal = g.goal
    parts = split_top(args, ",")
    cur = g
    parts.each -> (p)
      gg = cur.goal
      c = gg.concl
      ex = dest_unop(c, "∃")
      if ex == nil || ex.tag != :lam
        conv = proof_head_conv(c, ["∃"])
        if conv != nil
          refs0 = refine(cur, [gg.with_concl(conv.concl.b)], ->(ts) @k.eq_mp(@k.sym(conv), ts[0]))
          cur = refs0[0]
          gg = cur.goal
          c = gg.concl
          ex = dest_unop(c, "∃")
      if ex == nil || ex.tag != :lam
        fail("use: goal is not an existential")
      w = elab_term(gg, p, ex.ty)
      body = tm_instantiate(ex.b, w, 0)
      refs = refine(cur, [gg.with_concl(body)], ->(ts) @k.exists_intro(c, w, ts[0]))
      cur = refs[0]
    # try to close trivially (skip decide on open compound/quantified goals so
    # analytic proofs do not wastefully unfold huge definitions in KEval)
    begin
      th = find_assumption(cur.goal)
      if th != nil
        close(cur, th)
      else
        closed_rfl = false
        begin
          tac_rfl(cur)
          closed_rfl = true
        rescue e_rfl
          0
        if !closed_rfl
          cc = cur.goal.concl
          if tm_frees(cc).empty? || (dest_binop(cc, "∧") == nil && dest_binop(cc, "⇒") == nil && dest_unop(cc, "∀") == nil && dest_unop(cc, "∃") == nil)
            tac_decide(cur)
    rescue e
      0
    cur

  -> tac_exfalso(g)
    c = g.goal.concl
    refine(g, [g.goal.with_concl(@k.false_tm)], ->(ts) @k.false_elim(ts[0], c))

  -> tac_by_contra(g, args)
    goal = g.goal
    c = goal.concl
    hn = "h"
    if args.size > 0
      hn = args[0].text
    nc = @k.neg_tm(c)
    # if goal is ¬p, assume p instead
    p = dest_unop(c, "¬")
    if p != nil
      ng = Goal.new(goal.fixes, goal.hyps + [[hn, p]], @k.false_tm)
      return refine(g, [ng], ->(ts) @k.not_intro(p, ts[0]))
    ng = Goal.new(goal.fixes, goal.hyps + [[hn, nc]], @k.false_tm)
    refine(g, [ng], ->(ts) classical_by_contra(c, ts[0]))

  # by_cases h : P  — two goals, with h : P and with h : ¬P (excluded middle)
  -> tac_by_cases(g, args)
    goal = g.goal
    name = "h"
    rest = args
    if args.size > 1 && args[0].kind == :id && args[1].text == ":"
      name = args[0].text
      rest = arr_sub(args, 2, args.size - 2)
    p = elab_term(goal, rest, ty_bool)
    g1 = goal.add_hyp(name, p)
    g2 = goal.add_hyp(name, @k.neg_tm(p))
    refine(g, [g1, g2], ->(ts) @k.disj_cases(@k.excluded_middle(p), ts[0], ts[1]))

  # from ¬c ⊢ ⊥ derive ⊢ c
  -> classical_by_contra(c, th)
    k = @k
    em = k.excluded_middle(c)
    yes = k.assume(c)
    no = k.false_elim(th, c)
    k.disj_cases(em, yes, no)

  -> tac_contradiction(g)
    goal = g.goal
    c = goal.concl
    goal.hyps.each -> (h)
      p = h[1]
      if is_const?(p, "⊥")
        return close(g, @k.false_elim(@k.assume(p), c))
      np = dest_unop(p, "¬")
      if np != nil
        goal.hyps.each -> (h2)
          if tm_eq(h2[1], np)
            f = @k.not_elim(@k.assume(p), @k.assume(np))
            return close(g, @k.false_elim(f, c))
        e = dest_binop(np, "=")
        if e != nil && tm_eq(e[0], e[1])
          f = @k.not_elim(@k.assume(p), @k.refl(e[0]))
          return close(g, @k.false_elim(f, c))
      # decidable false hypothesis
      begin
        r = @k.compute(p)
        if is_const?(dest_binop(r.concl, "=")[1], "⊥")
          f = @k.eq_mp(r, @k.assume(p))
          return close(g, @k.false_elim(f, c))
      rescue e
        0
    fail("contradiction: none found")

  # set x [: T] := value [with hx]. With fold=true, fold exact occurrences in
  # this branch; with fold=false (`let` / `set!`), introduce x and hx without
  # rewriting existing hypotheses or conclusion. Instantiating x in its finished
  # proof restores the original context.
  -> tac_set(g, args, fold = true, block = [])
    goal = g.goal
    if block != nil && block.size > 0
      args = args + []
      flatten_block(block, args)
    assign = find_top(args, ":=", 0)
    if assign < 1 || args[0].kind != :id || (assign != 1 && (assign < 3 || args[1].text != ":"))
      fail("set: expected 'name := value' or 'name : type := value'")
    name = args[0].text
    eqname = name + "_def"
    stop = find_top(args, "with", assign + 1)
    if stop < 0
      stop = args.size
    elsif stop + 2 == args.size && args[stop + 1].kind == :id
      eqname = args[stop + 1].text
    else
      fail("set: expected an equation name after 'with'")
    if stop == assign + 1
      fail("set: expected a value after ':='")
    expected = nil
    if assign > 1
      expected = @session.elab.elab_type(parse_type_toks(arr_sub(args, 2, assign - 2)))
    value = elab_term(goal, arr_sub(args, assign + 1, stop - assign - 1), expected)
    variable = mk_var(fresh_name(name, goal.all_terms + [value]), type_of(value))
    equation = @k.eq_tm(variable, value)
    hyps = fold ? (goal.hyps.map -> (h) [h[0], set_occurrences(h[1], value, variable)]) : goal.hyps
    body = fold ? set_occurrences(goal.concl, value, variable) : goal.concl
    subgoal = Goal.new(goal.fixes + [[name, variable]], hyps + [[eqname, equation]], body)
    refine(g, [subgoal], ->(ts) @d.prove_hyp(@k.refl(value), @k.inst(ts[0], [[variable, value]])))

  # Both needle and replacement are locally closed. Bound indices in a body
  # cannot equal their free variables, including under a shadowing binder.
  -> set_occurrences(t, needle, variable)
    if tm_eq(t, needle)
      return variable
    if t.tag == :app
      a = set_occurrences(t.a, needle, variable)
      b = set_occurrences(t.b, needle, variable)
      if a != t.a || b != t.b
        return mk_app_raw(a, b)
    elsif t.tag == :lam
      b = set_occurrences(t.b, needle, variable)
      if b != t.b
        return mk_lam_raw(t.name, t.ty, b)
    t

  -> tac_have(g, args, block, line)
    goal = g.goal
    # have name : P := proof | have name : P (block) | have name := proof-expr | have : P
    name = "this"
    i = 0
    if args.size > 0 && args[0].kind == :id && args.size > 1 && (args[1].text == ":" || args[1].text == ":=")
      name = args[0].text
      i = 1
    rest = arr_sub(args, i, args.size - i)
    k = find_top(rest, ":=", 0)
    prop = nil
    proof_toks = nil
    if rest.size > 0 && rest[0].text == ":"
      if k < 0
        prop = elab_term(goal, arr_sub(rest, 1, rest.size - 1), ty_bool)
      else
        prop = elab_term(goal, arr_sub(rest, 1, k - 1), ty_bool)
        proof_toks = arr_sub(rest, k + 1, rest.size - k - 1)
    elsif rest.size > 0 && rest[0].text == ":="
      proof_toks = arr_sub(rest, 1, rest.size - 1)
    else
      fail("have: expected ':' or ':='")
    th = nil
    trailing_toks = nil
    if proof_toks != nil && proof_toks.size > 0 && proof_toks[0].text == "by"
      inline_toks = arr_sub(proof_toks, 1, proof_toks.size - 1)
      if block.size == 0
        if prop == nil
          fail("have: ':= by ...' requires a type annotation ': P'")
        parts = []
        split_top(inline_toks, ";").each -> (p)
          if p.size > 0
            parts.push(p)
        sub = Prover.new(@session)
        root = GoalRef.new(goal.with_concl(prop), nil, 0)
        sub.goals = [root]
        pi = 0
        while pi < parts.size
          sub.run_node(TacNode.new(parts[pi], [], line))
          pi += 1
          if sub.goals.size == 0
            break
        if sub.goals.size > 0
          fail("unsolved goals in subproof:\n" + sub.goals[0].goal.show(@k))
        th = root.thm
        if pi < parts.size
          trailing_toks = []
          while pi < parts.size
            if trailing_toks.size > 0
              trailing_toks.push(Tok.new(:sym, ";", line, 0))
            parts[pi].each -> (tk)
              trailing_toks.push(tk)
            pi += 1
      else
        th = run_subproof(goal, prop, by_nodes(inline_toks, block, line))
    elsif proof_toks != nil
      th = proof_ast(goal, parse_expr_toks(proof_toks, block), prop)
      if prop != nil
        th = fit_concl(th, prop)
      else
        prop = th.concl
    else
      th = run_subproof(goal, prop, block)
    hp = th.concl
    if prop != nil
      hp = prop
    ng = goal.add_hyp(name, hp)
    refine(g, [ng], ->(ts) @d.prove_hyp(th, ts[0]))
    if trailing_toks != nil && trailing_toks.size > 0
      run_node(TacNode.new(trailing_toks, [], line))

  -> by_nodes(toks, block, line)
    nodes = []
    if toks.size > 0
      nodes.push(TacNode.new(toks, [], line))
    block.each -> (b)
      nodes.push(b)
    nodes

  -> run_subproof(goal, prop, nodes)
    sub = Prover.new(@session)
    root = GoalRef.new(goal.with_concl(prop), nil, 0)
    sub.goals = [root]
    sub.run_block(nodes)
    if sub.goals.size > 0
      fail("unsolved goals in subproof:\n" + sub.goals[0].goal.show(@k))
    root.thm

  -> tac_show(g, args)
    goal = g.goal
    p = elab_term(goal, args, ty_bool)
    c = goal.concl
    refine(g, [goal.with_concl(p)], ->(ts) fit_concl(ts[0], c))

  # change <prop> [at h1 h2 ... [⊢]]. Immediately verifies definitional equality
  # via the kernel before replacing the goal or hypothesis.
  -> tac_change(g, args)
    at = find_top(args, "at", 0)
    expr_toks = at >= 0 ? arr_sub(args, 0, at) : args
    if expr_toks.size == 0
      fail("change: expected a proposition")
    targets = [nil]
    if at >= 0
      if at + 1 >= args.size
        fail("change: expected hypothesis name(s) after 'at'")
      targets = []
      k = at + 1
      while k < args.size
        if args[k].text == "⊢"
          targets.push(nil)
        else
          targets.push(args[k].text)
        k += 1
    cur = g
    targets.each -> (th_name)
      goal = cur.goal
      p = elab_term(goal, expr_toks, ty_bool)
      if th_name == nil
        old_c = goal.concl
        bridge = nil
        begin
          bridge = fit_concl(@k.assume(p), old_c)
        rescue _e
          fail("change: " + tm_show(p) + " is not definitionally equal to " + tm_show(old_c))
        cur = refine(cur, [goal.with_concl(p)], ->(ts) @d.prove_hyp(ts[0], bridge))[0]
      else
        old_h = hyp_or_fail(goal, th_name)
        bridge = nil
        begin
          bridge = fit_concl(@k.assume(old_h), p)
        rescue _e
          fail("change: " + tm_show(p) + " is not definitionally equal to " + tm_show(old_h))
        ng = goal.without_hyp(th_name).add_hyp(th_name, p)
        cur = refine(cur, [ng], ->(ts) @d.prove_hyp(bridge, ts[0]))[0]
    [cur]

  # obtain ⟨x, hx⟩ := proof   |  obtain h1 | h2 := proof
  -> tac_obtain(g, args, block = [])
    if block != nil && block.size > 0
      args = args + []
      flatten_block(block, args)
    k = find_top(args, ":=", 0)
    if k < 0
      fail("obtain: expected 'pattern := proof'")
    pat = arr_sub(args, 0, k)
    pth = proof_expr(g.goal, arr_sub(args, k + 1, args.size - k - 1))
    destruct(g, pth, pat)

  # Destructs theorem th (whose hyps are in g's context) according to a pattern.
  -> destruct(g, th, pat)
    goal = g.goal
    if pat.size == 0
      fail("empty pattern")
    alts = split_top(pat, "|")
    if alts.size > 1 || (pat[0].text == "(" && split_top(arr_sub(pat, 1, pat.size - 2), "|").size > 1)
      inner = pat
      if pat[0].text == "("
        inner = arr_sub(pat, 1, pat.size - 2)
        alts = split_top(inner, "|")
      return destruct_or(g, th, alts)
    if pat[0].text == "⟨"
      items = split_top(arr_sub(pat, 1, pat.size - 2), ",")
      return destruct_tuple(g, th, items)
    if pat[0].text == "("
      return destruct(g, th, arr_sub(pat, 1, pat.size - 2))
    name = pat[0].text
    p = th.concl
    if name == "rfl"
      return subst_eq_thm(g, th)
    ng = goal.add_hyp(name, p)
    refine(g, [ng], ->(ts) @d.prove_hyp(th, ts[0]))

  -> destruct_or(g, th, alts)
    th = @d.beta_norm_thm(th)
    goal = g.goal
    pq = dest_binop(th.concl, "∨")
    if pq == nil
      conv = proof_head_conv(th.concl, ["∨"])
      if conv != nil
        th = @k.eq_mp(conv, th)
        pq = dest_binop(th.concl, "∨")
    if pq == nil
      fail("pattern '|' needs a disjunction, got " + tm_show(th.concl))
    first = alts[0]
    rest = nil
    if alts.size == 2
      rest = alts[1]
    else
      rest = []
      i = 1
      while i < alts.size
        if i > 1
          rest.push(Tok.new(:sym, "|", 0, 0))
        alts[i].each -> (t)
          rest.push(t)
        i += 1
    n1 = fresh_hyp_name(goal)
    n2 = fresh_hyp_name(goal)
    g1 = goal.add_hyp(n1, pq[0])
    g2 = goal.add_hyp(n2, pq[1])
    c = goal.concl
    refs = refine(g, [g1, g2], ->(ts) @k.disj_cases(th, ts[0], ts[1]))
    r1 = refs[0]
    r2 = refs[1]
    l1 = destruct(r1, @k.assume(pq[0]), first)
    l2 = destruct(r2, @k.assume(pq[1]), rest)
    l1 + l2

  # destruct returns the goals it leaves open; the rest of a ⟨…⟩ pattern continues on exactly those
  # (never on the globally first goal, which inside `a | ⟨b, c⟩` is the other branch's goal).
  -> destruct_rest(leaves, th, items)
    out = []
    i = 0
    while i < leaves.size
      out = out + destruct_tuple(leaves[i], th, items)
      i += 1
    out

  -> destruct_tuple(g, th, items)
    th = @d.beta_norm_thm(th)
    goal = g.goal
    if items.size == 1
      return destruct(g, th, items[0])
    c = th.concl
    ex = dest_unop(c, "∃")
    if ex != nil && ex.tag == :lam
      nm = items[0][0].text
      vname = fresh_name(nm, goal.all_terms + [c])
      v = mk_var(vname, ex.ty)
      body = tm_instantiate(ex.b, v, 0)
      ng = Goal.new(goal.fixes + [[nm, v]], goal.hyps, goal.concl)
      refs = refine(g, [ng], ->(ts) @k.choose(v, th, ts[0]))
      return destruct_tuple(refs[0], @k.assume(body), arr_sub(items, 1, items.size - 1))
    pq = dest_binop(c, "∧")
    if pq != nil
      a = @k.conj1(th)
      b = @k.conj2(th)
      return destruct_rest(destruct(g, a, items[0]), b, arr_sub(items, 1, items.size - 1))
    e = dest_binop(c, "=")
    if e != nil && type_of(e[0]).name == "bool"
      mp = project_proof(th, "mp")
      mpr = project_proof(th, "mpr")
      return destruct_rest(destruct(g, mp, items[0]), mpr, arr_sub(items, 1, items.size - 1))
    conv = proof_head_conv(c, ["∃", "∧", "="])
    if conv != nil
      sides = dest_binop(conv.concl.b, "=")
      if sides == nil || type_of(sides[0]).name == "bool"
        return destruct_tuple(g, @k.eq_mp(conv, th), items)
    fail("⟨...⟩ pattern needs ∃, ∧ or ↔, got " + tm_show(c))

  # h : x = t (x a fixed variable) — replace x by t everywhere.
  -> subst_eq_thm(g, th)
    th = @d.beta_norm_thm(th)
    goal = g.goal
    e = dest_binop(th.concl, "=")
    if e == nil
      fail("rfl pattern needs an equation")
    v = e[0]
    t = e[1]
    eqth = th
    if v.tag != :var
      if t.tag == :var
        v = e[1]
        t = e[0]
        eqth = @k.sym(th)
      else
        fail("rfl pattern: neither side is a variable")
    rewrite_everywhere(g, g.goal, eqth, v, t)

  -> rewrite_everywhere(g, goal, eqth, v, t)
    m = {}
    m[var_key(v)] = t
    nh = []
    goal.hyps.each -> (h)
      nh.push([h[0], tm_subst(h[1], m)])
    nf = []
    goal.fixes.each -> (f)
      if !(f[1].name == v.name && ty_eq(f[1].ty, v.ty))
        nf.push(f)
    nc = tm_subst(goal.concl, m)
    ng = Goal.new(nf, nh, nc)
    oldc = goal.concl
    oldh = goal.hyps
    just = ->(ts)
      # Transport only the substituted premises used by this proof. A fact
      # already available unchanged needs no transport, even if two original
      # hypotheses became identical after the substitution.
      res = ts[0]
      ts[0].hyps.each -> (used)
        if !oldh.any?(-> (h) tm_eq(h[1], used))
          i = 0
          while i < nh.size && !tm_eq(nh[i][1], used)
            i += 1
          if i == nh.size
            fail("substitution: unexpected branch assumption")
          h = oldh[i][1]
          transport = replace_conv(h, v, eqth)
          res = @d.prove_hyp(@k.eq_mp(transport, @k.assume(h)), res)
      conv = replace_conv_opt(oldc, v, eqth)
      conv == nil ? res : @k.eq_mp(@k.sym(conv), res)
    refine(g, [ng], just)

  -> tac_subst(g, args)
    th = proof_expr(g.goal, args)
    subst_eq_thm(g, th)

  # cases h — destruct a hypothesis; cases x — case split on an inductive variable.
  -> tac_cases(g, args)
    goal = g.goal
    wi = find_top(args, "with", 0)
    names = []
    target = args
    if wi >= 0
      target = arr_sub(args, 0, wi)
      arr_sub(args, wi + 1, args.size - wi - 1).each -> (t)
        names.push(t.text)
    if target.size == 1 && goal.hyp(target[0].text) != nil
      th = @k.assume(goal.hyp(target[0].text))
      c = th.concl
      g2 = Goal.new(goal.fixes, goal.hyps, goal.concl)
      if dest_binop(c, "∨") != nil
        n1 = "h"
        n2 = "h"
        if names.size > 0
          n1 = names[0]
        if names.size > 1
          n2 = names[1]
        return destruct_or(g, th, [[Tok.new(:id, n1, 0, 0)], [Tok.new(:id, n2, 0, 0)]])
      items = []
      if names.size == 0
        names = ["x", "h"]
      names.each -> (nm)
        items.push([Tok.new(:id, nm, 0, 0)])
      return destruct_tuple(g, th, items)
    # case split on a variable of inductive type (induction without hypotheses)
    tac_induction_impl(g, target, names, false)

  # Endpoints may be literals or small closed offsets such as 2+1. Avoid
  # evaluating arbitrary definitions just to discover whether a range is finite.
  -> interval_literal(term, fuel)
    if term.tag == :lit
      return term.val
    if fuel <= 0 || term.tag != :app
      return nil
    if term.a.op == OP_NEG
      x = interval_literal(term.b, fuel - 1)
      return x == nil ? nil : zsub(0, x)
    if term.a.tag != :app || ![OP_ADD, OP_SUB].include?(term.a.a.op)
      return nil
    a = interval_literal(term.a.b, fuel - 1)
    b = interval_literal(term.b, fuel - 1)
    if a == nil || b == nil
      return nil
    if term.a.a.op == OP_ADD
      return zadd(a, b)
    type_of(term) == TY_NAT_SINGLETON && a < b ? 0 : zsub(a, b)

  # Keep the strongest bound on each side and its original proof. Naturals
  # have an implicit lower bound of zero, which arithmetic proves at the leaf.
  -> interval_bounds(v, facts)
    low = v.ty == TY_NAT_SINGLETON ? 0 : nil
    high = nil
    lower = nil
    upper = nil
    facts.each -> (th)
      cmp = dest_cmp_rel(th.concl)
      if cmp == nil
        next
      on_left = tm_eq(cmp[1], v)
      if !on_left && !tm_eq(cmp[2], v)
        next
      n = interval_literal(on_left ? cmp[2] : cmp[1], 5)
      if n == nil
        next
      strict = cmp[0] == "<" ? 1 : 0
      if !on_left || cmp[0] == "="
        candidate = zadd(n, strict)
        if low == nil || candidate > low
          low = candidate
          lower = th
      if on_left || cmp[0] == "="
        candidate = zsub(n, strict)
        if high == nil || candidate < high
          high = candidate
          upper = th
    [low, high, lower, upper]

  # Each bisection uses excluded middle, and each singleton substitution
  # replays an equality from its two bounds. Only the mathematical integers
  # support the unit gap used to move past the midpoint.
  -> interval_branches(g, context, v, low, high, lower, upper)
    if low >= high
      facts = [lower, upper].compact()
      if low > high
        bottom = arith_prove_core(Goal.new([], [], @k.false_tm), facts)
        return close(g, @k.false_elim(bottom, g.goal.concl))
      equation = @k.eq_tm(v, mk_lit(low, v.ty))
      eq = linarith_proof(Goal.new([], [], equation), facts)
      return rewrite_everywhere(g, context, eq, v, equation.b)
    mid = zadd(low, zsub(high, low) >> 1)
    le = @k.mk_const("≤", ty_funs([v.ty, v.ty], ty_bool))
    cut = mk_apps(le, [v, mk_lit(mid, v.ty)])
    other = @k.neg_tm(cut)
    refs = refine(g, [g.goal.add_hyp("§interval", cut), g.goal.add_hyp("§interval", other)],
      ->(ts) @k.disj_cases(@k.excluded_middle(cut), ts[0], ts[1]))
    interval_branches(refs[0], context, v, low, mid, lower, @k.assume(cut))
    interval_branches(refs[1], context, v, zadd(mid, 1), high, @k.assume(other), upper)

  -> tac_interval_cases(g, args)
    v = elab_term(g.goal, args)
    if v.tag != :var || (v.ty != TY_NAT_SINGLETON && v.ty != TY_INT_SINGLETON)
      fail("interval_cases expects a natural or integer variable")
    facts = []
    g.goal.hyps.each -> (h) normalize_comparisons(@k.assume(h[1]), facts)
    bounds = interval_bounds(v, facts)
    if bounds[0] == nil || bounds[1] == nil
      fail("interval_cases needs finite bounds on " + v.name)
    if zsub(bounds[1], bounds[0]) >= 64
      fail("interval_cases exceeds 64 values")
    interval_branches(g, g.goal, v, bounds[0], bounds[1], bounds[2], bounds[3])

  # Try the shortest small interval late in auto. Only concrete evaluation,
  # direct facts and contradictions are tried in the branches; no recursive
  # call to auto can enumerate another variable behind the user's back.
  -> auto_interval_cases(goal, hints)
    if goal.hyps.size + hints.size > 16 || !auto_small_term?(goal.concl, [128])
      return nil
    vars = goal.fixes.select -> (fix)
      (fix[1].ty == TY_NAT_SINGLETON || fix[1].ty == TY_INT_SINGLETON) && tm_free_in?(fix[1], goal.concl)
    if vars.empty?()
      return nil
    facts = []
    goal.hyps.each -> (h) normalize_comparisons(@k.assume(h[1]), facts)
    hints.each -> (th) normalize_comparisons(th, facts)
    width = 8
    best = nil
    variable = nil
    vars.each -> (fix)
      bounds = interval_bounds(fix[1], facts)
      if bounds[0] != nil && bounds[1] != nil
        span = zsub(bounds[1], bounds[0])
        if span < width && bounds[0] >= -256 && bounds[1] <= 256
          best = bounds
          width = span
          variable = fix[1]
    if best == nil
      return nil
    begin
      worker = Prover.new(@session)
      context = goal
      hints.each -> (th) context = context.add_hyp("§hint", th.concl)
      root = GoalRef.new(context, nil, 0)
      worker.goals = [root]
      worker.interval_branches(root, context, variable, best[0], best[1], best[2], best[3])
      leaves = worker.goals + []
      value = best[0]
      leaves.each -> (leaf)
        begin
          worker.tac_trivial(leaf)
        rescue e
          begin
            worker.tac_contradiction(leaf)
          rescue e
            facts = worker.hyp_thms(leaf.goal)
            proof = worker.auto_arithmetic_proof(leaf.goal, facts, [1])
            if proof == nil
              proof = worker.auto_predicate_ring(leaf.goal.concl, facts)
            if proof == nil
              @open_interval_case = [goal, "  open case " + variable.name + " = " + value.to_s]
              return nil
            worker.close(leaf, proof)
        value = zadd(value, 1)
      result = worker.fit(root, root.thm)
      hints.each -> (th) result = @d.prove_hyp(th, result)
      result
    rescue e
      nil

  -> tac_induction(g, args)
    wi = find_top(args, "with", 0)
    names = []
    target = args
    if wi >= 0
      target = arr_sub(args, 0, wi)
      arr_sub(args, wi + 1, args.size - wi - 1).each -> (t)
        if t.text != "|" && t.text != "=>"
          names.push(t.text)
    tac_induction_impl(g, target, names, true)

  # Find a named binder in the leading ∀/→ telescope without changing scope.
  -> induction_intro_count(c, name)
    count = 0
    while true
      quant = dest_unop(c, "∀")
      if quant != nil && quant.tag == :lam
        count += 1
        if quant.name == name
          return count
        c = quant.b
      else
        implication = dest_binop(c, "⇒")
        if implication == nil
          return -1
        count += 1
        c = implication[1]

  -> tac_induction_impl(g, target, names, use_ih)
    if target.size != 1 || target[0].kind != :id
      fail("induction/cases expects a single variable")
    goal = g.goal
    vname = target[0].text
    v = nil
    goal.fixes.each -> (f)
      if f[0] == vname || f[1].name == vname
        v = f[1]
    if v == nil && use_ih
      count = induction_intro_count(goal.concl, vname)
      if count > 0
        while count > 0
          g = intro1(g, "_")
          count -= 1
        goal = g.goal
        v = goal.fixes[goal.fixes.size - 1][1]
    if v == nil
      fail("induction: unknown variable " + vname)
    # revert hypotheses mentioning v
    rev = []
    keep = []
    goal.hyps.each -> (h)
      if tm_free_in?(v, h[1])
        rev.push(h)
      else
        keep.push(h)
    body = goal.concl
    i = rev.size - 1
    while i >= 0
      body = @k.bin("⇒", rev[i][1], body)
      i -= 1
    pred = mk_lam(v, body)
    ind = @session.induction_thm(v.ty)
    if ind == nil
      fail("induction: no induction principle for " + ty_show(v.ty))
    # ind : ∀P. prem_1 ⇒ ... ⇒ prem_k ⇒ ∀t. P t
    th = ind
    m = {}
    q0 = dest_unop(th.concl, "∀")
    # Count constructor + IH binders per branch from the raw induction principle before instantiating P.
    ctor_ih_counts = u32[0]
    total_ctor_ih = 0
    if q0 != nil && q0.tag == :lam
      p_var = mk_var("__ind_P", q0.ty)
      raw_c = tm_instantiate(q0.b, p_var, 0)
      while dest_binop(raw_c, "⇒") != nil
        rpq = dest_binop(raw_c, "⇒")
        rc = rpq[0]
        cnt = 0
        used_tmp = {}
        tm_free_names_into(rc, used_tmp)
        while true
          rq = dest_unop(rc, "∀")
          if rq != nil && rq.tag == :lam
            fv = mk_var(fresh_name_from_set("v", used_tmp), rq.ty)
            rc = tm_instantiate(rq.b, fv, 0)
            cnt += 1
          elsif dest_binop(rc, "⇒") != nil
            rc = dest_binop(rc, "⇒")[1]
            cnt += 1
          else
            break
        ctor_ih_counts.push(cnt)
        total_ctor_ih += cnt
        raw_c = rpq[1]
    ty_match(q0.ty.dom, v.ty, m)
    if m.size > 0
      th = @k.inst_type(th, m)
    th = @k.spec(pred, th)
    th = @d.beta_norm_thm(th)
    prems = []
    c = th.concl
    while dest_binop(c, "⇒") != nil
      pq = dest_binop(c, "⇒")
      prems.push(pq[0])
      c = pq[1]
    fixes2 = []
    goal.fixes.each -> (f)
      if !(f[1].name == v.name && ty_eq(f[1].ty, v.ty))
        fixes2.push(f)
    base_goal = Goal.new(fixes2, keep, @k.truth_tm)
    subs = []
    prems.each -> (p)
      subs.push(base_goal.with_concl(p))
    vv = v
    revp = rev
    just = ->(ts)
      r = th
      ts.each -> (t)
        r = @k.mp(r, t)
      r = @k.spec(vv, r)
      r = @d.beta_norm_thm(r)
      revp.each -> (h)
        r = @k.mp(r, @k.assume(h[1]))
      r
    refs = refine(g, subs, just)
    # introduce constructor arguments and induction hypotheses with the given names
    preserve_rev_names = revp.size > 0 && ctor_ih_counts.size == refs.size && names.size <= total_ctor_ih
    ni = 0
    bi = 0
    refs.each -> (rf)
      cur = rf
      if preserve_rev_names
        limit = ctor_ih_counts[bi]
        step_i = 0
        while step_i < limit && intro_able?(cur.goal.concl)
          nm = "_"
          if ni < names.size
            nm = names[ni]
            ni += 1
          cur = intro1(cur, nm)
          step_i += 1
        revp.each -> (h)
          if dest_binop(cur.goal.concl, "⇒") != nil
            cur = intro1(cur, h[0])
        # Restoring dependent hypotheses can expose further binders in
        # the induction target, just as on the ordinary introduction path.
        if use_ih
          while intro_able?(cur.goal.concl)
            cur = intro1(cur, "_")
      else
        while intro_able?(cur.goal.concl)
          nm = "_"
          if ni < names.size
            nm = names[ni]
            ni += 1
          cur = intro1(cur, nm)
        revp.each -> (h)
          if dest_binop(cur.goal.concl, "⇒") != nil
            cur = intro1(cur, h[0])
      bi += 1
    0

