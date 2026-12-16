# A cyclic code changes exactly one bit per step. If the columns are
# rotations of one another, their flip counts agree. Prove agreement at
# the first integer threshold above the average and refute both sides.
use occupancy_drat

+ WassatOccupancyDRAT
  -> rotation_layout(clauses)
    @width = 0; @bits = 0; ids = {}; excluded = {}
    clauses.each -> (c)
      @width = c.size if c.size > @width
      if c.size == 2 && c[0] < 0 && c[1] < 0
        excluded[c[0]*(@nv+1)+c[1]] = true
        excluded[c[1]*(@nv+1)+c[0]] = true
      elsif c.size >= 3 && c.all? -> (x) x > 0
        ids[c.join(",")] = true
    return false if @width < 4 || @width > 96
    @matrix = []
    clauses.each -> (c)
      next if c.size < 3 || c.size >= @width || c.size > 16
      next if c.any? -> (x) x < 0
      next unless excluded[(0-c[0])*(@nv+1)-c[1]]
      @bits = c.size if @bits == 0
      return false if c.size != @bits
      j = 0
      while j < c.size
        h = 0
        while h < j
          return false unless excluded[(0-c[j])*(@nv+1)-c[h]]
          h += 1
        j += 1
      @matrix.push(c)
      break if @matrix.size == @width
    return false if @matrix.size != @width || @width%@bits == 0 || 2*@bits*@width > @nv
    j = 1
    while j < @bits
      row = []; i = 0
      while i < @width
        row.push(selector(j,i)); i += 1
      return false unless ids[row.join(",")]
      j += 1
    @need = @width/@bits+1
    true

  -> selector(j,shift)
    (@bits+j)*@width+shift+1

  -> equal_if(q,a,b,x)
    @out.row([0-q,a,0-b,x])
    @out.clause(0-q,a,0-b)
    @out.row([0-q,0-a,b,x])
    @out.clause(0-q,0-a,b)

  # Moving the last bit to the front adds that bit to every proper
  # prefix of the old order. Carry both conditional equalities forward.
  -> rotate(old,bits)
    z = bits[@width-1]; next_bits = [z]; i = 0
    while i+1 < @width
      next_bits.push(bits[i]); i += 1
    cur = count(next_bits,@need)
    i = 1
    while i < @width
      j = 1
      while j <= @need && j <= i+1
        a = at(cur[i+1],j)
        equal_if(z,a,at(old[i],j-1),bits[i-1])
        equal_if(-z,a,at(old[i],j),bits[i-1])
        j += 1
      i += 1
    equal_if(@one,at(cur[@width],@need),at(old[@width],@need),z)
    [next_bits,cur]

  -> rotation_proof
    start
    bits = @matrix.map -> (c) c[0]
    table = count(bits,@need)
    join_rows(bits,table,@need,true)
    first = at(table[@width],@need)
    orders = []; i = 0
    while i < @width
      return false if clock_ms() >= @deadline
      orders.push([bits,table])
      i += 1
      if i < @width
        pair = rotate(table,bits)
        bits = pair[0]; table = pair[1]
    col = 1
    while col < @bits
      bits = @matrix.map -> (c) c[col]
      table = count(bits,@need)
      shift = 0
      while shift < @width
        return false if clock_ms() >= @deadline
        q = selector(col,shift); i = 0
        while i < @width
          a = orders[shift][0][i]; b = bits[i]
          # This bit is a splitting hint only. Both cases must close
          # by propagation through the original gates.
          x = 1+((i+@width-shift)%@width)*@bits
          signs = [x,-x]
          signs.each -> (t)
            return false unless @solver.propagation_snapshot([q,-a,b,t],nil,@stats) == -1
            return false unless @solver.propagation_snapshot([q,a,-b,t],nil,@stats) == -1
          equal_if(q,a,b,x)
          j = 1
          while j <= @need && j <= i+1
            equal_if(q,at(orders[shift][1][i+1],j),at(table[i+1],j),a)
            j += 1
          i += 1
        shift += 1
      flag = at(table[@width],@need)
      @out.clause(-first,flag); @out.clause(first,-flag)
      join_rows(bits,table,@need,true)
      @out.clause(-first,at(@total[@width],@demand))
      @out.clause(first,0-at(@total[@width],(col+1)*(@need-1)+1))
      col += 1
    @occupied.each -> (x) @out.clause(x)
    @out.clause
    true

  -> rotations
    return false if @nv < 4 || @nv > 100000 || @nc > 500000
    clauses = wassat_formula_clauses(@formula)
    return false unless rotation_layout(clauses)
    @stats = i64[4]
    @solver = Wassat.new(@nv,clauses,0,0)
    begin
      rotation_proof
    ensure
      @solver.release_arenas
