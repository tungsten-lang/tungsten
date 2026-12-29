# Exercise an inferred big local, including the immediate fallback and
# ordinary multiplication of two distinct values of the same size.
-> inferred_square(input)
  x = input ## big
  x * x

-> bignum_square(input)
  x = input ## bignum
  x * x

-> inferred_product(left, right)
  x = left ## big
  y = right ## big
  x * y

-> shifted_seed(word, bits)
  word << bits

# The first wide shift starts with an empty cache. Check every zero
# below the top limb before testing reuse with different signs and carries.
seed = shifted_seed(1, 4096)
raise "cold shift" if (seed >> 4096) != 1 || seed % (1 << 4095) != 0
raise "cold shift low words" if (seed >> 4095) != 2
raise "incremented seed" if (seed + 500000) - seed != 500000

[0, 1, -1, 37, -912345, 140737488355327].each ->(x)
  raise "immediate [x]" if inferred_square(x) != x ** 2
  raise "bignum [x]" if bignum_square(x) != x ** 2

# Use (p ± 3)^2 = p^2 ± 6p + 9, including the boundary between
# each fixed square leaf and the general path.
[63, 64, 127, 128, 191, 192, 255, 256, 319, 320, 383, 384, 447, 448, 511, 512, 1023].each ->(bits)
  p = 1 << bits
  pp = 1 << (2 * bits)
  x = p + 3
  y = p - 3
  raise "square [bits]" if inferred_square(x) != pp + 6 * p + 9
  raise "borrow [bits]" if inferred_square(y) != pp - 6 * p + 9
  raise "sign [bits]" if inferred_square(-x) != pp + 6 * p + 9
  raise "distinct [bits]" if inferred_product(x, y) != pp - 9
  raise "unchanged [bits]" if x - y != 6

[64, 65, 126, 127, 128, 191, 192, 255, 511, 512, 959, 1023, 1087, 2047, 4095, 4096, 4097].each ->(bits)
  factor = 4294967296 ## big
  scale = (1 << (bits - 32)) * factor
  [0, 1, -1, 13, -17, 140737488355327, -140737488355328].each ->(word)
    raise "shift [word] [bits]" if shifted_seed(word, bits) != word * scale

<< "PASS shifted seeds and inferred squares"
