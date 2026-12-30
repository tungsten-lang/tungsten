# Each proposal is elaborated again in the original goal.
COORDINATE_NAMES = ["x", "y", "z", "w", "v", "u", "s", "t"]

-> discovery_lambda(body, arity)
  "fun " + COORDINATE_NAMES[0...arity].join(" ") + " => " + body

-> discovery_expression(poly, ctx, ty, arity)
  discovery_named_expression(poly, ctx, ty, COORDINATE_NAMES[0...arity])

-> discovery_named_expression(poly, ctx, ty, names)
  terms = []
  poly.each -> (id, coeff)
    factors = []
    mono = ctx.monos[id]
    i = 0
    while i < mono.size
      if mono[i] > names.size
        raise "unexpected atom in coordinate"
      name = names[mono[i]-1]
      factors.push(mono[i+1] == 1 ? name : name + "^" + mono[i+1].to_s)
      i += 2
    if id == 0 || coeff != Q_ONE
      factors = ["(" + show_lit(mk_lit(coeff, ty)) + ")"] + factors
    terms.push(factors.join("*"))
  terms.empty?() ? "0" : terms.join(" + ")

-> discovery_function(poly, ctx, ty, arity)
  discovery_lambda(discovery_expression(poly, ctx, ty, arity), arity)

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

  # If the last argument has prescribed polynomial roots for every
  # choice of the other arguments, try their monic product. Distinct
  # equations can describe the same root. Normalization and any extra
  # conditions remain obligations for the ordinary checker.
  -> from_roots(ex)
    opened = dest_lam_fresh(ex, [])
    f = opened[0]
    body = opened[1]
    if binop_opcode(body) == OP_AND
      body = body.a.b
    axes = []
    while axes.size < IDEAL_MAX_AXES - 1
      binder = dest_unop_op(body, OP_ALL)
      if binder == nil || binder.tag != :lam
        break
      opened = dest_lam_fresh(binder, [f] + axes)
      axes.push(opened[0])
      body = opened[1]
    if axes.empty?() || binop_opcode(body) != OP_AND
      return nil
    @ty = axes[0].ty
    if !["rat", "real"].include?(@ty.name) || !axes.all?(-> (x) ty_eq(x.ty, @ty)) ||
        !ty_eq(f.ty, ty_funs(axes.map(-> (x) x.ty) + [@ty], @ty))
      return nil
    @arity = axes.size
    @order = PolynomialReduction.new(@ty)
    @ctx = @order.ctx
    axes.each -> (x) @ctx.atom(x)
    prefix = mk_apps(f, axes)
    roots = []
    pending = [body]
    while !pending.empty?()
      eq = pending.pop
      if binop_opcode(eq) == OP_AND
        pending.push(eq.b)
        pending.push(eq.a.b)
      elsif binop_opcode(eq) == OP_EQ
        call = eq.a.b
        other = eq.b
        if call.tag != :app || !tm_eq(call.a, prefix)
          call = eq.b
          other = eq.a.b
        if call.tag == :app && tm_eq(call.a, prefix) && other.tag == :lit && q_zero?(other.val)
          root = polynomial(call.b)
          if !roots.any?(-> (p) poly_eq?(root, p))
            roots.push(root)
    if roots.size < 2 || roots.size > 8
      return nil
    variable = {@ctx.intern_mono([@arity+1, 1]) => Q_ONE}
    product = poly_const(Q_ONE)
    roots.each -> (root)
      product = multiply(product, poly_add(variable, poly_scale(root, Q_NEG_ONE)))
    "use " + discovery_function(product, @ctx, @ty, @arity+1)

  -> synthesize(ex)
    unknowns = []
    body = nil
    # One generator, one inverse per axis and a matrix of cofactors.
    capacity = 1 + IDEAL_MAX_AXES * (1 + IDEAL_MAX_EQUATIONS)
    while ex != nil && ex.tag == :lam && unknowns.size < capacity
      opened = dest_lam_fresh(ex, unknowns)
      unknowns.push(opened[0])
      body = opened[1]
      ex = dest_unop_op(body, OP_EX)
    if unknowns.empty?()
      return nil
    guard = nil
    if binop_opcode(body) == OP_AND
      guard = body.b
      body = body.a.b
    axes = []
    binder = dest_unop_op(body, OP_ALL)
    limit = unknowns.size == 1 ? DIVISION_MAX_AXES : IDEAL_MAX_AXES
    while binder != nil && binder.tag == :lam && axes.size < limit
      opened = dest_lam_fresh(binder, unknowns + axes)
      axes.push(opened[0])
      body = opened[1]
      binder = dest_unop_op(body, OP_ALL)
    if axes.empty?()
      return nil
    @ty = axes[0].ty
    if !["rat", "real"].include?(@ty.name) || !axes.all?(-> (x) ty_eq(x.ty, @ty))
      return nil
    @order = PolynomialReduction.new(@ty)
    @ctx = @order.ctx
    if unknowns.size == 1
      return multiplier(body, unknowns[0], axes)
    axes.each -> (arg) @ctx.atom(arg)
    @arity = axes.size
    if binop_opcode(body) == OP_AND && @arity >= 2
      return coordinates(body, unknowns, axes, guard)
    if binop_opcode(body) != OP_EQ || !ty_eq(type_of(body.b), @ty)
      return nil
    lhs = body.a.b
    rhs = body.b
    unary = ty_fun(@ty, @ty)
    if unknowns.size == 2 && ty_eq(unknowns[0].ty, @ty) && ty_eq(unknowns[1].ty, unary) &&
        lhs.tag == :app && tm_eq(lhs.a, unknowns[1])
      step = centered(lhs.b, unknowns[0], axes, polynomial(rhs))
      return step == nil ? nil : [step]
    # Direct ideal membership: the only unknowns are the multipliers.
    if @arity > 1 && ty_eq(unknowns[0].ty, ty_funs(axes.map(-> (x) x.ty), @ty))
      divisors = relations(rhs, unknowns, axes)
      if divisors == nil
        return nil
      factors = ExtensionWitness.new(@order, @ty, @arity, divisors).cofactors(polynomial(lhs))
      return factors == nil ? nil : ["use " + factors.join(", ")]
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
    divisors = relations(rhs, unknowns[1...unknowns.size], axes)
    if divisors == nil
      return nil
    desired = target == nil ? nil : polynomial(target)
    extension = ExtensionWitness.new(@order, @ty, @arity, divisors)
    if parameter == nil
      step = extension.synthesize(polynomial(lhs.b), desired)
      return step == nil ? nil : [step]
    if desired == nil || !tm_free_in?(parameter, lhs.b)
      return nil
    # Separate the coefficient parameter from the quotient variables.
    param = @ctx.atom(parameter)
    family = [{}]
    polynomial(lhs.b, 1).each -> (id, q)
      mono = @ctx.monos[id]
      degree = 0
      if !mono.empty?() && mono[mono.size-2] == param
        degree = mono.last
        if degree > 2
          return nil
        id = @ctx.intern_mono(mono[0...mono.size-2])
      while family.size <= degree
        family.push({})
      family[degree][id] = q
    scalar = nil
    if guard != nil && binop_opcode(guard) == OP_EQ
      term = nil
      if tm_eq(guard.a.b, parameter)
        term = guard.b
      elsif tm_eq(guard.b, parameter)
        term = guard.a.b
      if term != nil && term.cl
        value = polynomial(term)
        if @order.leading(value) == 0
          scalar = value[0] || Q_ZERO
    extension.parameterized(family, desired, scalar)

  # A free generator h and one inverse polynomial per coordinate,
  # each with its own row of cofactors for the same ideal.
  -> coordinates(body, unknowns, axes, guard)
    width = (unknowns.size - 1 - @arity) / @arity
    if width < 1 || width > IDEAL_MAX_EQUATIONS || unknowns.size != 1 + @arity * (1 + width)
      return nil
    h = mk_apps(unknowns[0], axes)
    divisors = nil
    targets = []
    i = 0
    while i < @arity
      eq = body
      if i < @arity - 1
        if binop_opcode(body) != OP_AND
          return nil
        eq = body.a.b
        body = body.b
      if binop_opcode(eq) != OP_EQ || binop_opcode(eq.a.b) != OP_SUB ||
          !tm_eq(eq.a.b.b, axes[i]) || !tm_eq(eq.a.b.a.b, mk_app(unknowns[i+1], h))
        return nil
      offset = 1 + @arity + i * width
      row = relations(eq.b, unknowns[offset...offset+width], axes)
      if row == nil || (divisors != nil && row != divisors)
        return nil
      divisors = row
      targets.push(polynomial(axes[i]))
      i += 1
    extension = ExtensionWitness.new(@order, @ty, @arity, divisors)
    samples = []
    if guard != nil
      collect_samples(guard, unknowns[0], samples)
    extension.primitive(targets, samples)

  # Closed point values restrict the search space for the generator.
  # Other side conditions are left for the proof frontier.
  -> collect_samples(guard, h, samples)
    if binop_opcode(guard) == OP_AND
      collect_samples(guard.a.b, h, samples)
      collect_samples(guard.b, h, samples)
    elsif binop_opcode(guard) == OP_EQ
      lhs = guard.a.b
      rhs = guard.b
      if rhs.tag == :app && tm_eq(spine_head(rhs), h)
        lhs = guard.b
        rhs = guard.a.b
      call = strip_app(lhs)
      if tm_eq(call[0], h) && call[1].size == @arity && rhs.cl && call[1].all?(-> (x) x.cl)
        begin
          values = (call[1] + [rhs]).map -> (x)
            p = polynomial(x)
            if @order.leading(p) != 0
              return
            p[0] || Q_ZERO
          samples.push([values[0...@arity], values.last])
        rescue unsupported
          return

  # A factor may have to be independent of some universal parameters.
  # Put just its permitted arguments first, in application order. After
  # division the printer rejects any surviving dependence on other axes.
  -> multiplier(eq, f, axes)
    if binop_opcode(eq) != OP_EQ || !ty_eq(type_of(eq.b), @ty)
      return nil
    side = eq.b
    target = eq.a.b
    if !tm_free_in?(f, side)
      side = eq.a.b
      target = eq.b
    if binop_opcode(side) != OP_MUL || tm_free_in?(f, target)
      return nil
    factor = side.a.b
    divisor = side.b
    if !tm_eq(spine_head(factor), f)
      factor = side.b
      divisor = side.a.b
    call = strip_app(factor)
    if !tm_eq(call[0], f) || call[1].empty?() || call[1].size > COORDINATE_NAMES.size || tm_free_in?(f, divisor)
      return nil
    call[1].each_with_index -> (arg, i)
      if !axes.any?(-> (v) tm_eq(v, arg)) || @ctx.atom(arg) != i+1
        return nil
    axes.each -> (arg) @ctx.atom(arg)
    @arity = axes.size
    denominator = polynomial(divisor)
    if @order.leading(denominator) == 0
      return nil
    ideal = PolynomialIdeal.new(@order, @arity, [denominator])
    result = ideal.divide(polynomial(target))
    if !result[0].empty?()
      return nil
    ["use " + discovery_function(result[1][0], @ctx, @ty, call[1].size)]

  # Index the equations by their witness binders. Summands may be
  # permuted or regrouped, and either factor can be the unknown.
  -> relations(rhs, multipliers, axes)
    if multipliers.size > IDEAL_MAX_EQUATIONS
      return nil
    calls = multipliers.map -> (f) mk_apps(f, axes)
    divisors = multipliers.map -> (_f) nil
    if !collect_relations(rhs, calls, divisors, Q_ONE, multipliers.size) || divisors.include?(nil)
      return nil
    divisors

  -> collect_relations(term, calls, divisors, sign, depth)
    op = binop_opcode(term)
    if depth > 1 && (op == OP_ADD || op == OP_SUB)
      right = op == OP_SUB ? q_neg(sign) : sign
      return collect_relations(term.a.b, calls, divisors, sign, depth-1) &&
        collect_relations(term.b, calls, divisors, right, depth-1)
    if op != OP_MUL
      return false
    i = 0
    while i < calls.size
      call = calls[i]
      if divisors[i] == nil && (tm_eq(term.a.b, call) || tm_eq(term.b, call))
        factor = tm_eq(term.a.b, call) ? term.b : term.a.b
        divisors[i] = poly_scale(polynomial(factor), sign)
        return true
      i += 1
    false

  -> polynomial(t, extra = 0)
    recurrence_ring_cost(t, @ty.name, [192], QUOTIENT_MAX_DIMENSION, 192)
    p = ring_norm(t, @ty.name, @ctx)
    p.each -> (id, _q)
      m = @ctx.monos[id]
      i = 0
      while i < m.size
        if m[i] > @arity + extra || m[i+1] > QUOTIENT_MAX_DIMENSION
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

  # Let DETOUR choose among the admissible degrees and origins. A
  # short composition can still lose if a side condition fails.
  -> decompose(p)
    choices = []
    k = 2
    while k <= 8
      begin
        pair = components(p, k, @arity > 1)
      rescue limit
        # A later degree can exhaust the shared expansion budget.
        break
      if pair != nil
        choices.push(composition(pair[0], pair[1]))
        if pair[0][k-1] != nil
          shifted = translate(pair[0], k, 1)
          g = poly_add(pair[1], poly_const(q_neg(shifted[0])))
          choices.push(composition(shifted[1], g))
      k += 1
    choices

  -> composition(f, g)
    "use " + discovery_univariate(f, @ctx, @ty) + ", " + discovery_function(g, @ctx, @ty, @arity)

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

# Discover polynomials in observed coordinates without a prescribed basis.
# Each pivot keeps a polynomial in the original variables AND its expression
# in the observed coordinates. A zero remainder gives a candidate function.
+ CoordinateSpan < CoordinateWitness
  -> new()
    @fuel = 16384

  -> cancel(row, expr, pivots)
    while !row.empty?()
      id = @order.leading(row)
      pivot = pivots[id]
      if pivot == nil
        break
      @fuel -= pivot[0].size + pivot[1].size
      if @fuel < 0
        raise "coordinate elimination limit"
      ratio = q_neg(row[id])
      poly_add_scaled!(row, pivot[0], ratio)
      poly_add_scaled!(expr, pivot[1], ratio)

  -> insert(row, expr, pivots)
    cancel(row, expr, pivots)
    if row.empty?()
      return nil
    lead = @order.leading(row)
    factor = q_div(Q_ONE, row[lead])
    pivots[lead] = [poly_scale(row, factor), poly_scale(expr, factor)]
    pivots[lead][0]

  # Expand in total degree. A dependent product and all its multiples
  # are redundant. Check each output against the same growing basis.
  -> express(inputs, targets)
    pivots = {}
    rows = []
    expressions = []
    targets.each -> (p)
      rows.push(p.dup())
      expressions.push({})
    level = [[poly_const(Q_ONE), 0, 0]]
    degree = 0
    while !level.empty?() && degree <= 8 && pivots.size < 96
      children = []
      level.each -> (entry)
        if insert(entry[0].dup(), {entry[1] => Q_ONE}, pivots) == nil
          next
        rows.each_with_index -> (r, j) cancel(r, expressions[j], pivots)
        if rows.all?(-> (r) r.empty?())
          return expressions.map(-> (p) poly_scale(p, Q_NEG_ONE))
        if pivots.size >= 96
          return nil
        if degree == 8
          next
        j = entry[2]
        while j < inputs.size
          p = multiply(entry[0], inputs[j])
          mono = @ctx.mono_mul(entry[1], @ctx.intern_mono([j+1, 1]))
          children.push([p, mono, j])
          j += 1
      level = children
      degree += 1
    nil

  -> propose(ex)
    fs = []
    body = nil
    while ex != nil && ex.tag == :lam && ex.ty.fun?() && fs.size < 5
      opened = dest_lam_fresh(ex, fs)
      fs.push(opened[0])
      body = opened[1]
      ex = dest_unop_op(body, OP_EX)
    if ex != nil || fs.empty?()
      return []
    if binop_opcode(body) == OP_AND && dest_unop_op(body.a.b, OP_ALL) != nil
      body = body.a.b
    axes = []
    @ty = fs[0].ty.dom
    if !["rat", "real"].include?(@ty.name)
      return []
    q = dest_unop_op(body, OP_ALL)
    while q != nil && q.tag == :lam && ty_eq(q.ty, @ty) && axes.size < 6
      pair = dest_lam_fresh(q, fs + axes)
      axes.push(pair[0])
      body = pair[1]
      q = dest_unop_op(body, OP_ALL)
    if axes.empty?() || q != nil
      return []
    @arity = axes.size
    @order = PolynomialReduction.new(@ty)
    @ctx = @order.ctx
    axes.each -> (x) @ctx.atom(x)
    if fs.size == 1 && binop_opcode(body) == OP_EQ
      sides = [body.a.b, body.b]
      sides.each_with_index -> (call, i)
        app = strip_app(call)
        args = app[1]
        if tm_eq(app[0], fs[0]) && !args.empty?() && args.size <= 4 &&
            ty_eq(fs[0].ty, ty_funs(Array.new(args.size, @ty), @ty))
          inputs = args.map -> (a) polynomial(a)
          solution = express(inputs, [polynomial(sides[1-i])])
          if solution != nil
            return ["use " + discovery_function(solution[0], @ctx, @ty, args.size)]
      return []
    if fs.size < 3
      return []
    shared(fs, axes, body)

  # Several outputs may be functions of one hidden coordinate. Recover
  # candidates from individual perfect compositions and from cancellations
  # between observables, then require every output to factor through it.
  -> shared(fs, axes, body)
    targets = {}
    inner = nil
    (fs.size-1).times -> (i)
      eq = body
      if i+2 < fs.size
        if binop_opcode(eq) != OP_AND
          return []
        eq = body.a.b
        body = body.b
      if binop_opcode(eq) != OP_EQ || !ty_eq(type_of(eq.b), @ty)
        return []
      match = false
      sides = [eq.a.b, eq.b]
      sides.each_with_index -> (call, j)
        if match || call.tag != :app || call.a.tag != :var || !fs.any?(-> (f) tm_eq(f, call.a))
          next
        hx = strip_app(call.b)
        h = hx[0]
        if !fs.any?(-> (f) tm_eq(f, h)) || hx[1].size != @arity ||
            (inner != nil && !tm_eq(h, inner)) || tm_eq(h, call.a) || targets[call.a.vkey] != nil
          next
        hx[1].each_with_index -> (x, k)
          if !tm_eq(x, axes[k])
            return []
        inner = h
        targets[call.a.vkey] = polynomial(sides[1-j])
        match = true
      if !match
        return []
    outer = fs.select -> (f) !tm_eq(f, inner)
    polys = outer.map -> (f) targets[f.vkey]
    if polys.include?(nil)
      return []
    pivots = {}
    candidates = []
    polys.each -> (p)
      row = p.dup()
      row.delete(0)
      g = insert(row, {}, pivots)
      if g != nil
        candidates.push(g)
    roots = []
    candidates.each -> (p)
      k = 2
      while k <= 8
        pair = components(p, k, true)
        if pair != nil
          roots.push(pair[1])
        k += 1
    (roots + candidates.reverse).uniq.each -> (g)
      answer = express([g], polys)
      if answer == nil
        next
      by_name = {inner.vkey => discovery_function(g, @ctx, @ty, @arity)}
      outer.each_with_index -> (f, i)
        by_name[f.vkey] = discovery_function(answer[i], @ctx, @ty, 1)
      values = fs.map -> (f) by_name[f.vkey]
      return ["use " + values.join(", ")]
    []
