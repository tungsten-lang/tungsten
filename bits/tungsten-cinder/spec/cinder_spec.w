# Cinder (`bits/tungsten-cinder`) specification suite:
#   1. ARM64 & x86_64 machine-code assemblers (`CinderA64`, `CinderX64`)
#   2. Cross-platform WIRE IR parser, optimizer, and in-process JIT (`arm64` & `x86_64`),
#      including IEEE-754 binary16 `Float16Array` (`ebits=-16`) and non-zero `WArray->start`
#      slice offsets
#   3. Pure-Tungsten Mach-O 64 (`MH_OBJECT`) & ELF64 (`ET_REL`) binary object writers
#   4. Self-hosted Mach-O 64 (`MH_EXECUTE` + SHA-256 `CS_SuperBlob`) & ELF64 (`ET_DYN` PIE)
#      direct executable linkers (zero invocations of `clang`, `ld`, or `codesign`)
#
# spec: compiled -- Cinder uses inline LLVM IR trampolines (`ll <<~IR`) for in-process JIT
# invocation and zero-copy byte buffer I/O.

use spec
use ../lib/cinder

-> cinder_spec_tmp_dir
  base = env("TMPDIR")
  base = "/tmp" if base == nil || base == ""
  base = base.slice(0, base.size() - 1) if base.ends_with?("/")
  dir = base + "/cinder-spec-" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()
  ccall("__w_mkdir_p", dir)
  dir

CINDER_SPEC_TMP = cinder_spec_tmp_dir()

# Simulate a sliced `WArray` view (`start > 0`) by setting `arr->start` (`i32` at +4) and `arr->size` (`i32` at +8).
fn cinder_spec_set_warray_start_size(arr_wv, new_start, new_size) (i64 i64 i64) i64
  ll <<~IR
    %p = and i64 %arr_wv, 281474976710648
    %ptr = inttoptr i64 %p to ptr
    %st = getelementptr i8, ptr %ptr, i64 4
    %sp = getelementptr i8, ptr %ptr, i64 8
    %st32 = trunc i64 %new_start to i32
    %sp32 = trunc i64 %new_size to i32
    store i32 %st32, ptr %st, align 4
    store i32 %sp32, ptr %sp, align 4
    ret i64 0
  IR

describe "Cinder host & assemblers" ->
  it "detects host OS, architecture, and JIT readiness" ->
    os = cinder_host_os()
    arch = cinder_host_arch()
    expect(os == "macos" || os == "linux").to eq(true)
    expect(arch == "arm64" || arch == "x86_64").to eq(true)
    expect(cinder_jit_ready?()).to eq(true)

  it "encodes ARM64 instructions, immediates, branches, and relocations" ->
    a = CinderA64.new(64)
    l_skip = a.new_label()
    a.mov_imm64(R_X0, 0x123456789ABCDEF0)
    a.b(l_skip)
    a.nop()
    a.bind(l_skip)
    a.addr_sym_got(R_X1, "ext_var", 8)
    a.ret()
    expect(a.patch_fixups()).to eq(true)
    expect(a.byte_len() > 20).to eq(true)
    expect(a.rel_off.size()).to eq(2)

  it "encodes NEON bit counts, widening sums and logical operations" ->
    a = CinderA64.new(64)
    st = A64AsmState.new(a)
    st.assemble_text("cnt.16b v0, v0\nuadalp.8h v4, v0\nadd.8h v4, v4, v6\nuaddlv.8h s0, v4\nfmov w0, s0\neor.16b v4, v4, v4\nand.16b v0, v0, v4")
    a.uaddlv_16b(R_D0, R_D0)
    expected = [0x4E205800, 0x6E206804, 0x4E668484, 0x6E703880, 0x1E260000, 0x6E241C84, 0x4E241C00, 0x6E303800]
    expect(a.byte_len()).to eq(expected.size() * 4)
    i = 0
    while i < expected.size()
      expect(a.buf.read_u32_le(i * 4)).to eq(expected[i])
      i += 1

  it "keeps only call-free temporaries in scratch GPRs around assembly" ->
    ir = <<~LLVM
      define i64 @around(i64 %n) {
      entry:
        %before = add i64 %n, 1
        %across = xor i64 %before, 5
        %arg = add i64 %n, 2
        %out = call i64 asm sideeffect "mov $0, $1", "=r,r,~{x13}"(i64 %arg)
        %after = add i64 %out, 3
        %sum = add i64 %after, %across
        ret i64 %sum
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_assign_stack_slots(fn_ir)
    fc = LLA64FuncCompiler.new(fn_ir, info, true, CinderOptConfig.new(3))
    fc.compute_layout()
    expect(fc.has_inline_asm).to eq(true)
    ["before", "across", "arg", "out", "after"].each ->(name)
      reg = fc.slot_reg_g[fn_ir.val_slot[fn_ir.val_map[name]]]
      expect([R_X8, R_X13, R_X14, R_X15].include?(reg)).to eq(name == "before" || name == "after")


  it "encodes x86_64 REX/ModRM/SIB instructions, branches, SSE2, and ELF relocations" ->
    x = CinderX64.new(64)
    l_done = x.new_label()
    x.push_r(X64_RBP)
    x.mov_rr(X64_RBP, X64_RSP)
    x.sub_ri(X64_RSP, 32)
    x.mov_imm64(X64_RAX, 0x123456789ABCDEF0)
    x.store64(X64_RAX, X64_RSP, 0)
    x.load64(X64_R12, X64_RSP, 0)
    x.store64(X64_R12, X64_R13, 0)
    x.addr_sym_got(X64_RCX, "g_ext", 8)
    x.jmp(l_done)
    x.ud2()
    x.bind(l_done)
    x.add_ri(X64_RSP, 32)
    x.pop_r(X64_RBP)
    x.ret()
    expect(x.patch_fixups()).to eq(true)
    expect(x.byte_len() > 40).to eq(true)
    expect(x.rel_off.size()).to eq(1)
    expect(x.rel_kind[0]).to eq(CREL_X64_GOTPCREL)

describe "Cinder cross-platform WIRE IR JIT" ->
  it "materializes comparisons reused after an adjacent conditional branch" ->
    [false, true].each ->(floating)
      wf = WireFunc.new("reuse_cmp", ["x"], [:i64], [0], :i64, :wvalue_ret_i64)
      yes = wf.new_block("yes")
      no = wf.new_block("no")
      cond = -1
      if floating
        x = wf.emit_un(:sitofp_i64_f64, 0, :f64)
        cond = wf.emit_cmp(:fcmp_f64, :olt, x, wf.emit_const_f64(~5.0))
      else
        cond = wf.emit_cmp(:icmp_i64, :slt, 0, wf.emit_const_i64(5))
      wf.emit_cond_br(cond, yes, no)
      wf.set_block(yes)
      wf.emit_ret(wf.emit_bin(:add_i64, cond, wf.emit_const_i64(10)))
      wf.set_block(no)
      wf.emit_ret(wf.emit_bin(:add_i64, cond, wf.emit_const_i64(20)))
      fp = wire_compile_func_opt(wf, CinderOptConfig.new(0))[0]
      expect(cinder_raw_call1(fp, 4)).to eq(11)
      expect(cinder_raw_call1(fp, 5)).to eq(20)

  it "parses, optimizes, cross-encodes (ARM64 + x86_64), and JIT-executes WIRE IR" ->
    ir_txt = <<~WIRE
      function wire_sum_sq(a:f32[], n:i64) -> f64
        __entry:
          %vs.0 = alloca_f64
          %vs.1 = alloca_i64
          %p0 = arr_data_ptr %a ebits=-32
          %z0 = const_f64 0.0
          store_double %z0 ptr=%vs.0
          %z1 = const_i64 0
          store_i64 %z1 ptr=%vs.1
          br %while.cond
        while.cond:
          %i = load_i64 ptr=%vs.1
          %cmp = icmp_i64 slt %i %n
          cond_br %cmp %while.body %while.end
        while.body:
          %s = load_double ptr=%vs.0
          %idx = load_i64 ptr=%vs.1
          %v = typed_array_get_inline %p0 %idx ebits=-32
          %sq = fmul_f64 %v %v
          %ns = fadd_f64 %s %sq
          store_double %ns ptr=%vs.0
          %one = const_i64 1
          %ni = add_i64 %idx %one
          store_i64 %ni ptr=%vs.1
          br %while.cond
        while.end:
          %out = load_double ptr=%vs.0
          ret_f64 %out
    WIRE
    mod = wire_parse_text(ir_txt)
    wf = mod.functions[0]
    wf.abi = :wvalue_ret_f64
    wire_opt_func(wf)

    a64_enc = wire_encode_func_for_arch(wf, "arm64")
    x64_enc = wire_encode_func_for_arch(wf, "x86_64")
    expect(a64_enc[0] && a64_enc[1].len > 64).to eq(true)
    expect(x64_enc[0] && x64_enc[1].len > 64).to eq(true)

    cr = wire_compile_func(wf)
    expect(cr[0] != 0).to eq(true)

    arr = f32[64]
    idx = 0
    exp_sum = ~0.0
    while idx < 64
      fv = (idx - 16).to_f() * ~0.5
      arr[idx] = fv ## f32
      exp_sum += (arr[idx] ## f64) * (arr[idx] ## f64)
      idx += 1
    got = wvalue_from_bits(cinder_raw_call2(cr[0], wvalue_bits(arr) ## i64, wvalue_bits(64) ## i64))
    expect(got).to eq(exp_sum)

  it "honors non-zero WArray->start on sliced TypedArray views" ->
    slice_ir = <<~WIRE
      function slice_sum(a:f64[]) -> f64
        __entry:
          %vs.0 = alloca_f64
          %vs.1 = alloca_i64
          %p0 = arr_data_ptr %a ebits=-64
          %len = array_size_raw %a
          %z0 = const_f64 0.0
          store_double %z0 ptr=%vs.0
          %z1 = const_i64 0
          store_i64 %z1 ptr=%vs.1
          br %lp
        lp:
          %i = load_i64 ptr=%vs.1
          %cmp = icmp_i64 slt %i %len
          cond_br %cmp %bd %ex
        bd:
          %s = load_double ptr=%vs.0
          %idx = load_i64 ptr=%vs.1
          %v = typed_array_get_inline %p0 %idx ebits=-64
          %ns = fadd_f64 %s %v
          store_double %ns ptr=%vs.0
          %one = const_i64 1
          %ni = add_i64 %idx %one
          store_i64 %ni ptr=%vs.1
          br %lp
        ex:
          %out = load_double ptr=%vs.0
          ret_f64 %out
    WIRE
    mod = wire_parse_text(slice_ir)
    wf = mod.functions[0]
    wf.abi = :wvalue_ret_f64
    wire_opt_func(wf)
    cr = wire_compile_func(wf)
    expect(cr[0] != 0).to eq(true)

    ta_buf = f64[8]
    ta_buf[0] = ~100.0; ta_buf[1] = ~200.0
    ta_buf[2] = ~10.0;  ta_buf[3] = ~20.0; ta_buf[4] = ~30.0
    cinder_spec_set_warray_start_size(wvalue_bits(ta_buf) ## i64, 2, 3)
    got = wvalue_from_bits(cinder_raw_call1(cr[0], wvalue_bits(ta_buf) ## i64))
    cinder_spec_set_warray_start_size(wvalue_bits(ta_buf) ## i64, 0, 8)
    expect(got).to eq(~60.0)

  it "executes Float16Array (IEEE-754 binary16) round-trip in JIT machine code" ->
    f16_ir = <<~WIRE
      function f16_rw(a:f16[], x:f64) -> f64
        __entry:
          %p0 = arr_data_ptr %a ebits=-16
          %i0 = const_i64 0
          %i1 = const_i64 1
          %nx = fneg_f64 %x
          typed_array_set_inline %p0 %i0 %x ebits=-16
          typed_array_set_inline %p0 %i1 %nx ebits=-16
          %r0 = typed_array_get_inline %p0 %i0 ebits=-16
          %r1 = typed_array_get_inline %p0 %i1 ebits=-16
          %d = fsub_f64 %r0 %r1
          ret_f64 %d
    WIRE
    mod = wire_parse_text(f16_ir)
    wf = mod.functions[0]
    wf.abi = :wvalue_ret_f64

    a64_enc = wire_encode_func_for_arch(wf, "arm64")
    x64_enc = wire_encode_func_for_arch(wf, "x86_64")
    expect(a64_enc[0] && x64_enc[0]).to eq(true)

    cr = wire_compile_func(wf)
    expect(cr[0] != 0).to eq(true)
    f16_backing = u16[8]
    got = wvalue_from_bits(cinder_raw_call2(cr[0], wvalue_bits(f16_backing) ## i64, wvalue_bits(~3.5) ## i64))
    expect(got).to eq(~7.0)

  it "separates blazing-fast Tier-1 baseline compile from Tier-2 optimizing pass replacement without mutating WireFunc" ->
    ir_txt = <<~WIRE
      function dot_tiered(a:f32[], b:f32[], n:i64) -> f64
        __entry:
          %vs.0 = alloca_f64
          %vs.1 = alloca_i64
          %pa = arr_data_ptr %a ebits=-32
          %pb = arr_data_ptr %b ebits=-32
          %z0 = const_f64 0.0
          store_double %z0 ptr=%vs.0
          %z1 = const_i64 0
          store_i64 %z1 ptr=%vs.1
          br %lp
        lp:
          %i = load_i64 ptr=%vs.1
          %cmp = icmp_i64 slt %i %n
          cond_br %cmp %bd %ex
        bd:
          %s = load_double ptr=%vs.0
          %idx = load_i64 ptr=%vs.1
          %va = typed_array_get_inline %pa %idx ebits=-32
          %vb = typed_array_get_inline %pb %idx ebits=-32
          %p = fmul_f64 %va %vb
          %ns = fadd_f64 %s %p
          store_double %ns ptr=%vs.0
          %one = const_i64 1
          %ni = add_i64 %idx %one
          store_i64 %ni ptr=%vs.1
          br %lp
        ex:
          %out = load_double ptr=%vs.0
          ret_f64 %out
    WIRE
    wf = wire_parse_text(ir_txt).functions[0]
    wf.abi = :wvalue_ret_f64
    entry_insts_before = wf.blocks[0].insts.size()

    a64_t1 = wire_encode_func_for_arch_tier(wf, "arm64", 1)
    a64_t2 = wire_encode_func_for_arch_tier(wf, "arm64", 2)
    x64_t1 = wire_encode_func_for_arch_tier(wf, "x86_64", 1)
    x64_t2 = wire_encode_func_for_arch_tier(wf, "x86_64", 2)
    expect(a64_t1[0] && a64_t2[0] && x64_t1[0] && x64_t2[0]).to eq(true)
    expect(wf.blocks[0].insts.size()).to eq(entry_insts_before)

    t1 = wire_compile_func_tier(wf, 1)
    t2 = wire_compile_func_tier(wf, 2)
    expect(t1[0] != 0 && t2[0] != 0 && t1[0] != t2[0]).to eq(true)

    va = f32[37]; vb = f32[37]
    k = 0; exp = ~0.0
    while k < 37
      va[k] = ((k - 9).to_f() * ~0.25) ## f32
      vb[k] = ((k % 7).to_f() * ~0.5) ## f32
      exp += (va[k] ## f64) * (vb[k] ## f64)
      k += 1
    r1 = wvalue_from_bits(cinder_raw_call3(t1[0], wvalue_bits(va) ## i64, wvalue_bits(vb) ## i64, wvalue_bits(37) ## i64))
    r2 = wvalue_from_bits(cinder_raw_call3(t2[0], wvalue_bits(va) ## i64, wvalue_bits(vb) ## i64, wvalue_bits(37) ## i64))
    expect(r1).to eq(exp)
    expect(r2).to eq(exp)

  it "fuses straight-line 4-limb u256 carry and borrow chains into hardware adds/adcs/subs/sbcs on ARM64 & x86_64" ->
    wf_add = WireFunc.new("u256_add", ["out", "a", "b"], [:arr, :arr, :arr], [64, 64, 64], :i64, :wvalue_ret_i64)
    po = wf_add.emit_arr_ptr(0, 64)
    pa = wf_add.emit_arr_ptr(1, 64)
    pb = wf_add.emit_arr_ptr(2, 64)
    c_prev = -1
    limb = 0
    while limb < 4
      iv = wf_add.emit_const_i64(limb)
      ai = wf_add.emit_ta_get(pa, iv, 64)
      bi = wf_add.emit_ta_get(pb, iv, 64)
      if limb == 0
        s0 = wf_add.emit_bin(:add_i64, ai, bi, :i64)
        c_prev = wf_add.emit_addcarry_u64(ai, bi)
        wf_add.emit_ta_set(po, iv, s0, 64)
      else
        tk = wf_add.emit_bin(:add_i64, ai, bi, :i64)
        c1 = wf_add.emit_addcarry_u64(ai, bi)
        sk = wf_add.emit_bin(:add_i64, tk, c_prev, :i64)
        c2 = wf_add.emit_addcarry_u64(tk, c_prev)
        c_prev = wf_add.emit_bin(:add_i64, c1, c2, :i64)
        wf_add.emit_ta_set(po, iv, sk, 64)
      limb += 1
    wf_add.emit_ret(c_prev)

    wf_opt_chk = wf_add.clone()
    wire_run_tier2_passes(wf_opt_chk)
    adcs_cnt = 0
    wf_opt_chk.blocks[0].insts.each ->(ins)
      adcs_cnt += 1 if ins.op == :adcs_u64
    expect(adcs_cnt).to eq(3)

    expect(wire_encode_func_for_arch_tier(wf_add, "arm64", 2)[0]).to eq(true)
    expect(wire_encode_func_for_arch_tier(wf_add, "x86_64", 2)[0]).to eq(true)
    cr_t1 = wire_compile_func_tier(wf_add, 1)
    cr_t2 = wire_compile_func_tier(wf_add, 2)

    out1 = u64[4]
    out2 = u64[4]
    a_u = u64[4]
    b_u = u64[4]
    # Ripple carry across all 4 limbs: (2^256 - 1) + 1 == 2^256 (carry=1, all limbs=0)
    a_u[0] = (-1) ## u64
    a_u[1] = (-1) ## u64
    a_u[2] = (-1) ## u64
    a_u[3] = (-1) ## u64
    b_u[0] = 1 ## u64
    b_u[1] = 0 ## u64
    b_u[2] = 0 ## u64
    b_u[3] = 0 ## u64
    cout1 = cinder_raw_call3(cr_t1[0], wvalue_bits(out1) ## i64, wvalue_bits(a_u) ## i64, wvalue_bits(b_u) ## i64)
    cout2 = cinder_raw_call3(cr_t2[0], wvalue_bits(out2) ## i64, wvalue_bits(a_u) ## i64, wvalue_bits(b_u) ## i64)
    expect(cout1).to eq(1)
    expect(cout2).to eq(1)
    expect([out2[0] ## i64, out2[1] ## i64, out2[2] ## i64, out2[3] ## i64]).to eq([0, 0, 0, 0])

    # Straight-line 4-limb u256_sub borrow ripple: 0 - 1 == borrow=1, all limbs = 0xFFFFFFFFFFFFFFFF
    wf_sub = WireFunc.new("u256_sub", ["out", "a", "b"], [:arr, :arr, :arr], [64, 64, 64], :i64, :wvalue_ret_i64)
    spo = wf_sub.emit_arr_ptr(0, 64)
    spa = wf_sub.emit_arr_ptr(1, 64)
    spb = wf_sub.emit_arr_ptr(2, 64)
    b_prev = -1
    limb = 0
    while limb < 4
      iv = wf_sub.emit_const_i64(limb)
      ai = wf_sub.emit_ta_get(spa, iv, 64)
      bi = wf_sub.emit_ta_get(spb, iv, 64)
      if limb == 0
        d0 = wf_sub.emit_bin(:sub_i64, ai, bi, :i64)
        b_prev = wf_sub.emit_subborrow_u64(ai, bi)
        wf_sub.emit_ta_set(spo, iv, d0, 64)
      else
        dk = wf_sub.emit_bin(:sub_i64, ai, bi, :i64)
        b1 = wf_sub.emit_subborrow_u64(ai, bi)
        sk = wf_sub.emit_bin(:sub_i64, dk, b_prev, :i64)
        b2 = wf_sub.emit_subborrow_u64(dk, b_prev)
        b_prev = wf_sub.emit_bin(:add_i64, b1, b2, :i64)
        wf_sub.emit_ta_set(spo, iv, sk, 64)
      limb += 1
    wf_sub.emit_ret(b_prev)
    expect(wire_encode_func_for_arch_tier(wf_sub, "arm64", 2)[0]).to eq(true)
    expect(wire_encode_func_for_arch_tier(wf_sub, "x86_64", 2)[0]).to eq(true)
    cs_t2 = wire_compile_func_tier(wf_sub, 2)
    z_u = u64[4]
    bout = cinder_raw_call3(cs_t2[0], wvalue_bits(out2) ## i64, wvalue_bits(z_u) ## i64, wvalue_bits(b_u) ## i64)
    expect(bout).to eq(1)
    expect([out2[0] ## i64, out2[1] ## i64, out2[2] ## i64, out2[3] ## i64]).to eq([-1, -1, -1, -1])

  it "executes 4x-unrolled hardware carry loops (add_limbs, sub_limbs, mul1_limbs, addmul1_limbs) on odd limb counts" ->
    # 1. add_limbs (n = 19 = 4 quads + 3 tail limbs!)
    wf_al = WireFunc.new("add_limbs", ["out", "a", "b", "n"], [:arr, :arr, :arr, :i64], [64, 64, 64, 0], :i64, :wvalue_ret_i64)
    sl_c = wf_al.new_slot(:i64, "c")
    sl_i = wf_al.new_slot(:i64, "i")
    po = wf_al.emit_arr_ptr(0, 64); pa = wf_al.emit_arr_ptr(1, 64); pb = wf_al.emit_arr_ptr(2, 64)
    z = wf_al.emit_const_i64(0); one = wf_al.emit_const_i64(1)
    wf_al.emit_store_slot(sl_c, z); wf_al.emit_store_slot(sl_i, z)
    b_c = wf_al.new_block("cond"); b_b = wf_al.new_block("body"); b_e = wf_al.new_block("end")
    wf_al.emit_br(b_c)
    wf_al.set_block(b_c)
    iv = wf_al.emit_load_slot(sl_i)
    wf_al.emit_cond_br(wf_al.emit_cmp(:icmp_i64, :slt, iv, 3), b_b, b_e)
    wf_al.set_block(b_b)
    ib = wf_al.emit_load_slot(sl_i); cb = wf_al.emit_load_slot(sl_c)
    ai = wf_al.emit_ta_get(pa, ib, 64); bi = wf_al.emit_ta_get(pb, ib, 64)
    t1 = wf_al.emit_bin(:add_i64, ai, bi, :i64); c1 = wf_al.emit_addcarry_u64(ai, bi)
    s2 = wf_al.emit_bin(:add_i64, t1, cb, :i64); c2 = wf_al.emit_addcarry_u64(t1, cb)
    wf_al.emit_ta_set(po, ib, s2, 64)
    wf_al.emit_store_slot(sl_c, wf_al.emit_bin(:add_i64, c1, c2, :i64))
    wf_al.emit_store_slot(sl_i, wf_al.emit_bin(:add_i64, ib, one, :i64))
    wf_al.emit_br(b_c)
    wf_al.set_block(b_e)
    wf_al.emit_ret(wf_al.emit_load_slot(sl_c))

    # 2. addmul1_limbs: out[i] = out[i] + a[i] * w + c
    wf_am = WireFunc.new("addmul1_limbs", ["out", "a", "w", "n"], [:arr, :arr, :i64, :i64], [64, 64, 0, 0], :i64, :wvalue_ret_i64)
    mc = wf_am.new_slot(:i64, "c"); mi = wf_am.new_slot(:i64, "i")
    mpo = wf_am.emit_arr_ptr(0, 64); mpa = wf_am.emit_arr_ptr(1, 64)
    mz = wf_am.emit_const_i64(0); mone = wf_am.emit_const_i64(1)
    wf_am.emit_store_slot(mc, mz); wf_am.emit_store_slot(mi, mz)
    mc_b = wf_am.new_block("cond"); mb_b = wf_am.new_block("body"); me_b = wf_am.new_block("end")
    wf_am.emit_br(mc_b)
    wf_am.set_block(mc_b)
    miv = wf_am.emit_load_slot(mi)
    wf_am.emit_cond_br(wf_am.emit_cmp(:icmp_i64, :slt, miv, 3), mb_b, me_b)
    wf_am.set_block(mb_b)
    mib = wf_am.emit_load_slot(mi); mcb = wf_am.emit_load_slot(mc)
    moi = wf_am.emit_ta_get(mpo, mib, 64); mai = wf_am.emit_ta_get(mpa, mib, 64)
    mlo = wf_am.emit_bin(:mul_i64, mai, 2, :i64); mhi = wf_am.emit_mulhi_u64(mai, 2)
    ms1 = wf_am.emit_bin(:add_i64, moi, mlo, :i64); mc1 = wf_am.emit_addcarry_u64(moi, mlo)
    ms2 = wf_am.emit_bin(:add_i64, ms1, mcb, :i64); mc2 = wf_am.emit_addcarry_u64(ms1, mcb)
    wf_am.emit_ta_set(mpo, mib, ms2, 64)
    wf_am.emit_store_slot(mc, wf_am.emit_bin(:add_i64, wf_am.emit_bin(:add_i64, mhi, mc1, :i64), mc2, :i64))
    wf_am.emit_store_slot(mi, wf_am.emit_bin(:add_i64, mib, mone, :i64))
    wf_am.emit_br(mc_b)
    wf_am.set_block(me_b)
    wf_am.emit_ret(wf_am.emit_load_slot(mc))

    expect(wire_encode_func_for_arch_tier(wf_al, "arm64", 2)[0] && wire_encode_func_for_arch_tier(wf_al, "x86_64", 2)[0]).to eq(true)
    expect(wire_encode_func_for_arch_tier(wf_am, "arm64", 2)[0] && wire_encode_func_for_arch_tier(wf_am, "x86_64", 2)[0]).to eq(true)

    fp_al = wire_compile_func_tier(wf_al, 2)[0]
    fp_am = wire_compile_func_tier(wf_am, 2)[0]

    nl = 19
    ta_a = u64[nl]; ta_b = u64[nl]; ta_o = u64[nl]
    big_a = 0 ## int
    big_b = 0 ## int
    mask64 = ((1 ## int) << 64) - 1
    li = 0
    while li < nl
      va_u = (((li + 1) ## int) * (0x9E3779B97F4A7C15 ## int) + (0xFFFFFFFFFFFFFFF0 ## int)) & mask64
      vb_u = (((li + 3) ## int) * (0xBF58476D1CE4E5B9 ## int) + (0x7FFFFFFFFFFFFFFF ## int)) & mask64
      ta_a[li] = (va_u >= ((1 ## int) << 63) ? (va_u - ((1 ## int) << 64)) : va_u) ## u64
      ta_b[li] = (vb_u >= ((1 ## int) << 63) ? (vb_u - ((1 ## int) << 64)) : vb_u) ## u64
      big_a = big_a | (va_u << (li * 64))
      big_b = big_b | (vb_u << (li * 64))
      li += 1
    c_al = cinder_raw_call4(fp_al, wvalue_bits(ta_o) ## i64, wvalue_bits(ta_a) ## i64, wvalue_bits(ta_b) ## i64, nl ## i64)
    got_sum = (c_al ## int) << (nl * 64)
    li = 0
    while li < nl
      raw_l = ta_o[li] ## i64
      ul = raw_l < 0 ? ((raw_l ## int) + ((1 ## int) << 64)) : (raw_l ## int)
      got_sum = got_sum | (ul << (li * 64))
      li += 1
    expect(got_sum).to eq(big_a + big_b)

    # Now run `addmul1_limbs(ta_o, ta_a, w, 19)` with max limb `w = 2^64 - 1` (`-1 ## i64`)!
    w_max = mask64
    c_am = cinder_raw_call4(fp_am, wvalue_bits(ta_o) ## i64, wvalue_bits(ta_a) ## i64, -1 ## i64, nl ## i64)
    uc_am = c_am < 0 ? ((c_am ## int) + ((1 ## int) << 64)) : (c_am ## int)
    got_am = uc_am << (nl * 64)
    li = 0
    while li < nl
      raw_l = ta_o[li] ## i64
      ul = raw_l < 0 ? ((raw_l ## int) + ((1 ## int) << 64)) : (raw_l ## int)
      got_am = got_am | (ul << (li * 64))
      li += 1
    exp_am = ((big_a + big_b) & (((1 ## int) << (nl * 64)) - 1)) + big_a * w_max
    expect(got_am).to eq(exp_am)

describe "Cinder binary object writers & AOT native compiler" ->
  it "emits valid Mach-O 64 and ELF64 relocatable .o files from LLVM IR" ->
    mini_ll = <<~LLVM
      @g_counter = internal global i64 40, align 8
      define i64 @add_two(i64 %x) {
      entry:
        %p = getelementptr inbounds i64, ptr @g_counter, i64 0
        %v = load i64, ptr %p, align 8
        %r = add i64 %v, %x
        ret i64 %r
      }
    LLVM
    macho_bytes = cinder_compile_ll_a64(mini_ll, true).build_bytes()
    elf_a64_bytes = cinder_compile_ll_a64(mini_ll, false).build_bytes()
    elf_x64_bytes = cinder_compile_ll_x64(mini_ll).build_bytes()

    expect(macho_bytes.read_u32_le(0)).to eq(0xFEEDFACF)
    expect(elf_a64_bytes.read_u32_le(0)).to eq(0x464C457F)
    expect(elf_x64_bytes.read_u32_le(0)).to eq(0x464C457F)

  it "compiles and links a multi-feature Tungsten program to a native binary without clang" ->
    src_path = CINDER_SPEC_TMP + "/aot_prog.w"
    bin_path = CINDER_SPEC_TMP + "/aot_prog"
    prog = <<~WPROG
      + BoxVal
        rw :v
        -> new(@v)
          nil

      -> many_args(a, b, c, d, e, f, g, h, i, j, k)
        a + b + c + d + e + f + g + h + i + j + k

      -> fib_iter(n)
        a = 0
        b = 1
        idx = 0
        while idx < n
          nxt = a + b
          a = b
          b = nxt
          idx += 1
        a

      bx = BoxVal.new(fib_iter(10))
      s11 = many_args(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11)
      big = (1 << 80) + 7
      rem = big % 97
      fsum = (~1.5 * ~4.0) + ~0.5
      << [bx.v, s11, rem, fsum].join("|")
    WPROG
    write_file(src_path, prog)
    ok = cinder_compile_input(src_path, bin_path, false, "", false)
    expect(ok).to eq(true)
    out = capture("'" + bin_path + "'").strip()
    expected_rem = ((1 << 80) + 7) % 97
    expect(out).to eq("55|66|" + expected_rem.to_s() + "|6.5")

  it "wraps constant-folded i64 shl/mul at 64 bits (module typed array sized by an unboxed literal)" ->
    # The compiler unboxes `64` as `ashr (shl (or 0, u0xfffa...40), 16), 16`;
    # const-fold once computed the `shl` as a promoting BigInt, so the `ashr`
    # returned the boxed tag and `u8[64]` was allocated with size 0.
    src_path = CINDER_SPEC_TMP + "/aot_global_ta.w"
    bin_path = CINDER_SPEC_TMP + "/aot_global_ta"
    prog = <<~WPROG
      B = u8[64]
      -> f
        B[3] = 9
        [B.size, B[3]].join("|")
      << f()
    WPROG
    write_file(src_path, prog)
    expect(cinder_compile_input(src_path, bin_path, false, "", false)).to eq(true)
    expect(capture("'" + bin_path + "'").strip()).to eq("64|9")

    ll_path = CINDER_SPEC_TMP + "/fold_wrap.ll"
    ll_bin = CINDER_SPEC_TMP + "/fold_wrap"
    ir = <<~LLIR
      define i32 @main() {
      entry:
        %a = or i64 0, u0xfffa000000000040
        %b = shl i64 %a, 16
        %c = ashr i64 %b, 16
        %m = mul i64 u0x4000000000000001, 4
        %s = add i64 %c, %m
        %e = lshr i64 %s, 48
        %d = trunc i64 %e to i32
        ret i32 %d
      }
    LLIR
    write_file(ll_path, ir)
    expect(cinder_compile_input(ll_path, ll_bin, false, "", false)).to eq(true)
    # 64 + 4 (the mul wraps to 4); bits 48.. are 0 when every fold wraps
    expect(capture("'" + ll_bin + "'; echo $?").strip()).to eq("0")

describe "Cinder optimization levels (-O0..-O3), pass toggles, function inlining & stage determinism" ->
  it "keeps the latest volatile local across a rescue edge" ->
    src_path = CINDER_SPEC_TMP + "/rescue_slot.w"
    bin_path = CINDER_SPEC_TMP + "/rescue_slot"
    prog = <<~WPROG
      -> fail_branch
        raise "next"
      -> recover(xs)
        saved = []
        begin
          saved = xs
          fail_branch()
        rescue e
          return saved
        []
      << recover([42])
    WPROG
    write_file(src_path, prog)
    expect(cinder_compile_input(src_path, bin_path, false, "", false)).to eq(true)
    expect(capture("'" + bin_path + "'").strip()).to eq("\[42]")

  it "parses -O0..-O3, -Ofast, --fast, --strict-math, --\[no-\]debug, and -f\[no-\]<pass> toggles" ->
    c0 = CinderOptConfig.new(0)
    expect(c0.opt_level).to eq(0)
    expect(c0.pass_enabled?("always-inline")).to eq(true)
    expect(c0.pass_enabled?("inline")).to eq(false)
    expect(c0.pass_enabled?("gvn")).to eq(false)
    expect(c0.pass_enabled?("if-conversion")).to eq(false)

    c2 = CinderOptConfig.new(0)
    expect(c2.apply_arg("-O2")).to eq(true)
    expect(c2.pass_enabled?("inline")).to eq(true)
    expect(c2.pass_enabled?("gvn")).to eq(true)
    expect(c2.pass_enabled?("licm")).to eq(true)
    expect(c2.pass_enabled?("if-conversion")).to eq(true)
    expect(c2.apply_arg("-fno-if-conversion")).to eq(true)
    expect(c2.pass_enabled?("if-conversion")).to eq(false)
    expect(c2.apply_arg("-fno-inline")).to eq(true)
    expect(c2.pass_enabled?("inline")).to eq(false)
    expect(c2.apply_arg("--fast")).to eq(true)
    expect(c2.fast_math).to eq(true)
    expect(c2.apply_arg("--strict-math")).to eq(true)
    expect(c2.fast_math).to eq(false)
    expect(c2.strict_math).to eq(true)
    expect(c2.apply_arg("--debug")).to eq(true)
    expect(c2.debug).to eq(true)
    expect(c2.frame_pointers).to eq(true)
    expect(c2.apply_arg("--no-debug")).to eq(true)
    expect(c2.debug).to eq(false)

    cexp = CinderOptConfig.new(2)
    expect(cexp.apply_arg("--opt-passes=sroa,const-fold,dce")).to eq(true)
    expect(cexp.pass_enabled?("sroa")).to eq(true)
    expect(cexp.pass_enabled?("gvn")).to eq(false)

  it "inlines WIRE functions (alwaysinline at -O0, multi-block at -O2) and honors noinline / -fno-inline via module JIT" ->
    mod_txt = <<~WIRE
      function sq_always(x:i64) -> i64 alwaysinline
        __entry:
          %p = mul_i64 %x %x
          ret_i64 %p

      function abs_diff_multi(a:i64, b:i64) -> i64
        __entry:
          %gt = icmp_i64 sgt %a %b
          cond_br %gt %pos %neg
        pos:
          %d1 = sub_i64 %a %b
          ret_i64 %d1
        neg:
          %d2 = sub_i64 %b %a
          ret_i64 %d2

      function never_inl(v:i64) -> i64 noinline
        __entry:
          %ten = const_i64 10
          %r = add_i64 %v %ten
          ret_i64 %r

      function caller_fn(x:i64, y:i64) -> i64
        __entry:
          %s = call_direct_i64 @sq_always %x
          %d = call_direct_i64 @abs_diff_multi %s %y
          %z = call_direct_i64 @never_inl %d
          ret_i64 %z
    WIRE
    wmod = wire_parse_text(mod_txt)
    wmod.functions.each ->(fn) fn.abi = :wvalue_ret_i64

    # At -O0: `sq_always` MUST be inlined, while `abs_diff_multi` and `never_inl` remain direct calls!
    cfg0 = CinderOptConfig.new(0)
    caller_o0 = wmod.find_func("caller_fn").clone()
    wire_run_passes(caller_o0, cfg0, wmod)
    calls_o0 = []
    caller_o0.blocks.each ->(b)
      b.insts.each ->(ins)
        calls_o0.push(ins.sym) if ins.op == :call_direct_i64
    expect(calls_o0.include?("sq_always")).to eq(false)
    expect(calls_o0).to eq(["abs_diff_multi", "never_inl"])

    # At -O2: `sq_always` AND multi-block `abs_diff_multi` are both inlined, while `never_inl` stays out-of-line!
    cfg2 = CinderOptConfig.new(2)
    caller_o2 = wmod.find_func("caller_fn").clone()
    wire_run_passes(caller_o2, cfg2, wmod)
    calls_o2 = []
    caller_o2.blocks.each ->(b)
      b.insts.each ->(ins)
        calls_o2.push(ins.sym) if ins.op == :call_direct_i64
    expect(calls_o2).to eq(["never_inl"])

    # Compile and execute the entire module under both -O0, -O2, and -O2 -fno-inline!
    res_o0 = wire_compile_module_opt(wmod, CinderOptConfig.new(0))
    res_o2 = wire_compile_module_opt(wmod, CinderOptConfig.new(2))
    cfg_noinl = CinderOptConfig.new(2)
    cfg_noinl.apply_arg("-fno-inline")
    res_noinl = wire_compile_module_opt(wmod, cfg_noinl)

    # x = 5 -> sq = 25; y = 40 -> |25 - 40| = 15; + 10 = 25
    expect(cinder_raw_call2(res_o0["caller_fn"][0], 5, 40)).to eq(25)
    expect(cinder_raw_call2(res_o2["caller_fn"][0], 5, 40)).to eq(25)
    expect(cinder_raw_call2(res_noinl["caller_fn"][0], 5, 40)).to eq(25)

  it "converts a short integer branch to a select, repairs its successor PHI and leaves division guarded" ->
    ir = <<~LLVM
      define i64 @step(i64 %x, i64 %y) {
      entry:
        %ok = icmp ne i64 %y, 0
        br i1 %ok, label %body, label %join
      body:
        %v = sub i64 %x, %y
        br label %join
      join:
        %r = phi i64 [ %v, %body ], [ %x, %entry ]
        br label %exit
      exit:
        %out = phi i64 [ %r, %join ]
        ret i64 %out
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    safe = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    guarded = safe.clone_parsed()
    guarded.blocks[safe.blk_map["body"]].insts[0].op = :sdiv
    ll_pass_if_conversion(safe)
    ll_pass_if_conversion(guarded)
    head = safe.blocks[0].insts
    expect(head[2].op).to eq(:select)
    expect(head[2].v1).to eq(safe.val_map["v"])
    expect(head[2].v2).to eq(safe.val_map["x"])
    expect(safe.blocks[safe.blk_map["exit"]].phis[0].extra[0][0]).to eq(0)
    expect(guarded.blocks[0].insts[1].op).to eq(:cond_br)

  it "inlines .ll functions (u128 bignum sumcarry, multi-block PHI repair), drops dead helpers, and lowers <2 x i64> SIMD" ->
    inl_ll = <<~LLVM
      define private i128 @__helper_sumcarry(i64 %a, i64 %b) #0 {
      ; tungsten:alwaysinline
      entry:
        %sum = add i64 %a, %b
        %carry = icmp ult i64 %sum, %a
        %s128 = zext i64 %sum to i128
        %c128 = zext i1 %carry to i128
        %hi = shl i128 %c128, 64
        %pk = or i128 %hi, %s128
        ret i128 %pk
      }

      define internal i64 @clamp_pos(i64 %x) {
      entry:
        %neg = icmp slt i64 %x, 0
        br i1 %neg, label %zero_it, label %keep_it
      zero_it:
        ret i64 0
      keep_it:
        ret i64 %x
      }

      define internal i64 @keep_out_of_line(i64 %x) #1 {
      entry:
        %r = add i64 %x, 1
        ret i64 %r
      }

      define i64 @vec_and_inline_entry(ptr %va, ptr %vb, i64 %x, i64 %y) {
      entry:
        %v0 = load <2 x i64>, ptr %va, align 8
        %v1 = load <2 x i64>, ptr %vb, align 8
        %vx = xor <2 x i64> %v0, %v1
        store <2 x i64> %vx, ptr %va, align 8
        %sc = call i128 @__helper_sumcarry(i64 %x, i64 %y)
        %lo = trunc i128 %sc to i64
        %hi128 = lshr i128 %sc, 64
        %hi = trunc i128 %hi128 to i64
        %cval = call i64 @clamp_pos(i64 %lo)
        br label %join
      join:
        %phi_v = phi i64 [ %cval, %entry ]
        %ool = call i64 @keep_out_of_line(i64 %phi_v)
        %ans = add i64 %ool, %hi
        ret i64 %ans
      }

      attributes #0 = { alwaysinline nounwind }
      attributes #1 = { noinline nounwind }
    LLVM

    cfg_dbg = CinderOptConfig.new(0)
    cfg_dbg.apply_arg("--debug")
    cfg_rel = CinderOptConfig.new(3)
    cfg_rel.apply_arg("--no-debug")

    w_dbg = cinder_compile_ll_a64(inl_ll, true, cfg_dbg)
    w_rel = cinder_compile_ll_a64(inl_ll, true, cfg_rel)
    w_x64 = cinder_compile_ll_x64(inl_ll, cfg_rel)

    # Dead `private alwaysinline` `@__helper_sumcarry` is stripped under `-O3 --no-debug`,
    # while `noinline` `@keep_out_of_line` is preserved!
    expect(w_dbg.sym_names.include?("___helper_sumcarry")).to eq(true)
    expect(w_rel.sym_names.include?("___helper_sumcarry")).to eq(false)
    expect(w_rel.sym_names.include?("_keep_out_of_line")).to eq(true)
    expect(w_x64.sym_names.include?("__helper_sumcarry")).to eq(false)
    expect(w_x64.sym_names.include?("keep_out_of_line")).to eq(true)

  it "lowers exact Granlund-Montgomery 64-bit unsigned division & modulo across full u64 boundary values" ->
    # Including `d = 7`, which requires the overflow-add (`add_ind == 1`) magic sequence!
    wf_div = WireFunc.new("gm_divmod", ["x"], [:i64], [0], :i64, :wvalue_ret_i64)
    c7 = wf_div.emit_const_i64(7)
    c10 = wf_div.emit_const_i64(10)
    cmod = wf_div.emit_const_i64(1000000007)
    q7 = wf_div.emit_bin(:udiv_i64, 0, c7, :i64)
    r7 = wf_div.emit_bin(:urem_i64, 0, c7, :i64)
    q10 = wf_div.emit_bin(:udiv_i64, q7, c10, :i64)
    rm = wf_div.emit_bin(:urem_i64, 0, cmod, :i64)
    s1 = wf_div.emit_bin(:xor_i64, q10, r7, :i64)
    s2 = wf_div.emit_bin(:xor_i64, s1, rm, :i64)
    wf_div.emit_ret(s2)

    expect(wire_encode_func_for_arch_opt(wf_div, "arm64", CinderOptConfig.new(2))[0]).to eq(true)
    expect(wire_encode_func_for_arch_opt(wf_div, "x86_64", CinderOptConfig.new(2))[0]).to eq(true)

    fp_gm = wire_compile_func_opt(wf_div, CinderOptConfig.new(2))[0]
    u64_max = ((1 ## int) << 64) - 1
    samples = [0 ## int, 1 ## int, 6 ## int, 7 ## int, 8 ## int, 69 ## int, 70 ## int, ((1 ## int) << 63), u64_max - 1, u64_max]
    si = 0
    while si < samples.size()
      uv = samples[si]
      raw_in = (uv >= ((1 ## int) << 63) ? (uv - ((1 ## int) << 64)) : uv) ## i64
      got_raw = cinder_raw_call1(fp_gm, raw_in)
      got_u = got_raw < 0 ? ((got_raw ## int) + ((1 ## int) << 64)) : (got_raw ## int)
      exp_u = (((uv / 7) / 10) ^ (uv % 7)) ^ (uv % 1000000007)
      expect(got_u).to eq(exp_u)
      si += 1

  it "verifies byte-for-byte Stage 1 == Stage 2 .o determinism across Mach-O 64 and ELF64" ->
    src_path = CINDER_SPEC_TMP + "/aot_prog.w"
    cfg_o0 = CinderOptConfig.new(0)
    cfg_o3 = CinderOptConfig.new(3)
    cfg_o3.apply_arg("--fast")
    cfg_o3.apply_arg("--no-debug")
    expect(cinder_verify_stage_determinism(src_path, cfg_o0, "arm64-apple-macosx14.0.0", false)).to eq(true)
    expect(cinder_verify_stage_determinism(src_path, cfg_o3, "arm64-apple-macosx14.0.0", false)).to eq(true)
    expect(cinder_verify_stage_determinism(src_path, cfg_o3, "x86_64-unknown-linux-gnu", false)).to eq(true)
    expect(cinder_verify_stage_determinism(src_path, cfg_o3, "aarch64-unknown-linux-gnu", false)).to eq(true)

  it "lowers C source (structs, pointers, __uint128_t, ctzll, memcpy) directly to WIRE and JIT-executes on ARM64 & x86_64" ->
    c_code = <<~CSRC
      typedef struct Pair64 {
        uint64_t x;
        uint64_t y;
      } Pair64;

      static inline uint64_t mix128(uint64_t a, uint64_t b) {
        __uint128_t r = (__uint128_t)a * (__uint128_t)b;
        return (uint64_t)(r >> 64) ^ (uint64_t)r;
      }

      uint64_t pair_gcd_mix(const Pair64 *p) {
        uint64_t a = p->x;
        uint64_t b = p->y;
        uint64_t az = (uint64_t)__builtin_ctzll(a);
        uint64_t bz = (uint64_t)__builtin_ctzll(b);
        uint64_t sh = az < bz ? az : bz;
        a >>= az;
        b >>= bz;
        while (a != b) {
          uint64_t d = a - b;
          uint64_t tz = (uint64_t)__builtin_ctzll(d);
          uint64_t lo = a < b ? a : b;
          uint64_t mag = a < b ? (0ULL - d) : d;
          b = lo;
          a = mag >> tz;
        }
        uint64_t g = a << sh;
        return mix128(g, 0xe7037ed1a0b428dbULL);
      }
    CSRC
    wmod = c_parse_to_wire_module(c_code)
    fn_pgm = wmod.find_func("pair_gcd_mix")
    expect(wire_encode_func_for_arch_opt(fn_pgm, "arm64", CinderOptConfig.new(3), wmod)[0]).to eq(true)
    expect(wire_encode_func_for_arch_opt(fn_pgm, "x86_64", CinderOptConfig.new(3), wmod)[0]).to eq(true)

    res = cinder_compile_c_to_wire_jit(c_code, CinderOptConfig.new(3))
    fp = res[1]["pair_gcd_mix"][0]
    pair_buf = i64[2]
    pair_buf[0] = 48 * 97
    pair_buf[1] = 18 * 97
    p_ptr = cinder_raw_u8_ptr(wvalue_bits(pair_buf) ## i64)
    got_raw = cinder_raw_call1(fp, p_ptr)
    got_u = got_raw < 0 ? ((got_raw ## int) + ((1 ## int) << 64)) : (got_raw ## int)
    g_exp = (6 * 97) ## int
    prod = g_exp * (0xe7037ed1a0b428db ## int)
    mask64 = ((1 ## int) << 64) - 1
    exp_u = ((prod >> 64) ^ prod) & mask64
    expect(got_u).to eq(exp_u)

describe "Cinder Cross-File Link-Time Optimization (Fat-LTO .o, .a archives, whole-program inlining & slab fusion)" ->
  it "evaluates integer branches and simultaneous loop PHIs with a finite work budget" ->
    ir = <<~LLVM
      ; Tungsten compiled module (WIRE pipeline)
      declare void @w_preflight()
      declare i64 @w_slab_freeze_safe()
      declare i64 @w_puts(i64)
      declare void @w_scheduler_run()
      define i32 @main() {
      entry:
        call void @w_preflight()
        %f = call i64 @w_slab_freeze_safe()
        br label %loop
      loop:
        %a = phi i64 [ u0xfffa000000000003, %entry ], [ %b, %loop ]
        %b = phi i64 [ u0xfffafffffffffffe, %entry ], [ %a, %loop ]
        %i = phi i64 [ 0, %entry ], [ %next, %loop ]
        %next = add i64 %i, 1
        %done = icmp eq i64 %next, 4
        br i1 %done, label %exit, label %loop
      exit:
        call i64 @w_puts(i64 %a)
        call i64 @w_puts(i64 %b)
        call void @w_scheduler_run()
        ret i32 0
      }
    LLVM
    [true, false].each ->(mac)
      folded = ll_fold_closed_program(ir, mac)
      expect(folded.index("call void @w_preflight()") != nil).to eq(true)
      expect(folded.index("call void @w_scheduler_run()")).to eq(nil)
      expect(folded.index("c\"-2\"") < folded.index("c\"3\"")).to eq(true)
      expect(ll_fold_closed_program(ir.gsub("%next, 4", "%next, 0"), mac)).to eq(nil)
      expect(ll_fold_closed_program(ir.gsub("u0xfffa000000000003", "0"), mac)).to eq(nil)
      expect(ll_fold_closed_program(ir.gsub("ret i32 0", "ret i32 1"), mac)).to eq(nil)
      expect(ll_fold_closed_program(ir.gsub("@w_scheduler_run", "@other"), mac)).to eq(nil)

  it "folds private memoized calls only while their executed paths are pure" ->
    ir = <<~LLVM
      ; Tungsten compiled module (WIRE pipeline)
      declare void @w_preflight()
      declare i64 @w_slab_freeze_safe()
      declare i64 @w_puts(i64)
      declare void @w_scheduler_run()
      declare ptr @w_memo_init(ptr)
      declare i64 @__w_memo_call1_i64(ptr, ptr, i64)
      @calc.memo = internal global ptr null
      define i32 @main() {
      entry:
        call void @w_preflight()
        %m = call ptr @w_memo_init(ptr null)
        store ptr %m, ptr @calc.memo
        %f = call i64 @w_slab_freeze_safe()
        %t = load ptr, ptr @calc.memo
        %a = call i64 @__w_memo_call1_i64(ptr %t, ptr @calc, i64 9)
        call i64 @w_puts(i64 %a)
        call void @w_scheduler_run()
        ret i32 0
      }
      define internal i64 @calc(i64 %x) {
      entry:
        %r = mul i64 %x, 5
        %tag = or i64 %r, u0xfffa000000000000
        ret i64 %tag
      }
    LLVM
    expect(ll_fold_closed_program(ir, true).index("c\"45\"") != nil).to eq(true)
    effect = ir.gsub("ret i64 %tag", "call i64 @w_puts(i64 %tag)\n  ret i64 %tag")
    expect(ll_fold_closed_program(effect, true)).to eq(nil)
    expect(ll_fold_closed_program(ir.gsub("load ptr", "load volatile ptr"), true)).to eq(nil)
    expect(ll_fold_closed_program(ir.gsub("internal global", "global"), true)).to eq(nil)
    expect(ll_fold_closed_program(ir.gsub("@calc.memo", "@other"), true)).to eq(nil)
    expect(ll_fold_closed_program(ir.gsub("internal i64", "i64"), true)).to eq(nil)

  it "renames only referenced symbols while retaining comments, literals and shifted slab slots" ->
    names = {}
    names["f"] = "f.local"
    names["a b"] = "new name"
    txt = "  call void @f() ; @f\n  call void @\"a b\"()\n  ; @f\n  ret ptr @f\n"
    expect(lto_rename_body(txt, names)).to eq("  call void @f.local() ; @f\n  call void @\"new name\"()\n  ; @f\n  ret ptr @f.local\n")
    literal = "ptr @f, c\"@f\\22;@f\", ptr @\"a b\", ptr @first"
    expected = "ptr @f.local, c\"@f\\22;@f\", ptr @\"new name\", ptr @first"
    expect(lto_rename_body(literal, names)).to eq(expected)
    raw = "u0xfff900000000001c"
    line = literal + ", i64 " + raw + " ; @f"
    expect(lto_rewrite_line_syms_and_slab(line, names, 3)).to eq(expected + ", i64 " + (ll_parse_i64(raw) + 48).to_s() + " ; @f")

  it "traces reverse-ordered global initializers and discards unreachable cycles" ->
    ir = <<~LLVM
      @bottom = private global i64 9
      @middle = internal global ptr @bottom
      @top = private global ptr @middle
      @keep = global ptr @top
      @unused_a = private global ptr @unused_b
      @unused_b = private global ptr @unused_a
      define i32 @main() {
      entry:
        ret i32 0
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    cfg.apply_arg("--lto")
    cfg.apply_arg("--no-debug")
    merged = cinder_lto_merge_modules([ir], true, cfg)
    expect(merged.index("@bottom = private global i64 9") != nil).to eq(true)
    expect(merged.index("@middle = internal global ptr @bottom") != nil).to eq(true)
    expect(merged.index("@top = private global ptr @middle") != nil).to eq(true)
    expect(merged.index("@unused_")).to eq(nil)

  it "ignores linker probes in strings and comments but keeps real references" ->
    markers = "@w_jit_load_object( @w_blas_ @w_cred_ @w_gpu_ @w_gc_enable( @w_tensor_ @w_fast_size("
    literal = "@slab = private constant \[" + (markers.size() * 2 + 4).to_s() + " x i8] c\"" + markers + "\\22 ; " + markers + "\""
    ir = literal + " ; @w_media_test\n; \"" + markers + "\n"
    needs = cinder_detect_ll_link_needs(ir)
    expect(needs[:dyn_exp]).to eq(env("TUNGSTEN_DYNAMIC_EXPORTS") == "1")
    expect(needs[:gc] || needs[:blas] || needs[:credentials] || needs[:media]).to eq(false)
    expect(needs[:wtensor] || needs[:bridges]).to eq(false)
    expect(cinder_ll_uses_tungsten_runtime?(ir)).to eq(false)
    expect(cinder_ll_needs_rt_hot_lto?(ir)).to eq(false)
    expect(cinder_ll_has_code?("; @w_", "@w_")).to eq(false)
    expect(cinder_ll_has_code?("@w_", "@w_")).to eq(true)
    refs = ir + "declare ptr @w_jit_load_object(ptr)\n  call i64 @w_fast_size(i64 0)\n"
    expect(cinder_detect_ll_link_needs(refs)[:dyn_exp]).to eq(true)
    expect(cinder_ll_uses_tungsten_runtime?(refs)).to eq(true)
    expect(cinder_ll_needs_rt_hot_lto?(refs)).to eq(true)

  it "keeps a symbol after a quoted token on the same line and literal method names" ->
    ir = "@tbl = constant { \[8 x i8], ptr } { \[8 x i8] c\"@w_blas_\", ptr @w_blas_dot }"
    expect(cinder_detect_ll_link_needs(ir)[:blas]).to eq(true)
    expect(cinder_detect_ll_link_needs("@name = constant \[4 x i8] c\"lchs\"")[:lexchars]).to eq(true)
    expect(cinder_ll_has_code?("c\"@w_\" ; @w_", "@w_")).to eq(false)
    expect(cinder_ll_has_code?("c\";\" @w_", "@w_")).to eq(true)

  it "embeds and extracts CNDRLTO1 Fat-LTO sections in Mach-O 64, ELF64 (x86_64 & AArch64), and Unix .a archives" ->
    lib_ir = <<~LLVM
      @dead_table = private constant [4 x i64] [i64 11, i64 22, i64 33, i64 44], align 8
      @live_bias  = internal constant i64 7, align 8

      define internal i64 @local_step(i64 %x) #0 {
      entry:
        %p = getelementptr inbounds i64, ptr @live_bias, i64 0
        %b = load i64, ptr %p, align 8
        %r = add i64 %x, %b
        ret i64 %r
      }

      define i64 @fast_mad(i64 %a, i64 %b, i64 %c) #0 {
      entry:
        %m = mul i64 %a, %b
        %s = add i64 %m, %c
        %t = call i64 @local_step(i64 %s)
        ret i64 %t
      }

      define i64 @single_caller_cube_plus(i64 %v) {
      entry:
        %v2 = mul i64 %v, %v
        %v3 = mul i64 %v2, %v
        %r  = add i64 %v3, 100
        ret i64 %r
      }

      define i64 @pure_const_magic() #1 {
      entry:
        ret i64 31337
      }

      define i64 @unused_library_export(i64 %x) {
      entry:
        %p = getelementptr inbounds [4 x i64], ptr @dead_table, i64 0, i64 2
        %v = load i64, ptr %p, align 8
        %r = add i64 %v, %x
        ret i64 %r
      }

      attributes #0 = { alwaysinline nounwind }
      attributes #1 = { noinline nounwind }
    LLVM

    main_ir = <<~LLVM
      declare i64 @fast_mad(i64, i64, i64)
      declare i64 @single_caller_cube_plus(i64)
      declare i64 @pure_const_magic()

      define internal i64 @local_step(i64 %x) #0 {
      entry:
        %r = mul i64 %x, 2
        ret i64 %r
      }

      define i32 @main() {
      entry:
        %a = call i64 @fast_mad(i64 3, i64 4, i64 5)
        %b = call i64 @single_caller_cube_plus(i64 5)
        %c = call i64 @local_step(i64 10)
        %k = call i64 @pure_const_magic()
        %s1 = add i64 %a, %b
        %s2 = add i64 %s1, %c
        %tot = add i64 %s2, %k
        %ok = icmp eq i64 %tot, 31606
        %rc = select i1 %ok, i32 0, i32 42
        ret i32 %rc
      }

      attributes #0 = { noinline nounwind }
    LLVM

    cfg_lto = CinderOptConfig.new(2)
    cfg_lto.apply_arg("--lto")
    cfg_lto.apply_arg("--no-debug")

    macho_o = CINDER_SPEC_TMP + "/lib_macho.o"
    elf_x64_o = CINDER_SPEC_TMP + "/lib_x64.o"
    elf_a64_o = CINDER_SPEC_TMP + "/lib_a64.o"
    main_ll_p = CINDER_SPEC_TMP + "/main_lto.ll"
    ar_path = CINDER_SPEC_TMP + "/libmath_lto.a"
    write_file(main_ll_p, main_ir)

    expect(cinder_compile_ll_str_to_obj(lib_ir, macho_o, "arm64-apple-macosx14.0.0", cfg_lto, true)[0]).to eq(true)
    expect(cinder_compile_ll_str_to_obj(lib_ir, elf_x64_o, "x86_64-unknown-linux-gnu", cfg_lto, true)[0]).to eq(true)
    expect(cinder_compile_ll_str_to_obj(lib_ir, elf_a64_o, "aarch64-unknown-linux-gnu", cfg_lto, true)[0]).to eq(true)

    expect(cinder_extract_lto_from_file(macho_o)).to eq(lib_ir)
    expect(cinder_extract_lto_from_file(elf_x64_o)).to eq(lib_ir)
    expect(cinder_extract_lto_from_file(elf_a64_o)).to eq(lib_ir)

    host_lib_o = cinder_host_os() == "macos" ? macho_o : (cinder_host_arch() == "x86_64" ? elf_x64_o : elf_a64_o)
    expect(system("ar rcs '" + ar_path + "' '" + host_lib_o + "'")).to eq(true)
    ar_ext = cinder_extract_lto_from_archive(ar_path)
    expect(ar_ext != nil && ar_ext[0].size() == 1 && ar_ext[1] == false).to eq(true)
    expect(ar_ext[0][0]).to eq(lib_ir)

    # Merge `main_ir` + `lib_ir` with Whole-Program LTO (`lto-internalize` + `ipa-sccp` + `lto-dce`)!
    merged = cinder_lto_merge_modules([main_ir, lib_ir], true, cfg_lto)
    # `@dead_table` is only referenced by `@unused_library_export`; once `@unused_library_export` is internalized & dead-stripped:
    w_m = cinder_compile_ll_a64(merged, true, cfg_lto)
    w_x = cinder_compile_ll_x64(merged, cfg_lto)
    # Cross-file `alwaysinline` `@fast_mad`, single-caller `@single_caller_cube_plus`, `ipa-sccp` `@pure_const_magic`,
    # and unreferenced `@unused_library_export` are ALL internalized, folded/inlined into `@main`, and stripped!
    expect(w_m.sym_names.include?("_fast_mad")).to eq(false)
    expect(w_m.sym_names.include?("_single_caller_cube_plus")).to eq(false)
    expect(w_m.sym_names.include?("_pure_const_magic")).to eq(false)
    expect(w_m.sym_names.include?("_unused_library_export")).to eq(false)
    expect(w_x.sym_names.include?("fast_mad")).to eq(false)
    expect(w_x.sym_names.include?("single_caller_cube_plus")).to eq(false)
    expect(w_x.sym_names.include?("unused_library_export")).to eq(false)

    # Link `main_lto.ll` + `libmath_lto.a` end-to-end into a native executable and run!
    # Expected math: fast_mad(3,4,5) = (3*4 + 5) + 7 = 24; cube_plus(5) = 125 + 100 = 225;
    # main local_step(10) = 20 (no collision with lib's local_step!); pure_const_magic() = 31337;
    # sum = 24 + 225 + 20 + 31337 = 31606 -> exit code 0!
    lto_exe = CINDER_SPEC_TMP + "/lto_merged_exe"
    expect(cinder_compile_inputs([main_ll_p, ar_path], lto_exe, false, "", false, cfg_lto)).to eq(true)
    expect(system("'" + lto_exe + "'")).to eq(true)
    expect(cinder_verify_stage_determinism_multi([main_ll_p, ar_path], cfg_lto, "arm64-apple-macosx14.0.0", false)).to eq(true)
    expect(cinder_verify_stage_determinism_multi([main_ll_p, ar_path], cfg_lto, "x86_64-unknown-linux-gnu", false)).to eq(true)

  it "links multi-file .w Fat-LTO objects with fused @__static_slab and inlined BigInt hot-slot boundaries" ->
    lib_w = CINDER_SPEC_TMP + "/lto_lib.w"
    app_w = CINDER_SPEC_TMP + "/lto_app.w"
    lib_o = CINDER_SPEC_TMP + "/lto_lib.o"
    app_bin = CINDER_SPEC_TMP + "/lto_app_bin"

    write_file(lib_w, "G_LIB_TAG = \"cinder-cross-lto-slab\"\n")
    write_file(app_w, <<~WAPP
      a = (1 << 100) + 17
      b = (1 << 100) + 29
      acc = 0
      i = 0
      while i < 8
        s = a * b
        acc += (s & 0xFF)
        i += 1
      << "app-slab-header|" + acc.to_s()
    WAPP
    )

    cfg_full = CinderOptConfig.new(3)
    cfg_full.apply_arg("--full-lto")
    cfg_full.apply_arg("--no-debug")

    expect(cinder_compile_inputs([lib_w], lib_o, true, "", false, cfg_full)).to eq(true)
    expect(cinder_extract_lto_from_file(lib_o) != nil).to eq(true)
    expect(cinder_compile_inputs([app_w, lib_o], app_bin, false, "", false, cfg_full)).to eq(true)

    out = capture("'" + app_bin + "'").strip()
    exp_low = (((1 << 100) + 17) * ((1 << 100) + 29)) & 0xFF
    expect(out).to eq("app-slab-header|" + (exp_low * 8).to_s())

  it "handles 64-bit NaN-box const-fold wrapping, aggregate zeroinitializer, float/half/fneg/ceil/fshl, TLS bootstrap clobbers, atomics, and <N x T> SIMD scalarization at -O0 and -O2" ->
    reg_ir = <<~LLVM
      @reuse.site.0 = internal thread_local global i64 0, align 8

      define internal i64 @leaf_fshl_and_wrap(i64 %x, i64 %y, i64 %z) {
      entry:
        ; 64-bit NaN-box unbox idiom: shl 0xfffa000000000800 by 16 then ashr by 16 must wrap to 2048, not BigInt!
        %sh = shl i64 u0xfffa000000000800, 16
        %unboxed = ashr exact i64 %sh, 16
        ; Leaf-frame-eliminated fshl.i64 must not clobber promoted R_X12..R_X15!
        %sum_xy = add i64 %x, %y
        %rot = call i64 @llvm.fshl.i64(i64 %z, i64 %z, i64 8)
        %mix = add i64 %sum_xy, %rot
        %res = add i64 %mix, %unboxed
        ret i64 %res
      }

      define internal i64 @tls_preserve_args(i64 %a, i64 %b, i64 %c, i64 %d, double %fa, double %fb) #0 {
      entry:
        %old = load i64, ptr @reuse.site.0, align 8
        %nv = add i64 %old, 100
        store i64 %nv, ptr @reuse.site.0, align 8
        %s1 = add i64 %a, %b
        %s2 = add i64 %c, %d
        %s3 = add i64 %s1, %s2
        %fs = fadd double %fa, %fb
        %fc = call double @llvm.ceil.f64(double %fs)
        %fi = fptosi double %fc to i64
        %tot = add i64 %s3, %fi
        %fin = add i64 %tot, %nv
        ret i64 %fin
      }

      define internal i64 @agg_zero_and_fp32(double %neg_zero_in, double %nan_in) #0 {
      entry:
        %buf = alloca [3 x i64], align 8
        %p0 = getelementptr inbounds i64, ptr %buf, i64 0
        %p1 = getelementptr inbounds i64, ptr %buf, i64 1
        %p2 = getelementptr inbounds i64, ptr %buf, i64 2
        store i64 999, ptr %p0, align 8
        store i64 888, ptr %p1, align 8
        store i64 777, ptr %p2, align 8
        store [24 x i8] zeroinitializer, ptr %buf, align 8
        %z0 = load i64, ptr %p0, align 8
        %z1 = load i64, ptr %p1, align 8
        %z2 = load i64, ptr %p2, align 8
        %zsum = add i64 %z0, %z1
        %zall = add i64 %zsum, %z2
        ; fneg +0.0 -> -0.0 (top sign bit = 1)
        %nz = fneg double %neg_zero_in
        %nz_bits = bitcast double %nz to i64
        %sign = lshr i64 %nz_bits, 63
        ; float fptrunc / fadd / fpext + fcmp ueq/one with NaN
        %f32a = fptrunc double 1.25 to float
        %f32b = fadd float %f32a, 2.5
        %f64b = fpext float %f32b to double
        %f_fl = call double @llvm.floor.f64(double %f64b)
        %fi = call i32 @llvm.fptosi.sat.i32.f64(double %f_fl)
        %fi64 = sext i32 %fi to i64
        %c_ueq = fcmp ueq double %nan_in, 1.0
        %c_one = fcmp one double %nan_in, 1.0
        %u64 = zext i1 %c_ueq to i64
        %o64 = zext i1 %c_one to i64
        %t0 = add i64 %zall, %sign
        %t1 = add i64 %t0, %fi64
        %t2 = add i64 %t1, %u64
        %t3 = sub i64 %t2, %o64
        ret i64 %t3
      }

      define internal i64 @simd_and_atomics() #0 {
      entry:
        %mem = alloca [8 x i16], align 8
        %p0 = getelementptr inbounds i16, ptr %mem, i64 0
        %p3 = getelementptr inbounds i16, ptr %mem, i64 3
        store [16 x i8] zeroinitializer, ptr %mem, align 8
        store i16 65, ptr %p0, align 2
        store i16 34, ptr %p3, align 2
        %vec = load <8 x i16>, ptr %mem, align 2
        %s0 = insertelement <8 x i16> poison, i16 34, i32 0
        %qsplat = shufflevector <8 x i16> %s0, <8 x i16> poison, <8 x i32> zeroinitializer
        %meq = icmp eq <8 x i16> %vec, %qsplat
        %mask8 = bitcast <8 x i1> %meq to i8
        %tz = call i8 @llvm.cttz.i8(i8 %mask8, i1 true)
        %tz64 = zext i8 %tz to i64
        %sat = call <8 x i16> @llvm.sadd.sat.v8i16(<8 x i16> %vec, <8 x i16> <i16 32760, i16 10, i16 0, i16 0, i16 0, i16 0, i16 0, i16 0>)
        %lane0 = extractelement <8 x i16> %sat, i32 0
        %lane0_64 = sext i16 %lane0 to i64
        ; narrow i16 lshr on negative constant + atomicrmw + cmpxchg
        %neg16 = lshr i16 -256, 8
        %n16_64 = zext i16 %neg16 to i64
        %atm = alloca i32, align 4
        store i32 10, ptr %atm, align 4
        %prev = atomicrmw add ptr %atm, i32 5 seq_cst, align 4
        %cx = cmpxchg ptr %atm, i32 15, i32 42 seq_cst seq_cst, align 4
        %cx_old = extractvalue { i32, i1 } %cx, 0
        %cx_ok = extractvalue { i32, i1 } %cx, 1
        %cur = load i32, ptr %atm, align 4
        %a0 = zext i32 %prev to i64
        %a1 = zext i32 %cx_old to i64
        %a2 = zext i1 %cx_ok to i64
        %a3 = zext i32 %cur to i64
        %s_a = add i64 %tz64, %lane0_64
        %s_b = add i64 %s_a, %n16_64
        %s_c = add i64 %s_b, %a0
        %s_d = add i64 %s_c, %a1
        %s_e = add i64 %s_d, %a2
        %s_f = add i64 %s_e, %a3
        ret i64 %s_f
      }

      define i32 @main() {
      entry:
        ; leaf_fshl_and_wrap(10, 20, 1): 10 + 20 + 256 + 2048 = 2334
        %r1 = call i64 @leaf_fshl_and_wrap(i64 10, i64 20, i64 1)
        ; tls_preserve_args(1, 2, 3, 4, 1.2, 2.1): 10 + ceil(3.3)=4 + 100 = 114
        %r2 = call i64 @tls_preserve_args(i64 1, i64 2, i64 3, i64 4, double 1.2, double 2.1)
        ; agg_zero_and_fp32(+0.0, NaN): 0 + 1 + 3 + 1 - 0 = 5
        %nan = bitcast i64 u0x7ff8000000000001 to double
        %r3 = call i64 @agg_zero_and_fp32(double 0.0, double %nan)
        ; simd_and_atomics(): tz=3 + sat0=32767 + neg16=255 + prev=10 + cx_old=15 + cx_ok=1 + cur=42 = 33093
        %r4 = call i64 @simd_and_atomics()
        %t12 = add i64 %r1, %r2
        %t34 = add i64 %r3, %r4
        %all = add i64 %t12, %t34
        ; 2334 + 114 + 5 + 33093 = 35546
        %ok = icmp eq i64 %all, 35546
        %rc = select i1 %ok, i32 0, i32 77
        ret i32 %rc
      }

      attributes #0 = { noinline nounwind }
    LLVM

    reg_ll_p = CINDER_SPEC_TMP + "/blade_regressions.ll"
    reg_o0_bin = CINDER_SPEC_TMP + "/blade_reg_O0"
    reg_o2_bin = CINDER_SPEC_TMP + "/blade_reg_O2"
    write_file(reg_ll_p, reg_ir)

    cfg_reg_o0 = CinderOptConfig.new(0)
    cfg_reg_o2 = CinderOptConfig.new(2)
    expect(cinder_compile_inputs([reg_ll_p], reg_o0_bin, false, "", false, cfg_reg_o0)).to eq(true)
    expect(cinder_compile_inputs([reg_ll_p], reg_o2_bin, false, "", false, cfg_reg_o2)).to eq(true)
    expect(system("'" + reg_o0_bin + "'")).to eq(true)
    expect(system("'" + reg_o2_bin + "'")).to eq(true)

  it "keeps mixed ARM64 leaf arguments and temporaries in registers only when every slot fits" ->
    ir = <<~LLVM
      define i64 @leaf_mix(i64 %a, double %x, i64 %b, double %y, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h, double %z, double %v, double %w) {
      entry:
        %ab = add i64 %a, %b
        %cd = xor i64 %c, %d
        %ef = sub i64 %e, %f
        %gh = mul i64 %g, %h
        %left = xor i64 %ab, %cd
        %right = add i64 %ef, %gh
        %sum = sub i64 %left, %right
        %xy = fmul double %x, %y
        %xyz = fadd double %xy, %z
        %prod = fmul double %xyz, %v
        %final = fsub double %prod, %w
        %bits = bitcast double %final to i64
        %answer = xor i64 %sum, %bits
        ret i64 %answer
      }
    LLVM
    pressure = ir.gsub("%left = xor", "%more = add i64 %a, %c\n  %left = xor").gsub("%sum, %bits", "%more, %bits")
    extra = ir.gsub("double %w)", "double %w, double %cold)")
    [ir, pressure, extra].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_assign_stack_slots(fn_ir)
      cfg = CinderOptConfig.new(3)
      fc = LLA64FuncCompiler.new(fn_ir, info, true, cfg)
      fc.compute_layout()
      expect(fc.omit_frame).to eq(input == ir)
      if input == ir
        expect(fc.slot_reg_g.size()).to eq(13)
        expect(fc.slot_reg_f.size()).to eq(7)
        expect(fc.slot_reg_f[fn_ir.val_slot[fn_ir.val_map["w"]]]).to eq(R_D4)
        expect(fc.slot_reg_g[fn_ir.val_slot[fn_ir.val_map["h"]]]).to eq(R_X7)
        cfg.frame_pointers = true
        framed = LLA64FuncCompiler.new(fn_ir, info, true, cfg)
        framed.compute_layout()
        expect(framed.omit_frame).to eq(false)

  # (2026-12-06) The frameless leaf path promoted only f64 slots used 3+ times into registers; a leaf
  # whose f64 temporaries were each used twice (the runtime's `__media_fixc`: llround(v * 2^22)) kept
  # them in memory at [sp + off] with no frame of its own, so it wrote into its caller's frame, where
  # the caller's allocas (stack_alloc buffers) start at sp. The media converter's chroma tap table was
  # overwritten that way and every RGB -> Y'CbCr band ran off the end of its thread's stack (SIGBUS).
  it "keeps a leaf's f64 slots out of its caller's frame (no frameless leaf with stack f64 slots)" ->
    lf_ir = <<~LLVM
      declare double @llvm.floor.f64(double)
      declare double @llvm.fma.f64(double, double, double)

      ; Three f64 slots (v, a, f), each stored once and loaded once: none reaches the 3-use promotion.
      define internal i64 @fixc_leaf(double %v) #0 {
      entry:
        %a = call double @llvm.fma.f64(double %v, double 4194304.0, double 0.5)
        %f = call double @llvm.floor.f64(double %a)
        %i = fptosi double %f to i64
        %r = and i64 %i, 4294967295
        ret i64 %r
      }

      ; The table is read through a call, so no optimizer can forward main's stores past the leaf calls.
      define internal i64 @table_ok(ptr %p) #0 {
      entry:
        %p1 = getelementptr inbounds i64, ptr %p, i64 1
        %p2 = getelementptr inbounds i64, ptr %p, i64 2
        %p3 = getelementptr inbounds i64, ptr %p, i64 3
        %b0 = load i64, ptr %p, align 8
        %b1 = load i64, ptr %p1, align 8
        %b2 = load i64, ptr %p2, align 8
        %b3 = load i64, ptr %p3, align 8
        %ok0 = icmp eq i64 %b0, 3
        %ok1 = icmp eq i64 %b1, 4294967295
        %ok2 = icmp eq i64 %b2, 1
        %ok3 = icmp eq i64 %b3, 2
        %a01 = and i1 %ok0, %ok1
        %a23 = and i1 %ok2, %ok3
        %all = and i1 %a01, %a23
        %r = zext i1 %all to i64
        ret i64 %r
      }

      ; Like a stack_alloc'd tap table: main's alloca sits at the bottom of its frame (sp + 0).
      define i32 @main(i32 %argc, ptr %argv) {
      entry:
        %buf = alloca [4 x i64], align 16
        %p1 = getelementptr inbounds [4 x i64], ptr %buf, i64 0, i64 1
        %p2 = getelementptr inbounds [4 x i64], ptr %buf, i64 0, i64 2
        %p3 = getelementptr inbounds [4 x i64], ptr %buf, i64 0, i64 3
        store i64 3, ptr %buf, align 16
        store i64 4294967295, ptr %p1, align 8
        store i64 1, ptr %p2, align 8
        store i64 2, ptr %p3, align 8
        ; argc is 1 when run bare, so the arguments are not compile-time constants.
        %n = sitofp i32 %argc to double
        %v1 = fmul double %n, 128.5
        %v2 = fmul double %n, 0.2126
        ; 128.5 * 2^22 = 538968064; 0.2126 * 2^22 + 0.5 = 891709.53, floored
        %x = call i64 @fixc_leaf(double %v1)
        %y = call i64 @fixc_leaf(double %v2)
        %tok = call i64 @table_ok(ptr %buf)
        %okt = icmp eq i64 %tok, 1
        %okx = icmp eq i64 %x, 538968064
        %oky = icmp eq i64 %y, 891709
        %axy = and i1 %okx, %oky
        %all = and i1 %axy, %okt
        %rc = select i1 %all, i32 0, i32 78
        ret i32 %rc
      }

      attributes #0 = { noinline nounwind }
    LLVM

    lf_ll_p = CINDER_SPEC_TMP + "/leaf_fp_slots.ll"
    write_file(lf_ll_p, lf_ir)
    [0, 2, 3].each ->(lvl)
      lf_bin = CINDER_SPEC_TMP + "/leaf_fp_slots_O" + lvl.to_s()
      expect(cinder_compile_inputs([lf_ll_p], lf_bin, false, "", false, CinderOptConfig.new(lvl))).to eq(true)
      expect(system("'" + lf_bin + "'")).to eq(true)

  it "aligns every stack allocation as the IR asks" ->
    # Small arrays tag the low four bits of their address, so an array placed
    # eight bytes into another's sixteen was read with the other's header.
    al_ll = <<~LLVM
      define i64 @low_bits(ptr %p) noinline {
      entry:
        %a = ptrtoint ptr %p to i64
        %r = and i64 %a, 15
        ret i64 %r
      }
      define i32 @main() {
      entry:
        %a = alloca [3 x i8], align 16
        %b = alloca [3 x i8], align 16
        %c = alloca i64, align 8
        %d = alloca i128, align 16
        %ra = call i64 @low_bits(ptr %a)
        %rb = call i64 @low_bits(ptr %b)
        %rc = call i64 @low_bits(ptr %c)
        %rd = call i64 @low_bits(ptr %d)
        %c8 = and i64 %rc, 7
        %ab = or i64 %ra, %rb
        %cd = or i64 %c8, %rd
        %all = or i64 %ab, %cd
        %rc32 = trunc i64 %all to i32
        ret i32 %rc32
      }
    LLVM
    al_ll_p = CINDER_SPEC_TMP + "/alloca_align.ll"
    write_file(al_ll_p, al_ll)
    [0, 2, 3].each ->(lvl)
      al_bin = CINDER_SPEC_TMP + "/alloca_align_O" + lvl.to_s()
      expect(cinder_compile_inputs([al_ll_p], al_bin, false, "", false, CinderOptConfig.new(lvl))).to eq(true)
      expect(system("'" + al_bin + "'")).to eq(true)

  it "counts live predecessors once per block across duplicate and unreachable edges" ->
    ir = <<~LLVM
      define i64 @dispatch(i64 %v, i1 %flag) {
      entry:
        switch i64 %v, label %header [
          i64 1, label %other
          i64 2, label %header
          i64 3, label %other
        ]
      header:
        ret i64 7
      dead:
        br label %header
      other:
        br i1 %flag, label %header, label %header
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    live = ll_reachable_blocks(fn_ir.blocks)
    ids = fn_ir.blk_map
    expect(live[1]).to eq(3)
    expect(live[0][ids["dead"]]).to eq(false)
    edges = {}
    preds = ll_live_predecessors(fn_ir.blocks, live[0], edges)
    expect(preds[ids["header"]]).to eq([0, ids["other"]])
    expect(preds[ids["other"]]).to eq([0])
    # The one edge back in block order, which LICM then finds not to be a loop's
    expect(edges.size()).to eq(1)
    expect(edges[ids["header"]]).to eq([ids["other"]])

  # (2026-12-01) hand-written IR (~/studio flac.w's FLAC decoder) wrote `switch ... [ i64 1, label %a` with `]` after the
  # last case: the first case was dropped and the parser read on past `]` ("undefined method 'strip' for nil").
  it "parses switch cases on the switch line, several to a line, and a `]` that closes a case line" ->
    sw_ir = <<~LLVM
      define internal i64 @sw_printer(i64 %v) #0 {
      entry:
        switch i64 %v, label %d [
          i64 1, label %a
          i64 2, label %b
        ]
      a:
        ret i64 10
      b:
        ret i64 20
      d:
        ret i64 99
      }

      define internal i64 @sw_inline_first(i64 %v) #0 {
      entry:
        switch i64 %v, label %d [ i64 1, label %a
                                  i64 2, label %b
                                  i64 3, label %c ]
      a:
        ret i64 11
      b:
        ret i64 21
      c:
        ret i64 31
      d:
        ret i64 98
      }

      define internal i64 @sw_one_line(i64 %v) #0 {
      entry:
        switch i64 %v, label %d [ i64 1, label %a i64 u0x2, label %b ]   ; trailing comment
      a:
        ret i64 12
      b:
        ret i64 22
      d:
        ret i64 97
      }

      define i32 @main() {
      entry:
        ; printer: 10 + 20 + 99 = 129; inline first: 11 + 21 + 31 + 98 = 161; one line: 12 + 22 + 97 = 131
        %p1 = call i64 @sw_printer(i64 1)
        %p2 = call i64 @sw_printer(i64 2)
        %p3 = call i64 @sw_printer(i64 3)
        %i1 = call i64 @sw_inline_first(i64 1)
        %i2 = call i64 @sw_inline_first(i64 2)
        %i3 = call i64 @sw_inline_first(i64 3)
        %i4 = call i64 @sw_inline_first(i64 4)
        %o1 = call i64 @sw_one_line(i64 1)
        %o2 = call i64 @sw_one_line(i64 2)
        %o3 = call i64 @sw_one_line(i64 5)
        %s1 = add i64 %p1, %p2
        %s2 = add i64 %s1, %p3
        %s3 = add i64 %s2, %i1
        %s4 = add i64 %s3, %i2
        %s5 = add i64 %s4, %i3
        %s6 = add i64 %s5, %i4
        %s7 = add i64 %s6, %o1
        %s8 = add i64 %s7, %o2
        %s9 = add i64 %s8, %o3
        %ok = icmp eq i64 %s9, 421
        %rc = select i1 %ok, i32 0, i32 77
        ret i32 %rc
      }

      attributes #0 = { noinline nounwind }
    LLVM

    sw_ll_p = CINDER_SPEC_TMP + "/switch_layouts.ll"
    write_file(sw_ll_p, sw_ir)
    sw_o0 = CINDER_SPEC_TMP + "/switch_layouts_O0"
    sw_o2 = CINDER_SPEC_TMP + "/switch_layouts_O2"
    expect(cinder_compile_inputs([sw_ll_p], sw_o0, false, "", false, CinderOptConfig.new(0))).to eq(true)
    expect(cinder_compile_inputs([sw_ll_p], sw_o2, false, "", false, CinderOptConfig.new(2))).to eq(true)
    expect(system("'" + sw_o0 + "'")).to eq(true)
    expect(system("'" + sw_o2 + "'")).to eq(true)

  it "passes both halves of ARM64 i128 arguments in registers and on the stack" ->
    if cinder_host_arch() == "arm64"
      ir = <<~LLVM
        define internal i64 @high(i64 %a, i128 %pair, i64 %b) #0 {
        entry:
          %upper = lshr i128 %pair, 64
          %word = trunc i128 %upper to i64
          %x = add i64 %word, %a
          %y = add i64 %x, %b
          ret i64 %y
        }
        define internal i64 @stack(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i128 %x, i64 %h, i128 %y) #0 {
        entry:
          %upper = lshr i128 %x, 64
          %hi = trunc i128 %upper to i64
          %lo = trunc i128 %y to i64
          %words = add i64 %hi, %lo
          %result = add i64 %words, %h
          ret i64 %result
        }
        define i32 @main() {
        entry:
          %a = call i64 @high(i64 5, i128 55340232221128654849, i64 7)
          %b = call i64 @stack(i64 1, i64 2, i64 3, i64 4, i64 5, i64 6, i64 7, i128 55340232221128654849, i64 8, i128 18446744073709551625)
          %one = icmp eq i64 %a, 15
          %two = icmp eq i64 %b, 20
          %ok = and i1 %one, %two
          %rc = select i1 %ok, i32 0, i32 78
          ret i32 %rc
        }
        attributes #0 = { noinline nounwind }
      LLVM
      input = CINDER_SPEC_TMP + "/i128_args.ll"
      write_file(input, ir)
      [0, 3].each ->(level)
        output = CINDER_SPEC_TMP + "/i128_args_" + level.to_s()
        expect(cinder_compile_inputs([input], output, false, "", false, CinderOptConfig.new(level))).to eq(true)
        expect(system("'" + output + "'")).to eq(true)

  # (2026-12-01) Apple's arm64 ABI packs small stack arguments at their natural size and alignment. Cinder gave each
  # an 8-byte slot, so NSEvent keyEventWithType:…isARepeat:(BOOL)keyCode:(uint16) read keyCode 0 ("a") for every
  # posted key. @raw_view is called with (8 x i64, i8 1, i16 0x1234) but reads those stack bytes as one i64:
  # packed, byte 0 is the i8 and bytes 2-3 the i16 (byte 1 is padding, whatever the stack held): 0x12340001 under the
  # mask 0xFFFF00FF; in 8-byte slots it is 1. @mix takes them back as declared.
  it "packs small stack arguments at their natural alignment on macOS and reads them back" ->
    if cinder_host_os() == "macos" && cinder_host_arch() == "arm64"
      pk_ir = <<~LLVM
        define internal i64 @raw_view(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h, i64 %packed) #0 {
        entry:
          %lo = and i64 %packed, 4294902015
          ret i64 %lo
        }

        define internal i64 @mix(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h, i8 %p, i16 %q, i32 %r, i64 %s, i8 %t) #0 {
        entry:
          %p64 = zext i8 %p to i64
          %q64 = zext i16 %q to i64
          %r64 = zext i32 %r to i64
          %t64 = zext i8 %t to i64
          %s1 = add i64 %p64, %q64
          %s2 = add i64 %s1, %r64
          %s3 = add i64 %s2, %s
          %s4 = add i64 %s3, %t64
          %s5 = add i64 %s4, %a
          ret i64 %s5
        }

        define i32 @main() {
        entry:
          %raw = call i64 @raw_view(i64 1, i64 2, i64 3, i64 4, i64 5, i64 6, i64 7, i64 8, i8 1, i16 4660)
          ; 200 + 40000 + 3000000000 + 5 + 7 + 1 = 3000040213
          %m = call i64 @mix(i64 1, i64 2, i64 3, i64 4, i64 5, i64 6, i64 7, i64 8, i8 200, i16 40000, i32 3000000000, i64 5, i8 7)
          %ok1 = icmp eq i64 %raw, 305397761
          %ok2 = icmp eq i64 %m, 3000040213
          %ok = and i1 %ok1, %ok2
          %rc = select i1 %ok, i32 0, i32 77
          ret i32 %rc
        }

        attributes #0 = { noinline nounwind }
      LLVM
      pk_ll_p = CINDER_SPEC_TMP + "/stack_pack.ll"
      write_file(pk_ll_p, pk_ir)
      pk_o0 = CINDER_SPEC_TMP + "/stack_pack_O0"
      pk_o2 = CINDER_SPEC_TMP + "/stack_pack_O2"
      expect(cinder_compile_inputs([pk_ll_p], pk_o0, false, "", false, CinderOptConfig.new(0))).to eq(true)
      expect(cinder_compile_inputs([pk_ll_p], pk_o2, false, "", false, CinderOptConfig.new(2))).to eq(true)
      expect(system("'" + pk_o0 + "'")).to eq(true)
      expect(system("'" + pk_o2 + "'")).to eq(true)

-> cinder_spec_u32_be(bb, off)
  ((bb.read_u8(off) << 24) | (bb.read_u8(off + 1) << 16) | (bb.read_u8(off + 2) << 8) | bb.read_u8(off + 3))

-> cinder_spec_pad_dec(val, width)
  s = val.to_s()
  while s.size() < width
    s = s + " "
  s

-> cinder_spec_build_ar(entries)
  ar = ByteBuf.new(512)
  ar.put_ascii("!<arch>\n")
  i = 0
  while i < entries.size()
    nm = entries[i][0]
    payload = entries[i][1]
    nm_field = nm
    while nm_field.size() < 16
      nm_field = nm_field + " "
    ar.put_ascii(nm_field.slice(0, 16))
    ar.put_ascii("0           ")   # mtime (12)
    ar.put_ascii("0     ")         # uid (6)
    ar.put_ascii("0     ")         # gid (6)
    ar.put_ascii("100644  ")       # mode (8)
    ar.put_ascii(cinder_spec_pad_dec(payload.len, 10))
    ar.put_u8(0x60)
    ar.put_u8(0x0A)
    ar.put_buf(payload)
    ar.put_u8(0x0A) if (ar.len & 1) == 1
    i += 1
  ar

-> cinder_spec_verify_elf64_pie(eb, exp_machine, exp_interp, exp_jump_slot, exp_relative, exp_glob_dat)
  expect(eb != nil && eb.len > 512).to eq(true)
  expect(eb.read_u32_le(0)).to eq(0x464C457F)
  expect(eb.read_u8(4)).to eq(2)                 # ELFCLASS64
  expect(eb.read_u8(5)).to eq(1)                 # ELFDATA2LSB
  expect(eb.read_u16_le(16)).to eq(3)            # ET_DYN (PIE executable)
  expect(eb.read_u16_le(18)).to eq(exp_machine)
  entry_va = eb.read_u64_le(24)
  phoff    = eb.read_u64_le(32)
  shoff    = eb.read_u64_le(40)
  phentsz  = eb.read_u16_le(54)
  phnum    = eb.read_u16_le(56)
  shentsz  = eb.read_u16_le(58)
  shnum    = eb.read_u16_le(60)
  expect(entry_va > 0).to eq(true)
  expect(phoff).to eq(64)
  expect(phentsz).to eq(56)
  expect(phnum >= 7).to eq(true)
  expect(shoff > 0 && shentsz == 64 && shnum >= 14).to eq(true)

  saw_phdr = false
  saw_interp = false
  saw_rx_load = false
  saw_rw_load = false
  saw_dynamic = false
  saw_tls = false
  saw_gnu_stack = false
  dyn_foff = 0
  dyn_filesz = 0

  pi = 0
  while pi < phnum
    po = phoff + pi * 56
    pt = eb.read_u32_le(po)
    pf = eb.read_u32_le(po + 4)
    p_offset = eb.read_u64_le(po + 8)
    p_vaddr  = eb.read_u64_le(po + 16)
    p_filesz = eb.read_u64_le(po + 32)
    p_memsz  = eb.read_u64_le(po + 40)
    if pt == 6
      saw_phdr = true
    elsif pt == 3
      saw_interp = true
      got_interp = eb.slice_ascii(p_offset, p_filesz - 1)
      expect(got_interp).to eq(exp_interp)
    elsif pt == 1
      # Page congruence invariant required by Linux kernel ELF loader!
      expect((p_vaddr & 0xFFF) == (p_offset & 0xFFF)).to eq(true)
      if pf == 5
        saw_rx_load = true
        expect(entry_va >= p_vaddr && entry_va < p_vaddr + p_filesz).to eq(true)
      elsif pf == 6
        saw_rw_load = true
        expect(p_memsz >= p_filesz && p_filesz > 0).to eq(true)
    elsif pt == 2
      saw_dynamic = true
      dyn_foff = p_offset
      dyn_filesz = p_filesz
    elsif pt == 7
      saw_tls = true
      expect(p_memsz >= 8).to eq(true)
    elsif pt == 0x6474E551
      saw_gnu_stack = true
      expect(pf).to eq(6)   # Non-executable RW stack!
    pi += 1

  expect(saw_phdr && saw_interp && saw_rx_load && saw_rw_load && saw_dynamic && saw_tls && saw_gnu_stack).to eq(true)

  # Inspect section headers to locate `.dynstr`, `.dynsym`, `.rela.dyn`, `.rela.plt`, `.plt`
  shstr_sh = shoff + eb.read_u16_le(62) * 64
  shstr_off = eb.read_u64_le(shstr_sh + 24)
  shstr_lim = shstr_off + eb.read_u64_le(shstr_sh + 32)

  dynstr_off = 0; dynstr_sz = 0
  dynsym_off = 0; dynsym_sz = 0
  reladyn_off = 0; reladyn_sz = 0
  relaplt_off = 0; relaplt_sz = 0
  plt_sz = 0

  si = 1
  while si < shnum
    so = shoff + si * 64
    snm_off = eb.read_u32_le(so)
    snm = macho_read_cstr_z(eb, shstr_off + snm_off, shstr_lim)
    s_foff = eb.read_u64_le(so + 24)
    s_sz   = eb.read_u64_le(so + 32)
    if snm == ".dynstr"
      dynstr_off = s_foff; dynstr_sz = s_sz
    elsif snm == ".dynsym"
      dynsym_off = s_foff; dynsym_sz = s_sz
    elsif snm == ".rela.dyn"
      reladyn_off = s_foff; reladyn_sz = s_sz
    elsif snm == ".rela.plt"
      relaplt_off = s_foff; relaplt_sz = s_sz
    elsif snm == ".plt"
      plt_sz = s_sz
    si += 1

  expect(dynstr_sz > 0 && dynsym_sz >= 96 && reladyn_sz >= 48 && relaplt_sz >= 72 && plt_sz >= 64).to eq(true)

  # Verify `.dynamic` `DT_NEEDED` entries & `DF_1_PIE`
  needed_names = []
  saw_jmprel = false
  saw_pie_flag = false
  di = 0
  while di * 16 + 16 <= dyn_filesz
    d_tag = eb.read_u64_le(dyn_foff + di * 16)
    d_val = eb.read_u64_le(dyn_foff + di * 16 + 8)
    break if d_tag == 0
    if d_tag == 1
      needed_names.push(macho_read_cstr_z(eb, dynstr_off + d_val, dynstr_off + dynstr_sz))
    elsif d_tag == 23
      saw_jmprel = true
    elsif d_tag == 0x6FFFFFFB && (d_val & 0x08000000) != 0
      saw_pie_flag = true
    di += 1

  expect(needed_names.include?("libc.so.6")).to eq(true)
  expect(needed_names.include?("libm.so.6")).to eq(true)
  expect(needed_names.include?("libpthread.so.0")).to eq(true)
  expect(needed_names.include?("libdl.so.2")).to eq(true)
  expect(needed_names.include?("libz.so.1")).to eq(true)
  expect(saw_jmprel && saw_pie_flag).to eq(true)

  # Verify `.dynsym` symbols include `__libc_start_main`, `puts`, `malloc`, `environ`, and archive helper? (archive helper is internal-linked!)
  dynsym_names = []
  nsy = dynsym_sz / 24
  yi = 1
  while yi < nsy
    st_nm = eb.read_u32_le(dynsym_off + yi * 24)
    dynsym_names.push(macho_read_cstr_z(eb, dynstr_off + st_nm, dynstr_off + dynstr_sz))
    yi += 1
  expect(dynsym_names.include?("__libc_start_main")).to eq(true)
  expect(dynsym_names.include?("puts")).to eq(true)
  expect(dynsym_names.include?("malloc")).to eq(true)
  expect(dynsym_names.include?("environ")).to eq(true)
  expect(dynsym_names.include?("ar_scale")).to eq(false)
  expect(dynsym_names.include?("ar_unused_bad")).to eq(false)

  # Verify `.rela.plt` entries all have `exp_jump_slot`
  n_rplt = relaplt_sz / 24
  expect(n_rplt >= 3).to eq(true)
  ri = 0
  while ri < n_rplt
    r_info = eb.read_u64_le(relaplt_off + ri * 24 + 8)
    expect(r_info & 0xFFFFFFFF).to eq(exp_jump_slot)
    ri += 1

  # Verify `.rela.dyn` contains both `RELATIVE` (`@g_self_ptr`) and `GLOB_DAT` (`@environ`)
  saw_rel = false
  saw_gdat = false
  n_rdyn = reladyn_sz / 24
  ri = 0
  while ri < n_rdyn
    rt = eb.read_u64_le(reladyn_off + ri * 24 + 8) & 0xFFFFFFFF
    saw_rel = true if rt == exp_relative
    saw_gdat = true if rt == exp_glob_dat
    ri += 1
  expect(saw_rel && saw_gdat).to eq(true)
  true

# `.gnu.version` of a linked ELF64 executable as {import => version name}, with
# "" for an import that names no version; nil when it has no version tables.
-> cinder_spec_elf_import_versions(eb)
  shoff = eb.read_u64_le(40)
  shnum = eb.read_u16_le(60)
  shstr_sh = shoff + eb.read_u16_le(62) * 64
  shstr_off = eb.read_u64_le(shstr_sh + 24)
  shstr_lim = shstr_off + eb.read_u64_le(shstr_sh + 32)
  secs = {}
  si = 1
  while si < shnum
    so = shoff + si * 64
    secs[macho_read_cstr_z(eb, shstr_off + eb.read_u32_le(so), shstr_lim)] = [eb.read_u64_le(so + 24), eb.read_u64_le(so + 32)]
    si += 1
  return nil if secs[".gnu.version"] == nil || secs[".gnu.version_r"] == nil
  str_off = secs[".dynstr"][0]
  str_lim = str_off + secs[".dynstr"][1]
  need = secs[".gnu.version_r"][0]
  expect(macho_read_cstr_z(eb, str_off + eb.read_u32_le(need + 4), str_lim)).to eq("libc.so.6")
  names = {}
  aux = need + eb.read_u32_le(need + 8)
  i = 0
  while i < eb.read_u16_le(need + 2)
    ver = macho_read_cstr_z(eb, str_off + eb.read_u32_le(aux + 8), str_lim)
    expect(eb.read_u32_le(aux)).to eq(elf_sysv_hash(ver))
    names[eb.read_u16_le(aux + 6)] = ver
    aux += eb.read_u32_le(aux + 12)
    i += 1
  out = {}
  yi = 1
  while yi < secs[".dynsym"][1] / 24
    sym = secs[".dynsym"][0] + yi * 24
    if eb.read_u16_le(sym + 6) == 0
      idx = eb.read_u16_le(secs[".gnu.version"][0] + yi * 2)
      out[macho_read_cstr_z(eb, str_off + eb.read_u32_le(sym), str_lim)] = idx == 1 ? "" : names[idx]
    yi += 1
  out

describe "Cinder self-hosted Mach-O 64 & ELF64 direct executable linker" ->
  it "requests the glibc version of imports whose oldest definition differs" ->
    ir = <<~LLVM
      declare i32 @puts(ptr)
      declare ptr @realpath(ptr, ptr)
      declare i32 @pthread_cond_signal(ptr)
      declare i32 @pthread_cond_wait(ptr, ptr)
      declare i32 @glob(ptr, i32, ptr, ptr)
      define i32 @main(i32 %argc, ptr %argv) {
      entry:
        %p = call ptr @realpath(ptr %argv, ptr null)
        %a = call i32 @puts(ptr %p)
        %b = call i32 @pthread_cond_signal(ptr %p)
        %c = call i32 @pthread_cond_wait(ptr %p, ptr %p)
        %d = call i32 @glob(ptr %p, i32 0, ptr null, ptr %p)
        ret i32 %d
      }
    LLVM
    x64 = Elf64ExecLinker.new(ELF_EM_X86_64)
    expect(x64.add_obj_buf("v.o", cinder_compile_ll_x64(ir).build_bytes())).to eq(true)
    vers = cinder_spec_elf_import_versions(x64.link_to_buf())
    expect(vers != nil).to eq(true)
    expect(vers["realpath"]).to eq("GLIBC_2.3")
    expect(vers["pthread_cond_signal"]).to eq("GLIBC_2.3.2")
    expect(vers["pthread_cond_wait"]).to eq("GLIBC_2.3.2")
    expect(vers["glob"]).to eq("GLIBC_2.27")
    expect(vers["puts"]).to eq("")
    a64 = Elf64ExecLinker.new(ELF_EM_AARCH64)
    expect(a64.add_obj_buf("v.o", cinder_compile_ll_a64(ir, false).build_bytes())).to eq(true)
    vers = cinder_spec_elf_import_versions(a64.link_to_buf())
    expect(vers != nil).to eq(true)
    expect(vers["glob"]).to eq("GLIBC_2.27")
    expect(vers["realpath"]).to eq("")
    expect(vers["pthread_cond_wait"]).to eq("")
    plain = Elf64ExecLinker.new(ELF_EM_X86_64)
    expect(plain.add_obj_buf("p.o", cinder_compile_ll_x64("define i32 @main() {\nentry:\n  ret i32 0\n}\n").build_bytes())).to eq(true)
    expect(cinder_spec_elf_import_versions(plain.link_to_buf()) == nil).to eq(true)

  it "applies the target text alignment to live Mach-O atoms and keeps alternate entries together" ->
    ir = <<~LLVM
      define i32 @first() {
      entry:
        ret i32 41
      }
      define i32 @main() {
      entry:
        ret i32 0
      }
    LLVM
    bytes = cinder_compile_ll_a64(ir, true).build_bytes()
    profile = CinderTuning.new("apple-m3-max")
    expect(profile.macho_text_alignment()).to eq(16)
    expect(CinderTuning.new("apple-m5-max").macho_text_alignment()).to eq(4)
    expect(CinderTuning.new("generic").macho_text_alignment()).to eq(4)
    [16, 32, 64].each ->(alignment)
      profile.load_text("macho-text-align=" + alignment.to_s())
      linker = MachO64ExecLinker.new(profile)
      linker.export_dynamic = true
      expect(linker.add_obj_buf("pair.o", bytes)).to eq(true)
      expect(linker.link_to_buf("pair") != nil).to eq(true)
      text = linker.explicit_objs[0].sections[1]
      expect(text.atom_out_off[1]).to eq(alignment)
    profile.load_text("macho-text-align=13")
    expect(profile.macho_text_alignment()).to eq(4)
    linker = MachO64ExecLinker.new(CinderTuning.new("apple-m3-max"))
    expect(linker.add_obj_buf("alternate.o", bytes)).to eq(true)
    obj = linker.explicit_objs[0]
    obj.sym_ndesc[1] = 0x0200 ## u16
    expect(linker.link_to_buf("alternate") != nil).to eq(true)
    expect(obj.sections[1].ds_enabled).to eq(false)

  it "keeps an unreferenced leading function only when exporting it" ->
    ir = <<~LLVM
      define i32 @unreachable_first() {
      entry:
        ret i32 41
      }
      define i32 @main() {
      entry:
        ret i32 0
      }
    LLVM
    [false, true].each ->(exported)
      mac = MachO64ExecLinker.new()
      mac.export_dynamic = exported
      expect(mac.add_obj_buf("first.o", cinder_compile_ll_a64(ir, true).build_bytes())).to eq(true)
      expect(mac.link_to_buf("first") != nil).to eq(true)
      text = mac.explicit_objs[0].sections[1]
      expect(text.atom_live[0]).to eq(exported ? 1 : 0)
      expect(text.atom_live[1]).to eq(1)
      [ELF_EM_X86_64, ELF_EM_AARCH64].each ->(machine)
        elf = Elf64ExecLinker.new(machine)
        elf.export_dynamic = exported
        obj = machine == ELF_EM_X86_64 ? cinder_compile_ll_x64(ir) : cinder_compile_ll_a64(ir, false)
        expect(elf.add_obj_buf("first.o", obj.build_bytes())).to eq(true)
        expect(elf.link_to_buf() != nil).to eq(true)
        text = elf.explicit_objs[0].sections[1]
        expect(text.atom_live[0]).to eq(exported ? 1 : 0)
        expect(text.atom_live[1]).to eq(1)

  it "discards unreachable Mach-O constants and preserves references, alignment and pins" ->
    ir = <<~LLVM
      @dead = private constant [16 x i8] c"unused-constant\00"
      @live = private constant [16 x i8] c"output-constant\00"
      @pin = private constant [16 x i8] c"pinned-constant\00"
      @addr = private constant [16 x i8] c"stored-constant\00"
      @exported = constant [16 x i8] c"public-constant\00"
      @ptr = global ptr @addr
      define i32 @main() {
      entry:
        %c = load i8, ptr @live
        %ok = icmp eq i8 %c, 111
        %rc = select i1 %ok, i32 0, i32 1
        ret i32 %rc
      }
    LLVM
    obj = cinder_compile_ll_a64(ir, true)
    obj.mark_no_dead_strip("pin")
    bb = obj.build_bytes()
    [false, true].each ->(exported)
      linker = MachO64ExecLinker.new()
      linker.export_dynamic = exported
      expect(linker.add_obj_buf("constants.o", bb)).to eq(true)
      exe = linker.link_to_buf("constants")
      data = exe.slice_ascii(0, exe.len)
      expect(data.index("unused-constant") == nil).to eq(true)
      expect(data.index("public-constant") != nil).to eq(exported)
      expect(data.index("pinned-constant") != nil).to eq(true)
      expect(data.index("stored-constant") != nil).to eq(true)
      off = data.index("output-constant")
      expect(off != nil && (off & 31) == 16).to eq(true)
    # A section-relative reference can point between any two labels.
    # Change @ptr to an absolute pointer relocated against __const
    # instead of the symbol @addr. Keep the same target at offset 48.
    parsed = MachOInputObj.new("constants.o", bb, 0, bb.len)
    expect(parsed.parse()).to eq(true)
    const_id = 0
    dsec = nil
    si = 1
    while si < parsed.sections.size()
      sec = parsed.sections[si]
      const_id = si if sec.out_kind == MEXEC_RODATA
      dsec = sec if sec.out_kind == MEXEC_DATA
      si += 1
    expect(dsec.nreloc).to eq(1)
    bb.patch_u32_le(dsec.reloff + 4, (3 << 25) | const_id)
    bb.patch_u64_le(dsec.foff, parsed.sections[const_id].in_addr + 48)
    linker = MachO64ExecLinker.new()
    expect(linker.add_obj_buf("whole.o", bb)).to eq(true)
    exe = linker.link_to_buf("whole")
    expect(exe.slice_ascii(0, exe.len).index("unused-constant") != nil).to eq(true)

  it "direct-links macOS ARM64 MH_EXECUTE binaries (libSystem, pointer globals, strings, .a archives, TLS, & SHA-256 CS_SuperBlob) with PATH=\"\"" ->
    ar_live_ll = <<~LLVM
      define i64 @ar_bonus(i64 %x) {
      entry:
        %r = add i64 %x, 1000
        ret i64 %r
      }
    LLVM
    ar_dead_ll = <<~LLVM
      declare i64 @never_defined_anywhere()
      define i64 @ar_dead() {
      entry:
        %z = call i64 @never_defined_anywhere()
        ret i64 %z
      }
    LLVM
    main_ll = <<~LLVM
      @fmt_msg = private unnamed_addr constant [19 x i8] c"direct-macho-ok|1\00\00", align 1
      @g_val = global i64 41, align 8
      @g_ptr = global ptr @g_val, align 8
      @t_acc = internal thread_local global i64 0, align 8

      declare i32 @puts(ptr)
      declare ptr @malloc(i64)
      declare void @free(ptr)
      declare i64 @ar_bonus(i64)

      define i32 @main() {
      entry:
        %m = call ptr @malloc(i64 16)
        store i64 101, ptr %m, align 8
        %v0 = load i64, ptr %m, align 8
        call void @free(ptr %m)
        %gp = load ptr, ptr @g_ptr, align 8
        %gv = load i64, ptr %gp, align 8
        %tv = load i64, ptr @t_acc, align 8
        %tv2 = add i64 %tv, %v0
        store i64 %tv2, ptr @t_acc, align 8
        %tv3 = load i64, ptr @t_acc, align 8
        %s0 = add i64 %gv, %tv3
        %s1 = call i64 @ar_bonus(i64 %s0)
        %pr = call i32 @puts(ptr @fmt_msg)
        %ok = icmp eq i64 %s1, 1142
        %rc = select i1 %ok, i32 0, i32 71
        ret i32 %rc
      }
    LLVM

    ar_live_bb = cinder_compile_ll_a64(ar_live_ll, true).build_bytes()
    ar_dead_bb = cinder_compile_ll_a64(ar_dead_ll, true).build_bytes()
    ar_bb = cinder_spec_build_ar([["ar_live.o", ar_live_bb], ["ar_dead.o", ar_dead_bb]])
    ar_path = CINDER_SPEC_TMP + "/libdirect_helper.a"
    expect(ar_bb.write_file(ar_path)).to eq(true)

    main_ll_path = CINDER_SPEC_TMP + "/direct_standalone.ll"
    mac_bin_path = CINDER_SPEC_TMP + "/direct_standalone_bin"
    write_file(main_ll_path, main_ll)

    if cinder_host_os() == "macos" && cinder_host_arch() == "arm64"
      root = cinder_tungsten_root()
      cinder_cli = root + "/bits/tungsten-cinder/bin/cinder"
      hm = env("HOME")
      hm = "/tmp" if hm == nil || hm == ""

      # Link standalone `.ll` + `.a` AND a `.w` script with `PATH=""` (proving zero external clang/ld/codesign spawns!)
      cmd_ll = "HOME=" + cinder_shq(hm) + " PATH='' " + cinder_shq(cinder_cli) + " --direct-link " + cinder_shq(main_ll_path) + " " + cinder_shq(ar_path) + " -o " + cinder_shq(mac_bin_path)
      expect(system(cmd_ll)).to eq(true)

      hello_w_p = CINDER_SPEC_TMP + "/zero_path_hello.w"
      hello_bin_p = CINDER_SPEC_TMP + "/zero_path_hello_bin"
      write_file(hello_w_p, "<< \"zero-path-ok\"\n")
      cmd_hw = "HOME=" + cinder_shq(hm) + " PATH='' " + cinder_shq(cinder_cli) + " --direct-link " + cinder_shq(hello_w_p) + " -o " + cinder_shq(hello_bin_p)
      expect(system(cmd_hw)).to eq(true)

      # Verify Apple `codesign --verify` accepts our in-process SHA-256 `CS_SuperBlob`!
      expect(system("/usr/bin/codesign --verify " + cinder_shq(mac_bin_path) + " >/dev/null 2>&1")).to eq(true)
      expect(system("/usr/bin/codesign --verify " + cinder_shq(hello_bin_p) + " >/dev/null 2>&1")).to eq(true)

      # Execute both binaries and verify exit status 0 & exact stdout
      expect(system("'" + mac_bin_path + "' >/dev/null")).to eq(true)
      expect(capture("'" + mac_bin_path + "'").strip()).to eq("direct-macho-ok|1")
      expect(capture("'" + hello_bin_p + "'").strip()).to eq("zero-path-ok")
      mb = cinder_read_raw_file_buf(mac_bin_path)
    else
      lnk = MachO64ExecLinker.new()
      expect(lnk.add_obj_buf("main.o", cinder_compile_ll_a64(main_ll, true).build_bytes())).to eq(true)
      expect(lnk.add_archive_file(ar_path)).to eq(true)
      mb = lnk.link_to_buf("direct_standalone_bin")

    # Verify Mach-O 64 `MH_EXECUTE` header, 16KB segments, chained fixups, & `CS_SuperBlob` invariants
    expect(mb != nil && mb.len >= 0x8000).to eq(true)
    expect(mb.read_u32_le(0)).to eq(0xFEEDFACF)
    expect(mb.read_u32_le(4)).to eq(0x0100000C)
    expect(mb.read_u32_le(12)).to eq(2)            # MH_EXECUTE
    mflags = mb.read_u32_le(24)
    expect((mflags & 0x00A00085)).to eq(0x00A00085) # NOUNDEFS | DYLDLINK | TWOLEVEL | PIE | HAS_TLV_DESCRIPTORS

    ncmds = mb.read_u32_le(16)
    coff = 32
    saw_cf = false
    saw_trie = false
    saw_main = false
    saw_libsys = false
    cs_foff = 0
    cs_sz = 0
    ci = 0
    while ci < ncmds
      lc = mb.read_u32_le(coff)
      lcsz = mb.read_u32_le(coff + 4)
      if lc == 0x19
        seg_nm = macho_read_pad16_str(mb, coff + 8)
        seg_va = mb.read_u64_le(coff + 24)
        seg_vmsz = mb.read_u64_le(coff + 32)
        expect((seg_va & 0x3FFF)).to eq(0)
        expect((seg_vmsz & 0x3FFF)).to eq(0) if seg_nm != "__PAGEZERO"
      elsif lc == 0x80000034
        saw_cf = true
      elsif lc == 0x80000033
        saw_trie = true
      elsif lc == 0x80000028
        saw_main = true
      elsif lc == 0x0C
        dl_nm = macho_read_cstr_z(mb, coff + mb.read_u32_le(coff + 8), coff + lcsz)
        saw_libsys = true if dl_nm == "/usr/lib/libSystem.B.dylib"
      elsif lc == 0x1D
        cs_foff = mb.read_u32_le(coff + 8)
        cs_sz = mb.read_u32_le(coff + 12)
      coff += lcsz
      ci += 1

    expect(saw_cf && saw_trie && saw_main && saw_libsys && cs_foff > 0 && cs_sz > 108).to eq(true)
    expect(cinder_spec_u32_be(mb, cs_foff)).to eq(0xFADE0CC0)        # CSMAGIC_EMBEDDED_SIGNATURE
    expect(cinder_spec_u32_be(mb, cs_foff + 20)).to eq(0xFADE0C02)   # CSMAGIC_CODEDIRECTORY
    expect(cinder_spec_u32_be(mb, cs_foff + 28)).to eq(0x00020400)   # version 0x20400
    expect(cinder_spec_u32_be(mb, cs_foff + 32)).to eq(0x00020002)   # CS_ADHOC | CS_LINKER_SIGNED
    expect(mb.read_u8(cs_foff + 57)).to eq(2)                        # CS_HASHTYPE_SHA256
    expect(mb.read_u8(cs_foff + 59)).to eq(12)                       # pageSize = 12 (4096 B)

  it "direct-links a full Tungsten .w program compiled via tungsten --ll + runtime.a with PATH=/nonexistent" ->
    root = cinder_tungsten_root()
    tungsten_cli = root + "/bin/tungsten"
    cinder_cli = root + "/bits/tungsten-cinder/bin/cinder"
    hm = env("HOME")
    hm = "/tmp" if hm == nil || hm == ""

    full_w_p = CINDER_SPEC_TMP + "/full_rt_direct.w"
    full_ll_p = CINDER_SPEC_TMP + "/full_rt_direct.ll"
    bin_dir_p = CINDER_SPEC_TMP + "/full_rt_direct_bin"
    bin_sys_p = CINDER_SPEC_TMP + "/full_rt_sysld_bin"

    full_prog = <<~WPROG
      xs = [3, 1, 4, 1, 5, 9]
      acc = 0
      i = 0
      while i < xs.size
        v = xs[i]
        acc += v * v
        i += 1
      << "full-direct:[acc]"
    WPROG
    write_file(full_w_p, full_prog)
    expect(system(cinder_shq(tungsten_cli) + " --ll " + cinder_shq(full_w_p) + " > " + cinder_shq(full_ll_p))).to eq(true)

    # Link with `--direct-link` under `PATH=/nonexistent` (zero subprocesses!) AND compare against `--system-ld`
    cmd_direct = "HOME=" + cinder_shq(hm) + " PATH=/nonexistent " + cinder_shq(cinder_cli) + " --direct-link " + cinder_shq(full_ll_p) + " -o " + cinder_shq(bin_dir_p)
    expect(system(cmd_direct)).to eq(true)
    expect(system(cinder_shq(cinder_cli) + " --system-ld " + cinder_shq(full_ll_p) + " -o " + cinder_shq(bin_sys_p))).to eq(true)

    if cinder_host_os() == "macos"
      expect(system("/usr/bin/codesign --verify " + cinder_shq(bin_dir_p) + " >/dev/null 2>&1")).to eq(true)

    out_direct = capture("'" + bin_dir_p + "'").strip()
    out_sysld  = capture("'" + bin_sys_p + "'").strip()
    expect(out_direct).to eq("full-direct:133")
    expect(out_sysld).to eq("full-direct:133")

  it "passes variadic (...) arguments per Darwin ARM64 stack ABI (snprintf & fcntl)" ->
    va_ll_p = CINDER_SPEC_TMP + "/vararg_abi.ll"
    va_bin_p = CINDER_SPEC_TMP + "/vararg_abi_bin"
    cinder_cli = cinder_tungsten_root() + "/bits/tungsten-cinder/bin/cinder"
    va_ll = <<~LLVM
      @fmt = private unnamed_addr constant [12 x i8] c"%d:%lld:%s\0A\00", align 1
      @tag = private unnamed_addr constant [3 x i8] c"ok\00", align 1
      declare i32 @snprintf(ptr, i64, ptr, ...) nounwind
      declare i32 @puts(ptr) nounwind
      define i32 @main() {
      entry:
        %buf = alloca [64 x i8], align 8
        %n = call i32 (ptr, i64, ptr, ...) @snprintf(ptr %buf, i64 64, ptr @fmt, i32 42, i64 9001, ptr @tag)
        %ok = icmp eq i32 %n, 11
        br i1 %ok, label %good, label %bad
      good:
        %p = call i32 @puts(ptr %buf)
        ret i32 0
      bad:
        ret i32 7
      }
    LLVM
    write_file(va_ll_p, va_ll)
    expect(system(cinder_shq(cinder_cli) + " --direct-link " + cinder_shq(va_ll_p) + " -o " + cinder_shq(va_bin_p))).to eq(true)
    expect(capture(cinder_shq(va_bin_p)).strip()).to eq("42:9001:ok")

  it "generates and validates Linux x86_64 and aarch64 ELF64 ET_DYN PIE dynamic executables (_start, PT_INTERP, PT_DYNAMIC, PT_TLS, DT_NEEDED, .rela.plt)" ->
    elf_ar_live_ll = <<~LLVM
      define i64 @ar_scale(i64 %v) {
      entry:
        %r = mul i64 %v, 3
        ret i64 %r
      }
    LLVM
    elf_ar_dead_ll = <<~LLVM
      declare void @missing_ext_sym()
      define void @ar_unused_bad() {
      entry:
        call void @missing_ext_sym()
        ret void
      }
    LLVM
    elf_main_ll = <<~LLVM
      @g_msg = private unnamed_addr constant [12 x i8] c"elf-pie-ok\00\00", align 1
      @g_num = global i64 14, align 8
      @g_self_ptr = global ptr @g_num, align 8
      @t_slot = internal thread_local global i64 0, align 8
      @environ = external global ptr, align 8

      declare i32 @puts(ptr)
      declare ptr @malloc(i64)
      declare i64 @ar_scale(i64)

      define i32 @main(i32 %argc, ptr %argv) {
      entry:
        %m = call ptr @malloc(i64 8)
        %envp = load ptr, ptr @environ, align 8
        %sp = load ptr, ptr @g_self_ptr, align 8
        %nv = load i64, ptr %sp, align 8
        %sc = call i64 @ar_scale(i64 %nv)
        store i64 %sc, ptr @t_slot, align 8
        %tv = load i64, ptr @t_slot, align 8
        %pr = call i32 @puts(ptr @g_msg)
        %ok = icmp eq i64 %tv, 42
        %rc = select i1 %ok, i32 0, i32 9
        ret i32 %rc
      }
    LLVM

    # 1. Linux x86_64 (`EM_X86_64 = 62`)
    x64_ar_bb = cinder_spec_build_ar([
      ["ar_scale.o", cinder_compile_ll_x64(elf_ar_live_ll).build_bytes()],
      ["ar_dead.o",  cinder_compile_ll_x64(elf_ar_dead_ll).build_bytes()]
    ])
    x64_ar_p = CINDER_SPEC_TMP + "/libelf_x64.a"
    expect(x64_ar_bb.write_file(x64_ar_p)).to eq(true)

    x64_lnk = Elf64ExecLinker.new(ELF_EM_X86_64)
    expect(x64_lnk.add_obj_buf("main_x64.o", cinder_compile_ll_x64(elf_main_ll).build_bytes())).to eq(true)
    expect(x64_lnk.apply_link_options(nil, "-lz " + cinder_shq(x64_ar_p))).to eq(true)
    x64_pie = x64_lnk.link_to_buf()
    cinder_spec_verify_elf64_pie(x64_pie, 62, "/lib64/ld-linux-x86-64.so.2", 7, 8, 6)

    # 2. Linux aarch64 (`EM_AARCH64 = 183`)
    a64_ar_bb = cinder_spec_build_ar([
      ["ar_scale.o", cinder_compile_ll_a64(elf_ar_live_ll, false).build_bytes()],
      ["ar_dead.o",  cinder_compile_ll_a64(elf_ar_dead_ll, false).build_bytes()]
    ])
    a64_ar_p = CINDER_SPEC_TMP + "/libelf_a64.a"
    expect(a64_ar_bb.write_file(a64_ar_p)).to eq(true)

    a64_lnk = Elf64ExecLinker.new(ELF_EM_AARCH64)
    a64_obj = cinder_compile_ll_a64(elf_main_ll, false)
    expect(cinder_spec_has_insn?(a64_obj.text, 0xD53BD040, 0xFFFFFFE0)).to eq(true)
    expect(a64_obj.text_rel_kind.include?(CREL_A64_TLSLE_HI12)).to eq(true)
    expect(a64_obj.text_rel_kind.include?(CREL_A64_TLSLE_LO12)).to eq(true)
    expect(a64_lnk.add_obj_buf("main_a64.o", a64_obj.build_bytes())).to eq(true)
    expect(a64_lnk.apply_link_options(nil, "-lz " + cinder_shq(a64_ar_p))).to eq(true)
    a64_pie = a64_lnk.link_to_buf()
    cinder_spec_verify_elf64_pie(a64_pie, 183, "/lib/ld-linux-aarch64.so.1", 1026, 1027, 1025)

    system("rm -rf '" + CINDER_SPEC_TMP + "'")

# True when the 32-bit instruction word (after masking) appears in the first
# `size` bytes of `buf`.
-> cinder_spec_has_insn?(buf, word, mask = 0xFFFFFFFF, size = nil)
  off = 0
  size = buf.len if size == nil
  while off + 4 <= size
    return true if (buf.read_u32_le(off) & mask) == word
    off += 1
  false

# Where the machine code of a Mach-O program ends. The checksums of the code
# signature behind it can contain any word.
-> cinder_spec_macho_code_end(buf)
  cmd = 32
  buf.read_u32_le(16).times ->
    # LC_SEGMENT_64 "__TEXT"; its first section is __text.
    if buf.read_u32_le(cmd) == 0x19 && buf.read_u32_le(cmd + 8) == 0x45545F5F && buf.read_u32_le(cmd + 12) == 0x5458
      return buf.read_u32_le(cmd + 72 + 48) + buf.read_u32_le(cmd + 72 + 40)
    cmd += buf.read_u32_le(cmd + 4)
  raise "no __TEXT segment"

# Exercise every nonempty, non-full run and rotation independently.
-> cinder_check_masks(bits)
  size = 2
  count = 0
  while size <= bits
    n = 1
    while n < size
      element = (1 << n) - 1
      rot = 0
      while rot < size
        value = element
        pos = size
        while pos < bits
          value = (value << size) | element
          pos += size
        expected = ((size == 64 ? 1 : 0) << 12) | (rot << 6) | ((0 - 2 * size) & 63) | (n - 1)
        return 0 if a64_encode_bitmask_imm(value, bits) != expected
        if bits == 64 && value > 9223372036854775807
          return 0 if a64_encode_bitmask_imm(value - 0x10000000000000000, bits) != expected
        element = (element >> 1) | ((element & 1) << (size - 1))
        count += 1
        rot += 1
      n += 1
    size *= 2
  count

describe "Cinder wide integer arithmetic" ->
  it "splits internal products and loop-carried sums into low and high words" ->
    ir = <<~LLVM
      define i64 @dot(i64 %a, i64 %b, i64 %n) {
      entry:
        %x = zext i64 %a to i128
        %y = zext i64 %b to i128
        %product = mul i128 %x, %y
        br label %loop
      loop:
        %i = phi i64 [ 0, %entry ], [ %next, %loop ]
        %sum = phi i128 [ 18446744073709551615, %entry ], [ %s, %loop ]
        %s = add i128 %sum, %product
        %next = add i64 %i, 1
        %more = icmp ult i64 %next, %n
        br i1 %more, label %loop, label %exit
      exit:
        %high = lshr i128 %s, 64
        %word = trunc i128 %high to i64
        ret i64 %word
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    expect(LLLimbSplit.new(fn_ir).run()).to eq(true)
    expect(fn_ir.val_tys.include?(LLTY_I128)).to eq(false)
    phis = fn_ir.blocks[1].phis
    expect(phis.size()).to eq(3)
    expect(phis[1].extra[0][2]).to eq(-1)
    expect(phis[2].extra[0][2]).to eq(0)
    expect(phis[2].extra[1][2] == phis[1].extra[1][2]).to eq(false)
    # A widened 64-by-64 product has no cross terms or high copies.
    ops = []
    fn_ir.blocks[0].insts.each ->(ins)
      ops.push(ins.op)
    expect(ops).to eq([:copy, :copy, :mul, :umulh, :br])

  it "leaves wide stores, escaping arguments and variable shifts intact" ->
    ["store i128 %p, ptr %out", "call void @sink(i128 %p)", "%q = lshr i128 %p, %x"].each ->(consumer)
      ir = <<~LLVM
        declare void @sink(i128)
        define i64 @wide(i64 %a, ptr %out) {
        entry:
          %x = zext i64 %a to i128
          %p = mul i128 %x, %x
          CONSUMER
          %v = trunc i128 %p to i64
          ret i64 %v
        }
      LLVM
      input = ir.gsub("CONSUMER", consumer)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      n = fn_ir.n_vals
      expect(LLLimbSplit.new(fn_ir).run()).to eq(false)
      expect(fn_ir.n_vals).to eq(n)
      expect(fn_ir.blocks[0].insts[1].ty).to eq(LLTY_I128)


describe "Cinder ARM64 scalar selection" ->
  it "expands bounded integer updates in order and preserves the exit induction value" ->
    ir = read_file(__DIR__ + "/fixtures/scalar.ll")
    start = ir.index("define i64 @four_bins")
    loop_ir = ir.slice(start, ir.size() - start)
    ordered = loop_ir.gsub("load i32", "load volatile i32")
    nonzero = loop_ir.gsub("\[ 0, %entry ]", "\[ 1, %entry ]")
    long = loop_ir.gsub("%i, 4", "%i, 9")
    [loop_ir, ordered, nonzero, long].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      expect(ll_unroll_small_nest(fn_ir, CinderOptConfig.new(3))).to eq(input == loop_ir)
      if input == loop_ir
        ll_fold_memory(fn_ir)
        stores = 0
        scales = 0
        fn_ir.blocks.each ->(blk)
          blk.insts.each ->(ins)
            stores += 1 if ins.op == :store
            scales += 1 if ins.op == :gep && ins.extra != nil && ins.extra[0][2] == 4
            expect(ins.op == :trunc || ins.op == :cond_br).to eq(false)
            expect(ins.v0).to eq(4) if ins.op == :ret
        expect(stores).to eq(4)
        expect(scales).to eq(4)

  it "keeps reused indices, wrapping shifts and ordered stores intact" ->
    ir = <<~LLVM
      define i64 @narrow(ptr %p, i64 %i) {
      entry:
        %shift = shl i64 %i, 2
        %q = getelementptr i8, ptr %p, i64 %shift
        %v = trunc i64 %i to i16
        store i16 %v, ptr %q, align 2
        ret i64 %shift
      }
    LLVM
    ordered = ir.gsub("store i16", "store volatile i16")
    small = ir.gsub("i64", "i32").gsub("ret i32 %shift", "ret i32 0")
    shared = ir.gsub("ret i64 %shift", "%wide = zext i16 %v to i64\n  ret i64 %wide")
    [ir, ordered, small, shared].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_fold_memory(fn_ir)
      ops = []
      fn_ir.blocks[0].insts.each ->(ins)
        ops.push(ins.op)
      expect(ops.include?(:shl)).to eq(input != shared)
      expect(ops.include?(:trunc)).to eq(input == ordered || input == shared)

  it "compacts promoted slots around an escaping allocation" ->
    ir = <<~LLVM
      declare void @observe(ptr)
      define i64 @mix(i64 %a) {
      entry:
        %first = alloca [4 x i64], align 16
        %kept = alloca [2 x i64], align 16
        %last = alloca i64, align 8
        store i64 %a, ptr %first
        call void @observe(ptr %kept)
        %x = load i64, ptr %first
        store i64 %x, ptr %last
        %y = load i64, ptr %last
        ret i64 %y
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_pass_sroa(fn_ir)
    expect(fn_ir.alloca_bytes).to eq(16)
    insts = fn_ir.blocks[0].insts
    expect(insts.size()).to eq(3)
    expect(insts[0].op).to eq(:alloca)
    expect(insts[0].v0).to eq(0)
    expect(insts[2].v0).to eq(0)

  it "defers optional bodies without losing mandatory hints or later callers" ->
    ir = "define i64 @required(i64 %x) {\nentry:\n  ; "
    i = 0
    while i < 32
      ir += "padding "
      i += 1
    ir += "\n"
    ir += <<~LLVM
        ; tungsten:alwaysinline
        ret i64 %x
      }
      define i64 @optional(i64 %x) {
      entry:
        ret i64 %x
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    ctx = LLInlineContext.new(ir, src, info, CinderOptConfig.new(3))
    sid = info.sym_to_id["optional"]
    expect(ctx.get_callee(sid, true)).to eq(nil)
    expect(ctx.callee_cache[sid]).to eq(nil)
    expect(ctx.get_callee(info.sym_to_id["required"], true) != nil).to eq(true)
    expect(ctx.get_callee(sid, false) != nil).to eq(true)
    expect(ctx.get_callee(sid, true)).to eq(nil)

  it "drains long chains of mandatory multi-block calls and repairs the successor PHI" ->
    ir = "define i64 @chain(i64 %v0, i1 %c) {\nentry:\n  br i1 %c, label %many, label %exit\nmany:\n"
    i = 0
    while i < 120
      ir += "  %v[i + 1] = call i64 @step(i64 %v[i], i1 %c)\n"
      i += 1
    ir += <<~LLVM
        br label %exit
      exit:
        %v = phi i64 [ %v0, %entry ], [ %v120, %many ]
        ret i64 %v
      }
      define internal i64 @step(i64 %x, i1 %c) alwaysinline {
      entry:
        br i1 %c, label %inc, label %dec
      inc:
        %a = add i64 %x, 1
        ret i64 %a
      dec:
        %b = sub i64 %x, 1
        ret i64 %b
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    cfg = CinderOptConfig.new(3)
    ctx = LLInlineContext.new(ir, src, info, cfg)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_pass_inline(fn_ir, ctx, cfg)
    adds = 0
    calls = 0
    fn_ir.blocks.each ->(blk)
      blk.insts.each ->(ins)
        adds += 1 if ins.op == :add
        calls += 1 if ins.op == :call
    expect(adds).to eq(120)
    expect(calls).to eq(0)
    exit_id = fn_ir.blk_map["exit"]
    pred = fn_ir.blocks[exit_id].phis[0].extra[1][0]
    expect(pred != fn_ir.blk_map["many"]).to eq(true)
    expect(fn_ir.blocks[pred].insts[0].v0).to eq(exit_id)

  it "places PHIs only where live stores can meet across loop iterations" ->
    ir = read_file(__DIR__ + "/fixtures/scalar.ll")
    start = ir.index("define i64 @slot_loop")
    input = ir.slice(start, ir.size() - start)
    info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
    fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
    before = fn_ir.n_vals
    ll_pass_sroa(fn_ir)
    expect(fn_ir.alloca_bytes).to eq(0)
    # a and b each need a header and a join PHI. The unreachable
    # write to c must not introduce a merge or a live incoming edge.
    expect(fn_ir.n_vals - before).to eq(4)
    expect(fn_ir.blocks[fn_ir.blk_map["head"]].phis.size()).to eq(3)
    join = fn_ir.blocks[fn_ir.blk_map["join"]]
    expect(join.phis.size()).to eq(2)
    join.phis.each ->(ph)
      expect(ph.extra.size()).to eq(2)

  it "preserves double literal bits through integer casts in precise mode" ->
    ["0x8000000000000000", "0x7ff8000000001234", "0x4031000000000000"].each ->(bits)
      ir = "define i64 @bits() {\nentry:\n  %v = bitcast double [bits] to i64\n  ret i64 %v\n}\n"
      info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
      fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
      cfg = CinderOptConfig.new(3)
      cfg.strict_math = true
      ll_pass_const_fold(fn_ir, cfg)
      insts = fn_ir.blocks[0].insts
      expect(insts.size()).to eq(1)
      expect(insts[0].k0).to eq(LLOP_IMM)
      expect(insts[0].v0).to eq(ll_parse_i64(bits))

  it "escapes all slab bytes and respects a nonzero source offset" ->
    buf = ByteBuf.new(260)
    buf.put_u8(99)
    want = StringBuffer(1024)
    hex = "0123456789ABCDEF"
    i = 0
    while i < 256
      buf.put_u8(i)
      if i >= 32 && i <= 126 && i != 34 && i != 92
        want << i.chr()
      else
        want << "\\"
        want << hex.slice(i >> 4, 1)
        want << hex.slice(i & 15, 1)
      i += 1
    buf.put_u8(99)
    expect(lto_encode_llvm_cbytes(buf, 1, 256)).to eq(want.to_s())
    expect(lto_encode_llvm_cbytes(buf, 0, 0)).to eq("")

  it "reuses simultaneous last uses in order without crossing register banks" ->
    ir = <<~LLVM
      declare void @consume(i64, double, i64, double)
      define void @reuse(i64 %x, double %y) {
      entry:
        %a = add i64 %x, 1
        %b = fadd double %y, 1.0
        %c = add i64 %x, 2
        %d = fadd double %y, 2.0
        call void @consume(i64 %a, double %b, i64 %c, double %d)
        %e = add i64 %x, 3
        %f = fadd double %y, 3.0
        %g = add i64 %x, 4
        %h = fadd double %y, 4.0
        call void @consume(i64 %e, double %f, i64 %g, double %h)
        ret void
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_assign_stack_slots(fn_ir, true)
    slots = fn_ir.val_slot
    ids = fn_ir.val_map
    expect(slots[ids["a"]] != slots[ids["c"]]).to eq(true)
    expect(slots[ids["b"]] != slots[ids["d"]]).to eq(true)
    expect(slots[ids["e"]]).to eq(slots[ids["c"]])
    expect(slots[ids["f"]]).to eq(slots[ids["d"]])
    expect(slots[ids["g"]]).to eq(slots[ids["a"]])
    expect(slots[ids["h"]]).to eq(slots[ids["b"]])

  it "forwards from a sole predecessor without sharing writes or crossing joins" ->
    ir = read_file(__DIR__ + "/fixtures/scalar.ll")
    start = ir.index("define i64 @branch_load")
    input = ir.slice(start, ir.size() - start)
    info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
    fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
    ll_pass_gvn(fn_ir, true)
    expect(fn_ir.blocks[fn_ir.blk_map["read"]].insts.size()).to eq(1)
    expect(fn_ir.blocks[fn_ir.blk_map["write"]].insts[1].op).to eq(:load)
    join = fn_ir.blocks[fn_ir.blk_map["end"]]
    expect(join.phis[0].extra[1][2]).to eq(fn_ir.val_map["a"])
    expect(join.insts[0].op).to eq(:load)

  it "drops predecessor memory facts at calls, fences and ordered accesses" ->
    ["call void @escape()", "fence seq_cst", "store volatile i64 0, ptr %p", "%t = load volatile i64, ptr %p"].each ->(barrier)
      ir = <<~LLVM
        declare void @escape()
        define i64 @checked(ptr %p, i1 %c) {
        entry:
          store i64 42, ptr %p
          br i1 %c, label %yes, label %no
        yes:
          BARRIER
          %a = load i64, ptr %p
          ret i64 %a
        no:
          %b = load i64, ptr %p
          ret i64 %b
        }
      LLVM
      ir = ir.gsub("BARRIER", barrier)
      info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
      fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
      ll_pass_gvn(fn_ir, true)
      yes = fn_ir.blocks[fn_ir.blk_map["yes"]].insts
      expect(yes[yes.size() - 2].op).to eq(:load)
      no = fn_ir.blocks[fn_ir.blk_map["no"]].insts
      expect(no.size()).to eq(1)
      expect(no[0].k0).to eq(LLOP_IMM)
      expect(no[0].v0).to eq(42)

  it "removes redundant bit tests but retains the unknown low bit" ->
    ir = read_file(__DIR__ + "/fixtures/scalar.ll")
    start = ir.index("define i64 @test_flags")
    input = ir.slice(start, ir.size() - start)
    info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
    fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
    ll_pass_const_fold(fn_ir, CinderOptConfig.new(3))
    ll_pass_dce(fn_ir)
    names = {}
    fn_ir.blocks[0].insts.each ->(ins)
      names[ins.dst] = ins
    ["signed", "neg", "truth", "unsigned", "known", "clear"].each ->(nm)
      expect(names[fn_ir.val_map[nm]]).to eq(nil)
    expect(names[fn_ir.val_map["both"]].op).to eq(:and)
    expect(names[fn_ir.val_map["left"]].v1).to eq(16)

  it "uses frame-relative register pairs beyond the SP offset range" ->
    # The buffer puts the saved registers past SP + 504. The counter, its bound
    # and the two doubles live across the call in every pass of the loop.
    ir = <<~LLVM
      declare void @fill(ptr)
      define double @far(i64 %n, double %x) {
      entry:
        %buf = alloca [1024 x i8], align 16
        br label %loop
      loop:
        %i = phi i64 [ 0, %entry ], [ %next, %loop ]
        %sum = phi double [ 0.0, %entry ], [ %more, %loop ]
        call void @fill(ptr %buf)
        %f = sitofp i64 %i to double
        %part = fmul double %f, %x
        %more = fadd double %sum, %part
        %next = add i64 %i, 1
        %done = icmp eq i64 %next, %n
        br i1 %done, label %out, label %loop
      out:
        ret double %more
      }
    LLVM
    # Match signed negative offsets from x29, independent of register order.
    # -O3 on macOS stores and reloads integer registers one at a time.
    [2, 3].each -> (level)
      text = cinder_compile_ll_a64(ir, true, CinderOptConfig.new(level)).text
      expect(cinder_spec_has_insn?(text, 0xA92003A0, 0xFFE003E0)).to eq(level < 3)
      expect(cinder_spec_has_insn?(text, 0xA96003A0, 0xFFE003E0)).to eq(level < 3)
      expect(cinder_spec_has_insn?(text, 0x6D2003A0, 0xFFE003E0)).to eq(true)
      expect(cinder_spec_has_insn?(text, 0x6D6003A0, 0xFFE003E0)).to eq(true)

  it "selects independent and paired saves for the M3 register bank" ->
    ir = read_file(__DIR__ + "/fixtures/scalar.ll")
    cfg = CinderOptConfig.new(3)
    cfg.mcpu = "apple-m3"
    cfg.mtune = "generic"
    opt = cinder_compile_ll_a64(ir, true, cfg).text
    expect(cinder_spec_has_insn?(opt, 0x6D2003A0, 0xFFE003E0)).to eq(true)
    expect(cinder_spec_has_insn?(opt, 0x6D6003A0, 0xFFE003E0)).to eq(true)
    # LDR/STR via SP with an offset of at least 1024 bytes.
    expect(cinder_spec_has_insn?(opt, 0xF90203E0, 0xFFFE03E0)).to eq(true)
    expect(cinder_spec_has_insn?(opt, 0xF94203E0, 0xFFFE03E0)).to eq(true)
    cfg.mtune = "apple-m3"
    # large_frame has a large stack buffer but only two integer
    # arguments live across the call. Keep their saves independent.
    small = cinder_compile_ll_a64(ir, true, cfg).text
    expect(cinder_spec_has_insn?(small, 0xF90203E0, 0xFFFE03E0)).to eq(true)
    expect(cinder_spec_has_insn?(small, 0xF94203E0, 0xFFFE03E0)).to eq(true)
    # A single use would leave the eight arguments on the stack.
    # Reuse each after both calls to exercise the register bank.
    bank = <<~LLVM
      declare void @touch_frame(ptr)
      declare i64 @combine(i64, i64, i64, i64, i64, i64, i64, i64)
      define i64 @bank(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h) {
      entry:
        %buf = alloca [1024 x i8], align 16
        call void @touch_frame(ptr %buf)
        %res = call i64 @combine(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h)
        %alt = call i64 @combine(i64 %h, i64 %g, i64 %f, i64 %e, i64 %d, i64 %c, i64 %b, i64 %a)
        %pair = xor i64 %alt, %res
        %byte = load i8, ptr %buf
        %u = zext i8 %byte to i64
        %sum = add i64 %pair, %u
        ret i64 %sum
      }
    LLVM
    paired = cinder_compile_ll_a64(bank, true, cfg).text
    expect(cinder_spec_has_insn?(paired, 0xA92003A0, 0xFFE003E0)).to eq(true)
    expect(cinder_spec_has_insn?(paired, 0xA96003A0, 0xFFE003E0)).to eq(true)

  it "separates backward numbering from cycles and collapses dependent PHIs" ->
    ir = <<~LLVM
      define i64 @dag(i1 %c, i64 %a) {
      entry:
        br i1 %c, label %first, label %late
      first:
        br label %join
      join:
        %x = phi i64 [ %a, %first ], [ %y, %late ]
        ret i64 %x
      late:
        %y = phi i64 [ %a, %entry ]
        br label %join
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    preds = ll_live_predecessors(fn_ir.blocks, ll_reachable_blocks(fn_ir.blocks)[0])
    expect(ll_dom_tree_intervals(fn_ir, preds, true)).to eq(nil)
    expect(ll_dom_tree_intervals(fn_ir, preds) != nil).to eq(true)
    ll_remove_trivial_phis(fn_ir)
    join = fn_ir.blocks[fn_ir.blk_map["join"]]
    expect(join.phis.size()).to eq(0)
    expect(join.insts[0].v0).to eq(1)

  it "encodes every distinct logical immediate and rejects fragmented masks" ->
    expect(cinder_check_masks(32)).to eq(1302)
    expect(cinder_check_masks(64)).to eq(5334)
    [32, 64].each ->(bits)
      expect(a64_encode_bitmask_imm(0, bits)).to eq(-1)
      expect(a64_encode_bitmask_imm(-1, bits)).to eq(-1)
      expect(a64_encode_bitmask_imm(0x12345678, bits)).to eq(-1)
      expect(a64_encode_bitmask_imm(5, bits)).to eq(-1)

  it "uses scaled stores, fused arithmetic, shifted operands and native rotates" ->
    ir = read_file(__DIR__ + "/fixtures/scalar.ll")
    cfg = CinderOptConfig.new(3)
    cfg.parse_flag("-mtune=generic")
    text = cinder_compile_ll_a64(ir, true, cfg).text
    expect(cinder_spec_has_insn?(text, 0xB2009FE0, 0xFFFFFFE0)).to eq(true)  # MOV repeated mask
    expect(cinder_spec_has_insn?(text, 0xB140081F, 0xFFFFFC1F)).to eq(true)  # CMN #8192
    expect(cinder_spec_has_insn?(text, 0x12009C00, 0xFFFFFC00)).to eq(true)  # AND W, #0xff00ff
    expect(cinder_spec_has_insn?(text, 0xCA404C00, 0xFFE0FC00)).to eq(true)  # EOR with LSR #19
    expect(cinder_spec_has_insn?(text, 0x1B000000, 0xFFE08000)).to eq(true)  # MADD W
    expect(cinder_spec_has_insn?(text, 0x1B008000, 0xFFE08000)).to eq(true)  # MSUB W
    expect(cinder_spec_has_insn?(text, 0x1AC00C00, 0xFFE0FC00)).to eq(false) # no SDIV W
    expect(cinder_spec_has_insn?(text, 0x13805400, 0xFFE0FC00)).to eq(true)  # EXTR W, #21
    expect(cinder_spec_has_insn?(text, 0x9AC02C00, 0xFFE0FC00)).to eq(true)  # RORV X
    expect(cinder_spec_has_insn?(text, 0xB8207800, 0xFFE0FC00)).to eq(true)  # STR W scaled
    expect(cinder_spec_has_insn?(text, 0x93C0C400, 0xFFE0FC00)).to eq(true)  # EXTR X, #49
    cfg.parse_flag("-mtune=apple-m3")
    tuned = cinder_compile_ll_a64(ir, true, cfg).text
    expect(cinder_spec_has_insn?(tuned, 0xCA404C00, 0xFFE0FC00)).to eq(false)
    expect(cinder_spec_has_insn?(tuned, 0xCB004400, 0xFFE0FC00)).to eq(true) # SUB with LSL #17

  it "lets independent shifts run in parallel when the other operand was just produced" ->
    ir = <<~LLVM
      define i64 @mix(i64 %a, i64 %b) {
      entry:
        %input = add i64 %a, %b
        %left = shl i64 %input, 13
        %right = ashr i64 %input, 7
        %r = xor i64 %left, %right
        ret i64 %r
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    cfg.parse_flag("-mtune=apple-m3")
    text = cinder_compile_ll_a64(ir, true, cfg).text
    expect(cinder_spec_has_insn?(text, 0x9347FC00, 0xFFFFFC00)).to eq(true)  # ASR #7
    expect(cinder_spec_has_insn?(text, 0xCA801C00, 0xFFE0FC00)).to eq(false) # no dependent EOR ASR

  it "keeps wide arithmetic in pairs only when every instruction can use registers" ->
    ir = <<~LLVM
      define void @wide(ptr %a, ptr %b) {
      entry:
        %v = load i128, ptr %a, align 16
        %x = ashr i128 %v, 65
        store i128 %x, ptr %b, align 16
        ret void
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    cfg.debug = false
    cfg.frame_pointers = false
    leaf = cinder_compile_ll_a64(ir, true, cfg).text
    expect(cinder_spec_has_insn?(leaf, 0xA9400000, 0xFFC00000)).to eq(true)
    expect(cinder_spec_has_insn?(leaf, 0xA9000000, 0xFFC00000)).to eq(true)
    guarded = cinder_compile_ll_a64(ir.gsub("load i128", "load volatile i128"), true, cfg).text
    expect(guarded.len > leaf.len).to eq(true)

describe "Cinder target CPU: chip, features, OS version & tuning" ->
  it "names this machine's chip and reads its features from the hardware" ->
    host = cinder_host_cpu()
    expect(host.arch).to eq(cinder_host_arch())
    if host.arch == "arm64"
      expect(host.has?("neon")).to eq(true)
      on macos
        expect(host.chip().starts_with?("apple-m")).to eq(true)
        expect(host.generation >= 1).to eq(true)
    expect(cinder_apple_generation("Apple M6")).to eq(6)
    expect(cinder_apple_generation("Apple M12 Max")).to eq(12)
    expect(cinder_apple_variant("Apple M6 Pro")).to eq("pro")
    expect(cinder_apple_generation("Intel(R) Core(TM) i9")).to eq(0)

  it "emits x86 pause for the runtime spin loop and handles binary16 without F16C" ->
    ir = <<~LLVM
      define double @rounded(double %d) {
      entry:
        %h = fptrunc double %d to half
        %v = fpext half %h to double
        ret double %v
      }
      define void @spin_hint() {
      entry:
        call void asm sideeffect "pause", "~{memory}"()
        ret void
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    expect(cfg.bind_target("x86_64", false)).to eq(true)
    obj = cinder_compile_ll_x64(ir, cfg)
    expect(obj.text_rel_sym.size()).to eq(0)
    hint = CinderX64.new()
    hint.pause()
    expect(hint.buf.len).to eq(2)
    expect(hint.buf.read_u8(0)).to eq(0xF3)
    expect(hint.buf.read_u8(1)).to eq(0x90)

  it "honors required FMA rounding and uses x86 FMA3 only with both AVX and FMA" ->
    ir = <<~LLVM
      declare double @llvm.fma.f64(double, double, double)
      define double @fma_f64(double %x, double %y, double %z) {
      entry:
        %r = call double @llvm.fma.f64(double %x, double %y, double %z)
        ret double %r
      }
      declare double @llvm.fmuladd.f64(double, double, double)
      define double @fmuladd_f64(double %x, double %y, double %z) {
      entry:
        %r = call double @llvm.fmuladd.f64(double %x, double %y, double %z)
        ret double %r
      }
      declare float @llvm.fma.f32(float, float, float)
      define float @fma_f32(float %x, float %y, float %z) {
      entry:
        %r = call float @llvm.fma.f32(float %x, float %y, float %z)
        ret float %r
      }
      declare float @llvm.fmuladd.f32(float, float, float)
      define float @fmuladd_f32(float %x, float %y, float %z) {
      entry:
        %r = call float @llvm.fmuladd.f32(float %x, float %y, float %z)
        ret float %r
      }
    LLVM
    ["", "+avx", "+fma", "+avx,+fma"].each ->(features)
      cfg = CinderOptConfig.new(3)
      cfg.mattr = features
      expect(cfg.bind_target("x86_64", false)).to eq(true)
      obj = cinder_compile_ll_x64(ir, cfg)
      fused = features == "+avx,+fma"
      expect(cinder_spec_has_insn?(obj.text, 0x99E9E2C4)).to eq(fused)
      expect(cinder_spec_has_insn?(obj.text, 0x9969E2C4)).to eq(fused)
      expect(cinder_spec_has_insn?(obj.text, 0xC1590FF2)).to eq(!fused)
      expect(cinder_spec_has_insn?(obj.text, 0xC1590FF3)).to eq(!fused)
      expect(obj.text_rel_sym.include?("fma")).to eq(!fused)
      expect(obj.text_rel_sym.include?("fmaf")).to eq(!fused)
    a = CinderX64.new()
    a.vfmadd132_scalar(12, 9, 14, false)
    expect(a.buf.read_u32_le(0)).to eq(0x998942C4)
    expect(a.buf.data[4] ## i64).to eq(0xE1)

  it "resolves -mcpu / -mattr to LLVM's feature sets, generic for other targets" ->
    m4 = cinder_resolve_cpu("arm64", false, "apple-m4", "")
    m5 = cinder_resolve_cpu("arm64", false, "apple-m5", "")
    m6 = cinder_resolve_cpu("arm64", false, "apple-m6", "")
    expect(cinder_resolve_cpu("arm64", false, "apple-m3", "").has?("cssc")).to eq(false)
    expect(cinder_resolve_cpu("arm64", false, "apple-m3+cssc", "").has?("cssc")).to eq(true)
    expect(cinder_resolve_cpu("arm64", false, "apple-m5+nocssc", "").has?("cssc")).to eq(false)
    expect(cinder_resolve_cpu("arm64", false, "apple-m5+nocssc", "+cssc").has?("cssc")).to eq(true)
    expect(m4.has?("sme2")).to eq(true)
    expect(m4.has?("cssc")).to eq(false)
    expect(m5.has?("cssc")).to eq(true)
    expect(m5.has?("faminmax")).to eq(false)
    expect(m6.has?("faminmax") && m6.has?("lut") && m6.has?("fp8") && m6.has?("cssc")).to eq(true)
    expect(cinder_resolve_cpu("arm64", false, "apple-a20", "").identity()).to eq(m6.identity())
    expect(cinder_resolve_cpu("arm64", false, "apple-m6", "-cssc,+lse2").has?("cssc")).to eq(false)
    expect(cinder_resolve_cpu("arm64", false, "", "").identity()).to eq("arm64:generic:fp-armv8,neon")
    expect(cinder_resolve_cpu("arm64", false, "native", "")).to eq(nil)
    expect(cinder_resolve_cpu("arm64", false, "apple-m99", "")).to eq(nil)
    expect(cinder_resolve_cpu("arm64", false, "apple-m6", "cssc")).to eq(nil)
    cfg = CinderOptConfig.new(2)
    expect(cfg.parse_flag("-mcpu=apple-m5")).to eq(true)
    expect(cfg.cpu().chip()).to eq("apple-m5")
    expect(cfg.to_cli_args().include?("-mcpu=apple-m5")).to eq(true)
    expect(cfg.for_arch("x86_64").cpu().arch).to eq("x86_64")

  it "emits CSSC CTZ and FAMAX/FAMIN only for CPUs that have them, with identical results" ->
    ir_txt = <<~WIRE
      function bits_abs(x:i64, a:f64, b:f64) -> f64
        __entry:
          %t = ctz_i64 %x
          %tf = sitofp_i64_f64 %t
          %aa = fabs_f64 %a
          %ab = fabs_f64 %b
          %mx = fmax_f64 %aa %ab
          %mn = fmin_f64 %aa %ab
          %s = fmul_f64 %mx %tf
          %r = fadd_f64 %s %mn
          ret_f64 %r
    WIRE
    wf = wire_parse_text(ir_txt).functions[0]
    wf.abi = :wvalue_ret_f64
    old_cfg = CinderOptConfig.new(2)
    old_cfg.parse_flag("-mcpu=apple-m4")
    new_cfg = CinderOptConfig.new(2)
    new_cfg.parse_flag("-mcpu=apple-m6")
    old_enc = wire_encode_func_for_arch_opt(wf, "arm64", old_cfg)
    new_enc = wire_encode_func_for_arch_opt(wf, "arm64", new_cfg)
    on arm64
      expect(old_enc[0] && new_enc[0]).to eq(true)
      ctz_mask = 0xFFFFFC00
      famax_mask = 0xFFE0FC00
      expect(cinder_spec_has_insn?(new_enc[1], 0xDAC01800, ctz_mask)).to eq(true)
      expect(cinder_spec_has_insn?(new_enc[1], 0x4EE0DC00, famax_mask)).to eq(true)
      expect(cinder_spec_has_insn?(new_enc[1], 0x6EE0DC00, famax_mask)).to eq(true)
      expect(cinder_spec_has_insn?(old_enc[1], 0xDAC01800, ctz_mask)).to eq(false)
      expect(cinder_spec_has_insn?(old_enc[1], 0x4EE0DC00, famax_mask)).to eq(false)
      expect(cinder_spec_has_insn?(old_enc[1], 0xDAC00000, ctz_mask)).to eq(true)
    # x86_64 never gets either, whatever the host is.
    x64_enc = wire_encode_func_for_arch_opt(wf, "x86_64", new_cfg)
    expect(x64_enc[0]).to eq(true)

    # Run on this machine with its own features, and with them turned off.
    native_fn = wire_compile_func_opt(wf, CinderOptConfig.new(2))
    plain_cfg = CinderOptConfig.new(2)
    plain_cfg.parse_flag("-mattr=-cssc,-faminmax")
    plain_fn = wire_compile_func_opt(wf, plain_cfg)
    expect(native_fn[0] != 0 && plain_fn[0] != 0).to eq(true)
    cases = [[8, ~-3.5, ~2.0], [1, ~1.25, ~-7.0], [0, ~-0.0, ~0.0], [1 << 40, ~-2.0, ~-2.0], [96, ~5.0, ~-1.0 / ~0.0]]
    ci = 0
    while ci < cases.size()
      c = cases[ci]
      tz = c[0] == 0 ? 64 : 0
      if c[0] != 0
        v = c[0]
        while (v & 1) == 0
          tz += 1
          v = v >> 1
      aa = c[1] < ~0.0 ? ~0.0 - c[1] : c[1]
      ab = c[2] < ~0.0 ? ~0.0 - c[2] : c[2]
      want = (aa > ab ? aa : ab) * tz.to_f() + (aa < ab ? aa : ab)
      got_n = wvalue_from_bits(cinder_raw_call3(native_fn[0], wvalue_bits(c[0]) ## i64, wvalue_bits(c[1]) ## i64, wvalue_bits(c[2]) ## i64))
      got_p = wvalue_from_bits(cinder_raw_call3(plain_fn[0], wvalue_bits(c[0]) ## i64, wvalue_bits(c[1]) ## i64, wvalue_bits(c[2]) ## i64))
      expect(got_n).to eq(want)
      expect(got_p).to eq(want)
      ci += 1
    nan = ~0.0 / ~0.0
    got_nan = wvalue_from_bits(cinder_raw_call3(native_fn[0], wvalue_bits(4) ## i64, wvalue_bits(nan) ## i64, wvalue_bits(~1.0) ## i64))
    expect(got_nan.nan?).to eq(true)

  it "lowers .ll cttz / ctpop to CSSC CTZ / CNT only when the CPU has CSSC" ->
    bit_ll = <<~LLVM
      declare i64 @llvm.cttz.i64(i64, i1)
      declare i64 @llvm.ctpop.i64(i64)
      define i64 @tz_pop(i64 %x) {
      entry:
        %t = call i64 @llvm.cttz.i64(i64 %x, i1 false)
        %p = call i64 @llvm.ctpop.i64(i64 %x)
        %r = add i64 %t, %p
        ret i64 %r
      }
    LLVM
    m4 = CinderOptConfig.new(2)
    m4.parse_flag("-mcpu=apple-m4")
    m5 = CinderOptConfig.new(2)
    m5.parse_flag("-mcpu=apple-m5")
    old_b = cinder_compile_ll_a64(bit_ll, true, m4).build_bytes()
    new_b = cinder_compile_ll_a64(bit_ll, true, m5).build_bytes()
    expect(cinder_spec_has_insn?(new_b, 0xDAC01800, 0xFFFFFC00)).to eq(true)
    expect(cinder_spec_has_insn?(new_b, 0xDAC01C00, 0xFFFFFC00)).to eq(true)
    expect(cinder_spec_has_insn?(old_b, 0xDAC01800, 0xFFFFFC00)).to eq(false)
    expect(cinder_spec_has_insn?(old_b, 0xDAC01C00, 0xFFFFFC00)).to eq(false)
    expect(cinder_spec_has_insn?(old_b, 0x0E205800, 0xFFFFFC00)).to eq(true)

  it "targets this host's OS release by default and records the target's in LC_BUILD_VERSION" ->
    expect(cinder_normalize_os_version("27.2")).to eq("27.2.0")
    expect(cinder_normalize_os_version("15.4.1-beta")).to eq("15.4.1")
    expect(cinder_macho_version_u32("15.4.1")).to eq(0x000F0401)
    on macos
      expect(cinder_default_target()).to eq("arm64-apple-macosx" + cinder_host_macos_version())
    expect(cinder_parse_target("arm64-apple-macosx15.4")[3]).to eq("15.4.0")
    expect(cinder_parse_target("aarch64-unknown-linux-gnu")[3]).to eq("")
    mini_ll = <<~LLVM
      define i64 @one() {
      entry:
        ret i64 1
      }
    LLVM
    o_path = cinder_spec_tmp_dir() + "/minos.o"
    expect(cinder_compile_ll_str_to_obj(mini_ll, o_path, "arm64-apple-macosx15.4", CinderOptConfig.new(2))[0]).to eq(true)
    # LC_BUILD_VERSION: cmd 0x32, size 24, platform 1 (macOS), minos 15.4.0
    raw = capture("xxd -p '" + o_path + "' | tr -d '\\n'").strip()
    expect(raw.index("3200000018000000010000000004" + "0f00") != nil).to eq(true)

  it "scores independent load leads and instruction forms only on the measured target" ->
    profile = CinderTuning.new("spec")
    before = profile.identity()
    expect(profile.reduction_schedule(true, false)).to eq([4, true])
    profile.load_text("macho-sum-ldp-2=41\n")
    expect(profile.reduction_schedule(true, false)).to eq([4, true])
    profile.load_text("macho-sum-ldp-1=53\nmacho-sum-ldp-4=50\nmacho-sum-ldr-1=55\nmacho-sum-ldr-2=50\nmacho-sum-ldr-4=58\n")
    expect(profile.reduction_schedule(true, false)).to eq([2, true])
    expect(profile.reduction_schedule(false, false)).to eq([4, true])
    expect(profile.reduction_schedule(true, true)).to eq([4, true])
    expect(profile.identity() != before).to eq(true)
    profile.load_text("macho-sum-ldr-1=30\n")
    expect(profile.reduction_schedule(true, false)).to eq([1, false])
    profile.load_text("macho-sum-ldr-1=-1\n")
    expect(profile.reduction_schedule(true, false)).to eq([4, true])

  it "compares paired scalar schedules per platform and rejects incomplete costs" ->
    m3 = CinderTuning.new("apple-m3-max")
    expect(m3.prefer?(true, "address-index", "address-pair")).to eq(true)
    expect(m3.prefer?(false, "address-index", "address-pair")).to eq(false)
    expect(m3.prefer?(true, "data-select", "data-branch")).to eq(true)
    expect(m3.prefer?(true, "stable-select", "stable-branch")).to eq(false)
    expect(m3.prefer?(true, "carry-interleave", "carry-ahead")).to eq(false)
    expect(m3.prefer?(true, "mul1-madd", "mul1-split")).to eq(true)
    t = CinderTuning.new("generic")
    t.load_text("elf-carry-interleave=15\n")
    expect(t.prefer?(false, "carry-interleave", "carry-ahead")).to eq(false)
    t.load_text("elf-carry-ahead=42\nmacho-mul4-madd=100\nmacho-mul4-split=85\n")
    expect(t.prefer?(false, "carry-interleave", "carry-ahead")).to eq(true)
    expect(t.prefer?(true, "mul4-madd", "mul4-split", true)).to eq(false)
    t.load_text("elf-carry-ahead=-1\n")
    expect(t.prefer?(false, "carry-interleave", "carry-ahead")).to eq(false)

  it "loads a chip's tuning profile and applies it to the inline threshold" ->
    t = CinderTuning.new("spec-chip").load_text("# measured\ninline-threshold-o2=200\nbogus=1\n")
    expect(t.get("inline-threshold-o2")).to eq(200)
    expect(t.get("inline-threshold-o3")).to eq(120)
    expect(t.to_text().index("inline-threshold-o2=200") != nil).to eq(true)
    dir = cinder_spec_tmp_dir()
    write_file(dir + "/spec.tune", "inline-threshold-o2=211\n")
    ccall("w_setenv", "CINDER_TUNE_FILE", dir + "/spec.tune")
    cfg = CinderOptConfig.new(2)
    cfg.parse_flag("-mtune=spec-tuned-chip")
    expect(cfg.inline_threshold()).to eq(211)
    ccall("w_setenv", "CINDER_TUNE_FILE", "")
    expect(CinderOptConfig.new(1).inline_threshold()).to eq(cinder_tuning_for(cinder_host_cpu().chip()).get("inline-threshold-o1"))
    system("rm -rf '" + dir + "'")

describe "Cinder FP8 typed arrays (FEAT_FP8 lowering)" ->
  it "lowers FP8 element conversions to F1CVTL / FCVTXN+FCVTN on FP8 CPUs, bit-identical to the runtime's software path" ->
    dir = cinder_spec_tmp_dir()
    src = __DIR__ + "/fixtures/fp8_sweep.w"
    hw_cfg = CinderOptConfig.new(2)
    hw_cfg.parse_flag("-mcpu=apple-m6")
    sw_cfg = CinderOptConfig.new(2)
    sw_cfg.parse_flag("-mcpu=apple-m6")
    sw_cfg.parse_flag("-mattr=-fp8")
    on arm64
      on macos
        hw_bin = dir + "/fp8_hw"
        sw_bin = dir + "/fp8_sw"
        expect(cinder_compile_input(src, hw_bin, false, "", false, hw_cfg)).to eq(true)
        expect(cinder_compile_input(src, sw_bin, false, "", false, sw_cfg)).to eq(true)
        hw_b = cinder_read_raw_file_buf(hw_bin)
        sw_b = cinder_read_raw_file_buf(sw_bin)
        # F1CVTL .8H and FCVTN .8B <- .4S appear only in the FEAT_FP8 build.
        hw_end = cinder_spec_macho_code_end(hw_b)
        expect(cinder_spec_has_insn?(hw_b, 0x2E217800, 0xFFFFFC00, hw_end)).to eq(true)
        expect(cinder_spec_has_insn?(hw_b, 0x0E00F400, 0xFFE0FC00, hw_end)).to eq(true)
        expect(cinder_spec_has_insn?(sw_b, 0x2E217800, 0xFFFFFC00, cinder_spec_macho_code_end(sw_b))).to eq(false)
        if cinder_host_cpu().has?("fp8")
          hw_out = capture("'" + hw_bin + "'").strip()
          sw_out = capture("'" + sw_bin + "'").strip()
          expect(hw_out.size() > 0).to eq(true)
          expect(hw_out).to eq(sw_out)
    system("rm -rf '" + dir + "'")

describe "Cinder module-local JIT calls" ->
  it "resolves forward calls against the current module and keeps earlier callers intact" ->
    src = <<~WIRE
      function local_caller(x:i64) -> i64
        __entry:
          %v = call_direct_i64 @local_later %x
          ret_i64 %v

      function local_later(y:i64) -> i64 noinline
        __entry:
          %delta = const_i64 DELTA
          %r = add_i64 %y %delta
          ret_i64 %r
    WIRE
    callers = []
    [10, 20].each ->(n)
      m = wire_parse_text(src.gsub("DELTA", n.to_s()))
      m.functions.each ->(f) f.abi = :wvalue_ret_i64
      result = wire_compile_module_opt(m, CinderOptConfig.new(2))
      fp = result["local_caller"][0]
      expect(fp != 0).to eq(true)
      expect(cinder_raw_call1(fp, 5)).to eq(5 + n)
      callers.push(fp)
    expect(cinder_raw_call1(callers[0], 5)).to eq(15)

    # A private replacement resolves its own calls and leaves both
    # previously published entries untouched.
    private_mod = wire_parse_text(src.gsub("DELTA", "40"))
    private_mod.functions.each ->(f) f.abi = :wvalue_ret_i64
    private_code = wire_link_module(private_mod, CinderOptConfig.new(0), false)
    expect(cinder_raw_call1(private_code["local_caller"][0], 5)).to eq(45)
    expect(wire_lookup_jit_sym("local_caller")).to eq(callers[1])
    expect(cinder_raw_call1(wire_lookup_jit_sym("local_later"), 5)).to eq(25)

    # An unresolved external in a replacement leaves the previous module live.
    broken = wire_parse_text(src.gsub("DELTA", "30").gsub("@local_later", "@missing_cinder_spec_func"))
    broken.functions.each ->(f) f.abi = :wvalue_ret_i64
    failed = wire_compile_module_opt(broken, CinderOptConfig.new(0))
    expect(failed["local_caller"][0]).to eq(0)
    expect(failed["local_later"][0]).to eq(0)
    expect(wire_lookup_jit_sym("local_caller")).to eq(callers[1])

  it "links mutually recursive functions in either direction" ->
    m = wire_parse_text(<<~WIRE
      function local_even(n:i64) -> i64 noinline
        __entry:
          %zero = const_i64 0
          %one = const_i64 1
          %done = icmp_i64 eq %n %zero
          cond_br %done %base %step
        base:
          ret_i64 %one
        step:
          %next = sub_i64 %n %one
          %result = call_direct_i64 @local_odd %next
          ret_i64 %result

      function local_odd(n:i64) -> i64 noinline
        __entry:
          %zero = const_i64 0
          %one = const_i64 1
          %done = icmp_i64 eq %n %zero
          cond_br %done %base %step
        base:
          ret_i64 %zero
        step:
          %next = sub_i64 %n %one
          %result = call_direct_i64 @local_even %next
          ret_i64 %result
    WIRE
    )
    m.functions.each ->(f) f.abi = :wvalue_ret_i64
    result = wire_compile_module_opt(m, CinderOptConfig.new(2))
    even = result["local_even"][0]
    odd = result["local_odd"][0]
    expect(even != 0 && odd != 0).to eq(true)
    expect(cinder_raw_call1(even, 10)).to eq(1)
    expect(cinder_raw_call1(odd, 10)).to eq(0)
    expect(cinder_raw_call1(even, 7)).to eq(0)

describe "Cinder ordered memory access" ->
  it "preserves repeated acquire reads and ordered GEP accesses at all integer widths" ->
    ir = <<~LLVM
      define WIDTH @access(ptr %base, ptr %sink, WIDTH %v) {
      entry:
        %out = getelementptr WIDTH, ptr %sink, i64 1
        store atomic WIDTH %v, ptr %out release, align ALIGN
        %p = getelementptr WIDTH, ptr %base, i64 1
        %a = load atomic WIDTH, ptr %p acquire, align ALIGN
        %b = load atomic WIDTH, ptr %base acquire, align ALIGN
        %c = load atomic WIDTH, ptr %base acquire, align ALIGN
        %d = load atomic volatile WIDTH, ptr %base acquire, align ALIGN
        %delta = sub WIDTH %b, %a
        %diff = sub WIDTH %d, %c
        %sum = add WIDTH %delta, %diff
        ret WIDTH %sum
      }
    LLVM
    ["i8", "i16", "i32", "i64"].each_with_index ->(ty, size)
      src = ir.gsub("WIDTH", ty).gsub("ALIGN", (1 << size).to_s())
      obj = cinder_compile_ll_a64(src, true, CinderOptConfig.new(2))
      buf = obj.text
      reads = 0
      writes = 0
      off = 0
      while off + 4 <= buf.len
        opcode = buf.read_u32_le(off) & 0xFFFFFC00
        reads += 1 if opcode == (0x08DFFC00 | (size << 30))
        writes += 1 if opcode == (0x089FFC00 | (size << 30))
        off += 4
      expect(reads).to eq(4)
      expect(writes).to eq(1)

describe "Cinder ARM64 array loops" ->
  it "vectorizes ordinary reductions and respects stride, ordered loads and SIMD settings" ->
    ir = <<~LLVM
      define i64 @sum(ptr %base, i64 %limit) {
      entry:
        br label %test
      test:
        %i = phi i64 [ 0, %entry ], [ %next, %body ]
        %total = phi i64 [ 9, %entry ], [ %sum, %body ]
        %more = icmp ult i64 %i, %limit
        br i1 %more, label %body, label %done
      body:
        %p = getelementptr i64, ptr %base, i64 %i
        %val = load i64, ptr %p, align 8
        %sum = add i64 %total, %val
        %next = add i64 %i, 1
        br label %test
      done:
        ret i64 %total
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    # ADD Vd.2D, Vn.2D, Vm.2D
    opcode = 0x4EE08400
    mask = 0xFFE0FC00
    obj = cinder_compile_ll_a64(ir, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, opcode, mask)).to eq(true)
    # The measured M3 schedule consumes each pair before issuing the
    # next. Other profiles retain the four independent load pairs.
    [["apple-m3", "", true, 1], ["apple-m3", "", false, 4],
     ["apple-m5", "", true, 4], ["apple-m5", "apple-m3", true, 1]].each ->(profile)
      target = CinderOptConfig.new(3)
      target.mcpu = profile[0]
      target.mtune = profile[1]
      expect(target.bind_target("arm64", false)).to eq(true)
      code = cinder_compile_ll_a64(ir, profile[2], target).text
      i = 0
      pairs = 0
      while i < code.len
        word = code.read_u32_le(i)
        break if (word & mask) == opcode
        pairs += 1 if (word & 0xFFC00000) == 0xAD400000 || (word & 0xFFC00000) == 0xACC00000
        i += 4
      expect(i < code.len).to eq(true)
      expect(pairs).to eq(profile[3])
    # Exercise each chosen plan in the encoder as well as the scorer.
    # A group contains two single loads or one pair. Only the final
    # load may advance the base, regardless of its distance to use.
    CINDER_LOAD_ORDERS.each ->(order)
      target = CinderOptConfig.new(3)
      target.mcpu = "apple-m3"
      target.mtune = "spec-" + order
      expect(target.bind_target("arm64", false)).to eq(true)
      CINDER_LOAD_ORDERS.each ->(candidate)
        cost = candidate == order ? 10 : 50
        target.tuning().load_text("macho-sum-" + candidate + "=" + cost.to_s())
      code = cinder_compile_ll_a64(ir, true, target).text
      ahead = 0
      consumed = false
      writes = 0
      i = 0
      while i < code.len
        word = code.read_u32_le(i)
        consumed = true if (word & mask) == opcode
        op = word & 0xFFC00000
        if op == 0xAD400000 || op == 0xACC00000 || op == 0x3DC00000 || op == 0x3CC00000
          ahead += 1 if !consumed
          writes += 1 if op == 0xACC00000 || (word & 0xFFE00C00) == 0x3CC00400
        i += 4
      expect(ahead).to eq(order.split("-")[1].to_i() * (order.starts_with?("ldp") ? 1 : 2))
      expect(writes).to eq(1)
    guarded = ir.gsub("load i64, ptr %p,", "load atomic i64, ptr %p acquire,")
    volatile_ir = ir.gsub("load i64", "load volatile i64")
    stepped = ir.gsub("add i64 %i, 1", "add i64 %i, 2")
    dependent = ir.gsub("ptr %base, i64 %i", "ptr %base, i64 %total")
    [guarded, volatile_ir, stepped, dependent].each ->(src)
      scalar = cinder_compile_ll_a64(src, true, cfg)
      expect(cinder_spec_has_insn?(scalar.text, opcode, mask)).to eq(false)
    # The extra mask in the range-sum helper must reach the vector
    # loop. A varying mask cannot be broadcast across the lanes.
    mapped = ir.gsub("i64 %limit)", "i64 %limit, i64 %bias, i64 %stride)")
    terms = <<~LLVM
      %neg = sub i64 0, %stride
      %x = xor i64 %val, %bias
      %m = and i64 %x, %neg
      %sum = add i64 %total, %m
    LLVM
    mapped = mapped.gsub("%sum = add i64 %total, %val", terms)
    varying = mapped.gsub("sub i64 0, %stride", "sub i64 0, %i")
    masked_load = mapped.gsub("load i64", "load volatile i64")
    [mapped, varying, masked_load].each ->(src)
      text = cinder_compile_ll_a64(src, true, cfg).text
      expect(cinder_spec_has_insn?(text, 0x6E201C00, mask)).to eq(src == mapped)
      expect(cinder_spec_has_insn?(text, 0x4E201C00, mask)).to eq(src == mapped)
      expect(cinder_spec_has_insn?(text, opcode, mask)).to eq(src == mapped)
    cfg.disable_pass("simd")
    scalar = cinder_compile_ll_a64(ir, true, cfg)
    expect(cinder_spec_has_insn?(scalar.text, opcode, mask)).to eq(false)

  it "folds repeated XOR scans only when the input range is invariant" ->
    ir = <<~LLVM
      define i64 @repeat_xor(ptr %p, i64 %n, i64 %seed, i64 %offset) {
      entry:
        br label %outer
      outer:
        %r = phi i64 [ 0, %entry ], [ %next, %latch ]
        %sum = phi i64 [ %seed, %entry ], [ %state, %latch ]
        %more = icmp slt i64 %r, %n
        br i1 %more, label %inner, label %exit
      inner:
        %state = phi i64 [ %sum, %outer ], [ %updated, %body ]
        %i = phi i64 [ 0, %outer ], [ %inc, %body ]
        %go = icmp ult i64 %i, 19
        br i1 %go, label %body, label %latch
      body:
        %index = add i64 %i, %offset
        %addr = getelementptr i64, ptr %p, i64 %index
        %v = load i64, ptr %addr, align 1
        %shifted = add i64 %v, %r
        %updated = xor i64 %state, %shifted
        %inc = add i64 %i, 1
        br label %inner
      latch:
        %next = add i64 %r, 1
        br label %outer
      exit:
        %result = xor i64 %sum, %r
        ret i64 %result
      }
    LLVM
    shifted = ir.gsub("%i, %offset", "%i, %r")
    volatile_ir = ir.gsub("load i64", "load volatile i64")
    modified = ir.gsub("%shifted = add", "store i64 %r, ptr %addr, align 1\n  %shifted = add")
    stepped = ir.gsub("%r, 1", "%r, 2")
    restarted = ir.gsub("%sum, %outer", "%seed, %outer")
    cfg = CinderOptConfig.new(3)
    expect(cfg.bind_target("arm64", false)).to eq(true)
    prefix_bit = 0xD3410400
    # The start and slots fields are read only after both entry tests.
    tagged = ir.gsub("i64 %offset)", "ptr %startp)").gsub("ptr %p, i64 %index", "ptr %slots, i64 %index")
    fields = <<~LLVM
      %slots = load ptr, ptr %p, align 8, !tbaa !31416
      %start = load i32, ptr %startp, align 4, !tbaa !31416
      %offset = sext i32 %start to i64
    LLVM
    tagged = tagged.gsub("%index = add", fields + "\n  %index = add") + LL_WARRAY_TBAA
    guarded = tagged.gsub("load ptr", "load volatile ptr")
    changed = tagged.gsub("%next = add", "store i32 1, ptr %startp\n  %next = add")
    [ir, shifted, volatile_ir, modified, stepped, restarted, tagged, guarded, changed].each ->(input)
      obj = cinder_compile_ll_a64(input, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, prefix_bit, 0xFFFFFC00)).to eq(input == ir || input == tagged)
    cfg.disable_pass("strength-reduce")
    obj = cinder_compile_ll_a64(ir, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, prefix_bit, 0xFFFFFC00)).to eq(false)

  it "advances masked i32 streams only across disjoint, ordinary element writes" ->
    ir = <<~LLVM
      define i64 @series(ptr %header, i64 %seed, i64 %offset) {
      entry:
        br label %head
      head:
        %i = phi i64 [ 0, %entry ], [ %next, %loop ]
        %state = phi i64 [ %seed, %entry ], [ %value, %loop ]
        br label %bounds
      bounds:
        %more = icmp ult i64 %i, 80
        br i1 %more, label %loop, label %exit
      loop:
        %p = mul i64 %state, -34567
        %wide = and i64 %p, 4294967295
        %mixed = add i64 %wide, 983
        %value = and i64 %mixed, 131071
        %base = load ptr, ptr %header, align 8, !tbaa !31416
        %index = add i64 %offset, %i
        %dst = getelementptr i32, ptr %base, i64 %index
        %word = trunc i64 %value to i32
        store i32 %word, ptr %dst, align 1, !tbaa !31417
        %next = add i64 %i, 1
        br label %head
      exit:
        %out = xor i64 %state, %i
        ret i64 %out
      }
    LLVM
    good = ir + LL_WARRAY_TBAA
    unknown = good.gsub(", !tbaa !31417", "")
    narrow = good.gsub("4294967295", "1023")
    hole = good.gsub("131071", "131069")
    odd = good.gsub("%i, 80", "%i, 79")
    ordered = good.gsub("load ptr", "load volatile ptr")
    step = good.gsub("%i, 1", "%i, 2")
    cfg = CinderOptConfig.new(3)
    expect(cfg.bind_target("arm64", false)).to eq(true)
    mul = 0x4EA09C00
    mask = 0xFFE0FC00
    [good, unknown, narrow, hole, odd, ordered, step].each ->(input)
      obj = cinder_compile_ll_a64(input, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, mul, mask)).to eq(input == good)
    cfg.disable_pass("peephole")
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(good, true, cfg).text, mul, mask)).to eq(true)
    cfg.enable_pass("peephole")
    cfg.disable_pass("simd")
    obj = cinder_compile_ll_a64(good, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, mul, mask)).to eq(false)

  it "interleaves independent inner recurrences with separate stopping conditions" ->
    ir = <<~LLVM
      define i64 @sum_steps(i64 %seed, i64 %limit, i64 %base) {
      entry:
        br label %head
      head:
        %i = phi i64 [ 1, %entry ], [ %next, %finish ]
        %sum = phi i64 [ %base, %entry ], [ %total, %finish ]
        %more = icmp sle i64 %i, 128
        br i1 %more, label %setup, label %exit
      setup:
        %initial = xor i64 %i, %seed
        %start = and i64 %initial, 63
        br label %inner
      inner:
        %x = phi i64 [ %start, %setup ], [ %dec, %step ]
        %y = phi i64 [ %seed, %setup ], [ %advance, %step ]
        %continue = icmp ugt i64 %x, %limit
        br i1 %continue, label %step, label %finish
      step:
        %dec = sub i64 %x, 1
        %mix = xor i64 %x, %y
        %advance = add i64 %mix, %i
        br label %inner
      finish:
        %total = add i64 %sum, %y
        %next = add i64 %i, 1
        br label %head
      exit:
        %result = xor i64 %sum, %i
        ret i64 %result
      }
    LLVM
    odd = ir.gsub("%i, 128", "%i, 127")
    dependent = ir.gsub("%i, %seed", "%i, %sum")
    side_effect = ir.gsub("%mix = xor", "store volatile i64 %x, ptr null\n  %mix = xor")
    [ir, odd, dependent, side_effect].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      expect(ll_interleave_steps?(fn_ir, fn_ir.blocks[1])).to eq(input == ir)

  it "uses a shift only on the edge proving exact signed division" ->
    ir = <<~LLVM
      define i64 @exact_step(i64 %x) {
      entry:
        %rem = srem i64 %x, 8
        %ok = icmp eq i64 %rem, 0
        br i1 %ok, label %exact, label %other
      exact:
        %q = sdiv i64 %x, 8
        br label %join
      other:
        %m = mul i64 %x, 5
        %alt = add i64 %m, 1
        br label %join
      join:
        %answer = phi i64 [ %alt, %other ], [ %q, %exact ]
        ret i64 %answer
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    expect(cfg.bind_target("arm64", false)).to eq(true)
    inverted = ir.gsub("icmp eq", "icmp ne").gsub("%exact, label %other", "%other, label %exact")
    wrong_edge = ir.gsub("icmp eq", "icmp ne")
    more_users = ir.gsub("ret i64 %answer", "%keep = add i64 %answer, %rem\n  ret i64 %keep")
    other_divisor = ir.gsub("sdiv i64 %x, 8", "sdiv i64 %x, 16")
    bypass = ir.gsub("entry:\n", "entry:\n  %b = icmp eq i64 %x, 7\n  br i1 %b, label %exact, label %test\ntest:\n")
    [ir, inverted, wrong_edge, more_users, other_divisor, bypass].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_strength_reduce(fn_ir, cfg)
      ok = input == ir || input == inverted
      expect(fn_ir.blocks[fn_ir.blk_map["exact"]].insts[0].op).to eq(ok ? :ashr : :sdiv)
      ll_pass_if_conversion(fn_ir)
      if ok
        expect(fn_ir.blocks[0].insts[5].op).to eq(:select)
      else
        expect(fn_ir.blocks[fn_ir.blk_map["exact"]].insts[0].op).to eq(:sdiv)
    obj = cinder_compile_ll_a64(ir, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, 0xF240081F, 0xFFFFFC1F)).to eq(true)
    expect(cinder_spec_has_insn?(obj.text, 0x9A800400, 0xFFE00C00)).to eq(true)

  it "keeps only the last independent trip and rejects carried state, reads, volatile writes and strict math" ->
    ir = <<~LLVM
      @last_value = global i64 0

      define i64 @recompute(i64 %seed) {
      entry:
        br label %head
      head:
        %round = phi i64 [ 0, %entry ], [ %next, %latch ]
        %result = phi i64 [ 0, %entry ], [ %state, %latch ]
        %more = icmp slt i64 %round, 73
        br i1 %more, label %inner, label %exit
      inner:
        %i = phi i64 [ 0, %head ], [ %inc, %body ]
        %state = phi i64 [ %seed, %head ], [ %mix, %body ]
        %again = icmp ult i64 %i, 9
        br i1 %again, label %body, label %latch
      body:
        %mix = add i64 %state, %i
        store i64 %mix, ptr @last_value
        %inc = add i64 %i, 1
        br label %inner
      latch:
        %next = add i64 %round, 1
        br label %head
      exit:
        %val = load i64, ptr @last_value
        %total = add i64 %result, %val
        %out = add i64 %total, %round
        ret i64 %out
      }
    LLVM
    carry = ir.gsub("%seed, %head", "%result, %head")
    index = ir.gsub("%state, %i", "%state, %round")
    read = ir.gsub("%mix = add i64 %state, %i", "%v = load i64, ptr @last_value\n  %mix = add i64 %state, %v")
    ordered = ir.gsub("store i64", "store volatile i64")
    escape = ir.gsub("%inc = add i64 %i, 1\n  br label %inner", "%inc = add i64 %i, 1\n  %stop = icmp eq i64 %mix, 1\n  br i1 %stop, label %exit, label %inner")
    [ir, carry, index, read, ordered, escape].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      cfg = CinderOptConfig.new(3)
      cfg.strict_math = true
      ll_reduce_counted_loops(fn_ir, cfg, info)
      expect(fn_ir.blocks[1].phis[0].extra[0][2]).to eq(0)
      cfg.strict_math = false
      ll_reduce_counted_loops(fn_ir, cfg, info)
      expect(fn_ir.blocks[1].phis[0].extra[0][2]).to eq(input == ir ? 72 : 0)

  it "sinks only the final global update of a counted loop with no other memory effects" ->
    ir = <<~LLVM
      @last = global i64 0
      define i64 @publish(i64 %n, i64 %seed, ptr %p) {
      entry:
        br label %test
      test:
        %state = phi i64 [ %value, %body ], [ %seed, %entry ]
        %i = phi i64 [ 0, %entry ], [ %next, %body ]
        %more = icmp ult i64 %i, %n
        br i1 %more, label %body, label %done
      body:
        %value = xor i64 %state, %i
        store i64 %value, ptr @last, align 8
        %next = add i64 %i, 1
        br label %test
      done:
        %out = load i64, ptr @last, align 8
        ret i64 %out
      }
    LLVM
    fixed = ir.gsub("%i, %n", "%i, 32")
    read = ir.gsub("%value = xor", "%peek = load i64, ptr %p, align 1\n  %value = xor")
    alias = ir.gsub("store i64", "store i64 %state, ptr %p, align 1\n  store i64")
    ordered = ir.gsub("store i64", "store volatile i64")
    atomic = ir.gsub("store i64 %value, ptr @last,", "store atomic i64 %value, ptr @last release,")
    indirect = ir.gsub("store i64 %value, ptr @last", "store i64 %value, ptr %p")
    offset = ir.gsub("0, %entry", "1, %entry")
    repeated = ir.gsub("%i, 1", "%i, 2")
    fp = ir.gsub("i64 %seed", "double %seed").gsub("%state = phi i64", "%state = phi double")
    fp = fp.gsub("store i64 %value", "store double %value")
    short = fp.gsub("xor i64 %state, %i", "fadd double %state, %seed")
    chain = short.gsub("%value = fadd double %state", "%a = fmul double %state, %seed\n  %b = fsub double %seed, %a\n  %value = fadd double %b")
    [ir, fixed, read, alias, ordered, atomic, indirect, offset, repeated, short, chain].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      cfg = CinderOptConfig.new(3)
      cfg.strict_math = true
      ll_late_array_loops(fn_ir, cfg, info)
      expect(fn_ir.blocks.size()).to eq(4)
      cfg.strict_math = false
      ll_late_array_loops(fn_ir, cfg, info)
      moved = input == ir || input == fixed || input == chain
      found = false
      fn_ir.blocks[2].insts.each ->(op)
        found = true if op.op == :store
      expect(found).to eq(!moved)
      if moved
        write = fn_ir.blocks[input == fixed ? 3 : 5].insts[0]
        expect(write.op).to eq(:store)
        expect(write.v0).to eq(fn_ir.blocks[1].phis[0].dst)

  it "splits a direct entry for two independent inner loops and remaps their initial edges" ->
    ir = <<~LLVM
      define i64 @sum_countdowns(i64 %base) {
      entry:
        br label %head
      head:
        %i = phi i64 [ 1, %entry ], [ %next, %finish ]
        %sum = phi i64 [ %base, %entry ], [ %total, %finish ]
        %more = icmp sle i64 %i, 128
        br i1 %more, label %inner, label %exit
      inner:
        %x = phi i64 [ %i, %head ], [ %dec, %step ]
        %y = phi i64 [ 0, %head ], [ %advance, %step ]
        %continue = icmp ugt i64 %x, 0
        br i1 %continue, label %step, label %finish
      step:
        %dec = sub i64 %x, 1
        %mix = xor i64 %x, %y
        %advance = add i64 %mix, %i
        br label %inner
      finish:
        %total = add i64 %sum, %y
        %next = add i64 %i, 1
        br label %head
      exit:
        ret i64 %sum
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    expect(ll_interleave_steps?(fn_ir, fn_ir.blocks[1])).to eq(true)
    setup = fn_ir.blocks[fn_ir.blocks[1].insts[1].v1]
    phis = fn_ir.blocks[fn_ir.blk_map["inner"]].phis
    expect(phis.size()).to eq(4)
    phis.each ->(ph)
      expect(ph.extra[0][0]).to eq(setup.id)
    expect(phis[2].extra[0][2]).to eq(setup.insts[0].dst)

  it "uses conditional comparisons only for branch-private flags" ->
    ir = <<~LLVM
      define i64 @pair_check(i64 %a, i64 %b, i64 %c) {
      entry:
        %one = icmp slt i64 %a, %b
        %two = icmp ugt i64 %c, 13
        %both = or i1 %one, %two
        br i1 %both, label %yes, label %no
      yes:
        ret i64 1
      no:
        ret i64 0
      }
    LLVM
    live = ir.gsub("ret i64 1", "%keep = zext i1 %one to i64\n  ret i64 %keep")
    cfg = CinderOptConfig.new(3)
    expect(cfg.bind_target("arm64", false)).to eq(true)
    [ir, live].each ->(input)
      obj = cinder_compile_ll_a64(input, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, 0xFA400800, 0xFFE00C10)).to eq(input == ir)

  it "specializes only the external edit distance operation under runtime LTO" ->
    ir = <<~LLVM
      @__static_slab = private constant [64 x i8] c"\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\09\06ababa!\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
      declare void @w_slab_init_static(ptr, i32)
      declare i64 @w_string_from_codes(i64, i64, i64)
      define i64 @distance(i64 %a, i64 %b, i64 %op) {
      entry:
        call void @w_slab_init_static(ptr @__static_slab, i32 2)
        %result = call i64 @w_string_from_codes(i64 %a, i64 %b, i64 -3)
        ret i64 %result
      }
    LLVM
    local = ir + "define i64 @w_string_from_codes(i64 %a, i64 %b, i64 %n) noinline {\nentry:\n  ret i64 %n\n}\n"
    other = ir.gsub("i64 -3", "i64 -2")
    dynamic = ir.gsub("i64 -3", "i64 %op")
    raw = ir.gsub("ptr @__static_slab, i32 2", "ptr null, i32 2")
    collision = ir + "define i64 @__cinder_ascii_distance(i64 %a, i64 %b, i64 %n) noinline {\nentry:\n  ret i64 %n\n}\n"
    [ir, other, dynamic, raw, local, collision].each ->(input)
      [false, true].each ->(link)
        cfg = CinderOptConfig.new(3)
        cfg.lto_mode = :full if link
        text = cinder_lto_merge_modules([input], true, cfg)
        added = link && (input == ir || input == raw)
        expect(text.ends_with?(cinder_ascii_distance_ir())).to eq(added)
        info = ll_scan_module_and_emit_globals(text, MachO64Writer.new(), true)
        src = cinder_heap_str_ptr(wvalue_bits(text) ## i64)
        fn_ir = ll_parse_function(text, src, info, info.fn_spans[0], false)
        ctx = LLInlineContext.new(text, src, info, cfg)
        ll_pass_inline(fn_ir, ctx, cfg)
        target = link && input == ir ? "__cinder_ascii_distance" : "w_string_from_codes"
        expect(info.sym_list[fn_ir.blocks[0].insts[1].v0]).to eq(target)

  it "counts bytes across repeat boundaries with non-overlapping matches" ->
    expect(ll_periodic_count([97, 98], 6, [98, 97])).to eq(2)
    expect(ll_periodic_count([97, 98], 6, [97, 98, 97])).to eq(1)
    expect(ll_periodic_count([0, 97, 0], 300000000, [0, 0])).to eq(99999999)
    expect(ll_periodic_count([120], 2147483647, [120, 120])).to eq(1073741823)
    expect(ll_periodic_count([97], 0, [97])).to eq(0)
    expect(ll_periodic_count([97], 12, [])).to eq(0)

  it "proves integer recurrences before removing result seals and preserves other ownership calls" ->
    ir = <<~LLVM
      @__static_slab = private constant [4 x i8] c"\00\00\00\00"
      declare void @w_slab_init_static(ptr, i32)
      declare void @w_int_result_seal(i64, i64, i64)
      declare void @w_int_alias_seal(i64, i64)
      declare void @w_int_temp_release(i64, i64, i64, i64, i64)
      declare i64 @w_add(i64, i64)
      define i64 @loop(i64 %x, i1 %done) {
      entry:
        call void @w_slab_init_static(ptr @__static_slab, i32 0)
        %low = and i64 %x, 281474976710655
        %boxed = or i64 %low, -1688849860263936
        br label %head
      head:
        %a = phi i64 [ %boxed, %entry ], [ %b, %step ]
        %b = phi i64 [ u0xfffa000000000001, %entry ], [ %next, %step ]
        call void @w_int_alias_seal(i64 %a, i64 %a)
        call void @w_int_result_seal(i64 %x, i64 %a, i64 %b)
        call void @w_int_result_seal(i64 %a, i64 %x, i64 %b)
        call void @w_int_result_seal(i64 %b, i64 %a, i64 %a)
        call void @w_int_temp_release(i64 0, i64 %x, i64 0, i64 0, i64 0)
        br i1 %done, label %exit, label %step
      step:
        %next = call i64 @w_add(i64 %a, i64 %b)
        br label %head
      exit:
        ret i64 %b
      }
    LLVM
    sub = ir.gsub("w_add", "w_sub")
    mul = ir.gsub("w_add", "w_mul")
    bad_tag = ir.gsub("fffa000000000001", "fffb000000000000")
    unmasked = ir.gsub("281474976710655", "562949953421311")
    update = ir.gsub("w_add(i64 %a", "w_add(i64 %x")
    unknown = ir.gsub("w_add", "w_div")
    local = ir.gsub("declare i64 @w_add(i64, i64)", "") + "define i64 @w_add(i64 %a, i64 %b) {\nentry:\n  ret i64 27\n}\n"
    other = ir.gsub("ptr @__static_slab, i32 0", "ptr null, i32 0")
    shadow = ir.gsub("declare void @w_int_result_seal(i64, i64, i64)", "") + "define void @w_int_result_seal(i64 %r, i64 %a, i64 %b) {\nentry:\n  ret void\n}\n"
    [ir, sub, mul, bad_tag, unmasked, update, unknown, local, other, shadow].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_const_fold(fn_ir, CinderOptConfig.new(3), info)
      insts = fn_ir.blocks[1].insts
      expect(insts.size()).to eq((input == ir || input == sub || input == mul) ? 4 : 6)
      expect(info.sym_list[insts[0].v0]).to eq("w_int_alias_seal")
      if insts.size() == 4
        expect(insts[1].extra[1][2]).to eq(insts[2].extra[1][2])
      expect(info.sym_list[insts[insts.size() - 2].v0]).to eq("w_int_temp_release")

  it "widens grouped BigInt counts only for native ARM64 runtime imports" ->
    unary = <<~LLVM
      declare i64 @w_bigint_popcount(i64)
      define i64 @probe(i64 %a, i64 %b) {
      entry:
        %v = call i64 @w_bigint_popcount(i64 %a)
        %r = and i64 %v, 255
        ret i64 %r
      }
    LLVM
    binary = unary.gsub("w_bigint_popcount(i64)", "w_bigint_hamdist(i64, i64)").gsub("w_bigint_popcount(i64 %a)", "w_bigint_hamdist(i64 %a, i64 %b)")
    shadow = unary.gsub("declare i64 @w_bigint_popcount(i64)", "define i64 @w_bigint_popcount(i64 %a) {\nentry:\n  ret i64 %a\n}")
    cfg = CinderOptConfig.new(3)
    cfg.lto_mode = :full
    [unary, binary, shadow].each ->(input)
      [true, false].each ->(native)
        obj = cinder_compile_ll_a64(input, true, cfg, native)
        widened = false
        off = 0
        while off + 4 <= obj.text.len
          # UADALP v4.8h, v0.16b
          widened = true if obj.text.read_u32_le(off) == 0x6E206804
          off += 4
        expect(widened).to eq(native && input != shadow)
        if widened
          sym = input == unary ? "_w_bigint_popcount" : "_w_bigint_hamdist"
          expect(obj.text_rel_sym.include?(sym)).to eq(true)

  it "compares short BigInt magnitudes only on a two-operand native import" ->
    ir = <<~LLVM
      declare i64 @w_bigint_cmpabs(i64, i64)
      define i64 @probe(i64 %a, i64 %b) {
      entry:
        %v = call i64 @w_bigint_cmpabs(i64 %a, i64 %b)
        %r = and i64 %v, 255
        ret i64 %r
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    cfg.lto_mode = :full
    shadow = ir.gsub("declare i64 @w_bigint_cmpabs(i64, i64)", "define i64 @w_bigint_cmpabs(i64 %a, i64 %b) {\nentry:\n  ret i64 %a\n}")
    unary = ir.gsub("w_bigint_cmpabs(i64, i64)", "w_bigint_cmpabs(i64)").gsub("w_bigint_cmpabs(i64 %a, i64 %b)", "w_bigint_cmpabs(i64 %a)")
    [ir, unary, shadow].each ->(input)
      [true, false].each ->(native)
        obj = cinder_compile_ll_a64(input, true, cfg, native)
        loads_pair = false
        off = 0
        while off + 4 <= obj.text.len
          # LDP x0, x12, [x9]
          loads_pair = true if obj.text.read_u32_le(off) == 0xA9403120
          off += 4
        expect(loads_pair).to eq(native && input == ir)
        if loads_pair
          expect(obj.text_rel_sym.include?("_w_bigint_cmpabs")).to eq(true)

  it "uses the unboxed short comparison only for the marked native comparator" ->
    ir = <<~LLVM
      define i64 @__w_bigint_compare_src(i64 %a, i64 %b) nounwind "tungsten-bigint-compare" {
      entry:
        %z = sub i64 %a, %b
        ret i64 %z
      }
      define i64 @probe(i64 %a, i64 %b) {
      entry:
        %v = call i64 @__w_bigint_compare_src(i64 %a, i64 %b)
        %r = and i64 %v, 255
        ret i64 %r
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    cfg.lto_mode = :full
    plain = ir.gsub(" \"tungsten-bigint-compare\"", "")
    [ir, plain].each ->(input)
      [true, false].each ->(native)
        obj = cinder_compile_ll_a64(input, true, cfg, native)
        pair = false
        boxed = false
        off = 0
        while off + 4 <= obj.text.len
          word = obj.text.read_u32_le(off)
          pair = true if word == 0xA9403120  # LDP x0, x12, [x9]
          boxed = true if word == 0xF2FFFF4A # MOVK x10, #0xfffa, LSL #48
          off += 4
        expect(pair).to eq(native && input == ir)
        expect(boxed).to eq(false)

  it "inlines a first-limb BigInt scan only for a native import and a supported start" ->
    ir = <<~LLVM
      declare i64 @w_bigint_scan1(i64, i64)
      define i64 @probe(i64 %a, i64 %from) {
      entry:
        %v = call i64 @w_bigint_scan1(i64 %a, i64 63)
        %r = and i64 %v, 255
        ret i64 %r
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    cfg.lto_mode = :full
    shadow = ir.gsub("declare i64 @w_bigint_scan1(i64, i64)", "define i64 @w_bigint_scan1(i64 %a, i64 %b) {\nentry:\n  ret i64 %a\n}")
    outside = ir.gsub("i64 63", "i64 64")
    dynamic = ir.gsub("i64 63", "i64 %from")
    tagged = ir.gsub("i64 63", "i64 u0xfffa00000000003f")
    [ir, tagged, shadow, outside, dynamic].each ->(input)
      [true, false].each ->(native)
        obj = cinder_compile_ll_a64(input, true, cfg, native)
        scan = false
        off = 0
        while off + 4 <= obj.text.len
          scan = true if (obj.text.read_u32_le(off) & 0xFFFFFC00) == 0xDAC00000
          off += 4
        expect(scan).to eq(native && (input == ir || input == tagged))
        if scan
          expect(obj.text_rel_sym.include?("_w_bigint_scan1")).to eq(true)

  it "limits ARM64 limb addition to proven integer updates with an external allocator" ->
    ir = <<~LLVM
      @__static_slab = private constant [4 x i8] c"\00\00\00\00"
      declare void @w_slab_init_static(ptr, i32)
      declare void @w_int_result_seal(i64, i64, i64)
      declare i64 @w_add(i64, i64)
      declare i64 @w_bigint_alloc_hot(i64)
      define i64 @advance(i64 %n, i64 %seed) {
      entry:
        call void @w_slab_init_static(ptr @__static_slab, i32 0)
        br label %head
      head:
        %a = phi i64 [ u0xfffa000000000001, %entry ], [ %b, %step ]
        %b = phi i64 [ u0xfffa000000000002, %entry ], [ %next, %step ]
        %i = phi i64 [ 0, %entry ], [ %inc, %step ]
        %more = icmp slt i64 %i, %n
        br i1 %more, label %step, label %exit
      step:
        %next = call i64 @w_add(i64 %a, i64 %b)
        call void @w_int_result_seal(i64 %next, i64 %a, i64 %b)
        %inc = add i64 %i, 1
        br label %head
      exit:
        ret i64 %b
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    cfg.lto_mode = :full
    name = "___cinder_bigint_add"
    obj = cinder_compile_ll_a64(ir, true, cfg, true)
    expect(obj.text_rel_sym.include?(name)).to eq(true)
    expect(obj.text_rel_sym.include?("_w_bigint_alloc_hot")).to eq(true)
    typed = ir.gsub("call void @w_int_result_seal(i64 %next, i64 %a, i64 %b)", "")
    expect(cinder_compile_ll_a64(typed, true, cfg, true).text_rel_sym.include?(name)).to eq(true)
    expect(obj.text_rel_sym.include?("_w_add")).to eq(true)
    expect(cinder_compile_ll_a64(ir, true, cfg).text_rel_sym.include?(name)).to eq(false)
    alloc = "declare i64 @w_bigint_alloc_hot(i64)"
    impl = "define i64 @w_bigint_alloc_hot(i64 %n) {\nentry:\n  ret i64 4\n}\n"
    shadow = ir.gsub(alloc, impl)
    alias_ir = ir.gsub(alloc, "@w_bigint_alloc_hot = alias i64 (i64), ptr @alloc") + impl.gsub("@w_bigint_alloc_hot", "@alloc")
    unknown = ir.gsub("u0xfffa000000000001", "%seed")
    conflict = ir + "\ndeclare i64 @__cinder_bigint_add(i64, i64)\n"
    asm = "module asm \"_w_add:\"\n" + ir
    constant = typed.gsub("@w_add(i64 %a, i64 %b)", "@w_add(i64 %a, i64 u0xfffa000000000001)")
    outside = typed.gsub("%next, %step", "%a, %step")
    [shadow, alias_ir, unknown, conflict, constant, outside, asm, ir.gsub(alloc, "")].each ->(input)
      expect(cinder_compile_ll_a64(input, true, cfg, true).text_rel_sym.include?(name)).to eq(false)

  it "folds only known literal queries and keeps the repeat and global write" ->
    ir = <<~LLVM
      @__static_slab = private constant [64 x i8] c"\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\09\06ababa!\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
      @saved = global i64 0
      declare void @w_slab_init_static(ptr, i32)
      declare i64 @w_string_count(i64, i64)
      declare i64 @w_string_byte_length(i64)
      declare i64 @w_string_repeat(i64, i64)
      declare void @touch()
      define i64 @probe(i64 %n) {
      entry:
        call void @w_slab_init_static(ptr @__static_slab, i32 2)
        %v = call i64 @w_string_repeat(i64 u0xfff900000000001c, i64 u0xfffa000000000003)
        store i64 %v, ptr @saved
        %r = call i64 @w_string_count(i64 %v, i64 u0xfff9000000061214)
        ret i64 %r
      }
    LLVM
    length = ir.gsub("w_string_count(i64 %v, i64 u0xfff9000000061214)", "w_string_byte_length(i64 %v)")
    inline = ir.gsub("i64 %v, i64 u0xfff9000000061214", "i64 u0xfff9000000061214, i64 u0xfff9000000061214")
    changed = ir.gsub("store i64", "call void @touch()\n  store i64")
    negative = ir.gsub("fffa000000000003", "fffaffffffffffff")
    overflow = ir.gsub("fffa000000000003", "fffa00007fffffff")
    dynamic = ir.gsub("u0xfffa000000000003", "%n")
    symbol = ir.gsub("fff9000000061214", "fff9000000061215")
    outside = ir.gsub("fff900000000001c", "fff900000000002c")
    mismatch = ir.gsub("fff900000000001c", "fff900005000001c")
    other = ir.gsub("ptr @__static_slab, i32 2", "ptr null, i32 2")
    local = ir.gsub("declare i64 @w_string_count(i64, i64)", "") + "define i64 @w_string_count(i64 %s, i64 %q) {\nentry:\n  ret i64 27\n}\n"
    [ir, length, inline, changed, negative, overflow, dynamic, symbol, outside, mismatch, other, local].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_const_fold(fn_ir, CinderOptConfig.new(3), info)
      insts = fn_ir.blocks[0].insts
      ret = insts[insts.size() - 1]
      if input == ir || input == length || input == inline
        expect(insts.size()).to eq(4)
        expect(insts[1].op).to eq(:call)
        expect(insts[2].op).to eq(:store)
        expect(ret.k0).to eq(LLOP_IMM)
        expect(ret.v0).to eq(input == length ? 18 : ll_wrap_i64(0xFFFA000000000000 | (input == ir ? 2 : 1)))
      else
        expect(ret.k0).to eq(LLOP_VAL)

  it "lowers both words of a zero-extended multiply without treating a signed input as unsigned" ->
    ir = <<~LLVM
      define i64 @halves(i64 %x, i64 %y) {
      entry:
        %u = zext i64 %x to i128
        %v = zext i64 %y to i128
        %wide = mul i128 %u, %v
        %lo = trunc i128 %wide to i64
        %top = lshr i128 %wide, 64
        %hi = trunc i128 %top to i64
        %mix = xor i64 %hi, %lo
        ret i64 %mix
      }
    LLVM
    [ir, ir.gsub("zext i64 %x", "sext i64 %x"), ir.gsub("%wide, 64", "%wide, 63")].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_const_fold(fn_ir, CinderOptConfig.new(3))
      ll_pass_dce(fn_ir)
      ops = fn_ir.blocks[0].insts.map ->(ins) ins.op
      expect(ops.include?(:umulh)).to eq(input == ir)
      expect(ops.include?(:trunc)).to eq(input != ir)

  it "retains signed multiply overflow when the two narrow signed operands could still overflow" ->
    ir = <<~LLVM
      declare { i64, i1 } @llvm.smul.with.overflow.i64(i64, i64)
      define i1 @overflow(i64 %x) {
      entry:
        %narrow = ashr i64 %x, 16
        %pair = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 %narrow, i64 -32768)
        %ov = extractvalue { i64, i1 } %pair, 1
        ret i1 %ov
      }
    LLVM
    [ir, ir.gsub("-32768", "-65536")].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_const_fold(fn_ir, CinderOptConfig.new(3))
      ll_pass_dce(fn_ir)
      term = fn_ir.blocks[0].insts.last()
      expect(term.k0).to eq(input == ir ? LLOP_IMM : LLOP_VAL)

  it "restricts the ARM64 radix helper to native sort and allocator imports" ->
    ir = <<~LLVM
      declare i64 @w_array_sort(i64)
      declare i64 @__arr_alloc_uninit_sized_slow(i64, i64)
      define i64 @sort_copy(i64 %a) {
      entry:
        %copy = call i64 @w_array_sort(i64 %a)
        %v = xor i64 %copy, 1
        ret i64 %v
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    cfg.lto_mode = :full
    name = "___cinder_sort_i32"
    obj = cinder_compile_ll_a64(ir, true, cfg, true)
    expect(obj.text_rel_sym.include?(name)).to eq(true)
    expect(obj.text_rel_sym.include?("_w_array_sort")).to eq(true)
    expect(cinder_compile_ll_a64(ir, true, cfg).text_rel_sym.include?(name)).to eq(false)
    local = ir.gsub("declare i64 @w_array_sort(i64)", "define i64 @w_array_sort(i64 %x) {\nentry:\n  ret i64 %x\n}")
    conflict = ir + "\ndeclare i64 @__cinder_sort_i32(i64)\n"
    asm = "module asm \"_malloc:\"\n" + ir
    missing = ir.gsub("declare i64 @__arr_alloc_uninit_sized_slow(i64, i64)", "")
    [local, conflict, asm, missing].each ->(input)
      expect(cinder_compile_ll_a64(input, true, cfg, true).text_rel_sym.include?(name)).to eq(false)

  it "combines only a private conversion with size, keeping both caches and intervening effects" ->
    ir = <<~LLVM
      declare i64 @w_fast_to_s(i64, ptr)
      declare i64 @w_fast_size(i64, ptr)
      declare void @observe(i64)
      define i64 @digits(i64 %v, ptr %a, ptr %b) {
      entry:
        %s = call i64 @w_fast_to_s(i64 %v, ptr %a)
        %n = call i64 @w_fast_size(i64 %s, ptr %b)
        ret i64 %n
      }
    LLVM
    hot = cinder_runtime_hot_lto_ir(true, true)
    observed = ir.gsub("ret i64 %n", "call void @observe(i64 %s)\n  ret i64 %n")
    effect = ir.gsub("%n = call", "call void @observe(i64 %v)\n  %n = call")
    local = ir.gsub("declare i64 @w_fast_size(i64, ptr)", "") + "\ndefine i64 @w_fast_size(i64 %x, ptr %c) {\nentry:\n  ret i64 42\n}\n"
    [ir, observed, effect, local].each ->(input)
      cfg = CinderOptConfig.new(3)
      text = cinder_lto_merge_modules([input, hot], true, cfg)
      info = ll_scan_module_and_emit_globals(text, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(text) ## i64)
      ctx = LLInlineContext.new(text, src, info, cfg)
      info.native_calls = lla64_native_calls(ctx)
      span = info.fn_spans[info.fn_span_by_sym_id[info.sym_to_id["digits"]]]
      fn_ir = ll_parse_function(text, src, info, span, false)
      ll_specialize_to_s(fn_ir, info)
      call = fn_ir.blocks[0].insts[input == effect ? 2 : 1]
      expect(info.sym_list[call.v0]).to eq(input == ir ? "__cinder_decimal_size" : "w_fast_size")
      if input == ir
        expect(call.extra[1][2]).to eq(fn_ir.val_map["a"])
        expect(call.extra[2][2]).to eq(fn_ir.val_map["b"])

  it "keeps a rewritten product even when no instruction was deleted first" ->
    ir = <<~LLVM
      declare { i64, i1 } @llvm.smul.with.overflow.i64(i64, i64)
      define i64 @product(i64 %x) {
      entry:
        %u = and i64 %x, 255
        %pair = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 %u, i64 33)
        %p = extractvalue { i64, i1 } %pair, 0
        ret i64 %p
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_pass_const_fold(fn_ir, CinderOptConfig.new(3))
    ll_pass_dce(fn_ir)
    expect(fn_ir.blocks[0].insts[1].op).to eq(:mul)

  it "proves an overflow flag false only when the masked product fits" ->
    ir = <<~LLVM
      declare { i64, i1 } @llvm.smul.with.overflow.i64(i64, i64)
      define i64 @bounded_product(i64 %x) {
      entry:
        %mask = and i64 %x, -9223372036854743041
        %set = or i64 %mask, -9223372036854775808
        %tag = lshr i64 %set, 48
        %hi = shl i64 %set, 16
        %v = ashr i64 %hi, 16
        %pair = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 %v, i64 4294967295)
        %p = extractvalue { i64, i1 } %pair, 0
        %of = extractvalue { i64, i1 } %pair, 1
        %lo = shl i64 %p, 16
        %s = ashr i64 %lo, 16
        %combined = xor i64 %s, %tag
        %r = select i1 %of, i64 -1, i64 %combined
        ret i64 %r
      }
    LLVM
    wide = ir.gsub("-9223372036854743041", "-9223372034707292161").gsub("4294967295", "17179869183")
    signed = ir.gsub("-9223372036854743041", "-9223231299366420480")
    [ir, wide, signed].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_const_fold(fn_ir, CinderOptConfig.new(3))
      ll_pass_dce(fn_ir)
      checked = false
      fn_ir.blocks[0].insts.each ->(ins)
        checked = true if ins.op == :intrinsic
      expect(checked).to eq(input != ir)

  it "reduces only invariant, unobserved i64 affine recurrences" ->
    ir = <<~LLVM
      define i64 @advance(i64 %n, i64 %seed, i64 %m, i64 %b) {
      entry:
        br label %head
      head:
        %i = phi i64 [ 0, %entry ], [ %next, %body ]
        %x = phi i64 [ %y, %body ], [ %seed, %entry ]
        %more = icmp slt i64 %i, %n
        br i1 %more, label %body, label %exit
      body:
        %prod = mul i64 %m, %x
        %y = add i64 %b, %prod
        %next = add i64 %i, 1
        br label %head
      exit:
        %result = xor i64 %i, %x
        ret i64 %result
      }
    LLVM
    unsigned = ir.gsub("slt", "ult")
    dependent = ir.gsub("%m, %x", "%i, %x")
    varying = ir.gsub("%b, %prod", "%prod, %x")
    stepped = ir.gsub("%i, 1", "%i, 2")
    stored = ir.gsub("%next = add", "store volatile i64 %prod, ptr null\n  %next = add")
    [ir, unsigned, dependent, varying, stepped, stored].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      expect(ll_try_affine_loop(fn_ir, fn_ir.blocks[1])).to eq(input == ir || input == unsigned)

  it "skips exact periods only in autonomous scalar FP loops on ARM64" ->
    ir = <<~LLVM
      define double @rec(double %start, double %a, double %b, i64 %n, ptr %out) {
      entry:
        br label %head
      head:
        %i = phi i64 [ 0, %entry ], [ %inc, %body ]
        %x = phi double [ %start, %entry ], [ %next, %body ]
        %cmp = icmp slt i64 %i, %n
        br i1 %cmp, label %body, label %exit
      body:
        %left = fmul double %a, %x
        %right = fsub double %b, %x
        %next = fmul double %left, %right
        %inc = add i64 %i, 1
        br label %head
      exit:
        store i64 %i, ptr %out
        ret double %x
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    # UDIV x17, x17, x11 computes the number of complete periods left.
    skip = 0x9ACB0A31
    single = ir.gsub("double", "float").gsub("slt", "ult")
    decl = "declare double @llvm.fma.f64(double, double, double)\n"
    fused = decl + ir.gsub("%left = fmul double %a, %x", "").gsub("%next = fmul double %left, %right", "%next = call double @llvm.fma.f64(double %a, double %right, double %x)")
    fused32 = fused.gsub("double", "float").gsub("fma.f64", "fmuladd.f32")
    [ir, single, fused, fused32].each ->(input)
      obj = cinder_compile_ll_a64(input, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, skip)).to eq(true)
    depends = ir.gsub("%right = fsub double %b", "%t = uitofp i64 %i to double\n  %right = fsub double %t")
    stores = ir.gsub("%inc = add", "store volatile double %next, ptr %out\n  %inc = add")
    loaded = ir.gsub("%right = fsub double %b", "%t = load volatile double, ptr %out\n  %right = fsub double %t")
    other = ir.gsub("%i = phi", "%y = phi double \[ %a, %entry ], \[ %x, %body ]\n  %i = phi").gsub("%b, %x", "%y, %x")
    stepped = ir.gsub("%i, 1", "%i, 2")
    [depends, stores, loaded, other, stepped].each ->(input)
      obj = cinder_compile_ll_a64(input, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, skip)).to eq(false)
    strict = CinderOptConfig.new(3)
    strict.strict_math = true
    off = CinderOptConfig.new(3)
    off.disable_pass("strength-reduce")
    [strict, off, CinderOptConfig.new(2)].each ->(config)
      expect(cinder_spec_has_insn?(cinder_compile_ll_a64(ir, true, config).text, skip)).to eq(false)

  it "masks independent bounded FP searches and preserves ordered and dependent loops" ->
    ir = <<~LLVM
      define i64 @search_count(double %seed, double %limit, i64 %base) {
      entry:
        br label %outer
      outer:
        %sum = phi i64 [ %base, %entry ], [ %total, %finish ]
        %i = phi i64 [ 0, %entry ], [ %next, %finish ]
        %more = icmp ult i64 %i, 12
        br i1 %more, label %setup, label %exit
      setup:
        %index = sitofp i64 %i to double
        %start = fadd double %seed, %index
        br label %inner
      inner:
        %j = phi i64 [ 0, %setup ], [ %inc, %step ]
        %value = phi double [ %start, %setup ], [ %updated, %step ]
        %room = icmp slt i64 %j, 13
        br i1 %room, label %check, label %finish
      check:
        %end = fcmp ogt double %value, %limit
        br i1 %end, label %finish, label %step
      step:
        %updated = fadd double %value, 1.500000e+00
        %inc = add i64 %j, 1
        br label %inner
      finish:
        %total = add i64 %sum, %j
        %next = add i64 %i, 1
        br label %outer
      exit:
        %result = add i64 %sum, %i
        ret i64 %result
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    expect(cfg.bind_target("arm64", false)).to eq(true)
    mask = 0xFFE0FC00
    bic = 0x4E601C00
    reverse = ir.gsub("ogt", "olt").gsub("%i, 12", "%i, 6")
    odd = ir.gsub("%i, 12", "%i, 11")
    varying = ir.gsub("sitofp i64 %i", "sitofp i64 %sum")
    ordered = "@seen = global i64 0\n" + ir.gsub("%next = add", "store volatile i64 %total, ptr @seen\n  %next = add")
    sink = ordered.gsub("store volatile", "store")
    [ir, reverse, sink, odd, varying, ordered].each ->(input)
      obj = cinder_compile_ll_a64(input, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, bic, mask)).to eq(input == ir || input == reverse || input == sink)
    cfg.strict_math = true
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(ir, true, cfg).text, bic, mask)).to eq(false)
    cfg.strict_math = false
    cfg.disable_pass("simd")
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(ir, true, cfg).text, bic, mask)).to eq(false)

  it "pairs short FP loops only for private expressions and compatible accumulator addresses" ->
    ir = <<~LLVM
      declare double @llvm.sqrt.f64(double)
      declare double @llvm.fma.f64(double, double, double)
      define i64 @scatter(ptr %a, ptr %b, double %scale) {
      entry:
        br label %head
      head:
        %i = phi i64 [ 0, %entry ], [ %next, %body ]
        %more = icmp ult i64 %i, 4
        br i1 %more, label %body, label %exit
      body:
        %base = mul i64 %i, 5
        %src = getelementptr double, ptr %a, i64 %base
        %v = load double, ptr %src
        %root = call double @llvm.sqrt.f64(double %v)
        %inv = fdiv double %scale, %root
        %x = getelementptr double, ptr %src, i64 1
        %a0 = load double, ptr %x
        %new = fsub double %a0, %inv
        store double %new, ptr %x
        %y = getelementptr double, ptr %src, i64 2
        %a1 = load double, ptr %y
        %val = fsub double %a1, %root
        store double %val, ptr %y
        %z = getelementptr double, ptr %src, i64 3
        %a2 = load double, ptr %z
        %add = call double @llvm.fma.f64(double %root, double %inv, double %a2)
        store double %add, ptr %z
        %next = add i64 %i, 1
        br label %head
      exit:
        ret i64 0
      }
    LLVM
    # A write at offset 5 feeds the next iteration. Offset 11 is
    # scalar at i=0 and one half of a paired update at i=2.
    shifted = ir.gsub("%i, 5", "%i, 4")
    feeds = ir.gsub("%src, i64 3", "%src, i64 5")
    split = ir.gsub("%src, i64 3", "%src, i64 11")
    unknown = ir.gsub("%src, i64 3", "%b, i64 3")
    observed = ir.gsub("store double", "store volatile double")
    live = ir.gsub("ret i64 0", "ret i64 %i")
    odd = ir.gsub("%i, 4", "%i, 3")
    call = "declare void @observe()\n" + ir.gsub("%next = add", "call void @observe()\n  %next = add")
    cfg = CinderOptConfig.new(3)
    expect(cfg.bind_target("arm64", false)).to eq(true)
    root = 0x6EE1F800
    mask = 0xFFFFFC00
    [ir, shifted, feeds, split, unknown, observed, live, odd, call].each ->(input)
      obj = cinder_compile_ll_a64(input, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, root, mask)).to eq(input == ir || input == shifted)
      if input == ir
        # Both pairs share a single broadcast of the invariant scale.
        off = 0
        broadcasts = 0
        while off + 4 <= obj.text.len
          broadcasts += 1 if (obj.text.read_u32_le(off) & mask) == 0x4E080400
          off += 4
        expect(broadcasts).to eq(1)
    cfg.strict_math = true
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(ir, true, cfg).text, root, mask)).to eq(false)
    cfg.strict_math = false
    cfg.disable_pass("unroll-loops")
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(ir, true, cfg).text, root, mask)).to eq(false)

  it "packs independent adjacent FP updates and keeps escaping or ordered values scalar" ->
    ir = <<~LLVM
      define void @pair(ptr %p, double %a, double %b, double %k) {
      entry:
        %q = getelementptr double, ptr %p, i64 1
        %v0 = load double, ptr %p, align 1
        %t0 = fmul double %v0, %k
        %z0 = fsub double %t0, %a
        store double %z0, ptr %p, align 1
        %v1 = load double, ptr %q, align 1
        %t1 = fmul double %v1, %k
        %z1 = fsub double %t1, %b
        store double %z1, ptr %q, align 1
        ret void
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    mask = 0xFFE0FC00
    sub = 0x4EE0D400
    expect(cfg.bind_target("arm64", false)).to eq(true)
    obj = cinder_compile_ll_a64(ir, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, sub, mask)).to eq(true)
    ordered = ir.gsub("store double %z0", "store volatile double %z0")
    escape = ir.gsub("define void", "define double").gsub("ret void", "ret double %v0")
    gap = ir.gsub("i64 1", "i64 2")
    dependent = ir.gsub("double %t1, %b", "double %t1, %z0")
    [ordered, escape, gap, dependent].each ->(src)
      scalar = cinder_compile_ll_a64(src, true, cfg)
      expect(cinder_spec_has_insn?(scalar.text, sub, mask)).to eq(false)
    cfg.disable_pass("simd")
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(ir, true, cfg).text, sub, mask)).to eq(false)

  it "vectorizes unit-stride FP maps without contracting separate operations" ->
    ir = <<~LLVM
      define i64 @affine(ptr %src, ptr %dst, i64 %n, double %k, double %b) {
      entry:
        br label %test
      test:
        %i = phi i64 [ 0, %entry ], [ %next, %body ]
        %more = icmp slt i64 %i, %n
        br i1 %more, label %body, label %done
      body:
        %p = getelementptr double, ptr %src, i64 %i
        %x = load double, ptr %p, align 1
        %prod = fmul double %x, %k
        %sum = fadd double %prod, %b
        %q = getelementptr double, ptr %dst, i64 %i
        store double %sum, ptr %q, align 1
        %next = add i64 %i, 1
        br label %test
      done:
        ret i64 %i
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    mask = 0xFFE0FC00
    mul = 0x6E60DC00
    expect(cfg.bind_target("arm64", false)).to eq(true)
    obj = cinder_compile_ll_a64(ir, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, mul, mask)).to eq(true)
    expect(cinder_spec_has_insn?(obj.text, 0x4E60D400, mask)).to eq(true)
    expect(cinder_spec_has_insn?(obj.text, 0x4E60CC00, mask)).to eq(false)
    single = ir.gsub("double", "float")
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(single, true, cfg).text, 0x6E20DC00, mask)).to eq(true)
    fused = "declare double @llvm.fma.f64(double, double, double)\n" + ir.gsub("fadd double %prod, %b", "call double @llvm.fma.f64(double %x, double %k, double %b)")
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(fused, true, cfg).text, 0x4E60CC00, mask)).to eq(true)
    # A folded offset changes the dependence distance even when both
    # operations use the same indexed pointer. One vector spans 16 bytes.
    shared = ir.gsub("getelementptr double, ptr %dst, i64 %i", "getelementptr i8, ptr %p, i64 OFFSET")
    [-1, 0, 1, 8, 15, 16, 31, 32, 63, 64].each ->(distance)
      src = shared.gsub("OFFSET", distance.to_s())
      obj = cinder_compile_ll_a64(src, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, mul, mask)).to eq(distance <= 0 || distance >= 16)
    displaced = ir.gsub("%x = load double, ptr %p", "%s = getelementptr i8, ptr %p, i64 -13\n  %x = load double, ptr %s")
    displaced = displaced.gsub("store double %sum, ptr %q", "%d = getelementptr i8, ptr %q, i64 11\n  store double %sum, ptr %d")
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(displaced, true, cfg).text, mul, mask)).to eq(true)
    ordered = ir.gsub("load double", "load volatile double")
    stepped = ir.gsub("add i64 %i, 1", "add i64 %i, 2")
    wide = ir.gsub("getelementptr double, ptr %dst", "getelementptr i128, ptr %dst")
    extra = ir.gsub("%next = add", "store volatile double %b, ptr %p, align 1\n  %next = add")
    [ordered, stepped, wide, extra].each ->(src)
      scalar = cinder_compile_ll_a64(src, true, cfg)
      expect(cinder_spec_has_insn?(scalar.text, mul, mask)).to eq(false)
    cfg.parse_flag("-mattr=-neon")
    expect(cfg.bind_target("arm64", false)).to eq(true)
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(ir, true, cfg).text, mul, mask)).to eq(false)

  it "checks both input streams for floating point maps and preserves subtract order" ->
    ir = <<~LLVM
      define i64 @combine(ptr %a, ptr %b, ptr %dst, i64 %n, double %k) {
      entry:
        br label %test
      test:
        %i = phi i64 [ 0, %entry ], [ %next, %body ]
        %more = icmp slt i64 %i, %n
        br i1 %more, label %body, label %done
      body:
        %p = getelementptr double, ptr %a, i64 %i
        %x = load double, ptr %p, align 1
        %q = getelementptr double, ptr %b, i64 %i
        %s = getelementptr i8, ptr %q, i64 -13
        %y = load double, ptr %s, align 1
        %prod = fmul double %x, %k
        %diff = fsub double %y, %prod
        %r = getelementptr double, ptr %dst, i64 %i
        store double %diff, ptr %r, align 1
        %next = add i64 %i, 1
        br label %test
      done:
        ret i64 %i
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    expect(cfg.bind_target("arm64", false)).to eq(true)
    mask = 0xFFE0FC00
    # An input may share its address with the destination. The other
    # stream must still satisfy the dependence check.
    inplace = ir.gsub("ptr %r, align", "ptr %p, align")
    reverse = ir.gsub("fsub double %y, %prod", "fsub double %prod, %y")
    scale = ir.gsub("fmul double %x, %k", "fmul double %x, %y").gsub("fsub double %y,", "fsub double %k,")
    [ir, inplace, reverse, scale].each ->(src)
      obj = cinder_compile_ll_a64(src, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, 0x4EE0D400, mask)).to eq(true)
      expect(cinder_spec_has_insn?(obj.text, 0x6E60DC00, mask)).to eq(true)
      expect(cinder_spec_has_insn?(obj.text, 0x4E60CC00, mask)).to eq(false)
    single = ir.gsub("double", "float")
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(single, true, cfg).text, 0x4EA0D400, mask)).to eq(true)
    guarded = ir.gsub("%y = load double", "%y = load volatile double")
    wide = ir.gsub("getelementptr double, ptr %b", "getelementptr i128, ptr %b")
    extra = ir.gsub("%next = add", "store double %x, ptr %s, align 1\n  %next = add")
    [guarded, wide, extra].each ->(src)
      expect(cinder_spec_has_insn?(cinder_compile_ll_a64(src, true, cfg).text, 0x4EE0D400, mask)).to eq(false)
    cfg.parse_flag("-fno-simd")
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(ir, true, cfg).text, 0x4EE0D400, mask)).to eq(false)

  it "vectorizes fused updates on typed array views only with disjoint header tags" ->
    ir = <<~LLVM
      declare double @llvm.fma.f64(double, double, double)
      define i64 @axpy_view(ptr %x, ptr %y, i64 %n, double %k) {
      entry:
        br label %test
      test:
        %i = phi i64 [ 0, %entry ], [ %next, %body ]
        %more = icmp slt i64 %i, %n
        br i1 %more, label %body, label %done
      body:
        %xp = getelementptr i8, ptr %x, i64 8
        %xs = load ptr, ptr %xp, align 8, !tbaa !31416
        %xa = load i32, ptr %x, align 4, !tbaa !31416
        %xb = sext i32 %xa to i64
        %xi = add i64 %i, %xb
        %px = getelementptr double, ptr %xs, i64 %xi
        %a = load double, ptr %px, align 8, !tbaa !31417
        %yp = getelementptr i8, ptr %y, i64 8
        %ys = load ptr, ptr %yp, align 8, !tbaa !31416
        %ya = load i32, ptr %y, align 4, !tbaa !31416
        %yb = sext i32 %ya to i64
        %yi = add i64 %i, %yb
        %py = getelementptr double, ptr %ys, i64 %yi
        %b = load double, ptr %py, align 8, !tbaa !31417
        %sum = call double @llvm.fma.f64(double %a, double %k, double %b)
        store double %sum, ptr %py, align 8, !tbaa !31417
        %next = add i64 %i, 1
        br label %test
      done:
        ret i64 %i
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    expect(cfg.bind_target("arm64", false)).to eq(true)
    undefined_tags = ir
    ir = ir + LL_WARRAY_TBAA
    no_tags = ir.gsub(", !tbaa !31416", "")
    unknown_store = ir.gsub(", !tbaa !31417", "")
    guarded = ir.gsub("load i32", "load volatile i32")
    [ir, undefined_tags, no_tags, unknown_store, guarded].each ->(src)
      obj = cinder_compile_ll_a64(src, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, 0x4E60CC00, 0xFFE0FC00)).to eq(src == ir)

  it "uses signed indexed loads for a private extension with the right scale" ->
    ir = <<~LLVM
      define i64 @signed_at(ptr %base, i64 %i) {
      entry:
        %p = getelementptr i32, ptr %base, i64 %i
        %v = load i32, ptr %p, align 1
        %out = sext i32 %v to i64
        ret i64 %out
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    mask = 0xFFE0FC00
    cases = [[8, 0x38A06800], [16, 0x78A07800], [32, 0xB8A07800]]
    cases.each ->(item)
      ty = "i" + item[0].to_s()
      input = ir.gsub("i32", ty)
      shared = input.gsub("ret i64 %out", "%also = zext " + ty + " %v to i64\n  %sum = add i64 %out, %also\n  ret i64 %sum")
      volatile_ir = input.gsub("load " + ty, "load volatile " + ty)
      wide = input.gsub("getelementptr " + ty, "getelementptr i64")
      [input, shared, volatile_ir, wide].each ->(src)
        obj = cinder_compile_ll_a64(src, true, cfg)
        expect(cinder_spec_has_insn?(obj.text, item[1], mask)).to eq(src == input)

  it "uses a single indexed load for unsigned elements and preserves guarded reads" ->
    ir = <<~LLVM
      define i64 @element(ptr %base, i64 %i) {
      entry:
        %p = getelementptr i8, ptr %base, i64 %i
        %v = load i8, ptr %p, align 1
        %out = zext i8 %v to i64
        ret i64 %out
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    cases = [[8, 0x38606800], [16, 0x78607800], [32, 0xB8607800]]
    cases.each ->(item)
      ty = "i" + item[0].to_s()
      input = ir.gsub("i8", ty)
      ordered = input.gsub("load " + ty, "load volatile " + ty)
      atomic = input.gsub("load " + ty, "load atomic " + ty).gsub("ptr %p, align 1", "ptr %p acquire, align 4")
      wide = input.gsub("getelementptr " + ty, "getelementptr i64")
      [input, ordered, atomic, wide].each ->(src)
        obj = cinder_compile_ll_a64(src, true, cfg)
        expect(cinder_spec_has_insn?(obj.text, item[1], 0xFFE0FC00)).to eq(src == input)
        if src == input && item[0] < 32
          mask = item[0] == 8 ? 0x53001C00 : 0x53003C00
          expect(cinder_spec_has_insn?(obj.text, mask, 0xFFFFFC00)).to eq(false)

  it "compares a loaded byte directly with an unsigned immediate" ->
    ir = <<~LLVM
      define i1 @end_of_line(ptr %base, i64 %i) {
      entry:
        %p = getelementptr i8, ptr %base, i64 %i
        %value = load i8, ptr %p, align 1
        %ok = icmp eq i8 %value, -1
        ret i1 %ok
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    obj = cinder_compile_ll_a64(ir, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, 0xF103FC1F, 0xFFFFFC1F)).to eq(true)
    expect(cinder_spec_has_insn?(obj.text, 0x53001C00, 0xFFFFFC00)).to eq(false)

  it "folds two FP load streams only when both are independent of the earlier store" ->
    ir = <<~LLVM
      define void @adjacent(ptr %base) {
      entry:
        %a = getelementptr i8, ptr %base, i64 24
        %b = getelementptr i8, ptr %a, i64 -24
        %x = load double, ptr %b, align 1
        %y = load double, ptr %a, align 1
        %lo = fsub double %x, %y
        store double %lo, ptr %b, align 1
        %c = getelementptr i8, ptr %a, i64 8
        %d = getelementptr i8, ptr %c, i64 -24
        %z = load double, ptr %d, align 1
        %w = load double, ptr %c, align 1
        %hi = fsub double %z, %w
        store double %hi, ptr %d, align 1
        ret void
      }
    LLVM
    # Move the second load stream to base - 4. Its upper lane now
    # partially overlaps the lower lane's store at base.
    overlap = ir.gsub("i64 24", "i64 -4").gsub("i64 -24", "i64 4")
    ordered = ir.gsub("%w = load double", "%w = load volatile double")
    cfg = CinderOptConfig.new(3)
    expect(cfg.bind_target("arm64", false)).to eq(true)
    [ir, overlap, ordered].each ->(input)
      obj = cinder_compile_ll_a64(input, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, 0x4EE0D400, 0xFFE0FC00)).to eq(input == ir)

  it "keeps both scalar differences and packs only ordered private squares" ->
    ir = <<~LLVM
      define double @paired_norm(ptr %a, ptr %b, ptr %out) {
      entry:
        %x = load double, ptr %a, align 1
        %y = load double, ptr %b, align 1
        %dx = fsub double %x, %y
        %ap = getelementptr i8, ptr %a, i64 8
        %bp = getelementptr i8, ptr %b, i64 8
        %z = load double, ptr %ap, align 1
        %w = load double, ptr %bp, align 1
        %dy = fsub double %z, %w
        %xx = fmul double %dx, %dx
        %yy = fmul double %dy, %dy
        %norm = fadd double %xx, %yy
        store double %dx, ptr %out, align 1
        %op = getelementptr i8, ptr %out, i64 8
        store double %dy, ptr %op, align 1
        ret double %norm
      }
    LLVM
    shared = ir.gsub("store double %dx", "store double %xx")
    reversed = ir.gsub("%xx, %yy", "%yy, %xx")
    gap = ir.gsub("i64 8", "i64 16")
    ordered = ir.gsub("%w = load double", "%w = load volatile double")
    clobber = "declare void @opaque()\n" + ir.gsub("%xx = fmul", "call void @opaque()\n  %xx = fmul")
    [ir, shared, reversed, gap, ordered, clobber].each ->(input)
      cfg = CinderOptConfig.new(3)
      expect(cfg.bind_target("arm64", false)).to eq(true)
      obj = cinder_compile_ll_a64(input, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, 0x7E70D800, 0xFFFFFC00)).to eq(input == ir)
    off = CinderOptConfig.new(3)
    expect(off.bind_target("arm64", false)).to eq(true)
    off.disable_pass("simd")
    obj = cinder_compile_ll_a64(ir, true, off)
    expect(cinder_spec_has_insn?(obj.text, 0x4EE0D400, 0xFFE0FC00)).to eq(false)

describe "Cinder scalar promotion and loop specialization" ->
  it "keeps an escaping alloca even when its user appears first in block order" ->
    ir = <<~LLVM
      declare void @touch(ptr)
      define i64 @late_def() {
      entry:
        br label %prepare
      user:
        call void @touch(ptr %slot)
        %x = load i64, ptr %slot, align 8
        ret i64 %x
      create:
        %slot = alloca i64, align 8
        store i64 17, ptr %slot, align 8
        br label %user
      prepare:
        br label %create
      }
    LLVM
    plain = ir.gsub("call void @touch(ptr %slot)", "")
    mixed = ir.gsub("call void @touch(ptr %slot)", "store i32 4, ptr %slot")
    [ir, plain, mixed].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_sroa(fn_ir)
      expect(fn_ir.alloca_bytes == 0).to eq(input == plain)

  it "unswitches an invariant payload conversion but leaves the fallback in the loop" ->
    ir = <<~LLVM
      declare double @convert_step(ptr)
      define i64 @cast_loop(ptr %dst, ptr %count, i64 %tag, i64 %n, i1 %start) {
      entry:
        %before = load i64, ptr %count
        %mark = add i64 %before, 7
        store i64 %mark, ptr %count
        br i1 %start, label %prepare, label %skip
      skip:
        %smaller = sub i64 %n, 1
        br label %prepare
      prepare:
        %bound = phi i64 [ %n, %entry ], [ %smaller, %skip ]
        br label %test
      test:
        %i = phi i64 [ 0, %prepare ], [ %next, %join ]
        %more = icmp slt i64 %i, %bound
        br i1 %more, label %body, label %done
      body:
        %p = getelementptr double, ptr %dst, i64 %i
        %x = load double, ptr %p
        %bits = sub i64 %tag, 1
        %valid = icmp uge i64 %bits, 32
        br i1 %valid, label %number, label %fallback
      number:
        %factor = bitcast i64 %bits to double
        br label %join
      fallback:
        %other = call double @convert_step(ptr %count)
        br label %join
      join:
        %k = phi double [ %factor, %number ], [ %other, %fallback ]
        %r = fmul double %x, %k
        store double %r, ptr %p
        %next = add i64 %i, 1
        br label %test
      done:
        ret i64 %i
      }
    LLVM
    varying = ir.gsub("sub i64 %tag, 1", "sub i64 %i, 1")
    unknown = ir.gsub("sub i64 %tag, 1", "sub i64 %before, 1")
    [ir, varying, unknown].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      expect(ll_unswitch_entry_guard(fn_ir)).to eq(input == ir)
    cfg = CinderOptConfig.new(3)
    expect(cfg.bind_target("arm64", false)).to eq(true)
    mask = 0xFFE0FC00
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(ir, true, cfg).text, 0x6E60DC00, mask)).to eq(true)
    cfg.parse_flag("-fno-unswitch-loops")
    expect(cinder_spec_has_insn?(cinder_compile_ll_a64(ir, true, cfg).text, 0x6E60DC00, mask)).to eq(false)

  it "distinguishes an entry predicate from a loop-dependent comparison" ->
    ir = <<~LLVM
      define i64 @choose(i64 %mode, i64 %limit) {
      entry:
        %flag = icmp eq i64 %mode, 0
        br label %head
      head:
        %i = phi i64 [ 0, %entry ], [ %next, %latch ]
        %more = icmp slt i64 %i, %limit
        br i1 %more, label %body, label %done
      body:
        br i1 %flag, label %yes, label %join
      yes:
        %plus = add i64 %i, 1
        br label %join
      join:
        %step = phi i64 [ %plus, %yes ], [ %i, %body ]
        br i1 %flag, label %latch, label %more_work
      more_work:
        %inc = add i64 %step, 2
        br label %latch
      latch:
        %next = phi i64 [ %step, %join ], [ %inc, %more_work ]
        br label %head
      done:
        ret i64 %i
      }
    LLVM
    varying = ir.gsub("%flag = icmp eq i64 %mode, 0", "").gsub("body:\n", "body:\n  %flag = icmp eq i64 %i, 0\n")
    [ir, varying].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      expect(ll_unswitch_entry_guard(fn_ir)).to eq(input == ir)
      returns = 0
      fn_ir.blocks.each ->(blk)
        returns += 1 if blk.insts[blk.insts.size() - 1].op == :ret
      expect(returns).to eq(input == ir ? 2 : 1)

describe "Cinder scalar loop optimizations" ->
  it "unrolls bounded triangular loops only when the final setup can be skipped" ->
    ir = <<~LLVM
      define i64 @triangle(ptr %a, ptr %b, i1 %skip) {
      entry:
        br i1 %skip, label %exit, label %outer
      outer:
        %i = phi i64 [ 0, %entry ], [ %inc, %latch ]
        %more = icmp slt i64 %i, 5
        br i1 %more, label %setup, label %exit
      setup:
        %start = add i64 %i, 1
        br label %inner
      inner:
        %j = phi i64 [ %start, %setup ], [ %next, %body ]
        %again = icmp ult i64 %j, 5
        br i1 %again, label %body, label %latch
      body:
        %p = getelementptr double, ptr %a, i64 %i
        %q = getelementptr double, ptr %b, i64 %j
        %x = load double, ptr %p, align 8
        %y = load double, ptr %q, align 8
        %diff = fsub double %x, %y
        store double %diff, ptr %p, align 8
        %sum = fadd double %diff, %y
        store double %sum, ptr %q, align 8
        %next = add i64 %j, 1
        br label %inner
      latch:
        %inc = add i64 %i, 1
        br label %outer
      exit:
        %done = phi i64 [ -1, %entry ], [ %i, %outer ]
        ret i64 %done
      }
    LLVM
    guarded = ir.gsub("load double", "load volatile double")
    effect = ir.gsub("setup:\n", "setup:\n  store double 0.0, ptr %a\n")
    step = ir.gsub("add i64 %j, 1", "add i64 %j, 2")
    start = ir.gsub("%start = add i64 %i, 1", "%start = add i64 %i, 0")
    wider = ir.gsub(", 5\n", ", 7\n")
    inclusive = ir.gsub("icmp ult", "icmp ule")
    [ir, guarded, effect, step, start, wider, inclusive].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      expect(ll_unroll_small_nest(fn_ir, CinderOptConfig.new(3))).to eq(input == ir)

    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    off = CinderOptConfig.new(3)
    off.disable_pass("unroll-loops")
    on = CinderOptConfig.new(3)
    [CinderOptConfig.new(2), off, on].each ->(cfg)
      fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
      ll_opt_function(fn_ir, nil, cfg)
      stores = 0
      fn_ir.blocks.each ->(blk)
        blk.insts.each ->(ins)
          stores += 1 if ins.op == :store
      expect(stores).to eq(cfg == on ? 8 : 2)

  it "keeps the last SSA value distinct from an inlined call with no result" ->
    ir = <<~LLVM
      declare void @observe(i64)
      define i64 @aliases(i64 %x) {
      entry:
        %a = add i64 %x, 2
        %b = add i64 %x, 2
        %c = add i64 %b, 0
        call void @observe(i64 %c)
        ret i64 %c
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    block = fn_ir.blocks[0]
    # An ignored constant return leaves this placeholder in the inliner.
    ins = block.insts
    block.insts = [ins[0], ins[1], ins[2], LLInst.new(:copy, -1, LLTY_VOID), ins[3], ins[4]]
    ll_pass_const_fold(fn_ir, CinderOptConfig.new(3))
    ll_pass_gvn(fn_ir)
    expect(block.insts.size()).to eq(3)
    expect(block.insts[1].extra[0][1]).to eq(LLOP_VAL)
    expect(block.insts[1].extra[0][2]).to eq(fn_ir.val_map["a"])
    expect(block.insts[2].k0).to eq(LLOP_VAL)
    expect(block.insts[2].v0).to eq(fn_ir.val_map["a"])

  it "reuses a pure expression on a sole incoming edge and keeps the computation at a join" ->
    ir = <<~LLVM
      define double @square(double %x, i1 %skip) {
      entry:
        br i1 %skip, label %join, label %test
      test:
        %sq = fmul double %x, %x
        %ok = fcmp olt double %sq, 4.0
        br i1 %ok, label %body, label %join
      body:
        %repeat = fmul double %x, %x
        ret double %repeat
      join:
        %again = fmul double %x, %x
        ret double %again
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_pass_gvn(fn_ir, true)
    body = fn_ir.blocks[fn_ir.blk_map["body"]].insts
    expect(body.size()).to eq(1)
    expect(body[0].v0).to eq(fn_ir.val_map["sq"])
    expect(fn_ir.blocks[fn_ir.blk_map["join"]].insts[0].op).to eq(:fmul)

  it "folds null checks only for addresses known to be inside local storage" ->
    ir = <<~LLVM
      @slots = internal thread_local global [2 x [24 x i8]] zeroinitializer, align 8
      @bytes = private global [16 x i8] zeroinitializer
      @remote = external thread_local global [16 x i8]
      @shared = global [16 x i8] zeroinitializer
      define i1 @probe(i64 %i) {
      entry:
        %addr = getelementptr i8, ptr @slots, i64 24
        %ok = icmp ne ptr %addr, null
        %last = getelementptr i8, ptr @bytes, i64 15
        %never = icmp eq ptr null, %last
        %base = icmp ne ptr @bytes, null
        %onepast = getelementptr i8, ptr @slots, i64 48
        %past = icmp eq ptr %onepast, null
        %before = getelementptr i8, ptr @bytes, i64 -1
        %neg = icmp ne ptr %before, null
        %at = getelementptr i8, ptr @slots, i64 %i
        %dyn = icmp ne ptr %at, null
        %ext = icmp ne ptr @remote, null
        %export = icmp ne ptr @shared, null
        %other = icmp eq ptr %addr, %at
        %c0 = and i1 %ok, %base
        %c1 = or i1 %c0, %never
        ret i1 %c1
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_pass_const_fold(fn_ir, CinderOptConfig.new(3), info)
    checks = []
    fn_ir.blocks[0].insts.each ->(ins)
      checks.push(ins.dst) if ins.op == :icmp
    expect(checks.size()).to eq(6)
    ["past", "neg", "dyn", "ext", "export", "other"].each ->(name)
      expect(checks.include?(fn_ir.val_map[name])).to eq(true)
    insts = fn_ir.blocks[0].insts
    ret = insts[insts.size() - 1]
    expect(ret.k0).to eq(LLOP_IMM)
    expect(ret.v0).to eq(1)

  it "ignores quoted runtime headers when deciding whether to add hot LTO definitions" ->
    marker = "define i64 @w_bigint_alloc_hot("
    literal = "@s = private constant \[31 x i8] c\"" + marker + "\"\n"
    user = "declare i64 @w_fast_idx_get(i64, i64, ptr)\n"
    real = marker + "i64 %n) {\nentry:\n  ret i64 %n\n}\n"
    expect(cinder_ll_needs_rt_hot_lto?(literal + user)).to eq(true)
    expect(cinder_ll_needs_rt_hot_lto?("; " + marker + "\n" + user)).to eq(true)
    expect(cinder_ll_needs_rt_hot_lto?(real + user)).to eq(false)
    expect(cinder_ll_needs_rt_hot_lto?(literal + user + "  " + real)).to eq(false)

  it "emits compact ARM64 cache probes only for native imports of the expected type" ->
    cfg = CinderOptConfig.new(3)
    expect(cfg.bind_target("arm64", false)).to eq(true)
    cfg.lto_mode = :full
    hot = cinder_runtime_hot_lto_ir(true, true)
    expect(hot.index("define i64 @w_method_call_cached_0(")).to eq(nil)
    ["0", "1", "1_any", "2", "2_any"].each ->(suffix)
      name = "w_method_call_cached_" + suffix
      types = "i64, i64"
      types += ", i64" if suffix != "0"
      types += ", i64" if suffix.starts_with?("2")
      args = "i64 %recv, i64 17"
      args += ", i64 19" if suffix != "0"
      args += ", i64 23" if suffix.starts_with?("2")
      call = "  %v = call i64 @" + name + "(" + args + ", ptr %cache)\n"
      body = "define i64 @test(i64 %recv, ptr %cache) {\nentry:\n" + call + "  %r = add i64 %v, 1\n  ret i64 %r\n}\n"
      ir = "declare i64 @" + name + "(" + types + ", ptr)\n" + body
      obj = cinder_compile_ll_a64(ir, true, cfg, true)
      # Key, arity, target, then the publication key again.
      loads = []
      off = 0
      while off < obj.text.len
        word = obj.text.read_u32_le(off) & 0xFFFFFC00
        loads.push(word) if word == 0xC8DFFC00 || word == 0x88DFFC00
        off += 4
      expect(loads).to eq([0xC8DFFC00, 0x88DFFC00, 0xC8DFFC00, 0xC8DFFC00])
      expect(cinder_spec_has_insn?(obj.text, 0xD63F0200)).to eq(true)
      expect(obj.text_rel_sym.include?("_" + name)).to eq(true)
      plain = cinder_compile_ll_a64(ir, true, cfg)
      expect(cinder_spec_has_insn?(plain.text, 0xD63F0200)).to eq(false)
      wrong = cinder_compile_ll_a64(ir.gsub("ptr", "i64"), true, cfg, true)
      expect(cinder_spec_has_insn?(wrong.text, 0xD63F0200)).to eq(false)

  it "uses the runtime array pointer mask and preserves non-array fallbacks" ->
    hot = cinder_runtime_hot_lto_ir()
    expect(hot.index("%api = and i64 %recv, 281474976710640") != nil).to eq(true)
    ir = <<~LLVM
      declare i64 @w_fast_size(i64, ptr)
      declare i64 @w_fast_idx_get(i64, i64, ptr)
      define i64 @both(i64 %recv, i64 %key, ptr %cache) {
      entry:
        %item = call i64 @w_fast_idx_get(i64 %recv, i64 %key, ptr %cache)
        %size = call i64 @w_fast_size(i64 %recv, ptr %cache)
        %sum = add i64 %item, %size
        ret i64 %sum
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    [true, false].each ->(compact)
      obj = cinder_compile_ll_a64(ir, true, cfg, compact)
      expect(obj.text_rel_sym.include?("_w_fast_idx_get")).to eq(true)
      expect(obj.text_rel_sym.include?("_w_fast_size")).to eq(true)
      # ldr x0, [x12, x10, lsl #3] reads a boxed slot after the checks.
      expect(cinder_spec_has_insn?(obj.text, 0xF86A7980)).to eq(compact)

  it "filters sparse i64 switches but keeps exact comparisons for alias keys" ->
    ir = <<~LLVM
      define i64 @sparse(i64 %v) {
      entry:
        switch i64 %v, label %miss [
          i64 0, label %a
          i64 1, label %b
          i64 2, label %c
          i64 63, label %d
        ]
      a:
        ret i64 10
      b:
        ret i64 11
      c:
        ret i64 12
      d:
        ret i64 13
      miss:
        ret i64 14
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    [ir, ir.gsub("i64 63", "i64 3"), ir.gsub("i64 63", "i64 64"), ir.gsub("i64 63", "i64 -1")].each ->(src)
      obj = cinder_compile_ll_a64(src, true, cfg, true)
      # TBZ w10, #0, miss. A set bit must still compare all 64 bits.
      expect(cinder_spec_has_insn?(obj.text, 0x3600000A, 0xFFF8001F)).to eq(src == ir)
      expect(cinder_spec_has_insn?(obj.text, 0xF100FC1F, 0xFFFFFC1F)).to eq(src == ir)

  it "decodes cyclic reads only for trusted, read-only unit-step loops" ->
    ir = <<~LLVM
      declare i64 @get(i64, i64)
      declare i64 @convert(i64)
      declare void @touch(i64)
      define private i64 @__w_array_get_i64_fast(i64 %arr, i64 %idx) alwaysinline nounwind "tungsten-array-get-i64" {
      entry:
        %got = call i64 @get(i64 %arr, i64 %idx)
        ret i64 %got
      }
      define private i64 @__w_cast_i64_fast(i64 %arg) alwaysinline nounwind "tungsten-cast-i64" {
      entry:
        %converted = call i64 @convert(i64 %arg)
        ret i64 %converted
      }
      define i64 @cycle(i64 %array, i64 %n) {
      entry:
        br label %head
      head:
        %i = phi i64 [ 0, %entry ], [ %next, %body ]
        %sum = phi i64 [ 0, %entry ], [ %add, %body ]
        %more = icmp slt i64 %i, %n
        br i1 %more, label %body, label %done
      body:
        %idx = and i64 %i, 3
        %v = call i64 @__w_array_get_i64_fast(i64 %array, i64 %idx)
        %raw = call i64 @__w_cast_i64_fast(i64 %v)
        %add = add i64 %sum, %raw
        %next = add i64 %i, 1
        br label %head
      done:
        ret i64 %sum
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    untrusted = ir.gsub("tungsten-cast-i64", "other")
    writer = ir.gsub("%add = add", "call void @touch(i64 %array)\n  %add = add")
    stride = ir.gsub("add i64 %i, 1", "add i64 %i, 2")
    [ir, untrusted, writer, stride, ir.gsub("and i64 %i, 3", "and i64 %i, 5")].each ->(src)
      obj = cinder_compile_ll_a64(src, true, cfg, true)
      # str x13, [sp, x17, lsl #3] writes the local decoded word.
      expect(cinder_spec_has_insn?(obj.text, 0xF8317BED)).to eq(src == ir)

  it "probes a second way only for paired runtime imports" ->
    ir = <<~LLVM
      declare i64 @w_method_call_pic_1_any(i64, i64, i64, ptr)
      define i64 @send(i64 %recv, i64 %name, i64 %arg, ptr %cache) {
      entry:
        %result = call i64 @w_method_call_pic_1_any(i64 %recv, i64 %name, i64 %arg, ptr %cache)
        ret i64 %result
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    expect(cfg.bind_target("arm64", false)).to eq(true)
    # A pure forwarding wrapper tail-branches to the runtime. Make the
    # result live after the call to exercise native dispatch too.
    tail = cinder_compile_ll_a64(ir, true, cfg, true)
    expect(tail.text_rel_sym.include?("_w_method_call_pic_1_any")).to eq(true)
    ir = ir.gsub("ret i64 %result", "%next = add i64 %result, 1\n  ret i64 %next")
    single = ir.gsub("w_method_call_pic_", "w_method_call_cached_")
    [ir, single].each ->(input)
      obj = cinder_compile_ll_a64(input, true, cfg, true)
      # add x14, x3, #24 and ldar x11, [x14]. The legacy ABI may
      # point to just one way at the very end of a mapped page.
      expect(cinder_spec_has_insn?(obj.text, 0x9100606E)).to eq(input == ir)
      expect(cinder_spec_has_insn?(obj.text, 0xC8DFFDCB)).to eq(input == ir)
      expect(cinder_spec_has_insn?(obj.text, 0xC8DFFC6B)).to eq(true)
      # ccmp x9, #0, #4, eq rejects both an invalid tag and null.
      expect(cinder_spec_has_insn?(obj.text, 0xFA400924)).to eq(true)
    # A static selector is needed only by the miss call. Its high word
    # (movk x1, #0xfff9, lsl #48) should immediately precede that call.
    named = ir.gsub("i64 %name, i64 %arg, ptr %cache)\n", "i64 u0xfff9000000000613, i64 %arg, ptr %cache)\n")
    site = cinder_compile_ll_a64(named, true, cfg, true)
    expect(site.text_rel_off.size()).to eq(1)
    expect(site.text.read_u32_le(site.text_rel_off[0] - 4)).to eq(0xF2FFFF21)
    plain = cinder_compile_ll_a64(ir, true, cfg, false)
    expect(cinder_spec_has_insn?(plain.text, 0x9100606E)).to eq(false)

  it "biases the TLS base only for a fixed site and still addresses earlier slots" ->
    ir = <<~LLVM
      @.ic = internal thread_local global [6 x [24 x i8]] zeroinitializer, align 8
      declare i64 @w_method_call_pic_1_any(i64, i64, i64, ptr)
      define i64 @loop_send(i64 %obj, i64 %name, i64 %n) {
      entry:
        br label %loop
      loop:
        %i = phi i64 [ 0, %entry ], [ %next, %loop ]
        %site = getelementptr [24 x i8], ptr @.ic, i64 4
        %a = call i64 @w_method_call_pic_1_any(i64 %obj, i64 %name, i64 %i, ptr %site)
        %next = add i64 %i, 1
        %more = icmp slt i64 %next, %n
        br i1 %more, label %loop, label %exit
      exit:
        %b = call i64 @w_method_call_pic_1_any(i64 %obj, i64 %name, i64 %a, ptr @.ic)
        %out = add i64 %b, 1
        ret i64 %out
      }
    LLVM
    dynamic = ir.gsub("ptr @.ic, i64 4", "ptr @.ic, i64 %i")
    explicit = "declare ptr @llvm.threadlocal.address.p0(ptr)\n" + ir.gsub(
      "%site = getelementptr \[24 x i8], ptr @.ic,",
      "%base = call ptr @llvm.threadlocal.address.p0(ptr @.ic)\n  %site = getelementptr \[24 x i8], ptr %base,"
    )
    [true, false].each ->(enabled)
      cfg = CinderOptConfig.new(3)
      expect(cfg.bind_target("arm64", false)).to eq(true)
      cfg.disable_pass("licm") if !enabled
      text = cinder_compile_ll_a64(ir, true, cfg, true).text
      # add x28, x28, #96 in the prologue, sub x3, x28, #96 at exit.
      expect(cinder_spec_has_insn?(text, 0x9101839C)).to eq(enabled)
      expect(cinder_spec_has_insn?(text, 0xD1018383)).to eq(enabled)
      expect(cinder_spec_has_insn?(text, 0xC8DFFDCB)).to eq(true)
      with_tls = cinder_compile_ll_a64(explicit, true, cfg, true).text
      expect(cinder_spec_has_insn?(with_tls, 0x9101839C)).to eq(enabled)
      expect(cinder_spec_has_insn?(with_tls, 0xD1018383)).to eq(enabled)
      expect(cinder_spec_has_insn?(with_tls, 0xC8DFFDCB)).to eq(true)
    cfg = CinderOptConfig.new(3)
    text = cinder_compile_ll_a64(dynamic, true, cfg, true).text
    expect(cinder_spec_has_insn?(text, 0x9101839C)).to eq(false)

  it "drops only the mask completely overwritten by a high-halfword tag" ->
    ir = <<~LLVM
      define i64 @box(i64 %x) {
      entry:
        %payload = and i64 %x, 281474976710655
        %tagged = or i64 %payload, u0xfffa000000000000
        ret i64 %tagged
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    text = cinder_compile_ll_a64(ir, true, cfg).text
    expect(cinder_spec_has_insn?(text, 0xF2FFFF40, 0xFFFFFFE0)).to eq(true)
    expect(cinder_spec_has_insn?(text, 0xD340BC00, 0xFFFFFC00)).to eq(false)
    ptr = ir.gsub("281474976710655", "281474976710640")
    text = cinder_compile_ll_a64(ptr, true, cfg).text
    # A pointer box still clears the low four bits.
    expect(cinder_spec_has_insn?(text, 0x927CAC00, 0xFFFFFC00)).to eq(true)

  it "stores immediate string bytes without requiring a slab and keeps growth available" ->
    ir = <<~LLVM
      declare i64 @w_strbuf_append(i64, i64)
      define i64 @append(i64 %buf, i64 %other) {
      entry:
        %ret = call i64 @w_strbuf_append(i64 %buf, i64 u0xfff9000000000612)
        ret i64 %ret
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    one = "u0xfff9000000000612"
    five = "u0xfff906564636261a"
    [one, five, "u0xfff9000000000613", "%other"].each ->(operand)
      obj = cinder_compile_ll_a64(ir.gsub(one, operand), true, cfg)
      expect(obj.text_rel_sym.include?("_w_strbuf_append")).to eq(true)
      # strh w7, [x3] for one byte plus NUL or [x3, #4] for the fifth.
      expect(cinder_spec_has_insn?(obj.text, 0x79000067)).to eq(operand == one)
      expect(cinder_spec_has_insn?(obj.text, 0x79000867)).to eq(operand == five)

  it "carries a literal buffer header across a loop with a late preheader only when invariant" ->
    ir = <<~LLVM
      declare i64 @w_strbuf_append(i64, i64)
      declare void @observe(i64)
      declare i64 @finish(i64, i64, i64, i64, i64)
      define i64 @write(i64 %buf, i64 %other, i64 %n, i64 %x, i64 %y, i1 %go) {
      entry:
        br i1 %go, label %pre, label %exit
      loop:
        %i = phi i64 [ 0, %pre ], [ %next, %body ]
        %more = icmp slt i64 %i, %n
        br i1 %more, label %body, label %exit
      body:
        %a = call i64 @w_strbuf_append(i64 %buf, i64 u0xfff9000000000612)
        %b = call i64 @w_strbuf_append(i64 %buf, i64 u0xfff9000000000622)
        %next = add i64 %i, 1
        br label %loop
      pre:
        call void @observe(i64 %buf)
        br label %loop
      exit:
        %v = call i64 @finish(i64 %x, i64 %x, i64 %y, i64 %y, i64 %buf)
        ret i64 %v
      }
    LLVM
    other = ir.gsub("i64 %buf, i64 u0xfff9000000000622", "i64 %other, i64 u0xfff9000000000622")
    effect = ir.gsub("%b = call", "call void @observe(i64 %buf)\n  %b = call")
    variant = ir.gsub("%a = call", "%odd = trunc i64 %i to i1\n  %pick = select i1 %odd, i64 %buf, i64 %other\n  %a = call")
    variant = variant.gsub("append(i64 %buf", "append(i64 %pick")
    [ir, other, effect, variant].each ->(input)
      cfg = CinderOptConfig.new(3)
      text = cinder_compile_ll_a64(input, true, cfg, true).text
      # ldp xSize, xCap, [x2, #16] after a cold append, or the usual
      # per-append ldr x4, [x2, #16] when the header may have changed.
      expect(cinder_spec_has_insn?(text, 0xA9410040, 0xFFFF83E0)).to eq(input == ir)
      expect(cinder_spec_has_insn?(text, 0xF9400844)).to eq(input != ir)

  it "uses spare preserved registers for costly loop constants only with LICM" ->
    ir = <<~LLVM
      define i64 @step(i64 %start, i64 %n) {
      entry:
        br label %loop
      loop:
        %x = phi i64 [ %start, %entry ], [ %next, %loop ]
        %i = phi i64 [ 0, %entry ], [ %j, %loop ]
        %p = mul i64 %x, 1664525
        %sum = add i64 %p, 1013904223
        %next = and i64 %sum, 2147483647
        %j = add i64 %i, 1
        %again = icmp slt i64 %j, %n
        br i1 %again, label %loop, label %exit
      exit:
        ret i64 %next
      }
    LLVM
    [true, false].each ->(enabled)
      cfg = CinderOptConfig.new(3)
      cfg.disable_pass("licm") if !enabled
      text = cinder_compile_ll_a64(ir, true, cfg).text
      # Check the register fields of MADD itself. A remaining MOV in the
      # loop would put the multiplier in x10 or the addend in x11.
      found = false
      off = 0
      while off + 4 <= text.len
        word = text.read_u32_le(off)
        if (word & 0xFFE08000) == 0x9B000000 && ((word >> 10) & 31) != 31
          m = (word >> 16) & 31
          a = (word >> 10) & 31
          expect(m >= 19 && m <= 28).to eq(enabled)
          expect(a >= 19 && a <= 28).to eq(enabled)
          found = true
        off += 4
      expect(found).to eq(true)

  it "recognizes only literal boxed-array read names on native one-argument calls" ->
    ir = <<~LLVM
      declare i64 @w_method_call_cached_1_any(i64, i64, i64, ptr)
      define i64 @read(i64 %recv, i64 %index, i64 %name, ptr %cache) {
      entry:
        %r = call i64 @w_method_call_cached_1_any(i64 %recv, i64 %name, i64 %index, ptr %cache)
        ret i64 %r
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    # SSO strings and symbols for [] and get, a different name, a
    # non-SSO value with the same low bits, and a dynamic method name.
    keys = [0xFFF9_0000_0005_D5B4, 0xFFF9_0000_0005_D5B5, 0xFFF9_0000_0746_5676, 0xFFF9_0000_0746_5677,
            0xFFF9_0000_0746_5674, 0x0005_D5B4, nil]
    i = 0
    while i < keys.size()
      key = keys[i]
      method = key == nil ? "%name" : ll_wrap_i64(key).to_s()
      input = ir.gsub("%name, i64 %index", method + ", i64 %index")
      obj = cinder_compile_ll_a64(input, true, cfg, true)
      expect(obj.text_rel_sym.include?("_w_method_call_cached_1_any")).to eq(true)
      expect(cinder_spec_has_insn?(obj.text, 0xF86A7980)).to eq(i < 4)
      plain = cinder_compile_ll_a64(input, true, cfg)
      expect(cinder_spec_has_insn?(plain.text, 0xF86A7980)).to eq(false)
      i += 1

  it "shares the ARM64 Lehmer helper only for live native BigInt GCD calls" ->
    ir = <<~LLVM
      declare i64 @w_bigint_gcd(i64, i64)
      define i64 @tail(i64 %a, i64 %b) {
      entry:
        %g = call i64 @w_bigint_gcd(i64 %a, i64 %b)
        ret i64 %g
      }
      define i64 @normal(i64 %a, i64 %b) {
      entry:
        %g = call i64 @w_bigint_gcd(i64 %a, i64 %b)
        %r = add i64 %g, 1
        ret i64 %r
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    name = "_" + LLA64_GCD_NAME
    expect(cinder_ll_needs_rt_hot_lto?(ir)).to eq(true)
    native = cinder_compile_ll_a64(ir, true, cfg, true)
    calls = 0
    slow = 0
    native.text_rel_sym.each ->(sym)
      calls += 1 if sym == name
      slow += 1 if sym == "_w_bigint_gcd"
    expect(calls).to eq(2)
    expect(slow).to eq(1)
    plain = cinder_compile_ll_a64(ir, true, cfg)
    expect(plain.text_rel_sym.include?(name)).to eq(false)
    decl = "declare i64 @w_bigint_gcd(i64, i64)"
    body = "define i64 @w_bigint_gcd(i64 %a, i64 %b) {\nentry:\n  ret i64 %a\n}"
    local = ir.gsub(decl, body)
    alias_ir = ir.gsub(decl, "@w_bigint_gcd = alias i64 (i64, i64), ptr @local") + body.gsub("@w_bigint_gcd", "@local") + "\n"
    collision = ir + body.gsub("@w_bigint_gcd", "@" + LLA64_GCD_NAME) + "\n"
    mismatch = ir.gsub("i64 %b", "ptr %b").gsub("(i64, i64)", "(i64, ptr)")
    [local, alias_ir, collision, mismatch, decl + "\n"].each ->(input)
      obj = cinder_compile_ll_a64(input, true, cfg, true)
      expect(obj.text_rel_sym.include?(name)).to eq(false)

  it "uses the private GCD only inside the runtime and preserves its fallback" ->
    ir = <<~LLVM
      define internal i64 @impl(i64 %a, i64 %b) noinline {
      entry:
        %d = sub i64 %a, %b
        ret i64 %d
      }
      define i64 @bigint_gcd_any(i64 %x, i64 %y) {
      entry:
        %g = tail call i64 @impl(i64 %x, i64 %y)
        ret i64 %g
      }
      define i64 @use_gcd(i64 %x, i64 %y) {
      entry:
        %g = call i64 @impl(i64 %x, i64 %y)
        %r = add i64 %g, 1
        ret i64 %r
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    name = "_" + LLA64_GCD_NAME
    native = cinder_compile_ll_a64(ir, true, cfg, false, true)
    fast = 0
    slow = 0
    native.text_rel_sym.each ->(sym)
      fast += 1 if sym == name
      slow += 1 if sym == "_impl"
    expect(fast).to eq(1)
    # The runtime export shares the private entry at O3. Only the
    # helper's fallback needs a relocation back to the original body.
    expect(slow).to eq(1)
    body = native.sym_map["_impl"]
    wrapper = native.sym_map["_bigint_gcd_any"]
    expect(body != nil && wrapper != nil).to eq(true)
    expect(native.sym_off[wrapper]).to eq(native.sym_off[body])
    expect(native.text_rel_sym.include?("_w_bigint_gcd")).to eq(false)
    plain = cinder_compile_ll_a64(ir, true, cfg, true)
    expect(plain.text_rel_sym.include?(name)).to eq(false)
    public_body = ir.gsub("define internal", "define")
    reversed = ir.gsub("tail call i64 @impl(i64 %x, i64 %y)", "tail call i64 @impl(i64 %y, i64 %x)")
    collision = ir + "declare i64 @" + LLA64_GCD_NAME + "(i64, i64)\n"
    missing = ir.gsub("bigint_gcd_any", "something_else")
    [public_body, reversed, collision, missing].each ->(input)
      obj = cinder_compile_ll_a64(input, true, cfg, false, true)
      expect(obj.text_rel_sym.include?(name)).to eq(false)

  it "keeps integer hash probes on native ARM64 loop calls with an ordinary two-word ABI" ->
    ir = <<~LLVM
      declare i64 @w_index_raw_i64(i64, i64)
      define i64 @probe(i64 %h, i64 %k, i64 %n) {
      entry:
        br label %head
      head:
        %i = phi i64 [ 0, %entry ], [ %next, %body ]
        %sum = phi i64 [ 0, %entry ], [ %acc, %body ]
        %more = icmp slt i64 %i, %n
        br i1 %more, label %body, label %exit
      body:
        %value = call i64 @w_index_raw_i64(i64 %h, i64 %k)
        %acc = add i64 %sum, %value
        %next = add i64 %i, 1
        br label %head
      exit:
        ret i64 %sum
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    cfg.lto_mode = :full
    obj = cinder_compile_ll_a64(ir, true, cfg, true)
    # eor x11, x1, x1, lsr #30 starts the mixer. The table stores
    # signed 32-bit indices, including a distinct deleted sentinel.
    expect(cinder_spec_has_insn?(obj.text, 0xCA41782B)).to eq(true)
    expect(cinder_spec_has_insn?(obj.text, 0xB8AB79F0)).to eq(true)
    expect(obj.text_rel_sym.include?("_w_index_raw_i64")).to eq(true)
    # A tagged loop key permits the stride, direct and grouped versions.
    # Check the directory load and the byte-indexed NEON group access.
    key = "%x = add i64 %k, %i\n  %bits = and i64 %x, 281474976710655\n  %tag = or i64 %bits, -1688849860263936\n  "
    tagged = ir.gsub("%value = call", key + "%value = call").gsub("i64 %h, i64 %k)", "i64 %h, i64 %tag)")
    probe_cfg = CinderOptConfig.new(3)
    probe_cfg.lto_mode = :full
    probe_cfg.mcpu = "apple-m3"
    expect(probe_cfg.bind_target("arm64", false)).to eq(true)
    fast = cinder_compile_ll_a64(tagged, true, probe_cfg, true)
    expect(cinder_spec_has_insn?(fast.text, 0x78B179D1)).to eq(true)
    # ldrb w12, [x13, #11] reads the verified shift outside the loop.
    expect(cinder_spec_has_insn?(fast.text, 0x39402DAC)).to eq(true)
    # CMN x17, #2 sends only the ambiguous bucket to the SIMD probe.
    expect(cinder_spec_has_insn?(fast.text, 0xB1000A3F)).to eq(true)
    # The paired loop uses two slices of one product and reads a
    # signed halfword from each directory before comparing full keys.
    expect(cinder_spec_has_insn?(fast.text, 0x8A508111)).to eq(true)
    expect(cinder_spec_has_insn?(fast.text, 0x8A50C510)).to eq(true)
    expect(cinder_spec_has_insn?(fast.text, 0x78B179F1)).to eq(true)
    expect(cinder_spec_has_insn?(fast.text, 0x78B07970)).to eq(true)
    expect(cinder_spec_has_insn?(obj.text, 0x39402DAC)).to eq(false)
    expect(cinder_spec_has_insn?(fast.text, 0x3CF16960)).to eq(true)
    expect(cinder_spec_has_insn?(obj.text, 0x78B179D1)).to eq(false)
    probe_cfg.disable_pass("simd")
    scalar = cinder_compile_ll_a64(tagged, true, probe_cfg, true)
    expect(cinder_spec_has_insn?(scalar.text, 0x3CF16960)).to eq(false)
    expect(cinder_spec_has_insn?(scalar.text, 0x39402DAC)).to eq(true)
    expect(cinder_spec_has_insn?(scalar.text, 0xB1000A3F)).to eq(false)
    expect(cinder_spec_has_insn?(scalar.text, 0x78B07970)).to eq(false)
    plain = cinder_compile_ll_a64(ir, true, cfg)
    expect(cinder_spec_has_insn?(plain.text, 0xCA41782B)).to eq(false)
    decl = "declare i64 @w_index_raw_i64(i64, i64)"
    impl = "define i64 @w_index_raw_i64(i64 %a, i64 %b) {\nentry:\n  ret i64 %b\n}\n"
    local = ir.gsub(decl, impl)
    alias_ir = ir.gsub(decl, "@w_index_raw_i64 = alias i64 (i64, i64), ptr @local") + impl.gsub("@w_index_raw_i64", "@local")
    expect(obj.text_rel_sym.include?("___hash_get_slow")).to eq(false)
    imports = "declare i64 @__hash_get_slow(i64, i64)\ndeclare i64 @w_to_i64(i64)\n"
    full = cinder_compile_ll_a64(imports + ir, true, cfg, true)
    expect(full.text_rel_sym.include?("___hash_get_slow")).to eq(true)
    expect(full.text_rel_sym.include?("_w_to_i64")).to eq(true)
    shadow = imports.gsub("declare i64 @__hash_get_slow(i64, i64)", impl.gsub("@w_index_raw_i64", "@__hash_get_slow"))
    private_get = cinder_compile_ll_a64(shadow + ir, true, cfg, true)
    expect(private_get.text_rel_sym.include?("___hash_get_slow")).to eq(false)
    asm = "module asm \"_w_index_raw_i64:\"\n" + ir
    wrong = ir.gsub("i64 %k", "ptr %k").gsub("(i64, i64)", "(i64, ptr)")
    once = decl + "\ndefine i64 @once(i64 %h, i64 %k) {\nentry:\n  %v = call i64 @w_index_raw_i64(i64 %h, i64 %k)\n  %r = add i64 %v, 1\n  ret i64 %r\n}\n"
    [local, alias_ir, wrong, once, asm].each ->(input)
      other = cinder_compile_ll_a64(input, true, cfg, true)
      expect(cinder_spec_has_insn?(other.text, 0xCA41782B)).to eq(false)

  it "keeps local methods and aliases out of ARM64 runtime lowering" ->
    ir = <<~LLVM
      declare i64 @w_method_call_cached_0(i64, i64, ptr)
      declare i64 @w_fast_idx_get(i64, i64, ptr)
      define i64 @local(i64 %a, i64 %i, ptr %cache) {
      entry:
        ret i64 %i
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    local = ir.gsub("declare i64 @w_method_call_cached_0(i64, i64, ptr)", "").gsub("@local", "@w_method_call_cached_0")
    alias_ir = ir.gsub("declare i64 @w_fast_idx_get(i64, i64, ptr)", "@w_fast_idx_get = alias i64 (i64, i64, ptr), ptr @local")
    [ir, local, alias_ir].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      calls = lla64_native_calls(LLInlineContext.new(input, src, info, cfg))
      expect(calls[info.sym_to_id["w_method_call_cached_0"]]).to eq(input == local ? nil : 0)
      expect(calls[info.sym_to_id["w_fast_idx_get"]]).to eq(input == alias_ir ? nil : :index)

  it "inlines method caches with a null fallback and revalidates published keys" ->
    hot = cinder_runtime_hot_lto_ir()
    ["0", "1", "1_any", "2", "2_any"].each ->(suffix)
      args = "i64 %recv, i64 7"
      args += ", i64 8" if suffix != "0"
      args += ", i64 9" if suffix.starts_with?("2")
      call = "  %r = call i64 @w_method_call_cached_" + suffix + "(" + args + ", ptr "
      ir = "define i64 @cached(i64 %recv, ptr %cache) {\nentry:\n" + call + "%cache)\n  ret i64 %r\n}\n"
      ir += "define i64 @uncached(i64 %recv) {\nentry:\n" + call + "null)\n  ret i64 %r\n}\n"
      ir += hot
      info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
      cfg = CinderOptConfig.new(3)
      ctx = LLInlineContext.new(ir, src, info, cfg)
      ll_build_ipa_summaries(ir, src, info, ctx, cfg)
      [0, 1].each ->(idx)
        fn_ir = ll_parse_function(ir, src, info, info.fn_spans[idx], false)
        ll_opt_function(fn_ir, ctx, cfg)
        loads = []
        slow = 0
        indirect = 0
        fn_ir.blocks.each ->(blk)
          blk.insts.each ->(ins)
            loads.push(ins) if ins.op == :load
            if ins.op == :call
              if ins.k0 == LLOP_SYM
                slow += 1 if info.sym_list[ins.v0].starts_with?("__mcall_")
              else
                indirect += 1
        expect(slow).to eq(1)
        if idx == 0
          expect(indirect).to eq(1)
          expect(loads.size()).to eq(5)
          expect(loads[0].ty).to eq(LLTY_I16)
          expect(loads[1].ty).to eq(LLTY_I64)
          expect(loads[2].ty).to eq(LLTY_I32)
          expect(loads[3].ty).to eq(LLTY_PTR)
          expect(loads[4].v0).to eq(loads[1].v0)
          [1, 2, 3, 4].each ->(n)
            expect(loads[n].ordering).to eq(:acquire)
        else
          expect(indirect).to eq(0)
          expect(loads.size()).to eq(0)

  it "counts box users after expanding a small loop helper" ->
    ir = <<~LLVM
      declare i64 @__w_band_fast(i64, i64)
      declare i64 @__cinder_band_raw_lhs(i64, i64)
      declare void @observe(i64)
      define i64 @caller(i64 %x, i1 %more) {
      entry:
        br label %test
      test:
        br i1 %more, label %body, label %exit
      body:
        %box = call i64 @__w_int_fast(i64 %x)
        %r = call i64 @helper(i64 %box)
        call void @observe(i64 %r)
        br label %test
      exit:
        ret i64 %x
      }
      define internal i64 @helper(i64 %v) {
      entry:
        %lo = call i64 @__w_band_fast(i64 %v, i64 -1688849860263921)
        ret i64 %lo
      }
      define internal i64 @__w_int_fast(i64 %x) alwaysinline {
      entry:
        %tagged = or i64 %x, -1688849860263936
        ret i64 %tagged
      }
    LLVM
    shared = ir.gsub("ret i64 %lo", "call void @observe(i64 %v)\n  ret i64 %lo")
    [ir, shared].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      cfg = CinderOptConfig.new(3)
      ctx = LLInlineContext.new(input, src, info, cfg)
      ll_build_ipa_summaries(input, src, info, ctx, cfg)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_inline(fn_ir, ctx, cfg)
      calls = []
      # IPA can supply a cloned parse without the parser's name maps.
      fn_ir.blocks.each ->(blk)
        blk.insts.each ->(ins)
          calls.push(info.sym_list[ins.v0]) if ins.op == :call
      expect(calls[0]).to eq(input == ir ? "__cinder_band_raw_lhs" : "__w_band_fast")
      expect(calls.size()).to eq(input == ir ? 2 : 3)

  it "specializes dynamic indexing on a loop backedge and respects local implementations" ->
    ir = <<~LLVM
      declare i64 @w_fast_idx_get(i64, i64, ptr)
      define i64 @read(i64 %a, i64 %i) {
      entry:
        %first = call i64 @w_fast_idx_get(i64 %a, i64 %i, ptr null)
        br label %head
      head:
        %done = icmp eq i64 %i, 0
        br i1 %done, label %exit, label %body
      body:
        %item = call i64 @w_fast_idx_get(i64 %a, i64 %i, ptr null)
        br label %head
      exit:
        ret i64 %first
      }
      define i64 @__cinder_loop_idx_get(i64 %a, i64 %k, ptr %ic) {
      entry:
        ret i64 %k
      }
    LLVM
    local = ir.gsub("declare i64 @w_fast_idx_get(i64, i64, ptr)", "") + "define i64 @w_fast_idx_get(i64 %a, i64 %i, ptr %ic) {\nentry:\n  ret i64 %i\n}\n"
    [ir, local].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ctx = LLInlineContext.new(input, src, info, CinderOptConfig.new(3))
      ll_specialize_loop_indexing(fn_ir, ctx)
      expect(fn_ir.blocks[0].insts[0].v0).to eq(info.sym_to_id["w_fast_idx_get"])
      expected = input == ir ? "__cinder_loop_idx_get" : "w_fast_idx_get"
      expect(fn_ir.blocks[fn_ir.blk_map["body"]].insts[0].v0).to eq(info.sym_to_id[expected])

  it "specializes only dynamic stores on original backedges with an external setter" ->
    ir = <<~LLVM
      declare i64 @w_fast_idx_set(i64, i64, i64, ptr)
      define i64 @write(i64 %a, i64 %i, i64 %v, ptr %ic) {
      entry:
        %first = call i64 @w_fast_idx_set(i64 %a, i64 %i, i64 %v, ptr %ic)
        br label %head
      head:
        %done = icmp eq i64 %i, 0
        br i1 %done, label %exit, label %body
      body:
        %fixed = call i64 @w_fast_idx_set(i64 %a, i64 0, i64 %v, ptr %ic)
        %item = call i64 @w_fast_idx_set(i64 %a, i64 %i, i64 %v, ptr %ic)
        br label %head
      exit:
        ret i64 %first
      }
    LLVM
    local = ir.gsub("declare i64 @w_fast_idx_set(i64, i64, i64, ptr)", "") + "define i64 @w_fast_idx_set(i64 %a, i64 %i, i64 %v, ptr %ic) {\nentry:\n  ret i64 %i\n}\n"
    hot = cinder_runtime_hot_lto_ir()
    [ir, local].each ->(input)
      text = input + hot
      info = ll_scan_module_and_emit_globals(text, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(text) ## i64)
      fn_ir = ll_parse_function(text, src, info, info.fn_spans[0], false)
      ctx = LLInlineContext.new(text, src, info, CinderOptConfig.new(3))
      ll_specialize_loop_indexing(fn_ir, ctx)
      body = fn_ir.blocks[fn_ir.blk_map["body"]].insts
      expect(fn_ir.blocks[0].insts[0].v0).to eq(info.sym_to_id["w_fast_idx_set"])
      expect(body[0].v0).to eq(info.sym_to_id["w_fast_idx_set"])
      expected = input == ir ? "__cinder_loop_idx_set" : "w_fast_idx_set"
      expect(body[1].v0).to eq(info.sym_to_id[expected])
      expect(body[1].extra[3][2]).to eq(fn_ir.val_map["ic"])

  it "combines a raw integer with its mask only for an adjacent, single-use box" ->
    ir = <<~LLVM
      declare i64 @__w_int_fast(i64)
      declare i64 @__w_band_fast(i64, i64)
      declare i64 @__cinder_band_raw_lhs(i64, i64)
      define i64 @masked(i64 %x, i64 %mask) {
      entry:
        %boxed = call i64 @__w_int_fast(i64 %x)
        %result = call i64 @__w_band_fast(i64 %boxed, i64 %mask)
        ret i64 %result
      }
    LLVM
    multiple = ir.gsub("ret i64 %result", "%sum = add i64 %boxed, %result\n  ret i64 %sum")
    separate = ir.gsub("%result = call", "%extra = add i64 %x, 1\n  %result = call")
    [ir, multiple, separate].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_rewrite_raw_box_lhs(fn_ir, info)
      active = input == ir
      call = fn_ir.blocks[0].insts[input == separate ? 2 : 1]
      expect(call.v0).to eq(info.sym_to_id[active ? "__cinder_band_raw_lhs" : "__w_band_fast"])
      expect(call.extra[0][2]).to eq(fn_ir.val_map[active ? "x" : "boxed"])
      expect(call.extra[1][2]).to eq(fn_ir.val_map["mask"])

  it "keeps a private PHI input live through the jump and pins shared inputs" ->
    ir = <<~LLVM
      define i64 @choose(i64 %x, i1 %c) {
      entry:
        br i1 %c, label %left, label %right
      left:
        %a = add i64 %x, 5
        br label %join
      right:
        %b = sub i64 %x, 9
        br label %join
      join:
        %u = phi i64 [ %a, %left ], [ %b, %right ]
        %v = phi i64 [ %a, %left ], [ %x, %right ]
        %r = xor i64 %u, %v
        ret i64 %r
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_assign_stack_slots(fn_ir, true)
    ids = fn_ir.val_map
    slots = fn_ir.val_slot
    expect(fn_ir.fast_slots[slots[ids["b"]]] != nil).to eq(true)
    expect(fn_ir.fast_slots[slots[ids["a"]]]).to eq(nil)
    expect(fn_ir.fast_slots[slots[ids["u"]]]).to eq(nil)
    expect(slots[ids["u"]] == slots[ids["v"]]).to eq(false)
    fn_ir.has_returns_twice = true
    ll_assign_stack_slots(fn_ir, true)
    expect(fn_ir.fast_slots[fn_ir.val_slot[ids["b"]]]).to eq(nil)

  it "reuses disjoint hot slots after inlining leaves many unused value IDs" ->
    ir = <<~LLVM
      define i64 @loops(i64 %n) {
      entry:
        br label %one
      one:
        %i = phi i64 [ 0, %entry ], [ %inc, %body ]
        %more = icmp ult i64 %i, %n
        br i1 %more, label %body, label %two
      body:
        %inc = add i64 %i, 1
        br label %one
      two:
        %j = phi i64 [ 0, %one ], [ %step, %again ]
        %test = icmp ult i64 %j, %n
        br i1 %test, label %again, label %exit
      again:
        %step = add i64 %j, 3
        br label %two
      exit:
        ret i64 %j
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    while fn_ir.n_vals < 2100
      fn_ir.alloc_anon_val(LLTY_I64)
    ids = fn_ir.val_map
    ll_assign_stack_slots(fn_ir, true)
    slots = fn_ir.val_slot
    expect(slots[ids["i"]] == slots[ids["j"]]).to eq(true)
    expect(slots[ids["i"]] == slots[ids["n"]]).to eq(false)
    fn_ir.has_returns_twice = true
    ll_assign_stack_slots(fn_ir, true)
    expect(fn_ir.val_slot[ids["i"]] == fn_ir.val_slot[ids["j"]]).to eq(false)

  it "coalesces a loop update only when the old value has no later readers" ->
    # XOR, because a sum of the counter is evaluated without a loop.
    ir = <<~LLVM
      define i64 @series(i64 %n) {
      entry:
        br label %test
      test:
        %i = phi i64 [ 0, %entry ], [ %next, %body ]
        %total = phi i64 [ 0, %entry ], [ %sum, %body ]
        %more = icmp ult i64 %i, %n
        br i1 %more, label %body, label %done
      body:
        %next = add i64 %i, 1
        %sum = xor i64 %total, %i
        br label %test
      done:
        ret i64 %total
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_assign_stack_slots(fn_ir, true)
    ids = fn_ir.val_map
    slots = fn_ir.val_slot
    expect(slots[ids["i"]] == slots[ids["next"]]).to eq(false)
    expect(slots[ids["total"]] == slots[ids["sum"]]).to eq(true)
    # Keep the loop under test. Series reduction replaces it entirely.
    cfg = CinderOptConfig.new(3)
    cfg.disable_pass("strength-reduce")
    obj = cinder_compile_ll_a64(ir, true, cfg)
    # Conditional branch with a negative displacement back to the body.
    expect(cinder_spec_has_insn?(obj.text, 0x54800000, 0xFF800010)).to eq(true)

  it "combines a masked product only when all retained bits survive and the sum is private" ->
    ir = <<~LLVM
      define i64 @mix(i64 %x, i64 %y, i64 %z) {
      entry:
        %product = mul i64 %x, %y
        %part = and i64 %product, 4294967295
        %sum = add i64 %part, %z
        %result = and i64 %sum, 2147483647
        ret i64 %result
      }
    LLVM
    narrow = ir.gsub("4294967295", "65535")
    shared = ir.gsub("ret i64 %result", "%extra = xor i64 %result, %sum\n  ret i64 %extra")
    [ir, narrow, shared].each ->(input)
      obj = cinder_compile_ll_a64(input, true, CinderOptConfig.new(3))
      # MUL has the MADD encoding with xzr as accumulator. A fused
      # operation has a real third operand.
      found = false
      off = 0
      while off + 4 <= obj.text.len
        word = obj.text.read_u32_le(off)
        if (word & 0xFFE08000) == 0x9B000000 && (word & 0x7C00) != 0x7C00
          found = true
        off += 4
      expect(found).to eq(input == ir)

  it "shares element addresses only within a block and for identical scaled bases" ->
    ir = <<~LLVM
      define i64 @neighbors(ptr %a, ptr %b, i64 %i, i64 %j) {
      entry:
        %index = add i64 %i, %j
        %p = getelementptr i64, ptr %a, i64 %index
        %x = load i64, ptr %p, align 8
        %next = add i64 %i, -2
        %other = add i64 %j, %next
        %q = getelementptr i64, ptr %a, i64 %other
        %y = load i64, ptr %q, align 8
        %s = add i64 %x, %y
        ret i64 %s
      }
    LLVM
    base = ir.gsub("ptr %a, i64 %other", "ptr %b, i64 %other")
    scale = ir.gsub("%q = getelementptr i64", "%q = getelementptr i32")
    index = ir.gsub("%j, %next", "%i, %next")
    block = ir.gsub("%next =", "br label %more\nmore:\n  %next =")
    [ir, base, scale, index, block].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_gvn(fn_ir, true)
      geps = []
      fn_ir.blocks.each ->(blk)
        blk.insts.each ->(ins)
          geps.push(ins) if ins.op == :gep
      expect(geps.size()).to eq(2)
      if input == ir
        expect(geps[1].extra).to eq(nil)
        expect(geps[1].v0).to eq(geps[0].dst)
        expect(geps[1].v1).to eq(-16)
      else
        expect(geps[1].extra != nil).to eq(true)

  it "forwards scalar loads only across proven disjoint byte ranges" ->
    ir = <<~LLVM
      define i64 @read_twice(ptr %p, ptr %other, i64 %n) {
      entry:
        %q = getelementptr i8, ptr %p, i64 8
        %x = load i64, ptr %p, align 1
        store i32 3, ptr %q, align 1
        %y = load i64, ptr %p, align 1
        %sum = add i64 %x, %y
        ret i64 %sum
      }
    LLVM
    before = ir.gsub("i64 8", "i64 -4")
    left = ir.gsub("i64 8", "i64 -3")
    right = ir.gsub("i64 8", "i64 7")
    unknown = ir.gsub("ptr %p, i64 8", "ptr %other, i64 8")
    indexed = ir.gsub("i64 8", "i64 %n")
    volatile_ir = ir.gsub("store i32", "store volatile i32")
    fence = ir.gsub("%y = load", "fence acquire\n  %y = load")
    [ir, before, left, right, unknown, indexed, volatile_ir, fence].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_gvn(fn_ir, true)
      loads = 0
      fn_ir.blocks[0].insts.each ->(ins)
        loads += 1 if ins.op == :load
      expect(loads).to eq(input == ir || input == before ? 1 : 2)

  it "keeps returned words and final FP arguments in scratch registers only until the next clobber" ->
    ir = <<~LLVM
      declare i64 @step_word(i64)
      declare i64 @consume(i64, double)
      define i64 @chain(i64 %n, double %x) {
      entry:
        %keep = call i64 @step_word(i64 %n)
        %across = fadd double %x, 1.0
        %tmp = call i64 @step_word(i64 %keep)
        %arg = fadd double %across, %x
        %out = call i64 @consume(i64 %tmp, double %arg)
        %sum = add i64 %out, %keep
        ret i64 %sum
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_assign_stack_slots(fn_ir)
    fc = LLA64FuncCompiler.new(fn_ir, info, true, CinderOptConfig.new(3))
    fc.compute_layout()
    ids = fn_ir.val_map
    slots = fn_ir.val_slot
    ["keep", "tmp", "out"].each ->(name)
      reg = fc.slot_reg_g[slots[ids[name]]]
      expect([R_X8, R_X13, R_X14, R_X15].include?(reg)).to eq(name != "keep")
    ["across", "arg"].each ->(name)
      reg = fc.slot_reg_f[slots[ids[name]]]
      expect(reg != nil && reg >= R_D17 && reg <= R_D31).to eq(name == "arg")

  it "places an early-numbered ARM64 latch between the loop body and the exit" ->
    ir = <<~LLVM
      define i64 @find_byte(ptr %p, i64 %n, i8 %target) {
      entry:
        br label %header
      header:
        %i = phi i64 [ 0, %entry ], [ %next, %latch ]
        %end = icmp uge i64 %i, %n
        br i1 %end, label %done, label %body
      body:
        %q = getelementptr i8, ptr %p, i64 %i
        %byte = load i8, ptr %q, align 1
        %hit = icmp eq i8 %byte, %target
        br i1 %hit, label %done, label %latch
      latch:
        %next = add i64 %i, 1
        br label %header
      done:
        ret i64 %i
      }
    LLVM
    reversed = ir.gsub("icmp uge", "icmp ult").gsub("label %done, label %body", "label %body, label %done")
    [ir, reversed].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_assign_stack_slots(fn_ir)
      fc = LLA64FuncCompiler.new(fn_ir, info, true, CinderOptConfig.new(3))
      order = fc.loop_layout()
      ids = fn_ir.blk_map
      expect(order[2]).to eq(ids["body"])
      expect(order[3]).to eq(ids["latch"])
      expect(order[4]).to eq(ids["done"])

  it "places forward successors together without changing PHI edge identities" ->
    ir = <<~LLVM
      define i64 @forward_value(i64 %x) {
      entry:
        %small = icmp ult i64 %x, 19
        br i1 %small, label %left, label %other
      left:
        %a = mul i64 %x, 13
        br label %join
      other:
        %b = sub i64 53, %x
        br label %tail
      join:
        %v = phi i64 [ %a, %left ], [ %c, %tail ]
        %result = add i64 %v, 11
        br label %exit
      tail:
        %c = xor i64 %b, 57
        br label %join
      exit:
        ret i64 %result
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_assign_stack_slots(fn_ir)
    fc = LLA64FuncCompiler.new(fn_ir, info, true, CinderOptConfig.new(3))
    ids = fn_ir.blk_map
    order = fc.forward_layout()
    expect(order.slice(0, 6)).to eq([0, ids["left"], ids["join"], ids["exit"], ids["other"], ids["tail"]])
    phi = fn_ir.blocks[ids["join"]].phis[0]
    expect(phi.extra[0][0]).to eq(ids["left"])
    expect(phi.extra[1][0]).to eq(ids["tail"])

  it "forwards a single-use scalar between adjacent calls in the ARM64 ABI register" ->
    ir = <<~LLVM
      declare i64 @step_word(i64)
      define i64 @twice(i64 %n) {
      entry:
        %first = call i64 @step_word(i64 %n)
        %out = call i64 @step_word(i64 %first)
        ret i64 %out
      }
    LLVM
    reuse = ir.gsub("ret i64 %out", "%sum = add i64 %first, %out\n  ret i64 %sum")
    [ir, reuse].each ->(input)
      obj = cinder_compile_ll_a64(input, true, CinderOptConfig.new(3))
      # No moves between the two branch-and-link instructions.
      offsets = obj.text_rel_off
      expect(offsets.size()).to eq(2)
      expect((offsets[1] - offsets[0]).abs() == 4).to eq(input == ir)

  it "separates call-crossing FP intervals from local values and instruction intrinsics" ->
    ir = <<~LLVM
      declare void @touch()
      define double @twice(double %x, double %y) {
      entry:
        %sum = fadd double %x, %y
        %twice = fmul double %sum, %sum
        ret double %twice
      }
    LLVM
    call = ir.gsub("%twice =", "call void @touch()\n  %twice =")
    reuse = ir.gsub("ret double %twice", "%diff = fsub double %x, %y\n  call void @touch()\n  %out = fadd double %twice, %diff\n  ret double %out")
    fused = "declare double @llvm.fma.f64(double, double, double)\n" + ir.gsub("fmul double %sum, %sum", "call double @llvm.fma.f64(double %sum, double %x, double %y)")
    immediate = ir.gsub("fadd double %x, %y", "fadd double 1.0, %y")
    [ir, call, reuse, fused, immediate].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_assign_stack_slots(fn_ir)
      fc = LLA64FuncCompiler.new(fn_ir, info, true, CinderOptConfig.new(3))
      fc.compute_layout()
      slot = fn_ir.val_slot[fn_ir.blocks[0].insts[0].dst]
      reg = fc.slot_reg_f[slot]
      expect(reg != nil && reg >= R_D17 && reg <= R_D31).to eq(input != call)
      if input == reuse
        [1, 2].each ->(idx)
          other = fn_ir.val_slot[fn_ir.blocks[0].insts[idx].dst]
          expect(other != slot).to eq(true)
          saved = fc.slot_reg_f[other]
          expect(saved == nil || (saved >= R_D8 && saved <= R_D15)).to eq(true)
      if input == ir
        expect(fc.slot_reg_f[fn_ir.val_slot[0]]).to eq(R_D0)
      elsif input == fused || input == immediate
        param = fc.slot_reg_f[fn_ir.val_slot[0]]
        expect(param != nil && param >= R_D25 && param <= R_D31).to eq(true)

  it "shortens only unobserved intermediate fills with an invariant store range" ->
    ir = <<~LLVM
      define i64 @repeat_fill(ptr %dst, ptr %src, i64 %offset, i64 %start) {
      entry:
        br label %rounds
      rounds:
        %r = phi i64 [ 0, %entry ], [ %next, %finish ]
        %sum = phi i64 [ 7, %entry ], [ %total, %finish ]
        %again = icmp ult i64 %r, 12
        br i1 %again, label %fill, label %done
      fill:
        %i = phi i64 [ 0, %rounds ], [ %inc, %body ]
        %go = icmp slt i64 %i, 24
        br i1 %go, label %body, label %finish
      body:
        %scaled = mul i64 %i, 71
        %value = xor i64 %scaled, %r
        %pos = add i64 %offset, %i
        %slot = getelementptr i64, ptr %dst, i64 %pos
        store i64 %value, ptr %slot, align 8
        %inc = add i64 %i, 1
        br label %fill
      finish:
        %at = add i64 %start, %r
        %q = getelementptr i64, ptr %src, i64 %at
        %part = load i64, ptr %q, align 8
        %total = add i64 %sum, %part
        %next = add i64 %r, 1
        br label %rounds
      done:
        ret i64 %sum
      }
    LLVM
    varying = ir.gsub("add i64 %offset, %i", "add i64 %r, %i")
    guarded = ir.gsub("store i64", "store volatile i64")
    extra = ir.gsub("%total = add i64 %sum, %part", "%second = load i64, ptr %dst, align 8\n  %total = add i64 %second, %part")
    live = ir.gsub("%total = add i64 %sum", "%total = add i64 %i")
    header = ir.gsub("repeat_fill(ptr %dst,", "repeat_fill(ptr %header,").gsub("label %fill, label %done", "label %setup, label %done")
    header = header.gsub("fill:\n", "setup:\n  %dst = load ptr, ptr %header, align 8, !tbaa !31416\n  br label %fill\nfill:\n")
    header = header.gsub("0, %rounds", "0, %setup").gsub("ptr %slot, align 8", "ptr %slot, align 8, !tbaa !31417") + LL_WARRAY_TBAA
    unproven = header.gsub(", !tbaa !31417", "")
    cfg = CinderOptConfig.new(3)
    [ir, header, unproven, varying, guarded, extra, live].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      size = fn_ir.blocks.size()
      ll_late_array_loops(fn_ir, cfg, info)
      expected = input == ir ? 2 : (input == header ? 1 : 0)
      expect(fn_ir.blocks.size()).to eq(size + expected)
      if expected > 0
        setup = fn_ir.blocks[fn_ir.blocks[fn_ir.blk_map["rounds"]].insts[1].v1]
        jump = setup.insts[setup.insts.size() - 1]
        expect(jump.op).to eq(:cond_br)
        expect(jump.v2).to eq(fn_ir.blk_map["fill"])
        expect(fn_ir.blocks[jump.v1].insts[0].op).to eq(:mul)

  it "hoists invariant header loads only when all paths preserve the bytes" ->
    ir = <<~LLVM
      declare void @mutate()
      define i64 @probe(ptr %p, ptr %q, i64 %n) {
      entry:
        %field = getelementptr i8, ptr %p, i64 8
        br label %header
      header:
        %i = phi i64 [ 0, %entry ], [ %next, %write ]
        %v = load i64, ptr %p, align 1
        %more = icmp ult i64 %i, %n
        br i1 %more, label %write, label %leave
      write:
        store i32 1, ptr %field, align 1
        %next = add i64 %i, 1
        br label %header
      leave:
        ret i64 %v
      }
    LLVM
    before = ir.gsub("i64 8", "i64 -4")
    partial = ir.gsub("i64 8", "i64 7")
    under = ir.gsub("i64 8", "i64 -3")
    aliasing = ir.gsub("ptr %field", "ptr %q")
    marked = aliasing.gsub("ptr %p, align 1", "ptr %p, align 1, !tbaa !31416").gsub("ptr %q, align 1", "ptr %q, align 1, !tbaa !31417")
    good = marked + LL_WARRAY_TBAA
    unknown = good.gsub(", !tbaa !31416", "")
    guarded = ir.gsub("store i32", "store volatile i32")
    ordered = ir.gsub("%v = load i64, ptr %p, align 1", "%v = load atomic i64, ptr %p acquire, align 8")
    barrier = ir.gsub("write:\n", "write:\n  fence acquire\n")
    call = ir.gsub("write:\n", "write:\n  call void @mutate()\n")
    [ir, before, partial, under, aliasing, marked, good, unknown, guarded, ordered, barrier, call].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_licm(fn_ir, info)
      moved = input == ir || input == before || input == good
      loads = 0
      fn_ir.blocks[moved ? 0 : fn_ir.blk_map["header"]].insts.each ->(ins)
        loads += 1 if ins.op == :load
      expect(loads).to eq(1)

  it "guards mandatory array reads, handles late preheaders and rejects clobbers" ->
    ir = <<~LLVM
      declare void @touch()
      define i64 @visit(ptr %array, ptr %out, i64 %n) {
      entry:
        br label %setup
      head:
        %i = phi i64 [ 2, %setup ], [ %next, %latch ]
        %more = icmp slt i64 %i, %n
        br i1 %more, label %body, label %done
      body:
        %field = getelementptr i8, ptr %array, i64 16
        %buf = load ptr, ptr %field, align 8, !tbaa !31416
        %first = getelementptr i8, ptr %array, i64 4
        %raw = load i32, ptr %first, align 4, !tbaa !31416
        %start = sext i32 %raw to i64
        %pos = add i64 %start, %i
        %p = getelementptr i8, ptr %buf, i64 %pos
        %v = load i8, ptr %p, align 1, !tbaa !31417
        %zero = icmp eq i8 %v, 0
        br i1 %zero, label %write, label %latch
      write:
        store i8 1, ptr %out, align 1, !tbaa !31417
        br label %latch
      latch:
        %next = add i64 %i, 1
        br label %head
      done:
        ret i64 %i
      setup:
        br label %head
      }
    LLVM
    good = ir + LL_WARRAY_TBAA
    aliasing = good.gsub("ptr %out, align 1, !tbaa !31417", "ptr %out, align 1")
    call = good.gsub("write:\n", "write:\n  call void @touch()\n")
    ordered = good.gsub("load i32", "load volatile i32")
    bypass = good.gsub("body:\n", "body:\n  br i1 %more, label %conditional, label %latch\nconditional:\n")
    [good, aliasing, call, ordered, bypass, ir].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      f = ll_parse_function(input, src, info, info.fn_spans[0], false)
      nblocks = f.blocks.size()
      ll_pass_licm(f, info)
      pre = f.blocks[f.blk_map["setup"]]
      term = pre.insts[pre.insts.size() - 1]
      if input == good
        expect(term.op).to eq(:cond_br)
        compare = pre.insts[pre.insts.size() - 2]
        expect(compare.k0).to eq(LLOP_IMM)
        expect(compare.v0).to eq(2)
        expect(f.blocks[term.v1].insts[0].op).to eq(:load)
        join = f.blocks[term.v2]
        expect(join.phis.size()).to eq(2)
        expect(join.insts[0].op).to eq(:sext)
        expect(join.insts[1].op).to eq(:gep)
        expect(f.blocks[f.blk_map["head"]].phis[0].extra[0][0]).to eq(join.id)
        f.blocks[f.blk_map["body"]].insts.each ->(ins)
          expect(ins.pred == :array_header).to eq(false)
      else
        expect(f.blocks.size()).to eq(nblocks)
        expect(term.op).to eq(:br)

  it "forwards array headers only across stores with compatible element metadata" ->
    ir = <<~LLVM
      declare void @touch()
      define i64 @headers(ptr %h, ptr %p) {
      entry:
        %a = load i64, ptr %h, align 8, !tbaa !31416
        store i64 42, ptr %p, align 8, !tbaa !31417
        %b = load i64, ptr %h, align 8, !tbaa !31416
        %sum = add i64 %a, %b
        ret i64 %sum
      }
    LLVM
    good = ir + LL_WARRAY_TBAA
    unknown = good.gsub(", !tbaa !31417", "")
    guarded = good.gsub("store i64", "store volatile i64")
    barrier = good.gsub("%b = load", "fence acquire\n  %b = load")
    call = good.gsub("%b = load", "call void @touch()\n  %b = load")
    cfg = CinderOptConfig.new(3)
    other = "define void @other(ptr %p) {\nentry:\n  store i64 1, ptr %p, !tbaa !31417\n  ret void\n}\n"
    merged = cinder_lto_merge_modules([good, "declare void @unused()\n"], false, cfg)
    conflict = cinder_lto_merge_modules([good, other], false, cfg)
    [good, merged, ir, unknown, guarded, barrier, call, conflict].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_gvn(fn_ir)
      loads = 0
      fn_ir.blocks[0].insts.each ->(ins)
        loads += 1 if ins.op == :load
      expect(loads).to eq(input == good || input == merged ? 1 : 2)

  it "folds signed offsets when every address use is an ordinary FP access" ->
    ir = <<~LLVM
      define double @replace(ptr %base, double %f) {
      entry:
        %p = getelementptr i8, ptr %base, i64 -24
        %x = load double, ptr %p, align 8
        store double %f, ptr %p, align 8
        ret double %x
      }
    LLVM
    single = ir.gsub("double", "float")
    atomic = ir.gsub("store double %f, ptr %p", "store atomic double %f, ptr %p release")
    volatile = ir.gsub("load double", "load volatile double")
    shared = ir.gsub("ret double", "store double %x, ptr %p, align 8\n  ret double")
    escaped = ir.gsub("ret double", "store ptr %p, ptr %base, align 8\n  ret double")
    far = ir.gsub("-24", "-264")
    [ir, single, atomic, volatile, shared, escaped, far].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_fold_memory(fn_ir)
      insts = fn_ir.blocks[0].insts
      if input == ir || input == single || input == shared
        expect(insts.size()).to eq(input == shared ? 4 : 3)
        if input == shared
          expect(insts[2].v1).to eq(0)
          expect(insts[2].v2).to eq(-24)
        expect(insts[0].v0).to eq(0)
        expect(insts[1].v1).to eq(0)
        expect(insts[0].v2).to eq(-24)
        expect(insts[1].v2).to eq(-24)
      else
        expect(insts[0].op).to eq(:gep)

  it "folds plain floating memory bitcasts without changing guarded or shared integer accesses" ->
    ir = <<~LLVM
      define float @bits(ptr %p, ptr %q) {
      entry:
        %x = load i32, ptr %p, align 4
        %f = bitcast i32 %x to float
        %y = bitcast float %f to i32
        store i32 %y, ptr %q, align 4
        ret float %f
      }
    LLVM
    guarded = ir.gsub("load i32", "load volatile i32").gsub("store i32 %y, ptr %q", "store atomic i32 %y, ptr %q release")
    shared = ir.gsub("ret float %f", "store i32 %x, ptr %q\n  store i32 %y, ptr %p\n  ret float %f")
    [ir, guarded, shared].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_fold_memory(fn_ir)
      insts = fn_ir.blocks[0].insts
      if input == ir
        expect(insts.size()).to eq(3)
        expect(insts[0].ty).to eq(LLTY_F32)
        expect(insts[1].ty).to eq(LLTY_F32)
        expect(insts[1].v0).to eq(insts[0].dst)
      else
        expect(insts[0].ty).to eq(LLTY_I32)
        expect(insts[1].op).to eq(:bitcast)
        expect(insts[2].op).to eq(:bitcast)

  it "uses exact scalar floating immediates and rejects rounded values" ->
    a = CinderA64.new(64)
    expect(a.try_fmov_imm?(0, 0x4010000000000000, false)).to eq(true)
    expect(a.try_fmov_imm?(1, 0x3FC0000000000000, true)).to eq(true)
    expect(a.try_fmov_imm?(2, 0x4000000000000001, false)).to eq(false)
    expect(a.try_fmov_imm?(3, 0x4040000000000000, true)).to eq(false)

  it "folds integer absolute values at their signed widths and respects poison" ->
    ir = <<~LLVM
      declare i8 @llvm.abs.i8(i8, i1 immarg)
      declare i64 @llvm.abs.i64(i64, i1 immarg)
      define i8 @magnitude() {
      entry:
        %a = call i8 @llvm.abs.i8(i8 251, i1 true)
        ret i8 %a
      }
      define i64 @minimum() {
      entry:
        %b = call i64 @llvm.abs.i64(i64 -9223372036854775808, i1 false)
        ret i64 %b
      }
      define i8 @poison() {
      entry:
        %c = call i8 @llvm.abs.i8(i8 -128, i1 true)
        ret i8 %c
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    i = 0
    while i < 3
      fn_ir = ll_parse_function(ir, src, info, info.fn_spans[i], false)
      ll_pass_const_fold(fn_ir, CinderOptConfig.new(3))
      insts = fn_ir.blocks[0].insts
      if i == 2
        expect(insts[0].op).to eq(:intrinsic)
      else
        expect(insts.size()).to eq(1)
        expect(insts[0].k0).to eq(LLOP_IMM)
        expect(insts[0].v0).to eq(i == 0 ? 5 : -9223372036854775808)
      i += 1

  it "folds constant bit counts at their declared widths, including defined zero inputs" ->
    ir = <<~LLVM
      declare i64 @llvm.cttz.i64(i64, i1 immarg)
      declare i32 @llvm.ctlz.i32(i32, i1 immarg)
      declare i64 @llvm.ctpop.i64(i64)
      declare i32 @llvm.ctpop.i32(i32)
      declare i8 @llvm.cttz.i8(i8, i1 immarg)
      define i64 @counts() {
      entry:
        %a = call i64 @llvm.cttz.i64(i64 -9223372036854775808, i1 false)
        %b = call i32 @llvm.ctlz.i32(i32 0, i1 false)
        %c = call i64 @llvm.ctpop.i64(i64 -1)
        %d = call i32 @llvm.ctpop.i32(i32 -1)
        %e = call i8 @llvm.cttz.i8(i8 0, i1 false)
        %bf = zext i32 %b to i64
        %df = zext i32 %d to i64
        %ef = zext i8 %e to i64
        %s = add i64 %a, %bf
        %t = add i64 %s, %c
        %u = add i64 %t, %df
        %v = add i64 %u, %ef
        ret i64 %v
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_pass_const_fold(fn_ir, CinderOptConfig.new(3))
    insts = fn_ir.blocks[0].insts
    expect(insts.size()).to eq(1)
    expect(insts[0].k0).to eq(LLOP_IMM)
    expect(insts[0].v0).to eq(199)

  it "uses subtraction flags and folds a single-use negation into a conditional negate" ->
    ir = <<~LLVM
      define i64 @distance(i64 %x, i64 %y) {
      entry:
        %d = sub i64 %x, %y
        %neg = sub i64 0, %d
        %lt = icmp ult i64 %x, %y
        %result = select i1 %lt, i64 %neg, i64 %d
        ret i64 %result
      }
    LLVM
    obj = cinder_compile_ll_a64(ir, true, CinderOptConfig.new(3))
    expect(cinder_spec_has_insn?(obj.text, 0xDA800400, 0xFFE00C00)).to eq(true)

  it "folds a negation after a tag test only for a single-use x and -x choice" ->
    ir = <<~LLVM
      define i64 @signed_size(i64 %tag, i64 %size) {
      entry:
        %view = and i64 %tag, 1
        %flip = icmp ne i64 %view, 0
        %negative = sub i64 0, %size
        %result = select i1 %flip, i64 %negative, i64 %size
        ret i64 %result
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    obj = cinder_compile_ll_a64(ir, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, 0xF200001F, 0xFF80001F)).to eq(true)
    # CNEG uses CSNEG with the inverse condition.
    expect(cinder_spec_has_insn?(obj.text, 0xDA800400, 0xFFE0FC00)).to eq(true)
    expect(cinder_spec_has_insn?(obj.text, 0x9A9F07E0, 0xFFFF0FE0)).to eq(false)
    reversed = ir.gsub("%flip, i64 %negative, i64 %size", "%flip, i64 %size, i64 %negative")
    obj = cinder_compile_ll_a64(reversed, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, 0xDA801400, 0xFFE0FC00)).to eq(true)
    shared = ir.gsub("ret i64 %result", "%both = xor i64 %result, %negative\n  ret i64 %both")
    unrelated = ir.gsub("sub i64 0, %size", "sub i64 0, %tag")
    offset = ir.gsub("sub i64 0,", "sub i64 1,")
    [shared, unrelated, offset].each ->(example)
      obj = cinder_compile_ll_a64(example, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, 0xDA800400, 0xFFE00C00)).to eq(false)

  it "branches directly on constant selections and preserves shared Boolean results" ->
    ir = <<~LLVM
      define i64 @tag(i64 %x, i64 %y) {
      entry:
        %lt = icmp ult i64 %x, %y
        %flag = select i1 %lt, i64 1, i64 0
        %test = icmp eq i64 %flag, 0
        br i1 %test, label %yes, label %no
      yes:
        ret i64 %x
      no:
        ret i64 %y
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    cfg.disable_pass("const-fold")
    obj = cinder_compile_ll_a64(ir, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, 0x9A800000, 0xFFE00C00)).to eq(false)
    expect(cinder_spec_has_insn?(obj.text, 0x9A9F07E0, 0xFFFF0FE0)).to eq(false)
    expect(cinder_spec_has_insn?(obj.text, 0x54000000, 0xFF000010)).to eq(true)
    shared = ir.gsub("ret i64 %x", "ret i64 %flag")
    obj = cinder_compile_ll_a64(shared, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, 0x9A9F07E0, 0xFFFF0FE0)).to eq(true)
    inverted = shared.gsub("i64 1, i64 0", "i64 0, i64 1")
    obj = cinder_compile_ll_a64(inverted, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, 0x9A9F07E0, 0xFFFF0FE0)).to eq(true)

  it "tests high, repeated, and variable masks with TST and preserves a shared mask" ->
    ir = <<~LLVM
      define i64 @masked(i64 %x, i64 %y) {
      entry:
        %bits = and i64 %x, -140737488355328
        %clear = icmp eq i64 %bits, 0
        br i1 %clear, label %yes, label %no
      yes:
        ret i64 %x
      no:
        ret i64 %y
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    obj = cinder_compile_ll_a64(ir, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, 0xF200001F, 0xFF80001F)).to eq(true)
    repeated = ir.gsub("-140737488355328", "71777214294589695")
    obj = cinder_compile_ll_a64(repeated, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, 0xF200001F, 0xFF80001F)).to eq(true)
    variable = ir.gsub("-140737488355328", "%y")
    obj = cinder_compile_ll_a64(variable, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, 0xEA00001F, 0xFFE0FC1F)).to eq(true)
    shared = ir.gsub("ret i64 %y", "ret i64 %bits")
    obj = cinder_compile_ll_a64(shared, true, cfg)
    expect(cinder_spec_has_insn?(obj.text, 0xF200001F, 0xFF80001F)).to eq(false)

  it "combines two single-use field checks but keeps a field that is also returned" ->
    ir = <<~LLVM
      define i64 @same_tag(i64 %x, i64 %y) {
      entry:
        %a = lshr i64 %x, 48
        %p = icmp eq i64 %a, 65530
        %b = lshr i64 %y, 48
        %q = icmp eq i64 %b, 65530
        %both = and i1 %q, %p
        br i1 %both, label %yes, label %no
      yes:
        ret i64 %x
      no:
        ret i64 %y
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    obj = cinder_compile_ll_a64(ir, true, cfg)
    live = cinder_compile_ll_a64(ir.gsub("ret i64 %x", "ret i64 %a"), true, cfg)
    expect(cinder_spec_has_insn?(obj.text, 0xFA400000, 0xFFE00C10)).to eq(true)
    expect(cinder_spec_has_insn?(live.text, 0xFA400000, 0xFFE00C10)).to eq(false)

  it "combines masked high fields only for complete single-use comparisons" ->
    ir = <<~LLVM
      define i64 @pair(i64 %x, i64 %y) {
      entry:
        %a = and i64 %x, -281474976710656
        %p = icmp eq i64 %a, -1407374883553280
        %b = and i64 %y, -281474976710656
        %q = icmp eq i64 %b, -1407374883553280
        %both = and i1 %p, %q
        br i1 %both, label %yes, label %no
      yes:
        ret i64 %x
      no:
        ret i64 %y
      }
    LLVM
    either = ir.gsub("icmp eq", "icmp ne").gsub("and i1 ", "or i1 ")
    live = ir.gsub("ret i64 %x", "ret i64 %a")
    different = ir.gsub("%y, -281474976710656", "%y, -140737488355328")
    hole = ir.gsub("-281474976710656", "-281474976710655")
    outside = ir.gsub("-1407374883553280", "-1407374883553279")
    [ir, either, live, different, hole, outside].each ->(input)
      obj = cinder_compile_ll_a64(input, true, CinderOptConfig.new(3))
      expect(cinder_spec_has_insn?(obj.text, 0xFA400000, 0xFFE00C10)).to eq(input == ir || input == either)

  it "preserves the sign bit at the boundary of a zero-extended field" ->
    ir = <<~LLVM
      define i64 @field(i32 %n) {
      entry:
        %v = zext i32 %n to i64
        %l = shl i64 %v, 32
        %r = ashr i64 %l, 32
        ret i64 %r
      }
    LLVM
    [32, 31].each ->(shift)
      input = ir.gsub(", 32", ", " + shift.to_s())
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_const_fold(fn_ir, CinderOptConfig.new(3))
      insts = fn_ir.blocks[0].insts
      expect(insts[insts.size() - 1].v0).to eq(fn_ir.val_map[shift == 32 ? "r" : "v"])

  it "chooses only the select arm established by the edge entering a PHI test" ->
    ir = <<~LLVM
      define i64 @choose(i1 %ready, i1 %flag, i64 %n) {
      entry:
        %value = select i1 %ready, i64 2, i64 1
        br i1 %ready, label %join, label %calc
      calc:
        %more = add i64 %n, 1
        br label %join
      join:
        %tag = phi i64 [ %value, %entry ], [ %more, %calc ]
        %yes = icmp ugt i64 %tag, 1
        br i1 %yes, label %hit, label %miss
      hit:
        ret i64 17
      miss:
        ret i64 23
      }
    LLVM
    other = ir.gsub("br i1 %ready", "br i1 %flag")
    reversed = ir.gsub("label %join, label %calc", "label %calc, label %join")
    [ir, reversed, other].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_jump_threading(fn_ir)
      edge = fn_ir.blocks[0].insts[1]
      target = fn_ir.blocks[input == reversed ? edge.v2 : edge.v1]
      if input == other
        expect(target.phis.size()).to eq(1)
        expect(target.insts[0].op).to eq(:icmp)
      else
        expect(target.insts[0].op).to eq(:ret)
        expect(target.insts[0].v0).to eq(input == reversed ? 23 : 17)

  it "forwards a tested PHI into a successor PHI only when the edge fixes its value" ->
    ir = <<~LLVM
      define i64 @cascade(i1 %ready, i1 %flag, i64 %n) {
      entry:
        %first = select i1 %ready, i64 2, i64 1
        br i1 %ready, label %calc, label %join
      calc:
        %second = select i1 %flag, i64 2, i64 1
        br label %join
      join:
        %tag = phi i64 [ %first, %entry ], [ %second, %calc ]
        %yes = icmp ugt i64 %tag, 1
        br i1 %yes, label %rhs, label %done
      rhs:
        %more = add i64 %n, 5
        br label %done
      done:
        %result = phi i64 [ %tag, %join ], [ %more, %rhs ]
        ret i64 %result
      }
    LLVM
    reversed = ir.gsub("icmp ugt", "icmp ule").gsub("label %rhs, label %done", "label %done, label %rhs")
    ambiguous = ir.gsub("%flag, i64 2, i64 1", "%flag, i64 2, i64 0")
    unknown = ir.gsub("%flag, i64 2, i64 1", "%flag, i64 2, i64 %n")
    [ir, reversed, ambiguous, unknown].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_jump_threading(fn_ir)
      dest = fn_ir.blocks[fn_ir.blocks[0].insts[1].v2]
      if input == ambiguous || input == unknown
        expect(dest.insts[0].op).to eq(:icmp)
      else
        expect(dest.insts[0].op).to eq(:ret)
        expect(dest.phis[0].extra.size()).to eq(3)
        dest.phis[0].extra.each ->(pr)
          if pr[1] == LLOP_IMM
            expect(pr[2]).to eq(1)

  it "threads either conditional edge through a constant PHI input without losing another value at the destination" ->
    ir = <<~LLVM
      define i64 @decide_edge(i64 %n, i64 %x) {
      entry:
        %first = icmp slt i64 %n, 0
        br i1 %first, label %join, label %test
      test:
        %more = icmp ne i64 %n, 0
        br i1 %more, label %calc, label %join
      calc:
        %value = add i64 %x, 1
        br label %join
      join:
        %tag = phi i64 [ 2, %entry ], [ 1, %test ], [ %value, %calc ]
        %yes = icmp eq i64 %tag, 2
        br i1 %yes, label %hit, label %miss
      hit:
        ret i64 17
      miss:
        ret i64 23
      }

      ; Both edges reach hit for negative n, with different incoming values.
      define i64 @keep_edge(i64 %n, i64 %x) {
      entry:
        %first = icmp slt i64 %n, 0
        br i1 %first, label %test, label %join
      test:
        %more = icmp ne i64 %x, 0
        br i1 %more, label %join, label %hit
      join:
        %tag = phi i64 [ %x, %entry ], [ 2, %test ]
        %yes = icmp eq i64 %tag, 2
        br i1 %yes, label %hit, label %miss
      hit:
        %result = phi i64 [ 17, %join ], [ 31, %test ]
        ret i64 %result
      miss:
        ret i64 23
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_pass_jump_threading(fn_ir)
    first = fn_ir.blocks[0].insts[1]
    second = fn_ir.blocks[first.v2].insts[1]
    expect(fn_ir.blocks[first.v1].insts[0].v0).to eq(17)
    expect(fn_ir.blocks[second.v2].insts[0].v0).to eq(23)
    expect(fn_ir.blocks[second.v1].insts[0].op).to eq(:add)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[1], false)
    ll_pass_jump_threading(fn_ir)
    test = fn_ir.blocks[fn_ir.blocks[0].insts[1].v1]
    branch = test.insts[1]
    expect(branch.op).to eq(:cond_br)
    expect(fn_ir.blocks[branch.v1].phis[0].extra.size()).to eq(2)
    expect(fn_ir.blocks[branch.v2].phis[0].extra.size()).to eq(2)

  it "removes signed index adjustment only when the index cannot be negative" ->
    ir = <<~LLVM
      define i64 @index(i64 %i, i64 %n) {
      entry:
        %j = and i64 %i, 3
        %negative = icmp slt i64 %j, 0
        %wrapped = add i64 %j, %n
        %index = select i1 %negative, i64 %wrapped, i64 %j
        ret i64 %index
      }
    LLVM
    negative = ir.gsub("and i64 %i, 3", "and i64 %i, -4")
    wide = ir.gsub("and i64 %i, 3", "add i64 %i, 3")
    reversed = ir.gsub("slt", "sge")
    [ir, negative, wide, reversed].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_pass_const_fold(fn_ir, CinderOptConfig.new(3))
      insts = fn_ir.blocks[0].insts
      result = input == ir ? "j" : (input == reversed ? "wrapped" : "index")
      expect(insts[insts.size() - 1].v0).to eq(fn_ir.val_map[result])

  it "preserves the pointer between a tag comparison and a conditional null test" ->
    ir = <<~LLVM
      declare i64 @slow(i64)
      define i64 @checked(i64 %v, i64 %tag) {
      entry:
        %big = icmp eq i64 %tag, 65531
        %bits = and i64 %v, 281474976710648
        %valid = icmp ne i64 %bits, 0
        %both = and i1 %big, %valid
        br i1 %both, label %hit, label %other
      hit:
        ret i64 %bits
      other:
        %fallback = call i64 @slow(i64 %v)
        ret i64 %fallback
      }
    LLVM
    cfg = CinderOptConfig.new(3)
    [ir, ir.gsub("and i64 %v", "xor i64 %v")].each ->(input)
      obj = cinder_compile_ll_a64(input, true, cfg)
      expect(cinder_spec_has_insn?(obj.text, 0xFA400804, 0xFFFFFC1F)).to eq(input == ir)
      expect(obj.text_rel_sym.include?("_slow")).to eq(true)

  it "removes a signed boxing check only for bounded products and shifts" ->
    ir = <<~LLVM
      define i64 @key(i64 %x, i1 %c) {
      entry:
        br i1 %c, label %a, label %b
      a:
        br label %test
      b:
        br label %test
      test:
        %k = phi i64 [ 12, %a ], [ 14, %b ]
        %low = and i64 %x, 4095
        %prod = mul i64 %low, %low
        %shift = shl i64 %prod, %k
        %key = add i64 %shift, 8193
        %left = shl i64 %key, 16
        %right = ashr i64 %left, 16
        %fits = icmp eq i64 %right, %key
        br i1 %fits, label %small, label %wide
      small:
        ret i64 %key
      wide:
        ret i64 -1
      }
    LLVM
    zero = ir.gsub("%low, %low", "%low, 0")
    unknown = ir.gsub("%low, %low", "%x, %low")
    negative = ir.gsub("%low, %low", "%low, -1")
    # 2^32 squared would look like zero after an unchecked i64 wrap.
    overflow = ir.gsub("4095", "4294967296")
    wide = ir.gsub("14, %b", "24, %b")
    [ir, zero, unknown, negative, overflow, wide].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_fold_narrow_guards(fn_ir)
      checks = 0
      fn_ir.blocks.each ->(blk)
        blk.insts.each ->(ins)
          checks += 1 if ins.op == :icmp
      expect(checks).to eq((input == ir || input == zero) ? 0 : 1)

  it "shares a repeated range check only when the next literal lies outside the range" ->
    ir = <<~LLVM
      declare i64 @probe(i64)
      define i64 @check(i64 %x) {
      entry:
        %offset = add i64 %x, -16
        %small = icmp ult i64 %offset, 64
        br i1 %small, label %slow, label %test
      slow:
        %word = call i64 @probe(i64 %x)
        %ok = icmp eq i64 %word, 2
        br i1 %ok, label %first, label %test
      first:
        ret i64 11
      test:
        %exact = icmp eq i64 %x, 80
        br i1 %exact, label %hit, label %guard
      guard:
        %other = add i64 %x, -16
        %again = icmp ult i64 %other, 64
        br i1 %again, label %fallback, label %miss
      fallback:
        %out = call i64 @probe(i64 %x)
        ret i64 %out
      hit:
        ret i64 12
      miss:
        ret i64 13
      }
    LLVM
    inside = ir.gsub("%x, 80", "%x, 79")
    other = ir.gsub("%other, 64", "%other, 65")
    live = ir.gsub("ret i64 13", "ret i64 %other")
    [ir, inside, other, live].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_thread_range_guards(fn_ir)
      tests = 0
      fn_ir.blocks.each ->(blk)
        blk.insts.each ->(ins)
          tests += 1 if ins.op == :icmp && ins.pred == :ult
      expect(tests).to eq(input == ir ? 1 : 2)

  it "reduces equally spaced cases and rejects a hole or a different return progression" ->
    ir = <<~LLVM
      define i64 @case_series(i64 %x) {
      entry:
        %a = icmp eq i64 %x, -9
        br i1 %a, label %hit0, label %next1
      hit0:
        ret i64 17
      next1:
        %b = icmp eq i64 %x, -1
        br i1 %b, label %hit1, label %next2
      hit1:
        ret i64 14
      next2:
        %c = icmp eq i64 %x, 7
        br i1 %c, label %hit2, label %next3
      hit2:
        ret i64 11
      next3:
        %d = icmp eq i64 %x, 15
        br i1 %d, label %hit3, label %miss
      hit3:
        ret i64 8
      miss:
        ret i64 42
      }
    LLVM
    hole = ir.gsub("%x, 7", "%x, 8")
    result = ir.gsub("ret i64 11", "ret i64 10")
    [ir, hole, result].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_reduce_case_chains(fn_ir)
      expect(fn_ir.blocks.size() == 1).to eq(input == ir)

  it "keeps two early exits and selects only constant results on irregular case tails" ->
    ir = "define i64 @irregular(i64 %x) {\nentry:\n"
    i = 0
    [12, 5, -7, 8, -7, 32].each ->(key)
      id = i.to_s()
      ir += "  %cmp" + id + " = icmp eq i64 %x, " + key.to_s() + "\n"
      ir += "  br i1 %cmp" + id + ", label %yes" + id + ", label %no" + id + "\n"
      ir += "yes" + id + ":\n  ret i64 " + id + "\nno" + id + ":\n"
      i += 1
    ir += "  ret i64 99\n}\n"
    live = ir.gsub("ret i64 99", "ret i64 %x")
    [ir, live].each ->(input)
      info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
      src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
      fn_ir = ll_parse_function(input, src, info, info.fn_spans[0], false)
      ll_reduce_case_chains(fn_ir, false)
      expect(fn_ir.blocks.size()).to eq(13)
      ll_reduce_case_chains(fn_ir, true)
      branches = 0; selects = 0
      fn_ir.blocks.each ->(blk)
        blk.insts.each ->(ins)
          branches += 1 if ins.op == :cond_br
          selects += 1 if ins.op == :select
      expect(branches).to eq(input == ir ? 2 : 6)
      expect(selects).to eq(input == ir ? 4 : 0)

  it "merges linear chains and remaps PHI predecessor IDs after the join" ->
    ir = <<~LLVM
      define i64 @chain(i64 %x, i1 %cond) {
      entry:
        br i1 %cond, label %left, label %right
      left:
        %a = mul i64 %x, 9
        br label %tail
      right:
        %b = sub i64 %x, 1
        br label %join
      tail:
        %c = add i64 %a, 1
        br label %join
      join:
        %v = phi i64 [ %b, %right ], [ %c, %tail ]
        ret i64 %v
      }
    LLVM
    info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
    fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
    ll_pass_jump_threading(fn_ir, true)
    expect(fn_ir.blocks.size()).to eq(4)
    branch = fn_ir.blocks[0].insts[0]
    left = fn_ir.blocks[branch.v1]
    expect(left.insts[1].op).to eq(:add)
    join = fn_ir.blocks[left.insts[2].v0]
    expect(join.phis[0].extra[0][0]).to eq(branch.v2)
    expect(join.phis[0].extra[1][0]).to eq(branch.v1)

spec_summary
