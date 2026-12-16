# Recover a clausal quotient over x XOR y. The sign patterns on the
# physical wires have to form complete blocks. Resolve one pair at a
# time before sending the quotient clauses to the projected search.
use projection

+ WassatQuotientDRAT
  -> new(@formula,@out,@deadline)
    @nv = @formula["nvars"]
    @lits = @formula["flat_lits"]; @offs = @formula["flat_offs"]
    @lens = @formula["flat_lens"]; @nc = @formula["flat_ncl"]

  -> block(start,width)
    size = 1 << width
    return false if start+size > @nc
    pairs = []; wires = []; p = @offs[start]; k = 0
    while k < width
      x = @lits[p].abs; y = @lits[p+1].abs
      return false if x%2 == 0 || y != x+1 || pairs.include?(x)
      pairs.push(x)
      z = @nv+(x+1)/2
      wires.push((@lits[p] < 0) == (@lits[p+1] < 0) ? z : 0-z)
      k += 1; p += 2
    seen = i8[size]; positions = i64[size]
    i = start
    while i < start+size
      return false if @lens[i] != 2*width
      mask = 0; p = @offs[i]; k = 0
      while k < width
        x = @lits[p]; y = @lits[p+1]
        return false if x.abs != pairs[k] || y.abs != x.abs+1
        return false if ((x < 0) == (y < 0)) != (wires[k] > 0)
        mask |= 1 << k if x < 0
        k += 1; p += 2
      return false if seen[mask] != 0
      seen[mask] = 1; positions[mask] = @offs[i]; i += 1
    k = width
    while k > 0
      k -= 1; i = 0
      while i < (1 << k)
        row = []; j = 0
        while j < k*2
          row.push(@lits[positions[i]+j]); j += 1
        j = k
        while j < width
          row.push(wires[j]); j += 1
        @out.row(row,pairs[k])
        @out.row(row) if k != 0
        i += 1
    @projection.add(wires)
    true

  -> prove
    return false if @nv < 2 || @nv%2 != 0 || @nc == 0 || @nc > 2000000
    @projection = WassatProjection.new(@out,@nv+@nv/2)
    x = 1
    while x < @nv
      y = x+1; z = @nv+(x+1)/2
      @out.clause(z,x,-y); @out.clause(z,-x,y)
      @out.clause(-z,x,y); @out.clause(-z,-x,-y)
      x += 2
    i = 0
    while i < @nc
      w = @lens[i]
      return false if w < 2 || w > 16 || w%2 != 0 || clock_ms() >= @deadline
      return false unless block(i,w/2)
      i += 1 << (w/2)
    @projection.solve(@deadline,3000000)
