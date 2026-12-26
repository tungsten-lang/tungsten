# Exact homogeneous constraints shared by symmetry, bracket and grading
# search. Each free column gives one sparse basis vector of the kernel.
+ LinearConstraints < SparseConstraints
  -> new()
    init_constraints()

  -> kernel(width)
    basis = []
    width.times -> (j)
      if @pivots[j] == nil
        v = {j => Q_ONE}
        @pivots.each -> (i,pair)
          q = pair[0][j]
          if q != nil
            v[i] = q_neg(q)
        basis.push(v)
    basis

  # A one-dimensional kernel has a canonical integral generator up to sign.
  -> primitive(width)
    if @pivots.size+1 != width
      return nil
    ray = kernel(width)[0]
    den = 1
    ray.each -> (_,q) den = zmul(den / int_gcd(den,q[1]),q[1])
    out = Array.new(width,0)
    ray.each -> (i,q) out[i] = zmul(q[0],den / q[1])
    out

+ InventedMove
  ro :id, :values, :grades, :step, :cost

  -> new(@id,@values,@grades,@step,@cost)

# Generate one arrow for every well-typed application of a scalar,
# contraction or polarized adjoint to a block and a fresh direction.
# Their coefficients are unknown. First solve the symplectic equations,
# then enumerate short combinations modulo overall sign.
+ SymmetryGrammar
  ro :moves, :pairs

  -> new(@g,@n,@omega,@blocks)
    @moves = []
    @pairs = []
    @offsets = []
    @slots = []
    @blocks.each_with_index -> (block,i)
      @offsets.push(@slots.size)
      block.value.each -> (_) @slots.push(i)

  -> arrows(kind,direction,grammar,cubic,cross)
    @edges = []
    @blocks.each_with_index -> (block,s)
      if block.kind == 0
        out = kind
        result = direction.map -> (v) poly_mul(block.value[0],v,@g.ctx)
      elsif block.kind == kind
        out = -kind
        result = cross.map -> (p) grammar.contract(p,block.value,direction)
      else
        out = 0
        result = [grammar.contract(cubic.pair,block.value,direction)]
      @blocks.each_with_index -> (target,t)
        if target.kind == out
          @edges.push([s,t,result])

  # Omega(Ux,y) must be symmetric in x and y, separately for each
  # direction coordinate. All arrow monomials have the form x_s c_k.
  -> symplectic()
    rows = {}
    @edges.each_with_index -> (edge,col)
      edge[2].each_with_index -> (p,i)
        p.each -> (id,q)
          m = @g.ctx.monos[id]
          s = m[0]-1
          @omega[@offsets[edge[1]]+i].each -> (j,c)
            if s == j
              next
            pair = s < j ? s*@n+j : j*@n+s
            key = pair*@n + m[2]-@n-1
            if rows[key] == nil
              rows[key] = {}
            poly_add_scaled!(rows[key],{col => q},s < j ? c : q_neg(c))
    sys = LinearConstraints.new()
    rows.each -> (id,row) sys.eliminate(row,id)
    sys.kernel(@edges.size)

  # Find a separating integral block grading and a common nonzero
  # step for this support. Paired blocks have opposite weights.
  -> grading(coeffs)
    sys = LinearConstraints.new()
    width = @blocks.size
    @paired.each -> (_,row) sys.eliminate(row.dup(),0)
    coeffs.each -> (id,_)
      edge = @edges[id]
      sys.eliminate({edge[0] => Q_NEG_ONE, edge[1] => Q_ONE, width => Q_NEG_ONE},id)
    ray = sys.primitive(width+1)
    if ray == nil || ray[width] == 0
      return nil
    seen = {}
    width.times -> (i) seen[ray[i]] = true
    if seen.size != width
      return nil
    ray[width] < 0 ? ray.map(-> (v) -v) : ray

  -> enumerate(basis,k,coeffs)
    if k < basis.size
      enumerate(basis,k+1,coeffs)
      # Normalize at each possible arrow, not only the free column.
      # A change of pairing can make these different rational scales.
      scales = []
      basis[k].each -> (_,c)
        q = q_div(c[0] < 0 ? Q_NEG_ONE : Q_ONE,c)
        if !scales.include?(q)
          scales.push(q)
          if !coeffs.empty?()
            scales.push(q_neg(q))
      scales.each -> (q)
        v = coeffs.dup()
        poly_add_scaled!(v,basis[k],q)
        enumerate(basis,k+1,v)
      return
    ray = grading(coeffs)
    if ray == nil
      return
    values = @g.zero(@n)
    cost = 0
    coeffs.each -> (id,q)
      cost += q[0] < 0 ? 2 : 1
      edge = @edges[id]
      edge[2].each_with_index -> (p,i)
        poly_add_scaled!(values[@offsets[edge[1]]+i],p,q)
    width = @blocks.size
    @moves.push(InventedMove.new(@moves.size,values,ray[0...width],ray[width],cost))

  -> discover(grammar,cubic,cross)
    @paired = {}
    @omega.each_with_index -> (row,i)
      row.each -> (j,_)
        if i < j
          @paired[@slots[i]] = {@slots[i] => Q_ONE, @slots[j] => Q_ONE}
    direction = @g.vars(cubic.n,@n)
    arrows(1,direction,grammar,cubic,cross)
    enumerate(symplectic(),0,{})
    split = @moves.size
    arrows(-1,direction,grammar,cubic,cross)
    enumerate(symplectic(),0,{})
    split.times -> (i)
      a = @moves[i]
      opposite = a.grades.map -> (v) -v
      @moves[split...@moves.size].each -> (b)
        if a.step == b.step && b.grades == opposite
          @pairs.push([a,b])
    self

# A matrix-valued rule has two copy inputs and two matrix indices.
# Classify its entries by their equality pattern up to relabeling the
# copies and swapping the inputs. Group support only, never coefficients.
+ BracketPatterns
  -> code(a,b,i,j)
    labels = {}
    values = []
    [a,b,i,j].each -> (k)
      if labels[k] == nil
        labels[k] = labels.size
      values.push(labels[k])
    values.join("")

  -> supports(r,sign)
    groups = {}
    r.times -> (a)
      r.times -> (b)
        if b > a || (a == b && sign == 1)
          r.times -> (i)
            r.times -> (j)
              x = code(a,b,i,j)
              y = code(b,a,i,j)
              key = x < y ? x : y
              if groups[key] == nil
                groups[key] = []
              groups[key].push((a*r+b)*r*r+i*r+j)
    # Bound the powerset. The unrestricted route remains available
    # for larger copy spaces and the empty support already has a route.
    if groups.size < 2 || groups.size > 6
      return []
    choices = [[[],{}]]
    groups.keys.sort.each -> (key)
      choices.dup().each -> (choice)
        active = choice[1].dup()
        groups[key].each -> (entry) active[entry] = true
        choices.push([choice[0]+[key],active])
    choices[1...choices.size-1]

# Tensor products of a recovered map V x V -> T and a coefficient
# map on the copy indices. To make the product alternating, the second
# factor has the opposite exchange sign. Allocate only independent
# coefficients. Each entry is a linear form in the Jacobi unknowns.
+ BracketProduction
  ro :target, :sign, :terms, :width

  -> new(part,copies,outputs,start,support,@target)
    @sign = -part.sign
    @terms = []
    @width = start
    copies.times -> (a)
      @terms.push([])
      copies.times -> (b)
        entries = {}
        if b < a
          @terms[b][a].each -> (id,form)
            entries[id] = poly_scale(form,[@sign,1])
        elsif b > a || @sign == 1
          outputs.each -> (id)
            key = (a*copies+b)*copies*copies+id
            if support == nil || support[key]
              entries[id] = {@width => Q_ONE}
              @width += 1
        @terms[a].push(entries)
    @width -= start

# A symmetric module projection can be multiplied by an alternating
# product on the copy space. Raise the last index of the volume form
# with the inverse antidiagonal metric. Keeping this product fixed
# makes its nested contribution a constant in the Jacobi system.
+ CrossProduct
  ro :channel, :terms

  -> new(@channel,d,copies = 3)
    @terms = Array.new(copies)
    copies.times -> (a)
      @terms[a] = Array.new(copies)
      copies.times -> (b)
        if a != b
          # In dimension two every nonzero alternating product can
          # be put in this form. Take its image as the first line
          # and rescale a complementary vector so L(e1,e2) = e1.
          @terms[a][b] = [a+b-1,(a+1)%3 == b ? Q_ONE : Q_NEG_ONE]
    @d = d

  -> nested(i,j,k)
    out = {}
    @channel.values[i*@d+j].each -> (l,q)
      poly_add_scaled!(out,@channel.values[l*@d+k],q)
    out

  -> contribute(rows,a,b,c,values,constant)
    first = @terms[a][b]
    if first == nil
      return
    second = @terms[first[0]][c]
    if second == nil
      return
    scale = q_mul(first[1],second[1])
    values.each -> (i,q)
      id = second[0]*@d+i
      if rows[id] == nil
        rows[id] = {}
      poly_add_scaled!(rows[id],{constant => q},scale)

# In a parity-preserving extension the bracket of two copies of V
# can return the old adjoint or an endomorphism of the copy space.
# Generate productions for the available summands, then solve Jacobi
# for all their coefficients together.
+ ConstructionFit
  ro :copies, :mode, :width, :mix, :basis, :columns, :actions, :coordinates, :rules
  ro :nullity, :direction, :cross

  -> new(@copies,@mode,targets,choice = nil,@cross = nil)
    @width = 0
    @rules = []
    outputs = []
    if @mode != :none
      @copies.times -> (a)
        @copies.times -> (b)
          if @mode != :diagonal || a == b
            outputs.push(a*@copies+b)
    targets.each -> (key,part)
      if key == :adjoint || (key == :scalar && !outputs.empty?())
        support = key == :scalar && choice != nil ? choice[1] : nil
        rule = BracketProduction.new(part,@copies,key == :adjoint ? [0] : outputs,@width,support,key)
        if rule.width > 0
          @rules.push(rule)
          @width += rule.width
    if choice != nil
      @mode = choice[0].join("+")
    @coefficients = []
    @operators = []
    @copies.times -> (a)
      @coefficients.push([])
      @operators.push([])
      @copies.times -> (b)
        form = {}
        entries = {}
        @rules.each -> (rule)
          row = rule.terms[a][b]
          if rule.target == :adjoint
            form = row[0] || {}
          else
            entries = row
        @coefficients[a].push(form)
        @operators[a].push(entries)

  # Each row is one output coordinate of a cyclic sum. With two
  # symplectically paired inputs and an independent third input, these
  # equations often determine every R entry in a single pass.
  -> contribute(rows,a,b,c,term)
    term[0].each -> (i,q)
      id = c*@d+i
      if rows[id] == nil
        rows[id] = {}
      poly_add_scaled!(rows[id],@coefficients[a][b],q)
    if term[1] != nil
      @copies.times -> (e)
        col = @operators[a][b][e*@copies+c]
        if col != nil
          id = e*@d+term[2]
          if rows[id] == nil
            rows[id] = {}
          poly_add_scaled!(rows[id],col,term[1])
    if @cross != nil
      @cross.contribute(rows,a,b,c,term[3],@width)

  -> equations(sys,x,y,z)
    @copies.times -> (a)
      @copies.times -> (b)
        @copies.times -> (c)
          rows = {}
          contribute(rows,a,b,c,x)
          contribute(rows,b,c,a,y)
          contribute(rows,c,a,b,z)
          rows.each -> (id,row) sys.eliminate(row,id)

  -> discover(search,@d)
    adj = @rules.select(-> (rule) rule.target == :adjoint)
    if adj.empty?() || (adj[0].sign < 0 && @copies % 2 != 0)
      return nil
    sys = LinearConstraints.new()
    if @mode == :paired || @mode == :cross
      # A nondegenerate split form on the copy space pairs opposite
      # coordinates. Only its scale is free. Leave every auxiliary
      # matrix entry to the same Jacobi equations as in the full fit.
      scale = @coefficients[0][@copies-1]
      @copies.times -> (i)
        @copies.times -> (j)
          if i <= j
            row = @coefficients[i][j].dup()
            if i+j == @copies-1
              poly_add_scaled!(row,scale,Q_NEG_ONE)
            sys.eliminate(row,nil)
    if @cross != nil
      return fit_cross(search,sys)
    search.samples.each -> (triple)
      equations(sys,triple[0],triple[1],triple[2])
      if sys.pivots.size == @width
        return nil
    kernel = sys.kernel(@width)
    @nullity = kernel.size
    if @nullity == 1
      return assign(kernel[0]) != nil && search.lie.realize(self) ? self : nil
    if @nullity == 0 || search.height == nil
      return nil
    # The sample equations are necessary, not sufficient. In a larger
    # kernel test every rational direction through the requested height.
    # A common rescaling leaves the auxiliary span and its action fixed
    # and scales all [V,V] terms together. Every Jacobi triple therefore
    # still vanishes or fails together with its rescaled version.
    stream = RationalDirections.new(@nullity)
    test = -> (params)
      v = {}
      params.each -> (i,q) poly_add_scaled!(v,kernel[i],q)
      if assign(v) != nil && search.lie.realize(self)
        @direction = params
        true
      else
        false
    h = 1
    while h <= search.height
      if stream.visit(h,test)
        return self
      h += 1
    nil

  -> fit_cross(search,sys)
    # The last column is the square of the vector coefficient, fixed
    # to one by rescaling all copies together. Stop sampling when
    # every remaining coefficient is determined. Full verification
    # still checks all triples, including those with auxiliary inputs.
    @d.times -> (i)
      @d.times -> (j)
        @d.times -> (k)
          terms = []
          [[i,j,k],[j,k,i],[k,i,j]].each -> (abc)
            x = abc[0]
            y = abc[1]
            z = abc[2]
            terms.push(search.term(x,y,z,search.lie.omega)+[@cross.nested(x,y,z)])
          equations(sys,terms[0],terms[1],terms[2])
          if sys.pivots[@width] != nil
            return nil
          if sys.pivots.size == @width
            v = sys.kernel(@width+1)[0]
            if assign(v) != nil && @basis.size == @copies*(@copies-1)/2 && search.lie.realize(self)
              return self
            return nil
    nil

  -> assign(v)
    # Fix scale by the first nonzero moment coefficient.
    scale = nil
    @coefficients.each -> (row)
      row.each -> (entry)
        if !entry.empty?() && scale == nil
          scale = v[entry.keys[0]]
    if scale == nil
      return nil
    if @cross == nil
      v = poly_scale(v,q_div(Q_ONE,scale))
    form = LinearConstraints.new()
    span = LinearConstraints.new()
    @mix = []
    @actions = []
    @copies.times -> (a)
      row = {}
      @actions.push([])
      @copies.times -> (b)
        @coefficients[a][b].each -> (id,q)
          if v[id] != nil
            row[b] = q_mul(q,v[id])
        op = {}
        @operators[a][b].each -> (idx,form)
          form.each -> (id,q)
            if v[id] != nil
              op[idx] = q_mul(q,v[id])
        @actions[a].push(op)
        if a <= b
          span.eliminate(op.dup(),a*@copies+b)
      @mix.push(row)
      form.eliminate(row.dup(),a)
    if form.pivots.empty?() || (@mode != :plane && form.pivots.size != @copies)
      return nil
    @columns = span.pivots.keys.sort
    @basis = @columns.map -> (id) span.pivots[id][0]
    @coordinates = @actions.map -> (line) line.map(-> (op) project(op))
    self

  # RREF gives both a basis of actual matrices and a coordinate
  # projection. Check closure before using it for a commutator.
  -> project(op)
    residual = op.dup()
    out = {}
    @columns.each_with_index -> (id,k)
      if op[id] != nil
        out[k] = op[id]
        poly_add_scaled!(residual,@basis[k],q_neg(op[id]))
    residual.empty?() ? out : nil

  -> commutator(x,y)
    out = {}
    x.each -> (i,p)
      y.each -> (j,q)
        if i % @copies == j / @copies
          poly_add_scaled!(out,{i / @copies*@copies+j % @copies => p},q)
        if j % @copies == i / @copies
          poly_add_scaled!(out,{j / @copies*@copies+i % @copies => p},q_neg(q))
    project(out)

# Prefer fewer copies and fewer undetermined matrix entries. A fit on
# probe triples buys only an attempt at the complete Jacobi check.
+ ConstructionSearch
  ro :frontier, :tried, :lie, :height
  rw :absent

  -> new(@lie,@d,@omega,@height = nil,@dimension = nil)
    @frontier = DiscoveryFrontier.new(self)
    @tried = []
    @samples = nil
    @excluded = {}

  -> accepts?(dimension)
    @dimension == nil || @dimension == dimension

  # One projected Jacobi obstruction covers every auxiliary support
  # and every coefficient height for the same copy pattern.
  -> excluded?(copies)
    if copies < 2 || @omega == nil || @d > 8
      return false
    pair = copies == 2
    if @excluded[pair] == nil
      @excluded[pair] = CopyJacobi.new(@lie,@d,pair).relation != nil
    @excluded[pair]

  # Cache two probes across all matrix supports. Use a repeated vector
  # and a vector orthogonal to both members of a symplectic pair.
  -> samples()
    if @samples == nil
      @samples = []
      i = 0
      while i < @d && @omega[i].empty?()
        i += 1
      if i == @d
        return @samples
      j = @omega[i].keys[0]
      k = 0
      while k < @d && (k == i || k == j || @omega[j][k] != nil || @omega[k][i] != nil)
        k += 1
      probes = k == @d ? [i] : [i,k]
      probes.each -> (v)
        @samples.push([term(i,j,v,@omega),term(j,v,i,@omega),term(v,i,j,@omega)])
    @samples

  -> term(i,j,k,omega)
    [@lie.apply(@lie.product(i,j),k),omega[i][j],k]

  -> same_goal?(a,b)
    a.concl.val == b.concl.val

  -> offers(goal,unfolds)
    @jobs = []
    out = []
    if @modes.include?(:equivariant) || @modes.include?(:free_complement)
      mode = @modes[0]
      # Restricting to one pair of input copies gives an ordered map.
      # Conversely, two copies suffice to realize any such pair of maps.
      [1,2].each -> (r)
        if r <= @limit && (r == 1 || mode == :equivariant)
          job = AuxiliaryLift.new(mode,r,@lie.square,@lie.m)
          out.push([@jobs.size.to_s,job.width+r])
          @jobs.push(job)
      return out
    adjoints = @lie.square.channels[:adjoint].select(-> (p) p.part.sign == -1)
    if @modes.include?(:vector) && (accepts?(@d) || accepts?(@d+@lie.m))
      vectors = @lie.square.channels[:vector].select(-> (p) p.part.sign == -1)
      if vectors.size == 1 && adjoints.size <= 1
        # Preserve the linear fast path for multiplicity one.
        ([nil]+adjoints).each -> (a)
          job = VectorConstruction.new(vectors[0],a)
          out.push([@jobs.size.to_s,job.width+1])
          @jobs.push(job)
        if !adjoints.empty?()
          # If the linear test leaves a free adjoint coefficient,
          # search its rational values after the cheaper routes.
          job = ProjectionPencil.new(vectors,adjoints,@height)
          out.push([@jobs.size.to_s,job.width+2])
          @jobs.push(job)
      elsif !vectors.empty?()
        choices = [[]]
        if !adjoints.empty?()
          choices.push(adjoints)
        choices.each -> (targets)
          job = ProjectionPencil.new(vectors,targets,@height)
          out.push([@jobs.size.to_s,job.width+1])
          @jobs.push(job)
    if @modes.include?(:none) && !adjoints.empty?() && accepts?(@d+@lie.m)
      job = ProjectionPencil.new([],adjoints,@height)
      out.push([@jobs.size.to_s,job.width+(@omega == nil ? 1 : 3)])
      @jobs.push(job)
    if @omega == nil
      return out
    if @lie.square.targets[:scalar].sign == 1 && adjoints.size == 1
      [:plane,:cross].each -> (mode)
        r = mode == :plane ? 2 : 3
        if @modes.include?(mode) && @limit >= r && accepts?(@lie.m+r*@d+r*(r-1)/2)
          @lie.square.channels[:vector].each -> (p)
            if p.part.sign == 1
              job = ConstructionFit.new(r,mode,@lie.square.targets,nil,CrossProduct.new(p,@d,r))
              out.push([@jobs.size.to_s,job.width+r])
              @jobs.push(job)
    @limit.times -> (i)
      r = i+1
      extra = 0
      if @dimension != nil
        extra = @dimension-@lie.m-r*@d
        if extra < 0 || extra > r*(r-@lie.square.targets[:scalar].sign)/2
          next
        if r >= 2 && @modes.include?(:full)
          @jobs.push(ConstructionFit.new(r,:paired,@lie.square.targets))
          out.push([(@jobs.size-1).to_s,r+1])
      @modes.each -> (mode)
        if mode == :vector || mode == :cross || mode == :plane
          next
        if (mode == :none && extra > 0) || (mode == :diagonal && extra > r)
          next
        targets = @lie.square.targets
        choices = [nil]
        if mode == :patterns
          choices = BracketPatterns.new().supports(i+1,-targets[:scalar].sign)
        choices.each -> (choice)
          job = ConstructionFit.new(i+1,mode,targets,choice)
          out.push([@jobs.size.to_s,job.width+job.copies])
          @jobs.push(job)
    out

  -> try_step(goal,step)
    job = @jobs[step.to_i]
    if job.mode != :cross && job.mode != :plane && excluded?(job.copies)
      return nil
    @tried.push(job.copies.to_s + "/" + job.mode.to_s)
    if job.is_a?(VectorConstruction)
      if job.fit(self,@d) == nil || !@lie.realize(job)
        return nil
    else
      @jobs[step.to_i] = job.discover(self,@d)
      if @jobs[step.to_i] == nil
        return nil
    [[step],[]]

  -> discover(@limit,@modes)
    if @limit < 1 || @limit > 4 || @modes.any?(-> (m) ![:vector,:none,:patterns,:diagonal,:full,:cross,:plane,:equivariant,:free_complement].include?(m))
      raise "grading: invalid construction bounds"
    script = @frontier.solve(Goal.new([],[],mk_nat(0)))
    script == nil ? nil : @jobs[script[0].to_i]

# Universal diagonal derivations in this basis. Each nonzero structure
# constant contributes d_i + d_j = d_k, including coincident indices.
# Pinning the old subalgebra to zero selects the relative grading. Pinning
# all but one simple root gives the fundamental gradings independently.
+ BracketGradings < LinearConstraints
  ro :basis

  -> new(table)
    init_constraints()
    @n = table.size
    table.each_with_index -> (row,i)
      row.each_with_index -> (entry,j)
        if i < j && entry != nil
          entry.each -> (k,_)
            eq = {i => Q_ONE, j => Q_ONE}
            poly_add_scaled!(eq,{k => Q_ONE},Q_NEG_ONE)
            eliminate(eq,k)
    @basis = kernel(@n)
    @rows = []
    @n.times -> (_) @rows.push({})
    @basis.each_with_index -> (v,j)
      v.each -> (k,q) @rows[k][j] = q

  -> relative(indices)
    sys = LinearConstraints.new()
    indices.each -> (i) sys.eliminate(@rows[i].dup(),i)
    ray = sys.primitive(@basis.size)
    if ray == nil
      return nil
    out = {}
    @basis.each_with_index -> (v,i) poly_add_scaled!(out,v,[ray[i],1])
    # Clear denominators even in bases with non-unit pivot coefficients.
    den = 1
    out.each -> (_,q) den = zmul(den / int_gcd(den,q[1]),q[1])
    values = Array.new(@n,0)
    gcd = 0
    out.each -> (i,q)
      values[i] = zmul(q[0],den / q[1])
      gcd = int_gcd(gcd,values[i])
    values.map -> (v) v / gcd

  -> fundamental(simple)
    if simple.size != @basis.size
      raise "grading: rank mismatch"
    simple.map -> (k)
      values = relative(simple.select(-> (j) j != k))
      if values == nil || (values[k] != 1 && values[k] != -1)
        raise "grading: nonprimitive simple root"
      values[k] < 0 ? values.map(-> (v) -v) : values

  # A relative integer grading can vanish even when the bracket has
  # a nontrivial involution. Solve the same incidence equations over
  # F_2, cancelling repeated indices. Require a unique nonzero vector.
  -> parity(table,fixed)
    pivots = {}
    fixed.each -> (i) pivots[i] = {i => true}
    @n.times -> (i)
      @n.times -> (j)
        if i < j && table[i][j] != nil
          table[i][j].each -> (k,_)
            row = {}
            [i,j,k].each -> (id)
              if row[id]
                row.delete(id)
              else
                row[id] = true
            while !row.empty?()
              id = row.keys.sort[0]
              if pivots[id] == nil
                pivots[id] = row
                break
              pivots[id].each -> (col,_)
                if row[col]
                  row.delete(col)
                else
                  row[col] = true
    if pivots.size+1 != @n
      return nil
    out = Array.new(@n,0)
    @n.times -> (k)
      i = @n-1-k
      if pivots[i] == nil
        out[i] = 1
      else
        pivots[i].each -> (col,_)
          if col != i
            out[i] = (out[i]+out[col]) % 2
    out
