# A bin's decision diagram bounds the weight it can take. Count job
# coverage after each bin and show that it can grow by at most this
# bound. All counters run backwards in the diagram's job order.
use mdd_packing
use adder_drat

+ WassatMddDRAT
  -> new(@out,nv,@deadline)
    @counter = WassatAdderDRAT.new(@out,nv,@deadline)
    @one = nv+1; @zero = 0-@one

  -> extend(tail,x,w,limit)
    return tail if w == 0 || x == @zero
    row = []; k = 1
    while k <= limit && k <= tail.size+w
      z = @counter.fresh
      lo = @counter.at(tail,k); hi = @counter.at(tail,k-w)
      @counter.mux(z,x,lo,hi,nil)
      # Even with x unknown, at most w can disappear across a
      # skipped layer, and a suffix hit persists in the larger row.
      @out.clause(0-z,hi); @out.clause(z,0-lo)
      row.push(z); k += 1
    @counter.ordered(row,x)
    row

  -> either(x,y)
    return x if y == @zero
    return y if x == @zero
    z = @counter.fresh
    @out.clause(z,0-x); @out.clause(z,0-y)
    @out.clause(0-z,x,y)
    z

  # Old coverage <= a and local load <= b imply new coverage <= a+b.
  # If x holds, charge this job to the new bin. Otherwise split on
  # its old coverage bit y. In each case the tail bound propagates.
  -> combine(old,load,covered,x,y,bound)
    a = 0
    while a <= @total && a < covered.size
      left = @counter.at(old,a+1)
      b = 0
      while b <= bound && a+b < covered.size
        right = @counter.at(load,b+1)
        neg = 0-covered[a+b]
        @out.row([neg,left,right,x,y])
        @out.clause(neg,left,right,x)
        @out.clause(neg,left,right)
        b += 1
      a += 1

  -> machine(i,bound)
    load = []; loads = []
    @n.times -> (j) loads.push([])
    j = @n
    while j > 0
      j -= 1
      return false if clock_ms() >= @deadline
      x = @choices[i*@n+j]; y = @hits[j]
      x = @zero if x == 0
      @hits[j] = either(x,y)
      load = extend(load,x,@weights[j],bound+1)
      loads[j] = load
      covered = extend(@scores[j+1],@hits[j],@weights[j],@total+bound+1)
      combine(@scores[j],load,covered,x,y,bound)
      @scores[j] = covered
    # Children precede parents. Under either value of the tested
    # literal the transition and child bound exclude an overflow.
    p = @offset[i]
    while p < @offset[i+1]
      u = @nodes[p]; p += 1
      j = @job[u]; v = @original[u]
      if @cap[u] < 0
        @out.clause(0-v)
      elsif @cap[u] <= bound
        excess = @counter.at(loads[j],@cap[u]+1)
        @out.clause(0-v,0-excess,@choices[i*@n+j])
        @out.clause(0-v,0-excess)
    @out.clause(0-@counter.at(load,bound+1))
    @total += bound
    @out.clause(0-@counter.at(@scores[0],@total+1))
    true

  -> prove(m,@n,nn,roots,@offset,@nodes,lo,hi,@job,term,joff,jlist,jpos,prices,@choices,@original)
    @weights = i64[@n]; @cap = i64[nn]
    rem = i64[m*(@n+1)]; need = i64[@n+1]; bounds = i64[m]
    peak = 0
    @n.times -> (j) peak = prices[j] if prices[j] > peak
    return false if peak <= 0
    # Prices only suggest a direction. Pick small integer weights
    # whose exact capacities still give a strict contradiction.
    scale = 1
    while scale <= 64
      return false if clock_ms() >= @deadline
      @n.times -> (j) @weights[j] = (prices[j]*scale+peak / 2) / peak
      wassat_mdd_build_cap(m,@n,nn,@offset,@nodes,lo,hi,@job,term,joff,jlist,jpos,@weights,@cap,rem,need)
      return false if need[0] > 512
      sum = 0; i = 0
      while i < m
        r = roots[i]; base = i*(@n+1)
        return false if @cap[r] < 0
        bounds[i] = @cap[r]+rem[base]-rem[base+@job[r]]
        sum += bounds[i]; i += 1
      break if sum < need[0]
      scale += 1
    return false if scale > 64
    @out.clause(@one)
    @scores = []; @hits = i64[@n]; @total = 0
    @n.times -> (j)
      @scores.push([]); @hits[j] = @zero
    @scores.push([])
    i = 0
    while i < m
      return false unless machine(i,bounds[i])
      i += 1
    # Every original job disjunction forces its final coverage bit.
    @n.times -> (j) @out.clause(@hits[j])
    @out.clause
    true
