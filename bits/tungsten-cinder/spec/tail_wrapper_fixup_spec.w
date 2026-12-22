# spec: compiled -- inspect the branch in a forwarding to_f wrapper
use ../lib/cinder

# Decimal#to_f only forwards to w_num_to_float. The Integer fast path in front
# of the tail call branches over itself to reach it on any other tag. Left
# unpatched, that branch jumps to itself.
WRAPPER_IR = <<~LLVM
declare i64 @w_num_to_float(i64)
define i64 @to_f(i64 %x) {
entry:
  %r = call i64 @w_num_to_float(i64 %x)
  ret i64 %r
}
LLVM

-> check_tail_wrapper_fixup
  # Only a build that links the runtime (compact_calls) takes the fast path.
  code = cinder_compile_ll_a64(WRAPPER_IR, true, CinderOptConfig.new(3), true).text
  branches = 0
  i = 0
  while i < code.len
    word = code.read_u32_le(i)
    if (word & 0xFF000010) == 0x54000000
      branches += 1
      target = i + ((word >> 5) & 0x7FFFF) * 4
      raise "the slow path branches to itself" if target == i
      raise "the slow path misses the tail call" if target >= code.len || (code.read_u32_le(target) & 0xFC000000) != 0x14000000
    i += 4
  raise "expected one conditional branch, found " + branches.to_s if branches != 1

check_tail_wrapper_fixup()
<< "Cinder tail wrapper checks passed"
