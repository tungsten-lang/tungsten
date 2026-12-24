# Relate a recursive list predicate to quantification over members. Build
# the equivalence from the defining equations when proving the library
# itself, before any of the memberwise lemmas are available.
-> list_predicate_call?(t)
  if t.tag != :app || t.a.tag != :app || t.a.a.tag != :const || t.a.a.op != OP_NONE
    return false
  ty = t.a.a.ty
  ty.dom.fun? && ty.dom.cod == ty_bool && ty.cod.dom.name == "list" &&
    ty_eq(ty.dom.dom, ty.cod.dom.args[0])

+ ListPredicates
  -> new(@prover)
    @k = @prover.k
    @d = @prover.d
    @session = @prover.session
    @laws = {}

  -> specialize(th, args)
    types = {}
    c = th.concl
    args.each -> (arg)
      ty_match(c.b.ty, type_of(arg), types)
      c = c.b.b
    th = @k.inst_type(th, types)
    args.each -> (arg) th = @k.spec(arg, th)
    th

  -> characterization(op, p, xs)
    if op.name == "all"
      known = @prover.auto_loaded_rule("list.all_iff")
      if known != nil
        return @d.beta_norm_thm(specialize(known, [p, xs]))
    law = @laws[op.name]
    if law == nil || !ty_eq(law.concl.b.ty, type_of(p))
      law = induct(op, type_of(p), type_of(xs))
      @laws[op.name] = law
    @d.beta_norm_thm(@k.spec(xs, @k.spec(p, law)))

  -> induct(op, pred_ty, list_ty)
    p = mk_var("p", pred_ty)
    x = mk_var("x", pred_ty.dom)
    y = mk_var("y", pred_ty.dom)
    xs = mk_var("xs", list_ty)
    member = @k.mk_const("mem", ty_funs([x.ty, list_ty], ty_bool))
    guard = mk_apps(member, [x, xs])
    rhs = @k.quant("∀", x, @k.bin("⇒", guard, mk_app(p, x)))
    pred = mk_lam(xs, @k.eq_tm(mk_apps(op, [p, xs]), rhs))
    ind = @d.beta_norm_thm(specialize(@session.induction_thm(list_ty), [pred]))
    equations = @session.eqns_of(op.name)
    if equations.size != 2 || !equations.all?(-> (th) th.tags.empty?() && th.hyps.empty?())
      raise "list predicate requires two checked equations"
    eqs = equations.map -> (th) @prover.named_equation(th, op.name)
    simp = Simp.new(@d, eqs)
    simp.step_limit = 64
    base = ind.concl.a.b
    empty = specialize(@prover.auto_loaded_rule("mem_nil"), [x])
    no = @k.eq_mp(empty, @k.assume(empty.concl.a.b))
    vacuous = @k.gen(x, @k.disch(empty.concl.a.b, @k.false_elim(no, mk_app(p, x))))
    trivial = @d.eqt_elim(simp.simp_conv(base.a.b))
    ind = @k.mp(ind, @k.deduct_antisym(trivial, vacuous))

    ih = @k.assume(@k.eq_tm(mk_apps(op, [p, xs]), rhs))
    cell = specialize(@prover.auto_loaded_rule("mem_cons"), [x, y, xs])
    in_cell = cell.concl.a.b
    cons = simp.simp_conv(mk_apps(op, [p, in_cell.b]))
    pair = @k.eq_mp(cons, @k.assume(cons.concl.a.b))
    cases = @k.eq_mp(cell, @k.assume(in_cell))
    eq = @k.assume(cases.concl.a.b)
    head = @k.eq_mp(@d.ap_term(p, @k.sym(eq)), @k.conj1(pair))
    tail = @k.mp(@k.spec(x, @k.eq_mp(ih, @k.conj2(pair))), @k.assume(guard))
    forward = @k.gen(x, @k.disch(in_cell, @k.disj_cases(cases, head, tail)))

    every = @k.assume(forward.concl)
    here = @k.inst(cell, [[x, y]])
    self_mem = @k.eq_mp(@k.sym(here), @k.disj1(@k.refl(y), here.concl.b.b))
    first = @k.mp(@k.spec(y, every), self_mem)
    later = @k.eq_mp(@k.sym(cell), @k.disj2(eq.concl, @k.assume(guard)))
    rest = @k.gen(x, @k.disch(guard, @k.mp(@k.spec(x, every), later)))
    backward = @k.eq_mp(@k.sym(cons), @k.conj(first, @k.eq_mp(@k.sym(ih), rest)))
    step = @k.disch(ih.concl, @k.deduct_antisym(backward, forward))
    @k.gen(p, @k.mp(ind, @k.gen(y, @k.gen(xs, step))))

  # Specialize only at the actual member. Never generalize an assumption
  # about one particular element into a premise about the entire list.
  -> point(target, member, facts)
    x = member.concl.a.b
    xs = member.concl.b
    local = [member]
    facts.each -> (th)
      c = th.concl
      if list_predicate_call?(c) && tm_eq(c.b, xs)
        begin
          th = @k.eq_mp(characterization(c.a.a, c.a.b, xs), th)
        rescue unrelated
          next
      q = dest_unop_op(th.concl, OP_ALL)
      if q != nil && q.tag == :lam && ty_eq(q.ty, type_of(x))
        th = @k.spec(x, th)
        if binop_opcode(th.concl) == OP_IMP && tm_eq(th.concl.a.b, member.concl)
          th = @k.mp(th, member)
      if tm_eq(th.concl, target)
        return th
      local.push(th)
    @prover.auto_forward(Goal.new([], [], target), local)

  -> prove(goal, hints)
    if goal.hyps.size + hints.size > 12 || !@prover.auto_small_term?(goal.concl, [128])
      return nil
    begin
      t = goal.concl
      facts = @prover.hyp_thms(goal) + hints
      if list_predicate_call?(t)
        law = characterization(t.a.a, t.a.b, t.b)
        v = @prover.auto_fresh(goal, facts, [], law.concl.b.b.ty)
        body = tm_instantiate(law.concl.b.b.b, v, 0)
        guard = body.a.b
        proof = point(body.b, @k.assume(guard), facts)
        if proof != nil
          return @k.eq_mp(@k.sym(law), @k.gen(v, @k.disch(guard, proof)))
      else
        facts.each -> (th)
          if dest_binop(th.concl, "mem") != nil
            proof = point(t, th, facts)
            if proof != nil
              return proof
      nil
    rescue mismatch
      nil

  # Strengthen the IH. To bound a particular member by a sum we also
  # need nonnegativity of the tail when that member is the head.
  -> sum_bound(goal, hints)
    t = goal.concl
    sum = t.b
    ty = type_of(sum)
    if !@prover.numeric_type?(ty) || goal.hyps.size + hints.size > 12 || !@prover.auto_small_term?(t, [128])
      return nil
    begin
      xs = sum.a.b
      f = sum.b
      zero = @prover.model_integer(ty, 0)
      facts = @prover.hyp_thms(goal) + hints
      member = nil
      if !tm_eq(t.a.b, zero)
        member = facts.find -> (th)
          c = th.concl
          dest_binop(c, "mem") != nil && tm_eq(c.b, xs) && tm_eq(@d.beta_norm_term(mk_app(f, c.a.b)), t.a.b)
        if member == nil
          return nil
      i = @prover.auto_fresh(goal, facts, [], type_of(f).dom)
      mem = @k.mk_const("mem", ty_funs([i.ty, type_of(xs)], ty_bool))
      le = t.a.a
      item = @d.beta_norm_term(mk_app(f, i))
      bound = @k.quant("∀", i, @k.bin("⇒", mk_apps(mem, [i, xs]), mk_apps(le, [zero, item])))
      positive = facts.find(-> (th) tm_eq(th.concl, bound))
      if positive == nil && ty != ty_nat
        return nil
      ys = @prover.auto_fresh(goal, facts, [i], type_of(xs))
      j = @prover.auto_fresh(goal, facts, [i, ys], i.ty)
      smaller = mk_apps(sum.a.a, [ys, f])
      claim = mk_apps(le, [zero, smaller])
      if member != nil
        x = member.concl.a.b
        claim = @k.bin("∧", claim, @k.bin("⇒", mk_apps(mem, [x, ys]), mk_apps(le, [t.a.b, smaller])))
      if positive != nil
        premise = @k.quant("∀", j, @k.bin("⇒", mk_apps(mem, [j, ys]), mk_apps(le, [zero, mk_app(f, j)])))
        claim = @k.bin("⇒", premise, claim)
      ind = @d.beta_norm_thm(specialize(@session.induction_thm(ys.ty), [mk_lam(ys, claim)]))
      empty = specialize(@prover.auto_loaded_rule("list_sum.nil"), [f])
      base = ind.concl.a.b
      target = positive == nil ? base : base.b
      first = arithmetic(member == nil ? target : target.a.b, [empty])
      if member != nil
        no = specialize(@prover.auto_loaded_rule("mem_nil"), [x])
        absurd = @k.eq_mp(no, @k.assume(target.b.a.b))
        first = @k.conj(first, @k.disch(target.b.a.b, @k.false_elim(absurd, target.b.b)))
      if positive != nil
        first = @k.disch(base.a.b, first)
      ind = @k.mp(ind, first)
      step = tm_instantiate(ind.concl.a.b.b.b, i, 0)
      step = tm_instantiate(step.b.b, ys, 0)
      ih = @k.assume(step.a.b)
      target = step.b
      cell = specialize(@prover.auto_loaded_rule("list_sum.cons"), [i, ys, f])
      terms = [@d.beta_norm_thm(cell)]
      if positive != nil
        all = @k.assume(target.a.b)
        cons = specialize(@prover.auto_loaded_rule("mem_cons"), [j, i, ys])
        here = @k.inst(cons, [[j, i]])
        self_mem = @k.eq_mp(@k.sym(here), @k.disj1(@k.refl(i), here.concl.b.b))
        terms.push(@k.mp(@k.spec(i, all), self_mem))
        rest = cons.concl.b.b
        later = @k.eq_mp(@k.sym(cons), @k.disj2(cons.concl.b.a.b, @k.assume(rest)))
        ih = @k.mp(ih, @k.gen(j, @k.disch(rest, @k.mp(@k.spec(j, all), later))))
        target = target.b
      terms.push(member == nil ? ih : @k.conj1(ih))
      proof = arithmetic(member == nil ? target : target.a.b, terms)
      if member != nil
        split = specialize(@prover.auto_loaded_rule("mem_cons"), [x, i, ys])
        cases = @k.eq_mp(split, @k.assume(target.b.a.b))
        same = @d.beta_norm_thm(@d.ap_term(f, @k.assume(cases.concl.a.b)))
        left = arithmetic(target.b.b, terms + [same])
        right = arithmetic(target.b.b, terms + [@k.mp(@k.conj2(ih), @k.assume(cases.concl.b))])
        proof = @k.conj(proof, @k.disch(target.b.a.b, @k.disj_cases(cases, left, right)))
      if positive != nil
        proof = @k.disch(step.b.a.b, proof)
      induction = @k.gen(i, @k.gen(ys, @k.disch(step.a.b, proof)))
      result = @k.spec(xs, @k.mp(ind, induction))
      if positive != nil
        result = @k.mp(result, positive)
      member == nil ? result : @k.mp(@k.conj2(result), member)
    rescue mismatch
      nil

  -> arithmetic(target, facts)
    @prover.linarith_proof(Goal.new([], [], target), facts)

  -> check_model(prop, simp)
    q = dest_unop_op(prop, OP_ALL)
    if q != nil && q.tag == :lam
      opened = dest_lam_fresh(q, [prop])
      return @k.gen(opened[0], check_model(opened[1], simp))
    eq = simp.simp_conv(prop)
    @k.eq_mp(@k.sym(eq), @k.truth)

  # Try the empty traversal with an empty predicate, or a singleton
  # whose step leaves {0}. Other lists stay empty and other steps
  # return 0. Check every hypothesis, including universal step guards.
  -> fold_model(goal)
    t = goal.concl
    call = strip_app(t.b)
    if call[1].size != 3 || call[0].tag != :const || !["list.foldl", "list.foldr"].include?(call[0].name) ||
        goal.fixes.size > 8 || goal.hyps.size > 6 || !call[1].all?(-> (v) v.tag == :var)
      return nil
    step = call[1][0]
    xs = call[1][1]
    seed = mk_app(t.a, call[1][2])
    singleton = goal.hyps.any?(-> (h) tm_eq(h[1], seed))
    begin
      types = {}
      names = []
      nodes = [144]
      goal.all_terms.each -> (c)
        if !@prover.auto_small_term?(c, nodes)
          return nil
        tm_tyvars_into(c, names)
      names.each -> (name) types[name] = ty_nat
      assignments = {}
      values = {}
      zero = mk_nat(0)
      x = mk_var("x", ty_nat)
      s = mk_var("s", ty_nat)
      list = ty_con("list", [ty_nat])
      empty = @k.mk_const("nil", list)
      cons = @k.mk_const("cons", ty_funs([ty_nat, list], list))
      goal.fixes.each -> (entry)
        v = entry[1]
        a = tm_inst_types(v, types)
        if a.ty == ty_nat
          value = zero
        elsif ty_eq(a.ty, list)
          value = singleton && tm_eq(v, xs) ? mk_apps(cons, [zero, empty]) : empty
        elsif ty_eq(a.ty, ty_fun(ty_nat, ty_bool))
          value = mk_lam(s, singleton ? @k.eq_tm(s, zero) : @k.false_tm)
        elsif ty_eq(a.ty, ty_funs([ty_nat, ty_nat], ty_nat))
          value = mk_lams([x, s], tm_eq(v, step) ? mk_nat(1) : zero)
        else
          return nil
        if values.has_key?(a.vkey)
          return nil
        values[a.vkey] = value
        assignments[v.vkey] = value
      rules = [call[0].name + "_nil", call[0].name + "_cons", "mem_nil"].map -> (name)
        make_rule(@d, @prover.auto_loaded_rule(name), name)
      simp = Simp.new(@d, rules)
      simp.step_limit = 96
      (goal.hyps.map(-> (h) h[1]) + [@k.neg_tm(t)]).each -> (c)
        prop = tm_subst(tm_inst_types(c, types), values)
        if !prop.cl
          return nil
        proof = check_model(prop, simp)
        if !tm_eq(proof.concl, prop) || !proof.hyps.empty?() || !proof.tags.empty?()
          return nil
      assignments
    rescue unsupported
      nil
