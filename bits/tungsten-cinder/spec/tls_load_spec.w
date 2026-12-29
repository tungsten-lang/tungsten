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
  regs = [R_X2, R_X3, R_X4, R_X5, R_X6, R_X7]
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
# Keep the exit reachable from the call. With an unconditional backedge
# the incoming addend is dead throughout the loop and can stay volatile.
check_tls_slots(slot_ir.gsub("br label %done", "br i1 %test, label %use, label %done"), false)
check_tls_slots(slot_ir.gsub("@sink(i64)", "@sink(i64, i64, i64)").gsub("@sink(i64 %v)", "@sink(i64 %v, i64 0, i64 1)"), true)
<< "Cinder ARM64 TLS register checks passed"

# The local allocator also uses x4..x7, descending from x7.
# Force its lowest slot to exercise the boundary for TLS promotions.
-> check_tls_local_limit(ir, reserve)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  if reserve
    func.fast_slots[func.val_slot[func.val_map["test"]]] = 7  # x4
  fc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
  fc.compute_layout()
  extended = false
  ["a", "b", "v"].each ->(name)
    reg = fc.slot_reg_g[func.val_slot[func.val_map[name]]]
    extended = true if reg != nil && reg >= R_X4 && reg <= R_X7
  raise "wrong TLS register limit" if extended == reserve

live = <<~LLVM
  @slot = internal thread_local global i64 91, align 8
  declare ptr @llvm.threadlocal.address.p0(ptr)
  define i64 @visit(i64 %a, i64 %b) {
  entry:
    %p = call ptr @llvm.threadlocal.address.p0(ptr @slot)
    %v = load i64, ptr %p
    %test = icmp eq i64 %v, 0
    br i1 %test, label %left, label %right
  left:
    %s = add i64 %a, %b
    ret i64 %s
  right:
    %d = sub i64 %a, %b
    %out = add i64 %d, %v
    ret i64 %out
  }
LLVM
check_tls_local_limit(live, false)
check_tls_local_limit(live, true)

# Only the direct edge reads %v. The other edge can clobber it in
# sink, but a PHI that also reads %v after sink needs a saved register.
joined = slot_ir.gsub("%out = add i64 %a, 2", "%pick = phi i64 \[ %v, %entry ], \[ 9, %use ]\n  %out = add i64 %a, %pick")
check_tls_slots(joined, true)
check_tls_slots(joined.gsub("9, %use", "%v, %use"), false)

# A resolver needs the frame record but no local area when every value
# is promoted. A value that lives across a call and is used once is not.
-> check_tls_frame(ir, promoted)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  fc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
  fc.compute_layout()
  if fc.omit_frame || (fc.save_off == 0) != promoted
    raise "wrong TLS spill area"

check_tls_frame(live, true)
check_tls_frame(live.gsub("ret i64 %s", "store i64 %s, ptr %p\n  ret i64 %s"), true)
across = live.gsub("%d = sub", "call void @sink(i64 0)\n  %d = sub").gsub("define i64", "declare void @sink(i64)\ndefine i64")
check_tls_frame(across, true)
check_tls_frame(across.gsub("%s = add i64 %a, %b", "%s = add i64 %a, 1"), false)

# A Mach-O section advertises the largest alignment requested by its
# variables. The direct linker must preserve both descriptor offsets.
-> check_tbss_alignment(last_align, expected_power, expected_second)
  ir = "@small = internal thread_local global i64 0, align 8\n@wide = internal thread_local global \[16 x i64\] zeroinitializer, align [last_align]\n"
  writer = MachO64Writer.new()
  ll_scan_module_and_emit_globals(ir, writer, true)
  writer.define_sym("main", MSEC_TEXT, 0, MSYM_GLOBAL, true)
  writer.text.put_u32_le(0xD65F03C0)
  obj = writer.build_bytes()
  sec = obj.slice_ascii(0, obj.len).index("__thread_bss")
  if sec == nil || obj.read_u32_le(sec + 52) != expected_power
    raise "incorrect Mach-O thread-local section alignment"
  if writer.tls_tbss_off[1] != expected_second || obj.read_u64_le(sec + 40) != expected_second + 128
    raise "incorrect offset or size in the thread-local template"
  if (obj.read_u64_le(sec + 32) & (last_align - 1)) != 0
    raise "misaligned Mach-O thread-local section"
  linker = MachO64ExecLinker.new()
  if !linker.add_obj_buf("tls", obj)
    raise "failed to read Mach-O thread-local object"
  exe = linker.link_to_buf("tls")
  header = exe.slice_ascii(0, exe.len)
  bss = header.index("__thread_bss")
  vars = header.index("__thread_vars")
  if bss == nil || vars == nil || exe.read_u32_le(bss + 52) != expected_power || (exe.read_u64_le(bss + 32) & (last_align - 1)) != 0
    raise "direct linker lost the thread-local alignment"
  if exe.read_u64_le(exe.read_u32_le(vars + 48) + 24 + 16) != expected_second
    raise "direct linker lost the second descriptor offset"

check_tbss_alignment(8, 3, 8)
check_tbss_alignment(16, 4, 16)
check_tbss_alignment(32, 5, 32)

# Keep integer and floating-point values live across a call. The
# outgoing ninth argument needs space below any unpromoted slots.
pressure = <<~LLVM
  @slot = internal thread_local global i64 0, align 8
  declare ptr @llvm.threadlocal.address.p0(ptr)
  declare void @consume(i64, i64, i64, i64, i64, i64, i64, i64, i64)
  define i64 @spill(i64 %a, i64 %b, i64 %c, i64 %d, double %f) {
  entry:
    %p = call ptr @llvm.threadlocal.address.p0(ptr @slot)
    %x = load i64, ptr %p
    call void @consume(i64 %x, i64 %a, i64 %b, i64 %c, i64 %d, i64 0, i64 1, i64 2, i64 3)
    %y = fptosi double %f to i64
    %z = add i64 %x, %y
    ret i64 %z
  }
LLVM

-> check_tls_spills(ir, staged)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(func, true)
  fc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
  fc.compute_layout()
  if staged
    if fc.save_off != fc.local_base + func.frame_slots_bytes
      raise "lost TLS edge staging area"
    return 0
  seen = {}
  if fc.local_base != 16
    raise "lost outgoing TLS arguments"
  func.slot_is_fp.keys().each ->(off)
    if fc.slot_reg_g[off] == nil && fc.slot_reg_f[off] == nil
      pos = fc.spill_offset(off)
      if pos < fc.local_base || pos + 8 > fc.save_off || (pos & 7) != 0 || seen[pos] != nil
        raise "overlapping TLS spills"
      seen[pos] = true
  if seen.size() == 0 || fc.save_off != fc.local_base + ((8 * seen.size() + 15) & -16) || fc.save_off >= fc.local_base + func.phi_stage_off
    raise "uncompacted TLS spills"
  0

check_tls_spills(pressure, false)
resolve = <<~LLVM
  @slot = internal thread_local global i64 0, align 8
  define ptr @select(i1 %test, ptr %p) {
  entry:
    br i1 %test, label %other, label %join
  other:
    br label %join
  join:
    %v = phi ptr [ @slot, %entry ], [ %p, %other ]
    ret ptr %v
  }
LLVM
check_tls_spills(resolve, true)
<< "Cinder TLS and local register checks passed"
