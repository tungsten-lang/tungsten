# Feasibility for a small polynomial Gram matrix. Entry (i,j) belongs to
# the equation for the monomial basis[i]*basis[j]. Each equation is the
# sum of its entries, counting both copies of an off-diagonal entry.
#
# Search over G = L Lᵀ. This enforces positivity during the numerical
# search, but only exact reconstruction and elimination can return rows
# to the prover. A miss says nothing about infeasibility.

# Form the Gram matrix and coefficient residuals in reusable scratch.
-> gram_residual(n, rank, m, ids, rhs, l, g, error, margin) (i64 i64 i64 i64[] f64[] f64[] f64[] f64[] f64) f64
  i = 0
  while i < m
    error[i] = rhs[i]
    i += 1
  i = 0
  while i < n
    j = 0
    while j <= i
      dot = ~0.0
      k = 0
      while k < rank
        dot += l[i*rank+k] * l[j*rank+k]
        k += 1
      g[i*n+j] = dot
      g[j*n+i] = dot
      group = ids[i*n+j]
      error[group] -= i == j ? dot + margin : ~2.0 * dot
      j += 1
    i += 1
  loss = ~0.0
  i = 0
  while i < m
    loss += error[i] * error[i]
    i += 1
  loss

# For the symmetric indicator matrix B_k of equation k, the derivative
# of <B_k,G> is 2 B_k L. Accumulate J Jᵀ directly from G in O(n^3)
# without materializing the rectangular Jacobian.
-> gram_normal(n, m, ids, g, error, damping, a, b) (i64 i64 i64[] f64[] f64[] f64 f64[] f64[]) i64
  i = 0
  while i < m*m
    a[i] = ~0.0
    i += 1
  i = 0
  while i < m
    a[i*m+i] = damping
    b[i] = error[i]
    i += 1
  i = 0
  while i < n
    j = 0
    while j < n
      row = ids[i*n+j]*m
      k = 0
      while k < n
        a[row+ids[i*n+k]] += ~4.0 * g[j*n+k]
        k += 1
      j += 1
    i += 1
  0

# L + Jᵀ b, where (J Jᵀ + damping I) b = residual.
-> gram_step(n, rank, ids, l, b, trial) (i64 i64 i64[] f64[] f64[] f64[]) i64
  i = 0
  while i < n
    k = 0
    while k < rank
      value = l[i*rank+k]
      j = 0
      while j < n
        value += ~2.0 * b[ids[i*n+j]] * l[j*rank+k]
        j += 1
      trial[i*rank+k] = value
      k += 1
    i += 1
  0

# Portable elimination for engines without the LAPACK bridge. The
# regularized system is positive definite, so every pivot must be positive.
-> gram_solve_portable(a, b, n) (f64[] f64[] i64) i64
  i = 0
  while i < n
    pivot = a[i*n+i]
    if !(pivot > ~0.0)
      return 1
    j = i + 1
    while j < n
      ratio = a[j*n+i] / pivot
      k = i + 1
      while k < n
        a[j*n+k] -= ratio * a[i*n+k]
        k += 1
      b[j] -= ratio * b[i]
      j += 1
    i += 1
  i = n - 1
  while i >= 0
    j = i + 1
    while j < n
      b[i] -= a[i*n+j] * b[j]
      j += 1
    b[i] /= a[i*n+i]
    i -= 1
  0

+ SemidefiniteGram
  -> new(@ctx, @certificate)
    @lapack = true
    @searches = 2

  # Close the proposed axes under integral midpoints. If u*w = v^2,
  # v may be needed even when v^2 has a negative or zero coefficient.
  -> coordinates(poly)
    axes = @certificate.basis_for(poly)
    if axes == nil
      return nil
    axes.pop()
    if poly[0] != nil
      axes.push(0)
    if axes.size > 10
      return false
    i = 1
    while i < axes.size
      j = 0
      while j < i
        mid = @certificate.root_of(@ctx.mono_mul(axes[i], axes[j]))
        if mid != nil && !axes.include?(mid)
          axes.push(mid)
          if axes.size > 10
            return nil
        j += 1
      i += 1
    # Elimination always expects the constant last, even for a homogeneous
    # polynomial where a constant row would be identically zero.
    @basis = u32[0]
    axes.each -> (id) @basis.push(id) if id != 0
    @basis.push(0)
    @n = axes.size
    @n >= 3

  -> prepare(poly, strict)
    if !coordinates(poly)
      return false
    labels = {}
    @groups = []
    @right = []
    @ids = i64[@n*@n]
    i = 0
    while i < @n
      j = i
      while j < @n
        id = @ctx.mono_mul(@basis[i], @basis[j])
        k = labels[id]
        if k == nil
          k = labels.size
          labels[id] = k
          @groups.push([])
          @right.push(poly[id] || Q_ZERO)
        @groups[k].push(i*@basis.size+j)
        @ids[i*@n+j] = k
        @ids[j*@n+i] = k
        j += 1
      i += 1
    @m = labels.size
    if @m > 36 || @m == @n*(@n+1)/2
      return false
    # Solve in units of the polynomial's rational content. Fractional
    # polynomials and scalar multiples then use the same rounding grids.
    num = 0
    den = 1
    poly.each -> (id, q)
      if labels[id] == nil
        return false
      num = int_gcd(num, q[0])
      den = zmul(den / int_gcd(den, q[1]), q[1])
    if !sign_constraints(poly, strict)
      return false
    @unit = q_make(num, den)
    @target = f64[@m]
    @scale = ~0.0
    @right.each_with_index -> (q, k)
      z = q_div(q, @unit)[0]
      if z.abs > 1099511627776
        return false
      @target[k] = z.to_f
      if z.abs.to_f > @scale
        @scale = z.abs.to_f
    i = 0
    while i < @m
      @target[i] /= @scale
      i += 1
    equations(labels)

  # At a sign point each monomial depends only on its odd exponents.
  # Enumerate a small orbit. Outside the first six axes keep +1.
  -> negative_at?(id, mask)
    mono = @ctx.monos[id]
    flip = false
    i = 0
    while i < mono.size
      bit = @bits[mono[i]]
      if bit != nil && (mask & bit) != 0 && mono[i+1] % 2 != 0
        flip = !flip
      i += 2
    flip

  -> sign_constraints(poly, strict)
    @bits = {}
    count = 1
    @basis.each -> (id)
      mono = @ctx.monos[id]
      i = 0
      while i < mono.size && count < 64
        if @bits[mono[i]] == nil
          @bits[mono[i]] = count
          count *= 2
        i += 2
    @symmetries = u32[0]
    @zeros = []
    mask = 0
    while mask < count
      value = Q_ZERO
      invariant = true
      poly.each -> (id, q)
        if negative_at?(id, mask)
          invariant = false
          value = q_sub(value, q)
        else
          value = q_add(value, q)
      if value[0] < 0 || (strict && value[0] == 0)
        return false
      if invariant && mask != 0
        @symmetries.push(mask)
      if value[0] == 0
        vec = []
        @basis.each -> (id) vec.push(negative_at?(id, mask) ? Q_NEG_ONE : Q_ONE)
        if !@zeros.include?(vec)
          @zeros.push(vec)
      mask += 1
    @boundary = !@zeros.empty?()
    true

  # Each sparse equation is a linear polynomial in upper-triangle
  # entries, with -1 denoting its constant. Store pivot = expression.
  -> pivot(row, pos)
    coeff = row[pos]
    row.delete(pos)
    @rules.push([pos, poly_scale(row, q_div(Q_NEG_ONE, coeff))])
    @fixed[pos] = true

  -> equations(labels)
    size = @basis.size
    @rules = []
    @fixed = {}
    labels.each -> (id, k)
      slots = @groups[k]
      # Average G with S G S for each invariant sign flip S. The PSD
      # cone and polynomial are preserved, but opposite parities decouple.
      if slots.size > 1 && @symmetries.any?(-> (mask) negative_at?(id, mask))
        slots.each -> (slot)
          @rules.push([slot, {}])
          @fixed[slot] = true
        next
      row = {}
      if @right[k][0] != 0
        row[-1] = q_neg(@right[k])
      slots.each -> (pos)
        row[pos] = pos / size == pos % size ? Q_ONE : [2, 1]
      pivot(row, slots[0])
    # At a real zero v' G v = 0 implies G v = 0. Keep these exact
    # linear equations through rounding, including mixed-sign zeros.
    @zeros.each -> (vec)
      i = 0
      while i < @n
        row = {}
        j = 0
        while j < @n
          row[i <= j ? i*size+j : j*size+i] = vec[j]
          j += 1
        @rules.each -> (rule)
          coeff = row[rule[0]]
          if coeff != nil
            row.delete(rule[0])
            poly_add_scaled!(row, rule[1], coeff)
        pos = nil
        row.each -> (id, _q)
          if id >= 0 && (pos == nil || id < pos)
            pos = id
        if pos != nil
          pivot(row, pos)
        elsif !row.empty?()
          return false
        i += 1
    @free = i64[0]
    @groups.each -> (slots)
      slots.each -> (pos)
        if !@fixed[pos]
          @free.push(pos)
    true

  # Round only the free entries. Back-substitution restores every
  # coefficient over Q, including zero coefficients. A zero grid
  # requests small rational denominators that need not be powers of two.
  -> reconstruct(grid, strict)
    # Each active slot is overwritten before the next elimination.
    # A homogeneous polynomial leaves the constant row and column zero.
    size = @basis.size
    @free.each -> (pos)
      x = @gram[(pos / size)*@n + pos % size] * @scale
      if grid == 0
        q = small_rational_weight(x)
        if q == nil
          return nil
      else
        scaled = x * grid.to_f
        if !(scaled.abs <= ~4503599627370496.0)
          return nil
        q = q_make(scaled.round, grid)
      @matrix[pos] = q_mul(q, @unit)
    finish_matrix(strict)

  # For explicit sums of squares, a feasible Gram matrix can have
  # too many rows. Try small integral values in content units on the
  # reduced affine space before accepting a larger decomposition.
  -> small_factors(poly, limit)
    if !prepare(poly, false) || @free.size > 4
      return nil
    @matrix = Array.new(@basis.size*@basis.size, Q_ZERO)
    @budget = [2048]
    choices = [0, 1, -1, 2, -2]
    code = 0
    while code < 128 && @budget[0] > 0
      n = code
      @free.each -> (pos)
        @matrix[pos] = q_mul(@unit, [choices[n % 5], 1])
        n /= 5
      if n != 0
        break
      rows = finish_matrix(false)
      if rows != nil && rows.size <= limit
        return rows
      code += 1
    nil

  -> finish_matrix(strict)
    i = @rules.size - 1
    while i >= 0
      rule = @rules[i]
      value = Q_ZERO
      rule[1].each -> (id, c)
        value = q_add(value, id == -1 ? c : q_mul(@matrix[id], c))
      @matrix[rule[0]] = value
      i -= 1
    @certificate.factor(@matrix, @basis, strict, @budget)

  -> solve_step(damping)
    gram_normal(@n, @m, @ids, @gram, @error, damping, @a, @b)
    if @lapack
      begin
        return lapack_solve(@a, @b, @m) == 0
      rescue unavailable
        @lapack = false
        gram_normal(@n, @m, @ids, @gram, @error, damping, @a, @b)
    gram_solve_portable(@a, @b, @m) == 0

  -> attempt(rank, start, strict, margin = ~0.0)
    if @budget[0] <= 0
      return nil
    seed = start + 1
    i = 0
    while i < @n
      j = 0
      while j < rank
        if rank == @n
          @l[i*rank+j] = i == j ? ~0.5 : ~0.0
        else
          # A local Park-Miller sequence gives reproducible low-rank starts.
          seed = (48271 * seed) % 2147483647
          @l[i*rank+j] = seed.to_f / ~2147483647.0 - ~0.5
        j += 1
      i += 1
    loss = gram_residual(@n, rank, @m, @ids, @target, @l, @gram, @error, margin)
    # Damped Gauss-Newton. Accept only residual decreases. The tolerances
    # decide when to try rational reconstruction, never when to prove.
    damping = ~0.01
    steps = 0
    while steps < 40 && loss > ~1.0e-24
      if !solve_step(damping)
        return nil
      gram_step(@n, rank, @ids, @l, @b, @trial)
      next_loss = gram_residual(@n, rank, @m, @ids, @target, @trial, @next_gram, @next_error, margin)
      if next_loss < loss
        @l, @trial = @trial, @l
        @gram, @next_gram = @next_gram, @gram
        @error, @next_error = @next_error, @error
        loss = next_loss
        if damping > ~1.0e-14
          damping *= ~0.25
      else
        damping *= ~8.0
      steps += 1
    if !(loss < ~1.0e-8)
      return nil
    i = 0
    while i < @n
      @gram[i*@n+i] += margin
      i += 1
    grids = rank < @n ? [1, 0, 16] : [1, 0, 16, 256, 65536, 16777216]
    grids.each -> (grid)
      result = reconstruct(grid, strict)
      if result != nil
        return result
    nil

  # For a homogeneous form plus a positive constant, the constant
  # already supplies the entire strict margin. Keeping it out of the
  # search also avoids introducing all of its lower-degree midpoints.
  -> homogeneous_terms?(poly)
    degree = nil
    poly.each -> (id, _q)
      if id != 0
        mono = @ctx.monos[id]
        total = 0
        i = 1
        while i < mono.size
          total += mono[i]
          i += 2
        if degree != nil && degree != total
          return false
        degree = total
    true

  -> find(poly, strict)
    if @searches == 0
      return nil
    if poly[0] != nil && poly[0][0] > 0 && homogeneous_terms?(poly)
      poly = poly_add(poly, poly_const(q_neg(poly[0])))
      strict = false
    if !prepare(poly, strict)
      return nil
    # Keep a separate cap on exact elimination across rounding retries.
    @searches -= 1
    @matrix = Array.new(@basis.size*@basis.size, Q_ZERO)
    @budget = [2048]
    if @free.empty?()
      return reconstruct(1, strict)
    @l = f64[@n*@n]
    @trial = f64[@n*@n]
    @gram = f64[@n*@n]
    @next_gram = f64[@n*@n]
    @error = f64[@m]
    @next_error = f64[@m]
    @a = f64[@m*@m]
    @b = f64[@m]
    # Prefer a small positive eigenvalue margin to make rounding stable.
    # A known zero forces singularity, so omit the shift in that case.
    if !@boundary
      interior = attempt(@n, 0, strict, ~1.0e-6)
      if interior != nil
        return interior
    result = attempt(@n, 0, strict)
    if result != nil
      return result
    # On the boundary a high-rank solution may be exceptionally hard to
    # round. Search for a simpler point on a low-rank face instead.
    start = 0
    while start < 6
      rank = 2
      while rank <= 3 && rank < @n
        result = attempt(rank, start, strict)
        if result != nil
          return result
        rank += 1
      start += 1
    nil
