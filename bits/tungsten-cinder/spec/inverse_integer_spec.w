# spec: compiled -- inspect optimized SSA and execute the ARM64 result
use ../lib/cinder

-> inverse_code(body, identity = false)
  ir = "define i64 @calc(i64 %x, i64 %y) {\nentry:\n  " + body + "\n  ret i64 %r\n}\n"
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  f = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  cfg = CinderOptConfig.new(3)
  ll_opt_function(f, nil, cfg)
  ops = f.blocks[0].insts
  if body.index("sext") != nil
    ops.each ->(ins)
      raise "missed known narrow product" if ins.op == :mul || ins.op == :sdiv
  if identity && (ops.size() != 1 || ops[0].op != :ret || ops[0].k0 != LLOP_VAL || ops[0].v0 != 0)
    raise "failed to cancel [body]"
  LLA64FuncCompiler.new(f, info, true, cfg).compile().buf

inverse_code("%a = add i64 %x, 6\n  %r = sub i64 %a, 6", true)
inverse_code("%a = add i64 %y, %x\n  %r = sub i64 %a, %y", true)
inverse_code("%a = sub i64 %x, %y\n  %r = add i64 %y, %a", true)
inverse_code("%a = xor i64 %x, %y\n  %r = xor i64 %y, %a", true)

if cinder_host_arch() == "arm64"
  signed = inverse_code("%a = mul i64 %x, 2\n  %r = sdiv i64 %a, 2")
  unsigned = inverse_code("%a = mul i64 2, %x\n  %r = udiv i64 %a, 2")
  narrow = inverse_code("%a = trunc i64 %x to i32\n  %b = sext i32 %a to i64\n  %p = mul i64 %b, 3\n  %r = sdiv i64 %p, 3")
  si = cinder_jit_emit_buf(signed)
  ui = cinder_jit_emit_buf(unsigned)
  ni = cinder_jit_emit_buf(narrow)
  reverse = cinder_jit_emit_buf(inverse_code("%a = sub i64 %y, %x\n  %r = add i64 %a, %y"))
  raise "inverse JIT" if si == 0 || ui == 0 || ni == 0 || reverse == 0
  raise "reversed subtraction" if cinder_raw_call2(reverse, 7, 5) != 3
  [0, -1, 7, -17, 0x7FFF_FFFF_FFFF_FFFF, 0x4000_0000_0000_0000, -0x4000_0000_0000_0001, 0x8000_0000].each ->(value)
    x = value ## i64
    raise "signed overflow [x]" if cinder_raw_call2(si, x, 0) != ((x << 1) >> 1)
    raise "unsigned overflow [x]" if cinder_raw_call2(ui, x, 0) != (x & (0x7FFF_FFFF_FFFF_FFFF ## i64))
    raise "signed extension [x]" if cinder_raw_call2(ni, x, 0) != ((x << 32) >> 32)
<< "Integer cancellation checks passed"
