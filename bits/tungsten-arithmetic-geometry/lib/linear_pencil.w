# A homogeneous matrix pencil sum X_i A_i over Q. The coefficients must
# already encode the intended linear relations, with no constant column
# unless the caller explicitly homogenizes. Never use approximate logs.
use core/numeric/rational

+ LinearPencil
  ro :variables
  ro :rows
  ro :cols

  -> .exact(x)
    if !x.is_a?(Integer) && x.class_name != "Rational"
      raise "expected an integer or rational coefficient"
    Rational.coerce(x)

  -> new(coefficients)
    @variables = coefficients.size
    if @variables == 0 || coefficients[0].size == 0 || coefficients[0][0].size == 0
      raise "expected a nonempty pencil"
    @rows = coefficients[0].size
    @cols = coefficients[0][0].size
    @a = []
    coefficients.each -> (block)
      raise "inconsistent height" if block.size != @rows
      copy = []
      block.each -> (row)
        raise "inconsistent width" if row.size != @cols
        values = []
        row.each -> (x)
          values.push(LinearPencil.exact(x))
        copy.push(values)
      @a.push(copy)

  -> evaluate(point)
    raise "wrong number of variables" if point.size != @variables
    values = []
    point.each -> (x)
      values.push(LinearPencil.exact(x))
    matrix = []
    i = 0
    while i < @rows
      row = []
      j = 0
      while j < @cols
        v = Rational.new(0)
        k = 0
        while k < @variables
          v += values[k] * @a[k][i][j]
          k += 1
        row.push(v)
        j += 1
      matrix.push(row)
      i += 1
    matrix

  # Record the source indices in pivot order. Their minor has determinant
  # equal to the product of the pivots, without a row-order sign correction.
  -> witness(point)
    matrix = evaluate(point)
    order = []
    i = 0
    while i < @rows
      order.push(i)
      i += 1
    rows = []
    cols = []
    det = Rational.new(1)
    col = 0
    k = 0
    while col < @cols && k < @rows
      p = k
      while p < @rows && matrix[p][col] == 0
        p += 1
      if p < @rows
        tmp = order[k]
        order[k] = order[p]
        order[p] = tmp
        saved = matrix[k]
        matrix[k] = matrix[p]
        matrix[p] = saved
        pivot = matrix[k][col]
        det *= pivot
        rows.push(order[k])
        cols.push(col)
        i = k + 1
        while i < @rows
          factor = matrix[i][col] / pivot
          j = col
          while j < @cols
            matrix[i][j] = matrix[i][j] - factor * matrix[k][j]
            j += 1
          i += 1
        k += 1
      col += 1
    sample = []
    point.each -> (x)
      sample.push(x)
    [sample, rows, cols, det]

  # Independently verify a lower witness by eliminating the indicated
  # submatrix in the recorded order. No row or column selection is rerun.
  -> verifies?(proof)
    return false if proof.size != 4
    return false if !proof[3].is_a?(Integer) && proof[3].class_name != "Rational"
    matrix = evaluate(proof[0])
    n = proof[1].size
    return false if n != proof[2].size || n > @rows || n > @cols
    minor = []
    i = 0
    while i < n
      r = proof[1][i]
      return false if !r.is_a?(Integer) || r < 0 || r >= @rows
      row = []
      j = 0
      while j < n
        c = proof[2][j]
        return false if !c.is_a?(Integer) || c < 0 || c >= @cols
        row.push(matrix[r][c])
        j += 1
      minor.push(row)
      i += 1
    det = Rational.new(1)
    i = 0
    while i < n
      pivot = minor[i][i]
      return false if pivot == 0
      det *= pivot
      j = i + 1
      while j < n
        k = i + 1
        while k < n
          minor[j][k] = (pivot * minor[j][k] - minor[j][i] * minor[i][k]) / pivot
          k += 1
        j += 1
      i += 1
    det == proof[3]

  # Scan weak compositions of min(rows,cols). A single full-rank
  # specialization stops the scan. Otherwise all nodes are required.
  # Returns [generic rank, lower witness, number of evaluations].
  -> generic_rank()
    degree = @rows < @cols ? @rows : @cols
    point = [degree]
    while point.size < @variables
      point.push(0)
    best = nil
    count = 0
    while true
      proof = witness(point)
      count += 1
      if best == nil || proof[1].size > best[1].size
        best = proof
      break if best[1].size == degree
      i = @variables - 2
      while i >= 0 && point[i] == 0
        i -= 1
      break if i < 0
      carry = point[@variables - 1] + 1
      point[@variables - 1] = 0
      point[i] -= 1
      point[i + 1] = carry
    [best[1].size, best, count]

# The real cubic subfield of Q(zeta_7). At split odd primes lift all
# roots of T^3+T^2-2T-1 and enclose scaled p-adic logarithms.
+ CubicRegulator
  -> .value(x)
    b = (x ## int) + 1
    t = (b ## int) * (x ## int)
    a = (t ## int) - 2
    v = (a ## int) * (x ## int)
    (v ## int) - 1

  -> .residue(x,m)
    r = x % m
    r < 0 ? (r ## int) + m : r

  -> .power(a,e,m)
    y = 1
    while e > 0
      y = ((y ## int) * a) % m if e % 2 == 1
      a = ((a ## int) * a) % m
      e = e / 2
    y

  # L = (p-1) log_p(x) / p modulo D = p^digits. At one digit this
  # is the ordinary Fermat quotient. A lift modulo pD suffices.
  -> .quotient(x, p, digits = 1)
    if !digits.is_a?(Integer) || digits < 1
      raise "expected positive precision"
    d = (p ## int) ** digits
    scale = (d ## int) / p
    e = (scale ## int) * (p - 1)
    y = CubicRegulator.power(x,e,(d ## int) * d)
    raise "nonunit" if ((y ## int) - 1) % d != 0
    ((y ## int) - 1) / d

  # Zero determinant is inconclusive. A nonzero residue certifies rank two.
  -> .certificate(p, digits = 1)
    if !p.is_a?(Integer) || p < 3 || !p.prime? || (p % 7 != 1 && p % 7 != 6)
      raise "expected an odd split prime for the real seventh cyclotomic field"
    if !digits.is_a?(Integer) || digits < 1
      raise "expected positive precision"
    x = 1
    while x < p && CubicRegulator.value(x) % p != 0
      x += 1
    raise "no residue root" if x == p
    # The derivative inverse modulo p works for every one-digit lift.
    derivative = ((((3 ## int) * x + 2) ## int) * x - 2) % p
    inverse = CubicRegulator.power(derivative,p-2,p)
    d = (p ## int) ** digits
    m = p
    while m <= d
      v = CubicRegulator.value(x) / m
      t = (p - ((v ## int) * inverse) % p) % p
      x = (x ## int) + ((m ## int) * t)
      m = (m ## int) * p
    roots = []
    logs = []
    i = 0
    while i < 3
      raise "wrong conjugate" if CubicRegulator.value(x) % m != 0
      j = 0
      while j < i
        raise "repeated residue root" if roots[j] % p == x % p
        j += 1
      roots.push(x)
      logs.push(CubicRegulator.quotient(x,p,digits))
      square = (x ## int) * x
      x = CubicRegulator.residue((square ## int) - 2,m)
      i += 1
    sum = (logs[0] ## int) + logs[1]
    if x != roots[0] || ((sum ## int) + logs[2]) % d != 0
      raise "conjugacy or norm check failed"
    a = (logs[0] ## int) * logs[2]
    b = (logs[1] ## int) * logs[1]
    det = CubicRegulator.residue((a ## int) - (b ## int),d)
    [roots, logs, det]
