# The first wide shift uses fresh storage. Subsequent shifts cross
# allocation buckets, with and without a carry into the final word.
-> shifted_counter(start, width, n)
  a = start << width ## big
  i = 0 ## i64
  while i < n
    a += 1
    i += 1
  a

first = shifted_counter(1, 4096, 500000)
raise "fresh shift" if first != 2 ** 4096 + 500000
# Constant shifts go through the whole-word inliner. Retain the seed
# through a second allocation to check the sign, ownership and zero prefix.
literal = 1 << 4096 ## big
negative = -17 << 2048 ## big
raise "constant negative shift" if negative != -17 * (2 ** 2048)
raise "constant zero shift" if (0 << 4096) != 0
[64, 65, 127, 128, 256, 511, 512, 1023, 2048, 4096, 4097, 8191, 8192].each ->(width)
  scale = 2 ** width
  [1, -1, 140737488355327, -140737488355328].each ->(seed)
    [0, 1, 13].each ->(n)
      value = shifted_counter(seed, width, n)
      raise "shift prefix [seed] [width] [n]" if value != seed * scale + n
raise "constant seed was recycled" if literal != 2 ** 4096
raise "retained result" if first != 2 ** 4096 + 500000
<< "shifted counter OK"
