# Propose explicit polynomial coordinates for a norm identity. Only
# ordinary 'use', introductions and 'ring' certify the proposed functions.
+ NormWitness
  -> new(@probe)
    @vars = ["x", "y", "z"]

  -> synthesize(ex)
    # Optional positive parameter d in f² + d*g². No extension or
    # factorization needs to be declared in the object theory.
    parameter = nil
    if ["real", "rat"].include?(ex.ty.name)
      opened = dest_lam_fresh(ex, [])
      parameter = opened[0]
      ex = dest_unop_op(opened[1], OP_EX)
    body = nil
    functions = []
    args = []
    while ex != nil && ex.tag == :lam && ex.ty.fun?() && functions.size < 4
      opened = dest_lam_fresh(ex, functions)
      functions.push(opened[0])
      body = opened[1]
      ex = dest_unop_op(body, OP_EX)
    if functions.size < 2
      return nil
    @ty = functions[0].ty.dom
    if !["rat", "real"].include?(@ty.name)
      return nil
    if parameter != nil
      if functions.size != 2 || !ty_eq(parameter.ty, @ty) || binop_opcode(body) != OP_AND
        return nil
      guard = body.a.b
      if binop_opcode(guard) != OP_LT || !tm_eq(guard.b, parameter) || !tm_eq(guard.a.b, mk_lit(Q_ZERO, @ty))
        return nil
      body = body.b
    binder = dest_unop_op(body, OP_ALL)
    while binder != nil && binder.tag == :lam && args.size < @vars.size && ty_eq(binder.ty, @ty)
      opened = dest_lam_fresh(binder, args + functions)
      args.push(opened[0])
      body = opened[1]
      binder = dest_unop_op(body, OP_ALL)
    if args.empty?() || binop_opcode(body) != OP_EQ
      return nil
    @arity = args.size
    @d = Q_ONE
    if !matches?(body.a.b, functions, args, parameter)
      return nil
    certificate = SquareCertificate.new(@probe, @ty)
    if certificate.cost(body.b, 1) > 128
      return nil
    @ctx = certificate.initialize_search()
    args.each -> (arg) @ctx.atom(arg)
    poly = ring_norm(body.b, @ty.name, @ctx)
    # An extra atom (including a parameter or a nested application)
    # cannot be printed as one of this lambda's arguments.
    poly.each -> (id, _q)
      mono = @ctx.monos[id]
      i = 0
      while i < mono.size
        if mono[i] > @arity
          return nil
        i += 2
    if @arity == 1 && functions.size == 2
      if parameter != nil
        # For an even quartic, the roots in x² determine the
        # imaginary axes. Derive d from the smaller squared height.
        d = quartic_extension(poly)
        if d != nil
          @d = [d, 1]
      pair = norm_factors(poly, args[0])
      if pair != nil
        return script(pair, parameter == nil ? [] : [@d[0].to_s])
    rows = certificate.witness_rows(poly, functions.size)
    if rows == nil || rows.size > functions.size
      return nil
    choices = []
    if parameter != nil
      # Complete the square. If the second pivot is r, write r=d*s²
      # and absorb s in the second coordinate.
      if rows.size == 2 && square_root(rows[0][0]) == nil
        rows = rows.reverse
      @d = rows.size < 2 ? Q_ONE : [square_class(rows[1][0]), 1]
      choices.push(@d[0].to_s)
    coords = []
    rows.each -> (row)
      weight = coords.size == 1 ? q_div(row[0], @d) : row[0]
      scale = square_root(weight)
      if scale == nil
        return nil
      coords.push(poly_scale(row[1], scale))
    while coords.size < functions.size
      coords.push({})
    script(coords, choices)

  # q = (num * den) / den². Removing small square factors makes the
  # printed extension simpler. Full integer factorization is unnecessary.
  -> square_class(q)
    d = zmul(q[0], q[1])
    i = 2
    while i <= 32 && i*i <= d
      if d % (i*i) == 0
        d /= i*i
      else
        i += 1
    d

  -> quartic_extension(poly)
    a = poly[@ctx.intern_mono([1, 4])]
    b = poly[@ctx.intern_mono([1, 2])]
    c = poly[0]
    if poly.size != 3 || a == nil || b == nil || c == nil || a[0] <= 0 || b[0] <= 0 || c[0] <= 0
      return nil
    root = square_root(q_sub(q_mul(b, b), q_mul([4, 1], q_mul(a, c))))
    if root == nil
      return nil
    square_class(q_div(q_sub(b, root), q_add(a, a)))

  -> matches?(lhs, functions, args, parameter)
    i = functions.size - 1
    while i >= 0
      term = lhs
      if i > 0
        if binop_opcode(lhs) != OP_ADD
          return false
        term = lhs.b
        lhs = lhs.a.b
      if i == 1 && binop_opcode(term) == OP_MUL
        k = term.a.b
        if parameter != nil
          if !tm_eq(parameter, k)
            return false
        elsif k.tag == :lit && k.val[0] > 0
          @d = k.val
        else
          return false
        term = term.b
      elsif i == 1 && parameter != nil
        return false
      if binop_opcode(term) != OP_POW || !tm_eq(term.b, mk_nat(2))
        return false
      app = strip_app(term.a.b)
      if !tm_eq(app[0], functions[i]) || app[1].size != args.size
        return false
      args.each_with_index -> (arg, j)
        if !tm_eq(arg, app[1][j])
          return false
      i -= 1
    true

  -> square_root(q)
    if q[0] < 0
      return nil
    r = q_make(q[0].isqrt, q[1].isqrt)
    q_mul(r, r) == q ? r : nil

  # Exact division by (x-a)^2 + d*b^2. Real roots (b = 0) must
  # occur in pairs. A conjugate pair gives one norm factor.
  -> divide(p, a, b)
    linear = [-2*a, 1]
    constant = q_add([a*a, 1], q_mul(@d, [b*b, 1]))
    r = p.dup()
    i = r.size - 1
    while i >= 2
      r[i-1] = q_sub(r[i-1], q_mul(linear, r[i]))
      r[i-2] = q_sub(r[i-2], q_mul(constant, r[i]))
      i -= 1
    if !q_zero?(r[0]) || !q_zero?(r[1])
      return nil
    r[2...r.size]

  -> find_factor(p)
    [0, 1, -1, 2, -2, 3, -3, 4, -4].each -> (a)
      b = 0
      while b <= 4
        rest = divide(p, a, b)
        if rest != nil
          return [rest, a, b]
        b += 1
    nil

  -> norm_factors(poly, arg)
    degree = 0
    poly.each -> (id, _q)
      if id != 0 && @ctx.monos[id][1] > degree
        degree = @ctx.monos[id][1]
    if degree > 8 || degree % 2 != 0
      return nil
    p = [poly[0] || Q_ZERO]
    i = 1
    while i <= degree
      p.push(poly[@ctx.intern_mono([1, i])] || Q_ZERO)
      i += 1
    u = poly_const(Q_ONE)
    v = {}
    while p.size > 1
      factor = find_factor(p)
      if factor == nil
        return nil
      p = factor[0]
      x = poly_const([-factor[1], 1])
      x[@ctx.atom_mono(arg)] = Q_ONE
      b = [factor[2], 1]
      # Multiply (u + v√−d) by (x-a + b√−d), using (√−d)^2 = -d.
      real = poly_add(poly_mul(u, x, @ctx), poly_scale(v, q_neg(q_mul(@d, b))))
      v = poly_add(poly_mul(v, x, @ctx), poly_scale(u, b))
      u = real
    scale = square_root(p[0])
    if scale == nil
      return nil
    [poly_scale(u, scale), poly_scale(v, scale)]

  -> script(coords, choices)
    names = @vars[0...@arity].join(" ")
    coords.each -> (poly)
      terms = []
      poly.each -> (id, coeff)
        factors = []
        mono = @ctx.monos[id]
        i = 0
        while i < mono.size
          name = @vars[mono[i]-1]
          factors.push(mono[i+1] == 1 ? name : name + "^" + mono[i+1].to_s)
          i += 2
        if id == 0 || coeff != Q_ONE
          factors = ["(" + show_lit(mk_lit(coeff, @ty)) + ")"] + factors
        terms.push(factors.join("*"))
      choices.push("fun " + names + " => " + (terms.empty?() ? "0" : terms.join(" + ")))
    "use " + choices.join(", ")
