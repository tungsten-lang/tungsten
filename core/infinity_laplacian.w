# Monotone infinity-Laplacian / tug-of-war numerical primitives, exact Aronsson
# 2n-petal homogeneous viscosity solutions, and 1D quadratic parabolic envelopes
# (Evans–Savin / Crandall–Evans–Gariepy / Oberman wide-stencil scheme).
#
# All floating-point routines are numerical approximations / evaluators, not
# formal proofs; see `prelude/infinity_harmonic.sat` for kernel-checked cores.

+ InfinityLaplacian
  # Monotone Oberman slope-balance update at one node:
  # solves max_i (u_i - v) / d_i = max_j (v - u_j) / d_j via bracketed Newton
  # iteration on the active steepest-ascent / steepest-descent pair.
  # Equivalent to v = max_i min_j (d_j u_i + d_i u_j) / (d_i + d_j).
  -> .slope_balance(values, distances, max_iters = 60, tol = ~1.0e-14)
    n = values.size
    if n == 0 || distances.size != n
      raise "slope_balance requires nonempty values and distances of equal length"
    lo = values[0] + ~0.0
    hi = lo
    i = 0
    while i < n
      u = values[i] + ~0.0
      d = distances[i] + ~0.0
      if d <= ~0.0
        raise "slope_balance distances must be strictly positive"
      lo = u if u < lo
      hi = u if u > hi
      i += 1
    return lo if (hi - lo) <= tol
    v = ~0.5 * (lo + hi)
    it = 0
    while it < max_iters
      asc_max = ~-1.0e300
      asc_idx = 0
      desc_max = ~-1.0e300
      desc_idx = 0
      k = 0
      while k < n
        uk = values[k] + ~0.0
        dk = distances[k] + ~0.0
        a = (uk - v) / dk
        if a > asc_max
          asc_max = a
          asc_idx = k
        b = (v - uk) / dk
        if b > desc_max
          desc_max = b
          desc_idx = k
        k += 1
      gap = asc_max - desc_max
      return v if Math.abs(gap) <= tol
      if gap > ~0.0
        lo = v
      else
        hi = v
      da = distances[asc_idx] + ~0.0
      db = distances[desc_idx] + ~0.0
      ua = values[asc_idx] + ~0.0
      ub = values[desc_idx] + ~0.0
      v_next = (db * ua + da * ub) / (da + db)
      if v_next <= lo || v_next >= hi
        v_next = ~0.5 * (lo + hi)
      return v_next if Math.abs(v_next - v) <= tol
      v = v_next
      it += 1
    v

  # Exact homogeneity exponent k_m = m^2 / (2m - 1) for Aronsson's 2m-petal family (m > 1).
  -> .aronsson_exponent(m)
    mf = m + ~0.0
    if mf <= ~1.0
      raise "aronsson_exponent requires m > 1"
    (mf * mf) / (~2.0 * mf - ~1.0)

  # Exact maximum gradient norm on B_{1/2} for Aronsson's normalized 2m-petal solution
  # (osc_{B_1} u_m = 2 for integer m >= 2):
  #   G_m = k_m * (m / (2 (m - 1)))^{k_m - 1}.
  -> .aronsson_max_grad_half(m)
    mf = m + ~0.0
    k = InfinityLaplacian.aronsson_exponent(mf)
    k * Math.pow(mf / (~2.0 * (mf - ~1.0)), k - ~1.0)

  # Parametric angle map theta_m(g) = atan(g) - ((m - 1)/m) atan((m/(m - 1)) g) on g >= 0.
  -> .aronsson_theta(m, g)
    mf = m + ~0.0
    if mf <= ~1.0
      raise "aronsson_theta requires m > 1"
    r = mf / (mf - ~1.0)
    gf = g + ~0.0
    Math.atan(gf) - (~1.0 / r) * Math.atan(r * gf)

  # Invert theta_m(g) = th on th in [0, pi / (2m)) by bisection in atan(g).
  -> .aronsson_g_of_theta(m, th)
    pi = ~3.14159265358979323846
    mf = m + ~0.0
    half_sector = pi / (~2.0 * mf)
    if th <= ~0.0
      return ~0.0
    if th >= half_sector - ~1.0e-14
      return ~1.0e14
    lo = ~0.0
    hi = ~0.5 * pi - ~1.0e-15
    it = 0
    while it < 80
      mid = ~0.5 * (lo + hi)
      g = Math.tan(mid)
      if InfinityLaplacian.aronsson_theta(mf, g) < th
        lo = mid
      else
        hi = mid
      it += 1
    Math.tan(~0.5 * (lo + hi))

  # Evaluate [u_n(x, y), ux(x, y), uy(x, y)] for Aronsson's exact 2n-petal viscosity solution
  # (integer n >= 2) with osc_{B_1} u_n = 2 and crest along theta = 0.
  -> .aronsson_petal(n, x, y)
    if n < 2
      raise "aronsson_petal requires integer n >= 2"
    pi = ~3.14159265358979323846
    nf = n + ~0.0
    xf = x + ~0.0
    yf = y + ~0.0
    r = Math.sqrt(xf * xf + yf * yf)
    if r < ~1.0e-15
      return [~0.0, ~0.0, ~0.0]
    k = InfinityLaplacian.aronsson_exponent(nf)
    th = Math.atan2(yf, xf)
    period = ~2.0 * pi / nf
    t = th - (th / period).floor * period
    half = pi / nf
    dsgn = ~1.0
    if t > half
      t = period - t
      dsgn = ~-1.0
    q = pi / (~2.0 * nf)
    fsgn = ~1.0
    if t > q
      t = half - t
      fsgn = ~-1.0
    ratio = nf / (nf - ~1.0)
    fval = ~0.0
    fpval = ~0.0
    if t >= q - ~1.0e-13
      fval = ~0.0
      fpval = ~0.0 - dsgn * k * Math.pow(ratio, k - ~1.0)
    else
      g = InfinityLaplacian.aronsson_g_of_theta(nf, t)
      g2 = g * g
      raw_f = Math.pow(~1.0 + g2, ~-0.5 * k) * Math.pow(~1.0 + ratio * ratio * g2, ~0.5 * (k - ~1.0))
      fval = fsgn * raw_f
      fpval = ~0.0 - dsgn * k * raw_f * g
    rk = Math.pow(r, k)
    rk1 = Math.pow(r, k - ~1.0)
    ur = k * rk1 * fval
    ut = rk1 * fpval
    ct = xf / r
    st = yf / r
    [rk * fval, ur * ct - ut * st, ur * st + ut * ct]

  # Discrete 1D forward quadratic envelope P_ell f(x_i) = max_j (f_j - (x_j - x_i)^2 / (2 ell))
  # and backward envelope M_ell f(x_i) = min_j (f_j + (x_j - x_i)^2 / (2 ell)).
  -> .parabolic_envelope_plus_1d(xs, vals, ell)
    n = xs.size
    if n == 0 || vals.size != n || ell <= ~0.0
      raise "parabolic_envelope_plus_1d requires equal nonempty arrays and ell > 0"
    inv2l = ~0.5 / (ell + ~0.0)
    out = []
    i = 0
    while i < n
      xi = xs[i] + ~0.0
      best = ~-1.0e300
      j = 0
      while j < n
        dx = (xs[j] + ~0.0) - xi
        cand = (vals[j] + ~0.0) - dx * dx * inv2l
        best = cand if cand > best
        j += 1
      out.push(best)
      i += 1
    out

  -> .parabolic_envelope_minus_1d(xs, vals, ell)
    n = xs.size
    if n == 0 || vals.size != n || ell <= ~0.0
      raise "parabolic_envelope_minus_1d requires equal nonempty arrays and ell > 0"
    inv2l = ~0.5 / (ell + ~0.0)
    out = []
    i = 0
    while i < n
      xi = xs[i] + ~0.0
      best = ~1.0e300
      j = 0
      while j < n
        dx = (xs[j] + ~0.0) - xi
        cand = (vals[j] + ~0.0) + dx * dx * inv2l
        best = cand if cand < best
        j += 1
      out.push(best)
      i += 1
    out

  # Wide-stencil monotone Gauss–Seidel solver for Delta_inf u = 0 on the unit disk B_1 in R^2.
  # Grid spacing h = 2 / (n - 1) on [-1, 1]^2; nodes with x^2 + y^2 >= 1 are fixed by boundary_fn(x, y).
  # Returns [u_flat, sweeps_done, last_max_change].
  -> .solve_disk_2d(n, stencil_radius, boundary_fn, max_sweeps = 600, tol = ~1.0e-9, omega = ~1.4)
    if n < 5 || stencil_radius < 1
      raise "solve_disk_2d requires n >= 5 and stencil_radius >= 1"
    h = ~2.0 / (n - 1)
    # Build stencil offsets
    ox = []
    oy = []
    dl = []
    dy = 0 - stencil_radius
    while dy <= stencil_radius
      dx = 0 - stencil_radius
      while dx <= stencil_radius
        if dx != 0 || dy != 0
          ox.push(dx)
          oy.push(dy)
          dl.push(Math.sqrt((dx * dx + dy * dy) + ~0.0) * h)
        dx += 1
      dy += 1
    ns = ox.size
    tot = n * n
    u = []
    fixed = []
    iy = 0
    while iy < n
      y = ~-1.0 + iy * h
      ix = 0
      while ix < n
        x = ~-1.0 + ix * h
        if x * x + y * y >= ~1.0 - ~1.0e-12
          u.push(boundary_fn.call(x, y) + ~0.0)
          fixed.push(1)
        else
          u.push(~0.0)
          fixed.push(0)
        ix += 1
      iy += 1
    sweep = 0
    last_change = ~1.0
    while sweep < max_sweeps && last_change > tol
      mx = ~0.0
      rev = sweep % 2
      q = 0
      while q < tot
        idx = rev == 0 ? q : (tot - 1 - q)
        if fixed[idx] == 0
          ix = idx % n
          iy = idx / n
          nbr_u = []
          nbr_d = []
          k = 0
          while k < ns
            xx = ix + ox[k]
            yy = iy + oy[k]
            if xx >= 0 && xx < n && yy >= 0 && yy < n
              nbr_u.push(u[yy * n + xx])
              nbr_d.push(dl[k])
            k += 1
          v = InfinityLaplacian.slope_balance(nbr_u, nbr_d)
          ch = Math.abs(v - u[idx])
          mx = ch if ch > mx
          u[idx] = u[idx] + omega * (v - u[idx])
        q += 1
      last_change = mx
      sweep += 1
    [u, sweep, last_change]
