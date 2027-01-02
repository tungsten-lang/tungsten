# Turn Cartan data into finite witnesses for the real torus character.
# The proof checker sees matrices and root shifts, never a trusted group
# order, a numerical torus sample or a postulated denominator formula.
+ WeylRealization < HighestNotation
  ro :matrices, :signs, :width, :coefficients

  -> new(@a,@trace,limit = 256)
    @rank = @a.size
    @roots = @trace.roots
    @count = @roots.size
    enumerate(limit)
    expand()

  # Right multiplication by the simple reflection only changes column i.
  -> cross(matrix,i)
    matrix.map -> (row)
      out = row.dup()
      @rank.times -> (j) out[i] -= row[j]*@a[j][i]
      out

  -> key(matrix)
    matrix.map(-> (row) row.join(",")).join(";")

  -> enumerate(limit)
    identity = []
    @edges = []
    @rank.times -> (i)
      row = Array.new(@rank,0)
      row[i] = 1
      identity.push(row)
      @edges.push([])
    @matrices = [identity]
    @signs = [1]
    @via = [0]
    known = {key(identity) => 0}
    w = 0
    while w < @matrices.size
      @rank.times -> (i)
        target = cross(@matrices[w],i)
        id = key(target)
        if known[id] == nil
          if @matrices.size >= limit
            raise "roots: Weyl group exceeds [limit] chambers"
          known[id] = @matrices.size
          @matrices.push(target)
          @signs.push(-@signs[w])
          @via.push(i)
        t = known[id]
        if @signs[t] != -@signs[w]
          raise "roots: inconsistent reflection parity"
        @edges[i].push(t)
      w += 1
    @order = @matrices.size

  # A translation is injective on the live exponents. Fill vacant
  # slots with unused zero rows to get an honest permutation.
  -> complete(sources)
    inverse = Array.new(@width,nil)
    while sources.size < @width
      sources.push(nil)
    sources.each_with_index -> (b,i)
      if b != nil
        if inverse[b] != nil
          raise "roots: repeated denominator source"
        inverse[b] = i
    cursor = 0
    @width.times -> (i)
      if sources[i] == nil
        while inverse[cursor] != nil
          cursor += 1
        sources[i] = cursor
        inverse[cursor] = i
    inverse

  -> expand()
    @width = @order
    @coefficients = [[1]]
    @vectors = [[Array.new(@rank,0)]]
    @plus = []
    @minus = []
    @roots.each_with_index -> (root,i)
      rows = {}
      @coefficients[i].each_with_index -> (c,b)
        if c == 0
          next
        [1,-1].each -> (sign)
          v = @vectors[i][b].dup()
          @rank.times -> (j) v[j] += sign*root[j]
          id = v.join(",")
          if rows[id] == nil
            rows[id] = [v,0,nil,nil]
          row = rows[id]
          row[1] += sign*c
          row[sign == 1 ? 2 : 3] = b
      # Preserve cancelled rows for this step's proof. Only the final
      # layer requires a particular order, that of the Weyl chambers.
      layer = []
      if i+1 == @count
        @matrices.each_with_index -> (matrix,w)
          id = matrix.map(-> (row) 2*row.sum()).join(",")
          row = rows[id]
          if row == nil || row[1] != @signs[w]
            raise "roots: unmatched denominator orbit"
          layer.push(row)
          rows.delete(id)
      rows.each -> (_,row)
        if i+1 == @count && row[1] != 0
          raise "roots: residual denominator coefficient"
        layer.push(row)
      @vectors.push(layer.map(-> (row) row[0]))
      @coefficients.push(layer.map(-> (row) row[1]))
      @plus.push(layer.map(-> (row) row[2]))
      @minus.push(layer.map(-> (row) row[3]))
      if layer.size > @width
        @width = layer.size
    @plus_inv = @plus.map(-> (row) complete(row))
    @minus_inv = @minus.map(-> (row) complete(row))

  -> cubes(lines,name,table)
    entries = table.map -> (matrix)
      select("b",matrix.map(-> (row) select("k",row.map(-> (v) v.to_s))))
    lines.push("-> [name] (i b k : ℕ) : ℝ := "+select("i",entries))

  -> emit(lines,d)
    l = @rank
    m = @order
    n = @width
    r = @count
    lines.push("-- Weyl chambers [m], positive roots [r], denominator slots [n]")
    cubes(lines,"ch.M",@matrices)
    lines.push("-> ch.sign (w : ℕ) : ℝ := "+select("w",@signs.map(-> (v) v.to_s)))
    lines.push("-> ch.via (w : ℕ) : ℕ := "+select("w",@via.map(-> (v) v.to_s)))
    lines.push("-> ch.scale (i : ℕ) : ℝ := "+select("i",@trace.scale.map(-> (v) number(v))))
    naturals(lines,"ch.next",@edges)
    _,signed,moves = root_table(@trace.search)
    labels(lines,"ch.simple",signed)
    naturals(lines,"ch.moves",moves)
    lines.push("+ ch.roots : wd.roots [l] [r] highest.a cas.root ch.simple ch.moves")
    lines.push("  decide")
    frame = "ch.M ch.sign ch.next ch.via"
    lines.push("+ ch.chambers : wc.chambers [l] [m] highest.a [frame]")
    lines.push("  decide")
    lines.push("+ ch.metric : wc.simpleMetric [l] highest.a cas.metric ch.scale")
    lines.push("  decide")
    labels(lines,"ch.c",@coefficients)
    cubes(lines,"ch.v",@vectors)
    naturals(lines,"ch.plus",@plus)
    naturals(lines,"ch.back",@plus_inv)
    naturals(lines,"ch.minus",@minus)
    naturals(lines,"ch.undo",@minus_inv)
    path = "ch.c ch.v ch.plus ch.back ch.minus ch.undo"
    lines.push("+ ch.seed : wd.seed [l] [n] (ch.c 0) (ch.v 0)")
    lines.push("  decide")
    lines.push("+ ch.steps : wd.steps [l] [n] [r] cas.root [path]")
    lines.push("  decide")
    lines.push("+ ch.endpoints : wd.endpoints [l] [m] [n] ch.M ch.sign (ch.c [r]) (ch.v [r])")
    lines.push("  decide")
    lines.push("+ ch.distinct : wd.unique [l] [m] (ch.v [r])")
    lines.push("  decide")
    lines.push("+ ch.weyl : wd.Weyl [l] [m] highest.a ch.M ch.sign")
    lines.push("  exact wd.weyl [l] [m] [n] highest.a [frame] (ch.c [r]) (ch.v [r]) ch.chambers ch.endpoints ch.distinct")
    x = "(wc.orbit [l] ch.M)"
    lines.push("+ ch.action (z : ℕ → ℝ) : wc.Action [l] [m] highest.a (wc.orbit [l] ch.M z) ch.sign")
    lines.push("  exact wc.signedAction [l] [m] highest.a [frame] ch.chambers z")
    lines.push("+ ch.operator : ∃ D, wc.Linear D ∧ ∀ u, ∀ w < [m], ∀ z, D (fun y => wc.orbit [l] ch.M y w u) z = wc.metric [l] cas.metric u * wc.orbit [l] ch.M z w u")
    lines.push("  exact wc.operator [l] [m] highest.a cas.metric ch.scale [frame] ch.chambers ch.metric")
    lines.push("+ ch.denominator : wc.prod [r] (wc.factorX [x] cas.root 1) (wc.factorX [x] cas.root (-1)) = wc.wall [m] [x] ch.sign")
    lines.push("  exact wd.denominator [l] [m] [n] [r] highest.a cas.root [frame] [path] ch.chambers ch.seed ch.steps ch.endpoints")
    lines.push("+ ch.rootProduct : wd.RootProduct [l] [m] [r] highest.a ch.simple ch.M ch.sign")
    lines.push("  exact wd.rootProduct [l] [m] [r] highest.a cas.root ch.simple ch.moves [frame] ch.chambers ch.roots ch.denominator")
    lines.push("+ ch.character (z : ℕ → ℝ) : wc.wall [m] [x] ch.sign z * (∑ b < [d], wc.mode [l] (highest.v b) z) = wc.alt [m] (wc.orbit [l] ch.M z) ch.sign (wc.shift (highest.v 0))")
    lines.push("  exact wd.character [l] [m] [d] [r] highest.a highest.v cas.root cas.metric cas.dual ch.scale [frame] cas.reflect cas.flow ch.chambers ch.metric cas.duality ch.denominator cas.stable cas.data z")
    lines.push("+ ch.regular (z : ℕ → ℝ) : wc.wall [m] [x] ch.sign z ≠ 0 ↔ wd.regular [l] [r] cas.root z")
    lines.push("  exact wd.regularity [l] [m] [r] highest.a cas.root [frame] ch.chambers ch.denominator z")
    lines.push("+ ch.quotient (z : ℕ → ℝ) (reg : wd.regular [l] [r] cas.root z) :")
    lines.push("    (∑ b < [d], wc.mode [l] (highest.v b) z) = wc.alt [m] (wc.orbit [l] ch.M z) ch.sign (wc.shift (highest.v 0)) / wc.wall [m] [x] ch.sign z")
    lines.push("  apply (eq_div_iff.real _ _ _ ((ch.regular z).mpr reg)).mpr")
    lines.push("  rw \[mul_comm.real,ch.character z]")
    lines.push("+ ch.quotients : wd.OnQuotients [l] [m] [d] highest.a ch.M ch.sign")
    lines.push("  exact wd.abstractCharacter [l] [m] [d] highest.a highest.v [frame] ch.chambers (by decide) highest.spectrum ch.character")
