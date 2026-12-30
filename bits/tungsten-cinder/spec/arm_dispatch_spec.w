# spec: compiled -- inspect ARM64 switch edges and method cache loads
use ../lib/cinder

-> has_op(buf, word)
  i = 0
  while i < buf.len
    return true if buf.read_u32_le(i) == word
    i += 4
  false

# A hole, the two bounds and widely separated keys all reach a
# default that needs a PHI move. The hit arms also share a target.
-> switch_code(last, level)
  ir = <<~LLVM
    define i64 @choose(i64 %key, i64 %fallback) {
    entry:
      switch i64 %key, label %done [
        i64 13, label %a
        i64 6, label %b
        i64 7, label %a
        i64 9, label %b
        i64 10, label %a
        i64 14, label %b
        i64 16, label %a
        i64 LAST, label %b
      ]
    a:
      br label %done
    b:
      br label %done
    done:
      %answer = phi i64 [ %fallback, %entry ], [ 77, %a ], [ 121, %b ]
      ret i64 %answer
    }
  LLVM
  ir = ir.gsub("LAST", last.to_s())
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  cc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(level))
  cc.compile().buf

[17, 4095, -31].each ->(last)
  code = switch_code(last, 3)
  # BR X11 only for the bounded cluster.
  raise "table selection [last]" if has_op(code, 0xD61F0160) != (last == 17)
  if cinder_host_arch() == "arm64"
    run = cinder_jit_emit_buf(code)
    raise "switch JIT" if run == 0
    [-1, 0, 5, 6, 7, 8, 9, 10, 13, 14, 16, 17, 18, last, 4294967302].each ->(key)
      expected = -171
      expected = 77 if [7, 10, 13, 16].include?(key)
      expected = 121 if [6, 9, 14, last].include?(key)
      raise "switch [key]" if cinder_raw_call2(run, key, -171) != expected
raise "table at O2" if has_op(switch_code(17, 2), 0xD61F0160)

# The first two guards carry identical values back to the header.
# The third carries a different total even though the index matches.
loop_ir = <<~LLVM
  define i64 @guards(i64 %n, i64 %mode) {
  entry:
    br label %header
  header:
    %i = phi i64 [ 0, %entry ], [ %next, %a ], [ %next, %b ], [ %next, %c ], [ %next, %d ]
    %total = phi i64 [ 0, %entry ], [ %two, %a ], [ %two, %b ], [ %five, %c ], [ %seven, %d ]
    %more = icmp slt i64 %i, %n
    br i1 %more, label %a, label %done
  a:
    %next = add i64 %i, 1
    %two = add i64 %total, 2
    %first = icmp eq i64 %mode, 0
    br i1 %first, label %header, label %b
  b:
    %second = icmp eq i64 %mode, 1
    br i1 %second, label %header, label %c
  c:
    %five = add i64 %total, 5
    %third = icmp eq i64 %mode, 2
    br i1 %third, label %header, label %d
  d:
    %seven = add i64 %total, 7
    br label %header
  done:
    ret i64 %total
  }
LLVM
-> guard_code(ir, pad, expected)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  cc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
  # Model a header late in a large function without thousands of IR ops.
  while cc.a.buf.len < pad
    cc.a.nop()
  code = cc.compile().buf
  copies = cc.edge_labels.keys().select ->(key)
    key.starts_with?("latch:")
  raise "share only matching backedges" if copies.size() != expected
  code

[0, 8192].each ->(pad)
  [false, true].each ->(constant)
    ir = constant ? loop_ir.gsub("\[ %five, %c ]", "\[ 73, %c ]") : loop_ir
    code = guard_code(ir, pad, pad == 0 ? 0 : 2)
    if cinder_host_arch() == "arm64"
      run = cinder_jit_emit_buf(code)
      raise "loop JIT" if run == 0
      [0, 1, 2, 3].each ->(mode)
        step = [2, 2, 5, 7][mode]
        [0, 1, 17].each ->(n)
          expected = constant && mode == 2 && n > 0 ? 73 : n * step
          raise "backedge [mode] at [n]" if cinder_raw_call2(run, n, mode) != expected

# Only the first offset can be folded at its load. Keep a shared
# pointer and the address of a volatile load in the defining block.
fields = <<~LLVM
  define i64 @read(ptr %p) {
  entry:
    %a = getelementptr i8, ptr %p, i64 8
    %b = getelementptr i8, ptr %p, i64 16
    %c = getelementptr i8, ptr %p, i64 24
    br label %body
  body:
    %x = load i64, ptr %a
    %y = load i64, ptr %b
    %z = load volatile i64, ptr %c
    %again = load i64, ptr %b
    %s = add i64 %x, %y
    %t = add i64 %z, %again
    %sum = add i64 %s, %t
    ret i64 %sum
  }
LLVM
info = ll_scan_module_and_emit_globals(fields, MachO64Writer.new(), true)
src = cinder_heap_str_ptr(wvalue_bits(fields) ## i64)
func = ll_parse_function(fields, src, info, info.fn_spans[0], false)
ll_sink_field_addresses(func)
entry = func.blocks[0].insts
body = func.blocks[1].insts
raise "shared or volatile address" if entry.size() != 3 || entry[0].v1 != 16 || entry[1].v1 != 24
raise "field offset" if body[0].op != :gep || body[0].v1 != 8 || body[1].v0 != body[0].dst

# Force feature combinations explicitly, independent of the host.
ir = <<~LLVM
  declare i64 @w_method_call_pic_1_any(i64, i64, i64, ptr)
  define i64 @send(i64 %recv, i64 %name, i64 %arg, ptr %cache) {
  entry:
    %result = call i64 @w_method_call_pic_1_any(i64 %recv, i64 %name, i64 %arg, ptr %cache)
    %next = add i64 %result, 1
    ret i64 %next
  }
LLVM
["", "+rcpc", "+rcpc,+rcpc-immo", "-rcpc,+rcpc-immo"].each ->(features)
  cfg = CinderOptConfig.new(3)
  cfg.mcpu = "generic"
  cfg.mattr = features
  raise "target" if !cfg.bind_target("arm64", false)
  code = cinder_compile_ll_a64(ir, true, cfg, true).text
  rcpc = features.starts_with?("+rcpc")
  immediate = features == "+rcpc,+rcpc-immo"
  raise "primary key" if !has_op(code, rcpc ? 0xF8BFC06B : 0xC8DFFC6B)
  raise "secondary key" if !has_op(code, immediate ? 0xD941806B : (rcpc ? 0xF8BFC1CB : 0xC8DFFDCB))
  raise "secondary arity" if has_op(code, 0x9942006C) != immediate
  raise "secondary target" if has_op(code, 0xD9428070) != immediate
  raise "arity" if has_op(code, 0x9940806C) != immediate
  raise "function pointer" if has_op(code, 0xD9410070) != immediate
  raise "fallback payload" if has_op(code, 0xC8DFFDB0) == immediate

# All three shortcuts to the header must agree on both PHI inputs.
# A repeated tag check models the entry of an inlined release helper.
tagged = <<~LLVM
  define i64 @tagged(i64 %n, i64 %mode) {
  entry:
    br label %header
  header:
    %i = phi i64 [ 0, %entry ], [ %next, %a ], [ %next, %b ], [ %next, %c ], [ %next, %d ]
    %total = phi i64 [ 0, %entry ], [ %two, %a ], [ %two, %b ], [ %two, %c ], [ %seven, %d ]
    %more = icmp slt i64 %i, %n
    br i1 %more, label %a, label %done
  a:
    %next = add i64 %i, 1
    %two = add i64 %total, 2
    %first = icmp eq i64 %mode, -1407374883553280
    br i1 %first, label %header, label %b
  b:
    %tag = and i64 %mode, -281474976710656
    %big = icmp eq i64 %tag, -1407374883553280
    br i1 %big, label %c, label %header
  c:
    br i1 %big, label %d, label %header
  d:
    %seven = add i64 %total, 7
    br label %header
  done:
    ret i64 %total
  }
LLVM
[false, true].each ->(different)
  ir = different ? tagged.gsub("\[ %two, %b ]", "\[ %total, %b ]") : tagged
  code = guard_code(ir, 8192, different ? 2 : 1)
  found = false
  i = 8192
  while i < code.len
    found = true if (code.read_u32_le(i) & 0xFFE00C10) == 0xBA400800
    i += 4
  raise "conditional tag compare [different]" if found == different
  if cinder_host_arch() == "arm64"
    fp = cinder_jit_emit_buf(code)
    raise "tag JIT" if fp == 0
    [-1407374883553280, -1407374883553279, -1, 0, 77].each ->(mode)
      step = mode == -1407374883553280 ? 2 : (mode == -1407374883553279 ? 7 : (different ? 0 : 2))
      raise "tag guard [mode]" if cinder_raw_call2(fp, 11, mode) != 11 * step

# The runtime fallback still needs the selector and the original argument
# after staging the one-argument hit ABI. A dynamic site can also be null.
fixed_site = <<~LLVM
  @.ic = internal thread_local global [6 x [24 x i8]] zeroinitializer, align 8
  declare i64 @w_method_call_pic_1_any(i64, i64, i64, ptr)
  define i64 @send_loop(i64 %recv, i64 %limit, ptr %other) {
  entry:
    br label %body
  body:
    %i = phi i64 [ 0, %entry ], [ %next, %body ]
    %slot = getelementptr [24 x i8], ptr @.ic, i64 4
    %value = call i64 @w_method_call_pic_1_any(i64 %recv, i64 123, i64 %i, ptr %slot)
    %next = add i64 %i, 1
    %more = icmp slt i64 %next, %limit
    br i1 %more, label %body, label %exit
  exit:
    ret i64 %value
  }
LLVM
cfg = CinderOptConfig.new(3)
cfg.mcpu = "generic"
raise "fixed cache target" if !cfg.bind_target("arm64", false)
code = cinder_compile_ll_a64(fixed_site, true, cfg, true).text
raise "fixed cache key" if !has_op(code, 0xC8DFFF8B)  # ldar x11, [x28]
raise "restore cache address on miss" if !has_op(code, 0xAA1C03E3)
raise "restore argument on miss" if !has_op(code, 0xAA0103E2)
nullable = fixed_site.gsub("ptr %slot)", "ptr %other)")
code = cinder_compile_ll_a64(nullable, true, cfg, true).text
raise "arbitrary cache address" if !has_op(code, 0xC8DFFC6B) || has_op(code, 0xC8DFFF8B)
# An import with a variadic tail uses a different argument layout on Darwin.
variadic = fixed_site.gsub("i64, i64, i64, ptr)", "i64, i64, ...)")
code = cinder_compile_ll_a64(variadic, true, cfg, true).text
raise "variadic arguments must use the declared ABI" if has_op(code, 0xC8DFFF8B) || has_op(code, 0xAA0103E2)

# Constant division becomes UMULH after ordinary invariant motion.
# Its reciprocal should remain in a saved register across iterations.
quotient_loop = <<~LLVM
  define i64 @quotients(i64 %seed, i64 %limit) {
  entry:
    br label %loop
  loop:
    %i = phi i64 [ 0, %entry ], [ %next, %loop ]
    %v = phi i64 [ %seed, %entry ], [ %sum, %loop ]
    %q = udiv i64 %v, 100000000
    %sum = add i64 %q, %i
    %next = add i64 %i, 1
    %more = icmp ult i64 %next, %limit
    br i1 %more, label %loop, label %exit
  exit:
    ret i64 %sum
  }
LLVM
code = cinder_compile_ll_a64(quotient_loop, true, cfg, true).text
i = 0
promoted = false
while i < code.len
  word = code.read_u32_le(i)
  if (word & 0xFFE0FC00) == 0x9BC07C00
    reg = (word >> 16) & 31
    promoted = reg >= 19 && reg <= 28
  i += 4
raise "loop reciprocal rematerialized" if !promoted
<< "ARM64 switch and dispatch OK"

# The final load in a guarded read joins a fallback call. Unlike a
# streaming loop its single-use header addresses need not be hoisted.
guarded = <<~LLVM
  declare i64 @lookup(ptr)
  define i64 @element(ptr %arr, i1 %cond) {
  entry:
    %base = getelementptr i8, ptr %arr, i64 16
    %start = getelementptr i8, ptr %arr, i64 4
    %size = getelementptr i8, ptr %arr, i64 8
    br i1 %cond, label %fast, label %fallback
  fast:
    %data = load ptr, ptr %base
    %offset = load i32, ptr %start
    %addr = getelementptr i64, ptr %data, i32 %offset
    %value = load i64, ptr %addr
    br label %join
  fallback:
    %slow = call i64 @lookup(ptr %arr)
    br label %join
  join:
    %v = phi i64 [ %value, %fast ], [ %slow, %fallback ]
    ret i64 %v
  }
LLVM
[true, false].each ->(fallback)
  ir = fallback ? guarded : guarded.gsub("call i64 @lookup(ptr %arr)", "add i64 1, 2")
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  fast = func.blocks[1].insts
  fast[0].pred = :array_header
  fast[1].pred = :array_header
  fast[3].pred = :array_data
  ll_sink_field_addresses(func)
  fast = func.blocks[1].insts
  raise "wrong header placement" if (fast[0].op == :gep) != fallback
  if fallback
    raise "bad folded offset" if fast[0].v1 != 16 || fast[2].v1 != 4
