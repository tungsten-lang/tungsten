# Add positive BigInts of equal or adjacent lengths on the slow edge of an integer
# recurrence. Match __bi_mag_add in core/runtime/bigint_rt.w, including
# its spare carry word. The two operands may be the same object.
use ./a64

LLA64_ADD_NAME = "__cinder_bigint_add"

# Load ahead of the dependent carry chain. Only ADCS may change NZCV
# between the first limb and the final ADC.
-> lla64_add_four(a, off, step, interleave)
  # The main loop uses fixed offsets. Short tails advance all three
  # pointers on their first pair, addressing the rest relative to it.
  if step == 0
    a.ldp_x(R_X7, R_X8, R_X1, off)
    a.ldp_x(R_X9, R_X10, R_X2, off)
  else
    a.ldp_post(R_X7, R_X8, R_X1, step)
    a.ldp_post(R_X9, R_X10, R_X2, step)
  if interleave
    a.adcs_x(R_X7, R_X7, R_X9)
    a.adcs_x(R_X8, R_X8, R_X10)
  a.ldp_x(R_X11, R_X12, R_X1, off + 16 - step)
  a.ldp_x(R_X13, R_X14, R_X2, off + 16 - step)
  if !interleave
    a.adcs_x(R_X7, R_X7, R_X9)
    a.adcs_x(R_X8, R_X8, R_X10)
  a.adcs_x(R_X11, R_X11, R_X13)
  a.adcs_x(R_X12, R_X12, R_X14)
  if step == 0
    a.stp_x(R_X7, R_X8, R_X5, off)
  else
    a.stp_post(R_X7, R_X8, R_X5, step)
  a.stp_x(R_X11, R_X12, R_X5, off + 16 - step)

-> lla64_bigint_add(is_macho, interleave = false)
  a = CinderA64.new(640)
  slow = a.new_label()
  loop16 = a.new_label()
  eight = a.new_label()
  carry = a.new_label()
  four = a.new_label()
  two = a.new_label()
  one = a.new_label()
  finish = a.new_label()

  # Check tag 0xFFFB, then test alignment (including the sign at bit 0)
  # before reading either signed limb count. Negative sizes fail the
  # unsigned range test, as do zero and single-limb magnitudes.
  a.asr_xi(R_X2, R_X0, 48)
  a.asr_xi(R_X3, R_X1, 48)
  a.cmn_i(R_X2, 5)
  a.b_cond(CC_NE, slow)
  a.cmn_i(R_X3, 5)
  a.b_cond(CC_NE, slow)
  a.and_xi(R_X2, R_X0, 0x0000_FFFF_FFFF_FFFF)
  a.and_xi(R_X3, R_X1, 0x0000_FFFF_FFFF_FFFF)
  a.cbz_x(R_X2, slow)
  a.cbz_x(R_X3, slow)
  a.orr_r(R_X4, R_X2, R_X3)
  a.tst_low_x(R_X4, 3)
  a.b_cond(CC_NE, slow)
  a.ldr_w(R_X4, R_X2, 4)
  a.ldr_w(R_X5, R_X3, 4)
  # Normalize to (long, short) before allocating. The extra high
  # limb may propagate the carry one more word, even for all ones.
  a.cmp_r(R_X4, R_X5)
  a.csel_x(R_X6, R_X2, R_X3, CC_HS)
  a.csel_x(R_X3, R_X3, R_X2, CC_HS)
  a.mov_r(R_X2, R_X6)
  a.csel_x(R_X6, R_X4, R_X5, CC_HS)
  a.csel_x(R_X5, R_X5, R_X4, CC_HS)
  a.sub_i(R_X7, R_X5, 2)
  a.cmp_i(R_X7, 4095)
  a.b_cond(CC_HI, slow)
  a.sub_r(R_X7, R_X6, R_X5)
  a.cmp_i(R_X7, 1)
  a.b_cond(CC_HI, slow)

  # As in the runtime, allocate a fresh result before adding. Save
  # both source addresses and the length across the allocator call.
  a.stp_pre(R_FP, R_LR, R_SP, -48)
  a.mov_sp(R_FP, R_SP)
  a.stp_x(R_X2, R_X3, R_SP, 16)
  a.stp_x(R_X5, R_X7, R_SP, 32)
  a.add_i(R_X0, R_X6, 1)
  a.bl_sym(is_macho ? "_w_bigint_alloc_hot" : "w_bigint_alloc_hot")
  a.ldp_x(R_X1, R_X2, R_SP, 16)
  a.ldp_x(R_X3, R_X15, R_SP, 32)
  a.ldp_post(R_FP, R_LR, R_SP, 48)

  a.and_xi(R_X4, R_X0, 0x0000_FFFF_FFFF_FFFF)
  a.add_i(R_X1, R_X1, 16)
  a.add_i(R_X2, R_X2, 16)
  a.add_i(R_X5, R_X4, 16)
  a.lsr_xi(R_X6, R_X3, 4)
  a.cmn_r(R_XZR, R_XZR)
  a.cbz_x(R_X6, eight)
  a.bind(loop16)
  # Keep the load and store bases independent of pair writeback.
  i = 0
  while i < 128
    lla64_add_four(a, i, 0, interleave)
    i += 32
  a.add_i(R_X1, R_X1, 128)
  a.add_i(R_X2, R_X2, 128)
  a.add_i(R_X5, R_X5, 128)
  a.sub_i(R_X6, R_X6, 1)
  a.cbnz_x(R_X6, loop16)
  a.bind(eight)
  a.tbz(R_X3, 3, four)
  lla64_add_four(a, 0, 64, interleave)
  lla64_add_four(a, -32, 0, interleave)
  a.bind(four)
  a.tbz(R_X3, 2, two)
  lla64_add_four(a, 0, 32, interleave)
  a.bind(two)
  a.tbz(R_X3, 1, one)
  a.ldp_post(R_X7, R_X8, R_X1, 16)
  a.ldp_post(R_X9, R_X10, R_X2, 16)
  a.adcs_x(R_X7, R_X7, R_X9)
  a.adcs_x(R_X8, R_X8, R_X10)
  a.stp_post(R_X7, R_X8, R_X5, 16)
  a.bind(one)
  a.tbz(R_X3, 0, finish)
  a.ldr_x(R_X7, R_X1)
  a.add_i(R_X1, R_X1, 8)
  a.ldr_x(R_X8, R_X2)
  a.adcs_x(R_X7, R_X7, R_X8)
  a.str_x_post(R_X7, R_X5, 8)
  a.bind(finish)
  a.cbz_x(R_X15, carry)
  a.ldr_x(R_X7, R_X1)
  a.adcs_x(R_X7, R_X7, R_XZR)
  a.str_x_post(R_X7, R_X5, 8)
  a.add_i(R_X3, R_X3, 1)
  a.bind(carry)
  a.adc_x(R_X6, R_XZR, R_XZR)
  a.str_x(R_X6, R_X5)
  a.add_r(R_X3, R_X3, R_X6)
  a.str_w(R_X3, R_X4, 4)
  a.ret()
  a.bind(slow)
  a.b_sym(is_macho ? "_w_add" : "w_add")
  raise "Cinder: BigInt addition branch overflow" if !a.patch_fixups()
  a

# Inline the unique positive accumulator path of w_bigint_loop_add.
# The ownership pass, not an ordinary +, selects this runtime entry.
# x0..x2 remain valid for the original call up to the final store.
-> lla64_loop_increment(a, sym, step)
  slow = a.new_label()
  done = a.new_label()
  a.asr_xi(R_X9, R_X0, 48)
  a.cmn_i(R_X9, 5)                         # FFFB
  a.b_cond(CC_NE, slow)
  a.tst_low_x(R_X0, 4)                     # reject sign alias and reserved tags
  a.b_cond(CC_NE, slow)
  a.ubfx_x(R_X10, R_X0, 0, 48)
  a.cbz_x(R_X10, slow)
  if step == 0
    # Counted additions pass a dynamic batch and an inline zero seed.
    # The high 17 bits check both the FFFA tag and a clear sign bit.
    a.asr_xi(R_X9, R_X1, 47)
    a.cmn_i(R_X9, 12)
    a.b_cond(CC_NE, slow)
    a.ubfx_x(R_X11, R_X1, 0, 47)
    a.cbz_x(R_X11, slow)
  else
    a.and_xi(R_X9, R_X2, -2)
    a.cmp_r(R_X9, R_X0)
    a.b_cond(CC_EQ, slow)                    # borrowed seed or its sign alias
    a.asr_xi(R_X9, R_X2, 49)
    a.cmn_i(R_X9, 3)                         # FFFA or FFFB
    a.b_cond(CC_NE, slow)
  a.ldrh(R_X9, R_X10)
  a.cmp_i(R_X9, 1)
  a.b_cond(CC_NE, slow)
  a.ldrsw(R_X9, R_X10, 4)
  a.cmp_i(R_X9, 0)
  a.b_cond(CC_LE, slow)
  a.ldr_x(R_X9, R_X10, 16)
  if step == 0
    a.adds_r(R_X9, R_X9, R_X11)
  else
    a.adds_i(R_X9, R_X9, step)
  a.b_cond(CC_HS, slow)                    # carry needs the general add
  a.str_x(R_X9, R_X10, 16)
  a.b(done)
  a.bind(slow)
  a.bl_sym(sym)
  a.bind(done)
