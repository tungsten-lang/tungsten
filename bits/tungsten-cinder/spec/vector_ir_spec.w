# spec: compiled -- Cinder uses inline LLVM IR trampolines
# Vector instructions in Cinder's input: each one either gives the result LLVM defines for it or is refused with
# an error. None may compile to something else.
use spec
use ../lib/cinder

VEC_IR_TMP = "/tmp/cinder-vector-ir-" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()

# Every function stores two 64-bit lanes at %o. `main` calls it on %d = 1.5, -2.0, 8.0, 0.25 and
# %q = 5, -7, 12, 3 and returns the number of the first lane that is wrong.
-> vec_ir_module(cases)
  defs = []
  calls = []
  n = 0
  cases.each ->(c)
    n += 1
    defs.push("define void @t[n](ptr %d, ptr %q, ptr %o) noinline {\nentry:\n" + c[0] + "\n}\n")
    calls.push("  call void @t[n](ptr %d, ptr %q, ptr %o)\n  %r[n] = call i32 @check(ptr %o, i64 [c[1]], i64 [c[2]], i32 [n], i32 %r[n - 1])\n")
  head = <<~LLVM
    @bytes = internal constant [3 x i8] [i8 1, i8 2, i8 -3], align 1
    declare i32 @llvm.vector.reduce.umin.v4i32(<4 x i32>)
    declare i64 @llvm.vector.reduce.add.v2i64(<2 x i64>)
    declare <2 x double> @llvm.fabs.v2f64(<2 x double>)
    define i32 @check(ptr %o, i64 %a, i64 %b, i32 %n, i32 %before) noinline {
    entry:
      %p = getelementptr i64, ptr %o, i64 1
      %x = load i64, ptr %o, align 8
      %y = load i64, ptr %p, align 8
      %ex = icmp eq i64 %x, %a
      %ey = icmp eq i64 %y, %b
      %ok = and i1 %ex, %ey
      %now = select i1 %ok, i32 0, i32 %n
      %seen = icmp ne i32 %before, 0
      %r = select i1 %seen, i32 %before, i32 %now
      ret i32 %r
    }
  LLVM
  main = <<~LLVM
    define i32 @main() {
    entry:
      %d = alloca [4 x double], align 16
      %q = alloca [4 x i64], align 16
      %o = alloca [2 x i64], align 16
      %d1 = getelementptr double, ptr %d, i64 1
      %d2 = getelementptr double, ptr %d, i64 2
      %d3 = getelementptr double, ptr %d, i64 3
      %q1 = getelementptr i64, ptr %q, i64 1
      %q2 = getelementptr i64, ptr %q, i64 2
      %q3 = getelementptr i64, ptr %q, i64 3
      store double 1.5, ptr %d, align 8
      store double -2.0, ptr %d1, align 8
      store double 8.0, ptr %d2, align 8
      store double 0.25, ptr %d3, align 8
      store i64 5, ptr %q, align 8
      store i64 -7, ptr %q1, align 8
      store i64 12, ptr %q2, align 8
      store i64 3, ptr %q3, align 8
      %r0 = add i32 0, 0
  LLVM
  head + "\n" + defs.join("") + main + "\n" + calls.join("") + "  ret i32 %r[n]\n}\n"

-> f64_bits(x)
  ll_parse_f64_bits(x)

LOAD_D = "  %a = load <2 x double>, ptr %d, align 8\n  %bp = getelementptr i8, ptr %d, i64 16\n  %b = load <2 x double>, ptr %bp, align 8\n"
LOAD_Q = "  %a = load <2 x i64>, ptr %q, align 8\n  %bp = getelementptr i8, ptr %q, i64 16\n  %b = load <2 x i64>, ptr %bp, align 8\n"

# A loop of five steps around `phis`, with `step` in its body.
-> vec_ir_loop(phis, step)
  "  br label %head\nhead:\n  %k = phi i64 \[ 0, %entry ], \[ %k1, %body ]\n" + phis + "  %c = icmp slt i64 %k, 5\n  br i1 %c, label %body, label %done\nbody:\n" + step + "  %k1 = add i64 %k, 1\n  br label %head\ndone:\n"

-> vec_ir_good
  store_v = "  store <2 x double> %v, ptr %o, align 8\n  ret void"
  store_i = "  store <2 x i64> %v, ptr %o, align 8\n  ret void"
  zext_v = "  %z = zext <2 x i1> %v to <2 x i64>\n  store <2 x i64> %z, ptr %o, align 8\n  ret void"
  [
    # PHIs: a loop-carried sum, a constant start, two that swap, one that never changes, i64 lanes, a mask.
    [LOAD_D + vec_ir_loop("  %v = phi <2 x double> \[ %b, %entry ], \[ %w, %body ]\n", "  %w = fadd <2 x double> %v, %a\n") + store_v, f64_bits("15.5"), f64_bits("-9.75")],
    [LOAD_D + vec_ir_loop("  %v = phi <2 x double> \[ <double 1.0, double -2.0>, %entry ], \[ %w, %body ]\n", "  %w = fadd <2 x double> %v, %a\n") + store_v, f64_bits("8.5"), f64_bits("-12.0")],
    [LOAD_D + vec_ir_loop("  %v = phi <2 x double> \[ %a, %entry ], \[ %w, %body ]\n  %w = phi <2 x double> \[ %b, %entry ], \[ %v, %body ]\n", "") + store_v, f64_bits("8.0"), f64_bits("0.25")],
    [LOAD_D + vec_ir_loop("  %v = phi <2 x double> \[ %a, %entry ], \[ %v, %body ]\n", "") + store_v, f64_bits("1.5"), f64_bits("-2.0")],
    [LOAD_Q + vec_ir_loop("  %v = phi <2 x i64> \[ zeroinitializer, %entry ], \[ %w, %body ]\n", "  %w = add <2 x i64> %v, %a\n") + store_i, 25, -35],
    [LOAD_Q + vec_ir_loop("  %v = phi <2 x i64> \[ %a, %entry ], \[ %w, %body ]\n", "  %w = xor <2 x i64> %v, %b\n") + store_i, 9, -6],
    [LOAD_D + "  %g = fcmp olt <2 x double> %a, %b\n" + vec_ir_loop("  %v = phi <2 x i1> \[ zeroinitializer, %entry ], \[ %w, %body ]\n", "  %w = xor <2 x i1> %v, %g\n") + zext_v, 1, 1],
    # A block that is written before the one that defines its operand.
    ["  br label %first\nlater:\n  %v = fadd <2 x double> %a, %b\n" + store_v + "\nfirst:\n" + LOAD_D + "  br label %later", f64_bits("9.5"), f64_bits("-1.75")],
    # Values that live across blocks.
    [LOAD_D + "  %x = fmul <2 x double> %a, %b\n  br label %n1\nn1:\n  %v = fadd <2 x double> %x, %a\n  br label %n2\nn2:\n" + store_v, f64_bits("13.5"), f64_bits("-2.5")],
    [LOAD_Q + "  %x = xor <2 x i64> %a, %b\n  br label %n1\nn1:\n  %v = and <2 x i64> %x, %b\n" + store_i, 8, 2],
    # Comparisons and selects, by lane and by one condition, with flags in front of the type.
    [LOAD_Q + "  %v = icmp ult <2 x i64> %a, %b\n" + zext_v, 1, 0],
    [LOAD_Q + "  %v = icmp slt <2 x i64> %a, %b\n" + zext_v, 1, 1],
    [LOAD_D + "  %m = fcmp nnan ninf ogt <2 x double> %a, zeroinitializer\n  %v = select nsz <2 x i1> %m, <2 x double> %a, <2 x double> %b\n" + store_v, f64_bits("1.5"), f64_bits("0.25")],
    [LOAD_D + "  %one = load i64, ptr %q, align 8\n  %m = icmp eq i64 %one, 5\n  %v = select i1 %m, <2 x double> %b, <2 x double> %a\n" + store_v, f64_bits("8.0"), f64_bits("0.25")],
    ["  %x = load double, ptr %d, align 8\n  %m = fcmp nnan ninf olt double %x, 2.0\n  %z = zext i1 %m to i64\n  %v = insertelement <2 x i64> <i64 0, i64 4>, i64 %z, i64 0\n" + store_i, 1, 4],
    # Lanes by number, by an i32 variable whose register has other bits above it, and by address.
    [LOAD_Q + "  %n = or i64 %k0, 4294967297\n  %i = trunc i64 %n to i32\n  %x = extractelement <2 x i64> %a, i32 %i\n  %v = insertelement <2 x i64> %b, i64 %x, i32 %i\n" + store_i, 12, -7],
    [LOAD_D + "  %m = alloca <2 x double>, align 16\n  store <2 x double> %a, ptr %m, align 16\n  %p = getelementptr <2 x double>, ptr %m, i64 0, i64 1\n  %x = load double, ptr %p, align 8\n  %v = insertelement <2 x double> %b, double %x, i64 0\n" + store_v, f64_bits("-2.0"), f64_bits("0.25")],
    [LOAD_D + "  %v = shufflevector <2 x double> %a, <2 x double> %b, <2 x i32> <i32 3, i32 0>\n" + store_v, f64_bits("0.25"), f64_bits("1.5")],
    [LOAD_D + "  %v = shufflevector <2 x double> %a, <2 x double> poison, <2 x i32> splat (i32 1)\n" + store_v, f64_bits("-2.0"), f64_bits("-2.0")],
    # Constants, among them those of a function that keeps `<2 x i64>` whole.
    [LOAD_Q + "  %v = and <2 x i64> %a, <i64 4, i64 255>\n" + store_i, 4, 249],
    [LOAD_Q + "  %x = xor <2 x i64> %b, zeroinitializer\n  %v = or <2 x i64> %a, %x\n" + store_i, 13, -5],
    [LOAD_Q + "  %s = alloca <2 x i64>, align 16\n  store <2 x i64> zeroinitializer, ptr %s, align 16\n  %z = load <2 x i64>, ptr %s, align 16\n  %x = or <2 x i64> %a, %z\n  %v = and <2 x i64> %x, %b\n" + store_i, 4, 1],
    [LOAD_D + "  %v = fmul <2 x double> %a, splat (double 2.5)\n" + store_v, f64_bits("3.75"), f64_bits("-5.0")],
    ["  store <2 x i64> <i64 11, i64 22>, ptr %o, align 8\n  ret void", 11, 22],
    # Reinterpretation, reductions, a function of each lane.
    ["  %x = load i128, ptr %q, align 8\n  %y = bitcast i128 %x to <2 x i64>\n  %v = add <2 x i64> %y, <i64 1, i64 2>\n" + store_i, 6, -5],
    [LOAD_Q + "  %x = add <2 x i64> %a, %b\n  %w = bitcast <2 x i64> %x to i128\n  store i128 %w, ptr %o, align 8\n  ret void", 17, -4],
    [LOAD_Q + "  %w = bitcast <2 x i64> %a to <4 x i32>\n  %m = call i32 @llvm.vector.reduce.umin.v4i32(<4 x i32> %w)\n  %x = zext i32 %m to i64\n  %s = call i64 @llvm.vector.reduce.add.v2i64(<2 x i64> %b)\n  %y = insertelement <2 x i64> poison, i64 %x, i64 0\n  %v = insertelement <2 x i64> %y, i64 %s, i64 1\n" + store_i, 0, 15],
    [LOAD_D + "  %v = call nnan <2 x double> @llvm.fabs.v2f64(<2 x double> noundef %a)\n" + store_v, f64_bits("1.5"), f64_bits("2.0")],
    [LOAD_D + "  %m = fcmp olt <2 x double> %a, %b\n  %w = bitcast <2 x i1> %m to i2\n  %e = icmp eq i2 %w, -1\n  %x = zext i1 %e to i64\n  %v = insertelement <2 x i64> <i64 0, i64 9>, i64 %x, i64 0\n" + store_i, 1, 9],
    # Constant arrays take their element's size.
    ["  %p = getelementptr \[3 x i8], ptr @bytes, i64 0, i64 2\n  %b = load i8, ptr %p, align 1\n  %x = sext i8 %b to i64\n  %v = insertelement <2 x i64> <i64 0, i64 7>, i64 %x, i64 0\n" + store_i, -3, 7]
  ]

# A module that must be refused, whichever machine it is for: one that splits vectors into lanes, or one that
# can keep them `whole`.
-> vec_ir_refused?(ir, whole)
  begin
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    info.whole_vectors = whole
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    info.fn_spans.each -> (span)
      ll_parse_function(ir, src, info, span, false)
  rescue e
    return e.to_s().index("Cinder: unsupported") != nil
  false

describe "Vector instructions in Cinder's input" ->
  it "gives the result LLVM defines at every optimization level" ->
    ccall("__w_mkdir_p", VEC_IR_TMP)
    path = VEC_IR_TMP + "/good.ll"
    write_file(path, vec_ir_module(vec_ir_good()).gsub("%k0", "0"))
    [0, 2, 3].each ->(level)
      bin = VEC_IR_TMP + "/good-O" + level.to_s()
      expect(cinder_compile_inputs([path], bin, false, "", false, CinderOptConfig.new(level))).to eq(true)
      expect(system("'" + bin + "'")).to eq(true)
    system("rm -rf '" + VEC_IR_TMP + "'")

  it "refuses what it cannot compile" ->
    [
      "define void @f(<2 x double> %a, ptr %p) {\n  store <2 x double> %a, ptr %p, align 8\n  ret void\n}\n",
      "define i64 @f(<2 x i64> %a) {\n  %x = extractelement <2 x i64> %a, i64 1\n  ret i64 %x\n}\n",
      "define <2 x i64> @f(ptr %p) {\n  %a = load <2 x i64>, ptr %p, align 8\n  ret <2 x i64> %a\n}\n",
      "define void @f(ptr %p) {\n  %a = load <2 x i64>, ptr %p, align 8\n  call void @g(<2 x i64> %a)\n  ret void\n}\n",
      "define void @f(ptr %p) {\n  %a = call <2 x double> @g()\n  store <2 x double> %a, ptr %p, align 8\n  ret void\n}\n",
      "define void @f(ptr %p) {\n  %a = call noundef <2 x double> @g()\n  store <2 x double> %a, ptr %p, align 8\n  ret void\n}\n",
      "define void @f(ptr %p) {\n  %a = load <8 x i1>, ptr %p, align 1\n  %z = zext <8 x i1> %a to <8 x i8>\n  store <8 x i8> %z, ptr %p, align 8\n  ret void\n}\n",
      "define void @f(ptr %p, i64 %n) {\n  %a = load <8 x i8>, ptr %p, align 8\n  %c = icmp eq <8 x i8> %a, zeroinitializer\n  store <8 x i1> %c, ptr %p, align 1\n  ret void\n}\n",
      "define void @f(ptr %p) {\n  %a = load <2 x i64>, ptr %p, align 8\n  %e = getelementptr i8, ptr %p, <2 x i64> %a\n  ret void\n}\n",
      "define void @f(ptr %p) {\n  %a = load <4 x i32>, ptr %p, align 8\n  %z = call <4 x i32> @llvm.bswap.v4i32(<4 x i32> %a)\n  store <4 x i32> %z, ptr %p, align 8\n  ret void\n}\n",
      "define void @f(ptr %p) {\n  %a = load <4 x i32>, ptr %p, align 8\n  %z = call <4 x i32> @llvm.ctlz.v4i32(<4 x i32> %a, i1 false)\n  store <4 x i32> %z, ptr %p, align 8\n  ret void\n}\n",
      "define void @f(ptr %p) {\n  %a = load <2 x i64>, ptr %p, align 8\n  %z = call <2 x i64> @llvm.sadd.sat.v2i64(<2 x i64> %a, <2 x i64> %a)\n  store <2 x i64> %z, ptr %p, align 8\n  ret void\n}\n",
      "define void @f(ptr %p) {\n  %a = load <2 x double>, ptr %p, align 8\n  %z = call <2 x i8> @llvm.fptosi.sat.v2i8.v2f64(<2 x double> %a)\n  store <2 x i8> %z, ptr %p, align 1\n  ret void\n}\n",
      "define double @f(ptr %p) {\n  %a = load <2 x double>, ptr %p, align 8\n  %z = call double @llvm.vector.reduce.fadd.v2f64(double -0.0, <2 x double> %a)\n  ret double %z\n}\n",
      "define void @f(ptr %p) {\n  %a = load <vscale x 2 x i64>, ptr %p, align 8\n  store <vscale x 2 x i64> %a, ptr %p, align 8\n  ret void\n}\n",
      "define void @f(ptr %p) {\n  store <2 x double> %never, ptr %p, align 8\n  ret void\n}\n",
      "define void @f(ptr %p) {\n  store <2 x ptr> bitcast (i128 5 to <2 x ptr>), ptr %p, align 8\n  ret void\n}\n",
      "define i64 @f(ptr %p) {\n  %a = load <4 x i8>, ptr %p, align 4\n  %c = icmp eq <4 x i8> %a, zeroinitializer\n  %m = bitcast <4 x i1> %c to i4\n  %x = sext i4 %m to i64\n  ret i64 %x\n}\n",
      "define i64 @f(i4 %a) {\n  %x = add i4 %a, 9\n  %z = zext i4 %x to i64\n  ret i64 %z\n}\n",
      "@v = internal constant <2 x double> <double 1.0, double 2.0>, align 16\n",
      "@v = internal constant \[2 x <2 x i64>] \[<2 x i64> <i64 1, i64 2>, <2 x i64> <i64 3, i64 4>], align 16\n"
    ].each ->(ir)
      refused = vec_ir_refused?(ir, false) && vec_ir_refused?(ir, true)
      << "accepted: " + ir if !refused
      expect(refused).to eq(true)
