# A basis product can be zero, or have several nonzero outputs. Rows
# are sparse maps of output indices to exact rational coefficients.
+ SparseAlgebra
  ro :n, :unit

  -> new(@n, @unit)
    @rows = []

  -> terms(i, j)
    @rows[i*@n+j]

  -> multiply(x, y)
    result = {}
    x.each -> (i, a)
      y.each -> (j, b)
        poly_add_scaled!(result, terms(i, j), q_mul(a,b))
    result

  -> polynomials(ctx)
    out = []
    @n.times -> (_) out.push({})
    @n.times -> (i)
      @n.times -> (j)
        id = ctx.intern_mono([i+1, 1, @n+j+1, 1])
        terms(i,j).each -> (k, q) out[k][id] = q
    out

# In the original orthogonal basis the unit is the first axis and
# conjugation negates all other axes. This also handles definite forms
# with no split real torus.
+ OrthogonalBasis < SparseAlgebra
  -> new(source)
    @n = source.n
    @unit = {0 => Q_ONE}
    @rows = []
    @n.times -> (i)
      @n.times -> (j) @rows.push(source.terms(i,j))

  -> conjugate(i)
    {i => (i == 0 ? Q_ONE : Q_NEG_ONE)}

# Choose a pure u with u²=1. For each pair v, uv the change of
# basis v +/- uv diagonalizes left multiplication by u. The first
# two columns are the orthogonal idempotents (1 +/- u)/2.
+ SplitBasis < SparseAlgebra
  ro :columns, :inverse, :axis

  -> new(@source)
    @n = @source.n
    @rows = []
    @unit = {0 => Q_ONE, 1 => Q_ONE}
    @columns = []
    @inverse = []
    @axis = nil

  -> build()
    if ![2,4,8].include?(@n)
      return nil
    scale = nil
    @n.times -> (i)
      if i != 0 && @axis == nil && @source.slots[i][i] == 0
        scale = form_square_root(@source.table[i][i])
        if scale != nil
          @axis = i
    if @axis == nil
      return nil
    used = {}
    @n.times -> (_) @inverse.push({})
    @n.times -> (i)
      if used[i] != nil
        next
      j = @source.slots[@axis][i]
      used[i] = true
      used[j] = true
      a = i == 0 ? [1,2] : Q_ONE
      b = q_mul(a, q_div(@source.table[@axis][i], scale))
      k = @columns.size
      @columns.push({i => a, j => b})
      @columns.push({i => a, j => q_neg(b)})
      c = q_div([1,2], a)
      d = q_div([1,2], b)
      @inverse[i] = {k => c, k+1 => c}
      @inverse[j] = {k => d, k+1 => q_neg(d)}
    @columns.each -> (x)
      @columns.each -> (y)
        row = {}
        x.each -> (i, a)
          y.each -> (j, b)
            k = @source.slots[i][j]
            poly_add_scaled!(row, @inverse[k], q_mul(@source.table[i][j], q_mul(a,b)))
        @rows.push(row)
    self

  -> conjugate(i)
    i < 2 ? {1-i => Q_ONE} : {i => Q_NEG_ONE}

# H_3(C) with the Jordan product (XY+YX)/2. The basis consists of
# three diagonal units followed by one copy of C on each upper edge.
# Store both triangular halves while multiplying. Only a scalar
# remains on the diagonal after symmetrizing.
+ HermitianJordan < SparseAlgebra
  -> new(@base)
    @n = 3+3*@base.n
    @unit = {0 => Q_ONE, 1 => Q_ONE, 2 => Q_ONE}
    @rows = []
    @basis = []
    @edges = [[0,1], [0,2], [1,2]]
    3.times -> (i) @basis.push([[i, i, @base.unit]])
    @edges.each -> (edge)
      @base.n.times -> (i)
        @basis.push([[edge[0], edge[1], {i => Q_ONE}], [edge[1], edge[0], @base.conjugate(i)]])
    @basis.each -> (x)
      @basis.each -> (y)
        out = {}
        accumulate(out, x, y)
        accumulate(out, y, x)
        @rows.push(out)

  -> accumulate(out, x, y)
    x.each -> (a)
      y.each -> (b)
        if a[1] != b[0] || a[0] > b[1]
          next
        value = @base.multiply(a[2], b[2])
        if a[0] == b[1]
          # The unit has first component one in either basis.
          if value[0] != nil
            poly_add_scaled!(out, {a[0] => value[0]}, [1,2])
        else
          offset = 3+@base.n*@edges.index([a[0],b[1]])
          value.each -> (i, q)
            poly_add_scaled!(out, {offset+i => q}, [1,2])


# Split a derivation space under the adjoint action of its diagonal
# matrices. Every nonzero entry of a simultaneous eigenvector must
# have the same row weight minus column weight.
+ DerivationRoots
  ro :space, :diagonal, :roots, :weights, :simple, :cartan, :coroots, :reflections, :kind, :opposite, :chain, :branch, :heights, :inventory, :coordinates, :traversal

  -> new(@algebra, ctx, space = nil)
    @n = @algebra.n
    @space = space || DerivationSpace.new(@algebra, ctx).solve()
    init_roots()

  -> init_roots()
    @branch = nil
    @diagonal = []
    @roots = []
    @weights = []
    @by_weight = {}
    @simple = []
    @coroots = []
    @opposite = []
    @cartan = []
    @reflections = []
    @kind = nil
    @chain = []

  -> entry(i, j, k)
    @space.matrix[i*@n+j][k] || Q_ZERO

  -> difference(i, j)
    @diagonal.map -> (k) q_sub(entry(i,i,k), entry(j,j,k))

  -> decompose()
    @space.free.each_with_index -> (id, k)
      if id / @n == id % @n
        @diagonal.push(k)
    if @diagonal.empty?()
      raise "roots: no diagonal torus"
    @space.free.each_with_index -> (id, k)
      weight = difference(id / @n, id % @n)
      @weights.push(weight)
      if @diagonal.include?(k)
        next
      if weight.all?(-> (q) q_zero?(q)) || @by_weight[weight.to_s] != nil
        raise "roots: nonsplit or multiple weight"
      @roots.push(k)
      @by_weight[weight.to_s] = k
    @space.matrix.each_with_index -> (row, id)
      i = id / @n
      j = id % @n
      row.each -> (k, _)
        if (i != j && @diagonal.include?(k)) || @weights[k] != difference(i,j)
          raise "roots: incomplete eigenspace decomposition"

  -> positive?(weight)
    weight.each -> (q)
      if !q_zero?(q)
        return q[0] > 0
    false

  -> shift(x, y, factor)
    out = []
    x.each_with_index -> (q, i) out.push(q_sub(q, q_mul(y[i],factor)))
    out

  # Lexicographic positivity is closed under addition. The simple
  # roots are the positives that are not sums of two positives.
  -> positives()
    positive = @roots.select(-> (i) positive?(@weights[i]))
    positive.each -> (i)
      split = false
      positive.each -> (j)
        diff = shift(@weights[i], @weights[j], Q_ONE)
        if positive?(diff) && @by_weight[diff.to_s] != nil
          split = true
          break
      if !split
        @simple.push(i)
    if @simple.size != @diagonal.size
      raise "roots: dependent simple roots"

  # Compute the diagonal of [E_a,E_-a]. Normalize by its eigenvalue
  # on E_a to obtain the coroot, then read all Cartan integers.
  -> coroot(k)
    opposite = @by_weight[@weights[k].map(-> (q) q_neg(q)).to_s]
    if opposite == nil
      raise "roots: missing opposite"
    result = []
    @n.times -> (i)
      sum = Q_ZERO
      @n.times -> (j)
        sum = q_add(sum, q_sub(q_mul(entry(i,j,k),entry(j,i,opposite)), q_mul(entry(i,j,opposite),entry(j,i,k))))
      result.push(sum)
    eigen = evaluate(result,k)
    if q_zero?(eigen)
      raise "roots: zero coroot"
    scale = q_div([2,1], eigen)
    @opposite.push([opposite,scale])
    result.map -> (q) q_mul(q,scale)

  -> evaluate(diag, k)
    id = @space.free[k]
    q_sub(diag[id / @n],diag[id % @n])

  -> reflect(k)
    h = coroot(k)
    @coroots.push(h)
    permutation = {}
    @roots.each -> (j)
      scalar = evaluate(h,j)
      if scalar[1] != 1
        raise "roots: nonintegral pairing"
      target = @by_weight[shift(@weights[j], @weights[k], scalar).to_s]
      if target == nil
        raise "roots: missing reflection"
      permutation[j] = target
    @roots.each -> (j)
      if permutation[permutation[j]] != j
        raise "roots: invalid reflection"
    @reflections.push(permutation)
    @cartan.push(@simple.map(-> (j) evaluate(h,j)[0]))

  # Recover simple-root coordinates by transporting the unit vectors
  # along the reflection permutations. All paths to a root must agree.
  # A simple reflection negates its own root and permutes all other
  # positives, so the sum h of the positive columns satisfies A h = 2.
  -> root_heights()
    rank = @simple.size
    coords = {}
    todo = []
    @simple.each_with_index -> (k,i)
      col = Array.new(rank,0)
      col[i] = 1
      coords[k] = col
      todo.push(k)
    index = 0
    while index < todo.size
      k = todo[index]
      index += 1
      @reflections.each_with_index -> (perm,i)
        target = perm[k]
        col = coords[k].dup()
        value = 0
        @cartan[i].each_with_index -> (a,j) value += a*col[j]
        if value != evaluate(@coroots[i],k)[0]
          raise "roots: incompatible simple coordinates"
        col[i] -= value
        if coords[target] == nil
          coords[target] = col
          todo.push(target)
        elsif coords[target] != col
          raise "roots: inconsistent reflection paths"
    if coords.size != @roots.size
      raise "roots: incomplete Weyl orbits"
    @heights = Array.new(rank,0)
    @roots.each -> (k)
      pos = positive?(@weights[k])
      coords[k].each_with_index -> (v,i)
        if (pos && v < 0) || (!pos && v > 0)
          raise "roots: mixed simple coordinates"
        if pos
          @heights[i] += v
    @cartan.each_with_index -> (row,i)
      value = 0
      row.each_with_index -> (a,j) value += a*@heights[j]
      if @heights[i] <= 0 || value != 2
        raise "roots: invalid Cartan height"
    @traversal = todo
    @coordinates = coords
    coords

  # On a path, cut at the multiple edge. Positivity requires
  # t*a*b < (a+1)*(b+1) for the two component lengths a,b. Read
  # from the long end first. Rows index coroots, columns roots.
  -> path_kind(path)
    rank = path.size
    cut = 0
    i = 1
    while i < rank
      u = path[i-1]
      v = path[i]
      t = @cartan[u][v]*@cartan[v][u]
      if t > 1
        if cut != 0 || t*i*(rank-i) >= (i+1)*(rank-i+1)
          return nil
        cut = i
      i += 1
    if cut == 0
      return "A"+rank.to_s
    if cut*2 < rank
      return nil
    u = path[cut-1]
    v = path[cut]
    forward = -@cartan[u][v]
    backward = -@cartan[v][u]
    if 2*cut == rank && forward > backward
      return nil
    if forward*backward == 3
      return "G2"
    if rank-cut > 1
      return "F4"
    (forward == 1 ? "B" : "C")+rank.to_s

  -> diagram()
    adj = []
    @cartan.each_with_index -> (row, i)
      links = []
      row.each_with_index -> (v, j)
        if (i == j && v != 2) || (i != j && (v > 0 || (v == 0) != (@cartan[j][i] == 0)))
          raise "roots: invalid Cartan matrix"
        if v < 0
          links.push(j)
      adj.push(links)
    coords = root_heights()
    @chain = []
    @branch = nil
    @kind = "unclassified"
    @inventory = []
    if ordered(adj)
      classical_inventory(coords)

  # The Cartan inequalities make the heights strictly concave along
  # a non-backtracking walk. Start at a maximum and trace each arm
  # once. The first step can be level on a path of even order.
  -> ordered(adj)
    if adj.empty?()
      return false
    center = 0
    @heights.each_with_index -> (v,i)
      if v > @heights[center]
        center = i
    if adj[center].size > 3
      return false
    seen = Array.new(adj.size,false)
    seen[center] = true
    arms = []
    adj[center].each -> (start)
      prev = center
      j = start
      arm = []
      loop
        if seen[j] || adj[j].size > 2 || (prev != center && @heights[j] >= @heights[prev])
          return false
        seen[j] = true
        arm.push(j)
        if adj[j].size == 1
          break
        prev,j = j,(adj[j][0] == prev ? adj[j][1] : adj[j][0])
      arms.push(arm)
    if seen.include?(false)
      return false
    if arms.size < 3
      path = [center]
      if !arms.empty?()
        path = arms[0].reverse + path
      if arms.size == 2
        path = path + arms[1]
      if path[0] > path.last
        path = path.reverse
      kind = path_kind(path)
      if kind == nil
        path = path.reverse
        kind = path_kind(path)
      if kind == nil
        return false
      @chain = path
      @kind = kind
      return true
    if !@cartan.all?(-> (row) row.all?(-> (v) v >= -1))
      return false
    # Sort the three paths by length, keeping ties in diagram order.
    [[0,1],[1,2],[0,1]].each -> (pair)
      i = pair[0]
      j = pair[1]
      if arms[i].size > arms[j].size
        tmp = arms[i]
        arms[i] = arms[j]
        arms[j] = tmp
    # Schur complement at the branch. Each arm of length a
    # contributes a/(a+1), and their sum must be less than two.
    a = arms[0].size+1
    b = arms[1].size+1
    c = arms[2].size+1
    if a*b*c >= a*b+b*c+c*a
      return false
    if arms[1].size == 1
      @kind = "D" + adj.size.to_s
    else
      @kind = "E" + adj.size.to_s
    @branch = center
    @chain = arms[1].reverse + [center] + arms[2] + arms[0]
    true

  # Convert an ambient signed coordinate vector to the ordered
  # simple basis by prefix sums. At a D fork split the final pair
  # between e_(r-1)-e_r and e_(r-1)+e_r. Match both signs against
  # transported roots, consuming each actual root exactly once.
  -> match_pair(order,remaining,layer,i,j,sign)
    rank = order.size
    col = Array.new(rank,0)
    total = 0
    order.each_with_index -> (node,k)
      if k == i
        total += 1
      if k == j
        total += sign
      col[node] = total
    if @kind.starts_with?("C") || @kind.starts_with?("D")
      col[order.last] = total / 2
      if @branch != nil
        col[order[rank-2]] -= total / 2
    [col,col.map(-> (v) -v)].each -> (row)
      key = row.join(",")
      id = remaining[key]
      if id == nil
        raise "roots: classical coordinate missing or repeated"
      layer.push(id)
      remaining.delete(key)

  -> classical_order()
    if !@kind.starts_with?("D")
      return @chain
    order = @chain.dup()
    tip = order.pop()
    order.reverse + [tip]

  -> classical_inventory(coords)
    linear = @kind.starts_with?("A")
    short = @kind.starts_with?("B")
    long = @kind.starts_with?("C")
    fork = @kind.starts_with?("D")
    if !linear && !short && !long && !fork
      return
    order = classical_order()
    remaining = {}
    coords.each -> (id,col) remaining[col.join(",")] = id
    rank = order.size
    rank.times -> (k)
      i = rank-1-k
      layer = []
      if fork && k == 0
        # The first two axes give D2 together.
        @inventory.push(layer)
        next
      if short || long
        match_pair(order,remaining,layer,i,i,long ? 1 : 0)
      j = i+1
      while j < rank || (linear && j == rank)
        match_pair(order,remaining,layer,i,j,-1)
        if !linear
          match_pair(order,remaining,layer,i,j,1)
        j += 1
      @inventory.push(layer)
    if !remaining.empty?() || coords.size != @roots.size
      raise "roots: unexpected classical coordinates"

  -> discover()
    decompose()
    positives()
    @simple.each -> (k) reflect(k)
    diagram()
    self

# Print identities in ordinary scalar Satori. A single parameterized
# commutator checks all simple coroots (including off-diagonal pairs),
# another checks every simultaneous eigenvalue at once.
+ RootCertificate
  -> new(source, g, ty, algebra, mode = :split)
    setup(source, g, ty, algebra, mode, nil)

  -> setup(@source, @g, @ty, @algebra, mode, @cubic)
    @jordan = mode != :split
    @name = @source + (@jordan ? "Herm" : "Split")
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @vec = "ℕ → " + @field
    @system = nil
    tensor = @cubic == nil ? @algebra : @cubic.tensor
    @space = DerivationSpace.new(tensor, @g.ctx, @cubic != nil).solve()
    if mode != :native && !@space.free.empty?()
      @system = DerivationRoots.new(@algebra, @g.ctx, @space).discover()
      @rank = @system.simple.size
    @n = @algebra.n
    @m = @space.free.size
    @p = []
    @m.times -> (i) @p.push("p" + (i+1).to_s)
    @lines = []

  -> lit(q)
    "(" + show_lit(mk_lit(q, @ty)) + ")"

  -> axes(v, n)
    values = []
    n.times -> (i) values.push("(" + v + " " + (i+1).to_s + ")")
    values

  -> linear(row, args)
    terms = []
    row.each -> (i, q)
      terms.push(q == Q_ONE ? args[i] : lit(q) + "*" + args[i])
    terms.empty?() ? "0" : "(" + terms.join(" + ") + ")"

  # Use indexed coordinates. Each projection has only two or three
  # arguments even for the action of a 52-parameter derivation.
  -> vector(label, args, values)
    @lines.push("-> [@name].[label] " + args + "(i : ℕ) : [@field] :=")
    values.each_with_index -> (expr, i)
      if expr != "0"
        @lines.push("    if i = " + (i+1).to_s + " then " + expr + " else")
    @lines.push("    0")

  -> bilinear(label, args, polys, names)
    body = polys.map -> (p) discovery_named_expression(p, @g.ctx, @ty, names)
    vector(label, "([args] : [@vec]) ", body)

  -> laws(label, args, lhs, rhs, defs)
    names = defs.map -> (key) @name + "." + key
    @n.times -> (idx)
      i = idx+1
      statement = lhs.replace("@", i.to_s) + " = " + rhs.replace("@", i.to_s)
      @lines.push("+ [@name].[label][i] ([args] : [@vec]) : " + statement)
      @lines.push("  simp only \[" + names.join(", ") + "] <;> ring")

  -> transform(label, columns)
    rows = @g.zero(@n)
    columns.each_with_index -> (column, j)
      column.each -> (i, q) rows[i][j] = q
    x = axes("x", @n)
    vector(label, "(x : [@vec]) ", rows.map(-> (row) linear(row,x)))

  -> split_laws()
    transform("back", @algebra.columns)
    transform("forward", @algebra.inverse)
    b = @name + ".back"
    f = @name + ".forward"
    laws("inverse", "x", "[f] ([b] x) @", "x @", ["back","forward"])
    laws("recover", "x", "[b] ([f] x) @", "x @", ["back","forward"])
    args = (axes("[b] x", @n) + axes("[b] y", @n)).join(" ")
    @n.times -> (k)
      i = k+1
      @lines.push("+ [@name].transport[i] (x y : [@vec]) : [b] ([@name].op x y) [i] = [@source].mul[i] " + args)
      @lines.push("  simp only \[[@name].op, [b], [@source].mul[i]] <;> ring")

  -> algebra_laws()
    bilinear("op", "x y", @algebra.polynomials(@g.ctx), axes("x",@n)+axes("y",@n))
    unit = Array.new(@n, "0")
    @algebra.unit.each -> (k, _) unit[k] = "1"
    vector("one", "", unit)
    op = @name + ".op"
    laws("unit", "x", "[op] [@name].one x @", "x @", ["op","one"])
    if @jordan
      laws("comm", "x y", "[op] x y @", "[op] y x @", ["op"])
      laws("jordan", "x y", "[op] ([op] x x) ([op] x y) @", "[op] x ([op] ([op] x x) y) @", ["op"])
    else
      split_laws()

  -> derivations()
    bilinear("derive", "p x", @space.action, axes("p",@m)+axes("x",@n))
    d = @name + ".derive"
    op = @name + ".op"
    if @cubic == nil
      laws("leibniz", "p x y", "[d] p ([op] x y) @", "[op] ([d] p x) y @ + [op] x ([d] p y) @", ["op","derive"])
    else
      op = @name + ".polar"
      bilinear("dual", "p x", @cubic.dual_action(@space), axes("p",@m)+axes("x",@n))
      laws("preserve", "p x y", "[@name].dual p ([op] x y) @", "[op] ([d] p x) y @ + [op] x ([d] p y) @", ["polar","derive","dual"])
    independent()

  -> independent()
    d = @name + ".derive"
    @lines.push("-> [@name].basis (j i : ℕ) : [@field] := if i = j then 1 else 0")
    @space.free.each_with_index -> (id, k)
      i = id / @n + 1
      j = id % @n + 1
      @lines.push("+ [@name].independent" + (k+1).to_s + " (p : [@vec]) : [d] p ([@name].basis [j]) [i] = p " + (k+1).to_s)
      @lines.push("  simp only \[[d], [@name].basis] <;> ring")

  # Conversely specialize the product rule for an arbitrary matrix
  # at just the basis pairs used by elimination. One polynomial
  # combination per output proves the entire row, including zeros.
  -> span()
    matrix = "ℕ → " + @vec
    terms = []
    @n.times -> (j) terms.push("l i " + (j+1).to_s + "*x " + (j+1).to_s)
    @lines.push("-> [@name].applyMatrix (l : [matrix]) (x : [@vec]) (i : ℕ) : [@field] := " + terms.join(" + "))
    entries = @space.free.map -> (id) "l " + (id / @n + 1).to_s + " " + (id % @n + 1).to_s
    vector("read", "(l : [matrix]) ", entries)
    d = @name + ".applyMatrix l"
    op = @name + ".op"
    basis = @name + ".basis"
    output = d
    expand = "[@name].applyMatrix, [op], [basis]"
    if @cubic != nil
      op = @name + ".polar"
      output = @name + ".dualMatrix l"
      expand = "[@name].applyMatrix, [@name].dualMatrix, [op], [basis]"
      terms = []
      @n.times -> (j) terms.push("l " + (j+1).to_s + " i*x " + (j+1).to_s)
      @lines.push("-> [@name].dualMatrix (l : [matrix]) (x : [@vec]) (i : ℕ) : [@field] := -(" + terms.join(" + ") + ")")
    @n.times -> (i)
      @lines.push("+ [@name].span" + (i+1).to_s + " (l : [matrix]) (x : [@vec])")
      @lines.push("    (law : ∀ a b : [@vec], ∀ k : ℕ, [output] ([op] a b) k = [op] ([d] a) b k + [op] a ([d] b) k)")
      @lines.push("    : [d] x " + (i+1).to_s + " = [@name].derive ([@name].read l) x " + (i+1).to_s)
      used = {}
      proof = []
      @n.times -> (j)
        rule = @space.pivots[i*@n+j]
        if rule == nil
          next
        rule[1].each -> (idx, q)
          if used[idx] == nil
            sample = @space.samples[idx]
            used[idx] = "s" + idx.to_s
            @lines.push("  have s[idx] := law ([basis] " + (sample[1]+1).to_s + ") ([basis] " + (sample[2]+1).to_s + ") " + (sample[0]+1).to_s)
          proof.push("(" + lit(q) + "*x " + (j+1).to_s + ")*s[idx]")
      # Bound each simplification independently of the number of pivots.
      hypotheses = used.values
      start = 0
      while start < hypotheses.size
        count = hypotheses.size-start > 3 ? 3 : hypotheses.size-start
        @lines.push("  simp only \[[expand]] at " + hypotheses[start...start+count].join(" "))
        start += count
      @lines.push("  simp only \[[@name].applyMatrix, [@name].derive, [@name].read]")
      @lines.push("  linear_combination " + proof.join(" + "))

  -> commutator(a, b)
    d = @name + ".derive"
    "[d] [a] ([d] [b] x) @ - [d] [b] ([d] [a] x) @"

  -> diagonal(i, vars)
    row = {}
    @system.coroots.each_with_index -> (h, j)
      if !q_zero?(h[i])
        row[j] = h[i]
    linear(row, vars)

  -> roots()
    a = axes("a", @rank)
    b = axes("b", @rank)
    e = Array.new(@m, "0")
    f = Array.new(@m, "0")
    ab = []
    @system.simple.each_with_index -> (k, i)
      e[k] = a[i]
      pair = @system.opposite[i]
      f[pair[0]] = lit(pair[1]) + "*" + b[i]
      ab.push("(" + a[i] + "*" + b[i] + ")")
    vector("plus", "(a : [@vec]) ", e)
    vector("minus", "(b : [@vec]) ", f)
    h = Array.new(@m, "0")
    @system.diagonal.each -> (k)
      h[k] = diagonal(@space.free[k] / @n, a)
    vector("h", "(a : [@vec]) ", h)
    comm = commutator("([@name].plus a)", "([@name].minus b)")
    @n.times -> (k)
      i = k+1
      @lines.push("+ [@name].coroot[i] (a b x : [@vec]) : " + comm.replace("@", i.to_s) + " = " + diagonal(k,ab) + "*x [i]")
      @lines.push("  simp only \[[@name].derive, [@name].plus, [@name].minus] <;> ring")
      @lines.push("+ [@name].torus[i] (a x : [@vec]) : [@name].derive ([@name].h a) x [i] = " + diagonal(k,a) + "*x [i]")
      @lines.push("  simp only \[[@name].derive, [@name].h] <;> ring")
    scaled = Array.new(@m, "0")
    @system.roots.each -> (k)
      weight = {}
      @system.coroots.each_with_index -> (v, i)
        q = @system.evaluate(v,k)
        if !q_zero?(q)
          weight[i] = q
      scaled[k] = linear(weight,a) + "*p " + (k+1).to_s
    vector("scale", "(a p : [@vec]) ", scaled)
    laws("eigen", "a p x", commutator("([@name].h a)", "p"), "[@name].derive ([@name].scale a p) x @", ["derive","h","scale"])

  # Read the weights back from the actual diagonal action. The
  # reflection permutation must obey s_i(b) = b - b(H_i) a_i.
  -> reflection_laws()
    vector("ones", "", Array.new(@m, "1"))
    @lines.push("-> [@name].weight (a : [@vec]) (i : ℕ) : [@field] := [@name].scale a [@name].ones i")
    w = @name + ".weight"
    @system.simple.each_with_index -> (k, i)
      point = "([@name].basis " + (i+1).to_s + ")"
      @system.simple.each_with_index -> (r, j)
        value = lit([@system.cartan[i][j],1])
        @lines.push("+ [@name].cartan[i]_[j] : [w] [point] " + (r+1).to_s + " = " + value)
        @lines.push("  simp only \[[w], [@name].basis, [@name].scale, [@name].ones] <;> ring")
      @system.roots.each -> (r)
        j = r+1
        target = @system.reflections[i][r]+1
        @lines.push("+ [@name].reflect[i]_[j] (a : [@vec]) : [w] a [target] = [w] a [j] - [w] [point] [j]*[w] a " + (k+1).to_s)
        @lines.push("  simp only \[[w], [@name].basis, [@name].scale, [@name].ones] <;> ring")

  -> report(label = nil)
    if label == nil
      label = @cubic == nil ? "derivations" : "stabilizer"
    @lines.push("-- [@name] dimension [@n] [label] [@m] rank [@rank] roots " + @system.roots.size.to_s + " type " + @system.kind)
    @system.roots.each -> (k)
      coords = @system.coroots.map -> (v) @system.evaluate(v,k)[0]
      @lines.push("-- [@name] root " + @p[k] + " " + coords.join(" "))
    @system.simple.each_with_index -> (k, i)
      @lines.push("-- [@name] simple " + @p[k] + " " + @system.cartan[i].join(" "))
      image = @system.roots.map -> (j) @p[@system.reflections[i][j]]
      @lines.push("-- [@name] reflection " + @p[k] + " " + image.join(" "))

    @lines.push("-- [@name] heights " + @system.heights.join(" "))
    @system.inventory.each_with_index -> (layer,i)
      ids = layer.map(-> (k) @p[k])
      @lines.push("-- [@name] layer [i] " + ids.join(" "))
    if !@system.chain.empty?()
      path = []
      prev = nil
      @system.chain.each_with_index -> (i, index)
        if @system.branch != nil && index == @system.chain.size-1
          path.push("with branch " + @p[@system.simple[@system.branch]] + " —")
        elsif prev != nil
          a = -@system.cartan[prev][i]
          b = -@system.cartan[i][prev]
          path.push(a == b ? "—" : (a > b ? (a == 3 ? "⇚" : "⇐") : (b == 3 ? "⇛" : "⇒")))
        path.push(@p[@system.simple[i]])
        prev = i
      @lines.push("-- [@name] Dynkin " + path.join(" "))

  -> emit()
    if @system == nil
      @lines.push("-- [@name] dimension [@n] derivations [@m]")
    else
      report()
    algebra_laws()
    if @m > 0
      derivations()
      span()
    if @system != nil
      roots()
      reflection_laws()
    @lines.join("\n")

# A statement can ask for a split norm in paired coordinates without
# specifying a multiplication. Write each hyperbolic plane in two
# recovered eigenvectors, absorbing the requested scale in one of them.
+ HyperbolicWitness
  -> pairs(target, fs, axes, ty)
    ctx = RingCtx.new(ty.name)
    fs.each -> (f) ctx.atom(mk_apps(f, axes))
    seen = {}
    out = []
    ring_norm(target, ty.name, ctx).each -> (id, q)
      m = ctx.monos[id]
      if m.size != 4 || m[1] != 1 || m[3] != 1 || m[2] > fs.size || seen[m[0]] || seen[m[2]]
        return nil
      seen[m[0]] = true
      seen[m[2]] = true
      out.push([m[0]-1,m[2]-1,q])
    seen.size == fs.size ? out : nil

  -> propose(fs, axes, ty, body)
    left = body.a.b
    right = body.b
    budget = [512]
    [left,right].each -> (t) recurrence_ring_cost(t, ty.name, budget, 4, 128)
    blocks = pairs(left,fs,axes,ty)
    if blocks == nil
      blocks = pairs(right,fs,axes,ty)
      right = left
    if blocks == nil
      return nil
    n = axes.size
    g = ActionGrammar.new(n, RingCtx.new(ty.name))
    axes.each -> (x) g.ctx.atom(x)
    chart = FormSearch.new(g).discover(ring_norm(right, ty.name, g.ctx))
    if chart == nil || chart.algebra.n != n
      return nil
    basis = SplitBasis.new(chart.algebra).build()
    if basis == nil
      return nil
    coords = g.zero(n)
    basis.inverse.each_with_index -> (col, i)
      col.each -> (j,q) poly_add_scaled!(coords[j], chart.encode[i], q)
    values = g.zero(n)
    blocks.each_with_index -> (pair, i)
      w = Q_ZERO
      basis.columns[2*i].each -> (j, a)
        b = basis.columns[2*i+1][j]
        w = q_add(w, q_mul(chart.algebra.weights[j], q_mul(a,b)))
      values[pair[0]] = coords[2*i]
      values[pair[1]] = poly_scale(coords[2*i+1], q_div(q_add(w,w), pair[2]))
    functions = values.map -> (p) discovery_function(p, g.ctx, ty, n)
    "use " + functions.join(", ")
