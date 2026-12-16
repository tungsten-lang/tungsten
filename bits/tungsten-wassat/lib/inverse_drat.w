# Recover the two products of a shuffled square inverse miter. Prove
# AB = I from the input, reduce A and B to I, then walk the basis
# changes backwards to prove BA = I in the original coordinates.
use rank_drat
use residue_drat

+ WassatRankDRAT
  # Product outputs can have either polarity. Index x AND y by the
  # signed inputs, including a reverse implication shortened to a
  # binary subclause by preprocessing.
  -> gates(clauses)
    edges = {}; rows = {}; short = []; factors = {}
    @inputs = {}; @outputs = {}; @wide = []
    clauses.each -> (c)
      if c.size > 3
        return false unless @wide.empty?
        @wide = c
      elsif c.size >= 2
        rows[c.sort.join(",")] = true
        if c.size == 2
          c.each -> (x)
            z = 0-x
            edges[z] = [] unless edges.has_key?(z)
            edges[z].push(c[0]+c[1]-x)
    @width = 2
    while @width*@width < @wide.size
      @width += 1
    return false if @width > 8 || @width*@width != @wide.size
    @size = @width
    edges.keys.each -> (z)
      xs = edges[z]
      return false if xs.size > 64
      i = 0
      while i < xs.size
        x = xs[i]; j = 0
        while j < i
          y = xs[j]; j += 1
          next if x.abs == y.abs || x.abs == z.abs || y.abs == z.abs
          if rows.has_key?([z,0-x,0-y].sort.join(","))
            @inputs[z] = [x,y]; factors[x] = true; factors[y] = true
          elsif rows.has_key?([z,0-x].sort.join(",")) || rows.has_key?([z,0-y].sort.join(",")) || rows.has_key?([0-x,0-y].sort.join(","))
            short.push([z,x,y])
        i += 1
    short.each -> (gate)
      z = gate[0]; x = gate[1]; y = gate[2]
      next if @inputs.has_key?(z) || factors.has_key?(z) || factors.has_key?(0-z)
      @inputs[z] = [x,y] if factors.has_key?(x) && factors.has_key?(y)
    @inputs.keys.each -> (z)
      pair = @inputs[z]
      @outputs[pair.sort.join(",")] = z
    !@inputs.empty?

  # Only expand complete parity tables with two known operands.
  # Keep all terms, including repetitions, so that assigning the
  # products propagates through every gate used to derive the entry.
  -> polynomials(clauses)
    eqs = WassatResidueDRAT.new(@formula,@out,@deadline).equations(clauses)
    known = {}; @left = {}; @errors = {}
    @inputs.keys.each -> (z) known[z.abs] = [[z],z < 0 ? 1 : 0]
    before = 0
    while known.size > before
      return false if clock_ms() >= @deadline
      before = known.size
      eqs.each -> (eq)
        xs = eq[0]; next unless xs.size == 3
        missing = 0; terms = []; bit = eq[1]; count = 0
        xs.each -> (x)
          if known.has_key?(x)
            terms += known[x][0]; bit ^= known[x][1]
          else
            count += 1; missing = x
        known[missing] = [terms,bit] if count == 1 && terms.size <= @width
    left = []; right = []
    eqs.each -> (eq)
      xs = eq[0]; next unless xs.size == 2
      u = known[xs[0]]; v = known[xs[1]]
      next if u == nil || v == nil
      terms = u[0]+v[0]; bit = eq[1] ^ u[1] ^ v[1]
      next unless terms.size == @width
      @left[terms.sort.join(",")] = bit
      left.push(terms) if bit == 1
    @wide.each -> (x)
      poly = known[x.abs]
      return false if poly == nil || poly[0].size != @width
      bit = poly[1] ^ (x < 0 ? 1 : 0)
      @errors[poly[0].sort.join(",")] = [x,bit]
      right.push(poly[0]) if bit == 1
    return false unless left.size == @size && right.size == @size && @errors.size == @wide.size
    recover(left,right)

  # A diagonal entry of each product shares exactly one monomial
  # with each diagonal entry of the other. Bipartition the factors
  # to distinguish the matrices, up to simultaneous transposition.
  -> recover(left,right)
    color = {}
    @inputs.values.each -> (pair)
      next if color.has_key?(pair[0])
      color[pair[0]] = 0; before = 0
      while color.size > before
        before = color.size
        @inputs.values.each -> (edge)
          x = edge[0]; y = edge[1]
          color[y] = 1-color[x] if color.has_key?(x) && !color.has_key?(y)
          color[x] = 1-color[y] if color.has_key?(y) && !color.has_key?(x)
    left.each -> (u)
      a = []; b = []
      right.each -> (v)
        shared = u.select -> (z) v.include?(z)
        return false unless shared.size == 1
        pair = @inputs[shared[0]]
        side = color[pair[0]]
        a.push(pair[side]); b.push(pair[1-side])
      @a.push(a); @b.push(b)
    true

  -> entry(a,b)
    terms = []; k = 0
    while k < @width
      z = @outputs[[a[k],b[k]].sort.join(",")]
      return [] if z == nil
      terms.push(z); k += 1
    terms

  -> column(matrix,i)
    matrix.map -> (line) line[i]

  -> identify(cell,terms)
    k = 0
    while k < @width
      relate(terms[k],cell[0][k],0,[])
      k += 1

  # Undo a controlled addition of a vector. Under the control the
  # difference of the two dot products is the reference dot product.
  # Otherwise each term, and hence each prefix, stays unchanged.
  -> restore(old,cur,ref,common,g)
    k = 0
    while k < @width
      x = old[0][k]; y = cur[0][k]; z = ref[0][k]
      relate(x,y,z,[common[k]],0-g)
      relate(x,y,0,[common[k]],g)
      if k > 0
        relate(old[1][k],cur[1][k],ref[1][k],[x,z],0-g)
        relate(old[1][k],cur[1][k],0,[x],g)
      k += 1

  # Undo the operation on B first, replacing row s of BA. Only the
  # (s,d) entry of the identity changes, to g. Undoing the operation
  # on A changes column d and cancels that same bit.
  -> undo(op)
    s = op[0]; d = op[1]; g = op[2]; before = op[3]
    k = 0
    while k < @width
      @b[k][s] = before[k][1]; k += 1
    j = 0
    while j < @width
      common = column(@a,j); cur = dot(column(@b,s),common)
      restore(@ba[s][j],cur,@ba[d][j],common,g)
      @ba[s][j] = cur
      x = value(cur)
      if j == d
        relate(x,g,0,[])
      else
        derive([j == s ? x : 0-x],[g])
      j += 1
    k = 0
    while k < @width
      @a[k][d] = before[k][0]; k += 1
    i = 0
    while i < @width
      common = column(@b,i); cur = dot(common,column(@a,d))
      restore(@ba[i][d],cur,@ba[i][s],common,g)
      @ba[i][d] = cur
      x = value(cur)
      derive([i == d ? x : 0-x],[g])
      i += 1

  -> inverse
    return false if @nv < 8 || @nv > 4096 || @formula["flat_ncl"] > 20000
    clauses = wassat_formula_clauses(@formula)
    return false unless gates(clauses) && polynomials(clauses)
    i = 0
    while i < @width
      line = []; j = 0
      while j < @width
        a = @a[i]; b = @b[j]; terms = entry(a,b)
        return false if terms.empty? || @left[terms.sort.join(",")] != (i == j ? 1 : 0)
        cell = dot(a,b); identify(cell,terms)
        x = value(cell); derive([i == j ? x : 0-x],terms)
        line.push(cell); j += 1
      @dots.push(line); i += 1
    return false unless reduce
    @ba = []; i = 0
    while i < @width
      line = []; j = 0
      while j < @width
        line.push(dot(column(@b,i),column(@a,j))); j += 1
      @ba.push(line); i += 1
    while !@history.empty?
      return false if clock_ms() >= @deadline
      undo(@history.pop)
    i = 0
    while i < @width
      j = 0
      while j < @width
        terms = entry(column(@b,i),column(@a,j)); key = terms.sort.join(",")
        error = @errors[key]
        return false if error == nil || error[1] != (i == j ? 1 : 0)
        @errors.delete(key)
        identify(@ba[i][j],terms)
        derive([0-error[0]],terms); j += 1
      i += 1
    return false unless @errors.empty?
    @out.clause
    true
