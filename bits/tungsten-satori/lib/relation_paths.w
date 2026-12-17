# Search only the directed edges in the context. Reconstruct a shortest
# path with the kernel, so cycles and unused hints cost no proof steps.
+ RelationPaths
  -> new(@prover)
    @k = @prover.k

  # Instantiate the element type of a closed prelude rule. Check the
  # statements too, since user modules can supply their own definitions.
  -> loaded(name, first)
    th = @prover.auto_loaded_rule(name)
    if th == nil
      return nil
    q = dest_unop_op(th.concl, OP_ALL)
    if q == nil || q.tag != :lam
      return nil
    types = {}
    tm_tyvars(th.concl).each -> (v) types[v] = true
    mt = Matcher.new({}, types)
    if !mt.match_ty(q.ty, type_of(first))
      return nil
    @k.inst_type(th, mt.ty)

  -> arc(x, y)
    mk_app(mk_app(@rel, x), y)

  -> transitivity(ty)
    x = mk_var(fresh_name("x", [@rel]), ty)
    y = mk_var(fresh_name("y", [@rel, x]), ty)
    z = mk_var(fresh_name("z", [@rel, x, y]), ty)
    body = @k.bin("⇒", arc(x, y), @k.bin("⇒", arc(y, z), arc(x, z)))
    @k.quant("∀", x, @k.quant("∀", y, @k.quant("∀", z, body)))

  -> add(th)
    p = th.concl
    if @fuel <= 0 || p.tag != :app || p.a.tag != :app
      return
    @fuel -= 1
    if binop_opcode(p) == OP_AND
      add(@k.conj1(th))
      add(@k.conj2(th))
      return
    if tm_eq(p.a.a, @rel) || (@edge != nil && tm_eq(p.a.a, @edge))
      @edges.push(th)
    elsif binop_opcode(p) == OP_EQ
      @equalities.push(th)

  # Name each vertex by its congruence class. Register all endpoints
  # before indexing edges, because a later equality can merge classes.
  -> index(start, finish)
    @cc = CongruenceClosure.new(@k)
    @cc.node(start)
    @cc.node(finish)
    @edges.each -> (th)
      @cc.node(th.concl.a.b)
      @cc.node(th.concl.b)
    @equalities.each -> (th) @cc.add(th.concl.a.b, th.concl.b, th)
    if !@equalities.empty?()
      @cc.prepare(16)
    @adj = {}
    @edges.each -> (th)
      key = vertex(th.concl.a.b)
      if @adj[key] == nil
        @adj[key] = []
      @adj[key].push(th)

  -> vertex(t)
    @cc.root(@cc.node(t))

  -> path(start, finish)
    # A nonempty cycle proves R x x by transitivity. Check the
    # destination before skipping a previously visited vertex.
    queue = u16[0]
    queue.push(start)
    via = {start => nil}
    i = 0
    while i < queue.size
      edges = @adj[queue[i]]
      i += 1
      if edges == nil
        next
      edges.each -> (th)
        y = vertex(th.concl.b)
        if y == finish
          result = [th]
          x = vertex(th.concl.a.b)
          while x != start
            prev = via[x]
            result.push(prev)
            x = vertex(prev.concl.a.b)
          return result
        if !via.has_key?(y)
          via[y] = th
          queue.push(y)
    nil

  # The index supplies candidates only. Replay every change of
  # endpoint, including congruence under arbitrary function symbols.
  -> transport(th, x, y)
    p = th.concl
    if tm_eq(x, p.a.b) && tm_eq(y, p.b)
      return th
    left = @cc.prove(p.a.b, x, 16)
    right = @cc.prove(p.b, y, 16)
    if left == nil || right == nil
      return nil
    @k.eq_mp(@k.mk_comb(@k.mk_comb(@k.refl(@rel), left), right), th)

  -> lift_rule(ty)
    rule = loaded("reachable.of_edge", @edge)
    if rule == nil
      return nil
    lift = @k.spec(@edge, rule)
    a = mk_var(fresh_name("a", [@rel]), ty)
    b = mk_var(fresh_name("b", [@rel, a]), ty)
    body = @k.bin("⇒", mk_app(mk_app(@edge, a), b), arc(a, b))
    tm_eq(lift.concl, @k.quant("∀", a, @k.quant("∀", b, body))) ? lift : nil

  -> prove(goal, hints)
    t = goal.concl
    @rel = t.a.a
    start = t.a.b
    finish = t.b
    @edge = @rel.tag == :app && is_const?(@rel.a, "reachable") ? @rel.b : nil
    subset = is_const?(@rel, "subset")
    if @edge == nil && !subset && hints.empty?() && !goal.hyps.any?(-> (h) dest_unop_op(h[1], OP_ALL) != nil)
      return nil
    if !ty_eq(type_of(start), type_of(finish)) || goal.hyps.size + hints.size > 128
      return nil
    if @edge != nil
      ty = type_of(@edge)
      if !ty.fun?() || !ty_eq(ty.dom, type_of(start)) || !ty_eq(ty.cod, ty_fun(ty.dom, ty_bool))
        return nil
    @edges = []
    @equalities = []
    # At most two ground nodes per fact, plus the two query endpoints.
    @fuel = 256
    goal.hyps.each -> (h) add(@k.assume(h[1]))
    hints.each -> (th) add(th)
    if @edges.empty?() && @edge == nil
      return nil
    index(start, finish)
    if @edge != nil && vertex(start) == vertex(finish)
      refl = loaded("reachable.refl", @edge)
      if refl != nil
        v = mk_var(fresh_name("x", [@rel]), type_of(start))
        base = @k.spec(@edge, refl)
        if tm_eq(base.concl, @k.quant("∀", v, arc(v, v)))
          return transport(@k.spec(start, base), start, finish)
    steps = path(vertex(start), vertex(finish))
    if steps == nil
      return nil
    trans = nil
    if steps.size > 1
      law = transitivity(type_of(start))
      if @edge != nil
        rule = loaded("reachable.trans", @edge)
        if rule != nil
          trans = @k.spec(@edge, rule)
      elsif subset
        trans = loaded("set.subset_trans", start)
      if trans == nil || !tm_eq(trans.concl, law)
        trans = hints.find(-> (th) tm_eq(th.concl, law))
        if trans == nil
          h = goal.hyps.find(-> (entry) tm_eq(entry[1], law))
          if h == nil
            return nil
          trans = @k.assume(h[1])
    lift = nil
    proof = nil
    while !steps.empty?()
      step = steps.pop
      x = step.concl.a.b
      y = step.concl.b
      if @edge != nil && tm_eq(step.concl.a.a, @edge)
        if lift == nil
          lift = lift_rule(type_of(start))
          if lift == nil
            return nil
        rule = @k.spec(y, @k.spec(x, lift))
        step = @k.mp(rule, step)
      x = proof == nil ? start : proof.concl.b
      y = steps.empty?() ? finish : y
      step = transport(step, x, y)
      if step == nil
        return nil
      if proof == nil
        proof = step
      else
        rule = @k.spec(y, @k.spec(x, @k.spec(start, trans)))
        proof = @k.mp(@k.mp(rule, proof), step)
    proof
