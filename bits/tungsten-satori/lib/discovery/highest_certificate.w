+ HighestNotation
  -> number(q)
    if q[1] == 1
      return q[0].to_s
    "("+q[0].to_s+"/"+q[1].to_s+")"

  -> sparse(key,parts)
    parts.empty?() ? "0" : "\[" + key + ";" + parts.join(",") + "\]"

  -> select(key,entries)
    parts = []
    entries.each_with_index -> (value,i)
      if value != "0"
        parts.push(i.to_s+"=>"+value)
    sparse(key,parts)

  -> rows(table)
    entries = table.map -> (row)
      parts = []
      row.keys.sort.each -> (k)
        parts.push(k.to_s+"=>"+number(row[k]))
      sparse("k",parts)
    select("b",entries)

  -> matrix(lines,name,table)
    lines.push("-> "+name+" (b k : ℕ) : ℝ := "+rows(table))

  -> tensor(lines,name,ops)
    entries = ops.map(-> (table) rows(table))
    lines.push("-> "+name+" (i b k : ℕ) : ℝ := "+select("i",entries))

  -> labels(lines,name,table)
    entries = table.map(-> (row) select("k",row.map(-> (v) v.to_s)))
    lines.push("-> "+name+" (b k : ℕ) : ℝ := "+select("b",entries))

  -> naturals(lines,h,table)
    entries = table.map(-> (row) select("k",row.map(-> (j) j.to_s)))
    lines.push("-> [h] (b k : ℕ) : ℕ := "+select("b",entries))

  -> root_table(search)
    pos = search.positive.map(-> (p) p[0])
    all = pos + pos.map(-> (v) v.map(-> (a) -a))
    ids = {}
    all.each_with_index -> (v,i) ids[v.join(",")] = i
    transitions = all.map -> (v)
      row = []
      @rank.times -> (i)
        w = v.dup()
        w[i] -= search.pairing(v,i)
        row.push(ids[w.join(",")])
      row
    [pos,all,transitions]

  -> inventory(lines,search,key)
    pos,_,transitions = root_table(search)
    lines.push("-> [key] (b k : ℕ) : ℕ := "+select("b",pos.map(-> (v) select("k",v.map(-> (a) a.to_s)))))
    lines.push("-> highest.next (b k : ℕ) : ℕ := "+select("b",transitions.map(-> (v) select("k",v.map(-> (a) a.to_s)))))
    lines.push("+ highest.inventory : weyl.inventory "+@rank.to_s+" "+pos.size.to_s+" highest.a [key] highest.next")
    lines.push("  unfold weyl.inventory")
    lines.push("  decide")

# Synthesize a finite highest-weight certificate from a Cartan
# matrix and labels. Rows in a repeated weight space need not be monomial.
+ HighestCertificate < HighestNotation
  ro :model, :recovery

  -> new(@cartan,weight,limit = nil,allow_trivial = false)
    @model = FundamentalModule.new(@cartan,weight,limit).build()
    if !allow_trivial && @model.weights[0].all?(-> (x) x == 0)
      raise "roots: the trivial module is not faithful"
    @rank = @cartan.size
    @size = @model.weights.size
    @raising = @model.up.map(-> (cols) RationalBasis.new(cols).rows)
    @lowering = @model.down.map(-> (cols) RationalBasis.new(cols).rows)
    @recovery = []
    # Before row b, only outputs with indices below b are available.
    # Reduce the rows incrementally, retaining the sampled (node,row)
    # for every pivot. The proof checker verifies each left inverse.
    sys = SparseConstraints.new()
    @size.times -> (b)
      rows = []
      @rank.times -> (_) rows.push({})
      if b > 0
        @raising.each_with_index -> (op,i)
          sys.eliminate(op[b-1].dup(),[i,b-1])
        pivot = sys.pivots[b]
        if pivot == nil || pivot[0].size != 1
          raise "roots: raising does not separate coordinate "+b.to_s
        pivot[1].each -> (j,q)
          i,t = sys.samples[j]
          rows[i][t] = q
      @recovery.push(rows)

  -> form_sign()
    first = @model.lowest(@model)
    if first == nil
      return 0
    if @gram == nil
      @gram = @model.pairing(@model,first)
    @gram[first][0] == Q_ONE ? 1 : 2

  # Keep small tables compact. Large minuscule orbits can check the
  # mixed commutators by a single entry on either side of each row.
  -> sparse_rows?()
    @model.minuscule && @size > 10

  # Beyond this size the cubic recovery and the commutator check
  # together can exhaust the per-declaration evaluator budget.
  -> path_rows?()
    sparse_rows?() && @size > 32

  -> paths(lines,h,ext)
    dims = "[@rank] [@size] "
    lines.push("+ [h]parents : hw.parents "+dims+h+"f")
    lines.push("  unfold hw.parents")
    lines.push("  decide")
    lines.push("+ [h]recovery : hw.recovery "+dims+h+"e "+h+"r")
    lines.push("  unfold hw.recovery")
    lines.push("  decide")
    lines.push("+ [h]paths : hw.paths "+dims+h+"a "+h+"v "+h+"e "+h+"f "+h+"up "+h+"down")
    lines.push("  unfold hw.paths")
    lines.push("  decide")
    lines.push("+ [h]rows : hw.sparse "+ext)
    lines.push("  exact hw.expand "+ext+" (by decide) [h]parents [h]recovery (by decide) (by decide) [h]paths")

  -> support(lines,name,ops)
    entries = ops.map -> (matrix)
      select("k",matrix.map(-> (row) row.empty?() ? "0" : row.keys.first.to_s))
    lines.push("-> "+name+" (b k : ℕ) : ℕ := "+select("b",entries))

  -> emit_tables(lines,h)
    labels(lines,h+"v",@model.weights)
    tensor(lines,h+"e",@raising)
    tensor(lines,h+"f",@lowering)
    tensor(lines,h+"r",@recovery)

  -> emit(lines,name,paired)
    h = name+"."
    lines.push("")
    lines.push("-- "+name+" dimension "+@size.to_s)
    labels(lines,h+"a",@cartan.map(-> (row) row.map(-> (v) -v)))
    emit_tables(lines,h)
    args = @rank.to_s+" "+@size.to_s+" "+h+"a "+h+"v "+h+"e "+h+"f "+h+"r"
    if sparse_rows?()
      support(lines,h+"up",@raising)
      support(lines,h+"down",@lowering)
      ext = args+" "+h+"up "+h+"down"
      if path_rows?()
        paths(lines,h,ext)
      else
        lines.push("+ "+h+"rows : hw.sparse "+ext)
        lines.push("  unfold hw.sparse")
        lines.push("  decide")
      lines.push("+ "+h+"local : hw.check "+args)
      lines.push("  exact hw.dense "+ext+" "+h+"rows")
    else
      lines.push("+ "+h+"local : hw.check "+args)
      lines.push("  unfold hw.check")
      lines.push("  decide")
    sign = 0
    if paired
      sign = form_sign()
      if sign == 0
        raise "roots: highest weight is not self-dual"
      gram = @gram
      matrix(lines,h+"q",gram)
      # The inverse takes columns. The columns here are the rows of Q.
      inv = RationalBasis.new(gram).solve()
      if inv == nil
        raise "roots: singular highest-weight form"
      matrix(lines,h+"inv",RationalBasis.new(inv.inverse).rows)
      pair = "[@rank] [@size] [sign] [h]e [h]f [h]q [h]inv"
      if path_rows?()
        mates = gram.map(-> (row) row.keys.first.to_s)
        lines.push("-> [h]mate (b : ℕ) : ℕ := "+select("b",mates))
        lines.push("+ [h]signed : hw.signedPair [pair] [h]mate")
        lines.push("  unfold hw.signedPair")
        lines.push("  decide")
        lines.push("+ [h]form : hw.paired [pair]")
        lines.push("  exact hw.pairDense [pair] [h]mate [h]signed")
      else
        lines.push("+ [h]form : hw.paired [pair]")
        lines.push("  unfold hw.paired")
        lines.push("  decide")
    lines.push("+ "+h+"table : hw.table "+@rank.to_s+" "+h+"a "+sign.to_s+" "+@size.to_s)
    if paired
      lines.push("  exact hw.with_form "+args+" "+sign.to_s+" "+h+"q "+h+"inv "+h+"local "+h+"form")
    else
      lines.push("  exact hw.without_form "+args+" "+h+"local")

  # One exact principal specialization suffices. Its modulus exceeds
  # both sides of the proposed dimension equation, even for a bad guess.
  -> weyl(lines)
    character = WeylCharacter.new(@cartan,@model.weights)
    character.emit(lines,"highest",@model.minuscule)
    search = HighestSearch.new(@cartan)
    inventory(lines,search,"highest.coroot")
    args = @rank.to_s+" "+search.positive.size.to_s+" highest.coroot"
    depths = [0]
    @model.parents.each -> (edge)
      if edge != nil
        depths.push(depths[edge[0]]+1)
    lines.push("-> highest.head (j : ℕ) : ℕ := "+select("j",@model.weights[0].map(-> (v) v.to_s)))
    lines.push("-> highest.depth (b : ℕ) : ℕ := "+select("b",depths.map(-> (v) v.to_s)))
    lines.push("+ highest.grading : weyl.graded [@rank] [@size] highest.a highest.v highest.f highest.head highest.depth")
    lines.push("  unfold weyl.graded")
    lines.push("  decide")
    num = "weyl.value [args] highest.head"
    den = "[@size] * weyl.value [args] (fun j => 0)"
    lines.push("-> highest.modulus : ℕ := [den] + [num] + 1")
    trace = args+" highest.head [@size] highest.depth"
    lines.push("+ highest.character : weyl.character [trace] (highest.modulus+1)")
    lines.push("  unfold weyl.character")
    lines.push("  decide")
    lines.push("+ highest.dimension : [num] = [den]")
    lines.push("  exact weyl.sample [trace] highest.modulus (by decide) (by decide) highest.character")
    if @model.minuscule
      character.dimensions(lines,search,args)

  # State the labels explicitly, so the audit checks the multiplicity
  # of each reported weight against the actual Cartan operators.
  -> spectrum(lines,name)
    h = name+"."
    dims = @rank.to_s+" "+@size.to_s
    lines.push("+ "+h+"spectrum : hw.Spectrum "+dims+" "+h+"a "+h+"v")
    lines.push("  exact hw.spectrum "+dims+" "+h+"a "+h+"v "+h+"e "+h+"f "+h+"r "+h+"local")
    counts = {}
    @model.weights.each_with_index -> (label,b)
      key = label.join(",")
      if counts[key] == nil
        counts[key] = [b,0]
      counts[key][1] += 1
    counts.each -> (label,pair)
      b,count = pair
      body = select("i",@model.weights[b].map(-> (v) v.to_s))
      lines.push("-- weight "+label+" multiplicity "+count.to_s)
      lines.push("+ "+h+"weight"+b.to_s+" : hw.multiplicity "+dims+" "+h+"v (fun i => "+body+") = "+count.to_s)
      lines.push("  unfold hw.multiplicity")
      lines.push("  decide")

# Number the path first, then the remaining leaf of a fork. Coroots
# index rows. In F4 and G2 the longer simple roots come first.
-> highest_cartan(kind,n)
  family = kind.slice(0,1)
  if n < 1 || kind != family+n.to_s || !(family == "A" || ((family == "B" || family == "C") && n >= 2) ||
      (family == "D" && n >= 4) || (family == "E" && n >= 6 && n <= 8) || kind == "F4" || kind == "G2")
    raise "roots: expected a finite Dynkin type matching the labels"
  a = []
  n.times -> (i)
    a.push(Array.new(n,0))
    a[i][i] = 2
    if i > 0
      j = i-1
      if i == n-1
        if family == "D"
          j = n-3
        if family == "E"
          j = 2
      a[j][i] = -1
      a[i][j] = -1
      if (i == n-1 && family == "B") || (i == 2 && kind == "F4")
        a[i][j] = -2
      if i == n-1 && family == "C"
        a[j][i] = -2
      if kind == "G2"
        a[i][j] = -3
  a

# Search dominant weights in increasing dimension. A sorted list of added
# nodes gives every nonzero label vector once. All Weyl factors are
# positive and nondecreasing along this tree, so a dimension cutoff
# removes a whole subtree, including weights with repeated labels.
+ HighestSearch
  ro :positive

  -> new(@cartan)
    @rank = @cartan.size
    @positive = []
    seen = {}
    @rank.times -> (i)
      v = Array.new(@rank,0)
      v[i] = 1
      seen[v.join(",")] = true
      @positive.push([v,1])
    # Reflect coroots, hence use columns of the Cartan matrix.
    cursor = 0
    while cursor < @positive.size
      v,height = @positive[cursor]
      cursor += 1
      @rank.times -> (i)
        delta = pairing(v,i)
        if delta < 0
          w = v.dup()
          w[i] -= delta
          key = w.join(",")
          if !seen[key]
            seen[key] = true
            @positive.push([w,height-delta])

  -> pairing(v,i)
    delta = 0
    @rank.times -> (j) delta += @cartan[j][i]*v[j]
    delta

  -> dimension(labels,limit)
    product = Q_ONE
    @positive.each -> (v,height)
      top = height
      @rank.times -> (j) top += v[j]*labels[j]
      if top != height
        product = q_mul(product,q_make(top,height))
        if q_cmp(product,[limit,1]) > 0
          return nil
    if product[1] != 1
      raise "roots: nonintegral Weyl dimension"
    product[0]

  -> find(limit,target = nil,form = nil)
    cap = target || limit
    if cap < 2 || cap > limit || @rank >= cap
      raise "roots: no module within dimension bound"
    # Buckets keep equal dimensions in order of discovery. In particular
    # the first natural weight of A precedes its dual.
    buckets = {1 => [[Array.new(@rank,0),0]]}
    while !buckets.empty?()
      size = buckets.keys.min
      level = buckets[size]
      buckets.delete(size)
      level.each -> (entry)
        labels,start = entry
        if size > 1 && (target == nil || size == target)
          cert = HighestCertificate.new(@cartan,labels,size)
          if cert.model.weights.size != size
            raise "roots: dimension disagrees with lowering"
          if form == nil || form == cert.form_sign()
            return cert
        if size < cap
          (start...@rank).each -> (j)
            next_labels = labels.dup()
            next_labels[j] += 1
            d = dimension(next_labels,cap)
            if d != nil
              if buckets[d] == nil
                buckets[d] = []
              buckets[d].push([next_labels,j])
    raise "roots: no highest weight meets the dimension and form constraints"

# Certify all the unbounded label vectors excluded by a dimension
# query. Split on a label until the product is already too large,
# or all labels are fixed. A surviving vector refutes the query.
+ HighestGap < HighestNotation
  -> new(@cartan,@lo,@hi)
    @rank = @cartan.size
    @search = HighestSearch.new(@cartan)
    @args = @rank.to_s+" "+@search.positive.size.to_s+" highest.v"
    @range = @args+" "+@lo.to_s+" "+@hi.to_s
    @lines = ["import algebra.weyl_dimension"]
    @count = 0

  -> point(v)
    "(fun j => "+select("j",v.map(-> (a) a.to_s))+")"

  -> cover(v,i)
    x = point(v)
    d = @search.dimension(v,@hi)
    args = @range+" "+i.to_s+" "+x
    if d == nil
      proof = "weyl.above "+args+" (by decide)"
    elsif i == @rank
      if d >= @lo
        raise "roots: dimension "+d.to_s+" attained at "+v.join(",")
      proof = "weyl.below "+@range+" "+x+" (by decide)"
    else
      w = v.dup()
      w[i] += 1
      low = cover(v,i+1)
      high = cover(w,i)
      proof = "weyl.split "+args+" "+point(w)+" (by decide) (by decide) "+low+" "+high
    @count += 1
    name = "highest.box"+@count.to_s
    @lines.push("+ "+name+" : weyl.gap "+args)
    @lines.push("  exact "+proof)
    name

  -> emit()
    labels(@lines,"highest.a",@cartan.map(-> (row) row.map(-> (a) -a)))
    inventory(@lines,@search,"highest.v")
    root = cover(Array.new(@rank,0),0)
    @lines.push("+ highest.excluded (d : ℕ) (w : ℕ → ℕ) (lo : "+@lo.to_s+" ≤ d) (hi : d ≤ "+@hi.to_s+") :")
    @lines.push("    weyl.value "+@args+" w ≠ d * weyl.value "+@args+" (fun j => 0)")
    @lines.push("  exact weyl.exclude "+@range+" "+root+" d w lo hi")
    @lines.push("+ highest.noCharacter (d : ℕ) (w h : ℕ → ℕ) (lo : [@lo] ≤ d) (hi : d ≤ [@hi]) :")
    @lines.push("    ¬ (∀ q, 1 < q → weyl.character [@args] w d h q)")
    @lines.push("  intro character")
    @lines.push("  exact highest.excluded d w lo hi (weyl.dimension [@args] w d h character)")
    @lines.join("\n")

-> highest_labels(text,limit)
  v = text.split(",").map(-> (x) x.to_i)
  if v.empty?() || v.join(",") != text || v.any?(-> (x) x < 0)
    raise "roots: expected comma-separated nonnegative Dynkin labels"
  if v.size > limit || v.any?(-> (x) x >= limit)
    raise "roots: dimension exceeds "+limit.to_s
  v

-> satori_discover_highest(args)
  usage = "usage: satori discover-highest --tensor \[--max-dimension N] TYPE LEFT RIGHT or satori discover-highest \[--prove-impossible|--weyl|--casimir|--realize] \[--max-dimension N] \[--dimension N] \[--form symmetric|alternating|none] TYPE \[LABELS]"
  begin
    options = {}
    modes = ["--prove-impossible","--weyl","--tensor","--casimir","--realize"]
    i = 1
    while i+1 < args.size && args[i].starts_with?("--")
      key = args[i]
      value = args[i+1]
      if options[key] != nil
        raise usage
      if modes.include?(key)
        options[key] = true
        i += 1
        next
      if key == "--form"
        value = {"symmetric" => 1,"alternating" => 2,"none" => 0}[value]
        if value == nil
          raise usage
      elsif key == "--dimension" || key == "--max-dimension"
        if value.to_i < 1 || value.to_i.to_s != value
          raise usage
        value = value.to_i
      else
        raise usage
      options[key] = value
      i += 2
    limit = options["--max-dimension"] || 64
    if modes.count(-> (mode) options[mode]) > 1
      raise usage
    if options["--tensor"]
      if args.size != i+3 || options["--dimension"] != nil || options["--form"] != nil
        raise usage
      left = highest_labels(args[i+1],limit)
      right = highest_labels(args[i+2],limit)
      matrix = highest_cartan(args[i],left.size)
      << HighestTensor.new(matrix,left,right,limit).emit()
      return 0
    if options["--prove-impossible"]
      target = options["--dimension"]
      if args.size != i+1 || options["--form"] != nil || limit < 2 || (target != nil && (target < 2 || target > limit))
        raise usage
      kind = args[i]
      rank = kind.slice(1,kind.size-1).to_i
      matrix = highest_cartan(kind,rank)
      << HighestGap.new(matrix,target || 2,target || limit).emit()
      return 0
    if args.size == i+1 && args[i].size >= 2
      kind = args[i]
      rank = kind.slice(1,kind.size-1).to_i
      if rank >= limit
        raise "roots: dimension exceeds "+limit.to_s
      matrix = highest_cartan(kind,rank)
      cert = HighestSearch.new(matrix).find(limit,options["--dimension"],options["--form"])
    elsif args.size == i+2 && options["--dimension"] == nil && options["--form"] == nil
      labels = highest_labels(args.last,limit)
      if labels.size >= limit
        raise "roots: dimension exceeds "+limit.to_s
      matrix = highest_cartan(args[i],labels.size)
      cert = HighestCertificate.new(matrix,labels,limit)
    else
      raise usage
    base = cert.sparse_rows?() ? "algebra.highest_sparse" : "algebra.highest_pairing"
    if cert.path_rows?()
      base = "algebra.highest_paths"
    lines = ["import "+base,"-- highest labels "+cert.model.weights[0].join(",")]
    if options["--weyl"]
      lines.push("import algebra.weyl_dimension")
      lines.push("import algebra.weyl_pieri")
    if options["--realize"]
      lines.push("import algebra.weyl_quotient")
    elsif options["--casimir"]
      lines.push("import algebra.weyl_casimir")
    cert.emit(lines,"highest",cert.model.lowest(cert.model) != nil)
    cert.spectrum(lines,"highest")
    if options["--weyl"]
      cert.weyl(lines)
    if options["--casimir"] || options["--realize"]
      CasimirTrace.new(matrix,cert.model.weights).emit(lines,options["--realize"])
    << lines.join("\n")
    return 0
  rescue e
    << "-- discover-highest: "+e.to_s
    return 1
