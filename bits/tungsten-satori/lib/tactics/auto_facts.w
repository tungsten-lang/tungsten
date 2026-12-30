# Auto local fact extraction, nonlinear products, predicates, and abs.

+ Prover
  -> auto_residue_facts(goal, target, facts)
    expression = target != nil && residue_expression_head?(target[0].a.b)
    if facts.size == 0 && !expression
      return nil
    known = {}
    facts.each -> (fact)
      source = literal_residue(fact.concl)
      if source == nil
        next
      intrinsic = polynomial_residue(source, true)
      if intrinsic != nil
        claimed = residue_from_fact(intrinsic.concl.a.b, source, fact)
        absurd = residue_disagreement(intrinsic, claimed)
        if absurd != nil
          return @k.false_elim(absurd, goal)
      key = source[0].a.b.h
      bucket = known[key]
      if bucket == nil
        bucket = []
        known[key] = bucket
      else
        bucket.each -> (previous)
          absurd = residue_conflict(source, fact, previous)
          if absurd != nil
            return @k.false_elim(absurd, goal)
      bucket.push([source, fact])
    if expression
      begin
        proof = residue_expression(target[0], known, facts, [64])
        if proof == nil
          proof = polynomial_residue(target, false)
        return finish_residue(target, proof)
      rescue e
        return nil
    nil

  -> collect_divmod(t, seen, out)
    if (t.search_ops & TERM_DIVMOD) == 0 || t.tag != :app
      return 0
    collect_divmod(t.a, seen, out)
    collect_divmod(t.b, seen, out)
    if t.a.tag == :app && t.a.a.tag == :const
      op = t.a.a.op
      if op == OP_DIV || op == OP_MOD
        ty = type_of(t)
        k = t.b
        x = t.a.b
        if ty == TY_NAT_SINGLETON || ty == TY_INT_SINGLETON
          canon = op == OP_DIV ? t : mk_app_raw(mk_app_raw(mk_const_raw("/", ty_fun(ty, ty_fun(ty, ty))), x), k)
          if tm_set_add?(seen, canon)
            out.push(canon)
    0

  # A Prover lives for a single declaration. Reuse these immutable rules
  # over both directions of equalities, conjuncts and case splits. The
  # simplifier and its rewrite budget remain local to an arithmetic attempt.
  -> arithmetic_rules
    if @omega_mode && @omega_rules != nil
      return @omega_rules
    # Normalize the induction constructor even inside opaque function atoms;
    # the resulting equality conversions carry the successor lemma's proof.
    rules = []
    successor = @session.lemma_at("succ_eq_add_one", ty_nat)
    if successor != nil
      rules.push(make_rule(@d, successor, "succ_eq_add_one.nat"))
    if @omega_mode
      [ty_nat, ty_int, ty_rat, ty_real].each -> (nty)
        ["mul_one", "one_mul", "mul_zero", "zero_mul", "add_zero", "zero_add"].each -> ( stem )
          lem_u = @session.lemma_at(stem, nty)
          if lem_u != nil && lem_u.tags.size == 0
            rules.push(make_rule(@d, lem_u, stem + "." + nty.name))
      @omega_rules = rules
    rules

  -> arith_prove_core(goal, extra, with_squares = true)
    c = goal.concl
    # negate goal into a comparison hypothesis
    hyps = []
    goal.hyps.each -> (h)
      hyps.push(@k.assume(h[1]))
    extra.each -> (t)
      hyps.push(t)
    neg = nil
    if c.op == OP_FALSE
      neg = nil
    else
      neg = @k.neg_tm(c)
      hyps.push(@k.assume(neg))
    # Each declaration owns its cache. A miss here still leaves the caller's
    # case splits, extra facts and stronger arithmetic modes available.
    cache = @session.certificates
    mode = (@nl_mode ? 1 : 0) + (@omega_mode ? 2 : 0) + (with_squares ? 4 : 0)
    key = nil
    if cache != nil
      key = cache.row_key(hyps, mode)
      if cache.missed?(key, c, hyps, mode)
        fail("linarith failed")
    rules = arithmetic_rules
    # Fold closed numeric subterms (1 / 2 ^ 4 ↦ 1/16) on the same traversal.
    folder = Simp.new(@d, rules)
    # Reuse only terms already in normal form for the fixed successor
    # rule. Omega has extra rewrites and must run its own simplifier.
    unchanged = cache == nil || @omega_mode ? nil : cache.unchanged
    folded = []
    bottom = nil
    hyps.each -> (h)
      if h.concl.op == OP_FALSE
        return @k.false_elim(h, c)
      begin
        if (h.concl.search_ops & TERM_LAMBDA) != 0
          h = @k.eq_mp(@d.beta_eta_conv(h.concl), h)
        if unchanged != nil
          old = unchanged[h.concl.h & 255]
          if old != nil && tm_eq(old, h.concl)
            folded.push(h)
            next
        eqth = folder.simp_conv_opt(h.concl, 0)
        if eqth == nil
          if unchanged != nil
            unchanged[h.concl.h & 255] = h.concl
          folded.push(h)
        else
          rhs = eqth.concl.b
          if tm_eq(rhs, h.concl)
            folded.push(h)
          elsif rhs.op == OP_FALSE
            bottom = @k.eq_mp(eqth, h)
          elsif rhs.op != OP_TRUE
            folded.push(@k.eq_mp(eqth, h))
      rescue e
        folded.push(h)
    if bottom != nil
      if neg == nil
        return bottom
      return classical_by_contra(c, bottom)
    comps = []
    folded.each -> (h)
      normalize_comparisons(h, comps)
    # group by type
    by_type = {}
    comps.each -> (t)
      ty = type_of(t.concl.a.b)
      arr = by_type[ty.id]
      if arr == nil
        arr = []
        by_type[ty.id] = arr
      arr.push(t)
    by_type.each -> (_tid, ts)
      ty = type_of(first_side(ts[0]))
      # Factor limits apply after relevance selection. A small component
      # can prove the goal even when unrelated hypotheses fill every slot.
      # Retain the full attempt for casts, higher degrees and contradictions
      # in disconnected components.
      f = nil
      target = @nl_mode && ts.size > 12 ? dest_cmp_rel(c) : nil
      if target != nil && ty_eq(ty, type_of(target[1]))
        limit = ty == TY_NAT_SINGLETON ? NL_NAT_FACTOR_LIMIT : NL_FACTOR_LIMIT
        focused = auto_relevant_comparisons(goal, ts, [], limit)
        if !focused.empty?() && focused.size <= limit && (focused.size * 2 <= ts.size || ts.size > limit)
          f = arithmetic_refutation(focused, ty, with_squares)
      if f == nil
        f = arithmetic_refutation(ts, ty, with_squares)
      if f != nil
        return neg == nil ? f : classical_by_contra(c, f)
    if cache != nil
      cache.record_miss(key, c, hyps, mode)
    fail("linarith failed")

  -> arithmetic_refutation(ts, ty, with_squares)
    cast_nn = ty == TY_NAT_SINGLETON ? [] : cast_nat_nonneg(ts, ty)
    ts2 = ty == TY_NAT_SINGLETON ? (ts + nat_nonneg(ts)) : (ts + cast_nn)
    if @nl_mode && ty != TY_NAT_SINGLETON
      ts2 = ts2 + nl_products(ts + cast_nn, ty)
    if ty == TY_NAT_SINGLETON || ty == TY_INT_SINGLETON
      ts2 = integer_strengthen(ts2, ty)
    if @nl_mode && ty == TY_NAT_SINGLETON
      # The cross rule needs non-strict inputs, including the derived
      # 0 ≤ n facts. Its outputs are already non-strict.
      ts2 = ts2 + nl_products_nat(ts2)
    certificates = @session.certificates || ArithmeticCache.new
    coeffs = certificates.search(ts2, ty.name)
    if coeffs == nil && @nl_mode && ty != TY_NAT_SINGLETON
      unified = nl_unify_variables(ts)
      cross_input = unified
      if with_squares
        unified = unified + nl_square_facts(unified, ty)
      unified = unified + cast_nn
      ts3 = unified + nl_products(unified, ty, true)
      coeffs = certificates.search(ts3, ty.name)
      if coeffs == nil && with_squares
        # Try completed squares last, without multiplying them pairwise.
        ts3 = ts3 + nl_square_facts(cross_input, ty, true)
        coeffs = certificates.search(ts3, ty.name)
      ts2 = ts3
    if coeffs != nil
      return @k.farkas(ts2, coeffs)
    if ty == TY_NAT_SINGLETON || ty == TY_INT_SINGLETON
      int_steps = certificates.search(ts2, ty.name, true)
      if int_steps != nil
        return @k.int_farkas(ts2, int_steps)
      if @omega_mode && !@nl_mode && ts2.size <= 64
        intervals = IntIntervalSearch.new(self, ty)
        return intervals.refute(ts2, certificates.rows_for(ty.name))
    nil

  # Check the goal given to the tactic. A failed speculative refinement may
  # be false even when its parent is true.
  -> polynomial_counterexample(goal, hints)
    c = goal.concl
    if goal.hyps.size + hints.size > 16 || !auto_small_term?(c, [384])
      return nil
    premises = goal.hyps.map(-> (h) h[1]) + hints.map(-> (th) th.concl)
    avoid = goal.all_terms
    while true
      binder = dest_unop(c, "∀")
      if binder != nil && binder.tag == :lam
        opened = dest_lam_fresh(binder, avoid)
        avoid = avoid + [opened[0]]
        c = opened[1]
        next
      implication = dest_binop(c, "⇒")
      if implication == nil
        break
      premises.push(implication[0])
      c = implication[1]
    if c.tag != :app || c.a.tag != :app || (c.a.a.op != OP_LT && c.a.a.op != OP_LE)
      return nil
    nodes = [384]
    if premises.size > 16 || !premises.all?(-> (p) auto_small_term?(p, nodes))
      return nil
    begin
      facts = []
      premises.each -> (p) normalize_comparisons(@k.assume(p), facts)
      PolynomialSign.new(self).counterexample(c, facts, premises)
    rescue diagnostic_error
      nil

  -> square_certificate(goal, hints)
    c = goal.concl
    op = binop_opcode(c)
    denial = dest_unop_op(c,OP_NOT)
    if denial != nil && binop_opcode(denial) == OP_EQ
      c = denial
    elsif op != OP_LE && op != OP_LT
      return nil
    ty = type_of(c.a.b)
    if ty != TY_RAT_SINGLETON && ty != TY_REAL_SINGLETON && ty != TY_INT_SINGLETON
      return nil
    begin
      if denial != nil
        return SquareCertificate.new(self,ty).exclude_equality(goal,hints)
      SquareCertificate.new(self, ty).prove(goal, hints)
    rescue unsupported
      nil

  -> auto_polynomial_sign(goal, hints)
    c = goal.concl
    if c.tag != :app || c.a.tag != :app || (c.a.a.op != OP_LT && c.a.a.op != OP_LE)
      return nil
    if goal.hyps.size + hints.size > 24 || !auto_small_term?(c, [384])
      return nil
    facts = []
    goal.hyps.each -> (h)
      if auto_small_term?(h[1], [64])
        normalize_comparisons(@k.assume(h[1]), facts)
    hints.each -> (th)
      if auto_small_term?(th.concl, [64])
        normalize_comparisons(th, facts)
    begin
      PolynomialSign.new(self).prove(c, facts)
    rescue e
      nil

  # positivity: sign facts of the goal's subterms (|x| ≥ 0, exp x > 0, √x ≥ 0, x^(2k) ≥ 0), then nlinarith
  -> tac_positivity(g, args)
    facts = []
    pos_facts(g.goal.concl, facts, {})
    solve = -> (c) arith_prove(g.goal.with_concl(c), facts)
    @nl_mode = true
    begin
      close(g, prove_conjuncts(g.goal.concl, solve))
    ensure
      @nl_mode = false

  -> pos_facts(t, out, seen)
    if t.tag != :app
      return 0
    sp = strip_app(t)
    h = sp[0]
    sp[1].each -> (a)
      pos_facts(a, out, seen)
    if h.tag != :const || !tm_set_add?(seen, t)
      return 0
    ty = type_of(t)
    args = sp[1]
    begin
      if h.op == OP_ABS && args.size == 1
        l = @session.lemma_at("abs_nonneg", ty)
        if l != nil
          out.push(@k.spec(args[0], l))
      elsif h.name == "exp" && args.size == 1
        l = @session.theorem("exp_pos")
        if l != nil
          out.push(@k.spec(args[0], l))
      elsif h.name == "sqrt" && args.size == 1
        l = @session.theorem("sqrt_nonneg")
        if l != nil
          out.push(@k.spec(args[0], l))
      elsif h.name == "rpow" && args.size == 2
        l = @session.theorem("rpow.pos")
        if l != nil
          out.push(@k.spec(args[1], @k.spec(args[0], l)))
      elsif h.name == "complex.norm_sq" && args.size == 1
        l = @session.theorem("complex.norm_sq_nonneg")
        if l != nil
          out.push(@k.spec(args[0], l))
      elsif h.name == "complex.abs" && args.size == 1
        l = @session.theorem("complex.abs_nonneg")
        if l != nil
          out.push(@k.spec(args[0], l))
      elsif h.op == OP_POW && args.size == 2 && args[1].tag == :lit
        n = args[1].val
        l = @session.lemma_at("sq_nonneg", ty)
        if l != nil && n.is_a?(Integer) && n >= 2 && n % 2 == 0
          base = args[0]
          if n > 2
            base = mk_apps(@k.mk_const("^", ty_funs([ty, TY_NAT_SINGLETON], ty)), [args[0], mk_lit(n / 2, TY_NAT_SINGLETON)])
          out.push(@k.spec(base, l))
    rescue e
      0
    0

  # Direct 2-premise Farkas helper: proves `0 ≤ dt` (or `0 < dt` when want_strict) from `t : a ≤ b` / `a < b`.
  -> prove_diff_sign(t, dt, zero, le_c, lt_c, not_le, not_lt, want_strict)
    goal_tm = mk_app_raw(mk_app_raw(want_strict ? lt_c : le_c, zero), dt)
    lem = want_strict ? not_lt : not_le
    if lem != nil
      neg_g = @k.neg_tm(goal_tm)
      flipped = @k.mp(@k.spec(dt, @k.spec(zero, lem)), @k.assume(neg_g))
      bot = @k.farkas([flipped, t], [Q_ONE, Q_ONE])
      return classical_by_contra(goal_tm, bot)
    arith_prove_core(Goal.new([], [], goal_tm), [t])

  # nlinarith: for each hypothesis a ≤ b (a < b) the fact 0 ≤ b - a (0 < b - a), then every pairwise product of those
  # differences, proved with mul_nonneg / mul_pos. Linear arithmetic then treats the expanded monomials as atoms.
  -> nl_products(ts, ty, include_cubic = false)
    zero = ty == TY_INT_SINGLETON ? mk_lit(0, ty) : mk_lit(Q_ZERO, ty)
    minus = @k.mk_const("-", ty_funs([ty, ty], ty))
    le = @k.mk_const("≤", ty_funs([ty, ty], TY_BOOL_SINGLETON))
    lt = @k.mk_const("<", ty_funs([ty, ty], TY_BOOL_SINGLETON))
    mn = @session.lemma_at("mul_nonneg", ty)
    mp = @session.lemma_at("mul_pos", ty)
    if mn == nil || mp == nil
      return []
    not_le = @session.lemma_at("not_le", ty)
    not_lt = @session.lemma_at("not_lt", ty)
    terms = []
    nns = []
    poss = []
    saved = @nl_mode
    @nl_mode = false
    ts.each -> (t)
      if terms.size >= NL_FACTOR_LIMIT
        break
      cmp = t.concl
      op = binop_opcode(cmp)
      if op != OP_LE && op != OP_LT
        next
      begin
        strict = op == OP_LT
        if tm_eq(cmp.a.b, zero)
          dt = cmp.b
          nn = strict ? prove_diff_sign(t, dt, zero, le, lt, not_le, not_lt, false) : t
          ps = strict ? t : nil
        else
          dt = mk_app_raw(mk_app_raw(minus, cmp.b), cmp.a.b)
          nn = prove_diff_sign(t, dt, zero, le, lt, not_le, not_lt, false)
          ps = strict ? prove_diff_sign(t, dt, zero, le, lt, not_le, not_lt, true) : nil
        terms.push(dt)
        nns.push(nn)
        poss.push(ps)
      rescue e
        0
    @nl_mode = saved

    # Keep all pairs first. Each row starts with (i,i) and includes
    # every j >= i, even when j itself is ineligible for triples.
    out = []
    if include_cubic
      eligible = u32[0]
      starts = u32[0]
    i = 0
    while i < terms.size
      if include_cubic && eligible.size < 8 && nl_affine_degree(terms[i]) <= 1
        eligible.push(i)
        starts.push(out.size)
      positive = poss[i] == nil ? nil : @k.spec(terms[i], mp)
      nonnegative = nil
      j = i
      while j < terms.size
        if positive != nil && poss[j] != nil
          out.push(@k.mp(@k.mp(@k.spec(terms[j], positive), poss[i]), poss[j]))
        else
          if nonnegative == nil
            nonnegative = @k.spec(terms[i], mn)
          out.push(@k.mp(@k.mp(@k.spec(terms[j], nonnegative), nns[i]), nns[j]))
        j += 1
      i += 1
    if include_cubic
      nl_append_triples(out, eligible, starts, terms, nns, poss, mn, mp)
    out

  # At most eight affine factors (120 triples). Two positive factors
  # still need a non-strict proof if the third factor can be zero.
  -> nl_append_triples(out, eligible, starts, terms, nns, poss, mn, mp)
    i = 0
    while i < eligible.size
      a = eligible[i]
      j = i
      while j < eligible.size
        b = eligible[j]
        pair = out[starts[i] + (b - a)]
        product = pair.concl.b
        strict = poss[a] != nil && poss[b] != nil
        positive = strict ? @k.spec(product, mp) : nil
        weak = pair
        nonnegative = nil
        k = j
        while k < eligible.size
          c = eligible[k]
          if strict && poss[c] != nil
            out.push(@k.mp(@k.mp(@k.spec(terms[c], positive), pair), poss[c]))
          else
            if nonnegative == nil
              if strict
                weak = @k.mp(@k.mp(@k.spec(terms[b], @k.spec(terms[a], mn)), nns[a]), nns[b])
              nonnegative = @k.spec(product, mn)
            out.push(@k.mp(@k.mp(@k.spec(terms[c], nonnegative), weak), nns[c]))
          k += 1
        j += 1
      i += 1

  # Ring normalization gives x^2 and x*x the same row. Specialize the
  # checked order lemma when it has exactly the expected shape. The
  # original split also proves the lemma itself while bootstrapping order.
  -> nl_square_rule(ty, zero)
    rule = auto_loaded_rule("sq_nonneg." + ty.name)
    if rule == nil || rule.tags != ["oracle:arith"]
      return nil
    binder = dest_unop_op(rule.concl, OP_ALL)
    if binder == nil || binder.tag != :lam || !ty_eq(binder.ty, ty)
      return nil
    body = binder.b
    if binop_opcode(body) != OP_LE || !tm_eq(body.a.b, zero)
      return nil
    power = body.b
    if binop_opcode(power) != OP_POW || !tm_eq(power.a.b, mk_bnd(0, ty)) || !tm_eq(power.b, mk_nat(2))
      return nil
    rule

  -> nl_square_facts(ts, ty, cross = false)
    bases = []
    seen = {}
    if cross
      nl_cross_square_bases(ts, ty, bases, seen)
    else
      ts.each -> (th)
        nl_square_bases(th.concl, ty, bases, seen)
    if bases.empty?()
      return []
    zero = ty == TY_INT_SINGLETON ? mk_lit(0, ty) : mk_lit(Q_ZERO, ty)
    rule = nl_square_lemma(ty, zero)
    bases.map -> (base) @k.spec(base, rule)

  # During bootstrap only core is available. Split on one fresh variable
  # and generalize, so every proposed square shares the same checked proof.
  -> nl_square_lemma(ty, zero)
    rule = nl_square_rule(ty, zero)
    if rule != nil
      return rule
    le = @k.mk_const("≤", ty_funs([ty, ty], TY_BOOL_SINGLETON))
    mul = @k.mk_const("*", ty_funs([ty, ty], ty))
    base = mk_var("square", ty)
    sign = mk_apps(le, [zero, base])
    square = mk_apps(le, [zero, mk_apps(mul, [base, base])])
    saved = @nl_mode
    @nl_mode = true
    begin
      yes = arith_prove_core(Goal.new([], [["square_sign", sign]], square), [], false)
      no = arith_prove_core(Goal.new([], [["square_sign", @k.neg_tm(sign)]], square), [], false)
      @k.gen(base, @k.disj_cases(@k.excluded_middle(sign), yes, no))
    ensure
      @nl_mode = saved

  # A quadratic's x*y or linear x term suggests checked completed squares.
  # Treat linear terms as x*1; inspect normalized monomials, not notation.
  -> nl_cross_square_bases(ts, ty, bases, seen)
    ctx = RingCtx.new("rat")
    pairs = []
    diagonals = []
    ts.each -> (th)
      cmp = dest_cmp_rel(th.concl)
      poly = poly_add(ring_norm(cmp[2], ty.name, ctx), poly_scale(ring_norm(cmp[1], ty.name, ctx), Q_NEG_ONE))
      poly.each -> (mid, coefficient)
        factors = ctx.monos[mid]
        pair = nil
        # A coefficient can hide the syntactic square: c*x*x is still x².
        if factors.size == 2 && factors[1] == 2 && diagonals.size < 12 && !diagonals.include?(factors[0])
          diagonals.push(factors[0])
        if factors.size == 4 && factors[1] == 1 && factors[3] == 1
          diagonal = poly[ctx.intern_mono([factors[0], 2])]
          pair = [factors[0], factors[2], diagonal, coefficient]
        elsif factors.size == 2 && factors[1] == 1
          diagonal = poly[ctx.intern_mono([factors[0], 2])]
          if diagonal != nil
            pair = [factors[0], 0, diagonal, coefficient]
        if pair != nil && pairs.size < 6 && !pairs.include?(pair)
          pairs.push(pair)
    atoms = {}
    atoms[0] = ty == TY_INT_SINGLETON ? mk_lit(1, ty) : mk_lit(Q_ONE, ty)
    ctx.atoms.each -> (_hash, bucket)
      bucket.each -> (entry) atoms[entry[1]] = entry[0]
    diagonals.each -> (id)
      base = atoms[id]
      if tm_closed_bound?(base) && tm_set_add?(seen, base)
        bases.push(base)
    minus = @k.mk_const("-", ty_funs([ty, ty], ty))
    plus = @k.mk_const("+", ty_funs([ty, ty], ty))
    mul = @k.mk_const("*", ty_funs([ty, ty], ty))
    pairs.each -> (pair)
      a = atoms[pair[0]]
      b = atoms[pair[1]]
      [minus, plus].each -> (operator)
        base = mk_apps(operator, [a, b])
        if tm_closed_bound?(base) && tm_set_add?(seen, base)
          bases.push(base)
      # For A*x^2+B*x*y, complete the square with (2*A*x+B*y)^2.
      # Clear rational denominators so the same construction works over ℤ.
      if pair[2] != nil
        diagonal = pair[2]
        cross = pair[3]
        left = 2 * diagonal[0] * cross[1]
        right = cross[0] * diagonal[1]
        lc = ty == TY_INT_SINGLETON ? mk_lit(left, ty) : mk_lit([left, 1], ty)
        rc = ty == TY_INT_SINGLETON ? mk_lit(right, ty) : mk_lit([right, 1], ty)
        base = mk_apps(plus, [mk_apps(mul, [lc, a]), mk_apps(mul, [rc, b])])
        if tm_closed_bound?(base) && tm_set_add?(seen, base)
          bases.push(base)
    0

  -> nl_square_bases(t, ty, bases, seen)
    if bases.size >= 12 || t.tag != :app
      return 0
    product = dest_binop(t, "*")
    power = dest_binop(t, "^")
    base = nil
    if product != nil && tm_eq(product[0], product[1])
      base = product[0]
    elsif power != nil && power[1].tag == :lit && power[1].val == 2
      base = power[0]
    if base != nil && base.tag != :lit && ty_eq(type_of(base), ty) && tm_closed_bound?(base) && tm_set_add?(seen, base)
      bases.push(base)
    nl_square_bases(t.a, ty, bases, seen)
    nl_square_bases(t.b, ty, bases, seen)
    0

  # Substitute equal local variables using checked congruence before the
  # cubic search: x = y must identify x*p*q and y*p*q as well as x and y.
  -> nl_unify_variables(ts)
    out = ts
    count = 0
    ts.each -> (equation)
      eq = dest_binop(equation.concl, "=")
      if count < 8 && eq != nil && eq[0].tag == :var && eq[1].tag == :var && !tm_eq(eq[0], eq[1])
        changed = []
        out.each -> (th)
          conv = replace_conv_opt(th.concl, eq[0], equation)
          changed.push(conv == nil ? th : @k.eq_mp(conv, th))
        out = changed
        count += 1
    out

  # Conservative syntactic degree; opaque function applications are atoms.
  -> nl_affine_degree(t)
    if t.tag == :lit
      return 0
    if t.tag == :app && t.a.tag == :const && t.a.op == OP_NEG
      return nl_affine_degree(t.b)
    d = dest_binop(t, "/")
    if d != nil && d[1].tag == :lit
      return nl_affine_degree(d[0])
    d = dest_binop(t, "+")
    if d == nil
      d = dest_binop(t, "-")
    if d != nil
      a = nl_affine_degree(d[0])
      b = nl_affine_degree(d[1])
      return a > b ? a : b
    d = dest_binop(t, "*")
    if d != nil
      return nl_affine_degree(d[0]) + nl_affine_degree(d[1])
    d = dest_binop(t, "^")
    if d != nil
      return 2
    return 1

  # nlinarith over ℕ: for hypotheses a ≤ b, c ≤ d the product fact a*d + b*c ≤ a*c + b*d (nl_cross.nat), i.e.
  # (b - a)(d - c) ≥ 0 without truncated subtraction
  -> nl_products_nat(ts)
    lem = @session.theorem("nl_cross.nat")
    if lem == nil
      return []
    les = []
    ts.each -> (t)
      if les.size >= NL_NAT_FACTOR_LIMIT
        break
      if binop_opcode(t.concl) == OP_LE
        les.push(t)
    out = []
    i = 0
    while i < les.size
      p = les[i].concl
      first = @k.spec(p.b, @k.spec(p.a.b, lem))
      j = i
      while j < les.size
        q = les[j].concl
        inst = @k.spec(q.b, @k.spec(q.a.b, first))
        out.push(@k.mp(@k.mp(inst, les[i]), les[j]))
        j += 1
      i += 1
    out

  -> first_side(th)
    cmp_rel?(th.concl) ? th.concl.a.b : nil

  # Turns hypothesis theorems into comparison theorems (a < b, a ≤ b, a = b).
  -> normalize_comparisons(th, out, include_ne = false)
    p = th.concl
    if comparison?(p) || (include_ne && numeric_disequality?(p))
      out.push(th)
      return
    if binop_opcode(p) == OP_AND
      normalize_comparisons(@k.conj1(th), out, include_ne)
      normalize_comparisons(@k.conj2(th), out, include_ne)
      return
    np = dest_unop(p, "¬")
    if np != nil
      d = dest_binop(np, "≤")
      if d != nil && numeric_type?(type_of(d[0]))
        l = @session.lemma_at("not_le", type_of(d[0]))
        if l != nil
          out.push(@k.mp(@k.spec(d[1], @k.spec(d[0], l)), th))
        return
      d = dest_binop(np, "<")
      if d != nil && numeric_type?(type_of(d[0]))
        l = @session.lemma_at("not_lt", type_of(d[0]))
        if l != nil
          out.push(@k.mp(@k.spec(d[1], @k.spec(d[0], l)), th))
        return
    0

  -> nat_nonneg(ts)
    l = @session.lemma_at("zero_le", ty_nat)
    if l == nil
      return []
    seen = {}
    out = []
    ts.each -> (t)
      collect_nat_atoms(t.concl, seen, out, l)
    out

  -> cast_nat_nonneg(ts, ty)
    l = @session.lemma_at("cast_nonneg", ty)
    if l == nil || l.tags.size > 0
      return []
    seen = {}
    out = []
    ts.each -> (t)
      if out.size < 24
        collect_cast_nat_ring(t.concl, seen, out, l)
    out

  -> collect_cast_nat_ring(p, seen, out, l)
    if out.size >= 24 || p.tag != :app
      return 0
    ta = p.a
    if ta.tag == :app && ta.a.tag == :const
      op = ta.a.op
      if op == OP_LT || op == OP_LE || op == OP_EQ || op == OP_ADD || op == OP_SUB || op == OP_MUL || op == OP_DIV || op == OP_POW
        collect_cast_nat_ring(ta.b, seen, out, l)
        collect_cast_nat_ring(p.b, seen, out, l)
    elsif ta.tag == :const
      uop = ta.op
      if uop == OP_NEG || uop == OP_REAL_OF_RAT || uop == OP_RAT_OF_INT
        collect_cast_nat_ring(p.b, seen, out, l)
      elsif uop == OP_INT_OF_NAT
        collect_nat_atoms_under_cast(p.b, seen, out, l)
    0

  -> collect_nat_atoms_under_cast(u, seen, out, l)
    if out.size >= 24 || u.tag == :lit || !ty_eq(type_of(u), ty_nat)
      return 0
    if u.tag == :app
      ta = u.a
      if ta.tag == :app && ta.a.tag == :const
        op = ta.a.op
        if op == OP_ADD
          collect_nat_atoms_under_cast(ta.b, seen, out, l)
          collect_nat_atoms_under_cast(u.b, seen, out, l)
          return 0
        if op == OP_MUL
          collect_nat_atoms_under_cast(ta.b, seen, out, l)
          collect_nat_atoms_under_cast(u.b, seen, out, l)
          if out.size < 24 && ta.b.tag != :lit && u.b.tag != :lit
            add_nat_atom(u, seen, out, l)
          return 0
        if op == OP_POW && u.b.tag == :lit
          collect_nat_atoms_under_cast(ta.b, seen, out, l)
          if out.size < 24 && u.b.val >= 2
            add_nat_atom(u, seen, out, l)
          return 0
      elsif ta.tag == :const && ta.op == OP_SUCC
        collect_nat_atoms_under_cast(u.b, seen, out, l)
        return 0
    add_nat_atom(u, seen, out, l)
    0

  -> collect_nat_atoms(p, seen, out, l)
    case p.tag
    when :app
      op = binop_opcode(p)
      if op == OP_ADD || op == OP_MUL || op == OP_LT || op == OP_LE || op == OP_EQ
        collect_nat_atoms(p.a.b, seen, out, l)
        collect_nat_atoms(p.b, seen, out, l)
        # A product of naturals is a natural too. Linarith sees one monomial.
        if op == OP_MUL && ty_eq(type_of(p), ty_nat) && p.a.b.tag != :lit && p.b.tag != :lit
          add_nat_atom(p, seen, out, l)
        return
      if op == OP_POW
        collect_nat_atoms(p.a.b, seen, out, l)
        # (x + y + c)^n expands into monomials x^j and x*y: each is a natural, so ≥ 0
        if ty_eq(type_of(p), ty_nat) && p.b.tag == :lit && p.b.val >= 2 && p.a.b.tag == :app
          atoms = []
          nat_base_atoms(p.a.b, atoms)
          pw = @k.mk_const("^", ty_funs([ty_nat, ty_nat], ty_nat))
          ml = @k.mk_const("*", ty_funs([ty_nat, ty_nat], ty_nat))
          top = p.b.val
          if top > 8
            top = 8
          ai = 0
          while ai < atoms.size && ai < 4
            j = 2
            while j <= top
              add_nat_atom(mk_apps(pw, [atoms[ai], mk_lit(j, ty_nat)]), seen, out, l)
              j += 1
            bj = ai + 1
            while bj < atoms.size && bj < 4
              add_nat_atom(mk_apps(ml, [atoms[ai], atoms[bj]]), seen, out, l)
              bj += 1
            ai += 1
      if ty_eq(type_of(p), ty_nat)
        add_nat_atom(p, seen, out, l)
    when :var
      if ty_eq(p.ty, ty_nat)
        add_nat_atom(p, seen, out, l)
    when :const
      if ty_eq(p.ty, ty_nat)
        add_nat_atom(p, seen, out, l)
    0

  # the non-arithmetic ℕ subterms (variables, applications) of a sum or product
  -> nat_base_atoms(t, acc)
    op = binop_opcode(t)
    if op == OP_ADD || op == OP_MUL
      nat_base_atoms(t.a.b, acc)
      nat_base_atoms(t.b, acc)
      return 0
    if t.tag == :lit
      return 0
    if ty_eq(type_of(t), ty_nat)
      dup = false
      acc.each -> (x)
        if tm_eq(x, t)
          dup = true
      if !dup
        acc.push(t)
    0

  -> add_nat_atom(t, seen, out, l)
    if tm_set_add?(seen, t)
      out.push(@k.spec(t, l))

  # integers: a < b  ~>  a + 1 ≤ b
  -> integer_strengthen(ts, ty)
    l = @session.lemma_at("lt_iff_add_one_le", ty)
    if l == nil
      return ts
    out = []
    ts.each -> (t)
      if binop_opcode(t.concl) == OP_LT
        inst = @k.spec(t.concl.b, @k.spec(t.concl.a.b, l))
        out.push(@k.eq_mp(inst, t))
      else
        out.push(t)
    out

  -> tac_sat(g)
    c = g.goal.concl
    u = dest_unop(c, "cnf_unsat")
    if u == nil
      return tac_sat_prop(g)
    ev = @k.compute(u)
    f = dest_binop(ev.concl, "=")[1]
    clauses = cnf_literal_value(f)
    if clauses == nil
      fail("sat: the CNF did not evaluate to a literal list")
    lrat = sat_solve_lrat(@session, clauses)
    th = @k.sat_unsat(f, lrat)
    unsat_c = spine_head(c)
    back = @d.ap_term(unsat_c, ev)
    close(g, @k.eq_mp(@k.sym(back), th))

  # Saturate the local context with kernel-checked consequences. Caps on facts
  # and candidate terms keep quantified instantiation predictable.
  -> auto_add_fact(facts, th)
    if facts.size >= 128
      return false
    c = th.concl
    i = 0
    while i < facts.size
      if tm_eq(facts[i].concl, c)
        return false
      i += 1
    facts.push(th)
    true

  -> auto_collect_terms(t, terms)
    if terms.size >= 64
      return
    if tm_closed_bound?(t)
      i = 0
      while i < terms.size && !tm_eq(terms[i], t)
        i += 1
      if i == terms.size
        terms.push(t)
    if t.tag == :app
      auto_collect_terms(t.b, terms)
      auto_collect_terms(t.a, terms)
    elsif t.tag == :lam
      auto_collect_terms(t.b, terms)

  # false is a known empty graph. nil means the caller has no index yet.
  -> auto_equality_graph(facts)
    graph = false
    facts.each -> (th)
      eq = @k.dest_eq(th.concl)
      if eq != nil
        if !graph
          graph = CongruenceClosure.new(@k)
        graph.add(eq[0], eq[1], th)
    graph

  -> auto_equal(left, right, facts, depth, graph = nil)
    if tm_eq(left, right)
      return @k.refl(left)
    if depth <= 0 || !ty_eq(type_of(left), type_of(right))
      return nil
    if graph == nil
      graph = auto_equality_graph(facts)
    graph ? graph.prove(left, right, depth) : nil

  # Arithmetic equalities between existing arguments can be lifted through
  # applications. No new terms or backwards rules are searched here.
  -> auto_argument_equal(left, right, facts, depth, budget)
    known = auto_equal(left, right, facts, depth)
    if known != nil
      return known
    if depth <= 0 || !ty_eq(type_of(left), type_of(right))
      return nil
    if left.tag == :app && right.tag == :app && tm_eq(spine_head(left), spine_head(right))
      head = auto_argument_equal(left.a, right.a, facts, depth - 1, budget)
      if head != nil
        arg = auto_argument_equal(left.b, right.b, facts, depth - 1, budget)
        if arg != nil
          return @k.mk_comb(head, arg)
    if numeric_type?(type_of(left)) && budget[0] > 0
      nodes = [64]
      a = auto_quadratic_degree(left, nodes)
      b = auto_quadratic_degree(right, nodes)
      if nodes[0] >= 0 && a >= 0 && a <= 1 && b >= 0 && b <= 1
        budget[0] -= 1
        comparisons = []
        facts.each -> (th) normalize_comparisons(th, comparisons)
        begin
          prover = Prover.new(@session)
          return prover.linarith_proof(Goal.new([], [], @k.eq_tm(left, right)), comparisons)
        rescue e
          0
    nil

  # Derive one new consequence using an equality to match a premise. Processing
  # the new fact before searching again also handles chained implications.
  -> auto_equal_mp(facts)
    if facts.size >= 128
      return false
    graph = auto_equality_graph(facts)
    if !graph
      return false
    heads = facts.map(-> (th) graph.fixed_head(th.concl))
    facts.each -> (rule)
      imp = dest_binop(rule.concl, "⇒")
      guard = imp == nil ? dest_unop(rule.concl, "¬") : imp[0]
      if guard != nil && (imp == nil || !facts.any?(-> (th) tm_eq(th.concl, imp[1])))
        head = graph.fixed_head(guard)
        j = 0
        while j < facts.size
          premise = facts[j]
          if (head == nil || heads[j] == nil || head == heads[j]) && !tm_eq(premise.concl, guard)
            eq = auto_equal(premise.concl, guard, facts, 16, graph)
            if eq != nil
              matched = @k.eq_mp(eq, premise)
              result = imp == nil ? @k.not_elim(rule, matched) : @k.mp(rule, matched)
              if auto_add_fact(facts, result)
                return true
          j += 1
    false

  -> auto_fresh(goal, facts, terms, ty)
    avoid = goal.all_terms + terms
    facts.each -> (fact)
      avoid.push(fact.concl)
      fact.hyps.each -> (hyp)
        avoid.push(hyp)
    mk_var(fresh_name("w", avoid), ty)

  # Trigger unary rules on established predicates before the Cartesian
  # expansion of rules and witnesses can fill the fact table.
  -> auto_predicate_chain(target, facts)
    if target.tag != :app || target.a.tag != :var
      return nil
    rules = {}
    queue = []
    facts.each -> (th)
      p = th.concl
      if p.tag == :app && p.a.tag == :var
        queue.push(th)
      quant = dest_unop(p, "∀")
      if quant == nil || quant.tag != :lam
        next
      imp = dest_binop(quant.b, "⇒")
      if imp == nil || imp[0].tag != :app || imp[0].a.tag != :var || imp[0].b.tag != :bnd || imp[0].b.idx != 0
        next
      key = imp[0].a.vkey
      if rules[key] == nil
        rules[key] = []
      rules[key].push(th)
    if rules.empty?() || queue.empty?()
      return nil
    graph = auto_equality_graph(facts)
    i = 0
    while i < queue.size && i < 32
      th = queue[i]
      i += 1
      p = th.concl
      if p.tag != :app || p.a.tag != :var
        next
      if tm_eq(p.a, target.a)
        eq = auto_equal(p, target, facts, 16, graph)
        if eq != nil
          return @k.eq_mp(eq, th)
      candidates = rules[p.a.vkey]
      if candidates != nil
        candidates.each -> (rule)
          if queue.size < 32
            auto_add_fact(queue, @k.mp(@k.spec(p.b, rule), th))
    nil

  # Forward chaining cannot start when every fact needs a predicate
  # application first. A bound predicate could be instantiated with True,
  # so only accept fixed, uninterpreted heads. This skips just the local
  # forward pass. A later hint or library theorem can still supply a seed.
  -> auto_predicate_atom?(t)
    if t.tag != :app
      return false
    head = spine_head(t)
    head.tag == :var || (head.tag == :const && head.op == OP_NONE && @k.defs[head.name] == nil)

  -> auto_needs_seed?(t)
    while dest_unop_op(t, OP_ALL) != nil && t.b.tag == :lam
      t = t.b.b
    binop_opcode(t) == OP_IMP && auto_predicate_atom?(t.a.b)

  -> auto_forward(goal, hints = [])
    if !goal.hyps.empty?() && auto_predicate_atom?(goal.concl) &&
        goal.hyps.all?(-> (h) auto_needs_seed?(h[1])) && hints.all?(-> (th) auto_needs_seed?(th.concl))
      return nil
    facts = []
    terms = []
    goal.fixes.each -> (f)
      auto_collect_terms(f[1], terms)
    auto_collect_terms(goal.concl, terms)
    goal.hyps.each -> (h)
      auto_add_fact(facts, @k.assume(h[1]))
      auto_collect_terms(h[1], terms)
    hints.each -> (hint) auto_add_fact(facts, hint)
    proof = auto_predicate_chain(goal.concl, facts)
    if proof != nil
      return proof
    proof = auto_search_root(goal, facts + [], terms)
    if proof != nil
      return proof
    proof = auto_classical(goal, facts, terms, [], 3, [12], false)
    if proof != nil
      return proof
    auto_predicate_ring(goal.concl, facts)

  # Transport a known predicate across checked polynomial identities in its
  # numeric arguments. Other arguments, including functions and sets, must agree.
  -> auto_predicate_ring(target, facts)
    if target.tag != :app || facts.empty?()
      return nil
    spine = strip_app(target)
    head = spine[0]
    if head.tag != :var && !(head.tag == :const && head.op == OP_NONE)
      return nil
    args = spine[1]
    nodes = [96]
    attempts = 4
    facts.each -> (fact)
      if attempts <= 0
        return nil
      candidate = strip_app(fact.concl)
      src = candidate[1]
      if !tm_eq(head, candidate[0]) || args.size != src.size
        next
      if !(0...args.size).all?(-> (i) tm_eq(src[i], args[i]) || numeric_type?(type_of(args[i])))
        next
      attempts -= 1
      begin
        eq = @k.refl(head)
        i = 0
        while i < args.size
          a = src[i]
          b = args[i]
          if tm_eq(a, b)
            eq = @d.ap_thm(eq, a)
          else
            recurrence_ring_cost(a, type_of(a).name, nodes)
            recurrence_ring_cost(b, type_of(b).name, nodes)
            eq = @k.mk_comb(eq, @k.ring_eq(a, b))
          i += 1
        return @k.eq_mp(eq, fact)
      rescue e
        0
    nil

  -> omega_proof(goal, hints)
    saved = @omega_mode
    @omega_mode = true
    begin
      linarith_proof(goal, hints)
    ensure
      @omega_mode = saved

  -> auto_arithmetic_proof(goal, facts, budget)
    if budget[0] <= 0 || (!comparison?(goal.concl) && !numeric_disequality?(goal.concl) && !is_const?(goal.concl, "⊥"))
      return nil
    comparisons = []
    facts.each -> (th)
      normalize_comparisons(th, comparisons, true)
    if comparisons.size == 0
      return nil
    budget[0] -= 1
    # The theorem objects retain the assumptions used by both attempts.
    prover = Prover.new(@session)
    target = Goal.new(goal.fixes, [], goal.concl)
    begin
      return prover.linarith_proof(target, comparisons)
    rescue e
      if comparisons.any?(-> (th) numeric_disequality?(th.concl))
        return prover.cast_arithmetic_proof(target, comparisons)
      nil

  -> auto_has_arithmetic(t)
    if comparison?(t)
      return true
    if t.tag == :app
      return auto_has_arithmetic(t.a) || auto_has_arithmetic(t.b)
    if t.tag == :lam
      return auto_has_arithmetic(t.b)
    false

  # Arithmetic treats applications as atoms. Connect existing numeric atoms
  # whose arguments are equal, using ordinary checked congruence.
  -> auto_arithmetic_congruence(terms, facts, budget)
    if budget.size == 1
      budget.push(32)
      budget.push(8)
    added = 0
    i = 0
    while i < terms.size && budget[1] > 0 && budget[2] > 0
      left = terms[i]
      if left.tag == :app && numeric_type?(type_of(left))
        head = spine_head(left)
        j = i + 1
        while j < terms.size && budget[1] > 0 && budget[2] > 0
          right = terms[j]
          if right.tag == :app && ty_eq(type_of(left), type_of(right)) && tm_eq(head, spine_head(right))
            budget[1] -= 1
            eq = auto_argument_equal(left, right, facts, 16, budget)
            if eq != nil && auto_add_fact(facts, eq)
              added += 1
              budget[2] -= 1
          j += 1
      i += 1
    added > 0

  -> auto_arithmetic_forward(goal, hints = [], nonlinear = nil, squares = false)
    facts = []
    terms = []
    useful = false
    goal.hyps.each -> (h)
      known = @k.assume(h[1])
      auto_add_fact(facts, known)
      bounds = auto_abs_bounds(known)
      if bounds != nil
        auto_add_fact(facts, bounds)
        useful = true
      if auto_minmax_facts(h[1], facts)
        useful = true
      if comparison?(h[1]) || @k.dest_eq(h[1]) != nil || dest_unop(h[1], "∀") != nil || dest_binop(h[1], "⇒") != nil || dest_binop(h[1], "∨") != nil || dest_binop(h[1], "∧") != nil
        useful = true
    useful = useful || hints.size > 0
    if auto_minmax_facts(goal.concl, facts)
      useful = true
    if !(goal.all_terms + hints.map -> (hint) hint.concl).any?(->(term) auto_has_arithmetic(term))
      return nonlinear == nil ? nil : auto_nonlinear_premise(goal, nonlinear)
    auto_collect_terms(goal.concl, terms)
    goal.fixes.each -> (f)
      auto_collect_terms(f[1], terms)
    goal.hyps.each -> (h)
      auto_collect_terms(h[1], terms)
    hints.each -> (hint) auto_collect_terms(hint.concl, terms)
    if !useful
      return nonlinear == nil ? nil : auto_nonlinear_premise(goal, nonlinear)
    instances = auto_hint_instances(goal, hints, terms, false, squares)
    if instances.size > 0
      selected = []
      (facts + hints).each -> (known)
        if !hints.any?(-> (hint) dest_unop(hint.concl, "∀") != nil && tm_eq(hint.concl, known.concl))
          auto_add_fact(selected, known)
      instances.each -> (hint) auto_add_fact(selected, hint)
      proof = auto_search_root(goal, selected, terms, true)
      if proof != nil
        return proof
      if nonlinear != nil && squares
        proof = auto_square_arithmetic(goal, nonlinear, selected)
        if proof != nil
          return proof
    # Preserve the general search when matching existing operands is insufficient.
    hints.each -> (hint) auto_add_fact(facts, hint)
    proof = auto_search_root(goal, facts, terms, true)
    if proof != nil || nonlinear == nil
      return proof
    if squares
      return auto_square_arithmetic(goal, nonlinear, facts)
    # The hint fallback follows the ordinary local-context attempt.
    if hints.size == 0
      proof = auto_nonlinear_premise(goal, nonlinear)
      if proof != nil
        return proof
    # Only root saturation facts survive here. Branch-local assumptions stayed
    # in copied fact arrays and cannot enter a later arithmetic certificate.
    auto_nonlinear_premise(goal, nonlinear, facts)

  # Prioritize quantified hints whose arithmetic operands already occur here.
  # Match whole applications to infer correlated arguments, retaining guards.
  -> auto_hint_instances(goal, hints, terms, left_only = false, match_guards = false)
    out = []
    budget = 32
    joined_out = []
    join_budget = 16
    hints.each -> (hint)
      if dest_unop(hint.concl, "∀") != nil && out.size < 8 && budget > 0
        fixed = []
        hint.hyps.each -> (h) tm_tyvars_into(h, fixed)
        tm_frees(hint.concl).each -> (v) tm_tyvars_into(v, fixed)
        used_types = {}
        (goal.all_terms + [hint.concl]).each -> (t)
          tm_tyvars(t).each -> (name) used_types[name] = true
        ren = {}
        tvs = {}
        tm_tyvars(hint.concl).each -> (name)
          if !fixed.include?(name)
            fresh = fresh_name_from_set("§hint_" + name, used_types)
            ren[name] = ty_var(fresh)
            tvs[fresh] = true
        th = @k.inst_type(hint, ren)
        names = {}
        (goal.all_terms + [th.concl] + th.hyps).each -> (t) tm_free_names_into(t, names)
        vars = []
        pvars = {}
        quant = dest_unop(th.concl, "∀")
        while quant != nil && quant.tag == :lam && vars.size < 8
          v = mk_var(fresh_name_from_set("?hint", names), quant.ty)
          vars.push(v)
          pvars[v.vkey] = true
          th = @k.spec(v, th)
          quant = dest_unop(th.concl, "∀")
        conclusion = th.concl
        guards = []
        implication = dest_binop(conclusion, "⇒")
        while implication != nil
          guards.push(implication[0])
          conclusion = implication[1]
          implication = dest_binop(conclusion, "⇒")
        patterns = []
        if !left_only && numeric_disequality?(conclusion)
          conclusion = conclusion.b
        if quant == nil && comparison?(conclusion)
          equality = @k.dest_eq(conclusion)
          if left_only
            if equality != nil && vars.all?(-> (v) tm_free_in?(v, equality[0]))
              patterns.push(equality[0])
          else
            auto_collect_terms(conclusion, patterns)
        patterns.each -> (pattern)
          if pattern.tag == :app && numeric_type?(type_of(pattern))
            head = spine_head(pattern)
            terms.each -> (term)
              target_head = spine_head(term)
              if term.tag == :app && (!left_only || ty_eq(type_of(pattern), type_of(term))) && (head.tag == :var || (target_head.tag == :const && head.name == target_head.name)) && out.size < 8 && budget > 0
                budget -= 1
                mt = Matcher.new(pvars, tvs)
                if mt.m(pattern, term, 0)
                  if vars.all?(-> (v) mt.tm.has_key?(v.vkey))
                    instance = @k.inst(@k.inst_type(th, mt.ty), mt.pairs)
                    auto_add_fact(out, instance)
                  elsif !left_only && join_budget > 0
                    # Independent operands can determine different binders,
                    # as in 1/a ≤ 1/b. Join two matches within the same fuel.
                    endpoints = dest_cmp_rel(conclusion)
                    [endpoints[1], endpoints[2]].each -> (other)
                      if other.tag == :app && vars.any?(-> (v) !mt.tm.has_key?(v.vkey) && tm_free_in?(v, other))
                        other_head = spine_head(other)
                        terms.each -> (candidate)
                          candidate_head = spine_head(candidate)
                          if candidate.tag == :app && candidate_head.tag == :const && other_head.tag == :const && candidate_head.name == other_head.name && joined_out.size < 8 && join_budget > 0
                            join_budget -= 1
                            joined = mt.clone
                            if joined.m(other, candidate, 0) && vars.all?(-> (v) joined.tm.has_key?(v.vkey))
                              instance = @k.inst(@k.inst_type(th, joined.ty), joined.pairs)
                              auto_add_fact(joined_out, instance)
        # A known guard can determine correlated arguments even when the
        # bound's endpoint occurs only after arithmetic normalization.
        # Keep the implication intact: matching a guard does not prove it.
        if match_guards && !left_only && quant == nil
          guards.each -> (guard)
            if guard.tag == :app
              goal.hyps.each -> (hyp)
                if out.size < 8 && budget > 0
                  budget -= 1
                  if distinct_proposition_heads?(guard, hyp[1])
                    next
                  mt = Matcher.new(pvars, tvs)
                  if mt.m(guard, hyp[1], 0) && vars.all?(-> (v) mt.tm.has_key?(v.vkey))
                    auto_add_fact(out, @k.inst(@k.inst_type(th, mt.ty), mt.pairs))
    # Keep the original complete matches first; joined operands fill spare slots.
    joined_out.each -> (instance)
      if out.size < 8
        auto_add_fact(out, instance)
    out

  # Split only on existing atomic propositions, with a shared case budget.
  # Each branch is an ordinary kernel proof and excluded_middle supplies the split.
  -> auto_classical(goal, facts, terms, used, depth, budget, try_direct)
    if try_direct
      proof = auto_search(goal, facts + [], terms, [], 3, [24])
      if proof != nil
        return proof
    if depth <= 0 || budget[0] <= 0
      return nil
    i = 0
    while i < terms.size && budget[0] > 0
      atom = terms[i]
      if ty_eq(type_of(atom), ty_bool) && !is_const?(atom, "⊤") && !is_const?(atom, "⊥") && dest_unop(atom, "¬") == nil && dest_unop(atom, "∀") == nil && dest_unop(atom, "∃") == nil && dest_binop(atom, "∧") == nil && dest_binop(atom, "∨") == nil && dest_binop(atom, "⇒") == nil
        # Splitting a fact already known true or false repeats the same
        # quantified search in its live branch and adds no information.
        seen = facts.any? -> (th) tm_eq(th.concl, atom) || (dest_unop(th.concl, "¬") != nil && tm_eq(dest_unop(th.concl, "¬"), atom))
        used.each -> (old)
          if tm_eq(old, atom)
            seen = true
        if !seen
          budget[0] -= 1
          next_used = used + [atom]
          yes = auto_classical(goal, facts + [@k.assume(atom)], terms, next_used, depth - 1, budget, true)
          if yes != nil
            no = auto_classical(goal, facts + [@k.assume(@k.neg_tm(atom))], terms, next_used, depth - 1, budget, true)
            if no != nil
              return @k.disj_cases(@k.excluded_middle(atom), yes, no)
      i += 1
    nil

  -> auto_type_patterns(t, flexible, out)
    if out.size >= 16
      return 0
    if t.tag == :const
      if t.name != "∀" && t.name != "∃" && tm_tyvars(t).any?(-> (name) flexible.has_key?(name)) && !out.any?(-> (old) tm_eq(old, t))
        out.push(t)
    elsif t.tag == :app
      auto_type_patterns(t.a, flexible, out)
      auto_type_patterns(t.b, flexible, out)
    elsif t.tag == :lam
      auto_type_patterns(t.b, flexible, out)
    0

  # A first-order recurrence should specialize at indices of its sequence
  # already in scope, plus literal cases. Unrelated natural coefficients are
  # not useful indices. Other quantified facts retain the general search.
  -> auto_recurrence_witnesses(quant, terms)
    if !ty_eq(quant.ty, ty_nat)
      return nil
    index = mk_var(fresh_name("recurrence_index", [quant] + terms), ty_nat)
    body = tm_instantiate(quant.b, index, 0)
    equation = @k.dest_eq(body)
    if equation == nil || !numeric_type?(type_of(equation[0]))
      return nil
    [false, true].each -> (reverse)
      side = equation[reverse ? 1 : 0]
      other = equation[reverse ? 0 : 1]
      spine = strip_app(side)
      head = spine[0]
      args = spine[1]
      if head.tag == :var || (head.tag == :const && head.op == OP_NONE)
        position = -1
        valid = true
        current = []
        args.each_with_index -> (arg, i)
          successor = dest_unop(arg, "succ")
          addition = dest_binop(arg, "+")
          shifted = (successor != nil && tm_eq(successor, index)) || (addition != nil && tm_eq(addition[0], index) && addition[1].tag == :lit && addition[1].val == 1)
          if shifted && position == -1
            position = i
            current.push(index)
          else
            if tm_free_in?(index, arg)
              valid = false
            current.push(arg)
        if valid && position >= 0
          previous = mk_apps(head, current)
          parts = []
          auto_collect_terms(other, parts)
          if parts.any?(-> (term) tm_eq(term, previous))
            selected = []
            matched = false
            terms.each -> (term)
              if term.tag == :lit && ty_eq(type_of(term), ty_nat) && !selected.any?(-> (old) tm_eq(old, term))
                selected.push(term)
              target = strip_app(term)
              if target[1].size == args.size && tm_eq(target[0], head)
                same = true
                args.each_with_index -> (arg, i)
                  if i != position && !tm_eq(arg, target[1][i])
                    same = false
                if same
                  witness = target[1][position]
                  if ty_eq(type_of(witness), ty_nat)
                    matched = true
                    if !selected.any?(-> (old) tm_eq(old, witness))
                      selected.push(witness)
            if matched
              return selected
    nil

  # Infer reusable type parameters from typed symbols already in scope.
  # Hypotheses and supplied free terms fix their types, as in theorem application.
  -> auto_specialize_fact(th, quant, terms, facts)
    if facts.size >= 128
      return
    witnesses = auto_recurrence_witnesses(quant, terms)
    if witnesses == nil
      witnesses = terms
    witnesses.each -> (term)
      if facts.size < 128 && ty_eq(quant.ty, type_of(term))
        auto_add_fact(facts, @k.spec(term, th))
    fixed = []
    th.hyps.each -> (hyp) tm_tyvars_into(hyp, fixed)
    tm_frees(th.concl).each -> (term) tm_tyvars_into(term, fixed)
    flexible = {}
    tm_tyvars(th.concl).each -> (name)
      if !fixed.include?(name)
        flexible[name] = true
    if flexible.size == 0
      return 0
    patterns = []
    auto_type_patterns(th.concl, flexible, patterns)
    instances = []
    terms.each -> (term)
      if term.tag == :const
        patterns.each -> (pattern)
          if instances.size < 8 && pattern.name == term.name
            matcher = Matcher.new({}, flexible)
            if matcher.match_ty(pattern.ty, term.ty)
              instance = @k.inst_type(th, matcher.ty)
              if !tm_eq(instance.concl, th.concl) && !instances.any?(-> (old) tm_eq(old.concl, instance.concl))
                instances.push(instance)
    # A purely logical rule may have no matching typed symbol in the goal.
    if instances.size == 0
      terms.each -> (term)
        if instances.size < 8
          matcher = Matcher.new({}, flexible)
          if matcher.match_ty(quant.ty, type_of(term))
            instance = @k.inst_type(th, matcher.ty)
            if !tm_eq(instance.concl, th.concl) && !instances.any?(-> (old) tm_eq(old.concl, instance.concl))
              instances.push(instance)
    instances.each -> (instance)
      binder = dest_unop(instance.concl, "∀")
      terms.each -> (term)
        if ty_eq(binder.ty, type_of(term))
          auto_add_fact(facts, @k.spec(term, instance))
    0

  # Only already loaded, closed rules with the standard checked oracles may
  # enter implicit search. Named assumptions remain explicit hints.
  -> auto_loaded_rule(name)
    th = @session.theorems[name]
    if th == nil || th.hyps.size != 0 || tm_frees(th.concl).size != 0
      return nil
    th.tags.each -> (tag)
      if tag != "oracle:arith" && tag != "oracle:ring"
        return nil
    th

  -> auto_collect_abs(t, values)
    if t.tag != :app || values.size > 3
      return
    if t.a.op == OP_ABS && type_of(t.b).name == "real" && !values.any?(-> (x) tm_eq(x, t.b))
      values.push(t.b)
    auto_collect_abs(t.a, values)
    auto_collect_abs(t.b, values)

  # Linearize at most three distinct absolute values. Repeated occurrences
  # share a sign case. Both branches must prove exactly the same statement.
  -> auto_abs_cases(goal, hints)
    if @session.theorems["abs_cases.real"] == nil || goal.hyps.size + hints.size > 12 ||
        !auto_small_term?(goal.concl, [96]) || !cmp_rel?(goal.concl)
      return nil
    values = []
    auto_collect_abs(goal.concl, values)
    if values.empty?() || values.size > 3
      return nil
    cases = auto_loaded_rule("abs_cases.real")
    if cases == nil
      return nil
    begin
      splits = values.map -> (x) @k.spec(x, cases)
      auto_abs_branch(goal, hints, splits, 0)
    rescue open_case
      nil

  -> auto_abs_branch(goal, facts, splits, i)
    if i < splits.size
      split = splits[i]
      if binop_opcode(split.concl) != OP_OR
        fail("abs: expected a case split")
      arms = [split.concl.a.b, split.concl.b].map -> (p)
        branch = @k.assume(p)
        auto_abs_branch(goal, facts + [@k.conj1(branch), @k.conj2(branch)], splits, i+1)
      return @k.disj_cases(split, arms[0], arms[1])
    t = goal.concl
    if binop_opcode(t) == OP_EQ && type_of(t.b) == TY_BOOL_SINGLETON
      a = auto_abs_leaf(goal.with_concl(t.a.b), facts + auto_abs_premises(t.b))
      b = auto_abs_leaf(goal.with_concl(t.b), facts + auto_abs_premises(t.a.b))
      return @k.deduct_antisym(a, b)
    auto_abs_leaf(goal, facts)

  -> auto_abs_premises(t)
    th = @k.assume(t)
    binop_opcode(t) == OP_AND ? [@k.conj1(th), @k.conj2(th)] : [th]

  -> auto_abs_leaf(goal, facts)
    t = goal.concl
    if binop_opcode(t) == OP_AND
      return @k.conj(linarith_proof(goal.with_concl(t.a.b), facts), linarith_proof(goal.with_concl(t.b), facts))
    linarith_proof(goal, facts)

