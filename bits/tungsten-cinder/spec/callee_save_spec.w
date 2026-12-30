# spec: compiled -- inspect ARM64 saves and restores at the SP offset limit
use ../lib/cinder

-> check_gpr_saves(macho, level, offset, split, tune = "generic")
  func = LLFunc.new("slots", false, false, LLTY_I64, [])
  cfg = CinderOptConfig.new(level)
  cfg.mcpu = "apple-m3"
  cfg.mtune = tune
  cc = LLA64FuncCompiler.new(func, nil, macho, cfg)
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
check_gpr_saves(true, 3, 504, true, "apple-m3")
check_gpr_saves(true, 3, 512, true, "apple-m3-max")
check_gpr_saves(true, 3, 32752, true, "apple-m3")
check_gpr_saves(true, 2, 32, false)
check_gpr_saves(false, 3, 32, false)

# The third pair tips the M3 schedule toward STP/LDP. Cross the
# signed offset boundary within the save area. The odd tail of a
# seven-register save still occupies a full 16-byte stack slot.
-> check_save_bank(n, tune, paired)
  cfg = CinderOptConfig.new(3)
  cfg.mcpu = "apple-m3"
  cfg.mtune = tune
  fn_ir = LLFunc.new("bank", false, false, LLTY_I64, [])
  cc = LLA64FuncCompiler.new(fn_ir, nil, true, cfg)
  cc.body_frame_bytes = 496 + ((n + 1) / 2) * 16
  regs = [R_X19, R_X20, R_X21, R_X22, R_X23, R_X24, R_X25, R_X26]
  expected = CinderA64.new()
  [false, true].each ->(restore)
    raise "wrong save area" if cc.emit_save_pairs(restore, 496, regs, 0, n, false) != cc.body_frame_bytes
    i = 0
    while i < n
      off = 496 + 8 * i
      if paired && i + 1 < n
        base = off > 504 ? R_FP : R_SP
        disp = off > 504 ? off - cc.body_frame_bytes : off
        if restore
          expected.ldp_x(regs[i], regs[i + 1], base, disp)
        else
          expected.stp_x(regs[i], regs[i + 1], base, disp)
        i += 2
      else
        if restore
          expected.ldr_x(regs[i], R_SP, off)
        else
          expected.str_x(regs[i], R_SP, off)
        i += 1
  code = cc.a.buf
  raise "wrong bank length" if code.len != expected.buf.len
  i = 0
  while i < code.len
    raise "wrong saved pair" if code.read_u32_le(i) != expected.buf.read_u32_le(i)
    i += 4

check_save_bank(5, "apple-m3", false)
check_save_bank(6, "apple-m3-max", true)
check_save_bank(7, "apple-m3", true)
check_save_bank(8, "apple-m3-max", true)
check_save_bank(8, "generic", false)
<< "Cinder ARM64 callee-save checks passed"
