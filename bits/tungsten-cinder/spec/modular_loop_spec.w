# spec: compiled -- Cinder's JIT invocation uses inline LLVM trampolines.
use ../lib/cinder

# The second source starts three words ahead, inside one unrolled group.
# An arbitrary array start exercises the signed offset in the header.
MODULAR_UPDATE_IR = <<~LLVM
define i64 @advance(ptr %header, i64 %m, i64 %n) {
entry:
  %slots_ptr = getelementptr i8, ptr %header, i64 16
  %start_ptr = getelementptr i8, ptr %header, i64 4
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %slots = load ptr, ptr %slots_ptr, align 8, !tbaa !31416
  %start = load i32, ptr %start_ptr, align 4, !tbaa !31416
  %wide = sext i32 %start to i64
  %index = add i64 %wide, %i
  %p = getelementptr i64, ptr %slots, i64 %index
  %a = load i64, ptr %p, align 8, !tbaa !31417
  %q = getelementptr i8, ptr %p, i64 24
  %b = load i64, ptr %q, align 8, !tbaa !31417
  %sum = add i64 %a, %b
  %diff = sub i64 %sum, %m
  %sign = ashr i64 %diff, 63
  %back = and i64 %sign, %m
  %value = add i64 %diff, %back
  store i64 %value, ptr %p, align 8, !tbaa !31417
  %next = add i64 %i, 1
  br label %test
done:
  ret i64 %i
}
LLVM

-> contains_sign_shift?(obj)
  i = 0
  while i + 4 <= obj.text.len
    # SSHR Vd.2D, Vn.2D, #63
    if (obj.text.read_u32_le(i) & 0xFFFFFC00) == 0x4F410400
      return true
    i += 4
  false

-> check_modular_loop(obj)
  if !contains_sign_shift?(obj)
    raise "missing modular vector loop"
  if cinder_host_arch() != "arm64"
    return
  fp = cinder_jit_emit_buf(obj.text)
  if fp == 0
    raise "could not load the modular loop"
  [-1, 0, 1, 2, 7, 8, 9, 15, 16, 17, 63, 128, 131].each ->(n)
    data = ByteBuf.new(2048)
    i = 0
    while i < 140
      data.put_u64_le((i * 31) % 97)
      i += 1
    header = ByteBuf.new()
    header.put_u32_le(0)
    header.put_u32_le(2)
    header.put_u64_le(138)
    header.put_u64_le(data.raw_ptr())
    count = cinder_raw_call3(fp, header.raw_ptr(), 97, n)
    if count != (n > 0 ? n : 0)
      raise "incorrect exit index"
    i = 0
    while i < 140
      expected = (i * 31) % 97
      if i >= 2 && i < n + 2
        expected = (expected + (i + 3) * 31) % 97
      if data.read_u64_le(i * 8) != expected
        raise "incorrect modular update at [i] for [n] elements"
      i += 1

ir = MODULAR_UPDATE_IR + LL_WARRAY_TBAA
cfg = CinderOptConfig.new(3)
check_modular_loop(cinder_compile_ll_a64(ir, true, cfg))
cfg.disable_pass("unroll-loops")
check_modular_loop(cinder_compile_ll_a64(ir, true, cfg))
cfg.disable_pass("simd")
if contains_sign_shift?(cinder_compile_ll_a64(ir, true, cfg))
  raise "SIMD disabled"

# Doubles that live through the loop stay in caller-saved registers, since the function makes no call.
if cinder_host_arch() == "arm64"
  live = MODULAR_UPDATE_IR.gsub("define i64 @advance(ptr %header, i64 %m, i64 %n)", "define double @advance(ptr %header, i64 %m, i64 %n, double %x, double %y, double %z) noinline")
  live = live.gsub("  ret i64 %i\n", "  %s = fmul double %x, %y\n  %t = fsub double %s, %z\n  ret double %t\n")
  live += <<~LLVM
    @data = global \[160 x i64\] zeroinitializer
    @header = global \[4 x i64\] zeroinitializer
    define i32 @main() {
    entry:
      %p = getelementptr i8, ptr @header, i64 16
      store ptr @data, ptr %p
      %r = call double @advance(ptr @header, i64 97, i64 33, double 1.5, double 2.25, double -3.5)
      %ok = fcmp oeq double %r, 6.875
      %x = select i1 %ok, i32 0, i32 1
      ret i32 %x
    }
  LLVM
  live += "\n" + LL_WARRAY_TBAA
  if !contains_sign_shift?(cinder_compile_ll_a64(live, true, CinderOptConfig.new(3)))
    raise "missing modular vector loop beside live doubles"
  bin = "/tmp/cinder-modular-loop-" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()
  write_file(bin + ".ll", live)
  built = cinder_compile_inputs([bin + ".ll"], bin, false, "", false, CinderOptConfig.new(3))
  kept = built && system("'" + bin + "'")
  system("rm -f '" + bin + "' '" + bin + ".ll'")
  raise "the modular loop overwrote a live double" if !kept

# Changes that invalidate the dependency, aliasing or arithmetic proof.
variants = [
  ir.gsub("i64 24", "i64 -24"),
  ir.gsub("load i64, ptr %q", "load volatile i64, ptr %q"),
  ir.gsub("store i64 %value, ptr %p, align 8, !tbaa !31417", "store i64 %value, ptr %p, align 8"),
  ir.gsub("i64 %diff, 63", "i64 %diff, 62"),
  ir.gsub("and i64 %sign, %m", "and i64 %sign, 7"),
  ir.gsub("store i64 %value, ptr %p", "store i64 %value, ptr %q")
]
variants.each ->(src)
  if contains_sign_shift?(cinder_compile_ll_a64(src, true, CinderOptConfig.new(3)))
    raise "unsafe modular vector loop"

# A subtract-then-OR reduction must preserve its seed and operand order.
scan = <<~LLVM
define i64 @scan(ptr %base, i64 %n, i64 %bias) {
entry:
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %acc = phi i64 [ 4, %entry ], [ %merged, %body ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %p = getelementptr i64, ptr %base, i64 %i
  %val = load i64, ptr %p
  %adjusted = sub i64 %val, %bias
  %merged = or i64 %acc, %adjusted
  %next = add i64 %i, 1
  br label %test
done:
  ret i64 %acc
}
LLVM

if cinder_host_arch() == "arm64"
  data = ByteBuf.new()
  i = 0
  while i < 40
    data.put_u64_le(i + 11)
    i += 1
  [scan, scan.gsub("sub i64 %val, %bias", "sub i64 %bias, %val")].each ->(src)
    vec = cinder_compile_ll_a64(src, true, CinderOptConfig.new(3))
    plain = cinder_compile_ll_a64(src, true, cfg)
    fast = cinder_jit_emit_buf(vec.text)
    slow = cinder_jit_emit_buf(plain.text)
    if fast == 0 || slow == 0
      raise "could not load reduction"
    [0, 1, 15, 16, 17, 35].each ->(n)
      got = cinder_raw_call3(fast, data.raw_ptr(), n, 10)
      if got != cinder_raw_call3(slow, data.raw_ptr(), n, 10)
        raise "subtraction reduction mismatch"
<< "Cinder modular loop checks passed"
