# cinder/ll_a64 — Pure-Tungsten LLVM IR (.ll) -> ARM64 Machine Code & Object Compiler.
#
# Compiles an entire Tungsten `.ll` module directly into a `MachO64Writer` (macOS ARM64)
# or `Elf64Writer` (Linux AArch64) without invoking `clang`, `llc`, `opt`, or `as`.

use ./buf
use ./a64
use ./a64_asm
use ./macho64
use ./elf64
use ./ll_parser
use ./opt_config
use ./ll_opt
use ./ll_sites
use ./lto
use ./ll_a64_loops
use ./ll_a64_indexed
use ./ll_a64_dot
use ./ll_a64_count
use ./ll_a64_gcd
use ./ll_a64_add
use ./ll_a64_sort
use ./ll_a64_short
use ./ll_a64_pairs
use ./ll_a64_vec
use ./ll_a64_int
use ./ll_a64_machine
use ./par

# Return `w` in `1..63` if `v == (1 << w) - 1` (low-bit contiguous mask for single-inst `ubfx`), else `0`.
-> lla64_low_ones_width(v)
  return 0 if v <= 0 || v > 9223372036854775807 || (v & (v + 1)) != 0
  BitOps.count_ones_u64(v ## u64)

-> lla64_shifted_mul?(kind, value)
  kind == LLOP_IMM && value >= 3 && ll_is_pow2_pos?(value - 1)

-> lla64_icmp_cc(pred)
  return CC_EQ if pred == :eq
  return CC_NE if pred == :ne
  return CC_LT if pred == :slt
  return CC_LE if pred == :sle
  return CC_GT if pred == :sgt
  return CC_GE if pred == :sge
  return CC_LO if pred == :ult
  return CC_LS if pred == :ule
  return CC_HI if pred == :ugt
  return CC_HS if pred == :uge
  CC_NE

# Choose NZCV that satisfies cc when a conditional compare is skipped.
-> lla64_flags_for(cc)
  return 4 if cc == CC_EQ || cc == CC_LE
  return 2 if cc == CC_HS || cc == CC_HI
  return 8 if cc == CC_LT
  0

-> ll_is_inline_zero_memset?(ins)
  return false if ins.op != :intrinsic || ins.pred != "memset.p0.i64" || ins.extra == nil || ins.extra.size() < 3
  c_val = ins.extra[1]
  c_len = ins.extra[2]
  c_val[1] == LLOP_IMM && (c_val[2] & 0xFF) == 0 && c_len[1] == LLOP_IMM && c_len[2] >= 0 && c_len[2] <= 64 && (c_len[2] & 7) == 0

# Sort `[[slot_off, uses], ...]` descending by `uses`, breaking ties by ascending `slot_off` for 100% determinism!
# Slot offsets are distinct, so the order is total and any correct sort gives the same result: a bottom-up
# merge sort (a function can have thousands of slots; insertion sort was quadratic in them).
-> lla64_sort_slot_candidates(cands)
  n = cands.size()
  return cands if n < 2
  src = cands
  dst = Array.new(n, nil)
  src_is_cands = true
  width = 1
  while width < n
    lo = 0
    while lo < n
      mid = lo + width
      mid = n if mid > n
      hi = lo + 2 * width
      hi = n if hi > n
      i = lo
      j = mid
      k = lo
      while i < mid && j < hi
        a = src[i]
        b = src[j]
        if b[1] > a[1] || (b[1] == a[1] && b[0] < a[0])
          dst[k] = b
          j += 1
        else
          dst[k] = a
          i += 1
        k += 1
      while i < mid
        dst[k] = src[i]
        i += 1
        k += 1
      while j < hi
        dst[k] = src[j]
        j += 1
        k += 1
      lo = hi
    tmp = src
    src = dst
    dst = tmp
    src_is_cands = !src_is_cands
    width = width * 2
  if !src_is_cands
    i = 0
    while i < n
      cands[i] = src[i]
      i += 1
  cands

-> lla64_runtime_import?(ctx, name)
  info = ctx.mod_info
  sid = info.sym_to_id[name]
  return false if sid == nil || info.sym_kind[sid] != LLSYM_EXT_FN
  return false if info.fn_span_by_sym_id[sid] != nil || ctx.alias_sym_id[sid] != nil
  info.mod_asm_lines.each ->(line)
    return false if line.index(name) != nil
  true

# LTO may already have replaced the declaration with an archive import
# or our native release wrapper. Keep ordinary program definitions opaque.
-> lla64_integer_import?(ctx, name)
  return true if lla64_runtime_import?(ctx, name)
  info = ctx.mod_info
  sid = info.sym_to_id[name]
  return false if sid == nil || info.sym_kind[sid] != LLSYM_DEF_FN || ctx.alias_sym_id[sid] != nil
  span = info.fn_span_by_sym_id[sid]
  span != nil && info.fn_spans[span][0].index("\"cinder-runtime-integer\"") != nil

# Mark only external native runtime imports after LTO has resolved
# definitions and aliases. Standalone object builds have no such promise.
-> lla64_native_calls(ctx)
  info = ctx.mod_info
  calls = {}
  entries = [["w_method_call_cached_0", 0], ["w_method_call_cached_1", 1],
             ["w_method_call_cached_1_any", 1], ["w_method_call_cached_2", 2],
             ["w_method_call_cached_2_any", 2], ["w_fast_idx_get", :index], ["w_fast_size", :size]]
  # The separate PIC ABI proves a second 24-byte way is available.
  entries.push(["w_method_call_pic_0", 0])
  entries.push(["w_method_call_pic_1", 1])
  entries.push(["w_method_call_pic_1_any", 1])
  entries.push(["w_method_call_pic_2", 2])
  entries.push(["w_method_call_pic_2_any", 2])
  entries.push(["w_method_call_pic_3_any", 3])
  ["bit_length", "scan0", "scan1", "tstbit", "perfect_square_p", "popcount", "hamdist", "cmpabs"].each ->(query)
    name = "w_bigint_" + query
    calls[info.sym_to_id[name]] = :bit_query if lla64_runtime_import?(ctx, name)
  # Only the compiler's annotated definition promises an unboxed
  # signed comparison. Keep the original call available on a miss.
  cmp_id = info.sym_to_id["__w_bigint_compare_src"]
  if cmp_id != nil && info.sym_kind[cmp_id] == LLSYM_DEF_FN && ctx.alias_sym_id[cmp_id] == nil
    span = info.fn_span_by_sym_id[cmp_id]
    if span != nil && info.fn_spans[span][0].index("\"tungsten-bigint-compare\"") != nil
      calls[cmp_id] = :bit_query
      ctx.callee_cache[cmp_id] = :skip
  # Only these annotated definitions promise the tagged array and
  # low-word conversion layouts. Never infer them from a name alone.
  [["__w_array_get_i64_fast", :word_get, "\"tungsten-array-get-i64\""],
   ["__w_cast_i64_fast", :word_cast, "\"tungsten-cast-i64\""]].each ->(spec)
    sid = info.sym_to_id[spec[0]]
    next if sid == nil || info.sym_kind[sid] != LLSYM_DEF_FN || ctx.alias_sym_id[sid] != nil
    span = info.fn_span_by_sym_id[sid]
    calls[spec[1]] = sid if span != nil && info.fn_spans[span][0].index(spec[2]) != nil
  if lla64_runtime_import?(ctx, "w_to_i64")
    boxes = {}
    ["w_u64", "w_int", "w_rt_bigint_from_u64"].each ->(name)
      boxes[info.sym_to_id[name]] = true if lla64_integer_import?(ctx, name)
    if boxes.size() > 0
      calls[:integer_boxes] = boxes
      calls[:unbox_integer] = info.sym_to_id["w_to_i64"]
      calls[:drop_integer] = info.sym_to_id["w_value_free"] if lla64_integer_import?(ctx, "w_value_free")
  if lla64_runtime_import?(ctx, "w_fast_to_s")
    calls[:to_s] = ll_runtime_target(ctx, info.sym_to_id["w_fast_to_s"], "__cinder_fast_to_s")
    if lla64_runtime_import?(ctx, "w_fast_size")
      calls[:digits] = ll_runtime_target(ctx, info.sym_to_id["w_fast_size"], "__cinder_decimal_size")
  entries.push(["w_fast_idx_set", :index_set])
  calls[info.sym_to_id["w_strbuf_try_fill"]] = :literal_fill if lla64_runtime_import?(ctx, "w_strbuf_try_fill")
  calls[info.sym_to_id["w_array_byte_sum"]] = :byte_sum if lla64_runtime_import?(ctx, "w_array_byte_sum")
  calls[info.sym_to_id["w_bigint_loop_add"]] = :loop_add if lla64_runtime_import?(ctx, "w_bigint_loop_add")
  entries.push(["w_div", :float_div])
  entries.push(["w_num_to_float", :to_float])
  calls[:type_table] = lla64_runtime_import?(ctx, "__rt_state_slot_addr") && lla64_runtime_import?(ctx, "__rt_class_table_addr") && lla64_runtime_import?(ctx, "w_type_class_register_wv")
  if lla64_runtime_import?(ctx, "w_index_raw_i64")
    calls[info.sym_to_id["w_index_raw_i64"]] = :index_i64
    # The full runtime LTO module supplies both. A standalone declaration
    # must not acquire new link dependencies.
    calls[:hash_slow] = lla64_runtime_import?(ctx, "__hash_get_slow") && lla64_runtime_import?(ctx, "w_to_i64")
  if lla64_runtime_import?(ctx, "w_add") && lla64_runtime_import?(ctx, "w_bigint_alloc_hot") && info.sym_to_id[LLA64_ADD_NAME] == nil
    conflict = false
    info.mod_asm_lines.each ->(line)
      conflict = true if line.index(LLA64_ADD_NAME) != nil
    calls[info.sym_to_id["w_add"]] = :integer_add if !conflict
  if info.sym_to_id["w_bigint_gcd"] != nil && info.sym_to_id[LLA64_GCD_NAME] == nil
    conflict = false
    info.mod_asm_lines.each ->(line)
      conflict = true if line.index("w_bigint_gcd") != nil || line.index(LLA64_GCD_NAME) != nil
    entries.push(["w_bigint_gcd", :gcd]) if !conflict
  if lla64_runtime_import?(ctx, "w_array_sort") && lla64_runtime_import?(ctx, "__arr_alloc_uninit_sized_slow") && info.sym_to_id[LLA64_SORT_NAME] == nil
    conflict = false
    [LLA64_SORT_NAME, "malloc", "free", "memcpy"].each ->(name)
      conflict = true if info.sym_to_id[name] != nil && !lla64_runtime_import?(ctx, name)
      info.mod_asm_lines.each ->(line)
        conflict = true if line.index(name) != nil
    entries.push(["w_array_sort", :sort_i32]) if !conflict
  entries.each ->(pair)
    sid = info.sym_to_id[pair[0]]
    next if sid == nil || info.sym_kind[sid] != LLSYM_EXT_FN
    next if info.fn_span_by_sym_id[sid] != nil || ctx.alias_sym_id[sid] != nil
    calls[sid] = pair[1]
    calls[:gcd_fallback] = pair[0] if pair[1] == :gcd
  calls

-> lla64_binary_i64_signature?(ins)
  args = ins.extra
  ins.ty == LLTY_I64 && ins.ty2 < 0 && args != nil && args.size() == 2 && args[0][0] == LLTY_I64 && args[1][0] == LLTY_I64

# Only the driver building core/runtime/program_slice.w knows the ABI of
# this export. Find its private implementation through the forwarding body,
# since runtime calls (e.g. LCM) bypass the public symbol entirely.
-> lla64_runtime_gcd_calls(ctx)
  info = ctx.mod_info
  sid = info.sym_to_id["bigint_gcd_any"]
  return nil if sid == nil || info.sym_kind[sid] != LLSYM_DEF_FN || ctx.alias_sym_id[sid] != nil
  return nil if info.sym_to_id[LLA64_GCD_NAME] != nil
  info.mod_asm_lines.each ->(line)
    return nil if line.index(LLA64_GCD_NAME) != nil || line.index("bigint_gcd_any") != nil
  fn_ir = ctx.get_callee(sid, false)
  return nil if fn_ir == nil || fn_ir.blocks.size() != 1 || fn_ir.n_params != 2 || fn_ir.is_preserve_most
  return nil if fn_ir.param_tys[0] != LLTY_I64 || fn_ir.param_tys[1] != LLTY_I64 || fn_ir.ret_ty != LLTY_I64
  insts = fn_ir.blocks[0].insts
  return nil if insts.size() != 2
  call = insts[0]
  ret = insts[1]
  return nil if call.op != :call || call.k0 != LLOP_SYM || !lla64_binary_i64_signature?(call)
  return nil if ret.op != :ret || ret.k0 != LLOP_VAL || ret.v0 != call.dst
  args = call.extra
  return nil if args[0][1] != LLOP_VAL || args[0][2] != 0 || args[1][1] != LLOP_VAL || args[1][2] != 1
  target = call.v0
  span = info.fn_span_by_sym_id[target]
  return nil if span == nil || ctx.alias_sym_id[target] != nil
  hdr = info.fn_spans[span][0]
  return nil if hdr.index(" internal ") == nil || hdr.index("preserve_most") != nil
  # Leave tail wrappers alone. A program's native helper already uses the
  # exported GCD as its fallback. Our own miss goes straight to the body.
  calls = {}
  calls[target] = :runtime_gcd
  calls[:gcd_fallback] = info.sym_list[target]
  calls

+ LLA64FuncCompiler
  ro :loop_arg_limit, :call_inputs, :word_regs
  rw :fn_ir, :mod_info, :is_macho, :opt_cfg, :rodata_buf, :a
  rw :out_arg_bytes, :local_base, :save_off, :save_bytes, :asm_spill_off, :body_frame_bytes
  rw :has_inline_asm, :has_any_call, :has_tls_call, :has_returns_twice, :has_wide128, :omit_frame
  rw :do_peephole, :do_simd, :has_cssc, :has_fp8, :slot_reg_g, :slot_reg_f, :leaf_reg_live, :vec_reg_q, :used_cs_g, :used_cs_f
  rw :call_region, :fallthrough_bid
  rw :blk_labels, :l_epi, :edge_labels, :edge_list

  -> new(@fn_ir, @mod_info, @is_macho, @opt_cfg = nil, @rodata_buf = nil)
    @opt_cfg = CinderOptConfig.new(2) if @opt_cfg == nil
    @a = CinderA64.new(@fn_ir.blocks.size() * 32 + 64)
    @out_arg_bytes = 0
    @local_base = 0
    @save_off = 0
    @spill_offsets = nil
    @save_bytes = 0
    @asm_spill_off = 0
    @body_frame_bytes = 0
    @has_inline_asm = false
    @direct_asm = nil
    @spill_asm = false
    @has_any_call = false
    @has_tls_call = false
    @first_volatile = R_X2
    @loop_arg_limit = R_X7
    @copy_end = -1
    @has_returns_twice = false
    @has_wide128 = false
    @whole_vecs = false   # holds vectors of `ll_vec128.w`: `ll_a64_vec.w` gives out the FP registers
    @wide_pairs = nil
    @omit_frame = false
    @tail_leaf = false
    @cmp_successor = -1
    @do_peephole = @opt_cfg.pass_enabled?("peephole")
    cpu = @opt_cfg.cpu()
    if @is_macho && cpu.arch == "arm64" && @opt_cfg.opt_level >= 3 && !@opt_cfg.debug
      @a.loop_alignment = @opt_cfg.tuning().macho_loop_alignment()
    @do_simd = @opt_cfg.pass_enabled?("simd") && (cpu.arch != "arm64" || cpu.has?("neon"))
    @pair_fp = @do_simd && @opt_cfg.opt_level >= 3
    @split_early_shifts = @opt_cfg.mtune == "" ? cpu.name == "apple-m3" : @opt_cfg.mtune.starts_with?("apple-m3")
    @return_id = -1
    @return_ready = false
    @has_cssc = @opt_cfg.cpu().has?("cssc")
    @has_fp8 = @opt_cfg.cpu().has?("fp8")
    @leaf_temps = nil
    @loop_constants = nil
    @ic_offset = 0
    @word_regs = nil
    @slot_reg_g = {}
    @slot_reg_f = {}
    @leaf_reg_live = []    # of v25..v31, those with values that live across blocks
    @vec_reg_q = {}
    @used_cs_g = []
    @used_cs_f = []
    @blk_labels = []
    @l_epi = -1
    @edge_labels = {}
    @edge_list = []

  -> is_sym_tls_call?(k, v)
    k == LLOP_SYM && @mod_info.sym_kind[v] == LLSYM_TLS && !(v == @fn_ir.ic_sym_id && @fn_ir.uses_ic)

  -> check_sym_tls_call(k, v)
    found = is_sym_tls_call?(k, v)
    if found
      @has_any_call = true
      @has_tls_call = true
    found

  # v16 is reserved for instruction selection. Only a fixed number of
  # complete vectors is safe here. Leave volatile and variable fills alone.
  -> inline_byte_fill?(ins)
    return false if !@do_simd || ins.extra == nil || ins.extra.size() != 4
    args = ins.extra
    size = args[2]
    return false if size[1] != LLOP_IMM || size[2] < 16 || size[2] > 64 || (size[2] & 15) != 0
    args[1][1] == LLOP_VAL && args[3][1] == LLOP_IMM && args[3][2] == 0

  # All operands of scalar arithmetic here already have registers.
  # Immediate loads, conversions and other lowerings can overwrite
  # d0..d7 while a parameter is still live, so keep them out.
  -> leaf_fp_args_in_place?()
    return false if @fn_ir.blocks.size() != 1
    insts = @fn_ir.blocks[0].insts
    i = 0
    while i < insts.size()
      ins = insts[i]; op = ins.op
      if op == :fadd || op == :fsub || op == :fmul || op == :fdiv
        return false if ins.k0 != LLOP_VAL || ins.k1 != LLOP_VAL
      elsif op == :bitcast
        return false if ins.k0 != LLOP_VAL
        return false if !(ins.ty2 == LLTY_F64 && ins.ty == LLTY_I64) && !(ins.ty2 == LLTY_F32 && ins.ty == LLTY_I32)
      elsif op != :add && op != :sub && op != :mul && op != :xor && op != :or && op != :and && op != :ret
        return false
      i += 1
    true

  # A small leaf made entirely of wide loads, arithmetic and stores
  # needs no staging frame. Pin its pointer arguments, then give each
  # i128 definition a distinct pair from the remaining caller-save GPRs.
  # Decline the whole layout if any instruction needs a scratch register.
  -> wide_leaf_pairs
    return nil if @fn_ir.blocks.size() != 1
    first = @fn_ir.n_params
    pi = 0
    while pi < first
      return nil if @fn_ir.param_tys[pi] != LLTY_PTR
      pi += 1
    pairs = {}
    insts = @fn_ir.blocks[0].insts
    i = 0
    while i < insts.size()
      ins = insts[i]
      i += 1
      op = ins.op
      if op == :ret_void
        return pairs
      return nil if ins.ty != LLTY_I128
      if op == :load
        return nil if ins.guarded_access?() || ins.k0 != LLOP_VAL || ins.v0 >= first || ins.v2 != 0
      else
        return nil if ins.k0 != LLOP_VAL || pairs[ins.v0] == nil
        if op == :store
          return nil if ins.guarded_access?() || ins.k1 != LLOP_VAL || ins.v1 >= first || ins.v2 != 0
          next
        elsif op == :ret
          return pairs
        elsif op == :shl || op == :lshr || op == :ashr
          return nil if ins.k1 != LLOP_IMM || ins.v1 < 0 || ins.v1 >= 128
        elsif op == :add || op == :sub || op == :and || op == :or || op == :xor || op == :mul
          return nil if ins.k1 != LLOP_VAL || pairs[ins.v1] == nil
        else
          return nil
      reg = first + pairs.size() * 2
      return nil if reg + 1 > R_X17
      pairs[ins.dst] = reg
    nil

  # One bit per logical slot. A color can be recycled for several SSA
  # values, so a single range spanning a call disqualifies the whole slot.
  # Reserve incoming ABI registers. The Darwin TLV resolver preserves
  # x2..x7. Integer loop kernels also use x2..x6.
  -> caller_saved_slots()
    blocks = @fn_ir.blocks
    nb = blocks.size()
    return 0 if nb > 128 || @fn_ir.n_params >= 8 || @fn_ir.phi_stage_off > 256
    @arg_conflicts = Array.new(8, 0)
    @first_volatile = @fn_ir.n_params > 2 ? @fn_ir.n_params : 2
    slots = @fn_ir.val_slot
    gen = Array.new(nb, 0)
    through = Array.new(nb, 0)
    across = Array.new(nb, 0)
    live_in = Array.new(nb, 0)
    buf = [0, 0, 0, 0]
    destroyed = 0
    # A PHI reads its inputs on the incoming edges.
    blocks.each ->(block)
      block.phis.each ->(phi)
        phi.extra.each ->(arg)
          if arg[1] == LLOP_VAL
            off = slots[arg[2]]
            if off >= 0
              gen[arg[0]] = gen[arg[0]] | (1 << (off >> 3))

    # Summarize the instructions once. A live-out value reaches an
    # ordinary call iff no definition kills it up to and including the
    # last call. Its return value is defined *after* the clobber.
    bi = 0
    while bi < nb
      block = blocks[bi]
      insts = block.insts
      ii = insts.size() - 1
      return 0 if ii < 0
      term = insts[ii]
      return 0 if !(term.op in (:br :cond_br :ret :ret_void :unreachable))
      # A late inlined continuation often jumps to an earlier block.
      # Only cycles need the loop scratch reservation. Check for an
      # irreducible cycle too if there is no natural loop header.
      if @first_volatile < R_X7 && ((term.op == :br && term.v0 <= bi) || (term.op == :cond_br && (term.v1 <= bi || term.v2 <= bi)))
        @first_volatile = R_X7 if @fn_ir.loop_headers != nil || ll_guard_in_cycle?(blocks, bi)
      live = gen[bi]
      keep = -1
      while ii >= 0
        ins = insts[ii]
        if ins.dst >= 0 && slots[ins.dst] >= 0
          mask = -1 ^ (1 << (slots[ins.dst] >> 3))
          live = live & mask
          keep = keep & mask
        if ins.op == :call
          return 0 if ins.k0 != LLOP_SYM || ins.extra == nil || !direct_gpr_args?(ins)
          # Arguments are staged from high to low. A slot read at
          # argument i cannot occupy a later argument register. It can
          # already occupy i, or a lower one that is written afterwards.
          pending = 0
          index = 0
          while index < ins.extra.size()
            @arg_conflicts[index] = @arg_conflicts[index] | pending if index >= R_X2
            arg = ins.extra[index]
            if arg[1] == LLOP_VAL
              off = slots[arg[2]]
              pending = pending | (1 << (off >> 3)) if off >= 0
            index += 1
          destroyed = destroyed | live
          across[bi] = across[bi] | keep
        elsif ins.clobbers_scratch_regs?() && !(ins.op == :intrinsic && ins.pred == "threadlocal.address.p0")
          return 0
        n = ins.collect_val_uses(buf, -1)
        return 0 if n < 0
        j = 0
        while j < n
          off = slots[buf[j]]
          live = live | (1 << (off >> 3)) if off >= 0
          j += 1
        ii -= 1
      pi = 0
      while pi < block.phis.size()
        off = slots[block.phis[pi].dst]
        keep = keep & (-1 ^ (1 << (off >> 3))) if off >= 0
        live = live & (-1 ^ (1 << (off >> 3))) if off >= 0
        pi += 1
      gen[bi] = live
      through[bi] = keep
      bi += 1

    # Solve the monotone live-in equations, including backedges. Never
    # allocate from a partial solution if an irreducible CFG takes too long.
    rounds = 0
    while rounds < 8
      changed = false
      bi = nb
      while bi > 0
        bi -= 1
        term = blocks[bi].insts.last()
        outgoing = 0
        if term.op == :br
          outgoing = live_in[term.v0]
        elsif term.op == :cond_br
          outgoing = live_in[term.v1] | live_in[term.v2]
        destroyed = destroyed | (outgoing & across[bi])
        incoming = gen[bi] | (outgoing & through[bi])
        if incoming != live_in[bi]
          live_in[bi] = incoming
          changed = true
      return -1 ^ destroyed if !changed
      rounds += 1
    0

  # Use only registers left after coloring SSA values, including those
  # live across calls. A register is immutable from the prologue through
  # every exit, so loops with several latches or side entrances are safe.
  # Score only operands which actually need a register on AArch64.
  -> promote_loop_constants(pool, leaf = false)
    weights = @fn_ir.block_weights
    taken = leaf ? [] : @used_cs_g
    return nil if weights == nil || (!leaf && taken.size() >= pool.size()) || @has_inline_asm
    score = {}
    bi = 0
    while bi < weights.size()
      weight = weights[bi]
      block = @fn_ir.blocks[bi]
      bi += 1
      next if weight <= 1
      ii = 0
      while ii < block.insts.size()
        ins = block.insts[ii]
        ii += 1
        op = ins.op
        if op == :store && ins.k0 == LLOP_IMM && ins.ty >= LLTY_I8 && ins.ty <= LLTY_I64 && !ins.guarded_access?()
          value = ins.v0
        elsif op == :switch && @do_peephole
          value = sparse_switch_mask(ins)
          next if value == nil
        elsif op == :call && @do_peephole && ins.k0 == LLOP_SYM && @mod_info.sym_list[ins.v0] == "w_strbuf_append" && direct_gpr_args?(ins)
          bytes = append_literal_bytes(ins)
          next if bytes == nil || bytes.size() == 0 || bytes.size() > 5
          value = append_literal_word(ins, bytes.size())
        elsif op == :umulh && ins.ty == LLTY_I64 && ins.k1 == LLOP_IMM
          # Strength reduction introduces full-width reciprocals after
          # ordinary LICM. Each use may cost a MOVZ and three MOVKs.
          value = ins.v1
        elsif (op == :mul || op == :add || op == :sub) && (ins.ty == LLTY_I64 || ins.ty == LLTY_I32)
          if ins.k1 == LLOP_IMM
            value = ins.v1
          elsif ins.k0 == LLOP_IMM
            value = ins.v0
          else
            next
          if op == :mul
            next if ll_is_pow2_pos?(value) || lla64_shifted_mul?(LLOP_IMM, value)
          elsif ins.k1 == LLOP_IMM || op == :add
            # ADD/SUB also take a twelve-bit immediate shifted by 12.
            imm = ins.ty == LLTY_I32 ? ll_sext_ty(value, LLTY_I32) : value
            next if imm > -4096 && imm < 4096
            next if (imm & 4095) == 0 && imm >= -16773120 && imm <= 16773120
        else
          next
        next if value == 0
        cost = a64_materialization_cost(value ## i64)
        # Break equal-cost ties in favor of products feeding several
        # consumers on the next iteration's critical path.
        fanout = leaf && op == :mul && @fn_ir.val_uses[ins.dst] > 1
        score[value] = (score[value] || 0) + weight * cost + (fanout ? 1 : 0)
    return nil if score.size() == 0
    ranked = []
    score.keys().each ->(v)
      ranked.push([v, score[v]])
    lla64_sort_slot_candidates(ranked)
    if leaf && ranked.size() > pool.size()
      @leaf_temps = LLA64IntRegs.new(@fn_ir, self, false).leaf_temporaries(@slot_reg_g, pool, ranked.size())
    @loop_constants = {}
    i = 0
    # Bound the extra save/restore cost even in a function with many loops.
    while i < ranked.size() && (leaf || i < 3) && taken.size() < pool.size()
      reg = pool[taken.size()]
      taken.push(reg)
      @loop_constants[ranked[i][0]] = reg
      i += 1
    nil

  # The imported runtime calls either libc malloc or the heap guard
  # through this word. Both keep the caller on its current thread.
  # Keep the load and indirect call intact so guard changes still apply.
  -> runtime_allocator_call?(insts, ii)
    return false if ii == 0
    call = insts[ii]
    return false if call.k0 != LLOP_VAL || call.ty != LLTY_PTR
    load = insts[ii - 1]
    return false if load.op != :load || load.ty != LLTY_PTR || load.dst != call.v0
    return false if load.k0 != LLOP_SYM || load.v2 != 0 || load.guarded_access?()
    @mod_info.sym_kind[load.v0] == LLSYM_EXT_DATA && @mod_info.sym_list[load.v0] == CINDER_RT_ALIAS + CINDER_RT_MALLOC

  -> compute_layout
    # Scan instructions for outgoing stack args, calls, TLS helpers, inline asm, and 128-bit ops
    pool_sid = nil
    if @is_macho && @mod_info != nil && !@fn_ir.uses_ic && @opt_cfg.pass_enabled?("licm")
      pool_sid = @mod_info.sym_to_id[CINDER_RT_ALIAS + CINDER_RT_POOL]
      pool_sid = nil if pool_sid != nil && @mod_info.sym_kind[pool_sid] != LLSYM_TLS
    pool_values = nil
    # x28 already holds the thread's cache base. Bias it towards the
    # hottest constant slot, leaving every actual probe inside the loop.
    ic_weights = nil
    if @fn_ir.uses_ic && @opt_cfg.opt_level >= 3 && @opt_cfg.pass_enabled?("licm")
      ic_weights = @fn_ir.block_weights
    ic_weight = 1
    ic_values = nil
    back_edge = false
    max_stack_args = 0
    store_arm = false
    max_phis = 0
    wide_phi = false
    tls_phi = false
    needs_frame = false
    @whole_vecs = whole_vectors?()
    @pair_fp = false if @whole_vecs
    vi = 0
    while vi < @fn_ir.n_vals
      vt = @fn_ir.val_tys[vi]
      @has_wide128 = true if vt == LLTY_I128 || vt == LLTY_V2I64 || vt == LLTY_OV64 || vt == LLTY_HFA2D || vt == LLTY_HFA4D
      vi += 1

    bi = 0
    while bi < @fn_ir.blocks.size()
      blk = @fn_ir.blocks[bi]
      max_phis = blk.phis.size() if blk.phis.size() > max_phis
      if blk.insts.size() == 2 && blk.insts[0].op == :store && blk.insts[0].pred == :array_data && blk.insts[1].op == :br
        store_arm = true
      pi_t = 0
      while pi_t < blk.phis.size()
        wide_phi = true if blk.phis[pi_t].ty > LLTY_PTR && !blk.phis[pi_t].whole_vector?()
        prs_t = blk.phis[pi_t].extra
        pk_t = 0
        while pk_t < prs_t.size()
          back_edge = true if pool_sid != nil && prs_t[pk_t][0] >= bi
          tls_phi = true if check_sym_tls_call(prs_t[pk_t][1], prs_t[pk_t][2])
          pk_t += 1
        pi_t += 1
      ii = 0
      while ii < blk.insts.size()
        ins = blk.insts[ii]
        op = ins.op
        check_sym_tls_call(ins.k0, ins.v0)
        check_sym_tls_call(ins.k1, ins.v1)
        check_sym_tls_call(ins.k2, ins.v2)
        if op == :gep && ic_weights != nil && ic_weights[bi] >= ic_weight && ic_weights[bi] > 1 && ins.k0 == LLOP_SYM && ins.v0 == @fn_ir.ic_sym_id && ins.dst >= 0
          offset = constant_gep_offset(ins)
          if offset != nil && offset >= 0 && offset <= 16777215
            if ic_weights[bi] > ic_weight
              ic_weight = ic_weights[bi]
              @ic_offset = offset
              ic_values = []
            ic_values.push(ins.dst) if offset == @ic_offset
        if op == :call_asm
          pool_sid = nil
          # Even an empty template may stage arguments in x0..x7.
          needs_frame = true
          if ins.extra[0] != ""
            @has_inline_asm = true
            body = direct_asm_body(ins)
            if body == nil
              @spill_asm = true
            else
              @direct_asm = {} if @direct_asm == nil
              @direct_asm[ins.dst] = body
          if ins.extra[1] != nil
            ai_t = 0
            while ai_t < ins.extra[1].size()
              check_sym_tls_call(ins.extra[1][ai_t][1], ins.extra[1][ai_t][2])
              ai_t += 1
        elsif op == :gep && ins.extra != nil
          ai_t = 0
          while ai_t < ins.extra.size()
            check_sym_tls_call(ins.extra[ai_t][0], ins.extra[ai_t][1])
            ai_t += 1
        elsif op == :frem
          @has_any_call = true
        elsif op == :intrinsic
          if pool_sid != nil && ins.pred == "threadlocal.address.p0" && ins.extra != nil && ins.extra.size() == 1
            arg = ins.extra[0]
            if arg[1] == LLOP_SYM && arg[2] == pool_sid && ins.dst >= 0
              pool_values = [] if pool_values == nil
              pool_values.push(ins.dst)
          if ins.extra != nil
            ai_t = 0
            while ai_t < ins.extra.size()
              check_sym_tls_call(ins.extra[ai_t][1], ins.extra[ai_t][2])
              ai_t += 1
          if ins.pred == "memcpy.p0.p0.i64" || ins.pred == "memmove.p0.p0.i64" || (ins.pred == "memset.p0.i64" && !ll_is_inline_zero_memset?(ins) && !inline_byte_fill?(ins)) || ins.pred == "threadlocal.address.p0" || ins.pred == "sin.f64" || ins.pred == "cos.f64" || ins.pred == "tan.f64" || ins.pred == "exp.f64" || ins.pred == "log.f64" || ins.pred == "pow.f64" || ins.pred == "sin.f32" || ins.pred == "cos.f32" || ins.pred == "tan.f32" || ins.pred == "exp.f32" || ins.pred == "log.f32" || ins.pred == "pow.f32"
            @has_any_call = true
          elsif ins.pred == "frameaddress.p0"
            needs_frame = true
        elsif op == :atomicrmw || op == :cmpxchg || op == :fence
          needs_frame = true
        elsif op == :call
          @has_any_call = true
          if ins.k0 == LLOP_SYM
            cnm = @mod_info.sym_list[ins.v0]
            # An imported allocation may call libc directly. A module
            # definition named malloc has no such guarantee.
            if pool_sid != nil && !cnm.starts_with?(CINDER_RT_ALIAS)
              pool_sid = nil if cnm != "malloc" || @mod_info.sym_kind[ins.v0] != LLSYM_EXT_FN
            if cnm == "setjmp" || cnm == "_setjmp" || cnm == "sigsetjmp" || cnm == "_sigsetjmp"
              @has_returns_twice = true
          elsif pool_sid != nil && !runtime_allocator_call?(blk.insts, ii)
            pool_sid = nil
          if ins.extra != nil
            va_fixed = (@is_macho && ins.ty2 >= 0) ? ins.ty2 : 1000000
            gi = 0; fi = 0; st_n = 0
            ai = 0
            while ai < ins.extra.size()
              aty = ins.extra[ai][0]
              if aty == LLTY_SRET
                nil
              elsif aty == LLTY_I128
                gi = wide_arg_start(gi)
                if ai < va_fixed && gi <= 6
                  gi += 2
                else
                  gi = 8
                  # st_n counts eight-byte slots, including any alignment hole.
                  st_n = ((st_n + 1) & -2) + 2
              elsif ai >= va_fixed
                st_n += 1
              elsif aty == LLTY_F64 || aty == LLTY_F32 || aty == LLTY_F16
                if fi < 8
                  fi += 1
                else
                  st_n += 1
              else
                if gi < 8
                  gi += 1
                else
                  st_n += 1
              ai += 1
            max_stack_args = st_n if st_n > max_stack_args
        ii += 1
      bi += 1

    # A sibling jump restores the frame before control transfers. A
    # frame address or a stack allocation could still be visible to the
    # callee, including through another object, so require neither.
    @sibling_exit = @do_peephole && @opt_cfg.opt_level >= 3 && @opt_cfg.pass_enabled?("leaf-frame-elim") && !needs_frame && !@opt_cfg.debug && !@opt_cfg.frame_pointers && !@has_returns_twice && !@fn_ir.is_preserve_most && @fn_ir.alloca_bytes == 0 && @fn_ir.ret_ty == LLTY_I64

    # In loops calling only the imported runtime helpers, reuse the inline
    # cache register for the TLS address. The pointed-to pool can change.
    if pool_sid == nil || !back_edge || @has_returns_twice || @fn_ir.is_preserve_most
      pool_values = nil
    # Make the fixed address known before coloring. Otherwise its
    # unused live range can evict a real value from x19..x27.
    fixed = ic_values != nil ? ic_values : pool_values
    if @fn_ir.val_slot == nil || fixed != nil || @whole_vecs
      promote = @opt_cfg.opt_level >= 2 && @opt_cfg.pass_enabled?("reg-promote")
      homes = @whole_vecs ? assign_vector_registers() : nil
      ll_assign_stack_slots(@fn_ir, promote, fixed, homes)
    if pool_values != nil
      @fn_ir.uses_ic = true
      @fn_ir.ic_sym_id = pool_sid
    if fixed != nil
      @slot_reg_g[@fn_ir.val_slot[fixed[0]]] = R_X28

    # Check incoming stack parameters (`> 8` GPR or `> 8` FP params require FP-relative stack access)
    has_in_stack_params = false
    pg = 0; pf = 0; pi = 0
    while pi < @fn_ir.n_params
      pty = @fn_ir.param_tys[pi]
      if pty == LLTY_F64 || pty == LLTY_F32 || pty == LLTY_F16
        pf += 1
        has_in_stack_params = true if pf > 8
      elsif pty == LLTY_I128
        pg = wide_arg_start(pg) + 2
        has_in_stack_params = true if pg > 8
      else
        pg += 1
        has_in_stack_params = true if pg > 8
      pi += 1

    scalar_calls = false
    available = 0
    # Promote hottest scalar slots into hardware registers when `-freg-promote` is active!
    if @opt_cfg.pass_enabled?("reg-promote") && !@fn_ir.is_preserve_most && !@has_returns_twice && @fn_ir.slot_is_fp != nil
      fast_map = @fn_ir.fast_slots
      # v16 is scratch. Vector loops use v17..v24, so these
      # registers are available only for temporaries confined to one
      # block. v25..v31 can also hold parameters and PHIs in a leaf,
      # and in any function the values that no call finds alive.
      # Wide SSA values may occupy the entire vector register pool.
      caller_fp = !@has_wide128 && !@has_tls_call
      call_free = nil
      local_fp = @fn_ir.fast_fp_slots
      g_cands = []
      f_cands = []
      g_slot_n = 0
      f_slot_n = 0
      off = ((@fn_ir.alloca_bytes + 15) / 16) * 16
      while off < @fn_ir.phi_stage_off
        kind_fp = @fn_ir.slot_is_fp[off]
        if kind_fp == false
          su = @fn_ir.slot_uses[off]
          g_slot_n += 1
          if fast_map == nil || fast_map[off] == nil
            g_cands.push([off, su]) if su >= 3 || (su > 0 && @opt_cfg.opt_level >= 2)
        elsif kind_fp == true
          f_slot_n += 1
          if !@has_inline_asm && !@whole_vecs
            su = @fn_ir.slot_uses[off]
            local = local_fp != nil && local_fp[off] == true
            if call_free == nil && !local && !@has_wide128 && (@has_any_call || @has_tls_call) && @opt_cfg.opt_level >= 2
              call_free = LLA64VecRegs.new(@fn_ir, self, @has_tls_call).call_free_slots()
              call_free = {} if call_free == nil
            if su >= 3 || (su > 0 && ((caller_fp && (local || !@has_any_call)) || (call_free != nil && call_free[off] == true)))
              f_cands.push([off, su])
        off += 8
      # A frameless leaf must give every scalar slot a register, including
      # cold FP slots. Any spill at [sp + off] would overwrite its caller.
      # With no PHIs or calls, x0..x8 and x12..x15 are free throughout
      # the body. Keep x9..x11 and x16..x17 available for instruction selection.
      can_leaf = @opt_cfg.pass_enabled?("leaf-frame-elim") && !@opt_cfg.debug && !@opt_cfg.frame_pointers && !needs_frame && !@fn_ir.uses_ic && !has_in_stack_params && @fn_ir.alloca_bytes == 0
      scalar_join = false
      if can_leaf && (@has_any_call || max_phis > 0)
        # Up to three integer edge copies stage only in x9..x11.
        can_leaf = @do_peephole && @opt_cfg.opt_level >= 3 && !@has_wide128 && !@has_tls_call && !@has_inline_asm && f_slot_n == 0 && g_slot_n <= 13 && max_phis <= 3
        scalar_join = can_leaf && max_phis > 0 && scalar_join_leaf?()
        can_leaf = scalar_join || (can_leaf && @has_any_call && max_phis <= 1 && tail_dispatch?())
        @tail_leaf = can_leaf && @has_any_call
      if can_leaf && @has_wide128
        @wide_pairs = wide_leaf_pairs()
        can_leaf = @wide_pairs != nil
      if can_leaf && g_slot_n <= 13 && f_slot_n <= 7
        # The allocator pins parameters in declaration order before all
        # other slots. Walking in that order leaves GPR arguments in place.
        direct_fp = pf > 0 && leaf_fp_args_in_place?()
        gi = R_X0; fi = 0; off = 0
        while off < @fn_ir.phi_stage_off
          kind_fp = @fn_ir.slot_is_fp[off]
          if kind_fp == true
            @slot_reg_f[off] = direct_fp && fi < pf ? fi : R_D25 + fi
            fi += 1
          elsif kind_fp == false
            gi = R_X12 if gi == R_X9
            @slot_reg_g[off] = gi
            gi += 1
          off += 8
        # The indexed-loop allocator borrows the argument bank. Frameless
        # joins already have live PHIs there, including loop invariants.
        @loop_arg_limit = -1 if scalar_join
        if scalar_join && @opt_cfg.pass_enabled?("licm")
          spare = []
          while gi <= R_X15
            spare.push(gi) if gi >= R_X12
            gi += 1
          # Scalar arithmetic and zero-displacement reads need neither
          # address scratch register. A terminal jump may overwrite both
          # once the loop is finished and its constants are dead.
          if @leaf_address_scratch_free
            spare.push(R_X16)
            spare.push(R_X17)
          promote_loop_constants(spare, true)
        @omit_frame = true
        @out_arg_bytes = 0
        @local_base = 0
        @save_off = 0
        @save_bytes = 0
        @asm_spill_off = 0
        @body_frame_bytes = 0
        return nil

      lla64_sort_slot_candidates(g_cands)
      lla64_sort_slot_candidates(f_cands)

      # The linear scan excludes values defined by, consumed by or live
      # across inline assembly. An unrelated asm block need not force
      # all of the function's short-lived GPR values onto the stack.
      # Local temporaries use the argument registers from x7 down.
      # Keep TLS promotions below the lowest one used by any block.
      arg_limit = R_X7
      if fast_map != nil
        fast_regs = [R_X13, R_X14, R_X15, R_X8, R_X7, R_X6, R_X5, R_X4]
        fkeys = fast_map.keys()
        fki = 0
        while fki < fkeys.size()
          foff = fkeys[fki]
          fidx = fast_map[foff]
          if fidx >= 0 && fidx < fast_regs.size()
            r = fast_regs[fidx]
            @slot_reg_g[foff] = r
            arg_limit = r - 1 if r <= arg_limit
          fki += 1

      cs_g_pool = @fn_ir.uses_ic ? [R_X19, R_X20, R_X21, R_X22, R_X23, R_X24, R_X25, R_X26, R_X27] : [R_X19, R_X20, R_X21, R_X22, R_X23, R_X24, R_X25, R_X26, R_X27, R_X28]
      available = 0
      # The same liveness proof applies to ordinary scalar wrappers.
      scalar_calls = @has_any_call && !@has_tls_call && !@has_inline_asm && !@fn_ir.uses_ic && f_slot_n == 0 && g_slot_n <= 32
      if ((@is_macho && @has_tls_call) || scalar_calls) && !@has_wide128 && !needs_frame && @opt_cfg.opt_level >= 3
        available = caller_saved_slots()
      taken = 0
      busy = nil
      int_regs = nil
      if g_cands.size() > 0 && @opt_cfg.opt_level >= 2
        int_regs = LLA64IntRegs.new(@fn_ir, self, @has_tls_call)
        busy = int_regs.busy_registers(g_cands, @slot_reg_g, pg < 8 ? pg : 8)
      gi = 0
      while gi < g_cands.size()
        off = g_cands[gi][0]
        chosen = -1
        if available != 0 && (available & (1 << (off >> 3))) != 0
          r = @first_volatile
          while r <= arg_limit
            if (taken & (1 << r)) == 0 && (@arg_conflicts[r] & (1 << (off >> 3))) == 0
              chosen = r
              break
            r += 1
        if chosen < 0 && busy != nil && gi < busy.size()
          chosen = lla64_free_caller_reg(busy[gi] | taken)
        if chosen >= 0
          @slot_reg_g[off] = chosen
          @loop_arg_limit = chosen - 1 if chosen <= @loop_arg_limit
          taken = taken | (1 << chosen)
        elsif g_cands[gi][1] >= 3 && @used_cs_g.size() < cs_g_pool.size()
          r = cs_g_pool[@used_cs_g.size()]
          @slot_reg_g[off] = r
          @used_cs_g.push(r)
        gi += 1
      if busy != nil && @opt_cfg.opt_level >= 3 && g_cands.size() > @used_cs_g.size()
        int_regs.promote_path_loads(@slot_reg_g, taken)
      if @opt_cfg.opt_level >= 3 && @opt_cfg.pass_enabled?("licm")
        promote_loop_constants(cs_g_pool)
      # Assign the hottest live ranges first, using the most restricted
      # compatible register class before paying for a callee save.
      next_local = R_D17
      next_leaf = R_D25
      next_saved = R_D8
      fi = 0
      while fi < f_cands.size()
        off = f_cands[fi][0]
        local = local_fp != nil && local_fp[off] == true
        if caller_fp && local && next_local <= R_D24
          @slot_reg_f[off] = next_local
          next_local += 1
        elsif ((caller_fp && (local || !@has_any_call)) || (call_free != nil && call_free[off] == true)) && next_leaf <= R_D31
          @slot_reg_f[off] = next_leaf
          @leaf_reg_live.push(next_leaf) if !local
          next_leaf += 1
        elsif next_saved <= R_D15 && f_cands[fi][1] >= 3
          @slot_reg_f[off] = next_saved
          @used_cs_f.push(next_saved)
          next_saved += 1
        fi += 1

      # AAPCS64 preserves the low 64 bits of d8..d15. Give the FP
      # allocator first pick. In a scalar loop with more live words
      # than preserved GPRs, keep the hottest remaining slots there.
      # FMOV is a bit transfer, including for tagged values and NaNs.
      # Two ordinary loop reads outweigh the one-time save and
      # restore. Never compete with whole-vector homes or asm.
      if next_saved <= R_D15 && @used_cs_g.size() == cs_g_pool.size() && @has_any_call && @fn_ir.loop_headers != nil
        if @is_macho && @opt_cfg.opt_level >= 3 && @opt_cfg.tuning().chip == "apple-m3-max" && !@has_inline_asm && !@whole_vecs
          g_cands.each ->(cand)
            break if next_saved > R_D15 || cand[1] < 64
            slot = cand[0]
            next if @slot_reg_g[slot] != nil
            @word_regs = {} if @word_regs == nil
            @word_regs[slot] = next_saved
            @used_cs_f.push(next_saved)
            next_saved += 1

    # Promote intra-block call-free `<2 x i64>` (`LLTY_V2I64`) SSA vectors directly to NEON `v16..v31`!
    if @do_simd && @has_wide128 && !@whole_vecs
      # The register belongs to one block. `load_op128` and `store_val128` know it, so within that block any
      # instruction may use the value.
      v2_def_blk = {}
      bi = 0
      while bi < @fn_ir.blocks.size()
        insts = @fn_ir.blocks[bi].insts
        ii = 0
        while ii < insts.size()
          ins = insts[ii]
          v2_def_blk[ins.dst] = bi if ins.ty == LLTY_V2I64 && ins.dst >= 0 && (ins.op == :load || ins.op == :and || ins.op == :or || ins.op == :xor)
          ii += 1
        bi += 1
      no_qreg = {}
      buf = []
      bi = 0
      while bi < @fn_ir.blocks.size()
        blk = @fn_ir.blocks[bi]
        blk.phis.each ->(ph)
          ph.extra.each ->(pr)
            no_qreg[pr[2]] = true if pr[1] == LLOP_VAL
        ii = 0
        while ii < blk.insts.size()
          ins = blk.insts[ii]
          cnt = ins.collect_val_uses(buf, -1)
          j = 0
          while j < cnt
            db = v2_def_blk[buf[j]]
            no_qreg[buf[j]] = true if db != nil && (db != bi || ins.op == :extractelement || ins.op == :extractvalue)
            j += 1
          ii += 1
        bi += 1

      bi = 0
      while bi < @fn_ir.blocks.size()
        blk = @fn_ir.blocks[bi]
        blk_has_call = false
        v2_defs = []
        ii = 0
        while ii < blk.insts.size()
          ins = blk.insts[ii]
          op = ins.op
          if op == :call || op == :frem || (op == :call_asm && ins.extra[0] != "") || (op == :intrinsic && (ins.pred == "memcpy.p0.p0.i64" || ins.pred == "memmove.p0.p0.i64" || (ins.pred == "memset.p0.i64" && !ll_is_inline_zero_memset?(ins) && !inline_byte_fill?(ins))))
            blk_has_call = true
          elsif is_sym_tls_call?(ins.k0, ins.v0) || is_sym_tls_call?(ins.k1, ins.v1) || is_sym_tls_call?(ins.k2, ins.v2)
            blk_has_call = true
          if ins.dst >= 0 && v2_def_blk[ins.dst] == bi && !no_qreg[ins.dst]
            v2_defs.push(ins.dst)
          ii += 1
        if !blk_has_call && v2_defs.size() > 0 && v2_defs.size() <= 16
          qi = 0
          while qi < v2_defs.size()
            @vec_reg_q[v2_defs[qi]] = 16 + qi
            qi += 1
        bi += 1

    # A short indexed loop may select the destination of a guarded
    # store. Share the outgoing area with calls outside that region.
    if store_arm && max_phis > 0 && max_stack_args == 0 && @do_peephole && @opt_cfg.opt_level >= 3 && @opt_cfg.apple_m3_schedule?(@is_macho) && @opt_cfg.pass_enabled?("if-conversion")
      max_stack_args = 1
    @out_arg_bytes = ((max_stack_args * 8 + 15) / 16) * 16
    @local_base = @out_arg_bytes
    # Only wide copies and edges that can invoke a TLS resolver need
    # simultaneous stack staging. Keep the shared layout for those cases.
    @save_off = @local_base + (wide_phi || @has_tls_call ? @fn_ir.frame_slots_bytes : @fn_ir.phi_stage_off)

    # Logical slots remain stable for register selection and parallel
    # copies. Only unpromoted scalars need physical stack locations.
    # Keep the addressable prefix even if every SSA value has a
    # register. A real wide slot adds at least 16 bytes, unlike a
    # dead wide type left in val_tys by scalar replacement.
    prefix = (@fn_ir.alloca_bytes + 15) & -16
    scalar_end = (prefix + 8 * @fn_ir.n_scalar_slots + 15) & -16
    scalar = (@has_tls_call || scalar_calls) && !tls_phi && !wide_phi && !needs_frame && !@fn_ir.has_loop_call && !@whole_vecs && @fn_ir.phi_stage_off == scalar_end
    if scalar && @fn_ir.slot_is_fp != nil && !@fn_ir.is_preserve_most && !@has_returns_twice && @opt_cfg.opt_level >= 3
      bytes = prefix
      offsets = {}
      off = prefix
      while off < @fn_ir.phi_stage_off
        if @fn_ir.slot_is_fp[off] != nil && @slot_reg_g[off] == nil && @slot_reg_f[off] == nil
          # Keep space for LLA64CallLoop to borrow idle homes when
          # there are hot spills. Cold exits alone need no such area.
          if @fn_ir.loop_headers != nil && @fn_ir.slot_uses[off] >= 3
            offsets = nil
            break
          offsets[off] = @local_base + bytes
          bytes += 8
        off += 8
      if offsets != nil
        @spill_offsets = offsets
        @save_off = @local_base + ((bytes + 15) & -16)

    if @fn_ir.is_preserve_most
      @save_bytes = 208    # x1..x15 (120->128) + x19..x28 (80) = 208 bytes (16-byte aligned)
    elsif @spill_asm
      @save_bytes = 80     # x19..x28 (5 pairs = 80 bytes)
    else
      ng_pairs = (@used_cs_g.size() + 1) / 2
      nf_pairs = (@used_cs_f.size() + 1) / 2
      ic_pair  = @fn_ir.uses_ic ? 16 : 0
      @save_bytes = ng_pairs * 16 + nf_pairs * 16 + ic_pair

    @asm_spill_off = @save_off + @save_bytes
    asm_spill_bytes = (@spill_asm && @used_cs_g.size() > 0) ? 80 : 0
    @body_frame_bytes = ((@asm_spill_off + asm_spill_bytes + 15) / 16) * 16

    nil

  -> spill_offset(slot)
    @spill_offsets == nil ? @local_base + slot : @spill_offsets[slot]

  -> slot_sp_off(val_id)
    @local_base + @fn_ir.val_slot[val_id]

  -> constant_gep_offset(ins)
    return ins.v1 if ins.extra == nil
    return nil if ins.extra.size() != 1 || ins.extra[0][0] != LLOP_IMM
    ins.v1 + ins.extra[0][1] * ins.extra[0][2]

  # Materialize symbol address into `rd`
  -> load_sym_addr(rd, sym_id, addend = 0)
    if sym_id == @fn_ir.ic_sym_id && @fn_ir.uses_ic
      addend -= @ic_offset
      if addend == 0
        @a.mov_r(rd, R_X28) if rd != R_X28
      else
        @a.add_sp_imm(rd, R_X28, addend, R_X17)
      return nil
    sn = @mod_info.sym_list[sym_id]
    sk = @mod_info.sym_kind[sym_id]
    if sk == LLSYM_TLS
      return @a.addr_tls_elf(rd, sn, addend) if !@is_macho
      # Apple ARM64 TLV ABI (`_tlv_get_addr` / `_tlv_bootstrap`) preserves x1..x15 and q0..q31;
      # only x0, x16, x17, lr, nzcv are clobbered — preserve x0 in R_X12 (zero stack ops!).
      if rd == R_X0
        @a.addr_tls_macos(sn, addend)
      else
        @a.mov_r(R_X12, R_X0)
        @a.addr_tls_macos(sn, addend)
        @a.mov_r(rd, R_X0)
        @a.mov_r(R_X0, R_X12)
    elsif sk == LLSYM_DEF_FN || sk == LLSYM_DEF_DATA
      @a.addr_sym_local(rd, sn, addend)
    else
      @a.addr_sym_got(rd, sn, addend)
    nil

  # Load 64-bit integer/ptr operand `(kind, val)` into `rd`
  # A just-written slot and its source register still agree until the
  # next instruction or label. Only reuse the requested register. Other
  # scratch choices may be clobbered while staging the second operand.
  -> slot_copy_live?(slot, rd)
    @copy_end == @a.buf.len && @copy_end != @a.last_bind && @copy_slot == slot && @copy_source == rd

  # Keep a loop-carried 64-bit sum in its saved SIMD register. Only
  # the new term crosses register banks, off the recurrence path.
  -> try_word_accumulator?(ins)
    return false if ins.k0 != LLOP_VAL || ins.k1 != LLOP_VAL
    slot = @fn_ir.val_slot[ins.dst]
    acc = @word_regs[slot]
    return false if acc == nil || @slot_reg_g[slot] != nil
    if @fn_ir.val_slot[ins.v0] == slot
      term = ins.v1
    elsif @fn_ir.val_slot[ins.v1] == slot
      term = ins.v0
    else
      return false
    from = @fn_ir.val_slot[term]
    other = @slot_reg_g[from]
    if other != nil
      @a.fmov_d_x(R_D0, other)
      @a.add_2d(acc, acc, R_D0)
    elsif @word_regs[from] != nil
      @a.add_2d(acc, acc, @word_regs[from])
    else
      return false
    true

  -> load_word_slot(rd, slot, narrow = false)
    reg = @word_regs != nil ? @word_regs[slot] : nil
    if reg != nil
      narrow ? @a.fmov_w_s(rd, reg) : @a.fmov_x_d(rd, reg)
    elsif narrow
      @a.ldr_w(rd, R_SP, spill_offset(slot), R_X17)
    else
      @a.ldr_x(rd, R_SP, spill_offset(slot), R_X17)

  -> store_word_slot(rs, slot)
    reg = @word_regs != nil ? @word_regs[slot] : nil
    if reg != nil
      @a.fmov_d_x(reg, rs)
    else
      @a.str_x(rs, R_SP, spill_offset(slot), R_X17)

  -> load_op64(rd, kind, val, ty = 64)
    if kind == LLOP_VAL
      raw_sl = @fn_ir.val_slot[val]
      pr = @slot_reg_g[raw_sl]
      # Reading a W register or loading a word also zeroes the high half.
      if ty == LLTY_I32
        if pr != nil
          @a.mov_w(rd, pr)
        else
          load_word_slot(rd, raw_sl, true)
        return nil
      if !slot_copy_live?(raw_sl, rd)
        if pr != nil
          @a.mov_r(rd, pr) if rd != pr
        else
          load_word_slot(rd, raw_sl)
      # Canonicalize narrow integer widths if needed
      if ty == LLTY_I1
        @a.and_xi(rd, rd, 1)
      elsif ty == LLTY_I8
        @a.uxtb_x(rd, rd)
      elsif ty == LLTY_I16
        @a.uxth_x(rd, rd)
    elsif kind == LLOP_IMM
      # A negative literal has the same low bits as a value read from a slot.
      @a.mov_imm64(rd, ty > 0 && ty < 64 ? ll_zext_ty(val, ty) : val)
    elsif kind == LLOP_SYM
      load_sym_addr(rd, val, 0)
    else
      @a.movz_x(rd, 0)
    nil

  -> store_val64(val_id, rs)
    raw_sl = @fn_ir.val_slot[val_id]
    pr = @slot_reg_g[raw_sl]
    if pr != nil
      @a.mov_r(pr, rs) if pr != rs
    else
      store_word_slot(rs, raw_sl)
    if @do_peephole && pr != rs && rs != R_X17
      @copy_end = @a.buf.len
      @copy_slot = raw_sl
      @copy_source = rs
    nil

  # Return promoted GPR directly for 64-bit/ptr SSA values, else materialize into `scratch_r`.
  -> reg_op64(scratch_r, kind, val, ty = 64)
    if kind == LLOP_VAL && (ty == LLTY_I64 || ty == LLTY_PTR)
      pr = @slot_reg_g[@fn_ir.val_slot[val]]
      return pr if pr != nil
    if kind == LLOP_IMM && @loop_constants != nil && ty == LLTY_I64
      reg = @loop_constants[val]
      return reg if reg != nil
    load_op64(scratch_r, kind, val, ty)
    scratch_r

  # CSEL treats register 31 as zero on either input. Keep this
  # local to selects since some other instructions read SP instead.
  -> select_operand(scratch, kind, value, ty = LLTY_I64)
    return R_XZR if kind == LLOP_IMM && value == 0
    reg_op64(scratch, kind, value, ty)

  # Return promoted GPR directly for ANY scalar integer SSA value without width-canonicalizing.
  -> reg_op_raw(scratch_r, kind, val)
    if kind == LLOP_VAL
      pr = @slot_reg_g[@fn_ir.val_slot[val]]
      return pr if pr != nil
      load_op64(scratch_r, kind, val, LLTY_I64)
      return scratch_r
    reg_op64(scratch_r, kind, val)

  # Return canonical `i1` (`0` or `1`) operand directly in its promoted GPR (zero redundant `and #1`!).
  -> reg_op_i1(scratch_r, kind, val)
    if kind == LLOP_VAL
      pr = @slot_reg_g[@fn_ir.val_slot[val]]
      return pr if pr != nil
      load_op64(scratch_r, kind, val, LLTY_I64)
      return scratch_r
    if kind == LLOP_IMM
      @a.movz_x(scratch_r, val & 1)
      return scratch_r
    load_op64(scratch_r, kind, val, LLTY_I1)
    scratch_r

  # Return promoted GPR for `val_id`, or `fallback_r` when spilled.
  -> dst_reg64(val_id, fallback_r = R_X9)
    return R_X0 if val_id == @return_id
    pr = @slot_reg_g[@fn_ir.val_slot[val_id]]
    pr != nil ? pr : fallback_r

  -> commit_dst64(val_id, res_r)
    if val_id == @return_id
      @a.mov_r(R_X0, res_r)
      @return_ready = true
      return nil
    store_val64(val_id, res_r)

  # Load 128-bit / `<2 x i64>` operand `(kind, val)` into `(rd_lo, rd_hi)`
  -> load_op128(rd_lo, rd_hi, kind, val)
    if kind == LLOP_VAL && @vec_reg_q[val] != nil
      @a.fmov_x_d(rd_lo, @vec_reg_q[val])
      @a.umov_d_lane1(3, @vec_reg_q[val])
      @a.fmov_x_d(rd_hi, 3)
    elsif kind == LLOP_VAL
      off = slot_sp_off(val)
      if off >= 0 && off <= 504 && (off & 7) == 0
        @a.ldp_x(rd_lo, rd_hi, R_SP, off)
      else
        @a.ldr_x(rd_lo, R_SP, off, R_X17)
        @a.ldr_x(rd_hi, R_SP, off + 8, R_X17)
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
    if @vec_reg_q[val_id] != nil
      @a.fmov_d_x(@vec_reg_q[val_id], rs_lo)
      @a.ins_d_lane1_x(@vec_reg_q[val_id], rs_hi)
    elsif off >= 0 && off <= 504 && (off & 7) == 0
      @a.stp_x(rs_lo, rs_hi, R_SP, off)
    else
      @a.str_x(rs_lo, R_SP, off, R_X17)
      @a.str_x(rs_hi, R_SP, off + 8, R_X17)
    nil

  # Load double operand `(kind, val)` into `dd`
  -> load_op_f64(dd, kind, val)
    if kind == LLOP_VAL
      raw_sl = @fn_ir.val_slot[val]
      pr = @slot_reg_f[raw_sl]
      if pr != nil
        @a.fmov_d(dd, pr) if dd != pr
      else
        @a.ldr_d(dd, R_SP, spill_offset(raw_sl), R_X17)
    elsif val == 0
      @a.fmov_d_x(dd, R_XZR)
    elsif !@a.try_fmov_imm?(dd, val, false)
      @a.mov_imm64(R_X16, val)
      @a.fmov_d_x(dd, R_X16)
    nil

  # Load float (`LLTY_F32`) operand `(kind, val)` into `sd` as IEEE-754 binary32
  -> load_op_f32(sd, kind, val)
    if kind == LLOP_VAL
      raw_sl = @fn_ir.val_slot[val]
      pr = @slot_reg_f[raw_sl]
      if pr != nil
        @a.fmov_s(sd, pr) if sd != pr
      else
        @a.ldr_d(sd, R_SP, spill_offset(raw_sl), R_X17)
    elsif val == 0
      @a.fmov_s_w(sd, R_XZR)
    elsif !@a.try_fmov_imm?(sd, val, true)
      @a.mov_imm64(R_X16, val)
      @a.fmov_d_x(R_D16, R_X16)
      @a.fcvt_s_d(sd, R_D16)
    nil

  # Load half (`LLTY_F16`) operand `(kind, val)` into `hd` as IEEE-754 binary16
  -> load_op_f16(hd, kind, val)
    if kind == LLOP_VAL
      raw_sl = @fn_ir.val_slot[val]
      pr = @slot_reg_f[raw_sl]
      if pr != nil
        @a.fmov_d(hd, pr) if hd != pr
      else
        @a.ldr_d(hd, R_SP, spill_offset(raw_sl), R_X17)
    else
      @a.mov_imm64(R_X16, val)
      @a.fmov_d_x(R_D16, R_X16)
      @a.fcvt_h_d(hd, R_D16)
    nil

  # Darwin permits an odd starting register for an i128 pair. Other
  # AAPCS64 targets round up to an even register. Never split a pair.
  -> wide_arg_start(gi)
    @is_macho ? gi : ((gi + 1) & -2)

  # The bytes a fixed (non-variadic) argument of type `ty` takes when it is passed on the stack. Apple's arm64 ABI
  # packs them at their natural size and alignment (a BOOL then a uint16 sit at [sp+0] and [sp+2]); AAPCS64
  # elsewhere gives each an 8-byte slot. (2026-12-01: 8-byte slots on macOS put NSEvent
  # keyEventWithType:…isARepeat:keyCode:'s keyCode at [sp+8], so AppKit read key 0, "a", for every posted key.)
  -> stack_arg_size(ty)
    return 8 if !@is_macho
    return 1 if ty == LLTY_I1 || ty == LLTY_I8
    return 2 if ty == LLTY_I16 || ty == LLTY_F16
    return 4 if ty == LLTY_I32 || ty == LLTY_F32
    8

  -> load_op_fp_any(rd, kind, val, ty)
    if ty == LLTY_F32
      load_op_f32(rd, kind, val)
    elsif ty == LLTY_F16
      load_op_f16(rd, kind, val)
    else
      load_op_f64(rd, kind, val)
    nil

  # Only leaves proven free of FP scratch uses can retain incoming d0..d7.
  -> reg_op_fp(scratch, kind, val, ty)
    if kind == LLOP_VAL
      pr = @slot_reg_f[@fn_ir.val_slot[val]]
      return pr if pr != nil
    load_op_fp_any(scratch, kind, val, ty)
    scratch

  -> dst_reg_fp(val_id)
    pr = @slot_reg_f[@fn_ir.val_slot[val_id]]
    pr != nil ? pr : R_D0

  -> store_val_f64(val_id, ds)
    raw_sl = @fn_ir.val_slot[val_id]
    pr = @slot_reg_f[raw_sl]
    if pr != nil
      @a.fmov_d(pr, ds) if pr != ds
    else
      @a.str_d(ds, R_SP, spill_offset(raw_sl), R_X17)
    nil

  -> phi_arg(ph, pred)
    j = 0
    while j < ph.extra.size()
      return ph.extra[j] if ph.extra[j][0] == pred
      j += 1
    nil

  # Jump directly to the join if every incoming value is already
  # in the slot assigned to its PHI result.
  # A call-input join reads x0 even if its ordinary slot coalesced.
  # Apply this to regional loop edges as well as global branch targets.
  -> identity_edge?(pred, succ)
    return false if @call_inputs != nil && @call_inputs[succ.id]
    phis = succ.phis
    slots = @fn_ir.val_slot
    pi = 0
    while pi < phis.size()
      ph = phis[pi]
      return false if ph.ty != LLTY_I64 && ph.ty != LLTY_PTR && !(@whole_vecs && ll_fp_bank?(ph.ty))
      arg = phi_arg(ph, pred)
      return false if arg == nil || arg[1] != LLOP_VAL || slots[ph.dst] < 0 || slots[ph.dst] != slots[arg[2]]
      pi += 1
    true

  -> call_predecessors
    if @call_preds == nil
      @call_preds = ll_live_predecessors(@fn_ir.blocks, nil)
      # Charge even failed searches. Nested or irreducible loops may
      # otherwise walk the same large subgraph once per PHI block.
      @region_budget = 4 * @fn_ir.blocks.size()
    @call_preds

  -> region_block_available?(id)
    return false if @region_budget <= 0 || (@lowered != nil && @lowered[id])
    @region_budget -= 1
    true

  # Return branch target label for jumping from `pred_bid` -> `succ_bid` (creating a PHI copy thunk if `succ` has PHIs!)
  -> branch_target_label(pred_bid, succ_bid)
    return @call_region.target(pred_bid, succ_bid) if @call_region != nil
    succ = @fn_ir.blocks[succ_bid]
    if succ.phis.size() == 0
      # Inlined void wrappers often leave a chain of empty exit blocks.
      # Branch to the first real work or directly to the epilogue.
      if @do_peephole && !@omit_frame && @l_epi >= 0
        depth = 0
        while succ.insts.size() == 1
          term = succ.insts[0]
          return @l_epi if term.op == :ret_void
          break if term.op != :br
          return @blk_labels[succ_bid] if depth >= 4
          succ = @fn_ir.blocks[term.v0]
          return @blk_labels[succ_bid] if succ.phis.size() != 0
          depth += 1
        # Skip an empty hop to nearby code. For distant targets keep
        # the original layout, except when rejoining a loop latch.
        # Inlined calls can put the latch far from the caller's exit.
        if depth > 0 && succ.id < pred_bid
          target = @blk_labels[succ.id]
          start = @a.labels[target]
          return target if start >= 0 && @a.buf.len - start <= 32 * 4
          if start >= 0 && succ.insts.size() > 0
            last = succ.insts.last()
            if last.op == :cond_br
              if last.v1 < succ.id && @fn_ir.blocks[last.v1].phis.size() > 0
                return target
              if last.v2 < succ.id && @fn_ir.blocks[last.v2].phis.size() > 0
                return target
      return @blk_labels[succ_bid]
    if @do_peephole && identity_edge?(pred_bid, succ)
      return @blk_labels[succ_bid]
    key = pred_bid.to_s() + ":" + succ_bid.to_s()
    existing = @edge_labels[key]
    return existing if existing != nil
    el = @a.new_label()
    @edge_labels[key] = el
    @edge_list.push([pred_bid, succ_bid, el])
    el

  # Pairs are disjoint and named by their low register.
  -> emit_pair_binary(op, rd, x, y)
    a = @a
    if op == :add
      a.adds_r(rd, x, y)
      a.adc_x(rd + 1, x + 1, y + 1)
    elsif op == :sub
      a.subs_r(rd, x, y)
      a.sbc_x(rd + 1, x + 1, y + 1)
    elsif op == :and
      a.and_r(rd, x, y)
      a.and_r(rd + 1, x + 1, y + 1)
    elsif op == :or
      a.orr_r(rd, x, y)
      a.orr_r(rd + 1, x + 1, y + 1)
    elsif op == :xor
      a.eor_r(rd, x, y)
      a.eor_r(rd + 1, x + 1, y + 1)
    elsif op == :mul
      a.mul_x(rd, x, y)
      a.umulh_x(rd + 1, x, y)
      a.madd_x(rd + 1, x, y + 1, rd + 1)
      a.madd_x(rd + 1, x + 1, y, rd + 1)

  # EXTR collects the bits that cross the boundary between halves.
  -> emit_pair_shift(op, rd, x, sh)
    left = op == :shl
    signed = op == :ashr
    if sh == 0
      @a.mov_r(rd, x)
      @a.mov_r(rd + 1, x + 1)
    elsif sh < 64
      if left
        @a.extr_x(rd + 1, x + 1, x, 64 - sh)
        @a.lsl_xi(rd, x, sh)
      else
        @a.extr_x(rd, x + 1, x, sh)
        signed ? @a.asr_xi(rd + 1, x + 1, sh) : @a.lsr_xi(rd + 1, x + 1, sh)
    elsif left
      @a.lsl_xi(rd + 1, x, sh - 64)
      @a.mov_r(rd, R_XZR)
    else
      signed ? @a.asr_xi(rd, x + 1, sh - 64) : @a.lsr_xi(rd, x + 1, sh - 64)
      signed ? @a.asr_xi(rd + 1, x + 1, 63) : @a.mov_r(rd + 1, R_XZR)

  # EXTR extracts a constant-width window from a pair. With equal
  # operands the variable case is a rotate, and RORV masks the count.
  -> try_funnel_shift?(ins)
    args = ins.extra
    bits = args[0][0]
    left = ins.pred == "fshl.i32" || ins.pred == "fshl.i64"
    rd = dst_reg64(ins.dst)
    if args[2][1] == LLOP_IMM
      sh = args[2][2] & (bits - 1)
      if sh == 0
        src = args[left ? 0 : 1]
        rn = reg_op_raw(R_X9, src[1], src[2])
        bits == 32 ? @a.mov_w(rd, rn) : @a.mov_r(rd, rn)
      else
        hi = reg_op_raw(R_X9, args[0][1], args[0][2])
        lo = reg_op_raw(R_X10, args[1][1], args[1][2])
        pos = left ? bits - sh : sh
        bits == 32 ? @a.extr_w(rd, hi, lo, pos) : @a.extr_x(rd, hi, lo, pos)
    elsif args[0][1] == LLOP_VAL && args[1][1] == LLOP_VAL && args[0][2] == args[1][2]
      rn = reg_op_raw(R_X9, LLOP_VAL, args[0][2])
      rc = reg_op_raw(R_X10, args[2][1], args[2][2])
      if left
        @a.neg_w(R_X11, rc)
        rc = R_X11
      @a.rorv(rd, rn, rc, bits)
    else
      return false
    commit_dst64(ins.dst, rd)
    true

  # AArch64 can shift the second register before an ALU operation.
  # Do not move a producer across an instruction or extend its lifetime.
  -> try_shifted_operand?(shift, insts, ii)
    consumer = insts[ii]
    op = consumer.op
    bits = shift.ty == LLTY_PTR ? 64 : shift.ty
    return false if (consumer.ty == LLTY_PTR ? 64 : consumer.ty) != bits || shift.k0 != LLOP_VAL
    return false if shift.v1 <= 0 || shift.v1 >= bits || @fn_ir.val_uses == nil || @fn_ir.val_uses[shift.dst] != 1
    return false if op != :add && op != :sub && op != :and && op != :or && op != :xor
    return false if consumer.k0 != LLOP_VAL || consumer.k1 != LLOP_VAL
    if consumer.v1 == shift.dst
      base = consumer.v0
    elsif consumer.v0 == shift.dst && op != :sub
      base = consumer.v1
    else
      return false
    return false if base == shift.dst
    # On M3 a shifted ALU instruction adds latency to the unshifted
    # input. Let the shift run in parallel when its source is an
    # argument or the other operand is still being computed. Keep
    # small left shifts folded for scaled address calculations.
    if @split_early_shifts && base != shift.v0 && (shift.op != :shl || shift.v1 > 3)
      return false if shift.v0 < @fn_ir.n_params || (ii >= 2 && insts[ii - 2].dst == base)
    x = reg_op_raw(R_X9, LLOP_VAL, base)
    y = reg_op_raw(R_X10, LLOP_VAL, shift.v0)
    rd = dst_reg64(consumer.dst)
    sh = shift.v1
    kind = shift.op == :shl ? 0 : (shift.op == :lshr ? 1 : 2)
    if bits == LLTY_I32
      @a.add_w(rd, x, y, sh, kind) if op == :add
      @a.sub_w(rd, x, y, sh, kind) if op == :sub
      @a.and_w(rd, x, y, sh, kind) if op == :and
      @a.orr_w(rd, x, y, sh, kind) if op == :or
      @a.eor_w(rd, x, y, sh, kind) if op == :xor
    else
      @a.add_r(rd, x, y, sh, kind) if op == :add
      @a.sub_r(rd, x, y, sh, kind) if op == :sub
      @a.and_r(rd, x, y, sh, kind) if op == :and
      @a.orr_r(rd, x, y, sh, kind) if op == :or
      @a.eor_r(rd, x, y, sh, kind) if op == :xor
    commit_dst64(consumer.dst, rd)
    true

  # Variable shifts use just the low five or six bits of their
  # count. In those bits, (width - 1) - n is ~n and width - n is -n.
  # Only fold when every use is a shift count in this block.
  -> try_reverse_shift_count?(ins, insts, ii)
    width = ins.ty == LLTY_I32 ? 32 : 64
    if (ins.v0 != width - 1 && ins.v0 != width) || ins.k1 != LLOP_VAL || @fn_ir.val_uses == nil
      return false
    left = @fn_ir.val_uses[ins.dst]
    i = ii
    while i < insts.size() && i < ii + 32
      user = insts[i]
      if user.k1 == LLOP_VAL && user.v1 == ins.dst && user.ty == ins.ty && (user.op == :shl || user.op == :lshr || user.op == :ashr)
        left -= 1
        if left == 0
          rn = reg_op_raw(R_X9, ins.k1, ins.v1)
          rd = dst_reg64(ins.dst)
          ins.v0 == width ? @a.neg_w(rd, rn) : @a.mvn_w(rd, rn)
          commit_dst64(ins.dst, rd)
          return true
      i += 1
    false

  # ADD/SUB and CMP can use a 12-bit immediate optionally shifted by
  # twelve. CMN computes the same flags as subtraction of a small
  # negative literal, including carry (the zero case always uses CMP).
  -> try_arithmetic_imm?(ins)
    op = ins.op
    word = ins.ty == LLTY_I32
    if ins.k1 == LLOP_IMM && ins.k0 == LLOP_VAL
      v = ins.v1
      id = ins.v0
    elsif op == :add && ins.k0 == LLOP_IMM && ins.k1 == LLOP_VAL
      v = ins.v0
      id = ins.v1
    else
      return false
    v = ll_sext_ty(v, LLTY_I32) if word
    mag = v < 0 ? 0 - v : v
    sh = 0
    if mag > 4095
      return false if (mag & 4095) != 0 || mag > 16773120
      mag = mag >> 12
      sh = 1
    rn = reg_op_raw(R_X9, LLOP_VAL, id)
    if op == :icmp
      if word
        v < 0 ? @a.adds_wi(R_XZR, rn, mag, sh) : @a.subs_wi(R_XZR, rn, mag, sh)
      else
        v < 0 ? @a.cmn_i(rn, mag, sh) : @a.cmp_i(rn, mag, sh)
      return true
    rd = dst_reg64(ins.dst)
    add = (op == :add) != (v < 0)
    if word
      add ? @a.add_wi(rd, rn, mag, sh) : @a.sub_wi(rd, rn, mag, sh)
    elsif mag == 0
      rd = rn
    else
      add ? @a.add_i(rd, rn, mag, sh) : @a.sub_i(rd, rn, mag, sh)
    commit_dst64(ins.dst, rd)
    true

  # Fold (x & mask) | tag when the top halfword is wholly replaced.
  # A pointer mask may also clear low bits. Preserve those zeros with
  # AND before MOVK, even when the destination aliases the source.
  -> try_masked_tag?(payload, boxed)
    mask = payload.v1
    return false if mask <= 0 || mask > 0xFFFF_FFFF_FFFF
    return false if @fn_ir.val_uses == nil || @fn_ir.val_uses[payload.dst] != 1
    return false if boxed.ty != LLTY_I64 && boxed.ty != LLTY_PTR
    if boxed.k0 == LLOP_VAL && boxed.v0 == payload.dst && boxed.k1 == LLOP_IMM
      bits = boxed.v1
    elsif boxed.k1 == LLOP_VAL && boxed.v1 == payload.dst && boxed.k0 == LLOP_IMM
      bits = boxed.v0
    else
      return false
    return false if (bits & 0xFFFF_FFFF_FFFF) != 0
    width = lla64_low_ones_width(mask)
    enc = width == 0 ? a64_encode_bitmask_imm(mask, 64) : 0
    return false if enc < 0
    tag = (bits >> 48) & 0xFFFF
    rn = reg_op64(R_X9, payload.k0, payload.v0, payload.ty)
    rd = dst_reg64(boxed.dst, R_X9)
    if width == 0
      @a.logical_imm(:and, 64, rd, rn, enc)
      @a.movk_x(rd, tag, 3)
    elsif width == 48
      # MOVK overwrites exactly the bits the mask would have cleared.
      @a.mov_r(rd, rn) if rd != rn
      @a.movk_x(rd, tag, 3)
    elsif rd != rn
      # MOVZ clears the gap between the payload and the tag.
      @a.movz_x(rd, tag, 3)
      @a.bfxil_x(rd, rn, 0, width)
    else
      @a.ubfx_x(rd, rn, 0, width)
      @a.movk_x(rd, tag, 3)
    commit_dst64(boxed.dst, rd)
    true

  -> try_logical_imm?(ins)
    if ins.k1 == LLOP_IMM && ins.k0 == LLOP_VAL
      v = ins.v1
      id = ins.v0
    elsif ins.k0 == LLOP_IMM && ins.k1 == LLOP_VAL
      v = ins.v0
      id = ins.v1
    else
      return false
    bits = ins.ty == LLTY_I32 ? 32 : 64
    invert = ins.op == :xor && (v == -1 || (bits == 32 && v == 4294967295))
    enc = invert ? -1 : a64_encode_bitmask_imm(v, bits)
    return false if enc < 0 && !invert
    rn = reg_op_raw(R_X9, LLOP_VAL, id)
    rd = dst_reg64(ins.dst)
    if invert
      bits == 32 ? @a.mvn_w(rd, rn) : @a.mvn_x(rd, rn)
    else
      @a.logical_imm(ins.op, bits, rd, rn, enc)
    commit_dst64(ins.dst, rd)
    true

  # W-register arithmetic reads only the low word and clears the high
  # half on write. Loading through X9/X10 and zero-extending each input
  # would only introduce copies for promoted operands.
  -> emit_word_arithmetic(ins)
    op = ins.op
    x = reg_op_raw(R_X9, ins.k0, ins.v0)
    rd = dst_reg64(ins.dst)
    if @do_peephole && ins.k1 == LLOP_IMM && ins.v1 >= 0 && ins.v1 < 32 && (op == :shl || op == :lshr || op == :ashr)
      @a.lsl_wi(rd, x, ins.v1) if op == :shl
      @a.lsr_wi(rd, x, ins.v1) if op == :lshr
      @a.asr_wi(rd, x, ins.v1) if op == :ashr
    else
      y = reg_op_raw(R_X10, ins.k1, ins.v1)
      @a.add_w(rd, x, y) if op == :add
      @a.sub_w(rd, x, y) if op == :sub
      @a.and_w(rd, x, y) if op == :and
      @a.orr_w(rd, x, y) if op == :or
      @a.eor_w(rd, x, y) if op == :xor
      @a.mul_w(rd, x, y) if op == :mul
      @a.sdiv_w(rd, x, y) if op == :sdiv
      @a.udiv_w(rd, x, y) if op == :udiv
      if op == :srem || op == :urem
        op == :srem ? @a.sdiv_w(R_X11, x, y) : @a.udiv_w(R_X11, x, y)
        @a.msub_w(rd, R_X11, y, x)
      @a.lsl_w(rd, x, y) if op == :shl
      @a.asr_w(rd, x, y) if op == :ashr
      @a.lsr_w(rd, x, y) if op == :lshr
    commit_dst64(ins.dst, rd)

  # Dividing a signed integer by 2^k rounds toward zero. Add 2^k-1
  # only to negative inputs before the arithmetic right shift. The
  # remainder uses the same bias and subtracts it after masking.
  -> try_pow2_div?(ins)
    bits = ins.ty
    divisor = ins.v1
    signed = ins.op == :sdiv || ins.op == :srem
    rem = ins.op == :srem || ins.op == :urem
    return false if divisor <= 1 || !ll_is_pow2_pos?(divisor)
    sh = BitOps.trailing_zeros_u64(divisor ## u64)
    return false if sh >= bits || (signed && sh == bits - 1)
    x = reg_op_raw(R_X9, ins.k0, ins.v0)
    rd = dst_reg64(ins.dst)
    if bits == 32
      if signed
        @a.asr_wi(R_X11, x, 31)
        @a.add_w(rd, x, R_X11, 32 - sh, 1)
        if rem
          @a.ubfx_w(rd, rd, 0, sh)
          @a.sub_w(rd, rd, R_X11, 32 - sh, 1)
        else
          @a.asr_wi(rd, rd, sh)
      else
        rem ? @a.ubfx_w(rd, x, 0, sh) : @a.lsr_wi(rd, x, sh)
    elsif signed
      @a.asr_xi(R_X11, x, 63)
      @a.add_r(rd, x, R_X11, 64 - sh, 1)
      if rem
        @a.ubfx_x(rd, rd, 0, sh)
        @a.sub_r(rd, rd, R_X11, 64 - sh, 1)
      else
        @a.asr_xi(rd, rd, sh)
    else
      rem ? @a.ubfx_x(rd, x, 0, sh) : @a.lsr_xi(rd, x, sh)
    commit_dst64(ins.dst, rd)
    true

  # Positive non-power-of-two divisor d. With k = floor(log2 d), rounding
  # 2^(64+k)/d up introduces error < 2^63/2^(64+k) < 1/d for every i64.
  # The product therefore never crosses another quotient boundary. A
  # negative exact multiple lands just below its quotient, so adding the
  # sign bit after floor division implements truncation towards zero too.
  -> emit_signed_const_div(ins)
    d = ins.v1
    k = 0
    v = d
    while v > 1
      v = v >> 1
      k += 1
    wide = (1 ## int) << 64
    # Keep the division at arbitrary precision. Only the result fits i64.
    reciprocal = ((wide << k) + d - 1) / d
    multiplier = (reciprocal - wide) ## i64
    x = reg_op_raw(R_X9, ins.k0, ins.v0)
    rd = dst_reg64(ins.dst)
    # The unsigned multiplier's high bit is set. SMULH uses m - 2^64.
    @a.mov_imm64(R_X10, multiplier)
    @a.smulh_x(R_X11, x, R_X10)
    @a.add_r(R_X11, R_X11, x)
    @a.asr_xi(R_X11, R_X11, k)
    if ins.op == :srem
      @a.add_r(R_X11, R_X11, x, 63, 1)
      @a.mov_imm64(R_X10, d)
      @a.msub_x(rd, R_X11, R_X10, x)
    else
      @a.add_r(rd, R_X11, x, 63, 1)
    commit_dst64(ins.dst, rd)

  # MADD and MSUB have the same wrapping semantics as the individual
  # operations. A mask on the product can also disappear if the only use
  # of the sum retains a low field wholly preserved by that mask.
  -> emit_mul_accumulate(mul, insts, ii)
    uses = @fn_ir.val_uses
    return 0 if uses == nil || uses[mul.dst] != 1 || ii >= insts.size()
    product = mul
    masked = insts[ii].op == :and
    if masked
      product = insts[ii]
      return 0 if mul.ty != LLTY_I64 || ii + 2 >= insts.size() || product.ty != LLTY_I64 || uses[product.dst] != 1
      return 0 if product.k0 != LLOP_VAL || product.v0 != mul.dst || product.k1 != LLOP_IMM
    add = insts[masked ? ii + 1 : ii]
    return 0 if add.ty != mul.ty || (add.op != :add && add.op != :sub)
    left = add.k0 == LLOP_VAL && add.v0 == product.dst
    return 0 if left && add.op == :sub
    return 0 if !left && (add.k1 != LLOP_VAL || add.v1 != product.dst)
    if masked
      keep = insts[ii + 2]
      return 0 if uses[add.dst] != 1 || keep.op != :and || keep.ty != LLTY_I64
      return 0 if keep.k0 != LLOP_VAL || keep.v0 != add.dst || keep.k1 != LLOP_IMM
      return 0 if lla64_low_ones_width(keep.v1) <= 0 || (product.v1 & keep.v1) != keep.v1
    if mul.ty == LLTY_I64 && !masked && (lla64_shifted_mul?(mul.k0, mul.v0) || lla64_shifted_mul?(mul.k1, mul.v1))
      return 0
    k = left ? add.k1 : add.k0
    v = left ? add.v1 : add.v0
    return 0 if mul.k0 == LLOP_SYM || mul.k1 == LLOP_SYM || k == LLOP_SYM
    x = reg_op64(R_X9, mul.k0, mul.v0)
    y = reg_op64(R_X10, mul.k1, mul.v1)
    z = reg_op64(R_X11, k, v)
    rd = dst_reg64(add.dst)
    if mul.ty == LLTY_I32
      add.op == :add ? @a.madd_w(rd, x, y, z) : @a.msub_w(rd, x, y, z)
    elsif add.op == :add
      @a.madd_x(rd, x, y, z)
    else
      @a.msub_x(rd, x, y, z)
    commit_dst64(add.dst, rd)
    masked ? 2 : 1

  # Fold a single-use shift into the second CMP operand. Equality
  # allows swapping sides. Keep small constants in immediate compares.
  -> try_shift_compare?(bid, ins, insts, ii)
    return false if ii + 2 != insts.size() || ins.k0 != LLOP_VAL || ins.k1 != LLOP_IMM || ins.v1 < 1 || ins.v1 > 63
    cmp = insts[ii]
    return false if cmp.op != :icmp || cmp.ty != LLTY_I64 || (cmp.pred != :eq && cmp.pred != :ne)
    if cmp.k0 == LLOP_VAL && cmp.v0 == ins.dst
      k = cmp.k1
      v = cmp.v1
    elsif cmp.k1 == LLOP_VAL && cmp.v1 == ins.dst
      k = cmp.k0
      v = cmp.v0
    else
      return false
    return false if k != LLOP_VAL && (k != LLOP_IMM || v < 4096)
    br = insts[ii + 1]
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst
    uses = @fn_ir.val_uses
    return false if uses == nil || uses[ins.dst] != 1 || uses[cmp.dst] != 1
    src = reg_op64(R_X9, ins.k0, ins.v0)
    lhs = reg_op64(R_X10, k, v)
    kind = ins.op == :shl ? 0 : (ins.op == :lshr ? 1 : 2)
    @a.cmp_r(lhs, src, ins.v1, kind)
    emit_conditional_edge(bid, br, lla64_icmp_cc(cmp.pred))
    true

  # A high-field equality against a small negative signed value needs
  # only ASR and CMN. Compare the full field and keep the original edges.
  -> try_high_mask_branch?(bid, ins, insts, ii)
    return false if ii + 2 != insts.size() || ins.k0 != LLOP_VAL || ins.k1 != LLOP_IMM || ins.v1 >= 0
    cmp = insts[ii]
    return false if cmp.op != :icmp || cmp.ty != LLTY_I64 || (cmp.pred != :eq && cmp.pred != :ne)
    return false if cmp.k0 != LLOP_VAL || cmp.v0 != ins.dst || cmp.k1 != LLOP_IMM || cmp.v1 >= 0
    br = insts[ii + 1]
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst
    uses = @fn_ir.val_uses
    return false if uses == nil || uses[ins.dst] != 1 || uses[cmp.dst] != 1
    shift = lla64_low_ones_width(ins.v1 ^ -1)
    return false if shift < 1 || shift > 63 || (cmp.v1 & ins.v1) != cmp.v1
    imm = 0 - (cmp.v1 >> shift)
    return false if imm < 1 || imm > 4095
    src = reg_op64(R_X9, ins.k0, ins.v0)
    @a.asr_xi(R_X9, src, shift)
    @a.cmn_i(R_X9, imm)
    emit_conditional_edge(bid, br, lla64_icmp_cc(cmp.pred))
    true

  # Match two high-field tests feeding one branch, common in tagged value
  # checks. CMP can shift its second operand. CCMP combines the second
  # comparison with the first without materializing either Boolean.
  -> try_field_branch?(bid, first, insts, ii)
    uses = @fn_ir.val_uses
    return false if uses == nil || ii + 5 > insts.size()
    c1 = insts[ii]
    return false if c1.op != :icmp || c1.ty != LLTY_I64 || (c1.pred != :eq && c1.pred != :ne)
    second = insts[ii + 1]
    c2 = insts[ii + 2]
    both = insts[ii + 3]
    br = insts[ii + 4]
    return false if second.op != first.op || second.ty != LLTY_I64 || c2.op != :icmp || c2.ty != LLTY_I64 || c2.pred != c1.pred
    return false if first.k0 != LLOP_VAL || first.k1 != LLOP_IMM || second.k0 != LLOP_VAL || second.k1 != LLOP_IMM
    return false if c1.k0 != LLOP_VAL || c1.v0 != first.dst || c1.k1 != LLOP_IMM
    return false if c2.k0 != LLOP_VAL || c2.v0 != second.dst || c2.k1 != LLOP_IMM || c2.v1 != c1.v1
    return false if both.ty != LLTY_I1 || (both.op != :and && both.op != :or) || both.k0 != LLOP_VAL || both.k1 != LLOP_VAL
    return false if !((both.v0 == c1.dst && both.v1 == c2.dst) || (both.v0 == c2.dst && both.v1 == c1.dst))
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != both.dst
    return false if uses[first.dst] != 1 || uses[second.dst] != 1 || uses[c1.dst] != 1 || uses[c2.dst] != 1 || uses[both.dst] != 1

    shift0 = first.v1
    shift1 = second.v1
    field = c1.v1
    if first.op == :and
      # (x & mask) == tag is equivalent to comparing the shifted
      # high field only when no bits of the tag are discarded.
      return false if first.v1 != second.v1 || (field & first.v1) != field
      shift0 = lla64_low_ones_width(first.v1 ^ -1)
      return false if shift0 == 0
      shift1 = shift0
      field = (field & 0xFFFFFFFFFFFFFFFF) >> shift0
    elsif shift0 < 1 || shift0 > 63 || shift1 < 1 || shift1 > 63
      return false
    r0 = reg_op64(R_X9, first.k0, first.v0)
    r1 = reg_op64(R_X10, second.k0, second.v0)
    @a.mov_imm64(R_X11, field)
    @a.lsr_xi(R_X10, r1, shift1)
    @a.cmp_r(R_X11, r0, shift0, 1)
    cc = lla64_icmp_cc(c1.pred)
    # Evaluate the RHS when AND's first test succeeds or OR's fails.
    # Otherwise choose Z so the first result is preserved.
    when_rhs = both.op == :and ? cc : (cc ^ 1)
    @a.ccmp_xr(R_X10, R_X11, when_rhs == CC_NE ? 4 : 0, when_rhs)
    emit_conditional_edge(bid, br, cc)
    true

  # Fold a single-use addition on either side of a conditional
  # selection. The comparison and both inputs must still be available
  # before writing either skipped instruction's result.
  -> try_inc_select?(inc, insts, ii, flags)
    return false if inc.k0 != LLOP_VAL || ii + 1 >= insts.size() || @fn_ir.val_uses == nil
    cmp = insts[ii]; sel = insts[ii + 1]
    return false if cmp.op != :icmp || cmp.ty != LLTY_I64 || cmp.k0 != LLOP_VAL || cmp.k1 != LLOP_IMM || cmp.v1 < 0 || cmp.v1 > 4095
    return false if sel.op != :select || sel.ty != LLTY_I64 || sel.k0 != LLOP_VAL || sel.v0 != cmp.dst
    return false if sel.k1 != LLOP_VAL || sel.k2 != LLOP_VAL || (sel.v1 != inc.dst && sel.v2 != inc.dst)
    return false if @fn_ir.val_uses[inc.dst] != 1 || @fn_ir.val_uses[cmp.dst] != 1
    first = sel.v1 == inc.dst
    if !flags
      test = reg_op64(R_X9, cmp.k0, cmp.v0)
      @a.cmp_i(test, cmp.v1)
    base = reg_op64(R_X9, LLOP_VAL, first ? sel.v2 : sel.v1)
    alt = reg_op64(R_X10, inc.k0, inc.v0)
    rd = dst_reg64(sel.dst)
    cc = lla64_icmp_cc(cmp.pred)
    @a.csinc_x(rd, base, alt, first ? (cc ^ 1) : cc)
    commit_dst64(sel.dst, rd)
    true

  # A zero test needs the flags of AND, including for high tag bits
  # and variable masks. A non-encodable constant takes a register.
  -> emit_mask_test(ins)
    if ins.k1 == LLOP_IMM || ins.k0 == LLOP_IMM
      right = ins.k1 == LLOP_IMM
      enc = a64_encode_bitmask_imm(right ? ins.v1 : ins.v0, 64)
      if enc >= 0
        rn = right ? reg_op64(R_X9, ins.k0, ins.v0) : reg_op64(R_X9, ins.k1, ins.v1)
        @a.tst_imm_x(rn, enc)
        return nil
    rn = reg_op64(R_X9, ins.k0, ins.v0)
    rm = reg_op64(R_X10, ins.k1, ins.v1)
    @a.tst_r(rn, rm)
    nil

  # A single-use mask followed by a zero test needs only TST.
  # Look across at most three flag-preserving integer operations
  # moved here by if-conversion. A symbol operand could call TLS.
  -> mask_flag_target(insts, ii, mask)
    return -1 if @fn_ir.val_uses == nil || @fn_ir.val_uses[mask.dst] != 1
    i = ii
    while i < insts.size() && i <= ii + 3
      ins = insts[i]
      return -1 if ins.ty != LLTY_I64 || ins.k0 == LLOP_SYM || ins.k1 == LLOP_SYM
      if ins.op == :icmp
        return -1 if ins.pred != :eq && ins.pred != :ne
        return i if ins.k0 == LLOP_VAL && ins.v0 == mask.dst && ins.k1 == LLOP_IMM && ins.v1 == 0
        return -1
      neg = ins.op == :sub && ins.k0 == LLOP_IMM && ins.v0 == 0 && ins.k1 == LLOP_VAL
      return -1 if !neg && ins.op != :add && ins.op != :mul && ins.op != :ashr && ins.op != :lshr
      i += 1
    -1

  # (lo = x + y, lo < x) and (lo = x - y, x < y) expose the
  # carry and borrow in NZCV. Fold a following high-word adjustment
  # only when the comparison and its extension have no other users.
  -> limb_flags(ins, insts, ii)
    return 0 if ii >= insts.size() || @fn_ir.val_uses == nil
    cmp = insts[ii]
    return 0 if cmp.op != :icmp || cmp.ty != LLTY_I64 || cmp.pred != :ult
    return 0 if ins.k0 != LLOP_VAL || ins.k1 != LLOP_VAL || cmp.k0 != LLOP_VAL || cmp.k1 != LLOP_VAL
    plus = ins.op == :add
    if plus
      return 0 if cmp.v0 != ins.dst || (cmp.v1 != ins.v0 && cmp.v1 != ins.v1)
    else
      return 0 if cmp.v0 != ins.v0 || cmp.v1 != ins.v1
    x = reg_op64(R_X9, ins.k0, ins.v0)
    y = reg_op64(R_X10, ins.k1, ins.v1)
    rd = dst_reg64(ins.dst)
    if plus
      @a.adds_r(rd, x, y)
    else
      @a.subs_r(rd, x, y)
    commit_dst64(ins.dst, rd)
    cc = plus ? CC_HS : CC_LO
    if @fn_ir.val_uses[cmp.dst] == 1 && ii + 2 < insts.size()
      adj = insts[ii + 1]
      sel = insts[ii + 2]
      if adj.k1 == LLOP_IMM && correction?(cmp, adj, sel, ins.dst)
        emit_correction(adj, sel, cc)
        return 3
    if @fn_ir.val_uses[cmp.dst] == 1 && ii + 1 < insts.size()
      ext = insts[ii + 1]
      if ext.op == :zext && ext.ty == LLTY_I64 && ext.ty2 == LLTY_I1 && ext.k0 == LLOP_VAL && ext.v0 == cmp.dst
        if ii + 2 < insts.size() && @fn_ir.val_uses[ext.dst] == 1
          top = insts[ii + 2]
          if top.op == ins.op && top.ty == LLTY_I64 && top.k0 == LLOP_VAL && top.k1 == LLOP_VAL && ii + 3 < insts.size()
            last = insts[ii + 3]
            if last.op == ins.op && last.ty == LLTY_I64 && last.k0 == LLOP_VAL && last.v0 == top.dst && last.k1 == LLOP_VAL && last.v1 == ext.dst && @fn_ir.val_uses[top.dst] == 1
              left = reg_op64(R_X9, top.k0, top.v0)
              right = reg_op64(R_X10, top.k1, top.v1)
              dest = dst_reg64(last.dst)
              if plus
                @a.adc_x(dest, left, right)
              else
                @a.sbc_x(dest, left, right)
              commit_dst64(last.dst, dest)
              return 4
          if top.op == ins.op && top.ty == LLTY_I64 && top.k1 == LLOP_VAL && top.v1 == ext.dst && (top.k0 == LLOP_VAL || top.k0 == LLOP_IMM)
            upper = reg_op64(R_X9, top.k0, top.v0)
            dest = dst_reg64(top.dst)
            if plus
              @a.adc_x(dest, upper, R_XZR)
            else
              @a.sbc_x(dest, upper, R_XZR)
            commit_dst64(top.dst, dest)
            return 3
        if plus && ii + 4 < insts.size() && @fn_ir.val_uses[ext.dst] == 1 && carry_sum?(ext.dst, insts[ii + 2], insts[ii + 3], insts[ii + 4])
          return 5
        dst = dst_reg64(ext.dst)
        @a.cset(dst, cc)
        commit_dst64(ext.dst, dst)
        return 2
    dst = dst_reg64(cmp.dst)
    @a.cset(dst, cc)
    commit_dst64(cmp.dst, dst)
    1

  # Preinverse division adds the carry after computing (hi + n) + 1.
  # Form n + 1 on an independent path and keep NZCV until the ADC.
  -> carry_sum?(carry, sum, inc, top)
    return false if sum.op != :add || inc.op != :add || top.op != :add
    return false if sum.ty != LLTY_I64 || inc.ty != LLTY_I64 || top.ty != LLTY_I64
    return false if sum.k0 != LLOP_VAL || sum.k1 != LLOP_VAL || sum.v0 == carry || sum.v1 == carry
    return false if @fn_ir.val_uses[sum.dst] != 1 || @fn_ir.val_uses[inc.dst] != 1
    return false if inc.k0 != LLOP_VAL || inc.v0 != sum.dst || inc.k1 != LLOP_IMM || inc.v1 != 1
    return false if top.k0 != LLOP_VAL || top.v0 != inc.dst || top.k1 != LLOP_VAL || top.v1 != carry
    x = reg_op64(R_X9, sum.k0, sum.v0)
    y = reg_op64(R_X10, sum.k1, sum.v1)
    @a.add_i(R_X10, y, 1)
    rd = dst_reg64(top.dst)
    @a.adc_x(rd, x, R_X10)
    commit_dst64(top.dst, rd)
    true

  # A one-word conditional correction following a carry, a borrow,
  # or an unsigned threshold test. No flag-setting instructions may
  # intervene between the producer and CSEL.
  -> correction?(cmp, adj, sel, base)
    return false if (adj.op != :add && adj.op != :sub) || adj.ty != LLTY_I64 || adj.k0 != LLOP_VAL || adj.v0 != base
    return false if @fn_ir.val_uses[adj.dst] != 1
    return false if sel.op != :select || sel.ty != LLTY_I64 || sel.k0 != LLOP_VAL || sel.v0 != cmp.dst
    sel.k1 == LLOP_VAL && sel.v1 == adj.dst && sel.k2 == LLOP_VAL && sel.v2 == base

  -> emit_correction(adj, sel, cc)
    x = reg_op64(R_X9, adj.k0, adj.v0)
    @a.mov_imm64(R_X10, adj.v1)
    if adj.op == :add
      @a.add_r(R_X10, x, R_X10)
    else
      @a.sub_r(R_X10, x, R_X10)
    rd = dst_reg64(sel.dst)
    @a.csel_x(rd, R_X10, x, cc)
    commit_dst64(sel.dst, rd)

  # A quotient decrement and remainder select can share one unsigned
  # comparison. SBC (without S) preserves the borrow for CSEL.
  -> borrow_select?(cmp, ext, sub, sel)
    return false if cmp.pred != :ugt && cmp.pred != :ult
    return false if cmp.k0 != LLOP_VAL || cmp.k1 != LLOP_VAL || @fn_ir.val_uses[cmp.dst] != 2
    return false if ext.op != :zext || ext.ty2 != LLTY_I1 || ext.ty != LLTY_I64 || ext.k0 != LLOP_VAL || ext.v0 != cmp.dst
    return false if sub.op != :sub || sub.ty != LLTY_I64 || sub.k0 != LLOP_VAL || sub.k1 != LLOP_VAL
    return false if sub.v1 != ext.dst || @fn_ir.val_uses[ext.dst] != 1
    return false if sel.op != :select || sel.ty != LLTY_I64 || sel.k0 != LLOP_VAL || sel.v0 != cmp.dst
    return false if sel.k1 != LLOP_VAL || sel.k2 != LLOP_VAL
    x = reg_op64(R_X9, cmp.k0, cmp.v0)
    y = reg_op64(R_X10, cmp.k1, cmp.v1)
    cmp.pred == :ugt ? @a.cmp_r(y, x) : @a.cmp_r(x, y)
    q = reg_op64(R_X9, sub.k0, sub.v0)
    rd = dst_reg64(sub.dst)
    @a.sbc_x(rd, q, R_XZR)
    commit_dst64(sub.dst, rd)
    t = reg_op64(R_X9, sel.k1, sel.v1)
    f = reg_op64(R_X10, sel.k2, sel.v2)
    rd = dst_reg64(sel.dst)
    @a.csel_x(rd, t, f, CC_LO)
    commit_dst64(sel.dst, rd)
    true

  -> reduce_modulus?(cmp, adj, sel)
    return false if cmp.pred != :uge || cmp.k0 != LLOP_VAL || (cmp.k1 != LLOP_IMM && cmp.k1 != LLOP_VAL) || @fn_ir.val_uses[cmp.dst] != 1
    return false if adj.op != :sub || adj.k1 != cmp.k1 || adj.v1 != cmp.v1 || !correction?(cmp, adj, sel, cmp.v0)
    x = reg_op64(R_X9, cmp.k0, cmp.v0)
    y = reg_op64(R_X10, cmp.k1, cmp.v1)
    @a.subs_r(R_X10, x, y)
    rd = dst_reg64(sel.dst)
    @a.csel_x(rd, R_X10, x, CC_HS)
    commit_dst64(sel.dst, rd)
    true

  # Compare the low words first, then consume their borrow when
  # comparing the high words. The final C flag compares all 128 bits.
  # With a zero-extended bound, the high comparison folds to a
  # constant. The same borrow chain still works with XZR as its RHS.
  -> pair_compare(bid, eq, insts, ii)
    low = insts[ii]
    high = insts[ii + 1]
    return 0 if low.ty != LLTY_I64 || (low.pred != :ult && low.pred != :uge)
    return 0 if eq.k0 != LLOP_VAL || low.k0 != LLOP_VAL || (low.k1 != LLOP_VAL && low.k1 != LLOP_IMM)
    uses = @fn_ir.val_uses
    return 0 if uses[eq.dst] != 1 || uses[low.dst] != 1
    n = 2
    if eq.k1 == LLOP_IMM && eq.v1 == 0
      sel = high
      return 0 if sel.k2 != LLOP_IMM || sel.v2 != (low.pred == :uge ? 1 : 0)
    else
      return 0 if ii + 2 >= insts.size() || high.op != :icmp || high.ty != LLTY_I64 || low.pred != high.pred
      return 0 if high.k0 != LLOP_VAL || high.k1 != LLOP_VAL || eq.k1 != LLOP_VAL || high.v0 != eq.v0 || high.v1 != eq.v1
      sel = insts[ii + 2]
      return 0 if sel.k2 != LLOP_VAL || sel.v2 != high.dst || uses[high.dst] != 1
      n = 3
    return 0 if sel.op != :select || sel.ty != LLTY_I1 || sel.k0 != LLOP_VAL || sel.k1 != LLOP_VAL
    return 0 if sel.v0 != eq.dst || sel.v1 != low.dst
    x = reg_op64(R_X9, low.k0, low.v0)
    y = reg_op64(R_X10, low.k1, low.v1)
    @a.cmp_r(x, y)
    u = reg_op64(R_X9, eq.k0, eq.v0)
    v = n == 2 ? R_XZR : reg_op64(R_X10, eq.k1, eq.v1)
    @a.sbcs_x(R_XZR, u, v)
    cc = lla64_icmp_cc(low.pred)
    used = emit_flag_users(bid, sel.dst, insts, ii + n, cc)
    if used == 0
      rd = dst_reg64(sel.dst)
      @a.cset(rd, cc)
      commit_dst64(sel.dst, rd)
    n + used

  # An unsigned range test on x + 2^(w-1) checks whether x fits in
  # w signed bits. Compare it to its sign extension without either
  # large literal. Only the branch may observe the flags.
  -> try_signed_fit?(bid, sub, insts, ii)
    return false if ii + 1 >= insts.size() || sub.k0 != LLOP_VAL || sub.v1 >= 0
    cmp = insts[ii]
    return false if cmp.op != :icmp || cmp.ty != LLTY_I64 || (cmp.pred != :ule && cmp.pred != :ugt)
    return false if cmp.k0 != LLOP_VAL || cmp.v0 != sub.dst || cmp.k1 != LLOP_IMM
    br = insts[ii + 1]
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst
    return false if @fn_ir.val_uses == nil || @fn_ir.val_uses[sub.dst] != 1 || @fn_ir.val_uses[cmp.dst] != 1
    width = lla64_low_ones_width(cmp.v1)
    return false if width == 0 || sub.v1 != -(1 << (width - 1))
    src = reg_op64(R_X9, sub.k0, sub.v0)
    @a.sbfx_x(R_X10, src, 0, width)
    @a.cmp_r(src, R_X10)
    emit_conditional_edge(bid, br, cmp.pred == :ule ? CC_EQ : CC_NE)
    true

  # A SUBS can also supply a later CMP of the same operands. Only cross
  # instructions known to preserve NZCV, including their operand loads.
  -> sub_flag_target(insts, ii, sub)
    return -1 if sub.k0 != LLOP_VAL || sub.k1 != LLOP_VAL
    i = ii
    while i < insts.size() && i <= ii + 2
      other = insts[i]
      if other.op == :icmp && other.ty == LLTY_I64
        return i if other.k0 == LLOP_VAL && other.v0 == sub.v0 && other.k1 == LLOP_VAL && other.v1 == sub.v1
        return -1
      if other.op == :intrinsic && (other.pred == "cttz.i64" || other.pred == "ctlz.i64")
        return -1 if other.extra[0][1] != LLOP_VAL
      elsif other.op != :sub || other.ty != LLTY_I64 || other.k0 != LLOP_IMM || other.v0 != 0 || other.k1 != LLOP_VAL
        return -1
      i += 1
    -1

  # A late if-conversion can produce a constant select followed by
  # a test of the selected value. If only the branch observes the
  # result, the original flags already determine the outgoing edge.
  -> try_select_branch?(bid, sel, insts, i, cc)
    return false if sel.k1 != LLOP_IMM || sel.k2 != LLOP_IMM || i + 2 >= insts.size()
    test = insts[i + 1]
    return false if test.op != :icmp || test.ty != LLTY_I64 || (test.pred != :eq && test.pred != :ne)
    return false if test.k0 != LLOP_VAL || test.v0 != sel.dst || test.k1 != LLOP_IMM
    br = insts[i + 2]
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != test.dst
    return false if @fn_ir.val_uses[sel.dst] != 1 || @fn_ir.val_uses[test.dst] != 1
    match_true = sel.v1 == test.v1
    return false if match_true == (sel.v2 == test.v1)
    emit_conditional_edge(bid, br, match_true == (test.pred == :eq) ? cc : (cc ^ 1))
    true

  # Consume the comparison flags directly when every use is a branch or
  # adjacent scalar selects. A symbol load can call a TLS resolver and lose NZCV.
  -> emit_flag_users(bid, dst, insts, ii, cc, neg = nil)
    return 0 if !@do_peephole || @fn_ir.val_uses == nil
    count = @fn_ir.val_uses[dst]
    return 0 if count < 1 || ii + count > insts.size()
    # A select can compute -x immediately after the comparison. Skip
    # that instruction only if the select below can consume it as CNEG.
    first = ii
    if neg == nil && count == 1 && ii + 1 < insts.size()
      candidate = insts[ii]
      if candidate.op == :sub && candidate.ty == LLTY_I64 && candidate.k0 == LLOP_IMM && candidate.v0 == 0 && candidate.k1 == LLOP_VAL && @fn_ir.val_uses[candidate.dst] == 1
        neg = candidate
        ii += 1
    # A pending negation can be folded only if a select reads both x and
    # -x. The use of x keeps its original register live up to the select.
    negate_at = -1
    i = ii
    while i < ii + count
      user = insts[i]
      return 0 if user.k0 != LLOP_VAL || user.v0 != dst
      if neg == nil && count == 1 && user.op == :zext && user.ty2 == LLTY_I1 && user.ty == LLTY_I64
        rd = dst_reg64(user.dst)
        @a.cset(rd, cc)
        commit_dst64(user.dst, rd)
        return 1
      if neg == nil && count == 1 && user.op == :cond_br
        emit_conditional_edge(bid, user, cc)
        return 1
      return 0 if user.op != :select || user.ty != LLTY_I64 || user.k1 == LLOP_SYM || user.k2 == LLOP_SYM
      if neg == nil && count == 1 && user.k1 == LLOP_IMM && try_select_branch?(bid, user, insts, i, cc)
        return 3
      if neg != nil && user.k1 == LLOP_VAL && user.k2 == LLOP_VAL
        negate_at = i if (user.v1 == neg.dst && user.v2 == neg.v1) || (user.v2 == neg.dst && user.v1 == neg.v1)
      i += 1
    return 0 if neg != nil && negate_at < 0
    i = ii
    while i < ii + count
      user = insts[i]
      rd = dst_reg64(user.dst)
      if i == negate_at
        rn = reg_op64(R_X9, neg.k1, neg.v1)
        @a.cneg_x(rd, rn, user.v1 == neg.dst ? cc : (cc ^ 1))
      elsif user.k1 == LLOP_IMM && user.k2 == LLOP_IMM && user.v1 == 1 && user.v2 == 0
        @a.cset(rd, cc)
      elsif user.k1 == LLOP_IMM && user.k2 == LLOP_IMM && user.v1 == 0 && user.v2 == 1
        @a.cset(rd, cc ^ 1)
      elsif user.k1 == LLOP_IMM && user.k2 == LLOP_IMM && user.v1 == -1 && user.v2 == 0
        @a.cinv_x(rd, R_XZR, cc)
      elsif user.k1 == LLOP_IMM && user.k2 == LLOP_IMM && user.v1 == 0 && user.v2 == -1
        @a.cinv_x(rd, R_XZR, cc ^ 1)
      elsif user.k1 == LLOP_IMM && user.k2 == LLOP_IMM && (user.v1 == user.v2 + 1 || user.v2 == user.v1 + 1)
        # One constant and a conditional increment. The destination
        # can be a loop constant's user, so never overwrite its source.
        inc_on_true = user.v1 == user.v2 + 1
        base = select_operand(R_X9, LLOP_IMM, inc_on_true ? user.v2 : user.v1)
        @a.csinc_x(rd, base, base, inc_on_true ? (cc ^ 1) : cc)
      else
        r1 = select_operand(R_X9, user.k1, user.v1)
        r2 = select_operand(R_X10, user.k2, user.v2)
        @a.csel_x(rd, r1, r2, cc)
      commit_dst64(user.dst, rd)
      i += 1
    count + (ii - first)

  # Branch on two comparisons without saving Boolean temporaries.
  # CCMP conditionally performs the second compare. If it is skipped,
  # supply flags that make the final condition false for AND, true for OR.
  -> try_compare_pair?(bid, insts)
    n = insts.size()
    first = insts[0]; second = insts[n - 3]; both = insts[n - 2]; br = insts[n - 1]
    return false if first.op != :icmp || second.op != :icmp || first.ty != LLTY_I64 || second.ty != LLTY_I64
    return false if first.k0 != LLOP_VAL || second.k0 != LLOP_VAL
    return false if first.k1 != LLOP_VAL && first.k1 != LLOP_IMM
    return false if second.k1 != LLOP_VAL && second.k1 != LLOP_IMM
    return false if (both.op != :and && both.op != :or) || both.ty != LLTY_I1 || both.k0 != LLOP_VAL || both.k1 != LLOP_VAL
    return false if !((both.v0 == first.dst && both.v1 == second.dst) || (both.v0 == second.dst && both.v1 == first.dst))
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != both.dst
    uses = @fn_ir.val_uses
    return false if uses == nil || uses[first.dst] != 1 || uses[second.dst] != 1 || uses[both.dst] != 1
    # A tag test often precedes a masked-pointer null test. AND (unlike
    # ANDS) preserves the first compare's flags. Keep the masked value
    # in its assigned home since it can also feed the taken branch.
    if n == 5
      mask = insts[1]
      return false if mask.op != :and || mask.ty != LLTY_I64 || mask.k0 != LLOP_VAL || mask.k1 != LLOP_IMM || mask.dst != second.v0
      enc = a64_encode_bitmask_imm(mask.v1, 64)
      return false if enc < 0
    cc = lla64_icmp_cc(second.pred)
    invert = both.op == :or ? 1 : 0
    test = lla64_icmp_cc(first.pred) ^ invert
    flags = lla64_flags_for(cc ^ (invert ^ 1))
    a = reg_op64(R_X9, first.k0, first.v0)
    if first.k1 == LLOP_IMM && first.v1 >= 0 && first.v1 <= 4095
      @a.cmp_i(a, first.v1)
    else
      @a.cmp_r(a, reg_op64(R_X10, first.k1, first.v1))
    if n == 5
      src = reg_op64(R_X9, mask.k0, mask.v0)
      dst = dst_reg64(mask.dst)
      @a.logical_imm(:and, 64, dst, src, enc)
      commit_dst64(mask.dst, dst)
    b = reg_op64(R_X9, second.k0, second.v0)
    if second.k1 == LLOP_IMM && second.v1 >= 0 && second.v1 <= 31
      @a.ccmp_xi(b, second.v1, flags, test)
    else
      @a.ccmp_xr(b, reg_op64(R_X10, second.k1, second.v1), flags, test)
    emit_conditional_edge(bid, br, cc)
    true

  # After the latch's PHI copies we have exactly the header's input state.
  # Repeat a side-effect-free, single-use test here to avoid an unconditional
  # branch per trip. Edges still belong to the header for successor PHIs.
  -> try_rotate_latch?(tail, hdr)
    # A late preheader can have a higher ID than the loop. Once a
    # kernel owns its header, branching to the old body would skip it.
    return false if @lowered != nil && @lowered[hdr]
    insts = @fn_ir.blocks[hdr].insts
    if insts.size() == 4 && insts[3].op == :cond_br
      end_br = insts[3]
      return false if !(end_br.v1 > hdr && end_br.v1 <= tail) && !(end_br.v2 > hdr && end_br.v2 <= tail)
      return try_compare_pair?(hdr, insts)
    n = insts.size()
    return false if (n != 2 && n != 3) || @fn_ir.val_uses == nil
    cmp = insts[n - 2]
    br = insts[n - 1]
    return false if cmp.op != :icmp || cmp.ty != LLTY_I64 || br.op != :cond_br
    return false if br.k0 != LLOP_VAL || br.v0 != cmp.dst || @fn_ir.val_uses[cmp.dst] != 1
    return false if cmp.k0 != LLOP_VAL || (cmp.k1 != LLOP_VAL && cmp.k1 != LLOP_IMM)
    # When loop_layout moved a PHI's early-numbered latch after the
    # body, both successors have higher IDs. The exit now falls through.
    in_true = br.v1 > hdr && br.v1 <= tail
    in_false = br.v2 > hdr && br.v2 <= tail
    reordered = tail == hdr + 1 && br.v1 > tail && br.v2 > tail && (br.v1 == @fallthrough_bid || br.v2 == @fallthrough_bid)
    return false if !in_true && !in_false && !reordered
    if n == 3
      # Repeat a remaining-length test after advancing the cursor.
      # Keep the exact comparison on the wrapped difference. Moving
      # the threshold to the end pointer could overflow.
      delta = insts[0]
      return false if delta.op != :sub || delta.ty != LLTY_I64 || delta.k0 != LLOP_VAL || delta.k1 != LLOP_VAL
      return false if delta.dst != cmp.v0 || @fn_ir.val_uses[delta.dst] != 1 || cmp.k1 != LLOP_IMM
      return false if br.v1 != @fallthrough_bid && br.v2 != @fallthrough_bid
      lhs = reg_op64(R_X9, delta.k0, delta.v0)
      rhs = reg_op64(R_X10, delta.k1, delta.v1)
      @a.sub_r(R_X9, lhs, rhs)
      r0 = R_X9
    else
      r0 = reg_op64(R_X9, cmp.k0, cmp.v0)
    if cmp.k1 == LLOP_IMM && cmp.v1 >= 0 && cmp.v1 <= 4095
      @a.cmp_i(r0, cmp.v1)
    else
      @a.cmp_r(r0, reg_op64(R_X10, cmp.k1, cmp.v1))
    emit_conditional_edge(hdr, br, lla64_icmp_cc(cmp.pred))
    true

  # A single-use comparison against zero can branch directly on its
  # input register, including X0 immediately after a scalar call.
  -> zero_branch?(cmp, br)
    return false if cmp.op != :icmp || (cmp.ty != LLTY_I64 && cmp.ty != LLTY_PTR)
    return false if cmp.k1 != LLOP_IMM || cmp.v1 != 0 || (cmp.pred != :eq && cmp.pred != :ne)
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst
    @fn_ir.val_uses != nil && @fn_ir.val_uses[cmp.dst] == 1

  # Thread a loop's continue edge through a one-increment latch. The
  # latch PHI may use a different register from the header PHI, even
  # when the value is unchanged on this path. Require the composed
  # copies to be identities and leave the other path's moves intact.
  -> try_continue_edge?(bid, taken, other, cond, test_reg)
    blocks = @fn_ir.blocks
    tail = blocks[taken]
    return false if tail.phis.empty?() || tail.insts.size() != 2 || tail.insts[1].op != :br
    hdr = blocks[tail.insts[1].v0]
    return false if hdr.id >= bid || hdr.insts.size() != 2 || hdr.phis.size() != tail.phis.size() + 1
    return false if @lowered != nil && (@lowered[hdr.id] || @lowered[taken])
    inc = tail.insts[0]
    return false if inc.op != :add || inc.ty != LLTY_I64 || inc.k0 != LLOP_VAL || inc.k1 != LLOP_IMM
    return false if inc.v1 <= 0 || inc.v1 > 4095 || @fn_ir.val_uses[inc.dst] != 1
    cmp = hdr.insts[0]
    br = hdr.insts[1]
    return false if cmp.op != :icmp || cmp.ty != LLTY_I64 || cmp.k0 != LLOP_VAL || cmp.v0 != inc.v0
    return false if cmp.k1 != LLOP_VAL || br.op != :cond_br || br.v1 != bid || br.v2 == bid
    return false if br.k0 != LLOP_VAL || br.v0 != cmp.dst || @fn_ir.val_uses[cmp.dst] != 1
    slots = @fn_ir.val_slot
    idx = @slot_reg_g[slots[inc.v0]]
    return false if idx == nil || slots[inc.dst] != slots[inc.v0] || !blocks[bid].phis.empty?()
    inputs = {}
    tail.phis.each ->(ph)
      return false if ph.ty != LLTY_I64 || @fn_ir.val_uses[ph.dst] != 1
      arg = phi_arg(ph, bid)
      return false if arg == nil || arg[1] != LLOP_VAL
      inputs[ph.dst] = arg[2]
    hdr.phis.each ->(ph)
      arg = phi_arg(ph, tail.id)
      return false if ph.ty != LLTY_I64 || arg == nil || arg[1] != LLOP_VAL
      if ph.dst == inc.v0
        return false if arg[2] != inc.dst
      elsif inputs[arg[2]] != ph.dst
        return false
    target = branch_target_label(bid, other)
    cond == CC_EQ ? @a.cbnz_x(test_reg, target) : @a.cbz_x(test_reg, target)
    @a.add_i(idx, idx, inc.v1)
    @a.cmp_r(idx, reg_op64(R_X10, cmp.k1, cmp.v1))
    @a.b_cond(lla64_icmp_cc(cmp.pred), @blk_labels[bid])
    @a.b(branch_target_label(hdr.id, br.v2))
    true

  # A chain of guards can send the same values back to a loop header
  # from many blocks. Put one copy sequence beside the first guard.
  # Include the destination, operand kinds and values in PHI order.
  -> latch_copy_key(pred, dest)
    # Local copies trade a fallthrough for a shorter branch. Keep the
    # old layout for small functions. Use the same 32 bytes per block
    # estimate as the assembler buffer until we know the actual size.
    return nil if @fn_ir.blocks.size() < 256 && @a.buf.len < 8192
    return nil if dest >= pred || @a.labels[@blk_labels[dest]] < 0
    phis = @fn_ir.blocks[dest].phis
    return nil if phis.empty?() || phis.size() > 2 || phis[0].extra.size() < 3
    return nil if identity_edge?(pred, @fn_ir.blocks[dest])
    key = "latch:" + dest.to_s()
    i = 0
    while i < phis.size()
      ph = phis[i]
      return nil if ph.ty != LLTY_I64 && ph.ty != LLTY_PTR
      arg = phi_arg(ph, pred)
      return nil if arg == nil || (arg[1] != LLOP_VAL && arg[1] != LLOP_IMM)
      key = key + ":" + arg[1].to_s() + "/" + arg[2].to_s()
      i += 1
    key

  # Combine a conditional backedge and a high-tag test that returns
  # to the same PHIs. The tag can only be tested when the first check
  # misses. ASR leaves NZCV alone and CCMN can encode a small negative
  # tag without materializing the mask or the comparison constant.
  -> tagged_latch(bid, taken, other, cond, latch)
    blocks = @fn_ir.blocks
    guard = blocks[other]
    ops = guard.insts
    return nil if other <= bid || !guard.phis.empty?() || ops.size() != 3 || @fn_ir.val_uses == nil
    mask = ops[0]
    test = ops[1]
    br = ops[2]
    return nil if mask.op != :and || mask.ty != LLTY_I64 || mask.k0 != LLOP_VAL || mask.k1 != LLOP_IMM || mask.v1 != -281474976710656
    return nil if test.op != :icmp || test.pred != :eq || test.ty != LLTY_I64 || test.k0 != LLOP_VAL || test.v0 != mask.dst || test.k1 != LLOP_IMM
    tag = 0 - (test.v1 >> 48)
    return nil if tag < 1 || tag > 31 || (test.v1 & 0xFFFF_FFFF_FFFF) != 0
    return nil if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != test.dst || br.v2 != taken || @fn_ir.val_uses[mask.dst] != 1
    @switch_preds = ll_incoming_counts(blocks) if @switch_preds == nil
    return nil if @switch_preds[other] != 1 || @a.labels[@blk_labels[other]] >= 0 || latch_copy_key(other, taken) != latch
    # An inlined helper may check the same condition again. Bypass
    # it only when its other edge performs the very same copies.
    dest = br.v1
    repeated = @fn_ir.val_uses[test.dst] == 2
    if repeated
      check = blocks[dest]
      return nil if !check.phis.empty?() || check.insts.size() != 1 || @switch_preds[dest] != 1 || @a.labels[@blk_labels[dest]] >= 0
      again = check.insts[0]
      return nil if again.op != :cond_br || again.k0 != LLOP_VAL || again.v0 != test.dst || again.v2 != taken || latch_copy_key(dest, taken) != latch
      dest = again.v1
    elsif @fn_ir.val_uses[test.dst] != 1
      return nil
    return nil if !blocks[dest].phis.empty?() || (@lowered != nil && (@lowered[other] || @lowered[br.v1] || @lowered[dest]))
    src = reg_op64(R_X9, mask.k0, mask.v0)
    @a.asr_xi(R_X9, src, 48)
    @a.ccmn_xi(R_X9, tag, 0, cond ^ 1)
    @lowered = {} if @lowered == nil
    @lowered[other] = true
    @lowered[br.v1] = true if repeated
    dest

  # Keep copies for the fallthrough edge directly after the conditional
  # branch. The branch must skip them, and other predecessors must land
  # after them. A rotated latch still selects PHI inputs from the header.
  -> emit_conditional_edge(bid, cbr, cc, test_reg = -1)
    invert = cbr.v1 == @fallthrough_bid
    taken = invert ? cbr.v2 : cbr.v1
    other = invert ? cbr.v1 : cbr.v2
    cond = invert ? (cc ^ 1) : cc
    near_br = @fn_ir.blocks.size() < 2000
    if near_br && test_reg != -1 && @call_region == nil && other == @fallthrough_bid && @do_peephole && @opt_cfg.opt_level >= 3
      return nil if try_continue_edge?(bid, taken, other, cond, test_reg)
    latch = nil
    if near_br && @call_region == nil && @do_peephole && @opt_cfg.opt_level >= 3
      latch = latch_copy_key(bid, taken)
    target = latch == nil ? branch_target_label(bid, taken) : @edge_labels[latch]
    local_copy = target == nil
    if local_copy
      if test_reg == -1 && other == @fallthrough_bid
        dest = tagged_latch(bid, taken, other, cond, latch)
        if dest != nil
          other = dest
          cond = CC_NE
      target = @a.new_label()
      cond = cond ^ 1
    if test_reg == -1
      near_br ? @a.b_cond(cond, target) : @a.b_cond_far(cond, target)
    elsif cond == CC_EQ
      near_br ? @a.cbz_x(test_reg, target) : @a.cbz_x_far(test_reg, target)
    else
      near_br ? @a.cbnz_x(test_reg, target) : @a.cbnz_x_far(test_reg, target)
    if local_copy
      copy = @a.new_label()
      @edge_labels[latch] = copy
      @a.bind(copy)
      emit_phi_moves_for_edge(bid, taken)
      @a.b(@blk_labels[taken])
      @a.bind(target)
    if other == @fallthrough_bid
      emit_phi_moves_for_edge(bid, other) if @fn_ir.blocks[other].phis.size() > 0
    else
      @a.b(branch_target_label(bid, other))
    nil

  # Each PHI destination has its own pinned slot, whether the allocator
  # promoted it or left it on the stack. Write a slot only when no other
  # copy still needs its old contents. Breaking a cycle consumes one extra
  # scratch register until the remaining chain has drained.
  -> emit_parallel_copies(moves)
    slots = @fn_ir.val_slot
    writes = {}
    reads = {}
    ready = []
    moves.each ->(mv)
      writes[slots[mv[0].dst]] = mv
      if mv[1] == LLOP_VAL
        src = slots[mv[2]]
        reads[src] = reads[src] == nil ? 1 : reads[src] + 1
    moves.each ->(mv)
      ready.push(mv) if reads[slots[mv[0].dst]] == nil

    # No ready copy means the remaining graph consists of disjoint cycles.
    # The cursor advances at most once per copy, even for many swaps.
    cursor = 0
    pending = nil
    left = moves.size()
    while left > 0
      save = ready.size() == 0
      if save
        while writes[slots[moves[cursor][0].dst]] == nil
          cursor += 1
        mv = moves[cursor]
        pending = mv
      else
        mv = ready.pop()
      ph = mv[0]
      dst = slots[ph.dst]
      writes[dst] = nil
      left -= 1
      if @whole_vecs && mv[3]
        emit_vec_phi_copy(ph, mv[1], mv[2], save)
      elsif mv[3]
        rd = save ? R_D1 : dst_reg_fp(ph.dst)
        load_op_fp_any(rd, mv[1], mv[2], ph.ty)
        store_val_f64(ph.dst, rd) if !save
      else
        rd = save ? R_X10 : dst_reg64(ph.dst)
        load_op64(rd, mv[1], mv[2], ph.ty)
        commit_dst64(ph.dst, rd) if !save
      if mv[1] == LLOP_VAL
        src = slots[mv[2]]
        reads[src] -= 1
        if reads[src] == 0
          if writes[src] != nil
            ready.push(writes[src])
          elsif pending != nil && src == slots[pending[0].dst]
            if pending[0].ty == LLTY_V2I64
              vec_commit(pending[0].dst, R_D1)
            elsif pending[3]
              store_val_f64(pending[0].dst, R_D1)
            else
              commit_dst64(pending[0].dst, R_X10)
            pending = nil
    nil

  -> forwards_return?(block, value)
    # Inlining can leave several scalar joins in front of the return.
    # Visit only short chains of unconditional, side-effect-free edges.
    depth = 0
    while block.insts.size() == 1
      term = block.insts[0]
      if term.op == :ret
        return term.k0 == LLOP_VAL && term.v0 == value
      return false if term.op != :br || depth >= 4
      pred = block.id
      block = @fn_ir.blocks[term.v0]
      depth += 1
      next if block.phis.size() == 0
      return false if block.phis.size() != 1
      phi = block.phis[0]
      j = 0
      while j < phi.extra.size() && phi.extra[j][0] != pred
        j += 1
      return false if j == phi.extra.size() || phi.extra[j][1] != LLOP_VAL || phi.extra[j][2] != value
      value = phi.dst
    false

  # Only bypass a join that forwards this predecessor's scalar
  # input all the way to the return without doing other work.
  -> phi_return_input(pred, succ)
    return nil if succ.phis.size() != 1 || succ.insts.size() != 1
    ph = succ.phis[0]
    return nil if ph.ty != LLTY_I64 && ph.ty != LLTY_PTR
    return nil if !forwards_return?(succ, ph.dst)
    j = 0
    while j < ph.extra.size()
      arg = ph.extra[j]
      return arg if arg[0] == pred
      j += 1
    nil

  # A shared scalar return needs no copy through the PHI's home.
  # Conditional edges may also share a single zero result at the epilogue.
  -> try_phi_return?(pred, succ, edge = nil, zeros = nil)
    arg = phi_return_input(pred, succ)
    return false if arg == nil
    if edge != nil
      if arg[1] == LLOP_IMM && arg[2] == 0
        zeros.push(edge)
        return true
      @a.bind(edge)
    load_op64(R_X0, arg[1], arg[2], succ.phis[0].ty)
    emit_return()
    true

  # Emit parallel PHI copy moves for edge `pred_bid -> succ_bid` (used both inline on `:br` and in edge thunks!)
  -> emit_phi_moves_for_edge(pred_bid, succ_bid)
    succ = @fn_ir.blocks[succ_bid]
    phis = succ.phis
    return nil if phis.size() == 0
    if @call_inputs != nil && @call_inputs[succ_bid]
      arg = phi_arg(phis[0], pred_bid)
      return load_op64(R_X0, arg[1], arg[2], phis[0].ty)

    moves = []
    scalar = true
    pi = 0
    while scalar && pi < phis.size()
      ph = phis[pi]
      pk = LLOP_IMM; pv = 0
      j = 0
      while j < ph.extra.size()
        pr = ph.extra[j]
        if pr[0] == pred_bid
          pk = pr[1]; pv = pr[2]
          break
        j += 1
      # A TLS resolver uses x12. Keep those edges on the stack path.
      whole = @whole_vecs && ph.ty == LLTY_V2I64
      scalar = (ph.ty <= LLTY_PTR || whole) && !is_sym_tls_call?(pk, pv)
      fp = ph.ty == LLTY_F64 || ph.ty == LLTY_F32 || ph.ty == LLTY_F16 || whole
      same_sl = pk == LLOP_VAL && (fp || ph.ty == LLTY_I64 || ph.ty == LLTY_PTR) && @fn_ir.val_slot[pv] == @fn_ir.val_slot[ph.dst]
      moves.push([ph, pk, pv, fp]) if !same_sl
      pi += 1
    if scalar
      # Small groups can stage every pending copy in a scratch register.
      # d3 may be the home of a value where `ll_a64_vec.w` gave out the registers.
      return emit_parallel_copies(moves) if moves.size() > 4 || @whole_vecs
      # x13..x15 may hold live SSA values. x9..x12 and d0..d3 are scratch
      # on PHI edges. Frameless joins use at most three of these.
      mi = 0
      while mi < moves.size()
        mv = moves[mi]
        ph = mv[0]
        regs = mv[3] ? @slot_reg_f : @slot_reg_g
        rd = regs[@fn_ir.val_slot[ph.dst]]
        # Copy directly unless doing so destroys a later source (e.g. a swap).
        j = mi + 1
        while rd != nil && j < moves.size()
          other = moves[j]
          if other[3] == mv[3] && other[1] == LLOP_VAL && regs[@fn_ir.val_slot[other[2]]] == rd
            rd = nil
          j += 1
        rd = (mv[3] ? R_D0 : R_X9) + mi if rd == nil
        if mv[3]
          # A full register move is eligible for move elimination on Apple
          # cores. Only the scalar low bits of a PHI are live here.
          src = mv[1] == LLOP_VAL ? regs[@fn_ir.val_slot[mv[2]]] : nil
          if src != nil && @do_simd && @opt_cfg.cpu().has?("neon")
            @a.orr_16b(rd, src, src) if rd != src
          else
            load_op_fp_any(rd, mv[1], mv[2], ph.ty)
        else
          load_op64(rd, mv[1], mv[2], ph.ty)
        mv.push(rd)
        mi += 1
      # Commit spills and staged copies only after every read.
      mi = 0
      while mi < moves.size()
        mv = moves[mi]
        if mv[3]
          store_val_f64(mv[0].dst, mv[4])
        else
          commit_dst64(mv[0].dst, mv[4])
        mi += 1
      return nil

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
        load_op128(R_X9, R_X10, pk, pv)
        @a.str_x(R_X9,  R_SP, stage_base + pi * 16, R_X17)
        @a.str_x(R_X10, R_SP, stage_base + pi * 16 + 8, R_X17)
      elsif ph.ty == LLTY_F64 || ph.ty == LLTY_F32 || ph.ty == LLTY_F16
        load_op_fp_any(R_D0, pk, pv, ph.ty)
        @a.str_d(R_D0, R_SP, stage_base + pi * 16, R_X17)
      else
        load_op64(R_X9, pk, pv, ph.ty)
        @a.str_x(R_X9, R_SP, stage_base + pi * 16, R_X17)
      pi += 1
    pi = 0
    while pi < phis.size()
      ph = phis[pi]
      if ph.ty == LLTY_I128 || ph.ty == LLTY_V2I64 || ph.ty == LLTY_OV64
        @a.ldr_x(R_X9,  R_SP, stage_base + pi * 16, R_X17)
        @a.ldr_x(R_X10, R_SP, stage_base + pi * 16 + 8, R_X17)
        store_val128(ph.dst, R_X9, R_X10)
      elsif ph.ty == LLTY_F64 || ph.ty == LLTY_F32 || ph.ty == LLTY_F16
        @a.ldr_d(R_D0, R_SP, stage_base + pi * 16, R_X17)
        store_val_f64(ph.dst, R_D0)
      else
        @a.ldr_x(R_X9, R_SP, stage_base + pi * 16, R_X17)
        store_val64(ph.dst, R_X9)
      pi += 1
    nil

  -> emit_phi_edge_thunks
    return nil if @edge_list.size() == 0
    zeros = []
    ei = 0
    while ei < @edge_list.size()
      edge = @edge_list[ei]
      if !@do_peephole || !try_phi_return?(edge[0], @fn_ir.blocks[edge[1]], edge[2], zeros)
        @a.bind(edge[2])
        emit_phi_moves_for_edge(edge[0], edge[1])
        @a.b(@blk_labels[edge[1]])
      ei += 1
    if zeros.size() > 0
      ei = 0
      while ei < zeros.size()
        @a.bind(zeros[ei])
        ei += 1
      @a.mov_imm64(R_X0, 0)
      @a.ret() if @omit_frame
    nil

  -> emit_prologue
    a = @a
    if !@omit_frame
      a.stp_pre(R_FP, R_LR, R_SP, -16)
      a.mov_sp(R_FP, R_SP)
      a.sub_sp_imm(R_SP, R_SP, @body_frame_bytes, R_X16) if @body_frame_bytes > 0

      emit_saved_registers(false)

    gi = 0
    fi = 0
    st_off = 0
    pi = 0
    while pi < @fn_ir.n_params
      pty = @fn_ir.param_tys[pi]
      # Keep the ABI cursor for dead arguments. A later parameter can
      # be in another bank or at a naturally aligned stack offset.
      unused = @do_peephole && @fn_ir.val_uses != nil && @fn_ir.val_uses[pi] == 0
      if pty == LLTY_F64 || pty == LLTY_F32 || pty == LLTY_F16
        if fi < 8
          store_val_f64(pi, fi) unless unused
          fi += 1
        else
          # stack parameters: packed on macOS as the caller packs them (stack_arg_size)
          sz = stack_arg_size(pty)
          st_off = (st_off + sz - 1) & (0 - sz)
          if !unused
            if sz == 4
              a.ldr_s(R_D16, R_FP, 16 + st_off, R_X17)
            elsif sz == 2
              a.ldr_h_fp(R_D16, R_FP, 16 + st_off, R_X17)
            else
              a.ldr_d(R_D16, R_FP, 16 + st_off, R_X17)
            store_val_f64(pi, R_D16)
          st_off += sz
      elsif pty == LLTY_I128
        gi = wide_arg_start(gi)
        if gi <= 6
          store_val128(pi, gi, gi + 1) unless unused
          gi += 2
        else
          gi = 8
          st_off = (st_off + 15) & -16
          if !unused
            a.ldr_x(R_X9, R_FP, 16 + st_off, R_X17)
            a.ldr_x(R_X10, R_FP, 24 + st_off, R_X17)
            store_val128(pi, R_X9, R_X10)
          st_off += 16
      else
        if gi < 8
          if !unused
            a.and_xi(gi, gi, 1) if pty == LLTY_I1
            store_val64(pi, gi)
          gi += 1
        else
          sz = stack_arg_size(pty)
          st_off = (st_off + sz - 1) & (0 - sz)
          if !unused
            if sz == 1
              a.ldrb(R_X9, R_FP, 16 + st_off, R_X17)
            elsif sz == 2
              a.ldrh(R_X9, R_FP, 16 + st_off, R_X17)
            elsif sz == 4
              a.ldr_w(R_X9, R_FP, 16 + st_off, R_X17)
            else
              a.ldr_x(R_X9, R_FP, 16 + st_off, R_X17)
            a.and_xi(R_X9, R_X9, 1) if pty == LLTY_I1
            store_val64(pi, R_X9)
          st_off += sz
      pi += 1

    if @fn_ir.uses_ic
      ic_nm = @fn_ir.ic_sym_id >= 0 ? @mod_info.sym_list[@fn_ir.ic_sym_id] : ".ic"
      if @is_macho
        a.addr_tls_macos(ic_nm, 0)
        a.mov_r(R_X28, R_X0)
      else
        a.addr_tls_elf(R_X28, ic_nm)
      a.add_sp_imm(R_X28, R_X28, @ic_offset) if @ic_offset != 0
    if @loop_constants != nil
      @loop_constants.keys().each ->(v)
        a.mov_imm64(@loop_constants[v], v)
    nil

  # A pair has a signed scaled offset. The save area is always near
  # the top of the frame, even when locals put it beyond SP + 504.
  # Keep offsets identical for saves, restores and the assembly spill area.
  -> emit_save_pairs(restore, off, regs, first, count, fp)
    # Paired stores can delay an independent reload when the adjacent
    # register is a late accumulator. On M3 the shorter prologue and
    # epilogue paid off for three or more pairs. Keep smaller saves
    # independent when both SP-relative offsets fit.
    split = !fp && regs != nil && @is_macho && @opt_cfg.opt_level >= 3 && (count < 6 || !@opt_cfg.apple_m3_schedule?(@is_macho))
    i = 0
    while i < count
      r = regs == nil ? first + i : regs[i]
      if i + 1 < count
        r2 = regs == nil ? r + 1 : regs[i + 1]
        base = off <= 504 ? R_SP : R_FP
        disp = off <= 504 ? off : off - @body_frame_bytes
        if fp
          restore ? @a.ldp_d(r, r2, base, disp) : @a.stp_d(r, r2, base, disp)
        elsif split && off + 8 <= 4095 * 8
          if restore
            @a.ldr_x(r, R_SP, off)
            @a.ldr_x(r2, R_SP, off + 8)
          else
            @a.str_x(r, R_SP, off)
            @a.str_x(r2, R_SP, off + 8)
        else
          restore ? @a.ldp_x(r, r2, base, disp) : @a.stp_x(r, r2, base, disp)
        i += 2
      else
        if fp
          restore ? @a.ldr_d(r, R_SP, off) : @a.str_d(r, R_SP, off)
        else
          restore ? @a.ldr_x(r, R_SP, off) : @a.str_x(r, R_SP, off)
        i += 1
      off += 16
    off

  -> emit_saved_registers(restore)
    off = @save_off
    if @fn_ir.is_preserve_most
      off = emit_save_pairs(restore, off, nil, R_X1, 15, false)
      emit_save_pairs(restore, off, nil, R_X19, 10, false)
    elsif @spill_asm
      emit_save_pairs(restore, off, nil, R_X19, 10, false)
    else
      off = emit_save_pairs(restore, off, @used_cs_g, 0, @used_cs_g.size(), false)
      off = emit_save_pairs(restore, off, @used_cs_f, 0, @used_cs_f.size(), true)
      if @fn_ir.uses_ic
        restore ? @a.ldr_x(R_X28, R_SP, off) : @a.str_x(R_X28, R_SP, off)
    nil

  -> emit_return
    if @omit_frame
      @a.ret()
    elsif @fallthrough_bid != @fn_ir.blocks.size() || @edge_list.size() != 0
      # PHI edge thunks, if present, precede the shared epilogue.
      @a.b(@l_epi)
    nil

  -> emit_epilogue
    a = @a
    a.bind(@l_epi)
    return nil if @omit_frame
    restore_frame()
    a.ret()
    nil

  -> restore_frame
    emit_saved_registers(true)
    @a.mov_sp(R_SP, R_FP) if @body_frame_bytes > 0 || @has_inline_asm
    @a.ldp_post(R_FP, R_LR, R_SP, 16)

  -> sibling_join?(bid, call, jump)
    return false if jump.op != :br || call.ty != LLTY_I64 || call.dst < 0 || @fn_ir.val_uses[call.dst] != 1
    arg = phi_return_input(bid, @fn_ir.blocks[jump.v0])
    arg != nil && arg[1] == LLOP_VAL && arg[2] == call.dst

  # Inline 128-bit unsigned divmod:
  # Inputs: num=(R_X9, R_X10), den=(R_X11, R_X12) -> Output: quot=(R_X9, R_X10), rem=(R_X13, R_X14)!
  -> emit_udivrem_i128
    a = @a
    a.movz_x(R_X13, 0)
    a.movz_x(R_X14, 0)
    a.movz_x(R_X15, 128)
    l_lp = a.new_label()
    l_no_sub = a.new_label()
    a.bind(l_lp)
    # carry_bit = (num_hi >> 63) & 1; num <<= 1; rem = (rem << 1) | carry_bit
    a.lsr_xi(R_X16, R_X10, 63)
    a.extr_x(R_X10, R_X10, R_X9, 63)
    a.lsl_xi(R_X9, R_X9, 1)
    a.extr_x(R_X14, R_X14, R_X13, 63)
    a.lsl_xi(R_X13, R_X13, 1)
    a.orr_r(R_X13, R_X13, R_X16)
    # Compare rem (X14:X13) >=u den (X12:X11): subs x16, x13, x11; sbcs x17, x14, x12
    a.subs_r(R_X16, R_X13, R_X11)
    a.sbcs_x(R_X17, R_X14, R_X12)
    a.b_cond(CC_LO, l_no_sub)
    a.mov_r(R_X13, R_X16)
    a.mov_r(R_X14, R_X17)
    a.add_i(R_X9, R_X9, 1)
    a.bind(l_no_sub)
    a.sub_i(R_X15, R_X15, 1)
    a.cbnz_x(R_X15, l_lp)
    nil

  -> emit_sdivrem_i128(want_rem)
    a = @a
    a.eor_r(R_X7, R_X10, R_X12)
    a.mov_r(R_X8, R_X10)
    l_np = a.new_label()
    a.cmp_i(R_X10, 0)
    a.b_cond(CC_GE, l_np)
    a.subs_r(R_X9, R_XZR, R_X9)
    a.sbc_x(R_X10, R_XZR, R_X10)
    a.bind(l_np)
    l_dp = a.new_label()
    a.cmp_i(R_X12, 0)
    a.b_cond(CC_GE, l_dp)
    a.subs_r(R_X11, R_XZR, R_X11)
    a.sbc_x(R_X12, R_XZR, R_X12)
    a.bind(l_dp)
    emit_udivrem_i128()
    if !want_rem
      a.mov_r(R_X13, R_X9)
      a.mov_r(R_X14, R_X10)
      a.mov_r(R_X8, R_X7)
    l_dn = a.new_label()
    a.cmp_i(R_X8, 0)
    a.b_cond(CC_GE, l_dn)
    a.subs_r(R_X13, R_XZR, R_X13)
    a.sbc_x(R_X14, R_XZR, R_X14)
    a.bind(l_dn)
    nil

  # Pair consecutive ordinary word accesses. Each address must be the
  # same live SSA base, optionally with a private constant GEP. No move
  # across an intervening instruction, atomic access or volatile access.
  -> adjacent_words(insts, start)
    uses = @fn_ir.val_uses
    return 0 if uses == nil
    i = start
    ga = insts[i]
    if ga.op == :gep
      return 0 if ga.k0 != LLOP_VAL || uses[ga.dst] != 1
      i += 1
    else
      ga = nil
    return 0 if i + 1 >= insts.size()
    lo = insts[i]
    store = lo.op == :store
    return 0 if !store && lo.op != :load
    return 0 if (lo.ty != LLTY_I64 && lo.ty != LLTY_PTR) || lo.guarded_access?() || lo.v2 != 0
    return 0 if (store ? lo.k1 : lo.k0) != LLOP_VAL
    base = store ? lo.v1 : lo.v0
    off = 0
    if ga != nil
      return 0 if ga.dst != base
      base = ga.v0
      off = constant_gep_offset(ga)
      return 0 if off == nil || off < -512 || off > 504 || (off & 7) != 0
    i += 1
    gb = insts[i]
    high = base
    if gb.op == :gep
      return 0 if gb.k0 != LLOP_VAL || gb.v0 != base || uses[gb.dst] != 1 || constant_gep_offset(gb) != off + 8
      high = gb.dst
      i += 1
    elsif off != -8
      return 0
    return 0 if i >= insts.size()
    hi = insts[i]
    return 0 if hi.op != lo.op || hi.ty != lo.ty || hi.guarded_access?() || hi.v2 != 0
    if store
      return 0 if hi.k1 != LLOP_VAL || hi.v1 != high
      return 0 if lo.k0 != LLOP_VAL && !(lo.k0 == LLOP_IMM && lo.v0 == 0)
      return 0 if hi.k0 != LLOP_VAL && !(hi.k0 == LLOP_IMM && hi.v0 == 0)
      addr = reg_op64(R_X10, LLOP_VAL, base, LLTY_PTR)
      x = lo.k0 == LLOP_IMM ? R_XZR : reg_op64(R_X9, lo.k0, lo.v0, lo.ty)
      y = hi.k0 == LLOP_IMM ? R_XZR : reg_op64(R_X11, hi.k0, hi.v0, hi.ty)
      @a.stp_x(x, y, addr, off)
    else
      return 0 if hi.k0 != LLOP_VAL || hi.v0 != high
      x = dst_reg64(lo.dst, R_X9)
      y = dst_reg64(hi.dst, R_X11)
      return 0 if x == y
      addr = reg_op64(R_X10, LLOP_VAL, base, LLTY_PTR)
      @a.ldp_x(x, y, addr, off)
      commit_dst64(lo.dst, x)
      commit_dst64(hi.dst, y)
    i + 1 - start

  # ARM64 integer loads already clear the high bits. Keep an adjacent
  # widening conversion in the load when no other use needs the raw value.
  # Return the number of consumed instructions, or zero for an address
  # that must be materialized separately.
  -> emit_integer_load(load, insts, pos, base, offset, index, stride)
    ty = load.ty
    size = (ty == LLTY_I64 || ty == LLTY_PTR) ? 8 : (ty == LLTY_I32 ? 4 : (ty == LLTY_I16 ? 2 : 1))
    if index >= 0
      # A byte index into a word array uses the unscaled address form.
      return 0 if stride != size && !(stride == 1 && size == 8)
    else
      if size != 8 || offset < -256 || offset > 255
        return 0 if offset < 0 || (offset & (size - 1)) != 0 || offset >= (4096 * size)
    signed = false
    dst = load.dst
    if @do_peephole && pos < insts.size() && size < 8 && ty != LLTY_I1 && !load.guarded_access?()
      ext = insts[pos]
      # i128 needs an explicit upper half even for a zero extension.
      widen = (ext.op == :zext && ext.ty <= LLTY_I64) || (ext.op == :sext && ext.ty == LLTY_I64)
      if widen && ext.k0 == LLOP_VAL && ext.v0 == load.dst && ext.ty2 == ty && @fn_ir.val_uses[load.dst] == 1
        signed = ext.op == :sext
        dst = ext.dst
    rd = dst_reg64(dst)
    if index >= 0
      if size == 8
        stride == 8 ? @a.ldr_x_idx(rd, base, index) : @a.ldr_x_reg(rd, base, index)
      elsif size == 4
        signed ? @a.ldrsw_idx(rd, base, index) : @a.ldr_w_idx(rd, base, index)
      elsif size == 2
        signed ? @a.ldrsh_x_idx(rd, base, index) : @a.ldrh_idx(rd, base, index)
      else
        signed ? @a.ldrsb_x_idx(rd, base, index) : @a.ldrb_idx(rd, base, index)
    else
      if size == 8
        @a.ldr_x(rd, base, offset)
      elsif size == 4
        signed ? @a.ldrsw(rd, base, offset) : @a.ldr_w(rd, base, offset)
      elsif size == 2
        signed ? @a.ldrsh_x(rd, base, offset) : @a.ldrh(rd, base, offset)
      else
        signed ? @a.ldrsb_x(rd, base, offset) : @a.ldrb(rd, base, offset)
    @a.and_xi(rd, rd, 1) if ty == LLTY_I1
    commit_dst64(dst, rd)
    dst == load.dst ? 1 : 2

  # Read each operand once, extending to the comparison's signedness.
  # A byte/halfword load already supplies the unsigned value.
  -> emit_narrow_cmp(ins, prev)
    ty = ins.ty
    signed = ins.pred == :slt || ins.pred == :sle || ins.pred == :sgt || ins.pred == :sge
    lhs = reg_op_raw(R_X9, ins.k0, ins.v0)
    if signed
      ty == LLTY_I8 ? @a.sxtb_x(R_X9, lhs) : @a.sxth_x(R_X9, lhs)
      lhs = R_X9
    elsif !@do_peephole || prev == nil || prev.op != :load || prev.ty != ty || ins.k0 != LLOP_VAL || ins.v0 != prev.dst
      ty == LLTY_I8 ? @a.uxtb_x(R_X9, lhs) : @a.uxth_x(R_X9, lhs)
      lhs = R_X9
    if ins.k1 == LLOP_IMM
      val = signed ? ll_sext_ty(ins.v1, ty) : ll_zext_ty(ins.v1, ty)
      if val >= 0 && val <= 4095
        @a.cmp_i(lhs, val)
      elsif val < 0 && val >= -4095
        @a.cmn_i(lhs, 0 - val)
      else
        @a.mov_imm64(R_X10, val)
        @a.cmp_r(lhs, R_X10)
    else
      rhs = reg_op_raw(R_X10, ins.k1, ins.v1)
      if signed
        ty == LLTY_I8 ? @a.sxtb_x(R_X10, rhs) : @a.sxth_x(R_X10, rhs)
      else
        ty == LLTY_I8 ? @a.uxtb_x(R_X10, rhs) : @a.uxth_x(R_X10, rhs)
      @a.cmp_r(lhs, R_X10)
    nil

  -> emit_word_popcount(rd, rn, narrow)
    a = @a
    if @has_cssc
      narrow ? a.cnt_w(rd, rn) : a.cnt_x(rd, rn)
    else
      # FMOV to S clears the upper bits. The lane sum is at most 64.
      narrow ? a.fmov_s_w(R_D0, rn) : a.fmov_d_x(R_D0, rn)
      a.cnt_8b(R_D0, R_D0)
      a.addv_8b(R_D0, R_D0)
      a.fmov_w_s(rd, R_D0)

  -> emit_bit_query_header(value, base, size, slow)
    a = @a
    # Tag 0xFFFB, low-half pointer, natural alignment.
    a.asr_xi(base, value, 47)
    a.cmn_i(base, 10)
    a.b_cond(CC_NE, slow)
    a.and_xi(base, value, 0x0000_7FFF_FFFF_FFFF)
    a.cbz_x(base, slow)
    a.tst_low_x(base, 3)
    a.b_cond(CC_NE, slow)
    a.ldr_w(size, base, 4)

  # Read one or two limbs, zeroing the unused half on an odd tail.
  -> emit_count_pair(distance, dest, offset, single)
    a = @a
    single ? a.ldr_d(dest, R_X9, offset) : a.ldr_q(dest, R_X9, offset)
    if distance
      single ? a.ldr_d(R_D2, R_X11, offset) : a.ldr_q(R_D2, R_X11, offset)
      a.eor_16b(dest, dest, R_D2)

  # Both sign tags must be clear and the headers positive. XOR off
  # the expected heap tag, then check both tags and alignments at once
  # before either load. Preserve x0 and x1 until the last fallback.
  -> emit_short_cmpabs(slow)
    a = @a
    a.mov_imm64(R_X12, -1407374883553280)
    a.eor_r(R_X9, R_X0, R_X12)
    a.eor_r(R_X11, R_X1, R_X12)
    a.orr_r(R_X10, R_X9, R_X11)
    a.and_xi(R_X10, R_X10, 0xFFFF_8000_0000_0007 ## i64)
    a.cbnz_x(R_X10, slow)
    a.cbz_x(R_X9, slow)
    a.cbz_x(R_X11, slow)
    a.ldr_w(R_X10, R_X9, 4)
    a.ldr_w(R_X12, R_X11, 4)
    a.cmp_r(R_X10, R_X12)
    a.b_cond(CC_NE, slow)
    a.sub_i(R_X12, R_X10, 1)
    a.cmp_i(R_X12, 31)
    a.b_cond(CC_HI, slow)
    # Advancing by 8*n positions the pointers two words before
    # the end of each payload.
    pair = a.new_label()
    result = a.new_label()
    a.add_r(R_X9, R_X9, R_X10, 3)
    a.add_r(R_X11, R_X11, R_X10, 3)
    a.tbz(R_X10, 0, pair)
    a.ldr_x(R_X0, R_X9, 8)
    a.ldr_x(R_X1, R_X11, 8)
    a.cmp_r(R_X0, R_X1)
    a.b_cond(CC_NE, result)
    a.subs_i(R_X10, R_X10, 1)
    a.b_cond(CC_EQ, result)
    a.sub_i(R_X9, R_X9, 8)
    a.sub_i(R_X11, R_X11, 8)
    a.bind(pair)
    a.ldp_x(R_X0, R_X12, R_X9)
    a.ldp_x(R_X1, R_X16, R_X11)
    a.cmp_r(R_X12, R_X16)
    a.b_cond(CC_NE, result)
    a.cmp_r(R_X0, R_X1)
    a.b_cond(CC_NE, result)
    a.sub_i(R_X9, R_X9, 16)
    a.sub_i(R_X11, R_X11, 16)
    a.subs_i(R_X10, R_X10, 2)
    a.b_cond(CC_NE, pair)
    # A mismatch leaves unsigned compare flags. Exact exhaustion
    # leaves Z and C set. Return -1 on borrow, otherwise 0 or 1.
    a.bind(result)
    a.cset(R_X10, CC_HI)
    a.csinv_x(R_X10, R_X10, R_XZR, CC_HS)

  # A complete eight-limb group contributes at most 64 to each
  # halfword after merging the streams. Limit the loop to 1023 groups
  # (65472 per halfword). The runtime also handles partial groups.
  -> emit_group_bit_count(distance, slow)
    a = @a
    a.tst_low_x(R_X10, 3)
    a.b_cond(CC_NE, slow)
    # Unsigned (groups - 1) also rejects zero and signed headers.
    a.lsr_xi(R_X12, R_X10, 3)
    a.sub_i(R_X12, R_X12, 1)
    a.cmp_i(R_X12, 1022)
    a.b_cond(CC_HI, slow)
    if distance
      emit_bit_query_header(R_X1, R_X11, R_X12, slow)
      a.cmp_r(R_X10, R_X12)
      a.b_cond(CC_NE, slow)
      a.add_i(R_X11, R_X11, 16)
    a.add_i(R_X9, R_X9, 16)
    a.movi_zero_16b(R_D4)
    a.movi_zero_16b(R_D5)
    group = a.new_label()
    a.bind(group)
    a.ldp_q_post(R_D0, R_D1, R_X9, 64)
    a.ldp_q(R_D2, R_D3, R_X9, -32)
    if distance
      a.ldp_q_post(R_D16, R_D17, R_X11, 64)
      a.ldp_q(R_D18, R_D19, R_X11, -32)
      a.eor_16b(R_D0, R_D0, R_D16)
      a.eor_16b(R_D1, R_D1, R_D17)
      a.eor_16b(R_D2, R_D2, R_D18)
      a.eor_16b(R_D3, R_D3, R_D19)
    a.cnt_16b(R_D0, R_D0)
    a.cnt_16b(R_D1, R_D1)
    a.cnt_16b(R_D2, R_D2)
    a.cnt_16b(R_D3, R_D3)
    # Adjacent byte counts sum to at most 16. No byte can
    # carry into its neighbor before the widening accumulation.
    a.add_8h(R_D0, R_D0, R_D2)
    a.add_8h(R_D1, R_D1, R_D3)
    a.uadalp_8h(R_D4, R_D0)
    a.uadalp_8h(R_D5, R_D1)
    a.subs_i(R_X10, R_X10, 8)
    a.b_cond(CC_NE, group)
    a.add_8h(R_D4, R_D4, R_D5)
    a.uaddlv_8h(R_D0, R_D4)
    a.fmov_w_s(R_X10, R_D0)

  # x9 points to the first BigInt and x10 holds its limb count.
  # Compare the widths before loading a second operand's payload.
  -> emit_bit_count(distance, slow)
    a = @a
    wide = a.new_label()
    a.sub_i(R_X12, R_X10, 1)
    a.cmp_i(R_X12, 3)
    a.b_cond(CC_HI, wide)
    if distance
      emit_bit_query_header(R_X1, R_X11, R_X12, slow)
      a.cmp_r(R_X10, R_X12)
      a.b_cond(CC_NE, slow)

    one = a.new_label()
    three = a.new_label()
    merge = a.new_label()
    reduce = a.new_label()
    counted = a.new_label()
    a.cmp_i(R_X10, 1)
    a.b_cond(CC_EQ, one)
    emit_count_pair(distance, R_D0, 16, false)
    a.cnt_16b(R_D0, R_D0)
    a.cmp_i(R_X10, 2)
    a.b_cond(CC_EQ, reduce)
    a.cmp_i(R_X10, 3)
    a.b_cond(CC_EQ, three)
    emit_count_pair(distance, R_D1, 32, false)
    a.b(merge)
    a.bind(three)
    emit_count_pair(distance, R_D1, 32, true)
    a.bind(merge)
    a.cnt_16b(R_D1, R_D1)
    # Each byte holds at most 8 + 8, so adding pairs of bytes as
    # halfwords is exact. Widen the final sum: four limbs can total 256.
    a.add_8h(R_D0, R_D0, R_D1)
    a.bind(reduce)
    a.uaddlv_16b(R_D0, R_D0)
    a.fmov_w_s(R_X10, R_D0)
    a.b(counted)
    a.bind(wide)
    emit_group_bit_count(distance, slow)
    a.b(counted)
    a.bind(one)
    a.ldr_x(R_X10, R_X9, 16)
    if distance
      a.ldr_x(R_X12, R_X11, 16)
      a.eor_r(R_X10, R_X10, R_X12)
    emit_word_popcount(R_X10, R_X10, false)
    a.bind(counted)

  # A nonempty positive BigInt exposes the top and bottom limbs at
  # fixed offsets relative to the end and start of the payload. Keep
  # x0/x1 intact for negative inputs and scans that cross a limb.
  -> try_bit_query?(ins, sym)
    name = @mod_info.sym_list[ins.v0]
    length = name == "w_bigint_bit_length"
    square = name == "w_bigint_perfect_square_p"
    start = 0
    count = name == "w_bigint_popcount"
    distance = name == "w_bigint_hamdist"
    # Both headers must be positive with clear sign tags before
    # magnitude order is also signed order.
    raw_compare = name == "__w_bigint_compare_src"
    magnitude = raw_compare || name == "w_bigint_cmpabs"
    if distance || magnitude
      return false if !lla64_binary_i64_signature?(ins)
    elsif length || square || count
      return false if ins.ty2 >= 0 || ins.extra == nil || ins.extra.size() != 1 || ins.extra[0][0] != LLTY_I64
    else
      return false if !lla64_binary_i64_signature?(ins) || ins.extra[1][1] != LLOP_IMM
      start = ins.extra[1][2]
      # __bgmp_arg_i64 accepts both raw and boxed integer arguments.
      if (start >> 48) == -6
        start = start & 0xFFFF_FFFF_FFFF
      return false if start < 0 || start >= 64

    a = @a
    slow = a.new_label()
    done = a.new_label()
    emit_bit_query_header(R_X0, R_X9, R_X10, slow) if !magnitude
    if magnitude
      emit_short_cmpabs(slow)
    elsif count || distance
      emit_bit_count(distance, slow)
    else
      a.cmp_wi(R_X10, 0)
      a.b_cond(CC_LE, slow)
      if square
        # Only reject nonsquares. AArch64 variable shifts use the
        # bottom six bits, matching __bgmp_square_residue.
        a.ldr_x(R_X10, R_X9, 16)
        a.mov_imm64(R_X11, 0x0202_0212_0203_0213)
        a.lsr_x(R_X10, R_X11, R_X10)
        a.tbnz(R_X10, 0, slow)
        a.movz_x(R_X0, 1)
      elsif length
        # top = *(base + 16 + 8*(n-1))
        a.add_i(R_X9, R_X9, 8)
        a.ldr_x_idx(R_X11, R_X9, R_X10)
        a.lsl_xi(R_X10, R_X10, 6)
        a.clz_x(R_X11, R_X11)
        a.sub_r(R_X10, R_X10, R_X11)
      else
        a.ldr_x(R_X10, R_X9, 16)
        if name == "w_bigint_tstbit"
          a.ubfx_x(R_X10, R_X10, start, 1)
        else
          a.mvn_x(R_X10, R_X10) if name == "w_bigint_scan0"
          a.and_xi(R_X10, R_X10, -1 << start) if start > 0
          a.cbz_x(R_X10, slow)
          a.rbit_x(R_X10, R_X10)
          a.clz_x(R_X10, R_X10)
    if !square
      a.movk_x(R_X10, 0xFFFA, 3) if !raw_compare
      a.mov_r(R_X0, R_X10)
    a.b(done)
    a.bind(slow)
    a.bl_sym(sym)
    a.bind(done)
    true

  # w_array_byte_sum(arr, first, last). A dot product with ones sums
  # four bytes per lane. Limit the entire reduction to 2^24 bytes so
  # even an all-255 input fits u32. Keep x0..x2 for the runtime on a
  # missed guard, including short ranges and empty outer reductions.
  -> try_array_byte_sum?(ins, sym)
    return false if !@do_simd || @opt_cfg.opt_level < 3 || !@opt_cfg.apple_m3_schedule?(@is_macho)
    return false if !@opt_cfg.cpu().has?("dotprod") || !@opt_cfg.pass_enabled?("unroll-loops")
    args = ins.extra
    return false if ins.ty2 >= 0 || args == nil || args.size() != 3
    return false if args[0][0] != LLTY_I64 || args[1][0] != LLTY_I64 || args[2][0] != LLTY_I64
    a = @a
    slow = a.new_label()
    group = a.new_label()
    tail = a.new_label()
    done = a.new_label()
    # Whole-view reductions start at zero. The signed lower-bound
    # check on the count also rejects empty and reversed ranges.
    from_zero = args[1][1] == LLOP_IMM && args[1][2] == 0
    count = from_zero ? R_X2 : R_X10
    a.movz_x(R_X10, 0xFFF4)
    a.cmp_r(R_X10, R_X0, 48, 1)
    a.b_cond(CC_NE, slow)
    if !from_zero
      a.tbnz(R_X1, 63, slow)
      a.cmp_r(R_X1, R_X2)
      a.b_cond(CC_GE, slow)
    a.and_xi(R_X9, R_X0, 0x0000_FFFF_FFFF_FFF0)
    a.ldrb(R_X10, R_X9, 1)
    a.cmp_i(R_X10, 8)
    a.b_cond(CC_NE, slow)
    a.ldrsw(R_X10, R_X9, 8)
    a.cmp_r(R_X2, R_X10)
    a.b_cond(CC_GT, slow)
    a.sub_r(count, R_X2, R_X1) if !from_zero
    a.cmp_i(count, 64)
    a.b_cond(CC_LT, slow)
    a.mov_imm64(R_X11, 16777216)
    a.cmp_r(count, R_X11)
    a.b_cond(CC_HI, slow)
    a.ldrsw(R_X11, R_X9, 4)
    a.ldr_x(R_X9, R_X9, 16)
    a.add_r(R_X9, R_X9, R_X11)
    a.add_r(R_X9, R_X9, R_X1) if !from_zero
    a.lsr_xi(R_X11, count, 6)
    a.movz_x(R_X12, 1)
    a.dup_16b_g(R_D16, R_X12)
    i = 0
    while i < 4
      a.movi_zero_16b(R_D4 + i)
      i += 1
    a.bind_loop(group)
    a.ldp_q(R_D2, R_D3, R_X9, 32)
    a.ldp_q_post(R_D0, R_D1, R_X9, 64)
    i = 0
    while i < 4
      a.udot_4s(R_D4 + i, R_D0 + i, R_D16)
      i += 1
    a.subs_i(R_X11, R_X11, 1)
    a.b_cond(CC_NE, group)
    a.add_4s(R_D4, R_D4, R_D5)
    a.add_4s(R_D6, R_D6, R_D7)
    a.add_4s(R_D4, R_D4, R_D6)
    a.addv_4s(R_D4, R_D4)
    a.fmov_w_s(R_X0, R_D4)
    a.and_xi(R_X10, count, 63)
    a.cbz_x(R_X10, done)
    a.bind(tail)
    a.ldrb(R_X11, R_X9)
    a.add_i(R_X9, R_X9, 1)
    a.add_r(R_X0, R_X0, R_X11)
    a.subs_i(R_X10, R_X10, 1)
    a.b_cond(CC_NE, tail)
    a.b(done)
    a.bind(slow)
    a.bl_sym(sym)
    a.bind(done)
    true

  # x0 holds the receiver. The cache is last. Restore a deferred
  # literal selector in x1 before handing a miss to the runtime.
  -> try_native_call?(ins, sym, kind, insts, after, deferred_name, direct_hit)
    return false if ins.ty != LLTY_I64
    return try_literal_fill?(ins, sym) if kind == :literal_fill
    return try_array_byte_sum?(ins, sym) if kind == :byte_sum
    return try_bit_query?(ins, sym) if kind == :bit_query
    if kind == :loop_add
      args = ins.extra
      return false if ins.ty2 >= 0 || args == nil || args.size() != 3
      return false if args[0][0] != LLTY_I64 || args[1][0] != LLTY_I64 || args[2][0] != LLTY_I64
      # For a dynamic delta, only the ownership pass's private seed
      # sentinel lets us omit the borrow check. Zero selects that form.
      zero = ll_wrap_i64(0xFFFA000000000000)
      step = 0
      if args[1][1] == LLOP_IMM
        step = args[1][2] - zero
        return false if step <= 0 || step >= 4096
      elsif args[1][1] != LLOP_VAL || args[2][1] != LLOP_IMM || args[2][2] != zero
        return false
      lla64_loop_increment(@a, sym, step)
      return true
    if kind == :sort_i32
      return false if ins.ty2 >= 0 || ins.extra == nil || ins.extra.size() != 1 || ins.extra[0][0] != LLTY_I64
      @a.bl_sym(@is_macho ? ("_" + LLA64_SORT_NAME) : LLA64_SORT_NAME)
      return true
    if kind == :index_set
      return false if ins.pred != :loop_store || ins.ty2 >= 0 || ins.extra == nil || ins.extra.size() != 4
      args = ins.extra
      return false if args[0][0] != LLTY_I64 || args[1][0] != LLTY_I64 || args[2][0] != LLTY_I64 || args[3][0] != LLTY_PTR
      emit_array_store(sym)
      return true
    if kind == :float_div
      return false if !lla64_binary_i64_signature?(ins) || ins.extra[1][1] != LLOP_IMM
      return try_float_div?(ins.extra[1][2], sym)
    return false if kind == :to_float
    if kind == :index_i64
      return false if ins.pred != :loop_index || !lla64_binary_i64_signature?(ins)
      emit_hash_index_i64(sym, tagged_integer_key?(ins.extra[1], insts, after))
      return true
    if kind == :integer_add
      return false if ins.pred != :integer_add || !lla64_binary_i64_signature?(ins)
      @a.bl_sym(@is_macho ? ("_" + LLA64_ADD_NAME) : LLA64_ADD_NAME)
      return true
    if kind == :gcd || kind == :runtime_gcd
      return false if !lla64_binary_i64_signature?(ins)
      @a.bl_sym(@is_macho ? ("_" + LLA64_GCD_NAME) : LLA64_GCD_NAME)
      return true
    args = ins.extra
    paired = @mod_info.sym_list[ins.v0].starts_with?("w_method_call_pic_")
    cache = kind == :size ? 1 : (kind == :index ? 2 : kind + 2)
    return false if ins.ty2 >= 0 && ins.ty2 <= cache
    return false if args.size() != cache + 1 || args[cache][0] != LLTY_PTR
    i = 0
    while i < cache
      return false if args[i][0] != LLTY_I64
      i += 1
    a = @a
    fallback = a.new_label()
    done = a.new_label()
    primary = nil
    if kind == :index
      emit_boxed_index(fallback, R_X1, fallback, nil)
    elsif kind == 0 && args[1][1] == LLOP_IMM && (args[1][2] | 1) == (0xFFF9_0006_65F6_F749 ## i64) && @mod_info.native_calls[:type_table]
      emit_integer_to_f(cache, fallback)
    elsif kind == 1 && args[1][1] == LLOP_IMM && array_reader?(args[1][2])
      # Array [] and get precede type-class lookup in w_method_dispatch.
      # Keep the original probe for instances and respect populated caches.
      other = a.new_label()
      emit_boxed_index(fallback, R_X2, other, cache)
      a.b(done)
      a.bind(other)
      primary = emit_cached_method(cache, kind, fallback, paired)
    elsif kind == :size
      # Arrays store their length as a nonnegative i32 at offset 8.
      a.asr_xi(R_X9, R_X0, 48)
      a.cmn_i(R_X9, 12)
      a.b_cond(CC_NE, fallback)
      a.and_xi(R_X9, R_X0, 0x0000_FFFF_FFFF_FFF0)
      a.ldr_w(R_X10, R_X9, 8)
      a.movz_x(R_X0, 0xFFFA, 3)
      a.orr_r(R_X0, R_X0, R_X10)
    else
      primary = emit_cached_method(direct_hit ? R_X28 : cache, kind, fallback, paired, direct_hit)
    a.b(done)
    a.bind(fallback)
    if direct_hit
      a.mov_r(R_X3, R_X28)
      a.mov_r(R_X2, R_X1)
    a.mov_imm64(R_X1, deferred_name) if deferred_name != nil
    a.bl_sym(sym)
    if primary != nil
      a.b(done)
      a.bind(primary)
      emit_method_hit(direct_hit ? R_X28 : cache, kind, fallback, direct_hit)
    a.bind(done)
    true

  # A freshly packed i48 already proved the key tag. Check both the
  # payload mask and the tag and follow the exact SSA operands. OR
  # alone does not prove this when the input can have high bits set.
  -> tagged_integer_key?(key, insts, after)
    return false if key[1] != LLOP_VAL || after < 3
    tag = insts[after - 2]
    payload = insts[after - 3]
    return false if tag.dst != key[2] || tag.op != :or || tag.ty != LLTY_I64
    return false if tag.k1 != LLOP_IMM || tag.v1 != -1688849860263936
    return false if tag.k0 != LLOP_VAL || tag.v0 != payload.dst || payload.op != :and
    payload.ty == LLTY_I64 && payload.k1 == LLOP_IMM && payload.v1 >= 0 && payload.v1 < 281474976710656

  # Select a schedule from the target, independent of the compiler host.
  # A tuning request must never enable unavailable instructions.
  -> integer_probe
    cpu = @opt_cfg.cpu()
    return :scalar if !@do_simd || cpu.arch != "arm64" || !cpu.has?("neon")
    return :m3 if @opt_cfg.apple_m3_schedule?(@is_macho)
    :neon

  # WHash stores u32 dense indices, then uses those to index parallel
  # key/value arrays. Keep x0 and x1 intact for w_index_raw_i64 until
  # we have an exact match and a small integer to unbox.
  -> emit_hash_index_i64(sym, integer)
    a = @a
    slow = a.new_label()
    done = a.new_label()
    array = a.new_label()
    unbox = a.new_label()
    hash_slow = @mod_info.native_calls[:hash_slow] ? a.new_label() : slow
    mix = a.new_label()
    probe = a.new_label()
    mismatch = a.new_label()
    vacant = a.new_label()
    advance = a.new_label()
    a.sub_i(R_X9, R_X0, 5)
    a.and_xi(R_X10, R_X9, (0xFFFF_0000_0000_000F ## i64))
    a.cbnz_x(R_X10, array)
    a.cbz_x(R_X9, slow)
    short_key = nil
    if !integer
      a.asr_xi(R_X10, R_X1, 48)
      a.cmn_i(R_X10, 6)
      short_key = a.new_label()
      a.b_cond(CC_NE, short_key)
    # The insertion ordinal is a useful first guess for a dense integer
    # domain. Verify the full tagged key: deletion, compaction, arbitrary
    # insertion order and mixed keys need no new table invariant.
    a.ubfx_x(R_X11, R_X1, 0, 48)
    a.ldr_w(R_X12, R_X9, 12)
    a.cmp_r(R_X11, R_X12)
    a.b_cond(CC_HS, mix)
    a.ldp_x(R_X13, R_X14, R_X9, 16)
    a.ldr_x_idx(R_X17, R_X13, R_X11)
    a.cmp_r(R_X17, R_X1)
    a.b_cond(CC_NE, mix)
    a.ldr_x_idx(R_X16, R_X14, R_X11)
    a.b(unbox)
    if !integer
      a.bind(short_key)
      a.cmn_i(R_X10, 7)
      a.b_cond(CC_NE, hash_slow)
      a.ubfx_x(R_X11, R_X1, 1, 3)
      a.cmp_i(R_X11, 5)
      a.b_cond(CC_HI, hash_slow)


    # w_rt_hash_value_fast uses SplitMix64 on the entire tagged word.
    strategy = integer_probe()
    constants = nil
    a.bind(mix)
    if strategy == :m3
      constants = a.new_label()
      a.adr(R_X12, constants)
      a.ldp_x(R_X12, R_X16, R_X12)
    a.eor_r(R_X11, R_X1, R_X1, 30, 1)
    a.mov_imm64(R_X12, -4658895280553007687) if constants == nil
    a.mul_x(R_X11, R_X11, R_X12)
    a.eor_r(R_X11, R_X11, R_X11, 27, 1)
    a.mov_imm64(R_X16, -7723592293110705685) if constants == nil
    a.mul_x(R_X11, R_X11, R_X16)
    a.eor_r(R_X11, R_X11, R_X11, 31, 1)
    a.ldr_w(R_X12, R_X9, 4)
    a.ldp_x(R_X13, R_X14, R_X9, 16)
    a.ldr_x(R_X15, R_X9, 32)
    # Group probe for integer-only tables. Match the high seven hash
    # bits OR an empty slot. SHRN packs four bits per candidate. Check
    # the full key at the first candidate and continue linearly on a
    # fingerprint collision. CTZ(0) = 64 skips a whole group.
    if strategy != :scalar
      a.add_r(R_X17, R_X15, R_X12, 2)
    a.sub_i(R_X12, R_X12, 1)
    if strategy == :scalar
      a.b(probe)
    else
      a.ldrb(R_X16, R_X9, 8)
      a.tbz(R_X16, 3, probe)
      if !integer
        a.cmn_i(R_X10, 6)
        a.b_cond(CC_NE, probe)
      a.lsr_xi(R_X16, R_X11, 57)
      a.and_r(R_X11, R_X11, R_X12)
      a.add_r(R_X9, R_X17, R_X11)
      a.ldr_q(R_D0, R_X9)
      a.dup_16b_g(R_D1, R_X16)
      a.cmeq_16b(R_D2, R_D2, R_D2)
      a.cmeq_16b(R_D1, R_D0, R_D1)
      a.cmeq_16b(R_D2, R_D0, R_D2)
      a.orr_16b(R_D1, R_D1, R_D2)
      a.shrn_8b_8h(R_D1, R_D1, 4)
      a.fmov_x_d(R_X16, R_D1)
      if @has_cssc
        a.ctz_x(R_X16, R_X16)
      else
        a.rbit_x(R_X16, R_X16)
        a.clz_x(R_X16, R_X16)
      a.add_r(R_X11, R_X11, R_X16, 2, 1)
      # A group with no match or empty continues at the next slot.
      # Otherwise the candidate is occupied or empty (never deleted).
      # Use a safe in-bounds index for misses and select tagged zero
      # without a hard-to-predict hit/miss branch. Full keys still decide
      # fingerprint collisions. The scalar path handles tombstones.
      a.tbnz(R_X16, 6, probe)
      a.and_r(R_X11, R_X11, R_X12)
      a.ldrsw_idx(R_X16, R_X15, R_X11)
      a.cmp_i(R_X16, 0)
      # -1 is the empty sentinel. XOR with the sign mask maps it to
      # zero without a flags dependency, preserving every valid index.
      a.eor_r(R_X9, R_X16, R_X16, 63, 2)
      a.ldr_x_idx(R_X17, R_X13, R_X9)
      a.ldr_x_idx(R_X9, R_X14, R_X9)
      a.movz_x(R_X16, 0xFFFA, 3)
      a.csel_x(R_X16, R_X9, R_X16, CC_GE)
      a.ccmp_xr(R_X17, R_X1, 4, CC_GE)
      a.b_cond(CC_NE, advance)
    a.bind(unbox)
    a.asr_xi(R_X17, R_X16, 48)
    a.cmn_i(R_X17, 6)
    a.b_cond(CC_NE, slow)
    a.sbfx_x(R_X0, R_X16, 0, 48)
    a.b(done)

    if constants != nil
      # Reached only by PC-relative data loads. The preceding branch
      # skips both literals, including on a dense ordinal hit.
      a.bind(constants)
      a.buf.put_u64_le(-4658895280553007687)
      a.buf.put_u64_le(-7723592293110705685)
    a.bind(probe)
    a.and_r(R_X11, R_X11, R_X12)
    a.ldrsw_idx(R_X16, R_X15, R_X11)
    a.tbnz(R_X16, 63, vacant)
    a.ldr_x_idx(R_X17, R_X13, R_X16)
    a.cmp_r(R_X17, R_X1)
    a.b_cond(CC_NE, mismatch)
    a.ldr_x_idx(R_X16, R_X14, R_X16)
    a.b(unbox)

    # An empty slot terminates a search with nil (w_to_i64(nil) == 0).
    # A deleted slot continues the probe, wrapping through the capacity mask.
    a.bind(vacant)
    a.cmn_i(R_X16, 1)
    a.b_cond(CC_NE, advance)
    a.movz_x(R_X0, 0)
    a.b(done)

    # A bitwise mismatch proves inequality for two immediate integers
    # or two inline strings/symbols (w_rt_hash_key_eq). Any other pair
    # can require runtime equality, so restart before skipping that key.
    a.bind(mismatch)
    a.asr_xi(R_X16, R_X17, 48)
    if integer
      a.cmn_i(R_X16, 6)
      a.b_cond(CC_NE, hash_slow)
    else
      a.cmp_r(R_X16, R_X10)
      a.b_cond(CC_NE, hash_slow)
      a.cmn_i(R_X10, 6)
      a.b_cond(CC_EQ, advance)
      a.ubfx_x(R_X16, R_X17, 1, 3)
      a.cmp_i(R_X16, 5)
      a.b_cond(CC_HI, hash_slow)
    a.bind(advance)
    a.add_i(R_X11, R_X11, 1)
    a.b(probe)
    if hash_slow != slow
      # Once the receiver is known, avoid dispatching through both
      # w_index_raw_i64 and w_fast_idx_get again for long string keys.
      a.bind(hash_slow)
      a.bl_sym(@is_macho ? "___hash_get_slow" : "__hash_get_slow")
      a.asr_xi(R_X10, R_X0, 48)
      a.cmn_i(R_X10, 6)
      convert = a.new_label()
      a.b_cond(CC_NE, convert)
      a.sbfx_x(R_X0, R_X0, 0, 48)
      a.b(done)
      a.bind(convert)
      a.bl_sym(@is_macho ? "_w_to_i64" : "w_to_i64")
      a.b(done)
    a.bind(array)
    emit_boxed_index(slow, R_X1, slow, nil, R_X16)
    a.b(unbox)
    a.bind(slow)
    a.bl_sym(sym)
    a.bind(done)

  # w_div on two finite doubles with a nonzero divisor cannot
  # produce NaN. Preserve signed zero and perform the actual division.
  -> try_float_div?(value, sym)
    bits = ll_wrap_i64(value - 0x0001_0000_0000_0000)
    magnitude = bits & 0x7FFF_FFFF_FFFF_FFFF
    return false if magnitude == 0 || magnitude >= 0x7FF0_0000_0000_0000
    a = @a
    slow = a.new_label()
    done = a.new_label()
    a.movz_x(R_X9, 1, 3)
    a.sub_r(R_X10, R_X0, R_X9)
    # All non-double tags also have an all-ones unboxed exponent.
    a.ubfx_x(R_X11, R_X10, 52, 11)
    a.cmp_i(R_X11, 2047)
    a.b_cond(CC_EQ, slow)
    a.sub_r(R_X11, R_X1, R_X9)
    a.fmov_d_x(R_D0, R_X10)
    a.fmov_d_x(R_D1, R_X11)
    a.fdiv_d(R_D0, R_D0, R_D1)
    a.fmov_x_d(R_X10, R_D0)
    a.add_r(R_X0, R_X10, R_X9)
    a.b(done)
    a.bind(slow)
    a.bl_sym(sym)
    a.bind(done)
    true

  # Compact lowering of __cinder_loop_idx_set. Unsigned bounds reject
  # negative indices. On every miss x0..x3 still hold the original call.
  -> emit_array_store(sym)
    a = @a
    slow = a.new_label()
    boxed = a.new_label()
    wide = a.new_label()
    result = a.new_label()
    done = a.new_label()
    a.asr_xi(R_X9, R_X0, 48)
    a.asr_xi(R_X10, R_X1, 48)
    a.cmn_i(R_X9, 12)
    a.b_cond(CC_NE, slow)
    a.cmn_i(R_X10, 6)
    a.b_cond(CC_NE, slow)
    a.and_x_ptr48(R_X9, R_X0)
    a.and_xi(R_X10, R_X1, 0xFFFF_FFFF_FFFF)
    a.ldrb(R_X11, R_X9)
    a.ldr_w(R_X12, R_X9, 8)
    a.tbnz(R_X11, 5, slow)
    a.cmp_r(R_X10, R_X12)
    a.b_cond(CC_HS, slow)
    a.ldrb(R_X11, R_X9, 1)
    a.ldrsw(R_X12, R_X9, 4)
    a.ldr_x(R_X13, R_X9, 16)
    a.add_r(R_X10, R_X10, R_X12)
    a.cmp_i(R_X11, 65)
    a.b_cond(CC_EQ, boxed)
    a.movz_x(R_X12, 1, 3)
    a.sub_r(R_X12, R_X2, R_X12)
    a.movz_x(R_X14, 0xFFF0, 3)
    a.cmp_r(R_X12, R_X14)
    a.b_cond(CC_HI, slow)
    a.cmp_i(R_X11, 192)
    a.b_cond(CC_EQ, wide)
    a.cmp_i(R_X11, 224)
    a.b_cond(CC_NE, slow)
    a.fmov_d_x(R_D0, R_X12)
    a.fcvt_s_d(R_D0, R_D0)
    a.str_s_idx(R_D0, R_X13, R_X10)
    a.b(result)
    a.bind(wide)
    a.str_x_idx(R_X12, R_X13, R_X10)
    a.b(result)
    a.bind(boxed)
    a.str_x_idx(R_X2, R_X13, R_X10)
    a.bind(result)
    a.mov_r(R_X0, R_X2)
    a.b(done)
    a.bind(slow)
    a.bl_sym(sym)
    a.bind(done)

  # Integer#to_f uses type-class lookup, which does not populate an
  # instance cache. Probe the live registration on an empty cache.
  # Never assume the method is the default implementation. Replaced
  # methods, superclass lookup, overloads and collisions must still work.
  -> emit_integer_to_f(cache, fallback)
    a = @a
    a.asr_xi(R_X9, R_X0, 48)
    a.cmn_i(R_X9, 6)
    a.b_cond(CC_NE, fallback)
    a.cbz_x(cache, fallback)
    a.ldar(R_X9, cache, 64)
    a.cbnz_x(R_X9, fallback)
    # Keep all three arguments intact across the runtime accessors.
    sym = @is_macho ? "_" : ""
    a.stp_pre(R_X0, R_X1, R_SP, -32)
    a.str_x(R_X2, R_SP, 16)
    a.bl_sym(sym + "__rt_state_slot_addr")
    a.ldr_x(R_X9, R_X0)
    a.str_x(R_X9, R_SP, 24)
    a.bl_sym(sym + "__rt_class_table_addr")
    a.mov_r(R_X10, R_X0)
    a.ldp_x(R_X2, R_X9, R_SP, 16)
    a.ldp_post(R_X0, R_X1, R_SP, 32)
    # WRtCoreState.type_class_ptr holds class ID plus one at key 0xFA.
    a.cbz_x(R_X9, fallback)
    a.ldr_x(R_X9, R_X9, 176)
    a.cbz_x(R_X9, fallback)
    a.ldrh(R_X9, R_X9, 0xFA * 2)
    a.cbz_x(R_X9, fallback)
    a.sub_i(R_X9, R_X9, 1)
    a.ldr_x_idx(R_X9, R_X10, R_X9)
    a.cbz_x(R_X9, fallback)
    # WClassView.methods and method_capacity. The low 31 bits of
    # __splitmix64(:to_f) = 0x8D69_CB9E_EC07_E921 choose the first
    # 40-byte WMethodView slot. A collision falls back to full lookup.
    a.ldr_x(R_X10, R_X9, 24)
    a.ldr_w(R_X11, R_X9, 36)
    a.cbz_x(R_X10, fallback)
    a.cbz_x(R_X11, fallback)
    a.sub_i(R_X11, R_X11, 1)
    a.mov_imm64(R_X12, 0x6C07_E921)
    a.and_r(R_X12, R_X12, R_X11)
    a.orr_xi(R_X13, R_X1, 1)
    a.add_r(R_X12, R_X12, R_X12, 2)
    a.add_r(R_X12, R_X10, R_X12, 3)
    a.ldr_x(R_X14, R_X12)
    a.cmp_r(R_X14, R_X13)
    a.b_cond(CC_NE, fallback)
    a.ldr_w(R_X14, R_X12, 24)
    a.cmp_i(R_X14, 1)
    a.b_cond(CC_NE, fallback)
    a.ldr_x(R_X16, R_X12, 16)
    a.cbz_x(R_X16, fallback)
    a.blr(R_X16)

  # Match the single and paired probes in core/runtime/objects.w.
  # Subtracting the instance tag yields an aligned, nonzero pointer
  # exactly when the low nibble was 4 and the receiver was >= 16.
  -> emit_cached_method(cache, arity, fallback, paired, direct_hit = false)
    a = @a
    a.sub_i(R_X9, R_X0, 4)
    # A bad tag forces Z, otherwise test the untagged pointer for zero.
    a.tst_imm_x(R_X9, a64_encode_bitmask_imm((0xFFFF_0000_0000_000F ## i64), 64))
    a.ccmp_xi(R_X9, 0, 4, CC_EQ)
    a.b_cond(CC_EQ, fallback)
    a.cbz_x(cache, fallback) if !direct_hit
    a.ldrh(R_X10, R_X9)
    emit_method_key(cache)
    a.orr_xi(R_X10, R_X10, 4294967296)
    a.cmp_r(R_X11, R_X10)
    primary = nil
    offset = 0
    if paired
      # The primary call returns directly to the continuation. Separate
      # indirect calls let the predictor learn one target per way.
      primary = a.new_label()
      a.b_cond(CC_EQ, primary)
      # A second way is at a fixed byte displacement. Use the same
      # acquire semantics for both key reads and both payload fields.
      if @opt_cfg.cpu().has?("rcpc-immo") && @opt_cfg.cpu().has?("rcpc")
        offset = 24
        a.ldapur(R_X11, cache, 64, offset)
      else
        a.add_i(R_X14, cache, 24)
        cache = R_X14
        emit_method_key(cache)
      a.cmp_r(R_X11, R_X10)
    a.b_cond(CC_NE, fallback)
    emit_method_hit(cache, arity, fallback, direct_hit, offset)
    primary

  -> emit_method_hit(cache, arity, fallback, direct_hit, offset = 0)
    a = @a
    # Recheck the publication key after acquiring both payload fields.
    if @opt_cfg.cpu().has?("rcpc-immo") && @opt_cfg.cpu().has?("rcpc")
      a.ldapur(R_X12, cache, 32, offset + 8)
      a.ldapur(R_X16, cache, 64, offset + 16)
    else
      a.add_i(R_X12, cache, 8)
      a.add_i(R_X13, cache, 16)
      a.ldar(R_X12, R_X12, 32)
      a.ldar(R_X16, R_X13, 64)
    if offset == 0
      emit_method_key(cache)
    else
      a.ldapur(R_X11, cache, 64, offset)
    a.cbz_x(R_X16, fallback)
    a.cmp_r(R_X11, R_X10)
    a.ccmp_xi(R_X12, arity, 0, CC_EQ)
    a.b_cond(CC_NE, fallback)
    a.mov_r(R_X1, R_X2) if arity >= 1 && !direct_hit
    a.mov_r(R_X2, R_X3) if arity >= 2
    a.mov_r(R_X3, R_X4) if arity >= 3
    a.blr(R_X16)

  -> emit_method_key(cache)
    if @opt_cfg.cpu().has?("rcpc")
      @a.ldapr_x(R_X11, cache)
    else
      @a.ldar(R_X11, cache, 64)

  # A short string becomes its symbol by setting bit zero in w_str_to_sym.
  -> array_reader?(value)
    name = ll_wrap_i64(value | 1)
    name == (0xFFF9_0000_0005_D5B5 ## i64) || name == (0xFFF9_0000_0746_5677 ## i64)

  # w_fast_idx_get for a boxed array with a nonnegative small integer
  # index. Unsigned bounds reject negative 48-bit indices. Packed arrays,
  # hashes, bodies and other receivers use the full runtime operation.
  -> emit_boxed_index(fallback, key, other, cache, dst = R_X0)
    a = @a
    a.asr_xi(R_X9, R_X0, 48)
    a.asr_xi(R_X10, key, 48)
    a.cmn_i(R_X9, 12)
    a.b_cond(CC_NE, other)
    if cache != nil
      a.cbz_x(cache, fallback)
      a.ldar(R_X11, cache, 64)
      a.cbnz_x(R_X11, fallback)
    a.cmn_i(R_X10, 6)
    a.b_cond(CC_NE, fallback)
    a.and_xi(R_X9, R_X0, 0x0000_FFFF_FFFF_FFF0)
    a.and_xi(R_X10, key, 0xFFFF_FFFF_FFFF)
    a.ldr_w(R_X11, R_X9, 8)
    a.ldrb(R_X12, R_X9, 1)
    a.cmp_r(R_X10, R_X11)
    a.b_cond(CC_HS, fallback)
    a.cmp_i(R_X12, 65)
    a.b_cond(CC_NE, fallback)
    a.ldrsw(R_X11, R_X9, 4)
    a.ldr_x(R_X12, R_X9, 16)
    a.add_r(R_X10, R_X10, R_X11)
    a.ldr_x_idx(dst, R_X12, R_X10)

  # The four arguments have already been staged. Leave them untouched
  # until the range, receiver and available space (including NUL) pass.
  -> try_literal_fill?(ins, sym)
    return false if !@do_simd || !@is_macho || @opt_cfg.opt_level < 3 || @opt_cfg.tuning().chip != "apple-m3-max"
    args = ins.extra
    return false if ins.ty != LLTY_I64 || ins.ty2 >= 0 || args == nil || args.size() != 4
    return false if args[0][0] != LLTY_I64 || args[2][0] != LLTY_I64 || args[3][0] != LLTY_I64
    bytes = ll_literal_bytes(@mod_info, args[1])
    return false if bytes == nil || bytes.size() != 1 || bytes[0] >= 128
    a = @a
    slow = a.new_label()
    body = a.new_label()
    store = a.new_label()
    tail_small = a.new_label()
    tail = a.new_label()
    done = a.new_label()
    a.cmp_r(R_X3, R_X2)
    a.b_cond(CC_LE, slow)
    a.sub_r(R_X9, R_X3, R_X2)
    a.cmp_i(R_X9, 64)
    a.b_cond(CC_LO, slow)
    # Leave large fills to the platform's streaming memset.
    a.cmp_i(R_X9, 16, 1)
    a.b_cond(CC_HI, slow)
    a.and_xi(R_X10, R_X0, 0xFFFF_0000_0000_000F)
    a.cmp_i(R_X10, 11)
    a.b_cond(CC_NE, slow)
    a.and_xi(R_X10, R_X0, -16)
    a.ldp_x(R_X11, R_X12, R_X10, 16)
    a.cmp_r(R_X12, R_X11)
    a.b_cond(CC_LS, slow)
    a.sub_r(R_X12, R_X12, R_X11)
    a.cmp_r(R_X9, R_X12)
    a.b_cond(CC_HS, slow)
    a.ldr_x(R_X12, R_X10, 8)
    a.add_r(R_X12, R_X12, R_X11)
    a.add_r(R_X11, R_X11, R_X9)
    a.add_r(R_X9, R_X12, R_X9)
    a.movz_x(R_X16, bytes[0])
    a.dup_16b_g(R_D16, R_X16)
    # Run full 128-byte iterations. Cover the remaining 1..127 bytes
    # with an optional 64-byte prefix and a final store at end-64.
    # The guard above ensures any overlap is within the new bytes.
    a.sub_i(R_X16, R_X9, 64)
    a.sub_i(R_X17, R_X9, 128)
    a.cmp_r(R_X12, R_X17)
    a.b_cond(CC_HI, tail_small)
    a.bind(body)
    a.stp_q(R_D16, R_D16, R_X12)
    a.stp_q(R_D16, R_D16, R_X12, 32)
    a.stp_q(R_D16, R_D16, R_X12, 64)
    a.stp_q(R_D16, R_D16, R_X12, 96)
    a.add_i(R_X12, R_X12, 128)
    a.cmp_r(R_X12, R_X17)
    a.b_cond(CC_LS, body)
    a.cmp_r(R_X12, R_X9)
    a.b_cond(CC_EQ, store)
    a.bind(tail_small)
    a.cmp_r(R_X12, R_X16)
    a.b_cond(CC_HS, tail)
    a.stp_q(R_D16, R_D16, R_X12)
    a.stp_q(R_D16, R_D16, R_X12, 32)
    a.bind(tail)
    a.stp_q(R_D16, R_D16, R_X16)
    a.stp_q(R_D16, R_D16, R_X16, 32)
    a.bind(store)
    a.strb(R_XZR, R_X9)
    a.str_x(R_X11, R_X10, 16)
    a.movz_x(R_X0, 1)
    a.b(done)
    a.bind(slow)
    a.bl_sym(sym)
    a.bind(done)
    true

  # Delay materializing the boxed literal in x1 until the growth path.
  # An immediate string needs no slab. Require the runtime import so a
  # local definition with the same name keeps its own semantics.
  -> append_literal_bytes(ins)
    args = ins.extra
    return nil if ins.ty != LLTY_I64 || args.size() != 2 || args[0][0] != LLTY_I64
    return nil if @mod_info.sym_kind[ins.v0] != LLSYM_EXT_FN
    bytes = ll_literal_bytes(@mod_info, args[1])
    bytes != nil && bytes.size() <= 61 ? bytes : nil

  -> append_literal_word(ins, n)
    (ins.extra[1][2] >> 4) & ((1 << (8 * (n < 4 ? n : 4))) - 1)

  # WStrBufView in strings.w has flags at 0, data at 8, size at 16 and
  # capacity at 24. Leave the buffer in x0 on every path.
  -> emit_append_literal(ins, bytes, sym)
    args = ins.extra
    return nil if bytes.size() == 0
    n = bytes.size()
    a = @a
    grow = a.new_label()
    done = a.new_label()
    state = @call_region != nil ? @call_region.append_state : nil
    size = state == nil ? R_X4 : state[0]
    cap = state == nil ? R_X5 : state[1]
    a.and_xi(R_X2, R_X0, -16)
    a.ldr_x(R_X3, R_X2, 8)
    if state == nil
      a.ldr_x(size, R_X2, 16)
      a.ldr_x(cap, R_X2, 24)
    a.add_r(R_X3, R_X3, size)
    a.add_i(size, size, n)
    a.cmp_r(size, cap)
    a.b_cond(CC_HS, grow)
    a.str_x(size, R_X2, 16)
    if n >= 6
      src = ((args[1][2] >> 4) & 0xFFFFFF) * 32 + 2
      a.addr_sym_local(R_X5, "__static_slab", src)
    # Overlap the final chunk with the preceding copy to avoid
    # reading or writing a single byte past the end of the literal.
    if n >= 16
      i = 0
      while i < n
        offset = i + 16 <= n ? i : n - 16
        a.ldur_q(R_D0, R_X5, offset)
        a.stur_q(R_D0, R_X3, offset)
        i += 16
    elsif n >= 8
      a.ldr_x(R_X7, R_X5)
      a.str_x(R_X7, R_X3)
      if n > 8
        a.ldr_x(R_X7, R_X5, n - 8)
        a.str_x(R_X7, R_X3, n - 8)
    elsif n >= 6
      a.ldr_w(R_X7, R_X5)
      a.str_w(R_X7, R_X3)
      a.ldr_w(R_X7, R_X5, n - 4)
      a.str_w(R_X7, R_X3, n - 4)
    else
      # Pack the terminator into the final store for odd lengths. Never
      # spill an eight-byte word past the available capacity for an SSO.
      data_reg = reg_op64(R_X7, LLOP_IMM, append_literal_word(ins, n))
      if n <= 2
        a.strh(data_reg, R_X3)
      else
        a.str_w(data_reg, R_X3)
      if n == 5
        a.mov_imm64(R_X7, bytes[4])
        a.strh(R_X7, R_X3, 4)
    a.strb(R_XZR, R_X3, n) if n >= 6 || n == 2 || n == 4
    i = 0
    while i < n && bytes[i] < 128
      i += 1
    if i < n
      a.ldrb(R_X7, R_X2)
      a.and_xi(R_X7, R_X7, -65)
      a.strb(R_X7, R_X2)
    if state != nil
      @call_region.append_misses.push([grow, done, args[1][2], sym])
    else
      a.b(done)
      a.bind(grow)
      a.mov_imm64(R_X1, args[1][2])
      a.bl_sym(sym)
    a.bind(done)
    nil

  # Verify the final CFG again after inlining and all other passes.
  # No hidden calls or stack arguments may overwrite the link register
  # or the caller's frame. Keep runtime substitutions on the usual path.
  # Integer loops and joins need no stack when every call is a terminal
  # jump. Include an inlined callee returning through a shared PHI. A
  # normal call, even in a cold block, would destroy LR and the leaf slots.
  -> scalar_join_leaf?
    @leaf_address_scratch_free = true
    return false if @fn_ir.ret_ty != LLTY_I64 || @fn_ir.val_uses == nil
    @fn_ir.blocks.each ->(blk)
      blk.phis.each ->(ph)
        return false if ph.ty != LLTY_I64 && ph.ty != LLTY_PTR
        ph.extra.each ->(arg)
          return false if arg[1] != LLOP_VAL && arg[1] != LLOP_IMM
      ops = blk.insts
      ops.each ->(ins)
        if ins.op != :call
          # Indexed array kernels allocate the argument bank locally.
          # Leave those loops eligible for the existing vector plans.
          return false if !(ins.op in (:br :cond_br :unreachable :ret :add :sub :mul :umulh :shl :ashr :lshr :and :or :xor :icmp :select :trunc :sext :zext :load))
          return false if ins.op == :load && (ins.pred == :array_header || ins.pred == :array_data)
          if ins.k0 == LLOP_SYM || ins.k1 == LLOP_SYM || ins.k2 == LLOP_SYM || (ins.op == :load && (ins.v2 != 0 || ins.guarded_access?()))
            @leaf_address_scratch_free = false
          next
        return false if ins.k0 != LLOP_SYM || ins.ty2 >= 0 || ins.ty != LLTY_I64 || ins.dst < 0
        return false if @mod_info.native_calls != nil && @mod_info.native_calls[ins.v0] != nil
        return false if @has_fp8 && ll_fp8_converter_kind(@mod_info.sym_list[ins.v0]) != 0
        return false if ins.extra == nil || ins.extra.size() > 5
        ins.extra.each ->(arg)
          return false if arg[0] != LLTY_I64 && arg[0] != LLTY_PTR
          return false if arg[1] != LLOP_VAL && arg[1] != LLOP_IMM
        n = ops.size()
        return false if n < 2 || ops[n - 2] != ins || @fn_ir.val_uses[ins.dst] != 1
        term = ops[n - 1]
        if term.op == :ret
          return false if term.k0 != LLOP_VAL || term.v0 != ins.dst
        elsif term.op == :br
          arg = phi_return_input(blk.id, @fn_ir.blocks[term.v0])
          return false if arg == nil || arg[1] != LLOP_VAL || arg[2] != ins.dst
        else
          return false
    true

  -> tail_dispatch?
    return false if !ll_tail_dispatch?(@fn_ir)
    @fn_ir.blocks.each ->(blk)
      # A single scalar PHI is copied directly. Exclude loop headers
      # and any edge that could need a stack staging area.
      blk.phis.each ->(phi)
        return false if phi.ty != LLTY_I64 && phi.ty != LLTY_PTR
        phi.extra.each ->(edge)
          return false if edge[0] >= blk.id || (edge[1] != LLOP_VAL && edge[1] != LLOP_IMM)
      blk.insts.each ->(ins)
        return false if ins.op == :intrinsic || ins.op == :frem || ins.op == :call_asm
        if ins.op == :call
          return false if @mod_info.native_calls != nil && @mod_info.native_calls[ins.v0] != nil
          return false if @has_fp8 && ll_fp8_converter_kind(@mod_info.sym_list[ins.v0]) != 0
    true

  # Stage a destination only if a later argument needs its original
  # value. x9..x11 and x16..x17 are outside the leaf register pool.
  -> emit_tail_dispatch(ins)
    args = ins.extra
    deferred = []
    i = 0
    while i < args.size()
      arg = args[i]
      rd = i
      j = i + 1
      while j < args.size()
        if args[j][1] == LLOP_VAL && @slot_reg_g[@fn_ir.val_slot[args[j][2]]] == i
          rd = i < 3 ? R_X9 + i : R_X16 + i - 3
          deferred.push([i, rd])
          break
        j += 1
      load_op64(rd, arg[1], arg[2], arg[0])
      i += 1
    deferred.each ->(move)
      @a.mov_r(move[0], move[1])
    sym = @mod_info.sym_list[ins.v0]
    @a.b_sym(@is_macho ? ("_" + sym) : sym)

  # A fixed list of up to eight integer or pointer operands already
  # has the right register indices. Other calls need ABI classification.
  -> direct_gpr_args?(ins)
    args = ins.extra
    return false if ins.ty2 >= 0 || args.size() > 8
    i = 0
    while i < args.size()
      ty = args[i][0]
      return false if ty != LLTY_I64 && ty != LLTY_PTR && ty != LLTY_I32
      i += 1
    true

  # x0 or v0 is both the scalar return register and the first argument
  # of its class. Keep it live only across this instruction boundary.
  -> forward_scalar?(producer, user)
    # A tail jump still needs all original argument homes for its shuffle.
    return false if @tail_leaf && user.op == :call
    return false if user.op != :call && user.op != :ret
    ty = producer.ty
    return false if ty != LLTY_I64 && ty != LLTY_PTR && ty != LLTY_F64 && ty != LLTY_F32
    return false if @fn_ir.val_uses[producer.dst] != 1
    if user.op == :ret
      return user.ty == ty && user.k0 == LLOP_VAL && user.v0 == producer.dst
    return false if user.k0 != LLOP_SYM || user.ty2 >= 0 || user.extra.size() == 0
    arg = user.extra[0]
    return false if arg[0] != ty || arg[1] != LLOP_VAL || arg[2] != producer.dst
    if user.extra.size() > 1
      # Staging the other operands must not call a TLS resolver or
      # otherwise overwrite X0. Stack, FP and variadic calls stay general.
      return false if !direct_gpr_args?(user)
      i = 1
      while i < user.extra.size()
        return false if user.extra[i][1] == LLOP_SYM
        i += 1
    !@has_fp8 || ll_fp8_converter_kind(@mod_info.sym_list[user.v0]) == 0

  # All predecessors unconditionally transfer a single scalar to a
  # first-argument PHI. x0 is free on each edge and already holds any
  # call result. Do not change the color of the PHI's other slot users.
  -> call_input_phi?(join)
    return false if join.phis.size() != 1 || join.insts.empty?()
    phi = join.phis[0]
    return false if phi.ty != LLTY_I64 && phi.ty != LLTY_PTR
    user = join.insts[0]
    return false if user.op != :call || !forward_scalar?(phi, user)
    native = @mod_info.native_calls
    return false if native != nil && native[user.v0] != nil
    name = @mod_info.sym_list[user.v0]
    return false if name == "w_strbuf_append" || name == "w_puts"
    from_call = false
    i = 0
    while i < phi.extra.size()
      arg = phi.extra[i]
      pred = @fn_ir.blocks[arg[0]]
      return false if pred.insts.empty?() || pred.insts.last().op != :br || pred.insts.last().v0 != join.id
      return false if arg[1] != LLOP_VAL && arg[1] != LLOP_IMM
      n = pred.insts.size()
      if n > 1 && arg[1] == LLOP_VAL
        producer = pred.insts[n - 2]
        if producer.op == :call && producer.dst == arg[2] && @fn_ir.val_uses[producer.dst] == 1
          from_call = true
      i += 1
    from_call

  # The ABI result already occupies x0. Keep it there through a
  # private low payload and a replacement high halfword, including a
  # constant XOR before the mask. No other uses may need the old bits.
  -> return_tagged_call?(call, ops, i)
    return false if call.ty != LLTY_I64 || @fn_ir.val_uses == nil || @fn_ir.val_uses[call.dst] != 1 || @call_region != nil
    left = ops.size() - i
    return false if left != 3 && left != 4
    value = call.dst
    if left == 4
      flip = ops[i]
      return false if flip.op != :xor || flip.ty != LLTY_I64 || flip.k0 != LLOP_VAL || flip.v0 != value || flip.k1 != LLOP_IMM || @fn_ir.val_uses[flip.dst] != 1
      value = flip.dst
      i += 1
    mask = ops[i]
    pack = ops[i + 1]
    term = ops[i + 2]
    return false if mask.op != :and || mask.ty != LLTY_I64 || mask.k0 != LLOP_VAL || mask.v0 != value || mask.k1 != LLOP_IMM || mask.v1 != 0xFFFF_FFFF_FFFF
    return false if pack.op != :or || pack.ty != LLTY_I64 || pack.k0 != LLOP_VAL || pack.v0 != mask.dst || pack.k1 != LLOP_IMM || (pack.v1 & mask.v1) != 0
    return false if @fn_ir.val_uses[mask.dst] != 1 || @fn_ir.val_uses[pack.dst] != 1
    if term.op == :br
      exit_block = @fn_ir.blocks[term.v0]
      return false if !exit_block.phis.empty?() || !forwards_return?(exit_block, pack.dst)
    elsif term.op != :ret || term.k0 != LLOP_VAL || term.v0 != pack.dst
      return false
    @a.eor_xi(R_X0, R_X0, flip.v1) if left == 4
    @a.movk_x(R_X0, (pack.v1 >> 48) & 65535, 3)
    if !@omit_frame && @body_frame_bytes == 0 && !@has_inline_asm
      @a.ldp_post(R_FP, R_LR, R_SP, 16)
      @a.ret()
    else
      emit_return()
    true

  # A fused producer may be consumed while visiting an earlier instruction.
  # Reserve X0 only for its final write, never for the whole shared slot.
  -> immediate_return_id(bid, insts)
    n = insts.size()
    return -1 if n < 2 || @fn_ir.val_uses == nil
    ret = insts[n - 1]
    return -1 if ret.op != :ret && ret.op != :br
    producer = insts[n - 2]
    value = producer.dst
    return -1 if value < 0 || @fn_ir.val_uses[value] != 1
    if ret.op == :br
      # The final write can target x0 even when a shared exit
      # separates the producer from the return instruction.
      return -1 if producer.ty != LLTY_I64
      arg = phi_return_input(bid, @fn_ir.blocks[ret.v0])
      return -1 if arg == nil || arg[1] != LLOP_VAL || arg[2] != value
    elsif ret.k0 != LLOP_VAL || ret.v0 != value || (ret.ty != LLTY_I32 && ret.ty != LLTY_I64)
      return -1
    op = producer.op
    return value if op == :zext && producer.ty2 == LLTY_I1 && producer.ty == LLTY_I64
    return value if op == :add || op == :sub || op == :mul || op == :and || op == :or || op == :xor
    return value if op == :shl || op == :lshr || op == :ashr || op == :select || op == :fptosi || op == :fptoui
    return value if op == :intrinsic && (producer.pred == "fshl.i32" || producer.pred == "fshr.i32" || producer.pred == "fshl.i64" || producer.pred == "fshr.i64")
    -1

  # A variable shift on A64 uses the low six bits. A clear bit
  # rejects the key. A set bit still needs the full comparisons,
  # since negative and out-of-range keys can alias a case.
  -> sparse_switch_mask(ins)
    cases = ins.extra
    return nil if ins.ty != LLTY_I64 || cases.size() < 4 || cases.size() > 12
    low = 64
    high = 0
    mask = 0 ## u64
    cases.each ->(entry)
      v = entry[0]
      return nil if v < 0 || v > 63
      low = v if v < low
      high = v if v > high
      mask = mask | ((1 ## u64) << v)
    return nil if high - low + 1 < 4 * cases.size()
    mask ## i64

  # A short sorted switch can reuse the midpoint comparison for both
  # equality and partition. Unsigned comparison sends negative inputs
  # to the upper half, where they miss every nonnegative key.
  -> try_split_switch?(bid, ins, key)
    cases = ins.extra
    n = cases.size()
    return false if ins.ty != LLTY_I64 || n < 5 || n > 7 || @fn_ir.blocks.size() >= 2000
    prev = -1
    cases.each ->(arm)
      return false if arm[0] <= prev || arm[0] > 4095
      prev = arm[0]
    mid = n >> 1
    upper = @a.new_label()
    miss = branch_target_label(bid, ins.v1)
    @a.cmp_i(key, cases[mid][0])
    @a.b_cond(CC_HI, upper)
    @a.b_cond(CC_EQ, branch_target_label(bid, cases[mid][1]))
    i = 0
    while i < n
      if i == mid
        @a.b(miss)
        @a.bind(upper)
      else
        @a.cmp_i(key, cases[i][0])
        @a.b_cond(CC_EQ, branch_target_label(bid, cases[i][1]))
      i += 1
    @a.b(miss)
    true

  # An entry is already one branch wide. If the ABI registers match,
  # use the worker relocation directly instead of a branch to a branch.
  -> table_tail?(target)
    block = @fn_ir.blocks[target]
    return false if !block.phis.empty?() || block.insts.size() != 2
    call = block.insts[0]
    return false if call.op != :call
    i = 0
    while i < call.extra.size()
      arg = call.extra[i]
      return false if arg[1] != LLOP_VAL || @slot_reg_g[@fn_ir.val_slot[arg[2]]] != i
      i += 1
    true

  # For clustered integer keys, dispatch through a bounded sequence of
  # local branches. Each entry goes through the usual PHI edge thunk.
  # Indexing is unsigned after subtraction, so both ends share a guard.
  -> try_branch_table?(bid, ins, key)
    n = ins.extra.size()
    return false if ins.ty != LLTY_I64 || n < 8 || n > 96
    low = 4095
    high = 0
    ins.extra.each ->(entry)
      v = entry[0]
      return false if v < 0 || v > 4095
      low = v if v < low
      high = v if v > high
    span = high - low + 1
    return false if span > 96 || span > 5 * n
    arms = Array.new(span, ins.v1)
    ins.extra.each ->(entry)
      arms[entry[0] - low] = entry[1]
    table = @a.new_label()
    @a.sub_i(R_X10, key, low)
    @a.cmp_i(R_X10, span)
    miss = branch_target_label(bid, ins.v1)
    if @tail_leaf
      @a.b_cond(CC_HS, miss)
      @switch_preds = ll_incoming_counts(@fn_ir.blocks) if @switch_preds == nil
    else
      @a.b_cond_far(CC_HS, miss)
    @a.adr(R_X11, table)
    @a.add_r(R_X11, R_X11, R_X10, 2)
    @a.br(R_X11)
    @a.bind(table)
    arms.each ->(target)
      if @tail_leaf && target != ins.v1 && table_tail?(target)
        name = @mod_info.sym_list[@fn_ir.blocks[target].insts[0].v0]
        @a.b_sym(@is_macho ? ("_" + name) : name)
        if @switch_preds[target] == 1
          @lowered = {} if @lowered == nil
          @lowered[target] = true
      else
        @a.b(branch_target_label(bid, target))
    true

  # Put a sparse loop's miss and backedge in a single straight line.
  # sparse_default_last has already proved that the arms are empty
  # and contiguous. Only subsume them if no other edge enters an arm.
  -> try_sparse_latch?(ins, key, join)
    return false if @call_region != nil || (@lowered != nil && @lowered[join])
    blocks = @fn_ir.blocks
    latch = blocks[join]
    if latch.phis.size() != 1 || latch.insts.empty?() || latch.insts.size() > 16
      return false
    back = latch.insts.last()
    return false if back.op != :br || back.v0 >= ins.v1 || blocks[back.v0].phis.size() > 8
    # Bound the distance to the short test-bit branch. In particular
    # don't move calls, inline assembly or other switches into the gap.
    latch.insts.each ->(op)
      return false unless op.op in (:add :sub :mul :and :or :xor :shl :lshr :ashr :br)
    ph = latch.phis[0]
    return false if ph.ty != LLTY_I64 || ph.extra.size() != ins.extra.size() + 1
    rd = @slot_reg_g[@fn_ir.val_slot[ph.dst]]
    return false if rd == nil || rd == key
    @switch_preds = ll_incoming_counts(blocks) if @switch_preds == nil
    i = ins.v1
    while i < join
      edge = phi_arg(ph, i)
      return false if @switch_preds[i] != 1 || edge == nil || edge[1] != LLOP_IMM
      return false if edge[2] < 0 || edge[2] > 65535
      i += 1
    hit = @a.new_label()
    @a.tbnz(R_X10, 0, hit)
    @a.mov_imm64(rd, phi_arg(ph, ins.v1)[2])
    @sparse_hits = {label: hit, term: ins, key: key, rd: rd, join: join}
    @lowered = {} if @lowered == nil
    i = ins.v1
    while i < join
      @lowered[i] = true
      i += 1
    true

  # On a possible hit, materialize each constant before comparing.
  # The taken edge goes directly to the latch without another jump.
  # A modulo-64 alias must still select the default.
  -> emit_sparse_hits(latch)
    hits = @sparse_hits
    @sparse_hits = nil
    ins = hits[:term]
    ph = latch.phis[0]
    target = @blk_labels[latch.id]
    # M3 prefers separating the first comparison from the latch's
    # branches. Neither the miss nor the hit executes this padding.
    @a.align_bytes(16)
    @a.bind(hits[:label])
    ins.extra.each ->(entry)
      @a.mov_imm64(hits[:rd], phi_arg(ph, entry[1])[2])
      @a.cmp_i(hits[:key], entry[0])
      @a.b_cond(CC_EQ, target)
    @a.mov_imm64(hits[:rd], phi_arg(ph, ins.v1)[2])
    @a.b(target)

  -> emit_block(bid, blk, local_latch = false)
    @return_id = @do_peephole && @call_region == nil ? immediate_return_id(bid, blk.insts) : -1
    @return_ready = false
    forwarded = @call_inputs != nil && @call_inputs[bid] == true
    a = @a
    flag_idx = -1
    pending = nil
    packed = nil
    insts = blk.insts
    return nil if @do_peephole && (insts.size() == 4 || insts.size() == 5) && try_compare_pair?(bid, insts)
    ii = 0
    n = insts.size()
    machine = nil
    plan = @call_inputs != nil
    while ii < n
      ins = insts[ii]
      prepared = false
      if plan && pending == nil && !forwarded
        if machine == nil && (ins.ty == LLTY_I64 || (ins.op == :load && ins.ty == LLTY_PTR)) && ins.dst >= 0 && ins.op != :call && ii + 1 < n
          machine = lla64_machine_region(self, insts, ii, -1, local_latch ? -1 : bid)
        if machine != nil
          machine.encode(a)
          ii = machine.stop
          ins = insts[ii]
          prepared = true
          if machine.exit_op == :ret
            emit_return()
            return nil
          machine = nil
      ii += 1
      op = ins.op

      if pending != nil && ii - 1 == pending.right_at
        packed = pending
        pending = nil
        packed.emit_values()
        ii += 4
        next

      # The low scalar's lifetime protects its register, including
      # the high lane, until a call or other wide clobber.
      if packed != nil
        if ins.clobbers_fp_scratch?()
          packed = nil
        elsif op == :fmul && packed.emit_squares?(ii - 1)
          ii += 2
          next

      if @do_peephole && @opt_cfg.opt_level >= 3 && (op == :gep || op == :load || op == :store) && ii + 1 < n && pending == nil
        count = adjacent_words(insts, ii - 1)
        if count > 0
          ii += count - 1
          next
      if @pair_fp && op == :load && ins.ty == LLTY_F64 && ii + 5 <= n && @fn_ir.val_uses[ins.dst] == 1
        pair = LLA64FPPair.new(self, insts, ii - 1)
        if pair.match?()
          ii += pair.emit(packed) - 1
          next
        if pair.match_values?()
          pending = pair
          next

      if @do_peephole && (op == :add || op == :sub) && ins.ty == LLTY_I64 && ii < n && insts[ii].op == :icmp
        consumed = limb_flags(ins, insts, ii)
        if consumed > 0
          ii += consumed
          next

      if @whole_vecs && (op == :vec || ins.ty == LLTY_V2I64 || op == :extractelement)
        if @do_peephole && @opt_cfg.opt_level >= 3 && (op == :load || op == :store) && ii < n && @opt_cfg.apple_m3_schedule?(@is_macho)
          paired = adjacent_vectors(insts, ii - 1)
          if paired > 0
            ii += paired - 1
            next
        emit_whole_vector(ins)
        next

      if op == :copy
        if ins.ty == LLTY_I128 || ins.ty == LLTY_V2I64 || ins.ty == LLTY_OV64
          load_op128(R_X9, R_X10, ins.k0, ins.v0)
          store_val128(ins.dst, R_X9, R_X10)
        elsif ins.ty == LLTY_F64 || ins.ty == LLTY_F32 || ins.ty == LLTY_F16
          load_op_fp_any(R_D0, ins.k0, ins.v0, ins.ty)
          store_val_f64(ins.dst, R_D0)
        else
          r0 = reg_op64(R_X9, ins.k0, ins.v0, ins.ty)
          commit_dst64(ins.dst, r0)
      elsif op == :umulh
        r0 = reg_op64(R_X9, ins.k0, ins.v0, LLTY_I64)
        r1 = reg_op64(R_X10, ins.k1, ins.v1, LLTY_I64)
        rd = dst_reg64(ins.dst, R_X9)
        a.umulh_x(rd, r0, r1)
        commit_dst64(ins.dst, rd)
      elsif op == :alloca
        rd = dst_reg64(ins.dst, R_X9)
        a.add_sp_imm(rd, R_SP, @local_base + ins.v0, R_X16)
        commit_dst64(ins.dst, rd)
      elsif op == :load
        rbase = reg_op64(R_X10, ins.k0, ins.v0, LLTY_PTR)
        ty = ins.ty
        if ins.ordering == :acquire || ins.ordering == :seq_cst
          a.ldar(R_X9, rbase, ll_atomic_bits(ty))
          if ty == LLTY_F32 || ty == LLTY_F64
            a.fmov_d_x(R_D0, R_X9)
            store_val_f64(ins.dst, R_D0)
          else
            store_val64(ins.dst, R_X9)
        elsif ty > 0 && ty <= LLTY_PTR
          ii += emit_integer_load(ins, insts, ii, rbase, 0, -1, 0) - 1
        elsif ty == LLTY_F64
          rd = dst_reg_fp(ins.dst)
          a.ldr_d(rd, rbase, ins.v2)
          store_val_f64(ins.dst, rd)
        elsif ty == LLTY_F32
          rd = dst_reg_fp(ins.dst)
          a.ldr_s(rd, rbase, ins.v2)
          store_val_f64(ins.dst, rd)
        elsif ty == LLTY_F16
          a.ldr_h_fp(R_D0, rbase, 0)
          store_val_f64(ins.dst, R_D0)
        elsif ty == LLTY_V2I64 && @vec_reg_q[ins.dst] != nil
          a.ldr_q(@vec_reg_q[ins.dst], rbase, 0)
        elsif ty == LLTY_V2I64 && @do_simd && slot_sp_off(ins.dst) <= 65520 && (slot_sp_off(ins.dst) & 15) == 0
          a.ldr_q(3, rbase, 0)
          a.str_q(3, R_SP, slot_sp_off(ins.dst))
        elsif ty == LLTY_I128 && @wide_pairs != nil
          rd = @wide_pairs[ins.dst]
          a.ldp_x(rd, rd + 1, rbase)
        elsif ty == LLTY_I128 || ty == LLTY_V2I64
          a.ldr_x(R_X9, rbase, 0)
          a.ldr_x(R_X11, rbase, 8)
          store_val128(ins.dst, R_X9, R_X11)
        else
          raise "Cinder arm64: unsupported load type " + ty.to_s()
      elsif op == :store
        rbase = reg_op64(R_X10, ins.k1, ins.v1, LLTY_PTR)
        ty = ins.ty
        if ins.ordering == :release || ins.ordering == :seq_cst
          if ty == LLTY_F32 || ty == LLTY_F64
            load_op_fp_any(R_D0, ins.k0, ins.v0, ty)
            a.fmov_x_d(R_X9, R_D0)
          else
            load_op64(R_X9, ins.k0, ins.v0, ty)
          a.stlr(R_X9, rbase, ll_atomic_bits(ty))
        elsif ty == LLTY_I64 || ty == LLTY_PTR
          rv = (ins.k0 == LLOP_IMM && ins.v0 == 0) ? R_XZR : reg_op64(R_X9, ins.k0, ins.v0, ty)
          a.str_x(rv, rbase, 0)
        elsif ty == LLTY_I32
          rv = (ins.k0 == LLOP_IMM && ins.v0 == 0) ? R_XZR : reg_op64(R_X9, ins.k0, ins.v0, LLTY_I64)
          a.str_w(rv, rbase, 0)
        elsif ty == LLTY_I16
          rv = (ins.k0 == LLOP_IMM && ins.v0 == 0) ? R_XZR : reg_op64(R_X9, ins.k0, ins.v0, LLTY_I64)
          a.strh(rv, rbase, 0)
        elsif ty == LLTY_I8
          rv = (ins.k0 == LLOP_IMM && ins.v0 == 0) ? R_XZR : reg_op64(R_X9, ins.k0, ins.v0, LLTY_I64)
          a.strb(rv, rbase, 0)
        elsif ty == LLTY_I1
          rv = (ins.k0 == LLOP_IMM && ins.v0 == 0) ? R_XZR : reg_op64(R_X9, ins.k0, ins.v0, ty)
          a.strb(rv, rbase, 0)
        elsif ty == LLTY_F64
          a.str_d(reg_op_fp(R_D0, ins.k0, ins.v0, ty), rbase, ins.v2)
        elsif ty == LLTY_F32
          a.str_s(reg_op_fp(R_D0, ins.k0, ins.v0, ty), rbase, ins.v2)
        elsif ty == LLTY_F16
          load_op_f16(R_D0, ins.k0, ins.v0)
          a.str_h_fp(R_D0, rbase, 0)
        elsif ty == LLTY_V2I64 && ins.k0 == LLOP_VAL && @vec_reg_q[ins.v0] != nil
          a.str_q(@vec_reg_q[ins.v0], rbase, 0)
        elsif ty == LLTY_V2I64 && @do_simd && ins.k0 == LLOP_VAL && slot_sp_off(ins.v0) <= 65520 && (slot_sp_off(ins.v0) & 15) == 0
          a.ldr_q(3, R_SP, slot_sp_off(ins.v0))
          a.str_q(3, rbase, 0)
        elsif ty == LLTY_I128 && @wide_pairs != nil
          rs = @wide_pairs[ins.v0]
          a.stp_x(rs, rs + 1, rbase)
        elsif ty == LLTY_I128 || ty == LLTY_V2I64
          load_op128(R_X9, R_X11, ins.k0, ins.v0)
          a.str_x(R_X9, rbase, 0)
          a.str_x(R_X11, rbase, 8)
        else
          raise "Cinder arm64: unsupported store type " + ty.to_s()
      elsif op == :gep
        gep_off = constant_gep_offset(ins)
        gep_is_const = gep_off != nil
        # Peephole: fold single-use constant-offset GEP directly into immediately following `[rbase, #off]` load/store!
        folded_gep = false
        if @do_peephole && ins.k0 != LLOP_SYM && gep_is_const && gep_off >= -256 && ii < n && @fn_ir.val_uses != nil && @fn_ir.val_uses[ins.dst] == 1
          nxt = insts[ii]
          goff = gep_off
          if goff < 0 && nxt.ty != LLTY_I64 && nxt.ty != LLTY_PTR
            nil
          elsif nxt.op == :load && nxt.v2 == 0 && nxt.ordering == nil && nxt.k0 == LLOP_VAL && nxt.v0 == ins.dst
            lty = nxt.ty
            if lty > 0 && lty <= LLTY_PTR && !nxt.guarded_access?()
              rbase = reg_op64(R_X10, ins.k0, ins.v0, LLTY_PTR)
              consumed = emit_integer_load(nxt, insts, ii + 1, rbase, goff, -1, 0)
              ii += consumed
              folded_gep = consumed > 0
            elsif lty == LLTY_F64 && (goff & 7) == 0 && goff <= 32760
              rbase = reg_op64(R_X10, ins.k0, ins.v0, LLTY_PTR)
              rd = dst_reg_fp(nxt.dst)
              a.ldr_d(rd, rbase, goff)
              store_val_f64(nxt.dst, rd)
              ii += 1; folded_gep = true
            elsif lty == LLTY_V2I64 && @whole_vecs
              emit_vec_load(nxt, reg_op64(R_X10, ins.k0, ins.v0, LLTY_PTR), goff)
              ii += 1; folded_gep = true
          elsif nxt.op == :store && nxt.v2 == 0 && nxt.ordering == nil && nxt.k1 == LLOP_VAL && nxt.v1 == ins.dst && !(nxt.k0 == LLOP_VAL && nxt.v0 == ins.dst)
            sty = nxt.ty
            if (sty == LLTY_I64 || sty == LLTY_PTR) && ((goff >= 0 && (goff & 7) == 0 && goff <= 32760) || (goff >= -256 && goff <= 255))
              rbase = reg_op64(R_X10, ins.k0, ins.v0, LLTY_PTR)
              rv = (nxt.k0 == LLOP_IMM && nxt.v0 == 0) ? R_XZR : reg_op64(R_X9, nxt.k0, nxt.v0, sty)
              a.str_x(rv, rbase, goff)
              ii += 1; folded_gep = true
            elsif sty == LLTY_I32 && (goff & 3) == 0 && goff <= 16380
              rbase = reg_op64(R_X10, ins.k0, ins.v0, LLTY_PTR)
              rv = (nxt.k0 == LLOP_IMM && nxt.v0 == 0) ? R_XZR : reg_op64(R_X9, nxt.k0, nxt.v0, LLTY_I64)
              a.str_w(rv, rbase, goff)
              ii += 1; folded_gep = true
            elsif sty == LLTY_I16 && (goff & 1) == 0 && goff <= 8190
              rbase = reg_op64(R_X10, ins.k0, ins.v0, LLTY_PTR)
              rv = (nxt.k0 == LLOP_IMM && nxt.v0 == 0) ? R_XZR : reg_op64(R_X9, nxt.k0, nxt.v0, LLTY_I64)
              a.strh(rv, rbase, goff)
              ii += 1; folded_gep = true
            elsif sty == LLTY_I8 && goff <= 4095
              rbase = reg_op64(R_X10, ins.k0, ins.v0, LLTY_PTR)
              rv = (nxt.k0 == LLOP_IMM && nxt.v0 == 0) ? R_XZR : reg_op64(R_X9, nxt.k0, nxt.v0, LLTY_I64)
              a.strb(rv, rbase, goff)
              ii += 1; folded_gep = true
            elsif sty == LLTY_F64 && (goff & 7) == 0 && goff <= 32760
              rbase = reg_op64(R_X10, ins.k0, ins.v0, LLTY_PTR)
              a.str_d(reg_op_fp(R_D0, nxt.k0, nxt.v0, sty), rbase, goff)
              ii += 1; folded_gep = true
            elsif sty == LLTY_V2I64 && @whole_vecs
              emit_vec_store(nxt, reg_op64(R_X10, ins.k0, ins.v0, LLTY_PTR), goff)
              ii += 1; folded_gep = true
        if !folded_gep
          if ins.k0 == LLOP_SYM && gep_is_const
            rd = dst_reg64(ins.dst, R_X9)
            load_sym_addr(rd, ins.v0, gep_off)
            commit_dst64(ins.dst, rd)
          elsif ins.k0 != LLOP_SYM && gep_is_const
            rbase = reg_op64(R_X9, ins.k0, ins.v0, LLTY_PTR)
            if gep_off == 0
              commit_dst64(ins.dst, rbase)
            else
              rd = dst_reg64(ins.dst, R_X9)
              a.add_sp_imm(rd, rbase, gep_off, R_X16)
              commit_dst64(ins.dst, rd)
          elsif ins.k0 != LLOP_SYM && ins.v1 == 0 && ins.extra.size() == 1 && (ins.extra[0][2] == 1 || ins.extra[0][2] == 2 || ins.extra[0][2] == 4 || ins.extra[0][2] == 8)
            st = ins.extra[0]
            rbase = reg_op64(R_X9, ins.k0, ins.v0, LLTY_PTR)
            ridx = reg_op64(R_X10, st[0], st[1], LLTY_I64)
            rd = dst_reg64(ins.dst, R_X9)
            stride = st[2]
            sh_s = stride == 1 ? 0 : (stride == 2 ? 1 : (stride == 4 ? 2 : 3))
            if @do_peephole && ii < n && @fn_ir.val_uses != nil && @fn_ir.val_uses[ins.dst] == 1
              mem = insts[ii]
              if mem.op == :load && mem.k0 == LLOP_VAL && mem.v0 == ins.dst && mem.v2 == 0 && mem.ty > 0 && mem.ty <= LLTY_PTR && !mem.guarded_access?()
                consumed = emit_integer_load(mem, insts, ii + 1, rbase, 0, ridx, stride)
                if consumed > 0
                  ii += consumed
                  next
              if mem.op == :store && mem.k1 == LLOP_VAL && mem.v1 == ins.dst && mem.v2 == 0 && !mem.guarded_access?() && mem.k0 != LLOP_SYM
                wide = mem.ty == LLTY_I64 || mem.ty == LLTY_PTR
                if (wide && (stride == 8 || stride == 1)) || (mem.ty == LLTY_I32 && stride == 4) || (mem.ty == LLTY_I16 && stride == 2) || (mem.ty == LLTY_I8 && stride == 1)
                  rv = (mem.k0 == LLOP_IMM && mem.v0 == 0) ? R_XZR : reg_op_raw(R_X11, mem.k0, mem.v0)
                  if wide
                    stride == 8 ? a.str_x_idx(rv, rbase, ridx) : a.str_x_reg(rv, rbase, ridx)
                  elsif stride == 4
                    a.str_w_idx(rv, rbase, ridx)
                  elsif stride == 2
                    a.strh_idx(rv, rbase, ridx)
                  else
                    a.strb_idx(rv, rbase, ridx)
                  ii += 1
                  next
              if mem.v2 == 0 && ((mem.ty == LLTY_F64 && stride == 8) || (mem.ty == LLTY_F32 && stride == 4)) && !mem.guarded_access?()
                if mem.op == :load && mem.k0 == LLOP_VAL && mem.v0 == ins.dst
                  fd = dst_reg_fp(mem.dst)
                  mem.ty == LLTY_F64 ? a.ldr_d_idx(fd, rbase, ridx) : a.ldr_s_idx(fd, rbase, ridx)
                  store_val_f64(mem.dst, fd)
                  ii += 1
                  next
                elsif mem.op == :store && mem.k1 == LLOP_VAL && mem.v1 == ins.dst
                  fs = reg_op_fp(R_D0, mem.k0, mem.v0, mem.ty)
                  mem.ty == LLTY_F64 ? a.str_d_idx(fs, rbase, ridx) : a.str_s_idx(fs, rbase, ridx)
                  ii += 1
                  next
            a.add_r(rd, rbase, ridx, sh_s)
            commit_dst64(ins.dst, rd)
          else
            if ins.k0 == LLOP_SYM
              load_sym_addr(R_X9, ins.v0, ins.v1)
            else
              load_op64(R_X9, ins.k0, ins.v0, LLTY_PTR)
              a.add_sp_imm(R_X9, R_X9, ins.v1, R_X16) if ins.v1 != 0
            if ins.extra != nil
              si = 0
              while si < ins.extra.size()
                st = ins.extra[si]
                ridx = reg_op64(R_X10, st[0], st[1], LLTY_I64)
                stride = st[2]
                if stride == 1
                  a.add_r(R_X9, R_X9, ridx)
                elsif stride == 2
                  a.add_r(R_X9, R_X9, ridx, 1)
                elsif stride == 4
                  a.add_r(R_X9, R_X9, ridx, 2)
                elsif stride == 8
                  a.add_r(R_X9, R_X9, ridx, 3)
                else
                  a.mov_imm64(R_X11, stride)
                  a.madd_x(R_X9, ridx, R_X11, R_X9)
                si += 1
            store_val64(ins.dst, R_X9)
      elsif op == :add || op == :sub || op == :mul || op == :sdiv || op == :udiv || op == :srem || op == :urem || op == :and || op == :or || op == :xor || op == :shl || op == :ashr || op == :lshr
        ty = ins.ty
        if @do_peephole && op == :mul && (ty == LLTY_I64 || ty == LLTY_I32)
          consumed = emit_mul_accumulate(ins, insts, ii)
          if consumed > 0
            ii += consumed
            next
        if @do_peephole && ty == LLTY_I64 && (op == :shl || op == :lshr || op == :ashr) && try_shift_compare?(bid, ins, insts, ii)
          return nil
        if @do_peephole && op == :and && ty == LLTY_I64 && try_high_mask_branch?(bid, ins, insts, ii)
          return nil
        if @do_peephole && (op == :lshr || op == :and) && ty == LLTY_I64 && try_field_branch?(bid, ins, insts, ii)
          ii += 5
          next
        if @do_peephole && op == :and && ty == LLTY_I64 && ins.k0 != LLOP_SYM && ins.k1 != LLOP_SYM
          target = mask_flag_target(insts, ii, ins)
          if target >= 0
            emit_mask_test(ins)
            flag_idx = target
            next
        if ty == LLTY_V2I64 && @do_simd && (op == :and || op == :or || op == :xor) && ins.k0 == LLOP_VAL && ins.k1 == LLOP_VAL && (@vec_reg_q[ins.v0] != nil || (slot_sp_off(ins.v0) <= 65520 && (slot_sp_off(ins.v0) & 15) == 0)) && (@vec_reg_q[ins.v1] != nil || (slot_sp_off(ins.v1) <= 65520 && (slot_sp_off(ins.v1) & 15) == 0)) && (@vec_reg_q[ins.dst] != nil || (slot_sp_off(ins.dst) <= 65520 && (slot_sp_off(ins.dst) & 15) == 0))
          q0 = @vec_reg_q[ins.v0]
          if q0 == nil
            a.ldr_q(3, R_SP, slot_sp_off(ins.v0))
            q0 = 3
          q1 = @vec_reg_q[ins.v1]
          if q1 == nil
            a.ldr_q(4, R_SP, slot_sp_off(ins.v1))
            q1 = 4
          qd = @vec_reg_q[ins.dst]
          rd_q = qd != nil ? qd : 3
          a.and_16b(rd_q, q0, q1) if op == :and
          a.orr_16b(rd_q, q0, q1) if op == :or
          a.eor_16b(rd_q, q0, q1) if op == :xor
          a.str_q(3, R_SP, slot_sp_off(ins.dst)) if qd == nil
        elsif ty == LLTY_I128 && @wide_pairs != nil
          rd = @wide_pairs[ins.dst]
          x = @wide_pairs[ins.v0]
          if ins.k1 == LLOP_IMM
            emit_pair_shift(op, rd, x, ins.v1)
          else
            emit_pair_binary(op, rd, x, @wide_pairs[ins.v1])
        elsif ty == LLTY_I128 || ty == LLTY_V2I64
          load_op128(R_X9, R_X10, ins.k0, ins.v0)
          if ty == LLTY_I128 && ins.k1 == LLOP_IMM && ins.v1 >= 0 && ins.v1 < 128 && (op == :shl || op == :lshr || op == :ashr)
            emit_pair_shift(op, R_X13, R_X9, ins.v1)
            store_val128(ins.dst, R_X13, R_X14)
            next
          load_op128(R_X11, R_X12, ins.k1, ins.v1)
          if op == :add || op == :sub || op == :and || op == :or || op == :xor || op == :mul
            emit_pair_binary(op, R_X13, R_X9, R_X11)
          elsif op == :shl
            # General 128-bit shl by R_X11 (0..127)
            l_z = a.new_label(); l_ge64 = a.new_label(); l_dn = a.new_label()
            a.cbz_x(R_X11, l_z)
            a.cmp_i(R_X11, 64)
            a.b_cond(CC_HS, l_ge64)
            a.lsl_x(R_X13, R_X9, R_X11)
            a.lsl_x(R_X14, R_X10, R_X11)
            a.mov_imm64(R_X15, 64)
            a.sub_r(R_X15, R_X15, R_X11)
            a.lsr_x(R_X15, R_X9, R_X15)
            a.orr_r(R_X14, R_X14, R_X15)
            a.b(l_dn)
            a.bind(l_ge64)
            a.sub_i(R_X15, R_X11, 64)
            a.movz_x(R_X13, 0)
            a.lsl_x(R_X14, R_X9, R_X15)
            a.b(l_dn)
            a.bind(l_z)
            a.mov_r(R_X13, R_X9); a.mov_r(R_X14, R_X10)
            a.bind(l_dn)
          elsif op == :lshr
            l_z = a.new_label(); l_ge64 = a.new_label(); l_dn = a.new_label()
            a.cbz_x(R_X11, l_z)
            a.cmp_i(R_X11, 64)
            a.b_cond(CC_HS, l_ge64)
            a.lsr_x(R_X13, R_X9, R_X11)
            a.lsr_x(R_X14, R_X10, R_X11)
            a.mov_imm64(R_X15, 64)
            a.sub_r(R_X15, R_X15, R_X11)
            a.lsl_x(R_X15, R_X10, R_X15)
            a.orr_r(R_X13, R_X13, R_X15)
            a.b(l_dn)
            a.bind(l_ge64)
            a.sub_i(R_X15, R_X11, 64)
            a.lsr_x(R_X13, R_X10, R_X15)
            a.movz_x(R_X14, 0)
            a.b(l_dn)
            a.bind(l_z)
            a.mov_r(R_X13, R_X9); a.mov_r(R_X14, R_X10)
            a.bind(l_dn)
          elsif op == :ashr
            l_z = a.new_label(); l_ge64 = a.new_label(); l_dn = a.new_label()
            a.cbz_x(R_X11, l_z)
            a.cmp_i(R_X11, 64)
            a.b_cond(CC_HS, l_ge64)
            a.lsr_x(R_X13, R_X9, R_X11)
            a.asr_x(R_X14, R_X10, R_X11)
            a.mov_imm64(R_X15, 64)
            a.sub_r(R_X15, R_X15, R_X11)
            a.lsl_x(R_X15, R_X10, R_X15)
            a.orr_r(R_X13, R_X13, R_X15)
            a.b(l_dn)
            a.bind(l_ge64)
            a.sub_i(R_X15, R_X11, 64)
            a.asr_x(R_X13, R_X10, R_X15)
            a.asr_xi(R_X14, R_X10, 63)
            a.b(l_dn)
            a.bind(l_z)
            a.mov_r(R_X13, R_X9); a.mov_r(R_X14, R_X10)
            a.bind(l_dn)
          elsif op == :urem
            emit_udivrem_i128()
          elsif op == :udiv
            emit_udivrem_i128()
            a.mov_r(R_X13, R_X9); a.mov_r(R_X14, R_X10)
          elsif op == :sdiv
            emit_sdivrem_i128(false)
          elsif op == :srem
            emit_sdivrem_i128(true)
          store_val128(ins.dst, R_X13, R_X14)
        elsif @do_peephole && ty == LLTY_I64 && op == :add && ins.k1 == LLOP_IMM && ins.v1 == 1 && try_inc_select?(ins, insts, ii, flag_idx == ii)
          ii += 2
        elsif @do_peephole && op == :sub && ins.k0 == LLOP_IMM && (ty == LLTY_I64 || ty == LLTY_I32) && try_reverse_shift_count?(ins, insts, ii)
          next
        elsif @do_peephole && op == :sub && ty == LLTY_I64 && ins.k1 == LLOP_IMM && try_signed_fit?(bid, ins, insts, ii)
          ii += 2
        elsif @do_peephole && (ty == LLTY_I32 || ty == LLTY_I64 || ty == LLTY_PTR) && (op == :add || op == :sub) && (ins.k1 == LLOP_IMM || ins.k0 == LLOP_IMM) && try_arithmetic_imm?(ins)
          next
        elsif @do_peephole && (ty == LLTY_I32 || ty == LLTY_I64) && ins.k1 == LLOP_IMM && (op == :sdiv || op == :srem || op == :udiv || op == :urem) && try_pow2_div?(ins)
          next
        elsif @do_peephole && @opt_cfg.opt_level >= 3 && ty == LLTY_I64 && ins.k1 == LLOP_IMM && ins.v1 > 1 && (op == :sdiv || op == :srem)
          emit_signed_const_div(ins)
        elsif @do_peephole && (ty == LLTY_I64 || ty == LLTY_PTR) && ins.k1 == LLOP_IMM && op == :and && ii < n && insts[ii].op == :or && try_masked_tag?(ins, insts[ii])
          ii += 1
        elsif @do_peephole && (ty == LLTY_I64 || ty == LLTY_PTR) && ins.k1 == LLOP_IMM && op == :and && lla64_low_ones_width(ins.v1) > 0
          r0 = reg_op64(R_X9, ins.k0, ins.v0, ty)
          rd = dst_reg64(ins.dst, R_X9)
          a.ubfx_x(rd, r0, 0, lla64_low_ones_width(ins.v1))
          commit_dst64(ins.dst, rd)
        elsif @do_peephole && (ty == LLTY_I64 || ty == LLTY_PTR || ty == LLTY_I32) && (op == :and || op == :or || op == :xor) && (ins.k1 == LLOP_IMM || ins.k0 == LLOP_IMM) && try_logical_imm?(ins)
          next
        elsif @do_peephole && (ty == LLTY_I64 || ty == LLTY_PTR) && ins.k1 == LLOP_IMM && op == :shl && ins.v1 >= 1 && ins.v1 <= 63 && ii < n && @fn_ir.val_uses != nil && @fn_ir.val_uses[ins.dst] == 1 && insts[ii].op == :ashr && insts[ii].ty == LLTY_I64 && insts[ii].k0 == LLOP_VAL && insts[ii].v0 == ins.dst && insts[ii].k1 == LLOP_IMM && insts[ii].v1 == ins.v1
          # 1-instruction signed bitfield extract (`sbfx`: Fixnum 48-bit unbox `shl 16; ashr 16` or i32 sext!)
          as_ins = insts[ii]
          ii += 1
          r0 = reg_op64(R_X9, ins.k0, ins.v0, ty)
          rd = dst_reg64(as_ins.dst, R_X9)
          a.sbfx_x(rd, r0, 0, 64 - ins.v1)
          commit_dst64(as_ins.dst, rd)
        elsif @do_peephole && (ty == LLTY_I64 || ty == LLTY_PTR) && ins.k1 == LLOP_IMM && (op == :lshr || op == :ashr) && ins.v1 >= 1 && ins.v1 <= 63 && ii < n && @fn_ir.val_uses != nil && @fn_ir.val_uses[ins.dst] == 1 && insts[ii].op == :and && (insts[ii].ty == LLTY_I64 || insts[ii].ty == LLTY_PTR) && insts[ii].k0 == LLOP_VAL && insts[ii].v0 == ins.dst && insts[ii].k1 == LLOP_IMM && lla64_low_ones_width(insts[ii].v1) > 0 && (ins.v1 + lla64_low_ones_width(insts[ii].v1)) <= 64
          # The field ends at or below bit 63, so the low mask removes
          # every sign-extension bit even after an arithmetic shift.
          an_ins = insts[ii]
          ii += 1
          r0 = reg_op64(R_X9, ins.k0, ins.v0, ty)
          rd = dst_reg64(an_ins.dst, R_X9)
          a.ubfx_x(rd, r0, ins.v1, lla64_low_ones_width(an_ins.v1))
          commit_dst64(an_ins.dst, rd)
        elsif @do_peephole && (ty == LLTY_I32 || ty == LLTY_I64 || ty == LLTY_PTR) && (op == :shl || op == :lshr || op == :ashr) && ins.k1 == LLOP_IMM && ii < n && try_shifted_operand?(ins, insts, ii)
          ii += 1
        elsif @do_peephole && op == :sub && ty == LLTY_I64 && ins.k0 == LLOP_IMM && ins.v0 == 0
          if flag_idx == ii && @fn_ir.val_uses != nil && @fn_ir.val_uses[ins.dst] == 1
            cmp = insts[ii]
            consumed = emit_flag_users(bid, cmp.dst, insts, ii + 1, lla64_icmp_cc(cmp.pred), ins)
            if consumed > 0
              ii += consumed + 1
              next
          # If-conversion can put the negate ahead of the sign test.
          # The sign can come from a separate flag. Match both arms
          # and both uses before eliding the negate.
          if ii + 1 < n && ins.k1 == LLOP_VAL && @fn_ir.val_uses != nil && @fn_ir.val_uses[ins.dst] == 1
            cmp = insts[ii]
            sel = insts[ii + 1]
            if cmp.op == :icmp && cmp.ty == LLTY_I64 && cmp.k0 == LLOP_VAL && cmp.k1 == LLOP_IMM && cmp.v1 == 0 && @fn_ir.val_uses[cmp.dst] == 1
              if sel.op == :select && sel.ty == LLTY_I64 && sel.k0 == LLOP_VAL && sel.v0 == cmp.dst && sel.k1 == LLOP_VAL && sel.k2 == LLOP_VAL
                if (sel.v1 == ins.dst && sel.v2 == ins.v1) || (sel.v2 == ins.dst && sel.v1 == ins.v1)
                  a.cmp_i(reg_op64(R_X9, cmp.k0, cmp.v0), 0)
                  ii += 1 + emit_flag_users(bid, cmp.dst, insts, ii + 1, lla64_icmp_cc(cmp.pred), ins)
                  next
          r1 = reg_op64(R_X9, ins.k1, ins.v1)
          rd = dst_reg64(ins.dst)
          a.neg_x(rd, r1)
          commit_dst64(ins.dst, rd)
        elsif @do_peephole && op == :mul && ty == LLTY_I64 && (lla64_shifted_mul?(ins.k0, ins.v0) || lla64_shifted_mul?(ins.k1, ins.v1))
          # x * (1 + 2^k) fits in one shifted add, with the same wrapping result.
          left = lla64_shifted_mul?(ins.k0, ins.v0)
          sh = ll_ctz_pow2((left ? ins.v0 : ins.v1) - 1)
          r0 = left ? reg_op64(R_X9, ins.k1, ins.v1) : reg_op64(R_X9, ins.k0, ins.v0)
          rd = dst_reg64(ins.dst)
          a.add_r(rd, r0, r0, sh)
          commit_dst64(ins.dst, rd)
        elsif (ty == LLTY_I64 || ty == LLTY_PTR) && ins.k1 == LLOP_IMM && (op == :shl || op == :lshr) && (ins.v1 >= 64 || ins.v1 < 0)
          rd = dst_reg64(ins.dst, R_X9)
          a.movz_x(rd, 0)
          commit_dst64(ins.dst, rd)
        elsif @do_peephole && (ty == LLTY_I64 || ty == LLTY_PTR) && ins.k1 == LLOP_IMM && (op == :shl || op == :lshr || op == :ashr) && ins.v1 >= 0 && ins.v1 <= 63
          r0 = reg_op64(R_X9, ins.k0, ins.v0, ty)
          rd = dst_reg64(ins.dst, R_X9)
          a.lsl_xi(rd, r0, ins.v1) if op == :shl
          a.lsr_xi(rd, r0, ins.v1) if op == :lshr
          a.asr_xi(rd, r0, ins.v1) if op == :ashr
          commit_dst64(ins.dst, rd)
        elsif ty == LLTY_I1 && (op == :and || op == :or || op == :xor)
          r0 = reg_op_i1(R_X9, ins.k0, ins.v0)
          r1 = reg_op_i1(R_X10, ins.k1, ins.v1)
          rd = dst_reg64(ins.dst, R_X9)
          a.and_r(rd, r0, r1) if op == :and
          a.orr_r(rd, r0, r1) if op == :or
          a.eor_r(rd, r0, r1) if op == :xor
          commit_dst64(ins.dst, rd)
        elsif ty == LLTY_I32
          emit_word_arithmetic(ins)
        elsif op == :add && ty == LLTY_I64 && @word_regs != nil && @do_simd && try_word_accumulator?(ins)
          nil
        elsif ty == LLTY_I64 || ty == LLTY_PTR
          r0 = reg_op64(R_X9, ins.k0, ins.v0, ty)
          r1 = reg_op64(R_X10, ins.k1, ins.v1, ty)
          forwarded = @do_peephole && ii < n && forward_scalar?(ins, insts[ii])
          rd = forwarded ? R_X0 : dst_reg64(ins.dst, R_X9)
          a.add_r(rd, r0, r1)  if op == :add
          if op == :sub
            flag_idx = (@do_peephole && ty == LLTY_I64) ? sub_flag_target(insts, ii, ins) : -1
            flag_idx < 0 ? a.sub_r(rd, r0, r1) : a.subs_r(rd, r0, r1)
          a.mul_x(rd, r0, r1)  if op == :mul
          a.sdiv_x(rd, r0, r1) if op == :sdiv
          a.udiv_x(rd, r0, r1) if op == :udiv
          if op == :srem
            a.sdiv_x(R_X11, r0, r1); a.msub_x(rd, R_X11, r1, r0)
          elsif op == :urem
            a.udiv_x(R_X11, r0, r1); a.msub_x(rd, R_X11, r1, r0)
          a.and_r(rd, r0, r1) if op == :and
          a.orr_r(rd, r0, r1) if op == :or
          a.eor_r(rd, r0, r1) if op == :xor
          a.lsl_x(rd, r0, r1) if op == :shl
          a.asr_x(rd, r0, r1) if op == :ashr
          a.lsr_x(rd, r0, r1) if op == :lshr
          commit_dst64(ins.dst, rd) if !forwarded
        else
          load_op64(R_X9, ins.k0, ins.v0, ty)
          load_op64(R_X10, ins.k1, ins.v1, ty)
          if ty == LLTY_I8 || ty == LLTY_I16
            if op == :sdiv || op == :srem
              ty == LLTY_I8 ? a.sxtb_x(R_X9, R_X9) : a.sxth_x(R_X9, R_X9)
              ty == LLTY_I8 ? a.sxtb_x(R_X10, R_X10) : a.sxth_x(R_X10, R_X10)
              a.sdiv_w(R_X11, R_X9, R_X10)
              op == :sdiv ? a.mov_r(R_X9, R_X11) : a.msub_w(R_X9, R_X11, R_X10, R_X9)
            elsif op == :udiv || op == :urem
              ty == LLTY_I8 ? a.uxtb_x(R_X9, R_X9) : a.uxth_x(R_X9, R_X9)
              ty == LLTY_I8 ? a.uxtb_x(R_X10, R_X10) : a.uxth_x(R_X10, R_X10)
              a.udiv_w(R_X11, R_X9, R_X10)
              op == :udiv ? a.mov_r(R_X9, R_X11) : a.msub_w(R_X9, R_X11, R_X10, R_X9)
            elsif op == :shl
              a.and_xi(R_X10, R_X10, ty == LLTY_I8 ? 7 : 15)
              a.lsl_w(R_X9, R_X9, R_X10)
            elsif op == :lshr
              ty == LLTY_I8 ? a.uxtb_x(R_X9, R_X9) : a.uxth_x(R_X9, R_X9)
              a.and_xi(R_X10, R_X10, ty == LLTY_I8 ? 7 : 15)
              a.lsr_w(R_X9, R_X9, R_X10)
            elsif op == :ashr
              ty == LLTY_I8 ? a.sxtb_x(R_X9, R_X9) : a.sxth_x(R_X9, R_X9)
              a.and_xi(R_X10, R_X10, ty == LLTY_I8 ? 7 : 15)
              a.asr_w(R_X9, R_X9, R_X10)
            else
              a.add_r(R_X9, R_X9, R_X10) if op == :add
              a.sub_r(R_X9, R_X9, R_X10) if op == :sub
              a.mul_x(R_X9, R_X9, R_X10) if op == :mul
              a.and_r(R_X9, R_X9, R_X10) if op == :and
              a.orr_r(R_X9, R_X9, R_X10) if op == :or
              a.eor_r(R_X9, R_X9, R_X10) if op == :xor
            ty == LLTY_I8 ? a.uxtb_x(R_X9, R_X9) : a.uxth_x(R_X9, R_X9)
          else
            a.add_r(R_X9, R_X9, R_X10)  if op == :add
            a.sub_r(R_X9, R_X9, R_X10)  if op == :sub
            a.mul_x(R_X9, R_X9, R_X10)  if op == :mul
            a.sdiv_x(R_X9, R_X9, R_X10) if op == :sdiv
            a.udiv_x(R_X9, R_X9, R_X10) if op == :udiv
            if op == :srem
              a.sdiv_x(R_X11, R_X9, R_X10); a.msub_x(R_X9, R_X11, R_X10, R_X9)
            elsif op == :urem
              a.udiv_x(R_X11, R_X9, R_X10); a.msub_x(R_X9, R_X11, R_X10, R_X9)
            a.and_r(R_X9, R_X9, R_X10) if op == :and
            a.orr_r(R_X9, R_X9, R_X10) if op == :or
            a.eor_r(R_X9, R_X9, R_X10) if op == :xor
            a.lsl_x(R_X9, R_X9, R_X10) if op == :shl
            a.asr_x(R_X9, R_X9, R_X10) if op == :ashr
            a.lsr_x(R_X9, R_X9, R_X10) if op == :lshr
            a.and_xi(R_X9, R_X9, 1) if ty == LLTY_I1
          store_val64(ins.dst, R_X9)
      elsif op == :fadd || op == :fsub || op == :fmul || op == :fdiv
        r0 = reg_op_fp(R_D0, ins.k0, ins.v0, ins.ty)
        r1 = reg_op_fp(R_D1, ins.k1, ins.v1, ins.ty)
        forwarded = @do_peephole && ii < n && forward_scalar?(ins, insts[ii])
        rd = forwarded ? R_D0 : dst_reg_fp(ins.dst)
        if ins.ty == LLTY_F32
          a.fadd_s(rd, r0, r1) if op == :fadd
          a.fsub_s(rd, r0, r1) if op == :fsub
          a.fmul_s(rd, r0, r1) if op == :fmul
          a.fdiv_s(rd, r0, r1) if op == :fdiv
        else
          a.fadd_d(rd, r0, r1) if op == :fadd
          a.fsub_d(rd, r0, r1) if op == :fsub
          a.fmul_d(rd, r0, r1) if op == :fmul
          a.fdiv_d(rd, r0, r1) if op == :fdiv
        store_val_f64(ins.dst, rd) if !forwarded
      elsif op == :frem
        if ins.ty == LLTY_F32
          load_op_f32(R_D0, ins.k0, ins.v0)
          load_op_f32(R_D1, ins.k1, ins.v1)
          @mod_info.intern_sym("fmodf", LLSYM_EXT_FN)
          a.bl_sym(@is_macho ? "_fmodf" : "fmodf")
          store_val_f64(ins.dst, R_D0)
        else
          load_op_f64(R_D0, ins.k0, ins.v0)
          load_op_f64(R_D1, ins.k1, ins.v1)
          @mod_info.intern_sym("fmod", LLSYM_EXT_FN)
          a.bl_sym(@is_macho ? "_fmod" : "fmod")
          store_val_f64(ins.dst, R_D0)
      elsif op == :icmp
        ty = ins.ty
        if @do_peephole && ty == LLTY_I64 && @fn_ir.val_uses != nil && ii + 1 < n
          if insts[ii].op == :zext && flag_idx != ii - 1 && ii + 2 < n && borrow_select?(ins, insts[ii], insts[ii + 1], insts[ii + 2])
            ii += 3
            next
          if ins.pred == :uge && reduce_modulus?(ins, insts[ii], insts[ii + 1])
            ii += 2
            next
          if ins.pred == :eq && insts[ii].op == :icmp
            consumed = pair_compare(bid, ins, insts, ii)
            if consumed > 0
              ii += consumed
              next
        if flag_idx == ii - 1
          cc = lla64_icmp_cc(ins.pred)
          consumed = emit_flag_users(bid, ins.dst, insts, ii, cc)
          if consumed > 0
            ii += consumed
          else
            rd = dst_reg64(ins.dst)
            a.cset(rd, cc)
            commit_dst64(ins.dst, rd)
        elsif ty == LLTY_I128
          load_op128(R_X9, R_X10, ins.k0, ins.v0)
          load_op128(R_X11, R_X12, ins.k1, ins.v1)
          p = ins.pred
          if p == :slt
            a.subs_r(R_XZR, R_X9, R_X11); a.sbcs_x(R_XZR, R_X10, R_X12); a.cset(R_X9, CC_LT)
          elsif p == :sge
            a.subs_r(R_XZR, R_X9, R_X11); a.sbcs_x(R_XZR, R_X10, R_X12); a.cset(R_X9, CC_GE)
          elsif p == :sgt
            a.subs_r(R_XZR, R_X11, R_X9); a.sbcs_x(R_XZR, R_X12, R_X10); a.cset(R_X9, CC_LT)
          elsif p == :sle
            a.subs_r(R_XZR, R_X11, R_X9); a.sbcs_x(R_XZR, R_X12, R_X10); a.cset(R_X9, CC_GE)
          elsif p == :ult
            a.subs_r(R_XZR, R_X9, R_X11); a.sbcs_x(R_XZR, R_X10, R_X12); a.cset(R_X9, CC_LO)
          elsif p == :uge
            a.subs_r(R_XZR, R_X9, R_X11); a.sbcs_x(R_XZR, R_X10, R_X12); a.cset(R_X9, CC_HS)
          elsif p == :ugt
            a.subs_r(R_XZR, R_X11, R_X9); a.sbcs_x(R_XZR, R_X12, R_X10); a.cset(R_X9, CC_LO)
          elsif p == :ule
            a.subs_r(R_XZR, R_X11, R_X9); a.sbcs_x(R_XZR, R_X12, R_X10); a.cset(R_X9, CC_HS)
          elsif p == :eq
            a.eor_r(R_X9, R_X9, R_X11); a.eor_r(R_X10, R_X10, R_X12); a.orr_r(R_X9, R_X9, R_X10)
            a.cmp_i(R_X9, 0); a.cset(R_X9, CC_EQ)
          else
            a.eor_r(R_X9, R_X9, R_X11); a.eor_r(R_X10, R_X10, R_X12); a.orr_r(R_X9, R_X9, R_X10)
            a.cmp_i(R_X9, 0); a.cset(R_X9, CC_NE)
          store_val64(ins.dst, R_X9)
        else
          if @do_peephole && ii < n && zero_branch?(ins, insts[ii])
            r0 = reg_op64(R_X9, ins.k0, ins.v0, ty)
            cbr = insts[ii]
            ii += 1
            emit_conditional_edge(bid, cbr, ins.pred == :eq ? CC_EQ : CC_NE, r0)
            next
          if ty == LLTY_I8 || ty == LLTY_I16
            emit_narrow_cmp(ins, ii >= 2 ? insts[ii - 2] : nil)
          elsif !(@do_peephole && (ty == LLTY_I32 || ty == LLTY_I64 || ty == LLTY_PTR) && ins.k1 == LLOP_IMM && try_arithmetic_imm?(ins))
            r0 = (ty == LLTY_I32) ? reg_op_raw(R_X9, ins.k0, ins.v0) : reg_op64(R_X9, ins.k0, ins.v0, ty)
            r1 = (ty == LLTY_I32) ? reg_op_raw(R_X10, ins.k1, ins.v1) : reg_op64(R_X10, ins.k1, ins.v1, ty)
            if ty == LLTY_I32
              a.cmp_w(r0, r1)
            elsif @do_peephole && ty == LLTY_I64 && ins.k0 == LLOP_VAL && ins.k1 == LLOP_VAL
              # A comparison followed by one B.cond leaves the same
              # flags on its fallthrough. No other predecessor, reload,
              # PHI move or intervening instruction may enter here.
              reuse = ii == 1 && bid == @cmp_successor && a.buf.len == @cmp_end + 4 && @cmp_left == ins.v0 && @cmp_right == ins.v1
              if reuse
                @switch_preds = ll_incoming_counts(@fn_ir.blocks) if @switch_preds == nil
                reuse = @switch_preds[bid] == 1 && blk.phis.empty?()
              a.cmp_r(r0, r1) if !reuse
              if !reuse && ii < n && insts[ii].op == :cond_br && insts[ii].v0 == ins.dst && (insts[ii].v1 == @fallthrough_bid || insts[ii].v2 == @fallthrough_bid)
                @cmp_successor = @fallthrough_bid
                @cmp_end = a.buf.len
                @cmp_left = ins.v0
                @cmp_right = ins.v1
            else
              a.cmp_r(r0, r1)
          cc = lla64_icmp_cc(ty == LLTY_I1 ? ll_i1_icmp_pred(ins.pred) : ins.pred)
          consumed = emit_flag_users(bid, ins.dst, insts, ii, cc)
          if consumed > 0
            ii += consumed
          else
            rd = dst_reg64(ins.dst, R_X9)
            a.cset(rd, cc)
            commit_dst64(ins.dst, rd)
      elsif op == :fcmp
        r0 = reg_op_fp(R_D0, ins.k0, ins.v0, ins.ty)
        r1 = reg_op_fp(R_D1, ins.k1, ins.v1, ins.ty)
        if ins.ty == LLTY_F32
          a.fcmp_s(r0, r1)
        else
          a.fcmp_d(r0, r1)
        p = ins.pred
        if p == :false
          a.movz_x(R_X9, 0)
        elsif p == :true
          a.movz_x(R_X9, 1)
        elsif p == :ueq
          a.cset(R_X9, CC_EQ)
          a.cset(R_X10, CC_VS)
          a.orr_r(R_X9, R_X9, R_X10)
        elsif p == :one
          a.cset(R_X9, CC_MI)
          a.cset(R_X10, CC_GT)
          a.orr_r(R_X9, R_X9, R_X10)
        else
          cc = CC_NE
          cc = CC_EQ if p == :oeq
          cc = CC_MI if p == :olt
          cc = CC_LS if p == :ole
          cc = CC_GT if p == :ogt
          cc = CC_GE if p == :oge
          cc = CC_VC if p == :ord
          cc = CC_VS if p == :uno
          cc = CC_NE if p == :une
          cc = CC_LT if p == :ult
          cc = CC_LE if p == :ule
          cc = CC_HI if p == :ugt
          cc = CC_PL if p == :uge
          consumed = emit_flag_users(bid, ins.dst, insts, ii, cc)
          if consumed > 0
            ii += consumed
            next
          a.cset(R_X9, cc)
        store_val64(ins.dst, R_X9)
      elsif op == :select
        if ins.ty == LLTY_I128
          load_op128(R_X9, R_X10, ins.k1, ins.v1)
          load_op128(R_X11, R_X12, ins.k2, ins.v2)
          rc = reg_op_i1(R_X16, ins.k0, ins.v0)
          a.cmp_i(rc, 0)
          a.csel_x(R_X9, R_X9, R_X11, CC_NE)
          a.csel_x(R_X10, R_X10, R_X12, CC_NE)
          store_val128(ins.dst, R_X9, R_X10)
        elsif ins.ty == LLTY_F32
          load_op_f32(R_D0, ins.k1, ins.v1)
          load_op_f32(R_D1, ins.k2, ins.v2)
          load_op64(R_X11, ins.k0, ins.v0, LLTY_I1)
          a.cmp_i(R_X11, 0)
          a.fcsel_s(R_D0, R_D0, R_D1, CC_NE)
          store_val_f64(ins.dst, R_D0)
        elsif ins.ty == LLTY_F64 || ins.ty == LLTY_F16
          load_op_fp_any(R_D0, ins.k1, ins.v1, ins.ty)
          load_op_fp_any(R_D1, ins.k2, ins.v2, ins.ty)
          load_op64(R_X11, ins.k0, ins.v0, LLTY_I1)
          a.cmp_i(R_X11, 0)
          a.fcsel_d(R_D0, R_D0, R_D1, CC_NE)
          store_val_f64(ins.dst, R_D0)
        else
          r1 = select_operand(R_X9, ins.k1, ins.v1, ins.ty)
          r2 = select_operand(R_X10, ins.k2, ins.v2, ins.ty)
          rc = reg_op_i1(R_X11, ins.k0, ins.v0)
          a.cmp_i(rc, 0)
          rd = dst_reg64(ins.dst, R_X9)
          a.csel_x(rd, r1, r2, CC_NE)
          commit_dst64(ins.dst, rd)
      elsif op == :sext
        r0 = reg_op_raw(R_X9, ins.k0, ins.v0)
        rd = ins.ty == LLTY_I128 ? R_X9 : dst_reg64(ins.dst, R_X9)
        if ins.ty2 == LLTY_I1
          a.and_xi(rd, r0, 1)
          a.neg_x(rd, rd)
        elsif ins.ty2 == LLTY_I8
          a.sxtb_x(rd, r0)
        elsif ins.ty2 == LLTY_I16
          a.sxth_x(rd, r0)
        elsif ins.ty2 == LLTY_I32
          a.sxtw(rd, r0)
        else
          a.mov_r(rd, r0) if rd != r0
        if ins.ty == LLTY_I128
          a.asr_xi(R_X10, rd, 63)
          store_val128(ins.dst, rd, R_X10)
        else
          commit_dst64(ins.dst, rd)
      elsif op == :zext
        if @do_peephole && @fn_ir.val_uses != nil && ins.ty == LLTY_I128 && ins.ty2 == LLTY_I64 && ii + 3 < n
          i1 = insts[ii]; i2 = insts[ii + 1]; i3 = insts[ii + 2]; i4 = insts[ii + 3]
          if @fn_ir.val_uses[ins.dst] == 1 && i1.op == :zext && i1.ty == LLTY_I128 && i1.ty2 == LLTY_I64 && @fn_ir.val_uses[i1.dst] == 1 && (i2.op == :mul || i2.op == :add || i2.op == :sub) && i2.ty == LLTY_I128 && @fn_ir.val_uses[i2.dst] == 1 && i2.k0 == LLOP_VAL && i2.v0 == ins.dst && i2.k1 == LLOP_VAL && i2.v1 == i1.dst && i3.op == :lshr && i3.ty == LLTY_I128 && @fn_ir.val_uses[i3.dst] == 1 && i3.k0 == LLOP_VAL && i3.v0 == i2.dst && i3.k1 == LLOP_IMM && i4.op == :trunc && i4.ty == LLTY_I64 && i4.ty2 == LLTY_I128 && i4.k0 == LLOP_VAL && i4.v0 == i3.dst && ((i2.op != :sub && i3.v1 == 64) || (i2.op == :sub && i3.v1 == 127))
            # Hardware peephole for single-use `mulhi_u64` / `addcarry_u64` / `subborrow_u64` IR idioms!
            load_op64(R_X9, ins.k0, ins.v0, LLTY_I64)
            load_op64(R_X10, i1.k0, i1.v0, LLTY_I64)
            if i2.op == :mul
              a.umulh_x(R_X9, R_X9, R_X10)
            elsif i2.op == :add
              a.cmn_r(R_X9, R_X10)
              a.cset(R_X9, CC_HS)
            else
              a.cmp_r(R_X9, R_X10)
              a.cset(R_X9, CC_LO)
            store_val64(i4.dst, R_X9)
            ii += 4
            next
        if @do_peephole && @fn_ir.val_uses != nil && ins.ty == LLTY_I128 && ins.ty2 == LLTY_I64 && ii + 1 < n
          i1 = insts[ii]; i2 = insts[ii + 1]
          if @fn_ir.val_uses[ins.dst] == 1 && i1.op == :zext && i1.ty == LLTY_I128 && i1.ty2 == LLTY_I64 && @fn_ir.val_uses[i1.dst] == 1 && i2.op == :mul && i2.ty == LLTY_I128 && i2.k0 == LLOP_VAL && i2.v0 == ins.dst && i2.k1 == LLOP_VAL && i2.v1 == i1.dst
            # 2-instruction `64x64 -> 128` unsigned widening multiply (`__bigint_mul1_1_product` after inlining!)
            load_op64(R_X9, ins.k0, ins.v0, LLTY_I64)
            load_op64(R_X10, i1.k0, i1.v0, LLTY_I64)
            a.mul_x(R_X11, R_X9, R_X10)
            a.umulh_x(R_X12, R_X9, R_X10)
            store_val128(i2.dst, R_X11, R_X12)
            ii += 2
            next
        if ins.ty == LLTY_I128
          load_op64(R_X9, ins.k0, ins.v0, ins.ty2)
          a.movz_x(R_X10, 0)
          store_val128(ins.dst, R_X9, R_X10)
        elsif ins.ty2 == LLTY_I32
          r0 = reg_op_raw(R_X9, ins.k0, ins.v0)
          rd = dst_reg64(ins.dst, R_X9)
          a.uxtw(rd, r0)
          commit_dst64(ins.dst, rd)
        elsif ins.ty2 == LLTY_I16
          r0 = reg_op_raw(R_X9, ins.k0, ins.v0)
          rd = dst_reg64(ins.dst, R_X9)
          a.uxth_x(rd, r0)
          commit_dst64(ins.dst, rd)
        elsif ins.ty2 == LLTY_I8
          r0 = reg_op_raw(R_X9, ins.k0, ins.v0)
          rd = dst_reg64(ins.dst, R_X9)
          a.uxtb_x(rd, r0)
          commit_dst64(ins.dst, rd)
        elsif ins.ty2 == LLTY_I1
          r0 = reg_op_i1(R_X9, ins.k0, ins.v0)
          commit_dst64(ins.dst, r0)
        else
          load_op64(R_X9, ins.k0, ins.v0, ins.ty2)
          store_val64(ins.dst, R_X9)
      elsif op == :trunc
        if ins.ty2 == LLTY_I128
          load_op128(R_X9, R_X10, ins.k0, ins.v0)
          a.and_xi(R_X9, R_X9, 1) if ins.ty == LLTY_I1
          a.uxtb_x(R_X9, R_X9)    if ins.ty == LLTY_I8
          a.uxth_x(R_X9, R_X9)    if ins.ty == LLTY_I16
          a.uxtw(R_X9, R_X9)      if ins.ty == LLTY_I32
          store_val64(ins.dst, R_X9)
        else
          r0 = reg_op_raw(R_X9, ins.k0, ins.v0)
          rd = dst_reg64(ins.dst, R_X9)
          if ins.ty == LLTY_I1
            a.and_xi(rd, r0, 1)
          elsif ins.ty == LLTY_I8
            a.uxtb_x(rd, r0)
          elsif ins.ty == LLTY_I16
            a.uxth_x(rd, r0)
          elsif ins.ty == LLTY_I32
            a.uxtw(rd, r0)
          else
            a.mov_r(rd, r0) if rd != r0
          commit_dst64(ins.dst, rd)
      elsif op == :inttoptr || op == :ptrtoint
        r0 = reg_op64(R_X9, ins.k0, ins.v0, LLTY_I64)
        commit_dst64(ins.dst, r0)
      elsif op == :bitcast
        if (ins.ty == LLTY_F64 && (ins.ty2 == LLTY_I64 || ins.ty2 == LLTY_PTR)) || (ins.ty == LLTY_F32 && ins.ty2 == LLTY_I32)
          r0 = reg_op_raw(R_X9, ins.k0, ins.v0)
          rd = dst_reg_fp(ins.dst)
          ins.ty == LLTY_F64 ? a.fmov_d_x(rd, r0) : a.fmov_s_w(rd, r0)
          store_val_f64(ins.dst, rd)
        elsif ((ins.ty == LLTY_I64 || ins.ty == LLTY_PTR) && ins.ty2 == LLTY_F64) || (ins.ty == LLTY_I32 && ins.ty2 == LLTY_F32)
          r0 = reg_op_fp(R_D0, ins.k0, ins.v0, ins.ty2)
          rd = dst_reg64(ins.dst, R_X9)
          ins.ty2 == LLTY_F64 ? a.fmov_x_d(rd, r0) : a.fmov_w_s(rd, r0)
          commit_dst64(ins.dst, rd)
        elsif ins.ty == LLTY_F16 && ins.ty2 == LLTY_I16
          load_op64(R_X9, ins.k0, ins.v0, LLTY_I16)
          a.uxth_x(R_X9, R_X9)
          a.fmov_s_w(R_D0, R_X9)
          store_val_f64(ins.dst, R_D0)
        elsif ins.ty == LLTY_I16 && ins.ty2 == LLTY_F16
          load_op_f16(R_D0, ins.k0, ins.v0)
          a.fmov_w_s(R_X9, R_D0)
          a.uxth_x(R_X9, R_X9)
          store_val64(ins.dst, R_X9)
        else
          load_op64(R_X9, ins.k0, ins.v0, LLTY_I64)
          store_val64(ins.dst, R_X9)
      elsif op == :fptrunc
        if ins.ty == LLTY_F32 && ins.ty2 == LLTY_F64
          load_op_f64(R_D0, ins.k0, ins.v0)
          a.fcvt_s_d(R_D0, R_D0)
          store_val_f64(ins.dst, R_D0)
        elsif ins.ty == LLTY_F16 && ins.ty2 == LLTY_F64
          load_op_f64(R_D0, ins.k0, ins.v0)
          a.fcvt_h_d(R_D0, R_D0)
          store_val_f64(ins.dst, R_D0)
        elsif ins.ty == LLTY_F16 && ins.ty2 == LLTY_F32
          load_op_f32(R_D0, ins.k0, ins.v0)
          a.fcvt_h_s(R_D0, R_D0)
          store_val_f64(ins.dst, R_D0)
      elsif op == :fpext
        if ins.ty == LLTY_F64 && ins.ty2 == LLTY_F32
          load_op_f32(R_D0, ins.k0, ins.v0)
          a.fcvt_d_s(R_D0, R_D0)
          store_val_f64(ins.dst, R_D0)
        elsif ins.ty == LLTY_F64 && ins.ty2 == LLTY_F16
          load_op_f16(R_D0, ins.k0, ins.v0)
          a.fcvt_d_h(R_D0, R_D0)
          store_val_f64(ins.dst, R_D0)
        elsif ins.ty == LLTY_F32 && ins.ty2 == LLTY_F16
          load_op_f16(R_D0, ins.k0, ins.v0)
          a.fcvt_s_h(R_D0, R_D0)
          store_val_f64(ins.dst, R_D0)
      elsif op == :sitofp || op == :uitofp
        signed = op == :sitofp
        if ins.ty2 == LLTY_I32 || ins.ty2 == LLTY_I64
          rn = reg_op_raw(R_X9, ins.k0, ins.v0)
        else
          rn = R_X9
          load_op64(rn, ins.k0, ins.v0, ins.ty2)
          if ins.ty2 == LLTY_I1
            a.and_xi(rn, rn, 1)
            a.neg_x(rn, rn) if signed
          elsif ins.ty2 == LLTY_I8
            signed ? a.sxtb_x(rn, rn) : a.uxtb_x(rn, rn)
          elsif ins.ty2 == LLTY_I16
            signed ? a.sxth_x(rn, rn) : a.uxth_x(rn, rn)
        fd = dst_reg_fp(ins.dst)
        if ins.ty == LLTY_F32
          if ins.ty2 == LLTY_I32
            signed ? a.scvtf_s_w(fd, rn) : a.ucvtf_s_w(fd, rn)
          else
            signed ? a.scvtf_s_x(fd, rn) : a.ucvtf_s_x(fd, rn)
        elsif ins.ty2 == LLTY_I32
          signed ? a.scvtf_d_w(fd, rn) : a.ucvtf_d_w(fd, rn)
        else
          signed ? a.scvtf_d_x(fd, rn) : a.ucvtf_d_x(fd, rn)
        store_val_f64(ins.dst, fd)
      elsif op == :fptosi || op == :fptoui
        signed = op == :fptosi
        fs = reg_op_fp(R_D0, ins.k0, ins.v0, ins.ty2)
        rd = dst_reg64(ins.dst)
        if ins.ty2 == LLTY_F32
          if ins.ty == LLTY_I32
            signed ? a.fcvtzs_w_s(rd, fs) : a.fcvtzu_w_s(rd, fs)
          else
            signed ? a.fcvtzs_x_s(rd, fs) : a.fcvtzu_x_s(rd, fs)
        elsif ins.ty == LLTY_I32
          signed ? a.fcvtzs_w_d(rd, fs) : a.fcvtzu_w_d(rd, fs)
        else
          signed ? a.fcvtzs_x_d(rd, fs) : a.fcvtzu_x_d(rd, fs)
        commit_dst64(ins.dst, rd)
      elsif op == :pack_ov64
        load_op64(R_X9, ins.k0, ins.v0, LLTY_I64)
        load_op64(R_X10, ins.k1, ins.v1, LLTY_I1)
        store_val128(ins.dst, R_X9, R_X10)
      elsif op == :extractvalue || op == :extractelement
        off = slot_sp_off(ins.v0) + ins.v1 * 8
        if ins.ty == LLTY_F64 || ins.ty == LLTY_F32 || ins.ty == LLTY_F16
          a.ldr_d(R_D16, R_SP, off, R_X17)
          store_val_f64(ins.dst, R_D16)
        else
          a.ldr_x(R_X9, R_SP, off, R_X17)
          store_val64(ins.dst, R_X9)
      elsif op == :fence
        a.dmb_ish()
      elsif op == :atomicrmw
        load_op64(R_X9, ins.k0, ins.v0, LLTY_PTR)
        load_op64(R_X12, ins.k1, ins.v1, ins.ty)
        rmw_op = ins.pred
        aty = ins.ty
        l_retry = a.new_label()
        a.bind(l_retry)
        if aty == LLTY_I8
          a.ldaxr_b(R_X10, R_X9)
        elsif aty == LLTY_I16
          a.ldaxr_h(R_X10, R_X9)
        elsif aty == LLTY_I32
          a.ldaxr_w(R_X10, R_X9)
        else
          a.ldaxr_x(R_X10, R_X9)
        if rmw_op == "xchg"
          a.mov_r(R_X11, R_X12)
        elsif rmw_op == "add"
          a.add_r(R_X11, R_X10, R_X12)
        elsif rmw_op == "sub"
          a.sub_r(R_X11, R_X10, R_X12)
        elsif rmw_op == "and"
          a.and_r(R_X11, R_X10, R_X12)
        elsif rmw_op == "or"
          a.orr_r(R_X11, R_X10, R_X12)
        elsif rmw_op == "xor"
          a.eor_r(R_X11, R_X10, R_X12)
        if aty == LLTY_I8
          a.stlxr_b(R_X16, R_X11, R_X9)
        elsif aty == LLTY_I16
          a.stlxr_h(R_X16, R_X11, R_X9)
        elsif aty == LLTY_I32
          a.stlxr_w(R_X16, R_X11, R_X9)
        else
          a.stlxr_x(R_X16, R_X11, R_X9)
        a.cbnz_x(R_X16, l_retry)
        store_val64(ins.dst, R_X10) if ins.dst >= 0
      elsif op == :cmpxchg
        load_op64(R_X9, ins.k0, ins.v0, LLTY_PTR)
        load_op64(R_X11, ins.k1, ins.v1, ins.ty2)
        load_op64(R_X12, ins.k2, ins.v2, ins.ty2)
        aty = ins.ty2
        if aty == LLTY_I8
          a.uxtb_x(R_X11, R_X11)
        elsif aty == LLTY_I16
          a.uxth_x(R_X11, R_X11)
        elsif aty == LLTY_I32
          a.mov_w(R_X11, R_X11)
        l_retry = a.new_label()
        l_fail = a.new_label()
        l_done = a.new_label()
        a.bind(l_retry)
        if aty == LLTY_I8
          a.ldaxr_b(R_X10, R_X9)
        elsif aty == LLTY_I16
          a.ldaxr_h(R_X10, R_X9)
        elsif aty == LLTY_I32
          a.ldaxr_w(R_X10, R_X9)
        else
          a.ldaxr_x(R_X10, R_X9)
        a.cmp_r(R_X10, R_X11)
        a.b_cond(CC_NE, l_fail)
        if aty == LLTY_I8
          a.stlxr_b(R_X16, R_X12, R_X9)
        elsif aty == LLTY_I16
          a.stlxr_h(R_X16, R_X12, R_X9)
        elsif aty == LLTY_I32
          a.stlxr_w(R_X16, R_X12, R_X9)
        else
          a.stlxr_x(R_X16, R_X12, R_X9)
        a.cbnz_x(R_X16, l_retry)
        a.mov_imm64(R_X16, 1)
        a.b(l_done)
        a.bind(l_fail)
        a.clrex()
        a.mov_imm64(R_X16, 0)
        a.bind(l_done)
        store_val128(ins.dst, R_X10, R_X16) if ins.dst >= 0
      elsif op == :intrinsic
        intr = ins.pred
        cargs = ins.extra
        if intr == "smul.with.overflow.i64"
          load_op64(R_X9, cargs[0][1], cargs[0][2], LLTY_I64)
          load_op64(R_X10, cargs[1][1], cargs[1][2], LLTY_I64)
          a.mul_x(R_X11, R_X9, R_X10)
          a.smulh_x(R_X12, R_X9, R_X10)
          a.cmp_r(R_X12, R_X11, 63, 2)
          a.cset(R_X12, CC_NE)
          store_val128(ins.dst, R_X11, R_X12)
        elsif intr == "umul.with.overflow.i64"
          load_op64(R_X9, cargs[0][1], cargs[0][2], LLTY_I64)
          load_op64(R_X10, cargs[1][1], cargs[1][2], LLTY_I64)
          a.mul_x(R_X11, R_X9, R_X10)
          a.umulh_x(R_X12, R_X9, R_X10)
          a.cmp_i(R_X12, 0)
          a.cset(R_X12, CC_NE)
          store_val128(ins.dst, R_X11, R_X12)
        elsif intr == "sadd.with.overflow.i64" || intr == "uadd.with.overflow.i64"
          load_op64(R_X9, cargs[0][1], cargs[0][2], LLTY_I64)
          load_op64(R_X10, cargs[1][1], cargs[1][2], LLTY_I64)
          a.adds_r(R_X11, R_X9, R_X10)
          a.cset(R_X12, intr == "sadd.with.overflow.i64" ? CC_VS : CC_HS)
          store_val128(ins.dst, R_X11, R_X12)
        elsif intr == "ssub.with.overflow.i64" || intr == "usub.with.overflow.i64"
          load_op64(R_X9, cargs[0][1], cargs[0][2], LLTY_I64)
          load_op64(R_X10, cargs[1][1], cargs[1][2], LLTY_I64)
          a.subs_r(R_X11, R_X9, R_X10)
          a.cset(R_X12, intr == "ssub.with.overflow.i64" ? CC_VS : CC_LO)
          store_val128(ins.dst, R_X11, R_X12)
        elsif ll_integer_abs?(intr)
          rn = reg_op_raw(R_X9, cargs[0][1], cargs[0][2])
          rd = dst_reg64(ins.dst)
          if ins.ty < LLTY_I64
            a.sbfx_x(rd, rn, 0, ins.ty)
            rn = rd
          if @has_cssc
            a.abs_x(rd, rn)
          else
            a.cmp_i(rn, 0)
            a.cneg_x(rd, rn, CC_MI)
          commit_dst64(ins.dst, rd)
        elsif intr == "cttz.i64" || intr == "ctlz.i64"
          r0 = reg_op64(R_X9, cargs[0][1], cargs[0][2])
          rd = dst_reg64(ins.dst)
          if intr == "ctlz.i64"
            a.clz_x(rd, r0)
          elsif @has_cssc
            a.ctz_x(rd, r0)
          else
            a.rbit_x(rd, r0)
            a.clz_x(rd, rd)
          commit_dst64(ins.dst, rd)
        elsif intr == "cttz.i32"
          load_op64(R_X9, cargs[0][1], cargs[0][2], LLTY_I32)
          if @has_cssc
            a.ctz_w(R_X9, R_X9)
          else
            a.rbit_w(R_X9, R_X9)
            a.clz_w(R_X9, R_X9)
          store_val64(ins.dst, R_X9)
        elsif intr == "cttz.i8"
          load_op64(R_X9, cargs[0][1], cargs[0][2], LLTY_I8)
          a.orr_xi(R_X9, R_X9, 256)
          if @has_cssc
            a.ctz_x(R_X9, R_X9)
          else
            a.rbit_x(R_X9, R_X9)
            a.clz_x(R_X9, R_X9)
          store_val64(ins.dst, R_X9)
        elsif intr == "ctlz.i32"
          load_op64(R_X9, cargs[0][1], cargs[0][2], LLTY_I32)
          a.clz_w(R_X9, R_X9)
          store_val64(ins.dst, R_X9)
        elsif intr == "bswap.i16" || intr == "bswap.i32" || intr == "bswap.i64"
          load_op64(R_X9, cargs[0][1], cargs[0][2], LLTY_I64)
          if intr == "bswap.i64"
            a.rev_x(R_X9, R_X9)
          else
            a.rev_w(R_X9, R_X9)
            a.lsr_xi(R_X9, R_X9, 16) if intr == "bswap.i16"
          store_val64(ins.dst, R_X9)
        elsif intr == "ctpop.i64" || intr == "ctpop.i32"
          narrow = intr == "ctpop.i32"
          dst = ins.dst
          if narrow && @do_peephole && ii < n && @fn_ir.val_uses != nil && @fn_ir.val_uses[dst] == 1
            ext = insts[ii]
            if ext.op == :zext && ext.ty == LLTY_I64 && ext.ty2 == LLTY_I32 && ext.k0 == LLOP_VAL && ext.v0 == dst
              dst = ext.dst
              ii += 1
          rn = reg_op_raw(R_X9, cargs[0][1], cargs[0][2])
          rd = dst_reg64(dst)
          emit_word_popcount(rd, rn, narrow)
          commit_dst64(dst, rd)
        elsif @do_peephole && (intr == "fshl.i32" || intr == "fshr.i32" || intr == "fshl.i64" || intr == "fshr.i64") && try_funnel_shift?(ins)
          next
        elsif intr == "fshl.i32" || intr == "fshr.i32"
          load_op64(R_X9,  cargs[0][1], cargs[0][2], LLTY_I32)
          load_op64(R_X10, cargs[1][1], cargs[1][2], LLTY_I32)
          load_op64(R_X11, cargs[2][1], cargs[2][2], LLTY_I32)
          a.lsl_xi(R_X9, R_X9, 32)
          a.orr_r(R_X9, R_X9, R_X10)
          a.and_xi(R_X11, R_X11, 31)
          if intr == "fshl.i32"
            a.lsl_x(R_X9, R_X9, R_X11)
            a.lsr_xi(R_X9, R_X9, 32)
          else
            a.lsr_x(R_X9, R_X9, R_X11)
            a.uxtw(R_X9, R_X9)
          store_val64(ins.dst, R_X9)
        elsif intr == "fshl.i64" || intr == "fshr.i64"
          load_op64(R_X9,  cargs[0][1], cargs[0][2], LLTY_I64)
          load_op64(R_X10, cargs[1][1], cargs[1][2], LLTY_I64)
          load_op64(R_X11, cargs[2][1], cargs[2][2], LLTY_I64)
          a.and_xi(R_X11, R_X11, 63)
          l_fz = a.new_label(); l_fdn = a.new_label()
          a.cbz_x(R_X11, l_fz)
          a.movz_x(R_X16, 64)
          a.sub_r(R_X16, R_X16, R_X11)
          if intr == "fshl.i64"
            a.lsl_x(R_X9,  R_X9,  R_X11)
            a.lsr_x(R_X10, R_X10, R_X16)
            a.orr_r(R_X9, R_X9, R_X10)
            a.b(l_fdn)
            a.bind(l_fz)
          else
            a.lsr_x(R_X10, R_X10, R_X11)
            a.lsl_x(R_X9,  R_X9,  R_X16)
            a.orr_r(R_X9, R_X9, R_X10)
            a.b(l_fdn)
            a.bind(l_fz)
            a.mov_r(R_X9, R_X10)
          a.bind(l_fdn)
          store_val64(ins.dst, R_X9)
        elsif intr == "sqrt.f64" || intr == "fabs.f64" || intr == "ceil.f64" || intr == "floor.f64" || intr == "trunc.f64" || intr == "round.f64" || intr == "roundeven.f64"
          r0 = reg_op_fp(R_D0, cargs[0][1], cargs[0][2], LLTY_F64)
          rd = dst_reg_fp(ins.dst)
          a.fsqrt_d(rd, r0)  if intr == "sqrt.f64"
          a.fabs_d(rd, r0)   if intr == "fabs.f64"
          a.frintp_d(rd, r0) if intr == "ceil.f64"
          a.frintm_d(rd, r0) if intr == "floor.f64"
          a.frintz_d(rd, r0) if intr == "trunc.f64"
          a.frinta_d(rd, r0) if intr == "round.f64"
          a.frintn_d(rd, r0) if intr == "roundeven.f64"
          store_val_f64(ins.dst, rd)
        elsif intr == "sqrt.f32" || intr == "fabs.f32" || intr == "ceil.f32" || intr == "floor.f32" || intr == "trunc.f32" || intr == "round.f32" || intr == "roundeven.f32"
          r0 = reg_op_fp(R_D0, cargs[0][1], cargs[0][2], LLTY_F32)
          rd = dst_reg_fp(ins.dst)
          a.fsqrt_s(rd, r0)  if intr == "sqrt.f32"
          a.fabs_s(rd, r0)   if intr == "fabs.f32"
          a.frintp_s(rd, r0) if intr == "ceil.f32"
          a.frintm_s(rd, r0) if intr == "floor.f32"
          a.frintz_s(rd, r0) if intr == "trunc.f32"
          a.frinta_s(rd, r0) if intr == "round.f32"
          a.frintn_s(rd, r0) if intr == "roundeven.f32"
          store_val_f64(ins.dst, rd)
        elsif intr == "fmuladd.f64" || intr == "fma.f64" || intr == "fmuladd.f32" || intr == "fma.f32"
          ty = cargs[0][0]
          r0 = reg_op_fp(R_D0, cargs[0][1], cargs[0][2], ty)
          r1 = reg_op_fp(R_D1, cargs[1][1], cargs[1][2], ty)
          r2 = reg_op_fp(R_D2, cargs[2][1], cargs[2][2], ty)
          rd = dst_reg_fp(ins.dst)
          if ty == LLTY_F32
            a.fmadd_s(rd, r0, r1, r2)
          else
            a.fmadd_d(rd, r0, r1, r2)
          store_val_f64(ins.dst, rd)
        elsif intr == "minimum.f64" || intr == "maximum.f64" || intr == "minnum.f64" || intr == "maxnum.f64" || intr == "minimumnum.f64" || intr == "maximumnum.f64"
          load_op_f64(R_D0, cargs[0][1], cargs[0][2])
          load_op_f64(R_D1, cargs[1][1], cargs[1][2])
          if intr == "minimumnum.f64" || intr == "minnum.f64"
            a.fminnm_d(R_D0, R_D0, R_D1)
          elsif intr == "maximumnum.f64" || intr == "maxnum.f64"
            a.fmaxnm_d(R_D0, R_D0, R_D1)
          elsif intr == "minimum.f64"
            a.fmin_d(R_D0, R_D0, R_D1)
          else
            a.fmax_d(R_D0, R_D0, R_D1)
          store_val_f64(ins.dst, R_D0)
        elsif intr == "minimum.f32" || intr == "maximum.f32" || intr == "minnum.f32" || intr == "maxnum.f32" || intr == "minimumnum.f32" || intr == "maximumnum.f32"
          load_op_f32(R_D0, cargs[0][1], cargs[0][2])
          load_op_f32(R_D1, cargs[1][1], cargs[1][2])
          if intr == "minimumnum.f32" || intr == "minnum.f32"
            a.fminnm_s(R_D0, R_D0, R_D1)
          elsif intr == "maximumnum.f32" || intr == "maxnum.f32"
            a.fmaxnm_s(R_D0, R_D0, R_D1)
          elsif intr == "minimum.f32"
            a.fmin_s(R_D0, R_D0, R_D1)
          else
            a.fmax_s(R_D0, R_D0, R_D1)
          store_val_f64(ins.dst, R_D0)
        elsif intr == "fptosi.sat.i64.f64" || intr == "fptosi.sat.i32.f64" || intr == "fptoui.sat.i64.f64" || intr == "fptoui.sat.i32.f64"
          load_op_f64(R_D0, cargs[0][1], cargs[0][2])
          a.fcvtzs_x_d(R_X9, R_D0) if intr == "fptosi.sat.i64.f64"
          a.fcvtzs_w_d(R_X9, R_D0) if intr == "fptosi.sat.i32.f64"
          a.fcvtzu_x_d(R_X9, R_D0) if intr == "fptoui.sat.i64.f64"
          a.fcvtzu_w_d(R_X9, R_D0) if intr == "fptoui.sat.i32.f64"
          store_val64(ins.dst, R_X9)
        elsif intr == "fptosi.sat.i64.f32" || intr == "fptosi.sat.i32.f32" || intr == "fptoui.sat.i64.f32" || intr == "fptoui.sat.i32.f32"
          load_op_f32(R_D0, cargs[0][1], cargs[0][2])
          a.fcvtzs_x_s(R_X9, R_D0) if intr == "fptosi.sat.i64.f32"
          a.fcvtzs_w_s(R_X9, R_D0) if intr == "fptosi.sat.i32.f32"
          a.fcvtzu_x_s(R_X9, R_D0) if intr == "fptoui.sat.i64.f32"
          a.fcvtzu_w_s(R_X9, R_D0) if intr == "fptoui.sat.i32.f32"
          store_val64(ins.dst, R_X9)
        elsif intr == "frameaddress.p0"
          a.mov_r(R_X9, R_FP)
          store_val64(ins.dst, R_X9)
        elsif intr == "threadlocal.address.p0"
          # This intrinsic makes the function non-leaf. Arguments already
          # have homes, so the TLV thunk can leave its result in x0.
          # A hoisted TLS address already lives in x28. Use it as the
          # base directly, keeping the load inside the loop.
          base = R_X0
          if @fn_ir.uses_ic && @ic_offset == 0 && cargs[0][1] == LLOP_SYM && cargs[0][2] == @fn_ir.ic_sym_id
            base = R_X28
          else
            load_op64(R_X0, cargs[0][1], cargs[0][2], LLTY_PTR)
          if @do_peephole && ii < n && @fn_ir.val_uses[ins.dst] == 1
            mem = insts[ii]
            if mem.op == :load && mem.k0 == LLOP_VAL && mem.v0 == ins.dst && mem.ty > 0 && mem.ty <= LLTY_PTR && !mem.guarded_access?()
              consumed = emit_integer_load(mem, insts, ii + 1, base, mem.v2, -1, 0)
              if consumed > 0
                ii += consumed
                next
          store_val64(ins.dst, base)
        elsif intr == "sin.f64" || intr == "cos.f64" || intr == "tan.f64" || intr == "exp.f64" || intr == "log.f64"
          load_op_f64(R_D0, cargs[0][1], cargs[0][2])
          fn_m = intr.slice(0, intr.size() - 4)
          @mod_info.intern_sym(fn_m, LLSYM_EXT_FN)
          a.bl_sym(@is_macho ? ("_" + fn_m) : fn_m)
          store_val_f64(ins.dst, R_D0)
        elsif intr == "pow.f64"
          load_op_f64(R_D0, cargs[0][1], cargs[0][2])
          load_op_f64(R_D1, cargs[1][1], cargs[1][2])
          @mod_info.intern_sym("pow", LLSYM_EXT_FN)
          a.bl_sym(@is_macho ? "_pow" : "pow")
          store_val_f64(ins.dst, R_D0)
        elsif intr == "sin.f32" || intr == "cos.f32" || intr == "tan.f32" || intr == "exp.f32" || intr == "log.f32"
          load_op_f32(R_D0, cargs[0][1], cargs[0][2])
          fn_m = intr.slice(0, intr.size() - 4) + "f"
          @mod_info.intern_sym(fn_m, LLSYM_EXT_FN)
          a.bl_sym(@is_macho ? ("_" + fn_m) : fn_m)
          store_val_f64(ins.dst, R_D0)
        elsif intr == "pow.f32"
          load_op_f32(R_D0, cargs[0][1], cargs[0][2])
          load_op_f32(R_D1, cargs[1][1], cargs[1][2])
          @mod_info.intern_sym("powf", LLSYM_EXT_FN)
          a.bl_sym(@is_macho ? "_powf" : "powf")
          store_val_f64(ins.dst, R_D0)
        elsif intr == "memcpy.p0.p0.i64" || intr == "memmove.p0.p0.i64"
          load_op64(R_X0, cargs[0][1], cargs[0][2], LLTY_PTR)
          load_op64(R_X1, cargs[1][1], cargs[1][2], LLTY_PTR)
          load_op64(R_X2, cargs[2][1], cargs[2][2], LLTY_I64)
          fn_m = intr == "memcpy.p0.p0.i64" ? "memcpy" : "memmove"
          @mod_info.intern_sym(fn_m, LLSYM_EXT_FN)
          a.bl_sym(@is_macho ? ("_" + fn_m) : fn_m)
        elsif intr == "memset.p0.i64"
          if ll_is_inline_zero_memset?(ins)
            load_op64(R_X10, cargs[0][1], cargs[0][2], LLTY_PTR)
            zlen = cargs[2][2]
            zoff = 0
            while zoff < zlen
              a.str_x(R_XZR, R_X10, zoff)
              zoff += 8
          elsif inline_byte_fill?(ins)
            dst = reg_op64(R_X10, cargs[0][1], cargs[0][2], LLTY_PTR)
            # DUP reads only the low byte, including from a promoted GPR.
            byte = reg_op_raw(R_X9, cargs[1][1], cargs[1][2])
            a.dup_16b_g(R_D16, byte)
            size = cargs[2][2]
            a.stp_q(R_D16, R_D16, dst) if size >= 32
            a.stp_q(R_D16, R_D16, dst, 32) if size == 64
            a.str_q(R_D16, dst, size - 16) if (size & 16) != 0
          else
            load_op64(R_X0, cargs[0][1], cargs[0][2], LLTY_PTR)
            load_op64(R_X1, cargs[1][1], cargs[1][2], LLTY_I8)
            a.uxtb_x(R_X1, R_X1)
            load_op64(R_X2, cargs[2][1], cargs[2][2], LLTY_I64)
            @mod_info.intern_sym("memset", LLSYM_EXT_FN)
            a.bl_sym(@is_macho ? "_memset" : "memset")
        elsif intr == "trap" || intr == "debugtrap"
          a.brk(1)
        elsif !ll_hint_intrinsic?(intr)
          raise "Cinder arm64: unsupported intrinsic llvm." + intr + " in " + @fn_ir.name
      elsif op == :call_asm
        tmpl = ins.extra[0]
        aargs = ins.extra[1]
        if tmpl == "" && aargs.size() >= 1 && ins.dst >= 0
          # Zero-cost compiler barrier (`asm sideeffect "", "=r,0"`) without clobbering x19..x28!
          load_op64(R_X9, aargs[0][1], aargs[0][2], LLTY_I64)
          store_val64(ins.dst, R_X9)
        else
          # Evaluate inputs into caller-saved x0..x7 BEFORE spilling promoted x19..x26!
          ai = 0
          while ai < aargs.size() && ai < 8
            load_op64(ai, aargs[ai][1], aargs[ai][2], LLTY_I64)
            ai += 1
          body = @direct_asm != nil ? @direct_asm[ins.dst] : nil
          if body != nil
            # Inputs are already in x0..x7. The verified template writes
            # only caller-saved scratch registers and its final x0 result.
            A64AsmState.new(a).assemble_text(body)
            store_val64(ins.dst, R_X0)
          else
            ng_cs = @used_cs_g.size()
            if ng_cs > 0
              csi = 0
              while csi < ng_cs
                a.str_x(@used_cs_g[csi], R_SP, @asm_spill_off + csi * 8, R_X17)
                csi += 1
            ai = 0
            while ai < aargs.size() && ai < 8
              a.mov_r(20 + ai, ai)
              ai += 1
            op_regs = [19, 20, 21, 22, 23, 24, 25, 26, 27, 28]
            st = A64AsmState.new(a)
            st.assemble_text(a64_asm_unescape(tmpl, op_regs))
            a.mov_r(R_X9, R_X19) if ins.dst >= 0
            if ng_cs > 0
              csi = 0
              while csi < ng_cs
                a.ldr_x(@used_cs_g[csi], R_SP, @asm_spill_off + csi * 8, R_X17)
                csi += 1
            store_val64(ins.dst, R_X9) if ins.dst >= 0
      elsif op == :call && @has_fp8 && ins.dst >= 0 && ins.k0 == LLOP_SYM && ins.extra.size() == 1 && ll_fp8_converter_kind(@mod_info.sym_list[ins.v0]) != 0
        # The runtime's FP8 converters (core/runtime/arrays.w) as FEAT_FP8
        # instructions; same results as the calls, bit for bit.
        kind = ll_fp8_converter_kind(@mod_info.sym_list[ins.v0])
        e4m3 = kind == 1 || kind == 3
        load_op64(R_X9, ins.extra[0][1], ins.extra[0][2], LLTY_I64)
        if kind <= 2
          a.movz_x(R_X10, e4m3 ? 1 : 0)
          a.msr_fpmr(R_X10)
          a.fmov_d_x(R_D1, R_X9)
          a.f1cvtl_8h(R_D0, R_D1)
          a.fcvt_d_h(R_D0, R_D0)
          a.fmov_x_d(R_X9, R_D0)
        else
          a.movz_x(R_X10, e4m3 ? 0x40 : 0)
          a.msr_fpmr(R_X10)
          a.fmov_d_x(R_D1, R_X9)
          a.fcvtxn_s_d(R_D1, R_D1)
          a.fcvtn_8b_4s(R_D0, R_D1, R_D1)
          a.umov_w_b(R_X9, R_D0, 0)
        store_val64(ins.dst, R_X9)
      elsif op == :call
        return emit_tail_dispatch(ins) if @tail_leaf
        cargs = ins.extra
        slab_puts_off = -1
        if @do_peephole && ins.dst < 0 && ins.k0 == LLOP_SYM && @mod_info.sym_list[ins.v0] == "w_puts" && cargs.size() == 1 && cargs[0][1] == LLOP_IMM
          slab_puts_off = ll_slab_puts_offset(@mod_info, @rodata_buf, cargs[0][2])
        if slab_puts_off >= 0
          a.addr_sym_local(R_X0, "__static_slab", slab_puts_off)
          @mod_info.intern_sym("puts", LLSYM_EXT_FN)
          a.bl_sym(@is_macho ? "_puts" : "puts")
        else
          # Stage stack arguments FIRST, then FP regs (`d0..d7`),
          # then indirect callee (`x16`), GPR regs (`x0..x7`), and `sret` (`x8`)!
          # On Apple ARM64 (Darwin AAPCS64), ALL variadic (`...`) arguments after `va_fixed` go on the stack, each in
          # at least one 8-byte slot. Fixed stack arguments use their own size and alignment there.
          # A stacked i128 always has 16-byte size and alignment.
          va_fixed = (@is_macho && ins.ty2 >= 0) ? ins.ty2 : 1000000
          direct = direct_gpr_args?(ins)
          reg_g_ops = direct ? cargs : []
          reg_f_ops = direct ? nil : []
          sret_op = nil
          st_off = 0
          # A forwarded first argument is already in X0 or V0.
          first_arg = prepared ? cargs.size() : (forwarded ? 1 : 0)
          ai = direct ? cargs.size() : first_arg
          forwarded = false
          while ai < cargs.size()
            ca = cargs[ai]
            aty = ca[0]
            if aty == LLTY_SRET
              sret_op = ca
            elsif aty == LLTY_I128
              # Keep the list indexed by register, with holes for alignment
              # and for the high register written by load_op128.
              first_g = wide_arg_start(reg_g_ops.size())
              if ai < va_fixed && first_g <= 6
                reg_g_ops.push(nil) if first_g > reg_g_ops.size()
                reg_g_ops.push(ca)
                reg_g_ops.push(nil)
              else
                reg_g_ops.push(nil) if reg_g_ops.size() == 7
                st_off = (st_off + 15) & -16
                load_op128(R_X9, R_X10, ca[1], ca[2])
                a.str_x(R_X9, R_SP, st_off, R_X17)
                a.str_x(R_X10, R_SP, st_off + 8, R_X17)
                st_off += 16
            elsif ai >= va_fixed
              st_off = (st_off + 7) & -8
              if aty == LLTY_F64 || aty == LLTY_F32 || aty == LLTY_F16
                load_op_fp_any(R_D16, ca[1], ca[2], aty)
                a.str_d(R_D16, R_SP, st_off, R_X17)
              else
                load_op64(R_X9, ca[1], ca[2], aty)
                a.str_x(R_X9, R_SP, st_off, R_X17)
              st_off += 8
            elsif aty == LLTY_F64 || aty == LLTY_F32 || aty == LLTY_F16
              if reg_f_ops.size() < 8
                reg_f_ops.push(ca)
              else
                sz = stack_arg_size(aty)
                st_off = (st_off + sz - 1) & (0 - sz)
                load_op_fp_any(R_D16, ca[1], ca[2], aty)
                if sz == 4
                  a.str_s(R_D16, R_SP, st_off, R_X17)
                elsif sz == 2
                  a.str_h_fp(R_D16, R_SP, st_off, R_X17)
                else
                  a.str_d(R_D16, R_SP, st_off, R_X17)
                st_off += sz
            else
              if reg_g_ops.size() < 8
                reg_g_ops.push(ca)
              else
                sz = stack_arg_size(aty)
                st_off = (st_off + sz - 1) & (0 - sz)
                load_op64(R_X9, ca[1], ca[2], aty)
                if sz == 1
                  a.strb(R_X9, R_SP, st_off, R_X17)
                elsif sz == 2
                  a.strh(R_X9, R_SP, st_off, R_X17)
                elsif sz == 4
                  a.str_w(R_X9, R_SP, st_off, R_X17)
                else
                  a.str_x(R_X9, R_SP, st_off, R_X17)
                st_off += sz
            ai += 1
          # Load FP register args FIRST (since `load_op_fp_any` uses R_X16 for FP imm materialization!)
          fi = 0
          while reg_f_ops != nil && fi < reg_f_ops.size()
            load_op_fp_any(fi, reg_f_ops[fi][1], reg_f_ops[fi][2], reg_f_ops[fi][0])
            fi += 1
          # A scalar target outside the argument bank can stay in
          # its home through BLR. Otherwise use IP0 before the shuffle.
          target_reg = R_X16
          if ins.k0 != LLOP_SYM
            reg = direct && !ins.clobbers_operand_regs?() ? @slot_reg_g[@fn_ir.val_slot[ins.v0]] : nil
            if reg != nil && reg >= R_X8
              target_reg = reg
            else
              load_op64(R_X16, ins.k0, ins.v0, LLTY_PTR)
          native = ins.k0 == LLOP_SYM ? @mod_info.native_calls : nil
          kind = native != nil ? native[ins.v0] : nil
          # On a hit the first argument replaces the selector in x1.
          # A literal selector can be materialized only on a miss. Zero-arg
          # specializations may inspect x1 themselves (notably to_f).
          deferred_name = nil
          if direct && (kind == 1 || kind == 2 || kind == 3) && cargs.size() == kind + 3
            deferred_name = cargs[1][2] if cargs[1][0] == LLTY_I64 && cargs[1][1] == LLOP_IMM
          # A one-argument hit needs the receiver and argument in x0/x1.
          # The biased TLS slot already lives in x28. Materialize the
          # runtime's selector, x2 and x3 only on a miss. Array probes
          # and arbitrary cache pointers still need the ordinary ABI.
          direct_hit = false
          if kind == 1 && deferred_name != nil && @ic_offset > 0 && !array_reader?(deferred_name) && ins.ty == LLTY_I64
            slot = cargs[3]
            if cargs[0][0] == LLTY_I64 && cargs[2][0] == LLTY_I64 && slot[0] == LLTY_PTR && slot[1] == LLOP_VAL
              direct_hit = @slot_reg_g[@fn_ir.val_slot[slot[2]]] == R_X28
          literal = nil
          if direct && @do_peephole && ins.k0 == LLOP_SYM && @mod_info.sym_list[ins.v0] == "w_strbuf_append"
            literal = append_literal_bytes(ins)
          gi = direct_hit ? 2 : (literal != nil ? 0 : reg_g_ops.size() - 1)
          while gi >= first_arg
            ca = reg_g_ops[gi]
            if ca != nil && (gi != 1 || deferred_name == nil)
              if ca[0] == LLTY_I128
                load_op128(gi, gi + 1, ca[1], ca[2])
              else
                load_op64(direct_hit && gi == 2 ? R_X1 : gi, ca[1], ca[2], ca[0])
            gi -= 1
          if sret_op != nil
            load_op64(R_X8, sret_op[1], sret_op[2], LLTY_PTR)

          a.site = ins.at
          if ins.k0 == LLOP_SYM
            cal_nm = @mod_info.sym_list[ins.v0]
            sym = @is_macho ? ("_" + cal_nm) : cal_nm
            handled = kind != nil && try_native_call?(ins, sym, kind, insts, ii, deferred_name, direct_hit)
            if literal != nil
              emit_append_literal(ins, literal, sym)
              next if ins.dst < 0 || @fn_ir.val_uses[ins.dst] == 0
            elsif !handled
              a.mov_imm64(R_X1, deferred_name) if deferred_name != nil
              if @sibling_exit && direct && kind == nil && ii + 1 == n && sibling_join?(bid, ins, insts[ii])
                a.site = nil
                restore_frame()
                a.b_sym(sym)
                return nil
              a.bl_sym(sym)
          else
            a.blr(target_reg)
          a.site = nil

          if ins.dst >= 0 && ins.ty != LLTY_VOID
            # Preserve side effects but leave a dead result in the ABI register.
            next if @do_peephole && @fn_ir.val_uses != nil && @fn_ir.val_uses[ins.dst] == 0
            return nil if @do_peephole && @opt_cfg.opt_level >= 3 && return_tagged_call?(ins, insts, ii)
            forwarded = @do_peephole && ii < n && forward_scalar?(ins, insts[ii])
            next if forwarded
            if plan && pending == nil && ii < n && (ins.ty == LLTY_I64 || ins.ty == LLTY_PTR) && @fn_ir.val_uses[ins.dst] > 0
              machine = lla64_machine_region(self, insts, ii, ins.dst, local_latch ? -1 : bid)
              next if machine != nil
            if @do_peephole && ii + 2 == n && zero_branch?(insts[ii], insts[ii + 1])
              cmp = insts[ii]
              if cmp.ty == ins.ty && cmp.k0 == LLOP_VAL && cmp.v0 == ins.dst && @fn_ir.val_uses[ins.dst] == 1
                emit_conditional_edge(bid, insts[ii + 1], lla64_icmp_cc(cmp.pred), R_X0)
                return nil
            if ins.ty == LLTY_I128
              store_val128(ins.dst, R_X0, R_X1)
            elsif ins.ty == LLTY_HFA2D
              off_h = slot_sp_off(ins.dst)
              a.str_d(R_D0, R_SP, off_h, R_X17)
              a.str_d(R_D1, R_SP, off_h + 8, R_X17)
            elsif ins.ty == LLTY_HFA4D
              off_h = slot_sp_off(ins.dst)
              a.str_d(R_D0, R_SP, off_h, R_X17)
              a.str_d(R_D1, R_SP, off_h + 8, R_X17)
              a.str_d(R_D2, R_SP, off_h + 16, R_X17)
              a.str_d(R_D3, R_SP, off_h + 24, R_X17)
            elsif ins.ty == LLTY_F64 || ins.ty == LLTY_F32 || ins.ty == LLTY_F16
              store_val_f64(ins.dst, R_D0)
            else
              store_val64(ins.dst, R_X0)
      elsif op == :br
        if @return_ready
          emit_return()
          next
        succ_bid = ins.v0
        if @call_region != nil
          if succ_bid == @fallthrough_bid
            emit_phi_moves_for_edge(bid, succ_bid)
          else
            a.b(@call_region.target(bid, succ_bid))
          next
        if !prepared
          next if @do_peephole && succ_bid != @fallthrough_bid && try_phi_return?(bid, @fn_ir.blocks[succ_bid])
          emit_phi_moves_for_edge(bid, succ_bid) if @fn_ir.blocks[succ_bid].phis.size() > 0
        next if local_latch
        next if @do_peephole && succ_bid < bid && try_rotate_latch?(bid, succ_bid)
        a.b(@blk_labels[succ_bid]) if succ_bid != @fallthrough_bid
      elsif op == :cond_br
        rc = reg_op_i1(R_X9, ins.k0, ins.v0)
        emit_conditional_edge(bid, ins, CC_NE, rc)
      elsif op == :switch
        # reg_op64 already canonicalizes narrow values and reuses
        # promoted 64-bit operands without a move.
        key = reg_op64(R_X9, ins.k0, ins.v0, ins.ty)
        miss = nil
        if @do_peephole && @opt_cfg.opt_level >= 3
          bits = sparse_switch_mask(ins)
          next if bits == nil && try_branch_table?(bid, ins, key)
          next if bits == nil && try_split_switch?(bid, ins, key)
          if bits != nil
            a.lsr_x(R_X10, reg_op64(R_X10, LLOP_IMM, bits), key)
            # An empty default moved next to the join has no PHI moves.
            direct = @sparse_defaults != nil && @sparse_defaults[bid] != nil
            next if direct && try_sparse_latch?(ins, key, @sparse_defaults[bid])
            miss = a.new_label()
            a.tbz(R_X10, 0, direct ? @blk_labels[ins.v1] : miss)
        cases = ins.extra
        ci = 0
        while ci < cases.size()
          cv = cases[ci][0]
          cv = cv & 0xFFFFFFFF if ins.ty == LLTY_I32
          cv = cv & 0xFFFF     if ins.ty == LLTY_I16
          cv = cv & 0xFF       if ins.ty == LLTY_I8
          cb = cases[ci][1]
          if cv >= 0 && cv <= 4095
            a.cmp_i(key, cv)
          else
            a.mov_imm64(R_X10, cv)
            a.cmp_r(key, R_X10)
          target = branch_target_label(bid, cb)
          if miss != nil && @fn_ir.blocks.size() < 2000
            a.b_cond(CC_EQ, target)
          else
            a.b_cond_far(CC_EQ, target)
          ci += 1
        a.bind(miss) if miss != nil
        if ins.v1 == @fallthrough_bid
          emit_phi_moves_for_edge(bid, ins.v1) if @fn_ir.blocks[ins.v1].phis.size() > 0
        else
          a.b(branch_target_label(bid, ins.v1))
      elsif op == :ret_void
        emit_return()
      elsif op == :ret
        if forwarded || @return_ready
          emit_return()
          return nil
        if ins.ty == LLTY_I128 && @wide_pairs != nil
          rs = @wide_pairs[ins.v0]
          a.mov_r(R_X0, rs)
          a.mov_r(R_X1, rs + 1)
        elsif ins.ty == LLTY_I128
          load_op128(R_X0, R_X1, ins.k0, ins.v0)
        elsif ins.ty == LLTY_F64 || ins.ty == LLTY_F32 || ins.ty == LLTY_F16
          load_op_fp_any(R_D0, ins.k0, ins.v0, ins.ty)
        else
          load_op64(R_X0, ins.k0, ins.v0, ins.ty)
        emit_return()
      elsif op == :unreachable
        a.brk(1)
      else
        raise "Cinder arm64: unsupported instruction " + op.to_s() + " in " + @fn_ir.name
    nil

  # A single inline-asm expression returning its result can use the argument
  # registers in place. No SSA values live across it. Only accept straight-line
  # GPR kernels with declared caller-saved temporaries and a final write to x0.
  -> try_emit_asm_leaf?(ins, result)
    return false if @opt_cfg.opt_level < 3 || ins.dst < 0 || result.op != :ret || result.ty != LLTY_I64
    return false if result.k0 != LLOP_VAL || result.v0 != ins.dst || ins.pred == nil
    args = ins.extra[1]
    n = args.size()
    return false if n == 0 || n != @fn_ir.n_params
    i = 0
    while i < n
      arg = args[i]
      return false if @fn_ir.param_tys[i] != LLTY_I64 || arg[1] != LLOP_VAL || arg[2] != i
      i += 1
    body = direct_asm_body(ins)
    return false if body == nil
    A64AsmState.new(@a).assemble_text(body)
    @a.ret()
    true

  # Validate the same register contract for a leaf and an embedded
  # expression. The latter stages its arguments like a call. The allocator
  # already excludes caller-saved GPRs for values live across assembly.
  -> direct_asm_body(ins)
    return nil if !@do_peephole || @opt_cfg.opt_level < 3 || ins.dst < 0 || ins.pred == nil
    args = ins.extra[1]
    n = args.size()
    return nil if n == 0 || n > 8
    constraints = ins.pred.split(",")
    return nil if constraints.size() <= n || constraints[0] != "=r"
    i = 0
    while i < n
      arg = args[i]
      return nil if arg[0] != LLTY_I64
      return nil if constraints[i + 1] != "r"
      i += 1
    scratch = {}
    i = n + 1
    while i < constraints.size()
      c = constraints[i]
      if c != "~{memory}" && c != "~{cc}"
        return nil if !c.starts_with?("~{x") || !c.ends_with?("}")
        reg = c.slice(2, c.size() - 3)
        parsed = a64_asm_parse_reg(reg)
        return nil if parsed == nil || parsed[0] < n || parsed[0] > 17
        scratch[reg] = true
      i += 1
    body = a64_asm_unescape(ins.extra[0], [0, 0, 1, 2, 3, 4, 5, 6, 7]).strip()
    return nil if body.index(";") != nil || body.index("!") != nil
    lines = body.split("\n")
    return nil if lines.size() == 0
    i = 0
    while i < lines.size()
      line = lines[i].strip()
      sep = line.index(" ")
      return nil if sep == nil
      op = line.slice(0, sep)
      operands = a64_asm_split_ops(line.slice(sep + 1, line.size() - sep - 1))
      if i == lines.size() - 1
        return nil if (op != "mov" && op != "cset") || operands.size() != 2 || operands[0] != "x0"
      elsif op == "ldp" || op == "stp"
        return nil if operands.size() != 3 || !operands[2].ends_with?("]")
        return nil if op == "ldp" && (!scratch[operands[0]] || !scratch[operands[1]])
      elsif op == "ldr" || op == "str"
        return nil if operands.size() != 2 || !operands[1].ends_with?("]")
        return nil if op == "ldr" && !scratch[operands[0]]
      elsif op == "adds" || op == "adcs" || op == "subs" || op == "sbcs"
        return nil if operands.size() != 3 || !scratch[operands[0]]
      else
        return nil
      i += 1
    body

  # Fold the second self-call of a pure integer recurrence into a backedge.
  # The first call stays in source order. Addition, multiplication and the
  # bitwise monoids are associative on wrapping i64. Restrict this to a
  # local definition with exactly the guard, base and two-call expression.
  -> try_emit_recursive_fold?
    return false if !@do_peephole || @opt_cfg.opt_level < 3 || @opt_cfg.frame_pointers || @opt_cfg.debug
    fn_ir = @fn_ir
    info = @mod_info
    return false if fn_ir.is_preserve_most || fn_ir.uses_ic || fn_ir.alloca_bytes != 0
    blocks = fn_ir.blocks
    return false if info == nil || !fn_ir.is_internal || fn_ir.n_params != 1 || blocks.size() != 3
    return false if fn_ir.param_tys[0] != LLTY_I64 || fn_ir.ret_ty != LLTY_I64
    entry = blocks[0]
    return false if entry.insts.size() != 2 || !entry.phis.empty?()
    cmp = entry.insts[0]; br = entry.insts[1]
    return false if cmp.op != :icmp || cmp.ty != LLTY_I64 || cmp.k0 != LLOP_VAL || cmp.v0 != 0 || cmp.k1 != LLOP_IMM
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst || br.v1 == br.v2 || br.v1 == 0 || br.v2 == 0
    base = blocks[br.v1]; body = blocks[br.v2]
    if base.insts.size() == 6
      tmp = base; base = body; body = tmp
    return false if !base.phis.empty?() || !body.phis.empty?() || base.insts.size() != 1 || body.insts.size() != 6
    ret = base.insts[0]
    return false if ret.op != :ret || ret.ty != LLTY_I64 || ret.k0 != LLOP_VAL || ret.v0 != 0
    ops = body.insts
    i = 0
    while i < 4
      arg = ops[i]; call = ops[i + 1]
      return false if (arg.op != :sub && arg.op != :add) || arg.ty != LLTY_I64 || arg.k0 != LLOP_VAL || arg.v0 != 0 || arg.k1 != LLOP_IMM
      return false if call.op != :call || call.ty != LLTY_I64 || call.k0 != LLOP_SYM || info.sym_list[call.v0] != fn_ir.name
      return false if call.extra == nil || call.extra.size() != 1
      actual = call.extra[0]
      return false if actual[0] != LLTY_I64 || actual[1] != LLOP_VAL || actual[2] != arg.dst
      i += 2
    fold = ops[4]; finish = ops[5]
    return false if fold.ty != LLTY_I64 || fold.k0 != LLOP_VAL || fold.v0 != ops[1].dst || fold.k1 != LLOP_VAL || fold.v1 != ops[3].dst
    return false if finish.op != :ret || finish.k0 != LLOP_VAL || finish.v0 != fold.dst
    op = fold.op
    return false if op != :add && op != :mul && op != :or && op != :xor && op != :and
    identity = op == :mul ? 1 : (op == :and ? -1 : 0)
    return false if cmp.v1 < 0 || cmp.v1 > 4095
    return false if ops[0].v1 < 0 || ops[0].v1 > 4095 || ops[2].v1 < 0 || ops[2].v1 > 4095
    # The base result is the incoming argument. Put the guard before
    # the frame so terminating calls do not touch the stack.
    stop = lla64_icmp_cc(cmp.pred)
    stop = stop ^ 1 if base.id == br.v2
    start = @a.new_label()
    again = @a.new_label()
    done = @a.new_label()
    @a.bind(start)
    @a.cmp_i(R_X0, cmp.v1)
    @a.b_cond(stop, done)
    @a.stp_pre(R_FP, R_LR, R_SP, -32)
    @a.mov_sp(R_FP, R_SP)
    @a.stp_x(R_X19, R_X20, R_SP, 16)
    @a.mov_r(R_X19, R_X0)
    @a.mov_imm64(R_X20, identity)
    @a.bind_loop(again)
    if ops[0].op == :sub
      @a.sub_i(R_X0, R_X19, ops[0].v1)
    else
      @a.add_i(R_X0, R_X19, ops[0].v1)
    @a.bl(start)
    if ops[2].op == :sub
      @a.sub_i(R_X19, R_X19, ops[2].v1)
    else
      @a.add_i(R_X19, R_X19, ops[2].v1)
    emit_fold(op, R_X20, R_X0)
    @a.cmp_i(R_X19, cmp.v1)
    @a.b_cond(stop ^ 1, again)
    emit_fold(op, R_X0, R_X19)
    @a.ldp_x(R_X19, R_X20, R_SP, 16)
    @a.ldp_post(R_FP, R_LR, R_SP, 32)
    @a.bind(done)
    @a.ret()
    true

  -> emit_fold(op, dst, x)
    if op == :add
      @a.add_r(dst, x, R_X20)
    elsif op == :mul
      @a.mul_x(dst, x, R_X20)
    elsif op == :and
      @a.and_r(dst, x, R_X20)
    elsif op == :or
      @a.orr_r(dst, x, R_X20)
    else
      @a.eor_r(dst, x, R_X20)

  # In worker(make(), a, b), the first result is already in x0.
  # Save just the live inputs across make, reload them into their final
  # argument registers and restore the link register before the tail.
  -> try_prefixed_tail?(make, worker)
    return false if @opt_cfg.opt_level < 3 || @fn_ir.has_returns_twice
    return false if make.op != :call || make.k0 != LLOP_SYM || make.ty2 >= 0 || make.extra == nil || !make.extra.empty?()
    return false if make.dst < 0 || (make.ty != LLTY_I64 && make.ty != LLTY_PTR)
    args = worker.extra
    n = args.size()
    return false if n < 2 || n > 3 || args[0][0] != make.ty || args[0][1] != LLOP_VAL || args[0][2] != make.dst
    if @mod_info.native_calls != nil
      return false if @mod_info.native_calls[make.v0] != nil || @mod_info.native_calls[worker.v0] != nil
    i = 1
    while i < n
      arg = args[i]
      return false if arg[1] != LLOP_VAL || arg[2] >= @fn_ir.n_params || arg[0] != @fn_ir.param_tys[arg[2]]
      i += 1
    first = @mod_info.sym_list[make.v0]
    second = @mod_info.sym_list[worker.v0]
    @a.stp_pre(R_FP, R_LR, R_SP, -16)
    @a.mov_sp(R_FP, R_SP)
    @a.stp_pre(args[1][2], n == 3 ? args[2][2] : R_XZR, R_SP, -16)
    @a.bl_sym(@is_macho ? ("_" + first) : first)
    @a.ldp_post(R_X1, n == 3 ? R_X2 : R_XZR, R_SP, 16)
    @a.ldp_post(R_FP, R_LR, R_SP, 16)
    @a.b_sym(@is_macho ? ("_" + second) : second)
    true

  # A forwarding wrapper needs no frame if the outgoing values can be
  # prepared in their incoming registers. Each argument may independently
  # strip tag bits or add a field offset. Extra fixed integer constants
  # must fit in the remaining argument registers.
  -> try_emit_tail_wrapper?
    return false if !@do_peephole || @opt_cfg.debug || @opt_cfg.frame_pointers || @fn_ir.is_preserve_most || @fn_ir.uses_ic || @fn_ir.alloca_bytes != 0
    return false if @fn_ir.blocks.size() != 1 || @fn_ir.blocks[0].phis.size() != 0 || @fn_ir.n_params > 8
    pi = 0
    while pi < @fn_ir.n_params
      pty = @fn_ir.param_tys[pi]
      return false if pty != LLTY_I64 && pty != LLTY_PTR
      pi += 1
    insts = @fn_ir.blocks[0].insts
    n = insts.size()
    return false if n < 2 || n > 12
    ret_i = insts[n - 1]
    call_i = insts[n - 2]
    return try_emit_asm_leaf?(call_i, ret_i) if n == 2 && call_i.op == :call_asm
    return false if call_i.op != :call || call_i.ty2 >= 0 || call_i.k0 != LLOP_SYM || call_i.extra == nil || call_i.extra.size() < @fn_ir.n_params || call_i.extra.size() > 8
    # A jump leaves no return address in this function to find the call by.
    return false if call_i.at != nil
    if ret_i.op == :ret
      return false if ret_i.ty != LLTY_I64 && ret_i.ty != LLTY_PTR
      return false if ret_i.k0 != LLOP_VAL || ret_i.v0 != call_i.dst || (call_i.ty != LLTY_I64 && call_i.ty != LLTY_PTR)
      return true if n == 3 && try_prefixed_tail?(insts[0], call_i)
    elsif ret_i.op != :ret_void
      return false
    alias_p = {}
    pi = 0
    while pi < @fn_ir.n_params
      alias_p[pi] = pi
      pi += 1
    # Once a chain changes a register, later uses must read its latest
    # value, including the final call. Reject forks and stale aliases
    # before emitting any code.
    latest = {}
    ii = 0
    while ii < n - 2
      ins = insts[ii]
      return false if ins.k0 != LLOP_VAL || (ins.ty != LLTY_I64 && ins.ty != LLTY_PTR)
      reg = alias_p[ins.v0]
      return false if reg == nil || (latest[reg] != nil && latest[reg] != ins.v0)
      if ins.op == :and || ins.op == :add || ins.op == :sub
        return false if ins.ty != LLTY_I64 || ins.k1 != LLOP_IMM
        return false if ins.op != :and && (ins.v1 < 0 || ins.v1 >= 4096)
        latest[reg] = ins.dst
      elsif ins.op == :ptrtoint || ins.op == :inttoptr || ins.op == :copy || ins.op == :bitcast
        latest[reg] = ins.dst if latest[reg] != nil
      else
        return false
      alias_p[ins.dst] = reg
      ii += 1
    ai = 0
    while ai < call_i.extra.size()
      ca = call_i.extra[ai]
      return false if ca[0] != LLTY_I64 && ca[0] != LLTY_PTR
      if ai < @fn_ir.n_params
        return false if ca[1] != LLOP_VAL || alias_p[ca[2]] != ai
        return false if latest[ai] != nil && latest[ai] != ca[2]
      elsif ca[1] != LLOP_IMM
        return false
      ai += 1
    ii = 0
    while ii < n - 2
      ins = insts[ii]
      reg = alias_p[ins.v0]
      if ins.op == :and
        @a.and_xi(reg, reg, ins.v1)
      elsif ins.op == :add
        @a.add_i(reg, reg, ins.v1)
      elsif ins.op == :sub
        @a.sub_i(reg, reg, ins.v1)
      ii += 1
    ai = @fn_ir.n_params
    while ai < call_i.extra.size()
      @a.mov_imm64(ai, call_i.extra[ai][2])
      ai += 1
    cal_nm = @mod_info.sym_list[call_i.v0]
    if @mod_info.native_calls != nil && @mod_info.native_calls[call_i.v0] == :gcd && lla64_binary_i64_signature?(call_i)
      cal_nm = LLA64_GCD_NAME
    if @mod_info.native_calls != nil && @mod_info.native_calls[call_i.v0] == :to_float && call_i.ty == LLTY_I64 && call_i.ty2 < 0 && call_i.extra.size() == 1 && call_i.extra[0][0] == LLTY_I64
      # A forwarding wrapper (e.g. Integer#to_f) can convert any
      # signed 48-bit payload exactly. Tail-call on all other tags.
      slow = @a.new_label()
      @a.asr_xi(R_X9, R_X0, 48)
      @a.cmn_i(R_X9, 6)
      @a.b_cond(CC_NE, slow)
      @a.sbfx_x(R_X9, R_X0, 0, 48)
      @a.scvtf_d_x(R_D0, R_X9)
      @a.fmov_x_d(R_X0, R_D0)
      @a.movz_x(R_X9, 1, 3)
      @a.add_r(R_X0, R_X0, R_X9)
      @a.ret()
      @a.bind(slow)
    @a.b_sym(@is_macho ? ("_" + cal_nm) : cal_nm)
    true

  # Delay the frame until the slow successor of a guarded tail call.
  # The prefix is straight-line, possibly with a second short-circuit
  # comparison. No PHIs, side entrances or stack arguments are allowed.
  # Reserve x0..x7 for the original arguments until both guards pass.
  -> guarded_tail_prefix
    blocks = @fn_ir.blocks
    return nil if blocks.size() < 3 || @fn_ir.n_params > 8 || @omit_frame || @opt_cfg.debug || @opt_cfg.frame_pointers
    return nil if @fn_ir.is_preserve_most || @fn_ir.uses_ic || @has_returns_twice || @has_tls_call
    return nil if @fn_ir.ret_ty != LLTY_I64 && @fn_ir.ret_ty != LLTY_PTR
    head = blocks[0].insts
    n = head.size()
    return nil if n < 2 || n > 14 || head[n - 1].op != :cond_br
    br = head[n - 1]
    slow = br.v1 == 1 ? br.v2 : br.v1
    return nil if (br.v1 != 1 && br.v2 != 1) || (slow != 2 && slow != 3) || slow >= blocks.size()
    return nil if !blocks[slow].phis.empty?()
    # Blocks are numbered by first reference. The miss can precede
    # the worker even when the worker comes first in the source.
    fast = slow - 1
    if slow == 2 && blocks.size() > 3 && blocks[1].insts.size() == 2 && blocks[1].insts[1].op == :cond_br
      fast = 3
    guards = fast == 1 ? 1 : 2
    body = blocks[fast].insts
    m = body.size()
    return nil if m < 2 || m > 6
    call = body[m - 2]
    result = body[m - 1]
    return nil if call.op != :call || call.k0 != LLOP_SYM || call.ty2 >= 0 || call.extra == nil || call.extra.size() > 8
    return nil if result.op != :ret || result.k0 != LLOP_VAL || result.v0 != call.dst || call.ty != @fn_ir.ret_ty
    return nil if @mod_info.native_calls != nil && @mod_info.native_calls[call.v0] != nil
    incoming = ll_incoming_counts(blocks)
    bi = 0
    return nil if incoming[fast] != 1 || !blocks[fast].phis.empty?()
    while bi < guards
      return nil if incoming[bi] != (bi == 0 ? 0 : 1) || !blocks[bi].phis.empty?()
      bi += 1

    regs = {}
    i = 0
    while i < @fn_ir.n_params
      ty = @fn_ir.param_tys[i]
      return nil if ty != LLTY_I64 && ty != LLTY_PTR
      regs[i] = i
      i += 1
    # Build the whole plan before committing a single instruction.
    uses = @fn_ir.val_uses || ll_count_uses(@fn_ir)
    prefix = []
    return nil if !guarded_ops?(head, n - 2, regs, prefix, uses)
    tests = []
    bi = 0
    while bi < guards
      ops = blocks[bi].insts
      return nil if bi > 0 && ops.size() != 2
      cmp = ops[ops.size() - 2]
      branch = ops[ops.size() - 1]
      return nil if cmp.op != :icmp || cmp.ty != LLTY_I64 || cmp.k0 != LLOP_VAL || regs[cmp.v0] == nil
      return nil if branch.op != :cond_br || branch.k0 != LLOP_VAL || branch.v0 != cmp.dst || uses[cmp.dst] != 1
      return nil if cmp.k1 != LLOP_IMM && (cmp.k1 != LLOP_VAL || regs[cmp.v1] == nil)
      return nil if cmp.k1 == LLOP_IMM && (cmp.v1 < 0 || cmp.v1 > (bi == 0 ? 4095 : 31))
      cc = lla64_icmp_cc(cmp.pred)
      hit = bi + 1 == guards ? fast : bi + 1
      if branch.v2 == hit && branch.v1 == slow
        cc = cc ^ 1
      elsif branch.v1 != hit || branch.v2 != slow
        return nil
      tests.push([cmp, cc])
      bi += 1

    # Only definitions used beyond the guard need their normal homes.
    live = Array.new(@fn_ir.n_vals, 0)
    bi = slow
    while bi < blocks.size()
      blocks[bi].add_uses(live) if bi != fast
      bi += 1
    saves = []
    prefix.each ->(step)
      dst = step[0].dst
      if live[dst] > 0
        sl = @fn_ir.val_slot[dst]
        r = @slot_reg_g[sl]
        # The guard uses x9..x15. All parameters are scalar words in
        # x0..x7 and there is no indirect result, so x8 is also free
        # across the prologue. Restore these homes only on the miss.
        return nil if sl < 0 || (r != nil && r < R_X19 && (r < @fn_ir.n_params || r > R_X8))
        saves.push([dst, regs[dst]])
    tail = []
    return nil if !guarded_ops?(body, m - 2, regs, tail, uses)
    i = 0
    while i < call.extra.size()
      arg = call.extra[i]
      return nil if arg[0] != LLTY_I64 && arg[0] != LLTY_PTR
      # Moves run from low to high, with no argument cycle.
      return nil if arg[1] != LLOP_IMM && (arg[1] != LLOP_VAL || regs[arg[2]] == nil || regs[arg[2]] < i)
      i += 1
    [slow, regs, prefix, tests, tail, call, saves, fast]

  # Assign only volatile registers. Collapse a private field address
  # and its signed extension into one load, never replay it on a miss.
  -> guarded_ops?(ops, n, regs, steps, uses)
    i = 0
    while i < n
      ins = ops[i]
      return false if ins.k0 != LLOP_VAL || regs[ins.v0] == nil
      offset = 0
      base = regs[ins.v0]
      if ins.op == :gep
        return false if ins.extra != nil || ins.v1 < 0 || ins.v1 > 255 || uses[ins.dst] != 1 || i + 1 >= n
        offset = ins.v1
        i += 1
        return false if ops[i].op != :load || ops[i].k0 != LLOP_VAL || ops[i].v0 != ins.dst
        ins = ops[i]
      if ins.op == :load
        return false if ins.v2 != 0 || ins.guarded_access?()
        if ins.ty == LLTY_I32
          return false if uses[ins.dst] != 1 || i + 1 >= n
          i += 1
          ext = ops[i]
          return false if ext.op != :sext || ext.k0 != LLOP_VAL || ext.v0 != ins.dst || ext.ty != LLTY_I64
          ins = ext
        elsif ins.ty != LLTY_I64 && ins.ty != LLTY_PTR
          return false
      elsif ins.op == :xor
        return false if ins.ty != LLTY_I64 || ins.k1 != LLOP_VAL || regs[ins.v1] == nil
      elsif ins.op != :and || ins.ty != LLTY_I64 || ins.k1 != LLOP_IMM
        return false
      r = R_X9 + regs.size() - @fn_ir.n_params
      return false if r > R_X15
      regs[ins.dst] = r
      steps.push([ins, base, offset])
      i += 1
    true

  -> emit_guarded_ops(steps, regs)
    steps.each ->(step)
      ins = step[0]
      rd = regs[ins.dst]
      if ins.op == :load
        @a.ldr_x(rd, step[1], step[2])
      elsif ins.op == :sext
        @a.ldrsw(rd, step[1], step[2])
      elsif ins.op == :and
        @a.and_xi(rd, step[1], ins.v1)
      else
        @a.eor_r(rd, step[1], regs[ins.v1])

  -> emit_guarded_tail(plan)
    regs = plan[1]
    emit_guarded_ops(plan[2], regs)
    slow = @a.new_label()
    cc = nil
    plan[3].each ->(test)
      cmp = test[0]
      lhs = regs[cmp.v0]
      if cc == nil
        if cmp.k1 == LLOP_IMM
          @a.cmp_i(lhs, cmp.v1)
        else
          @a.cmp_r(lhs, regs[cmp.v1])
      elsif cmp.k1 == LLOP_IMM
        @a.ccmp_xi(lhs, cmp.v1, lla64_flags_for(test[1] ^ 1), cc)
      else
        @a.ccmp_xr(lhs, regs[cmp.v1], lla64_flags_for(test[1] ^ 1), cc)
      cc = test[1]
    @a.b_cond(cc ^ 1, slow)
    emit_guarded_ops(plan[4], regs)
    call = plan[5]
    i = 0
    while i < call.extra.size()
      arg = call.extra[i]
      if arg[1] == LLOP_IMM
        @a.mov_imm64(i, arg[2])
      elsif i != regs[arg[2]]
        @a.mov_r(i, regs[arg[2]])
      i += 1
    name = @mod_info.sym_list[call.v0]
    @a.b_sym(@is_macho ? ("_" + name) : name)
    @a.bind(slow)
    nil

  -> branches_to_pair?(block, x, y)
    insts = block.insts
    return false if insts.size() == 0
    br = insts[insts.size() - 1]
    br.op == :cond_br && ((br.v1 == x && br.v2 == y) || (br.v1 == y && br.v2 == x))

  # A failed membership test is the common path through a sparse switch.
  # Put the default copy next to the shared join so it falls through.
  # Only permute a contiguous run of empty arms. PHIs retain their
  # original edge IDs and the last comparison can still miss on an alias.
  -> sparse_default_last(blocks, i)
    ops = blocks[i].insts
    return nil if ops.size() == 0
    term = ops[ops.size() - 1]
    return nil if term.op != :switch || sparse_switch_mask(term) == nil
    first = term.v1
    # A nonempty loop exit can sit between the switch and its arms.
    # Only move it when the header branches to the switch or that exit.
    if first != i + 1
      return nil if first != i + 2 || i == 0 || !branches_to_pair?(blocks[i - 1], i, i + 1)
    join = first + term.extra.size() + 1
    # The short test-bit branch crosses all the arm copies. Keep
    # large parallel copies on the local trampoline path.
    return nil if join >= blocks.size() || blocks[join].phis.size() > 4
    if first == i + 2
      tail = blocks[join].insts
      return nil if tail.empty?() || tail.last().op != :br || tail.last().v0 != i - 1
    term.extra.each ->(entry)
      return nil if entry[1] <= first || entry[1] >= join
    j = first
    while j < join
      arm = blocks[j]
      return nil if arm.phis.size() != 0 || arm.insts.size() != 1 || arm.insts[0].op != :br || arm.insts[0].v0 != join
      j += 1
    join

  # In a loop with a break the source order is often body, exit, latch.
  # Emit body, latch, exit so continuing costs just the loop backedge.
  # Leave logical block IDs intact for liveness, PHIs and vector matching.
  -> loop_layout
    blocks = @fn_ir.blocks
    order = nil
    sparse = @call_region == nil && @opt_cfg.opt_level >= 3 && @opt_cfg.apple_m3_schedule?(@is_macho)
    # A jump-only preheader may have been folded into an entry switch.
    i = sparse ? 0 : 1
    while i + 2 < blocks.size()
      if sparse
        join = sparse_default_last(blocks, i)
        if join != nil
          order = {} if order == nil
          @sparse_defaults = {} if @sparse_defaults == nil
          @sparse_defaults[i] = join
          first = blocks[i].insts.last().v1
          pos = i + 1
          arm = first + 1
          while arm < join
            order[pos] = arm
            pos += 1
            arm += 1
          order[pos] = first
          if first == i + 2
            order[pos + 1] = join
            order[pos + 2] = i + 1
          i = join + 1
          next
        if i == 0
          i += 1
          next
      # A PHI can mention the latch before either branch target. In that
      # case the parser numbers the latch first, ahead of the loop body.
      if branches_to_pair?(blocks[i - 1], i + 1, i + 2)
        tail = blocks[i].insts
        back = tail.size() > 0 ? tail[tail.size() - 1] : nil
        if back != nil && back.op == :br && back.v0 == i - 1
          body = -1
          if branches_to_pair?(blocks[i + 1], i, i + 2)
            body = i + 1
          elsif branches_to_pair?(blocks[i + 2], i, i + 1)
            body = i + 2
          if body >= 0
            order = {} if order == nil
            order[i] = body
            order[i + 1] = i
            order[i + 2] = body == i + 1 ? i + 2 : i + 1
            i += 3
            next
      if branches_to_pair?(blocks[i], i + 1, i + 2)
        tail = blocks[i + 2].insts
        back = tail.size() > 0 ? tail[tail.size() - 1] : nil
        if back != nil && back.op == :br && back.v0 < i && branches_to_pair?(blocks[back.v0], i, i + 1)
          order = {} if order == nil
          order[i + 1] = i + 2
          order[i + 2] = i + 1
          i += 2
      i += 1
    order

  # Keep successive constant tests of one SSA value together. A miss
  # can fall through to the next comparison instead of branching past
  # each case body. Only follow a bare compare and branch on that key.
  -> dispatch_key(ops)
    n = ops.size()
    return -1 if n < 2
    cmp = ops[n - 2]
    br = ops[n - 1]
    return -1 if cmp.op != :icmp || cmp.pred != :eq || cmp.k0 != LLOP_VAL || cmp.k1 != LLOP_IMM
    return -1 if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst
    cmp.v0

  # Follow forward successors without taking a block away from its
  # existing fallthrough predecessor. Leave specialized loop layouts
  # alone. Logical block IDs still select the incoming PHI values.
  -> forward_layout
    blocks = @fn_ir.blocks
    n = blocks.size()
    return nil if n < 4
    order = []
    used = Array.new(n, false)
    start = 0
    while start < n
      bi = start
      start += 1
      while !used[bi]
        used[bi] = true
        order.push(bi)
        ops = blocks[bi].insts
        break if ops.size() == 0
        term = ops[ops.size() - 1]
        if term.op == :br
          to = term.v0
        elsif term.op == :cond_br
          to = term.v1
          to = term.v2 if term.v2 == bi + 1 || to <= bi || used[to]
          if to == term.v1 && term.v2 > bi && !used[term.v2] && blocks[term.v2].insts.size() == 2
            key = dispatch_key(ops)
            to = term.v2 if key >= 0 && dispatch_key(blocks[term.v2].insts) == key
        else
          break
        break if to <= bi || used[to]
        if to != bi + 1
          prior = blocks[to - 1].insts
          if prior.size() > 0
            jump = prior[prior.size() - 1]
            # In an inline cache loop the short path through a tag
            # conversion should reach the next probe by fallthrough.
            # Give it priority over a call or a longer conversion.
            if jump.op == :br && jump.v0 == to
              break if @ic_offset == 0 || term.op != :br || prior.size() < 2
              break if prior.size() <= ops.size() && prior[prior.size() - 2].op != :call
            break if jump.op == :cond_br && (jump.v1 == to || jump.v2 == to)
        # Blocks below start have already been emitted. Pulling a
        # later latch ahead of a SIMD header could rotate a test into
        # a branch to a body that the kernel will replace.
        tail = blocks[to].insts
        if tail.size() > 0 && to != start
          back = tail[tail.size() - 1]
          break if back.op == :br && back.v0 < to
        bi = to
    # compile also looks one block past the last instruction.
    order.push(n)
    order

  -> compile
    if try_emit_tail_wrapper?() || (@fn_ir.blocks.size() == 3 && try_emit_recursive_fold?())
      # Both the recursive entry and the to_float guard use local labels.
      if !@a.patch_fixups()
        raise "Cinder LL->A64 fixup overflow in function " + @fn_ir.name
      return @a
    if @do_simd && @opt_cfg.opt_level >= 3 && @fn_ir.n_params == 10 && @fn_ir.blocks.size() == 9
      row = LLA64DotRow.new(@fn_ir, @a)
      row.emit() if row.match?()
    compute_layout()
    if @has_any_call && @do_peephole && !@tail_leaf && !@has_returns_twice && !@fn_ir.is_preserve_most && @fn_ir.val_uses != nil && @opt_cfg.pass_enabled?("machine-ir")
      @call_inputs = {}
    bi = 0
    while bi < @fn_ir.blocks.size()
      if @call_inputs != nil && call_input_phi?(@fn_ir.blocks[bi])
        @call_inputs[bi] = true
      @blk_labels.push(@a.new_label())
      bi += 1
    @l_epi = @a.new_label()
    plan = nil
    if @do_peephole && @opt_cfg.opt_level >= 3 && @opt_cfg.pass_enabled?("leaf-frame-elim") && @a.buf.len == 0
      plan = guarded_tail_prefix()
    emit_guarded_tail(plan) if plan != nil
    emit_prologue()
    if plan != nil
      plan[6].each ->(save)
        store_val64(save[0], save[1])
    pred_count = nil
    @lowered = nil
    @sparse_defaults = nil
    @sparse_hits = nil
    @switch_preds = nil
    layout = nil
    pos = 0
    if plan != nil
      pos = plan[0]
      if plan[7] > pos
        @lowered = {}
        @lowered[plan[7]] = true
    elsif @do_peephole
      layout = loop_layout()
      layout = forward_layout() if layout == nil && @opt_cfg.opt_level >= 3
    while pos < @fn_ir.blocks.size()
      bi = layout != nil && layout[pos] != nil ? layout[pos] : pos
      pos += 1
      @fallthrough_bid = layout != nil && layout[pos] != nil ? layout[pos] : pos
      blk = @fn_ir.blocks[bi]
      # Rotation targets the sparse switch body, past the header test.
      # On M3 Max, group its mask, branch and miss path at a 32-byte
      # function-relative offset. The separate exit between the switch
      # and its arms proves the join branches back to the preceding guard
      # (see sparse_default_last). Keep the padding off the backedge.
      if @a.loop_alignment > 4 && @sparse_defaults != nil && @sparse_defaults[bi] != nil && blk.insts.last().v1 == bi + 2
        guard = @fn_ir.blocks[bi - 1].insts
        if guard.size() == 2 && guard[0].op == :icmp && guard[0].ty == LLTY_I64
          @a.align_bytes(32)
          # The Mach-O dead stripper preserves a 64-byte input atom
          # boundary. Otherwise it can place this body at 16 mod 32.
          if @is_macho && @opt_cfg.tuning().macho_page_text_alignment() == 64
            @a.function_alignment = 64
      # Bind once, before any fast-path guard. All incoming edges
      # must still run the guard. A rotated body can have its own
      # backedge after the one-time setup.
      if @a.loop_alignment > 4 && @fn_ir.loop_headers != nil && @fn_ir.loop_headers[bi]
        @a.bind_loop(@blk_labels[bi])
      else
        @a.bind(@blk_labels[bi])
      next if @lowered != nil && @lowered[bi]
      if @leaf_temps != nil && @leaf_temps[bi] != nil
        @leaf_temps[bi].each ->(pair)
          @slot_reg_g[pair[0]] = pair[1]
      if @sparse_hits != nil && bi == @sparse_hits[:join]
        # The only intervening blocks are the elided arms. A rotated
        # latch must explicitly branch on both edges past the hit code.
        @fallthrough_bid = -1
        emit_block(bi, blk)
        emit_sparse_hits(blk)
        next
      if @do_simd && !@omit_frame && !@whole_vecs && blk.insts.size() == 2 && blk.phis.size() > 0 && blk.phis.size() <= 2 && blk.insts[0].op == :icmp
        pred_count = ll_incoming_counts(@fn_ir.blocks) if pred_count == nil
        if @opt_cfg.opt_level >= 3 && blk.insts[0].k1 == LLOP_IMM
          candidate = nil
          if blk.phis.size() == 2
            candidate = LLA64CountLoop.new(self, blk)
          elsif blk.insts[0].v1 >= 2 && blk.insts[0].v1 <= 64 && @opt_cfg.pass_enabled?("unroll-loops")
            candidate = LLA64ShortFP.new(self, blk)
          if candidate != nil && candidate.match?(pred_count)
            candidate.emit()
            @lowered = {} if @lowered == nil
            @lowered[bi] = true
            candidate.region.each ->(part)
              @lowered[part.id] = true
            next
        kernel = LLA64ArrayLoop.new(self, blk)
        if kernel.match?(pred_count)
          kernel.emit()
          @lowered = {} if @lowered == nil
          @lowered[bi] = true
          @lowered[kernel.body.id] = true
          next
      if @do_peephole && @opt_cfg.opt_level >= 3 && blk.insts.size() == 2 && blk.phis.size() > 0 && blk.phis.size() <= 6 && blk.insts[0].op == :icmp
        pred_count = ll_incoming_counts(@fn_ir.blocks) if pred_count == nil
        indexed = LLA64IndexedLoop.new(self, blk)
        if indexed.match?(pred_count)
          indexed.emit()
          if indexed.receiver == nil
            @lowered = {} if @lowered == nil
            @lowered[bi] = true
            indexed.region.each ->(part)
              @lowered[part.id] = true
            next
      if @do_peephole && @opt_cfg.opt_level >= 3 && !blk.phis.empty?() && @opt_cfg.pass_enabled?("reg-promote")
        loop_call = LLA64CallLoop.new(self, blk)
        if loop_call.match?()
          loop_call.emit()
          @lowered = {} if @lowered == nil
          @lowered[bi] = true
          loop_call.region.each ->(part)
            @lowered[part.id] = true
          next
      emit_block(bi, blk)
    emit_phi_edge_thunks()
    emit_epilogue()
    if !@a.patch_fixups()
      raise "Cinder LL->A64 fixup overflow in function " + @fn_ir.name
    @a

-> cinder_ms_since(t0)
  ((clock - t0) * ~1000.0).floor()

-> lla64_mark_ref(ref_syms, ref_wl, nm)
  return nil if nm == nil
  if ref_syms[nm] == nil
    ref_syms[nm] = true
    ref_wl.push(nm) if ref_wl != nil
  nil

# Emit a compiled `LLFunc` (`fa = LLA64FuncCompiler.compile()`) into `writer.text` and record relocations
-> lla64_emit_func_to_writer(writer, is_macho, fn_ir, fa, fn_offsets, ref_syms, ref_wl = nil)
  writer.text.align_to(fa.function_alignment, 0)
  fn_off = writer.text.len
  fn_sz = fa.byte_len()
  writer.text.put_buf(fa.buf)
  fn_offsets[fn_ir.name] = [fn_off, fn_sz]
  if is_macho
    writer.define_sym(fn_ir.name, MSEC_TEXT, fn_off, fn_ir.is_internal ? MSYM_LOCAL : MSYM_GLOBAL)
  else
    writer.define_sym(fn_ir.name, ESEC_TEXT, fn_off, fn_sz, fn_ir.is_internal ? ESYM_LOCAL : ESYM_GLOBAL, ESTT_FUNC)

  ri = 0
  while ri < fa.rel_off.size()
    roff = fn_off + fa.rel_off[ri]
    rsym = fa.rel_sym[ri]
    rkind = fa.rel_kind[ri]
    radd = fa.rel_add[ri]
    if rkind == CREL_SITE
      writer.sites.push([fn_ir.name, fa.rel_off[ri], rsym, radd])
      ri += 1
      next
    lla64_mark_ref(ref_syms, ref_wl, rsym)
    if is_macho && rsym.starts_with?("_")
      lla64_mark_ref(ref_syms, ref_wl, rsym.slice(1, cinder_blen(rsym) - 1))
    if is_macho
      if rkind == CREL_A64_BRANCH26
        writer.add_text_reloc_raw(roff, rsym, rkind, radd)
      else
        writer.add_text_reloc(roff, rsym, rkind, radd)
    else
      writer.add_text_reloc(roff, rsym, rkind, radd)
    ri += 1
  nil

-> lla64_assemble_mod_asm(mod_info, writer, is_macho, fn_offsets, ref_syms, ref_wl)
  return nil if mod_info.mod_asm_lines.size() == 0
  asm_a64 = CinderA64.new(mod_info.mod_asm_lines.size() * 4 + 64)
  st = A64AsmState.new(asm_a64)
  joined_sb = StringBuffer(mod_info.mod_asm_lines.size() * 48)
  mi = 0
  while mi < mod_info.mod_asm_lines.size()
    joined_sb << a64_asm_unescape(mod_info.mod_asm_lines[mi], nil)
    joined_sb << "\n"
    mi += 1
  st.assemble_text(joined_sb.to_s())
  if !asm_a64.patch_fixups()
    raise "Cinder ARM64 module asm fixup failed"
  writer.text.align_to(64, 0)
  base_off = writer.text.len
  writer.text.put_buf(asm_a64.buf)
  di = 0
  while di < st.def_syms.size()
    raw_nm = st.def_syms[di][0]
    soff = base_off + st.def_syms[di][1]
    is_glob = st.globl_syms[raw_nm] == true
    if is_macho
      writer.define_sym_raw(raw_nm, MSEC_TEXT, soff, is_glob ? MSYM_GLOBAL : MSYM_LOCAL)
      ir_nm = raw_nm.starts_with?("_") ? raw_nm.slice(1, raw_nm.size() - 1) : raw_nm
      fn_offsets[ir_nm] = [soff, 0]
    else
      writer.define_sym(raw_nm, ESEC_TEXT, soff, 0, is_glob ? ESYM_GLOBAL : ESYM_LOCAL, ESTT_FUNC)
      fn_offsets[raw_nm] = [soff, 0]
    di += 1
  ri = 0
  while ri < asm_a64.rel_off.size()
    roff = base_off + asm_a64.rel_off[ri]
    rsym = asm_a64.rel_sym[ri]
    rkind = asm_a64.rel_kind[ri]
    radd = asm_a64.rel_add[ri]
    lla64_mark_ref(ref_syms, ref_wl, rsym)
    lla64_mark_ref(ref_syms, ref_wl, rsym.slice(1, cinder_blen(rsym) - 1)) if is_macho && rsym.starts_with?("_")
    if is_macho
      writer.add_text_reloc_raw(roff, rsym, rkind, radd)
    else
      writer.add_text_reloc(roff, rsym, rkind, radd)
    ri += 1
  nil

# ---- Multi-process per-function compile (see `par.w`) ----
#
# Worker result mapping: `[0]` u64 bytes committed, then 8-aligned records from offset 16.
#   name record:      +0 u32 record bytes, +4 u32 2, +8 u32 length, +12 the symbol's bytes
#   function record:  +0 u32 record bytes, +4 u32 1, +8 u64 key (the span's body offset), +16 u32 flags (bit 0 internal, bit 1 align to 64),
#                     +20 u32 name length, +24 u32 code bytes, +28 u32 relocation count, +32 name, code,
#                     then per relocation +0 u32 offset, +4 u32 kind, +8 i64 addend, +16 u32 symbol id
# A symbol id is the ordinal of the worker's name record for it; a name record precedes the first function
# record that uses it and is committed with it. `[0]` moves only past whole function records, so whatever a
# worker that died early left behind is still usable.
# Control mapping: per worker `w` at 256 + 64 w: +0 finished, +8 functions done, +16/+24/+32
# parse/optimize/codegen microseconds, +40 inline-cache entries; per range `r` at 8192 + 8 r: u64 functions
# of the range claimed so far.

LLA64_PAR_MIN_IR_BYTES = 262144   # with less function IR than this a single process is about as fast
LLA64_PAR_CLAIM = 4               # consecutive functions a worker claims at a time
LLA64_PAR_STALL_SEC = 300         # workers that finish no function for this long are given up on

+ LLA64ParResults
  rw :regions, :region_cap, :ctl, :by_key, :names, :stripped, :n_workers, :n_used, :prof_us, :n_cached
  rw :previous, :backing

  -> new
    @regions = []
    @region_cap = 0
    @ctl = 0
    @by_key = {}
    @names = []
    @stripped = []
    @n_workers = 0
    @n_used = 0
    @prof_us = [0, 0, 0]
    @n_cached = 0

  -> release
    ri = 0
    while ri < @regions.size()
      cinder_par_unmap(@regions[ri], @region_cap)
      ri += 1
    cinder_par_unmap(@ctl, 32768)
    @regions = []
    @by_key = {}
    @ctl = 0
    nil

# Append `fa` (the code of `fn_ir`, whose span starts at body offset `key`) to a worker mapping holding `used`
# bytes of at most `cap`: the new byte count, or -1 if it does not fit.
-> lla64_par_put_func(region, used, cap, key, fn_ir, fa, name_ids)
  nm = fn_ir.name
  nm_len = cinder_blen(nm)
  code_len = fa.byte_len()
  rel_sym = fa.rel_sym
  n_rel = rel_sym.size()
  need = 32 + (((nm_len + 7) >> 3) << 3) + (((code_len + 7) >> 3) << 3) + 24 * n_rel
  ids = Array.new(n_rel, 0)
  fresh = nil
  ri = 0
  while ri < n_rel
    s = rel_sym[ri]
    id = name_ids[s]
    if id == nil
      id = name_ids.size()
      name_ids[s] = id
      fresh = [] if fresh == nil
      fresh.push(s)
      need += ((cinder_blen(s) + 19) >> 3) << 3
    ids[ri] = id
    ri += 1
  return -1 if used + need > cap
  p = used
  if fresh != nil
    fi = 0
    while fi < fresh.size()
      sl = cinder_par_put_str(region + p + 12, fresh[fi])
      rl = ((sl + 19) >> 3) << 3
      cinder_store32(region, p, rl)
      cinder_store32(region, p + 4, 2)
      cinder_store32(region, p + 8, sl)
      p += rl
      fi += 1
  cinder_store32(region, p + 4, 1)
  cinder_store64(region, p + 8, key)
  flags = fn_ir.is_internal ? 1 : 0
  flags = flags | 2 if fa.function_alignment == 64
  cinder_store32(region, p + 16, flags)
  cinder_store32(region, p + 20, nm_len)
  cinder_store32(region, p + 24, code_len)
  cinder_store32(region, p + 28, n_rel)
  q = p + 32
  cinder_par_put_str(region + q, nm)
  q += ((nm_len + 7) >> 3) << 3
  cinder_raw_memcpy(region + q, fa.buf.raw_ptr(), code_len) if code_len > 0
  q += ((code_len + 7) >> 3) << 3
  rel_off = fa.rel_off
  rel_kind = fa.rel_kind
  rel_add = fa.rel_add
  ri = 0
  while ri < n_rel
    cinder_store32(region, q, rel_off[ri])
    cinder_store32(region, q + 4, rel_kind[ri])
    cinder_store64(region, q + 8, rel_add[ri])
    cinder_store32(region, q + 16, ids[ri])
    q += 24
    ri += 1
  cinder_store32(region, p, q - p)
  q

# Body of a forked worker: compile functions until none are left unclaimed, then leave. Never returns.
#
# The functions are split, in module order, into one range per worker (`bounds`, of about equal IR bytes). A
# worker claims `LLA64_PAR_CLAIM` consecutive functions at a time from the front of its own range and, once that
# is used up, from the ranges of the others. Neighbours in a module call the same helpers, so a worker that
# stays in one range prepares far fewer inline candidates than one fed from all over the module.
-> lla64_par_worker(wi, ctl, region, cap, bounds, src, src_ptr, mod_info, inl_ctx, is_macho, cfg, rodata, parent_pid, prof, previous)
  cinder_par_silence_stderr() if env("CINDER_PAR_DEBUG") != "1"
  spans = mod_info.fn_spans
  n_rng = bounds.size() - 1
  st = ctl + 256 + wi * 64
  name_ids = {}
  used = 16
  n_fns = 0
  t_prs = ~0.0
  t_opt = ~0.0
  t_cg = ~0.0
  full = false
  rng = wi < n_rng ? wi : 0
  misses = 0
  while !full && misses < n_rng
    r_end = bounds[rng + 1]
    k = bounds[rng] + cinder_atomic_add64(ctl + 8192 + rng * 8, LLA64_PAR_CLAIM)
    if k >= r_end
      rng = rng + 1 == n_rng ? 0 : rng + 1
      misses += 1
      next
    misses = 0
    # A worker whose parent is gone has nobody to deliver to.
    break if cinder_par_parent_pid() != parent_pid
    k_end = k + LLA64_PAR_CLAIM
    k_end = r_end if k_end > r_end
    while k < k_end && !full
      span = spans[k]
      k += 1
      next if previous != nil && previous.by_key[span[1]] != nil
      if prof
        ts0 = clock
        fn_ir = ll_parse_function(src, src_ptr, mod_info, span, false)
        ts1 = clock
        ll_opt_function(fn_ir, inl_ctx, cfg, is_macho)
        ts2 = clock
        fc = LLA64FuncCompiler.new(fn_ir, mod_info, is_macho, cfg, rodata)
        fa = fc.compile()
        t_prs += ts1 - ts0
        t_opt += ts2 - ts1
        t_cg += clock - ts2
      else
        fn_ir = ll_parse_function(src, src_ptr, mod_info, span, false)
        ll_opt_function(fn_ir, inl_ctx, cfg, is_macho)
        fc = LLA64FuncCompiler.new(fn_ir, mod_info, is_macho, cfg, rodata)
        fa = fc.compile()
      used2 = lla64_par_put_func(region, used, cap, span[1], fn_ir, fa, name_ids)
      if used2 < 0
        full = true
      else
        used = used2
        cinder_store64(region, 0, used)
        n_fns += 1
        cinder_store64(st, 8, n_fns)
  cinder_store64(st, 16, (t_prs * ~1000000.0).to_i())
  cinder_store64(st, 24, (t_opt * ~1000000.0).to_i())
  cinder_store64(st, 32, (t_cg * ~1000000.0).to_i())
  cinder_store64(st, 40, inl_ctx.callee_cache.keys.size())
  cinder_store64(st, 0, 1)
  cinder_par_exit_child(0)
  nil

# Wait until every worker in `pids` has exited. A worker cannot stop making progress short of a bug in it, but a
# build must not hang on one: when no worker has finished a function for LLA64_PAR_STALL_SEC seconds, those
# still running are killed, and the caller compiles what they did not deliver.
-> lla64_par_wait(pids, ctl)
  n = pids.size()
  stall_sec = LLA64_PAR_STALL_SEC
  raw = env("CINDER_PAR_STALL_SEC")   # for tests
  stall_sec = raw.to_i() if raw != nil && raw != "" && raw.to_i() > 0
  live = Array.new(n, true)
  n_live = n
  last_done = -1
  t_last = clock
  while n_live > 0
    done = 0
    wi = 0
    while wi < n
      if live[wi] && cinder_par_reaped?(pids[wi], ctl + 128)
        live[wi] = false
        n_live -= 1
      done += cinder_load64(ctl + 256 + wi * 64, 8)
      wi += 1
    break if n_live == 0
    if done != last_done
      last_done = done
      t_last = clock
    elsif clock - t_last > stall_sec
      ccall("w_eputs", "cinder: " + n_live.to_s() + " compile worker(s) finished no function in " + stall_sec.to_s() + " s; stopping them and compiling the rest in one process (CINDER_JOBS=1 turns workers off)")
      wi = 0
      while wi < n
        if live[wi]
          cinder_par_kill(pids[wi])
          cinder_par_wait(pids[wi], ctl + 128)
        wi += 1
      n_live = 0
    cinder_par_sleep_us(500) if n_live > 0
  nil

# Compile the module's functions in `cfg.jobs` forked workers and return what they produced, or nil when the
# module is compiled in this process (one job, a small module, pass statistics wanted, no `fork` here).
-> lla64_par_compile(src, src_ptr, mod_info, inl_ctx, is_macho, cfg, rodata, prof, reuse = nil)
  jobs = cfg.jobs
  return nil if jobs == nil || jobs < 2 || cfg.print_passes
  spans = mod_info.fn_spans
  n_fn = spans.size()
  return nil if n_fn < 32
  total = 0
  i = 0
  while i < n_fn
    total += spans[i][2] - spans[i][1]
    i += 1
  return nil if total < LLA64_PAR_MIN_IR_BYTES
  return nil if !cinder_par_available?()
  jobs = n_fn / 16 if jobs > n_fn / 16
  # One contiguous range of functions per worker, of about equal IR bytes.
  bounds = [0]
  acc = 0
  i = 0
  while i < n_fn && bounds.size() < jobs
    acc += spans[i][2] - spans[i][1]
    i += 1
    bounds.push(i) if acc * jobs >= total * bounds.size()
  bounds.push(n_fn)

  ctl = cinder_par_map_shared(32768)
  return nil if ctl == 0
  res = LLA64ParResults.new()
  res.ctl = ctl
  if reuse != nil
    res.previous = reuse.load(inl_ctx, is_macho)
  if res.previous == nil
    shared = inl_ctx.share_frequent_callees(jobs)
    ccall("w_eputs", "Cinder shared callees=" + shared.to_s()) if prof
  # Each worker may hold as many bytes as the module has IR: several times what all of them produce together.
  cap = (((total + 4194304) >> 14) + 1) << 14
  res.region_cap = cap
  parent_pid = cinder_par_own_pid()
  pids = []
  wi = 0
  while wi < jobs
    region = cinder_par_map_shared(cap)
    break if region == 0
    res.regions.push(region)
    pid = cinder_par_fork()
    if pid == 0
      lla64_par_worker(wi, ctl, region, cap, bounds, src, src_ptr, mod_info, inl_ctx, is_macho, cfg, rodata, parent_pid, prof, res.previous)
    break if pid < 0
    pids.push(pid)
    wi += 1
  lla64_par_wait(pids, ctl)
  res.n_workers = pids.size()

  # Index what was delivered: names per worker, function records by span key.
  wi = 0
  while wi < pids.size()
    region = res.regions[wi]
    st = ctl + 256 + wi * 64
    res.prof_us[0] = res.prof_us[0] + cinder_load64(st, 16)
    res.prof_us[1] = res.prof_us[1] + cinder_load64(st, 24)
    res.prof_us[2] = res.prof_us[2] + cinder_load64(st, 32)
    res.n_cached = res.n_cached + cinder_load64(st, 40)
    nms = []
    stp = []
    used = cinder_load64(region, 0)
    p = 16
    while p < used
      rl = cinder_load32(region, p)
      break if rl < 16 || p + rl > used
      if cinder_load32(region, p + 4) == 2
        s = cinder_par_get_str(region + p + 12, cinder_load32(region, p + 8))
        nms.push(s)
        stp.push((is_macho && s.starts_with?("_")) ? s.slice(1, cinder_blen(s) - 1) : nil)
      else
        key = cinder_load64(region, p + 8)
        res.by_key[key] = [wi, p] if res.by_key[key] == nil
      p += rl
    res.names.push(nms)
    res.stripped.push(stp)
    wi += 1
  res

# `lla64_emit_func_to_writer` for a function a worker compiled (`rec` = [worker, record offset]).
-> lla64_par_emit(par, rec, writer, is_macho, fn_offsets, ref_syms, ref_wl)
  wi = rec[0]
  p = rec[1]
  region = par.regions[wi]
  nms = par.names[wi]
  stp = par.stripped[wi]
  flags = cinder_load32(region, p + 16)
  is_int = (flags & 1) != 0
  nm_len = cinder_load32(region, p + 20)
  fn_sz = cinder_load32(region, p + 24)
  n_rel = cinder_load32(region, p + 28)
  q = p + 32
  fn_name = cinder_par_get_str(region + q, nm_len)
  q += ((nm_len + 7) >> 3) << 3
  writer.text.align_to((flags & 2) != 0 ? 64 : 8, 0)
  fn_off = writer.text.len
  writer.text.put_raw_ptr(region + q, fn_sz)
  q += ((fn_sz + 7) >> 3) << 3
  fn_offsets[fn_name] = [fn_off, fn_sz]
  if is_macho
    writer.define_sym(fn_name, MSEC_TEXT, fn_off, is_int ? MSYM_LOCAL : MSYM_GLOBAL)
  else
    writer.define_sym(fn_name, ESEC_TEXT, fn_off, fn_sz, is_int ? ESYM_LOCAL : ESYM_GLOBAL, ESTT_FUNC)
  ri = 0
  while ri < n_rel
    roff = fn_off + cinder_load32(region, q)
    rkind = cinder_load32(region, q + 4)
    radd = cinder_load64(region, q + 8)
    sid = cinder_load32(region, q + 16)
    rsym = nms[sid]
    if rkind == CREL_SITE
      writer.sites.push([fn_name, roff - fn_off, rsym, radd])
      q += 24
      ri += 1
      next
    lla64_mark_ref(ref_syms, ref_wl, rsym)
    if is_macho
      rs2 = stp[sid]
      lla64_mark_ref(ref_syms, ref_wl, rs2) if rs2 != nil
      if rkind == CREL_A64_BRANCH26
        writer.add_text_reloc_raw(roff, rsym, rkind, radd)
      else
        writer.add_text_reloc(roff, rsym, rkind, radd)
    else
      writer.add_text_reloc(roff, rsym, rkind, radd)
    q += 24
    ri += 1
  par.n_used = par.n_used + 1
  fn_name

-> lla64_compile_span_into(src, src_ptr, mod_info, span, inl_ctx, is_macho, cfg, writer, fn_offsets, ref_syms, ref_wl, prof, prof_sec, par = nil)
  if par != nil
    if par.previous != nil
      old = par.previous.by_key[span[1]]
      if old != nil
        return lla64_par_emit(par.previous, old, writer, is_macho, fn_offsets, ref_syms, ref_wl)
    rec = par.by_key[span[1]]
    if rec != nil
      return lla64_par_emit(par, rec, writer, is_macho, fn_offsets, ref_syms, ref_wl)
  if prof
    ts0 = clock
    fn_ir = ll_parse_function(src, src_ptr, mod_info, span, false)
    ts1 = clock
    ll_opt_function(fn_ir, inl_ctx, cfg, is_macho)
    ts2 = clock
    fc = LLA64FuncCompiler.new(fn_ir, mod_info, is_macho, cfg, writer.rodata)
    fa = fc.compile()
    lla64_emit_func_to_writer(writer, is_macho, fn_ir, fa, fn_offsets, ref_syms, ref_wl)
    ts3 = clock
    prof_sec[0] = prof_sec[0] + (ts1 - ts0)
    prof_sec[1] = prof_sec[1] + (ts2 - ts1)
    prof_sec[2] = prof_sec[2] + (ts3 - ts2)
  else
    fn_ir = ll_parse_function(src, src_ptr, mod_info, span, false)
    ll_opt_function(fn_ir, inl_ctx, cfg, is_macho)
    fc = LLA64FuncCompiler.new(fn_ir, mod_info, is_macho, cfg, writer.rodata)
    fa = fc.compile()
    lla64_emit_func_to_writer(writer, is_macho, fn_ir, fa, fn_offsets, ref_syms, ref_wl)
  fn_ir.name

# A generated export may be just "b _private". Defer that one instruction
# until all references to its target are known. Keep the reference in the
# worklist so DCE still emits the private implementation.
-> lla64_defer_export(writer, offsets, pending, name)
  loc = offsets[name]
  return nil if loc == nil || loc[1] != 4 || writer.text.read_u32_le(loc[0]) != 0x14000000
  return nil if writer.text.len != loc[0] + 4 || writer.sym_bind[writer.sym_map[macho_mangle(name)]] != MSYM_GLOBAL
  last = writer.text_rel_off.size() - 1
  return nil if last < 0 || writer.text_rel_off[last] != loc[0]
  return nil if writer.text_rel_kind[last] != CREL_A64_BRANCH26 || writer.text_rel_add[last] != 0
  target = writer.text_rel_sym[last]
  return nil if !target.starts_with?("_")
  pending.push([name, target])
  writer.text.len = loc[0]
  writer.text_rel_off.pop()
  writer.text_rel_kind.pop()
  writer.text_rel_add.pop()
  writer.text_rel_sym.pop()
  nil

# Only a private function used solely by direct branches can share its
# address with an export. Initial references cover globals, aliases,
# module assembly and llvm.used. A second wrapper needs a distinct entry.
-> lla64_finish_exports(writer, offsets, pending, taken)
  return nil if pending.size() == 0
  i = 0
  while i < writer.text_rel_sym.size()
    if writer.text_rel_kind[i] != CREL_A64_BRANCH26 || writer.text_rel_add[i] != 0
      taken[writer.text_rel_sym[i]] = true
    i += 1
  i = 0
  while i < pending.size()
    name = pending[i][0]
    target = pending[i][1]
    i += 1
    raw = target.slice(1, cinder_blen(target) - 1)
    sym = writer.sym_map[target]
    private_body = sym != nil && writer.sym_bind[sym] == MSYM_LOCAL && writer.sym_sec[sym] == MSEC_TEXT
    if private_body && offsets[raw] != nil && offsets[raw][1] > 0 && taken[target] == nil && taken[raw] == nil
      offsets[name] = offsets[raw]
      taken[target] = true
    else
      writer.text.align_to(8, 0)
      offsets[name] = [writer.text.len, 4]
      writer.add_text_reloc_raw(writer.text.len, target, CREL_A64_BRANCH26)
      writer.text.put_u32_le(0x14000000)
    writer.sym_off[writer.sym_map[macho_mangle(name)]] = offsets[name][0]
  nil

# Compile an entire `.ll` text string into `MachO64Writer` (`is_macho = true`) or `Elf64Writer` (`is_macho = false`)!
-> cinder_compile_ll_a64(src, is_macho = true, opt_cfg = nil, compact_calls = false, runtime_slice = false, reuse = nil)
  prof = env("CINDER_PROFILE") == "1"
  t_p = [clock, ~0.0, ~0.0, ~0.0]
  cfg = opt_cfg != nil ? opt_cfg : cinder_opt_from_env(2)
  src = src + "                        " if cinder_blen(src) <= 16
  writer = is_macho ? MachO64Writer.new(opt_cfg != nil ? opt_cfg.os_version : "") : Elf64Writer.new(ELF_EM_AARCH64)
  mod_info = ll_scan_module_and_emit_globals(src, writer, is_macho, reuse)
  t_p[1] = clock
  src_ptr = cinder_heap_str_ptr(wvalue_bits(src) ## i64)
  cpu = cfg.cpu()
  mod_info.whole_vectors = cfg.opt_level >= 2 && cfg.pass_enabled?("simd") && (cpu.arch != "arm64" || cpu.has?("neon"))
  inl_ctx = LLInlineContext.new(src, src_ptr, mod_info, cfg)
  if cfg.opt_level >= 1 && (cfg.pass_enabled?("ipa-sccp") || cfg.lto_enabled?())
    ll_build_ipa_summaries(src, src_ptr, mod_info, inl_ctx, cfg)
  # IPA seeds the callee cache for tiny wrappers. Classify native
  # calls afterwards so those summaries cannot undo a skip decision.
  if runtime_slice
    mod_info.native_calls = lla64_runtime_gcd_calls(inl_ctx)
  elsif compact_calls
    mod_info.native_calls = lla64_native_calls(inl_ctx)
  t_p[2] = clock

  fn_offsets = {}
  ref_syms = {}
  ref_wl = []
  ui = 0
  while ui < mod_info.used_syms.size()
    lla64_mark_ref(ref_syms, ref_wl, mod_info.used_syms[ui])
    ui += 1
  ali = 0
  while ali < mod_info.aliases.size()
    lla64_mark_ref(ref_syms, ref_wl, mod_info.aliases[ali][1])
    ali += 1
  if is_macho
    cri = 0
    while cri < writer.const_rel_sym.size()
      rs = writer.const_rel_sym[cri]
      lla64_mark_ref(ref_syms, ref_wl, rs)
      lla64_mark_ref(ref_syms, ref_wl, rs.slice(1, cinder_blen(rs) - 1)) if rs.starts_with?("_")
      cri += 1
    dri = 0
    while dri < writer.data_rel_sym.size()
      rs = writer.data_rel_sym[dri]
      lla64_mark_ref(ref_syms, ref_wl, rs)
      lla64_mark_ref(ref_syms, ref_wl, rs.slice(1, cinder_blen(rs) - 1)) if rs.starts_with?("_")
      dri += 1
  else
    rri = 0
    while rri < writer.ro_rel_sym.size()
      lla64_mark_ref(ref_syms, ref_wl, writer.ro_rel_sym[rri])
      rri += 1
    dri = 0
    while dri < writer.data_rel_sym.size()
      lla64_mark_ref(ref_syms, ref_wl, writer.data_rel_sym[dri])
      dri += 1

  # 1. Assemble `module asm` block (if present — e.g., macOS ARM64 limb_kernels!)
  lla64_assemble_mod_asm(mod_info, writer, is_macho, fn_offsets, ref_syms, ref_wl)
  t_p[3] = clock

  # 2. Stream, optimize, and compile each `define` function into `writer.text`. With worker processes the
  # functions are compiled up front (`par`), and the loops below emit them in the same order as without.
  prof_sec = [~0.0, ~0.0, ~0.0]
  t_par0 = clock
  par = lla64_par_compile(src, src_ptr, mod_info, inl_ctx, is_macho, cfg, writer.rodata, prof, reuse)
  t_par1 = clock
  n_compiled = 0
  drop_dead_int = !cfg.debug && cfg.pass_enabled?("dce")
  share_entries = runtime_slice && is_macho && drop_dead_int && cfg.opt_level >= 3 && !cfg.frame_pointers
  pending = []
  taken = {}
  if share_entries
    ui = 0
    while ui < ref_wl.size()
      taken[ref_wl[ui]] = true
      ui += 1
  deferred_map = {}
  deferred_emitted = {}
  fi = 0
  while fi < mod_info.fn_spans.size()
    span = mod_info.fn_spans[fi]
    hdr = span[0]
    is_int_hdr = hdr.index(" internal ") != nil || hdr.index(" private ") != nil
    if drop_dead_int && is_int_hdr
      dat = ll_index_outside_quotes(hdr, 64, 0)
      dlp = ll_index_outside_quotes(hdr, 40, dat)
      dnm = ll_clean_sym(hdr.slice(dat, dlp - dat))
      deferred_map[dnm] = span
    else
      emitted = lla64_compile_span_into(src, src_ptr, mod_info, span, inl_ctx, is_macho, cfg, writer, fn_offsets, ref_syms, ref_wl, prof, prof_sec, par)
      lla64_defer_export(writer, fn_offsets, pending, emitted) if share_entries
      n_compiled += 1
    fi += 1

  wi = 0
  while wi < ref_wl.size()
    wnm = ref_wl[wi]
    wi += 1
    dspan = deferred_map[wnm]
    if dspan != nil && deferred_emitted[wnm] == nil
      deferred_emitted[wnm] = true
      lla64_compile_span_into(src, src_ptr, mod_info, dspan, inl_ctx, is_macho, cfg, writer, fn_offsets, ref_syms, ref_wl, prof, prof_sec, par)
      n_compiled += 1
  # Share one local helper across workers and skip it for dead calls.
  fallback = mod_info.native_calls != nil ? mod_info.native_calls[:gcd_fallback] : nil
  if fallback != nil && ref_syms[LLA64_GCD_NAME] == true
    helper = LLFunc.new(LLA64_GCD_NAME, true, false, LLTY_I64, [LLTY_I64, LLTY_I64])
    lla64_emit_func_to_writer(writer, is_macho, helper, lla64_bigint_gcd(is_macho, fallback), fn_offsets, ref_syms)
  add_sid = mod_info.sym_to_id["w_add"]
  if mod_info.native_calls != nil && add_sid != nil && mod_info.native_calls[add_sid] == :integer_add && ref_syms[LLA64_ADD_NAME] == true
    helper = LLFunc.new(LLA64_ADD_NAME, true, false, LLTY_I64, [LLTY_I64, LLTY_I64])
    interleave = cfg.tuning().prefer?(is_macho, "carry-interleave", "carry-ahead")
    lla64_emit_func_to_writer(writer, is_macho, helper, lla64_bigint_add(is_macho, interleave), fn_offsets, ref_syms)
  sort_sid = mod_info.sym_to_id["w_array_sort"]
  if mod_info.native_calls != nil && sort_sid != nil && mod_info.native_calls[sort_sid] == :sort_i32 && ref_syms[LLA64_SORT_NAME] == true
    helper = LLFunc.new(LLA64_SORT_NAME, true, false, LLTY_I64, [LLTY_I64])
    lla64_emit_func_to_writer(writer, is_macho, helper, lla64_sort_i32(is_macho), fn_offsets, ref_syms)
  n_cached = inl_ctx.callee_cache.keys.size()
  if par != nil
    t_par2 = clock
    if prof
      prof_sec[0] = prof_sec[0] + par.prof_us[0] / ~1000000.0
      prof_sec[1] = prof_sec[1] + par.prof_us[1] / ~1000000.0
      prof_sec[2] = prof_sec[2] + par.prof_us[2] / ~1000000.0
      n_cached += par.n_cached
      ccall("w_eputs", "\[cinder-profile\] workers: n=" + par.n_workers.to_s() + " compiled=" + par.n_used.to_s() + " of " + n_compiled.to_s() + " wall_ms=" + ((t_par1 - t_par0) * ~1000.0).to_i().to_s() + " emit_ms=" + ((t_par2 - t_par1) * ~1000.0).to_i().to_s() + " (phase times below are summed over workers)")
    reuse.store(mod_info.fn_spans, par, prof) if reuse != nil
    par.release()

  lla64_finish_exports(writer, fn_offsets, pending, taken) if share_entries
  # 3. Emit `hidden alias` symbols pointing at their target functions!
  ai = 0
  while ai < mod_info.aliases.size()
    al_nm = mod_info.aliases[ai][0]
    tg_nm = mod_info.aliases[ai][1]
    info = fn_offsets[tg_nm]
    if info != nil
      if is_macho
        writer.define_sym(al_nm, MSEC_TEXT, info[0], MSYM_HIDDEN)
      else
        writer.define_sym(al_nm, ESEC_TEXT, info[0], info[1], ESYM_HIDDEN, ESTT_FUNC)
    ai += 1

  if prof
    total_fns = mod_info.fn_spans.size()
    dropped_fns = total_fns - n_compiled
    ms_scan = ((t_p[1] - t_p[0]) * ~1000.0).to_i()
    ms_ipa  = ((t_p[2] - t_p[1]) * ~1000.0).to_i()
    ms_asm  = ((t_p[3] - t_p[2]) * ~1000.0).to_i()
    ms_prs  = (prof_sec[0] * ~1000.0).to_i()
    ms_opt  = (prof_sec[1] * ~1000.0).to_i()
    ms_cg   = (prof_sec[2] * ~1000.0).to_i()
    ccall("w_eputs", "\[cinder-profile\] functions: total=" + total_fns.to_s() + " compiled=" + n_compiled.to_s() + " dce_skipped=" + dropped_fns.to_s() + " inline_cached=" + n_cached.to_s())
    ccall("w_eputs", "\[cinder-profile\] phases (ms): scan_globals=" + ms_scan.to_s() + " ipa_summaries=" + ms_ipa.to_s() + " mod_asm=" + ms_asm.to_s() + " ir_parse=" + ms_prs.to_s() + " ir_opt=" + ms_opt.to_s() + " a64_codegen=" + ms_cg.to_s())
    if is_macho
      ccall("w_eputs", "\[cinder-profile\] sections (bytes): __text=" + writer.text.len.to_s() + " __const=" + writer.rodata.len.to_s() + " __data_const=" + writer.const_data.len.to_s() + " __data=" + writer.data.len.to_s() + " __bss=" + writer.bss_size.to_s() + " syms=" + writer.sym_names.size().to_s() + " text_relocs=" + writer.text_rel_off.size().to_s())
  cinder_embed_runtime_imports(src, mod_info, writer) if runtime_slice && is_macho
  ll_emit_site_table(writer, is_macho)
  cfg.print_report("aot-a64") if cfg.print_passes
  writer
