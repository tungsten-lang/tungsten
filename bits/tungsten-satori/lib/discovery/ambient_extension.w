# Restrict a bracket table to a marked subalgebra. Only the embedding
# of H and its small action on V are inputs. No fitted copy count,
# grading, auxiliary coordinates or Cartan basis enter this calculation.
+ AmbientSplit
  ro :central, :copies, :basis, :start, :heads, :table, :d, :action

  -> new(@table,@heads,@action)
    @n = @table.size
    @d = @action[0].size

  -> operator(v)
    rows = []
    @n.times -> (_) rows.push({})
    v.each -> (i,q)
      @table[i].each_with_index -> (col,j)
        if col != nil
          col.each -> (k,c) poly_add_scaled!(rows[k],{j => c},q)
    rows

  # K(h,z) = tr(ad(h) ad(z)). Orthogonality removes the marked
  # adjoint copy even when the input itself is the adjoint module.
  -> killing(h)
    row = {}
    @table.each_with_index -> (cols,j)
      z = Q_ZERO
      cols.each_with_index -> (col,k)
        if col != nil
          col.each -> (i,c)
            if h[k][i] != nil
              z = q_add(z,q_mul(h[k][i],c))
      if !q_zero?(z)
        row[j] = z
    row

  # Solve ad(h) X = X rho(h) and K(h,X) = 0 simultaneously.
  -> equations(h,a)
    trace = killing(h)
    h.each -> (row) @fixed.eliminate(row.dup(),nil)
    a.each_with_index -> (col,j)
      guard = {}
      trace.each -> (k,q) guard[j*@n+k] = q
      @maps.eliminate(guard,nil)
      h.each_with_index -> (row,i)
        eq = {}
        row.each -> (k,q) eq[j*@n+k] = q
        col.each -> (k,q) poly_add_scaled!(eq,{k*@n+i => q},Q_NEG_ONE)
        @maps.eliminate(eq,nil)

  # Find an element of filtration degree two of the enveloping
  # algebra acting as (1,0) on ad(H) + V. No Casimir normalization
  # or classification of irreducibles is required.
  -> projector(adjoint)
    m = @heads.size
    system = LinearConstraints.new()
    unit = {}
    m.times -> (k) unit[k*m+k] = Q_ONE
    @d.times -> (k) unit[m*m+k*@d+k] = Q_ONE
    system.eliminate(unit,[-1,-1])
    m.times -> (i)
      m.times -> (j)
        row = {}
        [adjoint,@action].each_with_index -> (rep,which)
          width = rep[i].size
          offset = which == 0 ? 0 : m*m
          rep[j].each_with_index -> (col,k)
            image = {}
            col.each -> (l,q) poly_add_scaled!(image,rep[i][l],q)
            image.each -> (l,q) row[offset+k*width+l] = q
        system.eliminate(row,[i,j])
    goal = {}
    m.times -> (k) goal[k*m+k] = Q_ONE
    weights = {}
    goal.keys.each -> (id)
      pair = system.pivots[id]
      if pair != nil
        poly_add_scaled!(goal,pair[0],Q_NEG_ONE)
        poly_add_scaled!(weights,pair[1],Q_ONE)
    if !goal.empty?()
      return nil
    terms = []
    weights.each -> (i,q) terms.push(system.samples[i]+[q])
    terms

  -> discover()
    @fixed = LinearConstraints.new()
    @maps = LinearConstraints.new()
    @heads.each_with_index -> (v,k) equations(operator(v),@action[k])
    @central = @fixed.kernel(@n)
    @copies = []
    cols = @heads+@central
    @start = cols.size
    @maps.kernel(@n*@d).each -> (map)
      block = []
      @d.times -> (_) block.push({})
      map.each -> (i,q) block[i / @n][i % @n] = q
      @copies.push(block)
      cols = cols+block
    # Nontrivial endomorphism rings, residual summands and degenerate
    # restrictions need another splitting strategy. Fail closed here.
    if @copies.empty?() || cols.size != @n
      return nil
    @basis = RationalBasis.new(cols).solve()
    @basis == nil ? nil : self

# Look for a full-rank table of local scalar observations. Start with
# inputs u_i and readouts p_i. Complete the columns by [u_i,u_j] and
# the rows by p_i([u_j,-]). No hypotheses on how another realization
# brackets two hidden directions enter this test.
+ BracketResponse
  ro :inputs, :words, :tests, :response, :inverse

  -> new(@split)
    @n = @split.table.size

  -> sample(count)
    @inputs = count*@split.d
    w = LinearConstraints.new()
    t = LinearConstraints.new()
    ops = []
    duals = []
    @inputs.times -> (i)
      id = @split.start+i
      v = @split.basis.columns[id]
      f = @split.basis.inverse[id]
      ops.push(@split.operator(v))
      duals.push(f)
      w.eliminate(v.dup(),[v,i,nil])
      t.eliminate(f.dup(),[f,i,nil])
    i = 0
    while i < @inputs && (w.samples.size < @n || t.samples.size < @n)
      rows = ops[i]
      @inputs.times -> (j)
        if i < j && w.samples.size < @n
          v = @split.basis.columns[@split.start+j]
          col = {}
          rows.each_with_index -> (row,k)
            q = dot(row,v)
            if !q_zero?(q)
              col[k] = q
          w.eliminate(col.dup(),[col,i,j])
        if t.samples.size < @n
          f = {}
          duals[j].each -> (k,q) poly_add_scaled!(f,rows[k],q)
          t.eliminate(f.dup(),[f,i,j])
      i += 1
    if t.samples.size != @n || w.samples.size != @n
      return false
    @words = w.samples
    @tests = t.samples
    true

  -> dot(row,col)
    q = Q_ZERO
    row.each -> (k,c)
      if col[k] != nil
        q = q_add(q,q_mul(c,col[k]))
    q

  -> discover()
    @split.copies.size.times -> (r)
      if !sample(r+1)
        next
      columns = []
      @words.each -> (x)
        col = {}
        @tests.each_with_index -> (y,j)
          q = dot(y[0],x[0])
          if !q_zero?(q)
            col[j] = q
        columns.push(col)
      mat = RationalBasis.new(columns).solve()
      if mat != nil
        @response = mat.rows
        @inverse = mat.inverse
        return self
    nil

+ AmbientCertificate < CubicCertificate
  ro :has_projector

  -> new(@name,@st,@ty,@lines,@split,@profile)
    @kind = @ty.name
    @field = @kind == "rat" ? "ℚ" : "ℝ"
    @vec = "ℕ → "+@field
    @n = @split.table.size
    @m = @split.heads.size
    @d = @split.d
    @mix = "(mix : [@field] → [@field] → α → α → α)"
    @br = "(br : α → α → α)"
    @mark = "(u : ℕ → α)"
    @read = "(p : ℕ → α → [@field])"

  -> decomposition()
    h = @name
    a = @split.central.size
    r = @split.copies.size
    @lines.push("-- [h] recovered H [@m] centralizer [a] copies [r] width [@d]")
    x = axes("x",@n)
    vector("assemble","(x : [@vec]) ",@split.basis.rows.map(-> (row) linear(row,x)))
    vector("separate","(x : [@vec]) ",@split.basis.inverse.map(-> (row) linear(row,x)))
    vector("marked","(x : [@vec]) ",x[0...@m])
    coords = axes("[@st].commute p x",@m)+Array.new(a,"0")
    r.times -> (k)
      offset = @split.start+k*@d
      coords = coords+axes("[@st].derive p (fun j : ℕ => x (j+[offset]))",@d)
    vector("restriction","(p x : [@vec]) ",coords)
    @n.times -> (k)
      i = k+1
      identity("separateAssemble[i]","x","[h].separate ([h].assemble x) [i] = x [i]",["separate","assemble"])
      identity("assembleSeparate[i]","x","[h].assemble ([h].separate x) [i] = x [i]",["assemble","separate"])
      lhs = "[h].b[i] ([h].assemble ([h].marked p)) ([h].assemble x)"
      rhs = "[h].assemble ([h].restriction p x) [i]"
      @lines.push("+ [h].restrict[i] (p x : [@vec]) : [lhs] = [rhs]")
      @lines.push("  simp only \[[h].b[i], [h].assemble, [h].restriction, [h].marked, [@st].commute, [@st].derive] <;> ring")

  -> frame()
    @lines.push("    (n : ℕ) (e : ℕ → α) (co : ℕ → α → [@field])")
    @lines.push("    (frame : ∀ f : α → [@field], (∀ r s x y, f (mix r s x y) = r*f x + s*f y) →")
    @lines.push("      ∀ z, (∑ k < n, f (e k)*co k z) = f z)")

  # Any independent embedding H + V suffices, with no assumptions on
  # the other summands. The inverse maps above witness the upper bound.
  -> input_bound()
    b = @m+@d
    @lines.push("-- [@name] independent H and V lower bound [b]")
    @lines.push("+ [@name].inputBound [@mix]")
    frame()
    @lines.push("    [@mark] [@read]")
    @lines.push("    (lin : ∀ i < [b], ∀ r s x y, p i (mix r s x y) = r*p i x + s*p i y)")
    @lines.push("    (embedding : ∀ i < [b], ∀ j < [b], p i (u j) = if i = j then 1 else 0) : [b] ≤ n")
    @lines.push("  exact rank.observations.[@kind] mix n [b] e co frame p u lin embedding")

  -> word(i,j)
    a = "(u "+(i+1).to_s+")"
    j == nil ? a : "(br [a] (u "+(j+1).to_s+"))"

  -> combine_words(lo,hi)
    if lo+1 == hi
      item = @profile.words[lo]
      return ["(x "+hi.to_s+")",word(item[1],item[2])]
    mid = (lo+hi) / 2
    a = combine_words(lo,mid)
    b = combine_words(mid,hi)
    ["1","(mix "+[a[0],b[0],a[1],b[1]].join(" ")+")"]

  # Present a literal upper bound to the caller, but an explicit
  # successor spine to the recursive finite sum rule.
  -> dot_law(k)
    terms = []
    k.times -> (j) terms.push("t "+(j+1).to_s+"*x "+(j+1).to_s)
    @lines.push("+ [@name].dot[k] (t x : [@vec]) : (∑ i < [k], t (i+1)*x (i+1)) = "+sum_tree(terms))
    @lines.push("  have count : [k] = 0"+Array.new(k,"+1").join("")+" := by norm_num")
    @lines.push("  rw \[count, "+Array.new(k,"sum_below_succ").join(", ")+", sum_below_zero]")
    @lines.push("  norm_num <;> ring")

  -> experiment()
    h = @name
    @lines.push("-- [h] local response inputs "+@profile.inputs.to_s+" rank [@n]")
    @lines.push("-> [h].send [@br] [@mix] [@mark] (x : [@vec]) : α := "+combine_words(0,@n)[1])
    tests = []
    @profile.tests.each_with_index -> (entry,k)
      i = entry[1]+1
      term = "p [i] z"
      if entry[2] != nil
        j = entry[2]+1
        term = "p [j] (br (u [i]) z)"
      tests.push("t "+(k+1).to_s+"*"+term)
    @lines.push("-> [h].observe [@br] [@mark] [@read] (t : [@vec]) (z : α) : [@field] := "+sum_tree(tests))
    terms = []
    x = axes("x",@n)
    @profile.response.each_with_index -> (row,k)
      terms.push("t "+(k+1).to_s+"*"+linear(row,x))
    scalar("response","t x",sum_tree(terms))
    vector("drive","(x : [@vec]) ",@profile.inverse.map(-> (row) linear(row,x)))
    @lines.push("+ [h].recover (t x : [@vec]) : [h].response t ([h].drive x) = ∑ k < [@n], t (k+1)*x (k+1)")
    @lines.push("  rw \[[h].response, [h].dot[@n]]")
    @lines.push("  simp only \[[h].drive] <;> ring")

  -> realize()
    h = @name
    offset = @split.start
    @lines.push("-> [h].input (j : ℕ) : [@vec] := [h].assemble ([h].basis (j+[offset]))")
    @lines.push("-> [h].sensor (j : ℕ) (x : [@vec]) : [@field] := [h].separate x (j+[offset])")
    send = "([h].send [h].bracket [h].mix [h].input x)"
    @lines.push("+ [h].realizes (t x : [@vec]) : [h].observe [h].bracket [h].input [h].sensor t [send] = [h].response t x")
    # Select the observed coordinates before reducing any nested Lie
    # words. Expanding the entire input tree under simp exhausts its
    # rewrite budget on the repeated adjoint examples.
    @lines.push("  rw \[[h].response]")
    @lines.push("  simp only \[[h].observe, [h].sensor, [h].separate] <;> ring")

  -> lower_bound()
    h = @name
    @lines.push("+ [h].minimumTotal [@br] [@mix]")
    frame()
    @lines.push("    [@mark] [@read]")
    @lines.push("    (lin : ∀ i r s x y, p i (mix r s x y) = r*p i x + s*p i y)")
    @lines.push("    (right : ∀ z r s x y, br z (mix r s x y) = mix r s (br z x) (br z y))")
    @lines.push("    (data : ∀ t x, [h].observe br u p t ([h].send br mix u x) = [h].response t x) : [@n] ≤ n")
    @lines.push("  apply rank.response.[@kind] mix n [@n] e co frame ([h].observe br u p) (fun x => [h].send br mix u ([h].drive x))")
    @lines.push("  · intro t r s x y")
    @lines.push("    simp only \[[h].observe, right, lin] <;> ring")
    @lines.push("  · intro t x")
    @lines.push("    rw \[data, [h].recover]")

  -> read_product(rep,i,j,f,shift)
    values = []
    rep[j].each_with_index -> (col,k)
      image = {}
      col.each -> (l,q) poly_add_scaled!(image,rep[i][l],q)
      image.each -> (l,q)
        key = f+(l+1).to_s
        values.push(lit(q)+"*[key]*x "+(shift+k+1).to_s)
    sum_tree(values)

  # Check each word separately before combining it with its coefficient.
  # A single simplification of all the dense coordinate formulas exceeds
  # the tactic budget for larger stabilizers.
  -> sparse_words(terms,adjoint)
    rules = []
    terms.each_with_index -> (term,k)
      if term[0] == -1
        next
      i = term[0]
      j = term[1]
      a = "(H ([@st].basis "+(i+1).to_s+"))"
      b = "(H ([@st].basis "+(j+1).to_s+"))"
      point = "(mix 1 1 (H x) (V (fun i : ℕ => x (i+[@m]))))"
      ["a","c"].each -> (f)
        name = "word[f][k]"
        rules.push(name)
        head = read_product(adjoint,i,j,f == "a" ? "t " : "cH t ",0)
        tail = read_product(@split.action,i,j,f == "a" ? "aV t " : "(fun j : ℕ => t (j+[@m])) ",@m)
        @lines.push("    have [name] : [f] t (br [a] (br [b] [point])) = [head] + [tail] := by")
        @lines.push("      simp only \[right, l[f], hh, hv, h[f], v[f]]")
        @lines.push("      simp only \[[@st].commute, [@st].derive, [@st].basis] <;> ring")
    b = @m+@d
    @lines.push("    simp only \[[@name].project, "+rules.join(", ")+", lc, la, hc, ha, vc, va, [@name].dot[b]] <;> ring")

  # Each marked subspace has its own coordinate readout. These may be
  # arbitrary on the other subspace. The inferred double brackets remove
  # the cross terms, proving independence inside any ambient module.
  -> projection_bound(terms,adjoint)
    h = @name
    b = @m+@d
    expr = []
    terms.each -> (term)
      if term[0] == -1
        expr.push(lit(term[2])+"*f z")
        next
      i = term[0]+1
      j = term[1]+1
      expr.push(lit(term[2])+"*f (br (H ([@st].basis [i])) (br (H ([@st].basis [j])) z))")
    @lines.push("-> [h].project [@br] (H : ([@vec]) → α) (f : α → [@field]) (z : α) : [@field] := "+sum_tree(expr))
    @lines.push("+ [h].actionBound [@br] [@mix]")
    frame()
    @lines.push("    (H V : ([@vec]) → α) (a c : ([@vec]) → α → [@field]) (aV cH : ([@vec]) → [@vec])")
    @lines.push("    (la : ∀ t r s x y, a t (mix r s x y) = r*a t x + s*a t y)")
    @lines.push("    (lc : ∀ t r s x y, c t (mix r s x y) = r*c t x + s*c t y)")
    @lines.push("    (right : ∀ z r s x y, br z (mix r s x y) = mix r s (br z x) (br z y))")
    @lines.push("    (hh : ∀ p x, br (H p) (H x) = H ([@st].commute p x))")
    @lines.push("    (hv : ∀ p x, br (H p) (V x) = V ([@st].derive p x))")
    ha = []
    hc = []
    va = []
    vc = []
    @m.times -> (k)
      i = k+1
      ha.push("t [i]*x [i]")
      hc.push("cH t [i]*x [i]")
    @d.times -> (k)
      i = k+1
      j = @m+i
      va.push("aV t [i]*x [i]")
      vc.push("t [j]*x [i]")
    @lines.push("    (ha : ∀ t x, a t (H x) = "+sum_tree(ha)+")")
    @lines.push("    (vc : ∀ t x, c t (V x) = "+sum_tree(vc)+")")
    @lines.push("    (hc : ∀ t x, c t (H x) = "+sum_tree(hc)+")")
    @lines.push("    (va : ∀ t x, a t (V x) = "+sum_tree(va)+") : [b] ≤ n")
    test = "(fun t z => [h].project br H (a t) z + c t z - [h].project br H (c t) z)"
    send = "(fun x => mix 1 1 (H x) (V (fun i : ℕ => x (i+[@m]))))"
    @lines.push("  apply rank.response.[@kind] mix n [b] e co frame [test] [send]")
    @lines.push("  · intro t r s x y")
    @lines.push("    simp only \[[h].project, right, la, lc] <;> ring")
    @lines.push("  · intro t x")
    if @m > 15
      return sparse_words(terms,adjoint)
    @lines.push("    simp only \[[h].project, right, la, lc, hh, hv, ha, vc, hc, va, [h].dot[b]]")
    @lines.push("    simp only \[[@st].commute, [@st].derive, [@st].basis] <;> ring")

  -> emit(adjoint,measure = true)
    decomposition()
    dot_law(@n)
    weights = @split.projector(adjoint)
    @has_projector = weights != nil
    if weights == nil
      input_bound()
    else
      if @m+@d != @n
        dot_law(@m+@d)
      projection_bound(weights,adjoint)
    if !measure
      return
    experiment()
    realize()
    lower_bound()
