# Stable copy sort for large i32/u32 arrays. This is the native
# w_array_sort ABI from core/runtime/arrays_sort.w. Keep the original
# array intact, including its start offset. No caller-owned scratch.
use ./a64

LLA64_SORT_NAME = "__cinder_sort_i32"

# x8..x11 point at four independent 256-entry count tables. Count the
# original bytes. Only comparisons need a sign-adjusted key. OR together
# the changes between adjacent keys to identify constant digits.
-> lla64_sort_histogram(a)
  clear = a.new_label()
  count = a.new_label()
  a.mov_sp(R_X8, R_SP)
  a.add_i(R_X9, R_X8, 1024)
  a.add_i(R_X10, R_X8, 2048)
  a.add_i(R_X11, R_X8, 3072)
  a.mov_r(R_X4, R_X8)
  a.add_i(R_X5, R_X8, 1, 1)
  a.bind(clear)
  a.stp_x(R_XZR, R_XZR, R_X4, 16)
  a.stp_x(R_XZR, R_XZR, R_X4, 32)
  a.stp_x(R_XZR, R_XZR, R_X4, 48)
  a.stp_post(R_XZR, R_XZR, R_X4, 64)
  a.cmp_r(R_X4, R_X5)
  a.b_cond(CC_NE, clear)
  a.mov_r(R_X4, R_X22)
  a.add_r(R_X5, R_X22, R_X20, 2)
  a.mov_imm64(R_X26, 0)
  a.mov_imm64(R_X27, 0)
  a.lsl_wi(R_X28, R_X21, 31)
  a.ldr_w(R_X7, R_X4)
  a.eor_r(R_X7, R_X7, R_X28)
  a.bind(count)
  a.ldr_w(R_X6, R_X4)
  a.add_i(R_X4, R_X4, 4)
  i = 0
  while i < 4
    a.ubfx_w(R_X12 + i, R_X6, i * 8, 8)
    a.ldr_w_idx(R_X0 + i, R_X8 + i, R_X12 + i)
    i += 1
  a.eor_r(R_X6, R_X6, R_X28)
  a.cmp_r(R_X6, R_X7)
  a.csel_x(R_X26, R_X26, R_X20, CC_HS)
  a.eor_r(R_X16, R_X6, R_X7)
  a.orr_r(R_X27, R_X27, R_X16)
  a.mov_r(R_X7, R_X6)
  i = 0
  while i < 4
    a.add_i(R_X0 + i, R_X0 + i, 1)
    a.str_w_idx(R_X0 + i, R_X8 + i, R_X12 + i)
    i += 1
  a.cmp_r(R_X4, R_X5)
  a.b_cond(CC_NE, count)

# Load independent words together but consume positions in input order.
# Equal bytes in the same group must see every preceding increment.
-> lla64_sort_scatter(a, shift, width)
  i = 0
  while i < width
    a.ldr_w(R_X8 + i, R_X0, i * 4)
    a.ubfx_w(R_X12 + i, R_X8 + i, shift, 8)
    i += 1
  a.add_i(R_X0, R_X0, width * 4)
  i = 0
  while i < width
    a.ldr_w_idx(R_X16, R_X4, R_X12 + i)
    a.add_i(R_X17, R_X16, 1)
    a.str_w_idx(R_X17, R_X4, R_X12 + i)
    a.str_w_idx(R_X8 + i, R_X1, R_X16)
    i += 1

# x0 is the source, x1 the destination, x2 the other output buffer.
# For signed keys rotate the high-byte prefix sum by 128 buckets.
-> lla64_sort_digit(a, digit)
  skip = a.new_label()
  prefix = a.new_label()
  group = a.new_label()
  tail = a.new_label()
  swap = a.new_label()
  a.ubfx_w(R_X3, R_X27, digit * 8, 8)
  a.cbz_x(R_X3, skip)
  a.add_i(R_X4, R_SP, digit * 1024)
  a.mov_imm64(R_X5, 0)
  a.mov_imm64(R_X6, 0)
  a.bind(prefix)
  index = digit == 3 ? R_X7 : R_X5
  a.eor_r(index, R_X5, R_X28) if digit == 3
  a.ldr_w_idx(R_X8, R_X4, index)
  a.str_w_idx(R_X6, R_X4, index)
  a.add_r(R_X6, R_X6, R_X8)
  a.add_i(R_X5, R_X5, 1)
  a.cmp_i(R_X5, 256)
  a.b_cond(CC_NE, prefix)
  a.lsr_xi(R_X3, R_X20, 2)
  a.bind(group)
  lla64_sort_scatter(a, digit * 8, 4)
  a.subs_i(R_X3, R_X3, 1)
  a.b_cond(CC_NE, group)
  a.and_xi(R_X3, R_X20, 3)
  a.cbz_x(R_X3, swap)
  a.bind(tail)
  lla64_sort_scatter(a, digit * 8, 1)
  a.subs_i(R_X3, R_X3, 1)
  a.b_cond(CC_NE, tail)
  a.bind(swap)
  a.mov_r(R_X0, R_X1)
  a.mov_r(R_X1, R_X2)
  a.mov_r(R_X2, R_X0)
  a.bind(skip)

-> lla64_sort_i32(is_macho)
  a = CinderA64.new(1536)
  sym = is_macho ? "_" : ""
  slow = a.new_label()
  success = a.new_label()
  allocate = a.new_label()
  failed = a.new_label()
  copy = a.new_label()
  finish = a.new_label()
  a.asr_xi(R_X9, R_X0, 48)
  a.cmn_i(R_X9, 12)
  a.b_cond(CC_NE, slow)
  a.and_x_ptr47(R_X9, R_X0)
  a.ldrb(R_X10, R_X9, 1)
  a.sub_i(R_X11, R_X10, 32)
  a.cmp_i(R_X11, 1)
  a.b_cond(CC_HI, slow)
  a.ldr_w(R_X11, R_X9, 8)
  a.cmp_i(R_X11, 256)
  a.b_cond(CC_LO, slow)
  a.tbnz(R_X11, 31, slow)
  a.stp_pre(R_FP, R_LR, R_SP, -96)
  a.mov_sp(R_FP, R_SP)
  i = 0
  while i < 10
    a.stp_x(R_X19 + i, R_X20 + i, R_SP, 16 + 8 * i)
    i += 2
  a.sub_i(R_SP, R_SP, 1, 1)
  a.mov_r(R_X19, R_X0)
  a.mov_r(R_X20, R_X11)
  a.mov_r(R_X21, R_X10)
  a.ldrsw(R_X12, R_X9, 4)
  a.ldr_x(R_X22, R_X9, 16)
  a.add_r(R_X22, R_X22, R_X12, 2)
  lla64_sort_histogram(a)
  # Count only bytes which vary. Ordered arrays need just a copy.
  a.mov_imm64(R_X25, 0)
  a.cbz_x(R_X26, allocate)
  a.mov_imm64(R_X26, 0)
  i = 0
  while i < 4
    a.ubfx_w(R_X9, R_X27, i * 8, 8)
    a.cmp_i(R_X9, 0)
    a.cset(R_X9, CC_NE)
    a.add_r(R_X26, R_X26, R_X9)
    i += 1
  a.cmp_i(R_X26, 1)
  a.b_cond(CC_EQ, allocate)
  a.lsl_xi(R_X0, R_X20, 2)
  a.bl_sym(sym + "malloc")
  a.cbz_x(R_X0, failed)
  a.mov_r(R_X25, R_X0)
  a.bind(allocate)
  a.mov_r(R_X0, R_X21)
  a.mov_r(R_X1, R_X20)
  a.bl_sym(sym + "__arr_alloc_uninit_sized_slow")
  a.mov_r(R_X24, R_X0)
  a.and_x_ptr47(R_X9, R_X0)
  a.ldr_x(R_X23, R_X9, 16)
  a.cbz_x(R_X26, copy)
  # Odd pass counts start in the result. Even counts start in scratch.
  a.mov_r(R_X0, R_X22)
  a.tst_low_x(R_X26, 1)
  a.csel_x(R_X1, R_X23, R_X25, CC_NE)
  a.csel_x(R_X2, R_X25, R_X23, CC_NE)
  a.lsr_wi(R_X28, R_X28, 24)
  i = 0
  while i < 4
    lla64_sort_digit(a, i)
    i += 1
  a.cbz_x(R_X25, finish)
  a.mov_r(R_X0, R_X25)
  a.bl_sym(sym + "free")
  a.b(finish)
  a.bind(copy)
  a.mov_r(R_X0, R_X23)
  a.mov_r(R_X1, R_X22)
  a.lsl_xi(R_X2, R_X20, 2)
  a.bl_sym(sym + "memcpy")
  a.bind(finish)
  a.mov_r(R_X0, R_X24)
  a.bind(failed)
  a.mov_r(R_X9, R_X19)
  a.add_i(R_SP, R_SP, 1, 1)
  i = 0
  while i < 10
    a.ldp_x(R_X19 + i, R_X20 + i, R_SP, 16 + 8 * i)
    i += 2
  a.ldp_post(R_FP, R_LR, R_SP, 96)
  a.cbnz_x(R_X0, success)
  a.mov_r(R_X0, R_X9)
  a.b(slow)
  a.bind(success)
  a.ret()
  a.bind(slow)
  a.b_sym(sym + "w_array_sort")
  raise "Cinder: radix sort branch overflow" if !a.patch_fixups()
  a
