# Sort successive neighborhoods by conditionally exchanging vertices.
# For a complete family of forbidden cliques every transposition has
# an input clause for the exchanged clique. Re-establish each affected
# clause on fresh wires under both outcomes of the comparison.
use ramsey_lex
use projection

+ WassatRamseySortDRAT
  -> new(@formula,@out,@deadline)
    @last = @formula["nvars"]

  -> mux(g,x,y)
    @last += 1; z = @last
    @out.clause(-z,-g,y); @out.clause(z,-g,-y)
    @out.clause(-z,g,x); @out.clause(z,g,-x)
    z

  -> renamed(row)
    row.map -> (x) x < 0 ? 0-@wire[0-x] : @wire[x]

  -> edge(k,i)
    @wire[@edge[k*@n+i]]

  # Entries in earlier rows never move. A comparison may exchange
  # two vertices only if every earlier row agrees on that pair.
  -> compare(r,i,j)
    a = edge(r,i); b = edge(r,i+1); tie = @tie[i]
    @last += 1; g = @last
    @out.clause(-g,a); @out.clause(-g,-b)
    @out.clause(-g,tie) if tie != 0
    @out.clause(g,-a,b,-tie)
    k = r
    while k < @n
      if k != i && k != i+1
        u = @edge[k*@n+i]; v = @edge[k*@n+i+1]
        x = @wire[u]; y = @wire[v]
        @wire[u] = mux(g,x,y); @wire[v] = mux(g,y,x)
      k += 1
    lo = edge(r,i); hi = edge(r,i+1)
    @out.clause(-lo,a); @out.clause(hi,-b)
    @out.clause(-lo,b,-tie); @out.clause(hi,-a,-tie)
    @out.clause(-lo,hi,-tie)
    if i+1 < j
      # Restore the sorted suffix. If the pair exchanged, a was
      # bounded by the old entry at i+1 before insertion began.
      z = edge(r,i+2); t = @tie[i+1]
      @out.clause(-g,-hi,z,-t)
      @out.clause(-hi,z,-t)
    @affected[i].each -> (row)
      mapped = renamed(row)
      # The guarded clause forces the other cofactor in the next RUP.
      @out.row(mapped,g); @out.row(mapped)

  # For an ordered pair a <= b, a | !b is equivalent to a == b.
  # The next tie also requires all earlier comparisons to agree.
  -> restrict(r,more)
    i = r+1
    while i+1 < @n
      a = edge(r,i); b = edge(r,i+1); t = @tie[i]
      @order.push(t == 0 ? [-a,b] : [-a,b,-t])
      if more && i > r+1
        @last += 1; h = @last
        @out.clause(h,-a); @out.clause(h,b); @out.clause(-h,a,-b)
        @order.push([h,-a]); @order.push([h,b]); @order.push([-h,a,-b])
        if t != 0
          @last += 1; both = @last
          @out.clause(-both,h); @out.clause(-both,t); @out.clause(both,-h,-t)
          @order.push([-both,h]); @order.push([-both,t]); @order.push([both,-h,-t])
          h = both
        @tie[i] = h
      i += 1

  -> prove
    nv = @last; nc = @formula["flat_ncl"]
    @n = 3
    while @n <= 20 && @n*(@n-1)/2 < nv
      @n += 1
    return false if @n > 20 || nc > 30000
    return false unless wassat_ramsey_lex_check(@formula["flat_lits"],@formula["flat_offs"],
      @formula["flat_lens"],nv,nc,@n,i64[16],@deadline) == 1
    @wire = i64[nv+1]; @edge = i64[@n*@n]; @affected = []
    vertices = i64[nv+1]; e = 0
    @n.times -> (i)
      @affected.push([])
      j = i+1
      while j < @n
        e += 1; @wire[e] = e
        @edge[i*@n+j] = e; @edge[j*@n+i] = e
        vertices[e] = (1 << i) | (1 << j)
        j += 1
    rows = wassat_formula_clauses(@formula)
    rows.each -> (row)
      mask = 0
      row.each -> (x) mask |= vertices[x.abs]
      i = 1
      while i+1 < @n
        @affected[i].push(row) if (mask & (3 << i)) != 0
        i += 1

    @order = []; @tie = i64[@n]
    depth = 4.min(@n-2)
    r = 0
    while r < depth
      j = r+2
      while j < @n
        i = j-1
        while i > r
          return false if clock_ms() >= @deadline
          compare(r,i,j)
          i -= 1
        j += 1
      restrict(r,r+1 < depth)
      r += 1
    project = WassatProjection.new(@out,@last)
    @order.each -> (row) project.add(row)
    rows.each -> (row) project.add(renamed(row))
    project.solve(@deadline,3000000)
