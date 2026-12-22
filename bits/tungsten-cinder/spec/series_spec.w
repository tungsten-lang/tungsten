# spec: compiled -- Cinder's JIT calls use inline LLVM.
use ../lib/cinder

# Both PHIs are observable. Reverse the order of one PHI's inputs.
SERIES_IR = <<~LLVM
define i64 @sum(i64 %n, i64 %seed, i64 %a) {
entry:
  br label %head
head:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %x = phi i64 [ %value, %body ], [ %seed, %entry ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %exit
body:
  %sq = mul i64 %i, %i
  %prod = mul i64 %a, %sq
  %offset = add i64 %i, 7
  %delta = sub i64 %prod, %offset
  %value = add i64 %x, %delta
  %next = add i64 %i, 1
  br label %head
exit:
  %result = xor i64 %i, %x
  ret i64 %result
}
LLVM

-> check_series_shape(src, expected)
  info = ll_scan_module_and_emit_globals(src, MachO64Writer.new(), true)
  ptr = cinder_heap_str_ptr(wvalue_bits(src) ## i64)
  ir = ll_parse_function(src, ptr, info, info.fn_spans[0], false)
  count = ir.n_vals
  ll_reduce_counted_loops(ir, CinderOptConfig.new(3), info)
  if expected
    if ir.blocks.size() != 1 || !ir.blocks[0].phis.empty?()
      raise "series should have no loop"
  elsif ir.blocks.size() != 4 || ir.n_vals != count
    raise "unsupported series was rewritten"

simple = SERIES_IR.split("body:\n")[0] + "body:\n  %value = add i64 %x, %i\n  %next = add i64 %i, 1\n  br label %head\nexit:" + SERIES_IR.split("exit:")[1]
cubic = SERIES_IR.gsub("%a, %sq", "%i, %sq")
[ SERIES_IR, cubic, simple, simple.gsub("%x, %i", "%x, 9"), simple.gsub("add i64 %x, %i", "sub i64 %x, %i"),
  SERIES_IR.gsub("slt", "ult"), SERIES_IR.gsub("%i, %n", "%i, 1024"),
  SERIES_IR.gsub("mul i64 %a, %sq", "shl i64 %sq, 2") ].each ->(src)
  check_series_shape(src, true)

# Varying bounds, unsupported products, other uses of the accumulator,
# non-unit strides, side effects and an observable comparison must survive.
[ SERIES_IR.gsub("%i, %n", "%i, %x"), SERIES_IR.gsub("%a, %sq", "%sq, %sq"),
  SERIES_IR.gsub("%a, %sq", "%x, %sq"), SERIES_IR.gsub("add i64 %i, 1", "add i64 %i, 2"),
  SERIES_IR.gsub("%next = add", "store volatile i64 %value, ptr null\n  %next = add"),
  SERIES_IR.gsub("ret i64 %result", "%flag = zext i1 %more to i64\n  ret i64 %flag"),
  simple.gsub("add i64 %x, %i", "sub i64 %i, %x") ].each ->(src)
  check_series_shape(src, false)

-> series_function(src, cfg)
  if cinder_host_arch() == "x86_64"
    obj = cinder_compile_ll_x64(src, cfg)
  else
    obj = cinder_compile_ll_a64(src, true, cfg)
  fp = cinder_jit_emit_buf(obj.text)
  if fp == 0
    raise "could not load series"
  fp

if cinder_host_arch() == "arm64" || cinder_host_arch() == "x86_64"
  plain = CinderOptConfig.new(3)
  plain.disable_pass("strength-reduce")
  [SERIES_IR, cubic, simple, simple.gsub("add i64 %x, %i", "sub i64 %x, %i")].each ->(src)
    fast = series_function(src, CinderOptConfig.new(3))
    slow = series_function(src, plain)
    [-15, 0, 1, 2, 3, 16, 17, 999].each ->(n)
      if cinder_raw_call3(fast, n, 9123, 23) != cinder_raw_call3(slow, n, 9123, 23)
        raise "incorrect sum for [n]"
  # The product n*(n-1) overflows here. The expected result uses exact
  # arithmetic followed by reduction to the low 64 bits and XOR with n.
  fast = series_function(SERIES_IR, CinderOptConfig.new(3))
  if cinder_raw_call3(fast, 4294967297, 9123, 23) != -6148914711279688803
    raise "series lost the high bit"
# Check the optimized IR as well as the result. These expressions must
# reach the emitter as a literal, including short loops and zero trips.
-> check_constant_result(src, expected)
  info = ll_scan_module_and_emit_globals(src, MachO64Writer.new(), true)
  ptr = cinder_heap_str_ptr(wvalue_bits(src) ## i64)
  ir = ll_parse_function(src, ptr, info, info.fn_spans[0], false)
  cfg = CinderOptConfig.new(3)
  ll_pass_const_fold(ir, cfg, info)
  ll_pass_strength_reduce(ir, cfg)
  ll_reduce_counted_loops(ir, cfg, info)
  ops = ir.blocks[0].insts
  if ir.blocks.size() != 1 || ops.size() != 1 || ops[0].op != :ret || ops[0].k0 != LLOP_IMM || ops[0].v0 != expected
    raise "failed to fold to [expected]"

fixed = simple.gsub("%i, %n", "%i, 9").gsub("%seed, %entry", "3, %entry")
check_constant_result(fixed, (3 + 36) ^ 9)
check_constant_result(fixed.gsub("%i, 9", "%i, -8"), 3)
affine = fixed.gsub("%value = add i64 %x, %i", "%prod = mul i64 %x, 17\n  %value = add i64 %prod, 3")
affine = affine.gsub("3, %entry", "9, %entry").gsub("%i, 9", "%i, 1000000000").gsub("ret i64 %result", "ret i64 %x")
check_constant_result(affine, -3488459323139158519)
check_constant_result(affine.gsub("%x, 17", "%x, 2"), -3)
check_constant_result(affine.gsub("%i, 1000000000", "%i, -1"), 9)

check_constant_result("define i64 @signed() {\nentry:\n  %a = sdiv i64 -19, 4\n  %b = srem i64 -19, 4\n  %x = add i64 %a, %b\n  ret i64 %x\n}\n", -7)
if ll_fold_divrem(:srem, LLTY_I8, 237, 4) != 253 || ll_fold_divrem(:udiv, LLTY_I64, -1, 11) != 1676976733973595601
  raise "incorrect division width or sign"
if ll_fold_divrem(:sdiv, LLTY_I32, 2147483648, -1) != nil || ll_fold_divrem(:srem, LLTY_I8, 128, 255) != nil || ll_fold_divrem(:urem, LLTY_I8, 7, 0) != nil
  raise "undefined division folded"
<< "Cinder polynomial series checks passed"
