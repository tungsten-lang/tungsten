# In a triangle-free graph, the neighbors of a vertex are independent.
# Select a vertex of degree below d if there is one. Its nonneighbors
# must avoid independent d-sets. Refute that graph after sorting.
# Otherwise every degree equals d. Each neighbor sends d-1 edges outside
# the closed neighborhood, leaving a sparse graph on the nonneighbors.
use projection
use ramsey_lex
use ramsey_neighborhood

+ WassatSparseRamsey
  -> new(@f,@out,@deadline)
    @last = @f["nvars"]

  -> fresh
    @last += 1
    @last

  -> mux(g,x,y)
    return x if x == y
    z = fresh
    @out.clause(-z,-g,y); @out.clause(z,-g,-y)
    @out.clause(-z,g,x); @out.clause(z,g,-x)
    z

  -> both(a,b)
    z = fresh
    @out.clause(-z,a); @out.clause(-z,b); @out.clause(z,-a,-b)
    z

  -> advance(prev,x,cap)
    cur = [@one]; k = 1
    while k <= cap && k <= prev.size
      a = k == prev.size ? 0-@one : prev[k]
      b = prev[k-1]; z = fresh
      @out.clause(z,-a); @out.clause(z,-x,-b)
      @out.clause(-z,a,x); @out.clause(-z,b)
      cur.push(z)
      k += 1
    cur

  -> at(xs,k)
    k < xs.size ? xs[k] : 0-@one

  -> count(xs,cap)
    rows = [[@one]]; cur = rows[0]
    xs.each -> (x)
      cur = advance(cur,x,cap)
      rows.push(cur)
    rows

  -> init
    @one = fresh; @out.clause(@one)
    @e = []
    @n.times -> (v) @e.push(i64[@n])
    id = 0
    @n.times -> (v)
      @e[v][v] = 0-@one
      j = v+1
      while j < @n
        id += 1
        @e[v][j] = @sign*id; @e[j][v] = @sign*id
        j += 1
    @degree = []
    @n.times -> (v)
      row = []; j = 1
      while j < @n
        row.push(@e[v][j == v ? 0 : j])
        j += 1
      @degree.push(count(row,@d+1))
      # Prove the upper bound before introducing conditional copies
      # of the graph. The checker need propagate only the input here.
      @out.start_subtree
      cap(v,@n-1,@d+1,[0-@degree[v][@n-1][@d+1]])

  # Conditional transposition of the root with the first deficient
  # vertex. Slot v of row v stores the edge to the root, so the old
  # degree counter has exactly the order of the new root row.
  -> select
    first = @one; tags = []
    @n.times -> (v)
      ok = @degree[v][@n-1][@d]
      tags.push(both(first,0-ok))
      first = both(first,ok)
    @full = first
    @out.row(tags,@full)
    @tags = tags
    v = 1
    while v < @n
      exchange(0,v,tags[v],0)
      v += 1
    orig = @degree[0]
    @orig = orig
    @degree[0] = count(@e[0][1...@n],@d+1)
    @n.times -> (v)
      prev = v == 0 ? orig : @degree[v]
      j = 1
      while j < @n
        k = 1
        while k <= @d && k <= j
          imply_count(@degree[0][j][k],prev[j][k],@e[0][j],0-tags[v])
          k += 1
        j += 1
      @out.clause(0-tags[v],0-@degree[0][@n-1][@d])
    @out.clause(@full,0-@degree[0][@n-1][@d])
    true

  -> imply_count(x,y,bit,guard)
    @out.clause(-x,y,guard,bit); @out.clause(-x,y,guard)

  -> exchange(i,j,g,start,fixed = 0)
    v = start
    while v < @n
      if v != i && v != j && (v <= @d || v >= fixed)
        a = @e[v][i]; b = @e[v][j]
        x = mux(g,a,b); y = mux(g,b,a)
        @e[v][i] = x; @e[i][v] = x
        @e[v][j] = y; @e[j][v] = y
      v += 1

  # Re-establish the cliques needed in the next subgraph. Only sets
  # containing an exchanged vertex can have changed.
  -> lists(start,k,anchor)
    slots = []
    @n.times -> (i) slots.push([])
    groups(slots,start,k,[],anchor,true)
    slots

  -> groups(slots,start,k,chosen,anchor,indexed)
    if k == 0
      mask = 0; vertices = anchor ? [0]+chosen : chosen
      vertices.each -> (v) mask |= 1 << v
      row = []
      vertices.each -> (a)
        vertices.each -> (b)
          row.push(a*@n+b) if a < b
      unless indexed
        slots.push(row)
        return
      vertices.each -> (v)
        slots[v].push(row)
        slots[v-1].push(row) if v > 0 && (mask & (1 << (v-1))) == 0
    else
      i = start
      while i+k <= @n
        groups(slots,i+1,k-1,chosen+[i],anchor,indexed)
        i += 1

  -> mapped(ids,sgn)
    ids.map -> (p) sgn*@e[p/@n][p%@n]

  -> restore(rows,g,sgn)
    rows.each -> (ids)
      row = mapped(ids,sgn)
      @out.row(row,g); @out.row(row)

  -> selected(rows,sgn)
    rows.each -> (ids)
      row = mapped(ids,sgn)
      @tags.each -> (t) @out.row(row,0-t)
      @out.row(row,0-@full)
      @out.row(row)

  -> family(start,k,anchor)
    slots = []
    groups(slots,start,k,[],anchor,false)
    slots

  # Prove one of two swapped prefix sums by splitting on the two
  # incoming edges. The preceding threshold is the same in both sums.
  -> commute(row,a,b)
    @out.row(row+[a,b]); @out.row(row,a)
    @out.row(row+[0-a,b]); @out.row(row)

  -> bit(v,i)
    @e[v][i == v ? 0 : i]

  # Only one prefix changes in an unaffected row. Rebuild it, then
  # prove that the original next prefix still counts the new pair.
  -> carry(v,i,g)
    prev = @degree[v][i-1]
    x = bit(v,i); y = bit(v,i+1)
    cur = advance(prev,x,@d+1)
    @degree[v][i] = cur
    tail = @degree[v][i+1]
    k = 1
    while k < tail.size
      z = tail[k]; a = at(cur,k); b = cur[k-1]
      clauses = [[z,0-a],[z,0-b,0-y],[0-z,a,y],[0-z,b]]
      clauses.each -> (row)
        commute(row+[g],x,y)
        commute(row,x,y)
      k += 1

  # For each of the two moving rows, transport its whole counter.
  # Under the exchange guard the two columns also trade places.
  -> move(v,i,g)
    xs = []; j = 1
    while j < @n
      xs.push(bit(v,j))
      j += 1
    after = count(xs,@d+1)
    sides = [g,0-g]
    sides.each -> (guard)
      before = @degree[guard == g ? v : 2*i+1-v]
      j = 1
      while j < @n
        if guard == g || j != i
          k = 1
          while k < after[j].size
            a = before[j][k]; b = after[j][k]
            if guard != g && j == i+1
              commute([guard,0-a,b],xs[i-1],xs[i])
              commute([guard,0-b,a],xs[i-1],xs[i])
            else
              imply_count(a,b,xs[j-1],guard)
              imply_count(b,a,xs[j-1],guard)
            k += 1
        j += 1
      @out.clause(after[@n-1][@d],0-@full,guard)
      @out.clause(0-after[@n-1][@d+1],0-@full,guard)
    @out.clause(after[@n-1][@d],0-@full)
    @out.clause(0-after[@n-1][@d+1],0-@full)
    after

  -> permute(i,g,fixed = 0)
    exchange(i,i+1,g,0,fixed)
    @n.times -> (v)
      carry(v,i,g) unless v == i || v == i+1 || (v > @d && v < fixed)
    a = move(i,i,g); b = move(i+1,i,g)
    @degree[i] = a; @degree[i+1] = b

  # Exclude d+1 distinct neighbors by the triangle and independent
  # set clauses. Previous siblings force all skipped edges false.
  -> cap(v,i,k,row)
    if k > 0
      while i >= k
        cap(v,i-1,k-1,row+[0-bit(v,i)])
        i -= 1
    @out.row(row)

  -> regular
    @tags.each -> (t) @out.clause(0-@full,0-t)
    @n.times -> (v)
      return false if clock_ms() >= @deadline
      prev = v == 0 ? @orig : @degree[v]; xs = []
      j = 1
      while j < @n
        xs.push(bit(v,j))
        j += 1
      cur = v == 0 ? @degree[0] : count(xs,@d+1)
      j = 1
      while j < @n
        k = 1
        while k <= @d+1 && k <= j
          imply_count(prev[j][k],cur[j][k],xs[j-1],0-@full)
          imply_count(cur[j][k],prev[j][k],xs[j-1],0-@full)
          k += 1
        j += 1
      @degree[v] = cur
      @out.clause(0-@full,@degree[v][@n-1][@d])
      @out.clause(0-@full,0-@degree[v][@n-1][@d+1])
    true

  # Bubble one more neighbor to the front. For the next sweep we
  # need only cliques in the shorter suffix together with the root.
  -> arrange
    tri = lists(0,3,false)
    round = 1
    while round <= @d
      wassat_prof_note("ramsey select [round]") if env("WASSAT_PROFILE") == "1"
      cliques = lists(round,@d,true)
      j = @n-2
      while j >= round
        return false if clock_ms() >= @deadline
        a = @e[0][j]; b = @e[0][j+1]
        g = both(0-a,b)
        permute(j,g)
        x = @e[0][j]; y = @e[0][j+1]
        @out.clause(x,0-a); @out.clause(x,0-b)
        @out.clause(x,0-y)
        @out.clause(0-x,a,b)
        @out.clause(@e[0][round-1],0-x) if round > 1
        restore(tri[j],g,-1)
        restore(cliques[j],g,1)
        j -= 1
      j = round+1
      while j < @n
        @out.clause(@e[0][round],0-@e[0][j])
        j += 1
      round += 1
    j = @d
    while j < @n
      @out.clause(@full,0-@e[0][j])
      j += 1
    true

  # Sort consecutive rows within blocks tied on the earlier rows.
  # In the deficient case guard the independent-set constraints until
  # the contradiction proves that every vertex has full degree.
  -> residual(first,low)
    tri = lists(first,3,false); cliques = lists(first,@d,false)
    rows = family(first,@d,false)
    guard = low ? @full : 0
    rows.each -> (row) @out.row(mapped(row,1),guard)
    ties = i64[@n]; order = []
    r = first
    while r < first+6 && r+2 < @n
      wassat_prof_note("ramsey residual [first] sort [r]") if env("WASSAT_PROFILE") == "1"
      j = r+2
      while j < @n
        i = j-1
        while i > r
          return false if clock_ms() >= @deadline
          a = @e[r][i]; b = @e[r][i+1]; t = ties[i]
          g = both(a,0-b)
          g = both(t,g) if t != 0
          if low
            exchange(i,i+1,g,r)
          else
            permute(i,g,r)
          x = @e[r][i]; y = @e[r][i+1]
          @out.clause(0-x,a); @out.clause(y,0-b)
          @out.clause(0-x,b,0-t); @out.clause(y,0-a,0-t)
          @out.clause(0-x,y,0-t)
          if i+1 < j
            z = @e[r][i+2]; u = ties[i+1]
            @out.clause(0-g,0-y,z,0-u)
            @out.clause(0-y,z,0-u)
          restore(tri[i],g,-1)
          if low
            cliques[i].each -> (ids)
              row = mapped(ids,1)
              @out.row(row+[guard],g); @out.row(row,guard)
          else
            restore(cliques[i],g,1)
          i -= 1
        j += 1
      i = r+1
      while i+1 < @n
        a = @e[r][i]; b = @e[r][i+1]; t = ties[i]
        order.push(t == 0 ? [0-a,b] : [0-a,b,0-t])
        if i > r+1
          h = 0-both(0-a,b)
          order.push([h,0-a]); order.push([h,b]); order.push([0-h,a,0-b])
          if t != 0
            m = both(t,h)
            order.push([0-m,h]); order.push([0-m,t]); order.push([m,0-t,0-h])
            h = m
          ties[i] = h
        i += 1
      r += 1
    extra = low ? [] : sparse(first)
    @out.start_projection unless low
    p = WassatProjection.new(@out,@last)
    order.each -> (row) p.add(row)
    family(first,3,false).each -> (ids) p.add(mapped(ids,-1))
    rows.each -> (ids) p.add(guard == 0 ? mapped(ids,1) : [guard]+mapped(ids,1))
    extra.each -> (row) p.add(row)
    p.solve(@deadline,3000000,0-guard)

  # Select the sparse reduction only at the first impossible order
  # predicted by the degree bound. This selects a strategy. The proof
  # itself uses only the checked input families and new definitions.
  -> applies
    nv = @last; nc = @f["flat_ncl"]
    return false if nv < 36 || nv > 276 || nc > 400000
    @n = 9
    while @n*(@n-1)/2 < nv
      @n += 1
    return false unless @n*(@n-1)/2 == nv
    ls = @f["flat_lits"]; os = @f["flat_offs"]; ns = @f["flat_lens"]
    @sign = 0; other = 0; @d = 0
    ci = 0
    while ci < nc
      return false if ns[ci] < 3 || ns[ci] > 21
      if ns[ci] == 3
        @sign = ls[os[ci]] < 0 ? 1 : -1
      else
        other = ls[os[ci]] > 0 ? 1 : -1
        @d = 3
        while @d*(@d+1)/2 < ns[ci]
          @d += 1
        return false unless @d*(@d+1)/2 == ns[ci]
      ci += 1
    return false if @sign == 0 || @sign != other || @d < 3
    work = i64[16]
    return false unless wassat_ramsey_triangle_bound(@d+1,@n,work,@deadline) == @n
    st = i64[16]
    wassat_ramsey_lex_check(ls,os,ns,nv,nc,@n,st,@deadline) == 1 && st[5] == 2

  -> prove
    init
    select
    wassat_prof_note("ramsey root") if env("WASSAT_PROFILE") == "1"
    selected(family(0,3,false),-1)
    selected(family(1,@d,true),1)
    wassat_prof_note("ramsey degrees") if env("WASSAT_PROFILE") == "1"
    return false unless regular
    return false unless arrange
    saved = []
    @e.each -> (row)
      copy = i64[@n]
      @n.times -> (i) copy[i] = row[i]
      saved.push(copy)
    return false unless residual(@d,true)
    @e = saved
    j = 1
    while j <= @d
      @out.clause(@e[0][j])
      j += 1
    while j < @n
      @out.clause(0-@e[0][j])
      j += 1
    residual(@d+1,false)

  # List edges lexicographically. The incidences at a vertex then
  # appear in the same order as its degree counter. Merge one more
  # vertex into a running count of incident edges, counting an edge
  # twice when both endpoints are in the merged set.
  -> sparse(first)
    order = []
    i = 1
    while i < @n
      j = first.max(i+1)
      while j < @n
        order.push([i,j,@e[i][j]])
        j += 1
      i += 1
    total = @d*(@n-first); cross = @d*(@d-1)
    cap = (total-cross)/2; prev = []
    order.size.times -> (p) prev.push([@one])
    v = first
    while v < @n
      cur = [@one]; prefix = 0; p = 0
      width = (v-first)*@d
      order.each -> (entry)
        a = entry[0]; b = entry[1]; x = entry[2]
        old = prev[p]
        if a <= v
          cur = advance(cur,x,width+@d+1) if a >= first && a <= v
          cur = advance(cur,x,width+@d+1) if b <= v
          prefix = b if v == a
          prefix = a if v == b
          # Bounds i and j on the two prefixes imply i+j on the merge.
          # The current edge is the only bit needed to lift the previous step.
          i = 0
          while i <= width && i <= old.size-1
            j = 0
            while j <= @d && i+j+1 < cur.size
              y = at(old,i+1); z = at(@degree[v][prefix],j+1)
              w = cur[i+j+1]
              @out.clause(0-w,y,z,x); @out.clause(0-w,y,z)
              j += 1
            i += 1
        prev[p] = cur
        p += 1
      @out.clause(0-at(cur,width+@d+1))
      v += 1

    # In the final list each cross edge contributes once. Each
    # neighbor has d-1 of these, before any internal edge is counted.
    remaining = [@one]; extra = []; p = 0
    order.each -> (entry)
      a = entry[0]; b = entry[1]; x = entry[2]
      cur = prev[p]
      if a < first
        k = 1
        while k < @d && k <= b-first+1
          y = @degree[a][b][k+1]
          z = cur[(a-1)*(@d-1)+k]
          @out.clause(0-y,z,x); @out.clause(0-y,z)
          k += 1
        @out.clause(cur[a*(@d-1)]) if b == @n-1
      else
        now = advance(remaining,x,cap+1)
        k = 1
        while k < now.size
          y = now[k]; z = at(cur,cross+2*k)
          @out.clause(0-y,z,x); @out.clause(0-y,z)
          extra.push([y,0-remaining[k]]) if k < remaining.size
          extra.push(k == 1 ? [y,0-x] : [y,0-x,0-remaining[k-1]])
          k += 1
        remaining = now
      p += 1
    extra.push([0-remaining[cap+1]])
    extra
