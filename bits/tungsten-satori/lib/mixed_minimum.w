# Lower bounds for a bracket with active auxiliary and module outputs.
# Fix any two input coordinates and any module output coordinate. The
# resulting bilinear map F on the copy space intertwines the auxiliary
# action by Jacobi. This works separately for every coordinate, without
# choosing a basis of projections or bounding their coefficients.
+ MixedMinimum
  -> new(@h,@field,@lines)
    @matrix = [["a","b"],["c","(-a)"]]

  -> label(i,j,k)
    (i+1).to_s+(j+1).to_s+(k+1).to_s

  # D = A - B - C applies R to the output minus R on either input.
  -> defect(prefix,i,j,k,matrix)
    terms = []
    2.times -> (l)
      terms.push(matrix[k][l]+"*"+prefix+label(i,j,l))
      terms.push("(-"+matrix[l][i]+")*"+prefix+label(l,j,k))
      terms.push("(-"+matrix[l][j]+")*"+prefix+label(i,l,k))
    "("+terms.join(" + ")+")"

  # A,B,C commute and each squares to s I, s = a²+bc. Thus
  # (s D - 2 ABC) D = 3 s² I. Apply this identity to the eight
  # supplied equivariance equations and check each row by ring.
  -> isolate(i,j,k)
    terms = ["(a*a+b*c)*"+defect("e",i,j,k,@matrix)]
    2.times -> (x)
      2.times -> (y)
        2.times -> (z)
          terms.push("(-2)*"+@matrix[x][i]+"*"+@matrix[y][j]+"*"+@matrix[k][z]+"*e"+label(x,y,z))
    "("+terms.join(" + ")+")"

  # K is an invariant pairing on the ambient algebra. Fix two input
  # directions, and let M be their matrix of pairings across copies.
  # For an auxiliary element acting by R, D = MR pairs this element
  # with the projected brackets, up to sign. The diagonal of D vanishes
  # by noScalar. Neither symmetry nor invertibility of M is required.
  -> detected_premises()
    @lines.push("    (active : u*b+v*d ≠ 0) (l : u*a+v*c = 0) (r : w*b+t*d = 0)")
    @lines.push("    (s11 : a*u+c*w+u*a+v*c = 0) (s12 : a*v+c*t+u*b+v*d = 0)")
    @lines.push("    (s21 : b*u+d*w+w*a+t*c = 0) (s22 : b*v+d*t+w*b+t*d = 0)")

  -> detected_action()
    h = @h
    @lines.push("+ [h].detected (a b c d u v w t : [@field])")
    detected_premises()
    @lines.push("    : d = -a ∧ a*a+b*c ≠ 0")
    @lines.push("  have tr : d+a = 0 := by")
    @lines.push("    apply [h].cancel (u*b+v*d) (d+a) active")
    @lines.push("    linear_combination b*s11+d*s12-c*r-b*l")
    @lines.push("  constructor")
    @lines.push("  · linear_combination tr")
    @lines.push("  · intro nilpotent")
    @lines.push("    have det : a*d-b*c = 0 := by linear_combination a*tr-nilpotent")
    @lines.push("    have low : w*a+t*c = 0 := by")
    @lines.push("      apply [h].cancel (u*b+v*d) (w*a+t*c) active")
    @lines.push("      linear_combination (u*a+v*c)*r-(u*t-v*w)*det")
    @lines.push("    have off : b = 0 := by")
    @lines.push("      apply [h].cancel (u*b+v*d) b active")
    @lines.push("      linear_combination b*s21+d*s22-2*d*r-b*low")
    @lines.push("    have sq : a*a = 0 := by linear_combination nilpotent-c*off")
    @lines.push("    have az : a = 0 := by nlinarith")
    @lines.push("    apply active")
    @lines.push("    linear_combination u*off+v*(tr-az)")

  # Let the projection of a test vector act on the two copies by
  # R = (a,b;c,d). Derive the nonzero entry of MR from simplicity
  # and the projected pairing, then specialize Jacobi at that test.
  -> simple_bound(entries,names,stabilizer)
    h = @h
    kind = @field == "ℚ" ? "rat" : "real"
    @lines.push("+ [h].noTwoSimple (br : α → α → α) (k : α → α → [@field])")
    @lines.push("    (mix : [@field] → [@field] → α → α → α) (x y : α) (tr : α → α → α → [@field])")
    @lines.push("    (proj : α → β) (a b c d : β → [@field]) (u v w t "+names.join(" ")+" : [@field])")
    @lines.push("    (simple : ∀ P : α → Prop, (∀ r s i j, P i → P j → P (mix r s i j)) →")
    @lines.push("      (∀ r i, P i → P (br r i)) → P x → ∀ j, P j)")
    @lines.push("    (lin : ∀ r s i j l, k (mix r s i j) l = r*k i l + s*k j l)")
    @lines.push("    (left : ∀ i j l, k (br i j) l = tr i j l - tr j i l)")
    @lines.push("    (right : ∀ i j l, k i (br j l) = tr i j l - tr i l j)")
    @lines.push("    (cycle : ∀ i j l, tr i j l = tr j l i) (block : k y y = [stabilizer].twoTrace)")
    @lines.push("    (pair : ∀ i, k x i = -(u*b (proj i)+v*d (proj i)))")
    @lines.push("    (l : ∀ i, u*a i+v*c i = 0) (r : ∀ i, w*b i+t*d i = 0)")
    @lines.push("    (s11 : ∀ i, a i*u+c i*w+u*a i+v*c i = 0) (s12 : ∀ i, a i*v+c i*t+u*b i+v*d i = 0)")
    @lines.push("    (s21 : ∀ i, b i*u+d i*w+w*a i+t*c i = 0) (s22 : ∀ i, b i*v+d i*t+w*b i+t*d i = 0)")
    args = []
    entries.each -> (p)
      row = defect("f",p[0],p[1],p[2],[["(a i)","(b i)"],["(c i)","(d i)"]])
      eq = "e"+label(p[0],p[1],p[2])
      @lines.push("    ([eq] : ∀ i, [row] = 0)")
      args.push("("+eq+" i)")
    @lines.push("    : "+names.map(-> (n) n+" = 0").join(" ∧ "))
    @lines.push("  have live : k y y ≠ 0 := by")
    @lines.push("    rw \[block]")
    @lines.push("    exact [stabilizer].traceNonzero")
    @lines.push("  have skew := lie.trace_skew.[kind] br k tr left right cycle")
    @lines.push("  obtain ⟨i, active⟩ := lie.detect.[kind] br k mix x y y proj (fun j => u*b j+v*d j) simple lin skew live pair")
    @lines.push("  exact [h].noTwo (a i) (b i) (c i) (d i) u v w t "+names.join(" ")+" active (l i) (r i) (s11 i) (s12 i) (s21 i) (s22 i) "+args.join(" "))

  -> metric_action()
    h = @h
    @lines.push("+ [h].noOne (u a : [@field]) (metric : u ≠ 0) (skew : u*a+a*u = 0) : a = 0")
    @lines.push("  apply [h].cancel u a metric")
    @lines.push("  linear_combination (1/2)*skew")
    @lines.push("+ [h].skew (a b c d u v w : [@field])")
    @lines.push("    (metric : u*w-v*v ≠ 0) (active : ¬ (a = 0 ∧ b = 0 ∧ c = 0 ∧ d = 0))")
    @lines.push("    (l : u*a+v*c = 0) (m : u*b+v*d+v*a+w*c = 0) (r : v*b+w*d = 0) :")
    @lines.push("    d = -a ∧ a*a+b*c ≠ 0")
    @lines.push("  have tr : (u*w-v*v)*(d+a) = 0 := by linear_combination w*l+u*r-v*m")
    @lines.push("  have trace := [h].cancel (u*w-v*v) (d+a) metric tr")
    @lines.push("  have split : d = -a := by linear_combination trace")
    @lines.push("  constructor")
    @lines.push("  · exact split")
    @lines.push("  · intro h")
    @lines.push("    have square : (u*b+v*d)^2 = 0 := by")
    @lines.push("      linear_combination (u*w-v*v)*(a*trace-h) - (u*a+v*c)*r + (u*b+v*d)*m")
    @lines.push("    have k : u*b+v*d = 0 := by nlinarith")
    @lines.push("    apply active")
    @lines.push("    constructor")
    @lines.push("    · apply [h].cancel (u*w-v*v) a metric")
    @lines.push("      linear_combination w*l-v*(m-k)")
    @lines.push("    · constructor")
    @lines.push("      · apply [h].cancel (u*w-v*v) b metric")
    @lines.push("        linear_combination w*k-v*r")
    @lines.push("      · constructor")
    @lines.push("        · apply [h].cancel (u*w-v*v) c metric")
    @lines.push("          linear_combination u*(m-k)-v*l")
    @lines.push("        · apply [h].cancel (u*w-v*v) d metric")
    @lines.push("          linear_combination u*r-v*k")

  -> emit(stabilizer = nil)
    simple = stabilizer != nil
    h = @h
    @lines.push("+ [h].cancel (x y : [@field]) (nz : x ≠ 0) (e : x*y = 0) : y = 0")
    @lines.push("  by_contra h")
    @lines.push("  nlinarith")
    if !simple
      metric_action()
    entries = []
    names = []
    2.times -> (i)
      2.times -> (j)
        2.times -> (k)
          entries.push([i,j,k])
          names.push("f"+label(i,j,k))
    if simple
      detected_action()
      @lines.push("+ [h].noTwo (a b c d u v w t "+names.join(" ")+" : [@field])")
      detected_premises()
    else
      @lines.push("+ [h].noTwo (a b c d u v w "+names.join(" ")+" : [@field])")
      @lines.push("    (metric : u*w-v*v ≠ 0) (active : ¬ (a = 0 ∧ b = 0 ∧ c = 0 ∧ d = 0))")
      @lines.push("    (l : u*a+v*c = 0) (m : u*b+v*d+v*a+w*c = 0) (r : v*b+w*d = 0)")
    matrix = [["a","b"],["c","d"]]
    entries.each -> (p)
      row = defect("f",p[0],p[1],p[2],matrix)
      @lines.push("    (e"+label(p[0],p[1],p[2])+" : "+row+" = 0)")
    @lines.push("    : "+names.map(-> (n) n+" = 0").join(" ∧ "))
    if simple
      @lines.push("  obtain ⟨tr, nz⟩ := [h].detected a b c d u v w t active l r s11 s12 s21 s22")
    else
      @lines.push("  obtain ⟨tr, nz⟩ := [h].skew a b c d u v w metric active l m r")
    @lines.push("  subst tr")
    entries.each_with_index -> (p,i)
      @lines.push("  have z[i] : "+names[i]+" = 0 := by")
      @lines.push("    apply [h].cancel (a*a+b*c) "+names[i]+" nz")
      @lines.push("    apply [h].cancel (a*a+b*c) ((a*a+b*c)*"+names[i]+") nz")
      @lines.push("    linear_combination (1/3)*"+isolate(p[0],p[1],p[2]))
    @lines.push("  exact ⟨z0,z1,z2,z3,z4,z5,z6,z7⟩")
    if simple
      simple_bound(entries,names,stabilizer)
