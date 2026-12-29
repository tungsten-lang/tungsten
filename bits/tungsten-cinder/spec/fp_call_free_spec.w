# spec: compiled -- Cinder uses inline LLVM IR trampolines
# Doubles that live across blocks but not across a call stay in caller-saved registers, also in a function that makes
# calls elsewhere.
use spec
use ../lib/cinder

FP_FREE_TMP = "/tmp/cinder-fp-call-free-" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()

# A function `name` that makes a call, loads `n` doubles, adds them up around a loop and stores them. With `inside`,
# the loop makes a call too. `callee` is what it calls, or "" for no call.
-> fp_free_loop(name, n, callee, inside)
  call = callee == "" ? "" : "  call void @" + callee + "()\n"
  load = ""
  phis = "  %k = phi i64 \[ 0, %entry ], \[ %k1, %head ]\n"
  step = ""
  store = ""
  i = 0
  while i < n
    load += "  %p[i] = getelementptr double, ptr %p, i64 [i]\n  %a[i] = load double, ptr %p[i], align 8\n"
    phis += "  %v[i] = phi double \[ %a[i], %entry ], \[ %w[i], %head ]\n"
    step += "  %w[i] = fadd double %v[i], %v[(i + 1) % n]\n"
    store += "  store double %w[i], ptr %p[i], align 8\n"
    i += 1
  text = "define void @" + name + "(ptr %p, i64 %n) noinline {\nentry:\n" + call + load
  text += "  br label %head\nhead:\n" + phis + step + (inside ? call : "")
  text += "  %k1 = add i64 %k, 1\n  %c = icmp slt i64 %k1, %n\n  br i1 %c, label %head, label %done\ndone:\n" + store
  text + call + "  ret void\n}\n"

# @other overwrites the caller-saved registers with doubles of its own.
FP_FREE_OTHER = "@scratch = global \[20 x double] zeroinitializer\n" + fp_free_loop("fill", 14, "", false) + <<~LLVM
  define void @other() noinline {
  entry:
    call void @fill(ptr @scratch, i64 2)
    ret void
  }
LLVM

# What the loop leaves in p\[0], ..., p\[n - 1] when p\[i] starts as i.
-> fp_free_expected(n, rounds)
  now = []
  i = 0
  while i < n
    now.push(i)
    i += 1
  while rounds > 0
    after = []
    i = 0
    while i < n
      after.push(now[i] + now[(i + 1) % n])
      i += 1
    now = after
    rounds -= 1
  now

-> fp_free_module(ir, func)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  fn_ir = ll_parse_function(ir, cinder_heap_str_ptr(wvalue_bits(ir) ## i64), info, info.fn_spans[func], false)
  cfg = CinderOptConfig.new(3)
  ll_opt_function(fn_ir, nil, cfg, true)
  LLA64FuncCompiler.new(fn_ir, info, true, cfg).compile().buf

# Loads and stores of d registers at \[sp, #n], other than saving and restoring v8..v15
-> fp_free_stack_traffic(buf)
  count = 0
  i = 0
  while i < buf.len
    w = buf.read_u32_le(i)
    count += 1 if (w & 0xFF8003E0) == 0xFD0003E0 && ((w & 31) < 8 || (w & 31) > 15)
    i += 4
  count

-> fp_free_runs?(ir, name)
  ccall("__w_mkdir_p", FP_FREE_TMP)
  path = FP_FREE_TMP + "/" + name + ".ll"
  write_file(path, ir)
  ok = true
  [0, 2, 3].each ->(level)
    bin = FP_FREE_TMP + "/" + name + "-O" + level.to_s()
    ok = false if !cinder_compile_inputs([path], bin, false, "", false, CinderOptConfig.new(level)) || !system("'" + bin + "'")
  ok

# A @main that fills p\[i] = i, runs @kernel(p, 5) and compares every element.
-> fp_free_main(n)
  text = "\ndefine i32 @main() {\nentry:\n  %p = alloca double, i64 [n], align 8\n"
  i = 0
  while i < n
    text += "  %q[i] = getelementptr double, ptr %p, i64 [i]\n  store double [i].0, ptr %q[i], align 8\n"
    i += 1
  text += "  call void @kernel(ptr %p, i64 5)\n  %t0 = icmp eq i32 0, 0\n"
  want = fp_free_expected(n, 5)
  i = 0
  while i < n
    text += "  %r[i] = load double, ptr %q[i], align 8\n  %e[i] = fcmp oeq double %r[i], [want[i]].0\n"
    text += "  %t[i + 1] = and i1 %t[i], %e[i]\n"
    i += 1
  text + "  %x = select i1 %t[n], i32 0, i32 1\n  ret i32 %x\n}\n"

# A loop that Cinder turns into vector code with registers of its own choice (`LLA64ShortFP`), between a call and the
# last use of seven doubles.
FP_FREE_SHORT = <<~LLVM

  define double @around(ptr %a, ptr %q) noinline {
  entry:
    call void @other()
    %q1 = getelementptr double, ptr %q, i64 1
    %q2 = getelementptr double, ptr %q, i64 2
    %q3 = getelementptr double, ptr %q, i64 3
    %q4 = getelementptr double, ptr %q, i64 4
    %q5 = getelementptr double, ptr %q, i64 5
    %l0 = load double, ptr %q, align 8
    %l1 = load double, ptr %q1, align 8
    %l2 = load double, ptr %q2, align 8
    %l3 = load double, ptr %q3, align 8
    %l4 = load double, ptr %q4, align 8
    %l5 = load double, ptr %q5, align 8
    %t = load double, ptr %a, align 8
    br label %head
  head:
    %k = phi i64 \[ 0, %entry ], \[ %k1, %body ]
    %c = icmp slt i64 %k, 4
    br i1 %c, label %body, label %done
  body:
    %o = shl i64 %k, 2
    %o1 = add i64 %o, 1
    %o2 = add i64 %o, 2
    %o3 = add i64 %o, 3
    %p0 = getelementptr double, ptr %a, i64 %o
    %p1 = getelementptr double, ptr %a, i64 %o1
    %p2 = getelementptr double, ptr %a, i64 %o2
    %p3 = getelementptr double, ptr %a, i64 %o3
    %x0 = load double, ptr %p0, align 8
    %x2 = load double, ptr %p2, align 8
    %m0 = fdiv double %x2, %t
    %y0 = fadd double %x0, %m0
    store double %y0, ptr %p0, align 8
    %x1 = load double, ptr %p1, align 8
    %x3 = load double, ptr %p3, align 8
    %m1 = fdiv double %x3, %t
    %y1 = fadd double %x1, %m1
    store double %y1, ptr %p1, align 8
    %k1 = add i64 %k, 1
    br label %head
  done:
    %r1 = fsub double %l0, %l1
    %r2 = fmul double %r1, %l2
    %r3 = fsub double %r2, %l3
    %r4 = fmul double %r3, %l4
    %r5 = fsub double %r4, %l5
    %r6 = fmul double %r5, %t
    ret double %r6
  }
  define i32 @main() {
  entry:
    %a = alloca double, i64 16, align 8
    br label %fill
  fill:
    %i = phi i64 \[ 0, %entry ], \[ %i1, %fill ]
    %p = getelementptr double, ptr %a, i64 %i
    %i1 = add i64 %i, 1
    %f = sitofp i64 %i1 to double
    store double %f, ptr %p, align 8
    %more = icmp slt i64 %i1, 16
    br i1 %more, label %fill, label %run
  run:
    store double 2.0, ptr %a, align 8
    %q = getelementptr double, ptr %a, i64 3
    %r = call double @around(ptr %a, ptr %q)
    %ok = fcmp oeq double %r, -226.0
    %s13 = getelementptr double, ptr %a, i64 13
    %v13 = load double, ptr %s13, align 8
    %ok13 = fcmp oeq double %v13, 22.0
    %both = and i1 %ok, %ok13
    %x = select i1 %both, i32 0, i32 1
    ret i32 %x
  }
LLVM

describe "Doubles that no call finds alive" ->
  it "stay in registers around a loop without calls" ->
    # There are seven caller-saved registers and eight saved ones, and each PHI and its next value take two.
    [4, 7].each ->(n)
      expect(fp_free_stack_traffic(fp_free_module(fp_free_loop("kernel", n, "other", false) + "declare void @other()\n", 0))).to eq(0)

  it "keep their values when the loop makes a call, and when it does not" ->
    [4, 7, 15, 18].each ->(n)
      expect(fp_free_runs?(fp_free_loop("kernel", n, "other", false) + FP_FREE_OTHER + fp_free_main(n), "free[n]")).to eq(true)
      expect(fp_free_runs?(fp_free_loop("kernel", n, "other", true) + FP_FREE_OTHER + fp_free_main(n), "call[n]")).to eq(true)

  it "keep their values through a loop that is turned into vector code" ->
    expect(fp_free_runs?(FP_FREE_OTHER + FP_FREE_SHORT, "short")).to eq(true)
    system("rm -rf '" + FP_FREE_TMP + "'")

spec_summary
