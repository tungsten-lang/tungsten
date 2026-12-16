# Forget the names of interchangeable bins. A projected variable
# means that two items chose the same bin. Propagation on a concrete
# choice proves which pairs conflict and which must coalesce.
use projection
use occupancy_drat

+ WassatOccupancyDRAT
  -> premise(row)
    @out.row(row); @clauses.push(row)

  -> joint(x,y)
    @last += 1; z = @last
    premise([0-z,x]); premise([0-z,y]); premise([z,0-x,0-y])
    z

  # Select the first true membership of each item. The original
  # formula need not require its other memberships to be false.
  -> memberships
    @items = []; @pairs = []; @same = i32[@n*@n]; @slots = {}
    @clauses.push([@one]); i = 0
    while i < @n
      prev = @one; xs = []
      @clauses[i].each -> (x)
        xs.push(joint(prev,x)); prev = joint(prev,0-x)
      premise(xs)
      j = 0
      while j < i
        terms = []; k = 0
        while k < @bins
          z = joint(xs[k],@items[j][k])
          @slots[(1+i+k*@n)*(@nv+1)+1+j+k*@n] = z
          terms.push(z); k += 1
        @last += 1; eq = @last
        terms.each -> (t) premise([eq,0-t])
        premise([0-eq]+terms)
        @pairs.push([i,j,eq,terms])
        @same[i*@n+j] = eq; @same[j*@n+i] = eq
        j += 1
      @items.push(xs); i += 1
    # A two-item antecedent can now fire backwards too. In particular
    # exclusive features can eliminate every other bin of another pair.
    i = @n
    while i < @nc
      c = @clauses[i]; i += 1
      next unless c.size == 3
      a = c[0]; b = c[1]; z = c[2]
      if a > 0
        z = a; a = c[2]
      elsif b > 0
        z = b; b = c[2]
      next if a >= 0 || b >= 0 || z <= 0
      if a > b
        tmp = a; a = b; b = tmp
      t = @slots[(0-a)*(@nv+1)-b]
      premise([0-t,z]) if t != nil

  -> collisions
    solver = Wassat.new(@last,@clauses,0,0)
    stats = i64[4]
    begin
      i = 0
      while i < @pairs.size
        return false if clock_ms() >= @deadline
        p = @pairs[i]; samples = []
        p[3].each -> (t)
          values = i8[@last+1]
          status = solver.propagation_snapshot([t],values,stats)
          return false if status == 0
          samples.push(status < 0 ? nil : values)
        j = 0
        while j < i
          q = @pairs[j]; j += 1
          impossible = true; linked = true; k = 0
          while k < @bins && linked
            values = samples[k]
            if values != nil && values[q[2]] >= 0
              impossible = false; h = 0
              while h < @bins
                if k != h && values[q[3][h]] >= 0
                  linked = false
                  break
                h += 1
            k += 1
          next unless linked
          row = [0-p[2],0-q[2]]
          unless impossible
            # When two pairs overlap, link their unshared endpoints.
            item = p[0] == q[0] || p[0] == q[1] ? p[1] : p[0]
            other = q[0] == p[0] || q[0] == p[1] ? q[1] : q[0]
            link = @same[item*@n+other]
            return false if link == 0
            row.push(link)
          p[3].each -> (t) @out.row(row,0-t)
          @projection.add(row)
        i += 1
    ensure
      solver.release_arenas
    true

  # The leader is the first item in each equivalence class. Extend
  # the occupied-bin count by one if a leader chooses bin k. Split
  # the prefix recurrence on the old occupancy of the last position.
  -> advance_bins(leader,xs,old,before,after)
    i = 1
    while i <= @bins
      h = 1
      while h <= i
        row = [0-at(before[i],h),at(after[i],h)]
        @out.row(row,0-old[i-1]); @out.row(row)
        h += 1
      i += 1
    k = 0
    while k < @bins
      x = xs[k]
      @out.clause(-leader,-x,0-old[k])
      i = k+1
      while i <= @bins
        h = 0
        while h <= i
          row = [0-leader,0-x,0-at(before[i],h),at(after[i],h+1)]
          @out.row(row,0-old[i-1]); @out.row(row)
          h += 1
        i += 1
      k += 1
    h = 0
    while h <= @bins
      @out.clause(0-leader,0-at(before[@bins],h),at(after[@bins],h+1))
      h += 1

  -> leaders
    first = []; occupied = []; i = 0
    while i < @n
      ids = []; j = 0
      while j < i
        ids.push(@same[i*@n+j]); j += 1
      @last += 1; z = @last
      @projection.add([z]+ids)
      ids.each -> (x) @projection.add([0-z,0-x])
      first.push(z); i += 1
    totals = count(first,@bins+1)
    @projection.add([@one])
    i = 1
    while i <= @n
      row = totals[i]; prev = totals[i-1]; x = first[i-1]; j = 1
      while j <= row.size
        y = at(row,j); a = at(prev,j); b = at(prev,j-1)
        @projection.add([y,0-a]); @projection.add([y,0-b,0-x])
        @projection.add([0-y,a,b]); @projection.add([0-y,a,x])
        j += 1
      i += 1
    while occupied.size < @bins
      occupied.push(0-@one)
    before = count(occupied,@bins)
    i = 0
    while i < @n
      xs = @items[i]; cur = []; k = 0
      while k < @bins
        cur.push(0-both(0-xs[k],0-occupied[k])); k += 1
      after = count(cur,@bins)
      advance_bins(first[i],xs,occupied,before,after)
      h = 1
      while h <= totals[i+1].size
        row = [0-at(totals[i+1],h),at(after[@bins],h)]
        @out.row(row,0-first[i]); @out.row(row)
        h += 1
      before = after; occupied = cur
      i += 1
    @projection.add([0-at(totals[@n],@bins+1)])

  -> bins
    return false if @nv > 20000 || @nc < 3 || @nc > 200000 || @lens[0] < 2 || @lens[0] > 16
    @clauses = wassat_formula_clauses(@formula)
    @bins = @lens[0]; @n = @clauses[0][1]-1
    return false if @n <= @bins || @n > 25 || @nc < @n || @bins*@n > @nv
    i = 0
    while i < @n
      return false if @clauses[i].size != @bins
      k = 0
      while k < @bins
        return false if @clauses[i][k] != 1+i+@n*k
        k += 1
      i += 1
    start
    memberships
    @projection = WassatProjection.new(@out,@last+@n*(@bins+2))
    return false unless collisions
    leaders
    @projection.solve(@deadline,2000000)
