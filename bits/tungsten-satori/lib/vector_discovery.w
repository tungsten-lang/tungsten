# When V occurs in its exterior square, an alternating projection P
# can be a bracket on V itself, or a term in [V,V] alongside the
# adjoint projection A. Normalize the nonzero coefficient of P to one
# by scaling V. Jacobi for [x,y] = t A(x,y) + P(x,y) becomes linear
# in t. Both output components must vanish on all increasing triples.
+ VectorConstruction
  ro :mode, :width, :copies, :basis, :rules, :vector, :adjoint, :factor

  -> new(@vector,@adjoint)
    @mode = @adjoint == nil ? :vector : :mixed
    @copies = 1
    @basis = []
    @rules = [BracketProduction.new(@vector.part,1,[0],0,nil,:vector)]
    if @adjoint != nil
      @rules.push(BracketProduction.new(@adjoint.part,1,[0],1,nil,:adjoint))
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
    if @adjoint != nil && @factor == nil
      return nil
    self

# In a mixed bracket an old root and a vector can have the same
# weight. Extend the torus by the zero-weight vectors, then split
# each double weight by the action of a new torus element. Keep an
# exact map back to the direct sum for the transport certificate.
+ BracketFrame
  ro :diagonal

  -> new(@table,@system,@offset)
    @n = @table.size
    @diagonal = @offset == 0 ? [] : @system.diagonal.dup()
    @system.space.action.size.times -> (i)
      if @system.coroots.all?(-> (h) q_zero?(h[i]))
        @diagonal.push(@offset+i)

  -> entry(z,i,j)
    row = @table[z][j]
    row == nil ? Q_ZERO : (row[i] || Q_ZERO)

  -> split_pair(i,j)
    @diagonal.each -> (z)
      a = entry(z,i,i)
      b = entry(z,i,j)
      c = entry(z,j,i)
      d = entry(z,j,j)
      diff = q_sub(a,d)
      delta = q_add(q_mul(diff,diff),q_mul([4,1],q_mul(b,c)))
      root = form_square_root(delta)
      if root == nil
        next
      vectors = []
      [root,q_neg(root)].each -> (s)
        lambda = q_div(q_add(q_add(a,d),s),[2,1])
        sys = LinearConstraints.new()
        first = {}
        second = {}
        poly_add_scaled!(first,{0 => Q_ONE},q_sub(a,lambda))
        poly_add_scaled!(first,{1 => Q_ONE},b)
        poly_add_scaled!(second,{0 => Q_ONE},c)
        poly_add_scaled!(second,{1 => Q_ONE},q_sub(d,lambda))
        sys.eliminate(first,0)
        sys.eliminate(second,1)
        v = {}
        sys.kernel(2)[0].each -> (index,q) v[index == 0 ? i : j] = q
        vectors.push(v)
      return vectors
    nil

  -> discover()
    groups = {}
    cols = []
    @n.times -> (i)
      cols.push({i => Q_ONE})
      if !@diagonal.include?(i)
        key = @system.diagonal.map(-> (z) entry(z,i,i)).to_s
        if groups[key] == nil
          groups[key] = []
        groups[key].push(i)
    groups.each -> (_,ids)
      if ids.size > 2
        return nil
      if ids.size == 2
        pair = split_pair(ids[0],ids[1])
        if pair == nil
          return nil
        cols[ids[0]] = pair[0]
        cols[ids[1]] = pair[1]
    RationalBasis.new(cols).solve()

  -> transported(chart,i,j)
    result = {}
    chart.columns[i].each -> (k,p)
      chart.columns[j].each -> (l,q)
        term = @table[k][l]
        if term != nil
          poly_add_scaled!(result,term,q_mul(p,q))
    chart.coordinates(result)
