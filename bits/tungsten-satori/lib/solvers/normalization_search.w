# Recognize only the named normalization goals. An existential function
# can also be an infinite path or a ranking, handled by RankingSearch.
-> normalization_relation(t)
  if is_const?(t.a, "relation.weakly_normalizing")
    return t.b
  if t.a.tag == :app && (is_const?(t.a.a, "relation.canonical") || is_const?(t.a.a, "relation.normalizer"))
    return t.a.b
  if t.a.op == OP_EX && t.b.tag == :lam
    pair = dest_binop(t.b.b, "relation.normalizer")
    if pair != nil && pair[1].tag == :bnd && pair[1].idx == 0 && tm_closed_bound?(pair[0])
      return pair[0]
  nil

-> normalization_separation(t)
  if t.a.op != OP_NOT
    return nil
  p = t.b
  if p.tag != :app
    return nil
  if p.a.tag == :app && p.a.a.tag == :app && is_const?(p.a.a.a, "relation.joinable")
    return [p.a.a.b, p.a.b, p.b]
  if p.a.op != OP_EX || p.b.tag != :lam || binop_opcode(p.b.b) != OP_AND
    return nil
  left = ranking_endpoint(p.b.b.a.b)
  right = ranking_endpoint(p.b.b.b)
  if left == nil || right == nil || !tm_eq(left[0], right[0])
    return nil
  [left[0], left[1], right[1]]

+ NormalizationSearch
  -> new(@search, @prover, @goal, @hints, @context, @diagnose)
    @k = @prover.k
    @maps = nil

  -> fact(p)
    @context.find(-> (th) tm_eq(th.concl, p))

  # A nil argument requests the exact premise from the context.
  -> use_rule(name, args, proofs)
    step = @search.rule(name, args)
    proofs.each -> (proof)
      if step == nil || binop_opcode(step.concl) != OP_IMP
        return nil
      if proof == nil
        proof = fact(step.concl.a.b)
      if proof == nil
        return nil
      step = @search.apply_step(step, proof)
    step

  # These patterns propose a relation and a map. Every use below
  # checks the full statement, including binder order and endpoints.
  -> candidate(p)
    if p.tag != :app
      return nil
    if p.a.tag == :app && (is_const?(p.a.a, "relation.canonical") || is_const?(p.a.a, "relation.normalizer"))
      return [p.a.b, p.b]
    if p.a.op != OP_ALL || p.b.tag != :lam
      return nil
    body = p.b.b
    if body.tag != :app
      return nil
    if body.a.op == OP_ALL && body.b.tag == :lam
      law = body.b.b
      if binop_opcode(law) != OP_IMP || binop_opcode(law.b) != OP_EQ
        return nil
      edge = law.a.b
      lhs = law.b.a.b
      if edge.tag != :app || edge.a.tag != :app || lhs.tag != :app
        return nil
      rel = edge.a.a
      f = lhs.a
    else
      if body.a.tag != :app || body.b.tag != :app
        return nil
      rel = dest_unop(body.a.a, "reachable")
      f = body.b.a
    if rel == nil || !tm_closed_bound?(rel) || !tm_closed_bound?(f)
      return nil
    ty = type_of(rel)
    ft = type_of(f)
    if !ty.fun?() || !ty_eq(ty.cod, ty_fun(ty.dom, ty_bool)) || !ft.fun?() || !ty_eq(ft.dom, ty.dom)
      return nil
    [rel, f]

  -> maps()
    if @maps == nil
      @maps = []
      @context.each -> (th)
        pair = candidate(th.concl)
        if pair != nil && !@maps.any?(-> (m) tm_eq(m[0], pair[0]) && tm_eq(m[1], pair[1]))
          @maps.push(pair)
    @maps

  -> canonical(r, f)
    given = use_rule("relation.canonical_of_normalizer", [r, f], [nil])
    if given != nil
      return given
    rule = @search.rule("relation.canonical_intro", [r, f])
    if rule == nil || binop_opcode(rule.concl) != OP_IMP || binop_opcode(rule.concl.b) != OP_IMP
      return nil
    known = fact(rule.concl.b.b)
    known == nil ? use_rule("relation.canonical_intro", [r, f], [nil, nil]) : known

  -> normalizer(r, f)
    use_rule("relation.normalizer_intro", [r, f], [canonical(r, f), nil])

  -> confluent(r)
    known = use_rule("relation.confluent_of_unique", [r], [nil])
    if known != nil
      return known
    maps().each -> (pair)
      if tm_eq(pair[0], r)
        proof = use_rule("relation.confluent_of_canonical", pair, [canonical(r, pair[1])])
        if proof != nil
          return proof
    nil

  -> weak(r)
    known = @context.find -> (th)
      p = dest_unop(th.concl, "relation.weakly_normalizing")
      p != nil && tm_eq(p, r)
    if known != nil
      return known
    ["relation.weak_intro", "relation.weak_of_unique"].each -> (name)
      proof = use_rule(name, [r], [nil])
      if proof != nil
        return proof
    maps().each -> (pair)
      if tm_eq(pair[0], r)
        proof = use_rule("relation.weak_of_terminal_map", pair, [nil, nil])
        if proof == nil
          proof = use_rule("relation.weak_of_normalizer", pair, [normalizer(r, pair[1])])
        if proof != nil
          return proof
    nil

  -> prove(r, target)
    if target.a.tag == :app
      if is_const?(target.a.a, "relation.canonical")
        return canonical(r, target.b)
      return normalizer(r, target.b)
    if target.a.op == OP_EX
      conf = @search.confluence(@context, nil)
      if conf == nil
        return nil
    evidence = weak(r)
    if evidence == nil
      evidence = @search.with_termination(@search.rule("relation.weak_of_terminating", [r]), @context, false)
    if evidence == nil || target.a.op != OP_EX
      return evidence
    use_rule("relation.normalizer_exists", [r], [conf, evidence])

  -> join(r, x, y)
    maps().each -> (pair)
      if tm_eq(pair[0], r)
        f = pair[1]
        same = fact(@k.eq_tm(mk_app(f, x), mk_app(f, y)))
        if same == nil
          reverse = fact(@k.eq_tm(mk_app(f, y), mk_app(f, x)))
          if reverse != nil
            same = @k.sym(reverse)
        if same == nil
          same = invariant(pair, x, y)
        if same != nil
          land = use_rule("relation.canonical_land", pair, [canonical(r, f)])
          proof = use_rule("relation.join_of_equal", [r, f, x, y], [land, same])
          if proof != nil
            return proof
    nil

  # Index equality proofs on the images of edges, paths and joins.
  # Congruence closure handles both orientations and explicit equations
  # between images. Only the chosen explanation enters the final proof.
  -> index_fact(cc, th, pair, keep, lift, budget)
    p = th.concl
    if budget[0] <= 0 || p.tag != :app || p.a.tag != :app
      return
    budget[0] -= 1
    if binop_opcode(p) == OP_AND
      index_fact(cc, @k.conj1(th), pair, keep, lift, budget)
      index_fact(cc, @k.conj2(th), pair, keep, lift, budget)
      return
    if binop_opcode(p) == OP_EQ
      cc.add(p.a.b, p.b, th)
      return
    r = pair[0]
    f = pair[1]
    left = p.a.b
    right = p.b
    rel = p.a.a
    if tm_eq(rel, r)
      law = keep
    elsif rel.tag == :app && tm_eq(rel.b, r) && is_const?(rel.a, "reachable")
      law = lift
    elsif rel.tag == :app && tm_eq(rel.b, r) && is_const?(rel.a, "relation.joinable")
      proof = use_rule("relation.invariant_eq", [r, f, left, right], [keep, th])
      if proof != nil && binop_opcode(proof.concl) == OP_EQ
        cc.add(proof.concl.a.b, proof.concl.b, proof)
      return
    else
      return
    proof = @search.apply_step(@k.spec(right, @k.spec(left, law)), th)
    if proof != nil && binop_opcode(proof.concl) == OP_EQ
      cc.add(proof.concl.a.b, proof.concl.b, proof)

  -> values(pair)
    step = @search.rule("reachable.preserve", pair)
    if step == nil || binop_opcode(step.concl) != OP_IMP
      return nil
    keep = fact(step.concl.a.b)
    if keep == nil
      keep = use_rule("relation.canonical_keep", pair, [canonical(pair[0], pair[1])])
    if keep == nil
      return nil
    lift = @search.apply_step(step, keep)
    if lift == nil
      return nil
    # User modules may provide a different theorem under the same name.
    # Check both quantifiers before specializing on any ground edge.
    ty = type_of(pair[1]).dom
    [keep, lift].each -> (law)
      q = dest_unop_op(law.concl, OP_ALL)
      if q == nil || q.tag != :lam || !ty_eq(q.ty, ty)
        return nil
      v = dest_unop_op(q.b, OP_ALL)
      if v == nil || v.tag != :lam || !ty_eq(v.ty, ty)
        return nil
    cc = CongruenceClosure.new(@k)
    budget = [128]
    @context.each -> (th) index_fact(cc, th, pair, keep, lift, budget)
    cc

  -> invariant(pair, x, y)
    f = pair[1]
    if tm_eq(x, y)
      return @k.refl(mk_app(f, x))
    cc = values(pair)
    cc == nil ? nil : cc.prove(mk_app(f, x), mk_app(f, y), 16)

  # Add the hypothetical image equality only to a private closure.
  # One saturation can then discharge any conflicting disequality,
  # including a disequality under a further function application.
  -> apart(pair, x, y)
    f = pair[1]
    left = mk_app(f, x)
    right = mk_app(f, y)
    eq = @k.eq_tm(left, right)
    known = fact(@k.neg_tm(eq))
    if known != nil
      return known
    cc = nil
    @context.each -> (th)
      p = dest_unop_op(th.concl, OP_NOT)
      if p == nil || binop_opcode(p) != OP_EQ
        next
      if cc == nil
        cc = values(pair)
        if cc == nil
          return nil
        cc.add(left, right, @k.assume(eq))
      same = cc.prove(p.a.b, p.b, 16)
      if same != nil
        return @k.not_intro(eq, @k.not_elim(th, same))
    nil

  # Interpret the two labels by disjoint looping states, each with a
  # fresh terminal successor. The map sends the whole side to its sink.
  # For a negated join, identify the query endpoints and instead check
  # that the given disequality can still separate its two arguments.
  -> countermodel(pair, x, y, negative)
    r = pair[0]
    f = pair[1]
    if !@diagnose || !@hints.empty?() || r.tag != :var || f.tag != :var || x.tag != :var || y.tag != :var
      return
    if type_of(f).dom.tag != :v || type_of(f).cod.tag != :v
      return
    inv = @search.rule("reachable.preserve", pair)
    if inv == nil || binop_opcode(inv.concl) != OP_IMP
      return
    canon = @search.rule("relation.canonical_intro", pair)
    norm = @search.rule("relation.normalizer_intro", pair)
    edges = []
    apart = nil
    @context.each -> (th)
      p = th.concl
      if tm_eq(p, inv.concl.a.b)
        next
      if canon != nil && binop_opcode(canon.concl) == OP_IMP && binop_opcode(canon.concl.b) == OP_IMP &&
          (tm_eq(p, canon.concl.a.b) || tm_eq(p, canon.concl.b.b))
        next
      if norm != nil && binop_opcode(norm.concl) == OP_IMP && binop_opcode(norm.concl.b) == OP_IMP &&
          (tm_eq(p, norm.concl.b.a.b) || tm_eq(p, norm.concl.b.b))
        next
      ne = dest_unop_op(p, OP_NOT)
      if negative && apart == nil && ne != nil && binop_opcode(ne) == OP_EQ
        a = ne.a.b
        b = ne.b
        if a.tag != :app || b.tag != :app || !tm_eq(a.a, f) || !tm_eq(b.a, f) || a.b.tag != :var || b.b.tag != :var
          return
        apart = [a.b.name, b.b.name]
        next
      if p.tag != :app || p.a.tag != :app || p.a.b.tag != :var || p.b.tag != :var
        return
      rel = p.a.a
      if !tm_eq(rel, r) && !(rel.tag == :app && is_const?(rel.a, "reachable") && tm_eq(rel.b, r))
        return
      edges.push([p.a.b.name, p.b.name])
    left = x.name
    right = y.name
    if negative
      if apart == nil
        return
      edges.push([left, right])
      left = apart[0]
      right = apart[1]
    model = separated_paths(edges, left, right, true, false, f.name)
    if model != nil
      @prover.fail("auto failed\n  counterexample: " + model)

  -> separate(target, args)
    r = args[0]
    x = args[1]
    y = args[2]
    maps().each -> (pair)
      if tm_eq(pair[0], r)
        f = pair[1]
        keep = use_rule("relation.canonical_keep", pair, [canonical(r, f)])
        proof = use_rule("relation.separate", [r, f, x, y], [keep, apart(pair, x, y)])
        if proof != nil
          return target.b.a.op == OP_EX ? use_rule("relation.separate_paths", args, [proof]) : proof
        countermodel(pair, x, y, true)
    nil

  -> terminal_value(x, y)
    if x.tag != :app || !ty_eq(type_of(x.b), type_of(y))
      return nil
    maps().each -> (pair)
      if tm_eq(pair[1], x.a)
        fixed = use_rule("relation.canonical_fixed", [pair[0], x.a, y], [canonical(pair[0], x.a), nil])
        if fixed != nil
          same = invariant(pair, x.b, y)
          if same != nil
            return @k.trans(same, fixed)
    nil

  -> equality(x, y)
    if x.tag == :app && y.tag == :app && tm_eq(x.a, y.a)
      maps().each -> (pair)
        if tm_eq(pair[1], x.a)
          if tm_eq(x.b, y)
            fixed = use_rule("relation.canonical_idempotent", [pair[0], x.a, y.b], [canonical(pair[0], x.a)])
            if fixed != nil
              return fixed
          proof = invariant(pair, x.b, y.b)
          if proof != nil
            return proof
          countermodel(pair, x.b, y.b, false)
    direct = terminal_value(x, y)
    if direct != nil
      return direct
    reverse = terminal_value(y, x)
    if reverse != nil
      return @k.sym(reverse)
    # Reduce equality of two terminal states to an ordinary join.
    # Never propagate a diagnostic about a speculative subgoal.
    @context.each -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      if q == nil || q.tag != :lam
        next
      edge = dest_unop_op(q.b, OP_NOT)
      if edge == nil || edge.tag != :app || edge.a.tag != :app || !tm_eq(edge.a.b, x)
        next
      r = edge.a.a
      if !tm_closed_bound?(r)
        next
      step = use_rule("relation.terminal_of_join", [r, x, y], [th, nil])
      if step == nil || binop_opcode(step.concl) != OP_IMP
        next
      goal = step.concl.a.b
      join = fact(goal)
      if join == nil
        join = RankingSearch.new(@prover).prove(@goal.with_concl(goal), @hints, false)
      if join != nil
        return @search.apply_step(step, join)
    nil
