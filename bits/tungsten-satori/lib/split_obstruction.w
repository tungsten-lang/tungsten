# Certify the absence of a nonzero split infinitesimal symmetry. The
# theorem quantifies over the original matrix entries, an arbitrary
# change of basis and its inverse. Neither the stabilizer calculation
# nor the sign of its trace form is assumed in the statement.
+ SplitObstruction < CubicCertificate
  -> new(@source,@g,@ty,@basis)
    @n = @g.dim
    @name = @source+"Obstruction"
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @space = @basis.original
    @lines = []

  -> entry(label,i,j)
    "("+label+" "+(i+1).to_s+" "+(j+1).to_s+")"

  -> product(left,right,i,j)
    terms = []
    @n.times -> (k) terms.push(entry(left,i,k)+"*"+entry(right,k,j))
    sum_tree(terms)

  # A centered difference isolates the coefficient of t in Q(x+t y).
  # In degrees three and four subtract the cubic contribution as well.
  -> difference()
    @x = []
    y = []
    @n.times -> (i)
      @x.push(@source == "x[i]" ? "u[i]" : "x[i]")
      y.push(@source == "y[i]" ? "v[i]" : "y[i]")
    values = []
    @scale = @basis.initial.degree == 2 ? 2 : 12
    steps = @scale == 2 ? [1,-1] : [1,-1,2,-2]
    steps.each -> (t)
      args = []
      @n.times -> (i) args.push("("+@x[i]+" + ([t])*"+y[i]+")")
      values.push(@source+" "+args.join(" "))
    expr = "("+values[0]+" - "+values[1]+")"
    if @scale == 12
      expr = "8*"+expr+" - ("+values[2]+" - "+values[3]+")"
    args = (@x+y).join(" ")
    @lines.push("-> [@name].diff ([args] : [@field]) : [@field] := "+expr)
    terms = []
    @basis.initial.gradient.each_with_index -> (p,i)
      terms.push("("+discovery_named_expression(p,@g.ctx,@ty,@x)+")*"+y[i])
    @lines.push("+ [@name].coefficient ([args] : [@field]) : [@name].diff [args] = [@scale]*"+sum_tree(terms))
    @lines.push("  simp only \[[@name].diff, [@source]] <;> ring")

  # Recover independent constraints by evaluating the actual input
  # derivative at small integer points. Elimination carries the linear
  # combination of evaluations needed to prove each pivot equation.
  -> sample(v)
    row = {}
    @basis.initial.gradient.each_with_index -> (p,i)
      value = Q_ZERO
      p.each -> (id,q)
        m = @g.ctx.monos[id]
        term = q
        j = 0
        while j < m.size
          a = v[m[j]-1] || Q_ZERO
          m[j+1].times -> (_) term = q_mul(term,a)
          j += 2
        value = q_add(value,term)
      if !q_zero?(value)
        v.each -> (j,c) row[i*@n+j] = q_mul(value,c)
    @sys.eliminate(row,v)
    @sys.pivots.size == @space.pivots.size

  -> evaluations()
    @sys = LinearConstraints.new()
    points = RationalDirections.new(@n)
    test = -> (v) sample(v)
    # Integer points of total degree at most d suffice for a degree d
    # polynomial. Stop as soon as the samples span the constraint rows.
    height = 1
    while @sys.pivots.size < @space.pivots.size && height <= @basis.initial.degree
      points.visit(height,test)
      height += 1
    if @sys.pivots.size != @space.pivots.size
      raise "incomplete derivative samples"
    @sys.samples.each_with_index -> (v,k)
      point = Array.new(@n,"0")
      v.each -> (i,q) point[i] = lit(q)
      @lines.push("  have s[k] := hyp "+point.join(" "))
    names = []
    @sys.pivots.each -> (id,pair)
      proof = []
      pair[1].each -> (k,q) proof.push(lit(q_div(q,[@scale,1]))+"*s[k]")
      rhs = linear(@space.matrix[id],@params)
      @lines.push("  have r[id] : "+@entries[id]+" = "+rhs+" := by linear_combination "+sum_tree(proof))
      names.push("r[id]")
    names

  -> nonpositive()
    images = []
    @entries = []
    trace = []
    @n.times -> (i)
      row = []
      @n.times -> (j)
        a = entry("p",i,j)
        @entries.push(a)
        row.push(a+"*"+@x[j])
        trace.push(a+"*"+entry("p",j,i))
      images.push(sum_tree(row))
    @params = @space.free.map(-> (id) @entries[id])
    @trace = sum_tree(trace)
    @hyp = "(hyp : ∀ "+@x.join(" ")+" : [@field], [@name].diff "+(@x+images).join(" ")+" = 0)"
    @lines.push("+ [@name].nonpositive (p : ℕ → ℕ → [@field])")
    @lines.push("    "+@hyp+" : "+@trace+" ≤ 0")
    @lines.push("  simp only \[[@name].coefficient] at hyp")
    names = evaluations()
    squares = @basis.trace.squares.map -> (pair)
      lit(pair[0])+"*"+linear(pair[1],@params)+"^2"
    total = sum_tree(squares)
    @lines.push("  have bound : 0 ≤ "+total+" := by positivity")
    @lines.push("  have balance : "+@trace+" = -("+total+") := by")
    @lines.push("    rw \["+names.join(", ")+"]")
    @lines.push("    ring")
    @lines.push("  linarith")

  # H = PB - BW for diagonal W. Expand
  # tr(P²)-tr(W²) = tr((I-BC)P² + (PH+HW)C + (CB-I)W²).
  # Only the diagonal of CB is needed in the last term.
  -> no_split()
    w = axes("w",@n)
    norm = sum_tree(w.map(-> (x) x+"^2"))
    zero = w.map(-> (x) x+" = 0").join(" ∧ ")
    @lines.push("+ [@name].zeroWeights (w : ℕ → [@field]) (h : "+norm+" = 0) : "+zero)
    @lines.push("  nlinarith")
    @lines.push("+ [@name].noSplit (p b c : ℕ → ℕ → [@field]) (w : ℕ → [@field])")
    @lines.push("    "+@hyp)
    proof = []
    @n.times -> (i)
      @n.times -> (j)
        eigen = product("p","b",i,j)+" = "+entry("b",i,j)+"*"+w[j]
        @lines.push("    (e[i][j] : "+eigen+")")
        @lines.push("    (a[i][j] : "+product("b","c",i,j)+" = "+(i == j ? "1" : "0")+")")
        proof.push("("+product("c","p",j,i)+" + "+w[j]+"*"+entry("c",j,i)+")*e[i][j]")
        proof.push("(-"+product("p","p",j,i)+")*a[i][j]")
      @lines.push("    (d[i] : "+product("c","b",i,i)+" = 1)")
      proof.push(w[i]+"^2*d[i]")
    @lines.push("    : "+zero)
    @lines.push("  apply [@name].zeroWeights w")
    @lines.push("  have bound := [@name].nonpositive p hyp")
    @lines.push("  have lower : 0 ≤ "+norm+" := by positivity")
    @lines.push("  have same : "+@trace+" = "+norm+" := by")
    @lines.push("    linear_combination "+sum_tree(proof))
    @lines.push("  linarith")

  -> emit()
    if @basis.trace.squares == nil
      return nil
    @lines.push("-- [@name] no nonzero split symmetry, free "+@space.free.size.to_s+" squares "+@basis.trace.squares.size.to_s)
    difference()
    nonpositive()
    no_split()
    @lines.join("\n")

# All alternating maps from V x V into V or its stabilizer. Work in
# elementary wedge coordinates, independently of the projections found
# by highest-weight search. Keep the row operations for proof replay.
+ AlternatingMapKernel < LinearConstraints
  ro :width

  -> new(square,m,adjoint)
    init_constraints()
    @n = square.d
    @width = adjoint ? m : @n
    # TODO(interpreter): break in Integer.times escapes as __SIGNAL__
    # (uncaught :w_break on Ruby). Keep the rank test in the loop guard.
    a = 0
    while a < m && !full?()
      op = square.action(a)
      out = adjoint ? square.adjoint(a) : op
      @n.times -> (i)
        j = i+1
        while j < @n && !full?()
          @width.times -> (k)
            row = {}
            out.each_with_index -> (col,l)
              if col[k] != nil
                row[(i*@n+j)*@width+l] = col[k]
            op[i].each -> (l,q) subtract!(row,l,j,k,q)
            op[j].each -> (l,q) subtract!(row,i,l,k,q)
            eliminate(row,[a,i,j,k])
          j += 1
      a += 1

  -> subtract!(row,i,j,k,q)
    if i < j
      poly_add_scaled!(row,{(i*@n+j)*@width+k => q},Q_NEG_ONE)
    elsif i > j
      poly_add_scaled!(row,{(j*@n+i)*@width+k => q},Q_ONE)

  -> full?()
    @pivots.size == @n*(@n-1)/2*@width

-> alternating_obstruction(square,m)
  [:vector,:adjoint].each -> (target)
    if square.channels[target].any?(-> (p) p.part.sign == -1)
      return nil
  maps = []
  [false,true].each -> (adjoint)
    kernel = AlternatingMapKernel.new(square,m,adjoint)
    if !kernel.full?()
      return nil
    maps.push(kernel)
  maps

+ SingleCopyObstruction < ExtensionCertificate
  -> new(@source,@g,@ty,basis)
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @vec = "ℕ → "+@field
    @frame = basis.discover()
    @lines = []

  -> wedge()
    terms = []
    @n.times -> (i)
      a = i+1
      b = a+1
      while b <= @n
        terms.push("f [a] [b] k*(x [a]*y [b] - x [b]*y [a])")
        b += 1
    @coeff = "(f : ℕ → ℕ → [@vec])"
    @lines.push("-> [@name].wedge [@coeff] (x y : [@vec]) (k : ℕ) : [@field] := "+sum_tree(terms))

  # Pairing against arbitrary z proves every output coordinate at once.
  -> vanish(sys,label,action)
    h = @name
    @lines.push("-- [h] [label] rank "+sys.pivots.size.to_s)
    @lines.push("+ [h].[label] [@coeff] (x y z : [@vec])")
    terms = []
    sys.width.times -> (k)
      l = k+1
      rhs = "[h].wedge f ([h].derive p u) v [l] + [h].wedge f u ([h].derive p v) [l]"
      @lines.push("    (h[k] : ∀ p u v : [@vec], [h].[action] p ([h].wedge f u v) [l] = "+rhs+")")
      terms.push("z [l]*([h].wedge f x y [l])")
    @lines.push("    : "+sum_tree(terms)+" = 0")
    defs = [h+".wedge",h+".derive",h+".basis"]
    if action == "commute"
      defs.push(h+".commute")
    sys.samples.each_with_index -> (sample,k)
      args = sample[0...3].map(-> (a) "([h].basis "+(a+1).to_s+")")
      @lines.push("  have s[k] := h"+sample[3].to_s+" "+args.join(" "))
      @lines.push("  simp only \["+defs.join(", ")+"] at s[k]")
    rules = [h+".wedge"]
    sys.pivots.each -> (id,pair)
      i = id / sys.width / @n+1
      j = id / sys.width % @n+1
      k = id % sys.width+1
      proof = []
      pair[1].each -> (key,q) proof.push(lit(q)+"*s[key]")
      @lines.push("  have r[id] : f [i] [j] [k] = 0 := by linear_combination "+sum_tree(proof))
      rules.push("r[id]")
    @lines.push("  simp only \["+rules.join(", ")+"] <;> ring")

  -> emit()
    if @frame == nil
      return nil
    @grammar = @frame.mod
    @space = @frame.space
    square = TensorSquare.new(@frame.system,@g.ctx).decompose().verify()
    maps = alternating_obstruction(square,@space.free.size)
    if maps == nil
      return nil
    representation(@source+"Stab",@grammar.n,@space.free.size,@frame.system)
    stabilizer()
    tensor_laws(square)
    commutator_laws()
    wedge()
    vanish(maps[0],"noVector","derive")
    vanish(maps[1],"noAdjoint","commute")
    @lines.join("\n")
