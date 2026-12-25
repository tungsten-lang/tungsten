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

  -> new(@cubic, @g)
    @ctx = @g.ctx
    @d = @cubic.n
    @n = 2*@d+2
    @axes = @g.vars(@n)
    @nodes = [nil]
    @levels = [[],[]]
    @known = {}
    @cross = @cubic.cross()
    @omega = @g.zero(@n)
    @omega[0][1] = Q_ONE
    @omega[1][0] = Q_NEG_ONE
    @cubic.pair.each -> (id,q)
      m = @ctx.monos[id]
      i = m[0]+1
      j = m[2]+1
      @omega[i][j] = q
      @omega[j][i] = q_neg(q)
    insert(1,0,[@axes[0]],"a",[],1)
    insert(1,0,[@axes[1]],"b",[],1)
    insert(1,1,@axes[2...@d+2],"A",[],1)
    insert(1,-1,@axes[@d+2...@n],"B",[],1)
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
          if m[m.size-2] <= 2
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

# Recover the moment map M(u,v) in the faithful matrix algebra by
# solving tr(M(u,v) D) = omega(Du,v) for every D. Search for a
# compatible bracket before inferring a grading from its support.
+ GradedLieAlgebra
  ro :n, :m, :h, :table, :diagonal, :checks, :degrees, :gradings, :search, :fit

  -> new(@module, @system, @ctx)
    @space = @system.space
    @omega = @module.omega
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

  -> trace_inverse()
    gram = []
    @m.times -> (_) gram.push({})
    @d.times -> (i)
      @d.times -> (j)
        matrix(i,j).each -> (k,q) poly_add_scaled!(gram[k],matrix(j,i),q)
    sys = SparseConstraints.new()
    gram.each_with_index -> (row,k) sys.eliminate(row,k)
    if sys.pivots.size != @m
      raise "grading: singular trace form"
    # The inverse is symmetric. Store its columns as sparse vectors.
    @inverse = []
    @m.times -> (i) @inverse.push(sys.pivots[i][1])

  -> moment(i,j)
    row = {}
    @omega[j].each -> (l,q)
      matrix(l,i).each -> (k,a) poly_add_scaled!(row,@inverse[k],q_neg(q_mul(q,a)))
    row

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
        term = moment(i,j)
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
            if @degrees[idx] != @degrees[i]+@degrees[j]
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

  -> realize(job)
    @start = @m+job.basis.size
    @n = @start+job.copies*@d
    @table = []
    @n.times -> (_) @table.push(Array.new(@n,nil))
    @diagonal = @system.diagonal.dup()
    stabilizer()
    if !auxiliary(job)
      return false
    modules(job)
    @gradings = BracketGradings.new(@table)
    fixed = []
    @m.times -> (i) fixed.push(i)
    @degrees = @gradings.relative(fixed)
    if @degrees == nil
      return false
    begin
      verify()
    rescue err
      if err.to_s.starts_with?("grading: Jacobi failed")
        return false
      raise err
    true

  -> build(limit = 4, modes = [:none,:diagonal,:full])
    trace_inverse()
    @search = ConstructionSearch.new(self,@d,@omega)
    @fit = @search.discover(limit,modes)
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
    @grammar = InvariantGrammar.new(@cubic,@g).discover()
    if @grammar == nil
      raise "form: no invariant"
    @space = PolynomialStabilizer.new(@grammar,@g.ctx).solve().check_pairing()
    @lines = []

  -> representation(@name,@n,@m,@system)
    @rank = @system.simple.size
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

  -> stabilizer()
    report("stabilizer")
    bilinear("derive","p x",@space.action,axes("p",@m)+axes("x",@n))
    independent()
    h = @herm
    d = @name+".derive"
    @lines.push("+ [@name].symplectic (p x y : [@vec]) : [h].omega ([d] p x) y + [h].omega x ([d] p y) = 0")
    @lines.push("  simp only \[[d], [h].omega, [h].upper, [h].lower, [h].pair] <;> ring")
    @lines.push("+ [@name].stationary (p x : [@vec]) : [h].variation x ([d] p x) = 0")
    @lines.push("  simp only \[[d], [h].variation, [h].upper, [h].lower, [h].cross, [h].pair] <;> ring")
    roots()
    weight_definitions()
    @system.roots.each -> (k)
      i = k+1
      identity("action"+i.to_s,"a p","[@name].scale a p [i] = " + weight(k) + " a*p [i]",["scale","w"+i.to_s])
    reflections()

  -> bracket_rows(lie,deps)
    rows = []
    @n.times -> (_) rows.push([])
    @n.times -> (i)
      j = i+1
      while j < @n
        row = lie.table[i][j]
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
    report("adjoint")
    fit = lie.fit
    @lines.push("-- [@name] DETOUR " + lie.search.tried.join(",") + " cost " + lie.search.frontier.cost.to_s)
    @lines.push("-- [@name] copies [fit.copies] unknowns [fit.width] auxiliary " + fit.basis.size.to_s + " Jacobi " + lie.checks.to_s)
    @lines.push("-- [@name] relative " + lie.degrees.join(","))
    lie.gradings.fundamental(@system.simple).each_with_index -> (v,i)
      @lines.push("-- [@name] fundamental " + @p[@system.simple[i]] + " " + v.join(","))
    grading_vector(lie.degrees)
    @lines.push("-> [@name].basis (j i : ℕ) : [@field] := if i = j then 1 else 0")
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
    bracket_rows(lie,deps).each_with_index -> (terms,k)
      i = k+1
      label = "b"+i.to_s
      scalar(label,"x y",sum_tree(terms))
      op = @name+"."+label
      components.push("[op] x y")
      identity("skew"+i.to_s,"x y","[op] x y + [op] y x = 0",[label])
      grade = @name + ".grading"
      identity("homogeneous"+i.to_s,"x y","[op] ([grade] x) y + [op] x ([grade] y) = (" + lie.degrees[k].to_s + ")*[op] x y",[label,"grading"])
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
      @lines.push("  ring \[" + names.join(", ") + "]")

  -> emit()
    @lines = []
    algebra_laws()
    invariants()
    invariant()
    small = DerivationRoots.new(@grammar,@g.ctx,@space).discover()
    representation(@source+"Stab",@grammar.n,@space.free.size,small)
    stabilizer()
    lie = GradedLieAlgebra.new(@grammar,small,@g.ctx).build()
    if lie == nil
      raise "form: no compatible extension"
    representation(@source+"Grade",lie.n,lie.n,GradedRoots.new(lie).discover())
    extension(lie)
    @lines.join("\n")
