# A 128-bit argument takes two registers, or two words of the stack when
# fewer than two are left. x86-64 code from Cinder used to pass its lower half
# only, which also moved every argument behind it.
-> first(a, k) (i128 i64) i64
  (a >> 64) ## i64
-> behind(k, a, m) (i64 i128 i64) i64
  ((a >> 64) ## i64) * 1000 + k * 10 + m
-> two(a, b) (i128 i128) i128
  a - b
-> spilled(a, b, c, d, e, w, f, g) (i64 i64 i64 i64 i64 i128 i64 i64) i64
  ((w >> 64) ## i64) * 10000000 + a * 1000000 + b * 100000 + c * 10000 + d * 1000 + e * 100 + f * 10 + g
-> three(a, b, c, k) (i128 i128 i128 i64) i64
  ((a >> 64) ## i64) * 1000 + ((b >> 64) ## i64) * 100 + ((c >> 64) ## i64) * 10 + k
-> odd_word(a, b, c, d, e, f, g, w, h) (i64 i64 i64 i64 i64 i64 i64 i128 i64) i64
  ((w >> 64) ## i64) * 100 + g * 10 + h
-> with_float(x, w, y) (f64 i128 f64) f64
  x + ((w >> 64) ## i64) * ~10.0 + y
-> wide(n) (i64) i128
  ((n ## i128) << 64) + 5
-> run(one, nine) (i64 i64)
  << "first [first(wide(7), 3)]"
  << "behind [behind(4, wide(7), nine)]"
  << "two [two(wide(3), wide(nine))]"
  << "spilled [spilled(one, 2, 3, 4, 5, wide(8), 6, 7)]"
  << "three [three(wide(one), wide(2), wide(3), 4)]"
  << "odd_word [odd_word(one, 2, 3, 4, 5, 6, 7, wide(8), nine)]"
  << "with_float [with_float(~0.5, wide(nine), ~0.25)]"
run(1, 9)
