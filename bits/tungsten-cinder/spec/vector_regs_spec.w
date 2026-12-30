# spec: compiled -- Cinder uses inline LLVM IR trampolines
# Vectors in registers on ARM64: the encodings, which registers a loop gets, and what a call leaves of them.
use spec
use ../lib/cinder

VEC_REGS_TMP = "/tmp/cinder-vector-regs-" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()

# `n` running sums and `n` steps, so 2n vectors are alive around the loop. Each round also turns the first three
# sums in a circle. %p holds the 2n vectors and then receives the sums.
-> vec_regs_kernel(n)
  load = ""
  phis = "  %k = phi i64 \[ 0, %entry ], \[ %k1, %body ]\n"
  step = ""
  store = ""
  from = [1, 2, 0]
  i = 0
  while i < n
    m = i + n
    load += "  %p[i] = getelementptr <2 x i64>, ptr %p, i64 [i]\n  %a[i] = load <2 x i64>, ptr %p[i], align 8\n"
    load += "  %q[i] = getelementptr <2 x i64>, ptr %p, i64 [m]\n  %s[i] = load <2 x i64>, ptr %q[i], align 8\n"
    back = i < 3 ? from[i] : i
    phis += "  %v[i] = phi <2 x i64> \[ %a[i], %entry ], \[ %w[back], %body ]\n"
    step += "  %w[i] = add <2 x i64> %v[i], %s[i]\n"
    store += "  store <2 x i64> %v[i], ptr %p[i], align 8\n"
    i += 1
  text = "define void @kernel(ptr %p, i64 %n) noinline {\nentry:\n" + load + "  br label %head\nhead:\n" + phis
  text += "  %c = icmp slt i64 %k, %n\n  br i1 %c, label %body, label %done\nbody:\n" + step
  text + "  %k1 = add i64 %k, 1\n  br label %head\ndone:\n" + store + "  ret void\n}\n"

# What the kernel leaves in 64-bit lane `lane` (0..2n-1) when lane j starts as j and lane j of the steps is 2n + j.
-> vec_regs_expected(n, rounds, lane)
  sums = Array.new(2 * n, 0)
  i = 0
  while i < 2 * n
    sums[i] = i
    i += 1
  r = 0
  while r < rounds
    next_sums = Array.new(2 * n, 0)
    i = 0
    while i < 2 * n
      src = i < 6 ? (i + 2) % 6 : i
      next_sums[i] = sums[src] + 2 * n + src
      i += 1
    sums = next_sums
    r += 1
  sums[lane]

-> vec_regs_words(ir, level, tune = nil)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  info.whole_vectors = true
  func = ll_parse_function(ir, cinder_heap_str_ptr(wvalue_bits(ir) ## i64), info, info.fn_spans[0], false)
  cfg = CinderOptConfig.new(level)
  if tune != nil
    cfg.mcpu = "apple-m3"
    cfg.mtune = tune
    cfg.bind_target("arm64", false)
  ll_opt_function(func, nil, cfg, true)
  buf = LLA64FuncCompiler.new(func, info, true, cfg).compile().buf
  out = []
  i = 0
  while i < buf.len
    out.push(buf.read_u32_le(i))
    i += 4
  out

# The d registers that `words` stores to the stack (or loads from it), by STP/STR or LDP/LDR.
-> vec_regs_stack_d(words, load)
  regs = []
  words.each ->(w)
    next if ((w >> 5) & 31) != 31
    if (w & 0xFFC00000) == (load ? 0x6D400000 : 0x6D000000)
      regs.push(w & 31)
      regs.push((w >> 10) & 31)
    elsif (w & 0xFFC00000) == (load ? 0xFD400000 : 0xFD000000)
      regs.push(w & 31)
  regs.sort()

describe "Vectors in ARM64 registers" ->
  it "encodes the instructions as the assembler does" ->
    a = CinderA64.new(256)
    a.fcmeq_2d(16, 22, 1); a.fcmge_2d(29, 15, 3); a.fcmgt_2d(10, 7, 23)
    a.cmgt_2d(1, 2, 3); a.cmge_2d(1, 2, 3); a.cmhi_2d(1, 2, 3); a.cmhs_2d(1, 2, 3)
    a.fminnm_2d(1, 2, 3); a.fmaxnm_2d(1, 2, 3); a.fmin_2d(1, 2, 3); a.fmax_2d(1, 2, 3)
    a.bsl_16b(1, 2, 3); a.bit_16b(1, 2, 3)
    a.ucvtf_2d(1, 2); a.fcvtzs_2d(1, 2); a.fcvtzu_2d(1, 2); a.fneg_2d(1, 2); a.fabs_2d(1, 2)
    a.frintm_2d(1, 2); a.frintp_2d(1, 2); a.frintz_2d(1, 2); a.frinta_2d(1, 2); a.frintn_2d(1, 2)
    a.mvn_16b(1, 2); a.ext8_16b(1, 2, 3); a.uminv_4s(1, 2); a.umov_x_lane1(1, 2)
    a.shl_2d(1, 2, 0); a.shl_2d(1, 2, 63); a.ushr_2d(1, 2, 1); a.ushr_2d(1, 2, 64)
    a.dup_2d_elt(1, 2, 0); a.dup_2d_elt(1, 2, 1); a.ins_d_x(1, 0, 2); a.ins_d_x(1, 1, 2)
    a.ins_d_d(1, 0, 2); a.ins_d_d(1, 1, 2); a.movi_ones_16b(1)
    expect(a.try_fmov_2d_imm?(4, ll_parse_f64_bits("1.9375"))).to eq(true)
    expect(a.try_fmov_2d_imm?(4, ll_parse_f64_bits("0.1"))).to eq(false)
    want = [
      0x4E61E6D0, 0x6E63E5FD, 0x6EF7E4EA,
      0x4EE33441, 0x4EE33C41, 0x6EE33441, 0x6EE33C41,
      0x4EE3C441, 0x4E63C441, 0x4EE3F441, 0x4E63F441,
      0x6E631C41, 0x6EA31C41,
      0x6E61D841, 0x4EE1B841, 0x6EE1B841, 0x6EE0F841, 0x4EE0F841,
      0x4E619841, 0x4EE18841, 0x4EE19841, 0x6E618841, 0x4E618841,
      0x6E205841, 0x6E034041, 0x6EB1A841, 0x4E183C41,
      0x4F405441, 0x4F7F5441, 0x6F7F0441, 0x6F400441,
      0x4E080441, 0x4E180441, 0x4E081C41, 0x4E181C41,
      0x6E080441, 0x6E180441, 0x6F07E7E1, 0x6F03F7E4
    ]
    expect(a.buf.len).to eq(want.size() * 4)
    i = 0
    while i < want.size()
      expect(a.buf.read_u32_le(i * 4)).to eq(want[i])
      i += 1

  it "reuses registers for disjoint bitwise pairs after a call" ->
    # 24 vector definitions but only two live inputs at a time.
    # Constant lane indices alone must not trigger scalarization.
    ir = "declare void @prepare()\ndefine i64 @pairs(ptr %a, ptr %b) {\nentry:\n  call void @prepare()\n"
    i = 0
    while i < 8
      ir += "  %p[i] = getelementptr i8, ptr %a, i64 [i * 16]\n"
      ir += "  %q[i] = getelementptr i8, ptr %b, i64 [i * 16]\n"
      ir += "  %x[i] = load <2 x i64>, ptr %p[i], align 8\n"
      ir += "  %y[i] = load <2 x i64>, ptr %q[i], align 8\n"
      ir += "  %z[i] = xor <2 x i64> %x[i], %y[i]\n"
      ir += "  store <2 x i64> %z[i], ptr %p[i], align 8\n"
      i += 1
    ir += "  %hi = extractelement <2 x i64> %z7, i64 1\n  ret i64 %hi\n}\n"
    [2, 3].each ->(level)
      xors = 0
      high = 0
      stack = 0
      vec_regs_words(ir, level).each ->(w)
        xors += 1 if (w & 0xFFE0FC00) == 0x6E201C00
        high += 1 if (w & 0xFFFFFC00) == 0x4E183C00
        stack += 1 if (w & 0xFF8003E0) == 0x3D8003E0
      expect(xors).to eq(8)
      expect(high).to eq(1)
      expect(stack).to eq(0)

  it "pairs two interleaved input streams and preserves ordered accesses" ->
    ir = <<~LLVM
      define void @pairs(ptr %a, ptr %b, ptr %out) {
      entry:
        %p = getelementptr i8, ptr %a, i64 16
        %q = getelementptr i8, ptr %b, i64 16
        %r = getelementptr i8, ptr %out, i64 16
        %a0 = load <2 x i64>, ptr %a, align 8
        %b0 = load <2 x i64>, ptr %b, align 8
        %a1 = load <2 x i64>, ptr %p, align 8
        %b1 = load <2 x i64>, ptr %q, align 8
        %x = xor <2 x i64> %a0, %b0
        %y = xor <2 x i64> %a1, %b1
        store <2 x i64> %x, ptr %out, align 8
        store <2 x i64> %y, ptr %r, align 8
        ret void
      }
    LLVM
    ordered = ir.gsub("%b0 = load ", "%b0 = load volatile ").gsub("store <", "store volatile <")
    gap = ir.gsub("i64 16", "i64 32")
    cases = [[ir, 3, "apple-m3-max", 2, 1], [ordered, 3, "apple-m3", 0, 0], [gap, 3, "apple-m3", 0, 0],
             [ir, 2, "apple-m3", 0, 0], [ir, 3, "generic", 0, 0]]
    cases.each ->(row)
      loads = 0
      stores = 0
      vec_regs_words(row[0], row[1], row[2]).each ->(w)
        loads += 1 if (w & 0xFFC00000) == 0xAD400000
        stores += 1 if (w & 0xFFC00000) == 0xAD000000
      expect(loads).to eq(row[3])
      expect(stores).to eq(row[4])

  it "keeps a loop's vectors in registers" ->
    [2, 3].each ->(level)
      words = vec_regs_words(vec_regs_kernel(12), level)
      on_stack = 0
      words.each ->(w)
        # LDR or STR of a q register at \[sp, #n]
        on_stack += 1 if (w & 0xFF8003E0) == 0x3D8003E0
      expect(on_stack).to eq(0)

  it "saves and restores the low halves of v8 to v15" ->
    [2, 3].each ->(level)
      words = vec_regs_words(vec_regs_kernel(14), level)
      expect(vec_regs_stack_d(words, false)).to eq([8, 9, 10, 11, 12, 13, 14, 15])
      expect(vec_regs_stack_d(words, true)).to eq([8, 9, 10, 11, 12, 13, 14, 15])

  it "keeps the caller's doubles and vectors across a call" ->
    # The caller's loop holds eight doubles, which live in d8..d15, and two vectors, of which a call would keep
    # only the low halves there. The kernel uses every register.
    n = 14
    phis = ""
    step = ""
    sum = ""
    i = 0
    while i < 8
      phis += "  %d[i] = phi double \[ [i].0, %entry ], \[ %e[i], %loop ]\n"
      step += "  %e[i] = fadd double %d[i], [i + 1].0\n"
      sum += "  %z[i + 1] = fadd double %z[i], %e[i]\n"
      i += 1
    main = <<~LLVM
      define i32 @main() {
      entry:
        %p = alloca i64, i64 LANES, align 16
        br label %fill
      fill:
        %f = phi i64 [ 0, %entry ], [ %f1, %fill ]
        %fp = getelementptr i64, ptr %p, i64 %f
        store i64 %f, ptr %fp, align 8
        %f1 = add i64 %f, 1
        %fc = icmp slt i64 %f1, LANES
        br i1 %fc, label %fill, label %ready
      ready:
        %first = load <2 x i64>, ptr %p, align 8
        br label %loop
      loop:
        %r = phi i64 [ 0, %ready ], [ %r1, %loop ]
        %v = phi <2 x i64> [ %first, %ready ], [ %w, %loop ]
    LLVM
    ir = vec_regs_kernel(n) + main.gsub("LANES", (4 * n).to_s()) + "\n" + phis.gsub("%entry", "%ready") + step + <<~LLVM
        call void @kernel(ptr %p, i64 3)
        %w = add <2 x i64> %v, <i64 10, i64 100>
        %r1 = add i64 %r, 1
        %rc = icmp slt i64 %r1, 4
        br i1 %rc, label %loop, label %done
      done:
        %z0 = fadd double 0.0, 0.0
    LLVM
    # The doubles end at sum(i) + 4 * sum(i + 1) = 28 + 144, the vector at 0 + 40 and 1 + 400.
    ir += "\n" + sum + <<~LLVM
        %okd = fcmp oeq double %z8, 172.0
        %lo = extractelement <2 x i64> %w, i64 0
        %hi = extractelement <2 x i64> %w, i64 1
        %oklo = icmp eq i64 %lo, 40
        %okhi = icmp eq i64 %hi, 401
        %t1 = and i1 %okd, %oklo
        %t2 = and i1 %t1, %okhi
    LLVM
    ir += "\n"
    # Every lane the kernel wrote.
    i = 0
    while i < 2 * n
      ir += "  %gp[i] = getelementptr i64, ptr %p, i64 [i]\n  %g[i] = load i64, ptr %gp[i], align 8\n"
      ir += "  %h[i] = icmp eq i64 %g[i], [vec_regs_expected(n, 12, i)]\n  %t[i + 3] = and i1 %t[i + 2], %h[i]\n"
      i += 1
    ir += "  %x = select i1 %t[2 * n + 2], i32 0, i32 1\n  ret i32 %x\n}\n"
    ccall("__w_mkdir_p", VEC_REGS_TMP)
    path = VEC_REGS_TMP + "/calls.ll"
    write_file(path, ir)
    [0, 2, 3].each ->(level)
      bin = VEC_REGS_TMP + "/calls-O" + level.to_s()
      expect(cinder_compile_inputs([path], bin, false, "", false, CinderOptConfig.new(level))).to eq(true)
      expect(system("'" + bin + "'")).to eq(true)
    system("rm -rf '" + VEC_REGS_TMP + "'")
