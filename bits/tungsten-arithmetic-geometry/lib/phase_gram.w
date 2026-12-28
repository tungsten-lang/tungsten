# Rational row-space tests for simultaneous one-sided half phases.
# The input must already be an exact trace matrix. See PHASE_GRAM.md.
use core/numeric/rational

+ PhaseGram
  -> new(trace)
    n = trace.size
    if n < 2 then raise "need at least one frequency"
    @t = []
    trace.each -> (row)
      if row.size != n then raise "expected a square matrix"
      v = []
      row.each -> (x)
        if !x.is_a?(Integer) && x.class_name != "Rational" then raise "need exact entries"
        v.push(Rational.coerce(x))
      @t.push(v)
    if @t[0][0] != 1 then raise "expected normalized trace"
    @k = []
    i = 1
    while i < n
      if @t[i][0] != @t[0][i] then raise "expected symmetric matrix"
      row = []
      j = 1
      while j < n
        if @t[i][j] != @t[j][i] then raise "expected symmetric matrix"
        row.push(@t[i][j]-@t[i][0]*@t[0][j])
        j += 1
      @k.push(row)
      i += 1

  # Gauss-Jordan on fresh rows, with a permutation of pivot columns
  # specified for a vertex, or selected adaptively for parity.
  -> reduce_rows(rows,cols)
    a = []
    rows.each -> (row)
      copy = []
      row.each -> (x)
        copy.push(x)
      a.push(copy)
    pivots = []
    k = 0
    while k < a.size
      r = -1
      c = -1
      i = k
      while i < a.size
        if cols.size == 0
          j = 0
          while j < a[i].size
            y = a[i][j]
            # Pick a least 2-adic valuation in the remaining block.
            if y != 0 && (r < 0 || (y / a[r][c]).denominator%2 == 0)
              r = i
              c = j
            j += 1
        else
          if a[i][cols[k]] != 0
            r = i
            c = cols[k]
            break
        i += 1
      if r < 0 then break
      old = a[k]
      a[k] = a[r]
      a[r] = old
      x = a[k][c]
      j = 0
      while j < a[k].size
        a[k][j] = a[k][j] / x
        j += 1
      i = 0
      while i < a.size
        if i != k && a[i][c] != 0
          x = a[i][c]
          j = 0
          while j < a[i].size
            a[i][j] = a[i][j]-x*a[k][j]
            j += 1
        i += 1
      pivots.push(c)
      k += 1
    basis = []
    i = 0
    while i < k
      basis.push(a[i])
      i += 1
    [basis,pivots]

  # Pivot entries give all coefficients of a vector in the row space.
  # With odd denominators they determine its residues modulo two.
  -> parity()
    b = reduce_rows(@t,[])
    vector = []
    j = 0
    while j < @t.size
      x = Rational.new(0)
      i = 0
      while i < b[0].size
        if b[1][i] != 0 then x += b[0][i][j]
        i += 1
      if x.denominator%2 == 0 then raise "bad parity basis"
      if (x.numerator%2 == 0) != (j == 0) then return []
      vector.push(x)
      j += 1
    vector

  # At a vertex, rank many independent entries equal one.
  # Enumerate the column sets lexicographically. Exponential worst case.
  -> direction()
    basis = reduce_rows(@k,[])[0]
    r = basis.size
    if r == 0 then return []
    n = @k.size
    cols = []
    i = 0
    while i < r
      cols.push(i)
      i += 1
    while true
      rows = reduce_rows(basis,cols)[0]
      if rows.size == r
        v = []
        j = 0
        while j < n
          x = Rational.new(0)
          rows.each -> (row)
            x += row[j]
          if x < 1 then break
          v.push(x)
          j += 1
        if v.size == n then return v
      i = r-1
      while i >= 0 && cols[i] == n-r+i
        i -= 1
      if i < 0 then return []
      cols[i] += 1
      while i+1 < r
        cols[i+1] = cols[i]+1
        i += 1
