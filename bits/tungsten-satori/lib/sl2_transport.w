# Recover the marked sl2 generators in the polynomial's original
# stabilizer. A change of module basis B induces a *different* change
# of generator basis. Read B A B⁻¹ at the original free matrix entries,
# then check the whole action and bracket, not just these entries.
+ Sl2Transport < CubicCertificate
  -> new(source,@g,@ty,@lines,frame)
    @name = source+"Stab"
    @grade = source+"Grade"
    @kind = @ty.name
    @field = @kind == "rat" ? "ℚ" : "ℝ"
    @vec = "ℕ → "+@field
    @original = frame.original
    @d = @g.dim
    @free = frame.space.free
    @chart = frame.chart
    @generators = conjugate(@chart,frame.space)

  -> conjugate(chart,space)
    cols = [{},{},{}]
    @original.free.each_with_index -> (id,k)
      row = {}
      chart.rows[id / @d].each -> (i,q)
        @d.times -> (j)
          r = chart.inverse[j][id%@d]
          if r != nil
            poly_add_scaled!(row,space.matrix[@d*i+j],q_mul(q,r))
      row.each -> (j,q) cols[j][k] = q
    RationalBasis.new(cols).solve()

  -> pairing(z,x,width)
    terms = []
    width.times -> (i)
      j = i+1
      terms.push("([z] [j])*([x] [j])")
    sum_tree(terms)

  -> emit(@carrier = nil,classified = false,bounds_only = false)
    s = @name
    if @generators == nil
      raise "form: singular generator transport"
    x = axes("x",3)
    vector("generators","(x : [@vec]) ",@generators.rows.map(-> (row) linear(row,x)))
    vector("parameters","(x : [@vec]) ",@generators.inverse.map(-> (row) linear(row,x)))
    3.times -> (i)
      j = i+1
      identity("unmark"+j.to_s,"x","[s].parameters ([s].generators x) [j] = x [j]",["parameters","generators"])
      identity("remark"+j.to_s,"x","[s].generators ([s].parameters x) [j] = x [j]",["parameters","generators"])
    bilinear("sourceBracket","p q",@original.bracket,axes("p",3)+axes("q",3))
    bilinear("sourceAction","p x",@original.action,axes("p",3)+axes("x",@d))
    # Pairing with arbitrary coefficients gives one rewrite for every
    # linear coordinate of an embedding into an abstract Lie algebra.
    left = pairing("z","[s].sourceBracket ([s].generators p) ([s].generators q)",3)
    right = pairing("z","[s].generators ([s].commute p q)",3)
    identity("transportBracket","z p q",left+" = "+right,["generators","sourceBracket","commute"])
    left = pairing("z","[s].sourceAction ([s].generators p) ([s].forward x)",@d)
    right = pairing("z","[s].forward ([s].derive p x)",@d)
    identity("transportAction","z p x",left+" = "+right,["generators","forward","sourceAction","derive"])
    pullback("generators","pullGenerators",@generators)
    pullback("forward","pullForward",@chart)
    if @carrier != nil
      carrier_bound(classified,bounds_only)
    elsif @d == 4
      basis_bound()
      source_bound()
    else
      independent_bound()

  -> pullback(label,dual,chart)
    n = chart.columns.size
    x = axes("x",n)
    vector(dual,"(x : [@vec]) ",chart.columns.map(-> (col) linear(col,x)))
    left = pairing("z","[@name].[label] x",n)
    right = pairing("[@name].[dual] z","x",n)
    identity(dual+"Law","z x",left+" = "+right,[label,dual])

  -> assumptions(law,b,r)
    @lines.push("+ [@grade].[law] (mix : [@field] → [@field] → α → α → α) (o : α) (c : ℕ → α → [@field]) (br : α → α → α)")
    if law == "marked"
      @lines.push("    (V : sl2.Space.[@kind] mix o c)")
    elsif law == "linearBound"
      @lines.push("    (L : sl2.Lie.[@kind] mix o c br)")
      @lines.push("    (m : ℝ → ℝ → β → β → β) (zero : β) (d : ℕ → β → ℝ) (R : α → β → β)")
      @lines.push("    (rep : carrier.Linear.[@kind] mix o br m zero d R)")
      @lines.push("    (dim r : ℕ) (D : sl2.Dimension.real m zero dim)")
      @lines.push("    (size : dim = r ∨ (dim = r+r ∧ ∃ J, linear.Imag m zero J ∧ ∀ u x, R u (J x) = J (R u x)))")
    elsif law == "representationBound"
      @lines.push("    (L : sl2.Lie.[@kind] mix o c br) (n : ℕ)")
      @lines.push("    (m : ℝ → ℝ → β → β → β) (zero : β) (d : ℕ → β → ℝ) (R : α → β → β)")
      @lines.push("    (model : carrier.Model.[@kind] mix o br n m zero d R)")
    elsif law == "factorBound" || law == "rangeBound"
      quotient_assumptions(law)
    elsif ["abstractBound","smallBound","simpleQuotient","diagramBound","rootDecomposition","cartanDecomposition","rootBound","minimumModel","reduction","restrictionBound"].include?(law)
      @lines.push("    (L : sl2.Lie.[@kind] mix o c br) (n : ℕ) (D : sl2.Dimension.[@kind] mix o n)")
      if law == "diagramBound"
        @lines.push("    (zero : β) (theory : cx.recognition n zero)")
      elsif law == "smallBound"
        @lines.push("    (small : "+abstract_floor().to_s+" ≤ n → n < [@carrier] →")
        @lines.push("      ∃ (m : ℝ → ℝ → β → β → β) (zero : β) (d : ℕ → β → ℝ) (R : α → β → β) (dim r : ℕ),")
        @lines.push("        carrier.Linear.[@kind] mix o br m zero d R ∧ sl2.Dimension.real m zero dim ∧")
        @lines.push("        ((r*r ≤ n+1 ∧ (dim = r ∨ (dim = r+r ∧ ∃ J, linear.Imag m zero J ∧ ∀ u x, R u (J x) = J (R u x)))) ∨")
        @lines.push("          pairing.affordable n dim m zero R))")
    elsif @carrier != nil
      @lines.push("    (V : sl2.Space.[@kind] mix o c) (n : ℕ)")
      @lines.push("    (classified : ∀ e f h, br h e = mix 2 0 e o → br h f = mix (-2) 0 f o → br e f = h →")
      @lines.push("      carrier.Matrix n o (br e) (br h) (fun k x => mix (sl2.num.[@kind] k) 0 x o))")
    elsif @d == 4
      @lines.push("    (L : sl2.Lie.[@kind] mix o c br) (n : ℕ) (D : sl2.Dimension.[@kind] mix o n)")
    else
      @lines.push("    (V : sl2.Space.[@kind] mix o c) (n : ℕ) (D : sl2.Dimension.[@kind] mix o n)")
      @lines.push("    (right : ∀ z a b x y, br z (mix a b x y) = mix a b (br z x) (br z y))")
      @lines.push("    (bo : ∀ z, br z o = o) (ob : ∀ z, br o z = o)")
    if law == "basisBound"
      @lines.push("    (B R : ([@vec]) → ([@vec]) → [@vec])")
    @lines.push("    (A Z : ([@vec]) → α) (a z : ℕ → [@vec])")
    @lines.push("    (la : ∀ j p, c j (A p) = "+pairing("a j","p",3)+")")
    @lines.push("    (lz : ∀ j x, c j (Z x) = "+pairing("z j","x",@d)+")")
    @zeros = []
    @vars = []
    @d.times -> (i)
      @zeros.push("x "+(i+1).to_s+" = 0")
      @vars.push("v"+(i+1).to_s)
    @lines.push("    (inj : ∀ x, Z x = o → "+@zeros.join(" ∧ ")+")")
    @lines.push("    (aa : ∀ p q, br (A p) (A q) = A ([b] p q))")
    target = law == "abstractBound" ? abstract_floor() : (@carrier || (@d == 4 ? 14 : @d+3))
    if law == "rootBound"
      target = root_floor()
    az = "    (az : ∀ p x, br (A p) (Z x) = Z ([r] p x))"
    if law == "linearBound"
      @lines.push(az+" : "+linear_floor().to_s+" ≤ r")
    elsif law == "factorBound"
      @lines.push(az+" : [@carrier] ≤ q ∧ q ≤ n")
    elsif law == "rootDecomposition" || law == "cartanDecomposition"
      @lines.push(az+" :")
      @lines.push("    ∃ B P p K T, cx.Link.[@kind] mix o br n B P p ∧ torus.Decomposition n B P K T ∧")
      if law == "cartanDecomposition"
        @lines.push("      torus.Cartan n B P T ∧ (∀ x, roots.null n B P T x ↔ T x) ∧ rs.System n B P K T ∧")
        @lines.push("      (∃ r l m, diagram.Structure n B P K T r l m) ∧")
      @lines.push("      ∃ h, T (p h) ∧ K (p h) (p h) ≠ complex.zero")
    elsif law == "reduction"
      @lines.push(az+" :")
      @lines.push("    78 ≤ n ∨ ∃ B P p, cx.Link.[@kind] mix o br n B P p ∧ cx.codim P n = 52 ∧")
      @lines.push("      hw.result n B P 1 26 ∧ ¬ (f4.Weighted n B P ∨ moment.Restriction n B P)")
    elsif law == "restrictionBound"
      @lines.push(az)
      @lines.push("    (restriction : ∀ B P, cx.Simple n B P → cx.codim P n = 52 → f4.Weighted n B P ∨ moment.Restriction n B P) : 78 ≤ n")
    elsif law == "minimumModel"
      @lines.push(az+" (size : n = 52) :")
      @lines.push("    ∃ B P p, cx.Link.[@kind] mix o br n B P p ∧ cx.codim P n = 52 ∧ hw.result n B P 1 26")
    elsif law == "simpleQuotient"
      @lines.push(az+" :")
      extra = @kind == "real" ? " ∧" : ""
      @lines.push("    ∃ B P p, cx.Link.[@kind] mix o br n B P p ∧ 0 < cx.codim P n ∧ cx.codim P n ≤ n[extra]")
      if @kind == "real"
        @lines.push("      (cx.codim P n = n ∨ cx.codim P n + cx.codim P n = n)")
    elsif law == "marked"
      @lines.push(az+" :")
      @lines.push("    ∃ e f h v, br h e = mix 2 0 e o ∧ br h f = mix (-2) 0 f o ∧ br e f = h ∧")
      @lines.push("      v ≠ o ∧ br e v = o ∧ br h v = mix (sl2.num.[@kind] "+(@d-1).to_s+") 0 v o")
    else
      @lines.push(az+(law == "basisBound" ? "" : " : [target] ≤ n"))

  # A single quotient suffices, even if scalar extension splits the
  # source. The rank comparison follows from spanning, not a size oracle.
  -> quotient_assumptions(law)
    @lines.push("    (L : sl2.Lie.[@kind] mix o c br) (n : ℕ)")
    alg = "(g : ℝ → ℝ → γ → γ → γ) (zero : γ) (b : γ → γ → γ)"
    maps = "(proj : α → γ) (I : γ → γ) (q : ℕ)"
    action = "(m : ℝ → ℝ → β → β → β) (z0 : β) (d : ℕ → β → ℝ) (S : γ → β → β) (J : β → β) (r : ℕ)"
    coeff = @kind == "rat" ? "(a : ℝ) (t : ℝ)" : "a t"
    lin = "∀ a t u w, proj (mix a t u w) = g [coeff] (proj u) (proj w)"
    hom = "∀ u w, proj (br u w) = b (proj u) (proj w)"
    natural = "factor.Natural g zero b proj I n q m z0 d S J r"
    if law == "factorBound"
      @lines.push("    [alg] [maps]")
      @lines.push("    [action]")
      @lines.push("    (lin : [lin]) (hom : [hom])")
      @lines.push("    (Q : [natural])")
    else
      @lines.push("    (D : sl2.Dimension.[@kind] mix o n)")
      @lines.push("    (quotient : "+abstract_floor().to_s+" ≤ n → n < [@carrier] →")
      @lines.push("      ∃ [alg] [maps],")
      @lines.push("        (factor.span g proj I n ∧ sl2.Dimension.real g zero (q+q) ∧ 52 ≤ q) ∨")
      @lines.push("        (∃ [action],")
      @lines.push("          ([lin]) ∧ ([hom]) ∧ [natural]))")

  # Quantify over arbitrary presentations B,R. G and F intertwine
  # them with the computed model. Only the first weight line must
  # survive. No rationality restriction on the charts in the real proof.
  -> basis_bound()
    h = @grade
    s = @name
    assumptions("basisBound","B","R")
    @lines.push("    (G F P Q : ([@vec]) → [@vec])")
    @lines.push("    (pg : ∀ t p, "+pairing("t","G p",3)+" = "+pairing("P t","p",3)+")")
    @lines.push("    (pf : ∀ t x, "+pairing("t","F x",4)+" = "+pairing("Q t","x",4)+")")
    @lines.push("    (gb : ∀ t p q, "+pairing("t","B (G p) (G q)",3)+" = "+pairing("t","G ([s].commute p q)",3)+")")
    @lines.push("    (fr : ∀ t p x, "+pairing("t","R (G p) (F x)",4)+" = "+pairing("t","F ([s].derive p x)",4)+")")
    @lines.push("    (faithful : ∀ x, F x 1 = 0 → F x 2 = 0 → F x 3 = 0 → F x 4 = 0 → x 1 = 0) : 14 ≤ n")
    @lines.push("  have V := L.space")
    @lines.push("  have ca : ∀ j p, c j (A (G p)) = "+pairing("P (a j)","p",3)+" := by")
    @lines.push("    intro j p")
    @lines.push("    rw \[la,pg]")
    @lines.push("  have cz : ∀ j x, c j (Z (F x)) = "+pairing("Q (z j)","x",4)+" := by")
    @lines.push("    intro j x")
    @lines.push("    rw \[lz,pf]")
    @lines.push("  have hh : ∀ p q, br (A (G p)) (A (G q)) = A (G ([s].commute p q)) := by")
    @lines.push("    intro p q")
    @lines.push("    apply V.sep")
    @lines.push("    intro j")
    @lines.push("    rw \[aa,la,la,gb]")
    @lines.push("  have hx : ∀ p x, br (A (G p)) (Z (F x)) = Z (F ([s].derive p x)) := by")
    @lines.push("    intro p x")
    @lines.push("    apply V.sep")
    @lines.push("    intro j")
    @lines.push("    rw \[az,lz,lz,fr]")
    @lines.push("  set H := fun p : ℕ => A (G ([s].basis p)) with defH")
    @lines.push("  set X := fun i : ℕ => Z (F ([s].basis i)) with defX")
    @lines.push("  have T : sl2.Triple.[@kind] mix o br (H 1) (H 2) (H 3) := by")
    @lines.push("    refine ⟨?_,?_,?_⟩ <;> apply V.sep <;> intro j <;> simp only \[defH,hh,ca,[s].commute,[s].basis,V.lin,V.zero] <;> ring")
    @lines.push("  have pad : ∀ p, p ≠ 1 → p ≠ 2 → p ≠ 3 → H p = o := by")
    @lines.push("    intro p u v w")
    @lines.push("    apply V.sep")
    @lines.push("    intro j")
    3.times -> (k)
      j = k+1
      @lines.push("    have n[j] : [j] ≠ p := by omega")
    @lines.push("    simp only \[defH,ca,[s].basis,n1,n2,n3,V.zero] <;> ring")
    @lines.push("  have xpad : ∀ i, i < 1 ∨ 4 < i → X i = o := by")
    @lines.push("    intro i out")
    4.times -> (k)
      j = k+1
      @lines.push("    have n[j] : [j] ≠ i := by omega")
    @lines.push("    apply V.sep")
    @lines.push("    intro j")
    @lines.push("    simp only \[defX,cz,[s].basis,n1,n2,n3,n4,V.zero] <;> ring")
    @lines.push("  have live : X 1 ≠ o := by")
    @lines.push("    intro dead")
    @lines.push("    rw \[defX] at dead")
    @lines.push("    obtain ⟨d1,d2,d3,d4⟩ := inj (F ([s].basis 1)) dead")
    @lines.push("    have bad := faithful ([s].basis 1) d1 d2 d3 d4")
    @lines.push("    unfold [s].basis at bad")
    @lines.push("    norm_num at bad")
    @lines.push("  apply [h].simpleBound mix o c br L n D H X T pad xpad live")
    @lines.push("  intro p i")
    @lines.push("  apply V.sep")
    @lines.push("  intro j")
    table = "[h].rate,[h].slot,[h].weight"
    rules = "cz,[s].derive,[s].basis,V.lin,[table]"
    negatives = []
    8.times -> (k)
      j = k+1
      negatives.push("n[j]")
      @lines.push("  by_cases n[j] : i = [j]")
      @lines.push("  · rw \[n[j]]")
      @lines.push("    have action := hx ([s].basis p) ([s].basis [j])")
      @lines.push("    by_cases u : p = 1")
      @lines.push("    · simp only \[defH,defX,action] <;> simp only \[u,[rules]] <;> ring")
      @lines.push("    by_cases v : p = 2")
      @lines.push("    · simp only \[defH,defX,action] <;> simp only \[v,[rules]] <;> ring")
      @lines.push("    by_cases w : p = 3")
      @lines.push("    · simp only \[defH,defX,action] <;> simp only \[w,[rules]] <;> ring")
      @lines.push("    simp only \[pad p u v w,L.left,u,v,w,[table],V.lin,V.zero] <;> ring")
    @lines.push("  have out : X i = o := xpad i (by omega)")
    @lines.push("  by_cases w : p = 3")
    @lines.push("  · simp only \[w,[table],out,L.right,V.lin,V.zero] <;> ring")
    @lines.push("  simp only \[w,"+negatives.join(",")+",[table],out,L.right,V.lin,V.zero] <;> ring")

  -> source_bound()
    s = @name
    assumptions("sourceBound",s+".sourceBracket",s+".sourceAction")
    charts = "[s].generators [s].forward [s].pullGenerators [s].pullForward"
    laws = "[s].pullGeneratorsLaw [s].pullForwardLaw [s].transportBracket [s].transportAction"
    @lines.push("  apply [@grade].basisBound mix o c br L n D [s].sourceBracket [s].sourceAction A Z a z la lz inj aa az [charts] [laws]")
    @lines.push("  intro x d1 d2 d3 d4")
    @lines.push("  have back := [s].undo1 x")
    @lines.push("  simp only \[[s].inverse,d1,d2,d3,d4] at back")
    @lines.push("  rw \[← back] <;> ring")

  -> source_inputs(law)
    s = @name
    assumptions(law,s+".sourceBracket",s+".sourceAction")
    @lines.push("  set H := fun p => A ([s].generators p) with dh")
    @lines.push("  set X := fun x => Z ([s].forward x) with dx")
    @lines.push("  have ch : ∀ j p, c j (H p) = "+pairing("[s].pullGenerators (a j)","p",3)+" := by")
    @lines.push("    intro j p")
    @lines.push("    rw \[dh,la,[s].pullGeneratorsLaw]")
    @lines.push("  have cx : ∀ j x, c j (X x) = "+pairing("[s].pullForward (z j)","x",@d)+" := by")
    @lines.push("    intro j x")
    @lines.push("    rw \[dx,lz,[s].pullForwardLaw]")
    @lines.push("  have hh : ∀ p q, br (H p) (H q) = H ([s].commute p q) := by")
    @lines.push("    intro p q")
    @lines.push("    apply V.sep")
    @lines.push("    intro j")
    @lines.push("    rw \[dh,aa,la,la,[s].transportBracket]")
    @lines.push("  have hv : ∀ p x, br (H p) (X x) = X ([s].derive p x) := by")
    @lines.push("    intro p x")
    @lines.push("    apply V.sep")
    @lines.push("    intro j")
    @lines.push("    rw \[dh,dx,az,lz,lz,[s].transportAction]")
    vs = @vars.join(",")
    @lines.push("  have kill : ∀ x, X x = o → "+@zeros.join(" ∧ ")+" := by")
    @lines.push("    intro x dead")
    @lines.push("    rw \[dx] at dead")
    @lines.push("    obtain ⟨[vs]⟩ := inj ([s].forward x) dead")
    @lines.push("    refine ⟨"+Array.new(@d,"?_").join(",")+"⟩")
    @d.times -> (i)
      @lines.push("    · rw \[← [s].undo"+(i+1).to_s+" x] <;> simp only \[[s].inverse,[vs]] <;> ring")
  # The current small-quotient classification stops at dimension 52.
  -> root_floor()
    @carrier > 52 ? 52 : @carrier

  -> abstract_floor()
    @d == 6 ? 18 : (@d == 9 ? 15 : @d+3)

  -> linear_floor()
    @d == 6 ? 7 : (@d+1) / 2

  # Recover the triple and highest vector once. The interval and the
  # sharp bound share the original input maps and simplicity hypotheses.
  -> carrier_bound(classified,bounds_only)
    s = @name
    source_inputs("marked")
    k = @d-1
    @lines.push("  set e := H ([s].basis 2) with de")
    @lines.push("  set f := H (fun i => [k]*[s].basis 1 i) with df")
    @lines.push("  set h := H (fun i => [k]*[s].basis 3 i) with dhh")
    @lines.push("  set v := X ([s].basis [@d]) with dv")
    @lines.push("  have live : v ≠ o := by")
    @lines.push("    intro dead")
    @lines.push("    rw \[dv] at dead")
    @lines.push("    obtain ⟨"+@vars.join(",")+"⟩ := kill ([s].basis [@d]) dead")
    @lines.push("    unfold [s].basis at v[@d]")
    @lines.push("    norm_num at v[@d]")
    @lines.push("  have num : sl2.num.[@kind] [k] = [k] := by rfl")
    defs = "de,df,dhh,dv,hh,hv,ch,cx,V.lin,V.zero,[s].commute,[s].derive,[s].basis,num"
    laws = ["br h e = mix 2 0 e o","br h f = mix (-2) 0 f o","br e f = h","br e v = o","br h v = mix (sl2.num.[@kind] [k]) 0 v o"]
    laws.each_with_index -> (law,i)
      rules = defs
      if i >= 3
        # Check one closed row at a time. Expanding the full action
        # under each projection of X duplicates every conditional row.
        up = i == 3
        generator = up ? "[s].basis 2" : "fun i => [k]*[s].basis 3 i"
        row_names = []
        @d.times -> (b)
          j = b+1
          row = (up ? "raise" : "weight")+j.to_s
          rhs = up ? "0" : "[k]*[s].basis [@d] [j]"
          @lines.push("  have [row] : [s].derive ([generator]) ([s].basis [@d]) [j] = [rhs] := by decide")
          row_names.push(row)
        rules = "de,dhh,dv,hv,cx,V.lin,V.zero,num,"+row_names.join(",")
      @lines.push("  have t"+(i+1).to_s+" : [law] := by")
      @lines.push("    apply V.sep")
      @lines.push("    intro j")
      @lines.push("    simp only \[[rules]] <;> ring")
    @lines.push("  exact ⟨e,f,h,v,t1,t2,t3,live,t4,t5⟩")
    mark = "  obtain ⟨e,f,h,v,t1,t2,t3,live,t4,t5⟩ := [@grade].marked mix o c br "
    args = " A Z a z la lz inj aa az"
    assumptions("abstractBound",s+".sourceBracket",s+".sourceAction")
    @lines.push(mark+"L.space"+args)
    branch = @d == 6 ? "left" : "right"
    floor = abstract_floor()
    if @d > 9
      @lines.push("  exact gap.strings.[@kind] mix o c br L n D e f h v t1 t2 t3 live t4 [k] t5 (by omega)")
    else
      @lines.push("  exact gap.bound.[@kind] mix o c br L n D e f h v t1 t2 t3 live t4 [k] t5 [floor] (by [branch]; constructor <;> rfl)")
    @lines.push("-- [@grade] simple dimension bounds [floor] to [@carrier]")
    # Construct a simple complex quotient before any classification
    # premise enters the proof. The marked pair supplies noncommutativity.
    assumptions("simpleQuotient",s+".sourceBracket",s+".sourceAction")
    @lines.push(mark+"L.space"+args)
    @lines.push("  have active := cx.active.[@kind] mix o c L.space v (br h v) live [k] (by omega) t5")
    @lines.push("  obtain ⟨B,P,p,Q⟩ := cx.quotient.[@kind] mix o c br L n D h v active")
    if @kind == "real"
      @lines.push("  have dims := cx.range n B P Q.quotient")
      @lines.push("  exact ⟨B,P,p,Q,dims.1,dims.2,descent.dimension mix o c br L n B P p Q⟩")
    else
      @lines.push("  exact ⟨B,P,p,Q,cx.range n B P Q.quotient⟩")
    assumptions("rootDecomposition",s+".sourceBracket",s+".sourceAction")
    @lines.push("  obtain ⟨B,P,p,Q,range⟩ := [@grade].simpleQuotient mix o c br L n D"+args)
    @lines.push(mark+"L.space"+args)
    @lines.push("  have span := kill.weights.[@kind] mix o c br L n B P p Q D e f h t1 t2 t3")
    @lines.push("  have active := cx.active.[@kind] mix o c L.space v (br h v) live [k] (by omega) t5")
    @lines.push("  have hit := Q.faithful _ active")
    @lines.push("  rw \[Q.hom] at hit")
    @lines.push("  obtain ⟨K,T,R,mem,nz⟩ := torus.construct n B P Q.quotient _ _ (Q.inside h) (Q.inside v) hit span")
    @lines.push("  exact ⟨B,P,p,K,T,Q,R,h,mem,nz⟩")
    assumptions("cartanDecomposition",s+".sourceBracket",s+".sourceAction")
    @lines.push("  obtain ⟨B,P,p,K,T,Q,R,liveForm⟩ := [@grade].rootDecomposition mix o c br L n D"+args)
    @lines.push("  obtain ⟨C,central⟩ := tri.unconditional n B P Q.quotient K T R")
    @lines.push("  have system := rs.system n B P Q.quotient K T R C central")
    @lines.push("  have basis := base.derive n B P Q.quotient K T R system central")
    @lines.push("  have analysis := diagram.derive n B P Q.quotient K T R system central basis")
    @lines.push("  exact ⟨B,P,p,K,T,Q,R,C,central,system,analysis,liveForm⟩")
    assumptions("linearBound",s+".sourceBracket",s+".sourceAction")
    @lines.push(mark+"L.space"+args)
    r = linear_floor()
    rank_proof = @d == 6 ? "left; constructor <;> rfl" : "right; omega"
    @lines.push("  exact linear.simple.[@kind] mix o c br L m zero d R rep e f h v t1 t2 t3 live t4 [k] t5 dim r D size [r] (by [rank_proof])")
    @lines.push("+ [@grade].linearCost (r n : ℕ) (rank : [r] ≤ r) (cost : r*r ≤ n+1) : "+(r*r-1).to_s+" ≤ n")
    @lines.push("  have sq := carrier.square r [r] rank")
    @lines.push("  omega")
    if classified && @d <= 9
      assumptions("classifiedBound",s+".sourceBracket",s+".sourceAction")
      @lines.push(mark+"V"+args)
      @lines.push("  apply carrier."+(@d == 6 ? "quintic" : "octic")+" n")
      @lines.push("  exact carrier.detect n o (br e) (br h) (fun k x => mix (sl2.num.[@kind] k) 0 x o) (classified e f h t1 t2 t3) [k] v live t4 t5")
      assumptions("representationBound",s+".sourceBracket",s+".sourceAction")
      @lines.push("  have classified := carrier.from_simple.[@kind] mix o c br L n m zero d R model")
      @lines.push("  exact [@grade].classifiedBound mix o c br L.space n classified"+args)
      # Only smaller competitors need a realization. Allow a complex
      # defining action in type A even when no such real action fits.
      assumptions("smallBound",s+".sourceBracket",s+".sourceAction")
      @lines.push("  have lower := [@grade].abstractBound mix o c br L n D"+args)
      @lines.push("  by_contra miss")
      @lines.push("  obtain ⟨m,zero,d,R,dim,r,rep,frame,price⟩ := small lower (by omega)")
      @lines.push("  obtain ⟨cost,size⟩ | form := price")
      @lines.push("  · have rank := [@grade].linearBound mix o c br L m zero d R rep dim r frame size"+args)
      @lines.push("    have bound := [@grade].linearCost r n rank cost")
      @lines.push("    omega")
      @lines.push("  have model := pairing.model.[@kind] mix o c br L m zero d R rep n dim frame form")
      @lines.push("  exact miss ([@grade].representationBound mix o c br L n m zero d R model"+args+")")
      assumptions("factorBound",s+".sourceBracket",s+".sourceAction")
      @lines.push(mark+"L.space"+args)
      @lines.push("  exact factor.bound.[@kind] mix o br c L g zero b proj I n q m z0 d S J r lin hom Q e f h v t1 t2 t3 live t4 [k] t5 [@carrier] (by [branch]; constructor <;> rfl)")
      assumptions("rangeBound",s+".sourceBracket",s+".sourceAction")
      @lines.push("  have lower := [@grade].abstractBound mix o c br L n D"+args)
      @lines.push("  by_contra miss")
      @lines.push("  obtain ⟨g,zero,b,proj,I,q,kind⟩ := quotient lower (by omega)")
      @lines.push("  obtain ⟨span,frame,large⟩ | ⟨m,z0,d,S,J,r,lin,hom,Q⟩ := kind")
      @lines.push("  · have rank := factor.rank g zero proj I n q span frame")
      @lines.push("    omega")
      @lines.push("  have bound := [@grade].factorBound mix o c br L n g zero b proj I q m z0 d S J r lin hom Q"+args)
      @lines.push("  omega")
      @lines.push("-- [@grade] excludes [floor] to "+(@carrier-1).to_s+" assuming a classified complex quotient")
      assumptions("diagramBound",s+".sourceBracket",s+".sourceAction")
      @lines.push("  obtain ⟨B,P,p,Q,range⟩ := [@grade].simpleQuotient mix o c br L n D"+args)
      @lines.push(mark+"L.space"+args)
      @lines.push("  have bounds := cx.bound.[@kind] mix o c br L n B P p Q zero theory e f h v t1 t2 t3 live t4 [k] t5 [@carrier] (by [branch]; constructor <;> rfl)")
      @lines.push("  omega")
    if !bounds_only
      bound = root_floor()
      label = bound == @carrier ? "sharp simple" : "simple"
      @lines.push("-- [@grade] [label] dimension bound [bound] from the input embeddings")
      endpoint = k == 22 ? ["rootBound","minimumModel"] : ["rootBound"]
      if k == 16
        endpoint.push("reduction")
      endpoint.each -> (law)
        assumptions(law,s+".sourceBracket",s+".sourceAction")
        @lines.push("  obtain ⟨B,P,p,K,T,Q,R,C,central,system,analysis,liveForm⟩ := [@grade].cartanDecomposition mix o c br L n D"+args)
        @lines.push(mark+"L.space"+args)
        @lines.push("  have data := torus.read n B P Q.quotient K T R system central analysis")
        @lines.push("  have bounds := torus.lower.[@kind] mix o c br L n B P p Q data e f h v t1 t2 t3 live t4 [k] t5 [bound] factor.degree[k]")
        if law == "rootBound"
          @lines.push("  omega")
        elsif law == "reduction"
          @lines.push("  have band := torus.between n B P Q.quotient K T R system central analysis")
          @lines.push("  have gap := torus.between16.[@kind] mix o c br L n B P p Q band e f h v t1 t2 t3 live t4 t5")
          @lines.push("  by_cases big : 78 ≤ n")
          @lines.push("  · left; exact big")
          @lines.push("  have dim : cx.codim P n = 52 := by omega")
          @lines.push("  obtain ⟨r,l,m,U⟩ := analysis")
          @lines.push("  have model := torus.f4 n B P Q.quotient K T R system central r l m U dim")
          @lines.push("  right; exact ⟨B,P,p,Q,dim,model,f4.reject.[@kind] mix o c br L n B P p Q D dim e f h v t1 t2 t3 live t4 t5⟩")
          assumptions("restrictionBound",s+".sourceBracket",s+".sourceAction")
          @lines.push("  obtain big | ⟨B,P,p,Q,dim,model,bad⟩ := [@grade].reduction mix o c br L n D"+args)
          @lines.push("  · exact big")
          @lines.push("  exact False.elim (bad (restriction B P Q.quotient dim))")
        else
          # Equality forces the quotient to retain all 52 dimensions.
          @lines.push("  have dim : cx.codim P n = 52 := by omega")
          @lines.push("  obtain ⟨r,l,m,U⟩ := analysis")
          @lines.push("  exact ⟨B,P,p,Q,dim,torus.f4 n B P Q.quotient K T R system central r l m U dim⟩")

  # When one copy attains m+d, use the computed projector to prove
  # that the sum map has zero kernel. Faithfulness of H follows by
  # testing its action on the free matrix entries. Neither a splitting
  # of the ambient algebra nor duals for the two embeddings are inputs.
  -> independent_bound()
    h = @grade
    s = @name
    n = @d+3
    source_inputs("sourceBound")
    vs = @vars.join(",")
    tail = "(fun i : ℕ => x (i+3))"
    pair = "(mix 1 1 (H x) (X [tail]))"
    @lines.push("  apply rank.inject.[@kind] mix o c V n [n] D (fun x => [pair])")
    @lines.push("  · intro r u x y")
    @lines.push("    apply V.sep")
    @lines.push("    intro i")
    @lines.push("    simp only \[V.lin,ch,cx] <;> ring")
    @lines.push("  intro x dead t")
    @lines.push("  have hz : H x = o := by")
    @lines.push("    apply V.sep")
    @lines.push("    intro i")
    @lines.push("    have read : [h].project br H (c i) [pair] = c i (H x) := by")
    @lines.push("      simp only \[[h].project,right,V.lin,hh,hv,ch,cx]")
    @lines.push("      simp only \[[s].commute,[s].derive,[s].basis] <;> ring")
    @lines.push("    rw \[dead] at read")
    @lines.push("    rw \[← read]")
    @lines.push("    simp only \[[h].project,bo,V.zero] <;> ring")
    @lines.push("  have xz : X [tail] = o := by")
    @lines.push("    apply V.sep")
    @lines.push("    intro i")
    @lines.push("    have eq : c i [pair] = c i o := by rw \[dead]")
    @lines.push("    rw \[V.lin,hz,V.zero] at eq")
    @lines.push("    rw \[V.zero]")
    @lines.push("    linear_combination eq")
    @free.each_with_index -> (id,k)
      j = id%@d+1
      rel = "([s].derive x ([s].basis [j]))"
      @lines.push("  have h"+(k+1).to_s+" : x "+(k+1).to_s+" = 0 := by")
      @lines.push("    have eq : X [rel] = o := by rw \[← hv,hz,ob]")
      @lines.push("    obtain ⟨[vs]⟩ := kill [rel] eq")
      @lines.push("    rw \[← [s].independent"+(k+1).to_s+" x]")
      @lines.push("    exact v"+(id / @d+1).to_s)
    @lines.push("  obtain ⟨[vs]⟩ := kill [tail] xz")
    @lines.push("  norm_num at "+@vars.join(" "))
    @lines.push("  simp only \[[h].dot[n],h1,h2,h3,[vs]] <;> ring")
