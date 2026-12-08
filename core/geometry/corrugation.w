# Corrugation — the velocity loop of an oscillatory (Nash–Kuiper type) metric addition: the periodic corrector's closure and the
# density of the shifted turn loop.
#
# Added 2026-12-08 from the OpenAI-family ladder 333, round 6 (smooth isometric immersions of closed surfaces into R^4; the
# preprint's eq:covariance-solve in its primitive-realization section and the turn loop of its velocity-loop section). The
# Satori prelude module corrugation_loop proves the algebra.
#
#   covariance_solve(v1, v2, r0)
#       a loop V(θ_k) = (v1[k], v2[k]) in a plane, sampled at N equally spaced θ_k = 2πk/N with |V| = R constant, and a right side
#       r0 (its mean is removed). Returns W, a mean-zero loop in the plane with Π(V·W) = Π r0 (Π removes the mean):
#         v = ⟨V⟩, Σ = ⟨(V − v) ⊗ (V − v)⟩, 𝖬 = Id − Σ/R², m = 𝖬⁻¹⟨V r̃0⟩, h1 = r̃0 + (V − v)·m/R², W = (V h1 − m)/R²,
#       r̃0 = r0 − ⟨r0⟩; R² is taken as ⟨|V|²⟩. 𝖬 is positive definite unless V is constant. The result is flat:
#       [w1[0..N−1], w2[0..N−1], m1, m2, det 𝖬], length 2N + 3.
#   shifted_density(h, a)
#       the density ρ(t) = 1 + c1 cos t + c2 cos 2t that keeps the mean of the turn loop α = h + a cos t equal to J0(a) e₁, i.e.
#       ⟨ρ e^{iα}⟩_t = J0(a): c1 = −J0 sin h / J1, c2 = J0 (1 − cos h) / J2 (Bessel functions of a). Returns [c1, c2, min_t ρ]
#       (the minimum on 720 equally spaced t; the density is admissible only where it is positive).

+ Corrugation
  -> .covariance_solve(v1, v2, r0)
    n = v1.size
    mv1 = ~0.0
    mv2 = ~0.0
    mr = ~0.0
    rr = ~0.0
    k = 0
    while k < n
      mv1 = mv1 + v1[k] / n
      mv2 = mv2 + v2[k] / n
      mr = mr + r0[k] / n
      rr = rr + (v1[k] * v1[k] + v2[k] * v2[k]) / n
      k += 1
    s11 = ~0.0
    s12 = ~0.0
    s22 = ~0.0
    b1 = ~0.0
    b2 = ~0.0
    k = 0
    while k < n
      d1 = v1[k] - mv1
      d2 = v2[k] - mv2
      s11 = s11 + d1 * d1 / n
      s12 = s12 + d1 * d2 / n
      s22 = s22 + d2 * d2 / n
      b1 = b1 + v1[k] * (r0[k] - mr) / n
      b2 = b2 + v2[k] * (r0[k] - mr) / n
      k += 1
    m11 = ~1.0 - s11 / rr
    m12 = ~0.0 - s12 / rr
    m22 = ~1.0 - s22 / rr
    dt = m11 * m22 - m12 * m12
    m1 = (m22 * b1 - m12 * b2) / dt
    m2 = (m11 * b2 - m12 * b1) / dt
    out = f64[2 * n + 3]
    k = 0
    while k < n
      h1 = (r0[k] - mr) + ((v1[k] - mv1) * m1 + (v2[k] - mv2) * m2) / rr
      out[k] = (v1[k] * h1 - m1) / rr
      out[n + k] = (v2[k] * h1 - m2) / rr
      k += 1
    out[2 * n] = m1
    out[2 * n + 1] = m2
    out[2 * n + 2] = dt
    out

  -> .shifted_density(h, a)
    j0 = Special.bessel_jn(0, a)
    c1 = ~0.0 - j0 * Math.sin(h) / Special.bessel_jn(1, a)
    c2 = j0 * (~1.0 - Math.cos(h)) / Special.bessel_jn(2, a)
    lo = ~1.0e300
    k = 0
    while k < 720
      t = ~6.283185307179586 * k / 720
      r = ~1.0 + c1 * Math.cos(t) + c2 * Math.cos(~2.0 * t)
      if r < lo
        lo = r
      k += 1
    [c1, c2, lo]
