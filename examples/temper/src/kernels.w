# kernels.w: every GPU program of the Tungsten trailer, written as `@gpu fn`.
# Compiling this file writes kernels.metal beside it; film.w loads that.
#
# p is the shot's parameter buffer (f32):
#   0 width  1 height  2 film time  3 shot time  4.. the shot's own numbers
# hdr is the linear-light picture, four f32 a pixel. Colours are scene-referred: 1.0 is paper white, a hot wire is 20.

# ------------------------------------------------------------------------------------------------ shared helpers

# Tungsten's heat ramp in linear light: cold steel, red, orange, straw, white. t is 0..1 and may run past 1.
## f32: t
## vec3: ret
@gpu fn heat(t)
  x = clamp(t, 0.0, 1.6) ## f32
  r = 0.018 + 2.9 * smoothstep(0.08, 0.62, x) + 3.4 * smoothstep(0.55, 1.15, x) ## f32
  g = 0.022 + 0.62 * smoothstep(0.24, 0.80, x) + 4.2 * smoothstep(0.62, 1.30, x) ## f32
  b = 0.030 + 0.10 * smoothstep(0.45, 0.95, x) + 4.4 * smoothstep(0.85, 1.55, x) ## f32
  return float3(r, g, b)

## f32: x
## f32: y
## f32: ret
@gpu fn hash2(x, y)
  h = fract(x * 0.1031 + y * 0.11369 + 0.137) ## f32
  k = fract(y * 0.0973 + x * 0.12831 + 0.713) ## f32
  s = h * (k + 33.33) + k * (h + 19.19) ## f32
  return fract((h + s) * (k + s) * 13.531)

## f32: x
## f32: y
## f32: ret
@gpu fn vnoise(x, y)
  ix = floor(x) ## f32
  iy = floor(y) ## f32
  fx = x - ix ## f32
  fy = y - iy ## f32
  ux = fx * fx * (3.0 - 2.0 * fx) ## f32
  uy = fy * fy * (3.0 - 2.0 * fy) ## f32
  a = hash2(ix, iy) ## f32
  b = hash2(ix + 1.0, iy) ## f32
  c = hash2(ix, iy + 1.0) ## f32
  d = hash2(ix + 1.0, iy + 1.0) ## f32
  return mix(mix(a, b, ux), mix(c, d, ux), uy)

# ------------------------------------------------------------------------------------------------ the filament

# Distance to a wire wound round the x axis.
## f32: x
## f32: y
## f32: z
## f32: ret
@gpu fn coil(x, y, z)
  sag = 0.10 * x * x ## f32
  yy = y + sag * 0.35 ## f32
  a = atan2(z, yy) / 6.2831853 ## f32
  pitch = 0.30 ## f32
  k = round(x / pitch - a) ## f32
  dx = (x - (k + a) * pitch) * 0.985 ## f32
  dr = sqrt(yy * yy + z * z) - 0.50 ## f32
  return sqrt(dx * dx + dr * dr) - 0.082

# p: 4 heat  5 yaw  6 distance  7 height  8 how far the heat has spread from the middle  9 opacity  10 how far up the frame it sits
## f32[]: hdr
## f32[]: p
@gpu fn filament(hdr, p)
  i = gpu.thread_position_in_grid.x ## i32
  w = p[0] ## f32
  h = p[1] ## f32
  px = i % int(w) ## i32
  py = i / int(w) ## i32
  sx = (float(px) + 0.5 - 0.5 * w) / h ## f32
  sy = (0.5 * h - float(py) - 0.5) / h - p[10] ## f32
  yaw = p[5] ## f32
  ca = cos(yaw) ## f32
  sa = sin(yaw) ## f32
  cp = cos(p[7]) ## f32
  sp = sin(p[7]) ## f32
  dist = p[6] ## f32
  # camera looks at the origin
  dl = normalize(float3(sx, sy, -1.45)) ## vec3
  dy1 = dl.y * cp + dl.z * sp ## f32
  dz1 = dl.z * cp - dl.y * sp ## f32
  dx = dl.x * ca + dz1 * sa ## f32
  dz = dz1 * ca - dl.x * sa ## f32
  dy = dy1 ## f32
  oy = 0.0 - dist * sp * -1.0 ## f32
  oz0 = dist * cp ## f32
  ox = oz0 * sa ## f32
  oz = oz0 * ca ## f32
  t = max(dist - 2.6, 0.2) ## f32
  glow = 0.0 ## f32
  gx = 0.0 ## f32
  hit = 0 ## i32
  n = 0 ## i32
  x = 0.0 ## f32
  y = 0.0 ## f32
  z = 0.0 ## f32
  d = 1.0 ## f32
  while n < 110
    x = ox + dx * t
    y = oy + dy * t
    z = oz + dz * t
    d = coil(x, y, z)
    if d < 0.0012
      hit = 1
      n = 1000
    else
      g = exp(0.0 - d * 7.0) * min(d, 0.12) ## f32
      glow = glow + g
      gx = gx + g * exp(0.0 - x * x / (0.05 + p[8] * p[8] * 9.0))
      t = t + d * 0.62
      if t > dist + 4.5
        n = 1000
    n = n + 1
  spread = exp(0.0 - x * x / (0.05 + p[8] * p[8] * 9.0)) ## f32
  flick = 0.94 + 0.06 * vnoise(x * 9.0 + p[2] * 2.0, p[2] * 5.0) ## f32
  c = float3(0.0, 0.0, 0.0) ## vec3
  if hit == 1
    e = 0.0025 ## f32
    nx = coil(x + e, y, z) - coil(x - e, y, z) ## f32
    ny = coil(x, y + e, z) - coil(x, y - e, z) ## f32
    nz = coil(x, y, z + e) - coil(x, y, z - e) ## f32
    nn = normalize(float3(nx, ny, nz)) ## vec3
    v = float3(0.0 - dx, 0.0 - dy, 0.0 - dz) ## vec3
    r = reflect(float3(dx, dy, dz), nn) ## vec3
    fres = pow(1.0 - clamp(dot(nn, v), 0.0, 1.0), 4.0) ## f32
    # two soft boxes and a floor for the cold metal
    k1 = smoothstep(0.55, 0.98, r.y) ## f32
    k2 = smoothstep(0.80, 0.99, r.x * 0.75 + r.z * 0.45 + 0.25) ## f32
    draw = 0.75 + 0.25 * vnoise(x * 60.0, atan2(z, y) * 3.0) ## f32
    cold = float3(0.55, 0.62, 0.72) * (0.012 + 0.55 * k1 * draw + 0.30 * k2 + 0.35 * fres * (0.3 + 0.7 * step(0.0, r.y))) ## vec3
    q = p[4] * spread * flick ## f32
    # hot metal shines by itself: brightest where it faces us, drawn lines still showing, reflections drowned
    face = 0.16 + 0.84 * pow(clamp(dot(nn, v), 0.0, 1.0), 1.3) ## f32
    mott = 0.70 + 0.30 * draw + 0.16 * (vnoise(x * 14.0, atan2(z, y) * 5.0) - 0.5) ## f32
    hot = heat(q * (0.80 + 0.22 * face)) * (q * q * 3.6 * face * mott) ## vec3
    c = cold * (1.0 - 0.93 * smoothstep(0.04, 0.42, q)) + hot
  qg = p[4] * flick ## f32
  halo = heat(qg * 0.86) * (gx * qg * qg * 0.62) ## vec3
  c = c + halo + float3(0.10, 0.12, 0.15) * glow * 0.02
  vis = p[9] ## f32
  hdr[i * 4] = c.x * vis
  hdr[i * 4 + 1] = c.y * vis
  hdr[i * 4 + 2] = c.z * vis
  hdr[i * 4 + 3] = 1.0

# ------------------------------------------------------------------------------------------------ plain grounds

# A dark ground with a warm pool of light. p: 4 5 the light's place  6 its strength  7 its size  8 cold strength
## f32[]: hdr
## f32[]: p
@gpu fn ground(hdr, p)
  i = gpu.thread_position_in_grid.x ## i32
  w = p[0] ## f32
  h = p[1] ## f32
  px = i % int(w) ## i32
  py = i / int(w) ## i32
  u = (float(px) - p[4] * w) / h ## f32
  v = (float(py) - p[5] * h) / h ## f32
  r2 = (u * u + v * v) / (p[7] * p[7]) ## f32
  x = float(px) / h ## f32
  y = float(py) / h ## f32
  # brushed along x, so a light smears along y: a tall soft streak and a rounder pool under it
  tall = exp(0.0 - (u * u * 2.6 + v * v * 0.30) / (p[7] * p[7])) ## f32
  pool = exp(0.0 - r2) ## f32
  l1 = vnoise(x * 1.7 + 3.0, y * 520.0) ## f32
  l2 = vnoise(x * 5.0 + 40.0, y * 260.0 + 9.0) ## f32
  l3 = vnoise(x * 0.6, y * 38.0) ## f32
  br = 0.40 + 0.75 * l1 * l2 + 0.55 * l3 * l1 ## f32
  m = 0.80 + 0.40 * vnoise(x * 2.2 + p[2] * 0.05, y * 2.2 - p[2] * 0.03) ## f32
  g = (tall * 0.55 + pool * 0.45) * br * m * p[6] ## f32
  sheen = 0.55 + 0.9 * exp(0.0 - v * v * 1.4) ## f32
  c = float3(0.0048, 0.0050, 0.0062) * (p[8] * br * 1.5 * sheen) + float3(0.60, 0.105, 0.016) * g + float3(1.0, 0.42, 0.10) * (g * g * 0.55) ## vec3
  hdr[i * 4] = c.x
  hdr[i * 4 + 1] = c.y
  hdr[i * 4 + 2] = c.z
  hdr[i * 4 + 3] = 1.0

# Sparks rising: added to the picture. p: 10 amount  11 speed  12 heat  13 upward drift (1 up, -1 down)
## f32[]: hdr
## f32[]: p
@gpu fn sparks(hdr, p)
  i = gpu.thread_position_in_grid.x ## i32
  w = p[0] ## f32
  h = p[1] ## f32
  x = (float(i % int(w)) + 0.5) / h ## f32
  y = (float(i / int(w)) + 0.5) / h ## f32
  t = p[2] * p[11] ## f32
  acc = float3(0.0, 0.0, 0.0) ## vec3
  layer = 0 ## i32
  while layer < 5
    fl = float(layer) ## f32
    sc = 5.0 + fl * 3.6 ## f32
    vx = x * sc + 0.35 * sin(y * 2.2 + t * 0.7 + fl) + fl * 17.3 ## f32
    vy = y * sc + p[13] * t * (1.3 + fl * 0.42) + fl * 9.1 ## f32
    cx = floor(vx) ## f32
    cy = floor(vy) ## f32
    oy = -1.0 ## f32
    while oy < 1.5
      ox = -1.0 ## f32
      while ox < 1.5
        qx = cx + ox ## f32
        qy = cy + oy ## f32
        r1 = hash2(qx * 1.7 + fl, qy * 2.3) ## f32
        if r1 < p[10]
          r2 = hash2(qx + 7.7, qy + fl * 3.1) ## f32
          r3 = hash2(qx + 1.3, qy + 5.9) ## f32
          ddx = vx - (qx + 0.2 + 0.6 * r2) ## f32
          ddy = (vy - (qy + 0.2 + 0.6 * r3)) * (0.42 + 0.3 * r1 / max(p[10], 0.001)) ## f32
          d2 = ddx * ddx + ddy * ddy ## f32
          size = 0.00045 + 0.0016 * r3 * r3 ## f32
          tw = 0.55 + 0.45 * sin(t * (5.0 + 9.0 * r2) + r3 * 40.0) ## f32
          a = size / (d2 + size * 0.35) ## f32
          a = a * a * tw * 0.05
          acc = acc + heat(p[12] * (0.55 + 0.6 * r2)) * a
        ox = ox + 1.0
      oy = oy + 1.0
    layer = layer + 1
  hdr[i * 4] = hdr[i * 4] + acc.x
  hdr[i * 4 + 1] = hdr[i * 4 + 1] + acc.y
  hdr[i * 4 + 2] = hdr[i * 4 + 2] + acc.z

# ------------------------------------------------------------------------------------------------ the digit wall

# Every decimal digit of 2^136,279,841 - 1. digits: one byte each; atlas: ten 64 x 96 glyph masks side by side.
# p: 4 5 the centre in cells  6 cells across the frame's height  7 columns  8 rows  9 count  10 a light's row  11 brightness
## u8[]: digits
## u8[]: atlas
## f32[]: hdr
## f32[]: p
@gpu fn digit_wall(digits, atlas, hdr, p)
  i = gpu.thread_position_in_grid.x ## i32
  w = p[0] ## f32
  h = p[1] ## f32
  px = float(i % int(w)) ## f32
  py = float(i / int(w)) ## f32
  scale = p[6] / h ## f32
  aspect = 1.62 ## f32
  acc = float3(0.0, 0.0, 0.0) ## vec3
  cols = int(p[7]) ## i32
  rows = int(p[8]) ## i32
  total = int(p[9]) ## i32
  side = 4 ## i32
  if scale > 0.45
    side = 9
  s = 0 ## i32
  while s < side * side
    # a different place in every pixel, so rows of digits finer than a pixel turn to grain and not to moire
    jx = (float(s % side) + hash2(px + float(s) * 3.7, py + 1.0)) / float(side) ## f32
    jy = (float(s / side) + hash2(px + 9.0, py + float(s) * 5.3)) / float(side) ## f32
    cx = p[4] + (px + jx - 0.5 * w) * scale * aspect ## f32
    cy = p[5] + (py + jy - 0.5 * h) * scale ## f32
    ix = int(floor(cx)) ## i32
    iy = int(floor(cy)) ## i32
    if ix >= 0 && iy >= 0 && ix < cols && iy < rows
      n = iy * cols + ix ## i32
      if n < total
        dg = int(digits[n]) ## i32
        gx = clamp(int((cx - floor(cx)) * 64.0), 0, 63) ## i32
        gy = clamp(int((cy - floor(cy)) * 96.0), 0, 95) ## i32
        m = float(atlas[gy * 640 + dg * 64 + gx]) / 255.0 ## f32
        # each digit has its own temperature; a band of light runs down the wall
        base = 0.30 + 0.052 * float(dg) ## f32
        dr = (cy - p[10]) / (p[6] * 0.16) ## f32
        band = exp(0.0 - dr * dr) ## f32
        acc = acc + heat(base + 0.42 * band) * (m * (0.34 + 2.3 * band))
    s = s + 1
  c = acc * (p[11] / float(side * side)) ## vec3
  hdr[i * 4] = c.x
  hdr[i * 4 + 1] = c.y
  hdr[i * 4 + 2] = c.z
  hdr[i * 4 + 3] = 1.0

# ------------------------------------------------------------------------------------------------ fractals

# p: 4 5 centre  6 width of the view  7 turn  8 iterations
## f32[]: hdr
## f32[]: p
@gpu fn mandelbrot(hdr, p)
  i = gpu.thread_position_in_grid.x ## i32
  w = p[0] ## f32
  h = p[1] ## f32
  px = float(i % int(w)) ## f32
  py = float(i / int(w)) ## f32
  ca = cos(p[7]) ## f32
  sa = sin(p[7]) ## f32
  acc = float3(0.0, 0.0, 0.0) ## vec3
  s = 0 ## i32
  while s < 4
    ox = 0.25 + 0.5 * float(s % 2) ## f32
    oy = 0.25 + 0.5 * float(s / 2) ## f32
    u = (px + ox - 0.5 * w) / w * p[6] ## f32
    v = (py + oy - 0.5 * h) / w * p[6] ## f32
    cr = p[4] + u * ca - v * sa ## f32
    ci = p[5] + u * sa + v * ca ## f32
    zr = 0.0 ## f32
    zi = 0.0 ## f32
    dr = 0.0 ## f32
    di = 0.0 ## f32
    m2 = 0.0 ## f32
    n = 0 ## i32
    lim = int(p[8]) ## i32
    while n < lim && m2 < 400.0
      nd = 2.0 * (zr * dr - zi * di) + 1.0 ## f32
      di = 2.0 * (zr * di + zi * dr)
      dr = nd
      nz = zr * zr - zi * zi + cr ## f32
      zi = 2.0 * zr * zi + ci
      zr = nz
      m2 = zr * zr + zi * zi
      n = n + 1
    if m2 >= 400.0
      sn = float(n) - log2(max(log2(m2) * 0.5, 0.0001)) ## f32
      de = 0.5 * sqrt(m2 / max(dr * dr + di * di, 0.0000001)) * log(m2) ## f32
      edge = clamp(1.0 - de / (p[6] * 0.0013), 0.0, 1.0) ## f32
      near = clamp(1.0 - de / (p[6] * 0.030), 0.0, 1.0) ## f32
      band = 0.5 + 0.5 * sin(log(max(sn, 1.0)) * 7.5 - p[3] * 2.2) ## f32
      vein = 0.5 + 0.5 * sin(sn * 0.33 + p[3] * 3.0) ## f32
      acc = acc + heat(0.14 + 0.34 * band + 0.26 * near) * (0.02 + 0.16 * band * band * band + 0.09 * near * near) + heat(0.48 + 0.42 * vein) * (edge * edge * (0.10 + 0.55 * vein * vein))
    s = s + 1
  hdr[i * 4] = acc.x * 0.25
  hdr[i * 4 + 1] = acc.y * 0.25
  hdr[i * 4 + 2] = acc.z * 0.25
  hdr[i * 4 + 3] = 1.0

# Distance estimate to the quaternion Julia set of c, in the slice w = 0.
## f32: x
## f32: y
## f32: z
## vec4: c
## f32: ret
@gpu fn qdist(x, y, z, c)
  qx = x ## f32
  qy = y ## f32
  qz = z ## f32
  qw = 0.0 ## f32
  dr = 1.0 ## f32
  m2 = qx * qx + qy * qy + qz * qz ## f32
  n = 0 ## i32
  while n < 11 && m2 < 16.0
    dr = 2.0 * sqrt(m2) * dr
    nx = qx * qx - qy * qy - qz * qz - qw * qw + c.x ## f32
    ny = 2.0 * qx * qy + c.y ## f32
    nz = 2.0 * qx * qz + c.z ## f32
    nw = 2.0 * qx * qw + c.w ## f32
    qx = nx
    qy = ny
    qz = nz
    qw = nw
    m2 = qx * qx + qy * qy + qz * qz + qw * qw
    n = n + 1
  r = sqrt(m2) ## f32
  return 0.5 * r * log(max(r, 1.0001)) / dr

# p: 4 yaw  5..8 c
## f32[]: hdr
## f32[]: p
@gpu fn qjulia(hdr, p)
  i = gpu.thread_position_in_grid.x ## i32
  w = p[0] ## f32
  h = p[1] ## f32
  sx = (float(i % int(w)) + 0.5 - 0.5 * w) / h ## f32
  sy = (0.5 * h - float(i / int(w)) - 0.5) / h ## f32
  c = float4(p[5], p[6], p[7], p[8]) ## vec4
  ca = cos(p[4]) ## f32
  sa = sin(p[4]) ## f32
  dl = normalize(float3(sx, sy, -1.55)) ## vec3
  dx = dl.x * ca + dl.z * sa ## f32
  dz = dl.z * ca - dl.x * sa ## f32
  dy = dl.y ## f32
  ox = 3.55 * sa ## f32
  oz = 3.55 * ca ## f32
  oy = 0.0 ## f32
  t = 1.2 ## f32
  n = 0 ## i32
  hit = 0 ## i32
  close = 1.0 ## f32
  steps = 0.0 ## f32
  while n < 130
    d = qdist(ox + dx * t, oy + dy * t, oz + dz * t, c) ## f32
    close = min(close, d)
    if d < 0.0009
      hit = 1
      n = 1000
    else
      t = t + d * 0.9
      steps = steps + 1.0
      if t > 5.6
        n = 1000
    n = n + 1
  col = heat(0.55) * (exp(0.0 - close * 26.0) * 0.10) ## vec3
  if hit == 1
    x = ox + dx * t ## f32
    y = oy + dy * t ## f32
    z = oz + dz * t ## f32
    e = 0.0012 ## f32
    nn = normalize(float3(qdist(x + e, y, z, c) - qdist(x - e, y, z, c), qdist(x, y + e, z, c) - qdist(x, y - e, z, c), qdist(x, y, z + e, c) - qdist(x, y, z - e, c))) ## vec3
    l = normalize(float3(0.55, 0.75, 0.35)) ## vec3
    v = float3(0.0 - dx, 0.0 - dy, 0.0 - dz) ## vec3
    dif = clamp(dot(nn, l), 0.0, 1.0) ## f32
    rim = pow(1.0 - clamp(dot(nn, v), 0.0, 1.0), 2.5) ## f32
    hh = normalize(l + v) ## vec3
    spec = pow(clamp(dot(nn, hh), 0.0, 1.0), 60.0) ## f32
    ao = exp(0.0 - steps * 0.018) ## f32
    core = exp(0.0 - (x * x + y * y + z * z) * 1.9) ## f32
    steel = float3(0.30, 0.34, 0.40) * (0.05 + 0.85 * dif) * ao ## vec3
    col = steel + float3(1.0, 0.95, 0.88) * (spec * 1.6 * ao) + heat(0.62) * (rim * 0.42) + heat(0.92) * (core * core * (1.0 - ao) * 2.2)
  hdr[i * 4] = col.x
  hdr[i * 4 + 1] = col.y
  hdr[i * 4 + 2] = col.z
  hdr[i * 4 + 3] = 1.0

# ------------------------------------------------------------------------------------------------ points: attractors, galaxies

# Fades the point grid between frames. p: 4 how much is kept (0..1)
## i32[]: grid
## f32[]: p
@gpu fn grid_fade(grid, p)
  i = gpu.thread_position_in_grid.x ## i32
  grid[i] = int(float(grid[i]) * p[4])

# A million starting points a thousandth apart, each following the Lorenz equations.
# state: x y z a point. p: 5 yaw  6 zoom  7 dt  8 steps a frame  9 reset (1 seeds the points)
## f32[]: state
## i32[]: grid
## f32[]: p
@gpu fn lorenz(state, grid, p)
  i = gpu.thread_position_in_grid.x ## i32
  fi = float(i) ## f32
  if p[9] > 0.5
    state[i * 3] = 0.6 + 0.001 * hash2(fi, 1.7)
    state[i * 3 + 1] = 0.4 + 0.001 * hash2(fi, 5.1)
    state[i * 3 + 2] = 14.0 + 0.001 * hash2(fi, 9.3)
  x = state[i * 3] ## f32
  y = state[i * 3 + 1] ## f32
  z = state[i * 3 + 2] ## f32
  dt = p[7] ## f32
  ca = cos(p[5]) ## f32
  sa = sin(p[5]) ## f32
  w = p[0] ## f32
  h = p[1] ## f32
  n = 0 ## i32
  while n < int(p[8])
    ax = 10.0 * (y - x) ## f32
    ay = x * (28.0 - z) - y ## f32
    az = x * y - 2.6666667 * z ## f32
    mx = x + 0.5 * dt * ax ## f32
    my = y + 0.5 * dt * ay ## f32
    mz = z + 0.5 * dt * az ## f32
    x = x + dt * 10.0 * (my - mx)
    y = y + dt * (mx * (28.0 - mz) - my)
    z = z + dt * (mx * my - 2.6666667 * mz)
    u = x * ca + y * sa ## f32
    q = y * ca - x * sa ## f32
    per = 62.0 / (62.0 + q) ## f32
    gx = int(0.5 * w + u * per * p[6] * h) ## i32
    gy = int(0.5 * h - (z - 25.0) * per * p[6] * h) ## i32
    if gx >= 0 && gy >= 0 && gx < int(w) && gy < int(h)
      gpu.atomic_fetch_add_i32(grid, gy * int(w) + gx, 64)
    n = n + 1
  state[i * 3] = x
  state[i * 3 + 1] = y
  state[i * 3 + 2] = z

# The point grid as light. p: 5 density that reads as white  6 warmth  7 gain
## i32[]: grid
## f32[]: hdr
## f32[]: p
@gpu fn grid_show(grid, hdr, p)
  i = gpu.thread_position_in_grid.x ## i32
  v = log(1.0 + float(grid[i]) / 64.0) / log(1.0 + p[5]) ## f32
  c = heat(p[6] * v) * (v * v * p[7]) + float3(0.0030, 0.0032, 0.0042) ## vec3
  hdr[i * 4] = c.x
  hdr[i * 4 + 1] = c.y
  hdr[i * 4 + 2] = c.z
  hdr[i * 4 + 3] = 1.0

# Gravity between every pair of bodies. pos: x y z mass, vel: x y z heat. p: 4 bodies  5 dt  6 softening
## f32[]: pos
## f32[]: vel
## f32[]: p
@gpu fn gravity(pos, vel, p)
  i = gpu.thread_position_in_grid.x ## i32
  n = int(p[4]) ## i32
  x = pos[i * 4] ## f32
  y = pos[i * 4 + 1] ## f32
  z = pos[i * 4 + 2] ## f32
  ax = 0.0 ## f32
  ay = 0.0 ## f32
  az = 0.0 ## f32
  e2 = p[6] * p[6] ## f32
  j = 0 ## i32
  while j < n
    dx = pos[j * 4] - x ## f32
    dy = pos[j * 4 + 1] - y ## f32
    dz = pos[j * 4 + 2] - z ## f32
    r2 = dx * dx + dy * dy + dz * dz + e2 ## f32
    ir = rsqrt(r2) ## f32
    f = pos[j * 4 + 3] * ir * ir * ir ## f32
    ax = ax + dx * f
    ay = ay + dy * f
    az = az + dz * f
    j = j + 1
  dt = p[5] ## f32
  vel[i * 4] = vel[i * 4] + ax * dt
  vel[i * 4 + 1] = vel[i * 4 + 1] + ay * dt
  vel[i * 4 + 2] = vel[i * 4 + 2] + az * dt

## f32[]: pos
## f32[]: vel
## i32[]: grid
## f32[]: p
@gpu fn drift(pos, vel, grid, p)
  i = gpu.thread_position_in_grid.x ## i32
  dt = p[5] ## f32
  x0 = pos[i * 4] ## f32
  y0 = pos[i * 4 + 1] ## f32
  z0 = pos[i * 4 + 2] ## f32
  x = x0 + vel[i * 4] * dt ## f32
  y = y0 + vel[i * 4 + 1] * dt ## f32
  z = z0 + vel[i * 4 + 2] * dt ## f32
  pos[i * 4] = x
  pos[i * 4 + 1] = y
  pos[i * 4 + 2] = z
  w = p[0] ## f32
  h = p[1] ## f32
  ca = cos(p[7]) ## f32
  sa = sin(p[7]) ## f32
  ct = cos(p[8]) ## f32
  st = sin(p[8]) ## f32
  # each body is drawn along the way it moved, so it leaves a short streak
  k = 0 ## i32
  while k < 8
    f = float(k) * 0.125 ## f32
    xx = mix(x0, x, f) ## f32
    yy = mix(y0, y, f) ## f32
    zz = mix(z0, z, f) ## f32
    u = xx * ca + zz * sa ## f32
    d = zz * ca - xx * sa ## f32
    v = yy * ct - d * st ## f32
    q = d * ct + yy * st ## f32
    per = 6.0 / (6.0 + q) ## f32
    gx = int(0.5 * w + u * per * p[9] * h) ## i32
    gy = int(0.5 * h - v * per * p[9] * h) ## i32
    if gx >= 1 && gy >= 1 && gx < int(w) - 1 && gy < int(h) - 1
      at = gy * int(w) + gx ## i32
      gpu.atomic_fetch_add_i32(grid, at, 150)
      gpu.atomic_fetch_add_i32(grid, at + 1, 60)
      gpu.atomic_fetch_add_i32(grid, at - 1, 60)
      gpu.atomic_fetch_add_i32(grid, at + int(w), 60)
      gpu.atomic_fetch_add_i32(grid, at - int(w), 60)
    k = k + 1

# ------------------------------------------------------------------------------------------------ fields: reaction-diffusion, waves

# One Gray-Scott step from a to b (two f32 a cell). p: 4 5 grid size  6 feed  7 kill
## f32[]: a
## f32[]: b
## f32[]: p
@gpu fn gray_scott(a, b, p)
  i = gpu.thread_position_in_grid.x ## i32
  w = int(p[4]) ## i32
  h = int(p[5]) ## i32
  x = i % w ## i32
  y = i / w ## i32
  l = y * w + (x + w - 1) % w ## i32
  r = y * w + (x + 1) % w ## i32
  t = ((y + h - 1) % h) * w + x ## i32
  d = ((y + 1) % h) * w + x ## i32
  tl = ((y + h - 1) % h) * w + (x + w - 1) % w ## i32
  tr = ((y + h - 1) % h) * w + (x + 1) % w ## i32
  bl = ((y + 1) % h) * w + (x + w - 1) % w ## i32
  br = ((y + 1) % h) * w + (x + 1) % w ## i32
  u = a[i * 2] ## f32
  v = a[i * 2 + 1] ## f32
  lu = 0.2 * (a[l * 2] + a[r * 2] + a[t * 2] + a[d * 2]) + 0.05 * (a[tl * 2] + a[tr * 2] + a[bl * 2] + a[br * 2]) - u ## f32
  lv = 0.2 * (a[l * 2 + 1] + a[r * 2 + 1] + a[t * 2 + 1] + a[d * 2 + 1]) + 0.05 * (a[tl * 2 + 1] + a[tr * 2 + 1] + a[bl * 2 + 1] + a[br * 2 + 1]) - v ## f32
  uvv = u * v * v ## f32
  b[i * 2] = clamp(u + lu - uvv + p[6] * (1.0 - u), 0.0, 1.0)
  b[i * 2 + 1] = clamp(v + 0.5 * lv + uvv - (p[7] + p[6]) * v, 0.0, 1.0)

# The second chemical as poured metal. p: 4 5 grid size
## f32[]: a
## f32[]: hdr
## f32[]: p
@gpu fn metal_show(a, hdr, p)
  i = gpu.thread_position_in_grid.x ## i32
  w = p[0] ## f32
  h = p[1] ## f32
  gw = int(p[4]) ## i32
  gh = int(p[5]) ## i32
  fx = (float(i % int(w)) + 0.5) / w * p[4] - 0.5 ## f32
  fy = (float(i / int(w)) + 0.5) / h * p[5] - 0.5 ## f32
  x0 = clamp(int(floor(fx)), 1, gw - 3) ## i32
  y0 = clamp(int(floor(fy)), 1, gh - 3) ## i32
  tx = clamp(fx - float(x0), 0.0, 1.0) ## f32
  ty = clamp(fy - float(y0), 0.0, 1.0) ## f32
  k = y0 * gw + x0 ## i32
  v00 = a[k * 2 + 1] ## f32
  v10 = a[k * 2 + 3] ## f32
  v01 = a[(k + gw) * 2 + 1] ## f32
  v11 = a[(k + gw) * 2 + 3] ## f32
  v = mix(mix(v00, v10, tx), mix(v01, v11, tx), ty) ## f32
  gx = mix(v10 - a[(k - 1) * 2 + 1], a[(k + 2) * 2 + 1] - v00, tx) ## f32
  gy = mix(v01 - a[(k - gw) * 2 + 1], a[(k + gw * 2) * 2 + 1] - v00, ty) ## f32
  n = normalize(float3(0.0 - gx * 7.0, 0.0 - gy * 7.0, 1.0)) ## vec3
  l = normalize(float3(-0.5, -0.65, 0.55)) ## vec3
  spec = pow(clamp(dot(n, normalize(l + float3(0.0, 0.0, 1.0))), 0.0, 1.0), 42.0) ## f32
  dif = clamp(dot(n, l), 0.0, 1.0) ## f32
  q = smoothstep(0.08, 0.40, v) ## f32
  c = heat(0.16 + 0.72 * q) * (0.03 + 0.42 * q * q * (0.35 + dif)) + float3(1.0, 0.93, 0.82) * (spec * (0.12 + 0.8 * q)) ## vec3
  hdr[i * 4] = c.x
  hdr[i * 4 + 1] = c.y
  hdr[i * 4 + 2] = c.z
  hdr[i * 4 + 3] = 1.0

# Light through two slits: one step of the wave equation. u: now, before (two f32 a cell), written in place in two passes.
# p: 4 5 grid size  6 phase of the source
## f32[]: u
## f32[]: after
## f32[]: p
@gpu fn wave_step(u, after, p)
  i = gpu.thread_position_in_grid.x ## i32
  w = int(p[4]) ## i32
  h = int(p[5]) ## i32
  x = i % w ## i32
  y = i / w ## i32
  if x == 0 || y == 0 || x == w - 1 || y == h - 1
    after[i * 2] = 0.0
    after[i * 2 + 1] = 0.0
  else
    c = u[i * 2] ## f32
    lap = u[(i - 1) * 2] + u[(i + 1) * 2] + u[(i - w) * 2] + u[(i + w) * 2] - 4.0 * c ## f32
    # sponge near the edges so nothing comes back
    ex = min(float(min(x, w - 1 - x)), float(min(y, h - 1 - y))) ## f32
    damp = 1.0 - 0.16 * pow(clamp(1.0 - ex / 44.0, 0.0, 1.0), 2.0) ## f32
    nv = (2.0 * c - u[i * 2 + 1] + 0.42 * lap) * damp ## f32
    wall = int(0.30 * p[4]) ## i32
    dy = abs(float(y) - 0.5 * p[5]) ## f32
    gap = 0.075 * p[5] ## f32
    slit = 0.012 * p[5] ## f32
    if x >= wall && x < wall + 5 && abs(dy - gap) > slit
      nv = 0.0
    if x == 62
      nv = nv + 0.15 * sin(p[6])
    after[i * 2] = nv
    after[i * 2 + 1] = c * damp

# p: 4 5 grid size
## f32[]: u
## f32[]: hdr
## f32[]: p
@gpu fn wave_show(u, hdr, p)
  i = gpu.thread_position_in_grid.x ## i32
  w = p[0] ## f32
  h = p[1] ## f32
  gw = int(p[4]) ## i32
  fx = (float(i % int(w)) + 0.5) / w * p[4] - 0.5 ## f32
  fy = (float(i / int(w)) + 0.5) / h * p[5] - 0.5 ## f32
  x0 = clamp(int(floor(fx)), 0, gw - 2) ## i32
  y0 = clamp(int(floor(fy)), 0, int(p[5]) - 2) ## i32
  tx = clamp(fx - float(x0), 0.0, 1.0) ## f32
  ty = clamp(fy - float(y0), 0.0, 1.0) ## f32
  k = y0 * gw + x0 ## i32
  v = mix(mix(u[k * 2], u[k * 2 + 2], tx), mix(u[(k + gw) * 2], u[(k + gw) * 2 + 2], tx), ty) ## f32
  wall = 0.30 * p[4] ## f32
  past = clamp((fx - wall) / p[4], 0.0, 1.0) ## f32
  gain = mix(0.42, 2.2 + 5.5 * past, step(wall, fx)) ## f32
  up = clamp(v * gain, 0.0, 1.5) ## f32
  dn = clamp(0.0 - v * gain, 0.0, 1.5) ## f32
  c = heat(0.30 + 0.62 * up) * (up * up * 1.15) + float3(0.04, 0.12, 0.34) * (dn * dn * 1.3) + float3(0.0035, 0.0035, 0.0045) ## vec3
  dy = abs(fy - 0.5 * p[5]) ## f32
  if fx >= wall && fx < wall + 5.0 && abs(dy - 0.075 * p[5]) > 0.012 * p[5]
    c = float3(0.34, 0.37, 0.42)
  hdr[i * 4] = c.x
  hdr[i * 4 + 1] = c.y
  hdr[i * 4 + 2] = c.z
  hdr[i * 4 + 3] = 1.0

# ------------------------------------------------------------------------------------------------ the compositor

## f32: x
## f32: ret
@gpu fn film(x)
  v = max(x, 0.0) ## f32
  return clamp((v * (2.51 * v + 0.03)) / (v * (2.43 * v + 0.59) + 0.14), 0.0, 1.0)

# How far a colour whose strongest part is m gives up its hue: orange stays orange until it is truly hot.
## f32: m
## f32: ret
@gpu fn bleach(m)
  return 0.22 + 0.78 * smoothstep(1.6, 9.0, m)

## vec3: c
## vec3: ret
@gpu fn tone(c)
  m = max(max(c.x, max(c.y, c.z)), 0.00001) ## f32
  k = bleach(m) ## f32
  f = film(m) / m ## f32
  return float3(mix(c.x * f, film(c.x), k), mix(c.y * f, film(c.y), k), mix(c.z * f, film(c.z), k))

# The scene light that tone() turns into y, where m and fm are the strongest part and its film value.
## f32: y
## f32: m
## f32: fm
## f32: ret
@gpu fn untone(y, m, fm)
  k = bleach(m) ## f32
  lo = 0.0 ## f32
  hi = m ## f32
  n = 0 ## i32
  while n < 12
    x = 0.5 * (lo + hi) ## f32
    if mix(x * fm / m, film(x), k) < y
      lo = x
    else
      hi = x
    n = n + 1
  return 0.5 * (lo + hi)

# Adds the drawn layers to the picture: ui lies over it, hot glows. Both are premultiplied sRGB, one word a pixel.
# q: 0 width  1 height  2 ui gain  3 hot gain  4 picture gain
## u32[]: ui
## u32[]: hot
## f32[]: hdr
## f32[]: q
@gpu fn layers(ui, hot, hdr, q)
  i = gpu.thread_position_in_grid.x ## i32
  a = ui[i] ## u32
  b = hot[i] ## u32
  s = 1.0 / 255.0 ## f32
  ua = float((a >> 24) & 255) * s ## f32
  ur = 0.0 ## f32
  ug = 0.0 ## f32
  ub = 0.0 ## f32
  if ua > 0.0
    # type and drawings must come out of the film curve in the colour they were drawn
    tr = 0.93 * pow(clamp(float(a & 255) * s / ua, 0.0, 1.0), 2.2) ## f32
    tg = 0.93 * pow(clamp(float((a >> 8) & 255) * s / ua, 0.0, 1.0), 2.2) ## f32
    tb = 0.93 * pow(clamp(float((a >> 16) & 255) * s / ua, 0.0, 1.0), 2.2) ## f32
    fm = max(max(tr, max(tg, tb)), 0.0004) ## f32
    qa = 2.43 * fm - 2.51 ## f32
    qb = 0.59 * fm - 0.03 ## f32
    m = (0.0 - qb - sqrt(max(qb * qb - 0.56 * qa * fm, 0.0))) / (2.0 * qa) ## f32
    ur = untone(tr, m, fm) * ua
    ug = untone(tg, m, fm) * ua
    ub = untone(tb, m, fm) * ua
  hr = pow(float(b & 255) * s, 2.2) ## f32
  hg = pow(float((b >> 8) & 255) * s, 2.2) ## f32
  hb = pow(float((b >> 16) & 255) * s, 2.2) ## f32
  keep = q[4] * (1.0 - ua) ## f32
  hdr[i * 4] = hdr[i * 4] * keep + ur * q[2] + hr * q[3]
  hdr[i * 4 + 1] = hdr[i * 4 + 1] * keep + ug * q[2] + hg * q[3]
  hdr[i * 4 + 2] = hdr[i * 4 + 2] * keep + ub * q[2] + hb * q[3]
  hdr[i * 4 + 3] = ua

# The mean of each 4 x 4 block. d: 0 1 the source's size
## f32[]: src
## f32[]: dst
## f32[]: d
@gpu fn shrink(src, dst, d)
  i = gpu.thread_position_in_grid.x ## i32
  sw = int(d[0]) ## i32
  sh = int(d[1]) ## i32
  w = sw / 4 ## i32
  x = (i % w) * 4 ## i32
  y = (i / w) * 4 ## i32
  c = float3(0.0, 0.0, 0.0) ## vec3
  total = 0.0 ## f32
  k = 0 ## i32
  while k < 16
    at = (min(y + k / 4, sh - 1) * sw + min(x + k % 4, sw - 1)) * 4 ## i32
    # type glows less than light does (the fourth number is how much of the pixel is type)
    s = float3(src[at], src[at + 1], src[at + 2]) * (1.0 - 0.87 * clamp(src[at + 3], 0.0, 1.0) * d[2]) ## vec3
    # weigh down single very bright pixels, which would flicker
    wt = 1.0 / (1.0 + 0.10 * max(s.x, max(s.y, s.z))) ## f32
    c = c + s * wt
    total = total + wt
    k = k + 1
  c = c / total
  dst[i * 4] = c.x
  dst[i * 4 + 1] = c.y
  dst[i * 4 + 2] = c.z
  dst[i * 4 + 3] = 1.0

# A one-way Gaussian blur. d: 0 1 the size  2 3 the direction  4 sigma  5 a floor subtracted first
## f32[]: src
## f32[]: dst
## f32[]: d
@gpu fn blur(src, dst, d)
  i = gpu.thread_position_in_grid.x ## i32
  w = int(d[0]) ## i32
  h = int(d[1]) ## i32
  x = i % w ## i32
  y = i / w ## i32
  r = int(d[4] * 2.6) ## i32
  c = float3(0.0, 0.0, 0.0) ## vec3
  total = 0.0 ## f32
  k = 0 - r ## i32
  s2 = 1.0 / (2.0 * d[4] * d[4]) ## f32
  while k <= r
    xx = clamp(x + k * int(d[2]), 0, w - 1) ## i32
    yy = clamp(y + k * int(d[3]), 0, h - 1) ## i32
    g = exp(0.0 - float(k * k) * s2) ## f32
    at = (yy * w + xx) * 4 ## i32
    c = c + max(float3(src[at], src[at + 1], src[at + 2]) - d[5], 0.0) * g
    total = total + g
    k = k + 1
  c = c / total
  dst[i * 4] = c.x
  dst[i * 4 + 1] = c.y
  dst[i * 4 + 2] = c.z
  dst[i * 4 + 3] = 1.0

# One channel of a small buffer at a place in the frame, smoothly between its cells.
## f32[]: b
## i32: w
## i32: h
## f32: x
## f32: y
## vec3: ret
@gpu fn tap(b, w, h, x, y)
  fx = clamp(x * float(w) - 0.5, 0.0, float(w) - 1.001) ## f32
  fy = clamp(y * float(h) - 0.5, 0.0, float(h) - 1.001) ## f32
  ix = int(fx) ## i32
  iy = int(fy) ## i32
  tx = fx - float(ix) ## f32
  ty = fy - float(iy) ## f32
  k = (iy * w + ix) * 4 ## i32
  n = k + w * 4 ## i32
  a = float3(b[k], b[k + 1], b[k + 2]) ## vec3
  c = float3(b[k + 4], b[k + 5], b[k + 6]) ## vec3
  d = float3(b[n], b[n + 1], b[n + 2]) ## vec3
  e = float3(b[n + 4], b[n + 5], b[n + 6]) ## vec3
  return mix(mix(a, c, tx), mix(d, e, tx), ty)

# Picture, glow, streaks and lens into 8-bit RGBA, dithered.
# q: 0 width  1 height  2 frame number  3 near glow  4 wide glow  5 streak  6 fringe  7 exposure  8 vignette  9 grain
#    10 white flash  11 fade  12 shake x  13 shake y  14 zoom punch  15 small width  16 small height  17 tiny width  18 tiny height  19 zoom blur
## f32[]: hdr
## f32[]: near
## f32[]: wide
## f32[]: streak
## u32[]: out
## f32[]: q
@gpu fn finish(hdr, near, wide, streak, out, q)
  i = gpu.thread_position_in_grid.x ## i32
  w = int(q[0]) ## i32
  h = int(q[1]) ## i32
  px = i % w ## i32
  py = i / w ## i32
  u0 = (float(px) + 0.5) / q[0] ## f32
  v0 = (float(py) + 0.5) / q[1] ## f32
  zoom = 1.0 / (1.0 + q[14]) ## f32
  u = 0.5 + (u0 - 0.5) * zoom + q[12] ## f32
  v = 0.5 + (v0 - 0.5) * zoom + q[13] ## f32
  asp = q[0] / q[1] ## f32
  cx = (u - 0.5) * asp ## f32
  cy = v - 0.5 ## f32
  r2 = cx * cx + cy * cy ## f32
  f = q[6] * r2 ## f32
  c = float3(0.0, 0.0, 0.0) ## vec3
  taps = 1 ## i32
  if q[19] > 0.0006
    taps = 14
  jit = hash2(float(px) + fract(q[2] * 0.7548) * 91.0, float(py)) ## f32
  n = 0 ## i32
  while n < taps
    zz = 1.0 - q[19] * (float(n) + jit) / float(taps) ## f32
    # the three colours are read at slightly different sizes, as through a real lens
    du = (u - 0.5) * zz ## f32
    dv = (v - 0.5) * zz ## f32
    xr = clamp(int((0.5 + du * (1.0 + f)) * q[0]), 0, w - 1) ## i32
    yr = clamp(int((0.5 + dv * (1.0 + f)) * q[1]), 0, h - 1) ## i32
    xg = clamp(int((0.5 + du) * q[0]), 0, w - 1) ## i32
    yg = clamp(int((0.5 + dv) * q[1]), 0, h - 1) ## i32
    xb = clamp(int((0.5 + du * (1.0 - f)) * q[0]), 0, w - 1) ## i32
    yb = clamp(int((0.5 + dv * (1.0 - f)) * q[1]), 0, h - 1) ## i32
    c = c + float3(hdr[(yr * w + xr) * 4], hdr[(yg * w + xg) * 4 + 1], hdr[(yb * w + xb) * 4 + 2])
    n = n + 1
  c = c / float(taps)
  c = c + tap(near, int(q[15]), int(q[16]), u, v) * q[3]
  c = c + tap(wide, int(q[17]), int(q[18]), u, v) * q[4]
  c = c + tap(streak, int(q[15]), int(q[16]), u, v) * float3(1.0, 0.72, 0.42) * q[5]
  vig = 1.0 - q[8] * smoothstep(0.18, 1.05, r2) ## f32
  # a flash overexposes the picture and cools from white through straw to ember, instead of fading as a grey veil
  hit = q[10] ## f32
  hue = mix(float3(1.0, 0.16, 0.018), float3(1.0, 0.90, 0.74), smoothstep(0.10, 1.10, hit)) ## vec3
  c = c * (vig * q[7] * (1.0 + 2.2 * hit)) + hue * (hit * mix(exp(0.0 - r2 * 2.4), 1.0, smoothstep(0.4, 1.6, hit)))
  fr = fract(q[2] * 0.61803) * 173.0 ## f32
  n1 = hash2(float(px) + fr, float(py) + fr * 1.7) ## f32
  n2 = hash2(float(px) * 1.3 + fr * 2.1 + 11.0, float(py) * 0.7 + fr + 5.0) ## f32
  gr = (n1 + n2 - 1.0) ## f32
  lum = dot(c, float3(0.21, 0.72, 0.07)) ## f32
  c = c * (1.0 + gr * q[9] / (0.35 + sqrt(max(lum, 0.0)) * 1.6))
  g = 1.0 / 2.2 ## f32
  o = tone(c) ## vec3
  dr = pow(clamp(o.x, 0.0, 1.0), g) * q[11] * 255.0 + gr * 0.9 + 0.5 ## f32
  dg = pow(clamp(o.y, 0.0, 1.0), g) * q[11] * 255.0 + (n2 + hash2(float(px) + 3.0 + fr, float(py) + 8.0) - 1.0) * 0.9 + 0.5 ## f32
  db = pow(clamp(o.z, 0.0, 1.0), g) * q[11] * 255.0 + (n1 - hash2(float(px) + 31.0, float(py) + 4.0 + fr)) * 0.9 + 0.5 ## f32
  if q[11] < 0.002
    dr = 0.0
    dg = 0.0
    db = 0.0
  out[i] = uint(clamp(dr, 0.0, 255.0)) | (uint(clamp(dg, 0.0, 255.0)) << 8) | (uint(clamp(db, 0.0, 255.0)) << 16) | (uint(255) << 24)

<< "kernels.metal written beside kernels.w"

# Temper / quench. A beveled, extruded T in world coordinates, suspended
# from the back. The free surface hides the submerged part of the die.
## f32: x
## f32: y
## f32: z
## f32: ret
@gpu fn die_shape(x,y,z)
  xx = x - y * 0.32 ## f32
  bar = max(abs(y-0.57)-0.11,max(abs(xx+0.03)-0.48,0.029-abs(xx+0.105))) ## f32
  post = max(abs(y-0.11)-0.27,abs(xx)-0.13) ## f32
  a = min(bar,post) ## f32
  b = abs(z)-0.088 ## f32
  edge = min(max(a,b),0.0)+sqrt(max(a,0.0)*max(a,0.0)+max(b,0.0)*max(b,0.0))-0.013 ## f32
  handle = max(sqrt(xx*xx+(z+0.18)*(z+0.18))-0.054,0.31-y) ## f32
  weld = max(sqrt(xx*xx+(y-0.35)*(y-0.35))-0.078,abs(z+0.14)-0.08) ## f32
  return min(edge,min(handle,weld))

## f32: x
## f32: y
## f32: ret
@gpu fn vapor(x,y)
  a = vnoise(x,y) ## f32
  b = vnoise(x*1.64+y*1.28,y*1.64-x*1.28) ## f32
  c = vnoise(4.5*x,4.5*y) ## f32
  d = vnoise(x*7.8-y*5.2,x*5.2+y*7.8) ## f32
  return 0.49*a+0.28*b+0.15*c+0.08*d

## f32[]: hdr
## f32[]: p
@gpu fn quench(hdr,p)
  i = gpu.thread_position_in_grid.x ## i32
  t = p[3] ## f32
  w = int(p[0]) ## i32
  h = p[1] ## f32
  u = (float(i%w)+0.5-p[0]*0.5) / h ## f32
  v = (h*0.5-float(i / w)-0.5) / h ## f32
  fall = smoothstep(0.12,2.36,t) ## f32
  lift = smoothstep(3.7,5.65,t) ## f32
  dy = 0.93-0.99*fall+0.36*lift ## f32
  hit = t-1.68 ## f32
  boil = smoothstep(0.0,0.48,hit)*(1.0-smoothstep(2.55,4.18,hit)) ## f32
  yaw = 0.55-0.123*t ## f32
  ca = cos(yaw) ## f32
  sa = sin(yaw) ## f32
  focus = 0.36+0.19*(1.0-fall)+0.15*lift ## f32
  dist = 2.73-0.45*smoothstep(0.0,3.0,t)+0.26*lift ## f32
  ray = normalize(float3(u,v-0.47,-1.68-0.28*v)) ## vec3
  ox = dist*sa ## f32
  oy = focus+0.28*dist ## f32
  oz = dist*ca ## f32
  rx = ca*ray.x+sa*ray.z ## f32
  ry = ray.y ## f32
  rz = ca*ray.z-sa*ray.x ## f32
  water = oy / max(0.0001,0.0-ry) ## f32
  wx = ox+rx*water ## f32
  wz = oz+rz*water ## f32
  rad = sqrt(wx*wx+wz*wz) ## f32
  ring = rad-max(0.0,hit)*1.25 ## f32
  pulse = exp(-8.0*abs(ring))*boil ## f32
  rough = vapor(7.0*wx+t*0.32,9.0*wz-t) ## f32
  lip = (0.15*pulse+0.095*boil*exp(-2.8*rad))*(rough+0.25) ## f32
  water = water-lip / max(0.01,0.0-ry)
  c = float3(0.005,0.007,0.012) ## vec3
  if ry < -0.001
    a = 0.12*rough+0.032*sin(rad*24.0-6.0*t)+pulse*0.37+boil*rough*exp(-1.2*rad) ## f32
    shine = pow(clamp(rough*1.25,0.0,1.0),11.0) ## f32
    edge = exp(-1.55*abs(wz))*exp(-1.12*abs(wx)) ## f32
    blood = float3(0.26,0.0018,0.006)*(0.16+edge*(0.52+0.37*sin(a*23.0))) ## vec3
    caustic = exp(-5.8*abs(wx+0.08+0.18*sin(a*14.0+1.7*wz))) ## f32
    c = blood+float3(1.0,0.16,0.025)*(caustic*(0.04+0.98*shine+1.6*a)*exp(-0.65*rad))
    c = c+float3(0.85,0.73,0.82)*(shine*edge*(0.32+1.5*boil)+0.12*pulse)
    # Bubbles are hemispherical caps with a dark meniscus and a hot rim.
    gx = wx*9.0+0.28*sin(t*2.8+wz*6.0) ## f32
    gy = wz*9.0+rough*0.45 ## f32
    seed = hash2(floor(gx),floor(gy)) ## f32
    life = fract(seed*15.0+hit*(1.3+seed)) ## f32
    br = (0.04+0.39*life)*boil*exp(-0.76*rad)*smoothstep(0.02,0.43,seed) ## f32
    bx = fract(gx)-0.5+0.21*sin(seed*32.0) ## f32
    by = fract(gy)-0.5+0.18*cos(seed*31.0) ## f32
    bd = sqrt(bx*bx+by*by) ## f32
    if bd < br
      c = c*0.27+float3(1.2,0.21,0.043)*pow(bd / br,6.0)+float3(1.7,1.4,1.0)*exp(-260.0*((bx-0.37*br)*(bx-0.37*br)+(by+0.54*br)*(by+0.54*br)))
    c = c*exp(-0.12*rad*rad)
  s = max(0.1,dist-1.0) ## f32
  k = 0 ## i32
  while k < 68
    x = ox+rx*s ## f32
    y = oy+ry*s-dy ## f32
    z = oz+rz*s ## f32
    d = die_shape(x,y,z) ## f32
    if s > water || s > dist+1.1
      k = 100
    else
      if d < 0.0009
        e = 0.0015 ## f32
        nn = normalize(float3(die_shape(x+e,y,z)-die_shape(x-e,y,z),die_shape(x,y+e,z)-die_shape(x,y-e,z),die_shape(x,y,z+e)-die_shape(x,y,z-e))) ## vec3
        face = abs(dot(nn,float3(rx,ry,rz))) ## f32
        grain = vnoise(82.0*x,82.0*y)*0.21+vapor(7.0*x,7.0*y)*0.47 ## f32
        cool = smoothstep(1.8,4.2,t)*(1.0-smoothstep(-0.18,0.29,y)) ## f32
        power = (0.32+0.42*grain+0.08*face)*(1.0-0.83*cool)*(1.0-smoothstep(0.03,0.19,0.0-z)) ## f32
        c = heat(power)*(0.35+face*1.42)+float3(0.34,0.42,0.49)*(1.0-face)*(0.28+grain)
        k = 100
      s = s+d*0.72
    k = k+1
  # Expanding crown of droplets. Gravity brings each back to the surface.
  k = 0
  while k < 52
    seed = hash2(float(k),28.0) ## f32
    jitter = hash2(float(k),41.0) ## f32
    age = hit-0.17*seed-floor(hit*0.78)*1.28205 ## f32
    speed = (0.18+0.52*jitter) ## f32
    dx = u-sin(float(k)*2.4)*(0.07+speed*age) ## f32
    dz = v+0.235-age*(0.64+seed*0.92)+1.61*age*age-0.04*cos(float(k)) ## f32
    r = sqrt(dx*dx+dz*dz*0.65) / (0.0016+0.006*seed) ## f32
    if r < 1.0 && age > 0.0 && v > -0.26
      c = mix(c,float3(0.27,0.006,0.008)+float3(2.2,0.68,0.32)*pow(r,6.0),boil)
    k = k+1
  # Advect translucent steam across the rim, with a warmer backlight near the die.
  flow = vapor(4.5*u,v*3.9-hit*1.6) ## f32
  sx = u+0.38*(flow-0.5)+0.064*sin(v*11.0-hit*2.4) ## f32
  sy = v-hit*0.70 ## f32
  wisps = vapor(9.5*sx,sy*4.8+flow*2.6) ## f32
  cloud = vapor(21.0*sx+wisps*3.8,sy*11.7) ## f32
  density = smoothstep(0.24,0.88,wisps*0.63+cloud*0.37)*exp(-4.8*sx*sx) ## f32
  steam = density*smoothstep(-0.41,-0.18,v)*(1.0-smoothstep(-0.20,0.53,v-hit*0.58))*smoothstep(0.0,1.08,hit) ## f32
  steam = steam*(1.0-smoothstep(2.1,4.38,hit))*(0.50+0.43*sin(v*5.6+2.7)+0.46*flow)
  c = mix(c,float3(0.63,0.68,0.75)+float3(0.98,0.27,0.065)*exp(-3.8*abs(sx)),clamp(steam,0.0,0.92))
  hdr[i*4] = c.x
  hdr[i*4+1] = c.y
  hdr[i*4+2] = c.z
  hdr[i*4+3] = 1.0
