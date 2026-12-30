# Instantiate quantified equalities at scalar observations already in
# the goal. Each new equation can expose another observation. This is
# useful for cyclic identities whose other two permutations are absent
# from the original goal. Elimination suggests a linear combination and
# PolynomialReduction reconstructs it from the actual equality proofs.
+ IdentityClosure
  ro :refuted

  -> new(@prover,@ty)
    @d = @prover.d
    @k = @prover.k
    @patterns = []
    @inner = []
    @nested = []
    @projections = []
    @expansions = []
    @work = []
    @facts = []
    @refuted = false
    # Four distinct arguments give 24 permutations and five binary
    # parenthesizations. Keep room for that entire orbit.
    @limit = 128
    @fuel = 12*@limit

  # Select whole applications of uninterpreted operators. Matching all
  # the variables against one application avoids an argument product.
  -> applications(t,out)
    if t.tag != :app || out.size >= @limit
      return
    head = spine_head(t)
    if (head.tag == :var || (head.tag == :const && head.op == OP_NONE)) && ty_eq(type_of(t),@ty)
      if !out.any?(-> (x) tm_eq(x,t))
        out.push(t)
      return
    applications(t.a,out)
    applications(t.b,out)

  -> index(th)
    body = th.concl
    while dest_unop_op(body,OP_ALL) != nil && body.b.tag == :lam
      body = body.b.b
    if binop_opcode(body) != OP_EQ || !@prover.auto_small_term?(body,[128])
      return
    if body == th.concl
      if ty_eq(type_of(body.b),@ty)
        @facts.push(th)
      return
    rule = make_rule(@d,th,"identity")
    if !rule.tvs.empty?() || rule.pvars.empty?() || rule.pvars.size > 6
      return
    if rule.lhs.tag == :app && spine_head(rule.lhs).tag == :var &&
        !tm_eq(spine_head(rule.lhs),spine_head(rule.rhs)) && covers?(rule,rule.lhs)
      if @expansions.size < 12
        @expansions.push(rule)
      if rule.lhs.b.tag == :app
        if ty_eq(type_of(rule.rhs),@ty)
          if rule.lhs.b.b.tag == :var && rule.pvars.has_key?(rule.lhs.b.b.vkey) &&
              rule.pvars.size <= 2 && @projections.size < 6
            @projections.push(rule)
        elsif @nested.size < 8
          @nested.push(rule)
    if !ty_eq(type_of(body.b),@ty)
      if rule.lhs.tag == :app && spine_head(rule.lhs).tag == :var && @inner.size < 4 && covers?(rule,rule.lhs)
        @inner.push(rule)
      return
    terms = []
    applications(rule.lhs,terms)
    applications(rule.rhs,terms)
    # Prefer the more specific pattern of a repeated head. Matching
    # v(x) as well as v(neg(x)) would keep inventing double negatives.
    candidates = []
    terms.each -> (term)
      if covers?(rule,term)
        head = spine_head(term)
        size = [128]
        @prover.auto_small_term?(term,size)
        candidates.push([head,term,rule,size[0]])
    candidates.each -> (row)
      if @patterns.size < 24 && !candidates.any?(-> (other) other[3] < row[3] && tm_eq(row[0],other[0]))
        @patterns.push(row)

  -> covers?(rule,t)
    vars = tm_frees(t)
    rule.pvars.keys.all?(-> (v) vars.any?(-> (x) x.vkey == v))

  -> record(th)
    if !@residual.empty?() && @sys.pivots.size < @limit && @prover.auto_small_term?(th.concl,[256])
      eq = @k.dest_eq(th.concl)
      before = @sys.pivots.size
      @sys.eliminate(@ring.difference(eq[0],eq[1]),th)
      if @sys.pivots.size > before
        # The residual had no pivot columns. The new row can now
        # eliminate one of them, leaving only free columns again.
        @residual.keys.each -> (id)
          pair = @sys.pivots[id]
          if pair != nil
            q = @residual[id]
            poly_add_scaled!(@residual,pair[0],q_neg(q))
            poly_add_scaled!(@combination,pair[1],q)
        applications(th.concl,@work)

  # Lift one non-scalar equation through the enclosing application.
  # Limit rewrites to terms no larger than the original observations.
  # Symmetric laws such as [x,y] = -[y,x] otherwise grow long tails.
  -> inside(term,depth)
    if depth == 0 || term.tag != :app
      return []
    steps = []
    @inner.each -> (rule)
      if @fuel > 0 && tm_eq(spine_head(term),spine_head(rule.lhs))
        @fuel -= 1
        step = @simp.apply_rule(rule,term,0)
        if step != nil
          steps.push(step)
    inside(term.a,depth-1).each -> (s) steps.push(@d.ap_thm(s,term.b))
    inside(term.b,depth-1).each -> (s) steps.push(@d.ap_term(term.a,s))
    steps

  -> expand(t)
    head = spine_head(t)
    @patterns.each -> (row)
      if @fuel <= 0 || !tm_eq(head,row[0])
        next
      @fuel -= 1
      r = row[2]
      mt = Matcher.new(r.pvars,r.tvs)
      if mt.m(row[1],t,0) && mt.tm.size == r.pvars.size
        record(@k.inst(r.th,mt.pairs))

  # A projected equation may contain no occurrence of the ambient
  # identity. For p (D i x) = a i*p x + b i*q x, recover x from p x
  # and i from an observed coefficient. Apply the vector law at D i x
  # before expanding the two resulting scalar observations. Only terms
  # already in the target supply bindings, with no new variable product.
  -> project(rule,term,parameters,observations,budget)
    body = rule.lhs.b
    if term.b.tag != :app || !tm_eq(spine_head(term.a),spine_head(rule.lhs.a))
      return
    seen = []
    parameters.each -> (param)
      args = param == nil ? [nil] : observations
      args.each -> (arg)
        if budget[0] <= 0 || @residual.empty?()
          return
        budget[0] -= 1
        mt = Matcher.new(rule.pvars,rule.tvs)
        if !mt.m(rule.lhs.a,term.a,0) || !mt.m(body.b,term.b,0) ||
            (param != nil && !mt.m(param,arg,0)) || mt.tm.size != rule.pvars.size
          next
        projected = @k.inst(rule.th,mt.pairs)
        vector = projected.concl.a.b.b
        if seen.any?(-> (previous) tm_eq(previous,vector))
          next
        seen.push(vector)
        @nested.each -> (law)
          if !tm_eq(spine_head(vector),spine_head(law.lhs)) || !tm_eq(spine_head(law.lhs.b),spine_head(term.b))
            next
          step = @simp.apply_rule(law,vector,0)
          if step == nil
            next
          begin
            equality = @k.trans(@k.sym(projected),@d.ap_term(term.a,step))
            simp = Simp.new(@d,@expansions.select(-> (r) r != law))
            simp.step_limit = 256
            conv = simp.simp_conv(equality.concl)
            record(@k.eq_mp(conv,equality))
          rescue unsupported_projection
            0
        if param == nil
          return

  -> project_identities()
    if @nested.empty?() || @projections.empty?() || @work.size > 16
      return
    budget = [96]
    observations = @work.dup()
    @projections.each -> (rule)
      # An indexed observation co i may already supply the index.
      parameters = [nil]
      if rule.pvars.size > 1
        terms = []
        applications(rule.rhs,terms)
        terms.each -> (t)
          if !tm_free_in?(rule.lhs.b.b,t)
            parameters.push(t)
      observations.each -> (t)
        if @residual.empty?() || budget[0] <= 0
          return
        project(rule,t,parameters,observations,budget)

  # The observations may occur with symbolic weights or in products.
  # Divide by the reduced rows, then recover the actual instances used
  # in each row. No weight is assumed invertible, even for zero sums.
  -> weighted(steps)
    ctx = @ring.ctx
    if !@residual.keys.any?(-> (id) ctx.monos[id].size > 2 || (ctx.monos[id].size == 2 && ctx.monos[id][1] > 1))
      return false
    divisors = []
    @sys.pivots.each -> (id,pair)
      if id != 0 && @ring.leading(pair[0]) == id
        divisors.push([pair[1],pair[0],id])
    reductions = @ring.reduce(@residual,divisors,[],[32])
    if reductions == nil
      return false
    reductions.each -> (row)
      if steps.size + row[0].size > @limit
        return false
      row[0].each -> (idx,q)
        steps.push([@sys.samples[idx],q_mul(q,row[1]),row[2]])
    true

  -> prove(goal,hints,check_open = false)
    target = @k.dest_eq(goal.concl)
    applications(goal.concl,@work)
    if @work.empty?()
      return nil
    goal.hyps.each -> (h) index(@k.assume(h[1]))
    hints.each -> (th) index(th)
    if @patterns.empty?()
      return nil
    @simp = Simp.new(@d,[])
    @sys = LinearConstraints.new()
    @ring = PolynomialReduction.new(@ty)
    @residual = @ring.difference(target[0],target[1])
    @combination = {}
    @facts.each -> (fact) record(fact)
    largest = 0
    @work.each -> (t)
      size = [192]
      @prover.auto_small_term?(t,size)
      if 192-size[0] > largest
        largest = 192-size[0]
    count = @sys.pivots.size
    project_identities()
    i = 0
    while i < @work.size && @fuel > 0 && @sys.pivots.size < @limit && !@residual.empty?()
      t = @work[i]
      if @prover.auto_small_term?(t,[largest+2])
        expand(t)
      if !@inner.empty?() && @prover.auto_small_term?(t,[largest])
        inside(t,5).each -> (step) record(step)
      i += 1
    steps = []
    @combination.each -> (idx,q) steps.push([@sys.samples[idx],q,[]])
    if @sys.pivots.size == count || (!@residual.empty?() && !weighted(steps)) || steps.empty?()
      if check_open && hints.empty?() && !@residual.empty?()
        if (goal.concl.search_ops & TERM_FINITE_SUM) != 0
          @refuted = ContractionModel.new(@prover,@ty).refutes?(goal)
        else
          @refuted = IdentityModel.new(@prover,@ty).refutes?(goal,@ring.ctx,@sys,@residual)
      return nil
    @ring.replay(@prover,target,steps)

# Countermodels for homogeneous scalar identities over a free carrier.
# Interpret carrier operations as constructors on the finitely many
# argument trees in the support, all their subtrees and one overflow
# element. Every other application returns overflow. A nonzero scalar
# observation must have its exact argument trees, so matching against
# the support enumerates every substitution that could violate a law.
+ IdentityModel
  -> new(@prover,@ty)
    @k = @prover.k
    @domain = nil
    @values = []
    @singleton = false
    @flip = nil
    @reverse = nil
    @remaining = 512

  -> tree?(t)
    ty = type_of(t)
    if !ty.var?()
      return false
    if @domain == nil
      @domain = ty
    pair = strip_app(t)
    ty_eq(ty,@domain) && pair[0].tag == :var && pair[1].all?(-> (v) tree?(v))

  # A law B(x,y) = N(B(y,x)) allows N to exchange the children
  # of B-nodes. Close the finite carrier under this exchange at the
  # root. On every other value N returns overflow. Thus B(x,y) and
  # B(y,x) either both exist or both overflow, and N is its own
  # inverse on B-nodes. This requires no linearity of B.
  -> reversal(p)
    q = dest_unop_op(p,OP_ALL)
    if q == nil || q.tag != :lam || !ty_eq(q.ty,@domain)
      return
    r = dest_unop_op(q.b,OP_ALL)
    if r == nil || r.tag != :lam || !ty_eq(r.ty,@domain) || binop_opcode(r.b) != OP_EQ
      return
    a = r.b.a.b
    b = r.b.b
    if a.tag == :app && a.a.tag == :app && a.a.a.tag == :var &&
        a.a.b.tag == :bnd && a.a.b.idx == 1 && a.b.tag == :bnd && a.b.idx == 0 &&
        b.tag == :app && b.a.tag == :var && b.b.tag == :app && b.b.a.tag == :app &&
        tm_eq(a.a.a,b.b.a.a) && tm_eq(a.a.b,b.b.b) && tm_eq(a.b,b.b.a.b)
      @flip = p
      @constructor = a.a.a
      @reverse = b.a

  -> reversed(t)
    if t.tag != :app || t.a.tag != :app || !tm_eq(t.a.a,@constructor)
      return nil
    mk_apps(@constructor,[t.b,t.a.b])

  # Hypotheses are homogeneous linear identities. The target may have
  # arbitrary literal offsets and products of scalar observations.
  -> collect(t,terms,literals = false)
    if t.tag == :lit
      return literals || q_zero?(ring_lit_q(t,@ty.name))
    op = binop_opcode(t)
    if op == OP_ADD || (op == OP_SUB && @ty != ty_nat) || (literals && op == OP_MUL)
      return collect(t.a.b,terms,literals) && collect(t.b,terms,literals)
    if t.tag != :app
      return literals && t.tag == :var && ty_eq(type_of(t),@ty)
    if t.a.op == OP_NEG
      return @ty != ty_nat && collect(t.b,terms,literals)
    if op == OP_SUB
      return false
    pair = strip_app(t)
    if pair[0].tag != :var || !pair[1].all?(-> (v) tree?(v))
      return false
    if @flip != nil && tm_free_in?(@reverse,t)
      # Only a direct observation of N has a supported inverse pattern.
      if t.a.tag != :var || t.b.tag != :app || !tm_eq(t.b.a,@reverse) || tm_free_in?(@reverse,t.b.b)
        return false
    terms.push(t)
    true

  -> value(t)
    if t.tag == :lit
      return ring_lit_q(t,@ty.name)
    op = binop_opcode(t)
    if op == OP_ADD
      return q_add(value(t.a.b),value(t.b))
    if op == OP_SUB
      return q_sub(value(t.a.b),value(t.b))
    if op == OP_MUL
      return q_mul(value(t.a.b),value(t.b))
    if t.tag == :app && t.a.op == OP_NEG
      return q_neg(value(t.b))
    if @flip != nil && t.tag == :app && t.b.tag == :app && tm_eq(t.b.a,@reverse)
      arg = reversed(t.b.b)
      if arg == nil
        return Q_ZERO
      t = mk_app(t.a,arg)
    @values.each -> (entry)
      if tm_eq(entry[0],t)
        return entry[1]
    Q_ZERO

  -> holds?(eq)
    q_zero?(q_sub(value(eq.a.b),value(eq.b)))

  # Recheck the original law including every scalar occurrence, even
  # those skipped by the search index. No sampling or rank assumption.
  -> valid?(p)
    if @flip != nil && tm_eq(@flip,p)
      return true
    rule = make_rule(@prover.d,@k.assume(p),"model")
    if !rule.is_eq || !rule.conds.empty?()
      return false
    if !ty_eq(type_of(rule.lhs),@ty)
      return @singleton && tree?(rule.lhs) && tree?(rule.rhs)
    terms = []
    if !collect(rule.lhs,terms) || !collect(rule.rhs,terms)
      return false
    terms.each -> (pattern)
      vars = tm_frees(pattern)
      if !rule.pvars.keys.all?(-> (key) vars.any?(-> (x) x.vkey == key && ty_eq(x.ty,@domain)))
        return false
      flip = @flip != nil && tm_free_in?(@reverse,pattern)
      lhs = flip ? mk_app(pattern.a,pattern.b.b) : pattern
      @values.each -> (entry)
        @remaining -= 1
        if @remaining < 0
          return false
        mt = Matcher.new(rule.pvars,{})
        observed = entry[0]
        if flip
          if !tm_eq(observed.a,lhs.a)
            next
          arg = reversed(observed.b)
          if arg == nil
            next
          observed = mk_app(observed.a,arg)
        if mt.m(lhs,observed,0)
          if mt.tm.size != rule.pvars.size || !holds?(@k.inst(rule.th,mt.pairs).concl)
            return false
    true

  -> refutes?(goal,ctx,sys,residual)
    if @ty != ty_rat && @ty != ty_real && @ty != ty_int && @ty != ty_nat
      return false
    target = goal.concl
    if !collect(target.a.b,[],true) || !collect(target.b,[],true)
      return false
    # A nonzero constant offset is already false with all observations
    # zero. All carrier equalities then hold on a one-element carrier.
    if !holds?(target)
      @singleton = true
      return goal.hyps.all?(-> (h) valid?(h[1]))
    goal.hyps.each -> (h) reversal(h[1])
    if @flip != nil && tm_free_in?(@reverse,target)
      return false
    # Activate the free coordinates of one residual monomial. A
    # factor may itself be a pivot, so use one of its free columns.
    proposed = nil
    residual.keys.each -> (key)
      mono = ctx.monos[key]
      candidate = {}
      i = 0
      while i < mono.size
        id = ctx.intern_mono([mono[i],1])
        row = sys.pivots[id]
        free = row == nil ? id : row[0].keys.find(-> (col) col != id && col != 0)
        if free == nil
          # For example, a diagonal entry of a skew form is forced
          # to vanish. Try an off-diagonal term instead.
          break
        candidate[free] = Q_ONE
        i += 2
      if i == mono.size && !candidate.empty?()
        proposed = candidate
        break
    if proposed == nil
      return false
    sys.pivots.each -> (id,pair)
      q = Q_ZERO
      pair[0].each -> (col,weight)
        if proposed[col] != nil
          q = q_add(q,weight)
      if !q_zero?(q)
        proposed[id] = q_neg(q)
    if proposed.size > 32
      return false
    ctx.atoms.each -> (_,bucket)
      bucket.each -> (pair)
        term = pair[0]
        q = proposed[ctx.atom_mono(term)]
        if q != nil && (@flip == nil || !tm_free_in?(@reverse,term))
          if ((@ty == ty_int || @ty == ty_nat) && q[1] != 1) || (@ty == ty_nat && q[0] < 0) || !collect(term,[],true)
            return false
          @values.push([term,q])
    !holds?(target) && goal.hyps.all?(-> (h) valid?(h[1]))

# Choose a concrete finite range and name each sampled sequence value
# once. Only independent parameters can be sampled. No bound or sequence
# may survive in a premise, an unexpanded argument or another role.
+ ContractionModel
  -> new(@prover,@ty)
    @inputs = {}
    @samples = {}
    @lengths = {}
    @fuel = 256

  -> sample(x,i,ty)
    @inputs[x.vkey] = x
    key = x.vkey + "/" + i.to_s
    if @samples[key] == nil
      value = mk_var(fresh_name("sample",@avoid),ty)
      @samples[key] = value
      @avoid.push(value)
    @samples[key]

  -> expand(t)
    @fuel -= 1
    if @fuel < 0 || t.tag == :lam
      raise "unsupported sampled term"
    if t.tag != :app
      return t
    if t.a.tag == :var && t.b.tag == :lit && t.b.ty == ty_nat && (type_of(t).var?() || type_of(t) == @ty)
      return sample(t.a,t.b.val,type_of(t))
    if dest_binop(t,"sum_below") != nil || dest_binop(t,"sum_list") != nil
      domain = t.a.b
      if domain.tag != :var || t.b.tag != :lam || type_of(t) != @ty
        raise "unsupported sampled sum"
      if domain.ty != ty_nat
        return expand(tm_instantiate(t.b.b,sample(domain,0,t.b.ty),0))
      @inputs[domain.vkey] = domain
      if @lengths[domain.vkey] == nil
        @lengths[domain.vkey] = @lengths.empty?() ? 2 : 1
      first = expand(tm_instantiate(t.b.b,mk_nat(0),0))
      if @lengths[domain.vkey] == 1
        return first
      second = expand(tm_instantiate(t.b.b,mk_nat(1),0))
      plus = @prover.k.mk_const("+",ty_funs([@ty,@ty],@ty))
      return mk_apps(plus,[first,second])
    mk_app(expand(t.a),expand(t.b))

  -> refutes?(goal)
    @avoid = goal.all_terms
    eq = expand(goal.concl)
    if @inputs.empty?() || (eq.search_ops & TERM_FINITE_SUM) != 0 || !@prover.auto_small_term?(eq,[192])
      return false
    @inputs.each -> (_,v)
      if tm_free_in?(v,eq) || goal.hyps.any?(-> (h) tm_free_in?(v,h[1]))
        return false
    solver = IdentityClosure.new(@prover,@ty)
    solver.prove(goal.with_concl(eq),[],true)
    solver.refuted
