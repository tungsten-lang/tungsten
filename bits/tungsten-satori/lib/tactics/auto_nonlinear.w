# Auto quadratic/square/division/field/bound-chain/finite-case solvers.

+ Prover
  # Small quadratic side conditions may need products of signs or squares.
  # Opaque applications remain atoms; large powers never reach normalization.
  -> auto_quadratic_degree(t, budget, atoms = nil)
    budget[0] -= 1
    if budget[0] < 0
      return -1
    if t.tag == :lit
      return 0
    if t.tag == :app && t.a.tag == :const && t.a.op == OP_NEG
      return auto_quadratic_degree(t.b, budget, atoms)
    op = binop_opcode(t)
    # A variable exponent is an opaque atom. Exclude high constant powers
    # before normalization, as their expansion can be enormous.
    if op == OP_POW && t.b.tag == :lit
      if t.b.val < 0 || t.b.val > 2
        return -1
      degree = auto_quadratic_degree(t.a.b, budget, atoms)
      return degree < 0 ? -1 : degree * t.b.val
    if op == OP_DIV && t.b.tag == :lit
      return auto_quadratic_degree(t.a.b, budget, atoms)
    if op != OP_ADD && op != OP_SUB && op != OP_MUL
      if atoms != nil && !atoms.any?(-> (old) tm_eq(old, t))
        atoms.push(t)
      return 1
    left = auto_quadratic_degree(t.a.b, budget, atoms)
    right = auto_quadratic_degree(t.b, budget, atoms)
    if left < 0 || right < 0
      return -1
    op == OP_MUL ? left + right : (left > right ? left : right)

  # Keep the connected arithmetic component of the goal. Quantified hints
  # may also specialize at incidental terms such as partially applied powers.
  # Conjunctive facts can repeat a comparison; count each conclusion once.
  -> auto_relevant_comparisons(goal, comparisons, additional = [], limit = 8)
    atoms = []
    scan = [64]
    ([goal.concl] + additional).each -> (term)
      cmp = dest_cmp_rel(term)
      auto_quadratic_degree(cmp[1], scan, atoms)
      auto_quadratic_degree(cmp[2], scan, atoms)
    candidates = []
    seen = {}
    comparisons.each -> (th)
      if !tm_set_add?(seen, th.concl)
        next
      sides = dest_cmp_rel(th.concl)
      found = []
      scan = [64]
      left = auto_quadratic_degree(sides[1], scan, found)
      right = auto_quadratic_degree(sides[2], scan, found)
      if scan[0] >= 0 && left >= 0 && left <= 2 && right >= 0 && right <= 2
        candidates.push([th, found])
    connected = connected_comparisons(candidates, atoms + [], limit)
    if connected.size <= limit
      return connected
    # Many bounds can touch the same goal variable, e.g. c ≤ xᵢ. When
    # the component is too large, set aside comparisons with an atom
    # occurring nowhere else. Keep bridges such as 0 ≤ t and t ≤ c.
    # Hash collisions only retain more candidates in this heuristic.
    counts = {}
    atoms.each -> (atom) counts[atom.h] = 1
    candidates.each -> (entry)
      entry[1].each -> (atom) counts[atom.h] = (counts[atom.h] || 0) + 1
    reduced = candidates.select -> (entry)
      entry[1].all?(-> (atom) counts[atom.h] > 1)
    if reduced.size == candidates.size
      return connected
    connected_comparisons(reduced, atoms, limit)

  -> connected_comparisons(candidates, atoms, limit)
    out = []
    changed = true
    while changed
      changed = false
      candidates.each -> (entry)
        if !out.include?(entry[0]) && entry[1].any?(-> (atom) atoms.any?(-> (old) tm_eq(old, atom)))
          out.push(entry[0])
          if out.size > limit
            return out
          entry[1].each -> (atom)
            if !atoms.any?(-> (old) tm_eq(old, atom))
              atoms.push(atom)
          changed = true
    out

  # Repeated compound values can form a quadratic problem even when their
  # expanded expressions have higher degree. Prove the stronger statement for
  # fresh variables, then instantiate them and restore the original premises.
  -> auto_compound_occurrences(t, candidate, nodes)
    nodes[0] -= 1
    if nodes[0] < 0
      fail("compound arithmetic: scan limit")
    if tm_eq(t, candidate)
      return 1
    square = dest_binop(t, "^")
    if square != nil && square[1].tag == :lit && square[1].val == 2
      return 2 * auto_compound_occurrences(square[0], candidate, nodes)
    if t.tag == :app
      return auto_compound_occurrences(t.a, candidate, nodes) + auto_compound_occurrences(t.b, candidate, nodes)
    if t.tag == :lam
      return auto_compound_occurrences(t.b, candidate, nodes)
    0

  -> auto_compound_arithmetic(goal, budget, facts)
    if budget.size < 2 || budget[1] <= 0 || !comparison?(goal.concl)
      return nil
    begin
      raw = []
      supplied = facts == nil ? (goal.hyps.map -> (h) @k.assume(h[1])) : facts
      supplied.each -> (th) normalize_comparisons(th, raw)
      ty = type_of(dest_cmp_rel(goal.concl)[1])
      raw = raw.select -> (th) ty_eq(type_of(dest_cmp_rel(th.concl)[1]), ty)
      if raw.size > 16
        return nil
      expressions = [goal.concl] + (raw.map -> (th) th.concl)
      nodes = [512]
      if !expressions.all?(-> (t) auto_small_term?(t, nodes))
        return nil
      terms = []
      expressions.each -> (t) auto_collect_terms(t, terms)
      candidates = []
      scans = [4096]
      terms.each -> (term)
        if candidates.size < 4 && term.tag == :app && ty_eq(type_of(term), ty)
          degree = auto_quadratic_degree(term, [32])
          if degree >= 2 && degree <= 4
            count = 0
            expressions.each -> (t)
              if count < 2
                count += auto_compound_occurrences(t, term, scans)
            if count >= 2
              candidates.push(term)
      if candidates.size == 0
        return nil
      names = {}
      (goal.all_terms + expressions).each -> (t) tm_free_names_into(t, names)
      raw.each -> (th) th.hyps.each -> (h) tm_free_names_into(h, names)
      replacements = []
      abstracted = expressions
      candidates.each -> (term)
        variable = mk_var(fresh_name_from_set("compound", names), ty)
        replacements.push([variable, term])
        abstracted = abstracted.map -> (t) auto_fold_body(t, term, variable)
      assumptions = []
      i = 1
      while i < abstracted.size
        assumptions.push(@k.assume(abstracted[i]))
        i += 1
      probe = goal.with_concl(abstracted[0])
      selected = auto_relevant_comparisons(probe, assumptions)
      if selected.size > 8
        return nil
      nodes = [64]
      ([probe.concl] + (selected.map -> (th) th.concl)).each -> (t)
        cmp = dest_cmp_rel(t)
        [cmp[1], cmp[2]].each -> (side)
          degree = auto_quadratic_degree(side, nodes)
          if degree < 0 || degree > 2
            fail("compound arithmetic: not quadratic")
      if nodes[0] < 0
        return nil
      budget[1] -= 1
      worker = Prover.new(@session)
      proof = @k.inst(worker.quadratic_premise_proof(probe, selected), replacements)
      raw.each -> (th) proof = @d.prove_hyp(th, proof)
      proof
    rescue e
      nil

  # This worker can only consume arithmetic facts. A point satisfying those
  # comparisons rules out a quadratic certificate for this attempt alone.
  # It says nothing about predicates, rules or other branches, so it must
  # never escape into the user-facing counterexample or prune general search.
  -> quadratic_unit_witness?(goal, facts)
    if goal.fixes.empty?() || goal.fixes.size > 6 || (facts == nil ? goal.hyps.size : facts.size) > 10
      return false
    point = {}
    goal.fixes.each -> (entry)
      v = entry[1]
      if numeric_type?(v.ty)
        point[v.vkey] = model_integer(v.ty, 1)
    begin
      fuel = [96, 1, false]
      evaluator = KEval.new(@k)
      if !omega_value?(goal.concl, OP_FALSE, point, fuel, evaluator)
        return false
      comparisons = []
      if facts == nil
        goal.hyps.each -> (h) normalize_comparisons(@k.assume(h[1]), comparisons, true)
      else
        facts.each -> (th) normalize_comparisons(th, comparisons, true)
      comparisons.all?(-> (th) omega_value?(th.concl, OP_TRUE, point, fuel, evaluator))
    rescue _unsupported
      false

  -> auto_nonlinear_premise(goal, budget, facts = nil)
    if budget.size < 2 || budget[1] <= 0 || !comparison?(goal.concl) || quadratic_unit_witness?(goal, facts)
      return nil
    proof = auto_nonlinear_direct(goal, budget, facts)
    if proof == nil
      proof = auto_compound_arithmetic(goal, budget, facts)
    # Keep existing attempts first; use nonzero premises only if they fail.
    proof == nil ? auto_nonlinear_direct(goal, budget, facts, true) : proof

  # Higher-degree terms can cancel against supplied bounds, leaving a sum of
  # squares. Suggest only small square instances, then check a linear
  # certificate; never multiply the higher-degree comparisons together.
  -> auto_square_arithmetic(goal, budget, facts = nil)
    if budget[0] <= 0 || !comparison?(goal.concl)
      return nil
    ty = type_of(dest_cmp_rel(goal.concl)[1])
    if !["int", "rat", "real"].include?(ty.name)
      return nil
    rule = auto_loaded_rule("sq_nonneg." + ty.name)
    if rule == nil
      return nil
    begin
      comparisons = []
      raw = facts == nil ? (goal.hyps.map -> (h) @k.assume(h[1])) : facts
      raw.each -> (th)
        parts = []
        normalize_comparisons(th, parts)
        parts.each -> (part)
          if ty_eq(type_of(dest_cmp_rel(part.concl)[1]), ty)
            auto_add_fact(comparisons, part)
      if comparisons.size > 8
        return nil
      nodes = [256]
      cost = 0
      expressions = [goal.concl] + (comparisons.map -> (th) th.concl)
      if !expressions.all?(-> (term) auto_small_term?(term, nodes))
        return nil
      nodes = [128]
      expressions.each -> (term)
        cmp = dest_cmp_rel(term)
        cost += recurrence_ring_cost(cmp[1], ty.name, nodes) + recurrence_ring_cost(cmp[2], ty.name, nodes)
      if cost > 64
        return nil
      bases = []
      # The goal is inspected only to suggest bases; this assumed theorem is
      # never passed to the arithmetic proof. Each square comes from the lemma.
      nl_cross_square_bases(comparisons + [@k.assume(goal.concl)], ty, bases, {})
      if bases.size == 0
        return nil
      squares = bases.map -> (base) @k.spec(base, rule)
      budget[0] -= 1
      worker = Prover.new(@session)
      worker.linarith_proof(Goal.new(goal.fixes, [], goal.concl), comparisons + squares)
    rescue e
      nil

  # Coefficients only propose the integrand. Rebuild its certificate from
  # monomial integrals, then check both the function and the requested value.
  -> polynomial_integral_certificate(f, a, b, ordered)
    seed = auto_loaded_rule("darboux.const")
    step = auto_loaded_rule("darboux.add_monomial")
    if seed == nil || step == nil
      fail("integral: missing monomial rules")
    x = mk_var(fresh_name("x", [f]), ty_real)
    body = @d.beta_norm_term(mk_app(f, x))
    if !auto_small_term?(body, [512])
      fail("integral: integrand limit")
    begin
      terms = recurrence_atom_coefficients(@k, body, x, x, 16, 256)
    rescue e
      rules = auto_relation_definitions([body])
      if rules.empty?()
        raise e
      body = auto_relation_normalize(body, rules).concl.b
      if !auto_small_term?(body, [512])
        fail("integral: integrand limit")
      terms = recurrence_atom_coefficients(@k, body, x, x, 16, 256)
    cs = terms[1]
    [a, b, cs[0]].each -> (arg) seed = @k.spec(arg, seed)
    cert = @k.mp(seed, ordered)
    zero = mk_lit(Q_ZERO, ty_real)
    i = 1
    while i <= terms[0]
      if !tm_eq(cs[i], zero)
        args = strip_app(cert.concl)[1]
        rule = step
        [a, b, args[0], args[3], cs[i], mk_lit(i, ty_nat)].each -> (arg) rule = @k.spec(arg, rule)
        cert = @d.beta_norm_thm(@k.mp(rule, cert))
      i += 1
    spine = strip_app(cert.concl)
    equal = ring_equality_proof(@k.eq_tm(spine[1][0], f))
    change = @d.ap_term(spine[0], equal)
    [a, b, spine[1][3]].each -> (arg) change = @d.ap_thm(change, arg)
    @k.eq_mp(change, cert)

  -> polynomial_integral_value(left, right)
    recurrence_ring_cost(right, "real", [512], 17)
    folder = Simp.new(@d, [])
    folder.step_limit = 1024
    a = folder.simp_conv(left)
    b = folder.simp_conv(right)
    [a.concl.b, b.concl.b].each -> (t) recurrence_ring_cost(t, "real", [2048], 17)
    begin
      middle = @k.ring_eq(a.concl.b, b.concl.b)
    rescue mismatch
      rules = auto_relation_definitions([b.concl.b])
      if rules.empty?()
        raise mismatch
      b = @k.trans(b, auto_relation_normalize(b.concl.b, rules))
      recurrence_ring_cost(b.concl.b, "real", [512], 17)
      middle = @k.ring_eq(a.concl.b, b.concl.b)
    @k.trans(a, @k.trans(middle, @k.sym(b)))

  -> polynomial_area(f, a, b, value, ordered)
    cert = polynomial_integral_certificate(f, a, b, ordered)
    @k.eq_mp(@d.ap_term(cert.concl.a, polynomial_integral_value(cert.concl.b, value)), cert)

  # Return a checked value for a mean or an oriented integral. Coefficients
  # and endpoints stay symbolic. Only a has_integral goal needs an order fact.
  -> polynomial_integral_call(t)
    if !ty_eq(type_of(t.b), ty_fun(ty_real, ty_real))
      return nil
    alias = proof_head_conv(t, ["quadrature.mean", "darboux.integral"], 4)
    call = alias == nil ? t : alias.concl.b
    f = dest_unop(call, "quadrature.mean")
    if f != nil
      a = mk_lit(Q_NEG_ONE, ty_real)
      b = mk_lit(Q_ONE, ty_real)
      le = @k.mk_const("≤", ty_funs([ty_real, ty_real], ty_bool))
      rule = auto_loaded_rule("quadrature.mean_of_integral")
      if rule == nil
        return nil
      ordered = @d.eqt_elim(@k.compute(mk_apps(le, [a, b])))
      cert = polynomial_integral_certificate(f, a, b, ordered)
      rule = @k.spec(cert.concl.b, @k.spec(f, rule))
      result = @k.mp(rule, fit_concl(cert, rule.concl.a.b))
    elsif head_const?(call, "darboux.integral")
      args = strip_app(call)[1]
      rule = auto_loaded_rule("darboux.integral.orientations")
      if rule == nil
        return nil
      args.each -> (arg) rule = @k.spec(arg, rule)
      a = args[0]
      b = args[1]
      f = args[2]
      le = @k.mk_const("≤", ty_funs([ty_real, ty_real], ty_bool))
      order = mk_apps(le, [a, b])
      forward = polynomial_integral_certificate(f, a, b, @k.assume(order))
      rule = @k.mp(@k.spec(forward.concl.b, rule), @k.disch(order, forward))
      guard = rule.concl.a.b
      reverse_order = guard.a.b
      reverse_value = guard.b.b
      backward = polynomial_area(f, b, a, reverse_value, @k.assume(reverse_order))
      result = @k.mp(rule, @k.disch(reverse_order, backward))
    else
      return nil
    alias == nil ? result : @k.trans(alias, result)

  # Lift evaluated integrals through the surrounding arithmetic by congruence.
  -> polynomial_integral_expr(t, fuel)
    if t.tag != :app || fuel[0] <= 0 || fuel[1] <= 0
      return nil
    fuel[0] -= 1
    if t.a.tag == :app && [OP_ADD, OP_SUB, OP_MUL, OP_DIV, OP_POW].include?(t.a.a.op)
      left = polynomial_integral_expr(t.a.b, fuel)
      right = t.a.a.op == OP_POW ? nil : polynomial_integral_expr(t.b, fuel)
      if left == nil
        return right == nil ? nil : @d.ap_term(t.a, right)
      head = @d.ap_term(t.a.a, left)
      return right == nil ? @d.ap_thm(head, t.b) : @k.mk_comb(head, right)
    if t.a.op == OP_NEG
      inner = polynomial_integral_expr(t.b, fuel)
      return inner == nil ? nil : @d.ap_term(t.a, inner)
    result = polynomial_integral_call(t)
    if result != nil
      fuel[1] -= 1
    result

  -> auto_polynomial_integral(goal, hints)
    begin
      if head_const?(goal.concl, "darboux.has_integral")
        args = strip_app(goal.concl)[1]
        le = @k.mk_const("≤", ty_funs([ty_real, ty_real], ty_bool))
        ordered = linarith_proof(goal.with_concl(mk_apps(le, [args[1], args[2]])), hints)
        return polynomial_area(args[0], args[1], args[2], args[3], ordered)
      sides = @k.dest_eq(goal.concl)
      if sides == nil || type_of(sides[0]) != TY_REAL_SINGLETON || tm_eq(sides[0], sides[1])
        return nil
      fuel = [128, 4]
      left = polynomial_integral_expr(sides[0], fuel)
      right = polynomial_integral_expr(sides[1], fuel)
      if left == nil
        return right == nil ? nil : @k.sym(@k.trans(right, polynomial_integral_value(right.concl.b, sides[0])))
      if right == nil
        return @k.trans(left, polynomial_integral_value(left.concl.b, sides[1]))
      value = polynomial_integral_value(left.concl.b, right.concl.b)
      @k.trans(left, @k.trans(value, @k.sym(right)))
    rescue e
      nil

  # Apply the principal-minor criteria to 2Q, so an odd xy coefficient
  # remains integral. The final arithmetic certificate checks the expansion.
  -> auto_binary_form(goal, hints)
    cmp = dest_cmp_rel(goal.concl)
    if cmp == nil || !["<", "≤"].include?(cmp[0]) || goal.hyps.size + hints.size > 12
      return nil
    ty = type_of(cmp[1])
    if ![TY_INT_SINGLETON, TY_RAT_SINGLETON, TY_REAL_SINGLETON].include?(ty)
      return nil
    strict = cmp[0] == "<"
    first = strict ? "quadratic_form.pos." : "quadratic_form.nonneg_of_pos."
    pivot = auto_loaded_rule(first + ty.name)
    if pivot == nil
      return nil
    begin
      nodes = [256]
      raw = hints + (goal.hyps.map -> (h) @k.assume(h[1]))
      if !raw.all?(-> (th) auto_small_term?(th.concl, nodes))
        return nil
      facts = []
      raw.each -> (th) normalize_comparisons(th, facts)
      if !auto_binary_cost_ok?(facts.map -> (th) th.concl)
        return nil
      form = binary_form_coefficients(@k, cmp)
      if form == nil
        return nil
      times = @k.mk_const("*", ty_funs([ty, ty], ty))
      two = mk_lit(ty == TY_INT_SINGLETON ? 2 : [2, 1], ty)
      a = mk_apps(times, [two, form[0]])
      c = mk_apps(times, [two, form[2]])
      forward = [a, form[1], c, form[3], form[4]]
      reverse = [c, form[1], a, form[4], form[3]]
      trials = [[pivot, forward], [pivot, reverse]]
      if !strict
        semidefinite = auto_loaded_rule("quadratic_form.nonneg." + ty.name)
        if semidefinite != nil
          trials.push([semidefinite, forward])
      trials.each -> (trial)
        proof = binary_form_instance(goal, trial[0], trial[1], facts, hints)
        if proof != nil
          return linarith_proof(Goal.new(goal.fixes, [], goal.concl), [proof])
    rescue e
      0
    nil

  -> binary_form_instance(goal, rule, args, facts, hints)
    begin
      args.each -> (arg) rule = @k.spec(arg, rule)
      guard = dest_binop(rule.concl, "⇒")
      while guard != nil
        if dest_binop(guard[0], "∨") != nil
          # Strict positivity also needs a nonzero vector.
          target = goal.with_concl(auto_rule_conclusion(rule.concl))
          return auto_hint_proof(target, [rule], hints, [2, 1], [goal.concl])
        proof = linarith_proof(Goal.new(goal.fixes, [], guard[0]), facts)
        rule = @k.mp(rule, proof)
        guard = dest_binop(rule.concl, "⇒")
      rule
    rescue e
      nil

  # Specialize a loaded arithmetic lemma only when its sign or nonzero premise
  # follows from the original facts. Keep the proof of that premise.
  -> auto_guarded_arithmetic_rule(name, args, goal, facts)
    rule = auto_loaded_rule(name + "." + type_of(args[0]).name)
    if rule == nil
      return nil
    args.each -> (arg) rule = @k.spec(arg, rule)
    premise = dest_binop(rule.concl, "⇒")
    if premise == nil
      return nil
    guard = facts.find -> (th) tm_eq(th.concl, premise[0])
    if guard == nil
      guard = auto_arithmetic_proof(goal.with_concl(premise[0]), facts, [1])
    guard == nil ? nil : @k.mp(rule, guard)

  # All entries are binary comparisons or quotient applications.
  -> auto_binary_cost_ok?(terms)
    nodes = [160]
    cost = 0
    terms.each -> (term)
      kind = type_of(term.a.b).name
      cost += recurrence_ring_cost(term.a.b, kind, nodes) + recurrence_ring_cost(term.b, kind, nodes)
    cost <= 64

  # A denominator that may vanish has two obligations. Select the matching
  # proved rule only at the root, after the indexed quotient rules.
  -> auto_division_cases(goal, hints)
    sides = dest_cmp_rel(goal.concl)
    if sides == nil || sides[0] == "=" || goal.hyps.size + hints.size > 8
      return nil
    ty = type_of(sides[1])
    if ty != TY_RAT_SINGLETON && ty != TY_REAL_SINGLETON
      return nil
    if dest_binop(sides[1], "/") == nil && dest_binop(sides[2], "/") == nil
      return nil
    facts = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
    nodes = [256]
    if !auto_small_term?(goal.concl, nodes) || !facts.all?(-> (th) auto_small_term?(th.concl, nodes))
      return nil
    comparisons = []
    facts.each -> (th) normalize_comparisons(th, comparisons)
    op = sides[0] == "<" ? "lt" : "le"
    [1, 2].each -> (i)
      q = dest_binop(sides[i], "/")
      if q == nil || q[1].tag == :lit
        next
      name = i == 1 ? "div_" + op : op + "_div"
      rule = auto_loaded_rule(name + "_of_nonneg_den." + ty.name)
      if rule == nil
        next
      begin
        args = i == 1 ? [q[0], sides[2], q[1]] : [sides[1], q[0], q[1]]
        args.each -> (arg) rule = @k.spec(arg, rule)
        while dest_binop(rule.concl, "⇒") != nil
          premise = rule.concl.a.b
          proof = facts.find -> (th) tm_eq(th.concl, premise)
          if proof == nil
            branch = dest_binop(premise, "⇒")
            target = branch == nil ? premise : branch[1]
            local = branch == nil ? comparisons : comparisons + [@k.assume(branch[0])]
            if local.size > 10 || !auto_binary_cost_ok?([target] + (local.map -> (th) th.concl))
              break
            sub = goal.with_concl(target)
            proof = auto_arithmetic_proof(sub, local, [1])
            if proof == nil && branch != nil
              proof = auto_nonlinear_direct(sub, [1, 1], local)
            if proof != nil && branch != nil
              proof = @k.disch(branch[0], proof)
          if proof == nil
            break
          rule = @k.mp(rule, proof)
        if tm_eq(rule.concl, goal.concl)
          return rule
      rescue e
        0
    nil

  # Clear observed field quotients before polynomial arithmetic. The order
  # equivalences require positive denominators; cancellation only needs ≠ 0.
  -> auto_field_arithmetic(goal, hints)
    cmp = dest_cmp_rel(goal.concl)
    if cmp == nil || goal.hyps.size + hints.size > 8
      return nil
    ty = type_of(cmp[1])
    if ty != TY_RAT_SINGLETON && ty != TY_REAL_SINGLETON
      return nil
    if (goal.concl.search_ops & TERM_DIVMOD) == 0 && !goal.hyps.any?(-> (h) (h[1].search_ops & TERM_DIVMOD) != 0) && !hints.any?(-> (th) (th.concl.search_ops & TERM_DIVMOD) != 0)
      return nil
    begin
      raw = hints + (goal.hyps.map -> (h) @k.assume(h[1]))
      nodes = [256]
      if !auto_small_term?(goal.concl, nodes) || !raw.all?(-> (th) auto_small_term?(th.concl, nodes))
        return nil
      facts = []
      raw.each -> (th) normalize_comparisons(th, facts, true)
      if facts.size > 8
        return nil
      facts = facts.select -> (th)
        relation = numeric_disequality?(th.concl) ? th.concl.b : th.concl
        type_of(dest_cmp_rel(relation)[1]) == ty
      comparisons = facts.select -> (th) comparison?(th.concl)
      terms = []
      expressions = [goal.concl] + (comparisons.map -> (th) th.concl)
      expressions.each -> (term)
        if (term.search_ops & TERM_DIVMOD) != 0
          auto_collect_terms(term, terms)
      quotients = terms.select -> (term) dest_binop(term, "/") != nil && type_of(term) == ty && term.b.tag != :lit
      if quotients.size == 0 || quotients.size > 3
        return nil
      # Include the insides of every quotient. Ring normalization treats the
      # whole quotient as an atom until its denominator enters a guard.
      guard_terms = facts.map -> (th) numeric_disequality?(th.concl) ? th.concl.b : th.concl
      if !auto_binary_cost_ok?([goal.concl] + guard_terms + quotients)
        return nil
      enriched = comparisons + []
      quotients.each -> (quot)
        cancel = auto_guarded_arithmetic_rule("mul_div_cancel", [quot.a.b, quot.b], goal, facts)
        if cancel != nil
          auto_add_fact(enriched, cancel)
      comparisons.each -> (th)
        sides = dest_cmp_rel(th.concl)
        op = sides[0] == "=" ? "eq" : (sides[0] == "<" ? "lt" : "le")
        [1, 2].each -> (i)
          q = sides[i]
          if quotients.any?(-> (quot) tm_eq(quot, q))
            args = i == 1 ? [q.a.b, sides[2], q.b] : [sides[1], q.a.b, q.b]
            lemma = i == 1 ? "div_" + op + "_iff" : op + "_div_iff"
            iff = auto_guarded_arithmetic_rule(lemma, args, goal, facts)
            if iff != nil
              auto_add_fact(enriched, @k.eq_mp(iff, th))
      if enriched.size == comparisons.size || enriched.size > 10
        return nil
      if !auto_binary_cost_ok?([goal.concl] + (enriched.map -> (th) th.concl))
        return nil
      linear = auto_arithmetic_proof(goal, enriched, [1])
      if linear != nil
        return linear
      Prover.new(@session).quadratic_premise_proof(goal, enriched)
    rescue e
      nil

  -> auto_nonlinear_direct(goal, budget, facts = nil, split_nonzero = false)
    if budget.size < 2 || budget[1] <= 0 || !comparison?(goal.concl)
      return nil
    comparisons = []
    raw = facts == nil ? (goal.hyps.map -> (h) @k.assume(h[1])) : facts
    raw.each -> (th) normalize_comparisons(th, comparisons)
    ty = type_of(dest_cmp_rel(goal.concl)[1])
    disequalities = []
    if split_nonzero
      raw.each -> (th)
        negative = dest_unop(th.concl, "¬")
        equation = negative == nil ? nil : dest_binop(negative, "=")
        if equation != nil && ty_eq(type_of(equation[0]), ty)
          auto_add_fact(disequalities, th)
      if disequalities.size == 0 || disequalities.size > 2
        return nil
    if facts != nil
      comparisons = comparisons.select -> (th) ty_eq(type_of(dest_cmp_rel(th.concl)[1]), ty)
      # Nonzero premises can expose a contradictory component even when the
      # requested conclusion mentions different variables. Seed its atoms too.
      seeds = disequalities.map -> (th) dest_unop(th.concl, "¬")
      comparisons = auto_relevant_comparisons(goal, comparisons, seeds)
    if comparisons.size + disequalities.size > 8 || disequalities.size > 2
      return nil
    nodes = [64]
    nonlinear = false
    ([goal.concl] + (comparisons.map -> (th) th.concl) + (disequalities.map -> (th) dest_unop(th.concl, "¬"))).each -> (term)
      cmp = dest_cmp_rel(term)
      [cmp[1], cmp[2]].each -> (side)
        degree = auto_quadratic_degree(side, nodes)
        if degree < 0 || degree > 2
          nodes[0] = -1
        if degree == 2
          nonlinear = true
    if nodes[0] < 0 || !nonlinear
      return nil
    budget[1] -= 1
    begin
      # Fresh arithmetic state; only checked comparison proofs enter the solver.
      worker = Prover.new(@session)
      return worker.quadratic_premise_proof(goal, comparisons, disequalities)
    rescue e
      0
    if budget[1] <= 0
      return nil
    products = equality_products(goal, comparisons, nodes)
    if products.size == 0
      return nil
    budget[1] -= 1
    begin
      worker = Prover.new(@session)
      worker.quadratic_premise_proof(goal, comparisons + products, disequalities)
    rescue e
      nil

  # Multiplying an affine equality by a goal factor is ordinary congruence,
  # with no sign assumption. Keep the first arithmetic attempt unchanged;
  # this bounded retry supplies at most four degree-two equality consequences.
  -> equality_products(goal, comparisons, nodes)
    if !comparisons.any?(-> (th) @k.dest_eq(th.concl) != nil)
      return []
    ty = type_of(dest_cmp_rel(goal.concl)[1])
    terms = []
    auto_collect_terms(goal.concl, terms)
    factors = []
    terms.each -> (term)
      product = dest_binop(term, "*")
      if product != nil
        product.each -> (factor)
          if factor.tag != :lit && ty_eq(type_of(factor), ty) && !factors.any?(-> (old) tm_eq(old, factor))
            degree = auto_quadratic_degree(factor, [16])
            if degree == 1
              factors.push(factor)
    equalities = []
    comparisons.each -> (known)
      eq = @k.dest_eq(known.concl)
      if eq != nil && ty_eq(type_of(eq[0]), ty)
        degree_left = auto_quadratic_degree(eq[0], [32])
        degree_right = auto_quadratic_degree(eq[1], [32])
        if degree_left >= 0 && degree_left <= 1 && degree_right >= 0 && degree_right <= 1
          equalities.push(known)
    out = []
    mul = @k.mk_const("*", ty_funs([ty, ty], ty))
    factors.each -> (factor)
      equalities.each -> (known)
        if out.size < 4 && nodes[0] > 0
          eq = @k.dest_eq(known.concl)
          multiplier = mk_app(mul, factor)
          left = mk_app(multiplier, eq[0])
          right = mk_app(multiplier, eq[1])
          left_degree = auto_quadratic_degree(left, nodes)
          right_degree = auto_quadratic_degree(right, nodes)
          if nodes[0] >= 0 && left_degree <= 2 && right_degree <= 2
            product_eq = @k.mk_comb(@k.refl(multiplier), known)
            if !comparisons.any?(-> (th) tm_eq(th.concl, product_eq.concl))
              auto_add_fact(out, product_eq)
    out

  # Squared bounds often hide an order fact needed by a later product bound.
  # Derive at most two such facts, then replace their squared constraints in
  # the final search. Their checked proofs retain every original dependency.
  -> auto_square_bound_chain(goal, hints, budget)
    if !comparison?(goal.concl) || budget[1] < 2
      return nil
    ty = type_of(dest_cmp_rel(goal.concl)[1])
    raw = []
    goal.hyps.each -> (h) normalize_comparisons(@k.assume(h[1]), raw)
    hints.each -> (hint) normalize_comparisons(hint, raw)
    facts = []
    raw.each -> (th)
      if ty_eq(type_of(dest_cmp_rel(th.concl)[1]), ty)
        auto_add_fact(facts, th)
    if facts.size > 8
      return nil
    nodes = [64]
    ([goal.concl] + facts.map -> (th) th.concl).each -> (term)
      cmp = dest_cmp_rel(term)
      [cmp[1], cmp[2]].each -> (side)
        degree = auto_quadratic_degree(side, nodes)
        if degree < 0 || degree > 2
          nodes[0] = -1
    if nodes[0] < 0
      return nil
    bases = []
    seen = {}
    facts.each -> (th) nl_square_bases(th.concl, ty, bases, seen)
    if bases.size < 2 || bases.size > 4
      return nil
    if budget.size < 3
      budget.push(16)
    inferred = []
    eliminated = []
    power = @k.mk_const("^", ty_funs([ty, TY_NAT_SINGLETON], ty))
    bases.each -> (left)
      bases.each -> (right)
        if !tm_eq(left, right) && budget[1] > 1 && budget[2] > 0 && inferred.size < 2
          relations = dest_cmp_rel(goal.concl)[0] == "<" ? ["<", "≤"] : ["≤"]
          bound = nil
          relations.each -> (relation)
            if bound == nil && budget[1] > 1 && budget[2] > 0
              rel = @k.mk_const(relation, ty_funs([ty, ty], TY_BOOL_SINGLETON))
              square_left = mk_apps(power, [left, mk_lit(2, TY_NAT_SINGLETON)])
              square_right = mk_apps(power, [right, mk_lit(2, TY_NAT_SINGLETON)])
              squared = mk_apps(rel, [square_left, square_right])
              budget[2] -= 1
              ordered_squares = auto_arithmetic_proof(goal.with_concl(squared), facts, [1])
              if ordered_squares != nil
                conclusion = mk_apps(rel, [left, right])
                if !facts.any?(-> (th) tm_eq(th.concl, conclusion))
                  bound = auto_nonlinear_premise(goal.with_concl(conclusion), budget, facts)
          if bound != nil
            inferred.push(bound)
            eliminated.push(left)
            eliminated.push(right)
    if inferred.size == 0
      return nil
    remaining = inferred + []
    facts.each -> (th)
      used = []
      nl_square_bases(th.concl, ty, used, {})
      if !used.any?(-> (base) eliminated.any?(-> (old) tm_eq(old, base)))
        auto_add_fact(remaining, th)
    result = auto_arithmetic_proof(goal, remaining, [1])
    if result != nil
      return result
    auto_nonlinear_premise(goal, budget, remaining)

  -> quadratic_premise_proof(goal, comparisons, disequalities = [])
    @nl_mode = true
    linarith_proof(Goal.new(goal.fixes, [], goal.concl), comparisons + disequalities)

  # Small affine natural-number goals may contain truncated subtraction.
  # Use omega's checked case split, with the same shared auto budget.
  -> auto_natural_arithmetic(goal, budget)
    cmp = dest_cmp_rel(goal.concl)
    if cmp == nil || !ty_eq(type_of(cmp[1]), ty_nat) || budget[0] <= 0
      return nil
    if (goal.concl.search_ops & TERM_NAT_SUB) == 0 && !goal.hyps.any?(-> (h) (h[1].search_ops & TERM_NAT_SUB) != 0)
      return nil
    ["le_total.nat", "sub_add_cancel.nat", "sub_eq_zero.nat"].each -> (name)
      if auto_loaded_rule(name) == nil
        return nil
    comparisons = [goal.concl]
    goal.hyps.each -> (h)
      if comparison?(h[1])
        comparisons.push(h[1])
    if comparisons.size > 9
      return nil
    nodes = [64]
    comparisons.each -> (term)
      sides = dest_cmp_rel(term)
      [sides[1], sides[2]].each -> (side)
        degree = auto_quadratic_degree(side, nodes)
        if degree < 0 || degree > 1
          nodes[0] = -1
    if nodes[0] < 0
      return nil
    budget[0] -= 1
    begin
      worker = Prover.new(@session)
      worker.natural_arithmetic_proof(goal)
    rescue e
      nil

  -> natural_arithmetic_proof(goal, extra = [])
    @omega_mode = true
    linarith_proof(goal, extra)

  # A power step can sit inside a larger ring identity. Try its algebra
  # first, then justify the exact change of exponent over the naturals.
  -> auto_power_step(goal, hints)
    if (goal.concl.search_ops & TERM_POWER) == 0 || !auto_small_term?(goal.concl, [128])
      return nil
    terms = []
    auto_collect_terms(goal.concl, terms)
    powers = terms.select -> (t) t.tag == :app && t.a.tag == :app && t.a.a.op == OP_POW && t.b.tag != :lit
    if powers.size < 2 || powers.size > 4 || goal.hyps.size + hints.size > 12
      return nil
    bounds = []
    raw = []
    goal.hyps.each -> (h) normalize_comparisons(@k.assume(h[1]), raw, true)
    hints.each -> (hint) normalize_comparisons(hint, raw, true)
    raw.each -> (th)
      rel = numeric_disequality?(th.concl) ? th.concl.b : th.concl
      if type_of(rel.a.b) == TY_NAT_SINGLETON
        nodes = [64]
        degrees = [rel.a.b, rel.b].map -> (side) auto_quadratic_degree(side, nodes)
        if degrees.all?(-> (d) d >= 0 && d <= 1)
          auto_add_fact(bounds, th)
    if bounds.size > 8
      return nil
    powers.each -> (high)
      rule = auto_loaded_rule("pow_succ." + type_of(high).name)
      if rule != nil
        powers.each -> (low)
          if !tm_eq(low, high) && tm_eq(low.a, high.a)
            proof = power_step_pair(goal, high, low, rule, bounds, hints)
            if proof != nil
              return proof
    nil

  -> power_step_pair(goal, high, low, rule, bounds, hints)
    begin
      step = @k.spec(low.b, @k.spec(low.a.b, rule))
      successor_power = @k.dest_eq(step.concl)[0]
      index = @k.eq_tm(high.b, successor_power.b)
      rewrite = @k.trans(@d.ap_term(high.a, @k.assume(index)), step)
      bridge = power_rewrite_identity(goal.concl, [rewrite])
      index_goal = goal.with_concl(index)
      ascending = power_index_proof(index_goal, bounds, hints)
      if ascending != nil
        return @d.prove_hyp(ascending, bridge)
      # At zero the predecessor saturates. The entire original equation
      # must hold there, for example because a weight vanishes.
      zero = @k.eq_tm(high.b, mk_lit(0, ty_nat))
      base = power_zero_case(goal, @k.assume(zero), bounds)
      nonzero = @k.neg_tm(zero)
      ascending = power_index_proof(index_goal.add_hyp("_nonzero", nonzero), bounds + [@k.assume(nonzero)], hints)
      if ascending != nil
        return @k.disj_cases(@k.excluded_middle(zero), base, @d.prove_hyp(ascending, bridge))
    rescue e
      return nil
    nil

  -> power_zero_case(goal, zero, bounds)
    equations = [zero]
    exponent = zero.concl.a.b
    if exponent.tag != :var
      # An exponent such as m+n can vanish only when both summands do.
      # Only substitute variables whose zero value arithmetic actually proves.
      variables = tm_frees(exponent)
      if variables.size <= 3
        variables.each -> (v)
          if v.ty == TY_NAT_SINGLETON
            claim = @k.eq_tm(v, zero.concl.b)
            th = power_index_proof(goal.with_concl(claim), bounds + [zero], [])
            if th != nil
              equations.push(th)
    power_rewrite_identity(goal.concl, equations)

  -> power_rewrite_identity(conclusion, equations)
    conv = @k.refl(conclusion)
    equations.each -> (eq)
      rewrite = replace_conv_opt(conv.concl.b, eq.concl.a.b, eq)
      if rewrite != nil
        conv = @k.trans(conv, rewrite)
    sides = @k.dest_eq(conv.concl.b)
    sides.each -> (side) recurrence_ring_cost(side, type_of(side).name, [128])
    folder = Simp.new(@d, [])
    folder.step_limit = 256
    conv = @k.trans(conv, folder.simp_conv(conv.concl.b))
    @k.eq_mp(@k.sym(conv), auto_relation_result(conv.concl.b, [1]))

  -> power_index_proof(goal, bounds, hints)
    sides = @k.dest_eq(goal.concl)
    if tm_eq(sides[0], sides[1])
      return @k.refl(sides[0])
    reversed = @k.eq_tm(sides[1], sides[0])
    bounds.each -> (th)
      if tm_eq(th.concl, goal.concl)
        return th
      if tm_eq(th.concl, reversed)
        return @k.sym(th)
    nodes = [64]
    if !sides.all?(-> (side) [0, 1].include?(auto_quadratic_degree(side, nodes)))
      return nil
    begin
      proof = Prover.new(@session).natural_arithmetic_proof(Goal.new(goal.fixes, [], goal.concl), bounds)
      if proof.tags.all?(-> (tag) tag == "oracle:arith" || tag == "oracle:ring" || bounds.any?(-> (th) th.tags.include?(tag)))
        return proof
    rescue e
      0
    rules = hints + auto_local_hints(goal)
    auto_hint_proof(goal, rules, hints, [4, 1], [])

  # A fact at every index proves a guarded fact at the same index.
  # The guard is introduced by discharge, never assumed in the result.
  -> auto_weaken_pointwise(fact, target)
    q = dest_unop_op(target, OP_ALL)
    f = dest_unop_op(fact.concl, OP_ALL)
    if q == nil || q.tag != :lam || binop_opcode(q.b) != OP_IMP ||
        f == nil || f.tag != :lam || !ty_eq(q.ty, f.ty) || !tm_eq(q.b.b, f.b)
      return nil
    v = mk_var(fresh_name("i", fact.hyps + [target]), q.ty)
    @k.gen(v, @k.disch(tm_instantiate(q.b.a.b, v, 0), @k.spec(v, fact)))

  # In a comparison involving a particular term a n, specialize
  # monotonicity there. This gives a tail bound with a fixed endpoint,
  # so a registered order rule can match the other sequence and cutoff.
  -> auto_limit_order(goal, hints)
    order = binop_opcode(goal.concl) == OP_LE
    if (!order && dest_binop(goal.concl, "tends_to") == nil) || goal.hyps.size + hints.size > 24
      return nil
    name = order ? "tends_to.le_of_eventual_le" : "tends_to.squeeze_eventually"
    rule = @session.auto_rules[name]
    if rule == nil || @session.theorems[name] != rule
      return nil
    if !goal.hyps.any?(-> (h) dest_binop(h[1], "tends_to") != nil)
      return nil
    term = goal.concl.a.b
    facts = hints
    bound = false
    goal.hyps.each -> (hyp)
      p = hyp[1]
      if dest_unop_op(p, OP_ALL) != nil
        bound = true
      elsif order && term.tag == :app && type_of(term.b) == TY_NAT_SINGLETON &&
          dest_unop(p, "monotone_seq") != nil && tm_eq(p.b, term.a)
        conv = proof_head_conv(p, ["∀"], 1)
        if conv != nil
          th = @k.eq_mp(conv, @k.assume(p))
          if th.concl.b.tag == :lam && th.concl.b.ty == TY_NAT_SINGLETON
            facts = facts + [@k.spec(term.b, th)]
            bound = true
    if !bound
      return nil
    worker = Prover.new(@session, application_conversions)
    worker.registered_search = true
    worker.auto_hint_proof(goal, [rule], facts, [12, 2], [])

  # Registered rules, premise selection and failure diagnostics can try the
  # same application. Reuse only the instantiation for the identical goal
  # and theorem. Each search still discharges its own premises with its fuel.
  -> auto_application(goal, hint, hints)
    if !hints.empty?()
      return instantiate_to(goal, hint, [], goal.concl, true, hints, true)
    cache = application_conversions.applications
    slot = (goal.concl.h ^ hint.concl.h) & 63
    entry = cache[slot]
    if entry != nil && entry[0] == goal && entry[1] == hint
      if entry[2] == nil
        fail("auto: rule did not match")
      return entry[2]
    begin
      applied = instantiate_to(goal, hint, [], goal.concl, true, hints, true)
    rescue mismatch
      cache[slot] = [goal, hint, nil]
      raise mismatch
    cache[slot] = [goal, hint, applied]
    applied

  # Candidate premises are solved in detached
  # proof states; a failed candidate cannot refine or solve the caller's goal.
  -> auto_hint_proof(goal, candidates, hints, budget, seen, pending = nil)
    if budget[0] <= 0
      return nil
    seen.each -> (previous)
      if tm_eq(previous, goal.concl)
        return nil
    # A quantified guard can introduce a fresh i on every application of the
    # same rule, recreating the same pointwise goal under a different name.
    # Abstract just the binders introduced by this premise. Outer variables
    # stay fixed, and the other rules and direct tactics remain available.
    pointwise = nil
    if @auto_rule_path.size > 0
      first = @auto_rule_path.last[2]
      i = goal.fixes.size - 1
      if i >= first
        pointwise = goal.concl
        while i >= first
          pointwise = mk_lam(goal.fixes[i][1], pointwise)
          i -= 1
    # Sibling rules share this exact context, hints, ancestor goals and a
    # decreasing budget. Avoid repeating a failed guard search. A fresh
    # binder can change the rule path, so leave those searches independent.
    misses = nil
    candidates.each -> (hint)
      repeated = false
      if pointwise != nil
        repeated = @auto_rule_path.any? -> (entry)
          entry[1] != nil && tm_eq(entry[0], hint.concl) && tm_eq(entry[1], pointwise)
      if !repeated && budget[0] > 0
        budget[0] -= 1
        begin
          if pending != nil
            pending.push([hint, nil])
          applied = auto_application(goal, hint, hints)
          if pending != nil
            pending.last[1] = applied
          result = applied[0]
          applied[1].each -> (premise)
            normalized = @d.beta_norm_term(premise)
            if tm_eq(normalized, goal.concl) || seen.any?(-> (previous) tm_eq(previous, normalized))
              fail("auto: cyclic rule premise")
            if misses != nil && misses[normalized.h] != nil && misses[normalized.h].any?(-> (old) tm_eq(old, normalized))
              fail("auto: repeated open premise")
            sub = Prover.new(@session, application_conversions)
            sub.registered_search = @registered_search
            sub.auto_rule_path = @auto_rule_path + [[hint.concl, pointwise, goal.fixes.size]]
            ref = GoalRef.new(goal.with_concl(normalized), nil, 0)
            sub.goals = [ref]
            begin
              sub.tac_auto(ref, 3, hints, budget, seen + [goal.concl])
            rescue open_guard
              if pointwise == nil && (normalized.search_ops & TERM_LAMBDA) == 0 && candidates.size > 1
                if misses == nil
                  misses = {}
                if misses[normalized.h] == nil
                  misses[normalized.h] = []
                misses[normalized.h].push(normalized)
              raise open_guard
            if ref.thm == nil || sub.goals.size != 0
              fail("auto: a lemma premise remains open")
            proof = sub.fit(ref, ref.thm)
            # Matching x*x against x² may add a ring conversion to a premise.
            # Reuse the rule's arithmetic oracle if its certificate suffices.
            if proof.tags.include?("oracle:ring") && !result.tags.include?("oracle:ring") && result.tags.include?("oracle:arith") && comparison?(normalized)
              facts = goal.hyps.map -> (h) @k.assume(h[1])
              direct = auto_arithmetic_proof(ref.goal, facts, [1])
              if direct != nil && direct.tags.all?(-> (tag) result.tags.include?(tag))
                proof = direct
            result = @d.prove_hyp(fit_concl(proof, premise), result)
          return fit_concl(result, goal.concl)
        rescue e
          0
    nil

  # A local bound can expose the missing monotonicity step: from c <= b^n,
  # prove b^n <= x^n, then combine the two checked comparisons. Endpoints come
  # from existing facts; strictness, hypotheses and named tags are retained.
  -> auto_bound_chain(goal, hints, budget, seen)
    target = dest_cmp_rel(goal.concl)
    if target == nil || !["≤", "<"].include?(target[0]) || !numeric_type?(type_of(target[1])) || budget[0] <= 0 || seen.size >= 6
      return nil
    if seen.any?(-> (previous) tm_eq(previous, goal.concl))
      return nil
    facts = []
    goal.hyps.each -> (h) normalize_comparisons(@k.assume(h[1]), facts)
    hints.each -> (hint) normalize_comparisons(hint, facts)
    attempted = []
    bridges = [16]
    # Keep exact endpoint chains first. A second pass permits checked affine
    # bridges such as c < c+1 or c-1 < c, without inventing new terms.
    [false, true].each -> (affine)
      facts.each -> (known)
        bound = dest_cmp_rel(known.concl)
        if ["≤", "<"].include?(bound[0]) && ty_eq(type_of(bound[1]), type_of(target[1]))
          [false, true].each -> (upper)
            endpoint = upper ? bound[2] : bound[1]
            outer = upper ? target[2] : target[1]
            exact = tm_eq(endpoint, outer)
            if exact != affine && attempted.size < 4 && budget[0] > 0
              ends = upper ? [target[1], bound[1]] : [bound[2], target[2]]
              relation = target[0] == "<" && bound[0] == "≤" ? "<" : "≤"
              supporting = [known]
              viable = exact
              if affine && bridges[0] > 0
                bridge_ends = upper ? [endpoint, outer] : [outer, endpoint]
                bridge_term = mk_apps(@k.mk_const(relation, ty_funs([type_of(outer), type_of(outer)], ty_bool)), bridge_ends)
                bridge = auto_arithmetic_proof(goal.with_concl(bridge_term), facts, bridges)
                if bridge == nil && relation == "<" && bridges[0] > 0
                  bridge_term = mk_apps(@k.mk_const("≤", ty_funs([type_of(outer), type_of(outer)], ty_bool)), bridge_ends)
                  bridge = auto_arithmetic_proof(goal.with_concl(bridge_term), facts, bridges)
                elsif bridge != nil
                  relation = "≤"
                if bridge != nil
                  supporting.push(bridge)
                  viable = true
              premise = mk_apps(@k.mk_const(relation, ty_funs([type_of(target[1]), type_of(target[1])], ty_bool)), ends)
              if viable && !tm_eq(premise, goal.concl) && !seen.any?(-> (old) tm_eq(old, premise)) && !attempted.any?(-> (old) tm_eq(old, premise))
                attempted.push(premise)
                budget[0] -= 1
                begin
                  sub = Prover.new(@session)
                  sub.registered_search = @registered_search
                  ref = GoalRef.new(goal.with_concl(premise), nil, 0)
                  sub.goals = [ref]
                  sub.tac_auto(ref, 3, hints, budget, seen + [goal.concl])
                  if ref.thm != nil && sub.goals.size == 0
                    supporting.push(sub.fit(ref, ref.thm))
                    result = auto_arithmetic_proof(goal, supporting, [1])
                    if result != nil
                      return result
                rescue e
                  0
    auto_normalized_bound_chain(goal, hints, budget, seen, facts, attempted)

  # Cancel offsets or scalar factors only through a checked arithmetic proof.
  # Seek a bound on an existing application whose head fits the other endpoint;
  # do not enumerate arbitrary term pairs or invent algebraic expressions.
  -> auto_normalized_bound_chain(goal, hints, budget, seen, facts, attempted)
    if budget.size < 3
      budget.push(16)
    if budget[0] <= 0 || budget[2] <= 0 || attempted.size >= 4 || facts.size > 16
      return nil
    target = dest_cmp_rel(goal.concl)
    terms = []
    facts.each -> (known) auto_collect_terms(known.concl, terms)
    [false, true].each -> (upper)
      other = upper ? target[1] : target[2]
      heads = auto_operand_heads(other)
      terms.each -> (pivot)
        if pivot.tag == :app && ty_eq(type_of(pivot), type_of(other)) && !tm_eq(pivot, other) && auto_operand_heads(pivot).any?(-> (head) heads.include?(head)) && budget[0] > 0 && budget[2] > 0 && attempted.size < 4
          ends = upper ? [target[1], pivot] : [pivot, target[2]]
          bound_ends = upper ? [pivot, target[2]] : [target[1], pivot]
          relation = target[0]
          bound = nil
          [relation, "≤"].uniq().each -> (bound_relation)
            if bound == nil && budget[2] > 0
              budget[2] -= 1
              conclusion = mk_apps(@k.mk_const(bound_relation, ty_funs([type_of(other), type_of(other)], ty_bool)), bound_ends)
              bound = auto_arithmetic_proof(goal.with_concl(conclusion), facts, [1])
              if bound == nil
                bound = auto_nonlinear_premise(goal.with_concl(conclusion), budget, facts)
              if bound != nil
                relation = target[0] == "<" && bound_relation == "≤" ? "<" : "≤"
          if bound != nil
            premise = mk_apps(@k.mk_const(relation, ty_funs([type_of(other), type_of(other)], ty_bool)), ends)
            if !tm_eq(premise, goal.concl) && !seen.any?(-> (old) tm_eq(old, premise)) && !attempted.any?(-> (old) tm_eq(old, premise))
              attempted.push(premise)
              budget[0] -= 1
              begin
                sub = Prover.new(@session)
                sub.registered_search = @registered_search
                ref = GoalRef.new(goal.with_concl(premise), nil, 0)
                sub.goals = [ref]
                sub.tac_auto(ref, 3, hints, budget, seen + [goal.concl])
                if ref.thm != nil && sub.goals.size == 0
                  result = auto_arithmetic_proof(goal, [bound, sub.fit(ref, ref.thm)], [1])
                  if result != nil
                    return result
              rescue e
                0
    nil

  # Preserve supplied algebraic interfaces while exposing recursive equations.
  # Their left-hand sides must survive until the corresponding rule can apply.
  -> auto_relation_hint_premise(goal, hints)
    facts = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
    rules = []
    protected = []
    nodes = [4096]
    facts.each -> (fact)
      if auto_small_term?(fact.concl, [512])
        auto_relation_parts(fact, [8]).each -> (part)
          if rules.size < 32
            rule = make_rule(@d, part, "algebraic interface")
            rules.push(rule)
            if dest_unop(part.concl, "∀") != nil
              auto_relation_heads(rule.lhs, protected, nodes)
    definitions = auto_relation_definitions(goal.all_terms + (hints.map -> (hint) hint.concl))
    visible = definitions.select -> (rule) !protected.include?(rule.head_name)
    simplifier = Simp.new(@d, rules + visible)
    simplifier.hyp_rules = facts
    simplifier.step_limit = 512
    conversion = simplifier.simp_conv(goal.concl, 0)
    conclusion = dest_binop(conversion.concl, "=")[1]
    if tm_eq(conclusion, goal.concl) || !auto_small_term?(conclusion, [1024])
      fail("algebraic interface: no bounded rewrite")
    proof = auto_recurrence_premise(goal.with_concl(conclusion), hints, true, true)
    @k.eq_mp(@k.sym(conversion), proof)

  # A list step may distinguish its finite head. Open the existing induction
  # premise, then check all constructor cases without starting another induction.
  -> auto_list_identity_premise(goal, hints, budget)
    worker = Prover.new(@session)
    root = GoalRef.new(goal, nil, 0)
    worker.goals = [root]
    ref = worker.tac_intro(root, [], true)
    proof = worker.auto_finite_cases(ref.goal, hints, budget)
    if proof == nil
      proof = worker.auto_relation_hint_premise(ref.goal, hints)
    worker.close(ref, worker.fit(ref, proof))
    worker.fit(root, root.thm)

  -> auto_finite_leaf(goal, hints, budget)
    worker = Prover.new(@session)
    ref = GoalRef.new(goal, nil, 0)
    worker.goals = [ref]
    begin
      worker.tac_decide(ref)
      return worker.fit(ref, ref.thm)
    rescue e
      0
    if auto_relation_shape?(goal.concl, [4])
      begin
        return auto_recurrence_premise(goal, hints, true, true)
      rescue e
        0
    begin
      return auto_list_bound_premise(goal, hints, budget)
    rescue e
      0
    auto_relation_hint_premise(goal, hints)

  # Existing cases reconstruction supplies every branch; no constructor is
  # sampled or assumed. The selected types have at most four nullary cases.
  -> auto_finite_split(goal, hints, budget, variables, at)
    if at == variables.size
      if budget[0] <= 0
        fail("finite cases: branch budget exhausted")
      budget[0] -= 1
      return auto_finite_leaf(goal, hints, budget)
    worker = Prover.new(@session)
    root = GoalRef.new(goal, nil, 0)
    worker.goals = [root]
    worker.tac_induction_impl(root, [Tok.new(:id, variables[at][0], 0, 0)], [], false)
    branches = worker.goals + []
    branches.each -> (branch)
      proof = auto_finite_split(branch.goal, hints, budget, variables, at + 1)
      worker.close(branch, proof)
    if root.thm == nil || worker.goals.size != 0
      fail("finite cases: open constructor case")
    worker.fit(root, root.thm)

  # At most two finite variables and sixteen complete branches. Prefer
  # variables in the conclusion; inspect hypotheses when it has none.
  -> auto_finite_cases(goal, hints, budget)
    if budget[0] <= 0 || goal.hyps.size > 12 || hints.size > 8 || !auto_small_term?(goal.concl, [256])
      return nil
    variables = []
    cases = 1
    [false, true].each -> (in_hyps)
      if variables.size == 0
        goal.fixes.each -> (fix)
          info = @k.inductive_of_type(fix[1].ty)
          relevant = in_hyps ? goal.hyps.any?(-> (h) tm_free_in?(fix[1], h[1])) : tm_free_in?(fix[1], goal.concl)
          if variables.size < 2 && relevant && info != nil && info.ctors.size > 0 && info.ctors.size <= 4 && info.ctors.all?(-> (ctor) ctor[1].size == 0)
            variables.push(fix)
            cases *= info.ctors.size
    if variables.size == 0 || cases > budget[0]
      return nil
    # Keep a failed case trial from exhausting unrelated hint/rule search.
    # Its own branch and logical work still share the existing bounded fuel.
    trial = [budget[0], budget[1]]
    budget[0] -= 1
    begin
      auto_finite_split(goal, hints, trial, variables, 0)
    rescue e
      nil

