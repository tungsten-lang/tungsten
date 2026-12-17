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
  ph2.extra = [[1, LLOP_IMM, 0], [0, LLOP_VAL, ph.dst]]
  if cc.try_phi_return?(3, join)
    raise "forwarded a different PHI input"

check_return_edge()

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

if cinder_host_arch() == "arm64"
  obj = cinder_compile_ll_a64(EDGE_IR, true, CinderOptConfig.new(3))
  fp = cinder_jit_emit_buf(obj.text)
  if fp == 0
    raise "could not load the return function"
  buf = ByteBuf.new()
  buf.put_u64_le(19)
  if cinder_raw_call2(fp, 0, buf.raw_ptr()) != 7 || cinder_raw_call2(fp, 1, buf.raw_ptr()) != 19
    raise "wrong scalar return from a shared exit"

<< "Cinder ARM64 return edge checks passed"
