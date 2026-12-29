# Exercise signed views, truncated high limbs, full carries, and both
# sides of the scratch limit. Construct the reference with products.
-> check_short_power(x)
  base = x ## big
  square = base * base
  cube = square * base
  fourth = square * square
  fifth = fourth * base
  neg = -base ## big
  raise "cube" if base ** 3 != cube
  raise "negative cube" if neg ** 3 != -cube
  raise "fourth" if neg ** 4 != fourth
  raise "fifth" if base ** 5 != fifth
  raise "negative fifth" if neg ** 5 != -fifth
  raise "fallback" if neg ** 6 != cube * cube
  raise "borrowed base" if base != x || -neg != x

[1, 2, 3, 4, 8, 15, 16, 17].each ->(n)
  check_short_power((1 << (64 * n)) - 1)
  check_short_power((1 << (64 * (n - 1))) + 17)
  check_short_power(1 << (64 * (n - 1)))

-> check_word_product(x)
  wide = x ## big
  word = ((1 << 64) - 1) ## big
  scaled = (wide << 64) - wide
  raise "right word" if wide * word != scaled
  raise "left word" if word * wide != scaled
  raise "sign view" if (-wide) * word != -scaled
  low = (1 << 49) ## big
  raise "short word" if wide * low != (wide << 49)
  raise "shared input" if wide != x

[8, 9, 13, 15, 16, 17, 23, 24, 31, 32, 33, 40, 48, 63, 64, 65, 128].each ->(n)
  check_word_product((1 << (64 * n)) - 1)
  check_word_product((1 << (64 * (n - 1))) + 1)

# One constant path for counts 1..63. Counts at either boundary
# and variable counts retain normal signed shift dispatch.
-> check_shift_counts(x, k)
  a = x ## big
  raise "one bit" if (a << 1) != x + x
  raise "full limb" if (a << 64) != (x * (1 << 64))
  raise "last bit" if (a << 63) != (x * (1 << 63))
  raise "negative view" if ((-a) << 13) != -(x * 8192)
  raise "identity" if (a << 0) != x
  raise "dynamic" if (a << k) != (a << 13)
  raise "source" if a != x

[0, 17, -17, (1 << 48), (1 << 255) + 3, (1 << 1024) - 1].each ->(x)
  check_shift_counts(x, 13)
# Distinct neighboring words catch a misplaced carry stream. Exercise
# the first vector group, later groups and both scalar boundaries.
radix = 1 << 64
[7, 8, 9, 15, 16, 17, 23, 24, 25, 64].each ->(n)
  pattern = 0
  n.times ->(i)
    pattern = pattern * radix + ((i + 1) << 51) + (i * 37 + 5)
  check_shift_counts(pattern, 13)
  check_shift_counts(pattern + (1 << (n * 64 - 1)), 13)
<< "PASS BigInt powers, word products and sub-limb shifts"
