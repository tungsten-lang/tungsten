# Instantiate a bundled structure's equational laws at the operands of
# the goal. CongruenceClosure composes only the instances on a proof path.
+ AlgebraLaws
  -> new(@prover)
    @k = @prover.k
    @session = @prover.session

  -> add_operand(t)
    if @operands.size < 8 && ty_eq(type_of(t), @carrier) && !@operands.any?(-> (v) tm_eq(t, v))
      @operands.push(t)

  -> pair(t)
    if t.tag != :app || t.a.tag != :app || !ty_eq(type_of(t.a.b), @carrier) || !ty_eq(type_of(t.b), @carrier)
      return
    x = t.a.b
    y = t.b
    if @pairs.size < 40 && !@pairs.any?(-> (p) tm_eq(p[0], x) && tm_eq(p[1], y) && tm_eq(p[2], t.a.a))
      @pairs.push([x, y, t.a.a])

  -> collect(t)
    if !ty_eq(type_of(t), @carrier)
      return
    add_operand(t)
    if t.tag == :app
      pair(t)
      collect(t.b)
      if t.a.tag == :app
        collect(t.a.b)

  -> record(th)
    if @fuel > 0 && binop_opcode(th.concl) == OP_EQ
      @fuel -= 1
      @graph.add(th.concl.a.b, th.concl.b, th)

  -> triple(law, a, b, c)
    if @fuel > 0
      record(@k.spec(c, @k.spec(b, @k.spec(a, law))))

  -> unary_at?(u, x)
    u.tag == :app && tm_eq(u.b, x) && ty_eq(type_of(u.a), ty_fun(@carrier, @carrier))

  # A law relating u(x) * x to a constant suggests trying the reverse
  # product too. Supply the intermediate terms for its two associations
  # under u(x) and u(u(x)). No inverse rule is assumed in this step.
  -> inverse_pairs(laws)
    @pairs.each -> (p)
      if @fuel <= 0
        break
      u = p[0]
      x = p[1]
      op = p[2]
      if !unary_at?(u, x)
        if !unary_at?(x, u)
          next
        u = p[1]
        x = p[0]
      other = mk_apps(op, [x, u])
      laws[1].each -> (law)
        if tm_contains?(law.concl, op)
          record(@k.spec(u, law))
          record(@k.spec(other, law))
      laws[3].each -> (law)
        if tm_contains?(law.concl, op)
          @pairs.each -> (q)
            if tm_eq(q[2], op)
              if tm_eq(q[0], x)
                triple(law, u, x, q[1])
              if tm_eq(q[1], x)
                triple(law, q[0], x, u)
          triple(law, u, x, u)
          triple(law, mk_app(u.a, u), u, other)
          triple(law, x, u, x)

  -> solve(goal, valid, hints)
    bundle = valid.b
    ty = type_of(bundle)
    if ty.tag != :c || !@prover.auto_small_term?(bundle, [32])
      return nil
    fields = @session.elab.laws_of(ty.name)
    if fields.empty?() || fields.size > 20
      return nil
    lhs = goal.concl.a.b
    rhs = goal.concl.b
    @carrier = type_of(lhs)
    @graph = CongruenceClosure.new(@k)
    @operands = []
    @pairs = []
    @fuel = 384
    collect(lhs)
    collect(rhs)
    facts = @prover.hyp_thms(goal) + hints
    facts.each -> (th)
      if binop_opcode(th.concl) == OP_EQ && ty_eq(type_of(th.concl.b), @carrier) &&
          @prover.auto_small_term?(th.concl, [128])
        collect(th.concl.a.b)
        collect(th.concl.b)
        record(th)
    if !@operands.any?(-> (t) tm_contains?(t, bundle))
      return nil
    laws = [[], [], [], []]
    fields.each -> (field)
      th = @prover.project_term_law(goal, bundle, field)
      if th == nil || !th.tags.empty?() || !@prover.auto_small_term?(th.concl, [128])
        next
      c = th.concl
      n = 0
      while n < 3 && dest_unop_op(c, OP_ALL) != nil && c.b.tag == :lam && ty_eq(c.b.ty, @carrier)
        n += 1
        c = c.b.b
      if binop_opcode(c) == OP_EQ && ty_eq(type_of(c.b), @carrier)
        laws[n].push(th)
    laws[0].each -> (th) record(th)
    # Unary identities expose pairs absent from the original problem, such
    # as (inverse a, a) for a cancellation goal. Include the opposite order
    # as an instantiation candidate, without assuming commutativity.
    laws[1].each -> (law)
      @operands.each -> (v)
        th = @k.spec(v, law)
        record(th)
        pair(th.concl.a.b)
        pair(th.concl.b)
    laws[2].each -> (law)
      @pairs.each -> (p)
        if @fuel <= 0
          break
        record(@k.spec(p[1], @k.spec(p[0], law)))
        record(@k.spec(p[0], @k.spec(p[1], law)))
    result = @graph.prove(lhs, rhs, 12)
    if result != nil || laws[3].empty?()
      return result
    inverse_pairs(laws)
    @graph.prepare(12)
    result = @graph.prove(lhs, rhs, 12)
    if result != nil
      return result
    # Complete just one argument of a ternary law. This builds both
    # associations of a product without enumerating all triples.
    @pairs.each -> (p)
      laws[3].each -> (law)
        if @fuel <= 0
          break
        if !tm_contains?(law.concl, p[2])
          next
        first = @k.spec(p[0], law)
        front = @k.spec(p[1], first)
        @operands.each -> (v)
          record(@k.spec(v, front))
          triple(law, v, p[0], p[1])
          if @fuel <= 0
            break
    @graph.prepare(12)
    @graph.prove(lhs, rhs, 12)
