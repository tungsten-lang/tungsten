# spec: compiled -- inspect optimized CFG and execute ARM64 code
use ../lib/cinder

-> interval_code(low, high, outside, distinct)
  lo = outside ? "slt" : "sge"
  hi = outside ? "sgt" : "sle"
  first = outside ? "label %out, label %upper" : "label %upper, label %out"
  second = outside ? "label %out, label %in" : "label %in, label %out"
  miss = distinct ? "%reason = phi i64 \[ 1, %entry ], \[ 2, %upper ]\n  ret i64 %reason" : "ret i64 1"
  ir = "define i64 @check(i64 %x, i64 %y) {\nentry:\n"
  ir += "  %l = icmp [lo] i64 %x, [low]\n  br i1 %l, [first]\nupper:\n"
  ir += "  %h = icmp [hi] i64 %x, [high]\n  br i1 %h, [second]\n"
  ir += "in:\n  ret i64 0\nout:\n  [miss]\n}\n"
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  f = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  cfg = CinderOptConfig.new(3)
  ll_opt_function(f, nil, cfg)
  found = false
  f.blocks.each ->(block)
    block.insts.each ->(ins)
      found = true if ins.op == :icmp && (ins.pred == :ugt || ins.pred == :ule)
  raise "interval guard [low] [high]" if !distinct && !found
  if cinder_host_arch() == "arm64"
    addr = cinder_jit_emit_buf(LLA64FuncCompiler.new(f, info, true, cfg).compile().buf)
    raise "interval code" if addr == 0
    [low - 1, low, high, high + 1, -9223372036854775808, 9223372036854775807, 0].each ->(value)
      want = value < low ? 1 : (value <= high ? 0 : (distinct ? 2 : 1))
      raise "interval [low] [high] for [value]" if cinder_raw_call2(addr, value ## i64, 0) != want

interval_code(0, 9, true, false)
interval_code(48, 57, true, false)
interval_code(-128, 127, true, false)
interval_code(-128, 126, true, false)
interval_code(-140737488355328, 140737488355327, false, false)
interval_code(-8, 2, false, true)
<< "Signed interval checks passed"
