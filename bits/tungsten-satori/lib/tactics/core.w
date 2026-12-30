# Prover core: goal state, tactic runner, dispatch, and proof fitting.

+ Prover
  ro :k, :d, :session
  rw :goals, :sum_aliases_allowed, :registered_search, :auto_rule_path, :auto_witnesses

  -> new(@session, @conversions = nil)
    @k = @session.k
    @d = @session.d
    @goals = []
    @auto_rule_path = []
    @auto_witnesses = nil
    @open_interval_case = nil
    @registered_search = false
    @sum_aliases_allowed = true
    @sum_alias_rules = {}
    @fold_alias_rules = {}
    @application_squares = {}
    @application_square_cache = {}
    @hcount = 0
    @split_ne = []
    @nl_mode = false
    @omega_mode = false
    @omega_candidate = nil
    @numeric_candidate = nil
    @omega_splits = []

  -> application_conversions
    if @conversions == nil
      @conversions = ApplicationConversions.new
    @conversions

  -> goal_has_name?(goal, nm)
    if goal == nil
      return false
    if goal.hyp(nm) != nil
      return true
    goal.fixes.each -> (f)
      if f[0] == nm
        return true
    false

  -> fresh_hyp_name(goal = nil)
    @hcount += 1
    nm = "h" + @hcount.to_s
    while goal_has_name?(goal, nm)
      @hcount += 1
      nm = "h" + @hcount.to_s
    nm

  -> fail(msg)
    raise msg

  # Replace goal reference g by subgoals; just maps their theorems to g's theorem.
  -> refine(g, subgoals, just)
    node = JustNode.new(g, just)
    refs = []
    i = 0
    subgoals.each -> (sg)
      refs.push(GoalRef.new(sg, node, i))
      i += 1
    node.set_children(refs)
    idx = 0
    while idx < @goals.size && !(@goals[idx] == g)
      idx += 1
    rest_before = arr_sub(@goals, 0, idx)
    rest_after = arr_sub(@goals, idx + 1, @goals.size - idx - 1)
    @goals = rest_before + refs + rest_after
    if refs.size == 0
      g.solve(just.call([]))
    refs

  -> close(g, th)
    refine(g, [], ->(ts) th)

  -> first_goal
    if @goals.size == 0
      fail("no goals remain")
    @goals[0]

  # Checks that th proves g (conclusion up to beta, hypotheses within g's).
  -> fit(g, th)
    goal = g.goal
    c = th.concl
    if !tm_eq(c, goal.concl)
      th2 = @d.beta_norm_thm(th)
      gc = @d.beta_norm_term(goal.concl)
      if tm_eq(th2.concl, gc)
        th = @k.eq_mp(@k.sym(@d.beta_norm_conv(goal.concl)), th2)
      else
        th3 = try_eta_fit(th, goal.concl)
        if th3 == nil
          th3 = try_defeq(th, goal.concl)
        if th3 == nil
          fail("type mismatch: proof shows\n  " + tm_show(th.concl) + "\nbut the goal is\n  " + tm_show(goal.concl))
        th = th3
    th.hyps.each -> (h)
      ok = false
      goal.hyps.each -> (gh)
        if !ok && tm_eq(gh[1], h)
          ok = true
      if !ok
        fail("proof depends on an assumption not in context: " + tm_show(h))
    th

  # Candidates for the same goal repeatedly request the same conversion.
  # Cache checked equations locally, including the original term for collisions.
  -> application_defeq_conv(t, deep)
    cache = application_conversions.definitions
    slot = (t.h % 32)*2 + (deep ? 1 : 0)
    entry = cache[slot]
    if entry != nil && tm_eq(entry.concl.a.b, t)
      return entry
    conv = nil
    if deep
      conv = @d.compute_conv(t)
    else
      conv = @d.beta_eta_conv(t)
      conv = @k.trans(conv, @k.compute(conv.concl.b))
    conv = @k.trans(conv, @d.beta_eta_conv(conv.concl.b))
    cache[slot] = conv
    conv

  # Checked conversion through definitions and repeated-product notation.
  -> try_defeq(th, target)
    begin
      a = application_defeq_conv(th.concl, false)
      b = application_defeq_conv(target, false)
      va = dest_binop(a.concl, "=")[1]
      vb = dest_binop(b.concl, "=")[1]
      if !tm_eq(va, vb)
        # Aliases can occur inside quantified goals as well as at the head.
        b = @k.trans(b, application_defeq_conv(vb, true))
        # A closed theorem cannot convert to a normal form containing free
        # variables. In particular, avoid unfolding an entire quantified rule
        # when trying its unused prefixes against a local goal.
        if th.concl.cl && !b.concl.b.cl
          return nil
        a = @k.trans(a, application_defeq_conv(va, true))
        va = dest_binop(a.concl, "=")[1]
        vb = dest_binop(b.concl, "=")[1]
      if !tm_eq(va, vb)
        sa = application_square_normalization(va)
        sb = application_square_normalization(vb)
        if sa != nil
          a = @k.trans(a, sa)
        if sb != nil
          b = @k.trans(b, sb)
        va = dest_binop(a.concl, "=")[1]
        vb = dest_binop(b.concl, "=")[1]
      if tm_eq(va, vb)
        return @k.eq_mp(@k.sym(b), @k.eq_mp(a, th))
    rescue e
      0
    try_square_fit(th, target)

  # ---------------------------------------------------------------------------
  # Running tactic blocks

  -> run_block(nodes)
    nodes.each -> (n)
      run_node(n)

  -> run_node(n)
    toks = n.toks
    if toks.size == 0
      return
    if toks[0].text == "·" || toks[0].text == "."
      g = first_goal
      sub = Prover.new(@session)
      sub.goals = [g]
      rest = arr_sub(toks, 1, toks.size - 1)
      nodes = []
      parts = semi_parts(rest)
      # block lines indented deeper than the last inline tactic belong to it (`· have h : P` + its proof block)
      owned = []
      siblings = []
      owning = parts.size > 0
      col = 0
      if parts.size > 0
        col = parts[parts.size - 1][0].col
      if parts.size > 0 && !block_tactic?(parts[parts.size - 1])
        owning = false
      n.block.each -> (b)
        if owning && b.toks.size > 0 && b.toks[0].col > col
          owned.push(b)
        else
          owning = false
          siblings.push(b)
      pi = 0
      while pi < parts.size
        if pi == parts.size - 1
          nodes.push(TacNode.new(parts[pi], owned, n.line))
        else
          nodes.push(TacNode.new(parts[pi], [], n.line))
        pi += 1
      siblings.each -> (b)
        nodes.push(b)
      sub.run_block(nodes)
      if sub.goals.size > 0
        fail("line " + n.line.to_s + ": focused goal not closed:\n" + sub.goals[0].goal.show(@k))
      @goals = arr_sub(@goals, 1, @goals.size - 1)
      return
    # a line ending in `<;>` continues on its first indented line: `t1 <;>` / `    t2`
    if toks[toks.size - 1].text == "<;>" && n.block.size > 0
      first = n.block[0]
      return run_node(TacNode.new(toks + first.toks, first.block + arr_sub(n.block, 1, n.block.size - 1), n.line))
    # (t): a parenthesized tactic sequence
    if toks[0].text == "(" && find_top(toks, ")", 0) == toks.size - 1
      return run_node(TacNode.new(arr_sub(toks, 1, toks.size - 2), n.block, n.line))
    # all_goals t : t (which may itself contain <;>) on every open goal
    if toks[0].text == "all_goals" || toks[0].text == "any_goals"
      run_all_goals(arr_sub(toks, 1, toks.size - 1), n.line)
      run_block(n.block)
      return
    # t1 <;> t2 : run t2 on every goal t1 produces (left-associative),
    # except that `<;>` after a top-level `by` belongs to that `by` subproof.
    by_idx = find_top(toks, "by", 0)
    search_toks = by_idx >= 0 ? arr_sub(toks, 0, by_idx) : toks
    k = find_top_last(search_toks, "<;>")
    if k >= 0
      run_then_all(arr_sub(toks, 0, k), arr_sub(toks, k + 1, toks.size - k - 1), n.line)
      run_block(n.block)
      return
    parts = semi_parts(toks)
    if n.block.size > 0 && parts.size > 0 && !block_tactic?(parts[parts.size - 1], n.block)
      # An indented continuation owns only this goal and its descendants.
      # Dedenting cannot abandon its goals or consume a surrounding sibling.
      sub = Prover.new(@session)
      sub.goals = [first_goal]
      sub.run_node(TacNode.new(toks, [], n.line))
      sub.run_block(n.block)
      if sub.goals.size > 0
        fail("line " + n.line.to_s + ": indented proof not closed:\n" + sub.goals[0].goal.show(@k))
      @goals = arr_sub(@goals, 1, @goals.size - 1)
      return
    if parts.size > 1
      pi = 0
      while pi < parts.size
        if @goals.size == 0
          break
        if pi == parts.size - 1 && block_tactic?(parts[pi], n.block)
          run_node(TacNode.new(parts[pi], n.block, n.line))
        else
          run_node(TacNode.new(parts[pi], [], n.line))
        pi += 1
      if !block_tactic?(parts[parts.size - 1], n.block) && @goals.size > 0
        run_block(n.block)
      return
    begin
      run_tactic(toks, n.block, n.line)
    rescue e
      msg = e.to_s
      if !msg.starts_with?("line ")
        state = ""
        if @goals.size > 0
          state = "\n" + @goals[0].goal.show(@k)
        msg = "line " + n.line.to_s + ": " + msg + state
      raise msg

  -> find_top_last(toks, sym)
    last = -1
    k = find_top(toks, sym, 0)
    while k >= 0
      last = k
      k = find_top(toks, sym, k + 1)
    last

  # runs t1 on the first goal, then t2 on each goal t1 left in its place
  -> run_then_all(t1, t2, line)
    before = @goals.size
    run_node(TacNode.new(t1, [], line))
    made = @goals.size - before + 1
    if made < 0
      made = 0
    produced = arr_sub(@goals, 0, made)
    rest = arr_sub(@goals, made, @goals.size - made)
    out = []
    produced.each -> (sg)
      @goals = [sg]
      run_node(TacNode.new(t2, [], line))
      out = out + @goals
    @goals = out + rest

  # all_goals t : run t on every open goal
  -> run_all_goals(t, line)
    gs = @goals
    out = []
    gs.each -> (sg)
      @goals = [sg]
      run_node(TacNode.new(t, [], line))
      out = out + @goals
    @goals = out

  # tactics that consume an indented block directly (`have`, `calc`, `set`/`let` multi-line RHS, `obtain` multi-line RHS, `try`)
  -> block_tactic?(part, block = [])
    if part.size == 0
      return false
    hd = part[0].text
    if hd == "calc" || hd == "try"
      return true
    if hd == "have"
      k = find_top(part, ":=", 0)
      return k < 0 || part[part.size - 1].text == "by" || part[part.size - 1].text == ":=" || (block.size > 0 && block[0].toks.size > 0 && block[0].toks[0].text != "·" && !SAT_TAC_START.has_key?(block[0].toks[0].text))
    if hd == "set" || hd == "let" || hd == "set!"
      return part[part.size - 1].text == ":=" || (block.size > 0 && block[0].toks.size > 0 && block[0].toks[0].text != "·" && !SAT_TAC_START.has_key?(block[0].toks[0].text))
    if hd == "obtain" || hd == "rcases"
      if block.size > 0 && block[0].toks.size > 0 && block[0].toks[0].text != "·"
        k = find_top(part, ":=", 0)
        if k >= 0
          pat = arr_sub(part, 1, k - 1)
          if split_top(pat, "|").size == 1 && !SAT_TAC_START.has_key?(block[0].toks[0].text)
            return true
      return false
    false

  # Splits `t1; t2; …` at top-level semicolons, except that everything after a top-level `by` belongs to that `by`
  # (`have h : P := by t1; t2` runs t1 and t2 on the subgoal, as `by_nodes` does).
  -> semi_parts(toks)
    k = find_top(toks, "by", 0)
    if k < 0
      out = []
      split_top(toks, ";").each -> (p)
        if p.size > 0
          out.push(p)
      return out
    out = []
    pre = split_top(arr_sub(toks, 0, k), ";")
    i = 0
    while i < pre.size - 1
      if pre[i].size > 0
        out.push(pre[i])
      i += 1
    last = []
    if pre.size > 0
      last = pre[pre.size - 1]
    out.push(last + arr_sub(toks, k, toks.size - k))
    out

  # Tactic parameters stand for one token or a parenthesized expression.
  # Keep expansion state across subprovers created by focus and <;>.
  -> expand_tactic(name, args, line)
    entry = @session.tactic_aliases[name]
    stack = @session.tactic_stack
    if stack.empty?()
      @session.tactic_fuel = 4096
    if stack.include?(name) || stack.size >= 32
      fail("recursive tactic expansion: " + (stack + [name]).join(" → "))
    substitutions = {}
    i = 0
    entry[0].each -> (param)
      if i >= args.size
        fail(name + ": missing parameter " + param)
      j = i
      if args[i].text == "("
        j = find_top(args, ")", i)
        if j < 0
          fail(name + ": unclosed argument")
      substitutions[param] = arr_sub(args, i, j - i + 1)
      i = j + 1
    if i != args.size
      fail(name + ": extra arguments")
    expanded = []
    entry[1].each -> (token)
      if token.kind == :id && substitutions.has_key?(token.text)
        substitutions[token.text].each -> (arg) expanded.push(arg)
      else
        expanded.push(Tok.new(token.kind, token.text, line, token.col, token.sp_before, token.sp_after))
      if expanded.size > @session.tactic_fuel
        fail("tactic expansion limit in " + name)
    @session.tactic_fuel -= expanded.size
    stack.push(name)
    begin
      run_node(TacNode.new(expanded, [], line))
    ensure
      stack.pop

  -> run_tactic(toks, block, line)
    name = toks[0].text
    args = arr_sub(toks, 1, toks.size - 1)
    if name == "all_goals" || name == "any_goals"
      return run_all_goals(args, line)
    g = first_goal
    conv = @d.beta_norm_opt(g.goal.concl)
    if conv != nil
      normalized = dest_binop(conv.concl, "=")[1]
      refs = refine(g, [g.goal.with_concl(normalized)], ->(ts) @k.eq_mp(@k.sym(conv), ts[0]))
      g = refs[0]
    case name
    when "intro", "intros"
      tac_intro(g, args, name == "intros")
    when "exact"
      th = proof_expr(g.goal, args, g.goal.concl)
      close(g, fit(g, th))
    when "apply"
      tac_apply(g, args)
    when "refine"
      tac_refine(g, args)
    when "assumption"
      tac_assumption(g)
    when "rfl"
      tac_rfl(g)
    when "trivial"
      tac_trivial(g)
    when "constructor", "split"
      tac_constructor(g)
    when "left"
      tac_left_right(g, true)
    when "right"
      tac_left_right(g, false)
    when "use", "exists"
      tac_use(g, args)
    when "exfalso"
      tac_exfalso(g)
    when "by_contra", "by_contradiction"
      tac_by_contra(g, args)
    when "by_cases"
      tac_by_cases(g, args)
    when "contradiction"
      tac_contradiction(g)
    when "have"
      tac_have(g, args, block, line)
    when "set"
      tac_set(g, args, true, block)
    when "let", "set!"
      tac_set(g, args, false, block)
    when "show"
      tac_show(g, args)
    when "change"
      tac_change(g, args)
    when "obtain", "rcases"
      tac_obtain(g, args, block)
    when "cases"
      tac_cases(g, args)
    when "interval_cases"
      tac_interval_cases(g, args)
    when "induction"
      tac_induction(g, args)
    when "rw", "rewrite"
      tac_rw(g, args)
    when "simp", "simp_all"
      tac_simp(g, args, name == "simp_all")
    when "simpa"
      tac_simpa(g, args)
    when "unfold"
      tac_unfold(g, args)
    when "decide"
      tac_decide(g)
    when "norm_num"
      tac_norm_num(g, args)
    when "ring"
      tac_ring(g,args)
    when "field_simp"
      tac_field_simp(g, args)
    when "linear_combination"
      tac_linear_combination(g, args)
    when "linarith", "arith"
      tac_linarith(g, args)
    when "omega"
      @omega_mode = true
      @omega_candidate = nil
      begin
        tac_linarith(g, args)
      rescue e
        @omega_mode = false
        raise e
      @omega_mode = false
    when "positivity"
      tac_positivity(g, args)
    when "continuity"
      tac_continuity(g, args)
    when "canalytic", "analytic"
      tac_canalytic(g, args)
    when "push_cast"
      tac_push_cast(g, args)
    when "nlinarith"
      @nl_mode = true
      begin
        tac_linarith(g, args)
      rescue e
        @nl_mode = false
        raise e
      @nl_mode = false
    when "sat"
      tac_sat(g)
    when "auto", "tauto", "aesop"
      hints = []
      if args.size > 0
        if args.size < 2 || args[0].text != "\[" || args[args.size - 1].text != "]"
          fail("auto: expected a bracketed list of lemmas")
        inner = arr_sub(args, 1, args.size - 2)
        if inner.size > 0
          split_top(inner, ",").each -> (hint)
            hints = hints + auto_hint_rules(g.goal, proof_expr(g.goal, hint, nil))
      @open_interval_case = nil
      @numeric_candidate = nil
      # Check the complete sequent once, before auto introduces hypotheses
      # or chooses a disjunct. Abstract atoms are useful for proofs only.
      if use_prop_table?(g.goal, hints)
        if prop_parity_candidate?(g.goal, hints)
          proof = try_propositions(g.goal, hints, PropositionParity.new(@d))
          if proof != nil
            return close(g, fit(g, proof))
        table = PropositionTable.new(@d)
        proof = try_propositions(g.goal, hints, table, PROP_WITNESS_VARS)
        if table.overflow && prop_implication_candidate?(g.goal, hints)
          proof = try_propositions(g.goal, hints, PropositionImplications.new(self), 128)
        if table.overflow && proof == nil
          proof = try_propositions(g.goal, hints, PropositionTableau.new(self))
        if proof != nil
          return close(g, fit(g, proof))
      begin
        tac_auto(g, 3, hints, [24, 4], [], false, true)
      rescue e
        if e.to_s == "auto failed" && @goals.size > 0
          goal = first_goal.goal
          refutation = @numeric_candidate == nil ? nil : arithmetic_feedback(g.goal, hints, @numeric_candidate)
          note = strict_bound_feedback(goal, hints)
          if note == nil
            begin
              sides = @k.dest_eq(goal.concl)
              layout = sides == nil ? nil : @session.elab.record_layout(type_of(sides[0]))
              if layout != nil
                note = record_evidence(goal, sides, layout, hints, true)
              if note == nil && dest_binop(goal.concl, "all") != nil
                note = auto_list_evidence(goal, hints, true)
              if note == nil
                note = witness_feedback(goal, hints)
              if note == nil
                note = hint_feedback(goal, hints, refutation != nil && goal == g.goal)
            rescue diagnostic_error
              note = nil
          if note == nil && @open_interval_case != nil && @open_interval_case[0] == goal
            note = @open_interval_case[1]
          if note != false
            if refutation == nil
              refutation = arithmetic_feedback(g.goal, hints, nil)
            if refutation == nil
              refutation = polynomial_counterexample(g.goal, hints)
            if refutation != nil
              note = note == nil ? refutation : note + "\n" + refutation
          if note
            fail("auto failed\n" + note)
        raise e
    when "specialize"
      tac_specialize(g, args)
    when "symm"
      tac_symm(g)
    when "calc"
      tac_calc(g, args, block)
    when "ext"
      sides = @k.dest_eq(g.goal.concl)
      if sides != nil && type_of(sides[0]).fun?
        return tac_funext(g, args)
      record = sides == nil ? nil : @session.elab.record_layout(type_of(sides[0]))
      if record == nil
        fail("ext: expected an equality of structures, pairs or functions")
      if args.size > 0
        fail("ext: a structure equality takes no binder")
      parts = record_equation(sides, record)
      if parts[0].empty?()
        return close(g, parts[1].call([]))
      refine(g, parts[0].map(-> (eq) g.goal.with_concl(eq)), parts[1])
    when "funext"
      tac_funext(g, args)
    when "subst"
      tac_subst(g, args)
    when "sorry", "admit"
      close(g, @k.sorry_thm(g.goal.concl))
    when "revert"
      tac_revert(g, args)
    when "clear"
      @goals[0] = GoalRef.new(g.goal, g.node, g.index)
    when "try"
      tac_try(args, block, line)
    when "choose"
      tac_choose(g, args)
    when "congr"
      tac_congr(g, args)
    when "gcongr"
      tac_gcongr(g, args)
    else
      if !@session.tactic_aliases.empty?()
        @session.elab.resolve_candidates(name).each -> (candidate)
          if @session.tactic_aliases.has_key?(candidate)
            return expand_tactic(candidate, args, line)
      expression = parse_expr_toks(toks)
      if proof_line?(g.goal, expression)
        return close(g, fit(g, proof_ast(g.goal, expression, g.goal.concl)))
      fail("unknown tactic '" + name + "'")

  # A known proof expression can stand alone as a proof step. Tactic names
  # are dispatched first; term variables and unknown names are not guessed.
  -> proof_line?(goal, expression)
    if expression.kind == :id
      if goal.fixes.any?(->(fixed) fixed[0] == expression.s)
        return false
      return !term_def?(goal, expression.s) && lookup_proof(goal, expression.s) != nil
    if expression.kind == :app || expression.kind == :proj || expression.kind == :paren
      return proof_line?(goal, expression.kids[0])
    expression.kind == :anon

