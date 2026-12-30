# Regression spec for core/infinity_laplacian.w (Oberman monotone slope balance,
# exact Aronsson 2n-petal viscosity solutions, 1D quadratic parabolic envelopes, and 2D disk solver).

use infinity_laplacian

-> inf_check(name, cond)
  raise "FAIL " + name if !cond
  << "PASS " + name

-> inf_close?(a, b, tol = ~1.0e-10)
  Math.abs(a - b) <= tol

# 1. Exact slope balance & monotonicity
v1 = InfinityLaplacian.slope_balance([~10.0, ~1.0], [~4.0, ~2.0])
inf_check("slope_balance.two_point_exact", inf_close?(v1, ~4.0, ~1.0e-12))

# Midrange on equal distances: max=12, min=-4 => v = 4
v2 = InfinityLaplacian.slope_balance([~12.0, ~3.0, ~-4.0, ~7.0], [~1.0, ~1.0, ~1.0, ~1.0])
inf_check("slope_balance.midrange_equal_dist", inf_close?(v2, ~4.0, ~1.0e-12))

# Monotonicity under pointwise increase
v3 = InfinityLaplacian.slope_balance([~11.0, ~2.0, ~5.0], [~4.0, ~2.0, ~3.0])
v4 = InfinityLaplacian.slope_balance([~10.0, ~1.0, ~4.5], [~4.0, ~2.0, ~3.0])
inf_check("slope_balance.monotone", v3 >= v4)

# Exact on linear function u(x, y) = 3x - 2y + 5 at origin
vals_lin = [~8.0, ~2.0, ~3.0, ~7.0, ~6.0, ~4.0]
dists_lin = [~1.0, ~1.0, ~1.0, ~1.0, Math.sqrt(~2.0), Math.sqrt(~2.0)]
v_lin = InfinityLaplacian.slope_balance(vals_lin, dists_lin)
inf_check("slope_balance.linear_exact", inf_close?(v_lin, ~5.0, ~1.0e-12))

# 2. Exact Aronsson 2n-petal family: u_2 matches |x|^{4/3} - |y|^{4/3}
inf_check("aronsson.k2", inf_close?(InfinityLaplacian.aronsson_exponent(2), ~4.0 / ~3.0))
inf_check("aronsson.k3", inf_close?(InfinityLaplacian.aronsson_exponent(3), ~9.0 / ~5.0))
inf_check("aronsson.G2", inf_close?(InfinityLaplacian.aronsson_max_grad_half(2), ~4.0 / ~3.0))
inf_check("aronsson.G3_univ_bound",
          inf_close?(~1.5 * InfinityLaplacian.aronsson_max_grad_half(3), ~2.14492828, ~1.0e-7))
inf_check("aronsson.G4_univ_bound",
          inf_close?(~1.5 * InfinityLaplacian.aronsson_max_grad_half(4), ~2.03568300, ~1.0e-7))

# Compare aronsson_petal(2, x, y) with exact |x|^{4/3} - |y|^{4/3} at (0.6, 0.3)
p2 = InfinityLaplacian.aronsson_petal(2, ~0.6, ~0.3)
exact_u2 = Math.pow(~0.6, ~4.0 / ~3.0) - Math.pow(~0.3, ~4.0 / ~3.0)
exact_ux = (~4.0 / ~3.0) * Math.pow(~0.6, ~1.0 / ~3.0)
exact_uy = ~0.0 - (~4.0 / ~3.0) * Math.pow(~0.3, ~1.0 / ~3.0)
inf_check("aronsson.u2_value", inf_close?(p2[0], exact_u2, ~1.0e-11))
inf_check("aronsson.u2_grad_x", inf_close?(p2[1], exact_ux, ~1.0e-11))
inf_check("aronsson.u2_grad_y", inf_close?(p2[2], exact_uy, ~1.0e-11))

# Check u_3 antisymmetry across zero ray theta = pi/6: u_3(r, pi/6) = 0, |grad u_3(1/2, pi/6)| = G_3
c6 = Math.cos(~3.14159265358979323846 / ~6.0)
s6 = Math.sin(~3.14159265358979323846 / ~6.0)
p3_zero = InfinityLaplacian.aronsson_petal(3, ~0.5 * c6, ~0.5 * s6)
g3_norm = Math.sqrt(p3_zero[1] * p3_zero[1] + p3_zero[2] * p3_zero[2])
inf_check("aronsson.u3_zero_ray_val", inf_close?(p3_zero[0], ~0.0, ~1.0e-11))
inf_check("aronsson.u3_zero_ray_grad", inf_close?(g3_norm, InfinityLaplacian.aronsson_max_grad_half(3), ~1.0e-9))

# 3. 1D parabolic envelopes on affine function f(x) = 2x + 1:
# Exact continuum: P_ell f(x) = 2x + 1 + 2*ell (maximizer at y = x + 2*ell),
# M_ell f(x) = 2x + 1 - 2*ell (minimizer at y = x - 2*ell).
xs = []
fs = []
i = 0
while i <= 40
  x = ~-2.0 + i * ~0.1
  xs.push(x)
  fs.push(~2.0 * x + ~1.0)
  i += 1
p_env = InfinityLaplacian.parabolic_envelope_plus_1d(xs, fs, ~0.25)
m_env = InfinityLaplacian.parabolic_envelope_minus_1d(xs, fs, ~0.25)
# At interior index 20 (x = 0): exact P = 1 + 0.5 = 1.5, M = 1 - 0.5 = 0.5 (since 2*ell = 0.5 is exact grid multiple 5*0.1)
inf_check("parabolic_env.affine_plus", inf_close?(p_env[20], ~1.5, ~1.0e-12))
inf_check("parabolic_env.affine_minus", inf_close?(m_env[20], ~0.5, ~1.0e-12))

# 4. 2D wide-stencil unit-disk solver reproduces Aronsson u_2 accurately
aronsson_bdry = -> (x, y)
  Math.pow(Math.abs(x), ~4.0 / ~3.0) - Math.pow(Math.abs(y), ~4.0 / ~3.0)
res = InfinityLaplacian.solve_disk_2d(33, 2, aronsson_bdry, 400, ~1.0e-8, ~1.4)
u_sol = res[0]
sweeps = res[1]
last_ch = res[2]
h = ~2.0 / ~32.0
max_err = ~0.0
iy = 0
while iy < 33
  y = ~-1.0 + iy * h
  ix = 0
  while ix < 33
    x = ~-1.0 + ix * h
    if x * x + y * y < ~1.0 - ~1.0e-12
      err = Math.abs(u_sol[iy * 33 + ix] - aronsson_bdry.call(x, y))
      max_err = err if err > max_err
    ix += 1
  iy += 1
inf_check("solve_disk_2d.converged", last_ch <= ~1.0e-8)
inf_check("solve_disk_2d.aronsson_u2_error", max_err < ~0.015)

<< "infinity_laplacian_spec: all checks passed (sweeps=" + sweeps.to_s + ", max_err=" + max_err.to_s + ")"
