# spec: compiled -- inspect the native ARM64 code for a Mach-O TLS lookup
use ../lib/cinder

TLS_LOAD_IR = <<~LLVM
@slot = internal thread_local global i64 91, align 8
declare ptr @llvm.threadlocal.address.p0(ptr)
define i64 @add_slot(i64 %a) {
entry:
  %p = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @slot)
  %v = load i64, ptr %p, align 8
  %b = add i64 %a, %v
  ret i64 %b
}
LLVM

-> after_tls_lookup(ir, cfg)
  code = cinder_compile_ll_a64(ir, true, cfg).text
  i = 0
  while i + 8 <= code.len
    # The TLV descriptor thunk returns its address in x0.
    if code.read_u32_le(i) == 0xD63F0200  # blr x16
      return code.read_u32_le(i + 4)
    i += 4
  raise "missing TLS lookup"

cfg = CinderOptConfig.new(3)
# ldr xD, [x0], with no intermediate store or reload.
if (after_tls_lookup(TLS_LOAD_IR, cfg) & 0xFFFFFFE0) != 0xF9400000
  raise "single-use TLS address spilled"

shared = TLS_LOAD_IR.gsub("%b = add i64 %a, %v", "%addr = ptrtoint ptr %p to i64\n  %b = add i64 %addr, %v")
acquire = TLS_LOAD_IR.gsub("load i64, ptr %p,", "load atomic i64, ptr %p acquire,")
volatile_load = TLS_LOAD_IR.gsub("load i64", "load volatile i64")
[shared, acquire, volatile_load].each ->(ir)
  if (after_tls_lookup(ir, cfg) & 0xFFFFFFE0) == 0xF9400000
    raise "unexpected TLS load fold"

off = CinderOptConfig.new(3)
off.disable_pass("peephole")
if (after_tls_lookup(TLS_LOAD_IR, off) & 0xFFFFFFE0) == 0xF9400000
  raise "TLS load fold with peepholes disabled"
<< "Cinder ARM64 TLS load checks passed"

# The loaded value is needed by a successor but dies at the call.
# The incoming addend survives the same call on one path.
-> check_tls_slots(ir, promote)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  fc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
  fc.compute_layout()
  regs = [R_X2, R_X3]
  if regs.include?(fc.slot_reg_g[func.val_slot[func.val_map["a"]]])
    raise "caller-saved value live across a call"
  if regs.include?(fc.slot_reg_g[func.val_slot[func.val_map["v"]]]) != promote
    raise "unexpected TLS temporary register"

slot_ir = <<~LLVM
  @slot = internal thread_local global i64 91, align 8
  declare ptr @llvm.threadlocal.address.p0(ptr)
  declare void @sink(i64)
  define i64 @visit(i64 %a) {
  entry:
    %p = call ptr @llvm.threadlocal.address.p0(ptr @slot)
    %v = load i64, ptr %p
    %test = icmp eq i64 %v, 0
    br i1 %test, label %done, label %use
  use:
    call void @sink(i64 %v)
    br label %done
  done:
    %out = add i64 %a, 2
    ret i64 %out
  }
LLVM
check_tls_slots(slot_ir, true)
check_tls_slots(slot_ir.gsub("%a, 2", "%a, %v"), false)
check_tls_slots(slot_ir.gsub("br label %done", "br label %use"), false)
check_tls_slots(slot_ir.gsub("@sink(i64)", "@sink(i64, i64, i64)").gsub("@sink(i64 %v)", "@sink(i64 %v, i64 0, i64 1)"), false)
<< "Cinder ARM64 TLS register checks passed"
