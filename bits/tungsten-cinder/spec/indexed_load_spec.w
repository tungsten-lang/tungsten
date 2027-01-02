# spec: compiled -- check ARM64 addressing and the order of guarded loads
use ../lib/cinder

INDEXED_IR = <<~LLVM
  define i64 @sum(ptr %a, ptr %b, i64 %i) {
  entry:
    %pa = getelementptr i64, ptr %a, i64 %i
    %pb = getelementptr i64, ptr %b, i64 %i
    %x = load i64, ptr %pa, align 8
    %y = load i64, ptr %pb, align 8
    %out = add i64 %x, %y
    ret i64 %out
  }
LLVM

-> check_load_order(ir, fold)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_fold_memory(func)
  ops = func.blocks[0].insts
  x = fold ? 1 : 2
  if ops[x].op != :load || ops[x].v0 != func.val_map["pa"] || ops[3].op != :load || ops[3].v0 != func.val_map["pb"]
    raise "unexpected order of indexed loads"
  if ops[fold ? 2 : 1].dst != func.val_map["pb"]
    raise "unexpected position of second address"

check_load_order(INDEXED_IR, true)
check_load_order(INDEXED_IR.gsub("load i64, ptr %pa", "load volatile i64, ptr %pa"), false)
check_load_order(INDEXED_IR.gsub("load i64, ptr %pb, align", "load atomic i64, ptr %pb acquire, align"), false)
shared = INDEXED_IR.gsub("%out = add i64 %x, %y", "%again = load i64, ptr %pb\n  %out = add i64 %x, %again")
check_load_order(shared, false)

code = cinder_compile_ll_a64(INDEXED_IR, true, CinderOptConfig.new(3)).text
i = 0
loads = 0
while i + 4 <= code.len
  loads += 1 if (code.read_u32_le(i) & 0xFFE0FC00) == 0xF8607800
  i += 4
raise "expected two scaled ARM64 loads" unless loads == 2
<< "Cinder indexed load checks passed"

scan = <<~LLVM
  define i64 @scan(ptr %a, i64 %n) {
  entry:
    br label %test
  test:
    %i = phi i64 [ 0, %entry ], [ %next, %body ]
    %acc = phi i64 [ 0, %entry ], [ %plus, %body ]
    %check = icmp slt i64 %i, %n
    br i1 %check, label %body, label %done
  body:
    %off = shl i64 %i, 3
    %p = getelementptr i8, ptr %a, i64 %off
    %v = load i64, ptr %p
    %plus = add i64 %v, %acc
    %next = add i64 %i, 1
    br label %test
  done:
    ret i64 %acc
  }
LLVM
[scan, scan.gsub("load i64", "load volatile i64"), scan.gsub("%v, %acc", "%v, %n")].each ->(ir)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  f = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  cfg = CinderOptConfig.new(3)
  cfg.frame_pointers = true
  a = LLA64FuncCompiler.new(f, info, true, cfg).compile()
  j = 0
  found = false
  while j < a.buf.len
    found = true if (a.buf.read_u32_le(j) & 0xFFFFFC00) == 0xF8408400
    j += 4
  raise "post-index guard" if found != (ir == scan)
  if cinder_host_arch() == "arm64"
    p = cinder_jit_emit_buf(a.buf)
    raise "JIT" if p == 0
    data = ByteBuf.new()
    data.put_u64_le(11)
    data.put_u64_le(25)
    raise "zero trips" if cinder_raw_call2(p, 0, 0) != 0 || cinder_raw_call2(p, 0, -1) != 0
    raise "advance" if cinder_raw_call2(p, data.raw_ptr(), 2) != (ir.index("%v, %n") == nil ? 36 : 27)
<< "PASS post-index and countdown"
