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
