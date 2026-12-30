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

# A highest weight can occur several times, even with the same flip
# eigenvalue. Each copy has its own projection and output coordinates.
+ TensorProjection
  ro :part, :target, :offset, :width, :values, :pivot

  -> new(@part,@target,@offset,@width,@pivot)
    @values = []

+ TensorSquare
  ro :parts, :d, :maps, :targets, :rank, :channels

  -> new(@system,@ctx)
    @space = @system.space
    @d = @space.action.size
    @m = @space.free.size
    @parts = []
    @channels = {:scalar => [], :adjoint => [], :vector => []}
    @owners = []
    @adjoint = []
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
      @adjoint.push(adjoint(f))
      @output.push([])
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

  # Project a repeated joint kernel onto the two eigenspaces of
  # exchange. Reduce inside each eigenspace, keeping every pivot.
  -> split_seeds(rays)
    if rays.size < 2
      return rays
    out = []
    [Q_NEG_ONE,Q_ONE].each -> (sign)
      span = LinearConstraints.new()
      rays.each_with_index -> (v,i)
        p = v.dup()
        v.each -> (id,q)
          poly_add_scaled!(p,{id % @d*@d+id / @d => q},sign)
        span.eliminate(p,i)
      span.pivots.keys.sort.each -> (id) out.push(span.pivots[id][0])
    out

  # The adjoint and the original module can themselves be isomorphic.
  # Match both, without overwriting either destination.
  -> destinations()
    out = {}
    out[Array.new(@system.simple.size,Q_ZERO).to_s] = [[:scalar,{0 => Q_ONE},0]]
    raising = @system.simple.map -> (i) adjoint(i)
    @system.roots.each -> (k)
      if raising.all?(-> (op) op[k].empty?())
        weight = @system.coroots.map -> (h) @system.evaluate(h,k)
        out[weight.to_s] = [[:adjoint,{k => Q_ONE},k]]
    # A reducible target can have several highest vectors, including
    # linear combinations within a weight space. Each free coordinate
    # is a dual functional on this basis of the joint kernel.
    sys = LinearConstraints.new()
    @raising.each -> (op)
      rows = []
      @d.times -> (_) rows.push({})
      op.each_with_index -> (col,i)
        col.each -> (k,q) rows[k][i] = q
      rows.each_with_index -> (row,k) sys.eliminate(row,k)
    sys.kernel(@d).each -> (v)
      pivot = v.keys.select(-> (i) sys.pivots[i] == nil)[0]
      key = @weights[pivot].to_s
      if out[key] == nil
        out[key] = []
      out[key].push([:vector,v,pivot])
    out

  -> attach(part,dest,start)
    target = dest[0]
    offset = @owners.size
    width = target == :scalar ? 1 : (target == :adjoint ? @m : @d)
    channel = TensorProjection.new(part,target,offset,width,dest[2])
    @channels[target].push(channel)
    width.times -> (_) @owners.push(channel)
    dest[1].each -> (k,q) start[offset+k] = q
    @output.each_with_index -> (cols,i)
      action = target == :scalar ? [{}] : (target == :adjoint ? @adjoint[i] : @lowering[i])
      action.each -> (col)
        shifted = {}
        col.each -> (idx,q) shifted[offset+idx] = q
        cols.push(shifted)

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
      destinations = match[key] || []
      split_seeds(highest(group[1])).each -> (seed)
        target = destinations.empty?() ? :other : destinations[0][0]
        part = TensorSummand.new(weight,seed,exchange_sign(seed),target)
        @parts.push(part)
        start = {}
        destinations.each -> (dest) attach(part,dest,start)
        if !group[2].insert(seed,start)
          raise "form: dependent highest weight"
        descend(part,start)
    if @rank != @d*@d
      raise "form: incomplete tensor decomposition"
    extract()
    self

  -> extract()
    @channels.each -> (target,channels)
      channels.each -> (channel)
        if channel.part.size > channel.width || (target != :vector && channel.part.size != channel.width)
          raise "form: wrong projection dimension"
        # Keep the original single-map API for consumers needing one
        # representative. Prefer alternating projections when available.
        if @targets[target] == nil || channel.part.sign < @targets[target].sign
          @targets[target] = channel.part
          @maps[target] = channel.values
    @block.each_with_index -> (basis,id)
      row = basis.rows[id]
      if row == nil || row[0].size != 1 || row[0][id] != Q_ONE
        raise "form: incomplete coordinate recovery"
      @channels.each -> (_,channels)
        channels.each -> (channel) channel.values.push({})
      row[1].each -> (k,q)
        channel = @owners[k]
        channel.values[id][k-channel.offset] = q
    @block = []
    @groups = {}

  # Verify intertwining on every input pair for both sets of simple
  # generators, independently of which lowering words were selected.
  -> verify()
    @channels.each -> (_,channels)
      channels.each -> (channel)
        sign = [channel.part.sign,1]
        channel.values.each_with_index -> (v,id)
          other = channel.values[id % @d*@d+id / @d]
          if poly_key(v) != poly_key(poly_scale(other,sign))
            raise "form: invalid exchange parity"
    @system.simple.each_with_index -> (k,s)
      [k,@system.opposite[s][0]].each -> (gen)
        op = action(gen)
        bracket = adjoint(gen)
        (@d*@d).times -> (id)
          changed = act(op,{id => Q_ONE})
          @channels.each -> (target,channels)
            channels.each -> (channel)
              values = channel.values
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
