# Recover a second embedding into a special unitary algebra. Work over
# the input field with separate real and imaginary matrix coordinates.
# On the odd string keep just one of the two trivial directions. The
# compressed cross term need not preserve any form until projected.
+ UnitaryCertificate < CubicCertificate
  -> new(@name,@ty,@lines,@fit,@d)
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @vec = "ℕ → "+@field
    @extra = @fit.family == "sp"
    @n = @extra ? @fit.size-1 : @fit.size
    @width = @n*@n
    @irrep = @extra ? @n-1 : @n

  -> compress()
    cols = []
    (@d+3).times -> (_) cols.push({})
    @fit.rows.each_with_index -> (row,k)
      @fit.matrices[k].each -> (pos,b)
        i = pos / @fit.size
        j = pos % @fit.size
        if @extra
          if i == @irrep || j == @irrep
            next
          if i == @n
            i -= 1
          if j == @n
            j -= 1
        row.each -> (l,a)
          poly_add_scaled!(cols[l],{i*@n+j => q_mul(a,b)},Q_ONE)
    cols

  -> put(sys,op,g)
    @irrep.times -> (i)
      @irrep.times -> (j)
        row = {}
        @irrep.times -> (k)
          a = op[k*@n+i]
          b = op[k*@n+j]
          if a != nil
            poly_add_scaled!(row,{k*@irrep+j => a},Q_ONE)
          if b != nil
            poly_add_scaled!(row,{i*@irrep+k => b},Q_ONE)
        sys.eliminate(row,[g,i,j])

  # Solve A^t B + B A = 0 on the irreducible block without fixing
  # symmetry in advance. An alternating B contributes iB to the
  # Hermitian form. The extra trivial line has norm one.
  -> pairing(cols)
    sys = LinearConstraints.new()
    3.times -> (g) put(sys,cols[g],g)
    space = sys.kernel(@irrep*@irrep)
    if space.size != 1
      raise "unitary: expected one invariant pairing, found "+space.size.to_s
    b = space[0]
    sym = true
    alt = true
    b.each -> (id,q)
      t = b[(id%@irrep)*@irrep+id / @irrep]
      if t != q
        sym = false
      if t != q_neg(q)
        alt = false
    if sym == alt
      raise "unitary: inconsistent form type"
    rows = []
    @irrep.times -> (_) rows.push({})
    b.each -> (id,q) rows[id%@irrep][id / @irrep] = q
    basis = RationalBasis.new(rows).solve()
    if basis == nil
      raise "unitary: singular pairing"
    @gram = [{},{}]
    @inv = [{},{}]
    block = alt ? 1 : 0
    b.each -> (id,q) @gram[block][(id / @irrep)*@n+id%@irrep] = q
    basis.inverse.each_with_index -> (row,i)
      row.each -> (j,q) @inv[block][i*@n+j] = alt ? q_neg(q) : q
    if @extra
      @gram[0][@width-1] = Q_ONE
      @inv[0][@width-1] = Q_ONE

  -> product(x,y)
    acc = {}
    x.each -> (a,q)
      y.each -> (b,c)
        if a%@n == b / @n
          key = (a / @n)*@n+b%@n
          poly_add_scaled!(acc,{key => q_mul(q,c)},Q_ONE)
    acc

  # The skew-Hermitian projections of X and iX are intertwiners.
  # Test the full column rank for each phase and keep a left inverse.
  -> project(cols,imaginary)
    @re = []
    @im = []
    @width.times -> (_)
      @re.push({})
      @im.push({})
    cols.each_with_index -> (x,k)
      if k < 3
        x.each -> (id,q) @re[id][k] = q
        next
      t = {}
      x.each -> (id,q) t[(id%@n)*@n+id / @n] = q
      a = product(@inv[0],product(t,@gram[0]))
      poly_add_scaled!(a,product(@inv[1],product(t,@gram[1])),Q_NEG_ONE)
      b = product(@inv[0],product(t,@gram[1]))
      poly_add_scaled!(b,product(@inv[1],product(t,@gram[0])),Q_ONE)
      if imaginary
        poly_add_scaled!(a,x,Q_ONE)
        a.each -> (id,q) @im[id][k] = q
        b.each -> (id,q) @re[id][k] = q_neg(q)
      else
        y = x.dup()
        poly_add_scaled!(y,a,Q_NEG_ONE)
        y.each -> (id,q) @re[id][k] = q
        b.each -> (id,q) @im[id][k] = q_neg(q)
    sys = LinearConstraints.new()
    both = @re+@im
    both.each_with_index -> (row,id) sys.eliminate(row.dup(),id)
    if sys.pivots.size != @d+3
      return false
    @read = []
    (@d+3).times -> (i)
      row = {}
      sys.pivots[i][1].each -> (j,q) row[sys.samples[j]] = q
      @read.push(row)
    true

  -> constant(label,op)
    row = []
    @n.times -> (_) row.push({})
    op.each -> (id,q) row[id / @n][id%@n] = q
    u = axes("u",@n)
    vector(label,"(u : [@vec]) ",row.map(-> (r) linear(r,u)))

  -> variable(label,args,op)
    u = axes("u",@n)
    vars = axes("p",3)+axes("x",@d)
    values = []
    @n.times -> (i)
      terms = []
      @n.times -> (j)
        row = op[i*@n+j]
        if !row.empty?()
          terms.push(linear(row,vars)+"*"+u[j])
      values.push(sum_tree(terms))
    vector(label,"([args] u : [@vec]) ",values)

  -> recovery(st)
    tests = []
    ["re","im"].each -> (part)
      args = part == "re" ? "p x" : "x"
      @n.times -> (i)
        @n.times -> (j)
          tests.push("([@name].[part] [args] ([st].basis "+(j+1).to_s+") "+(i+1).to_s+")")
    vars = axes("p",3)+axes("x",@d)
    @read.each_with_index -> (row,i)
      @lines.push("+ [@name].recover"+(i+1).to_s+" (p x : [@vec]) : "+linear(row,tests)+" = "+vars[i])
      @lines.push("  simp only \[[@name].re,[@name].im,[st].basis] <;> ring")
    trace = []
    @n.times -> (i) trace.push(tests[i*@n+i])
    @lines.push("+ [@name].traceRe (p x : [@vec]) : "+sum_tree(trace)+" = 0")
    @lines.push("  simp only \[[@name].re,[st].basis] <;> ring")
    trace = []
    @n.times -> (i) trace.push(tests[@width+i*@n+i])
    @lines.push("+ [@name].traceIm (x : [@vec]) : "+sum_tree(trace)+" = 0")
    @lines.push("  simp only \[[@name].im,[st].basis] <;> ring")

  -> pairing_laws()
    h = @name
    constant("gr",@gram[0])
    constant("gi",@gram[1])
    constant("ir",@inv[0])
    constant("ii",@inv[1])
    terms = []
    @n.times -> (i) terms.push("(u "+(i+1).to_s+")*(v "+(i+1).to_s+")")
    scalar("dot","u v",sum_tree(terms))
    identity("symmetric","u v","[h].dot u ([h].gr v) = [h].dot v ([h].gr u)",["dot","gr"])
    identity("alternating","u v","[h].dot u ([h].gi v) + [h].dot v ([h].gi u) = 0",["dot","gi"])
    laws("inverseRe","u","[h].ir ([h].gr u) @ - [h].ii ([h].gi u) @","u @",["ir","gr","ii","gi"])
    laws("inverseIm","u","[h].ir ([h].gi u) @ + [h].ii ([h].gr u) @","0",["ir","gr","ii","gi"])
    re = "[h].dot u ([h].gr ([h].re p x v)) - [h].dot u ([h].gi ([h].im x v)) + [h].dot ([h].re p x u) ([h].gr v) + [h].dot ([h].im x u) ([h].gi v)"
    im = "[h].dot u ([h].gi ([h].re p x v)) + [h].dot u ([h].gr ([h].im x v)) + [h].dot ([h].re p x u) ([h].gi v) - [h].dot ([h].im x u) ([h].gr v)"
    identity("preserveRe","p x u v",re+" = 0",["dot","gr","gi","re","im"])
    identity("preserveIm","p x u v",im+" = 0",["dot","gr","gi","re","im"])

  -> emit(st)
    cols = compress()
    pairing(cols)
    if !project(cols,false) && !project(cols,true)
      raise "unitary: dependent projection"
    h = @name
    @lines.push("-- [h] complex dimension [@n] Hermitian form")
    variable("re","p x",@re)
    variable("im","x",@im)
    recovery(st)
    pairing_laws()
    g = "[h].re p (fun i => 0)"
    @n.times -> (i)
      j = i+1
      @lines.push("+ [h].bracketRe[j] (p q x u : [@vec]) : [g] ([h].re q x u) [j] - [h].re q x ([g] u) [j] = [h].re ([st].commute p q) ([st].derive p x) u [j]")
      @lines.push("  simp only \[[h].re,[st].commute,[st].derive] <;> ring")
      @lines.push("+ [h].bracketIm[j] (p x u : [@vec]) : [g] ([h].im x u) [j] - [h].im x ([g] u) [j] = [h].im ([st].derive p x) u [j]")
      @lines.push("  simp only \[[h].re,[h].im,[st].derive] <;> ring")
