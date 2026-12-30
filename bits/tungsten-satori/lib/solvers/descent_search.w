# Additional goal shapes for exact path lengths. Equality and
# termination already go through RankingSearch.
-> descent_goal?(t)
  if binop_opcode(t) == OP_LE
    return ty_eq(type_of(t.b), ty_nat)
  if t.a.op == OP_NOT
    p = t.b
    return p.tag == :app && dest_binop(p.a, "relation.has_path") != nil
  t.a.op == OP_EX && t.b.tag == :lam && t.b.ty == TY_NAT_SINGLETON &&
    binop_opcode(t.b.b) == OP_AND && binop_opcode(t.b.b.a.b) == OP_EQ

# All lengths are terms. A path of symbolic length costs one fact,
# independent of the number of edges it represents.
+ DescentSearch
  -> new(@search, @prover, @goal, @hints, @context, @diagnose)
    @k = @prover.k
    @normal = NormalizationSearch.new(@search, @prover, @goal, @hints, @context, false)
    @squares = []
    @weak = []
    @units = nil

  -> square(r)
    @squares.each -> (pair)
      if tm_eq(pair[0], r)
        return pair[1]
    proof = @search.diamond(r, @context)
    @squares.push([r, proof])
    proof

  # Never ask the termination search to justify its own premise.
  -> weak(r)
    @weak.each -> (pair)
      if tm_eq(pair[0], r)
        return pair[1]
    proof = @normal.weak(r)
    if proof == nil
      proof = @normal.use_rule("relation.weak_of_terminating", [r], [nil])
    @weak.push([r, proof])
    proof

  # A unit decrease is stronger than the usual strict ranking. Only
  # use it after matching the complete quantified premise.
  -> units()
    if @units == nil
      @units = []
      @context.each -> (th)
        q = dest_unop_op(th.concl, OP_ALL)
        if q == nil || q.tag != :lam
          next
        v = dest_unop_op(q.b, OP_ALL)
        if v == nil || v.tag != :lam || binop_opcode(v.b) != OP_IMP || binop_opcode(v.b.b) != OP_EQ
          next
        edge = v.b.a.b
        value = v.b.b.a.b
        if edge.tag != :app || edge.a.tag != :app || value.tag != :app
          next
        r = edge.a.a
        p = value.a
        if !tm_closed_bound?(r) || !tm_closed_bound?(p)
          next
        rule = @search.rule("relation.unit_rank", [r, p])
        check = rule == nil ? @search.rule("relation.steps_cost", [r, p, mk_nat(0)]) : rule
        if check != nil && binop_opcode(check.concl) == OP_IMP && tm_eq(check.concl.a.b, th.concl)
          @units.push([r, p, th, rule])
    @units

  -> global_proof(r, goal)
    if goal.a.op == OP_EX
      units().each -> (entry)
        if entry[3] != nil && tm_eq(entry[0], r) && tm_eq(entry[3].concl.b, goal)
          return @k.mp(entry[3], entry[2])
    d = square(r)
    if d == nil
      return nil
    evidence = weak(r)
    if evidence == nil
      return nil
    if goal.a.op != OP_EX
      return @normal.use_rule("relation.diamond_terminating", [r], [d, evidence])
    ["relation.diamond_exact_rank", "relation.diamond_rank"].each -> (name)
      proof = @normal.use_rule(name, [r], [d, evidence])
      if proof != nil && tm_eq(proof.concl, goal)
        return proof
    nil

  # Only the given starting state needs a terminating path.
  -> stop(r, x)
    d = square(r)
    if d == nil
      return nil
    known = @normal.use_rule("relation.diamond_stop_of_terminal", [r, x], [d, nil])
    if known != nil
      return known
    evidence = weak(r)
    if evidence != nil
      wf = @normal.use_rule("relation.diamond_terminating", [r], [d, evidence])
      return @normal.use_rule("relation.no_path", [r, x], [wf])
    @context.each -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      if q == nil || q.tag != :lam
        next
      edge = dest_unop_op(q.b, OP_NOT)
      if edge == nil || edge.tag != :app || edge.a.tag != :app || !tm_eq(edge.a.a, r) || !tm_closed_bound?(edge.a.b)
        next
      rule = @normal.use_rule("relation.diamond_stop", [r, x, edge.a.b], [d])
      if rule == nil || binop_opcode(rule.concl) != OP_IMP
        next
      path = rule.concl.a.b
      if path.tag != :app || path.a.tag != :app
        next
      witness = RelationPaths.new(@prover).prove(@goal.with_concl(path), @hints)
      if witness != nil
        proof = @search.apply_step(@search.apply_step(rule, witness), th)
        if proof != nil
          return proof
    nil

  -> specialize(th, args)
    args.each -> (arg)
      if th == nil
        return nil
      q = dest_unop_op(th.concl, OP_ALL)
      if q == nil || q.tag != :lam || !ty_eq(q.ty, type_of(arg))
        return nil
      th = @k.spec(arg, th)
    th

  # Record relation, length, start, end and the original path proof.
  -> paths()
    paths = []
    @context.each -> (th)
      p = th.concl
      if p.tag == :app && p.a.tag == :app
        rn = dest_binop(p.a.a, "relation.steps")
        if rn != nil
          paths.push([rn[0], rn[1], p.a.b, p.b, th])
    paths

  -> same_length(a, b)
    r = a[0]
    args = [r, a[1], b[1], a[2], a[3]]
    d = square(r)
    if d != nil
      proof = @normal.use_rule("relation.diamond_length", args + [b[3]], [d, a[4], b[4], nil, nil])
      if proof != nil
        return proof
    if !tm_eq(a[3], b[3])
      return nil
    units().each -> (entry)
      if tm_eq(entry[0], r)
        full = [r, entry[1], a[1], b[1], a[2], a[3]]
        same = @normal.use_rule("relation.steps_exact_length", full, [entry[2], a[4], b[4]])
        if same != nil
          return same
        # Cancel the shared endpoints in the two checked cost identities.
        costs = []
        [a, b].each -> (path)
          law = @normal.use_rule("relation.steps_cost", [r, entry[1], path[1]], [entry[2]])
          cost = @search.apply_step(specialize(law, [path[2], path[3]]), path[4])
          if cost == nil
            return nil
          costs.push(cost)
        return @prover.auto_arithmetic_proof(@goal.with_concl(@k.eq_tm(a[1], b[1])), costs, [1])
    if d == nil
      return nil
    evidence = weak(r)
    same = @normal.use_rule("relation.diamond_paths_equal", args, [d, evidence, a[4], b[4]])
    if same != nil || evidence == nil
      return same
    # The rank need not be named. Keep the chosen function local to the
    # proof of equal length and discharge it with existential elimination.
    rank = @normal.use_rule("relation.diamond_exact_rank", [r], [d, evidence])
    if rank == nil || dest_unop_op(rank.concl, OP_EX) == nil || rank.concl.b.tag != :lam
      return nil
    pair = dest_lam_fresh(rank.concl.b, @goal.all_terms + rank.hyps + a[4].hyps + b[4].hyps)
    full = [r, pair[0], a[1], b[1], a[2], a[3]]
    proof = @normal.use_rule("relation.steps_exact_length", full, [@k.assume(pair[1]), a[4], b[4]])
    proof == nil ? nil : @k.choose(pair[0], rank, proof)

  -> prefix(a, b, bound)
    d = square(a[0])
    if d == nil
      return nil
    name = bound ? "relation.diamond_bound" : "relation.diamond_remaining"
    step = @normal.use_rule(name, [a[0], a[1]], [d])
    step = specialize(step, [b[1], a[2], b[3], a[3]])
    step = @search.apply_step(step, b[4])
    if step == nil || binop_opcode(step.concl) != OP_IMP
      return nil
    done = @normal.fact(step.concl.a.b)
    done == nil ? nil : @search.apply_step(@k.mp(step, done), a[4])

  # Countermodels for comparing two path lengths. A single edge with
  # the empty prefix refutes the wrong bound. Two paths around a
  # triangle refute equality even with termination and confluence. If
  # the diamond is required, a loop can witness unequal lengths only
  # when there is no normalization or terminal-state requirement.
  -> length_model(a, b, eq)
    r = a[0]
    m = a[1]
    n = b[1]
    x = a[2]
    y = a[3]
    z = b[3]
    if !@diagnose || !@hints.empty?() || ![r, m, n, x, y, z].all?(-> (v) v.tag == :var)
      return
    if x.ty.tag != :v || tm_eq(m, n) || tm_eq(x, y) || tm_eq(x, z)
      return
    d = false
    weak = false
    ty = false
    tz = false
    det = @search.rule("relation.diamond_of_deterministic", [r])
    @context.each -> (th)
      if th == a[4] || th == b[4]
        next
      p = th.concl
      if p.tag == :app && tm_eq(p.b, r)
        if is_const?(p.a, "relation.diamond")
          d = true
          next
        if is_const?(p.a, "relation.weakly_normalizing") || is_const?(p.a, "relation.terminating")
          weak = true
          next
        if is_const?(p.a, "relation.confluent") || is_const?(p.a, "relation.locally_confluent")
          next
      if det != nil && binop_opcode(det.concl) == OP_IMP && tm_eq(det.concl.a.b, p)
        d = true
        next
      q = dest_unop_op(p, OP_ALL)
      if q == nil || q.tag != :lam
        return
      edge = dest_unop_op(q.b, OP_NOT)
      if edge == nil || edge.tag != :app || edge.a.tag != :app || !tm_eq(edge.a.a, r) ||
          edge.b.tag != :bnd || edge.b.idx != 0
        return
      if tm_eq(edge.a.b, y)
        ty = true
      elsif tm_eq(edge.a.b, z)
        tz = true
      else
        return
    common = tm_eq(y, z)
    if !common && (!tz || (eq && !ty))
      arcs = "0→1"
      finish = tz ? 0 : 1
      other = 1 - finish
      first = finish
      second = other
    elsif !d
      arcs = "0→1, 1→2, 0→2"
      finish = 2
      other = 2
      first = 2
      second = 1
    elsif !weak && !ty && !tz
      arcs = "0→0"
      finish = 0
      other = 0
      first = 1
      second = 0
    else
      return
    nodes = x.name + "=0, " + y.name + "=" + finish.to_s
    if !common
      nodes += ", " + z.name + "=" + other.to_s
    @prover.fail("auto failed\n  counterexample: " + r.name + " = {" + arcs + "}, " + nodes +
      ", " + m.name + "=" + first.to_s + ", " + n.name + "=" + second.to_s)

  -> lengths(t)
    facts = paths()
    eq = binop_opcode(t) == OP_EQ
    bound = binop_opcode(t) == OP_LE
    facts.each -> (a)
      if eq && t.a.b.tag == :app
        units().each -> (entry)
          if tm_eq(entry[0], a[0])
            law = @normal.use_rule("relation.steps_cost", [a[0], entry[1], a[1]], [entry[2]])
            proof = @search.apply_step(specialize(law, [a[2], a[3]]), a[4])
            if proof != nil && tm_eq(proof.concl, t)
              return proof
            if proof != nil && binop_opcode(proof.concl) == OP_EQ && tm_eq(proof.concl.b, t.a.b) && tm_eq(proof.concl.a.b, t.b)
              return @k.sym(proof)
      if t.a.op == OP_NOT
        d = square(a[0])
        if d != nil
          proof = @normal.use_rule("relation.diamond_blocked", [a[0], a[1], a[2], a[3]], [d, a[4], nil])
          if proof != nil && tm_eq(proof.concl, t)
            return proof
        next
      if (eq || bound) && !tm_eq(t.a.b, a[1])
        next
      facts.each -> (b)
        if !tm_eq(a[0], b[0]) || !tm_eq(a[2], b[2]) || ((eq || bound) && !tm_eq(t.b, b[1]))
          next
        proof = eq ? same_length(a, b) : prefix(a, b, bound)
        if proof == nil && bound && tm_eq(a[3], b[3])
          same = same_length(a, b)
          if same != nil
            proof = @normal.use_rule("relation.length_le", [a[1], b[1]], [same])
        if proof != nil && tm_eq(proof.concl, t)
          return proof
        if eq || bound
          length_model(a, b, eq)
    nil
