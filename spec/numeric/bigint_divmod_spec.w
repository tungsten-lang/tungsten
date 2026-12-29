# BigInt `/` and `%` semantics — pins the native Tungsten one-limb pair and
# the source-routed wider-kernel boundary on both engines. Division is
# TRUNCATED (C semantics): the quotient rounds toward zero and the remainder
# carries the dividend's sign.

-> check(name, got, want)
  if got == want
    << "PASS " + name
  else
    << "FAIL " + name + " got " + got.to_s() + " want " + want.to_s()
    exit 1

a = (1 << 200) + 12345
b = (1 << 100) + 54321

q_want = 1267650600228229401496703151055
r_want = 2950783386
check("pp_div", a / b, q_want)
check("pp_mod", a % b, r_want)
check("roundtrip", (a / b) * b + (a % b), a)

# Truncated semantics, all sign combinations
check("np_div", (0 - a) / b, 0 - q_want)
check("np_mod", (0 - a) % b, 0 - r_want)
check("pn_div", a / (0 - b), 0 - q_want)
check("pn_mod", a % (0 - b), r_want)
check("nn_div", (0 - a) / (0 - b), q_want)
check("nn_mod", (0 - a) % (0 - b), 0 - r_want)

# One-limb heap pairs (native unsigned u64 arm)
p1 = (1 << 60) + 999
p2 = (1 << 49) + 123
check("one_div", p1 / p2, 2047)
check("one_mod", p1 % p2, p1 - 2047 * p2)
check("one_np_div", (0 - p1) / p2, -2047)
check("one_np_mod", (0 - p1) % p2, 0 - (p1 - 2047 * p2))
check("one_pn_div", p1 / (0 - p2), -2047)
check("one_pn_mod", p1 % (0 - p2), p1 - 2047 * p2)
check("one_nn_div", (0 - p1) / (0 - p2), 2047)
check("one_nn_mod", (0 - p1) % (0 - p2), 0 - (p1 - 2047 * p2))

# Inline remainder, unsigned-high-bit dividend, and zero-quotient seams.
smallrem = p2 * 512 + 255
check("one_smallrem_div", smallrem / p2, 512)
check("one_smallrem_mod", smallrem % p2, 255)
check("one_smallrem_neg_mod", (0 - smallrem) % p2, -255)
high = (1 << 64) - 257
check("one_high_div", high / p2, 32767)
check("one_high_mod", high % p2, 562949949390714)
check("one_lt_div", p2 / p1, 0)
check("one_lt_np_div", (0 - p2) / p1, 0)
check("one_lt_pn_div", p2 / (0 - p1), 0)
check("one_lt_nn_div", (0 - p2) / (0 - p1), 0)
max_word = (1 << 64) - 1
min_heap = (1 << 47) + 1
check("one_max_div", max_word / min_heap, 131071)
check("one_min_div", max_word / (0 - min_heap), -131071)
check("one_lt_mod", p2 % p1, p2)

# Exact multiple (Jebelean exact-division path)
m = (1 << 300) + 7
check("exact_div", (m * 987654321) / m, 987654321)
check("exact_mod", (m * 987654321) % m, 0)

# Dividend smaller than divisor
check("small_div", b / a, 0)
check("small_mod", b % a, b)

# Inline-int mixes stay on the C arms (gate excludes)
check("int_arg_div", a / 7, (a - a % 7) / 7)
check("int_arg_mod", a % 7, 1)

# Fixed 6-by-3 remainder: the normalized all-ones divisor makes the leading
# conditional subtract carry out of its two-limb prefix.  The low-limb borrow
# must not be lost when that prefix is 2^128-1.
base = 1 << 64
mod63_divisor = base * base * base - 1
mod63_quotient = mod63_divisor
mod63_remainder = 27411205776890304732
mod63_dividend = mod63_quotient * mod63_divisor + mod63_remainder
check("mod63_prefix_carry_div", mod63_dividend / mod63_divisor, mod63_quotient)
check("mod63_prefix_carry_mod", mod63_dividend % mod63_divisor, mod63_remainder)
check("mod63_prefix_carry_roundtrip",
      (mod63_dividend / mod63_divisor) * mod63_divisor +
      (mod63_dividend % mod63_divisor),
      mod63_dividend)

# Fixed 8-by-4 remainder: a saturated quotient digit must hand the corrected
# five-limb window to the next digit as (w3,w2), not the cleared (w4,w3)
# pair. Consecutive saturated digits in (B^4-1)^2+r expose that recurrence.
mod84_divisor = base ** 4 - 1
mod84_quotient = mod84_divisor
mod84_remainder = 9606103567872179198
mod84_dividend = mod84_quotient * mod84_divisor + mod84_remainder
check("mod84_saturated_handoff_div", mod84_dividend / mod84_divisor, mod84_quotient)
check("mod84_saturated_handoff_mod", mod84_dividend % mod84_divisor, mod84_remainder)
check("mod84_saturated_handoff_roundtrip",
      (mod84_dividend / mod84_divisor) * mod84_divisor +
      (mod84_dividend % mod84_divisor),
      mod84_dividend)

# Both top words are all ones. Vary just the low word of the high
# half of the dividend across the divisor. Only the first case borrows.
radix = base ** 4
den = radix - 17
below = (den - 1) * radix + 18
equal = den * radix + 18
above = (den + 1) * radix + 18
check("prefix_below_div", below / den, radix - 1)
check("prefix_below_mod", below % den, 1)
check("prefix_equal_div", equal / den, radix)
check("prefix_equal_mod", equal % den, 18)
check("prefix_above_div", above / den, radix + 1)
check("prefix_above_mod", above % den, 35)

# A divisor with bit 255 set needs no shift. Its remainder must
# land in scratch even when the kernel reads the dividend directly.
norm_d = (1 << 255) + base + 5
norm_q = radix - base - 1
norm_r = norm_d - 3
norm_n = norm_d * norm_q + norm_r
check("div84_normalized", norm_n / norm_d, norm_q)
check("div84_preserves_input", norm_n, norm_d * norm_q + norm_r)
check("mod84_normalized", norm_n % norm_d, norm_r)
check("mod84_preserves_input", norm_n, norm_d * norm_q + norm_r)
check("divmod84_preserves_divisor", norm_d, (1 << 255) + base + 5)

# Change the divisor on every iteration. Cross from four quotient
# words to five, with a remainder one unit from either boundary.
edge84 = 0
while edge84 < 16
  edge_d = (1 << (255 - edge84 * 4)) + (1 << 190) + edge84 * base + 7
  edge_q = radix - 4 * base ** 3 + 19
  edge_a = edge_d * edge_q + 1
  check("div84_four_prefix", edge_a.tdiv(edge_d), edge_q)
  check("mod84_four_prefix", edge_a % edge_d, 1)
  edge_next = radix + 4 * base ** 3 + 19
  edge_b = edge_d * (edge_next + 1) - 1
  check("div84_five_prefix", edge_b.tdiv(edge_d), edge_next)
  check("mod84_five_prefix", edge_b % edge_d, edge_d - 1)
  edge84 += 1

# The leading limbs tie, but the next dividend limb is one smaller.
# The high pair still needs the ordinary quotient estimate.
tie_d = (1 << 255) + base ** 2 + 1
tie_n = (1 << 511) + radix
check("div84_equal_high", tie_n.tdiv(tie_d), radix - 2 * base ** 2 + 3)
check("mod84_equal_high", tie_n % tie_d, (1 << 255) - base ** 2 - 3)

# Shift by 63 and carry into a fifth quotient word. Subtracting one
# from a multiple forces the last estimate to borrow and add back D.
narrow_top = base ** 3 + base ** 2 + 3
wide_q = (1 << 319) + base + 1
almost = narrow_top * wide_q - 1
check("div84_five_words", almost / narrow_top, wide_q - 1)
check("mod84_addback", almost % narrow_top, narrow_top - 1)
check("div84_negative", (0 - almost) / narrow_top, 1 - wide_q)
check("mod84_negative", (0 - almost) % narrow_top, 1 - narrow_top)

# Sweep all nonzero normalization shifts. Exercise the carry across
# the middle of the dividend and keep a nonzero remainder.
shift84 = 1
while shift84 < 64
  d_shift = (1 << (255 - shift84)) + (1 << 191) + base + 7
  q_shift = (1 << (255 + shift84)) + base ** 3 - 3
  r_shift = d_shift - base - 2
  a_shift = d_shift * q_shift + r_shift
  check("div84_shift", a_shift.tdiv(d_shift), q_shift)
  check("mod84_shift", a_shift % d_shift, r_shift)
  check("div84_preserve_shift", a_shift, d_shift * q_shift + r_shift)
  shift84 += 1

# Four consecutive saturated digits after normalization, with a
# remainder spanning all four words.
saturated = narrow_top * radix - 1
check("div84_saturated", saturated / narrow_top, radix - 1)
check("mod84_saturated", saturated % narrow_top, narrow_top - 1)

# The top pair makes the reciprocal estimate one short on the last
# digit. Just below the next multiple the correction instead happens
# one digit earlier and the low product then needs an addback.
correct_d = (1 << 255) + (5 << 188) + 1
correct_n = correct_d * norm_q
check("div84_second_correction", (correct_n + 1).tdiv(correct_d), norm_q)
check("mod84_second_correction", (correct_n + 1) % correct_d, 1)
check("div84_correct_addback", (correct_n + correct_d - 1).tdiv(correct_d), norm_q)
check("mod84_correct_addback", (correct_n + correct_d - 1) % correct_d, correct_d - 1)

# For a tiny positive remainder the last digit must survive the
# low-product check. Just below the next multiple it must lose one.
# Rotate both outcomes with changing low words and a common prefix.
tail_q = (1 << 254) + base + 11
tail_i = 0
while tail_i < 16
  tail_d = correct_d + (tail_i << 116) + tail_i * base
  tail_n = tail_d * tail_q
  tail_r = (tail_i % 2 == 0) ? 1 : tail_d - 1
  check("div84_final_borrow", (tail_n + tail_r).tdiv(tail_d), tail_q)
  check("mod84_final_borrow", (tail_n + tail_r) % tail_d, tail_r)
  tail_i += 1

# Alternate normalized prefixes that collide in the reciprocal table.
# Vary each half of the key independently. The discarded low pair of
# the product can still make the last quotient estimate one too large.
prefix = (1 << 255) + (1 << 190)
factor84 = (1 << 254) + base + 1
step84 = 0
while step84 < 48
  # Switch from a long rotation to two colliding keys after promotion.
  bucket84 = step84 < 32 ? step84 % 16 : step84 % 2
  den84 = prefix + ((bucket84 % 4) << 248) + ((bucket84 / 4) << 180) + base ** 2 - 1
  num84 = den84 * factor84
  check("div84_nonzero", (num84 + den84 / 2).tdiv(den84), factor84)
  check("div84_near_multiple", (num84 - 1).tdiv(den84), factor84 - 1)
  check("mod84_near_multiple", (num84 - 1) % den84, den84 - 1)
  step84 += 1

# Revisit distinct entries after promoting the reciprocal table. Each
# sweep changes the low words without changing either cache key.
sweep84 = 0
while sweep84 < 48
  key84 = sweep84 % 16
  d84 = prefix + (key84 << 192) + (sweep84 << 64) + 7
  q84 = factor84 + sweep84
  n84 = d84 * q84 + d84 - 1
  check("div84_promoted", n84.tdiv(d84), q84)
  check("mod84_promoted", n84 % d84, d84 - 1)
  sweep84 += 1

# Only the positive result of this division crosses the signed inline range.
min_inline = -140737488355328
check("tdiv_promote", min_inline.tdiv(-1), 140737488355328)
check("tdiv_inline", min_inline.tdiv(1), min_inline)
check("divexact_promote", min_inline.divexact(-1), 140737488355328)

# Warm each normalized divisor, then check the two interleaved
# eight-word folds and every possible low-word tail. Cycling three
# divisors also evicts entries from the two-slot power cache.
limbs = 15
while limbs <= 32
  shift = (limbs - 1) * 64
  factor = (1 << shift) - 1
  delta = 1
  while delta <= 3
    divisor = base - delta
    dividend = factor * divisor + divisor - 1
    check("fold_first", dividend % divisor, divisor - 1)
    check("fold_warm", dividend % divisor, divisor - 1)
    check("fold_signed", (0 - dividend) % divisor, 1 - divisor)
    delta += 1
  limbs += 1

# The 2n by n quotient loop derives its first row and the number of
# omitted low limbs from j. Cover both values of the leading digit,
# normalized and unnormalized divisors, and near-boundary remainders.
-> check_quotient_rows(scale, d)
  divisor = d ## big
  [scale - 3, scale + 5].each ->(quotient)
    [0, divisor >> 1, divisor - 1].each ->(rest)
      numerator = (quotient * divisor + rest) ## big
      check("quotient row", numerator / divisor, quotient)
      check("row remainder", numerator % divisor, rest)
      check("row input", numerator, quotient * divisor + rest)

[3, 5, 7, 8, 9, 15, 16, 17, 64, 65].each ->(width)
  scale = 1 << (64 * width)
  check_quotient_rows(scale, (scale >> 1) + (scale >> 4) + 13)
  check_quotient_rows(scale, (scale >> 31) + (scale >> 35) + 19)

# Explicit operator sends
check("explicit_div", a./(b), q_want)
check("explicit_mod", a.%(b), r_want)

<< "bigint_divmod_spec: all checks passed"
