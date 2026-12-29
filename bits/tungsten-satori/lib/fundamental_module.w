# Generate the irreducible highest-weight module of a fundamental
# weight or a supplied dominant integral weight. Input is a finite
# Cartan matrix, with coroots indexing rows.
# No weight multiplicities, root lengths or model dimensions are inputs.
+ FundamentalModule
  ro :weights, :up, :down, :action, :parents, :minuscule

  -> new(@cartan, node, @limit = nil)
    @rank = @cartan.size
    if type(node) == "Array"
      if node.size != @rank || !node.all?(-> (x) x.is_a?(Integer) && x >= 0)
        raise "roots: expected a dominant integral highest weight"
      head = node.dup()
    else
      if !node.is_a?(Integer) || node < 0 || node >= @rank
        raise "roots: invalid fundamental node"
      head = Array.new(@rank,0)
      head[node] = 1
    @weights = [head]
    @parents = [nil]
    @up = []
    @down = []
    @rank.times -> (_)
      @up.push([{}])
      @down.push([])
    @spaces = {}

  # Check before publishing a new independent column. Dependent paths
  # at the dimension limit are still valid.
  -> check_size(k)
    if @limit != nil && k >= @limit
      raise "roots: dimension exceeds "+@limit.to_s

  # All E_j F_i v are known one level earlier, by
  # E_j F_i v = F_i E_j v + delta_ij H_i v. At a nonhighest weight
  # the joint raising map is injective in an irreducible module. Thus
  # dependencies of these columns are exactly the relations needed
  # to identify different lowering paths, including multiple weights.
  -> lower(k,i)
    column = {}
    @rank.times -> (j)
      @up[j][k].each -> (p,q)
        @down[i][p].each -> (u,c)
          poly_add_scaled!(column,{u*@rank+j => c},q)
    d = @weights[k][i]
    if d != 0
      poly_add_scaled!(column,{k*@rank+i => [d,1]},Q_ONE)
    if column.empty?()
      return {}
    weight = []
    @rank.times -> (j) weight.push(@weights[k][j]-@cartan[j][i])
    key = weight.join(",")
    if @spaces[key] == nil
      @spaces[key] = SparseConstraints.new()
    space = @spaces[key]
    id = @weights.size
    size = space.samples.size
    space.eliminate(column.dup(),id)
    if space.samples.size > size
      check_size(id)
      @weights.push(weight)
      @parents.push([k,i])
      @rank.times -> (j) @up[j].push({})
      column.each -> (u,q) @up[u%@rank][id][u / @rank] = q
      return {id => Q_ONE}
    # The reduced rows carry their coordinates on the accepted columns.
    coords = {}
    column.each -> (u,q)
      row = space.pivots[u]
      if row != nil
        poly_add_scaled!(coords,row[1],q)
    out = {}
    coords.each -> (j,q) out[space.samples[j]] = q
    out

  # For a minuscule highest weight every simple string has at most
  # two entries. Lowering at label 1 is an unscaled reflection. Build
  # each weight once, retaining all edges even when paths coalesce.
  # A longer string abandons the trial before publishing any columns.
  -> try_minuscule()
    orbit = [@weights[0]]
    seen = {@weights[0].join(",") => 0}
    edges = []
    parents = [nil]
    k = 0
    while k < orbit.size
      w = orbit[k]
      w.each_with_index -> (d,i)
        if d != 1
          next
        image = []
        @rank.times -> (j)
          v = w[j]-@cartan[j][i]
          if v < -1 || v > 1
            return false
          image.push(v)
        key = image.join(",")
        id = seen[key]
        if id == nil
          id = orbit.size
          check_size(id)
          seen[key] = id
          orbit.push(image)
          parents.push([k,i])
        edges.push([k,i,id])
      k += 1
    up = []
    down = []
    @rank.times -> (i)
      up.push(orbit.map(-> (_) ({})))
      down.push(orbit.map(-> (_) ({})))
    edges.each -> (edge)
      j,i,t = edge
      up[i][t] = {j => Q_ONE}
      down[i][j] = {t => Q_ONE}
    orbit.each_with_index -> (w,j)
      w.each_with_index -> (d,i)
        if (d == -1) != !up[i][j].empty?()
          return false
    @weights = orbit
    @parents = parents
    @up = up
    @down = down
    true

  -> build()
    @minuscule = @weights[0].all?(-> (x) x <= 1) && try_minuscule()
    if @minuscule
      return self
    k = 0
    while k < @weights.size
      @rank.times -> (i) @down[i].push(lower(k,i))
      k += 1
    self

  # Matrices are arrays of sparse columns in the generated basis.
  -> commutator(x,y,k)
    operator_commutator(x,y,k)

  -> diagonal(coords,i)
    cols = []
    @weights.each_with_index -> (weight,k)
      value = Q_ZERO
      weight.each_with_index -> (w,j)
        if w != 0 && coords[j][i] != nil
          value = q_add(value,q_mul([w,1],coords[j][i]))
      cols.push(q_zero?(value) ? {} : {k => value})
    cols

  # Generate the Cartan too, then compare it with the independently
  # discovered coroot coordinates. No basis vector is a required seed.
  -> extend(lie,coords,paths = nil)
    if paths == nil
      paths = fundamental_paths(lie)
    ops = []
    @rank.times -> (i)
      ops.push(@up[i])
      ops.push(@down[i])
    @action = paths.evaluate(ops)
    lie.roots.diagonal.each_with_index -> (k,i)
      if @action[k] != diagonal(coords,i)
        raise "roots: commutator disagrees with Cartan action"
    self

  # Pair a highest vector with a lowest vector of the dual, then
  # propagate by <F_i v,w> = -<v,F_i w>. A lowering tree supplies
  # all rows. The certificate checks invariance for the full algebra.
  -> lowest(other)
    if @weights.size != other.weights.size
      return nil
    target = @weights[0].map(-> (v) -v)
    other.weights.each_with_index -> (w,k)
      if w == target && other.down.all?(-> (op) op[k].empty?())
        return k
    nil

  -> pairing(other,start)
    rows = [{start => Q_ONE}]
    @parents.each_with_index -> (edge,k)
      if k == 0
        next
      prev = rows[edge[0]]
      row = {}
      other.down[edge[1]].each_with_index -> (col,j)
        s = Q_ZERO
        col.each -> (p,q)
          if prev[p] != nil
            s = q_sub(s,q_mul(q,prev[p]))
        if !q_zero?(s)
          row[j] = s
      rows.push(row)
    rows

  -> verify(table)
    @action.each_with_index -> (x,i)
      @action.each_with_index -> (y,j)
        if i < j
          row = table[i][j]
          @weights.size.times -> (k)
            value = commutator(x,y,k)
            if row != nil
              row.each -> (u,q) poly_add_scaled!(value,@action[u][k],q_neg(q))
            if !value.empty?()
              raise "roots: fundamental action violates bracket"

# Search for a short product with image the highest line. Starting
# from the first coordinate functional, compose with positive root
# vectors. Prefer the largest increase in lowering depth at each step.
# At maximal depth only the highest output row can still be nonzero.
+ FundamentalOrbit < SimpleOrbit
  -> new(model)
    @table = model.action
    @n = model.weights.size
    @seed = 0
    @image = {0 => Q_ONE}
    @steps = []
    @depth = [0]
    model.parents.each -> (parent)
      if parent != nil
        @depth.push(@depth[parent[0]]+1)

  -> word()
    @steps.reverse()

  -> discover()
    level = 0
    while level < @depth[-1]
      best = level
      op = nil
      row = nil
      @table.size.times -> (k)
        v = action(k,@image,true)
        if !v.empty?() && @depth[v.keys[0]] > best
          best = @depth[v.keys[0]]
          op = k
          row = v
      if op == nil
        raise "roots: failed to isolate highest line"
      @steps.push(op)
      @image = row
      level = best
    @span = orbit({0 => Q_ONE},false)
    @dual = orbit(@image,true)
    if @span.samples.size != @n || @dual.samples.size != @n
      raise "roots: incomplete fundamental orbit"
    self

# Reindex the actual Weyl traversal, retaining its simple-root prefix.
# The checker can reuse this table for any realization with the same
# coroot evaluations. Its graph convention is minus the Cartan matrix.
+ CartanInventory
  ro :rows, :edges, :top, :node

  -> new(system)
    @rank = system.simple.size
    @signed_kind = nil
    if system.kind.starts_with?("D")
      @signed_kind = 0
    elsif system.kind.starts_with?("B")
      @signed_kind = 1
    elsif system.kind.starts_with?("C")
      @signed_kind = 2
    @entries = system.cartan.map -> (row) row.map(-> (v) -v)
    if @signed_kind != nil
      order = system.classical_order()
      @ordered = order.map -> (i) order.map(-> (j) @entries[i][j])
    index = {}
    @rows = []
    @top = 0
    height = 0
    system.traversal.each_with_index -> (k,b)
      index[k] = b
      row = system.coordinates[k]
      @rows.push(row)
      level = 0
      row.each -> (v) level += v
      if level > height
        @top = b
        height = level
    @edges = system.traversal.map -> (k)
      system.reflections.map -> (perm) index[perm[k]]
    @node = nil
    highest = system.traversal[@top]
    support = 0
    system.coroots.each_with_index -> (h,j)
      value = system.evaluate(h,highest)[0]
      if value != 0
        support += 1
        if value == 1
          @node = j
    if support != 1
      @node = nil

  -> table(lines,name,rows,field)
    parts = []
    rows.each_with_index -> (row,i)
      cols = []
      row.each_with_index -> (v,j)
        if v != 0
          cols.push("if j = "+j.to_s+" then "+v.to_s+" else ")
      parts.push("if i = "+i.to_s+" then ("+cols.join("")+"0) else ")
    lines.push("-> "+name+" (i j : ℕ) : "+field+" := "+parts.join("")+"0")

  -> emit(lines,name)
    table(lines,name+".rootEntries",@entries,"ℝ")
    table(lines,name+".rootCoordinates",@rows,"ℝ")
    table(lines,name+".rootNext",@edges,"ℕ")
    args = @rank.to_s+" "+name+".rootEntries "+@rows.size.to_s+" "+name+".rootCoordinates"
    checked = args+" "+name+".rootNext"
    lines.push("+ "+name+".inventory : stock.check "+checked)
    lines.push("  unfold stock.check")
    lines.push("  decide")
    lines.push("+ "+name+".rootCensus : diagram.Count "+args)
    lines.push("  exact diagram.count "+checked+" "+name+".inventory")
    # Row i acts on column j. Keep both directions of unequal bonds.
    orders = []
    @entries.each_with_index -> (row,i)
      values = []
      row.each_with_index -> (v,j) values.push(i == j ? 0 : 1+v)
      orders.push(values)
    table(lines,name+".serreOrders",orders,"ℕ")
    lines.push("+ "+name+".serre : diagram.Serre "+@rank.to_s+" "+name+".rootEntries "+name+".serreOrders")
    lines.push("  apply diagram.serre")
    lines.push("  unfold diagram.orders")
    lines.push("  decide")
    if @signed_kind != nil
      table(lines,name+".standardEntries",@ordered,"ℝ")
      order = @rank.to_s+" "+@signed_kind.to_s+" "+name+".standardEntries"
      lines.push("+ "+name+".ordered : signed.standard "+order)
      lines.push("  unfold signed.standard")
      lines.push("  decide")
      lines.push("+ "+name+".signed : diagram.Signed "+order+" "+@rows.size.to_s)
      lines.push("  exact diagram.signed "+order+" "+@rows.size.to_s+" "+name+".ordered (by unfold signed.half; decide)")
    if @node != nil
      label = @top.to_s+" "+@node.to_s
      lines.push("+ "+name+".adjointMark : stock.mark "+args+" "+label)
      lines.push("  unfold stock.mark")
      lines.push("  decide")
      lines.push("+ "+name+".fundamentalAdjoint : diagram.Action "+args+" "+label)
      lines.push("  exact diagram.action "+checked+" "+name+".inventory "+label+" "+name+".adjointMark")

  # The same lowering traversal supplies the abstract weight table
  # and the basis order used in the concrete action matrices.
  -> minuscule(lines,name,i,weights)
    op = name+".rep"+(i+1).to_s
    table(lines,op+"Weights",weights,"ℝ")
    args = @rank.to_s+" "+name+".rootEntries "+i.to_s+" "+weights.size.to_s+" "+op+"Weights"
    lines.push("+ "+op+"Short : mini.check "+args)
    lines.push("  unfold mini.check")
    lines.push("  decide")
    lines.push("+ "+op+"Labels : diagram.Weights "+args)
    lines.push("  apply diagram.weights")
    lines.push("  exact mini.certify "+args+" (by unfold mini.bonds; decide) (by decide) "+op+"Short")

  -> vector(lines,name,values,field)
    parts = []
    values.each_with_index -> (v,i)
      parts.push("if i = "+i.to_s+" then "+v.to_s+" else ")
    lines.push("-> "+name+" (i : ℕ) : "+field+" := "+parts.join("")+"0")

  # Read the arrow indices directly from the two sparse generator
  # matrices. Parity on the lowering tree determines every sign.
  -> pairing(lines,name,i,model)
    op = name+".rep"+(i+1).to_s
    index = {}
    paths = []
    colors = [1]
    model.weights.each_with_index -> (row,b)
      index[row.join(",")] = b
      if b > 0
        colors.push(-colors[model.parents[b][0]])
      path = []
      row.each_with_index -> (s,j)
        if s == 0
          path.push(b)
        else
          col = s == 1 ? model.down[j][b] : model.up[j][b]
          path.push(col.keys[0])
      paths.push(path)
    opposite = model.weights.map -> (row)
      neg = row.map -> (x) -x
      index[neg.join(",")]
    sign = 0
    if opposite[0] == nil
      opposite = []
      model.weights.size.times -> (b) opposite.push(b)
    else
      sign = colors[opposite[0]]
    table(lines,op+"Step",paths,"ℕ")
    vector(lines,op+"Opposite",opposite,"ℕ")
    vector(lines,op+"Color",colors,"ℝ")
    args = @rank.to_s+" "+name+".rootEntries "+paths.size.to_s+" "+op+"Weights "+op+"Step "+op+"Opposite "+op+"Color ("+sign.to_s+")"
    lines.push("+ "+op+"Form : polar.check "+args)
    lines.push("  unfold polar.check")
    lines.push("  decide")
    lines.push("+ "+op+"Paired : diagram.Paired "+args+" "+i.to_s)
    lines.push("  exact diagram.paired "+args+" "+i.to_s+" "+op+"Labels "+op+"Form")
    lines.push("+ "+op+"Descent : diagram.Descends "+args+" "+i.to_s)
    lines.push("  exact diagram.descend "+args+" "+i.to_s+" "+op+"Labels "+op+"Short "+op+"Form (by unfold mini.bonds; decide)")

# Print the full action in the same coordinates as the reconstructed
# Lie algebra. Each row checks the bracket for arbitrary algebra elements
# and the highest-weight equations for the first coordinate vector.
+ FundamentalCertificate < CubicCertificate
  -> new(@name,@ty,@lines,@lie)
    @field = @ty.name == "rat" ? "ℚ" : "ℝ"
    @vec = "ℕ → "+@field

  -> emit(coords)
    system = @lie.roots
    census = CartanInventory.new(system)
    census.emit(@lines,@name)
    modules = []
    paths = fundamental_paths(@lie)
    @lines.push("-- [@name] operator paths generators "+paths.letters.size.to_s+" rank "+paths.rank.to_s+" depth "+paths.depth.to_s+" checks "+paths.checks.size.to_s)
    # Recover the smallest action in the actual node order. For E6
    # also take its dual, whose head is the negative lowest weight.
    defining = nil
    if system.kind == "F4"
      defining = HighestSearch.new(system.cartan).find(26,nil,1).model
    if system.kind == "E6"
      defining = HighestSearch.new(system.cartan).find(27,nil,0).model
    system.simple.each_with_index -> (root,i)
      model = defining
      if defining != nil && defining.weights[0][i] == 0
        if system.kind != "E6" || defining.weights.last[i] != -1
          next
        model = nil
      model = model || FundamentalModule.new(system.cartan,i).build()
      model.extend(@lie,coords,paths)
      modules.push([i,model])
      if model.minuscule
        census.minuscule(@lines,@name,i,model.weights)
        census.pairing(@lines,@name,i,model)
      certificate(model,i,root)
      proof = FundamentalOrbit.new(model).discover()
      SimpleCertificate.new(@name+".rep"+(i+1).to_s,@ty,@lines,proof,@name).emit()
    modules.each -> (entry)
      i,model = entry
      found = false
      modules.each -> (dual)
        j,other = dual
        start = model.lowest(other)
        if start != nil
          if found
            raise "roots: ambiguous dual module"
          found = true
          if i <= j
            form(model.pairing(other,start),i+1,j+1)
      if !found
        raise "roots: missing dual module"

  -> form(rows,i,j)
    # RationalBasis takes columns, so this inverts the transpose and
    # recovers every coordinate by testing in the first argument.
    basis = RationalBasis.new(rows).solve()
    if basis == nil
      raise "roots: degenerate fundamental pairing"
    tag = "rep[i]"
    h = @name
    @lines.push("-- [h] dual [tag] rep[j]")
    pair = "[h].[tag]Pair"
    terms = []
    dot = []
    ys = axes("y",rows.size)
    rows.each_with_index -> (row,k)
      x = "(x "+(k+1).to_s+")"
      dot.push(x+"*"+ys[k])
      terms.push(x+"*"+linear(row,ys))
    scalar(tag+"Pair","x y",sum_tree(terms))
    xs = axes("x",rows.size)
    vector(tag+"Dual","(x : [@vec]) ",basis.inverse.map(-> (row) linear(row,xs)))
    identity(tag+"Perfect","x y","[pair] ([h].[tag]Dual x) y = "+sum_tree(dot),[tag+"Pair",tag+"Dual"])
    if i == j
      k = rows[0].keys[0]
      sign = rows[k][0]
      if sign != Q_ONE && sign != Q_NEG_ONE
        raise "roots: inconsistent duality sign"
      identity(tag+"Sign","x y","[pair] x y = "+lit(sign)+"*[pair] y x",[tag+"Pair"])
    defs = i == j ? [tag+"Pair",tag] : [tag+"Pair",tag,"rep[j]"]
    identity(tag+"Invariant","a x y","[pair] ([h].[tag] a x) y + [pair] x ([h].rep[j] a y) = 0",defs)

  -> certificate(model,i,root)
    n = model.weights.size
    h = @name
    label = "rep"+(i+1).to_s
    op = h+"."+label
    @lines.push("-- [h] module [label] highest p"+(root+1).to_s+" dimension [n]")
    if model.minuscule
      @lines.push("-- [h] minuscule [label] orbit [n]")
    rows = []
    n.times -> (_) rows.push([])
    model.action.each_with_index -> (matrix,j)
      matrix.each_with_index -> (col,k)
        arg = "(a "+(j+1).to_s+"*x "+(k+1).to_s+")"
        col.each -> (u,q)
          rows[u].push(q == Q_ONE ? arg : lit(q)+"*"+arg)
    vector(label,"(a x : [@vec]) ",rows.map(-> (terms) sum_tree(terms)))
    defs = [label,"bracket"]
    @lie.n.times -> (j) defs.push("b"+(j+1).to_s)
    n.times -> (k)
      j = k+1
      identity(label+"Bracket"+j.to_s,"a b x","[op] ([h].bracket a b) x [j] = [op] a ([op] b x) [j] - [op] b ([op] a x) [j]",defs)
      head = "([h].basis 1)"
      rhs = k == 0 ? "a "+(i+1).to_s : "0"
      identity(label+"Weight"+j.to_s,"a","[op] ([h].torus a) [head] [j] = "+rhs,[label,"torus","basis"])
      identity(label+"Highest"+j.to_s,"a","[op] ([h].plus a) [head] [j] = 0",[label,"plus","basis"])
