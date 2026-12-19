# Turn the checked course minima and day-off constraints into a
# rectangular Hall witness. Each required lesson consumes a distinct
# (teacher, period) column. A day off consumes its columns as well.
use occupancy_drat
use hall_drat

+ WassatOccupancyDRAT
  # At least k of the prefix must hold if all suffix literals in the
  # guard are false. The two branches either keep or omit the last
  # slot. At k=1, denying the first counter bit propagates the remaining
  # omissions, exactly the conflicts checked by wassat_teacher_check.
  -> prefix_minimum(slots,table,i,k,guard)
    if k > 1 && i > 0
      prefix_minimum(slots,table,i-1,k,guard+[slots[i-1]])
      prefix_minimum(slots,table,i-1,k-1,guard)
    @out.row(guard,at(table[i],k))

  -> lessons(slots,need,teachers,base,k,matrix)
    n = slots.size
    table = count(slots,need)
    prefix_minimum(slots,table,n,need,[])
    # A row chooses the first period where threshold j becomes true.
    # Successive thresholds cannot rise in the same period.
    j = 1
    while j <= need
      hits = []; i = 1
      while i <= n
        z = at(table[i],j); prev = at(table[i-1],j)
        @out.clause(-z,at(table[i-1],j-1))
        @out.clause(-z,at(table[i],j-1))
        hit = both(z,0-prev)
        @out.clause(-hit,slots[i-1])
        hits.push(hit)
        @out.row(hits,0-z)
        i += 1
      line = []; t = 0
      while t < k
        a = teachers[base+t]
        hits.each -> (x) line.push(both(a,x))
        @out.row(line,0-a)
        t += 1
      @out.row(line)
      matrix.push(line)
      j += 1

  -> teacher_rows(slots,teachers,hours,flags,day,shape)
    start
    rows = shape[0]; k = shape[1]; n = shape[2]; nd = shape[3]
    matrix = []; i = 0
    while i < rows && matrix.size <= k*n
      return false if clock_ms() >= @deadline
      xs = []; p = 0
      while p < n
        xs.push(slots[i*n+p]); p += 1
      lessons(xs,hours[i],teachers,i*k,k,matrix)
      i += 1
    if nd > 0
      # Even the shortest day has at least n-(nd-1)*max_width slots.
      # For each such index the teacher must leave that slot vacant
      # on some day. The same day flag may witness several vacancies.
      t = 0
      while t < k
        rank = 0
        while rank < n-(nd-1)*shape[4] && matrix.size <= k*n
          line = []; seen = i32[nd]; p = 0
          while p < k*n
            x = 0-@one
            if p / n == t
              d = day[p % n]
              x = 0-flags[t*nd+d] if seen[d] == rank
              seen[d] += 1
            line.push(x); p += 1
          @out.row(line)
          matrix.push(line); rank += 1
        t += 1
    return false if matrix.size <= k*n
    while matrix.size > k*n+1
      matrix.pop
    # A conflict can require both teacher choices. Materialize the
    # pair exclusions so one hit alone propagates through the ORs of
    # the balanced counter, including when several teachers are possible.
    if k > 1
      i = 1
      while i < matrix.size
        j = 0
        while j < i
          p = 0
          while p < n*k
            x = matrix[i][p]; y = matrix[j][p]
            @out.clause(0-x,0-y) if x != -@one && y != -@one
            p += 1
          j += 1
        i += 1
    WassatHallDRAT.new(@out,@last,@one,@deadline).prove(matrix)
