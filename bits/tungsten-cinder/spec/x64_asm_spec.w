# spec: compiled -- check the x86-64 `asm` assembler against LLVM's encodings
use ../lib/cinder

-> hex_byte(n)
  "0123456789abcdef".slice(n / 16, 1) + "0123456789abcdef".slice(n % 16, 1)

-> encode(source)
  a = CinderX64.new()
  X64AsmState.new(a).assemble_text(source)
  out = ""
  i = 0
  while i < a.buf.len
    out += " " if i > 0
    out += hex_byte(a.buf.read_u8(i))
    i += 1
  out

-> check(source, expected)
  got = encode(source)
  raise "[source]: [got], expected [expected]" if got != expected

check("pushq %rbp", "55")
check("pushq %r15", "41 57")
check("popq %r12", "41 5c")
check("popq %rbx", "5b")
check("subq $8, %rsp", "48 83 ec 08")
check("addq $8, %rsp", "48 83 c4 08")
check("addq $4096, %rsp", "48 81 c4 00 10 00 00")
check("subq $256, %r13", "49 81 ed 00 01 00 00")
check("movq %rsp, (%rdi)", "48 89 27")
check("movq (%rsi), %rsp", "48 8b 26")
check("movq %rdi, %rax", "48 89 f8")
check("movq %r12, %rdi", "4c 89 e7")
check("movq 8(%rbp), %r9", "4c 8b 4d 08")
check("movq %r10, -16(%r13)", "4d 89 55 f0")
check("movq 512(%rsp), %r8", "4c 8b 84 24 00 02 00 00")
check("stmxcsr 4(%rsp)", "0f ae 5c 24 04")
check("ldmxcsr 4(%rsp)", "0f ae 54 24 04")
check("stmxcsr (%rdi)", "0f ae 1f")
check("ldmxcsr (%r13)", "41 0f ae 55 00")
check("fnstcw (%rsp)", "d9 3c 24")
check("fldcw (%rsp)", "d9 2c 24")
check("fldcw 300(%r12)", "41 d9 ac 24 2c 01 00 00")
check("ret", "c3")
check("  pushq %rbp   # keep the frame\n\n  ret\n", "55 c3")

# An instruction it does not know is an error, never a line left out.
["movl %eax, %ebx", "movq $1, %rax", "addq %rax, %rbx", "pushq (%rdi)", "nop", "movq (%rax,%rbx), %rcx", "subq $4294967296, %rsp"].each -> (source)
  message = ""
  begin
    encode(source)
  rescue e
    message = e.to_s
  raise "accepted [source]: [message]" if !message.include?("unsupported instruction")

# Labels and global symbols are what the object file's symbol table gets.
a = CinderX64.new()
state = X64AsmState.new(a)
state.assemble_text(".text\n.globl swap\nswap:\n  ret\n  .balign 16\nnext:\n  ret\n")
raise "global symbols: [state.globl_syms.inspect]" if state.globl_syms["swap"] != true || state.globl_syms["next"] != nil
raise "labels: [state.def_syms.inspect]" if state.def_syms != [["swap", 0], ["next", 16]]
raise "size: [a.buf.len]" if a.buf.len != 17
<< "x86-64 asm encodings passed"
