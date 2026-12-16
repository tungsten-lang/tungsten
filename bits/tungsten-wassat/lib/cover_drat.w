# A positive edge x OR y forces at least one endpoint into a cover.
# Each clique can therefore contribute at most one omitted vertex.
# Count occurrences in a uniform multicover, then compare the bound
# to the input's sequential at-most counter in its own variable order.
use projected_drat

+ WassatCoverDRAT
  -> new(@formula,@out,@deadline)
    @nv = @formula["nvars"]; @last = @nv; @n = 0

  -> input(i,k)
    @n+(i-1)*@limit+k

  -> present(xs)
    @ids.has_key?(xs.sort.join(","))

  -> decode
    @ids = {}; @edges = {}
    clauses = wassat_formula_clauses(@formula)
    clauses.each -> (row)
      if row.size == 2 && row[0] > 0 && row[1] > 0
        x = row[0]; y = row[1]
        return false if x == y || x > 320 || y > 320
        @n = x if x > @n
        @n = y if y > @n
        @edges[x*321+y] = true; @edges[y*321+x] = true
      elsif row.size <= 3
        @ids[row.sort.join(",")] = true
    return false if @n < 3
    @limit = (@nv-@n)/(@n-1)
    return false if @limit < 1 || @limit >= @n || input(@n-1,@limit) != @nv
    i = 1
    while i < @n
      return false unless present([0-i,input(i,1)])
      k = 1
      while k < i && k <= @limit
        old = 0-input(i-1,k)
        return false unless present([old,input(i,k)])
        if k < @limit
          return false unless present([old,0-i,input(i,k+1)])
        else
          return false unless present([old,0-i])
        k += 1
      i += 1
    present([0-@n,0-@nv])

  # Only count an edge's common neighborhood if every edge is present.
  # Pad lower multiplicities with singleton groups (zero demand).
  -> groups
    @groups = []; seen = {}; uses = i64[@n+1]; @copies = 0
    i = 1
    while i <= @n
      j = i+1
      while j <= @n
        if @edges[i*321+j]
          xs = []; k = 1
          while k <= @n
            xs.push(k) if k == i || k == j || (@edges[i*321+k] && @edges[j*321+k])
            k += 1
          key = xs.join(",")
          unless seen[key]
            seen[key] = true; good = true
            xs.each -> (a)
              xs.each -> (b)
                good = false if a != b && !@edges[a*321+b]
            if good
              @groups.push(xs)
              xs.each -> (a)
                uses[a] += 1
                @copies = uses[a] if uses[a] > @copies
        j += 1
      i += 1
    return false if @copies == 0 || @copies > 3
    i = 1
    while i <= @n
      while uses[i] < @copies
        @groups.push([i]); uses[i] += 1
      i += 1
    @groups.size < @copies*(@n-@limit) && @groups.size <= 160

  # Row j means at most j omissions so far. The input x either leaves
  # the allowance intact or consumes one. Keep the fresh pivot first.
  -> extend(prev,x,g)
    row = []; j = 0
    while j <= g
      a = bound(prev,j); b = bound(prev,j-1)
      if a == b
        row.push(a)
      else
        @last += 1; z = @last
        @out.clause(z,-x,-a); @out.clause(-z,-x,a)
        @out.clause(z,x,-b); @out.clause(-z,x,b)
        row.push(z)
      # When the first new vertex is selected, the unchanged prefix
      # still has to imply the bound with one more allowed omission.
      if j > 0
        @out.clause(0-row[j-1],row[j],x)
        @out.clause(0-row[j-1],row[j])
      j += 1
    row

  -> bound(row,j)
    return 0-@one if j < 0
    j < row.size ? row[j] : @one

  # Merge a clique into the sorted sequence. For every bound on the
  # old prefix, the new prefix allows one more omission, or the same
  # number if all inserted vertices so far are true. Split on x.
  -> merge(xs,g)
    order = []; table = [[]]; i = 0; k = 0; all = @one
    while i < @order.size || k < xs.size
      insert = k < xs.size && (i == @order.size || xs[k] <= @order[i])
      if insert
        x = xs[k]; k += 1
      else
        x = @order[i]; i += 1
      if k == 0
        table.push(@table[i])
      else
        if insert
          @last += 1; z = @last
          @out.clause(-z,all); @out.clause(-z,x); @out.clause(z,-all,-x)
          # Omitting this vertex forces all the earlier clique members.
          @out.clause(x,all)
          all = z
        row = extend(table[order.size],x,g)
        j = 0
        while j < g
          a = 0-bound(@table[i],j)
          b = bound(row,j+1); c = bound(row,j)
          @out.clause(a,b,x); @out.clause(a,b)
          @out.row([a,c,0-all,x]) unless insert
          @out.clause(a,c,0-all)
          j += 1
        @out.clause(row[g])
        table.push(row)
      order.push(x)
    @order = order; @table = table

  -> link
    i = 1
    while i <= @n
      row = @table[i*@copies]; j = 0
      while j < i && j < @n-@limit
        if i-j <= @limit+1
          a = 0-bound(row,j*@copies)
          b = i-j == @limit+1 ? 0-@one : input(i,i-j)
          @out.clause(a,b,i); @out.clause(a,b)
        j += 1
      i += 1
    @out.clause
    true

  -> prove
    return false if @nv > 110000 || @formula["flat_ncl"] > 250000
    return false unless decode && groups
    @last += 1; @one = @last; @out.clause(@one)
    @order = []; @table = [[]]; g = 0
    @groups.each -> (xs)
      return false if clock_ms() >= @deadline || @last > 4000000
      g += 1; merge(xs,g)
    link
