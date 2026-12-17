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
