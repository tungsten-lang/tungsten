# A production has scalar, module or dual-module type (0, 1, -1).
# Values are vectors of sparse polynomials even for the scalar type.
# Keep all factorizations of a value so DETOUR can choose the cheapest.
+ InvariantNode
  ro :id, :kind, :value, :rules, :degree

  -> new(@id, @kind, @value, @degree)
    @rules = []

# All first partials in one pass. A monomial contributes once per
# distinct variable, with its actual multiplicity.
-> invariant_partials(g, poly, n)
  out = g.zero(n)
  poly.each -> (id,q)
    m = g.ctx.monos[id]
    i = 0
    while i < m.size
      v = m.dup()
      if v[i+1] == 1
        v = m[0...i] + m[i+2...m.size]
      else
        v[i+1] -= 1
      out[m[i]-1][g.ctx.intern_mono(v)] = q_mul(q,[m[i+1],1])
      i += 2
  out

+ InvariantGrammar
  ro :n, :form, :gradient, :omega, :frontier, :nodes, :coeffs, :chosen, :attempts, :degree

  ro :moves, :pairs, :degrees, :selected

  -> new(@cubic, @g, layout = [:scalar,:jordan])
    @ctx = @g.ctx
    @d = @cubic.n
    @scalars = layout.include?(:scalar) ? 2 : 0
    @n = @scalars + (layout.include?(:jordan) ? 2*@d : 0)
    @axes = @g.vars(@n)
    @nodes = [nil]
    @levels = [[],[]]
    @known = {}
    @cross = @cubic.cross()
    @omega = @g.zero(@n)
    if @scalars > 0
      @omega[0][1] = Q_ONE
      @omega[1][0] = Q_NEG_ONE
      insert(1,0,[@axes[0]],"a",[],1)
      insert(1,0,[@axes[1]],"b",[],1)
    if layout.include?(:jordan)
      @cubic.pair.each -> (id,q)
        m = @ctx.monos[id]
        i = @scalars+m[0]-1
        j = @scalars+m[2]-1
        @omega[i][j] = q
        @omega[j][i] = q_neg(q)
      insert(1,1,@axes[@scalars...@d+@scalars],"A",[],1)
      insert(1,-1,@axes[@d+@scalars...@n],"B",[],1)
    @frontier = DiscoveryFrontier.new(self)
    @attempts = []
    @solutions = {}
    @partials = {}
    @variations = {}
    @chosen = {}

  -> insert(degree, kind, value, op, children, weight)
    key = kind.to_s + ":" + value.map(-> (p) poly_key(p)).join("|")
    node = @known[key]
    if node == nil
      node = InvariantNode.new(@nodes.size,kind,value,degree)
      @known[key] = node
      @nodes.push(node)
      @levels[degree].push(node)
    node.rules.push([op,children,weight])

  # Trace contraction and polarized adjoint are bilinear tables.
  -> contract(poly, x, y)
    out = {}
    poly.each -> (id,q)
      m = @ctx.monos[id]
      poly_add_scaled!(out,poly_mul(x[m[0]-1],y[m[2]-1-@d],@ctx),q)
    out

  -> extend(degree)
    @levels.push([])
    i = 1
    while 2*i <= degree
      @levels[i].each -> (x)
        @levels[degree-i].each -> (y)
          if x.id > y.id
            next
          args = [x.id,y.id]
          if x.kind == 0 && y.kind == 0
            insert(degree,0,[poly_mul(x.value[0],y.value[0],@ctx)],"mul",args,1)
          elsif x.kind*y.kind == -1
            value = contract(@cubic.pair,x.value,y.value)
            insert(degree,0,[value],"pair",args,2)
          elsif x.kind*y.kind == 1 && degree < @limit
            value = @cross.map -> (p) contract(p,x.value,y.value)
            insert(degree,-x.kind,value,"cross",args,3)
      i += 1

  -> variation(node,move)
    if @partials[node.id] == nil
      @partials[node.id] = invariant_partials(@g,node.value[0],@n)
      @variations[node.id] = {}
    cache = @variations[node.id]
    if cache[move.id] == nil
      gradient = @partials[node.id]
      out = {}
      gradient.each_with_index -> (v,i)
        if !v.empty?() && !move.values[i].empty?()
          poly_add_scaled!(out,poly_mul(v,move.values[i],@ctx),Q_ONE)
      cache[move.id] = out
    cache[move.id]

  # A joint nullspace of dimension one specifies the polynomial up to
  # scale. Use the two scalar units to fix the alternating-form convention.
  -> fit(level,pair)
    candidates = @levels[level].select(-> (node) node.kind == 0)
    if level > @attempts.size
      @attempts.push(candidates.size)
    sys = LinearConstraints.new()
    pair.each -> (move)
      rows = {}
      candidates.each_with_index -> (node,j)
        variation(node,move).each -> (id,q)
          if rows[id] == nil
            rows[id] = {}
          rows[id][j] = q
      rows.each -> (id,row)
        sys.eliminate(row,id)
        if sys.pivots.size == candidates.size
          return nil
    if sys.pivots.size+1 != candidates.size
      return nil
    ray = sys.kernel(candidates.size)[0]
    solution = {}
    scale = Q_ZERO
    candidates.each_with_index -> (node,j)
      q = ray[j] || Q_ZERO
      if !q_zero?(q)
        solution[node.id] = q
        node.value[0].each -> (id,c)
          m = @ctx.monos[id]
          if @scalars == 0 || m[m.size-2] <= @scalars
            scale = q_add(scale,q_mul(c,q))
    if q_zero?(scale)
      return nil
    poly_scale(solution,q_div([-2,1],scale))

  -> same_goal?(a,b)
    a.concl.val == b.concl.val

  -> offers(goal, unfolds)
    id = goal.concl.val
    out = []
    if id == 0
      @jobs = []
      @limit.times -> (i)
        @pairs.each -> (pair)
          out.push([@jobs.size.to_s,i+1+pair[0].cost+pair[1].cost])
          @jobs.push([i+1,pair])
    else
      @nodes[id].rules.each_with_index -> (rule,i) out.push([i.to_s,rule[2]])
    out

  -> try_step(goal, step)
    id = goal.concl.val
    if id == 0
      job = @jobs[step.to_i]
      degree = job[0]
      while @levels.size <= degree
        extend(@levels.size)
      solution = fit(degree,job[1])
      if solution == nil
        return nil
      @solutions[step] = solution
      children = solution.keys
    else
      children = @nodes[id].rules[step.to_i][1]
    [[step],children.map(-> (i) goal.with_concl(mk_nat(i)))]

  -> read_rule(id, script)
    rule = @nodes[id].rules[script[@cursor].to_i]
    @cursor += 1
    @chosen[id] = rule
    rule[1].each -> (child) read_rule(child,script)

  -> discover(limit = 4)
    if limit < 1 || limit > 4
      raise "form: invariant degree bound"
    @limit = limit
    sym = SymmetryGrammar.new(@g,@n,@omega,@levels[1]).discover(self,@cubic,@cross)
    @pairs = sym.pairs
    @moves = sym.moves
    script = @frontier.solve(Goal.new([],[],mk_nat(0)))
    # Drop candidate derivatives before solving the much larger stabilizer.
    @partials = {}
    @variations = {}
    if script == nil
      return nil
    job = @jobs[script[0].to_i]
    @degree = job[0]
    @selected = job[1]
    @degrees = @selected[0].grades
    @coeffs = @solutions[script[0]]
    @cursor = 1
    @form = {}
    @coeffs.each -> (id,q)
      read_rule(id,script)
      poly_add_scaled!(@form,@nodes[id].value[0],q)
    @gradient = invariant_partials(@g,@form,@n)
    self

# Fit all n² entries of an infinitesimal stabilizer of the polynomial.
# A column (i,j) contributes x_j times partial_i Q. Coefficients with
# different monomials are independent equations.
+ PolynomialStabilizer < DerivationSpace
  -> new(@grammar,@ctx)
    init_space(@grammar.n)

  -> equations()
    rows = {}
    @grammar.gradient.each_with_index -> (partial,i)
      @n.times -> (j)
        v = @ctx.intern_mono([j+1,1])
        partial.each -> (id,q)
          monomial = @ctx.mono_mul(id,v)
          if rows[monomial] == nil
            rows[monomial] = {}
          rows[monomial][i*@n+j] = q
    rows.each -> (id,row) eliminate(row,id)

  # Check the additional symplectic constraint independently. No such
  # equations were used to reduce the number of matrix unknowns.
  -> check_pairing()
    @n.times -> (i)
      @n.times -> (j)
        row = {}
        @grammar.omega[i].each -> (k,q) poly_add_scaled!(row,@matrix[k*@n+j],q)
        @grammar.omega[j].each -> (k,q) poly_add_scaled!(row,@matrix[k*@n+i],q_neg(q))
        if !row.empty?()
          raise "form: nonsymplectic stabilizer"
    self

# A bracket grammar is assembled from the equivariant tensor projections
# available for this action. Recover the relative grading only afterwards.
+ GradedLieAlgebra
  ro :simplicity
  ro :n, :m, :h, :table, :diagonal, :checks, :degrees, :gradings, :search, :fit
  ro :square, :omega, :period, :chart, :original, :internal, :system, :roots, :fundamental
  ro :moment_scale

  -> new(@module, @system, @ctx)
    @space = @system.space
    @d = @module.n
    @m = @space.free.size
    @h = @m

  -> put(i,j,row)
    if row.empty?()
      return
    if i == j || @table[i][j] != nil
      raise "grading: duplicate bracket"
    @table[i][j] = row
    @table[j][i] = poly_scale(row,Q_NEG_ONE)

  -> matrix(i,j)
    @space.matrix[i*@d+j]

  # Both projections have already been recovered up to scale. Use a
  # single nonzero trace pairing to retain the public normalization.
  -> ratio(i,j,projection)
    target = {}
    @omega[j].each -> (l,q)
      poly_add_scaled!(target,matrix(l,i),q_mul([@square.targets[:scalar].sign,1],q))
    if target.empty?()
      return nil
    k = target.keys.sort[0]
    trace = Q_ZERO
    @d.times -> (a)
      @d.times -> (b)
        c = matrix(b,a)[k]
        if c != nil
          matrix(a,b).each -> (l,q)
            if projection[l] != nil
              trace = q_add(trace,q_mul(c,q_mul(q,projection[l])))
    if q_zero?(trace)
      raise "form: incompatible tensor normalizations"
    q_div(target[k],trace)

  -> projections()
    @square = TensorSquare.new(@system,@ctx).decompose().verify()
    # The one-copy vector search needs no preferred invariant form.
    # In a reducible module selecting the first scalar projection can
    # discard a whole submodule, invalidating the parity normalization.
    @omega = nil
    alternating = @square.channels[:adjoint].select(-> (p) p.part.sign == -1)
    if @square.channels[:scalar].size != 1 || @square.targets[:adjoint] == nil || alternating.size > 1
      return !alternating.empty?() || @square.channels[:vector].any?(-> (p) p.part.sign == -1)
    @omega = []
    scale = nil
    @d.times -> (i)
      row = {}
      @d.times -> (j)
        q = @square.maps[:scalar][i*@d+j][0]
        if q != nil
          if scale == nil
            scale = q_div(Q_ONE,q)
          row[j] = q_mul(q,scale)
      @omega.push(row)
    @products = []
    factor = nil
    @square.maps[:adjoint].each_with_index -> (row,id)
      if !row.empty?() && factor == nil
        factor = ratio(id / @d,id % @d,row)
    if factor == nil
      return false
    @moment_scale = factor
    @square.maps[:adjoint].each -> (row) @products.push(poly_scale(row,factor))
    true

  -> product(i,j)
    @products[i*@d+j]

  -> apply(row,j)
    out = {}
    @d.times -> (i)
      sum = Q_ZERO
      matrix(i,j).each -> (k,q)
        if row[k] != nil
          sum = q_add(sum,q_mul(q,row[k]))
      if !q_zero?(sum)
        out[i] = sum
    out

  -> stabilizer()
    # The bracket read at free matrix entries is checked below by
    # Jacobi with one module input, i.e. on the full faithful action.
    rows = {}
    @space.bracket.each_with_index -> (poly,k)
      poly.each -> (id,q)
        pair = @ctx.monos[id]
        i = pair[0]-1
        j = pair[2]-1-@m
        if i < j
          key = i*@m+j
          if rows[key] == nil
            rows[key] = {}
          rows[key][k] = q
    rows.each -> (key,row) put(key / @m,key % @m,row)

  -> auxiliary(job)
    r = job.copies
    job.basis.each_with_index -> (x,i)
      if x.keys.all?(-> (idx) idx / r == idx % r)
        @diagonal.push(@m+i)
      job.basis.each_with_index -> (y,j)
        if i < j
          row = job.commutator(x,y)
          if row == nil
            return false
          out = {}
          row.each -> (k,q) out[@m+k] = q
          put(@m+i,@m+j,out)
      r.times -> (a)
        @d.times -> (k)
          row = {}
          r.times -> (b)
            q = x[b*r+a]
            if q != nil
              row[@start+b*@d+k] = q
          put(@m+i,@start+a*@d+k,row)
    true

  -> modules(job)
    @d.times -> (i)
      action = {}
      @d.times -> (j)
        matrix(j,i).each -> (k,q)
          if action[k] == nil
            action[k] = {}
          action[k][j] = q
        term = product(i,j)
        w = @omega[i][j]
        job.copies.times -> (a)
          x = @start+a*@d+i
          job.copies.times -> (b)
            y = @start+b*@d+j
            if x < y
              c = job.mix[a][b]
              row = c == nil ? {} : poly_scale(term,c).dup()
              if w != nil
                job.coordinates[a][b].each -> (l,q) row[@m+l] = q_mul(q,w)
              if job.cross != nil && a != b
                pair = job.cross.terms[a][b]
                job.cross.channel.values[i*@d+j].each -> (k,q)
                  row[@start+pair[0]*@d+k] = q_mul(pair[1],q)
              put(x,y,row)
      job.copies.times -> (a)
        offset = @start+a*@d
        action.each -> (k,terms)
          row = {}
          terms.each -> (j,q) row[offset+j] = q
          put(k,offset+i,row)

  -> nested(out, row, i)
    if row == nil
      return
    row.each -> (k,q)
      term = @table[k][i]
      if term != nil
        poly_add_scaled!(out,term,q)

  # Alternation reduces Jacobi to increasing triples. Skip triples
  # with three zero inner brackets and reuse one residual accumulator.
  -> verify()
    @checks = 0
    acc = {}
    @n.times -> (i)
      a = @table[i]
      j = i+1
      while j < @n
        b = @table[j]
        ab = a[j]
        if ab != nil
          ab.each -> (idx,_)
            degree = @degrees[i]+@degrees[j]
            if @degrees[idx] != (@period == 2 ? degree % 2 : degree)
              raise "grading: inhomogeneous bracket"
        k = j+1
        while k < @n
          if ab != nil || b[k] != nil || a[k] != nil
            nested(acc,ab,k)
            nested(acc,b[k],i)
            nested(acc,@table[k][i],j)
            if !acc.empty?()
              raise "grading: Jacobi failed [i] [j] [k]"
          @checks += 1
          k += 1
        j += 1
    self

  -> fill_vector(job,offset)
    @n = offset+@d
    @table = []
    @n.times -> (_) @table.push(Array.new(@n,nil))
    if offset > 0
      stabilizer()
    @d.times -> (i)
      action = {}
      @d.times -> (j)
        if offset > 0
          matrix(j,i).each -> (k,q)
            if action[k] == nil
              action[k] = {}
            action[k][offset+j] = q
        if i < j
          id = i*@d+j
          row = {}
          if offset > 0
            row = job.value(job.adjoints,id)
          job.value(job.vectors,id).each -> (k,q) row[offset+k] = q
          put(offset+i,offset+j,row)
      action.each -> (k,row) put(k,offset+i,row)

  -> realize_vector(job)
    offset = job.mode == :vector ? 0 : @m
    if @search != nil && !@search.accepts?(offset+@d)
      return false
    fill_vector(job,offset)
    frame = BracketFrame.new(@table,@system,offset)
    finish_frame(frame,offset > 0)

  -> finish_frame(frame,transport)
    @diagonal = frame.diagonal
    if transport || frame.repeated?()
      @chart = frame.discover()
      if @chart == nil
        return false
      @original = @table
      @table = []
      @n.times -> (_) @table.push(Array.new(@n,nil))
      @n.times -> (i)
        @n.times -> (j)
          if i < j
            put(i,j,frame.transported(@chart,i,j))
    # Vector output generally prevents the original direct sum from
    # defining a grading. Use a fundamental grading of the new algebra.
    @internal = true
    @period = 0
    @gradings = BracketGradings.new(@table)
    finish()

  # A parity bracket may satisfy Jacobi while merging roots or leaving
  # a zero weight outside the torus. Keep that failure local to the fit
  # so DETOUR can still try other outputs and coefficient assignments.
  -> finish()
    begin
      @roots = GradedRoots.new(self).discover()
      @fundamental = @gradings.fundamental(@roots.simple)
      if @internal
        @degrees = @fundamental[0]
      verify()
      if @require_simple
        @simplicity = SimpleOrbit.new(@table).discover()
        if @simplicity == nil
          return false
    rescue err
      if err.to_s.starts_with?("grading: ") || err.to_s.starts_with?("roots: ")
        return false
      raise err
    true

  -> realize(job)
    @chart = nil
    @original = nil
    @internal = false
    if job.is_a?(AuxiliaryLift)
      @n = job.n
      @start = job.start
      @table = job.table
      return realize_graded()
    if job.mode == :vector || job.mode == :mixed || job.mode == :adjoint
      return realize_vector(job)
    @start = @m+job.basis.size
    @n = @start+job.copies*@d
    if @search != nil && !@search.accepts?(@n)
      return false
    @table = []
    @n.times -> (_) @table.push(Array.new(@n,nil))
    @diagonal = @system.diagonal.dup()
    stabilizer()
    if !auxiliary(job)
      return false
    modules(job)
    if job.mode == :plane
      return realize_graded()
    if job.cross != nil
      return finish_frame(BracketFrame.new(@table,@system,@start+@d,@diagonal),true)
    @gradings = BracketGradings.new(@table)
    fixed = []
    @m.times -> (i) fixed.push(i)
    @period = 0
    @degrees = @gradings.relative(fixed)
    if @degrees == nil
      @period = 2
      # Several copy pairs can give independent relative gradings.
      # The parity of a module input remains canonical in that case.
      @degrees = @gradings.parity(@table,fixed) || (Array.new(@start,0)+Array.new(@n-@start,1))
    finish()

  # A radical need not admit a split simple root system. Discover
  # diagonal derivations directly and check every Jacobi triple.
  -> realize_graded()
    if @require_simple
      return false
    @internal = true
    @roots = nil
    @fundamental = []
    @period = 0
    @gradings = BracketGradings.new(@table)
    fixed = []
    @m.times -> (i) fixed.push(i)
    @degrees = @gradings.relative(fixed) || Array.new(@n,0)
    begin
      verify()
    rescue err
      if err.to_s.starts_with?("grading: ")
        return false
      raise err
    true

  -> natural(plan)
    @require_simple = true
    @square = TensorSquare.new(@system,@ctx)
    @fit = plan.construct()
    @fit.build(@square)
    @n = @fit.matrices.size
    @diagonal = @fit.diagonal
    @table = []
    @n.times -> (_) @table.push(Array.new(@n,nil))
    @fit.matrices.each_with_index -> (x,i)
      @fit.matrices.each_with_index -> (y,j)
        if i < j
          put(i,j,@fit.coordinates(@fit.commute(x,y)))
    @internal = true
    @period = 0
    @gradings = BracketGradings.new(@table)
    finish() ? self : nil

  -> build(limit = 4, modes = nil, height = nil, dimension = nil, @require_simple = false)
    if modes != nil && (modes.include?(:equivariant) || modes.include?(:free_complement))
      @square = TensorSquare.new(@system,@ctx)
      @omega = nil
    elsif !projections()
      return nil
    @search = ConstructionSearch.new(self,@d,@omega,height,dimension)
    @fit = @search.discover(limit,modes || [:vector,:none,:patterns,:diagonal,:full,:cross])
    @fit == nil ? nil : self

# Reuse positivity, Cartan and reflection discovery on the adjoint
# representation. The rows of this table are themselves Lie elements.
+ GradedRoots < DerivationRoots
  -> new(@lie)
    init_roots()
    @n = @lie.n
    @diagonal = @lie.diagonal

  -> decompose()
    @n.times -> (i)
      weight = []
      @diagonal.each -> (j)
        image = @lie.table[j][i]
        if image != nil && (image.size != 1 || image[i] == nil)
          raise "grading: nondiagonal torus"
        weight.push(image == nil ? Q_ZERO : image[i])
      @weights.push(weight)
      if @diagonal.include?(i)
        if !weight.all?(-> (q) q_zero?(q))
          raise "grading: noncommuting torus"
        next
      if weight.all?(-> (q) q_zero?(q)) || @by_weight[weight.to_s] != nil
        raise "grading: nonsplit or multiple weight"
      @roots.push(i)
      @by_weight[weight.to_s] = i

  -> evaluate(h,k)
    sum = Q_ZERO
    h.each_with_index -> (q,i) sum = q_add(sum,q_mul(q,@weights[k][i]))
    sum

  # Evaluate every root on (1,b,...,b^(r-1)) in simple coroot
  # coordinates. Exclude zero and collisions. Distinct integral rows
  # give distinct polynomials, so only finitely many bases fail.
  -> regular(rows)
    # At base > twice the largest digit, signed expansions are
    # unique. Failure there means the input was not a root system.
    limit = 1
    rows.each -> (_,row)
      row.each -> (_,q)
        if q[1] != 1
          raise "roots: nonintegral adjoint weight"
        bound = 2*q[0].abs+1
        if bound > limit
          limit = bound
    base = 1
    while base <= limit
      point = []
      power = Q_ONE
      @coroots.each -> (_)
        point.push(power)
        power = q_mul(power,[base,1])
      spectrum = {}
      seen = {}
      rows.each -> (k,row)
        value = Q_ZERO
        row.each -> (i,c) value = q_add(value,q_mul(c,point[i]))
        if q_zero?(value) || seen[value.to_s] != nil
          break
        seen[value.to_s] = true
        spectrum[k] = value
      if spectrum.size == rows.size
        return [point,spectrum]
      base += 1
    raise "roots: inseparable adjoint weights"

  -> coroot(k)
    opposite = @by_weight[@weights[k].map(-> (q) q_neg(q)).to_s]
    if opposite == nil
      raise "grading: missing opposite"
    row = @lie.table[k][opposite]
    if row == nil || row.keys.any?(-> (i) !@diagonal.include?(i))
      raise "grading: invalid coroot"
    h = @diagonal.map -> (i) row[i] || Q_ZERO
    eigen = evaluate(h,k)
    if q_zero?(eigen)
      raise "grading: singular coroot"
    scale = q_div([2,1],eigen)
    @opposite.push([opposite,scale])
    h.map -> (q) q_mul(q,scale)

# The generated file uses only ordinary scalar definitions, indexed
# vectors and checked ring identities. Keep the two representations
# separate, since the grading also contains a copy of the stabilizer.
+ ExceptionalCertificate < CubicCertificate
  -> new(@source,@g,@ty,base)
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @vec = "ℕ → " + @field
    @jordan = true
    @name = @source + "Herm"
    @herm = @name
    @algebra = HermitianJordan.new(base)
    @n = @algebra.n
    @cubic = CubicInvariants.new(@algebra,@g).discover()
    @layouts = ModuleSearch.new(@cubic,@g)
    @grammar = @layouts.discover()
    if @grammar == nil
      raise "form: no invariant"
    @space = PolynomialStabilizer.new(@grammar,@g.ctx).solve().check_pairing()
    @lines = []

  -> representation(@name,@n,@m,@system)
    @rank = @system == nil ? 0 : @system.simple.size
    @p = []
    @m.times -> (i) @p.push("p"+(i+1).to_s)

  -> combine(op,x,y)
    if op == "mul"
      return "(" + x + "*" + y + ")"
    "([@herm].[op] [x] [y])"

  # Differentiate the selected tree by the product rule. An input
  # shared by two factors still contributes a term at both occurrences.
  -> expression(id)
    rule = @grammar.chosen[id]
    op = rule[0]
    if rule[1].empty?()
      access = {"a" => "@ 1", "b" => "@ 2", "A" => @herm+".upper @", "B" => @herm+".lower @"}[op]
      return ["("+access.replace("@","x")+")", ["("+access.replace("@","y")+")"]]
    x = expression(rule[1][0])
    y = expression(rule[1][1])
    delta = []
    x[1].each -> (v) delta.push(combine(op,v,y[0]))
    y[1].each -> (v) delta.push(combine(op,x[0],v))
    [combine(op,x[0],y[0]),delta]

  -> invariant()
    h = @herm
    x = axes("x",@grammar.n)
    vector("upper","(x : [@vec]) ",x[2...@n+2])
    vector("lower","(x : [@vec]) ",x[@n+2...@grammar.n])
    scalar("omega","x y","x 1*y 2 - x 2*y 1 + [h].pair ([h].upper x) ([h].lower y) - [h].pair ([h].lower x) ([h].upper y)")
    @lines.push("-- [h] DETOUR dimensions " + @layouts.tried.join(",") + " chosen " + @layouts.layout.join("+"))
    f = @grammar.frontier
    @lines.push("-- [h] DETOUR degree " + @grammar.degree.to_s + " candidates " + @grammar.attempts.join(",") + " cost [f.cost] reused [f.reused] monomials " + @grammar.form.size.to_s)
    values = []
    derivatives = []
    @grammar.coeffs.each -> (id,q)
      term = expression(id)
      values.push(lit(q)+"*"+term[0])
      derivatives.push(lit(q)+"*"+sum_tree(term[1]))
    scalar("quartic","x",sum_tree(values))
    scalar("variation","x y",sum_tree(derivatives))
    defs = ["upper","lower","cross","pair","quartic","variation"]
    identity("euler","x","[h].variation x x = 4*[h].quartic x",defs)
    @lines.push("-> [h].shift (x y : [@vec]) (t : [@field]) (i : ℕ) : [@field] := x i + t*y i")
    left = "8*([h].quartic ([h].shift x y 1) - [h].quartic ([h].shift x y (-1)))"
    left += " - ([h].quartic ([h].shift x y 2) - [h].quartic ([h].shift x y (-2)))"
    identity("coefficient","x y",left+" = 12*[h].variation x y",defs+["shift"])
    symmetries(x)

  -> grading_vector(values)
    entries = []
    values.each_with_index -> (d,i)
      entries.push(d == 0 ? "0" : "([d])*x " + (i+1).to_s)
    vector("grading","(x : [@vec]) ",entries)

  -> symmetries(x)
    h = @herm
    degrees = @grammar.degrees
    step = @grammar.selected[0].step
    @lines.push("-- [h] symmetries " + @grammar.moves.size.to_s + " pairs " + @grammar.pairs.size.to_s + " grading " + degrees.join(",") + " step [step]")
    grading_vector(degrees[0...2]+Array.new(@n,degrees[2])+Array.new(@n,degrees[3]))
    defs = ["upper","lower","cross","pair","variation"]
    identity("invariantGrading","x","[h].variation x ([h].grading x) = 0",defs+["grading"])
    @grammar.selected.each_with_index -> (move,k)
      label = k == 0 ? "rise" : "fall"
      op = h+"."+label
      delta = k == 0 ? step : -step
      bilinear(label,"x c",move.values,x+axes("c",@n))
      identity(label+"Invariant","x c","[h].variation x ([op] x c) = 0",defs+[label])
      identity(label+"Symplectic","x y c","[h].omega ([op] x c) y + [h].omega x ([op] y c) = 0",["omega","upper","lower","pair",label])
      @grammar.n.times -> (j)
        i = j+1
        statement = "[h].grading ([op] x c) [i] - [op] ([h].grading x) c [i] = ([delta])*[op] x c [i]"
        identity(label+"Step"+i.to_s,"x c",statement,["grading",label])

  # Name scalar weights directly to avoid traversing an indexed table
  # of up to 248 branches on each of the reflection checks.
  -> weight(k)
    @name+".w"+(k+1).to_s

  -> weight_definitions()
    a = axes("a",@rank)
    @system.roots.each -> (k)
      row = {}
      @system.coroots.each_with_index -> (h,i)
        q = @system.evaluate(h,k)
        if !q_zero?(q)
          row[i] = q
      scalar("w"+(k+1).to_s,"a",linear(row,a))

  -> reflections()
    @system.simple.each_with_index -> (k,i)
      point = "([@name].basis " + (i+1).to_s + ")"
      @system.simple.each_with_index -> (j,l)
        w = weight(j)
        @lines.push("+ [@name].cartan[i]_[l] : [w] [point] = " + lit([@system.cartan[i][l],1]))
        @lines.push("  simp only \[[w], [@name].basis] <;> ring")
      @system.roots.each -> (j)
        image = weight(@system.reflections[i][j])
        w = weight(j)
        root = weight(k)
        @lines.push("+ [@name].reflect[i]_" + (j+1).to_s + " (a : [@vec]) : [image] a = [w] a - [w] [point]*[root] a")
        @lines.push("  simp only \[[image], [w], [root], [@name].basis] <;> ring")

  -> stationary()
    h = @herm
    d = @name+".derive"
    @lines.push("+ [@name].symplectic (p x y : [@vec]) : [h].omega ([d] p x) y + [h].omega x ([d] p y) = 0")
    @lines.push("  simp only \[[d], [h].omega, [h].upper, [h].lower, [h].pair] <;> ring")
    @lines.push("+ [@name].stationary (p x : [@vec]) : [h].variation x ([d] p x) = 0")
    @lines.push("  simp only \[[d], [h].variation, [h].upper, [h].lower, [h].cross, [h].pair] <;> ring")

  -> stabilizer()
    if @system.kind == nil
      @lines.push("-- [@name] dimension [@n] stabilizer [@m] in original coordinates")
    else
      report("stabilizer")
    bilinear("derive","p x",@space.action,axes("p",@m)+axes("x",@n))
    independent()
    stationary()
    if @system.kind == nil
      return
    roots()
    weight_definitions()
    @system.roots.each -> (k)
      i = k+1
      identity("action"+i.to_s,"a p","[@name].scale a p [i] = " + weight(k) + " a*p [i]",["scale","w"+i.to_s])
    reflections()

  -> bracket_rows(table,deps)
    rows = []
    @n.times -> (_) rows.push([])
    @n.times -> (i)
      j = i+1
      while j < @n
        row = table[i][j]
        if row != nil
          a = i+1
          b = j+1
          row.each -> (k,q)
            deps[k][i] = true
            deps[k][j] = true
            rows[k].push(lit(q)+"*(x [a]*y [b] - x [b]*y [a])")
        j += 1
    rows

  -> extension(lie)
    if @system != nil
      report("adjoint")
    fit = lie.fit
    if fit.is_a?(NaturalBracket)
      @lines.push("-- [@name] natural [fit.family] [fit.size] Jacobi [lie.checks]")
    else
      @lines.push("-- [@name] DETOUR " + lie.search.tried.join(",") + " cost " + lie.search.frontier.cost.to_s)
      @lines.push("-- [@name] copies [fit.copies] unknowns [fit.width] auxiliary " + fit.basis.size.to_s + " Jacobi " + lie.checks.to_s)
      fit.rules.each -> (rule)
        @lines.push("-- [@name] production [rule.target] exchange [rule.sign] coefficients [rule.width]")
    @lines.push("-- [@name] period [lie.period]")
    if fit.is_a?(NaturalBracket)
      @lines.push("-- [@name] internal " + lie.degrees.join(","))
    elsif lie.internal
      @lines.push("-- [@name] internal " + lie.degrees.join(","))
      @lines.push("-- [@name] output "+fit.mode.to_s)
      if fit.mode == :cross
        @lines.push("-- [@name] production vector exchange -1 volume 3")
      if fit.mode == :plane
        @lines.push("-- [@name] production vector exchange -1 plane 2")
    else
      @lines.push("-- [@name] relative " + lie.degrees.join(","))
    lie.fundamental.each_with_index -> (v,i)
      @lines.push("-- [@name] fundamental " + @p[@system.simple[i]] + " " + v.join(","))
    grading_vector(lie.period == 2 ? lie.degrees.map(-> (d) 1-2*d) : lie.degrees)
    @lines.push("-> [@name].basis (j i : ℕ) : [@field] := if i = j then 1 else 0")
    if @system != nil
      weight_definitions()
      a = axes("a",@rank)
      b = axes("b",@rank)
      t = Array.new(@n,"0")
      e = Array.new(@n,"0")
      f = Array.new(@n,"0")
      ab = []
      @system.simple.each_with_index -> (k,i)
        e[k] = a[i]
        pair = @system.opposite[i]
        f[pair[0]] = lit(pair[1]) + "*" + b[i]
        ab.push("("+a[i]+"*"+b[i]+")")
      @system.diagonal.each_with_index -> (k,i) t[k] = diagonal(i,a)
      vector("torus","(a : [@vec]) ",t)
      vector("plus","(a : [@vec]) ",e)
      vector("minus","(b : [@vec]) ",f)
    components = []
    deps = @g.zero(@n)
    bracket_rows(lie.table,deps).each_with_index -> (terms,k)
      i = k+1
      label = "b"+i.to_s
      scalar(label,"x y",sum_tree(terms))
      op = @name+"."+label
      components.push("[op] x y")
      identity("skew"+i.to_s,"x y","[op] x y + [op] y x = 0",[label])
      grade = @name + ".grading"
      if lie.period == 2
        lhs = "[op] ([grade] x) ([grade] y)"
        eigen = 1-2*lie.degrees[k]
      else
        lhs = "[op] ([grade] x) y + [op] x ([grade] y)"
        eigen = lie.degrees[k]
      identity("homogeneous"+i.to_s,"x y",lhs+" = ([eigen])*[op] x y",[label,"grading"])
      if @system != nil
        index = @system.diagonal.index(k)
        rhs = index == nil ? "0" : diagonal(index,ab)
        identity("coroot"+i.to_s,"a b","[op] ([@name].plus a) ([@name].minus b) = "+rhs,[label,"plus","minus"])
        target = "0"
        defs = [label,"torus"]
        if index == nil
          target = weight(k)+" a*x [i]"
          defs.push("w"+i.to_s)
        identity("eigen"+i.to_s,"a x","[op] ([@name].torus a) x = "+target,defs)
    vector("bracket","(x y : [@vec]) ",components)
    jacobi(deps)
    if fit.is_a?(NaturalBracket)
      NaturalCertificate.new(@name,@ty,@lines,fit,@grammar.n).emit(@source+"Stab")
    elsif lie.internal
      output_laws(lie)
    if @system != nil
      reflections()

  # First select the output and its inner projections. Each of these
  # components is already a scalar polynomial, so one parallel expansion
  # suffices. Collect the exact names rather than all n definitions.
  -> jacobi(deps)
    op = @name + ".bracket"
    deps.each_with_index -> (indices,k)
      i = k+1
      names = indices.keys.map -> (l) @name + ".b" + (l+1).to_s
      @lines.push("+ [@name].jacobi[i] (x y z : [@vec]) : [op] ([op] x y) z [i] + [op] ([op] y z) x [i] + [op] ([op] z x) y [i] = 0")
      @lines.push("  simp only \[[op], [@name].b[i]]")
      if !names.empty?()
        @lines.push("  ring \[" + names.join(", ") + "]")

  -> emit()
    @lines = []
    algebra_laws()
    invariants()
    invariant()
    small = DerivationRoots.new(@grammar,@g.ctx,@space).discover()
    lie = GradedLieAlgebra.new(@grammar,small,@g.ctx).build()
    if lie == nil
      raise "form: no compatible extension"
    construct(lie)

  -> construct(lie)
    representation(@source+"Stab",@grammar.n,@space.free.size,lie.system)
    stabilizer()
    if lie.fit.is_a?(NaturalBracket)
      commutator_laws()
    elsif lie.fit.is_a?(AuxiliaryLift)
      @lines.push(SplitObstruction.new(@source,@g,@ty,@frame).span_certificate())
      commutator_laws()
    else
      tensor_laws(lie.square)
      if lie.internal
        projection_laws(lie)
    representation(@source+"Grade",lie.n,lie.n,lie.roots)
    extension(lie)
    if lie.simplicity != nil
      SimpleCertificate.new(@name,@ty,@lines,lie.simplicity).emit()
    @lines.join("\n")

  # Read a tensor as a bilinear polynomial on the dual. Transpose the
  # original matrix action and check the transpose by contraction before
  # using it to certify the highest-weight seeds.
  -> tensor_laws(square)
    x = axes("x",@n)
    y = axes("y",@n)
    transposed = @g.zero(@n)
    dots = []
    @n.times -> (i)
      dots.push(x[i]+"*"+y[i])
      @n.times -> (j)
        @space.outer!(transposed[i],@space.matrix[j*@n+i],{j => Q_ONE},Q_ONE)
    scalar("dot","x y",sum_tree(dots))
    bilinear("transpose","p x",transposed,axes("p",@m)+x)
    h = @name
    identity("transposeLaw","p x y","[h].dot ([h].transpose p x) y = [h].dot x ([h].derive p y)",["dot","transpose","derive"])
    square.parts.each_with_index -> (part,k)
      label = "seed"+(k+1).to_s
      terms = []
      part.seed.each -> (id,q)
        terms.push(lit(q)+"*"+x[id / @n]+"*"+y[id % @n])
      scalar(label,"x y",sum_tree(terms))
      op = h+"."+label
      pivot = part.seed.keys.sort[0]
      a = pivot / @n+1
      b = pivot % @n+1
      if part.weight.any?(-> (q) q[1] != 1)
        raise "form: nonintegral highest weight"
      w = part.weight.map -> (q) q[0]
      @lines.push("-- [h] tensor [label] [part.size] [part.sign] [part.target] weight " + w.join(","))
      identity(label+"Pivot","","[op] ([h].basis [a]) ([h].basis [b]) = "+lit(part.seed[pivot]),[label,"basis"])
      identity(label+"Flip","x y","[op] y x = ([part.sign])*[op] x y",[label])
      coeff = {}
      part.weight.each_with_index -> (q,i)
        if !q_zero?(q)
          coeff[i] = q
      ["plus","h"].each -> (gen)
        rhs = gen == "plus" ? "0" : linear(coeff,axes("a",@rank))+"*[op] x y"
        d = h+".transpose ("+h+"."+gen+" a)"
        law = gen == "plus" ? "Highest" : "Weight"
        identity(label+law,"a x y","[op] ([d] x) y + [op] x ([d] y) = "+rhs,[label,"transpose",gen])

# An independent entry point for a homogeneous polynomial on the
# representation itself. No Jordan algebra or split norm is supplied.
+ PolynomialModule
  ro :n, :gradient, :degree

  -> new(g,poly)
    @n = g.dim
    @degree = poly.empty?() ? 0 : g.degree(poly.keys[0])
    if ![2,3,4].include?(@degree) || poly.keys.any?(-> (id) g.degree(id) != @degree)
      raise "form: expected homogeneous form of degree 2 to 4"
    @gradient = invariant_partials(g,poly,@n)
    if @gradient.any?(-> (v) v.empty?())
      raise "form: unused axis"

+ ExtensionCertificate < ExceptionalCertificate
  ro :uses_strings, :uses_rank, :uses_carrier, :uses_f4, :uses_middle

  -> new(@source,@g,@ty,poly,height = nil,max_copies = nil,@dimension = nil,cross = false,simple = false)
    @unrestricted = cross == :unrestricted
    @classified = cross == :classified
    @bounds_only = cross == :bounds
    input = cross == :input || @classified || @bounds_only
    if input
      cross = false
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @vec = "ℕ → " + @field
    basis = RepresentationBasis.new(@g,poly,height,input)
    if input && @g.dim > 9 && basis.original.free.size != 3
      raise "form: large input requires a three-dimensional stabilizer"
    # Each extra copy costs d coordinates even with no auxiliary
    # algebra. Keep the one-copy vector route, which can omit H.
    if @dimension != nil
      capacity = [1,(@dimension-basis.original.free.size) / @g.dim].max
      max_copies = max_copies == nil ? capacity : [capacity,max_copies].min
    elsif max_copies == nil
      max_copies = 4
    if @dimension != nil && @dimension > basis.original.free.size+max_copies*(@g.dim+max_copies)
      raise "search: requested dimension exceeds the copy capacity"
    native = cross == :equivariant || cross == :free_complement
    fit = -> (frame)
      model = GradedLieAlgebra.new(frame.mod,frame.system,@g.ctx)
      plan = nil
      classical = [6,9,13,15].include?(@g.dim)
      if input && (classical || @g.dim > 15) && frame.system.kind == "A1"
        chain = []
        @g.dim.times -> (i) chain.push([2*i+1-@g.dim,1])
        weights = frame.system.coroots[0]
        if weights == chain || weights == chain.reverse
          choice = PrincipalPlan.new(@g.dim)
          if classical || choice.rank != nil
            plan = choice
      if plan != nil
        @lie = model.natural(plan)
      else
        modes = cross == :unrestricted ? [:plane,:cross] : (cross ? [:cross] : nil)
        if native
          modes = [cross]
        @lie = model.build(max_copies,modes,height,@dimension,simple)
        # Changing basis preserves the kernel dimension of equivariance.
        if !native && @lie == nil && max_copies == 1 && alternating_obstruction(model.square,frame.space.free.size) != nil
          raise "search: no nonzero alternating equivariant map on one copy, use --prove-impossible --max-copies 1"
      @lie != nil
    if native
      @frame = basis.native()
      if !fit.call(@frame)
        raise "form: no compatible extension"
    else
      @frame = basis.discover(fit)
    if @frame == nil
      if height != nil && basis.trace.squares != nil
        raise "search: trace obstruction to a nonzero split symmetry, use --prove-impossible"
      if basis.frames > 0
        if height != nil
          raise "search: no compatible bracket through height "+height.to_s+" across "+basis.frames.to_s+" split forms"
        raise "form: no compatible extension"
      if height != nil && basis.probes > 0
        raise "search: no split basis through height "+height.to_s
      raise "form: no split basis"
    @grammar = @frame.mod
    @space = @frame.space
    @lines = []

  -> commutator_laws()
    h = @name
    bilinear("commute","p q",@space.bracket,axes("p",@m)+axes("q",@m))
    laws("commutes","p q x","[h].derive ([h].commute p q) x @",commutator("p","q"),["derive","commute"])

  # Certify the intertwiners separately, even when two have identical
  # highest weight. Their values on the highest seeds form an identity
  # matrix, witnessing independence within each multiplicity space.
  -> projection_laws(lie)
    commutator_laws()
    @projections = {}
    [:vector,:adjoint].each -> (type)
      channels = lie.square.channels[type]
      channels.each_with_index -> (channel,k)
        label = type.to_s+(k+1).to_s
        @projections[channel.offset] = label
        projection(channel,channels,label)

  -> projection(channel,channels,label)
    h = @name
    rows = []
    channel.width.times -> (_) rows.push([])
    channel.values.each_with_index -> (entry,id)
      i = id / @n+1
      j = id % @n+1
      entry.each -> (k,q) rows[k].push(lit(q)+"*x [i]*y [j]")
    op = h+"."+label
    vector(label,"(x y : [@vec]) ",rows.map(-> (v) sum_tree(v)))
    action = channel.target == :vector ? "derive" : "commute"
    channel.width.times -> (k)
      i = k+1
      s = channel.part.sign
      identity(label+"Flip"+i.to_s,"x y","[op] y x [i] = ([s])*[op] x y [i]",[label])
      rhs = "[op] ([h].derive p x) y [i] + [op] x ([h].derive p y) [i]"
      identity(label+"Equiv"+i.to_s,"p x y","[h].[action] p ([op] x y) [i] = "+rhs,[label,"derive",action])
    # Pick the normalized nonzero output coordinate of this seed.
    image = {}
    channel.part.seed.each -> (id,q) poly_add_scaled!(image,channel.values[id],q)
    if image[channel.pivot] != Q_ONE
      raise "form: invalid highest projection"
    channels.each_with_index -> (other,k)
      # Pair each seed with its own highest-output functional. Two
      # destinations may share a seed but have distinct free columns.
      pivot = other.pivot+1
      terms = []
      other.part.seed.each -> (id,q)
        i = id / @n+1
        j = id % @n+1
        terms.push(lit(q)+"*[op] ([h].basis [i]) ([h].basis [j]) [pivot]")
      rhs = channel.offset == other.offset ? "1" : "0"
      identity(label+"Seed"+(k+1).to_s,"",sum_tree(terms)+" = "+rhs,[label,"basis"])

  -> output_law(i,lhs,defs,terms,j)
    h = @name
    rhs = []
    terms.each -> (entry)
      op = @source+"Stab."+@projections[entry[0].offset]
      rhs.push(lit(entry[1])+"*[op] x y [j]")
      defs.push(op)
    @lines.push("+ [h].output[i] (x y : [@vec]) : "+lhs+" = "+sum_tree(rhs))
    @lines.push("  simp only \["+defs.join(", ")+"] <;> ring")

  -> output_laws(lie)
    h = @name
    f = lie.fit
    if f.is_a?(AuxiliaryLift)
      return lift_laws(lie)
    if f.mode == :cross || f.mode == :plane
      return cross_laws(lie)
    (f.vectors+f.adjoints).each -> (entry)
      @lines.push("-- [h] coefficient "+@projections[entry[0].offset]+" "+lit(entry[1]))
    if lie.chart == nil
      @n.times -> (k)
        i = k+1
        output_law(i,"[h].b[i] x y",["[h].b[i]"],f.vectors,i)
      return
    basis_laws(lie.chart)
    if f.factor != nil
      @lines.push("-- [h] adjoint coefficient "+lit(f.factor))
    split = @n-lie.square.d
    vector("embed","(x : [@vec]) ",Array.new(split,"0")+axes("x",lie.square.d))
    components = []
    bracket_rows(lie.original,@g.zero(@n)).each_with_index -> (terms,k)
      i = k+1
      raw = "raw"+i.to_s
      scalar(raw,"x y",sum_tree(terms))
      components.push("[h].[raw] x y")
      lhs = "[h].[raw] ([h].embed x) ([h].embed y)"
      output_law(i,lhs,["[h].[raw]","[h].embed"],k < split ? f.adjoints : f.vectors,k < split ? i : i-split)
    transport_laws(lie,components)

  -> transport_laws(lie,components)
    h = @name
    vector("original","(x y : [@vec]) ",components)
    @n.times -> (k)
      i = k+1
      deps = lie.chart.rows[k].keys.map -> (j) "b"+(j+1).to_s
      lhs = "[h].forward ([h].bracket x y) [i]"
      rhs = "[h].raw[i] ([h].forward x) ([h].forward y)"
      identity("transport"+i.to_s,"x y",lhs+" = "+rhs,["forward","bracket","raw"+i.to_s]+deps)

  # Check the full bracket on two independent sums of module inputs
  # before the torus basis change. The coefficients here use the
  # normalized projections certified on the original tensor square.
  -> cross_laws(lie)
    h = @name
    st = @source+"Stab"
    f = lie.fit
    d = lie.square.d
    a = lie.m
    start = a+f.basis.size
    p = lie.square.channels[:adjoint].select(-> (v) v.part.sign == -1)[0]
    moment = st+"."+@projections[p.offset]
    product = st+"."+@projections[f.cross.channel.offset]
    r = f.copies
    component = lie.original == nil ? "b" : "raw"
    if lie.original != nil
      scale = q_mul(lie.moment_scale,f.mix[0][2])
      @lines.push("-- [h] cross [moment] "+lit(scale)+" [product]")
      basis_laws(lie.chart)
      components = []
      bracket_rows(lie.original,@g.zero(@n)).each_with_index -> (terms,k)
        i = k+1
        scalar("raw[i]","x y",sum_tree(terms))
        components.push("[h].raw[i] x y")
      transport_laws(lie,components)
    copy_actions(r)
    auxiliary_actions(lie,component)
    pair = []
    lie.omega.each_with_index -> (row,i)
      row.each -> (j,q) pair.push(lit(q)+"*x "+(i+1).to_s+"*y "+(j+1).to_s)
    scalar("pair","x y",sum_tree(pair))
    outputs = []
    @n.times -> (_) outputs.push([])
    xs = ["x1","x2","x3"][0...r].join(" ")
    ys = ["y1","y2","y3"][0...r].join(" ")
    r.times -> (i)
      r.times -> (j)
        args = " x"+(i+1).to_s+" y"+(j+1).to_s+" "
        if f.mix[i][j] != nil
          a.times -> (k) outputs[k].push(lit(q_mul(lie.moment_scale,f.mix[i][j]))+"*[moment]"+args+(k+1).to_s)
        f.coordinates[i][j].each -> (k,q) outputs[a+k].push(lit(q)+"*[h].pair "+args.strip)
        term = f.cross.terms[i][j]
        if term != nil
          d.times -> (k) outputs[start+term[0]*d+k].push(lit(term[1])+"*[product]"+args+(k+1).to_s)
    @n.times -> (k)
      i = k+1
      lhs = "[h].[component][i] ([h].blocks [xs]) ([h].blocks [ys])"
      @lines.push("+ [h].output[i] ([xs] [ys] : [@vec]) : "+lhs+" = "+sum_tree(outputs[k]))
      op = k < a ? moment : (k < start ? "[h].pair" : product)
      @lines.push("  simp only \[[h].[component][i], [h].blocks, [op]] <;> ring")

  # Recover the auxiliary coordinates from pivot entries and check
  # the form determined by the fitted adjoint coefficients, even
  # when it has a radical.
  -> auxiliary_actions(lie,component)
    h = @name
    d = lie.square.d
    f = lie.fit
    r = f.copies
    start = lie.m+f.basis.size
    terms = []
    r.times -> (_) terms.push([])
    f.basis.each_with_index -> (op,i)
      op.each -> (id,q)
        terms[id / r].push(lit(q)+"*p "+(i+1).to_s+"*x "+(id%r+1).to_s)
    vector("act","(p x : [@vec]) ",terms.map(-> (row) sum_tree(row)))
    vector("aux","(p : [@vec]) ",Array.new(lie.m,"0")+axes("p",f.basis.size))
    if f.mode == :cross
      scale = q_mul(lie.moment_scale,f.mix[0][2])
      scalar("metric","x y",lit(scale)+"*(x 1*y 3+x 2*y 2+x 3*y 1)")
    else
      metric = []
      f.mix.each_with_index -> (row,i)
        row.each -> (j,q)
          metric.push(lit(q_mul(lie.moment_scale,q))+"*x "+(i+1).to_s+"*y "+(j+1).to_s)
      scalar("metric","x y",sum_tree(metric))
      if f.mix[0].empty?()
        identity("radical","x","[h].metric ([h].basis 1) x = 0",["metric","basis"])
      if f.basis[0].keys == [1]
        2.times -> (k)
          i = k+1
          identity("squareZero[i]","p q x","[h].act p ([h].act q x) [i] = 0",["act"])
    identity("skewMetric","p x y","[h].metric ([h].act p x) y + [h].metric x ([h].act p y) = 0",["metric","act"])
    f.columns.each_with_index -> (id,k)
      i = k+1
      row = id / r + 1
      col = id%r+1
      identity("faithful[i]","p","[h].act p ([h].basis [col]) [row] = p [i]",["act","basis"])
      if f.mode == :cross
        identity("dual[i]","x","[h].metric x ([h].basis "+(4-i).to_s+")*"+lit(q_div(Q_ONE,scale))+" = x [i]",["metric","basis"])
    # Restrict each input coordinate separately to the copy space.
    variables = ["x","y","z"][0...r]
    names = variables.join(" ")
    vector("slice","([names] : [@vec]) (j : ℕ) ",variables.map(-> (x) x+" j"))
    @n.times -> (k)
      i = k+1
      rhs = "0"
      if k >= start
        axis = (k-start) % d + 1
        block = (k-start) / d + 1
        rhs = "[h].act p ([h].slice [names] [axis]) [block]"
      lhs = "[h].[component][i] ([h].aux p) ([h].blocks [names])"
      identity("auxAction[i]","p "+names,lhs+" = "+rhs,[component+i.to_s,"aux","blocks","act","slice"])

  -> basis_laws(chart)
    h = @name
    x = axes("x",@n)
    vector("forward","(x : [@vec]) ",chart.rows.map(-> (r) linear(r,x)))
    vector("inverse","(x : [@vec]) ",chart.inverse.map(-> (r) linear(r,x)))
    @n.times -> (i)
      j = i+1
      identity("undo"+j.to_s,"x","[h].inverse ([h].forward x) [j] = x [j]",["forward","inverse"])
      identity("redo"+j.to_s,"x","[h].forward ([h].inverse x) [j] = x [j]",["forward","inverse"])

  -> input_name()
    if @frame.chart == nil
      return @source
    h = @name
    basis_laws(@frame.chart)
    args = []
    mapped = []
    @n.times -> (i)
      args.push("z"+(i+1).to_s)
      mapped.push("([h].forward x "+(i+1).to_s+")")
    name = h+".rewritten"
    @lines.push("-> [name] ("+args.join(" ")+" : [@field]) : [@field] := "+discovery_named_expression(@frame.poly,@g.ctx,@ty,args))
    @lines.push("+ [h].transport (x : [@vec]) : [name] "+axes("x",@n).join(" ")+" = [@source] "+mapped.join(" "))
    @lines.push("  simp only \[[name], [@source], [h].forward] <;> ring")
    name

  -> stationary()
    h = @name
    if @frame.route != "native"
      @lines.push("-- [h] frame "+@frame.route+" cost "+@frame.frontier.cost.to_s)
    if @frame.frames > 1
      @lines.push("-- [h] split forms "+@frame.frames.to_s+" reused "+@frame.reused.to_s)
    if @frame.direction != nil
      size = 0
      params = Array.new(@m,0)
      @frame.direction.each -> (k,q)
        params[k] = q[0]
        size += q[0].abs
      @lines.push("-- [h] splitting element "+params.join(",")+" height [size] probes "+@frame.probes.to_s)
    if @frame.probes > 0
      @lines.push("-- [h] spectra "+@frame.spectra.to_s+" trace pruned "+@frame.pruned.to_s+" sign pruned "+@frame.symmetric.to_s+" permutation pruned "+@frame.permuted.to_s)
    if @frame.skipped > 0
      @lines.push("-- [h] sign equivalent prefixes "+@frame.skipped.to_s)
    if @frame.prefixes > 0
      @lines.push("-- [h] permutation equivalent prefixes "+@frame.prefixes.to_s)
    input = input_name()
    x = axes("x",@n)
    y = axes("y",@n)
    terms = []
    @grammar.gradient.each_with_index -> (p,i)
      terms.push("("+discovery_named_expression(p,@g.ctx,@ty,x)+")*"+y[i])
    scalar("variation","x y",sum_tree(terms))
    @lines.push("+ [h].euler (x : [@vec]) : [h].variation x x = " + @grammar.degree.to_s + "*" + input + " " + x.join(" "))
    @lines.push("  simp only \[[h].variation, [input]] <;> ring")
    # Extract the linear coefficient directly from the source. For
    # degrees up to four the only other odd term is cubic.
    samples = []
    [1,-1,2,-2].each -> (t)
      args = []
      @n.times -> (i) args.push("("+x[i]+" + ([t])*"+y[i]+")")
      samples.push(input+" "+args.join(" "))
    @lines.push("+ [h].coefficient (x y : [@vec]) : 8*(" + samples[0]+" - "+samples[1]+") - ("+samples[2]+" - "+samples[3]+") = 12*[h].variation x y")
    @lines.push("  simp only \[[h].variation, [input]] <;> ring")
    identity("stationary","p x","[h].variation x ([h].derive p x) = 0",["variation","derive"])

  # Use a nonzero coordinate of a bracket of module inputs. For a
  # paired form use opposite copies and a stabilizer output.
  -> witness(copies,law = "nonzero",region = :head)
    d = @grammar.n
    start = @n-copies*d
    raw = @lie.original != nil
    table = raw ? @lie.original : @lie.table
    op = raw ? "original" : "bracket"
    label = raw ? "raw" : "b"
    low = region == :head ? 0 : (region == :auxiliary ? @space.free.size : start)
    high = region == :head ? (copies == 1 && !@lie.fit.is_a?(AuxiliaryLift) ? @n : @space.free.size) : (region == :auxiliary ? start : @n)
    d.times -> (i)
      a = (@lie.fit.mode == :plane && region == :head ? @n-d : start)+i
      d.times -> (j)
        b = @n-d+j
        if a < b && table[a][b] != nil
          table[a][b].each -> (k,q)
            if !q_zero?(q) && k >= low && k < high
              x = a+1
              y = b+1
              z = k+1
              h = @name
              @witness = "[h].[op] ([h].basis [x]) ([h].basis [y]) [z] ≠ 0"
              @lines.push("+ [h].[law] : "+@witness)
              @lines.push("  simp only \[[h].[op], [h].[label][z], [h].basis] <;> norm_num")
              return true
    false

  # Check the positive witness against exactly the action appearing
  # in the lower bound, in all coordinates of every module block.
  -> copy_actions(copies)
    h = @name
    n = @grammar.n
    start = @n-copies*n
    st = @source+"Stab"
    bracket = @lie.original == nil ? "bracket" : "original"
    component = @lie.original == nil ? "b" : "raw"
    vector("head","(p : [@vec]) ",axes("p",@space.free.size))
    args = []
    copies.times -> (i) args.push(i < 4 ? ["x","y","z","w"][i] : "v"+(i+1).to_s)
    blocks = Array.new(start,"0")
    args.each -> (v) blocks = blocks+axes(v,n)
    names = args.join(" ")
    vector("blocks","([names] : [@vec]) ",blocks)
    @n.times -> (k)
      i = k+1
      target = "0"
      if k >= start
        arg = args[(k-start) / n]
        target = "[st].derive p [arg] "+((k-start)%n+1).to_s
      @lines.push("+ [h].module[i] (p [names] : [@vec]) : [h].[bracket] ([h].head p) ([h].blocks [names]) [i] = "+target)
      @lines.push("  simp only \[[h].[bracket], [h].[component][i], [h].head, [h].blocks, [st].derive] <;> ring")

  # Replay the subalgebra and every input action in the same coordinates
  # as Jacobi. In the equivariant search also check that H preserves Z.
  -> lift_laws(lie)
    h = @name
    m = lie.m
    st = @source+"Stab"
    f = lie.fit
    copy_actions(f.copies)
    stable = f.mode == :equivariant
    if stable
      vector("extra","(q x : [@vec]) ",Array.new(m,"0")+axes("q",m)+axes("x",@grammar.n))
    @n.times -> (k)
      i = k+1
      rhs = k < m ? "[st].commute p q [i]" : "0"
      @lines.push("+ [h].subalgebra[i] (p q : [@vec]) : [h].b[i] ([h].head p) ([h].head q) = "+rhs)
      @lines.push("  simp only \[[h].b[i], [h].head, [st].commute] <;> ring")
      if stable
        rhs = "0"
        if k >= m && k < 2*m
          rhs = "[st].commute p q "+(i-m).to_s
        elsif k >= 2*m && k < f.start
          rhs = "[st].derive p x "+(i-2*m).to_s
        @lines.push("+ [h].stable[i] (p q x : [@vec]) : [h].b[i] ([h].head p) ([h].extra q x) = "+rhs)
        @lines.push("  simp only \[[h].b[i], [h].head, [h].extra, [st].commute, [st].derive] <;> ring")
    claims = []
    [["nonzero",:head],["auxiliaryOutput",:auxiliary],["moduleOutput",:module]].each -> (pair)
      if !witness(f.copies,pair[0],pair[1])
        raise "grading: inactive mixed output"
      claims.push(@witness)
    @lines.push("+ [h].active : "+claims.join(" ∧ "))
    @lines.push("  exact ⟨[h].nonzero,[h].auxiliaryOutput,[h].moduleOutput⟩")

  -> minimum()
    copies = @lie.fit.copies
    if @dimension != nil
      # Even if the auxiliary part is all End(W), no smaller copy
      # count can attain the requested dimension under this bound.
      m = @space.free.size
      d = @grammar.n
      r = copies-1
      if (r > 0 && @dimension <= m+r*(d+r)) || @lie.n != @dimension
        return nil
    elsif copies > 2 && (@lie.fit.mode != :cross || @unrestricted)
      return nil
    construct(@lie)
    if @lie.fit.is_a?(AuxiliaryLift)
      if copies == 2
        lower = CopyObstruction.new(@source,@g,@ty,@frame).missing_output(@lie.square,false,false,@lie.search.absent)
        if lower == nil
          return nil
        @lines.push(lower)
      @lines.push("-- [@name] minimum scope three active outputs "+@lie.fit.mode.to_s)
      @lines.push("-- [@name] minimum copies [copies]")
      return @lines.join("\n")
    if !witness(copies)
      return nil
    if @lie.fit.mode == :plane || @lie.fit.mode == :cross
      if !witness(copies,"auxiliaryOutput",:auxiliary) || !witness(copies,"moduleOutput",:module)
        return nil
    if @dimension != nil
      if copies > 1 && @lie.fit.mode != :cross && @lie.fit.mode != :plane
        copy_actions(copies)
      aux = @lie.fit.basis.size
      head = @n-copies*d-aux
      @lines.push("+ [@name].size : ([head] : ℕ) + [copies]*[d] + [aux] = [@dimension]")
      @lines.push("  norm_num")
      # The search has positive copy counts. A pure one-copy vector
      # bracket can be smaller than the original stabilizer.
      if copies > 1
        @lines.push(copy_bound(@name,m,d,@dimension,copies))
    elsif @lie.fit.mode == :plane
      lower = CopyObstruction.new(@source,@g,@ty,@frame).no_scalar(@lie.square)
      if lower == nil
        return nil
      @lines.push(lower)
      @lines.push("-- [@name] minimum scope active outputs, arbitrary copy pairing")
    elsif @lie.fit.mode == :cross
      if @lie.simplicity != nil
        lower = CopyObstruction.new(@source,@g,@ty,@frame).no_scalar(@lie.square,true)
        if lower == nil
          return nil
        @lines.push(lower)
        MixedMinimum.new(@name,@field,@lines).emit(true)
        DecompositionCertificate.new(@name,@source+"Stab",@field,@space.free.size,@grammar.n,@lines).emit()
        @lines.push("-- [@name] minimum scope simple, commuting auxiliary action and three active outputs")
      else
        MixedMinimum.new(@name,@field,@lines).emit()
        @lines.push("-- [@name] minimum scope active auxiliary and module outputs")
    elsif copies == 2
      certificate = CopyObstruction.new(@source,@g,@ty,@frame)
      lower = certificate.single(@lie.square,false)
      if lower == nil
        return nil
      @lines.push(lower)
      copy_actions(copies)
      @lines.push(certificate.minimum_law(@witness))
    @lines.push("-- [@name] minimum copies [copies]")
    @lines.join("\n")

  # On the constructed algebra the bracket rows already prove the
  # simultaneous eigenvalue equations. Invert one regular adjoint on
  # every nonzero weight and recover the entire remaining block from
  # the coroots. This checks the zero space without classification.
  -> split_cartan()
    h = @name
    rows = {}
    gram = @g.zero(@rank)
    products = []
    defs = ["killing"]
    @system.roots.each -> (k)
      row = {}
      @system.coroots.each_with_index -> (v,i)
        q = @system.evaluate(v,k)
        if !q_zero?(q)
          row[i] = q
      rows[k] = row
      row.each -> (i,c) poly_add_scaled!(gram[i],row,c)
      w = weight(k)
      products.push("[w] a*[w] b")
      defs.push("w"+(k+1).to_s)
    metric = RationalBasis.new(gram).solve()
    columns = @system.coroots.map -> (v)
      col = {}
      v.each_with_index -> (q,i)
        if !q_zero?(q)
          col[i] = q
      col
    coords = RationalBasis.new(columns).solve()
    if metric == nil || coords == nil
      raise "roots: singular trace form or coroot frame"
    # The sum of positive roots evaluates to two on each simple
    # coroot. Replay the height equation on the actual weight functions.
    @system.simple.each_with_index -> (k,i)
      point = "([h].basis " + (i+1).to_s + ")"
      terms = []
      laws = []
      @system.simple.each_with_index -> (j,l)
        terms.push(@system.heights[l].to_s+"*"+weight(j)+" "+point)
        laws.push("[h].cartan[i]_[l]")
      @lines.push("+ [h].cartanHeight[i] : "+sum_tree(terms)+" = 2")
      @lines.push("  rw \[" + laws.join(",") + "] <;> ring")
    point, spectrum = @system.regular(rows)
    vector("regular","",point.map(-> (q) lit(q)))
    diag = @system.diagonal.map(-> (k) "(x "+(k+1).to_s+")")
    vector("coordinates","(x : [@vec]) ",coords.inverse.map(-> (row) linear(row,diag)))
    @system.diagonal.each -> (k)
      i = k+1
      identity("centralizer"+i.to_s,"x","[h].torus ([h].coordinates x) [i] = x [i]",["torus","coordinates"])
    @system.roots.each -> (k)
      i = k+1
      scale = lit(q_div(Q_ONE,spectrum[k]))
      @lines.push("+ [h].regular[i] (x : [@vec]) : [scale]*[h].b[i] ([h].torus [h].regular) x = x [i]")
      @lines.push("  rw \[[h].eigen[i]]")
      @lines.push("  simp only \[[h].w[i],[h].regular] <;> ring")
    b = axes("b",@rank)
    terms = []
    gram.each_with_index -> (row,i)
      terms.push("(a "+(i+1).to_s+")*"+linear(row,b))
    scalar("killing","a b",sum_tree(terms))
    identity("killingTrace","a b","[h].killing a b = "+sum_tree(products),defs)
    metric.inverse.each_with_index -> (row,i)
      j = i+1
      dual = []
      @rank.times -> (l) dual.push(lit(row[l] || Q_ZERO))
      label = "dualK"+j.to_s
      vector(label,"",dual)
      identity("killingDual"+j.to_s,"a","[h].killing a [h].[label] = a [j]",["killing",label])

    if @classified
      FundamentalCertificate.new(@name,@ty,@lines,@lie).emit(coords.inverse)

  -> input_minimum()
    m = @space.free.size
    d = @grammar.n
    if @lie.fit.is_a?(NaturalBracket)
      construct(@lie)
      split_cartan()
      @uses_carrier = true
      @uses_f4 = !@bounds_only && @lie.fit.family == "F4"
      @uses_middle = !@bounds_only && d == 17
      Sl2Transport.new(@source,@g,@ty,@lines,@frame).emit(@lie.n,@classified,@bounds_only)
      if [6,9].include?(d)
        UnitaryCertificate.new(@source+"Unitary",@ty,@lines,@lie.fit,d).emit(@source+"Stab")
      if @classified && [6,9].include?(d)
        @lines.push("-- [@name] minimum assuming carrier.Matrix [@n]")
        @lines.push("-- [@name] minimum assuming carrier.Model and simplicity [@n]")
      return @lines.join("\n")
    if m == 0
      return nil
    if @lie.n == m+d
      result = total(false)
      if result != nil && m == 3 && d > 4 && @lie.system.kind == "A1" && @has_projector
        Sl2Transport.new(@source,@g,@ty,@lines,@frame).emit()
        @uses_rank = true
        return @lines.join("\n")
      return result
    if m == d
      return doubled(m)
    if m == 3 && d == 4 && @lie.n == m+2*d+3 && @lie.system.kind == "A1"
      weights = @lie.system.coroots[0]
      if weights.any?(-> (q) q[1] != 1) || weights.map(-> (q) q[0]).sort != [-3,-1,1,3]
        return nil
      action = []
      m.times -> (k) action.push(@lie.square.action(k))
      gap = MetricGap.new(@source+"Grade",@source+"Stab",@ty,@lines,action).discover()
      if gap == nil || total(false) == nil
        return nil
      @uses_strings = gap.emit()
      if @uses_strings
        Sl2Transport.new(@source,@g,@ty,@lines,@frame).emit()
        @lines.push("-- [@name] minimum via sl2 strings [@n]")
      else
        @lines.push("-- [@name] minimum via metric normal form [@n]")
      return @lines.join("\n")
    nil

  -> doubled(m)
    adjoint = []
    action = []
    heads = []
    m.times -> (k)
      adjoint.push(@lie.square.adjoint(k))
      action.push(@lie.square.action(k))
      heads.push({k => Q_ONE})
    proof = PlaneOrbit.new(adjoint).discover()
    if proof == nil
      return nil
    split = AmbientSplit.new(proof.table,heads,action).discover()
    if split == nil
      return nil
    representation(@source+"Stab",m,m,@lie.system)
    stabilizer()
    commutator_laws()
    h = @source+"Grade"
    representation(h,2*m,2*m,nil)
    @lines.push("-- [h] dimension [@n] quadratic extension i^2 = -1")
    @lines.push("-> [h].basis (j i : ℕ) : [@field] := if i = j then 1 else 0")
    components = []
    deps = @g.zero(@n)
    bracket_rows(proof.table,deps).each_with_index -> (terms,k)
      i = k+1
      scalar("b[i]","x y",sum_tree(terms))
      components.push("[h].b[i] x y")
      identity("skew[i]","x y","[h].b[i] x y + [h].b[i] y x = 0",["b[i]"])
    vector("bracket","(x y : [@vec]) ",components)
    jacobi(deps)
    PlaneCertificate.new(h,@ty,@lines,proof).emit()
    AmbientCertificate.new(h,@source+"Stab",@ty,@lines,split,nil).emit(adjoint,false)
    @lines.push("-- [h] minimum independent inputs [@n]")
    @lines.join("\n")

  -> total(measure = true)
    m = @space.free.size
    if m == 0 || @lie.n < m+@grammar.n
      return nil
    heads = []
    action = []
    m.times -> (k)
      v = {k => Q_ONE}
      heads.push(@lie.chart == nil ? v : @lie.chart.coordinates(v))
      action.push(@lie.square.action(k))
    split = AmbientSplit.new(@lie.table,heads,action).discover()
    if split == nil
      return nil
    profile = nil
    if measure
      profile = BracketResponse.new(split).discover()
      if profile == nil
        return nil
    construct(@lie)
    if !@lie.internal
      representation(@source+"Stab",@grammar.n,m,@lie.system)
      commutator_laws()
      representation(@source+"Grade",@lie.n,@lie.n,@lie.roots)
    adjoint = []
    m.times -> (i) adjoint.push(@lie.square.adjoint(i))
    ambient = AmbientCertificate.new(@name,@source+"Stab",@ty,@lines,split,profile)
    ambient.emit(adjoint,measure)
    @has_projector = ambient.has_projector
    if !measure && @n == m+@grammar.n
      @lines.push("-- [@name] minimum independent inputs [@n]")
    @lines.join("\n")

  -> emit()
    construct(@lie)
