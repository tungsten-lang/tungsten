# A sum can contain dozens of independent decisions. Bound the contribution
# of each condition separately, then let the ordinary arithmetic checker
# combine the resulting inequalities. Every bound is a theorem by cases.
-> omega_conditional?(t)
  t.tag == :app && t.a.tag == :app && t.a.a.tag == :app && t.a.a.a.op == OP_ITE

-> omega_guard(t)
  p = t.a.a.b
  p.tag == :app && p.a.op == OP_NOT ? p.b : p

# A guard can occur on both sides with either polarity. Its two
# subtotals and the original conditionals form a single obligation.
+ OmegaSubtotal
  ro :guard, :sides, :terms

  -> new(@guard)
    @sides = [nil, nil]
    @terms = []

+ OmegaSums
  -> new(@prover, @goal, @extra)
    @session = @prover.session
    @k = @session.k
    @cases = OmegaGuards.new(@session, @goal.hyps, @extra)
    @remaining = 512
    @limit = 32

  # Sum the terms on each side that depend on one guard. Preserve their
  # sign without introducing truncated subtraction on naturals.
  -> collect(t, side)
    if @remaining <= 0 || (t.search_ops & TERM_PIECEWISE) == 0
      return
    @remaining -= 1
    op = binop_opcode(t)
    if op == OP_ADD || (op == OP_SUB && @ty != TY_NAT_SINGLETON)
      collect(t.a.b, side)
      collect(t.b, op == OP_ADD ? side : 1 - side)
      return
    if t.tag == :app && t.a.op == OP_NEG && @ty != TY_NAT_SINGLETON
      collect(t.b, 1 - side)
      return
    # Also accept a weighted term or a call like f (if p then a else b).
    # Leave summands mixing several guards to the usual split search.
    @guard = nil
    @terms = []
    if !scan(t) || @guard == nil
      return
    group = @groups[@guard.h]
    if group == nil
      if @groups.size >= @limit
        return
      group = OmegaSubtotal.new(@guard)
      @groups[@guard.h] = group
    elsif !tm_eq(group.guard, @guard)
      return
    group.sides[side] = plus(group.sides[side], t)
    @terms.each -> (term) group.terms.push(term)

  -> scan(t)
    if t.tag != :app || (t.search_ops & TERM_PIECEWISE) == 0
      return true
    @remaining -= 1
    if @remaining < 0
      return false
    if omega_conditional?(t)
      guard = omega_guard(t)
      if @guard != nil && !tm_eq(guard, @guard)
        return false
      @guard = guard
      @terms.push(t)
      return true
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

  -> order_proof(guard, target)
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
      @prover.arith_prove_core(@goal.with_concl(target), @extra + [@k.assume(guard)])
    rescue _miss
      nil

  -> branch(red, guard, claim)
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
      proof = order_proof(guard, target)
      if proof == nil
        return nil
    @k.eq_mp(@k.sym(eq), proof)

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
      # A hypothesis or hint fixes the choice. Use the resulting
      # equalities even when the two alternatives are incomparable.
      group.sides.each -> (term)
        if term != nil
          eq = a.convert(term)
          if eq != nil
            out.push(eq)
      return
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
    @add = @k.mk_const("+", ty_funs([@ty, @ty], @ty))
    @le = @k.mk_const("≤", ty_funs([@ty, @ty], ty_bool))
    collect(c.a.b, side)
    collect(c.b, 1 - side)
    @groups.each -> (_h, group)
      @limit -= 1
      bound(group, out)
