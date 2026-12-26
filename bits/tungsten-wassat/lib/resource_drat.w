# Prove a shortage of interchangeable resources on the input clauses.
# A row must choose a slot. Slots can be grouped directly by cross-row
# exclusions, or a slot can require a second choice (a color or a room).
use projected_drat
use relay_count
use hall_drat

+ WassatResourceDRAT
  -> new(@formula, @out, @deadline)
    @last = @formula["nvars"]; @stats = i64[4]
    @rows = []; @conditional = []; @width = 0

  -> conjunction(x, y)
    @last += 1; z = @last
    @out.clause(-z,x); @out.clause(-z,y); @out.clause(z,-x,-y)
    z

  -> choice(terms)
    return terms[0] if terms.size == 1
    @last += 1; z = @last
    @out.row(terms,0-z)
    terms.each -> (x) @out.clause(z,0-x)
    z

  -> conflict(xs)
    @solver.propagation_snapshot(xs,nil,@stats) == -1

  # A matrix entry is the disjunction of all ways that the row can
  # consume this resource. Resolve out the alternatives one side at a time.
  -> finish(groups)
    matrix = []; i = 0
    while i <= @width
      return false if clock_ms() >= @deadline
      row = groups[i].map -> (xs) choice(xs)
      @out.row(row)
      j = 0
      while j < i
        h = 0
        while h < @width
          groups[i][h].each -> (x)
            @out.clause(0-x,0-matrix[j][h])
          @out.clause(0-row[h],0-matrix[j][h])
          h += 1
        j += 1
      matrix.push(row); i += 1
    if @width > 40
      @out.clause(@last+1)
      return WassatHallDRAT.new(@out,@last+1,@last+1,@deadline).prove(matrix)
    @out.pigeonhole(matrix,[],@last)
    true

  -> root(x)
    while @parent[x] != x
      @parent[x] = @parent[@parent[x]]
      x = @parent[x]
    x

  -> buckets
    nv = @formula["nvars"]; @parent = i64[nv+1]; owner = i64[nv+1]
    i = 0
    @rows.each -> (row)
      i += 1
      row.each -> (x)
        return false if owner[x] != 0
        owner[x] = i; @parent[x] = x
    @clauses.each -> (c)
      if c.size == 2 && c[0] < 0 && c[1] < 0
        x = 0-c[0]; y = 0-c[1]
        if owner[x] != 0 && owner[y] != 0 && owner[x] != owner[y]
          @parent[root(x)] = root(y)
    ids = {}
    @rows.each -> (row)
      row.each -> (x)
        k = root(x)
        ids[k] = ids.size unless ids.has_key?(k)
    @width = ids.size
    return false if @width < 1 || @width >= @rows.size || @width > 48
    groups = []; i = 0
    while i <= @width
      cells = []; h = 0
      while h < @width
        cells.push([]); h += 1
      @rows[i].each -> (x)
        h = ids[root(x)]
        groups.each -> (previous)
          previous[h].each -> (y)
            return false unless conflict([x,y])
        cells[h].push(x)
      groups.push(cells); i += 1
    finish(groups)

  # Secondary choices are either unconditional or guarded by a post's
  # occupancy bit. In the latter case prove the capacity of each resource
  # across posts once, independently of the rows that selected the posts.
  -> channels(picks, options, guarded)
    n = options.size
    # Guarded exclusions are checked once per pair of posts. Without
    # guards the same loop runs for every pair of rows as well.
    return false if n < 2 || n > 256 || (!guarded && n > 128) || picks.empty?
    @width = options[0].size-(guarded ? 1 : 0)
    return false if @width < 1 || @width >= picks.size || @width > 40
    colors = []; p = 0
    while p < n
      return false if clock_ms() >= @deadline
      r = options[p]
      return false if r.size != options[0].size
      xs = []; h = 0
      while h < @width
        if guarded
          u = 0-r[0]; y = r[h+1]; z = conjunction(u,y)
          q = 0
          while q < p
            return false unless conflict([u,y,0-options[q][0],options[q][h+1]])
            @out.clause(-z,0-colors[q][h])
            q += 1
          xs.push(z)
        else
          xs.push(r[h])
        h += 1
      colors.push(xs); p += 1
    groups = []; i = 0
    while i <= @width
      return false if clock_ms() >= @deadline || picks[i].size != n
      cells = []; h = 0
      while h < @width
        cells.push([]); h += 1
      p = 0
      while p < n
        x = picks[i][p]; terms = []
        if guarded
          return false unless conflict([x,options[p][0]])
          @out.clause(-x,0-options[p][0])
        j = 0
        while j < i
          return false unless conflict([x,picks[j][p]])
          @out.clause(-x,0-picks[j][p])
          j += 1
        h = 0
        while h < @width
          y = colors[p][h]; z = conjunction(x,y)
          unless guarded
            j = 0
            while j < i
              q = 0
              while q < n
                if q != p
                  return false unless conflict([x,y,picks[j][q],colors[q][h]])
                  @out.clause(-z,0-groups[j][h][q])
                q += 1
              j += 1
          cells[h].push(z); terms.push(z); h += 1
        @out.row(terms,0-x)
        p += 1
      groups.push(cells); i += 1
    finish(groups)

  # A signed permutation of a rectangular relay problem can disguise
  # both the choice rows and the token columns. Recover their order and
  # recheck every exclusion by propagation before introducing gates.
  -> relays
    nv = @formula["nvars"]; nc = @formula["flat_ncl"]
    st = i64[8]; ids = i32[nc]; column = i32[2*nv+4]
    heads = i32[4*nv+6]; colors = i32[WASSAT_RELAY_MAX_NODES]
    return false unless wassat_relay_extract(@formula["flat_lits"],@formula["flat_offs"],@formula["flat_lens"],nv,nc,st,ids,column,heads,colors) == 1
    n = st[3]; width = st[2]
    return false if width < 1 || width > 40 || st[4] != n*width
    picks = []; options = []; i = 0
    while i <= width
      xs = @clauses[ids[i]]
      return false if xs.size != n
      row = xs.map -> (x) 0
      xs.each -> (x)
        j = column[wassat_relay_code(x)]-1
        return false if j < 0 || j >= n || row[j] != 0
        row[j] = x
      picks.push(row); i += 1
    i = 1; k = 0
    while i <= n
      xs = @clauses[heads[2*i+1]]
      return false if xs.size != width+1
      row = xs.map -> (x) 0
      xs.each -> (x)
        j = 0
        if wassat_relay_code(x) != heads[2*i]
          return false if k >= st[4]
          j = colors[k]; k += 1
          return false if j < 1 || j > width
        return false if row[j] != 0
        row[j] = x
      options.push(row); i += 1
    @solver = Wassat.new(nv,@clauses,0,0) if @solver == nil
    channels(picks,options,true)

  -> prove
    nv = @formula["nvars"]
    return false if nv < 2 || nv > 20000 || @formula["flat_ncl"] > 500000
    @clauses = wassat_formula_clauses(@formula)
    width = 0
    @clauses.each -> (c)
      return false if c.empty?
      positive = c.all? -> (x) x > 0
      if positive
        @rows.push(c)
        width = c.size if c.size > width
      elsif c.size > 2 && c[0] < 0
        positive = true; i = 1
        while i < c.size
          positive = false if c[i] < 0
          i += 1
        @conditional.push(c) if positive
    @solver = nil
    begin
      return relays if @rows.size < 2 || @rows.size > 128 || width > 256
      @solver = Wassat.new(nv,@clauses,0,0)
      if @conditional.size == width
        return channels(@rows,@conditional,true)
      picks = @rows.select -> (c) c.size == width
      options = @rows.select -> (c) c.size < width
      return channels(picks,options,false) if options.size == width
      buckets || relays
    ensure
      @solver.release_arenas if @solver != nil
