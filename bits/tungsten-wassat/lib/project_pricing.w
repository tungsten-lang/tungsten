# Find useful charges for simultaneous jobs by solving a fractional
# packing relaxation. Only the rounded nonnegative charges leave this
# file. Their actual attainable ceiling is recomputed with integers.
#
# Maximize sum(y_i) - u*budget1 - v*budget2, all variables nonnegative.
# For each mode z of job i:
#   y_i <= duration_z * price_z + u*cost1_z + v*cost2_z.
# For every feasible active set P: sum(price_z, z in P) <= 1.
#
# Start with singleton bounds and add a violated pattern at each optimum.
# Rows store basic = rhs - coefficients * nonbasic. Row 0 is the
# objective. Use primal pivots initially and dual pivots to repair a
# newly added inequality. Degeneracy or a numerical failure can only
# spoil the heuristic, never license a cut.
-> wassat_project_pivot(a, cols, basic, rows, d, r, c) (f64[] i64[] i64[] i64 i64 i64 i64) i64
  stride = d+1 ## i64
  p = stride*r ## i64
  inv = ~1.0 / a[p+c] ## f64
  a[p+c] = ~1.0
  j = 0 ## i64
  while j <= d
    a[p+j] *= inv
    j += 1
  i = 0 ## i64
  while i <= rows
    off = stride*i ## i64
    factor = a[off+c] ## f64
    if i != r && factor != ~0.0
      a[off+c] = ~0.0
      j = 0
      while j <= d
        a[off+j] -= factor * a[p+j]
        j += 1
    i += 1
  tmp = cols[c] ## i64
  cols[c] = basic[r]
  basic[r] = tmp
  0

-> wassat_project_separate(patterns, count, weights) (i64[] i64 f64[]) i64
  best = ~1.0000001 ## f64
  worst = 0 ## i64
  i = 1 ## i64
  while i < count
    bits = patterns[i] ## i64
    sum = ~0.0 ## f64
    while bits != 0
      shift = ctz(bits) & -2 ## i64
      mode = (bits >> shift) & 3 ## i64
      bits ^= mode << shift
      sum += weights[3*(shift >> 1)+mode-1]
    if sum > best
      best = sum
      worst = patterns[i]
    i += 1
  worst

-> wassat_project_dual(jobs, work, patterns, result) (i64[] i64[] i64[] i64[]) bool
  n = work[0] ## i64
  modes = 3*n ## i64
  d = 4*n+2 ## i64
  stride = d+1 ## i64
  a = f64[1024*stride]
  cols = i64[d]
  basic = i64[1024]
  pos = i64[d]
  weights = f64[d]
  j = 0 ## i64
  while j < d
    cols[j] = j
    a[j] = -~1.0 if j >= modes && j < 4*n
    j += 1
  a[d-2] = work[4] ## f64
  a[d-1] = work[5] ## f64
  rows = 0 ## i64
  z = 0 ## i64
  while z < modes
    p = 24*(z/3)+9+5*(z%3) ## i64
    rows += 1
    basic[rows] = d+rows
    off = rows*stride ## i64
    a[off+z] = -jobs[p] ## f64
    a[off+modes+z/3] = ~1.0
    a[off+d-2] = -jobs[p+3] ## f64
    a[off+d-1] = -jobs[p+4] ## f64
    rows += 1
    basic[rows] = d+rows
    a[rows*stride+z] = ~1.0
    a[rows*stride+d] = ~1.0
    z += 1
  tol = ~0.00000001 ## f64
  step = 0 ## i64
  while step < 10000 && rows < 1023
    return false if clock_ms() >= work[10]
    step += 1
    r = 0 ## i64
    i = 1 ## i64
    while i <= rows
      if a[i*stride+d] < -tol && (r == 0 || a[i*stride+d] < a[r*stride+d])
        r = i
      i += 1
    c = -1 ## i64
    best = ~1000000000.0 ## f64
    if r != 0
      j = 0
      while j < d
        v = a[r*stride+j] ## f64
        if v < -tol
          ratio = -a[j] / v ## f64
          if ratio < best
            best = ratio
            c = j
        j += 1
      return false if c < 0
    else
      j = 0
      while j < d
        c = j if a[j] < -tol && (c < 0 || a[j] < a[c])
        j += 1
      if c >= 0
        i = 1
        while i <= rows
          v = a[i*stride+c] ## f64
          if v > tol
            ratio = a[i*stride+d] / v ## f64
            if ratio < best
              best = ratio
              r = i
          i += 1
        return false if r == 0
    if c >= 0
      z = wassat_project_pivot(a, cols, basic, rows, d, r, c)
      next

    j = 0
    while j < d
      weights[j] = ~0.0
      pos[cols[j]] = -1-j if cols[j] < d
      j += 1
    i = 1
    while i <= rows
      if basic[i] < d
        pos[basic[i]] = i
        weights[basic[i]] = a[i*stride+d]
      i += 1
    bits = wassat_project_separate(patterns, work[17], weights) ## i64
    if bits == 0
      j = 0
      while j < modes+2
        v = weights[j < modes ? j : j+n] ## f64
        return false unless v >= -tol && v < ~1000.0
        result[j] = (v * ~100000.0 + ~0.5) ## i64
        j += 1
      return true
    rows += 1
    basic[rows] = d+rows
    off = rows*stride
    a[off+d] = ~1.0
    while bits != 0
      shift = ctz(bits) & -2 ## i64
      mode = (bits >> shift) & 3 ## i64
      bits ^= mode << shift
      row = pos[3*(shift >> 1)+mode-1] ## i64
      if row < 0
        a[off-1-row] += ~1.0
      else
        j = 0
        while j <= d
          a[off+j] -= a[row*stride+j]
          j += 1
  false

-> wassat_project_ceiling(patterns, count, charges) (i64[] i64 i64[]) i64
  cap = 0 ## i64
  i = 1 ## i64
  while i < count
    bits = patterns[i] ## i64
    sum = 0 ## i64
    while bits != 0
      shift = ctz(bits) & -2 ## i64
      mode = (bits >> shift) & 3 ## i64
      bits ^= mode << shift
      sum += charges[3*(shift >> 1)+mode-1]
    cap = sum if sum > cap
    i += 1
  cap
