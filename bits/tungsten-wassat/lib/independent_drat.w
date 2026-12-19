# An exact-count automaton over the vertices of a conflict graph.
# Compute a candidate upper bound for each connected component, then
# prove each bound independently with a guarded CDCL refutation. Merge
# the prefix counters in the input order to compare with the automaton.
use threshold_cover
use projection

+ WassatIndependentDRAT
  -> new(@formula,@out,@deadline)
    @nv = @formula["nvars"]; @nc = @formula["flat_ncl"]
    @ls = @formula["flat_lits"]; @os = @formula["flat_offs"]; @ns = @formula["flat_lens"]

  # Each position i has one state per count from 0 to min(i,k).
  # Inspect only clauses needed to reconstruct the lower bounds.
  -> decode
    @n = 0; unit = false; ci = 0
    while ci < @nc
      j = @os[ci]
      unit = true if @ns[ci] == 1 && @ls[j] == @nv
      @n = @ls[j+1]-1 if @ns[ci] == 2 && @ls[j] == 1 && @ls[j+1] > 1
      ci += 1
    return false unless unit && @n >= 3 && @n <= 512
    @k = 1
    while @k <= 128 && @k <= @n && @n*(@k+2)-@k*(@k-1)/2 < @nv
      @k += 1
    return false if @k > 128 || @k > @n || @n*(@k+2)-@k*(@k-1)/2 != @nv
    @start = i64[@n+2]; pos = i64[@nv+1]; v = @n+1; i = 1
    while i <= @n
      @start[i] = v; j = 0
      while j <= @k && j <= i
        pos[v] = i; v += 1; j += 1
      i += 1
    @edge = i8[(@n+1)*(@n+1)]
    left = i8[@nv+1]; right = i8[@nv+1]; step = i8[@nv+1]
    disjoint = i8[@nv+1]; some = i8[@n+1]
    ci = 0
    while ci < @nc
      return false if (ci & 8191) == 0 && clock_ms() >= @deadline
      j = @os[ci]; width = @ns[ci]
      if width >= 2
        a = @ls[j]; b = @ls[j+1]
        if width == 2 && a < 0 && b < 0
          x = 0-a; y = 0-b
          if x <= @n && y <= @n && x != y
            @edge[x*(@n+1)+y] = 1; @edge[y*(@n+1)+x] = 1
          elsif x > @n && y > x && pos[x] == pos[y] && y == @start[pos[x]]+pos[x]
            disjoint[x] = 1
        elsif width == 3 && a < 0-@n
          v = 0-a; i = pos[v]; t = v-@start[i]; c = @ls[j+2]
          if i >= 2
            left[v] = 1 if b == i && c == @start[i-1]+t
            right[v] = 1 if b == 0-i && c == @start[i-1]+t-1
          step[v] = 1 if i < @k && b == i+1 && c == @start[i+1]+t
        elsif a > @n
          i = pos[a]
          if a == @start[i] && width == i+1
            p = 1
            while p < width && @ls[j+p] == a+p
              p += 1
            some[i] = 1 if p == width
      ci += 1
    # At the upper diagonal, skipping x sends every predecessor
    # to a competing state. All other states have explicit branches.
    i = 1
    while i <= @n
      t = @k-(@n-i); t = 1 if t < 1
      while t <= i && t <= @k
        v = @start[i]+t
        return false if i > 1 && right[v] == 0
        if t < i
          return false if left[v] == 0
        else
          return false if i > 1 && some[i-1] == 0
          j = 0
          while j < i
            return false if disjoint[@start[i]+j] == 0
            return false if i > 1 && step[@start[i-1]+j] == 0
            j += 1
          @out.clause(0-v,i)
        t += 1
      i += 1
    true

  -> components
    ast = i64[@n+2]; adj = i64[@n*@n]; work = i64[2]
    @owner = i64[@n+1]; @sizes = []; @caps = []
    x = 1; p = 0
    while x <= @n
      ast[x] = p; y = 1
      while y <= @n
        if @edge[x*(@n+1)+y] != 0
          adj[p] = y; p += 1
        y += 1
      x += 1
    ast[x] = p
    x = 1; total = 0
    while x <= @n
      if @owner[x] == 0
        id = @caps.size+1; @owner[x] = id
        queue = [x]; i = 0
        while i < queue.size
          u = queue[i]; j = ast[u]
          while j < ast[u+1]
            y = adj[j]
            if @owner[y] == 0
              @owner[y] = id; queue.push(y)
            j += 1
          i += 1
        seed = i64[@n+1]; seed[x] = 1
        cap = wassat_tc_alpha(ast,adj,seed,@n,@k,work,@deadline)
        return false if cap < 1
        total += cap
        return false if total >= @k
        @caps.push(cap); @sizes.push(queue.size)
      x += 1
    # Share spare capacity among the components to simplify local proofs.
    @prefix = [0]; i = 0
    while i < @caps.size
      capacity = @caps[i]+(@k-1-total)*@sizes[i] / @n
      @prefix.push(@prefix[i]+capacity.min(@sizes[i])); i += 1
    true

  -> threshold(row,k)
    return @one if k <= 0
    k <= row.size ? row[k-1] : 0-@one

  -> advance(old,x,limit)
    row = []; k = 1
    while k <= old.size+1 && k <= limit
      a = threshold(old,k); b = threshold(old,k-1)
      @last += 1; z = @last
      @out.clause(z,-a); @out.clause(z,-b,-x)
      @out.clause(-z,a,b); @out.clause(-z,a,x)
      if k > 1
        prev = row[k-2]
        @out.clause(-z,prev,x); @out.clause(-z,prev)
      row.push(z); k += 1
    row

  # If both children have at most p and q true inputs respectively,
  # the parent has at most p+q. On x=false use the previous prefix's
  # same inequality. On x=true decrease the affected child's bound by
  # one. Keep the overflow bit at each node until the local proofs
  # discharge it. No component bound is assumed during this induction.
  -> extend(node,lo,hi,g,x)
    old = @counts[node]
    if hi-lo == 1
      row = advance(old,x,@prefix[hi]-@prefix[lo]+1)
      k = 1
      while k <= row.size
        a = threshold(old,k); b = threshold(old,k-1)
        @parts[g].push([0-row[k-1],a,b])
        @parts[g].push([0-row[k-1],a,x])
        k += 1
      @counts[node] = row; @leaf[g] = node
      return 0
    mid = (lo+hi)/2; child = 2*node
    if g < mid
      extend(child,lo,mid,g,x)
    else
      extend(child+1,mid,hi,g,x)
    a = @counts[child]; b = @counts[child+1]
    row = advance(old,x,@prefix[hi]-@prefix[lo]+1)
    p = 0
    while p <= @prefix[mid]-@prefix[lo] && p < row.size
      l = threshold(a,p+1); q = 0
      while q <= @prefix[hi]-@prefix[mid] && p+q < row.size
        r = threshold(b,q+1); z = row[p+q]
        @out.clause(-z,l,r,x); @out.clause(-z,l,r)
        q += 1
      p += 1
    @counts[node] = row
    0

  -> local_bound(g)
    row = @counts[@leaf[g]]; cap = @prefix[g+1]-@prefix[g]
    return true if row.size <= cap
    project = WassatProjection.new(@out,@last)
    project.add([@one])
    @parts[g].each -> (clause) project.add(clause)
    i = 1
    while i <= @n
      if @owner[i] == g+1
        j = 1
        while j < i
          project.add([0-i,0-j]) if @edge[i*(@n+1)+j] != 0
          j += 1
      i += 1
    project.solve(@deadline,500000,row[cap])

  -> prove
    return false if @nv < 6 || @nv > 100000 || @nc > 3000000
    return false unless decode && components
    @one = @nv+1; @last = @one; @out.clause(@one)
    groups = @caps.size; @counts = []; @parts = []; @leaf = i64[groups]
    (4*groups).times -> (i) @counts.push([])
    groups.times -> (i) @parts.push([])
    limit = @prefix[groups]+1; x = 1
    while x <= @n
      return false if clock_ms() >= @deadline
      extend(1,0,groups,@owner[x]-1,x)
      t = @k-(@n-x); t = 1 if t < 1
      while t <= x && t <= @k
        z = threshold(@counts[1],t.min(limit))
        v = @start[x]+t
        @out.clause(0-v,z,x); @out.clause(0-v,z)
        t += 1
      x += 1
    g = 0
    while g < groups
      return false unless local_bound(g)
      g += 1
    @out.clause
    true
