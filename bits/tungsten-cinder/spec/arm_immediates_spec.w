# spec: compiled -- check the price against the actual instruction count
use ../lib/cinder

-> check_constant(v, want)
  a = CinderA64.new()
  a.mov_imm64(R_X0, v)
  cost = a64_materialization_cost(v ## i64)
  raise "cost mismatch [v]" if cost * 4 != a.buf.len || (want != 0 && want != cost)

check_constant(0x3030303030303030, 1)
check_constant(0x4646464646464646, 2)
check_constant(0x1234000000010002, 3)
check_constant(0x1234567812345678, 4)
check_constant(-1, 1)
i = 0
while i < 256
  check_constant((i ## i64) * 0x0101010101010101, 0)
  i += 1
<< "PASS ARM64 immediate costs"

# Multiply on every trip, with five simultaneous products and a
# parameter used only on the zero-trip exit. Keep the loop frameless.
pressure = <<~LLVM
  define i64 @mix(i64 %n, i64 %seed) {
  entry:
    %zero = icmp eq i64 %n, 0
    br i1 %zero, label %empty, label %head
  empty:
    ret i64 %seed
  head:
    %i = phi i64 [ 0, %entry ], [ %next, %head ]
    %x = phi i64 [ 7, %entry ], [ %sum, %head ]
    %a = mul i64 %x, 101
    %b = mul i64 %x, 103
    %c = mul i64 %x, 107
    %d = mul i64 %x, 109
    %e = mul i64 %x, 113
    %f = add i64 %a, %b
    %g = add i64 %c, %d
    %h = xor i64 %f, %g
    %sum = add i64 %h, %e
    %next = add i64 %i, 1
    %done = icmp eq i64 %next, %n
    br i1 %done, label %out, label %head
  out:
    ret i64 %sum
  }
LLVM
info = ll_scan_module_and_emit_globals(pressure, MachO64Writer.new(), true)
src = cinder_heap_str_ptr(wvalue_bits(pressure) ## i64)
func = ll_parse_function(pressure, src, info, info.fn_spans[0], false)
ll_assign_stack_slots(func, true)
fc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
code = fc.compile().buf
raise "scalar leaf frame" unless fc.omit_frame
if cinder_host_arch() == "arm64"
  entry = cinder_jit_emit_buf(code)
  raise "immediate JIT" if entry == 0
  raise "empty edge" if cinder_raw_call2(entry, 0, 37) != 37
  acc = 7 ## i64
  n = 1
  while n <= 24
    acc = ((acc * 204) ^ (acc * 216)) + acc * 113
    raise "product loop [n]" if cinder_raw_call2(entry, n, 37) != acc
    n += 1
<< "PASS ARM64 loop register pressure"
