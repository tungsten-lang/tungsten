# spec: compiled -- AArch64 register allocation and linked JIT calls
use ../lib/cinder

# Simultaneously live words outnumber the nonvolatile GPRs. Each
# value crosses an unknown call and is read twice per trip. The sum
# uses both halves of the word. Deliberately include NaN bit patterns.
-> word_loop
  text = StringBuffer(4096)
  text << "declare void @destroy()\ndefine i64 @words(ptr %p, i64 %n) {\nentry:\n"
  # The first input is also live in a real floating-point slot.
  text << "  %floating = load double, ptr %p\n"
  i = 0
  while i < 16
    text << "  %ptr[i] = getelementptr i64, ptr %p, i64 [i]\n"
    text << "  %v[i] = load i64, ptr %ptr[i]\n"
    i += 1
  header = <<~LLVM
      br label %head
    head:
      %left = phi i64 [ %n, %entry ], [ %dec, %body ]
      %s0 = phi i64 [ 0, %entry ], [ %next, %body ]
      call void @destroy()
      %ok = icmp sgt i64 %left, 0
      br i1 %ok, label %body, label %exit
    body:
  LLVM
  text << header << "\n"
  i = 0
  while i < 32
    text << "  %s[i+1] = add i64 %s[i], %v[i % 16]\n"
    i += 1
  text << "  %payload = bitcast double %floating to i64\n  %next = add i64 %s32, %payload\n"
  text << "  %dec = sub i64 %left, 1\n  br label %head\nexit:\n  ret i64 %s0\n}\n"
  text.to_s()

-> word_compiler(ir, tune, level)
  cfg = CinderOptConfig.new(level)
  cfg.mcpu = "apple-m3"
  cfg.mtune = tune
  raise "target" if !cfg.bind_target("arm64", false)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  LLA64FuncCompiler.new(func, info, true, cfg)

-> link_destroy(a)
  raise "expected one call" unless a.rel_off.size() == 1
  off = a.rel_off[0]
  a.buf.patch_u32_le(off, 0x94000000 | ((a.buf.len - off) >> 2))
  i = 0
  while i < 32
    a.movz_x(i, 0) if i < 18
    a.fmov_d_x(i, R_XZR) if i < 8 || i >= 16
    i += 1
  a.ret()
  return nil unless cinder_host_arch() == "arm64"
  fp = cinder_jit_emit_buf(a.buf)
  raise "word loop JIT" if fp == 0
  fp

-> run_words(ir, tune, level, expect_regs)
  cc = word_compiler(ir, tune, level)
  a = cc.compile()
  regs = cc.word_regs
  raise "unexpected bank [tune] [level]" if (regs != nil) != expect_regs
  if regs != nil
    raise "no competing FP slot" unless cc.slot_reg_f.values.include?(R_D8)
    regs.keys.each ->(off)
      reg = regs[off]
      raise "not saved" if reg < R_D8 || reg > R_D15 || !cc.used_cs_f.include?(reg)
      raise "overlapping FP assignment" if cc.slot_reg_f.values.include?(reg)
    i = 0
    reads = 0
    writes = 0
    while i < a.buf.len
      op = a.buf.read_u32_le(i) & 0xFFFFFC00
      reads += 1 if op == 0x9E660000
      writes += 1 if op == 0x9E670000
      i += 4
    raise "missing transfers" if reads == 0 || writes == 0
  fp = link_destroy(a)
  return if fp == nil
  data = ByteBuf.new()
  sum = 0
  i = 0
  while i < 16
    word = 0x7FF8000000000001 + i * 123456789
    data.put_u64_le(word)
    sum += word
    i += 1
  [0, 1, 2, 13].each ->(n)
    got = cinder_raw_call2(fp, data.raw_ptr(), n)
    expected = ll_wrap_i64(n * (2 * sum + 0x7FF8000000000001))
    raise "word loop [tune] [level] [n] got [got] expected [expected]" if got != expected

# Several simultaneous reductions put some of the sums outside the
# GPR bank. Test both operand orders and overflow across a call.
-> check_sums()
  text = StringBuffer(4096)
  text << "declare void @destroy()\ndefine i64 @sums(i64 %term, i64 %n) {\nentry:\n  br label %head\nhead:\n"
  text << "  %left = phi i64 \[ %n, %entry ], \[ %dec, %body ]\n"
  i = 0
  while i < 16
    text << "  %s[i] = phi i64 \[ [i], %entry ], \[ %next[i], %body ]\n"
    i += 1
  text << "  call void @destroy()\n  %ok = icmp sgt i64 %left, 0\n  br i1 %ok, label %body, label %exit\nbody:\n"
  i = 0
  while i < 16
    args = (i & 1) == 0 ? "%s[i], %term" : "%term, %s[i]"
    text << "  %next[i] = add i64 [args]\n"
    i += 1
  text << "  %dec = sub i64 %left, 1\n  br label %head\nexit:\n  %r0 = add i64 %s0, 0\n"
  i = 1
  while i < 16
    text << "  %r[i] = add i64 %r[i-1], %s[i]\n"
    i += 1
  text << "  ret i64 %r15\n}\n"
  cc = word_compiler(text.to_s(), "apple-m3-max", 3)
  # Model a coalesced latch without a large CFG. Each update is the
  # final use of its old sum and feeds only its own PHI on the backedge.
  ir = cc.fn_ir
  ir.blocks[1].phis.each ->(phi)
    if phi.extra[0][1] == LLOP_IMM
      ir.val_slot[phi.extra[1][2]] = ir.val_slot[phi.dst]
  a = cc.compile()
  found = false
  i = 0
  while i < a.buf.len
    word = a.buf.read_u32_le(i)
    dst = word & 31
    if (word & 0xFFE0FC00) == 0x4EE08400 && dst >= 8 && dst < 16 && ((word >> 5) & 31) == dst
      found = true
    i += 4
  raise "sum moved out of its saved register" unless found
  fp = link_destroy(a)
  return if fp == nil
  term = 0x7FF8000000000001
  [0, 1, 7, 46].each ->(n)
    got = cinder_raw_call2(fp, term, n)
    raise "sum [n] got [got]" if got != ll_wrap_i64(120 + term * 16 * n)

check_sums()
ir = word_loop()
run_words(ir, "apple-m3-max", 3, true)
run_words(ir, "apple-m3-max", 2, false)
run_words(ir, "apple-m5-max", 3, false)
<< "PASS ARM64 call-preserved word registers"
