# Find a rank-one square ad(e)^2 = e ⊗ f. An ideal containing
# a vector detected by f contains e, hence its whole adjoint orbit.
# Conversely, if f kills the ideal, so does every f ∘ ad(a). Check
# both spans independently. No root classification enters this test.
+ SimpleOrbit
  ro :seed, :image, :dual, :span

  -> new(@table)
    @n = @table.size

  -> word()
    [@seed,@seed]

  -> square(i)
    form = {}
    @table[i].each_with_index -> (col,j)
      if col == nil
        next
      value = {}
      col.each -> (k,q)
        if @table[i][k] != nil
          poly_add_scaled!(value,@table[i][k],q)
      if !value.empty?()
        if value.size != 1 || value[i] == nil
          return nil
        form[j] = value[i]
    form.empty?() ? nil : form

  -> action(k,v,transpose)
    row = {}
    if transpose
      @table[k].each_with_index -> (col,j)
        if col == nil
          next
        q = Q_ZERO
        col.each -> (i,c)
          if v[i] != nil
            q = q_add(q,q_mul(c,v[i]))
        if !q_zero?(q)
          row[j] = q
    else
      v.each -> (i,q)
        if @table[k][i] != nil
          poly_add_scaled!(row,@table[k][i],q)
    row

  # Keep the short independent words, not the combinations used to
  # reduce them. Each word needs only one application of ideal stability.
  -> orbit(first,transpose)
    sys = LinearConstraints.new()
    sys.eliminate(first.dup(),[first,nil,nil])
    i = 0
    while i < sys.samples.size && sys.samples.size < @n
      v = sys.samples[i][0]
      k = 0
      while k < @table.size && sys.samples.size < @n
        row = action(k,v,transpose)
        if !row.empty?()
          sys.eliminate(row.dup(),[row,i,k])
        k += 1
      i += 1
    sys

  -> discover()
    if @n < 2
      return nil
    @n.times -> (i)
      f = square(i)
      if f == nil
        next
      @span = orbit({i => Q_ONE},false)
      if @span.samples.size != @n
        # A proper nonzero ideal was found.
        return nil
      @dual = orbit(f,true)
      if @dual.samples.size != @n
        return nil
      @seed = i
      @image = f
      return self
    nil

+ SimpleCertificate < CubicCertificate
  -> new(@name,@ty,@lines,@proof,algebra=nil)
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @vec = "ℕ → "+@field
    @n = @proof.span.samples.size
    @defs = []
    @points = []
    @op = @name+".bracket"
    @unit = @name+".basis"
    @law = "simple"
    if algebra == nil
      @n.times -> (i) @defs.push(@name+".b"+(i+1).to_s)
    else
      @op = @name
      @unit = algebra+".basis"
      @law = "irreducible"
    @n.times -> (i) @points.push(point(i))

  -> point(i)
    "("+@unit+" "+(i+1).to_s+")"

  -> bracket(k,x)
    "("+@op+" "+point(k)+" "+x+")"

  -> rules(defs)
    ([@op,@unit]+defs).join(", ")

  # A word of raising operators isolates a highest line. The adjoint
  # certificate uses just two copies of the same operator.
  -> isolation()
    v = "w"
    hit = "hw"
    @proof.word.each -> (k)
      hit = "(stable "+point(k)+" "+v+" "+hit+")"
      v = bracket(k,v)
    [v,hit]

  -> seed()
    h = @name
    e = @points[@proof.seed]
    f = linear(@proof.image,axes("w",@n))
    outer,hit = isolation()
    @lines.push("+ [h].isolate (w z : [@vec]) : [h].pairing z [outer] = [f]*[h].pairing z [e]")
    @lines.push("  simp only \[[h].pairing, "+rules(@defs)+"] <;> ring")

  -> isolate_seed()
    h = @name
    e = @points[@proof.seed]
    f = linear(@proof.image,axes("w",@n))
    outer,hit = isolation()
    @lines.push("  have v0 : I [e] := by")
    @lines.push("    by_contra miss")
    @lines.push("    have d0 : ∀ w, I w → [f] = 0 := by")
    @lines.push("      intro w hw")
    @lines.push("      by_contra nz")
    @lines.push("      apply miss")
    @lines.push("      have hit := [hit]")
    @lines.push("      apply coord ([h].mix (1/[f]) 0 [outer] w) [e] (span (1/[f]) 0 [outer] w hit hw)")
    @lines.push("      intro z")
    @lines.push("      rw \[[h].mixPair, [h].isolate]")
    @lines.push("      linear_combination ([h].pairing z [e])*(mul_inv_cancel."+@ty.name+" [f] nz)")

  -> detect()
    h = @name
    isolate_seed()
    names = []
    @proof.dual.samples.each_with_index -> (entry,j)
      if j != 0
        p = entry[1]
        k = entry[2]
        row = linear(entry[0],axes("w",@n))
        defs = []
        if !@defs.empty?()
          defs = @proof.dual.samples[p][0].keys.map -> (id) @defs[id]
        @lines.push("    have d[j] : ∀ w, I w → [row] = 0 := by")
        @lines.push("      intro w hw")
        @lines.push("      have step := d[p] "+bracket(k,"w")+" (stable "+point(k)+" w hw)")
        @lines.push("      simp only \["+rules(defs)+"] at step")
        @lines.push("      linear_combination step")
      names.push("(d[j] x hx)")
    coords = []
    @n.times -> (i)
      j = i+1
      terms = []
      @proof.dual.pivots[i][1].each -> (k,q) terms.push(lit(q)+"*"+names[k])
      @lines.push("    have zero[j] : x [j] = 0 := by linear_combination "+sum_tree(terms))
      coords.push("zero[j]")
    @lines.push("    exact live ⟨"+coords.join(", ")+"⟩")

  -> generate()
    h = @name
    vectors = [@points[@proof.seed]]
    @proof.span.samples.each_with_index -> (entry,j)
      if j == 0
        next
      p = entry[1]
      k = entry[2]
      v = entry[0]
      args = @points.map -> (e) "("+e+" i)"
      term = "(fun i : ℕ => "+linear(v,args)+")"
      if v.size == 1 && v.values[0] == Q_ONE
        term = @points[v.keys[0]]
      vectors.push(term)
      @lines.push("  have v[j] : I [term] := by")
      @lines.push("    apply coord "+bracket(k,vectors[p])+" [term] (stable "+point(k)+" "+vectors[p]+" v[p])")
      @lines.push("    intro z")
      @lines.push("    simp only \[[h].pairing, "+rules(@defs)+"] <;> ring")
    # Express an arbitrary target in this basis using the row operations
    # that recovered the unit coordinates.
    coeffs = []
    @n.times -> (i) coeffs.push({})
    @proof.span.pivots.each -> (i,pair)
      pair[1].each -> (j,q) coeffs[j][i] = q
    level = []
    @n.times -> (i)
      level.push([linear(coeffs[i],axes("y",@n)),vectors[i],"v"+i.to_s])
    while level.size > 1
      more = []
      i = 0
      while i+1 < level.size
        a = level[i]
        b = level[i+1]
        args = [a[0],b[0],a[1],b[1]].join(" ")
        more.push(["1","([h].mix [args])","(span [args] "+a[2]+" "+b[2]+")"])
        i += 2
      if i < level.size
        more.push(level[i])
      level = more
    # Reduce the pairing of each sparse word separately. Expanding
    # all n² basis tests at once exhausts simp on larger algebras.
    rules = []
    if @n > 16
      vectors.each_with_index -> (term,j)
        value = linear(@proof.span.samples[j][0],axes("z",@n))
        @lines.push("  have pair[j] : ∀ z, [h].pairing z [term] = [value] := by")
        @lines.push("    intro z")
        @lines.push("    simp only \[[h].pairing, [@unit]] <;> ring")
        rules.push("pair"+j.to_s)
    @lines.push("  apply coord "+level[0][1]+" y "+level[0][2])
    @lines.push("  intro z")
    if rules.empty?()
      @lines.push("  simp only \[[h].mixPair, [h].pairing, [@unit]] <;> ring")
    else
      @lines.push("  simp only \[[h].mixPair, "+rules.join(", ")+"]")
      @lines.push("  ring \[[h].pairing]")

  -> seed_rank()
    "rank-one"

  -> emit()
    h = @name
    rank = seed_rank()
    @lines.push("-- [h] [@law] [rank] seed "+(@proof.seed+1).to_s+" orbit [@n] dual [@n]")
    dots = []
    zero = []
    @n.times -> (i)
      j = i+1
      dots.push("z [j]*x [j]")
      zero.push("x [j] = 0")
    scalar("pairing","z x",sum_tree(dots))
    @lines.push("-> [h].mix (a b : [@field]) (u v : [@vec]) (i : ℕ) : [@field] := a*u i+b*v i")
    @lines.push("+ [h].mixPair (a b : [@field]) (u v z : [@vec]) : [h].pairing z ([h].mix a b u v) = a*[h].pairing z u + b*[h].pairing z v")
    @lines.push("  simp only \[[h].pairing, [h].mix] <;> ring")
    seed()
    @lines.push("+ [h].[@law] (I : ([@vec]) → Prop) (x y : [@vec])")
    @lines.push("    (coord : ∀ u v, I u → (∀ z, [h].pairing z u = [h].pairing z v) → I v)")
    @lines.push("    (span : ∀ a b u v, I u → I v → I ([h].mix a b u v))")
    @lines.push("    (stable : ∀ a u, I u → I ([@op] a u))")
    @lines.push("    (hx : I x) (live : ¬ ("+zero.join(" ∧ ")+")) : I y")
    detect()
    generate()
