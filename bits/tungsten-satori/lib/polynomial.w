# Bounded polynomial recognition for recurrence and quadratic-form rules.
# The caller checks the suggested coefficients when reconstructing the proof.

# Bound expansion before calling ring_norm/ring_eq. Opaque atoms cost one;
# sums add costs, products multiply them, and callers bound literal powers.
-> recurrence_ring_cost(t, kind, nodes, max_power = 3, max_cost = 64)
  nodes[0] -= 1
  if nodes[0] < 0
    raise "recurrence: term limit"
  cost = 1
  if t.tag == :app
    if t.a.tag == :app && t.a.a.tag == :const
      op = t.a.a.op
      a = t.a.b
      b = t.b
      if op == OP_ADD || (op == OP_SUB && kind != "nat")
        cost = recurrence_ring_cost(a, kind, nodes, max_power, max_cost) + recurrence_ring_cost(b, kind, nodes, max_power, max_cost)
      elsif op == OP_MUL
        cost = recurrence_ring_cost(a, kind, nodes, max_power, max_cost) * recurrence_ring_cost(b, kind, nodes, max_power, max_cost)
      elsif op == OP_POW && b.tag == :lit
        if b.val < 0 || b.val > max_power
          raise "recurrence: power limit"
        base = recurrence_ring_cost(a, kind, nodes, max_power, max_cost)
        i = 0
        while i < b.val
          cost *= base
          if cost > max_cost
            raise "recurrence: expansion limit"
          i += 1
      elsif op == OP_DIV && (kind == "rat" || kind == "real") && b.tag == :lit && b.val[0] != 0
        cost = recurrence_ring_cost(a, kind, nodes, max_power, max_cost)
    elsif t.a.tag == :const
      uop = t.a.op
      if uop == OP_NEG && kind != "nat"
        cost = recurrence_ring_cost(t.b, kind, nodes, max_power, max_cost)
      elsif uop == OP_SUCC && kind == "nat"
        cost = recurrence_ring_cost(t.b, kind, nodes, max_power, max_cost) + 1
      elsif uop == OP_REAL_OF_RAT && kind == "real"
        cost = recurrence_ring_cost(t.b, "rat", nodes, max_power, max_cost)
      elsif uop == OP_RAT_OF_INT && kind == "rat"
        cost = recurrence_ring_cost(t.b, "int", nodes, max_power, max_cost)
      elsif uop == OP_INT_OF_NAT && kind == "int"
        cost = recurrence_ring_cost(t.b, "nat", nodes, max_power, max_cost)
  if cost > max_cost
    raise "recurrence: expansion limit"
  cost

# Small formulas for a single induction step. Sequence atoms are opt-in;
# powers may have a small literal degree or exponent index+k, with 0<=k<=3.
# Division is only by a nonzero literal over a field.
-> recurrence_formula?(k, t, index, nodes, sequences = nil)
  nodes[0] -= 1
  if nodes[0] < 0
    return false
  if !tm_free_in?(index, t) || tm_eq(t, index)
    return true
  spine = strip_app(t)
  head = spine[0]
  args = spine[1]
  # Optionally admit a few distinct sequence values at exactly this index. Their
  # initial values and steps still have to be proved by the caller; an opaque
  # function contributes no recurrence merely because it has this shape.
  if sequences != nil && ["nat", "int", "rat", "real"].include?(type_of(t).name) && (head.tag == :var || (head.tag == :const && head.op == OP_NONE))
    indices = 0
    other_index = false
    args.each -> (arg)
      if tm_eq(arg, index)
        indices += 1
      elsif tm_free_in?(index, arg)
        other_index = true
    if indices == 1 && !other_index
      if sequences[1].any?(-> (old) tm_eq(old, t))
        return true
      if sequences[0] <= 0
        return false
      sequences[0] -= 1
      sequences[1].push(t)
      return true
  if head.tag != :const
    return false
  if args.size == 1 && (head.op == OP_NEG || (head.op >= OP_INT_OF_NAT && head.op <= OP_REAL_OF_RAT))
    return recurrence_formula?(k, args[0], index, nodes, sequences)
  if args.size != 2
    return false
  if head.op == OP_ADD || head.op == OP_SUB || head.op == OP_MUL
    return recurrence_formula?(k, args[0], index, nodes, sequences) && recurrence_formula?(k, args[1], index, nodes, sequences)
  if head.op == OP_DIV && ["rat", "real"].include?(type_of(t).name) && args[1].tag == :lit && args[1].val[0] != 0
    return recurrence_formula?(k, args[0], index, nodes, sequences)
  if head.op != OP_POW
    return false
  if args[1].tag == :lit && args[1].val >= 0 && args[1].val <= 3
    return recurrence_formula?(k, args[0], index, nodes, sequences)
  if tm_free_in?(index, args[0])
    return false
  begin
    coefficients = recurrence_coefficients(k, args[1], index)
    cs = coefficients[1]
    return coefficients[0] == 1 && cs[1].tag == :lit && cs[1].val == 1 && cs[0].tag == :lit && cs[0].val >= 0 && cs[0].val <= 3
  rescue e
    false

-> recurrence_coefficients(k, t, index)
  ty = type_of(t)
  kind = ty.name
  cast = index
  if kind != "nat"
    cast = mk_app(k.mk_const("int_of_nat", ty_fun(ty_nat, ty_int)), cast)
  if kind == "rat" || kind == "real"
    cast = mk_app(k.mk_const("rat_of_int", ty_fun(ty_int, ty_rat)), cast)
  if kind == "real"
    cast = mk_app(k.mk_const("real_of_rat", ty_fun(ty_rat, ty_real)), cast)
  recurrence_atom_coefficients(k, t, index, cast)

# The distinguished atom may also be r^index. All other atoms must be
# independent of the index, so a second rate or a shifted exponent is rejected.
-> recurrence_atom_coefficients(k, t, index, atom, max_degree = 3, max_factors = 64)
  ty = type_of(t)
  kind = ty.name
  recurrence_ring_cost(t, kind, [128], max_degree)
  ctx = RingCtx.new(kind)
  index_id = ctx.atom(atom)
  polynomial = ring_norm(t, kind, ctx)
  atoms = {}
  ctx.atoms.each -> (key, bucket)
    bucket.each -> (pair)
      if pair[1] != index_id && tm_free_in?(index, pair[0])
        raise "recurrence: nonpolynomial index"
      atoms[pair[1]] = pair[0]
  polynomial_coefficients(k, ty, ctx, polynomial, atoms, index_id, nil, max_degree, max_factors)

# Collect powers of one axis. With a second axis, require each monomial to
# have total degree two in the pair and leave both axes out of its coefficient.
-> polynomial_coefficients(k, ty, ctx, polynomial, atoms, index_id, second_id = nil, max_degree = 3, max_factors = 64)
  kind = ty.name
  zero = mk_lit(kind == "nat" || kind == "int" ? 0 : Q_ZERO, ty)
  coefficients = Array.new(max_degree + 1, zero)
  plus = k.mk_const("+", ty_funs([ty, ty], ty))
  times = k.mk_const("*", ty_funs([ty, ty], ty))
  size = 0
  polynomial.each -> (mid, q)
    if (kind == "nat" && q[0] < 0) || ((kind == "nat" || kind == "int") && q[1] != 1)
      raise "recurrence: coefficient type"
    coefficient = mk_lit(kind == "nat" || kind == "int" ? q[0] : q, ty)
    mono = ctx.monos[mid]
    degree = 0
    second_degree = 0
    i = 0
    while i < mono.size
      if mono[i] == index_id
        degree = mono[i + 1]
      elsif mono[i] == second_id
        second_degree = mono[i + 1]
      else
        j = 0
        while j < mono[i + 1]
          size += 1
          if size > max_factors
            raise "recurrence: coefficient limit"
          coefficient = mk_apps(times, [coefficient, atoms[mono[i]]])
          j += 1
      i += 2
    if second_id != nil && degree + second_degree != 2
      return nil
    if degree > max_degree
      raise "recurrence: degree limit"
    if tm_eq(coefficients[degree], zero)
      coefficients[degree] = coefficient
    else
      coefficients[degree] = mk_apps(plus, [coefficients[degree], coefficient])
  degree = max_degree
  while degree > 0 && tm_eq(coefficients[degree], zero)
    degree -= 1
  [degree, coefficients]

# Find the two squared atoms of a homogeneous binary form. Atom identifiers
# need not be variables: evaluations such as u(t) and v(t) work as coordinates.
-> binary_form_coefficients(k, cmp)
  ty = type_of(cmp[1])
  nodes = [96]
  if recurrence_ring_cost(cmp[1], ty.name, nodes) + recurrence_ring_cost(cmp[2], ty.name, nodes) > 32
    return nil
  ctx = RingCtx.new(ty.name)
  poly = poly_add(ring_norm(cmp[2], ty.name, ctx), poly_scale(ring_norm(cmp[1], ty.name, ctx), Q_NEG_ONE))
  axes = []
  poly.each -> (mid, coefficient)
    mono = ctx.monos[mid]
    i = 0
    while i < mono.size
      if mono[i + 1] == 2 && !axes.include?(mono[i])
        axes.push(mono[i])
      i += 2
  if axes.size != 2
    return nil
  atoms = {}
  ctx.atoms.each -> (_key, bucket)
    bucket.each -> (entry) atoms[entry[1]] = entry[0]
  result = polynomial_coefficients(k, ty, ctx, poly, atoms, axes[0], axes[1])
  if result == nil
    return nil
  cs = result[1]
  [cs[2], cs[1], cs[0], atoms[axes[0]], atoms[axes[1]]]

# Simultaneous scalar witnesses for a closed conjunction. Each side
# may contain products, provided its difference reduces to an affine
# polynomial in the witnesses. Check the original body by evaluation.
+ AffineWitness
  -> new(@prover)

  -> collect(term)
    if binop_opcode(term) == OP_AND
      return collect(term.a.b) && collect(term.b)
    if @rows.size + @excluded.size >= 16
      return false
    negated = dest_unop_op(term,OP_NOT)
    if negated != nil
      term = negated
    if !cmp_rel?(term) || !ty_eq(type_of(term.b),@ty)
      return false
    poly = @order.difference(term.a.b,term.b)
    row = Array.new(@n+1,Q_ZERO)
    poly.each -> (id,q)
      if id == 0
        row[@n] = q
      else
        mono = @order.ctx.monos[id]
        if mono.size != 2 || mono[1] != 1 || mono[0] > @n
          return false
        row[mono[0]-1] = q
    op = binop_opcode(term)
    if negated == nil
      @rows.push([row,op])
    elsif op == OP_EQ
      if @excluded.size == 3
        return false
      @excluded.push(row)
    else
      @rows.push([row.map(-> (q) q_neg(q)),op == OP_LT ? OP_LE : OP_LT])
    true

  -> prove(target,binder)
    @ty = binder.ty
    @order = PolynomialReduction.new(@ty)
    @rows = []
    @excluded = []
    vars = []
    body = target
    while binder != nil
      if vars.size == 8 || binder.tag != :lam || !ty_eq(binder.ty,@ty)
        return nil
      pair = dest_lam_fresh(binder,vars)
      vars.push(pair[0])
      @order.ctx.atom(pair[0])
      body = pair[1]
      binder = dest_unop_op(body,OP_EX)
    @n = vars.size
    if !collect(body)
      return nil
    if @ty.name == "nat"
      @n.times -> (i)
        row = Array.new(@n+1,Q_ZERO)
        row[i] = Q_NEG_ONE
        @rows.push([row,OP_LE])
    # A disequality is a union of two open half-spaces. Try both
    # orientations. The simplex only proposes rational values.
    pending = []
    (1 << @excluded.size).times -> (mask)
      inputs = @rows + []
      @excluded.each_with_index -> (row,i)
        side = (mask & (1 << i)) == 0 ? row : row.map(-> (q) q_neg(q))
        inputs.push([side,OP_LT])
      pending.push(inputs)
    # Split a fractional coordinate at its floor. Explore both sides
    # breadth first so an unbounded branch cannot starve its sibling.
    cursor = 0
    while cursor < pending.size && cursor < 24
      rows = pending[cursor]
      cursor += 1
      point = affine_feasible(@n,rows)
      if point == nil
        next
      if @ty.name == "nat" || @ty.name == "int"
        i = 0
        while i < @n && point[i][1] == 1
          i += 1
        if i < @n
          floor = int_fdiv(point[i][0],point[i][1])
          lo = Array.new(@n+1,Q_ZERO)
          hi = Array.new(@n+1,Q_ZERO)
          lo[i] = Q_ONE
          hi[i] = Q_NEG_ONE
          lo[@n] = q_neg([floor,1])
          hi[@n] = [zadd(floor,1),1]
          pending.push(rows + [[lo,OP_LE]])
          pending.push(rows + [[hi,OP_LE]])
          next
      proof = replay(target,point)
      if proof != nil
        return proof
    nil

  -> replay(target,point)
    steps = []
    integral = @ty.name == "nat" || @ty.name == "int"
    point.each -> (q)
      if (integral && q[1] != 1) || (@ty.name == "nat" && q[0] < 0)
        return nil
      value = mk_lit(integral ? q[0] : q,@ty)
      steps.push([target,value])
      target = tm_instantiate(target.b.b,value,0)
    checked = @prover.k.compute(target)
    if !is_const?(checked.concl.b,"⊤")
      return nil
    proof = @prover.d.eqt_elim(checked)
    steps.reverse.each -> (pair)
      proof = @prover.auto_exists_intro(pair[0],pair[1],proof)
    proof

# Recover the missing parameters of discrete arithmetic lemmas from
# local equations. Replay uses the original equations and checked rules.
+ NaturalProducts
  -> new(@prover)
    @k = @prover.k

  -> square_side(t)
    coeff = 1
    while binop_opcode(t) == OP_MUL
      if t.a.b.tag == :lit
        coeff = zmul(coeff,t.a.b.val)
        t = t.b
      elsif t.b.tag == :lit
        coeff = zmul(coeff,t.b.val)
        t = t.a.b
      elsif tm_eq(t.a.b,t.b)
        return [coeff,t.b]
      else
        return nil
    if binop_opcode(t) == OP_POW && t.b.tag == :lit && t.b.val == 2
      return [coeff,t.a.b]
    nil

  # u*a² = v*b² gives (u*a)² = (u*v)*b². Pick k with k² < u*v
  # < (k+1)². The theorem needs both comparisons as checked premises.
  -> descent(goal,facts)
    target = @k.dest_eq(goal.concl)
    if target == nil
      return nil
    flip = tm_eq(target[0],mk_nat(0))
    if !flip && !tm_eq(target[1],mk_nat(0))
      return nil
    b = target[flip ? 1 : 0]
    law = @prover.auto_loaded_rule("square.ratio.nat")
    if law == nil
      return nil
    facts.each -> (th)
      pair = @k.dest_eq(th.concl)
      if pair == nil || type_of(pair[0]) != TY_NAT_SINGLETON
        next
      l = square_side(pair[0])
      r = square_side(pair[1])
      if l == nil || r == nil
        next
      if tm_eq(l[1],b)
        th = @k.sym(th)
        temp = l
        l = r
        r = temp
      if !tm_eq(r[1],b)
        next
      m = zmul(l[0],r[0])
      k = m.isqrt
      if zmul(k,k) == m
        next
      proof = law
      [mk_nat(l[0]),mk_nat(r[0]),mk_nat(k),l[1],b].each -> (arg) proof = @k.spec(arg,proof)
      2.times -> (_)
        comparison = proof.concl.a.b
        proof = @k.mp(proof,@prover.d.eqt_elim(@k.compute(comparison)))
      standard = @prover.finish_combination(@k.dest_eq(proof.concl.a.b),ty_nat,th)
      result = @k.mp(proof,standard)
      return flip ? @k.sym(result) : result
    nil

  # Look for ordered multiples of a factor in the target. Linear
  # arithmetic can establish their order through intermediate terms.
  -> spacing(goal,facts)
    law = @prover.auto_loaded_rule("multiple_gap.nat")
    if law == nil
      return nil
    products = []
    facts.each -> (th)
      c = th.concl
      if cmp_rel?(c) && type_of(c.b) == TY_NAT_SINGLETON
        [c.a.b,c.b].each -> (side)
          if binop_opcode(side) == OP_MUL
            [side.a.b,side.b].each -> (d)
              if d.tag != :lit && tm_contains?(goal.concl,d)
                products.push([d,tm_eq(d,side.b) ? side.a.b : side.b])
    if products.size < 2 || products.size > 6
      return nil
    fuel = 4
    products.each -> (p)
      products.each -> (q)
        if !tm_eq(p[0],q[0]) || tm_eq(p[1],q[1])
          next
        if fuel <= 0
          return nil
        fuel -= 1
        rule = @k.spec(q[1],@k.spec(p[1],@k.spec(p[0],law)))
        begin
          ordered = @prover.linarith_proof(Goal.new([],[],rule.concl.a.b),facts)
          bounds = @k.mp(rule,ordered)
          return @prover.linarith_proof(Goal.new([],[],goal.concl),facts+[@k.conj1(bounds),@k.conj2(bounds)])
        rescue unresolved
          0
    nil

  -> prove(goal,hints)
    facts = hints + @prover.hyp_thms(goal)
    descent(goal,facts) || spacing(goal,facts)

# Divide the goal difference by the supplied equation differences. A zero
# remainder proposes a linear combination; the tactic checks that identity.
+ PolynomialReduction
  ro :ctx
  -> new(@ty)
    @ctx = RingCtx.new(@ty.name)

  -> difference(left, right)
    # Cramer's 4-by-4 identity takes 256 nodes with row expansion
    # or 192 with complementary minors. Keep the expansion cap per side.
    nodes = [256]
    recurrence_ring_cost(left, @ty.name, nodes, 8)
    recurrence_ring_cost(right, @ty.name, nodes, 8)
    poly_add(ring_norm(left, @ty.name, @ctx), poly_scale(ring_norm(right, @ty.name, @ctx), Q_NEG_ONE))

  # Sparse lexicographic order. Smaller atom IDs have priority. The leading
  # term of a product is the product of the leading terms in this order.
  -> precedes(a, b)
    i = 0
    while i < a.size && i < b.size
      if a[i] != b[i]
        return a[i] < b[i]
      if a[i+1] != b[i+1]
        return a[i+1] > b[i+1]
      i += 2
    a.size > b.size

  -> leading(poly)
    best = 0
    poly.each -> (id, _q)
      if precedes(@ctx.monos[id], @ctx.monos[best])
        best = id
    best

  -> quotient(dividend, divisor)
    out = []
    j = 0
    i = 0
    while i < dividend.size
      atom = dividend[i]
      exponent = dividend[i+1]
      if j < divisor.size
        if divisor[j] < atom
          return nil
        if divisor[j] == atom
          exponent -= divisor[j+1]
          if exponent < 0
            return nil
          j += 2
      if exponent > 0
        out.push(atom)
        out.push(exponent)
      i += 2
    j == divisor.size ? out : nil

  -> certificate(target, facts)
    remainder = difference(target[0], target[1])
    if remainder.empty?()
      return nil
    divisors = []
    facts.each -> (fact)
      begin
        poly = difference(fact.concl.a.b, fact.concl.b)
        head = leading(poly)
        if head != 0
          divisors.push([fact, poly, head])
      rescue unsupported
        0
    direct = reduce(remainder, divisors, [], [32])
    if direct != nil || divisors.empty?()
      return direct
    span = span_certificate(remainder, divisors)
    if span != nil || divisors.size < 2 || divisors.size > IDEAL_MAX_EQUATIONS || !["rat", "real"].include?(@ty.name)
      return span
    # Higher-degree multipliers can cancel before any leading term
    # divides the target. Replay in the same checked combination tactic.
    arity = 0
    @ctx.atoms.each -> (_key, bucket) arity += bucket.size
    if arity > IDEAL_MAX_AXES
      return nil
    generators = divisors.map -> (d) d[1]
    ideal = PolynomialIdeal.new(self, arity, generators)
    result = ideal.divide(remainder)
    if !result[0].empty?()
      return nil
    steps = []
    result[1].each_with_index -> (factor, i)
      factor.each -> (id, q)
        steps.push([divisors[i][0], q, @ctx.monos[id]])
    steps.size <= 128 ? steps : nil

  # Several equations can divide the same leading term. Backtrack within
  # one shared budget to try another divisor when the first leaves a remainder.
  -> reduce(remainder, divisors, steps, fuel)
    if remainder.empty?()
      return steps
    if steps.size >= 24 || remainder.size > 64 || fuel[0] <= 0
      return nil
    mid = leading(remainder)
    i = 0
    while i < divisors.size && fuel[0] > 0
      divisor = divisors[i]
      i += 1
      head = divisor[2]
      mono = quotient(@ctx.monos[mid], @ctx.monos[head])
      if mono == nil
        next
      coeff = q_div(remainder[mid], divisor[1][head])
      if (@ty.name == "int" || @ty.name == "nat") && coeff[1] != 1
        next
      fuel[0] -= 1
      factor = {}
      factor[@ctx.intern_mono(mono)] = q_neg(coeff)
      rest = poly_add(remainder, poly_mul(factor, divisor[1], @ctx))
      proof = reduce(rest, divisors, steps + [[divisor[0], coeff, mono]], fuel)
      if proof != nil
        return proof
    nil

  # Row operations act on the polynomial and its expression in the original
  # columns together. An absent pivot leaves a new independent row.
  -> eliminate(row, weights, basis, fuel)
    while !row.empty?()
      if row.size > 64
        raise "polynomial row size limit"
      pivot = leading(row)
      entry = basis[pivot]
      if entry == nil
        break
      fuel[0] -= 1
      if fuel[0] < 0
        raise "polynomial elimination limit"
      multiplier = q_neg(q_div(row[pivot], entry[0][pivot]))
      row = poly_add(row, poly_scale(entry[0], multiplier))
      weights = poly_add(weights, poly_scale(entry[1], multiplier))
    [row, weights]

  # Divide all matching terms at once. For a determinant these are
  # the signed cofactors. For moments the highest matching power
  # gives the coefficient of each moment. Check the full residual,
  # including terms that cancel between different equations.
  -> simultaneous(target,divisors)
    by_degree = divisors.sort_by -> (d)
      head = @ctx.monos[d[2]]
      degree = 0
      i = 1
      while i < head.size
        degree += head[i]
        i += 2
      -degree
    steps = []
    residual = {}
    poly_add_scaled!(residual,target,Q_ONE)
    budget = 256
    target.each -> (id,q)
      by_degree.each -> (divisor)
        head = divisor[2]
        mono = quotient(@ctx.monos[id],@ctx.monos[head])
        if mono == nil
          next
        budget -= divisor[1].size
        if budget < 0 || steps.size >= 48
          return nil
        weight = q_div(q,divisor[1][head])
        steps.push([divisor[0],weight,mono])
        factor = {@ctx.intern_mono(mono) => q_neg(weight)}
        poly_add_scaled!(residual,poly_mul(factor,divisor[1],@ctx),Q_ONE)
        break
    residual.empty?() ? steps : nil

  # A term of the target must occur in some multiple of a
  # premise. Try precisely those quotients first. For determinant
  # cancellation this generates cofactors without enumerating the
  # ambient polynomial space or recognizing a particular matrix size.
  -> supported_multiples(divisors,goals)
    out = []
    budget = 4096
    seen = []
    divisors.each -> (_d) seen.push({})
    goals.each -> (goal)
      divisors.each_with_index -> (divisor,i)
        used = seen[i]
        goal[0].each -> (id,_)
          divisor[1].each -> (key,_q)
            budget -= 1
            if budget < 0 || out.size >= 48
              return out
            if key == 0
              next
            mono = quotient(@ctx.monos[id],@ctx.monos[key])
            if mono != nil
              factor = @ctx.intern_mono(mono)
              if !used[factor]
                out.push([factor,[divisor]])
                used[factor] = true
    out

  # Search the span of small monomial multiples. This can combine equations
  # whose leading terms overlap even when neither divides the final remainder.
  -> span_certificate(target, divisors, alternatives = nil)
    atoms = []
    @ctx.atoms.each -> (_hash, bucket)
      bucket.each -> (pair) atoms.push(@ctx.atom_mono(pair[0]))
    if target.size > 64
      return nil
    first = alternatives == nil ? target : alternatives[0][0]
    if first.size >= 8 && atoms.size > 8
      direct = simultaneous(first,divisors)
      if direct != nil
        return alternatives == nil ? direct : [direct,alternatives[0][1]]
    trials = []
    if alternatives != nil
      trials = supported_multiples(divisors,alternatives)
    elsif atoms.size > 8 || target.size > 32
      # The same sparse matching finds division-free determinant
      # identities, including singular matrices with no pivot guard.
      trials = supported_multiples(divisors,[[target,nil]])
    # A coefficient may raise the degree above the goal before the highest
    # terms cancel. Try constants first, then atoms and quadratic monomials.
    if atoms.size <= 8 && target.size <= 32
      trials.push([0,divisors])
      atoms.each -> (a) trials.push([a,divisors])
      atoms.each -> (a)
        atoms.each -> (b)
          if a <= b
            trials.push([@ctx.mono_mul(a,b),divisors])
    columns = []
    basis = {}
    pending = alternatives == nil ? [[target,{}]] : alternatives.map(-> (pair) [pair[0],{}])
    fuel = [192]
    trials.each -> (trial)
      factor = trial[0]
      trial[1].each -> (divisor)
        if columns.size >= 48
          return nil
        multiple = factor == 0 ? divisor[1] : poly_mul({factor => Q_ONE}, divisor[1], @ctx)
        entry = eliminate(multiple, {columns.size => Q_ONE}, basis, fuel)
        columns.push([divisor[0], @ctx.monos[factor]])
        if entry[0].empty?()
          next
        pivot = leading(entry[0])
        basis[pivot] = entry
        pending.each_with_index -> (row,i)
          if row[0][pivot] == nil
            next
          reduced = eliminate(row[0], row[1], basis, fuel)
          pending[i] = reduced
          if reduced[0].empty?()
            steps = []
            reduced[1].each -> (index, weight)
              column = columns[index]
              steps.push([column[0], q_neg(weight), column[1]])
            return alternatives == nil ? steps : [steps,alternatives[i][1]]
    nil

  # The goal can lie outside the polynomial ideal but become a
  # consequence on a chart where a determinant or pivot is nonzero.
  # Share one elimination across the guarded targets, including
  # repeated factors. A successful row still has to replay by ring.
  -> guarded(prover,target,facts,guards,cross)
    diff = difference(target[0],target[1])
    if diff.empty?() || diff.size > 16
      return nil
    divisors = []
    facts.each -> (fact)
      poly = difference(fact.concl.a.b,fact.concl.b)
      if !poly.empty?()
        divisors.push([fact,poly,leading(poly)])
    if divisors.empty?()
      return nil
    factors = []
    goals = []
    guards.each -> (guard)
      poly = difference(guard[0],guard[1])
      if !poly.empty?() && poly.size <= 32
        scaled = poly_mul(diff,poly,@ctx)
        if scaled.size <= 48
          factors.push([poly,guard])
          goals.push([scaled,[guard]])
    # A product of distinct differences isolates one mass from its
    # moments. Try the whole product before spending the column budget
    # on pairs. Keep only a single such product, not the power set.
    combined = nil
    if factors.size >= 3
      product = diff
      selected = []
      factors.each -> (pair)
        if product.size*pair[0].size > 128
          break
        product = poly_mul(product,pair[0],@ctx)
        if product.size > 48
          break
        selected.push(pair[1])
      if selected.size == factors.size
        combined = [product,selected]
    factors.each_with_index -> (pair,i)
      j = 0
      while j <= i
        if goals[i][0].size*factors[j][0].size > 128
          j += 1
          next
        scaled = poly_mul(goals[i][0],factors[j][0],@ctx)
        if scaled.size <= 32
          goals.push([scaled,[pair[1],factors[j][1]]])
        j += 1
    if goals.empty?()
      return nil
    if combined != nil
      goals = [combined] + goals
    solved = span_certificate(diff,divisors,goals)
    if solved == nil
      return nil
    mul = prover.k.mk_const("*", ty_funs([@ty,@ty],@ty))
    chain = [target]
    laws = []
    solved[1].each -> (guard)
      law = cross
      if law == nil
        chain.push(chain.last.map(-> (side) mk_apps(mul,[guard[0],side])))
      else
        [guard[0],guard[1],chain.last[0],chain.last[1]].each -> (arg)
          law = prover.k.spec(arg,law)
        chain.push(prover.k.dest_eq(dest_binop(law.concl,"⇒")[0]))
      laws.push(law)
    th = replay(prover,chain.last,solved[0])
    i = solved[1].size
    while i > 0
      i -= 1
      th = prover.cancel_polynomial_factor(chain[i],@ty,th,solved[1][i],laws[i])
    th

  -> prove(prover, target, facts)
    steps = certificate(target, facts)
    if steps == nil
      return nil
    replay(prover,target,steps)

  -> replay(prover,target,steps)
    atoms = {}
    @ctx.atoms.each -> (_hash, bucket)
      bucket.each -> (pair) atoms[pair[1]] = pair[0]
    times = prover.k.mk_const("*", ty_funs([@ty, @ty], @ty))
    power = prover.k.mk_const("^", ty_funs([@ty, ty_nat], @ty))
    # Fractional coefficients over ℕ or ℤ certify a positive multiple of the
    # equality. Clear them before constructing terms, then check cancellation.
    denominator = 1
    if @ty.name == "nat" || @ty.name == "int"
      steps.each -> (step)
        den = step[1][1]
        denominator = zmul(denominator / int_gcd(denominator, den), den)
    # A triangular substitution can create many terms of the same
    # multiplier. Combine them before constructing a theorem per fact.
    plus = prover.k.mk_const("+", ty_funs([@ty, @ty], @ty))
    multiples = []
    steps.each -> (step)
      fact = step[0]
      q = q_mul(step[1], [denominator, 1])
      if q[0] < 0
        fact = prover.k.sym(fact)
        q = q_neg(q)
      coefficient = mk_lit(@ty.name == "int" || @ty.name == "nat" ? q[0] : q, @ty)
      mono = step[2]
      i = 0
      while i < mono.size
        if mono[i+1] > 2 * QUOTIENT_MAX_DIMENSION
          return nil
        atom = atoms[mono[i]]
        factor = mono[i+1] == 1 ? atom : mk_apps(power, [atom, mk_lit(mono[i+1], ty_nat)])
        coefficient = mk_apps(times, [coefficient, factor])
        i += 2
      previous = multiples.find -> (pair) tm_eq(pair[0].concl, fact.concl)
      if previous == nil
        multiples.push([fact, coefficient])
      else
        previous[1] = mk_apps(plus, [previous[1], coefficient])
    proof = nil
    multiples.each -> (pair)
      scaled = prover.combination_binop("*", @ty, prover.k.refl(pair[1]), pair[0])
      proof = proof == nil ? scaled : prover.combination_binop("+", @ty, proof, scaled)
    if denominator != 1
      goal = Goal.new([], [], prover.k.eq_tm(target[0], target[1]))
      return prover.linarith_proof(goal, [proof])
    prover.finish_combination(target, @ty, proof)
