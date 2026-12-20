# Turn a weighted quota bound into a proof over the original Sinz
# counters. All participating rows must follow the selector order.
use quota_cover
use adder_drat

+ WassatQuotaDRAT
  -> new(@out,nv,@deadline)
    @one = nv+1; @zero = 0-@one
    @counter = WassatAdderDRAT.new(@out,nv,@deadline)

  -> member(i,r)
    (@masks[i-1] & (1 << r)) != 0

  # Rounding can greatly shorten unary counters. Accept a reduction
  # only after recomputing both sides of the strict inequality.
  -> scale_weights(weights)
    d = 1; r = 0
    while r < @nr
      d = weights[r] if weights[r] > d
      r += 1
    @weights = i64[@nr]
    d = 1024 if d > 1024
    while d > 0
      return false if clock_ms() >= @deadline
      r = 0; demand = 0
      while r < @nr
        @weights[r] = (weights[r]+d / 2) / d
        demand += @weights[r]*@need[r]
        r += 1
      if demand > 0 && demand <= 512
        scores = []; i = 1
        while i <= @n
          score = 0; r = 0
          while r < @nr
            score += @weights[r] if member(i,r)
            r += 1
          scores.push(score); i += 1
        @price = scores.sort[@n-@k]
        cap = @price*@k
        scores.each -> (score) cap += score-@price if score > @price
        return true if cap < demand
      d -= 1
    false

  -> matches(g,r)
    i = 1
    while i <= @n
      lit = @inputs[g*WASSAT_QUOTA_INPUTS+i-1]
      if r < 0
        return false if lit != i
      else
        return false if lit >= 0-@n || @aliases[0-lit] != (member(i,r) ? i : 0)
      i += 1
    true

  -> find_row(r,bound)
    g = 0
    while g < @ng
      return g if @sizes[g] == @n && @bounds[g] == bound && matches(g,r)
      g += 1
    -1

  # Existing one-way Sinz signal for at least j of the first i.
  # At the last position we only use the overflow prohibition.
  -> flag(g,i,j)
    return @one if j <= 0
    return @zero if j > @bounds[g]
    @roots[g]+(i-1)*@bounds[g]+j-1

  -> extend(prev,x,inc,limit)
    return prev if inc == 0
    row = []; j = 1
    while j <= limit && j <= prev.size+inc
      z = @counter.fresh
      @counter.mux(z,x,@counter.at(prev,j),@counter.at(prev,j-inc),nil)
      row.push(z)
      j += 1
    @counter.ordered(row,x)
    row

  # Each selector either contributes a hit or charges the original
  # negative counter. Split on the selector to advance the invariant.
  -> hits(g,r,i,prev)
    active = member(i,r)
    @out.clause(@inputs[g*WASSAT_QUOTA_INPUTS+i-1]) unless active
    row = extend(prev,i,active ? 1 : 0,@need[r])
    j = 1
    while j <= @need[r] && j <= i
      x = @counter.at(row,j); y = flag(g,i,i-j+1)
      @out.clause(x,y,i)
      @out.clause(x,y)
      j += 1
    row

  # For every prefix, if the old score reaches a and the new row
  # supplies b hits, the combined score reaches a + w*b. Saturation
  # at the respective demands only weakens the lower bound.
  -> accumulate(old,q,score,w,i)
    a = 0
    while a <= old.size
      x = 0-@counter.at(old,a)
      b = a == 0 ? 1 : 0
      while b <= q.size
        y = 0-@counter.at(q,b); z = @counter.at(score,a+w*b)
        @out.clause(x,y,z,i)
        @out.clause(x,y,z)
        b += 1
      a += 1

  -> add_quota(r,g)
    w = @weights[r]
    @demand += w*@need[r]
    q = []; score = []; i = 1
    while i <= @n
      return false if clock_ms() >= @deadline
      q = hits(g,r,i,q)
      @scores[i] += w if member(i,r)
      if @scores[i] > 0
        score = extend(score,i,@scores[i],@demand)
        accumulate(@prefix[i],q,score,w,i)
      @prefix[i] = score
      i += 1
    @out.clause(@counter.at(score,@demand))
    true

  # Charge every selected item the kth largest score, and count
  # the excess of every higher-scoring item even if unselected.
  -> upper(g)
    excess = 0; i = 1
    while i <= @n
      return false if clock_ms() >= @deadline
      excess += @scores[i]-@price if @scores[i] > @price
      j = i == @n ? @k : 0
      while j <= @k
        x = 0-@counter.at(@prefix[i],@price*j+excess+1)
        y = flag(g,i,j+1)
        @out.clause(x,y,i)
        @out.clause(x,y)
        j += 1
      i += 1
    @out.clause
    true

  -> prove(@aliases,@roots,@bounds,@sizes,@inputs,@masks,@need,m,weights)
    @n = m[0]; @ng = m[2]; @nr = m[3]; @k = m[4]
    global_row = find_row(-1,@k)
    return false if global_row < 0 || !scale_weights(weights)
    @out.clause(@one)
    @scores = i64[@n+1]; @prefix = []; @demand = 0
    i = 0
    while i <= @n
      @prefix.push([]); i += 1
    r = 0
    while r < @nr
      if @weights[r] > 0
        g = find_row(r,@n-@need[r])
        return false if g < 0 || !add_quota(r,g)
      r += 1
    upper(global_row)
