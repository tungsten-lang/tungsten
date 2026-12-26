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

  -> emit()
    h = @h
    @lines.push("+ [h].cancel (x y : [@field]) (nz : x ≠ 0) (e : x*y = 0) : y = 0")
    @lines.push("  by_contra h")
    @lines.push("  nlinarith")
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
    entries = []
    names = []
    2.times -> (i)
      2.times -> (j)
        2.times -> (k)
          entries.push([i,j,k])
          names.push("f"+label(i,j,k))
    @lines.push("+ [h].noTwo (a b c d u v w "+names.join(" ")+" : [@field])")
    @lines.push("    (metric : u*w-v*v ≠ 0) (active : ¬ (a = 0 ∧ b = 0 ∧ c = 0 ∧ d = 0))")
    @lines.push("    (l : u*a+v*c = 0) (m : u*b+v*d+v*a+w*c = 0) (r : v*b+w*d = 0)")
    matrix = [["a","b"],["c","d"]]
    entries.each -> (p)
      row = defect("f",p[0],p[1],p[2],matrix)
      @lines.push("    (e"+label(p[0],p[1],p[2])+" : "+row+" = 0)")
    @lines.push("    : "+names.map(-> (n) n+" = 0").join(" ∧ "))
    @lines.push("  obtain ⟨tr, nz⟩ := [h].skew a b c d u v w metric active l m r")
    @lines.push("  subst tr")
    entries.each_with_index -> (p,i)
      @lines.push("  have z[i] : "+names[i]+" = 0 := by")
      @lines.push("    apply [h].cancel (a*a+b*c) "+names[i]+" nz")
      @lines.push("    apply [h].cancel (a*a+b*c) ((a*a+b*c)*"+names[i]+") nz")
      @lines.push("    linear_combination (1/3)*"+isolate(p[0],p[1],p[2]))
    @lines.push("  exact ⟨z0,z1,z2,z3,z4,z5,z6,z7⟩")
