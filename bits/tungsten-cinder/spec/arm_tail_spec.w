# spec: compiled -- ARM64 prologues, short switches and external tail branches
use ../lib/cinder

-> tail_code(ir, frames = false)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  cfg = CinderOptConfig.new(3)
  cfg.frame_pointers = frames
  cfg.bind_target("arm64", false)
  f = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(f, true)
  LLA64FuncCompiler.new(f, info, true, cfg).compile()

# Resolve the sole external target locally. Retain the opcode so a
# misplaced BL or an omitted stack restore is exercised by the JIT.
-> link_tail(a, tail)
  raise "missing worker" if a.rel_off.empty?()
  a.rel_off.each ->(off)
    word = a.buf.read_u32_le(off)
    expected = tail ? 0x14000000 : 0x94000000
    raise "wrong transfer [word]" if word != expected
    a.buf.patch_u32_le(off, word | ((a.buf.len - off) >> 2))

# Keep the GEP and sext private. The fallback reads both signed lengths
# and the original pointers. The tail path needs a computed fourth arg.
guard = <<~LLVM
  declare i64 @worker(ptr, ptr, i64, i64)
  define i64 @guard(ptr %x, ptr %y) {
  entry:
    %xp = getelementptr i8, ptr %x, i64 4
    %a = load i32, ptr %xp
    %sx = sext i32 %a to i64
    %yp = getelementptr i8, ptr %y, i64 4
    %b = load i32, ptr %yp
    %sy = sext i32 %b to i64
    %equal = icmp eq i64 %sx, %sy
    br i1 %equal, label %check, label %slow
  check:
    %large = icmp sge i64 %sx, 2
    br i1 %large, label %fast, label %slow
  fast:
    %delta = xor i64 %sx, %sy
    %tag = and i64 %delta, 7
    %r = call i64 @worker(ptr %x, ptr %y, i64 %sx, i64 %tag)
    ret i64 %r
  slow:
    %left = load i32, ptr %x
    %right = load i32, ptr %y
    %p = sext i32 %left to i64
    %q = sext i32 %right to i64
    %s = sub i64 %sx, %sy
    %u = add i64 %s, %p
    %v = sub i64 %u, %q
    ret i64 %v
  }
LLVM
ordered = guard.gsub("load i32, ptr %xp", "load atomic i32, ptr %xp acquire, align 4")
swapped = guard.gsub("ptr %x, ptr %y, i64 %sx", "ptr %y, ptr %x, i64 %sx")
[guard, guard.gsub("load i32, ptr %xp", "load volatile i32, ptr %xp"), ordered, swapped].each ->(ir)
  [false, true].each ->(frames)
    a = tail_code(ir, frames)
    tail = !frames && ir == guard
    raise "wrong frame position" if (a.buf.read_u32_le(0) == 0xA9BF7BFD) == tail
    link_tail(a, tail)
    a.add_r(R_X0, R_X2, R_X3)
    a.add_i(R_X0, R_X0, 31)
    a.ret()
    if cinder_host_arch() == "arm64"
      fp = cinder_jit_emit_buf(a.buf)
      raise "guard JIT" if fp == 0
      [[4, 4], [1, 1], [2, 2], [4, 9], [-3, -3], [-8, 4]].each ->(pair)
        x = ByteBuf.new()
        y = ByteBuf.new()
        x.put_u32_le(29)
        y.put_u32_le(17)
        x.put_u32_le(pair[0])
        y.put_u32_le(pair[1])
        want = pair[0] == pair[1] && pair[0] >= 2 ? pair[0] + 31 : pair[0] - pair[1] + 12
        raise "guard [pair]" if cinder_raw_call2(fp, x.raw_ptr(), y.raw_ptr()) != want

# A sole unsigned guard accepts the high bit. A second predecessor
# into the worker must retain the ordinary frame on both edges.
single = <<~LLVM
  declare i64 @diff(i64, i64)
  define i64 @guard_one(i64 %a, i64 %b) {
  entry:
    %hit = icmp uge i64 %a, 16
    br i1 %hit, label %fast, label %slow
  fast:
    %v = call i64 @diff(i64 %a, i64 %b)
    ret i64 %v
  slow:
    ret i64 7
  }
LLVM
extra_entry = single.gsub("ret i64 7", "%more = icmp eq i64 %b, 0\n  br i1 %more, label %fast, label %miss\nmiss:\n  ret i64 7")
[single, extra_entry].each ->(ir)
  a = tail_code(ir)
  link_tail(a, ir == single)
  a.sub_r(R_X0, R_X0, R_X1)
  a.ret()
  if cinder_host_arch() == "arm64"
    fp = cinder_jit_emit_buf(a.buf)
    raise "single guard JIT" if fp == 0
    [[-1, 3], [15, 0], [15, 3], [16, 3]].each ->(values)
      x = values[0]
      y = values[1]
      hit = x < 0 || x >= 16 || (ir == extra_entry && y == 0)
      raise "single guard [values]" if cinder_raw_call2(fp, x, y) != (hit ? x - y : 7)

# A sorted switch with a hole and both signed and unsigned misses.
# The worker computes x - y. Swapping the arguments is a parallel copy.
switch_ir = <<~LLVM
  declare i64 @diff(i64, i64)
  define i64 @choose(i64 %key, i64 %v) {
  entry:
    switch i64 %key, label %miss [
      i64 2, label %two
      i64 3, label %three
      i64 4, label %four
      i64 8, label %eight
      i64 16, label %sixteen
      i64 24, label %many
    ]
  two:
    %a = call i64 @diff(i64 %key, i64 %v)
    ret i64 %a
  three:
    %b = call i64 @diff(i64 %v, i64 %key)
    ret i64 %b
  four:
    %c = call i64 @diff(i64 9, i64 %key)
    ret i64 %c
  eight:
    %d = call i64 @diff(i64 %v, i64 %v)
    ret i64 %d
  sixteen:
    %e = call i64 @diff(i64 %key, i64 7)
    ret i64 %e
  many:
    %f = call i64 @diff(i64 %v, i64 1)
    ret i64 %f
  miss:
    ret i64 -17
  }
LLVM
[6, 8].each ->(count)
  ir = switch_ir
  if count == 8
    ir = ir.gsub("i64 24, label %many", "i64 24, label %many\n    i64 25, label %many\n    i64 26, label %two")
  a = tail_code(ir)
  link_tail(a, true)
  a.sub_r(R_X0, R_X0, R_X1)
  a.ret()
  if cinder_host_arch() == "arm64"
    fp = cinder_jit_emit_buf(a.buf)
    raise "dispatcher JIT" if fp == 0
    [-4, 0, 1, 2, 3, 4, 5, 8, 11, 16, 24, 25, 26, 27, 4294967298].each ->(key)
      want = -17
      want = key - 77 if key == 2 || (count == 8 && key == 26)
      want = 74 if key == 3
      want = 5 if key == 4
      want = 0 if key == 8
      want = 9 if key == 16
      want = 76 if key == 24 || (count == 8 && key == 25)
      raise "dispatch [key]" if cinder_raw_call2(fp, key, 77) != want
# A nonterminal call needs the frame and the original link register.
link_tail(tail_code(switch_ir.gsub("ret i64 %a", "%p = add i64 %a, 3\n  ret i64 %p")), false)
<< "ARM64 guarded tail and dispatcher checks passed"

# The callee is noinline and effectful. Only a private definition with
# a proven bound can make its caller's signed i48 guard redundant.
-> range_guard(ir)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  cfg = CinderOptConfig.new(3)
  ctx = LLInlineContext.new(ir, src, info, cfg)
  ll_build_ipa_summaries(ir, src, info, ctx, cfg)
  f = ll_parse_function(ir, src, info, info.fn_spans[1], false)
  ll_fold_narrow_guards(f, ctx.return_max)
  calls = 0
  tests = 0
  f.blocks.each ->(block)
    block.insts.each ->(op)
      calls += 1 if op.op == :call
      tests += 1 if op.op == :cond_br
  raise "lost effectful call" if calls != 1
  tests

masked = <<~LLVM
  define internal i64 @masked(i64 %v, ptr %p) noinline {
  entry:
    store volatile i64 %v, ptr %p
    %m = and i64 %v, 2147483647
    ret i64 %m
  }
  define i64 @check(i64 %v, ptr %p) {
  entry:
    %x = call i64 @masked(i64 %v, ptr %p)
    %y = xor i64 %x, 37
    %l = shl i64 %y, 16
    %r = ashr i64 %l, 16
    %ok = icmp eq i64 %r, %y
    br i1 %ok, label %small, label %big
  small:
    ret i64 %y
  big:
    ret i64 -1
  }
LLVM
raise "local mask" if range_guard(masked) != 0
raise "i48 boundary" if range_guard(masked.gsub("2147483647", "140737488355327")) != 0
raise "external definition" if range_guard(masked.gsub("internal ", "")) != 1
raise "unknown return" if range_guard(masked.gsub("ret i64 %m", "ret i64 %v")) != 1
raise "wide mask" if range_guard(masked.gsub("2147483647", "140737488355328")) != 1
raise "wide XOR" if range_guard(masked.gsub(", 37", ", 140737488355328")) != 1
<< "Cinder return bounds passed"

# A local partial that feeds the call as well as the addition after
# it must survive even when the callee overwrites the argument bank.
local_ir = <<~LLVM
  declare i64 @clobber(i64)
  define i64 @local(i64 %n, i64 %seed) {
  entry:
    br label %loop
  loop:
    %i = phi i64 [ 0, %entry ], [ %next, %body ]
    %sum = phi i64 [ %seed, %entry ], [ %updated, %body ]
    %more = icmp ult i64 %i, %n
    br i1 %more, label %body, label %done
  body:
    %partial = add i64 %sum, 3
    %encoded = add i64 %partial, 1
    %delta = call i64 @clobber(i64 %encoded)
    %updated = add i64 %partial, %delta
    %next = add i64 %i, 1
    br label %loop
  done:
    ret i64 %sum
  }
LLVM
info = ll_scan_module_and_emit_globals(local_ir, MachO64Writer.new(), true)
src = cinder_heap_str_ptr(wvalue_bits(local_ir) ## i64)
f = ll_parse_function(local_ir, src, info, info.fn_spans[0], false)
ll_assign_stack_slots(f, true)
cc = LLA64FuncCompiler.new(f, info, true, CinderOptConfig.new(3))
a = cc.compile()
partial = f.blocks[2].insts[0].dst
home = cc.slot_reg_g[f.val_slot[partial]]
raise "partial not preserved [home]" if home == nil || home < R_X19
link_tail(a, false)
r = R_X1
while r <= R_X17
  a.mov_imm64(r, 1234)
  r += 1
a.ret()
if cinder_host_arch() == "arm64"
  fp = cinder_jit_emit_buf(a.buf)
  raise "partial JIT" if fp == 0
  [0, 1, 2, 17].each ->(n)
    raise "partial [n]" if cinder_raw_call2(fp, n, 4) != (11 << n) - 7

# Unsigned comparison after a signed or unsigned equality guard can
# consume the same flags. An extra path must still set its own flags.
ordered = <<~LLVM
  define i64 @order(i64 %x, i64 %y) {
  entry:
    %neq = icmp ne i64 %x, %y
    br i1 %neq, label %compare, label %equal
  compare:
    %gt = icmp ugt i64 %x, %y
    %value = select i1 %gt, i64 1, i64 -1
    ret i64 %value
  equal:
    ret i64 0
  }
LLVM
[false, true].each ->(extra)
  ir = ordered
  if extra
    ir = ordered.gsub("entry:", "entry:\n  %zero = icmp eq i64 %y, 0\n  br i1 %zero, label %compare, label %start\nstart:")
  a = tail_code(ir)
  compares = 0
  i = 0
  while i < a.buf.len
    compares += 1 if (a.buf.read_u32_le(i) & 0xFFE0FC1F) == 0xEB00001F
    i += 4
  raise "flags [extra] [compares]" if compares != (extra ? 2 : 1)
  if cinder_host_arch() == "arm64"
    fp = cinder_jit_emit_buf(a.buf)
    raise "order JIT" if fp == 0
    [[1, 2, -1], [-1, 1, 1], [2, 2, 0], [3, 0, 1], [0, 0, extra ? -1 : 0]].each ->(v)
      raise "order [extra] [v]" if cinder_raw_call2(fp, v[0], v[1]) != v[2]
<< "ARM64 live partial and comparison checks passed"

# A literal shift may be an overloaded collection append. Follow only
# inline integer words and the checked range of the wide shift helper.
seed_ir = <<~LLVM
  @__static_slab = private constant [4 x i8] c"\00\00\00\00"
  declare void @w_slab_init_static(ptr, i32)
  declare void @w_int_result_seal(i64, i64, i64)
  declare i64 @w_bit_shl(i64, i64)
  declare i64 @w_int(i64)
  declare i64 @w_bigint_add_mut(i64, i64)
  define i64 @seed(i64 %n) {
  entry:
    call void @w_slab_init_static(ptr @__static_slab, i32 0)
    %wide = call i64 @w_bit_shl(i64 u0xfffa000000000001, i64 u0xfffa000000001000)
    %partial = call i64 @w_int(i64 %n)
    %sum = call i64 @w_bigint_add_mut(i64 %wide, i64 %partial)
    call void @w_int_result_seal(i64 %n, i64 %sum, i64 %sum)
    ret i64 %sum
  }
LLVM
bad = seed_ir.gsub("fffa000000000001", "fffc000000000001")
short = seed_ir.gsub("fffa000000001000", "fffa00000000003f")
huge = seed_ir.gsub("fffa000000001000", "fffa002000000000")
unknown = seed_ir.gsub("i64 %partial)", "i64 %n)")
[seed_ir, bad, short, huge, unknown].each ->(ir)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  f = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_pass_const_fold(f, CinderOptConfig.new(3), info)
  seals = 0
  f.blocks[0].insts.each ->(ins)
    seals += 1 if ins.op == :call && info.sym_list[ins.v0] == "w_int_result_seal"
  raise "integer shift ownership" if seals != (ir == seed_ir ? 0 : 1)
<< "Cinder wide seed ownership checks passed"

# Check both a direct payload and one modified on its way out. A
# second consumer still needs the unmodified high bits of the result.
packed_ir = <<~LLVM
  declare i64 @identity(i64)
  define i64 @pack(i64 %v) {
  entry:
    %r = call i64 @identity(i64 %v)
    %x = xor i64 %r, 37
    %low = and i64 %x, 281474976710655
    %tagged = or i64 %low, 281474976710656
    br label %exit
  exit:
    ret i64 %tagged
  }
LLVM
direct = packed_ir.gsub("  %x = xor i64 %r, 37", "").gsub("%x,", "%r,")
shared = packed_ir.gsub("ret i64 %tagged", "%both = xor i64 %tagged, %r\n  ret i64 %both")
[direct, packed_ir, shared].each ->(ir)
  a = tail_code(ir)
  link_tail(a, false)
  if ir == direct
    word = a.buf.read_u32_le(a.rel_off[0] + 4)
    raise "tag outside result register" if word != 0xF2E00020
  a.ret()
  if cinder_host_arch() == "arm64"
    fp = cinder_jit_emit_buf(a.buf)
    raise "packed JIT" if fp == 0
    [-1, 0, 31, 123456789, 562949953421313].each ->(v)
      value = ir == direct ? v : (v ^ 37)
      want = (value & 281474976710655) | 281474976710656
      want = want ^ v if ir == shared
      raise "packed [v]" if cinder_raw_call2(fp, v, 0) != want
<< "ARM64 tagged return checks passed"

# Jump threading after removing a seal must leave a conditional when
# the two edges select different values or the arm has a side effect.
empty_arm = <<~LLVM
  define i64 @test(i1 %cond, ptr %p) {
  entry:
    br i1 %cond, label %arm, label %exit
  arm:
    br label %exit
  exit:
    ret i64 4
  }
LLVM
with_phi = empty_arm.gsub("ret i64 4", "%value = phi i64 \[ 4, %entry ], \[ 5, %arm ]\n  ret i64 %value")
with_effect = empty_arm.gsub("arm:\n", "arm:\n  store volatile i64 1, ptr %p\n")
[empty_arm, with_phi, with_effect].each ->(ir)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  f = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_pass_jump_threading(f, true)
  raise "empty arm" if (f.blocks[0].insts.last().op == :cond_br) == (ir == empty_arm)
<< "Cinder empty guard checks passed"

# A two-call wrapper can put the first call's result in x0, then
# restore live inputs directly to x1 and x2 even in reverse order.
prefixed = <<~LLVM
  declare i64 @make()
  declare i64 @consume(i64, i64, i64)
  define i64 @forward(i64 %left, i64 %right) {
  entry:
    %made = call i64 @make()
    %out = call i64 @consume(i64 %made, i64 %right, i64 %left)
    ret i64 %out
  }
LLVM
[false, true].each ->(one)
  ir = prefixed
  if one
    ir = prefixed.gsub("i64, i64, i64", "i64, i64").gsub(", i64 %left)", ")")
  a = tail_code(ir)
  raise "two targets needed" if a.rel_off.size() != 2
  first = a.rel_off[0]
  second = a.rel_off[1]
  raise "wrong first call" if a.buf.read_u32_le(first) != 0x94000000
  raise "unnecessary second call" if a.buf.read_u32_le(second) != 0x14000000
  a.buf.patch_u32_le(first, 0x94000000 | ((a.buf.len - first) >> 2))
  a.mov_imm64(R_X0, 17)
  a.mov_imm64(R_X1, 98)
  a.mov_imm64(R_X2, 99)
  a.ret()
  a.buf.patch_u32_le(second, 0x14000000 | ((a.buf.len - second) >> 2))
  a.add_r(R_X0, R_X0, R_X1)
  a.sub_r(R_X0, R_X0, R_X2) if !one
  a.ret()
  if cinder_host_arch() == "arm64"
    fp = cinder_jit_emit_buf(a.buf)
    raise "forward JIT" if fp == 0
    raise "forward [one]" if cinder_raw_call2(fp, 5, 39) != (one ? 56 : 51)
  framed = tail_code(ir, true)
  raise "forced frame" if framed.buf.read_u32_le(framed.rel_off[1]) != 0x94000000
<< "ARM64 prefixed tail calls passed"

# A length still live on the slow edge can occupy x8. Guard temporaries
# start at x9 and the incoming words use x0 and x1. Verify the exact
# boundary independently of the allocator's current tie-breaking.
-> tail_home(guard, reg)
  info = ll_scan_module_and_emit_globals(guard, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(guard) ## i64)
  cfg = CinderOptConfig.new(3)
  cfg.bind_target("arm64", false)
  func = ll_parse_function(guard, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  fc = LLA64FuncCompiler.new(func, info, true, cfg)
  fc.compute_layout()
  fc.slot_reg_g[func.val_slot[func.val_map["sx"]]] = reg
  fc.guarded_tail_prefix()

raise "x8 blocks scalar tail" if tail_home(guard, R_X8) == nil
raise "guard scratch collision" if tail_home(guard, R_X9) != nil
raise "incoming argument collision" if tail_home(guard, R_X1) != nil

# The back edge carries two values. On exit the worker needs the
# original x0 after computing its first argument and returns via a PHI.
tail_loop = <<~LLVM
  declare i64 @worker(i64, i64)
  define i64 @walk(i64 %n, i64 %v) {
  entry:
    %zero = icmp eq i64 %n, 0
    br i1 %zero, label %done, label %loop
  loop:
    %i = phi i64 [ %n, %entry ], [ %next, %loop ]
    %total = phi i64 [ %v, %entry ], [ %sum, %loop ]
    %sum = add i64 %total, %i
    %next = sub i64 %i, 1
    %more = icmp ne i64 %next, 0
    br i1 %more, label %loop, label %exit
  exit:
    %x = add i64 %sum, 11
    %y = call i64 @worker(i64 %x, i64 %n)
    br label %done
  done:
    %out = phi i64 [ %v, %entry ], [ %y, %exit ]
    ret i64 %out
  }
LLVM
[true, false].each ->(frames)
  a = tail_code(tail_loop, frames)
  link_tail(a, !frames)
  a.sub_r(R_X0, R_X0, R_X1)
  a.ret()
  if cinder_host_arch() == "arm64"
    fp = cinder_jit_emit_buf(a.buf)
    raise "loop JIT" if fp == 0
    [0, 1, 10, 20].each ->(n)
      want = n == 0 ? 13 : 24 + n * (n - 1) / 2
      raise "loop exit [n]" if cinder_raw_call2(fp, n, 13) != want
<< "ARM64 terminal join loop passed"

# A frame needed for the main body may still be restored before a
# terminal jump. A live stack object or explicit frame policy forbids it.
framed = tail_loop.gsub("i64 %n, i64 %v", "i64 %n, i64 %v, ptr %save").gsub("entry:\n", "entry:\n  store volatile i64 %n, ptr %save\n")
stacked = tail_loop.gsub("entry:\n", "entry:\n  %save = alloca i64\n  store volatile i64 %n, ptr %save\n")
[framed, stacked].each ->(ir)
  a = tail_code(ir)
  raise "missing frame" if a.buf.read_u32_le(0) != 0xA9BF7BFD
  link_tail(a, ir == framed)
  if ir == framed
    off = a.rel_off[0]
    raise "missing frame restore" if a.buf.read_u32_le(off - 4) != 0xA8C17BFD
<< "ARM64 framed sibling exits passed"

# A byte cursor advances in chunks. The condition is on the wrapped
# difference, including when limit - cursor crosses the signed boundary.
chunks = <<~LLVM
  define i64 @chunks(i64 %limit, i64 %start) {
  entry:
    br label %head
  head:
    %p = phi i64 [ %start, %entry ], [ %next, %body ]
    %remaining = sub i64 %limit, %p
    %more = icmp sge i64 %remaining, 8
    br i1 %more, label %body, label %exit
  body:
    %next = add i64 %p, 8
    br label %head
  exit:
    ret i64 %p
  }
LLVM
rotated = tail_code(chunks).buf
i = 0
back = false
while i < rotated.len
  back = true if (rotated.read_u32_le(i) & 0xFF800010) == 0x54800000
  i += 4
raise "no conditional chunk backedge" unless back
if cinder_host_arch() == "arm64"
  fp = cinder_jit_emit_buf(rotated)
  raise "rotation JIT" if fp == 0
  [0, 19, 0x7FFF_FFFF_FFFF_FFFC].each ->(base)
    [0, 1, 7, 8, 9, 15, 16, 17, 129].each ->(n)
      start = base ## i64
      stop = start + (n ## i64)
      want = start + ((n ## i64) & -8)
      raise "rotated guard [n]" if cinder_raw_call2(fp, stop, start) != want
<< "ARM64 remaining-length rotation passed"
