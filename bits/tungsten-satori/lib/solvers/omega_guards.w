# A case decision may determine many expressions. Keep the proof of each
# known guard so a hint, a projected conjunction or a branch assumption
# follows the equality that used it all the way to the final theorem.
+ OmegaGuards
  ro :disjunction, :assigned, :left, :right

  -> new(@session, hyps, extra)
    @d = @session.d
    @k = @session.k
    @if_rules = {}
    @definitions = {}
    @known = {}
    hyps.each -> (h) remember(@k.assume(h[1]))
    extra.each -> (th) remember(th)

  -> remember(th)
    p = th.concl
    bucket = @known[p.h]
    if bucket == nil
      @known[p.h] = [th]
    else
      if bucket.any?(-> (old) tm_eq(old.concl, p))
        return
      bucket.push(th)
    op = binop_opcode(p)
    if op == OP_AND
      remember(@k.conj1(th))
      remember(@k.conj2(th))
    elsif op == OP_LT
      # x < y settles both x ≤ y and ¬ y ≤ x. Use the actual order
      # theorem at this type, retaining the proof of strictness.
      ty = type_of(p.a.b)
      if ty.tag == :c
        law = @k.axioms["lt_iff_le_not_le." + ty.name]
        if law != nil && law.tags.empty?()
          pair = @k.eq_mp(@k.spec(p.b, @k.spec(p.a.b, law)), th)
          remember(@k.conj1(pair))
          remember(@k.conj2(pair))

  -> known(p)
    bucket = @known[p.h]
    if bucket != nil
      bucket.each -> (th)
        if tm_eq(th.concl, p)
          return th
    nil

  # Bound both candidate inspection and branch expansion. The first
  # unresolved guard determines this split. Gather all its consequences
  # and any terms already determined by the context in the same pass.
  -> collect(terms)
    # Independent subtotals can reuse the fact index and instantiated
    # rules. The split and both lists of equations belong to this call.
    @assigned = {}
    @disjunction = nil
    @left = []
    @right = []
    i = 0
    while i < terms.size && i < 64 && @left.size < 32
      consider(terms[i])
      i += 1

  -> consider(t)
    if binop_opcode(t) == OP_SUB
      d = dest_binop(t, "-")
      tot = @session.lemma_at("le_total", ty_nat)
      sac = @session.lemma_at("sub_add_cancel", ty_nat)
      sez = @session.lemma_at("sub_eq_zero", ty_nat)
      if tot != nil && sac != nil && sez != nil
        disj = @k.spec(d[0], @k.spec(d[1], tot))
        pq = dest_binop(disj.concl, "∨")
        if !relevant?(pq[0], pq[1])
          return
        f1 = @k.mp(@k.spec(d[1], @k.spec(d[0], sac)), @k.assume(pq[0]))
        f2 = @k.mp(@k.spec(d[1], @k.spec(d[0], sez)), @k.assume(pq[1]))
        return add(t, disj, f1, f2)
    elsif t.a.op == OP_ABS
      x = t.b
      aon = @session.lemma_at("abs_of_nonneg", ty_int)
      aog = @session.lemma_at("abs_of_neg", ty_int)
      nle = @session.lemma_at("not_le", ty_int)
      if aon != nil && aog != nil && nle != nil
        le_tm = mk_apps(@k.mk_const("≤", ty_funs([ty_int, ty_int], ty_bool)), [mk_lit(0, ty_int), x])
        nle_tm = @k.neg_tm(le_tm)
        if !relevant?(le_tm, nle_tm)
          return
        f1 = @k.mp(@k.spec(x, aon), @k.assume(le_tm))
        hlt = @k.mp(@k.spec(x, @k.spec(mk_lit(0, ty_int), nle)), @k.assume(nle_tm))
        f2 = @k.mp(@k.spec(x, aog), hlt)
        return add(t, @k.excluded_middle(le_tm), f1, f2)
    else
      if t.a.a.tag == :const
        it = minmax_split(t, t.a.a)
        if it == nil
          return
      else
        it = [t, t.a.a.b, t.a.b, t.b, nil]
      rules = if_rules(type_of(t))
      if rules != nil
        cond_tm = it[1]
        ncond_tm = @k.neg_tm(cond_tm)
        negative = cond_tm.tag == :app && cond_tm.a.op == OP_NOT
        if negative ? !relevant?(cond_tm.b, cond_tm) : !relevant?(cond_tm, ncond_tm)
          return
        f1 = @k.mp(@k.spec(it[3], @k.spec(it[2], @k.spec(cond_tm, rules[0]))), @k.assume(cond_tm))
        f2 = @k.mp(@k.spec(it[3], @k.spec(it[2], @k.spec(cond_tm, rules[1]))), @k.assume(ncond_tm))
        if it[4] != nil
          f1 = @k.trans(it[4], f1)
          f2 = @k.trans(it[4], f2)
        # Canonicalize a negative condition. The false branch of ¬p
        # requires an actual proof of ¬¬p under the assumption p.
        if negative
          pos = cond_tm.b
          nn = @k.not_intro(cond_tm, @k.not_elim(@k.assume(cond_tm), @k.assume(pos)))
          return add(t, @k.excluded_middle(pos), @d.prove_hyp(nn, f2), f1)
        return add(t, @k.excluded_middle(cond_tm), f1, f2)

  # Type instantiation and definition lookup are shared by all terms at
  # this type in this decision. No branch proofs enter these caches.
  -> if_rules(ty)
    rules = @if_rules[ty.id]
    if rules == nil
      ip = @session.theorem("if_pos")
      ineg = @session.theorem("if_neg")
      if ip == nil || ineg == nil
        return nil
      pos = @k.inst_type(ip, {tm_tyvars(ip.concl)[0] => ty})
      neg = @k.inst_type(ineg, {tm_tyvars(ineg.concl)[0] => ty})
      rules = [pos, neg]
      @if_rules[ty.id] = rules
    rules

  -> minmax_split(t, h)
    conv = nil
    u0 = @definitions[h.h]
    if u0 == nil || !tm_eq(u0.concl.a.b, h)
      u0 = Simp.new(@d, [make_rule(@d, @k.defs[h.name], h.name)]).rewrite_top(h, 0)
      @definitions[h.h] = u0
    if u0 != nil
      u1 = @d.ap_thm(u0, t.a.b)
      r1 = u1.concl.b
      if r1.tag == :app && r1.a.tag == :lam
        u1 = @k.trans(u1, @k.beta(r1))
      u2 = @d.ap_thm(u1, t.b)
      r2 = u2.concl.b
      if r2.tag == :app && r2.a.tag == :lam
        conv = @k.trans(u2, @k.beta(r2))
    if conv == nil
      conv = @d.compute_conv(t)
    rhs = conv.concl.b
    rsp = strip_app(rhs)
    if rsp[0].tag == :const && rsp[0].op == OP_ITE && rsp[1].size == 3
      return [t, rsp[1][0], rsp[1][1], rsp[1][2], conv]
    nil

  # After selecting an unknown guard, skip unrelated conditions before
  # instantiating the two branch theorems. Hash hits still need add's
  # exact check. A collision can only cost an extra instantiation.
  -> relevant?(p, q)
    if @disjunction == nil || @known.has_key?(p.h) || @known.has_key?(q.h)
      return true
    a = @disjunction.concl.a.b
    b = @disjunction.concl.b
    (a.h == p.h && b.h == q.h) || (a.h == q.h && b.h == p.h)

  # The two equalities assume the respective sides of the disjunction.
  # For natural subtraction these are opposite weak inequalities, so
  # never manufacture one guard by negating the other.
  -> add(t, disj, yes, no)
    p = disj.concl.a.b
    q = disj.concl.b
    guard = known(p)
    if guard != nil
      yes = @d.prove_hyp(guard, yes)
      no = yes
    else
      guard = known(q)
      if guard != nil
        no = @d.prove_hyp(guard, no)
        yes = no
      elsif @disjunction == nil
        @disjunction = disj
      elsif tm_eq(@disjunction.concl.a.b, q) && tm_eq(@disjunction.concl.b, p)
        tmp = yes
        yes = no
        no = tmp
      elsif !tm_eq(@disjunction.concl, disj.concl)
        return
    tm_set_add?(@assigned, t)
    @left.push(yes)
    @right.push(no)

# Simultaneous top-down conversion for one branch. Rewriting a conditional
# before its arguments discards the unselected branch, even inside f (if ...).
# Memoize only within this branch. Structural equality resolves hash collisions.
+ OmegaReduction
  ro :facts

  -> new(@k, equations)
    @facts = []
    @rules = {}
    @memo = {}
    equations.each -> (th)
      lhs = th.concl.a.b
      # sub_add_cancel supplies (a-b)+b = a, not an equation for a-b.
      # Keep it as a linear constraint even when (a-b)+b is absent.
      if binop_opcode(lhs) == OP_ADD
        @facts.push(th)
      else
        bucket = @rules[lhs.h]
        if bucket == nil
          @rules[lhs.h] = [th]
        else
          bucket.push(th)

  -> convert(t)
    if t.tag != :app || (t.search_ops & TERM_OMEGA_SPLIT) == 0 || @rules.empty?()
      return nil
    old = @memo[t.h]
    if old != nil && tm_eq(old[0], t)
      return old[1]
    # A rule that rewrites back to an active term must not recurse.
    entry = [t, nil]
    @memo[t.h] = entry
    entry[1] = step(t)
    entry[1]

  -> step(t)
    bucket = @rules[t.h]
    if bucket != nil
      bucket.each -> (th)
        if tm_eq(th.concl.a.b, t)
          inner = convert(th.concl.b)
          return inner == nil ? th : @k.trans(th, inner)
    f = convert(t.a)
    x = convert(t.b)
    if f == nil && x == nil
      return nil
    @k.mk_comb(f == nil ? @k.refl(t.a) : f, x == nil ? @k.refl(t.b) : x)

  -> reduce_fact(th)
    eq = convert(th.concl)
    eq == nil ? th : @k.eq_mp(eq, th)
