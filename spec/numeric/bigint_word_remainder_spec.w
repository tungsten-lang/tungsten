# Construct each dividend independently of division. The low word of
# the quotient alternates the last correction for a 63-bit divisor.
-> check_word_residue(value, divisor, want)
  a = value ## big
  d = divisor ## big
  raise "positive word remainder" if a % d != want
  raise "negative divisor" if a % (0 - d) != want
  raise "negative dividend" if (0 - a) % d != 0 - want
  raise "both negative" if (0 - a) % (0 - d) != 0 - want

# Include cache hits, eviction, the eight-limb fold threshold, and the
# first-use crossover. Retain one result while another one is produced.
-> exercise_word_residue(d, words, odd)
  top = 1 << ((words - 1) * 64)
  q = top + odd
  base = q * d
  limit = 1 << 47
  a = (base + d - 1) ## big
  b = d ## big
  saved = a % b
  [0, 1, limit - 1, limit, limit + 1, d - 1].each ->(r)
    check_word_residue(base + r, d, r)
  raise "recycled a live remainder" if saved != d - 1
  raise "quotient changed" if a / b != q

[7, 8, 16, 19, 20, 32].each ->(n)
  [0, 1].each ->(odd)
    [63, 64, 62, 49, 63].each ->(width)
      exercise_word_residue((1 << width) - 25, n, odd)
<< "PASS single-word remainders"
