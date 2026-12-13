# Reproducible proposal streams. Each worker owns a nonzero seed.
-> wassat_xorshift32(rng) (i64[]) i64
  x = rng[0] ## i64
  x ^= (x << 13) & 4294967295
  x ^= x >> 17
  x ^= (x << 5) & 4294967295
  rng[0] = x
  x
