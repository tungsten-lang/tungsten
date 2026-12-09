# Corrugation — the velocity loop of an oscillatory (Nash–Kuiper type) metric addition: the periodic corrector's closure,
# 1/ρ-free t-space weighted closure and floored von Mises density solver, and exact L*-uniform crossing minimization.
#
# Added 2026-12-08/09 from the OpenAI-family ladder 333, rounds 6 and 8 (smooth isometric immersions of closed surfaces into R^4;
# the preprint's eq:covariance-solve, velocity-loop, and eq:crossing-components). Satori prelude modules corrugation_loop and
# second_form prove the algebra.
#
#   covariance_solve(v1, v2, r0)
#       a loop V(θ_k) = (v1[k], v2[k]) in a plane, sampled at N equally spaced θ_k = 2πk/N with |V| = R constant, and a right side
#       r0 (its mean is removed). Returns [w1[0..N−1], w2[0..N−1], m1, m2, det 𝖬], length 2N + 3.
#   tspace_covariance_solve(v1, v2, rho, r0_tilde)
#       1/ρ-free t-space companion to covariance_solve: given positive density rho (⟨ρ⟩ = 1) and density-scaled r0_tilde = ρ(V·W₃),
#       returns [w1_tilde[0..N−1], w2_tilde[0..N−1], m1, m2, det 𝖬] with ⟨W̃⟩_t = 0 and V·W̃ = r̃₀ − ρ(v·m)/R² (never divides by ρ).
#   shifted_density(h, a)
#       two-harmonic small-arc density ρ(t) = 1 + c1 cos t + c2 cos 2t keeping ⟨ρ e^{i(h + a cos t)}⟩ = J0(a). Returns [c1, c2, min ρ].
#   vm_loop_density(ct1, ct2, gamma, rho0, out_rho, out_dkr, out_dbr, out_kv)
#       floored von Mises density ρ(t) = ρ₀ + (1 − ρ₀) exp(κ cos(γ(t) − β))/Z solving ⟨ρ e^{iγ}⟩_t = (ct1, ct2) by 2D Newton.
#       Fail-closed (returns −1.0) if ρ₀ violates the uniform convex-hull bound (1 − |c̃|)/(1 + |⟨e^{iγ}⟩|), |det J₀| < 1e−14, or
#       Newton fails to converge. Fills out_rho, ∂_κρ (out_dkr), ∂_βρ (out_dbr), and out_kv = [κ, β, j11, j12, j21, j22, res, ρ_max].
#   vm_loop_density_diff(cty1, cty2, gamma, gy, rho, rho0, dkr, dbr, kv, out_ry)
#       analytic spatial derivative ρ_y (including spatially varying γ_y = A_y cos t terms) from the Newton Jacobian kv.
#       Returns [κ_y, β_y, status] (status < 0 if |det J₀| < 1e−14).
#   crossing_min_l(aj, dn, dm, ktt)
#       exact depressed-cubic minimizer of f(L) = (a_j(a_j + d_n) + L² + d_m L)/√(a_j² + L²) over L ∈ ℝ and min_L Q_{jl}(L), plus
#       the triangle bound a_j − √(d_n² + d_m²) and minimax certificate slack at M_* = √(a_j max(a_j, d_n) + (9/16) d_m²).
#       Returns [min_zh, min_q, paper_lb, mstar_slack, l_min].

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

  -> .tspace_covariance_solve(v1, v2, rho, r0_tilde)
    n = v1.size
    mrho = ~0.0
    mv1 = ~0.0
    mv2 = ~0.0
    mr = ~0.0
    rr = ~0.0
    k = 0
    while k < n
      rk = rho[k]
      mrho = mrho + rk
      mv1 = mv1 + rk * v1[k]
      mv2 = mv2 + rk * v2[k]
      mr = mr + r0_tilde[k]
      rr = rr + rk * (v1[k] * v1[k] + v2[k] * v2[k])
      k += 1
    mv1 = mv1 / mrho
    mv2 = mv2 / mrho
    mu0 = mr / mrho
    rr = rr / mrho
    s11 = ~0.0
    s12 = ~0.0
    s22 = ~0.0
    b1 = ~0.0
    b2 = ~0.0
    k = 0
    while k < n
      rk = rho[k]
      rt0 = r0_tilde[k] - rk * mu0
      d1 = v1[k] - mv1
      d2 = v2[k] - mv2
      s11 = s11 + rk * d1 * d1
      s12 = s12 + rk * d1 * d2
      s22 = s22 + rk * d2 * d2
      b1 = b1 + v1[k] * rt0
      b2 = b2 + v2[k] * rt0
      k += 1
    s11 = s11 / mrho
    s12 = s12 / mrho
    s22 = s22 / mrho
    b1 = b1 / mrho
    b2 = b2 / mrho
    m11 = ~1.0 - s11 / rr
    m12 = ~0.0 - s12 / rr
    m22 = ~1.0 - s22 / rr
    dt = m11 * m22 - m12 * m12
    out = f64[2 * n + 3]
    if dt.abs < ~1.0e-14
      out[2 * n + 2] = ~0.0
      return out
    m1 = (m22 * b1 - m12 * b2) / dt
    m2 = (m11 * b2 - m12 * b1) / dt
    k = 0
    while k < n
      rk = rho[k]
      rt0 = r0_tilde[k] - rk * mu0
      h1t = rt0 + rk * ((v1[k] - mv1) * m1 + (v2[k] - mv2) * m2) / rr
      out[k] = (v1[k] * h1t - rk * m1) / rr
      out[n + k] = (v2[k] * h1t - rk * m2) / rr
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

  -> .vm_loop_density(ct1, ct2, gamma, rho0, out_rho, out_dkr, out_dbr, out_kv)
    nt = gamma.size
    cg = f64[nt]
    sg = f64[nt]
    mc = ~0.0
    ms = ~0.0
    k = 0
    while k < nt
      cg[k] = Math.cos(gamma[k])
      sg[k] = Math.sin(gamma[k])
      mc = mc + cg[k]
      ms = ms + sg[k]
      k += 1
    mc = mc / nt
    ms = ms / nt
    cnorm = Math.sqrt(ct1 * ct1 + ct2 * ct2)
    mnorm = Math.sqrt(mc * mc + ms * ms)
    # fail-closed convex-hull check: |c̃ − ρ₀ ⟨e^{iγ}⟩| < 1 − ρ₀ (and ρ₀ > 0)
    dx = ct1 - rho0 * mc
    dy = ct2 - rho0 * ms
    if rho0 <= ~0.0 || rho0 >= ~1.0 || Math.sqrt(dx * dx + dy * dy) >= (~1.0 - rho0) * (~1.0 - ~1.0e-12)
      out_kv[6] = ~-1.0
      return ~-1.0
    ka = out_kv[0]
    be = out_kv[1]
    if ka <= ~0.0
      be = Math.atan2(ct2, ct1)
      u = (~1.0 - cnorm) / (~1.0 - rho0)
      if u < ~1.0e-4
        u = ~1.0e-4
      ka = ~0.5 / u
      if ka < ~1.0
        ka = ~1.0
    mu = f64[nt]
    uc = f64[nt]
    us = f64[nt]
    res = ~1.0
    j11 = ~0.0
    j12 = ~0.0
    j21 = ~0.0
    j22 = ~0.0
    rmx = ~0.0
    ok = 0
    it = 0
    while it < 80
      mx = ~-1.0e300
      k = 0
      while k < nt
        d = gamma[k] - be
        uc[k] = Math.cos(d)
        us[k] = Math.sin(d)
        v = ka * uc[k]
        if v > mx
          mx = v
        k += 1
      zz = ~0.0
      k = 0
      while k < nt
        e = Math.exp(ka * uc[k] - mx)
        mu[k] = e
        zz = zz + e
        k += 1
      zz = zz / nt
      au = ~0.0
      as = ~0.0
      m1 = ~0.0
      m2 = ~0.0
      rmx = ~0.0
      k = 0
      while k < nt
        mk = mu[k] / zz
        mu[k] = mk
        rk = rho0 + (~1.0 - rho0) * mk
        out_rho[k] = rk
        if rk > rmx
          rmx = rk
        au = au + mk * uc[k]
        as = as + mk * us[k]
        m1 = m1 + rk * cg[k]
        m2 = m2 + rk * sg[k]
        k += 1
      au = au / nt
      as = as / nt
      f1 = m1 / nt - ct1
      f2 = m2 / nt - ct2
      res = Math.sqrt(f1 * f1 + f2 * f2)
      j11 = ~0.0
      j12 = ~0.0
      j21 = ~0.0
      j22 = ~0.0
      k = 0
      while k < nt
        dk = (~1.0 - rho0) * mu[k] * (uc[k] - au)
        db = (~1.0 - rho0) * ka * mu[k] * (us[k] - as)
        out_dkr[k] = dk
        out_dbr[k] = db
        j11 = j11 + dk * cg[k]
        j12 = j12 + db * cg[k]
        j21 = j21 + dk * sg[k]
        j22 = j22 + db * sg[k]
        k += 1
      j11 = j11 / nt
      j12 = j12 / nt
      j21 = j21 / nt
      j22 = j22 / nt
      if res < ~1.0e-13
        ok = 1
        it = 80
      else
        det = j11 * j22 - j12 * j21
        if det.abs < ~1.0e-14
          out_kv[6] = ~-1.0
          return ~-1.0
        dka = ~0.0 - (j22 * f1 - j12 * f2) / det
        dbe = ~0.0 - (~0.0 - j21 * f1 + j11 * f2) / det
        scl = ~1.0
        if dka.abs > ~5.0
          scl = ~5.0 / dka.abs
        if dbe.abs * scl > ~0.4
          scl = ~0.4 / dbe.abs
        if ka + scl * dka < ~0.05
          scl = (~0.05 - ka) / dka
        ka = ka + scl * dka
        be = be + scl * dbe
        it += 1
    out_kv[0] = ka
    out_kv[1] = be
    out_kv[2] = j11
    out_kv[3] = j12
    out_kv[4] = j21
    out_kv[5] = j22
    out_kv[6] = res
    out_kv[7] = rmx
    if ok == 0
      out_kv[6] = ~-1.0
      return ~-1.0
    res

  -> .vm_loop_density_diff(cty1, cty2, gamma, gy, rho, rho0, dkr, dbr, kv, out_ry)
    nt = gamma.size
    ka = kv[0]
    be = kv[1]
    det = kv[2] * kv[5] - kv[3] * kv[4]
    if det.abs < ~1.0e-14 || (~1.0 - rho0).abs < ~1.0e-14
      return [~0.0, ~0.0, ~-1.0]
    # ∂_y ρ|_{κ,β} = −(1 − ρ₀) κ μ̂ (γ_y sin(γ − β) − ⟨μ̂ γ_y sin(γ − β)⟩)
    gs = f64[nt]
    mu = f64[nt]
    ags = ~0.0
    k = 0
    while k < nt
      mk = (rho[k] - rho0) / (~1.0 - rho0)
      mu[k] = mk
      gsk = gy[k] * Math.sin(gamma[k] - be)
      gs[k] = gsk
      ags = ags + mk * gsk
      k += 1
    ags = ags / nt
    drg = f64[nt]
    r1 = ~0.0
    r2 = ~0.0
    k = 0
    while k < nt
      dk = ~0.0 - (~1.0 - rho0) * ka * mu[k] * (gs[k] - ags)
      drg[k] = dk
      cg = Math.cos(gamma[k])
      sg = Math.sin(gamma[k])
      r1 = r1 + dk * cg - rho[k] * gy[k] * sg
      r2 = r2 + dk * sg + rho[k] * gy[k] * cg
      k += 1
    rhs1 = cty1 - r1 / nt
    rhs2 = cty2 - r2 / nt
    ky = (kv[5] * rhs1 - kv[3] * rhs2) / det
    by = (~0.0 - kv[4] * rhs1 + kv[2] * rhs2) / det
    k = 0
    while k < nt
      out_ry[k] = drg[k] + dkr[k] * ky + dbr[k] * by
      k += 1
    [ky, by, ~0.0]

  -> .crossing_min_l(aj, dn, dm, ktt)
    deln = Math.sqrt(dn * dn + dm * dm)
    plb = aj - deln
    tau = ~0.0
    if ktt < ~0.0
      tau = Math.sqrt(~0.0 - ktt)
    lmin = ~0.0
    min_zh = ~0.0 - dm.abs
    if aj != ~0.0
      pp = aj * (aj - dn)
      qq = aj * aj * dm
      disc = ~0.25 * qq * qq + pp * pp * pp / ~27.0
      if disc >= ~0.0
        sqd = Math.sqrt(disc)
        u1 = ~-0.5 * qq + sqd
        u2 = ~-0.5 * qq - sqd
        c1 = u1 > ~0.0 ? Math.pow(u1, ~1.0 / ~3.0) : (u1 < ~0.0 ? ~0.0 - Math.pow(~0.0 - u1, ~1.0 / ~3.0) : ~0.0)
        c2 = u2 > ~0.0 ? Math.pow(u2, ~1.0 / ~3.0) : (u2 < ~0.0 ? ~0.0 - Math.pow(~0.0 - u2, ~1.0 / ~3.0) : ~0.0)
        lmin = c1 + c2
        it = 0
        while it < 3
          fv = lmin * lmin * lmin + pp * lmin + qq
          fp = ~3.0 * lmin * lmin + pp
          if fp.abs > ~1.0e-30
            lmin = lmin - fv / fp
          it += 1
        min_zh = (aj * (aj + dn) + lmin * lmin + dm * lmin) / Math.sqrt(aj * aj + lmin * lmin)
      else
        amp = ~2.0 * Math.sqrt(~0.0 - pp / ~3.0)
        arg = (~1.5 * qq / pp) * Math.sqrt(~-3.0 / pp)
        if arg > ~1.0
          arg = ~1.0
        if arg < ~-1.0
          arg = ~-1.0
        th0 = Math.acos(arg)
        min_zh = ~1.0e30
        r = 0
        while r < 3
          lr = amp * Math.cos((th0 + ~6.283185307179586 * r) / ~3.0)
          fv = (aj * (aj + dn) + lr * lr + dm * lr) / Math.sqrt(aj * aj + lr * lr)
          if fv < min_zh
            min_zh = fv
            lmin = lr
          r += 1
    min_q = ktt
    if min_zh > ~0.0
      min_q = min_zh * min_zh + ktt
    slack = ~-1.0
    if aj > ~0.0
      mx = aj
      if dn > mx
        mx = dn
      ms2 = aj * mx + ~0.5625 * dm * dm
      if ms2 > ~0.0
        ms = Math.sqrt(ms2)
        if ~2.0 * ms > tau
          slack = (~2.0 * ms - tau) * (~2.0 * ms * aj * (aj + dn) - tau * (aj * aj + ms2)) - ms2 * dm * dm
    [min_zh, min_q, plb, slack, lmin]
