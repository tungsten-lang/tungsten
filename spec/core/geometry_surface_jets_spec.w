# SurfaceJets: Brioschi, cross4 and the second-form frame of a surface in R^4.

use core/geometry/surface_jets

-> jets_abs(value)
  value < ~0.0 ? ~0.0 - value : value

-> jets_close(name, got, want, tolerance = ~1.0e-13)
  if jets_abs(got - want) > tolerance * (~1.0 + jets_abs(want))
    raise ("FAIL " + name + ": got " + got.to_s + ", want " + want.to_s)
  << "PASS " + name

# round sphere E = 1, F = 0, G = sin²x: K = 1, so K·det = sin²x
x = ~1.0
sx = Math.sin(x)
cx = Math.cos(x)
jets_close("brioschi on the unit sphere", SurfaceJets.brioschi_k_det(~1.0, ~0.0, sx * sx, ~0.0, ~0.0, ~0.0, ~0.0, ~2.0 * sx * cx, ~0.0, ~0.0, ~0.0, ~2.0 * (cx * cx - sx * sx)), sx * sx)
jets_close("gauss curvature of the unit sphere", SurfaceJets.gauss_curvature(~1.0, ~0.0, sx * sx, ~0.0, ~0.0, ~0.0, ~0.0, ~2.0 * sx * cx, ~0.0, ~0.0, ~0.0, ~2.0 * (cx * cx - sx * sx)), ~1.0)
# cross4 is orthogonal to its arguments and pairs to the determinant
a = [~1.0, ~2.0, ~0.5, ~-1.0]
b = [~0.0, ~1.0, ~3.0, ~2.0]
d = [~2.0, ~-1.0, ~1.0, ~0.0]
w = [~0.3, ~0.7, ~-0.2, ~1.1]
c = SurfaceJets.cross4(a, b, d)
jets_close("cross4 ⊥ a", SurfaceJets.dot4(c, a), ~0.0)
jets_close("cross4 ⊥ b", SurfaceJets.dot4(c, b), ~0.0)
jets_close("cross4 ⊥ d", SurfaceJets.dot4(c, d), ~0.0)
e4 = SurfaceJets.cross4([~1.0, ~0.0, ~0.0, ~0.0], [~0.0, ~1.0, ~0.0, ~0.0], [~0.0, ~0.0, ~1.0, ~0.0])
jets_close("cross4(e1, e2, e3) = e4", e4[3], ~1.0)
# the flat torus (2cos(x + y), 2sin(x + y), cos y, sin y) in S³(√5): K = 0, det g = 4, and k + N² = det g/5 = 4/5
s = ~0.7
y = ~0.4
fx = [~-2.0 * Math.sin(s), ~2.0 * Math.cos(s), ~0.0, ~0.0]
fy = [~-2.0 * Math.sin(s), ~2.0 * Math.cos(s), ~0.0 - Math.sin(y), Math.cos(y)]
fxx = [~-2.0 * Math.cos(s), ~-2.0 * Math.sin(s), ~0.0, ~0.0]
fyy = [~-2.0 * Math.cos(s), ~-2.0 * Math.sin(s), ~0.0 - Math.cos(y), ~0.0 - Math.sin(y)]
fr = SurfaceJets.second_form_frame(fx, fy, fxx, fxx, fyy)
jets_close("flat torus: k = K det g = 0", fr[5], ~0.0)
jets_close("flat torus: k + N² = 4/5", fr[5] + fr[2] * fr[2], ~0.8)
jets_close("flat torus: S² = |G_yy|² = 5 (G_yy is normal)", fr[0] * fr[0], ~5.0)
