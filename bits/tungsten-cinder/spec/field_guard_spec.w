# spec: compiled -- inspect ARM64 encodings and the optimized control flow
use ../lib/cinder

-> parse_field(ir)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_fold_field_guards(func)
  ll_assign_stack_slots(func, true)
  LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))

-> count_opcode(code, mask, pattern)
  at = 0
  found = 0
  while at < code.len
    found += 1 if (code.read_u32_le(at) & mask) == pattern
    at += 4
  found

-> check_field
  ir = <<~LLVM
    define i64 @guard(i64 %x, i64 %y) {
    entry:
      %tag = and i64 %x, -281474976710656
      %check = icmp ne i64 %tag, -1407374883553280
      br i1 %check, label %fail, label %inner
    inner:
      %high = lshr i64 %x, 48
      %again = icmp eq i64 %high, 65531
      br i1 %again, label %yes, label %no
    fail:
      ret i64 0
    yes:
      ret i64 1
    no:
      ret i64 2
    }
  LLVM
  [true, false].each ->(same)
    src = same ? ir : ir.gsub("lshr i64 %x", "lshr i64 %y")
    cc = parse_field(src)
    branches = 0
    cc.fn_ir.blocks.each ->(block)
      block.insts.each ->(ins)
        branches += 1 if ins.op == :cond_br
    raise "unsafe guard elimination" if branches != (same ? 1 : 2)
    code = cc.compile().buf
    raise "expected cmn #5" if count_opcode(code, 0xfffffc1f, 0xb100141f) != 1
    if cinder_host_arch() == "arm64"
      run = cinder_jit_emit_buf(code)
      raise "guard missed" if run == 0 || cinder_raw_call2(run, -1407374883553276, 0) != (same ? 1 : 2)
      raise "guard widened" if cinder_raw_call2(run, -1407374883553281, -1407374883553280) != 0

-> check_pairs
  ir = <<~LLVM
    define i64 @pairs(ptr %p, i64 %a) {
    entry:
      %prev = getelementptr i8, ptr %p, i64 -8
      %x = load i64, ptr %prev
      %y = load i64, ptr %p
      store i64 %a, ptr %p
      %next = getelementptr i8, ptr %p, i64 8
      store i64 %x, ptr %next
      %total = add i64 %x, %y
      ret i64 %total
    }
  LLVM
  [true, false].each ->(plain)
    src = plain ? ir : ir.gsub("load i64", "load volatile i64").gsub("store i64", "store volatile i64")
    code = parse_field(src).compile().buf
    raise "wrong paired load" if count_opcode(code, 0xffff8000, 0xa97f8000) != (plain ? 1 : 0)
    if cinder_host_arch() == "arm64"
      run = cinder_jit_emit_buf(code)
      buf = ByteBuf.new()
      buf.put_u64_le(13)
      buf.put_u64_le(27)
      buf.put_u64_le(83)
      raise "pair execution" if run == 0 || cinder_raw_call2(run, buf.raw_ptr() + 8, 49) != 40
      raise "pair write" if buf.read_u32_le(8) != 49 || buf.read_u32_le(16) != 13

# Inspect the transformation independently of branch lowering. The tail
# keeps the sole remaining parity test. The two copies in the main loop
# must keep their calls even if the result no longer needs a select.
-> check_alternation
  ir = <<~LLVM
    declare i64 @advance(i64)
    define i64 @alternate(i64 %seed, i64 %limit) {
    entry:
      br label %check
    check:
      %x = phi i64 [ %seed, %entry ], [ %result, %body ]
      %i = phi i64 [ 0, %entry ], [ %next, %body ]
      %more = icmp slt i64 %i, %limit
      br i1 %more, label %body, label %exit
    body:
      %v = call i64 @advance(i64 %x)
      %low = and i64 %i, 1
      %odd = icmp ne i64 %low, 0
      %mask = select i1 %odd, i64 37, i64 0
      %result = xor i64 %v, %mask
      %next = add i64 %i, 1
      br label %check
    exit:
      ret i64 %x
    }
  LLVM
  [true, false].each ->(even)
    src = even ? ir : ir.gsub("0, %entry", "1, %entry")
    info = ll_scan_module_and_emit_globals(src, MachO64Writer.new(), true)
    ptr = cinder_heap_str_ptr(wvalue_bits(src) ## i64)
    func = ll_parse_function(src, ptr, info, info.fn_spans[0], false)
    changed = ll_unroll_alternating(func, CinderOptConfig.new(3))
    raise "wrong entry parity" if changed != even
    calls = 0
    masks = 0
    func.blocks.each ->(block)
      block.insts.each ->(item)
        calls += 1 if item.op == :call
        masks += 1 if item.op == :and
    raise "lost calls" if calls != (even ? 3 : 1)
    raise "residual parity tests" if masks != 1

check_alternation()
check_field()
check_pairs()
<< "PASS Cinder fields and paired memory"
