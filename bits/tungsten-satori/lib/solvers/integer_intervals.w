# A last resort for small bounded omega problems. Search with integer
# endpoints only. Replay a complete tree with checked disjunctions and
# Farkas certificates, so failed probes build no proof objects.
+ IntIntervalSearch
  -> new(@prover, @ty)
    @k = @prover.k
    @lower = {}
    @upper = {}
    @terms = {}
    @weight = {}
    @rows = []
    # Charge by the number of constraints scanned at each node. Bound
    # construction of residue tables separately, including empty tables.
    @fuel = 8192
    @mod_fuel = 131072
    @residues = {}

  -> refute(thms, rows)
    @thms = thms
    thms.each_with_index -> (th, i)
      row = rows.row(th, i, true)
      if row.rel == :gt || row.c0[1] != 1
        return nil
      row.coef.each -> (v, q)
        if q[1] != 1
          return nil
      if row.rel == :ge && row.coef.size == 1
        v = row.coef.keys[0]
        a = row.coef[v][0]
        limit = int_fdiv(row.c0[0], a.abs)
        if a > 0
          lo = zsub(0, limit)
          if @lower[v] == nil || lo > @lower[v][0]
            @lower[v] = [lo, th, a != 1]
        elsif @upper[v] == nil || limit < @upper[v][0]
          @upper[v] = [limit, th, a != -1]
        next
      @rows.push(row)
      row.coef.each -> (v, q)
        @terms[v] = nil
        @weight[v] = zadd(@weight[v] || 0, q[0].abs)
    if @rows.empty?() || @terms.size > @lower.size || @terms.size > @upper.size
      return nil
    rows.fill_atoms(@terms)
    @terms.each -> (v, term)
      if term == nil || !ty_eq(type_of(term), @ty) || @lower[v] == nil || @upper[v] == nil
        return nil
      if @lower[v][0] > @upper[v][0] || (@ty == TY_NAT_SINGLETON && @lower[v][0] < 0)
        return nil
    tree = search(0)
    if tree == nil
      return nil
    @not_le = @prover.session.lemma_at("not_le", @ty)
    @step = @prover.session.lemma_at("lt_iff_add_one_le", @ty)
    if @not_le == nil || @step == nil
      return nil
    @le = @k.mk_const("≤", ty_funs([@ty, @ty], ty_bool))
    @terms.each -> (v, term)
      if @lower[v][2]
        certify_bound(@lower[v], mk_lit(@lower[v][0], @ty), term)
      if @upper[v][2]
        certify_bound(@upper[v], term, mk_lit(@upper[v][0], @ty))
    replay(tree)

  # A leaf needs a unit coefficient. Divide a scaled hypothesis once
  # and refute the strict reverse of the rounded comparison.
  -> certify_bound(bound, lhs, rhs)
    goal = mk_apps(@le, [lhs, rhs])
    strict = @k.mp(@k.spec(rhs, @k.spec(lhs, @not_le)), @k.assume(@k.neg_tm(goal)))
    steps = [[:div, 0], [:comb, [[2, Q_ONE], [1, Q_ONE]]]]
    bot = @k.int_farkas([bound[1], strict], steps)
    bound[1] = @prover.classical_by_contra(goal, bot)

  # Write x = lower + d, 0 ≤ d ≤ width. For an equality, replacing
  # each coefficient by its least absolute residue leaves an expression
  # that must be a multiple of m. Only keep intervals short enough to
  # miss a multiple. Sibling boxes with the same widths share this work.
  -> residue(a, m)
    r = int_fmod(a, m)
    zmul(2, r) > m ? zsub(r, m) : r

  -> residue_tests(row, free)
    # Small equations have few branches to prune. Double the range
    # every two variables, from 16 to at most 1024 moduli.
    power = 1 + row.coef.size / 2
    limit = power < 4 ? 16 : (power >= 10 ? 1024 : (1 << power))
    mods = {}
    m = 2
    while m <= limit
      mods[m] = true
      m += 1
    free.each -> (pair)
      if pair[0].abs > limit
        mods[pair[0].abs] = true
    out = []
    mods.each -> (modulus, _)
      if @mod_fuel <= 0
        break
      @mod_fuel -= 1
      hi = 0
      span = 0
      free.each -> (pair)
        delta = zmul(residue(pair[0], modulus), pair[1])
        if delta > 0
          hi = zadd(hi, delta)
        span = zadd(span, delta.abs)
        if span >= zsub(modulus, 1)
          break
      if span < zsub(modulus, 1)
        out.push([modulus, hi, span])
    out

  -> modular_conflict(row)
    cache = @residues[row.row_id]
    if cache == nil
      cache = {}
      @residues[row.row_id] = cache
    widths = []
    base = row.c0[0]
    free = []
    row.coef.each -> (v, q)
      width = zsub(@upper[v][0], @lower[v][0])
      base = zadd(base, zmul(q[0], @lower[v][0]))
      widths.push(width.to_s)
      if width != 0
        free.push([q[0], width])
    key = widths.join(",")
    tests = cache[key]
    if tests == nil
      tests = residue_tests(row, free)
      cache[key] = tests
    tests.each -> (test)
      # The largest multiple ≤ hi is hi - (hi mod m).
      if int_fmod(zadd(base, test[1]), test[0]) > test[2]
        return [row, :mod, test[0]]
    nil

  # If the maximum of a row is negative, its upper bounds already
  # refute it. An equality may also be used in the opposite direction.
  -> search(depth)
    @fuel -= @rows.size
    if @fuel < 0
      return nil
    pivot = nil
    mid = nil
    left = nil
    right = nil
    best = 0
    @rows.each -> (row)
      hi = row.c0[0]
      lo = hi
      row.coef.each -> (v, q)
        a = q[0]
        hi = zadd(hi, zmul(a, a > 0 ? @upper[v][0] : @lower[v][0]))
        if row.rel == :eq
          lo = zadd(lo, zmul(a, a > 0 ? @lower[v][0] : @upper[v][0]))
      if hi < 0
        return [row, 1]
      if row.rel == :eq && lo > 0
        return [row, -1]
      if row.rel == :eq && @mod_fuel > 0
        conflict = modular_conflict(row)
        if conflict != nil
          return conflict
      # If the maximum is M, moving x away from its maximizing endpoint
      # by more than floor(M/|a|) violates this row. Split there and use
      # the row itself to discharge the excluded side without searching.
      sign = row.rel == :eq && zsub(0, lo) < hi ? -1 : 1
      slack = sign > 0 ? hi : zsub(0, lo)
      row.coef.each -> (v, q)
        width = zsub(@upper[v][0], @lower[v][0])
        if width > best
          span = int_fdiv(slack, q[0].abs)
          gain = zsub(width, span)
          if gain > best
            best = gain
            pivot = v
            if (q[0] > 0) == (sign > 0)
              mid = zsub(zsub(@upper[v][0], span), 1)
              left = [row, sign]
              right = nil
            else
              mid = zadd(@lower[v][0], span)
              left = nil
              right = [row, sign]
    if depth >= 32
      return nil
    if pivot == nil
      # Otherwise bisect the variable with the largest weighted range.
      @terms.each -> (v, _term)
        width = zsub(@upper[v][0], @lower[v][0])
        score = zmul(width, @weight[v])
        if score > best
          best = score
          pivot = v
          mid = zadd(@lower[v][0], int_fdiv(width, 2))
      if pivot == nil
        return nil
    low = @lower[pivot]
    high = @upper[pivot]
    if left == nil
      @upper[pivot] = [mid, nil]
      left = search(depth + 1)
      @upper[pivot] = high
      if left == nil
        return nil
    if right == nil
      @lower[pivot] = [zadd(mid, 1), nil]
      right = search(depth + 1)
      @lower[pivot] = low
    right == nil ? nil : [pivot, mid, left, right]

  # Add bounds to ± the equation to cancel the remainders. The two
  # resulting coefficient vectors are opposite multiples of m. Their
  # rounded bounds conflict whenever the interval misses every multiple.
  -> replay_mod(row, modulus)
    proofs = [@thms[row.row_id]]
    pos = [[0, Q_ONE]]
    neg = [[0, Q_NEG_ONE]]
    row.coef.each -> (v, q)
      r = residue(q[0], modulus)
      if r == 0
        next
      weight = [r.abs, 1]
      pos.push([proofs.size, weight])
      proofs.push(r > 0 ? @upper[v][1] : @lower[v][1])
      neg.push([proofs.size, weight])
      proofs.push(r > 0 ? @lower[v][1] : @upper[v][1])
    n = proofs.size
    steps = [[:comb, pos], [:div, n], [:comb, neg], [:div, n + 2]]
    steps.push([:comb, [[n + 1, Q_ONE], [n + 3, Q_ONE]]])
    @k.int_farkas(proofs, steps)

  # Leaves store [row, sign] or [row, :mod, test]. Interior nodes
  # store [variable, midpoint, left proof, right proof].
  -> replay(tree)
    if tree[1] == :mod
      return replay_mod(tree[0], tree[2])
    if tree.size == 2
      sign = tree[1]
      proofs = [@thms[tree[0].row_id]]
      weights = [[sign, 1]]
      tree[0].coef.each -> (v, q)
        a = zmul(sign, q[0])
        proofs.push(a > 0 ? @upper[v][1] : @lower[v][1])
        weights.push([a.abs, 1])
      return @k.farkas(proofs, weights)
    v = tree[0]
    mid = mk_lit(tree[1], @ty)
    x = @terms[v]
    test = mk_apps(@le, [x, mid])
    high = @upper[v]
    @upper[v] = [tree[1], @k.assume(test)]
    left = replay(tree[2])
    @upper[v] = high
    if !hyps_has?(left.hyps, test)
      return left
    neg = @k.neg_tm(test)
    strict = @k.mp(@k.spec(mid, @k.spec(x, @not_le)), @k.assume(neg))
    next_bound = @k.eq_mp(@k.spec(x, @k.spec(mid, @step)), strict)
    low = @lower[v]
    @lower[v] = [zadd(tree[1], 1), next_bound]
    right = replay(tree[3])
    @lower[v] = low
    if !hyps_has?(right.hyps, neg)
      return right
    @k.disj_cases(@k.excluded_middle(test), left, right)
