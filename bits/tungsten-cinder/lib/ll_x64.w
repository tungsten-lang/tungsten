# cinder/ll_x64 — Pure-Tungsten LLVM IR (.ll) -> x86_64 Machine Code & ELF64 Compiler.
#
# Compiles an entire Tungsten `.ll` module directly into an `Elf64Writer` (`EM_X86_64`)
# without invoking `clang`, `llc`, `opt`, or `as`:
#   - Full System V AMD64 calling convention (`rdi, rsi, rdx, rcx, r8, r9`, `xmm0..xmm7`,
#     plus arbitrary overflow stack arguments `[rsp + k*8]` / `[rbp + 16 + k*8]`).
#   - `preserve_mostcc` ABI preservation (`rcx..r10`, `rbx`, `r12..r15`).
#   - 1-instruction cached Local-Exec TLS `@.ic` access via `r15` (`%fs:0 + TPOFF32`).
#   - Full `i128`, `<2 x i64>`, `{ i64, i1 }` `smul.with.overflow`, SWAR `ctpop.i64`,
#     baseline-v1-safe `cttz.i64` / `ctlz.i64`, and PHI edge parallel-copy thunks.

use ./buf
use ./x64
use ./x64_asm
use ./wire_x64
use ./elf64
use ./ll_parser
use ./opt_config
use ./ll_opt
use ./ll_sites

# The places that LLX64FuncCompiler#place_args answers.
X64_ARG_REGS = [X64_RDI, X64_RSI, X64_RDX, X64_RCX, X64_R8, X64_R9]
X64_ARG_FP = 16
X64_ARG_STACK = 32

-> llx64_icmp_cc(pred)
  return XCC_E  if pred == :eq
  return XCC_NE if pred == :ne
  return XCC_L  if pred == :slt
  return XCC_LE if pred == :sle
  return XCC_G  if pred == :sgt
  return XCC_GE if pred == :sge
  return XCC_B  if pred == :ult
  return XCC_BE if pred == :ule
  return XCC_A  if pred == :ugt
  return XCC_AE if pred == :uge
  XCC_NE

-> llx64_sort_slot_candidates(cands)
  i = 1
  while i < cands.size()
    cur = cands[i]
    j = i - 1
    while j >= 0 && (cands[j][1] < cur[1] || (cands[j][1] == cur[1] && cands[j][0] > cur[0]))
      cands[j + 1] = cands[j]
      j -= 1
    cands[j + 1] = cur
    i += 1
  cands

+ LLX64FuncCompiler
  rw :fn_ir, :mod_info, :opt_cfg, :rodata_buf, :a
  rw :out_arg_bytes, :local_base, :pushed_regs, :body_frame_bytes
  rw :do_peephole, :do_simd, :slot_reg_g
  rw :blk_labels, :l_epi, :edge_labels, :edge_list, :arg_places

  -> new(@fn_ir, @mod_info, @opt_cfg = nil, @rodata_buf = nil)
    @opt_cfg = CinderOptConfig.new(2) if @opt_cfg == nil
    @a = CinderX64.new(@fn_ir.blocks.size() * 48 + 64)
    @out_arg_bytes = 0
    @local_base = 0
    @pushed_regs = []
    @body_frame_bytes = 0
    @do_peephole = @opt_cfg.pass_enabled?("peephole")
    @do_simd = @opt_cfg.pass_enabled?("simd")
    @slot_reg_g = {}
    @blk_labels = []
    @l_epi = -1
    @edge_labels = {}
    @edge_list = []
    @arg_places = []

  # Where System V passes `args`, lists that start with a type. It fills
  # @arg_places with the number of an integer register, X64_ARG_FP + n for
  # XMMn, or X64_ARG_STACK + n for the nth eight-byte word on the stack, and
  # answers how many words of stack the arguments take. An i128 takes two
  # integer registers, or two aligned words when fewer than two are left; the
  # last register is then still free for a later argument.
  -> place_args(args)
    @arg_places = []
    gi = 0
    fi = 0
    words = 0
    i = 0
    while i < args.size()
      ty = args[i][0]
      if ty == LLTY_F64 || ty == LLTY_F32 || ty == LLTY_F16
        if fi < 8
          @arg_places.push(X64_ARG_FP + fi)
          fi += 1
        else
          @arg_places.push(X64_ARG_STACK + words)
          words += 1
      elsif ty == LLTY_I128
        if gi < 5
          @arg_places.push(gi)
          gi += 2
        else
          words += words & 1
          @arg_places.push(X64_ARG_STACK + words)
          words += 2
      elsif gi < 6
        @arg_places.push(gi)
        gi += 1
      else
        @arg_places.push(X64_ARG_STACK + words)
        words += 1
      i += 1
    words

  -> compute_layout
    max_stack_args = 0
    has_returns_twice = false
    bi = 0
    while bi < @fn_ir.blocks.size()
      insts = @fn_ir.blocks[bi].insts
      ii = 0
      while ii < insts.size()
        ins = insts[ii]
        if ins.op == :call && ins.k0 == LLOP_SYM
          cnm = @mod_info.sym_list[ins.v0]
          if cnm == "setjmp" || cnm == "_setjmp" || cnm == "sigsetjmp" || cnm == "_sigsetjmp"
            has_returns_twice = true
        if ins.op == :call && ins.extra != nil
          st_n = place_args(ins.extra)
          max_stack_args = st_n if st_n > max_stack_args
        ii += 1
      bi += 1

    @out_arg_bytes = ((max_stack_args * 8 + 15) / 16) * 16
    @local_base = @out_arg_bytes

    if @fn_ir.is_preserve_most
      @pushed_regs = [X64_RBX, X64_RCX, X64_RDX, X64_RSI, X64_RDI, X64_R8, X64_R9, X64_R10, X64_R12, X64_R13, X64_R14, X64_R15]
    else
      @pushed_regs = []
      if @opt_cfg.pass_enabled?("reg-promote") && !has_returns_twice && @fn_ir.slot_is_fp != nil
        g_cands = []
        off = ((@fn_ir.alloca_bytes + 15) / 16) * 16
        while off < @fn_ir.phi_stage_off
          g_cands.push([off, @fn_ir.slot_uses[off]]) if @fn_ir.slot_is_fp[off] == false
          off += 8
        llx64_sort_slot_candidates(g_cands)
        cs_pool = [X64_RBX, X64_R12, X64_R13, X64_R14]
        gi = 0
        while gi < g_cands.size() && gi < cs_pool.size()
          r = cs_pool[gi]
          @slot_reg_g[g_cands[gi][0]] = r
          @pushed_regs.push(r)
          gi += 1
      @pushed_regs.push(X64_R15) if @fn_ir.uses_ic

    push_bytes = @pushed_regs.size() * 8
    raw = @local_base + @fn_ir.frame_slots_bytes
    rem = (push_bytes + raw) & 15
    @body_frame_bytes = rem == 0 ? raw : (raw + (16 - rem))
    nil

  -> slot_sp_off(val_id)
    @local_base + @fn_ir.val_slot[val_id]

  -> load_sym_addr(rd, sym_id, addend = 0)
    if sym_id == @fn_ir.ic_sym_id && @fn_ir.uses_ic
      if addend == 0
        @a.mov_rr(rd, X64_R15)
      else
        @a.lea_mem(rd, X64_R15, addend)
      return nil
    sn = @mod_info.sym_list[sym_id]
    sk = @mod_info.sym_kind[sym_id]
    if sk == LLSYM_TLS
      @a.addr_tls_linux(rd, sn, addend)
    elsif sk == LLSYM_DEF_FN || sk == LLSYM_DEF_DATA
      @a.addr_sym_local(rd, sn, addend)
    else
      @a.addr_sym_got(rd, sn, addend)
    nil

  -> load_op64(rd, kind, val, ty = 64)
    if kind == LLOP_VAL
      raw_sl = @fn_ir.val_slot[val]
      pr = @slot_reg_g[raw_sl]
      if pr != nil
        @a.mov_rr(rd, pr) if rd != pr
      else
        @a.load64(rd, X64_RSP, @local_base + raw_sl)
      if ty == LLTY_I1
        @a.and_ri(rd, 1)
      elsif ty == LLTY_I8
        @a.movzx_8_64(rd, rd)
      elsif ty == LLTY_I16
        @a.movzx_16_64(rd, rd)
      elsif ty == LLTY_I32
        @a.mov_rr32(rd, rd)
    elsif kind == LLOP_IMM
      # A negative literal has the same low bits as a value read from a slot.
      @a.mov_imm64(rd, ty > 0 && ty < 64 ? ll_zext_ty(val, ty) : val)
    elsif kind == LLOP_SYM
      load_sym_addr(rd, val, 0)
    else
      @a.mov_imm64(rd, 0)
    nil

  # Sign-extend from the declared source width before doing signed work
  # in a full register. For i1 the two possible values are 0 and -1.
  -> load_signed64(rd, kind, val, ty)
    load_op64(rd, kind, val)
    if ty == LLTY_I1
      @a.and_ri(rd, 1)
      @a.neg_r(rd)
    elsif ty == LLTY_I8
      @a.movsx_8_64(rd, rd)
    elsif ty == LLTY_I16
      @a.movsx_16_64(rd, rd)
    elsif ty == LLTY_I32
      @a.movsxd_32_64(rd, rd)
    nil

  -> store_val64(val_id, rs)
    raw_sl = @fn_ir.val_slot[val_id]
    pr = @slot_reg_g[raw_sl]
    if pr != nil
      @a.mov_rr(pr, rs) if pr != rs
    else
      @a.store64(rs, X64_RSP, @local_base + raw_sl)
    nil

  -> load_op128(rd_lo, rd_hi, kind, val)
    if kind == LLOP_VAL
      off = slot_sp_off(val)
      @a.load64(rd_lo, X64_RSP, off)
      @a.load64(rd_hi, X64_RSP, off + 8)
    else
      two63 = (1 ## int) << 63
      two64 = (1 ## int) << 64
      lo = val & 0xFFFFFFFFFFFFFFFF
      lo_s = lo >= two63 ? (lo - two64) : lo
      hi = (val >> 64) & 0xFFFFFFFFFFFFFFFF
      hi_s = hi >= two63 ? (hi - two64) : hi
      @a.mov_imm64(rd_lo, lo_s)
      @a.mov_imm64(rd_hi, hi_s)
    nil

  -> store_val128(val_id, rs_lo, rs_hi)
    off = slot_sp_off(val_id)
    @a.store64(rs_lo, X64_RSP, off)
    @a.store64(rs_hi, X64_RSP, off + 8)
    nil

  # FP slots hold raw bits at the value's own width. The parser encodes
  # float literals as doubles, so only immediates need narrowing here.
  -> load_op_fp(xd, kind, val, ty = LLTY_F64)
    if kind == LLOP_VAL
      @a.movsd_load(xd, X64_RSP, slot_sp_off(val))
    else
      @a.mov_imm64(X64_R11, val)
      @a.movq_x_r(xd, X64_R11)
      @a.cvtsd2ss_rr(xd, xd) if ty == LLTY_F32
      if ty == LLTY_F16
        wire_x64_emit_f64_to_f16(@a, X64_R11, xd)
        @a.movd_x_r(xd, X64_R11)
    nil

  -> load_as_double(xd, kind, val, ty)
    load_op_fp(xd, kind, val, ty)
    @a.cvtss2sd_rr(xd, xd) if ty == LLTY_F32
    nil

  -> store_val_fp(val_id, xs)
    @a.movsd_store(xs, X64_RSP, slot_sp_off(val_id))
    nil

  -> branch_target_label(pred_bid, succ_bid)
    succ = @fn_ir.blocks[succ_bid]
    return @blk_labels[succ_bid] if succ.phis.size() == 0
    key = pred_bid.to_s() + ":" + succ_bid.to_s()
    existing = @edge_labels[key]
    return existing if existing != nil
    el = @a.new_label()
    @edge_labels[key] = el
    @edge_list.push([pred_bid, succ_bid, el])
    el

  -> emit_phi_edge_thunks
    ei = 0
    while ei < @edge_list.size()
      edge = @edge_list[ei]
      pred_bid = edge[0]
      succ_bid = edge[1]
      el = edge[2]
      phis = @fn_ir.blocks[succ_bid].phis
      @a.bind(el)
      stage_base = @local_base + @fn_ir.phi_stage_off
      pi = 0
      while pi < phis.size()
        ph = phis[pi]
        prs = ph.extra
        pk = LLOP_IMM; pv = 0
        j = 0
        while j < prs.size()
          if prs[j][0] == pred_bid
            pk = prs[j][1]; pv = prs[j][2]
            j = prs.size()
          j += 1
        if ph.ty == LLTY_I128 || ph.ty == LLTY_V2I64 || ph.ty == LLTY_OV64
          load_op128(X64_RAX, X64_RDX, pk, pv)
          @a.store64(X64_RAX, X64_RSP, stage_base + pi * 16)
          @a.store64(X64_RDX, X64_RSP, stage_base + pi * 16 + 8)
        elsif ph.ty == LLTY_F64 || ph.ty == LLTY_F32 || ph.ty == LLTY_F16
          load_op_fp(X64_XMM0, pk, pv, ph.ty)
          @a.movsd_store(X64_XMM0, X64_RSP, stage_base + pi * 16)
        else
          load_op64(X64_RAX, pk, pv, ph.ty)
          @a.store64(X64_RAX, X64_RSP, stage_base + pi * 16)
        pi += 1
      pi = 0
      while pi < phis.size()
        ph = phis[pi]
        if ph.ty == LLTY_I128 || ph.ty == LLTY_V2I64 || ph.ty == LLTY_OV64
          @a.load64(X64_RAX, X64_RSP, stage_base + pi * 16)
          @a.load64(X64_RDX, X64_RSP, stage_base + pi * 16 + 8)
          store_val128(ph.dst, X64_RAX, X64_RDX)
        elsif ph.ty == LLTY_F64 || ph.ty == LLTY_F32 || ph.ty == LLTY_F16
          @a.movsd_load(X64_XMM0, X64_RSP, stage_base + pi * 16)
          store_val_fp(ph.dst, X64_XMM0)
        else
          @a.load64(X64_RAX, X64_RSP, stage_base + pi * 16)
          store_val64(ph.dst, X64_RAX)
        pi += 1
      @a.jmp(@blk_labels[succ_bid])
      ei += 1
    nil

  -> emit_prologue
    a = @a
    a.push_r(X64_RBP)
    a.mov_rr(X64_RBP, X64_RSP)
    ri = 0
    while ri < @pushed_regs.size()
      a.push_r(@pushed_regs[ri])
      ri += 1
    a.sub_ri(X64_RSP, @body_frame_bytes) if @body_frame_bytes > 0

    place_args(@fn_ir.param_tys.map(-> (ty) [ty]))
    pi = 0
    while pi < @fn_ir.n_params
      pty = @fn_ir.param_tys[pi]
      at = @arg_places[pi]
      from = 16 + (at - X64_ARG_STACK) * 8
      if pty == LLTY_F64 || pty == LLTY_F32 || pty == LLTY_F16
        if at < X64_ARG_STACK
          store_val_fp(pi, at - X64_ARG_FP)
        else
          a.movsd_load(X64_XMM7, X64_RBP, from)
          store_val_fp(pi, X64_XMM7)
      elsif pty == LLTY_I128
        if at < X64_ARG_FP
          store_val128(pi, X64_ARG_REGS[at], X64_ARG_REGS[at + 1])
        else
          a.load64(X64_RAX, X64_RBP, from)
          a.load64(X64_R10, X64_RBP, from + 8)
          store_val128(pi, X64_RAX, X64_R10)
      elsif at < X64_ARG_FP
        store_val64(pi, X64_ARG_REGS[at])
      else
        a.load64(X64_RAX, X64_RBP, from)
        store_val64(pi, X64_RAX)
      pi += 1

    if @fn_ir.uses_ic
      a.addr_tls_linux(X64_R15, ".ic", 0)
    nil

  -> emit_epilogue
    a = @a
    a.bind(@l_epi)
    a.add_ri(X64_RSP, @body_frame_bytes) if @body_frame_bytes > 0
    ri = @pushed_regs.size() - 1
    while ri >= 0
      a.pop_r(@pushed_regs[ri])
      ri -= 1
    a.pop_r(X64_RBP)
    a.ret()
    nil

  # Inline 128-bit unsigned divmod:
  # Inputs: num=(R8=lo, R9=hi), den=(R10=lo, R11=hi) -> Output: quot=(R8=lo, R9=hi), rem=(RAX=lo, RDX=hi)
  -> emit_udivrem_i128
    a = @a
    a.mov_imm64(X64_RAX, 0)
    a.mov_imm64(X64_RDX, 0)
    a.mov_imm64(X64_RCX, 128)
    l_lp = a.new_label()
    l_no_sub = a.new_label()
    a.bind(l_lp)
    # RSI = (R9 >> 63) & 1; R9:R8 <<= 1; RDX:RAX = (RDX:RAX << 1) | RSI
    a.mov_rr(X64_RSI, X64_R9)
    a.shr_ri(X64_RSI, 63)
    a.add_rr(X64_R8, X64_R8)
    a.adc_rr(X64_R9, X64_R9)
    a.add_rr(X64_RAX, X64_RAX)
    a.adc_rr(X64_RDX, X64_RDX)
    a.or_rr(X64_RAX, X64_RSI)
    # Test RDX:RAX >=u R11:R10 via temp RDI:RSI = RDX:RAX - R11:R10
    a.mov_rr(X64_RSI, X64_RAX)
    a.mov_rr(X64_RDI, X64_RDX)
    a.sub_rr(X64_RSI, X64_R10)
    a.sbb_rr(X64_RDI, X64_R11)
    a.jcc(XCC_B, l_no_sub)
    a.mov_rr(X64_RAX, X64_RSI)
    a.mov_rr(X64_RDX, X64_RDI)
    a.add_ri(X64_R8, 1)
    a.bind(l_no_sub)
    a.sub_ri(X64_RCX, 1)
    a.jcc(XCC_NE, l_lp)
    nil

  -> emit_sdivrem_i128(want_rem)
    a = @a
    # Push sign flags onto stack (preserves R12..R15!)
    a.mov_rr(X64_RSI, X64_R9)
    a.xor_rr(X64_RSI, X64_R11)
    a.push_r(X64_RSI)
    a.push_r(X64_R9)
    l_n_pos = a.new_label()
    a.cmp_ri(X64_R9, 0); a.jcc(XCC_GE, l_n_pos)
    a.mov_imm64(X64_RAX, 0); a.mov_imm64(X64_RDX, 0)
    a.sub_rr(X64_RAX, X64_R8); a.sbb_rr(X64_RDX, X64_R9)
    a.mov_rr(X64_R8, X64_RAX); a.mov_rr(X64_R9, X64_RDX)
    a.bind(l_n_pos)
    l_d_pos = a.new_label()
    a.cmp_ri(X64_R11, 0); a.jcc(XCC_GE, l_d_pos)
    a.mov_imm64(X64_RAX, 0); a.mov_imm64(X64_RDX, 0)
    a.sub_rr(X64_RAX, X64_R10); a.sbb_rr(X64_RDX, X64_R11)
    a.mov_rr(X64_R10, X64_RAX); a.mov_rr(X64_R11, X64_RDX)
    a.bind(l_d_pos)
    emit_udivrem_i128()
    a.pop_r(X64_RDI)
    a.pop_r(X64_RSI)
    if !want_rem
      a.mov_rr(X64_RAX, X64_R8); a.mov_rr(X64_RDX, X64_R9)
      a.mov_rr(X64_RDI, X64_RSI)
    l_done = a.new_label()
    a.cmp_ri(X64_RDI, 0); a.jcc(XCC_GE, l_done)
    a.mov_imm64(X64_R8, 0); a.mov_imm64(X64_R9, 0)
    a.sub_rr(X64_R8, X64_RAX); a.sbb_rr(X64_R9, X64_RDX)
    a.mov_rr(X64_RAX, X64_R8); a.mov_rr(X64_RDX, X64_R9)
    a.bind(l_done)
    nil

  -> emit_atomic(ins)
    a = @a
    load_op64(X64_RDI, ins.k0, ins.v0, LLTY_PTR)
    if ins.op == :cmpxchg
      bits = ll_atomic_bits(ins.ty2)
      load_op64(X64_RAX, ins.k1, ins.v1, ins.ty2)
      load_op64(X64_RDX, ins.k2, ins.v2, ins.ty2)
      a.atomic_mem(:cmpxchg, X64_RDX, X64_RDI, bits)
      a.setcc_zext(XCC_E, X64_RCX)
    else
      bits = ll_atomic_bits(ins.ty)
      op = ins.pred
      if op == "xchg" || op == "add" || op == "sub"
        load_op64(X64_RAX, ins.k1, ins.v1, ins.ty)
        a.neg_r(X64_RAX) if op == "sub"
        a.atomic_mem(op == "xchg" ? :xchg : :xadd, X64_RAX, X64_RDI, bits)
      else
        # CMPXCHG leaves the observed value in the accumulator on failure.
        load_op64(X64_RCX, ins.k1, ins.v1, ins.ty)
        if bits == 8
          a.load8_zext(X64_RAX, X64_RDI)
        elsif bits == 16
          a.load16_zext(X64_RAX, X64_RDI)
        elsif bits == 32
          a.load32_zext(X64_RAX, X64_RDI)
        else
          a.load64(X64_RAX, X64_RDI)
        retry_lbl = a.new_label()
        a.bind(retry_lbl)
        a.mov_rr(X64_RDX, X64_RAX)
        a.and_rr(X64_RDX, X64_RCX) if op == "and"
        a.or_rr(X64_RDX, X64_RCX) if op == "or"
        a.xor_rr(X64_RDX, X64_RCX) if op == "xor"
        a.atomic_mem(:cmpxchg, X64_RDX, X64_RDI, bits)
        a.jcc(XCC_NE, retry_lbl)
    return nil if ins.dst < 0
    a.movzx_8_64(X64_RAX, X64_RAX) if bits == 8
    a.movzx_16_64(X64_RAX, X64_RAX) if bits == 16
    a.mov_rr32(X64_RAX, X64_RAX) if bits == 32
    if ins.op == :cmpxchg
      store_val128(ins.dst, X64_RAX, X64_RCX)
    else
      store_val64(ins.dst, X64_RAX)
    nil

  -> emit_block(bid, blk)
    a = @a
    insts = blk.insts
    ii = 0
    n = insts.size()
    while ii < n
      ins = insts[ii]
      ii += 1
      op = ins.op

      if op == :copy
        if ins.ty == LLTY_I128 || ins.ty == LLTY_V2I64 || ins.ty == LLTY_OV64
          load_op128(X64_RAX, X64_RDX, ins.k0, ins.v0)
          store_val128(ins.dst, X64_RAX, X64_RDX)
        elsif ins.ty == LLTY_F64 || ins.ty == LLTY_F32 || ins.ty == LLTY_F16
          load_op_fp(X64_XMM0, ins.k0, ins.v0, ins.ty)
          store_val_fp(ins.dst, X64_XMM0)
        else
          load_op64(X64_RAX, ins.k0, ins.v0, ins.ty)
          store_val64(ins.dst, X64_RAX)
      elsif op == :umulh
        load_op64(X64_RAX, ins.k0, ins.v0, LLTY_I64)
        load_op64(X64_RCX, ins.k1, ins.v1, LLTY_I64)
        a.mul1_r(X64_RCX)
        store_val64(ins.dst, X64_RDX)
      elsif op == :alloca
        a.lea_mem(X64_RAX, X64_RSP, @local_base + ins.v0)
        store_val64(ins.dst, X64_RAX)
      elsif op == :load
        load_op64(X64_RCX, ins.k0, ins.v0, LLTY_PTR)
        ty = ins.ty
        if ty == LLTY_I64 || ty == LLTY_PTR
          a.load64(X64_RAX, X64_RCX, 0)
          store_val64(ins.dst, X64_RAX)
        elsif ty == LLTY_I32
          a.load32_zext(X64_RAX, X64_RCX, 0)
          store_val64(ins.dst, X64_RAX)
        elsif ty == LLTY_I16 || ty == LLTY_F16
          a.load16_zext(X64_RAX, X64_RCX, 0)
          store_val64(ins.dst, X64_RAX)
        elsif ty == LLTY_I8 || ty == LLTY_I1
          a.load8_zext(X64_RAX, X64_RCX, 0)
          store_val64(ins.dst, X64_RAX)
        elsif ty == LLTY_F32
          a.movss_load(X64_XMM0, X64_RCX, ins.v2)
          store_val_fp(ins.dst, X64_XMM0)
        elsif ty == LLTY_F64
          a.movsd_load(X64_XMM0, X64_RCX, ins.v2)
          store_val_fp(ins.dst, X64_XMM0)
        elsif ty == LLTY_V2I64 && @do_simd
          a.movups_load(X64_XMM0, X64_RCX, 0)
          a.movups_store(X64_XMM0, X64_RSP, slot_sp_off(ins.dst))
        elsif ty == LLTY_I128 || ty == LLTY_V2I64
          a.load64(X64_RAX, X64_RCX, 0)
          a.load64(X64_RDX, X64_RCX, 8)
          store_val128(ins.dst, X64_RAX, X64_RDX)
        else
          raise "Cinder x86_64: unsupported load type " + ty.to_s()
      elsif op == :store && ins.ty == LLTY_F16
        # Immediate conversion uses RCX, so materialize the address last.
        load_op_fp(X64_XMM0, ins.k0, ins.v0, LLTY_F16)
        load_op64(X64_RCX, ins.k1, ins.v1, LLTY_PTR)
        a.movd_r_x(X64_RAX, X64_XMM0)
        a.store16(X64_RAX, X64_RCX, 0)
      elsif op == :store
        load_op64(X64_RCX, ins.k1, ins.v1, LLTY_PTR)
        ty = ins.ty
        # TSO supplies acquire/release for natural-width accesses. SC stores
        # additionally need StoreLoad ordering, provided by memory XCHG.
        if ins.ordering == :seq_cst
          if ty == LLTY_F32 || ty == LLTY_F64
            load_op_fp(X64_XMM0, ins.k0, ins.v0, ty)
            a.movq_r_x(X64_RAX, X64_XMM0)
          else
            load_op64(X64_RAX, ins.k0, ins.v0, ty)
          a.atomic_mem(:xchg, X64_RAX, X64_RCX, ll_atomic_bits(ty))
        elsif ty == LLTY_I64 || ty == LLTY_PTR
          load_op64(X64_RAX, ins.k0, ins.v0, ty)
          a.store64(X64_RAX, X64_RCX, 0)
        elsif ty == LLTY_I32
          load_op64(X64_RAX, ins.k0, ins.v0, ty)
          a.store32(X64_RAX, X64_RCX, 0)
        elsif ty == LLTY_I16
          load_op64(X64_RAX, ins.k0, ins.v0, ty)
          a.store16(X64_RAX, X64_RCX, 0)
        elsif ty == LLTY_I8 || ty == LLTY_I1
          load_op64(X64_RAX, ins.k0, ins.v0, ty)
          a.store8(X64_RAX, X64_RCX, 0)
        elsif ty == LLTY_F32
          load_op_fp(X64_XMM0, ins.k0, ins.v0, ty)
          a.movss_store(X64_XMM0, X64_RCX, ins.v2)
        elsif ty == LLTY_F64
          load_op_fp(X64_XMM0, ins.k0, ins.v0, ins.ty)
          a.movsd_store(X64_XMM0, X64_RCX, ins.v2)
        elsif ty == LLTY_V2I64 && @do_simd && ins.k0 == LLOP_VAL
          a.movups_load(X64_XMM0, X64_RSP, slot_sp_off(ins.v0))
          a.movups_store(X64_XMM0, X64_RCX, 0)
        elsif ty == LLTY_I128 || ty == LLTY_V2I64
          load_op128(X64_RAX, X64_RDX, ins.k0, ins.v0)
          a.store64(X64_RAX, X64_RCX, 0)
          a.store64(X64_RDX, X64_RCX, 8)
        else
          raise "Cinder x86_64: unsupported store type " + ty.to_s()
      elsif op == :gep
        if ins.k0 == LLOP_SYM && x64_fits_i32?(ins.v1)
          load_sym_addr(X64_RAX, ins.v0, ins.v1)
        else
          load_op64(X64_RAX, ins.k0, ins.v0, LLTY_PTR)
          a.add_ri(X64_RAX, ins.v1) if ins.v1 != 0
        if ins.extra != nil
          si = 0
          while si < ins.extra.size()
            st = ins.extra[si]
            load_op64(X64_RCX, st[0], st[1], LLTY_I64)
            stride = st[2]
            if stride == 1
              a.add_rr(X64_RAX, X64_RCX)
            elsif stride == 2
              a.lea_sib(X64_RAX, X64_RAX, X64_RCX, 1, 0)
            elsif stride == 4
              a.lea_sib(X64_RAX, X64_RAX, X64_RCX, 2, 0)
            elsif stride == 8
              a.lea_sib(X64_RAX, X64_RAX, X64_RCX, 3, 0)
            else
              a.mov_imm64(X64_RDX, stride)
              a.imul_rr(X64_RCX, X64_RDX)
              a.add_rr(X64_RAX, X64_RCX)
            si += 1
        store_val64(ins.dst, X64_RAX)
      elsif op == :add || op == :sub || op == :mul || op == :sdiv || op == :udiv || op == :srem || op == :urem || op == :and || op == :or || op == :xor || op == :shl || op == :ashr || op == :lshr
        ty = ins.ty
        if ty == LLTY_V2I64 && @do_simd && (op == :and || op == :or || op == :xor) && ins.k0 == LLOP_VAL && ins.k1 == LLOP_VAL
          a.movups_load(X64_XMM0, X64_RSP, slot_sp_off(ins.v0))
          a.movups_load(X64_XMM1, X64_RSP, slot_sp_off(ins.v1))
          a.andpd_rr(X64_XMM0, X64_XMM1) if op == :and
          a.orpd_rr(X64_XMM0, X64_XMM1)  if op == :or
          a.xorpd_rr(X64_XMM0, X64_XMM1) if op == :xor
          a.movups_store(X64_XMM0, X64_RSP, slot_sp_off(ins.dst))
        elsif ty == LLTY_I128 || ty == LLTY_V2I64
          load_op128(X64_R8, X64_R9, ins.k0, ins.v0)
          load_op128(X64_R10, X64_R11, ins.k1, ins.v1)
          if op == :add
            a.mov_rr(X64_RAX, X64_R8); a.mov_rr(X64_RDX, X64_R9)
            a.add_rr(X64_RAX, X64_R10); a.adc_rr(X64_RDX, X64_R11)
          elsif op == :sub
            a.mov_rr(X64_RAX, X64_R8); a.mov_rr(X64_RDX, X64_R9)
            a.sub_rr(X64_RAX, X64_R10); a.sbb_rr(X64_RDX, X64_R11)
          elsif op == :and
            a.mov_rr(X64_RAX, X64_R8); a.mov_rr(X64_RDX, X64_R9)
            a.and_rr(X64_RAX, X64_R10); a.and_rr(X64_RDX, X64_R11)
          elsif op == :or
            a.mov_rr(X64_RAX, X64_R8); a.mov_rr(X64_RDX, X64_R9)
            a.or_rr(X64_RAX, X64_R10); a.or_rr(X64_RDX, X64_R11)
          elsif op == :xor
            a.mov_rr(X64_RAX, X64_R8); a.mov_rr(X64_RDX, X64_R9)
            a.xor_rr(X64_RAX, X64_R10); a.xor_rr(X64_RDX, X64_R11)
          elsif op == :mul
            a.mov_rr(X64_RAX, X64_R8)
            a.mul1_r(X64_R10)            # RDX:RAX = R8 *u R10
            a.imul_rr(X64_R8, X64_R11)
            a.add_rr(X64_RDX, X64_R8)
            a.imul_rr(X64_R9, X64_R10)
            a.add_rr(X64_RDX, X64_R9)
          elsif op == :shl
            l_z = a.new_label(); l_ge64 = a.new_label(); l_dn = a.new_label()
            a.cmp_ri(X64_R10, 0); a.jcc(XCC_E, l_z)
            a.cmp_ri(X64_R10, 64); a.jcc(XCC_AE, l_ge64)
            a.mov_rr(X64_RCX, X64_R10)
            a.mov_rr(X64_RAX, X64_R8); a.shl_cl(X64_RAX)
            a.mov_rr(X64_RDX, X64_R9); a.shl_cl(X64_RDX)
            a.mov_imm64(X64_RCX, 64); a.sub_rr(X64_RCX, X64_R10)
            a.mov_rr(X64_RSI, X64_R8); a.shr_cl(X64_RSI)
            a.or_rr(X64_RDX, X64_RSI)
            a.jmp(l_dn)
            a.bind(l_ge64)
            a.mov_rr(X64_RCX, X64_R10); a.sub_ri(X64_RCX, 64)
            a.mov_imm64(X64_RAX, 0)
            a.mov_rr(X64_RDX, X64_R8); a.shl_cl(X64_RDX)
            a.jmp(l_dn)
            a.bind(l_z)
            a.mov_rr(X64_RAX, X64_R8); a.mov_rr(X64_RDX, X64_R9)
            a.bind(l_dn)
          elsif op == :lshr
            l_z = a.new_label(); l_ge64 = a.new_label(); l_dn = a.new_label()
            a.cmp_ri(X64_R10, 0); a.jcc(XCC_E, l_z)
            a.cmp_ri(X64_R10, 64); a.jcc(XCC_AE, l_ge64)
            a.mov_rr(X64_RCX, X64_R10)
            a.mov_rr(X64_RAX, X64_R8); a.shr_cl(X64_RAX)
            a.mov_rr(X64_RDX, X64_R9); a.shr_cl(X64_RDX)
            a.mov_imm64(X64_RCX, 64); a.sub_rr(X64_RCX, X64_R10)
            a.mov_rr(X64_RSI, X64_R9); a.shl_cl(X64_RSI)
            a.or_rr(X64_RAX, X64_RSI)
            a.jmp(l_dn)
            a.bind(l_ge64)
            a.mov_rr(X64_RCX, X64_R10); a.sub_ri(X64_RCX, 64)
            a.mov_rr(X64_RAX, X64_R9); a.shr_cl(X64_RAX)
            a.mov_imm64(X64_RDX, 0)
            a.jmp(l_dn)
            a.bind(l_z)
            a.mov_rr(X64_RAX, X64_R8); a.mov_rr(X64_RDX, X64_R9)
            a.bind(l_dn)
          elsif op == :ashr
            l_z = a.new_label(); l_ge64 = a.new_label(); l_dn = a.new_label()
            a.cmp_ri(X64_R10, 0); a.jcc(XCC_E, l_z)
            a.cmp_ri(X64_R10, 64); a.jcc(XCC_AE, l_ge64)
            a.mov_rr(X64_RCX, X64_R10)
            a.mov_rr(X64_RAX, X64_R8); a.shr_cl(X64_RAX)
            a.mov_rr(X64_RDX, X64_R9); a.sar_cl(X64_RDX)
            a.mov_imm64(X64_RCX, 64); a.sub_rr(X64_RCX, X64_R10)
            a.mov_rr(X64_RSI, X64_R9); a.shl_cl(X64_RSI)
            a.or_rr(X64_RAX, X64_RSI)
            a.jmp(l_dn)
            a.bind(l_ge64)
            a.mov_rr(X64_RCX, X64_R10); a.sub_ri(X64_RCX, 64)
            a.mov_rr(X64_RAX, X64_R9); a.sar_cl(X64_RAX)
            a.mov_rr(X64_RDX, X64_R9); a.sar_ri(X64_RDX, 63)
            a.jmp(l_dn)
            a.bind(l_z)
            a.mov_rr(X64_RAX, X64_R8); a.mov_rr(X64_RDX, X64_R9)
            a.bind(l_dn)
          elsif op == :urem
            emit_udivrem_i128()
          elsif op == :udiv
            emit_udivrem_i128()
            a.mov_rr(X64_RAX, X64_R8); a.mov_rr(X64_RDX, X64_R9)
          elsif op == :sdiv
            emit_sdivrem_i128(false)
          elsif op == :srem
            emit_sdivrem_i128(true)
          store_val128(ins.dst, X64_RAX, X64_RDX)
        elsif @do_peephole && (ty == LLTY_I64 || ty == LLTY_PTR) && ins.k1 == LLOP_IMM && (op == :add || op == :sub || op == :and || op == :or || op == :xor) && x64_fits_i32?(ins.v1)
          load_op64(X64_RAX, ins.k0, ins.v0, ty)
          a.add_ri(X64_RAX, ins.v1) if op == :add
          a.sub_ri(X64_RAX, ins.v1) if op == :sub
          a.and_ri(X64_RAX, ins.v1) if op == :and
          a.or_ri(X64_RAX, ins.v1)  if op == :or
          a.xor_ri(X64_RAX, ins.v1) if op == :xor
          store_val64(ins.dst, X64_RAX)
        elsif (ty == LLTY_I64 || ty == LLTY_PTR) && ins.k1 == LLOP_IMM && (op == :shl || op == :lshr) && (ins.v1 >= 64 || ins.v1 < 0)
          a.mov_imm64(X64_RAX, 0)
          store_val64(ins.dst, X64_RAX)
        elsif @do_peephole && (ty == LLTY_I64 || ty == LLTY_PTR) && ins.k1 == LLOP_IMM && (op == :shl || op == :lshr || op == :ashr) && ins.v1 >= 0 && ins.v1 <= 63
          load_op64(X64_RAX, ins.k0, ins.v0, ty)
          a.shl_ri(X64_RAX, ins.v1) if op == :shl
          a.shr_ri(X64_RAX, ins.v1) if op == :lshr
          a.sar_ri(X64_RAX, ins.v1) if op == :ashr
          store_val64(ins.dst, X64_RAX)
        elsif op == :sdiv || op == :srem || op == :udiv || op == :urem
          if op == :sdiv || op == :srem
            load_signed64(X64_RAX, ins.k0, ins.v0, ty)
            load_signed64(X64_RCX, ins.k1, ins.v1, ty)
            a.cqo()
            a.idiv_r(X64_RCX)
          else
            load_op64(X64_RAX, ins.k0, ins.v0, ty)
            load_op64(X64_RCX, ins.k1, ins.v1, ty)
            a.mov_imm64(X64_RDX, 0)
            a.div_r(X64_RCX)
          result = (op == :srem || op == :urem) ? X64_RDX : X64_RAX
          a.and_ri(result, 1) if ty == LLTY_I1
          a.movzx_8_64(result, result) if ty == LLTY_I8
          a.movzx_16_64(result, result) if ty == LLTY_I16
          a.mov_rr32(result, result) if ty == LLTY_I32
          store_val64(ins.dst, result)
        else
          load_op64(X64_RAX, ins.k0, ins.v0, ty)
          load_op64(X64_RCX, ins.k1, ins.v1, ty)
          if ty == LLTY_I32
            if op == :add
              a.add_rr32(X64_RAX, X64_RCX)
            elsif op == :sub
              a.sub_rr32(X64_RAX, X64_RCX)
            elsif op == :mul
              a.imul_rr32(X64_RAX, X64_RCX)
            elsif op == :and
              a.and_rr32(X64_RAX, X64_RCX)
            elsif op == :or
              a.or_rr32(X64_RAX, X64_RCX)
            elsif op == :xor
              a.xor_rr32(X64_RAX, X64_RCX)
            elsif op == :shl
              a.shl_cl32(X64_RAX)
            elsif op == :ashr
              a.sar_cl32(X64_RAX)
            elsif op == :lshr
              a.shr_cl32(X64_RAX)
          else
            if op == :add
              a.add_rr(X64_RAX, X64_RCX)
            elsif op == :sub
              a.sub_rr(X64_RAX, X64_RCX)
            elsif op == :mul
              a.imul_rr(X64_RAX, X64_RCX)
            elsif op == :and
              a.and_rr(X64_RAX, X64_RCX)
            elsif op == :or
              a.or_rr(X64_RAX, X64_RCX)
            elsif op == :xor
              a.xor_rr(X64_RAX, X64_RCX)
            elsif op == :shl
              a.and_ri(X64_RCX, ty == LLTY_I8 ? 7 : (ty == LLTY_I16 ? 15 : 63))
              a.shl_cl(X64_RAX)
            elsif op == :ashr
              a.movsx_8_64(X64_RAX, X64_RAX)  if ty == LLTY_I8
              a.movsx_16_64(X64_RAX, X64_RAX) if ty == LLTY_I16
              a.and_ri(X64_RCX, ty == LLTY_I8 ? 7 : (ty == LLTY_I16 ? 15 : 63))
              a.sar_cl(X64_RAX)
            elsif op == :lshr
              a.movzx_8_64(X64_RAX, X64_RAX)  if ty == LLTY_I8
              a.movzx_16_64(X64_RAX, X64_RAX) if ty == LLTY_I16
              a.and_ri(X64_RCX, ty == LLTY_I8 ? 7 : (ty == LLTY_I16 ? 15 : 63))
              a.shr_cl(X64_RAX)
            a.and_ri(X64_RAX, 1)             if ty == LLTY_I1
            a.movzx_8_64(X64_RAX, X64_RAX)   if ty == LLTY_I8
            a.movzx_16_64(X64_RAX, X64_RAX)  if ty == LLTY_I16
          store_val64(ins.dst, X64_RAX)
      elsif op == :fadd || op == :fsub || op == :fmul || op == :fdiv || op == :frem
        load_op_fp(X64_XMM0, ins.k0, ins.v0, ins.ty)
        load_op_fp(X64_XMM1, ins.k1, ins.v1, ins.ty)
        if op == :frem
          fn = ins.ty == LLTY_F32 ? "fmodf" : "fmod"
          @mod_info.intern_sym(fn, LLSYM_EXT_FN)
          a.call_sym(fn)
        elsif ins.ty == LLTY_F32
          a.addss_rr(X64_XMM0, X64_XMM1) if op == :fadd
          a.subss_rr(X64_XMM0, X64_XMM1) if op == :fsub
          a.mulss_rr(X64_XMM0, X64_XMM1) if op == :fmul
          a.divss_rr(X64_XMM0, X64_XMM1) if op == :fdiv
        elsif ins.ty == LLTY_F64
          a.addsd_rr(X64_XMM0, X64_XMM1) if op == :fadd
          a.subsd_rr(X64_XMM0, X64_XMM1) if op == :fsub
          a.mulsd_rr(X64_XMM0, X64_XMM1) if op == :fmul
          a.divsd_rr(X64_XMM0, X64_XMM1) if op == :fdiv
        else
          raise "Cinder x86_64: unsupported arithmetic type " + ins.ty.to_s()
        store_val_fp(ins.dst, X64_XMM0)
      elsif op == :icmp
        ty = ins.ty
        if ty == LLTY_I128
          load_op128(X64_R8, X64_R9, ins.k0, ins.v0)
          load_op128(X64_R10, X64_R11, ins.k1, ins.v1)
          p = ins.pred
          if p == :slt
            a.sub_rr(X64_R8, X64_R10); a.sbb_rr(X64_R9, X64_R11); a.setcc_zext(XCC_L, X64_RAX)
          elsif p == :sge
            a.sub_rr(X64_R8, X64_R10); a.sbb_rr(X64_R9, X64_R11); a.setcc_zext(XCC_GE, X64_RAX)
          elsif p == :sgt
            a.sub_rr(X64_R10, X64_R8); a.sbb_rr(X64_R11, X64_R9); a.setcc_zext(XCC_L, X64_RAX)
          elsif p == :sle
            a.sub_rr(X64_R10, X64_R8); a.sbb_rr(X64_R11, X64_R9); a.setcc_zext(XCC_GE, X64_RAX)
          elsif p == :ult
            a.sub_rr(X64_R8, X64_R10); a.sbb_rr(X64_R9, X64_R11); a.setcc_zext(XCC_B, X64_RAX)
          elsif p == :uge
            a.sub_rr(X64_R8, X64_R10); a.sbb_rr(X64_R9, X64_R11); a.setcc_zext(XCC_AE, X64_RAX)
          elsif p == :ugt
            a.sub_rr(X64_R10, X64_R8); a.sbb_rr(X64_R11, X64_R9); a.setcc_zext(XCC_B, X64_RAX)
          elsif p == :ule
            a.sub_rr(X64_R10, X64_R8); a.sbb_rr(X64_R11, X64_R9); a.setcc_zext(XCC_AE, X64_RAX)
          elsif p == :eq
            a.xor_rr(X64_R8, X64_R10); a.xor_rr(X64_R9, X64_R11); a.or_rr(X64_R8, X64_R9)
            a.cmp_ri(X64_R8, 0); a.setcc_zext(XCC_E, X64_RAX)
          else
            a.xor_rr(X64_R8, X64_R10); a.xor_rr(X64_R9, X64_R11); a.or_rr(X64_R8, X64_R9)
            a.cmp_ri(X64_R8, 0); a.setcc_zext(XCC_NE, X64_RAX)
          store_val64(ins.dst, X64_RAX)
        else
          load_op64(X64_RAX, ins.k0, ins.v0, ty)
          if @do_peephole && (ty == LLTY_I64 || ty == LLTY_PTR) && ins.k1 == LLOP_IMM && x64_fits_i32?(ins.v1)
            a.cmp_ri(X64_RAX, ins.v1)
          else
            load_op64(X64_RCX, ins.k1, ins.v1, ty)
            if ty == LLTY_I8
              is_s = ins.pred == :slt || ins.pred == :sle || ins.pred == :sgt || ins.pred == :sge
              if is_s
                a.movsx_8_64(X64_RAX, X64_RAX); a.movsx_8_64(X64_RCX, X64_RCX)
              else
                a.movzx_8_64(X64_RAX, X64_RAX); a.movzx_8_64(X64_RCX, X64_RCX)
              a.cmp_rr(X64_RAX, X64_RCX)
            elsif ty == LLTY_I16
              is_s = ins.pred == :slt || ins.pred == :sle || ins.pred == :sgt || ins.pred == :sge
              if is_s
                a.movsx_16_64(X64_RAX, X64_RAX); a.movsx_16_64(X64_RCX, X64_RCX)
              else
                a.movzx_16_64(X64_RAX, X64_RAX); a.movzx_16_64(X64_RCX, X64_RCX)
              a.cmp_rr(X64_RAX, X64_RCX)
            elsif ty == LLTY_I32
              a.cmp_rr32(X64_RAX, X64_RCX)
            else
              a.cmp_rr(X64_RAX, X64_RCX)
          cc = llx64_icmp_cc(ty == LLTY_I1 ? ll_i1_icmp_pred(ins.pred) : ins.pred)
          if @do_peephole && ii < n && @fn_ir.val_uses != nil && @fn_ir.val_uses[ins.dst] == 1 && insts[ii].op == :cond_br && insts[ii].k0 == LLOP_VAL && insts[ii].v0 == ins.dst
            cbr = insts[ii]
            ii += 1
            a.jcc(cc, branch_target_label(bid, cbr.v1))
            a.jmp(branch_target_label(bid, cbr.v2))
          else
            a.setcc_zext(cc, X64_RAX)
            store_val64(ins.dst, X64_RAX)
      elsif op == :fcmp
        load_as_double(X64_XMM0, ins.k0, ins.v0, ins.ty)
        load_as_double(X64_XMM1, ins.k1, ins.v1, ins.ty)
        p = ins.pred
        # Unordered sets ZF, CF and PF. Reverse operands to use the predicates
        # that include or exclude unordered without a second comparison.
        if p == :olt || p == :ole || p == :ugt || p == :uge
          a.ucomisd_rr(X64_XMM1, X64_XMM0)
        else
          a.ucomisd_rr(X64_XMM0, X64_XMM1)
        if p == :olt || p == :ogt
          a.setcc_zext(XCC_A, X64_RAX)
        elsif p == :ole || p == :oge
          a.setcc_zext(XCC_AE, X64_RAX)
        elsif p == :ult || p == :ugt
          a.setcc_zext(XCC_B, X64_RAX)
        elsif p == :ule || p == :uge
          a.setcc_zext(XCC_BE, X64_RAX)
        elsif p == :oeq
          a.setcc_zext(XCC_E, X64_RAX)
          a.setcc_zext(XCC_NP, X64_RCX)
          a.and_rr(X64_RAX, X64_RCX)
        elsif p == :une
          a.setcc_zext(XCC_NE, X64_RAX)
          a.setcc_zext(XCC_P, X64_RCX)
          a.or_rr(X64_RAX, X64_RCX)
        elsif p == :ueq
          a.setcc_zext(XCC_E, X64_RAX)
        elsif p == :one
          a.setcc_zext(XCC_NE, X64_RAX)
        elsif p == :ord
          a.setcc_zext(XCC_NP, X64_RAX)
        elsif p == :uno
          a.setcc_zext(XCC_P, X64_RAX)
        elsif p == :true || p == :false
          a.mov_imm64(X64_RAX, p == :true ? 1 : 0)
        else
          raise "Cinder x86_64: unsupported fcmp " + p.to_s()
        store_val64(ins.dst, X64_RAX)
      elsif op == :select
        if ins.ty == LLTY_I128
          load_op64(X64_RDX, ins.k0, ins.v0, LLTY_I1)
          load_op128(X64_R8, X64_R9, ins.k1, ins.v1)
          load_op128(X64_R10, X64_R11, ins.k2, ins.v2)
          a.test_rr(X64_RDX, X64_RDX)
          a.cmovcc(XCC_E, X64_R8, X64_R10)
          a.cmovcc(XCC_E, X64_R9, X64_R11)
          store_val128(ins.dst, X64_R8, X64_R9)
        elsif ins.ty == LLTY_F64 || ins.ty == LLTY_F32 || ins.ty == LLTY_F16
          load_op_fp(X64_XMM0, ins.k1, ins.v1, ins.ty)
          load_op_fp(X64_XMM1, ins.k2, ins.v2, ins.ty)
          load_op64(X64_RDX, ins.k0, ins.v0, LLTY_I1)
          l_st = a.new_label()
          a.cmp_ri(X64_RDX, 0)
          a.jcc(XCC_NE, l_st)
          a.movsd_rr(X64_XMM0, X64_XMM1)
          a.bind(l_st)
          store_val_fp(ins.dst, X64_XMM0)
        else
          load_op64(X64_RDX, ins.k0, ins.v0, LLTY_I1)
          load_op64(X64_RAX, ins.k1, ins.v1, ins.ty)
          load_op64(X64_RCX, ins.k2, ins.v2, ins.ty)
          a.cmp_ri(X64_RDX, 0)
          a.cmovcc(XCC_E, X64_RAX, X64_RCX)
          store_val64(ins.dst, X64_RAX)
      elsif op == :sext
        load_signed64(X64_RAX, ins.k0, ins.v0, ins.ty2)
        if ins.ty == LLTY_I128
          a.cqo()
          store_val128(ins.dst, X64_RAX, X64_RDX)
        else
          store_val64(ins.dst, X64_RAX)
      elsif op == :zext
        if @do_peephole && @fn_ir.val_uses != nil && ins.ty == LLTY_I128 && ins.ty2 == LLTY_I64 && ii + 3 < n
          i1 = insts[ii]; i2 = insts[ii + 1]; i3 = insts[ii + 2]; i4 = insts[ii + 3]
          if @fn_ir.val_uses[ins.dst] == 1 && i1.op == :zext && i1.ty == LLTY_I128 && i1.ty2 == LLTY_I64 && @fn_ir.val_uses[i1.dst] == 1 && (i2.op == :mul || i2.op == :add || i2.op == :sub) && i2.ty == LLTY_I128 && @fn_ir.val_uses[i2.dst] == 1 && i2.k0 == LLOP_VAL && i2.v0 == ins.dst && i2.k1 == LLOP_VAL && i2.v1 == i1.dst && i3.op == :lshr && i3.ty == LLTY_I128 && @fn_ir.val_uses[i3.dst] == 1 && i3.k0 == LLOP_VAL && i3.v0 == i2.dst && i3.k1 == LLOP_IMM && i4.op == :trunc && i4.ty == LLTY_I64 && i4.ty2 == LLTY_I128 && i4.k0 == LLOP_VAL && i4.v0 == i3.dst && ((i2.op != :sub && i3.v1 == 64) || (i2.op == :sub && i3.v1 == 127))
            load_op64(X64_RAX, ins.k0, ins.v0, LLTY_I64)
            load_op64(X64_RCX, i1.k0, i1.v0, LLTY_I64)
            if i2.op == :mul
              a.mul1_r(X64_RCX)
              store_val64(i4.dst, X64_RDX)
            elsif i2.op == :add
              a.add_rr(X64_RAX, X64_RCX)
              a.setcc_zext(XCC_B, X64_RAX)
              store_val64(i4.dst, X64_RAX)
            else
              a.cmp_rr(X64_RAX, X64_RCX)
              a.setcc_zext(XCC_B, X64_RAX)
              store_val64(i4.dst, X64_RAX)
            ii += 4
            next
        if @do_peephole && @fn_ir.val_uses != nil && ins.ty == LLTY_I128 && ins.ty2 == LLTY_I64 && ii + 1 < n
          i1 = insts[ii]; i2 = insts[ii + 1]
          if @fn_ir.val_uses[ins.dst] == 1 && i1.op == :zext && i1.ty == LLTY_I128 && i1.ty2 == LLTY_I64 && @fn_ir.val_uses[i1.dst] == 1 && i2.op == :mul && i2.ty == LLTY_I128 && i2.k0 == LLOP_VAL && i2.v0 == ins.dst && i2.k1 == LLOP_VAL && i2.v1 == i1.dst
            load_op64(X64_RAX, ins.k0, ins.v0, LLTY_I64)
            load_op64(X64_RCX, i1.k0, i1.v0, LLTY_I64)
            a.mul1_r(X64_RCX)
            store_val128(i2.dst, X64_RAX, X64_RDX)
            ii += 2
            next
        load_op64(X64_RAX, ins.k0, ins.v0, ins.ty2)
        if ins.ty == LLTY_I128
          a.mov_imm64(X64_RDX, 0)
          store_val128(ins.dst, X64_RAX, X64_RDX)
        else
          store_val64(ins.dst, X64_RAX)
      elsif op == :trunc
        if ins.ty2 == LLTY_I128
          load_op128(X64_RAX, X64_RDX, ins.k0, ins.v0)
        else
          load_op64(X64_RAX, ins.k0, ins.v0, ins.ty2)
        a.and_ri(X64_RAX, 1)            if ins.ty == LLTY_I1
        a.movzx_8_64(X64_RAX, X64_RAX)  if ins.ty == LLTY_I8
        a.movzx_16_64(X64_RAX, X64_RAX) if ins.ty == LLTY_I16
        a.mov_rr32(X64_RAX, X64_RAX)    if ins.ty == LLTY_I32
        store_val64(ins.dst, X64_RAX)
      elsif op == :inttoptr || op == :ptrtoint
        load_op64(X64_RAX, ins.k0, ins.v0, LLTY_I64)
        store_val64(ins.dst, X64_RAX)
      elsif op == :fptrunc && ins.ty == LLTY_F16 && (ins.ty2 == LLTY_F32 || ins.ty2 == LLTY_F64)
        # Float extends exactly. Convert a double directly to avoid a
        # second rounding at binary16 midpoints, even on F16C hosts.
        load_as_double(X64_XMM0, ins.k0, ins.v0, ins.ty2)
        wire_x64_emit_f64_to_f16(a, X64_R11, X64_XMM0)
        store_val64(ins.dst, X64_R11)
      elsif op == :fpext && ins.ty2 == LLTY_F16 && (ins.ty == LLTY_F32 || ins.ty == LLTY_F64)
        if ins.k0 == LLOP_VAL
          load_op64(X64_R11, ins.k0, ins.v0, LLTY_I16)
        else
          load_op_fp(X64_XMM0, ins.k0, ins.v0)
          wire_x64_emit_f64_to_f16(a, X64_R11, X64_XMM0)
        wire_x64_emit_f16_to_f64(a, X64_XMM0, X64_R11, X64_RAX, X64_RDX)
        a.cvtsd2ss_rr(X64_XMM0, X64_XMM0) if ins.ty == LLTY_F32
        store_val_fp(ins.dst, X64_XMM0)
      elsif op == :fptrunc || op == :fpext
        load_op_fp(X64_XMM0, ins.k0, ins.v0, ins.ty2)
        if ins.ty2 == LLTY_F64 && ins.ty == LLTY_F32
          a.cvtsd2ss_rr(X64_XMM0, X64_XMM0)
        elsif ins.ty2 == LLTY_F32 && ins.ty == LLTY_F64
          a.cvtss2sd_rr(X64_XMM0, X64_XMM0)
        else
          raise "Cinder x86_64: unsupported " + op.to_s() + " from " + ins.ty2.to_s() + " to " + ins.ty.to_s()
        store_val_fp(ins.dst, X64_XMM0)
      elsif op == :bitcast
        if ins.ty == LLTY_I16 && ins.ty2 == LLTY_F16
          load_op_fp(X64_XMM0, ins.k0, ins.v0, LLTY_F16)
          a.movd_r_x(X64_RAX, X64_XMM0)
          a.movzx_16_64(X64_RAX, X64_RAX)
          store_val64(ins.dst, X64_RAX)
        elsif ins.ty == LLTY_F32 && ins.ty2 == LLTY_I32
          load_op64(X64_RAX, ins.k0, ins.v0, LLTY_I32)
          a.movd_x_r(X64_XMM0, X64_RAX)
          store_val_fp(ins.dst, X64_XMM0)
        elsif ins.ty == LLTY_I32 && ins.ty2 == LLTY_F32
          load_op_fp(X64_XMM0, ins.k0, ins.v0, LLTY_F32)
          a.movd_r_x(X64_RAX, X64_XMM0)
          store_val64(ins.dst, X64_RAX)
        elsif ins.ty == LLTY_F64 && (ins.ty2 == LLTY_I64 || ins.ty2 == LLTY_PTR)
          load_op64(X64_RAX, ins.k0, ins.v0, LLTY_I64)
          a.movq_x_r(X64_XMM0, X64_RAX)
          store_val_fp(ins.dst, X64_XMM0)
        elsif (ins.ty == LLTY_I64 || ins.ty == LLTY_PTR) && ins.ty2 == LLTY_F64
          load_op_fp(X64_XMM0, ins.k0, ins.v0, ins.ty2)
          a.movq_r_x(X64_RAX, X64_XMM0)
          store_val64(ins.dst, X64_RAX)
        else
          load_op64(X64_RAX, ins.k0, ins.v0, LLTY_I64)
          store_val64(ins.dst, X64_RAX)
      elsif op == :sitofp || op == :uitofp
        if op == :sitofp
          load_signed64(X64_RAX, ins.k0, ins.v0, ins.ty2)
        else
          load_op64(X64_RAX, ins.k0, ins.v0, ins.ty2)
        single = ins.ty == LLTY_F32
        if op == :uitofp && ins.ty2 == LLTY_I64
          # Halve with a sticky bit, convert directly at the requested precision,
          # and double the result when the high bit was set.
          l_low = a.new_label()
          l_done = a.new_label()
          a.test_rr(X64_RAX, X64_RAX)
          a.jcc(XCC_NS, l_low)
          a.mov_rr(X64_RCX, X64_RAX)
          a.shr_ri(X64_RAX, 1)
          a.and_ri(X64_RCX, 1)
          a.or_rr(X64_RAX, X64_RCX)
          single ? a.cvtsi2ss_x_r64(X64_XMM0, X64_RAX) : a.cvtsi2sd_x_r64(X64_XMM0, X64_RAX)
          single ? a.addss_rr(X64_XMM0, X64_XMM0) : a.addsd_rr(X64_XMM0, X64_XMM0)
          a.jmp(l_done)
          a.bind(l_low)
        single ? a.cvtsi2ss_x_r64(X64_XMM0, X64_RAX) : a.cvtsi2sd_x_r64(X64_XMM0, X64_RAX)
        a.bind(l_done) if op == :uitofp && ins.ty2 == LLTY_I64
        store_val_fp(ins.dst, X64_XMM0)
      elsif op == :fptosi
        load_as_double(X64_XMM0, ins.k0, ins.v0, ins.ty2)
        ins.ty == LLTY_I32 ? a.cvttsd2si_r32_x(X64_RAX, X64_XMM0) : a.cvttsd2si_r64_x(X64_RAX, X64_XMM0)
        store_val64(ins.dst, X64_RAX)
      elsif op == :fptoui
        # Handle unsigned 64-bit doubles >= 2^63 cleanly!
        load_as_double(X64_XMM0, ins.k0, ins.v0, ins.ty2)
        if ins.ty == LLTY_I32
          a.cvttsd2si_r64_x(X64_RAX, X64_XMM0)
          a.mov_rr32(X64_RAX, X64_RAX)
        else
          a.mov_imm64(X64_RCX, 0x43E0000000000000)   # 2^63 in IEEE 754 f64
          a.movq_x_r(X64_XMM1, X64_RCX)
          l_big = a.new_label(); l_fd = a.new_label()
          a.ucomisd_rr(X64_XMM0, X64_XMM1)
          a.jcc(XCC_AE, l_big)
          a.cvttsd2si_r64_x(X64_RAX, X64_XMM0)
          a.jmp(l_fd)
          a.bind(l_big)
          a.subsd_rr(X64_XMM0, X64_XMM1)
          a.cvttsd2si_r64_x(X64_RAX, X64_XMM0)
          a.mov_imm64(X64_RCX, -9223372036854775808)
          a.xor_rr(X64_RAX, X64_RCX)
          a.bind(l_fd)
        store_val64(ins.dst, X64_RAX)
      elsif op == :pack_ov64
        load_op64(X64_RAX, ins.k0, ins.v0, LLTY_I64)
        load_op64(X64_RCX, ins.k1, ins.v1, LLTY_I1)
        store_val128(ins.dst, X64_RAX, X64_RCX)
      elsif op == :extractvalue || op == :extractelement
        off = slot_sp_off(ins.v0) + ins.v1 * 8
        a.load64(X64_RAX, X64_RSP, off)
        store_val64(ins.dst, X64_RAX)
      elsif op == :fence
        a.mfence()
      elsif op == :atomicrmw || op == :cmpxchg
        emit_atomic(ins)
      elsif op == :intrinsic
        intr = ins.pred
        cargs = ins.extra
        if intr == "smul.with.overflow.i64" || intr == "sadd.with.overflow.i64" || intr == "ssub.with.overflow.i64"
          load_op64(X64_RAX, cargs[0][1], cargs[0][2], LLTY_I64)
          load_op64(X64_RCX, cargs[1][1], cargs[1][2], LLTY_I64)
          a.imul1_r(X64_RCX) if intr == "smul.with.overflow.i64"
          a.add_rr(X64_RAX, X64_RCX) if intr == "sadd.with.overflow.i64"
          a.sub_rr(X64_RAX, X64_RCX) if intr == "ssub.with.overflow.i64"
          a.setcc_zext(XCC_O, X64_RCX)
          store_val128(ins.dst, X64_RAX, X64_RCX)
        elsif intr == "fshl.i64" || intr == "fshr.i64" || intr == "fshl.i32" || intr == "fshr.i32"
          left = intr.starts_with?("fshl.")
          hi = cargs[left ? 0 : 1]
          lo = cargs[left ? 1 : 0]
          load_op64(X64_RAX, hi[1], hi[2], ins.ty)
          load_op64(X64_RDX, lo[1], lo[2], ins.ty)
          load_op64(X64_RCX, cargs[2][1], cargs[2][2], ins.ty)
          a.funnel_cl(X64_RAX, X64_RDX, left, ins.ty)
          store_val64(ins.dst, X64_RAX)
        elsif intr == "fptosi.sat.i32.f64" || intr == "fptosi.sat.i32.f32"
          load_as_double(X64_XMM0, cargs[0][1], cargs[0][2], cargs[0][0])
          # CVTTSD2SI already returns INT_MIN for negative overflow. Clamp
          # positive overflow to INT_MAX and override unordered with zero.
          a.cvttsd2si_r32_x(X64_RAX, X64_XMM0)
          a.mov_imm64(X64_RCX, 2147483647)
          a.cvtsi2sd_x_r64(X64_XMM1, X64_RCX)
          a.mov_imm64(X64_RDX, 0)
          a.ucomisd_rr(X64_XMM0, X64_XMM1)
          a.cmovcc(XCC_A, X64_RAX, X64_RCX)
          a.cmovcc(XCC_P, X64_RAX, X64_RDX)
          store_val64(ins.dst, X64_RAX)
        elsif intr == "bswap.i16" || intr == "bswap.i32" || intr == "bswap.i64"
          load_op64(X64_RAX, cargs[0][1], cargs[0][2], LLTY_I64)
          a.bswap_r(X64_RAX, ins.ty)
          store_val64(ins.dst, X64_RAX)
        elsif intr == "cttz.i64" || intr == "cttz.i32" || intr == "cttz.i8"
          # BSF leaves the destination undefined on zero. Select the width.
          load_op64(X64_RCX, cargs[0][1], cargs[0][2], LLTY_I64)
          a.mov_rr32(X64_RCX, X64_RCX) if ins.ty == LLTY_I32
          a.movzx_8_64(X64_RCX, X64_RCX) if ins.ty == LLTY_I8
          a.mov_imm64(X64_RDX, ins.ty)
          a.bsf_r(X64_RAX, X64_RCX)
          a.test_rr(X64_RCX, X64_RCX)
          a.cmovcc(XCC_E, X64_RAX, X64_RDX)
          store_val64(ins.dst, X64_RAX)
        elsif ll_integer_abs?(intr)
          load_signed64(X64_RAX, cargs[0][1], cargs[0][2], ins.ty)
          a.mov_rr(X64_RCX, X64_RAX)
          a.neg_r(X64_RAX)
          a.cmovcc(XCC_S, X64_RAX, X64_RCX)
          store_val64(ins.dst, X64_RAX)
        elsif intr == "ctlz.i64" || intr == "ctlz.i32"
          load_op64(X64_RCX, cargs[0][1], cargs[0][2], LLTY_I64)
          a.mov_rr32(X64_RCX, X64_RCX) if ins.ty == LLTY_I32
          l_z = a.new_label(); l_dn = a.new_label()
          a.test_rr(X64_RCX, X64_RCX)
          a.jcc(XCC_E, l_z)
          a.bsr_r(X64_RAX, X64_RCX)
          a.xor_ri(X64_RAX, ins.ty - 1)
          a.jmp(l_dn)
          a.bind(l_z)
          a.mov_imm64(X64_RAX, ins.ty)
          a.bind(l_dn)
          store_val64(ins.dst, X64_RAX)
        elsif intr == "ctpop.i64" || intr == "ctpop.i32"
          # SWAR 64-bit popcount (100% baseline x86_64-v1 compatible!)
          load_op64(X64_RAX, cargs[0][1], cargs[0][2], LLTY_I64)
          a.mov_rr32(X64_RAX, X64_RAX) if ins.ty == LLTY_I32
          a.mov_rr(X64_RCX, X64_RAX); a.shr_ri(X64_RCX, 1)
          a.mov_imm64(X64_RDX, 0x5555555555555555); a.and_rr(X64_RCX, X64_RDX); a.sub_rr(X64_RAX, X64_RCX)
          a.mov_imm64(X64_RDX, 0x3333333333333333)
          a.mov_rr(X64_RCX, X64_RAX); a.shr_ri(X64_RCX, 2); a.and_rr(X64_RAX, X64_RDX); a.and_rr(X64_RCX, X64_RDX); a.add_rr(X64_RAX, X64_RCX)
          a.mov_rr(X64_RCX, X64_RAX); a.shr_ri(X64_RCX, 4); a.add_rr(X64_RAX, X64_RCX)
          a.mov_imm64(X64_RDX, 0x0F0F0F0F0F0F0F0F); a.and_rr(X64_RAX, X64_RDX)
          a.mov_imm64(X64_RDX, 0x0101010101010101); a.imul_rr(X64_RAX, X64_RDX); a.shr_ri(X64_RAX, 56)
          store_val64(ins.dst, X64_RAX)
        elsif intr == "sqrt.f64"
          load_op_fp(X64_XMM0, cargs[0][1], cargs[0][2])
          a.sqrtsd_rr(X64_XMM0, X64_XMM0)
          store_val_fp(ins.dst, X64_XMM0)
        elsif intr == "fmuladd.f64" || intr == "fma.f64" || intr == "fmuladd.f32" || intr == "fma.f32"
          ty = cargs[0][0]
          load_op_fp(X64_XMM0, cargs[0][1], cargs[0][2], ty)
          load_op_fp(X64_XMM1, cargs[1][1], cargs[1][2], ty)
          load_op_fp(X64_XMM2, cargs[2][1], cargs[2][2], ty)
          # llvm.fma requires a single rounding. llvm.fmuladd also
          # permits a split operation when the target lacks FMA3.
          cpu = @opt_cfg.cpu()
          if cpu.arch == "x86_64" && cpu.has?("avx") && cpu.has?("fma")
            a.vfmadd132_scalar(X64_XMM0, X64_XMM1, X64_XMM2, ty == LLTY_F32)
          elsif intr == "fma.f64" || intr == "fma.f32"
            fn_m = ty == LLTY_F32 ? "fmaf" : "fma"
            @mod_info.intern_sym(fn_m, LLSYM_EXT_FN)
            a.call_sym(fn_m)
          elsif ty == LLTY_F32
            a.mulss_rr(X64_XMM0, X64_XMM1)
            a.addss_rr(X64_XMM0, X64_XMM2)
          else
            a.mulsd_rr(X64_XMM0, X64_XMM1)
            a.addsd_rr(X64_XMM0, X64_XMM2)
          store_val_fp(ins.dst, X64_XMM0)
        elsif intr == "frameaddress.p0"
          a.mov_rr(X64_RAX, X64_RBP)
          store_val64(ins.dst, X64_RAX)
        elsif intr == "threadlocal.address.p0"
          load_op64(X64_RAX, cargs[0][1], cargs[0][2], LLTY_PTR)
          store_val64(ins.dst, X64_RAX)
        elsif intr == "sin.f64" || intr == "cos.f64" || intr == "tan.f64" || intr == "exp.f64" || intr == "log.f64" || intr == "floor.f64" || intr == "ceil.f64" || intr == "round.f64" || intr == "trunc.f64" || intr == "fabs.f64"
          load_op_fp(X64_XMM0, cargs[0][1], cargs[0][2])
          fn_m = intr.slice(0, intr.size() - 4)
          @mod_info.intern_sym(fn_m, LLSYM_EXT_FN)
          a.call_sym(fn_m)
          store_val_fp(ins.dst, X64_XMM0)
        elsif intr == "pow.f64"
          load_op_fp(X64_XMM0, cargs[0][1], cargs[0][2])
          load_op_fp(X64_XMM1, cargs[1][1], cargs[1][2])
          @mod_info.intern_sym("pow", LLSYM_EXT_FN)
          a.call_sym("pow")
          store_val_fp(ins.dst, X64_XMM0)
        elsif intr == "minimum.f64" || intr == "minnum.f64" || intr == "minimumnum.f64" || intr == "maximum.f64" || intr == "maxnum.f64" || intr == "maximumnum.f64"
          load_op_fp(X64_XMM0, cargs[0][1], cargs[0][2])
          load_op_fp(X64_XMM1, cargs[1][1], cargs[1][2])
          fn_mm = intr.starts_with?("min") ? "fmin" : "fmax"
          @mod_info.intern_sym(fn_mm, LLSYM_EXT_FN)
          a.call_sym(fn_mm)
          store_val_fp(ins.dst, X64_XMM0)
        elsif intr == "memcpy.p0.p0.i64" || intr == "memmove.p0.p0.i64"
          load_op64(X64_RDI, cargs[0][1], cargs[0][2], LLTY_PTR)
          load_op64(X64_RSI, cargs[1][1], cargs[1][2], LLTY_PTR)
          load_op64(X64_RDX, cargs[2][1], cargs[2][2], LLTY_I64)
          fn_m = intr == "memcpy.p0.p0.i64" ? "memcpy" : "memmove"
          @mod_info.intern_sym(fn_m, LLSYM_EXT_FN)
          a.call_sym(fn_m)
        elsif intr == "memset.p0.i64"
          load_op64(X64_RDI, cargs[0][1], cargs[0][2], LLTY_PTR)
          load_op64(X64_RSI, cargs[1][1], cargs[1][2], LLTY_I8)
          a.movzx_8_64(X64_RSI, X64_RSI)
          load_op64(X64_RDX, cargs[2][1], cargs[2][2], LLTY_I64)
          @mod_info.intern_sym("memset", LLSYM_EXT_FN)
          a.call_sym("memset")
        elsif intr == "trap" || intr == "debugtrap"
          a.ud2()
        elsif !ll_hint_intrinsic?(intr)
          raise "Cinder x86_64: unsupported intrinsic llvm." + intr + " in " + @fn_ir.name
      elsif op == :call
        cargs = ins.extra
        slab_puts_off = -1
        if @do_peephole && ins.dst < 0 && ins.k0 == LLOP_SYM && @mod_info.sym_list[ins.v0] == "w_puts" && cargs.size() == 1 && cargs[0][1] == LLOP_IMM
          slab_puts_off = ll_slab_puts_offset(@mod_info, @rodata_buf, cargs[0][2])
        if slab_puts_off >= 0
          a.addr_sym_local(X64_RDI, "__static_slab", slab_puts_off)
          @mod_info.intern_sym("puts", LLSYM_EXT_FN)
          a.call_sym("puts")
        else
          place_args(cargs)
          n_fp = 0
          ai = 0
          while ai < cargs.size()
            at = @arg_places[ai]
            if at >= X64_ARG_STACK
              ca = cargs[ai]
              to = (at - X64_ARG_STACK) * 8
              if ca[0] == LLTY_F64 || ca[0] == LLTY_F32 || ca[0] == LLTY_F16
                load_op_fp(X64_XMM7, ca[1], ca[2], ca[0])
                a.movsd_store(X64_XMM7, X64_RSP, to)
              elsif ca[0] == LLTY_I128
                load_op128(X64_RAX, X64_RDX, ca[1], ca[2])
                a.store64(X64_RAX, X64_RSP, to)
                a.store64(X64_RDX, X64_RSP, to + 8)
              else
                load_op64(X64_RAX, ca[1], ca[2], ca[0])
                a.store64(X64_RAX, X64_RSP, to)
            ai += 1

          # Load indirect callee into R10 before populating arg registers
          if ins.k0 != LLOP_SYM
            load_op64(X64_R10, ins.k0, ins.v0, LLTY_PTR)

          ai = 0
          while ai < cargs.size()
            at = @arg_places[ai]
            if at >= X64_ARG_FP && at < X64_ARG_STACK
              load_op_fp(at - X64_ARG_FP, cargs[ai][1], cargs[ai][2], cargs[ai][0])
              n_fp += 1
            ai += 1

          ai = cargs.size() - 1
          while ai >= 0
            at = @arg_places[ai]
            ca = cargs[ai]
            if at < X64_ARG_FP
              if ca[0] == LLTY_I128
                load_op128(X64_ARG_REGS[at], X64_ARG_REGS[at + 1], ca[1], ca[2])
              else
                load_op64(X64_ARG_REGS[at], ca[1], ca[2], ca[0])
            ai -= 1

          # Set AL = # of XMM register args (System V varargs convention — e.g. snprintf / printf in runtime!)
          a.mov_imm64(X64_RAX, n_fp) if n_fp > 0 || ins.k0 == LLOP_SYM

          a.site = ins.at
          if ins.k0 == LLOP_SYM
            a.call_sym(@mod_info.sym_list[ins.v0])
          else
            a.call_r(X64_R10)
          a.site = nil

          if ins.dst >= 0 && ins.ty != LLTY_VOID
            if ins.ty == LLTY_I128
              store_val128(ins.dst, X64_RAX, X64_RDX)
            elsif ins.ty == LLTY_HFA2D
              off_h = slot_sp_off(ins.dst)
              a.movsd_store(X64_XMM0, X64_RSP, off_h)
              a.movsd_store(X64_XMM1, X64_RSP, off_h + 8)
            elsif ins.ty == LLTY_F64 || ins.ty == LLTY_F32 || ins.ty == LLTY_F16
              store_val_fp(ins.dst, X64_XMM0)
            else
              store_val64(ins.dst, X64_RAX)
      elsif op == :br
        a.jmp(branch_target_label(bid, ins.v0))
      elsif op == :cond_br
        load_op64(X64_RAX, ins.k0, ins.v0, LLTY_I1)
        a.cmp_ri(X64_RAX, 0)
        a.jcc(XCC_NE, branch_target_label(bid, ins.v1))
        a.jmp(branch_target_label(bid, ins.v2))
      elsif op == :switch
        load_op64(X64_RAX, ins.k0, ins.v0, ins.ty)
        cases = ins.extra
        ci = 0
        while ci < cases.size()
          cv = cases[ci][0]
          cb = cases[ci][1]
          if x64_fits_i32?(cv)
            a.cmp_ri(X64_RAX, cv)
          else
            a.mov_imm64(X64_RCX, cv)
            a.cmp_rr(X64_RAX, X64_RCX)
          a.jcc(XCC_E, branch_target_label(bid, cb))
          ci += 1
        a.jmp(branch_target_label(bid, ins.v1))
      elsif op == :ret_void
        a.jmp(@l_epi)
      elsif op == :ret
        if ins.ty == LLTY_I128
          load_op128(X64_RAX, X64_RDX, ins.k0, ins.v0)
        elsif ins.ty == LLTY_F64 || ins.ty == LLTY_F32 || ins.ty == LLTY_F16
          load_op_fp(X64_XMM0, ins.k0, ins.v0, ins.ty)
        else
          load_op64(X64_RAX, ins.k0, ins.v0, ins.ty)
        a.jmp(@l_epi)
      elsif op == :unreachable
        a.ud2()
      elsif op == :call_asm && ins.extra[0] == "pause" && ins.dst < 0 && ins.extra[1].size() == 0
        a.pause()
      elsif op == :call_asm && ins.extra[0] == ""
        if ins.dst >= 0 && ins.extra[1].size() > 0
          arg = ins.extra[1][0]
          load_op64(X64_RAX, arg[1], arg[2], arg[0])
          store_val64(ins.dst, X64_RAX)
      else
        raise "Cinder x86_64: unsupported instruction " + op.to_s() + " in " + @fn_ir.name
    nil

  -> compile
    compute_layout()
    bi = 0
    while bi < @fn_ir.blocks.size()
      @blk_labels.push(@a.new_label())
      bi += 1
    @l_epi = @a.new_label()
    emit_prologue()
    bi = 0
    while bi < @fn_ir.blocks.size()
      @a.bind(@blk_labels[bi])
      emit_block(bi, @fn_ir.blocks[bi])
      bi += 1
    emit_phi_edge_thunks()
    emit_epilogue()
    if !@a.patch_fixups()
      raise "Cinder LL->X64 fixup failed in function " + @fn_ir.name
    @a

-> llx64_emit_func_to_writer(writer, fn_ir, fa, fn_offsets, ref_syms)
  writer.text.align_to(16, 0x90)
  fn_off = writer.text.len
  fn_sz = fa.byte_len()
  writer.text.put_buf(fa.buf)
  fn_offsets[fn_ir.name] = [fn_off, fn_sz]
  writer.define_sym(fn_ir.name, ESEC_TEXT, fn_off, fn_sz, fn_ir.is_internal ? ESYM_LOCAL : ESYM_GLOBAL, ESTT_FUNC)
  ri = 0
  while ri < fa.rel_off.size()
    rsym = fa.rel_sym[ri]
    if fa.rel_kind[ri] == CREL_SITE
      writer.sites.push([fn_ir.name, fa.rel_off[ri], rsym, fa.rel_add[ri]])
      ri += 1
      next
    ref_syms[rsym] = true
    writer.add_text_reloc(fn_off + fa.rel_off[ri], rsym, fa.rel_kind[ri], fa.rel_add[ri])
    ri += 1
  nil

-> llx64_assemble_mod_asm(mod_info, writer, fn_offsets)
  return nil if mod_info.mod_asm_lines.size() == 0
  a = CinderX64.new(256)
  st = X64AsmState.new(a)
  st.assemble_text(mod_info.mod_asm_lines.map(-> (line) a64_asm_unescape(line, nil)).join("\n"))
  writer.text.align_to(64, 0x90)
  base_off = writer.text.len
  writer.text.put_buf(a.buf)
  st.def_syms.each -> (sym)
    writer.define_sym(sym[0], ESEC_TEXT, base_off + sym[1], 0, st.globl_syms[sym[0]] == true ? ESYM_GLOBAL : ESYM_LOCAL, ESTT_FUNC)
    fn_offsets[sym[0]] = [base_off + sym[1], 0]
  nil

-> cinder_compile_ll_x64(src, opt_cfg = nil)
  cfg = opt_cfg != nil ? opt_cfg : cinder_opt_from_env(2)
  src = src + "                        " if cinder_blen(src) <= 16
  writer = Elf64Writer.new(ELF_EM_X86_64)
  mod_info = ll_scan_module_and_emit_globals(src, writer, false)
  src_ptr = cinder_heap_str_ptr(wvalue_bits(src) ## i64)
  inl_ctx = LLInlineContext.new(src, src_ptr, mod_info, cfg)
  if cfg.opt_level >= 1 && (cfg.pass_enabled?("ipa-sccp") || cfg.lto_enabled?())
    ll_build_ipa_summaries(src, src_ptr, mod_info, inl_ctx, cfg)

  fn_offsets = {}
  ref_syms = {}
  mod_info.used_syms.each ->(unm) ref_syms[unm] = true
  mod_info.aliases.each ->(al) ref_syms[al[1]] = true
  writer.ro_rel_sym.each   ->(rs) ref_syms[rs] = true
  writer.data_rel_sym.each ->(rs) ref_syms[rs] = true

  llx64_assemble_mod_asm(mod_info, writer, fn_offsets)

  drop_dead_int = !cfg.debug && cfg.pass_enabled?("dce")
  deferred_spans = []
  fi = 0
  while fi < mod_info.fn_spans.size()
    span = mod_info.fn_spans[fi]
    hdr = span[0]
    is_int_hdr = hdr.index(" internal ") != nil || hdr.index(" private ") != nil
    if drop_dead_int && is_int_hdr
      deferred_spans.push(span)
    else
      fn_ir = ll_parse_function(src, src_ptr, mod_info, span, false)
      ll_opt_function(fn_ir, inl_ctx, cfg)
      fc = LLX64FuncCompiler.new(fn_ir, mod_info, cfg, writer.rodata)
      fa = fc.compile()
      llx64_emit_func_to_writer(writer, fn_ir, fa, fn_offsets, ref_syms)
    fi += 1

  deferred_done = Array.new(deferred_spans.size(), false)
  progress = true
  while progress
    progress = false
    di = 0
    while di < deferred_spans.size()
      if !deferred_done[di]
        dspan = deferred_spans[di]
        dhdr = dspan[0]
        dat = ll_index_outside_quotes(dhdr, 64, 0)
        dlp = ll_index_outside_quotes(dhdr, 40, dat)
        dnm = ll_clean_sym(dhdr.slice(dat, dlp - dat))
        if ref_syms[dnm] == true
          deferred_done[di] = true
          progress = true
          fn_ir = ll_parse_function(src, src_ptr, mod_info, dspan, false)
          ll_opt_function(fn_ir, inl_ctx, cfg)
          fc = LLX64FuncCompiler.new(fn_ir, mod_info, cfg, writer.rodata)
          fa = fc.compile()
          llx64_emit_func_to_writer(writer, fn_ir, fa, fn_offsets, ref_syms)
      di += 1

  ai = 0
  while ai < mod_info.aliases.size()
    al_nm = mod_info.aliases[ai][0]
    tg_nm = mod_info.aliases[ai][1]
    info = fn_offsets[tg_nm]
    if info != nil
      writer.define_sym(al_nm, ESEC_TEXT, info[0], info[1], ESYM_HIDDEN, ESTT_FUNC)
    ai += 1

  ll_emit_site_table(writer, false)
  cfg.print_report("aot-x64") if cfg.print_passes
  writer
