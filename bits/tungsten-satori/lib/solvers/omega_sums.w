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

# A node records the two projected subtotals and the reduction from its
# parent. Only a genuine case split has a second child.
+ OmegaChoice
  ro :lhs, :rhs, :path, :reduction
  rw :split, :yes, :no

  -> new(@lhs, @rhs, @path, @reduction)
    @split = nil
    @yes = nil
    @no = nil

# Candidate values for one variable on a path through integer tests.
# This supplies samples only. An empty interval cannot prove anything.
+ OmegaSamples
  -> new(@ty)
    @lo = @ty == TY_NAT_SINGLETON ? 0 : nil
    @hi = nil
    @excluded = {}

  -> constrain(op, n, left, neg)
    if op == OP_EQ
      if neg
        @excluded[n] = true
      else
        lower(n)
        upper(n)
      return
    strict = (op == OP_LT) != neg
    if left == neg
      lower(strict ? zadd(n, 1) : n)
    else
      upper(strict ? zsub(n, 1) : n)

  -> lower(n)
    if @lo == nil || @lo < n
      @lo = n

  -> upper(n)
    if @hi == nil || @hi > n
      @hi = n

  -> sample(prefer_upper = false)
    if (@lo == nil || prefer_upper) && @hi != nil
      n = @hi
      while @excluded.has_key?(n)
        n = zsub(n, 1)
      if @lo != nil && n < @lo
        return nil
    else
      n = @lo == nil ? 0 : @lo
      while @excluded.has_key?(n)
        n = zadd(n, 1)
      if @hi != nil && n > @hi
        return nil
    mk_lit(n, @ty)

+ OmegaSums
  -> new(@prover, @goal, @extra)
    @session = @prover.session
    @k = @session.k
    @cases = OmegaGuards.new(@session, @goal.hyps, @extra)
    @remaining = 512
    @limit = 32
    @leaves = 128
    @nodes = 256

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
    if guards.size > 32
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
          if @others.size >= 31 || guard.h == @guard.h || @others.any?(-> (p) p.h == guard.h)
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
    if guard != nil && tm_eq(guard, target)
      return @k.assume(guard)
    if binop_opcode(target) != OP_LE
      return linear_branch(guard, target, path)
    # Swapping the proposed endpoint reverses the comparison. If we
    # already have that proof, try it before running linear arithmetic.
    reverse = mk_apps(@le, [target.b, target.a.b])
    if @cases.known(reverse) != nil
      return nil
    if guard != nil && guard.tag == :app && guard.a.op == OP_NOT && tm_eq(guard.b, reverse)
      total = @session.lemma_at("le_total", @ty)
      if total != nil && total.tags.empty?()
        either = @k.spec(target.b, @k.spec(target.a.b, total))
        absurd = @k.not_elim(@k.assume(guard), @k.assume(reverse))
        return @k.disj_cases(either, @k.assume(target), @k.false_elim(absurd, target))
    linear_branch(guard, target, path)

  -> linear_branch(guard, target, path)
    begin
      facts = path == nil ? [@k.assume(guard)] : path.map(-> (p) @k.assume(p))
      @prover.arith_prove_core(@goal.with_concl(target), @extra + facts)
    rescue _miss
      nil

  -> branch(red, guard, claim, path = nil)
    eq = red.convert(claim)
    if eq == nil
      return nil
    proof = leaf_proof(guard, eq.concl.b, path)
    proof == nil ? nil : @k.eq_mp(@k.sym(eq), proof)

  -> leaf_proof(guard, target, path)
    if binop_opcode(target) == OP_LE && tm_eq(target.a.b, target.b)
      return @k.spec(target.b, @refl)
    # A projected sum can still contain all 32 weighted terms.
    if target.cl && @prover.small_model_term?(target, [512, 1, false])
      decision = @k.compute(target)
      if decision.concl.b.op != OP_TRUE
        return nil
      return @prover.d.eqt_elim(decision)
    order_proof(guard, target, path)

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
    proof = choice_bound(l, r, a, disj)
    if proof != nil
      out.push(proof)

  -> choice_bound(l, r, a, disj)
    if disj == nil
      claim = mk_apps(@le, [plus(l, project(a, r)), plus(project(a, l), r)])
      return branch(a, nil, claim)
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
          if @choices != nil && p.tag == :var
            @choices[p.vkey] = choice == a ? @k.truth_tm : @k.false_tm
          return @k.disj_cases(disj, yes, no)
    nil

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
    if group.linked.size > 3
      tree_bound(group, out)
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
        suggest(endpoint[1])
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

  # A failed leaf or a worst endpoint suggests a concrete assignment.
  # Combine tests of the same variable, including reversed comparisons
  # and default arms that exclude several literal keys.
  -> suggest(path)
    if @choices == nil
      return
    path.each -> (p)
      neg = p.tag == :app && p.a.op == OP_NOT
      t = neg ? p.b : p
      if t.tag == :var
        @choices[t.vkey] = neg ? @k.false_tm : @k.truth_tm
        next
      op = binop_opcode(t)
      if op != OP_EQ && op != OP_LE && op != OP_LT
        next
      left = t.a.b.tag == :var
      x = left ? t.a.b : t.b
      value = left ? t.b : t.a.b
      if x.tag != :var || value.tag != :lit || (x.ty != TY_NAT_SINGLETON && x.ty != TY_INT_SINGLETON)
        next
      if @samples[x.vkey] == nil
        @samples[x.vkey] = OmegaSamples.new(x.ty)
      @samples[x.vkey].constrain(op, value.val, left, neg)

  # In a chain of n choices only n+1 branches can be reached. Stop at
  # each outer conditional until its guard has selected an operand.
  -> visible(t, terms)
    if t == nil || t.tag != :app || (t.search_ops & TERM_PIECEWISE) == 0
      return
    if omega_conditional?(t)
      terms.push(t)
      return
    visible(t.a, terms)
    visible(t.b, terms)

  # Each distinct unresolved outer guard is present on every path.
  # A dense product can exhaust the leaf budget before a single inner
  # choice is needed. Do not build a partial tree in that case.
  -> too_many?(terms, path)
    if terms.size < 8 && (1 << terms.size) <= @leaves
      return false
    seen = {}
    needed = 1
    terms.each -> (t)
      p = omega_guard(t)
      if !tm_set_add?(seen, p)
        next
      q = @k.neg_tm(p)
      if @cases.known(p) != nil || @cases.known(q) != nil || hyps_has?(path, p) || hyps_has?(path, q)
        next
      needed *= 2
      if needed > @leaves
        return true
    false

  -> expand(node, leaves, depth)
    if @nodes <= 0 || @leaves <= 0 || depth > 32
      return false
    @nodes -= 1
    terms = []
    visible(node.lhs, terms)
    visible(node.rhs, terms)
    if terms.empty?()
      @leaves -= 1
      leaves.push(node)
      return true
    if too_many?(terms, node.path)
      return false
    @cases.collect(terms)
    if @cases.left.empty?()
      return false
    split = @cases.disjunction
    yes = @cases.left
    no = @cases.right
    path = node.path
    if split != nil
      p = split.concl.a.b
      q = split.concl.b
      if hyps_has?(path, q)
        yes = no
      elsif !hyps_has?(path, p)
        node.split = split
        node.no = child(node, no, path + [q])
        path = path + [p]
    node.yes = child(node, yes, path)
    expand(node.yes, leaves, depth + 1) && (node.no == nil || expand(node.no, leaves, depth + 1))

  -> child(parent, equations, path)
    red = OmegaReduction.new(@k, equations)
    OmegaChoice.new(project(red, parent.lhs), project(red, parent.rhs), path, red)

  # Multiplication on naturals is monotone in each factor. Combining
  # independent bounds avoids enumerating a product of binary choices.
  -> scaled(k, th)
    a = th.concl.a.b
    b = th.concl.b
    @k.mp(@k.spec(b, @k.spec(a, @k.spec(k, @scale))), th)

  -> product_bound(t, upper)
    if (t.search_ops & TERM_PIECEWISE) == 0
      return @k.spec(t, @refl)
    if omega_conditional?(t)
      # Correlated factors can have a tighter joint maximum. Leave them
      # and nested choices to the decision tree.
      if ((t.a.b.search_ops | t.b.search_ops) & TERM_PIECEWISE) != 0 || !tm_set_add?(@factors, omega_guard(t))
        return nil
      @cases.collect([t])
      if @cases.left.empty?()
        return nil
      red = OmegaReduction.new(@k, @cases.left)
      return choice_bound(upper ? t : nil, upper ? nil : t, red, @cases.disjunction)
    if binop_opcode(t) != OP_MUL
      return nil
    left = product_bound(t.a.b, upper)
    if left == nil
      return nil
    right = product_bound(t.b, upper)
    if right == nil
      return nil
    # From a ≤ b and c ≤ d, derive a*c ≤ b*c ≤ b*d.
    a = left.concl.a.b
    b = left.concl.b
    c = right.concl.a.b
    ca = @k.spec(a, @k.spec(c, @comm))
    cb = @k.spec(b, @k.spec(c, @comm))
    swap = @k.mk_comb(@k.mk_comb(@k.refl(@le), ca), cb)
    first = @k.eq_mp(swap, scaled(c, left))
    second = scaled(b, right)
    chain = @k.spec(second.concl.b, @k.spec(first.concl.b, @k.spec(first.concl.a.b, @trans)))
    @k.mp(@k.mp(chain, first), second)

  # Compare two reachable differences without subtracting naturals.
  # Selecting an endpoint is a heuristic. The final proof must check
  # the same bound independently at every leaf.
  -> tree_bound(group, out)
    if @ty == TY_NAT_SINGLETON && (group.sides[0] == nil || group.sides[1] == nil)
      upper = group.sides[1] == nil
      term = upper ? group.sides[0] : group.sides[1]
      if binop_opcode(term) == OP_MUL
        @scale = @prover.auto_loaded_rule("mul_le_mul_left.nat")
        @comm = @prover.auto_loaded_rule("mul_comm.nat")
        @trans = @prover.auto_loaded_rule("le_trans.nat")
        if @scale != nil && @comm != nil && @trans != nil
          @factors = {}
          product = product_bound(term, upper)
          if product != nil
            out.push(product)
            return
    root = OmegaChoice.new(group.sides[0], group.sides[1], [], nil)
    leaves = []
    if !expand(root, leaves, 0)
      return
    # With only one group in the goal, prove its original comparison.
    # No extremum or final linear combination is needed.
    if @count == 1 && @choices != nil
      op = binop_opcode(@goal.concl)
      if op == OP_LE || op == OP_LT
        @direct = tree_proof(root, @goal.concl)
        return
    best = worst_leaf(leaves)
    claim = mk_apps(@le, [plus(root.lhs, best.rhs), plus(best.lhs, root.rhs)])
    proof = tree_proof(root, claim)
    if proof != nil
      out.push(proof)
      if proof.hyps.empty?()
        @previous = [group, proof]
      suggest(best.path)

  -> worst_leaf(leaves)
    best = leaves[0]
    leaves.each -> (leaf)
      if leaf != best
        test = mk_apps(@le, [plus(leaf.lhs, best.rhs), plus(best.lhs, leaf.rhs)])
        if leaf_proof(leaf.path[0], test, leaf.path) == nil
          best = leaf
    best

  -> reachable_leaf(target, path)
    guard = path.empty?() ? nil : path[0]
    proof = leaf_proof(guard, target, path)
    # A false constant comparison may occur on an impossible path.
    # Only the arithmetic checker can discharge it by contradiction.
    if proof == nil && target.cl && path.any?(-> (p) ordered_guard?(p))
      absurd = linear_branch(guard, @k.false_tm, path)
      if absurd != nil
        return @k.false_elim(absurd, target)
    proof

  -> tree_proof(node, claim)
    eq = node.reduction == nil ? nil : node.reduction.convert(claim)
    target = eq == nil ? claim : eq.concl.b
    if node.yes == nil
      proof = reachable_leaf(target, node.path)
      if proof == nil
        suggest(node.path)
    else
      proof = tree_proof(node.yes, target)
      if proof != nil && node.no != nil
        other = tree_proof(node.no, target)
        if other == nil
          return nil
        proof = @k.disj_cases(node.split, proof, other)
    if proof == nil || eq == nil
      return proof
    @k.eq_mp(@k.sym(eq), proof)

  -> ordered_guard?(p)
    op = binop_opcode(p.tag == :app && p.a.op == OP_NOT ? p.b : p)
    op == OP_LT || op == OP_LE

  # Only join terms whose guards all test the same numeric variable.
  # The key is an index, never evidence of equality.
  -> coordinate(p)
    if !cmp_rel?(p)
      return nil
    left = p.a.b.tag == :var
    v = left ? p.a.b : p.b
    key = left ? p.b : p.a.b
    if v.tag != :var || !key.cl || (v.ty != TY_NAT_SINGLETON && v.ty != TY_INT_SINGLETON)
      return nil
    v

  -> partitions(c, out)
    by_var = {}
    @groups.each -> (h, group)
      if h != group.guard.h
        next
      x = coordinate(group.guard)
      if x == nil
        next
      if group.linked != nil && !group.linked.all?(-> (p) same_coordinate?(p, x))
        next
      if by_var[x.vkey] == nil
        by_var[x.vkey] = []
      by_var[x.vkey].push(group)
    done = {}
    by_var.each -> (key, groups)
      if groups.size < 2
        next
      direct = @choices != nil && groups.size == @count
      # Beyond the ordinary split depth, try the cheaper independent
      # bounds first. Keep them for fallback if the joint proof fails.
      separate = direct && groups.size > 5 && groups.all?(-> (group) group.linked == nil)
      if separate
        groups.each -> (group) bound(group, out)
        if !out.empty?()
          begin
            @direct = @prover.arith_prove_core(@goal, @extra + out)
            return done
          rescue _miss
            0
      proof = partition_bound(groups, direct ? c : nil)
      if proof != nil
        if direct
          @direct = proof
          return done
        out.push(proof)
      if proof != nil || separate
        groups.each -> (group) done[group.guard.h] = true
    done

  -> same_coordinate?(p, x)
    v = coordinate(p)
    v != nil && tm_eq(v, x)

  # Use one partition per variable. If it covers the goal, check the
  # original comparison. Otherwise prove a subtotal bound so arithmetic
  # can combine different variables without a Cartesian product.
  -> partition_bound(groups, claim)
    x = coordinate(groups[0].guard)
    line = OmegaPartition.new(@prover, x, @cases)
    if !line.available?()
      return nil
    l = nil
    r = nil
    groups.each -> (group)
      if !tm_eq(x, coordinate(group.guard))
        return nil
      if group.linked == nil
        if !line.add(group.guard, group.terms)
          return nil
      else
        group.linked.each -> (p)
          if !line.add(p, group.terms.select(-> (t) tm_eq(omega_guard(t), p)))
            return nil
      if claim == nil
        l = plus(l, group.sides[0])
        r = plus(r, group.sides[1])
    line.prepare
    n = line.cuts.size + 1
    if n > @leaves
      return nil
    leaves = []
    best = nil
    if claim == nil
      i = 0
      while i < n
        red = line.reduction(i)
        leaves.push(OmegaChoice.new(project(red, l), project(red, r), line.path(i), red))
        i += 1
      best = worst_leaf(leaves)
      claim = mk_apps(@le, [plus(l, best.rhs), plus(best.lhs, r)])
    proof = nil
    i = n - 1
    while i >= 0
      red = leaves.empty?() ? line.reduction(i) : leaves[i].reduction
      path = leaves.empty?() ? line.path(i) : leaves[i].path
      eq = red.convert(claim)
      if eq == nil
        return nil
      leaf = reachable_leaf(eq.concl.b, path)
      if leaf == nil
        if leaves.empty?()
          suggest(path)
        return nil
      proof = line.join(i, @k.eq_mp(@k.sym(eq), leaf), proof)
      i -= 1
    if !leaves.empty?()
      suggest(best.path)
    @leaves -= n
    proof

  # A target L ≤ R needs upper bounds for L and lower bounds for R.
  # A premise L ≤ R can instead supply a lower bound for R via L and
  # an upper bound for L via R. Equalities work in either direction.
  -> bounds(out, choices)
    @choices = choices
    @direct = nil
    @samples = {}
    comparison(@goal.concl, 0, out)
    @choices = nil
    if @direct != nil
      return @direct
    @samples.each -> (key, range)
      value = range.sample
      if value != nil
        choices[key] = value
    @goal.hyps.each -> (h) premise(h[1], out)
    @extra.each -> (th) premise(th.concl, out)
    nil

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
    done = @count > 1 && @groups.size <= 32 ? partitions(c, out) : nil
    if @direct != nil
      return
    @groups.each -> (h, group)
      if h != group.guard.h || group.terms.empty?()
        next
      @limit -= 1
      if done != nil && done.has_key?(h)
        next
      if group.linked == nil
        bound(group, out)
      else
        linked_bound(group, out)
