# Each course needs a minimum number of time slots. It must also select
# a column. Use the original reverse sequential counters to certify the
# row minima, and propagation to justify every shared-column exclusion.
use occupancy_drat

+ WassatOccupancyDRAT
  -> input_row(i)
    row = []; j = @offs[i]
    while j < @offs[i]+@lens[i]
      row.push(@lits[j]); j += 1
    row

  # Walk back from an asserted threshold to the first input. Require
  # every carry and every implication needed to transport that threshold.
  -> course(i)
    top = @lits[@offs[i]]; flag = top
    return nil if top <= 0 || i == 0 || @lens[i-1] != 3
    r = input_row(i-1)
    return nil unless r.include?(0-top)
    k = top-r.max
    return nil if k < 2 || k > 12
    slots = []
    while i >= k && @lens[i-k] == 3
      return nil if i < 2*k-1 || slots.size >= 80
      first = flag-k+1
      return nil if first <= k
      x = @lits[@offs[i-k]+2]
      return nil if x <= 0 || slots.include?(x)
      j = 0
      while j < k
        z = first+j
        return nil unless input_row(i-k+j) == [-z,z-k,x]
        return nil if j > 0 && input_row(i-2*k+j) != [-z,z-k-1]
        j += 1
      slots.push(x)
      flag -= k; i -= 2*k-1
    return nil if i < k || flag < k || @lens[i-k] != 2
    row = input_row(i-k)
    return nil if row[0] != k-flag-1 || row[1] <= 0 || slots.include?(row[1])
    j = 0
    while j < k-1
      return nil unless input_row(i-1-j) == [j-flag]
      j += 1
    slots.push(row[1])
    [k,slots.reverse,flag-k+1]

  -> courses
    @courses = []; owner = i64[@nv+1]; i = 0
    while i < @nc
      if @lens[i] == 1
        c = course(i)
        if c != nil
          return false if @courses.size >= 2048
          @courses.push(c)
          c[1].each -> (x)
            return false if owner[x] != 0
            owner[x] = @courses.size
      i += 1
    return false if @courses.size < 2
    # Use negative co-occurrences only to propose which choice clauses
    # belong to each course. The proof only depends on the positive row
    # and the checked exclusions, even for a different column order.
    linked = i64[@nv+1]; i = 0
    while i < @nc
      if @lens[i] == 2 || @lens[i] == 3
        a = 0-@lits[@offs[i]]; b = 0-@lits[@offs[i]+1]
        if a > 0 && b > 0
          linked[a] = owner[b] if owner[b] > 0
          linked[b] = owner[a] if owner[a] > 0
      i += 1
    @choices = {}; i = 0
    while i < @nc
      if @lens[i] == 2
        a = @lits[@offs[i]]; b = @lits[@offs[i]+1]
        if a > 0 && b > 0 && a != b && linked[a] > 0 && linked[a] == linked[b]
          @choices[linked[a]-1] = [a,b]
      i += 1
    @choices.size > 1

  -> exclusive(a,b)
    j = 0
    while j < @courses[a][1].size
      col = 0
      while col < 2
        xs = [@choices[a][col],@courses[a][1][j],@choices[b][col],@courses[b][1][j]]
        return false unless @solver.propagation_snapshot(xs,nil,@stats) == -1
        col += 1
      j += 1
    true

  -> pack(group)
    start
    group.each -> (g)
      return false if clock_ms() >= @deadline
      c = @courses[g]; need = c[0]; bits = []
      c[1].each -> (x)
        @choices[g].each -> (q) bits.push(both(x,q))
      added = count(bits,need)
      @choices[g].each -> (q)
        idx = 0
        c[1].each -> (x)
          j = 1
          while j <= need
            flag = c[2]+idx*need+j-1
            row = [-q,-flag,at(added[2*idx+2],j)]
            @out.row(row,x); @out.row(row)
            j += 1
          idx += 1
        @out.clause(-q,at(added[bits.size],need))
      @out.clause(at(added[bits.size],need))
      return true if merge(bits,added,need)
    false

  -> timetable
    return false if @nv < 2 || @nc > 4000000 || @nv > 500000
    return false unless courses
    @stats = i64[4]
    @solver = Wassat.from_flat(@nv,wassat_raw_artifact(@formula,@nv),0)
    begin
      groups = []; demand = []; g = 0
      while g < @courses.size
        return false if clock_ms() >= @deadline
        if @choices.has_key?(g)
          n = @courses[g][1].size; i = 0
          while i < groups.size
            if @courses[groups[i][0]][1].size == n
              compatible = groups[i].all? -> (prior) exclusive(g,prior)
              break if compatible
            i += 1
          if i == groups.size
            groups.push([]); demand.push(0)
          groups[i].push(g); demand[i] += @courses[g][0]
          return pack(groups[i]) if demand[i] > 2*n
        g += 1
      false
    ensure
      @solver.release_arenas
