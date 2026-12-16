# Lift a small minor obstruction to the original order and fill
# variables. A block is eliminated when its last vertex is eliminated.
# Paths through earlier blocks force outgoing arcs into the later ones.
use treewidth
use projected_drat

+ WassatTreewidthDRAT
  -> new(@formula,@out,@deadline)
    @last = @formula["nvars"]; @stop = i64[2]

  -> decode
    return false if @last < 1 || @last > 2000000
    nc = @formula["flat_ncl"]; nl = @formula["flat_nlits"]
    if @formula["flat_lits_bits"] == 32
      return false unless @formula["offs_sentinel"] == true
      packed = @formula["flat_lits"]; index = @formula["flat_offs"]
      ls = i64[0]; os = i64[0]; ns = i64[0]
    else
      packed = i32[0]; index = i32[0]
      ls = @formula["flat_lits"]; os = @formula["flat_offs"]; ns = @formula["flat_lens"]
    @n = wassat_treewidth_header(ls,os,ns,packed,index,nc,nl)
    return false if @n == 0
    @graph = u8[@n*@n]; @xs = i64[@n*@n]; @starts = i64[@n]; @widths = i64[2*@n]
    m = i64[32]; m[4] = @n
    return false unless wassat_treewidth_decode(ls,os,ns,packed,index,nc,nl,@last,@graph,@xs,@starts,@widths,i64[@n],m,@stop,@deadline)
    @k = m[7]; @base = m[17]; @ab = @base+@n*(@n-1)/2
    return false if @k > 10 || @n <= @k+1
    @size = @k+5
    @size = @n if @size > @n
    @full = (1 << @size)-1
    @adj = []; x = 0
    while x < @n
      return false if @widths[@n+x] < @k
      ys = []; y = 0
      while y < @n
        ys.push(y) if @graph[x*@n+y] != 0
        y += 1
      @adj.push(ys); x += 1
    true

  # Prefer a minor with very few distinct remaining sets. The
  # contraction search only proposes blocks for the path proofs.
  -> small?(rows)
    m = i64[32]
    status = wassat_treewidth_search(rows,u8[1+(@full >> 3)],@full,0,@size,@k,m,@stop,@deadline)
    status == -1 && m[20]-m[23] <= 16

  -> minor
    seed = 1
    while seed <= 128
      return false if clock_ms() >= @deadline
      graph = u8[@n*@n]; i = 0
      while i < graph.size
        graph[i] = @graph[i]; i += 1
      active = u8[@n]; trace = i32[2*@n]; rows = i64[25*24]; m = i64[32]; m[4] = @n
      return false unless wassat_treewidth_minor(graph,active,i64[@n],rows,m,@stop,@deadline,@size,seed,trace)
      seed += 1
      unless small?(rows)
        return false if @size == @n
        next
      bags = []; i = 0
      while i < @n
        bags.push([i]); i += 1
      i = 0
      while i < m[8]
        x = trace[2*i]-1; y = trace[2*i+1]-1; i += 1
        bags[y] = bags[y]+bags[x] if x >= 0
      @bags = []; i = 0
      while i < @n
        @bags.push(bags[i]) if active[i] != 0
        i += 1
      return true
    false

  -> neighbors
    @owner = i32[@n]; i = 0
    @bags.each -> (bag)
      i += 1
      bag.each -> (x) @owner[x] = i
    rows = i64[25*24]; i = 0
    @bags.each -> (bag)
      bag.each -> (x)
        @adj[x].each -> (y)
          j = @owner[y]-1
          rows[i] |= 1 << j if j >= 0 && i != j
      i += 1
    rows

  -> connected(bag)
    return false if bag.empty?
    color = @owner[bag[0]]; seen = i8[@n]; seen[bag[0]] = 1
    queue = [bag[0]]; i = 0
    while i < queue.size
      @adj[queue[i]].each -> (y)
        if @owner[y] == color && seen[y] == 0
          queue.push(y); seen[y] = 1
      i += 1
    queue.size == bag.size

  -> trim
    changed = true
    while changed
      changed = false; i = 0
      while i < @size
        @bags[i].each -> (x)
          return false if clock_ms() >= @deadline
          bag = @bags[i]
          @bags[i] = bag.select -> (v) v != x
          rows = neighbors
          if connected(@bags[i]) && small?(rows)
            changed = true
          else
            @bags[i] = bag
        i += 1
    @edges = neighbors
    true

  -> ord(x,y)
    wassat_treewidth_ord(@n,@base,x,y)

  -> arc(x,y)
    @ab+x*@n+y

  -> any_of(xs)
    return 0-@one if xs.empty?
    return xs[0] if xs.size == 1
    @last += 1; z = @last
    @out.row(xs,0-z)
    xs.each -> (x) @out.clause(z,0-x)
    z

  # Resolve a disjunction saying that some vertex is last. Once v
  # has been excluded, any vertex before v has a later witness other
  # than v by transitivity. The dual argument picks a first block.
  -> extreme(row,vertices,first)
    n = vertices.size
    while n > 1
      i = 0
      while i < n
        x = vertices[i]; clause = row+[]; j = 0
        while j < n
          y = vertices[j]
          clause.push(first ? 0-@before[x][y] : ord(x,y)) if i != j
          j += 1
        @out.row(clause); i += 1
      n -= 1
    @out.row(row)

  # later[x][j] says that some member of j follows x. The latest
  # member of i precedes the latest member of j exactly when this
  # holds for every x in i.
  -> order
    @before = []; @later = []; i = 0
    while i < @n
      @later.push([]); i += 1
    @bags.each -> (bag)
      bag.each -> (x)
        @bags.each -> (other)
          xs = []
          other.each -> (y)
            xs.push(ord(x,y)) if x != y
          @later[x].push(any_of(xs))
    i = 0
    @bags.each -> (bag)
      row = []; j = 0
      while j < @size
        row.push(0-any_of(bag.map -> (x) 0-@later[x][j]))
        j += 1
      @before.push(row)
      extreme([0-row[i]],bag,false)
      i += 1
    i = 0
    while i < @size
      j = 0
      while j < @size
        if i != j
          @bags[i].each -> (x)
            @bags[j].each -> (y) @out.clause(@later[x][j],@later[y][i])
            @out.clause(@later[x][j],@before[j][i])
          @out.clause(@before[i][j],@before[j][i])
          k = 0
          while k < @size
            if k != j
              @bags[i].each -> (x)
                @bags[j].each -> (y)
                  @out.clause(0-@before[j][k],@later[x][k],0-ord(x,y))
                @out.clause(0-@before[j][k],@later[x][k],0-@later[x][j])
              @out.clause(0-@before[i][j],0-@before[j][k],@before[i][k])
            k += 1
        j += 1
      i += 1

  # If the interior vertices of a path all precede its endpoints,
  # the endpoints are adjacent in the fill graph. Condition on the
  # latest interior vertex. The two shorter paths force both its
  # outgoing arcs, so the original fill clause supplies this edge.
  -> path(p)
    return true if p.size <= 2
    key = p.join(",")
    return true if @paths.has_key?(key)
    return false if @paths.size >= 60000 || clock_ms() >= @deadline || p.size > 64
    x = p[0]; y = p[p.size-1]
    row = [0-ord(x,y),arc(x,y)]; inside = []; i = 1
    while i+1 < p.size
      a = []; j = i
      while j >= 0
        a.push(p[j]); j -= 1
      b = []; j = i
      while j < p.size
        b.push(p[j]); j += 1
      return false unless path(a) && path(b)
      inside.push(p[i]); row.push(ord(x,p[i])); i += 1
    extreme(row,inside,false)
    @paths[key] = true
    true

  # All vertices from earlier blocks and the rest of x's own block
  # precede x. If x has no arc into j, each successive path rules out
  # another possible member of j after x, in breadth-first order.
  -> reach(x,j,allowed)
    q = [[x]]; seen = i8[@n]; seen[x] = 1
    remaining = @bags[j].size; i = 0
    while i < q.size && remaining > 0
      p = q[i]; i += 1
      @adj[p[p.size-1]].each -> (y)
        u = @owner[y]-1
        if seen[y] == 0 && u >= 0 && (allowed & (1 << u)) != 0
          seen[y] = 1; next_path = p+[y]; q.push(next_path)
          if u == j
            return false unless path(next_path)
            remaining -= 1
    remaining == 0

  # Give each outgoing arc a slot using the first false threshold in
  # the preceding sequential counter. An earlier arc taking slot h
  # makes that threshold true at every later position.
  -> slots(x)
    ranks = []; a = 0
    while a < @n
      ranks.push([]); a += 1
    stride = @widths[@n+x]; p = 0
    while p < @n
      v = @xs[x*@n+p]; y = v-@ab-x*@n
      if @owner[y] != 0 && @owner[y] != @owner[x]
        h = 0
        while h < @k
          terms = [0-v]
          if p > 0
            t = @starts[x]+(p-1)*stride+h
            terms.push(1-t) if h > 0
            terms.push(t)
          elsif h > 0
            terms.push(@one)
          slot = 0-any_of(terms)
          # Expose the consequence in both directions. A later arc
          # occupying this slot must rule out every earlier claimant
          # without having to guess which input of its gate is false.
          if p+1 < @n
            @out.clause(0-slot,@starts[x]+p*stride+h)
          ranks[y].push(slot)
          h += 1
        @out.row(ranks[y],0-v)
      p += 1
    matrix = []; groups = []
    @bags.each -> (bag)
      row = []
      if @owner[bag[0]] != @owner[x]
        h = 0
        while h < @k
          z = any_of(bag.map -> (y) ranks[y][h])
          matrix.each -> (prior)
            if !prior.empty?
              bag.each -> (y) @out.clause(0-ranks[y][h],0-prior[h])
              @out.clause(0-z,0-prior[h])
          row.push(z); h += 1
        groups.push(any_of(row))
      else
        groups.push(0-@one)
      matrix.push(row)
    @slots[x] = matrix; @groups[x] = groups

  -> overflow(i,earlier,ns)
    neighbors = []; mask = ns
    while neighbors.size <= @k
      v = cttz(mask); neighbors.push(v); mask &= mask-1
    row = []; j = 0
    while j < @size
      if (earlier & (1 << j)) != 0
        row.push(0-@before[j][i])
      j += 1
    neighbors.each -> (v) row.push(0-@before[i][v])
    @bags[i].each -> (x)
      return false if clock_ms() >= @deadline
      slots(x) if @slots[x] == nil
      clause = row+[@later[x][i]]
      matrix = []; guards = []
      neighbors.each -> (v)
        return false unless reach(x,v,earlier | (1 << i) | (1 << v))
        g = @groups[x][v]
        @out.row(clause,g)
        matrix.push(@slots[x][v]); guards.push(0-g)
      key = [x]+neighbors
      unless @counts.has_key?(key.join(","))
        @last = @out.pigeonhole(matrix,guards,@last)
        @counts[key.join(",")] = true
      @out.row(clause)
    @out.row(row)
    true

  # A state is an initial set of blocks in order of their last
  # vertices. Every possible next block either violates the degree
  # bound or produces another refuted initial set.
  -> refute(alive,edges)
    return true if @done.has_key?(alive)
    return false if popcount(alive) <= @k+1 || clock_ms() >= @deadline
    earlier = @full ^ alive
    row = []; vertices = []; i = 0
    while i < @size
      if (alive & (1 << i)) != 0
        vertices.push(i); mask = earlier
        while mask != 0
          row.push(0-@before[cttz(mask)][i]); mask &= mask-1
        ns = edges[i]
        if popcount(ns) > @k
          return false unless overflow(i,earlier,ns)
        else
          rest = alive ^ (1 << i)
          child = i64[@size]; j = 0
          while j < @size
            e = edges[j]
            e |= ns if (ns & (1 << j)) != 0
            child[j] = e & rest & (-1 ^ (1 << j)); j += 1
          return false unless refute(rest,child)
      i += 1
    extreme(row,vertices,true)
    @done[alive] = true
    true

  -> prove
    return false unless decode && minor && trim
    @last += 1; @one = @last; @out.clause(@one)
    @paths = {}; @counts = {}; @done = {}; @slots = {}; @groups = {}
    order
    refute(@full,@edges)
