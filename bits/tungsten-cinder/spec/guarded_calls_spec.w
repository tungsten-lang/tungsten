# spec: compiled -- guarded indirect calls and mixed incoming edges
use ../lib/cinder

GUARDED_IR = <<~LLVM
  define i64 @invoke(ptr %fn, i64 %x) {
  entry:
    %ok = icmp eq ptr %fn, @known
    br i1 %ok, label %hit, label %miss
  hit:
    %a = call i64 %fn(i64 %x)
    ret i64 %a
  miss:
    %b = call i64 %fn(i64 %x)
    ret i64 %b
  }
  define internal i64 @known(i64 %x) {
  entry:
    %v = add i64 %x, 7
    ret i64 %v
  }
LLVM

-> check_guarded(ir, wanted)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  ptr = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  f = ll_parse_function(ir, ptr, info, info.fn_spans[0], false)
  cfg = CinderOptConfig.new(3)
  ll_pass_inline(f, LLInlineContext.new(ir, ptr, info, cfg), cfg)
  f.blocks.each ->(b)
    ins = b.insts[0]
    if b.name == wanted
      raise "missed guarded inlining" if ins.op != :add
    elsif b.name == "miss" || b.name == "hit"
      raise "lost indirect fallback" if ins.op != :call || ins.k0 != LLOP_VAL

check_guarded(GUARDED_IR, "hit")
check_guarded(GUARDED_IR.gsub("eq ptr %fn, @known", "ne ptr @known, %fn"), "miss")
check_guarded(GUARDED_IR.gsub("ret i64 %b", "br label %hit"), "")
check_guarded(GUARDED_IR.gsub("define internal", "define"), "")
check_guarded(GUARDED_IR.gsub("known(i64 %x)", "known(i32 %x)").gsub("add i64 %x, 7", "zext i32 %x to i64"), "")
<< "PASS guarded devirtualization"
