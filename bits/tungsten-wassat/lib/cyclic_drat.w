# Certify circular capacity using the original implication paths for
# distances. In addition to row exclusion, we need a RUP clause that
# each participating vertex actually receives some label.
use cyclic_proposal
use projected_drat
use hall_drat

-> wassat_cyclic_drat_width(offsets,nc) (i32[] i64) i64
  return 0 if offsets.size <= nc
  n = 0 ## i64
  i = 0 ## i64
  while i < nc && i < 65536
    width = offsets[i+1]-offsets[i] ## i64
    n = width if width > n
    i += 1
  n

# mark[v] = u+1 means v propagates false when row u is entirely false.
# Scan both ways to catch both prefix and suffix disjunction chains.
-> wassat_cyclic_drat_rows(ls,os,ns,short_ls,short_os,nc,n,cells,mark,found,deadline) (i64[] i64[] i64[] i32[] i32[] i64 i64 i32[] i32[] i8[] i64) bool
  small = short_os.size > 0
  i = 0 ## i64
  while i < n*n
    mark[cells[i]] = i / n + 1
    i += 1
  pass = 0 ## i64
  while pass < 3
    i = 0
    while i < nc
      return false if (i & 131071) == 0 && clock_ms() >= deadline
      ci = (pass == 1 ? nc-1-i : i) ## i64
      i += 1
      off = (small ? short_os[ci] : os[ci]) ## i64
      width = (small ? short_os[ci+1]-off : ns[ci]) ## i64
      next if width < 2 || width == n
      u = 0 ## i64
      neg = 0 ## i64
      j = 0 ## i64
      while j < width
        x = (small ? short_ls[off+j] : ls[off+j]) ## i64
        if x < 0
          break if neg != 0
          neg = -x
        else
          break if mark[x] == 0 || (u > 0 && mark[x] != u)
          u = mark[x]
        j += 1
      if j == width && u > 0
        if neg == 0
          found[u-1] = 1
        elsif mark[neg] == 0
          mark[neg] = u
    pass += 1
  true

+ WassatCyclicDRAT
  -> new(@formula,@out,@deadline)
    @last = @formula["nvars"]

  -> interval(u,start,width)
    xs = []; i = 0
    while i < width
      xs.push(@cells[u*@n+(start+i)%@n]); i += 1
    xs

  -> choice(xs)
    return xs[0] if xs.size == 1
    @last += 1; z = @last
    @out.row(xs,0-z)
    xs.each -> (x) @out.clause(z,0-x)
    z

  # Fix the anchor in a block short enough that the remaining labels
  # fit into t-2 intervals of width k. A label in the common forbidden
  # arc excludes the entire block, and each interval holds at most one
  # of the other t-1 clique vertices.
  -> clique(root,vertices)
    stride = (vertices.size+1)*@gap-@n
    return false if stride <= 0 || stride > @gap || vertices.size > 24
    start = 0
    while start < @n
      return false if clock_ms() >= @deadline
      width = stride
      width = @n-start if start+width > @n
      guard = 0-choice(interval(root,start,width))
      matrix = []
      vertices.each -> (u)
        row = []; h = 0
        while h < vertices.size-1
          xs = interval(u,start+(h+1)*@gap,@gap)
          z = choice(xs)
          matrix.each -> (prior)
            y = prior[h]
            xs.each -> (x) @out.clause(0-x,0-y)
            @out.clause(-z,-y)
          row.push(z); h += 1
        forbidden = interval(u,start+vertices.size*@gap,2*@gap-stride)
        forbidden.each -> (x) @out.clause(guard,0-x)
        @out.row(row,guard)
        matrix.push(row)
      @last = @out.pigeonhole(matrix,[guard],@last)
      start += width
    @out.clause
    true

  -> prove
    nc = @formula["flat_ncl"]; ls = @formula["flat_lits"]; os = @formula["flat_offs"]
    ns = @formula["flat_lens"]; small = @formula["flat_lits_bits"] == 32
    @n = small ? wassat_cyclic_drat_width(os,nc) : wassat_cycle_prefix(ls,os,ns,@last,nc)
    return false if @n < 4 || @n > WASSAT_CYCLE_MAX_N
    result = wassat_cycle_proposal(@formula,@n,@deadline,false,true,true)
    return false if result == nil
    meta = result["meta"]; @cells = result["cells"]; @gap = result["gap"]; @edges = result["edges"]
    found = i8[@n]; mark = i32[@last+1]
    if small
      return false unless wassat_cyclic_drat_rows(i64[0],i64[0],i64[0],ls,os,nc,@n,@cells,mark,found,@deadline)
    else
      return false unless wassat_cyclic_drat_rows(ls,os,ns,i32[0],i32[0],nc,@n,@cells,mark,found,@deadline)
    return quarters(result,found) if meta[2] == -2
    return ball(meta,found) if meta[2] > 0
    root = meta[1]; vertices = []; u = 0
    while u < @n
      if u == root || @edges[u*@n+root] != 0 || @edges[root*@n+u] != 0
        return false if found[u] == 0
        @out.row(interval(u,0,@n))
        vertices.push(u) if u != root
      u += 1
    vertices.size+1 == meta[3] && clique(root,vertices)

  # Even walks of length d move a label by at most d*(n-2k)/2.
  # Record the path to each vertex in the checked subgraph, also
  # keeping the odd steps that propagate the allowed arcs.
  -> tree(meta,found)
    @root = meta[1]; @radius = meta[2]; @stride = meta[3]-meta[4]
    @span = meta[3]-1; @slack = @n-2*@gap
    return false if @span > 256 || @stride <= 0 || @slack < 0
    @walk = [[@root,0,0]]; @selected = []; seen = i8[2*@n]; seen[2*@root] = 1
    i = 0
    while i < @walk.size
      entry = @walk[i]; u = entry[0]; d = entry[1]
      return false if found[u] == 0
      @out.row(interval(u,0,@n))
      @selected.push(entry) if d%2 == 0
      if d < @radius
        v = 0
        while v < @n
          at = 2*v+(d+1)%2
          if seen[at] == 0 && (@edges[u*@n+v] != 0 || @edges[v*@n+u] != 0)
            @walk.push([v,d+1,i]); seen[at] = 1
          v += 1
      i += 1
    @selected.size == @span+1

  # Partition the root domain. Under guard g, each successive arc
  # starts k labels later and grows by n-2k. The parent can only use
  # a label in its own arc, and each such label implies the next arc.
  -> blocks
    @guards = []; @starts = []; start = 0
    while start < @n
      return false if clock_ms() >= @deadline
      width = @stride
      width = @n-start if width+start > @n
      xs = interval(@root,start,width); g = choice(xs)
      @guards.each -> (other)
        xs.each -> (x) @out.clause(0-x,0-other)
        @out.clause(-g,0-other)
      @guards.push(g); @starts.push(start)
      start += width
    return false if @guards.size > 128
    @out.row(@guards)
    true

  -> arcs(t)
    start = @starts[t]; g = @guards[t]; rows = []; i = 0
    while i < @walk.size
      entry = @walk[i]; d = entry[1]
      xs = interval(entry[0],start+d*@gap,@stride+d*@slack)
      if d > 0
        y = choice(xs)
        rows[entry[2]].each -> (x) @out.clause(0-x,y)
        @out.clause(-g,y)
      rows.push(xs)
      i += 1

  # Align the arcs across all guards. The new variable names a label
  # relative to the beginning of the largest even arc. Its conditional
  # definitions have disjoint guards, so all resolvents are RUP.
  -> align(entry)
    u = entry[0]; d = entry[1]; margin = (@radius-d)*@slack/2
    row = []; j = 0
    while j < @span
      if j < margin || j >= @span-margin
        row.push(0-@one)
      else
        @last += 1; z = @last; t = 0
        while t < @guards.size
          x = @cells[u*@n+(@starts[t]+@radius*@gap+j)%@n]
          g = @guards[t]
          @out.clause(-z,-g,x); @out.clause(z,-g,-x)
          t += 1
        row.push(z)
      j += 1
    @guards.each -> (g) @out.row(row,0-g)
    @out.row(row)
    row

  # One guarded implication per entry suffices to establish an
  # at-most-one chain for an entire column of the aligned matrix.
  -> columns
    j = 0
    while j < @span
      prev = 0-@one
      @matrix.each -> (row)
        x = row[j]; next if x == 0-@one
        if prev != 0-@one
          @guards.each -> (g) @out.clause(0-g,0-x,0-prev)
          @out.clause(-x,-prev)
          prev = choice([prev,x])
        else
          prev = x
      j += 1

  -> ball(meta,found)
    return false unless tree(meta,found) && blocks
    @last += 1; @one = @last; @out.clause(@one)
    t = 0
    while t < @guards.size
      return false if clock_ms() >= @deadline
      arcs(t); t += 1
    @matrix = @selected.map -> (entry) align(entry)
    columns
    WassatHallDRAT.new(@out,@last,@one,@deadline).prove(@matrix)
