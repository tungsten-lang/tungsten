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
  # In a chain of cuts the first binder is the outermost one. Neither
  # the relation nor any segment length may depend on a chosen vertex.
  if binop_opcode(body) == OP_AND || dest_unop_op(body, OP_EX) != nil
    cuts = 1
    while dest_unop_op(body, OP_EX) != nil && body.b.tag == :lam && cuts < 8
      cuts += 1
      body = body.b.b
    request = nil
    while cuts > 0
      if binop_opcode(body) != OP_AND
        return nil
      segment = counted_steps(body.a.b)
      if segment == nil || !tm_closed_bound?(body.a.b.a.a) ||
          segment[3].tag != :bnd || segment[3].idx != cuts - 1
        return nil
      if request == nil
        if !tm_closed_bound?(segment[2])
          return nil
        request = [segment[0], segment[1], segment[2], nil]
      else
        if segment[2].tag != :bnd || segment[2].idx != cuts || !tm_eq(segment[0], request[0])
          return nil
        request.push(segment[1])
      body = body.b
      cuts -= 1
    last = counted_steps(body)
    if last == nil || !counted_slot?(last[2]) || !tm_eq(request[0], last[0]) ||
        !tm_closed_bound?(body.a.a) || !tm_closed_bound?(last[3])
      return nil
    request[3] = last[3]
    request.push(last[1])
    return request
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

  -> replay(steps, start, finish)
    path = nil
    x = start
    steps.each_with_index -> (th, i)
      p = th.concl
      y = i + 1 == steps.size && finish != nil ? finish : p.b
      step = @graph.transport(th, x, y, p.a.a)
      if step == nil
        return nil
      if tm_eq(p.a.a, @rel)
        edge = @search.rule("relation.steps_edge", [@rel, x, y])
        if edge == nil
          step = from_equivalence("relation.steps_one", x, y, step)
        else
          step = @search.apply_step(edge, step)
      if step == nil || counted_steps(step.concl) == nil
        return nil
      if path == nil
        path = step
      else
        args = [@rel, path.concl.a.a.b, step.concl.a.a.b, start, x, y]
        join = @search.rule("relation.steps_concat", args)
        if join == nil
          # The equivalence is available even while checking the module
          # that derives the convenience lemmas for joins and cuts.
          law = @search.rule("relation.steps_add", [@rel, args[1], args[2], start, y])
          if law == nil || binop_opcode(law.concl) != OP_EQ
            return nil
          via = @k.exists_intro(law.concl.b, x, @k.conj(path, step))
          path = @k.eq_mp(@k.sym(law), via)
        else
          path = @search.apply_step(@search.apply_step(join, path), step)
        if path == nil || counted_steps(path.concl) == nil
          return nil
      x = y
    if path == nil
      path = @search.rule("relation.steps_empty", [@rel, x])
      if path == nil
        path = from_equivalence("relation.steps_zero", x, x, @k.refl(x))
      if path == nil || counted_steps(path.concl) == nil
        return nil
      if finish != nil
        path = @graph.transport(path, x, finish, path.concl.a.a)
    path

  -> from_equivalence(name, x, y, proof)
    eq = @search.rule(name, [@rel, x, y])
    if eq == nil || binop_opcode(eq.concl) != OP_EQ || !tm_eq(eq.concl.b, proof.concl)
      return nil
    @k.eq_mp(@k.sym(eq), proof)

  # Transport a checked path across a polynomial identity on its length.
  -> with_length(path, n)
    p = path.concl
    if tm_eq(p.a.a.b, n)
      return path
    same = @k.mk_comb(@k.refl(p.a.a.a), @k.ring_eq(p.a.a.b, n))
    eq = @k.mk_comb(@k.mk_comb(same, @k.refl(p.a.b)), @k.refl(p.b))
    @k.eq_mp(eq, path)

  # A closed walk supplies its own induction step. Prefer the library
  # theorem, but allow a module defining that theorem to use auto too.
  -> repeat_walk(lap, times)
    p = lap.concl
    x = p.b
    m = p.a.a.b
    rule = @search.rule("relation.steps_repeat", [@rel, m, times, x])
    if rule != nil
      return @search.apply_step(rule, lap)
    if !tm_eq(x, p.a.b)
      return nil
    empty = replay([], x, x)
    if empty == nil
      return nil
    i = mk_var(fresh_name("i", lap.hyps + [p, times]), ty_nat)
    length = @search.binary("*", m, i)
    claim = mk_apps(p.a.a.a, [length, x, x])
    joined = replay([@k.assume(claim), lap], x, x)
    if joined == nil
      return nil
    base = with_length(empty, @search.binary("*", m, mk_nat(0)))
    succ = mk_app(@k.mk_const("succ", ty_fun(ty_nat, ty_nat)), i)
    step = with_length(joined, @search.binary("*", m, succ))
    advance = @k.gen(i, @k.disch(claim, step))
    induction = @k.spec(mk_lam(i, claim), @prover.session.induction_thm(ty_nat))
    induction = @prover.d.beta_norm_thm(induction)
    all = @search.apply_step(@search.apply_step(induction, base), advance)
    all == nil ? nil : @k.spec(times, all)

  -> reify(poly)
    atoms = {}
    @ctx.atoms.each -> (key, bucket)
      bucket.each -> (entry) atoms[entry[1]] = entry[0]
    begin
      polynomial_coefficients(@k, ty_nat, @ctx, poly, atoms, nil, nil, 0)[1][0]
    rescue large
      nil

  -> route_cost(steps)
    total = {}
    steps.each -> (th)
      p = th.concl
      weight = tm_eq(p.a.a, @rel) ? poly_const(Q_ONE) : cost(p.a.a.b)
      if weight == nil
        return nil
      total = poly_add(total, weight)
    total

  # Try a prefix, a nonempty cycle, and an exit. Solve the remaining
  # cost coefficient by coefficient. Recheck divisibility by reifying a
  # natural repetition count and replaying steps_repeat and ring_eq.
  -> periodic_path()
    if @edges.size > 64 || @finish == nil
      return nil
    @graph.index_edges(@edges)
    src = @graph.vertex(@start)
    dst = @graph.vertex(@finish)
    seen = {}
    @edges.each -> (th)
      pivot = th.concl.a.b
      v = @graph.vertex(pivot)
      if seen.has_key?(v)
        next
      seen[v] = true
      cycle = @graph.path(v, v)
      if cycle == nil
        next
      period = route_cost(cycle)
      if period == nil || period.size != 1 || period[0] == nil || period[0][0] <= 0
        next
      before = src == v ? [] : @graph.path(src, v)
      after = dst == v ? [] : @graph.path(v, dst)
      if before == nil || after == nil
        next
      fixed = route_cost(before + after)
      if fixed == nil || !within(fixed, @want)
        next
      remaining = poly_add(@want, poly_scale(fixed, Q_NEG_ONE))
      times = reify(poly_scale(remaining, [1, period[0][0]]))
      if times == nil
        next
      # RelationPaths returns the predecessor chain in reverse order.
      lap = replay(cycle.reverse, pivot, pivot)
      if lap == nil
        next
      repeated = repeat_walk(lap, times)
      if repeated != nil && counted_steps(repeated.concl) != nil
        return replay(before.reverse + [repeated] + after.reverse, @start, @finish)
    nil

  # Split off successive prefixes. Introduce all the chosen vertices in
  # the requested order before eliminating any of the split hypotheses.
  -> split_path(path, goal, lengths, totals)
    ex = goal.concl
    avoid = goal.all_terms + path.hyps
    opened = []
    i = 0
    while i + 1 < lengths.size
      args = [@rel, lengths[i], totals[i + 1], path.concl.a.b, @finish]
      split = @search.apply_step(@search.rule("relation.steps_split", args), path)
      if split == nil
        law = @search.rule("relation.steps_add", args)
        if law != nil && binop_opcode(law.concl) == OP_EQ && tm_eq(law.concl.a.b, path.concl)
          split = @k.eq_mp(law, path)
      if split == nil || dest_unop_op(split.concl, OP_EX) == nil || split.concl.b.tag != :lam
        return nil
      pair = dest_lam_fresh(split.concl.b, avoid)
      if binop_opcode(pair[1]) != OP_AND
        return nil
      v = pair[0]
      avoid.push(v)
      fact = @k.assume(pair[1])
      opened.push([split, v, ex, @k.conj1(fact)])
      path = @k.conj2(fact)
      ex = tm_instantiate(ex.b.b, v, 0)
      i += 1
    opened.reverse.each -> (entry) path = @k.conj(entry[3], path)
    opened.reverse.each -> (entry) path = @k.exists_intro(entry[2], entry[1], path)
    opened.reverse.each -> (entry) path = @k.choose(entry[1], entry[0], path)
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
      unused = reify(rest)
      if unused == nil
        return nil
      take = @search.rule("relation.path_take", [@rel, @length, unused, @start])
      if take == nil
        return nil
      needed = @search.binary("+", @length, unused)
    if !tm_eq(n, needed)
      eq = @k.mk_comb(@k.refl(proof.concl.a.a), @k.ring_eq(n, needed))
      proof = @k.eq_mp(@k.mk_comb(eq, @k.refl(@start)), proof)
    take == nil ? proof : @search.apply_step(take, proof)

  # An empty graph on one state satisfies every zero-length path.
  # Try that interpretation before spending the general search budget
  # on a missing edge. Require an exact value for every assumption.
  -> model_count(t, values)
    if t.tag == :lit
      return t.val
    if t.tag == :var
      if !values.has_key?(t.name)
        values[t.name] = 1
      return values[t.name]
    op = binop_opcode(t)
    if op != OP_ADD && op != OP_MUL
      return nil
    a = model_count(t.a.b, values)
    b = model_count(t.b, values)
    if a == nil || b == nil
      return nil
    op == OP_ADD ? zadd(a, b) : zmul(a, b)

  -> empty_model(goal)
    values = {}
    tests = []
    paths = 0
    goal.hyps.each -> (h)
      t = h[1]
      path = counted_steps(t)
      if path != nil && tm_eq(path[0], @rel)
        if path[1].tag == :var
          values[path[1].name] = 0
        elsif !tm_eq(path[1], mk_nat(0))
          return
        paths += 1
      elsif binop_opcode(t) == OP_EQ && ty_eq(type_of(t.b), ty_nat) && @prover.auto_small_term?(t, [64])
        tests.push(t)
      else
        return
    if paths == 0
      return
    n = model_count(@length, values)
    if n == nil || n == 0
      return
    tests.each -> (test)
      a = model_count(test.a.b, values)
      b = model_count(test.b, values)
      if a == nil || b == nil || a != b
        return
    assignments = values.keys.sort.map -> (name) name + "=" + values[name].to_s
    @prover.fail("auto failed\n  counterexample: " + @rel.name + " = {}, one state, " +
      (assignments + ["requested length " + n.to_s]).join(", "))

  # For free states and positive edge assumptions the literal graph
  # itself is a model. Check the exact frontier independently of search.
  -> counterexample(goal)
    if @rel.tag != :var || @start.tag != :var || @start.ty.tag != :v || (@finish != nil && @finish.tag != :var)
      return
    empty_model(goal)
    if @length.tag != :lit
      return
    edges = []
    goal.hyps.each -> (h)
      p = h[1]
      if p.tag != :app || p.a.tag != :app || !tm_eq(p.a.a, @rel) || p.a.b.tag != :var || p.b.tag != :var
        return
      edges.push([p.a.b.name, p.b.name])
    front = {@start.name => true}
    i = 0
    seen = {}
    while i < @length.val
      # Equal frontiers have identical successors. Skip only whole periods,
      # and decline diagnosis if the finite model has too many distinct sets.
      key = front.keys.sort.join(",")
      if seen.has_key?(key)
        remaining = (@length.val - i) % (i - seen[key])
        i = @length.val - remaining
        if remaining == 0
          break
      elsif seen.size >= 256
        return
      else
        seen[key] = i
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
    lengths = [@length]
    totals = nil
    if request.size > 4
      lengths = lengths + arr_sub(request, 4, request.size - 4)
      totals = lengths + []
      i = totals.size - 2
      while i >= 0
        totals[i] = @search.binary("+", lengths[i], totals[i + 1])
        i -= 1
      @length = totals[0]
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
    path = steps == nil ? periodic_path() : replay(steps, @start, @finish)
    if path == nil
      if diagnose && hints.empty?() && totals == nil
        counterexample(goal)
      return nil
    if @finish == nil
      if tm_eq(path.concl.a.a.b, @length) && goal.concl.a.op != OP_EX
        unfolded = @prover.proof_head_conv(goal.concl, ["∃"], 1)
        if unfolded != nil
          endpoint = @k.exists_intro(unfolded.concl.b, path.concl.b, path)
          return @k.eq_mp(@k.sym(unfolded), endpoint)
      proof = prefix(path)
      if proof != nil && goal.concl.a.op == OP_EX
        return @search.apply_step(@search.rule("relation.path_endpoint", [@rel, @length, @start]), proof)
      return proof
    if @repeat != nil
      path = repeat_walk(path, @repeat)
      if path == nil || counted_steps(path.concl) == nil
        return nil
    path = with_length(path, @length)
    totals == nil ? path : split_path(path, goal, lengths, totals)
