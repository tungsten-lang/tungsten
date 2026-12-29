fn check(label, actual, expected)
  if actual != expected
    << label
    << expected
    << actual
    raise label

# Small Int and multi-limb BigInt test operands
small_pos = 107
small_neg = -107
small_div = 13
small_ndiv = -13

big_a = (1 << 130) + 1234567890123456789
big_na = -big_a
big_b = (1 << 67) + 987654321
big_nb = -big_b

# 1. Division & Remainder families (tdiv, tmod, tdivmod, fdiv, fmod, fdivmod, divmod, cdiv, cmod, cdivmod)
check("small tdiv ++", small_pos.tdiv(small_div), 8)
check("small tmod ++", small_pos.tmod(small_div), 3)
check("small tdivmod +-", small_pos.tdivmod(small_ndiv), [-8, 3])
check("small tdivmod -+", small_neg.tdivmod(small_div), [-8, -3])
check("small tdivmod --", small_neg.tdivmod(small_ndiv), [8, -3])

check("small fdiv ++", small_pos.fdiv(small_div), 8)
check("small fmod ++", small_pos.fmod(small_div), 3)
check("small fdivmod +-", small_pos.fdivmod(small_ndiv), [-9, -10])
check("small fdivmod -+", small_neg.fdivmod(small_div), [-9, 10])
check("small fdivmod --", small_neg.fdivmod(small_ndiv), [8, -3])
check("small divmod -+", small_neg.divmod(small_div), [-9, 10])

check("small cdiv ++", small_pos.cdiv(small_div), 9)
check("small cmod ++", small_pos.cmod(small_div), -10)
check("small cdivmod +-", small_pos.cdivmod(small_ndiv), [-8, 3])
check("small cdivmod -+", small_neg.cdivmod(small_div), [-8, -3])
check("small cdivmod --", small_neg.cdivmod(small_ndiv), [9, 10])

# BigInt division identities: a == q * b + r
tq, tr = big_a.tdivmod(big_b)
check("big tdiv", big_a.tdiv(big_b), tq)
check("big tmod", big_a.tmod(big_b), tr)
check("big tdivmod identity", tq * big_b + tr, big_a)

fq, fr = big_na.fdivmod(big_b)
check("big fdiv -+", big_na.fdiv(big_b), fq)
check("big fmod -+", big_na.fmod(big_b), fr)
check("big fdivmod identity -+", fq * big_b + fr, big_na)
check("big divmod -+", big_na.divmod(big_b), [fq, fr])

cq, cr = big_a.cdivmod(big_b)
check("big cdiv ++", big_a.cdiv(big_b), cq)
check("big cmod ++", big_a.cmod(big_b), cr)
check("big cdivmod identity ++", cq * big_b + cr, big_a)

# 2. Exact division, divisibility, congruence
prod = big_a * big_b
check("big divexact", prod.divexact(big_b), big_a)
check("big neg divexact", (-prod).divexact(big_b), big_na)
check("big divisible? true", prod.divisible?(big_b), true)
check("big divisible? false", (prod + 1).divisible?(big_b), false)
check("big congruent? true", (prod + 42).congruent?(42, big_b), true)
check("big congruent? false", (prod + 43).congruent?(42, big_b), false)

# Two words divided by one. Check both limits of the remainder, a
# power of two, and the first quotient that needs a second word.
word_base = 1 << 64
word_q = word_base - 1
word_d = (1 << 63) + 19
word_a = word_base * word_d - 1
check("word upper quotient", word_a.tdiv(word_d), word_q)
check("word negative remainder", (-word_a).tmod(word_d), 1 - word_d)
check("word quotient overflow", (word_a + 1).tdiv(word_d), word_base)
word_shifted = (1 << 49) + 37
word_small = word_shifted * word_q + 1
check("word shifted quotient", word_small.tdiv(-word_shifted), -word_q)
check("word shifted remainder", word_small.tmod(word_shifted), 1)
word_power = 1 << 57
check("word power quotient", (word_power * word_q).tdiv(word_power), word_q)
check("word power remainder", (word_power * word_q).tmod(word_power), 0)

# Keep both results live across the transition from immediate to
# boxed quotients. The negative immediate range extends one further.
limit = 1 << 47
[limit - 1, limit, limit + 1].each ->(q)
  dividend = word_shifted * q + word_shifted - 1
  positive = dividend.tdiv(word_shifted)
  negative = (-dividend).tdiv(word_shifted)
  check("word positive limit [q]", positive, q)
  check("word negative limit [q]", negative, -q)
  check("word limit remainder [q]", dividend.tmod(word_shifted), word_shifted - 1)

# Straddle changes in the rounded 40-bit divisor used to seed
# an uncached reciprocal, including the ends of its range.
[1 << 39, (3 << 38) - 1, (1 << 40) - 1].each ->(prefix)
  [-1, 0, 1].each ->(delta)
    seed_d = (prefix << 24) + delta
    seed_a = word_q * seed_d - 1
    check("seed quotient [prefix] [delta]", seed_a.tdiv(seed_d), word_q - 1)
    check("seed remainder [prefix] [delta]", seed_a.tmod(seed_d), seed_d - 1)

# Rotate divisors with identical high and low bits. A lookup must
# match the full normalized word before reusing a reciprocal.
j = 0
while j < 160
  rotating_d = word_d + ((j % 16) << 20)
  rotating_a = word_base * rotating_d - 1
  check("rotating word quotient [j]", rotating_a.tdiv(rotating_d), word_q)
  check("rotating word remainder [j]", rotating_a.tmod(rotating_d), rotating_d - 1)
  j += 1

# The low odd word is the same as a normalized short divisor.
# Switch between exact inverses and general division reciprocals.
[4, 8].each ->(width)
  top_word = 1 << (width * 64 - 1)
  wide_d = top_word + word_d
  wide_a = (top_word - 1) * wide_d
  check("word before exact", word_a.tdiv(word_d), word_q)
  check("wide exact after short", wide_a.divexact(wide_d), top_word - 1)
  check("word after exact", word_a.tmod(word_d), word_d - 1)

# Rotate four-limb prefixes across the top bit of the ten-bit
# index. A changed upper word with the same low ten bits must
# still produce the right quotient on both sides of a multiple.
j = 0
while j < 96
  k = (j % 16) * 67
  high = (1 << 63) + k + (((j >> 4) % 3) << 54)
  divisor4 = (high << 192) + (k << 128) + 19
  quotient4 = (1 << 255) + (j << 71) + 7
  side = j < 48 ? 1 : -1
  dividend4 = divisor4 * quotient4 + side
  check("rotating wide quotient [j]", dividend4.tdiv(divisor4), side > 0 ? quotient4 : quotient4 - 1)
  check("rotating wide remainder [j]", dividend4.tmod(divisor4), side > 0 ? 1 : divisor4 - 1)
  j += 1

# An all-ones normalized high word gives different reciprocals
# for zero and nonzero second words. Exercise both around a multiple.
[0, 1, 511, 512, (1 << 64) - 1].each ->(second)
  [0, 13].each ->(shift)
    prefix = (((1 << 64) - 1) << 192) + (second << 128)
    sat_d = (prefix >> shift) + 19
    sat_q = (1 << 255) + (1 << 64) - 1
    sat_a = sat_q * sat_d
    check("saturated quotient [second] [shift]", (sat_a - 1).tdiv(sat_d), sat_q - 1)
    check("saturated remainder [second] [shift]", (sat_a - 1).tmod(sat_d), sat_d - 1)
    check("saturated next quotient [second] [shift]", (sat_a + 1).tdiv(sat_d), sat_q)
    check("saturated next remainder [second] [shift]", (sat_a + 1).tmod(sat_d), 1)

# Crossing this multiple changes four all-ones digits into a fifth
# digit followed by four zeroes. Try ordinary and zero reciprocals.
carry_q = 1 << 256
[(1 << 255) + 19, carry_q - (1 << 128) + 19].each ->(carry_d)
  carry_a = carry_q * carry_d
  check("four-limb carry below", (carry_a - 1).tdiv(carry_d), carry_q - 1)
  check("four-limb carry borrow", (carry_a - 1).tmod(carry_d), carry_d - 1)
  check("five-limb carry", carry_a.tdiv(carry_d), carry_q)
  check("five-limb carry exact", carry_a.tmod(carry_d), 0)
  check("five-limb carry above", (carry_a + 1).tdiv(carry_d), carry_q)
  check("five-limb carry remainder", (carry_a + 1).tmod(carry_d), 1)

# Before the final digit the partial remainder is d - gap. Its top
# word ties in both cases, but only gap = 1 ties the second word.
# The zero reciprocal must use the complement on a second-word miss.
prefix_q = carry_q + word_base
[(1 << 255) + (1 << 128) + 19, carry_q - (1 << 128) + 19].each ->(prefix_d)
  [1, 1 << 128].each ->(gap)
    shortfall = (gap << 64) - 7
    prefix_a = prefix_q * prefix_d - shortfall
    check("tied prefix quotient [gap]", prefix_a.tdiv(prefix_d), prefix_q - 1)
    check("tied prefix remainder [gap]", prefix_a.tmod(prefix_d), prefix_d - shortfall)

# At the last quotient digit, exercise both sides of the high-word
# tie in the 8-by-4 estimate. The low comparison can reject, match
# or exceed the divisor. A larger high word needs no low comparison.
tie_d = (1 << 255) + (((1 << 63) - 1) << 128)
tie_q = (1 << 255) + ((1 << 64) - 1)
[-1, 0, 1, 1 << 64].each ->(offset)
  delta = (offset * (1 << 128)) + 1
  tie_a = tie_q * tie_d + delta
  check("four-limb tie quotient [offset]", tie_a.tdiv(tie_d), offset < 0 ? tie_q - 1 : tie_q)
  check("four-limb tie remainder [offset]", tie_a.tmod(tie_d), offset < 0 ? tie_d + delta : delta)

# Cross the fixed-width, block and recursive division boundaries.
# Keep the divisor steady as the quotient changes, then replace only
# its middle words to catch stale inverse reuse.
[2, 3, 4, 7, 8, 9, 15, 16, 17, 31, 32, 63, 64, 127, 128, 129, 255, 256, 257].each ->(limbs)
  top = 1 << (64 * limbs - 1)
  middle = 1 << (32 * limbs)
  divisor = top + middle + 3
  j = 0
  while j < 4
    quotient = top + (middle << j) + j
    dividend = quotient * divisor
    check("repeated divexact [limbs] [j]", dividend.divexact(divisor), quotient)
    j += 1
  quotient = (top << 1) - 1
  other = divisor + middle
  check("changed divexact [limbs]", (other * quotient).divexact(other), quotient)
  even = other << 65
  check("shifted divexact [limbs]", (even * quotient).divexact(-even), -quotient)
  check("short quotient [limbs]", (-quotient * 3).divexact(quotient), -3)

# Exercise both carry chains of the paired solve, including an odd
# leading row and a final two-word block. Change D between calls.
[5, 6, 7, 8, 9, 14, 15, 16, 17, 18, 19, 40, 48, 127, 128, 129, 257].each ->(limbs)
  base = 1 << (64 * limbs)
  ones = base - 1
  high = base - (1 << 64) + 1
  check("divexact all ones [limbs]", (ones * ones).divexact(ones), ones)
  check("divexact dense [limbs]", (high * ones).divexact(high), ones)
  check("divexact zero low words [limbs]", ((ones - 1) * (high - 1)).divexact(ones - 1), high - 1)

# Dividing by an even word needs the next numerator limb. Exercise
# the last shift before a whole zero limb and both sides of the
# boundary between a short solve and the general division path.
[1, 2, 3, 4, 5, 7, 8, 9, 15, 16].each ->(limbs)
  limit = 1 << (64 * limbs)
  q = limit - 3
  [1, 31, 63].each ->(shift)
    d = limit - (1 << shift)
    check("shifted low word [limbs] [shift]", (q * d).divexact(d), q)
  if limbs > 1
    d = limit - (1 << 64)
    check("whole zero word [limbs]", (q * d).divexact(d), q)

word = (1 << 64) - 6
[1, (1 << 47) - 1, 1 << 47, (1 << 64) - 1, 1 << 64].each ->(q)
  product = word * q
  check("word quotient [q]", product.divexact(word), q)
  check("negative quotient [q]", product.divexact(-word), -q)

# A dividend in one word can still yield a boxed quotient when
# the divisor is small. The next word changes the path at 2^64.
[1, 2, 3, 1 << 47, (1 << 63) - 1, 1 << 63].each ->(divisor)
  [1, (1 << 47) - 1, 1 << 47, (1 << 64) - 1].each ->(quotient)
    check("word boundary [divisor] [quotient]", (divisor * quotient).divexact(divisor), quotient)

# Exercise the fixed leading-word checks with odd, even and whole-word
# factors. At the radix, the leading words are equal and the low
# quotient words are all zero. The general path must retain the extra limb.
[2, 3, 4, 8].each ->(limbs)
  radix = 1 << (64 * limbs)
  [0, 1, 31, 63, 64].each ->(shift)
    divisor = (radix >> 1) + (3 << shift)
    [(radix >> 1) + 5, radix - 5, radix, radix + 5].each ->(quotient)
      check("exact width [limbs] [shift] [quotient]", (divisor * quotient).divexact(divisor), quotient)

# A dense low quotient word produces both a carry from the low
# product and a nonzero cross product after normalization.
shift = 0
while shift < 64
  d = (5 << 125) + (23 << 64) - (1 << shift)
  q = (7 << 125) - (5 << 64) - 11
  check("two-word carry [shift]", (d * q).divexact(d), q)
  shift += 1

# Exercise every normalization shift with nonzero bits in all
# three divisor limbs and a carry from the fourth numerator limb.
shift = 0
while shift < 64
  d = (1 << 191) + (29 << 128) + (43 << 64) + (1 << shift)
  q = (3 << 190) - (17 << 64) - 5
  check("three-word rotation [shift]", (d * q).divexact(d), q)
  shift += 1

# Alternate odd divisors with dense middle words. The low product
# can borrow into the third word even when the incoming carry is zero.
radix3 = 1 << 192
odd_a = radix3 - (1 << 128) - 1
odd_b = radix3 - (1 << 65) + 1
[1, (1 << 63) + 1, (1 << 64) - 1].each ->(low_word)
  q = (3 << 190) + (1 << 128) + (5 << 64) + low_word
  first = (odd_a * q).divexact(odd_a)
  second = (odd_b * (q + 1)).divexact(odd_b)
  check("three-word odd first [low_word]", first, q)
  check("three-word odd second [low_word]", second, q + 1)

# Check the carry from each column of the odd four-word solve.
four = 1 << 256
[1, 63, 64, 127, 128, 191, 192, 255].each ->(bit)
  d = four - (1 << bit) + 1
  q = four - (1 << (bit - 1)) - 1
  check("four-word exact [bit]", (d * q).divexact(d), q)

# Rotate odd and even divisors through the same four-word kernel.
# A quotient just below 3/4 of the radix to the fourth power keeps
# the top product word strictly below the top divisor word.
shift = 0
while shift < 64
  d = (1 << 255) + (37 << 192) + (13 << 128) + (5 << 64) + (1 << shift)
  q = (3 << 254) - (19 << 128) - 3
  check("four-word rotation [shift]", (d * q).divexact(d), q)
  other = d + 1
  check("four-word toggle [shift]", (other * q).divexact(other), q)
  shift += 1

# Force a full eight-limb quotient and dividend twice as wide. Carry
# bits from the ninth dividend limb enter the solve for every shift.
eight = 1 << 512
shift = 0
while shift < 64
  d = eight - (1 << 448) - (1 << 192) + (1 << shift)
  q = (3 << 510) - (1 << 256) - 7
  check("eight-word rotation [shift]", (d * q).divexact(d), q)
  other = (1 << 511) + (1 << 384) + (1 << 129) + 3
  check("eight-word toggle [shift]", (other * q).divexact(other), q)
  shift += 1

# Exercise all sixteen inverse seeds with different upper bits, including
# normalization across a word boundary and carries through the quotient.
[4, 8].each ->(width)
  bits = 64 * width
  q = (3 << (bits - 2)) - (1 << 128) - 1
  residue = 1
  while residue < 32
    [0, 7, 63].each ->(shift)
      d = (1 << (bits - 1)) + (((1 << 127) - 32 + residue) << shift)
      check("inverse seed [width] [residue] [shift]", (d * q).divexact(d), q)
    residue += 2

# The inverse is keyed by the normalized low word. An even divisor
# can keep the same first limb while the next limb changes that key.
# Alternate two keys, insert a third, then revisit both earlier keys.
# For shift 1 only the bottom bit of the second limb enters the key.
[1, 31, 63].each ->(shift)
  [4, 8, 4, 8].each ->(limbs)
    top = 1 << (64 * limbs - 1)
    q = top + (1 << 128) + 7
    [5, 5, 6, 5, 6, 7, 5, 6].each ->(second)
      d = top + (second << 64) + (1 << shift)
      check("normalized inverse [limbs] [shift] [second]", (q * d).divexact(d), q)

# Reuse two normalized keys across the four- and eight-word kernels.
# The even divisors draw 63 bits from the next word. Vary the upper
# words and keep both results alive while revisiting the previous key.
[8, 4, 8].each ->(limbs)
  top = 1 << (64 * limbs - 1)
  q = top + (1 << 127) + 11
  odd = top + (1 << 192) + 13
  even = top + (37 << 63)
  a = odd * q
  b = even * (q + 2)
  [0, 1, 2].each ->(turn)
    first = a.divexact(odd)
    second = b.divexact(even)
    check("shared odd key [limbs] [turn]", first, q)
    check("shared even key [limbs] [turn]", second, q + 2)

# Rotate odd keys with identical low 32 bits. A matching low half
# must never select the inverse of a different normalized word.
q4 = (3 << 254) - (1 << 127) - 17
q8 = (3 << 510) - (1 << 255) - 29
i = 0
while i < 16
  key = (i << 56) + 37
  other = key + (1 << 48)
  a4 = (1 << 255) + key
  b4 = (1 << 255) + other
  a8 = (1 << 511) + key
  c8 = (1 << 511) + key + (1 << 49)
  check("four-word odd key [i]", (a4 * q4).divexact(a4), q4)
  check("four-word replacement [i]", (b4 * q4).divexact(b4), q4)
  check("eight-word previous key [i]", (a8 * q8).divexact(a8), q8)
  check("eight-word replacement [i]", (c8 * q8).divexact(c8), q8)
  check("four-word previous key [i]", (b4 * q4).divexact(b4), q4)
  i += 1

# Probe the first and last two-way sets. Three full keys collide in
# each set, including when bit 63 of the inverse key is supplied by
# the second input word. Change the quotient on every visit.
turn = 0
[0, 1, 63].each ->(shift)
  [0, 2016, 0, 2016].each ->(offset)
    [1, 2, 1, 3, 2, 3, 1].each ->(high)
      low = (high << 62) + offset + 1
      d = (1 << 511) + (low << shift)
      q = q8 - turn
      check("eight-word inverse collision [turn]", (d * q).divexact(d), q)
      turn += 1

# At a recursive split, choose both signs of each half difference.
# The quotient and divisor have dense upper halves so every product
# reaches its full width. The low halves control the middle carry.
[256, 512].each ->(limbs)
  radix = 1 << (16 * limbs)
  dense = (1 << (64 * limbs)) - radix * radix
  [radix - 1, radix * (radix - 1) + 1, radix * radix - 1].each ->(left)
    d = dense + left
    [radix - 2, radix * (radix - 1), radix * radix - 1].each ->(right)
      q = dense + right
      check("known low product [limbs]", (q * d).divexact(d), q)

# Alternate divisors with the same normalized low word. Promote both
# inverses, change precision, then return to the original width.
[512, 192, 512].each ->(limbs)
  base = 1 << (64 * limbs - 1)
  odd = base + (base >> 1) + 3
  even = base + 6
  i = 0
  while i < 7
    q = base + (base >> 2) + i
    check("odd inverse [limbs] [i]", (q * odd).divexact(odd), q)
    check("even inverse [limbs] [i]", (q * even).divexact(even), q)
    i += 1

# 3. Roots & Perfect Powers
s_val = (1 << 100) + 777
sq = s_val * s_val
check("big isqrt_rem exact", sq.isqrt_rem, [s_val, 0])
check("big isqrt_rem +5", (sq + 5).isqrt_rem, [s_val, 5])
check("big perfect_square? true", sq.perfect_square?, true)
check("big perfect_square? false", (sq + 1).perfect_square?, false)

# Exercise every possible low six bits of the root and its square.
r = 0
while r < 64
  wide_root = (1 << 160) + r
  wide_square = wide_root * wide_root
  check("square residue [r]", wide_square.perfect_square?, true)
  check("adjacent nonsquare [r]", (wide_square + 1).perfect_square?, false)
  r += 1
check("one-limb square residue 16", (1_000_000_004 ** 2).perfect_square?, true)

cube_root = (1 << 70) + 33
cube = cube_root ** 3
check("big iroot 3", (cube + 19).iroot(3), cube_root)
check("big iroot_rem 3", (cube + 19).iroot_rem(3), [cube_root, 19])
check("big neg iroot 3", (-cube).iroot(3), -cube_root)
check("big perfect_power? cube", cube.perfect_power?, true)
check("big perfect_power? neg cube", (-cube).perfect_power?, true)
check("big perfect_power? non-power", (cube + 1).perfect_power?, false)

# Exercise every packed exponent, both tail entries and the first
# exponent handled by primality testing. Use an odd prime base so
# that neither a smaller degree nor a trailing-zero filter can help.
check("one-limb square power", (1_000_000_007 ** 2).perfect_power?, true)
check("negative square only", (0 - 1_000_000_007 ** 2).perfect_power?, false)
[3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59, 61, 67].each ->(degree)
  power = 3 ** degree
  check("odd power [degree]", power.perfect_power?, true)
  check("negative odd power [degree]", (-power).perfect_power?, true)
check("wide non-power", ((1 << 256) + 1).perfect_power?, false)

# Neighbours of exact cubes round to the same floating-point value.
# At the high end the next cube no longer fits in two limbs.
[2_642_245, 2_642_246, 6_981_463_658_331, 6_981_463_658_332, (1 << 64) - 1, 1 << 64, (1 << 85) + 7].each ->(base)
  exact = base ** 3
  check("before cube [base]", (exact - 1).iroot(3), base - 1)
  check("cube [base]", exact.iroot_rem(3), [base, 0])
  check("after cube [base]", (exact + 1).iroot_rem(3), [base, 1])
  check("negative cube [base]", (-exact - 1).iroot_rem(3), [-base, -1])
limit = (1 << 128) - 1
last = 6_981_463_658_331
check("largest two-limb cube root", limit.iroot_rem(3), [last, limit - last ** 3])
check("largest one-limb degree 63", ((1 << 64) - 1).iroot_rem(63), [2, (1 << 63) - 1])

# Cross the stack workspace, the residual division cutoff, half-limb
# prefixes and the large divide-and-conquer correction. An input just
# below a cube can round up in the last Newton step.
[86, 107, 128, 171, 682, 683, 768, 769, 864, 1_024, 32_896].each ->(width)
  high = 1 << width
  near = high ** 3 - 1
  check("root before carry [width]", near.iroot(3), high - 1)
  check("negative root before carry [width]", (-near).iroot_rem(3), [1 - high, 3 * high - 3 * high ** 2])
  mixed = high - (high >> 3) + 37
  exact = mixed ** 3
  check("wide exact cube [width]", exact.iroot_rem(3), [mixed, 0])
  offset = (mixed ** 2) >> 1
  check("wide cube remainder [width]", (exact + offset).iroot_rem(3), [mixed, offset])

# 4. Number theory (gcdext, invmod, jacobi, kronecker, nextprime, prevprime, remove_factor)
# One-limb inputs whose product needs both halves of a u128. On
# ARM64 the public method passes this product to the boxing helper.
lcm_a = 0xb0a19ea2b19a21fc
lcm_b = 0xa5170e48e2c37f2b
check("one-word lcm high half", lcm_a.lcm(lcm_b), 0x71e8139f3dad611e2a690cb7a6b3b954)

# For p a power of two, gcd(p + 1, p + 3) divides 2 and is odd.
# Also exercise the exact remainder, a shared power of two too large
# to box inline, and the first pair beyond the ARM64 scratch limit.
[127, 128, 129, 255, 256, 257].each ->(n)
  p = 1 << (64 * n - 2)
  left = p + 1
  right = p + 3
  check("close gcd", left.gcd(right), 1)
  check("signed close lcm", (-left).lcm(right), left * right)
  check("exact close gcd", (p + 6).gcd(p + 4), 2)
  check("large common factor", (p * 3).lcm(p * 2), p * 6)
  check("aliased lcm", left.lcm(left), left)
  check("unequal lengths", (p - 1).gcd((p >> 64) - 1), 3)

g, x, y = big_a.gcdext(big_b)
check("big gcdext identity", big_a * x + big_b * y, g)
check("big gcdext matches gcd", g, big_a.gcd(big_b))

mod_p = (1 << 127) - 1
inv = big_a.invmod(mod_p)
check("big invmod", (big_a * inv) % mod_p, 1)

# Cross the former 64-limb limit. Exercise a long quotient, signed
# input reduction and an even modulus.
wide_mod = (1 << 4096) + 1
check("wide invmod", (3).invmod(wide_mod), (wide_mod + 1).tdiv(3))
check("wide negative invmod", (-2 * wide_mod - 2).invmod(-wide_mod), wide_mod >> 1)
wide_unit = (1 << 4032) + 1
wide_even = 1 << 4160
check("wide even invmod", wide_unit.invmod(wide_even), wide_even - (1 << 4032) + 1)

check("small jacobi", (1001).jacobi(9907), -1)
check("big jacobi", big_a.jacobi(mod_p), 1)
check("small kronecker even", (5).kronecker(8), -1)
check("big kronecker", big_a.kronecker(mod_p), big_a.jacobi(mod_p))

# A nonzero square modulo the Mersenne prime 2^521-1. Negating the
# square changes the sign since the denominator is 3 mod 4.
jac_p = (1 << 521) - 1
jac_x = (1 << 260) + (1 << 255) + (1 << 139) + (1 << 59) + 37
jac_sq = jac_x * jac_x
check("many-limb Jacobi square", jac_sq.jacobi(jac_p), 1)
check("many-limb Jacobi negative", (-jac_sq).jacobi(jac_p), -1)
check("many-limb Jacobi common factor", (3 * jac_sq).jacobi(3 * jac_p), 0)
check("Jacobi nearly equal prefixes", (jac_p - 2).jacobi(jac_p), -1)
check("Jacobi equal low words", (jac_p - (1 << 499)).jacobi(jac_p), -1)
check("many-limb Kronecker even", (-jac_sq).kronecker(2 * jac_p), -1)

# Cross a full eight-word vector group with each possible tail.
# The squares are coprime to these odd moduli, all 3 modulo 4.
(8..16).each -> (limbs)
  modulus = (1 << (64 * limbs - 1)) - 1
  root = (1 << (32 * limbs - 1)) + (1 << (32 * limbs - 4)) + 1
  square = root * root
  check("Jacobi vector tail", square.jacobi(modulus), 1)
  check("Kronecker vector tail", (-square).kronecker(modulus), -1)

check("small nextprime", (14).nextprime, 17)
check("small prevprime", (17).prevprime, 13)
big_base = (1 << 80)
np = big_base.nextprime
check("big nextprime is prime", np.prime?, true)
check("big prevprime of nextprime", (np + 1).prevprime, np)

rem_target = big_b * (3 ** 7)
check("big remove_factor", rem_target.remove_factor(3), [big_b, 7])
check("big remove_factor 2", (big_b << 19).remove_factor(2), [big_b, 19])

# 5. Combinatorics & Special Sequences (Math.* and Integer#*)
check("factorial 10", (10).factorial, 3628800)
check("Math.factorial 25", Math.factorial(25), 15511210043330985984000000)
check("double_factorial 9", (9).double_factorial, 945)
check("double_factorial 10", (10).double_factorial, 3840)
check("multifactorial 10, 3", (10).multifactorial(3), 280)
check("primorial 13", (13).primorial, 30030)
check("binomial 50, 20", (50).binomial(20), 47129212243960)
check("Math.binomial 50, 20", Math.binomial(50, 20), 47129212243960)
check("Math.fib 100", Math.fib(100), 354224848179261915075)
check("Math.fib2 10", Math.fib2(10), [55, 34])
check("Math.lucas 10", Math.lucas(10), 123)
check("Math.lucas2 10", Math.lucas2(10), [123, 76])

# 6. Bit manipulation & scanning
bit_val = (1 << 200) + (1 << 75) + (1 << 12)
check("big bit_length", bit_val.bit_length, 201)
check("big sizeinbase 2", bit_val.sizeinbase(2), 201)
check("big sizeinbase 16", bit_val.sizeinbase(16), 51)
check("big popcount", bit_val.popcount, 3)
check("big hamdist", bit_val.hamdist((1 << 200) + (1 << 12) + 1), 2)
# Four dense limbs must yield 256, and the three-limb tail must not
# read past the last limb. Also exercise the long count accumulator.
# Include the last safe group, a scalar tail, and a second full chunk.
count_sizes = [1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 8184, 8191, 8192, 16369]
count_sizes.each ->(n)
  bits = n * 64
  dense = (1 << bits) - 1
  edge = (1 << (bits - 1)) + 1
  check("popcount [n]", dense.popcount, bits)
  check("hamdist [n]", dense.hamdist(edge), bits - 2)
  check("unequal hamdist [n]", dense.hamdist(1 << 80), n == 1 ? (bits + 1) : (bits - 1))

check("big scan1 from 0", bit_val.scan1(0), 12)
check("big scan1 from 13", bit_val.scan1(13), 75)
check("big scan0 from 12", bit_val.scan0(12), 13)
check("big trailing_zeros", bit_val.trailing_zeros, 12)
check("big tstbit 75", bit_val.tstbit(75), 1)
check("big tstbit 76", bit_val.tstbit(76), 0)
check("big bit_set? 75", bit_val.bit_set?(75), true)
check("big bit_set? 76", bit_val.bit_set?(76), false)
check("big setbit", bit_val.setbit(76).tstbit(76), 1)
check("big clrbit", bit_val.clrbit(75).tstbit(75), 0)
check("big combit 1->0", bit_val.combit(75).tstbit(75), 0)
check("big combit 0->1", bit_val.combit(76).tstbit(76), 1)

# 7. Magnitude comparison & byte serialization
check("big cmpabs eq", big_na.cmpabs(big_a), 0)
check("big cmpabs gt", big_na.cmpabs(big_b), 1)
check("big cmpabs lt", big_b.cmpabs(big_na), -1)

bytes_be = big_a.to_bytes(:big)
bytes_le = big_a.to_bytes(:little)
check("big from_bytes big", Integer.from_bytes(bytes_be, :big), big_a)
check("big from_bytes little", Integer.from_bytes(bytes_le, :little), big_a)
check("BigInt.from_bytes big", BigInt.from_bytes(bytes_be, :big), big_a)

<< "ALL 49 GMP OPS PASSED"
