# When V occurs in its exterior square, an alternating projection P
# can be a bracket on V itself, or a term in [V,V] alongside the
# adjoint projection A. Normalize the nonzero coefficient of P to one
# by scaling V. Jacobi for [x,y] = t A(x,y) + P(x,y) becomes linear
# in t. Both output components must vanish on all increasing triples.
+ VectorConstruction
  ro :mode, :width, :copies, :basis, :rules, :vector, :adjoint, :factor

  ro :vectors, :adjoints

  -> new(@vector,@adjoint)
    @vectors = []
    @adjoints = []
    @mode = @adjoint == nil ? :vector : (@vector == nil ? :adjoint : :mixed)
    @copies = 1
    @basis = []
    @rules = []
    if @vector != nil
      @vectors.push([@vector,Q_ONE])
      @rules.push(BracketProduction.new(@vector.part,1,[0],0,nil,:vector))
    if @adjoint != nil
      @rules.push(BracketProduction.new(@adjoint.part,1,[0],@rules.size,nil,:adjoint))
    @width = @rules.size
    @factor = nil

  -> accumulate(i,j,k,constant,linear,outer)
    v = @vector.values[i*@d+j]
    v.each -> (l,q)
      poly_add_scaled!(constant,@vector.values[l*@d+k],q)
      if @adjoint != nil
        poly_add_scaled!(outer,@adjoint.values[l*@d+k],q)
    if @adjoint != nil
      a = @adjoint.values[i*@d+j]
      poly_add_scaled!(linear,@lie.apply(a,k),Q_ONE)

  -> fit(search,@d)
    @lie = search.lie
    @d.times -> (i)
      j = i+1
      while j < @d
        k = j+1
        while k < @d
          constant = {}
          linear = {}
          outer = {}
          accumulate(i,j,k,constant,linear,outer)
          accumulate(j,k,i,constant,linear,outer)
          accumulate(k,i,j,constant,linear,outer)
          if !outer.empty?()
            return nil
          if !linear.empty?()
            if @factor == nil
              pivot = linear.keys.sort[0]
              @factor = q_div(q_neg(constant[pivot] || Q_ZERO),linear[pivot])
              if q_zero?(@factor)
                return nil
            poly_add_scaled!(constant,linear,@factor)
          if !constant.empty?()
            return nil
          k += 1
        j += 1
    if @adjoint != nil
      if @factor == nil
        return nil
      @adjoints = [[@adjoint,@factor]]
    self

  -> combine(@vectors,@adjoints,width)
    @width = width
    @rules = []
    (@vectors+@adjoints).each_with_index -> (pair,i)
      p = pair[0]
      @rules.push(BracketProduction.new(p.part,1,[0],i,nil,p.target))
    self

  -> value(terms,id)
    out = {}
    terms.each -> (entry) poly_add_scaled!(out,entry[0].values[id],entry[1])
    out

# Extend the torus by the zero weights in V. On each repeated weight
# space try a separating element of the new torus, then check the
# transported bracket against the entire torus in GradedRoots.
+ BracketFrame
  ro :diagonal

  -> new(@table,@system,@offset,torus = nil)
    @n = @table.size
    @diagonal = torus == nil ? (@offset == 0 ? [] : @system.diagonal.dup()) : torus.dup()
    @system.space.action.size.times -> (i)
      if @system.coroots.all?(-> (h) q_zero?(h[i]))
        @diagonal.push(@offset+i)
    @groups = {}
    @n.times -> (i)
      if !@diagonal.include?(i)
        if @offset == 0
          key = @system.coroots.map(-> (h) h[i]).to_s
        else
          key = (torus || @system.diagonal).map(-> (z) entry(z,i,i)).to_s
        if @groups[key] == nil
          @groups[key] = []
        @groups[key].push(i)

  -> entry(z,i,j)
    row = @table[z][j]
    row == nil ? Q_ZERO : (row[i] || Q_ZERO)

  -> repeated?()
    @groups.values.any?(-> (ids) ids.size > 1)

  -> split(ids)
    # Each pair of distinct weights collides on (1,t,...,t^(r-1))
    # at most r-1 times. This covers every rational split block with
    # distinct joint weights, even when no single generator separates it.
    if @diagonal.empty?()
      return nil
    bound = (@diagonal.size-1)*ids.size*(ids.size-1)/2
    (bound+1).times -> (t)
      matrix = []
      ids.each -> (i)
        row = {}
        ids.each_with_index -> (j,k)
          q = Q_ZERO
          @diagonal.reverse.each -> (z)
            q = q_add(q_mul([t,1],q),entry(z,i,j))
          if !q_zero?(q)
            row[k] = q
        matrix.push(row)
      spectrum = RationalSpectrum.new(matrix)
      values = spectrum.values()
      if values.size != ids.size
        next
      basis = spectrum.basis(values.reverse)
      if basis != nil
        return basis
    nil

  -> discover()
    cols = []
    @n.times -> (i) cols.push({i => Q_ONE})
    @groups.each -> (_,ids)
      if ids.size < 2
        next
      basis = split(ids)
      if basis == nil
        return nil
      basis.each_with_index -> (v,i)
        col = {}
        v.each -> (j,q) col[ids[j]] = q
        cols[ids[i]] = col
    RationalBasis.new(cols).solve()

  -> transported(chart,i,j)
    result = {}
    chart.columns[i].each -> (k,p)
      chart.columns[j].each -> (l,q)
        term = @table[k][l]
        if term != nil
          poly_add_scaled!(result,term,q_mul(p,q))
    chart.coordinates(result)

# Rational points on an affine system of quadrics. Columns [0,n²)
# encode products, followed by the n linear columns and the constant.
# A specialized search can propose extra sections and test a point
# against further conditions before accepting it.
+ RationalQuadratics
  ro :width, :attempts, :linear, :one

  -> new(width,@rows,height)
    init_quadratics(width,height)

  -> init_quadratics(@width,@height)
    @linear = @width*@width
    @one = @linear+@width
    @attempts = 0

  -> split_parameters(pivots,index)
    []

  -> accept_point(values)
    values

  -> product(i,j)
    i <= j ? i*@width+j : j*@width+i

  # Homogenize affine rows with x_width = 1. For Q(e) != 0, Q splits
  # over the rationals precisely when B(e,x)^2 - 4Q(e)Q(x) is the
  # square of a rational linear form. Here B is the polarization of Q.
  -> monomial(i,j)
    if i == @width || j == @width
      return @linear+(i == @width ? j : i)
    product(i,j)

  -> axes(id)
    id >= @linear ? [id-@linear,@width] : [id / @width,id % @width]

  -> square(row)
    out = {}
    row.each -> (i,a)
      row.each -> (j,b)
        id = monomial(i-@linear,j-@linear)
        poly_add_scaled!(out,{id => q_mul(a,b)},Q_ONE)
    out

  -> factors(row)
    # Prefer a coordinate vector. With zero diagonal any nonzero
    # cross term gives a usable sum of two coordinate vectors.
    k = row.keys[0]
    row.each -> (id,_)
      ij = axes(id)
      if ij[0] == ij[1]
        k = id
        break
    at = axes(k)
    polar = {}
    row.each -> (id,q)
      ij = axes(id)
      if at.include?(ij[0])
        poly_add_scaled!(polar,{@linear+ij[1] => q},Q_ONE)
      if at.include?(ij[1])
        poly_add_scaled!(polar,{@linear+ij[0] => q},Q_ONE)
    delta = square(polar)
    poly_add_scaled!(delta,row,q_mul([-4,1],row[k]))
    if delta.empty?()
      return [polar]
    delta.each -> (id,q)
      ij = axes(id)
      if ij[0] != ij[1]
        next
      a = form_square_root(q)
      if a == nil
        return nil
      root = {@linear+ij[0] => a}
      (@width+1).times -> (j)
        cross = delta[monomial(ij[0],j)]
        if j != ij[0] && cross != nil
          root[@linear+j] = q_div(cross,q_mul([2,1],a))
      if poly_key(square(root)) != poly_key(delta)
        return nil
      out = []
      [Q_ONE,Q_NEG_ONE].each -> (sign)
        relation = polar.dup()
        poly_add_scaled!(relation,root,sign)
        out.push(relation)
      return out
    nil

  -> reduce(fixed,relations)
    sys = LinearConstraints.new()
    @rows.each -> (row) sys.eliminate(row.dup(),0)
    relations.each -> (row) sys.eliminate(row.dup(),0)
    fixed.each -> (i,q)
      row = {@linear+i => Q_ONE}
      if !q_zero?(q)
        row[@one] = q_neg(q)
      sys.eliminate(row,i)
    expanded = {}
    while sys.pivots[@one] == nil
      fresh = sys.pivots.keys.select(-> (id) id >= @linear && !expanded[id])
      if fresh.empty?()
        return sys.pivots
      fresh.each -> (id)
        rel = sys.pivots[id][0].dup()
        expanded[id] = true
        @width.times -> (i)
          row = {}
          rel.each -> (j,q)
            term = j == @one ? @linear+i : product(i,j-@linear)
            row[term] = q
          sys.eliminate(row,id)
    nil

  # A univariate quadratic fixes the next coordinate up to two
  # choices, with no coefficient bound. Fail on irrational branches.
  -> roots(b,c)
    delta = q_sub(q_mul(b,b),q_mul([4,1],c))
    if q_zero?(delta)
      return [q_div(q_neg(b),[2,1])]
    r = form_square_root(delta)
    if r == nil
      return []
    [q_div(q_sub(r,b),[2,1]),q_div(q_sub(q_neg(r),b),[2,1])]

  -> solve(fixed = {},relations = [])
    if @height == nil && @attempts >= 512
      return nil
    @attempts += 1
    pivots = reduce(fixed,relations)
    if pivots == nil
      return nil
    free = []
    @width.times -> (i)
      if pivots[@linear+i] == nil
        free.push(i)
    if free.empty?()
      values = []
      @width.times -> (i) values.push(q_neg(pivots[@linear+i][0][@one] || Q_ZERO))
      return accept_point(values)

    index = free[0]
    values = nil
    free.each -> (i)
      id = product(i,i)
      if pivots[id] == nil
        next
      eq = pivots[id][0]
      if eq.keys.all?(-> (k) k == id || k == @linear+i || k == @one)
        index = i
        values = roots(eq[@linear+i] || Q_ZERO,eq[@one] || Q_ZERO)
        break
    if values == nil
      # Branch on exact linear factors before assigning any free
      # coordinate. Reduction ensures that only free variables remain.
      pivots.each -> (id,pair)
        if id >= @linear || !free.include?(id / @width) || !free.include?(id % @width)
          next
        choices = factors(pair[0])
        if choices != nil
          choices.each -> (relation)
            job = solve(fixed,relations+[relation])
            if job != nil
              return job
          return nil
      probes = free.size == 1 ? split_parameters(pivots,index) : []
      probes.each -> (q)
        job = assign(fixed,index,q,relations)
        if job != nil
          return job
      # Reduced integer pairs (denominator,numerator) cover all
      # rationals without duplicates. Stream them to allow early exit.
      found = nil
      visit = -> (q)
        if !probes.include?(q)
          found = assign(fixed,index,q,relations)
        found != nil || (@height == nil && @attempts >= 512)
      RationalDirections.new(2).scalars(@height || 5,visit)
      return found
    values.each -> (q)
      job = assign(fixed,index,q,relations)
      if job != nil
        return job
    nil

  -> assign(fixed,index,q,relations)
    branch = fixed.dup()
    branch[index] = q
    solve(branch,relations)

# Solve the Jacobi equations in the whole space of alternating maps.
# With B = sum b_i P_i and C = sum c_i A_i the two components are
# cyclic B(B(x,y),z) + C(x,y)z and cyclic C(B(x,y),z).
# Coefficients are rational unknowns. Eliminate products before linear
# terms, then multiply every new linear relation by each variable.
+ ProjectionPencil < RationalQuadratics
  ro :mode, :copies

  -> new(@vectors,@adjoints,height = nil)
    @mode = @adjoints.empty?() ? :pencil : (@vectors.empty?() ? :moments : :coupled)
    @copies = 1
    init_quadratics(@vectors.size+@adjoints.size,height)

  -> add(rows,index,id,q)
    if rows[index] == nil
      rows[index] = {}
    poly_add_scaled!(rows[index],{id => q},Q_ONE)

  -> cyclic(rows,i,j,k)
    @vectors.each_with_index -> (p,a)
      p.values[i*@d+j].each -> (l,q)
        @maps.each_with_index -> (r,b)
          offset = b < @vectors.size ? 0 : @d
          r.values[l*@d+k].each -> (h,t)
            add(rows,offset+h,product(a,b),q_mul(q,t))
    @adjoints.each_with_index -> (p,a)
      @lie.apply(p.values[i*@d+j],k).each -> (h,t)
        add(rows,h,@linear+@vectors.size+a,t)

  -> equations()
    sys = LinearConstraints.new()
    @d.times -> (i)
      j = i+1
      while j < @d
        k = j+1
        while k < @d
          rows = {}
          cyclic(rows,i,j,k)
          cyclic(rows,j,k,i)
          cyclic(rows,k,i,j)
          rows.each -> (h,row) sys.eliminate(row,h)
          k += 1
        j += 1
    sys.pivots.values.map(-> (p) p[0])

  # Parameterize y² = a t² + b t + c by lines through a rational
  # point. In particular a rational root gives (t0,0), and any slope
  # s with s² != a gives t = t0 + (2a t0 + b)/(s²-a).
  -> secants(a,b,c)
    if q_zero?(a)
      return q_zero?(b) ? [] : [q_div(q_sub(Q_ONE,c),b)]
    points = roots(q_div(b,a),q_div(c,a))
    if !points.empty?()
      origin = points[0]
      y = Q_ZERO
    else
      origin = Q_ZERO
      y = form_square_root(c)
      if y == nil
        return []
    out = []
    derivative = q_add(b,q_mul([2,1],q_mul(a,origin)))
    [Q_ONE,[2,1],[3,1],Q_NEG_ONE].each -> (s)
      den = q_sub(q_mul(s,s),a)
      if !q_zero?(den)
        num = q_sub(derivative,q_mul([2,1],q_mul(y,s)))
        if !q_zero?(num)
          out.push(q_add(origin,q_div(num,den)))
    out

  # For a one-parameter family, require a rational split on a repeated
  # weight. The discriminant of ad(z) on a double weight is quadratic
  # in t. If it is affine, prescribe eigenvalue gap one and solve for t.
  -> split_parameters(pivots,index)
    if !@adjoints.empty?()
      if @vectors.empty?() && @adjoints.size == 1
        return moment_parameters()
      return []
    constant = {}
    slope = {index => Q_ONE}
    @width.times -> (i)
      if i != index
        row = pivots[@linear+i][0]
        constant[i] = q_neg(row[@one] || Q_ZERO)
        slope[i] = q_neg(row[@linear+index] || Q_ZERO)
    groups = {}
    torus = []
    @d.times -> (i)
      w = @lie.system.coroots.map(-> (h) h[i])
      if w.all?(-> (q) q_zero?(q))
        torus.push(i)
      else
        if groups[w.to_s] == nil
          groups[w.to_s] = []
        groups[w.to_s].push(i)
    out = []
    groups.each -> (_,ids)
      if ids.size != 2
        next
      torus.each -> (z)
        base = block(z,ids,constant)
        step = block(z,ids,slope)
        a = discriminant(step)
        c = discriminant(base)
        both = []
        base.each_with_index -> (q,i) both.push(q_add(q,step[i]))
        b = q_sub(q_sub(discriminant(both),c),a)
        secants(a,b,c).each -> (t)
          if !out.include?(t)
            out.push(t)
    out

  # For [x,y] = t A(x,y) the square of ad(z) on a module
  # weight line is -t A(z,x)z. With z of weight zero, prescribe
  # eigenvalues ±1 on the corresponding two-dimensional block.
  # This can find the right square class far outside a height box.
  -> moment_parameters()
    out = []
    @d.times -> (z)
      if @lie.system.coroots.all?(-> (h) q_zero?(h[z]))
        @d.times -> (i)
          a = @adjoints[0].values[z*@d+i]
          if !a.empty?()
            row = @lie.apply(a,z)
            if row.size == 1 && row[i] != nil
              t = q_div(Q_NEG_ONE,row[i])
              if !out.include?(t)
                out.push(t)
    out

  -> block(z,ids,coeffs)
    entries = []
    ids.each -> (i)
      ids.each -> (j)
        s = Q_ZERO
        coeffs.each -> (k,q)
          term = @vectors[k].values[z*@d+j][i]
          if term != nil
            s = q_add(s,q_mul(q,term))
        entries.push(s)
    entries

  -> discriminant(v)
    diff = q_sub(v[0],v[3])
    q_add(q_mul(diff,diff),q_mul([4,1],q_mul(v[1],v[2])))

  -> accept_point(values)
    terms = [[],[]]
    @maps.each_with_index -> (p,i)
      q = values[i]
      if !q_zero?(q)
        terms[i < @vectors.size ? 0 : 1].push([p,q])
    if (!@vectors.empty?() && terms[0].empty?()) || (!@adjoints.empty?() && terms[1].empty?())
      return nil
    v = terms[0].empty?() ? nil : terms[0][0][0]
    a = terms[1].empty?() ? nil : terms[1][0][0]
    job = VectorConstruction.new(v,a)
    job.combine(terms[0],terms[1],@width)
    @lie.realize(job) ? job : nil

  -> discover(search,@d)
    @lie = search.lie
    @maps = @vectors+@adjoints
    @rows = equations()
    # Scaling V sends (B,C) to (sB,s²C). Normalizing B is safe, but
    # normalizing C alone to ±1 could lose a rational square class.
    if @vectors.empty?()
      return solve({})
    fixed = {}
    @vectors.size.times -> (i)
      fixed[i] = Q_ONE
      job = solve(fixed)
      if job != nil
        return job
      fixed[i] = Q_ZERO
    nil
