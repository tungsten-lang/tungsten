# Count distinct occupied columns of a Boolean matrix. Each row has a
# proved minimum number of entries, and each column has capacity one.
# Row i's running union can be counted in the original column order.
use projected_drat

+ WassatOccupancyDRAT
  -> new(@formula,@out,@deadline)
    @nv = @formula["nvars"]; @last = @nv
    @nc = @formula["flat_ncl"]; @lens = @formula["flat_lens"]
    @lits = @formula["flat_lits"]; @offs = @formula["flat_offs"]
    @rows = []; @demand = 0

  -> start
    @last += 1; @one = @last
    @out.clause(@one)

  -> both(a,b)
    @last += 1; z = @last
    @out.clause(-z,a); @out.clause(-z,b); @out.clause(z,-a,-b)
    z

  -> at(row,j)
    return @one if j <= 0
    j <= row.size ? row[j-1] : 0-@one

  # Entry (i,j) means at least j ones among the first i bits.
  -> count(bits,cap)
    table = [[]]
    bits.each -> (x)
      table.push(increment(table[table.size-1],x,cap))
    table

  -> increment(prev,x,cap)
    row = []; j = 1
    while j <= prev.size+1 && j <= cap
      a = at(prev,j); b = at(prev,j-1)
      @last += 1; z = @last
      @out.clause(z,-a); @out.clause(z,-b,-x)
      @out.clause(-z,a,b); @out.clause(-z,a,x)
      row.push(z); j += 1
    row

  # The caller proved every pair of exclusions and the lower bound
  # on this row. For a prefix, old >= a and added >= b imply union
  # >= a+b. Split on which row supplies the last column, if either.
  -> join_rows(bits,added,need,upper)
    if @rows.empty?
      @occupied = bits; @total = added
    else
      combined = []; i = 0
      bits.each -> (x)
        @rows.each -> (r) @out.clause(-x,0-r[i])
        y = @occupied[i]
        @out.clause(-x,-y)
        combined.push(0-both(-x,-y))
        i += 1
      total = count(combined,@demand+need)
      i = 1
      while i <= bits.size
        a = 0
        while a <= @total[i].size
          b = 0
          while b <= added[i].size
            if a+b > 0
              row = [0-at(@total[i],a),0-at(added[i],b),at(total[i],a+b)]
              @out.row(row,0-@occupied[i-1])
              @out.row(row,0-bits[i-1])
              @out.row(row)
            if upper && a > 0 && b > 0 && a+b-1 <= i
              row = [at(@total[i],a),at(added[i],b),0-at(total[i],a+b-1)]
              @out.row(row,0-@occupied[i-1])
              @out.row(row,0-bits[i-1])
              @out.row(row)
            b += 1
          a += 1
        i += 1
      @total = total; @occupied = combined
    @demand += need
    @rows.push(bits)

  -> merge(bits,added,need)
    join_rows(bits,added,need,false)
    @out.clause(at(@total[bits.size],@demand))
    if @demand > bits.size
      @out.clause
      return true
    false

  # In k+2 cells of k colors at least two pairs match. Derive this
  # small local bound by branching on one choice in each cell.
  -> color(cells,depth,row)
    if depth < cells.size
      cells[depth].each -> (x) color(cells,depth+1,row+[0-x])
    @out.row(row)

  # Search for a rectangular subgrid. The layout is a proposal. Each
  # pair of parallel lines must supply all the actual forbidden corners.
  -> rectangle
    return false if @nc < 2 || @nc > 500000 || @nv < 4
    shape = wassat_rectangle_shape(@nv,@nc)
    side = shape/2048
    return dense_grid(shape) if side >= 19 && side <= 21 && shape%16 == 4 && (shape/16)%128 == side
    k = @lens[0]
    return false if k < 2 || k > 4
    lines = k*(k+2)*(k+1)/4 + 1
    cells = []; banned = {}
    wassat_formula_clauses(@formula).each -> (r)
      if r.size == k && r.all? -> (x) x > 0
        cells.push(r)
      elsif r.size == 4 && r.all? -> (x) x < 0
        banned[r.sort.join(",")] = true
    span = lines
    while span <= cells.size/(k+2)
      if cells.size%span == 0 && grid(cells,k,lines,span,banned)
        return true
      span += 1
    false

  -> grid(cells,k,lines,span,banned)
    pairs = []; i = 0
    while i < lines
      return false if clock_ms() >= @deadline
      line = []; j = 0
      while j < k+2
        line.push(cells[i+j*span]); j += 1
      row = []; j = 0
      while j < k+2
        h = 0
        while h < j
          t = 0
          while t < k
            a = 0-line[j][t]; b = 0-line[h][t]
            pairs.each -> (prior)
              p = prior[1][row.size]
              return false unless banned[[a,b,p[0],p[1]].sort.join(",")]
            row.push([a,b]); t += 1
          h += 1
        j += 1
      pairs.push([line,row]); i += 1
    start
    pairs.each -> (entry)
      return false if clock_ms() >= @deadline
      bits = entry[1].map -> (p) both(0-p[0],0-p[1])
      added = count(bits,2)
      color(entry[0],0,[at(added[bits.size],2)])
      return true if merge(bits,added,2)
    false
