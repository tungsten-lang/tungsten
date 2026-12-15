# A lower bound dst ≥ src + weight. Vertex zero represents the constant
# term. Other vertices are monomial IDs in the shared ArithmeticRows context.
+ IntegerDifference
  ro :src, :dst, :weight, :proof

  -> new(@src, @dst, @weight, @proof)

-> integer_difference(th, row)
  if row.coef.size > 2
    return nil
  src = 0
  dst = 0
  row.coef.each -> (v, q)
    if q == Q_ONE && dst == 0
      dst = v
    elsif q == Q_NEG_ONE && src == 0
      src = v
    else
      return nil
  IntegerDifference.new(src, dst, zsub(0, row.c0[0]), th)

# Contiguous forbidden offsets of dst - src. A path may reach the
# first excluded value even when the trial assignment hits a later one.
+ ExcludedOffsets
  ro :src, :dst, :points

  -> new(@src, @dst)
    @points = []

  -> contains?(value)
    value >= @points[0].value && value <= @points.last.value

# Divide the comparisons to primitive integer rows. A positive cycle
# (including a path closed by the opposite case) must sum to a contradiction.
-> integer_path_conflict(k, facts)
  steps = []
  weights = []
  i = 0
  while i < facts.size
    steps.push([:div, i])
    weights.push([facts.size + i, Q_ONE])
    i += 1
  steps.push([:comb, weights])
  k.int_farkas(facts, steps)

# Find integer values for the difference constraints. When an excluded
# offset is reached, seek a path that justifies passing the entire run.
+ IntegerDifferences
  -> new(@k, @rows, @ty)
    @values = {0 => 0}
    @out = {}
    @excluded = []
    @fuel = 65536

  -> exclude(src, dst, points)
    @values[src] = 0
    @values[dst] = 0
    run = nil
    points.each -> (point)
      if run == nil || point.value != zadd(run.points.last.value, 1)
        run = ExcludedOffsets.new(src, dst)
        @excluded.push(run)
      run.points.push(point)

  -> add(th, row)
    edge = integer_difference(th, row)
    if edge == nil
      return
    insert(edge)
    if row.rel == :eq
      insert(IntegerDifference.new(edge.dst, edge.src, zsub(0, edge.weight), @k.sym(th)))

  -> insert(edge)
    if @values[edge.src] == nil
      @values[edge.src] = 0
    if @values[edge.dst] == nil
      @values[edge.dst] = 0
    if @out[edge.src] == nil
      @out[edge.src] = []
    @out[edge.src].push(edge)

  -> cycle(v, parent)
    seen = {}
    facts = []
    while !seen.has_key?(v)
      seen[v] = facts.size
      edge = parent[v]
      if edge == nil
        # No cycle recovered. Do not use an unsettled assignment to
        # measure slack in the path search.
        @fuel = 0
        return nil
      facts.push(edge.proof)
      v = edge.src
    integer_path_conflict(@k, arr_sub(facts, seen[v], facts.size - seen[v]))

  # Queue-based Bellman-Ford with reversed signs. Only a checked cycle
  # can prove a contradiction. A work limit just ends this attempt.
  -> settle
    queue = @values.keys
    queued = {}
    parent = {}
    depth = {}
    queue.each -> (v) queued[v] = true
    i = 0
    while i < queue.size
      v = queue[i]
      i += 1
      queued[v] = false
      edges = @out[v]
      if edges == nil
        next
      @fuel -= edges.size
      if @fuel < 0
        return nil
      edges.each -> (edge)
        w = edge.dst
        proposed = zadd(@values[v], edge.weight)
        if proposed > @values[w]
          @values[w] = proposed
          parent[w] = edge
          depth[w] = (depth[v] || 0) + 1
          if depth[w] >= @values.size
            return cycle(w, parent)
          if !queued[w]
            queued[w] = true
            queue.push(w)
    nil

  # With a feasible assignment each edge has nonnegative slack.
  # Slacks add along a path. To prove a lower bound L on dst - src
  # we can spend at most values[dst] - values[src] - L in total.
  -> path(src, dst, allowance, queue)
    queue.push(src)
    parent = {}
    remaining = {}
    remaining[src] = allowance
    i = 0
    while i < queue.size
      v = queue[i]
      i += 1
      edges = @out[v]
      if edges == nil
        next
      @fuel -= edges.size
      if @fuel < 0
        return nil
      edges.each -> (edge)
        w = edge.dst
        slack = zsub(zsub(@values[w], @values[v]), edge.weight)
        left = zsub(remaining[v], slack)
        if left >= 0 && (remaining[w] == nil || left > remaining[w])
          remaining[w] = left
          parent[w] = edge
          if w == dst
            facts = []
            while w != src
              facts.push(parent[w].proof)
              w = parent[w].src
            return facts
          queue.push(w)
    nil

  -> tighten(search, run, value)
    src = run.src
    dst = run.dst
    points = run.points
    facts = path(src, dst, zsub(value, points[0].value), [])
    forward = facts != nil
    if !forward
      facts = path(dst, src, zsub(points.last.value, value), [])
      if facts == nil
        return nil
      src, dst = dst, src
    proof = nil
    i = forward ? 0 : points.size - 1
    while i >= 0 && i < points.size
      proof = search.exclude_endpoint(points[i], forward, facts)
      if proof == nil
        return nil
      facts = [proof]
      i += forward ? 1 : -1
    bound = forward ? points.last.value : zsub(0, points[0].value)
    IntegerDifference.new(src, dst, zadd(bound, 1), proof)

  # No forced direction remains. Try separating coincident values for
  # a counterexample only. Raise the destination and its tight successors
  # together. Every outgoing edge to the rest has at least one unit of
  # slack. No proof or new constraint is constructed from this choice.
  -> propose(choices)
    @excluded.each -> (run)
      if @fuel < 0
        return
      src = run.src
      dst = run.dst
      if run.contains?(zsub(@values[dst], @values[src]))
        if !run.points[0].reverse
          src, dst = dst, src
        reached = []
        if path(dst, src, 0, reached) == nil && @fuel >= 0
          reached.each -> (v) @values[v] = zadd(@values[v], 1)
    terms = {}
    @values.each -> (v, _) terms[v] = nil
    @rows.fill_atoms(terms)
    terms.each -> (v, x)
      if x != nil && x.tag == :var
        value = zsub(@values[v], @values[0])
        if @ty != TY_NAT_SINGLETON || value >= 0
          choices[x.vkey] = mk_lit(value, @ty)

  -> solve(search, choices)
    while @fuel > 0
      bot = settle
      if bot != nil || @fuel <= 0
        return bot
      # Defer insertion so path searches all see the same feasible graph.
      pending = []
      @fuel -= @excluded.size
      @excluded.each -> (run)
        if @fuel < 0
          return nil
        value = zsub(@values[run.dst], @values[run.src])
        if run.contains?(value)
          edge = tighten(search, run, value)
          if edge != nil
            pending.push(edge)
      if pending.empty?()
        propose(choices)
        return nil
      pending.each -> (edge) insert(edge)
    nil
