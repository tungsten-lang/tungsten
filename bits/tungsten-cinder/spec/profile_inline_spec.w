# spec: compiled -- exercise module-local LLVM entry counts and actual inlining
use ../lib/cinder

-> profile_call_left?(count, n, hint = "")
  cfg = CinderOptConfig.new(3)
  cfg.apply_arg("--full-lto")
  app = "define i64 @main(i64 %x) {\n  %r = call i64 @adjust(i64 %x)\n  ret i64 %r\n}\n"
  callee = "define i64 @adjust(i64 %v0) [hint] !prof !1 {\n"
  i = 0
  while i < n
    callee += "  %v" + (i + 1).to_s() + " = xor i64 %v[i], [i]\n"
    i += 1
  callee += "  ret i64 %v[n]\n}\n!1 = !{!\"function_entry_count\", i64 [count]}\n"
  # The other module reuses !1.
  ir = cinder_lto_merge_modules([app + "!1 = !{!\"function_entry_count\", i64 0}\n", callee], false, cfg)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  ptr = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  f = ll_parse_function(ir, ptr, info, info.fn_spans[0], false)
  ll_pass_inline(f, LLInlineContext.new(ir, ptr, info, cfg), cfg)
  f.blocks[0].insts[0].op == :call

raise "default cost changed" if profile_call_left?(2, 20) || !profile_call_left?(2, 140)
raise "inlined cold callee" if !profile_call_left?(0, 20)
raise "missed hot body" if profile_call_left?(10000, 140)
raise "ignored noinline" if !profile_call_left?(10000, 20, "noinline")
raise "ignored alwaysinline" if profile_call_left?(0, 20, "alwaysinline")
raise "malformed count" if profile_call_left?(-1, 20)
<< "PASS profiled inlining"
