# Discover a polynomial chart, then a norm-composing multiplication.
# A state records the residual form and occupied axes of the current
# algebra. Pivot order affects both the chart and the needed extension.
+ FormState
  ro :poly, :remaining, :weights, :used

  -> new(@poly, @remaining, @weights, @used)
    nil

+ FormPivot
  ro :axis, :slot, :scale, :shift, :child, :shear

  -> new(@axis, @slot, @scale, @shift, @child, @shear)
    nil

-> form_square_root(q)
  if q[0] <= 0
    return nil
  r = q_make(q[0].isqrt, q[1].isqrt)
  q_mul(r, r) == q ? r : nil

+ FormSearch
  ro :frontier

  -> new(@g)
    @states = []
    @index = {}
    @moves = []
    @tables = {}
    @frontier = DiscoveryFrontier.new(self)

  # F = a*x^2 + b*x + c. The new coordinate is x+b/(2a).
  # Recurse on c-b^2/(4a), which has one fewer variable.
  -> peel(state, axis, shear = nil)
    square = @g.ctx.intern_mono([axis, 2])
    a = state.poly[square]
    if a == nil
      return nil
    linear = {}
    rest = {}
    state.poly.each -> (id, q)
      if id == square
        next
      m = @g.ctx.monos[id]
      i = 0
      while i < m.size && m[i] < axis
        i += 2
      if i < m.size && m[i] == axis
        if m[i+1] != 1
          return nil
        linear[@g.ctx.intern_mono(m[0...i] + m[i+2...m.size])] = q
      else
        rest[id] = q
    if linear.size > 16
      return nil
    shift = poly_scale(linear, q_div([1, 2], a))
    poly_add_scaled!(rest, poly_mul(shift, shift, @g.ctx), q_neg(a))
    if rest.size > 128
      return nil
    placement = place(state, a)
    if placement == nil
      return nil
    slot = placement[0]
    child = FormState.new(rest, state.remaining ^ (1 << (axis-1)), placement[2], state.used | (1 << slot))
    FormPivot.new(axis, slot, placement[1], shift, child, shear)

  # Reuse a free coordinate up to a rational square. Otherwise adjoin
  # a generator of norm a, together with its products with EVERY old
  # basis vector. The old subspace and its norm remain unchanged.
  -> place(state, a)
    weights = state.weights
    weights.each_with_index -> (w, i)
      if (state.used & (1 << i)) == 0
        scale = form_square_root(q_div(a, w))
        if scale != nil
          return [i, scale, weights]
    if weights.size >= 8
      return nil
    scale = form_square_root(a) || Q_ONE
    generator = q_div(a, q_mul(scale, scale))
    extra = weights.map -> (w) q_mul(w, generator)
    [weights.size, scale, weights + extra]

  -> same_goal?(a, b)
    tm_eq(a.concl, b.concl)

  -> goal(state)
    key = state.remaining.to_s + ":" + state.used.to_s + ":" + state.weights.to_s + ":" + poly_key(state.poly)
    if @index[key] == nil
      @index[key] = @states.size
      @states.push(state)
    Goal.new([], [], mk_nat(@index[key]))

  -> offer(out, state, pivot)
    if pivot == nil
      return
    if @moves.size >= 4096
      raise "form: pivot budget"
    # Width dominates the number of terms in all eight shifts.
    width = pivot.child.weights.size - state.weights.size
    cost = 1 + 256*width + pivot.shift.size + (pivot.scale == Q_ONE ? 0 : 1)
    out.push([@moves.size.to_s, cost])
    @moves.push(pivot)

  # A residual such as b*x*y has no square to complete. Substituting
  # y = u + x/b creates a unit pivot. Record the shear so the chart
  # and its inverse can be reconstructed through the recursive steps.
  -> mixed(out, state)
    state.poly.each -> (id, q)
      m = @g.ctx.monos[id]
      if m.size != 4 || m[1] != 1 || m[3] != 1
        next
      i = m[0]
      j = m[2]
      if state.poly.has_key?(@g.ctx.intern_mono([i, 2])) || state.poly.has_key?(@g.ctx.intern_mono([j, 2]))
        next
      frame = @g.vars(@g.dim)
      scale = q_div(Q_ONE, q)
      frame[j-1] = poly_add(frame[j-1], poly_scale(frame[i-1], scale))
      poly = @g.subst([state.poly], frame)[0]
      transformed = FormState.new(poly, state.remaining, state.weights, state.used)
      offer(out, state, peel(transformed, i, [j-1, scale]))

  -> offers(goal, unfolds)
    state = @states[goal.concl.val]
    if state.remaining == 0
      return state.poly.empty?() ? [["close", 1]] : []
    out = []
    @g.dim.times -> (i)
      if (state.remaining & (1 << i)) == 0
        next
      offer(out, state, peel(state, i+1))
    if out.empty?()
      mixed(out, state)
    out

  -> try_step(node, step)
    if step == "close"
      weights = @states[node.concl.val].weights
      key = weights.to_s
      if @tables[key] == nil
        @tables[key] = FormProduct.new(weights)
      if !@tables[key].solve()
        return nil
      return [[], []]
    pivot = @moves[step.to_i]
    [[pivot], [goal(pivot.child)]]

  # Preserve the input ordering when the original diagonal itself
  # admits a table. A successful full chart uses the fewest possible
  # axes among the search's injective coordinate placements.
  -> direct(poly)
    if poly.size != @g.dim
      return nil
    weights = []
    pivots = []
    @g.dim.times -> (i)
      w = poly[@g.ctx.intern_mono([i+1, 2])]
      if w == nil
        return nil
      weights.push(w)
      pivots.push(FormPivot.new(i+1, i, Q_ONE, {}, nil, nil))
    algebra = FormProduct.new(weights)
    if algebra.solve()
      return FormChart.new(@g, pivots, algebra)
    nil

  -> discover(poly)
    if poly.empty?() || poly.size > 128
      return nil
    poly.each -> (id, _)
      m = @g.ctx.monos[id]
      if (!m.empty?() && m[m.size-2] > @g.dim) || @g.degree(id) > 12
        return nil
    native = direct(poly)
    if native != nil
      return native
    start = FormState.new(poly, (1 << @g.dim)-1, [Q_ONE], 0)
    pivots = @frontier.solve(goal(start))
    if pivots == nil
      return nil
    state = pivots[pivots.size-1].child
    FormChart.new(@g, pivots, @tables[state.weights.to_s])

# Learn the support as well as the scale of each basis product. For a
# diagonal nondegenerate norm, single-axis products must permute axes in
# every row and column (compare the mixed terms along one fixed input).
# Comparing a row with the unit row forces that permutation to be an
# involution. Other row pairs must cancel on the same two columns.
+ FormProduct
  ro :weights, :table, :slots, :n

  -> new(@weights)
    @n = @weights.size
    @table = [Array.new(@n, Q_ONE)]
    @slots = [[]]
    @n.times -> (i)
      @slots[0].push(i)
      if i > 0
        @table.push([Q_ONE])
        @slots.push([i])
    @fuel = 8192
    @solved = nil

  # If (i,j) and (k,l) share output s, then (i,l) and (k,j)
  # must share another output t. Look up l in the completed row k.
  -> compatible(i, j, s, value)
    i.times -> (k)
      l = @slots[k][s]
      t = @slots[k][j]
      if l == j
        return false
      if l < j
        if @slots[i][l] != t
          return false
        a = q_mul(@weights[s], q_mul(value, @table[k][l]))
        b = q_mul(@weights[t], q_mul(@table[i][l], @table[k][j]))
        if a != q_neg(b)
          return false
      elsif @slots[i].include?(t)
        return false
    true

  -> fill(i, j)
    if i >= @n
      return true
    if j >= @n
      return fill(i+1, 1)
    @fuel -= 1
    if @fuel < 0
      return false
    target = q_mul(@weights[i], @weights[j])
    @n.times -> (s)
      if @slots[i].include?(s)
        next
      magnitude = form_square_root(q_div(target, @weights[s]))
      if magnitude == nil
        next
      [magnitude, q_neg(magnitude)].each -> (value)
        if compatible(i, j, s, value)
          @slots[i].push(s)
          @table[i].push(value)
          if fill(i, j+1)
            return true
          @table[i].pop()
          @slots[i].pop()
    false

  -> solve()
    if @solved == nil
      @solved = @n > 0 && @n <= 8 && @weights[0] == Q_ONE &&
        !@weights.any?(-> (w) q_zero?(w)) && fill(1, 1)
    @solved

  -> terms(i, j)
    {@slots[i][j] => @table[i][j]}

  -> product(g, a, b)
    out = g.zero(@n)
    @n.times -> (i)
      @n.times -> (j)
        if !a[i].empty?() && !b[j].empty?()
          if a[i].size*b[j].size > 256
            raise "form: product budget"
          poly_add_scaled!(out[@slots[i][j]], poly_mul(a[i], b[j], g.ctx), @table[i][j])
    out

  -> discrepancy()
    @n.times -> (i)
      @n.times -> (j)
        @n.times -> (k)
          ij = @slots[i][j]
          jk = @slots[j][k]
          l = q_mul(@table[i][j], @table[ij][k])
          r = @slots[ij][k] == @slots[i][jk] ? q_mul(@table[j][k], @table[i][jk]) : Q_ZERO
          if l != r
            return [i, j, k, @slots[ij][k], q_sub(l, r)]
    nil

+ FormChart
  ro :pivots, :algebra, :encode, :decode, :folded, :norm, :mul, :conj

  -> new(@g, @pivots, @algebra)
    n = @algebra.n
    @encode = @g.zero(n)
    @decode = @g.zero(@g.dim)
    @folded = @g.zero(n)
    x = @g.vars(@g.dim)
    p = @g.vars(n)
    @pivots.each -> (v)
      if v.shear != nil
        j = v.shear[0]
        x[j] = poly_add(x[j], poly_scale(x[v.axis-1], q_neg(v.shear[1])))
      shift = @g.subst([v.shift], x)[0]
      @encode[v.slot] = poly_scale(poly_add(x[v.axis-1], shift), v.scale)
    i = @pivots.size - 1
    while i >= 0
      v = @pivots[i]
      shift = @g.subst([v.shift], @decode)[0]
      @folded[v.slot] = shift
      @decode[v.axis-1] = poly_add(poly_scale(p[v.slot], q_div(Q_ONE, v.scale)), poly_scale(shift, Q_NEG_ONE))
      if v.shear != nil
        j = v.shear[0]
        @decode[j] = poly_add(@decode[j], poly_scale(@decode[v.axis-1], v.shear[1]))
      i -= 1
    @norm = {}
    @conj = []
    n.times -> (j)
      @norm[@g.ctx.intern_mono([j+1, 2])] = @algebra.weights[j]
      @conj.push(poly_scale(p[j], j == 0 ? Q_ONE : Q_NEG_ONE))
    @mul = @algebra.product(@g, p, @g.vars(n, n))

  -> pair()
    a = @encode
    b = @g.subst(@encode, @g.vars(@g.dim, @g.dim))
    @algebra.product(@g, a, b)

# Check the chart and product in the ordinary prover. A lifted product
# need not land in the image of the input coordinates.
+ FormCertificate < PolynomialCertificate
  -> new(@name, @g, @chart, @ty)
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @a = @chart.algebra
    @n = @a.n
    @lines = []
    @functions = {"input" => [@name]}
    @x = binders("x", @g.dim)
    @y = binders("y", @g.dim)
    @p = binders("p", @n)
    @q = binders("q", @n)
    @r = binders("r", @n)

  # A local variable must not shadow the scalar definition used by
  # embed, compose and the transported action.
  -> binders(prefix, n)
    names = labels(prefix, n)
    names.include?(@name) ? labels(prefix + "v", n) : names

  -> basis(i)
    out = Array.new(@n, "0")
    out[i] = "1"
    out

  -> size_of(p)
    cost = 0
    p.each -> (id, _) cost += 1 + @g.degree(id)
    cost

  # Fold a shift back into earlier productions when it shortens the
  # expression. The inverse chart substitutes only already solved axes.
  -> encoders()
    names = labels(@name + ".encode", @n)
    @functions["encode"] = names
    calls = call("encode", @x)
    exprs = Array.new(@n, "0")
    order = []
    sheared = @chart.pivots.any?(-> (v) v.shear != nil)
    i = @chart.pivots.size-1
    while i >= 0
      pivot = @chart.pivots[i]
      slot = pivot.slot
      order.push(slot)
      expr = discovery_named_expression(@chart.encode[slot], @g.ctx, @ty, @x)
      folded = @chart.folded[slot]
      if !sheared && size_of(folded) < size_of(pivot.shift)
        part = discovery_named_expression(folded, @g.ctx, @ty, calls)
        expr = @x[pivot.axis-1] + " + " + part
        if pivot.scale != Q_ONE
          expr = "(" + show_lit(mk_lit(pivot.scale, @ty)) + ")*(" + expr + ")"
      exprs[slot] = expr
      i -= 1
    @n.times -> (j)
      if !order.include?(j)
        order.push(j)
    order.each -> (j)
      @lines.push("-> " + names[j] + " (" + @x.join(" ") + " : [@field]) : [@field] := " + exprs[j])

  -> mul(a, b)
    call("mul", a + b)

  -> norm(a)
    call("norm", a)[0]

  -> associator()
    diff = @a.discrepancy()
    if diff == nil
      law("assoc", @p+@q+@r, mul(mul(@p, @q), @r), mul(@p, mul(@q, @r)), ["mul"])
      return
    law("altLeft", @p+@q, mul(mul(@p, @p), @q), mul(@p, mul(@p, @q)), ["mul"])
    law("altRight", @p+@q, mul(mul(@p, @q), @q), mul(@p, mul(@q, @q)), ["mul"])
    x = basis(diff[0])
    y = basis(diff[1])
    z = basis(diff[2])
    lhs = mul(mul(x, y), z)[diff[3]]
    rhs = mul(x, mul(y, z))[diff[3]]
    @lines.push("+ " + @name + ".associator : " + lhs + " - " + rhs + " = " + show_lit(mk_lit(diff[4], @ty)))
    @lines.push("  simp only \[" + @functions["mul"].join(", ") + "] <;> ring")

  -> emit(cost)
    route = cost == nil ? "direct table" : "DETOUR cost [cost]"
    @lines.push("-- [@name] invariant [@g.dim] -> [@n], [route]")
    encoders()
    define("decode", @p, @chart.decode, @p)
    define("norm", @p, [@chart.norm], @p)
    define("mul", @p+@q, @chart.mul, @p+@q)
    define("conj", @p, @chart.conj, @p)
    x = call("encode", @x)
    y = call("encode", @y)
    fx = call("input", @x)[0]
    fy = call("input", @y)[0]
    projected = Array.new(@n, "0")
    @chart.pivots.each -> (v) projected[v.slot] = @p[v.slot]
    law("embed", @x, [norm(x)], [fx], ["input", "encode", "norm"])
    law("recover", @x, call("decode", x), @x, ["encode", "decode"])
    law("project", @p, call("encode", call("decode", @p)), projected, ["encode", "decode"])
    law("left", @p, mul(basis(0), @p), @p, ["mul"])
    law("right", @p, mul(@p, basis(0)), @p, ["mul"])
    adjoint = Array.new(@n, "0")
    adjoint[0] = norm(@p)
    law("adjoint", @p, mul(@p, call("conj", @p)), adjoint, ["mul", "norm", "conj"])
    law("normMul", @p+@q, [norm(mul(@p, @q))], [norm(@p) + " * " + norm(@q)], ["norm", "mul"])
    associator()
    h = @name
    unit = h == "h" ? "hunit" : "h"
    @lines.push("+ [h].compose (" + (@x+@y).join(" ") + " : [@field]) : " + norm(mul(x, y)) + " = " + fx + " * " + fy)
    @lines.push("  rw \[[h].normMul1, [h].embed1, [h].embed1]")
    @lines.push("+ [h].preserve (" + (@p+@x).join(" ") + " : [@field]) ([unit] : " + norm(@p) + " = 1) : " + norm(mul(@p, x)) + " = " + fx)
    @lines.push("  rw \[[h].normMul1, [unit], [h].embed1] <;> ring")
    if @g.dim == @n
      # Here project is the identity, so the action transports back to
      # the original state. Lifted images instead get a spill witness.
      moved = call("decode", mul(@p, x))
      @lines.push("+ [h].isometry (" + (@p+@x).join(" ") + " : [@field]) ([unit] : " + norm(@p) + " = 1) : " + call("input", moved)[0] + " = " + fx)
      steps = ["← " + h + ".embed1"] + labels(h + ".project", @n)
      @lines.push("  rw \[" + steps.join(", ") + "]")
      @lines.push("  exact " + h + ".preserve " + (@p+@x).join(" ") + " [unit]")
    else
      spill()
    @lines.join("\n")

  # Show on two explicit input points when the ambient multiplication
  # creates a nonzero component outside the image of the chart.
  -> spill()
    slots = @chart.pivots.map -> (p) p.slot
    slots.each -> (i)
      slots.each -> (j)
        k = @a.slots[i][j]
        if !slots.include?(k)
          lhs = mul(point(i), point(j))[k]
          rhs = show_lit(mk_lit(@a.table[i][j], @ty))
          @lines.push("+ " + @name + ".spill : " + lhs + " = " + rhs)
          @lines.push("  simp only \[" + (@functions["encode"] + @functions["mul"]).join(", ") + "] <;> ring")
          return

  -> point(i)
    v = @g.zero(@n)
    v[i] = poly_const(Q_ONE)
    args = @g.subst(@chart.decode, v).map -> (p) "(" + discovery_named_expression(p, @g.ctx, @ty, []) + ")"
    call("encode", args)

+ InvariantDiscovery
  -> new(@session, @algebras = false, @extension = nil, @height = nil, @max_copies = nil, @dimension = nil, @cross = false, @simple = false)
    if @max_copies == nil && @height != :unbounded && @dimension == nil
      @max_copies = 4

  # A cheap two-copy construction can precede a one-copy solution in
  # another basis. Try one copy across the basis search first. Only
  # accept two if the very same action also certifies the lower bound.
  -> minimum(name,g,ty,poly)
    if @cross || @dimension != nil
      begin
        return ExtensionCertificate.new(name,g,ty,poly,@height,@max_copies,@dimension,@cross,@simple).minimum()
      rescue err
        if err.to_s.starts_with?("search: ")
          return nil
        raise err
    begin
      one = ExtensionCertificate.new(name,g,ty,poly,@height,1,nil,false,@simple)
      return one.minimum()
    rescue err
      if !err.to_s.starts_with?("search: ") && !err.to_s.starts_with?("form: ")
        raise err
    if @max_copies == 1
      return nil
    begin
      ExtensionCertificate.new(name,g,ty,poly,@height,2,nil,false,@simple).minimum()
    rescue err
      if err.to_s.starts_with?("search: ")
        return nil
      raise err

  # Dovetail all rational parameters with the copy count. Each
  # positive height already turns off the bounded probe and branch
  # budgets. Retry only finite misses, never a structural obstruction.
  -> unbounded(name,g,ty,poly)
    h = 1
    while true
      limit = @max_copies
      if limit == nil && @dimension == nil
        limit = h+1
      begin
        cert = ExtensionCertificate.new(name,g,ty,poly,h,limit,@dimension,@cross,@simple)
        return "-- [name] unbounded search reached height [h]\n"+cert.emit()
      rescue err
        if !err.to_s.starts_with?("search: no compatible bracket through height ") && !err.to_s.starts_with?("search: no split basis through height ")
          raise err
      h += 1

  -> infer(name, body)
    axes = []
    if body.tag != :lam || !["real", "rat"].include?(body.ty.name)
      return nil
    ty = body.ty
    # A binary form of degree k has k+1 coordinates. Above nine variables
    # restrict the search to a single copy with a small stabilizer.
    width = @extension == :input ? 23 : 8
    while body.tag == :lam && axes.size < width && ty_eq(body.ty, ty)
      opened = dest_lam_fresh(body, axes)
      body = opened[1]
      axes.push(opened[0])
    if axes.size < 2 || !ty_eq(type_of(body), ty)
      return nil
    g = ActionGrammar.new(axes.size, RingCtx.new(ty.name))
    axes.each -> (x) g.ctx.atom(x)
    begin
      if [:extension,:obstruction,:parity,:mixed,:minimum,:total,:input].include?(@extension)
        # A quartic in four dense linear forms can have 256 products
        # per term before like monomials are collected.
        recurrence_ring_cost(body,ty.name,[512],4,2048)
        poly = ring_norm(body,ty.name,g.ctx)
        if @height == :unbounded
          return unbounded(name,g,ty,poly)
        if @extension == :input
          scope = @cross == :classified || @cross == :bounds ? @cross : :input
          certificate = ExtensionCertificate.new(name,g,ty,poly,@height,axes.size > 9 ? 1 : 4,nil,scope,true)
          result = certificate.input_minimum()
          if certificate.uses_carrier
            @needs_carrier = true
          if certificate.uses_middle
            @needs_middle = true
          if certificate.uses_f4
            @needs_f4 = true
          if certificate.uses_strings
            @needs_strings = true
          if certificate.uses_rank
            @needs_rank = true
          return result
        if @extension == :total
          return ExtensionCertificate.new(name,g,ty,poly,@height,@max_copies,@dimension,@cross,true).total()
        if @extension == :minimum
          return minimum(name,g,ty,poly)
        if @extension == :parity || @extension == :mixed
          return CopyObstruction.new(name,g,ty,RepresentationBasis.new(g,poly).discover()).emit(@max_copies,@extension == :mixed)
        if @extension == :obstruction
          basis = RepresentationBasis.new(g,poly)
          if @cross == :equivariant || @cross == :free_complement
            frame = basis.native()
            if frame.space.free.empty?()
              return SplitObstruction.new(name,g,ty,frame).span_certificate()
            if @cross == :free_complement
              return nil
            return CopyObstruction.new(name,g,ty,frame).missing_output(TensorSquare.new(frame.system,g.ctx),@max_copies > 1,true)
          if @dimension != nil
            return CopyObstruction.new(name,g,ty,basis.discover()).capacity(@dimension,@max_copies)
          if @max_copies == 1 && basis.trace.squares == nil
            return CopyObstruction.new(name,g,ty,basis.discover()).emit(1)
          return SplitObstruction.new(name,g,ty,basis).emit()
        return ExtensionCertificate.new(name,g,ty,poly,@height,@max_copies,@dimension,@cross,@simple).emit()
      recurrence_ring_cost(body, ty.name, [512], 12, 512)
      search = FormSearch.new(g)
      chart = search.discover(ring_norm(body, ty.name, g.ctx))
      if chart == nil
        return nil
      script = FormCertificate.new(name, g, chart, ty).emit(search.frontier.cost)
      if @extension != nil
        dimensions = @extension == :exceptional ? [2,4,8] : [4,8]
        if !dimensions.include?(g.dim) || chart.algebra.n != g.dim || chart.encode.any?(-> (p) p.keys.any?(-> (id) g.degree(id) != 1))
          return nil
        if @extension == :cubic
          base = SplitBasis.new(chart.algebra).build()
          if base == nil
            base = OrthogonalBasis.new(chart.algebra)
          else
            script += "\n" + RootCertificate.new(name, g, ty, base).emit()
          return script + "\n" + CubicCertificate.new(name, g, ty, base).emit()
        if @extension == :roots || @extension == :exceptional
          base = SplitBasis.new(chart.algebra).build()
          if base == nil
            return nil
          script += "\n" + RootCertificate.new(name, g, ty, base).emit()
          if @extension == :exceptional
            return script + "\n" + ExceptionalCertificate.new(name,g,ty,base).emit()
        else
          base = OrthogonalBasis.new(chart.algebra)
        script += "\n" + RootCertificate.new(name, g, ty, HermitianJordan.new(base), @extension).emit()
      elsif @algebras
        extra = AlgebraCertificate.new(name, g, chart, ty).emit()
        if extra == nil
          return nil
        script += "\n" + extra
      script
    rescue err
      if [:extension,:obstruction,:parity,:mixed,:minimum,:total,:input].include?(@extension) && err.to_s.starts_with?("roots: ")
        return nil
      if err.to_s.starts_with?("recurrence: ") || err.to_s.starts_with?("form: ") || err.to_s.starts_with?("action: ")
        return nil
      raise err

  -> complete(src)
    commands = parse_program(src)
    if commands.empty?() || commands.size > 16
      raise "expected one to sixteen invariant polynomials"
    out = [src.strip]
    if @extension == :total || @extension == :input
      prelude = @extension == :input ? "algebra.metric_gap" : "finite_rank"
      @session.run_import(prelude)
      out = ["import "+prelude,src.strip]
    if @simple && @extension == :minimum && @cross && @dimension == nil
      @session.run_import("algebra.lie_decomposition")
      out = ["import algebra.lie_decomposition",src.strip]
    failures = []
    commands.each -> (cmd)
      if cmd.kind != :def || !cmd.eqns.empty?()
        raise "expected polynomial definitions"
      @session.elab.reset_counter
      @session.exec(cmd)
    commands.each -> (cmd)
      script = infer(cmd.name, @session.k.defs[cmd.name].concl.b)
      if script == nil
        failures.push(cmd.name)
      else
        if @extension == :input
          if @needs_carrier && !out[0].include?("import algebra.sl2_gap")
            @session.run_import("algebra.sl2_gap")
            @session.run_import("algebra.complex_triangular")
            out[0] += "\nimport algebra.sl2_gap\nimport algebra.complex_triangular"
            @session.run_import("algebra.quotient_structure")
            out[0] += "\nimport algebra.quotient_structure"
            if @cross != :bounds
              @session.run_import("algebra.sl2_diagram")
              out[0] += "\nimport algebra.sl2_diagram"
          if @needs_middle && !out[0].include?("import algebra.quotient_middle")
            @session.run_import("algebra.quotient_middle")
            @session.run_import("algebra.f4_restriction")
            out[0] += "\nimport algebra.quotient_middle\nimport algebra.f4_restriction"
          if @needs_f4 && !out[0].include?("import algebra.quotient_f4")
            @session.run_import("algebra.quotient_f4")
            out[0] += "\nimport algebra.quotient_f4"
          if @needs_strings && !out[0].include?("import algebra.sl2_cubic")
            @session.run_import("algebra.sl2_cubic")
            out[0] = out[0].replace("algebra.metric_gap","algebra.sl2_cubic")
          if @needs_rank && !out[0].include?("import algebra.sl2_rank")
            @session.run_import("algebra.sl2_rank")
            out[0] += "\nimport algebra.sl2_rank"
        out.push(check_discovery_script(@session, script))
    if !failures.empty?()
      if @extension == :input
        raise "no certified input minimum: " + failures.join(", ")
      if @extension == :total
        raise "no certified total dimension: " + failures.join(", ")
      if @extension == :minimum
        raise "no certified minimum: " + failures.join(", ")
      if @extension == :parity || @extension == :mixed
        raise "no "+@extension.to_s+" obstruction at "+@max_copies.to_s+" copies: "+failures.join(", ")
      if @extension == :obstruction
        if @cross == :free_complement
          raise "no rigidity certificate: " + failures.join(", ")
        if @dimension != nil
          raise "no dimension obstruction: " + failures.join(", ")
        if @max_copies == 1
          raise "no single-copy obstruction: " + failures.join(", ")
        if @cross == :equivariant
          raise "no ordered-map obstruction: " + failures.join(", ")
        raise "no trace obstruction: " + failures.join(", ")
      raise "unsupported invariant: " + failures.join(", ")
    if @session.failures != 0
      raise "failed to certify representation"
    out.join("\n\n")

-> satori_discover_invariant(root, args)
  direct = args[0] == "discover-extension"
  usage = "usage: satori " + args[0]
  if direct
    usage += " (--prove-input \[--bounds | --classified] \[--height N] | --prove-total \[--mixed] | \[--prove-minimal] \[--simple \[--mixed] | --mixed \[--unrestricted]] \[--height N | --unbounded] \[--dimension N] \[--max-copies N]"
    usage += " | \[--prove-minimal] --mixed (--equivariant | --free-complement) \[--max-copies N]"
    usage += " | --prove-impossible \[--max-copies 1 | --mixed (--equivariant | --free-complement) \[--max-copies 1]"
    usage += " | --copies N \[--mixed] | --dimension N --max-copies N])"
  usage += " FILE.sat"
  options = {}
  mode = nil
  modes = {"--prove-impossible" => :obstruction,"--prove-minimal" => :minimum,"--prove-total" => :total,"--prove-input" => :input}
  i = 1
  while direct && i+1 < args.size
    key = args[i]
    if ["--mixed","--unrestricted","--equivariant","--free-complement","--simple","--classified","--bounds","--unbounded"].include?(key) && options[key] == nil
      options[key] = true
      i += 1
      next
    if modes[key] != nil && mode == nil
      mode = modes[key]
      i += 1
      next
    value = args[i+1].to_i
    if !["--height","--max-copies","--copies","--dimension"].include?(key) || options[key] != nil ||
        value < 1 || value.to_s != args[i+1]
      << usage
      return 1
    options[key] = value
    i += 2
  general = options["--equivariant"] || options["--free-complement"]
  if args.size != i+1 || args.last.starts_with?("--") ||
      (options["--unbounded"] && (mode != nil || general || options["--height"] != nil)) ||
      ((options["--classified"] || options["--bounds"]) && mode != :input) ||
      (options["--classified"] && options["--bounds"]) ||
      (mode == :input && (options["--mixed"] || general || options["--dimension"] || options["--max-copies"] || options["--unrestricted"])) ||
      (mode == :total && (general || options["--unrestricted"])) ||
      (options["--simple"] && (general || options["--unrestricted"] || mode == :obstruction)) ||
      (general && (!options["--mixed"] || options["--unrestricted"] || options["--height"] != nil || options["--dimension"] != nil || options["--copies"] != nil)) ||
      (options["--free-complement"] && options["--equivariant"]) ||
      (options["--unrestricted"] && (!options["--mixed"] || mode == :obstruction)) ||
      (mode == :obstruction && options["--mixed"] && !general && (options["--copies"] || 1) < 2) ||
      (mode == :obstruction && options["--dimension"] != nil && options["--max-copies"] == nil) ||
      (mode == :obstruction && (options["--height"] != nil || (options["--dimension"] == nil && (options["--max-copies"] || 1) != 1))) ||
      (options["--copies"] != nil && (mode != :obstruction || options["--max-copies"] != nil || options["--dimension"] != nil))
    << usage
    return 1
  begin
    s = Session.new(root)
    s.quiet = true
    s.suppress_stdout = true
    s.load_prelude
    extension = {"discover-roots" => :roots, "discover-jordan" => :native, "discover-cubic" => :cubic, "discover-exceptional" => :exceptional, "discover-extension" => :extension}[args[0]]
    if (options["--copies"] || 1) > 1
      mode = options["--mixed"] ? :mixed : :parity
    cross = options["--unrestricted"] ? :unrestricted : (options["--mixed"] && mode != :mixed)
    if general
      cross = options["--equivariant"] ? :equivariant : :free_complement
    if options["--classified"]
      cross = :classified
    elsif options["--bounds"]
      cross = :bounds
    height = options["--unbounded"] ? :unbounded : options["--height"]
    copies = options["--copies"] || options["--max-copies"]
    discovery = InvariantDiscovery.new(s, args[0] == "discover-algebra", mode || extension, height, copies, options["--dimension"],cross,options["--simple"] || false)
    << discovery.complete(File.read(args.last))
    0
  rescue err
    << "-- " + args[0] + ": " + err.to_s
    1

# Statement route. Recognize a product of two copies of the same
# invariant on disjoint argument blocks. The requested output can be
# the ambient norm or, for a surjective chart, the original invariant.
+ FormWitness
  -> propose(ex)
    fs = []
    body = nil
    while ex != nil && ex.tag == :lam && fs.size < 8
      opened = dest_lam_fresh(ex, fs)
      fs.push(opened[0])
      body = opened[1]
      ex = dest_unop_op(body, OP_EX)
    if ex != nil || ![2, 4, 8].include?(fs.size) || !fs[0].ty.fun?()
      return []
    ty = fs[0].ty.dom
    if !["rat", "real"].include?(ty.name)
      return []
    if binop_opcode(body) == OP_AND
      body = body.a.b
    axes = []
    binder = dest_unop_op(body, OP_ALL)
    while binder != nil && binder.tag == :lam && ty_eq(binder.ty, ty) && axes.size < 16
      opened = dest_lam_fresh(binder, fs + axes)
      axes.push(opened[0])
      body = opened[1]
      binder = dest_unop_op(body, OP_ALL)
    k = axes.size
    d = k/2
    if d < 2 || 2*d != k || d > fs.size || binop_opcode(body) != OP_EQ || !ty_eq(type_of(body.b), ty)
      return []
    expected = ty_funs(Array.new(k, ty), ty)
    if !fs.all?(-> (f) ty_eq(f.ty, expected))
      return []
    if k == fs.size && [4,8].include?(k)
      split = HyperbolicWitness.new().propose(fs, axes, ty, body)
      if split != nil
        return [split]
    product = body.b
    target = body.a.b
    if binop_opcode(product) != OP_MUL
      product = body.a.b
      target = body.b
    if binop_opcode(product) != OP_MUL
      return []
    budget = [512]
    [target, product.a.b, product.b].each -> (t) recurrence_ring_cost(t, ty.name, budget, 8, 128)
    g = ActionGrammar.new(d, RingCtx.new(ty.name))
    axes.each -> (x) g.ctx.atom(x)
    a = ring_norm(product.a.b, ty.name, g.ctx)
    b = ring_norm(product.b, ty.name, g.ctx)
    outside = false
    a.each -> (id, _)
      m = g.ctx.monos[id]
      if !m.empty?() && m[m.size-2] > d
        outside = true
    if outside
      tmp = a
      a = b
      b = tmp
    chart = FormSearch.new(g).discover(a)
    if chart == nil || chart.algebra.n != fs.size || !poly_eq?(b, g.subst([a], g.vars(d, d))[0])
      return []
    ctx = RingCtx.new(ty.name)
    fs.each -> (f) ctx.atom(mk_apps(f, axes))
    observed = {}
    ring_norm(target, ty.name, ctx).each -> (id, q)
      m = ctx.monos[id]
      if !m.empty?() && m[m.size-2] > fs.size
        return []
      observed[g.ctx.intern_mono(m)] = q
    values = chart.pair()
    if !poly_eq?(observed, chart.norm)
      if d != fs.size || !poly_eq?(observed, a)
        return []
      values = g.subst(chart.decode, values)
    # An orientation condition can distinguish the opposite product.
    swapped = g.vars(d, d) + g.vars(d)
    proposals = []
    names = (COORDINATE_NAMES + ["a", "b", "c", "d", "e", "f", "g", "h"])[0...k]
    [values, g.subst(values, swapped)].each -> (terms)
      lambdas = terms.map -> (p) "fun " + names.join(" ") + " => " + discovery_named_expression(p, g.ctx, ty, names)
      proposals.push("use " + lambdas.join(", "))
    proposals.uniq
