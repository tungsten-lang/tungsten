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

# Pointer tags clear the alignment bit as well as the high halfword.
# Check both operand orders and a source that shares the return register.
-> check_pointer_tag(mask, bits, reverse, fused)
  operand = reverse ? "[bits], %payload" : "%payload, [bits]"
  ir = <<~LLVM
    define i64 @tag(i64 %n) {
    entry:
      %payload = and i64 %n, MASK
      %boxed = or i64 OPERANDS
      ret i64 %boxed
    }
  LLVM
  ir = ir.gsub("MASK", mask.to_s()).gsub("OPERANDS", operand)
  obj = cinder_compile_ll_a64(ir, true, CinderOptConfig.new(3))
  if fused
    i = 0
    while i + 8 <= obj.text.len
      # AND immediate followed by MOVK into the top halfword of x0.
      if (obj.text.read_u32_le(i) & 0xFF80001F) == 0x92000000 && (obj.text.read_u32_le(i + 4) & 0xFFE0001F) == 0xF2E00000
        break
      i += 4
    if i + 8 > obj.text.len
      raise "missing masked pointer tag"
  if cinder_host_arch() == "arm64"
    fp = cinder_jit_emit_buf(obj.text)
    if fp == 0
      raise "could not load pointer tag function"
    vals = i64[4]
    vals[0] = 0
    vals[1] = -1
    vals[2] = 1
    vals[3] = 0xABCD_1234_5678_9ABD ## i64
    i = 0
    while i < 4
      v = vals[i]
      expected = (v & mask) | bits
      if cinder_raw_call1(fp, v) != expected
        raise "wrong pointer tag"
      i += 1

# A join may pass the two fields separately only when neither field
# overlaps the other and the packed word has no other uses.
-> check_field_join(ir, split)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_split_field_phis(func)
  join = func.blocks[3]
  if join.phis.size() != (split ? 2 : 1)
    raise "wrong decision for packed PHI"
  if split
    if join.phis[1].extra[0][2] != 65531 || join.phis[1].extra[1][2] != 3
      raise "wrong unsigned high field"
    if func.blocks[1].insts[0].v1 != 255 || func.blocks[2].insts[0].v1 != 15
      raise "lost the narrower of the two masks"
  elsif func.blocks[1].insts.size() != 3
    raise "partly rewrote a rejected join"

-> check_field_selection()
  ir = <<~LLVM
    define i64 @fields(i64 %choose, i64 %x) {
    entry:
      %cond = icmp eq i64 %choose, 0
      br i1 %cond, label %first, label %second
    first:
      %a = and i64 %x, 65535
      %left = or i64 %a, -1407374883553280
      br label %join
    second:
      %b = and i64 %x, 15
      %right = or i64 844424930131968, %b
      br label %join
    join:
      %word = phi i64 [ %left, %first ], [ %right, %second ]
      %lo = and i64 %word, 255
      %hi = lshr i64 %word, 48
      %sum = add i64 %lo, %hi
      ret i64 %sum
    }
  LLVM
  check_field_join(ir, true)
  check_field_join(ir.gsub("844424930131968", "844424930131969"), false)
  check_field_join(ir.gsub("%x, 15", "%x, 281474976710671"), false)
  check_field_join(ir.gsub("ret i64 %sum", "ret i64 %word"), false)
  x64 = cinder_compile_ll_x64(ir, CinderOptConfig.new(3))
  if x64.build_bytes().len == 0
    raise "empty x86-64 field selection"
  if cinder_host_arch() == "arm64"
    obj = cinder_compile_ll_a64(ir, true, CinderOptConfig.new(3))
    fp = cinder_jit_emit_buf(obj.text)
    if fp == 0 || cinder_raw_call2(fp, 0, -1) != 65786 || cinder_raw_call2(fp, 1, -1) != 18
      raise "wrong extracted fields"

  test = ir.gsub("%sum = add i64 %lo, %hi", "%hit = icmp eq i64 %hi, 65531\n  %sum = select i1 %hit, i64 %lo, i64 42")
  info = ll_scan_module_and_emit_globals(test, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(test) ## i64)
  func = ll_parse_function(test, src, info, info.fn_spans[0], false)
  ll_split_field_phis(func)
  flag = func.blocks[3].phis[1]
  if flag.ty != LLTY_I1 || flag.dst != func.val_map["hit"] || flag.extra[0][2] != 1 || flag.extra[1][2] != 0
    raise "expected a constant comparison on each incoming edge"
  check_field_join(test.gsub("i64 42", "i64 %hi"), true)
  if cinder_host_arch() == "arm64"
    obj = cinder_compile_ll_a64(test, true, CinderOptConfig.new(3))
    fp = cinder_jit_emit_buf(obj.text)
    if fp == 0 || cinder_raw_call2(fp, 0, -1) != 255 || cinder_raw_call2(fp, 1, -1) != 42
      raise "wrong field comparison"

# Both parameters are used once in the loop, but only the bound is
# needed on every path to the back edge.
-> check_loop_weights()
  ir = <<~LLVM
    define i64 @count(i64 %bound, i64 %fallback) {
    entry:
      br label %loop
    loop:
      %i = phi i64 [ 0, %entry ], [ %next, %latch ]
      %odd = trunc i64 %i to i1
      br i1 %odd, label %arm, label %latch
    arm:
      %x = add i64 %i, %fallback
      br label %a
    a:
      br label %b
    b:
      br label %c
    c:
      br label %d
    d:
      br label %e
    e:
      br label %f
    f:
      br label %latch
    latch:
      %n = phi i64 [ %i, %loop ], [ %x, %f ]
      %next = add i64 %n, 1
      %more = icmp ult i64 %next, %bound
      br i1 %more, label %loop, label %done
    done:
      ret i64 %next
    }
  LLVM
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  if func.slot_uses[func.val_slot[func.val_map["bound"]]] <= func.slot_uses[func.val_slot[func.val_map["fallback"]]]
    raise "latch use should outrank conditional use"

# The two loads survive several branches, but only the fallback
# consumes them in a call. A use after that call changes the answer.
-> check_loop_loads(ir, expected, returns_twice = false, reuse = false)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  func.has_returns_twice = returns_twice
  ll_assign_stack_slots(func, true)
  slots = func.val_slot
  ids = func.val_map
  ["a", "b"].each ->(name)
    fast = func.fast_slots[slots[ids[name]]] != nil
    if fast != expected.include?(name)
      raise "wrong cross-block allocation for " + name
  if ids["word"] != nil
    word = slots[ids["word"]]
    if (func.fast_slots[word] != nil) != reuse
      raise "wrong scratch allocation for checked call argument"
    if reuse && ![slots[ids["a"]], slots[ids["b"]]].include?(word)
      raise "checked load reserved a third register"
  if ids["keep"] != nil && func.fast_slots[slots[ids["keep"]]] != nil
    raise "a branch-local value reused a scratch register across a call"
  if expected.size() == 2
    live = [slots[ids["a"]], slots[ids["b"]]]
    if live[0] == live[1] || live.include?(slots[ids["test"]])
      raise "overlapping loop values share a register"
    if !live.include?(slots[ids["more"]])
      raise "dead loop loads still occupy local registers"
    if func.slot_uses[slots[ids["base"]]] <= func.slot_uses[slots[ids["bound"]]]
      raise "indexed base did not get priority"

-> check_loop_calls()
  ir = <<~LLVM
    declare i64 @consume(i64, i64)
    define i64 @walk(ptr %base, i64 %bound, ptr %fp) {
    entry:
      br label %loop
    loop:
      %i = phi i64 [ 0, %entry ], [ %next, %latch ]
      %ptr = getelementptr i64, ptr %base, i64 %i
      %a = load i64, ptr %ptr
      %b = load i64, ptr %base
      br label %check
    check:
      %test = icmp eq i64 %a, %b
      br i1 %test, label %slow, label %one
    one:
      br label %two
    two:
      br label %three
    three:
      br label %four
    four:
      br label %five
    five:
      br label %latch
    slow:
      %r = call i64 @consume(i64 %a, i64 %b)
      br label %latch
    latch:
      %step = phi i64 [ 1, %five ], [ %r, %slow ]
      %next = add i64 %i, %step
      %more = icmp ult i64 %next, %bound
      br i1 %more, label %loop, label %done
    done:
      ret i64 %next
    }
  LLVM
  check_loop_loads(ir, ["a", "b"])
  check_loop_loads(ir.gsub("call i64 @consume", "call i64 %fp"), [])
  check_loop_loads(ir.gsub("br label %check", "%v = call i64 @consume(i64 %a, i64 %b)\n  br label %check"), [])
  check_loop_loads(ir.gsub("i64 %b)\n", "i64 %b)\n  %v = add i64 %a, %r\n"), ["b"])
  check_loop_loads(ir.gsub("1, %five", "%b, %five"), ["a"])
  check_loop_loads(ir, [], true)
  # The boxed operands are dead on this arm. A free scratch slot
  # still cannot hold an unrelated value across the intervening call.
  arm = ir.gsub("br label %two", "%keep = add i64 %i, 3\n  br label %two")
  arm = arm.gsub("br label %three", "%v = call i64 @consume(i64 %i, i64 0)\n  br label %three")
  check_loop_loads(arm.gsub("1, %five", "%keep, %five"), ["a", "b"])

  # The checked word feeds the first call on just one successor.
  branch = <<~LLVM
    %word = load i64, ptr %base
    %ok = icmp ne i64 %word, 0
    br i1 %ok, label %take, label %two
  take:
    %v = call i64 @consume(i64 %word, i64 %i)
    br label %two
  LLVM
  checked = ir.gsub("br label %two", branch)
  check_loop_loads(checked, ["a", "b"], false, true)
  check_loop_loads(checked, [], true)
  check_loop_loads(checked.gsub("@consume(i64 %word", "%fp(i64 %word"), ["a", "b"])
  check_loop_loads(checked.gsub("take:\n", "take:\n  %c = call i64 @consume(i64 %i, i64 %i)\n"), ["a", "b"])
  check_loop_loads(checked.gsub("br label %two", "%u = add i64 %v, %word\n  br label %two"), ["a", "b"])
  # Keep both earlier loads live through the checked load.
  busy = checked.gsub("%word = load", "%z = add i64 %a, %b\n  %word = load")
  check_loop_loads(busy, ["a", "b"])

# Both edge inputs must survive until the parallel copies. A call
# between their definitions disqualifies only the earlier result.
-> check_parallel_inputs(ir, reserve, crosses_call)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  # Model a reserved address with one fixed input. This keeps the JIT
  # fixture independent of the host TLS resolver.
  fixed = reserve ? [func.val_map["which"]] : nil
  ll_assign_stack_slots(func, true, fixed)
  a = func.val_slot[func.val_map["a"]]
  b = func.val_slot[func.val_map["b"]]
  if a == b || func.fast_slots[b] == nil || (func.fast_slots[a] != nil) != (reserve && !crosses_call)
    raise "wrong allocation for simultaneous PHI inputs"
  if reserve && !crosses_call && cinder_host_arch() == "arm64"
    cc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
    fp = cinder_jit_emit_buf(cc.compile().buf)
    if fp == 0 || cinder_raw_call2(fp, 6, 0) != 56 || cinder_raw_call2(fp, 6, 1) != 20
      raise "lost a parallel PHI input"

-> check_parallel_copies()
  ir = <<~LLVM
    declare void @barrier()
    define i64 @pick(i64 %n, i64 %which) {
    entry:
      %zero = icmp eq i64 %which, 0
      br i1 %zero, label %arm, label %join
    arm:
      %a = add i64 %n, 1
      %b = add i64 %n, 2
      br label %join
    join:
      %x = phi i64 [ %a, %arm ], [ 4, %entry ]
      %y = phi i64 [ %b, %arm ], [ 5, %entry ]
      %r = mul i64 %x, %y
      ret i64 %r
    }
  LLVM
  check_parallel_inputs(ir, false, false)
  check_parallel_inputs(ir, true, false)
  check_parallel_inputs(ir.gsub("%b = add", "call void @barrier()\n  %b = add"), true, true)

check_parallel_copies()
check_loop_calls()
check_loop_weights()
check_field_selection()
check_masked_tag()
check_pointer_tag(0xFFFF_FFFF_FFFE, -1407374883553280, false, true)
check_pointer_tag(0x7FFF_FFFF_FFF0, -1407374883553280, true, true)
# Reject masks that reach into the tag, masks with holes and ORs
# that also set payload bits.
check_pointer_tag(0x1_FFFF_FFFF_FFFE, 0x4000_0000_0000_0000, false, false)
check_pointer_tag(0xFFFF_FFFF_FFFA, -1407374883553280, false, false)
check_pointer_tag(0xFFFF_FFFF_FFFE, -1407374883553279, true, false)
check_bit_count_registers()
<< "Cinder bit count register checks passed"
