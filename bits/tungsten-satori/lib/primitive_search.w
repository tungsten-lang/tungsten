# Search the full vector space of a finite quotient. A free generator
# need not use the first axis or tie its other coefficients to one k.
# Point constraints apply to the printed representative, so keep the
# original coordinates alongside the standard monomials.
+ PrimitiveSearch
  -> new(@extension, @ctx, @standard)
    @n = @standard.size
    @origin = {}
    @choices = []
    @seen = {}
    @best = nil
    @rank = 0

  -> evaluate(p, point)
    result = Q_ZERO
    p.each -> (id, q)
      m = @ctx.monos[id]
      i = 0
      while i < m.size
        x = point[m[i]-1]
        q = q_mul(q, [int_pow(x[0], m[i+1]), int_pow(x[1], m[i+1])])
        i += 2
      result = q_add(result, q)
    result

  # Intersect the affine parameter space with H(point) = value.
  # The remaining directions vanish at all previously processed points.
  -> restrict(point, value)
    delta = q_sub(value, evaluate(@origin, point))
    pivot = nil
    rest = []
    @directions.each -> (p)
      q = evaluate(p, point)
      if q_zero?(q)
        rest.push(p)
      elsif pivot == nil
        pivot = poly_scale(p, q_div(Q_ONE, q))
        @origin = poly_add(@origin, poly_scale(pivot, delta))
      else
        rest.push(poly_add(p, poly_scale(pivot, q_neg(q))))
    @directions = rest
    pivot != nil || q_zero?(delta)

  -> solve(targets, reduced, samples)
    @targets = targets
    @reduced = reduced
    ids = samples.empty?() ? [] : [0]
    @targets.each -> (t) ids.push(t.keys[0])
    @standard.each -> (id)
      if id != 0 && !ids.include?(id)
        ids.push(id)
    @directions = []
    ids.each -> (id) @directions.push({id => Q_ONE})
    samples.each -> (pair)
      if !restrict(pair[0], pair[1])
        return []
    begin
      trial(@origin)
      @directions.each -> (d)
        if @choices.size >= 3
          return @choices
        trial(poly_add(@origin, d))
      while @rank < @n
        if !improve()
          break
    rescue limit
      # Exhausting the shared elimination or reduction budget leaves
      # any earlier, independently checkable proposals available.
      return @choices
    @choices

  -> trial(generator)
    key = poly_key(generator)
    if @seen[key]
      return
    @seen[key] = true
    basis = @extension.powers(generator, @n-1)[0]
    if basis.size > @rank
      @rank = basis.size
      @best = generator
    if basis.size == @n
      step = @extension.represent(generator, basis, @targets, @reduced)
      if step != nil
        @choices.push(step)

  # At rank r test H+tD independently for each direction D. Every
  # (r+1)-minor of [1,H+tD,...,(H+tD)^r] has degree at most r(r+1)/2.
  # Zero is already a root. Stop a line after that many other failures,
  # or take a rank increase and restart from the improved element.
  -> improve()
    start = @best
    rank = @rank
    bound = rank * (rank+1) / 2
    i = 1
    while i <= bound
      t = i % 2 == 1 ? (i+1) / 2 : -(i / 2)
      @directions.each -> (d)
        trial(poly_add(start, poly_scale(d, [t, 1])))
        if @choices.size >= 3
          return true
      if @rank > rank && i >= 3
        return true
      i += 1
    @rank > rank
