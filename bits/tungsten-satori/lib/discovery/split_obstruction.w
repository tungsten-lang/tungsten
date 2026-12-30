# Certify the absence of a nonzero split infinitesimal symmetry. The
# theorem quantifies over the original matrix entries, an arbitrary
# change of basis and its inverse. Neither the stabilizer calculation
# nor the sign of its trace form is assumed in the statement.
+ SplitObstruction < CubicCertificate
  -> new(@source,@g,@ty,@basis)
    @n = @g.dim
    @name = @source+"Obstruction"
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @space = @basis.original
    @lines = []

  -> entry(label,i,j)
    "("+label+" "+(i+1).to_s+" "+(j+1).to_s+")"

  -> product(left,right,i,j)
    terms = []
    @n.times -> (k) terms.push(entry(left,i,k)+"*"+entry(right,k,j))
    sum_tree(terms)

  # A centered difference isolates the coefficient of t in Q(x+t y).
  # In degrees three and four subtract the cubic contribution as well.
  -> difference()
    @x = []
    y = []
    @n.times -> (i)
      @x.push(@source == "x[i]" ? "u[i]" : "x[i]")
      y.push(@source == "y[i]" ? "v[i]" : "y[i]")
    values = []
    @scale = @basis.initial.degree == 2 ? 2 : 12
    steps = @scale == 2 ? [1,-1] : [1,-1,2,-2]
    steps.each -> (t)
      args = []
      @n.times -> (i) args.push("("+@x[i]+" + ([t])*"+y[i]+")")
      values.push(@source+" "+args.join(" "))
    expr = "("+values[0]+" - "+values[1]+")"
    if @scale == 12
      expr = "8*"+expr+" - ("+values[2]+" - "+values[3]+")"
    args = (@x+y).join(" ")
    @lines.push("-> [@name].diff ([args] : [@field]) : [@field] := "+expr)
    terms = []
    @basis.initial.gradient.each_with_index -> (p,i)
      terms.push("("+discovery_named_expression(p,@g.ctx,@ty,@x)+")*"+y[i])
    @lines.push("+ [@name].coefficient ([args] : [@field]) : [@name].diff [args] = [@scale]*"+sum_tree(terms))
    @lines.push("  simp only \[[@name].diff, [@source]] <;> ring")

  # Recover independent constraints by evaluating the actual input
  # derivative at small integer points. Elimination carries the linear
  # combination of evaluations needed to prove each pivot equation.
  -> sample(v)
    row = {}
    @basis.initial.gradient.each_with_index -> (p,i)
      value = Q_ZERO
      p.each -> (id,q)
        m = @g.ctx.monos[id]
        term = q
        j = 0
        while j < m.size
          a = v[m[j]-1] || Q_ZERO
          m[j+1].times -> (_) term = q_mul(term,a)
          j += 2
        value = q_add(value,term)
      if !q_zero?(value)
        v.each -> (j,c) row[i*@n+j] = q_mul(value,c)
    @sys.eliminate(row,v)
    @sys.pivots.size == @space.pivots.size

  -> evaluations()
    @sys = LinearConstraints.new()
    points = RationalDirections.new(@n)
    test = -> (v) sample(v)
    # Integer points of total degree at most d suffice for a degree d
    # polynomial. Stop as soon as the samples span the constraint rows.
    height = 1
    while @sys.pivots.size < @space.pivots.size && height <= @basis.initial.degree
      points.visit(height,test)
      height += 1
    if @sys.pivots.size != @space.pivots.size
      raise "incomplete derivative samples"
    @sys.samples.each_with_index -> (v,k)
      point = Array.new(@n,"0")
      v.each -> (i,q) point[i] = lit(q)
      @lines.push("  have s[k] := hyp "+point.join(" "))
    names = []
    @sys.pivots.each -> (id,pair)
      proof = []
      pair[1].each -> (k,q) proof.push(lit(q_div(q,[@scale,1]))+"*s[k]")
      rhs = linear(@space.matrix[id],@params)
      @lines.push("  have r[id] : "+@entries[id]+" = "+rhs+" := by linear_combination "+sum_tree(proof))
      names.push("r[id]")
    names

  -> matrix_hypothesis()
    images = []
    @entries = []
    trace = []
    @n.times -> (i)
      row = []
      @n.times -> (j)
        a = entry("p",i,j)
        @entries.push(a)
        row.push(a+"*"+@x[j])
        trace.push(a+"*"+entry("p",j,i))
      images.push(sum_tree(row))
    @params = @space.free.map(-> (id) @entries[id])
    @trace = sum_tree(trace)
    @hyp = "(hyp : ∀ "+@x.join(" ")+" : [@field], [@name].diff "+(@x+images).join(" ")+" = 0)"

  # In the original basis the free matrix entries are the parameters
  # of derive. Certify all remaining entries directly from the input.
  # In particular a rigid form forces every matrix entry to vanish.
  -> span_certificate()
    difference()
    matrix_hypothesis()
    label = @space.free.empty?() ? "rigid" : "span"
    rows = []
    proofs = []
    @space.pivots.each -> (id,_)
      rows.push(@entries[id]+" = "+linear(@space.matrix[id],@params))
      proofs.push("r[id]")
    @lines.push("+ [@name].[label] (p : ℕ → ℕ → [@field])")
    @lines.push("    "+@hyp+" : "+rows.join(" ∧ "))
    @lines.push("  simp only \[[@name].coefficient] at hyp")
    evaluations()
    @lines.push("  exact "+(proofs.size == 1 ? proofs[0] : "⟨"+proofs.join(",")+"⟩"))
    @lines.join("\n")

  -> nonpositive()
    matrix_hypothesis()
    @lines.push("+ [@name].nonpositive (p : ℕ → ℕ → [@field])")
    @lines.push("    "+@hyp+" : "+@trace+" ≤ 0")
    @lines.push("  simp only \[[@name].coefficient] at hyp")
    names = evaluations()
    squares = @basis.trace.squares.map -> (pair)
      lit(pair[0])+"*"+linear(pair[1],@params)+"^2"
    total = sum_tree(squares)
    @lines.push("  have bound : 0 ≤ "+total+" := by positivity")
    @lines.push("  have balance : "+@trace+" = -("+total+") := by")
    @lines.push("    rw \["+names.join(", ")+"]")
    @lines.push("    ring")
    @lines.push("  linarith")

  # H = PB - BW for diagonal W. Expand
  # tr(P²)-tr(W²) = tr((I-BC)P² + (PH+HW)C + (CB-I)W²).
  # Only the diagonal of CB is needed in the last term.
  -> no_split()
    w = axes("w",@n)
    norm = sum_tree(w.map(-> (x) x+"^2"))
    zero = w.map(-> (x) x+" = 0").join(" ∧ ")
    @lines.push("+ [@name].zeroWeights (w : ℕ → [@field]) (h : "+norm+" = 0) : "+zero)
    @lines.push("  nlinarith")
    @lines.push("+ [@name].noSplit (p b c : ℕ → ℕ → [@field]) (w : ℕ → [@field])")
    @lines.push("    "+@hyp)
    proof = []
    @n.times -> (i)
      @n.times -> (j)
        eigen = product("p","b",i,j)+" = "+entry("b",i,j)+"*"+w[j]
        @lines.push("    (e[i][j] : "+eigen+")")
        @lines.push("    (a[i][j] : "+product("b","c",i,j)+" = "+(i == j ? "1" : "0")+")")
        proof.push("("+product("c","p",j,i)+" + "+w[j]+"*"+entry("c",j,i)+")*e[i][j]")
        proof.push("(-"+product("p","p",j,i)+")*a[i][j]")
      @lines.push("    (d[i] : "+product("c","b",i,i)+" = 1)")
      proof.push(w[i]+"^2*d[i]")
    @lines.push("    : "+zero)
    @lines.push("  apply [@name].zeroWeights w")
    @lines.push("  have bound := [@name].nonpositive p hyp")
    @lines.push("  have lower : 0 ≤ "+norm+" := by positivity")
    @lines.push("  have same : "+@trace+" = "+norm+" := by")
    @lines.push("    linear_combination "+sum_tree(proof))
    @lines.push("  linarith")

  -> emit()
    if @basis.trace.squares == nil
      return nil
    @lines.push("-- [@name] no nonzero split symmetry, free "+@space.free.size.to_s+" squares "+@basis.trace.squares.size.to_s)
    difference()
    nonpositive()
    no_split()
    @lines.join("\n")

# Work on elementary wedges for one copy and on all ordered pairs
# between different copies. Keep the row operations for proof replay.
+ BilinearMapKernel < LinearConstraints
  ro :width

  -> new(square,m,adjoint,@ordered = false)
    init_constraints()
    @n = square.d
    # A scalar target has trivial action. It also represents any one
    # coordinate of an arbitrary trivial auxiliary representation.
    @width = adjoint == :scalar ? 1 : (adjoint ? m : @n)
    # TODO(interpreter): break in Integer.times escapes as __SIGNAL__
    # (uncaught :w_break on Ruby). Keep the rank test in the loop guard.
    a = 0
    while a < m && !full?()
      op = square.action(a)
      out = adjoint == :scalar ? [] : (adjoint ? square.adjoint(a) : op)
      @n.times -> (i)
        j = @ordered ? 0 : i+1
        while j < @n && !full?()
          @width.times -> (k)
            row = {}
            out.each_with_index -> (col,l)
              if col[k] != nil
                row[(i*@n+j)*@width+l] = col[k]
            op[i].each -> (l,q) subtract!(row,l,j,k,q)
            op[j].each -> (l,q) subtract!(row,i,l,k,q)
            eliminate(row,[a,i,j,k])
          j += 1
      a += 1

  -> subtract!(row,i,j,k,q)
    if @ordered || i < j
      poly_add_scaled!(row,{(i*@n+j)*@width+k => q},Q_NEG_ONE)
    elsif i > j
      poly_add_scaled!(row,{(j*@n+i)*@width+k => q},Q_ONE)

  -> full?()
    @pivots.size == (@ordered ? @n*@n : @n*(@n-1)/2)*@width

-> alternating_obstruction(square,m)
  [:vector,:adjoint].each -> (target)
    if square.channels[target].any?(-> (p) p.part.sign == -1)
      return nil
  maps = []
  [false,true].each -> (adjoint)
    kernel = BilinearMapKernel.new(square,m,adjoint)
    if !kernel.full?()
      return nil
    maps.push(kernel)
  maps

# The old algebra has at most m slots and the auxiliary matrices act
# faithfully on the r-dimensional copy space. This argument also
# permits arbitrary module-valued brackets between the copies.
-> copy_bound(name,m,d,target,count)
  last = count-1
  bound = last*last
  lines = ["+ [name].minimum (r a : ℕ) (cap : a ≤ r*r) (need : [target] ≤ [m]+[d]*r+a) : [count] ≤ r"]
  lines.push("  by_contra h")
  lines.push("  have bound : r ≤ [last] := by omega")
  lines.push("  have sq : r*r ≤ [bound] := by nlinarith")
  lines.push("  omega")
  lines.join("\n")

+ CopyObstruction < ExtensionCertificate
  -> new(@source,@g,@ty,@frame)
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @vec = "ℕ → "+@field
    @lines = []

  -> wedge()
    terms = []
    @n.times -> (i)
      a = i+1
      b = a+1
      while b <= @n
        terms.push("f [a] [b] k*(x [a]*y [b] - x [b]*y [a])")
        b += 1
    @coeff = "(f : ℕ → ℕ → [@vec])"
    @lines.push("-> [@name].wedge [@coeff] (x y : [@vec]) (k : ℕ) : [@field] := "+sum_tree(terms))

  # Pairing against arbitrary z proves every output coordinate at once.
  -> statement(width,action,f,prefix,op = "wedge",copies = false,total = false)
    h = @name
    binder = copies ? "∀ a b e : ℕ, " : ""
    if total
      binder = "∀ a < r, ∀ b < r, "
    inputs = total ? "(x a) (y b)" : "x y"
    terms = []
    names = []
    width.times -> (k)
      l = k+1
      rhs = "[h].[op] [f] ([h].derive p u) v [l] + [h].[op] [f] u ([h].derive p v) [l]"
      @lines.push("    ([prefix][k] : [binder]∀ p u v : [@vec], [h].[action] p ([h].[op] [f] u v) [l] = "+rhs+")")
      terms.push("z [l]*([h].[op] [f] [inputs] [l])")
      names.push(prefix+k.to_s)
    expr = sum_tree(terms)
    if total
      expr = "(∑ a < r, ∑ b < r, "+expr+")"
    [expr+" = 0",names.join(" ")]

  -> vanish(sys,label,action,op = "wedge")
    h = @name
    @lines.push("-- [h] [label] rank "+sys.pivots.size.to_s)
    if action == nil
      @lines.push("+ [h].[label] [@coeff] (x y : [@vec]) (j : ℕ)")
      @lines.push("    (h0 : ∀ p u v : [@vec], 0 = [h].wedge f ([h].derive p u) v j + [h].wedge f u ([h].derive p v) j)")
      @lines.push("    : [h].wedge f x y j = 0")
    else
      @lines.push("+ [h].[label] [@coeff] (x y z : [@vec])")
      result = statement(sys.width,action,"f","h",op)
      @lines.push("    : "+result[0])
    defs = [h+"."+op,h+".derive",h+".basis"]
    if action == "commute"
      defs.push(h+".commute")
    sys.samples.each_with_index -> (sample,k)
      args = sample[0...3].map(-> (a) "([h].basis "+(a+1).to_s+")")
      @lines.push("  have s[k] := h"+sample[3].to_s+" "+args.join(" "))
      @lines.push("  simp only \["+defs.join(", ")+"] at s[k]")
    rules = [h+"."+op]
    sys.pivots.each -> (id,pair)
      i = id / sys.width / @n+1
      j = id / sys.width % @n+1
      k = action == nil ? "j" : (id % sys.width+1).to_s
      proof = []
      pair[1].each -> (key,q) proof.push(lit(q)+"*s[key]")
      @lines.push("  have r[id] : f [i] [j] [k] = 0 := by linear_combination "+sum_tree(proof))
      rules.push("r[id]")
    @lines.push("  simp only \["+rules.join(", ")+"] <;> ring")

  -> minimum_law(witness)
    @lines = []
    h = @name
    grade = @source+"Grade"
    @lines.push("+ [grade].minimum (f g : ℕ → ℕ → [@vec]) (x y z : [@vec])")
    v = statement(@n,"derive","f","h")
    a = statement(@m,"commute","g","e")
    @lines.push("    : "+v[0]+" ∧ "+a[0]+" ∧ "+witness)
    @lines.push("  exact ⟨[h].noVector f x y z "+v[1]+", [h].noAdjoint g x y z "+a[1]+", [grade].nonzero⟩")
    @lines.join("\n")

  # If every block is H-stable, a single absent projected output
  # excludes a three-output bracket. An ordered kernel covers every
  # pair of copies, including distinct inputs with no flip symmetry.
  -> missing_output(square,ordered,standalone,absent = nil)
    prepare()
    [false,true].each -> (adj)
      if absent != nil && absent[0] != adj
        next
      sys = absent == nil ? BilinearMapKernel.new(square,@m,adj,ordered) : absent[1]
      if !sys.full?()
        next
      if standalone
        stabilizer()
        @lines.push(SplitObstruction.new(@source,@g,@ty,@frame).span_certificate())
      if adj && standalone
        commutator_laws()
      label = adj ? "Adjoint" : "Vector"
      action = adj ? "commute" : "derive"
      if ordered
        bilinear_map()
        vanish(sys,"noOrdered"+label,action,"bilin")
        all_copies(sys.width,action,"noOrdered"+label)
        from_jacobi(sys.width,action,"noOrdered"+label,true)
      else
        wedge()
        vanish(sys,"no"+label,action)
        from_jacobi(sys.width,action,"no"+label,false)
      return @lines.join("\n")
    nil

  # A family indexed by the two input copies and the output copy.
  # Only ask for equations on actual copies. The output projection is
  # fixed, and the two input indices vary independently over the range.
  -> all_copies(width,action,label)
    h = @name
    @lines.push("+ [h].sumZero (f : [@vec]) (n : ℕ) (h : ∀ i < n, f i = 0) : (∑ i < n, f i) = 0")
    @lines.push("  induction n with n ih")
    @lines.push("  · rfl")
    @lines.push("  · have step : (∑ i < succ n, f i) = (∑ i < n, f i) + f n := by rfl")
    @lines.push("    have prev : ∀ i < n, f i = 0 := by")
    @lines.push("      intro i hi")
    @lines.push("      apply h")
    @lines.push("      omega")
    @lines.push("    have last : f n = 0 := by")
    @lines.push("      apply h")
    @lines.push("      omega")
    @lines.push("    rw \[step,ih prev,last]")
    @lines.push("    ring")
    @lines.push("+ [h].noCopies (r e : ℕ) (f : ℕ → ℕ → ℕ → ℕ → ℕ → [@vec]) (x y : ℕ → [@vec]) (z : [@vec])")
    out = statement(width,action,"(f a b e)","h","bilin",true,true)
    @lines.push("    : "+out[0])
    @lines.push("  apply [h].sumZero")
    @lines.push("  intro a ha")
    @lines.push("  apply [h].sumZero")
    @lines.push("  intro b hb")
    args = []
    width.times -> (k) args.push("(h[k] a ha b hb)")
    @lines.push("  exact [h].[label] (f a b e) (x a) (y b) z "+args.join(" "))

  # Derive the equations used by the rank test in an arbitrary carrier.
  # Only the selected output is coordinatized. The ambient dimension,
  # the other summands and all their brackets are left unspecified.
  -> from_jacobi(width,action,label,ordered)
    h = @name
    laws = "(br : α → α → α) (neg : α → α) (out : α → [@vec])\n"+
      "    (skew : ∀ x y, br x y = neg (br y x))\n"+
      "    (sign : ∀ x k, out (neg x) k = -out x k)\n"+
      "    (flip : ∀ x y k, out (br (neg x) y) k = -out (br x y) k)\n"+
      "    (jac : ∀ x y z k, out (br (br x y) z) k + out (br (br y z) x) k + out (br (br z x) y) k = 0)"
    @lines.push("+ [h].derivation [laws]")
    @lines.push("    (p x y : α) (k : ℕ) : out (br p (br x y)) k = out (br (br p x) y) k + out (br x (br p y)) k")
    @lines.push("  auto")
    @lines.push("+ [h].fromJacobi [laws] (lift : ([@vec]) → α)")
    if ordered
      @lines.push("    (r : ℕ) (l : ℕ → ([@vec]) → α) (f : ℕ → ℕ → ℕ → ℕ → [@vec]) (x y : ℕ → [@vec]) (z : [@vec])")
      @lines.push("    (act : ∀ i < r, ∀ p u, br (lift p) (l i u) = l i ([h].derive p u))")
      @lines.push("    (expand : ∀ i < r, ∀ j < r, ∀ u v, out (br (l i u) (l j v)) = [h].bilin (f i j) u v)")
    else
      @lines.push("    (l : ([@vec]) → α) [@coeff] (x y z : [@vec])")
      @lines.push("    (act : ∀ p u, br (lift p) (l u) = l ([h].derive p u))")
      @lines.push("    (expand : ∀ u v, out (br (l u) (l v)) = [h].wedge f u v)")
    @lines.push("    (proj : ∀ p w, out (br (lift p) w) = [h].[action] p (out w)) :")
    terms = []
    value = ordered ? "out (br (l i (x i)) (l j (y j)))" : "out (br (l x) (l y))"
    width.times -> (k) terms.push("z "+(k+1).to_s+"*("+value+" "+(k+1).to_s+")")
    expr = sum_tree(terms)
    if ordered
      @lines.push("    (∑ i < r, ∑ j < r, "+expr+") = 0")
      @lines.push("  apply [h].sumZero")
      @lines.push("  intro i hi")
      @lines.push("  apply [h].sumZero")
      @lines.push("  intro j hj")
      @lines.push("  rw \[expand i hi j hj]")
    else
      @lines.push("    "+expr+" = 0")
      @lines.push("  rw \[expand]")
    inputs = ordered ? "(l i u) (l j v)" : "(l u) (l v)"
    rules = ordered ? "act i hi, act j hj, expand i hi j hj" : "act, expand"
    @lines.push("  apply [h].[label]")
    width.times -> (k)
      @lines.push("  · intro p u v")
      @lines.push("    have step := [h].derivation br neg out skew sign flip jac (lift p) [inputs] "+(k+1).to_s)
      @lines.push("    simp only \[proj, [rules]] at step")
      @lines.push("    exact step")

  # H = [H,H] and V = [H,V] imply that a functional annihilating
  # the H-action on either summand vanishes. This applies to pairing
  # against any auxiliary vector commuting with H.
  -> generated(square,adjoint)
    width = adjoint ? @m : @n
    span = LinearConstraints.new()
    @m.times -> (k)
      cols = adjoint ? square.adjoint(k) : square.action(k)
      cols.each_with_index -> (col,j)
        if span.pivots.size < width && !col.empty?()
          span.eliminate(col.dup(),[k+1,j+1])
    if span.pivots.size < width
      return false
    h = @name
    op = adjoint ? "commute" : "derive"
    label = adjoint ? "perfect" : "generated"
    terms = []
    zero = []
    width.times -> (k)
      i = k+1
      terms.push("z [i]*[h].[op] p u [i]")
      zero.push("z [i] = 0")
    @lines.push("+ [h].[label] (z : [@vec]) (kill : ∀ p u, "+sum_tree(terms)+" = 0) : "+zero.join(" ∧ "))
    span.samples.each_with_index -> (pair,k)
      @lines.push("  have v[k] := kill ([h].basis "+pair[0].to_s+") ([h].basis "+pair[1].to_s+")")
      @lines.push("  simp only \[[h].[op], [h].basis] at v[k]")
    names = []
    width.times -> (k)
      parts = []
      span.pivots[k][1].each -> (j,q) parts.push(lit(q)+"*v[j]")
      @lines.push("  have r[k] : z "+(k+1).to_s+" = 0 := by linear_combination "+sum_tree(parts))
      names.push("r[k]")
    @lines.push("  exact ⟨"+names.join(", ")+"⟩")
    true

  # At a split Cartan element, ad acts on H and two copies of V
  # and vanishes on the commuting auxiliary summand. Compute the
  # trace of its square from the action itself, in the input basis.
  -> trace_square()
    h = @name
    p = "([h].h ([h].basis 1))"
    blocks = []
    ["commute","derive"].each -> (op)
      width = op == "commute" ? @m : @n
      terms = []
      width.times -> (k)
        i = k+1
        terms.push("[h].[op] [p] ([h].[op] [p] ([h].basis [i])) [i]")
      blocks.push(sum_tree(terms))
    @lines.push("-> [h].twoTrace : [@field] := "+blocks[0]+" + 2*"+blocks[1])
    @lines.push("+ [h].traceNonzero : [h].twoTrace ≠ 0")
    @lines.push("  simp only \[[h].twoTrace, [h].basis, [h].h, [h].commute, [h].derive] <;> norm_num")

  # Project Jacobi with a stabilizer input onto any auxiliary
  # coordinate. If the alternating scalar kernel is zero, no such
  # bracket has active auxiliary output on a single copy.
  -> no_scalar(square,simple = false)
    prepare()
    sys = BilinearMapKernel.new(square,@m,:scalar)
    if !sys.full?()
      return nil
    wedge()
    vanish(sys,"noScalar",nil)
    if simple
      if !generated(square,true) || !generated(square,false)
        return nil
      trace_square()
    @lines.join("\n")

  # On a single copy a faithful auxiliary action takes values in
  # End(W) = the scalars. Project Jacobi onto three module coordinates.
  # For input basis vectors i,j choose a third coordinate k. Once the
  # module and stabilizer maps vanish, only the scalar on i,j survives.
  -> auxiliary_obstruction()
    h = @name
    @lines.push("-> [h].cycleOne (f g a : ℕ → ℕ → [@vec]) (u v w : [@vec]) (k : ℕ) : [@field] :=")
    @lines.push("    [h].wedge f ([h].wedge f u v) w k + [h].derive ([h].wedge g u v) w k + [h].wedge a u v 1*w k")
    @lines.push("+ [h].noAuxiliary (f g a : ℕ → ℕ → [@vec]) (x y : [@vec])")
    vector = statement(@n,"derive","f","h")
    adjoint = statement(@m,"commute","g","e")
    3.times -> (idx)
      k = idx+1
      @lines.push("    (j[k] : ∀ u v w : [@vec], [h].cycleOne f g a u v w [k] + [h].cycleOne f g a v w u [k] + [h].cycleOne f g a w u v [k] = 0)")
    @lines.push("    : [h].wedge a x y 1 = 0")
    rules = [h+".cycleOne",h+".derive"]
    [["f","noVector",3,vector[1]],["g","noAdjoint",@m,adjoint[1]]].each -> (entry)
      op = entry[0]
      law = entry[1]
      entry[2].times -> (i)
        k = i+1
        rules.push("[op][k]")
        @lines.push("  have [op][k] : ∀ s t : [@vec], [h].wedge [op] s t [k] = 0 := by")
        @lines.push("    intro s t")
        @lines.push("    have zero := [h].[law] [op] s t ([h].basis [k]) "+entry[3])
        @lines.push("    simp only \[[h].basis] at zero")
        @lines.push("    linear_combination zero")
    entries = [h+".wedge"]
    @n.times -> (i)
      x = i+1
      y = x+1
      while y <= @n
        k = 1
        while k == x || k == y
          k += 1
        entries.push("a[x][y]")
        @lines.push("  have a[x][y] : a [x] [y] 1 = 0 := by")
        @lines.push("    have step := j[k] ([h].basis [x]) ([h].basis [y]) ([h].basis [k])")
        @lines.push("    simp only \["+rules.join(", ")+"] at step")
        @lines.push("    simp only \[[h].wedge, [h].basis] at step")
        @lines.push("    linear_combination step")
        y += 1
    @lines.push("  simp only \["+entries.join(", ")+"] <;> ring")

  -> prepare()
    @grammar = @frame.mod
    @space = @frame.space
    representation(@source+"Stab",@grammar.n,@space.free.size,@frame.system)

  -> capacity(target,limit)
    if @frame == nil
      return nil
    prepare()
    if target <= @m+limit*(@n+limit)
      return nil
    stabilizer()
    @lines.push(copy_bound(@name,@m,@n,target,limit+1))
    @lines.join("\n")

  -> single(square,standalone)
    prepare()
    maps = alternating_obstruction(square,@space.free.size)
    if maps == nil
      return nil
    if standalone
      stabilizer()
      tensor_laws(square)
    commutator_laws()
    wedge()
    vanish(maps[0],"noVector","derive")
    vanish(maps[1],"noAdjoint","commute")
    if @n >= 3
      auxiliary_obstruction()
    @lines.join("\n")

  # Print the actual normalized tensors used in the parity search.
  -> tensors(lie)
    h = @name
    rows = []
    @m.times -> (_) rows.push([])
    terms = []
    @n.times -> (i)
      @n.times -> (j)
        v = "*x "+(i+1).to_s+"*y "+(j+1).to_s
        lie.product(i,j).each -> (k,q) rows[k].push(lit(q)+v)
        if lie.omega[i][j] != nil
          terms.push(lit(lie.omega[i][j])+v)
    vector("moment","(x y : [@vec]) ",rows.map(-> (row) sum_tree(row)))
    scalar("pair","x y",sum_tree(terms))
    identity("pairInvariant","p x y","[h].pair ([h].derive p x) y + [h].pair x ([h].derive p y) = 0",["pair","derive"])
    sign = lie.square.targets[:scalar].sign
    identity("pairFlip","x y","[h].pair y x = ([sign])*[h].pair x y",["pair"])
    sign = lie.square.targets[:adjoint].sign
    commutator_laws()
    @m.times -> (k)
      i = k+1
      identity("momentFlip[i]","x y","[h].moment y x [i] = ([sign])*[h].moment x y [i]",["moment"])
      lhs = "[h].commute p ([h].moment x y) [i]"
      rhs = "[h].moment ([h].derive p x) y [i] + [h].moment x ([h].derive p y) [i]"
      identity("momentEquiv[i]","p x y",lhs+" = "+rhs,["commute","moment","derive"])

  -> isolate(sys,pair,vectors)
    h = @name
    t = pair ? "t" : "0"
    params = pair ? "s t u v w" : "s u v w"
    coeffs = ""
    args = ""
    terms = []
    defs = ["cycle","pair","moment","basis","derive"]
    if !vectors.empty?()
      # Linearize the nested vector output. For each ordered pair
      # of projections allow an independent coefficient in each
      # cyclic term, including every sum over intermediate copies.
      coeffs = " (f g l : ℕ → ℕ → [@field])"
      args = " f g l"
      vectors.each_with_index -> (channel,i)
        label = "vector"+(i+1).to_s
        projection(channel,vectors,label)
        defs.push(label)
      [["f","x y","z"],["g","y z","x"],["l","z x","y"]].each -> (triple)
        vectors.size.times -> (a)
          inner = a+1
          vectors.size.times -> (b)
            outer = b+1
            terms.push(triple[0]+" [inner] [outer]*[h].vector[outer] ([h].vector[inner] "+triple[1]+") "+triple[2]+" i")
    @lines.push("-> [h].cycle (s t u v w : [@field])[coeffs] (x y z : [@vec]) (i : ℕ) : [@field] :=")
    @lines.push("    s*[h].derive ([h].moment x y) z i + t*[h].derive ([h].moment y z) x i +")
    @lines.push("    u*[h].pair x y*z i + v*[h].pair y z*x i + w*[h].pair z x*y i")
    if !terms.empty?()
      @lines.push("    + "+sum_tree(terms))
    @lines.push("+ [h].isolate ([params] : [@field])[coeffs]")
    @lines.push("    (hyp : ∀ x y z : [@vec], ∀ i : ℕ, [h].cycle s [t] u v w[args] x y z i = 0) : s = 0")
    rules = defs.map(-> (defn) h+"."+defn).join(", ")
    proof = []
    sys.relation.each -> (key,q)
      sample = sys.samples[key]
      args = sample[0...3].map(-> (a) "([h].basis "+(a+1).to_s+")")
      @lines.push("  have e[key] := hyp "+args.join(" ")+" "+(sample[3]+1).to_s)
      @lines.push("  simp only \[[rules]] at e[key]")
      proof.push(lit(q)+"*e[key]")
    @lines.push("  linear_combination "+sum_tree(proof))

  # Allow an arbitrary V-valued output in each copy, even when the
  # two arguments come from different copies. Only the first n slots
  # of a map are part of V, so extend by zero at all other indices.
  -> bilinear_map()
    h = @name
    @coeff = "(f : ℕ → ℕ → [@vec])"
    terms = []
    output = []
    @n.times -> (i)
      a = i+1
      @n.times -> (j)
        b = j+1
        terms.push("f [a] [b] k*x [a]*y [b]")
      output.push("([h].basis k [a])*([h].bilin f x y [a])")
    @lines.push("-> [h].bilin [@coeff] (x y : [@vec]) (k : ℕ) : [@field] := "+sum_tree(terms))
    output

  -> mixed_maps(sys,copies)
    h = @name
    output = bilinear_map()
    @lines.push("-> [h].lift [@coeff] (x y : [@vec]) (k : ℕ) : [@field] := "+sum_tree(output))
    vanish(sys,"noOrdered","derive","bilin")
    terms = []
    copies.times -> (j)
      d = j+1
      terms.push("[h].lift (f [d] c e) ([h].lift (f a b [d]) x y) z k")
    @lines.push("-> [h].nested [@family] (a b c e : ℕ) (x y z : [@vec]) (k : ℕ) : [@field] := "+sum_tree(terms))

  # Each hypothesis is exactly the c component of a Jacobi triple.
  # Pick a fresh copy if possible. For two copies and a != b use c=a.
  -> exclude(copies,mode)
    h = @name
    label = mode == :parity ? "noParity" : "noMixed"
    params = mode == :parity ? "" : " "+@family
    @lines.push("+ [h].[label][copies] (p : ℕ → ℕ → [@field]) (r : ℕ → ℕ → ℕ → ℕ → [@field])[params]")
    if mode == :ordered
      statement(@n,"derive","(f a b e)","h","bilin",true)
    vanish = []
    proofs = []
    copies.times -> (i)
      copies.times -> (j)
        a = i+1
        b = j+1
        c = 1
        while c == b || (c == a && copies > 2)
          c += 1
        t = c == a ? "(p [b] [c])" : "0"
        aux = "(r [a] [b] [c] [c]) (r [b] [c] [c] [a]) (r [c] [a] [c] [b])"
        if mode == :projected
          aux += " (f [a] [b] [c] [c]) (f [b] [c] [a] [c]) (f [c] [a] [b] [c])"
        args = "(p [a] [b]) [t] "+aux
        extra = ""
        if mode == :ordered
          extra = " + [h].nested f [a] [b] [c] [c] x y z k + [h].nested f [b] [c] [a] [c] y z x k + [h].nested f [c] [a] [b] [c] z x y k"
        hyp = copies < 10 ? "j[a][b]" : "j[a]_[b]"
        @lines.push("    ([hyp] : ∀ x y z : [@vec], ∀ k : ℕ, [h].cycle [args] x y z k[extra] = 0)")
        vanish.push("p [a] [b] = 0")
        if copies > 2
          args = "(p [a] [b]) "+aux
        proofs.push(mode == :ordered ? hyp : "[h].isolate [args] [hyp]")
    @lines.push("    : "+vanish.join(" ∧ "))
    if mode == :ordered
      args = []
      @n.times -> (i) args.push("(h[i] a b e)")
      @lines.push("  have clean : ∀ a b e : ℕ, ∀ x y : [@vec], ∀ k : ℕ, [h].lift (f a b e) x y k = 0 := by")
      @lines.push("    intro a b e x y k")
      @lines.push("    simp only \[[h].lift]")
      @lines.push("    exact [h].noOrdered (f a b e) x y ([h].basis k) "+args.join(" "))
      @lines.push("  apply [h].noParity[copies] p r")
      proofs.each -> (hyp)
        @lines.push("  · intro x y z k")
        @lines.push("    have step := [hyp] x y z k")
        @lines.push("    simp only \[[h].nested, clean] at step")
        @lines.push("    linear_combination step")
    else
      @lines.push("  exact ⟨"+proofs.join(", ")+"⟩")

  -> emit(copies,mixed = false)
    if @frame == nil
      return nil
    if copies == 1
      return single(TensorSquare.new(@frame.system,@g.ctx).decompose().verify(),true)
    prepare()
    lie = GradedLieAlgebra.new(@grammar,@frame.system,@g.ctx)
    if !lie.projections() || lie.omega == nil
      return nil
    vectors = mixed ? lie.square.channels[:vector] : []
    sys = CopyJacobi.new(lie,@n,copies == 2,vectors)
    if sys.relation == nil
      return nil
    stabilizer()
    tensor_laws(lie.square)
    tensors(lie)
    @family = "(f : ℕ → ℕ → ℕ → ℕ → ℕ → [@vec])"
    isolate(sys,copies == 2,vectors)
    exclude(copies,vectors.empty?() ? :parity : :projected)
    if mixed && vectors.empty?()
      ordered = BilinearMapKernel.new(lie.square,@m,false,true)
      if !ordered.full?()
        return nil
      mixed_maps(ordered,copies)
      exclude(copies,:ordered)
    @lines.join("\n")

# Project Jacobi on (x_a,y_b,z_c) onto copy c with c != b. The
# third moment lands in b and drops out. The second moment survives
# only when c = a, which is unavoidable for two different copies in
# dimension two. Allow the three auxiliary entries to be arbitrary.
# A pivot isolating C_ab therefore rules out every auxiliary support.
+ CopyJacobi < LinearConstraints
  ro :relation

  -> new(lie,n,pair,vectors = [])
    init_constraints()
    @relation = nil
    omega = lie.omega
    i = 0
    while i < n && @relation == nil
      j = 0
      while j < n && @relation == nil
        k = 0
        while k < n && @relation == nil
          left = lie.apply(lie.product(i,j),k)
          right = pair ? lie.apply(lie.product(j,k),i) : {}
          extra = nil
          if !vectors.empty?()
            extra = []
            [[i,j,k],[j,k,i],[k,i,j]].each -> (abc)
              vectors.each -> (inner)
                vectors.each -> (outer)
                  col = {}
                  inner.values[abc[0]*n+abc[1]].each -> (l,q)
                    poly_add_scaled!(col,outer.values[l*n+abc[2]],q)
                  extra.push(col)
          n.times -> (r)
            if @relation == nil
              row = {}
              if left[r] != nil
                row[0] = left[r]
              if right[r] != nil
                row[1] = right[r]
              if r == k && omega[i][j] != nil
                row[2] = omega[i][j]
              if r == i && omega[j][k] != nil
                row[3] = omega[j][k]
              if r == j && omega[k][i] != nil
                row[4] = omega[k][i]
              if extra != nil
                extra.each_with_index -> (col,v)
                  if col[r] != nil
                    row[5+v] = col[r]
              if !row.empty?()
                eliminate(row,[i,j,k,r])
                if @pivots[0] != nil && @pivots[0][0].size == 1
                  @relation = @pivots[0][1]
          k += 1
        j += 1
      i += 1
