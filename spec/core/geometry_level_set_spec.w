# Zero-set length by marching squares (core/geometry/level_set.w).
#   bin/tungsten run spec/core/geometry_level_set_spec.w

use core/geometry/level_set

-> ls_check(name, condition)
  raise "FAIL " + name if !condition
  << "PASS " + name

-> sample(nx, ny, hx, hy, x0, y0, f)
  u = []
  j = 0
  while j < ny
    i = 0
    while i < nx
      u.push(f.call(x0 + i * hx, y0 + j * hy))
      i += 1
    j += 1
  u

pi = 4.0 * Math.atan(1.0)

# A single cell: a straight crossing from the bottom edge to the top edge.
ls_check("cell.vertical", Math.abs(LevelSet.cell_length(-1.0, 1.0, 1.0, -1.0, 1.0, 1.0) - 1.0) < 1.0e-12)
ls_check("cell.empty", LevelSet.cell_length(1.0, 2.0, 3.0, 4.0, 1.0, 1.0) == 0.0)
ls_check("cell.scaled", Math.abs(LevelSet.cell_length(-1.0, 1.0, 1.0, -1.0, 2.0, 3.0) - 3.0) < 1.0e-12)

# A saddle cell (corners 1, -1, 1.1, -1): the saddle value 0.1/4.1 has the sign of a, so the segments cut off the b and d
# corners, total 2·√(0.25 + (1/2.1)²) = 1.3809523 (the other pairing would give 1.4482).
ls_check("cell.saddle_decider", Math.abs(LevelSet.cell_length(1.0, -1.0, 1.1, -1.0, 1.0, 1.0) - 1.3809523) < 1.0e-6)

# A circle of radius 0.6 in [-1, 1]²: length 2π·0.6, second-order convergence.
n = 201
h = 2.0 / (n - 1)
circ = sample(n, n, h, h, -1.0, -1.0, ->(x, y) x * x + y * y - 0.36)
lc = LevelSet.length(circ, n, n, h, h, false)
ls_check("circle.length", Math.abs(lc - 2.0 * pi * 0.6) < 2.0e-3)
n2 = 401
h2 = 2.0 / (n2 - 1)
circ2 = sample(n2, n2, h2, h2, -1.0, -1.0, ->(x, y) x * x + y * y - 0.36)
lc2 = LevelSet.length(circ2, n2, n2, h2, h2, false)
ls_check("circle.converges", Math.abs(lc2 - 2.0 * pi * 0.6) < Math.abs(lc - 2.0 * pi * 0.6))

# cos x + cos y on the torus [0, 2π)²: the zero set is the two diagonals x ± y = π, total length 4π√2; the grid is offset so
# that no sample is exactly zero, and every saddle cell is decided.
m = 64
hp = 2.0 * pi / m
tor = sample(m, m, hp, hp, 0.013, 0.007, ->(x, y) Math.cos(x) + Math.cos(y))
lt = LevelSet.length(tor, m, m, hp, hp, true)
ls_check("torus.diagonals", Math.abs(lt - 4.0 * pi * Math.sqrt(2.0)) < 0.05)

# A conformal weight w = 4 doubles every length.
w = []
k = 0
while k < m * m
  w.push(4.0)
  k += 1
lw = LevelSet.conformal_length(tor, w, m, m, hp, hp, true)
ls_check("conformal.double", Math.abs(lw - 2.0 * lt) < 1.0e-9)

# sin(3x) on the torus: six vertical lines of length 2π.
sx = sample(m, m, hp, hp, 0.01, 0.0, ->(x, y) Math.sin(3.0 * x))
ls_check("torus.lines", Math.abs(LevelSet.length(sx, m, m, hp, hp, true) - 12.0 * pi) < 1.0e-9)
