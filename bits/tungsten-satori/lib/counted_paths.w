# A length witness, an endpoint witness and a split point are distinct
# requests. Only the marked positions may depend on the bound variable.
-> counted_steps(t)
  if t.tag != :app || t.a.tag != :app
    return nil
  rn = dest_binop(t.a.a, "relation.steps")
  rn == nil ? nil : [rn[0], rn[1], t.a.b, t.b]

-> counted_slot?(t)
  t.tag == :bnd && t.idx == 0

-> counted_request(t)
  if t.tag != :app
    return nil
  if t.a.op != OP_EX || t.b.tag != :lam
    path = dest_binop(t.a, "relation.has_path")
    if path != nil
      return [path[0], path[1], t.b, nil]
    return counted_steps(t)
  body = t.b.b
  if binop_opcode(body) == OP_AND
    a = counted_steps(body.a.b)
    b = counted_steps(body.b)
    if a != nil && b != nil && counted_slot?(a[3]) && counted_slot?(b[2]) &&
        tm_eq(a[0], b[0]) && tm_closed_bound?(body.a.b.a) && tm_closed_bound?(body.b.a.a) && tm_closed_bound?(b[3])
      return [a[0], a[1], a[2], b[3], b[1]]
    return nil
  path = counted_steps(body)
  if path != nil && counted_slot?(path[3]) && tm_closed_bound?(body.a)
    return [path[0], path[1], path[2], nil]
  if path != nil && counted_slot?(path[1]) && tm_closed_bound?(path[0]) &&
      tm_closed_bound?(path[2]) && tm_closed_bound?(path[3])
    return [path[0], nil, path[2], path[3]]
  nil

+ CountedPaths
  -> new(@search, @prover)
    @k = @prover.k
    @graph = RelationPaths.new(@prover)
    @ctx = RingCtx.new("nat")

  # All costs share an atom table. A truncated subtraction stays opaque.
  -> cost(t)
    if !ty_eq(type_of(t), ty_nat) || !@prover.auto_small_term?(t, [128])
      return nil
    begin
      recurrence_ring_cost(t, "nat", [96])
    rescue large
      return nil
    ring_norm(t, "nat", @ctx)

  -> collect(th)
    p = th.concl
    if @fuel <= 0 || p.tag != :app || p.a.tag != :app
      return
    @fuel -= 1
    if binop_opcode(p) == OP_AND
      collect(@k.conj1(th))
      collect(@k.conj2(th))
    elsif binop_opcode(p) == OP_EQ
      @eqs.push(th)
    elsif tm_eq(p.a.a, @rel)
      @edges.push(th)
    else
      path = counted_steps(p)
      if path != nil && tm_eq(path[0], @rel)
        @edges.push(th)
        if tm_eq(path[1], mk_nat(0))
          same = @search.rule("relation.steps_zero", [@rel, path[2], path[3]])
          if same != nil && binop_opcode(same.concl) == OP_EQ && tm_eq(same.concl.a.b, p) &&
              tm_eq(same.concl.b, @k.eq_tm(path[2], path[3]))
            @eqs.push(@k.eq_mp(same, th))

  # Every polynomial coefficient is nonnegative, so an overshoot in
  # any monomial rules out an exact match along this branch.
  -> within(a, b)
    a.each -> (id, q)
      if b[id] == nil || q[0] > b[id][0]
        return false
    true

  # For a prefix, any excess in a monomial is immaterial. Keep it
  # out of the visited key but retain the full length in the proof.
  -> capped(length)
    used = {}
    @want.each -> (id, q)
      current = length[id]
      if current != nil
        used[id] = current[0] > q[0] ? q : current
    used

  -> fits(length)
    within(length, @want) || @factors.any?(-> (pair) within(length, pair[0]))

  -> repetitions(length)
    if @length.tag == :lit && length.size == 1 && length[0] != nil
      n = length[0][0]
      if n > 0 && @length.val % n == 0
        return mk_nat(@length.val / n)
    @factors.each -> (pair)
      if poly_eq?(length, pair[0])
        return pair[1]
    nil

  # Entries are [vertex, accumulated length, parent index, fact, depth].
  # Match the destination before enqueuing. A positive cycle can revisit
  # a state, while a zero-length cycle can never consume the budget.
  -> route()
    @repeat = nil
    src = @graph.vertex(@start)
    dst = @finish == nil ? nil : @graph.vertex(@finish)
    if @want.empty?() && (dst == nil || src == dst)
      return []
    @factors = []
    closed = @finish != nil && tm_eq(@start, @finish)
    if closed && binop_opcode(@length) == OP_MUL
      a = @length.a.b
      b = @length.b
      @factors = [[ring_norm(a, "nat", @ctx), b], [ring_norm(b, "nat", @ctx), a]]
    adj = {}
    @edges.each -> (th)
      p = th.concl
      n = tm_eq(p.a.a, @rel) ? mk_nat(1) : p.a.a.b
      w = cost(n)
      if w != nil && (dst == nil || fits(w))
        v = @graph.vertex(p.a.b)
        if adj[v] == nil
          adj[v] = []
        adj[v].push([@graph.vertex(p.b), w, th])
    queue = [[src, {}, -1, nil, 0]]
    seen = {src => {"" => true}}
    i = 0
    fuel = 8192
    while i < queue.size && queue.size <= 2048
      row = queue[i]
      edges = adj[row[0]]
      if edges != nil && row[4] < 128
        edges.each -> (edge)
          fuel -= 1
          if fuel < 0
            return nil
          v = edge[0]
          length = poly_add(row[1], edge[1])
          if dst == nil
            length = capped(length)
          hit = (dst == nil || v == dst) && poly_eq?(length, @want)
          if !hit && closed && v == src
            @repeat = repetitions(length)
          if hit || @repeat != nil
            steps = [edge[2]]
            while i > 0
              steps.push(queue[i][3])
              i = queue[i][2]
            return steps.reverse
          if dst != nil && !fits(length)
            next
          if seen[v] == nil
            seen[v] = {}
          key = poly_key(length)
          if !seen[v].has_key?(key)
            seen[v][key] = true
            queue.push([v, length, i, edge[2], row[4] + 1])
      i += 1
    nil

  -> replay(steps)
    path = nil
    x = @start
    steps.each_with_index -> (th, i)
      p = th.concl
      y = i + 1 == steps.size && @finish != nil ? @finish : p.b
      step = @graph.transport(th, x, y, p.a.a)
      if step == nil
        return nil
      if tm_eq(p.a.a, @rel)
        step = @search.apply_step(@search.rule("relation.steps_edge", [@rel, x, y]), step)
      if step == nil || counted_steps(step.concl) == nil
        return nil
      if path == nil
        path = step
      else
        args = [@rel, path.concl.a.a.b, step.concl.a.a.b, @start, x, y]
        join = @search.rule("relation.steps_concat", args)
        path = @search.apply_step(@search.apply_step(join, path), step)
        if path == nil || counted_steps(path.concl) == nil
          return nil
      x = y
    if path == nil
      path = @search.rule("relation.steps_empty", [@rel, x])
      if path == nil || counted_steps(path.concl) == nil
        return nil
      if @finish != nil
        path = @graph.transport(path, x, @finish, path.concl.a.a)
    path

  # A longer path supplies a prefix even if its internal vertices
  # never occur in the context. Reify only the unused suffix length.
  -> prefix(path)
    p = path.concl
    n = p.a.a.b
    intro = @search.rule("relation.steps_path", [@rel, n, @start, p.b])
    proof = @search.apply_step(intro, path)
    if proof == nil
      return nil
    if tm_eq(n, @length)
      return proof
    rest = poly_add(ring_norm(n, "nat", @ctx), poly_scale(@want, Q_NEG_ONE))
    take = nil
    needed = @length
    if !rest.empty?()
      atoms = {}
      @ctx.atoms.each -> (key, bucket)
        bucket.each -> (entry) atoms[entry[1]] = entry[0]
      begin
        unused = polynomial_coefficients(@k, ty_nat, @ctx, rest, atoms, nil, nil, 0)[1][0]
      rescue large
        return nil
      take = @search.rule("relation.path_take", [@rel, @length, unused, @start])
      if take == nil
        return nil
      needed = @search.binary("+", @length, unused)
    if !tm_eq(n, needed)
      eq = @k.mk_comb(@k.refl(proof.concl.a.a), @k.ring_eq(n, needed))
      proof = @k.eq_mp(@k.mk_comb(eq, @k.refl(@start)), proof)
    take == nil ? proof : @search.apply_step(take, proof)

  # For free states and positive edge assumptions the literal graph
  # itself is a model. Check the exact frontier independently of search.
  -> counterexample(goal)
    if @rel.tag != :var || @start.tag != :var || @start.ty.tag != :v || @length.tag != :lit ||
        @length.val > 64 || (@finish != nil && @finish.tag != :var)
      return
    edges = []
    goal.hyps.each -> (h)
      p = h[1]
      if p.tag != :app || p.a.tag != :app || !tm_eq(p.a.a, @rel) || p.a.b.tag != :var || p.b.tag != :var
        return
      edges.push([p.a.b.name, p.b.name])
    front = {@start.name => true}
    i = 0
    while i < @length.val
      later = {}
      edges.each -> (e)
        if front.has_key?(e[0])
          later[e[1]] = true
      front = later
      i += 1
    if @finish == nil ? front.empty?() : !front.has_key?(@finish.name)
      arcs = edges.map(-> (e) e.join("→"))
      @prover.fail("auto failed\n  counterexample: " + @rel.name + " = {" + arcs.join(", ") +
        "}, steps(" + @start.name + ", " + i.to_s + ") = {" + front.keys.sort.join(", ") + "}")

  -> prove(goal, hints, request, diagnose)
    @rel = request[0]
    @length = request[1]
    @start = request[2]
    @finish = request[3]
    ty = type_of(@start)
    if !ty_eq(type_of(@rel), ty_funs([ty, ty], ty_bool)) || (@finish != nil && !ty_eq(ty, type_of(@finish)))
      return nil
    if @length == nil
      intro = @search.rule("reachable.length", [@rel, @start, @finish])
      if intro == nil || binop_opcode(intro.concl) != OP_IMP
        return nil
      reach = intro.concl.a.b
      if reach.tag != :app || reach.a.tag != :app || dest_unop(reach.a.a, "reachable") == nil
        return nil
      sub = Goal.new(goal.fixes, goal.hyps, reach)
      proof = @graph.prove(sub, hints)
      return proof == nil ? nil : @search.apply_step(intro, proof)
    split = nil
    if request.size == 5
      split = @search.rule("relation.steps_split", [@rel, @length, request[4], @start, @finish])
      if split == nil
        return nil
      @length = @search.binary("+", @length, request[4])
    @want = cost(@length)
    if @want == nil
      return nil
    @fuel = 256
    @edges = []
    @eqs = []
    goal.hyps.each -> (h) collect(@k.assume(h[1]))
    hints.each -> (th) collect(th)
    @graph.register(@start, @finish == nil ? @start : @finish, @edges, @eqs)
    steps = route()
    if steps == nil
      if diagnose && hints.empty?()
        counterexample(goal)
      return nil
    path = replay(steps)
    if path == nil
      return nil
    if @finish == nil
      proof = prefix(path)
      if proof != nil && goal.concl.a.op == OP_EX
        return @search.apply_step(@search.rule("relation.path_endpoint", [@rel, @length, @start]), proof)
      return proof
    if @repeat != nil
      args = [@rel, path.concl.a.a.b, @repeat, @start]
      path = @search.apply_step(@search.rule("relation.steps_repeat", args), path)
      if path == nil || counted_steps(path.concl) == nil
        return nil
    p = path.concl
    if !tm_eq(p.a.a.b, @length)
      same = @k.mk_comb(@k.refl(p.a.a.a), @k.ring_eq(p.a.a.b, @length))
      eq = @k.mk_comb(@k.mk_comb(same, @k.refl(@start)), @k.refl(@finish))
      path = @k.eq_mp(eq, path)
    split == nil ? path : @search.apply_step(split, path)
