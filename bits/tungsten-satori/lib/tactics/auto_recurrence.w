# Auto sum aliases, recurrences, list/fold invariants, and sum rings.

+ Prover
  # Fold exactly the loaded definition of sum_below, using a checked equation.
  # Matching the complete recursion body distinguishes sums from other recursors.
  -> auto_sum_fold_rule(ty)
    key = ty_show(ty)
    cached = @sum_alias_rules[key]
    if cached != nil
      return cached
    definition = @k.defs["sum_below"]
    if definition == nil
      return nil
    n = mk_var("sum_index", ty_nat)
    f = mk_var("sum_function", ty_fun(ty_nat, ty))
    head = @k.mk_const("sum_below", ty_funs([ty_nat, type_of(f)], ty))
    unfolded = Simp.new(@d, [make_rule(@d, definition, "sum_below")]).rewrite_top(head, 0)
    if unfolded == nil
      return nil
    unfolded = @d.beta_norm_thm(@d.ap_thm(@d.ap_thm(unfolded, n), f))
    equation = @k.gen(n, @k.gen(f, @k.sym(unfolded)))
    rule = make_rule(@d, equation, "sum_below.fold")
    @sum_alias_rules[key] = rule
    rule

  -> auto_sum_alias_top(t, limits)
    spine = strip_app(t)
    head = spine[0]
    if limits[1] <= 0 || limits[2] <= 0 || t.tag != :app || type_of(t).fun? || head.tag != :const || head.name == "sum_below" || @k.defs[head.name] == nil || !auto_small_term?(t, [128])
      return nil
    limits[1] -= 1
    th = nil
    cur = t
    steps = 0
    while steps < 8
      spine = strip_app(cur)
      head = spine[0]
      if head.tag != :const || @k.defs[head.name] == nil
        break
      step = Simp.new(@d, [make_rule(@d, @k.defs[head.name], head.name)]).rewrite_top(head, 0)
      if step == nil
        break
      spine[1].each -> (arg) step = @d.ap_thm(step, arg)
      step = @d.beta_norm_thm(step)
      th = th == nil ? step : @k.trans(th, step)
      cur = dest_binop(th.concl, "=")[1]
      if !auto_small_term?(cur, [128])
        return nil
      if is_const?(spine_head(cur), "sum_below")
        limits[2] -= 1
        return th
      steps += 1
    if th == nil
      return nil
    rule = auto_sum_fold_rule(type_of(t))
    if rule == nil
      return nil
    folded = Simp.new(@d, [rule]).apply_rule(rule, cur, 0)
    if folded == nil
      return nil
    limits[2] -= 1
    @k.trans(th, folded)

  -> auto_sum_alias_conv(t, limits)
    if limits[0] <= 0 || limits[2] <= 0
      return nil
    limits[0] -= 1
    th = nil
    if t.tag == :app
      a = auto_sum_alias_conv(t.a, limits)
      b = auto_sum_alias_conv(t.b, limits)
      if a != nil || b != nil
        th = @k.mk_comb(a == nil ? @k.refl(t.a) : a, b == nil ? @k.refl(t.b) : b)
    elsif t.tag == :lam
      opened = dest_lam_fresh(t, [t])
      body = auto_sum_alias_conv(opened[1], limits)
      if body != nil
        th = @k.abs_rule(opened[0], body)
    cur = th == nil ? t : dest_binop(th.concl, "=")[1]
    step = auto_sum_alias_top(cur, limits)
    if step != nil
      th = th == nil ? step : @k.trans(th, step)
    th

  # One final retry on checked sum notation. Scan at most512 nodes, try16
  # defined heads and convert four sums, unfolding at most eight heads each.
  -> auto_sum_alias_proof(goal, hints, budget)
    if !@sum_aliases_allowed || budget[0] <= 0 || (!comparison?(goal.concl) && @k.dest_eq(goal.concl) == nil)
      return nil
    begin
      limits = [512, 16, 4]
      conversion = auto_sum_alias_conv(goal.concl, limits)
      conclusion = conversion == nil ? goal.concl : dest_binop(conversion.concl, "=")[1]
      # Supplied proofs may still depend on the original hypotheses.
      hyps = goal.hyps + []
      converted = []
      goal.hyps.each -> (h)
        step = auto_sum_alias_conv(h[1], limits)
        if step != nil
          name = "sum_alias" + converted.size.to_s
          while hyps.any?(-> (old) old[0] == name)
            name += "_"
          hyps.push([name, dest_binop(step.concl, "=")[1]])
          converted.push(@k.eq_mp(step, @k.assume(h[1])))
      normalized_hints = hints.map -> (hint)
        step = auto_sum_alias_conv(hint.concl, limits)
        step == nil ? hint : @k.eq_mp(step, hint)
      if conversion == nil && converted.size == 0 && limits[2] == 4
        return nil
      worker = Prover.new(@session)
      worker.registered_search = @registered_search
      worker.sum_aliases_allowed = false
      ref = GoalRef.new(Goal.new(goal.fixes, hyps, conclusion), nil, 0)
      worker.goals = [ref]
      worker.tac_auto(ref, 3, normalized_hints, budget, [])
      if ref.thm == nil || worker.goals.size != 0
        return nil
      result = worker.fit(ref, ref.thm)
      if conversion != nil
        result = @k.eq_mp(@k.sym(conversion), result)
      converted.each -> (proof) result = @d.prove_hyp(proof, result)
      result
    rescue e
      nil

  # One checked bottom-up pass, without repeatedly simplifying a successor
  # chain's expanded children. The same node budget covers premises and facts.
  -> auto_recurrence_successors(t, rule, nodes)
    nodes[0] -= 1
    if nodes[0] < 0
      fail("recurrence: successor conversion limit")
    if t.tag == :lam
      opened = dest_lam_fresh(t, [t])
      return @k.abs_rule(opened[0], auto_recurrence_successors(opened[1], rule, nodes))
    if t.tag != :app
      return @k.refl(t)
    result = @k.mk_comb(auto_recurrence_successors(t.a, rule, nodes), auto_recurrence_successors(t.b, rule, nodes))
    value = dest_binop(result.concl, "=")[1]
    if value.a.tag == :const && value.a.op == OP_SUCC
      result = @k.trans(result, @k.spec(value.b, rule))
    result

  # Check a recurrence premise after opening its binders. Definitions and
  # supplied equalities may expose a ring identity; every conversion is checked.
  -> auto_recurrence_premise(goal, hints, induction = false, paired = false)
    worker = Prover.new(@session)
    root = GoalRef.new(goal, nil, 0)
    worker.goals = [root]
    ref = worker.tac_intro(root, [], true)
    definitions = paired ? auto_relation_definitions(ref.goal.all_terms + (hints.map -> (hint) hint.concl)) : nil
    conversion = paired ? auto_relation_normalize(ref.goal.concl, definitions) : @d.compute_conv(ref.goal.concl)
    conclusion = dest_binop(conversion.concl, "=")[1]
    if !auto_small_term?(conclusion, [paired ? 2048 : 512])
      fail("recurrence: expanded premise limit")
    successor = auto_loaded_rule("succ_eq_add_one.nat")
    successor_nodes = [paired ? 8192 : 1024]
    if successor != nil
      normalized = auto_recurrence_successors(conclusion, successor, successor_nodes)
      conversion = @k.trans(conversion, normalized)
      conclusion = dest_binop(conversion.concl, "=")[1]
    expansion = nil
    if induction
      names = ["nat", "int", "rat", "real"].map -> (suffix) "pow_succ." + suffix
      equation = @k.dest_eq(ref.goal.concl)
      if equation != nil
        names.push("cast_succ." + type_of(equation[0]).name)
      expansions = []
      names.each -> (name)
        rule = auto_loaded_rule(name)
        if rule != nil
          expansions.push(make_rule(@d, rule, name))
      if expansions.size > 0
        expansion = Simp.new(@d, expansions)
        expansion.step_limit = 512
        normalized = expansion.simp_conv_opt(conclusion, 0)
        if normalized != nil
          conversion = @k.trans(conversion, normalized)
          conclusion = dest_binop(conversion.concl, "=")[1]
    facts = (ref.goal.hyps.map -> (h) @k.assume(h[1])) + hints
    rules = []
    converted_facts = []
    induction_rules = []
    facts.each_with_index -> (fact, i)
      if rules.size < 32 && auto_small_term?(fact.concl, [paired ? 512 : 128])
        begin
          converted = @k.eq_mp(paired ? auto_relation_normalize(fact.concl, definitions) : @d.compute_conv(fact.concl), fact)
          if auto_small_term?(converted.concl, [paired ? 2048 : 512])
            if successor != nil
              converted = @k.eq_mp(auto_recurrence_successors(converted.concl, successor, successor_nodes), converted)
            if expansion != nil
              # Each already size-bounded fact gets its own normalization fuel.
              fact_expansion = Simp.new(@d, expansions)
              fact_expansion.step_limit = 512
              normalized = fact_expansion.simp_conv_opt(converted.concl, 0)
              if normalized != nil
                converted = @k.eq_mp(normalized, converted)
            parts = paired ? auto_relation_parts(converted, [8]) : [converted]
            parts.each -> (part)
              if rules.size < 32
                rule = make_rule(@d, part, "recurrence premise")
                rules.push(rule)
                if i >= goal.hyps.size && i < ref.goal.hyps.size
                  induction_rules.push(rule)
            converted_facts.push(converted)
        rescue e
          0
    # Use the newly introduced induction hypothesis before supplied rules can
    # rewrite inside an unfolded recursive body and change its matching shape.
    if induction_rules.size > 0
      induction_simp = Simp.new(@d, induction_rules)
      induction_simp.step_limit = 512
      simplified = induction_simp.simp_conv_opt(conclusion, 0)
      if simplified != nil
        conversion = @k.trans(conversion, simplified)
        conclusion = dest_binop(conversion.concl, "=")[1]
    simplifier = Simp.new(@d, paired ? rules + definitions : rules)
    simplifier.step_limit = 512
    simplified = simplifier.simp_conv_opt(conclusion, 0)
    if simplified != nil
      conversion = @k.trans(conversion, simplified)
      conclusion = dest_binop(conversion.concl, "=")[1]
    # Checked rewrites may duplicate a bounded input; ring expansion stays capped.
    equality = @k.dest_eq(conclusion)
    proof = is_const?(conclusion, "⊤") ? @k.truth : nil
    if paired
      proof = auto_relation_result(conclusion, [4])
    if equality != nil && auto_small_term?(conclusion, [1024])
      begin
        equality.each -> (side) recurrence_ring_cost(side, type_of(side).name, [128])
        proof = tm_eq(equality[0], equality[1]) ? @k.refl(equality[0]) : @k.ring_eq(equality[0], equality[1])
      rescue e
        0
    if proof == nil && induction && equality != nil && auto_small_term?(conclusion, [1024])
      proof = auto_arithmetic_proof(ref.goal.with_concl(conclusion), converted_facts, [1])
    if proof == nil
      fail("recurrence: initial value or step is not established")
    worker.goals = [ref]
    worker.close(ref, worker.fit(ref, @k.eq_mp(@k.sym(conversion), proof)))
    worker.fit(root, root.thm)

  -> auto_recurrence_indices(term, kind = "nat")
    terms = []
    auto_collect_terms(term, terms)
    indices = []
    # Preserve numeric sequence candidates first. A list may also feed a
    # structured result whose numeric observation appears in the outer formula.
    passes = kind == "list" ? [true, false] : [true]
    passes.each -> (numeric)
      terms.each -> (term)
        spine = strip_app(term)
        head = spine[0]
        args = spine[1]
        if indices.size < 2 && args.size > 0 && numeric_type?(type_of(term)) == numeric && (head.tag == :var || (head.tag == :const && head.op == OP_NONE))
          args.reverse.each -> (index)
            if indices.size < 2 && index.tag == :var && type_of(index).tag == :c && type_of(index).name == kind && !indices.any?(-> (old) tm_eq(old, index))
              indices.push(index)
    indices

  # Infer degree <=3 coefficients from the requested answer, then replay an
  # existing induction lemma. At most two sequence indices per orientation;
  # never recursively guess another polynomial while checking its premises.
  -> auto_polynomial_recurrence(goal, hints, budget)
    equality = @k.dest_eq(goal.concl)
    if equality == nil || !numeric_type?(type_of(equality[0])) || !auto_small_term?(goal.concl, [256])
      return nil
    [false, true].each -> (reverse)
      left = equality[reverse ? 1 : 0]
      right = equality[reverse ? 0 : 1]
      indices = auto_recurrence_indices(left)
      indices.each -> (index)
        if budget[0] > 0
          begin
            recognized = recurrence_coefficients(@k, right, index)
            degree = recognized[0]
            cs = recognized[1]
            name = degree <= 1 ? "linear_eq" : (degree == 2 ? "quadratic" : "cubic")
            counter = ty_eq(type_of(left), ty_nat) && tm_eq(right, index)
            rule = auto_loaded_rule(counter ? "recurrence.count" : "recurrence." + name + "." + type_of(left).name)
            if rule != nil
              budget[0] -= 1
              values = degree <= 1 ? [cs[0], cs[1]] : (degree == 2 ? [cs[2], cs[1], cs[0]] : [cs[3], cs[2], cs[1], cs[0]])
              if counter
                values = []
              result = rule
              ([mk_lam(index, left)] + values + [index]).each -> (value) result = @k.spec(value, result)
              result = @d.beta_norm_thm(result)
              while dest_binop(result.concl, "⇒") != nil
                premise = dest_binop(result.concl, "⇒")[0]
                result = @k.mp(result, auto_recurrence_premise(goal.with_concl(premise), hints))
              sides = @k.dest_eq(result.concl)
              sides.each -> (side) recurrence_ring_cost(side, type_of(side).name, [128])
              if !tm_eq(sides[1], right)
                result = @k.trans(result, @k.ring_eq(sides[1], right))
              return reverse ? @k.sym(result) : result
          rescue e
            0
    nil

  # Recognize A*r^n+B from the requested answer. The shifted sequence must
  # satisfy the loaded geometric rule; no rate, base or step is assumed.
  # Natural goals require B=0, since subtraction there is truncated.
  -> auto_geometric_equality(goal, hints, budget)
    equality = @k.dest_eq(goal.concl)
    if equality == nil || !numeric_type?(type_of(equality[0])) || !auto_small_term?(goal.concl, [256])
      return nil
    ty = type_of(equality[0])
    rule = auto_loaded_rule("recurrence.geometric_eq." + ty.name)
    if rule == nil
      return nil
    zero = mk_lit(ty.name == "nat" || ty.name == "int" ? 0 : Q_ZERO, ty)
    [false, true].each -> (reverse)
      left = equality[reverse ? 1 : 0]
      right = equality[reverse ? 0 : 1]
      indices = auto_recurrence_indices(left)
      terms = []
      auto_collect_terms(right, terms)
      attempts = 0
      terms.each -> (power)
        parts = dest_binop(power, "^")
        if parts != nil && parts[1].tag == :var && indices.any?(-> (index) tm_eq(index, parts[1])) && !tm_free_in?(parts[1], parts[0]) && attempts < 2 && budget[0] > 0
          attempts += 1
          budget[0] -= 1
          begin
            index = parts[1]
            recognized = recurrence_atom_coefficients(@k, right, index, power)
            if recognized[0] > 1
              fail("recurrence: not affine in a single power")
            constant = recognized[1][0]
            coefficient = recognized[1][1]
            shifted = !tm_eq(constant, zero)
            if shifted && ty.name == "nat"
              fail("recurrence: natural offset must be on the sequence side")
            value = left
            if shifted
              value = mk_apps(@k.mk_const("-", ty_funs([ty, ty], ty)), [left, constant])
            sequence = mk_lam(index, value)
            result = @d.beta_norm_thm(@k.spec(index, @k.spec(parts[0], @k.spec(sequence, rule))))
            premise = dest_binop(result.concl, "⇒")[0]
            result = @k.mp(result, auto_recurrence_premise(goal.with_concl(premise), hints))
            initial = @d.beta_norm_term(mk_app(sequence, mk_lit(0, ty_nat)))
            base = auto_recurrence_premise(goal.with_concl(@k.eq_tm(initial, coefficient)), hints)
            times = @k.mk_const("*", ty_funs([ty, ty], ty))
            result = @k.trans(result, @k.mk_comb(@k.mk_comb(@k.refl(times), base), @k.refl(power)))
            if shifted
              plus = @k.mk_const("+", ty_funs([ty, ty], ty))
              result = @k.mk_comb(@k.mk_comb(@k.refl(plus), result), @k.refl(constant))
            sides = @k.dest_eq(result.concl)
            sides.each -> (side) recurrence_ring_cost(side, ty.name, [128])
            result = @k.trans(@k.ring_eq(left, sides[0]), @k.trans(result, @k.ring_eq(sides[1], right)))
            return reverse ? @k.sym(result) : result
          rescue e
            0
    nil

  # One library induction for a small numeric closed form. Its step receives
  # exactly the current-index equality, never the goal at the next index.
  # The premise checker performs bounded algebra, with no recursive auto.
  -> auto_recurrence_identity(goal, hints, budget, kind = "nat")
    equality = @k.dest_eq(goal.concl)
    if equality == nil || !numeric_type?(type_of(equality[0])) || !auto_small_term?(goal.concl, [256]) || budget[0] <= 0
      return nil
    rule = auto_loaded_rule(kind == "list" ? "list.recursive_identity" : "recurrence.identity")
    if rule == nil
      return nil
    [false, true].each -> (reverse)
      left = equality[reverse ? 1 : 0]
      right = equality[reverse ? 0 : 1]
      auto_recurrence_indices(left, kind).each -> (index)
        if budget[0] > 0
          begin
            if !recurrence_formula?(@k, right, index, [64], [4, []])
              fail("recurrence: unsupported closed form")
            recurrence_ring_cost(right, type_of(right).name, [128])
            budget[0] -= 1
            sequence = mk_lam(index, left)
            formula = mk_lam(index, right)
            types = {}
            ty_match(dest_unop(rule.concl, "∀").ty, type_of(sequence), types)
            result = @k.inst_type(rule, types)
            [sequence, formula, index].each -> (value) result = @k.spec(value, result)
            result = @d.beta_norm_thm(result)
            while dest_binop(result.concl, "⇒") != nil
              premise = dest_binop(result.concl, "⇒")[0]
              proof = nil
              begin
                proof = auto_recurrence_premise(goal.with_concl(premise), hints, true)
              rescue e
                if kind == "list"
                  proof = auto_list_identity_premise(goal.with_concl(premise), hints, budget)
                else
                  fail("recurrence: unproved premise")
              result = @k.mp(result, proof)
            return reverse ? @k.sym(result) : result
          rescue e
            0
    nil

  # Try one universally quantified parameter, retaining it in the induction
  # hypothesis so a recursive call may pass a different value. At most two
  # argument variables per index; every generalized base and step is checked.
  -> auto_recurrence_family(goal, hints, budget)
    equality = @k.dest_eq(goal.concl)
    if equality == nil || !numeric_type?(type_of(equality[0])) || !auto_small_term?(goal.concl, [256]) || budget[0] <= 0
      return nil
    rule = auto_loaded_rule("recurrence.family")
    if rule == nil
      return nil
    [false, true].each -> (reverse)
      left = equality[reverse ? 1 : 0]
      right = equality[reverse ? 0 : 1]
      auto_recurrence_indices(left).each -> (index)
        terms = []
        auto_collect_terms(left, terms)
        parameters = []
        terms.each -> (term)
          spine = strip_app(term)
          if numeric_type?(type_of(term)) && spine[1].any?(-> (arg) tm_eq(arg, index)) && (spine[0].tag == :var || (spine[0].tag == :const && spine[0].op == OP_NONE))
            spine[1].reverse.each -> (arg)
              if parameters.size < 2 && arg.tag == :var && !tm_eq(arg, index) && !parameters.any?(-> (old) tm_eq(old, arg))
                parameters.push(arg)
        parameters.each -> (parameter)
          if budget[0] > 0
            begin
              if !recurrence_formula?(@k, right, index, [64], [4, []])
                fail("recurrence: unsupported family formula")
              recurrence_ring_cost(right, type_of(right).name, [128])
              budget[0] -= 1
              sequence = mk_lam(index, mk_lam(parameter, left))
              formula = mk_lam(index, mk_lam(parameter, right))
              types = {}
              ty_match(dest_unop(rule.concl, "∀").ty, type_of(sequence), types)
              result = @k.inst_type(rule, types)
              [sequence, formula, index].each -> (value) result = @k.spec(value, result)
              result = @d.beta_norm_thm(result)
              while dest_binop(result.concl, "⇒") != nil
                premise = dest_binop(result.concl, "⇒")[0]
                result = @k.mp(result, auto_recurrence_premise(goal.with_concl(premise), hints, true))
              result = @k.spec(parameter, result)
              return reverse ? @k.sym(result) : result
            rescue e
              0
    nil

  -> auto_relation_heads(t, names, nodes)
    nodes[0] -= 1
    if nodes[0] < 0
      fail("list relation: definition scan limit")
    if t.tag == :const && @k.defs[t.name] != nil && !names.include?(t.name)
      if names.size >= 32
        fail("list relation: definition limit")
      names.push(t.name)
    if t.tag == :app
      auto_relation_heads(t.a, names, nodes)
      auto_relation_heads(t.b, names, nodes)
    elsif t.tag == :lam
      auto_relation_heads(t.b, names, nodes)
    0

  # Use checked constructor equations instead of expanding opaque recursive
  # tails into recursors. Include only definitions reached from this premise.
  -> auto_relation_definitions(terms)
    names = []
    nodes = [8192]
    terms.each -> (term) auto_relation_heads(term, names, nodes)
    rules = []
    i = 0
    while i < names.size
      name = names[i]
      equations = @session.eqns_of(name)
      if equations.size == 0
        projection = auto_loaded_rule(name + ".mk")
        if projection != nil && projection.tags.size == 0
          equations = [projection]
      equations.each -> (equation)
        if equation.hyps.size == 0 && equation.tags.size == 0
          if rules.size >= 64
            fail("list relation: defining equation limit")
          rules.push(make_rule(@d, equation, name))
          auto_relation_heads(equation.concl, names, nodes)
      i += 1
    rules

  -> auto_relation_normalize(t, rules, facts = [])
    simplifier = Simp.new(@d, rules)
    simplifier.hyp_rules = facts
    simplifier.step_limit = 1024
    simplifier.simp_conv(t, 0)

  # Project conjunctions through binders and guards without dropping either.
  # Every resulting rewrite theorem retains the original hypotheses and tags.
  -> auto_relation_parts(th, leaves, variables = [], guards = [])
    quant = dest_unop(th.concl, "∀")
    if quant != nil
      opened = dest_lam_fresh(quant, [th.concl] + th.hyps)
      return auto_relation_parts(@k.spec(opened[0], th), leaves, variables + [opened[0]], guards)
    implication = dest_binop(th.concl, "⇒")
    if implication != nil
      return auto_relation_parts(@k.mp(th, @k.assume(implication[0])), leaves, variables, guards + [implication[0]])
    conjunction = dest_binop(th.concl, "∧")
    if conjunction != nil
      return auto_relation_parts(@k.conj1(th), leaves, variables, guards) + auto_relation_parts(@k.conj2(th), leaves, variables, guards)
    leaves[0] -= 1
    if leaves[0] < 0
      fail("list relation: fact projection limit")
    result = th
    guards.reverse.each -> (guard) result = @k.disch(guard, result)
    variables.reverse.each -> (variable) result = @k.gen(variable, result)
    [result]

  -> auto_relation_result(t, leaves)
    if is_const?(t, "⊤")
      return @k.truth
    conjunction = dest_binop(t, "∧")
    if conjunction != nil
      return @k.conj(auto_relation_result(conjunction[0], leaves), auto_relation_result(conjunction[1], leaves))
    leaves[0] -= 1
    equation = @k.dest_eq(t)
    if leaves[0] < 0 || equation == nil || !auto_small_term?(t, [1024])
      fail("list relation: equation limit")
    if tm_eq(equation[0], equation[1])
      return @k.refl(equation[0])
    equation.each -> (side) recurrence_ring_cost(side, type_of(side).name, [128])
    @k.ring_eq(equation[0], equation[1])

  -> auto_relation_shape?(t, leaves)
    conjunction = dest_binop(t, "∧")
    if conjunction != nil
      return auto_relation_shape?(conjunction[0], leaves) && auto_relation_shape?(conjunction[1], leaves)
    leaves[0] -= 1
    equation = @k.dest_eq(t)
    leaves[0] >= 0 && equation != nil && type_of(equation[0]).name != "bool"

  -> auto_relation_state_call?(t, index, state)
    terms = []
    auto_collect_terms(t, terms)
    terms.any? -> (term)
      args = strip_app(term)[1]
      args.any?(-> (arg) tm_eq(arg, index)) && args.any?(-> (arg) tm_eq(arg, state))

  # Prefer rewriting the stateful call to its formula, independently in each
  # coordinate. The checked symmetry is reversed when rebuilding the result.
  -> auto_relation_orient(th, index, state)
    conjunction = dest_binop(th.concl, "∧")
    if conjunction != nil
      return @k.conj(auto_relation_orient(@k.conj1(th), index, state), auto_relation_orient(@k.conj2(th), index, state))
    equation = @k.dest_eq(th.concl)
    if !auto_relation_state_call?(equation[0], index, state) && auto_relation_state_call?(equation[1], index, state)
      return @k.sym(th)
    th

  -> auto_relation_restore(th, target)
    conjunction = dest_binop(target, "∧")
    if conjunction != nil
      return @k.conj(auto_relation_restore(@k.conj1(th), conjunction[0]), auto_relation_restore(@k.conj2(th), conjunction[1]))
    tm_eq(th.concl, target) ? th : @k.sym(th)

  # Assemble a list certificate from proofs of individual propositions. Only
  # beta-reduce the predicate application; the item itself may be expensive.
  -> auto_list_evidence(goal, hints, report = false)
    predicate = goal.concl.a.b
    xs = goal.concl.b
    step = auto_loaded_rule("list.all_cons")
    base = auto_loaded_rule("list.all_nil")
    if step == nil || base == nil
      return nil
    begin
      types = {}
      ty_match(dest_unop(step.concl, "∀").ty, type_of(predicate), types)
      step = @k.spec(predicate, @k.inst_type(step, types))
      facts = hints + (goal.hyps.map -> (h) @k.assume(h[1]))
      cells = []
      gap = report ? [nil, nil] : nil
      while true
        rest = mk_app(goal.concl.a, xs)
        tail = list_item_evidence(rest, facts, nil)
        if tail != nil
          if report && gap[0] == nil
            gap[0] = tail
          break
        if is_const?(xs, "nil")
          tail = @k.spec(predicate, @k.inst_type(base, types))
          break
        if dest_binop(xs, "cons") == nil
          if !report || gap[1] != nil
            return nil
          gap[1] = rest
          tail = @k.assume(rest)
          break
        term = mk_app(predicate, xs.a.b)
        beta = predicate.tag == :lam ? @k.beta(term) : nil
        head = list_item_evidence(beta == nil ? term : beta.concl.b, facts, gap)
        if head == nil
          return nil
        cells.push([xs, beta == nil ? head : @k.eq_mp(@k.sym(beta), head)])
        xs = xs.b
      if report && (gap[0] == nil || gap[1] == nil)
        return nil
      cells.reverse.each -> (cell)
        values = cell[0]
        instance = @k.spec(values.b, @k.spec(values.a.b, step))
        tail = @k.mp(@k.mp(instance, cell[1]), tail)
      if report
        return checked_progress_note(gap[0], gap[1], nil, [@k.disch(gap[1], tail)])
      return tail
    rescue unsupported_rule
      return nil

  -> list_item_evidence(term, facts, gap)
    proof = facts.find(-> (fact) tm_eq(fact.concl, term))
    if proof == nil
      proof = @session.exact_premise(term)
    if gap != nil
      if proof == nil && (gap[1] == nil || tm_eq(gap[1], term))
        gap[1] = term
        return @k.assume(term)
      if proof != nil && gap[0] == nil
        gap[0] = proof
    proof

  # One list induction with one generalized state, keeping up to four
  # coordinate equations together. At most two existing argument pairs are
  # tried; the premise checker performs bounded rewriting and ring arithmetic.
  -> auto_list_relation(goal, hints, budget)
    if budget[0] <= 0 || goal.hyps.size > 12 || hints.size > 8 || !auto_small_term?(goal.concl, [256]) || !auto_relation_shape?(goal.concl, [4])
      return nil
    rule = auto_loaded_rule("list.recursive_relation")
    if rule == nil
      return nil
    terms = []
    auto_collect_terms(goal.concl, terms)
    pairs = []
    terms.each -> (term)
      spine = strip_app(term)
      if spine[0].tag == :var || (spine[0].tag == :const && spine[0].op == OP_NONE)
        spine[1].each -> (index)
          if index.tag == :var && index.ty.tag == :c && index.ty.name == "list"
            spine[1].reverse.each -> (state)
              if pairs.size < 2 && state.tag == :var && !state.ty.fun? && !tm_eq(state, index) && !pairs.any?(-> (pair) tm_eq(pair[0], index) && tm_eq(pair[1], state))
                pairs.push([index, state])
    pairs.each -> (pair)
      if budget[0] > 0
        budget[0] -= 1
        begin
          conclusion = auto_relation_orient(@k.assume(goal.concl), pair[0], pair[1]).concl
          predicate = mk_lam(pair[0], mk_lam(pair[1], conclusion))
          types = {}
          ty_match(dest_unop(rule.concl, "∀").ty, type_of(predicate), types)
          result = @k.inst_type(rule, types)
          [predicate, pair[0]].each -> (value) result = @k.spec(value, result)
          result = @d.beta_norm_thm(result)
          while dest_binop(result.concl, "⇒") != nil
            premise = dest_binop(result.concl, "⇒")[0]
            result = @k.mp(result, auto_recurrence_premise(goal.with_concl(premise), hints, true, true))
          return fit_concl(auto_relation_restore(@k.spec(pair[1], result), goal.concl), goal.concl)
        rescue e
          0
    nil

  # Reverse the complete loaded fold definition. Matching its entire recursion
  # body checks the direction, initial state and step, not just the head name.
  -> auto_fold_rule(name, list_ty, state_ty)
    key = name + ":" + ty_show(list_ty) + ":" + ty_show(state_ty)
    if @fold_alias_rules[key] != nil
      return @fold_alias_rules[key]
    definition = @k.defs[name]
    if definition == nil
      return nil
    step = mk_var("fold_step", ty_funs([list_ty.args[0], state_ty], state_ty))
    xs = mk_var("fold_list", list_ty)
    state = mk_var("fold_state", state_ty)
    head = @k.mk_const(name, ty_funs([type_of(step), list_ty, state_ty], state_ty))
    unfolded = Simp.new(@d, [make_rule(@d, definition, name)]).rewrite_top(head, 0)
    if unfolded == nil
      return nil
    [step, xs, state].each -> (value) unfolded = @d.ap_thm(unfolded, value)
    equation = @k.sym(@d.beta_norm_thm(unfolded))
    [state, xs, step].each -> (value) equation = @k.gen(value, equation)
    rule = make_rule(@d, equation, name + ".fold")
    @fold_alias_rules[key] = rule
    rule

  -> auto_fold_call(t, list_ty)
    names = ["list.foldl", "list.foldr"]
    if names.include?(spine_head(t).name)
      return @k.refl(t)
    cur = t
    result = nil
    steps = 0
    while steps < 8
      spine = strip_app(cur)
      head = spine[0]
      if head.tag != :const || @k.defs[head.name] == nil
        break
      conv = Simp.new(@d, [make_rule(@d, @k.defs[head.name], head.name)]).rewrite_top(head, 0)
      if conv == nil
        break
      spine[1].each -> (arg) conv = @d.ap_thm(conv, arg)
      conv = @d.beta_norm_thm(conv)
      result = result == nil ? conv : @k.trans(result, conv)
      cur = dest_binop(result.concl, "=")[1]
      if !auto_small_term?(cur, [256])
        return nil
      if names.include?(spine_head(cur).name)
        return result
      steps += 1
    if result == nil
      return nil
    names.each -> (name)
      rule = auto_fold_rule(name, list_ty, type_of(t))
      if rule != nil
        folded = Simp.new(@d, [rule]).apply_rule(rule, cur, 0)
        if folded != nil
          return @k.trans(result, folded)
    nil

  # Abstract only the selected, locally closed traversal call. Keeping the
  # whole conclusion preserves mutually dependent components of an invariant.
  -> auto_fold_body(t, call, state)
    if tm_eq(t, call)
      return state
    if t.tag == :app
      return mk_app(auto_fold_body(t.a, call, state), auto_fold_body(t.b, call, state))
    if t.tag == :lam
      return mk_lam_raw(t.name, t.ty, auto_fold_body(t.b, call, state))
    t

  # One loaded invariant theorem, with its base and preservation premises
  # proved independently. At most two calls from a 256-node conclusion, eight
  # alias unfoldings each, sharing auto's fuel. Premises cannot start induction.
  -> auto_fold_invariant(goal, hints, budget)
    if budget[0] <= 0 || goal.hyps.size > 12 || hints.size > 8 || !auto_small_term?(goal.concl, [256])
      return nil
    terms = []
    auto_collect_terms(goal.concl, terms)
    attempts = 0
    terms.each -> (call)
      spine = strip_app(call)
      if attempts < 2 && budget[0] > 0 && call.tag == :app && !type_of(call).fun? && spine[0].tag == :const && @k.defs[spine[0].name] != nil && spine[1].size >= 2
        args = spine[1]
        initial = args[args.size - 1]
        index = -1
        args.each_with_index -> (arg, i)
          if i < args.size - 1 && type_of(arg).tag == :c && type_of(arg).name == "list"
            index = i
        if index >= 0 && ty_eq(type_of(initial), type_of(call))
          attempts += 1
          budget[0] -= 1
          begin
            state = mk_var(fresh_name("fold_state", goal.all_terms), type_of(call))
            xs = mk_var(fresh_name("fold_list", goal.all_terms + [state]), type_of(args[index]))
            predicate = mk_lam(state, auto_fold_body(goal.concl, call, state))
            conversion = auto_fold_call(call, type_of(args[index]))
            if conversion != nil
              folded = strip_app(dest_binop(conversion.concl, "=")[1])
              rule = auto_loaded_rule(folded[0].name + "_invariant_on")
              if rule == nil || folded[1].size != 3
                fail("fold: invariant rule not loaded")
              types = {}
              ty_match(dest_unop(rule.concl, "∀").ty, type_of(folded[1][0]), types)
              result = @k.inst_type(rule, types)
              [folded[1][0], predicate, folded[1][1]].each -> (value) result = @k.spec(value, result)
              initial = folded[1][2]
            else
              rule = auto_loaded_rule("list.recursive_invariant")
              if rule == nil
                fail("fold: recursive invariant rule not loaded")
              generalized = args + []
              generalized[index] = xs
              generalized[args.size - 1] = state
              sequence = mk_lam(xs, mk_lam(state, mk_apps(spine[0], generalized)))
              types = {}
              ty_match(dest_unop(rule.concl, "∀").ty, type_of(sequence), types)
              result = @k.inst_type(rule, types)
              [sequence, predicate, args[index]].each -> (value) result = @k.spec(value, result)
            result = @d.beta_norm_thm(result)
            while dest_binop(result.concl, "⇒") != nil || dest_unop(result.concl, "∀") != nil
              if dest_unop(result.concl, "∀") != nil
                result = @d.beta_norm_thm(@k.spec(initial, result))
              else
                premise = dest_binop(result.concl, "⇒")[0]
                worker = Prover.new(@session)
                ref = GoalRef.new(goal.with_concl(premise), nil, 0)
                worker.goals = [ref]
                opened = worker.tac_intro(ref, [], true)
                proof = worker.auto_list_bound_premise(opened.goal, hints, budget)
                worker.close(opened, proof)
                result = @k.mp(result, worker.fit(ref, ref.thm))
            if conversion != nil
              conversion = replace_conv(goal.concl, call, conversion)
              result = fit_concl(result, dest_binop(conversion.concl, "=")[1])
              result = @k.eq_mp(@k.sym(conversion), result)
            return fit_concl(result, goal.concl)
          rescue e
            0
    nil

  # Normalize one list-induction branch, then use bounded non-inductive auto.
  # Conversion proofs retain the original hypotheses; nested induction is disabled.
  -> auto_list_bound_premise(goal, hints, budget)
    conversion = @d.compute_conv(goal.concl)
    conclusion = dest_binop(conversion.concl, "=")[1]
    successor = auto_loaded_rule("succ_eq_add_one.nat")
    successor_nodes = [8192]
    if successor != nil
      conversion = @k.trans(conversion, auto_recurrence_successors(conclusion, successor, successor_nodes))
      conclusion = dest_binop(conversion.concl, "=")[1]
    nodes = [4096]
    if !auto_small_term?(conclusion, [1024])
      fail("list bound: expanded conclusion limit")
    hyps = []
    conversions = []
    member_rule = auto_loaded_rule("list.forall_cons")
    goal.hyps.each -> (h)
      proof = @k.assume(h[1])
      if member_rule != nil
        simplifier = Simp.new(@d, [make_rule(@d, member_rule, "list.forall_cons")])
        simplifier.step_limit = 512
        step = simplifier.simp_conv_opt(proof.concl, 0)
        if step != nil
          proof = @k.eq_mp(step, proof)
      proof = @k.eq_mp(@d.compute_conv(proof.concl), proof)
      if successor != nil
        proof = @k.eq_mp(auto_recurrence_successors(proof.concl, successor, successor_nodes), proof)
      if !auto_small_term?(proof.concl, nodes)
        fail("list bound: hypothesis limit")
      hyps.push([h[0], proof.concl])
      conversions.push(proof)
    normalized_hints = hints.map -> (hint)
      proof = @k.eq_mp(@d.compute_conv(hint.concl), hint)
      if successor != nil
        proof = @k.eq_mp(auto_recurrence_successors(proof.concl, successor, successor_nodes), proof)
      if !auto_small_term?(proof.concl, nodes)
        fail("list bound: hint limit")
      proof
    result = auto_list_bound_branch(Goal.new(goal.fixes, hyps, conclusion), normalized_hints, budget, [2])
    conversions.each -> (proof) result = @d.prove_hyp(proof, result)
    @k.eq_mp(@k.sym(conversion), result)

  # Split at most two exposed conditional summands, never inside a binder.
  -> auto_list_bound_branch(goal, hints, budget, splits)
    terms = []
    auto_collect_terms(goal.concl, terms)
    if splits[0] > 0 && budget[0] > 0
      terms.each -> (term)
        spine = strip_app(term)
        if spine[0].op == OP_ITE && spine[1].size == 3 && numeric_type?(type_of(term))
          condition = spine[1][0]
          known = goal.hyps.any? -> (h) tm_eq(h[1], condition) || tm_eq(h[1], @k.neg_tm(condition))
          if !known
            splits[0] -= 1
            budget[0] -= 1
            name = "list_condition"
            while goal.hyps.any?(-> (h) h[0] == name)
              name += "_"
            yes = auto_list_bound_branch(goal.add_hyp(name, condition), hints, budget, splits)
            no = auto_list_bound_branch(goal.add_hyp(name, @k.neg_tm(condition)), hints, budget, splits)
            return @k.disj_cases(@k.excluded_middle(condition), yes, no)
    worker = Prover.new(@session)
    worker.registered_search = @registered_search
    ref = GoalRef.new(goal, nil, 0)
    worker.goals = [ref]
    simplified = [ref]
    begin
      simplified = worker.tac_simp(ref, [], true)
    rescue e
      0
    if ref.thm == nil && simplified.size > 0
      worker.tac_auto(simplified[0], 3, hints, budget, [goal.concl])
    if ref.thm == nil || worker.goals.size != 0
      fail("list bound: open branch")
    worker.fit(ref, ref.thm)

  # One list induction for a small numeric bound. Hypotheses mentioning the
  # list are reverted by the existing induction tactic and checked in each case.
  -> auto_list_bound(goal, hints, budget)
    comparison = dest_cmp_rel(goal.concl)
    if comparison == nil || !["≤", "<"].include?(comparison[0]) || !numeric_type?(type_of(comparison[1])) || !auto_small_term?(goal.concl, [256]) || goal.hyps.size > 12 || hints.size > 8 || budget[0] <= 0
      return nil
    indices = auto_recurrence_indices(comparison[1], "list")
    auto_recurrence_indices(comparison[2], "list").each -> (index)
      if indices.size < 2 && !indices.any?(-> (old) tm_eq(old, index))
        indices.push(index)
    indices.each -> (index)
      if budget[0] > 0
        begin
          if !recurrence_formula?(@k, comparison[1], index, [64], [4, []]) || !recurrence_formula?(@k, comparison[2], index, [64], [4, []])
            fail("list bound: unsupported formula")
          name = nil
          goal.fixes.each -> (fix)
            if tm_eq(fix[1], index)
              name = fix[0]
          if name == nil
            fail("list bound: missing binder")
          budget[0] -= 1
          worker = Prover.new(@session)
          root = GoalRef.new(goal, nil, 0)
          worker.goals = [root]
          worker.tac_induction_impl(root, [Tok.new(:id, name, 0, 0)], [], true)
          branches = worker.goals + []
          if branches.size != 2
            fail("list bound: unexpected constructors")
          branches.each -> (branch)
            proof = auto_list_bound_premise(branch.goal, hints, budget)
            worker.close(branch, worker.fit(branch, proof))
          return worker.fit(root, root.thm)
        rescue e
          0
    nil

  -> sum_uses_bound?(t, n)
    if (t.search_ops & TERM_FINITE_SUM) == 0
      return false
    if t.tag == :lam
      return sum_uses_bound?(t.b, n)
    if t.tag != :app
      return false
    if t.a.tag == :app && is_const?(t.a.a, "sum_below") && tm_eq(t.a.b, n)
      return true
    sum_uses_bound?(t.a, n) || sum_uses_bound?(t.b, n)

  # A bounded pointwise hypothesis identifies the induction variable.
  # Revert dependent hypotheses, unfold the outer sum recurrence once
  # per branch, and let registered closure rules consume the IH.
  -> auto_sum_induction(goal, hints)
    if goal.hyps.size > 12 || hints.size > 8 || !auto_small_term?(goal.concl, [256])
      return nil
    goal.hyps.each -> (h)
      q = dest_unop_op(h[1], OP_ALL)
      if q == nil || q.tag != :lam || q.ty != TY_NAT_SINGLETON || binop_opcode(q.b) != OP_IMP
        next
      lt = q.b.a.b
      if binop_opcode(lt) != OP_LT || lt.a.b.tag != :bnd || lt.a.b.idx != 0 ||
          lt.b.tag != :var || !sum_uses_bound?(goal.concl, lt.b)
        next
      fix = goal.fixes.find(-> (v) tm_eq(v[1], lt.b))
      if fix == nil
        next
      begin
        worker = Prover.new(@session, application_conversions)
        worker.registered_search = true
        # Prefer a registered rule for the exact sum constructor when
        # the imported library has already proved the closure theorem.
        key = auto_relation_operand_key(goal.concl)
        if key != nil && !@session.auto_rules.empty?()
          candidates = []
          add_registered_bucket(registered_index, key, candidates, 4)
          direct = worker.auto_hint_proof(goal, candidates, hints, [8, 1], [])
          if direct != nil
            return direct
        rules = []
        ["succ_eq_add_one.nat", "sum_below_zero", "sum_below_succ"].each -> (name)
          th = auto_loaded_rule(name)
          if th == nil
            return nil
          rules.push(make_rule(@d, th, name))
        root = GoalRef.new(goal, nil, 0)
        worker.goals = [root]
        # Reusing n for its predecessor would make the induction hypothesis
        # look like a cycle in the parent goal. Keep hint variables fresh too.
        avoid = goal.all_terms + [lt.b]
        hints.each -> (th) avoid = avoid + th.hyps + [th.concl]
        pred = fresh_name("i", avoid)
        worker.tac_induction_impl(root, [Tok.new(:id, fix[0], 0, 0)], [pred], true)
        branches = worker.goals + []
        if branches.size != 2
          return nil
        budget = [24, 4]
        branches.each -> (branch)
          simp = Simp.new(@d, rules)
          simp.step_limit = 512
          refs = worker.simp_at_goal(branch, simp)
          if branch.thm == nil && refs.size == 1
            target = refs[0].goal
            # A local closure law can play the same role as a registered
            # one. Pass only rules for this predicate into the branch.
            head = spine_head(target.concl)
            local = hints + []
            if head.op == OP_NONE
              target.hyps.each -> (hyp)
                if dest_unop_op(hyp[1], OP_ALL) != nil && tm_eq(spine_head(auto_rule_conclusion(hyp[1])), head)
                  auto_add_fact(local, @k.assume(hyp[1]))
            worker.tac_auto(refs[0], 3, local, budget, [goal.concl])
        if root.thm != nil && worker.goals.empty?()
          return worker.fit(root, root.thm)
      rescue open_branch
        return nil
      return nil
    nil

  -> auto_small_term?(term, nodes)
    nodes[0] -= 1
    if nodes[0] < 0
      return false
    if term.tag == :app
      return auto_small_term?(term.a, nodes) && auto_small_term?(term.b, nodes)
    if term.tag == :lam
      return auto_small_term?(term.b, nodes)
    true

  # Collect linear combinations over a common range or list into one sum.
  # Stop at each sum: its body is checked at a fresh index, never enumerated.
  -> collect_sum_conv(t, fuel, count = nil)
    if count != nil && tm_eq(t, count.concl.a.b)
      return count
    if ((t.search_ops & TERM_FINITE_SUM) == 0 && count == nil) || t.tag != :app || t.a.tag != :app
      return nil
    head = t.a.a
    if is_const?(head, "sum_below") || is_const?(head, "sum_list")
      return @k.refl(t)
    if ![OP_ADD, OP_SUB, OP_MUL].include?(head.op)
      return nil
    fuel[0] -= 1
    if fuel[0] < 0
      fail("sum linearity: term limit")
    # A range length can itself be a scalar multiplying an explicit sum.
    left_count = head.op == OP_MUL && (t.b.search_ops & TERM_FINITE_SUM) != 0 ? nil : count
    right_count = head.op == OP_MUL && (t.a.b.search_ops & TERM_FINITE_SUM) != 0 ? nil : count
    left = collect_sum_conv(t.a.b, fuel, left_count)
    right = collect_sum_conv(t.b, fuel, right_count)
    if head.op == OP_MUL
      if (left == nil) == (right == nil)
        return nil
    elsif left == nil || right == nil
      return nil
    sum = left == nil ? right.concl.b : left.concl.b
    list = is_const?(sum.a.a, "sum_list")
    domain = sum.a.b
    ty = type_of(t)
    if head.op == OP_MUL
      coefficient = left == nil ? t.a.b : t.b
      rule = "const_mul"
      args = list ? [domain, sum.b, coefficient] : [coefficient, sum.b, domain]
    else
      if !tm_eq(sum.a, right.concl.b.a)
        return nil
      rule = head.op == OP_ADD ? "add" : "sub"
      args = list ? [domain, sum.b, right.concl.b.b] : [sum.b, right.concl.b.b, domain]
    law = auto_loaded_rule((list ? "sum_list_" : "sum_") + rule + "." + ty.name)
    if law == nil
      return nil
    if list
      types = {}
      if !ty_match(dest_unop(law.concl, "∀").ty, type_of(domain), types)
        return nil
      law = @k.inst_type(law, types)
    args.each -> (arg) law = @k.spec(arg, law)
    lifted = combination_binop(head.name, ty, left == nil ? @k.refl(t.a.b) : left, right == nil ? @k.refl(t.b) : right)
    if head.op == OP_MUL && left != nil
      commute = auto_loaded_rule("mul_comm." + ty.name)
      if commute == nil
        return nil
      lifted = @k.trans(lifted, @k.spec(coefficient, @k.spec(sum, commute)))
    compressed = @k.eq_mp(@d.beta_eta_conv(law.concl), law)
    @k.trans(lifted, @k.trans(@d.beta_eta_conv(lifted.concl.b), @k.sym(compressed)))

  # The opposite sum fixes the range. Its length is the sum of ones.
  -> collect_counted_sum(term, sum, fuel)
    if !is_const?(sum.a.a, "sum_below") || !tm_contains?(term, sum.a.b)
      return nil
    ty = type_of(sum)
    constant = auto_loaded_rule("sum_const." + ty.name)
    identity = auto_loaded_rule("mul_one." + ty.name)
    if constant == nil || identity == nil
      return nil
    one = mk_lit((ty.name == "rat" || ty.name == "real") ? Q_ONE : 1, ty)
    law = @k.spec(sum.a.b, @k.spec(one, constant))
    length = law.concl.b.a.b
    count = @k.sym(@k.trans(law, @k.spec(length, identity)))
    collect_sum_conv(term, fuel, count)

  # Express zero over the same range as the opposite sum. The usual
  # funext step can then prove vanishing without an index bound.
  -> zero_sum_conv(term, other)
    if term.tag != :lit || !q_zero?(ring_lit_q(term, type_of(term).name)) || dest_binop(other, "sum_below") == nil
      return nil
    law = auto_loaded_rule("sum_below.zero." + type_of(term).name)
    law == nil ? nil : @k.sym(@k.spec(other.a.b, law))

  -> auto_sum_ring(left, right, goal = nil, hints = [], depth = 0)
    if !numeric_type?(type_of(left)) || !auto_small_term?(left, [256]) || !auto_small_term?(right, [256])
      return nil
    begin
      fuel = [20]
      a = collect_sum_conv(left, fuel)
      b = collect_sum_conv(right, fuel)
      local = goal != nil && depth < 4 && goal.hyps.size + hints.size <= 12 &&
        (!hints.empty?() || goal.hyps.any?(-> (h) dest_unop_op(h[1], OP_ALL) != nil))
      if local && a == nil && b != nil
        a = zero_sum_conv(left, b.concl.b)
      elsif local && b == nil && a != nil
        b = zero_sum_conv(right, a.concl.b)
      if a == nil && b != nil
        a = collect_counted_sum(left, b.concl.b, fuel)
      elsif b == nil && a != nil
        b = collect_counted_sum(right, a.concl.b, fuel)
      if a == nil || b == nil || !tm_eq(a.concl.b.a, b.concl.b.a)
        return nil
      if !local && tm_eq(left, a.concl.b) && tm_eq(right, b.concl.b)
        return nil
      f = a.concl.b.b
      g = b.concl.b.b
      index = local ? auto_fresh(goal, hints, [f,g], type_of(f).dom) : mk_var(fresh_name("i", [f,g]), type_of(f).dom)
      equation = @k.eq_tm(mk_app(f, index), mk_app(g, index))
      normalized = @d.beta_eta_conv(equation)
      body = normalized.concl.b
      begin
        pointwise = sum_ring_identity(body)
      rescue unexpanded
        pointwise = nil
        if local && auto_small_term?(body, [192])
          sub = goal.with_concl(body)
          if (body.search_ops & TERM_FINITE_SUM) != 0
            pointwise = auto_sum_ring(body.a.b, body.b, sub, hints, depth+1)
            if pointwise == nil
              pair = FiniteReindex.new(self).paired(goal, hints, a.concl.b, b.concl.b, index, body)
              if pair != nil
                return @k.trans(a, @k.trans(pair, @k.sym(b)))
          else
            pointwise = IdentityClosure.new(self, type_of(body.b)).prove(sub, hints)
        if pointwise == nil
          rules = auto_relation_definitions([body])
          if rules.empty?()
            return nil
          simp = Simp.new(@d, rules)
          simp.step_limit = 128
          step = simp.simp_definition_conv(body)
          if tm_eq(body, step.concl.b) || !auto_small_term?(step.concl.b, [384])
            return nil
          pointwise = @k.eq_mp(@k.sym(step), sum_ring_identity(step.concl.b))
      functions = funext_proof(f, g, index, @k.eq_mp(@k.sym(normalized), pointwise))
      middle = @d.ap_term(a.concl.b.a, functions)
      @k.trans(a, @k.trans(middle, @k.sym(b)))
    rescue unsupported
      nil

  -> sum_ring_identity(equation)
    left = equation.a.b
    right = equation.b
    nodes = [192]
    recurrence_ring_cost(left, type_of(left).name, nodes, 6)
    recurrence_ring_cost(right, type_of(right).name, nodes, 6)
    @k.ring_eq(left, right)

  # Distribute small summands using proved algebra and sum rules. This final
  # fallback is confined to existing finite sums: four conversions, 128 input
  # nodes each, quadratic summands, 512 simp steps and eight guard checks.
  -> auto_sum_arithmetic(goal, hints)
    if !comparison?(goal.concl)
      return nil
    terms = []
    auto_collect_terms(goal.concl, terms)
    goal.hyps.each -> (h) auto_collect_terms(h[1], terms)
    facts = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
    comparisons = []
    facts.each -> (th) normalize_comparisons(th, comparisons)
    inferred = []
    attempts = 4
    guards = [8]
    rules_by_type = {}
    terms.each -> (term)
      spine = strip_app(term)
      if attempts > 0 && is_const?(spine[0], "sum_below") && spine[1].size == 2 && numeric_type?(type_of(term)) && spine[1][1].tag == :lam && auto_small_term?(term, [128])
        nodes = [64]
        degree = auto_quadratic_degree(spine[1][1].b, nodes)
        if degree >= 0 && degree <= 2 && nodes[0] >= 0
          attempts -= 1
          suffix = type_of(term).name
          rules = rules_by_type[suffix]
          if rules == nil
            rules = []
            ["left_distrib", "right_distrib", "mul_sub", "sum_add", "sum_sub", "sum_const_mul", "sum_mul_const", "sum_below.single", "sum_below.single_out", "sum_below.zero"].each -> (prefix)
              name = prefix + "." + suffix
              th = auto_loaded_rule(name)
              if th != nil
                rules.push(make_rule(@d, th, name))
            rules_by_type[suffix] = rules
          simplifier = Simp.new(@d, rules)
          simplifier.step_limit = 512
          simplifier.hyp_rules = facts
          prover = self
          simplifier.discharger = -> (condition)
            if guards[0] > 0
              guards[0] -= 1
              begin
                worker = Prover.new(prover.session)
                worker.linarith_proof(Goal.new(goal.fixes, [], condition), comparisons)
              rescue e
                nil
            else
              nil
          begin
            th = simplifier.simp_conv_opt(term, 0)
            if th != nil
              auto_add_fact(inferred, th)
          rescue e
            0
    if inferred.size == 0
      return nil
    auto_arithmetic_proof(goal, facts + inferred, [1])

  # Local quantified bounds may need arithmetic to discharge their guards.
  # Match them backwards, using the same checked, bounded rule search.
  -> auto_local_hints(goal)
    shape = auto_rule_shape(goal.concl)
    if shape == nil
      return []
    out = []
    relation = auto_rule_conclusion(goal.concl)
    lefts = auto_operand_heads(relation.a.b)
    rights = auto_operand_heads(relation.b)
    goal.hyps.each -> (h)
      if dest_unop(h[1], "∀") != nil || dest_binop(h[1], "⇒") != nil
        pattern = auto_rule_shape(h[1])
        if pattern != nil && pattern[0] == shape[0] && (pattern[1] == "*" || lefts.include?(pattern[1])) && (pattern[2] == "*" || rights.include?(pattern[2]))
          out.push(@k.assume(h[1]))
    out

  # Open just a predicate whose defining body is a universal statement.
  # The term and its arguments keep their spelling inside the guards.
  -> quantified_predicate_conv(term)
    head = spine_head(term)
    if head.tag != :const || head.op != OP_NONE
      return nil
    definition = @k.defs[head.name]
    if definition == nil || !auto_small_term?(definition.concl.b, [128]) || !auto_small_term?(term, [128])
      return nil
    body = definition.concl.b
    while body.tag == :lam
      body = body.b
    if dest_unop(body, "∀") == nil
      return nil
    conv = proof_head_conv(term, ["∀"])
    conv != nil && auto_small_term?(conv.concl.b, [256]) ? conv : nil

  # From P(s) = ∀ x, H(s,x) → Q(x), derive Q(x) or restrict P to another
  # parameter. Local facts supply the rule, registered lemmas prove its guards.
  -> auto_predicate_transfer(goal, hints)
    head = strip_app(goal.concl)[0]
    if head.op != OP_NONE || (head.tag != :const && head.tag != :var) || goal.hyps.size + hints.size > 16
      return nil
    direct = []
    wrapped = []
    facts = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
    facts.each -> (fact)
      rule = fact
      if dest_unop(rule.concl, "∀") == nil
        step = quantified_predicate_conv(rule.concl)
        if step == nil
          next
        rule = @k.eq_mp(step, fact)
        if tm_eq(strip_app(fact.concl)[0], head)
          wrapped.push(rule)
      if tm_eq(strip_app(auto_rule_conclusion(rule.concl))[0], head)
        direct.push(rule)
    if direct.empty?() && wrapped.empty?()
      return nil
    worker = Prover.new(@session, application_conversions)
    worker.registered_search = true
    budget = [24, 4]
    proof = worker.auto_hint_proof(goal, direct, hints, budget, [])
    if proof != nil || wrapped.empty?()
      return proof
    conv = quantified_predicate_conv(goal.concl)
    if conv == nil
      return nil
    ref = GoalRef.new(goal.with_concl(conv.concl.b), nil, 0)
    worker.goals = [ref]
    leaf = worker.tac_intro(ref, [], true)
    proof = worker.auto_hint_proof(leaf.goal, wrapped, hints, budget, [])
    if proof == nil
      return nil
    worker.close(leaf, worker.fit(leaf, proof))
    @k.eq_mp(@k.sym(conv), ref.thm)

