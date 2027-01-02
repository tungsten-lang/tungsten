# Exact Clebsch-Gordan maps. A weight can support several independent
# primitive vectors. Use all nullspace columns, even at the same label.
+ HighestTensor < HighestNotation
  ro :basis, :blocks, :starts

  -> new(@cartan,left,right,limit)
    @l = @cartan.size
    if left.size != @l || right.size != @l
      raise "roots: mismatched tensor ranks"
    @left = HighestCertificate.new(@cartan,left,limit,true)
    @m = @left.model.weights.size
    @right = HighestCertificate.new(@cartan,right,limit / @m,true)
    @n = @right.model.weights.size
    @total = @m*@n
    @blocks = []
    @starts = [0]
    @columns = []
    @models = {}
    spaces = {}
    @left.model.weights.each_with_index -> (u,b)
      @right.model.weights.each_with_index -> (v,c)
        weight = []
        @l.times -> (i) weight.push(u[i]+v[i])
        if weight.any?(-> (x) x < 0)
          next
        id = weight.join(",")
        if spaces[id] == nil
          spaces[id] = [weight,[]]
        spaces[id][1].push(b*@n+c)
    spaces.each -> (key,pair)
      weight,indices = pair
      primitive(indices).each -> (seed)
        if @models[key] == nil
          @models[key] = HighestCertificate.new(@cartan,weight,@total,true)
        extend(@models[key],seed)
    if @columns.size != @total
      raise "roots: tensor summands do not cover the product"
    @basis = RationalBasis.new(@columns).solve()
    if @basis == nil
      raise "roots: singular tensor embeddings"

  # Tensor generators act on sparse columns. Never allocate a dense
  # Kronecker product, even when a weight space has many copies.
  -> act(a,b,v)
    out = {}
    v.each -> (k,q)
      x = k / @n
      y = k % @n
      a[x].each -> (j,c) poly_add_scaled!(out,{j*@n+y => c},q)
      b[y].each -> (j,c) poly_add_scaled!(out,{x*@n+j => c},q)
    out

  -> primitive(indices)
    rows = {}
    indices.each_with_index -> (k,b)
      @l.times -> (i)
        image = act(@left.model.up[i],@right.model.up[i],{k => Q_ONE})
        image.each -> (j,q)
          id = i*@total+j
          if rows[id] == nil
            rows[id] = {}
          rows[id][b] = q
    eq = LinearConstraints.new()
    rows.each -> (id,row) eq.eliminate(row,id)
    eq.kernel(indices.size).map -> (col)
      seed = {}
      col.each -> (j,q) seed[indices[j]] = q
      seed

  -> extend(cert,seed)
    block = [seed]
    cert.model.parents.each -> (edge)
      if edge != nil
        j,i = edge
        block.push(act(@left.model.down[i],@right.model.down[i],block[j]))
    # Check alternate lowering paths and the raising maps here as well
    # as in the independent finite certificate.
    @l.times -> (i)
      verify(block,@left.model.up[i],@right.model.up[i],cert.model.up[i])
      verify(block,@left.model.down[i],@right.model.down[i],cert.model.down[i])
    @blocks.push(cert)
    block.each -> (col) @columns.push(col)
    @starts.push(@columns.size)

  -> verify(block,a,b,op)
    op.each_with_index -> (col,k)
      delta = act(a,b,block[k])
      col.each -> (j,q) poly_add_scaled!(delta,block[j],q_neg(q))
      if !delta.empty?()
        raise "roots: tensor action does not intertwine"

  -> emit()
    lines = ["import algebra.highest_tensor"]
    labels(lines,"cg.a",@cartan.map(-> (row) row.map(-> (x) -x)))
    [@left,@right].each_with_index -> (cert,i)
      h = i == 0 ? "cg.left." : "cg.right."
      cert.emit_tables(lines,h)
      n = cert.model.weights.size
      head = select("i",cert.model.weights[0].map(-> (x) x.to_s))
      lines.push("+ [h]head : ∀ i < [@l], [h]v 0 i = "+head)
      lines.push("  decide")
      lines.push("+ [h]ok : hw.factor [@l] [n] cg.a [h]v [h]e [h]f [h]r")
      lines.push("  unfold hw.factor")
      lines.push("  decide")
    matrix(lines,"cg.J",@basis.rows)
    matrix(lines,"cg.P",@basis.inverse)
    names = []
    known = {}
    @blocks.each_with_index -> (cert,i)
      head = cert.model.weights[0].join(",")
      lines.push("-- block [i] labels [head] offset "+@starts[i].to_s+" dimension "+cert.model.weights.size.to_s)
      if known[head] == nil
        known[head] = "cg.part[i]."
        cert.emit_tables(lines,known[head])
      names.push(known[head])
    lines.push("-> cg.start (u : ℕ) : ℕ := "+select("u",@starts.map(-> (b) b.to_s)))
    lines.push("-> cg.size (u : ℕ) : ℕ := "+select("u",@blocks.map(-> (c) c.model.weights.size.to_s)))
    ["v","e","f","r"].each -> (op)
      args = op == "v" ? "b k" : "i b k"
      body = select("u",names.map(-> (name) name+op+" "+args))
      lines.push("-> cg.[op] (u [args] : ℕ) : ℝ := "+body)
    count = @blocks.size
    lines.push("+ cg.split : hw.split [@l] [@m] [@n] [count] cg.a cg.left.v cg.right.v cg.J cg.P cg.left.e cg.left.f cg.right.e cg.right.f cg.start cg.size cg.v cg.e cg.f cg.r")
    lines.push("  unfold hw.split")
    # Keep the two inverse products separate from the generator checks.
    lines.push("  refine ⟨by decide,by decide,by decide,?_⟩")
    lines.push("  decide")
    lines.push("+ cg.inverse : hw.inversePair [@total] cg.J cg.P")
    lines.push("  have size : [@m]*[@n] = [@total] := by decide")
    lines.push("  rw \[← size]")
    lines.push("  exact cg.split.2.2.1")
    lines.push("-> cg.project (u : ℕ) (x : ℕ → ℝ) : ℕ → ℝ := hw.blockProjection [@total] cg.J cg.P (hw.band (cg.start u) (cg.size u)) x")
    lines.push("+ cg.idempotent (u : ℕ) (x : ℕ → ℝ) : cg.project u (cg.project u x) = cg.project u x")
    lines.push("  unfold cg.project")
    lines.push("  exact hw.projectBand [@total] cg.J cg.P cg.inverse (cg.start u) (cg.size u) x")
    lines.push("+ cg.partition : hw.partition [@total] [count] cg.start cg.size")
    lines.push("  decide")
    lines.push("+ cg.reconstruct (x : ℕ → ℝ) (i : ℕ) (hi : i < [@total]) : (∑ u < [count], cg.project u x i) = x i")
    lines.push("  unfold cg.project")
    lines.push("  exact hw.projectCover [@total] [count] cg.start cg.size cg.J cg.P cg.inverse cg.partition x i hi")
    lines.push("+ cg.disjoint (u v : ℕ) (lt : u < v) (hi : v < [count]) (x : ℕ → ℝ) (i : ℕ) : cg.project u (cg.project v x) i = 0")
    lines.push("  have sep := hw.bandOrder [count] cg.start cg.size cg.partition.2.2 u v lt hi")
    lines.push("  unfold cg.project")
    lines.push("  exact hw.projectDisjoint [@total] cg.J cg.P cg.inverse (cg.start u) (cg.size u) (cg.start v) (cg.size v) sep x i")
    lines.join("\n")
