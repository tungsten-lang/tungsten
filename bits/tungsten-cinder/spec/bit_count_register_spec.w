# spec: compiled -- inspect ARM64 allocation across intrinsics and calls
use ../lib/cinder

-> check_bit_count_registers()
  ir = <<~LLVM
    declare i64 @llvm.cttz.i64(i64, i1)
    declare i64 @use(i64, i64, i64, i64, i64, i64, i64, i64)
    define i64 @count(i64 %n) {
    entry:
      %a = add i64 %n, 1
      %b = add i64 %n, 2
      %c = add i64 %n, 3
      %d = add i64 %n, 4
      %shift = call i64 @llvm.cttz.i64(i64 %n, i1 false)
      %arg = add i64 %n, 5
      %keep = add i64 %n, 6
      %r = lshr i64 %a, %shift
      %v = call i64 @use(i64 %r, i64 %b, i64 %c, i64 %d, i64 %n, i64 %n, i64 %n, i64 %arg)
      %y = add i64 %v, %keep
      ret i64 %y
    }
  LLVM
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(fn_ir)
  fc = LLA64FuncCompiler.new(fn_ir, info, true, CinderOptConfig.new(3))
  fc.compute_layout()
  ["a", "b", "c", "d", "shift", "arg", "keep"].each ->(name)
    reg = fc.slot_reg_g[fn_ir.val_slot[fn_ir.val_map[name]]]
    if [R_X4, R_X5, R_X6, R_X7].include?(reg) != (name == "shift")
      raise "unsafe argument register assignment for " + name
    if [R_X8, R_X13, R_X14, R_X15].include?(reg) != ["a", "b", "c", "d"].include?(name)
      raise "unexpected scratch allocation for " + name

# The top halfword is independent of the low 47 bits. In particular,
# the bit between the two must be cleared even when the source sets it.
-> check_masked_tag()
  ir = <<~LLVM
    define i64 @tag(i64 %pad, i64 %n) {
    entry:
      %payload = and i64 %n, 140737488355327
      %boxed = or i64 %payload, -1407374883553280
      ret i64 %boxed
    }
  LLVM
  obj = cinder_compile_ll_a64(ir, true, CinderOptConfig.new(3))
  i = 0
  while i < obj.text.len && (obj.text.read_u32_le(i) & 0xFFFFFC00) != 0xB340B800
    i += 4
  if i >= obj.text.len
    raise "missing 47-bit BFXIL"
  if cinder_host_arch() == "arm64"
    fp = cinder_jit_emit_buf(obj.text)
    if fp == 0
      raise "could not load masked tag function"
    # With the source already in x0, the tag must be installed last.
    same = ir.gsub("%pad, i64 %n", "%n")
    inplace = cinder_compile_ll_a64(same, true, CinderOptConfig.new(3))
    fp1 = cinder_jit_emit_buf(inplace.text)
    if fp1 == 0
      raise "could not load in-place tag function"
    vals = i64[4]
    vals[0] = 0
    vals[1] = -1
    vals[2] = 0x8000_0000_0000
    vals[3] = 0xABCD_1234_5678_9ABC ## i64
    i = 0
    while i < 4
      v = vals[i]
      expected = (v & 0x7FFF_FFFF_FFFF) | (0xFFFB_0000_0000_0000 ## i64)
      if cinder_raw_call2(fp, 0, v) != expected || cinder_raw_call1(fp1, v) != expected
        raise "wrong masked tag"
      i += 1

check_masked_tag()
check_bit_count_registers()
<< "Cinder bit count register checks passed"
