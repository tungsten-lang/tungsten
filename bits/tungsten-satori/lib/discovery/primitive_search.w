# Search the full vector space of a finite quotient. A free generator
# need not use the first axis or tie its other coefficients to one k.
# Point constraints apply to the printed representative, so keep the
# original coordinates alongside the standard monomials.
+ PrimitiveSearch
  ro :status

  -> new(@extension, @ctx, @standard)
    @n = @standard.size
    @status = :searching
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
    begin
      search_space(ids, samples, false)
      # A point outside the variety can distinguish representatives
      # of the same quotient element. Restore the missing freedom.
      if @choices.empty?() && !samples.empty?()
        search_space(ids, samples, true)
    rescue limit
      @status = :budget
    if !@choices.empty?()
      @status = :found
    @choices

  # At a point off the variety some D_j is nonzero. Multiply it by
  # linear factors vanishing on earlier points, then normalize. This
  # allows an arbitrary correction at the new point without changing
  # the residue class or any earlier prescribed value.
  -> correction(point, previous)
    d = @extension.divisors.find -> (p) !q_zero?(evaluate(p, point))
    if d == nil
      return nil
    previous.each -> (other)
      axis = 0
      while axis < point.size && point[axis] == other[axis]
        axis += 1
      if axis == point.size
        return nil
      m = @ctx.intern_mono([axis+1, 1])
      d = poly_mul(d, poly_add({m => Q_ONE}, poly_const(q_neg(other[axis]))), @ctx)
      if d.size > 48
        raise "sample interpolation limit"
    d

  -> search_space(ids, samples, lift)
    @directions = []
    @origin = {}
    @rank = 0
    @best = nil
    @seen = {}
    ids.each -> (id) @directions.push({id => Q_ONE})
    previous = []
    samples.each -> (pair)
      if lift
        extra = correction(pair[0], previous)
        if extra != nil
          @directions = [extra] + @directions
      if !restrict(pair[0], pair[1])
        @status = :incompatible_samples
        return
      if !previous.include?(pair[0])
        previous.push(pair[0])
    trial(@origin)
    @directions.each -> (d)
      if @choices.size >= 3
        return
      trial(poly_add(@origin, d))
    while @rank < @n
      if !improve()
        @status = :rank_exhausted
        return
    @status = :certificate_limit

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
