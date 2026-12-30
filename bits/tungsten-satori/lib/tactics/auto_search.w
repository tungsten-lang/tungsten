# Main tac_auto loop, evidence recording, specialize, funext, and calc.

+ Prover
  -> tac_auto(g, depth, hints, budget, seen, diagnostic = false, root = false)
    if depth <= 0
      fail("auto: depth exhausted")
    th = find_assumption(g.goal)
    if th != nil
      return close(g, th)
    target = g.goal.concl
    if seen.empty?() && g.goal.hyps.size + hints.size <= 12 &&
        (binop_opcode(target) == OP_EQ || dest_unop_op(target,OP_EX) != nil) &&
        g.goal.hyps.any?(-> (h) predicate_principle?(h[1]))
      begin
        th = InvariantPredicate.new(self).prove(g.goal,hints)
        if th != nil
          return close(g,fit(g,th))
      rescue unsupported_predicate
        0
    if seen.empty?() && binop_opcode(target) == OP_EQ && (target.a.b.tag == :app || target.b.tag == :app) &&
        g.goal.hyps.size+hints.size <= 12 && (g.goal.hyps.any?(-> (h) dest_unop_op(h[1],OP_ALL) != nil) || !hints.empty?()) &&
        auto_small_term?(target,[192])
      begin
        th = MapTransport.new(self).prove(g.goal,hints)
        if th != nil
          return close(g,fit(g,th))
      rescue unsupported_map
        0
      if numeric_type?(type_of(target.b))
        begin
          identities = IdentityClosure.new(self,type_of(target.b))
          th = identities.prove(g.goal,hints,root)
          if th != nil
            return close(g,fit(g,th))
        rescue unsupported_identity
          0
        if identities != nil && identities.refuted
          fail("auto failed")
    if seen.empty?() && binop_opcode(target) == OP_LE && dest_binop(target.b, "sum_list") != nil
      th = ListPredicates.new(self).sum_bound(g.goal, hints)
      if th != nil
        return close(g, fit(g, th))
    if seen.empty?() && binop_opcode(target) == OP_EQ && !numeric_type?(type_of(target.b)) &&
        g.goal.hyps.size + hints.size <= 12 && auto_small_term?(target, [128])
      g.goal.hyps.each -> (h)
        valid = h[1]
        if valid.tag == :app && valid.a.tag == :const && valid.a.name.ends_with?(".Valid")
          th = AlgebraLaws.new(self).solve(g.goal, valid, hints)
          if th != nil
            return close(g, fit(g, th))
    if seen.empty?() && (target.search_ops & TERM_FINITE_SUM) == 0 && (dest_unop_op(target, OP_ALL) != nil ||
        (binop_opcode(target) == OP_EQ && !numeric_type?(type_of(target.b))) ||
        (cmp_rel?(target) && type_of(target.b) == TY_NAT_SINGLETON))
      # Preserve a quantified accumulator in the induction hypothesis.
      induction = StructuralInduction.new(self)
      th = induction.prove(g.goal, hints)
      if th != nil
        return close(g, fit(g, th))
      if root && hints.empty?()
        fail_with_model(g.goal, induction.counterexample(g.goal))
    if seen.empty?() && (target.search_ops & TERM_FINITE_SUM) != 0 && spine_head(target).op == OP_NONE
      if target.tag == :app && target.a.tag == :var && dest_binop(target.b, "sum_list") != nil
        closed = FiniteReindex.new(self).list_closure(g.goal, hints)
        if closed != nil
          return close(g, fit(g, closed))
      th = auto_sum_induction(g.goal, hints)
      if th != nil
        return close(g, fit(g, th))
    if seen.empty?() && (dest_unop(target, "converges") != nil || dest_unop(target, "summable") != nil)
      th = TailSearch.new(self).convergence(g.goal, hints)
      if th != nil
        return close(g, fit(g, th))
    if seen.empty?() && dest_binop(target, "tends_to") != nil
      th = AnalyticSearch.new(self).indexed_limit(g.goal, hints)
      if th != nil
        return close(g, fit(g, th))
      th = TailSearch.new(self).limit(g.goal, hints)
      if th != nil
        return close(g, fit(g, th))
    if root && hints.empty?()
      if target.tag == :app && target.a.tag == :var && target.b.tag == :app && type_of(target.a).cod == ty_bool
        fail_with_model(g.goal, ListPredicates.new(self).fold_model(g.goal))
      limit = dest_binop(target, "tends_to") != nil && (target.a.b.tag == :var ||
        (dest_unop(target.a.b, "partial_sum") != nil && target.a.b.b.tag == :var))
      sums = binop_opcode(target) == OP_EQ && dest_binop(target.a.b, "sum_below") != nil &&
        dest_binop(target.b, "sum_below") != nil && numeric_type?(type_of(target.b))
      if limit || sums
        fail_with_model(g.goal, SequenceModels.new(self).counterexample(g.goal, limit))
    if seen.empty?() && !@session.auto_rules.empty?() && target.tag == :app && !g.goal.hyps.empty?()
      th = auto_limit_order(g.goal, hints)
      if th != nil
        return close(g, fit(g, th))
    if seen.empty?() && ranking_goal?(target) && @session.theorems["relation.terminating_of_rank"] != nil
      th = RankingSearch.new(self).prove(g.goal, hints)
      if th != nil
        return close(g, th)
    if seen.empty?() && target.tag == :app && target.a.tag == :app && (target.a.a.tag != :const || target.a.a.op == OP_NONE)
      th = RelationPaths.new(self).prove(g.goal, hints)
      if th != nil
        return close(g, fit(g, th))
    if seen.empty?() && target.tag == :app && target.b.tag == :lit && spine_head(target).op == OP_NONE &&
        !@session.auto_rules.empty?() && !g.goal.hyps.empty?()
      th = AutoComposition.new(self, g.goal, hints).numeric_result
      if th != nil
        return close(g, fit(g, th))
    if seen.empty?() && predicate_goal?(g.goal, hints)
      predicates = PredicateLogic.new(self)
      th = predicates.prove(g.goal, hints, root)
      if th != nil
        return close(g, fit(g, th))
      if predicates.refutation != nil
        fail("auto failed\n" + predicates.refutation)
    if dest_binop(g.goal.concl, "all") != nil
      th = auto_list_evidence(g.goal, hints)
      if th != nil
        return close(g, th)
    if seen.empty?() && (list_predicate_call?(target) ||
        (g.goal.hyps.any?(-> (h) dest_binop(h[1], "mem") != nil) &&
          (g.goal.hyps.any?(-> (h) list_predicate_call?(h[1])) || hints.any?(-> (h) list_predicate_call?(h.concl)))))
      th = ListPredicates.new(self).prove(g.goal, hints)
      if th != nil
        return close(g, fit(g, th))
    if seen.empty?() && @session.theorems["darboux.add_monomial"] != nil
      integral = auto_polynomial_integral(g.goal, hints)
      if integral != nil
        return close(g, fit(g, integral))
    sides = @k.dest_eq(g.goal.concl)
    if sides != nil && !tm_eq(sides[0], sides[1])
      if seen.empty?() && sides[0].tag == :app && ty_eq(type_of(sides[0]), ty_real)
        reindex = FiniteReindex.new(self)
        summed = reindex.defined_sum(g.goal, hints)
        if summed != nil
          return close(g, fit(g, summed))
        if root && hints.empty?() && reindex.expanded_goal != nil
          fail_with_model(g.goal, SequenceModels.new(self).coefficients(reindex.expanded_goal))
        if !g.goal.hyps.empty?() && ((target.search_ops & TERM_POWER) != 0 || @k.defs["rlim"] != nil)
          transformed = AnalyticSearch.new(self).prove(g.goal, hints)
          if transformed != nil
            return close(g, fit(g, transformed))
      if seen.empty?() && (g.goal.concl.search_ops & TERM_FINITE_SUM) != 0
        if dest_binop(sides[0], "sum_below") != nil && dest_binop(sides[1], "sum_below") != nil &&
            !tm_eq(sides[0].a.b, sides[1].a.b) && g.goal.hyps.size + hints.size <= 12
          summed = TailSearch.new(self).equal_sums(sides[0], sides[1], hyp_thms(g.goal) + hints)
          if summed != nil
            return close(g, fit(g, summed))
        summed = auto_sum_ring(sides[0], sides[1], g.goal, hints)
        if summed != nil
          return close(g, summed)
        summed = FiniteReindex.new(self).prove(g.goal, hints)
        if summed != nil
          return close(g, fit(g, summed))
      if auto_literal_sum?(sides[0]) || auto_literal_sum?(sides[1])
        identity = auto_sum_identity(g.goal)
        if identity != nil
          return close(g, fit(g, identity))
      record = @session.elab.record_layout(type_of(sides[0]))
      if record != nil
        th = record_evidence(g.goal, sides, record, hints)
        if th != nil
          return close(g, th)
    if dest_unop(g.goal.concl, "∀") != nil && g.goal.hyps.size + hints.size <= 12
      facts = hints.select(-> (th) dest_unop(th.concl, "∀") != nil)
      g.goal.hyps.each -> (h)
        if dest_unop(h[1], "∀") != nil
          facts.push(@k.assume(h[1]))
      if !facts.empty?()
        facts.each -> (fact)
          weakened = auto_weaken_pointwise(fact, g.goal.concl)
          if weakened != nil
            return close(g, weakened)
          path = pointwise_conjunct_path(fact.concl, g.goal.concl, [32])
          if path != nil
            return close(g, prove_pointwise_conjunct(fact, path, 0))
        th = auto_pointwise_comparison(g.goal, facts)
        if th != nil
          return close(g, fit(g, th))
    if (g.goal.concl.search_ops & TERM_LAMBDA) != 0
      sides = @k.dest_eq(g.goal.concl)
      if sides != nil && auto_small_term?(g.goal.concl, [384])
        th = ring_congruence(sides[0], sides[1], [128], false)
        if th != nil
          return close(g, th)
    # Test the complete context before trying to instantiate a quantified
    # rule. Selecting a subset here could drop the premise excluding a tie.
    refuted = nil
    if seen.empty?() && comparison?(g.goal.concl) && model_has_quantifier?(g.goal, hints)
      # For a bounded function rule, one interpretation can refute the
      # goal before saturation. Remember a miss to avoid a second grid.
      if g.goal.fixes.any?(-> (entry) entry[1].ty.fun?)
        refuted = auto_numeric_counterexample(g.goal, hints)
      context = (g.goal.hyps.map -> (h) @k.assume(h[1])) + hints
      if refuted || auto_arithmetic_counterexample(g.goal, context, diagnostic)
        proof = auto_interval_cases(g.goal, hints)
        if proof != nil
          return close(g, fit(g, proof))
        fail("auto failed")
    # Discharge registered guards already in scope before enumerating their
    # quantified instances. A miss leaves the ordinary search fuel intact.
    if seen.size == 0 && @session.auto_rules.size > 0 && g.goal.hyps.any?(-> (h) dest_unop(h[1], "∀") != nil)
      th = auto_registered_arithmetic(g.goal, hints, [2, 0], seen, true)
      if th != nil
        return close(g, fit(g, th))
    th = square_certificate(g.goal, hints)
    if th != nil
      return close(g, th)
    th = auto_polynomial_sign(g.goal, hints)
    if th != nil
      return close(g, th)
    # A rule guard can already be a sum of squares after normalization.
    # Try a linear certificate from the guard's own squares before using
    # the shared nonlinear search budget on its surrounding hypotheses.
    if !seen.empty?() && (g.goal.concl.search_ops & (TERM_POWER | TERM_SQUARE_PRODUCT)) != 0
      th = auto_square_arithmetic(g.goal, budget, [])
      if th != nil
        return close(g, th)
    th = auto_forward(g.goal)
    if th != nil
      return close(g, th)
    c = g.goal.concl
    binder = dest_unop(c, "∃")
    if seen.size == 0 && binder != nil && binder.tag == :lam && auto_small_term?(binder.b, [192])
      if c.cl && numeric_type?(binder.ty) && dest_unop_op(binder.b,OP_EX) != nil
        begin
          th = AffineWitness.new(self).prove(c,binder)
          if th != nil
            return close(g,th)
        rescue unsupported_system
          0
      begin
        th = PolynomialSign.new(self).existential(g.goal, binder)
        if th != nil
          return close(g, th)
      rescue unsupported_polynomial
        0
    # Introducing a negation loses the predicate head that selects negative
    # lemmas. Try matching those conclusions before changing the goal to False.
    if c.tag == :app && c.a.op == OP_NOT && seen.empty?() && (!hints.empty?() || !@session.auto_rules.empty?())
      proof = auto_negative_rule(g.goal, hints, [8, 1], 4)
      if proof != nil
        return close(g, fit(g, proof))
    if intro_able?(c)
      ng = tac_intro(g, [], true)
      return tac_auto(ng, depth, hints, budget, seen)
    if seen.size == 0
      relation = auto_list_relation(g.goal, hints, budget)
      if relation != nil
        return close(g, fit(g, relation))
      invariant = auto_fold_invariant(g.goal, hints, budget)
      if invariant != nil
        return close(g, fit(g, invariant))
      finite = auto_finite_cases(g.goal, hints, budget)
      if finite != nil
        return close(g, fit(g, finite))
      # Normalize a supplied arithmetic formula once before splitting its
      # conclusions, so the branches share the original nonlinear fuel.
      if hints.size > 0
        trial = [budget[0], budget[1]]
        rewritten = auto_defined_arithmetic(g.goal, hints, trial, true)
        if rewritten != nil
          budget[0] = trial[0]
          budget[1] = trial[1]
          return close(g, fit(g, rewritten))
        # A failed bounded normalization trial must not starve the ordinary
        # proof path, which may need the original spelling of a supplied fact.
        if trial[0] < budget[0]
          budget[0] -= 1
    pq = dest_binop(c, "∧")
    if pq != nil || (dest_binop(c, "=") != nil && type_of(dest_binop(c, "=")[0]).name == "bool")
      if pq == nil && seen.empty?()
        th = auto_abs_cases(g.goal, hints)
        if th != nil
          return close(g, fit(g, th))
      refs = tac_constructor(g)
      refs.each -> (r)
        # Each conjunct is a disjoint subtree of the stated goal. Reserve
        # search depth for choices; an equivalence still costs a level.
        tac_auto(r, pq != nil ? depth : depth - 1, hints, budget, seen)
      return 0
    attempts = [:rfl, :decide, :simp, :linarith, :contradiction]
    attempts.each -> (a)
      begin
        case a
        when :rfl
          return tac_rfl(g)
        when :decide
          return tac_decide(g)
        when :simp
          saved = @goals
          r = tac_simp(g, [], true)
          if @goals.size < saved.size
            return r
          if r.size == 1 && r[0] != g && comparison?(r[0].goal.concl)
            begin
              return close(r[0], linarith_proof(r[0].goal, hints))
            rescue e
              0
          @goals = saved
        when :linarith
          # A diagnostic often tests a tie that does not hold. Sample it
          # after user simp rules, before paying for both linear proofs.
          # Ordinary equalities keep the cheaper proof-first order.
          if refuted == nil && ((diagnostic && sides != nil) || (seen.empty?() && binop_opcode(c) == OP_OR))
            refuted = auto_numeric_counterexample(g.goal, hints)
          elsif seen.empty?() && power_counterexample?(g.goal, hints)
            refuted = true
          if !refuted
            return tac_linarith(g, [], false)
        when :contradiction
          return tac_contradiction(g)
      rescue e
        0
    if seen.empty?() && (refuted == nil ? auto_numeric_counterexample(g.goal, hints) : refuted)
      # Preserve the open-case diagnostic for a bounded variable.
      proof = auto_interval_cases(g.goal, hints)
      if proof != nil
        return close(g, fit(g, proof))
      fail("auto failed")
    if seen.empty?() && comparison?(g.goal.concl) && g.goal.hyps.any?(-> (h) binop_opcode(h[1]) == OP_OR)
      begin
        return close(g, Prover.new(@session).omega_proof(g.goal, hints))
      rescue _open
        0
    if seen.empty?() && comparison?(c) && type_of(c.b) == TY_NAT_SINGLETON &&
        g.goal.hyps.size+hints.size <= 8 && (!g.goal.hyps.empty?() || !hints.empty?())
      begin
        discrete = NaturalProducts.new(self).prove(g.goal,hints)
        if discrete != nil
          return close(g,discrete)
      rescue unsupported_product
        0
    alternatives = dest_binop(g.goal.concl, "∨")
    if alternatives != nil
      cases = auto_polynomial_cases(g.goal, alternatives, hints)
      if cases != nil
        return close(g, fit(g, cases))
      if seen.empty?()
        cases = auto_exclude_case(g.goal,alternatives,hints)
        if cases != nil
          return close(g,cases)
    equality = @k.dest_eq(g.goal.concl)
    if equality != nil
      polynomial = auto_polynomial_equation(g.goal, equality, hints)
      if polynomial != nil
        return close(g, polynomial)
    if equality != nil && equality[0].tag == :app && equality[1].tag == :app && tm_eq(strip_app(equality[0])[0], strip_app(equality[1])[0])
      congruent = auto_argument_equal(equality[0], equality[1], (g.goal.hyps.map -> (h) @k.assume(h[1])) + hints, 16, [8])
      if congruent != nil
        return close(g, fit(g, congruent))
    arithmetic = auto_arithmetic_forward(g.goal, [], seen.size > 0 ? budget : nil)
    if arithmetic != nil
      return close(g, fit(g, arithmetic))
    # In arithmetic side conditions, use supplied facts before chasing another
    # backwards rule (which may restate the parent bound through an alias).
    hint_arithmetic = seen.size > 0 && hints.size > 0 && comparison?(g.goal.concl)
    if hint_arithmetic
      arithmetic = auto_arithmetic_forward(g.goal, hints, budget)
      if arithmetic != nil
        return close(g, fit(g, arithmetic))
    natural = auto_natural_arithmetic(g.goal, budget)
    if natural != nil
      return close(g, fit(g, natural))
    hinted = auto_hint_proof(g.goal, hints + auto_local_hints(g.goal) + auto_default_hints(g.goal), hints, budget, seen)
    if hinted != nil
      return close(g, fit(g, hinted))
    if seen.size == 0 && (g.goal.concl.search_ops & TERM_DIVMOD) != 0
      divided = auto_division_cases(g.goal, hints)
      if divided != nil
        return close(g, fit(g, divided))
    if hints.size > 0
      forwarded = comparison?(g.goal.concl) ? nil : auto_forward(g.goal, hints)
      if forwarded != nil
        return close(g, fit(g, forwarded))
      if !hint_arithmetic
        arithmetic = auto_arithmetic_forward(g.goal, hints, seen.size > 0 ? budget : nil)
        if arithmetic != nil
          return close(g, fit(g, arithmetic))
    # Keep direct small product/sign arguments terse as well as rule premises.
    # This uses the same four-attempt nonlinear budget and degree/node limits.
    nonlinear_facts = nil
    if hints.size > 0
      nonlinear_facts = (g.goal.hyps.map -> (h) @k.assume(h[1])) + hints
    nonlinear = auto_nonlinear_premise(g.goal, budget, nonlinear_facts)
    if nonlinear != nil
      return close(g, fit(g, nonlinear))
    squared = auto_square_bound_chain(g.goal, hints, budget)
    if squared != nil
      return close(g, fit(g, squared))
    chained = auto_bound_chain(g.goal, hints, budget, seen)
    if chained != nil
      return close(g, fit(g, chained))
    pq = dest_binop(c, "∨")
    if pq != nil
      trial = [budget[0], budget[1]]
      cases = auto_arithmetic_disjunction(g.goal, depth, hints, trial, seen)
      if cases != nil
        budget[0] = trial[0]
        budget[1] = trial[1]
        return close(g, fit(g, cases))
      if trial[0] < budget[0]
        budget[0] -= 1
      alternatives_goals = @goals
      begin
        refs = tac_left_right(g, true)
        tac_auto(refs[0], depth - 1, hints, budget, seen)
        return 0
      rescue e
        @goals = alternatives_goals
      begin
        refs = tac_left_right(g, false)
        tac_auto(refs[0], depth - 1, hints, budget, seen)
        return 0
      rescue e
        @goals = alternatives_goals
    if seen.size == 0
      arithmetic = cast_arithmetic_proof(g.goal, hints)
      if arithmetic == nil
        arithmetic = auto_subterm_arithmetic(g.goal, hints)
      if arithmetic == nil
        arithmetic = auto_sum_arithmetic(g.goal, hints)
      if arithmetic == nil
        arithmetic = auto_field_arithmetic(g.goal, hints)
      if arithmetic != nil
        return close(g, fit(g, arithmetic))
      # Try a proved equality rule in the other orientation once at the root.
      # Share the existing fuel and remember both goals when solving premises.
      equality = @k.dest_eq(g.goal.concl)
      if equality != nil && type_of(equality[0]).name != "bool"
        power = auto_power_step(g.goal, hints)
        if power != nil
          return close(g, fit(g, power))
        reversed = g.goal.with_concl(@k.eq_tm(equality[1], equality[0]))
        candidates = hints + auto_local_hints(reversed) + auto_default_hints(reversed)
        proof = auto_hint_proof(reversed, candidates, hints, budget, seen + [g.goal.concl])
        if proof != nil
          return close(g, fit(g, @k.sym(proof)))
      aliased = auto_sum_alias_proof(g.goal, hints, budget)
      if aliased != nil
        return close(g, fit(g, aliased))
      polynomial = auto_polynomial_recurrence(g.goal, hints, budget)
      if polynomial != nil
        return close(g, fit(g, polynomial))
      geometric = auto_geometric_equality(g.goal, hints, budget)
      if geometric != nil
        return close(g, fit(g, geometric))
      identity = auto_recurrence_identity(g.goal, hints, budget)
      if identity != nil
        return close(g, fit(g, identity))
      family = auto_recurrence_family(g.goal, hints, budget)
      if family != nil
        return close(g, fit(g, family))
      list_identity = auto_recurrence_identity(g.goal, hints, budget, "list")
      if list_identity != nil
        return close(g, fit(g, list_identity))
      list_bound = auto_list_bound(g.goal, hints, budget)
      if list_bound != nil
        return close(g, fit(g, list_bound))
      defined = auto_defined_arithmetic(g.goal, hints, budget)
      if defined != nil
        return close(g, fit(g, defined))
      # Keep all established paths first: an unsuccessful square trial must
      # not spend the nonlinear fuel needed by induction or rule premises.
      # These are linear certificates with proved squares, not nonlinear
      # product searches. Give the final fallback two shared attempts of its own.
      square_budget = [2]
      squared = auto_square_arithmetic(g.goal, square_budget)
      if squared != nil
        return close(g, fit(g, squared))
      supplied = hints + []
      g.goal.hyps.each -> (hyp)
        if dest_unop(hyp[1], "∀") != nil
          auto_add_fact(supplied, @k.assume(hyp[1]))
      if supplied.size > 0 && supplied.size <= 8
        arithmetic = auto_arithmetic_forward(g.goal, supplied, square_budget, true)
        if arithmetic != nil
          return close(g, fit(g, arithmetic))
    if @registered_search
      proof = auto_hint_proof(g.goal, auto_registered_hints(g.goal), hints, budget, seen)
      if proof == nil
        proof = auto_registered_arithmetic(g.goal, hints, budget, seen)
      if proof != nil
        return close(g, fit(g, proof))
    elsif seen.size == 0 && @session.auto_rules.size > 0
      # A separate late search leaves all established paths and their fuel
      # intact. Rule premises share these bounds and the ordinary cycle checks.
      worker = Prover.new(@session, application_conversions)
      worker.registered_search = true
      registered_budget = [24, 4]
      proof = worker.auto_hint_proof(g.goal, worker.auto_registered_hints(g.goal), hints, registered_budget, [])
      if proof == nil
        proof = worker.auto_registered_arithmetic(g.goal, hints, registered_budget)
      if proof != nil
        return close(g, fit(g, proof))
    if seen.size == 0
      proof = auto_abs_cases(g.goal, hints)
      if proof != nil
        return close(g, fit(g, proof))
      # Keep finite sum congruence and its established dependencies first.
      if sides != nil && ((numeric_type?(type_of(target.b)) && type_of(target.b) != TY_NAT_SINGLETON) ||
          (target.search_ops & TERM_FINITE_SUM) != 0)
        proof = StructuralInduction.new(self).prove(g.goal, hints)
        if proof != nil
          return close(g, proof)
      proof = auto_quantified_bound(g.goal, hints)
      if proof != nil
        return close(g, fit(g, proof))
      proof = auto_binary_form(g.goal, hints)
      if proof != nil
        return close(g, fit(g, proof))
      proof = auto_interval_cases(g.goal, hints)
      if proof != nil
        return close(g, fit(g, proof))
      proof = @session.exact_premise(g.goal.concl)
      if proof != nil
        return close(g, proof)
      pending = []
      proof = auto_hint_proof(g.goal, @session.selected_premises(g.goal), hints, [16, 2], [], pending)
      if proof != nil
        return close(g, fit(g, proof))
      proof = auto_predicate_transfer(g.goal, hints)
      if proof != nil
        return close(g, fit(g, proof))
      proof = AutoComposition.new(self, g.goal, hints).prove(pending)
      if proof != nil
        return close(g, fit(g, proof))
    fail("auto failed")

  -> tac_specialize(g, args)
    goal = g.goal
    e = parse_expr_toks(args)
    sp = @session.elab.ast_spine(e)
    hn = sp[0].s
    th = proof_ast(goal, e, nil)
    old = goal.hyp(hn)
    ng = goal.without_hyp(hn).add_hyp(hn, th.concl)
    refine(g, [ng], ->(ts) @d.prove_hyp(th, ts[0]))

  -> tac_symm(g)
    goal = g.goal
    e = dest_binop(goal.concl, "=")
    if e == nil
      fail("symm: not an equation")
    ng = goal.with_concl(@k.eq_tm(e[1], e[0]))
    refine(g, [ng], ->(ts) @k.sym(ts[0]))

  # Prove that rebuilding a record from its fields gives back the record.
  # Constructor computation closes the single case of structural induction.
  -> record_eta(ty, ctor, projections, types)
    v = mk_var("record", ty)
    rebuilt = mk_apps(ctor, projections.map -> (p) mk_app(p, v))
    predicate = mk_lam(v, @k.eq_tm(rebuilt, v))
    induction = @k.inst_type(@k.axiom(ty.name + "_induct"), types)
    step = @d.beta_norm_thm(@k.spec(predicate, induction))
    args = []
    projections.each_with_index -> (p, i) args.push(mk_var("field" + i.to_s, type_of(p).cod))
    value = mk_apps(ctor, args)
    base = @session.eq_by_compute(mk_apps(ctor, projections.map -> (p) mk_app(p, value)), value)
    @k.mp(step, @d.gen_all(args, base))

  # One subgoal per field in declaration order, and its kernel justification.
  -> record_equation(sides, record)
    ty = type_of(sides[0])
    info = @k.inductives[ty.name]
    types = {}
    info.params.each_with_index -> (param, i) types[param] = ty.args[i]
    ctor = @k.mk_const(record[0], ty_subst(@k.const_type(record[0]), types))
    projections = record[1].map -> (name) @k.mk_const(name, ty_subst(@k.const_type(name), types))
    spines = sides.map -> (term) strip_app(term)
    values = spines.map_with_index -> (spine, i)
      if tm_eq(spine[0], ctor)
        spine[1]
      else
        projections.map -> (p) mk_app(p, sides[i])
    fields = projections.map_with_index -> (p, i) @k.eq_tm(values[0][i], values[1][i])
    just = -> (ts)
      middle = @k.refl(ctor)
      ts.each -> (th) middle = @k.mk_comb(middle, th)
      if !tm_eq(spines[0][0], ctor) || !tm_eq(spines[1][0], ctor)
        eta = record_eta(ty, ctor, projections, types)
        if !tm_eq(spines[0][0], ctor)
          middle = @k.trans(@k.sym(@k.spec(sides[0], eta)), middle)
        if !tm_eq(spines[1][0], ctor)
          middle = @k.trans(middle, @k.spec(sides[1], eta))
      middle
    return [fields, just]

  # The equality graph is shared across nested records. A diagnostic can
  # assume one missing leaf, discharged in the resulting conditional proof.
  -> record_evidence(goal, sides, record, hints, report = false)
    begin
      facts = hints + (goal.hyps.map -> (h) @k.assume(h[1]))
      gap = report ? [nil, nil] : nil
      proof = record_field_proof(sides, record, facts, auto_equality_graph(facts), [32], gap)
      if !report || proof == nil
        return proof
      if gap[0] == nil || gap[1] == nil || facts.any?(-> (fact) tm_eq(fact.concl, @k.neg_tm(gap[1])))
        return nil
      conditional = @k.disch(gap[1], proof)
      checked_progress_note(gap[0], gap[1], nil, [conditional])
    rescue unsupported_layout
      nil

  -> record_field_proof(sides, record, facts, graph, fuel, gap)
    if fuel[0] <= 0
      return nil
    fuel[0] -= 1
    parts = record_equation(sides, record)
    proofs = []
    parts[0].each -> (field)
      ab = @k.dest_eq(field)
      proof = auto_equal(ab[0], ab[1], facts, 3, graph)
      if proof != nil
        if gap != nil && gap[0] == nil && !tm_eq(ab[0], ab[1])
          gap[0] = proof
      else
        nested = @session.elab.record_layout(type_of(ab[0]))
        if nested != nil
          proof = record_field_proof(ab, nested, facts, graph, fuel, gap)
        elsif gap != nil && (gap[1] == nil || tm_eq(gap[1], field))
          gap[1] = field
          proof = @k.assume(field)
        if proof == nil
          return nil
      proofs.push(proof)
    parts[1].call(proofs)

  -> tac_funext(g, args)
    goal = g.goal
    e = dest_binop(goal.concl, "=")
    if e == nil || !type_of(e[0]).fun?
      fail("funext: goal is not an equation of functions")
    nm = "x"
    if args.size > 0
      nm = args[0].text
    ft = type_of(e[0])
    v = mk_var(fresh_name(nm, goal.all_terms), ft.dom)
    lhs = e[0]
    rhs = e[1]
    ng = Goal.new(goal.fixes + [[nm, v]], goal.hyps, @k.eq_tm(@d.beta_norm_term(mk_app(lhs, v)), @d.beta_norm_term(mk_app(rhs, v))))
    refine(g, [ng], ->(ts) funext_proof(lhs, rhs, v, ts[0]))

  -> funext_proof(lhs, rhs, v, pointwise)
    at_v = fit_concl(pointwise, @k.eq_tm(mk_app(lhs, v), mk_app(rhs, v)))
    lifted = @k.abs_rule(v, at_v)
    @k.trans(@k.sym(eta_side(lhs, v)), @k.trans(lifted, eta_side(rhs, v)))

  # ⊢ (λv. f v) = f
  -> eta_side(f, v)
    lam = mk_lam(v, mk_app(f, v))
    @k.eta(lam)

  -> tac_revert(g, args)
    goal = g.goal
    hn = args[0].text
    p = goal.hyp(hn)
    if p == nil
      fail("revert: no hypothesis " + hn)
    ng = goal.without_hyp(hn).with_concl(@k.bin("⇒", p, goal.concl))
    refine(g, [ng], ->(ts) @k.mp(ts[0], @k.assume(p)))

  # calc a = b := proof \n _ = c := proof ...
  -> tac_calc(g, args, block)
    goal = g.goal
    steps = []
    if args.size > 0
      steps.push(args)
    block.each -> (b)
      steps.push(b.toks)
    acc = nil
    prev_rhs = nil
    steps.each -> (st)
      k = find_top(st, ":=", 0)
      if k < 0
        fail("calc: each step needs ':= proof'")
      rel_toks = arr_sub(st, 0, k)
      if rel_toks[0].text == "_" && prev_rhs != nil
        rel_toks = arr_sub(rel_toks, 1, rel_toks.size - 1)
        e = parse_expr_toks([Tok.new(:id, "_calc_prev_", 0, 0)] + rel_toks)
        rel = calc_elab(goal, e, prev_rhs)
      else
        rel = elab_term(goal, rel_toks, ty_bool)
      ptoks = arr_sub(st, k + 1, st.size - k - 1)
      th = nil
      if ptoks.size > 0 && ptoks[0].text == "by"
        th = run_subproof(goal, rel, by_nodes(arr_sub(ptoks, 1, ptoks.size - 1), [], 0))
      else
        th = fit_concl(proof_expr(goal, ptoks, rel), rel)
      if acc == nil
        acc = th
      else
        acc = calc_trans(acc, th)
      prev_rhs = calc_rhs(rel)
    close(g, fit(g, acc))

  -> calc_elab(goal, e, prev)
    fx = goal.fixes + [["_calc_prev_", prev]]
    @session.elab.elab_in(e, fx, ty_bool)

  -> calc_rhs(rel)
    ["=", "<", "≤"].each -> (r)
      d = dest_binop(rel, r)
      if d != nil
        return d[1]
    fail("calc: steps must be =, < or ≤")

  -> calc_rel(t)
    ["=", "<", "≤"].each -> (r)
      d = dest_binop(t, r)
      if d != nil
        return [r, d]
    nil

  -> calc_trans(a, b)
    ra = calc_rel(a.concl)
    rb = calc_rel(b.concl)
    if ra[0] == "="
      # rewrite left side of b
      eq = @k.sym(a)
      head = strip_app(b.concl)[0]
      cong = @k.mk_comb(@d.ap_term(head, eq), @k.refl(rb[1][1]))
      return @k.eq_mp(cong, b)
    if rb[0] == "="
      head = strip_app(a.concl)[0]
      cong = @k.mk_comb(@k.refl(mk_app(head, ra[1][0])), b)
      return @k.eq_mp(cong, a)
    ty = type_of(ra[1][0])
    nm = "le_trans"
    if ra[0] == "<" && rb[0] == "<"
      nm = "lt_trans"
    elsif ra[0] == "<"
      nm = "lt_of_lt_of_le"
    elsif rb[0] == "<"
      nm = "lt_of_le_of_lt"
    l = @session.lemma_at(nm, ty)
    if l == nil
      fail("calc: missing lemma " + nm)
    l = @k.spec(rb[1][1], @k.spec(ra[1][1], @k.spec(ra[1][0], l)))
    @k.mp(@k.mp(l, a), b)

