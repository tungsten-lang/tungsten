# Bounded, statement-only search. Probe a tactic on a detached goal so a
# failed alternative can't fill a sibling's proof hole. Only scripts survive
# the search, and the ordinary prover reconstructs the complete theorem.
+ ProofDiscovery
  ro :refinements, :shared_goals

  -> new(@session)
    @nodes = {}
    @refinements = 0
    @shared_goals = 0

  -> tactic(step)
    if @nodes[step] == nil
      @nodes[step] = TacNode.new(lex_source(step)[0].toks, [], 1)
    @nodes[step]

  -> refine_goal(goal, step)
    p = Prover.new(@session)
    root = GoalRef.new(goal, nil, 0)
    p.goals = [root]
    begin
      p.run_node(tactic(step))
    rescue _e
      return nil
    if p.goals.empty?() && (root.thm == nil || auto_registration_error(root.thm.tags) != nil)
      return nil
    p.goals.map -> (g) g.goal

  -> same_goal?(a, b)
    if a.hyps.size != b.hyps.size || a.fixes.size != b.fixes.size || !tm_eq(a.concl, b.concl)
      return false
    i = 0
    while i < a.hyps.size
      if a.hyps[i][0] != b.hyps[i][0] || !tm_eq(a.hyps[i][1], b.hyps[i][1])
        return false
      i += 1
    i = 0
    while i < a.fixes.size
      if a.fixes[i][0] != b.fixes[i][0] || !tm_eq(a.fixes[i][1], b.fixes[i][1])
        return false
      i += 1
    true

  # For ∃ y, R inputs y, infer an expression for y from checked rules
  # R a A → R b B → R (op a b) (combine A B). Recurse only on inputs
  # fixed by matching. Nothing inferred here is accepted as a proof.
  -> relation_value(goal, prefix, path)
    if @values <= 0 || path.size >= 10 || path.any?(-> (p) tm_eq(p, prefix))
      return nil
    @values -= 1
    goal.hyps.each -> (hyp)
      if hyp[1].tag == :app && tm_eq(hyp[1].a, prefix)
        return hyp[1].b
    head = spine_head(prefix)
    if head.tag != :const || head.op != OP_NONE
      return nil
    query = goal.with_concl(mk_app(prefix, mk_var("§out", type_of(prefix).dom)))
    names = @session.selected_premises(query, false, 16, true)
    names.each -> (name)
      th = @session.theorems[name]
      if !tm_eq(spine_head(premise_conclusion(th.concl)), head)
        next
      rule = make_rule(@probe.d, th, name)
      if rule.lhs.tag != :app || !rule.tvs.empty?()
        next
      mt = Matcher.new(rule.pvars, rule.tvs)
      if !mt.m(rule.lhs.a, prefix, 0, true)
        next
      complete = true
      rule.conds.each -> (premise)
        if !complete
          next
        if premise.tag != :app || premise.b.tag != :var || mt.tm.has_key?(premise.b.vkey)
          # A side condition must already follow from this context. Don't
          # generate a vacuous choice term with an unproved existence guard.
          guard = tm_subst(premise, mt.tm)
          complete = goal.hyps.any?(-> (h) tm_eq(h[1], guard))
          if !complete && arithmetic_guard?(guard)
            result = refine_goal(goal.with_concl(guard), "decide")
            complete = result != nil && result.empty?()
          next
        if tm_frees(premise.a).any?(-> (v) !mt.tm.has_key?(v.vkey))
          complete = false
          next
        inputs = @probe.d.beta_eta_term(tm_subst(premise.a, mt.tm))
        val = relation_value(goal, inputs, path + [prefix])
        complete = val != nil && mt.bind(premise.b, val)
      if complete && tm_frees(rule.lhs.b).all?(-> (v) mt.tm.has_key?(v.vkey))
        return @probe.d.beta_eta_term(tm_subst(rule.lhs.b, mt.tm))
    # Expand one defined input at a time, keeping its operands visible
    # for the next rule. In particular, don't normalize finite sums here.
    parts = strip_app(prefix)
    i = 0
    while i < parts[1].size
      arg = parts[1][i]
      app = strip_app(arg)
      if app[0].tag == :const && @session.k.defs.has_key?(app[0].name)
        rhs = @session.k.defs[app[0].name].concl.b
        if !rhs.tv && ty_eq(type_of(rhs), type_of(app[0]))
          parts[1][i] = @probe.d.beta_eta_term(mk_apps(rhs, app[1]))
          expanded = mk_apps(head, parts[1])
          parts[1][i] = arg
          if @probe.auto_small_term?(expanded, [512])
            val = relation_value(goal, expanded, path + [prefix])
            if val != nil
              return val
      i += 1
    nil

  -> arithmetic_guard?(term)
    if !term.cl || !@probe.auto_small_term?(term, [64])
      return false
    symbols = []
    premise_symbols(term, symbols, [64])
    symbols.empty?()

  -> matches_equation?(name, c)
    rule = make_rule(@probe.d, @session.theorems[name], name)
    mt = Matcher.new(rule.pvars, rule.tvs, true)
    mt.m(rule.lhs, c.a.b, 0, true) && mt.m(rule.rhs, c.b, 0, true)

  # Skip unrelated rigid inputs before apply expands both definitions.
  # A wrapper may directly name the operation required by the rule.
  -> compatible_input?(result, c)
    actual = strip_app(c)[1]
    pattern = strip_app(result)[1]
    if actual.empty?() || pattern.empty?()
      return true
    a = spine_head(actual[0])
    p = spine_head(pattern[0])
    if a.tag != :const || p.tag != :const || a.name == p.name
      return true
    defn = @session.k.defs[a.name]
    defn != nil && tm_contains?(defn.concl.b, p)

  # Many identities share an outer operation (e.g. a power). Count
  # only rewrites with a matching subterm against the branching limit.
  -> rewrite_site?(rule, head, term)
    if term.tag == :lam
      return rewrite_site?(rule, head, term.b)
    if term.tag == :app
      if rewrite_site?(rule, head, term.a) || rewrite_site?(rule, head, term.b)
        return true
    tm_eq(spine_head(term), head) && Matcher.new(rule.pvars, rule.tvs, true).m(rule.lhs, term, 0, true)

  # fps.initial f n c requires every earlier coefficient to vanish
  # and c to be nonzero. Refuse to jump over an undecidable coefficient.
  -> series_head(goal, f, depth)
    if depth > 6
      return nil
    goal.hyps.each -> (h)
      args = strip_app(h[1])
      if is_const?(args[0], "fps.initial") && args[1].size == 3 && tm_eq(args[1][0], f)
        return [tm_show(args[1][1]), tm_show(args[1][2])]
    if f.cl
      i = 0
      while i < 13
        c = @probe.k.compute(mk_app(f, mk_nat(i))).concl.b
        if c.tag != :lit
          return nil
        if !q_zero?(c.val)
          return [i.to_s, tm_show(c)]
        i += 1
      return nil
    pair = dest_binop(f, "fps.mul")
    if pair == nil
      return nil
    a = series_head(goal, pair[0], depth+1)
    b = series_head(goal, pair[1], depth+1)
    if a == nil || b == nil
      return nil
    ["(" + a[0] + ") + (" + b[0] + ")", "(" + a[1] + ") * (" + b[1] + ")"]

  -> series_witness(goal, outer)
    inner = dest_unop_op(outer.b, OP_EX)
    if inner == nil || inner.tag != :lam || !ty_eq(inner.ty, TY_REAL_SINGLETON)
      return nil
    body = inner.b
    args = strip_app(binop_opcode(body) == OP_AND ? body.a.b : body)
    if !is_const?(args[0], "fps.initial") || args[1].size != 3
      return nil
    f = args[1][0]
    n = args[1][1]
    c = args[1][2]
    if f.mx != 0 || n.tag != :bnd || n.idx != 1 || c.tag != :bnd || c.idx != 0
      return nil
    begin
      result = series_head(goal, f, 0)
      if result != nil
        return "use " + result.join(", ")
    rescue _err
      return nil
    nil

  -> candidates(goal)
    c = goal.concl
    head = spine_head(c)
    op = head.tag == :const ? head.op : OP_NONE
    if op == OP_EX && c.b.tag == :lam
      if ty_eq(c.b.ty, ty_nat)
        head_step = series_witness(goal, c.b)
        if head_step != nil
          return [head_step]
      if dest_unop_op(c.b.b, OP_EX) != nil && !ty_eq(c.b.ty, ty_nat)
        begin
          norm = NormWitness.new(@probe).synthesize(c.b)
          if norm != nil
            return [norm]
        rescue _err
          # Unsupported ring expressions can still match other rules.
          norm = nil
      if c.b.ty.fun?() || (ty_eq(c.b.ty, ty_nat) && dest_unop_op(c.b.b, OP_EX) != nil)
        synthesis = PolynomialWitness.new(@probe)
        candidate = synthesis.synthesize(c.b)
        @refinements += synthesis.refinements
        if candidate != nil
          return [candidate]
      body = c.b.b
      if body.tag == :app && body.b.tag == :bnd && body.b.idx == 0 && body.a.mx == 0
        val = relation_value(goal, body.a, [])
        if val != nil
          return ["use " + tm_show(val)]
    if op == OP_ALL || op == OP_IMP
      return ["intro _"]
    if op == OP_AND
      return ["constructor"]
    steps = []
    if op == OP_EQ
      if tm_eq(c.a.b, c.b)
        return ["rfl"]
      steps.push("ring")
      if (c.search_ops & TERM_DIVMOD) != 0 && @session.theorems["eq_div_iff.real"] != nil
        steps.push("field_simp")
    if arithmetic_guard?(c) || (c.cl && is_const?(head, "fps.initial"))
      steps.push("decide")
    if op == OP_LT || op == OP_LE
      steps.push("linarith")
    rewrites = []
    @session.selected_premises(goal, false, 16, true).each -> (name)
      result = premise_conclusion(@session.theorems[name].concl)
      if tm_eq(spine_head(result), head)
        # Don't ask apply to unfold both sides of an unrelated equation
        # (which can include limits or integrals) to test a speculative fit.
        if op == OP_EQ
          if matches_equation?(name, c)
            steps.push("apply " + name)
        elsif compatible_input?(result, c)
          steps.push("apply " + name)
      if binop_opcode(result) == OP_EQ && rewrites.size < 4
        lhs = spine_head(result.a.b)
        if lhs.tag == :const && lhs.op == OP_NONE && tm_contains?(c, lhs) &&
            rewrite_site?(make_rule(@probe.d, @session.theorems[name], name), lhs, c)
          rewrites.push("rw \[" + name + "]")
    steps = steps + rewrites
    # Expose an abbreviation in a predicate's argument before expanding
    # the predicate itself. Limit unfolding along any one path.
    args = []
    while c.tag == :app
      key = rule_head_const_name(c.b)
      if key != nil && @session.k.defs.has_key?(key) && !args.include?(key)
        args.push(key)
      c = c.a
    args.reverse.each -> (name)
      if @session.eqns_of(name).size <= 1
        steps.push("unfold " + name)
    if head.tag == :const && @session.k.defs.has_key?(head.name)
      steps.push("unfold " + head.name)
    steps

  -> expand(goal, unfolds, branches)
    if @fuel <= 0 || !@probe.auto_small_term?(goal.concl, [768])
      return nil
    if @probe.find_assumption(goal) != nil
      return ["assumption"]
    candidates(goal).each -> (step)
      expanding = step.starts_with?("unfold ")
      if expanding && (unfolds >= 1 || !branches.empty?())
        next
      if @fuel <= 0
        return nil
      @fuel -= 1
      children = refine_goal(goal, step)
      if children == nil || children.size > 8
        next
      if children.empty?()
        return [step]
      if !children.any?(-> (g) same_goal?(g, goal))
        branches.push([step, children, expanding])
    if @fuel > 0 && dest_cmp_rel(goal.concl) != nil && @probe.numeric_type?(type_of(goal.concl.b))
      @fuel -= 1
      direct = refine_goal(goal, "nlinarith")
      if direct != nil && direct.empty?()
        return ["nlinarith"]
      proof = prove_with_cut(goal)
      if proof != nil
        return proof
    nil

  # A cut has two obligations. Its proof can require smaller lemmas,
  # and the original goal can require additional facts after the cut.
  # No proposed fact enters the context until the prover accepts it.
  -> prove_with_cut(goal, depth = 0, path = [])
    if depth >= 3 || @fuel < 3
      return nil
    pending = []
    AlgebraicCuts.new(@probe).propose(goal).each -> (claim)
      if @fuel < 3
        return nil
      begin
        prop = @probe.elab_term(goal, lex_source(claim)[0].toks, ty_bool)
      rescue _err
        next
      if tm_eq(prop, goal.concl) || path.any?(-> (c) tm_eq(c, prop)) || goal.hyps.any?(-> (h) tm_eq(h[1], prop))
        next
      name = @probe.fresh_hyp_name(goal)
      header = "have " + name + " : " + claim
      step = header + " := by nlinarith"
      @fuel -= 1
      children = refine_goal(goal, step)
      if children == nil && depth < 2
        sub = prove_with_cut(goal.with_concl(prop), depth + 1, path + [goal.concl])
        if sub == nil || @fuel < 3
          next
        # Keep the script and the nested tactic tree in sync. In
        # particular the inner hypotheses must stay local to the lemma.
        block = sub.map -> (s) tactic(s)
        step = header + "\n  " + sub.join("\n").replace("\n", "\n  ")
        @nodes[step] = TacNode.new(lex_source(header)[0].toks, block, 1)
        @fuel -= 1
        children = refine_goal(goal, step)
      if children == nil || children.size != 1
        next
      after = children[0]
      ["linarith", "nlinarith"].each -> (finish)
        @fuel -= 1
        result = refine_goal(after, finish)
        if result != nil && result.empty?()
          return [step, finish]
      if binop_opcode(prop) == OP_EQ && @fuel > 1
        rewrite = "rw \[" + name + "]"
        @fuel -= 1
        changed = refine_goal(after, rewrite)
        if changed != nil && changed.size == 1 && !tm_eq(changed[0].concl, goal.concl)
          @fuel -= 1
          result = refine_goal(changed[0], "nlinarith")
          if result != nil && result.empty?()
            return [step, rewrite, "nlinarith"]
          pending.push([[step, rewrite], changed[0]])
          next
      pending.push([[step], after])
    pending.each -> (branch)
      rest = prove_with_cut(branch[1], depth + 1, path)
      if rest != nil
        return branch[0] + rest
    nil

  -> discover(c)
    if c.kind != :theorem || c.body != nil || !c.tactics.empty?() || @session.theorems[c.name] != nil
      raise "expected a fresh theorem statement without a proof"
    @session.elab.reset_counter
    @session.elab.begin_decl_shapes
    r = @session.elab.elab_prop(c.ty, c.binders, true)
    @probe = Prover.new(@session)
    cur = GoalRef.new(Goal.new([], [], r[0]), nil, 0)
    @probe.goals = [cur]
    r[1].each -> (nm) cur = @probe.intro1(cur, nm)
    @values = 64
    @fuel = 256
    frontier = DiscoveryFrontier.new(self)
    steps = frontier.solve(cur.goal)
    @shared_goals += frontier.reused
    if steps == nil
      # Run the full portfolio only once. Calling auto at each failed
      # rewrite duplicates its own unfolding and counterexample search.
      result = refine_goal(cur.goal, "auto")
      if result == nil || !result.empty?()
        return nil
      steps = ["auto"]
    script = steps.map -> (step) tactic(step)
    proof = @session.prove_with_tactics(r[0], r[1], script)
    if !proof.hyps.empty?() || !proof.concl.cl || !tm_eq(proof.concl, r[0]) || auto_registration_error(proof.tags) != nil
      raise "invalid reconstructed proof for " + c.name
    steps

  # No earlier solution is added to the search context. Keep the original
  # multiline headers, definitions and imports in the emitted proof file.
  -> complete(src)
    lines = src.split("\n")
    cmds = parse_program(src)
    output = []
    missing = []
    seen = {}
    at = 0
    i = 0
    while i < cmds.size
      c = cmds[i]
      i += 1
      if [:import, :opaque, :def].include?(c.kind)
        @session.elab.reset_counter
        @session.exec(c)
        if @session.failures != 0
          raise "failed to load " + c.name
        next
      if c.kind != :theorem || seen.has_key?(c.name)
        raise "expected a distinct problem at line " + c.line.to_s
      seen[c.name] = true
      steps = discover(c)
      if steps == nil
        missing.push(c.name)
        next
      stop = i < cmds.size ? cmds[i].line - 1 : lines.size
      # Leave any introductory comments with the next declaration.
      while stop > at
        line = lines[stop - 1].strip
        if line != "" && !line.starts_with?("--")
          break
        stop -= 1
      while at < stop
        output.push(lines[at])
        at += 1
      steps.each -> (step) output.push("  " + step.replace("\n", "\n  "))
    if seen.empty?()
      raise "no problems supplied"
    if !missing.empty?()
      raise "open goals: " + missing.join(", ")
    while at < lines.size
      output.push(lines[at])
      at += 1
    output.join("\n")

-> satori_prove(root, args)
  if args.size != 2
    << "usage: satori prove FILE.sat"
    return 1
  begin
    s = Session.new(root)
    s.quiet = true
    s.suppress_stdout = true
    s.load_prelude
    s.current_dir = path_dirname(args[1])
    << ProofDiscovery.new(s).complete(File.read(args[1]))
    0
  rescue err
    << "-- prove: " + err.to_s
    1
