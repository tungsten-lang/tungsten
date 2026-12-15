# Each assertion is P >= 0 for a sum of signed Boolean products. Multiplying
# by another product preserves the inequality. Seek a nonnegative sum of
# these inequalities that is identically zero, with positive weight on the
# unmultiplied rows which cannot all be equalities.
#
# The floating point tableau only proposes weights. Exact integer replay
# below checks every coefficient, including the strictness requirements.
-> wassat_product_pivot(a, basis, rows, cols, r, c) (f64[] i32[] i64 i64 i64 i64) i64
  p = r*cols ## i64
  scale = a[p+c] ## f64
  j = 0 ## i64
  while j < cols
    a[p+j] = a[p+j] / scale
    j += 1
  a[p+c] = ~1.0
  i = 0 ## i64
  while i < rows
    q = i*cols ## i64
    f = a[q+c] ## f64
    if i != r && (f > ~0.0000001 || f < -~0.0000001)
      j = 0
      while j < cols
        a[q+j] -= f*a[p+j]
        j += 1
      a[q+c] = ~0.0
    i += 1
  basis[r] = c+1
  0

# Reduce A*w=0. A column without a pivot is at its lower bound (one for
# strict rows, zero otherwise). If a basic weight is too small, increase
# a free weight with a negative coefficient in that equation. Use the
# smallest eligible indices to break ties and cap the number of exchanges.
-> wassat_product_fit(a, lower, values, rows, cols, deadline) (f64[] i32[] f64[] i64 i64 i64) bool
  basis = i32[rows]
  c = cols ## i64
  while c > 0
    c -= 1
    return false if (c & 15) == 0 && clock_ms() >= deadline
    r = 0 ## i64
    while r < rows
      f = a[r*cols+c] ## f64
      if basis[r] == 0 && (f > ~0.0000001 || f < -~0.0000001)
        wassat_product_pivot(a, basis, rows, cols, r, c)
        break
      r += 1
  iter = 0 ## i64
  while iter < 4096
    return false if clock_ms() >= deadline
    leave = rows ## i64
    best = cols ## i64
    r = 0
    while r < rows
      if basis[r] != 0
        b = basis[r]-1 ## i64
        x = ~0.0 ## f64
        c = 0
        while c < cols
          x -= a[r*cols+c] if lower[c] != 0
          c += 1
        values[b] = x + (lower[b] ## f64)
        if x < -~0.0000001 && b < best
          best = b
          leave = r
      r += 1
    return true if leave == rows
    c = 0
    while c < cols && a[leave*cols+c] >= -~0.0000001
      c += 1
    return false if c == cols
    values[best] = lower[best] ## f64
    wassat_product_pivot(a, basis, rows, cols, leave, c)
    iter += 1
  false

-> wassat_product_subset(s, t)
  i = 0
  while i < s.size
    return false unless t.include?(s[i])
    i += 1
  true

+ WassatProductBalance
  ro :terms, :columns, :weights

  -> new(@deadline)
    @terms = [[]]; @ids = {}; @columns = []; @weights = []
    @occ = {}; @seen = {}; @required = []; @queue = []
    @active = {}; @strict = 0; @visits = 0

  # Terms are sorted sets of signed inputs. The empty set represents 1.
  -> product(t)
    return 0 if t.empty?
    sorted = t.sort
    key = sorted.join(",")
    unless @ids.has_key?(key)
      @ids[key] = @terms.size
      @terms.push(sorted)
    @ids[key]

  -> register(v, signed_terms, strict)
    row = [v, signed_terms]
    if strict
      @strict += 1
      append(row, 0, signed_terms, 1)
    else
      i = 0
      while i < signed_terms.size
        k = signed_terms[i].abs
        @occ[k] = [] unless @occ.has_key?(k)
        @occ[k].push(row)
        i += 1

  -> append(row, factor, data, lower)
    @columns.push([row[0], factor, data])
    @required.push(lower)
    i = 0
    while i < data.size
      k = data[i].abs
      unless @active.has_key?(k)
        @active[k] = @queue.size
        @queue.push(k)
      i += 1

  # x*x=x on Boolean inputs. Products of degree above four are outside
  # this bounded search. Dropping a potential multiplier is harmless.
  -> lift(row, factor)
    key = "[row[0]]:[factor]"
    return if @seen.has_key?(key)
    @seen[key] = true
    data = []; a = row[1]; extra = @terms[factor]
    i = 0
    while i < a.size
      x = a[i]; t = @terms[x.abs]
      union = t.dup
      j = 0
      while j < extra.size
        union.push(extra[j]) unless t.include?(extra[j])
        j += 1
      return if union.size > 4
      p = product(union)
      data.push(x > 0 ? p : 0-p)
      i += 1
    append(row, factor, data, 0)

  # Generate columns reachable from the strict rows. If t already occurs
  # and a term u divides t, multiply its whole inequality by t/u.
  -> expand
    return false if @strict == 0
    i = 0
    while i < @queue.size
      return false if clock_ms() >= @deadline || @queue.size > 4096 || @columns.size > 1500
      t = @terms[@queue[i]]; i += 1
      mask = 1
      while mask < (1 << t.size)
        u = []; f = []; j = 0
        while j < t.size
          if (mask & (1 << j)) != 0
            u.push(t[j])
          else
            f.push(t[j])
          j += 1
        mask += 1
        key = u.join(",")
        next unless @ids.has_key?(key) && @occ.has_key?(@ids[key])
        rows = @occ[@ids[key]]
        factor = product(f)
        j = 0
        while j < rows.size
          @visits += 1
          return false if @visits > 200000 || @columns.size > 1500
          lift(rows[j], factor)
          j += 1
    @columns.size <= 1500 && @queue.size <= 4096

  # Up to 1500 columns, 192 unit coefficients per column, weights at
  # most a million. Even the absolute sum fits comfortably in i64.
  -> exact(values, scale) (f64[] i64) bool
    sums = i64[@terms.size]
    @weights = []
    j = 0
    while j < @columns.size
      x = values[j]*(scale ## f64) ## f64
      return false unless x >= -~0.00001 && x <= ~1000000.0
      w = (x + ~0.5) ## i64
      return false if w < @required[j]
      @weights.push(w)
      a = @columns[j][2]
      k = 0
      while k < a.size
        lit = a[k]
        sums[lit.abs] += lit > 0 ? w : 0-w
        k += 1
      j += 1
    j = 0
    while j < sums.size
      return false unless sums[j] == 0
      j += 1
    true

  -> solve
    return false unless expand
    rows = @queue.size; cols = @columns.size
    mat = f64[rows*cols]; lower = i32[cols]; values = f64[cols]
    c = 0
    while c < cols
      lower[c] = @required[c]
      values[c] = lower[c] ## f64
      a = @columns[c][2]
      return false if a.empty? || a.size > 192
      j = 0
      while j < a.size
        t = a[j]; p = @active[t.abs]*cols+c
        mat[p] += t > 0 ? ~1.0 : -~1.0
        j += 1
      c += 1
    return false unless wassat_product_fit(mat, lower, values, rows, cols, @deadline)
    scale = 1
    while scale <= 256 && clock_ms() < @deadline
      return true if exact(values, scale)
      scale += 1
    false
