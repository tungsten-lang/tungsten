# Each exclusive group has one slot per possible occurrence of its
# chosen variable. When demand fills every slot, a true variable must
# be credited on *every* row containing it, even where two groups meet.
use path_cover
use threshold_cover
use hall_drat

+ WassatOverlapDRAT
  -> new(@formula,@out,@deadline)
    @nv = @formula["nvars"]
    @one = @nv+1; @last = @one

  # Credit the first true entry. The original row implies a disjunction
  # of these fresh literals by propagation from left to right.
  -> credit(x,prior)
    return x if prior.size == 0
    @last += 1; h = @last
    @out.clause(-h,x)
    back = [h,0-x]
    prior.each -> (y)
      @out.clause(-h,-y)
      back.push(y)
    @out.row(back)
    h

  -> prove
    witness = {}
    result = wassat_cover_bound_unsat(@formula,witness)
    return false unless result["status"] == -1
    stats = result["work"]; group = witness["members"]
    span = stats[2]+(stats[3]-1)*stats[5]
    return false if span > 256 || span > stats[1]
    full = span == stats[1]
    rows = []; degree = i64[@nv+1]; width = i64[stats[3]+1]
    wassat_formula_clauses(@formula).each -> (clause)
      if clause.size >= 2
        positive = true
        clause.each -> (x) positive = false if x < 0
        if positive
          row = []
          clause.each -> (x)
            unless row.include?(x)
              row.push(x)
              degree[x] += 1
              g = group[x]
              width[g] = degree[x] if degree[x] > width[g]
          rows.push(row)
          break if rows.size > span
    offset = i64[stats[3]+2]
    g = 1
    while g <= stats[3]
      offset[g+1] = offset[g]+width[g]
      g += 1
    return false if offset[g] > span || rows.size < span

    return false unless occupy(rows,group,offset,span,full)
    if full
      # Positive overlap means every pair from distinct groups now
      # conflicts. No single variable covers every row.
      x = 1
      while x <= @nv
        @out.clause(-x) if group[x] > 0
        x += 1
      @out.clause
    true

  # Every path value must occur. Forbidding one value propagates
  # through all predecessor and successor supports until a cell is
  # empty. Credit each value to its first cell. Saturation prevents
  # repetitions, after which unit propagation performs the filtering.
  -> path
    n = 0; nc = @formula["flat_ncl"]; lens = @formula["flat_lens"]
    return false if nc > WASSAT_PATH_COVER_MAX_CLAUSES
    nc.times -> (i) n = lens[i] if lens[i] > n
    return false unless wassat_path_cover_refute(@formula["flat_lits"],@formula["flat_offs"],
      lens,@nv,nc,n,WASSAT_PATH_COVER_WORK,i64[2],i64[12]) == -1
    rows = []; group = i64[@nv+1]; offset = i64[n+1]
    n.times -> (value)
      row = []
      n.times -> (c)
        x = c*n+value+1
        row.push(x); group[x] = c; offset[c] = c
      @out.row(row)
      rows.push(row)
    # One slot per cell, shared by every value proposed for that cell.
    return false unless occupy(rows,group,offset,n,true)
    @out.clause
    true

  -> occupy(rows,group,offset,span,full)
    @out.clause(@one)
    matrix = []; columns = []; used = i64[@nv+1]
    span.times -> (i) columns.push([])
    rows.each -> (row)
      prior = []; slots = []
      span.times -> (i) slots.push(0-@one)
      row.each -> (x)
        k = offset[group[x]]+used[x]; used[x] += 1
        return false if slots[k] != 0-@one
        h = full ? credit(x,prior) : x
        slots[k] = h
        columns[k].push([x,h])
        prior.push(x)
      matrix.push(slots)
    hall = WassatHallDRAT.new(@out,@last,@one,@deadline)
    return hall.prove(matrix) unless full
    return false unless hall.saturate(matrix)

    # Every other occupant of this slot excludes x. With no vacant
    # slots, x implies its credit. Two true literals in a row would
    # both have to be first, so each row admits only one choice.
    columns.each -> (column)
      column.each -> (entry)
        x = entry[0]; h = entry[1]
        if x != h
          column.each -> (other)
            @out.clause(-x,0-other[1]) if other[0] != x
          @out.clause(-x,h)
    rows.each -> (row)
      i = 0
      while i < row.size
        j = 0
        while j < i
          @out.clause(0-row[i],0-row[j])
          j += 1
        i += 1
    true
