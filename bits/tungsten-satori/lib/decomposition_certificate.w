# Connect the finite rank obstructions to a competing abstract algebra.
# H, X and Y embed the stabilizer and two module copies; A projects to
# a commuting auxiliary subalgebra. All observations use a single bracket.
+ DecompositionCertificate < CubicCertificate
  -> new(@h,@s,@field,@m,@n,@lines)
    @kind = @field == "ℚ" ? "rat" : "real"
    @vec = "ℕ → "+@field
    @br = "(br : α → α → α) (mix : [@field] → [@field] → α → α → α)"
    @bl = "(bl : ∀ r s x y z, br (mix r s x y) z = mix r s (br x z) (br y z))"
    @brt = "(brt : ∀ z r s x y, br z (mix r s x y) = mix r s (br z x) (br z y))"
    @jac = "(jac : ∀ a x y, br a (br x y) = mix 1 1 (br (br a x) y) (br x (br a y)))"
    @flip = "(flip : ∀ x y, br x y = mix (-1) 0 (br y x) zero)"
    @split = "(split : ∀ z, ∃ h u v, z = mix 1 1 (A z) (mix 1 1 (H h) (mix 1 1 (X u) (Y v))))"
    @ax = "(ax : ∀ i u, br (A i) (X u) = mix (a i) (c i) (X u) (Y u))"
    @ay = "(ay : ∀ i u, br (A i) (Y u) = mix (b i) (d i) (X u) (Y u))"
    @y = "(H ([@s].h ([@s].basis 1)))"
    @input = "(br (mix 1 1 (X l1) (Y l2)) (mix 1 1 (X t1) (Y t2)))"

  -> linear_law(f)
    "∀ r s x y, [f] (mix r s x y) = r*[f] x + s*[f] y"

  -> action(j,op)
    "∀ p u, br (H p) ([j] u) = [j] ([@s].[op] p u)"

  -> basis(i)
    "([@s].basis [i])"

  # Dual form of the coordinate expansion of a linear embedding.
  -> coordinates(j,width)
    terms = []
    width.times -> (k)
      i = k+1
      terms.push("f ([j] "+basis(i)+")*u [i]")
    "∀ f : α → [@field], ("+linear_law("f")+") → ∀ u, f ([j] u) = "+sum_tree(terms)

  -> annihilator(adjoint)
    width = adjoint ? @m : @n
    op = adjoint ? "commute" : "derive"
    rank = adjoint ? "perfect" : "generated"
    name = adjoint ? "killH" : "killV"
    @lines.push("+ [@s].[name] [@br] (H J : ([@vec]) → α) (f : α → [@field])")
    @lines.push("    (act : "+action("J",op)+") (coords : "+coordinates("J",width)+")")
    @lines.push("    (lin : "+linear_law("f")+") (kill : ∀ p z, f (br (H p) z) = 0) : ∀ u, f (J u) = 0")
    terms = []
    names = []
    width.times -> (k)
      i = k+1
      terms.push("f (J "+basis(i)+")*[@s].[op] p u [i]")
      names.push("e[i]")
    @lines.push("  have vanish : ∀ p u, "+sum_tree(terms)+" = 0 := by")
    @lines.push("    intro p u")
    @lines.push("    have step := kill p (J u)")
    @lines.push("    rw \[act, coords f lin] at step")
    @lines.push("    exact step")
    @lines.push("  obtain ⟨"+names.join(",")+"⟩ := [@s].[rank] (fun i => f (J ([@s].basis i))) vanish")
    @lines.push("  intro u")
    @lines.push("  rw \[coords f lin]")
    @lines.push("  simp only \["+names.join(", ")+"] <;> ring")

  # Recover the alternating coordinates from the two linear slots.
  # In particular, no hypothesis about the expansion of a projected
  # bracket or about its equivariance is needed.
  -> isotropic()
    @lines.push("+ [@s].isotropic [@br] (zero : α) (H J : ([@vec]) → α) (f : α → [@field])")
    @lines.push("    [@bl] [@brt] [@jac] [@flip]")
    @lines.push("    (act : "+action("J","derive")+") (coords : "+coordinates("J",@n)+")")
    @lines.push("    (lin : "+linear_law("f")+") (kill : ∀ p z, f (br (H p) z) = 0) : ∀ u v, f (br (J u) (J v)) = 0")
    @lines.push("  have l : ∀ z r s x y, f (br (mix r s x y) z) = r*f (br x z) + s*f (br y z) := by")
    @lines.push("    intro z r s x y")
    @lines.push("    rw \[bl, lin]")
    @lines.push("  have r : ∀ z a b x y, f (br z (mix a b x y)) = a*f (br z x) + b*f (br z y) := by")
    @lines.push("    intro z a b x y")
    @lines.push("    rw \[brt, lin]")
    @lines.push("  have alt : ∀ x y, f (br x y) + f (br y x) = 0 := by")
    @lines.push("    intro x y")
    @lines.push("    rw \[flip x y, lin]")
    @lines.push("    ring")
    form = "(fun i j k : ℕ => f (br (J ([@s].basis i)) (J ([@s].basis j))))"
    @lines.push("  have expand : ∀ u v, f (br (J u) (J v)) = [@s].wedge [form] u v 1 := by")
    @lines.push("    intro u v")
    @lines.push("    have outer := coords (fun z => f (br z (J v))) (l (J v)) u")
    terms = ["outer"]
    @n.times -> (k)
      i = k+1
      a = "(J "+basis(i)+")"
      @lines.push("    have row[i] := coords (fun z => f (br [a] z)) (r [a]) v")
      terms.push("(u [i])*row[i]")
      i.times -> (l)
        j = l+1
        coeff = i == j ? "(1/2)*" : ""
        terms.push(coeff+"(u [i]*v [j])*(alt [a] (J "+basis(j)+"))")
    @lines.push("    simp only \[[@s].wedge]")
    @lines.push("    linear_combination "+sum_tree(terms))
    @lines.push("  intro u v")
    @lines.push("  rw \[expand]")
    @lines.push("  apply [@s].noScalar [form] u v 1")
    @lines.push("  intro p x y")
    @lines.push("  have step := kill p (br (J x) (J y))")
    @lines.push("  rw \[jac, lin, act p x, act p y, expand, expand] at step")
    @lines.push("  linear_combination -step")

  # On one copy every auxiliary observation kills the other two
  # summands. Jacobi then forces its restriction to [V,V] to vanish.
  -> no_one()
    @lines.push("+ [@s].noOne [@br] (zero : α) (H X : ([@vec]) → α) (A : α → α) (f : α → [@field])")
    @lines.push("    [@bl] [@brt] [@jac] [@flip]")
    @lines.push("    (split : ∀ z, ∃ h u, z = mix 1 1 (A z) (mix 1 1 (H h) (X u)))")
    @lines.push("    (hh : "+action("H","commute")+") (hx : "+action("X","derive")+")")
    @lines.push("    (comm : ∀ h i, br (H h) (A i) = zero) (cx : "+coordinates("X",@n)+")")
    @lines.push("    (lin : "+linear_law("f")+") (fz : f zero = 0) (fh : ∀ h, f (H h) = 0) (fx : ∀ x, f (X x) = 0)")
    @lines.push("    : ∀ u v, f (br (X u) (X v)) = 0")
    @lines.push("  apply [@s].isotropic br mix zero H X f bl brt jac flip hx cx lin")
    @lines.push("  intro p z")
    @lines.push("  obtain ⟨h,u,parts⟩ := split z")
    @lines.push("  rw \[parts]")
    @lines.push("  simp only \[brt, comm, hh, hx, lin, fz, fh, fx] <;> ring")

  -> action_laws()
    @lines.push("    (hh : "+action("H","commute")+")")
    @lines.push("    (hx : "+action("X","derive")+")")
    @lines.push("    (hy : "+action("Y","derive")+")")
    @lines.push("    (comm : ∀ h i, br (H h) (A i) = zero)")

  -> frame_inputs()
    @lines.push("    (n r : ℕ) (e : ℕ → α) (co : ℕ → α → [@field])")
    @lines.push("    (dual : ∀ i a b u v, co i (mix a b u v) = a*co i u + b*co i v)")
    @lines.push("    (layout : [@s].adapted H X Y A n r e co)")

  # The first r slots are an arbitrary auxiliary basis. Each remaining
  # slot names a basis vector and reads that coordinate on its summand.
  # No hypothesis mentions the value of a trace or a bracket projection.
  -> block_trace()
    t = "r"
    facts = ["(∀ i < r, ∃ z, e i = A z)"]
    names = ["aux"]
    ["H","X","Y"].each -> (j)
      width = j == "H" ? @m : @n
      width.times -> (k)
        i = k+1
        facts.push("e ([t]) = [j] "+basis(i))
        facts.push("(∀ u, co ([t]) ([j] u) = u [i])")
        names.push("e[j][i]")
        names.push("c[j][i]")
        t += "+1"
    facts.push("n = "+t)
    names.push("size")
    @lines.push("-> [@s].adapted (H X Y : ([@vec]) → α) (A : α → α) (n r : ℕ) (e : ℕ → α) (co : ℕ → α → [@field]) : Prop :=")
    @lines.push("    "+facts.join(" ∧\n    "))
    @lines.push("+ [@s].traceBlock [@br] (zero : α) (H X Y : ([@vec]) → α) (A : α → α)")
    frame_inputs()
    @lines.push("    (null : ∀ u v, mix 0 0 u v = zero) [@brt]")
    action_laws()
    @lines.push("    : lie.killing.[@kind] br n e co [@y] [@y] = [@s].twoTrace")
    @lines.push("  simp only \[[@s].adapted] at layout")
    @lines.push("  obtain ⟨"+names.join(",")+"⟩ := layout")
    @lines.push("  have bz := brt [@y] 0 0 zero zero")
    @lines.push("  simp only \[null] at bz")
    @lines.push("  have tail : (∑ i < r, co i (br [@y] (br [@y] (e i)))) = 0 := by")
    @lines.push("    apply sum_below.eq_zero.[@kind]")
    @lines.push("    intro i hi")
    @lines.push("    obtain ⟨z, ez⟩ := aux i hi")
    @lines.push("    rw \[ez, comm, bz]")
    @lines.push("    have line := dual i 0 0 zero zero")
    @lines.push("    rw \[null] at line")
    @lines.push("    linear_combination line")
    @lines.push("  rw \[lie.killing.[@kind], size]")
    @lines.push("  simp only \[sum_below_succ, tail, hh, hx, hy, [@s].twoTrace, "+names[1...names.size-1].join(", ")+"]")
    @lines.push("  ring")

  -> output_inputs()
    @lines.push("    (closed : ∀ i j, ∃ z, br (A i) (A j) = A z)")
    @lines.push("    [@ax]")
    @lines.push("    [@ay]")
    @lines.push("    (lp : "+linear_law("p")+") (lq : "+linear_law("q")+")")
    @lines.push("    (ph : ∀ u, p (H u) = 0) (qh : ∀ u, q (H u) = 0)")
    @lines.push("    (pa : ∀ i, p (A i) = 0) (qa : ∀ i, q (A i) = 0)")
    @lines.push("    (py : ∀ v, p (Y v) = 0) (qx : ∀ u, q (X u) = 0)")
    @lines.push("    (same : ∀ u, p (X u) = q (Y u))")

  # A single arbitrary output coordinate suffices. The eight entries
  # are actual projections of the four brackets between input copies.
  -> components()
    result = []
    ["X","Y"].each -> (left)
      ["X","Y"].each -> (right)
        ["p","q"].each -> (out)
          result.push("([out] (br ([left] u) ([right] v)))")
    result

  -> conclusion()
    "    : "+components().map(-> (f) f+" = 0").join(" ∧ ")

  -> from_jacobi()
    @lines.push("+ [@h].fromJacobi [@br] (X Y : ([@vec]) → α) (A : α → α)")
    @lines.push("    (a b c d p q : α → [@field]) (i : α) (u v : [@vec]) (s t w z : [@field])")
    @lines.push("    [@bl] [@brt] [@jac] [@ax] [@ay]")
    @lines.push("    (lp : "+linear_law("p")+") (lq : "+linear_law("q")+")")
    @lines.push("    (op : ∀ j x, p (br (A j) x) = a j*p x + b j*q x)")
    @lines.push("    (oq : ∀ j x, q (br (A j) x) = c j*p x + d j*q x)")
    @lines.push("    (active : s*b i+t*d i ≠ 0) (diag : s*a i+t*c i = 0 ∧ w*b i+z*d i = 0)")
    @lines.push("    (inv : (a i*s+c i*w+s*a i+t*c i = 0 ∧ a i*t+c i*z+s*b i+t*d i = 0) ∧")
    @lines.push("           (b i*s+d i*w+w*a i+z*c i = 0 ∧ b i*t+d i*z+w*b i+z*d i = 0))")
    @lines.push(conclusion())
    @lines.push("  apply [@h].noTwo (a i) (b i) (c i) (d i) s t w z "+components().join(" ")+" active diag.1 diag.2 inv.1.1 inv.1.2 inv.2.1 inv.2.2 <;> auto")

  -> decomposition_inputs()
    @lines.push("    (null : ∀ u v, mix 0 0 u v = zero) [@flip]")
    @lines.push("    [@bl] [@brt]")
    @lines.push("    [@jac]")
    @lines.push("    (simple : ∀ x, x ≠ zero → ∀ P : α → Prop, (∀ r s u v, P u → P v → P (mix r s u v)) →")
    @lines.push("      (∀ j u, P u → P (br j u)) → P x → ∀ v, P v)")
    @lines.push("    (auxiliary : A [@input] ≠ zero)")
    @lines.push("    [@split]")
    action_laws()
    @lines.push("    (ch : "+coordinates("H",@m)+")")
    @lines.push("    (cx : "+coordinates("X",@n)+")")
    @lines.push("    (cy : "+coordinates("Y",@n)+")")
    output_inputs()

  -> heading(label)
    @lines.push("+ [@h].[label] [@br] (zero : α) (H X Y : ([@vec]) → α) (A : α → α)")
    @lines.push("    (a b c d p q : α → [@field]) (l1 l2 t1 t2 u v : [@vec])")

  # Project only after obtaining an invariant pairing. The two input
  # directions witnessing an active cross bracket (l,t) are independent
  # of the arbitrary module-output test directions (u,v).
  -> by_pairing()
    heading("byPairing")
    @lines.push("    (k : α → α → [@field])")
    decomposition_inputs()
    @lines.push("    (lin : ∀ r s x y z, k (mix r s x y) z = r*k x z + s*k y z)")
    @lines.push("    (sym : ∀ x y, k x y = k y x)")
    @lines.push("    (skew : ∀ i x y, k (br i x) y = -k x (br i y))")
    @lines.push("    (live : k [@y] [@y] ≠ 0)")
    @lines.push(conclusion())
    @lines.push("  have kr : ∀ z r s x y, k z (mix r s x y) = r*k z x + s*k z y := by")
    @lines.push("    intro z r s x y")
    @lines.push("    rw \[sym z, lin, sym x z, sym y z]")
    @lines.push("  have kill : ∀ i h z, k (A i) (br (H h) z) = 0 := by")
    @lines.push("    intro i h z")
    @lines.push("    have kz := lin 0 0 zero zero z")
    @lines.push("    rw \[null] at kz")
    @lines.push("    have step := skew (H h) (A i) z")
    @lines.push("    rw \[comm] at step")
    @lines.push("    linear_combination step - kz")
    @lines.push("  have reduce : ∀ i z, k (A i) z = k (A i) (A z) := by")
    @lines.push("    intro i")
    @lines.push("    have h0 := [@s].killH br mix H H (k (A i)) hh ch (kr (A i)) (kill i)")
    @lines.push("    have x0 := [@s].killV br mix H X (k (A i)) hx cx (kr (A i)) (kill i)")
    @lines.push("    have y0 := [@s].killV br mix H Y (k (A i)) hy cy (kr (A i)) (kill i)")
    @lines.push("    exact lie.descend.[@kind] mix H X Y A split (k (A i)) (kr (A i)) h0 x0 y0")
    @lines.push("  obtain ⟨z, hit⟩ := lie.separate.[@kind] br k mix (A [@input]) [@y] [@y] (simple _ auxiliary) lin skew live")
    @lines.push("  have test : k (A z) [@input] ≠ 0 := by")
    @lines.push("    intro miss")
    @lines.push("    apply hit")
    @lines.push("    rw \[reduce [@input] z, sym, ← reduce z [@input]]")
    @lines.push("    exact miss")
    @lines.push("  have xx := [@s].isotropic br mix zero H X (k (A z)) bl brt jac flip hx cx (kr (A z)) (kill z)")
    @lines.push("  have yy := [@s].isotropic br mix zero H Y (k (A z)) bl brt jac flip hy cy (kr (A z)) (kill z)")
    @lines.push("  obtain ⟨l,t,cross⟩ := lie.cross.[@kind] br mix zero X Y (k (A z)) l1 l2 t1 t2 bl brt flip (kr (A z)) xx yy test")
    @lines.push("  have transfer := lie.pair_bracket.[@kind] br mix zero k flip lin sym skew")
    @lines.push("  have active : k (X l) (X t)*b z + k (X l) (Y t)*d z ≠ 0 := by")
    @lines.push("    intro miss")
    @lines.push("    apply cross")
    @lines.push("    rw \[transfer, ay, kr]")
    @lines.push("    linear_combination -miss")
    @lines.push("  have pz := lp 0 0 zero zero")
    @lines.push("  have qz := lq 0 0 zero zero")
    @lines.push("  simp only \[null] at pz qz")
    @lines.push("  have p0 : p zero = 0 := by linear_combination pz")
    @lines.push("  have q0 : q zero = 0 := by linear_combination qz")
    @lines.push("  obtain ⟨op,oq⟩ := lie.output_action.[@kind] br mix zero H X Y A a b c d p q brt flip split closed comm ax ay lp lq p0 q0 ph qh pa qa py qx same")
    @lines.push("  apply [@h].fromJacobi br mix X Y A a b c d p q z u v (k (X l) (X t)) (k (X l) (Y t)) (k (Y l) (X t)) (k (Y l) (Y t)) bl brt jac ax ay lp lq op oq active <;> constructor")
    ["X","Y"].each -> (j)
      short = j == "X" ? "x" : "y"
      @lines.push("  · have step := [short][short] l t")
      @lines.push("    rw \[transfer, a[short], kr] at step")
      @lines.push("    linear_combination -step")
    ["X","Y"].each -> (lhs)
      @lines.push("  constructor")
      ["X","Y"].each -> (rhs)
        @lines.push("  · have step := skew (A z) ([lhs] l) ([rhs] t)")
        @lines.push("    simp only \[ax, ay, lin, kr] at step")
        @lines.push("    linear_combination step")

  -> no_two()
    heading("noTwoSimple")
    frame_inputs()
    @lines.push("    (frame : ∀ f : α → [@field], ("+linear_law("f")+") → ∀ z, (∑ j < n, f (e j)*co j z) = f z)")
    decomposition_inputs()
    @lines.push(conclusion())
    @lines.push("  obtain ⟨lin,sym,skew⟩ := lie.killing_laws.[@kind] br mix n e co dual frame bl brt jac")
    @lines.push("  have value := [@s].traceBlock br mix zero H X Y A n r e co dual layout null brt hh hx hy comm")
    @lines.push("  have live : lie.killing.[@kind] br n e co [@y] [@y] ≠ 0 := by")
    @lines.push("    rw \[value]")
    @lines.push("    exact [@s].traceNonzero")
    @lines.push("  exact [@h].byPairing br mix zero H X Y A a b c d p q l1 l2 t1 t2 u v (lie.killing.[@kind] br n e co) null flip bl brt jac simple auxiliary split hh hx hy comm ch cx cy closed ax ay lp lq ph qh pa qa py qx same lin sym skew live")

  -> emit()
    annihilator(true)
    annihilator(false)
    isotropic()
    no_one()
    block_trace()
    from_jacobi()
    by_pairing()
    no_two()
