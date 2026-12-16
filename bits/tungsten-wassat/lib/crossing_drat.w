# A planar parity obstruction. Sweep the grid in column order. Crossing
# an edge of one color exchanges states 0 and 1, the other exchanges 1
# and 2. The two actions do not commute. At each cell at most one color
# is present and its degree is even after attaching the four terminals.
# Hence the state after traversing the frontier must be invariant.
use projected_drat

+ WassatCrossingDRAT
  -> new(@formula,@out,@deadline)
    @nv = @formula["nvars"]; @last = @nv

  # Some tables have shorter clauses which also exclude degree four.
  # Check every satisfying local assignment, ignoring duplicate literals.
  -> parity(block,scope)
    result = -1; mask = 0
    while mask < (1 << scope.size)
      value = {}; p = 0; j = 0
      while j < scope.size
        bit = (mask >> j) & 1
        value[scope[j]] = bit; p ^= bit; j += 1
      valid = true
      block.each -> (r)
        sat = r.any? -> (x) (value[x.abs] == 1) == (x > 0)
        valid = false unless sat
      if valid
        return -1 if result >= 0 && result != p
        result = p
      mask += 1
    result

  -> decode
    clauses = wassat_formula_clauses(@formula)
    groups = []; ends = []; i = 0
    while i+1 < clauses.size
      a = clauses[i]; b = clauses[i+1]
      break if a.size == 2 && b.size == 2 && a[0] < 0 && a[1] < 0 && b[0] < 0 && b[1] < 0
      k = a.size > b.size ? a.size : b.size
      return false if k < 2 || k > 4 || i+(1 << (k-1)) > clauses.size
      block = []; scope = []; j = 0
      while j < (1 << (k-1))
        row = clauses[i]; i += 1; j += 1
        return false if row.size > k || row.empty?
        row.each -> (x) scope.push(x.abs) unless scope.include?(x.abs)
        block.push(row)
      return false if scope.size != k
      p = parity(block,scope)
      return false if p < 0
      ends.push(groups.size) if p == 1
      groups.push(scope)
    return false if ends.size != 4
    @height = (ends[1]+3)/2
    return false if @height < 2 || (groups.size+4)%(2*@height) != 0
    @width = (groups.size+4)/(2*@height)
    return false if @width < 2
    pairs = {}
    while i < clauses.size
      r = clauses[i]; i += 1
      if r.size == 2 && r[0] < 0 && r[1] < 0
        pairs[(0-r[0])*(@nv+1)-r[1]] = true
        pairs[(0-r[1])*(@nv+1)-r[0]] = true
    @cells = []; j = 0; i = 0
    while i < @width*@height
      if i == 0 || i == @width*@height-1
        return false unless ends.include?(j)
        cell = [groups[j],[]]; j += 1
      elsif i == @height-1 || i == (@width-1)*@height
        return false unless ends.include?(j)
        cell = [[],groups[j]]; j += 1
      else
        cell = [groups[j],groups[j+1]]; j += 2
        cell[0].each -> (x)
          cell[1].each -> (y)
            return false unless pairs[x*(@nv+1)+y]
      @cells.push(cell); i += 1
    j == groups.size

  -> edge(i,j)
    xs = [0,0]; k = 0
    while k < 2
      @cells[i][k].each -> (x)
        if @cells[j][k].include?(x)
          return nil if xs[k] != 0
          xs[k] = x
      k += 1
    xs

  -> terminal(j,side)
    pair = [0,0]
    pair[side] = @one if j == 0
    pair[1-side] = @one if j == @height-1
    pair

  -> mux(x,a,b)
    return b if x == @one
    return a if x == 0 || a == b
    @last += 1; z = @last
    @out.clause(-z,x,a); @out.clause(z,x,-a)
    @out.clause(-z,-x,b); @out.clause(z,-x,-b)
    z

  -> cross(state,pair)
    a = state[0]; b = state[1]; c = state[2]
    x = pair[0]; y = pair[1]
    u = mux(x,a,b); v = mux(x,b,a)
    [u,mux(y,v,c),mux(y,c,v)]

  -> split(row,vars,i)
    if i < vars.size
      split(row+[vars[i]],vars,i+1)
      split(row+[0-vars[i]],vars,i+1)
    @out.row(row)

  # Given all but one incident bit per color, the input determines
  # the others. A fixed mux control propagates in either direction.
  # Transport each possible state using the previous cell implication.
  -> step(i,left,right,up,down,old,cur)
    vars = []; k = 0
    while k < 2
      scope = @cells[i][k]; present = []
      sides = [left[k],right[k],up[k],down[k]]
      sides.each -> (x)
        present.push(x) if x != 0 && x != @one
      return false unless present.sort == scope.sort
      j = 1
      while j < scope.size
        vars.push(scope[j]); j += 1
      k += 1
    across = cross(cur,down); s = 0
    while s < 3
      split([0-old[s],across[s]],vars,0)
      s += 1
    true

  -> prove
    return false if @nv < 4 || @nv > 100000 || @formula["flat_ncl"] > 500000
    return false unless decode
    @last += 1; @one = @last; @out.clause(@one)
    start = [@one,0-@one,0-@one]; old = [start]; left = []
    j = 0
    while j < @height
      left.push(terminal(j,0))
      old.push(cross(old[j],left[j])); j += 1
    col = 0
    while col < @width
      return false if clock_ms() >= @deadline
      cur = [start]; right = []; up = [0,0]; j = 0
      while j < @height
        i = col*@height+j
        down = j+1 < @height ? edge(i,i+1) : [0,0]
        x = col+1 < @width ? edge(i,i+@height) : terminal(j,1)
        return false if down == nil || x == nil
        right.push(x); cur.push(cross(cur[j],x))
        return false unless step(i,left[j],x,up,down,old[j+1],cur[j+1])
        up = down; j += 1
      old = cur; left = right; col += 1
    @out.clause
    true
