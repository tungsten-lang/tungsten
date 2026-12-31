# spec: compiled -- verify memory forwarding and barriers at internal calls
use ../lib/cinder

-> check_leaf(body, expected, linkage = "internal")
  ir = <<~LLVM
    declare void @unknown()
    define i64 @caller(ptr %p) {
    entry:
      %a = load i64, ptr %p
      %b = call i64 @inspect(ptr %p)
      %c = load i64, ptr %p
      %d = add i64 %a, %c
      %e = add i64 %d, %b
      ret i64 %e
    }
    define LINK i64 @inspect(ptr %p) noinline {
    entry:
      BODY
      ret i64 %v
    }
  LLVM
  ir = ir.gsub("BODY", body).gsub("LINK", linkage)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  ptr = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  f = ll_parse_function(ir, ptr, info, info.fn_spans[0], false)
  ll_pass_gvn(f, true, LLInlineContext.new(ir, ptr, info, CinderOptConfig.new(3)))
  n = 0
  calls = 0
  f.blocks[0].insts.each ->(op)
    n += 1 if op.op == :load
    calls += 1 if op.op == :call
  raise "wrong memory effects for [body]" if n != expected || calls != 1

read = "%v = load i64, ptr %p"
check_leaf(read, 1)
check_leaf(read, 2, "")
check_leaf(read + "\n  store i64 0, ptr %p", 2)
check_leaf(read + "\n  call void @unknown()", 2)
check_leaf(read + "\n  fence seq_cst", 2)
check_leaf("%v = load volatile i64, ptr %p", 2)
check_leaf("%v = load atomic i64, ptr %p acquire, align 8", 2)
<< "PASS interprocedural memory checks"
