# spec: compiled -- typed sub-limb shifts, same-width remainders and signed views
-> shifted(x, k) (BigInt Int)
  a = x ## big
  a << k

-> residue(x, y) (BigInt BigInt)
  a = x ## big
  b = y ## big
  a % b

# Include the eight-pair scalar/vector boundary, no carry, maximal
# carry, and signed view aliases. Multiplication is the independent oracle.
one = 1 ## big
# Alternate the one-word fallback with two-word inputs whose shifted
# result needs either two or three words. Keep both source views live.
edge = one << 64
top = (edge * edge) - 1
8.times ->(offset)
  [edge - 1 - offset, edge, top - offset, edge + 1 + offset].each ->(value)
    view = -value
    [1, 63].each ->(k)
      expected = value * (one << k)
      raise "shift across pool sizes" if shifted(value, k) != expected
      raise "shift signed view" if shifted(view, k) != -expected || view != -value

[2, 3, 4, 5, 8, 9, 10, 16, 17, 31, 64, 65, 257].each ->(limbs)
  base = one << (64 * (limbs - 1))
  [base + 13, base * ((one << 64) - 1) + 3, (base << 64) - 1].each ->(a)
    original = a.to_s()
    neg = -a
    [0, 1, 2, 13, 31, 32, 47, 62, 63, 64, 65].each ->(k)
      expected = a * (one << k)
      raise "shift [limbs] [k]" if shifted(a, k) != expected
      raise "negative shift [limbs] [k]" if shifted(neg, k) != -expected
    raise "right" if shifted(a, -13) != a >> 13
    raise "mutated" if a.to_s() != original || neg != -a

# Vary every lane, including adjacent vector pairs and block boundaries.
# A repeated all-ones limb would hide a carry from the wrong neighbor.
[3, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 24, 63, 64, 65, 504, 512, 513].each ->(limbs)
  pattern = one
  i = 1
  while i < limbs
    pattern = (pattern << 64) + ((i * 0x9e3779b97f4a7c15) & ((one << 64) - 1))
    i += 1
  full = pattern + (one << (64 * limbs - 1))
  [1, 7, 13, 32, 57, 63].each ->(k)
    scale = one << k
    raise "lane splice" if shifted(pattern, k) != pattern * scale
    raise "block carry" if shifted(full, k) != full * scale
    raise "negative block carry" if shifted(-full, k) != -(full * scale)

# Walk one bit across every eight-limb boundary. The previous high
# word must feed the following block, and the first carry-in is zero.
[8, 16, 24, 32].each ->(words)
  value = one << (words * 64 - 1)
  j = 1
  while j * 8 < words
    value += one << (j * 512 - 1)
    j += 1
  k = 1
  while k < 64
    expected = value * (one << k)
    raise "cross-block carry [words] [k]" if shifted(value, k) != expected || shifted(-value, k) != -expected
    k += 1

# A negative arithmetic result can have a negative stored size. Its
# negation can share those limbs with the sign bit of the view flipped.
# Cross the four-word scalar, eight-pair and 16-word boundaries with
# and without an extra output word.
[4, 8, 9, 10, 15, 16, 17].each ->(words)
  unit = one << (64 * (words - 1))
  mid = (words >> 1) * 64
  middle = (one << (mid - 1)) + (one << mid) + (one << (mid + 1)) + 73
  [1, 13, 32, 63].each ->(k)
    scale = one << k
    threshold = unit * (one << (64 - k))
    [threshold - middle, threshold + middle].each ->(magnitude)
      stored = one - (magnitude + one)
      view = -stored
      product = magnitude * scale
      raise "stored sign [words] [k]" if shifted(stored, k) != -product
      raise "flipped sign [words] [k]" if shifted(view, k) != product
      raise "shared magnitude [words] [k]" if view != magnitude || stored != -magnitude

# Check each possible overlap of the final block, including the first
# and second trips through the backward loop. Vary each limb and check
# whole-word offsets. A discarded bit forces rounding for negative views.
[4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 24, 25, 26].each ->(words)
  x = one
  (words - 1).times ->(j)
    x = x * (one << 64) + ((j + 1) * 0x102030405060708)
  saved = x.to_s()
  [1, 13, 31, 63, 65, 77, 127].each ->(amount)
    exact = x * (one << amount)
    wide = exact + 1
    raise "left windows [words] [amount]" if shifted(x, amount) != exact
    raise "signed windows [words] [amount]" if shifted(-x, amount) != -exact
    raise "right windows [words] [amount]" if shifted(wide, -amount) != x
    raise "negative round [words] [amount]" if shifted(-wide, -amount) != -x - 1
  raise "overwritten shift input" if x.to_s() != saved

# The quotient estimate from the high limbs of d*q - 1 can be one
# too large. Exercise borrow correction for each possible unroll tail.
[3, 4, 5, 6, 7, 16, 64, 256].each ->(limbs)
  d = (one << (64 * limbs - 33)) + (one << (64 * limbs - 65)) + 133
  saved = d.to_s()
  [1, 3, 4294967295].each ->(q)
    prod = d * q
    raise "exact" if residue(prod, d) != 0
    raise "below" if residue(prod - 1, d) != d - 1
    raise "above" if residue(prod + 7, d) != 7
    raise "signed" if residue(-(prod + 7), d) != -7
    raise "divisor" if residue(prod + 7, -d) != 7
  raise "borrow" if d.to_s() != saved

# For a single-word divisor, scaling by 2^s leaves a final quotient
# digit of up to 2^s - 1. Force every bit of that digit and propagate
# the shift between words, across the split and on odd lengths.
[7, 8, 9, 15, 16, 17, 63, 64, 65, 257].each ->(limbs)
  [33, 48, 49, 57, 62, 63, 64].each ->(bits)
    d = (one << (bits - 1)) + 17
    q = (one << (64 * limbs - bits)) - 1
    exact = d * q
    below = exact + d - 1
    raise "word quotient [limbs] [bits]" if below / d != q || exact / d != q
    raise "word remainder [limbs] [bits]" if below % d != d - 1 || exact % d != 0
    raise "negative word divisor" if below / (-d) != -q || below % (-d) != d - 1
    raise "negative word dividend" if (-below) / d != -q || (-below) % d != 1 - d
    raise "word input was overwritten" if below - exact != d - 1

# Rotate more divisors than the two cached reciprocals. All inputs are
# already built and the small answer is immediate. Even the residues
# used to fill a cold powers table must stay in machine words.
## allocations: none
## copies: none
-> cold_word_residue?(a, d) (BigInt BigInt)
  a % d == 37

[15, 16, 19, 20, 21, 47, 48, 49, 64].each ->(limbs)
  q = (one << (64 * limbs - 64)) + 7
  [49, 63, 64, 57].each ->(bits)
    d = (one << (bits - 1)) + 123457
    x = q * d + 37
    raise "cold powers [limbs] [bits]" unless cold_word_residue?(x, d)
  [49, 63, 64, 57].each ->(bits)
    d = (one << (bits - 1)) + 123457
    x = q * d + 37
    raise "cold quotient [limbs] [bits]" if x / d != q

<< "BigInt shifts and remainders OK"
