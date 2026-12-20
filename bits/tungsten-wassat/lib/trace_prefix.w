# Refute a disjunction of checks in an ordered AND graph. A check can
# require a growing prefix of environment assumptions. Share one solver,
# but only fold a primary input under assumptions that hold in EVERY
# check in which the input occurs.
use trace_cone

-> wassat_tp_edge(ids,x) (i32[] i64) i64
  x > 0 ? ids[x] : 0-ids[-x]

# Intern an ordered AND pair. In the first graph every primary is free.
# In the second graph, renumbering has reserved literal 1 for true.
-> wassat_tp_and(g, table, st, x, y, constants) (i32[] i32[] i64[] i64 i64 bool) i64
  return x if x == y
  if constants
    return -1 if x == -1 || y == -1 || x == 0-y
    return x if y == 1
    return y if x == 1
  if x.abs > y.abs
    t = x
    x = y
    y = t
  mask = table.size-1
  h = ((x*1000003) ^ (y*91771)) & mask
  while table[h] != 0
    v = table[h]
    return v if g[2*v] == x && g[2*v+1] == y
    h = (h+1) & mask
  v = st[0]+1
  if 2*v+1 >= g.size || 2*v >= table.size
    st[1] = 1
    return 1
  g[2*v] = x
  g[2*v+1] = y
  st[0] = v
  table[h] = v
  v

# !(c & !(p & a)) & !(!c & !(p & b)) = p & (c ? a : b).
# Exposing the mux also exposes XNOR when its branches are opposites.
-> wassat_tp_factor(g, table, st, x, y) (i32[] i32[] i64[] i64 i64) i64
  if x < 0 && y < 0
    i = 0
    while i < 4
      c = g[-2*x+(i & 1)]
      d = g[-2*y+(i >> 1)]
      u = g[-2*x+1-(i & 1)]
      v = g[-2*y+1-(i >> 1)]
      if c != 0 && c == 0-d && u < 0 && v < 0
        j = 0
        while j < 4
          p = g[-2*u+(j & 1)]
          if p != 0 && p == g[-2*v+(j >> 1)]
            a = g[-2*u+1-(j & 1)]
            b = g[-2*v+1-(j >> 1)]
            st[2] = c if st.size > 2
            l = wassat_tp_and(g,table,st,c,0-a,false)
            r = wassat_tp_and(g,table,st,d,0-b,false)
            t = wassat_tp_and(g,table,st,0-l,0-r,false)
            return wassat_tp_and(g,table,st,p,t,false)
          j += 1
      i += 1
  wassat_tp_and(g,table,st,x,y,false)

-> wassat_tp_terms(g, base, root, seen, stamp, limit)
  terms = []
  todo = [root]
  i = 0
  while i < todo.size
    v = todo[i]
    i += 1
    key = 2*v.abs + (v < 0 ? 1 : 0)
    if seen[key] != stamp
      seen[key] = stamp
      if v >= base
        todo.push(g[2*v])
        todo.push(g[2*v+1])
      else
        terms.push(v)
        return nil if terms.size > limit
  terms

# Equality forest for implications of already active environment literals.
# Reserve 1 for true, shifting each original gate and pin by one.
-> wassat_tp_shift(x) (i64) i64
  x > 0 ? x+1 : x-1

-> wassat_tp_root(rep,x) (i32[] i64) i64
  y = x
  while rep[y.abs] != y.abs
    y = wassat_tp_edge(rep,y)
  rep[x.abs] = x > 0 ? y : 0-y
  y

-> wassat_tp_join(rep,st,x,y) (i32[] i64[] i64 i64) i64
  a = wassat_tp_root(rep,x)
  b = wassat_tp_root(rep,y)
  return 0 if a == b
  if a == 0-b
    st[1] = 1
    return 0
  if a.abs < b.abs
    t = a
    a = b
    b = t
  rep[a.abs] = a > 0 ? b : 0-b
  # In proof mode record each root link before path compression.
  if st.size > 2
    off = 3+3*st[0]
    st[off] = a; st[off+1] = b; st[off+2] = st[2]
  st[0] += 1
  0

# For a positive XNOR gate, return one of the two equal literals.
-> wassat_tp_equal(g,v,side) (i32[] i64 i64) i64
  x = g[2*v]
  y = g[2*v+1]
  return 0 if x >= 0 || y >= 0
  a = g[-2*x]
  b = g[-2*x+1]
  c = g[-2*y]
  d = g[-2*y+1]
  return 0 unless a != 0 && ((a == -c && b == -d) || (a == -d && b == -c))
  side == 0 ? a : 0-b

-> wassat_tp_propagate(g,rep,st,v) (i32[] i32[] i64[] i64) i64
  a = wassat_tp_root(rep,wassat_tp_shift(g[2*v]))
  b = wassat_tp_root(rep,wassat_tp_shift(g[2*v+1]))
  c = wassat_tp_root(rep,v+1)
  if a == 1 || a == b
    wassat_tp_join(rep,st,c,b)
  elsif b == 1
    wassat_tp_join(rep,st,c,a)
  elsif a == -1 || b == -1 || a == 0-b
    wassat_tp_join(rep,st,c,-1)
  elsif c == 1
    wassat_tp_join(rep,st,a,1)
    wassat_tp_join(rep,st,b,1)
  elsif c == 0-a
    wassat_tp_join(rep,st,a,1)
    wassat_tp_join(rep,st,b,-1)
  elsif c == 0-b
    wassat_tp_join(rep,st,b,1)
    wassat_tp_join(rep,st,a,-1)
  x = wassat_tp_equal(g,v,0)
  if x != 0
    a = wassat_tp_root(rep,wassat_tp_shift(x))
    b = wassat_tp_root(rep,wassat_tp_shift(wassat_tp_equal(g,v,1)))
    c = wassat_tp_root(rep,v+1)
    wassat_tp_join(rep,st,a,c*b) if c.abs == 1
    wassat_tp_join(rep,st,c,a*b) if a.abs == 1 || b.abs == 1
    if a.abs == b.abs
      st[2] = a if st.size > 2
      wassat_tp_join(rep,st,c,a == b ? 1 : -1)
      st[2] = 0 if st.size > 2
  0

-> wassat_tp_close(g,base,n,rep,st,deadline) (i32[] i64 i64 i32[] i64[] i64) bool
  round = 0
  while round < 12
    return false if clock_ms() >= deadline
    before = st[0]
    j = n
    while j >= base
      wassat_tp_propagate(g,rep,st,j)
      j -= 1
    j = base
    while j <= n
      wassat_tp_propagate(g,rep,st,j)
      j += 1
    return false if st[1] != 0
    break if st[0] == before
    round += 1
  true

# At stage k a literal can become permanent iff every check k..end
# contains it as a conjunct. Seeing it again before a gap never moves
# it across the gap. Record the first such stage for each signed literal.
-> wassat_tp_shared(g,base,n,checks,seen,deadline,owner)
  suffix = wassat_query_i32(owner,2*n+2)
  k = checks.size
  total = 0
  while k > 0
    root = checks[k-1]
    terms = wassat_tp_terms(g,base,root,seen,k+1,120000)
    return nil if terms == nil
    total += terms.size
    return nil if total > 4000000 || clock_ms() >= deadline
    terms.each -> (v)
      key = 2*v.abs + (v < 0 ? 1 : 0)
      suffix[key] = k if k == checks.size || suffix[key] == k+1
    k -= 1
  buckets = []
  k = 0
  while k < checks.size
    buckets.push([])
    k += 1
  j = 2
  while j < suffix.size
    k = suffix[j]
    if k > 0
      x = j >> 1
      buckets[k-1].push((j & 1) == 0 ? x : 0-x)
    j += 1
  buckets

-> wassat_tp_pins(g,base,n,checks,seen,deadline,owner,proof = nil)
  buckets = wassat_tp_shared(g,base,n,checks,seen,deadline,owner)
  return nil if buckets == nil || buckets[0].size < 2
  first = wassat_query_i32(owner,n+1)
  k = checks.size
  while k > 0
    first[checks[k-1]] = k
    k -= 1
  # Earliest use includes pins below negative edges as well.
  j = n
  while j >= base
    if first[j] > 0
      a = g[2*j].abs
      b = g[2*j+1].abs
      first[a] = first[j] if first[a] == 0 || first[a] > first[j]
      first[b] = first[j] if first[b] == 0 || first[b] > first[j]
    j -= 1
  rep = wassat_query_i32(owner,n+2)
  st = wassat_query_i64(owner,proof == nil ? 2 : 3*(n+2))
  pins = wassat_query_i32(owner,base)
  j = 1
  while j <= n+1
    rep[j] = j
    j += 1
  k = 0
  while k < checks.size
    before = st[0]
    buckets[k].each -> (x)
      wassat_tp_join(rep,st,wassat_tp_shift(x),1)
    return nil unless wassat_tp_close(g,base,n,rep,st,deadline)
    proof.links(k,st,before) if proof != nil
    j = 1
    while j < base
      # Freeze this substitution. A later check can never change an
      # earlier one, including when they share an internal gate.
      pins[j] = wassat_tp_root(rep,j+1) if first[j] == k+1
      j += 1
    k += 1
  pins

# Find a repeated word size among maximal conjunctions of equalities.
# This is only a cost heuristic. The projection checks each bit again.
-> wassat_tp_width(g,base,n,sizes)
  used = i8[n+1]
  count = i32[65]
  v = base
  while v <= n
    a = g[2*v]
    b = g[2*v+1]
    if wassat_tp_equal(g,v,0) != 0
      sizes[v] = 1
    elsif a >= base && b >= base && sizes[a] > 0 && sizes[b] > 0
      sizes[v] = sizes[a]+sizes[b] if sizes[a]+sizes[b] <= 64
      used[a] = 1
      used[b] = 1
    v += 1
  width = 0
  v = base
  while v <= n
    w = sizes[v]
    if w >= 8 && used[v] == 0
      count[w] += 1
      width = w if count[w] > count[width]
    v += 1
  count[width] >= 8 ? width : 0

# Decode a signed mux and orient its arms to a positive selector.
-> wassat_tp_mux(g,lit)
  v = lit.abs
  x = g[2*v]
  y = g[2*v+1]
  return nil if x >= 0 || y >= 0
  k = 0
  while k < 4
    c = g[-2*x+(k >> 1)]
    if c != 0 && c == 0-g[-2*y+(k & 1)]
      a = g[-2*x+1-(k >> 1)]
      b = g[-2*y+1-(k & 1)]
      if lit > 0
        a = 0-a
        b = 0-b
      return c > 0 ? [c,a,b] : [0-c,b,a]
    k += 1
  nil

+ WassatPrefixProjection
  -> new(@g,@base,@n,@pins,@sizes,@width,@out,@table,@st,@ids,@proof = nil)
    @st[0] = @base
    @cache = {}
    @cuts = 0

  ro :cuts

  -> both(x,y) (i64 i64) i64
    wassat_tp_and(@out,@table,@st,x,y,true)

  -> choose(c,t,e) (i64 i64 i64) i64
    return t if t == e
    0-both(0-both(c,t),0-both(0-c,e))

  -> same(x,y) (i64 i64) i64
    return 1 if x == y
    return -1 if x == 0-y
    x.abs > y.abs ? choose(y,x,0-x) : choose(x,y,0-y)

  # A bank of muxes sharing a selector, or a bank of ANDs sharing
  # an enable. 0 and n+1 encode true and false in the source graph.
  -> split(bits)
    i = 0
    while i < bits.size
      v = bits[i].abs
      return nil if v < @base || v > @n
      i += 1
    hi = []
    lo = []
    sel = 0
    i = 0
    while i < bits.size
      mux = wassat_tp_mux(@g,bits[i])
      break if mux == nil || (sel != 0 && mux[0] != sel)
      sel = mux[0]
      hi.push(mux[1])
      lo.push(mux[2])
      i += 1
    return [sel,hi,lo] if i == bits.size
    j = 0
    while j < 2
      sel = @g[2*bits[0].abs+j]
      hi = []
      lo = []
      i = 0
      while i < bits.size
        x = bits[i]
        a = @g[2*x.abs]
        b = @g[2*x.abs+1]
        break if sel != a && sel != b
        y = sel == a ? b : a
        hi.push(x > 0 ? y : 0-y)
        lo.push(x > 0 ? @n+1 : 0)
        i += 1
      return [sel,hi,lo] if i == bits.size
      j += 1
    nil

  # x == mux(c,a,b) iff mux(c,x == a,x == b). Memoize shared
  # subwords to avoid expanding a tree for every read address.
  -> compare(xs,ys,depth)
    return 1 if @st[1] != 0
    if depth >= 2048
      @st[1] = 1
      return 1
    key = xs.join(",")+"|"+ys.join(",")
    return @cache[key] if @cache.has_key?(key)
    branch = @cuts < 60000 ? split(ys) : nil
    if branch != nil
      @cuts += 1
      c = emit(branch[0],depth+1)
      t = compare(xs,branch[1],depth+1)
      e = compare(xs,branch[2],depth+1)
      result = choose(c,t,e)
    else
      result = 1
      i = 0
      while i < xs.size
        bit = same(emit(xs[i],depth+1),emit(ys[i],depth+1))
        if @proof != nil && @st[1] == 0
          @proof.sync(@out,@st[0])
          @proof.leaf(xs[i],ys[i],bit)
        result = both(result,bit)
        i += 1
    if @proof != nil && @st[1] == 0
      @proof.sync(@out,@st[0])
      @proof.compare(xs,ys,branch,result)
    @cache[key] = result if @cache.size < 120000
    result

  -> word(root,depth)
    todo = [root]
    xs = []
    ys = []
    while todo.size > 0
      v = todo.pop
      if @sizes[v] == 1
        a = wassat_tp_equal(@g,v,0)
        return 0 if a == 0 || a.abs >= @base
        xs.push(a)
        y = wassat_tp_equal(@g,v,1)
        ys.push(y)
        @proof.match_bit(a,y,v) if @proof != nil
      else
        todo.push(@g[2*v+1])
        todo.push(@g[2*v])
    compare(xs,ys,depth)

  -> emit(x,depth)
    return 1 if x == 0 || @st[1] != 0
    return -1 if x > @n
    if depth >= 2048
      @st[1] = 1
      return 1
    v = x.abs
    if v < @base
      @st[1] = 1 if @pins[v] == 0
      return wassat_tp_edge(@pins,x)
    if @ids[v] == 0
      z = @sizes[v] == @width ? word(v,depth+1) : 0
      if z == 0
        a = emit(@g[2*v],depth+1)
        b = emit(@g[2*v+1],depth+1)
        z = both(a,b)
      if @proof != nil && @st[1] == 0
        @proof.sync(@out,@st[0])
        @proof.bind(v,z)
      @ids[v] = z
    wassat_tp_edge(@ids,x)

-> wassat_tp_refute(g,base,n,outputs,deadline,owner,proof = nil)
  live = wassat_query_i32(owner,n+1)
  live[1] = 1
  outputs.each -> (v)
    live[v.abs] = 1
  j = n
  while j > base
    if live[j] != 0
      live[g[2*j].abs] = 1
      live[g[2*j+1].abs] = 1
    j -= 1
  nv = 0
  clauses = []
  j = 1
  while j <= n
    if live[j] != 0
      nv += 1
      live[j] = nv
      if j > base
        a = wassat_tp_edge(live,g[2*j])
        b = wassat_tp_edge(live,g[2*j+1])
        clauses.push([0-nv,a])
        clauses.push([0-nv,b])
        clauses.push([nv,0-a,0-b])
    j += 1
  clauses.push([1])
  shared = nil
  if proof != nil || env("WASSAT_TRACE_UNITS") == "1"
    shared = wassat_tp_shared(g,base+1,n,outputs,wassat_query_i32(owner,2*n+2),deadline,owner)
  wassat_prof_note("trace_prefix vars=[nv] clauses=[clauses.size] checks=[outputs.size]")
  solver = Wassat.new(nv,clauses,proof == nil ? WASSAT_PROOF_NONE : WASSAT_PROOF_DRAT)
  if proof != nil
    # Long clauses in this graph can dominate both the temporary
    # segment and its replay. Shrink them before logging and sharing.
    solver.enable_kissat_search
    solver.enable_chrono
    solver.enable_shrink
    proof.start(solver,live,n,nv,outputs)
  solver.disable_walk
  solver.disable_inprocess
  i = 0
  installed = -1
  conflicts = -1
  while i < outputs.size && clock_ms() < deadline
    # Every remaining disjunct implies all the units installed so far.
    # At a slice boundary, keep the current trail until the check changes.
    if shared != nil && installed < i
      shared[i].each -> (x)
        unit = wassat_tp_edge(live,x)
        solver.drat_log_unit(unit) if proof != nil
        z = solver.install_pruning_clause([unit],false,true)
      installed = i
    v = wassat_tp_edge(live,outputs[i])
    r = solver.solve_assuming_budget([v],200000)
    if r["status"] == -1
      # Under the permanent units the negation is now implied.
      z = solver.install_pruning_clause([0-v],false,true)
      i += 1
    elsif r["status"] != 0 || r["conflicts"] <= conflicts
      break
    proof.transfer(solver,i == outputs.size) if proof != nil
    conflicts = r["conflicts"]
    wassat_prof_note("trace_prefix proved=[i] lit=[v] conflicts=[conflicts]")
  solver.close_proof_sinks if proof != nil
  z = solver.release_arenas
  i == outputs.size

-> wassat_tp_query(f,n,deadline,owner,proof = nil)
  raw = wassat_query_i32(owner,2*n+2)
  mode = wassat_query_i8(owner,n+1)
  base = wassat_trace_read(f,n,raw,mode,deadline,true)
  return false if base == 0
  cap = 1
  while cap < 4*n+2
    cap *= 2
  st = wassat_query_i64(owner,proof == nil ? 2 : 3)
  proof.begin_graph(n,base) if proof != nil
  g = wassat_query_i32(owner,4*n+2)
  table = wassat_query_i32(owner,cap)
  ids = wassat_query_i32(owner,n+1)
  v = 1
  while v < base
    ids[v] = v
    v += 1
  st[0] = base-1
  while v <= n
    a = wassat_tp_edge(ids,raw[2*v])
    b = wassat_tp_edge(ids,raw[2*v+1])
    ids[v] = wassat_tp_factor(g,table,st,a,b)
    return false if st[1] != 0
    if proof != nil
      proof.gate(g,st,v,ids[v],mode[v])
      st[2] = 0
    v += 1
  m = st[0]
  seen = wassat_query_i32(owner,2*m+2)
  terms = wassat_tp_terms(g,base,ids[n],seen,1,64)
  return false if terms == nil || terms.size < 3
  roots = []
  i = 0
  while i < terms.size
    return false if terms[i] > 0-base
    roots.push(0-terms[i])
    i += 1
  checks = roots.sort
  sizes = wassat_query_i32(owner,m+1)
  width = wassat_tp_width(g,base,m,sizes)
  wassat_prof_note("trace_prefix inputs=[base-1] gates=[m-base+1] checks=[checks.size] width=[width]")
  return false if width == 0
  proof.suffixes(m,checks) if proof != nil
  pins = wassat_tp_pins(g,base,m,checks,seen,deadline,owner,proof)
  return false if pins == nil
  out = wassat_query_i32(owner,4*n+2)
  proj = WassatPrefixProjection.new(g,base,m,pins,sizes,width,out,wassat_query_i32(owner,cap),st,wassat_query_i32(owner,m+1),proof)
  outputs = []
  i = 0
  while i < checks.size
    proof.stage(i) if proof != nil
    outputs.push(proj.emit(checks[i],0))
    return false if st[1] != 0 || clock_ms() >= deadline
    proof.link(checks[i],outputs[i]) if proof != nil
    i += 1
  wassat_prof_note("trace_prefix cuts=[proj.cuts] mapped=[st[0]]")
  return false if proj.cuts < 8
  wassat_tp_refute(out,base,st[0],outputs,deadline,owner,proof)

-> wassat_trace_prefix(f,deadline,proof = nil)
  return false unless f.has_key?("flat_ncl")
  n = f["nvars"]
  return false if n < 4 || n > 1000000 || f["flat_ncl"] > 3*n || clock_ms() >= deadline
  owner = wassat_query_storage()
  proved = false
  begin
    proved = wassat_tp_query(f,n,deadline,owner,proof)
  ensure
    z = wassat_query_destroy(owner)
  proved
