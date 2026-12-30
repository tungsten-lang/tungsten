# Find the coefficients of the degree-three characteristic identity
# using only the Jordan multiplication table and its unit.
+ CubicInvariants
  ro :trace, :second, :det, :sharp, :tensor, :pair, :n

  -> new(@algebra, @g)
    @n = @algebra.n
    @ctx = @g.ctx
    @x = @g.vars(@n)

  -> product(x, y)
    result = @g.zero(@n)
    @n.times -> (i)
      @n.times -> (j)
        row = @algebra.terms(i,j)
        if !row.empty?()
          term = poly_mul(x[i], y[j], @ctx)
          row.each -> (k, q) poly_add_scaled!(result[k], term, q)
    result

  -> minor(v, i, j)
    out = poly_mul(v[i], @x[j], @ctx)
    poly_add_scaled!(out, poly_mul(v[j], @x[i], @ctx), Q_NEG_ONE)

  # Delete one factor from an interned monomial without mutating it.
  -> remove_axis(id, i)
    m = @ctx.monos[id]
    j = 0
    while j < m.size
      if m[j] == i+1
        v = m.dup()
        if v[j+1] > 1
          v[j+1] -= 1
        else
          v = m[0...j] + m[j+2...m.size]
        return @ctx.intern_mono(v)
      j += 2
    raise "form: inexact characteristic division"

  -> discover()
    square = product(@x,@x)
    cube = product(square,@x)
    # Eliminate the unit and the unknown quadratic S with a minor
    # on two off-diagonal coordinates. Solve for all n trace weights.
    off = []
    @n.times -> (i)
      if @algebra.unit[i] == nil
        off.push(i)
    if off.size < 2
      raise "form: missing off-diagonal coordinates"
    i = off[0]
    j = off[1]
    divisor = minor(square,i,j)
    columns = @x.map -> (v) poly_mul(divisor,v,@ctx)
    columns.push(minor(cube,i,j))
    weights = SparseConstraints.new().relation(columns)
    @trace = {}
    weights.each_with_index -> (q,k) poly_add_scaled!(@trace,@x[k],q)
    residue = poly_mul(@trace,square[i],@ctx)
    poly_add_scaled!(residue,cube[i],Q_NEG_ONE)
    @second = {}
    residue.each -> (id,q) @second[remove_axis(id,i)] = q

    @sharp = []
    @det = nil
    @n.times -> (k)
      adj = square[k].dup()
      poly_add_scaled!(adj,poly_mul(@trace,@x[k],@ctx),Q_NEG_ONE)
      unit = @algebra.unit[k]
      if unit != nil
        poly_add_scaled!(adj,@second,unit)
      @sharp.push(adj)
      residual = cube[k].dup()
      poly_add_scaled!(residual,poly_mul(@trace,square[k],@ctx),Q_NEG_ONE)
      poly_add_scaled!(residual,poly_mul(@second,@x[k],@ctx),Q_ONE)
      if unit != nil
        if @det == nil
          @det = poly_scale(residual,q_div(Q_ONE,unit)).dup()
        poly_add_scaled!(residual,@det,q_neg(unit))
      if !residual.empty?()
        raise "form: characteristic identity failed"
    if @det == nil || @det.empty?()
      raise "form: degenerate determinant"
    @pair = {}
    @algebra.polynomials(@ctx).each_with_index -> (p,k) poly_add_scaled!(@pair,p,weights[k])
    if @pair.empty?()
      raise "form: degenerate trace pairing"
    @tensor = CubicPolar.new(@n,@ctx,@det)
    self

  -> cross()
    out = @g.zero(@n)
    @sharp.each_with_index -> (poly,k)
      poly.each -> (id,q)
        m = @ctx.monos[id]
        i = m[0]
        j = m[m.size-2]
        a = @ctx.intern_mono([i,1,@n+j,1])
        b = @ctx.intern_mono([j,1,@n+i,1])
        poly_add_scaled!(out[k],{a => q},Q_ONE)
        poly_add_scaled!(out[k],{b => q},Q_ONE)
    out

  # Transpose the matrix in the monomial coordinates of the action.
  -> dual_action(space)
    rows = @g.zero(@n)
    space.matrix.each_with_index -> (row, id)
      space.outer!(rows[id % @n],row,{id / @n => Q_ONE},Q_NEG_ONE)
    rows

# The full third derivative is a symmetric tensor. Store its first
# two slots as inputs and its third as a covector. Repeated factors
# contribute once for every permutation of their positions.
+ CubicPolar < SparseAlgebra
  -> new(@n, ctx, det)
    @rows = []
    (@n*@n).times -> (_) @rows.push({})
    det.each -> (id, q)
      m = ctx.monos[id]
      axes = []
      j = 0
      while j < m.size
        m[j+1].times -> (_) axes.push(m[j]-1)
        j += 2
      if axes.size != 3
        raise "form: expected a homogeneous cubic"
      3.times -> (k)
        i = axes[(k+1)%3]
        j = axes[(k+2)%3]
        axis = {axes[k] => q}
        poly_add_scaled!(terms(i,j),axis,Q_ONE)
        poly_add_scaled!(terms(j,i),axis,Q_ONE)

+ CubicCertificate < RootCertificate
  -> new(source, g, ty, base)
    jordan = HermitianJordan.new(base)
    cubic = CubicInvariants.new(jordan,g).discover()
    setup(source,g,ty,jordan,base.is_a?(SplitBasis) ? :roots : :native,cubic)

  -> scalar(label, args, body)
    @lines.push("-> [@name].[label] ([args] : [@vec]) : [@field] := " + body)

  -> identity(label, args, statement, defs)
    names = defs.map -> (key) @name + "." + key
    binder = args == "" ? "" : " (" + args + " : " + @vec + ")"
    @lines.push("+ [@name].[label][binder] : " + statement)
    @lines.push("  simp only \[" + names.join(", ") + "] <;> ring")

  # Ring normalization adds sparse polynomials. Keep the addition
  # depth logarithmic when both arguments themselves expand to cubics.
  -> sum_tree(terms)
    # Projections into a proper summand can vanish on an entire axis.
    if terms.empty?()
      return "0"
    if terms.size == 1
      return terms[0]
    mid = terms.size / 2
    "(" + sum_tree(terms[0...mid]) + " + " + sum_tree(terms[mid...terms.size]) + ")"

  -> invariants()
    x = axes("x",@n)
    y = axes("y",@n)
    h = @name
    scalar("trace","x",discovery_named_expression(@cubic.trace,@g.ctx,@ty,x))
    scalar("second","x",discovery_named_expression(@cubic.second,@g.ctx,@ty,x))
    scalar("det","x",discovery_named_expression(@cubic.det,@g.ctx,@ty,x))
    entries = []
    @cubic.pair.each -> (id,q) entries.push(discovery_named_expression({id => q},@g.ctx,@ty,x+y))
    scalar("pair","x y",sum_tree(entries))
    dot = []
    @n.times -> (i) dot.push(x[i] + "*" + y[i])
    scalar("dot","x y",dot.join(" + "))
    bilinear("sharp","x",@cubic.sharp,x)
    bilinear("cross","x y",@cubic.cross(),x+y)
    bilinear("polar","x y",@cubic.tensor.polynomials(@g.ctx),x+y)
    identity("degree","","[h].trace [h].one = 3",["trace","one"])
    identity("normalized","","[h].det [h].one = 1",["det","one"])
    identity("traceForm","x y","[h].pair x y = [h].trace ([h].op x y)",["trace","pair","op"])
    identity("associative","x y z","[h].pair ([h].op x y) z = [h].pair x ([h].op y z)",["pair","op"])
    identity("newtonTwo","x","2*[h].second x = ([h].trace x)^2 - [h].pair x x",["trace","second","pair"])
    identity("newtonThree","x","3*[h].det x = [h].pair ([h].op x x) x - [h].trace x*[h].pair x x + [h].second x*[h].trace x",["trace","second","pair","op","det"])
    laws("characteristic","x","[h].op ([h].op x x) x @ + [h].second x*x @","[h].trace x*[h].op x x @ + [h].det x*[h].one @",["op","trace","second","det","one"])
    laws("adjugate","x","[h].op x ([h].sharp x) @","[h].det x*[h].one @",["op","sharp","det","one"])
    laws("adjoint","x","[h].sharp ([h].sharp x) @","[h].det x*x @",["sharp","det"])
    identity("polarized","x","[h].dot ([h].polar x x) x = 6*[h].det x",["polar","dot","det"])
    identity("symmetric","x y z","[h].dot ([h].polar x y) z = [h].dot ([h].polar z x) y",["dot","polar"])
    identity("gradient","x y","[h].dot ([h].polar x x) y = 2*[h].pair ([h].sharp x) y",["dot","polar","sharp","pair"])
    identity("linearized","x y z","[h].dot ([h].polar x y) z = [h].pair ([h].cross x y) z",["dot","polar","cross","pair"])
    laws("differential","x y","[h].cross ([h].sharp x) ([h].cross x y) @","[h].det x*y @ + [h].pair ([h].sharp x) y*x @",["det","cross","sharp","pair"])

  -> emit()
    h = @name
    if @system == nil
      @lines.push("-- [h] dimension [@n] stabilizer [@m]")
    else
      report()
    algebra_laws()
    invariants()
    derivations()
    identity("transpose","p x y","[h].dot ([h].dual p x) y + [h].dot x ([h].derive p y) = 0",["dot","dual","derive"])
    identity("tangent","p x","[h].pair ([h].sharp x) ([h].derive p x) = 0",["pair","sharp","derive"])
    # The full cubic stabilizer can move the unit. Compute the exact
    # defects of both trace invariants, which vanish for unit fixers.
    identity("traceMotion","p x","[h].trace ([h].derive p x) = [h].pair x ([h].derive p [h].one)",["trace","derive","pair","one"])
    identity("pairMotion","p x y","[h].pair ([h].derive p x) y + [h].pair x ([h].derive p y) = 2*[h].pair ([h].op x y) ([h].derive p [h].one)",["pair","derive","op","one"])
    span()
    if @system != nil
      roots()
      reflection_laws()
    freudenthal()
    @lines.join("\n")

  # x = (a,b,A,B) in F + F + J + J. Differentiate the synthesized
  # quartic, raise the derivative using omega and polarize. Each of
  # the six permutations contributes a factor 1/(4*6). A cross product
  # already supplies both orders of the two factors of a sharp.
  -> triple(c)
    h = @name
    s = "(y 1*z 2 + y 2*z 1)"
    t = "([h].pair ([h].upper y) ([h].lower z) + [h].pair ([h].upper z) ([h].lower y))"
    scalar("scalarPart","y z","2*[c[0]]*[s] + [c[1]]*[t]")
    scalar("jordanPart","y z","[c[1]]*[s] + 2*[c[2]]*[t]")
    values = []
    2.times -> (side)
      j = side+1
      k = 2-side
      edge = side == 0 ? h+".lower" : h+".upper"
      terms = []
      [["x","y","z"],["y","z","x"],["z","x","y"]].each -> (v)
        terms.push("(" + v[0] + " [j])*[h].scalarPart " + v[1] + " " + v[2])
      terms.push(c[k+2] + "*[h].pair ([edge] x) ([h].cross ([edge] y) ([edge] z))")
      values.push((side == 0 ? "(" : "-(") + terms.join(" + ") + ")/24")
    2.times -> (side)
      a = side == 0 ? h+".upper" : h+".lower"
      b = side == 0 ? h+".lower" : h+".upper"
      k = 2-side
      terms = []
      [["x","y","z"],["y","z","x"],["z","x","y"]].each -> (v)
        u = v[0]
        y = v[1]
        z = v[2]
        terms.push("[a] [u] i*[h].jordanPart [y] [z]")
        terms.push(c[k+2] + "*[u] [k]*[h].cross ([b] [y]) ([b] [z]) i")
        terms.push(c[5] + "*[h].cross ([b] [u]) ([h].cross ([a] [y]) ([a] [z])) i")
      label = side == 0 ? "top" : "bottom"
      @lines.push("-> [h].[label] (x y z : [@vec]) (i : ℕ) : [@field] := " + (side == 0 ? "(" : "-(") + terms.join(" + ") + ")/24")
      @n.times -> (i) values.push("[h].[label] x y z " + (i+1).to_s)
    vector("triple","(x y z : [@vec]) ",values)

  # Each row of the trace form has a single nonzero column in the
  # orthogonal and split charts. Read the inverse pairing off it and
  # supply witnesses omega(x, dualBasis i) = x_i for every coordinate.
  -> symplectic_basis()
    h = @name
    slots = {1 => [2,Q_ONE], 2 => [1,Q_NEG_ONE]}
    @cubic.pair.each -> (id,q)
      m = @g.ctx.monos[id]
      i = m[0]+2
      j = m[2]+2
      if slots[i] != nil || slots[j] != nil
        raise "form: non-monomial trace pairing"
      slots[i] = [j,q_div(Q_ONE,q)]
      slots[j] = [i,q_div(Q_NEG_ONE,q)]
    if slots.size != 2*@n+2
      raise "form: degenerate trace pairing"
    slots.keys.sort.each -> (i)
      row = slots[i]
      identity("nondegenerate"+i.to_s,"x","[h].omega x ([h].basis " + row[0].to_s + ")*" + lit(row[1]) + " = x [i]",["omega","basis","upper","lower","pair"])

  -> freudenthal()
    h = @name
    coeffs = FreudenthalQuartic.new().discover()
    @lines.push("-- [h] Freudenthal dimension " + (2*@n+2).to_s + " quartic " + coeffs.map(-> (q) show_lit(mk_lit(q,@ty))).join(" "))
    c = coeffs.map -> (q) lit(q)
    x = axes("x",2*@n+2)
    vector("upper","(x : [@vec]) ",x[2...@n+2])
    vector("lower","(x : [@vec]) ",x[@n+2...2*@n+2])
    a = "([h].upper x)"
    b = "([h].lower x)"
    t = "([h].pair [a] [b])"
    scalar("omega","x y","x 1*y 2 - x 2*y 1 + [h].pair [a] ([h].lower y) - [h].pair [b] ([h].upper y)")
    form = ["(x 1*x 2)^2", "x 1*x 2*[t]", "[t]^2", "x 1*[h].det [a]", "x 2*[h].det [b]", "[h].pair ([h].sharp [a]) ([h].sharp [b])"]
    terms = []
    form.each_with_index -> (term,i) terms.push(c[i] + "*" + term)
    scalar("quartic","x",terms.join(" + "))
    triple(c)
    symplectic_basis()
    short = ["omega","upper","lower","pair"]
    vector("point","",["1","1"])
    identity("nonzero","","[h].quartic [h].point = -2",["quartic","point","upper","lower","pair","det","sharp"])
    # Linearity in the last slot, together with swap and cycle, gives
    # four-linearity of the polarization omega(triple x y z, w).
    @lines.push("-> [h].mix (a b : [@field]) (x y : [@vec]) (i : ℕ) : [@field] := a*x i + b*y i")
    @lines.push("+ [h].linear (a b : [@field]) (v x y : [@vec]) : [h].omega v ([h].mix a b x y) = a*[h].omega v x + b*[h].omega v y")
    @lines.push("  simp only \[[h].mix, [h].omega, [h].upper, [h].lower, [h].pair] <;> ring")
    defs = short + ["triple","top","bottom","scalarPart","jordanPart","cross"]
    identity("alternating","x y","[h].omega x y + [h].omega y x = 0",short)
    identity("quarticValue","x","[h].omega ([h].triple x x x) x = [h].quartic x",defs+["quartic","det","sharp"])
    # Expand each contraction independently. The two permutations
    # together may exceed a single simplification's traversal budget.
    rules = defs.map(-> (key) h + "." + key).join(", ")
    lhs = "[h].omega ([h].triple x y z) w"
    {"swap" => "([h].triple y x z) w", "cycle" => "([h].triple y z w) x"}.each -> (label,rhs)
      @lines.push("+ [h].[label] (x y z w : [@vec]) : [lhs] = [h].omega [rhs]")
      @lines.push("  set value := [lhs] with hv")
      @lines.push("  simp only \[[rules]] at hv")
      @lines.push("  simp only \[[rules]]")
      @lines.push("  rw \[hv]")
      @lines.push("  ring")
    identity("freudenthal","x y","3*[h].omega ([h].triple x x y) ([h].triple y y y) = [h].omega x y*[h].omega ([h].triple y y y) x",defs)

# Solve for a quartic in the span of (ab)^2, abt, t², ap, bq, r,
# where t=(A,B), p=N(A), q=N(B), r=(A#,B#). Require stationarity
# under the infinitesimal shear (w,0,bC,A×C), w=(B,C), u=(A#,C),
# v=(B#,A×C). Differentiating (A#)#=pA gives dr=bv+tu+pw.
+ FreudenthalQuartic
  -> discover()
    ctx = RingCtx.new("rat")
    axes = ActionGrammar.new(7,ctx).vars(7)
    a = axes[0]
    b = axes[1]
    t = axes[2]
    p = axes[3]
    w = axes[4]
    u = axes[5]
    v = axes[6]
    ab = poly_mul(a,b,ctx)
    bw = poly_mul(b,w,ctx)
    dt = poly_add(bw,poly_scale(u,[2,1]))
    pw = poly_mul(p,w,ctx)
    bv = poly_mul(b,v,ctx)
    columns = [
      poly_add(poly_mul(bw,t,ctx),poly_mul(ab,dt,ctx)),
      poly_scale(poly_mul(t,dt,ctx),[2,1]),
      poly_add(pw,poly_mul(ab,u,ctx)),
      bv,
      poly_add(bv,poly_add(poly_mul(t,u,ctx),pw)),
      poly_scale(poly_mul(ab,bw,ctx),[2,1])]
    weights = SparseConstraints.new().relation(columns)
    # Fix q(1,1,0,0) = -2 in the alternating-pairing convention.
    [[-2,1]] + weights.map(-> (q) q_mul([2,1],q))
