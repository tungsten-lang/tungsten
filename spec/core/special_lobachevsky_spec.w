# Clausen Cl_2, Lobachevsky Lambda, Bloch-Wigner D, regular hyperbolic 3-simplex volume,
# and regular ideal hyperbolic n-simplex volumes v_n (Special.clausen2, .lobachevsky,
# .bloch_wigner, .regular_tetrahedron_volume, .ideal_simplex_volume).
#
# Reference values: Milnor (1982), Haagerup-Munkholm (1981), Zagier Bloch-Wigner functional
# equations, and Schlafli differential identities; tolerances cover binary64 rounding.

-> lob_abs(value)
  value < ~0.0 ? ~0.0 - value : value

-> lob_close(name, got, want, tolerance = ~5.0e-14)
  error = lob_abs(got - want)
  limit = tolerance * (~1.0 + lob_abs(want))
  if error > limit
    raise ("FAIL " + name + ": got " + got.to_s + ", want " + want.to_s + ", error " + error.to_s)
  << "PASS " + name

pi = ~3.1415926535897932384626433832795
v3_ref = ~1.01494160640965362502
catalan_ref = ~0.91596559417721901505

# 1. Clausen Cl_2 special values, periodicity, odd symmetry, and duplication
lob_close("clausen2(0)", Special.clausen2(~0.0), ~0.0, ~1.0e-15)
lob_close("clausen2(pi)", Special.clausen2(pi), ~0.0, ~1.0e-15)
lob_close("clausen2(pi/2) = Catalan G", Special.clausen2(~0.5 * pi), catalan_ref)
lob_close("clausen2(pi/3) = v_3", Special.clausen2(pi / ~3.0), v3_ref)
lob_close("clausen2(2*pi/3) = (2/3)*v_3", Special.clausen2(~2.0 * pi / ~3.0), (~2.0 / ~3.0) * v3_ref)
lob_close("clausen2 odd symmetry", Special.clausen2(~-0.73), ~0.0 - Special.clausen2(~0.73), ~1.0e-15)
lob_close("clausen2 2*pi-periodicity", Special.clausen2(~1.1 + ~4.0 * pi), Special.clausen2(~1.1), ~1.0e-14)
lob_close("clausen2 branch continuity at 2*pi/3",
          Special.clausen2(~2.0 * pi / ~3.0 - ~1.0e-12),
          Special.clausen2(~2.0 * pi / ~3.0 + ~1.0e-12), ~1.0e-11)

# 2. Lobachevsky Lambda special values and duplication identity Lambda(2t) = 2*Lambda(t) + 2*Lambda(t + pi/2)
lob_close("lobachevsky(pi/3) = v_3/3", Special.lobachevsky(pi / ~3.0), v3_ref / ~3.0)
lob_close("lobachevsky(pi/6) = v_3/2", Special.lobachevsky(pi / ~6.0), ~0.5 * v3_ref)
lob_close("lobachevsky(pi/4) = G/2", Special.lobachevsky(~0.25 * pi), ~0.5 * catalan_ref)
lob_close("lobachevsky duplication (t = 0.7)",
          Special.lobachevsky(~1.4),
          ~2.0 * (Special.lobachevsky(~0.7) + Special.lobachevsky(~0.7 + ~0.5 * pi)), ~1.0e-14)

# 3. Bloch-Wigner D(z): special points, conjugation, inversion, 6-fold symmetry, and 5-term relation
lob_close("bloch_wigner(exp(i*pi/3)) = v_3", Special.bloch_wigner(~0.5, Math.sqrt(~3.0) / ~2.0), v3_ref)
lob_close("bloch_wigner(i) = Catalan G", Special.bloch_wigner(~0.0, ~1.0), catalan_ref)
lob_close("bloch_wigner(real) = 0", Special.bloch_wigner(~0.37, ~0.0), ~0.0, ~1.0e-15)
xr = ~0.35
yi = ~0.82
r2 = xr * xr + yi * yi
lob_close("bloch_wigner conjugation D(zbar) = -D(z)",
          Special.bloch_wigner(xr, ~0.0 - yi), ~0.0 - Special.bloch_wigner(xr, yi), ~1.0e-14)
lob_close("bloch_wigner inversion D(1/z) = -D(z)",
          Special.bloch_wigner(xr / r2, (~0.0 - yi) / r2), ~0.0 - Special.bloch_wigner(xr, yi), ~1.0e-14)
lob_close("bloch_wigner reflection D(1-z) = -D(z)",
          Special.bloch_wigner(~1.0 - xr, ~0.0 - yi), ~0.0 - Special.bloch_wigner(xr, yi), ~1.0e-14)

# 5-term Abel/Rogers relation: D(x) + D(y) + D((1-x)/(1-xy)) + D(1-xy) + D((1-y)/(1-xy)) = 0
ax = ~0.3
ay = ~0.5
bx = ~-0.2
by = ~0.4
# p = 1 - x*y
px = ~1.0 - (ax * bx - ay * by)
py = ~0.0 - (ax * by + ay * bx)
p2 = px * px + py * py
# q1 = (1 - x) / (1 - x*y)
u1x = ~1.0 - ax
u1y = ~0.0 - ay
q1x = (u1x * px + u1y * py) / p2
q1y = (u1y * px - u1x * py) / p2
# q2 = (1 - y) / (1 - x*y)
u2x = ~1.0 - bx
u2y = ~0.0 - by
q2x = (u2x * px + u2y * py) / p2
q2y = (u2y * px - u2x * py) / p2
five_term = (
  Special.bloch_wigner(ax, ay) +
  Special.bloch_wigner(bx, by) +
  Special.bloch_wigner(q1x, q1y) +
  Special.bloch_wigner(px, py) +
  Special.bloch_wigner(q2x, q2y))
lob_close("bloch_wigner 5-term relation", five_term, ~0.0, ~1.0e-13)

# 4. Regular hyperbolic tetrahedron volume V_3(alpha) and Schlafli derivative check
lob_close("V_3(pi/3) = v_3", Special.regular_tetrahedron_volume(pi / ~3.0), v3_ref)
lob_close("V_3(arccos(1/3)) = 0", Special.regular_tetrahedron_volume(Math.acos(~1.0 / ~3.0)), ~0.0, ~1.0e-14)
al = ~1.12
h = ~1.0e-6
dv = (Special.regular_tetrahedron_volume(al + h) - Special.regular_tetrahedron_volume(al - h)) / (~2.0 * h)
ca = Math.cos(al)
xx = ca / (~1.0 - ~2.0 * ca)
want_dv = ~-3.0 * Math.log(xx + Math.sqrt(xx * xx - ~1.0))
lob_close("V_3'(1.12) = -3 acosh(cos(a)/(1-2cos(a)))", dv, want_dv, ~1.0e-8)

# 5. Regular ideal hyperbolic n-simplex volumes v_n (Haagerup-Munkholm / Milnor reference values)
lob_close("v_2 = pi", Special.ideal_simplex_volume(2), pi)
lob_close("v_3 = 3 Lambda(pi/3)", Special.ideal_simplex_volume(3), v3_ref)
lob_close("v_4", Special.ideal_simplex_volume(4), ~0.2688956601693112, ~1.0e-13)
lob_close("v_5", Special.ideal_simplex_volume(5), ~0.0575647193006411, ~1.0e-12)
lob_close("v_6", Special.ideal_simplex_volume(6), ~0.0102392768667950, ~1.0e-12)
lob_close("v_7", Special.ideal_simplex_volume(7), ~0.0015528659048402, ~1.0e-12)
lob_close("v_8", Special.ideal_simplex_volume(8), ~0.0002049768681203, ~1.0e-12)
lob_close("v_10", Special.ideal_simplex_volume(10), ~2.505247829838e-6, ~1.0e-11)
lob_close("v_12", Special.ideal_simplex_volume(12), ~2.057788650387e-8, ~1.0e-11)
