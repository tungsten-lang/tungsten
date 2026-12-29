# spec: compiled -- check ARM64 argument forwarding and register constraints
use ../lib/cinder

-> carry_code(template, constraints, params)
  ir = "define i64 @carry(i64 %a, i64 %b) {\nentry:\n"
  ir += "  %r = call i64 asm sideeffect \"" + template + "\", \"" + constraints + "\"(" + params + ")\n"
  ir += "  ret i64 %r\n}\n"
  cinder_compile_ll_a64(ir, true, CinderOptConfig.new(3), true).text

-> check_leaf
  body = "adds x4, $1, $2\\0Acset $0, hs"
  regs = "=r,r,r,~{x4},~{cc}"
  args = "i64 %a, i64 %b"
  code = carry_code(body, regs, args)
  raise "unexpected argument shuffle" if code.read_u32_le(0) != 0xab010004
  raise "carry must go directly to x0" if code.read_u32_le(4) != 0x9a9f37e0
  raise "unexpected epilogue" if code.read_u32_le(8) != 0xd65f03c0
  raise "early clobber accepted" if carry_code(body, "=&r,r,r,~{x4},~{cc}", args).len <= 16
  raise "callee-save clobber accepted" if carry_code(body, regs + ",~{x22}", args).len <= 16
  raise "input overlap accepted" if carry_code(body, regs + ",~{x1}", args).len <= 16
  raise "undeclared scratch accepted" if carry_code(body, "=r,r,r,~{cc}", args).len <= 16
  raise "reordered args accepted" if carry_code(body, regs, "i64 %b, i64 %a").len <= 16

check_leaf()
<< "Cinder ARM64 asm leaf checks passed"

# A live value and a use after the assembly rule out the leaf shortcut.
# The validator may still keep the staged inputs and result in x0/x1.
-> embedded_borrow(constraints)
  ir = "define i64 @borrow(i64 %a, i64 %b) {\nentry:\n"
  ir += "  %diff = call i64 asm sideeffect \"subs x4, $1, $2\\0Amov $0, x4\", \"" + constraints + "\"(i64 %b, i64 %a)\n"
  ir += "  %result = xor i64 %diff, %a\n  ret i64 %result\n}\n"
  cinder_compile_ll_a64(ir, true, CinderOptConfig.new(3), true).text

-> has_staged_borrow(code)
  i = 0
  while i + 8 <= code.len
    # subs x4, x0, x1 followed by mov x0, x4
    return true if code.read_u32_le(i) == 0xeb010004 && code.read_u32_le(i + 4) == 0xaa0403e0
    i += 4
  false

regs = "=r,r,r,~{x4},~{cc}"
raise "unnecessary assembly spill" if !has_staged_borrow(embedded_borrow(regs))
raise "undeclared scratch reused" if has_staged_borrow(embedded_borrow("=r,r,r,~{cc}"))
raise "unsafe preserved register" if has_staged_borrow(embedded_borrow(regs + ",~{x22}"))
raise "overlapping operand" if has_staged_borrow(embedded_borrow(regs + ",~{x1}"))
<< "Cinder ARM64 embedded asm checks passed"
