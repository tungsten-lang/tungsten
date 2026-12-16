# ARM64 Lehmer GCD for two tagged BigInts. Only the two scratch arrays
# are modified. x0 and x1 still hold the original values on every fallback.
use ./a64

LLA64_GCD_NAME = "__cinder_lehmer_gcd"

-> lla64_gcd_copy(a, dest, src, top, last)
  # The shorter input can be one limb shorter. Never read past its end.
  a.add_i(src, src, 16)
  a.str_x_idx(R_XZR, dest, last)
  copy = a.new_label()
  a.bind(copy)
  a.ldr_x_idx(R_X9, src, top)
  a.str_x_idx(R_X9, dest, top)
  a.subs_i(top, top, 1)
  a.b_cond(CC_HS, copy)

# A row is the pair of unsigned coefficients packed into one word.
# For leading words A and B, the current approximations are
#   a = p*A - q*B,   b = t*B - r*A.
# Starting at the identity, alternate subtracting multiples of the
# two rows. Each step preserves the determinant and hence the GCD.
#
# Only accept a remainder >= 2^32. The inverse equations A = t*a + q*b
# and B = r*a + p*b then bound *each* coefficient below 2^32, so a
# single MADD updates both halves without a carry between them.
# The discarded low bits of each input contribute less than one unit
# of the common scale. Each negative term therefore changes the result
# by less than 2^32 units. Both exact remainders stay positive.
-> lla64_gcd_step(a, x, y, row, other, apply)
  a.udiv_x(R_X11, x, y)
  a.msub_x(x, R_X11, y, x)
  a.cmp_r(x, R_X10)
  a.b_cond(CC_LO, apply)
  a.madd_x(row, R_X11, other, row)

# Apply a row at limb x12. Products have at most 96 bits and the
# incoming carry is signed. Propagate the signed high half of the
# exact difference plus carry, including carry-out of the low word.
-> lla64_gcd_row(a, dest, x, y, p, q, carry)
  a.mul_x(R_X15, x, p)
  a.umulh_x(R_X16, x, p)
  a.mul_x(R_X17, y, q)
  a.umulh_x(R_X5, y, q)
  a.subs_r(R_X15, R_X15, R_X17)
  a.sbc_x(R_X16, R_X16, R_X5)
  a.adds_r(R_X15, R_X15, carry)
  a.asr_xi(carry, carry, 63)
  a.adc_x(carry, R_X16, carry)
  a.str_x_idx(R_X15, dest, R_X12)

# If the leading words did not admit a step, the two magnitudes may
# differ only in the low limb. For d = |x - y| in 1..2^32-1 compute
# gcd(d, x % d). Each partial remainder is below d, so appending the
# next 32-bit digit fits in an unsigned 64-bit register.
-> lla64_gcd_close(a, restore, word)
  check = a.new_label()
  reduce = a.new_label()
  a.ldr_x(R_X6, R_X2)
  a.ldr_x(R_X7, R_X3)
  a.subs_r(R_X6, R_X6, R_X7)
  a.cneg_x(R_X6, R_X6, CC_LO)
  a.cbz_x(R_X6, restore)
  a.lsr_xi(R_X8, R_X6, 32)
  a.cbnz_x(R_X8, restore)
  a.mov_r(R_X8, R_X4)
  a.bind(check)
  a.ldr_x_idx(R_X9, R_X2, R_X8)
  a.ldr_x_idx(R_X10, R_X3, R_X8)
  a.cmp_r(R_X9, R_X10)
  a.b_cond(CC_NE, restore)
  a.subs_i(R_X8, R_X8, 1)
  a.b_cond(CC_NE, check)
  a.add_i(R_X8, R_X4, 1)
  a.lsl_xi(R_X8, R_X8, 1)
  a.movz_x(R_X7, 0)
  a.bind(reduce)
  a.subs_i(R_X8, R_X8, 1)
  a.ldr_w_idx(R_X9, R_X2, R_X8)
  a.orr_r(R_X9, R_X9, R_X7, 32)
  a.udiv_x(R_X10, R_X9, R_X6)
  a.msub_x(R_X7, R_X10, R_X6, R_X9)
  a.b_cond(CC_NE, reduce)
  a.b(word)

-> lla64_bigint_gcd(is_macho, fallback = "w_bigint_gcd")
  a = CinderA64.new(800)
  slow = a.new_label()
  restore = a.new_label()
  top = a.new_label()
  normalize = a.new_label()
  ready = a.new_label()
  quotient = a.new_label()
  apply = a.new_label()
  limbs = a.new_label()
  finish = a.new_label()
  word = a.new_label()
  close_pair = a.new_label()

  # __bi_ptr masks off the sign at bit 47. The magnitude has a u32
  # limb count at +4 followed by little-endian u64 limbs at +16.
  a.asr_xi(R_X2, R_X0, 48)
  a.asr_xi(R_X3, R_X1, 48)
  a.cmn_i(R_X2, 5)
  a.b_cond(CC_NE, slow)
  a.cmn_i(R_X3, 5)
  a.b_cond(CC_NE, slow)
  a.and_xi(R_X2, R_X0, 0x0000_7FFF_FFFF_FFFF)
  a.and_xi(R_X3, R_X1, 0x0000_7FFF_FFFF_FFFF)
  a.cmp_r(R_X2, R_X3)
  a.b_cond(CC_EQ, slow)
  a.ldr_w(R_X4, R_X2, 4)
  a.ldr_w(R_X5, R_X3, 4)
  # Keep both disjoint scratch arrays within a single 4 KiB frame.
  # The shorter input can be at most one limb shorter.
  capacity = 256
  a.sub_i(R_X8, R_X4, 2)
  a.sub_i(R_X9, R_X5, 2)
  a.cmp_i(R_X8, capacity - 2)
  a.b_cond(CC_HI, slow)
  a.cmp_i(R_X9, capacity - 2)
  a.b_cond(CC_HI, slow)
  a.sub_r(R_X8, R_X4, R_X5)
  a.add_i(R_X8, R_X8, 1)
  a.cmp_i(R_X8, 2)
  a.b_cond(CC_HI, slow)

  # A common factor of 2^47 already rules out an immediate result.
  a.ldr_x(R_X8, R_X2, 16)
  a.ldr_x(R_X9, R_X3, 16)
  a.orr_r(R_X8, R_X8, R_X9)
  a.lsl_xi(R_X8, R_X8, 17)
  a.cbz_x(R_X8, slow)

  a.sub_sp_imm(R_SP, R_SP, capacity * 16)
  a.mov_sp(R_X6, R_SP)
  a.add_sp_imm(R_X7, R_SP, capacity * 8)
  a.sub_i(R_X4, R_X4, 1)
  a.sub_i(R_X5, R_X5, 1)
  a.cmp_r(R_X4, R_X5)
  a.csel_x(R_X8, R_X4, R_X5, CC_HS)
  lla64_gcd_copy(a, R_X6, R_X2, R_X4, R_X8)
  lla64_gcd_copy(a, R_X7, R_X3, R_X5, R_X8)
  a.mov_r(R_X2, R_X6)
  a.mov_r(R_X3, R_X7)
  a.mov_r(R_X4, R_X8)

  # x2 and x3 are the fixed bases. Trim only leading limbs that
  # vanish in both numbers. x4 is the index of the highest live limb.
  a.bind(top)
  a.ldr_x_idx(R_X6, R_X2, R_X4)
  a.ldr_x_idx(R_X7, R_X3, R_X4)
  a.orr_r(R_X8, R_X6, R_X7)
  a.cbnz_x(R_X8, normalize)
  a.subs_i(R_X4, R_X4, 1)
  a.b_cond(CC_NE, top)
  a.b(finish)

  # Take the top 64 bits at the same scale, skipping variable shifts
  # for an already normalized pair (a shift by 64 would be a no-op).
  a.bind(normalize)
  a.clz_x(R_X8, R_X8)
  a.cbz_x(R_X8, ready)
  a.sub_i(R_X9, R_X4, 1)
  a.ldr_x_idx(R_X10, R_X2, R_X9)
  a.ldr_x_idx(R_X11, R_X3, R_X9)
  a.neg_x(R_X9, R_X8)
  a.lsl_x(R_X6, R_X6, R_X8)
  a.lsl_x(R_X7, R_X7, R_X8)
  a.lsr_x(R_X10, R_X10, R_X9)
  a.lsr_x(R_X11, R_X11, R_X9)
  a.orr_r(R_X6, R_X6, R_X10)
  a.orr_r(R_X7, R_X7, R_X11)
  a.bind(ready)
  a.movz_x(R_X10, 1, 2)
  a.cmp_r(R_X6, R_X10)
  a.ccmp_xr(R_X7, R_X10, 0, CC_HS)
  a.b_cond(CC_LO, restore)
  a.movz_x(R_X8, 1)
  a.mov_r(R_X9, R_X10)
  a.bind(quotient)
  lla64_gcd_step(a, R_X6, R_X7, R_X8, R_X9, apply)
  lla64_gcd_step(a, R_X7, R_X6, R_X9, R_X8, apply)
  a.b(quotient)

  # An unchanged matrix means no safe reduction. Every other matrix
  # subtracts a positive multiple at least once, decreasing the sum.
  a.bind(apply)
  a.cmp_i(R_X8, 1)
  a.ccmp_xr(R_X9, R_X10, 0, CC_EQ)
  a.b_cond(CC_EQ, close_pair)
  a.uxtw(R_X6, R_X8)
  a.lsr_xi(R_X7, R_X8, 32)
  a.uxtw(R_X8, R_X9)
  a.lsr_xi(R_X9, R_X9, 32)
  a.movz_x(R_X10, 0)
  a.movz_x(R_X11, 0)
  a.movz_x(R_X12, 0)
  a.bind(limbs)
  a.ldr_x_idx(R_X13, R_X2, R_X12)
  a.ldr_x_idx(R_X14, R_X3, R_X12)
  lla64_gcd_row(a, R_X2, R_X13, R_X14, R_X6, R_X7, R_X10)
  lla64_gcd_row(a, R_X3, R_X14, R_X13, R_X9, R_X8, R_X11)
  a.add_i(R_X12, R_X12, 1)
  a.cmp_r(R_X12, R_X4)
  a.b_cond(CC_LS, limbs)
  a.b(top)

  # Finish the word pair with binary GCD. The close-pair path can
  # provide a zero remainder, in which case x6 is already the GCD.
  a.bind(finish)
  a.ldr_x(R_X6, R_X2)
  a.ldr_x(R_X7, R_X3)
  a.bind(word)
  result = a.new_label()
  reduce = a.new_label()
  a.cbz_x(R_X7, result)
  a.rbit_x(R_X8, R_X6)
  a.rbit_x(R_X9, R_X7)
  a.clz_x(R_X8, R_X8)
  a.clz_x(R_X9, R_X9)
  a.cmp_r(R_X8, R_X9)
  a.csel_x(R_X10, R_X8, R_X9, CC_LO)
  a.lsr_x(R_X6, R_X6, R_X8)
  a.lsr_x(R_X7, R_X7, R_X9)
  # Both inputs are odd. The smaller remains odd, and the signed
  # difference has the same trailing zero count as its magnitude.
  a.bind(reduce)
  a.subs_r(R_X11, R_X6, R_X7)
  a.rbit_x(R_X8, R_X11)
  a.clz_x(R_X8, R_X8)
  a.csel_x(R_X7, R_X6, R_X7, CC_LO)
  a.cneg_x(R_X11, R_X11, CC_LO)
  a.lsr_x(R_X6, R_X11, R_X8)
  a.b_cond(CC_NE, reduce)
  a.lsl_x(R_X6, R_X7, R_X10)
  a.bind(result)
  # The runtime handles heap allocation and sharing for large results.
  a.lsr_xi(R_X8, R_X6, 47)
  a.cbnz_x(R_X8, restore)
  a.movz_x(R_X0, 0xFFFA, 3)
  a.orr_r(R_X0, R_X0, R_X6)
  a.add_sp_imm(R_SP, R_SP, capacity * 16)
  a.ret()
  a.bind(close_pair)
  lla64_gcd_close(a, restore, word)
  a.bind(restore)
  a.add_sp_imm(R_SP, R_SP, capacity * 16)
  a.bind(slow)
  a.b_sym(is_macho ? ("_" + fallback) : fallback)
  raise "Cinder: GCD branch overflow" if !a.patch_fixups()
  a
