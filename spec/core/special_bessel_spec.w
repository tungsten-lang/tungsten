# Bessel J_n of integer order and the inverse of J0 on [0, j0,1] (Special.bessel_jn, .bessel_j0_inverse).
#
# Reference values: standard tables (DLMF 10.75 / Abramowitz–Stegun Table 9.1, which agree with mpmath to the digits
# shown); tolerances cover binary64 rounding.

-> bessel_abs(value)
  value < ~0.0 ? ~0.0 - value : value

-> bessel_close(name, got, want, tolerance = ~3.0e-14)
  error = bessel_abs(got - want)
  limit = tolerance * (~1.0 + bessel_abs(want))
  if error > limit
    raise ("FAIL " + name + ": got " + got.to_s + ", want " + want.to_s + ", error " + error.to_s)
  << "PASS " + name

bessel_close("j0(1)", Special.bessel_jn(0, ~1.0), ~0.7651976865579666)
bessel_close("j1(1)", Special.bessel_jn(1, ~1.0), ~0.4400505857449335)
bessel_close("j2(1)", Special.bessel_jn(2, ~1.0), ~0.1149034849319005)
bessel_close("j0(5)", Special.bessel_jn(0, ~5.0), ~-0.1775967713143383)
bessel_close("j1(10)", Special.bessel_jn(1, ~10.0), ~0.04347274616886144)
bessel_close("j5(10)", Special.bessel_jn(5, ~10.0), ~-0.2340615281867936)
bessel_close("j0(20)", Special.bessel_jn(0, ~20.0), ~0.1670246643405831)
bessel_close("j0(0)", Special.bessel_jn(0, ~0.0), ~1.0)
bessel_close("j3(0)", Special.bessel_jn(3, ~0.0), ~0.0)
bessel_close("j1(-1) odd", Special.bessel_jn(1, ~-1.0), ~-0.4400505857449335)
bessel_close("j_-1(1)", Special.bessel_jn(-1, ~1.0), ~-0.4400505857449335)
bessel_close("j0 at its first zero", Special.bessel_jn(0, Special.bessel_j0_zero1), ~0.0, ~1.0e-15)
bessel_close("j0_inverse(J0(1))", Special.bessel_j0_inverse(~0.7651976865579666), ~1.0, ~1.0e-14)
bessel_close("j0_inverse(1/2)", Special.bessel_jn(0, Special.bessel_j0_inverse(~0.5)), ~0.5, ~1.0e-15)
bessel_close("j0_inverse(1e-6)", Special.bessel_jn(0, Special.bessel_j0_inverse(~1.0e-6)), ~1.0e-6, ~1.0e-15)
bessel_close("j0_inverse(1 - 1e-12)", Special.bessel_j0_inverse(~0.999999999999), ~2.0e-6, ~1.0e-6)
bessel_close("j0_inverse(1)", Special.bessel_j0_inverse(~1.0), ~0.0)
bessel_close("j0_inverse(0)", Special.bessel_j0_inverse(~0.0), ~2.404825557695773)
# the identity behind the corrugation loop: (1/2π)∫cos(A cos t) dt = J0(A); a 64-point trapezoid is exact to rounding here
t = 0
s = ~0.0
while t < 64
  s = s + Math.cos(~1.7 * Math.cos(~6.283185307179586 * t / ~64.0))
  t += 1
bessel_close("mean of cos(A cos t) = J0(A)", s / ~64.0, Special.bessel_jn(0, ~1.7))
