# spec: compiled -- inspect the AArch64 allocator and actual instruction words
use ../lib/cinder

-> call_layout(ir)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  fc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
  fc.compute_layout()
  fc

-> home(fc, name)
  func = fc.fn_ir
  fc.slot_reg_g[func.val_slot[func.val_map[name]]]

# The ninth parameter occupies the first stack argument slot even
# when it is unused. Only the tenth needs a load, at FP + 24.
-> check_dead_inputs
  source = <<~LLVM
    define i64 @last(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h, i64 %i, i64 %j) {
    entry:
      ret i64 %j
    }
  LLVM
  cc = call_layout(source)
  cc.emit_prologue()
  code = cc.a.buf
  loads = []
  offset = 0
  while offset < code.len
    word = code.read_u32_le(offset)
    if (word & 0xFFC003E0) == (0xF9400000 | (R_FP << 5))
      loads.push(((word >> 10) & 4095) * 8)
    if (word & 0xFFE0FFE0) == 0xAA0003E0 && ((word >> 16) & 31) < 8
      raise "copied dead input register"
    offset += 4
  raise "unused stack input or wrong offset" if loads != [24]

check_dead_inputs()

# The first argument is needed after the call, the other two die in it.
# Only x4..x7 are available even on the path with no calls.
diamond = <<~LLVM
  declare i64 @mix(i64, i64, i64, i64)
  define i64 @armed(i64 %a, i64 %b, i64 %c) {
  entry:
    %flag = icmp ult i64 %b, %c
    br i1 %flag, label %invoke, label %skip
  invoke:
    %value = call i64 @mix(i64 %c, i64 %a, i64 %b, i64 %c)
    br label %join
  skip:
    %direct = sub i64 %b, %c
    br label %join
  join:
    %picked = phi i64 [ %value, %invoke ], [ %direct, %skip ]
    %result = xor i64 %picked, %a
    ret i64 %result
  }
LLVM
fc = call_layout(diamond)
raise "clobbered parameter" if home(fc, "a") == nil || home(fc, "a") < R_X19
["b", "c"].each ->(name)
  r = home(fc, name)
  raise "argument overlap or unnecessary save" if r == nil || r < R_X4 || r > R_X7

# The only further read of %seed is on the next lap. A single backwards
# sweep would miss it. The PHI reads the new value *after* the clobber.
loop_ir = <<~LLVM
  declare i64 @advance(i64)
  define i64 @repeat(i64 %seed) {
  entry:
    br label %head
  head:
    %step = phi i64 [ 0, %entry ], [ %next, %latch ]
    %arg = xor i64 %step, %seed
    %done = icmp uge i64 %step, 20
    br i1 %done, label %exit, label %body
  body:
    %next = call i64 @advance(i64 %arg)
    br label %latch
  latch:
    br label %head
  exit:
    ret i64 %step
  }
LLVM
fc = call_layout(loop_ir)
raise "backedge clobber" if home(fc, "seed") == nil || home(fc, "seed") < R_X19
raise "loop-local color" if home(fc, "step") != R_X7
raise "indexed loop scratch overlap" if fc.loop_arg_limit != R_X6
# The old value on a PHI edge out of the call changes the answer.
live = call_layout(loop_ir.gsub("%next, %latch", "%step, %latch"))
raise "PHI edge clobber" if home(live, "step") == R_X7

# Reproduce pressure from a large caller with just one idle saved
# register. A pre-test limit may provide a second register, but only
# if the loop body never needs it. Check the actual stack transfers.
-> check_limit_loan(reuse, idle = true)
  source = <<~LLVM
    declare i64 @advance(i64)
    define i64 @count(i64 %limit, i64 %after) {
    entry:
      br label %head
    head:
      %i = phi i64 [ 0, %entry ], [ %next, %body ]
      %state = phi i64 [ 1, %entry ], [ %step, %body ]
      %again = icmp ult i64 %i, %limit
      br i1 %again, label %body, label %exit
    body:
      %arg = add i64 %state, %i
      %step = call i64 @advance(i64 %arg)
      %next = add i64 %i, 1
      br label %head
    exit:
      %result = xor i64 %state, %after
      ret i64 %result
    }
  LLVM
  source = source.gsub("%state, %i", "%state, %limit") if reuse
  cc = call_layout(source)
  ir = cc.fn_ir
  limit = ir.val_slot[ir.val_map["limit"]]
  cc.slot_reg_g = {}
  cc.slot_reg_g[ir.val_slot[ir.val_map["after"]]] = R_X19 if idle
  cc.slot_reg_g[limit] = R_X20
  cc.used_cs_g = idle ? [R_X19, R_X20] : [R_X20]
  ir.blocks.each ->(part)
    cc.blk_labels.push(cc.a.new_label())
  head = ir.blocks[ir.blk_map["head"]]
  cc.a.bind(cc.blk_labels[0])
  cc.a.bind(cc.blk_labels[head.id])
  plan = LLA64CallLoop.new(cc, head)
  if !idle
    raise "limit alone activated promotion" if plan.match?()
    return
  raise "no promotion under pressure" unless plan.match?()
  plan.emit()
  raise "lost limit home" if home(cc, "limit") != R_X20
  code = cc.a.buf
  transfers = []
  i = 0
  while i < code.len
    word = code.read_u32_le(i)
    if ((word >> 10) & 4095) * 8 == cc.spill_offset(limit)
      transfers.push(word & 31) if (word & 0xFF8003E0) == 0xF90003E0
    i += 4
  expected = reuse ? [] : [R_X20, R_X10, R_X20]
  raise "incorrect limit spill, compare or restore" if transfers != expected

check_limit_loan(false)
check_limit_loan(true)
check_limit_loan(false, false)

# Never forward a register across a label, an intervening instruction,
# a different slot or a required zero extension.
-> check_copies
  func = LLFunc.new("copies", false, false, LLTY_I64, [])
  func.val_slot = [0, 8, 16]
  cc = LLA64FuncCompiler.new(func, LLModuleInfo.new(), true, CinderOptConfig.new(3))
  cc.slot_reg_g[8] = R_X19
  [0, 1].each ->(id)
    cc.commit_dst64(id, R_X9)
    pc = cc.a.byte_len()
    cc.load_op64(R_X9, LLOP_VAL, id, LLTY_I64)
    raise "redundant read" if cc.a.byte_len() != pc
    cc.a.bind(cc.a.new_label())
    cc.load_op64(R_X9, LLOP_VAL, id, LLTY_I64)
    raise "jump into forwarded copy" if cc.a.byte_len() != pc + 4
    cc.store_val64(id, R_X9)
    cc.a.movz_x(R_X9, 42)
    pc = cc.a.byte_len()
    cc.load_op64(R_X9, LLOP_VAL, id, LLTY_I64)
    raise "stale source" if cc.a.byte_len() != pc + 4
    cc.store_val64(id, R_X9)
    pc = cc.a.byte_len()
    cc.load_op64(R_X9, LLOP_VAL, id, LLTY_I32)
    raise "lost zero extension" if cc.a.byte_len() != pc + 4
  cc.store_val64(0, R_X9)
  pc = cc.a.byte_len()
  cc.load_op64(R_X9, LLOP_VAL, 2)
  raise "wrong spill" if cc.a.byte_len() != pc + 4

check_copies()
<< "Cinder ARM64 call and copy checks passed"

# A fixed byte fill can stay in a leaf. Check both the vector width
# and the fallback for non-vector targets, tails and volatile stores.
-> check_byte_fill(n, simd, vol, stores)
  ir = <<~LLVM
    declare void @llvm.memset.p0.i64(ptr, i8, i64, i1 immarg)
    define void @paint(ptr %dst, i8 %byte) {
    entry:
      call void @llvm.memset.p0.i64(ptr %dst, i8 %byte, i64 COUNT, i1 VOLATILE)
      ret void
    }
  LLVM
  ir = ir.gsub("COUNT", n.to_s()).gsub("VOLATILE", vol)
  cfg = CinderOptConfig.new(3)
  cfg.disable_pass("simd") if !simd
  cfg.mcpu = "apple-m3"
  raise "ARM64 configuration" if !cfg.bind_target("arm64", false)
  code = cinder_compile_ll_a64(ir, true, cfg, true).text
  bytes = 0
  calls = 0
  i = 0
  while i < code.len
    word = code.read_u32_le(i)
    bytes += 32 if (word & 0xFFC07C1F) == 0xAD004010
    bytes += 16 if (word & 0xFFC0001F) == 0x3D800010
    calls += 1 if (word & 0xFC000000) == 0x94000000
    i += 4
  raise "fill [n] vector bytes [bytes] calls [calls]" if bytes != stores || (calls > 0) != (stores == 0)

[16, 32, 48, 64].each ->(n)
  check_byte_fill(n, true, "false", n)
check_byte_fill(32, false, "false", 0)
check_byte_fill(32, true, "true", 0)
check_byte_fill(33, true, "false", 0)
check_byte_fill(80, true, "false", 0)
<< "Cinder ARM64 byte fill checks passed"

# The output of source arrives in x0. The other arm loads into x0.
# Both must survive the join, including the path that skips source.
-> compile_join(ir)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  f = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(f, true)
  cc = LLA64FuncCompiler.new(f, info, true, CinderOptConfig.new(3))
  cc.compile()
  cc

join_ir = <<~LLVM
  declare i64 @source(i64)
  declare i64 @sink(i64, i64)
  define i64 @either(i64 %x, ptr %p) {
  entry:
    %choose = icmp eq i64 %x, 1
    br i1 %choose, label %left, label %right
  left:
    %a = call i64 @source(i64 %x)
    br label %consume
  right:
    %b = load i64, ptr %p
    br label %consume
  consume:
    %choice = phi i64 [ %a, %left ], [ %b, %right ]
    %out = call i64 @sink(i64 %choice, i64 13)
    %answer = add i64 %out, 5
    ret i64 %answer
  }
LLVM
cc = compile_join(join_ir)
raise "missing first argument join" if cc.call_inputs.size() != 1
a = cc.a
raise "missing calls" if a.rel_off.size() != 2
i = 0
while i < a.rel_off.size()
  off = a.rel_off[i]
  raise "expected BL" if a.buf.read_u32_le(off) != 0x94000000
  a.buf.patch_u32_le(off, 0x94000000 | ((a.buf.len - off) >> 2))
  if a.rel_sym[i] == "_source"
    raise "unnecessary result copy" if (a.buf.read_u32_le(off + 4) & 0xFFFFFFE0) == 0xAA0003E0
    a.add_i(R_X0, R_X0, 7)
  else
    a.add_r(R_X0, R_X0, R_X1)
  a.ret()
  i += 1
if cinder_host_arch() == "arm64"
  buf = ByteBuf.new()
  buf.put_u64_le(55)
  fn_ptr = cinder_jit_emit_buf(a.buf)
  raise "JIT" if fn_ptr == 0
  raise "called arm" if cinder_raw_call2(fn_ptr, 1, buf.raw_ptr()) != 26
  raise "loaded arm" if cinder_raw_call2(fn_ptr, 0, buf.raw_ptr()) != 73
shared = join_ir.gsub("i64 %choice, i64 13", "i64 %choice, i64 %choice")
raise "multiple readers of PHI" if !compile_join(shared).call_inputs.empty?()
second = join_ir.gsub("i64 %choice, i64 13", "i64 13, i64 %choice")
raise "wrong argument position" if !compile_join(second).call_inputs.empty?()
<< "Cinder ABI join checks passed"

# High arguments are installed first. A last argument can live in x2
# until copied to x3. A later read as argument zero forbids that choice.
late = <<~LLVM
  declare i64 @combine(i64, i64, i64, i64)
  define i64 @ordering(i64 %x, i64 %y) {
  entry:
    %pair = xor i64 %x, %y
    %flag = icmp uge i64 %pair, 20
    br i1 %flag, label %large, label %small
  large:
    %z = call i64 @combine(i64 0, i64 1, i64 2, i64 %pair)
    %sum = add i64 %z, 2
    ret i64 %sum
  small:
    ret i64 %pair
  }
LLVM
raise "late operand did not reuse x2" if home(call_layout(late), "pair") != R_X2
again = late.gsub("i64 0, i64 1", "i64 %pair, i64 1")
r = home(call_layout(again), "pair")
raise "early operand clobbered" if r != nil && r < R_X4
<< "Cinder argument ordering checks passed"

# Run the dynamic batch guard on a private two-limb value. Replace the
# slow call with a branch to a failure result and check the data on both
# edges. No rejected operation may partially mutate the low word.
-> check_increment_guard
  a = CinderA64.new()
  a.movk_x(R_X0, 0xFFFB, 3)
  a.movz_x(R_X2, 0xFFFA, 3)
  lla64_loop_increment(a, "_slow", 0)
  a.movz_x(R_X0, 1)
  a.ret()
  off = a.rel_off[0]
  a.buf.patch_u32_le(off, 0x14000000 | ((a.buf.len - off) >> 2))
  a.movz_x(R_X0, 0)
  a.ret()
  raise "increment branches" if !a.patch_fixups()
  return if cinder_host_arch() != "arm64"
  fp = cinder_jit_emit_buf(a.buf)
  raise "increment JIT" if fp == 0
  buf = ByteBuf.new()
  buf.put_u64_le(1)
  buf.put_u64_le(2)
  buf.put_u64_le(9)
  buf.put_u64_le(17)
  buf.patch_u32_le(4, 2)
  ptr = buf.raw_ptr()
  zero = ll_wrap_i64(0xFFFA000000000000)
  raise "batch miss" if cinder_raw_call2(fp, ptr, zero + 500000) != 1
  raise "incorrect batch" if buf.read_u64_le(16) != 500009
  [zero, zero + (1 << 47), zero - 1, 1].each ->(bad)
    raise "invalid batch" if cinder_raw_call2(fp, ptr, bad) != 0
  buf.patch_u32_le(0, 257)
  raise "shared update" if cinder_raw_call2(fp, ptr, zero + 1) != 0
  buf.patch_u32_le(0, 1)
  raise "sign alias" if cinder_raw_call2(fp, ptr + 1, zero + 1) != 0
  raise "rejected batch changed data" if buf.read_u64_le(16) != 500009
  buf.patch_u64_le(16, -1)
  raise "carry" if cinder_raw_call2(fp, ptr, zero + 1) != 0
  raise "partial store" if buf.read_u64_le(16) != 0xFFFFFFFFFFFFFFFF || buf.read_u64_le(24) != 17

check_increment_guard()
<< "Cinder dynamic increment checks passed"

# The cold call needs a frame, but logical colors are not spills.
# An escaping alloca must keep its original address below saved registers.
compact = <<~LLVM
  declare i64 @finish(ptr, i64)
  define i64 @count(i64 %n) {
  entry:
    %obj = alloca i64, align 8
    store i64 %n, ptr %obj
    br label %head
  head:
    %i = phi i64 [ 0, %entry ], [ %next, %body ]
    %again = icmp ult i64 %i, %n
    br i1 %again, label %body, label %exit
  body:
    %next = add i64 %i, 1
    br label %head
  exit:
    %r = call i64 @finish(ptr %obj, i64 %i)
    ret i64 %r
  }
LLVM
layout = call_layout(compact)
raise "compacted over alloca" if layout.save_off < 16
raise "logical colors reserved as spills" if layout.save_off >= layout.fn_ir.phi_stage_off
<< "Compact scalar frame passed"

# Load a function pointer on the uncommon exit. It dies at the call
# and must survive staging all eight integer arguments.
indirect = <<~LLVM
  define i64 @run(ptr %table, i64 %x) {
  entry:
    %hot = icmp eq i64 %x, 0
    br i1 %hot, label %done, label %cold
  cold:
    %fn = load ptr, ptr %table
    %v = call i64 %fn(i64 %x, i64 2, i64 3, i64 4, i64 5, i64 6, i64 7, i64 8)
    ret i64 %v
  done:
    ret i64 42
  }
LLVM
ic = call_layout(indirect)
target = home(ic, "fn")
raise "spilled scalar call target" if target == nil || target < R_X8
if cinder_host_arch() == "arm64"
  callee = CinderA64.new()
  callee.add_r(R_X0, R_X0, R_X7)
  callee.ret()
  entry = cinder_jit_emit_buf(callee.buf)
  # Use the address of an eight-byte buffer for the pointer table.
  table = ByteBuf.new()
  table.put_u64_le(entry)
  code = cinder_compile_ll_a64(indirect, true, CinderOptConfig.new(3)).text
  fp = cinder_jit_emit_buf(code)
  raise "cold call JIT" if entry == 0 || fp == 0
  raise "unexpected cold call" if cinder_raw_call2(fp, 0, 0) != 42
  raise "lost call target" if cinder_raw_call2(fp, table.raw_ptr(), 11) != 19
<< "Cold indirect target passed"

# The lack of an available volatile register does not force stack
# locations for values already assigned preserved registers.
indirect_stack = compact.gsub("declare i64 @finish(ptr, i64)\n", "").gsub("i64 %n)", "i64 %n, ptr %fn)").gsub("@finish(ptr %obj", "%fn(ptr %obj")
layout = call_layout(indirect_stack)
raise "uncompacted indirect frame" if layout.save_off < 16 || layout.save_off >= layout.fn_ir.phi_stage_off
<< "Compact indirect frame passed"
