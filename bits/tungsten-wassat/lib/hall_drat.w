# Count the labels occupied by disjoint groups of mandatory rows.
# Combining equally sized groups keeps the number of prefix thresholds
# and the number of additions cubic in the number of rows.
use projected_drat

+ WassatHallDRAT
  ro :last

  -> new(@out,@last,@one,@deadline,@guard = nil)
    @zero = 0-@one
    @expose = false

  # Only row lower bounds depend on the decisions. The definitions
  # and the implications between prefix counters are unconditional.
  -> require_bit(x)
    if @guard == nil
      @out.clause(x)
    else
      @out.row(@guard,x)

  -> either(x,y)
    return x if y == @zero
    return y if x == @zero
    @last += 1; z = @last
    @out.clause(z,-x); @out.clause(z,-y); @out.clause(-z,x,y)
    z

  -> at(row,k)
    return @one if k == 0
    k <= row.size ? row[k-1] : @zero

  # A prefix with i positions cannot have i+1 occupants. No output
  # counter is needed at the root, where this alone is the goal.
  -> step(a,b,old,x,y,need,i,occupied)
    # A column absent from both children changes no prefix count.
    return old if x == @zero && y == @zero
    row = []; k = 1
    if need <= @span
      while k <= need && k <= i
        prev = at(old,k); prior = at(old,k-1)
        @last += 1; z = @last
        @out.clause(z,-prev); @out.clause(z,-prior,-x); @out.clause(z,-prior,-y)
        @out.clause(-z,prev,prior)
        @out.row([0-z,prev,x,y])
        # If this position must supply a hit, also propagate that
        # fact to the disjunction over all selected rows.
        @out.clause(0-z,prev,occupied) if @expose && need == @matrix.size
        row.push(z); k += 1
    low = need-(@span-i)
    low = 1 if low < 1
    p = 0
    while p <= a.size
      q = low > p ? low-p : 0
      while q <= b.size && p+q <= i+1
        # The last column contributes to at most one child. On
        # either choice the previous prefix supplies the remainder.
        l = 0-at(a,p); r = 0-at(b,q); z = at(row,p+q)
        @out.row([l,r,z],0-x) if p > 0
        @out.row([l,r,z],0-y) if q > 0
        @out.clause(l,r,z)
        q += 1
      p += 1
    row

  -> merge(start,stop)
    if stop == start+1
      xs = @matrix[start]; counts = [[]]; prev = @zero
      xs.each -> (x)
        prev = either(prev,x)
        counts.push([prev])
      require_bit(prev)
      return [xs,counts]
    middle = (start+stop)/2
    a = merge(start,middle); b = merge(middle,stop)
    return nil if a == nil || b == nil || clock_ms() >= @deadline
    bits = []; counts = [[]]; i = 0
    while i < @span
      x = a[0][i]; y = b[0][i]
      if x != @zero && y != @zero
        j = middle
        while j < stop
          hit = @matrix[j][i]
          @out.clause(0-hit,0-x) if hit != @zero
          j += 1
        @out.clause(-x,-y)
      occupied = either(x,y)
      bits.push(occupied)
      counts.push(step(a[1][i+1],b[1][i+1],counts[i],x,y,stop-start,i+1,occupied))
      i += 1
    require_bit(at(counts[@span],stop-start))
    [bits,counts]

  -> occupancy(matrix)
    @expose = true
    @matrix = matrix; @span = matrix[0].size
    result = merge(0,matrix.size)
    result == nil ? nil : result[0]

  -> count(matrix)
    @matrix = matrix; @span = matrix[0].size
    merge(0,matrix.size) != nil

  # With as many rows as slots the last threshold implies that each
  # slot is occupied. Backward propagation through the diagonal of
  # the prefix counter establishes every one of these implications.
  -> saturate(matrix)
    @matrix = matrix; @span = matrix.size
    result = merge(0,@span)
    return false if result == nil
    result[0].each -> (x) require_bit(x)
    true

  -> prove(matrix)
    return false if matrix.size < 2 || matrix.size > 257 || matrix[0].size+1 != matrix.size
    return false unless count(matrix)
    @out.clause
    true
