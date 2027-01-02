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

# Both sites share the same cached body. Only passing zero makes the
# expensive arm unreachable, even if the zero site is optimized first.
ir = <<~LLVM
  define internal i64 @skip(i64 %x) {
    %r = call i64 @optional(i64 %x, i64 0)
    ret i64 %r
  }
  define internal i64 @keep(i64 %x) {
    %r = call i64 @optional(i64 %x, i64 1)
    ret i64 %r
  }
  define internal i64 @optional(i64 %v0, i64 %out) {
    %test = icmp eq i64 %out, 0
    br i1 %test, label %simple, label %extra
  simple:
    ret i64 %v0
  extra:

LLVM
i = 0
while i < 140
  ir += "  %v" + (i + 1).to_s() + " = add i64 %v[i], 1\n"
  i += 1
ir += "  ret i64 %v140\n}\n"
cfg = CinderOptConfig.new(3)
info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
ptr = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
ctx = LLInlineContext.new(ir, ptr, info, cfg)
ll_build_ipa_summaries(ir, ptr, info, ctx, cfg)
[0, 1].each ->(idx)
  f = ll_parse_function(ir, ptr, info, info.fn_spans[idx], false)
  ll_pass_inline(f, ctx, cfg)
  raise "constant arm [idx]" if (f.blocks[0].insts[0].op == :call) != (idx == 1)
<< "PASS conditional inline cost"
