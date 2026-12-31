# spec: compiled -- native runtime import and use-count checks
use ../lib/cinder

-> integer_escape_test(name, release, escape, local)
  ir = <<~LLVM
    declare i64 @w_to_i64(i64)
    declare void @w_value_free(i64)
    define i64 @roundtrip(i64 %x) {
    entry:
      %b = call i64 @BOX(i64 %x)
      %v = call i64 @w_to_i64(i64 %b)
      DROP
      ret i64 %v
    }
  LLVM
  ir = ir.gsub("BOX", name).gsub("DROP", release ? "call void @w_value_free(i64 %b)" : "")
  ir = ir.gsub("ret i64 %v", "br label %exit\nexit:\n  %res = phi i64 \[ %b, %entry \]\n  ret i64 %res") if escape
  ir += local ? "\ndefine i64 @[name](i64 %x) {\nentry:\n  ret i64 %x\n}\n" : "\ndeclare i64 @[name](i64)\n"
  if !escape && !local
    obj = cinder_compile_ll_a64(ir, true, CinderOptConfig.new(3), true)
    [name, "w_to_i64", "w_value_free"].each ->(sym)
      raise "emitted call to [sym]" if obj.sym_map[macho_mangle(sym)] != nil
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ctx = LLInlineContext.new(ir, src, info, CinderOptConfig.new(3))
  ll_elide_integer_boxes(func, lla64_native_calls(ctx))
  body = func.blocks[0].insts
  if escape || local
    raise "unsafe box removal" if body[0].op != :call
  else
    raise "roundtrip survived" if body.size() != 2 || body[0].op != :copy || body[0].v0 != func.val_map["x"] || body[1].v0 != body[0].dst

["w_int", "w_u64", "w_rt_bigint_from_u64"].each ->(name)
  [false, true].each ->(release)
    integer_escape_test(name, release, false, false)
    integer_escape_test(name, release, true, false)
    integer_escape_test(name, release, false, true)
<< "PASS native integer escape analysis"
