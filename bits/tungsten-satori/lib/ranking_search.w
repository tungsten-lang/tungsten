# Finite search for a decreasing natural-valued expression. Discovery
# only suggests terms. Each edge must prove the actual ranking inequality
# in the kernel, including every alternative of a disjunctive transition.
-> ranking_goal?(t)
  if t.tag != :app
    return false
  if is_const?(t.a, "relation.terminating")
    return true
  neg = t.a.op == OP_NOT
  ex = dest_unop_op(neg ? t.b : t, OP_EX)
  if ex == nil || ex.tag != :lam || !ex.ty.fun?()
    return false
  if neg
    return ex.ty.dom == TY_NAT_SINGLETON && binop_opcode(ex.b) == OP_AND
  ex.ty.cod == TY_NAT_SINGLETON && dest_unop_op(ex.b, OP_ALL) != nil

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
    body = t.b.b.b
    eq = body.a.b
    all = dest_unop_op(body.b, OP_ALL)
    if binop_opcode(eq) != OP_EQ || !tm_closed_bound?(eq.b) || all == nil || all.tag != :lam
      return nil
    p = all.b
    if p.tag != :app || p.a.tag != :app || !tm_closed_bound?(p.a.a)
      return nil
    @start = eq.b
    p.a.a

  -> prove(goal, hints)
    @target = goal.concl
    @witness = dest_unop_op(@target, OP_EX)
    @start = nil
    if @witness != nil
      ty = @witness.ty.dom
    else
      @rel = @target.a.op == OP_NOT ? path_relation(@target) : @target.b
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
    if @witness != nil
      r = @prover.auto_fresh(goal, hints, [@x, @y], @witness.ty)
      p = open_pair(tm_instantiate(@witness.b, r, 0))
      if p == nil || binop_opcode(p) != OP_IMP || tm_free_in?(r, p.a.b)
        return nil
      if !tm_eq(p.b, @prover.mk_cmp_tm("<", ty_nat, mk_app(r, @y), mk_app(r, @x)))
        return nil
      @edge = p.a.b
    else
      @edge = mk_apps(@rel, [@x, @y])
    facts = []
    step = @k.assume(@edge)
    conv = @prover.proof_head_conv(@edge, ["∧", "∨", "<", "≤", "="], 3)
    if conv != nil
      step = @k.eq_mp(conv, step)
    facts.push(step)
    # A local transition law must apply to this same ordered pair.
    context = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
    context.each -> (th)
      p = open_pair(th.concl)
      if p != nil && binop_opcode(p) == OP_IMP && tm_eq(p.a.b, @edge)
        @prover.auto_add_fact(facts, @k.mp(@k.spec(@y, @k.spec(@x, th)), @k.assume(@edge)))
    if !facts.all?(-> (th) @prover.auto_small_term?(th.concl, nodes))
      return nil
    @single = []
    @gaps = []
    @leaves = []
    @tree = split(facts, [])
    if @tree == nil || @single.empty?()
      return nil
    @budget = 32
    search

  # Keep the proof of each split so replay discharges the very same
  # branch assumptions. Unrelated propositions need no arithmetic work.
  -> split(todo, facts)
    if @leaves.size >= 8
      return nil
    while !todo.empty?()
      th = todo.pop
      t = th.concl
      op = binop_opcode(t)
      if op == OP_AND
        todo.push(@k.conj2(th))
        todo.push(@k.conj1(th))
      elsif op == OP_OR
        a = split(todo + [@k.assume(t.a.b)], facts.dup)
        if a == nil
          return nil
        b = split(todo + [@k.assume(t.b)], facts)
        return b == nil ? nil : [th, a, b]
      elsif (op == OP_LE || op == OP_LT || op == OP_EQ) && type_of(t.b) == TY_NAT_SINGLETON
        if facts.size >= 12
          return nil
        facts.push(th)
        collect(t.a.b)
        collect(t.b)
        if op != OP_EQ
          gap(t.a.b, t.b)
    i = @leaves.size
    @leaves.push(facts)
    [nil, i]

  -> combine(tree, proofs)
    th = tree[0]
    if th == nil
      return proofs[tree[1]]
    a = combine(tree[1], proofs)
    if !hyps_has?(a.hyps, th.concl.a.b)
      return a
    b = combine(tree[2], proofs)
    if !hyps_has?(b.hyps, th.concl.b)
      return b
    @k.disj_cases(th, a, b)

  -> binary(op, a, b)
    mk_apps(@k.mk_const(op, ty_funs([ty_nat, ty_nat], ty_nat)), [a, b])

  -> remember(list, t)
    if list.size < 6 && !list.any?(-> (old) tm_eq(old, t))
      list.push(t)

  # Store each measure as a term in the pre-state x. A mixed term
  # mentioning both states cannot be the body of a ranking function.
  -> collect(t)
    if @single.size >= 6
      return
    op = binop_opcode(t)
    if op == OP_ADD || op == OP_SUB || op == OP_MUL
      collect(t.a.b)
      collect(t.b)
      if op != OP_SUB && (t.a.b.tag == :lit || t.b.tag == :lit)
        return
    a = tm_free_in?(@x, t)
    b = tm_free_in?(@y, t)
    if a != b && @prover.auto_small_term?(t, [32])
      remember(@single, b ? tm_subst(t, {@y.vkey => @x}) : t)

  # If a counter grows towards a bound, its remaining distance can
  # decrease. Truncated subtraction is justified by omega at replay.
  -> gap(a, b)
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

  -> single(term)
    target = comparison("<", term)
    proofs = []
    @leaves.each -> (facts)
      th = prove_bound(target, facts)
      if th == nil
        return nil
      proofs.push(th)
    finish(term, nil, proofs)

  # For weak branches the second coordinate must decrease. No
  # restriction is imposed on it when the first already decreases.
  -> lex_pair(p, q, left, right)
    a = comparison("<", p)
    b = comparison("≤", p)
    c = comparison("<", q)
    proofs = []
    i = 0
    while i < @leaves.size
      if left[i] != nil
        proofs.push(@k.disj1(left[i], @k.bin("∧", b, c)))
      else
        if right[i] == nil
          return nil
        weak = prove_bound(b, @leaves[i])
        if weak == nil
          return nil
        proofs.push(@k.disj2(a, @k.conj(weak, right[i])))
      i += 1
    finish(p, q, proofs)

  # Match constant offsets on either side of an update. Limit the
  # magnitude so their signed difference fits in the i32 table.
  -> offset(t)
    if binop_opcode(t) == OP_ADD
      if t.b.tag == :lit && t.b.val <= 1000000
        return [t.a.b, t.b.val]
      if t.a.b.tag == :lit && t.a.b.val <= 1000000
        return [t.b, t.a.b.val]
    [t, 0]

  # Keep the tightest bound for each counter on each branch. A signed,
  # one-based index identifies its theorem and the orientation of an
  # equality. Missing bounds forbid using that counter in a weighted
  # sum. Extra guards may still help omega or a lexicographic proof.
  -> translations
    n = @single.size
    after = @single.map -> (p) tm_subst(p, {@x.vkey => @y})
    size = n * @leaves.size
    deltas = i32[size]
    @sources = i32[size]
    @pure = true
    active = (1 << n) - 1
    base = 0
    @leaves.each -> (facts)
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
        if i == n || !tm_eq(after[i], a[0])
          @pure = false
          next
        seen = seen | (1 << i)
        k = base + i
        delta = b[1] - a[1] - (op == OP_LT ? 1 : 0)
        if @sources[k] != 0
          @pure = false
          if deltas[k] <= delta
            next
        @sources[k] = reverse ? -index : index
        deltas[k] = delta
      active = active & seen
      base += n
    if active != (1 << n) - 1
      @pure = false
      if active == 0
        return nil
      # A zero column has positive cost and so gets weight zero.
      i = 0
      while i < size
        if (active & (1 << (i % n))) == 0
          deltas[i] = 0
        i += 1
    deltas

  # For each branch let d bound the change of each coordinate. Seek
  # nonnegative weights w with -d·w >= 1. One surplus variable per row
  # gives the equality form used by Satori's exact rational simplex.
  # Clearing denominators preserves strict descent. Neither the proposed
  # weights nor the feasibility decision are trusted by the kernel.
  -> weighted(deltas)
    n = @single.size
    m = @leaves.size
    rows = []
    cost = Array.new(n + m, Q_ZERO)
    i = 0
    while i < m
      row = Array.new(n + m, Q_ZERO)
      negative = false
      j = 0
      while j < n
        delta = deltas[i * n + j]
        if delta < 0
          negative = true
        row[j] = q_pair(-delta, 1)
        j += 1
      if !negative
        return nil
      row[n + i] = q_pair(-1, 1)
      rows.push(row)
      i += 1
    i = 0
    while i < n
      cost[i] = Q_ONE
      i += 1
    result = simplex_min(rows, Array.new(m, Q_ONE), cost, n + m)
    if result == nil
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
    certify(integers)

  # The simplex variables give the Farkas multipliers as well as
  # the ranking function. Replay them directly against the input
  # theorems, reversing the sign only for a reversed equation.
  -> certify(weights)
    term = nil
    i = 0
    while i < weights.size
      if weights[i] > 0
        piece = scale(@single[i], weights[i])
        term = term == nil ? piece : binary("+", term, piece)
      i += 1
    if term == nil
      return nil
    target = comparison("<", term)
    flip = @prover.auto_loaded_rule("not_lt.nat")
    if flip == nil
      return single(term)
    neg = @k.assume(@k.neg_tm(target))
    opposite = @k.mp(@k.spec(target.b, @k.spec(target.a.b, flip)), neg)
    proofs = []
    offset = 0
    @leaves.each -> (facts)
      given = facts.find(-> (th) tm_eq(th.concl, target))
      if given != nil
        offset += weights.size
        proofs.push(given)
        next
      used = []
      coeffs = []
      i = 0
      while i < weights.size
        if weights[i] > 0
          src = @sources[offset + i]
          if src == 0
            return nil
          used.push(facts[(src < 0 ? -src : src) - 1])
          coeffs.push(q_pair(src < 0 ? zsub(0, weights[i]) : weights[i], 1))
        i += 1
      offset += weights.size
      coeffs.push(Q_ONE)
      begin
        rows = @prover.integer_strengthen(used, ty_nat)
        bot = @k.farkas(rows + [opposite], coeffs)
        proofs.push(@prover.classical_by_contra(target, bot))
      rescue unsupported
        return single(term)
    finish(term, nil, proofs)

  -> scale(p, factor)
    factor == 1 ? p : binary("*", mk_nat(factor), p)

  -> search
    deltas = translations
    if deltas != nil
      i = 0
      while i < @single.size
        k = i
        while k < deltas.size && deltas[k] < 0
          k += @single.size
        if k >= deltas.size
          unit = Array.new(@single.size, 0)
          unit[i] = 1
          return certify(unit)
        i += 1
      result = @single.size == 1 ? nil : weighted(deltas)
      if result != nil || @pure
        return result
    strict = []
    @single.each -> (p)
      target = comparison("<", p)
      proofs = @leaves.map -> (facts) prove_bound(target, facts)
      if proofs.all?(-> (th) th != nil)
        return finish(p, nil, proofs)
      strict.push(proofs)
    if @witness == nil && @leaves.size > 1
      i = 0
      while i < strict.size
        j = 0
        while j < strict.size
          if i != j && strict[i].any?(-> (th) th != nil)
            result = lex_pair(@single[i], @single[j], strict[i], strict[j])
            if result != nil
              return result
          j += 1
        i += 1
    @gaps.each -> (t)
      result = single(t)
      if result != nil
        return result
    # Small positive weights handle transfers between counters.
    [1, 2, 3, 4].each -> (weight)
      @single.each -> (p)
        @single.each -> (q)
          if @budget <= 0
            return nil
          if tm_eq(p, q)
            next
          proof = single(binary("+", scale(p, weight), q))
          if proof != nil
            return proof
    nil

  -> rule(name)
    th = @prover.auto_loaded_rule(name)
    if th == nil
      return nil
    vars = tm_tyvars(th.concl)
    if vars.size != 1
      return nil
    th = @k.inst_type(th, {vars[0] => @x.ty})
    specialize(th, @rel)

  -> specialize(th, arg)
    if th == nil
      return nil
    q = dest_unop_op(th.concl, OP_ALL)
    if q == nil || q.tag != :lam || !ty_eq(q.ty, type_of(arg))
      return nil
    @k.spec(arg, th)

  -> apply_step(th, proof)
    if th == nil || binop_opcode(th.concl) != OP_IMP
      return nil
    guard = th.concl.a.b
    if !tm_eq(@d.beta_norm_term(guard), @d.beta_norm_term(proof.concl))
      return nil
    @k.mp(th, @prover.fit_concl(proof, guard))

  -> finish(p, q, proofs)
    bound = combine(@tree, proofs)
    step = @k.gen(@x, @k.gen(@y, @k.disch(@edge, bound)))
    f = mk_lam(@x, p)
    if @witness != nil
      wanted = tm_instantiate(@witness.b, f, 0)
      return @k.exists_intro(@target, f, @prover.fit_concl(step, wanted))
    name = q == nil ? "relation.terminating_of_rank" : "relation.terminating_of_lex_rank"
    th = specialize(rule(name), f)
    if q != nil
      th = specialize(th, mk_lam(@x, q))
    th = apply_step(th, step)
    if th != nil && @start != nil
      th = apply_step(specialize(rule("relation.no_path"), @start), th)
    th != nil && tm_eq(th.concl, @target) ? th : nil
