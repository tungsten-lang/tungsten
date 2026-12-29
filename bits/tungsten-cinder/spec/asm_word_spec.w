# spec: compiled -- check ARM64 scalar instruction widths against llvm-mc
use ../lib/cinder

-> check_encoding(source, expected)
  a = CinderA64.new()
  state = A64AsmState.new(a)
  state.assemble_text(source)
  if a.buf.len != 4 || a.buf.read_u32_le(0) != expected
    raise "wrong encoding for [source]"

# A wider store of the BigInt length at +4 also overwrites capacity at +8.
check_encoding("str w12, \[x0, #4]", 0xB900040C)
check_encoding("ldr w3, \[x1]", 0xB9400023)
check_encoding("str wzr, \[sp]", 0xB90003FF)
check_encoding("ldr w4, \[x2, #16380]", 0xB97FFC44)
check_encoding("ldur w5, \[x3, #-4]", 0xB85FC065)
check_encoding("stur w6, \[x4, #4]", 0xB8004086)
check_encoding("str w7, \[x5, #-4]!", 0xB81FCCA7)
check_encoding("ldr w8, \[x6], #4", 0xB84044C8)
check_encoding("str w9, \[x7, x12]", 0xB82C68E9)
check_encoding("ldr w10, \[x8, x13, lsl #2]", 0xB86D790A)
check_encoding("ldr x3, \[x1, #8]", 0xF9400423)
check_encoding("str x4, \[x1, #4]", 0xF8004024)
check_encoding("ldrb w3, \[x4, #2]", 0x39400883)
check_encoding("strh w4, \[x5, #4]", 0x790008A4)
# Scalar seed guard, vector exactness checks and ordered horizontal sum.
check_encoding("fmov d0, x3", 0x9E670060)
check_encoding("fmov x0, d0", 0x9E660000)
check_encoding("frintn d1, d0", 0x1E644001)
check_encoding("fcmp d0, d1", 0x1E612000)
check_encoding("fmul.2d v4, v4, v16", 0x6E70DC84)
check_encoding("frintn.2d v17, v5", 0x4E6188B1)
check_encoding("facgt.2d v21, v1, v5", 0x6EE5EC35)
check_encoding("fcmeq.2d v17, v17, v5", 0x4E65E631)
check_encoding("uminv.16b b16, v16", 0x6E31AA10)
check_encoding("fadd.2d v4, v4, v6", 0x4E66D484)
check_encoding("faddp.2d d2, v2", 0x7E70D842)
check_encoding("fadd d0, d0, d2", 0x1E622800)
# A high numerator bit must not turn the unsigned estimate into SDIV.
check_encoding("udiv x4, x0, x1", 0x9AC10804)
check_encoding("sdiv w4, w4, w1", 0x1AC10C84)
check_encoding("udiv w4, w4, w1", 0x1AC10884)
check_encoding("sdiv x0, x4, x1", 0x9AC10C80)
# Vector byte offsets include both endpoints and the limb carry splice.
check_encoding("ext.16b v0, v1, v2, #0", 0x6E020020)
check_encoding("ext.16b v18, v7, v4, #8", 0x6E0440F2)
check_encoding("ext.16b v31, v3, v29, #15", 0x6E1D787F)
a = CinderA64.new()
a.ldr_q_idx(R_D0, R_X11, R_X17)
raise "wrong byte-indexed group load" if a.buf.read_u32_le(0) != 0x3CF16960
a.udot_4s(R_D7, R_D3, R_D16)
a.addv_4s(R_D4, R_D6)
raise "wrong unsigned byte dot product" if a.buf.read_u32_le(4) != 0x6E909467
raise "wrong horizontal word sum" if a.buf.read_u32_le(8) != 0x4EB1B8C4
<< "ARM64 scalar and group encodings passed"
