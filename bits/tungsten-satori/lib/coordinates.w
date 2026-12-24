# Print a sparse polynomial in the first one to three atoms. Each
# discovery proposal is re-elaborated and checked in the original goal.
-> discovery_function(poly, ctx, ty, arity)
  vars = ["x", "y", "z"]
  terms = []
  poly.each -> (id, coeff)
    factors = []
    mono = ctx.monos[id]
    i = 0
    while i < mono.size
      if mono[i] > arity
        raise "unexpected atom in coordinate"
      name = vars[mono[i]-1]
      factors.push(mono[i+1] == 1 ? name : name + "^" + mono[i+1].to_s)
      i += 2
    if id == 0 || coeff != Q_ONE
      factors = ["(" + show_lit(mk_lit(coeff, ty)) + ")"] + factors
    terms.push(factors.join("*"))
  "fun " + vars[0...arity].join(" ") + " => " + (terms.empty?() ? "0" : terms.join(" + "))

-> discovery_univariate(coeffs, ctx, ty)
  poly = {}
  coeffs.each -> (i, q)
    if !q_zero?(q)
      poly[i == 0 ? 0 : ctx.intern_mono([1, i])] = q
  discovery_function(poly, ctx, ty, 1)

# Recover a polynomial coordinate G and a univariate function F for
# P = F(G). Normalize G to be monic with constant term zero. For a
# prescribed translated power use its actual center instead.
+ CoordinateWitness
  -> new()
    @fuel = 1024

  -> synthesize(ex)
    unknowns = []
    body = nil
    while ex != nil && ex.tag == :lam && unknowns.size < 4
      opened = dest_lam_fresh(ex, unknowns)
      unknowns.push(opened[0])
      body = opened[1]
      ex = dest_unop_op(body, OP_EX)
    if unknowns.size < 2
      return nil
    if binop_opcode(body) == OP_AND
      body = body.a.b
    axes = []
    binder = dest_unop_op(body, OP_ALL)
    while binder != nil && binder.tag == :lam && axes.size < 3
      opened = dest_lam_fresh(binder, unknowns + axes)
      axes.push(opened[0])
      body = opened[1]
      binder = dest_unop_op(body, OP_ALL)
    if axes.empty?() || binop_opcode(body) != OP_EQ
      return nil
    @ty = axes[0].ty
    if !["rat", "real"].include?(@ty.name) || !ty_eq(type_of(body.b), @ty) ||
        !axes.all?(-> (x) ty_eq(x.ty, @ty))
      return nil
    @order = PolynomialReduction.new(@ty)
    @ctx = @order.ctx
    axes.each -> (arg) @ctx.atom(arg)
    @arity = axes.size
    lhs = body.a.b
    rhs = body.b
    unary = ty_fun(@ty, @ty)
    if unknowns.size == 2 && ty_eq(unknowns[0].ty, @ty) && ty_eq(unknowns[1].ty, unary) &&
        lhs.tag == :app && tm_eq(lhs.a, unknowns[1])
      return centered(lhs.b, unknowns[0], axes, polynomial(rhs))
    parameter = nil
    if unknowns.size >= 3 && ty_eq(unknowns[0].ty, @ty)
      parameter = unknowns[0]
      unknowns = unknowns[1...unknowns.size]
    if !ty_eq(unknowns[0].ty, unary)
      return nil
    target = nil
    if binop_opcode(lhs) == OP_SUB
      target = lhs.b
      lhs = lhs.a.b
    if lhs.tag != :app || !tm_eq(lhs.a, unknowns[0])
      return nil
    if parameter == nil && unknowns.size == 2 && target == nil && tm_eq(lhs.b, mk_apps(unknowns[1], axes))
      return decompose(polynomial(rhs))
    divisors = []
    index = unknowns.size - 1
    while index > 0
      term = rhs
      if index > 1
        if binop_opcode(rhs) != OP_ADD
          return nil
        term = rhs.b
        rhs = rhs.a.b
      if binop_opcode(term) != OP_MUL
        return nil
      call = mk_apps(unknowns[index], axes)
      if tm_eq(term.a.b, call)
        divisors.push(polynomial(term.b))
      elsif tm_eq(term.b, call)
        divisors.push(polynomial(term.a.b))
      else
        return nil
      index -= 1
    desired = target == nil ? nil : polynomial(target)
    extension = ExtensionWitness.new(@order, @ty, @arity)
    if parameter == nil
      return extension.synthesize(polynomial(lhs.b), divisors.reverse, desired)
    # A coefficient in H can separate coordinates that collide for
    # another choice. Require the target to lie in the span of powers
    # of H. All attempts share the same reduction budget.
    if desired == nil || !tm_free_in?(parameter, lhs.b)
      return nil
    k = 1
    while k <= 6
      generator = tm_subst(lhs.b, {parameter.vkey => mk_lit([k, 1], @ty)})
      proof = extension.synthesize(polynomial(generator), divisors.reverse, desired, [k.to_s])
      if proof != nil
        return proof
      k += 1
    nil

  -> polynomial(t)
    recurrence_ring_cost(t, @ty.name, [192], 12, 192)
    p = ring_norm(t, @ty.name, @ctx)
    p.each -> (id, _q)
      m = @ctx.monos[id]
      i = 0
      while i < m.size
        if m[i] > @arity || m[i+1] > 12
          raise "unsupported coordinate input"
        i += 2
    p

  -> multiply(a, b)
    @fuel -= a.size * b.size
    if @fuel < 0
      raise "coordinate expansion limit"
    poly_mul(a, b, @ctx)

  -> powers(g, n)
    result = [poly_const(Q_ONE)]
    while result.size <= n
      result.push(multiply(result.last, g))
    result

  -> centered(arg, a, axes, p)
    if @arity != 1 || binop_opcode(arg) != OP_POW || arg.b.tag != :lit || arg.b.val < 2 ||
        binop_opcode(arg.a.b) != OP_SUB || !tm_eq(arg.a.b.a.b, axes[0]) || !tm_eq(arg.a.b.b, a)
      return nil
    head = @order.leading(p)
    if head == 0
      return nil
    n = @ctx.monos[head][1]
    k = arg.b.val
    if n % k != 0
      return nil
    coeffs = {}
    p.each -> (id, q) coeffs[id == 0 ? 0 : @ctx.monos[id][1]] = q
    pair = translate(coeffs, n, k)
    if pair == nil
      return nil
    "use " + show_lit(mk_lit(pair[0], @ty)) + ", " + discovery_univariate(pair[1], @ctx, @ty)

  # In F((x-a)^k), the subleading term is -n*a times the leading
  # coefficient. Translate x to t+a by Horner and check every exponent.
  -> translate(coeffs, n, k)
    sub = coeffs[n-1] || Q_ZERO
    center = q_div(q_neg(sub), q_mul([n, 1], coeffs[n]))
    values = [coeffs[n]]
    i = n - 1
    while i >= 0
      j = values.size
      values.push(Q_ZERO)
      while j > 0
        values[j] = q_add(values[j-1], q_mul(center, values[j]))
        j -= 1
      values[0] = q_add(coeffs[i] || Q_ZERO, q_mul(center, values[0]))
      i -= 1
    result = {}
    values.each_with_index -> (q, degree)
      if !q_zero?(q)
        if degree % k != 0
          return nil
        result[degree / k] = q
    [center, result]

  # Norm search can exploit the same hidden coordinate without the
  # statement prescribing a change of variables.
  -> even_quartic(order, p)
    @order = order
    @ctx = order.ctx
    pair = components(p, 4, true)
    if pair == nil
      return nil
    shifted = translate(pair[0], 4, 2)
    if shifted == nil
      return nil
    t = poly_add(pair[1], poly_const(q_neg(shifted[0])))
    [shifted[1], t]

  -> decompose(p)
    k = 2
    while k <= 8
      pair = components(p, k, @arity > 1)
      if pair != nil
        return "use " + discovery_univariate(pair[0], @ctx, @ty) + ", " + discovery_function(pair[1], @ctx, @ty, @arity)
      k += 1
    nil

  # The outer degree divides each exponent of the leading monomial.
  -> components(p, k, allow_linear)
    head = @order.leading(p)
    if head == 0
      return nil
    m = @ctx.monos[head]
    root = []
    i = 0
    while i < m.size
      if m[i+1] % k != 0
        return nil
      root.push(m[i])
      root.push(m[i+1] / k)
      i += 2
    if !allow_linear && root[1] == 1
      return nil
    recover(p, p[head], @ctx.intern_mono(root), k)

  # If L leads G, every nonconstant correction u appears first as
  # k*L^(k-1)*u. Lower powers of G cannot affect that coefficient.
  -> recover(p, scale, lead, k)
    g = {lead => Q_ONE}
    divisor = lead
    i = 2
    while i < k
      divisor = @ctx.mono_mul(divisor, lead)
      i += 1
    derivative = q_mul([k, 1], scale)
    while g.size <= 12
      basis = powers(g, k)
      rest = poly_add(p, poly_scale(basis[k], q_neg(scale)))
      mid = @order.leading(rest)
      term = @order.quotient(@ctx.monos[mid], @ctx.monos[divisor])
      if term == nil || term.empty?()
        # Now divide by successive powers of G and insist on zero remainder.
        coeffs = {k => scale}
        i = k - 1
        while i >= 0
          key = @order.leading(basis[i])
          if rest[key] != nil
            coeffs[i] = rest[key]
            rest = poly_add(rest, poly_scale(basis[i], q_neg(coeffs[i])))
          i -= 1
        if !rest.empty?()
          return nil
        return [coeffs, g]
      id = @ctx.intern_mono(term)
      if g[id] != nil
        return nil
      g[id] = q_div(rest[mid], derivative)
    nil
