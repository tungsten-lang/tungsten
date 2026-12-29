# spec: compiled -- read the symbol table of ELF objects that Cinder writes
# A weak global may be replaced by a definition in another object. As a strong
# symbol it made a link with any other linker fail on Linux: the runtime
# archive and the program both define `g_gc_program_slots`.
use ../lib/cinder

WEAK_IR = <<~LLVM
@kept = weak global ptr null, align 8
@table = weak constant [3 x i64] zeroinitializer
@slot = weak thread_local global ptr null, align 8
@strong = global i64 7, align 8
define i64 @value() {
entry:
  %v = load i64, ptr @strong, align 8
  ret i64 %v
}
LLVM

# The binding of a symbol: 0 local, 1 global, 2 weak.
-> binding(writer, name)
  bytes = writer.build_bytes()
  obj = ElfInputObj.new("spec.o", bytes, 0, bytes.len, writer.machine)
  obj.parse()
  i = obj.sym_names.index(name)
  raise "no symbol [name]" if i == nil
  obj.sym_bind[i]

expected = {"kept" => 2, "table" => 2, "slot" => 2, "strong" => 1, "value" => 1}
[cinder_compile_ll_x64(WEAK_IR), cinder_compile_ll_a64(WEAK_IR, false)].each -> (writer)
  expected.keys().each -> (name)
    got = binding(writer, name)
    raise "machine [writer.machine], [name]: binding [got], expected [expected[name]]" if got != expected[name]

<< "elf weak symbols: ok"
