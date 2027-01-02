# spec: compiled -- ARM64 machine instructions, ABI constraints and encoding
use ../lib/cinder

-> check_machine_code(seq, expected)
  out = CinderA64.new()
  seq.encode(out)
  raise "unexpected copies" if out.buf.len != expected.buf.len
  i = 0
  while i < expected.buf.len
    raise "wrong register at [i]" if out.buf.read_u32_le(i) != expected.buf.read_u32_le(i)
    i += 4

-> check_machine_plan
  func = LLFunc.new("test", false, false, LLTY_I64, [])
  func.val_slot = [0, 8, 16, 24, 32, 40]
  func.val_uses = [1, 1, 1, 1, 1, 1]
  info = LLModuleInfo.new()
  info.sym_list = ["consume"]
  cc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
  cc.slot_reg_g[0] = R_X19
  cc.slot_reg_g[8] = R_X20
  add = LLInst.new(:add, 2, LLTY_I64)
  add.k0 = LLOP_VAL
  add.v0 = 0
  add.k1 = LLOP_IMM
  add.v1 = 7
  shift = LLInst.new(:shl, 3, LLTY_I64)
  shift.k0 = LLOP_VAL
  shift.v0 = 2
  shift.k1 = LLOP_IMM
  shift.v1 = 3
  call = LLInst.new(:call, 4, LLTY_I64)
  call.k0 = LLOP_SYM
  call.v0 = 0
  call.ty2 = -1
  call.extra = [[LLTY_I64, LLOP_VAL, 1], [LLTY_I64, LLOP_VAL, 3]]
  ops = [add, shift, call]
  seq = lla64_machine_region(cc, ops, 0, -1)
  raise "call constraints" if seq == nil || seq.stop != 2 || seq.exit_op != :bl || seq.reads != 3 || seq.clobbers != 0x3FFFF
  expected = CinderA64.new()
  expected.add_i(R_X1, R_X19, 7)
  expected.lsl_xi(R_X1, R_X1, 3)
  expected.mov_r(R_X0, R_X20)
  check_machine_code(seq, expected)
  shifted = LLInst.new(:lshr, 2, LLTY_I64)
  shifted.k0 = LLOP_VAL
  shifted.v0 = 0
  shifted.k1 = LLOP_IMM
  shifted.v1 = 32
  sum = LLInst.new(:add, 3, LLTY_I64)
  sum.k0 = LLOP_VAL
  sum.v0 = 1
  sum.k1 = LLOP_VAL
  sum.v1 = 2
  fused = lla64_machine_region(cc, [shifted, sum, call], 0, -1)
  expected = CinderA64.new()
  expected.add_r(R_X1, R_X20, R_X19, 32, 1)
  expected.mov_r(R_X0, R_X20)
  check_machine_code(fused, expected)
  # No speculative writes when a candidate is rejected.
  func.val_uses[2] = 2
  raise "escaping result" if lla64_machine_region(cc, ops, 0, -1) != nil
  func.val_uses[2] = 1
  call.ty2 = 1
  raise "varargs" if lla64_machine_region(cc, ops, 0, -1) != nil
  call.ty2 = -1
  raise "store" if lla64_machine_region(cc, [add, LLInst.new(:store), call], 0, -1) != nil
  call.extra[1][1] = LLOP_SYM
  raise "address materialization" if lla64_machine_region(cc, ops, 0, -1) != nil
  raise "partial emission" if cc.a.buf.len != 0

  ret = LLInst.new(:ret, -1, LLTY_I64)
  ret.k0 = LLOP_VAL
  ret.v0 = 2
  seq = lla64_machine_region(cc, [add, ret], 0, 0)
  raise "return constraints" if seq == nil || seq.exit_op != :ret || seq.reads != 1 || seq.clobbers != 0
  expected = CinderA64.new()
  expected.add_i(R_X0, R_X0, 7)
  check_machine_code(seq, expected)

  # Preserve the single instruction for unpacking an immediate when its
  # destination is chosen by the call ABI. Different shifts must stay split.
  left = LLInst.new(:shl, 2, LLTY_I64)
  left.k0 = LLOP_VAL
  left.v0 = 0
  left.k1 = LLOP_IMM
  left.v1 = 16
  ret.v0 = 3
  [:ashr, :lshr].each ->(op)
    right = LLInst.new(op, 3, LLTY_I64)
    right.k0 = LLOP_VAL
    right.v0 = 2
    right.k1 = LLOP_IMM
    right.v1 = 16
    seq = lla64_machine_region(cc, [left, right, ret], 0, 0)
    expected = CinderA64.new()
    if op == :ashr
      expected.sbfx_x(R_X0, R_X0, 0, 48)
    else
      expected.ubfx_x(R_X0, R_X0, 0, 48)
    check_machine_code(seq, expected)
    right.v1 = 15
    seq = lla64_machine_region(cc, [left, right, ret], 0, 0)
    raise "unequal shifts folded" if seq == nil || seq.code.size() != 3

  # A loaded pointer can stay in x0 from the producer to a dereference,
  # even if the new value feeds two arguments and a third through an add.
  load = LLInst.new(:load, 3, LLTY_I64)
  load.k0 = LLOP_VAL
  load.v0 = 0
  load.v2 = 8
  add.v0 = 3
  func.val_uses[3] = 3
  call.extra = [[LLTY_I64, LLOP_VAL, 3], [LLTY_I64, LLOP_VAL, 2], [LLTY_I64, LLOP_VAL, 3]]
  inputs = [load, add, call]
  seq = lla64_machine_region(cc, inputs, 0, 0)
  raise "repeated inputs" if seq == nil
  expected = CinderA64.new()
  expected.ldr_x(R_X0, R_X0, 8)
  expected.add_i(R_X1, R_X0, 7)
  expected.mov_r(R_X2, R_X0)
  check_machine_code(seq, expected)
  func.val_uses[3] = 4
  raise "load escapes" if lla64_machine_region(cc, inputs, 0, 0) != nil
  func.val_uses[3] = 3
  load.ordering = :acquire
  raise "acquire" if lla64_machine_region(cc, inputs, 0, 0) != nil
  load.ordering = nil
  load.pred = "volatile"
  raise "volatile" if lla64_machine_region(cc, inputs, 0, 0) != nil
  func.val_uses[3] = 1
  add.v0 = 0

  # A second argument needs the original left shift. It must survive
  # even though the two shift counts would otherwise fold to sbfx.
  left = LLInst.new(:shl, 2, LLTY_I64)
  left.k0 = LLOP_VAL
  left.v0 = 0
  left.k1 = LLOP_IMM
  left.v1 = 16
  right = LLInst.new(:ashr, 3, LLTY_I64)
  right.k0 = LLOP_VAL
  right.v0 = 2
  right.k1 = LLOP_IMM
  right.v1 = 16
  func.val_uses[2] = 2
  call.extra = [[LLTY_I64, LLOP_VAL, 3], [LLTY_I64, LLOP_VAL, 2]]
  seq = lla64_machine_region(cc, [left, right, call], 0, 0)
  expected = CinderA64.new()
  expected.lsl_xi(R_X1, R_X0, 16)
  expected.asr_xi(R_X0, R_X1, 16)
  check_machine_code(seq, expected)
  func.val_uses[2] = 1

  # Save the original x0 across the swap, even with a second reader.
  func.val_uses[0] = 2
  cc.slot_reg_g[8] = R_X1
  call.extra = [[LLTY_I64, LLOP_VAL, 1], [LLTY_I64, LLOP_VAL, 0], [LLTY_I64, LLOP_VAL, 0]]
  seq = lla64_machine_region(cc, [call], 0, 0)
  expected = CinderA64.new()
  expected.mov_r(R_X2, R_X0)
  expected.mov_r(R_X16, R_X0)
  expected.mov_r(R_X0, R_X1)
  expected.mov_r(R_X1, R_X16)
  check_machine_code(seq, expected)

  if cinder_host_arch() == "arm64"
    # Encode an observable result for the simultaneous assignment.
    jit = CinderA64.new()
    seq.encode(jit)
    jit.sub_r(R_X0, R_X0, R_X1)
    jit.sub_r(R_X0, R_X0, R_X2)
    jit.ret()
    fp = cinder_jit_emit_buf(jit.buf)
    raise "executed copy cycle" if fp == 0 || cinder_raw_call2(fp, 17, 80) != 46

  func.val_uses[0] = 1
  # A slot reload can go directly into an outgoing argument. Neither
  # the instruction nor the original slot assignment gets rewritten.
  call.extra = [[LLTY_I64, LLOP_VAL, 0], [LLTY_PTR, LLOP_VAL, 3]]
  seq = lla64_machine_region(cc, [call], 0, 0)
  expected = CinderA64.new()
  expected.ldr_x(R_X1, R_SP, cc.spill_offset(24), R_X17)
  check_machine_code(seq, expected)
  info.native_calls = {0 => 1}
  raise "specialized send" if lla64_machine_region(cc, [call], 0, 0) != nil
  info.native_calls = nil
  cc.slot_reg_g[16] = R_X2
  cc.slot_reg_g[24] = R_X3
  # Four materializations need scratch simultaneously, since all
  # four preferred destinations are still needed as inputs.
  call.extra = []
  i = 0
  while i < 4
    call.extra.push([LLTY_I64, LLOP_IMM, i + 9])
    i += 1
  i = 0
  while i < 4
    call.extra.push([LLTY_I64, LLOP_VAL, i])
    i += 1
  raise "scratch exhaustion" if lla64_machine_region(cc, [call], 0, 0) != nil
  call.extra[3] = [LLTY_I64, LLOP_VAL, 3]
  raise "three scratch" if lla64_machine_region(cc, [call], 0, 0) == nil
  call.extra.push([LLTY_I64, LLOP_VAL, 1])
  raise "stack argument" if lla64_machine_region(cc, [call], 0, 0) != nil

-> emits_direct_add(cfg)
  ir = <<~LLVM
    declare i64 @source(i64)
    declare i64 @sink(i64, i64)
    define i64 @probe(i64 %arg) {
    entry:
      %v = call i64 @source(i64 %arg)
      %t = add i64 %v, 9
      %y = call i64 @sink(i64 42, i64 %t)
      ret i64 %y
    }
  LLVM
  code = cinder_compile_ll_a64(ir, true, cfg, true).text
  i = 0
  while i < code.len
    return true if code.read_u32_le(i) == 0x91002401 # add x1, x0, #9
    i += 4
  false

# The first edge computes into a PHI home and swaps two other homes.
# The second predecessor chooses different inputs for the same join.
-> check_machine_edges
  fn_ir = LLFunc.new("edges", false, false, LLTY_I64, [])
  fn_ir.val_slot = [0, 8, 16, 24, 32, 40]
  fn_ir.val_uses = [1, 1, 1, 1, 1, 1]
  join = LLBlock.new(2, "join")
  fn_ir.blocks = [LLBlock.new(0, "left"), LLBlock.new(1, "right"), join]
  cc = LLA64FuncCompiler.new(fn_ir, LLModuleInfo.new(), true, CinderOptConfig.new(3))
  cc.slot_reg_g[0] = R_X2
  cc.slot_reg_g[8] = R_X3
  cc.slot_reg_g[24] = R_X1
  cc.slot_reg_g[32] = R_X3
  cc.slot_reg_g[40] = R_X2
  br = LLInst.new(:br)
  br.v0 = 2
  add = LLInst.new(:add, 2, LLTY_I64)
  add.k0 = LLOP_VAL
  add.v0 = 5
  add.k1 = LLOP_IMM
  add.v1 = 17
  i = 0
  while i < 3
    ph = LLInst.new(:phi, 3 + i, LLTY_I64)
    ph.extra = [[0, LLOP_VAL, (i + 2) % 3], [1, LLOP_IMM, 80 + i]]
    join.phis.push(ph)
    i += 1
  plan = lla64_machine_region(cc, [add, br], 0, 5, 0)
  raise "no edge" if plan == nil || plan.exit_op != :edge
  expected = CinderA64.new()
  expected.add_i(R_X1, R_X0, 17)
  expected.mov_r(R_X16, R_X3)
  expected.mov_r(R_X3, R_X2)
  expected.mov_r(R_X2, R_X16)
  check_machine_code(plan, expected)
  if cinder_host_arch() == "arm64"
    jit = CinderA64.new()
    jit.mov_imm64(R_X2, 10)
    jit.mov_imm64(R_X3, 20)
    plan.encode(jit)
    jit.add_r(R_X0, R_X1, R_X2)
    jit.sub_r(R_X0, R_X0, R_X3)
    jit.ret()
    fp = cinder_jit_emit_buf(jit.buf)
    raise "executed edge" if fp == 0 || cinder_raw_call2(fp, 15, 0) != 42
  raise "wrong predecessor" if lla64_machine_region(cc, [add, br], 0, 5, 1) != nil
  join.phis[1].ty = LLTY_F64
  raise "mixed edge" if lla64_machine_region(cc, [add, br], 0, 5, 0) != nil
  join.phis[1].ty = LLTY_I64
  cc.slot_reg_g[32] = nil
  raise "spilled edge" if lla64_machine_region(cc, [add, br], 0, 5, 0) != nil
  join.phis = [join.phis[0]]
  ret = LLInst.new(:ret, -1, LLTY_I64)
  ret.k0 = LLOP_VAL
  ret.v0 = 3
  join.insts = [ret]
  plan = lla64_machine_region(cc, [add, br], 0, 5, 0)
  raise "no join return" if plan == nil || plan.exit_op != :ret
  expected = CinderA64.new()
  expected.add_i(R_X0, R_X0, 17)
  check_machine_code(plan, expected)

check_machine_edges()
check_machine_plan()
cfg = CinderOptConfig.new(3)
raise "call result round trip" if !emits_direct_add(cfg)
raise "disable" if !cfg.disable_pass("machine-ir") || emits_direct_add(cfg)
raise "opt level" if CinderOptConfig.new(2).pass_enabled?("machine-ir")
<< "ARM64 machine IR OK"
