# spec: compiled -- inspect and execute ARM64 code without IR simplification
use ../lib/cinder

-> compile_edges(ir)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  cc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
  cc.compile().buf

# Shift counts are masked by the CPU. When the subtraction also
# contributes to the returned value, its high bits must be preserved.
-> check_reverse_count(width, base, escape)
  ir = <<~LLVM
    define i64 @shift(i64 %word, i64 %count) {
    entry:
      INPUTS
      %amt = sub TY BASE, %n
      %left = shl TY %x, %amt
      %right = lshr TY %x, %amt
      %bits = xor TY %left, %right
      %sum = add TY %bits, EXTRA
      RESULT
      ret i64 %out
    }
  LLVM
  inputs = width == 32 ? "%x = trunc i64 %word to i32\n  %n = trunc i64 %count to i32" : "%x = add i64 %word, 0\n  %n = add i64 %count, 0"
  result = width == 32 ? "%out = zext i32 %sum to i64" : "%out = add i64 %sum, 0"
  ir = ir.gsub("INPUTS", inputs).gsub("RESULT", result).gsub("TY", "i[width]")
  code = compile_edges(ir.gsub("BASE", base.to_s()).gsub("EXTRA", escape ? "%amt" : "0"))
  # NEG Wd, Wm or MVN Wd, Wm.
  opcode = base == width ? 0x4B0003E0 : 0x2A2003E0
  i = 0
  while i < code.len && (code.read_u32_le(i) & 0xFFE0FFE0) != opcode
    i += 4
  if (i < code.len) == escape
    raise "wrong reverse shift count selection"
  if cinder_host_arch() == "arm64"
    run = cinder_jit_emit_buf(code)
    if run == 0
      raise "could not load shift test"
    word = 0x1234_5678_0123_4567 ## i64
    mask = (width == 32 ? 0xFFFF_FFFF : -1) ## i64
    x = (word & mask) ## i64
    n = base - width + 1
    while n < width
      amt = (base - n) ## i64
      bits = (x << amt) ^ (x >> amt)
      expected = (bits + ((escape ? amt : 0) ## i64)) & mask
      got = cinder_raw_call2(run, word, n)
      if got != expected
        raise "wrong shift for [width]-bit reverse count [amt]"
      n += 1

[32, 64].each ->(width)
  [width - 1, width].each ->(base)
    check_reverse_count(width, base, false)
    check_reverse_count(width, base, true)

# A branch may consume the return register only if the callee result
# has no other user. Keep the second use live across the branch.
-> check_call_branch(pred, reuse)
  ir = <<~LLVM
    define i64 @choose(ptr %fn, i64 %arg) {
    entry:
      %v = call i64 %fn(i64 %arg)
      %test = icmp PRED i64 %v, 0
      br i1 %test, label %yes, label %no
    yes:
      ret i64 11
    no:
      ret i64 OTHER
    }
  LLVM
  ir = ir.gsub("PRED", pred).gsub("OTHER", reuse ? "%v" : "17")
  code = compile_edges(ir)
  i = 0
  while i + 8 <= code.len && (code.read_u32_le(i) & 0xFFFFFC1F) != 0xD63F0000
    i += 4
  if i + 8 > code.len
    raise "missing indirect call"
  # CBZ or CBNZ on X0 immediately after BLR.
  if ((code.read_u32_le(i + 4) & 0xFE00001F) == 0xB4000000) == reuse
    raise "wrong register for the call result"
  if cinder_host_arch() == "arm64"
    identity = CinderA64.new()
    identity.ret()
    fn_ptr = cinder_jit_emit_buf(identity.buf)
    run = cinder_jit_emit_buf(code)
    if run == 0 || fn_ptr == 0
      raise "could not load call test"
    [0, 42, 0x1_0000_0000].each ->(arg)
      hit = pred == "eq" ? arg == 0 : arg != 0
      expected = hit ? 11 : (reuse ? arg : 17)
      if cinder_raw_call2(run, fn_ptr, arg) != expected
        raise "wrong branch on a call result"

check_call_branch("eq", false)
check_call_branch("ne", false)
check_call_branch("eq", true)

# A scalar CSEL reads register 31 as zero. Exercise both operand
# positions, with the condition in NZCV and with a separate i1.
-> check_zero_select(fused, left)
  ir = <<~LLVM
    define i64 @choose(i64 %x, i64 %flag) {
    entry:
      CONDITION
      %r = select i1 %test, i64 FIRST, i64 SECOND
      ret i64 %r
    }
  LLVM
  cond = fused ? "%test = icmp ne i64 %flag, 0" : "%test = trunc i64 %flag to i1"
  ir = ir.gsub("CONDITION", cond).gsub("FIRST", left ? "0" : "%x").gsub("SECOND", left ? "%x" : "0")
  code = compile_edges(ir)
  i = 0
  while i < code.len && (code.read_u32_le(i) & 0xFFE00C00) != 0x9A800000
    i += 4
  if i == code.len || ((code.read_u32_le(i) >> (left ? 5 : 16)) & 31) != R_XZR
    raise "expected a zero register in CSEL"
  if cinder_host_arch() == "arm64"
    run = cinder_jit_emit_buf(code)
    x = 0x1_0000_0005 ## i64
    if run == 0 || cinder_raw_call2(run, x, 0) != (left ? x : 0) || cinder_raw_call2(run, x, 1) != (left ? 0 : x)
      raise "wrong result with zero in CSEL"

check_zero_select(true, true)
check_zero_select(true, false)
check_zero_select(false, true)
check_zero_select(false, false)

<< "Cinder ARM64 scalar peephole checks passed"
