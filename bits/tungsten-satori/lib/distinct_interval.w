# Detect a set of pairwise distinct integers in an interval that is
# too short. A failed search for such a set is always inconclusive.
+ DistinctInterval
  -> new(@search, @ty, @rows)
    @prover = @search.prover
    @k = @prover.k
    @d = @prover.d
    @lo = {}
    @hi = {}
    @pairs = {}

  -> solve(edges, runs, values)
    edges.each -> (v, outgoing)
      outgoing.each -> (edge)
        if v == 0
          old = @lo[edge.dst]
          if old == nil || old.weight < edge.weight
            @lo[edge.dst] = edge
        elsif edge.dst == 0
          old = @hi[v]
          if old == nil || old.weight < edge.weight
            @hi[v] = edge
    vars = @lo.keys.select(-> (v) @hi[v] != nil)
    if vars.size < 4 || vars.size > 40
      return nil
    vars = vars.sort_by(-> (v) zsub(0, @hi[v].weight))
    runs.each -> (run)
      if run.src != 0 && run.dst != 0 && run.contains?(0)
        point = run.points[zsub(0, run.points[0].value)]
        if @pairs[run.src] == nil
          @pairs[run.src] = {}
        if @pairs[run.dst] == nil
          @pairs[run.dst] = {}
        @pairs[run.src][run.dst] = [point, point.reverse]
        @pairs[run.dst][run.src] = [point, !point.reverse]
    if @pairs.size < 4
      return nil
    # Scan by increasing upper bound for each possible lower endpoint.
    # Only add a variable with an actual disequality to every member.
    seen = {}
    vars.each -> (start)
      low = @lo[start].weight
      if seen[low] || (@ty == TY_NAT_SINGLETON && low < 0)
        next
      seen[low] = true
      group = []
      vars.each -> (v)
        peers = @pairs[v]
        if peers != nil && @lo[v].weight >= low && group.all?(-> (u) peers[u] != nil)
          group.push(v)
          if group.size >= 4 && zsub(0, @hi[v].weight) < zadd(low, group.size - 1)
            return refute(group, low)
    # Try the smallest available value in increasing upper-bound order.
    # Two variables can share a value if their disequality is missing.
    # Check every graph constraint before handing it to the full evaluator.
    if vars.size + 1 == values.size
      trial = {0 => 0}
      used = {}
      vars.each -> (v)
        x = @lo[v].weight
        peers = @pairs[v]
        while used[x] != nil && peers != nil && used[x].any?(-> (u) peers[u] != nil)
          x = zadd(x, 1)
        if x > zsub(0, @hi[v].weight)
          return nil
        if used[x] == nil
          used[x] = []
        used[x].push(v)
        trial[v] = x
      edges.each -> (v, outgoing)
        outgoing.each -> (edge)
          if trial[edge.dst] < zadd(trial[v], edge.weight)
            return nil
      runs.each -> (run)
        if run.contains?(zsub(trial[run.dst], trial[run.src]))
          return nil
      trial.each -> (v, x) values[v] = x
    nil

  # Given x < h+1 and x ≠ h, derive x < h using a checked integer cut.
  -> below(ne, upper)
    @search.exclude_endpoint(ExcludedValue.new(ne, nil, false), false, [upper])

  # The previous contradiction needs i distinct values in [low, h).
  # If the new variable takes h, the first i must all be below it.
  # Renaming variables in that proof rules out h for each of them.
  # Apply the same smaller contradiction once more, now unconditionally.
  -> grow(previous, vars, i, low)
    last = vars[i]
    h = mk_lit(zadd(low, i - 1), @ty)
    limit = mk_lit(zadd(low, i), @ty)
    top = @k.eq_tm(last, h)
    reverse = @k.sym(@k.assume(top))
    upper = []
    taken = previous
    j = 0
    while j < i
      v = vars[j]
      upper.push(@k.assume(mk_apps(@lt, [v, limit])))
      eq = @k.eq_tm(v, h)
      distinct = @k.assume(@k.neg_tm(@k.eq_tm(v, last)))
      clash = @k.not_elim(distinct, @k.trans(@k.assume(eq), reverse))
      smaller = below(@k.not_intro(eq, clash), upper[j])
      if smaller == nil
        return nil
      taken = @d.prove_hyp(smaller, taken)
      j += 1
    excluded = @k.not_intro(top, taken)
    bot = previous
    j = 0
    while j < i
      v = vars[j]
      smaller = below(@k.inst(excluded, [[last, v], [v, last]]), upper[j])
      if smaller == nil
        return nil
      bot = @d.prove_hyp(smaller, bot)
      j += 1
    bot

  -> bound(fact, target)
    if tm_eq(fact.concl, target)
      return fact
    neg = []
    @prover.normalize_comparisons(@k.assume(@k.neg_tm(target)), neg)
    if neg.size != 1
      return nil
    @prover.classical_by_contra(target, integer_path_conflict(@k, [fact, neg[0]]))

  # The input might exclude a scaled or shifted equality. Recover x ≠ y
  # in the required orientation by cancelling both strict alternatives.
  -> distinct(pair, x, y)
    point = pair[0]
    eq = @k.eq_tm(x, y)
    if tm_eq(point.fact.concl.b, eq)
      return point.fact
    disj = @search.split(point)
    if disj == nil
      return nil
    same = @k.assume(eq)
    opposite = @k.sym(same)
    a = integer_path_conflict(@k, [@k.assume(disj.concl.a.b), pair[1] ? opposite : same])
    b = integer_path_conflict(@k, [@k.assume(disj.concl.b), pair[1] ? same : opposite])
    @k.not_intro(eq, @k.disj_cases(disj, a, b))

  -> refute(group, low)
    terms = {}
    group.each -> (v) terms[v] = nil
    @rows.fill_atoms(terms)
    if group.any?(-> (v) terms[v] == nil)
      return nil
    @lt = @k.mk_const("<", ty_funs([@ty, @ty], ty_bool))
    le = @k.mk_const("≤", ty_funs([@ty, @ty], ty_bool))
    vars = []
    subs = []
    group.each_with_index -> (v, i)
      x = mk_var("__slot_" + i.to_s, @ty)
      vars.push(x)
      subs.push([x, terms[v]])
    lo = mk_lit(low, @ty)
    hi = mk_lit(zadd(low, group.size - 1), @ty)
    a = @k.assume(mk_apps(le, [lo, vars[0]]))
    b = @k.assume(mk_apps(@lt, [vars[0], lo]))
    bot = integer_path_conflict(@k, [a, b])
    i = 1
    while i < vars.size
      bot = grow(bot, vars, i, low)
      if bot == nil
        return nil
      i += 1
    bot = @k.inst(bot, subs)
    group.each -> (v)
      x = terms[v]
      lower = bound(@lo[v].proof, mk_apps(le, [lo, x]))
      upper = bound(@hi[v].proof, mk_apps(@lt, [x, hi]))
      if lower == nil || upper == nil
        return nil
      bot = @d.prove_hyp(lower, @d.prove_hyp(upper, bot))
      group.each -> (w)
        if v != w && hyps_has?(bot.hyps, @k.neg_tm(@k.eq_tm(x, terms[w])))
          ne = distinct(@pairs[v][w], x, terms[w])
          if ne == nil
            return nil
          bot = @d.prove_hyp(ne, bot)
    bot
