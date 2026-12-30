# Matrices use sparse columns with exact rational coefficients.
-> operator_commutator(x,y,k)
  out = {}
  y[k].each -> (j,q) poly_add_scaled!(out,x[j],q)
  x[k].each -> (j,q) poly_add_scaled!(out,y[j],q_neg(q))
  out

# Reconstruct a representation from images of Lie generators. The table
# and generator columns are in an arbitrary rational basis. Insert the
# ideal first so that different representatives give the same operator.
# Plan the entire traversal once, independently of module dimension.
+ OperatorPaths
  ro :steps, :checks, :depth, :letters, :rank

  -> new(@table, @letters, ideal = [])
    @n = @table.size
    @span = SparseConstraints.new()
    @steps = []
    @checks = []
    @levels = []
    @depth = 0
    ideal.each -> (v)
      if insert(v)
        @steps.push(nil)
        @levels.push(0)
    @dead = @steps.size
    @rank = @n-@dead
    @letters.each_with_index -> (v,i) visit(v,i,nil,1)
    # Every independent word is a parent exactly once. Jacobi allows
    # us to extend only by letters, even when a sum has many outputs.
    j = @dead
    while j < @steps.size
      parent = @span.samples[j]
      @letters.each_with_index -> (v,i)
        visit(bracket(v,parent),i,j,@levels[j]+1)
      j += 1
    if @steps.size != @n
      raise "roots: simple generators do not span the quotient"
    @axes = []
    @n.times -> (i)
      row = {}
      @span.pivots[i][1].each -> (k,q)
        if k >= @dead
          row[k] = q
      @axes.push(row)
    @dead.times -> (j)
      @n.times -> (i)
        if !coordinates(bracket({i => Q_ONE},@span.samples[j])).empty?()
          raise "roots: kernel is not an ideal"
    @checks.each -> (edge)
      edge[2] = coordinates(edge[2])

  -> insert(v)
    v.each -> (i,q)
      if i < 0 || i >= @n || q_zero?(q)
        raise "roots: invalid sparse quotient vector"
    before = @span.samples.size
    if before < @n
      @span.eliminate(v.dup(),v)
    @span.samples.size > before

  -> visit(v,i,parent,level)
    if insert(v)
      @steps.push([i,parent])
      @levels.push(level)
      if level > @depth
        @depth = level
    else
      # Retain every relation, including zero brackets and repeated
      # letters. A spanning tree alone cannot certify consistency.
      @checks.push([i,parent,v])

  -> bracket(u,v)
    out = {}
    u.each -> (i,a)
      v.each -> (j,b)
        row = @table[i][j]
        if row != nil
          poly_add_scaled!(out,row,q_mul(a,b))
    out

  -> coordinates(v)
    out = {}
    v.each -> (i,q) poly_add_scaled!(out,@axes[i],q)
    out

  -> column(ops,images,edge,k)
    x = ops[edge[0]]
    if edge[1] == nil
      return x[k]
    operator_commutator(x,images[edge[1]],k)

  -> evaluate(ops)
    if ops.empty?() || ops.size != @letters.size
      raise "roots: missing generator images"
    d = ops[0].size
    ops.each -> (op)
      if op.size != d
        raise "roots: incompatible generator dimensions"
    images = []
    @steps.each -> (edge)
      if edge == nil
        images.push(nil)
      elsif edge[1] == nil
        images.push(ops[edge[0]])
      else
        cols = []
        d.times -> (k) cols.push(column(ops,images,edge,k))
        images.push(cols)
    @checks.each -> (edge)
      d.times -> (k)
        residual = column(ops,images,edge,k)
        if edge[1] == nil
          residual = residual.dup()
        edge[2].each -> (j,q) poly_add_scaled!(residual,images[j][k],q_neg(q))
        if !residual.empty?()
          raise "roots: inconsistent operator paths"
    result = []
    @axes.each -> (row)
      cols = []
      d.times -> (k)
        col = {}
        row.each -> (j,q) poly_add_scaled!(col,images[j][k],q)
        cols.push(col)
      result.push(cols)
    result

-> fundamental_paths(lie)
  letters = []
  lie.roots.simple.each_with_index -> (k,i)
    j,scale = lie.roots.opposite[i]
    letters.push({k => Q_ONE})
    letters.push({j => scale})
  OperatorPaths.new(lie.table,letters)
