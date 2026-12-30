# Auto arithmetic disjunctions, interval witnesses, and sum identities.

+ Prover
  # A guard such as ¬p in the disjunction supplies p while proving another
  # arm. Restore the proof of each local assumption before closing the goal.
  -> auto_arithmetic_disjunction(goal, depth, hints, budget, seen)
    if binop_opcode(goal.concl) != OP_OR || depth <= 1 || budget[0] <= 0 || goal.hyps.size > 12 || hints.size > 8 || !auto_small_term?(goal.concl, [256]) || !auto_has_arithmetic(goal.concl)
      return nil
    denials = []
    if !arithmetic_denials(@k.assume(@k.neg_tm(goal.concl)), denials) || denials.size > 12
      return nil
    attempts = 2
    denials.each_with_index -> (denial, i)
      arm = dest_unop_op(denial.concl, OP_NOT)
      if arm == nil || !comparison?(arm)
        next
      if attempts <= 0 || budget[0] <= 0
        break
      attempts -= 1
      budget[0] -= 1
      branch = goal.with_concl(arm)
      denials.each_with_index -> (other, j)
        if i != j
          name = "arithmetic_case" + j.to_s
          while branch.hyps.any?(-> (hyp) hyp[0] == name)
            name += "_"
          branch = branch.add_hyp(name, other.concl)
      begin
        worker = Prover.new(@session, application_conversions)
        worker.registered_search = @registered_search
        ref = GoalRef.new(branch, nil, 0)
        worker.goals = [ref]
        worker.tac_auto(ref, depth - 1, hints, budget, seen + [goal.concl])
        if ref.thm != nil && worker.goals.empty?()
          proof = worker.fit(ref, ref.thm)
          denials.each -> (other) proof = @d.prove_hyp(other, proof)
          return classical_by_contra(goal.concl, @k.not_elim(denial, proof))
      rescue _open
        0
    nil

  # Only shorten a diagnostic with an unconditional, dependency-free equivalence.
  -> show_missing_condition(missing)
    original = tm_show(missing)
    begin
      simp = Simp.new(@d, [], @session.simp_by_head, @session.simp_general)
      simp.step_limit = 128
      conv = simp.simp_conv_opt(missing, 0)
      if conv != nil && conv.hyps.size == 0 && conv.tags.size == 0
        rhs = conv.concl.b
        if rhs.op != OP_TRUE && rhs.op != OP_FALSE
          short = tm_show(rhs)
          if short.size < original.size
            return short
    rescue e
      return original
    original

  # Run once at the tactic boundary, never while auto is exploring a branch.
  -> strict_bound_feedback(goal, hints)
    sides = dest_binop(goal.concl, "<")
    if sides == nil || !numeric_type?(type_of(sides[0]))
      return nil
    ty = type_of(sides[0])
    le = @k.mk_const("≤", ty_funs([ty, ty], ty_bool))
    th = feedback_proof(goal.with_concl(mk_apps(le, sides)), hints)
    if th == nil
      return nil
    equal = @k.eq_tm(sides[0], sides[1])
    apart = @k.neg_tm(equal)
    nodes = [384]
    small_context = goal.hyps.size <= 12 && goal.hyps.all?(-> (h) auto_small_term?(h[1], nodes))
    small_hints = hints.size <= 8 && hints.all?(-> (hint) auto_small_term?(hint.concl, nodes))
    if small_context && small_hints && auto_small_term?(goal.concl, [96])
      begin
        sides.each -> (side) recurrence_ring_cost(side, ty.name, [96])
        allowed = th.tags + ["oracle:arith", "oracle:ring", "oracle:sat"]
        hints.each -> (hint) allowed = tags_union(allowed, hint.tags)
        same = feedback_proof(goal.with_concl(equal), hints)
        if same != nil
          if !same.tags.include?("sorry") && same.tags.all?(-> (tag) allowed.include?(tag))
            return checked_progress_note(same, nil)
          # The tie conflicts with a proposed repair, but its dependencies
          # cannot justify reporting it. Suppress the other diagnostic routes.
          return false
        note = strict_argument_feedback(goal, sides, th, equal, hints, allowed)
        if note != nil
          return note
      rescue diagnostic_error
        0
    checked_progress_note(th, apart)

  # Try the arguments of the same unary or binary operation. A smaller gap
  # must suffice for strictness, and closing it must force equal endpoints.
  -> strict_argument_feedback(goal, sides, bound, equal, hints, allowed)
    if sides[0].tag != :app || sides[1].tag != :app
      return nil
    left = strip_app(sides[0])
    right = strip_app(sides[1])
    if !tm_eq(left[0], right[0]) || left[1].size != right[1].size || left[1].size > 2
      return nil
    original = show_missing_condition(@k.neg_tm(equal))
    left[1].each_with_index -> (a, i)
      b = right[1][i]
      if tm_eq(a, b)
        ty = type_of(a)
        if a.tag == :lit || !numeric_type?(ty)
          next
        b = mk_lit(ty == ty_rat || ty == ty_real ? Q_ZERO : 0, ty)
      same = @k.eq_tm(a, b)
      missing = @k.neg_tm(same)
      if tm_show(missing).size >= original.size || find_assumption(goal.with_concl(missing)) != nil
        next
      collapse = feedback_proof(goal.with_concl(equal).add_hyp("_same", same), hints)
      if collapse == nil || !collapse.tags.all?(-> (tag) allowed.include?(tag))
        next
      repair = feedback_proof(goal.add_hyp("_apart", missing), hints)
      if repair == nil || !repair.tags.all?(-> (tag) allowed.include?(tag)) || feedback_proof(goal.with_concl(missing), hints) != nil
        next
      forced = feedback_proof(goal.with_concl(same), hints)
      if forced == nil
        return checked_progress_note(bound, missing, nil, [collapse, repair])
      if forced.tags.all?(-> (tag) allowed.include?(tag))
        return checked_progress_note(@d.prove_hyp(forced, collapse), nil)
    nil

  -> feedback_proof(goal, hints)
    ref = GoalRef.new(goal, nil, 0)
    probe = Prover.new(@session, application_conversions)
    probe.registered_search = @registered_search
    probe.goals = [ref]
    begin
      probe.tac_auto(ref, 3, hints, [24, 4], [], true)
      if ref.thm == nil || probe.goals.size != 0
        return nil
      probe.fit(ref, ref.thm)
    rescue e
      nil

  # Specialize a local range bound at the index in the failed comparison.
  # First prove the whole conditional. A second model must satisfy the guard
  # together with the original hypotheses, so we never suggest e.g. n < n.
  -> index_repair(goal)
    if !comparison?(goal.concl) || goal.hyps.size > 8
      return nil
    budget = [4]
    [goal.concl.a.b, goal.concl.b].each -> (call)
      if call.tag != :app || call.a.tag != :var || type_of(call.b) != ty_nat
        next
      goal.hyps.each -> (h)
        if dest_unop_op(h[1], OP_ALL) == nil || model_range_guard(h[1]) == nil
          next
        rule = @k.spec(call.b, @k.assume(h[1]))
        missing = rule.concl.a.b
        bound = @k.mp(rule, @k.assume(missing))
        if !comparison?(bound.concl) || !(tm_eq(bound.concl.a.b, call) || tm_eq(bound.concl.b, call))
          next
        proof = auto_arithmetic_proof(goal, [bound], budget)
        if proof != nil && hyps_has?(proof.hyps, missing)
          return @k.disch(missing, proof)
    nil

  # A rule offers a repair only after matching the actual goal and discharging
  # every other premise. Explicit hints take priority over library suggestions.
  -> hint_feedback(goal, hints, refuted = false)
    nodes = [128]
    if hints.size > 8 || goal.hyps.size > 12 || !auto_small_term?(goal.concl, nodes)
      return nil
    if refuted && hints.empty?()
      repair = index_repair(goal)
      if repair != nil
        missing = repair.concl.a.b
        if auto_numeric_counterexample(goal.with_concl(@k.neg_tm(missing)), [])
          return checked_progress_note(repair, missing)
        return nil
    fuel = [6]
    note = rule_feedback(goal, hints, hints, fuel)
    if note == nil && fuel[0] > 0 && @session.auto_rules.size > 0
      rules = auto_registered_hints(goal)
      # For a specific arithmetic conclusion, a large theorem may already
      # have all but one hypothesis in scope. Check those direct matches
      # before smaller rules with wildcard operands consume the search fuel.
      shape = auto_rule_shape(goal.concl)
      if shape != nil && (shape[1] != "*" || shape[2] != "*")
        key = "math|" + shape.join("|")
      elsif dest_unop(goal.concl, "∃") != nil
        key = auto_relation_operand_key(goal.concl)
      else
        key = nil
      if key != nil
        entries = @session.auto_rule_index[key]
        if entries != nil
          direct = []
          i = 0
          while i < entries.size && direct.size < 4
            entry = entries[i]
            direct.push(entry[2]) if @session.theorems[entry[0]] == entry[1]
            i += 1
          note = direct_rule_feedback(goal, direct, hints)
      if note == nil
        note = auto_quantified_bound(goal, hints, true)
      if note == nil
        note = rule_feedback(goal, arr_sub(rules, 0, 8), hints, fuel)
    if note != nil || (goal.hyps.size == 0 && hints.size == 0)
      return note
    # An unsolicited repair must use the caller's evidence and leave a
    # smaller premise. Limit these probes to assumptions and linear arithmetic.
    defaults = auto_default_hints(goal)
    if defaults.size == 0
      return nil
    facts = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
    input_nodes = [384]
    if !facts.all?(-> (th) auto_small_term?(th.concl, input_nodes))
      return nil
    numeric = []
    facts.each -> (th) normalize_comparisons(th, numeric, true)
    terms = numeric.map -> (th) numeric_disequality?(th.concl) ? th.concl.b : th.concl
    if numeric.size > 12 || !auto_binary_cost_ok?(terms)
      return nil
    rule_feedback(goal, arr_sub(defaults, 0, 12), hints, [8], numeric, 127 - nodes[0])

  -> match_feedback_rule(goal, hint, hints, node_limit)
    if hint.tags.include?("sorry") || !auto_small_term?(hint.concl, [node_limit])
      return nil
    body = hint.concl
    while dest_unop(body, "∀") != nil && body.b.tag == :lam
      body = body.b.b
    if dest_binop(body, "⇒") == nil
      return nil
    auto_application(goal, hint, hints)

  -> rule_feedback(goal, candidates, hints, fuel, numeric = nil, missing_limit = 128)
    candidates.each -> (hint)
      if fuel[0] == 0
        return nil
      begin
        applied = match_feedback_rule(goal, hint, hints, 128)
        if applied != nil && (numeric == nil || applied[1].size >= 2)
          note = hint_premise_note(goal, applied, hints, fuel, numeric, missing_limit, 4)
          if note != nil
            return note
      rescue e
        0
    nil

  # For rules with the same conclusion shape, prefer a repair that uses
  # more of the author's facts. Equal scores keep registration order.
  -> direct_rule_feedback(goal, candidates, hints)
    ranked = []
    candidates.each -> (hint)
      begin
        applied = match_feedback_rule(goal, hint, hints, 512)
        if applied != nil && applied[1].size >= 2 && applied[1].size <= 8
          score = goal.hyps.count -> (h) hyps_has?(applied[1], h[1])
          ranked.push([score, applied])
      rescue e
        0
    fuel = [6]
    ranked.sort_by(-> (entry) -entry[0]).each -> (entry)
      if fuel[0] <= 0
        return nil
      begin
        note = hint_premise_note(goal, entry[1], hints, fuel, [], 128, 8)
        if note != nil
          return note
      rescue e
        0
    nil

  -> default_premise_evidence(goal, hints, numeric, fuel)
    given = hints.find -> (th) tm_eq(th.concl, goal.concl)
    if given != nil
      return [given, true]
    if !comparison?(goal.concl) && !numeric_disequality?(goal.concl)
      return [nil, false]
    term = numeric_disequality?(goal.concl) ? goal.concl.b : goal.concl
    if !auto_binary_cost_ok?([term])
      return [nil, false]
    sides = dest_cmp_rel(term)
    if sides != nil && sides[1].tag == :lit && sides[2].tag == :lit
      value = @k.compute(goal.concl)
      if is_const?(value.concl.b, "⊤")
        return [@d.eqt_elim(value), false]
    # Probe under assumptions to distinguish arithmetic truths from facts
    # that use the context. Restore the dependencies of every used hint.
    assumptions = numeric.map -> (th) @k.assume(th.concl)
    proof = auto_arithmetic_proof(goal, assumptions, fuel)
    if proof == nil || proof.hyps.size == 0
      return [proof, false]
    used = proof.hyps
    used.each -> (premise)
      source = numeric.find -> (th) tm_eq(th.concl, premise)
      if source == nil
        return [nil, false]
      proof = @d.prove_hyp(source, proof)
    [proof, true]

  -> hint_premise_note(goal, applied, hints, fuel, numeric, missing_limit, premise_limit)
    if applied[1].size == 0 || applied[1].size > premise_limit
      return nil
    result = applied[0]
    supported = numeric == nil
    known = nil
    missing = nil
    seen = {}
    applied[1].each -> (premise)
      if !tm_set_add?(seen, premise)
        next
      if !auto_small_term?(premise, [128]) || tm_contains?(premise, goal.concl)
        return nil
      sub = goal.with_concl(premise)
      proof = find_assumption(sub)
      if proof == nil
        if fuel[0] <= 0
          return nil
        if numeric == nil
          fuel[0] -= 1
          proof = feedback_proof(sub, hints)
        else
          found = default_premise_evidence(sub, hints, numeric, fuel)
          proof = found[0]
          supported = supported || found[1]
      if proof != nil
        if proof.hyps.size > 0
          supported = true
        known = known == nil ? proof : @k.conj(known, proof)
        result = @d.prove_hyp(proof, result)
      elsif missing == nil
        missing = premise
      else
        return nil
    if !supported || missing == nil || fuel[0] <= 0 || !auto_small_term?(missing, [missing_limit])
      return nil
    fuel[0] -= 1
    if feedback_proof(goal.with_concl(@k.neg_tm(missing)), hints) != nil
      return nil
    ref = GoalRef.new(goal.add_hyp("_premise", missing), nil, 0)
    conditional = @k.disch(missing, fit(ref, result))
    progress = known == nil ? conditional : known
    if dest_binop(auto_rule_conclusion(missing), "∧") != nil
      note = conjunct_premise_note(goal, hints, missing, conditional)
      if note == false
        return nil
      if note != nil
        return note
    if dest_binop(missing, "<") != nil && auto_binary_cost_ok?([missing])
      note = strict_premise_note(goal, hints, missing, conditional, progress)
      if note != nil
        return note
    checked_progress_note(progress, missing, nil, [conditional])

  # A bundled condition may repeat evidence the caller supplied separately.
  # Keep the binders and guards on each part, and check the smaller repair.
  -> conjunct_premise_note(goal, hints, premise, conditional)
    begin
      known = nil
      gap = nil
      parts = auto_relation_parts(@k.assume(premise), [4])
      parts.each -> (part)
        proof = find_assumption(goal.with_concl(part.concl))
        if proof == nil
          proof = hints.find -> (hint) tm_eq(hint.concl, part.concl)
        if proof != nil
          known = known == nil ? proof : @k.conj(known, proof)
        elsif gap == nil || tm_eq(gap, part.concl)
          gap = part.concl
        else
          return nil
      if known == nil || gap == nil
        return nil
      sub = goal.with_concl(premise).add_hyp("_part", gap)
      repair = feedback_proof(sub, hints)
      if repair == nil || !hyps_has?(repair.hyps, gap)
        return nil
      if feedback_proof(goal.with_concl(@k.neg_tm(gap)), hints) != nil
        return false
      checked_progress_note(known, gap, nil, [@k.disch(gap, @k.mp(conditional, repair))])
    rescue unsupported
      nil

  # A local weak bound may express the missing strict comparison in simpler
  # coordinates. Under that bound, check both directions before naming the gap.
  -> strict_premise_note(goal, hints, missing, conditional, progress)
    size = tm_show(@k.neg_tm(@k.eq_tm(missing.a.b, missing.b))).size
    trials = 4
    (hyp_thms(goal) + hints).reverse.each -> (bound)
      sides = dest_binop(bound.concl, "≤")
      if sides == nil || !ty_eq(type_of(sides[0]), type_of(missing.b)) || !auto_binary_cost_ok?([bound.concl])
        next
      equal = @k.eq_tm(sides[0], sides[1])
      apart = @k.neg_tm(equal)
      if tm_show(apart).size > size || bound.tags.include?("sorry")
        next
      if trials == 0
        return nil
      trials -= 1
      begin
        necessary = linarith_proof(Goal.new(goal.fixes, [], apart), [@k.assume(missing)])
        strict = linarith_proof(Goal.new(goal.fixes, [], missing), [bound, @k.assume(apart)])
        if !hyps_has?(necessary.hyps, missing) || !hyps_has?(strict.hyps, apart)
          next
        repair = @k.disch(apart, @k.mp(conditional, strict))
        return checked_progress_note(bound, apart, nil, [repair, @k.disch(missing, necessary), progress])
      rescue e
        0
    nil

  -> checked_progress_note(th, missing, witness = nil, support = [])
    tags = th.tags
    support.each -> (proof) tags = tags_union(tags, proof.tags)
    if tags.include?("sorry")
      return nil
    proved = tm_show(th.concl)
    need = missing == nil ? nil : show_missing_condition(missing)
    deps = tags.select -> (tag) tag.starts_with?("split:")
    if deps.size > 0
      # Split workers can only vouch for premises once their checks finish.
      fields = ["⋯ partial-proof", proved]
      if need != nil
        fields.push(need)
      if witness != nil
        fields.push(witness)
      return fields.join("\t") + "   \[" + deps.join(", ") + "]"
    partial_proof_note(proved, need, witness)

  # Treat endpoints as suggestions. Prove every original conjunct at
  # the same witness, including comparisons that supplied no endpoint.
  -> auto_interval_witness(goal, ex, known)
    discrete = ex.ty == TY_NAT_SINGLETON || ex.ty == TY_INT_SINGLETON
    if (!discrete && ex.ty != TY_RAT_SINGLETON && ex.ty != TY_REAL_SINGLETON) || !auto_small_term?(ex.b, [128])
      return nil
    parts = witness_components(ex.b)
    if parts.size > 6
      return nil
    ty = ex.ty
    opened = dest_lam_fresh(ex, goal.all_terms)
    v = opened[0]
    lower = []
    upper = []
    symbolic = []
    fixed = nil
    minus = @k.mk_const("-", ty_funs([ty, ty], ty))
    times = @k.mk_const("*", ty_funs([ty, ty], ty))
    begin
      parts.each -> (part)
        cmp = dest_cmp_rel(tm_instantiate(part, v, 0))
        if cmp == nil || !ty_eq(type_of(cmp[1]), ty)
          return nil
        if occurs_bnd(part, 0)
          if discrete
            endpoint = integer_endpoint(cmp, v)
            if endpoint == nil
              next
            if endpoint[0] == :fixed
              fixed = endpoint[1]
            else
              bounds = endpoint[0] == :lower ? lower : upper
              if !bounds.any?(-> (other) tm_eq(other, endpoint[1]))
                bounds.push(endpoint[1])
            next
          difference = mk_apps(minus, [cmp[2], cmp[1]])
          poly = recurrence_atom_coefficients(@k, difference, v, v)
          if poly[0] == 0
            next
          slope = poly[1][1]
          if poly[0] != 1
            return nil
          if slope.tag != :lit
            if cmp[0] == "="
              return nil
            symbolic.push([part, slope])
            next
          if tm_eq(cmp[1], v) && !tm_free_in?(v, cmp[2])
            bound = cmp[2]
          elsif tm_eq(cmp[2], v) && !tm_free_in?(v, cmp[1])
            bound = cmp[1]
          else
            scale = mk_lit(q_div(Q_NEG_ONE, slope.val), ty)
            bound = mk_apps(times, [scale, poly[1][0]])
          if cmp[0] == "="
            fixed = bound
          else
            bounds = slope.val[0] > 0 ? lower : upper
            if !bounds.any?(-> (other) tm_eq(other, bound))
              bounds.push(bound)
      # The greatest inclusive lower endpoint already gives an integer
      # candidate. With no lower bounds, use the least upper endpoint.
      if discrete && !lower.empty?()
        upper = []
      if lower.size + upper.size == 0 && fixed == nil && symbolic.size == 0
        fixed = mk_lit(discrete ? 0 : Q_ZERO, ty)
      facts = []
      known.each -> (th)
        # Root saturation already projected conjunctions and discharged guards.
        if comparison?(th.concl) || dest_unop(th.concl, "¬") != nil
          normalized = []
          normalize_comparisons(th, normalized, true)
          normalized.each -> (bound)
            rel = numeric_disequality?(bound.concl) ? bound.concl.b : bound.concl
            if ty_eq(type_of(rel.a.b), ty)
              begin
                nodes = [128]
                recurrence_ring_cost(rel.a.b, ty.name, nodes)
                recurrence_ring_cost(rel.b, ty.name, nodes)
                auto_add_fact(facts, bound)
              rescue e
                0
          if facts.size > 12
            return nil
      if fixed != nil
        return checked_interval_witness(goal, ex, fixed, facts)
      if ty == TY_NAT_SINGLETON && lower.empty?() && (ex.b.search_ops & TERM_DIVMOD) != 0
        # Zero can satisfy every upper bound without forming a truncated
        # predecessor such as a*k-1. Retain the upper endpoint on a miss.
        begin
          return checked_interval_witness(goal, ex, mk_lit(0, ty), facts)
        rescue e
          0
      if symbolic.size > 0
        return interval_at_endpoint(goal, ex, lower, upper, symbolic, facts)
      interval_extremes(ty, lower, upper, facts, [16], -> (w, bounds) checked_interval_witness(goal, ex, w, bounds))
    rescue e
      nil

  # At an endpoint where every variable-slope inequality has a strict
  # margin, the library gives a positive radius for each. Intersect these
  # neighborhoods with the ordinary bounds before checking the witness.
  -> interval_at_endpoint(goal, ex, lower, upper, symbolic, facts)
    ty = ex.ty
    lemma = auto_loaded_rule("affine_step_radius." + ty.name)
    if lemma == nil
      return nil
    zero = mk_lit(Q_ZERO, ty)
    minus = @k.mk_const("-", ty_funs([ty, ty], ty))
    plus = @k.mk_const("+", ty_funs([ty, ty], ty))
    lt = @k.mk_const("<", ty_funs([ty, ty], ty_bool))
    fuel = [16]
    # Zero is also a useful center for bounds that only constrain the slope.
    candidates = (upper.map -> (b) [b, false]) + (lower.map -> (b) [b, true])
    if candidates.size == 0
      candidates.push([zero, true])
    candidates.each -> (candidate)
      if fuel[0] <= 0
        return nil
      anchor = candidate[0]
      right = candidate[1]
      lows = lower + []
      highs = upper + []
      if lower.size + upper.size == 0
        lows.push(anchor)
      bounds = facts + []
      rules = []
      begin
        symbolic.each -> (entry)
          sides = dest_cmp_rel(tm_instantiate(entry[0], anchor, 0))
          margin = mk_apps(minus, [sides[2], sides[1]])
          positive = interval_body_proof(goal, mk_apps(lt, [zero, margin]), facts)
          slope = right ? mk_apps(minus, [zero, entry[1]]) : entry[1]
          radius = @k.mp(@k.spec(margin, @k.spec(slope, lemma)), positive)
          pos = @k.conj1(radius)
          rules.push(@k.conj2(radius))
          bounds.push(pos)
          if right
            highs.push(mk_apps(plus, [anchor, pos.concl.b]))
          else
            lows.push(mk_apps(minus, [anchor, pos.concl.b]))
        verify = -> (w, known)
          delta = right ? mk_apps(minus, [w, anchor]) : mk_apps(minus, [anchor, w])
          positive = interval_body_proof(goal, mk_apps(lt, [zero, delta]), known)
          justified = known + []
          rules.each -> (rule)
            step = @k.mp(@k.spec(delta, rule), positive)
            within = interval_body_proof(goal, dest_binop(step.concl, "⇒")[0], known)
            justified.push(@k.mp(step, within))
          checked_interval_witness(goal, ex, w, justified)
        return interval_extremes(ty, lows, highs, bounds, fuel, verify)
      rescue e
        0
    nil

  -> interval_extremes(ty, lower, upper, facts, fuel, verify)
    if fuel[0] <= 0
      fail("interval witness: case limit")
    if lower.size > 1 || upper.size > 1
      maximum = lower.size > 1
      bounds = maximum ? lower : upper
      a = bounds[0]
      b = bounds[1]
      rest = arr_sub(bounds, 2, bounds.size - 2)
      order = auto_loaded_rule("le_total." + ty.name)
      if order == nil
        fail("interval witness: total order unavailable")
      total = @k.spec(b, @k.spec(a, order))
      cases = dest_binop(total.concl, "∨")
      branches = []
      [0, 1].each -> (side)
        greater = side == 0 ? b : a
        smaller = side == 0 ? a : b
        lows = maximum ? [greater] + rest : lower
        highs = maximum ? upper : [smaller] + rest
        branches.push(interval_extremes(ty, lows, highs, facts + [@k.assume(cases[side])], fuel, verify))
      return @k.disj_cases(total, branches[0], branches[1])
    plus = @k.mk_const("+", ty_funs([ty, ty], ty))
    if ty == TY_NAT_SINGLETON || ty == TY_INT_SINGLETON
      w = lower.empty?() ? upper[0] : lower[0]
    elsif lower.size == 0
      w = mk_apps(plus, [upper[0], mk_lit(Q_NEG_ONE, ty)])
    elsif upper.size == 0
      w = mk_apps(plus, [lower[0], mk_lit(Q_ONE, ty)])
    else
      divide = @k.mk_const("/", ty_funs([ty, ty], ty))
      w = mk_apps(divide, [mk_apps(plus, [lower[0], upper[0]]), mk_lit([2, 1], ty)])
    fuel[0] -= 1
    verify.call(w, facts)

  -> checked_interval_witness(goal, ex, w, facts)
    body = tm_instantiate(ex.b, w, 0)
    auto_exists_intro(goal.concl, w, interval_body_proof(goal, body, facts))

  # Turn a quotient comparison at the candidate into a product comparison.
  # A symbolic divisor needs a proof of positivity before this is valid.
  -> interval_quotient_proof(goal, facts)
    cmp = dest_cmp_rel(goal.concl)
    if cmp == nil
      return nil
    left = dest_binop(cmp[1], "/")
    quot = left == nil ? dest_binop(cmp[2], "/") : left
    if quot == nil || quot[1].tag == :lit
      return nil
    if left != nil && type_of(left[0]) == TY_NAT_SINGLETON && left[0].tag == :lit && left[0].val == 0
      # Even at k = 0, 0/k ≤ 0 holds over the naturals.
      bound = auto_loaded_rule("div_le_self.nat")
      if bound != nil
        return auto_arithmetic_proof(goal, facts + [@k.spec(left[1], @k.spec(left[0], bound))], [1])
    if cmp[0] == "="
      rule = "div_eq_iff"
      args = [quot[0], left == nil ? cmp[1] : cmp[2], quot[1]]
    elsif left != nil
      rule = cmp[0] == "<" ? "div_lt_iff_lt_mul" : "div_le_iff_lt_succ_mul"
      args = [quot[0], cmp[2], quot[1]]
    else
      rule = cmp[0] == "<" ? "lt_div_iff_succ_mul_le" : "le_div_iff_mul_le"
      args = [cmp[1], quot[0], quot[1]]
    begin
      iff = auto_guarded_arithmetic_rule(rule, args, goal, facts)
      if iff == nil
        return nil
      proof = prove_conjuncts(iff.concl.b, -> (c) linarith_proof(goal.with_concl(c), facts))
      result = @k.eq_mp(@k.sym(iff), proof)
      cmp[0] == "=" && left == nil ? @k.sym(result) : result
    rescue e
      nil

  -> interval_body_proof(goal, body, facts)
    pair = dest_binop(body, "∧")
    if pair != nil
      return @k.conj(interval_body_proof(goal, pair[0], facts), interval_body_proof(goal, pair[1], facts))
    nodes = [128]
    ty = type_of(body.a.b).name
    recurrence_ring_cost(body.a.b, ty, nodes)
    recurrence_ring_cost(body.b, ty, nodes)
    target = Goal.new(goal.fixes, [], body)
    begin
      return linarith_proof(target, facts)
    rescue linear_failure
      if (ty == "nat" || ty == "int") && (body.search_ops & TERM_DIVMOD) != 0
        proof = interval_quotient_proof(target, facts)
        if proof != nil
          return proof
      if ty == "nat" && (body.search_ops & TERM_NAT_SUB) != 0 && facts.size <= 8
        # Shifting or rounding a natural endpoint can introduce truncated
        # subtraction. Let omega prove the side of each split it needs.
        if ["le_total.nat", "sub_add_cancel.nat", "sub_eq_zero.nat"].all?(-> (name) auto_loaded_rule(name) != nil)
          return Prover.new(@session).natural_arithmetic_proof(target, facts)
      if (ty == "nat" || ty == "int") && (body.search_ops & TERM_DIVMOD) != 0
        # Ordering two quotient candidates can require scaling the branch
        # inequality by the positive divisor.
        proof = auto_nonlinear_direct(target, [1, 1], facts)
        if proof != nil
          return proof
      raise linear_failure

  -> witness_components(term)
    pair = dest_binop(term, "∧")
    if pair == nil
      return [term]
    witness_components(pair[0]) + witness_components(pair[1])

  # Infer witnesses from actual evidence for a conjunct mentioning the binder.
  # All obligations for a candidate use that same substitution.
  -> witness_feedback(goal, hints)
    ex = dest_unop(goal.concl, "∃")
    if ex == nil || ex.tag != :lam || dest_binop(ex.b, "∧") == nil || !auto_small_term?(ex.b, [128])
      return nil
    facts = []
    goal.hyps.each -> (h) auto_add_fact(facts, @k.assume(h[1]))
    hints.each -> (th)
      if !th.tags.include?("sorry") && th.hyps.all?(-> (hyp) goal.hyps.any?(-> (h) tm_eq(h[1], hyp)))
        auto_add_fact(facts, th)
    i = 0
    while i < facts.size && i < 64
      th = facts[i]
      if dest_binop(th.concl, "∧") != nil
        auto_add_fact(facts, @k.conj1(th))
        auto_add_fact(facts, @k.conj2(th))
      i += 1
    v = auto_fresh(goal, facts, [], ex.ty)
    leaves = witness_components(ex.b)
    if ex.ty == TY_RAT_SINGLETON || ex.ty == TY_REAL_SINGLETON
      note = interval_gap_feedback(goal, ex, v, leaves, facts, hints)
      if note != nil
        return note
    flexible = {}
    flexible[v.vkey] = true
    seen = {}
    best = nil
    bounds = facts.select -> (th) comparison?(th.concl)
    fuel = [8]
    leaves.each -> (part)
      if occurs_bnd(part, 0)
        pattern = tm_instantiate(part, v, 0)
        i = 0
        while i < facts.size && seen.size < 12
          th = facts[i]
          i += 1
          mt = Matcher.new(flexible, {})
          if mt.m(pattern, th.concl, 0)
            w = mt.tm[v.vkey]
            if w != nil && auto_small_term?(w, [64]) && tm_set_add?(seen, w)
              progress = witness_conditions(leaves, w, facts, bounds, fuel)
              if progress != nil && (best == nil || progress[0] < best[0])
                best = progress
                if best[0] == 1
                  return checked_progress_note(best[1], best[2], tm_show(w))
    best == nil ? nil : checked_progress_note(best[1], best[2], tm_show(best[3]))

  # A weak comparison suggests a repair only if every witness forces the
  # strict comparison and adding the disequality proves the original goal.
  -> interval_gap_feedback(goal, ex, v, leaves, facts, hints)
    if leaves.size > 6 || facts.size > 16
      return nil
    nodes = [512]
    if !facts.all?(-> (th) auto_small_term?(th.concl, nodes))
      return nil
    lower = []
    upper = []
    strict = false
    ty = ex.ty
    le = @k.mk_const("≤", ty_funs([ty, ty], ty_bool))
    nodes = [128]
    begin
      leaves.each -> (part)
        cmp = dest_cmp_rel(part)
        if cmp == nil || !ty_eq(type_of(cmp[1]), ty)
          return nil
        recurrence_ring_cost(cmp[1], ty.name, nodes)
        recurrence_ring_cost(cmp[2], ty.name, nodes)
        strict = strict || cmp[0] == "<"
        if occurs_bnd(part, 0)
          if !occurs_bnd(cmp[1], 0)
            lower.push(cmp[1])
          if !occurs_bnd(cmp[2], 0)
            upper.push(cmp[2])
        elsif cmp[0] == "<"
          # A binder-independent strict side condition can be the only gap.
          lower.push(cmp[1])
          upper.push(cmp[2])
      if !strict
        return nil
      candidates = []
      lower.each -> (a)
        upper.each -> (b) candidates.push(mk_apps(le, [a, b]))
      # The context can supply a more natural spelling after rescaling,
      # e.g. 2*a ≤ 3*b for a < 3*x and 2*x < b.
      facts.each -> (th)
        if dest_binop(th.concl, "≤") != nil && ty_eq(type_of(th.concl.a.b), ty)
          candidates.push(th.concl)
      body = @k.assume(tm_instantiate(ex.b, v, 0))
      seen = {}
      trials = [3]
      candidates.each -> (weak)
        if seen.size >= 10 || trials[0] == 0
          return nil
        sides = dest_binop(weak, "≤")
        if !tm_eq(sides[0], sides[1]) && tm_set_add?(seen, weak)
          note = checked_interval_gap(goal, hints, v, body, weak, trials)
          if note != nil
            return note
    rescue e
      return nil
    nil

  -> checked_interval_gap(goal, hints, v, body, weak, trials)
    sides = dest_binop(weak, "≤")
    lt = @k.mk_const("<", type_of(weak.a.a))
    begin
      required = interval_body_proof(goal, mk_apps(lt, sides), [body])
      if !hyps_has?(required.hyps, body.concl)
        return nil
      necessary = @k.choose(v, @k.assume(goal.concl), required)
      trials[0] -= 1
      bound = feedback_proof(goal.with_concl(weak), hints)
      if bound == nil || bound.tags.include?("sorry")
        return nil
      equal = @k.eq_tm(sides[0], sides[1])
      missing = @k.neg_tm(equal)
      if feedback_proof(goal.with_concl(equal), hints) != nil || feedback_proof(goal.with_concl(missing), hints) != nil
        return nil
      repair = feedback_proof(goal.add_hyp("interval_gap", missing), hints)
      if repair == nil || !hyps_has?(repair.hyps, missing)
        return nil
      checked_progress_note(bound, missing, nil, [necessary, @k.disch(missing, repair)])
    rescue e
      nil

  -> witness_conditions(parts, w, facts, bounds, fuel)
    known = nil
    missing = nil
    count = 0
    supported = false
    seen = {}
    parts.reverse.each -> (part)
      leaf = tm_instantiate(part, w, 0)
      proof = nil
      neg = dest_unop(leaf, "¬")
      if neg == nil
        neg = @k.neg_tm(leaf)
      facts.each -> (th)
        if tm_eq(th.concl, neg)
          return nil
        if proof == nil && tm_eq(th.concl, leaf)
          proof = th
      if proof != nil && occurs_bnd(part, 0)
        supported = true
      if !tm_set_add?(seen, leaf)
        next
      if proof == nil
        if witness_trivial(neg) != nil
          return nil
        proof = witness_trivial(leaf)
      comparison = leaf.tag == :app && leaf.a.op == OP_NOT ? leaf.b : leaf
      if proof == nil && comparison?(comparison)
        if fuel[0] == 0
          return nil
        fuel[0] -= 1
        proof = witness_comparison(comparison, bounds)
        if proof != nil && !tm_eq(proof.concl, leaf)
          return nil
      if proof == nil
        if leaf.op == OP_FALSE
          return nil
        missing = missing == nil ? leaf : @k.bin("∧", leaf, missing)
        count += 1
      else
        known = known == nil ? proof : @k.conj(proof, known)
    if !supported || missing == nil || known.tags.include?("sorry")
      return nil
    [count, known, missing, w]

  -> witness_trivial(term)
    if term.op == OP_TRUE
      return @k.truth
    sides = @k.dest_eq(term)
    if sides != nil && tm_eq(sides[0], sides[1])
      return @k.refl(sides[0])
    nil

  # Return a checked bound or its negation when small linear facts settle it.
  -> witness_comparison(leaf, bounds)
    goal = Goal.new([], [], leaf)
    begin
      cmp = dest_cmp_rel(leaf)
      ty = type_of(cmp[1]).name
      nodes = [64]
      recurrence_ring_cost(cmp[1], ty, nodes)
      recurrence_ring_cost(cmp[2], ty, nodes)
      relevant = auto_relevant_comparisons(goal, bounds)
      if relevant.size > 8
        return nil
      worker = Prover.new(@session)
      begin
        return worker.linarith_proof(goal, relevant)
      rescue e
        return worker.linarith_proof(goal.with_concl(@k.neg_tm(leaf)), relevant)
    rescue e
      nil

  # Computing an open finite sum at a literal bound can construct a large
  # symbolic term. Try unconditional indexed identities before rfl and decide.
  -> auto_literal_sum?(term)
    if term.cl
      return false
    sum = dest_binop(term, "sum_below")
    sum != nil && sum[0].tag == :lit && sum[0].val >= 16

  -> auto_sum_identity(goal)
    rules = auto_default_hints(goal).select -> (rule)
      body = rule.concl
      binder = dest_unop(body, "∀")
      while binder != nil && binder.tag == :lam
        body = binder.b
        binder = dest_unop(body, "∀")
      dest_binop(body, "=") != nil
    auto_hint_proof(goal, rules, [], [12, 0], [])

  # For A ∨ B, a negative rule can exclude a known R under ¬A and
  # ¬B together. Keep both assumptions local to the unresolved case.
  -> auto_exclude_case(goal,arms,hints)
    if goal.hyps.size > 12 || hints.size > 8 || (hints.empty?() && @session.auto_rules.empty?())
      return nil
    a = arms[0]
    b = arms[1]
    local = goal.add_hyp("_left",@k.neg_tm(a)).add_hyp("_right",@k.neg_tm(b))
    budget = [8,1]
    goal.hyps.each -> (h)
      if budget[0] <= 0
        break
      if !cmp_rel?(h[1]) || !auto_small_term?(h[1],[128])
        next
      denial = auto_negative_rule(local.with_concl(@k.neg_tm(h[1])),hints,budget,0)
      if denial != nil
        bot = @k.not_elim(denial,@k.assume(h[1]))
        right = @k.disj2(a,classical_by_contra(b,bot))
        return @k.disj_cases(@k.excluded_middle(a),@k.disj1(@k.assume(a),b),right)
    nil

  # Before introduction hides a predicate behind False, try registered
  # negative lemmas. A proof of ¬P w at a fresh w also rules out ∃ x, P x.
  -> auto_negative_rule(goal, hints, budget, remaining)
    target = goal.concl.b
    q = dest_unop_op(target, OP_EX)
    candidates = hints + auto_registered_hints(goal)
    negative = candidates.select -> (rule)
      p = dest_unop_op(auto_rule_conclusion(rule.concl), OP_NOT)
      p != nil && (q == nil || dest_unop_op(p, OP_EX) != nil || spine_head(p).tag == :var)
    proof = auto_hint_proof(goal, negative, hints, budget, [])
    if proof != nil || q == nil || q.tag != :lam || remaining <= 0 || budget[0] <= 0
      return proof
    w = auto_fresh(goal, hints, [], q.ty)
    body = tm_instantiate(q.b, w, 0)
    sub = Goal.new(goal.fixes + [[w.name, w]], goal.hyps, @k.neg_tm(body))
    denial = auto_negative_rule(sub, hints, budget, remaining - 1)
    if denial == nil
      return nil
    absurd = @k.not_elim(denial, @k.assume(body))
    @k.not_intro(target, @k.choose(w, @k.assume(target), absurd))

  -> fail_with_model(goal, assignment)
    if assignment != nil
      values = goal.fixes.map -> (e) e[0] + " = " + tm_show(assignment[e[1].vkey])
      fail("auto failed\n  checked counterexample: " + values.join(", "))

