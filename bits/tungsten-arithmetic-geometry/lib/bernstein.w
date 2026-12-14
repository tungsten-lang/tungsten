# Exact scalar inequality certificates on closed rational intervals.
# Power coefficients in increasing order. No binary floating-point input.
use core/numeric/rational

+ BernsteinPolynomial
  ro :coefficients

  -> .scalar(x)
    if !x.is_a?(Integer) && x.class_name != "Rational"
      raise "expected a rational coefficient or endpoint"
    Rational.coerce(x)

  -> new(values)
    raise "missing constant term" if values.size == 0
    @coefficients = []
    values.each -> (x)
      @coefficients.push(BernsteinPolynomial.scalar(x))

  -> .poly(x)
    return x if x.class_name == "BernsteinPolynomial"
    BernsteinPolynomial.new([x])

  -> +(other)
    b = BernsteinPolynomial.poly(other).coefficients
    terms = []
    i = 0
    while i < @coefficients.size || i < b.size
      x = i < @coefficients.size ? @coefficients[i] : Rational.new(0)
      terms.push(i < b.size ? x + b[i] : x)
      i += 1
    BernsteinPolynomial.new(terms)

  -> -(other)
    self + (BernsteinPolynomial.poly(other) * (-1))

  -> *(other)
    b = BernsteinPolynomial.poly(other).coefficients
    terms = []
    while terms.size < @coefficients.size + b.size - 1
      terms.push(Rational.new(0))
    i = 0
    while i < @coefficients.size
      j = 0
      while j < b.size
        terms[i+j] = terms[i+j] + @coefficients[i] * b[j]
        j += 1
      i += 1
    BernsteinPolynomial.new(terms)

  -> square()
    self * self

  -> at(x)
    h = BernsteinPolynomial.scalar(x)
    y = Rational.new(0)
    i = @coefficients.size - 1
    while i >= 0
      y = y*h + @coefficients[i]
      i -= 1
    y

  # Lift h = (lo + hi*t)/(1+t), accumulating the homogeneous
  # coefficients of (1+t)^degree P(h) by Horner. Divide out binom(d,k).
  -> on_interval(lo, hi)
    x = BernsteinPolynomial.scalar(lo)
    y = BernsteinPolynomial.scalar(hi)
    raise "empty interval" if x >= y
    affine = BernsteinPolynomial.new([x,y])
    sum = BernsteinPolynomial.new([1,1])
    weight = BernsteinPolynomial.new([1])
    i = @coefficients.size - 1
    result = BernsteinPolynomial.new([@coefficients[i]])
    while i > 0
      i -= 1
      weight = weight * sum
      result = result * affine + weight * @coefficients[i]
    beta = []
    k = 0
    while k < weight.coefficients.size
      beta.push(result.coefficients[k] / weight.coefficients[k])
      k += 1
    beta

  # de Casteljau subdivision at the midpoint, including both endpoints.
  -> .split(beta)
    row = beta
    left = []
    right = []
    while row.size > 0
      left.push(row[0])
      right.push(row[row.size - 1])
      next_row = []
      i = 1
      while i < row.size
        next_row.push((row[i-1]+row[i]) / Rational.new(2))
        i += 1
      row = next_row
    [left, right.reverse]

  # A negative interior coefficient alone cannot disprove positivity.
  # Return [status, number of terminal cells, witness coordinate or nil].
  -> .check_cell(beta, x, y, target, depth)
    if beta[0] < target
      return ["below",1,x]
    if beta[beta.size-1] < target
      return ["below",1,y]
    i = 0
    while i < beta.size && beta[i] >= target
      i += 1
    return ["proved",1,nil] if i == beta.size
    return ["unknown",1,nil] if depth == 0
    halves = BernsteinPolynomial.split(beta)
    mid = (x+y) / Rational.new(2)
    l = BernsteinPolynomial.check_cell(halves[0],x,mid,target,depth-1)
    return l if l[0] == "below"
    r = BernsteinPolynomial.check_cell(halves[1],mid,y,target,depth-1)
    cells = l[1]+r[1]
    return ["below",cells,r[2]] if r[0] == "below"
    return ["unknown",cells,nil] if l[0] == "unknown" || r[0] == "unknown"
    ["proved",cells,nil]

  -> lower_bound(lo,hi,target,depth = 0)
    if !depth.is_a?(Integer) || depth < 0
      raise "expected a nonnegative depth"
    beta = on_interval(lo,hi)
    BernsteinPolynomial.check_cell(beta, BernsteinPolynomial.scalar(lo), BernsteinPolynomial.scalar(hi), BernsteinPolynomial.scalar(target), depth)
