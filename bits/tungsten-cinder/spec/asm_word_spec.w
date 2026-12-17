# spec: compiled -- check ARM64 scalar load and store widths against llvm-mc
use ../lib/cinder

-> check_transfer(source, expected)
  a = CinderA64.new()
  state = A64AsmState.new(a)
  state.assemble_text(source)
  if a.buf.len != 4 || a.buf.read_u32_le(0) != expected
    raise "wrong encoding for [source]"

# A wider store of the BigInt length at +4 also overwrites capacity at +8.
check_transfer("str w12, \[x0, #4]", 0xB900040C)
check_transfer("ldr w3, \[x1]", 0xB9400023)
check_transfer("str wzr, \[sp]", 0xB90003FF)
check_transfer("ldr w4, \[x2, #16380]", 0xB97FFC44)
check_transfer("ldur w5, \[x3, #-4]", 0xB85FC065)
check_transfer("stur w6, \[x4, #4]", 0xB8004086)
check_transfer("str w7, \[x5, #-4]!", 0xB81FCCA7)
check_transfer("ldr w8, \[x6], #4", 0xB84044C8)
check_transfer("str w9, \[x7, x12]", 0xB82C68E9)
check_transfer("ldr w10, \[x8, x13, lsl #2]", 0xB86D790A)
check_transfer("ldr x3, \[x1, #8]", 0xF9400423)
check_transfer("str x4, \[x1, #4]", 0xF8004024)
check_transfer("ldrb w3, \[x4, #2]", 0x39400883)
check_transfer("strh w4, \[x5, #4]", 0x790008A4)
<< "ARM64 scalar load/store widths passed"
