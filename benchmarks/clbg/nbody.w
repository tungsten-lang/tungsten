# Benchmarks Game n-body: five bodies, symplectic Euler, one thread. The same
# algorithm, data layout and statement order as Blood's clbg-kernels/nbody and
# its C twin: seven f64[5] arrays, held in locals across the step loop.
-> offset_momentum(vx, vy, vz, mass, solar_mass) (f64[] f64[] f64[] f64[] f64) i64
  px = ~0.0 ## f64
  py = ~0.0 ## f64
  pz = ~0.0 ## f64
  i = 0 ## i64
  while i < 5
    px += vx[i] * mass[i]
    py += vy[i] * mass[i]
    pz += vz[i] * mass[i]
    i += 1
  vx[0] = ~0.0 - px / solar_mass
  vy[0] = ~0.0 - py / solar_mass
  vz[0] = ~0.0 - pz / solar_mass
  0

-> energy(x, y, z, vx, vy, vz, mass) (f64[] f64[] f64[] f64[] f64[] f64[] f64[]) f64
  e = ~0.0 ## f64
  i = 0 ## i64
  while i < 5
    e += ~0.5 * mass[i] * (vx[i] * vx[i] + vy[i] * vy[i] + vz[i] * vz[i])
    j = i + 1 ## i64
    while j < 5
      dx = x[i] - x[j] ## f64
      dy = y[i] - y[j] ## f64
      dz = z[i] - z[j] ## f64
      dist = (dx * dx + dy * dy + dz * dz).sqrt ## f64
      e -= (mass[i] * mass[j]) / dist
      j += 1
    i += 1
  e

-> advance_steps(sx, sy, sz, svx, svy, svz, smass, n, dt) (f64[] f64[] f64[] f64[] f64[] f64[] f64[] i64 f64) i64
  x = f64[5]
  y = f64[5]
  z = f64[5]
  vx = f64[5]
  vy = f64[5]
  vz = f64[5]
  mass = f64[5]
  i = 0 ## i64
  while i < 5
    x[i] = sx[i]
    y[i] = sy[i]
    z[i] = sz[i]
    vx[i] = svx[i]
    vy[i] = svy[i]
    vz[i] = svz[i]
    mass[i] = smass[i]
    i += 1
  step = 0 ## i64
  while step < n
    i = 0
    while i < 5
      xi = x[i] ## f64
      yi = y[i] ## f64
      zi = z[i] ## f64
      mi = mass[i] ## f64
      j = i + 1 ## i64
      while j < 5
        dx = xi - x[j] ## f64
        dy = yi - y[j] ## f64
        dz = zi - z[j] ## f64
        dsquared = dx * dx + dy * dy + dz * dz ## f64
        distance = dsquared.sqrt ## f64
        mag = dt / (dsquared * distance) ## f64
        mjm = mass[j] * mag ## f64
        mim = mi * mag ## f64
        vx[i] -= dx * mjm
        vy[i] -= dy * mjm
        vz[i] -= dz * mjm
        vx[j] += dx * mim
        vy[j] += dy * mim
        vz[j] += dz * mim
        j += 1
      i += 1
    i = 0
    while i < 5
      x[i] += dt * vx[i]
      y[i] += dt * vy[i]
      z[i] += dt * vz[i]
      i += 1
    step += 1
  i = 0
  while i < 5
    sx[i] = x[i]
    sy[i] = y[i]
    sz[i] = z[i]
    svx[i] = vx[i]
    svy[i] = vy[i]
    svz[i] = vz[i]
    i += 1
  0

# x with nine decimals, as C's "%.9f" prints it.
-> fixed9(x) (f64)
  s = x.round(9).to_s
  s += "." if s.index(".") == nil
  s += "0" while s.size - s.index(".") < 10
  s

pi = ~3.141592653589793
solar_mass = ~4.0 * pi * pi
year = ~365.24
x = [~0.0, ~4.84143144246472090e+00, ~8.34336671824457987e+00, ~1.28943695621391310e+01, ~1.53796971148509165e+01] ## f64[]
y = [~0.0, ~-1.16032004402742839e+00, ~4.12479856412430479e+00, ~-1.51111514016986312e+01, ~-2.59193146099879641e+01] ## f64[]
z = [~0.0, ~-1.03622044471123109e-01, ~-4.03523417114321381e-01, ~-2.23307578892655734e-01, ~1.79258772950371181e-01] ## f64[]
vx = [~0.0, ~1.66007664274403694e-03 * year, ~-2.76742510726862411e-03 * year, ~2.96460137564761618e-03 * year, ~2.68067772490389322e-03 * year] ## f64[]
vy = [~0.0, ~7.69901118419740425e-03 * year, ~4.99852801234917238e-03 * year, ~2.37847173959480950e-03 * year, ~1.62824170038242295e-03 * year] ## f64[]
vz = [~0.0, ~-6.90460016972063023e-05 * year, ~2.30417297573763929e-05 * year, ~-2.96589568540237556e-05 * year, ~-9.51592254519715870e-05 * year] ## f64[]
mass = [solar_mass, ~9.54791938424326609e-04 * solar_mass, ~2.85885980666130812e-04 * solar_mass, ~4.36624404335156298e-05 * solar_mass, ~5.15138902046611451e-05 * solar_mass] ## f64[]

n = (ARGV.size > 0 ? ARGV[0].to_i : 5000000) ## i64
offset_momentum(vx, vy, vz, mass, solar_mass)
<< fixed9(energy(x, y, z, vx, vy, vz, mass))
advance_steps(x, y, z, vx, vy, vz, mass, n, ~0.01)
<< fixed9(energy(x, y, z, vx, vy, vz, mass))
