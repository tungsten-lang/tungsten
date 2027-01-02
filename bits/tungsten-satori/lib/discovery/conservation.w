# Learn conserved polynomials for simultaneous affine recurrences. Start
# with all quadratics vanishing at the seed. A state where P(Tx) != P(x)
# contributes one exact equation and removes every proposal it refutes.
# Sampling suggests lemmas only. The caller proves each by induction.
+ Conservation
  ro :refinements

  -> new(@probe,@goal)
    @refinements = 0
    @functions = []
    @values = []
    @updates = []
    @initial = []
    @steps = []

  -> extract()
    ty = type_of(@goal.concl.b)
    if ty != TY_RAT_SINGLETON && ty != TY_REAL_SINGLETON
      return false
    @ty = ty
    @goal.hyps.each -> (h)
      t = h[1]
      if binop_opcode(t) != OP_EQ || t.a.b.tag != :app || t.a.b.a.tag != :var || !ty_eq(type_of(t.b),ty)
        next
      f = t.a.b.a
      if !tm_eq(t.a.b.b,mk_nat(0)) || @functions.any?(-> (g) tm_eq(g,f))
        next
      if @functions.size == 4 || !@probe.auto_small_term?(t.b,[48])
        return false
      @values.push(value(t.b,nil,[]))
      @functions.push(f)
      @initial.push(h[0])
    @width = @functions.size
    if @width < 2
      return false
    @functions.each -> (f)
      found = false
      @goal.hyps.each -> (h)
        binder = dest_unop_op(h[1],OP_ALL)
        if binder == nil || binder.tag != :lam || binder.ty != TY_NAT_SINGLETON
          next
        index,body = dest_lam_fresh(binder,@goal.all_terms)
        if binop_opcode(body) != OP_EQ || body.a.b.tag != :app || !tm_eq(body.a.b.a,f)
          next
        arg = body.a.b.b
        if binop_opcode(arg) == OP_ADD && tm_eq(arg.a.b,index) && tm_eq(arg.b,mk_nat(1)) && @probe.auto_small_term?(body.b,[48])
          @updates.push([index,body.b])
          @steps.push(h[0])
          found = true
          break
      if !found
        return false
    @goal.fixes.each -> (fix)
      n = fix[1]
      if type_of(n) == TY_NAT_SINGLETON && @functions.any?(-> (f) tm_contains?(@goal.concl,mk_app(f,n)))
        @index = fix[0]
        return true
    false

  # Only simultaneous updates from one state are allowed. Reject free
  # parameters, off-by-one dependencies and nonlinear transitions.
  -> value(t,index,x)
    if t.tag == :lit && ty_eq(type_of(t),@ty)
      return t.val
    if t.tag == :app
      if index != nil && tm_eq(t.b,index)
        @functions.each_with_index -> (f,j)
          if tm_eq(t.a,f)
            return x[j]
      if t.a.tag == :const && t.a.op == OP_NEG
        return q_neg(value(t.b,index,x))
      op = binop_opcode(t)
      if op == OP_ADD || op == OP_SUB || op == OP_MUL || op == OP_DIV
        if index != nil && (op == OP_MUL || op == OP_DIV) && tm_free_in?(index,t.b) && (op == OP_DIV || tm_free_in?(index,t.a.b))
          raise "non-affine transition"
        a = value(t.a.b,index,x)
        b = value(t.b,index,x)
        if op == OP_ADD
          return q_add(a,b)
        if op == OP_SUB
          return q_sub(a,b)
        if op == OP_MUL
          return q_mul(a,b)
        return q_div(a,b)
    raise "unsupported recurrence term"

  -> features(x)
    out = [Q_ONE] + x
    @width.times -> (i)
      j = i
      while j < @width
        out.push(q_mul(x[i],x[j]))
        j += 1
    out

  -> sparse_row(v)
    row = {}
    v.each_with_index -> (q,i)
      if !q_zero?(q)
        row[i] = q
    row

  # A separating set for total degree two. Cache the counterexample
  # rows across restarts. No coefficient-height enumeration is needed.
  -> tests()
    zero = Array.new(@width,Q_ZERO)
    states = [zero]
    @width.times -> (i)
      unit = zero.dup()
      unit[i] = Q_ONE
      states.push(unit)
      neg = zero.dup()
      neg[i] = Q_NEG_ONE
      states.push(neg)
      i.times -> (j)
        pair = unit.dup()
        pair[j] = Q_ONE
        states.push(pair)
    states.map -> (x)
      before = features(x)
      after = features(@updates.map(-> (step) value(step[1],step[0],x)))
      after.size.times -> (i) after[i] = q_sub(after[i],before[i])
      after

  -> learn()
    seed = features(@values)
    system = LinearConstraints.new()
    system.eliminate(sparse_row(seed),0)
    probes = tests()
    while true
      space = system.kernel(seed.size)
      counter = nil
      space.each -> (poly)
        probes.each -> (row)
          delta = Q_ZERO
          poly.each -> (i,c) delta = q_add(delta,q_mul(c,row[i]))
          if !q_zero?(delta)
            counter = row
            break
        if counter != nil
          break
      if counter == nil
        return space
      @refinements += 1
      if @refinements >= seed.size
        raise "dependent counterexample"
      system.eliminate(sparse_row(counter),@refinements)

  -> render(poly,k,used)
    names = @functions.map(-> (f) "("+tm_show(f)+" "+k+")")
    terms = ["1"] + names
    support = [[]]
    @width.times -> (i) support.push([i])
    @width.times -> (i)
      j = i
      while j < @width
        support.push([i,j])
        terms.push(i == j ? names[i]+"^2" : names[i]+"*"+names[j])
        j += 1
    parts = []
    den = 1
    poly.each -> (_,q) den = zmul(den / int_gcd(den,q[1]),q[1])
    poly.keys.sort.each -> (i)
      support[i].each -> (id) used[id] = true
      c = zmul(poly[i][0],den / poly[i][1])
      factor = c < 0 ? "("+c.to_s+")" : c.to_s
      if i == 0
        parts.push(factor)
      else
        parts.push(c == 1 ? terms[i] : factor+"*"+terms[i])
    parts.join(" + ")+" = 0"

  -> propose()
    if !extract()
      return []
    laws = learn()
    k = @probe.fresh_hyp_name(@goal)
    j = @probe.fresh_hyp_name(@goal)
    ih = @probe.fresh_hyp_name(@goal)
    laws.map -> (law)
      name = @probe.fresh_hyp_name(@goal)
      local = @probe.fresh_hyp_name(@goal)
      used = {}
      header = "have [name] : ∀ [k] : ℕ, "+render(law,k,used)
      ids = used.keys.sort
      base = ids.map(-> (i) @initial[i]).join(",")
      steps = ids.map(-> (i) @steps[i]).join(",")
      body = ["intro [k]","induction [k] with [j] [ih]","rw \[[base]]","ring","rw \[succ_eq_add_one.nat,[steps]]","linarith"]
      [header,body,"have [local] := [name] [@index]"]
