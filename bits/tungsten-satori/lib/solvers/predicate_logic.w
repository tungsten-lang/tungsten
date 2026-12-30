# Sets are predicates. Reduce inclusion and extensional equality to a
# proposition at a fresh element, and membership to one at the given point.
# Only checked definitions participate in this conversion.
PREDICATE_DEFS = ["subset", "set.inter", "set.union", "set.diff", "set.compl",
                  "set.empty", "set.univ", "set.iunion", "set.iinter", "set.singleton", "set.preimage",
                  "set.image", "set.range", "function.id", "function.comp",
                  "function.left_inverse", "function.surjective", "function.injective", "function.bijective"]

-> function_equation?(t)
  binop_opcode(t) == OP_EQ && type_of(t.a.b).fun?()

-> predicate_head?(t)
  if function_equation?(t)
    return true
  head = spine_head(prop_parity_operand(t))
  head.tag == :const && PREDICATE_DEFS.include?(head.name)

-> predicate_binder?(t)
  q = prop_parity_operand(t)
  dest_unop_op(q, OP_ALL) != nil || dest_unop_op(q, OP_EX) != nil

# Follow only logical connectives. A lambda inside an arbitrary
# application (e.g. an arithmetic sum) need not be a quantifier.
-> quantified_formula?(t, depth = 4)
  if (t.search_ops & TERM_LAMBDA) == 0
    return false
  q = prop_parity_operand(t)
  if predicate_binder?(q)
    return true
  if depth <= 0 || prop_opcode(q) == OP_NONE
    return false
  quantified_formula?(q.a.b, depth - 1) || quantified_formula?(q.b, depth - 1)

-> predicate_goal?(goal, hints)
  t = goal.concl
  if t.tag != :app && t.op != OP_FALSE
    return false
  if predicate_head?(t)
    return true
  # Two quantified sides can require different witnesses. Leave
  # ordinary arithmetic and induction goals to their existing solvers.
  if (t.search_ops & TERM_LAMBDA) != 0
    neg = dest_unop_op(t, OP_NOT)
    universal = neg == nil ? nil : dest_unop_op(neg, OP_ALL)
    if universal != nil && universal.tag == :lam && universal.ty.fun?()
      return true
    op = prop_opcode(t)
    if op != OP_NONE
      if quantified_formula?(t)
        return true
    ex = dest_unop_op(t, OP_EX)
    if ex != nil
      if ex.tag == :lam && quantified_formula?(ex.b)
        return true
      if !hints.empty?() || goal.hyps.any?(-> (h) predicate_binder?(h[1]) || predicate_head?(h[1]))
        return true
    if dest_unop_op(t, OP_ALL) != nil && goal.hyps.any?(-> (h) dest_unop_op(h[1], OP_EX) != nil)
      return true
  if t.op != OP_FALSE && spine_head(prop_parity_operand(t)).tag != :var
    return false
  goal.hyps.any?(-> (h) predicate_head?(h[1]) || diagonal_premise?(h[1])) ||
    hints.any?(-> (th) predicate_head?(th.concl) || diagonal_premise?(th.concl))

-> diagonal_premise?(term)
  q = dest_unop_op(term, OP_ALL)
  q != nil && q.tag == :lam && q.ty.fun?() && dest_unop_op(q.b, OP_EX) != nil

+ PredicateLogic
  ro :refutation

  -> new(@prover)
    @refutation = nil
    @d = @prover.d
    @k = @prover.k

  -> prove(goal, hints, root = false)
    @original = root ? [goal, hints] : nil
    if goal.hyps.size + hints.size > 64
      return nil
    nodes = [1024]
    if !@prover.auto_small_term?(goal.concl, nodes)
      return nil
    facts = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
    if !facts.all?(-> (th) @prover.auto_small_term?(th.concl, nodes))
      return nil
    rules = []
    PREDICATE_DEFS.each -> (name)
      rule = @d.definition_rule(name)
      if rule != nil
        rules.push(rule)
    @simp = Simp.new(@d, rules)
    @simp.step_limit = 4096
    begin
      pointwise(goal, facts)
    rescue e
      if e.to_s.starts_with?("simp: step limit")
        return nil
      raise e

  # A row over arbitrary atoms is not a counterexample. Try constant
  # predicates, then prove each instantiated premise and the negation of
  # the original conclusion. A projection, branch or unused hint can
  # invalidate the suggested assignment.
  -> counterexample(goal, hints, table)
    if goal.fixes.empty?() || goal.fixes.size > 16
      return nil
    remaining = table.open_rows
    selected = {}
    table.atoms.each -> (atom)
      app = atom.term
      if app.tag != :app || app.a.tag != :var
        return nil
      no = remaining & (-1 - atom.bits)
      selected[app.a.vkey] = no == 0
      remaining = no != 0 ? no : (remaining & atom.bits)
    substitution = {}
    values = []
    goal.fixes.each -> (entry)
      v = entry[1]
      if !v.ty.fun?() || v.ty.cod != TY_BOOL_SINGLETON
        return nil
      full = selected[v.vkey]
      name = full ? "set.univ" : "set.empty"
      definition = @k.defs[name]
      if definition == nil || definition.concl.b.tag != :lam || definition.concl.b.b.op != (full ? OP_TRUE : OP_FALSE)
        return nil
      substitution[v.vkey] = mk_lam_raw("x", v.ty.dom, full ? @k.truth_tm : @k.false_tm)
      values.push(entry[0] + " = " + name)
    claim = tm_subst(goal.concl, substitution)
    if !claim.cl
      return nil
    # Every HOL type is inhabited. Refute a universal statement or an
    # extensional equality at an arbitrary point of its domain.
    assumed = @k.assume(claim)
    step = @simp.simp_conv_opt(claim, 0)
    if step != nil
      assumed = @k.eq_mp(step, assumed)
    t = assumed.concl
    q = dest_unop_op(t, OP_ALL)
    if q != nil && q.tag == :lam
      assumed = @k.spec(mk_var("x", q.ty), assumed)
    elsif function_equation?(t)
      assumed = @d.beta_norm_thm(@d.ap_thm(assumed, mk_var("x", type_of(t.a.b).dom)))
    bot = PropositionTable.new(@d).check(Goal.new([], [], @k.false_tm), [assumed])
    if bot == nil || !bot.tags.empty?() || !@k.not_intro(claim, bot).hyps.empty?()
      return nil
    premises = (goal.hyps.map -> (h) h[1]) + (hints.map -> (th) th.concl)
    premises.each -> (p)
      term = tm_subst(p, substitution)
      if !term.cl
        return nil
      th = PredicateLogic.new(@prover).prove(Goal.new([], [], term), [])
      if th == nil || !th.hyps.empty?() || !th.tags.empty?()
        return nil
    "  checked counterexample: " + values.join(", ")

  # The parameters must be fresh for the hypotheses of hints as well
  # as the goal. Discharge them in reverse order when lifting the proof.
  -> pointwise(goal, facts)
    t = goal.concl
    params = []
    equations = []
    while function_equation?(t)
      if params.size >= 8
        return nil
      v = @prover.auto_fresh(goal, facts, params, type_of(t.a.b).dom)
      params.push(v)
      equations.push(t)
      t = @k.eq_tm(mk_app(t.a.b, v), mk_app(t.b, v))
    conversion = @simp.simp_conv(t)
    target = conversion.concl.b
    proof = at_points(target, params, facts)
    if proof == nil
      return nil
    proof = @k.eq_mp(@k.sym(conversion), proof)
    while !equations.empty?()
      eq = equations.pop
      proof = @prover.funext_proof(eq.a.b, eq.b, params.pop, proof)
    proof

  # Preimages need the mapped point f x, even when its type is the
  # same as that of x. Never specialize at a loose bound variable.
  -> arguments(t, points)
    if points.size >= 8
      return
    op = prop_opcode(t)
    if op == OP_NOT
      arguments(t.b, points)
    elsif op != OP_NONE
      arguments(t.a.b, points)
      arguments(t.b, points)
    elsif binop_opcode(t) == OP_EQ
      arguments(t.a.b, points)
      arguments(t.b, points)
    elsif t.tag == :app && spine_head(t).tag == :var
      while t.tag == :app && points.size < 8
        if !points.any?(-> (v) tm_eq(v, t.b))
          points.push(t.b)
          arguments(t.b, points)
        t = t.a

  -> specialize(th, v)
    t = th.concl
    if function_equation?(t) && ty_eq(type_of(t.a.b).dom, type_of(v))
      return @d.beta_norm_thm(@d.ap_thm(th, v))
    q = dest_unop_op(t, OP_ALL)
    if q != nil && q.tag == :lam && ty_eq(q.ty, type_of(v))
      return @k.spec(v, th)
    nil

  -> at_points(target, params, facts)
    normalized = []
    facts.each -> (th)
      step = @simp.simp_conv_opt(th.concl, 0)
      if step != nil
        th = @k.eq_mp(step, th)
      normalized.push(th)
    # Introducing a binder or simplifying a denial does not create
    # another proof branch. Bound those steps separately from leaves.
    @steps = 64
    @branches = 16
    @instances = 64
    @selections = 4
    focus(target, normalized, params)

  # Push a denial through one connective before splitting on the
  # quantified statements it hides. The propositional proof imports
  # exactly the dependencies of the fact used for the conversion.
  -> push_denial(th, p, t, facts, params)
    ex = dest_unop_op(p, OP_EX)
    if ex != nil && ex.tag == :lam
      v = @prover.auto_fresh(Goal.new([], [], t), facts, params, ex.ty)
      b = tm_instantiate(ex.b, v, 0)
      bot = @k.not_elim(th, @k.exists_intro(p, v, @k.assume(b)))
      return @k.gen(v, @k.not_intro(b, bot))
    op = prop_opcode(p)
    if op == OP_NONE || !quantified_formula?(p)
      return nil
    if op == OP_NOT
      return @prover.classical_by_contra(p.b, @k.not_elim(th, @k.assume(p)))
    a = p.a.b
    b = @k.neg_tm(p.b)
    case op
    when OP_OR
      target = @k.bin("∧", @k.neg_tm(a), b)
    when OP_AND
      target = @k.bin("∨", @k.neg_tm(a), b)
    when OP_IMP
      target = @k.bin("∧", a, b)
    else
      target = @k.eq_tm(a, b)
    PropositionTable.new(@d).check(Goal.new([], [], target), [th])

  # Open an existential premise with a fresh variable local to this
  # branch. Disjunctions need separate witnesses on the two sides.
  -> focus(t, facts, params)
    if @steps <= 0 || @branches <= 0 || facts.size > 64 || params.size > 8
      return nil
    @steps -= 1
    if (t.search_ops & TERM_LAMBDA) != 0
      q = dest_unop_op(t, OP_ALL)
      if q != nil && q.tag == :lam
        v = @prover.auto_fresh(Goal.new([], [], t), facts, params, q.ty)
        proof = focus(tm_instantiate(q.b, v, 0), facts, params + [v])
        return proof == nil ? nil : @k.gen(v, proof)
      op = prop_opcode(t)
      if op == OP_NOT
        proof = focus(@k.false_tm, facts + [@k.assume(t.b)], params)
        return proof == nil ? nil : @k.not_intro(t.b, proof)
      if op == OP_AND
        lhs = focus(t.a.b, facts, params)
        if lhs == nil
          return nil
        rhs = focus(t.b, facts, params)
        return rhs == nil ? nil : @k.conj(lhs, rhs)
      if op == OP_OR
        left = dest_unop_op(t.a.b, OP_ALL) != nil
        if left || dest_unop_op(t.b, OP_ALL) != nil || (predicate_binder?(t.a.b) && predicate_binder?(t.b))
          other = left ? t.b : t.a.b
          goal = left ? t.a.b : t.b
          proof = focus(goal, facts + [@k.assume(@k.neg_tm(other))], params)
          if proof == nil
            return nil
          yes = left ? @k.disj2(goal, @k.assume(other)) : @k.disj1(@k.assume(other), goal)
          no = left ? @k.disj1(proof, other) : @k.disj2(other, proof)
          return @k.disj_cases(@k.excluded_middle(other), yes, no)
      if op == OP_EQ
        lhs = focus(t.a.b, facts + [@k.assume(t.b)], params)
        if lhs == nil
          return nil
        rhs = focus(t.b, facts + [@k.assume(t.a.b)], params)
        return rhs == nil ? nil : @k.deduct_antisym(lhs, rhs)
      if op == OP_IMP
        proof = focus(t.b, facts + [@k.assume(t.a.b)], params)
        return proof == nil ? nil : @k.disch(t.a.b, proof)
    i = 0
    while i < facts.size
      th = facts[i]
      i += 1
      p = th.concl
      if (p.search_ops & TERM_LAMBDA) == 0
        next
      q = dest_unop_op(p, OP_EX)
      op = binop_opcode(p)
      neg = dest_unop_op(p, OP_NOT)
      denied = neg == nil ? nil : dest_unop_op(neg, OP_ALL)
      if neg != nil && denied == nil
        step = push_denial(th, neg, t, facts, params)
        if step != nil
          updated = facts.dup
          updated[i - 1] = step
          return focus(t, updated, params)
      split = op == OP_IMP && quantified_formula?(p)
      equivalent = prop_opcode(p) == OP_EQ && quantified_formula?(p)
      if q == nil && denied == nil && op != OP_OR && op != OP_AND && !split && !equivalent
        next
      rest = facts.dup
      rest.delete_at(i - 1)
      if equivalent
        # An equivalence between quantified statements does not give
        # pointwise equivalence. Transfer truth in each case separately.
        a = p.a.b
        pos = @k.assume(a)
        yes = focus(t, rest + [pos, @k.eq_mp(th, pos)], params)
        if yes == nil
          return nil
        neg = @k.assume(@k.neg_tm(a))
        absurd = @k.not_elim(neg, @k.eq_mp(@k.sym(th), @k.assume(p.b)))
        no = focus(t, rest + [neg, @k.not_intro(p.b, absurd)], params)
        return no == nil ? nil : @k.disj_cases(@k.excluded_middle(a), yes, no)
      if split
        yes = focus(t, rest + [@k.mp(th, @k.assume(p.a.b))], params)
        if yes == nil
          return nil
        no = focus(t, rest + [@k.assume(@k.neg_tm(p.a.b))], params)
        return no == nil ? nil : @k.disj_cases(@k.excluded_middle(p.a.b), yes, no)
      if op == OP_AND
        return focus(t, rest + [@k.conj1(th), @k.conj2(th)], params)
      if op == OP_OR
        left = focus(t, rest + [@k.assume(p.a.b)], params)
        if left == nil || !hyps_has?(left.hyps, p.a.b)
          return left
        right = focus(t, rest + [@k.assume(p.b)], params)
        if right == nil || !hyps_has?(right.hyps, p.b)
          return right
        return @k.disj_cases(th, left, right)
      if denied != nil && denied.tag == :lam
        # Under ¬target, a proof from ¬P w forces P w at every
        # fresh w, contradicting the original ¬∀ x, P x.
        w = @prover.auto_fresh(Goal.new([], [], t), facts, params, denied.ty)
        body = tm_instantiate(denied.b, w, 0)
        proof = focus(t, rest + [@k.assume(@k.neg_tm(body))], params + [w])
        if proof == nil || !hyps_has?(proof.hyps, @k.neg_tm(body))
          return proof
        absurd = @k.not_elim(@k.assume(@k.neg_tm(t)), proof)
        all = @k.gen(w, @prover.classical_by_contra(body, absurd))
        return @prover.classical_by_contra(t, @k.not_elim(th, all))
      if q != nil && q.tag == :lam
        w = @prover.auto_fresh(Goal.new([], [], t), facts, params, q.ty)
        body = tm_instantiate(q.b, w, 0)
        proof = focus(t, rest + [@k.assume(body)], params + [w])
        # The leaf may have closed without this premise. Choosing
        # unnecessarily would import all of the hint's dependencies.
        if proof == nil || !hyps_has?(proof.hyps, body)
          return proof
        return @k.choose(w, th, proof)
    if binop_opcode(t) == OP_IMP && binop_opcode(t.a.b) == OP_EQ && binop_opcode(t.b) == OP_EQ
      proof = cancel_images(t.b, @k.assume(t.a.b), facts)
      if proof != nil
        return @k.disch(t.a.b, proof)
    ex = dest_unop_op(t, OP_EX)
    if t.op == OP_FALSE || (ex != nil && ex.tag == :lam)
      proof = diagonal(t,ex,facts,params)
      if proof != nil
        return proof
    if ex != nil && ex.tag == :lam
      proof = preimage_chain(t, ex, facts, params)
      if proof == nil
        proof = dual_selection(t, ex, facts, params)
      if proof == nil
        proof = uniform_selection(t, ex, facts, params)
      if proof == nil && ex.ty.fun?()
        proof = selection(t, ex, facts, params)
      if proof == nil && @selections > 0 && quantified_formula?(ex.b)
        if dest_unop_op(ex.b, OP_EX) != nil
          proof = paired_choice(t, ex, facts, params)
        elsif ex.ty.fun?()
          proof = pointwise_choice(t, ex, facts, params)
        if proof == nil && @selections > 0
          proof = extremal_choice(t, ex, facts, params)
      if proof != nil
        return proof
    if @branches <= 0
      return nil
    @branches -= 1
    leaf(t, facts, params)

  # Read either F i = p or ∀ j, F i j = p j, in either orientation.
  # Evaluate at i *after* opening j. The other side may be an arbitrary
  # expression in i and j, but must be independent of the proposed p.
  -> diagonal_entry(rel, p, i)
    q = dest_unop_op(rel,OP_ALL)
    if q != nil
      if q.tag != :lam || !ty_eq(q.ty,i.ty)
        return nil
      rel = tm_instantiate(q.b,i,0)
    pair = @k.dest_eq(rel)
    if pair == nil
      return nil
    pattern = q == nil ? p : mk_app(p,i)
    reverse = tm_eq(pair[0],pattern)
    if !reverse && !tm_eq(pair[1],pattern)
      return nil
    other = pair[reverse ? 1 : 0]
    if tm_free_in?(p,other)
      return nil
    [q == nil ? mk_app(other,i) : other,reverse]

  # Given a row S(i), construct p(i) = g(S(i)). For a fixed-point
  # goal read g from its body. To contradict coverage use negation on
  # predicates or translation by one on ordered scalar values.
  -> diagonal_image(entry, ex, avoid)
    ty = type_of(entry)
    if ex != nil
      if !ty_eq(ex.ty,ty) || binop_opcode(ex.b) != OP_EQ
        return nil
      x = mk_var(fresh_name("x",avoid),ty)
      rel = tm_instantiate(ex.b,x,0)
      if tm_eq(x,rel.b)
        return [tm_instantiate(ex.b,entry,0).a.b,true]
      if tm_eq(x,rel.a.b)
        return [tm_instantiate(ex.b,entry,0).b,false]
    elsif ty_eq(ty,ty_bool)
      return [@k.neg_tm(entry),false]
    elsif @prover.numeric_type?(ty)
      one = mk_lit(ty == TY_NAT_SINGLETON || ty == TY_INT_SINGLETON ? 1 : Q_ONE,ty)
      return [mk_apps(@k.mk_const("+",ty_funs([ty,ty],ty)),[entry,one]),false]
    nil

  # Replay S(i) = p(i) for the proposed diagonal, using either
  # congruence or specialization. No extensionality axiom is needed.
  -> diagonal_absurd(eq)
    if !ty_eq(type_of(eq.concl.b),ty_bool)
      return @k.farkas([eq],[Q_NEG_ONE])
    a = eq.concl.a.b
    yes = @k.assume(a)
    no = @k.not_intro(a,@k.not_elim(@k.eq_mp(eq,yes),yes))
    @k.not_elim(no,@k.eq_mp(@k.sym(eq),no))

  -> diagonal(t,ex,facts,params)
    goal = Goal.new([],[],t)
    # Construct the omitted function directly for ∃ p, ∀ i, F i ≠ p.
    if ex != nil && ex.ty.fun?()
      q = dest_unop_op(ex.b,OP_ALL)
      if q != nil && q.tag == :lam && ty_eq(q.ty,ex.ty.dom) && dest_unop_op(q.b,OP_NOT) != nil
        p = @prover.auto_fresh(goal,facts,params,ex.ty)
        i = @prover.auto_fresh(goal,facts,params+[p],q.ty)
        rel = tm_instantiate(tm_instantiate(ex.b,p,0).b.b,i,0).b
        row = diagonal_entry(rel,p,i)
        if row != nil
          image = diagonal_image(row[0],nil,[])
          if image != nil
            value = mk_lam(i,image[0])
            claim = tm_instantiate(tm_instantiate(ex.b,value,0).b.b,i,0).b
            eq = diagonal_equality(@k.assume(claim),i,row,image,@k.eq_tm(row[0],image[0]))
            proof = @k.gen(i,@k.not_intro(claim,diagonal_absurd(eq)))
            return @prover.auto_exists_intro(t,value,proof)
    facts.each -> (th)
      if !diagonal_premise?(th.concl)
        next
      q = th.concl.b
      choice = q.b.b
      if choice.tag != :lam || !ty_eq(choice.ty,q.ty.dom)
        next
      p = @prover.auto_fresh(goal,facts,params,q.ty)
      i = @prover.auto_fresh(goal,facts,params+[p],choice.ty)
      rel = tm_instantiate(tm_instantiate(q.b,p,0).b.b,i,0)
      row = diagonal_entry(rel,p,i)
      if row == nil
        next
      image = diagonal_image(row[0],ex,[t,i])
      if image == nil
        next
      instance = @k.spec(mk_lam(i,image[0]),th)
      assumed = @k.assume(tm_instantiate(instance.concl.b.b,i,0))
      expected = ex == nil ? @k.eq_tm(row[0],image[0]) : tm_instantiate(ex.b,row[0],0)
      proof = diagonal_equality(assumed,i,row,image,expected)
      found = ex == nil ? diagonal_absurd(proof) : @k.exists_intro(t,row[0],proof)
      return @k.choose(i,instance,found)
    nil

  -> diagonal_equality(assumed,i,row,image,expected)
    eq = function_equation?(assumed.concl) ? @d.ap_thm(assumed,i) : @k.spec(i,assumed)
    @prover.fit_concl(row[1] == image[1] ? eq : @k.sym(eq),expected)

  # Specialize injectivity at the two actual arguments of an equality.
  # Picking points by type alone misses g x and g y for endomorphisms.
  -> cancel_images(target, eq, facts)
    left = eq.concl.a.b
    right = eq.concl.b
    fuel = 16
    while left.tag == :app && right.tag == :app && tm_eq(left.a, right.a) && fuel > 0
      expected = @k.eq_tm(left.b, right.b)
      rule = nil
      facts.each -> (h)
        q = dest_unop_op(h.concl, OP_ALL)
        if q == nil || q.tag != :lam || !ty_eq(q.ty, type_of(left.b))
          next
        r = dest_unop_op(q.b, OP_ALL)
        if r == nil || r.tag != :lam || !ty_eq(r.ty, q.ty) || binop_opcode(r.b) != OP_IMP
          next
        fuel -= 1
        inst = @k.spec(right.b, @k.spec(left.b, h))
        if tm_eq(inst.concl.a.b, eq.concl) && tm_eq(inst.concl.b, expected)
          rule = inst
          break
        if fuel <= 0
          break
      if rule == nil
        return nil
      eq = @k.mp(rule, eq)
      if tm_eq(expected, target)
        return eq
      left = left.b
      right = right.b
    nil

  # For ∃ x, f (g x) = y, obtain an inverse image of y under f first,
  # then one of that witness under g. Each witness is scoped by choose.
  -> preimage_chain(t, ex, facts, params)
    if binop_opcode(ex.b) != OP_EQ || ex.b.a.b.tag != :app
      return nil
    goal = Goal.new([], [], t)
    x = @prover.auto_fresh(goal, facts, params, ex.ty)
    body = tm_instantiate(ex.b, x, 0)
    term = body.a.b
    value = body.b
    if tm_free_in?(x, value)
      return nil
    steps = []
    avoid = params + [x]
    while term.tag == :app && steps.size < 8
      if tm_free_in?(x, term.a)
        return nil
      w = @prover.auto_fresh(goal, facts, avoid, type_of(term.b))
      expected = @k.eq_tm(mk_app(term.a, w), value)
      found = nil
      facts.each -> (th)
        q = dest_unop_op(th.concl, OP_ALL)
        if q == nil || q.tag != :lam || !ty_eq(q.ty, type_of(value)) || dest_unop_op(q.b, OP_EX) == nil
          next
        inst = @k.spec(value, th)
        witness = inst.concl.b
        if witness.tag == :lam && ty_eq(witness.ty, w.ty) && tm_eq(tm_instantiate(witness.b, w, 0), expected)
          found = inst
          break
      if found == nil
        return nil
      steps.push([w, found, @k.assume(expected)])
      avoid.push(w)
      value = w
      term = term.b
    if !tm_eq(term, x) || steps.empty?()
      return nil
    eq = @k.refl(value)
    steps.reverse.each -> (step)
      link = step[2]
      eq = @k.trans(@d.ap_term(link.concl.a.b.a, eq), link)
    proof = @k.exists_intro(t, value, eq)
    steps.reverse.each -> (step) proof = @k.choose(step[0], step[1], proof)
    proof

  # Reverse function choice when the goal itself supplies a specification
  # ∃ f, ∀ x, P x (f x). Prove each local ∃ y, P x y, then check that
  # reassembling the function gives exactly the original specification.
  # A dependence on f at a different input must never slip through.
  -> pointwise_choice(t, ex, facts, params)
    q = dest_unop_op(ex.b, OP_ALL)
    if q == nil || q.tag != :lam || !ty_eq(q.ty, ex.ty.dom)
      return nil
    goal = Goal.new([], [], t)
    x = @prover.auto_fresh(goal, facts, params, ex.ty.dom)
    y = @prover.auto_fresh(goal, facts, params + [x], ex.ty.cod)
    uniform = tm_instantiate(ex.b, mk_lam(x, y), 0)
    local = @d.beta_norm_term(tm_instantiate(uniform.b.b, x, 0))
    if !tm_free_in?(y, local)
      return nil
    @selections -= 1
    proof = focus(@k.quant("∃", y, local), facts, params + [x])
    if proof == nil
      return nil
    data = @prover.choice_data(@k.gen(x, proof), params + [t], "w", false)
    if data == nil || !tm_eq(tm_instantiate(ex.b, data.symbol, 0), data.specification)
      return nil
    data.eliminate(@d, @k.exists_intro(t, data.symbol, @k.assume(data.specification)))

  # For independent subgoals ∃ x y, P x ∧ Q y, build each witness
  # separately. The side conditions keep the witnesses in scope.
  -> paired_choice(t, ex, facts, params)
    q = dest_unop_op(ex.b, OP_EX)
    if q == nil || q.tag != :lam || binop_opcode(q.b) != OP_AND
      return nil
    goal = Goal.new([], [], t)
    x = @prover.auto_fresh(goal, facts, params, ex.ty)
    y = @prover.auto_fresh(goal, facts, params + [x], q.ty)
    inner = tm_instantiate(ex.b, x, 0)
    p = tm_instantiate(inner.b.b, y, 0)
    if tm_free_in?(y, p.a.b) || tm_free_in?(x, p.b)
      return nil
    @selections -= 1
    a = focus(@k.quant("∃", x, p.a.b), facts, params)
    if a == nil
      return nil
    b = focus(@k.quant("∃", y, p.b), facts, params)
    if b == nil
      return nil
    both = @k.conj(@k.assume(p.a.b), @k.assume(p.b))
    proof = @k.exists_intro(t, x, @k.exists_intro(inner, y, both))
    @k.choose(x, a, @k.choose(y, b, proof))

  # With a domain restriction, the selector can lie outside the domain
  # when no candidate has the desired property. In that branch require
  # a separate proof of inhabitance before choosing an arbitrary member.
  -> guarded_choice(t, x, guard, side, facts, params)
    any = focus(@k.quant("∃", x, guard), facts, params)
    if any == nil
      return nil
    pair = @k.bin("∧", guard, side)
    some = @k.quant("∃", x, pair)
    pos = @k.assume(pair)
    body = tm_instantiate(t.b.b, x, 0)
    yes = focus(body, facts + [@k.conj1(pos), @k.conj2(pos)], params + [x])
    if yes == nil
      return nil
    no = focus(body, facts + [@k.assume(guard), @k.assume(@k.neg_tm(some))], params + [x])
    if no == nil
      return nil
    yes = @k.choose(x, @k.assume(some), @k.exists_intro(t, x, yes))
    no = @k.choose(x, any, @k.exists_intro(t, x, no))
    @k.disj_cases(@k.excluded_middle(some), yes, no)

  # An implication can ask for a counterexample if one exists, e.g.
  # ∃ x, P x → ∀ y, P y. The selector yields ¬P y → ¬P (ε z, ¬P z)
  # for every y. Dually, pick a positive example for the consequent.
  -> extremal_choice(t, ex, facts, params)
    goal = Goal.new([], [], t)
    x = @prover.auto_fresh(goal, facts, params, ex.ty)
    test = tm_instantiate(ex.b, x, 0)
    if !tm_free_in?(x, test)
      proof = focus(test, facts, params)
      return proof == nil ? nil : @k.exists_intro(t, x, proof)
    guard = nil
    if binop_opcode(test) == OP_AND
      guard = test.a.b
      test = test.b
    q = dest_unop_op(test, OP_ALL)
    if q != nil && q.tag == :lam
      test = q.b
      # Skip guards on the universal variable, as in ∀ y ∈ A,
      # P x → P y. Leave them in the proof obligation below.
      while binop_opcode(test) == OP_IMP && !tm_free_in?(x, test.a.b) && binop_opcode(test.b) == OP_IMP
        test = test.b
    op = prop_opcode(test)
    if op != OP_IMP && op != OP_EQ && op != OP_OR && op != OP_AND
      return nil
    a = test.a.b
    b = test.b
    if tm_free_in?(x, a) && tm_closed_bound?(a) && !tm_free_in?(x, b)
      negative = op == OP_IMP || (op == OP_EQ && dest_unop_op(b, OP_EX) == nil)
      side = negative ? @k.neg_tm(a) : a
    elsif tm_free_in?(x, b) && tm_closed_bound?(b) && !tm_free_in?(x, a)
      side = op == OP_EQ && dest_unop_op(a, OP_ALL) != nil ? @k.neg_tm(b) : b
    else
      return nil
    @selections -= 1
    if guard != nil
      return guarded_choice(t, x, guard, side, facts, params)
    pred = mk_lam(x, side)
    chosen = @d.choice_term(pred)
    rule = @k.gen(x, @k.disch(side, @k.select_rule(pred, x, @k.assume(side))))
    body = tm_instantiate(ex.b, chosen, 0)
    proof = focus(body, facts + [rule], params)
    proof == nil ? nil : @k.exists_intro(t, chosen, proof)

  # To show ∃ i, ∀ j, P i j, specialize ∀ f, ∃ i, P i (f i)
  # at f i = ε j, ¬P i j. At the resulting i any counterexample
  # would make the selected j a counterexample as well.
  -> dual_selection(t, ex, facts, params)
    all = dest_unop_op(ex.b, OP_ALL)
    if all == nil || all.tag != :lam
      return nil
    ty = ty_fun(ex.ty, all.ty)
    goal = Goal.new([], [], t)
    facts.each -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      if q == nil || q.tag != :lam || !ty_eq(q.ty, ty) || dest_unop_op(q.b, OP_EX) == nil
        next
      if @selections <= 0
        return nil
      @selections -= 1
      i = @prover.auto_fresh(goal, facts, params, ex.ty)
      j = @prover.auto_fresh(goal, facts, params + [i], all.ty)
      universal = tm_instantiate(ex.b, i, 0)
      body = tm_instantiate(universal.b.b, j, 0)
      neg = @k.neg_tm(body)
      predicate = mk_lam(j, neg)
      selected = @k.select_rule(predicate, j, @k.assume(neg))
      f = mk_lam(i, @d.choice_term(predicate))
      instance = @d.beta_norm_thm(@k.spec(f, th))
      wanted = @k.quant("∃", i, selected.concl.b)
      if !tm_eq(instance.concl, wanted)
        next
      absurd = @k.not_elim(selected, @k.assume(selected.concl.b))
      proof = @k.gen(j, @prover.classical_by_contra(body, absurd))
      return @k.choose(i, instance, @k.exists_intro(t, i, proof))
    nil

  # One witness for all inputs is stronger than a choice function.
  # In ∀ x, ∃ y, P x ∨ Q y, select y satisfying Q if possible. The
  # kernel gives Q y → Q (ε Q). Check the whole connective before
  # generalizing x. A relation depending jointly on x and y cannot
  # furnish an independent candidate this way.
  -> uniform_selection(t, ex, facts, params)
    all = dest_unop_op(ex.b, OP_ALL)
    if all == nil || all.tag != :lam
      return nil
    goal = Goal.new([], [], t)
    facts.each -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      if q == nil || q.tag != :lam || !ty_eq(q.ty, all.ty)
        next
      some = dest_unop_op(q.b, OP_EX)
      b = some == nil ? dest_unop_op(q.b, OP_ALL) : some
      if b == nil || b.tag != :lam || !ty_eq(b.ty, ex.ty) || @selections <= 0
        next
      x = @prover.auto_fresh(goal, facts, params, all.ty)
      y = @prover.auto_fresh(goal, facts, params + [x], ex.ty)
      inst = @k.spec(x, th)
      body = tm_instantiate(tm_instantiate(ex.b, y, 0).b.b, x, 0)
      if some == nil
        proof = @k.spec(y, inst)
        if tm_eq(body, proof.concl)
          return @k.exists_intro(t, y, @k.gen(x, proof))
        next
      op = prop_opcode(body)
      if op != OP_AND && op != OP_OR && op != OP_IMP
        next
      part = body.b
      if tm_free_in?(x, part) || !tm_free_in?(y, part)
        part = body.a.b
        if tm_free_in?(x, part) || !tm_free_in?(y, part)
          next
        if op == OP_IMP
          part = @k.neg_tm(part)
      @selections -= 1
      pred = mk_lam(y, part)
      chosen = @d.choice_term(pred)
      rule = @k.disch(part, @k.select_rule(pred, y, @k.assume(part)))
      premise = @k.assume(tm_instantiate(inst.concl.b.b, y, 0))
      target = tm_instantiate(tm_instantiate(ex.b, chosen, 0).b.b, x, 0)
      proof = PropositionTable.new(@d).check(Goal.new([], [], target), [premise, rule])
      if proof != nil
        if hyps_has?(proof.hyps, premise.concl)
          proof = @k.choose(y, inst, proof)
        return @k.exists_intro(t, chosen, @k.gen(x, proof))
    nil

  # From ∀ x, ∃ y, R x y choose a function f. Keep the specification
  # ∀ x, R x (f x) as a local premise, including any guards on x.
  -> selection(t, binder, facts, params)
    avoid = params + [t]
    facts.each -> (th)
      avoid.push(th.concl)
      th.hyps.each -> (h) avoid.push(h)
    i = 0
    while i < facts.size && @selections > 0 && @branches > 0
      th = facts[i]
      i += 1
      p = th.concl
      q = dest_unop_op(p, OP_ALL)
      if q == nil || q.tag != :lam || !ty_eq(q.ty, binder.ty.dom)
        next
      # Check the entire result type before constructing a choice term.
      ty = binder.ty
      while true
        q = dest_unop_op(p, OP_ALL)
        if q != nil && q.tag == :lam && ty.fun?() && ty_eq(q.ty, ty.dom)
          ty = ty.cod
          p = q.b
        elsif binop_opcode(p) == OP_IMP
          p = p.b
        else
          break
      ex = dest_unop_op(p, OP_EX)
      if ex == nil || ex.tag != :lam || !ty_eq(ex.ty, ty)
        next
      @selections -= 1
      data = @prover.choice_data(th, avoid, "w", false)
      if data == nil || !ty_eq(type_of(data.symbol), binder.ty)
        next
      f = data.symbol
      spec = @k.assume(data.specification)
      body = tm_instantiate(binder.b, f, 0)
      proof = spec
      if !tm_eq(body, spec.concl)
        rest = facts.dup
        rest[i - 1] = spec
        proof = focus(body, rest, params + [f])
      if proof != nil
        return data.eliminate(@d, @k.exists_intro(t, f, proof))
    nil

  # Record the implication body[w] → ∃ x, body[x] even under a
  # connective. For example a union can pick a different side for each w.
  -> witnesses(t, points, premises)
    if @instances <= 0 || premises.size >= 64
      return
    q = dest_unop_op(t, OP_EX)
    if q != nil && q.tag == :lam
      points.each -> (v)
        if @instances <= 0 || premises.size >= 64
          break
        if ty_eq(q.ty, type_of(v))
          @instances -= 1
          body = tm_instantiate(q.b, v, 0)
          premises.push(@k.disch(body, @k.exists_intro(t, v, @k.assume(body))))
          witnesses(body, points, premises)
      return
    if binop_opcode(t) == OP_EQ && tm_eq(t.a.b, t.b)
      premises.push(@k.refl(t.b))
      return
    op = prop_opcode(t)
    if op == OP_NOT
      witnesses(t.b, points, premises)
    elsif op != OP_NONE
      witnesses(t.a.b, points, premises)
      witnesses(t.b, points, premises)

  -> ensure_point(target, facts, points, ty)
    if points.size < 8 && !points.any?(-> (v) ty_eq(type_of(v), ty))
      points.push(@prover.auto_fresh(Goal.new([], [], target), facts, points, ty))

  -> leaf(target, normalized, params)
    points = params.dup
    arguments(target, points)
    normalized.each -> (th) arguments(th.concl, points)
    # An arbitrary element suffices for a constant body or a
    # universally available fact. It must not escape the proof.
    ex = dest_unop_op(target, OP_EX)
    if ex != nil && ex.tag == :lam
      ensure_point(target, normalized, points, ex.ty)
      # A witness i may expose a mapped argument such as f i.
      stop = points.size
      i = 0
      while i < stop && points.size < 8
        v = points[i]
        if ty_eq(type_of(v), ex.ty)
          arguments(tm_instantiate(ex.b, v, 0), points)
        i += 1
    normalized.each -> (th)
      q = dest_unop_op(th.concl, OP_ALL)
      if q != nil && q.tag == :lam
        ensure_point(target, normalized, points, q.ty)
    premises = []
    normalized.each -> (th)
      add_premise(th, params, points, premises)
    stop = premises.size
    if dest_unop_op(target, OP_EX) != nil
      premises.each -> (th) arguments(th.concl, points)
    witnesses(target, points, premises)
    i = 0
    while i < stop
      witnesses(premises[i].concl, points, premises)
      i += 1
    # An open row is only a proposal until the complete sequent checks.
    goal = Goal.new([], [], target)
    table = PropositionTable.new(@d)
    proof = premises.size <= PROP_TABLE_FACTS ? table.check(goal, premises) : nil
    if proof == nil && (table.overflow || premises.size > PROP_TABLE_FACTS)
      proof = PropositionImplications.new(@prover).prove(goal, premises)
    if proof != nil
      return proof
    if @original != nil && table.open_rows != nil
      @refutation = counterexample(@original[0], @original[1], table)
      if @refutation != nil
        return nil
    # Use congruence and the instantiated facts before giving up.
    @prover.auto_search_root(goal, premises, points)

  -> add_premise(th, params, points, premises)
    if premises.size >= 64
      return
    if binop_opcode(th.concl) == OP_AND
      add_premise(@k.conj1(th), params, points, premises)
      add_premise(@k.conj2(th), params, points, premises)
      return
    if function_equation?(th.concl) || dest_unop_op(th.concl, OP_ALL) != nil
      points.each -> (v)
        if premises.size >= 64
          break
        instance = specialize(th, v)
        if instance != nil
          if params.size > 1
            params.each -> (other)
              if !tm_eq(other, v)
                next_th = specialize(instance, other)
                if next_th != nil
                  instance = next_th
          premises.push(instance)
    else
      premises.push(th)
