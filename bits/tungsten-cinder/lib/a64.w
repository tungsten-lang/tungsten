# cinder/a64 — Pure-Tungsten ARM64 (AArch64) machine-code assembler.
#
# Emits 32-bit little-endian ARM64 instructions into a ByteBuf, supporting:
#   1. In-process JIT execution (local label fixups + cinder_jit_emit_buf).
#   2. Ahead-of-time Mach-O 64 & ELF64 object emission (external symbol relocations,
#      GOT loads, TLV / TLS page loads, arbitrary-size stack frame helpers, and
#      far-branch-safe conditional jumps).

use ./buf
use ./jit_mem

# ---- General-purpose registers ----
R_X0  = 0;  R_X1  = 1;  R_X2  = 2;  R_X3  = 3
R_X4  = 4;  R_X5  = 5;  R_X6  = 6;  R_X7  = 7
R_X8  = 8;  R_X9  = 9;  R_X10 = 10; R_X11 = 11
R_X12 = 12; R_X13 = 13; R_X14 = 14; R_X15 = 15
R_X16 = 16; R_X17 = 17; R_X18 = 18
R_X19 = 19; R_X20 = 20; R_X21 = 21; R_X22 = 22
R_X23 = 23; R_X24 = 24; R_X25 = 25; R_X26 = 26
R_X27 = 27; R_X28 = 28; R_FP  = 29; R_LR  = 30
R_SP  = 31; R_XZR = 31

# ---- Floating-point / NEON scalar registers (d0..d31) ----
R_D0  = 0;  R_D1  = 1;  R_D2  = 2;  R_D3  = 3
R_D4  = 4;  R_D5  = 5;  R_D6  = 6;  R_D7  = 7
R_D8  = 8;  R_D9  = 9;  R_D10 = 10; R_D11 = 11
R_D12 = 12; R_D13 = 13; R_D14 = 14; R_D15 = 15
R_D16 = 16; R_D17 = 17; R_D18 = 18; R_D19 = 19
R_D20 = 20; R_D21 = 21; R_D22 = 22; R_D23 = 23
R_D24 = 24; R_D25 = 25; R_D26 = 26; R_D27 = 27
R_D28 = 28; R_D29 = 29; R_D30 = 30; R_D31 = 31

# Offsets from here on stand for a register, not for a place in memory (see `ll_a64_vec.w`). No address may
# be formed from one.
A64_NO_OFFSET = 1 << 40

# ---- Condition codes ----
CC_EQ = 0;  CC_NE = 1
CC_HS = 2;  CC_LO = 3
CC_CS = 2;  CC_CC = 3
CC_MI = 4;  CC_PL = 5
CC_VS = 6;  CC_VC = 7
CC_HI = 8;  CC_LS = 9
CC_GE = 10; CC_LT = 11
CC_GT = 12; CC_LE = 13
CC_AL = 14

# ---- Internal label fixup kinds ----
FX_A64_B26 = 1
FX_A64_B19 = 2
FX_A64_B14 = 3
FX_A64_ADR = 4

# ---- External object relocation kinds ----
CREL_A64_BRANCH26       = 1
CREL_A64_PAGE21         = 2
CREL_A64_PAGEOFF12      = 3
CREL_A64_GOT_PAGE21     = 4
CREL_A64_GOT_PAGEOFF12  = 5
CREL_A64_TLVP_PAGE21    = 6
CREL_A64_TLVP_PAGEOFF12 = 7
CREL_A64_TLSLE_HI12     = 8
CREL_A64_TLSLE_LO12     = 9

# A logical immediate repeats a rotated run of ones. Halve the element
# while the two halves agree, then find the unique zero-to-one edge in
# that circular element. The edge gives the rotation without a search.
-> a64_encode_bitmask_imm(val, reg_bits)
  return -1 if reg_bits != 64 && reg_bits != 32
  a64_encode_bitmask_imm_w(val ## i64, reg_bits)

# A repeated byte with two runs of set bits can be built with two
# logical immediates. Return the first mask only if both halves encode.
fn a64_split_byte_mask(v) (i64) i64
  byte = v & 255
  return 0 if byte == 0 || v != byte * 0x0101010101010101
  low = byte & (0 - byte)
  first = (byte & ((byte + low) ^ -1)) * 0x0101010101010101
  return 0 if first == v || a64_encode_bitmask_imm_w(v ^ first, 64) < 0
  first

# Price the same MOVZ/MOVN, logical and MOVK alternatives as mov_imm64.
fn a64_materialization_cost(v) (i64) i64
  return 1 if v >= -65536 && v <= 65535
  zero = 0
  ones = 0
  pos = 0
  while pos < 64
    part = (v >> pos) & 65535
    zero += 1 if part == 0
    ones += 1 if part == 65535
    pos += 16
  words = 4 - (zero > ones ? zero : ones)
  return 1 if words == 1 || a64_encode_bitmask_imm_w(v, 64) >= 0
  return 2 if words > 2 && a64_split_byte_mask(v) != 0
  words

fn a64_encode_bitmask_imm_w(val, reg_bits) (i64 i64) i64
  size = reg_bits
  while size > 2
    half = size >> 1
    break if ((val ^ (val >> half)) & ((1 << half) - 1)) != 0
    size = half
  mask = size == 64 ? -1 : ((1 << size) - 1)
  elt = val & mask
  prev = (elt << 1) | ((elt >> (size - 1)) & 1)
  starts = elt & (prev ^ -1)
  return -1 if starts == 0 || (starts & (starts - 1)) != 0
  ones = BitOps.count_ones_u64(elt ## u64)
  rot = (0 - BitOps.trailing_zeros_u64(starts ## u64)) & (size - 1)
  imms = ((0 - (size << 1)) & 63) | (ones - 1)
  ((size == 64 ? 1 : 0) << 12) | (rot << 6) | imms

+ CinderA64
  ro :last_bind
  rw :loop_alignment, :function_alignment
  rw :buf, :labels, :fix_off, :fix_lbl, :fix_kind, :failed
  rw :rel_off, :rel_sym, :rel_kind, :rel_add
  rw :site   # source position of the call being emitted, or nil (see `ll_sites.w`)

  -> new(init_words = 256)
    @last_bind = -1
    @loop_alignment = 4
    @function_alignment = 8
    @buf = ByteBuf.new(init_words * 4)
    @labels = []
    @fix_off = []
    @fix_lbl = []
    @fix_kind = []
    @rel_off = []
    @rel_sym = []
    @rel_kind = []
    @rel_add = []
    @site = nil
    @failed = false

  -> len
    @buf.len >> 2

  -> byte_len
    @buf.len

  -> emit(insn)
    @buf.put_u32_le(insn)
    nil

  -> emit_u16(val)
    @buf.put_u16_le(val)
    nil

  -> align_bytes(pow2)
    # Pad with NOPs if 4-byte aligned, else zero bytes
    if (pow2 >= 4) && ((@buf.len & 3) == 0)
      while (@buf.len & (pow2 - 1)) != 0
        nop()
    else
      @buf.align_to(pow2, 0)
    nil

  -> new_label
    id = @labels.size()
    @labels.push(-1)
    id

  -> bind(lbl)
    @last_bind = @buf.len
    @labels[lbl] = @last_bind
    nil

  # Bind after the padding so the backedge never executes it. Offsets
  # for branches and relocations still come from the ordinary emitter.
  -> bind_loop(lbl)
    align_bytes(@loop_alignment) if @loop_alignment > 4
    bind(lbl)

  -> add_fix(lbl, kind)
    @fix_off.push(@buf.len)
    @fix_lbl.push(lbl)
    @fix_kind.push(kind)
    nil

  -> add_reloc(sym, kind, addend = 0)
    @rel_off.push(@buf.len)
    @rel_sym.push(sym)
    @rel_kind.push(kind)
    @rel_add.push(addend)
    nil

  # Resolve all internal label fixups in-place inside @buf. Returns true on success.
  -> patch_fixups
    return false if @failed
    i = 0
    n = @fix_off.size()
    while i < n
      off = @fix_off[i]
      lbl = @fix_lbl[i]
      k = @fix_kind[i]
      tgt = @labels[lbl]
      if tgt < 0
        @failed = true
        return false
      bdiff = tgt - off
      wdiff = bdiff >> 2
      ins = @buf.read_u32_le(off)
      if k == FX_A64_B26
        @buf.patch_u32_le(off, (ins & 0xFC000000) | (wdiff & 0x03FFFFFF))
      elsif k == FX_A64_B19
        if wdiff < -262144 || wdiff > 262143
          @failed = true
          return false
        @buf.patch_u32_le(off, (ins & 0xFF00001F) | ((wdiff & 0x7FFFF) << 5))
      elsif k == FX_A64_B14
        if wdiff < -8192 || wdiff > 8191
          @failed = true
          return false
        @buf.patch_u32_le(off, (ins & 0xFFF8001F) | ((wdiff & 0x3FFF) << 5))
      elsif k == FX_A64_ADR
        lo = bdiff & 3
        hi = (bdiff >> 2) & 0x7FFFF
        @buf.patch_u32_le(off, (ins & 0x9F00001F) | (lo << 29) | (hi << 5))
      i += 1
    true

  -> finalize
    return 0 if !patch_fixups()
    cinder_jit_emit_buf(@buf)

  # ---- External Symbol Address / Call Helpers (for Mach-O / ELF64 .o) ----

  -> bl_sym(sym)
    add_reloc(sym, CREL_A64_BRANCH26, 0)
    emit(0x94000000)
    add_reloc(@site[0], CREL_SITE, @site[1]) if @site != nil
    nil

  -> b_sym(sym)
    add_reloc(sym, CREL_A64_BRANCH26, 0)
    emit(0x14000000)

  # Materialize address of module-defined symbol (+ optional addend) into `rd`.
  -> addr_sym_local(rd, sym, addend = 0)
    add_reloc(sym, CREL_A64_PAGE21, 0)
    emit(0x90000000 | rd)
    add_reloc(sym, CREL_A64_PAGEOFF12, 0)
    emit(0x91000000 | (rd << 5) | rd)
    add_sp_imm(rd, rd, addend) if addend != 0
    nil

  # Materialize address of external symbol via GOT into `rd` (and optional + addend).
  -> addr_sym_got(rd, sym, addend = 0)
    add_reloc(sym, CREL_A64_GOT_PAGE21, 0)
    emit(0x90000000 | rd)
    add_reloc(sym, CREL_A64_GOT_PAGEOFF12, 0)
    emit(0xF9400000 | (rd << 5) | rd)
    add_sp_imm(rd, rd, addend) if addend != 0
    nil

  # ELF local-exec TLS for code linked into the main executable. The
  # linker supplies the offset from the thread pointer, including the TCB.
  -> addr_tls_elf(rd, sym, addend = 0)
    emit(0xD53BD040 | rd)  # mrs Xd, TPIDR_EL0
    add_reloc(sym, CREL_A64_TLSLE_HI12, addend)
    emit(0x91400000 | (rd << 5) | rd)  # add Xd, Xd, :tprel_hi12:sym
    add_reloc(sym, CREL_A64_TLSLE_LO12, addend)
    emit(0x91000000 | (rd << 5) | rd)  # add Xd, Xd, :tprel_lo12_nc:sym
    nil

  # Materialize macOS TLV descriptor address (`sym@TLVPPAGE` + `sym@TLVPPAGEOFF`) into `x0`,
  # then invoke `[x0]` thunk (`_tlv_bootstrap` / fast TLS getter), which preserves all regs
  # except `x0, x16, x17` and returns the thread-local base pointer in `x0`!
  -> addr_tls_macos(sym, addend = 0)
    add_reloc(sym, CREL_A64_TLVP_PAGE21, 0)
    emit(0x90000000 | R_X0)
    add_reloc(sym, CREL_A64_TLVP_PAGEOFF12, 0)
    emit(0xF9400000 | (R_X0 << 5) | R_X0)
    ldr_x(R_X16, R_X0, 0)
    blr(R_X16)
    add_sp_imm(R_X0, R_X0, addend) if addend != 0
    nil

  # ---- Moves & Immediates ----

  -> mov_r(rd, rm)
    return nil if rd == rm
    emit(0xAA0003E0 | (rm << 16) | rd)

  -> mov_w(rd, rm)
    return nil if rd == rm && false
    emit(0x2A0003E0 | (rm << 16) | rd)

  -> mov_sp(rd, rn)
    emit(0x91000000 | (rn << 5) | rd)

  -> movz_x(rd, imm16, hw = 0)
    emit(0xD2800000 | (hw << 21) | ((imm16 & 0xFFFF) << 5) | rd)

  -> movk_x(rd, imm16, hw = 0)
    emit(0xF2800000 | (hw << 21) | ((imm16 & 0xFFFF) << 5) | rd)

  -> movn_x(rd, imm16, hw = 0)
    emit(0x92800000 | (hw << 21) | ((imm16 & 0xFFFF) << 5) | rd)

  -> mov_imm64(rd, v)
    if v >= 0 && v <= 0xFFFF
      movz_x(rd, v, 0)
      return nil
    if v < 0 && v >= -65536
      movn_x(rd, (v ^ 0xFFFF) & 0xFFFF, 0)
      return nil
    c0 = v & 0xFFFF
    c1 = (v >> 16) & 0xFFFF
    c2 = (v >> 32) & 0xFFFF
    c3 = (v >> 48) & 0xFFFF
    nf = (c0 == 0xFFFF ? 1 : 0) + (c1 == 0xFFFF ? 1 : 0) + (c2 == 0xFFFF ? 1 : 0) + (c3 == 0xFFFF ? 1 : 0)
    nz = (c0 == 0 ? 1 : 0) + (c1 == 0 ? 1 : 0) + (c2 == 0 ? 1 : 0) + (c3 == 0 ? 1 : 0)
    # ORR with the zero register can replace a chain of MOVKs. Keep
    # single-instruction MOVZ/MOVN forms and never use SP as a result.
    if nf < 3 && nz < 3 && rd != R_SP
      enc = a64_encode_bitmask_imm(v, 64)
      if enc >= 0
        logical_imm(:or, 64, rd, R_XZR, enc)
        return nil
      if nf < 2 && nz < 2 && c0 == c1 && c1 == c2 && c2 == c3
        first_mask = a64_split_byte_mask(v ## i64)
        if first_mask != 0
          logical_imm(:or, 64, rd, R_XZR, a64_encode_bitmask_imm(first_mask, 64))
          logical_imm(:or, 64, rd, rd, a64_encode_bitmask_imm(v ^ first_mask, 64))
          return nil
    if nf > nz
      first = true
      if c0 != 0xFFFF
        movn_x(rd, c0 ^ 0xFFFF, 0); first = false
      if c1 != 0xFFFF
        if first
          movn_x(rd, c1 ^ 0xFFFF, 1); first = false
        else
          movk_x(rd, c1, 1)
      if c2 != 0xFFFF
        if first
          movn_x(rd, c2 ^ 0xFFFF, 2); first = false
        else
          movk_x(rd, c2, 2)
      if c3 != 0xFFFF
        if first
          movn_x(rd, c3 ^ 0xFFFF, 3); first = false
        else
          movk_x(rd, c3, 3)
      movn_x(rd, 0, 0) if first
    else
      first = true
      if c0 != 0
        movz_x(rd, c0, 0); first = false
      if c1 != 0
        if first
          movz_x(rd, c1, 1); first = false
        else
          movk_x(rd, c1, 1)
      if c2 != 0
        if first
          movz_x(rd, c2, 2); first = false
        else
          movk_x(rd, c2, 2)
      if c3 != 0
        if first
          movz_x(rd, c3, 3); first = false
        else
          movk_x(rd, c3, 3)
      movz_x(rd, 0, 0) if first
    nil

  -> mov_imm32(rd, v)
    u = v & 0xFFFFFFFF
    lo = u & 0xFFFF
    hi = (u >> 16) & 0xFFFF
    if hi == 0
      emit(0x52800000 | (lo << 5) | rd)
    elsif hi == 0xFFFF
      emit(0x12800000 | ((lo ^ 0xFFFF) << 5) | rd)
    else
      emit(0x52800000 | (lo << 5) | rd)
      emit(0x72A00000 | (hi << 5) | rd)
    nil

  # ---- 64-bit & Arbitrary-Offset SP Arithmetic ----

  -> add_i(rd, rn, imm12, sh = 0)
    emit(0x91000000 | (sh << 22) | ((imm12 & 0xFFF) << 10) | (rn << 5) | rd)

  -> sub_i(rd, rn, imm12, sh = 0)
    emit(0xD1000000 | (sh << 22) | ((imm12 & 0xFFF) << 10) | (rn << 5) | rd)

  # Add arbitrary signed 64-bit constant to `rn` (supports SP as `rn` and/or `rd`!).
  -> add_sp_imm(rd, rn, delta, scratch = 16)
    if delta == 0
      mov_sp(rd, rn) if rd != rn
      return nil
    if delta < 0
      return sub_sp_imm(rd, rn, 0 - delta, scratch)
    if delta <= 4095
      add_i(rd, rn, delta, 0)
    elsif delta <= 16777215
      hi = (delta >> 12) & 0xFFF
      lo = delta & 0xFFF
      if hi != 0 && lo != 0
        add_i(rd, rn, hi, 1)
        add_i(rd, rd, lo, 0)
      elsif hi != 0
        add_i(rd, rn, hi, 1)
      else
        add_i(rd, rn, lo, 0)
    else
      raise "Cinder arm64: the home of a value in a register was used as an address" if delta >= A64_NO_OFFSET
      mov_imm64(scratch, delta)
      # ADD (extended register): 0x8B206000 (UXTX #0) supports SP as rd/rn!
      emit(0x8B206000 | (scratch << 16) | (rn << 5) | rd)
    nil

  -> sub_sp_imm(rd, rn, delta, scratch = 16)
    if delta == 0
      mov_sp(rd, rn) if rd != rn
      return nil
    if delta < 0
      return add_sp_imm(rd, rn, 0 - delta, scratch)
    if delta <= 4095
      sub_i(rd, rn, delta, 0)
    elsif delta <= 16777215
      hi = (delta >> 12) & 0xFFF
      lo = delta & 0xFFF
      if hi != 0 && lo != 0
        sub_i(rd, rn, hi, 1)
        sub_i(rd, rd, lo, 0)
      elsif hi != 0
        sub_i(rd, rn, hi, 1)
      else
        sub_i(rd, rn, lo, 0)
    else
      mov_imm64(scratch, delta)
      emit(0xCB206000 | (scratch << 16) | (rn << 5) | rd)
    nil

  -> adds_i(rd, rn, imm12, sh = 0)
    emit(0xB1000000 | (sh << 22) | ((imm12 & 0xFFF) << 10) | (rn << 5) | rd)
  -> subs_i(rd, rn, imm12, sh = 0)
    emit(0xF1000000 | (sh << 22) | ((imm12 & 0xFFF) << 10) | (rn << 5) | rd)
  -> cmp_i(rn, imm12, sh = 0)
    subs_i(R_XZR, rn, imm12, sh)
  -> cmn_i(rn, imm12, sh = 0)
    adds_i(R_XZR, rn, imm12, sh)

  # Shifted register: shift_type 0=LSL, 1=LSR, 2=ASR
  -> add_r(rd, rn, rm, shift = 0, stype = 0)
    emit(0x8B000000 | ((stype & 3) << 22) | (rm << 16) | ((shift & 63) << 10) | (rn << 5) | rd)
  -> sub_r(rd, rn, rm, shift = 0, stype = 0)
    emit(0xCB000000 | ((stype & 3) << 22) | (rm << 16) | ((shift & 63) << 10) | (rn << 5) | rd)
  -> adds_r(rd, rn, rm, shift = 0, stype = 0)
    emit(0xAB000000 | ((stype & 3) << 22) | (rm << 16) | ((shift & 63) << 10) | (rn << 5) | rd)
  -> subs_r(rd, rn, rm, shift = 0, stype = 0)
    emit(0xEB000000 | ((stype & 3) << 22) | (rm << 16) | ((shift & 63) << 10) | (rn << 5) | rd)
  -> cmp_r(rn, rm, shift = 0, stype = 0)
    subs_r(R_XZR, rn, rm, shift, stype)
  -> cmn_r(rn, rm, shift = 0, stype = 0)
    adds_r(R_XZR, rn, rm, shift, stype)

  # Carry arithmetic (essential for i128 & BigInt kernels!)
  -> adc_x(rd, rn, rm)
    emit(0x9A000000 | (rm << 16) | (rn << 5) | rd)
  -> adcs_x(rd, rn, rm)
    emit(0xBA000000 | (rm << 16) | (rn << 5) | rd)
  -> sbc_x(rd, rn, rm)
    emit(0xDA000000 | (rm << 16) | (rn << 5) | rd)
  -> sbcs_x(rd, rn, rm)
    emit(0xFA000000 | (rm << 16) | (rn << 5) | rd)
  -> ngc_x(rd, rm)
    sbc_x(rd, R_XZR, rm)

  -> mul_x(rd, rn, rm)
    emit(0x9B007C00 | (rm << 16) | (rn << 5) | rd)
  -> madd_x(rd, rn, rm, ra)
    emit(0x9B000000 | (rm << 16) | (ra << 10) | (rn << 5) | rd)
  -> msub_x(rd, rn, rm, ra)
    emit(0x9B008000 | (rm << 16) | (ra << 10) | (rn << 5) | rd)
  -> smulh_x(rd, rn, rm)
    emit(0x9B407C00 | (rm << 16) | (rn << 5) | rd)
  -> umulh_x(rd, rn, rm)
    emit(0x9BC07C00 | (rm << 16) | (rn << 5) | rd)
  -> sdiv_x(rd, rn, rm)
    emit(0x9AC00C00 | (rm << 16) | (rn << 5) | rd)
  -> udiv_x(rd, rn, rm)
    emit(0x9AC00800 | (rm << 16) | (rn << 5) | rd)
  -> neg_x(rd, rm)
    sub_r(rd, R_XZR, rm)
  -> negs_x(rd, rm)
    subs_r(rd, R_XZR, rm)

  # 32-bit Integer Arithmetic
  -> add_wi(rd, rn, imm12, sh = 0)
    emit(0x11000000 | (sh << 22) | ((imm12 & 0xFFF) << 10) | (rn << 5) | rd)
  -> sub_wi(rd, rn, imm12, sh = 0)
    emit(0x51000000 | (sh << 22) | ((imm12 & 0xFFF) << 10) | (rn << 5) | rd)
  -> adds_wi(rd, rn, imm12, sh = 0)
    emit(0x31000000 | (sh << 22) | ((imm12 & 0xFFF) << 10) | (rn << 5) | rd)
  -> subs_wi(rd, rn, imm12, sh = 0)
    emit(0x71000000 | (sh << 22) | ((imm12 & 0xFFF) << 10) | (rn << 5) | rd)
  -> cmp_wi(rn, imm12)
    subs_wi(R_XZR, rn, imm12)
  -> add_w(rd, rn, rm, shift = 0, stype = 0)
    emit(0x0B000000 | ((stype & 3) << 22) | (rm << 16) | ((shift & 31) << 10) | (rn << 5) | rd)
  -> sub_w(rd, rn, rm, shift = 0, stype = 0)
    emit(0x4B000000 | ((stype & 3) << 22) | (rm << 16) | ((shift & 31) << 10) | (rn << 5) | rd)
  -> adds_w(rd, rn, rm)
    emit(0x2B000000 | (rm << 16) | (rn << 5) | rd)
  -> subs_w(rd, rn, rm)
    emit(0x6B000000 | (rm << 16) | (rn << 5) | rd)
  -> cmp_w(rn, rm)
    subs_w(R_XZR, rn, rm)
  -> mul_w(rd, rn, rm)
    emit(0x1B007C00 | (rm << 16) | (rn << 5) | rd)
  -> madd_w(rd, rn, rm, ra)
    emit(0x1B000000 | (rm << 16) | (ra << 10) | (rn << 5) | rd)
  -> msub_w(rd, rn, rm, ra)
    emit(0x1B008000 | (rm << 16) | (ra << 10) | (rn << 5) | rd)
  -> sdiv_w(rd, rn, rm)
    emit(0x1AC00C00 | (rm << 16) | (rn << 5) | rd)
  -> udiv_w(rd, rn, rm)
    emit(0x1AC00800 | (rm << 16) | (rn << 5) | rd)
  -> neg_w(rd, rm)
    sub_w(rd, R_XZR, rm)
  -> negs_w(rd, rm)
    subs_w(rd, R_XZR, rm)

  # ---- Bitwise, Bitfields & Shifts ----

  -> and_r(rd, rn, rm, shift = 0, stype = 0)
    emit(0x8A000000 | ((stype & 3) << 22) | (rm << 16) | ((shift & 63) << 10) | (rn << 5) | rd)
  -> orr_r(rd, rn, rm, shift = 0, stype = 0)
    emit(0xAA000000 | ((stype & 3) << 22) | (rm << 16) | ((shift & 63) << 10) | (rn << 5) | rd)
  -> eor_r(rd, rn, rm, shift = 0, stype = 0)
    emit(0xCA000000 | ((stype & 3) << 22) | (rm << 16) | ((shift & 63) << 10) | (rn << 5) | rd)
  -> bic_r(rd, rn, rm)
    emit(0x8A200000 | (rm << 16) | (rn << 5) | rd)
  -> mvn_x(rd, rm, shift = 0, stype = 0)
    emit(0xAA2003E0 | ((stype & 3) << 22) | (rm << 16) | ((shift & 63) << 10) | rd)
  # TST Xn, #imm with a validated logical immediate encoding.
  -> tst_imm_x(rn, enc)
    emit(0xF200001F | (enc << 10) | (rn << 5))
  # TST Xn, #(2^width - 1), for widths 1..63.
  -> tst_low_x(rn, width)
    tst_imm_x(rn, 4096 | (width - 1))
  -> tst_r(rn, rm)
    emit(0xEA000000 | (rm << 16) | (rn << 5) | R_XZR)

  -> and_w(rd, rn, rm, shift = 0, stype = 0)
    emit(0x0A000000 | ((stype & 3) << 22) | (rm << 16) | ((shift & 31) << 10) | (rn << 5) | rd)
  -> orr_w(rd, rn, rm, shift = 0, stype = 0)
    emit(0x2A000000 | ((stype & 3) << 22) | (rm << 16) | ((shift & 31) << 10) | (rn << 5) | rd)
  -> eor_w(rd, rn, rm, shift = 0, stype = 0)
    emit(0x4A000000 | ((stype & 3) << 22) | (rm << 16) | ((shift & 31) << 10) | (rn << 5) | rd)
  -> mvn_w(rd, rm)
    emit(0x2A2003E0 | (rm << 16) | rd)
  -> tst_w(rn, rm)
    emit(0x6A000000 | (rm << 16) | (rn << 5) | R_XZR)

  # The selector has already proved that this mask is encodable.
  -> logical_imm(op, bits, rd, rn, enc)
    base = op == :and ? 0x12000000 : (op == :or ? 0x32000000 : 0x52000000)
    base = base | 0x80000000 if bits == 64
    emit(base | (enc << 10) | (rn << 5) | rd)

  -> and_xi(rd, rn, imm_val, scratch = 17)
    enc = a64_encode_bitmask_imm(imm_val, 64)
    if enc >= 0
      logical_imm(:and, 64, rd, rn, enc)
    else
      mov_imm64(scratch, imm_val)
      and_r(rd, rn, scratch)
    nil

  -> orr_xi(rd, rn, imm_val, scratch = 17)
    enc = a64_encode_bitmask_imm(imm_val, 64)
    if enc >= 0
      logical_imm(:or, 64, rd, rn, enc)
    else
      mov_imm64(scratch, imm_val)
      orr_r(rd, rn, scratch)
    nil

  -> eor_xi(rd, rn, imm_val, scratch = 17)
    enc = a64_encode_bitmask_imm(imm_val, 64)
    if enc >= 0
      logical_imm(:xor, 64, rd, rn, enc)
    else
      mov_imm64(scratch, imm_val)
      eor_r(rd, rn, scratch)
    nil

  -> and_x_ptr48(rd, rn)
    emit(0x927CAC00 | (rn << 5) | rd)

  -> lsl_w(rd, rn, rm)
    emit(0x1AC02000 | (rm << 16) | (rn << 5) | rd)
  -> lsr_w(rd, rn, rm)
    emit(0x1AC02400 | (rm << 16) | (rn << 5) | rd)
  -> asr_w(rd, rn, rm)
    emit(0x1AC02800 | (rm << 16) | (rn << 5) | rd)
  -> lsl_x(rd, rn, rm)
    emit(0x9AC02000 | (rm << 16) | (rn << 5) | rd)
  -> lsr_x(rd, rn, rm)
    emit(0x9AC02400 | (rm << 16) | (rn << 5) | rd)
  -> asr_x(rd, rn, rm)
    emit(0x9AC02800 | (rm << 16) | (rn << 5) | rd)

  -> lsl_wi(rd, rn, sh)
    s = sh & 31
    if s == 0
      mov_w(rd, rn)
    else
      emit(0x53000000 | (((32 - s) & 31) << 16) | ((31 - s) << 10) | (rn << 5) | rd)
  -> lsr_wi(rd, rn, sh)
    s = sh & 31
    if s == 0
      mov_w(rd, rn)
    else
      emit(0x53007C00 | (s << 16) | (rn << 5) | rd)
  -> asr_wi(rd, rn, sh)
    s = sh & 31
    if s == 0
      mov_w(rd, rn)
    else
      emit(0x13007C00 | (s << 16) | (rn << 5) | rd)

  -> lsl_xi(rd, rn, sh)
    s = sh & 63
    if s == 0
      mov_r(rd, rn)
    else
      emit(0xD3400000 | (((64 - s) & 63) << 16) | ((63 - s) << 10) | (rn << 5) | rd)
  -> lsr_xi(rd, rn, sh)
    s = sh & 63
    if s == 0
      mov_r(rd, rn)
    else
      emit(0xD340FC00 | (s << 16) | (rn << 5) | rd)
  -> asr_xi(rd, rn, sh)
    s = sh & 63
    if s == 0
      mov_r(rd, rn)
    else
      emit(0x9340FC00 | (s << 16) | (rn << 5) | rd)

  -> sxtb_x(rd, rn)
    emit(0x93401C00 | (rn << 5) | rd)
  -> sxth_x(rd, rn)
    emit(0x93403C00 | (rn << 5) | rd)
  -> sxtw(rd, rn)
    emit(0x93407C00 | (rn << 5) | rd)
  -> uxtb_x(rd, rn)
    emit(0x53001C00 | (rn << 5) | rd)
  -> uxth_x(rd, rn)
    emit(0x53003C00 | (rn << 5) | rd)
  -> uxtw(rd, rn)
    mov_w(rd, rn)

  # SBFX / UBFX Xd/Wd, Xn/Wn, #lsb, #width
  -> sbfx_x(rd, rn, lsb, width)
    imms = (lsb + width - 1) & 63
    emit(0x93400000 | ((lsb & 63) << 16) | (imms << 10) | (rn << 5) | rd)

  -> sbfx_w(rd, rn, lsb, width)
    imms = (lsb + width - 1) & 31
    emit(0x13000000 | ((lsb & 31) << 16) | (imms << 10) | (rn << 5) | rd)

  -> ubfx_x(rd, rn, lsb, width)
    imms = (lsb + width - 1) & 63
    emit(0xD3400000 | ((lsb & 63) << 16) | (imms << 10) | (rn << 5) | rd)

  -> ubfx_w(rd, rn, lsb, width)
    imms = (lsb + width - 1) & 31
    emit(0x53000000 | ((lsb & 31) << 16) | (imms << 10) | (rn << 5) | rd)

  # BFXIL Xd, Xn, #lsb, #width
  -> bfxil_x(rd, rn, lsb, width)
    imms = (lsb + width - 1) & 63
    emit(0xB3400000 | ((lsb & 63) << 16) | (imms << 10) | (rn << 5) | rd)

  # EXTR Xd, Xn, Xm, #lsb
  -> extr_x(rd, rn, rm, lsb)
    emit(0x93C00000 | (rm << 16) | ((lsb & 63) << 10) | (rn << 5) | rd)

  -> extr_w(rd, rn, rm, lsb)
    emit(0x13800000 | (rm << 16) | ((lsb & 31) << 10) | (rn << 5) | rd)

  -> rorv(rd, rn, rm, bits)
    base = bits == 32 ? 0x1AC02C00 : 0x9AC02C00
    emit(base | (rm << 16) | (rn << 5) | rd)

  -> clz_x(rd, rn)
    emit(0xDAC01000 | (rn << 5) | rd)
  -> clz_w(rd, rn)
    emit(0x5AC01000 | (rn << 5) | rd)
  -> ctz_x(rd, rn)
    emit(0xDAC01800 | (rn << 5) | rd)
  -> ctz_w(rd, rn)
    emit(0x5AC01800 | (rn << 5) | rd)
  -> rev_x(rd, rn)
    emit(0xDAC00C00 | (rn << 5) | rd)
  -> rev_w(rd, rn)
    emit(0x5AC00800 | (rn << 5) | rd)
  -> rbit_x(rd, rn)
    emit(0xDAC00000 | (rn << 5) | rd)
  -> rbit_w(rd, rn)
    emit(0x5AC00000 | (rn << 5) | rd)

  # FEAT_CSSC (Apple M5+): emit only when the target CPU has "cssc". CTZ above
  # is also CSSC.
  -> cnt_w(rd, rn)
    emit(0x5AC01C00 | (rn << 5) | rd)
  -> cnt_x(rd, rn)
    emit(0xDAC01C00 | (rn << 5) | rd)
  -> abs_x(rd, rn)
    emit(0xDAC02000 | (rn << 5) | rd)
  -> smax_xr(rd, rn, rm)
    emit(0x9AC06000 | (rm << 16) | (rn << 5) | rd)
  -> umax_xr(rd, rn, rm)
    emit(0x9AC06400 | (rm << 16) | (rn << 5) | rd)
  -> smin_xr(rd, rn, rm)
    emit(0x9AC06800 | (rm << 16) | (rn << 5) | rd)
  -> umin_xi(rd, rn, imm8)
    emit(0x91CC0000 | ((imm8 & 0xFF) << 10) | (rn << 5) | rd)
  -> umin_xr(rd, rn, rm)
    emit(0x9AC06C00 | (rm << 16) | (rn << 5) | rd)

  # ---- Conditional Select / Compare ----

  -> cset(rd, cc)
    emit(0x9A9F07E0 | ((cc ^ 1) << 12) | rd)
  -> cset_w(rd, cc)
    emit(0x1A9F07E0 | ((cc ^ 1) << 12) | rd)
  -> csel_x(rd, rn, rm, cc)
    emit(0x9A800000 | (rm << 16) | (cc << 12) | (rn << 5) | rd)
  -> csel_w(rd, rn, rm, cc)
    emit(0x1A800000 | (rm << 16) | (cc << 12) | (rn << 5) | rd)
  -> csinc_x(rd, rn, rm, cc)
    emit(0x9A800400 | (rm << 16) | (cc << 12) | (rn << 5) | rd)
  -> csinc_w(rd, rn, rm, cc)
    emit(0x1A800400 | (rm << 16) | (cc << 12) | (rn << 5) | rd)
  -> csinv_x(rd, rn, rm, cc)
    emit(0xDA800000 | (rm << 16) | (cc << 12) | (rn << 5) | rd)
  -> csinv_w(rd, rn, rm, cc)
    emit(0x5A800000 | (rm << 16) | (cc << 12) | (rn << 5) | rd)
  -> csneg_x(rd, rn, rm, cc)
    emit(0xDA800400 | (rm << 16) | (cc << 12) | (rn << 5) | rd)
  -> csneg_w(rd, rn, rm, cc)
    emit(0x5A800400 | (rm << 16) | (cc << 12) | (rn << 5) | rd)
  -> cinc_x(rd, rn, cc)
    csinc_x(rd, rn, rn, cc ^ 1)
  -> cinc_w(rd, rn, cc)
    csinc_w(rd, rn, rn, cc ^ 1)
  -> cinv_x(rd, rn, cc)
    csinv_x(rd, rn, rn, cc ^ 1)
  -> cinv_w(rd, rn, cc)
    csinv_w(rd, rn, rn, cc ^ 1)
  -> cneg_x(rd, rn, cc)
    csneg_x(rd, rn, rn, cc ^ 1)
  -> cneg_w(rd, rn, cc)
    csneg_w(rd, rn, rn, cc ^ 1)
  -> ccmp_xr(rn, rm, nzcv, cc)
    emit(0xFA400000 | (rm << 16) | ((cc & 15) << 12) | (rn << 5) | (nzcv & 15))
  -> ccmn_xi(rn, imm5, nzcv, cc)
    emit(0xBA400800 | ((imm5 & 31) << 16) | ((cc & 15) << 12) | (rn << 5) | (nzcv & 15))

  -> ccmp_xi(rn, imm5, nzcv, cc)
    emit(0xFA400800 | ((imm5 & 31) << 16) | ((cc & 15) << 12) | (rn << 5) | (nzcv & 15))

  # ---- Scalar Floating-Point ----

  # ARM scalar FMOV immediates encode sign, exponent -3..4 and four
  # fraction bits. The input is the original binary64 literal in either mode.
  -> try_fmov_imm?(rd, bits, single)
    return false if (bits & 0xFFFFFFFFFFFF) != 0
    top = (bits >> 48) & 0xFFFF
    exp = (top >> 4) & 0x7FF
    return false if exp < 1020 || exp > 1027
    imm8 = ((top >> 8) & 0x80) | (top & 0x7F)
    emit((single ? 0x1E201000 : 0x1E601000) | (imm8 << 13) | rd)
    true

  -> fmov_d_x(dd, rn)
    emit(0x9E670000 | (rn << 5) | dd)
  -> fmov_x_d(rd, dn)
    emit(0x9E660000 | (dn << 5) | rd)
  -> fmov_s_w(sd, rn)
    emit(0x1E270000 | (rn << 5) | sd)
  -> fmov_w_s(rd, sn)
    emit(0x1E260000 | (sn << 5) | rd)
  -> fmov_d(dd, dn)
    return nil if dd == dn
    emit(0x1E604000 | (dn << 5) | dd)
  -> fmov_s(sd, sn)
    return nil if sd == sn
    emit(0x1E204000 | (sn << 5) | sd)

  -> fadd_d(dd, dn, dm)
    emit(0x1E602800 | (dm << 16) | (dn << 5) | dd)
  -> fsub_d(dd, dn, dm)
    emit(0x1E603800 | (dm << 16) | (dn << 5) | dd)
  -> fmul_d(dd, dn, dm)
    emit(0x1E600800 | (dm << 16) | (dn << 5) | dd)
  -> fdiv_d(dd, dn, dm)
    emit(0x1E601800 | (dm << 16) | (dn << 5) | dd)
  -> fmadd_d(dd, dn, dm, da)
    emit(0x1F400000 | (dm << 16) | (da << 10) | (dn << 5) | dd)
  -> fmsub_d(dd, dn, dm, da)
    emit(0x1F408000 | (dm << 16) | (da << 10) | (dn << 5) | dd)
  -> fneg_d(dd, dn)
    emit(0x1E614000 | (dn << 5) | dd)
  -> fabs_d(dd, dn)
    emit(0x1E60C000 | (dn << 5) | dd)
  -> fsqrt_d(dd, dn)
    emit(0x1E61C000 | (dn << 5) | dd)
  -> frintm_d(dd, dn)
    emit(0x1E654000 | (dn << 5) | dd)
  -> frintp_d(dd, dn)
    emit(0x1E64C000 | (dn << 5) | dd)
  -> frintz_d(dd, dn)
    emit(0x1E65C000 | (dn << 5) | dd)
  -> frintn_d(dd, dn)
    emit(0x1E644000 | (dn << 5) | dd)
  -> frinta_d(dd, dn)
    emit(0x1E664000 | (dn << 5) | dd)
  -> fmin_d(dd, dn, dm)
    emit(0x1E605800 | (dm << 16) | (dn << 5) | dd)
  -> fmax_d(dd, dn, dm)
    emit(0x1E604800 | (dm << 16) | (dn << 5) | dd)
  -> fminnm_d(dd, dn, dm)
    emit(0x1E607800 | (dm << 16) | (dn << 5) | dd)
  -> fmaxnm_d(dd, dn, dm)
    emit(0x1E606800 | (dm << 16) | (dn << 5) | dd)
  -> fcmp_d(dn, dm)
    emit(0x1E602000 | (dm << 16) | (dn << 5))
  -> fcmp_d0(dn)
    emit(0x1E602008 | (dn << 5))
  -> fcsel_d(dd, dn, dm, cc)
    emit(0x1E600C00 | (dm << 16) | (cc << 12) | (dn << 5) | dd)

  -> fadd_s(sd, sn, sm)
    emit(0x1E202800 | (sm << 16) | (sn << 5) | sd)
  -> fsub_s(sd, sn, sm)
    emit(0x1E203800 | (sm << 16) | (sn << 5) | sd)
  -> fmul_s(sd, sn, sm)
    emit(0x1E200800 | (sm << 16) | (sn << 5) | sd)
  -> fdiv_s(sd, sn, sm)
    emit(0x1E201800 | (sm << 16) | (sn << 5) | sd)
  -> fmadd_s(sd, sn, sm, sa)
    emit(0x1F000000 | (sm << 16) | (sa << 10) | (sn << 5) | sd)
  -> fabs_s(sd, sn)
    emit(0x1E20C000 | (sn << 5) | sd)
  -> fsqrt_s(sd, sn)
    emit(0x1E21C000 | (sn << 5) | sd)
  -> frintm_s(sd, sn)
    emit(0x1E254000 | (sn << 5) | sd)
  -> frintp_s(sd, sn)
    emit(0x1E24C000 | (sn << 5) | sd)
  -> frintz_s(sd, sn)
    emit(0x1E25C000 | (sn << 5) | sd)
  -> frintn_s(sd, sn)
    emit(0x1E244000 | (sn << 5) | sd)
  -> frinta_s(sd, sn)
    emit(0x1E264000 | (sn << 5) | sd)
  -> fmin_s(sd, sn, sm)
    emit(0x1E205800 | (sm << 16) | (sn << 5) | sd)
  -> fmax_s(sd, sn, sm)
    emit(0x1E204800 | (sm << 16) | (sn << 5) | sd)
  -> fminnm_s(sd, sn, sm)
    emit(0x1E207800 | (sm << 16) | (sn << 5) | sd)
  -> fmaxnm_s(sd, sn, sm)
    emit(0x1E206800 | (sm << 16) | (sn << 5) | sd)
  -> fcmp_s(sn, sm)
    emit(0x1E202000 | (sm << 16) | (sn << 5))
  -> fcsel_s(sd, sn, sm, cc)
    emit(0x1E200C00 | (sm << 16) | (cc << 12) | (sn << 5) | sd)

  -> scvtf_d_w(dd, rn)
    emit(0x1E620000 | (rn << 5) | dd)
  -> scvtf_d_x(dd, rn)
    emit(0x9E620000 | (rn << 5) | dd)
  -> ucvtf_d_w(dd, rn)
    emit(0x1E630000 | (rn << 5) | dd)
  -> ucvtf_d_x(dd, rn)
    emit(0x9E630000 | (rn << 5) | dd)
  -> fcvtzs_w_d(rd, dn)
    emit(0x1E780000 | (dn << 5) | rd)
  -> fcvtzs_x_d(rd, dn)
    emit(0x9E780000 | (dn << 5) | rd)
  -> fcvtzu_w_d(rd, dn)
    emit(0x1E790000 | (dn << 5) | rd)
  -> fcvtzu_x_d(rd, dn)
    emit(0x9E790000 | (dn << 5) | rd)
  -> scvtf_s_w(sd, rn)
    emit(0x1E220000 | (rn << 5) | sd)
  -> scvtf_s_x(sd, rn)
    emit(0x9E220000 | (rn << 5) | sd)
  -> ucvtf_s_w(sd, rn)
    emit(0x1E230000 | (rn << 5) | sd)
  -> ucvtf_s_x(sd, rn)
    emit(0x9E230000 | (rn << 5) | sd)
  -> fcvtzs_w_s(rd, sn)
    emit(0x1E380000 | (sn << 5) | rd)
  -> fcvtzs_x_s(rd, sn)
    emit(0x9E380000 | (sn << 5) | rd)
  -> fcvtzu_w_s(rd, sn)
    emit(0x1E390000 | (sn << 5) | rd)
  -> fcvtzu_x_s(rd, sn)
    emit(0x9E390000 | (sn << 5) | rd)
  -> fcvt_d_s(dd, sn)
    emit(0x1E22C000 | (sn << 5) | dd)
  -> fcvt_s_d(sd, dn)
    emit(0x1E624000 | (dn << 5) | sd)
  -> fcvt_d_h(dd, hn)
    emit(0x1EE2C000 | (hn << 5) | dd)
  -> fcvt_h_d(hd, dn)
    emit(0x1E63C000 | (dn << 5) | hd)
  -> fcvt_s_h(sd, hn)
    emit(0x1EE24000 | (hn << 5) | sd)
  -> fcvt_h_s(hd, sn)
    emit(0x1E23C000 | (sn << 5) | hd)

  # ---- Loads & Stores (with automatic large-offset fallback!) ----

  -> ldr_x(rt, rn, off = 0, scratch = 17)
    if off >= 0 && (off & 7) == 0 && off <= 32760
      emit(0xF9400000 | ((off >> 3) << 10) | (rn << 5) | rt)
    elsif off >= -256 && off <= 255
      emit(0xF8400000 | ((off & 0x1FF) << 12) | (rn << 5) | rt)
    else
      addr_r = scratch == rn ? (scratch == 17 ? 16 : 17) : scratch
      add_sp_imm(addr_r, rn, off, addr_r)
      emit(0xF9400000 | (addr_r << 5) | rt)
    nil

  -> str_x(rt, rn, off = 0, scratch = 17)
    if off >= 0 && (off & 7) == 0 && off <= 32760
      emit(0xF9000000 | ((off >> 3) << 10) | (rn << 5) | rt)
    elsif off >= -256 && off <= 255
      emit(0xF8000000 | ((off & 0x1FF) << 12) | (rn << 5) | rt)
    else
      addr_r = (scratch == rt || scratch == rn) ? (rt != 16 && rn != 16 ? 16 : 15) : scratch
      add_sp_imm(addr_r, rn, off, addr_r)
      emit(0xF9000000 | (addr_r << 5) | rt)
    nil

  -> ldr_x_post(rt, rn, simm9)
    emit(0xF8400400 | ((simm9 & 0x1FF) << 12) | (rn << 5) | rt)
  -> ldr_x_pre(rt, rn, simm9)
    emit(0xF8400C00 | ((simm9 & 0x1FF) << 12) | (rn << 5) | rt)
  -> str_x_post(rt, rn, simm9)
    emit(0xF8000400 | ((simm9 & 0x1FF) << 12) | (rn << 5) | rt)
  -> str_x_pre(rt, rn, simm9)
    emit(0xF8000C00 | ((simm9 & 0x1FF) << 12) | (rn << 5) | rt)

  -> ldr_w(rt, rn, off = 0, scratch = 17)
    if off >= 0 && (off & 3) == 0 && off <= 16380
      emit(0xB9400000 | ((off >> 2) << 10) | (rn << 5) | rt)
    elsif off >= -256 && off <= 255
      emit(0xB8400000 | ((off & 0x1FF) << 12) | (rn << 5) | rt)
    else
      addr_r = scratch == rn ? 16 : scratch
      add_sp_imm(addr_r, rn, off, addr_r)
      emit(0xB9400000 | (addr_r << 5) | rt)
    nil

  -> str_w(rt, rn, off = 0, scratch = 17)
    if off >= 0 && (off & 3) == 0 && off <= 16380
      emit(0xB9000000 | ((off >> 2) << 10) | (rn << 5) | rt)
    elsif off >= -256 && off <= 255
      emit(0xB8000000 | ((off & 0x1FF) << 12) | (rn << 5) | rt)
    else
      addr_r = (scratch == rt || scratch == rn) ? (rt != 16 && rn != 16 ? 16 : 15) : scratch
      add_sp_imm(addr_r, rn, off, addr_r)
      emit(0xB9000000 | (addr_r << 5) | rt)
    nil

  -> ldrsw(rt, rn, off = 0, scratch = 17)
    if off >= 0 && (off & 3) == 0 && off <= 16380
      emit(0xB9800000 | ((off >> 2) << 10) | (rn << 5) | rt)
    elsif off >= -256 && off <= 255
      emit(0xB8800000 | ((off & 0x1FF) << 12) | (rn << 5) | rt)
    else
      addr_r = scratch == rn ? 16 : scratch
      add_sp_imm(addr_r, rn, off, addr_r)
      emit(0xB9800000 | (addr_r << 5) | rt)
    nil

  -> ldrh(rt, rn, off = 0, scratch = 17)
    if off >= 0 && (off & 1) == 0 && off <= 8190
      emit(0x79400000 | ((off >> 1) << 10) | (rn << 5) | rt)
    elsif off >= -256 && off <= 255
      emit(0x78400000 | ((off & 0x1FF) << 12) | (rn << 5) | rt)
    else
      addr_r = scratch == rn ? 16 : scratch
      add_sp_imm(addr_r, rn, off, addr_r)
      emit(0x79400000 | (addr_r << 5) | rt)
    nil

  -> strh(rt, rn, off = 0, scratch = 17)
    if off >= 0 && (off & 1) == 0 && off <= 8190
      emit(0x79000000 | ((off >> 1) << 10) | (rn << 5) | rt)
    elsif off >= -256 && off <= 255
      emit(0x78000000 | ((off & 0x1FF) << 12) | (rn << 5) | rt)
    else
      addr_r = (scratch == rt || scratch == rn) ? (rt != 16 && rn != 16 ? 16 : 15) : scratch
      add_sp_imm(addr_r, rn, off, addr_r)
      emit(0x79000000 | (addr_r << 5) | rt)
    nil

  -> ldrb(rt, rn, off = 0, scratch = 17)
    if off >= 0 && off <= 4095
      emit(0x39400000 | (off << 10) | (rn << 5) | rt)
    elsif off >= -256 && off <= 255
      emit(0x38400000 | ((off & 0x1FF) << 12) | (rn << 5) | rt)
    else
      addr_r = scratch == rn ? 16 : scratch
      add_sp_imm(addr_r, rn, off, addr_r)
      emit(0x39400000 | (addr_r << 5) | rt)
    nil

  -> strb(rt, rn, off = 0, scratch = 17)
    if off >= 0 && off <= 4095
      emit(0x39000000 | (off << 10) | (rn << 5) | rt)
    elsif off >= -256 && off <= 255
      emit(0x38000000 | ((off & 0x1FF) << 12) | (rn << 5) | rt)
    else
      addr_r = (scratch == rt || scratch == rn) ? (rt != 16 && rn != 16 ? 16 : 15) : scratch
      add_sp_imm(addr_r, rn, off, addr_r)
      emit(0x39000000 | (addr_r << 5) | rt)
    nil

  -> ldr_d(dt, rn, off = 0, scratch = 17)
    if off >= 0 && (off & 7) == 0 && off <= 32760
      emit(0xFD400000 | ((off >> 3) << 10) | (rn << 5) | dt)
    elsif off >= -256 && off <= 255
      emit(0xFC400000 | ((off & 0x1FF) << 12) | (rn << 5) | dt)
    else
      add_sp_imm(scratch, rn, off, scratch)
      emit(0xFD400000 | (scratch << 5) | dt)
    nil

  -> str_d(dt, rn, off = 0, scratch = 17)
    if off >= 0 && (off & 7) == 0 && off <= 32760
      emit(0xFD000000 | ((off >> 3) << 10) | (rn << 5) | dt)
    elsif off >= -256 && off <= 255
      emit(0xFC000000 | ((off & 0x1FF) << 12) | (rn << 5) | dt)
    else
      add_sp_imm(scratch, rn, off, scratch)
      emit(0xFD000000 | (scratch << 5) | dt)
    nil

  -> ldr_s(st, rn, off = 0, scratch = 17)
    if off >= 0 && (off & 3) == 0 && off <= 16380
      emit(0xBD400000 | ((off >> 2) << 10) | (rn << 5) | st)
    elsif off >= -256 && off <= 255
      emit(0xBC400000 | ((off & 0x1FF) << 12) | (rn << 5) | st)
    else
      add_sp_imm(scratch, rn, off, scratch)
      emit(0xBD400000 | (scratch << 5) | st)
    nil

  -> str_s(st, rn, off = 0, scratch = 17)
    if off >= 0 && (off & 3) == 0 && off <= 16380
      emit(0xBD000000 | ((off >> 2) << 10) | (rn << 5) | st)
    elsif off >= -256 && off <= 255
      emit(0xBC000000 | ((off & 0x1FF) << 12) | (rn << 5) | st)
    else
      add_sp_imm(scratch, rn, off, scratch)
      emit(0xBD000000 | (scratch << 5) | st)
    nil

  -> ldr_h_fp(ht, rn, off = 0, scratch = 17)
    if off >= 0 && (off & 1) == 0 && off <= 8190
      emit(0x7D400000 | ((off >> 1) << 10) | (rn << 5) | ht)
    elsif off >= -256 && off <= 255
      emit(0x7C400000 | ((off & 0x1FF) << 12) | (rn << 5) | ht)
    else
      add_sp_imm(scratch, rn, off, scratch)
      emit(0x7D400000 | (scratch << 5) | ht)
    nil

  -> str_h_fp(ht, rn, off = 0, scratch = 17)
    if off >= 0 && (off & 1) == 0 && off <= 8190
      emit(0x7D000000 | ((off >> 1) << 10) | (rn << 5) | ht)
    elsif off >= -256 && off <= 255
      emit(0x7C000000 | ((off & 0x1FF) << 12) | (rn << 5) | ht)
    else
      add_sp_imm(scratch, rn, off, scratch)
      emit(0x7D000000 | (scratch << 5) | ht)
    nil

  # Scaled register-offset loads & stores
  -> ldr_x_idx(rt, rn, rm)
    emit(0xF8607800 | (rm << 16) | (rn << 5) | rt)
  -> ldr_x_reg(rt, rn, rm)
    emit(0xF8606800 | (rm << 16) | (rn << 5) | rt)
  -> str_x_idx(rt, rn, rm)
    emit(0xF8207800 | (rm << 16) | (rn << 5) | rt)
  -> str_x_reg(rt, rn, rm)
    emit(0xF8206800 | (rm << 16) | (rn << 5) | rt)
  -> ldr_d_idx(dt, rn, rm)
    emit(0xFC607800 | (rm << 16) | (rn << 5) | dt)
  -> str_d_idx(dt, rn, rm)
    emit(0xFC207800 | (rm << 16) | (rn << 5) | dt)
  -> ldr_s_idx(st, rn, rm)
    emit(0xBC607800 | (rm << 16) | (rn << 5) | st)
  -> str_s_idx(st, rn, rm)
    emit(0xBC207800 | (rm << 16) | (rn << 5) | st)
  -> ldr_h_idx(ht, rn, rm)
    emit(0x7C607800 | (rm << 16) | (rn << 5) | ht)
  -> str_h_idx(ht, rn, rm)
    emit(0x7C207800 | (rm << 16) | (rn << 5) | ht)
  # Sign extend to X registers. The byte/halfword immediate must
  # already fit the corresponding unsigned scaled 12-bit field.
  -> ldrsb_x(rt, rn, off)
    emit(0x39800000 | (off << 10) | (rn << 5) | rt)
  -> ldrsh_x(rt, rn, off)
    emit(0x79800000 | ((off >> 1) << 10) | (rn << 5) | rt)
  -> ldrsb_x_idx(rt, rn, rm)
    emit(0x38A06800 | (rm << 16) | (rn << 5) | rt)
  -> ldrsh_x_idx(rt, rn, rm)
    emit(0x78A07800 | (rm << 16) | (rn << 5) | rt)
  -> ldrsw_idx(rt, rn, rm)
    emit(0xB8A07800 | (rm << 16) | (rn << 5) | rt)
  -> ldr_w_idx(rt, rn, rm)
    emit(0xB8607800 | (rm << 16) | (rn << 5) | rt)
  -> str_w_idx(rt, rn, rm)
    emit(0xB8207800 | (rm << 16) | (rn << 5) | rt)
  -> ldrb_idx(rt, rn, rm)
    emit(0x38606800 | (rm << 16) | (rn << 5) | rt)
  -> strb_idx(rt, rn, rm)
    emit(0x38206800 | (rm << 16) | (rn << 5) | rt)
  -> ldrsb_idx(rt, rn, rm)
    emit(0x38E06800 | (rm << 16) | (rn << 5) | rt)
  -> ldrh_idx(rt, rn, rm)
    emit(0x78607800 | (rm << 16) | (rn << 5) | rt)
  -> ldrsh_idx(rt, rn, rm)
    emit(0x78E07800 | (rm << 16) | (rn << 5) | rt)
  -> strh_idx(rt, rn, rm)
    emit(0x78207800 | (rm << 16) | (rn << 5) | rt)

  # Load/Store pairs
  -> stp_x(rt1, rt2, rn, off = 0)
    emit(0xA9000000 | (((off >> 3) & 0x7F) << 15) | (rt2 << 10) | (rn << 5) | rt1)
  -> ldp_x(rt1, rt2, rn, off = 0)
    emit(0xA9400000 | (((off >> 3) & 0x7F) << 15) | (rt2 << 10) | (rn << 5) | rt1)
  -> stp_pre(rt1, rt2, rn, off)
    emit(0xA9800000 | (((off >> 3) & 0x7F) << 15) | (rt2 << 10) | (rn << 5) | rt1)
  -> stp_post(rt1, rt2, rn, off)
    emit(0xA8800000 | (((off >> 3) & 0x7F) << 15) | (rt2 << 10) | (rn << 5) | rt1)
  -> ldp_post(rt1, rt2, rn, off)
    emit(0xA8C00000 | (((off >> 3) & 0x7F) << 15) | (rt2 << 10) | (rn << 5) | rt1)
  -> stp_d(dt1, dt2, rn, off = 0)
    emit(0x6D000000 | (((off >> 3) & 0x7F) << 15) | (dt2 << 10) | (rn << 5) | dt1)
  -> ldp_d(dt1, dt2, rn, off = 0)
    emit(0x6D400000 | (((off >> 3) & 0x7F) << 15) | (dt2 << 10) | (rn << 5) | dt1)

  # ---- Control Flow ----

  -> b(lbl)
    add_fix(lbl, FX_A64_B26)
    emit(0x14000000)

  -> bl(lbl)
    add_fix(lbl, FX_A64_B26)
    emit(0x94000000)

  -> adr(rd, lbl)
    add_fix(lbl, FX_A64_ADR)
    emit(0x10000000 | rd)

  -> b_cond(cc, lbl)
    add_fix(lbl, FX_A64_B19)
    emit(0x54000000 | cc)

  # Far conditional branch (±128 MB range via inverted skip + B26)
  -> b_cond_far(cc, lbl)
    emit(0x54000040 | (cc ^ 1))
    b(lbl)

  -> cbz_x(rt, lbl)
    add_fix(lbl, FX_A64_B19)
    emit(0xB4000000 | rt)
  -> cbnz_x(rt, lbl)
    add_fix(lbl, FX_A64_B19)
    emit(0xB5000000 | rt)
  -> cbz_w(rt, lbl)
    add_fix(lbl, FX_A64_B19)
    emit(0x34000000 | rt)
  -> cbnz_w(rt, lbl)
    add_fix(lbl, FX_A64_B19)
    emit(0x35000000 | rt)

  -> cbz_x_far(rt, lbl)
    emit(0xB5000040 | rt)
    b(lbl)

  -> cbnz_x_far(rt, lbl)
    emit(0xB4000040 | rt)
    b(lbl)

  -> tbz(rt, bit, lbl)
    add_fix(lbl, FX_A64_B14)
    b5 = (bit >> 5) & 1
    b40 = bit & 31
    emit(0x36000000 | (b5 << 31) | (b40 << 19) | rt)

  -> tbnz(rt, bit, lbl)
    add_fix(lbl, FX_A64_B14)
    b5 = (bit >> 5) & 1
    b40 = bit & 31
    emit(0x37000000 | (b5 << 31) | (b40 << 19) | rt)

  -> blr(rn)
    emit(0xD63F0000 | (rn << 5))
    add_reloc(@site[0], CREL_SITE, @site[1]) if @site != nil
    nil
  -> br(rn)
    emit(0xD61F0000 | (rn << 5))
  -> ret
    emit(0xD65F03C0)
  -> brk(imm16 = 1)
    emit(0xD4200000 | ((imm16 & 0xFFFF) << 5))
  -> nop
    emit(0xD503201F)

  -> call_abs(tmp_reg, addr)
    mov_imm64(tmp_reg, addr)
    blr(tmp_reg)

  # ---- 128-bit NEON SIMD ----

  # Byte offset into a packed control table, with no element scaling.
  -> ldr_q_idx(qt, rn, rm)
    emit(0x3CE06800 | (rm << 16) | (rn << 5) | qt)
  -> ldr_q(qt, rn, uoff = 0)
    emit(0x3DC00000 | ((uoff >> 4) << 10) | (rn << 5) | qt)
  -> str_q(qt, rn, uoff = 0)
    emit(0x3D800000 | ((uoff >> 4) << 10) | (rn << 5) | qt)
  -> ldur_q(qt, rn, simm9)
    emit(0x3CC00000 | ((simm9 & 0x1FF) << 12) | (rn << 5) | qt)
  -> stur_q(qt, rn, simm9)
    emit(0x3C800000 | ((simm9 & 0x1FF) << 12) | (rn << 5) | qt)
  -> ldr_q_post(qt, rn, simm9)
    emit(0x3CC00400 | ((simm9 & 0x1FF) << 12) | (rn << 5) | qt)
  -> str_q_post(qt, rn, simm9)
    emit(0x3C800400 | ((simm9 & 0x1FF) << 12) | (rn << 5) | qt)
  -> ldp_q(qt1, qt2, rn, off = 0)
    emit(0xAD400000 | (((off >> 4) & 0x7F) << 15) | (qt2 << 10) | (rn << 5) | qt1)
  -> stp_q(qt1, qt2, rn, off = 0)
    emit(0xAD000000 | (((off >> 4) & 0x7F) << 15) | (qt2 << 10) | (rn << 5) | qt1)
  -> ldp_q_post(qt1, qt2, rn, off)
    emit(0xACC00000 | (((off >> 4) & 0x7F) << 15) | (qt2 << 10) | (rn << 5) | qt1)
  -> stp_q_post(qt1, qt2, rn, off)
    emit(0xAC800000 | (((off >> 4) & 0x7F) << 15) | (qt2 << 10) | (rn << 5) | qt1)
  -> ldr_s_post(st, rn, simm9)
    emit(0xBC400400 | ((simm9 & 0x1FF) << 12) | (rn << 5) | st)
  -> ld4_16b_post(vt, rn)
    emit(0x4CDF0000 | (rn << 5) | vt)

  -> movi_zero_16b(vd)
    emit(0x4F00E400 | vd)
  -> dup_2d_g(vd, rn)
    emit(0x4E080C00 | (rn << 5) | vd)
  -> dup_4s_g(vd, rn)
    emit(0x4E040C00 | (rn << 5) | vd)
  -> dup_16b_g(vd, rn)
    emit(0x4E010C00 | (rn << 5) | vd)
  -> dup_4s_elt0(vd, vn)
    emit(0x4E040400 | (vn << 5) | vd)
  -> dup_2d_elt0(vd, vn)
    emit(0x4E080400 | (vn << 5) | vd)
  -> umov_d_lane1(dd, vn)
    emit(0x5E180400 | (vn << 5) | dd)
  -> ins_h_elt(vd, dst_idx, vn)
    emit(0x6E020400 | ((dst_idx & 7) << 18) | (vn << 5) | vd)
  -> umov_w_s(rd, vn, idx)
    emit(0x0E043C00 | (idx << 19) | (vn << 5) | rd)

  -> cnt_16b(vd, vn)
    emit(0x4E205800 | (vn << 5) | vd)
  -> uadalp_8h(vd, vn)
    emit(0x6E206800 | (vn << 5) | vd)
  -> add_8h(vd, vn, vm)
    emit(0x4E608400 | (vm << 16) | (vn << 5) | vd)
  -> uaddlv_8h(sd, vn)
    emit(0x6E703800 | (vn << 5) | sd)
  -> cnt_8b(vd, vn)
    emit(0x0E205800 | (vn << 5) | vd)
  -> addv_8b(bd, vn)
    emit(0x0E31B800 | (vn << 5) | bd)
  -> udot_4s(vd, vn, vm)
    emit(0x6E809400 | (vm << 16) | (vn << 5) | vd)
  -> addv_4s(sd, vn)
    emit(0x4EB1B800 | (vn << 5) | sd)
  -> uaddlv_16b(hd, vn)
    emit(0x6E303800 | (vn << 5) | hd)
  -> uaddlv_8b(hd, vn)
    emit(0x2E303800 | (vn << 5) | hd)

  -> ins_d_lane1_x(vd, rn)
    emit(0x4E181C00 | (rn << 5) | vd)
  -> scvtf_2d(vd, vn)
    emit(0x4E61D800 | (vn << 5) | vd)
  -> fsqrt_2d(vd, vn)
    emit(0x6EE1F800 | (vn << 5) | vd)
  -> fdiv_2d(vd, vn, vm)
    emit(0x6E60FC00 | (vm << 16) | (vn << 5) | vd)
  -> addp_d(dd, vn)
    emit(0x5EF1B800 | (vn << 5) | dd)
  -> cmeq_16b(vd, vn, vm)
    emit(0x6E208C00 | (vm << 16) | (vn << 5) | vd)
  -> cmeq_2d(vd, vn, vm)
    emit(0x6EE08C00 | (vm << 16) | (vn << 5) | vd)
  -> bic_16b(vd, vn, vm)
    emit(0x4E601C00 | (vm << 16) | (vn << 5) | vd)
  -> bif_16b(vd, vn, vm)
    emit(0x6EE01C00 | (vm << 16) | (vn << 5) | vd)
  -> sub_2d(vd, vn, vm)
    emit(0x6EE08400 | (vm << 16) | (vn << 5) | vd)
  -> add_2d(vd, vn, vm)
    emit(0x4EE08400 | (vm << 16) | (vn << 5) | vd)
  -> neg_2d(vd, vn)
    emit(0x6EE0B800 | (vn << 5) | vd)
  -> orr_16b(vd, vn, vm)
    emit(0x4EA01C00 | (vm << 16) | (vn << 5) | vd)
  -> and_16b(vd, vn, vm)
    emit(0x4E201C00 | (vm << 16) | (vn << 5) | vd)
  -> eor_16b(vd, vn, vm)
    emit(0x6E201C00 | (vm << 16) | (vn << 5) | vd)
  -> ext_16b(vd, vn, vm, bytes)
    raise "Cinder arm64: EXT byte offset outside 0..15" if bytes < 0 || bytes > 15
    emit(0x6E000000 | (vm << 16) | (bytes << 11) | (vn << 5) | vd)
  -> ushl_2d(vd, vn, vm)
    emit(0x6EE04400 | (vm << 16) | (vn << 5) | vd)
  -> fcmeq_2d(vd, vn, vm)
    emit(0x4E60E400 | (vm << 16) | (vn << 5) | vd)
  -> fcmge_2d(vd, vn, vm)
    emit(0x6E60E400 | (vm << 16) | (vn << 5) | vd)
  -> cmgt_2d(vd, vn, vm)
    emit(0x4EE03400 | (vm << 16) | (vn << 5) | vd)
  -> cmge_2d(vd, vn, vm)
    emit(0x4EE03C00 | (vm << 16) | (vn << 5) | vd)
  -> cmhi_2d(vd, vn, vm)
    emit(0x6EE03400 | (vm << 16) | (vn << 5) | vd)
  -> cmhs_2d(vd, vn, vm)
    emit(0x6EE03C00 | (vm << 16) | (vn << 5) | vd)
  -> fminnm_2d(vd, vn, vm)
    emit(0x4EE0C400 | (vm << 16) | (vn << 5) | vd)
  -> fmaxnm_2d(vd, vn, vm)
    emit(0x4E60C400 | (vm << 16) | (vn << 5) | vd)
  -> fmin_2d(vd, vn, vm)
    emit(0x4EE0F400 | (vm << 16) | (vn << 5) | vd)
  -> fmax_2d(vd, vn, vm)
    emit(0x4E60F400 | (vm << 16) | (vn << 5) | vd)
  -> bsl_16b(vd, vn, vm)
    emit(0x6E601C00 | (vm << 16) | (vn << 5) | vd)
  -> bit_16b(vd, vn, vm)
    emit(0x6EA01C00 | (vm << 16) | (vn << 5) | vd)
  -> ucvtf_2d(vd, vn)
    emit(0x6E61D800 | (vn << 5) | vd)
  -> fcvtzs_2d(vd, vn)
    emit(0x4EE1B800 | (vn << 5) | vd)
  -> fcvtzu_2d(vd, vn)
    emit(0x6EE1B800 | (vn << 5) | vd)
  -> fneg_2d(vd, vn)
    emit(0x6EE0F800 | (vn << 5) | vd)
  -> fabs_2d(vd, vn)
    emit(0x4EE0F800 | (vn << 5) | vd)
  -> frintm_2d(vd, vn)
    emit(0x4E619800 | (vn << 5) | vd)
  -> frintp_2d(vd, vn)
    emit(0x4EE18800 | (vn << 5) | vd)
  -> frintz_2d(vd, vn)
    emit(0x4EE19800 | (vn << 5) | vd)
  -> frinta_2d(vd, vn)
    emit(0x6E618800 | (vn << 5) | vd)
  -> frintn_2d(vd, vn)
    emit(0x4E618800 | (vn << 5) | vd)
  -> mvn_16b(vd, vn)
    emit(0x6E205800 | (vn << 5) | vd)
  # The bytes from the high half of `vn` and the low half of `vm`.
  -> ext8_16b(vd, vn, vm)
    emit(0x6E004000 | (vm << 16) | (vn << 5) | vd)
  # The smallest of four unsigned words, in the low word of `sd`.
  -> uminv_4s(sd, vn)
    emit(0x6EB1A800 | (vn << 5) | sd)
  -> shl_2d(vd, vn, sh)
    emit(0x4F405400 | (sh << 16) | (vn << 5) | vd)
  # 1 <= sh <= 64
  -> ushr_2d(vd, vn, sh)
    emit(0x6F000400 | ((128 - sh) << 16) | (vn << 5) | vd)
  -> dup_2d_elt(vd, vn, lane)
    emit(0x4E080400 | (lane << 20) | (vn << 5) | vd)
  # The high lane of `vn` in a general register.
  -> umov_x_lane1(rd, vn)
    emit(0x4E183C00 | (vn << 5) | rd)
  -> ins_d_x(vd, lane, rn)
    emit(0x4E081C00 | (lane << 20) | (rn << 5) | vd)
  # Lane `lane` of `vd` from the low half of `vn`.
  -> ins_d_d(vd, lane, vn)
    emit(0x6E080400 | (lane << 20) | (vn << 5) | vd)
  -> movi_ones_16b(vd)
    emit(0x6F07E7E0 | vd)
  # `try_fmov_imm?` for both lanes.
  -> try_fmov_2d_imm?(vd, bits)
    return false if (bits & 0xFFFFFFFFFFFF) != 0
    top = (bits >> 48) & 0xFFFF
    exp = (top >> 4) & 0x7FF
    return false if exp < 1020 || exp > 1027
    imm8 = ((top >> 8) & 0x80) | (top & 0x7F)
    emit(0x6F00F400 | ((imm8 >> 5) << 16) | ((imm8 & 31) << 5) | vd)
    true

  # FEAT_FP8 (Apple M6+): emit only when the target CPU has "fp8". FPMR picks
  # the formats (F8S1 bits 2:0 for F1CVTL's source, F8D bits 8:6 for FCVTN's
  # destination; 0 = E5M2, 1 = E4M3) and is not preserved across calls.
  -> msr_fpmr(rt)
    emit(0xD51B4440 | rt)
  -> f1cvtl_8h(vd, vn)
    emit(0x2E217800 | (vn << 5) | vd)
  -> fcvtn_8b_4s(vd, vn, vm)
    emit(0x0E00F400 | (vm << 16) | (vn << 5) | vd)
  # FCVTXN Sd, Dn: f64 -> f32 rounding to odd, so a following FCVTN to FP8
  # rounds the exact f64 value once.
  -> fcvtxn_s_d(sd, dn)
    emit(0x7E616800 | (dn << 5) | sd)
  -> umov_w_b(rd, vn, idx)
    emit(0x0E013C00 | ((idx & 15) << 17) | (vn << 5) | rd)

  # FEAT_FAMINMAX (Apple M6+): max/min of absolute values, NaN-propagating
  # like FMAX/FMIN. Emit only when the target CPU has "faminmax".
  -> famax_2d(vd, vn, vm)
    emit(0x4EE0DC00 | (vm << 16) | (vn << 5) | vd)
  -> famin_2d(vd, vn, vm)
    emit(0x6EE0DC00 | (vm << 16) | (vn << 5) | vd)

  -> fadd_2d(vd, vn, vm)
    emit(0x4E60D400 | (vm << 16) | (vn << 5) | vd)
  -> fsub_2d(vd, vn, vm)
    emit(0x4EE0D400 | (vm << 16) | (vn << 5) | vd)
  -> zip1_2d(vd, vn, vm)
    emit(0x4EC03800 | (vm << 16) | (vn << 5) | vd)
  -> zip2_2d(vd, vn, vm)
    emit(0x4EC07800 | (vm << 16) | (vn << 5) | vd)
  -> fmul_2d_lane0(vd, vn, vm)
    emit(0x4FC09000 | (vm << 16) | (vn << 5) | vd)
  -> fmla_2d_lane0(vd, vn, vm)
    emit(0x4FC01000 | (vm << 16) | (vn << 5) | vd)
  -> fmla_2d_lane1(vd, vn, vm)
    emit(0x4FC01800 | (vm << 16) | (vn << 5) | vd)
  -> fmla_d_lane1(vd, vn, vm)
    emit(0x5FC01800 | (vm << 16) | (vn << 5) | vd)
  -> fmul_2d(vd, vn, vm)
    emit(0x6E60DC00 | (vm << 16) | (vn << 5) | vd)
  -> fmla_2d(vd, vn, vm)
    emit(0x4E60CC00 | (vm << 16) | (vn << 5) | vd)
  -> frintn_2d(vd, vn)
    emit(0x4E618800 | (vn << 5) | vd)
  -> fcmeq_2d(vd, vn, vm)
    emit(0x4E60E400 | (vm << 16) | (vn << 5) | vd)
  -> facgt_2d(vd, vn, vm)
    emit(0x6EE0EC00 | (vm << 16) | (vn << 5) | vd)
  -> uminv_16b(dd, vn)
    emit(0x6E31A800 | (vn << 5) | dd)
  -> fcmgt_2d(vd, vn, vm)
    emit(0x6EE0E400 | (vm << 16) | (vn << 5) | vd)
  -> faddp_d(dd, vn)
    emit(0x7E70D800 | (vn << 5) | dd)
  -> fadd_4s(vd, vn, vm)
    emit(0x4E20D400 | (vm << 16) | (vn << 5) | vd)
  -> fsub_4s(vd, vn, vm)
    emit(0x4EA0D400 | (vm << 16) | (vn << 5) | vd)
  -> fmul_4s(vd, vn, vm)
    emit(0x6E20DC00 | (vm << 16) | (vn << 5) | vd)
  -> fmla_4s(vd, vn, vm)
    emit(0x4E20CC00 | (vm << 16) | (vn << 5) | vd)
  -> fmax_4s(vd, vn, vm)
    emit(0x4E20F400 | (vm << 16) | (vn << 5) | vd)

  -> fcvtl_2d_2s(vd, vn)
    emit(0x0E617800 | (vn << 5) | vd)
  -> fcvtl2_2d_4s(vd, vn)
    emit(0x4E617800 | (vn << 5) | vd)
  -> fcvtn_2s_2d(vd, vn)
    emit(0x0E616800 | (vn << 5) | vd)
  -> fcvtn2_4s_2d(vd, vn)
    emit(0x4E616800 | (vn << 5) | vd)
  -> fcvtl_4s_4h(vd, vn)
    emit(0x0E217800 | (vn << 5) | vd)
  -> fcvtl2_4s_8h(vd, vn)
    emit(0x4E217800 | (vn << 5) | vd)
  -> fcvtn_4h_4s(vd, vn)
    emit(0x0E216800 | (vn << 5) | vd)
  -> fcvtn2_8h_4s(vd, vn)
    emit(0x4E216800 | (vn << 5) | vd)

  -> ins_s_w(vd, lane, rn)
    emit(0x4E041C00 | (lane << 19) | (rn << 5) | vd)
  -> add_4s(vd, vn, vm)
    emit(0x4EA08400 | (vm << 16) | (vn << 5) | vd)
  -> mul_4s(vd, vn, vm)
    emit(0x4EA09C00 | (vm << 16) | (vn << 5) | vd)
  -> sshr_4s(vd, vn, sh)
    emit(0x4F000400 | ((64 - sh) << 16) | (vn << 5) | vd)
  -> sshr_2d(vd, vn, sh)
    emit(0x4F000400 | ((128 - sh) << 16) | (vn << 5) | vd)
  -> umull_8h_8b(vd, vn, vm)
    emit(0x2E20C000 | (vm << 16) | (vn << 5) | vd)
  -> umull2_8h_16b(vd, vn, vm)
    emit(0x6E20C000 | (vm << 16) | (vn << 5) | vd)
  -> umlal_8h_8b(vd, vn, vm)
    emit(0x2E208000 | (vm << 16) | (vn << 5) | vd)
  -> umlal2_8h_16b(vd, vn, vm)
    emit(0x6E208000 | (vm << 16) | (vn << 5) | vd)
  -> shrn_8b_8h(vd, vn, sh)
    emit(0x0F008400 | ((16 - sh) << 16) | (vn << 5) | vd)
  -> shrn2_16b_8h(vd, vn, sh)
    emit(0x4F008400 | ((16 - sh) << 16) | (vn << 5) | vd)

  # ---- ARMv8.0 LL/SC Atomics & Memory Barriers ----
  -> dmb_ish
    emit(0xD5033BBF)
  -> clrex
    emit(0xD5033F5F)
  # The size field selects the byte, halfword, word or doubleword form.
  -> ldar(rt, rn, bits)
    size = bits == 64 ? 3 : (bits == 32 ? 2 : (bits == 16 ? 1 : 0))
    emit(0x08DFFC00 | (size << 30) | (rn << 5) | rt)
  # FEAT_LRCPC and FEAT_LRCPC2, for acquire (not seq_cst) loads.
  -> ldapr_x(rt, rn)
    emit(0xF8BFC000 | (rn << 5) | rt)
  -> ldapur(rt, rn, bits, offset)
    emit((bits == 64 ? 0xD9400000 : 0x99400000) | ((offset & 511) << 12) | (rn << 5) | rt)
  -> stlr(rt, rn, bits)
    size = bits == 64 ? 3 : (bits == 32 ? 2 : (bits == 16 ? 1 : 0))
    emit(0x089FFC00 | (size << 30) | (rn << 5) | rt)
  -> ldaxr_x(rt, rn)
    emit(0xC85FFC00 | (rn << 5) | rt)
  -> stlxr_x(rs, rt, rn)
    emit(0xC800FC00 | (rs << 16) | (rn << 5) | rt)
  -> ldaxr_w(rt, rn)
    emit(0x885FFC00 | (rn << 5) | rt)
  -> stlxr_w(rs, rt, rn)
    emit(0x8800FC00 | (rs << 16) | (rn << 5) | rt)
  -> ldaxr_h(rt, rn)
    emit(0x485FFC00 | (rn << 5) | rt)
  -> stlxr_h(rs, rt, rn)
    emit(0x4800FC00 | (rs << 16) | (rn << 5) | rt)
  -> ldaxr_b(rt, rn)
    emit(0x085FFC00 | (rn << 5) | rt)
  -> stlxr_b(rs, rt, rn)
    emit(0x0800FC00 | (rs << 16) | (rn << 5) | rt)
