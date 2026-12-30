# The same integer polynomial can occur on either side of a disequality,
# with different offsets and scales. Its excluded values divide the line
# into ordered gaps. Keep the original theorem for every point we use.
+ ExcludedValue
  ro :fact, :value, :reverse

  -> new(@fact, @value, @reverse)

# A normalized comparison on a primitive polynomial. Positive orientation
# means that the right side minus the left has positive leading coefficient.
+ ExclusionRow
  ro :key, :value, :positive, :atom, :row

  -> new(@key, @value, @positive, @atom, @row)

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
  ro :groups, :prover

  -> new(@prover, facts)
    @k = @prover.k
    @groups = []
    @families = {}
    @rows = {}
    @natural = []
    @atoms = {}
    @links = {}
    @differences = {}
    pairs = {}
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
      ty = type_of(eq.a.b)
      family = @families[entry.key]
      if family == nil
        family = ExclusionFamily.new
        @families[entry.key] = family
        @groups.push(family)
        if entry.atom != nil
          id = ty.id
          if @atoms[id] == nil
            @atoms[id] = {}
          @atoms[id][entry.atom] = family
        elsif entry.row.coef.size == 2
          edge = integer_difference(th, entry.row)
          if edge != nil
            pairs[entry.key] = entry.positive ? [ty, edge.src, edge.dst] : [ty, edge.dst, edge.src]
      family.points.push(ExcludedValue.new(th, entry.value, entry.positive))
      if ty == TY_NAT_SINGLETON
        @natural.push(eq)
    @families.each -> (key, family)
      sorted = family.points.sort_by(-> (point) point.value)
      family.points = []
      sorted.each -> (point)
        if family.points.empty?() || family.points.last.value != point.value
          family.points.push(point)
    # A single difference is already covered by the ordered gap search.
    # For linked differences include exclusions against constants too.
    if @families.size > 1
      pairs.each -> (key, pair)
        ty = pair[0]
        if @differences[ty.id] == nil
          @differences[ty.id] = IntegerDifferences.new(@k, @rows[ty.id], ty)
        @differences[ty.id].exclude(pair[1], pair[2], @families[key].points)
      @differences.each -> (id, graph)
        if @atoms[id] != nil
          @atoms[id].each -> (v, family) graph.exclude(0, v, family.points)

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
    ExclusionRow.new(ty.name + ":" + poly_key(coef), value, reverse, coef.size == 1 ? first : nil, row)

  -> split(point)
    eq = point.fact.concl.b
    law = @prover.session.lemma_at("lt_or_gt_of_ne", type_of(eq.a.b))
    if law == nil
      return nil
    @k.mp(@k.spec(eq.b, @k.spec(eq.a.b, law)), point.fact)

  # Discharge one direction of a disequality with either a single
  # bound or a path of comparisons that together imply that bound.
  -> exclude_endpoint(point, lower, facts)
    disj = split(point)
    if disj == nil
      return nil
    take_first = point.reverse == lower
    good = take_first ? disj.concl.a.b : disj.concl.b
    bad = take_first ? disj.concl.b : disj.concl.a.b
    facts.push(@k.assume(bad))
    impossible = @k.false_elim(integer_path_conflict(@k, facts), good)
    take = @k.assume(good)
    take_first ? @k.disj_cases(disj, take, impossible) : @k.disj_cases(disj, impossible, take)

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
        proof = exclude_endpoint(point, lower, [proof])
        if proof == nil
          return
        value = lower ? zadd(value, 1) : zsub(value, 1)
      elsif lower ? point.value > value : point.value < value
        break
      i += lower ? 1 : -1
    if proof != bound[1]
      family.bound(proof, value, lower)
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
      ty = type_of(th.concl.a.b)
      graph = @differences[ty.id]
      if graph != nil
        graph.add(th, entry.row)
      domains = @atoms[ty.id]
      if domains != nil
        if entry.atom == nil
          if @links[ty.id] == nil
            @links[ty.id] = ExclusionLinks.new(@prover, ty, @rows[ty.id], domains)
          @links[ty.id].add(th, entry.row)
        elsif family == nil
          # A variable with no exclusions can still transmit a bound.
          family = domains[entry.atom]
          if family == nil
            family = ExclusionFamily.new
            domains[entry.atom] = family
      if family != nil
        family.bound(th, entry.value, entry.positive)
        if binop_opcode(th.concl) == OP_EQ
          family.bound(@k.sym(th), entry.value, !entry.positive)

  # The negated goal can constrain a difference, but deductions that
  # depend on it must stay inside this proof by contradiction.
  -> solve_differences(goal, extra)
    if @differences.empty?()
      return nil
    graphs = @differences
    @differences = {}
    c = goal.concl
    if binop_opcode(c) == OP_LE || binop_opcode(c) == OP_LT
      graph = graphs[type_of(c.a.b).id]
      if graph != nil
        neg = []
        @prover.normalize_comparisons(@k.assume(@k.neg_tm(c)), neg)
        neg.each -> (th)
          entry = normalize(th)
          if entry != nil
            graph.add(th, entry.row)
    choices = {}
    graphs.each -> (id, graph)
      bot = graph.solve(self, choices)
      if bot != nil
        return c.op == OP_FALSE ? bot : @prover.classical_by_contra(c, bot)
    # Dense intervals can contribute a comparison for every pair.
    # Give the full-sequent evaluator room for these checks only.
    capacity = @families.size > 256 ? 1024 : 256
    if !choices.empty?() && @prover.omega_counterexample?(goal, extra, choices, capacity)
      return :counterexample
    nil

  # Pick one permitted value per independent variable before exploring
  # combinations of gaps. Other constraints can make these incompatible,
  # so only evaluation of the complete original sequent can reject a goal.
  -> counterexample?(goal, extra, propagated = false)
    if @links.empty?() && (propagated || @families.size < 2)
      return false
    choices = {}
    upper = {}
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
        if family.bounds[1] != nil
          high = sample.sample(true)
          if high != nil && high.val != value.val
            upper[x.vkey] = high
    if choices.empty?()
      return false
    # A chain can supply a separate comparison and exclusion per variable.
    # Both attempts share the evaluator's usual size limit per sequent.
    if @prover.omega_counterexample?(goal, extra, choices, 128)
      return true
    upper.each -> (key, value) choices[key] = value
    !upper.empty?() && @prover.omega_counterexample?(goal, extra, choices, 128)

  -> strengthen
    out = []
    @families.each -> (key, family)
      advance(family, true, out)
      advance(family, false, out)
    # A tightened difference or sum can itself constrain other variables.
    if !@links.empty?()
      out.each -> (th)
        links = @links[type_of(th.concl.a.b).id]
        if links != nil
          entry = normalize(th)
          if entry == nil
            next
          if entry.atom == nil
            links.add(th, entry.row)
          else
            links.wake(entry.atom, entry.positive, true)
    @links.each -> (id, links) links.propagate(self, out)
    out

  # The endpoints may already contradict a premise or the negated goal.
  # Check the single offending row before retrying the full elimination.
  -> finish(c)
    @links.each -> (id, links)
      if links.contradiction != nil
        return @k.false_elim(links.contradiction, c)
    if binop_opcode(c) != OP_LE && binop_opcode(c) != OP_LT
      return nil
    links = @links[type_of(c.a.b).id]
    if links == nil
      return nil
    neg = []
    @prover.normalize_comparisons(@k.assume(@k.neg_tm(c)), neg)
    if neg.size != 1
      return nil
    entry = normalize(neg[0])
    if entry != nil
      bot = links.refute(neg[0], entry.row)
      if bot != nil
        return @prover.classical_by_contra(c, bot)
    nil

  -> gap(goal, extra, lower, upper, adjacent)
    if adjacent
      bot = integer_path_conflict(@k, [@k.assume(lower), @k.assume(upper)])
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

# One direction of an integer comparison, in the form Σ aᵢxᵢ + c ≥ 0.
+ ExclusionLink
  ro :proof, :coef, :constant
  rw :queued

  -> new(@proof, @coef, @constant)
    @queued = false

# Bounds obtained from exclusions can reach another excluded value via
# an inequality. Index each row by the endpoints it reads, so tightening
# one endpoint only wakes the affected rows.
+ ExclusionLinks
  ro :contradiction

  -> new(@prover, @ty, @rows, @domains)
    @k = @prover.k
    @le = @k.mk_const("≤", ty_funs([@ty, @ty], ty_bool))
    @not_le = @prover.session.lemma_at("not_le", @ty)
    @terms = {}
    @watch = {}
    @produced = {}
    @links = []
    @queue = []
    @priority = []
    @contradiction = nil
    @fuel = 4096
    @updates = 256

  -> add(th, row)
    register(ExclusionLink.new(th, row.coef, row.c0[0]))
    if row.rel == :eq
      register(ExclusionLink.new(@k.sym(th), poly_scale(row.coef, Q_NEG_ONE), zsub(0, row.c0[0])))

  -> register(link)
    link.coef.each -> (v, q)
      @terms[v] = nil
      if @domains[v] == nil
        @domains[v] = ExclusionFamily.new
      # A positive coefficient needs an upper bound, a negative one a lower.
      key = 2*v + (q[0] > 0 ? 1 : 0)
      @produced[2*v + (q[0] > 0 ? 0 : 1)] = true
      if @watch[key] == nil
        @watch[key] = []
      @watch[key].push(link)
    @links.push(link)

  -> enqueue(link, priority = false)
    if priority
      @priority.push(link)
    elsif !link.queued
      @queue.push(link)
    link.queued = true

  -> wake(v, lower, priority)
    dependents = @watch[2*v + (lower ? 0 : 1)]
    if dependents != nil
      dependents.each -> (other) enqueue(other, priority)

  -> propagate(search, out)
    if @not_le == nil
      return
    @rows.fill_atoms(@terms)
    if @ty == TY_NAT_SINGLETON
      zero = @prover.session.lemma_at("zero_le", @ty)
      if zero != nil
        @terms.each -> (v, term)
          if term != nil && @domains[v].bounds[0] == nil
            @domains[v].bound(@k.spec(term, zero), 0, true)
    # Start at the sources of a chain. A row can isolate one unknown
    # if all its other inputs are fixed by the initial bounds. Remaining
    # rows (including cycles) get a turn after these changes propagate.
    @links.each -> (link)
      waiting = 0
      link.coef.each -> (v, q)
        side = q[0] > 0 ? 1 : 0
        if @produced.has_key?(2*v + side) || @domains[v].bounds[side] == nil
          waiting += 1
      if waiting <= 1
        enqueue(link)
    drain(search, out)
    @links.each -> (link) enqueue(link)
    drain(search, out)

  -> drain(search, out)
    # Follow a newly excluded endpoint before sending intermediate
    # bounds back through an equality. Promoting a pending row leaves
    # a stale entry on the ordinary stack, which can be skipped.
    while (!@queue.empty?() || !@priority.empty?()) && @updates > 0 && @contradiction == nil
      link = @priority.empty?() ? @queue.pop : @priority.pop
      if !link.queued
        next
      link.queued = false
      @fuel -= link.coef.size
      if @fuel < 0
        break
      relax(link, search, out)

  -> refute(th, row)
    total = row.c0[0]
    row.coef.each -> (v, q)
      if @domains[v] == nil
        return nil
      bound = @domains[v].bounds[q[0] > 0 ? 1 : 0]
      if bound == nil
        return nil
      total = zadd(total, zmul(q[0], bound[0]))
    total < 0 ? cancel(ExclusionLink.new(th, row.coef, row.c0[0]), nil, nil) : nil

  # To isolate x, maximize all other summands. At most one endpoint
  # can be unknown, in which case only that coordinate can improve.
  -> relax(link, search, out)
    total = link.constant
    missing = nil
    link.coef.each -> (v, q)
      bound = @domains[v].bounds[q[0] > 0 ? 1 : 0]
      if bound == nil
        if missing != nil
          return
        missing = v
      else
        total = zadd(total, zmul(q[0], bound[0]))
    if missing == nil && total < 0
      @contradiction = cancel(link, nil, nil)
      return
    link.coef.each -> (v, q)
      if (missing != nil && missing != v) || @terms[v] == nil || @updates <= 0
        next
      a = q[0]
      lower = a > 0
      family = @domains[v]
      rest = total
      if missing == nil
        rest = zsub(total, zmul(a, family.bounds[lower ? 1 : 0][0]))
      rounded = int_fdiv(rest, a.abs)
      value = lower ? zsub(0, rounded) : rounded
      old = family.bounds[lower ? 0 : 1]
      if old != nil && (lower ? value <= old[0] : value >= old[0])
        next
      if @ty == TY_NAT_SINGLETON && value < 0
        next
      proof = certify(link, v, value, lower)
      family.bound(proof, value, lower)
      before = out.size
      search.advance(family, lower, out)
      @updates -= 1
      wake(v, lower, out.size > before)

  # Refute the strict opposite of the proposed endpoint. Divide each
  # original row to recover its primitive integer coefficients, then
  # cancel each variable with the corresponding bound multiplied by |aᵢ|.
  -> certify(link, target, value, lower)
    x = @terms[target]
    k = mk_lit(value, @ty)
    lhs = lower ? k : x
    rhs = lower ? x : k
    claim = mk_apps(@le, [lhs, rhs])
    opposite = @k.mp(@k.spec(rhs, @k.spec(lhs, @not_le)), @k.assume(@k.neg_tm(claim)))
    @prover.classical_by_contra(claim, cancel(link, target, opposite))

  -> cancel(link, target, opposite)
    facts = [link.proof]
    n = link.coef.size + 1
    steps = [[:div, 0]]
    weights = [[n, Q_ONE]]
    link.coef.each -> (v, q)
      i = facts.size
      bound = v == target ? opposite : @domains[v].bounds[q[0] > 0 ? 1 : 0][1]
      facts.push(bound)
      steps.push([:div, i])
      weights.push([n + i, [q[0].abs, 1]])
    steps.push([:comb, weights])
    @k.int_farkas(facts, steps)
