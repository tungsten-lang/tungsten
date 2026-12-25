# Lower bounds allow arbitrary diagonal output weights, including zeros
# for padding. Use a mixed determinant in small dimensions, then a
# general rank obstruction for larger inputs.
+ CompositionObstruction
  -> new(@name, @g, @chart, @ty)
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @d = @g.dim
    @hyp = binder("hyp")
    @width = @d == 2 ? 1 : 3
    @rank = @d == 2 ? 2 : 3
    @lines = []
    @facts = []
    @points = []
    @weights = []
    @d.times -> (i)
      slot = @chart.pivots[i].slot
      vector = @g.zero(@chart.algebra.n)
      vector[slot] = poly_const(Q_ONE)
      @points.push(@g.subst(@chart.decode, vector).map(-> (p) p[0] || Q_ZERO))
      @weights.push(@chart.algebra.weights[slot])

  -> binder(id)
    id == @name ? id + "v" : id

  -> literal(q)
    "(" + show_lit(mk_lit(q, @ty)) + ")"

  -> parameters(k)
    out = []
    @d.times -> (i)
      @d.times -> (j) out.push(binder("c[k][i][j]"))
    out

  -> component(k, x, y)
    parts = []
    names = parameters(k)
    @d.times -> (i)
      @d.times -> (j)
        if x[i] != "0" && y[j] != "0"
          parts.push(names[i*@d+j] + "*" + x[i] + "*" + y[j])
    "(" + parts.join("+") + ")"

  -> dot(left, right)
    parts = []
    @width.times -> (k) parts.push(binder("w[k]") + "*" + left[k] + "*" + right[k])
    "(" + parts.join("+") + ")"

  -> introduce()
    x = []
    y = []
    @d.times -> (j)
      x.push(binder("v[j]"))
      y.push(binder("u[j]"))
    args = []
    terms = []
    @width.times -> (k)
      args += [binder("w[k]")] + parameters(k)
      terms.push(binder("w[k]") + "*" + component(k, x, y) + "^2")
    @lines.push("+ [@name].lower (" + args.join(" ") + " : [@field])")
    @lines.push("    ([@hyp] : ∀ " + (x+y).join(" ") + " : [@field], " + terms.join(" + ") + " =")
    @lines.push("      [@name] " + x.join(" ") + " * [@name] " + y.join(" ") + ") : False")
    @lines.push("  simp only \[[@name]] at [@hyp]")

  -> point(i, j)
    out = []
    @d.times -> (k)
      v = j == nil ? @points[i][k] : q_add(@points[i][k], @points[j][k])
      out.push(q_zero?(v) ? "0" : literal(v))
    out

  -> column(i, j)
    x = point(i, nil)
    y = point(j, nil)
    values = []
    @width.times -> (k) values.push(component(k, x, y))
    values

  -> sample(i, j, k)
    x = i == 2 ? point(0, 1) : point(i, nil)
    "([@hyp] " + (x + point(j, k)).join(" ") + ")"

  -> fact(id, lhs, rhs, proof)
    @facts.push(id)
    @lines.push("  have [id] : [lhs] = [rhs] := by linear_combination " + proof)

  # Polarize first in the right input and then in the left. A and B
  # are the two linear slices. A^t W B must be skew-symmetric.
  -> polar(i, j, k)
    if j == k
      return sample(i, j, nil)
    "(" + sample(i,j,k) + " - " + sample(i,j,nil) + " - " + sample(i,k,nil) + ")"

  -> gram(i)
    rows = []
    @rank.times -> (j)
      row = []
      @rank.times -> (k)
        if k < j
          row.push(rows[k][j])
          next
        term = dot(column(i,j), column(i,k))
        rhs = j == k ? literal(q_mul(@weights[i], @weights[j])) : "0"
        scalar = j == k ? "" : "(1/2)*"
        fact("g[i][j][k]", term, rhs, scalar + polar(i,j,k))
        row.push(term)
      rows.push(row)
    rows

  -> mixed()
    rows = []
    @rank.times -> (j)
      row = []
      @rank.times -> (k)
        term = dot(column(0,j), column(1,k))
        if k <= j
          rhs = k == j ? "0" : "-" + rows[k][j]
          proof = "(1/2)*(" + polar(2,j,k) + " - " + polar(0,j,k) + " - " + polar(1,j,k) + ")"
          fact("m[j][k]", term, rhs, proof)
        row.push(term)
      rows.push(row)
    rows

  -> det(rows)
    "(" + @name + ".volume " + rows.map(-> (row) row.join(" ")).join(" ") + ")"

  -> emit()
    if @d > 4
      return rank_bound()
    if @rank == 3
      @lines.push("-> [@name].volume (a b c d e f g h i : [@field]) : [@field] := a*(e*i-f*h)-b*(d*i-f*g)+c*(d*h-e*g)")
    introduce()
    a = gram(0)
    if @rank == 2
      @lines.push("  have dep : " + a[0][0] + "*" + a[1][1] + "-" + a[0][1] + "^2 = 0 := by ring")
    else
      b = gram(1)
      c = mixed()
      @lines.push("  have dep : " + det(a) + " * " + det(b) + " = " + det(c) + "^2 := by")
      @lines.push("    unfold [@name].volume")
      @lines.push("    ring")
    @lines.push("  rw \[" + @facts.join(", ") + "] at dep")
    if @rank == 3
      @lines.push("  unfold [@name].volume at dep")
    @lines.push("  linarith")
    @lines.join("\n")

  # An m by (m+1) matrix A cannot have a scaled left inverse BA=sI
  # with s nonzero. Eliminate the first column at each possible pivot k
  # without dividing. The smaller product is s*A[k,0] times the identity.
  # The first entry of BA then gives s^2=0. This works for either field.
  -> rank(m)
    a = []
    b = []
    m.times -> (k)
      (m+1).times -> (i) a.push("a[k][i]")
    (m+1).times -> (i)
      m.times -> (k) b.push("b[i][k]")
    @lines.push("+ [@name].rank[m] (s " + (a+b).join(" ") + " : [@field])")
    (m+1).times -> (i)
      (m+1).times -> (j)
        parts = []
        m.times -> (k) parts.push("b[i][k]*a[k][j]")
        rhs = i == j ? "s" : "0"
        @lines.push("    (h[i][j] : " + parts.join("+") + " = [rhs])")
    @lines.push("    : s = 0")
    reduce = []
    m.times -> (k)
      @lines.push("  have z[k] : s*a[k]0 = 0 := by")
      if m == 1
        @lines.push("    linear_combination a01*h10 - a00*h11")
      else
        cols = []
        rows = []
        m.times -> (l)
          if l != k
            m.times -> (index)
              j = index+1
              cols.push("(a[k]0*a[l][j]-a[l]0*a[k][j])")
        m.times -> (index)
          i = index+1
          m.times -> (l)
            if l != k
              rows.push("b[i][l]")
        @lines.push("    apply [@name].rank" + (m-1).to_s + " (s*a[k]0) " + (cols+rows).join(" "))
        m.times -> (r)
          i = r+1
          m.times -> (c)
            j = c+1
            @lines.push("    · linear_combination a[k]0*h[i][j] - a[k][j]*h[i]0")
      reduce.push("b0[k]*z[k]")
    @lines.push("  have sq : s*s=0 := by linear_combination " + reduce.join(" + ") + " - s*h00")
    @lines.push("  exact [@name].zeroSquare s sq")

  # A representation of the input by d-1 weighted linear squares
  # restricts, in the recovered basis, to A^t W A = diag(weights).
  # Normalize the rows of A^t W to get the forbidden left inverse.
  -> rank_bound()
    @lines.push("+ [@name].zeroSquare (s : [@field]) (sq : s*s=0) : s=0")
    @lines.push("  nlinarith")
    m = @d-1
    m.times -> (i) rank(i+1)
    x = []
    args = []
    components = []
    @d.times -> (i) x.push(binder("v[i]"))
    m.times -> (k)
      weight = binder("w[k]")
      args.push(weight)
      terms = []
      @d.times -> (j)
        entry = binder("a[k][j]")
        args.push(entry)
        terms.push(entry + "*" + x[j])
      components.push(weight + "*(" + terms.join("+") + ")^2")
    @lines.push("+ [@name].lower (" + args.join(" ") + " : [@field])")
    @lines.push("    ([@hyp] : ∀ " + x.join(" ") + " : [@field], " + components.join(" + ") + " = [@name] " + x.join(" ") + ") : False")
    @lines.push("  simp only \[[@name]] at [@hyp]")
    cols = []
    rows = []
    m.times -> (k)
      @points.each -> (v)
        terms = []
        v.each_with_index -> (q, j)
          if !q_zero?(q)
            terms.push(literal(q) + "*" + binder("a[k][j]"))
        cols.push("(" + terms.join("+") + ")")
    @d.times -> (i)
      m.times -> (k)
        rows.push("(" + literal(q_div(Q_ONE, @weights[i])) + "*" + binder("w[k]") + "*" + cols[k*@d+i] + ")")
    @lines.push("  have impossible : (1 : [@field]) = 0 := by")
    @lines.push("    apply [@name].rank[m] 1 " + (cols+rows).join(" "))
    values = @points.map -> (v) "([@hyp] " + v.map(-> (q) literal(q)).join(" ") + ")"
    @d.times -> (i)
      w = @weights[i]
      @d.times -> (j)
        if i == j
          proof = literal(q_div(Q_ONE, w)) + "*" + values[i]
        else
          pair = []
          @d.times -> (r) pair.push(literal(q_add(@points[i][r],@points[j][r])))
          proof = literal(q_div([1,2], w)) + "*(([@hyp] " + pair.join(" ") + ") - " + values[i] + " - " + values[j] + ")"
        @lines.push("    · linear_combination " + proof)
    @lines.push("  norm_num at impossible")
    restrict_product(@points[0])
    @lines.join("\n")

  # Specialize a proposed compressed product at a vector of nonzero
  # norm. Rescale the output weights by the inverse of that norm.
  # The first argument may enter through arbitrary functions.
  -> restrict_product(point)
    x = []
    y = []
    @d.times -> (i)
      x.push(binder("x[i]"))
      y.push(binder("y[i]"))
    weights = []
    functions = []
    args = []
    terms = []
    fixed = point.map(-> (q) literal(q)).join(" ")
    scale = literal(q_div(Q_ONE, @weights[0]))
    (@d-1).times -> (k)
      w = binder("w[k]")
      weights.push(w)
      args.push("(" + scale + "*" + w + ")")
      row = []
      @d.times -> (j)
        f = binder("f[k][j]")
        functions.push(f)
        args.push("(" + f + " " + fixed + ")")
        row.push(f + " " + x.join(" ") + "*" + y[j])
      terms.push(w + "*(" + row.join("+") + ")^2")
    arrow = Array.new(@d+1, @field).join(" → ")
    @lines.push("+ [@name].noCompression (" + weights.join(" ") + " : [@field])")
    @lines.push("    (" + functions.join(" ") + " : " + arrow + ")")
    @lines.push("    ([@hyp] : ∀ " + (x+y).join(" ") + " : [@field], " + terms.join(" + ") + " =")
    @lines.push("      [@name] " + x.join(" ") + " * [@name] " + y.join(" ") + ") : False")
    @lines.push("  apply [@name].lower " + args.join(" "))
    @lines.push("  intro " + y.join(" "))
    @lines.push("  have value : [@name] " + fixed + " = " + literal(@weights[0]) + " := by simp only \[[@name]] <;> ring")
    @lines.push("  have slice := [@hyp] " + fixed + " " + y.join(" "))
    @lines.push("  rw \[value] at slice")
    @lines.push("  linear_combination " + scale + "*slice")

# Return to the input basis after finding the support. A single input
# pair can now contribute to several outputs. For a proper lift keep
# all coordinates, including those outside the original image.
+ AlgebraCertificate < PolynomialCertificate
  -> new(@name, @g, @chart, @ty)
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @n = @chart.algebra.n
    @lines = []
    @functions = {"input" => [@name], "norm" => [@name + ".norm1"]}
    @x = labels("x", @g.dim)
    @y = labels("y", @g.dim)
    if @x.include?(@name) || @y.include?(@name)
      @x = labels("vx", @g.dim)
      @y = labels("vy", @g.dim)

  -> emit()
    if @chart.encode.any?(-> (p) p.keys.any?(-> (id) @g.degree(id) != 1))
      return nil
    values = @chart.pair()
    target = @g.dim == @n ? "input" : "norm"
    if target == "input"
      values = @g.subst(@chart.decode, values)
    args = @x + @y
    define("pair", args, values, args)
    lhs = call(target, call("pair", args))
    rhs = call("input", @x)[0] + " * " + call("input", @y)[0]
    law("upper", args, lhs, [rhs], target == "input" ? ["pair", "input"] : ["pair", "input", "norm"])
    @lines.push(CompositionObstruction.new(@name, @g, @chart, @ty).emit())
    if @n >= 4
      @lines.push(DerivationCertificate.new(@name, @g, @chart.algebra, @ty).emit())
    @lines.join("\n")

# Keep each pivot's exact expression in the input equations so the
# converse (span) proof can use them as a linear combination.
+ SparseConstraints
  ro :pivots, :samples

  -> new()
    init_constraints()

  -> init_constraints()
    @pivots = {}
    @samples = []

  -> eliminate(row, sample)
    proof = {}
    # Reduced pivot rows contain only their own pivot and free entries.
    # A sparse equation need only visit the pivots it already mentions.
    row.keys.each -> (id)
      pair = @pivots[id]
      if pair != nil
        scalar = q_neg(row[id])
        poly_add_scaled!(row, pair[0], scalar)
        poly_add_scaled!(proof, pair[1], scalar)
    if row.empty?()
      return
    proof[@samples.size] = Q_ONE
    @samples.push(sample)
    id = row.keys.sort[0]
    scale = q_div(Q_ONE, row[id])
    row = poly_scale(row, scale)
    proof = poly_scale(proof, scale)
    @pivots.each -> (_, pair)
      if pair[0][id] != nil
        scalar = q_neg(pair[0][id])
        poly_add_scaled!(pair[0], row, scalar)
        poly_add_scaled!(pair[1], proof, scalar)
    @pivots[id] = [row, proof]

  # Recover a unique linear relation, normalizing the last column to -1.
  -> relation(columns)
    rows = {}
    columns.each_with_index -> (column, k)
      column.each -> (id, q)
        if rows[id] == nil
          rows[id] = {}
        rows[id][k] = q
    rows.each -> (id, row) eliminate(row, id)
    last = columns.size-1
    if @pivots[last] != nil || @pivots.size != last
      raise "form: no unique relation"
    out = []
    last.times -> (k) out.push(@pivots[k][0][last] || Q_ZERO)
    out

# Solve D(x*y) = D(x)*y + x*D(y). A symmetric cubic tensor maps
# two inputs to a covector, so the output action is instead -Dᵀ.
+ DerivationSpace < SparseConstraints
  ro :free, :action, :bracket, :matrix

  -> new(@algebra, @ctx, @dual = false)
    init_space(@algebra.n)

  -> init_space(@n)
    init_constraints()
    @free = []
    @matrix = []
    @action = []
    @bracket = []

  -> equations()
    @n.times -> (i)
      @n.times -> (j)
        rows = []
        product = @algebra.terms(i, j)
        @n.times -> (k)
          row = {}
          product.each -> (m, q)
            if @dual
              row[m*@n+k] = q_neg(q)
            else
              row[k*@n+m] = q
          rows.push(row)
        @n.times -> (m)
          @algebra.terms(m, j).each -> (k, q)
            poly_add_scaled!(rows[k], {m*@n+i => q}, Q_NEG_ONE)
          @algebra.terms(i, m).each -> (k, q)
            poly_add_scaled!(rows[k], {m*@n+j => q}, Q_NEG_ONE)
        rows.each_with_index -> (row, k)
          if !row.empty?()
            eliminate(row, [k, i, j])

  # A tensor product of two linear forms on disjoint argument blocks.
  -> outer!(poly, left, right, sign)
    left.each -> (i, a)
      right.each -> (j, b)
        key = @ctx.intern_mono([i+1, 1, @free.size+j+1, 1])
        poly_add_scaled!(poly, {key => q_mul(a,b)}, sign)

  -> solve()
    equations()
    indices = {}
    (@n*@n).times -> (id)
      if @pivots[id] == nil
        indices[id] = @free.size
        @free.push(id)
    (@n*@n).times -> (id)
      if @pivots[id] == nil
        @matrix.push({indices[id] => Q_ONE})
      else
        terms = {}
        @pivots[id][0].each -> (key, q)
          if key != id
            terms[indices[key]] = q_neg(q)
        @matrix.push(terms)
    @n.times -> (i)
      poly = {}
      @n.times -> (j)
        outer!(poly, @matrix[i*@n+j], {j => Q_ONE}, Q_ONE)
      @action.push(poly)
    # Read the commutator at the free entries. Replay verifies the
    # resulting bracket on every matrix entry, including pivot entries.
    @free.each -> (id)
      i = id / @n
      j = id % @n
      poly = {}
      @n.times -> (m)
        a = @matrix[i*@n+m]
        b = @matrix[m*@n+j]
        outer!(poly, a, b, Q_ONE)
        outer!(poly, b, a, Q_NEG_ONE)
      @bracket.push(poly)
    self

+ DerivationCertificate < PolynomialCertificate
  -> new(@name, @g, @algebra, @ty)
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @n = @algebra.n
    @space = DerivationSpace.new(@algebra, @g.ctx).solve()
    @m = @space.free.size
    @p = labels("p", @m)
    @q = labels("q", @m)
    @r = labels("r", @m)
    @x = labels("x", @n)
    @y = labels("y", @n)
    @functions = {"mul" => labels(@name + ".mul", @n)}
    @lines = []

  -> basis(i)
    xs = Array.new(@n, "0")
    xs[i] = "1"
    xs

  -> combine(left, op, right)
    out = []
    left.each_with_index -> (l, i) out.push(l + op + right[i])
    out

  -> bracket(p, q)
    call("bracket", p+q)

  -> laws()
    x = call("derive", @p+@x)
    y = call("derive", @p+@y)
    mul = call("mul", @x+@y)
    terms = combine(call("mul", x+@y), " + ", call("mul", @x+y))
    law("leibniz", @p+@x+@y, call("derive", @p+mul), terms, ["derive", "mul"])
    read = @space.free.map -> (id) call("derive", @p+basis(id % @n))[id / @n]
    law("independent", @p, read, @p, ["derive"])
    b = bracket(@p, @q)
    comm = combine(call("derive", @p+call("derive", @q+@x)), " - ", call("derive", @q+x))
    law("closed", @p+@q+@x, call("derive", b+@x), comm, ["derive", "bracket"])
    zero = Array.new(@m, "0")
    law("skew", @p+@q, combine(b, " + ", bracket(@q, @p)), zero, ["bracket"])
    sum = combine(bracket(b, @r), " + ", bracket(bracket(@q, @r), @p))
    law("jacobi", @p+@q+@r, combine(sum, " + ", bracket(bracket(@r, @p), @q)), zero, ["bracket"])

  -> matrix(args)
    out = []
    @n.times -> (i)
      terms = []
      @n.times -> (j) terms.push(@entries[i*@n+j] + "*" + args[j])
      out.push("(" + terms.join("+") + ")")
    out

  # Quantify over arbitrary entries. Each selected coefficient equation
  # is an instance of the actual, universally quantified product rule.
  -> span()
    @entries = labels("l", @n*@n)
    params = @space.free.map -> (id) @entries[id]
    image = call("derive", params+@x)
    arbitrary = matrix(@x)
    u = labels("u", @n)
    v = labels("v", @n)
    left = matrix(call("mul", u+v))
    right = combine(call("mul", matrix(u)+v), " + ", call("mul", u+matrix(v)))
    @n.times -> (i)
      needed = []
      proof = []
      @n.times -> (j)
        rule = @space.pivots[i*@n+j]
        if rule == nil
          next
        rule[1].each -> (key, q)
          sample = @space.samples[key]
          k = sample[0]
          if !needed.include?(k)
            needed.push(k)
          args = (basis(sample[1])+basis(sample[2])).join(" ")
          coeff = show_lit(mk_lit(q, @ty))
          proof.push("((" + coeff + ")*" + @x[j] + ")*(law[k] " + args + ")")
      @lines.push("+ " + @name + ".span" + (i+1).to_s + " (" + (@entries+@x).join(" ") + " : [@field])")
      needed.each -> (k)
        @lines.push("    (law[k] : ∀ " + (u+v).join(" ") + " : [@field], " + left[k] + " = " + right[k] + ")")
      @lines.push("    : " + arbitrary[i] + " = " + image[i])
      needed.each -> (k)
        @lines.push("  simp only \[" + @functions["mul"].join(", ") + "] at law[k]")
      @lines.push("  unfold " + @functions["derive"][i])
      @lines.push("  linear_combination " + proof.join(" + "))

  -> emit()
    @lines.push("-- [@name] derivation dimension [@m]")
    if @m == 0
      return @lines[0]
    define("derive", @p+@x, @space.action, @p+@x)
    define("bracket", @p+@q, @space.bracket, @p+@q)
    laws()
    span()
    @lines.join("\n")
