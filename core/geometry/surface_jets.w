# SurfaceJets — pointwise algebra of a parametrised surface from its jets.
#
# Added 2026-12-08 from the OpenAI-family ladder 333 (smooth isometric immersions of surfaces into R^4).
#
#   brioschi_k_det  K·(EG − F²) from the metric E, F, G and its first and second partials (Brioschi's formula);
#   cross4          the vector c(a, b, d) of R^4 with <cross4(a, b, d), w> = det(a, b, d, w);
#   second_form_frame
#                   for a surface in R^4 with jets F_x, F_y, F_xx, F_xy, F_yy (B_yy ≠ 0): the normal frame (n*, m*), n* the unit
#                   normal part of F_yy and m* = cross4(e_x, e_y, n*), and the second form in it,
#                     B_yy = (S, 0),  B_xy = (D, N),  B_xx = (b, L),
#                   with k = S b − D² − N² = K det g (Gauss).  The paper's "exact second form" reads b = (k + D² + N²)/S, so
#                   S<B(u, u), n*> = (D u_x + S u_y)² + (k + N²) u_x² and the n*-part of B is definite iff k + N² > 0.
#                   Returns [S, D, N, b, L, k].

+ SurfaceJets
  -> .brioschi_k_det(e, f, g, ex, ey, fx, fy, gx, gy, eyy, fxy, gxx)
    a11 = ~-0.5 * eyy + fxy - ~0.5 * gxx
    a12 = ~0.5 * ex
    a13 = fx - ~0.5 * ey
    a21 = fy - ~0.5 * gx
    a31 = ~0.5 * gy
    da = a11 * (e * g - f * f) - a12 * (a21 * g - f * a31) + a13 * (a21 * f - e * a31)
    b12 = ~0.5 * ey
    b13 = ~0.5 * gx
    db = ~0.0 - b12 * (b12 * g - f * b13) + b13 * (b12 * f - e * b13)
    (da - db) / (e * g - f * f)

  -> .gauss_curvature(e, f, g, ex, ey, fx, fy, gx, gy, eyy, fxy, gxx)
    SurfaceJets.brioschi_k_det(e, f, g, ex, ey, fx, fy, gx, gy, eyy, fxy, gxx) / (e * g - f * f)

  -> .dot4(a, b)
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3]

  -> .cross4(a, b, d)
    m01 = a[0] * b[1] - a[1] * b[0]
    m02 = a[0] * b[2] - a[2] * b[0]
    m03 = a[0] * b[3] - a[3] * b[0]
    m12 = a[1] * b[2] - a[2] * b[1]
    m13 = a[1] * b[3] - a[3] * b[1]
    m23 = a[2] * b[3] - a[3] * b[2]
    [~0.0 - (d[1] * m23 - d[2] * m13 + d[3] * m12),
     d[0] * m23 - d[2] * m03 + d[3] * m02,
     ~0.0 - (d[0] * m13 - d[1] * m03 + d[3] * m01),
     d[0] * m12 - d[1] * m02 + d[2] * m01]

  -> .second_form_frame(fx, fy, fxx, fxy, fyy)
    nx = Math.sqrt(SurfaceJets.dot4(fx, fx))
    ex = [fx[0] / nx, fx[1] / nx, fx[2] / nx, fx[3] / nx]
    c = SurfaceJets.dot4(fy, ex)
    ey = [fy[0] - c * ex[0], fy[1] - c * ex[1], fy[2] - c * ex[2], fy[3] - c * ex[3]]
    ny = Math.sqrt(SurfaceJets.dot4(ey, ey))
    ey = [ey[0] / ny, ey[1] / ny, ey[2] / ny, ey[3] / ny]
    c1 = SurfaceJets.dot4(fyy, ex)
    c2 = SurfaceJets.dot4(fyy, ey)
    nn = [fyy[0] - c1 * ex[0] - c2 * ey[0], fyy[1] - c1 * ex[1] - c2 * ey[1],
          fyy[2] - c1 * ex[2] - c2 * ey[2], fyy[3] - c1 * ex[3] - c2 * ey[3]]
    s = Math.sqrt(SurfaceJets.dot4(nn, nn))
    nn = [nn[0] / s, nn[1] / s, nn[2] / s, nn[3] / s]
    mm = SurfaceJets.cross4(ex, ey, nn)
    d = SurfaceJets.dot4(fxy, nn)
    n = SurfaceJets.dot4(fxy, mm)
    b = SurfaceJets.dot4(fxx, nn)
    l = SurfaceJets.dot4(fxx, mm)
    [s, d, n, b, l, s * b - d * d - n * n]
