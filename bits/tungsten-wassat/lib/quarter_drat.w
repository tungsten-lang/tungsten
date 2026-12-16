# Each position in a sliding interval of length k reaches one of
# (at most) two flags. On an edge all pairs of flags for that interval
# exclude one another. Recover and check this stronger property before
# using one flag as a short proof about many labels at once.
use cyclic_drat

-> wassat_window_has(bits,words,v,j) (i64[] i64 i64 i64) bool
  (bits[v*words+j/64] & (1 << (j%64))) != 0

-> wassat_cycle_windows(n,k,owner,cells,pairs,front,back,edges,flags,deadline) (i64 i64 i32[] i32[] i32[] i64 i64 i8[] i32[] i64) bool
  words = (n+63)/64 ## i64
  bits = i64[words*owner.size]
  first = i32[owner.size]; second = i32[owner.size]
  i = 0 ## i64
  while i < n*n
    j = i%n ## i64
    bits[cells[i]*words+j/64] = 1 << (j%64)
    i += 1
  i = 0
  while i < front
    a = pairs[i]; b = pairs[i+1]
    if owner[a] > 0 && owner[a] == owner[b]
      j = 0
      while j < words
        bits[b*words+j] |= bits[a*words+j]
        j += 1
    i += 2
  # Choose a neighbor for each flag. The union of the labels of its
  # conflicting flags suggests the start of the window.
  i = back
  while i < pairs.size
    a = pairs[i]; b = pairs[i+1]
    if owner[a] > 0 && owner[b] > 0 && owner[a] != owner[b]
      t = 0 ## i64
      while t < 2
        if first[a] == 0
          first[a] = b
        elsif owner[first[a]] == owner[b] && first[a] != b
          second[a] = b
        x = a; a = b; b = x
        t += 1
    i += 2
  slot = i32[owner.size]
  v = 1 ## i64
  while v < owner.size
    a = first[v]; b = second[v]
    if a != 0
      last = wassat_window_has(bits,words,a,n-1) || wassat_window_has(bits,words,b,n-1)
      j = 0
      while j < n
        cur = wassat_window_has(bits,words,a,j) || wassat_window_has(bits,words,b,j)
        break if cur && !last
        last = cur; j += 1
      return false if j == n
      at = 2*((owner[v]-1)*n+j) ## i64
      at += 1 if flags[at] != 0
      return false if flags[at] != 0
      flags[at] = v; slot[v] = 2*j+(at%2)+1
    v += 1
  # Each flag set must cover the whole interval by actual implications.
  i = 0
  while i < n*n
    return false if (i & 4095) == 0 && clock_ms() >= deadline
    a = flags[2*i]; b = flags[2*i+1]
    j = 0
    while j < k
      col = (i+j)%n ## i64
      return false unless wassat_window_has(bits,words,a,col) || wassat_window_has(bits,words,b,col)
      j += 1
    i += 1
  # Mark the actual negative binaries on every edge. A missing
  # implication or an incomplete product must stop the proof.
  index = i32[n*n]; count = 0 ## i64
  i = 0
  while i < n*n
    if edges[i] != 0
      count += 1
      index[i] = count
    i += 1
  masks = i32[(count+1)*n]
  i = back
  while i < pairs.size
    a = pairs[i]; b = pairs[i+1]; i += 2
    next if slot[a] == 0 || slot[b] == 0 || owner[a] == owner[b]
    if owner[a] > owner[b]
      x = a; a = b; b = x
    e = index[(owner[a]-1)*n+owner[b]-1] ## i64
    p = slot[a]-1 ## i64
    q = slot[b]-1 ## i64
    masks[e*n+p/2] |= 1 << (2*(p%2)+q%2) if p/2 == q/2
  i = 0
  while i < n*n
    e = index[i]
    if e != 0
      j = 0
      while j < n
        mask = 1 ## i64
        mask |= 2 if flags[2*((i%n)*n+j)+1] != 0
        mask |= mask << 2 if flags[2*((i / n)*n+j)+1] != 0
        return false if (masks[e*n+j] & mask) != mask
        j += 1
    i += 1
  true

+ WassatCyclicDRAT
  # Anchor a four-clique in increasing label order. Each gap is
  # between k and k+4s, s = n/4-k. Represent an interval relative
  # to the start of a block of w possible labels for the first row.
  # Label u lies between color[u]*q-lo and color[u]*q+hi+w-1.
  -> plan(order,base,width)
    colors = i32[4]; state = []; nodes = []; i = 0
    while i < @n
      state.push(0-1); i += 1
    i = 0
    while i < 4
      v = order[i]; colors[base[v]] = i
      state[v] = i
      nodes.push([v,i*@s,(i == 0 ? 0 : 4-i)*@s,[]]); i += 1
    # The two extreme k-windows containing a known neighbor
    # exclude their union. The six windows from three other classes
    # must overlap, leaving just one bounded arc for this vertex.
    changed = true; pass = 0
    while changed && pass < 32
      return nil if clock_ms() >= @deadline
      changed = false; pass += 1; u = 0
      while u < @n
        v = u; u += 1
        next if state[v] >= 0 && state[v] < 4
        c = colors[base[v]]; low = [0,@n,@n,@n]; high = [0,@n,@n,@n]
        parents = [0,0,0,0,0,0,0,0]
        @adj[v].each -> (p)
          next if state[p] < 0
          j = (colors[base[p]]+4-c)%4
          node = nodes[state[p]]
          if node[1] < low[j]
            low[j] = node[1]; parents[2*j] = state[p]
          if node[2] < high[j]
            high[j] = node[2]; parents[2*j+1] = state[p]
        next if low[1]+high[2]+width > 2*@gap-@q || low[2]+high[3]+width > 2*@gap-@q
        lo = low[3]+@s; hi = high[1]+@s
        next if lo+hi+width > @gap
        if state[v] >= 0
          old = nodes[state[v]]
          next if old[1] <= lo && old[2] <= hi
        arcs = []; j = 1
        while j <= 3
          center = (c+j)*@q
          arcs.push([parents[2*j],center-low[j]])
          arcs.push([parents[2*j+1],center+high[j]+width-@gap])
          j += 1
        state[v] = nodes.size
        nodes.push([v,lo,hi,arcs])
        changed = true
    # Select one class with more mandatory rows than available
    # labels. Trace only the dependencies of the chosen rows.
    radius = 0
    while 2*radius+width <= 80
      need = 2*radius+width+1; groups = [[],[],[],[]]; i = 0
      while i < @n
        if state[i] >= 0
          node = nodes[state[i]]
          if node[1] <= radius && node[2] <= radius
            group = groups[base[i]]
            group.push(i)
            return [order,nodes,group,state] if group.size == need
        i += 1
      radius += 1
    nil

  -> plans(result)
    left = result["left"]; right = result["right"]; heads = result["heads"]; occ = result["occ"]
    anchor = i32[4]; classes = i32[@n]
    return false unless wassat_quarter_cliques(@n,left,right,heads,occ,i8[@n*@n],anchor,i64[24],i64[4],@deadline)
    return false unless wassat_quarter_force(@n,left,right,heads,occ,anchor,i32[@n],classes)
    @adj = []; u = 0
    while u < @n
      row = []; j = heads[u]
      while j < heads[u+1]
        row.push(left[occ[j]] ^ right[occ[j]] ^ u)
        j += 1
      @adj.push(row); u += 1
    @stride = 1+@s*2
    while @stride > 0
      i = 0
      while i < 4
        @root = anchor[i]; @others = []; j = 0
        while j < 4
          @others.push(anchor[j]) if i != j
          j += 1
        @plans = []; j = 0
        while j < 3
          order = [@root,@others[j],@others[(j+1)%3],@others[(j+2)%3]]
          entry = plan(order,classes,@stride)
          break if entry == nil
          @plans.push(entry); j += 1
        return true if @plans.size == 3
        i += 1
      @stride -= 1
    false

  -> window(u,start)
    at = 2*(u*@n+(start+2*@n)%@n)
    a = @flags[at]; b = @flags[at+1]
    b == 0 ? [a] : [a,b]

  # Each state consists of the flags whose falsity restricts its
  # row to the calculated interval. A window containing that interval
  # rules out the opposite endpoint's flags by unit propagation.
  -> restrict(id)
    return @states[id] if @states[id] != nil
    node = @nodes[id]; excluded = []
    node[3].each -> (arc)
      prior = restrict(arc[0])
      offset = arc[1]
      offset = @stride-@gap-offset if @reflected
      window(node[0],@start+offset).each -> (flag)
        @out.row(prior,0-flag)
        excluded.push(flag)
    @states[id] = excluded
    excluded

  # A block of possible starting labels leaves an arc of length
  # 2k+4s+w. Partition it into three buckets of length at most k.
  # The remaining three vertices must occupy distinct buckets.
  -> buckets(g)
    @buckets = {}; @narrow = {}; prior = []
    @others.each -> (v)
      row = []; j = 1
      while j <= 3
        xs = interval(v,@start+j*@gap,j == 3 ? @tail : @gap)
        z = choice(xs)
        prior.each -> (prev)
          y = prev[j-1]
          xs.each -> (x) @out.clause(0-x,0-y)
          @out.clause(-z,-y)
        row.push(z); j += 1
      window(v,@start).each -> (f) @out.clause(0-g,0-f)
      window(v,@start+@stride-@gap).each -> (f) @out.clause(0-g,0-f)
      @out.row(row,0-g)
      @buckets[v] = row; prior.push(row)
      @narrow[v] = [choice(interval(v,@start+@gap,@tail)),choice(interval(v,@start+2*@gap,@tail)),row[2]]

  -> order_case(entry,g,reflected)
    @reflected = reflected; order = entry[0]
    @nodes = entry[1]; @states = []
    while @states.size < @nodes.size
      @states.push(nil)
    @states[0] = [0-g]; clause = [0-g]; j = 3; later = 0
    while j >= 1
      index = reflected ? 4-j : j
      v = order[index]; bucket = @buckets[v][j-1]; narrow = @narrow[v][j-1]
      clause.push(0-bucket)
      if j < 3
        window(v,@start+j*@gap+@tail).each -> (f) @out.clause(0-later,0-f)
        @out.clause(-bucket,-later,narrow)
      @states[index] = [0-narrow]; later = narrow
      j -= 1
    entry[2].each -> (v) restrict(entry[3][v])
    @out.row(clause)

  # Count each selected group once in absolute label order. Both
  # reflections and every rotation reuse the same lower bound.
  -> quarters(result,found)
    @q = @n/4; @s = @q-@gap
    return false if @s < 0 || @s > 12 || @n > 768
    return false unless plans(result)
    @tail = 4*@s+@stride
    return false if @tail > @gap
    @flags = i32[2*@n*@n]
    return false unless wassat_cycle_windows(@n,@gap,result["owner"],@cells,result["pairs"],result["front"],result["back"],@edges,@flags,@deadline)
    u = 0
    while u < @n
      return false if found[u] == 0
      @out.row(interval(u,0,@n)); u += 1
    @last += 1; @one = @last; @out.clause(@one)
    @plans.each -> (entry)
      counter = WassatHallDRAT.new(@out,@last,@one,@deadline)
      matrix = entry[2].map -> (v) interval(v,0,@n)
      return false unless counter.count(matrix)
      @last = counter.last
    @start = 0
    while @start < @n
      return false if clock_ms() >= @deadline
      g = choice(interval(@root,@start,@stride))
      buckets(g)
      @plans.each -> (entry)
        order_case(entry,g,false)
        order_case(entry,g,true)
      @buckets[@others[0]].each -> (x)
        @buckets[@others[1]].each -> (y) @out.clause(0-g,0-x,0-y)
        @out.clause(0-g,0-x)
      @out.clause(-g)
      @start += @stride
    @out.clause
    true
