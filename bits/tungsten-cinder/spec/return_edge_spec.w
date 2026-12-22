# spec: compiled -- inspect and run ARM64 return edges
use ../lib/cinder

# A non-fallthrough predecessor can return its own input directly.
# A different return operand or another instruction must keep the edge.
-> check_return_edge
  func = LLFunc.new("join", false, false, LLTY_I64, [])
  cc = LLA64FuncCompiler.new(func, nil, true, CinderOptConfig.new(3))
  cc.omit_frame = true
  join = LLBlock.new(1, "join")
  ph = LLInst.new(:phi, 2, LLTY_I64)
  ph.extra = [[0, LLOP_IMM, 7], [3, LLOP_IMM, 13]]
  join.phis.push(ph)
  ret = LLInst.new(:ret, -1, LLTY_I64)
  ret.k0 = LLOP_VAL
  ret.v0 = ph.dst
  join.insts.push(ret)
  if cc.try_phi_return?(4, join)
    raise "accepted a missing PHI input"
  ret.v0 = 0
  if cc.try_phi_return?(3, join)
    raise "accepted a different return value"
  ret.v0 = ph.dst
  join.insts = [LLInst.new(:store), ret]
  if cc.try_phi_return?(3, join) || cc.a.buf.len != 0
    raise "skipped work before the return"
  join.insts = [ret]
  if !cc.try_phi_return?(3, join)
    raise "missed scalar return"
  expected = CinderA64.new()
  expected.mov_imm64(R_X0, 13)
  expected.ret()
  code = cc.a.buf
  if code.len != 8 || code.read_u32_le(0) != expected.buf.read_u32_le(0) || code.read_u32_le(4) != expected.buf.read_u32_le(4)
    raise "wrong PHI input or extra copy"

  # Conditional branches use out-of-line copy thunks. These should
  # forward the same input to x0 without a branch back to the join.
  func.blocks = [LLBlock.new(0, "entry"), join]
  edge = LLA64FuncCompiler.new(func, nil, true, CinderOptConfig.new(3))
  edge.omit_frame = true
  edge.branch_target_label(3, 1)
  edge.emit_phi_edge_thunks()
  code = edge.a.buf
  if code.len != 8 || code.read_u32_le(0) != expected.buf.read_u32_le(0) || code.read_u32_le(4) != expected.buf.read_u32_le(4)
    raise "extra jump on a conditional return edge"

  zero = LLA64FuncCompiler.new(func, nil, true, CinderOptConfig.new(3))
  zero.omit_frame = false
  ph.extra = [[0, LLOP_IMM, 0], [3, LLOP_IMM, 0]]
  left = zero.branch_target_label(0, 1)
  right = zero.branch_target_label(3, 1)
  zero.emit_phi_edge_thunks()
  if zero.a.labels[left] != 0 || zero.a.labels[right] != 0 || zero.a.buf.len != 4
    raise "zero returns should share a single move before the epilogue"

  # The next join must forward this input, even if another predecessor
  # returns a different constant.
  hop = LLInst.new(:br)
  hop.v0 = 2
  join.insts = [hop]
  last = LLBlock.new(2, "last")
  ph2 = LLInst.new(:phi, 5, LLTY_I64)
  ph2.extra = [[1, LLOP_VAL, ph.dst], [0, LLOP_IMM, 9]]
  last.phis.push(ph2)
  ret.v0 = ph2.dst
  last.insts.push(ret)
  func.blocks.push(last)
  if !cc.try_phi_return?(3, join)
    raise "missed forwarded PHI"
  # The last OR can write x0 directly through both joins. A
  # different incoming edge or an extra use must keep the SSA value.
  emit = LLInst.new(:or, 4, LLTY_I64)
  branch = LLInst.new(:br)
  branch.v0 = 1
  ph.extra = [[0, LLOP_IMM, 7], [3, LLOP_VAL, 4]]
  func.val_uses = [0, 0, 1, 0, 1, 1]
  if cc.immediate_return_id(3, [emit, branch]) != 4 || cc.immediate_return_id(0, [emit, branch]) != -1
    raise "wrong arithmetic input on a shared exit"
  func.val_uses[4] = 2
  if cc.immediate_return_id(3, [emit, branch]) != -1
    raise "discarded a live use of the arithmetic result"
  func.val_uses[4] = 1
  ph2.extra = [[1, LLOP_IMM, 0], [0, LLOP_VAL, ph.dst]]
  if cc.try_phi_return?(3, join) || cc.immediate_return_id(3, [emit, branch]) != -1
    raise "forwarded a different PHI input"

-> check_void_edge
  func = LLFunc.new("drop", false, false, LLTY_VOID, [])
  mid = LLBlock.new(1, "mid")
  last = LLBlock.new(2, "last")
  jump = LLInst.new(:br)
  jump.v0 = 2
  mid.insts = [jump]
  ret = LLInst.new(:ret_void, -1, LLTY_VOID)
  last.insts = [ret]
  func.blocks = [LLBlock.new(0, "entry"), mid, last]
  cc = LLA64FuncCompiler.new(func, nil, true, CinderOptConfig.new(3))
  cc.blk_labels = [cc.a.new_label(), cc.a.new_label(), cc.a.new_label()]
  cc.l_epi = cc.a.new_label()
  cc.omit_frame = false
  if cc.branch_target_label(0, 1) != cc.l_epi
    raise "missed empty void return chain"
  last.insts = [LLInst.new(:store), ret]
  if cc.branch_target_label(0, 1) != 1
    raise "skipped a store on a return edge"
  if cc.branch_target_label(3, 1) != 1
    raise "threaded an unbound branch"
  cc.a.bind(cc.blk_labels[2])
  cc.a.nop()
  if cc.branch_target_label(3, 1) != 2
    raise "missed a nearby backedge to the store"
  i = 0
  while i < 32
    cc.a.nop()
    i += 1
  if cc.branch_target_label(3, 1) != 1
    raise "threaded a distant backedge"
  latch = LLInst.new(:cond_br)
  latch.v1 = 0
  latch.v2 = 2
  last.insts = [LLInst.new(:store), latch]
  if cc.branch_target_label(3, 1) != 1
    raise "mistook a distant conditional for a loop latch"
  func.blocks[0].phis = [LLInst.new(:phi, 2, LLTY_I64)]
  if cc.branch_target_label(3, 1) != 2
    raise "missed a distant loop latch"
  latch.v1 = 2
  latch.v2 = 0
  if cc.branch_target_label(3, 1) != 2
    raise "missed an inverted loop latch"
  func.blocks[0].phis = []
  last.insts = [jump]
  if cc.branch_target_label(0, 1) != 1
    raise "redirected a cycle to the epilogue"
  last.insts = [ret]
  last.phis = [LLInst.new(:phi, 1, LLTY_I64)]
  if cc.branch_target_label(0, 1) != 1
    raise "skipped a PHI on a return edge"
  last.phis = []
  cc.omit_frame = true
  if cc.branch_target_label(0, 1) != 1
    raise "branched to an absent epilogue"

check_return_edge()
check_void_edge()

# Exercise both the fallthrough and the jumping input with a real frame.
# The volatile load keeps the optimizer from selecting the value eagerly.
EDGE_IR = <<~LLVM
define i64 @choose(i64 %x, ptr %p) {
entry:
  %cond = icmp eq i64 %x, 0
  br i1 %cond, label %known, label %read
known:
  br label %join
join:
  %v = phi i64 [ 7, %known ], [ %word, %read ]
  ret i64 %v
read:
  %word = load volatile i64, ptr %p
  br label %join
}
LLVM

# The high field comparison must ignore every bit below the shift.
FIELD_IR = <<~LLVM
define i64 @field(i64 %x, ptr %p) {
entry:
  %field = lshr i64 %x, 12
  %different = icmp ne i64 %field, 4660
  br i1 %different, label %other, label %read
other:
  ret i64 7
read:
  %word = load volatile i64, ptr %p
  ret i64 %word
}
LLVM

if cinder_host_arch() == "arm64"
  obj = cinder_compile_ll_a64(EDGE_IR, true, CinderOptConfig.new(3))
  fp = cinder_jit_emit_buf(obj.text)
  if fp == 0
    raise "could not load the return function"
  buf = ByteBuf.new()
  buf.put_u64_le(19)
  if cinder_raw_call2(fp, 0, buf.raw_ptr()) != 7 || cinder_raw_call2(fp, 1, buf.raw_ptr()) != 19
    raise "wrong scalar return from a shared exit"

  arithmetic = EDGE_IR.gsub("%word = load volatile i64, ptr %p", "%loaded = load volatile i64, ptr %p\n  %word = or i64 %loaded, 64")
  merged = cinder_compile_ll_a64(arithmetic, true, CinderOptConfig.new(3))
  fp = cinder_jit_emit_buf(merged.text)
  if fp == 0 || cinder_raw_call2(fp, 0, buf.raw_ptr()) != 7 || cinder_raw_call2(fp, 1, buf.raw_ptr()) != 83
    raise "wrong arithmetic return from a shared exit"

  field = cinder_compile_ll_a64(FIELD_IR, true, CinderOptConfig.new(3))
  shifted = false
  i = 0
  while i < field.text.len
    if (field.text.read_u32_le(i) & 0xFFE0FC1F) == 0xEB40301F
      shifted = true
    i += 4
  if !shifted
    raise "missed CMP with a shifted register"
  fp = cinder_jit_emit_buf(field.text)
  if fp == 0 || cinder_raw_call2(fp, 0x1234FFF, buf.raw_ptr()) != 19 || cinder_raw_call2(fp, 0x1235000, buf.raw_ptr()) != 7
    raise "wrong high field branch"

  # The doubled width occurs on the right of the comparison. Keep a
  # volatile load on one edge so the branch cannot become a select.
  scale = FIELD_IR.gsub("i64 %x, ptr %p", "i64 %x, i64 %addr")
  scale = scale.gsub("  %field = lshr i64 %x, 12", "  %field = shl i64 %x, 1")
  scale = scale.gsub("icmp ne i64 %field, 4660", "icmp ne i64 %addr, %field")
  scale = scale.gsub("  %word = load", "  %p = inttoptr i64 %addr to ptr\n  %word = load")
  scaled = cinder_compile_ll_a64(scale, true, CinderOptConfig.new(3))
  shifted = false
  i = 0
  while i < scaled.text.len
    if (scaled.text.read_u32_le(i) & 0xFFE0FC1F) == 0xEB00041F
      shifted = true
    i += 4
  if !shifted
    raise "missed register CMP with a doubled operand"
  fp = cinder_jit_emit_buf(scaled.text)
  addr = buf.raw_ptr()
  if fp == 0 || cinder_raw_call2(fp, addr >> 1, addr) != 19 || cinder_raw_call2(fp, 1, addr) != 7
    raise "wrong doubled-operand branch"

# Reversing input order makes first-fit copy both values on the
# conditional edge. Prefer homes that make the edge a direct jump.
SWAP_IR = <<~LLVM
define i64 @difference(i64 %a, i64 %b) {
entry:
  %cmp = icmp ult i64 %a, %b
  br i1 %cmp, label %join, label %flip
flip:
  br label %join
join:
  %x = phi i64 [ %b, %entry ], [ %a, %flip ]
  %y = phi i64 [ %a, %entry ], [ %b, %flip ]
  %delta = sub i64 %x, %y
  ret i64 %delta
}
LLVM

-> check_join_slots(ir, direct)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  cc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
  cc.blk_labels = [cc.a.new_label(), cc.a.new_label(), cc.a.new_label()]
  branch = func.blocks[0].insts.last()
  target = branch.v1
  if (cc.branch_target_label(0, target) == cc.blk_labels[target]) != direct
    raise "wrong direct PHI edge"
  if direct && cc.branch_target_label(branch.v2, target) == cc.blk_labels[target]
    raise "skipped an input swap"

# A single-use result immediately before an unconditional jump
# can use its sole PHI's home. A second input to a parallel copy
# can still need the old PHI value.
SINGLE_RESULT_IR = <<~LLVM
define i64 @combine(i64 %a, i64 %b) {
entry:
  %cmp = icmp ult i64 %a, %b
  br i1 %cmp, label %left, label %right
left:
  %x = or i64 %a, %b
  br label %join
right:
  %y = sub i64 %a, %b
  br label %join
join:
  %v = phi i64 [ %x, %left ], [ %y, %right ]
  ret i64 %v
}
LLVM

-> check_result_slot(ir, share)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  join = func.blocks[3]
  ph = join.phis[0]
  ph.extra.each ->(edge)
    if (func.val_slot[edge[2]] == func.val_slot[ph.dst]) != share
      raise "wrong result slot on join"
  if cinder_host_arch() == "arm64"
    object = cinder_compile_ll_a64(ir, true, CinderOptConfig.new(3))
    entry = cinder_jit_emit_buf(object.text)
    if entry == 0
      raise "failed to load result join"
    if cinder_raw_call2(entry, 3, 10) != (share ? 11 : 14) || cinder_raw_call2(entry, 10, 3) != (share ? 7 : 10)
      raise "wrong result on join"

check_result_slot(SINGLE_RESULT_IR, true)
parallel_copy = SINGLE_RESULT_IR.gsub("ret i64 %v", "%z = phi i64 \[ %a, %left ], \[ %b, %right ]\n  %sum = add i64 %v, %z\n  ret i64 %sum")
check_result_slot(parallel_copy, false)

check_join_slots(SWAP_IR, true)
overlap = SWAP_IR.gsub("ret i64 %delta", "%sum = add i64 %delta, %b\n  ret i64 %sum")
check_join_slots(overlap, false)
if cinder_host_arch() == "arm64"
  [SWAP_IR, overlap].each ->(source)
    object = cinder_compile_ll_a64(source, true, CinderOptConfig.new(3))
    entry = cinder_jit_emit_buf(object.text)
    if entry == 0
      raise "failed to load conditional join"
    extra = source == overlap
    if cinder_raw_call2(entry, 3, 10) != (extra ? 17 : 7) || cinder_raw_call2(entry, 10, 3) != (extra ? 10 : 7)
      raise "wrong result across conditional join"

# A chain of comparisons on one key can fall through from test to
# test. A test of a different key keeps the old successor order.
DISPATCH_IR = <<~LLVM
define i64 @dispatch(i64 %key, i64 %other) {
entry:
  %one = icmp eq i64 %key, 1
  br i1 %one, label %first, label %check
first:
  %a = add i64 %other, 7
  br label %join
check:
  %two = icmp eq i64 %key, 2
  br i1 %two, label %second, label %miss
second:
  %b = sub i64 %other, 3
  br label %join
miss:
  br label %join
join:
  %out = phi i64 [ %a, %first ], [ %b, %second ], [ %key, %miss ]
  ret i64 %out
}
LLVM

-> check_dispatch_order(ir, next_block)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  cc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
  if cc.forward_layout()[1] != func.blk_map[next_block]
    raise "wrong dispatch fallthrough"
  if cinder_host_arch() == "arm64"
    entry = cinder_jit_emit_buf(cc.compile().buf)
    if entry == 0 || cinder_raw_call2(entry, 1, 8) != 15 || cinder_raw_call2(entry, 7, 8) != 7
      raise "wrong first or default dispatch edge"
    if cinder_raw_call2(entry, 2, 8) != (next_block == "check" ? 5 : 2)
      raise "wrong second dispatch edge"

check_dispatch_order(DISPATCH_IR, "check")
check_dispatch_order(DISPATCH_IR.gsub("%key, 2", "%other, 2"), "first")

# A checked load can feed a single PHI through the branch. Another
# use past the branch must keep the value live in the successor.
CHECKED_LOAD_IR = <<~LLVM
define i64 @checked(ptr %p, i64 %fallback) {
entry:
  %word = load i64, ptr %p
  %ok = icmp ne i64 %word, 0
  br i1 %ok, label %join, label %miss
miss:
  %other = add i64 %fallback, 1
  br label %join
join:
  %v = phi i64 [ %word, %entry ], [ %other, %miss ]
  %result = add i64 %v, 2
  ret i64 %result
}
LLVM

-> check_load_edge(ir, local, expected)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  id = func.blocks[0].insts[0].dst
  if (func.fast_slots[func.val_slot[id]] != nil) != local
    raise "wrong lifetime for a checked load"
  if cinder_host_arch() == "arm64"
    obj = cinder_compile_ll_a64(ir, true, CinderOptConfig.new(3))
    entry = cinder_jit_emit_buf(obj.text)
    buf = ByteBuf.new()
    buf.put_u64_le(0)
    buf.put_u64_le(19)
    if entry == 0 || cinder_raw_call2(entry, buf.raw_ptr(), 7) != 10 || cinder_raw_call2(entry, buf.raw_ptr() + 8, 7) != expected
      raise "wrong checked load on a conditional edge"

check_load_edge(CHECKED_LOAD_IR, true, 21)
check_load_edge(CHECKED_LOAD_IR.gsub("icmp ne", "icmp eq").gsub("label %join, label %miss", "label %miss, label %join"), true, 21)
live_word = CHECKED_LOAD_IR.gsub("ret i64 %result", "%sum = add i64 %result, %word\n  ret i64 %sum")
check_load_edge(live_word, false, 40)
parallel_load = CHECKED_LOAD_IR.gsub("%result = add i64 %v, 2", "%z = phi i64 \[ 3, %entry ], \[ 2, %miss ]\n  %result = add i64 %v, %z")
check_load_edge(parallel_load, false, 22)

<< "Cinder ARM64 return edge checks passed"
