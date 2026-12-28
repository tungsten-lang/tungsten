# Compute the metric Jacobi obstruction from the action alone. In a
# putative small algebra the marked odd module and its dual leave at
# most two orthogonal directions. Keep both diagonal inverse norms free.
+ MetricGap < CubicCertificate
  ro :values, :forms, :jacobi, :target

  -> new(@name,@st,@ty,@lines,@action)
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @kind = @ty.name
    @n = 8

  # Coordinates of all invariant alternating forms on two copies.
  # For a single copy also test uniqueness among arbitrary bilinear
  # forms. This distinguishes the symplectic case from a symmetric one.
  -> invariant(n,mode)
    sys = LinearConstraints.new()
    if mode != :all
      n.times -> (i)
        n.times -> (j)
          row = {i*n+j => Q_ONE}
          poly_add_scaled!(row,{j*n+i => Q_ONE},mode == :alternating ? Q_ONE : Q_NEG_ONE)
          sys.eliminate(row,[-1,i,j])
    @action.each_with_index -> (a,h)
      n.times -> (i)
        n.times -> (j)
          row = {}
          a[i%4].each -> (k,q) row[(i-i%4+k)*n+j] = q
          a[j%4].each -> (k,q) poly_add_scaled!(row,{i*n+j-j%4+k => q},Q_ONE)
          sys.eliminate(row,[h,i,j])
    sys

  -> metrics()
    forms = invariant(4,:all).kernel(16)
    if forms.size != 1
      return false
    g = forms[0]
    gram = []
    @n.times -> (i)
      row = {}
      @n.times -> (j)
        if i / 4 != j / 4
          q = g[i%4*4+j%4] || Q_ZERO
          if q_neg(q) != (g[j%4*4+i%4] || Q_ZERO)
            return false
          if !q_zero?(q)
            row[j] = i < 4 ? q : q_neg(q)
      gram.push(row)
    @odd = RationalBasis.new(gram).solve()
    trace = []
    @action.each -> (a)
      row = {}
      @action.each_with_index -> (b,h)
        t = Q_ZERO
        a.each_with_index -> (col,j)
          col.each -> (k,q)
            if b[k][j] != nil
              t = q_add(t,q_mul(q,b[k][j]))
        if !q_zero?(t)
          row[h] = t
      trace.push(row)
    @even = RationalBasis.new(trace).solve()
    @odd != nil && @even != nil

  -> moment(i,j)
    out = {}
    @action.each_with_index -> (a,h)
      a[i%4].each -> (k,q)
        g = @odd.rows[i-i%4+k][j]
        if g != nil
          out[h] = q_mul(q,g)
    out

  # Each scalar Jacobi equation is linear in the six entries of
  # the Gram matrix of the three possible residual projections.
  -> contraction(row,i,j,k,l)
    left = moment(i,j)
    right = moment(k,l)
    left.each -> (s,p)
      right.each -> (t,q)
        g = @even.inverse[s][t]
        if g != nil
          poly_add_scaled!(row,{9 => g},q_mul(p,q))
    @forms.each_with_index -> (x,s)
      p = x[i*@n+j]
      if p == nil
        next
      @forms.each_with_index -> (y,t)
        q = y[k*@n+l]
        if q != nil
          id = s <= t ? 3*s+t : 3*t+s
          poly_add_scaled!(row,{id => p},q)

  -> solve_gram()
    @jacobi = LinearConstraints.new()
    @n.times -> (i)
      @n.times -> (j)
        if j <= i
          next
        @n.times -> (k)
          if k <= j
            next
          @n.times -> (l)
            if l <= k
              next
            row = {}
            contraction(row,i,j,k,l)
            contraction(row,j,k,i,l)
            contraction(row,k,i,j,l)
            @jacobi.eliminate(row,[i,j,k,l])
    if @jacobi.pivots.size != 6 || @jacobi.pivots[9] != nil
      return false
    cols = []
    3.times -> (i)
      col = {}
      3.times -> (j)
        key = i <= j ? 3*i+j : 3*j+i
        q = @jacobi.pivots[key][0][9]
        if q != nil
          col[j] = q_neg(q)
      cols.push(col)
    @target = RationalBasis.new(cols).solve()
    @target != nil

  -> discover()
    if @action.size != 3 || @action[0].size != 4
      return nil
    @diag = nil
    @action.each_with_index -> (a,h)
      if a.any?(-> (col) col.size > 1)
        return nil
      if a[0][0] != nil && a[1][1] != nil && a[2][2] != nil && a[3][3] != nil
        @diag = h
        @values = [a[0][0],a[1][1],a[2][2],a[3][3]]
    if @diag == nil || !metrics()
      return nil
    @values.each -> (x)
      @values.each -> (y)
        @values.each -> (z)
          if q_zero?(q_add(q_add(x,y),z))
            return nil
    @single = invariant(4,:symmetric)
    @paired = invariant(@n,:symmetric)
    if @single.pivots.size != 16 || @paired.pivots.size != 63
      return nil
    (@n*@n).times -> (i)
      if @paired.pivots[i] == nil
        @anchor = i
    @scale = @odd.rows[@anchor / @n][@anchor%@n]
    if @scale == nil || @anchor / @n < 4 || @anchor%@n >= 4
      return nil
    @sys = invariant(@n,:alternating)
    @forms = @sys.kernel(@n*@n)
    if @forms.size != 3 || !solve_gram()
      return nil
    @free = []
    (@n*@n).times -> (i)
      if @sys.pivots[i] == nil
        @free.push(i)
    self

  -> entry(id,n)
    (id / n+1).to_s+" "+(id%n+1).to_s

  -> weights()
    h = @name
    vs = @values.map(-> (q) lit(q))
    @lines.push("-> [h].weight (i : ℕ) : [@field] :=")
    3.times -> (i)
      @lines.push("    if i = "+(i+1).to_s+" ∨ i = "+(i+5).to_s+" then "+vs[i]+" else")
    @lines.push("    "+vs[3])
    @lines.push("+ [h].weights (i : ℕ) : "+vs.map(-> (v) "[h].weight i = "+v).join(" ∨ "))
    @lines.push("  unfold [h].weight")
    @lines.push("  by_cases a : i = 1 ∨ i = 5")
    @lines.push("  · simp \[a]")
    @lines.push("  by_cases b : i = 2 ∨ i = 6")
    @lines.push("  · simp \[a,b]")
    @lines.push("  by_cases c : i = 3 ∨ i = 7 <;> simp \[a,b,c]")
    @lines.push("+ [h].odd (i j k : ℕ) : [h].weight i + [h].weight j + [h].weight k ≠ 0")
    ["i","j","k"].each -> (v) @lines.push("  have h[v] := [h].weights [v]")
    @lines.push("  obtain i1 | i2 | i3 | i4 := hi <;> obtain j1 | j2 | j3 | j4 := hj <;> obtain k1 | k2 | k3 | k4 := hk <;> intro bad <;> linarith")
    diag = @diag+1
    ["rate","slot"].each -> (op)
      ty = op == "slot" ? "ℕ" : @field
      base = op == "slot" ? "i" : "[h].weight i"
      @lines.push("-> [h].[op] (p i : ℕ) : [ty] :=")
      @lines.push("    if p = [diag] then [base] else")
      @action.each_with_index -> (a,k)
        if k == @diag
          next
        @n.times -> (i)
          a[i%4].each -> (j,q)
            arg = op == "slot" ? (i-i%4+j+1).to_s : lit(q)
            @lines.push("    if p = "+(k+1).to_s+" ∧ i = "+(i+1).to_s+" then [arg] else")
      @lines.push("    0")
    # Check both copies against the action derived from the input.
    @action.each_with_index -> (a,k)
      p = k+1
      @n.times -> (j)
        i = j+1
        offset = j-j%4
        lhs = "[@st].derive ([@st].basis [p]) ([@st].basis "+(i-offset).to_s+")"
        rhs = "[h].rate [p] [i]*[@st].basis ([h].slot [p] [i])"
        args = []
        4.times -> (l)
          args.push("z "+(l+1).to_s+"*([lhs] "+(l+1).to_s+" - [rhs] "+(offset+l+1).to_s+")")
        @lines.push("+ [h].action[p]_[i] (z : ℕ → [@field]) : "+sum_tree(args)+" = 0")
        @lines.push("  simp only \[[@st].derive, [@st].basis, [h].rate, [h].slot, [h].weight] <;> ring")

  -> restriction(sys,label,n,free,forms)
    h = @name
    sign = label == "fixedForms" ? "-" : ""
    @lines.push("+ [h].[label] (f : ℕ → ℕ → [@field])")
    @lines.push("    (flip : ∀ i j, f i j = [sign]f j i)")
    @lines.push("    (stable : ∀ p i j, [h].rate p i*f ([h].slot p i) j + [h].rate p j*f i ([h].slot p j) = 0) :")
    ids = sys.pivots.keys.sort
    args = free.map(-> (id) "(f "+entry(id,n)+")")
    facts = []
    ids.each -> (id)
      row = {}
      forms.each_with_index -> (v,j)
        if v[id] != nil
          row[j] = v[id]
      facts.push("f "+entry(id,n)+" = "+linear(row,args))
    @lines.push("    "+facts.join(" ∧\n    "))
    names = []
    sys.samples.each_with_index -> (step,i)
      args = (step[1]+1).to_s+" "+(step[2]+1).to_s
      if step[0] == -1
        @lines.push("  have r[i] := flip "+args)
      else
        @lines.push("  have r[i] := stable "+(step[0]+1).to_s+" "+args)
        @lines.push("  simp only \[[h].rate, [h].slot, [h].weight] at r[i]")
      names.push("r[i]")
    results = []
    ids.each_with_index -> (id,i)
      @lines.push("  have f[i] : "+facts[i]+" := by linear_combination "+linear(sys.pivots[id][1],names))
      results.push("f[i]")
    @lines.push("  exact ⟨"+results.join(", ")+"⟩")

  -> coordinate(a,id)
    "K (br (U "+(id / @n+1).to_s+") (U "+(id%@n+1).to_s+")) [a]"

  -> gram_entry(i,j)
    a = @free[i]
    b = @free[j]
    "(r*"+coordinate("A",a)+"*"+coordinate("A",b)+" + s*"+coordinate("B",a)+"*"+coordinate("B",b)+")"

  -> metric_terms(basis,letter)
    terms = []
    basis.inverse.each_with_index -> (row,i)
      row.each -> (j,q)
        a = i+1
        b = j+1
        if letter == "X"
          terms.push(lit(q)+"*(K x (X [a]) + P [a] x)*(K y (X [b]) + P [b] y)")
        else
          terms.push(lit(q)+"*K x ([letter] [a])*K y ([letter] [b])")
    terms

  -> symmetric_rules(sys,label)
    h = @name
    @lines.push("  have kr : ∀ a b x y z, K z (mix a b x y) = a*K z x + b*K z y := by")
    @lines.push("    intro a b x y z")
    @lines.push("    rw \[sym z (mix a b x y), lin, sym x z, sym y z]")
    @lines.push("  have stable : ∀ p i j, [h].rate p i*K (U ([h].slot p i)) (U j) + [h].rate p j*K (U i) (U ([h].slot p j)) = 0 := by")
    @lines.push("    intro p i j")
    @lines.push("    have step := inv (H p) (U i) (U j)")
    @lines.push("    simp only \[act, lin, kr] at step")
    @lines.push("    linear_combination step")
    @lines.push("  have exchange : ∀ i j, K (U i) (U j) = K (U j) (U i) := by")
    @lines.push("    intro i j")
    @lines.push("    exact sym (U i) (U j)")
    names = sys.pivots.keys.sort.map(-> (id) "k"+id.to_s)
    @lines.push("  obtain ⟨"+names.join(",")+"⟩ := [h].[label] (fun i j => K (U i) (U j)) exchange stable")
    names

  # Start with just the input copy. Its metric vanishes, but by
  # simplicity its first vector pairs with something in the ambient
  # algebra. No partner, torus decomposition or extra slots are given.
  -> partner()
    h = @name
    @lines.push("+ [h].requiresPartner (br : α → α → α) (mix : [@field] → [@field] → α → α → α) (K : α → α → [@field])")
    @lines.push("    (H U : ℕ → α) (y z : α)")
    @lines.push("    (sym : ∀ x y, K x y = K y x)")
    @lines.push("    (lin : ∀ a b x y z, K (mix a b x y) z = a*K x z + b*K y z)")
    @lines.push("    (inv : ∀ h x y, K (br h x) y + K x (br h y) = 0)")
    @lines.push("    (act : ∀ p i, br (H p) (U i) = mix ([h].rate p i) 0 (U ([h].slot p i)) (U i))")
    @lines.push("    (simple : ∀ P : α → Prop, (∀ a b u v, P u → P v → P (mix a b u v)) →")
    @lines.push("      (∀ a u, P u → P (br a u)) → P (U 1) → ∀ v, P v)")
    vals = []
    4.times -> (i) vals.push("K (U 1) (U "+(i+1).to_s+") = 0")
    @lines.push("    (live : K y z ≠ 0) : "+vals.join(" ∧ ")+" ∧ (∃ w, K (U 1) w ≠ 0)")
    symmetric_rules(@single,"isotropic")
    @lines.push("  have skew : ∀ a u w, K (br a u) w = -K u (br a w) := by")
    @lines.push("    intro a u w")
    @lines.push("    linear_combination inv a u w")
    @lines.push("  exact ⟨k0,k1,k2,k3,lie.separate.[@kind] br K mix (U 1) y z simple lin skew live⟩")

  -> assumptions(law,args)
    h = @name
    v = law == "dimensionBound" ? "X" : "U"
    @lines.push("+ [h].[law] (br : α → α → α) (mix : [@field] → [@field] → α → α → α) (K : α → α → [@field])")
    @lines.push("    (H [v] : ℕ → α) "+args)
    @lines.push("    (bl : ∀ a b x y z, br (mix a b x y) z = mix a b (br x z) (br y z))")
    @lines.push("    (brt : ∀ z a b x y, br z (mix a b x y) = mix a b (br z x) (br z y))")
    @lines.push("    (jac : ∀ a x y, br a (br x y) = mix 1 1 (br (br a x) y) (br x (br a y)))")
    @lines.push("    (sym : ∀ x y, K x y = K y x)")
    @lines.push("    (lin : ∀ a b x y z, K (mix a b x y) z = a*K x z + b*K y z)")
    @lines.push("    (flip : ∀ x y z, K (br x y) z = -K (br y x) z)")
    @lines.push("    (inv : ∀ h x y, K (br h x) y + K x (br h y) = 0)")
    act = v == "U" ? "act" : "actX"
    @lines.push("    ([act] : ∀ p i, br (H p) ([v] i) = mix ([h].rate p i) 0 ([v] ([h].slot p i)) ([v] i))")
    if v == "U"
      @lines.push("    (pair : K (U "+(@anchor / @n+1).to_s+") (U "+(@anchor%@n+1).to_s+") = "+lit(@scale)+")")

  -> metric_laws()
    @lines.push("  have cyc := metric.cycle.[@kind] br K sym flip inv")
    @lines.push("  have tri := metric.triple.[@kind] br mix K lin inv jac")
    @lines.push("  have bianchi := metric.bianchi.[@kind] br K sym flip cyc tri")

  -> exclude()
    h = @name
    diag = @diag+1
    assumptions("smallImpossible","(A B : α) (r s : [@field])")
    @lines.push("    (fixedA : ∀ p x, K x (br (H p) A) = 0) (fixedB : ∀ p x, K x (br (H p) B) = 0)")
    terms = metric_terms(@even,"H")+metric_terms(@odd,"U")+["r*K x A*K y A","s*K x B*K y B"]
    @lines.push("    (frame : ∀ x y, K x y = "+sum_tree(terms)+") : False")
    metric_laws()
    @lines.push("  have shift : ∀ p i j z, [h].rate p i*K (br (U ([h].slot p i)) (U j)) z + [h].rate p j*K (br (U i) (U ([h].slot p j))) z + K (br (U i) (U j)) (br (H p) z) = 0 := by")
    @lines.push("    intro p i j z")
    @lines.push("    have step := tri (H p) (U i) (U j) z")
    @lines.push("    simp only \[act, bl, brt, lin] at step")
    @lines.push("    linear_combination step")
    @lines.push("  have parity : ∀ i j k, K (br (U i) (U j)) (U k) = 0 := by")
    @lines.push("    intro i j k")
    @lines.push("    have step := shift [diag] i j (U k)")
    @lines.push("    rw \[sym (br (U i) (U j)) (br (H [diag]) (U k)), act, lin] at step")
    @lines.push("    simp only \[[h].slot, [h].rate, sym (U k) (br (U i) (U j))] at step")
    @lines.push("    have reduce : ∀ a b c t : [@field], (a+b+c ≠ 0) → (a*t+b*t+(c*t+0*t)=0) → t = 0 := by")
    @lines.push("      intro a b c t good equality")
    @lines.push("      linear_combination (1/(a+b+c))*equality - t*(mul_inv_cancel.[@kind] (a+b+c) good)")
    @lines.push("    apply reduce ([h].weight i) ([h].weight j) ([h].weight k) (K (br (U i) (U j)) (U k)) ([h].odd i j k)")
    @lines.push("    simp only \[[h].weight] <;> exact step")
    metric = symmetric_rules(@paired,"pairedForms")
    @lines.push("  have moment : ∀ i j p, K (br (U i) (U j)) (H p) = [h].rate p i*K (U ([h].slot p i)) (U j) := by")
    @lines.push("    intro i j p")
    @lines.push("    rw \[cyc, act, lin]")
    @lines.push("    ring")
    rules = []
    ["A","B"].each -> (a)
      names = @sys.pivots.keys.sort.map(-> (id) "p[a][id]")
      rules = rules+names
      @lines.push("  have stable[a] : ∀ p i j, [h].rate p i*K (br (U ([h].slot p i)) (U j)) [a] + [h].rate p j*K (br (U i) (U ([h].slot p j))) [a] = 0 := by")
      @lines.push("    intro p i j")
      @lines.push("    have step := shift p i j [a]")
      @lines.push("    rw \[fixed[a], add_zero.[@kind]] at step")
      @lines.push("    exact step")
      @lines.push("  have skew[a] : ∀ i j, K (br (U i) (U j)) [a] = -K (br (U j) (U i)) [a] := by")
      @lines.push("    intro i j")
      @lines.push("    exact flip (U i) (U j) [a]")
      @lines.push("  obtain ⟨"+names.join(",")+"⟩ := [h].fixedForms (fun i j => K (br (U i) (U j)) [a]) skew[a] stable[a]")
    @lines.push("  have expand : ∀ i j k l, K (br (U i) (U j)) (br (U k) (U l)) = "+sum_tree(terms).replace("K x ","K (br (U i) (U j)) ").replace("K y ","K (br (U k) (U l)) ")+" := by")
    @lines.push("    intro i j k l")
    @lines.push("    exact frame (br (U i) (U j)) (br (U k) (U l))")
    names = []
    @jacobi.samples.each_with_index -> (v,i)
      @lines.push("  have eq[i] := bianchi "+v.map(-> (j) "(U "+(j+1).to_s+")").join(" "))
      @lines.push("  simp only \[expand, parity, moment, "+rules.join(", ")+"] at eq[i]")
      @lines.push("  simp only \[[h].rate, [h].slot, [h].weight, "+metric.join(", ")+", pair] at eq[i]")
      names.push("eq[i]")
    pivots = []
    @jacobi.pivots.each -> (id,pair)
      i = id / 3
      j = id%3
      goal = gram_entry(i,j)+" = "+lit(@target.rows[i][j] || Q_ZERO)
      @lines.push("  have g[id] : [goal] := by linear_combination "+linear(pair[1],names))
      pivots.push("g[id]")
    a = gram_entry(0,0)
    b = gram_entry(0,1)
    c = gram_entry(0,2)
    d = gram_entry(1,1)
    e = gram_entry(1,2)
    f = gram_entry(2,2)
    @lines.push("  have det : [a]*([d]*[f]-[e]*[e]) - [b]*([b]*[f]-[e]*[c]) + [c]*([b]*[e]-[d]*[c]) = 0 := by ring")
    @lines.push("  rw \["+pivots.join(", ")+"] at det")
    @lines.push("  norm_num at det")

  # Keep the entire orthogonal complement arbitrary. Only under the
  # contrary dimension bound can it be padded to two slots. Perfectness
  # and skewness then force it to commute with the marked subalgebra.
  -> dimension()
    h = @name
    a = @anchor / @n+1
    b = @anchor%@n+1
    c = lit(@scale)
    assumptions("dimensionBound","(P : ℕ → α → [@field]) (dual : (α → [@field]) → α) (W : ℕ → α) (w : ℕ → [@field]) (n d : ℕ)")
    @lines.push("    (ext : ∀ x y, (∀ z, K x z = K y z) → x = y)")
    @lines.push("    (rep : ∀ f : α → [@field], (∀ r s x y, f (mix r s x y) = r*f x + s*f y) → ∀ z, K (dual f) z = f z)")
    @lines.push("    (pl : ∀ i r s x y, P i (mix r s x y) = r*P i x + s*P i y)")
    @lines.push("    (eqv : ∀ p i z, [h].rate p i*P ([h].slot p i) z + P i (br (H p) z) = 0)")
    @lines.push("    (hi : ∀ z, K (X [a]) z = 0) (lo : ∀ z, P [b] z = 0) (cross : P [a] (X [b]) = [c])")
    @lines.push("    (size : n = 11 + d)")
    @lines.push("    (perfect : ∀ z, (∀ p q, K (br (H p) (H q)) z = 0) → ∀ p, K (H p) z = 0)")
    @lines.push("    (oh : ∀ i p q, K (W i) (br (H p) (H q)) = 0)")
    @lines.push("    (ortho : ∀ i j, K (X j) (W i) + P j (W i) = 0)")
    raw = metric_terms(@even,"H")+metric_terms(@odd,"X")
    @lines.push("    (coords : ∀ x y, K x y = "+sum_tree(raw)+" + ∑ i < d, w i*(K x (W i)*K y (W i))) : 14 ≤ n")
    @lines.push("  obtain ⟨U,eval,act,pair⟩ := metric.lift.[@kind] br mix K [h].rate [h].slot H X P dual [a] [b] [c] sym lin inv ext rep actX pl eqv hi lo cross")
    @lines.push("  have ou : ∀ i j, K (U j) (W i) = 0 := by")
    @lines.push("    intro i j")
    @lines.push("    rw \[eval, ortho]")
    @lines.push("  have back : ∀ z i, K z (U i) = K z (X i) + P i z := by")
    @lines.push("    intro z i")
    @lines.push("    rw \[sym, eval, sym (X i) z]")
    base = metric_terms(@even,"H")+metric_terms(@odd,"U")
    @lines.push("  have frame : ∀ x y, K x y = "+sum_tree(base)+" + ∑ i < d, w i*(K x (W i)*K y (W i)) := by")
    @lines.push("    intro x y")
    @lines.push("    simp only \[back] <;> exact coords x y")
    @lines.push("  by_contra bad")
    @lines.push("  obtain ⟨r,s,short⟩ := metric.two.[@kind] d w (by omega)")
    metric_laws()
    @lines.push("  have first : ∀ i p j, K (br (H p) (W i)) (H j) = 0 := by")
    @lines.push("    intro i p j")
    @lines.push("    have eq := inv (H p) (W i) (H j)")
    @lines.push("    rw \[oh, add_zero.[@kind]] at eq")
    @lines.push("    exact eq")
    @lines.push("  have second : ∀ i p j, K (br (H p) (W i)) (U j) = 0 := by")
    @lines.push("    intro i p j")
    @lines.push("    have eq := inv (H p) (W i) (U j)")
    @lines.push("    rw \[sym (W i) (br (H p) (U j)), act, lin, ou, ou] at eq")
    @lines.push("    linear_combination eq")
    @lines.push("  have plane : ∀ i p x, K (br (H p) (W i)) x = r*K (br (H p) (W i)) (W 0)*K x (W 0) + s*K (br (H p) (W i)) (W 1)*K x (W 1) := by")
    @lines.push("    intro i p x")
    @lines.push("    rw \[frame (br (H p) (W i)) x, short]")
    @lines.push("    simp only \[first, second] <;> ring")
    @lines.push("  obtain ⟨fa,fb⟩ := metric.fixed.[@kind] br K H W r s sym flip inv cyc bianchi perfect plane")
    @lines.push("  apply [h].smallImpossible br mix K H U (W 0) (W 1) r s bl brt jac sym lin flip inv act pair fa fb")
    @lines.push("  intro x y")
    @lines.push("  rw \[frame x y, short]")
    @lines.push("  ring")

  -> emit()
    @lines.push("-- [@name] metric normal form, two residual directions, invariant alternating forms 3, forced Gram rank 3")
    weights()
    restriction(@single,"isotropic",4,[],[])
    partner()
    restriction(@paired,"pairedForms",@n,[@anchor],@paired.kernel(@n*@n))
    restriction(@sys,"fixedForms",@n,@free,@forms)
    exclude()
    dimension()
    scales = string_scales()
    if scales == nil
      return false
    simple_bound(scales)
    true

  # The split chain can occur in different rational coordinates. Read
  # the rates on the three edges and transport a normalized string.
  # Other presentations keep the general metric certificate.
  -> string_scales()
    if @diag != 2 || @anchor != 56 || @scale != Q_NEG_ONE || @values != [Q_NEG_ONE,[-1,3],[1,3],Q_ONE]
      return nil
    if !@action[0][0].empty?() || !@action[1][3].empty?()
      return nil
    rates = [[1,3],[2,3],Q_ONE]
    scale = [nil,nil,nil,Q_ONE]
    3.times -> (j)
      i = 2-j
      u = @action[0][i+1][i]
      v = @action[1][i][i+1]
      if u == nil || v == nil || q_zero?(u) || q_mul(u,v) != q_mul(rates[i],[3-i,1])
        return nil
      scale[i] = q_div(q_mul(scale[i+1],rates[i]),u)
    scale

  -> string_action(scales)
    h = @name
    names = ["y1","y2","y3","v"]
    @lines.push("  obtain ⟨y1,y2,y3,fv,fz,fy,fx,hv,hz,hy,hx,ez,ey,ex⟩ := sl2.second.[@kind] mix o c br L (H 1) (H 2) (H 3) T v top weight bot")
    terms = []
    4.times -> (j)
      i = 5+j
      terms.push("if i = [i] then mix "+lit(scales[j])+" 0 "+names[j]+" o else ")
    @lines.push("  set U := fun i : ℕ => "+terms.join("")+"X i with hu")
    @lines.push("  have pair : K (U 8) (U 1) = (-1) := by")
    @lines.push("    simp only \[hu,lin,hit] <;> ring")
    @lines.push("  have upad : ∀ i, i < 1 ∨ 8 < i → U i = o := by")
    @lines.push("    intro i big")
    4.times -> (j)
      i = j+5
      @lines.push("    have n[i] : i ≠ [i] := by omega")
    @lines.push("    simp only \[hu,n5,n6,n7,n8] <;> exact xpad i (by omega)")
    @lines.push("  have act : ∀ p i, br (H p) (U i) = mix ([h].rate p i) 0 (U ([h].slot p i)) (U i) := by")
    @lines.push("    intro p i")
    @lines.push("    apply V.sep")
    @lines.push("    intro j")
    table = "[h].rate,[h].slot,[h].weight"
    negatives = []
    8.times -> (j)
      i = j+1
      negatives.push("n[i]")
      @lines.push("    by_cases n[i] : i = [i]")
      @lines.push("    · rw \[n[i]]")
      if i <= 4
        @lines.push("      by_cases a : p = 1")
        @lines.push("      · simp only \[a,hu,actX,[table],V.lin] <;> ring")
        @lines.push("      by_cases b : p = 2")
        @lines.push("      · simp only \[b,hu,actX,[table],V.lin] <;> ring")
        @lines.push("      by_cases d : p = 3 <;> simp only \[hu,actX,[table],a,b,d,V.lin] <;> ring")
      else
        rules = "hu,[table],L.brt,L.right,V.lin,V.zero"
        @lines.push("      by_cases a : p = 1")
        @lines.push("      · simp only \[a,[rules],fv,fz,fy,fx] <;> ring")
        @lines.push("      by_cases b : p = 2")
        @lines.push("      · simp only \[b,[rules],top,ez,ey,ex] <;> ring")
        @lines.push("      by_cases d : p = 3")
        @lines.push("      · simp only \[d,[rules],hv,hz,hy,hx] <;> ring")
        @lines.push("      simp only \[pad p a b d,L.left,a,b,d,[table],V.lin,V.zero] <;> ring")
    @lines.push("    have out : U i = o := upad i (by omega)")
    @lines.push("    by_cases d : p = 3")
    @lines.push("    · simp only \[d,[table],out,L.right,V.lin,V.zero] <;> ring")
    @lines.push("    simp only \[d,"+negatives.join(",")+",[table],out,L.right,V.lin,V.zero] <;> ring")

  -> simple_bound(scales)
    h = @name
    # Check the three relations of the marked triple against the
    # stabilizer brackets computed from this particular polynomial.
    [[2,1,3,Q_ONE],[3,2,2,[2,3]],[3,1,1,[-2,3]]].each -> (rel)
      i = rel[0]
      j = rel[1]
      k = rel[2]
      coeff = lit(rel[3])
      entries = []
      3.times -> (a)
        b = a+1
        entries.push("z [b]*([@st].commute ([@st].basis [i]) ([@st].basis [j]) [b] - [coeff]*[@st].basis [k] [b])")
      @lines.push("+ [h].triple[i][j] (z : ℕ → [@field]) : "+sum_tree(entries)+" = 0")
      @lines.push("  simp only \[[@st].commute,[@st].basis] <;> ring")
    @lines.push("+ [h].simpleBound (mix : [@field] → [@field] → α → α → α) (o : α) (c : ℕ → α → [@field]) (br : α → α → α)")
    @lines.push("    (L : sl2.Lie.[@kind] mix o c br) (n : ℕ) (D : sl2.Dimension.[@kind] mix o n)")
    @lines.push("    (H X : ℕ → α) (T : sl2.Triple.[@kind] mix o br (H 1) (H 2) (H 3))")
    @lines.push("    (pad : ∀ p, p ≠ 1 → p ≠ 2 → p ≠ 3 → H p = o)")
    @lines.push("    (xpad : ∀ i, i < 1 ∨ 4 < i → X i = o) (live : X 1 ≠ o)")
    @lines.push("    (actX : ∀ p i, br (H p) (X i) = mix ([h].rate p i) 0 (X ([h].slot p i)) (X i)) : 14 ≤ n")
    @lines.push("  have V := L.space")
    @lines.push("  have bottom : br (H 1) (X 1) = o := by")
    @lines.push("    apply V.sep")
    @lines.push("    intro i")
    @lines.push("    simp only \[actX,[h].rate,V.lin,V.zero] <;> ring")
    @lines.push("  have wt : br (H 3) (X 1) = mix (-1) 0 (X 1) o := by")
    @lines.push("    apply V.sep")
    @lines.push("    intro i")
    @lines.push("    simp only \[actX,[h].rate,[h].slot,[h].weight,V.lin] <;> ring")
    @lines.push("  obtain ⟨K,v,basis,co,sym,lin,inv,ko,norm,rebuild,top,weight,bot,hit⟩ := sl2.partner.[@kind] mix o c br L (H 1) (H 2) (H 3) T n D (X 1) live bottom wt")
    string_action(scales)
    @lines.push("  have diag : ∀ i, br (H 3) (U i) = mix ([h].weight i) 0 (U i) (U i) := by")
    @lines.push("    intro i")
    @lines.push("    simp only \[act,[h].slot,[h].rate,[h].weight]")
    @lines.push("  have disjoint : ∀ i, [h].weight i ≠ 0 ∧ [h].weight i - 2/3 ≠ 0 ∧ [h].weight i + 2/3 ≠ 0 := by")
    @lines.push("    intro i")
    @lines.push("    obtain a | a | a | a := [h].weights i <;> rw \[a] <;> norm_num")
    @lines.push("  obtain ⟨h11,h12,h13,h22,h23,hu1,hu2,hu3,perfect⟩ := sl2.blocks.[@kind] mix o c br L H U T pad K sym lin inv ko norm [h].weight diag disjoint")
    @lines.push("  have h21 : K (H 2) (H 1) = 10/3 := by rw \[sym,h12]")
    @lines.push("  have h31 : K (H 3) (H 1) = 0 := by rw \[sym,h13]")
    @lines.push("  have h32 : K (H 3) (H 2) = 0 := by rw \[sym,h23]")
    symmetric_rules(@paired,"pairedForms")
    inverse_frame()
    @lines.push("  have flip : ∀ x y z, K (br x y) z = -K (br y x) z := by")
    @lines.push("    intro x y z")
    @lines.push("    rw \[L.skew,lin]")
    @lines.push("    ring")
    @lines.push("  apply [h].smallImpossible br mix K H U A B r s L.bl L.brt L.jac sym lin flip inv act pair fa fb")
    @lines.push("  intro x y")
    @lines.push("  rw \[frame x y]")
    swaps = []
    8.times -> (i) swaps.push("sym (U "+(i+1).to_s+") y")
    3.times -> (i) swaps.push("sym (H "+(i+1).to_s+") y")
    @lines.push("  simp only \[sendDef,projDef,lin,ko,"+swaps.join(",")+"] <;> ring")

  # Build an inverse on H and the paired block. The orthogonal rank
  # lemma derives the shape of the remaining coordinates from n < 14.
  -> inverse_frame()
    h = @name
    axes = []
    blocks = []
    moves = []
    11.times -> (i)
      j = i+1
      axis = i < 3 ? "(H [j])" : "(U "+(j-3).to_s+")"
      axes.push(axis)
      blocks.push("t [j]*K z [axis]")
      moves.push("move[j]")
    send = "o"
    [@even,@odd].each_with_index -> (basis,part)
      start = part == 0 ? 1 : 4
      basis.inverse.each_with_index -> (row,i)
        row.each -> (j,q)
          z = axes[start-1+j]
          send = "(mix ("+lit(q)+"*x "+(start+i).to_s+") 1 [z] [send])"
    @lines.push("  set send := fun x : ℕ → [@field] => [send] with sendDef")
    @lines.push("  set test := fun (t : ℕ → [@field]) z => "+sum_tree(blocks)+" with testDef")
    @lines.push("  set proj := fun z (i : ℕ) => if i ≤ 3 then K z (H i) else K z (U (i-3)) with projDef")
    @lines.push("  set S := fun z => (∀ i, K z (H i) = 0) ∧ (∀ i, K z (U i) = 0) with defS")
    axes.each_with_index -> (axis,i)
      j = i+1
      @lines.push("  have move[j] : ∀ x, K (send x) [axis] = x [j] := by")
      @lines.push("    intro x")
      if i < 3
        @lines.push("    have cross : ∀ a, K (U a) [axis] = 0 := by intro a; rw \[sym,hu[j]]")
        @lines.push("    simp only \[sendDef,lin,ko,cross,h11,h12,h13,h21,h22,h23,h31,h32,norm] <;> ring")
      else
        col = []
        8.times -> (k)
          id = k*8+i-3
          if id != @anchor
            col.push("k[id]")
        @lines.push("    simp only \[sendDef,lin,ko,hu1,hu2,hu3,"+col.join(",")+",pair] <;> ring")
    @lines.push("  have read : ∀ t a b x y, test t (mix a b x y) = a*test t x + b*test t y := by")
    @lines.push("    intro t a b x y")
    @lines.push("    simp only \[testDef,lin] <;> ring")
    @lines.push("  have recover : ∀ t x, test t (send x) = ∑ i < 11, t (i+1)*x (i+1) := by")
    @lines.push("    intro t x")
    @lines.push("    have count : 11 = 0"+Array.new(11,"+1").join("")+" := by norm_num")
    @lines.push("    rw \[count, "+Array.new(11,"sum_below_succ").join(", ")+", sum_below_zero]")
    @lines.push("    simp only \[testDef,"+moves.join(",")+"] <;> norm_num <;> ring")
    @lines.push("  have so : S o := by rw \[defS]; exact ⟨fun i => ko (H i),fun i => ko (U i)⟩")
    @lines.push("  have add : ∀ a b x y, S x → S y → S (mix a b x y) := by")
    @lines.push("    intro a b x y sx sy")
    @lines.push("    rw \[defS] at sx sy ⊢")
    @lines.push("    obtain ⟨xh,xu⟩ := sx")
    @lines.push("    obtain ⟨yh,yu⟩ := sy")
    @lines.push("    constructor <;> intro i <;> simp only \[lin,xh,xu,yh,yu] <;> ring")
    @lines.push("  have kill : ∀ z, S z → ∀ t, test t z = 0 := by")
    @lines.push("    intro z sz t")
    @lines.push("    rw \[defS] at sz")
    @lines.push("    obtain ⟨zh,zu⟩ := sz")
    @lines.push("    simp only \[testDef,zh,zu] <;> ring")
    @lines.push("  have orth : ∀ z, S z → ∀ t, K (send t) z = 0 := by")
    @lines.push("    intro z sz t")
    @lines.push("    rw \[defS] at sz")
    @lines.push("    obtain ⟨zh,zu⟩ := sz")
    @lines.push("    have hz0 : ∀ i, K (H i) z = 0 := by intro i; rw \[sym,zh]")
    @lines.push("    have uz0 : ∀ i, K (U i) z = 0 := by intro i; rw \[sym,zu]")
    @lines.push("    simp only \[sendDef,lin,hz0,uz0,ko] <;> ring")
    @lines.push("  have res : ∀ z, S (mix 1 (-1) z (send (proj z))) := by")
    @lines.push("    intro z")
    @lines.push("    rw \[defS]")
    @lines.push("    constructor")
    [3,8].each -> (n)
      @lines.push("    · intro i")
      n.times -> (i)
        j = i+1
        k = n == 3 ? j : j+3
        @lines.push("      by_cases d[j] : i = [j]")
        @lines.push("      · rw \[d[j],lin,move[k]]; simp only \[projDef] <;> ring")
      if n == 3
        @lines.push("      rw \[pad i d1 d2 d3,sym,ko]")
      else
        @lines.push("      rw \[upad i (by omega),sym,ko]")
    @lines.push("  by_contra bad")
    @lines.push("  obtain ⟨A,B,r,s,sa,sb,frame⟩ := ortho.complete.[@kind] mix o K sym lin ko n 11 basis co rebuild send test read recover S so add kill orth proj res (by omega)")
    @lines.push("  have plane : ∀ y, (∀ j, K y (H j) = 0) → (∀ j, K y (U j) = 0) → ∀ x, K y x = r*K y A*K x A + s*K y B*K x B := by")
    @lines.push("    intro y yh yu x")
    @lines.push("    rw \[frame y x]")
    @lines.push("    simp only \[sendDef,projDef,lin,yh,yu,ko] <;> ring")
    @lines.push("  rw \[defS] at sa sb")
    @lines.push("  obtain ⟨fa,fb⟩ := sl2.fixed.[@kind] mix o c br L H U T pad K sym lin inv ko perfect [h].rate [h].slot act A B r s sa sb plane")
