# Propagation search for direct RUP proofs. The right branch needs no
# extra guard: the final clause of the left branch already forces it
# under the current prefix. Only conflicts produce proof lines.
use projected_drat
use local_tables

# Choose a variable from a shortest still open row. For small 3-CNFs
# use a two-sided weighted occurrence score on the residual instead.
-> wassat_branch_pick(data,values,degree,score,nv,weighted) (i64[] i8[] i64[] i64[] i64 i64) i64
  best = nv+1; choice = 0; p = 0
  if weighted != 0
    j = 0
    while j < score.size
      score[j] = 1; j += 1
  while p < data.size && data[p] > 0
    k = p+1; p = k+data[p]
    start = k; size = 0; pick = 0
    while k < p
      x = data[k]; k += 1
      v = x < 0 ? -x : x
      value = values[v]
      if value == 0
        size += 1
        break if weighted == 0 && size >= best
        u = pick < 0 ? -pick : pick
        pick = x if degree[v] > degree[u]
      elsif (value > 0) == (x > 0)
        size = 0
        break
    if size > 0
      if weighted != 0
        while start < p
          x = data[start]; start += 1
          score[nv+x] += size == 2 ? 11 : 1
      elsif size < best
        best = size; choice = pick
        break if best <= 2
  if weighted != 0
    v = 1; best = 0
    while v <= nv
      if values[v] == 0
        weight = score[nv+v]*score[nv-v]
        if weight > best
          best = weight; choice = v
      v += 1
  choice

+ Wassat
  # Run on a private instance. Retain root propagation and watches across
  # siblings, but undo all assignments above the parent decision level.
  -> branch_visit(depth)
    @branch_nodes += 1
    return false if depth >= 512 || @branch_nodes > 250000000
    return false if (@branch_nodes & 1023) == 0 && clock_ms() >= @branch_deadline
    if !@ok || self.propagate >= 0
      @branch_out.row(@branch_prefix)
      return true
    x = 0
    if @branch_sources != nil
      @branch_sources.each -> (v)
        if @assign[v] == 0
          x = v
          break
    else
      x = wassat_branch_pick(@branch_data,@assign,@branch_degree,@branch_score,@nvars,@branch_weighted)
    return false if x == 0 || @assign[x.abs] != 0
    @branch_prefix.push(0-x)
    @trail_lim[depth] = @tsize; @dlevel = depth+1
    self.enqueue(x,-1)
    return false unless branch_visit(depth+1)
    self.backjump(depth)
    @branch_prefix.pop
    @trail_lim[depth] = @tsize; @dlevel = depth+1
    self.enqueue(0-x,-1)
    return false unless branch_visit(depth+1)
    self.backjump(depth)
    true

  # Low-numbered input ranges often have a small independent unit
  # closure. Every failed literal here is proved in the original CNF.
  # Variables which never head a topologically ordered definition are
  # useful candidates for a propagation backdoor, even on partial DAGs.
  -> branch_inputs(clauses)
    bound = @nvars < 256 ? @nvars : 256
    heads = i8[@nvars+1]; small = []
    clauses.each -> (c)
      v = 0
      c.each -> (x)
        v = x.abs if x.abs > v
      heads[v] = 1
      small.push(c) if v <= bound
    s = Wassat.new(bound,small,0,0); units = []; stats = i64[4]
    begin
      v = bound
      while v > 0
        signs = [v,0-v]
        signs.each -> (x)
          if s.propagation_snapshot(units+[x],nil,stats) == -1
            units.push(0-x); @branch_out.clause(0-x)
            break
        v -= 1
    ensure
      s.release_arenas
    units.each -> (x)
      if self.value(x) < 0
        @ok = false
        return
      self.enqueue(x,-1) if self.value(x) == 0
    if self.propagate >= 0
      @ok = false
      return
    clauses.each -> (c)
      satisfied = c.any? -> (x) self.value(x) > 0
      unless satisfied
        c.each -> (x)
          v = x.abs
          @branch_degree[v] += 1 if heads[v] == 0 && @assign[v] == 0
    @branch_sources = []
    while @branch_sources.size < 24
      v = 1; best = 0
      while v <= @nvars
        best = v if @branch_degree[v] > @branch_degree[best]
        v += 1
      break if best == 0
      @branch_sources.push(best); @branch_degree[best] = 0

  -> branch_order(clauses,keys)
    p = 0
    keys.sort.each -> (key)
      c = clauses[key%clauses.size]
      @branch_data[p] = c.size; p += 1
      c.each -> (x)
        @branch_data[p] = x; p += 1
    true

  -> branch_root(parents,v)
    while parents[v] != v
      parents[v] = parents[parents[v]]
      v = parents[v]
    v

  # Project the choice of a hitting set onto a single connected
  # component. Propagation still uses the entire original formula.
  -> branch_hits(clauses,width)
    parent = i64[@nvars+1]; weight = i64[@nvars+1]; first = @nvars+1
    clauses.each -> (c)
      if c.size == width
        c.each -> (x)
          return false if x > 0
          v = x.abs
          weight[v] += 1; parent[v] = v
          first = v if v < first
      else
        return false if c.size != 3
        return false if c.any? -> (x) x < 0
    clauses.each -> (c)
      live = c.all? -> (x) weight[x.abs] != 0
      if live
        a = branch_root(parent,c[0].abs)
        c.each -> (x) parent[branch_root(parent,x.abs)] = a
    target = branch_root(parent,first)
    keys = []; i = 0
    clauses.each -> (c)
      if c.size == width && branch_root(parent,c[0].abs) == target
        rank = width*@branch_data.size
        c.each -> (x)
          rank -= weight[x.abs]
          @branch_degree[x.abs] = @nvars+1-x.abs
        keys.push(rank*clauses.size+i)
      i += 1
    branch_order(clauses,keys)

  # In two-color avoidance problems the longer monochromatic sets
  # are the ones we must hit. Try short spans close to the middle
  # first. These ranks affect search order only.
  -> branch_threats(clauses,width)
    keys = []; i = 0
    clauses.each -> (c)
      if c.size == width
        return false if c.any? -> (x) x > 0
        lo = @nvars; hi = 0
        c.each -> (x)
          lo = x.abs if x.abs < lo
          hi = x.abs if x.abs > hi
        rank = (hi-lo)*(@nvars+1) + (lo+hi-@nvars-1).abs
        keys.push(rank*clauses.size+i)
      elsif c.size > 4
        return false
      i += 1
    return false if keys.size < 8
    v = 1
    while v <= @nvars
      @branch_degree[v] = v; v += 1
    branch_order(clauses,keys)

  # Break ties between disjoint domains in favor of the most constrained
  # row. A binary nogood contributes one occurrence at either endpoint.
  -> branch_domains(clauses)
    seen = i8[@nvars+1]; keys = []; i = 0
    clauses.each -> (c)
      if c.size > 2
        weight = 0
        c.each -> (x)
          return false if seen[x.abs] != 0
          seen[x.abs] = 1
          weight += @branch_degree[x.abs]
        keys.push((@branch_data.size-weight)*clauses.size+i)
      i += 1
    return false if keys.size < 2
    branch_order(clauses,keys)

  -> branch_search(clauses,nlits,writer,deadline,sources = nil)
    @branch_out = writer; @branch_prefix = []; @branch_nodes = 0
    @branch_deadline = deadline; @branch_sources = nil
    @branch_degree = i64[@nvars+1]; @branch_score = i64[2*@nvars+1]
    if sources != nil
      @branch_sources = sources
      writer.marker("c wassat tree\n")
    elsif @nvars > 30000
      branch_inputs(clauses)
    else
      @branch_data = i64[nlits+clauses.size+1]; used = 0
      @branch_weighted = @nvars < 512 && clauses.size <= 2000 ? 1 : 0
      width = 0
      clauses.each -> (c)
        width = c.size if c.size > width
        c.each -> (x) @branch_degree[x.abs] += 1
      ordered = false
      if width >= 5 && @branch_weighted == 0
        ordered = branch_hits(clauses,width) || branch_threats(clauses,width) || branch_domains(clauses)
      unless ordered
        clauses.each -> (c)
          next if c.size < 2
          if @branch_weighted == 0
            next if width >= 4 && c.size <= 2
            positive = c.all? -> (x) x > 0
            next unless positive || c.size > 2
          @branch_data[used] = c.size; used += 1
          c.each -> (x)
            @branch_data[used] = x; used += 1
    result = branch_visit(0)
    wassat_prof_note("propagation tree nodes=[@branch_nodes]") if env("WASSAT_PROFILE") == "1"
    result

-> wassat_branch_drat(formula,writer,deadline,local = false)
  return false if formula["nvars"] > 300000 || formula["flat_ncl"] > 1000000
  # A recovered table forces its output by unit propagation once its
  # inputs are fixed. Use just the independent inputs as decisions.
  # Only conflicts on the original clauses can close the proof.
  sources = nil
  if local
    sources = []
    return false unless wassat_local_tables(formula,deadline,i64[11],sources)
  clauses = wassat_formula_clauses(formula)
  s = Wassat.new(formula["nvars"],clauses,0,0)
  begin
    s.branch_search(clauses,formula["flat_nlits"],writer,deadline,sources)
  ensure
    s.release_arenas
