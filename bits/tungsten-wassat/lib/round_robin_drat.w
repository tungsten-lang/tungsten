# Count the same break flags in two orders. Visit each team's half-season
# together to prove a lower bound. At each step update the path from that
# flag to the root of the actual Horn counter in the input.
use round_robin_breaks
use prefix_drat

+ WassatBreakDRAT
  -> new(@formula,@out,@deadline)
    @nv = @formula["nvars"]
    @last = @nv

  # No breaks forces the entire home/away sequence from its first bit.
  # Two teams with identical sequences cannot play each other. Splitting
  # on one starting bit therefore rules out any three unbroken teams.
  -> half(h)
    flags = []; sides = []
    @n.times -> (i)
      first = @first+i*(@dates-1)+h*(@n-1)
      sides.push(@games+1+i*@dates+h*(@n-1))
      @last += 1; hit = @last
      xs = []
      (@n-2).times -> (j)
        xs.push(first+j)
        @out.clause(hit,0-first-j)
      @out.row(xs,0-hit)
      flags.push(hit)
      i.times -> (j)
        @out.clause(hit,flags[j],sides[i],sides[j])
        @out.clause(hit,flags[j],0-sides[i],0-sides[j])
        j.times -> (k)
          @out.clause(hit,flags[j],flags[k],sides[i])
          @out.clause(hit,flags[j],flags[k])
    flags

  -> join(node,a,b)
    @left[node] = a; @right[node] = b
    @parent[a] = node; @parent[b] = node

  # Represent a three-way merge by a binary merge and a private child.
  -> tree(joins)
    slots = 4*@count
    @left = i64[slots]; @right = i64[slots]; @parent = i64[slots]
    @counts = []
    slots.times -> (i) @counts.push([])
    node = @count
    joins.each -> (parts)
      node += 1
      a = parts[0]; b = parts[1]; c = parts[2]
      if c != 0
        join(node+2*@count,b,c)
        b = node+2*@count
      join(node,a,b)
    @root = node

  -> insert(x)
    leaf = x-@first+1
    @counts[leaf] = [x]
    node = @parent[leaf]
    while node != 0
      a = @counts[@left[node]]; b = @counts[@right[node]]
      @counts[node] = @counter.combine(@counts[node],a,b,x,@need,a.size,b.size)
      node = @parent[node]

  # Falsifying the next threshold while the previous one holds forces
  # every intervening flag false. Thus each hit advances the count.
  # Given any two misses, all other teams must hit. Discharge the misses
  # by propagation, then carry the lower bound into the next half.
  -> lower_bound(h,hits)
    goal = (h+1)*(@n-2)
    @n.times -> (i)
      return false if clock_ms() >= @deadline
      old = @counts[@root]
      first = @first+i*(@dates-1)+h*(@n-1)
      (@n-2).times -> (j) insert(first+j)
      row = @counts[@root]
      t = h*(@n-2)
      while t < goal && t <= old.size
        x = @counter.threshold(old,t)
        @out.clause(0-x,0-hits[i],row[t])
        t += 1
    z = @counts[@root][goal-1]
    @n.times -> (i)
      i.times -> (j) @out.clause(z,hits[i],hits[j])
    hits.each -> (hit) @out.clause(z,hit)
    @out.clause(z)
    true

  # Prove a wire for every distribution of t true leaves among the
  # children. The input Horn clauses propagate from earlier wire lemmas.
  # The prefix inequalities then eliminate the splits, right child first.
  -> bind(node,t,wire)
    a = @counts[@left[node]]; b = @counts[@right[node]]
    triple = @right[node] > 2*@count
    if triple
      l = @counts[@left[@right[node]]]; r = @counts[@right[@right[node]]]
    i = (t-b.size).max(0)
    while i <= t && i <= a.size
      x = @counter.threshold(a,i)
      if triple
        j = (t-i-r.size).max(0)
        while i+j <= t && j <= l.size
          y = @counter.threshold(l,j); z = @counter.threshold(r,t-i-j)
          @out.clause(wire,0-x,0-y,0-z)
          j += 1
      @out.clause(wire,0-x,0-@counter.threshold(b,t-i))
      i += 1
    @out.clause(wire,0-@counts[node][t-1])

  -> connect(witness)
    stride = witness["stride"]; table = witness["table"]; wire = witness["wire"]
    dest = i64[stride]
    v = @first+@count
    while v <= @nv
      dest[wire[v]] = v if wire[v] != 0
      v += 1
    node = @count+1
    while node <= @root
      return false if clock_ms() >= @deadline
      j = @count+1
      while j < stride
        t = table[node*stride+j]
        bind(node,t,dest[j]) if t > 0 && t <= @counts[node].size
        j += 1
      node += 1
    @out.clause
    true

  -> prove(n,witness)
    @n = n; @dates = 2*(n-1); @games = n*(n-1)*@dates
    @first = @games+n*@dates+1; @count = n*(@dates-1); @need = 2*(n-2)
    tree(witness["joins"])
    a = half(0); b = half(1)
    @out.clause(@last+1)
    @counter = WassatPrefixDRAT.new(@out,@last+1)
    lower_bound(0,a) && lower_bound(1,b) && connect(witness)
