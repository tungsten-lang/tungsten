# spec: compiled -- Cinder uses inline LLVM IR trampolines
# Integers that live across blocks stay in caller-saved registers where nothing else writes these (`ll_a64_int.w`).
use spec
use ../lib/cinder

INT_FREE_TMP = "/tmp/cinder-int-call-free-" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()

# @other overwrites the caller-saved registers that can be homes and returns x + 1.
INT_FREE_OTHER = <<~LLVM
  define i64 @other(i64 %x) noinline {
  entry:
    call void asm sideeffect "mov x4, #7\\0Amov x5, #7\\0Amov x6, #7\\0Amov x7, #7\\0Amov x8, #7\\0Amov x13, #7\\0Amov x14, #7\\0Amov x15, #7", "~{x4},~{x5},~{x6},~{x7},~{x8},~{x13},~{x14},~{x15}"()
    %r = add i64 %x, 1
    ret i64 %r
  }
LLVM

INT_FREE_CALL = "  %m = call i64 @other(i64 %t)\n"
INT_FREE_PLAIN = "  %m = add i64 %t, 1\n"
# t * a0 * a0 * a0 / a1, where a0 is 1 and a1 is 2. The busiest value gets the first register, and the division writes it.
INT_FREE_WIDE = "  %y = mul i64 %t, %a0\n  %y1 = mul i64 %y, %a0\n  %y2 = mul i64 %y1, %a0\n  %w = sext i64 %y2 to i128\n  %w1 = sext i64 %a1 to i128\n  %w2 = sdiv i128 %w, %w1\n  %m = trunc i128 %w2 to i64\n"
# A loop over a double that `LLA64ArrayLoop` turns into a search for a cycle, with x0..x6 as scratch
INT_FREE_CYCLE = "  br label %test\ntest:\n  %i = phi i64 \[ 0, %entry ], \[ %i1, %step ]\n  %d = phi double \[ 0.5, %entry ], \[ %d3, %step ]\n  %more = icmp slt i64 %i, 300\n  br i1 %more, label %step, label %over\nstep:\n  %d1 = fmul double %d, %d\n  %d2 = fsub double %d1, 1.0\n  %d3 = fmul double %d2, 0.5\n  %i1 = add i64 %i, 1\n  br label %test\nover:\n  %big = fcmp ogt double %d, 9.0\n  %extra = zext i1 %big to i64\n"

-> int_free_load(n)
  text = ""
  i = 0
  while i < n
    text += "  %q[i] = getelementptr i64, ptr %p, i64 [i]\n  %a[i] = load i64, ptr %q[i], align 8\n"
    i += 1
  text

# %name = %first + %a0 + %a1 + ...
-> int_free_sum(name, first, n)
  text = ""
  last = first
  i = 0
  while i < n
    dst = i == n - 1 ? name : name + i.to_s()
    text += "  %" + dst + " = add i64 " + last + ", %a[i]\n"
    last = "%" + dst
    i += 1
  text

# Call, load `n` integers, and in each of `rounds` rounds add them all to s, then let `middle` make %m of %t.
-> int_free_loop(n, middle)
  text = "define i64 @kernel(ptr %p, i64 %rounds, i64 %x) noinline {\nentry:\n  %b = call i64 @other(i64 %x)\n" + int_free_load(n)
  text += "  br label %head\nhead:\n  %k = phi i64 \[ 0, %entry ], \[ %k1, %head ]\n  %s = phi i64 \[ %b, %entry ], \[ %m, %head ]\n"
  text += int_free_sum("t", "%s", n) + middle
  text += "  %k1 = add i64 %k, 1\n  %c = icmp slt i64 %k1, %rounds\n  br i1 %c, label %head, label %done\ndone:\n"
  text + int_free_sum("r", "%m", n) + "  ret i64 %r\n}\n"

# A loop that uses all of eight integers, which then go to a call
INT_FREE_ARGS = "define i64 @many(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h) noinline {\nentry:\n" + [
  "  %b2 = mul i64 %b, 2", "  %c2 = mul i64 %c, 3", "  %d2 = mul i64 %d, 4", "  %e2 = mul i64 %e, 5", "  %f2 = mul i64 %f, 6", "  %g2 = mul i64 %g, 7", "  %h2 = mul i64 %h, 8",
  "  %s1 = add i64 %a, %b2", "  %s2 = add i64 %s1, %c2", "  %s3 = add i64 %s2, %d2", "  %s4 = add i64 %s3, %e2", "  %s5 = add i64 %s4, %f2", "  %s6 = add i64 %s5, %g2", "  %s7 = add i64 %s6, %h2",
  "  ret i64 %s7\n}\n"].join("\n")
INT_FREE_ARGS_KERNEL = int_free_loop(8, INT_FREE_PLAIN).split("done:")[0] + "done:\n  %u = call i64 @many(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7)\n  %r = add i64 %u, %m\n  ret i64 %r\n}\n"

# The same integers before and after a loop over doubles
-> int_free_cycle(n)
  text = "define i64 @kernel(ptr %p, i64 %rounds, i64 %x) noinline {\nentry:\n" + int_free_load(n) + INT_FREE_CYCLE
  text + "  %b = add i64 %x, %extra\n" + int_free_sum("r", "%b", n) + "  ret i64 %r\n}\n"

# A @main that sets p\[i] = i + 1 and compares @kernel(p, 5, 40) with `want`
-> int_free_main(n, want)
  text = "\ndefine i32 @main() {\nentry:\n  %p = alloca i64, i64 [n], align 8\n"
  i = 0
  while i < n
    text += "  %q[i] = getelementptr i64, ptr %p, i64 [i]\n  store i64 [i + 1], ptr %q[i], align 8\n"
    i += 1
  text + "  %r = call i64 @kernel(ptr %p, i64 5, i64 40)\n  %ok = icmp eq i64 %r, [want]\n  %x = select i1 %ok, i32 0, i32 1\n  ret i32 %x\n}\n"

# Eight parameters that all live through a loop. A home that a later one arrives in would lose it.
INT_FREE_PARAMS = <<~LLVM
  define i64 @kernel(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %n) noinline {
  entry:
    br label %head
  head:
    %k = phi i64 \[ 0, %entry ], \[ %k1, %head ]
    %s = phi i64 \[ %h, %entry_h ], \[ %s7, %head ]
    %s1 = add i64 %s, %a
    %s2 = xor i64 %s1, %b
    %s3 = add i64 %s2, %c
    %s4 = xor i64 %s3, %d
    %s5 = add i64 %s4, %e
    %s6 = xor i64 %s5, %f
    %s7 = add i64 %s6, %g
    %k1 = add i64 %k, 1
    %more = icmp slt i64 %k1, %n
    br i1 %more, label %head, label %done
  done:
    %r1 = mul i64 %s7, 10
    %r2 = sub i64 %r1, %a
    %r3 = sub i64 %r2, %g
    ret i64 %r3
  }
  define i32 @main() {
  entry:
    %r = call i64 @kernel(i64 1, i64 2, i64 3, i64 4, i64 5, i64 6, i64 7, i64 4)
    %ok = icmp eq i64 %r, WANT
    %x = select i1 %ok, i32 0, i32 1
    ret i32 %x
  }
LLVM

-> int_free_params(want)
  INT_FREE_PARAMS.gsub("\[ %h, %entry_h ]", "\[ 0, %entry ]").gsub("WANT", want.to_s())

-> int_free_params_expected
  s = 0
  4.times ->
    s = ((((((s + 1) ^ 2) + 3) ^ 4) + 5) ^ 6) + 7
  s * 10 - 1 - 7

# What five rounds leave in s, which starts at 41
-> int_free_rounds(n, divisor, plus)
  s = 41
  5.times ->
    s = (s + n * (n + 1) / 2) / divisor + plus
  s

-> int_free_expected(n, divisor, plus)
  int_free_rounds(n, divisor, plus) + n * (n + 1) / 2

-> int_free_module(ir, func)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  fn_ir = ll_parse_function(ir, cinder_heap_str_ptr(wvalue_bits(ir) ## i64), info, info.fn_spans[func], false)
  cfg = CinderOptConfig.new(3)
  ll_opt_function(fn_ir, nil, cfg, true)
  LLA64FuncCompiler.new(fn_ir, info, true, cfg).compile().buf

# Loads and stores of x registers at \[sp, #n], other than saving and restoring x19..x28
-> int_free_stack_traffic(buf)
  count = 0
  i = 0
  while i < buf.len
    w = buf.read_u32_le(i)
    count += 1 if (w & 0xFF8003E0) == 0xF90003E0 && (w & 31) < 19
    i += 4
  count

-> int_free_word?(buf, word)
  i = 0
  while i < buf.len
    return true if buf.read_u32_le(i) == word
    i += 4
  false

-> int_free_runs?(ir, name)
  ccall("__w_mkdir_p", INT_FREE_TMP)
  path = INT_FREE_TMP + "/" + name + ".ll"
  write_file(path, ir)
  ok = true
  [0, 2, 3].each ->(level)
    bin = INT_FREE_TMP + "/" + name + "-O" + level.to_s()
    ok = false if !cinder_compile_inputs([path], bin, false, "", false, CinderOptConfig.new(level)) || !system("'" + bin + "'")
  ok

describe "Integers that live across blocks" ->
  it "stay in registers around a loop without calls" ->
    # More than the ten saved registers can hold
    expect(int_free_stack_traffic(int_free_module(int_free_loop(10, INT_FREE_PLAIN) + "declare i64 @other(i64)\n", 0))).to eq(0)

  it "keep their values when the loop makes a call, and when it does not" ->
    [6, 10, 13, 20].each ->(n)
      expect(int_free_runs?(int_free_loop(n, INT_FREE_PLAIN) + INT_FREE_OTHER + int_free_main(n, int_free_expected(n, 1, 1)), "plain[n]")).to eq(true)
      expect(int_free_runs?(int_free_loop(n, INT_FREE_CALL) + INT_FREE_OTHER + int_free_main(n, int_free_expected(n, 1, 1)), "call[n]")).to eq(true)

  it "keep their values when they become the arguments of a call" ->
    # 1 * 1 + 2 * 2 + ... + 8 * 8
    want = int_free_rounds(8, 1, 1) + 204
    expect(int_free_runs?(INT_FREE_ARGS_KERNEL + INT_FREE_ARGS + INT_FREE_OTHER + int_free_main(8, want), "args")).to eq(true)

  it "keep their values around a 128-bit division, which has fixed registers" ->
    [6, 10, 13, 20].each ->(n)
      expect(int_free_runs?(int_free_loop(n, INT_FREE_WIDE) + INT_FREE_OTHER + int_free_main(n, int_free_expected(n, 2, 0)), "wide[n]")).to eq(true)

  it "keep their values through a loop that becomes a search for a cycle" ->
    # FMOV x9, d0 starts the search. The integers do not keep the loop from it.
    expect(int_free_word?(int_free_module(int_free_cycle(16), 0), 0x9E660009)).to eq(true)
    [6, 13, 16, 20].each ->(n)
      expect(int_free_runs?(int_free_cycle(n) + int_free_main(n, 40 + n * (n + 1) / 2), "cycle[n]")).to eq(true)

  it "keep their values when they arrive as parameters" ->
    expect(int_free_runs?(int_free_params(int_free_params_expected()), "params")).to eq(true)
    system("rm -rf '" + INT_FREE_TMP + "'")
