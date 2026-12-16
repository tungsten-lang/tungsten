# Prove a shortage of interchangeable resources on the input clauses.
# A row must choose a slot. Slots can be grouped directly by cross-row
# exclusions, or a slot can require a second choice (a color or a room).
use projected_drat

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
    return false if n < 2 || n > 64 || picks.empty?
    @width = options[0].size-(guarded ? 1 : 0)
    return false if @width < 1 || @width >= picks.size || @width > 40
    colors = []; p = 0
    while p < n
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
    return false if @rows.size < 2 || @rows.size > 128 || width > 256
    @solver = Wassat.new(nv,@clauses,0,0)
    begin
      if @conditional.size == width
        return channels(@rows,@conditional,true)
      picks = @rows.select -> (c) c.size == width
      options = @rows.select -> (c) c.size < width
      return channels(picks,options,false) if options.size == width
      buckets
    ensure
      @solver.release_arenas
