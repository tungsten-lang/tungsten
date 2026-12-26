# A bounded binary32 sum gives a linear inequality with an explicit
# allowance for rounding. Floating point is used only to suggest a
# nonnegative combination. Integer replay below pays for all residual
# coefficients and all quantization errors, even if a pivot was inaccurate.

-> wassat_fp_weights(mat,weights,n) (f64[] i64[] i64) bool
  stride = n+1
  k = 0 ## i64
  while k < n
    p = k
    while p < n && mat[p*stride+k] > -~0.000001 && mat[p*stride+k] < ~0.000001
      p += 1
    return false if p == n
    pivot = mat[p*stride+k] ## f64
    j = k
    while j <= n
      tmp = mat[k*stride+j] ## f64
      mat[k*stride+j] = mat[p*stride+j] / pivot
      if p != k
        mat[p*stride+j] = tmp
      j += 1
    i = 0 ## i64
    while i < n
      if i != k
        f = mat[i*stride+k] ## f64
        j = k
        while j <= n
          mat[i*stride+j] -= f*mat[k*stride+j]
          j += 1
      i += 1
    k += 1
  k = 0
  while k < n
    w = mat[k*stride+n] ## f64
    return false unless w >= ~0.0 && w <= ~1.0
    weights[k] = (w * ~1048576.0 + ~0.5) ## i64
    k += 1
  true

# Matrix entries are truncated toward zero at scale 2^30. In the worst
# case 8 weights of 2^20 multiply entries of magnitude at most 2^31.
# Even 10 times the sum of all seven absolute residuals fits in i64.
-> wassat_fp_margin(matrix,weights,subset,d) (i64[] i64[] i32[] i64) i64
  n = d+1
  total = 0 ## i64
  margin = 0 ## i64
  j = 0 ## i64
  while j < n
    return 0 if weights[j] < 0 || weights[j] > 1048576
    total += weights[j]
    j += 1
  j = 0
  while j < n
    residual = 0 ## i64
    i = 0 ## i64
    while i < n
      residual += matrix[subset[i]*n+j] * weights[i]
      i += 1
    if j == d
      margin += residual
    else
      margin -= 10*residual.abs
    j += 1
  # Per term: 2^-20 for multiplication and 2^-16 for addition.
  # Each truncated coefficient costs at most 10 more scaled units,
  # and the constant costs one.
  margin - total*(d*(1024+16384+10)+1)

-> wassat_fp_scaled(m,shift) (i64 i64) i64
  shift >= 0 ? m << shift : m >> (0-shift)

-> wassat_fp_support(rows,d,certificate = nil)
  n = d+1
  h = rows.size
  return nil if d < 1 || d > 7 || h < n || h > 16
  matrix = i64[n*h]
  i = 0
  while i < h
    row = rows[i]
    orient = row[2] ? 1 : -1
    word = row[1]
    e = (word >> 23) & 255
    return nil if word < 0 || word >= 4294967296 || e < 106 || e > 127
    matrix[i*n+d] = (word >> 31 == 1 ? orient : 0-orient) * wassat_fp_scaled((word & 8388607) | 8388608,e-120)
    seen = 0
    j = 0
    while j < d
      term = row[0][j]
      col = term[0]
      return nil if col < 0 || col >= d || (seen & (1 << col)) != 0
      return nil if term[1] < 8388608 || term[1] >= 16777216 || term[2] < -20 || term[2] > 0
      seen |= 1 << col
      matrix[i*n+col] = (term[3] == 1 ? 0-orient : orient) * wassat_fp_scaled(term[1],6+term[2])
      j += 1
    i += 1
  subset = i32[n]
  weights = i64[n]
  a = f64[n*(n+1)]
  k = 0
  while k < n
    subset[k] = k
    k += 1
  while true
    i = 0
    while i < n
      j = 0
      while j < n
        a[i*(n+1)+j] = i == d ? ~1.0 : (matrix[subset[j]*n+i] ## f64)
        j += 1
      a[i*(n+1)+n] = i == d ? ~1.0 : ~0.0
      i += 1
    if wassat_fp_weights(a,weights,n)
      margin = wassat_fp_margin(matrix,weights,subset,d)
      if margin > 0
        wassat_prof_note("float_bound rows=[subset] weights=[weights] margin=[margin]")
        certificate.push(weights) if certificate != nil
        return subset
    k = n-1
    while k >= 0 && subset[k] == h-n+k
      k -= 1
    return nil if k < 0
    subset[k] += 1
    k += 1
    while k < n
      subset[k] = subset[k-1]+1
      k += 1
  nil
