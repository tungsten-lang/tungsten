# Minimum-disagreement parity. The two search trees share the asserted
# unary counter. Split on its middle threshold. One half or the other
# must contain at most its share of the errors. Under that assumption
# a small set of independent error bits determines all the others.
use residue_drat
use mdp

# Eliminate one column in a binary augmented matrix, including its
# row-operation history. Rows 0..rank-1 are the pivots so far.
-> wassat_syndrome_reduce(table,stride,count,rank,col) (i8[] i64 i64 i64 i64) i64
  k = rank
  while k < count && table[k*stride+col] == 0
    k += 1
  return rank if k == count
  p = rank*stride
  if k != rank
    j = 0
    while j < stride
      v = table[k*stride+j]
      table[k*stride+j] = table[p+j]
      table[p+j] = v; j += 1
  i = 0
  while i < count
    if i != rank && table[i*stride+col] != 0
      j = 0
      while j < stride
        table[i*stride+j] ^= table[p+j]; j += 1
    i += 1
  rank+1

+ WassatResidueDRAT
  -> counter
    ns = @formula["flat_lens"]; os = @formula["flat_offs"]; ls = @formula["flat_lits"]
    nc = @formula["flat_ncl"]; i = 0
    while i < nc && ns[i] >= 3
      i += 1
    return false if i == nc || ns[i] != 2
    x = 0-ls[os[i]]; y = 0-ls[os[i]+1]
    @n = (x < y ? x : y)-2
    @fresh_start = x > y ? x : y
    return false if @n < 5 || @n > 40 || @fresh_start <= 3*@n
    @budget = 1
    while @budget < @n && @budget <= 9
      if (@budget+1)*(2*@n-@budget) == @nv-@fresh_start+2
        return wassat_mdp_match_counter(ls,os,ns,@nv,nc,i,@fresh_start,@n,@budget)
      @budget += 1
    false

  # A leaf with too many selected errors conflicts with the cut on the
  # input counter. Otherwise the proved XOR gates fix all remaining
  # errors, so propagation contradicts the full counter. Independently
  # compute the weight here to reject any feasible error vector.
  -> enumerate(i,weight,bits,guard)
    if weight > @share
      @out.row(guard)
      return true
    if i == @free.size
      if (bits >> @n) == 0
        while bits != 0
          bits &= bits-1; weight += 1
        return false if weight <= @budget
      @out.row(guard)
      return true
    @visited += 1
    return false if @visited > 3000000 || ((@visited & 4095) == 0 && clock_ms() >= @deadline)
    v = @free[i]
    guard.push(0-v)
    return false unless enumerate(i+1,weight+(i < @n ? 1 : 0),bits ^ @flip[v],guard)
    guard.pop
    enumerate(i+1,weight,bits,guard)

  -> half(eqs,start,other,share,guard)
    m = eqs.size; stride = @fresh_start+m
    matrix = i8[stride*m]; i = 0
    eqs.each -> (eq)
      matrix[i*stride] = eq[1]
      eq[0].each -> (x) matrix[i*stride+x] = 1
      matrix[i*stride+@fresh_start+i] = 1; i += 1
    rank = 0; v = @fresh_start-1
    while v > 0
      if v <= @n || v > 3*@n
        rank = wassat_syndrome_reduce(matrix,stride,m,rank,v)
      v -= 1
    @free = []; @flip = i64[3*@n+1]; pivots = i64[@n]
    i = 0
    while i < @n
      @free.push(start+i); i += 1
    i = 0
    while i < @n
      next_rank = wassat_syndrome_reduce(matrix,stride,m,rank,other+i)
      if rank != next_rank
        pivots[i] = rank+1; rank = next_rank
      else
        @free.push(other+i); @flip[other+i] = 1 << i
      i += 1
    return false if @free.size > @n+4
    # The samples can be rank deficient. A surviving equation on
    # free coordinates alone is a consistency check, not an error bit.
    initial = 0; i = 0
    while i < @n+m-rank
      p = i < @n ? pivots[i]-1 : rank+i-@n
      if p >= 0
        pos = p*stride
        return false if i >= 60
        selected = []; k = 0
        while k < m
          selected.push(eqs[k]) if matrix[pos+@fresh_start+k] != 0
          k += 1
        # Cancellation leaves one unknown input when the free bits
        # are assigned. An XOR tree then propagates down to that bit.
        charge = accumulate(selected,2,false,@nv)
        return false unless charge == matrix[pos]
        v = 1
        while v < @fresh_start
          return false if @counts[v] != matrix[pos+v]
          v += 1
        initial |= charge << i
        @free.each -> (x)
          @flip[x] |= 1 << i if matrix[pos+x] != 0
      i += 1
    @share = share; @visited = 0
    enumerate(0,0,initial,[guard])

  -> syndrome
    return false if @nv > 4096 || @formula["flat_ncl"] > 30000 || !counter
    blocks = equations(wassat_formula_clauses(@formula))
    eqs = blocks.select -> (eq) eq[0][eq[0].size-1] < @fresh_start
    return false if eqs.empty? || eqs.size > 2048
    # The j-th band starts at input j, and skips the first constant
    # position. Read the threshold for the first n errors in that band.
    b = @budget/2
    flag = @fresh_start-1+b*(2*@n-@budget)+@n-1-b
    return false unless half(eqs,@n+1,2*@n+1,b,0-flag)
    return false unless half(eqs,2*@n+1,@n+1,@budget-b-1,flag)
    @out.clause
    true
