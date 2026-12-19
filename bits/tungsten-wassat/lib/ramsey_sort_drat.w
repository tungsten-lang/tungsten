# Sort the edges at one vertex by conditionally exchanging *vertices*.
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

  -> compare(i)
    a = @wire[i]; b = @wire[i+1]
    @last += 1; g = @last
    @out.clause(-g,a); @out.clause(-g,-b); @out.clause(g,-a,b)
    k = 0
    while k < @n
      if k != i && k != i+1
        u = @edge[k*@n+i]; v = @edge[k*@n+i+1]
        x = @wire[u]; y = @wire[v]
        @wire[u] = mux(g,x,y); @wire[v] = mux(g,y,x)
      k += 1
    lo = @wire[i]; hi = @wire[i+1]
    @out.clause(-lo,a); @out.clause(-lo,b)
    @out.clause(hi,-a); @out.clause(hi,-b)
    @out.clause(-hi,a,b); @out.clause(-lo,hi)
    @affected[i].each -> (row)
      mapped = renamed(row)
      @out.row(mapped,g); @out.row(mapped,-g); @out.row(mapped)

  -> prove
    nv = @last; nc = @formula["flat_ncl"]
    @n = 3
    while @n <= 20 && @n*(@n-1)/2 < nv
      @n += 1
    return false if @n > 20 || nc > 20000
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

    # Insertion sort. The previous maximum of each pair also bounds
    # the next maximum to its left, preserving the sorted suffix.
    j = 2
    while j < @n
      i = j-1
      while i >= 1
        return false if clock_ms() >= @deadline
        compare(i)
        @out.clause(0-@wire[i+1],@wire[i+2]) if i+1 < j
        i -= 1
      j += 1
    project = WassatProjection.new(@out,@last)
    i = 1
    while i+1 < @n
      project.add([0-@wire[i],@wire[i+1]])
      i += 1
    rows.each -> (row) project.add(renamed(row))
    project.solve(@deadline,1000000)
