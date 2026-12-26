# Exact sums of squares for ordered rings. Search is untrusted. A successful
# factorization supplies instances of sq_nonneg and multipliers to farkas.
+ SplitSquare
  ro :positive_rows, :negative_rows, :factor, :p, :q, :add, :weight
  -> new(@positive_rows, @negative_rows, @factor, @p, @q, @add, @weight)
    nil

+ SquareCertificate
  ro :order

  -> new(@prover, @ty)
    @k = @prover.k
    @nonlinear = false
    @nodes = 320

  # Bound expansion before normalization, including nested literal powers.
  # A symbolic denominator can itself hide a large polynomial.
  -> cost(t, degree)
    @nodes -= 1
    if @nodes < 0 || degree > 8
      raise "square certificate: expression limit"
    if t.tag != :app
      return 1
    op = binop_opcode(t)
    if op == OP_ADD || op == OP_SUB
      return cost(t.a.b, degree) + cost(t.b, degree)
    if op == OP_MUL
      if t.a.b.tag != :lit && t.b.tag != :lit
        @nonlinear = true
      a = cost(t.a.b, degree)
      b = cost(t.b, degree)
      return a > 128 || b > 128 ? 129 : a * b
    if op == OP_POW && t.b.tag == :lit
      n = t.b.val
      if n == 0
        return 1
      @nonlinear = true
      if n > 8
        return 129
      a = cost(t.a.b, degree * n)
      # Repeated factors commute. There are at most C(a+n-1,n)
      # monomials in an n-th power of a sum of a terms.
      if a > 128
        return 129
      size = 1
      i = 1
      while i <= n && size <= 128
        size = size * (a+i-1) / i
        i += 1
      return size
    if op == OP_DIV
      return t.b.tag == :lit ? cost(t.a.b, degree) : 129
    if t.a.op == OP_SUCC
      return 1 + cost(t.b, degree)
    if t.a.op == OP_NEG || (t.a.op >= OP_INT_OF_NAT && t.a.op <= OP_REAL_OF_RAT)
      return cost(t.b, degree)
    1

  -> root_of(mid)
    mono = @ctx.monos[mid]
    root = []
    i = 0
    while i < mono.size
      if mono[i+1] % 2 != 0
        return nil
      root.push(mono[i])
      root.push(mono[i+1] / 2)
      i += 2
    @ctx.intern_mono(root)

  # Positive even monomials suggest the diagonal of a Gram matrix.
  # Quadratics determine the matrix uniquely. For higher degrees a
  # product may fit multiple entries or need a different basis.
  -> basis_for(poly)
    basis = u32[0]
    poly.each -> (mid, q)
      if mid != 0 && q[0] > 0
        root = root_of(mid)
        if root != nil
          if basis.size >= 64
            return nil
          basis.push(root)
    if basis.empty?()
      return nil
    # Eliminate the constant last. Its residual is the strict margin.
    basis.push(0)
    basis

  -> gram(source, basis, spread = false)
    poly = {}
    poly_add_scaled!(poly, source, Q_ONE)
    n = basis.size
    matrix = Array.new(n*n, Q_ZERO)
    i = 0
    while i < n
      id = @ctx.mono_mul(basis[i], basis[i])
      if poly[id] != nil
        matrix[i*n+i] = poly[id]
        poly.delete(id)
      i += 1
    if spread
      return spread_products(poly, matrix, basis)
    i = 0
    while i < n && !poly.empty?()
      j = i + 1
      while j < n
        id = @ctx.mono_mul(basis[i], basis[j])
        if poly[id] != nil
          matrix[i*n+j] = q_mul(poly[id], [1, 2])
          poly.delete(id)
        j += 1
      i += 1
    poly.empty?() ? matrix : nil

  # Several pairs can give the same mixed term, e.g. x^2*(y*z) and
  # (x*y)*(x*z). For a fixed sum, distributing in proportion to d_i*d_j
  # minimizes the sum of squared correlations A_ij^2/(d_i*d_j).
  -> spread_products(poly, matrix, basis)
    n = basis.size
    pairs = {}
    ambiguous = false
    i = 0
    while i < n
      j = i + 1
      while j < n
        id = @ctx.mono_mul(basis[i], basis[j])
        if poly[id] != nil
          slots = pairs[id]
          if slots == nil
            slots = []
            pairs[id] = slots
          else
            ambiguous = true
          slots.push([i*n+j, q_mul(matrix[i*n+i], matrix[j*n+j])])
        j += 1
      i += 1
    if !ambiguous || pairs.size != poly.size
      return nil
    pairs.each -> (id, slots)
      total = Q_ZERO
      slots.each -> (slot) total = q_add(total, slot[1])
      if total[0] == 0
        return nil
      ratio = q_div(poly[id], q_add(total, total))
      slots.each -> (slot) matrix[slot[0]] = q_mul(ratio, slot[1])
    matrix

  # A positive pivot d contributes d*(x_i + sum_j A_ij/d*x_j)^2.
  # Keep only nonzero entries in the proof. Limiting the number of
  # updates keeps sparse matrices cheap even if elimination fills them in.
  -> factor(matrix, basis, strict, budget = nil)
    if budget == nil
      budget = @updates
    n = basis.size
    rows = []
    i = 0
    while i < n - 1
      d = matrix[i*n+i]
      if d[0] < 0
        return nil
      row = {}
      row[basis[i]] = Q_ONE
      j = i + 1
      while j < n
        if matrix[i*n+j][0] != 0
          if d[0] == 0
            return nil
          ratio = q_div(matrix[i*n+j], d)
          row[basis[j]] = ratio
          k = j
          while k < n
            if matrix[i*n+k][0] != 0
              budget[0] -= 1
              if budget[0] < 0
                return nil
              matrix[j*n+k] = q_sub(matrix[j*n+k], q_mul(ratio, matrix[i*n+k]))
            k += 1
        j += 1
      if d[0] > 0
        rows.push([d, row])
      i += 1
    margin = matrix[n*n-1][0]
    if margin < 0 || (strict && margin == 0)
      return nil
    rows

  -> difference(c)
    poly_add(ring_norm(c.b, @ty.name, @ctx), poly_scale(ring_norm(c.a.b, @ty.name, @ctx), Q_NEG_ONE))

  -> gram_rows(poly, strict)
    if poly[0] != nil && poly[0][0] < 0
      return nil
    basis = basis_for(poly)
    if basis == nil
      return nil
    matrix = gram(poly, basis)
    if matrix != nil
      rows = factor(matrix, basis, strict)
      if rows != nil
        return rows
      if basis.size >= 5 && basis.size <= 8
        matrix = gram(poly, basis, true)
        return matrix == nil ? nil : factor(matrix, basis, strict)
    if basis.size <= 4 && poly.size >= 3 && poly.size <= 6
      return balanced_gram(poly, basis, strict)
    nil

  # If u*w = v^2, a coefficient can be split between a diagonal and
  # a cross term. On the basis u,v,w the matrix is
  #     a    b     t
  #     b   c-2t   d
  #     t    d     e
  # The determinant has derivative 2*(3t^2-c*t+b*d-a*e). Try the
  # smaller root, a local maximum. Approximate the root with 16 bits
  # after the point. Elimination and the kernel still check exact values.
  -> balanced_gram(poly, basis, strict)
    i = 0
    while i < basis.size - 1
      u = basis[i]
      j = i + 1
      while j < basis.size
        w = basis[j]
        j += 1
        if w == 0 && (poly[0] == nil || poly[0][0] < 0)
          next
        v = root_of(@ctx.mono_mul(u, w))
        if v == nil
          next
        axes = u32[0]
        axes.push(u)
        axes.push(v)
        axes.push(w)
        if w != 0
          axes.push(0)
        matrix = gram(poly, axes)
        if matrix == nil
          next
        n = axes.size
        c = matrix[n+1]
        ae = q_mul(matrix[0], matrix[2*n+2])
        bd = q_mul(matrix[1], matrix[n+2])
        disc = q_add(q_mul(c, c), q_mul([12, 1], q_sub(ae, bd)))
        if disc[0] < 0
          return nil
        scale = 65536
        scaled = zmul(zmul(disc[0], disc[1]), zmul(scale, scale))
        root = q_make(scaled.isqrt, zmul(disc[1], scale))
        t = q_mul(q_sub(c, root), [1, 6])
        matrix[2] = t
        matrix[n+1] = q_sub(c, q_add(t, t))
        return factor(matrix, axes, strict)
      i += 1
    nil

  # A mixed product can also be a diagonal term, as in (x^2+x-1)^2.
  # Recover a leading square directly in lexicographic order. If the
  # partial root is R with leading monomial m, its next term u must
  # cancel the leading remainder with 2*d*m*u. Allow one Gram remainder.
  -> leading_square(poly, strict)
    head = @order.leading(poly)
    if head == 0 || poly[head][0] < 0
      return nil
    m = root_of(head)
    if m == nil
      return nil
    divisor = @ctx.monos[m]
    if divisor.size == 2 && divisor[1] == 1
      return nil
    d = poly[head]
    twice = q_add(d, d)
    root = {}
    root[m] = Q_ONE
    rest = {}
    poly_add_scaled!(rest, poly, Q_ONE)
    rest.delete(head)
    while !rest.empty?()
      next_id = @order.leading(rest)
      if next_id == 0
        if rest[0][0] < 0
          return nil
        return [[d, root]]
      mono = @order.quotient(@ctx.monos[next_id], divisor)
      if mono == nil
        tail = gram_rows(rest, strict)
        if tail == nil
          return nil
        tail.push([d, root])
        return tail
      if root.size >= 8
        return nil
      id = @ctx.intern_mono(mono)
      u = {}
      u[id] = q_div(rest[next_id], twice)
      poly_add_scaled!(rest, poly_mul(root, u, @ctx), q_neg(twice))
      poly_add_scaled!(rest, poly_mul(u, u, @ctx), q_neg(d))
      root[id] = u[id]
    strict ? nil : [[d, root]]

  -> decompose(poly, strict)
    result = gram_rows(poly, strict)
    if result != nil || poly.size < 3 || poly.size > 36
      return result
    result = leading_square(poly, strict)
    if result != nil || (strict && poly[0] == nil) || (poly[0] != nil && poly[0][0] < 0)
      return result
    if @sdp == nil
      @sdp = SemidefiniteGram.new(@ctx, self)
    @sdp.find(poly, strict)

  # Choose the multiplier which cancels the most monomials. Equal ratios
  # cancel together. Count newly introduced terms against those savings.
  # Compare exact values to break ties independently of traversal order.
  -> multiplier(poly, bound, equality)
    candidates = {}
    added = 0
    best = nil
    score = 0
    bound.each -> (id, q)
      if poly[id] == nil
        added += 1
      elsif id != 0
        ratio = q_div(poly[id], q)
        if ratio[0] > 0 || equality
          key = ratio[0]
          group = candidates[key]
          if group == nil
            group = {}
            candidates[key] = group
          count = (group[ratio[1]] || 0) + 1
          group[ratio[1]] = count
          if count > score || (count == score && q_cmp(ratio, best) < 0)
            best = ratio
            score = count
    score > added ? best : nil

  # Only equality permits a negative multiplier. Keep the actual proofs so
  # the kernel checks every cancellation and preserves their dependencies.
  -> reduce(poly, strict, premises, facts, weights)
    premises.each -> (th)
      c = th.concl
      if !cmp_rel?(c) || type_of(c.a.b) != @ty || cost(c.a.b, 1) + cost(c.b, 1) > 128
        next
      bound = difference(c)
      weight = multiplier(poly, bound, c.a.a.op == OP_EQ)
      if weight == nil
        next
      poly = poly_add(poly, poly_scale(bound, q_neg(weight)))
      facts.push(th)
      weights.push(weight)
      if c.a.a.op == OP_LT
        strict = false
      result = decompose(poly, strict)
      if result != nil
        return result
    nil

  # Some nonnegative polynomials P admit squares only after multiplying
  # by a sum of squares. For sparse even forms with one negative term
  # -b*m^2, try W = u^2 + v^2. Take u from m and v from a pure power
  # (or 1). Share the original decomposition budgets and never recurse.
  -> lifted(poly, strict)
    if poly.size < 3 || poly.size > 8 || (strict && poly[0] == nil)
      return nil
    negative_root = nil
    anchors = u32[0]
    # Monomial 0 is the constant 1.
    if poly[0] != nil
      anchors.push(0)
    at_one = Q_ZERO
    poly.each -> (id, q)
      root = root_of(id)
      if root == nil
        return nil
      at_one = q_add(at_one, q)
      if q[0] < 0
        if negative_root != nil || id == 0
          return nil
        negative_root = root
      elsif poly[0] == nil && @ctx.monos[root].size == 2
        axis = @ctx.intern_mono([@ctx.monos[root][0], 1])
        anchors.push(axis) if !anchors.include?(axis)
    if negative_root == nil || at_one[0] < 0 || (strict && at_one[0] == 0)
      return nil
    mono = @ctx.monos[negative_root]
    attempts = 0
    anchors.each -> (v)
      i = 0
      while i < mono.size
        u = @ctx.intern_mono([mono[i], 1])
        i += 2
        if u == v
          next
        w = {}
        w[@ctx.mono_mul(u, u)] = Q_ONE
        w[@ctx.mono_mul(v, v)] = Q_ONE
        rows = decompose(poly_mul(poly, w, @ctx), strict)
        if rows != nil
          return [rows, u, v, negative_root]
        attempts += 1
        if attempts >= 4
          return nil
    nil

  -> monomial(id)
    term = @terms[id]
    if term == nil && id != 0
      mono = @ctx.monos[id]
      i = 0
      while i < mono.size
        f = @atoms[mono[i]]
        if mono[i+1] > 1
          f = mk_apps(@power, [f, mk_nat(mono[i+1])])
        term = term == nil ? f : mk_apps(@times, [term, f])
        i += 2
      @terms[id] = term
    term

  # Given a comparison a < b (or a ≤ b) and a matching sign proof
  # for w, prove the sign of (b-a)*w by ordered-ring multiplication.
  -> signed_product(fact, sign)
    c = fact.concl
    strict = c.a.a.op == OP_LT && sign.concl.a.a.op == OP_LT
    if !strict && sign.concl.a.a.op == OP_LT
      weak = @prover.auto_loaded_rule("le_of_lt." + @ty.name)
      sign = @k.mp(@k.spec(sign.concl.b,@k.spec(@zero,weak)),sign)
    law = @prover.auto_loaded_rule((strict ? "mul_pos." : "mul_nonneg.") + @ty.name)
    minus = @k.mk_const("-", ty_funs([@ty, @ty], @ty))
    delta = mk_apps(minus, [c.b, c.a.b])
    le = @k.mk_const("≤", ty_funs([@ty, @ty], ty_bool))
    lt = @k.mk_const("<", ty_funs([@ty, @ty], ty_bool))
    not_le = @prover.auto_loaded_rule("not_le." + @ty.name)
    not_lt = @prover.auto_loaded_rule("not_lt." + @ty.name)
    proof = @prover.prove_diff_sign(fact, delta, @zero, le, lt, not_le, not_lt, strict)
    @k.mp(@k.mp(@k.spec(sign.concl.b, @k.spec(delta, law)), proof), sign)

  # For P ≥ 0, the contrary assumption P < 0 implies W > 0. Indeed,
  # if W ≤ 0 and m = u*t, then -W*t^2 ≥ 0. Adding (v*t)^2 gives
  # -m^2 ≥ 0, contradicting P < 0 together with its positive terms.
  # For P > 0 we require a strict margin in W*P, so W ≥ 0 suffices.
  -> lifted_fact(poly, plan, opposite)
    u = plan[1]
    v = plan[2]
    m = plan[3]
    su = @k.spec(monomial(u), @rule)
    other = v == 0 ? @prover.model_integer(@ty, 1) : @k.spec(monomial(v), @rule).concl.b
    w = mk_apps(@plus, [su.concl.b, other])
    target = mk_apps(opposite.concl.a.a, [@zero, w])
    flipped = []
    @prover.normalize_comparisons(@k.assume(@k.neg_tm(target)), flipped)
    if v == 0
      bot = @k.farkas([flipped[0], su], [Q_ONE, Q_ONE])
    else
      t = @ctx.intern_mono(@order.quotient(@ctx.monos[m], @ctx.monos[u]))
      base = t == 0 ? @prover.model_integer(@ty, 1) : monomial(t)
      product = signed_product(flipped[0], @k.spec(base, @rule))
      b = q_neg(poly[@ctx.mono_mul(m, m)])
      facts = [opposite, product, @k.spec(monomial(@ctx.mono_mul(v, t)), @rule)]
      weights = [Q_ONE, b, b]
      poly.each -> (id, q)
        if q[0] > 0
          facts.push(@k.spec(monomial(root_of(id)), @rule))
          weights.push(q)
      bot = @k.farkas(facts, weights)
    signed_product(opposite, @prover.classical_by_contra(target, bot))

  # A single mixed term c*m can sit outside a sum of squares. Look for
  # two products u = s*p^2 and v = s*q^2 of the proposed Gram coordinates
  # with u*v = m^2. For s >= 0 remove |c|/2 * s*(p +/- q)^2.
  # For s <= 0 remove |c|/2 * (-s)*(p -/+ q)^2. Both remainders
  # must factor exactly, and both branches share the elimination budget.
  -> split_square(poly, strict)
    if poly.size < 5 || poly.size > 8 || (strict && poly[0] == nil)
      return nil
    axes = u32[0]
    mixed = nil
    at_one = Q_ZERO
    poly.each -> (id, coeff)
      root = root_of(id)
      if root == nil
        if mixed != nil
          return nil
        mixed = id
      elsif coeff[0] > 0
        axes.push(root)
      else
        return nil
      at_one = q_add(at_one, coeff)
    if mixed == nil
      return nil
    # Flipping one odd variable can always make the mixed term negative.
    c = poly[mixed]
    if c[0] > 0
      at_one = q_sub(at_one, q_add(c, c))
    if at_one[0] < 0 || (strict && at_one[0] == 0)
      return nil
    weight = q_mul(c, [c[0] > 0 ? 1 : -1, 2])
    products = {}
    i = 1
    while i < axes.size
      j = 0
      while j < i
        products[@ctx.mono_mul(axes[i], axes[j])] = true
        j += 1
      i += 1
    rest = {}
    poly_add_scaled!(rest, poly, Q_ONE)
    rest.delete(mixed)
    square = @ctx.monos[@ctx.mono_mul(mixed, mixed)]
    products.each -> (u, _)
      other = @order.quotient(square, @ctx.monos[u])
      if other == nil
        next
      v = @ctx.intern_mono(other)
      if u >= v || !products[v]
        next
      # u and v have identical exponent parity. Pull out just the
      # variables with odd exponents to obtain the sign test.
      mono = @ctx.monos[u]
      common = []
      i = 0
      while i < mono.size
        if mono[i+1] % 2 != 0
          common.push(mono[i])
          common.push(1)
        i += 2
      if common.empty?()
        next
      cross = {}
      cross[u] = weight
      cross[v] = weight
      left = gram_rows(poly_add(rest, poly_scale(cross, Q_NEG_ONE)), strict)
      if left == nil
        next
      right = gram_rows(poly_add(rest, cross), strict)
      if right != nil
        p = root_of(@ctx.intern_mono(@order.quotient(mono, common)))
        q = root_of(@ctx.intern_mono(@order.quotient(other, common)))
        return SplitSquare.new(left, right, @ctx.intern_mono(common), p, q, c[0] > 0, weight)
    nil

  -> split_replay(split, opposite)
    total = @prover.auto_loaded_rule("le_total." + @ty.name)
    cases = @k.spec(monomial(split.factor), @k.spec(@zero, total))
    p = split.p == 0 ? @prover.model_integer(@ty, 1) : monomial(split.p)
    q = split.q == 0 ? @prover.model_integer(@ty, 1) : monomial(split.q)
    minus = @k.mk_const("-", ty_funs([@ty, @ty], @ty))
    sum = @k.spec(mk_apps(@plus, [p, q]), @rule)
    diff = @k.spec(mk_apps(minus, [p, q]), @rule)
    pos = signed_product(@k.assume(cases.concl.a.b), split.add ? sum : diff)
    neg = signed_product(@k.assume(cases.concl.b), split.add ? diff : sum)
    left = replay_rows(split.positive_rows, [opposite, pos], [Q_ONE, split.weight])
    right = replay_rows(split.negative_rows, [opposite, neg], [Q_ONE, split.weight])
    @k.disj_cases(cases, left, right)

  -> initialize_search()
    @order = PolynomialReduction.new(@ty)
    @ctx = @order.ctx
    @updates = [512]
    @sdp = nil
    @ctx

  # Inequality proofs may discard a positive constant margin. Recover it
  # when the requested certificate is an equality of polynomials.
  -> witness_rows(poly, limit)
    rows = gram_rows(poly, false)
    if rows == nil || rows.size > limit
      rows = SemidefiniteGram.new(@ctx, self).small_factors(poly, limit)
    if rows == nil
      rows = decompose(poly, false)
    if rows == nil
      return nil
    rest = poly
    rows.each -> (row)
      square = poly_mul(row[1], row[1], @ctx)
      rest = poly_add(rest, poly_scale(square, q_neg(row[0])))
    if !rest.empty?()
      if rest.size != 1 || rest[0] == nil || rest[0][0] < 0
        return nil
      rows.push([rest[0], poly_const(Q_ONE)])
    rows

  # A strict premise B > 0 rules out E = 0 if a monomial multiple
  # of E differs from B by squares. Infer the factor and its weight
  # from a cancelled term. Multiplying equality needs no sign proof.
  -> exclude_equality(goal,hints)
    c = goal.concl.b
    if goal.hyps.size+hints.size > 8 || cost(c.a.b,1)+cost(c.b,1) > 64 || !@nonlinear
      return nil
    premises = hints + goal.hyps.map(-> (h) @k.assume(h[1]))
    bounds = premises.select(-> (th) binop_opcode(th.concl) == OP_LT && type_of(th.concl.b) == @ty)
    if bounds.empty?()
      return nil
    initialize_search()
    equation = difference(c)
    if equation.empty?() || equation.size > 12
      return nil
    fuel = 16
    bounds.each -> (th)
      if cost(th.concl.a.b,1)+cost(th.concl.b,1) > 64
        next
      bound = difference(th.concl)
      if bound.size > 12
        next
      bound.each -> (id,q)
        equation.each -> (mid,r)
          mono = @order.quotient(@ctx.monos[id],@ctx.monos[mid])
          if mono == nil || mono.size > 4
            next
          if fuel <= 0
            return nil
          fuel -= 1
          m = @ctx.intern_mono(mono)
          weight = q_div(q,r)
          residual = poly_add(poly_mul(equation,{m => weight},@ctx),poly_scale(bound,Q_NEG_ONE))
          rows = gram_rows(residual,false)
          if rows == nil
            next
          prepare_replay()
          scaled = @k.assume(c)
          if m != 0
            scaled = @prover.combination_binop("*",@ty,scaled,@k.refl(monomial(m)))
          bot = replay_rows(rows,[th,scaled],[Q_ONE,q_neg(weight)])
          return @k.not_intro(c,bot)
    nil

  # Divide by known signed differences exactly. Repeated factors
  # are allowed, but explore only one ordering of each product.
  -> factor_bounds(poly,strict,bounds,start,chain,fuel)
    i = start
    while i < bounds.size && fuel[0] > 0
      entry = bounds[i]
      i += 1
      steps = @order.reduce(poly,[entry],[],fuel)
      if steps == nil || steps.empty?()
        next
      rest = {}
      steps.each -> (s) rest[@ctx.intern_mono(s[2])] = s[1]
      factors = chain + [entry[0]]
      rows = rest.size == 1 && rest[0] != nil && rest[0][0] > 0 ? [] : gram_rows(rest,strict)
      if rows != nil
        # Gram elimination can discard a constant margin. Here it
        # multiplies a nonconstant product and must be replayed too.
        margin = rest[0] || Q_ZERO
        rows.each -> (row)
          a = row[1][0]
          if a != nil
            margin = q_sub(margin,q_mul(row[0],q_mul(a,a)))
        return [rows,factors,margin]
      if factors.size < 4
        plan = factor_bounds(rest,strict,bounds,i-1,factors,fuel)
        if plan != nil
          return plan
    nil

  -> weighted_squares(poly,strict,premises)
    bounds = []
    premises.each -> (th)
      c = th.concl
      op = binop_opcode(c)
      if (op != OP_LT && (strict || op != OP_LE)) || type_of(c.b) != @ty
        next
      if cost(c.a.b,1)+cost(c.b,1) > 64
        next
      p = difference(c)
      head = @order.leading(p)
      if head != 0 && p.size <= 8
        bounds.push([th,p,head])
    factor_bounds(poly,strict,bounds,0,[],[64])

  -> prove(goal, hints)
    c = goal.concl
    if cost(c.a.b, 1) + cost(c.b, 1) > 128 || !@nonlinear
      return nil
    initialize_search()
    poly = difference(c)
    strict = c.a.a.op == OP_LT
    result = decompose(poly, strict)
    facts = []
    weights = []
    premises = []
    count = goal.hyps.size + hints.size
    if result == nil && count > 0 && count <= 8 && poly.size >= 3
      premises = (goal.hyps.map -> (h) @k.assume(h[1])) + hints
      result = reduce(poly, strict, premises, facts, weights)
    plan = nil
    split = nil
    weighted = nil
    if result == nil && !premises.empty?() && poly.size <= 32
      weighted = weighted_squares(poly,strict,premises)
      if weighted != nil
        facts.clear
        weights.clear
        result = weighted[0]
    if result == nil
      # The remaining searches use the original polynomial. Discard
      # partial cancellations from the unsuccessful reduction.
      facts.clear
      weights.clear
      plan = lifted(poly, strict)
      if plan != nil
        result = plan[0]
      else
        split = split_square(poly, strict)
        if split == nil
          return PolynomialSign.new(@prover).prove_ordered(c, poly, @ctx, premises)
    prepare_replay()
    @prover.normalize_comparisons(@k.assume(@k.neg_tm(c)), facts)
    if facts.size != weights.size + 1
      return nil
    weights.push(Q_ONE)
    if plan != nil
      facts[0] = lifted_fact(poly, plan, facts[0])
    if split != nil
      return @prover.classical_by_contra(c, split_replay(split, facts[0]))
    factors = []
    if weighted != nil
      factors = weighted[1]
      if weighted[2][0] > 0
        one = @prover.model_integer(@ty,1)
        positive = mk_apps(@k.mk_const("<",ty_funs([@ty,@ty],ty_bool)),[@zero,one])
        sign = @prover.d.eqt_elim(@k.compute(positive))
        factors.each -> (th) sign = signed_product(th,sign)
        facts.push(sign)
        weights.push(weighted[2])
    @prover.classical_by_contra(c, replay_rows(result, facts, weights, factors))

  -> prepare_replay()
    @zero = @prover.model_integer(@ty, 0)
    @rule = @prover.nl_square_lemma(@ty, @zero)
    @times = @k.mk_const("*", ty_funs([@ty, @ty], @ty))
    @plus = @k.mk_const("+", ty_funs([@ty, @ty], @ty))
    @power = @k.mk_const("^", ty_funs([@ty, ty_nat], @ty))
    @atoms = {}
    @ctx.atoms.each -> (_hash, bucket)
      bucket.each -> (pair) @atoms[pair[1]] = pair[0]
    @terms = {}

  -> replay_rows(result, facts, weights, factors = [])
    integer = @ty == TY_INT_SINGLETON
    result.each -> (entry)
      row = entry[1]
      # Integer square bases require integral coefficients. Account for
      # the cleared denominator twice in the certificate multiplier.
      den = 1
      if integer
        row.each -> (_id, q) den = zmul(den / int_gcd(den, q[1]), q[1])
      base = nil
      row.each -> (id, coeff)
        term = monomial(id)
        q = den == 1 ? coeff : q_mul(coeff, [den, 1])
        if term == nil || q != Q_ONE
          scalar = mk_lit(integer ? q[0] : q, @ty)
          term = term == nil ? scalar : mk_apps(@times, [scalar, term])
        base = base == nil ? term : mk_apps(@plus, [base, term])
      proof = @k.spec(base, @rule)
      factors.each -> (th) proof = signed_product(th,proof)
      facts.push(proof)
      weights.push(q_div(entry[0], [zmul(den, den), 1]))
    @k.farkas(facts, weights)
