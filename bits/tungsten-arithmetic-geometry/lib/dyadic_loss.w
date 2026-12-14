# I = Z + G + C/d, d = 2^b, G divisible by 2^q, C integral.
# Energy is measured in integer lattice units m = sum C_ij^2.
+ DyadicLoss
  ro :b
  ro :q
  ro :denominator
  ro :threshold
  ro :dimension

  -> new(@b, @q)
    if !@b.is_a?(Integer) || @b < 0 || !@q.is_a?(Integer) || @q < 1
      raise "expected nonnegative depth and positive divisibility"
    @denominator = (2 ## int) ** @b
    @one = (@denominator ## int) * @denominator
    @threshold = @one
    if @b > 0
      length = ((@q ## int) + @b - 1) / @b
      @threshold = length if length < @one
    @dimension = @threshold == @one ? 1 : @threshold + 1

  -> squared_error()
    Rational.new(@threshold, @one)

  # Determinant divisibility gives q*loss <= b*m below one unit
  # of Frobenius error squared. The support estimate applies always.
  -> rank_floor(r, m)
    if !r.is_a?(Integer) || r < 1 || !m.is_a?(Integer) || m < 0
      raise "expected positive rank and nonnegative integer energy"
    loss = m
    if m < @one
      cap = ((@b ## int) * m) / @q
      loss = cap if cap < loss
    loss >= r ? 0 : r - loss

  # A sparse witness in the smallest dimension used by this construction.
  # Each row is [row index, column index, nonzero value].
  -> witness()
    if @dimension == 1
      return [[[0,0,@denominator]], [], [1]]
    c = []
    x = [1]
    i = 0
    while i < @threshold
      c.push([i,i+1,1])
      x.push((x[i] ## int) * @denominator)
      i += 1
    [c, [[i,0,x[i]]], x]

  # Check a nonzero integral kernel vector, the divisibility of every G
  # entry and the claimed energy. Reject repeated coordinates per matrix.
  -> verifies?(proof)
    return false if proof.size != 3
    x = proof[2]
    return false if x.size != @dimension
    residual = []
    nonzero = false
    i = 0
    while i < @dimension
      return false if !x[i].is_a?(Integer)
      nonzero = true if x[i] != 0
      residual.push((@denominator ## int) * x[i])
      i += 1
    return false if !nonzero
    cost = 0 ## int
    h = 0
    while h < 2
      entries = proof[h]
      k = 0
      while k < entries.size
        entry = entries[k]
        return false if entry.size != 3
        i = entry[0]
        j = entry[1]
        v = entry[2]
        if !i.is_a?(Integer) || !j.is_a?(Integer) || !v.is_a?(Integer) || v == 0
          return false
        if i < 0 || j < 0 || i >= @dimension || j >= @dimension
          return false
        t = 0
        while t < k
          return false if entries[t][0] == i && entries[t][1] == j
          t += 1
        if h == 0
          square = (v ## int) * v
          cost = (cost ## int) + (square ## int)
        else
          return false if v % ((2 ## int) ** @q) != 0
          v = (v ## int) * @denominator
        term = (v ## int) * x[j]
        residual[i] = (residual[i] ## int) - (term ## int)
        k += 1
      h += 1
    i = 0
    while i < @dimension
      return false if residual[i] != 0
      i += 1
    cost == @threshold
