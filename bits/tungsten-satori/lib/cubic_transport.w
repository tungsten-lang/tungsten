# Recover the marked sl2 generators in the polynomial's original
# stabilizer. A change of module basis B induces a *different* change
# of generator basis. Read B A B⁻¹ at the original free matrix entries,
# then check the whole action and bracket, not just these entries.
+ CubicTransport < CubicCertificate
  -> new(source,@g,@ty,@lines,frame)
    @name = source+"Stab"
    @grade = source+"Grade"
    @kind = @ty.name
    @field = @kind == "rat" ? "ℚ" : "ℝ"
    @vec = "ℕ → "+@field
    @original = frame.original
    @chart = frame.chart
    @generators = conjugate(@chart,frame.space)

  -> conjugate(chart,space)
    cols = [{},{},{}]
    @original.free.each_with_index -> (id,k)
      row = {}
      chart.rows[id / 4].each -> (i,q)
        4.times -> (j)
          r = chart.inverse[j][id%4]
          if r != nil
            poly_add_scaled!(row,space.matrix[4*i+j],q_mul(q,r))
      row.each -> (j,q) cols[j][k] = q
    RationalBasis.new(cols).solve()

  -> pairing(z,x,width)
    terms = []
    width.times -> (i)
      j = i+1
      terms.push("([z] [j])*([x] [j])")
    sum_tree(terms)

  -> emit()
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
    bilinear("sourceAction","p x",@original.action,axes("p",3)+axes("x",4))
    # Pairing with arbitrary coefficients gives one rewrite for every
    # linear coordinate of an embedding into an abstract Lie algebra.
    left = pairing("z","[s].sourceBracket ([s].generators p) ([s].generators q)",3)
    right = pairing("z","[s].generators ([s].commute p q)",3)
    identity("transportBracket","z p q",left+" = "+right,["generators","sourceBracket","commute"])
    left = pairing("z","[s].sourceAction ([s].generators p) ([s].forward x)",4)
    right = pairing("z","[s].forward ([s].derive p x)",4)
    identity("transportAction","z p x",left+" = "+right,["generators","forward","sourceAction","derive"])
    pullback("generators","pullGenerators",@generators)
    pullback("forward","pullForward",@chart)
    basis_bound()
    source_bound()

  -> pullback(label,dual,chart)
    n = chart.columns.size
    x = axes("x",n)
    vector(dual,"(x : [@vec]) ",chart.columns.map(-> (col) linear(col,x)))
    left = pairing("z","[@name].[label] x",n)
    right = pairing("[@name].[dual] z","x",n)
    identity(dual+"Law","z x",left+" = "+right,[label,dual])

  -> assumptions(law,b,r)
    @lines.push("+ [@grade].[law] (mix : [@field] → [@field] → α → α → α) (o : α) (c : ℕ → α → [@field]) (br : α → α → α)")
    @lines.push("    (L : sl2.Lie.[@kind] mix o c br) (n : ℕ) (D : sl2.Dimension.[@kind] mix o n)")
    if law == "basisBound"
      @lines.push("    (B R : ([@vec]) → ([@vec]) → [@vec])")
    @lines.push("    (A Z : ([@vec]) → α) (a z : ℕ → [@vec])")
    @lines.push("    (la : ∀ j p, c j (A p) = "+pairing("a j","p",3)+")")
    @lines.push("    (lz : ∀ j x, c j (Z x) = "+pairing("z j","x",4)+")")
    @lines.push("    (inj : ∀ x, Z x = o → x 1 = 0 ∧ x 2 = 0 ∧ x 3 = 0 ∧ x 4 = 0)")
    @lines.push("    (aa : ∀ p q, br (A p) (A q) = A ([b] p q))")
    @lines.push("    (az : ∀ p x, br (A p) (Z x) = Z ([r] p x))"+(law == "basisBound" ? "" : " : 14 ≤ n"))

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
