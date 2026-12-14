# Exact conditioning on a fixed finite space. Keep zero-weight atoms so
# that inputs retain the same indexing under every event restriction.
use core/numeric/rational

+ FiniteConditioning
  ro :mass

  -> .exact(x)
    if !x.is_a?(Integer) && x.class_name != "Rational"
      raise "expected exact weights and values"
    Rational.coerce(x)

  -> new(weights)
    @mass = Rational.new(0)
    @weights = []
    weights.each -> (x)
      w = FiniteConditioning.exact(x)
      raise "negative weight" if w < 0
      @weights.push(w)
      @mass += w
    raise "zero conditioning mass" if @mass == 0

  -> validate(v)
    raise "wrong number of atoms" if v.size != @weights.size

  -> given(mask)
    validate(mask)
    weights = []
    i = 0
    while i < mask.size
      if mask[i] != true && mask[i] != false
        raise "expected a Boolean event"
      weights.push(mask[i] ? @weights[i] : Rational.new(0))
      i += 1
    FiniteConditioning.new(weights)

  -> mean(values)
    validate(values)
    sum = Rational.new(0)
    i = 0
    while i < @weights.size
      sum += @weights[i] * FiniteConditioning.exact(values[i])
      i += 1
    sum / @mass

  # Partition labels are integer cell indices below the number of atoms.
  # The value on a cell of mass zero is fixed at zero (a version choice).
  -> project(labels, values)
    validate(labels)
    validate(values)
    sums = []
    sizes = []
    i = 0
    while i < @weights.size
      sums.push(Rational.new(0))
      sizes.push(Rational.new(0))
      i += 1
    i = 0
    while i < @weights.size
      j = labels[i]
      if !j.is_a?(Integer) || j < 0 || j >= @weights.size
        raise "invalid cell index"
      sums[j] = sums[j] + @weights[i]*FiniteConditioning.exact(values[i])
      sizes[j] = sizes[j] + @weights[i]
      i += 1
    answer = []
    labels.each -> (j)
      answer.push(sizes[j] == 0 ? Rational.new(0) : sums[j]/sizes[j])
    answer

  -> tower?(coarse, fine, values)
    inner = project(fine,values)
    direct = project(coarse,values)
    twice = project(coarse,inner)
    parent = []
    i = 0
    while i < fine.size
      parent.push(-1)
      i += 1
    ok = true
    i = 0
    while i < fine.size
      if @weights[i] > 0
        j = fine[i]
        if parent[j] >= 0 && parent[j] != coarse[i]
          raise "partitions are not nested on the support"
        parent[j] = coarse[i]
        ok = false if direct[i] != twice[i]
      i += 1
    ok

  # Return [total covariance, within-cell component, between-cell component].
  -> covariance_parts(labels,x,y)
    a = project(labels,x)
    b = project(labels,y)
    xy = []
    inner = []
    outer = []
    i = 0
    while i < @weights.size
      u = FiniteConditioning.exact(x[i])
      v = FiniteConditioning.exact(y[i])
      xy.push(u*v)
      inner.push((u-a[i])*(v-b[i]))
      outer.push(a[i]*b[i])
      i += 1
    product = mean(x)*mean(y)
    [mean(xy)-product, mean(inner), mean(outer)-product]
