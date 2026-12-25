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

  -> new(@table,@system,@offset)
    @n = @table.size
    @diagonal = @offset == 0 ? [] : @system.diagonal.dup()
    @system.space.action.size.times -> (i)
      if @system.coroots.all?(-> (h) q_zero?(h[i]))
        @diagonal.push(@offset+i)
    @groups = {}
    @n.times -> (i)
      if !@diagonal.include?(i)
        if @offset == 0
          key = @system.coroots.map(-> (h) h[i]).to_s
        else
          key = @system.diagonal.map(-> (z) entry(z,i,i)).to_s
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

# Solve the Jacobi equations in the whole space of alternating maps.
# With B = sum b_i P_i and C = sum c_i A_i the two components are
# cyclic B(B(x,y),z) + C(x,y)z and cyclic C(B(x,y),z).
# Coefficients are rational unknowns. Eliminate products before linear
# terms, then multiply every new linear relation by each variable.
+ ProjectionPencil
  ro :mode, :copies, :width, :attempts

  -> new(@vectors,@adjoints)
    @mode = @adjoints.empty?() ? :pencil : (@vectors.empty?() ? :moments : :coupled)
    @copies = 1
    @width = @vectors.size+@adjoints.size
    @linear = @width*@width
    @one = @linear+@width
    @attempts = 0

  -> product(i,j)
    i <= j ? i*@width+j : j*@width+i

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

  -> reduce(fixed)
    sys = LinearConstraints.new()
    @rows.each -> (row) sys.eliminate(row.dup(),0)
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

  # For a one-parameter family, require a rational split on a repeated
  # weight. The discriminant of ad(z) on a double weight is quadratic
  # in t. If it is affine, prescribe eigenvalue gap one and solve for t.
  -> split_parameters(pivots,index)
    if !@adjoints.empty?()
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
        if !q_zero?(discriminant(step))
          next
        c = discriminant(base)
        both = []
        base.each_with_index -> (q,i) both.push(q_add(q,step[i]))
        b = q_sub(discriminant(both),c)
        if !q_zero?(b)
          t = q_div(q_sub(Q_ONE,c),b)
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

  -> solve(fixed)
    if @attempts >= 512
      return nil
    @attempts += 1
    pivots = reduce(fixed)
    if pivots == nil
      return nil
    free = []
    @width.times -> (i)
      if pivots[@linear+i] == nil
        free.push(i)
    if free.empty?()
      terms = [[],[]]
      @maps.each_with_index -> (p,i)
        q = pivots[@linear+i][0][@one]
        if q != nil
          terms[i < @vectors.size ? 0 : 1].push([p,q_neg(q)])
      if (!@vectors.empty?() && terms[0].empty?()) || (!@adjoints.empty?() && terms[1].empty?())
        return nil
      v = terms[0].empty?() ? nil : terms[0][0][0]
      a = terms[1].empty?() ? nil : terms[1][0][0]
      job = VectorConstruction.new(v,a)
      job.combine(terms[0],terms[1],@width)
      return @lie.realize(job) ? job : nil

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
      # Only undetermined parameters use a finite set of sections.
      values = [Q_ONE,Q_NEG_ONE,Q_ZERO,[2,1],[-2,1],[1,2],[-1,2],[3,1],[-3,1],[1,3],[-1,3]]
      if free.size == 1
        values = split_parameters(pivots,index)+values
    values.each -> (q)
      branch = fixed.dup()
      branch[index] = q
      job = solve(branch)
      if job != nil
        return job
    nil

  -> discover(search,@d)
    @lie = search.lie
    @maps = @vectors+@adjoints
    @rows = equations()
    # Scaling V sends (B,C) to (sB,s²C). Cover projective space by
    # fixing the first nonzero vector coefficient to one.
    fixed = {}
    # For a purely adjoint output the scale has two possible signs.
    count = @vectors.empty?() ? @width : @vectors.size
    scales = @vectors.empty?() ? [Q_ONE,Q_NEG_ONE] : [Q_ONE]
    count.times -> (i)
      scales.each -> (s)
        fixed[i] = s
        job = solve(fixed)
        if job != nil
          return job
      fixed[i] = Q_ZERO
    nil
