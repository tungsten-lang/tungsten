# A sum can contain dozens of independent decisions. Bound each group of
# related choices separately and combine the checked bounds by arithmetic.
-> omega_conditional?(t)
  t.tag == :app && t.a.tag == :app && t.a.a.tag == :app && t.a.a.a.op == OP_ITE

-> omega_guard(t)
  p = t.a.a.b
  p.tag == :app && p.a.op == OP_NOT ? p.b : p

# A guard can occur on both sides with either polarity. Link guards
# used together in one summand so their contributions stay correlated.
+ OmegaSubtotal
  ro :guard, :sides, :terms
  rw :linked

  -> new(@guard)
    @sides = [nil, nil]
    @terms = []
    @linked = nil

  -> contains?(p)
    tm_eq(@guard, p) || (@linked != nil && @linked.any?(-> (q) tm_eq(p, q)))

+ OmegaSums
  -> new(@prover, @goal, @extra)
    @session = @prover.session
    @k = @session.k
    @cases = OmegaGuards.new(@session, @goal.hyps, @extra)
    @remaining = 512
    @limit = 32
    @leaves = 128

  # Sum the terms on each side that depend on one guard. Preserve their
  # sign without introducing truncated subtraction on naturals.
  -> collect(t, side)
    if @remaining <= 0 || (t.search_ops & TERM_PIECEWISE) == 0
      return
    op = binop_opcode(t)
    if op == OP_ADD || (op == OP_SUB && @ty != TY_NAT_SINGLETON)
      @remaining -= 1
      collect(t.a.b, side)
      collect(t.b, op == OP_ADD ? side : 1 - side)
      return
    if t.tag == :app && t.a.op == OP_NEG && @ty != TY_NAT_SINGLETON
      @remaining -= 1
      collect(t.b, 1 - side)
      return
    # Track conditions inside weighted terms, calls and nested choices.
    @guard = nil
    @others = nil
    @terms = []
    if !scan(t) || @guard == nil
      return
    group = @groups[@guard.h]
    # A new outer condition can belong to an existing group through an
    # inner one. Resolve that link before reserving a new group.
    if group == nil && @others != nil
      i = 0
      while i < @others.size
        p = @others[i]
        group = @groups[p.h]
        if group != nil
          @others[i] = @guard
          @guard = p
          break
        i += 1
    if group == nil
      if @count >= @limit
        return
      group = OmegaSubtotal.new(@guard)
      @groups[@guard.h] = group
      @count += 1
    elsif !group.contains?(@guard)
      return
    if @others != nil && !connect(group)
      return
    group.sides[side] = plus(group.sides[side], t)
    @terms.each -> (term) group.terms.push(term)

  # Coalesce existing subtotals when a later summand uses both guards.
  # Validate the entire join before moving anything. Each hash points to
  # the owner, but only its first key emits a bound.
  -> connect(group)
    guards = group.linked == nil ? [group.guard] : group.linked.dup
    merged = []
    @others.each -> (p)
      other = @groups[p.h]
      if other != nil && !other.contains?(p)
        return false
      if other == group || merged.include?(other)
        next
      if other == nil
        guards.push(p)
      else
        merged.push(other)
        if other.linked == nil
          guards.push(other.guard)
        else
          guards = guards + other.linked
    if guards.size > 3
      return false
    merged.each -> (other)
      group.sides[0] = plus(group.sides[0], other.sides[0])
      group.sides[1] = plus(group.sides[1], other.sides[1])
      other.terms.each -> (term) group.terms.push(term)
      @count -= 1
    group.linked = guards
    guards.each -> (p) @groups[p.h] = group
    true

  -> scan(t)
    if t.tag != :app || (t.search_ops & TERM_PIECEWISE) == 0
      return true
    @remaining -= 1
    if @remaining < 0
      return false
    if omega_conditional?(t)
      guard = omega_guard(t)
      if @guard == nil
        @guard = guard
      elsif !tm_eq(guard, @guard)
        if @others == nil
          @others = []
        if !@others.any?(-> (p) tm_eq(p, guard))
          if @others.size >= 2 || guard.h == @guard.h || @others.any?(-> (p) p.h == guard.h)
            return false
          @others.push(guard)
      @terms.push(t)
      return scan(t.a.b) && scan(t.b)
    # Count one binary application, as for addition in collect. A bare
    # head cannot contain a choice, so visit only its two arguments.
    if t.a.tag == :app && (t.a.a.tag == :var || t.a.a.tag == :const)
      return scan(t.a.b) && scan(t.b)
    scan(t.a) && scan(t.b)

  -> plus(a, b)
    if a == nil
      return b
    if b == nil
      return a
    mk_apps(@add, [a, b])

  -> project(red, term)
    if term == nil
      return nil
    eq = red.convert(term)
    eq == nil ? term : eq.concl.b

  -> order_proof(guard, target, path)
    known = @cases.known(target)
    if known != nil
      return known
    if tm_eq(guard, target)
      return @k.assume(guard)
    # Swapping the proposed endpoint reverses the comparison. If we
    # already have that proof, try it before running linear arithmetic.
    reverse = mk_apps(@le, [target.b, target.a.b])
    if @cases.known(reverse) != nil
      return nil
    if guard.tag == :app && guard.a.op == OP_NOT && tm_eq(guard.b, reverse)
      total = @session.lemma_at("le_total", @ty)
      if total != nil && total.tags.empty?()
        either = @k.spec(target.b, @k.spec(target.a.b, total))
        absurd = @k.not_elim(@k.assume(guard), @k.assume(reverse))
        return @k.disj_cases(either, @k.assume(target), @k.false_elim(absurd, target))
    begin
      facts = path == nil ? [@k.assume(guard)] : path.map(-> (p) @k.assume(p))
      @prover.arith_prove_core(@goal.with_concl(target), @extra + facts)
    rescue _miss
      nil

  -> branch(red, guard, claim, path = nil)
    eq = red.convert(claim)
    if eq == nil
      return nil
    target = eq.concl.b
    proof = nil
    if tm_eq(target.a.b, target.b)
      proof = @k.spec(target.b, @refl)
    elsif target.cl && @prover.small_model_term?(target, [48, 1, false])
      decision = @k.compute(target)
      if decision.concl.b.op != OP_TRUE
        return nil
      proof = @prover.d.eqt_elim(decision)
    else
      proof = order_proof(guard, target, path)
      if proof == nil
        return nil
    @k.eq_mp(@k.sym(eq), proof)

  # A hypothesis or hint fixes every choice. Use the resulting
  # equalities even when the two alternatives are incomparable.
  -> known_bounds(group, red, out)
    group.sides.each -> (term)
      if term != nil
        eq = red.convert(term)
        if eq != nil
          out.push(eq)

  # L and R contain all summands in the group on the left and right.
  # For a proposed worst branch e, prove L + R[e] ≤ L[e] + R.
  # The e case is reflexive. Check the other branch under its own
  # condition, even when the proposed worst branch is unreachable.
  -> bound(group, out)
    l = group.sides[0]
    r = group.sides[1]
    @cases.collect(group.terms)
    disj = @cases.disjunction
    a = OmegaReduction.new(@k, @cases.left)
    if disj == nil
      return known_bounds(group, a, out)
    b = OmegaReduction.new(@k, @cases.right)
    p = disj.concl.a.b
    q = disj.concl.b
    [a, b].each -> (choice)
      lhs = plus(l, project(choice, r))
      rhs = plus(project(choice, l), r)
      claim = mk_apps(@le, [lhs, rhs])
      yes = branch(a, p, claim)
      if yes != nil
        no = branch(b, q, claim)
        if no != nil
          out.push(@k.disj_cases(disj, yes, no))
          if @choices != nil && p.tag == :var
            @choices[p.vkey] = choice == a ? @k.truth_tm : @k.false_tm
          return

  # Repeated blocks often differ only in the names of their conditions.
  # Keep one closed proof for this comparison. Check both subtotals under
  # simultaneous renaming before instantiating the theorem in the kernel.
  -> reuse(group)
    if @previous == nil
      return nil
    old = @previous[0]
    if old.linked.size != group.linked.size
      return nil
    pairs = []
    rename = {}
    i = 0
    while i < group.linked.size
      from = old.linked[i]
      to = group.linked[i]
      if from.tag != :var || to.tag != :var
        return nil
      # A known branch can give a tighter bound than the general one.
      if !@goal.hyps.empty?() || !@extra.empty?()
        if @cases.known(to) != nil || @cases.known(@k.neg_tm(to)) != nil
          return nil
      pairs.push([from, to])
      rename[from.vkey] = to
      i += 1
    i = 0
    while i < 2
      a = old.sides[i]
      b = group.sides[i]
      if a == nil || b == nil
        if a != b
          return nil
      elsif !tm_eq(tm_subst(a, rename), b)
        return nil
      i += 1
    th = @k.inst(@previous[1], pairs)
    if @choices != nil
      pairs.each -> (pair)
        value = @choices[pair[0].vkey]
        if value != nil
          @choices[pair[1].vkey] = value
    th

  # For a small connected group each leaf is one simultaneous reduction.
  # The low bit selects the first split, so adjacent proofs discharge
  # that disjunction before the next pair of branches is combined.
  -> linked_bound(group, out)
    instance = reuse(group)
    if instance != nil
      out.push(instance)
      return
    splits = []
    known = []
    group.linked.each -> (p)
      @cases.collect(group.terms.select(-> (t) tm_eq(omega_guard(t), p)))
      if @cases.disjunction == nil
        known = known + @cases.left
      else
        splits.push([@cases.disjunction, @cases.left, @cases.right])
    if splits.empty?()
      return known_bounds(group, OmegaReduction.new(@k, known), out)
    count = 1 << splits.size
    if count > @leaves
      return
    @leaves -= count
    leaves = []
    i = 0
    while i < count
      mask = i
      equations = known
      path = []
      splits.each -> (split)
        bit = mask & 1
        equations = equations + split[1 + bit]
        path.push(bit == 0 ? split[0].concl.a.b : split[0].concl.b)
        mask = mask >> 1
      leaves.push([OmegaReduction.new(@k, equations), path])
      i += 1
    l = group.sides[0]
    r = group.sides[1]
    leaves.each -> (endpoint)
      claim = mk_apps(@le, [plus(l, project(endpoint[0], r)), plus(project(endpoint[0], l), r)])
      proof = linked_proof(leaves, splits, claim)
      if proof != nil
        out.push(proof)
        if proof.hyps.empty?()
          @previous = [group, proof]
        if @choices != nil
          endpoint[1].each -> (p)
            if p.tag == :var
              @choices[p.vkey] = @k.truth_tm
            elsif p.tag == :app && p.a.op == OP_NOT && p.b.tag == :var
              @choices[p.b.vkey] = @k.false_tm
        return

  -> linked_proof(leaves, splits, claim)
    proofs = []
    leaves.each -> (leaf)
      th = branch(leaf[0], leaf[1][0], claim, leaf[1])
      if th == nil
        return nil
      proofs.push(th)
    n = proofs.size
    splits.each -> (split)
      i = 0
      while i < n
        proofs[i >> 1] = @k.disj_cases(split[0], proofs[i], proofs[i + 1])
        i += 2
      n = n >> 1
    proofs[0]

  # A target L ≤ R needs upper bounds for L and lower bounds for R.
  # A premise L ≤ R can instead supply a lower bound for R via L and
  # an upper bound for L via R. Equalities work in either direction.
  -> bounds(out, choices)
    @choices = choices
    comparison(@goal.concl, 0, out)
    @choices = nil
    @goal.hyps.each -> (h) premise(h[1], out)
    @extra.each -> (th) premise(th.concl, out)

  -> premise(t, out)
    if @limit <= 0 || @remaining <= 0 || (t.search_ops & TERM_PIECEWISE) == 0
      return
    @remaining -= 1
    op = binop_opcode(t)
    if op == OP_AND
      premise(t.a.b, out)
      premise(t.b, out)
    elsif op == OP_EQ || op == OP_LT || op == OP_LE
      comparison(t, 1, out)
      if op == OP_EQ
        comparison(t, 0, out)

  -> comparison(c, side, out)
    if @limit <= 0 || @remaining <= 0 || !cmp_rel?(c) || (c.search_ops & TERM_PIECEWISE) == 0
      return
    @ty = type_of(c.a.b)
    if !@prover.numeric_type?(@ty)
      return
    @refl = @session.lemma_at("le_refl", @ty)
    if @refl == nil || !@refl.tags.empty?()
      return
    @groups = {}
    @previous = nil
    @count = 0
    @add = @k.mk_const("+", ty_funs([@ty, @ty], @ty))
    @le = @k.mk_const("≤", ty_funs([@ty, @ty], ty_bool))
    collect(c.a.b, side)
    collect(c.b, 1 - side)
    @groups.each -> (h, group)
      if h != group.guard.h || group.terms.empty?()
        next
      @limit -= 1
      if group.linked == nil
        bound(group, out)
      else
        linked_bound(group, out)
