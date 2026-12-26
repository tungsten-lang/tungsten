# Columns express new basis vectors in the original coordinates. The
# witness rows of exact elimination give both the inverse and a cheap
# way to reject a singular proposal before any polynomial substitution.
+ RationalBasis
  ro :columns, :rows, :inverse

  -> new(@columns)
    @n = @columns.size
    @rows = []
    @inverse = []
    @n.times -> (_) @rows.push({})
    @columns.each_with_index -> (column,j)
      column.each -> (i,q) @rows[i][j] = q

  -> solve()
    sys = LinearConstraints.new()
    @rows.each_with_index -> (row,i) sys.eliminate(row.dup(),i)
    if sys.pivots.size != @n
      return nil
    @n.times -> (i) @inverse.push(sys.pivots[i][1])
    self

  -> coordinates(v)
    out = {}
    @inverse.each_with_index -> (row,i)
      sum = Q_ZERO
      row.each -> (j,q)
        if v[j] != nil
          sum = q_add(sum,q_mul(q,v[j]))
      if !q_zero?(sum)
        out[i] = sum
    out

  -> transport(g,p)
    axes = g.vars(@n)
    args = @rows.map -> (row)
      expr = {}
      row.each -> (i,c) poly_add_scaled!(expr,axes[i],c)
      expr
    # A linear substitution preserves degree. For the direct input
    # domain (at most eight variables and degree four), even a dense
    # intermediate homogeneous form has at most 330 distinct terms.
    terms = []
    p.each -> (id,q)
      m = g.ctx.monos[id]
      factors = []
      i = 0
      while i < m.size
        m[i+1].times -> (_) factors.push(m[i]-1)
        i += 2
      terms.push([factors,q])
    evaluate(terms,0,args,g.ctx)

  # Factor the common prefixes before multiplying the linear forms.
  -> evaluate(terms,depth,args,ctx)
    groups = {}
    out = {}
    terms.each -> (term)
      if depth == term[0].size
        poly_add_scaled!(out,poly_const(term[1]),Q_ONE)
      else
        i = term[0][depth]
        if groups[i] == nil
          groups[i] = []
        groups[i].push(term)
    groups.each -> (i,sub)
      rest = evaluate(sub,depth+1,args,ctx)
      poly_add_scaled!(out,poly_mul(args[i],rest,ctx),Q_ONE)
    out

# Rational eigenvalues of a rational matrix are integers after clearing
# the denominators. Faddeev-LeVerrier gives the monic characteristic
# polynomial. For a completely real spectrum, sign changes in p(x+a)
# count the roots strictly greater than a, including multiplicity.
# Bisect the integer interval and check every eigenvector by elimination.
+ RationalSpectrum
  -> new(@matrix)
    @n = @matrix.size

  -> polynomial()
    @den = 1
    @matrix.each -> (row)
      row.each -> (_,q)
        @den = zmul(@den / int_gcd(@den,q[1]),q[1])
    entries = []
    prev = []
    @bound = 0
    @matrix.each_with_index -> (row,i)
      values = {}
      norm = 0
      row.each -> (j,q)
        v = zmul(q[0],@den / q[1])
        values[j] = v
        norm = zadd(norm,v < 0 ? zsub(0,v) : v)
      if norm > @bound
        @bound = norm
      entries.push(values)
      prev.push({i => 1})
    @poly = [1]
    @n.times -> (k)
      trace = 0
      next_rows = []
      entries.each_with_index -> (row,i)
        r = {}
        row.each -> (j,q)
          prev[j].each -> (l,t) r[l] = zadd(r[l] || 0,zmul(q,t))
        trace = zadd(trace,r[i] || 0)
        next_rows.push(r)
      coeff = zsub(0,trace) / (k+1)
      @poly.push(coeff)
      next_rows.each_with_index -> (r,i) r[i] = zadd(r[i] || 0,coeff)
      prev = next_rows

  -> above(a)
    shifted = @poly.dup()
    @n.times -> (i)
      j = 1
      while j <= @n-i
        shifted[j] = zadd(shifted[j],zmul(a,shifted[j-1]))
        j += 1
    changes = 0
    positive = true
    shifted.each -> (v)
      if v != 0 && (v > 0) != positive
        positive = !positive
        changes += 1
    changes

  -> values()
    polynomial()
    out = []
    todo = [[zsub(0,@bound),@bound,@n,0]]
    while !todo.empty?()
      interval = todo.pop()
      lo = interval[0]
      hi = interval[1]
      if lo == hi
        v = 0
        @poly.each -> (c) v = zadd(zmul(v,lo),c)
        if v != 0
          return []
        out.push(q_make(lo,@den))
        next
      mid = zadd(lo,zsub(hi,lo) / 2)
      count = above(mid)
      if count > interval[2] || count < interval[3]
        return []
      if count > interval[3]
        todo.push([zadd(mid,1),hi,count,interval[3]])
      if interval[2] > count
        todo.push([lo,mid,interval[2],count])
    out

  -> basis(candidates = nil)
    if candidates == nil
      candidates = values()
    if candidates.size < 2
      return nil
    columns = []
    candidates.each -> (q)
      sys = LinearConstraints.new()
      @matrix.each_with_index -> (row,i)
        eq = row.dup()
        poly_add_scaled!(eq,{i => Q_ONE},q_neg(q))
        sys.eliminate(eq,i)
      columns = columns + sys.kernel(@n)
    columns.size == @n ? columns : nil

# Every rational direction has one primitive integer representative
# with first nonzero entry positive. Stream one L1 shell at a time.
+ RationalDirections
  -> new(@width)

  -> visit(height,accept)
    walk(0,height,0,{},accept)

  -> scalars(bound,accept)
    convert = -> (v)
      v[0] != nil && accept.call(q_div(v[1] || Q_ZERO,v[0]))
    h = 1
    while h <= bound
      if visit(h,convert)
        return true
      h += 1
    false

  -> walk(start,left,gcd,params,accept)
    i = start
    while i < @width
      mag = i+1 == @width ? left : 1
      while mag <= left
        divisor = int_gcd(gcd,mag)
        if mag == left ? divisor == 1 : i+1 < @width
          signs = start == 0 ? [mag] : [mag,-mag]
          signs.each -> (v)
            next_params = params.dup()
            next_params[i] = [v,1]
            if mag == left
              if accept.call(next_params)
                return true
            elsif walk(i+1,left-mag,divisor,next_params,accept)
              return true
        mag += 1
      i += 1
    false

# A splitting element gives one eigenbasis per eigenspace. For global
# coverage also enumerate invertible rational matrices up to a common
# scalar. With denominators cleared the height is the sum of absolute
# entries of the primitive matrix. Each column has a unique primitive
# direction, sign and positive integer scale.
+ RationalFrames
  -> new(@n)
    @directions = RationalDirections.new(@n)

  -> visit(height,accept)
    if height < @n
      return false
    extend(height,0,[],[],accept)

  # Maintain an echelon basis of the prefix. A dependent column cannot
  # occur in an invertible completion, regardless of its sign or scale.
  -> independent(v,span)
    row = v.dup()
    span.each -> (pair)
      c = row[pair[0]]
      if c != nil
        poly_add_scaled!(row,pair[1],q_neg(c))
    if row.empty?()
      return nil
    pivot = row.keys.sort[0]
    [pivot,poly_scale(row,q_div(Q_ONE,row[pivot]))]

  -> extend(left,gcd,cols,span,accept)
    remaining = @n-cols.size-1
    size = remaining == 0 ? left : 1
    while size <= left-remaining
      scale = 1
      while scale <= size
        if size % scale == 0
          divisor = int_gcd(gcd,scale)
          if remaining > 0 || divisor == 1
            append = -> (v) branch(v,scale,left-size,divisor,cols,span,accept)
            if @directions.visit(size / scale,append)
              return true
        scale += 1
      size += 1
    false

  -> branch(v,scale,left,gcd,cols,span,accept)
    row = independent(v,span)
    if row == nil
      return false
    signs = cols.empty?() ? [scale] : [scale,-scale]
    signs.each -> (factor)
      next_cols = cols+[poly_scale(v,[factor,1])]
      if left == 0
        if accept.call(next_cols)
          return true
      elsif extend(left,gcd,next_cols,span+[row],accept)
        return true
    false

# Search for a split frame for a polynomial representation. A triangular
# infinitesimal symmetry has known rational eigenvalues. Solve for such
# symmetries before trying to read any roots in the original basis.
+ RepresentationBasis
  ro :frontier, :chart, :route, :system, :space, :mod, :poly

  ro :direction, :probes, :exhausted, :frames, :reused

  -> new(@g,@source,@height = nil)
    @probes = 0
    @frames = 0
    @reused = 0
    @misses = {}
    @exhausted = false
    @n = @g.dim
    @initial = PolynomialModule.new(@g,@source)
    @original = PolynomialStabilizer.new(@initial,@g.ctx).solve()
    @frontier = DiscoveryFrontier.new(self)

  -> same_goal?(a,b)
    a.concl.val == b.concl.val

  -> offers(goal,unfolds)
    out = [["identity",1]]
    if @initial.degree == 2
      out.push(["isotropic",2])
    ["upper","lower"].each -> (orientation)
      [1,2,3].each -> (base)
        out.push([orientation+base.to_s,2+base])
    if @original.free.size == 3
      out.push(["spectrum",6])
    if @original.free.size > 0
      out.push(["rational",7])
      out.push(["directions",8])
      if @height != nil && @height >= @n
        out.push(["frames",9])
    out

  -> triangular(upper,base)
    constraints = LinearConstraints.new()
    @original.matrix.each_with_index -> (entry,id)
      i = id / @n
      j = id % @n
      if upper ? i > j : i < j
        constraints.eliminate(entry.dup(),id)
    params = {}
    coefficient = 1
    constraints.kernel(@original.free.size).each -> (ray)
      # Ignore strictly triangular directions. A generic combination
      # of the remaining ones separates the simultaneous weight spaces.
      diagonal = false
      @n.times -> (i)
        if !q_zero?(dot(@original.matrix[i*@n+i],ray))
          diagonal = true
      if diagonal
        poly_add_scaled!(params,ray,[coefficient,1])
        coefficient *= base
    if params.empty?()
      return nil
    matrix = element(params)
    values = []
    @n.times -> (i)
      q = matrix[i][i] || Q_ZERO
      if !values.include?(q)
        values.push(q)
    eigenbasis(matrix,values)

  -> element(params)
    matrix = @g.zero(@n)
    @original.matrix.each_with_index -> (row,id)
      q = dot(row,params)
      if !q_zero?(q)
        matrix[id / @n][id % @n] = q
    matrix

  -> eigenbasis(matrix,values)
    RationalSpectrum.new(matrix).basis(values)

  # A three-dimensional stabilizer may act by a single A1 weight
  # string. Guess its scale from tr(D²), then require a complete
  # rational eigenbasis. No triangular flag is required on this route.
  -> spectrum()
    weights = []
    norm = 0
    @n.times -> (i)
      w = @n-1-2*i
      weights.push([w,1])
      norm += w*w
    [0,1,-1,2,-2].each -> (a)
      [0,1,-1,2,-2].each -> (b)
        [0,1,-1,2,-2].each -> (c)
          if (a != 0 ? a : (b != 0 ? b : c)) <= 0 || int_gcd(int_gcd(a,b),c) != 1
            next
          matrix = element({0 => [a,1], 1 => [b,1], 2 => [c,1]})
          trace = Q_ZERO
          matrix.each_with_index -> (row,i)
            row.each -> (j,q) trace = q_add(trace,q_mul(q,matrix[j][i] || Q_ZERO))
          scale = form_square_root(q_div(trace,[norm,1]))
          if scale != nil
            cols = eigenbasis(matrix,weights.map(-> (q) q_mul(scale,q)))
            if cols != nil && accept(cols)
              return true
            if @exhausted
              return false
    false

  -> dot(x,y)
    q = Q_ZERO
    x.each -> (i,c)
      if y[i] != nil
        q = q_add(q,q_mul(c,y[i]))
    q

  -> pair(x,y)
    q = Q_ZERO
    x.each -> (i,c) q = q_add(q,q_mul(c,dot(@gram[i],y)))
    q

  # Diagonalize the polar form by congruence, then match opposite
  # rational square classes. The sums and differences are isotropic.
  -> isotropic()
    @gram = @g.zero(@n)
    @initial.gradient.each_with_index -> (p,i)
      p.each -> (id,q) @gram[i][@g.ctx.monos[id][0]-1] = q
    rest = []
    @n.times -> (i) rest.push({i => Q_ONE})
    diagonal = []
    while !rest.empty?()
      x = rest[0]
      rest = rest[1...rest.size]
      norm = pair(x,x)
      if q_zero?(norm)
        index = 0
        while index < rest.size && q_zero?(pair(x,rest[index]))
          index += 1
        if index == rest.size
          return nil
        y = rest[index]
        sign = q_zero?(q_add(pair(y,y),q_mul([2,1],pair(x,y)))) ? Q_NEG_ONE : Q_ONE
        poly_add_scaled!(x,y,sign)
        norm = pair(x,x)
      rest.each -> (v)
        poly_add_scaled!(v,x,q_neg(q_div(pair(x,v),norm)))
      diagonal.push([x,norm])
    columns = []
    while !diagonal.empty?()
      x = diagonal.pop()
      scale = nil
      j = 0
      while j < diagonal.size && scale == nil
        scale = form_square_root(q_neg(q_div(x[1],diagonal[j][1])))
        j += 1
      if scale == nil
        return nil
      y = diagonal[j-1][0]
      diagonal = diagonal[0...j-1]+diagonal[j...diagonal.size]
      [scale,q_neg(scale)].each -> (q)
        z = x[0].dup()
        poly_add_scaled!(z,y,q)
        columns.push(z)
    columns

  # A split regular element need not have a triangular matrix or a
  # prescribed weight string. Try generators and short combinations.
  # A split but non-regular candidate may still merge distinct weights.
  # Continue until the transformed action passes the full root check.
  -> rational()
    m = @original.free.size
    candidates = []
    m.times -> (i) candidates.push({i => Q_ONE})
    [Q_ONE,Q_NEG_ONE,[2,1],[-2,1]].each -> (q)
      m.times -> (i)
        j = i+1
        while j < m && candidates.size < 256
          candidates.push({i => Q_ONE,j => q})
          j += 1
    @short = {}
    candidates.each -> (params)
      if @exhausted
        return false
      @short[poly_key(params)] = true
      if try_direction(params)
        return true
    false

  -> try_direction(params)
    @probes += 1
    cols = RationalSpectrum.new(element(params)).basis()
    if cols == nil || !accept(cols)
      return false
    @direction = params
    true

  -> directions()
    stream = RationalDirections.new(@original.free.size)
    test = -> (v)
      if @exhausted || (@height == nil && @probes >= 4096)
        @exhausted = true
        true
      else
        !@short[poly_key(v)] && try_direction(v)
    h = 1
    while h <= (@height || 5)
      if stream.visit(h,test)
        return !@exhausted
      h += 1
    false

  -> matrices()
    stream = RationalFrames.new(@n)
    test = -> (cols) accept(cols)
    h = @n
    while h <= @height
      if stream.visit(h,test)
        return true
      h += 1
    false

  # A split basis is only an intermediate witness. A continuation may
  # reject it and resume the current enumeration, including within a
  # single DETOUR route. Only the rewritten polynomial reaches the
  # stabilizer and bracket search, so identical forms share a failure.
  -> accept(cols)
    if cols != nil
      @chart = RationalBasis.new(cols).solve()
      if @chart == nil
        return false
      @poly = @chart.transport(@g,@source)
    key = poly_key(@poly)
    if @misses[key]
      @reused += 1
      return false
    if cols != nil
      @mod = PolynomialModule.new(@g,@poly)
      @space = PolynomialStabilizer.new(@mod,@g.ctx).solve()
    begin
      @system = DerivationRoots.new(@mod,@g.ctx,@space).discover()
    rescue err
      if err.to_s.starts_with?("roots: ")
        return false
      raise err
    @frames += 1
    if @complete == nil || @complete.call(self)
      return true
    @misses[key] = true
    if @height == nil && @frames >= 32
      @exhausted = true
    false

  -> try_step(goal,step)
    if @exhausted
      return nil
    @chart = nil
    @route = step
    if step == "identity"
      @mod = @initial
      @space = @original
      @poly = @source
      if !accept(nil)
        return nil
    elsif step == "spectrum"
      if !spectrum()
        return nil
    elsif step == "directions"
      if !directions()
        return nil
    elsif step == "frames"
      if !matrices()
        return nil
    elsif step == "rational"
      if !rational()
        return nil
    else
      if step == "isotropic"
        cols = isotropic()
      else
        cols = triangular(step.starts_with?("upper"),step[5].to_i)
      if cols == nil || !accept(cols)
        return nil
    [[step],[]]

  -> discover(@complete = nil)
    script = @frontier.solve(Goal.new([],[],mk_nat(0)))
    script == nil ? nil : self
