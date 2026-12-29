# For even k, End_0(V_{k/2}) contains V_k. If k/2 is odd the top
# line also belongs to the smaller symplectic algebra on that string.
# For odd k the two cross terms between V_k and a trivial symplectic
# plane in Sym^2(V_k + 2V_0) are copies of V_k.
+ NaturalBracket
  ro :diagonal, :matrices, :rows, :dual, :size, :family

  -> new(@d)
    @k = @d-1
    @plane = @k%2 == 1
    @degree = @plane ? @k : @k / 2
    @symplectic = @degree%2 == 1
    @size = @plane ? @d+2 : @degree+1
    @family = @symplectic ? "sp" : "sl"
    @matrices = []
    @pivots = {}
    @diagonal = []

  -> add(matrix,pivot,diagonal)
    id = @matrices.size
    if diagonal
      @diagonal.push(id)
    @pivots[pivot] = [id,matrix[pivot]]
    @matrices.push(matrix)

  -> opposite(i)
    i <= @degree ? @degree-i : @size-1-(i-@d)

  -> sign(i)
    i%2 == 0 ? Q_ONE : Q_NEG_ONE

  -> basis()
    r = @size
    r.times -> (i)
      r.times -> (j)
        if @symplectic
          if i <= j
            pivot = i*r+opposite(j)
            row = {pivot => sign(j)}
            if i != j
              row[j*r+opposite(i)] = sign(i)
            add(row,pivot,i == opposite(j))
        elsif i != j || i+1 < r
          pivot = i*r+j
          row = {pivot => Q_ONE}
          if i == j
            row[r*r-1] = Q_NEG_ONE
          add(row,pivot,i == j)

  -> product(acc,x,y,factor)
    x.each -> (a,q)
      y.each -> (b,c)
        if a%@size == b / @size
          key = (a / @size)*@size+b%@size
          poly_add_scaled!(acc,{key => q_mul(q,c)},factor)

  -> commute(x,y)
    row = {}
    product(row,x,y,Q_ONE)
    product(row,y,x,Q_NEG_ONE)
    row

  # Recover the coordinates from distinct pivots. Verify every entry,
  # including the dependent trace and symplectic partners.
  -> coordinates(x)
    v = {}
    residue = x.dup()
    x.each -> (i,q)
      p = @pivots[i]
      if p != nil
        s = q_div(q,p[1])
        v[p[0]] = s
        poly_add_scaled!(residue,@matrices[p[0]],q_neg(s))
    if !residue.empty?()
      raise "grading: matrix outside natural algebra"
    v

  -> build(square)
    basis()
    r = @size
    f = {}
    e = {}
    h = {}
    @degree.times -> (i)
      f[i*r+i+1] = Q_ONE
      e[(i+1)*r+i] = q_div([(i+1)*(@degree-i),1],[@k,1])
    (@degree+1).times -> (i)
      if 2*i != @degree
        h[i*r+i] = q_div([2*i-@degree,1],[@k,1])
    # The normalized generators have [e,f]=h and [h,e]=2e/k.
    # Start at the lowest weight and read the actual ladder scales
    # from the input. This also works on independently rescaled axes.
    seed = @plane ? opposite(@d) : r-1
    x = @matrices[@pivots[seed][0]]
    embed(square,f,e,h,x)

  -> embed(square,f,e,h,x)
    cols = [coordinates(f),coordinates(e),coordinates(h),coordinates(x)]
    action = square.action(1)
    @k.times -> (j)
      q = action[j][j+1]
      if q == nil
        raise "grading: missing raising coefficient"
      x = poly_scale(commute(e,x),q_div(Q_ONE,q))
      cols.push(coordinates(x))
    @rows = []
    @matrices.each -> (_) @rows.push({})
    cols.each_with_index -> (col,j)
      col.each -> (i,q) @rows[i][j] = q
    sys = LinearConstraints.new()
    @rows.each_with_index -> (row,i) sys.eliminate(row.dup(),i)
    if sys.pivots.size != cols.size
      raise "grading: dependent natural embeddings"
    @dual = []
    cols.size.times -> (i)
      row = {}
      sys.pivots[i][1].each -> (j,q) row[sys.samples[j]] = q
      @dual.push(row)
    self

# Under the principal sl₂, the multiplicity of V_k in the adjoint
# character is the drop between weights k and k+2. Root and coroot
# heights have the same histogram (duality only exchanges B and C).
# Compare construction costs before building any generator matrices.
+ PrincipalPlan
  ro :family, :rank, :cost, :matches

  -> new(@d)
    natural = NaturalBracket.new(@d)
    r = natural.size
    @cost = natural.family == "sp" ? r*(r+1)/2 : r*r-1
    @family = natural.family
    @rank = nil
    @matches = {}
    if @d%2 == 1 && @d > 1
      [["G2",2],["F4",4],["E6",6],["E7",7],["E8",8]].each -> (pair)
        kind,n = pair
        roots = HighestSearch.new(highest_cartan(kind,n)).positive
        mult = 0
        roots.each -> (entry)
          weight = 2*entry[1]
          if weight == @d-1
            mult += 1
          if weight == @d+1
            mult -= 1
        if mult > 0
          price = n+2*roots.size
          @matches[kind] = price
          if price < @cost
            @family = kind
            @rank = n
            @cost = price

  -> construct()
    @rank == nil ? NaturalBracket.new(@d) : PrincipalBracket.new(@d,@family,@rank)

# Generate a split simple algebra inside a discovered highest-weight
# module. Close each nilpotent half by simple commutators, preserving
# root lines. No ambient bracket or principal decomposition is input.
+ PrincipalBracket < NaturalBracket
  -> new(@d,@family,rank)
    @k = @d-1
    @matrices = []
    @diagonal = []
    @span = SparseConstraints.new()
    @cartan = highest_cartan(@family,rank)
    @model = HighestSearch.new(@cartan).find(64).model
    @size = @model.weights.size

  -> flatten(cols)
    row = {}
    cols.each_with_index -> (col,j)
      col.each -> (i,q) row[i*@size+j] = q
    row

  -> insert(x)
    id = @matrices.size
    @span.eliminate(x.dup(),id)
    if @span.samples.size == id
      return false
    @matrices.push(x)
    true

  -> close(generators)
    cursor = @matrices.size
    generators.each -> (g) insert(g)
    while cursor < @matrices.size
      x = @matrices[cursor]
      generators.each -> (g)
        y = commute(g,x)
        if !y.empty?()
          insert(poly_scale(y,q_div(Q_ONE,y[y.keys.min])))
      cursor += 1
    true

  # An interior lowest vector can be a combination of root lines.
  # Solve ad(F)x = 0 inside the normalized weight -1 space.
  -> lowest(f,h)
    candidates = @matrices.select(-> (x) commute(h,x) == poly_scale(x,Q_NEG_ONE))
    rows = {}
    candidates.each_with_index -> (x,j)
      commute(f,x).each -> (i,q)
        if rows[i] == nil
          rows[i] = {}
        rows[i][j] = q
    sys = LinearConstraints.new()
    rows.each -> (i,row) sys.eliminate(row,i)
    kernel = sys.kernel(candidates.size)
    if kernel.empty?()
      raise "grading: principal character has no requested summand"
    x = {}
    kernel.first.each -> (j,q) poly_add_scaled!(x,candidates[j],q)
    x

  -> coordinates(x)
    v = {}
    residue = x.dup()
    x.each -> (i,q)
      p = @span.pivots[i]
      if p != nil
        poly_add_scaled!(v,p[1],q)
        poly_add_scaled!(residue,p[0],q_neg(q))
    if !residue.empty?()
      raise "grading: commutator outside generated algebra"
    v

  -> build(square)
    up = @model.up.map(-> (cols) flatten(cols))
    down = @model.down.map(-> (cols) flatten(cols))
    # Solve Aᵀc = 2 so H = sum c_i H_i has simple-root values 2.
    cols = []
    two = {}
    @cartan.each_with_index -> (row,i)
      col = {}
      row.each_with_index -> (a,j)
        if a != 0
          col[j] = [a,1]
      cols.push(col)
      two[i] = [2,1]
    cols.push(two)
    c = SparseConstraints.new().relation(cols)
    e = {}
    f = {}
    c.each_with_index -> (q,i)
      @diagonal.push(@matrices.size)
      if !insert(commute(up[i],down[i]))
        raise "grading: dependent simple coroots"
      poly_add_scaled!(e,up[i],[1,@k])
      poly_add_scaled!(f,down[i],q)
    close(up)
    close(down)
    h = commute(e,f)
    x = lowest(f,h)
    if commute(h,x) != poly_scale(x,Q_NEG_ONE) || !commute(f,x).empty?()
      raise "grading: wrong principal lowest weight"
    embed(square,f,e,h,x)

# Certify the marked subalgebra and module together. The complement
# may contain any other weights and need not be named in the proof.
+ NaturalCertificate < CubicCertificate
  -> new(@name,@ty,@lines,@fit,@d)
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @vec = "ℕ → "+@field
    @n = @fit.rows.size

  -> emit(st)
    h = @name
    args = axes("p",3)+axes("x",@d)
    vector("include","(p x : [@vec]) ",@fit.rows.map(-> (row) linear(row,args)))
    vector("read","(w : [@vec]) ",@fit.dual.map(-> (row) linear(row,axes("w",@n))))
    args.each_with_index -> (arg,i)
      j = i+1
      identity("recover[j]","p x","[h].read ([h].include p x) [j] = [arg]",["read","include"])
    @n.times -> (i)
      j = i+1
      @lines.push("+ [h].restrict[j] (p q x : [@vec]) : [h].bracket ([h].include p (fun i => 0)) ([h].include q x) [j] = [h].include ([st].commute p q) ([st].derive p x) [j]")
      @lines.push("  simp only \[[h].bracket,[h].b[j],[h].include,[st].commute,[st].derive] <;> ring")
