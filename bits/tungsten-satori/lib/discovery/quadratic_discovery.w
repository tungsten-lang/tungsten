# Recover a quadratic algebra from the span of two homogeneous forms.
# If the outputs measure (x + e*y)^k, the coefficient columns divided
# by binomial(k,j) are the same two measurements of 1,e,e²,...,e^k.
# The first independent pair supplies coordinates. Every later column
# must follow the same rule e² = s + t*e, including missing terms.
+ QuadraticPowerMap
  ro :x, :y, :degree, :s, :t, :target, :translation

  -> new(@g, @x, @y, @degree)
    @ctx = @g.ctx
    @translation = nil

  -> coordinates(a, b)
    [q_div(q_sub(q_mul(a, @v[1]), q_mul(b, @v[0])), @det),
      q_div(q_sub(q_mul(b, @u[0]), q_mul(a, @u[1])), @det)]

  -> fit(p, q)
    cols = []
    scale = 1
    j = 0
    while j <= @degree
      a = j == @degree ? 0 : @ctx.intern_mono([@x, @degree-j])
      b = j == 0 ? 0 : @ctx.intern_mono([@y, j])
      id = @ctx.mono_mul(a, b)
      cols.push([q_div(p[id] || Q_ZERO, [scale, 1]), q_div(q[id] || Q_ZERO, [scale, 1])])
      scale = scale * (@degree-j) / (j+1)
      j += 1
    @u = cols[0]
    @v = cols[1]
    @det = q_sub(q_mul(@u[0], @v[1]), q_mul(@u[1], @v[0]))
    if q_zero?(@det)
      return false
    square = coordinates(cols[2][0], cols[2][1])
    @s = square[0]
    @t = square[1]
    j = 3
    while j <= @degree
      2.times -> (i)
        if cols[j][i] != q_add(q_mul(@s, cols[j-2][i]), q_mul(@t, cols[j-1][i]))
          return false
      j += 1
    if !homogeneous?(p) || !homogeneous?(q)
      return translate(p, q)
    @target = coordinates(q_neg(p[0] || Q_ZERO), q_neg(q[0] || Q_ZERO))
    true

  -> homogeneous?(p)
    p.keys.all?(-> (id) id == 0 || @g.degree(id) == @degree)

  # The coefficient of x^(k-1) in a translated power determines k
  # times the offset in the inferred basis. Check ALL lower terms
  # before offering the shift. Re-enter the search in the new frame.
  -> translate(p, q)
    id = @ctx.intern_mono([@x, @degree-1])
    offset = coordinates(p[id] || Q_ZERO, q[id] || Q_ZERO)
    vars = @g.vars([@x, @y].max)
    rules = []
    [@x, @y].each_with_index -> (axis, i)
      if !q_zero?(offset[i])
        delta = q_mul(offset[i], [-1, @degree])
        vars[axis-1] = poly_add(vars[axis-1], poly_const(delta))
        rules.push([axis, vars[axis-1]])
    if rules.empty?() || !@g.subst([p, q], vars).all?(-> (poly) homogeneous?(poly))
      return false
    @translation = rules
    true

  # The other root of the defining equation is t-e. Multiplication by
  # that conjugate cancels the e component, even with zero divisors.
  -> conjugate(z)
    [q_add(z[0], q_mul(@t, z[1])), q_neg(z[1])]

  -> norm(z)
    bar = conjugate(z)
    q_add(q_mul(z[0], bar[0]), q_mul(@s, q_mul(z[1], bar[1])))

  -> norm_form()
    p = {@ctx.intern_mono([@x, 2]) => Q_ONE}
    if !q_zero?(@t)
      xy = @ctx.mono_mul(@ctx.intern_mono([@x, 1]), @ctx.intern_mono([@y, 1]))
      p[xy] = @t
    if !q_zero?(@s)
      p[@ctx.intern_mono([@y, 2])] = q_neg(@s)
    p

  # With N known, T_j = tr(z^j) obeys T_j = T*T_{j-1} - N*T_{j-2}.
  # Return the univariate constraint on T in ascending coefficient order.
  -> trace_equation(n)
    older = [[2, 1]]
    last = [Q_ZERO, Q_ONE]
    (@degree-1).times -> (_)
      row = [Q_ZERO] + last
      older.each_with_index -> (q, i) row[i] = q_sub(row[i], q_mul(n, q))
      older = last
      last = row
    last[0] = q_sub(last[0], q_add(@target[0], conjugate(@target)[0]))
    last

  -> recover_x(trace)
    rhs = poly_const(q_mul(trace, [1, 2]))
    if !q_zero?(@t)
      rhs[@ctx.intern_mono([@y, 1])] = q_mul(@t, [-1, 2])
    rhs

# Search pairs of scalar measurements. One component may depend on a
# single axis in a degenerate algebra. If the first basis vector is a
# zero divisor, the opposite order may still give independent columns.
-> quadratic_power_maps(g, rows)
  previous = []
  out = []
  rows.each -> (p)
    axes = []
    degree = 0
    p.each -> (id, _)
      m = g.ctx.monos[id]
      i = 0
      while i < m.size
        if !axes.include?(m[i])
          axes.push(m[i])
        i += 2
      degree = [degree, g.degree(id)].max
    if axes.size > 2 || degree < 2 || degree > 6
      next
    previous.each -> (other)
      if degree != other[0]
        next
      pair = (axes + other[1]).uniq.sort
      if pair.size != 2
        next
      model = QuadraticPowerMap.new(g, pair[0], pair[1], degree)
      if !model.fit(p, other[2])
        model = QuadraticPowerMap.new(g, pair[1], pair[0], degree)
        if !model.fit(p, other[2])
          next
      out.push(model)
      if out.size >= 4
        return out
    previous.push([degree, axes, p])
  out

# An application to a bilinear pair can specify a product without
# naming an algebra. Solve for the identity on both sides, then take
# the determinant and adjugate of multiplication in those coordinates.
+ QuadraticLawWitness
  ro :ctx

  -> new(@ty, @functions)
    @budget = [512]

  -> find(body, axes)
    if binop_opcode(body) == OP_AND
      return find(body.a.b, axes) || find(body.b, axes)
    binder = dest_unop_op(body, OP_ALL)
    if binder != nil && binder.tag == :lam && axes.size < 4 && ty_eq(binder.ty, @ty)
      opened = dest_lam_fresh(binder, @functions + axes)
      return find(opened[1], axes + [opened[0]])
    if axes.size != 4 || binop_opcode(body) != OP_EQ
      return nil
    [body.a.b, body.b].each -> (side)
      app = strip_app(side)
      if app[1].size != 2 || !@functions.any?(-> (f) tm_eq(f, app[0]))
        next
      @ctx = RingCtx.new(@ty.name)
      axes.each -> (axis) @ctx.atom(axis)
      law = app[1].map -> (arg)
        recurrence_ring_cost(arg, @ty.name, @budget, 4, 64)
        ring_norm(arg, @ty.name, @ctx)
      g = ActionGrammar.new(2, @ctx)
      product = ActionStructure.new(g, "product", [], [], law, g.zero(2))
      unit = product.bilinear_unit(law)
      if unit != nil
        model = ActionStructure.new(g, "product", [], [], law, unit)
        return model.quadratic()
    nil
