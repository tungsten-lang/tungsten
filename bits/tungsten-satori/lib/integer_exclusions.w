# The same integer polynomial can occur on either side of a disequality,
# with different offsets and scales. Its excluded values divide the line
# into ordered gaps. Keep the original theorem for every point we use.
+ ExcludedValue
  ro :fact, :value, :reverse

  -> new(@fact, @value, @reverse)

# A normalized comparison on a primitive polynomial. Positive orientation
# means that the right side minus the left has positive leading coefficient.
+ ExclusionRow
  ro :key, :value, :positive, :atom

  -> new(@key, @value, @positive, @atom)

+ ExclusionFamily
  ro :bounds
  rw :points

  -> new
    @points = []
    @bounds = [nil, nil]

  -> bound(th, value, lower)
    side = lower ? 0 : 1
    old = @bounds[side]
    if old == nil || (lower ? value > old[0] : value < old[0])
      @bounds[side] = [value, th]

+ ArithmeticExclusions
  ro :groups

  -> new(@prover, facts)
    @k = @prover.k
    @groups = []
    @families = {}
    @rows = {}
    @natural = []
    @atoms = {}
    facts.each -> (th)
      eq = th.concl.b
      entry = facts.size > 1 ? normalize(@k.assume(eq), true) : nil
      if entry == :redundant
        next
      if entry == nil
        family = ExclusionFamily.new
        family.points.push(ExcludedValue.new(th, nil, false))
        @groups.push(family)
        next
      family = @families[entry.key]
      if family == nil
        family = ExclusionFamily.new
        @families[entry.key] = family
        @groups.push(family)
        if entry.atom != nil
          id = type_of(eq.a.b).id
          if @atoms[id] == nil
            @atoms[id] = {}
          @atoms[id][entry.atom] = family
      family.points.push(ExcludedValue.new(th, entry.value, entry.positive))
      if type_of(eq.a.b) == TY_NAT_SINGLETON
        @natural.push(eq)
    @families.each -> (key, family)
      sorted = family.points.sort_by(-> (point) point.value)
      family.points = []
      sorted.each -> (point)
        if family.points.empty?() || family.points.last.value != point.value
          family.points.push(point)

  # Use the same atom numbering for all rows of a given type. Divide
  # through by the coefficient gcd only if the constant divides too.
  # Row arithmetic proposes an ordering. It never discharges a case.
  -> normalize(th, exclusion = false)
    p = th.concl
    ty = type_of(p.a.b)
    if ty != TY_NAT_SINGLETON && ty != TY_INT_SINGLETON
      return nil
    if (p.search_ops & TERM_POWER) != 0 || !@prover.auto_small_term?(p, [40])
      return nil
    rows = @rows[ty.id]
    if rows == nil
      rows = ArithmeticRows.new(ty.name)
      @rows[ty.id] = rows
    if rows.full?()
      return nil
    row = int_con_tighten(rows.row(th, 0, true), 1, [])
    # An equality such as 2*x = 3 normalizes to a constant contradiction.
    # Its negation removes no integers and gives no useful split.
    if exclusion && row.coef.empty?() && row.c0[0] != 0
      return :redundant
    if row.coef.empty?() || row.c0[1] != 1
      return nil
    # row is rhs - lhs. A positive leading coefficient means lhs < rhs
    # puts us ABOVE the excluded value, so reverse the two branches.
    first = row.coef.keys.sort[0]
    reverse = row.coef[first][0] > 0
    coef = reverse ? row.coef : poly_scale(row.coef, Q_NEG_ONE)
    value = reverse ? zsub(0, row.c0[0]) : row.c0[0]
    ExclusionRow.new(ty.name + ":" + poly_key(coef), value, reverse, coef.size == 1 ? first : nil)

  -> split(point)
    eq = point.fact.concl.b
    law = @prover.session.lemma_at("lt_or_gt_of_ne", type_of(eq.a.b))
    if law == nil
      return nil
    @k.mp(@k.spec(eq.b, @k.spec(eq.a.b, law)), point.fact)

  # If a known endpoint is excluded, advance it until the first allowed
  # value. A single linear proof can then use many independent bounds.
  -> advance(family, lower, out)
    bound = family.bounds[lower ? 0 : 1]
    if bound == nil
      return
    value = bound[0]
    proof = bound[1]
    points = family.points
    i = lower ? 0 : points.size - 1
    while i >= 0 && i < points.size
      point = points[i]
      if point.value == value
        disj = split(point)
        if disj == nil
          return
        take_first = point.reverse == lower
        good = take_first ? disj.concl.a.b : disj.concl.b
        bad = take_first ? disj.concl.b : disj.concl.a.b
        impossible = @k.false_elim(conflict(proof, @k.assume(bad)), good)
        take = @k.assume(good)
        proof = take_first ? @k.disj_cases(disj, take, impossible) : @k.disj_cases(disj, impossible, take)
        value = lower ? zadd(value, 1) : zsub(value, 1)
      elsif lower ? point.value > value : point.value < value
        break
      i += lower ? 1 : -1
    if proof != bound[1]
      out.push(proof)
    family.points = points.select(-> (p) lower ? p.value >= value : p.value <= value)

  -> collect_bounds(goal, extra)
    if @families.empty?()
      return
    comparisons = []
    goal.hyps.each -> (h) @prover.normalize_comparisons(@k.assume(h[1]), comparisons)
    extra.each -> (th) @prover.normalize_comparisons(th, comparisons)
    zero = @prover.session.lemma_at("zero_le", ty_nat)
    if zero != nil
      seen = {}
      @natural.each -> (eq) @prover.collect_nat_atoms(eq, seen, comparisons, zero)
    comparisons.each -> (th)
      entry = normalize(th)
      if entry == nil
        next
      family = @families[entry.key]
      if family != nil
        family.bound(th, entry.value, entry.positive)
        if binop_opcode(th.concl) == OP_EQ
          family.bound(@k.sym(th), entry.value, !entry.positive)

  # Pick one permitted value per independent variable before exploring
  # combinations of gaps. Other constraints can make these incompatible,
  # so only evaluation of the complete original sequent can reject a goal.
  -> counterexample?(goal, extra)
    if @families.size < 2
      return false
    choices = {}
    @atoms.each -> (id, families)
      terms = {}
      families.each -> (v, family) terms[v] = nil
      @rows[id].fill_atoms(terms)
      families.each -> (v, family)
        x = terms[v]
        if x == nil || x.tag != :var
          next
        sample = OmegaSamples.new(x.ty)
        family.points.each -> (point) sample.constrain(OP_EQ, point.value, true, true)
        if family.bounds[0] != nil
          sample.lower(family.bounds[0][0])
        if family.bounds[1] != nil
          sample.upper(family.bounds[1][0])
        value = sample.sample
        if value == nil
          return false
        choices[x.vkey] = value
    !choices.empty?() && @prover.omega_counterexample?(goal, extra, choices)

  -> strengthen
    out = []
    @families.each -> (key, family)
      advance(family, true, out)
      advance(family, false, out)
    out

  # Round the two incompatible comparisons at an endpoint or gap
  # to primitive integer rows and add them. The kernel checks all three
  # steps, including cancellation even for scaled or shifted expressions.
  -> conflict(a, b)
    steps = [[:div, 0], [:div, 1], [:comb, [[2, Q_ONE], [3, Q_ONE]]]]
    @k.int_farkas([a, b], steps)

  -> gap(goal, extra, lower, upper, adjacent)
    if adjacent
      bot = conflict(@k.assume(lower), @k.assume(upper))
      return @k.false_elim(bot, goal.concl)
    if lower != nil
      goal = goal.add_hyp("_gt", lower)
    if upper != nil
      goal = goal.add_hyp("_lt", upper)
    @prover.arith_prove(goal, extra, self)

  -> join(split, reverse, lower, left, right)
    if !hyps_has?(right.hyps, lower)
      return right
    reverse ? @k.disj_cases(split, right, left) : @k.disj_cases(split, left, right)

  # After each gap the accumulated proof needs at most one temporary
  # assumption, the upper bound. The next split eliminates it.
  -> prove(points, goal, extra)
    split = nil
    previous = nil
    lower = nil
    proof = nil
    points.each -> (point)
      disj = split(point)
      if disj == nil
        return nil
      upper = point.reverse ? disj.concl.b : disj.concl.a.b
      adjacent = previous != nil && point.value == zadd(previous.value, 1)
      piece = gap(goal, extra, lower, upper, adjacent)
      proof = split == nil ? piece : join(split, previous.reverse, lower, proof, piece)
      if !hyps_has?(proof.hyps, upper)
        return proof
      split = disj
      lower = point.reverse ? disj.concl.a.b : disj.concl.b
      previous = point
    last = gap(goal, extra, lower, nil, false)
    join(split, previous.reverse, lower, proof, last)
