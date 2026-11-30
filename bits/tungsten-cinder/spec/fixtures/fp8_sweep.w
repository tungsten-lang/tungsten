# Fixture for cinder_spec.w "Cinder FP8 typed arrays": stores a dense grid of
# values (every FP8 code of both formats, each halfway point and its
# neighbours) and prints a digest of the decoded results.

a4 = f8_e4m3[1]
a5 = f8_e5m2[1]
sb = StringBuffer(1 << 20)
k = -20
while k <= 17
  m = 0
  while m < 64
    base = (~1.0 + m.to_f() / ~64.0) * (~2.0 ** k.to_f())
    offs = [~0.0, ~1.0e-12, ~-1.0e-12]
    oi = 0
    while oi < 3
      x = base * (~1.0 + offs[oi])
      sgn = 0
      while sgn < 2
        v = sgn == 0 ? x : ~0.0 - x
        a4[0] = v
        a5[0] = v
        sb << a4[0].to_s() << " " << a5[0].to_s() << "\n"
        sgn += 1
      oi += 1
    m += 1
  k += 1
a4[0] = ~1.0 / ~0.0
a5[0] = ~0.0 / ~0.0
sb << a4[0].to_s() << " " << a5[0].to_s() << "\n"
<< sb.to_s().size()
<< sb.to_s().hash()
