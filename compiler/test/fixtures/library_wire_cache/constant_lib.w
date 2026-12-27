# The call at startup keeps this file out of the cached cohort.
CONSTANT_LIB_TABLE = [3, 1, 2].sort()

CONSTANT_LIB_LIMIT = 700
CONSTANT_LIB_SCALE = ~1.5
CONSTANT_LIB_MASK = 700 ## i64
CONSTANT_LIB_WIDE = 700_000_000_000_000_000

fn constant_lib_over?(x)
  x > CONSTANT_LIB_LIMIT

fn constant_lib_scaled(x) (f64) f64
  x * CONSTANT_LIB_SCALE

fn constant_lib_masked(x) (i64) i64
  x & CONSTANT_LIB_MASK

fn constant_lib_wide(x) (i64) i64
  x ^ CONSTANT_LIB_WIDE
