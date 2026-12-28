# cinder/x64_asm — Pure-Tungsten x86-64 Text Assembler (for `module asm`).
#
# Reads the AT&T syntax that clang also reads, so an `asm <<~ASM` body builds
# with either backend. It covers what the runtime's x86-64 bodies use: 64-bit
# moves, push and pop, adding to and subtracting from a register, the SSE and
# x87 control words, and `ret`. Anything else is an error, never a skipped line.

use ./x64
use ./a64_asm

X64_ASM_REGS = {"%rax" => 0, "%rcx" => 1, "%rdx" => 2, "%rbx" => 3, "%rsp" => 4, "%rbp" => 5, "%rsi" => 6, "%rdi" => 7, "%r8" => 8, "%r9" => 9, "%r10" => 10, "%r11" => 11, "%r12" => 12, "%r13" => 13, "%r14" => 14, "%r15" => 15}

-> x64_asm_fail(line)
  raise "Cinder x86_64 asm: unsupported instruction: " + line

-> x64_asm_reg(tok, line)
  r = X64_ASM_REGS[tok]
  x64_asm_fail(line) if r == nil
  r

# `disp(%base)` -> [base, disp]
-> x64_asm_mem(tok, line)
  lp = tok.index("(")
  x64_asm_fail(line) if lp == nil || !tok.ends_with?(")")
  disp = lp == 0 ? 0 : a64_asm_parse_int(tok.slice(0, lp))
  [x64_asm_reg(tok.slice(lp + 1, tok.size() - lp - 2).strip(), line), disp]

+ X64AsmState
  rw :a, :globl_syms, :def_syms

  -> new(@a)
    @globl_syms = {}   # sym -> true
    @def_syms = []     # [[sym, byte_off], ...]

  # The four control-word instructions: an opcode with a memory operand and
  # the instruction's number in the reg field.
  -> emit_control_word(op1, op2, number, m)
    @a.emit_rex(false, 0, 0, m[0])
    @a.buf.put_u8(op1)
    @a.buf.put_u8(op2) if op2 != nil
    @a.emit_modrm_mem(number, m[0], m[1])

  -> assemble_line(line)
    a = @a
    sp = line.index(" ")
    mn = sp == nil ? line : line.slice(0, sp)
    rest = sp == nil ? "" : line.slice(sp + 1, line.size() - sp - 1).strip()
    if mn == ".text"
      return nil
    if mn == ".balign"
      a.align_bytes(a64_asm_parse_int(rest))
      return nil
    if mn == ".globl"
      @globl_syms[rest] = true
      return nil
    if mn.ends_with?(":") && rest == ""
      @def_syms.push([mn.slice(0, mn.size() - 1), a.byte_len()])
      return nil

    ops = rest == "" ? [] : a64_asm_split_ops(rest)
    if mn == "ret" && ops.size() == 0
      a.ret()
    elsif mn in ("pushq" "popq") && ops.size() == 1
      r = x64_asm_reg(ops[0], line)
      mn == "pushq" ? a.push_r(r) : a.pop_r(r)
    elsif mn in ("addq" "subq") && ops.size() == 2 && ops[0].starts_with?("$")
      r = x64_asm_reg(ops[1], line)
      n = a64_asm_parse_int(ops[0].slice(1, ops[0].size() - 1))
      x64_asm_fail(line) if !x64_fits_i32?(n)
      mn == "addq" ? a.add_ri(r, n) : a.sub_ri(r, n)
    elsif mn == "movq" && ops.size() == 2
      if ops[0].ends_with?(")")
        m = x64_asm_mem(ops[0], line)
        a.load64(x64_asm_reg(ops[1], line), m[0], m[1])
      elsif ops[1].ends_with?(")")
        m = x64_asm_mem(ops[1], line)
        a.store64(x64_asm_reg(ops[0], line), m[0], m[1])
      else
        a.mov_rr(x64_asm_reg(ops[1], line), x64_asm_reg(ops[0], line))
    elsif mn == "ldmxcsr" && ops.size() == 1
      emit_control_word(0x0F, 0xAE, 2, x64_asm_mem(ops[0], line))
    elsif mn == "stmxcsr" && ops.size() == 1
      emit_control_word(0x0F, 0xAE, 3, x64_asm_mem(ops[0], line))
    elsif mn == "fldcw" && ops.size() == 1
      emit_control_word(0xD9, nil, 5, x64_asm_mem(ops[0], line))
    elsif mn == "fnstcw" && ops.size() == 1
      emit_control_word(0xD9, nil, 7, x64_asm_mem(ops[0], line))
    else
      x64_asm_fail(line)
    nil

  -> assemble_text(text)
    text.split("\n").each -> (raw)
      ci = raw.index("#")
      line = (ci == nil ? raw : raw.slice(0, ci)).strip()
      assemble_line(line) if line != ""
    nil
