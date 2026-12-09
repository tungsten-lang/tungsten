# Corrugation: the covariance closure of the periodic corrector and the shifted turn-loop density.

use core/geometry/corrugation

-> corr_abs(value)
  value < ~0.0 ? ~0.0 - value : value

-> corr_close(name, got, want, tolerance = ~1.0e-12)
  if corr_abs(got - want) > tolerance * (~1.0 + corr_abs(want))
    raise ("FAIL " + name + ": got " + got.to_s + ", want " + want.to_s)
  << "PASS " + name

# a loop on the circle of radius R = 1.3 whose angle is not even (so the closure matters), and a right side with a mean
n = 64
rad = ~1.3
v1 = f64[n]
v2 = f64[n]
r0 = f64[n]
k = 0
while k < n
  th = ~6.283185307179586 * k / n
  al = ~0.2 + ~1.7 * Math.cos(th) + ~0.4 * Math.sin(~2.0 * th)
  v1[k] = rad * Math.cos(al)
  v2[k] = rad * Math.sin(al)
  r0[k] = ~0.3 + Math.sin(th) + ~0.5 * Math.cos(~3.0 * th) - ~0.2 * Math.sin(~2.0 * th)
  k += 1
out = Corrugation.covariance_solve(v1, v2, r0)
mw1 = ~0.0
mw2 = ~0.0
mr = ~0.0
k = 0
while k < n
  mw1 = mw1 + out[k] / n
  mw2 = mw2 + out[n + k] / n
  mr = mr + r0[k] / n
  k += 1
corr_close("⟨W⟩ = 0 (first component)", mw1, ~0.0)
corr_close("⟨W⟩ = 0 (second component)", mw2, ~0.0)
# V·W − (r0 − ⟨r0⟩) is the constant −v·m/R²
c0 = v1[0] * out[0] + v2[0] * out[n] - (r0[0] - mr)
dmax = ~0.0
k = 1
while k < n
  d = corr_abs(v1[k] * out[k] + v2[k] * out[n + k] - (r0[k] - mr) - c0)
  if d > dmax
    dmax = d
  k += 1
corr_close("Π(V·W) = Π r0", dmax, ~0.0)
corr_close("m ≠ 0 for a non-even loop", corr_abs(out[2 * n]) + corr_abs(out[2 * n + 1]) > ~1.0e-3 ? ~1.0 : ~0.0, ~1.0)
corr_close("det 𝖬 > 0", out[2 * n + 2] > ~0.0 ? ~1.0 : ~0.0, ~1.0)
# an even loop (angle a cos θ) with an odd right side: m = 0 and W = V r̃0 / R² (the three-condition corrector of the family)
k = 0
while k < n
  th = ~6.283185307179586 * k / n
  al = ~1.1 * Math.cos(th)
  v1[k] = rad * Math.cos(al)
  v2[k] = rad * Math.sin(al)
  r0[k] = Math.sin(th) + ~0.3 * Math.sin(~3.0 * th)
  k += 1
out = Corrugation.covariance_solve(v1, v2, r0)
corr_close("even loop: m₁ = 0", out[2 * n], ~0.0)
corr_close("even loop: m₂ = 0", out[2 * n + 1], ~0.0)
corr_close("even loop: W = V r0 / R² at θ₅", out[5], v1[5] * r0[5] / (rad * rad))
# the shifted density keeps the mean: ⟨ρ e^{iα}⟩ = J0(a), by quadrature on 720 points
a = ~0.9
h = ~0.25
dn = Corrugation.shifted_density(h, a)
sc = ~0.0
ss = ~0.0
k = 0
while k < 720
  t = ~6.283185307179586 * k / 720
  rho = ~1.0 + dn[0] * Math.cos(t) + dn[1] * Math.cos(~2.0 * t)
  sc = sc + rho * Math.cos(h + a * Math.cos(t)) / 720
  ss = ss + rho * Math.sin(h + a * Math.cos(t)) / 720
  k += 1
corr_close("shifted density: ⟨ρ cos α⟩ = J0(a)", sc, Special.bessel_jn(0, a))
corr_close("shifted density: ⟨ρ sin α⟩ = 0", ss, ~0.0)
corr_close("shifted density: h = 0 gives ρ = 1", Corrugation.shifted_density(~0.0, a)[2], ~1.0)
# positivity is lost once |h| is a fixed fraction of a small arc (|h| ≳ 0.47 a)
corr_close("shifted density: positive at h = 0.3 a", Corrugation.shifted_density(~0.3 * ~0.2, ~0.2)[2] > ~0.0 ? ~1.0 : ~0.0, ~1.0)
corr_close("shifted density: not positive at h = 0.6 a", Corrugation.shifted_density(~0.6 * ~0.2, ~0.2)[2] > ~0.0 ? ~1.0 : ~0.0, ~0.0)

# --- Round 8 additions: tspace_covariance_solve, vm_loop_density, vm_loop_density_diff, crossing_min_l ---
# 1. tspace_covariance_solve with non-uniform, non-even positive density ρ(t)
nt = 128
vt1 = f64[nt]
vt2 = f64[nt]
rh = f64[nt]
rt = f64[nt]
k = 0
while k < nt
  tk = ~6.283185307179586 * k / nt
  al = ~0.15 + ~3.5 * Math.cos(tk)
  vt1[k] = rad * Math.cos(al)
  vt2[k] = rad * Math.sin(al)
  rh[k] = ~1.0 + ~0.4 * Math.cos(tk) + ~0.2 * Math.cos(~2.0 * tk) + ~0.1 * Math.sin(tk)
  rt[k] = rh[k] * (~0.4 + Math.sin(tk) + ~0.3 * Math.cos(~2.0 * tk))
  k += 1
tout = Corrugation.tspace_covariance_solve(vt1, vt2, rh, rt)
mw1 = ~0.0
mw2 = ~0.0
mu0 = ~0.0
mv1 = ~0.0
mv2 = ~0.0
k = 0
while k < nt
  mw1 = mw1 + tout[k] / nt
  mw2 = mw2 + tout[nt + k] / nt
  mu0 = mu0 + rt[k] / nt
  mv1 = mv1 + rh[k] * vt1[k] / nt
  mv2 = mv2 + rh[k] * vt2[k] / nt
  k += 1
corr_close("tspace_cov: ⟨W̃⟩₁ = 0", mw1, ~0.0)
corr_close("tspace_cov: ⟨W̃⟩₂ = 0", mw2, ~0.0)
vm = (mv1 * tout[2 * nt] + mv2 * tout[2 * nt + 1]) / (rad * rad)
dmax = ~0.0
k = 0
while k < nt
  err = corr_abs(vt1[k] * tout[k] + vt2[k] * tout[nt + k] - (rt[k] - rh[k] * mu0) + rh[k] * vm)
  if err > dmax
    dmax = err
  k += 1
corr_close("tspace_cov: V·W̃ = r̃₀ − ρ(v·m)/R²", dmax, ~0.0)
# 2. vm_loop_density + vm_loop_density_diff (including spatially varying amplitude A_y ≠ 0!) against 4th-order FD
nv = 256
gam = f64[nv]
gy = f64[nv]
rr0 = f64[nv]
dkr = f64[nv]
dbr = f64[nv]
kv = f64[8]
ry = f64[nv]
aa0 = ~3.5
ay0 = ~-0.6
c10 = ~0.82
c20 = ~0.25
c1y = ~-0.3
c2y = ~0.5
rho0 = ~0.03
k = 0
while k < nv
  tk = ~6.283185307179586 * k / nv
  gam[k] = aa0 * Math.cos(tk)
  gy[k] = ay0 * Math.cos(tk)
  k += 1
vres = Corrugation.vm_loop_density(c10, c20, gam, rho0, rr0, dkr, dbr, kv)
corr_close("vm_loop_density converges", vres >= ~0.0 && vres < ~1.0e-12 ? ~1.0 : ~0.0, ~1.0)
diff_res = Corrugation.vm_loop_density_diff(c1y, c2y, gam, gy, rr0, rho0, dkr, dbr, kv, ry)
corr_close("vm_loop_density_diff status ok", diff_res[2], ~0.0)
# check ry against 4th-order FD of vm_loop_density when BOTH c̃ and A vary!
hh = ~1.0e-4
offs = [~-2.0, ~-1.0, ~1.0, ~2.0]
wts = [~1.0, ~-8.0, ~8.0, ~-1.0]
rfd = f64[nv]
gt = f64[nv]
rt_fd = f64[nv]
dk_fd = f64[nv]
db_fd = f64[nv]
kv_fd = f64[8]
oi = 0
while oi < 4
  d = offs[oi] * hh
  k = 0
  while k < nv
    tk = ~6.283185307179586 * k / nv
    gt[k] = (aa0 + d * ay0) * Math.cos(tk)
    k += 1
  kv_fd[0] = kv[0]
  kv_fd[1] = kv[1]
  Corrugation.vm_loop_density(c10 + d * c1y, c20 + d * c2y, gt, rho0, rt_fd, dk_fd, db_fd, kv_fd)
  k = 0
  while k < nv
    rfd[k] = rfd[k] + wts[oi] * rt_fd[k] / (~12.0 * hh)
    k += 1
  oi += 1
rmax_err = ~0.0
k = 0
while k < nv
  e = corr_abs(ry[k] - rfd[k])
  if e > rmax_err
    rmax_err = e
  k += 1
corr_close("vm_loop_density_diff matches 4th-order FD with A_y ≠ 0", rmax_err, ~0.0, ~1.0e-9)
# fail-closed hull check: |c̃| = 0.99 with ρ₀ = 0.2 is infeasible
kv_bad = f64[8]
bad = Corrugation.vm_loop_density(~0.99, ~0.0, gam, ~0.2, rt_fd, dk_fd, db_fd, kv_bad)
corr_close("vm_loop_density fail-closed outside hull", bad < ~0.0 ? ~1.0 : ~0.0, ~1.0)
# 3. crossing_min_l: exact cubic + M_* certificate slack + plateau + a_j = 0
# at φ = 0.25, +3.5, B = 2.7736 (just above threshold): exact min_q > 0 and M_* slack > 0
cm = Corrugation.crossing_min_l(~4.7975, ~-1.6939, ~-4.0598, ~-4.0676)
corr_close("crossing_min_l: M_* cert positive near exact threshold", cm[1] > ~0.0 && cm[3] > ~0.0 ? ~1.0 : ~0.0, ~1.0)
# plateau case: 4 a_j(a_j + d_n) <= d_m^2 gives min_q == ktt
cm_p = Corrugation.crossing_min_l(~2.0, ~-1.0, ~3.0, ~-4.0)
corr_close("crossing_min_l: plateau clamps at ktt", cm_p[1], ~-4.0)
# a_j = 0 edge case: no NaN, min_zh == -|d_m|
cm_z = Corrugation.crossing_min_l(~0.0, ~1.0, ~-2.5, ~-4.0)
corr_close("crossing_min_l: a_j = 0 gives -|d_m|", cm_z[0], ~-2.5)
