# Decompose the ordered tensor square from the action matrices. No
# pairing, moment map, character table or expected dimensions are inputs.
+ TensorSummand
  ro :weight, :seed, :sign, :target
  rw :size

  -> new(@weight,@seed,@sign,@target)
    @size = 0

# Each vector is accompanied by its image under an intertwiner. We
# only eliminate within a weight space. After reaching full rank the
# rows are coordinate vectors and their images are the bilinear maps.
+ TensorBasis
  ro :rows

  -> new()
    @rows = {}

  -> subtract(row,known,id)
    q = q_neg(row[0][id])
    poly_add_scaled!(row[0],known[0],q)
    poly_add_scaled!(row[1],known[1],q)

  -> insert(vector,image)
    row = [vector.dup(),image.dup()]
    vector.each -> (id,_)
      if @rows[id] != nil
        subtract(row,@rows[id],id)
    if row[0].empty?()
      if !row[1].empty?()
        raise "form: inconsistent lowering paths"
      return false
    pivot = row[0].keys.sort[0]
    scale = q_div(Q_ONE,row[0][pivot])
    row = [poly_scale(row[0],scale),poly_scale(row[1],scale)]
    @rows.each -> (_,known)
      if known[0][pivot] != nil
        subtract(known,row,pivot)
    @rows[pivot] = row
    true

+ TensorSquare
  ro :parts, :d, :maps, :targets, :rank

  -> new(@system,@ctx)
    @space = @system.space
    @d = @space.action.size
    @m = @space.free.size
    @parts = []
    @targets = {}
    @maps = {}
    @rank = 0
    @raising = []
    @lowering = []
    @output = []
    @system.simple.each_with_index -> (k,s)
      @raising.push(action(k))
      f = @system.opposite[s][0]
      @lowering.push(action(f))
      combined = [{}]
      [adjoint(f),@lowering[s]].each -> (cols)
        offset = combined.size
        cols.each -> (col)
          shifted = {}
          col.each -> (idx,q) shifted[offset+idx] = q
          combined.push(shifted)
      @output.push(combined)
    @weights = []
    @d.times -> (i)
      @weights.push(@system.coroots.map(-> (h) h[i]))

  -> action(k)
    cols = []
    @d.times -> (j)
      col = {}
      @d.times -> (i)
        q = @space.matrix[i*@d+j][k]
        if q != nil
          col[i] = q
      cols.push(col)
    cols

  -> adjoint(k)
    cols = []
    @m.times -> (_) cols.push({})
    @space.bracket.each_with_index -> (p,i)
      p.each -> (id,q)
        pair = @ctx.monos[id]
        if pair[0] == k+1
          cols[pair[2]-1-@m][i] = q
    cols

  -> apply(columns,v)
    out = {}
    v.each -> (id,q) poly_add_scaled!(out,columns[id],q)
    out

  # D acts on both factors. Coordinates i*d+j and j*d+i remain
  # distinct until the flip eigenvalue is actually known.
  -> act(columns,v)
    out = {}
    v.each -> (id,q)
      i = id / @d
      j = id % @d
      columns[i].each -> (k,c)
        poly_add_scaled!(out,{k*@d+j => c},q)
      columns[j].each -> (k,c)
        poly_add_scaled!(out,{i*@d+k => c},q)
    out

  -> exchange_sign(v)
    same = true
    opposite = true
    v.each -> (id,q)
      p = v[id % @d*@d + id / @d]
      same = same && p == q
      opposite = opposite && p == q_neg(q)
    if !same && !opposite
      raise "form: mixed tensor symmetry"
    same ? 1 : -1

  -> spaces()
    @groups = {}
    @block = []
    @d.times -> (i)
      @d.times -> (j)
        weight = @system.shift(@weights[i],@weights[j],Q_NEG_ONE)
        key = weight.to_s
        if @groups[key] == nil
          @groups[key] = [weight,[],TensorBasis.new()]
        group = @groups[key]
        group[1].push(i*@d+j)
        @block.push(group[2])

  # Highest vectors are precisely the joint kernel of the simple
  # raising operators. Only dominant weights can contain one.
  -> highest(ids)
    sys = LinearConstraints.new()
    @raising.each -> (op)
      rows = {}
      ids.each_with_index -> (id,j)
        act(op,{id => Q_ONE}).each -> (k,q)
          if rows[k] == nil
            rows[k] = {}
          rows[k][j] = q
      rows.each -> (k,row) sys.eliminate(row,k)
      if sys.pivots.size == ids.size
        return []
    sys.kernel(ids.size).map -> (ray)
      out = {}
      ray.each -> (i,q) out[ids[i]] = q
      out

  # Locate possible output modules by comparing highest weights.
  -> destinations()
    out = {}
    out[Array.new(@system.simple.size,Q_ZERO).to_s] = [:scalar,{0 => Q_ONE}]
    @d.times -> (i)
      if @raising.all?(-> (op) op[i].empty?())
        out[@weights[i].to_s] = [:vector,{i => Q_ONE}]
    raising = @system.simple.map -> (i) adjoint(i)
    @system.roots.each -> (k)
      if raising.all?(-> (op) op[k].empty?())
        weight = @system.coroots.map -> (h) @system.evaluate(h,k)
        out[weight.to_s] = [:adjoint,{k => Q_ONE}]
    out

  -> descend(part,start)
    # Queue the original descendants. Row reduction may have mixed
    # components and is used only for independence and projection.
    queue = [[part.seed,start]]
    cursor = 0
    while cursor < queue.size
      pair = queue[cursor]
      cursor += 1
      @lowering.each_with_index -> (op,i)
        v = act(op,pair[0])
        image = apply(@output[i],pair[1])
        if v.empty?()
          if !image.empty?()
            raise "form: failed tensor descent"
          next
        if @block[v.keys[0]].insert(v,image)
          queue.push([v,image])
    part.size = queue.size
    @rank += part.size

  -> decompose()
    spaces()
    match = destinations()
    @groups.each -> (key,group)
      weight = group[0]
      if weight.any?(-> (q) q[0] < 0)
        next
      rays = highest(group[1])
      if rays.size > 1
        raise "form: multiple highest weight"
      if rays.empty?()
        next
      seed = rays[0]
      dest = match[key] || [:other,{}]
      part = TensorSummand.new(weight,seed,exchange_sign(seed),dest[0])
      @parts.push(part)
      if part.target != :other
        if @targets[part.target] != nil
          raise "form: repeated target"
        @targets[part.target] = part
      # Images for different destinations use disjoint coordinate ranges.
      offset = part.target == :adjoint ? 1 : @m+1
      start = {}
      dest[1].each -> (k,q) start[part.target == :scalar ? 0 : offset+k] = q
      if !group[2].insert(seed,start)
        raise "form: dependent highest weight"
      descend(part,start)
    if @rank != @d*@d
      raise "form: incomplete tensor decomposition"
    extract()
    self

  -> extract()
    @targets.each -> (target,part)
      @maps[target] = []
      width = target == :scalar ? 1 : (target == :adjoint ? @m : @d)
      if part.size != width
        raise "form: wrong projection dimension"
    @block.each_with_index -> (basis,id)
      row = basis.rows[id]
      if row == nil || row[0].size != 1 || row[0][id] != Q_ONE
        raise "form: incomplete coordinate recovery"
      @maps.each -> (_,values) values.push({})
      row[1].each -> (k,q)
        if k == 0
          @maps[:scalar][id][0] = q
        elsif k <= @m
          @maps[:adjoint][id][k-1] = q
        else
          @maps[:vector][id][k-1-@m] = q
    @block = []
    @groups = {}

  # Verify intertwining on every input pair for both sets of simple
  # generators, independently of which lowering words were selected.
  -> verify()
    @maps.each -> (target,values)
      sign = [@targets[target].sign,1]
      values.each_with_index -> (v,id)
        other = values[id % @d*@d+id / @d]
        if poly_key(v) != poly_key(poly_scale(other,sign))
          raise "form: invalid exchange parity"
    @system.simple.each_with_index -> (k,s)
      [k,@system.opposite[s][0]].each -> (gen)
        op = action(gen)
        bracket = adjoint(gen)
        (@d*@d).times -> (id)
          changed = act(op,{id => Q_ONE})
          @maps.each -> (target,values)
            residual = apply(values,changed)
            if target != :scalar
              cols = target == :adjoint ? bracket : op
              poly_add_scaled!(residual,apply(cols,values[id]),Q_NEG_ONE)
            if !residual.empty?()
              raise "form: nonequivariant projection"
    self

# Enumerate self-dual sums of the primitive types available from a
# cubic. A scalar plane and a module paired with its dual are the two
# generators. Try proper subrepresentations before paying for their sum.
+ ModuleSearch
  ro :frontier, :tried, :layout

  -> new(@cubic,@g)
    @tried = []
    @frontier = DiscoveryFrontier.new(self)
    @jobs = []
    @types = [[:scalar,2],[:jordan,2*@cubic.n]]

  -> same_goal?(a,b)
    a.concl.val == b.concl.val

  -> offers(goal,unfolds)
    out = []
    @types.each -> (entry)
      choices = [[[],0]] + @jobs.dup()
      choices.each -> (job)
        parts = job[0]+[entry[0]]
        cost = job[1]+entry[1]
        if cost <= @bound
          out.push([@jobs.size.to_s,cost])
          @jobs.push([parts,cost])
    out

  -> try_step(goal,step)
    job = @jobs[step.to_i]
    @tried.push(job[1])
    @grammar = InvariantGrammar.new(@cubic,@g,job[0]).discover()
    if @grammar == nil
      return nil
    @layout = job[0]
    [[step],[]]

  -> discover(bound = nil)
    @bound = bound || 2*@cubic.n+2
    script = @frontier.solve(Goal.new([],[],mk_nat(0)))
    script == nil ? nil : @grammar
