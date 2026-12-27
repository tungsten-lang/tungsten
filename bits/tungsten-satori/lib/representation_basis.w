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
  ro :skipped, :permuted

  -> new(@n,@signs = nil,@permutations = nil)
    @directions = RationalDirections.new(@n)
    @skipped = 0
    @permuted = 0

  -> visit(height,accept)
    if height < @n
      return false
    extend(height,0,[],[],0,accept)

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

  -> extend(left,gcd,cols,span,seen,accept)
    remaining = @n-cols.size-1
    size = remaining == 0 ? left : 1
    while size <= left-remaining
      scale = 1
      while scale <= size
        if size % scale == 0
          divisor = int_gcd(gcd,scale)
          if remaining > 0 || divisor == 1
            append = -> (v) branch(v,scale,left-size,divisor,cols,span,seen,accept)
            if @directions.visit(size / scale,append)
              return true
        scale += 1
      size += 1
    false

  -> branch(v,scale,left,gcd,cols,span,seen,accept)
    row = independent(v,span)
    if row == nil
      return false
    factors = cols.empty?() ? [scale] : [scale,-scale]
    factors.each -> (factor)
      rows = @signs == nil ? seen : @signs.prefix(seen,v,factor)
      if rows == nil
        @skipped += 1
        next
      next_cols = cols+[poly_scale(v,[factor,1])]
      if @permutations != nil && @permutations.dominated?(next_cols)
        @permuted += 1
        next
      if left == 0
        if accept.call(next_cols)
          return true
      elsif extend(left,gcd,next_cols,span+[row],rows,accept)
        return true
    false

# A nonzero real diagonalizable D has tr(D²) > 0. Compute the form
# once on the free coordinates of the stabilizer. It filters individual
# directions and can sometimes rule out every rational basis at once.
+ StabilizerTrace
  ro :squares

  -> new(space)
    n = space.action.size
    @rows = []
    space.free.each -> (_) @rows.push({})
    space.matrix.each_with_index -> (entry,id)
      other = space.matrix[(id % n)*n+id / n]
      entry.each -> (i,q) poly_add_scaled!(@rows[i],other,q)
    @squares = factor()

  # Eliminate one exact square at a time. A zero diagonal with a
  # nonzero off-diagonal entry gives an indefinite two-variable block.
  -> factor()
    rows = @rows.map(-> (row) row.dup())
    out = []
    rows.each_with_index -> (row,i)
      if row.empty?()
        next
      d = row[i]
      if d == nil || d[0] > 0
        return nil
      line = poly_scale(row,q_div(Q_ONE,d))
      out.push([q_neg(d),line])
      row.each -> (j,q)
        if j > i
          poly_add_scaled!(rows[j],line,q_neg(q))
    out

  -> pair(v,w)
    trace = Q_ZERO
    v.each -> (i,x)
      w.each -> (j,y)
        c = @rows[i][j]
        if c != nil
          trace = q_add(trace,q_mul(c,q_mul(x,y)))
    trace

  -> value(v)
    pair(v,v)

  -> positive?(v)
    value(v)[0] > 0

# Diagonal sign changes preserving the input polynomial act on bases
# by left multiplication and on stabilizer elements by conjugation.
+ FormSigns
  ro :masks

  -> new(g,poly,free)
    parity = [0]
    g.dim.times -> (_) parity = parity + parity.map(-> (v) 1-v)
    constraints = {}
    poly.each -> (id,_)
      m = g.ctx.monos[id]
      bits = 0
      j = 0
      while j < m.size
        if m[j+1] % 2 == 1
          bits = bits | (1 << (m[j]-1))
        j += 2
      if bits != 0
        constraints[bits] = true
    @masks = []
    @flips = Array.new(parity.size,nil)
    actions = {}
    tests = constraints.keys
    parity.size.times -> (mask)
      if mask == 0 || tests.any?(-> (bits) parity[mask & bits] != 0)
        next
      @masks.push(mask)
      action = 0
      free.each_with_index -> (id,k)
        i = id / g.dim
        j = id % g.dim
        if (((mask >> i) ^ (mask >> j)) & 1) != 0
          action = action | (1 << k)
      if action != 0
        actions[action] = true
    @actions = actions.keys

  # D and -D split together, as do S D S and D. Only a failed
  # spectrum test transfers unconditionally. A successful one can
  # yield different coordinates with different coefficient heights.
  -> orbit(v)
    if @actions.empty?() || v.size < 2
      return nil
    support = 0
    signs = 0
    sizes = []
    v.keys.sort.each -> (i)
      q = v[i]
      support = support | (1 << i)
      if q[0] < 0
        signs = signs | (1 << i)
      sizes.push(q[0].abs)
    best = signs
    changes = false
    @actions.each -> (a)
      flip = support & a
      if flip != 0 && flip != support
        changes = true
        w = signs ^ flip
        if w < best
          best = w
        if (w ^ support) < best
          best = w ^ support
    if !changes
      return nil
    if (signs ^ support) < best
      best = signs ^ support
    support.to_s+":"+sizes.join(",")+":"+best.to_s

  # In column order, prefer a positive entry whenever a symmetry
  # fixes all earlier nonzero rows and flips this one. The same sign
  # change applies to every completion of the rejected prefix and
  # preserves both Q(Bx) and the height of B.
  -> prefix(seen,v,factor)
    # Use the same leading entry as the common sign normalization.
    v.keys.sort.each -> (i)
      bit = 1 << i
      if (seen & bit) == 0
        if @flips[seen] == nil
          available = 0
          @masks.each -> (mask)
            if (mask & seen) == 0
              available = available | mask
          @flips[seen] = available
        if (v[i][0] < 0) != (factor < 0) && (@flips[seen] & bit) != 0
          return nil
        seen = seen | bit
    seen

# Exact coordinate permutations of the polynomial. An axis can only
# move to one with the same multiset of (exponent, coefficient) pairs.
# As soon as a monomial is fully assigned, verify its image. A partial
# list of automorphisms is safe even on highly symmetric inputs.
+ FormPermutations
  ro :maps

  -> new(g,poly,space = nil)
    @n = g.dim
    @maps = []
    @actions = []
    @weights = {}
    @terms = []
    colors = []
    @n.times -> (_)
      @terms.push([])
      colors.push([])
    poly.each -> (id,q)
      m = g.ctx.monos[id]
      entries = {}
      key = 0
      i = 0
      while i < m.size
        j = m[i]-1
        power = m[i+1]
        entries[j] = power
        colors[j].push(power.to_s+"="+lit_key(q))
        key += power << (3*j)
        i += 2
      @weights[key] = q
      @terms[entries.keys.sort.last].push([entries,q])
    colors = colors.map(-> (entries) entries.sort.join(";"))
    @choices = colors.map -> (color)
      choices = []
      colors.each_with_index -> (other,i)
        if other == color
          choices.push(i)
      choices
    if @choices.any?(-> (v) v.size > 1)
      extend([],0)
    if space != nil
      @maps.each -> (p)
        # (P D P^-1)_ij = D_{p(i),p(j)}. Read these entries back in
        # the original free coordinates, even when they are dependent.
        cols = []
        space.free.each -> (_) cols.push({})
        space.free.each_with_index -> (id,i)
          row = space.matrix[p[id / @n]*@n+p[id % @n]]
          row.each -> (j,q) cols[j][i] = q
        @actions.push(cols)

  -> extend(p,used)
    i = p.size
    if i == @n
      @maps.push(p)
      return
    @choices[i].each -> (j)
      if @maps.size >= 32
        return
      if (used & (1 << j)) == 0
        image = p+[j]
        valid = true
        @terms[i].each -> (term)
          key = 0
          term[0].each -> (a,k) key += k << (3*image[a])
          if @weights[key] != term[1]
            valid = false
        if valid && (i+1 < @n || image != image.sort)
          extend(image,used | (1 << j))

  # A larger lexicographic prefix is also projectively normalized.
  # Later columns cannot reverse the first strict comparison.
  -> dominated?(cols)
    @maps.each -> (p)
      if larger?(p,cols)
        return true
    false

  -> larger?(p,cols)
    cols.each -> (col)
      @n.times -> (i)
        a = (col[p[i]] || Q_ZERO)[0]
        b = (col[i] || Q_ZERO)[0]
        if a != b
          return a > b
    false

  -> conjugate(cols,v)
    w = {}
    v.each -> (i,q) poly_add_scaled!(w,cols[i],q)
    first = w.keys.sort[0]
    if w[first][0] < 0
      return poly_scale(w,Q_NEG_ONE)
    w

  -> failed?(params,signs,misses)
    @actions.each -> (cols)
      w = conjugate(cols,params)
      # The cache contains primitive integer directions only. Never
      # use the sign key (which stores numerators) on rational images.
      if w.values.all?(-> (q) q[1] == 1) && misses[signs.orbit(w) || poly_key(w)]
        return true
    false

# Search for a split frame for a polynomial representation. A triangular
# infinitesimal symmetry has known rational eigenvalues. Solve for such
# symmetries before trying to read any roots in the original basis.
+ RepresentationBasis
  ro :frontier, :chart, :route, :system, :space, :mod, :poly

  ro :direction, :probes, :exhausted, :frames, :reused
  ro :trace, :original, :initial, :pruned, :symmetric, :spectra, :skipped
  ro :permuted, :prefixes

  -> new(@g,@source,@height = nil,cubic = false)
    @probes = 0
    @frames = 0
    @reused = 0
    @misses = {}
    @nonsplit = {}
    @pruned = 0
    @symmetric = 0
    @spectra = 0
    @skipped = 0
    @permuted = 0
    @prefixes = 0
    @exhausted = false
    @n = @g.dim
    @initial = PolynomialModule.new(@g,@source)
    @original = PolynomialStabilizer.new(@initial,@g.ctx).solve()
    @cubic = cubic && @n == 4 && @original.free.size == 3
    @trace = StabilizerTrace.new(@original)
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
    if @cubic
      out.push(["nilpotent",7])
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
          params = {0 => [a,1], 1 => [b,1], 2 => [c,1]}
          trace = @trace.value(params)
          if trace[0] <= 0
            next
          scale = form_square_root(q_div(trace,[norm,1]))
          if scale != nil
            cols = eigenbasis(element(params),weights.map(-> (q) q_mul(scale,q)))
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

  # On the cubic representation tr(A²) cuts out the nilpotent cone.
  # Intersect each rational pencil with the cone by solving for the
  # remaining coefficient exactly. Its height need not be small.
  -> nilpotent()
    3.times -> (i)
      axis = {i => Q_ONE}
      if q_zero?(@trace.value(axis)) && ladder(axis)
        return true
    stream = RationalDirections.new(2)
    test = -> (v) cone(v)
    h = 1
    while h <= (@height || 16)
      if stream.visit(h,test)
        return true
      if @exhausted
        return false
      h += 1
    false

  -> cone(v)
    3.times -> (i)
      axis = {i => Q_ONE}
      u = {}
      v.each -> (j,q) u[(i+1+j)%3] = q
      a = @trace.value(axis)
      b = @trace.pair(u,axis)
      c = @trace.value(u)
      if q_zero?(a)
        if q_zero?(b)
          next
        roots = [q_div(q_neg(c),q_add(b,b))]
      else
        disc = q_sub(q_mul(b,b),q_mul(a,c))
        r = q_zero?(disc) ? Q_ZERO : form_square_root(disc)
        if r == nil
          next
        roots = [q_div(q_sub(r,b),a)]
        if !q_zero?(r)
          roots.push(q_div(q_neg(q_add(r,b)),a))
      roots.each -> (s)
        x = u.dup()
        poly_add_scaled!(x,axis,s)
        if ladder(x)
          return true
    false

  -> act_on(matrix,v)
    out = {}
    matrix.each_with_index -> (row,i)
      q = dot(row,v)
      if !q_zero?(q)
        out[i] = q
    out

  # Complete E to an opposite nilpotent F by subtracting its trace
  # projection. Scale to tr(EF) = 10. A lowest vector and successive
  # divided raises give the four columns, with no eigenvalue search.
  -> ladder(e)
    raise_op = element(e)
    3.times -> (i)
      f = {i => Q_ONE}
      t = @trace.pair(e,f)
      if q_zero?(t)
        next
      poly_add_scaled!(f,e,q_neg(q_div(@trace.value(f),q_add(t,t))))
      lower = element(poly_scale(f,q_div([10,1],t)))
      sys = LinearConstraints.new()
      lower.each_with_index -> (row,j) sys.eliminate(row.dup(),j)
      if sys.pivots.size != 3
        next
      cols = sys.kernel(4)
      while cols.size < 4
        k = cols.size
        v = poly_scale(act_on(raise_op,cols[k-1]),[1,4-k])
        if v.empty?() || act_on(lower,v) != poly_scale(cols[k-1],[k,1])
          break
        cols.push(v)
      if cols.size == 4 && act_on(raise_op,cols[3]).empty?() && accept(cols)
        return true
    false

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
    @signs = FormSigns.new(@g,@source,@original.free)
    @permutations = FormPermutations.new(@g,@source,@original)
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
    if !@trace.positive?(params)
      @pruned += 1
      return false
    orbit = @signs.orbit(params)
    if orbit != nil && @nonsplit[orbit]
      @symmetric += 1
      return false
    if !@permutations.maps.empty?()
      if @permutations.failed?(params,@signs,@nonsplit)
        @permuted += 1
        return false
      orbit = orbit || poly_key(params)
    @spectra += 1
    cols = RationalSpectrum.new(element(params)).basis()
    if cols == nil
      if orbit != nil
        @nonsplit[orbit] = true
      return false
    if !accept(cols)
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
    stream = RationalFrames.new(@n,@signs,@permutations)
    test = -> (cols) accept(cols)
    h = @n
    while h <= @height
      found = stream.visit(h,test)
      @skipped = stream.skipped
      @prefixes = stream.permuted
      if found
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
    # Free matrix entries depend on axis order. Put the four simple
    # weight lines in string order before fitting a bracket, composing
    # with the current chart so the witness still maps to the input.
    if @cubic && @system.kind == "A1"
      weights = @system.coroots[0]
      chain = [[-3,1],Q_NEG_ONE,Q_ONE,[3,1]]
      if weights != chain && weights != chain.reverse && chain.all?(-> (q) weights.include?(q))
        order = chain.map(-> (q) weights.index(q))
        if accept(order.map(-> (i) cols == nil ? {i => Q_ONE} : cols[i]))
          @route = cols == nil ? "weights" : @route+"+weights"
          return true
        return false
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
    elsif step == "nilpotent"
      if !nilpotent()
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

  # Intertwining equations in the original coordinates need neither
  # split weights nor even a reductive stabilizer.
  -> native()
    @route = "native"
    @mod = @initial
    @space = @original
    @poly = @source
    @system = DerivationRoots.new(@mod,@g.ctx,@space)
    self

  -> discover(@complete = nil)
    if @trace.squares != nil
      return nil
    script = @frontier.solve(Goal.new([],[],mk_nat(0)))
    # The cubic input theorem transports both embeddings, including
    # when the discovered weight coordinates were already in place.
    if script != nil && @cubic && @chart == nil
      @chart = RationalBasis.new([{0 => Q_ONE},{1 => Q_ONE},{2 => Q_ONE},{3 => Q_ONE}]).solve()
    script == nil ? nil : self
