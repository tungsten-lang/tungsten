# Finite diagonal Casimir data in Dynkin coordinates. Positive roots,
# rather than coroots, index the strings. Normalize the first root
# to squared length two and propagate the ratios across bonds.
+ CasimirTrace < HighestNotation
  ro :roots, :flows, :metric, :dual, :scale, :search

  -> new(@a,@weights)
    @rank = @a.size
    @size = @weights.size
    @scale = [Q_ONE]
    i = 1
    while i < @rank
      j = 0
      while j < i && @a[j][i] == 0
        j += 1
      if j == i
        raise "roots: disconnected Cartan prefix"
      @scale.push(q_mul(@scale[j],q_make(@a[j][i],@a[i][j])))
      i += 1
    transpose = []
    cols = []
    @rank.times -> (b)
      col = {}
      row = []
      @rank.times -> (j)
        x = @a[j][b]
        row.push(x)
        if x != 0
          col[j] = [x,1]
      transpose.push(row)
      cols.push(col)
    # If v = A x in Dynkin labels, ||v||² = sum_i x_i d_i v_i.
    inverse = RationalBasis.new(cols).solve()
    @metric = []
    @rank.times -> (b) @metric.push(poly_scale(inverse.inverse[b],@scale[b]))
    @roots = []
    @dual = []
    @flows = []
    @copies = {}
    @weights.each_with_index -> (v,b)
      key = v.join(",")
      if @copies[key] == nil
        @copies[key] = []
      @copies[key].push(b)
    @search = HighestSearch.new(transpose)
    @search.positive.each -> (pair)
      coord = pair[0]
      root = []
      h = {}
      @rank.times -> (b)
        x = 0
        @rank.times -> (j) x += @a[b][j]*coord[j]
        root.push(x)
        if coord[b] != 0
          h[b] = q_mul([coord[b],1],@scale[b])
      @roots.push(root)
      @dual.push(h)
      @flows.push(string_trace(root,h))

  # The model is in lowering order. On each root string the outgoing
  # trace minus the incoming trace equals (root, weight). Share the
  # outgoing amount equally among copies of the next weight. This is
  # a trace witness, not a choice of individual root-vector entries.
  -> string_trace(root,h)
    incoming = Array.new(@size,Q_ZERO)
    rows = []
    @weights.each_with_index -> (v,b)
      row = {}
      amount = incoming[b]
      h.each -> (j,q) amount = q_add(amount,q_mul(q,[v[j],1]))
      if !q_zero?(amount)
        next_weight = []
        @rank.times -> (j) next_weight.push(v[j]-root[j])
        below = @copies[next_weight.join(",")]
        if below == nil || below[0] <= b || amount[0] < 0
          raise "roots: incomplete Casimir string"
        share = q_div(amount,[below.size,1])
        below.each -> (c)
          row[c] = share
          incoming[c] = q_add(incoming[c],share)
      rows.push(row)
    rows

  -> emit(lines,realize = false)
    r = @roots.size
    lines.push("-- Casimir positive roots [r], spectrum size [@size]")
    labels(lines,"cas.root",@roots)
    matrix(lines,"cas.metric",@metric)
    matrix(lines,"cas.dual",@dual)
    tensor(lines,"cas.flow",@flows)
    lines.push("+ cas.duality : wc.duality [@rank] [r] cas.root cas.metric cas.dual")
    lines.push("  unfold wc.duality")
    lines.push("  decide")
    w = WeylCharacter.new(@a,@weights)
    w.naturals(lines,"cas.reflect",w.permutations())
    lines.push("+ cas.stable : wc.stable [@rank] [@size] highest.a highest.v cas.reflect")
    lines.push("  unfold wc.stable")
    lines.push("  decide")
    lines.push("+ cas.data : wc.TraceData [@rank] [r] [@size] highest.v cas.root (wc.metric [@rank] cas.metric) (wc.pair [@rank] cas.dual) cas.flow")
    lines.push("  unfold wc.TraceData")
    lines.push("  decide")
    if realize
      WeylRealization.new(@a,self).emit(lines,@size)
      return
    ["formula","quotient"].each -> (claim)
      lines.push("+ cas.[claim] (m : ℕ) (X : β → ℕ → (ℕ → ℝ) → ℝ) (sign : ℕ → ℝ) (D : (β → ℝ) → β → ℝ)")
      lines.push("    (G : ∀ z, wc.Action [@rank] m highest.a (X z) sign) (L : wc.Linear D)")
      lines.push("    (unit : ∀ z, X z 0 (fun j => 0) = 1)")
      lines.push("    (ev : ∀ u, ∀ w < m, ∀ z, D (fun x => X x w u) z = wc.metric [@rank] cas.metric u * X z w u)")
      lines.push("    (den : wc.prod [r] (wc.factorX X cas.root 1) (wc.factorX X cas.root (-1)) = wc.wall m X sign) (z : β)")
      if claim == "formula"
        lines.push("    : wc.alt m (X z) sign (fun j => 1) * (∑ b < [@size], X z 0 (highest.v b)) = wc.alt m (X z) sign (wc.shift (highest.v 0))")
        lines.push("  exact wc.productFormula [@rank] m [@size] [r] highest.a highest.v cas.root cas.metric cas.dual X sign D cas.reflect cas.flow G L cas.duality unit ev den cas.stable cas.data z")
      else
        lines.push("    (regular : wc.alt m (X z) sign (fun j => 1) ≠ 0) :")
        lines.push("    (∑ b < [@size], X z 0 (highest.v b)) = wc.alt m (X z) sign (wc.shift (highest.v 0)) / wc.alt m (X z) sign (fun j => 1)")
        lines.push("  exact wc.quotient m [@size] (X z) sign highest.v (cas.formula m X sign D G L unit ev den z) regular")
