# spec: compiled -- inspect ARM64 saves and restores at the SP offset limit
use ../lib/cinder

-> check_gpr_saves(macho, level, offset, split)
  func = LLFunc.new("slots", false, false, LLTY_I64, [])
  cc = LLA64FuncCompiler.new(func, nil, macho, CinderOptConfig.new(level))
  cc.body_frame_bytes = offset + 16
  regs = [R_X19, R_X20]
  [false, true].each ->(restore)
    if cc.emit_save_pairs(restore, offset, regs, 0, 2, false) != offset + 16
      raise "callee-save area changed size"
  expected = CinderA64.new()
  if split
    expected.str_x(R_X19, R_SP, offset)
    expected.str_x(R_X20, R_SP, offset + 8)
    expected.ldr_x(R_X19, R_SP, offset)
    expected.ldr_x(R_X20, R_SP, offset + 8)
  elsif offset > 504
    expected.stp_x(R_X19, R_X20, R_FP, -16)
    expected.ldp_x(R_X19, R_X20, R_FP, -16)
  else
    expected.stp_x(R_X19, R_X20, R_SP, offset)
    expected.ldp_x(R_X19, R_X20, R_SP, offset)
  code = cc.a.buf
  if code.len != expected.buf.len
    raise "wrong number of save or restore instructions"
  i = 0
  while i < code.len
    if code.read_u32_le(i) != expected.buf.read_u32_le(i)
      raise "wrong register or offset in callee save or restore"
    i += 4

check_gpr_saves(true, 3, 32, true)
check_gpr_saves(true, 3, 32752, true)
check_gpr_saves(true, 3, 32768, false)
check_gpr_saves(true, 2, 32, false)
check_gpr_saves(false, 3, 32, false)
<< "Cinder ARM64 callee-save checks passed"
