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
    elsif @edge != nil
      pair = dest_binop(p.a.a, "relation.steps")
      if pair != nil && tm_eq(pair[0], @edge)
        path = counted_edge(th, pair[1])
        if path != nil
          @edges.push(path)

  # A counted path supplies one directed arc, regardless of its length.
  -> counted_edge(th, n)
    step = loaded("relation.steps_reachable", @edge)
    p = th.concl
    [@edge, n, p.a.b, p.b].each -> (arg)
      if step == nil
        return nil
      q = dest_unop_op(step.concl, OP_ALL)
      if q == nil || q.tag != :lam || !ty_eq(q.ty, type_of(arg))
        return nil
      step = @k.spec(arg, step)
    if binop_opcode(step.concl) != OP_IMP || !tm_eq(step.concl.a.b, p) || !tm_eq(step.concl.b, arc(p.a.b, p.b))
      return nil
    @k.mp(step, th)

  # Name each vertex by its congruence class. Register all endpoints
  # before indexing edges, because a later equality can merge classes.
  -> register(start, finish, edges, equalities)
    @cc = CongruenceClosure.new(@k)
    @cc.node(start)
    @cc.node(finish)
    edges.each -> (th)
      @cc.node(th.concl.a.b)
      @cc.node(th.concl.b)
    equalities.each -> (th) @cc.add(th.concl.a.b, th.concl.b, th)
    if !equalities.empty?()
      @cc.prepare(16)

  -> index(start, finish)
    register(start, finish, @edges, @equalities)
    index_edges(@edges)

  -> index_edges(edges)
    @adj = {}
    edges.each -> (th)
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
  -> transport(th, x, y, rel)
    p = th.concl
    if tm_eq(x, p.a.b) && tm_eq(y, p.b)
      return th
    left = @cc.prove(p.a.b, x, 16)
    right = @cc.prove(p.b, y, 16)
    if left == nil || right == nil
      return nil
    @k.eq_mp(@k.mk_comb(@k.mk_comb(@k.refl(rel), left), right), th)

  -> lift_rule(ty)
    rule = loaded("reachable.of_edge", @edge)
    if rule == nil
      return nil
    lift = @k.spec(@edge, rule)
    a = mk_var(fresh_name("a", [@rel]), ty)
    b = mk_var(fresh_name("b", [@rel, a]), ty)
    body = @k.bin("⇒", mk_app(mk_app(@edge, a), b), arc(a, b))
    tm_eq(lift.concl, @k.quant("∀", a, @k.quant("∀", b, body))) ? lift : nil

  -> prepare(goal, hints, rel, start, finish)
    @rel = rel
    @edge = @rel.tag == :app && is_const?(@rel.a, "reachable") ? @rel.b : nil
    subset = is_const?(@rel, "subset")
    if @edge == nil && !subset && hints.empty?() && !goal.hyps.any?(-> (h) dest_unop_op(h[1], OP_ALL) != nil)
      return false
    if !ty_eq(type_of(start), type_of(finish)) || goal.hyps.size + hints.size > 128
      return false
    if @edge != nil
      ty = type_of(@edge)
      if !ty.fun?() || !ty_eq(ty.dom, type_of(start)) || !ty_eq(ty.cod, ty_fun(ty.dom, ty_bool))
        return false
    @edges = []
    @equalities = []
    # At most two ground nodes per fact, plus the two query endpoints.
    @fuel = 256
    goal.hyps.each -> (h) add(@k.assume(h[1]))
    hints.each -> (th) add(th)
    if @edges.empty?() && @edge == nil
      return false
    index(start, finish)
    true

  # Traverse edges in either direction, but never reverse a proof.
  # Record distance, endpoint, edge and predecessor for each class.
  -> routes(start, adj)
    root = vertex(start)
    queue = u16[0]
    queue.push(root)
    tree = {root => [0, start, nil, nil]}
    i = 0
    while i < queue.size
      v = queue[i]
      i += 1
      edges = adj[v]
      if edges == nil
        next
      edges.each -> (th)
        x = th.concl.a.b
        endpt = vertex(x) == v ? th.concl.b : x
        w = vertex(endpt)
        if !tree.has_key?(w)
          tree[w] = [tree[v][0] + 1, endpt, th, v]
          queue.push(w)
    tree

  -> route(tree, v, back)
    steps = []
    while tree[v][2] != nil
      steps.push(tree[v][2])
      v = tree[v][3]
    back ? steps.reverse : steps

  -> incoming(both)
    adj = {}
    @edges.each -> (th)
      v = vertex(th.concl.b)
      if adj[v] == nil
        adj[v] = []
      adj[v].push(th)
    if both
      @adj.each -> (v, edges)
        adj[v] = adj[v] == nil ? edges : adj[v] + edges
    adj

  # A forward meeting is a witness. A backward meeting needs evidence
  # at that particular source, which may be above the nearest fork.
  -> meeting(goal, hints, x, y, at = nil)
    back = at != nil
    adj = back ? incoming(false) : @adj
    a = routes(x, adj)
    b = routes(y, adj)
    common = a.keys.select(-> (v) b.has_key?(v))
    common.sort_by(-> (v) a[v][0] + b[v][0]).each -> (v)
      w = a[v][1]
      evidence = back ? at.call(w) : nil
      if back && evidence == nil
        next
      left = replay(goal, hints, back ? w : x, back ? x : w, route(a, v, back))
      right = replay(goal, hints, back ? w : y, back ? y : w, route(b, v, back))
      if left != nil && right != nil
        return [w, left, right, evidence]
    nil

  # Local confluence alone applies to single edges, never to the
  # reflexive transitive closure. Keep the two kinds of fact distinct.
  -> peak(x, y)
    left = {}
    @edges.each -> (th)
      if tm_eq(th.concl.a.a, @edge) && vertex(th.concl.b) == vertex(x)
        left[vertex(th.concl.a.b)] = th
    @edges.each -> (th)
      if tm_eq(th.concl.a.a, @edge) && vertex(th.concl.b) == vertex(y)
        w = th.concl.a.b
        other = left[vertex(w)]
        if other != nil
          a = transport(other, w, x, @edge)
          b = transport(th, w, y, @edge)
          if a != nil && b != nil
            return [w, a, b]
    nil

  # For an alternating path, return each edge in its original
  # orientation, transported to the adjoining representatives.
  -> zigzag(goal, hints, x, y)
    tree = routes(x, incoming(true))
    v = vertex(y)
    if !tree.has_key?(v)
      return nil
    steps = []
    while tree[v][2] != nil
      th = tree[v][2]
      back = vertex(th.concl.a.b) == v
      v = tree[v][3]
      w = tree[v][1]
      path = replay(goal, hints, back ? y : w, back ? w : y, [th])
      if path == nil
        return nil
      steps.push([w, y, path, back])
      y = w
    steps.reverse

  -> prove(goal, hints)
    t = goal.concl
    if !prepare(goal, hints, t.a.a, t.a.b, t.b)
      return nil
    replay(goal, hints, t.a.b, t.b, nil)

  -> replay(goal, hints, start, finish, steps)
    if @edge != nil && vertex(start) == vertex(finish)
      refl = loaded("reachable.refl", @edge)
      if refl != nil
        v = mk_var(fresh_name("x", [@rel]), type_of(start))
        base = @k.spec(@edge, refl)
        if tm_eq(base.concl, @k.quant("∀", v, arc(v, v)))
          return transport(@k.spec(start, base), start, finish, @rel)
    if steps == nil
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
      elsif is_const?(@rel, "subset")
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
      step = transport(step, x, y, @rel)
      if step == nil
        return nil
      if proof == nil
        proof = step
      else
        rule = @k.spec(y, @k.spec(x, @k.spec(start, trans)))
        proof = @k.mp(@k.mp(rule, proof), step)
    proof

# With only positive path facts, put exactly those edges in R. Two
# disjoint forward closures disprove a join. For confluence laws, close
# the two colors in both directions so that no edge crosses the cut.
-> separated_paths(edges, y, z, both, ordered, projection = nil)
  if y == z
    return nil
  height = {y => 0, z => 0}
  edges.each -> (edge)
    height[edge[0]] = 0
    height[edge[1]] = 0
  left = {y => true}
  right = {z => true}
  sides = [left, right]
  changed = true
  while changed
    changed = false
    edges.each -> (edge)
      a = edge[0]
      b = edge[1]
      if ordered && height[a] <= height[b]
        height[a] = height[b] + 1
        if height[a] >= height.size
          return nil
        changed = true
      sides.each -> (side)
        if side.has_key?(a) && !side.has_key?(b)
          side[b] = true
          changed = true
        if both && side.has_key?(b) && !side.has_key?(a)
          side[a] = true
          changed = true
      if (left.has_key?(a) && right.has_key?(a)) || (left.has_key?(b) && right.has_key?(b))
        return nil
  if !both
    arcs = edges.map(-> (edge) edge.join("→"))
    return "R = {" + arcs.join(", ") + "}, reach(" + y + ") = {" + left.keys.sort.join(", ") +
      "}, reach(" + z + ") = {" + right.keys.sort.join(", ") + "}"
  # Include isolated components on the second side. A strict order
  # within each side is terminating and confluent, with every rank
  # interpreted by height. Equal heights denote the same state there.
  rest = height.keys.select(-> (v) !left.has_key?(v))
  cut = "A = {" + left.keys.sort.join(", ") + "}, B = {" + rest.sort.join(", ") + "}"
  if projection != nil
    return "A and B each loop and step to distinct sinks, " + projection + " maps each side to its sink, " + cut
  if !ordered
    return "only self-loops at A and B, " + cut
  labels = height.keys.sort.map(-> (v) v + "=" + height[v].to_s)
  "states are (side, height), R is > on heights within each side, " + cut + ", ranks = heights = {" + labels.join(", ") + "}"
