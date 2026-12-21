# Extract the relation and the fixed start of a reachability goal.
# The terminal witness must be the endpoint, never part of the start.
-> ranking_reach(t)
  if is_const?(t.a, "set.finite")
    return dest_binop(t.b, "reachable")
  if t.a.tag == :app
    if is_const?(t.a.a, "relation.confluent_at")
      return [t.a.b, t.b]
    if t.a.a.tag == :app && is_const?(t.a.a.a, "relation.joinable")
      return [t.a.a.b, t.a.b]
  if t.a.op != OP_EX || t.b.tag != :lam || binop_opcode(t.b.b) != OP_AND
    return nil
  path = t.b.b.a.b
  if binop_opcode(path) == OP_AND
    path = path.a.b
  ranking_endpoint(path)

-> ranking_endpoint(path)
  if path.tag != :app || path.b.tag != :bnd || path.b.idx != 0 || !tm_closed_bound?(path.a)
    return nil
  dest_binop(path.a, "reachable")

# Finite search for a decreasing natural-valued expression. Discovery
# only suggests terms. Each edge must prove the actual ranking inequality
# in the kernel, including every alternative of a disjunctive transition.
-> ranking_goal?(t)
  if t.tag != :app
    return false
  if is_const?(t.a, "relation.terminating") || is_const?(t.a, "relation.finitely_branching")
    return true
  if is_const?(t.a, "relation.confluent") || ranking_reach(t) != nil || counted_request(t) != nil
    return true
  if binop_opcode(t) == OP_EQ || descent_goal?(t) || normalization_separation(t) != nil || normalization_relation(t) != nil
    return true
  neg = t.a.op == OP_NOT
  ex = dest_unop_op(neg ? t.b : t, OP_EX)
  if ex == nil || ex.tag != :lam || !ex.ty.fun?()
    return false
  if neg || binop_opcode(ex.b) == OP_AND
    return ex.ty.dom == TY_NAT_SINGLETON && binop_opcode(ex.b) == OP_AND
  (ex.ty.cod == TY_NAT_SINGLETON || ex.ty.cod.name == "prod") && dest_unop_op(ex.b, OP_ALL) != nil

# Each live branch has a pair of [mode index, guard proof] endpoints.
+ RankingModes
  ro :selector, :labels, :pairs, :tests

  -> new(@k, @selector, @labels, @pairs)
    numeric = type_of(@selector) == TY_NAT_SINGLETON
    @tests = arr_sub(@labels, 0, @labels.size - 1).map -> (v)
      numeric ? @k.eq_tm(@selector, mk_nat(v)) : @selector

# Existential path lengths are chosen before any of the states.
+ RankingReserve
  -> new(@height, @suffix, @length, @choices, @jumps) ro

+ RankingSearch
  -> new(@prover)
    @k = @prover.k
    @d = @prover.d

  -> open_pair(term)
    a = dest_unop_op(term, OP_ALL)
    if a == nil || a.tag != :lam || !ty_eq(a.ty, @x.ty)
      return nil
    b = dest_unop_op(tm_instantiate(a.b, @x, 0), OP_ALL)
    if b == nil || b.tag != :lam || !ty_eq(b.ty, @y.ty)
      return nil
    tm_instantiate(b.b, @y, 0)

  # Match only the standard infinite-path goal. The final theorem
  # application will also check the initial index and successor.
  -> path_relation(t)
    body = t.b.b
    eq = body.a.b
    all = dest_unop_op(body.b, OP_ALL)
    if binop_opcode(eq) != OP_EQ || !tm_closed_bound?(eq.b) || all == nil || all.tag != :lam
      return nil
    p = all.b
    if p.tag != :app || p.a.tag != :app || !tm_closed_bound?(p.a.a)
      return nil
    @start = eq.b
    p.a.a

  # Accept only the forward, right-nested lexicographic order on
  # naturals. Record each requested suffix for the witness proof.
  -> tuple_order(t, rank)
    if t.tag != :app || t.a.tag != :app || !tm_eq(t.a.b, mk_app(rank, @x)) || !tm_eq(t.b, mk_app(rank, @y))
      return nil
    order = t.a.a
    suffixes = [order]
    while !is_const?(order, "relation.descending")
      if suffixes.size >= 8 || order.tag != :app || order.a.tag != :app
        return nil
      if !is_const?(order.a.a, "relation.lex") || !is_const?(order.a.b, "relation.descending")
        return nil
      order = order.b
      suffixes.push(order)
    suffixes

  -> prove(goal, hints, diagnose = true)
    @diagnose = diagnose
    @termination = nil
    @checked_global = false
    @goal = goal
    @hints = hints
    @target = goal.concl
    @normal = nil
    request = counted_request(@target)
    if request != nil
      if goal.hyps.size + hints.size > 128 || (@prover.auto_loaded_rule("relation.steps_concat") == nil &&
          @prover.auto_loaded_rule("relation.steps_add") == nil)
        return nil
      proof = CountedPaths.new(self, @prover).prove(goal, hints, request, diagnose)
      return proof != nil && tm_eq(proof.concl, @target) ? proof : nil
    separation = normalization_separation(@target)
    length_goal = descent_goal?(@target)
    if binop_opcode(@target) == OP_EQ || separation != nil || length_goal
      if @prover.auto_loaded_rule("relation.terminal_of_join") == nil || goal.hyps.size + hints.size > 32
        return nil
      context = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
      if (length_goal || (binop_opcode(@target) == OP_EQ && ty_eq(type_of(@target.b), ty_nat))) &&
          @prover.auto_loaded_rule("relation.diamond_length") != nil
        proof = DescentSearch.new(self, @prover, goal, hints, context, diagnose).lengths(@target)
        if proof != nil
          return proof
      if length_goal
        return nil
      normal = NormalizationSearch.new(self, @prover, goal, hints, context, diagnose)
      proof = @target.a.op == OP_NOT ? normal.separate(@target, separation) : normal.equality(@target.a.b, @target.b)
      return proof != nil && tm_eq(proof.concl, @target) ? proof : nil
    normal_rel = normalization_relation(@target)
    @witness = normal_rel == nil ? dest_unop_op(@target, OP_EX) : nil
    @start = nil
    @orders = nil
    @length = nil
    @law = nil
    @choices = []
    reach = ranking_reach(@target)
    infinite = reach == nil && @witness != nil && binop_opcode(@witness.b) == OP_AND
    if infinite || reach != nil
      @witness = nil
    if @witness != nil
      ty = @witness.ty.dom
    else
      if normal_rel != nil
        @rel = normal_rel
      elsif reach != nil
        @rel = reach[0]
        @start = reach[1]
      elsif infinite || @target.a.op == OP_NOT
        @rel = path_relation(infinite ? @target : @target.b)
      else
        @rel = @target.b
      if @rel == nil || !type_of(@rel).fun?()
        return nil
      ty = type_of(@rel).dom
      if !ty_eq(type_of(@rel).cod, ty_fun(ty, ty_bool)) || (@start != nil && !ty_eq(type_of(@start), ty))
        return nil
    nodes = [640]
    if goal.hyps.size + hints.size > 32 || !@prover.auto_small_term?(@target, nodes)
      return nil
    @x = @prover.auto_fresh(goal, hints, [], ty)
    @y = @prover.auto_fresh(goal, hints, [@x], ty)
    context = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
    @covers = context
    @injections = nil
    if (normal_rel != nil || reach != nil || is_const?(@target.a, "relation.confluent")) &&
        @prover.auto_loaded_rule("relation.normalizer_intro") != nil
      @normal = NormalizationSearch.new(self, @prover, goal, hints, context, diagnose)
    if normal_rel != nil
      proof = @normal == nil ? nil : @normal.prove(@rel, @target)
      return proof != nil && tm_eq(proof.concl, @target) ? proof : nil
    if is_const?(@target.a, "relation.confluent")
      proof = confluence(context, nil)
      return proof != nil && tm_eq(proof.concl, @target) ? proof : nil
    if reach != nil
      proof = reachable_proof(context)
      return proof != nil && tm_eq(proof.concl, @target) ? proof : nil
    if infinite
      return infinite_path(context)
    if is_const?(@target.a, "relation.finitely_branching")
      return branching(@rel, context)
    descent = nil
    if @prover.auto_loaded_rule("relation.diamond_terminating") != nil
      descent = DescentSearch.new(self, @prover, goal, hints, context, diagnose)
      if @witness == nil
        proof = @start == nil ? descent.global_proof(@rel, @target) : descent.stop(@rel, @start)
        if proof != nil && tm_eq(proof.concl, @target)
          return proof
    if @witness != nil
      r = @prover.auto_fresh(goal, hints, [@x, @y], @witness.ty)
      p = open_pair(tm_instantiate(@witness.b, r, 0))
      if p == nil || binop_opcode(p) != OP_IMP || tm_free_in?(r, p.a.b)
        return nil
      @edge = p.a.b
      if descent != nil && @witness.ty.cod == TY_NAT_SINGLETON && @edge.tag == :app && @edge.a.tag == :app &&
          tm_eq(@edge.a.b, @x) && tm_eq(@edge.b, @y) && !tm_free_in?(@x, @edge.a.a) && !tm_free_in?(@y, @edge.a.a)
        proof = descent.global_proof(@edge.a.a, @target)
        if proof != nil && tm_eq(proof.concl, @target)
          return proof
      if @witness.ty.cod != TY_NAT_SINGLETON || !tm_eq(p.b, @prover.mk_cmp_tm("<", ty_nat, mk_app(r, @y), mk_app(r, @x)))
        @orders = tuple_order(p.b, r)
        if @orders == nil
          return nil
        @rel = mk_lams([@x, @y], @edge)
    else
      @edge = mk_apps(@rel, [@x, @y])
    facts = []
    step = @k.assume(@edge)
    conv = @prover.proof_head_conv(@edge, ["∧", "∨", "<", "≤", "=", "ite", "⇒"], 3)
    if conv != nil
      step = @k.eq_mp(conv, step)
    facts.push(step)
    if @witness != nil && @orders == nil
      proof = finite_rank(context)
      if proof != nil && tm_eq(proof.concl, @target)
        return proof
    # Try structural termination rules before splitting guards.
    if @witness == nil
      proof = structural_proof(goal, context, hints)
      if proof != nil
        return proof
    local_edges = @diagnose && @start == nil && hints.empty?() && !context.empty?() &&
      @edge.tag == :app && @edge.a.tag == :app && @edge.a.a.tag == :var &&
      tm_eq(@edge.a.b, @x) && tm_eq(@edge.b, @y)
    @isolated = local_edges && context.size == 1
    longer = []
    context.each -> (th)
      p = open_pair(th.concl)
      if p == nil
        next
      if binop_opcode(p) == OP_IMP && tm_eq(p.a.b, @edge)
        @prover.auto_add_fact(facts, @k.mp(@k.spec(@y, @k.spec(@x, th)), @k.assume(@edge)))
      elsif binop_opcode(p) == OP_IMP && binop_opcode(p.b) == OP_IMP && tm_eq(p.b.a.b, @edge)
        # A guard can precede the edge. Keep it as an obligation.
        law = @k.spec(@y, @k.spec(@x, th))
        body = @k.mp(@k.mp(law, @k.assume(p.a.b)), @k.assume(@edge))
        @prover.auto_add_fact(facts, @k.disch(p.a.b, body))
      elsif @orders == nil && (dest_unop_op(p, OP_ALL) != nil || binop_opcode(p) == OP_IMP)
        longer.push([th, p])
    # An eight-way scalar descent can constrain all eight counters
    # in every arm. Allow eight extra syntax nodes per reset expression.
    if @witness != nil && @orders == nil
      nodes[0] += 8 * 8 * 8
    if !facts.all?(-> (th) @prover.auto_small_term?(th.concl, nodes))
      return nil
    # Check a cycle only if every hypothesis supplied a transition
    # law. The model must satisfy all the original rules on every edge.
    if local_edges && facts.size == context.size + 1
      @law = facts[1].concl
      i = 2
      while i < facts.size
        @law = @k.bin("∧", @law, facts[i].concl)
        i += 1
      if loop_model?(@law, nil)
        zero_loop()
    @caps = source_bounds(context)
    proof = try_facts(facts, context)
    if proof != nil || longer.empty?()
      return proof
    if @witness != nil
      # The lifted witness theorem needs the same binary relation on
      # every edge. Arbitrary one-step formulas still use the search above.
      if @edge.tag != :app || @edge.a.tag != :app || !tm_eq(@edge.a.b, @x) || !tm_eq(@edge.b, @y)
        return nil
      @rel = @edge.a.a
      if tm_free_in?(@x, @rel) || tm_free_in?(@y, @rel)
        return nil
    path_search(context, longer, nodes, facts)

  # Project an index bound out of a conjunction. Its proof must not
  # depend on the destination. A bound such as i < k y is circular.
  -> finite_index(h, i, y, fuel)
    if fuel[0] <= 0
      return nil
    t = h.concl
    if !tm_free_in?(i, t)
      return nil
    if !tm_free_in?(y, t)
      small = finite_destinations(t, i, fuel)
      return small == nil ? nil : [small, h]
    if binop_opcode(t) != OP_AND
      return nil
    fuel[0] -= 1
    left = finite_index(@k.conj1(h), i, y, fuel)
    left == nil ? finite_index(@k.conj2(h), i, y, fuel) : left

  # The index can have a different type from the destination. Bound
  # it first, then allow each row to depend on the current index.
  -> finite_exists(body, i, y, fuel)
    if fuel[0] <= 0
      return nil
    if binop_opcode(body) == OP_OR
      fuel[0] -= 1
      a = finite_exists(body.a.b, i, y, fuel)
      if a == nil
        return nil
      b = finite_exists(body.b, i, y, fuel)
      if b == nil
        return nil
      args = [mk_lams([i, y], body.a.b), mk_lams([i, y], body.b)]
      return apply_step(apply_step(rule("set.finite_exists_or", args), a), b)
    h = @k.assume(body)
    index = finite_index(h, i, y, fuel)
    if index == nil
      direct = finite_index(h, y, i, fuel)
      if direct == nil
        return nil
      bound = @k.gen(i, @k.gen(y, @k.disch(body, direct[1])))
      args = [mk_lam(y, direct[1].concl), mk_lams([i, y], body)]
      return apply_step(apply_step(rule("set.finite_project", args), direct[0]), bound)
    row = finite_destinations(body, y, fuel)
    if row == nil
      return nil
    bound = @k.gen(i, @k.gen(y, @k.disch(body, index[1])))
    args = [mk_lam(i, index[1].concl), mk_lams([i, y], body)]
    step = apply_step(rule("set.finite_exists", args), index[0])
    apply_step(apply_step(step, bound), @k.gen(i, row))

  -> cover_fact(name, term)
    @covers.find -> (th)
      p = dest_unop(th.concl, name)
      p != nil && tm_eq(p, term)

  # Most arithmetic laws mention many counters and no injectivity
  # evidence. Collect those hypotheses once, on the first lookup.
  -> injection(f)
    if @injections == nil
      @injections = @covers.select(-> (th) dest_unop(th.concl, "function.injective") != nil)
    if @injections.empty?()
      return nil
    @injections.find(-> (th) tm_eq(th.concl.b, f))

  # A fixed number of steps preserves finite branching, even when
  # the length varies with the source or a previous index.
  -> finite_row(p)
    known = cover_fact("set.finite", p)
    if known != nil
      return apply_step(rule("set.finite_apply", [p]), known)
    if p.tag != :app
      return nil
    rel = p.a
    proof = cover_fact("relation.finitely_branching", rel)
    if proof == nil
      steps = dest_binop(rel, "relation.steps")
      if steps != nil
        base = cover_fact("relation.finitely_branching", steps[0])
        if base != nil
          proof = apply_step(rule("relation.branching_steps", steps), base)
    if proof != nil
      return apply_step(rule("relation.branching_at", [rel, p.b]), proof)
    @covers.each -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      if q == nil || q.tag != :lam || !ty_eq(q.ty, type_of(p.b))
        next
      family = dest_unop(q.b, "set.finite")
      if family != nil && tm_eq(tm_instantiate(family, p.b, 0), p)
        return apply_step(rule("set.finite_apply", [p]), @k.spec(p.b, th))
    nil

  # For an injective code, a finite cover of codes also bounds the
  # states. The right hand bound must be independent of the state.
  -> finite_atom(t, v, op)
    a = t.a.b
    b = t.b
    rev = op == OP_EQ && (tm_eq(b, v) || (b.tag == :app && tm_eq(b.b, v)))
    if rev
      a = t.b
      b = t.a.b
    inj = nil
    if !tm_eq(a, v)
      if a.tag != :app || !tm_eq(a.b, v)
        return nil
      inj = injection(a.a)
      if inj == nil
        return nil
    if tm_free_in?(v, b)
      return nil
    if op == OP_EQ
      small = rule(rev ? "set.finite_eq_rev" : "set.finite_eq", [b])
    elsif is_const?(t.a.a, "mem")
      small = rule("set.finite_list", [b])
    elsif (op == OP_LT || op == OP_LE) && type_of(a) == TY_NAT_SINGLETON
      small = rule(op == OP_LT ? "set.finite_lt" : "set.finite_le", [b])
    else
      return nil
    if inj == nil || small == nil
      return small
    lift = rule("set.finite_pullback", [a.a, small.concl.b])
    apply_step(apply_step(lift, inj), small)

  # Prove finiteness of the possible destinations of a step. Every
  # alternative needs a cover, but either conjunct can restrict y.
  -> finite_destinations(t, v, fuel)
    if fuel[0] <= 0
      return nil
    fuel[0] -= 1
    op = binop_opcode(t)
    if op == OP_AND || op == OP_OR
      a = finite_destinations(t.a.b, v, fuel)
      if op == OP_OR && a == nil
        return nil
      b = nil
      if op == OP_OR || a == nil
        b = finite_destinations(t.b, v, fuel)
        if b == nil
          return nil
      args = [mk_lam(v, t.a.b), mk_lam(v, t.b)]
      if op == OP_AND
        if a != nil
          return apply_step(rule("set.finite_and_left", args), a)
        return apply_step(rule("set.finite_and_right", args), b)
      return apply_step(apply_step(rule("set.finite_or", args), a), b)
    ex = dest_unop_op(t, OP_EX)
    if ex != nil && ex.tag == :lam
      i = @prover.auto_fresh(@goal, @hints, [@x, @y, v, ex], ex.ty)
      return finite_exists(tm_instantiate(ex.b, i, 0), i, v, fuel)
    if t.tag != :app
      return nil
    if tm_eq(t.b, v) && op != OP_EQ && !tm_free_in?(v, t.a)
      return finite_row(t.a)
    t.a.tag == :app ? finite_atom(t, v, op) : nil

  -> covered_row(predicate, condition, law, source = nil)
    small = finite_destinations(condition, @y, [64])
    if small == nil
      return nil
    if source != nil
      law = @k.spec(source, law)
    mono = rule("set.finite_mono", [predicate, mk_lam(@y, condition)])
    apply_step(apply_step(mono, law), small)

  # Match the cover to this relation, with the same ordered endpoints.
  # In particular, finite predecessor lists give no successor bound.
  -> branching(rel, context)
    edge = mk_apps(rel, [@x, @y])
    if rel.tag == :lam
      finite = finite_destinations(@d.beta_norm_term(edge), @y, [64])
      if finite != nil
        return apply_step(rule("relation.branching_intro", [rel]), @k.gen(@x, finite))
    context.each -> (th)
      t = th.concl
      known = dest_unop(t, "relation.finitely_branching")
      if known != nil
        if tm_eq(known, rel)
          return th
        base = dest_unop(known, "reachable")
        if base != nil && tm_eq(base, rel)
          return apply_step(rule("relation.branching_of_reachable", [rel]), th)
      q = dest_unop_op(t, OP_ALL)
      if q == nil || q.tag != :lam || !ty_eq(q.ty, @x.ty)
        next
      pair = open_pair(t)
      proof = nil
      if pair == nil
        if dest_unop_op(q.b, OP_EX) != nil
          proof = apply_step(rule("relation.branching_lists", [rel]), th)
        elsif dest_unop(q.b, "set.finite") != nil
          proof = apply_step(rule("relation.branching_intro", [rel]), th)
          rows = q.b.b
          base = rows.tag == :app ? dest_unop(rows.a, "reachable") : nil
          if proof == nil && base != nil && tm_eq(base, rel)
            all = apply_step(rule("relation.branching_intro", [rows.a]), th)
            if all != nil
              proof = apply_step(rule("relation.branching_of_reachable", [rel]), all)
        else
          mem = dest_binop(tm_instantiate(q.b, @x, 0), "mem")
          if mem != nil && tm_eq(mem[0], @x) && !tm_free_in?(@x, mem[1])
            proof = apply_step(rule("relation.branching_states", [rel, mem[1]]), th)
      elsif dest_unop_op(pair, OP_ALL) != nil
        proof = apply_step(rule("relation.branching_unique", [rel]), th)
      elsif binop_opcode(pair) == OP_IMP && tm_eq(pair.a.b, edge)
        fiber = covered_row(mk_app(rel, @x), pair.b, th, @x)
        if fiber != nil
          proof = apply_step(rule("relation.branching_intro", [rel]), @k.gen(@x, fiber))
      if proof != nil
        return proof
    base = dest_unop(rel, "reachable")
    if base != nil
      finite = branching(base, context)
      if finite != nil
        step = apply_step(rule("relation.branching_reachable", [base]), finite)
        return with_termination(step, context, false)
    nil

  # The disjoint arms form a countable set. Give each required
  # injection a distinct number per state and all other codes zero.
  -> arm_zero?(t)
    if t.tag == :lit
      return t.val == 0 && type_of(t) == TY_NAT_SINGLETON
    t.tag == :app && t.a.tag == :var && (tm_eq(t.b, @x) || tm_eq(t.b, @y)) &&
      type_of(t) == TY_NAT_SINGLETON && injection(t.a) == nil

  # A root with a separate arm of each positive finite length gives a
  # terminating relation with no natural rank. Interpret every free
  # state map as the parent map, and every list map as singleton.
  # The same interpretation must work on every edge of every arm.
  -> arm_law?(t, fuel)
    if fuel[0] <= 0
      return false
    fuel[0] -= 1
    op = binop_opcode(t)
    if op == OP_OR
      return arm_law?(t.a.b, fuel) || arm_law?(t.b, fuel)
    if op == OP_AND
      return arm_law?(t.a.b, fuel) && arm_law?(t.b, fuel)
    if t.tag != :app || t.a.tag != :app
      return false
    a = t.a.b
    b = t.b
    if arm_zero?(a)
      @arm_codes = true
      if op == OP_EQ || op == OP_LE
        return arm_zero?(b)
      return is_const?(t.a.a, "mem") && b.tag == :app && b.a.tag == :var &&
        (tm_eq(b.b, @x) || tm_eq(b.b, @y))
    if op == OP_EQ && tm_eq(b, @x)
      b = a
      a = @x
    if b.tag != :app || b.a.tag != :var
      return false
    if op == OP_EQ
      return tm_eq(a, @x) && tm_eq(b.b, @y)
    is_const?(t.a.a, "mem") && tm_eq(a, @y) && tm_eq(b.b, @y)

  # Use the same model for three distinct obstructions. The root has
  # infinitely many reachable states, no infinite path and no finite
  # bound on path lengths. Require the actual starting state and the
  # exact path goal before interpreting the root as that state.
  -> check_unbounded_arms(rel, context, kind)
    if !@diagnose || rel.tag != :var || @x.ty.tag != :v || !@hints.empty?()
      return
    if kind != :rank && @start.tag != :var
      return
    if kind == :path
      lemma = rule("reachable.infinite_path", [rel, @start])
      if lemma == nil || binop_opcode(lemma.concl) != OP_IMP
        return
      rest = lemma.concl.b
      if binop_opcode(rest) != OP_IMP || !tm_eq(rest.b, @target)
        return
      premise = context.find(-> (th) tm_eq(th.concl, rest.a.b))
    else
      premise = context.find -> (th)
        r = dest_unop(th.concl, "relation.terminating")
        r != nil && tm_eq(r, rel)
    if premise == nil
      return
    edge = mk_apps(rel, [@x, @y])
    fuel = [128]
    @arm_codes = false
    context.each -> (th)
      if th == premise
        next
      code = dest_unop(th.concl, "function.injective")
      if code != nil && code.tag == :var && ty_eq(code.ty, ty_fun(@x.ty, ty_nat))
        @arm_codes = true
        next
      p = open_pair(th.concl)
      if p == nil || binop_opcode(p) != OP_IMP || !tm_eq(p.a.b, edge) || !arm_law?(p.b, fuel)
        return
    maps = "state maps = parent (parent of A = A), list maps = singleton"
    if @arm_codes
      maps = "state maps = parent (parent of A = A), state lists = singleton, " +
        "injective codes = distinct state numbers, other codes = 0, code lists = \[0]"
    reason = "no natural rank in this model"
    if kind == :closure
      reason = "counterexample: infinitely many reachable states from A"
    elsif kind == :path
      reason = "counterexample: every path from A ends"
    @prover.fail("auto failed\n  " + reason + ": A → B(n,n), B(n,k+1) → B(n,k) for k < n, " + maps)

  # Once branching is finite, any termination proof is enough. Ask
  # the ordinary termination engine once, without the scalar constraint.
  -> finite_rank(context)
    if @edge.tag != :app || @edge.a.tag != :app || !tm_eq(@edge.a.b, @x) || !tm_eq(@edge.b, @y)
      return nil
    rel = @edge.a.a
    if tm_free_in?(@x, rel) || tm_free_in?(@y, rel)
      return nil
    finite = branching(rel, context)
    if finite == nil
      check_unbounded_arms(rel, context, :rank)
      return nil
    step = apply_step(rule("relation.rank_of_finitely_branching", [rel]), finite)
    with_termination(step, context, true)

  # A failed termination subgoal says nothing about finiteness of
  # the reachable set. In particular, a self-loop has finite closure.
  -> with_termination(step, context, diagnose)
    if step == nil || binop_opcode(step.concl) != OP_IMP
      return nil
    target = step.concl.a.b
    if dest_unop(target, "relation.terminating") == nil
      return nil
    if @termination == nil || !tm_eq(@termination.concl, target)
      @termination = context.find(-> (th) tm_eq(th.concl, target))
      if @termination == nil
        @termination = RankingSearch.new(@prover).prove(@goal.with_concl(target), @hints, diagnose)
    @termination == nil ? nil : apply_step(step, @termination)

  # Cycles do not prevent finiteness. Try bounds on all reachable
  # endpoints or a finite range for every edge before asking for descent.
  -> reachable_cover(context)
    if @x.ty == TY_NAT_SINGLETON
      weak = rule("reachable.finite_of_nonincrease", [@rel, @start])
      if weak != nil
        step = context.find(-> (th) tm_eq(th.concl, weak.concl.a.b))
        if step != nil
          return apply_step(weak, step)
    path = mk_app(@target.b, @y)
    edge = mk_apps(@rel, [@x, @y])
    context.each -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      if q == nil || q.tag != :lam || !ty_eq(q.ty, @y.ty)
        next
      body = tm_instantiate(q.b, @y, 0)
      if binop_opcode(body) == OP_IMP && tm_eq(body.a.b, path)
        proof = covered_row(@target.b, body.b, th)
        if proof != nil
          return proof
      elsif dest_unop_op(q.b, OP_ALL) != nil
        pair = open_pair(th.concl)
        if pair == nil || binop_opcode(pair) != OP_IMP || !tm_eq(pair.a.b, edge) || tm_free_in?(@x, pair.b)
          next
        finite = finite_destinations(pair.b, @y, [64])
        if finite != nil
          lift = rule("reachable.finite_of_range", [@rel, @start, mk_lam(@y, pair.b)])
          return apply_step(apply_step(lift, finite), th)
    nil

  # Apply a one-premise introduction rule to an exact hypothesis.
  -> fork_rule(name, context, rel)
    step = rule(name, [rel])
    if step == nil || binop_opcode(step.concl) != OP_IMP
      return nil
    premise = context.find(-> (th) tm_eq(th.concl, step.concl.a.b))
    premise == nil ? nil : @k.mp(step, premise)

  -> local_peaks(context)
    peaks = cover_fact("relation.locally_confluent", @rel)
    peaks == nil ? fork_rule("relation.local_intro", context, @rel) : peaks

  # One-step diamonds need no termination proof. General local
  # confluence needs termination, but only at the source of the fork.
  -> confluence(context, source)
    if source != nil
      point = rule("relation.confluent_at_of_confluent", [@rel, source])
      if point == nil || binop_opcode(point.concl) != OP_IMP
        return nil
      known = context.find(-> (th) tm_eq(th.concl, point.concl.b))
      if known != nil
        return known
      peaks = local_peaks(context)
      if peaks != nil
        local = apply_step(rule("relation.newman_at", [@rel, source]), peaks)
        if local != nil && binop_opcode(local.concl) == OP_IMP
          stop = context.find(-> (th) tm_eq(th.concl, local.concl.a.b))
          if stop != nil
            return apply_step(local, stop)
    # Many ancestors can share the same failed global search.
    if !@checked_global
      @checked_global = true
      @global_conf = global_confluence(context)
    if @global_conf == nil || source == nil
      return @global_conf
    apply_step(point, @global_conf)

  -> diamond(rel, context)
    known = context.find -> (th)
      r = dest_unop(th.concl, "relation.diamond")
      r != nil && tm_eq(r, rel)
    if known != nil
      return known
    ["relation.diamond_of_deterministic", "relation.diamond_intro", "relation.diamond_of_steps"].each -> (name)
      proof = fork_rule(name, context, rel)
      if proof != nil
        return proof
    nil

  -> global_confluence(context)
    conf = cover_fact("relation.confluent", @rel)
    if conf != nil
      return conf
    square = diamond(@rel, context)
    if square != nil
      return apply_step(rule("relation.confluent_of_diamond", [@rel]), square)
    if @normal != nil
      proof = @normal.confluent(@rel)
      if proof != nil
        return proof
    peaks = local_peaks(context)
    if peaks == nil
      return nil
    with_termination(apply_step(rule("relation.newman", [@rel]), peaks), context, false)

  # Exhibit a finite model only for an exact join goal over a free
  # relation and a free carrier. Every hypothesis must be accounted for.
  -> separate_join(context, reach, y, z)
    if !@diagnose || !@hints.empty?() || @rel.tag != :var || @x.ty.tag != :v || y.tag != :var || z.tag != :var
      return
    intro = rule("relation.joinable_intro", [@rel, y, z])
    if intro == nil || binop_opcode(intro.concl) != OP_IMP ||
        (!tm_eq(@target, intro.concl.a.b) && !tm_eq(@target, intro.concl.b))
      return
    if @normal != nil
      @normal.maps().each -> (pair)
        if tm_eq(pair[0], @rel)
          @normal.countermodel(pair, y, z, false)
    edges = []
    local = false
    square = false
    ordered = false
    context.each -> (th)
      p = th.concl
      if p.tag == :app && p.a.tag == :app && (tm_eq(p.a.a, @rel) || tm_eq(p.a.a, reach))
        if p.a.b.tag != :var || p.b.tag != :var
          return
        edges.push([p.a.b.name, p.b.name])
      elsif relation_fact?(p, "relation.terminating")
        ordered = true
      elsif relation_fact?(p, "relation.confluent") || relation_fact?(p, "relation.locally_confluent") ||
          fork_premise?("relation.local_intro", p)
        local = true
      elsif relation_fact?(p, "relation.diamond") || fork_premise?("relation.diamond_intro", p)
        square = true
      else
        law = open_pair(p)
        if law == nil || binop_opcode(law) != OP_IMP || binop_opcode(law.b) != OP_LT || law.b.b.tag != :app
          return
        rank = law.b.b.a
        if rank.tag != :var
          return
        step = rule("relation.terminating_of_rank", [@rel, rank])
        if step == nil || binop_opcode(step.concl) != OP_IMP || !tm_eq(step.concl.a.b, p)
          return
        ordered = true
    # The two-loop model is not terminating. The strict order need
    # not satisfy a one-step diamond. Decline this combination.
    if square && ordered
      return
    model = separated_paths(edges, y.name, z.name, local || square || ordered, ordered)
    if model != nil
      @prover.fail("auto failed\n  counterexample: no common descendant, " + model)

  -> relation_fact?(p, name)
    arg = dest_unop(p, name)
    arg != nil && tm_eq(arg, @rel)

  -> fork_premise?(name, p)
    step = rule(name, [@rel])
    step != nil && binop_opcode(step.concl) == OP_IMP && tm_eq(step.concl.a.b, p)

  -> join_paths(context, target)
    # Both conjuncts must use the same relation and end at the
    # existential witness. Neither start may depend on that witness.
    ex = dest_unop_op(target, OP_EX)
    if ex == nil || ex.tag != :lam || binop_opcode(ex.b) != OP_AND
      return nil
    left = ranking_endpoint(ex.b.a.b)
    right = ranking_endpoint(ex.b.b)
    if left == nil || right == nil || !tm_eq(left[0], @rel) || !tm_eq(right[0], @rel) || !tm_eq(left[1], @start)
      return nil
    y = left[1]
    z = right[1]
    reach = ex.b.a.b.a.a
    paths = RelationPaths.new(@prover)
    if !paths.prepare(@goal, @hints, reach, y, z)
      return nil
    meet = paths.meeting(@goal, @hints, y, z)
    if meet != nil
      return @k.exists_intro(target, meet[0], @k.conj(meet[1], meet[2]))
    if @prover.auto_loaded_rule("relation.join") == nil
      return nil
    peak = paths.peak(y, z)
    if peak != nil
      local = local_peaks(context)
      if local != nil
        join = apply_step(rule("relation.local_join", [@rel, peak[0], y, z]), local)
        return apply_step(apply_step(join, peak[1]), peak[2])
    if @normal != nil
      proof = @normal.join(@rel, y, z)
      if proof != nil
        return proof
    at = -> (w) confluence(context, w)
    fork = paths.meeting(@goal, @hints, y, z, at)
    if fork != nil
      join = apply_step(rule("relation.join", [@rel, fork[0], y, z]), fork[3])
      return apply_step(apply_step(join, fork[1]), fork[2])
    # Check connectivity before asking for a global termination proof.
    steps = @checked_global && @global_conf == nil ? nil : paths.zigzag(@goal, @hints, y, z)
    conf = steps == nil ? nil : confluence(context, nil)
    if conf == nil
      separate_join(context, reach, y, z)
      return nil
    proof = rule("relation.join_refl", [@rel, y])
    steps.each -> (step)
      if proof == nil
        return nil
      args = [@rel, y, step[0], step[1]]
      lift = step[3] ? rule("relation.join_backward", args) : apply_step(rule("relation.join_forward", args), conf)
      proof = apply_step(apply_step(lift, proof), step[2])
    proof

  -> unique_terminal(context)
    conf = confluence(context, @start)
    if conf == nil
      return nil
    local = apply_step(rule("reachable.unique_terminal_of_stop", [@rel, @start]), conf)
    if local != nil && binop_opcode(local.concl) == OP_IMP
      stop = context.find(-> (th) tm_eq(th.concl, local.concl.a.b))
      if stop != nil
        return apply_step(local, stop)
    if @normal != nil
      weak = @normal.weak(@rel)
      if weak != nil
        return apply_step(apply_step(rule("relation.unique_of_weak", [@rel, @start]), conf), weak)
    global = apply_step(rule("reachable.unique_terminal", [@rel, @start]), conf)
    with_termination(global, context, false)

  # At a fixed start, a local proof excluding infinite paths suffices.
  # A terminal state does not require a finite cover of successors.
  -> reachable_proof(context)
    if @target.a.tag == :app
      if is_const?(@target.a.a, "relation.confluent_at")
        return confluence(context, @start)
      intro = rule("relation.joinable_intro", [@rel, @start, @target.b])
      if intro == nil || binop_opcode(intro.concl) != OP_IMP
        return nil
      proof = join_paths(context, intro.concl.a.b)
      return proof == nil ? nil : apply_step(intro, proof)
    if @target.a.op == OP_EX
      if binop_opcode(@target.b.b.a.b) == OP_AND
        return unique_terminal(context)
      if ranking_endpoint(@target.b.b.b) != nil
        return join_paths(context, @target)
    small = is_const?(@target.a, "set.finite")
    finite = nil
    if small
      cover = reachable_cover(context)
      if cover != nil
        return cover
      finite = branching(@rel, context)
      if finite == nil
        check_unbounded_arms(@rel, context, :closure)
        return nil
    name = small ? "reachable.finite" : "reachable.terminal"
    if !small && dest_unop_op(@target.b.b.b, OP_NOT) != nil
      name = "reachable.sink"
    local = rule(name + "_of_stop", [@rel, @start])
    if small
      local = apply_step(local, finite)
    if local != nil && binop_opcode(local.concl) == OP_IMP
      stop = context.find(-> (th) tm_eq(th.concl, local.concl.a.b))
      if stop != nil
        return apply_step(local, stop)
    if @normal != nil && name == "reachable.terminal"
      weak = @normal.weak(@rel)
      if weak != nil
        return apply_step(rule("relation.terminal_of_weak", [@rel, @start]), weak)
    step = rule(name, [@rel, @start])
    if small
      step = apply_step(step, finite)
    with_termination(step, context, false)

  -> infinite_path(context)
    finite = branching(@rel, context)
    if finite == nil
      check_unbounded_arms(@rel, context, :path)
      return nil
    ["relation.koenig", "relation.koenig_steps", "relation.koenig_of_long_paths",
     "reachable.infinite_path", "reachable.escape"].each -> (name)
      step = apply_step(rule(name, [@rel, @start]), finite)
      if step != nil
        paths = context.find(-> (th) tm_eq(th.concl, step.concl.a.b))
        if paths != nil
          proof = apply_step(step, paths)
          if proof != nil && tm_eq(proof.concl, @target)
            return proof
    nil

  -> structural_proof(goal, context, hints)
    family = false
    single = false
    populated = false
    target = false
    context.each -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      t = q != nil && q.tag == :lam ? q.b : th.concl
      if q != nil && dest_unop_op(t, OP_EX) != nil
        populated = true
      elsif dest_unop(t, "relation.terminating") != nil
        if q == nil
          target = true
          if ty_eq(type_of(t.b), type_of(@rel))
            single = true
        elsif ty_eq(type_of(t.b), type_of(@rel))
          family = true
    if !family && !target && !populated
      return nil
    names = []
    if populated
      names.push("relation.terminating_of_simulation")
      names.push("relation.terminating_of_bounded_values")
      names.push("relation.terminating_of_groups")
    if family
      names.push("relation.terminating_of_indexed_phases")
      names.push("relation.terminating_of_components")
    if single
      names.push("relation.terminating_of_guarded_phases")
    if target
      names.push("relation.of_ranking")
      names.push("relation.terminating_of_factorization")
    rules = names.map(-> (name) @prover.auto_loaded_rule(name)).compact()
    head = @k.mk_const("relation.terminating", ty_fun(type_of(@rel), ty_bool))
    sub = goal.with_concl(mk_app(head, @rel))
    termination_goal(@prover.auto_hint_proof(sub, rules, hints, [8, 1], []))

  # Check the whole context. A bound may only rule out a scalar
  # witness, and an extra premise might invalidate the interpretation.
  -> check_unbounded_jump(direct, context)
    if @witness == nil || @orders != nil || direct.size != 1 || direct[0][2].size != 1 || context.size != 2
      return
    context.each -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      if q == nil || q.tag != :lam || !ty_eq(q.ty, @x.ty) || dest_unop_op(q.b, OP_ALL) != nil
        next
      guard = tm_instantiate(q.b, @x, 0)
      if !@prover.auto_small_term?(guard, [640]) || !@prover.auto_small_term?(direct[0][2][0].concl, [640])
        return
      run = RankingRun.new(@x, @y, direct[0][2][0].concl)
      result = run.unbounded_paths(direct[0][1], guard)
      if result != nil
        @prover.fail("auto failed\n  no natural rank in this model: " + result)

  # Group bounds by path length. A direct steps premise can use a
  # symbolic length. An explicit chain is bounded by the branch limit.
  -> path_search(context, longer, nodes, single)
    direct = []
    chains = {}
    longer.each -> (entry)
      th = entry[0]
      p = entry[1]
      count = 1
      while count <= 8
        q = dest_unop_op(p, OP_ALL)
        if q == nil || q.tag != :lam || !ty_eq(q.ty, @x.ty)
          break
        count += 1
        p = q.b
      if count > 8 || binop_opcode(p) != OP_IMP
        next
      if count > 1
        if !chains.has_key?(count)
          chains[count] = []
        chains[count].push(th)
        next
      edge = p.a.b
      if edge.tag != :app || edge.a.tag != :app || !tm_eq(edge.a.b, @x) || !tm_eq(edge.b, @y)
        next
      steps = dest_binop(edge.a.a, "relation.steps")
      if steps == nil || !tm_eq(steps[0], @rel) || tm_free_in?(@y, steps[1])
        next
      group = direct.find(-> (g) tm_eq(g[0], edge))
      if group == nil
        group = [edge, steps[1], []]
        direct.push(group)
      @prover.auto_add_fact(group[2], @k.mp(@k.spec(@y, @k.spec(@x, th)), @k.assume(edge)))
    if !direct.empty?() && @rel.tag == :var && @start == nil && @hints.empty?()
      check_stride_loop(single, direct, context)
      check_unbounded_jump(direct, context)
    # Keep each one-step consequence conditional on the exact edge
    # it was derived from. This also preserves guards and named hints.
    rules = []
    weak = []
    single.each -> (th)
      if !tm_eq(th.concl, @edge)
        rules.push(@k.disch(@edge, th))
        weak_bounds(th, weak)
    # A decrease can take a circuit through several different lengths.
    mixed = direct.size + chains.size + (rules.empty?() ? 0 : 1) > 1
    terms = []
    transfers = []
    if mixed && !rules.empty?()
      one = rule("relation.steps_one", [@rel, @x, @y])
      if one != nil
        @length = mk_nat(1)
        @edge = one.concl.a.b
        edge = @d.iff_mp(one, @k.assume(@edge))
        rules.each -> (law) record_transfer(@k.mp(law, edge), terms, transfers)
    direct.each -> (group)
      @edge = group[0]
      @length = group[1]
      @choices = []
      if group[2].all?(-> (th) @prover.auto_small_term?(th.concl, nodes))
        proof = path_facts(group[2], context)
        if proof != nil
          return proof
        proof = with_weak_bounds(group[2], weak, context)
        if proof != nil
          return proof
        if mixed
          group[2].each -> (th) record_transfer(th, terms, transfers)
    chains.each -> (count, laws)
      if nodes[0] <= 0
        return nil
      states = path_states(count)
      edges = open_path(states)
      if edges == nil
        next
      facts = []
      laws.each -> (law)
        step = chain_instance(law, states, edges, 0, count)
        if step != nil && @prover.auto_small_term?(step.concl, nodes)
          @prover.auto_add_fact(facts, step)
      if !facts.empty?()
        # Check all one-step and chain laws together on the universal
        # relation. Unmatched premises must disable this diagnostic.
        if @diagnose && !rules.empty?() && @rel.tag == :var && @start == nil && @hints.empty?() &&
            rules.size + facts.size == context.size && rules.all?(-> (th) loop_model?(th.concl.b, nil)) &&
            facts.all?(-> (th) loop_model?(th.concl, nil))
          zero_loop()
        proof = path_facts(facts, context)
        if proof != nil
          return proof
        proof = with_subpaths(facts, context, states, edges, rules, chains)
        if proof != nil
          return proof
        if mixed
          facts.each -> (th) record_transfer(th, terms, transfers)
    transfers.empty?() ? nil : compose_transfers(terms, transfers, context)

  # Each arc u -> v proves v(end) <= u(start) + delta on paths of
  # its own length. Only unconditional endpoint bounds compose.
  -> record_transfer(th, terms, transfers)
    if transfers.size >= 32
      return
    t = th.concl
    op = binop_opcode(t)
    if op == OP_AND
      record_transfer(@k.conj1(th), terms, transfers)
      record_transfer(@k.conj2(th), terms, transfers)
      return
    if (op != OP_LE && op != OP_LT && op != OP_EQ) || type_of(t.b) != TY_NAT_SINGLETON
      return
    if op == OP_EQ && tm_free_in?(@x, t.a.b)
      th = @k.sym(th)
      t = th.concl
    lhs = offset(t.a.b)
    rhs = offset(t.b)
    if !mode_counter?(rhs[0], @x, @y) || !mode_counter?(lhs[0], @y, @x)
      return
    cap = nil
    if @witness != nil && tm_free_in?(@x, @length)
      cap = jump_cap(@length, rhs[0])
      if cap == nil
        return
    u = chain_vertex(terms, rhs[0])
    v = chain_vertex(terms, tm_subst(lhs[0], {@y.vkey => @x}))
    delta = rhs[1] - lhs[1] - (op == OP_LT ? 1 : 0)
    transfers.push([u, v, delta, @length, path_progress(th), cap])

  # A negative cycle decreases its starting counter. Replay the selected
  # comparisons at the actual junctions and check their sum in the kernel.
  -> compose_transfers(terms, transfers, context)
    n = terms.size
    parent = Array.new(n)
    v = relax_bounds(i64[n], transfers, parent)
    if v == nil
      return nil
    n.times -> v = parent[v][0]
    start = v
    cycle = []
    while cycle.empty?() || v != start
      cycle.push(parent[v])
      v = parent[v][0]
    cycle = cycle.reverse
    states = path_states(cycle.size)
    if cycle.any?(-> (e) tm_free_in?(@x, e[3]))
      plan = nil
      if @witness != nil
        plan = reserve_transfers(states, cycle, terms)
        if plan == nil
          return nil
      return jump_transfers(states, cycle, terms[start], plan)
    paths = open_path(states, cycle)
    if paths == nil
      return nil
    used = []
    cycle.each_with_index -> (e, i)
      law = @k.spec(states[i + 1], @k.spec(states[i], e[4]))
      used.push(@k.mp(law, paths[i]))
    bound = replay(comparison("<", terms[start]), used, Array.new(used.size, Q_ONE))
    bound == nil ? nil : path_facts([bound], context)

  # A finite path must have room for every jump and an arbitrary
  # suffix. Propagate safe upper limits on the counters forward,
  # then reserve lengths backward. Each length depends on b and n
  # alone, before we see any particular state.
  -> reserve_transfers(states, cycle, terms)
    b = @prover.auto_fresh(@goal, @hints, states, ty_nat)
    n = @prover.auto_fresh(@goal, @hints, states + [b], ty_nat)
    limits = [b]
    cycle.each -> (e)
      limits.push(e[2] > 0 ? binary("+", limits.last, mk_nat(e[2])) : limits.last)
    lengths = [n]
    choices = []
    jumps = Array.new(cycle.size)
    i = cycle.size - 1
    while i >= 0
      e = cycle[i]
      counter = terms[e[0]]
      cap = e[5] == nil ? jump_cap(e[3], counter) : e[5]
      if cap == nil
        return nil
      args = [@rel, mk_lam(@x, counter), mk_lam(@x, e[3]), cap[0], limits[i], lengths.last]
      ex = apply_step(rule("relation.reserve_jump", args), cap[1])
      if ex == nil
        return nil
      size = @prover.auto_fresh(@goal, @hints, states + [b] + lengths, ty_nat)
      choices.push([size, ex])
      lengths.push(size)
      premise = @k.assume(tm_instantiate(ex.concl.b.b, size, 0))
      jumps[i] = @d.beta_norm_thm(@k.spec(states[i], premise))
      i -= 1
    RankingReserve.new(b, n, lengths.last, choices, jumps)

  -> reserved_rank(counter, plan, start, proof)
    proof = @k.gen(@x, @k.disch(start, proof))
    size = plan.length
    proof = @k.exists_intro(@k.quant("∃", size, proof.concl), size, proof)
    plan.choices.reverse.each -> (c) proof = @k.choose(c[0], c[1], proof)
    progress = @k.gen(plan.height, @k.gen(plan.suffix, proof))
    lift = rule("relation.rank_of_reserved_progress", [@rel, mk_lam(@x, counter)])
    rank = apply_step(lift, progress)
    rank != nil && tm_eq(rank.concl, @target) ? rank : nil

  # The next jump can depend on the state we reach. Carry either an
  # infinite continuation or a proof of enough remaining finite edges.
  -> jump_transfers(states, cycle, counter, plan)
    small = nil
    start = nil
    used = []
    choices = []
    initial = nil
    live = nil
    cycle.each_with_index -> (e, i)
      x = states[i]
      y = states[i + 1]
      if plan == nil
        length = tm_subst(e[3], {@x.vkey => x})
        step = rule("relation.steps_infinite", [@rel, length, x])
      else
        jump = plan.jumps[i]
        target = jump.concl.a.b
        if i == 0
          start = target
          small = @k.assume(start)
        else
          small = replay(target, [small, used.last], [Q_ONE, Q_ONE])
          if small == nil
            return nil
        step = @k.mp(jump, small)
      if step == nil
        return nil
      if live == nil
        initial = step.concl.a.b
        live = @k.assume(initial)
      ex = @k.mp(step, live)
      choices.push([y, ex])
      pair = @k.assume(tm_instantiate(ex.concl.b.b, y, 0))
      live = @k.conj1(pair)
      law = @k.spec(y, @k.spec(x, e[4]))
      update = apply_step(law, @k.conj2(pair))
      if update == nil
        return nil
      used.push(update)
    strict = comparison("<", counter)
    bound = replay(strict, used, Array.new(used.size, Q_ONE))
    if bound == nil
      return nil
    both = @k.conj(live, bound)
    proof = @k.exists_intro(@k.quant("∃", @y, both.concl), @y, both)
    choices.reverse.each -> (c) proof = @k.choose(c[0], c[1], proof)
    proof = @k.disch(initial, proof)
    if plan != nil
      return reserved_rank(counter, plan, start, proof)
    progress = @k.gen(@x, proof)
    rel = mk_lams([@x, @y], strict)
    step = @k.gen(@x, @k.gen(@y, @k.disch(strict, @k.assume(strict))))
    wf = apply_step(rule("relation.terminating_of_rank", [rel, mk_lam(@x, counter)]), step)
    lift = rule("relation.terminating_of_infinite_progress", [@rel, rel])
    termination_goal(apply_step(apply_step(lift, wf), progress))

  # Specialize on a contiguous window only. Each implication must
  # consume actual edges of that window, in order and exactly once.
  -> chain_instance(law, states, edges, start, count)
    step = law
    i = start
    while i <= start + count
      step = @k.spec(states[i], step)
      i += 1
    remaining = arr_sub(edges, start, count).reverse
    while !remaining.empty?() && binop_opcode(step.concl) == OP_IMP
      arg = path_premise(step.concl.a.b, remaining)
      if arg == nil
        return nil
      step = @k.mp(step, arg)
    remaining.empty?() ? step : nil

  # A longer path can use a one-step law at every edge, and shorter
  # laws even on overlapping windows. Bound the extra instantiations
  # separately so they cannot exhaust the budget for a later length.
  -> with_subpaths(facts, context, states, edges, rules, chains)
    if rules.empty?() && chains.size == 1
      return nil
    combined = facts.dup
    budget = [640]
    edges.each_with_index -> (edge, i)
      rules.each -> (law)
        step = @k.inst(law, [[@x, states[i]], [@y, states[i + 1]]])
        bound = @k.mp(step, edge)
        if !@prover.auto_small_term?(bound.concl, budget)
          return nil
        @prover.auto_add_fact(combined, bound)
    chains.each -> (count, laws)
      i = 0
      while count < edges.size && i + count <= edges.size
        laws.each -> (law)
          step = chain_instance(law, states, edges, i, count)
          if step != nil
            if !@prover.auto_small_term?(step.concl, budget)
              return nil
            @prover.auto_add_fact(combined, step)
        i += 1
    combined.size == facts.size ? nil : path_facts(combined, context)

  # Weak bounds on a single measure lift to every path length,
  # including a symbolic length depending on the starting state.
  -> weak_bounds(th, weak)
    t = th.concl
    op = binop_opcode(t)
    if op == OP_AND
      weak_bounds(@k.conj1(th), weak)
      weak_bounds(@k.conj2(th), weak)
    elsif op == OP_LE && type_of(t.b) == TY_NAT_SINGLETON && tm_free_in?(@x, t.b) &&
        !tm_free_in?(@y, t.b) && tm_eq(t.a.b, tm_subst(t.b, {@x.vkey => @y}))
      law = @k.gen(@x, @k.gen(@y, @k.disch(@edge, th)))
      weak.push([mk_lam(@x, t.b), law])

  -> with_weak_bounds(facts, weak, context)
    if weak.empty?()
      return nil
    combined = facts.dup
    weak.each -> (entry)
      lift = rule("relation.steps_nonincreasing", [@rel, entry[0], @length])
      all = apply_step(lift, entry[1])
      if all != nil
        bound = @k.mp(@k.spec(@y, @k.spec(@x, all)), @k.assume(@edge))
        @prover.auto_add_fact(combined, @d.beta_norm_thm(bound))
    combined.size == facts.size ? nil : path_facts(combined, context)

  # Gather pointwise estimates without committing to a particular
  # ranking counter. A later transfer can use a different source.
  -> source_bounds(context)
    bounds = {}
    nodes = [640]
    context.each -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      if q != nil && q.tag == :lam && ty_eq(q.ty, @x.ty) &&
          dest_unop_op(q.b, OP_ALL) == nil && @prover.auto_small_term?(q.b, nodes)
        collect_bounds(@k.spec(@x, th), bounds)
    bounds

  -> collect_bounds(th, bounds)
    t = th.concl
    op = binop_opcode(t)
    if op == OP_AND
      collect_bounds(@k.conj1(th), bounds)
      collect_bounds(@k.conj2(th), bounds)
    elsif (op == OP_LE || op == OP_LT || op == OP_EQ) && type_of(t.b) == TY_NAT_SINGLETON
      index_bound(th, bounds)
      if op == OP_EQ
        index_bound(@k.sym(th), bounds)

  -> index_bound(th, bounds)
    lhs = th.concl.a.b
    h = lhs.h
    # A cap on k + c also bounds k. Keep the exact entry for the
    # direct path, and verify the weaker inequality at replay.
    base = offset(lhs)[0].h
    if base != h
      if !bounds.has_key?(base)
        bounds[base] = []
      bounds[base].push(th)
    if !bounds.has_key?(h)
      bounds[h] = []
    bounds[h].push(th)

  # Express an upper bound as f(counter). A free state left over after
  # abstracting the counter would let the jump vary at fixed height.
  -> abstract_counter(t, counter, v)
    abstract_counters(t, [counter], [v])

  -> abstract_counters(t, counters, vars)
    counters.each_with_index -> (c, i)
      if tm_eq(t, c)
        return vars[i]
    if !tm_free_in?(@x, t) && !tm_free_in?(@y, t) && !internal_state?(t)
      return t
    if t.tag != :app
      return nil
    a = abstract_counters(t.a, counters, vars)
    if a == nil
      return nil
    b = abstract_counters(t.b, counters, vars)
    b == nil ? nil : mk_app_raw(a, b)

  # Work backwards from the expression we need to bound. An unrelated
  # estimate must not consume a slot or require a proof at the target.
  -> bound_candidates(target, branch, inputs)
    local = {}
    if branch != nil
      @leaves[branch].each -> (th)
        index_bound(th, local)
        if binop_opcode(th.concl) == OP_EQ
          index_bound(@k.sym(th), local)
    facts = []
    todo = [target]
    seen = {}
    inputs.each -> (t) tm_set_add?(seen, t)
    while !todo.empty?()
      t = todo.pop
      if !tm_set_add?(seen, t)
        next
      if t.tag == :app
        todo.push(t.a)
        todo.push(t.b)
      if type_of(t) != TY_NAT_SINGLETON
        next
      candidates = local[t.h] || []
      if !@caps.empty?()
        # Only pointwise facts can be specialized at the other endpoint.
        if branch != nil && tm_free_in?(@y, t)
          src = tm_subst(t, {@y.vkey => @x})
          if @caps.has_key?(src.h)
            candidates = candidates + @caps[src.h].map(-> (th) @k.inst(th, [[@x, @y]]))
        elsif @caps.has_key?(t.h)
          candidates = candidates + @caps[t.h]
      candidates.each -> (th)
        lhs = th.concl.a.b
        if (tm_eq(lhs, t) || tm_eq(offset(lhs)[0], t)) && @prover.auto_small_term?(th.concl.b, [128])
          facts.push([t, th])
          todo.push(th.concl.b)
    facts.reverse

  # Extend the known inputs only when the entire right side is
  # expressible in them. This gives a topological order even with
  # shared dependencies and alternative estimates on the same term.
  -> composed_bound(cap, inputs, vars, branch)
    target = cap.concl.b
    body = abstract_counters(target, inputs, vars)
    if body != nil
      return [body, cap]
    facts = bound_candidates(target, branch, inputs)
    terms = inputs.dup
    names = vars.dup
    links = []
    while body == nil
      count = links.size
      facts.each -> (row)
        lhs = row[0]
        th = row[1]
        if abstract_counters(lhs, terms, names) != nil
          next
        rhs = abstract_counters(th.concl.b, terms, names)
        if rhs == nil
          next
        w = @prover.auto_fresh(@goal, @hints, [@x, @y] + names, ty_nat)
        terms.push(lhs)
        names.push(w)
        links.push([lhs, w, rhs, th])
        body = abstract_counters(target, terms, names)
        if body != nil
          break
        if links.size >= 24
          return nil
      if links.size == count
        return nil
    # Eliminate dependents before their inputs. All occurrences of
    # the same intermediate share one sum, including inside functions
    # already abstracted by an earlier elimination.
    subst = {}
    names.each_with_index -> (w, i) subst[w.vkey] = terms[i]
    links.reverse.each -> (link)
      w = link[1]
      if !tm_free_in?(w, body)
        next
      goal = @prover.mk_cmp_tm("≤", ty_nat, link[0], link[3].concl.b)
      inside = replay(goal, [link[3]], [Q_ONE])
      if inside == nil
        return nil
      result = eliminate_input(cap, body, w, subst, inside, link[2])
      if result == nil
        return nil
      body = result[0]
      cap = result[1]
    [body, cap]

  # Carry the symbolic bound and its instance at the actual state
  # together. For a bare input, transitivity avoids summing the identity.
  -> eliminate_input(cap, body, w, subst, inside, limit)
    a = cap.concl.a.b
    b = inside.concl.a.b
    n = inside.concl.b
    if tm_eq(w, body)
      step = rule("le_trans.nat", [a, b, n])
      body = limit
    else
      f = mk_lam(w, body)
      step = rule("relation.bound_via", [tm_subst(f, subst), a, b, n])
      if step == nil
        return nil
      sum = @k.mk_const("relation.prefix_sum", ty_funs([ty_fun(ty_nat, ty_nat), ty_nat], ty_nat))
      body = mk_apps(sum, [f, limit])
    if !@prover.auto_small_term?(body, [512])
      return nil
    proof = apply_step(apply_step(step, cap), inside)
    proof == nil ? nil : [body, proof]

  # Search outward from this length, visiting each term once. An
  # estimate cycle alone cannot justify a bound. Replay a whole chain
  # with unit coefficients only when it reaches a usable upper bound.
  -> length_bound(t, counter, v)
    if abstract_counter(t, counter, v) != nil
      return rule("le_refl.nat", [t])
    if @caps.has_key?(t.h)
      queue = [[t, []]]
      seen = {}
      tm_set_add?(seen, t)
      i = 0
      while i < queue.size
        row = queue[i]
        i += 1
        @caps[row[0].h].each -> (th)
          limit = th.concl.b
          if !tm_eq(row[0], th.concl.a.b) || !tm_set_add?(seen, limit)
            next
          path = row[1] + [th]
          if abstract_counter(limit, counter, v) != nil
            goal = @prover.mk_cmp_tm("≤", ty_nat, t, limit)
            return replay(goal, path, Array.new(path.size, Q_ONE))
          if @caps.has_key?(limit.h)
            queue.push([limit, path])
    if binop_opcode(t) == OP_ADD
      left = length_bound(t.a.b, counter, v)
      if left != nil
        right = length_bound(t.b, counter, v)
        if right != nil
          limit = binary("+", left.concl.b, right.concl.b)
          return replay(@prover.mk_cmp_tm("≤", ty_nat, t, limit), [left, right], [Q_ONE, Q_ONE])
    nil

  -> jump_cap(length, counter)
    if !@prover.auto_small_term?(length, [128])
      return nil
    v = @prover.auto_fresh(@goal, @hints, [@x, @y], ty_nat)
    bound = length_bound(length, counter, v)
    if bound != nil
      body = abstract_counter(bound.concl.b, counter, v)
      return body == nil ? nil : [mk_lam(v, body), @k.gen(@x, bound)]
    start = rule("le_refl.nat", [length])
    if start == nil
      return nil
    limit = composed_bound(start, [counter], [v], nil)
    limit == nil ? nil : [mk_lam(v, limit[0]), @k.gen(@x, limit[1])]

  -> path_states(count)
    states = [@x]
    while states.size < count
      states.push(@prover.auto_fresh(@goal, @hints, states + [@y], @x.ty))
    states.push(@y)
    states

  # Unpack one existential per intermediate state. A chain of unit
  # edges uses steps_succ, a sequence of longer segments uses steps_add.
  -> open_path(states, segments = nil)
    @choices = []
    lengths = []
    i = states.size - 2
    while i >= 0
      if segments == nil
        n = lengths.empty?() ? mk_nat(1) : binary("+", lengths.last, mk_nat(1))
      else
        n = segments[i][3]
        if !lengths.empty?()
          n = binary("+", n, lengths.last)
      lengths.push(n)
      i -= 1
    @length = lengths.pop
    suffix = nil
    edges = []
    while !lengths.empty?()
      i = edges.size
      if segments == nil
        eq = rule("relation.steps_succ", [@rel, lengths.pop, states[i], @y])
      else
        eq = rule("relation.steps_add", [@rel, segments[i][3], lengths.pop, states[i], @y])
      if eq == nil
        return nil
      if suffix == nil
        @edge = eq.concl.a.b
        suffix = @k.assume(@edge)
      ex = @d.iff_mp(eq, suffix)
      v = states[i + 1]
      @choices.push([v, ex])
      pair = @k.assume(tm_instantiate(ex.concl.b.b, v, 0))
      edges.push(@k.conj1(pair))
      suffix = @k.conj2(pair)
    if segments == nil
      one = rule("relation.steps_one", [@rel, states[edges.size], @y])
      if one == nil
        return nil
      suffix = @d.iff_mp(one, suffix)
    elsif suffix == nil
      @edge = @k.spec(@y, @k.spec(@x, segments[0][4])).concl.a.b
      suffix = @k.assume(@edge)
    edges.push(suffix)
    edges

  # Both curried implications and parenthesized conjunctions consume
  # the next actual edge, in order, exactly once.
  -> path_premise(t, remaining)
    if remaining.empty?()
      return nil
    if tm_eq(t, remaining[remaining.size - 1].concl)
      return remaining.pop
    if binop_opcode(t) != OP_AND
      return nil
    a = path_premise(t.a.b, remaining)
    if a == nil
      return nil
    b = path_premise(t.b, remaining)
    b == nil ? nil : @k.conj(a, b)

  -> internal_state?(t)
    (@locals != nil && @locals.any?(-> (c) tm_free_in?(c[0], t))) ||
      (@length != nil && @choices.any?(-> (c) tm_free_in?(c[0], t)))

  # Flags use the mode table's labels. An unassigned guard must never
  # select the false arm or make an implication vacuously true.
  -> loop_flag(t, model)
    if model == nil
      return nil
    neg = dest_unop_op(t, OP_NOT)
    atom = neg == nil ? t : neg
    if atom.tag != :app || atom.a.tag != :var || (!tm_eq(atom.b, @x) && !tm_eq(atom.b, @y))
      return nil
    point = tm_eq(atom.b, @x) ? model[0] : model[1]
    label = point[atom.a.vkey]
    label == nil ? nil : (neg == nil ? label : 1 - label)

  # With no model, test constant-zero counters on the universal relation.
  # Otherwise read the variable assignments at the two endpoints.
  # Unknown comparisons cannot establish a counterexample.
  -> loop_value(t, model)
    part = offset(t)
    v = part[0]
    if v.tag == :var && model != nil && model[0].has_key?(v.vkey)
      return zadd(model[0][v.vkey], part[1])
    if extremum?(v)
      a = loop_value(v.a.b, model)
      b = loop_value(v.b, model)
      if a == nil || b == nil
        return nil
      left = is_const?(v.a.a, "max") ? a >= b : a <= b
      return zadd(left ? a : b, part[1])
    if conditional?(v)
      flag = loop_flag(v.a.a.b, model)
      if flag == nil
        return nil
      value = loop_value(flag == 0 ? v.a.b : v.b, model)
      return value == nil ? nil : zadd(value, part[1])
    if v.tag == :app && v.a.tag == :var && ty_eq(type_of(v.b), @x.ty)
      if model == nil
        return part[1]
      if !tm_eq(v.b, @x) && !tm_eq(v.b, @y)
        return nil
      point = tm_eq(v.b, @x) ? model[0] : model[1]
      value = point[v.a.vkey]
      return zadd(value == nil ? point[:counter] : value, part[1])
    if v.tag == :lit && v.val <= 1000000
      return v.val + part[1]
    nil

  -> loop_model?(t, model)
    # A witness belongs to the outgoing edge. Verify its actual
    # instantiated body, including any guards omitted by the graph.
    if t.tag == :app && t.a.op == OP_EX
      if model == nil || @locals == nil
        return false
      return @locals.any? -> (c)
        c[0].ty == TY_NAT_SINGLETON && model[0].has_key?(c[0].vkey) &&
          tm_eq(c[1], t) && loop_model?(c[2], model)
    if conditional?(t)
      flag = loop_flag(t.a.a.b, model)
      return flag != nil && loop_model?(flag == 0 ? t.a.b : t.b, model)
    op = binop_opcode(t)
    if op == OP_OR
      return loop_model?(t.a.b, model) || loop_model?(t.b, model)
    if op == OP_AND
      return loop_model?(t.a.b, model) && loop_model?(t.b, model)
    if op == OP_IMP
      flag = loop_flag(t.a.b, model)
      return flag != nil && (flag == 1 || loop_model?(t.b, model))
    if op == OP_EQ && type_of(t.b) == TY_BOOL_SINGLETON
      flag = loop_flag(t.a.b, model)
      return flag != nil && flag == loop_flag(t.b, model)
    if (op != OP_LE && op != OP_LT && op != OP_EQ) || type_of(t.b) != TY_NAT_SINGLETON
      return loop_flag(t, model) == 0
    a = loop_value(t.a.b, model)
    # A zero jump respects any natural budget, even an unknown function.
    if op == OP_LE && a == 0 && model != nil
      return true
    b = loop_value(t.b, model)
    if a == nil || b == nil
      return false
    op == OP_EQ ? a == b : (op == OP_LT ? a < b : a <= b)

  -> zero_loop
    @prover.fail("auto failed\n  counterexample: the universal relation admits a self-loop with all counters constantly zero")

  # A known terminating relation on the endpoints needs no arithmetic.
  -> path_facts(facts, context)
    if @isolated && facts.size == 1 && loop_model?(facts[0].concl, nil)
      zero_loop()
    if @witness == nil
      context.each -> (wf)
        rel = dest_unop(wf.concl, "relation.terminating")
        if rel != nil && ty_eq(type_of(rel), type_of(@rel))
          target = mk_apps(rel, [@x, @y])
          match = facts.find(-> (th) tm_eq(th.concl, target))
          if match != nil
            return termination_goal(lift_path(rel, wf, path_progress(match)))
    try_facts(facts, context)

  -> path_progress(bound)
    @choices.reverse.each -> (c) bound = @k.choose(c[0], c[1], bound)
    @k.gen(@x, @k.gen(@y, @k.disch(@edge, bound)))

  -> lift_path(rel, wf, progress)
    if tm_free_in?(@x, @length)
      lift = rule("relation.terminating_of_jumps", [@rel, rel, mk_lam(@x, @length)])
    else
      lift = rule("relation.terminating_of_steps", [@rel, rel, @length])
    apply_step(apply_step(lift, wf), progress)

  -> termination_goal(tail)
    if tail != nil && @start != nil
      tail = apply_step(rule("relation.no_path", [@rel, @start]), tail)
    tail != nil && tm_eq(tail.concl, @target) ? tail : nil

  -> try_facts(facts, context)
    # A literal min/max may itself be the exact ranking hypothesis.
    # Preserve its proof before introducing arithmetic or case splits.
    @conditional = false
    @refine = false
    proof = try_endpoints(facts, context)
    if proof == nil && @conditional
      @refine = true
      return try_endpoints(facts, context)
    proof

  -> try_endpoints(facts, context)
    @expandable = false
    proof = attempt(facts.dup, context, false)
    if proof == nil && @expandable
      return attempt(facts.dup, context, true)
    proof

  -> attempt(facts, context, expand)
    @expand = expand
    @single = []
    @gaps = []
    @leaves = []
    @guards = []
    @forks = 0
    @locals = nil
    @impossible = nil
    @tree = split(facts, [], [], [])
    if @tree == nil
      return nil
    # A batch size may be a parameter with its own bound. Only
    # consider comparisons connected to the updates in this branch.
    bounds = context.select -> (th)
      cmp_rel?(th.concl) && type_of(th.concl.b) == TY_NAT_SINGLETON && @prover.auto_small_term?(th.concl, [64])
    if !bounds.empty?()
      @leaves.each -> (leaf)
        if !leaf.empty?() && leaf.size < 12
          more = arr_sub(leaf, 1, leaf.size - 1).map(-> (th) th.concl)
          relevant = @prover.auto_relevant_comparisons(leaf[0], bounds, more, 12 - leaf.size)
          relevant.each -> (th)
            if leaf.size < 12
              @prover.auto_add_fact(leaf, th)
    state_bounds
    @budget = 32
    search

  # Specialize pointwise bounds at the source. They can justify a
  # remaining-distance rank just like a guard on the transition itself.
  -> state_bounds
    if @caps.empty?() && @x.ty != TY_BOOL_SINGLETON
      return
    @single.each -> (p)
      candidates = @caps[p.h] || []
      if @x.ty == TY_BOOL_SINGLETON
        th = rule("relation.bool_bound", [mk_lam(@x, p), @x])
        if th != nil
          candidates = candidates + [@d.beta_norm_thm(th)]
      candidates.each -> (th)
        t = th.concl
        if tm_eq(t.a.b, p)
          gap(p, t.b)
          @leaves.each -> (facts)
            if facts.size < 12
              @prover.auto_add_fact(facts, th)

  -> extremum?(t)
    t.tag == :app && t.a.tag == :app && (is_const?(t.a.a, "max") || is_const?(t.a.a, "min"))

  # Split conjunctions before disjunctions. Only the latter need to
  # duplicate the other facts in the branch.
  -> endpoint_conditions(th, strict)
    t = th.concl
    lhs = t.a.b
    rhs = t.b
    cmp = strict ? "lt" : "le"
    if dest_binop(lhs, "max") != nil
      eq = rule("max_" + cmp + "_iff.nat", [lhs.a.b, lhs.b, rhs])
    elsif dest_binop(rhs, "min") != nil
      eq = rule(cmp + "_min_iff.nat", [rhs.a.b, rhs.b, lhs])
    elsif dest_binop(lhs, "min") != nil
      eq = rule("min_" + cmp + "_iff.nat", [lhs.a.b, lhs.b, rhs])
    elsif dest_binop(rhs, "max") != nil
      eq = rule(cmp + "_max_iff.nat", [rhs.a.b, rhs.b, lhs])
    else
      return nil
    if eq == nil || binop_opcode(eq.concl) != OP_EQ || !tm_eq(eq.concl.a.b, t)
      return nil
    @d.iff_mp(eq, th)

  -> conditional?(t)
    t.tag == :app && t.a.tag == :app && t.a.a.tag == :app && t.a.a.a.op == OP_ITE

  # Only inspect live arms. Omega's conversions handle repeated tests,
  # including negative occurrences and conditions inside arithmetic.
  -> conditionals(t, terms)
    if t.tag != :app || (t.search_ops & TERM_PIECEWISE) == 0
      return
    if conditional?(t)
      terms.push(t)
    else
      conditionals(t.a, terms)
      conditionals(t.b, terms)

  # Return a case split to retry under, or the consequence supported
  # by this branch. A false antecedent contributes no constraint.
  -> refine_law(th, cases)
    t = th.concl
    op = binop_opcode(t)
    if op == OP_IMP || flag_update?(t)
      # Orient a flag update so the pre-state is tested first.
      if op == OP_EQ && tm_free_in?(@x, t.b)
        th = @k.sym(th)
        t = th.concl
      test = t.a.b
      neg = dest_unop_op(test, OP_NOT)
      yes = cases.known(test)
      if yes != nil
        return [nil, op == OP_IMP ? @k.mp(th, yes) : @k.eq_mp(th, yes)]
      no = cases.known(neg == nil ? @k.neg_tm(test) : neg)
      if no == nil
        return [@k.excluded_middle(neg == nil ? test : neg), nil]
      if op == OP_IMP
        return [nil, nil]
      if neg != nil
        no = @k.not_intro(test, @k.not_elim(@k.assume(test), no))
      back = @k.eq_mp(@k.sym(th), @k.assume(t.b))
      opposite = @k.not_intro(t.b, @k.not_elim(no, back))
      atom = dest_unop_op(t.b, OP_NOT)
      if atom != nil
        nn = rule("not_not", [atom])
        if nn != nil
          opposite = @k.eq_mp(nn, opposite)
      return [nil, opposite]
    terms = []
    conditionals(t, terms)
    cases.collect(terms)
    if cases.disjunction != nil
      return [cases.disjunction, nil]
    if cases.left.empty?()
      return nil
    [nil, OmegaReduction.new(@k, cases.left).reduce_fact(th)]

  # Keep the proof of each split so replay discharges the very same
  # branch assumptions. The extended budget needs a mode selector
  # in every branch, so stop early when the first leaf lacks guards.
  -> fork(disj, todo, facts, guards, known)
    if @forks >= 15 || (@forks >= 7 && !@guards.empty?() && @guards[0].empty?())
      return nil
    @forks += 1
    a = split(todo + [@k.assume(disj.concl.a.b)], facts.dup, guards.dup, known)
    if a == nil
      return nil
    b = split(todo + [@k.assume(disj.concl.b)], facts, guards, known)
    b == nil ? nil : [disj, a, b]

  -> flag_update?(t)
    binop_opcode(t) == OP_EQ && type_of(t.b) == TY_BOOL_SINGLETON

  # Resolve flag updates before inspecting conditional counter bounds.
  # In either order, P y ↔ ¬P x needs just one decision for both flags.
  -> ordered_laws(todo)
    updates = []
    rest = []
    while !todo.empty?()
      th = todo.pop
      if binop_opcode(th.concl) == OP_AND
        todo.push(@k.conj1(th))
        todo.push(@k.conj2(th))
      elsif flag_update?(th.concl)
        updates.push(th)
      else
        rest.push(th)
    rest + updates

  -> split(todo, facts, guards, known)
    if @refine
      known = known + todo
      cases = OmegaGuards.new(@prover.session, [], known)
      todo = ordered_laws(todo)
    while !todo.empty?()
      th = todo.pop
      t = th.concl
      op = binop_opcode(t)
      if op == OP_AND
        todo.push(@k.conj2(th))
        todo.push(@k.conj1(th))
        next
      if op == OP_OR
        return fork(th, todo, facts, guards, known)
      # An intermediate value can depend on the edge and on the
      # disjunct. Discharge it at this exact node during replay.
      if t.tag == :app && t.a.op == OP_EX && t.b.tag == :lam
        if @locals == nil
          @locals = []
          # Keep source names readable in counterexamples, reserving
          # all free names as well as the endpoints and path states.
          @taken = {}
          (@goal.all_terms + [@x, @y]).each -> (u) tm_free_names_into(u, @taken)
          @choices.each -> (c) tm_free_names_into(c[0], @taken)
          @hints.each -> (hint)
            tm_free_names_into(hint.concl, @taken)
            hint.hyps.each -> (u) tm_free_names_into(u, @taken)
        if @locals.size >= 32
          return nil
        v = mk_var(fresh_name_from_set(t.b.name, @taken), t.b.ty)
        body = tm_instantiate(t.b.b, v, 0)
        @locals.push([v, t, body])
        todo.push(@k.assume(body))
        child = split(todo, facts, guards, known)
        return child == nil ? nil : [th, child, v]
      if op == OP_IMP || flag_update?(t) || (t.search_ops & TERM_PIECEWISE) != 0
        @conditional = true
        if @refine
          result = refine_law(th, cases)
          if result != nil
            if result[0] != nil
              todo.push(th)
              return fork(result[0], todo, facts, guards, known)
            if result[1] != nil
              known.push(result[1])
              cases.remember(result[1])
              todo.push(result[1])
            next
      if (op == OP_LE || op == OP_LT || op == OP_EQ) && type_of(t.b) == TY_NAT_SINGLETON
        if facts.size >= 12
          return nil
        if !@expand && op != OP_EQ && (extremum?(t.a.b) || extremum?(t.b))
          @expandable = true
        elsif @expand && op != OP_EQ
          endpoints = endpoint_conditions(th, op == OP_LT)
          if endpoints != nil
            todo.push(endpoints)
            next
        facts.push(th)
        if op == OP_EQ && (t.b.tag == :lit || t.a.b.tag == :lit)
          if t.b.tag == :lit
            record_guard(guards, t.a.b, t.b.val, th)
          else
            record_guard(guards, t.b, t.a.b.val, th)
        collect(t.a.b)
        collect(t.b)
        if op != OP_EQ
          gap(t.a.b, t.b)
      else
        neg = dest_unop_op(t, OP_NOT)
        record_guard(guards, neg == nil ? t : neg, neg == nil ? 0 : 1, th)
    i = @leaves.size
    @leaves.push(facts)
    @guards.push(guards)
    [nil, i]

  -> combine(tree, proofs)
    th = tree[0]
    if th == nil
      return proofs[tree[1]]
    a = combine(tree[1], proofs)
    if th.concl.a.op == OP_EX
      return @k.choose(tree[2], th, a)
    if !hyps_has?(a.hyps, th.concl.a.b)
      return a
    b = combine(tree[2], proofs)
    if !hyps_has?(b.hyps, th.concl.b)
      return b
    @k.disj_cases(th, a, b)

  -> binary(op, a, b)
    mk_apps(@k.mk_const(op, ty_funs([ty_nat, ty_nat], ty_nat)), [a, b])

  -> remember(list, t)
    if list.size < 8 && !list.any?(-> (old) tm_eq(old, t))
      list.push(t)

  # Store each measure as a term in the pre-state x. A mixed term
  # mentioning both states cannot be the body of a ranking function.
  -> collect(t)
    if @single.size >= 8
      return
    op = binop_opcode(t)
    if op == OP_ADD || op == OP_SUB || op == OP_MUL
      collect(t.a.b)
      collect(t.b)
      if op != OP_SUB && (t.a.b.tag == :lit || t.b.tag == :lit)
        return
    a = tm_free_in?(@x, t)
    b = tm_free_in?(@y, t)
    if a != b && !internal_state?(t) && @prover.auto_small_term?(t, [32])
      remember(@single, b ? tm_subst(t, {@y.vkey => @x}) : t)

  # If a counter grows towards a bound, its remaining distance can
  # decrease. Truncated subtraction is justified by omega at replay.
  -> gap(a, b)
    if internal_state?(a) || internal_state?(b)
      return
    if @gaps.size >= 6 || (!tm_free_in?(@x, a) && !tm_free_in?(@y, a))
      return
    if (tm_free_in?(@x, a) && tm_free_in?(@y, b)) || (tm_free_in?(@y, a) && tm_free_in?(@x, b))
      return
    if @prover.auto_small_term?(a, [16]) && @prover.auto_small_term?(b, [16])
      dist = tm_subst(binary("-", b, a), {@y.vkey => @x})
      if !tm_eq(dist.a.b, dist.b)
        remember(@gaps, dist)

  -> comparison(op, term)
    @prover.mk_cmp_tm(op, ty_nat, tm_subst(term, {@x.vkey => @y}), term)

  -> prove_bound(t, facts)
    match = facts.find(-> (th) tm_eq(th.concl, t))
    if match != nil || facts.empty?() || @budget <= 0
      return match
    @budget -= 1
    begin
      @prover.omega_proof(Goal.new([], [], t), facts)
    rescue unsupported
      nil

  # Match constant offsets on either side of an update. Limit the
  # magnitude so their signed difference fits in the i32 table.
  -> offset(t)
    if binop_opcode(t) == OP_ADD
      if t.b.tag == :lit && t.b.val <= 1000000
        return [t.a.b, t.b.val]
      if t.a.b.tag == :lit && t.a.b.val <= 1000000
        return [t.b, t.a.b.val]
    [t, 0]

  # Branches usually contain only new-to-old comparisons. In that
  # case no two edges compose. An equality also supplies a reverse edge.
  -> chain_candidate?(facts)
    if facts.size < 2
      return false
    facts.each -> (th)
      t = th.concl
      if t.a.b.tag == :lit || t.b.tag == :lit
        next
      if binop_opcode(t) == OP_EQ || !tm_free_in?(@y, t.a.b) || !tm_free_in?(@x, t.b) ||
          tm_free_in?(@x, t.a.b) || tm_free_in?(@y, t.b)
        return true
    false

  -> chain_vertex(terms, t)
    i = 0
    while i < terms.size
      if tm_eq(t, terms[i])
        return i
      i += 1
    terms.push(t)
    i

  # A path records the signed, one-based source of each comparison.
  # Negative coefficients are used only for reversed equalities.
  -> chain_proof(facts, path, target)
    used = []
    coeffs = []
    path.each -> (src)
      used.push(facts[(src < 0 ? -src : src) - 1])
      coeffs.push(src < 0 ? Q_NEG_ONE : Q_ONE)
    if target != nil
      return replay(target, used, coeffs)
    begin
      @k.farkas(@prover.integer_strengthen(used, ty_nat), coeffs)
    rescue unsupported
      nil

  # Close at most twelve comparisons in one leaf. A path from i to
  # j of cost d establishes i ≤ j + d. Keep witnesses and intermediate
  # states inside the paths, never in the proposed measure.
  -> chain_bounds(facts)
    terms = []
    edges = []
    facts.each_with_index -> (th, i)
      t = th.concl
      if t.a.b.tag == :lit || t.b.tag == :lit
        next
      lhs = offset(t.a.b)
      rhs = offset(t.b)
      a = chain_vertex(terms, lhs[0])
      b = chain_vertex(terms, rhs[0])
      op = binop_opcode(t)
      delta = rhs[1] - lhs[1] - (op == OP_LT ? 1 : 0)
      edges.push([a, b, delta, i + 1])
      if op == OP_EQ
        edges.push([b, a, -delta, -(i + 1)])
    n = terms.size
    paths = Array.new(n * n)
    costs = i32[n * n]
    edges.each -> (e)
      slot = e[0] * n + e[1]
      if e[0] == e[1] && e[2] < 0
        return chain_proof(facts, [e[3]], nil)
      if paths[slot] == nil || e[2] < costs[slot]
        costs[slot] = e[2]
        paths[slot] = [e[3]]
    k = 0
    while k < n
      i = 0
      while i < n
        left = i * n + k
        if paths[left] != nil && i != k
          j = 0
          while j < n
            right = k * n + j
            if paths[right] != nil && j != k
              slot = i * n + j
              cost = costs[left] + costs[right]
              if i == j && cost < 0
                return chain_proof(facts, paths[left] + paths[right], nil)
              if paths[slot] == nil || cost < costs[slot]
                costs[slot] = cost
                paths[slot] = paths[left] + paths[right]
            j += 1
        i += 1
      k += 1
    limit = facts.size + 12
    terms.each_with_index -> (post, i)
      if !mode_counter?(post, @y, @x)
        next
      terms.each_with_index -> (pre, j)
        slot = i * n + j
        path = paths[slot]
        if path == nil || path.size < 2 || !mode_counter?(pre, @x, @y)
          next
        delta = costs[slot]
        if delta > 1000000 || delta < -1000000
          next
        lhs = delta < 0 ? binary("+", post, mk_nat(-delta)) : post
        rhs = delta > 0 ? binary("+", pre, mk_nat(delta)) : pre
        bound = chain_proof(facts, path, @prover.mk_cmp_tm("≤", ty_nat, lhs, rhs))
        if bound != nil
          facts.push(bound)
          if facts.size >= limit
            return nil
    nil

  # Keep the tightest bound for each counter on each branch. A signed,
  # one-based index identifies its theorem and the orientation of an
  # equality. Missing bounds forbid using that counter in a weighted
  # sum. Extra guards may still help omega or a lexicographic proof.
  -> translations
    n = @single.size
    after = @single.map -> (p) tm_subst(p, {@x.vkey => @y})
    size = n * @leaves.size
    @deltas = i32[size]
    @sources = i32[size]
    # Only skip arithmetic fallback for independent counters. For
    # example a bound on p + q and a separate bound on p can imply a
    # bound on q even when the corresponding column is missing.
    @independent = @single.all?(-> (t) tm_eq(t, @x) || (t.tag == :app && t.a.tag == :var && tm_eq(t.b, @x)))
    @plain_updates = @independent
    @cross = []
    @complete = true
    @available = i32[@leaves.size]
    @leaves.each_with_index -> (facts, branch)
      base = branch * n
      seen = 0
      index = 0
      facts.each -> (th)
        index += 1
        op = binop_opcode(th.concl)
        a = offset(th.concl.a.b)
        b = offset(th.concl.b)
        reverse = op == OP_EQ && tm_free_in?(@x, a[0])
        if reverse
          tmp = a
          a = b
          b = tmp
        i = 0
        while i < n && !tm_eq(@single[i], b[0])
          i += 1
        if i == n
          @plain_updates = false
          next
        delta = b[1] - a[1] - (op == OP_LT ? 1 : 0)
        if !tm_eq(after[i], a[0])
          @plain_updates = false
          j = 0
          while j < n && !tm_eq(after[j], a[0])
            j += 1
          if j < n
            @cross.push([branch, j, i, delta, reverse ? -index : index])
          next
        seen = seen | (1 << i)
        k = base + i
        if @sources[k] != 0
          @plain_updates = false
          if @deltas[k] <= delta
            next
        @sources[k] = reverse ? -index : index
        @deltas[k] = delta
      @available[branch] = seen
      if seen != (1 << n) - 1
        @complete = false

  # A coordinate must be bounded on every branch still in play.
  # Prefer a single counter. Once it drops, the other counters may
  # reset on that branch, so the next coordinate has fewer constraints.
  -> linear_stage(branches, partial)
    n = @single.size
    active = (1 << n) - 1
    branches.each -> (i) active = active & @available[i]
    if active == 0
      return nil
    best = 0
    column = nil
    j = 0
    while j < n
      if (active & (1 << j)) != 0
        decreases = 0
        branches.each -> (i)
          change = @deltas[i * n + j]
          if change > 0
            decreases = -1
            break
          if change < 0
            decreases += 1
        if decreases > best
          column = j
          best = decreases
      j += 1
    one = (active & (active - 1)) == 0
    if best == branches.size || (partial && best > 0 && (one || @orders == nil))
      weights = Array.new(n, 0)
      weights[column] = 1
    else
      if one
        return nil
      weights = weighted(branches, active, partial)
      if weights == nil
        return nil
    certify(weights, branches, partial)

  -> weighted(branches, active, partial)
    n = @single.size
    m = branches.size
    nv = partial ? n + 3 * m : n + m
    drops = []
    i = 0
    while i < m
      row = Array.new(nv, Q_ZERO)
      negative = false
      j = 0
      while j < n
        if (active & (1 << j)) != 0
          delta = @deltas[branches[i] * n + j]
          if delta < 0
            negative = true
          row[j] = q_pair(-delta, 1)
        j += 1
      if !negative && !partial
        return nil
      drops.push(row)
      i += 1
    solution = solve_weights(n, drops, [], partial)
    solution == nil ? nil : solution[0]

  # For each active branch let d bound the change of the counters.
  # A scalar rank needs -d·w >= 1 everywhere. A lexicographic coordinate
  # only needs nonnegative decreases with at least one strict decrease.
  # Maximize the sum of decreases capped at 1. Feasible weights can
  # be added and rescaled, so every branch that can drop at this level
  # drops together. This matters when the requested tuple has few slots.
  -> solve_weights(n, drops, rows, partial)
    m = drops.size
    nv = drops[0].size
    cost = Array.new(nv, Q_ZERO)
    rhs = Array.new(rows.size, Q_ZERO)
    i = 0
    while i < m
      row = drops[i]
      row[n + i] = Q_NEG_ONE
      if partial
        # -d·w = surplus + gain, gain + unused = 1.
        gain = n + m + i
        row[gain] = Q_NEG_ONE
        cap = Array.new(nv, Q_ZERO)
        cap[gain] = Q_ONE
        cap[gain + m] = Q_ONE
        rows.push(cap)
        rhs.push(Q_ONE)
        cost[gain] = Q_NEG_ONE
      rows.push(row)
      rhs.push(partial ? Q_ZERO : Q_ONE)
      i += 1
    if !partial
      i = 0
      while i < n
        cost[i] = Q_ONE
        i += 1
    result = simplex_min(rows, rhs, cost, nv)
    if result == nil || (partial && result[1][0] == 0)
      return nil
    weights = result[0]
    den = 1
    i = 0
    while i < n
      q = weights[i][1]
      den = zmul(den / int_gcd(den, q), q)
      i += 1
    integers = []
    i = 0
    while i < n
      w = weights[i]
      integers.push(zmul(w[0], den / w[1]))
      i += 1
    [integers, weights, q_pair(den, 1)]

  # Save only state-local tests. Keep their proofs with their branch:
  # the value of a flag in one alternative says nothing about another.
  -> record_guard(guards, t, label, th)
    if guards.size >= 16 || t.tag != :app || t == @edge || internal_state?(t)
      return
    pre = tm_free_in?(@x, t)
    post = tm_free_in?(@y, t)
    if pre != post && @prover.auto_small_term?(t, [32])
      key = post ? tm_subst(t, {@y.vkey => @x}) : t
      guards.push([key, post, label, th])

  # A selector must determine both endpoints of every live branch.
  # For a flag, label 0 means true. For a natural, each observed
  # literal gets a case and the final case is the default.
  -> mode_table(branches, key)
    numeric = type_of(key) == TY_NAT_SINGLETON
    labels = numeric ? [] : [0, 1]
    pairs = Array.new(@leaves.size)
    seen = 0
    branches.each -> (b)
      pair = []
      [false, true].each -> (post)
        g = @guards[b].find(-> (item) item[1] == post && tm_eq(item[0], key))
        if g == nil
          return nil
        i = 0
        while i < labels.size && labels[i] != g[2]
          i += 1
        if i == labels.size
          if i >= 8
            return nil
          labels.push(g[2])
        seen = seen | (1 << i)
        pair.push([i, g[3]])
      pairs[b] = pair
    if (seen & (seen - 1)) == 0
      return nil
    RankingModes.new(@k, key, labels, pairs)

  -> mode_stage(branches, partial)
    tried = []
    @guards[branches[0]].each -> (g)
      if !g[1] && !tried.any?(-> (t) tm_eq(t, g[0]))
        tried.push(g[0])
        modes = mode_table(branches, g[0])
        if modes != nil
          options = mode_options(branches, modes)
          stage = nil
          if options != nil
            stage = choose_edges(branches, modes, options, Array.new(branches.size), Array.new(modes.labels.size), [128])
          if stage == nil
            stage = mode_phases(branches, modes, partial)
          if stage == nil
            if @law != nil && @length == nil && model_selector?(modes.selector)
              check_reset_cycles(branches, modes)
            if options != nil
              stage = mode_extrema(branches, modes, options, partial)
          if stage == nil && branches.size <= 8
            stage = affine_stage(branches, partial, modes)
          if stage != nil
            return stage
    nil

  # A mode can reach itself and all successors of its successors.
  # Along an edge this mask can only lose bits. It strictly decreases
  # precisely when the destination has no path back. Such handoffs
  # can reset all counters. Only edges within a component remain.
  -> mode_phases(branches, modes, partial)
    n = modes.labels.size
    reach = i32[n]
    i = 0
    while i < n
      reach[i] = 1 << i
      i += 1
    branches.each -> (b)
      pair = modes.pairs[b]
      src = pair[0][0]
      reach[src] = reach[src] | (1 << pair[1][0])
    k = 0
    while k < n
      i = 0
      while i < n
        if (reach[i] & (1 << k)) != 0
          reach[i] = reach[i] | reach[k]
        i += 1
      k += 1
    drops = 0
    branches.each -> (b)
      pair = modes.pairs[b]
      if reach[pair[0][0]] != reach[pair[1][0]]
        drops += 1
    if drops == 0 || (!partial && drops < branches.size)
      return nil
    pieces = []
    i = 0
    while i < n
      pieces.push(mk_nat(reach[i]))
      i += 1
    term = conditional_term(modes.tests, pieces)
    proofs = Array.new(@leaves.size)
    branches.each -> (b)
      pair = modes.pairs[b]
      strict = reach[pair[0][0]] != reach[pair[1][0]]
      proofs[b] = replay_mode(term, modes, b, strict, [], [])
      if proofs[b] == nil
        return nil
    [term, proofs]

  # Try a single counter per mode first. If no choice covers every
  # edge, retain the same bounds for a maximum or minimum per mode.
  -> mode_options(branches, modes)
    options = []
    branches.each -> (b)
      pair = modes.pairs[b]
      src = pair[0][0]
      dst = pair[1][0]
      choices = []
      @leaves[b].each_with_index -> (th, j)
        t = th.concl
        reverse = binop_opcode(t) == OP_EQ && tm_free_in?(@x, t.a.b)
        lhs = offset(reverse ? t.b : t.a.b)
        rhs = offset(reverse ? t.a.b : t.b)
        if !mode_counter?(rhs[0], @x, @y) || !mode_counter?(lhs[0], @y, @x)
          next
        post = tm_subst(lhs[0], {@y.vkey => @x})
        delta = rhs[1] - lhs[1] - (binop_opcode(t) == OP_LT ? 1 : 0)
        source = reverse ? -(j + 1) : j + 1
        old = choices.find(-> (e) tm_eq(e[4], rhs[0]) && tm_eq(e[5], post))
        if old == nil
          choices.push([src, dst, delta, source, rhs[0], post])
        elsif delta < old[2]
          old[2] = delta
          old[3] = source
      if choices.empty?()
        return nil
      options.push(choices)
    options

  # Prefer the most constrained edge. Restore both endpoint bindings
  # on backtracking, including the case where they are the same mode.
  -> choose_edges(branches, modes, options, edges, active, fuel)
    if fuel[0] <= 0
      return nil
    fuel[0] -= 1
    pick = nil
    best = nil
    options.each_with_index -> (choices, j)
      if edges[j] != nil || (best != nil && best.size == 1)
        next
      viable = choices.select -> (e)
        (e[0] != e[1] || tm_eq(e[4], e[5])) &&
          (active[e[0]] == nil || tm_eq(active[e[0]], e[4])) &&
          (active[e[1]] == nil || tm_eq(active[e[1]], e[5]))
      if viable.empty?()
        return nil
      if best == nil || viable.size < best.size
        pick = j
        best = viable
    if pick == nil
      return rank_edges(branches, modes, edges, active)
    best.each -> (e)
      before = active[e[0]]
      after = active[e[1]]
      active[e[0]] = e[4]
      active[e[1]] = e[5]
      edges[pick] = e
      stage = choose_edges(branches, modes, options, edges, active, fuel)
      if stage != nil
        return stage
      active[e[0]] = before
      active[e[1]] = after
      edges[pick] = nil
    nil

  # Scale by the number of modes. Every negative simple cycle then
  # pays for a strict decrease on all of its edges.
  -> rank_edges(branches, modes, edges, active)
    count = modes.labels.size
    shifts = i32[count]
    next_edge = Array.new(count)
    round = 0
    while round < count
      changed = nil
      edges.each -> (edge)
        need = shifts[edge[1]] + count * edge[2] + 1
        if need > shifts[edge[0]]
          shifts[edge[0]] = need
          next_edge[edge[0]] = edge
          changed = edge[0]
      if changed == nil
        break
      round += 1
    if round == count
      if @law != nil && @length == nil
        check_mode_cycle(modes, next_edge, changed)
      return nil
    pieces = []
    i = 0
    while i < count
      value = scale(active[i], count)
      pieces.push(shifts[i] > 0 ? binary("+", value, mk_nat(shifts[i])) : value)
      i += 1
    term = conditional_term(modes.tests, pieces)
    proofs = Array.new(@leaves.size)
    branches.each_with_index -> (b, j)
      src = edges[j][3]
      given = @leaves[b][(src < 0 ? -src : src) - 1]
      proofs[b] = replay_mode(term, modes, b, true, [given], [q_pair(src < 0 ? -count : count, 1)])
      if proofs[b] == nil
        return nil
    [term, proofs]

  # Each location needs only its own counter. Do not charge inactive
  # locations against the eight columns of the general affine search.
  -> mode_counter?(t, state, other)
    tm_free_in?(state, t) && !tm_free_in?(other, t) && !internal_state?(t) && @prover.auto_small_term?(t, [32])

  -> model_selector?(key)
    key.a.tag == :var && tm_eq(key.b, @x) && (@x.ty.tag == :v || @x.ty == TY_NAT_SINGLETON)

  # Follow the improving edges into a cycle. Give each state a
  # separate point and all its counters the same height. A candidate
  # diagnostic must satisfy the original law, including every guard.
  -> check_mode_cycle(modes, next_edge, start)
    if !model_selector?(modes.selector)
      return
    seen = {}
    walk = []
    v = start
    while !seen.has_key?(v)
      e = next_edge[v]
      if e == nil
        return
      seen[v] = walk.size
      walk.push(e)
      v = e[1]
    cycle = arr_sub(walk, seen[v], walk.size - seen[v])
    height = 0
    low = 0
    points = []
    cycle.each -> (e)
      points.push([modes.labels[e[0]], height])
      height += e[2]
      if height < low
        low = height
    if height < 0
      return
    points.each -> (point) point[1] -= low
    report_mode_cycle(modes.selector, points, [])

  # Number counters once for the whole graph, including those that
  # only occur on an alternative edge. Their zero defaults must also
  # appear in the reported assignment. The low bit marks a successor.
  -> reset_vertex(t, selector, vars)
    if t.tag == :var && @locals != nil && @locals.any?(-> (c) tm_eq(c[0], t))
      variable = t
      post = false
    elsif t.tag == :app && t.a.tag == :var && (selector == nil || !tm_eq(t.a, selector))
      variable = t.a
      post = tm_eq(t.b, @y)
      if !post && !tm_eq(t.b, @x)
        return nil
    else
      return nil
    j = 0
    while j < vars.size && !tm_eq(vars[j], variable)
      j += 1
    if j == vars.size
      vars.push(variable)
    2 * j + (post ? 1 : 0)

  -> reset_bounds(facts, selector, vars)
    bounds = []
    facts.each -> (th)
      t = th.concl
      lhs = offset(t.a.b)
      rhs = offset(t.b)
      u = reset_vertex(lhs[0], selector, vars)
      v = reset_vertex(rhs[0], selector, vars)
      if vars.size > 24
        return nil
      if u == nil || v == nil
        next
      op = binop_opcode(t)
      delta = rhs[1] - lhs[1] - (op == OP_LT ? 1 : 0)
      bounds.push([u, v, delta])
      if op == OP_EQ
        bounds.push([v, u, -delta])
    bounds

  # A self-loop realizes every stride at once. Require a comparison
  # for every hypothesis, including any ordinary one-step laws.
  -> check_stride_loop(single, direct, context)
    @locals = nil
    budget = [640]
    facts = arr_sub(single, 1, single.size - 1)
    direct.each -> (group) facts = facts + group[2]
    # A pointwise cap has only one binder. Check its original
    # inequality on the same assignment as all transition laws.
    if facts.size < context.size
      context.each -> (th)
        q = dest_unop_op(th.concl, OP_ALL)
        if q != nil && q.tag == :lam && ty_eq(q.ty, @x.ty) && binop_opcode(q.b) == OP_LE
          facts.push(@k.spec(@x, th))
    if facts.size != context.size
      return
    law = nil
    facts.each -> (th)
      t = th.concl
      if !@prover.auto_small_term?(t, budget)
        return
      op = binop_opcode(t)
      if (op != OP_LE && op != OP_LT && op != OP_EQ) || type_of(t.b) != TY_NAT_SINGLETON
        return
      law = law == nil ? t : @k.bin("∧", law, t)
    check_local_loop(facts, law)

  # Collapse the two endpoints to one point. A feasible assignment
  # is only a candidate until it satisfies the entire transition law.
  -> check_local_loop(facts, law)
    vars = []
    edges = reset_bounds(facts, nil, vars)
    if edges == nil || vars.empty?()
      return
    values = loop_heights(vars.size, edges.map(-> (e) [e[0] >> 1, e[1] >> 1, e[2]]))
    if values == nil
      return
    point = {:counter => 0}
    vars.each_with_index -> (v, i) point[v.vkey] = values[i]
    if loop_model?(law, [point, point])
      names = vars.map(-> (v) v.name + " = " + point[v.vkey].to_s)
      @prover.fail("auto failed\n  counterexample: self-loop with " + names.join(", "))

  # Extract bounds once. Start each simple cycle at its lowest mode
  # index to avoid revisiting the same cycle under rotation.
  -> check_reset_cycles(branches, modes)
    vars = []
    outgoing = modes.labels.map(-> (label) [])
    branches.each -> (b)
      pair = modes.pairs[b]
      bounds = reset_bounds(@leaves[b], modes.selector.a, vars)
      if bounds == nil
        return
      outgoing[pair[0][0]].push([pair[0][0], pair[1][0], bounds])
    i = 0
    while i < outgoing.size
      reset_walk(modes, vars, outgoing, i, i, 1 << i, [])
      i += 1

  -> reset_walk(modes, vars, outgoing, start, v, seen, path)
    outgoing[v].each -> (edge)
      dst = edge[1]
      if dst == start
        reset_model(modes, vars, path + [edge])
      elsif dst > start && (seen & (1 << dst)) == 0
        reset_walk(modes, vars, outgoing, start, dst, seen | (1 << dst), path + [edge])

  # One variable for each (counter, position). The last successor
  # refers to position zero, so a solution closes the entire walk.
  -> reset_position(v, i, n)
    (v >> 1) * n + (i + (v & 1)) % n

  -> cycle_values(rows, count)
    n = rows.size
    bounds = []
    rows.each_with_index -> (row, i)
      row.each -> (e)
        bounds.push([reset_position(e[0], i, n), reset_position(e[1], i, n), e[2]])
    loop_heights(count * n, bounds)

  # A proposed sequence of alternatives can repeat only if the last
  # state connects back to the first. Recheck the original law at each
  # step, including all conditions omitted from the difference bounds.
  -> check_counter_cycle(word)
    if @law == nil || @length != nil || @locals != nil || word.empty?() || word.size > 32 ||
        (@x.ty.tag != :v && @x.ty != TY_NAT_SINGLETON)
      return
    vars = []
    rows = []
    word.each -> (b)
      row = reset_bounds(@leaves[b], nil, vars)
      if row == nil
        return
      rows.push(row)
    if vars.empty?()
      return
    values = cycle_values(rows, vars.size)
    if values == nil
      return
    if word.any?(-> (b) !@guards[b].empty?())
      check_flag_cycle(word, vars, values)
    points = []
    word.each_with_index -> (b, i)
      point = {:counter => 0}
      vars.each_with_index -> (v, j) point[v.vkey] = values[j * word.size + i]
      points.push(point)
    if !valid_cycle?(points)
      return
    labels = vars.map(-> (v) v.name)
    path = points.map -> (point)
      "(" + vars.map(-> (v) point[v.vkey].to_s).join(", ") + ")"
    path.push(path[0])
    @prover.fail("auto failed\n  counterexample: cycle (" + labels.join(", ") + ") = " + path.join(" → "))

  # A guard need not specify both endpoints. A flag on the successor
  # and a flag on the next source constrain the same point, including
  # the wraparound. Only try a default where neither imposes a value.
  -> check_flag_cycle(word, vars, values)
    key = nil
    flags = Array.new(word.size)
    word.each_with_index -> (b, i)
      @guards[b].each -> (g)
        if type_of(g[0]) != TY_BOOL_SINGLETON || !model_selector?(g[0]) || (key != nil && !tm_eq(g[0], key))
          return
        key = g[0]
        pos = g[1] ? (i + 1) % word.size : i
        if flags[pos] != nil && flags[pos] != g[2]
          return
        flags[pos] = g[2]
    points = []
    flags.each_with_index -> (flag, i)
      point = [flag == nil ? 0 : flag]
      vars.each_with_index -> (v, j) point.push(values[j * word.size + i])
      points.push(point)
    report_mode_cycle(key, points, vars)

  -> valid_cycle?(points)
    points.each_with_index -> (point, i)
      if !loop_model?(@law, [point, points[(i + 1) % points.size]])
        return false
    true

  -> reset_model(modes, vars, cycle)
    n = cycle.size
    values = cycle_values(cycle.map(-> (edge) edge[2]), vars.size)
    if values == nil
      return
    points = []
    cycle.each_with_index -> (edge, i)
      point = [modes.labels[edge[0]]]
      vars.each_with_index -> (v, j) point.push(values[j * n + i])
      if vars.empty?()
        point.push(0)
      points.push(point)
    report_mode_cycle(modes.selector, points, vars)

  # Both model searches must satisfy the original law, even when
  # some of its guards or comparisons did not enter the relaxation.
  -> report_mode_cycle(key, points, vars)
    model = points.map -> (p)
      point = {key.a.vkey => p[0], :counter => vars.empty?() ? p[1] : 0}
      vars.each_with_index -> (v, j) point[v.vkey] = p[j + 1]
      point
    if !valid_cycle?(model)
      return
    points.push(points[0])
    path = points.map -> (point)
      label = type_of(key) == TY_NAT_SINGLETON ? point[0].to_s : (point[0] == 0 ? "true" : "false")
      values = arr_sub(point, 1, point.size - 1).map(-> (v) v.to_s)
      "(" + label + ", " + values.join(", ") + ")"
    names = vars.empty?() ? "counters" : vars.map(-> (v) v.name).join(", ")
    @prover.fail("auto failed\n  counterexample: cycle (" + key.a.name + ", " + names + ") = " + path.join(" → "))

  # Give each mode its own weights and intercept. Only the source
  # and destination contribute to this branch's polynomial identity.
  -> mode_columns(matrix, nv, pair, ctx)
    width = @single.size + 1
    src = pair[0][0] * width
    dst = pair[1][0] * width
    zero = mk_nat(0)
    j = 0
    @single.each -> (p)
      post = tm_subst(p, {@x.vkey => @y})
      old = difference(p, src == dst ? post : zero, ctx)
      if old == nil
        return false
      put_column(matrix, nv, src + j, old, false)
      if src != dst
        put_column(matrix, nv, dst + j, difference(post, zero, ctx), true)
      j += 1
    if src != dst
      matrix[0][src + j] = Q_ONE
      matrix[0][dst + j] = Q_NEG_ONE
    true

  -> mode_term(tests, weights)
    width = @single.size + 1
    pieces = []
    i = 0
    while i <= tests.size
      base = i * width
      value = weighted_term(weights, base)
      shift = weights[base + @single.size]
      if value == nil
        value = mk_nat(shift)
      elsif shift > 0
        value = binary("+", value, mk_nat(shift))
      pieces.push(value)
      i += 1
    conditional_term(tests, pieces)

  -> conditional_term(tests, pieces)
    ite = @k.mk_const("ite", ty_funs([ty_bool, ty_nat, ty_nat], ty_nat))
    i = tests.size
    term = pieces[i]
    while i > 0
      i -= 1
      term = mk_apps(ite, [tests[i], pieces[i], term])
    term

  # Prove the exact selected expression at one endpoint. A known
  # numeric label rules out earlier cases by literal evaluation.
  -> select_mode(term, endpoint, count)
    selected = endpoint[0]
    given = endpoint[1]
    if binop_opcode(given.concl) == OP_EQ && given.concl.a.b.tag == :lit
      given = @k.sym(given)
    eq = nil
    i = 0
    while i < count && i <= selected
      test = term.a.a.b
      yes = i == selected
      guard = given
      if !yes && binop_opcode(given.concl) == OP_EQ
        clash = @k.trans(@k.sym(given), @k.assume(test))
        absurd = @k.eq_mp(@k.compute(clash.concl), clash)
        guard = @k.not_intro(test, absurd)
      choice = rule(yes ? "if_pos" : "if_neg", [test, term.a.b, term.b])
      step = apply_step(choice, guard)
      if step == nil
        return nil
      eq = eq == nil ? step : @k.trans(eq, step)
      term = step.concl.b
      i += 1
    eq

  -> mode_conversion(term, modes, b, strict)
    target = comparison(strict ? "<" : "≤", term)
    pair = modes.pairs[b]
    lhs = select_mode(target.a.b, pair[1], modes.tests.size)
    rhs = select_mode(target.b, pair[0], modes.tests.size)
    if lhs == nil || rhs == nil
      return nil
    @k.mk_comb(@d.ap_term(target.a.a, lhs), rhs)

  -> replay_mode(term, modes, b, strict, used, coeffs)
    rewrite = mode_conversion(term, modes, b, strict)
    if rewrite == nil
      return nil
    bound = rewrite.concl.b
    if bound.a.b.tag == :lit && bound.b.tag == :lit
      # Control flow alone can settle this branch. Evaluate the
      # selected labels directly, without an arithmetic certificate.
      eq = @k.compute(bound)
      if eq.concl.b.op != OP_TRUE
        return nil
      proof = @d.eqt_elim(eq)
    else
      proof = replay(bound, used, coeffs)
    proof == nil ? nil : @k.eq_mp(@k.sym(rewrite), proof)

  # A complete table of modes is unnecessary when each step either
  # starts inside a region or ends outside it. Use the actual premise
  # on the former steps and prove the exclusion on every other step.
  -> guard_exit(test, facts, guards)
    atom = dest_unop_op(test, OP_NOT)
    neg = @k.neg_tm(test)
    guards.each -> (g)
      t = g[3].concl
      if atom != nil && tm_eq(t, atom)
        return @k.not_intro(test, @k.not_elim(@k.assume(test), g[3]))
      if tm_eq(t, neg)
        return g[3]
    if !cmp_rel?(test) || type_of(test.b) != TY_NAT_SINGLETON
      return nil
    prove_bound(neg, facts)

  -> guarded_inputs(branches, test)
    after = tm_subst(test, {@x.vkey => @y})
    inside = Array.new(@leaves.size)
    outside = Array.new(@leaves.size)
    branches.each -> (b)
      known = @leaves[b].find(-> (th) tm_eq(th.concl, test))
      if known == nil
        g = @guards[b].find(-> (item) tm_eq(item[3].concl, test))
        if g != nil
          known = g[3]
      inside[b] = known
      outside[b] = guard_exit(after, @leaves[b], @guards[b])
      if known == nil && outside[b] == nil
        return nil
    if branches.all?(-> (b) outside[b] == nil)
      return nil
    # Counters used only outside this region need no conditional copy.
    # A region with only exit steps can still spend its reserved unit.
    counters = @single.select -> (p)
      post = tm_subst(p, {@x.vkey => @y})
      branches.any? -> (b)
        inside[b] != nil && @leaves[b].any?(-> (th) tm_contains?(th.concl, p) || tm_contains?(th.concl, post))
    if counters.empty?()
      counters.push(mk_nat(0))
    bounds = Array.new(@leaves.size)
    branches.each -> (b)
      bounds[b] = []
      counters.each -> (p)
        args = [test, after, p, tm_subst(p, {@x.vkey => @y})]
        if inside[b] != nil
          th = apply_step(rule("relation.guarded_change", args), inside[b])
          if th == nil
            return nil
          bounds[b].push(th)
        if outside[b] != nil
          # On a definite exit we can spend the reserved unit even
          # when the underlying counter increases without bound.
          if inside[b] != nil
            step = apply_step(rule("relation.guarded_leave", args), inside[b])
          else
            step = rule("relation.guarded_exit", args)
          th = apply_step(step, outside[b])
          if th == nil
            return nil
          bounds[b].push(th)
    terms = counters.map(-> (p) conditional_term([test], [binary("+", p, mk_nat(1)), mk_nat(0)]))
    [terms, bounds]

  # Add conditional counters to the same affine program as ordinary
  # ones. Replay uses the proved bounds, including the guard on each
  # branch. Keep the original leaves intact for subsequent coordinates.
  -> guarded_stage(branches, partial)
    if branches.size < 2 || @single.empty?()
      return nil
    tried = []
    combined = nil
    count = 0
    branches.each -> (b)
      candidates = @leaves[b] + @guards[b].map(-> (g) g[3])
      candidates.each -> (th)
        t = th.concl
        if tried.size >= 4
          break
        if !mode_counter?(t, @x, @y) || tried.any?(-> (old) tm_eq(old, t))
          next
        tried.push(t)
        guarded = guarded_inputs(branches, t)
        if guarded != nil
          stage = affine_stage(branches, partial, nil, guarded)
          if stage != nil
            return stage
          count += 1
          if combined == nil
            combined = guarded
          else
            combined[0] = combined[0] + guarded[0]
            branches.each -> (i) combined[1][i] = combined[1][i] + guarded[1][i]
    # A scalar witness may need several resources with independent
    # guards. Try their union once under the same affine size limits.
    if count > 1
      return affine_stage(branches, partial, nil, combined)
    nil

  # With variable transfers there need not be a constant bound on
  # any one counter's change. Solve for the measure and the branch
  # certificates together. For each branch, match coefficients in
  #   rank(x) - rank(y) - Σ multiplier[k] * fact[k] = drop.
  # An inequality needs a nonnegative multiplier. An equation gets
  # two columns whose difference can have either sign.
  -> affine_stage(branches, partial, modes = nil, guarded = nil)
    counters = guarded == nil ? @single : @single + guarded[0]
    n = modes == nil ? counters.size + @gaps.size : (modes.labels.size) * (1 + @single.size)
    if n < 2
      return nil
    m = branches.size
    first = n + (partial ? 3 : 1) * m
    nv = first
    inputs = []
    branches.each -> (b)
      facts = @leaves[b]
      if modes != nil
        pair = modes.pairs[b]
        facts = facts.select(-> (th) th != pair[0][1] && th != pair[1][1])
      elsif guarded != nil
        facts = facts + guarded[1][b]
      facts = @prover.integer_strengthen(facts, ty_nat)
      facts = facts + @prover.nat_nonneg(facts)
      facts.each -> (th)
        nv += binop_opcode(th.concl) == OP_EQ ? 2 : 1
      inputs.push(facts)
    if nv > 96
      return nil
    ctx = RingCtx.new("nat")
    changes = modes == nil ? affine_changes(ctx, counters) : nil
    if modes == nil && changes == nil
      return nil
    rows = []
    drops = []
    scalable = modes == nil && @gaps.empty?()
    col = first
    inputs.each -> (facts)
      matrix = {0 => Array.new(nv, Q_ZERO)}
      if modes != nil
        pair = modes.pairs[branches[drops.size]]
        if !mode_columns(matrix, nv, pair, ctx)
          return nil
      else
        j = 0
        changes.each -> (poly)
          put_column(matrix, nv, j, poly, false)
          j += 1
      facts.each -> (th)
        t = th.concl
        poly = difference(t.b, t.a.b, ctx)
        if poly == nil
          return nil
        c = (poly[0] || Q_ZERO)[0]
        if c > 0 || (binop_opcode(t) == OP_EQ && c != 0) || binop_opcode(t) == OP_LT
          scalable = false
        put_column(matrix, nv, col, poly, true)
        col += 1
        if binop_opcode(t) == OP_EQ
          put_column(matrix, nv, col, poly, false)
          col += 1
      drops.push(matrix[0])
      matrix.each -> (atom, row)
        if atom != 0
          rows.push(row)
      if rows.size > 64
        return nil
    constraints = rows.size
    solution = solve_weights(n, drops, rows, partial)
    if solution == nil
      # For homogeneous updates and nonnegative lower bounds a
      # rational counterexample scales to a natural one. The bounded
      # scalar guesses offer no extra integer rounding in this case.
      # This prunes retries only. A simplex miss never proves a goal.
      if scalable && independent_atoms?(ctx)
        @retry_arithmetic = false
      return nil
    stage = replay_affine(branches, partial, inputs, solution, first, modes, counters)
    if stage != nil || modes != nil || @gaps.empty?()
      return stage
    # A signed combination can decrease formally while already below
    # zero on a strict branch. If replay failed with a gap, try once
    # with all gap weights constrained to sum to zero. Reuse the same
    # coefficient rows, omitting the drop rows added by solve_weights.
    row = Array.new(nv, Q_ZERO)
    used = false
    j = counters.size
    while j < n
      row[j] = Q_ONE
      if solution[0][j] != 0
        used = true
      j += 1
    if !used
      return nil
    retry_rows = arr_sub(rows, 0, constraints)
    retry_rows.push(row)
    solution = solve_weights(n, drops, retry_rows, partial)
    if solution == nil
      return nil
    replay_affine(branches, partial, inputs, solution, first, modes, counters)

  -> affine_changes(ctx, counters)
    changes = []
    counters.each -> (term)
      after = tm_subst(term, {@x.vkey => @y})
      poly = difference(term, after, ctx)
      if poly == nil
        return nil
      changes.push(poly)
    # A guard lo ≤ hi contributes hi - lo to the formal linear
    # combination. No truncated subtraction is expanded in the kernel.
    @gaps.each -> (gap)
      before = difference(gap.a.b, gap.b, ctx)
      if before == nil
        return nil
      post = tm_subst(gap, {@x.vkey => @y})
      after = difference(post.a.b, post.b, ctx)
      changes.push(poly_add_scaled!(before, after, Q_NEG_ONE))
    changes

  -> independent_atoms?(ctx)
    ctx.atoms.each -> (hash, bucket)
      bucket.each -> (entry)
        t = entry[0]
        if t.tag == :var && !tm_eq(t, @x) && !tm_eq(t, @y)
          next
        if t.tag != :app || t.a.tag != :var || (!tm_eq(t.b, @x) && !tm_eq(t.b, @y))
          return false
    true

  -> affine_terms(weights, counters)
    hi = weighted_term(weights, 0, counters)
    lo = nil
    j = 0
    while j < @gaps.size
      w = weights[counters.size + j]
      if w > 0
        hi = add_piece(hi, @gaps[j].a.b, w)
        lo = add_piece(lo, @gaps[j].b, w)
      j += 1
    if hi == nil
      return nil
    term = lo == nil ? hi : binary("-", binary("+", hi, mk_nat(1)), lo)
    [term, hi, lo]

  -> replay_affine(branches, partial, inputs, solution, first, modes, counters)
    n = solution[0].size
    m = branches.size
    if modes == nil
      terms = affine_terms(solution[0], counters)
      if terms == nil
        return nil
      term = terms[0]
    else
      term = mode_term(modes.tests, solution[0])
    values = solution[1]
    proofs = Array.new(@leaves.size)
    col = first
    i = 0
    while i < m
      strict = !partial || values[n + m + i][0] > 0
      coeffs = []
      used = []
      inputs[i].each -> (th)
        q = values[col]
        col += 1
        if binop_opcode(th.concl) == OP_EQ
          q = q_sub(q, values[col])
          col += 1
        if q[0] != 0
          used.push(th)
          coeffs.push(q_mul(q, solution[2]))
      if modes != nil
        proof = replay_mode(term, modes, branches[i], strict, used, coeffs)
      elsif terms[2] == nil
        proof = replay(comparison(strict ? "<" : "≤", term), used, coeffs)
      else
        proof = replay_gap(terms[1], terms[2], strict, used, coeffs, @leaves[branches[i]])
      if proof == nil
        return nil
      proofs[branches[i]] = proof
      i += 1
    [term, proofs]

  # Check the signed change before converting it to a natural rank.
  # On a strictly decreasing branch the source must be in range. A
  # weak step needs no such guard, even if the rank is already zero.
  -> replay_gap(hi, lo, strict, used, coeffs, facts)
    next_hi = tm_subst(hi, {@x.vkey => @y})
    next_lo = tm_subst(lo, {@x.vkey => @y})
    lhs = binary("+", next_hi, lo)
    rhs = binary("+", hi, next_lo)
    target = @prover.mk_cmp_tm(strict ? "<" : "≤", ty_nat, lhs, rhs)
    change = replay(target, used, coeffs)
    if change == nil
      return nil
    name = strict ? "relation.gap_decreases" : "relation.gap_nonincreasing"
    th = rule(name, [hi, lo, next_hi, next_lo])
    if strict
      inside = prove_bound(@prover.mk_cmp_tm("≤", ty_nat, lo, hi), facts)
      if inside == nil
        return nil
      th = apply_step(th, inside)
    apply_step(th, change)

  # Do not expand nonlinear products or powers while building a
  # bounded linear system. Uninterpreted counter applications are atoms.
  -> affine_input?(term)
    op = binop_opcode(term)
    if op == OP_POW
      return false
    if op == OP_MUL && term.a.b.tag != :lit && term.b.tag != :lit
      return false
    if op == OP_ADD || op == OP_MUL
      return affine_input?(term.a.b) && affine_input?(term.b)
    if term.tag == :app && term.a.op == OP_SUCC
      return affine_input?(term.b)
    true

  -> difference(a, b, ctx)
    if !affine_input?(a) || !affine_input?(b)
      return nil
    poly_add_scaled!(ring_norm(a, "nat", ctx), ring_norm(b, "nat", ctx), Q_NEG_ONE)

  -> put_column(matrix, nv, col, poly, negate)
    poly.each -> (atom, q)
      if matrix[atom] == nil
        matrix[atom] = Array.new(nv, Q_ZERO)
      matrix[atom][col] = negate ? q_neg(q) : q

  -> add_piece(term, counter, weight)
    piece = scale(counter, weight)
    term == nil ? piece : binary("+", term, piece)

  -> weighted_term(weights, base = 0, counters = nil)
    if counters == nil
      counters = @single
    term = nil
    i = 0
    while i < counters.size
      if weights[base + i] > 0
        term = add_piece(term, counters[i], weights[base + i])
      i += 1
    term

  # Replay the chosen weights as Farkas multipliers. Neither the
  # simplex result nor the strict/weak classification is trusted.
  -> certify(weights, branches, partial)
    term = weighted_term(weights)
    if term == nil
      return nil
    strict = comparison("<", term)
    weak = partial ? comparison("≤", term) : nil
    proofs = Array.new(@leaves.size)
    branches.each -> (b)
      offset = b * weights.size
      facts = @leaves[b]
      used = []
      coeffs = []
      change = 0
      i = 0
      while i < weights.size
        if weights[i] > 0
          src = @sources[offset + i]
          if src == 0
            return nil
          used.push(facts[(src < 0 ? -src : src) - 1])
          coeffs.push(q_pair(src < 0 ? zsub(0, weights[i]) : weights[i], 1))
          if partial
            change = zadd(change, zmul(weights[i], @deltas[offset + i]))
        i += 1
      target = partial && change == 0 ? weak : strict
      th = replay(target, used, coeffs)
      if th == nil
        th = prove_bound(target, facts)
      if th == nil
        return nil
      proofs[b] = th
    [term, proofs]

  -> replay(target, used, coeffs)
    given = used.find(-> (th) tm_eq(th.concl, target))
    if given != nil
      return given
    flip = @prover.auto_loaded_rule(binop_opcode(target) == OP_LT ? "not_lt.nat" : "not_le.nat")
    if flip == nil
      return nil
    neg = @k.assume(@k.neg_tm(target))
    opposite = @k.mp(@k.spec(target.b, @k.spec(target.a.b, flip)), neg)
    coeffs.push(Q_ONE)
    begin
      rows = @prover.integer_strengthen(used, ty_nat)
      bot = @k.farkas(rows + [opposite], coeffs)
      @prover.classical_by_contra(target, bot)
    rescue unsupported
      nil

  -> scale(p, factor)
    factor == 1 ? p : binary("*", mk_nat(factor), p)

  # Index by (mode, counter). The same counter can have different
  # offsets or be absent entirely in another mode.
  -> mode_vertex(group, terms, t)
    found = group.find(-> (i) tm_eq(terms[i], t))
    if found != nil
      return found
    i = terms.size
    group.push(i)
    terms.push(t)
    i

  -> mode_extrema(branches, modes, options, partial)
    terms = []
    groups = modes.labels.map(-> (label) [])
    links = []
    options.each -> (choices)
      edges = []
      choices.each -> (e)
        src = mode_vertex(groups[e[0]], terms, e[4])
        dst = mode_vertex(groups[e[1]], terms, e[5])
        if terms.size > 24
          return nil
        edges.push([src, dst, e[2], e[3]])
      links.push(edges)
    if terms.size == groups.size
      return nil
    graphs = {}
    [true, false].each -> (high)
      graph = {}
      branches.each_with_index -> (b, j)
        row = Array.new(terms.size)
        pair = modes.pairs[b]
        # A nil slot imposes no obligation on this edge. An empty
        # slot is an active counter with no supporting inequality.
        groups[pair[high ? 1 : 0][0]].each -> (i) row[i] = []
        links[j].each -> (e)
          row[high ? e[1] : e[0]].push([high ? e[0] : e[1], e[2], e[3]])
        graph[b] = row
      graphs[high] = graph
    required = partial ? [-1] + branches : [-1]
    required.each -> (drop)
      [true, false].each -> (high)
        shifts = potentials(graphs[high], drop, terms.size)
        if shifts != nil
          stage = replay_extremum(graphs[high], shifts, high, modes, groups, terms)
          if stage != nil
            return stage
    # Each mode can need a different nesting of min and max. Start
    # with its full set, and follow bounds only across incident edges.
    roots = groups.map -> (group)
      mask = 0
      group.each -> (i) mask = mask | (1 << i)
      mask
    [true, false].each -> (high)
      graph = graphs[!high]
      grouped = group_graph(graph, roots, modes, high)
      if grouped != nil
        required.each -> (drop)
          stage = shifted_groups(graph, grouped, drop, high, modes, terms)
          if stage != nil
            return stage
    nil

  # An edge records new[j] ≤ old[i] + delta. For a maximum every
  # new counter needs an old upper bound. For a minimum every old
  # counter needs a new lower endpoint. The supporting counter may
  # change on each branch, and unrelated counters may reset freely.
  -> extremum_graph(branches, high)
    n = @single.size
    graph = {}
    branches.each -> (b)
      row = @single.map(-> (t) [])
      i = 0
      while i < n
        k = b * n + i
        if @sources[k] != 0
          row[i].push([i, @deltas[k], @sources[k]])
        i += 1
      graph[b] = row
    @cross.each -> (edge)
      row = graph[edge[0]]
      if row != nil
        u = high ? edge[1] : edge[2]
        v = high ? edge[2] : edge[1]
        row[u].push([v, edge[3], edge[4]])
    graph

  # On branch b give all its input counters the same large value
  # and set the rest to zero. The tightest bound on any input of
  # the next branch c is the allowed change from b to c. A cycle
  # of nonnegative total change can repeat starting high enough to
  # satisfy all bounds on the zero outputs. Transposing the edges
  # works too: reverse the periodic run and complement its values.
  # Only use this test on independent counters with pure upper bounds.
  -> repeating_branches(branches, graph)
    m = @leaves.size
    inputs = i32[m]
    paths = Array.new(m * m)
    costs = i32[m * m]
    graph.each -> (b, row)
      row.each -> (edges)
        edges.each -> (e) inputs[b] = inputs[b] | (1 << e[0])
    graph.each -> (b, row)
      branches.each -> (c)
        best = nil
        i = 0
        while i < row.size
          if (inputs[c] & (1 << i)) != 0
            row[i].each -> (e)
              if best == nil || e[1] < best
                best = e[1]
          i += 1
        if best == nil
          return [b, c]
        if b == c && best >= 0
          return [b]
        costs[b * m + c] = best
        paths[b * m + c] = [b]
    # Longest paths through the first k branches. The diagonal
    # records actual cycles, never the empty path.
    branches.each -> (k)
      branches.each -> (b)
        branches.each -> (c)
          via = costs[b * m + k] + costs[k * m + c]
          if via > costs[b * m + c]
            path = paths[b * m + k] + paths[k * m + c]
            if b == c && via >= 0
              return path
            costs[b * m + c] = via
            paths[b * m + c] = path
    nil

  # For each u ≤ v + d, raise v to at least u - d. Starting at zero
  # gives the least natural solution unless a cycle forces growth.
  -> loop_heights(n, bounds)
    values = i64[n]
    relax_bounds(values, bounds, nil) == nil ? values : nil

  # Bellman-Ford yields feasible heights or a vertex whose parent
  # chain reaches a negative cycle after at most n steps.
  -> relax_bounds(values, bounds, parent)
    round = 0
    changed = nil
    while round < values.size
      changed = nil
      bounds.each -> (e)
        need = values[e[0]] - e[2]
        if values[e[1]] < need
          values[e[1]] = need
          changed = e[1]
          if parent != nil
            parent[changed] = e
      if changed == nil
        break
      round += 1
    changed

  -> check_constant_loop(graph)
    if @law == nil || @length != nil || @single.any?(-> (p) p.tag != :app)
      return
    n = @single.size
    graph.each -> (b, row)
      bounds = []
      row.each_with_index -> (edges, j)
        edges.each -> (e) bounds.push([j, e[0], e[1]])
      values = loop_heights(n, bounds)
      if values != nil
        point = {:counter => 0}
        @single.each_with_index -> (p, j) point[p.a.vkey] = values[j]
        if loop_model?(@law, [point, point])
          assignments = @single.map(-> (p) p.a.name + " = " + point[p.a.vkey].to_s)
          @prover.fail("auto failed\n  counterexample: self-loop with " + assignments.join(", "))

  -> extremum_stage(branches, partial)
    graphs = {}
    links = nil
    grouped = nil
    required = partial ? [-1] + branches : [-1]
    required.each -> (drop)
      [true, false].each -> (high)
        if drop == -1
          graphs[high] = extremum_graph(branches, high)
        graph = graphs[high]
        shifts = potentials(graph, drop, @single.size)
        if shifts != nil
          stage = replay_extremum(graph, shifts, high)
          if stage != nil
            return stage
      if drop == -1
        links = counter_links(graphs[true])
      sets = closed_sets(branches, links[0], links[1], drop)
      if sets != nil
        stage = replay_groups(graphs[false], sets, 1, i64[sets.size], true)
        if stage != nil
          return stage
      elsif drop == -1
        word = []
        connected = closed_sets(branches, links[2], links[2], drop, word) != nil
        if links[3]
          if connected
            word = repeating_branches(branches, graphs[true])
            if word == nil
              reverse = repeating_branches(branches, graphs[false])
              if reverse != nil
                word = reverse.reverse
          if word != nil
            check_constant_loop(graphs[true])
            check_counter_cycle(word)
            @retry_arithmetic = false
            return nil
        if connected
          grouped = {}
      if grouped != nil
        [true, false].each -> (high)
          if drop == -1
            grouped[high] = group_graph(graphs[!high])
          if grouped[high] == nil
            next
          stage = shifted_groups(graphs[!high], grouped[high], drop, high)
          if stage != nil
            return stage
    nil

  -> support(edges, shifts)
    n = shifts.size
    best = nil
    edges.each -> (e)
      if shifts[e[0]] >= 0 && (best == nil || shifts[e[0]] + n * e[1] < shifts[best[0]] + n * best[1])
        best = e
    best

  # A prescribed tuple has limited room for the remaining branches.
  # Once one branch can drop, keep it strict and try to cover each
  # other branch as well before building a proof. At most eight rows.
  -> potentials(graph, drop, n)
    if drop == -1
      return relax_shifts(graph, -1, n)
    mask = 1 << drop
    shifts = relax_shifts(graph, mask, n)
    if shifts != nil && graph.size > 2
      graph.each -> (b, row)
        if b != drop
          trial = relax_shifts(graph, mask | (1 << b), n)
          if trial != nil
            mask = mask | (1 << b)
            shifts = trial
    shifts

  # Try n * counter + shift for a minimum, n * counter - shift
  # (translated back into ℕ) for a maximum. Scaling by n lets a
  # one-unit drop pay for all the edges of a simple cycle. Relax
  # shift[u] ≥ min_v (shift[v] + n * delta + strict) on every branch.
  # After n rounds discard unstable vertices and everything depending
  # on them. This bounded search only proposes candidates for replay.
  -> relax_shifts(graph, mask, n)
    # The graph of minima has up to 63 vertices. With million-unit
    # offsets the intermediate n² * delta can exceed signed 32 bits.
    shifts = i64[n]
    following = i64[n]
    round = 0
    changed = true
    while changed
      changed = false
      i = 0
      while i < n
        need = shifts[i]
        if need >= 0
          graph.each -> (b, row)
            if row[i] == nil
              next
            e = support(row[i], shifts)
            if e == nil
              need = -1
              break
            bound = shifts[e[0]] + n * e[1] + ((mask & (1 << b)) != 0 ? 1 : 0)
            if bound > need
              need = bound
        if need != shifts[i]
          changed = true
          if round >= n
            need = -1
        following[i] = need
        i += 1
      tmp = shifts
      shifts = following
      following = tmp
      round += 1
    i = 0
    while i < n
      if shifts[i] >= 0
        return shifts
      i += 1
    nil

  # A maximum needs upper bounds in the old state. A minimum needs
  # lower bounds in the new state. Keep the paths for all branches.
  -> extremum_paths(ids, parts, high)
    op = high ? "max" : "min"
    prefix = high ? "le_max_" : "min_le_"
    paths = Array.new(parts.size)
    term = nil
    ids.each -> (i)
      paths[i] = []
      if term == nil
        term = parts[i]
        next
      term = binary(op, term, parts[i])
      bound = high ? term : tm_subst(term, {@x.vkey => @y})
      args = [bound.a.b, bound.b]
      left = rule(prefix + "left.nat", args)
      right = rule(prefix + "right.nat", args)
      if left == nil || right == nil
        return nil
      ids.each -> (j)
        if paths[j] != nil
          paths[j].push(i == j ? right : left)
    [term, paths]

  -> join_bounds(joined, th, high, strict)
    if joined == nil || th == nil
      return th
    name = high ? (strict ? "max_lt.nat" : "max_le.nat") : (strict ? "lt_min.nat" : "le_min.nat")
    acc = high ? joined.concl.a.b : joined.concl.b
    piece = high ? th.concl.a.b : th.concl.b
    side = high ? th.concl.b : th.concl.a.b
    apply_step(apply_step(rule(name, [acc, piece, side]), joined), th)

  -> edge_bound(b, src, path, factor, strict, lhs, rhs)
    given = @leaves[b][(src < 0 ? -src : src) - 1]
    coeffs = [q_pair(src < 0 ? -factor : factor, 1)] + Array.new(path.size, Q_ONE)
    target = @prover.mk_cmp_tm(strict ? "<" : "≤", ty_nat, lhs, rhs)
    replay(target, [given] + path, coeffs)

  # Fold only the pieces active in each mode. Keep the proof path
  # from each piece to its own mode's extremum for edge replay.
  -> outer_extrema(groups, parts, high, modes)
    ranks = []
    sides = []
    paths = Array.new(parts.size)
    groups.each -> (group)
      if group.empty?()
        return nil
      folded = extremum_paths(group, parts, high)
      if folded == nil
        return nil
      ranks.push(folded[0])
      sides.push(high ? folded[0] : tm_subst(folded[0], {@x.vkey => @y}))
      group.each -> (i) paths[i] = folded[1][i]
    term = modes == nil ? ranks[0] : conditional_term(modes.tests, ranks)
    [term, sides, paths]

  -> guarded_bound(term, modes, b, strict, joined)
    if modes == nil
      return joined
    rewrite = mode_conversion(term, modes, b, strict)
    if rewrite == nil || !tm_eq(rewrite.concl.b, joined.concl)
      return nil
    @k.eq_mp(@k.sym(rewrite), joined)

  -> replay_extremum(graph, shifts, high, modes = nil, groups = nil, terms = nil)
    n = shifts.size
    if modes == nil
      terms = @single
    top = 0
    live = []
    i = 0
    while i < n
      if shifts[i] >= 0
        live.push(i)
        if shifts[i] > top
          top = shifts[i]
      i += 1
    factor = top == 0 ? 1 : n
    parts = Array.new(n)
    pieces = Array.new(n)
    live.each -> (i)
      part = scale(terms[i], factor)
      shift = high ? top - shifts[i] : shifts[i]
      parts[i] = shift > 0 ? binary("+", part, mk_nat(shift)) : part
      pieces[i] = high ? tm_subst(parts[i], {@x.vkey => @y}) : parts[i]
    if modes == nil
      groups = [live]
    else
      groups = groups.map(-> (group) group.select(-> (i) shifts[i] >= 0))
    outer = outer_extrema(groups, parts, high, modes)
    if outer == nil
      return nil
    term = outer[0]
    sides = outer[1]
    paths = outer[2]
    proofs = Array.new(@leaves.size)
    graph.each -> (b, row)
      pair = modes == nil ? nil : modes.pairs[b]
      ids = groups[pair == nil ? 0 : pair[high ? 1 : 0][0]]
      side = sides[pair == nil ? 0 : pair[high ? 0 : 1][0]]
      edges = ids.map(-> (i) support(row[i], shifts))
      strict = true
      j = 0
      while j < ids.size
        e = edges[j]
        if shifts[ids[j]] <= shifts[e[0]] + n * e[1]
          strict = false
        j += 1
      joined = nil
      j = 0
      edges.each -> (e)
        piece = pieces[ids[j]]
        j += 1
        th = edge_bound(b, e[2], paths[e[0]], factor, strict, high ? piece : side, high ? side : piece)
        joined = join_bounds(joined, th, high, strict)
        if joined == nil
          return nil
      proofs[b] = guarded_bound(term, modes, b, strict, joined)
      if proofs[b] == nil
        return nil
    [term, proofs]

  # For each new counter store the bit masks of old counters that
  # bound it strictly, weakly, or with any offset. The last table
  # can rule out retries only when it accounts for every constraint.
  -> counter_links(graph)
    n = @single.size
    size = n * @leaves.size
    strict = i32[size]
    weak = i32[size]
    all = i32[size]
    complete = @independent
    graph.each -> (b, row)
      count = 0
      k = b * n
      row.each -> (edges)
        edges.each -> (e)
          count += 1
          bit = 1 << e[0]
          all[k] = all[k] | bit
          if e[1] <= 0
            weak[k] = weak[k] | bit
          if e[1] < 0
            strict[k] = strict[k] | bit
        k += 1
      if count != @leaves[b].size || @leaves[b].any?(-> (th) binop_opcode(th.concl) == OP_EQ)
        complete = false
    [strict, weak, all, complete]

  # If an old counter bounds any member of S, it bounds min(S).
  -> predecessors(mask, links, b)
    k = b * @single.size
    result = 0
    while mask != 0
      if (mask & 1) != 0
        result = result | links[k]
      mask = mask >> 1
      k += 1
    result

  # Seek max_S min(S). Start with all counters and close the family
  # under predecessors on every branch. An empty predecessor has no
  # bound. Supersets have smaller minima and can be discarded because
  # taking predecessors preserves inclusion. Keep the parent mask and
  # branch (three bits for up to eight branches) in one entry.
  # Following parents recovers the sequence in forward order because
  # the search ran backward from the full set.
  -> closed_sets(branches, strict, weak, drop, word = nil)
    size = 1 << @single.size
    seen = i32[size]
    seen[size - 1] = -1
    sets = [size - 1]
    i = 0
    while i < sets.size
      branches.each -> (b)
        mask = predecessors(sets[i], drop == -1 || b == drop ? strict : weak, b)
        if mask == 0
          if word != nil
            word.push(b)
            parent = seen[sets[i]]
            while parent > 0
              word.push(parent & 7)
              parent = seen[parent >> 3]
          return nil
        if seen[mask] == 0
          sets.push(mask)
          seen[mask] = (sets[i] << 3) | b
      i += 1
    sets.select -> (s)
      !sets.any?(-> (t) s != t && (s & t) == t)

  # Tightest bound min(new[S]) ≤ old[i] + d for each old i.
  # Transposing the graph gives new[i] ≤ max(old[S]) + d instead.
  # Keep the actual source of each bound for proof replay.
  -> group_edges(row, s)
    row.map -> (edges)
      best = nil
      if edges != nil
        edges.each -> (e)
          if (s & (1 << e[0])) != 0 && (best == nil || e[1] < best[1])
            best = e
      best

  # For a fixed offset d, take all old counters with a bound at
  # least that tight. Their minimum is the strongest right side.
  # The mode masks are disjoint. Each reachable subset belongs to
  # just one mode, so a branch imposes no constraint on other modes.
  -> group_graph(graph, roots = nil, modes = nil, high = true)
    if roots == nil
      roots = [(1 << @single.size) - 1]
    sets = roots.dup
    index = {}
    roots.each_with_index -> (mask, i) index[mask] = i
    grouped = {}
    graph.each -> (b, row) grouped[b] = []
    j = 0
    while j < sets.size
      graph.each -> (b, row)
        if modes != nil && (sets[j] & roots[modes.pairs[b][high ? 1 : 0][0]]) == 0
          grouped[b].push(nil)
          next
        cuts = {}
        i = 0
        group_edges(row, sets[j]).each -> (e)
          if e != nil
            cuts[e[1]] = (cuts[e[1]] || 0) | (1 << i)
          i += 1
        mask = 0
        choices = []
        cuts.keys.sort.each -> (delta)
          mask = mask | cuts[delta]
          if !index.has_key?(mask)
            # Bound the shifted subset search even with 24 vertices
            # spread across several modes.
            if sets.size >= 63
              return nil
            index[mask] = sets.size
            sets.push(mask)
          choices.push([index[mask], delta])
        grouped[b].push(choices)
      j += 1
    [sets, grouped, roots]

  -> shifted_groups(graph, grouped, drop, high, modes = nil, terms = nil)
    sets = grouped[0]
    factor = sets.size
    shifts = potentials(grouped[1], drop, factor)
    if shifts == nil
      return nil
    top = 0
    i = 0
    while i < factor
      if shifts[i] > top
        top = shifts[i]
      i += 1
    offsets = i64[factor]
    active = []
    i = 0
    while i < factor
      if shifts[i] >= 0
        active.push(i)
        offsets[i] = high ? top - shifts[i] : shifts[i]
      i += 1
    # The smaller set dominates only if its offset also improves
    # the outer maximum (or dually, the outer minimum).
    keep = active.select -> (s)
      !active.any? -> (t)
        s != t && (sets[s] & sets[t]) == sets[t] && (high ? offsets[t] >= offsets[s] : offsets[t] <= offsets[s])
    masks = keep.map(-> (i) sets[i])
    # Indices in keep are ascending, so compact the offsets in place.
    keep.each_with_index -> (i, j) offsets[j] = offsets[i]
    replay_groups(graph, masks, factor, offsets, high, modes, terms, grouped[2])

  -> supporting_sets(sets, candidates, members, edges, factor, offsets, high, strict)
    parents = []
    sets.each -> (s)
      parent = candidates.find -> (t)
        change = high ? offsets[t] - offsets[s] : offsets[s] - offsets[t]
        allowance = change - (strict ? 1 : 0)
        members[t].all? -> (i)
          e = edges[s][i]
          e != nil && factor * e[1] <= allowance
      if parent == nil
        return nil
      parents.push(parent)
    parents

  # Bound each new minimum by every member of one old set, then
  # lift to the old maximum. The dual bounds each old maximum from
  # below by a new maximum and lifts to the new minimum.
  -> replay_groups(graph, masks, factor, offsets, high, modes = nil, terms = nil, roots = nil)
    if terms == nil
      terms = @single
      roots = [(1 << terms.size) - 1]
    # Use dense indices for the reachable masks. A table indexed
    # by every possible subset would require up to 2^24 entries.
    size = masks.size
    groups = roots.map -> (root)
      ids = []
      masks.each_with_index -> (mask, i)
        if (root & mask) != 0
          ids.push(i)
      ids
    if groups.any?(-> (group) group.empty?())
      return nil
    members = Array.new(size)
    inner = Array.new(size)
    paths = Array.new(size)
    parts = Array.new(size)
    scaled = terms.map(-> (counter) scale(counter, factor))
    masks.each_with_index -> (mask, s)
      ids = []
      i = 0
      while i < terms.size
        if (mask & (1 << i)) != 0
          ids.push(i)
        i += 1
      parts[s] = scaled
      if offsets[s] > 0
        shift = mk_nat(offsets[s])
        parts[s] = scaled.dup
        ids.each -> (id) parts[s][id] = binary("+", scaled[id], shift)
      folded = extremum_paths(ids, parts[s], !high)
      if folded == nil
        return nil
      members[s] = ids
      inner[s] = folded[0]
      paths[s] = folded[1]
    outer = outer_extrema(groups, inner, high, modes)
    if outer == nil
      return nil
    proofs = Array.new(@leaves.size)
    edges = Array.new(size)
    graph.each -> (b, row)
      pair = modes == nil ? nil : modes.pairs[b]
      sets = groups[pair == nil ? 0 : pair[high ? 1 : 0][0]]
      other = pair == nil ? 0 : pair[high ? 0 : 1][0]
      side = outer[1][other]
      sets.each -> (s) edges[s] = group_edges(row, masks[s])
      parents = supporting_sets(sets, groups[other], members, edges, factor, offsets, high, true)
      strict = parents != nil
      if !strict
        parents = supporting_sets(sets, groups[other], members, edges, factor, offsets, high, false)
        if parents == nil
          return nil
      joined = nil
      j = 0
      sets.each -> (s)
        t = parents[j]
        j += 1
        piece = high ? tm_subst(inner[s], {@x.vkey => @y}) : inner[s]
        group = nil
        members[t].each -> (i)
          edge = edges[s][i]
          endpoint = high ? parts[t][i] : tm_subst(parts[t][i], {@x.vkey => @y})
          bound = edge_bound(b, edge[2], paths[s][edge[0]], factor, strict,
            high ? piece : endpoint, high ? endpoint : piece)
          group = join_bounds(group, bound, !high, strict)
          if group == nil
            return nil
        path = outer[2][t]
        target = @prover.mk_cmp_tm(strict ? "<" : "≤", ty_nat, high ? piece : side, high ? side : piece)
        lifted = replay(target, [group] + path, Array.new(1 + path.size, Q_ONE))
        joined = join_bounds(joined, lifted, high, strict)
        if joined == nil
          return nil
      proofs[b] = guarded_bound(outer[0], modes, b, strict, joined)
      if proofs[b] == nil
        return nil
    [outer[0], proofs]

  # A gap such as N - p x needs the arithmetic checker to account for
  # truncated subtraction. Keep the search bounded even if no rank exists.
  -> arithmetic_stage(branches, partial)
    fallback = nil
    (@single + @gaps).each -> (term)
      strict = comparison("<", term)
      proofs = Array.new(@leaves.size)
      drops = 0
      branches.each -> (b)
        proofs[b] = prove_bound(strict, @leaves[b])
        if proofs[b] != nil
          drops += 1
      if drops == branches.size
        return [term, proofs]
      if partial && drops > 0 && fallback == nil
        weak = comparison("≤", term)
        branches.each -> (b)
          if proofs[b] == nil
            proofs[b] = prove_bound(weak, @leaves[b])
        if branches.all?(-> (b) proofs[b] != nil)
          fallback = [term, proofs]
    fallback

  # The size inequalities telescope to sum(counters) ≤ p. For an
  # earlier target use that same chain at y and append p y < p x.
  # All other summands are nonnegative, including the new source q.
  -> reset_inside(i, inputs, height, sizes, drop)
    n = sizes.size + 1
    if i == 2 * n
      used = [rule("zero_le.nat", [height.a.b])]
    else
      start = i < n ? 0 : n
      used = i < n ? sizes.dup : sizes.map(-> (th) @k.inst(th, [[@x, @y]])) + [drop]
      used.push(rule("zero_le.nat", [height.b]))
      j = start
      while j < start + n
        if j != i
          used.push(rule("zero_le.nat", [inputs[j]]))
        j += 1
    if used.include?(nil)
      return nil
    goal = @prover.mk_cmp_tm("≤", ty_nat, inputs[i], height)
    replay(goal, used, Array.new(used.size, Q_ONE))

  # Eliminate one argument at a time by summing over its finite range.
  # The other arguments stay fixed in each application of le_prefix, so
  # even a nonmonotone, multivariate bound needs no extra hypotheses.
  -> reset_bound(cap, body, inputs, vars, v, height, sizes, drop)
    subst = {v.vkey => height}
    vars.each_with_index -> (w, i) subst[w.vkey] = inputs[i]
    vars.each_with_index -> (w, i)
      if !tm_free_in?(w, body)
        next
      inside = reset_inside(i, inputs, height, sizes, drop)
      if inside == nil
        return nil
      result = eliminate_input(cap, body, w, subst, inside, v)
      if result == nil
        return nil
      body = result[0]
      cap = result[1]
    [body, cap]

  -> reset_cap(post, candidates, inputs, vars, branch)
    candidates.each -> (th)
      t = th.concl
      if binop_opcode(t) == OP_EQ && tm_eq(offset(t.b)[0], post)
        th = @k.sym(th)
        t = th.concl
      if !tm_eq(offset(t.a.b)[0], post) || !@prover.auto_small_term?(t.b, [128])
        next
      cap = replay(@prover.mk_cmp_tm("≤", ty_nat, post, t.b), [th], [Q_ONE])
      if cap != nil
        limit = composed_bound(cap, inputs, vars, branch)
        if limit != nil
          return limit
    nil

  # Extend a proved prefix p with q. On strict branches q can reset.
  # Sum the distinct caps to get one state-independent function of p+q,
  # or use the cheaper mixed-radix formula when every cap is constant.
  -> fold_reset(branches, live, counters, sizes, prefix, tail)
    p = prefix[0]
    q = tail[0]
    post = tm_subst(q, {@x.vkey => @y})
    height = binary("+", p, q)
    inputs = counters + counters.map(-> (t) tm_subst(t, {@x.vkey => @y})) + [q]
    # Reuse fresh names across branches and candidate orders. The
    # variables are all abstracted away before the next fold.
    while @reset_vars.size <= inputs.size
      @reset_vars.push(@prover.auto_fresh(@goal, @hints, [@x, @y] + @reset_vars, ty_nat))
    v = @reset_vars[0]
    vars = arr_sub(@reset_vars, 1, inputs.size)
    caps = Array.new(@leaves.size)
    total = nil
    seen = {}
    branches.each -> (b)
      if live.include?(b)
        next
      candidates = @leaves[b]
      if @caps.has_key?(q.h)
        candidates = candidates + @caps[q.h].map(-> (th) @k.inst(th, [[@x, @y]]))
      limit = reset_cap(post, candidates, [height] + inputs, [v] + vars, b)
      if limit == nil
        return nil
      bound = reset_bound(limit[1], limit[0], inputs, vars, v, height, sizes, prefix[1][b])
      if bound == nil
        return nil
      caps[b] = bound[1]
      if tm_set_add?(seen, bound[0])
        total = total == nil ? bound[0] : binary("+", total, bound[0])
    dynamic = tm_free_in?(v, total)
    family = dynamic ? "relation.reset_" : "relation.radix_"
    param = dynamic ? mk_lam(v, total) : total
    size = rule(family + "size", [param, p, q])
    if size == nil || !@prover.auto_small_term?(size.concl.b, [1024])
      return nil
    args = [param, p, q, tm_subst(p, {@x.vkey => @y}), post]
    goal = @prover.mk_cmp_tm("≤", ty_nat, post, tm_subst(total, {v.vkey => height}))
    proofs = Array.new(@leaves.size)
    branches.each -> (b)
      if caps[b] != nil
        kind = "drop"
        th = prove_bound(goal, [caps[b]])
        if th == nil
          return nil
      else
        th = tail[1][b]
        kind = binop_opcode(th.concl) == OP_LT ? "fall" : "weak"
      step = apply_step(rule(family + kind, args), prefix[1][b])
      proofs[b] = apply_step(step, th)
      if proofs[b] == nil
        return nil
    [size.concl.b, proofs, size]

  # A reset expression such as f (p x) can occupy a column before
  # the last counter is seen. On overflow, the only useful columns
  # for this search are those with a strict update somewhere.
  -> reset_columns(branches)
    columns = []
    branches.each -> (b)
      @leaves[b].each -> (th)
        t = th.concl
        op = binop_opcode(t)
        rev = op == OP_EQ && tm_free_in?(@x, t.a.b)
        lhs = offset(rev ? t.b : t.a.b)
        rhs = offset(rev ? t.a.b : t.b)
        if lhs[1] + (op == OP_LT ? 1 : 0) > rhs[1] && mode_counter?(rhs[0], @x, @y) &&
            tm_eq(lhs[0], tm_subst(rhs[0], {@x.vkey => @y}))
          remember(columns, rhs[0])
    columns

  -> scalar_reset(branches)
    saved = @single
    budget = @budget
    if @single.size == 8
      columns = reset_columns(branches)
      if columns.any?(-> (t) !saved.any?(-> (u) tm_eq(t, u)))
        @single = columns
        translations
    @reset_vars = []
    stage = reset_stage(branches, branches, [], [], nil, [64])
    @budget = budget
    if @single != saved
      @single = saved
      translations
    stage

  # A lexicographic tuple alone need not admit a natural rank. Explore
  # only coordinates that settle at least one remaining branch and
  # replay the cap on every previously settled branch before recursing.
  -> reset_stage(branches, live, counters, sizes, prefix, fuel)
    n = @single.size
    @single.each_with_index -> (q, j)
      if fuel[0] <= 0
        return nil
      if live.any?(-> (b) @sources[b * n + j] == 0 || @deltas[b * n + j] > 0)
        next
      rest = live.select(-> (b) @deltas[b * n + j] == 0)
      if rest.size == live.size
        next
      fuel[0] -= 1
      weights = Array.new(n, 0)
      weights[j] = 1
      stage = certify(weights, live, true)
      if stage == nil
        next
      more = sizes
      if prefix != nil
        stage = fold_reset(branches, live, counters, sizes, prefix, stage)
        if stage == nil
          next
        more = sizes + [stage[2]]
      if rest.empty?()
        return stage
      result = reset_stage(branches, rest, counters + [q], more, stage, fuel)
      if result != nil
        return result
    nil

  # Try an unbounded execution only when every premise belongs to
  # this transition and the state type can contain an infinite run.
  -> check_run(branches)
    if @law == nil || @length != nil || @locals != nil || (@x.ty.tag != :v && @x.ty != TY_NAT_SINGLETON) ||
        branches.any?(-> (b) !@guards[b].empty?())
      return
    # Complete translations can suggest repetitions even with guards.
    # RankingRun rechecks the full law over each block before reporting.
    result = nil
    if @plain_updates || (@complete && @independent)
      result = RankingRun.new(@x, @y, @law).translations(@single, branches, @deltas)
    if result == nil && !@plain_updates
      result = RankingRun.new(@x, @y, @law).affine(@leaves, branches)
    if result != nil
      @prover.fail("auto failed\n  counterexample: " + result)

  -> search
    branches = []
    i = 0
    while i < @leaves.size
      leaf = @leaves[i]
      if (@locals != nil || @leaves.size == 1) && @law != nil && @length == nil && @guards[i].empty?()
        check_local_loop(leaf, @law)
      conflict = chain_candidate?(leaf) ? chain_bounds(leaf) : nil
      if conflict == nil
        branches.push(i)
      else
        if @impossible == nil
          @impossible = {}
        @impossible[i] = conflict
      i += 1
    if branches.empty?()
      return finish([[mk_nat(0), Array.new(@leaves.size)]])
    if @single.empty?() && @guards[branches[0]].empty?()
      return nil
    # Conjunctions of alternatives can expand into many branches.
    # Above eight, try only a single strict mode rank. Do not grow
    # the affine programs or enumerate lexicographic subsets.
    if @leaves.size > 8
      stage = mode_stage(branches, false)
      return stage == nil ? nil : finish([stage])
    translations
    levels = []
    while !branches.empty?()
      # For fully bounded translations, any lexicographic tuple can
      # be scaled to a single weighted sum on these finitely many rows.
      # An explicit natural witness always requires one scalar term.
      room = @witness == nil || (@orders != nil && levels.size + 1 < @orders.size)
      partial = !(@complete && @plain_updates) && room && branches.size > 1
      stage = linear_stage(branches, partial)
      @retry_arithmetic = true
      if stage == nil && !@guards[branches[0]].empty?()
        stage = mode_stage(branches, room && branches.size > 1)
      if stage == nil && !@cross.empty?()
        stage = extremum_stage(branches, partial)
      if stage == nil
        if @plain_updates && !@complete
          check_counter_cycle(branches)
        if @witness != nil && @orders == nil && branches.size > 1
          if !@plain_updates
            stage = scalar_reset(branches)
          if stage == nil && @law != nil && @length == nil
            result = RankingRun.new(@x, @y, @law).unbounded_paths()
            if result != nil
              @prover.fail("auto failed\n  no natural rank in this model: " + result)
        if stage == nil && !@plain_updates && @retry_arithmetic
          stage = affine_stage(branches, partial)
        if stage == nil
          check_run(branches)
          stage = guarded_stage(branches, partial)
        if stage == nil && (@plain_updates || !@retry_arithmetic)
          return nil
        if stage == nil
          stage = arithmetic_stage(branches, partial)
      if stage == nil
        break
      remaining = branches.select(-> (b) binop_opcode(stage[1][b].concl) == OP_LE)
      if remaining.size == branches.size
        return nil
      levels.push(stage)
      branches = remaining
    if branches.empty?()
      return finish(levels)
    # Small positive weights handle transfers between counters.
    [1, 2, 3, 4].each -> (weight)
      @single.each -> (p)
        @single.each -> (q)
          if @budget <= 0
            return nil
          if tm_eq(p, q)
            next
          term = binary("+", scale(p, weight), q)
          target = comparison("<", term)
          proofs = Array.new(@leaves.size)
          branches.each -> (b)
            proofs[b] = prove_bound(target, @leaves[b])
            if proofs[b] == nil
              break
          if branches.all?(-> (b) proofs[b] != nil)
            levels.push([term, proofs])
            return finish(levels)
    nil

  # Match all argument types before specializing. In particular, a
  # prescribed tuple can have a different tail type at every level.
  -> rule(name, args)
    th = @prover.auto_loaded_rule(name)
    if th == nil
      return nil
    types = {}
    body = th.concl
    args.each -> (arg)
      q = dest_unop_op(body, OP_ALL)
      if q == nil || q.tag != :lam || !ty_match(q.ty, type_of(arg), types)
        return nil
      body = q.b
    th = @k.inst_type(th, types)
    args.each -> (arg) th = @k.spec(arg, th)
    th

  -> apply_step(th, proof)
    if th == nil || binop_opcode(th.concl) != OP_IMP
      return nil
    guard = th.concl.a.b
    if !tm_eq(@d.beta_norm_term(guard), @d.beta_norm_term(proof.concl))
      return nil
    @k.mp(th, @prover.fit_concl(proof, guard))

  # Fold the tuple from right to left. The inner relation is itself
  # the proved descent test. Only the outermost step needs to split
  # the original transition and discharge its branch hypotheses.
  -> finish(levels)
    # A shorter proof also fits a longer requested tuple. The spare
    # suffix is unconstrained because an earlier coordinate always drops.
    if @orders != nil
      while levels.size < @orders.size
        levels.push([mk_nat(0), Array.new(@leaves.size)])
    tail = nil
    suffix = nil
    body = nil
    proofs = nil
    progress = nil
    while !levels.empty?()
      stage = levels.pop
      f = mk_lam(@x, stage[0])
      strict = comparison("<", stage[0])
      current = stage[1]
      if tail == nil
        body = strict
      else
        rest = @k.bin("∧", comparison("≤", stage[0]), body)
        body = @k.bin("∨", strict, rest)
        i = 0
        while i < current.size
          th = current[i]
          if th != nil
            if binop_opcode(th.concl) == OP_LT
              current[i] = @k.disj1(th, rest)
            else
              current[i] = @k.disj2(strict, @k.conj(th, proofs[i]))
          i += 1
      proofs = current
      if levels.empty?()
        if @impossible != nil
          @impossible.each -> (b, conflict) proofs[b] = @k.false_elim(conflict, body)
        bound = combine(@tree, proofs)
        if @length != nil
          progress = path_progress(bound)
          if @witness != nil
            if tm_free_in?(@x, @length)
              cap = jump_cap(@length, stage[0])
              if cap == nil
                return nil
              lift = rule("relation.rank_of_controlled_jumps", [@rel, mk_lam(@x, @length), cap[0], f])
              lift = apply_step(lift, cap[1])
            else
              lift = rule("relation.rank_of_steps", [@rel, @length, f])
            rank = apply_step(lift, progress)
            return rank != nil && tm_eq(rank.concl, @target) ? rank : nil
      if levels.empty?() && @length == nil
        rel = @rel
        step = @k.gen(@x, @k.gen(@y, @k.disch(@edge, bound)))
        if @witness != nil && @orders == nil
          wanted = tm_instantiate(@witness.b, f, 0)
          return @k.exists_intro(@target, f, @prover.fit_concl(step, wanted))
      else
        rel = mk_lam(@x, mk_lam(@y, body))
        step = @k.gen(@x, @k.gen(@y, @k.disch(body, @k.assume(body))))
      if tail == nil
        name = @orders == nil ? "relation.terminating_of_rank" : "relation.rank_into_descending"
        rule_th = rule(name, [rel, f])
      elsif @orders == nil
        rule_th = apply_step(rule("relation.terminating_of_lex_step", [rel, f, suffix]), tail)
      else
        order = @orders[levels.size + 1]
        rule_th = apply_step(rule("relation.rank_into_lex", [rel, f, suffix, order]), tail)
      suffix = rel
      tail = apply_step(rule_th, step)
      if tail == nil
        return nil
    if @orders != nil
      return @prover.fit_concl(tail, @target)
    if progress != nil
      tail = lift_path(suffix, tail, progress)
    termination_goal(tail)
