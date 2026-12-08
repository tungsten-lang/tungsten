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
