# spec: compiled -- inspect and execute ARM64 code
use ../lib/cinder

-> compile_edges(ir)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  cc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
  cc.compile().buf

# Shift counts are masked by the CPU. When the subtraction also
# contributes to the returned value, its high bits must be preserved.
-> check_reverse_count(width, base, escape)
  ir = <<~LLVM
    define i64 @shift(i64 %word, i64 %count) {
    entry:
      INPUTS
      %amt = sub TY BASE, %n
      %left = shl TY %x, %amt
      %right = lshr TY %x, %amt
      %bits = xor TY %left, %right
      %sum = add TY %bits, EXTRA
      RESULT
      ret i64 %out
    }
  LLVM
  inputs = width == 32 ? "%x = trunc i64 %word to i32\n  %n = trunc i64 %count to i32" : "%x = add i64 %word, 0\n  %n = add i64 %count, 0"
  result = width == 32 ? "%out = zext i32 %sum to i64" : "%out = add i64 %sum, 0"
  ir = ir.gsub("INPUTS", inputs).gsub("RESULT", result).gsub("TY", "i[width]")
  code = compile_edges(ir.gsub("BASE", base.to_s()).gsub("EXTRA", escape ? "%amt" : "0"))
  # NEG Wd, Wm or MVN Wd, Wm.
  opcode = base == width ? 0x4B0003E0 : 0x2A2003E0
  i = 0
  while i < code.len && (code.read_u32_le(i) & 0xFFE0FFE0) != opcode
    i += 4
  if (i < code.len) == escape
    raise "wrong reverse shift count selection"
  if cinder_host_arch() == "arm64"
    run = cinder_jit_emit_buf(code)
    if run == 0
      raise "could not load shift test"
    word = 0x1234_5678_0123_4567 ## i64
    mask = (width == 32 ? 0xFFFF_FFFF : -1) ## i64
    x = (word & mask) ## i64
    n = base - width + 1
    while n < width
      amt = (base - n) ## i64
      bits = (x << amt) ^ (x >> amt)
      expected = (bits + ((escape ? amt : 0) ## i64)) & mask
      got = cinder_raw_call2(run, word, n)
      if got != expected
        raise "wrong shift for [width]-bit reverse count [amt]"
      n += 1

[32, 64].each ->(width)
  [width - 1, width].each ->(base)
    check_reverse_count(width, base, false)
    check_reverse_count(width, base, true)

# A branch may consume the return register only if the callee result
# has no other user. Keep the second use live across the branch.
-> check_call_branch(pred, reuse)
  ir = <<~LLVM
    define i64 @choose(ptr %fn, i64 %arg) {
    entry:
      %v = call i64 %fn(i64 %arg)
      %test = icmp PRED i64 %v, 0
      br i1 %test, label %yes, label %no
    yes:
      ret i64 11
    no:
      ret i64 OTHER
    }
  LLVM
  ir = ir.gsub("PRED", pred).gsub("OTHER", reuse ? "%v" : "17")
  code = compile_edges(ir)
  i = 0
  while i + 8 <= code.len && (code.read_u32_le(i) & 0xFFFFFC1F) != 0xD63F0000
    i += 4
  if i + 8 > code.len
    raise "missing indirect call"
  # CBZ or CBNZ on X0 immediately after BLR.
  if ((code.read_u32_le(i + 4) & 0xFE00001F) == 0xB4000000) == reuse
    raise "wrong register for the call result"
  if cinder_host_arch() == "arm64"
    identity = CinderA64.new()
    identity.ret()
    fn_ptr = cinder_jit_emit_buf(identity.buf)
    run = cinder_jit_emit_buf(code)
    if run == 0 || fn_ptr == 0
      raise "could not load call test"
    [0, 42, 0x1_0000_0000].each ->(arg)
      hit = pred == "eq" ? arg == 0 : arg != 0
      expected = hit ? 11 : (reuse ? arg : 17)
      if cinder_raw_call2(run, fn_ptr, arg) != expected
        raise "wrong branch on a call result"

check_call_branch("eq", false)
check_call_branch("ne", false)
check_call_branch("eq", true)

# A scalar CSEL reads register 31 as zero. Exercise both operand
# positions, with the condition in NZCV and with a separate i1.
-> check_zero_select(fused, left)
  ir = <<~LLVM
    define i64 @choose(i64 %x, i64 %flag) {
    entry:
      CONDITION
      %r = select i1 %test, i64 FIRST, i64 SECOND
      ret i64 %r
    }
  LLVM
  cond = fused ? "%test = icmp ne i64 %flag, 0" : "%test = trunc i64 %flag to i1"
  ir = ir.gsub("CONDITION", cond).gsub("FIRST", left ? "0" : "%x").gsub("SECOND", left ? "%x" : "0")
  code = compile_edges(ir)
  i = 0
  while i < code.len && (code.read_u32_le(i) & 0xFFE00C00) != 0x9A800000
    i += 4
  if i == code.len || ((code.read_u32_le(i) >> (left ? 5 : 16)) & 31) != R_XZR
    raise "expected a zero register in CSEL"
  if cinder_host_arch() == "arm64"
    run = cinder_jit_emit_buf(code)
    x = 0x1_0000_0005 ## i64
    if run == 0 || cinder_raw_call2(run, x, 0) != (left ? x : 0) || cinder_raw_call2(run, x, 1) != (left ? 0 : x)
      raise "wrong result with zero in CSEL"

check_zero_select(true, true)
check_zero_select(true, false)
check_zero_select(false, true)
check_zero_select(false, false)

# scalar.c checks results at multiple optimization levels. Also check that
# the O3 loop keeps just the payload traffic and a single recursive BL
# remains in the two-call recurrence. Ignore register numbers and offsets.
-> optimized_function(name)
  source = read_file(__DIR__ + "/fixtures/scalar.ll")
  start = source.index(name)
  ir = source.slice(start, source.size() - start)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  cfg = CinderOptConfig.new(3)
  ll_opt_function(func, nil, cfg)
  LLA64FuncCompiler.new(func, info, true, cfg)

-> check_indexed_loop(name, expected_madd)
  cc = optimized_function(name)
  code = cc.compile().buf
  stop = 0
  # B.cond with a negative displacement.
  while stop < code.len && (code.read_u32_le(stop) & 0xFF800010) != 0x54800000
    stop += 4
  raise "missing indexed loop" if stop == code.len
  i = stop + (((code.read_u32_le(stop) >> 5) & 0x7FFFF) - 0x80000) * 4
  loads = 0
  stores = 0
  madd = 0
  while i < stop
    word = code.read_u32_le(i)
    # A64 loads and stores have bits 27 and 25 set to 1 and 0.
    if (word & 0x0A000000) == 0x08000000
      raise "stack traffic in indexed loop" if ((word >> 5) & 31) == R_SP
      if (word & 0x00400000) == 0
        stores += 1
      else
        loads += 1
    madd += 1 if (word & 0xFFE08000) == 0x9B000000 && ((word >> 10) & 31) != R_XZR
    i += 4
  raise "indexed loop loads, stores or MADD" unless loads == 1 && stores == 1 && madd == expected_madd

check_indexed_loop("define i64 @indexed_acc", 1)
check_indexed_loop("define i64 @guarded_update", 0)

# Force a hot second loop to displace the first counter. The allocator
# should spill a live-through register only at the loop boundaries.
-> check_call_region
  cc = optimized_function("define i64 @call_loop")
  code = cc.compile().buf
  stop = 0
  while stop < code.len && (code.read_u32_le(stop) & 0xFF800010) != 0x54800000
    stop += 4
  raise "missing call loop" if stop == code.len
  i = stop + (((code.read_u32_le(stop) >> 5) & 0x7FFFF) - 0x80000) * 4
  calls = 0
  while i < stop
    word = code.read_u32_le(i)
    calls += 1 if (word & 0xFC000000) == 0x94000000
    raise "spilled call-loop state" if (word & 0x0A000000) == 0x08000000
    i += 4
  raise "expected external call" unless calls == 1
  head = cc.fn_ir.blocks[1]
  slot = cc.fn_ir.val_slot[head.phis[0].dst]
  raise "did not exercise a spilled counter" if cc.slot_reg_g[slot] != nil
  # Only the accumulator leaves this region. The counter is needed
  # on entry but writing it back to its old stack home is dead.
  i = stop + 4
  while i < code.len
    word = code.read_u32_le(i)
    break if (word & 0xFC000000) == 0x14000000
    if (word & 0xFFC003E0) == 0xF90003E0
      raise "dead counter writeback" if ((word >> 10) & 4095) * 8 == cc.spill_offset(slot)
    i += 4

# In a call-only recurrence the result is already in the next ABI argument.
-> check_feedback_loop
  code = optimized_function("define i64 @feedback_loop").compile().buf
  stop = 0
  while stop < code.len && (code.read_u32_le(stop) & 0xFF800010) != 0x54800000
    stop += 4
  raise "missing call backedge" if stop == code.len
  i = stop + (((code.read_u32_le(stop) >> 5) & 0x7FFFF) - 0x80000) * 4
  raise "call input copied at latch" if (code.read_u32_le(i) & 0xFC000000) != 0x94000000
  i += 4
  while i < stop
    raise "call result copied inside loop" if (code.read_u32_le(i) & 0xFFFFFFE0) == 0xAA0003E0
    i += 4

check_feedback_loop()

-> check_conditional_feedback
  cc = optimized_function("define i64 @conditional_feedback")
  found = false
  cc.fn_ir.blocks.each ->(blk)
    i = 1
    while i < blk.insts.size()
      sel = blk.insts[i - 1]
      op = blk.insts[i]
      if sel.op == :select && op.op == :xor && op.k1 == LLOP_VAL && op.v1 == sel.dst
        found = sel.k1 == LLOP_IMM && sel.k2 == LLOP_IMM && (sel.v1 | sel.v2) == 91
      i += 1
  raise "conditional XOR still on call dependency" unless found

check_conditional_feedback()

# Simulate the two emitted labels at the entry to the outer loop.
# Require a real loan and both latch blocks. The C driver checks the
# restored values and the different PHI inputs on the two exits.
-> check_nested_region
  cc = optimized_function("define i64 @nested_calls")
  cc.compute_layout()
  ir = cc.fn_ir
  ir.blocks.each ->(part)
    cc.blk_labels.push(cc.a.new_label())
  head = ir.blocks[ir.blk_map["head"]]
  cc.a.bind(cc.blk_labels[0])
  cc.a.bind(cc.blk_labels[head.id])
  plan = LLA64CallLoop.new(cc, head)
  raise "no profitable nested loan" if !plan.match?()
  raise "incomplete nested loop" if plan.region.size() != 3
  raise "lost call block" if !plan.region.include?(ir.blocks[ir.blk_map["inner"]])
  raise "lost outer latch" if !plan.region.include?(ir.blocks[ir.blk_map["latch"]])

  route = ir.blocks[ir.blk_map["route"]]
  # The two latches of route are alternatives. Only inner belongs
  # to two distinct loops and deserves the higher spill weight.
  weights = ir.block_weights
  raise "two latches counted as nested" if weights[route.id] != weights[head.id]
  raise "lost nested loop weight" if weights[ir.blk_map["inner"]] <= weights[head.id]
  ir.blocks.each ->(part)
    if part.id <= route.id && cc.a.labels[cc.blk_labels[part.id]] < 0
      cc.a.bind(cc.blk_labels[part.id])
  plan = LLA64CallLoop.new(cc, route)
  raise "computed switch header" if !plan.match?()
  raise "expected two latches" if plan.region.size() != 2
  raise "lost even latch" if !plan.region.include?(ir.blocks[ir.blk_map["even"]])
  raise "lost odd latch" if !plan.region.include?(ir.blocks[ir.blk_map["odd"]])

-> check_guard_profile(chip, enabled, expected)
  parsed = optimized_function("define i64 @guarded_update")
  cfg = CinderOptConfig.new(3)
  cfg.mcpu = chip
  cfg.disable_pass("if-conversion") unless enabled
  raise "bad guard target" unless cfg.bind_target("arm64", false)
  cc = LLA64FuncCompiler.new(parsed.fn_ir, parsed.mod_info, true, cfg)
  code = cc.compile().buf
  i = 0
  sink = false
  while i < code.len
    # CSEL x17, x17, address, condition followed by STR data, [x17].
    if (code.read_u32_le(i) & 0xFFE00FFF) == 0x9A800231
      sink = (code.read_u32_le(i + 4) & 0xFFFFFFE0) == 0xF9000220
    i += 4
  raise "wrong guard selection for [chip]" if sink != expected
  raise "missing private scratch" if sink && cc.out_arg_bytes < 8

check_call_region()
check_nested_region()
check_guard_profile("apple-m3", true, true)
check_guard_profile("apple-m3", false, false)
check_guard_profile("apple-m5", true, false)

# A clear membership bit can skip all four comparisons *and* the
# hit arms on M3. An alias still falls out of the full comparisons.
-> check_sparse_layout(chip, moved)
  parsed = optimized_function("define i64 @sparse_join")
  cfg = CinderOptConfig.new(3)
  cfg.mcpu = chip
  raise "bad sparse target" unless cfg.bind_target("arm64", false)
  cc = LLA64FuncCompiler.new(parsed.fn_ir, parsed.mod_info, true, cfg)
  code = cc.compile().buf
  i = 0
  while i < code.len
    word = code.read_u32_le(i)
    if (word & 0xFFF8001F) == 0x3600000A  # TBZ w10, #0
      dest = i + (((word >> 5) & 16383) * 4)
      after_tests = i + 4 + 4 * 8
      raise "wrong default placement for [chip]" if (dest > after_tests) != moved
      if moved
        miss = code.read_u32_le(after_tests)
        raise "alias bypassed default" if (miss & 0xFC000000) != 0x14000000 || after_tests + (miss & 0x3FFFFFF) * 4 != dest
      return
    i += 4
  raise "missing sparse guard for [chip]"

check_sparse_layout("apple-m3", true)
check_sparse_layout("apple-m5", false)

# The miss falls through into the latch on M3. Test all four hits,
# signed keys with the same low bits, the entry guard and repeat trips.
-> check_sparse_latch(chip, moved)
  parsed = optimized_function("define i64 @sparse_latch")
  cfg = CinderOptConfig.new(3)
  cfg.mcpu = chip
  raise "bad sparse target" unless cfg.bind_target("arm64", false)
  cc = LLA64FuncCompiler.new(parsed.fn_ir, parsed.mod_info, true, cfg)
  code = cc.compile().buf
  hit = -1
  pos = 0
  while pos < code.len
    word = code.read_u32_le(pos)
    if (word & 0xFFF8001F) == 0x3700000A
      hit = pos + (((word >> 5) & 16383) * 4)
      raise "miss must materialize the default" if (code.read_u32_le(pos + 4) & 0xFFFFFFE0) != 0xD2800260
    pos += 4
  raise "wrong sparse latch layout for [chip]" if (hit >= 0) != moved
  raise "misaligned sparse comparisons" if moved && hit % 16 != 0
  return nil if cinder_host_arch() != "arm64"
  run = cinder_jit_emit_buf(code)
  raise "could not load sparse loop" if run == 0
  seed = -128
  while seed <= 192
    x = seed
    n = 0
    while n <= 6
      raise "bad sparse recurrence [chip] [seed] [n]" if cinder_raw_call2(run, seed, n) != x
      x += x == 0 ? 17 : (x == 17 ? 24 : (x == 41 ? 22 : (x == 63 ? 65535 : 19)))
      n += 1
    seed += 1

check_sparse_latch("apple-m3", true)
check_sparse_latch("apple-m5", false)

-> check_byte_fill(chip, grouped, disabled = false)
  parsed = optimized_function("define i64 @strided_bytes")
  cfg = CinderOptConfig.new(3)
  cfg.mcpu = chip
  raise "bad byte fill target" unless cfg.bind_target("arm64", false)
  cfg.disable_pass("unroll-loops") if disabled
  code = LLA64FuncCompiler.new(parsed.fn_ir, parsed.mod_info, true, cfg).compile().buf
  stores = 0
  pos = 0
  while pos < code.len
    stores += 1 if (code.read_u32_le(pos) & 0xFFE0FC00) == 0x38206800
    pos += 4
  raise "unexpected strided store group for [chip]" if (stores == 9) != grouped
  return nil if cinder_host_arch() != "arm64"
  run = cinder_jit_emit_buf(code)
  raise "could not load byte fill" if run == 0
  raise "empty byte fill" if cinder_raw_call5(run, 0, 6, 5, 2, 9) != 6
  # Leave canaries on both sides and compare every gap. A very
  # large stride has a valid first store and an outsize final index.
  [1, 2, 3, 7, 0x4000000000000000].each ->(step)
    [0, 1, 7, 8, 9, 15, 16, 17, 24].each ->(trips)
      first = step == 2 ? -1 : 3
      limit = step > 7 ? 8 : first + trips * step
      limit -= 1 if step == 3 && trips > 0
      buf = ByteBuf.new()
      i = 0
      while i < 192
        buf.put_u8(39)
        i += 1
      stop = cinder_raw_call5(run, buf.raw_ptr() + 4, first, limit, step, 219)
      expected = first
      i = -4
      while i < 188
        hit = i == expected && i < limit
        raise "byte fill [chip] [trips] [step] at [i]" if buf.read_u8(i + 4) != (hit ? 219 : 39)
        expected += step if hit
        i += 1
      raise "lost byte fill overshoot" if stop != expected

check_byte_fill("apple-m3", true)
check_byte_fill("apple-m3", false, true)
check_byte_fill("apple-m5", false)

tree = optimized_function("define internal i64 @fold_tree").compile().buf
calls = 0
i = 0
while i < tree.len
  calls += 1 if (tree.read_u32_le(i) & 0xFC000000) == 0x94000000
  i += 4
raise "expected one recursive call" if calls != 1

# The unused recurrence must disappear even though its PHI and update
# use one another. A volatile load feeding it is still observable.
-> check_dead_cycle
  cc = optimized_function("define i64 @guarded_read")
  phis = 0
  reads = 0
  cc.fn_ir.blocks.each ->(blk)
    phis += blk.phis.size()
    blk.insts.each ->(ins)
      reads += 1 if ins.op == :load && ins.guarded_access?()
  raise "dead recurrence or lost volatile read" unless phis == 1 && reads == 1

-> check_probe(cpu, macho, features, simd, expected)
  cfg = CinderOptConfig.new(3)
  cfg.mcpu = cpu
  cfg.mattr = features
  cfg.disable_pass("simd") unless simd
  raise "bad target" unless cfg.bind_target("arm64", false)
  parsed = optimized_function("define i64 @guarded_read")
  parsed.mod_info.native_calls = {}
  cc = LLA64FuncCompiler.new(parsed.fn_ir, parsed.mod_info, macho, cfg)
  raise "probe schedule for [cpu]" if cc.integer_probe() != expected
  cc.emit_hash_index_i64("fallback", false)
  raise "bad probe branches" unless cc.a.patch_fixups()
  code = cc.a.buf
  shrn = false
  pos = 0
  while pos < code.len
    shrn = true if code.read_u32_le(pos) == 0x0F0C8421
    pos += 4
  raise "wrong SIMD instructions for [cpu]" if shrn == (expected == :scalar)

check_dead_cycle()
check_probe("apple-m3", true, "", true, :m3)
check_probe("apple-m3", false, "", true, :neon)
check_probe("apple-m5", true, "", true, :neon)
check_probe("apple-m3", true, "-neon", true, :scalar)
check_probe("generic", false, "", false, :scalar)

# Carry must cross the rescheduled loads, the post-indexed first
# group and the second group at a negative offset.
-> check_add_schedule(interleave)
  a = CinderA64.new()
  a.mov_r(R_X5, R_X0)
  a.cmn_r(R_XZR, R_XZR)
  lla64_add_four(a, 0, 64, interleave)
  lla64_add_four(a, -32, 0, interleave)
  a.adc_x(R_X0, R_XZR, R_XZR)
  a.ret()
  entry = cinder_jit_emit_buf(a.buf)
  raise "could not load carry test" if entry == 0
  lhs = ByteBuf.new()
  rhs = ByteBuf.new()
  result = ByteBuf.new()
  i = 0
  while i < 8
    lhs.put_u64_le(-1)
    rhs.put_u64_le(i == 0 ? 1 : 0)
    result.put_u64_le(42)
    i += 1
  carry = cinder_raw_call3(entry, result.raw_ptr(), lhs.raw_ptr(), rhs.raw_ptr())
  raise "missing final carry" if carry != 1
  i = 0
  while i < 64
    raise "carry lost at offset [i]" if result.read_u64_le(i) != 0
    i += 8

if cinder_host_arch() == "arm64"
  check_add_schedule(false)
  check_add_schedule(true)

<< "Cinder ARM64 scalar peephole checks passed"

# Consecutive alternatives need one materialization and a CSINC.
[4, -3, 65536].each ->(low)
  [false, true].each ->(reverse)
    a = reverse ? low + 1 : low
    b = reverse ? low : low + 1
    ir = "define i64 @choice(i64 %n) {\n  %t = icmp eq i64 %n, 0\n  %r = select i1 %t, i64 [a], i64 [b]\n  ret i64 %r\n}\n"
    code = compile_edges(ir)
    i = 0
    while i < code.len && (code.read_u32_le(i) & 0xFFE00C00) != 0x9A800400
      i += 4
    raise "expected csinc" if i == code.len
    if cinder_host_arch() == "arm64"
      addr = cinder_jit_emit_buf(code)
      if addr == 0 || cinder_raw_call2(addr, 0, 0) != a || cinder_raw_call2(addr, 1, 0) != b
        raise "consecutive alternatives"
<< "ARM64 adjacent select passed"

# The condition can be unrelated to the magnitude.
choose_sign = <<~LLVM
  define i64 @signed(i64 %x, i64 %flag) {
    %negative = sub i64 0, %x
    %sign = icmp ne i64 %flag, 0
    %r = select i1 %sign, i64 %negative, i64 %x
    ret i64 %r
  }
LLVM
[false, true].each ->(rev)
  ir = rev ? choose_sign.gsub("%negative, i64 %x", "%x, i64 %negative") : choose_sign
  code = compile_edges(ir)
  i = 0
  while i < code.len && (code.read_u32_le(i) & 0xFFE00C00) != 0xDA800400
    i += 4
  raise "expected cneg" if i == code.len
  if cinder_host_arch() == "arm64"
    addr = cinder_jit_emit_buf(code)
    want = rev ? -33 : 33
    if addr == 0 || cinder_raw_call2(addr, 33, 0) != want || cinder_raw_call2(addr, 33, 1) != -want
      raise "independent sign"
<< "ARM64 conditional negate passed"
