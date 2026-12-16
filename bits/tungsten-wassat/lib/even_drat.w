# Lift a bound from a network of possibly truncated comparators.
# Keep the live wires in a sequence. A swap changes just one prefix
# counter. Bring a comparator's inputs to the end, replace them by
# its outputs, and carry the forbidden count through its truth table.
use occupancy_drat
use even_cover

+ WassatOccupancyDRAT
  -> comparators
    bal = i32[@nv+1]; wires = i32[6]; signs = i64[14]; scope = i64[14]; state = i64[8]
    @steps = []; ci = 0
    while ci < @nc && @lens[ci] != 4
      old = state[1]
      ci = wassat_even_comparator(@lits,@offs,@lens,ci,@nc,bal,wires,signs,scope,state)
      return false if ci < 0
      ins = []; outs = []; i = 0
      while i < state[6]
        ins.push(wires[i]); i += 1
      while i < state[6]+state[7]
        outs.push(wires[i]); i += 1
      @steps.push([ins,outs,state[1]-old])
    return false if ci == @nc || @nc-ci > 1024
    @limit = state[1]+1; @sites = []; indices = i32[@nv+1]; v = 1
    while v <= @nv
      return false if bal[v] != 0 && bal[v] != 1
      if bal[v] == 1
        @sites.push(v); indices[v] = @sites.size
      v += 1
    @n = @sites.size
    return false if @n > 63 || @n < 4 || @limit < 2 || @limit > @n
    @edges = i64[@nc-ci]; i = 0
    while ci < @nc
      return false unless @lens[ci] == 4
      j = 0
      while j < 4
        x = @lits[@offs[ci]+j]
        return false if x <= 0 || indices[x] == 0
        @edges[i] |= 1 << (indices[x]-1); j += 1
      return false unless popcount(@edges[i]) == 4
      ci += 1; i += 1
    @side = wassat_even_color(@edges,@n)
    @side != 0

  -> exchange(i)
    x = @live[i]; y = @live[i+1]
    mid = increment(@totals[i],y,@limit)
    last = @totals[i+2]; j = 1
    while j <= last.size
      a = at(mid,j); b = at(mid,j-1); z = last[j-1]
      # Reuse the old two-wire total. Restricting x and y reduces
      # either ordering to the same threshold on the common prefix.
      rows = [[z,0-a],[z,0-b,0-x],[0-z,a,b],[0-z,a,x]]
      rows.each -> (row)
        @out.row(row+[x],y); @out.row(row,x)
        @out.row(row+[0-x],y); @out.row(row)
      j += 1
    @totals[i+1] = mid; @live[i] = y; @live[i+1] = x

  -> table(row,wires,i)
    if i < wires.size
      x = wires[i]
      table(row+[x],wires,i+1)
      table(row+[0-x],wires,i+1)
    @out.row(row)

  -> bound
    @live = @left+@right
    @totals = count(@live,@limit); @initial = @totals+[]
    need = @limit
    @steps.each -> (step)
      return false if clock_ms() >= @deadline
      stop = @live.size; old = at(@totals[stop],need)
      step[0].each -> (x)
        i = 0
        while i < stop && @live[i] != x
          i += 1
        return false if i == stop
        stop -= 1
        while i < stop
          exchange(i); i += 1
      while @live.size > stop
        @live.pop; @totals.pop
      step[1].each -> (x)
        @totals.push(increment(@totals[@live.size],x,@limit))
        @live.push(x)
      need -= step[2]
      table([0-old,at(@totals[@live.size],need)],step[0]+step[1],0)
    return false if !@live.empty? || need != 1
    @out.clause(0-at(@initial[@n],@limit))
    true

  # Give the two halves their own counters. Copy the edges to fresh
  # wires for a propagation search independent of the sorting circuit.
  -> halves
    @offset = @last+1; @last += @n
    a = []; b = []; i = 0
    while i < @n
      z = @offset+i; x = @sites[i]
      @out.clause(z,-x); @out.clause(-z,x)
      if (@side & (1 << i)) != 0
        a.push(z)
      else
        b.push(z)
      i += 1
    l = count(a,@limit); r = count(b,@limit)
    @la = l[a.size]; @rb = r[b.size]
    i = 1
    while i <= a.size
      j = 1
      while j <= l[i].size
        row = [0-at(l[i],j),at(@initial[i],j)]
        @out.row(row,0-a[i-1]); @out.row(row)
        j += 1
      i += 1
    i = 1
    while i <= b.size
      p = 0
      while p <= @la.size
        q = 0
        while q <= r[i].size && p+q <= @limit
          row = [0-at(@la,p),0-at(r[i],q),at(@initial[a.size+i],p+q)]
          @out.row(row,0-b[i-1]); @out.row(row)
          q += 1
        p += 1
      i += 1
    p = 0
    while p <= @limit
      @out.clause(0-at(@la,p),0-at(@rb,@limit-p)); p += 1
    i = 0
    while i < @edges.size
      mask = @edges[i]; row = []
      while mask != 0
        row.push(@offset+cttz(mask)); mask &= mask-1
      @out.row(row); i += 1
    @out.start_prefix

  # Pick an unselected vertex on the first side. When it is complete,
  # the remaining crossing edges are binary exclusions. Branch on the
  # highest residual degree. Every excluded neighbor is forced by UP.
  -> visit(picked,cand,more,first) (i64 i64 i64 i64) bool
    @visited += 1
    if (@visited & 65535) == 0
      return false if @visited > 100000000 || clock_ms() >= @deadline
    rem = popcount(cand) ## i64
    if rem < more
      @out.row(@path)
      return true
    if first != 0 && cand == 0
      i = 0 ## i64
      while i < @n
        @links[i] = 0; i += 1
      i = 0
      while i < @num
        if (@mixed[i] & picked) == @mixed[i]
          pair = @mixed[i+1] ## i64
          x = cttz(pair); y = cttz(pair & (pair-1))
          @links[x] |= 1 << y; @links[y] |= 1 << x
        i += 2
      return visit(0,@other,@need-popcount(picked),0)
    return false if first == 0 && more <= 0
    v = cttz(cand) ## i64
    if first == 0
      bits = cand ## i64
      best = -1 ## i64
      while bits != 0
        u = cttz(bits) ## i64
        degree = popcount(cand & @links[u]) ## i64
        if degree > best
          best = degree; v = u
        bits &= bits-1
      if rem == more && best > 0
        @out.row(@path)
        return true
    rest = cand ^ (1 << v) ## i64
    allowed = rest ## i64
    allowed &= (-1 ^ @links[v]) if first == 0
    j = @starts[v] ## i64
    while j < @starts[v+1]
      missing = @bad[j] & (-1 ^ picked) ## i64
      if missing == 0
        return visit(picked,rest,more,first)
      allowed &= (-1 ^ missing) if (missing & (missing-1)) == 0
      j += 1
    @path.push(@offset+v)
    return false unless visit(picked | (1 << v),allowed,more-1,first)
    @path.pop
    visit(picked,rest,more,first)

  -> cut_search
    @links = i64[@n]; @starts = i32[@n+1]; @bad = i64[4*@edges.size]
    @mixed = i64[2*@edges.size]; v = 0; j = 0
    while v < @n
      i = 0
      while i < @edges.size
        e = @edges[i]; h = e & @side
        if (h == 0 || h == e) && (e & (1 << v)) != 0
          @bad[j] = e ^ (1 << v); j += 1
        i += 1
      v += 1; @starts[v] = j
    @need = @n+1-@limit; must = @need/2
    @visited = 0; @path = [at(@la,@left.size-must+1)]
    turn = 0
    while turn < 2
      @num = 0; i = 0
      while i < @edges.size
        e = @edges[i]; h = e & @side
        if h != 0 && h != e
          return false if popcount(h) != 2
          @mixed[@num] = h; @mixed[@num+1] = e ^ h; @num += 2
        i += 1
      @other = ((1 << @n)-1) ^ @side
      return false unless visit(0,@side,must,1)
      @side = @other; @path = []; must = @need-must+1; turn += 1
    true

  -> even
    return false if @nv > 8192 || @nc < 2 || @nc > 32768 || @lens[@nc-1] != 4
    return false unless comparators
    start
    @left = []; @right = []; i = 0
    while i < @n
      if (@side & (1 << i)) != 0
        @left.push(@sites[i])
      else
        @right.push(@sites[i])
      i += 1
    return false unless bound
    halves
    cut_search
