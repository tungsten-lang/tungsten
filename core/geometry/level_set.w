# Zero sets of sampled functions on a rectangular grid, measured by marching squares.
#
# Samples u[j*nx + i] sit at (i*hx, j*hy). On each cell the zero set is approximated by segments joining the edge crossings
# found by linear interpolation along the cell edges. A cell with four crossings is a saddle; its two segments are paired by
# the asymptotic decider: the bilinear interpolant
#
#   f(x, y) = a(1 - x)(1 - y) + b x(1 - y) + c x y + d(1 - x) y      (a, b, c, d at the corners (0,0), (1,0), (1,1), (0,1))
#
# has the saddle value (ac - bd)/(a - b + c - d). If it has the sign of a, the a and c regions meet through the cell and the
# segments cut off the b and d corners; otherwise they cut off a and c. The length converges at second order in the spacing
# for a smooth function with a regular zero set.
#
# `LevelSet.length(u, nx, ny, hx, hy, periodic)`: Euclidean length. With `periodic` the grid wraps (nx*ny cells, a function
# sampled on a torus); without it there are (nx - 1)(ny - 1) cells.
# `LevelSet.conformal_length(u, w, nx, ny, hx, hy, periodic)`: length in the metric w (dx² + dy²), w sampled like u and taken
# as the mean of the four corners on each cell: the nodal length of a function on a surface in isothermal coordinates.
# `LevelSet.cell_length(a, b, c, d, hx, hy)`: one cell.

+ LevelSet
  -> .cell_length(a, b, c, d, hx, hy)
    xs = []
    ys = []
    if (a < 0.0) != (b < 0.0)
      xs.push(a / (a - b))
      ys.push(0.0)
    if (b < 0.0) != (c < 0.0)
      xs.push(1.0)
      ys.push(b / (b - c))
    if (d < 0.0) != (c < 0.0)
      xs.push(d / (d - c))
      ys.push(1.0)
    if (a < 0.0) != (d < 0.0)
      xs.push(0.0)
      ys.push(a / (a - d))
    n = xs.size
    if n == 2
      return LevelSet.seg(xs[0], ys[0], xs[1], ys[1], hx, hy)
    if n == 4
      # crossings in the order bottom, right, top, left
      den = a - b + c - d
      sv = 0.0
      if den != 0.0
        sv = (a * c - b * d) / den
      else
        sv = (a + b + c + d) / 4.0
      if (sv < 0.0) == (a < 0.0)
        return LevelSet.seg(xs[0], ys[0], xs[1], ys[1], hx, hy) + LevelSet.seg(xs[2], ys[2], xs[3], ys[3], hx, hy)
      return LevelSet.seg(xs[0], ys[0], xs[3], ys[3], hx, hy) + LevelSet.seg(xs[1], ys[1], xs[2], ys[2], hx, hy)
    0.0

  -> .seg(x0, y0, x1, y1, hx, hy)
    dx = (x1 - x0) * hx
    dy = (y1 - y0) * hy
    Math.sqrt(dx * dx + dy * dy)

  -> .length(u, nx, ny, hx, hy, periodic)
    LevelSet.conformal_length(u, nil, nx, ny, hx, hy, periodic)

  -> .conformal_length(u, w, nx, ny, hx, hy, periodic)
    raise "LevelSet: need nx*ny samples" if u.size < nx * ny
    raise "LevelSet: weights need nx*ny samples" if w != nil && w.size < nx * ny
    mi = nx - 1
    mj = ny - 1
    if periodic
      mi = nx
      mj = ny
    total = 0.0
    j = 0
    while j < mj
      j1 = (j + 1) % ny
      i = 0
      while i < mi
        i1 = (i + 1) % nx
        a = u[j * nx + i]
        b = u[j * nx + i1]
        c = u[j1 * nx + i1]
        d = u[j1 * nx + i]
        len = LevelSet.cell_length(a, b, c, d, hx, hy)
        if len > 0.0 && w != nil
          len = len * Math.sqrt((w[j * nx + i] + w[j * nx + i1] + w[j1 * nx + i1] + w[j1 * nx + i]) / 4.0)
        total = total + len
        i += 1
      j += 1
    total
