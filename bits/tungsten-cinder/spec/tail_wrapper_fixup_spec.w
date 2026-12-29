# spec: compiled -- check AArch64 argument setup and forwarding branches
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

# The equal-width division adapter strips the two tags, advances both
# pointers to their limbs and passes a null remainder slot in x3.
ADDRESS_IR = <<~LLVM
declare i64 @estimate(i64, i64, i64, i64)
define i64 @quotient(i64 %a, i64 %b, i64 %n) {
entry:
  %ap = and i64 %a, 281474976710654
  %u = add i64 %ap, 16
  %bp = and i64 %b, 281474976710654
  %v = add i64 %bp, 16
  %r = call i64 @estimate(i64 %u, i64 %v, i64 %n, i64 0)
  ret i64 %r
}
LLVM

-> check_address_wrapper(macho)
  code = cinder_compile_ll_a64(ADDRESS_IR, macho, CinderOptConfig.new(3), true).text
  expected = CinderA64.new()
  expected.and_xi(R_X0, R_X0, 281474976710654)
  expected.add_i(R_X0, R_X0, 16)
  expected.and_xi(R_X1, R_X1, 281474976710654)
  expected.add_i(R_X1, R_X1, 16)
  expected.mov_imm64(R_X3, 0)
  expected.b_sym("estimate")
  i = 0
  while i < expected.buf.len
    raise "argument setup at [i]" if code.read_u32_le(i) != expected.buf.read_u32_le(i)
    i += 4
  # These cases must still stage the arguments with the general ABI.
  swapped = ADDRESS_IR.gsub("i64 %u, i64 %v", "i64 %v, i64 %u")
  reused = ADDRESS_IR.gsub("%n, i64 0", "%n, i64 %a")
  crossed = ADDRESS_IR.gsub("add i64 %bp, 16", "add i64 %ap, 16")
  variadic = ADDRESS_IR.gsub("@estimate(i64, i64, i64, i64)", "@estimate(i64, i64, i64, ...)")
  variadic = variadic.gsub("call i64 @estimate", "call i64 (i64, i64, i64, ...) @estimate")
  [swapped, reused, crossed, variadic].each ->(ir)
    other = cinder_compile_ll_a64(ir, macho, CinderOptConfig.new(3), true).text
    raise "unsafe register forwarding" if other.read_u32_le(0) == expected.buf.read_u32_le(0)

  # If the call uses the masked value, DCE can remove the dead add.
  # Forwarding the mask alone is valid. Advancing x0 is not.
  masked = ADDRESS_IR.gsub("@estimate(i64 %u,", "@estimate(i64 %ap,")
  only_mask = cinder_compile_ll_a64(masked, macho, CinderOptConfig.new(3), true).text
  if only_mask.read_u32_le(0) == expected.buf.read_u32_le(0)
    raise "forwarded a dead offset" if only_mask.read_u32_le(4) == expected.buf.read_u32_le(4)

check_address_wrapper(true)
check_address_wrapper(false)
<< "Cinder tail wrapper checks passed"
