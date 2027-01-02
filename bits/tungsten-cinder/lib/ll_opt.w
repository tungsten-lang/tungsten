# cinder/ll_opt — Pure-Tungsten AOT LLVM IR (.ll) Optimizer & Function Inliner.
#
# Operates directly on `LLFunc` SSA IR before stack/register slot allocation:
#   1. `ll_pass_inline`: Mandatory `alwaysinline` / `; tungsten:alwaysinline` expansion at all
#      optimization levels (`-O0..-O3`), plus cost-modeled heuristic function inlining (`-finline`)
#      at `-O1` (<= 15), `-O2` (<= 65), and `-O3` (<= 200, x2 for constant args).
#      Supports zero-overhead single-block splicing and full multi-block CFG splitting with
#      successor-PHI repair and return-PHI construction.
#   2. `ll_pass_sroa`: Scalar `alloca` store->load forwarding & dead write-only `alloca` elimination.
#   3. `ll_pass_const_fold`: Constant folding, algebraic identities, `i128` pack/unpack scalarization
#      (eliminates `i128` wrapper shifts/ors on inlined bignum helpers!), and `--fast` FP contraction
#      (`fmul` + `fadd` -> `fmuladd.f64`, reciprocal const division).
#   4. `ll_pass_jump_threading`: Constant `cond_br` folding, empty-block jump threading, and
#      single-incoming PHI simplification with full predecessor-PHI maintenance.
#   5. `ll_pass_gvn`: Hash-based value numbering & CSE across entry + basic blocks.
#   6. `ll_pass_licm`: Hoists loop-invariant pure expressions out of natural loop bodies into entry.
#   7. `ll_pass_strength_reduce`: Power-of-2 shift/mask strength reduction + Granlund & Montgomery
#      (PLDI 1994) 64-bit unsigned division/modulo by arbitrary constants via `:umulh`.
#   8. `ll_pass_dce`: Iterative dead pure SSA & dead PHI elimination.
#   9. `ll_pass_if_conversion`: Replace short integer branches with selects.

use ./ll_parser
use ./ll_limbs
use ./lto_strings
use ./opt_config
use ./ll_arrays
use ./ll_first_round

# 1/2: FP8 E4M3/E5M2 -> f64 bits; 3/4: f64 bits -> E4M3/E5M2; 0: not a converter.
-> ll_fp8_converter_kind(name)
  return 1 if name == "w_f8_e4m3_to_f64"
  return 2 if name == "w_f8_e5m2_to_f64"
  return 3 if name == "w_f64_to_f8_e4m3"
  return 4 if name == "w_f64_to_f8_e5m2"
  0

# ---- Shared Helpers & Inspection ----

-> ll_count_func_insts(fn_ir)
  tot = 0
  blocks = fn_ir.blocks
  nb = blocks.size()
  bi = 0
  while bi < nb
    tot += blocks[bi].n_insts()
    bi += 1
  tot

-> ll_integer_abs?(name)
  name == "abs.i64" || name == "abs.i32" || name == "abs.i16" || name == "abs.i8" || name == "abs.i1"

+ LLInst
  -> fp_multiply_add?
    return false if @op != :intrinsic || @extra == nil || @extra.size() != 3
    if @ty == LLTY_F32
      return false if @pred != "fma.f32" && @pred != "fmuladd.f32"
    elsif @ty == LLTY_F64
      return false if @pred != "fma.f64" && @pred != "fmuladd.f64"
    else
      return false
    @extra[0][0] == @ty && @extra[1][0] == @ty && @extra[2][0] == @ty

  # No side effect and no dependence on memory: safe to drop when unused, to hoist, to merge with an equal one.
  -> pure?
    op = @op
    return true if op == :copy || op == :gep || op == :umulh
    return true if op == :add || op == :sub || op == :mul || op == :and || op == :or || op == :xor
    return true if op == :shl || op == :ashr || op == :lshr
    return true if op == :fadd || op == :fsub || op == :fmul || op == :fdiv
    return true if op == :icmp || op == :fcmp || op == :select
    return true if op == :sext || op == :zext || op == :trunc || op == :inttoptr || op == :ptrtoint || op == :bitcast
    return true if op == :sitofp || op == :uitofp || op == :fptosi || op == :fptoui || op == :fptrunc || op == :fpext
    return true if op == :extractvalue || op == :extractelement || op == :pack_ov64 || op == :vec
    if op == :intrinsic
      intr = @pred
      return true if ll_integer_abs?(intr)
      return true if intr == "ctpop.i32" || intr == "bswap.i16" || intr == "bswap.i32" || intr == "bswap.i64"
      return true if intr == "smul.with.overflow.i64" || intr == "cttz.i64" || intr == "ctlz.i64" || intr == "ctpop.i64" || intr == "cttz.i32" || intr == "ctlz.i32" || intr == "cttz.i8"
      return true if intr == "sqrt.f64" || intr == "fmuladd.f64" || intr == "fma.f64" || intr == "fabs.f64" || intr == "ceil.f64" || intr == "floor.f64" || intr == "trunc.f64" || intr == "round.f64" || intr == "roundeven.f64" || intr == "minimum.f64" || intr == "maximum.f64"
      return true if intr == "sqrt.f32" || intr == "fmuladd.f32" || intr == "fma.f32" || intr == "fabs.f32" || intr == "ceil.f32" || intr == "floor.f32" || intr == "trunc.f32" || intr == "round.f32" || intr == "roundeven.f32" || intr == "minimum.f32" || intr == "maximum.f32"
      return true if intr == "fshl.i64" || intr == "fshr.i64" || intr == "fshl.i32" || intr == "fshr.i32"
      return true if intr.starts_with?("fptosi.sat.") || intr.starts_with?("fptoui.sat.")
    false

-> ll_is_pure_inst?(ins)
  ins.pure?()

-> ll_types_inline_compat?(actual_ty, formal_ty)
  return true if actual_ty == formal_ty
  is_a64 = (actual_ty == LLTY_I64 || actual_ty == LLTY_PTR)
  is_f64 = (formal_ty == LLTY_I64 || formal_ty == LLTY_PTR)
  is_a64 && is_f64

-> ll_make_copy_inst(dst_id, ty, src_k, src_v)
  ins = LLInst.new(:copy, dst_id, ty)
  ins.k0 = src_k
  ins.v0 = src_v
  ins

# Resolve transitive `[kind, val]` alias map (`val_id -> [op_kind, op_val]`) with path compression
-> ll_resolve_val_subst(subst, k, v)
  return [k, v] if k != LLOP_VAL
  first = subst[v]
  return first if first != nil && (first[0] != LLOP_VAL || subst[first[1]] == nil)
  cur_k = k
  cur_v = v
  limit = subst.size() + 2
  guard = 0
  trail = nil
  while cur_k == LLOP_VAL && subst[cur_v] != nil && guard < limit
    nxt = subst[cur_v]
    break if nxt[0] == LLOP_VAL && nxt[1] == cur_v
    if guard >= 4
      trail = [v] if trail == nil
      trail.push(cur_v)
    cur_k = nxt[0]
    cur_v = nxt[1]
    guard += 1
  res = [cur_k, cur_v]
  if trail != nil
    ti = 0
    while ti < trail.size()
      subst[trail[ti]] = res
      ti += 1
  elsif guard >= 2
    subst[v] = res
  res

# Dense membership filter for `subst` over the value ids `[0, n)`: `has[v]` iff `subst[v] != nil`. Resolving
# rewrites only existing keys, so the filter stays exact while it is applied; ids outside `[0, n)` (a `-1`
# destination can be a key) fall back to the hash.
-> ll_subst_filter(subst, n)
  has = Array.new(n, false)
  ks = subst.keys
  ki = 0
  while ki < ks.size()
    k = ks[ki]
    has[k] = true if k >= 0 && k < n && subst[k] != nil
    ki += 1
  has

# The walks below visit every operand of every instruction. They are methods of the IR classes because a
# method reads its own fields directly, while `ins.k0` from outside is a dispatched call: one call per
# instruction instead of one per field.
+ LLInst
  # `ll_apply_subst_to_func` for one instruction (not a PHI): each value operand with an entry in `subst` becomes
  # what it resolves to. `has` is the membership filter over the value ids `[0, n)`.
  -> apply_subst(subst, has, n)
    if @k0 == LLOP_VAL
      v = @v0
      if (v >= 0 && v < n) ? has[v] : (subst[v] != nil)
        r0 = ll_resolve_val_subst(subst, LLOP_VAL, v)
        @k0 = r0[0]; @v0 = r0[1]
    if @k1 == LLOP_VAL
      v = @v1
      if (v >= 0 && v < n) ? has[v] : (subst[v] != nil)
        r1 = ll_resolve_val_subst(subst, LLOP_VAL, v)
        @k1 = r1[0]; @v1 = r1[1]
    if @k2 == LLOP_VAL
      v = @v2
      if (v >= 0 && v < n) ? has[v] : (subst[v] != nil)
        r2 = ll_resolve_val_subst(subst, LLOP_VAL, v)
        @k2 = r2[0]; @v2 = r2[1]
    ex = @extra
    if ex != nil
      op = @op
      if op == :call || op == :intrinsic || op == :call_asm
        cas = op == :call_asm ? ex[1] : ex
        na = cas.size()
        ai = 0
        while ai < na
          ca = cas[ai]
          if ca[1] == LLOP_VAL
            v = ca[2]
            if (v >= 0 && v < n) ? has[v] : (subst[v] != nil)
              ra = ll_resolve_val_subst(subst, LLOP_VAL, v)
              ca[1] = ra[0]; ca[2] = ra[1]
          ai += 1
      elsif op == :gep
        na = ex.size()
        ai = 0
        while ai < na
          st = ex[ai]
          if st[0] == LLOP_VAL
            v = st[1]
            if (v >= 0 && v < n) ? has[v] : (subst[v] != nil)
              rg = ll_resolve_val_subst(subst, LLOP_VAL, v)
              st[0] = rg[0]; st[1] = rg[1]
          ai += 1
    nil

  # The same for the incoming values of a PHI.
  -> apply_subst_phi(subst, has, n)
    prs = @extra
    np = prs.size()
    j = 0
    while j < np
      pr = prs[j]
      if pr[1] == LLOP_VAL
        pv = pr[2]
        if (pv >= 0 && pv < n) ? has[pv] : (subst[pv] != nil)
          r = ll_resolve_val_subst(subst, pr[1], pv)
          pr[1] = r[0]; pr[2] = r[1]
      j += 1
    nil

  # Rewrite the three direct operands through `subst` (the forward substitution the folding passes build as
  # they go).
  -> resolve_ops(subst)
    if @k0 == LLOP_VAL && subst[@v0] != nil
      r0 = ll_resolve_val_subst(subst, LLOP_VAL, @v0)
      @k0 = r0[0]; @v0 = r0[1]
    if @k1 == LLOP_VAL && subst[@v1] != nil
      r1 = ll_resolve_val_subst(subst, LLOP_VAL, @v1)
      @k1 = r1[0]; @v1 = r1[1]
    if @k2 == LLOP_VAL && subst[@v2] != nil
      r2 = ll_resolve_val_subst(subst, LLOP_VAL, @v2)
      @k2 = r2[0]; @v2 = r2[1]
    nil

  # The same for the index of an address with a single step.
  -> resolve_step(subst)
    step = @extra[0]
    if @extra.size() == 1 && step[0] == LLOP_VAL && subst[step[1]] != nil
      r0 = ll_resolve_val_subst(subst, LLOP_VAL, step[1])
      step[0] = r0[0]; step[1] = r0[1]
    nil

  # A pure instruction whose value nobody uses (`uses`: use count per value).
  -> dead_pure?(uses)
    @dst >= 0 && uses[@dst] <= 0 && pure?()

  # `ll_count_uses` for one instruction (not a PHI): one more use for each value operand.
  -> add_uses(uses)
    uses[@v0] = uses[@v0] + 1 if @k0 == LLOP_VAL
    uses[@v1] = uses[@v1] + 1 if @k1 == LLOP_VAL
    uses[@v2] = uses[@v2] + 1 if @k2 == LLOP_VAL
    ex = @extra
    if ex != nil
      op = @op
      if op == :call || op == :intrinsic || op == :call_asm
        cas = op == :call_asm ? ex[1] : ex
        na = cas.size()
        ai = 0
        while ai < na
          ca = cas[ai]
          uses[ca[2]] = uses[ca[2]] + 1 if ca[1] == LLOP_VAL
          ai += 1
      elsif op == :gep
        na = ex.size()
        ai = 0
        while ai < na
          st = ex[ai]
          uses[st[1]] = uses[st[1]] + 1 if st[0] == LLOP_VAL
          ai += 1
    nil

  # The same for the incoming values of a PHI.
  -> add_phi_uses(uses)
    prs = @extra
    np = prs.size()
    j = 0
    while j < np
      pr = prs[j]
      uses[pr[2]] = uses[pr[2]] + 1 if pr[1] == LLOP_VAL
      j += 1
    nil

+ LLBlock
  -> apply_subst(subst, has, n)
    np = @phis.size()
    i = 0
    while i < np
      @phis[i].apply_subst_phi(subst, has, n)
      i += 1
    ni = @insts.size()
    i = 0
    while i < ni
      @insts[i].apply_subst(subst, has, n)
      i += 1
    nil

  -> add_uses(uses)
    np = @phis.size()
    i = 0
    while i < np
      @phis[i].add_phi_uses(uses)
      i += 1
    ni = @insts.size()
    i = 0
    while i < ni
      @insts[i].add_uses(uses)
      i += 1
    nil

  # Record this block (`bi`) as the defining block of each value its PHIs and instructions define, and, in
  # `defs` (when given), the defining instruction of each non-PHI value.
  -> note_defs(bi, def_blk, defs)
    np = @phis.size()
    i = 0
    while i < np
      d = @phis[i].dst
      def_blk[d] = bi if d >= 0
      i += 1
    ni = @insts.size()
    i = 0
    while i < ni
      ins = @insts[i]
      d = ins.dst
      if d >= 0
        def_blk[d] = bi
        defs[d] = ins if defs != nil
      i += 1
    nil

  # PHIs plus instructions.
  -> n_insts
    @phis.size() + @insts.size()

-> ll_apply_subst_to_func(fn_ir, subst, dense = false)
  return nil if subst.size() == 0
  # A table indexed directly by SSA id needs no hash membership
  # filter. Set its range to zero so all operands query subst itself.
  n = dense ? 0 : fn_ir.n_vals
  has = dense ? nil : ll_subst_filter(subst, n)
  blocks = fn_ir.blocks
  nb = blocks.size()
  bi = 0
  while bi < nb
    blocks[bi].apply_subst(subst, has, n)
    bi += 1
  nil

-> ll_count_uses(fn_ir)
  uses = Array.new(fn_ir.n_vals, 0)
  blocks = fn_ir.blocks
  nb = blocks.size()
  bi = 0
  while bi < nb
    blocks[bi].add_uses(uses)
    bi += 1
  uses

# ---- Pass 1: Function Inliner (`alwaysinline` + Cost-Modeled `-finline`) ----

# The method cache uses a dedicated register. Expose the symbol before
# inlining, scalar replacement or GVN so the address can't influence
# their decisions. Keep the actual loads at the point of use.
-> ll_fold_method_cache_base(fn_ir)
  sid = fn_ir.ic_sym_id
  return nil if sid < 0
  aliases = nil
  fn_ir.blocks.each ->(blk)
    insts = blk.insts
    i = 0
    kept = nil
    while i < insts.size()
      ins = insts[i]
      addr = ins.op == :intrinsic && ins.pred == "threadlocal.address.p0" && ins.dst >= 0
      arg = addr && ins.extra != nil && ins.extra.size() == 1 ? ins.extra[0] : nil
      if arg != nil && arg[1] == LLOP_SYM && arg[2] == sid
        kept = insts.slice(0, i) if kept == nil
        aliases = {} if aliases == nil
        aliases[ins.dst] = [LLOP_SYM, sid]
      elsif kept != nil
        kept.push(ins)
      i += 1
    blk.insts = kept if kept != nil
  ll_apply_subst_to_func(fn_ir, aliases) if aliases != nil
  nil

+ LLInlineContext
  rw :src, :src_ptr, :mod_info, :opt_cfg, :callee_cache, :alias_sym_id
  rw :call_counts, :const_ret_map
  ro :return_max
  ro :string_codes, :ascii_distance

  -> new(@src, @src_ptr, @mod_info, @opt_cfg)
    @callee_cache = {}
    @optional_callees = {}
    @readonly_leaves = {}
    @fp8 = @opt_cfg != nil && @opt_cfg.cpu().has?("fp8")
    @alias_sym_id = {}
    @call_counts = {}
    @const_ret_map = {}
    @return_max = {}
    if @mod_info != nil && @mod_info.aliases != nil
      ai = 0
      while ai < @mod_info.aliases.size()
        al_nm = @mod_info.aliases[ai][0]
        tg_nm = @mod_info.aliases[ai][1]
        al_id = @mod_info.sym_to_id[al_nm]
        tg_id = @mod_info.sym_to_id[tg_nm]
        if al_id != nil && tg_id != nil
          @alias_sym_id[al_id] = tg_id
        ai += 1

    # Resolve once per module. A user function with the same name is
    # not the private helper appended by the LTO merger.
    if @opt_cfg != nil && @opt_cfg.lto_enabled?() && @mod_info != nil && @mod_info.slab_buf != nil
      ids = @mod_info.sym_to_id
      if ids["__cinder_ascii_distance"] != nil && @src.ends_with?(cinder_ascii_distance_ir())
        @string_codes = ids["w_string_from_codes"]
        @ascii_distance = ll_runtime_target(self, @string_codes, "__cinder_ascii_distance")

  # Preserve caller memory facts across small, non-interposable readers.
  # Inspect the original body even for noinline functions. A declaration,
  # an unresolved alias, a synchronization operation or another call
  # (including an implicit TLS resolver) ends the proof.
  -> readonly_leaf?(ins)
    return false if ins.k0 != LLOP_SYM || ins.ty2 >= 0 || @mod_info == nil
    sid = ins.v0
    cached = @readonly_leaves[sid]
    return cached if cached != nil
    @readonly_leaves[sid] = false
    index = @mod_info.fn_span_by_sym_id[sid]
    return false if index == nil || @alias_sym_id[sid] != nil
    span = @mod_info.fn_spans[index]
    return false if span[2] - span[1] > 2048
    return false if span[0].index(" internal ") == nil && span[0].index(" private ") == nil
    body = ll_inspect_parsed(@src, @src_ptr, @mod_info, span)
    return false if !body.is_internal || body.has_returns_twice
    body.blocks.each ->(blk)
      return false if blk.phis.size() > 0
      blk.insts.each ->(op)
        return false if op.k0 == LLOP_SYM || op.k1 == LLOP_SYM || op.k2 == LLOP_SYM
        if op.op == :load
          return false if op.guarded_access?()
        elsif !(op.op in (:ret :ret_void :br :cond_br :add :sub :mul :or :xor :and :shl :lshr :ashr :icmp :select :sext :zext :trunc :copy))
          return false
    @readonly_leaves[sid] = true
    true

  -> resolve_sym_id(raw_sym_id)
    sym_id = raw_sym_id
    guard = 0
    while @alias_sym_id[sym_id] != nil && guard < 8
      sym_id = @alias_sym_id[sym_id]
      guard += 1
    sym_id

  -> span_is_alwaysinline?(span)
    hdr = span[0]
    return true if hdr.index("alwaysinline") != nil
    # Check `#N` attribute group references on `define` header
    hi = hdr.index("#")
    while hi != nil
      hend = hi + 1
      while hend < hdr.size() && hdr.byte_at(hend) >= 48 && hdr.byte_at(hend) <= 57
        hend += 1
      if hend > hi + 1
        tag = hdr.slice(hi, hend - hi)
        return true if @mod_info.attr_groups[tag] == :always
      hi = hdr.index("#", hend)
    # Honor body directives even after a long prologue. Scan for
    # comment delimiters without making a copy of the function.
    pos = span[1]
    stop = span[2]
    while pos + 23 <= stop
      pos = ll_find_any3(@src_ptr, pos, stop, 59, 59, 59)
      break if pos + 23 > stop
      return true if @src.slice(pos, 23) == "; tungsten:alwaysinline"
      pos += 1
    false

  # `fn_ir` is a freshly parsed function about to be compiled. When the inliner will want it as a callee later
  # (a direct call names it, `get_callee` has not seen it yet and would not turn it away unparsed), a copy of
  # the parse is left for `ll_parse_callee`, so the text is not parsed again. The guess can only cost a copy.
  # Populate a bounded set before fork. The optimizer takes its own
  # pristine copy, leaving the simplified callee available in all workers.
  # Never reuse across modules, target settings or compiler invocations.
  -> share_frequent_callees(jobs)
    return 0 if jobs < 2 || @opt_cfg.opt_level < 3 || !@opt_cfg.pass_enabled?("inline")
    limit = 131072
    shared = 0
    @call_counts.keys().each ->(sid)
      next if @call_counts[sid] < jobs * 2 || @callee_cache[sid] != nil
      idx = @mod_info.fn_span_by_sym_id[sid]
      next if idx == nil
      span = @mod_info.fn_spans[idx]
      size = span[2] - span[1]
      next if size > 4096 || size > limit
      cal = get_resolved_callee(sid, false)
      next if cal == nil
      limit -= size
      shared += 1
    shared

  -> keep_parse_for_callee(fn_ir)
    return nil if @mod_info == nil || @call_counts.size() == 0
    sym_id = @mod_info.sym_to_id[fn_ir.name]
    return nil if sym_id == nil || @call_counts[sym_id] == nil || @callee_cache[sym_id] != nil
    span_idx = @mod_info.fn_span_by_sym_id[sym_id]
    return nil if span_idx == nil
    span = @mod_info.fn_spans[span_idx]
    return nil if fn_ir.inline_hint == :never
    if fn_ir.inline_hint != :always
      return nil if @opt_cfg == nil || !@opt_cfg.pass_enabled?("inline")
      return nil if span[0].index("noinline") != nil
      max_b = @opt_cfg.opt_level >= 3 ? 45000 : (@opt_cfg.opt_level == 2 ? 12000 : 2400)
      return nil if span[2] - span[1] > max_b
    @mod_info.callee_stash[span[1]] = fn_ir.clone_parsed()
    nil

  -> get_callee(raw_sym_id, only_always)
    get_resolved_callee(resolve_sym_id(raw_sym_id), only_always)

  -> get_resolved_callee(sym_id, only_always)
    return nil if only_always && @optional_callees[sym_id]
    # SCCP can populate the cache before the first inlining request.
    return nil if @fp8 && ll_fp8_converter_kind(@mod_info.sym_list[sym_id]) != 0
    cached = @callee_cache[sym_id]
    if cached != nil
      return nil if cached == :skip
      return nil if only_always && cached.inline_hint != :always
      return cached
    span_idx = @mod_info.fn_span_by_sym_id[sym_id]
    if span_idx == nil
      @callee_cache[sym_id] = :skip
      return nil
    span = @mod_info.fn_spans[span_idx]
    # A full caller needs only mandatory bodies. Remember negative
    # header checks separately so smaller callers can still inline.
    is_alw = !@optional_callees[sym_id] && span_is_alwaysinline?(span)
    if only_always && !is_alw
      @optional_callees[sym_id] = true
      return nil
    if !is_alw
      hdr = span[0]
      if hdr.index("noinline") != nil
        @callee_cache[sym_id] = :skip
        return nil
      blen = span[2] - span[1]
      max_b = @opt_cfg.opt_level >= 3 ? 45000 : (@opt_cfg.opt_level == 2 ? 12000 : 2400)
      if blen > max_b
        @callee_cache[sym_id] = :skip
        return nil
    cal_ir = ll_parse_callee(@src, @src_ptr, @mod_info, span)
    if cal_ir.inline_hint == :never
      @callee_cache[sym_id] = :skip
      return nil
    # Pre-simplify callee (`sroa` + `const-fold` + `jump-threading` + `dce`) once before caching
    # so `%vs.*` allocas disappear and cost estimation reflects actual simplified IR!
    if @opt_cfg == nil || @opt_cfg.opt_level >= 1
      ll_fold_method_cache_base(cal_ir)
      ll_pass_sroa(cal_ir)
      ll_pass_const_fold(cal_ir, @opt_cfg)
      ll_pass_jump_threading(cal_ir)
      ll_pass_dce(cal_ir)
    @callee_cache[sym_id] = cal_ir
    return nil if only_always && cal_ir.inline_hint != :always
    cal_ir

-> ll_estimate_inline_cost(callee, call_ins)
  # The body's share of the cost is computed once per (cached, never mutated) callee.
  cost = callee.inline_base_cost
  if cost == nil
    cost = ll_inline_body_cost(callee)
    callee.inline_base_cost = cost
  cargs = call_ins.extra
  if cargs != nil && cargs.size() > 0
    all_imm = true
    ai = 0
    while ai < cargs.size()
      if cargs[ai][1] == LLOP_IMM
        cost -= 8
      else
        all_imm = false
      ai += 1
    cost -= 15 if all_imm
  cost < 0 ? 0 : cost

# Estimate only the paths left after folding comparisons against constant
# arguments. Do this on near misses, without modifying the shared callee.
-> ll_specialized_inline_cost(callee, args, estimate)
  edges = nil
  callee.blocks.each ->(blk)
    n = blk.insts.size()
    next if n < 2
    br = blk.insts[n - 1]
    next if br.op != :cond_br || br.k0 != LLOP_VAL
    cmp = blk.insts[n - 2]
    next if cmp.op != :icmp || cmp.dst != br.v0 || !(cmp.pred in (:eq :ne))
    next if cmp.ty != LLTY_I64 && cmp.ty != LLTY_PTR
    next if cmp.k0 != LLOP_VAL || cmp.v0 >= args.size() || cmp.k1 != LLOP_IMM
    arg = args[cmp.v0]
    next if arg[1] != LLOP_IMM
    edges = {} if edges == nil
    take = (arg[2] == cmp.v1) == (cmp.pred == :eq)
    edges[blk.id] = take ? br.v1 : br.v2
  return estimate if edges == nil
  live = ll_reachable_blocks(callee.blocks, edges)
  return estimate if live[1] == callee.blocks.size()
  estimate - callee.inline_base_cost + ll_inline_body_cost(callee, live[0])

-> ll_inline_body_cost(callee, reach = nil)
  cost = 0
  bi = 0
  while bi < callee.blocks.size()
    if reach != nil && !reach[bi]
      bi += 1
      next
    blk = callee.blocks[bi]
    cost += 2 if bi > 0
    cost += blk.phis.size()
    ii = 0
    while ii < blk.insts.size()
      ins = blk.insts[ii]
      op = ins.op
      if op == :load || op == :store
        cost += 2
      elsif op == :call
        cost += 4
      elsif op == :call_asm
        cost += 2 + (ins.extra[0].size() / 8)
      elsif op == :switch
        cost += 12
      elsif op == :inttoptr || op == :ptrtoint || op == :bitcast
        cost += 0
      elsif op != :br && op != :ret && op != :ret_void
        cost += 1
      ii += 1
    bi += 1
  cost -= 10 if callee.is_internal
  cost

+ LLFunc
  # Reserve the contiguous caller ids in one pass over the type table.
  # Parameters come from the call and retain nil entries in this map.
  -> reserve_inline_values(callee)
    n = callee.n_vals
    i = callee.n_params
    types = callee.val_tys
    ids = Array.new(n, nil)
    while i < n
      ids[i] = @n_vals
      @val_tys.push(types[i])
      @n_vals += 1
      i += 1
    ids

# `val_remap` is indexed by callee value id (nil for parameters, which `param_ops` maps).
-> ll_remap_inline_op(k, v, param_ops, val_remap)
  return [k, v] if k != LLOP_VAL
  return param_ops[v] if v < param_ops.size()
  nv = v < val_remap.size() ? val_remap[v] : nil
  [LLOP_VAL, nv != nil ? nv : v]

+ LLInst
  # The argument belongs to a deep clone. Update its kind/value
  # fields in place to avoid an intermediate operand.
  -> remap_argument(arg, k, params, ids)
    id = arg[k + 1]
    if id < params.size()
      src = params[id]
      arg[k] = src[0]
      arg[k + 1] = src[1]
    elsif id < ids.size() && ids[id] != nil
      arg[k + 1] = ids[id]
    nil

  # Rewrite this fresh copy of a callee's instruction for the caller it is inlined into. `maps` is
  # `[param_ops, val_remap, blk_remap]`: the call's argument per callee parameter, the caller's value per callee
  # value and the caller's block per callee block (nil for a single-block callee). When a call with a source
  # position is inlined, that position is `maps[3]` and goes to the callee's calls that have none of their own.
  # Returns the instruction.
  -> remap_for_inline(maps, alloca_base)
    param_ops = maps[0]
    val_remap = maps[1]
    blk_remap = maps[2]
    if @dst >= 0
      nd = @dst < val_remap.size() ? val_remap[@dst] : nil
      @dst = nd if nd != nil
    op = @op
    if op == :alloca
      @v0 = @v0 + alloca_base
      return self
    if op == :br
      @v0 = blk_remap[@v0]
      return self
    if @k0 == LLOP_VAL
      if @v0 < param_ops.size()
        r0 = param_ops[@v0]
        @k0 = r0[0]; @v0 = r0[1]
      elsif @v0 < val_remap.size() && val_remap[@v0] != nil
        @v0 = val_remap[@v0]
    if op == :cond_br
      @v1 = blk_remap[@v1]
      @v2 = blk_remap[@v2]
      return self
    if op == :switch
      @v1 = blk_remap[@v1]
      ex = @extra
      ci = 0
      while ci < ex.size()
        ex[ci][1] = blk_remap[ex[ci][1]]
        ci += 1
      return self
    if op == :phi
      ex = @extra
      pi = 0
      while pi < ex.size()
        pr = ex[pi]
        pr[0] = blk_remap[pr[0]]
        remap_argument(pr, 1, param_ops, val_remap) if pr[1] == LLOP_VAL
        pi += 1
      return self

    if @k1 == LLOP_VAL
      if @v1 < param_ops.size()
        r1 = param_ops[@v1]
        @k1 = r1[0]; @v1 = r1[1]
      elsif @v1 < val_remap.size() && val_remap[@v1] != nil
        @v1 = val_remap[@v1]
    if @k2 == LLOP_VAL
      if @v2 < param_ops.size()
        r2 = param_ops[@v2]
        @k2 = r2[0]; @v2 = r2[1]
      elsif @v2 < val_remap.size() && val_remap[@v2] != nil
        @v2 = val_remap[@v2]
    @at = maps[3] if op == :call && @at == nil && maps.size() == 4
    ex = @extra
    if ex != nil
      if op == :call || op == :intrinsic || op == :call_asm
        cas = op == :call_asm ? ex[1] : ex
        ai = 0
        while ai < cas.size()
          ca = cas[ai]
          remap_argument(ca, 1, param_ops, val_remap) if ca[1] == LLOP_VAL
          ai += 1
      elsif op == :gep
        ai = 0
        while ai < ex.size()
          st = ex[ai]
          remap_argument(st, 0, param_ops, val_remap) if st[0] == LLOP_VAL
          ai += 1
    self

-> ll_clone_inst_for_inline(ins, param_ops, val_remap, blk_remap, alloca_base)
  ins.clone().remap_for_inline([param_ops, val_remap, blk_remap], alloca_base)

# When caller block `orig_bid` is split into `orig_bid ... -> cont_bid`, every successor of `cont_bid`
# that had PHI incoming edges from `orig_bid` now receives control from `cont_bid`!
-> ll_repair_split_succ_phis(fn_ir, cont_blk, orig_bid, cont_bid)
  return nil if cont_blk.insts.size() == 0
  term = cont_blk.insts[cont_blk.insts.size() - 1]
  succs = []
  if term.op == :br
    succs.push(term.v0)
  elsif term.op == :cond_br
    succs.push(term.v1)
    succs.push(term.v2) if term.v2 != term.v1
  elsif term.op == :switch
    succs.push(term.v1)
    ci = 0
    while ci < term.extra.size()
      sb = term.extra[ci][1]
      succs.push(sb) if !succs.include?(sb)
      ci += 1
  si = 0
  while si < succs.size()
    sblk = fn_ir.blocks[succs[si]]
    pi = 0
    while pi < sblk.phis.size()
      prs = sblk.phis[pi].extra
      j = 0
      while j < prs.size()
        prs[j][0] = cont_bid if prs[j][0] == orig_bid
        j += 1
      pi += 1
    si += 1
  nil

-> ll_callee_can_inline?(caller, caller_bid, call_ins, callee)
  return false if callee == nil || callee.name == caller.name
  return false if callee.inline_hint == :never || callee.blocks.size() == 0
  return false if callee.is_preserve_most && !caller.is_preserve_most
  cargs = call_ins.extra
  nargs = cargs != nil ? cargs.size() : 0
  return false if nargs != callee.n_params
  return false if !ll_types_inline_compat?(call_ins.ty, callee.ret_ty)
  pi = 0
  while pi < nargs
    return false if !ll_types_inline_compat?(cargs[pi][0], callee.param_tys[pi])
    pi += 1
  # `callee.alloca_bytes` are static frame slots in `fn_ir.alloca_bytes` (never dynamic SP bumps);
  # bound frame growth for heuristic inlining into non-entry blocks to <= 256 bytes.
  return false if callee.alloca_bytes > 256 && caller_bid != 0 && callee.inline_hint != :always
  # Ensure at least one return exists when caller expects a return value
  if call_ins.dst >= 0
    has_ret = callee.has_ret_memo
    if has_ret == nil
      has_ret = false
      bi = 0
      while bi < callee.blocks.size()
        b = callee.blocks[bi]
        if b.insts.size() > 0 && b.insts[b.insts.size() - 1].op == :ret
          has_ret = true
        bi += 1
      callee.has_ret_memo = has_ret
    return false if !has_ret
  true

LL_IPA_SC = i64[4]

# The next line of `[pos, b_end)` that has the text `call `, then a `@`, then a `(`. Returns the position of the
# line after it (-1 when no line is left) with out[0] = 1 and the start and length of the bare name between
# that `@` and `(` in out[1], out[2]; or, when the line has a quote or the name is not a bare identifier,
# out[0] = 2 and the start and length of the whole line, for the caller to read with the string functions.
-> ll_ipa_next_call(out, p, pos, b_end) (i64[] i64 i64 i64) i64
  while pos < b_end
    # Only a line with an `@` can qualify: find the next one and back up to the start of its line (`pos` is
    # the start of a line).
    i = ll_find_any3(p, pos, b_end, 64, 64, 64)
    return -1 if i >= b_end
    while i > pos && ll_load_u8_raw(p, i - 1) != 10
      i -= 1
    pos = i
    st = 0
    quoted = 0
    at = 0
    lp = 0
    while i < b_end
      b = ll_load_u8_raw(p, i)
      break if b == 10
      if b == 34
        quoted = 1
      elsif st == 0
        if b == 99 && i + 4 < b_end && ll_pack5(p, i, 5) == 139257995619     # `call `
          st = 1
          i += 4
      elsif st == 1
        if b == 64
          at = i
          st = 2
      elsif st == 2
        if b == 40
          lp = i
          st = 3
      i += 1
    if st == 3 && quoted == 0 && lp > at + 1 && ll_ident_end(p, at + 1, lp) == lp
      out[0] = 1
      out[1] = at + 1
      out[2] = lp - at - 1
      return i + 1
    if st == 3 || (st > 0 && quoted == 1)
      out[0] = 2
      out[1] = pos
      out[2] = i - pos
      return i + 1
    pos = i + 1
  -1

# Interprocedural constant-return discovery & whole-module call-site counting (`ipa-sccp` + single-caller LTO boost):
#   - Counts direct call references per target symbol across the module so single-caller `internal`
#     functions get a 2.5x inline threshold boost (inlining eliminates the out-of-line body!).
#   - Identifies side-effect-free functions whose simplified body unconditionally returns an immediate
#     constant (`ret i64 C`), allowing callers to fold `call @fn(...)` directly to `C` even with `-fno-inline`!
-> ll_build_ipa_summaries(src, src_ptr, mod_info, inl_ctx, opt_cfg)
  return nil if mod_info == nil || inl_ctx == nil
  do_sccp = opt_cfg != nil && opt_cfg.pass_enabled?("ipa-sccp")
  n_spans = mod_info.fn_spans.size()
  fi = 0
  while fi < n_spans
    span = mod_info.fn_spans[fi]
    b_start = span[1]
    b_end = span[2]
    # Byte-level scan for `call ... @<sym>(` to populate `call_counts` without full IR parse: per line, the
    # first `call `, the first `@` after it and the first `(` after that (`ll_ipa_next_call`).
    pos = ll_ipa_next_call(LL_IPA_SC, src_ptr, b_start, b_end)
    while pos >= 0
      cnm = nil
      if LL_IPA_SC[0] == 1
        cnm = src.slice(LL_IPA_SC[1], LL_IPA_SC[2])
      else
        # A line with a quote in it, or with something other than a bare name between `@` and `(`.
        ln = src.slice(LL_IPA_SC[1], LL_IPA_SC[2])
        c_idx = ln.index("call ")
        if c_idx != nil
          at_i = ll_index_outside_quotes(ln, 64, c_idx + 5)
          if at_i >= 0
            lp_i = ll_index_outside_quotes(ln, 40, at_i + 1)
            cnm = ll_clean_sym(ln.slice(at_i, lp_i - at_i)) if lp_i > at_i
      if cnm != nil
        raw_sid = mod_info.sym_to_id[cnm]
        if raw_sid != nil
          sid = inl_ctx.resolve_sym_id(raw_sid)
          prev_c = inl_ctx.call_counts[sid]
          inl_ctx.call_counts[sid] = (prev_c == nil ? 1 : (prev_c + 1))
      pos = ll_ipa_next_call(LL_IPA_SC, src_ptr, pos, b_end)

    # Summarize tiny single-block functions, including noinline callees.
    if do_sccp && (b_end - b_start) <= 320
      hdr = span[0]
      if hdr.index("weak") == nil && hdr.index("linkonce") == nil
        at_h = ll_index_outside_quotes(hdr, 64, 0)
        lp_h = ll_index_outside_quotes(hdr, 40, at_h)
        fnm = ll_clean_sym(hdr.slice(at_h, lp_h - at_h))
        fsid = mod_info.sym_to_id[fnm]
        if fsid != nil
          cal = ll_parse_callee(src, src_ptr, mod_info, span)
          ll_pass_sroa(cal)
          ll_pass_const_fold(cal, opt_cfg)
          ll_pass_jump_threading(cal)
          ll_pass_dce(cal)
          inl_ctx.callee_cache[fsid] = cal if cal.inline_hint != :never
          if cal.blocks.size() == 1 && cal.blocks[0].phis.size() == 0
            insts = cal.blocks[0].insts
            if insts.size() >= 1
              last_i = insts[insts.size() - 1]
              if last_i.op == :ret && last_i.k0 == LLOP_IMM
                pure_all = true
                ki = 0
                while ki < insts.size() - 1
                  if !ll_is_pure_inst?(insts[ki])
                    pure_all = false
                    break
                  ki += 1
                inl_ctx.const_ret_map[fsid] = [last_i.ty, last_i.v0] if pure_all
              elsif cal.is_internal && last_i.op == :ret && last_i.ty == LLTY_I64 && last_i.k0 == LLOP_VAL
                # A local definition cannot be interposed. Propagate only
                # a fact about its result. The call and its effects remain.
                defs = Array.new(cal.n_vals, nil)
                insts.each ->(ins)
                  defs[ins.dst] = ins if ins.dst >= 0
                cap = ll_nonnegative_max(defs, last_i.k0, last_i.v0, 6)
                inl_ctx.return_max[fsid] = cap if cap != nil
    fi += 1
  nil

-> ll_rewrite_raw_box_lhs(fn_ir, mod_info)
  return nil if fn_ir == nil || mod_info == nil
  raw_lt_sid = mod_info.sym_to_id["__cinder_lt_raw_lhs"]
  int_fast_sid = mod_info.sym_to_id["__w_int_fast"]
  lt_fast_sid = mod_info.sym_to_id["__w_lt_fast"]
  raw_band_sid = mod_info.sym_to_id["__cinder_band_raw_lhs"]
  band_fast_sid = mod_info.sym_to_id["__w_band_fast"]
  can_lt = raw_lt_sid != nil && lt_fast_sid != nil
  can_band = raw_band_sid != nil && band_fast_sid != nil
  return nil if int_fast_sid == nil || (!can_lt && !can_band)
  uses = ll_count_uses(fn_ir)
  bi = 0
  while bi < fn_ir.blocks.size()
    blk = fn_ir.blocks[bi]
    box_def = nil
    ii = 0
    while ii < blk.insts.size()
      ins = blk.insts[ii]
      if ins.op == :call && ins.k0 == LLOP_SYM && ins.dst >= 0 && ins.extra != nil
        if ins.v0 == int_fast_sid && ins.extra.size() == 1 && uses[ins.dst] == 1
          box_def = {} if box_def == nil
          box_def[ins.dst] = [ii, ins.extra[0][1], ins.extra[0][2]]
        elsif box_def != nil && ins.extra.size() == 2 && ins.extra[0][1] == LLOP_VAL
          bd = box_def[ins.extra[0][2]]
          if bd != nil && ((can_lt && ins.v0 == lt_fast_sid) || (can_band && ins.v0 == band_fast_sid && bd[0] == ii - 1))
            ins.v0 = ins.v0 == lt_fast_sid ? raw_lt_sid : raw_band_sid
            ins.extra[0] = [LLTY_I64, bd[1], bd[2]]
            blk.insts[bd[0]] = ll_make_copy_inst(blk.insts[bd[0]].dst, LLTY_I64, LLOP_IMM, 0)
      ii += 1
    bi += 1
  nil

# Keep a program's own definition or alias of a runtime function intact.
-> ll_runtime_target(ctx, original, name)
  info = ctx.mod_info
  return nil if original == nil || info.fn_span_by_sym_id[original] != nil || ctx.alias_sym_id[original] != nil
  target = info.sym_to_id[name]
  target != nil && info.fn_span_by_sym_id[target] != nil ? target : nil

# w_to_i64 reads the original low word for both immediate and heap
# integers. Elide a box only if the unbox and optional generic release
# account for every use, including PHI operands in other blocks.
-> ll_integer_unary?(ins, target, id, ty)
  return false if target == nil || ins.op != :call || ins.k0 != LLOP_SYM || ins.v0 != target || ins.ty != ty || ins.ty2 >= 0
  args = ins.extra
  args != nil && args.size() == 1 && args[0][0] == LLTY_I64 && args[0][1] == LLOP_VAL && args[0][2] == id

-> ll_elide_integer_boxes(fn_ir, calls)
  return nil if calls == nil || calls[:integer_boxes] == nil
  boxes = calls[:integer_boxes]
  uses = nil
  fn_ir.blocks.each ->(blk)
    insts = blk.insts
    i = 0
    kept = nil
    while i + 1 < insts.size()
      box = insts[i]
      i += 1
      if box.op == :call && box.k0 == LLOP_SYM && boxes[box.v0] && box.ty == LLTY_I64 && box.ty2 < 0 && box.dst >= 0
        cast = insts[i]
        args = box.extra
        if args != nil && args.size() == 1 && args[0][0] == LLTY_I64 && cast.dst >= 0 && ll_integer_unary?(cast, calls[:unbox_integer], box.dst, LLTY_I64)
          uses = ll_count_uses(fn_ir) if uses == nil
          drop = i + 1 < insts.size() && insts[i + 1].dst < 0 && ll_integer_unary?(insts[i + 1], calls[:drop_integer], box.dst, LLTY_VOID)
          if uses[box.dst] == (drop ? 2 : 1)
            kept = insts.slice(0, i - 1) if kept == nil
            kept.push(ll_make_copy_inst(cast.dst, LLTY_I64, args[0][1], args[0][2]))
            i += drop ? 2 : 1
            next
      kept.push(box) if kept != nil
    if kept != nil
      kept.push(insts[i]) if i < insts.size()
      blk.insts = kept
  nil

# Recognize a single-use to_s().size() before expanding either call.
# Only the address of the second cache may intervene. Keep the original
# receiver, both caches and the dynamic conversion on the slow path.
-> ll_specialize_to_s(fn_ir, info)
  native = info.native_calls
  return nil if native == nil || native[:to_s] == nil
  convert = info.sym_to_id["w_fast_to_s"]
  size = info.sym_to_id["w_fast_size"]
  digits = native[:digits]
  digits = nil if fn_ir.name == "__cinder_decimal_size"
  uses = nil
  bi = 0
  while bi < fn_ir.blocks.size()
    insts = fn_ir.blocks[bi].insts
    bi += 1
    i = 0
    while i < insts.size()
      ins = insts[i]
      i += 1
      next if ins.op != :call || ins.k0 != LLOP_SYM || ins.v0 != convert || ins.ty != LLTY_I64 || ins.ty2 >= 0
      args = ins.extra
      next if args == nil || args.size() != 2 || args[0][0] != LLTY_I64 || args[1][0] != LLTY_PTR
      ins.v0 = native[:to_s]
      next if digits == nil || ins.dst < 0
      j = i
      j += 1 if j < insts.size() && insts[j].op == :gep
      next if j >= insts.size()
      user = insts[j]
      next if user.op != :call || user.k0 != LLOP_SYM || user.v0 != size || user.ty != LLTY_I64 || user.ty2 >= 0
      pair = user.extra
      next if pair == nil || pair.size() != 2 || pair[0][0] != LLTY_I64 || pair[1][0] != LLTY_PTR
      next if pair[0][1] != LLOP_VAL || pair[0][2] != ins.dst
      uses = ll_count_uses(fn_ir) if uses == nil
      next if uses[ins.dst] != 1
      user.v0 = digits
      user.extra = [args[0], args[1], pair[1]]
      insts[i - 1] = ll_make_copy_inst(ins.dst, LLTY_I64, LLOP_IMM, 0)
  nil

# Preserve a bounded array read and its sole integer cast until the
# indexed-loop planner can see the promoted induction variable. Inlining
# either helper would split the backedge into guards and slow paths.
-> ll_array_word_pair(insts, calls)
  return nil if calls == nil || calls[:word_get] == nil || calls[:word_cast] == nil
  get = nil
  cast = nil
  masks = {}
  insts.each ->(ins)
    if ins.op == :and && ins.ty == LLTY_I64 && ins.k1 == LLOP_IMM
      v = ins.v1
      masks[ins.dst] = v if v > 0 && v <= 31 && (v & (v + 1)) == 0
    elsif ins.op == :call
      return nil if ins.k0 != LLOP_SYM || ins.ty != LLTY_I64 || ins.ty2 >= 0 || ins.dst < 0
      args = ins.extra
      return nil if args == nil || args.empty?() || args[0][0] != LLTY_I64 || args[0][1] != LLOP_VAL
      if ins.v0 == calls[:word_get] && get == nil && args.size() == 2
        return nil if args[1][0] != LLTY_I64 || args[1][1] != LLOP_VAL || masks[args[1][2]] == nil
        get = ins
      elsif ins.v0 == calls[:word_cast] && cast == nil && get != nil && args.size() == 1 && args[0][2] == get.dst
        cast = ins
      else
        return nil
  return nil if cast == nil
  [get, cast, masks[get.extra[1][2]]]

# Restrict dynamic indexing to the original loop backedges. Inlining
# introduces backward jumps of its own, including the fallback call.
-> ll_specialize_loop_indexing(fn_ir, inl_ctx)
  info = inl_ctx.mod_info
  return nil if info == nil
  get = info.sym_to_id["w_fast_idx_get"]
  set_idx = info.sym_to_id["w_fast_idx_set"]
  raw = info.sym_to_id["w_index_raw_i64"]
  fast = ll_runtime_target(inl_ctx, get, "__cinder_loop_idx_get")
  native_index = raw != nil && info.native_calls != nil && info.native_calls[raw] == :index_i64
  hash_get = info.native_calls == nil ? ll_runtime_target(inl_ctx, raw, "__cinder_loop_index_i64") : nil
  write = ll_runtime_target(inl_ctx, set_idx, "__cinder_loop_idx_set")
  words = info.native_calls != nil && info.native_calls[:word_get] != nil && info.native_calls[:word_cast] != nil
  return nil if fast == nil && !native_index && hash_get == nil && write == nil && !words
  uses = nil
  fn_ir.blocks.each ->(blk)
    insts = blk.insts
    next if insts.size() < 2
    last = insts[insts.size() - 1]
    next if last.op != :br || last.v0 > blk.id
    if words && insts.size() <= 49 && blk.has_call?()
      pair = ll_array_word_pair(insts, info.native_calls)
      if pair != nil
        uses = ll_count_uses(fn_ir) if uses == nil
        if uses[pair[0].dst] == 1
          pair[0].pred = :loop_word
          pair[1].pred = :loop_word
    insts.each ->(ins)
      next if ins.op != :call || ins.k0 != LLOP_SYM || ins.ty != LLTY_I64
      args = ins.extra
      next if args == nil || args.size() < 2 || args[1][1] != LLOP_VAL
      next if args[0][0] != LLTY_I64 || args[1][0] != LLTY_I64
      if fast != nil && ins.v0 == get && args.size() == 3 && args[2][0] == LLTY_PTR
        ins.v0 = fast
      elsif write != nil && ins.v0 == set_idx && args.size() == 4 && args[2][0] == LLTY_I64 && args[3][0] == LLTY_PTR
        if info.native_calls != nil && info.native_calls[set_idx] == :index_set && ins.pred == nil
          ins.pred = :loop_store
        else
          ins.v0 = write
      elsif ins.v0 == raw && args.size() == 2
        # Keep the original call and its operands for the ARM64 fallback.
        if native_index
          ins.pred = :loop_index
        elsif hash_get != nil
          ins.v0 = hash_get
  nil

-> ll_is_cold_callee_name?(nm)
  return false if nm == nil
  nm.index("slow") != nil || nm.index("cold") != nil || nm.index("raise") != nil || nm.index("panic") != nil || nm.index("collect") != nil || nm.index("abort") != nil || nm.index("flush") != nil

# Expose a box's consumers before always-inline expansion splits the
# latch. Only one small, single-call-site helper per original backedge
# can use this allowance in a caller above the usual size threshold.
-> ll_box_wrapper?(ctx, user, boxed, threshold)
  return false if user.op != :call || user.k0 != LLOP_SYM || user.extra == nil
  return false if ctx.call_counts[user.v0] != 1
  consumed = false
  user.extra.each ->(arg)
    consumed = true if arg[1] == LLOP_VAL && arg[2] == boxed
  return false if !consumed
  cal = ctx.get_callee(user.v0, false)
  return false if cal == nil || !cal.is_internal || cal.blocks.size() != 1
  return false if cal.blocks[0].insts.size() > 16 || ll_is_cold_callee_name?(cal.name)
  ll_estimate_inline_cost(cal, user) <= threshold

# w_string_from_codes is overloaded. Only its raw -3 operation computes
# edit distance. An array length or another string operation must not be
# routed through the specialized implementation.
-> ll_ascii_distance_call?(ins)
  args = ins.extra
  return false if ins.ty != LLTY_I64 || ins.ty2 >= 0 || args == nil || args.size() != 3
  return false if args[0][0] != LLTY_I64 || args[1][0] != LLTY_I64 || args[2][0] != LLTY_I64
  args[2][1] == LLOP_IMM && args[2][2] == -3

# Keep a dispatcher small when every call is a final transfer to a
# worker. Inlining even one allocator here can force a frame, spills
# and a shared epilogue on all of the unrelated arms.
-> ll_tail_dispatch?(fn_ir)
  return false if fn_ir.blocks.size() < 6 || fn_ir.is_preserve_most || fn_ir.ret_ty != LLTY_I64
  calls = 0
  switched = false
  fn_ir.blocks.each ->(blk)
    ops = blk.insts
    n = ops.size()
    switched = true if n > 0 && ops[n - 1].op == :switch
    ops.each ->(ins)
      next if ins.op != :call
      return false if n < 2 || ins != ops[n - 2] || ins.k0 != LLOP_SYM || ins.ty2 >= 0 || ins.ty != LLTY_I64
      ret = ops[n - 1]
      return false if ret.op != :ret || ret.k0 != LLOP_VAL || ret.v0 != ins.dst
      return false if ins.extra == nil || ins.extra.size() > 5
      ins.extra.each ->(arg)
        return false if arg[0] != LLTY_I64 && arg[0] != LLTY_PTR
        return false if arg[1] != LLOP_VAL && arg[1] != LLOP_IMM
      calls += 1
  switched && calls >= 5

# A cache hit or explicit type guard already paid for this comparison.
# Specialize the exact SSA target only on its unique equality edge.
# Leave the miss path and shared successors fully dynamic.
-> ll_direct_guarded_calls(fn_ir, ctx)
  incoming = nil
  blocks = fn_ir.blocks
  blocks.each ->(head)
    n = head.insts.size()
    next if n < 2
    br = head.insts[n - 1]
    next if br.op != :cond_br || br.k0 != LLOP_VAL
    cmp = head.insts[n - 2]
    next if cmp.op != :icmp || cmp.ty != LLTY_PTR || cmp.dst != br.v0 || !(cmp.pred in (:eq :ne))
    if cmp.k0 == LLOP_VAL && cmp.k1 == LLOP_SYM
      target = cmp.v0
      sym = cmp.v1
    elsif cmp.k1 == LLOP_VAL && cmp.k0 == LLOP_SYM
      target = cmp.v1
      sym = cmp.v0
    else
      next
    hit = cmp.pred == :eq ? br.v1 : br.v2
    next if hit <= 0 || hit == head.id || ctx.mod_info.fn_span_by_sym_id[sym] == nil || ctx.alias_sym_id[sym] != nil
    incoming = ll_incoming_counts(blocks) if incoming == nil
    next if incoming[hit] != 1
    blocks[hit].insts.each ->(call)
      next if call.op != :call || call.k0 != LLOP_VAL || call.v0 != target || call.ty2 >= 0
      callee = ctx.get_resolved_callee(sym, false)
      next if callee == nil || !callee.is_internal || callee.is_preserve_most
      next if !ll_callee_can_inline?(fn_ir, hit, call, callee)
      call.k0 = LLOP_SYM
      call.v0 = sym
  nil

-> ll_pass_inline(fn_ir, inl_ctx, opt_cfg)
  return nil if fn_ir == nil || inl_ctx == nil
  allow_always = opt_cfg == nil || opt_cfg.pass_enabled?("always-inline")
  allow_heur = opt_cfg != nil && opt_cfg.pass_enabled?("inline")
  return nil if !allow_always && !allow_heur
  # The pre-inline specializations and the inliner all require a call.
  # Check the current body, including indirect calls that a guard can resolve.
  # Reuse the first walk on leaves instead of running each matcher in turn.
  if allow_always && allow_heur && opt_cfg.opt_level >= 3
    i = 0
    while i < fn_ir.blocks.size() && !fn_ir.blocks[i].has_call?()
      i += 1
    return nil if i == fn_ir.blocks.size()
  if opt_cfg == nil || opt_cfg.opt_level >= 1
    ll_rewrite_raw_box_lhs(fn_ir, inl_ctx.mod_info)
  if allow_always && allow_heur && opt_cfg.opt_level >= 3
    if inl_ctx.mod_info != nil
      ll_elide_integer_boxes(fn_ir, inl_ctx.mod_info.native_calls) if opt_cfg.pass_enabled?("sroa")
      ll_direct_guarded_calls(fn_ir, inl_ctx) if fn_ir.blocks.size() > 1
      ll_specialize_to_s(fn_ir, inl_ctx.mod_info)
    ll_specialize_loop_indexing(fn_ir, inl_ctx)
    if opt_cfg.cpu().arch == "arm64" && opt_cfg.pass_enabled?("leaf-frame-elim") && ll_tail_dispatch?(fn_ir)
      allow_heur = false

  thresh = opt_cfg != nil ? opt_cfg.inline_threshold() : 65
  only_always = !allow_heur
  use_sccp = opt_cfg != nil && opt_cfg.pass_enabled?("ipa-sccp")
  box = nil
  codes = nil
  if allow_heur && allow_always && opt_cfg.opt_level >= 3 && inl_ctx.mod_info != nil
    box = inl_ctx.mod_info.sym_to_id["__w_int_fast"]
    codes = inl_ctx.string_codes if inl_ctx.ascii_distance != nil && fn_ir.name != "__cinder_ascii_distance"
  orig_n = fn_ir.blocks.size()
  deferred = false
  round = 0
  changed = true
  while changed && round < 4
    changed = false
    round += 1
    caller_insts = ll_count_func_insts(fn_ir)
    # All nested calls and split continuations are visited in the
    # same round. At the size limit only mandatory calls are eligible,
    # and the only deferred wrapper rewrite runs after round one.
    break if round > 1 && caller_insts >= 500 && !(round == 2 && deferred)
    suffixes = nil

    bi = 0
    while bi < fn_ir.blocks.size()
      blk = fn_ir.blocks[bi]
      # Read the original instructions in place. Only nested single-block
      # expansions need a pending stack. Materialize the output prefix
      # on the first replacement so unchanged blocks allocate no copies.
      src_insts = blk.insts
      n_src = src_insts.size()
      # Only direct calls can change. Leave other blocks alone, including
      # cloned blocks revisited on the next inlining round.
      start = suffixes == nil ? nil : suffixes[bi]
      start = 0 if start == nil
      first = start
      while first < n_src
        ins = src_insts[first]
        break if ins.op == :call && ins.k0 == LLOP_SYM
        first += 1
      if first == n_src
        blk.insts = src_insts.copy(start, n_src - start) if start > 0
        bi += 1
        next
      latch = round == 1 && bi < orig_n && box != nil && n_src > 1
      latch = src_insts[n_src - 1].op == :br && src_insts[n_src - 1].v0 <= bi if latch
      wrapper = nil
      done = nil
      pend = nil
      cursor = first
      split_blk = false
      while cursor < n_src || (pend != nil && pend.size() > 0)
        if pend != nil && pend.size() > 0
          ins = pend.pop()
        else
          ins = src_insts[cursor]
          cursor += 1
        if ins.op == :call && ins.k0 == LLOP_SYM
          if ins.pred == :loop_word
            done.push(ins) if done != nil
            next
          if latch && ins.v0 == box && ins.dst >= 0 && (cursor < n_src || (pend != nil && pend.size() > 0))
            user = pend != nil && pend.size() > 0 ? pend[pend.size() - 1] : src_insts[cursor]
            if ll_box_wrapper?(inl_ctx, user, ins.dst, thresh)
              wrapper = user
              deferred = true
              changed = true
              latch = false
              done.push(ins) if done != nil
              next
          if ins.v0 == codes && ll_ascii_distance_call?(ins)
            ins.v0 = inl_ctx.ascii_distance
          res_sid = inl_ctx.resolve_sym_id(ins.v0)
          cret = use_sccp ? inl_ctx.const_ret_map[res_sid] : nil
          if cret != nil && ll_types_inline_compat?(ins.ty, cret[0])
            done = src_insts.copy(start, cursor - start - 1) if done == nil
            if ins.dst >= 0
              done.push(ll_make_copy_inst(ins.dst, ins.ty, LLOP_IMM, cret[1]))
            else
              done.push(LLInst.new(:copy, -1, LLTY_VOID))
            changed = true
            next
          full = caller_insts >= 500 && !(wrapper != nil && ins == wrapper)
          callee = inl_ctx.get_resolved_callee(res_sid, only_always || full)
          if callee != nil && ll_callee_can_inline?(fn_ir, bi, ins, callee)
            do_inl = false
            if callee.inline_hint == :always && allow_always
              do_inl = true
            elsif wrapper != nil && ins == wrapper
              do_inl = true
            elsif allow_heur && caller_insts < 500 && !ll_is_cold_callee_name?(callee.name)
              # Do not duplicate multi-block bodies into thin exported forwarding wrappers (A64 emits 1-inst tail jump `b`!)
              ccnt = inl_ctx.call_counts[res_sid]
              ccnt = 2 if ccnt == nil
              is_thin_export = !fn_ir.is_internal && caller_insts <= 10 && callee.blocks.size() > 1 && ccnt > 1
              if !is_thin_export
                est = ll_estimate_inline_cost(callee, ins)
                eff_t = thresh
                eff_t = 35 if caller_insts > 220 && eff_t > 35
                eff_t = 40 if ccnt > 8 && eff_t > 40
                if callee.is_internal && ccnt == 1 && caller_insts <= 100 && callee.blocks.size() <= 6
                  eff_t = (eff_t * 5) / 2
                cargs = ins.extra
                if cargs != nil && cargs.size() > 0 && callee.blocks.size() <= 4
                  all_c = true
                  ci = 0
                  while ci < cargs.size()
                    all_c = false if cargs[ci][1] != LLOP_IMM
                    ci += 1
                  eff_t = (eff_t * 3) / 2 if all_c
                if opt_cfg.opt_level >= 3
                  if fn_ir.inline_hint == :cold || callee.inline_hint == :cold
                    eff_t = 6 if eff_t > 6
                  elsif callee.inline_hint == :hot && caller_insts <= 100
                    eff_t = (eff_t * 3) / 2
                  if est > eff_t && est <= eff_t * 2 && callee.is_internal && cargs != nil && !cargs.empty?() && callee.blocks.size() >= 3 && eff_t > 6
                    est = ll_specialized_inline_cost(callee, cargs, est)
                do_inl = (est <= eff_t)

            if do_inl
              done = src_insts.copy(start, cursor - start - 1) if done == nil
              cargs = ins.extra
              param_ops = []
              pi = 0
              while pi < callee.n_params
                param_ops.push([cargs[pi][1], cargs[pi][2]])
                pi += 1
              val_remap = fn_ir.reserve_inline_values(callee)

              alloca_base = 0
              if callee.alloca_bytes > 0
                alloca_base = ((fn_ir.alloca_bytes + 15) / 16) * 16
                fn_ir.alloca_bytes = alloca_base + callee.alloca_bytes
              if callee.uses_ic && !fn_ir.uses_ic
                fn_ir.uses_ic = true
                fn_ir.ic_sym_id = callee.ic_sym_id
              fn_ir.has_returns_twice = true if callee.has_returns_twice

              # Fast path: single-block callee with no PHIs ending in `:ret` / `:ret_void`!
              cb0 = callee.blocks[0]
              cterm = cb0.insts.size() > 0 ? cb0.insts[cb0.insts.size() - 1] : nil
              if callee.blocks.size() == 1 && cb0.phis.size() == 0 && cterm != nil && (cterm.op == :ret || cterm.op == :ret_void)
                direct_dst = false
                if ins.dst >= 0 && cterm.op == :ret && cterm.k0 == LLOP_VAL && cterm.v0 >= callee.n_params
                  val_remap[cterm.v0] = ins.dst
                  direct_dst = true
                # A wrapper stays in order for the raw-operand rewrite.
                # Other expansions go directly onto the LIFO worklist,
                # avoiding a temporary body and a second copy per call.
                maps = ins.at == nil ? [param_ops, val_remap, nil] : [param_ops, val_remap, nil, ins.at]
                cb0_insts = cb0.insts
                n_body = cb0_insts.size() - 1
                copy_ret = nil
                if ins.dst >= 0 && !direct_dst && cterm.op == :ret
                  rop = ll_remap_inline_op(cterm.k0, cterm.v0, param_ops, val_remap)
                  copy_ret = ll_make_copy_inst(ins.dst, ins.ty, rop[0], rop[1])
                if wrapper != nil && ins == wrapper
                  ci = 0
                  while ci < n_body
                    done.push(cb0_insts[ci].clone().remap_for_inline(maps, alloca_base))
                    ci += 1
                  done.push(copy_ret) if copy_ret != nil
                else
                  pend = [] if pend == nil
                  pend.push(copy_ret) if copy_ret != nil
                  ci = n_body - 1
                  while ci >= 0
                    pend.push(cb0_insts[ci].clone().remap_for_inline(maps, alloca_base))
                    ci -= 1
                caller_insts += cb0.insts.size()
                changed = true
                next
              else
                # General multi-block CFG splice: `blk -> cloned_blocks -> cont_blk`
                blk_remap = Array.new(callee.blocks.size(), -1)
                cbi = 0
                while cbi < callee.blocks.size()
                  blk_remap[cbi] = fn_ir.alloc_anon_block()
                  cbi += 1
                cont_bid = fn_ir.alloc_anon_block()
                cont_blk = fn_ir.blocks[cont_bid]

                # A split inside an expansion must drain the rest of that
                # expansion before resuming the original caller's suffix.
                if pend == nil || pend.size() == 0
                  # Repeated splits of a long block otherwise copy the
                  # entire remaining tail once per inline site. This
                  # round visits every appended continuation. Until
                  # then only its terminator is needed for PHI repair.
                  if n_src - cursor > 32
                    suffixes = {} if suffixes == nil
                    suffixes[cont_bid] = cursor
                    cont_blk.insts = src_insts
                  else
                    cont_blk.insts = src_insts.copy(cursor, n_src - cursor)
                else
                  while pend.size() > 0
                    cont_blk.insts.push(pend.pop())
                  while cursor < n_src
                    cont_blk.insts.push(src_insts[cursor])
                    cursor += 1
                ll_repair_split_succ_phis(fn_ir, cont_blk, bi, cont_bid)

                br_in = LLInst.new(:br, -1, LLTY_VOID)
                br_in.v0 = blk_remap[0]
                done.push(br_in)
                blk.insts = done
                split_blk = true

                ret_incoming = []
                maps = ins.at == nil ? [param_ops, val_remap, blk_remap] : [param_ops, val_remap, blk_remap, ins.at]
                cbi = 0
                while cbi < callee.blocks.size()
                  src_b = callee.blocks[cbi]
                  dst_bid = blk_remap[cbi]
                  dst_b = fn_ir.blocks[dst_bid]
                  src_phis = src_b.phis
                  if src_phis.size() > 0
                    dst_phis = dst_b.phis
                    phi_i = 0
                    while phi_i < src_phis.size()
                      dst_phis.push(src_phis[phi_i].clone().remap_for_inline(maps, alloca_base))
                      phi_i += 1
                  src_insts = src_b.insts
                  dst_insts = dst_b.insts
                  n_src_b = src_insts.size()
                  cii = 0
                  while cii < n_src_b
                    sins = src_insts[cii]
                    s_op = sins.op
                    if s_op == :ret || s_op == :ret_void
                      if ins.dst >= 0 && s_op == :ret
                        rop = ll_remap_inline_op(sins.k0, sins.v0, param_ops, val_remap)
                        ret_incoming.push([dst_bid, rop[0], rop[1]])
                      br_out = LLInst.new(:br, -1, LLTY_VOID)
                      br_out.v0 = cont_bid
                      dst_insts.push(br_out)
                    else
                      dst_insts.push(sins.clone().remap_for_inline(maps, alloca_base))
                    cii += 1
                  cbi += 1

                if ins.dst >= 0
                  if ret_incoming.size() == 1
                    rb_id = ret_incoming[0][0]
                    rb = fn_ir.blocks[rb_id]
                    rb_term = rb.insts.pop()
                    rb.insts.push(ll_make_copy_inst(ins.dst, ins.ty, ret_incoming[0][1], ret_incoming[0][2]))
                    rb.insts.push(rb_term)
                  elsif ret_incoming.size() > 1
                    rphi = LLInst.new(:phi, ins.dst, ins.ty)
                    rphi.extra = ret_incoming
                    new_phis = [rphi]
                    pi2 = 0
                    while pi2 < cont_blk.phis.size()
                      new_phis.push(cont_blk.phis[pi2])
                      pi2 += 1
                    cont_blk.phis = new_phis

                # Cached callees are immutable after simplification.
                callee.inline_inst_count = ll_count_func_insts(callee) if callee.inline_inst_count == nil
                caller_insts += callee.inline_inst_count
                changed = true
                break
        done.push(ins) if done != nil
      if !split_blk
        if done != nil
          blk.insts = done
        elsif start > 0
          blk.insts = src_insts.copy(start, n_src - start)
      bi += 1
    ll_rewrite_raw_box_lhs(fn_ir, inl_ctx.mod_info) if deferred && round == 1
  nil

# Return a membership bitmap and the number of live blocks. An outgoing
# edge can point to an earlier block after inlining.
-> ll_reachable_blocks(blocks, edges = nil)
  reach = Array.new(blocks.size(), false)
  reach[0] = true
  wl = [0]
  wi = 0
  while wi < wl.size()
    b = blocks[wl[wi]]
    wi += 1
    if b.insts.size() > 0
      t = b.insts[b.insts.size() - 1]
      if t.op == :br
        if !reach[t.v0]
          reach[t.v0] = true; wl.push(t.v0)
      elsif t.op == :cond_br
        if edges != nil && edges[b.id] != nil
          to = edges[b.id]
          if !reach[to]
            reach[to] = true
            wl.push(to)
          next
        if !reach[t.v1]
          reach[t.v1] = true; wl.push(t.v1)
        if !reach[t.v2]
          reach[t.v2] = true; wl.push(t.v2)
      elsif t.op == :switch
        if !reach[t.v1]
          reach[t.v1] = true; wl.push(t.v1)
        ci = 0
        while ci < t.extra.size()
          sb = t.extra[ci][1]
          if !reach[sb]
            reach[sb] = true; wl.push(sb)
          ci += 1
  [reach, wl.size()]

# A nil reachability mask means every block is live.
# Scan sources in block order. A repeated switch edge can only repeat
# the last predecessor, so deduplication takes constant time per edge.
# LICM also records every edge to a block with the same or a lower
# number, as a candidate for a loop. Dominance is checked after this scan.
-> ll_live_predecessors(blocks, reach, back_edges = nil)
  nb = blocks.size()
  preds = []
  bi = 0
  while bi < nb
    preds.push([])
    bi += 1
  bi = 0
  while bi < nb
    insts = blocks[bi].insts
    if (reach == nil || reach[bi]) && insts.size() > 0
      t = insts[insts.size() - 1]
      if t.op == :br
        preds[t.v0].push(bi)
        if back_edges != nil && t.v0 <= bi
          back_edges[t.v0] = [] if back_edges[t.v0] == nil
          back_edges[t.v0].push(bi)
      elsif t.op == :cond_br
        preds[t.v1].push(bi)
        preds[t.v2].push(bi) if t.v1 != t.v2
        if back_edges != nil
          if t.v1 <= bi
            back_edges[t.v1] = [] if back_edges[t.v1] == nil
            back_edges[t.v1].push(bi)
          if t.v2 <= bi && t.v2 != t.v1
            back_edges[t.v2] = [] if back_edges[t.v2] == nil
            back_edges[t.v2].push(bi)
      elsif t.op == :switch
        preds[t.v1].push(bi)
        ci = 0
        while ci < t.extra.size()
          ps = preds[t.extra[ci][1]]
          ps.push(bi) if ps.size() == 0 || ps[ps.size() - 1] != bi
          ci += 1
    bi += 1
  preds

# ---- Pass 2: Scalar `alloca` Store->Load Forwarding & Dead `alloca` SROA ----

# A slot can need a PHI only on the iterated dominance frontier
# of its stores. Share the frontiers across slots. Bound construction
# on highly connected graphs and use ordinary predecessor walks there.
-> ll_sroa_frontiers(fn_ir, preds)
  n = preds.size()
  idom = ll_immediate_dominators(fn_ir, preds)[0]
  frontier = Array.new(n, nil)
  budget = n * 8
  b = 1
  while b < n
    ps = preds[b]
    if ps.size() > 1 && idom[b] >= 0
      i = 0
      while i < ps.size()
        runner = ps[i]
        while runner != idom[b]
          edges = frontier[runner]
          if edges == nil
            edges = []
            frontier[runner] = edges
          # A prior path through this node has already visited
          # the rest of the same dominator chain.
          break if edges.size() > 0 && edges[edges.size() - 1] == b
          edges.push(b)
          budget -= 1
          return nil if budget == 0
          runner = idom[runner]
        i += 1
    b += 1
  [idom, frontier]

# Mark potential merge points for one allocation. Use its SSA id as
# a generation number so a fresh set is unnecessary for each slot.
-> ll_sroa_mark_joins(frontier, stores, joins, slot)
  return nil if stores == nil
  work = []
  i = 0
  while i < stores.size()
    b = stores[i]
    work.push(b) if frontier[b] != nil
    i += 2
  while work.size() > 0
    edges = frontier[work.pop()]
    j = 0
    while j < edges.size()
      join = edges[j]
      if joins[join] != slot
        joins[join] = slot
        work.push(join) if frontier[join] != nil
      j += 1
  nil

# Resolve only live reads. Outside the frontier the value entering
# a block is exactly the one leaving its immediate dominator.
-> ll_sroa_resolve_entry(fn_ir, aty, preds, last_store, entry_memo, touched, created_phis, start_b, tree, joins, slot)
  return entry_memo[start_b] if entry_memo[start_b] != nil
  first = touched.size()
  cur = start_b
  res = nil
  while res == nil
    if entry_memo[cur] != nil
      res = entry_memo[cur]
    elsif cur == 0 || preds[cur].size() == 0
      touched.push(cur)
      res = [LLOP_IMM, 0]
    elsif tree != nil ? joins[cur] != slot : preds[cur].size() == 1
      p0 = tree != nil ? tree[0][cur] : preds[cur][0]
      touched.push(cur)
      if last_store[p0] != nil
        res = last_store[p0]
      else
        cur = p0
    else
      ph = LLInst.new(:phi, fn_ir.alloc_anon_val(aty), aty)
      ph.extra = []
      fn_ir.blocks[cur].phis.push(ph)
      res = [LLOP_VAL, ph.dst]
      touched.push(cur)
      created_phis.push([cur, ph])
  while first < touched.size()
    entry_memo[touched[first]] = res
    first += 1
  res

# Iterative Braun et al. trivial-PHI removal: collapses any `phi [v, b1], [v, b2], ...` (ignoring self-refs) to `v`!
#
# SROA and jump threading already have replacements. Resolve through
# them while inspecting PHIs, then rewrite the surviving uses once.
# A later removal can make an earlier PHI trivial, so revisit PHI
# blocks until there are no more replacements.
-> ll_remove_trivial_phis(fn_ir, subst = nil)
  return nil if fn_ir == nil
  subst = {} if subst == nil
  # Blocks only lose PHIs here, so the rounds visit just the blocks that start with some.
  phi_blks = []
  bi = 0
  while bi < fn_ir.blocks.size()
    phi_blks.push(bi) if fn_ir.blocks[bi].phis.size() > 0
    bi += 1
  changed = phi_blks.size() > 0
  rounds = 0
  while changed && rounds < 256
    changed = false
    rounds += 1
    pbi = 0
    while pbi < phi_blks.size()
      blk = fn_ir.blocks[phi_blks[pbi]]
      phs = blk.phis
      if phs.size() > 0
        kept_p = nil
        pi = 0
        while pi < phs.size()
          ph = phs[pi]
          prs = ph.extra
          uk = -1; uv = 0; trivial = true
          j = 0
          while j < prs.size()
            pk = prs[j][1]; pv = prs[j][2]
            if pk == LLOP_VAL && subst[pv] != nil
              rv = ll_resolve_val_subst(subst, pk, pv)
              pk = rv[0]; pv = rv[1]
            if !(pk == LLOP_VAL && pv == ph.dst)
              if uk == -1
                uk = pk; uv = pv
              elsif uk != pk || uv != pv
                trivial = false
                break
            j += 1
          if trivial && uk != -1
            subst[ph.dst] = [uk, uv]
            changed = true
            kept_p = phs.copy(0, pi) if kept_p == nil
          elsif kept_p != nil
            kept_p.push(ph)
          pi += 1
        blk.phis = kept_p if kept_p != nil
      pbi += 1
  ll_apply_subst_to_func(fn_ir, subst)
  nil

# Static allocas occupy successive ranges in the local area. Inlining
# can interleave their definitions, so walk them by original offset.
# Remove only whole 16-byte gaps to preserve every surviving alignment.
-> ll_compact_allocas(fn_ir, allocas, promotable, loads)
  by_offset = {}
  allocas.each ->(ins)
    by_offset[ins.v0] = ins
  return nil if by_offset.size() != allocas.size()
  offsets = by_offset.keys.sort()
  end_off = fn_ir.alloca_bytes
  hole = 0
  removed = 0
  i = 0
  while i < offsets.size()
    off = offsets[i]
    ins = by_offset[off]
    if promotable[ins.dst] && (fn_ir.blocks.size() > 1 || loads[ins.dst] == nil)
      stop = i + 1 < offsets.size() ? offsets[i + 1] : end_off
      hole += stop - off
    else
      removed += hole & -16
      hole = 0
      ins.v0 = off - removed
    i += 1
  fn_ir.alloca_bytes = end_off - removed - hole
  nil

-> ll_pass_sroa(fn_ir)
  return nil if fn_ir == nil || fn_ir.alloca_bytes == 0
  # Identify non-escaping scalar `alloca` SSA values (used ONLY as pointer in `:load` / `:store` of one scalar type!)
  # SSA IDs already form a dense index. Keep only the allocas for
  # iteration and use tables for the per-operand membership checks.
  nv = fn_ir.n_vals
  aks = []
  alloca_ty = Array.new(nv, nil)
  # A use can precede the block that defines its alloca in file order.
  # Count escapes independently of discovery, and remember the access
  # type even when the definition hasn't been visited yet.
  escaped = Array.new(nv, 0)
  bi = 0
  while bi < fn_ir.blocks.size()
    blk = fn_ir.blocks[bi]
    pi = 0
    while pi < blk.phis.size()
      blk.phis[pi].add_phi_uses(escaped)
      pi += 1
    ii = 0
    while ii < blk.insts.size()
      ins = blk.insts[ii]
      op = ins.op
      if op == :alloca && ins.dst >= 0
        aks.push(ins)
        alloca_ty[ins.dst] = 0 if alloca_ty[ins.dst] == nil
      elsif op == :load || op == :store
        if op == :store
          escaped[ins.v0] = 1 if ins.k0 == LLOP_VAL
          ptr = ins.k1 == LLOP_VAL ? ins.v1 : -1
        else
          ptr = ins.k0 == LLOP_VAL ? ins.v0 : -1
        if ptr >= 0
          prev = alloca_ty[ptr]
          if ins.guarded_access?() || (prev != nil && prev != 0 && prev != ins.ty)
            escaped[ptr] = 1
          else
            alloca_ty[ptr] = ins.ty
      else
        ins.add_uses(escaped)
      ii += 1
    bi += 1

  return nil if aks.size() == 0
  promotable = Array.new(nv, false)
  pks = []
  ki = 0
  while ki < aks.size()
    aid = aks[ki].dst
    ty = alloca_ty[aid]
    if escaped[aid] == 0 && (ty == 0 || ty == LLTY_I64 || ty == LLTY_PTR || ty == LLTY_I32 || ty == LLTY_I16 || ty == LLTY_I8 || ty == LLTY_I1 || ty == LLTY_F64 || ty == LLTY_F32 || ty == LLTY_F16)
      promotable[aid] = true
      pks.push(aid)
    ki += 1
  return nil if pks.size() == 0

  # Collect block inputs and outputs while forwarding local values.
  # A slot needs at most one incoming load and its last outgoing store
  # per block. Both lists are flat pairs [block, value, ...]. Defer
  # rewriting operands until all the cross-block values are known.
  nb = fn_ir.blocks.size()
  ld_lists = Array.new(nv, nil)
  st_lists = Array.new(nv, nil)
  subst = {}
  bi = 0
  while bi < nb
    blk = fn_ir.blocks[bi]
    kept = nil
    ii = 0
    while ii < blk.insts.size()
      ins = blk.insts[ii]
      drop = false
      if ins.op == :store && ins.k1 == LLOP_VAL && promotable[ins.v1]
        aid = ins.v1
        last = st_lists[aid]
        value = [ins.k0, ins.v0]
        if last == nil
          st_lists[aid] = [bi, value]
        elsif last[last.size() - 2] == bi
          last[last.size() - 1] = value
        else
          last.push(bi)
          last.push(value)
        drop = nb > 1
      elsif ins.op == :load && ins.k0 == LLOP_VAL && promotable[ins.v0]
        aid = ins.v0
        st = st_lists[aid]
        ld = ld_lists[aid]
        drop = true
        if st != nil && st[st.size() - 2] == bi
          subst[ins.dst] = st[st.size() - 1]
        elsif ld != nil && ld[ld.size() - 2] == bi
          subst[ins.dst] = [LLOP_VAL, ld[ld.size() - 1]]
        else
          if ld == nil
            ld_lists[aid] = [bi, ins.dst]
          else
            ld.push(bi)
            ld.push(ins.dst)
          drop = nb > 1
      elsif ins.op == :alloca && promotable[ins.dst]
        drop = nb > 1
      if drop
        kept = blk.insts.copy(0, ii) if kept == nil
      elsif kept != nil
        kept.push(ins)
      ii += 1
    blk.insts = kept if kept != nil
    bi += 1

  # A single block has no predecessors. As before, keep any slot
  # loaded before its first store, along with that load and its stores.
  if nb == 1
    kept = []
    fn_ir.blocks[0].insts.each ->(ins)
      if ins.op == :alloca && promotable[ins.dst] && ld_lists[ins.dst] == nil
        next
      if ins.op == :store && ins.k1 == LLOP_VAL && promotable[ins.v1] && ld_lists[ins.v1] == nil
        next
      kept.push(ins)
    fn_ir.blocks[0].insts = kept

  rem_allocas = []
  ki = 0
  while ki < pks.size()
    aid = pks[ki]
    rem_allocas.push(aid) if ld_lists[aid] != nil
    ki += 1
  if pks.size() == aks.size() && (nb > 1 || rem_allocas.size() == 0)
    fn_ir.alloca_bytes = 0
  elsif fn_ir.alloca_bytes >= 16 && aks.size() > 1
    ll_compact_allocas(fn_ir, aks, promotable, ld_lists)

  # Promote remaining scalar slots to SSA across blocks (Braun et al., CC 2013).
  if rem_allocas.size() > 0 && nb > 1
    reach = ll_reachable_blocks(fn_ir.blocks)[0]
    preds = ll_live_predecessors(fn_ir.blocks, reach)

    n_rem = rem_allocas.size()
    # Amortize the dominator walk across several promoted slots.
    tree = n_rem >= 4 && nb >= 8 ? ll_sroa_frontiers(fn_ir, preds) : nil
    joins = tree != nil ? Array.new(nb, -1) : nil
    last_store = Array.new(nb, nil)
    entry_memo = Array.new(nb, nil)
    touched = []
    ri = 0
    while ri < n_rem
      aid = rem_allocas[ri]
      aty = alloca_ty[aid]
      lst = st_lists[aid]
      # A single entry store reaches all later blocks. An earlier
      # load in the entry itself still needs the normal resolver.
      if lst != nil && lst.size() == 2 && lst[0] == 0 && ld_lists[aid][0] != 0
        loads = ld_lists[aid]
        li = 0
        while li < loads.size()
          subst[loads[li + 1]] = lst[1] if reach[loads[li]]
          li += 2
        ri += 1
        next
      ll_sroa_mark_joins(tree[1], lst, joins, aid) if tree != nil
      if lst != nil
        li = 0
        while li < lst.size()
          last_store[lst[li]] = lst[li + 1]
          li += 2

      created_phis = []

      lst = ld_lists[aid]
      if lst != nil
        li = 0
        while li < lst.size()
          ld_dst = lst[li + 1]
          if ld_dst >= 0 && reach[lst[li]]
            subst[ld_dst] = ll_sroa_resolve_entry(fn_ir, aty, preds, last_store, entry_memo, touched, created_phis, lst[li], tree, joins, aid)
          li += 2

      qi = 0
      while qi < created_phis.size()
        item = created_phis[qi]
        qi += 1
        pb = item[0]
        ph = item[1]
        ps = preds[pb]
        pi2 = 0
        while pi2 < ps.size()
          pr_b = ps[pi2]
          pv = last_store[pr_b] != nil ? last_store[pr_b] : ll_sroa_resolve_entry(fn_ir, aty, preds, last_store, entry_memo, touched, created_phis, pr_b, tree, joins, aid)
          ph.extra.push([pr_b, pv[0], pv[1]])
          pi2 += 1

      while touched.size() > 0
        entry_memo[touched.pop()] = nil
      lst = st_lists[aid]
      if lst != nil
        li = 0
        while li < lst.size()
          last_store[lst[li]] = nil
          li += 2
      ri += 1

  if rem_allocas.size() > 0 && nb > 1
    ll_remove_trivial_phis(fn_ir, subst)
  else
    ll_apply_subst_to_func(fn_ir, subst)
  nil

# ---- Pass 3: Constant Folding, Copy Propagation, `i128` Pack/Unpack & `--fast` FP ----

-> ll_wrap_i64(x)
  # Nearly every value is a small integer, for which the comparison stays inline; the bounds of the 64-bit
  # range below are big integers, and comparing with them is a call.
  return x if x >= -140737488355328 && x <= 140737488355327
  return x if x >= -9223372036854775808 && x <= 9223372036854775807
  m = x & 0xFFFFFFFFFFFFFFFF
  m >= 0x8000000000000000 ? (m - 0x10000000000000000) : m

-> ll_sext_ty(x, ty)
  return ((x & 1) != 0 ? -1 : 0) if ty == LLTY_I1
  if ty == LLTY_I8
    u = x & 0xFF
    return u >= 0x80 ? (u - 0x100) : u
  if ty == LLTY_I16
    u = x & 0xFFFF
    return u >= 0x8000 ? (u - 0x10000) : u
  if ty == LLTY_I32
    u = x & 0xFFFFFFFF
    return u >= 0x80000000 ? (u - 0x100000000) : u
  ll_wrap_i64(x)

-> ll_zext_ty(x, ty)
  return x & 1 if ty == LLTY_I1
  return x & 0xFF if ty == LLTY_I8
  return x & 0xFFFF if ty == LLTY_I16
  return x & 0xFFFFFFFF if ty == LLTY_I32
  x & 0xFFFFFFFFFFFFFFFF

# Both backends hold an i1 as 0 or 1. Signed i1 instead orders true (-1)
# before false (0), so reverse the relational comparisons on those bits.
-> ll_i1_icmp_pred(pred)
  return :ugt if pred == :slt
  return :uge if pred == :sle
  return :ult if pred == :sgt
  return :ule if pred == :sge
  pred

-> ll_eval_icmp_imm(pred, a, b, ty)
  ua = ll_zext_ty(a, ty)
  ub = ll_zext_ty(b, ty)
  return (ua == ub ? 1 : 0) if pred == :eq
  return (ua != ub ? 1 : 0) if pred == :ne
  return (ua <  ub ? 1 : 0) if pred == :ult
  return (ua <= ub ? 1 : 0) if pred == :ule
  return (ua >  ub ? 1 : 0) if pred == :ugt
  return (ua >= ub ? 1 : 0) if pred == :uge
  va = ll_sext_ty(a, ty)
  vb = ll_sext_ty(b, ty)
  return (va <  vb ? 1 : 0) if pred == :slt
  return (va <= vb ? 1 : 0) if pred == :sle
  return (va >  vb ? 1 : 0) if pred == :sgt
  return (va >= vb ? 1 : 0) if pred == :sge
  0

-> ll_bits_to_f64(bits)
  wvalue_from_bits((bits + 281474976710656) ## i64)

-> ll_f64_to_bits(fv)
  (wvalue_bits(fv) ## i64) - 281474976710656

# LLVM signed division truncates toward zero and the remainder follows
# the dividend. Work on positive magnitudes even for the signed minimum.
-> ll_fold_divrem(op, ty, lhs, rhs)
  signed = op == :sdiv || op == :srem
  a = signed ? ll_sext_ty(lhs, ty) : ll_zext_ty(lhs, ty)
  b = signed ? ll_sext_ty(rhs, ty) : ll_zext_ty(rhs, ty)
  return nil if b == 0 || (signed && b == -1 && a == -(1 << (ty - 1)))
  rem = op == :srem || op == :urem
  x = a < 0 ? 0 - a : a
  y = b < 0 ? 0 - b : b
  magnitude = rem ? x % y : x / y
  negate = rem ? a < 0 : (a < 0) != (b < 0)
  value = negate ? 0 - magnitude : magnitude
  ty == LLTY_I64 ? ll_wrap_i64(value) : ll_zext_ty(value, ty)

# LLVM integer literals may be signed or wider than a boxed fixnum.
# Interpret the low bits at the declared width before folding.
-> ll_fold_integer_intrinsic(ins)
  args = ins.extra
  return nil if args == nil || args.size() == 0 || args[0][1] != LLOP_IMM
  name = ins.pred
  v = args[0][2]
  return BitOps.count_ones_u64(v ## u64) if name == "ctpop.i64"
  return BitOps.count_ones_u32(v ## u32) if name == "ctpop.i32"
  return nil if args.size() != 2 || args[1][1] != LLOP_IMM
  if ll_integer_abs?(name)
    signed = ll_sext_ty(v, ins.ty)
    # INT_MIN is its own magnitude modulo 2^width. Preserve the
    # intrinsic if the caller requested poison on that input.
    if signed == -(1 << (ins.ty - 1))
      return nil if args[1][2] != 0
      return v
    return signed < 0 ? (0 - signed) : signed
  # Do not replace a poison zero input with a defined constant.
  if args[1][2] != 0
    return nil if (ins.ty == LLTY_I64 && v == 0) || (ins.ty == LLTY_I32 && (v & 0xFFFFFFFF) == 0) || (ins.ty == LLTY_I8 && (v & 255) == 0)
  return BitOps.trailing_zeros_u64(v ## u64) if name == "cttz.i64"
  return BitOps.leading_zeros_u64(v ## u64) if name == "ctlz.i64"
  return BitOps.trailing_zeros_u32(v ## u32) if name == "cttz.i32"
  return BitOps.leading_zeros_u32(v ## u32) if name == "ctlz.i32"
  return BitOps.trailing_zeros_u32((v | 256) ## u32) if name == "cttz.i8"
  nil

# A single product adds the unsigned widths of its operands. Bound
# queries stop after one multiply, even for long SSA chains.
-> ll_operand_width(defs, kind, val)
  return 64 - BitOps.leading_zeros_u64(val ## u64) if kind == LLOP_IMM
  return ll_unsigned_width(defs, val, false) if kind == LLOP_VAL
  64

# The magnitude of a sign-extended m-bit integer is at most 2^(m-1).
# Multiplying it by any signed n-bit integer fits in m+n signed bits.
-> ll_signed_operand_width(defs, arg)
  if arg[1] == LLOP_IMM
    v = arg[2]
    return 65 - BitOps.leading_zeros_u64((v < 0 ? -1 - v : v) ## u64)
  return 64 if arg[1] != LLOP_VAL
  d = defs[arg[2]]
  return 64 if d == nil || d.ty != LLTY_I64
  return d.ty2 if d.op == :sext && d.ty2 > 0 && d.ty2 < 64
  if d.op == :ashr && d.k1 == LLOP_IMM && d.v1 > 0 && d.v1 < 64
    return 64 - d.v1
  64

-> ll_unsigned_width(defs, id, product = true)
  d = defs[id]
  return 64 if d == nil
  if product && d.op == :mul && d.ty == LLTY_I64
    width = ll_operand_width(defs, d.k0, d.v0) + ll_operand_width(defs, d.k1, d.v1)
    return width < 64 ? width : 64
  return d.ty2 if d.op == :zext && d.ty2 > 0 && d.ty2 < 64
  if d.op == :and && d.k1 == LLOP_IMM
    return 64 - BitOps.leading_zeros_u64(d.v1 ## u64)
  if d.op == :intrinsic
    name = d.pred
    return 7 if name == "ctpop.i64" || name == "cttz.i64" || name == "ctlz.i64"
    return 6 if name == "ctpop.i32" || name == "cttz.i32" || name == "ctlz.i32"
    return 4 if name == "cttz.i8"
  64

# Plain integer operations wrap at the same width. Only cancel the
# subtrahend of a subtraction, even when the outer add was commuted.
-> ll_cancel_pair(inner, op, kind, value, ty)
  return nil if inner == nil || inner.ty != ty
  if op == :add
    return nil if inner.op != :sub
  elsif op == :sub
    return nil if inner.op != :add
  elsif inner.op != :xor
    return nil
  return [inner.k0, inner.v0] if inner.k1 == kind && inner.v1 == value
  return [inner.k1, inner.v1] if inner.op != :sub && inner.k0 == kind && inner.v0 == value
  nil

# Multiplication can lose high bits. A positive factor d needs at
# most ceil(log2(d)) more bits, including for the most negative input.
-> ll_cancel_product(defs, ins, product)
  return nil if product == nil || product.ty != ins.ty
  d = ins.v1
  return nil if d <= 1 || (ins.ty == LLTY_I32 && d >= 2147483648) || d > 0x7FFF_FFFF_FFFF_FFFF
  extra = 64 - BitOps.leading_zeros_u64((d - 1) ## u64)
  if product.op == :mul && product.k0 == LLOP_IMM && product.v0 == d && product.k1 == LLOP_VAL
    x = product.v1
  elsif product.k0 == LLOP_VAL && product.k1 == LLOP_IMM
    if product.op == :mul
      return nil if product.v1 != d
    elsif product.op != :shl || product.v1 != extra || !ll_is_pow2_pos?(d)
      return nil
    x = product.v0
  else
    return nil
  signed = ins.op == :sdiv
  limit = ins.ty - extra
  if ll_unsigned_width(defs, x) <= limit - (signed ? 1 : 0)
    return [LLOP_VAL, x]
  if signed
    src = defs[x]
    if src != nil && src.ty == ins.ty
      return [LLOP_VAL, x] if src.op == :sext && src.ty2 > 0 && src.ty2 <= limit
      return [LLOP_VAL, x] if src.op == :ashr && src.k1 == LLOP_IMM && src.v1 >= extra && src.v1 < ins.ty
    # A wrapped multiple of 2^k is still exactly divisible by 2^k.
    # Arithmetic shift needs no rounding bias in this case.
    if ll_is_pow2_pos?(d)
      ins.op = :ashr
      ins.v1 = extra
  elsif ll_is_pow2_pos?(d)
    # Unsigned division extracts the low bits of the original value.
    ins.op = :and
    ins.v0 = x
    ins.v1 = (0x7FFF_FFFF_FFFF_FFFF ## i64) >> (63 - limit)
  nil

# Like w_string_count, consume non-overlapping matches from left to
# right, including matches crossing a copy boundary. A byte offset
# modulo the period completely determines the next step. Once an
# offset repeats, skip whole cycles, then finish the partial cycle.
# Both literals are at most 255 bytes. Never expand the repeated text.
-> ll_periodic_count(text, total, needle)
  width = needle.size()
  return 0 if width == 0 || width > total
  period = text.size()
  seen = total > period ? Array.new(period, nil) : nil
  pos = 0
  count = 0
  while pos <= total - width
    slot = pos % period
    if seen != nil
      last = seen[slot]
      if last == nil
        seen[slot] = [pos, count]
      else
        step = pos - last[0]
        cycles = (total - pos) / step
        count += cycles * (count - last[1])
        pos += cycles * step
        seen = nil
        break if pos > total - width
    j = 0
    while j < width && text[(slot + j) % period] == needle[j]
      j += 1
    if j == width
      count += 1
      pos += width
    else
      pos += 1
  count

# Read only immediate string WValues with inline or static storage.
# Symbols, pointers and dynamically interned slots are outside this
# proof. Decode bytes instead of characters, including embedded NULs.
-> ll_literal_bytes(info, arg)
  return nil if arg[0] != LLTY_I64 || arg[1] != LLOP_IMM
  v = arg[2]
  return nil if ((v >> 48) & 65535) != 0xFFF9 || (v & 1) != 0
  mode = (v >> 1) & 7
  bytes = []
  i = 0
  if mode <= 5
    while i < mode
      bytes.push((v >> (4 + 8 * i)) & 255)
      i += 1
  else
    return nil if mode != 6 || info.slab_buf == nil
    offset = ((v >> 4) & 0xFFFFFF) * 32
    return nil if offset == 0 || offset + 32 > info.slab_len
    base = info.slab_ro_off + offset
    n = info.slab_buf.data[base + 1] ## i64
    cached = (v >> 28) & 63
    return nil if (cached != 0 && cached != n) || offset + 2 + n > info.slab_len
    while i < n
      bytes.push(info.slab_buf.data[base + 2 + i] ## i64)
      i += 1
  bytes

# Fold queries on literals and the result of a neighboring repeat.
# Leave the allocation and its observable uses intact. The frontend
# can save the result in a global between producing and consuming it.
-> ll_literal_query(info, ins, insts, end_at, length)
  return nil if ins.ty != LLTY_I64 || ins.dst < 0 || info.sym_kind[ins.v0] != LLSYM_EXT_FN
  args = ins.extra
  return nil if args.size() != (length ? 1 : 2)
  src = args[0]
  return nil if src[0] != LLTY_I64
  copies = 1
  if src[1] == LLOP_VAL
    i = end_at - 1
    if i >= 0 && insts[i].op == :store
      store = insts[i]
      return nil if store.guarded_access?() || store.k0 != LLOP_VAL || store.v0 != src[2] || store.k1 != LLOP_SYM
      i -= 1
    return nil if i < 0
    prod = insts[i]
    return nil if prod.op != :call || prod.k0 != LLOP_SYM || prod.ty != LLTY_I64 || prod.dst != src[2]
    return nil if info.sym_kind[prod.v0] != LLSYM_EXT_FN || info.sym_list[prod.v0] != "w_string_repeat" || prod.extra.size() != 2
    src = prod.extra[0]
    times = prod.extra[1]
    return nil if times[0] != LLTY_I64 || times[1] != LLOP_IMM || ((times[2] >> 48) & 65535) != 0xFFFA
    copies = times[2] & 0xFFFFFFFFFFFF
    return nil if copies > 0x7FFFFFFF
  text = ll_literal_bytes(info, src)
  return nil if text == nil
  total = text.size() * copies
  return nil if total > 0x7FFFFFFF
  return total if length
  needle = ll_literal_bytes(info, args[1])
  return nil if needle == nil
  ll_wrap_i64(0xFFFA000000000000 | ll_periodic_count(text, total, needle))

# w_int_result_seal(r, a, b) cannot mark r shared when both operands
# are integers. Prove that property over the whole SSA recurrence.
# A PHI may visit itself through a backedge, but every entry and every
# update must be integer-producing. Never trust a BigInt tag on its own
# (the runtime checks the pointer payload too).
-> ll_integer_seal_redundant?(ins, defs, info)
  args = ins.extra
  return false if ins.ty != LLTY_VOID || ins.ty2 >= 0 || args == nil || args.size() != 3
  return false if args[0][0] != LLTY_I64 || args[1][0] != LLTY_I64 || args[2][0] != LLTY_I64
  ll_integer_inputs?(args[1], args[2], defs, info)

# Seals need integer operands. To specialize an addition, also require
# that its result flows back through a PHI to at least one input.
-> ll_integer_inputs?(left, right, defs, info, update = -1)
  pending = [left, right]
  recurrent = update < 0
  seen = {}
  # Bound work per call even on large PHI webs.
  limit = 96
  grounded = false
  i = 0
  while i < pending.size()
    # PHI edges and call arguments both carry kind and value at 1 and 2.
    item = pending[i]
    i += 1
    v = item[2]
    if item[1] == LLOP_IMM
      return false if ((v >> 48) & 65535) != 0xFFFA
      grounded = true
      next
    return false if item[1] != LLOP_VAL
    next if seen[v]
    seen[v] = true
    recurrent = true if v == update
    prod = defs[v]
    return false if prod == nil || prod.ty != LLTY_I64
    if prod.op == :or && prod.k0 == LLOP_VAL && prod.k1 == LLOP_IMM && prod.v1 == ll_wrap_i64(0xFFFA000000000000)
      mask = defs[prod.v0]
      return false if mask == nil || mask.op != :and || mask.ty != LLTY_I64 || mask.k1 != LLOP_IMM || mask.v1 != 0xFFFFFFFFFFFF
      grounded = true
    elsif prod.op == :phi
      return false if prod.extra.size() == 0 || pending.size() + prod.extra.size() > limit
      j = 0
      while j < prod.extra.size()
        pending.push(prod.extra[j])
        j += 1
    elsif prod.op == :call && prod.k0 == LLOP_SYM && prod.ty2 < 0 && info.sym_kind[prod.v0] == LLSYM_EXT_FN
      name = info.sym_list[prod.v0]
      inputs = prod.extra
      # w_int always boxes a raw i64 as an integer. Only use these
      # additional facts for ownership, never for add specialization.
      if update < 0 && name == "w_int" && inputs != nil && inputs.size() == 1 && inputs[0][0] == LLTY_I64
        grounded = true
        next
      return false if inputs == nil || inputs.size() != 2 || inputs[0][0] != LLTY_I64 || inputs[1][0] != LLTY_I64 || pending.size() + 2 > limit
      if update < 0 && name == "w_bit_shl"
        # The shift dispatcher is overloaded. Prove the exact inline
        # wide-word branch in w_bit_shl, including its allocation bound.
        return false if inputs[0][1] != LLOP_IMM || inputs[1][1] != LLOP_IMM
        shift = inputs[1][2] & 0xFFFF_FFFF_FFFF
        return false if shift < 64 || (shift >> 6) > 0x7FFF_FFFD
      elsif name != "w_add" && name != "w_sub" && name != "w_mul"
        return false if update >= 0 || name != "w_bigint_add_mut"
      pending.push(inputs[0])
      pending.push(inputs[1])
    else
      return false
  grounded && recurrent

-> ll_prune_integer_seals(insts, seal_id, defs, info)
  read = 0
  write = 0
  while read < insts.size()
    ins = insts[read]
    if ins.op != :call || ins.k0 != LLOP_SYM || ins.v0 != seal_id || !ll_integer_seal_redundant?(ins, defs, info)
      insts[write] = ins if write != read
      write += 1
    read += 1
  while insts.size() > write
    insts.pop()
  nil

# The object writer reserves this storage for the current module. An
# address strictly inside it cannot be null. Never rely on a symbol name
# or assume a dynamic index is in range (the parser can drop inbounds).
-> ll_compares_local_to_null?(ins, defs, info)
  return false if ins.pred != :ne && ins.pred != :eq
  if ins.k1 == LLOP_IMM && ins.v1 == 0
    kind = ins.k0
    value = ins.v0
  elsif ins.k0 == LLOP_IMM && ins.v0 == 0
    kind = ins.k1
    value = ins.v1
  else
    return false
  if kind == LLOP_SYM
    return info.local_storage_bytes[value] != nil
  return false if kind != LLOP_VAL
  gep = defs[value]
  return false if gep == nil || gep.op != :gep || gep.k0 != LLOP_SYM || gep.extra != nil || gep.v1 < 0
  bytes = info.local_storage_bytes[gep.v0]
  bytes != nil && gep.v1 < bytes

# Scalarize either half of a 64 x 64 unsigned product. SSA users can
# request both halves in any order, even when the extensions were
# hoisted. Leave the original i128 intact for any other consumers.
-> ll_product_half(defs, src, dst)
  high = src.op == :lshr && src.k0 == LLOP_VAL && src.k1 == LLOP_IMM && src.v1 == 64
  mul = high ? defs[src.v0] : src
  return nil if mul == nil || mul.op != :mul || mul.ty != LLTY_I128 || mul.k0 != LLOP_VAL || mul.k1 != LLOP_VAL
  left = defs[mul.v0]
  right = defs[mul.v1]
  return nil if left == nil || left.op != :zext || left.ty2 != LLTY_I64
  return nil if right == nil || right.op != :zext || right.ty2 != LLTY_I64
  word = LLInst.new(high ? :umulh : :mul, dst, LLTY_I64)
  word.k0 = left.k0; word.v0 = left.v0
  word.k1 = right.k0; word.v1 = right.v0
  word

-> ll_pass_const_fold(fn_ir, opt_cfg, info = nil)
  return nil if fn_ir == nil
  count_id = nil
  length_id = nil
  seal_id = nil
  seal_blocks = nil
  add_id = nil
  adds = nil
  # Call arguments have their substitutions applied at the end of a
  # folding pass. Inspect them on the second pass in Tungsten modules.
  if info != nil && info.slab_buf != nil
    count_id = info.sym_to_id["w_string_count"]
    length_id = info.sym_to_id["w_string_byte_length"]
    if info.native_calls != nil
      sid = info.sym_to_id["w_add"]
      add_id = sid if sid != nil && info.native_calls[sid] == :integer_add
    seal_id = info.sym_to_id["w_int_result_seal"]
    seal_id = nil if seal_id != nil && info.sym_kind[seal_id] != LLSYM_EXT_FN
  fast_fp = opt_cfg != nil && opt_cfg.fast_math
  uses = fast_fp ? ll_count_uses(fn_ir) : nil
  defs = Array.new(fn_ir.n_vals, nil)
  subst = Array.new(fn_ir.n_vals, nil)
  changed = false

  bi = 0
  while bi < fn_ir.blocks.size()
    blk = fn_ir.blocks[bi]
    pi = 0
    while pi < blk.phis.size()
      ph = blk.phis[pi]
      defs[ph.dst] = ph if ph.dst >= 0
      pi += 1
    # Write replacements back in place. Allocate a shorter list only
    # on the first deletion, copying the already rewritten prefix.
    insts = blk.insts
    kept = nil
    ii = 0
    while ii < insts.size()
      ins = insts[ii]
      ins.resolve_ops(subst) if changed

      op = ins.op
      ty = ins.ty
      folded = false

      # A constant zero GEP is just its base, including when a
      # preceding inlined helper has already computed the address.
      if op == :copy || op == :inttoptr || op == :ptrtoint || (op == :gep && ins.extra == nil && ins.v1 == 0 && ins.k0 == LLOP_VAL)
        # Inlined void calls can leave a copy with no result.
        subst[ins.dst] = [ins.k0, ins.v0] if ins.dst >= 0
        folded = true
      elsif op == :bitcast && ins.dst >= 0 && ins.k0 == LLOP_IMM && ty == LLTY_I64 && ins.ty2 == LLTY_F64
        # Double literals already carry their raw IEEE bits. Forward
        # these unchanged, including negative zero and NaN payloads.
        subst[ins.dst] = [LLOP_IMM, ins.v0]
        folded = true
      elsif op == :call && info != nil && ins.k0 == LLOP_SYM
        if ins.v0 == seal_id
          seal_blocks = [] if seal_blocks == nil
          seal_blocks.push(blk) if seal_blocks.size() == 0 || seal_blocks[seal_blocks.size() - 1] != blk
        elsif ins.v0 == add_id && ins.pred == nil && ins.dst >= 0 && ty == LLTY_I64 && ins.ty2 < 0
          # An immediate operand cannot be a heap BigInt. Keep small
          # counter increments on their ordinary overflow path.
          args = ins.extra
          if args != nil && args.size() == 2 && args[0][0] == LLTY_I64 && args[1][0] == LLTY_I64 && args[0][1] == LLOP_VAL && args[1][1] == LLOP_VAL
            adds = [] if adds == nil
            adds.push(ins)
        elsif ins.v0 == count_id || ins.v0 == length_id
          answer = ll_literal_query(info, ins, kept == nil ? insts : kept, kept == nil ? ii : kept.size(), ins.v0 == length_id)
          if answer != nil
            subst[ins.dst] = [LLOP_IMM, answer]
            folded = true
      elsif (ty == LLTY_I64 || ty == LLTY_PTR || ty == LLTY_I32 || ty == LLTY_I16 || ty == LLTY_I8 || ty == LLTY_I1) && (op == :add || op == :sub || op == :mul || op == :and || op == :or || op == :xor || op == :shl || op == :lshr || op == :ashr)
        both_imm = (ins.k0 == LLOP_IMM && ins.k1 == LLOP_IMM)
        if both_imm
          a = ll_wrap_i64(ins.v0); b = ll_wrap_i64(ins.v1); rv = 0
          if ty == LLTY_I32 || ty == LLTY_I16 || ty == LLTY_I8
            wmask = ty == LLTY_I32 ? 0xFFFFFFFF : (ty == LLTY_I16 ? 0xFFFF : 0xFF)
            smask = ty == LLTY_I32 ? 31 : (ty == LLTY_I16 ? 15 : 7)
            sh = b & smask
            rv = (a + b) & wmask if op == :add
            rv = (a - b) & wmask if op == :sub
            rv = (a * b) & wmask if op == :mul
            rv = (a & b) & wmask if op == :and
            rv = (a | b) & wmask if op == :or
            rv = (a ^ b) & wmask if op == :xor
            rv = ((a & wmask) << sh) & wmask if op == :shl
            rv = ((a & wmask) >> sh) & wmask if op == :lshr
            rv = (ll_sext_ty(a, ty) >> sh) & wmask if op == :ashr
          else
            sh = b & 63
            rv = ll_wrap_i64(a + b) if op == :add
            rv = ll_wrap_i64(a - b) if op == :sub
            rv = ll_wrap_i64(a * b) if op == :mul
            rv = ll_wrap_i64(a & b) if op == :and
            rv = ll_wrap_i64(a | b) if op == :or
            rv = ll_wrap_i64(a ^ b) if op == :xor
            rv = (b >= 64 || b < 0) ? 0 : ll_wrap_i64(a << sh) if op == :shl
            rv = (b >= 64 || b < 0) ? 0 : ll_wrap_i64((a & 0xFFFFFFFFFFFFFFFF) >> sh) if op == :lshr
            rv = ll_wrap_i64(a >> sh) if op == :ashr
            rv = rv & 1 if ty == LLTY_I1
          subst[ins.dst] = [LLOP_IMM, rv]
          folded = true
        elsif ins.k0 == LLOP_VAL && ins.k1 == LLOP_VAL && ins.v0 == ins.v1 && (op == :and || op == :or || op == :xor || op == :sub)
          subst[ins.dst] = (op == :and || op == :or) ? [LLOP_VAL, ins.v0] : [LLOP_IMM, 0]
          folded = true
        elsif op == :add
          if ins.k1 == LLOP_IMM && ins.v1 == 0
            subst[ins.dst] = [ins.k0, ins.v0]; folded = true
          elsif ins.k0 == LLOP_IMM && ins.v0 == 0
            subst[ins.dst] = [ins.k1, ins.v1]; folded = true
        elsif op == :sub && ins.k1 == LLOP_IMM && ins.v1 == 0
          subst[ins.dst] = [ins.k0, ins.v0]; folded = true
        elsif op == :mul
          if ins.k1 == LLOP_IMM && ins.v1 == 1
            subst[ins.dst] = [ins.k0, ins.v0]; folded = true
          elsif ins.k0 == LLOP_IMM && ins.v0 == 1
            subst[ins.dst] = [ins.k1, ins.v1]; folded = true
          elsif (ins.k0 == LLOP_IMM && ins.v0 == 0) || (ins.k1 == LLOP_IMM && ins.v1 == 0)
            subst[ins.dst] = [LLOP_IMM, 0]; folded = true
        elsif op == :or || op == :xor
          if ins.k1 == LLOP_IMM && ins.v1 == 0
            subst[ins.dst] = [ins.k0, ins.v0]; folded = true
          elsif ins.k0 == LLOP_IMM && ins.v0 == 0
            subst[ins.dst] = [ins.k1, ins.v1]; folded = true
          elsif op == :or && ty == LLTY_I1 && ((ins.k0 == LLOP_IMM && (ins.v0 & 1) == 1) || (ins.k1 == LLOP_IMM && (ins.v1 & 1) == 1))
            subst[ins.dst] = [LLOP_IMM, 1]; folded = true
        elsif op == :and
          if (ins.k0 == LLOP_IMM && ins.v0 == 0) || (ins.k1 == LLOP_IMM && ins.v1 == 0)
            subst[ins.dst] = [LLOP_IMM, 0]; folded = true
          elsif ty == LLTY_I64 && ins.k0 == LLOP_VAL && ins.k1 == LLOP_IMM && ins.v1 > 0 && (ins.v1 & (ins.v1 + 1)) == 0 && ll_unsigned_width(defs, ins.v0) <= 64 - BitOps.leading_zeros_u64(ins.v1 ## u64)
            subst[ins.dst] = [LLOP_VAL, ins.v0]; folded = true
          elsif ty == LLTY_I64 && ins.k0 == LLOP_VAL && ins.k1 == LLOP_IMM && ins.v1 != -1 && defs[ins.v0] != nil && defs[ins.v0].k1 == LLOP_IMM
            # A tag test often reads only bits just set by OR or
            # cleared by AND. Fold only when every selected bit is known.
            inner = defs[ins.v0]
            if inner.op == :and && (ins.v1 & inner.v1) == 0
              subst[ins.dst] = [LLOP_IMM, 0]; folded = true
            elsif inner.op == :or && (ins.v1 & inner.v1) == ins.v1
              subst[ins.dst] = [LLOP_IMM, ins.v1]; folded = true
            elsif inner.op == :and && (ins.v1 & inner.v1) == inner.v1
              subst[ins.dst] = [LLOP_VAL, ins.v0]; folded = true
          elsif ins.k1 == LLOP_IMM && (ins.v1 == -1 || (ty == LLTY_I1 && (ins.v1 & 1) == 1))
            subst[ins.dst] = [ins.k0, ins.v0]; folded = true
          elsif ins.k0 == LLOP_IMM && (ins.v0 == -1 || (ty == LLTY_I1 && (ins.v0 & 1) == 1))
            subst[ins.dst] = [ins.k1, ins.v1]; folded = true
        elsif (op == :shl || op == :lshr || op == :ashr) && ins.k1 == LLOP_IMM && ins.v1 == 0
          subst[ins.dst] = [ins.k0, ins.v0]; folded = true
        elsif ty == LLTY_I64 && ins.k0 == LLOP_VAL && ins.k1 == LLOP_IMM && ins.v1 > 0 && ins.v1 < 64
          src = defs[ins.v0]
          if src != nil && src.k0 == LLOP_VAL && src.k1 == LLOP_IMM
            shift = ins.v1
            if (op == :ashr || op == :lshr) && src.op == :shl && src.v1 == shift
              # An arithmetic shift also needs the sign bit to stay clear.
              limit = 64 - shift - (op == :ashr ? 1 : 0)
              if ll_unsigned_width(defs, src.v0) <= limit
                subst[ins.dst] = [LLOP_VAL, src.v0]
                folded = true
              else
                # Strip discarded high mask bits. For ashr, prove the
                # surviving sign bit is zero before zero-extending.
                mask = defs[src.v0]
                if mask != nil && mask.op == :and && mask.k1 == LLOP_IMM && (op == :lshr || (mask.v1 & (1 << (63 - shift))) == 0)
                  ins.op = :and
                  ins.k0 = mask.k0; ins.v0 = mask.v0
                  ins.v1 = mask.v1 & ((1 << (64 - shift)) - 1)
            elsif op == :lshr && src.op == :or
              # (x & M) | K also fixes high bits where M overlaps K.
              mask = defs[src.v0]
              known = ll_unsigned_width(defs, src.v0) <= shift
              if !known && mask != nil && mask.op == :and && mask.k1 == LLOP_IMM
                known = ((mask.v1 & (src.v1 ^ -1)) >> shift) == 0
              if known
                subst[ins.dst] = [LLOP_IMM, ll_zext_ty(src.v1, LLTY_I64) >> shift]
                folded = true
            elsif op == :shl && src.op == :or && ll_wrap_i64(src.v1 << shift) == 0
              ins.v0 = src.v0
        if !folded && (op == :add || op == :sub || op == :xor) && ty != LLTY_PTR
          pair = ins.k0 == LLOP_VAL ? ll_cancel_pair(defs[ins.v0], op, ins.k1, ins.v1, ty) : nil
          if pair == nil && op != :sub && ins.k1 == LLOP_VAL
            pair = ll_cancel_pair(defs[ins.v1], op, ins.k0, ins.v0, ty)
          if pair != nil
            subst[ins.dst] = pair
            folded = true
      elsif (op == :sdiv || op == :udiv) && (ty == LLTY_I64 || ty == LLTY_I32) && ins.k0 == LLOP_VAL && ins.k1 == LLOP_IMM
        pair = ll_cancel_product(defs, ins, defs[ins.v0])
        if pair != nil
          subst[ins.dst] = pair
          folded = true
      elsif (op == :sdiv || op == :udiv || op == :srem || op == :urem) && ins.k0 == LLOP_IMM && ins.k1 == LLOP_IMM && ty <= LLTY_I64
        result = ll_fold_divrem(op, ty, ins.v0, ins.v1)
        if result != nil
          subst[ins.dst] = [LLOP_IMM, result]
          folded = true
      elsif op == :extractvalue && ins.k0 == LLOP_VAL
        pair = defs[ins.v0]
        if pair != nil && pair.op == :intrinsic && pair.pred == "smul.with.overflow.i64" && pair.extra.size() == 2
          x = pair.extra[0]; y = pair.extra[1]
          if ll_operand_width(defs, x[1], x[2]) + ll_operand_width(defs, y[1], y[2]) <= 63 || ll_signed_operand_width(defs, x) + ll_signed_operand_width(defs, y) <= 64
            if ins.v1 == 0 && ty == LLTY_I64
              ins = LLInst.new(:mul, ins.dst, LLTY_I64)
              insts[ii] = ins
              ins.k0 = x[1]; ins.v0 = x[2]; ins.k1 = y[1]; ins.v1 = y[2]
            elsif ins.v1 == 1 && ty == LLTY_I1
              subst[ins.dst] = [LLOP_IMM, 0]; folded = true
      elsif op == :intrinsic && ins.dst >= 0
        result = ll_fold_integer_intrinsic(ins)
        if result != nil
          subst[ins.dst] = [LLOP_IMM, result]
          folded = true
      elsif op == :icmp && ty != LLTY_I128
        if ins.k0 == LLOP_IMM && ins.k1 == LLOP_IMM
          subst[ins.dst] = [LLOP_IMM, ll_eval_icmp_imm(ins.pred, ins.v0, ins.v1, ty)]
          folded = true
        elsif ty == LLTY_PTR && info != nil && ll_compares_local_to_null?(ins, defs, info)
          subst[ins.dst] = [LLOP_IMM, ins.pred == :ne ? 1 : 0]
          folded = true
        elsif ins.k1 == LLOP_IMM && ins.v1 == 0 && (ins.pred == :ult || ins.pred == :uge)
          subst[ins.dst] = [LLOP_IMM, ins.pred == :uge ? 1 : 0]
          folded = true
        elsif ty == LLTY_I64 && ins.k1 == LLOP_IMM && ins.v1 == 0 && (ins.pred == :slt || ins.pred == :sge) && ll_nonnegative_max(defs, ins.k0, ins.v0, 6) != nil
          # Masked indices cannot wrap around from the end of an array.
          # Keep the independent upper-bound check and slow path.
          subst[ins.dst] = [LLOP_IMM, ins.pred == :sge ? 1 : 0]
          folded = true
        elsif ins.k0 == LLOP_IMM && ins.v0 == 0 && (ins.pred == :ugt || ins.pred == :ule)
          subst[ins.dst] = [LLOP_IMM, ins.pred == :ule ? 1 : 0]
          folded = true
        elsif ins.k0 == ins.k1 && ins.v0 == ins.v1
          p = ins.pred
          same_v = (p == :eq || p == :ule || p == :uge || p == :sle || p == :sge) ? 1 : 0
          subst[ins.dst] = [LLOP_IMM, same_v]
          folded = true
        elsif ins.k0 == LLOP_VAL && ins.k1 == LLOP_IMM && defs[ins.v0] != nil
          # Compare the two possible results of a Boolean extension
          # directly, just as for a select of two constants.
          sel = defs[ins.v0]
          ext = (sel.op == :zext || sel.op == :sext) && sel.ty2 == LLTY_I1
          if ext || (sel.op == :select && sel.k1 == LLOP_IMM && sel.k2 == LLOP_IMM)
            one = sel.op == :sext ? -1 : 1
            rt = ll_eval_icmp_imm(ins.pred, ext ? one : sel.v1, ins.v1, ty)
            rf = ll_eval_icmp_imm(ins.pred, ext ? 0 : sel.v2, ins.v1, ty)
            if rt == rf
              subst[ins.dst] = [LLOP_IMM, rt]
              folded = true
            elsif rt == 1 && rf == 0
              subst[ins.dst] = [sel.k0, sel.v0]
              folded = true
            elsif rt == 0 && rf == 1
              nx = LLInst.new(:xor, ins.dst, LLTY_I1)
              nx.k0 = sel.k0; nx.v0 = sel.v0; nx.k1 = LLOP_IMM; nx.v1 = 1
              ins = nx; insts[ii] = ins
      elsif op == :select
        if ins.k0 == LLOP_IMM
          subst[ins.dst] = (ins.v0 & 1) != 0 ? [ins.k1, ins.v1] : [ins.k2, ins.v2]
          folded = true
        elsif ins.k1 == ins.k2 && ins.v1 == ins.v2
          subst[ins.dst] = [ins.k1, ins.v1]
          folded = true
        elsif ty == LLTY_I1 && ins.k1 == LLOP_IMM && ins.k2 == LLOP_IMM && (ins.v1 & 1) == 1 && (ins.v2 & 1) == 0
          subst[ins.dst] = [ins.k0, ins.v0]
          folded = true
      elsif op == :zext && ins.k0 == LLOP_IMM && ins.ty != LLTY_I128
        subst[ins.dst] = [LLOP_IMM, ll_wrap_i64(ll_zext_ty(ins.v0, ins.ty2))]
        folded = true
      elsif op == :sext && ins.k0 == LLOP_IMM && ins.ty != LLTY_I128
        v_s = ll_sext_ty(ins.v0, ins.ty2)
        v_s = v_s & 0xFFFFFFFF if ins.ty == LLTY_I32
        v_s = v_s & 0xFFFF     if ins.ty == LLTY_I16
        v_s = v_s & 0xFF       if ins.ty == LLTY_I8
        subst[ins.dst] = [LLOP_IMM, v_s]
        folded = true
      elsif op == :trunc && ins.k0 == LLOP_IMM && ins.ty2 != LLTY_I128
        subst[ins.dst] = [LLOP_IMM, ll_wrap_i64(ll_zext_ty(ins.v0, ins.ty))]
        folded = true
      elsif op == :trunc && ins.k0 == LLOP_VAL && (ins.ty2 == LLTY_I64 || ins.ty2 == LLTY_I32)
        # Extending a field with paired shifts does not affect the low
        # bits if truncation discards the entire extended portion.
        right = defs[ins.v0]
        if right != nil && (right.op == :ashr || right.op == :lshr) && right.k0 == LLOP_VAL && right.k1 == LLOP_IMM && right.v1 >= 0 && right.v1 <= ins.ty2 - ty
          left = defs[right.v0]
          if left != nil && left.op == :shl && left.k0 == LLOP_VAL && left.k1 == LLOP_IMM && left.v1 == right.v1
            ins.v0 = left.v0
      elsif op == :trunc && ins.ty == LLTY_I64 && ins.ty2 == LLTY_I128 && ins.k0 == LLOP_VAL
        # Scalarize packed `i128` (`or (shl hi128, 64), (zext i64 lo)`) from inlined `alwaysinline` helpers!
        src_d = defs[ins.v0]
        half = src_d != nil && (src_d.op == :mul || src_d.op == :lshr) ? ll_product_half(defs, src_d, ins.dst) : nil
        if half != nil
          ins = half
          insts[ii] = ins
        elsif src_d != nil && src_d.op == :or && src_d.ty == LLTY_I128 && src_d.k0 == LLOP_VAL && src_d.k1 == LLOP_VAL
          d0 = defs[src_d.v0]; d1 = defs[src_d.v1]
          if d0 != nil && d0.op == :shl && d0.k1 == LLOP_IMM && d0.v1 == 64 && d1 != nil && d1.op == :zext && d1.ty2 == LLTY_I64
            subst[ins.dst] = [d1.k0, d1.v0]
            folded = true
          elsif d1 != nil && d1.op == :shl && d1.k1 == LLOP_IMM && d1.v1 == 64 && d0 != nil && d0.op == :zext && d0.ty2 == LLTY_I64
            subst[ins.dst] = [d0.k0, d0.v0]
            folded = true
        elsif src_d != nil && src_d.op == :lshr && src_d.ty == LLTY_I128 && src_d.k1 == LLOP_IMM && src_d.v1 == 64 && src_d.k0 == LLOP_VAL
          or_d = defs[src_d.v0]
          if or_d != nil && or_d.op == :or && or_d.ty == LLTY_I128 && or_d.k0 == LLOP_VAL && or_d.k1 == LLOP_VAL
            d0 = defs[or_d.v0]; d1 = defs[or_d.v1]
            hi_sh = (d0 != nil && d0.op == :shl && d0.k1 == LLOP_IMM && d0.v1 == 64 && d1 != nil && d1.op == :zext && (d1.ty2 == LLTY_I64 || d1.ty2 == LLTY_I1)) ? d0 : ((d1 != nil && d1.op == :shl && d1.k1 == LLOP_IMM && d1.v1 == 64 && d0 != nil && d0.op == :zext && (d0.ty2 == LLTY_I64 || d0.ty2 == LLTY_I1)) ? d1 : nil)
            if hi_sh != nil && hi_sh.k0 == LLOP_VAL
              hz = defs[hi_sh.v0]
              if hz != nil && hz.op == :zext
                if hz.ty2 == LLTY_I64
                  subst[ins.dst] = [hz.k0, hz.v0]
                  folded = true
                elsif hz.ty2 == LLTY_I1
                  z64 = LLInst.new(:zext, ins.dst, LLTY_I64)
                  z64.ty2 = LLTY_I1; z64.k0 = hz.k0; z64.v0 = hz.v0
                  ins = z64; insts[ii] = ins
      elsif fast_fp && ty == LLTY_F64 && (op == :fadd || op == :fsub || op == :fmul || op == :fdiv)
        if op == :fadd
          if ins.k1 == LLOP_IMM && ins.v1 == 0
            subst[ins.dst] = [ins.k0, ins.v0]; folded = true
          elsif ins.k0 == LLOP_IMM && ins.v0 == 0
            subst[ins.dst] = [ins.k1, ins.v1]; folded = true
          elsif ins.k0 == LLOP_VAL && defs[ins.v0] != nil && defs[ins.v0].op == :fmul && uses[ins.v0] == 1
            md = defs[ins.v0]
            fma = LLInst.new(:intrinsic, ins.dst, LLTY_F64)
            fma.pred = "fmuladd.f64"
            fma.extra = [[LLTY_F64, md.k0, md.v0], [LLTY_F64, md.k1, md.v1], [LLTY_F64, ins.k1, ins.v1]]
            ins = fma; insts[ii] = ins
          elsif ins.k1 == LLOP_VAL && defs[ins.v1] != nil && defs[ins.v1].op == :fmul && uses[ins.v1] == 1
            md = defs[ins.v1]
            fma = LLInst.new(:intrinsic, ins.dst, LLTY_F64)
            fma.pred = "fmuladd.f64"
            fma.extra = [[LLTY_F64, md.k0, md.v0], [LLTY_F64, md.k1, md.v1], [LLTY_F64, ins.k0, ins.v0]]
            ins = fma; insts[ii] = ins
        elsif op == :fsub && ins.k1 == LLOP_IMM && ins.v1 == 0
          subst[ins.dst] = [ins.k0, ins.v0]; folded = true
        elsif op == :fmul
          one_bits = 0x3FF0000000000000
          if ins.k1 == LLOP_IMM && ins.v1 == one_bits
            subst[ins.dst] = [ins.k0, ins.v0]; folded = true
          elsif ins.k0 == LLOP_IMM && ins.v0 == one_bits
            subst[ins.dst] = [ins.k1, ins.v1]; folded = true
        elsif op == :fdiv && ins.k1 == LLOP_IMM && ins.v1 != 0
          fb = ll_bits_to_f64(ins.v1)
          if fb != ~0.0
            rec = ~1.0 / fb
            if rec == rec && rec != (~1.0 / ~0.0) && rec != (~-1.0 / ~0.0)
              ins.op = :fmul
              ins.v1 = ll_f64_to_bits(rec)

      if folded
        changed = true
        kept = insts.copy(0, ii) if kept == nil
      else
        defs[ins.dst] = ins if ins.dst >= 0
        kept.push(ins) if kept != nil
      ii += 1
    blk.insts = kept if kept != nil
    bi += 1

  ll_apply_subst_to_func(fn_ir, subst, true) if changed
  # Backedge definitions may follow the call. Reuse the complete table
  # and revisit only the blocks that contain a candidate.
  if seal_blocks != nil
    seal_blocks.each ->(block)
      ll_prune_integer_seals(block.insts, seal_id, defs, info)
  if adds != nil
    adds.each ->(add)
      pair = add.extra
      add.pred = :integer_add if ll_integer_inputs?(pair[0], pair[1], defs, info, add.dst)
  nil

# ---- Pass 4: Jump Threading & Constant Branch Simplification ----

-> ll_remove_phi_pred_edge(blk, dead_pred_bid)
  pi = 0
  while pi < blk.phis.size()
    prs = blk.phis[pi].extra
    kept = []
    j = 0
    while j < prs.size()
      kept.push(prs[j]) if prs[j][0] != dead_pred_bid
      j += 1
    blk.phis[pi].extra = kept
    pi += 1
  nil

# Can edge `pred_bid -> mid_bid` thread directly to `succ_bid` (`mid` has 0 PHIs and `[br succ_bid]`)?
# Safe iff `succ_bid` has NO PHIs, OR `succ_bid` does not already have a PHI entry from `pred_bid`!
-> ll_can_thread_trampoline?(fn_ir, pred_bid, mid_bid, succ_bid)
  return false if succ_bid == mid_bid || pred_bid == mid_bid
  sblk = fn_ir.blocks[succ_bid]
  return true if sblk.phis.size() == 0
  pi = 0
  while pi < sblk.phis.size()
    prs = sblk.phis[pi].extra
    j = 0
    while j < prs.size()
      return false if prs[j][0] == pred_bid
      j += 1
    pi += 1
  true

-> ll_add_phi_edge_from_trampoline(fn_ir, pred_bid, mid_bid, succ_bid)
  sblk = fn_ir.blocks[succ_bid]
  pi = 0
  while pi < sblk.phis.size()
    prs = sblk.phis[pi].extra
    j = 0
    while j < prs.size()
      if prs[j][0] == mid_bid
        prs.push([pred_bid, prs[j][1], prs[j][2]])
        break
      j += 1
    pi += 1
  nil

# Keep reachable blocks in their original order. Once the dead PHI inputs
# are gone, every remaining edge has a new ID. The parser's name map is
# no longer used after parsing (inlined blocks have no map entry).
-> ll_compact_blocks(fn_ir, reach, merge_linear)
  blocks = fn_ir.blocks
  # A branch into a sole-predecessor block without PHIs can disappear.
  # Mark chain interiors first, so each instruction moves at most once,
  # regardless of the order of inlined blocks. Entry always starts a chain.
  interior = nil
  if merge_linear
    incoming = ll_incoming_counts(blocks)
    bi = 0
    while bi < blocks.size()
      insts = blocks[bi].insts
      if reach[bi] && insts.size() > 0
        t = insts[insts.size() - 1]
        if t.op == :br && t.v0 > 0 && t.v0 != bi && incoming[t.v0] == 1 && blocks[t.v0].phis.size() == 0
          interior = Array.new(blocks.size(), false) if interior == nil
          interior[t.v0] = true
      bi += 1
  return nil if interior == nil && merge_linear && !reach.include?(false)
  ids = Array.new(blocks.size(), -1)
  live = []
  bi = 0
  while bi < blocks.size()
    if reach[bi] && (interior == nil || !interior[bi])
      ids[bi] = live.size()
      insts = blocks[bi].insts
      while interior != nil && insts.size() > 0
        t = insts[insts.size() - 1]
        break if t.op != :br || !interior[t.v0]
        ids[t.v0] = live.size()
        insts.pop()
        more = blocks[t.v0].insts
        j = 0
        while j < more.size()
          insts.push(more[j])
          j += 1
      live.push(blocks[bi])
    bi += 1
  bi = 0
  while bi < live.size()
    blk = live[bi]
    blk.id = bi
    pi = 0
    while pi < blk.phis.size()
      edges = blk.phis[pi].extra
      i = 0
      while i < edges.size()
        edges[i][0] = ids[edges[i][0]]
        i += 1
      pi += 1
    if blk.insts.size() > 0
      t = blk.insts[blk.insts.size() - 1]
      if t.op == :br
        t.v0 = ids[t.v0]
      elsif t.op == :cond_br
        t.v1 = ids[t.v1]
        t.v2 = ids[t.v2]
      elsif t.op == :switch
        t.v1 = ids[t.v1]
        i = 0
        while i < t.extra.size()
          t.extra[i][1] = ids[t.extra[i][1]]
          i += 1
    bi += 1
  fn_ir.blocks = live
  nil

# A short-circuit expression can both test a PHI and pass it to the
# next PHI. Substitute the value on that edge only if every possible
# literal yielding the same comparison result agrees.
-> ll_fold_phi_edge?(blocks, mid, ph, cmp, br, defs)
  return false if br.v1 == br.v2
  edge = nil
  taken = 0
  while taken < 2 && edge == nil
    phis = blocks[taken == 0 ? br.v2 : br.v1].phis
    pi = 0
    while pi < phis.size() && edge == nil
      prs = phis[pi].extra
      j = 0
      while j < prs.size()
        pr = prs[j]
        if pr[0] == mid && pr[1] == LLOP_VAL && pr[2] == ph.dst
          edge = pr
          break
        j += 1
      pi += 1
    taken += 1 if edge == nil
  return false if edge == nil
  value = nil
  i = 0
  while i < ph.extra.size()
    input = ph.extra[i]
    a = input[2]
    b = a
    if input[1] == LLOP_VAL
      sel = defs[a]
      return false if sel == nil || sel.op != :select || sel.k1 != LLOP_IMM || sel.k2 != LLOP_IMM
      a = sel.v1
      b = sel.v2
    elsif input[1] != LLOP_IMM
      return false
    if ll_eval_icmp_imm(cmp.pred, a, cmp.v1, cmp.ty) == taken
      return false if value != nil && value != a
      value = a
    if b != a && ll_eval_icmp_imm(cmp.pred, b, cmp.v1, cmp.ty) == taken
      return false if value != nil && value != b
      value = b
    i += 1
  return false if value == nil
  edge[1] = LLOP_IMM
  edge[2] = value
  true

-> ll_pass_jump_threading(fn_ir, merge_linear = false)
  return nil if fn_ir == nil || fn_ir.blocks.size() <= 1

  # No step before compaction creates a PHI. Record the blocks
  # with PHIs once for both threading and dead-edge pruning.
  phi_blocks = []
  # 1. Fold constant `cond_br` and `t_true == t_false` `cond_br`
  bi = 0
  while bi < fn_ir.blocks.size()
    blk = fn_ir.blocks[bi]
    phi_blocks.push(bi) if blk.phis.size() != 0
    if blk.insts.size() > 0
      term = blk.insts[blk.insts.size() - 1]
      if term.op == :cond_br
        if term.v1 == term.v2
          nb = LLInst.new(:br, -1, LLTY_VOID); nb.v0 = term.v1
          blk.insts[blk.insts.size() - 1] = nb
        elsif term.k0 == LLOP_IMM
          taken = (term.v0 & 1) != 0 ? term.v1 : term.v2
          dropped = (term.v0 & 1) != 0 ? term.v2 : term.v1
          ll_remove_phi_pred_edge(fn_ir.blocks[dropped], bi) if dropped != taken
          nb = LLInst.new(:br, -1, LLTY_VOID); nb.v0 = taken
          blk.insts[blk.insts.size() - 1] = nb
    bi += 1

  # 2. Thread branches through empty jump-only trampoline blocks (`phis == 0 && insts == [br succ]`)
  bi = 0
  while bi < fn_ir.blocks.size()
    blk = fn_ir.blocks[bi]
    if blk.insts.size() > 0
      term = blk.insts[blk.insts.size() - 1]
      if term.op == :br
        mid = term.v0
        mblk = fn_ir.blocks[mid]
        if mid > 0 && mblk.phis.size() == 0 && mblk.insts.size() == 1 && mblk.insts[0].op == :br
          succ = mblk.insts[0].v0
          if ll_can_thread_trampoline?(fn_ir, bi, mid, succ)
            ll_add_phi_edge_from_trampoline(fn_ir, bi, mid, succ)
            term.v0 = succ
      elsif term.op == :cond_br
        mid1 = term.v1
        mb1 = fn_ir.blocks[mid1]
        if mid1 > 0 && mb1.phis.size() == 0 && mb1.insts.size() == 1 && mb1.insts[0].op == :br
          succ1 = mb1.insts[0].v0
          if (succ1 != term.v2 || (merge_linear && fn_ir.blocks[succ1].phis.empty?())) && ll_can_thread_trampoline?(fn_ir, bi, mid1, succ1)
            ll_add_phi_edge_from_trampoline(fn_ir, bi, mid1, succ1)
            term.v1 = succ1
        mid2 = term.v2
        mb2 = fn_ir.blocks[mid2]
        if mid2 > 0 && mb2.phis.size() == 0 && mb2.insts.size() == 1 && mb2.insts[0].op == :br
          succ2 = mb2.insts[0].v0
          if (succ2 != term.v1 || (merge_linear && fn_ir.blocks[succ2].phis.empty?())) && ll_can_thread_trampoline?(fn_ir, bi, mid2, succ2)
            ll_add_phi_edge_from_trampoline(fn_ir, bi, mid2, succ2)
            term.v2 = succ2
        # DCE can leave a now-empty guard arm (for example after an
        # ownership seal disappears). No PHIs means both edges agree.
        if term.v1 == term.v2
          jump = LLInst.new(:br, -1, LLTY_VOID)
          jump.v0 = term.v1
          blk.insts[blk.insts.size() - 1] = jump
    bi += 1

  # 2b. Branch-through-PHI threading:
  #     When block `mid` has 1 PHI `%p` feeding `%cond = icmp %p, K; br i1 %cond, T, F` (no other uses),
  #     and predecessor `pred` ends with `br mid` supplying either a constant or `select %c, C1, C2`,
  #     rewire `pred` directly to `T`/`F` (turning `while i < n` into direct `cmp; b.ge exit`!).
  # Most functions have no matching PHI. Build use counts and definitions
  # only on the first plausible candidate.
  jt_uses = nil
  jt_def_blk = nil
  jt_defs = nil
  pb = 0
  while pb < phi_blocks.size()
    mid = phi_blocks[pb]
    pb += 1
    next if mid == 0
    mblk = fn_ir.blocks[mid]
    if mblk.phis.size() == 1 && mblk.insts.size() == 2
      ph = mblk.phis[0]
      i0 = mblk.insts[0]
      i1 = mblk.insts[1]
      if i0.op == :icmp && i0.ty != LLTY_I128 && i0.k0 == LLOP_VAL && i0.v0 == ph.dst && i0.k1 == LLOP_IMM && i1.op == :cond_br && i1.k0 == LLOP_VAL && i1.v0 == i0.dst
        if jt_uses == nil
          jt_uses = Array.new(fn_ir.n_vals, 0)
          jt_def_blk = Array.new(fn_ir.n_vals, -1)
          jt_defs = Array.new(fn_ir.n_vals, nil)
          bi = 0
          while bi < fn_ir.blocks.size()
            blk = fn_ir.blocks[bi]
            blk.add_uses(jt_uses)
            blk.note_defs(bi, jt_def_blk, jt_defs)
            bi += 1
        if jt_uses[ph.dst] == 2 && jt_uses[i0.dst] == 1 && ll_fold_phi_edge?(fn_ir.blocks, mid, ph, i0, i1, jt_defs)
          jt_uses[ph.dst] = 1
        if jt_uses[ph.dst] != 1 || jt_uses[i0.dst] != 1
          next
        t_true = i1.v1
        t_false = i1.v2
        kept_prs = []
        pi = 0
        while pi < ph.extra.size()
          pr = ph.extra[pi]
          pbid = pr[0]; pk = pr[1]; pv = pr[2]
          pblk = fn_ir.blocks[pbid]
          threaded = false
          if pbid != mid && pblk.insts.size() > 0
            prev = pblk.insts[pblk.insts.size() - 1]
            direct = prev.op == :br && prev.v0 == mid
            # An empty arm can already have been bypassed in step 2.
            # Thread just that edge, preserving the other destination.
            split = prev.op == :cond_br && (prev.v1 == mid || prev.v2 == mid)
            # On a conditional edge the branch has already tested the
            # select's condition. Only the corresponding arm reaches mid.
            if split && prev.v1 != prev.v2 && prev.k0 == LLOP_VAL && pk == LLOP_VAL && jt_def_blk[pv] == pbid
              sel = jt_defs[pv]
              if sel != nil && sel.op == :select && sel.k0 == LLOP_VAL && sel.v0 == prev.v0
                pk = prev.v1 == mid ? sel.k1 : sel.k2
                pv = prev.v1 == mid ? sel.v1 : sel.v2
            if pk == LLOP_IMM && (direct || split)
              ev = ll_eval_icmp_imm(i0.pred, pv, i0.v1, i0.ty)
              tgt = ev != 0 ? t_true : t_false
              if ll_can_thread_trampoline?(fn_ir, pbid, mid, tgt)
                ll_add_phi_edge_from_trampoline(fn_ir, pbid, mid, tgt)
                if direct
                  prev.v0 = tgt
                else
                  prev.v1 = tgt if prev.v1 == mid
                  prev.v2 = tgt if prev.v2 == mid
                  if prev.v1 == prev.v2
                    nb = LLInst.new(:br, -1, LLTY_VOID); nb.v0 = tgt
                    pblk.insts[pblk.insts.size() - 1] = nb
                threaded = true
            elsif direct && pk == LLOP_VAL && jt_def_blk[pv] == pbid && jt_defs[pv] != nil && jt_defs[pv].op == :select
              sel = jt_defs[pv]
              if sel.k1 == LLOP_IMM && sel.k2 == LLOP_IMM
                rt = ll_eval_icmp_imm(i0.pred, sel.v1, i0.v1, i0.ty)
                rf = ll_eval_icmp_imm(i0.pred, sel.v2, i0.v1, i0.ty)
                if rt == rf
                  tgt = rt != 0 ? t_true : t_false
                  if ll_can_thread_trampoline?(fn_ir, pbid, mid, tgt)
                    ll_add_phi_edge_from_trampoline(fn_ir, pbid, mid, tgt)
                    nb = LLInst.new(:br, -1, LLTY_VOID); nb.v0 = tgt
                    pblk.insts[pblk.insts.size() - 1] = nb
                    threaded = true
                elsif ll_can_thread_trampoline?(fn_ir, pbid, mid, t_true) && ll_can_thread_trampoline?(fn_ir, pbid, mid, t_false)
                  ll_add_phi_edge_from_trampoline(fn_ir, pbid, mid, t_true)
                  ll_add_phi_edge_from_trampoline(fn_ir, pbid, mid, t_false) if t_false != t_true
                  nc = LLInst.new(:cond_br, -1, LLTY_VOID)
                  nc.k0 = sel.k0; nc.v0 = sel.v0
                  if rt == 1 && rf == 0
                    nc.v1 = t_true; nc.v2 = t_false
                  else
                    nc.v1 = t_false; nc.v2 = t_true
                  pblk.insts[pblk.insts.size() - 1] = nc
                  threaded = true
          kept_prs.push(pr) if !threaded
          pi += 1
        ph.extra = kept_prs

  # 3. Prune dead incoming PHI edges from unreachable blocks & fold single-incoming PHIs!
  live = ll_reachable_blocks(fn_ir.blocks)
  reach = live[0]
  subst = {}
  pb = 0
  while pb < phi_blocks.size()
    bi = phi_blocks[pb]
    pb += 1
    blk = fn_ir.blocks[bi]
    if reach[bi]
      kept_phis = nil
      pi = 0
      while pi < blk.phis.size()
        ph = blk.phis[pi]
        prs = ph.extra
        if live[1] != fn_ir.blocks.size()
          kept = nil
          j = 0
          while j < prs.size()
            if !reach[prs[j][0]]
              kept = prs.copy(0, j) if kept == nil
            elsif kept != nil
              kept.push(prs[j])
            j += 1
          ph.extra = kept if kept != nil
        if ph.extra.size() == 1
          pr = ph.extra[0]
          rv = ll_resolve_val_subst(subst, pr[1], pr[2])
          if !(rv[0] == LLOP_VAL && rv[1] == ph.dst)
            subst[ph.dst] = rv
            kept_phis = blk.phis.copy(0, pi) if kept_phis == nil
            pi += 1
            next
        kept_phis.push(ph) if kept_phis != nil
        pi += 1
      blk.phis = kept_phis if kept_phis != nil

  ll_compact_blocks(fn_ir, reach, merge_linear) if merge_linear || live[1] != fn_ir.blocks.size()
  ll_remove_trivial_phis(fn_ir, subst) if phi_blocks.size() > 0
  nil

# Speculate a bounded number of non-trapping integer operations from
# single-entry arms. Keep the comparison adjacent to the selects.
-> ll_select_arm?(body, join)
  n = body.insts.size()
  return false if n < 1 || n > 3 || body.phis.size() != 0
  tail = body.insts[n - 1]
  return false if tail.op != :br || tail.v0 != join.id
  i = 0
  while i < n - 1
    ins = body.insts[i]
    return false if ins.ty != LLTY_I64 || ins.k0 == LLOP_SYM || ins.k1 == LLOP_SYM
    op = ins.op
    if op == :ashr || op == :lshr || op == :shl
      return false if ins.k1 != LLOP_IMM || ins.v1 < 0 || ins.v1 >= 64
    elsif op != :add && op != :sub && op != :and && op != :or && op != :xor && op != :mul
      return false
    i += 1
  true

# Move a conditional toggle off the data dependency chain. In a loop
# feeding back a call result, the mask can be selected while the result
# is pending. The sole arm definition can escape only through this phi.
-> ll_select_xor_mask(body, sel)
  return nil if body.insts.size() != 2
  toggle = body.insts[0]
  return nil if toggle.op != :xor || toggle.k0 != LLOP_VAL || toggle.k1 != LLOP_IMM
  return nil if sel.k1 != LLOP_VAL || sel.k2 != LLOP_VAL
  if sel.v1 == toggle.dst && sel.v2 == toggle.v0
    sel.v1 = toggle.v1; sel.v2 = 0
  elsif sel.v2 == toggle.dst && sel.v1 == toggle.v0
    sel.v1 = 0; sel.v2 = toggle.v1
  else
    return nil
  sel.k1 = LLOP_IMM; sel.k2 = LLOP_IMM
  mask = toggle.dst
  toggle.dst = sel.dst
  sel.dst = mask
  toggle.k1 = LLOP_VAL; toggle.v1 = mask
  toggle

# A triangle has one arm and a direct edge. A diamond has two arms.
-> ll_convert_paths(fn_ir, head, term, body, join, other = nil)
  return nil if join.id == 0 || join.id == head.id || !ll_select_arm?(body, join)
  alternate = head.id
  if other != nil
    return nil if !ll_select_arm?(other, join) || body.insts.size() + other.insts.size() > 5
    alternate = other.id
  elsif body.insts.size() > 2
    return nil

  phis = join.phis
  return nil if phis.size() < 1 || phis.size() > 2
  selects = []
  pi = 0
  while pi < phis.size()
    ph = phis[pi]
    return nil if ph.ty != LLTY_I64 || ph.extra.size() != 2
    a = ph.extra[0]
    b = ph.extra[1]
    return nil if a[1] == LLOP_SYM || b[1] == LLOP_SYM
    return nil if !((a[0] == alternate && b[0] == body.id) || (b[0] == alternate && a[0] == body.id))
    from_true = term.v1 == body.id ? body.id : alternate
    t = a[0] == from_true ? a : b
    f = a[0] == from_true ? b : a
    sel = LLInst.new(:select, ph.dst, ph.ty)
    sel.k0 = term.k0; sel.v0 = term.v0
    sel.k1 = t[1]; sel.v1 = t[2]
    sel.k2 = f[1]; sel.v2 = f[2]
    selects.push(sel)
    pi += 1

  head.insts.pop()
  last = head.insts.size() - 1
  cmp = nil
  if last >= 0 && head.insts[last].op == :icmp && head.insts[last].dst == term.v0
    cmp = head.insts.pop()
  toggle = nil
  if other == nil && selects.size() == 1
    toggle = ll_select_xor_mask(body, selects[0])
  arms = other == nil ? [body] : [body, other]
  arms.each ->(arm)
    i = toggle == nil ? 0 : 1
    while i < arm.insts.size() - 1
      head.insts.push(arm.insts[i])
      i += 1
    arm.insts = [LLInst.new(:unreachable, -1, LLTY_VOID)]
  head.insts.push(cmp) if cmp != nil
  selects.each ->(sel)
    head.insts.push(sel)
  head.insts.push(toggle) if toggle != nil
  ll_repair_split_succ_phis(fn_ir, join, join.id, head.id)
  join.insts.each ->(ins)
    head.insts.push(ins)
  join.phis = []
  join.insts = [LLInst.new(:unreachable, -1, LLTY_VOID)]
  nil

# Include switch destinations and repeated edges, even if a block can also
# be reached by a simple branch.
-> ll_incoming_counts(blocks)
  incoming = Array.new(blocks.size(), 0)
  blocks.each ->(blk)
    if blk.insts.size() > 0
      term = blk.insts[blk.insts.size() - 1]
      i = 0
      succ = term.succ_at(i)
      while succ >= 0
        incoming[succ] += 1
        i += 1
        succ = term.succ_at(i)
  incoming

# A chain of equality tests can repeat a range check before every
# fallback call. If the constants all lie outside that range, keep
# the calls in order on one path and the equality tests on the other.
# Match an unsigned interval, optionally unioned with a tag test.
# Both subexpressions must describe the very same SSA input.
-> ll_range_guard(insts)
  n = insts.size()
  return nil if n != 3 && n != 6
  i = n == 3 ? 0 : 2
  offset = insts[i]; cmp = insts[i + 1]; br = insts[n - 1]
  return nil if offset.op != :add || offset.ty != LLTY_I64 || offset.k0 != LLOP_VAL || offset.k1 != LLOP_IMM
  return nil if cmp.op != :icmp || cmp.pred != :ult || cmp.ty != LLTY_I64
  return nil if cmp.k0 != LLOP_VAL || cmp.v0 != offset.dst || cmp.k1 != LLOP_IMM
  return nil if br.op != :cond_br || br.k0 != LLOP_VAL || br.v1 == br.v2
  if n == 3
    return nil if br.v0 != cmp.dst
    return [offset.v0, offset.v1, cmp.v1, nil, nil]
  mask = insts[0]; tag = insts[1]; either = insts[4]
  return nil if mask.op != :and || mask.ty != LLTY_I64 || mask.k0 != LLOP_VAL || mask.v0 != offset.v0 || mask.k1 != LLOP_IMM
  return nil if tag.op != :icmp || tag.pred != :eq || tag.ty != LLTY_I64 || tag.k0 != LLOP_VAL || tag.v0 != mask.dst || tag.k1 != LLOP_IMM
  return nil if either.op != :or || either.ty != LLTY_I1 || either.k0 != LLOP_VAL || either.k1 != LLOP_VAL
  return nil if either.v0 != tag.dst || either.v1 != cmp.dst || br.v0 != either.dst
  [offset.v0, offset.v1, cmp.v1, mask.v1, tag.v1]

# Every input matching (x & mask) == value lies between value and
# value | ~mask. The translated interval must not wrap back through
# zero. A guarded tag must disagree on at least one known bit.
-> ll_outside_guard?(range, mask, value)
  return false if range[3] != nil && ((range[4] ^ value) & range[3] & mask) == 0
  lo = ll_zext_ty(value + range[1], LLTY_I64)
  hi = ll_zext_ty((value | (-1 ^ mask)) + range[1], LLTY_I64)
  lo <= hi && lo >= ll_zext_ty(range[2], LLTY_I64)

# Normalize a terminal equality on an SSA word to a mask and expected bits.
# Inlining can put (v & high_mask) == tag next to (v >> k) == tag >> k.
# Never confuse a second memory read, an arithmetic shift or a truncated
# comparison with a fact about the first value.
-> ll_terminal_field(ops)
  n = ops.size()
  return nil if n < 3
  br = ops[n - 1]
  return nil if br.op != :cond_br || br.k0 != LLOP_VAL || br.v1 == br.v2
  cmp = ops[n - 2]
  return nil if cmp.op != :icmp || cmp.ty != LLTY_I64 || cmp.dst != br.v0 || (cmp.pred != :eq && cmp.pred != :ne)
  return nil if cmp.k0 != LLOP_VAL || cmp.k1 != LLOP_IMM
  field = ops[n - 3]
  return nil if field.dst != cmp.v0 || field.ty != LLTY_I64 || field.k0 != LLOP_VAL || field.k1 != LLOP_IMM
  mask = field.v1
  value = cmp.v1
  if field.op == :lshr
    return nil if mask < 1 || mask > 63 || value < 0 || (value >> (64 - mask)) != 0
    value = ll_wrap_i64(value << mask)
    mask = ll_wrap_i64(-1 << mask)
  elsif field.op != :and || (value & mask) != value
    return nil
  [field.v0, mask, value, cmp.pred == :eq, br]

-> ll_fold_field_guards(fn_ir)
  blocks = fn_ir.blocks
  return nil if blocks.size() < 3
  counts = nil
  changed = false
  blocks.each ->(head)
    fact = ll_terminal_field(head.insts)
    next if fact == nil
    br = fact[4]
    taken = fact[3] ? br.v1 : br.v2
    next if taken == 0 || taken == head.id
    child = blocks[taken]
    next if !child.phis.empty?()
    test = ll_terminal_field(child.insts)
    next if test == nil || test[0] != fact[0] || (test[1] & fact[1]) != test[1]
    counts = ll_incoming_counts(blocks) if counts == nil
    next if counts[taken] != 1
    same = (fact[2] & test[1]) == test[2]
    test[4].k0 = LLOP_IMM
    test[4].v0 = same == test[3] ? 1 : 0
    changed = true
  if changed
    ll_pass_jump_threading(fn_ir, true)
    ll_pass_dce(fn_ir)
  nil

# Short unsigned range proof for signed truncation round trips. Give up
# on wrap, negative operands and cyclic bounds. In particular a shift
# chosen by a branch must fit for every incoming count, not just one.
-> ll_nonnegative_max(defs, kind, id, depth, returns = nil)
  return (id >= 0 && id <= 0x7FFF_FFFF_FFFF_FFFF) ? id : nil if kind == LLOP_IMM
  return nil if kind != LLOP_VAL || depth <= 0
  op = defs[id]
  return nil if op == nil || op.ty != LLTY_I64
  if op.op == :call && returns != nil && op.k0 == LLOP_SYM
    return returns[op.v0]
  if op.op == :and && op.k1 == LLOP_IMM && op.v1 >= 0 && op.v1 <= 0x7FFF_FFFF_FFFF_FFFF
    return op.v1
  if op.op == :phi
    cap = 0
    return nil if op.extra.empty?()
    op.extra.each ->(edge)
      return nil if edge[1] != LLOP_IMM || edge[2] < 0 || edge[2] > 0x7FFF_FFFF_FFFF_FFFF
      cap = edge[2] if edge[2] > cap
    return cap
  if op.op == :add || op.op == :mul || op.op == :shl || op.op == :lshr || op.op == :ashr || op.op == :xor || op.op == :or
    x = ll_nonnegative_max(defs, op.k0, op.v0, depth - 1, returns)
    return nil if x == nil
    if op.op == :lshr || op.op == :ashr
      return nil if op.k1 != LLOP_IMM || op.v1 < 0 || op.v1 >= 64
      return x >> op.v1
    y = ll_nonnegative_max(defs, op.k1, op.v1, depth - 1, returns)
    return nil if y == nil
    if op.op == :xor || op.op == :or
      # Every bit below the highest possible bit can be set. The
      # bitwise OR of two numeric bounds alone can underestimate it.
      high = x | y
      return 0 if high == 0
      return 0x7FFF_FFFF_FFFF_FFFF >> (BitOps.leading_zeros_u64(high ## u64) - 1)
    if op.op == :add
      return x <= 0x7FFF_FFFF_FFFF_FFFF - y ? x + y : nil
    if op.op == :mul
      # A bounded product can feed a later variable shift. Check
      # before multiplying so a wrapped product can never prove a fit.
      return 0 if y == 0
      return x <= 0x7FFF_FFFF_FFFF_FFFF / y ? x * y : nil
    return nil if y >= 63 || x > (0x7FFF_FFFF_FFFF_FFFF >> y)
    return x << y
  nil

-> ll_fold_narrow_guards(fn_ir, returns = nil)
  defs = nil
  changed = false
  fn_ir.blocks.each ->(blk)
    ops = blk.insts
    n = ops.size()
    next if n < 4
    br = ops[n - 1]; cmp = ops[n - 2]
    next if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst
    next if cmp.op != :icmp || cmp.ty != LLTY_I64 || cmp.pred != :eq || cmp.k0 != LLOP_VAL || cmp.k1 != LLOP_VAL
    left = ops[n - 4]; right = ops[n - 3]
    next if left.op != :shl || right.op != :ashr || left.ty != LLTY_I64 || right.ty != LLTY_I64
    next if left.k1 != LLOP_IMM || right.k1 != LLOP_IMM || left.v1 != right.v1 || left.v1 < 1 || left.v1 >= 63
    next if left.k0 != LLOP_VAL || right.k0 != LLOP_VAL || right.v0 != left.dst
    next if cmp.v0 != right.dst || cmp.v1 != left.v0
    if defs == nil
      defs = Array.new(fn_ir.n_vals, nil)
      fn_ir.blocks.each ->(b)
        b.phis.each ->(phi)
          defs[phi.dst] = phi
        b.insts.each ->(ins)
          defs[ins.dst] = ins if ins.dst >= 0
    bound = ll_nonnegative_max(defs, left.k0, left.v0, 6, returns)
    if bound != nil && bound <= (0x7FFF_FFFF_FFFF_FFFF >> left.v1)
      br.k0 = LLOP_IMM
      br.v0 = 1
      changed = true
  if changed
    ll_pass_jump_threading(fn_ir, true)
    ll_pass_dce(fn_ir)
  nil

# A short-circuit signed interval [lo, hi] is one unsigned comparison
# on x - lo, even if that subtraction wraps. The second comparison
# must be private to this edge, and both failures must be equivalent.
-> ll_fold_signed_intervals(fn_ir)
  blocks = fn_ir.blocks
  return nil if blocks.size() < 4
  incoming = nil
  uses = nil
  changed = false
  blocks.each ->(head)
    ops = head.insts
    n = ops.size()
    next if n < 2 || ops[n - 1].op != :cond_br
    lower = ops[n - 2]
    next if lower.op != :icmp || lower.ty != LLTY_I64 || lower.k0 != LLOP_VAL || lower.k1 != LLOP_IMM
    next if lower.pred != :slt && lower.pred != :sge
    br = ops[n - 1]
    next if br.k0 != LLOP_VAL || br.v0 != lower.dst || br.v1 == br.v2
    check = blocks[lower.pred == :slt ? br.v2 : br.v1]
    miss = lower.pred == :slt ? br.v1 : br.v2
    next if check.id == 0 || check.id == head.id || !check.phis.empty?() || check.insts.size() != 2
    upper = check.insts[0]
    next if upper.op != :icmp || upper.ty != LLTY_I64 || upper.k0 != LLOP_VAL || upper.v0 != lower.v0 || upper.k1 != LLOP_IMM
    next if upper.pred != :sgt && upper.pred != :sle
    test = check.insts[1]
    next if test.op != :cond_br || test.k0 != LLOP_VAL || test.v0 != upper.dst || test.v1 == test.v2
    next if (upper.pred == :sgt ? test.v1 : test.v2) != miss || !blocks[miss].phis.empty?()
    lo = ll_wrap_i64(lower.v1)
    hi = ll_wrap_i64(upper.v1)
    next if hi < lo
    incoming = ll_incoming_counts(blocks) if incoming == nil
    next if incoming[check.id] != 1
    uses = ll_count_uses(fn_ir) if uses == nil
    next if uses[lower.dst] != 1 || uses[upper.dst] != 1

    if lo != 0
      offset = LLInst.new(:sub, fn_ir.alloc_anon_val(LLTY_I64), LLTY_I64)
      offset.k0 = LLOP_VAL; offset.v0 = lower.v0
      offset.k1 = LLOP_IMM; offset.v1 = lo
      ops[n - 2] = offset
      ops[n - 1] = lower
      ops.push(br)
      lower.v0 = offset.dst
    lower.pred = lower.pred == :slt ? :ugt : :ule
    lower.v1 = ll_wrap_i64(hi - lo)
    # Leave the successful edge through the same block. Jump threading
    # will forward its PHI inputs and remove the trampoline.
    jump = LLInst.new(:br, -1, LLTY_VOID)
    jump.v0 = upper.pred == :sgt ? test.v2 : test.v1
    check.insts = [jump]
    changed = true
  ll_pass_jump_threading(fn_ir, true) if changed

-> ll_thread_range_guards(fn_ir)
  blocks = fn_ir.blocks
  return nil if blocks.size() < 5
  incoming = nil
  uses = nil
  changes = nil
  blocks.each ->(head)
    ops = head.insts
    range = ll_range_guard(ops)
    next if range == nil
    arm = ops.last()
    slow = blocks[arm.v1]; test = blocks[arm.v2]
    next if slow.id == 0 || test.id == 0 || !test.phis.empty?()
    next if slow.insts.size() == 0 || slow.insts[0].op != :call
    end_slow = slow.insts.last()
    next if end_slow.op != :cond_br || end_slow.v2 != test.id || end_slow.v1 == test.id
    if test.insts.size() == 2
      eq = test.insts[0]; br = test.insts[1]
      next if eq.op != :icmp || eq.ty != LLTY_I64 || eq.pred != :eq || eq.k0 != LLOP_VAL || eq.k1 != LLOP_IMM
      next if eq.v0 != range[0] || br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != eq.dst
      mask = -1; value = eq.v1
    elsif test.insts.size() == 3
      field = ll_terminal_field(test.insts)
      next if field == nil || field[0] != range[0] || !field[3]
      mask = field[1]; value = field[2]; br = field[4]
    else
      next
    guard = blocks[br.v2]
    check = guard.insts
    next if guard.id == 0 || !guard.phis.empty?() || check.size() != ops.size()
    other = ll_range_guard(check)
    next if other == nil || other[0] != range[0] || other[1] != range[1] || other[2] != range[2]
    next if other[3] != range[3] || other[4] != range[4] || !ll_outside_guard?(range, mask, value)
    next if !blocks[check.last().v1].phis.empty?()
    # No third path may reach either decision. No intermediate may
    # escape the instructions bypassed by a slow-path transfer.
    incoming = ll_incoming_counts(blocks) if incoming == nil
    next if incoming[slow.id] != 1 || incoming[test.id] != 2 || incoming[guard.id] != 1
    uses = ll_count_uses(fn_ir) if uses == nil
    confined = true
    test.insts.each ->(ins)
      confined = false if ins.dst >= 0 && uses[ins.dst] != 1
    check.each ->(ins)
      confined = false if ins.dst >= 0 && uses[ins.dst] != 1
    next if !confined
    changes = [] if changes == nil
    changes.push([end_slow, guard])

  return nil if changes == nil
  # Match the entire chain before rewriting any of its intermediate guards.
  changes.each ->(pair)
    slow = pair[0]; guard = pair[1]
    branch = guard.insts.last()
    slow.v2 = branch.v1
    skip = LLInst.new(:br, -1, LLTY_VOID)
    skip.v0 = branch.v2
    guard.insts = [skip]
  ll_pass_jump_threading(fn_ir, true)

-> ll_pass_if_conversion(fn_ir)
  blocks = fn_ir.blocks
  return nil if blocks.size() < 3
  # Each conversion removes the arms and join. The remaining blocks
  # keep their incoming edge counts.
  incoming = ll_incoming_counts(blocks)
  blocks.each ->(head)
    if head.insts.size() > 0
      term = head.insts[head.insts.size() - 1]
      if term.op == :cond_br && term.k0 == LLOP_VAL && term.v1 > 0 && term.v2 > 0 && term.v1 != head.id && term.v2 != head.id
        if incoming[term.v1] == 1 && incoming[term.v2] == 2
          ll_convert_paths(fn_ir, head, term, blocks[term.v1], blocks[term.v2])
        elsif incoming[term.v2] == 1 && incoming[term.v1] == 2
          ll_convert_paths(fn_ir, head, term, blocks[term.v2], blocks[term.v1])
        elsif incoming[term.v1] == 1 && incoming[term.v2] == 1
          left = blocks[term.v1]
          right = blocks[term.v2]
          n = left.insts.size()
          if n > 0 && n <= 3 && left.insts[n - 1].op == :br
            id = left.insts[n - 1].v0
            if incoming[id] == 2 && id != left.id && id != right.id
              ll_convert_paths(fn_ir, head, term, left, blocks[id], right)
  nil

# ---- Pass 5: Hash-Based Value Numbering (GVN / CSE) ----

# GVN expression identity. Two pure instructions are one expression iff their fields below agree, with the
# operands of commutative ops ordered `(k, v)`-ascending; a constant-offset GEP is identified by base and offset
# alone. (This used to be a string key, `"op:ty:ty2:pred:k0:v0:k1:v1:k2:v2"` / `"gep:k0:v0:off"`, whose equality
# is exactly this field equality; building ~20 strings per instruction was most of the pass.)
-> ll_gvn_keyable?(ins)
  op = ins.op
  return false if !ll_is_pure_inst?(ins) || op == :copy || op == :intrinsic || op == :extractvalue || op == :extractelement
  return false if op == :gep && ins.extra != nil   # keep simple constant-offset GEP keys compact and fast
  true

# Is the recorded instruction `r` the expression `(op, ty, ty2, pred, k0, v0, k1, v1, k2, v2)` (canonical form, as
# built in `ll_pass_gvn`)? A recorded instruction is not rewritten again before the pass's final substitution.
-> ll_gvn_same?(r, op, ty, ty2, pred, k0, v0, k1, v1, k2, v2)
  return false if r.op != op
  if op == :gep
    return r.v1 == v1 && r.v0 == v0 && r.k0 == k0
  rk0 = r.k0; rv0 = r.v0
  rk1 = r.k1; rv1 = r.v1
  if op == :add || op == :mul || op == :and || op == :or || op == :xor || op == :umulh
    if rk0 > rk1 || (rk0 == rk1 && rv0 > rv1)
      tk = rk0; tv = rv0; rk0 = rk1; rv0 = rv1; rk1 = tk; rv1 = tv
  rv0 == v0 && rv1 == v1 && rk0 == k0 && rk1 == k1 && r.ty == ty && r.ty2 == ty2 && r.pred == pred && r.k2 == k2 && r.v2 == v2

# Expression table probe. `tbl` maps a hash to the first instruction recorded with it, `more` (nil while unused) to
# the later ones. Returns the `dst` of the recorded equal expression, or -1.
-> ll_gvn_find(tbl, more, h, op, ty, ty2, pred, k0, v0, k1, v1, k2, v2)
  return -1 if tbl == nil
  r = tbl[h]
  return -1 if r == nil
  return r.dst if ll_gvn_same?(r, op, ty, ty2, pred, k0, v0, k1, v1, k2, v2)
  return -1 if more == nil
  lst = more[h]
  return -1 if lst == nil
  ci = 0
  while ci < lst.size()
    return lst[ci].dst if ll_gvn_same?(lst[ci], op, ty, ty2, pred, k0, v0, k1, v1, k2, v2)
    ci += 1
  -1

# Share the address of the first element of a group. In particular, turn
# slots[start + (index + k)] into a byte displacement from slots[start + index].
# Only split full-width sums. A narrower add can wrap before extension.
# Returns true if the address is exactly that of the first element.
-> ll_number_address(ins, adds, addresses)
  steps = ins.extra
  return false if ins.k0 != LLOP_VAL || ins.v1 != 0 || steps.size() != 1
  step = steps[0]
  return false if step[0] != LLOP_VAL
  stride = step[2]
  return false if stride != 1 && stride != 2 && stride != 4 && stride != 8
  x = step[1]
  y = -1
  bias = 0
  sum = adds[x]
  if sum != nil && sum.k0 == LLOP_VAL && sum.k1 == LLOP_VAL
    x = sum.v0
    y = sum.v1
    dy = adds[y]
    if dy != nil && dy.k0 == LLOP_VAL && dy.k1 == LLOP_IMM && dy.v1 >= -256 && dy.v1 <= 255
      y = dy.v0
      bias = dy.v1
  dx = adds[x]
  if dx != nil && dx.k0 == LLOP_VAL && dx.k1 == LLOP_IMM && dx.v1 >= -256 && dx.v1 <= 255
    x = dx.v0
    bias += dx.v1
  if y >= 0 && x > y
    tmp = x; x = y; y = tmp
  # A collision only misses a reuse. Compare all four fields before rewriting.
  h = (ins.v0 << 19) ^ (x << 7) ^ (y << 3) ^ stride
  prior = addresses[h]
  if prior == nil
    addresses[h] = [ins.v0, x, y, stride, bias, ins.dst]
  elsif prior[0] == ins.v0 && prior[1] == x && prior[2] == y && prior[3] == stride
    delta = (bias - prior[4]) * stride
    if delta >= -256 && delta <= 4095
      ins.v0 = prior[5]
      ins.v1 = delta
      ins.extra = nil
      return delta == 0
  false

# Compare byte ranges only relative to a common SSA base. A different
# pointer may alias either range. Keep offsets small so both endpoints
# are representable even when a GEP has a wrapping 64-bit index.
-> ll_disjoint_bytes?(base, off, size, other, delta, width)
  return false if base != other || size > 8 || width > 8
  return false if off < -2147483648 || off > 2147483647 || delta < -2147483648 || delta > 2147483647
  off + size <= delta || delta + width <= off

# Retain a bounded number of memory facts across an ordinary scalar
# store. Large tables and unknown addresses fall back to invalidation.
-> ll_gvn_after_store(tbl, geps, store)
  return nil if tbl == nil || geps == nil || store.k1 != LLOP_VAL || tbl.size() > 12
  size = ll_simple_ty_size(store.ty)
  return nil if size > 8
  base = store.v1
  off = 0
  addr = geps[base]
  if addr != nil
    base = addr.v0
    off = addr.v1
  keys = tbl.keys()
  i = 0
  while i < keys.size()
    key = keys[i]
    # Reverse the (kind, id, type) key used by ll_pass_gvn.
    keep = false
    if ((key >> 9) & 3) == LLOP_VAL
      other = key >> 11
      delta = 0
      addr = geps[other]
      if addr != nil
        other = addr.v0
        delta = addr.v1
      keep = ll_disjoint_bytes?(base, off, size, other, delta, ll_simple_ty_size((key & 511) - 256))
    tbl.delete(key) if !keep
    i += 1
  tbl

-> ll_pass_gvn(fn_ir, across_edges = false, inl_ctx = nil)
  return nil if fn_ir == nil || fn_ir.blocks.size() == 0
  # A sole predecessor dominates its successor. Its final memory facts
  # are read-only here: sibling arms must never see each other's stores.
  # Invalidate the inherited facts on the first possible clobber.
  incoming = nil
  available = nil
  if across_edges && fn_ir.blocks.size() > 2
    incoming = ll_incoming_counts(fn_ir.blocks)
    available = Array.new(fn_ir.blocks.size(), nil)
  adds = across_edges ? Array.new(fn_ir.n_vals, nil) : nil
  entry_tbl = nil
  entry_more = nil
  subst = Array.new(fn_ir.n_vals, nil)
  changed = false

  bi = 0
  while bi < fn_ir.blocks.size()
    blk = fn_ir.blocks[bi]
    insts = blk.insts
    parent = available != nil ? available[bi] : nil
    inherited = parent != nil ? parent[2] : nil
    # Tables are created on first use and `kept` on the first removed instruction: most blocks need neither.
    local_tbl = nil
    local_more = nil
    mem_tbl = nil
    headers = nil
    addresses = nil
    geps = nil
    kept = nil
    ii = 0
    while ii < insts.size()
      ins = insts[ii]
      ins.resolve_ops(subst) if changed

      drop = false
      op = ins.op
      if adds != nil
        if op == :add && ins.ty == LLTY_I64 && ins.dst >= 0
          adds[ins.dst] = ins
        elsif op == :gep && ins.dst >= 0
          if ins.extra != nil
            addresses = {} if addresses == nil
            ins.resolve_step(subst) if changed
            if ll_number_address(ins, adds, addresses)
              subst[ins.dst] = [LLOP_VAL, ins.v0]
              drop = true
          if ins.extra == nil && ins.k0 == LLOP_VAL
            geps = {} if geps == nil
            geps[ins.dst] = ins
      if op == :call || op == :call_asm || op == :cmpxchg || op == :atomicrmw || op == :fence || (op == :intrinsic && !ll_is_pure_inst?(ins))
        if op != :call || inl_ctx == nil || (mem_tbl == nil && headers == nil && inherited == nil) || !inl_ctx.readonly_leaf?(ins)
          mem_tbl = nil
          headers = nil
          inherited = nil
      elsif (op == :load || op == :store) && ins.guarded_access?()
        mem_tbl = nil
        headers = nil
        inherited = nil
      elsif op == :store
        inherited = nil
        mem_tbl = geps == nil ? nil : ll_gvn_after_store(mem_tbl, geps, ins)
        # Element writes cannot change an array header. Unknown stores,
        # calls, atomic operations and barriers invalidate both tables.
        headers = nil if ins.pred != :array_data
        if ins.ty != LLTY_I128 && ins.ty != LLTY_V2I64 && (ins.k1 == LLOP_VAL || ins.k1 == LLOP_SYM)
          # `(k, id, ty)` packed one-to-one: k is VAL or SYM, ids are >= 0, and every type tag is in -256..255
          mkey = (((ins.v1 << 2) | ins.k1) << 9) | (ins.ty + 256)
          mem_tbl = {} if mem_tbl == nil
          mem_tbl[mkey] = [ins.k0, ins.v0]
      elsif op == :load && ins.dst >= 0 && ins.ty != LLTY_I128 && ins.ty != LLTY_V2I64 && (ins.k0 == LLOP_VAL || ins.k0 == LLOP_SYM)
        mkey = (((ins.v0 << 2) | ins.k0) << 9) | (ins.ty + 256)
        mhit = mem_tbl != nil ? mem_tbl[mkey] : nil
        mhit = inherited[mkey] if mhit == nil && inherited != nil
        if ins.pred == :array_header
          headers = {} if headers == nil
          mhit = headers[mkey] if mhit == nil
          headers[mkey] = [LLOP_VAL, ins.dst] if mhit == nil
        if mhit != nil
          subst[ins.dst] = mhit
          drop = true
        else
          mem_tbl = {} if mem_tbl == nil
          mem_tbl[mkey] = [LLOP_VAL, ins.dst]
      elsif !drop && ins.dst >= 0 && ll_gvn_keyable?(ins)
        k0 = ins.k0; v0 = ins.v0
        k1 = ins.k1; v1 = ins.v1
        if op == :gep
          ty = 0; ty2 = 0; pred = nil; k1 = 0; k2 = 0; v2 = 0
        else
          ty = ins.ty; ty2 = ins.ty2; pred = ins.pred; k2 = ins.k2; v2 = ins.v2
          # Canonicalize commutative ops
          if op == :add || op == :mul || op == :and || op == :or || op == :xor || op == :umulh
            if k0 > k1 || (k0 == k1 && v0 > v1)
              tk = k0; tv = v0; k0 = k1; v0 = v1; k1 = tk; v1 = tv
        h = (v0 & 0xFFFFF) ^ ((v1 & 0xFFFFF) << 13) ^ ((ty & 0xFF) << 26) ^ (k0 << 34) ^ (k1 << 36)
        dom_hit = -1
        if entry_tbl != nil
          dom_hit = ll_gvn_find(entry_tbl, entry_more, h, op, ty, ty2, pred, k0, v0, k1, v1, k2, v2)
        if dom_hit < 0 && parent != nil && parent[0] != nil
          dom_hit = ll_gvn_find(parent[0], parent[1], h, op, ty, ty2, pred, k0, v0, k1, v1, k2, v2)
        if dom_hit < 0 && local_tbl != nil
          dom_hit = ll_gvn_find(local_tbl, local_more, h, op, ty, ty2, pred, k0, v0, k1, v1, k2, v2)
        if dom_hit >= 0
          subst[ins.dst] = [LLOP_VAL, dom_hit]
          drop = true
        elsif bi == 0
          entry_tbl = {} if entry_tbl == nil
          if entry_tbl[h] == nil
            entry_tbl[h] = ins
          else
            entry_more = {} if entry_more == nil
            entry_more[h] = [] if entry_more[h] == nil
            entry_more[h].push(ins)
        else
          local_tbl = {} if local_tbl == nil
          if local_tbl[h] == nil
            local_tbl[h] = ins
          else
            local_more = {} if local_more == nil
            local_more[h] = [] if local_more[h] == nil
            local_more[h].push(ins)
      if drop
        changed = true
        kept = insts.copy(0, ii) if kept == nil
      elsif kept != nil
        kept.push(ins)
      ii += 1
    blk.insts = kept if kept != nil
    if available != nil && (local_tbl != nil || mem_tbl != nil)
      term = insts[insts.size() - 1]
      si = 0
      succ = term.succ_at(si)
      while succ >= 0
        if succ > bi && incoming[succ] == 1
          available[succ] = [local_tbl, local_more, mem_tbl]
        si += 1
        succ = term.succ_at(si)
    bi += 1

  ll_apply_subst_to_func(fn_ir, subst, true) if changed
  nil

# ---- Pass 5b: Escape Analysis & Scalar Replacement of Non-Escaping Recycled Objects ----

-> ll_pass_obj_sroa(fn_ir, mod_info)
  return nil if fn_ir == nil || mod_info == nil
  alloc_sid = mod_info.sym_to_id["w_object_recycle_or_new"]
  recyc_sid = mod_info.sym_to_id["w_object_recycle"]
  return nil if alloc_sid == nil

  obj_alloc_site = {}
  bi = 0
  while bi < fn_ir.blocks.size()
    blk = fn_ir.blocks[bi]
    ii = 0
    while ii < blk.insts.size()
      ins = blk.insts[ii]
      if ins.op == :call && ins.k0 == LLOP_SYM && ins.v0 == alloc_sid && ins.dst >= 0
        obj_alloc_site[ins.dst] = [bi, ii]
      ii += 1
    bi += 1
  return nil if obj_alloc_site.size() == 0

  # Map derived `raw = and obj, -16` (or copy/inttoptr) and `gep = gep raw, const_off`
  raw_to_obj = {}
  gep_to_field = {}
  escaped_obj = {}

  bi = 0
  while bi < fn_ir.blocks.size()
    blk = fn_ir.blocks[bi]
    ii = 0
    while ii < blk.insts.size()
      ins = blk.insts[ii]
      if ins.dst >= 0
        if ins.op == :and && ins.k0 == LLOP_VAL && obj_alloc_site[ins.v0] != nil && ins.k1 == LLOP_IMM && ins.v1 == -16
          raw_to_obj[ins.dst] = ins.v0
        elsif (ins.op == :copy || ins.op == :inttoptr || ins.op == :ptrtoint) && ins.k0 == LLOP_VAL && raw_to_obj[ins.v0] != nil
          raw_to_obj[ins.dst] = raw_to_obj[ins.v0]
        elsif ins.op == :gep && ins.extra == nil && ins.k0 == LLOP_VAL && raw_to_obj[ins.v0] != nil && ins.v1 >= 8 && (ins.v1 & 7) == 0
          gep_to_field[ins.dst] = [raw_to_obj[ins.v0], ins.v1]
      ii += 1
    bi += 1

  mark_esc_op = ->(k, v)
    if k == LLOP_VAL
      escaped_obj[v] = true if obj_alloc_site[v] != nil
      escaped_obj[raw_to_obj[v]] = true if raw_to_obj[v] != nil
      escaped_obj[gep_to_field[v][0]] = true if gep_to_field[v] != nil
    nil

  bi = 0
  while bi < fn_ir.blocks.size()
    blk = fn_ir.blocks[bi]
    blk.phis.each ->(ph)
      ph.extra.each ->(pr)
        mark_esc_op.call(pr[1], pr[2])
    ii = 0
    while ii < blk.insts.size()
      ins = blk.insts[ii]
      op = ins.op
      if raw_to_obj[ins.dst] != nil || gep_to_field[ins.dst] != nil
        nil
      elsif op == :load && ins.k0 == LLOP_VAL && gep_to_field[ins.v0] != nil
        escaped_obj[gep_to_field[ins.v0][0]] = true if ins.ty != LLTY_I64 || ins.guarded_access?()
      elsif op == :store && ins.k1 == LLOP_VAL && gep_to_field[ins.v1] != nil
        mark_esc_op.call(ins.k0, ins.v0)
        escaped_obj[gep_to_field[ins.v1][0]] = true if ins.ty != LLTY_I64 || ins.guarded_access?()
      elsif op == :call && ins.k0 == LLOP_SYM && recyc_sid != nil && ins.v0 == recyc_sid && ins.dst < 0 && ins.extra != nil && ins.extra.size() == 1 && ins.extra[0][1] == LLOP_VAL && obj_alloc_site[ins.extra[0][2]] != nil
        nil
      else
        mark_esc_op.call(ins.k0, ins.v0)
        mark_esc_op.call(ins.k1, ins.v1)
        mark_esc_op.call(ins.k2, ins.v2)
        if ins.extra != nil
          if op == :call || op == :intrinsic
            ins.extra.each ->(ca)
              mark_esc_op.call(ca[1], ca[2])
          elsif op == :call_asm
            ins.extra[1].each ->(ca)
              mark_esc_op.call(ca[1], ca[2])
          elsif op == :gep
            ins.extra.each ->(st)
              mark_esc_op.call(st[0], st[1])
      ii += 1
    bi += 1

  prom_objs = {}
  obj_alloc_site.keys.each ->(oid)
    prom_objs[oid] = {} if !escaped_obj[oid]
  return nil if prom_objs.size() == 0

  # Allocate stack `alloca i64` per accessed `(oid, off)` field
  entry_allocas = []
  gep_to_field.keys.each ->(gid)
    gf = gep_to_field[gid]
    fmap = prom_objs[gf[0]]
    if fmap != nil && fmap[gf[1]] == nil
      off_slot = ((fn_ir.alloca_bytes + 7) / 8) * 8
      fn_ir.alloca_bytes = off_slot + 8
      aid = fn_ir.alloc_anon_val(LLTY_PTR)
      ai_ins = LLInst.new(:alloca, aid, LLTY_PTR)
      ai_ins.v0 = off_slot
      ai_ins.v1 = 8
      entry_allocas.push(ai_ins)
      fmap[gf[1]] = aid

  if entry_allocas.size() > 0
    eb0 = fn_ir.blocks[0]
    eb0.insts = entry_allocas + eb0.insts

  bi = 0
  while bi < fn_ir.blocks.size()
    blk = fn_ir.blocks[bi]
    rebuilt = []
    ii = 0
    while ii < blk.insts.size()
      ins = blk.insts[ii]
      op = ins.op
      if op == :call && ins.k0 == LLOP_SYM && ins.v0 == alloc_sid && prom_objs[ins.dst] != nil
        fmap = prom_objs[ins.dst]
        fmap.keys.each ->(foff)
          zst = LLInst.new(:store, -1, LLTY_I64)
          zst.k0 = LLOP_IMM; zst.v0 = 0
          zst.k1 = LLOP_VAL; zst.v1 = fmap[foff]
          rebuilt.push(zst)
      elsif op == :call && ins.k0 == LLOP_SYM && recyc_sid != nil && ins.v0 == recyc_sid && ins.dst < 0 && ins.extra != nil && ins.extra.size() == 1 && ins.extra[0][1] == LLOP_VAL && prom_objs[ins.extra[0][2]] != nil
        nil
      elsif ins.dst >= 0 && ((raw_to_obj[ins.dst] != nil && prom_objs[raw_to_obj[ins.dst]] != nil) || (gep_to_field[ins.dst] != nil && prom_objs[gep_to_field[ins.dst][0]] != nil))
        nil
      elsif op == :load && ins.k0 == LLOP_VAL && gep_to_field[ins.v0] != nil && prom_objs[gep_to_field[ins.v0][0]] != nil
        gf = gep_to_field[ins.v0]
        ins.v0 = prom_objs[gf[0]][gf[1]]
        rebuilt.push(ins)
      elsif op == :store && ins.k1 == LLOP_VAL && gep_to_field[ins.v1] != nil && prom_objs[gep_to_field[ins.v1][0]] != nil
        gf = gep_to_field[ins.v1]
        ins.v1 = prom_objs[gf[0]][gf[1]]
        rebuilt.push(ins)
      else
        rebuilt.push(ins)
      ii += 1
    blk.insts = rebuilt
    bi += 1

  ll_pass_sroa(fn_ir)
  nil

# ---- Pass 6: Loop-Invariant Code Motion (LICM toDominating Entry) ----

# Is operand `(k, v)` loop-invariant for the loop `in_l`: an immediate, a non-TLS symbol, a parameter, or a value
# defined in a reachable block outside the loop (`def_blk`: defining block per value, -1 if none reachable; LICM
# keeps it current as it hoists).
-> ll_licm_op_inv?(k, v, def_blk, in_l, n_params, mod_info)
  if k == LLOP_SYM
    return false if mod_info != nil && mod_info.sym_kind[v] == LLSYM_TLS
    return true
  return true if k != LLOP_VAL
  return true if v < n_params
  return false if v >= def_blk.size()
  db = def_blk[v]
  db >= 0 && !in_l[db]

# Is `gep` a constant offset that `mem`, the instruction after it, can include? The backend does so if `mem` is the
# only user.
-> ll_included_address?(gep, mem)
  return false if gep.op != :gep || gep.k0 != LLOP_VAL || mem.v2 != 0 || mem.guarded_access?()
  offset = gep.v1
  if gep.extra != nil
    return false if gep.extra.size() != 1 || gep.extra[0][0] != LLOP_IMM
    offset += gep.extra[0][1] * gep.extra[0][2]
  size = ll_simple_ty_size(mem.ty)
  return false if size > 8 || offset < 0 || offset > 4095 * size || offset % size != 0
  return mem.k0 == LLOP_VAL && mem.v0 == gep.dst if mem.op == :load
  mem.op == :store && mem.k1 == LLOP_VAL && mem.v1 == gep.dst && !(mem.k0 == LLOP_VAL && mem.v0 == gep.dst)

-> ll_licm_operands_inv?(ins, def_blk, in_l, n_params, mod_info)
  return false if !ll_licm_op_inv?(ins.k0, ins.v0, def_blk, in_l, n_params, mod_info)
  return false if !ll_licm_op_inv?(ins.k1, ins.v1, def_blk, in_l, n_params, mod_info)
  return false if !ll_licm_op_inv?(ins.k2, ins.v2, def_blk, in_l, n_params, mod_info)
  if ins.op == :gep && ins.extra != nil
    ai = 0
    while ai < ins.extra.size()
      return false if !ll_licm_op_inv?(ins.extra[ai][0], ins.extra[ai][1], def_blk, in_l, n_params, mod_info)
      ai += 1
  elsif ins.extra != nil
    return false
  true

# In a loop, test an available scalar before loading two more fields
# just to compare them. Both guards must fail to the same block. Keep
# the edges intact and sink only a private chain of ordinary reads.
-> ll_sink_guard_loads(fn_ir, head, preds, uses)
  ops = head.insts
  n = ops.size()
  return uses if n < 5
  br = ops[n - 1]
  # Inlined predicates can still have a dead widened copy before DCE.
  pos = n - 2
  pos -= 1 if ops[pos].op == :zext
  cmp = ops[pos]
  return uses if br.op != :cond_br || cmp.op != :icmp || br.k0 != LLOP_VAL || br.v0 != cmp.dst
  return uses if cmp.k0 != LLOP_VAL || cmp.k1 != LLOP_VAL || br.v1 == br.v2 || br.v1 == head.id
  next_block = fn_ir.blocks[br.v1]
  return uses if next_block.insts.size() != 2 || preds[br.v1].size() != 1 || !next_block.phis.empty?()
  test = next_block.insts[0]
  tail = next_block.insts[1]
  return uses if tail.op != :cond_br || tail.v2 != br.v2 || tail.v1 == tail.v2 || !fn_ir.blocks[br.v2].phis.empty?()
  return uses if test.op != :icmp || test.k0 != LLOP_VAL || test.k1 != LLOP_IMM || test.v1 != 0
  return uses if tail.k0 != LLOP_VAL || tail.v0 != test.dst || (test.pred != :ne && test.pred != :eq)

  # Each comparison operand must be its own load, optionally preceded
  # by its address calculation. Do not move atomic or volatile reads.
  start = pos
  side = 2
  while side > 0
    side -= 1
    id = side == 1 ? cmp.v1 : cmp.v0
    return uses if start < 2
    load = ops[start - 1]
    return uses if load.op != :load || load.dst != id || load.guarded_access?()
    start -= 1
    addr = ops[start - 1]
    if addr.op == :gep && load.k0 == LLOP_VAL && load.v0 == addr.dst
      start -= 1
  return uses if start == 0 || ops[start - 1].dst != test.v0
  uses = ll_count_uses(fn_ir) if uses == nil
  return uses if uses[test.dst] != 1
  if pos == n - 2
    return uses if uses[cmp.dst] != 1
  else
    copy = ops[n - 2]
    return uses if copy.k0 != LLOP_VAL || copy.v0 != cmp.dst || uses[copy.dst] != 0 || uses[cmp.dst] != 2
  i = start
  while i < pos
    return uses if uses[ops[i].dst] != 1
    i += 1
  br.v0 = test.dst
  tail.v0 = cmp.dst
  head.insts = ops.slice(0, start) + [test, br]
  next_block.insts = ops.slice(start, n - 1 - start) + [tail]
  uses

# An invariant address alone says nothing about the contents. Look at
# every loop member, including the paths back through nested loops.
# A call may reach an array through an alias or a global, even without
# an explicit array argument. Bound the work for each candidate load.
-> ll_loop_stores(blocks, members)
  stores = []
  mi = 0
  while mi < members.size()
    insts = blocks[members[mi]].insts
    mi += 1
    ii = 0
    while ii < insts.size()
      ins = insts[ii]
      ii += 1
      op = ins.op
      return nil if op == :call || op == :call_asm || op == :cmpxchg || op == :atomicrmw || op == :fence
      return nil if op == :intrinsic && !ll_is_pure_inst?(ins)
      return nil if (op == :load || op == :store) && ins.guarded_access?()
      if op == :store
        return nil if stores.size() >= 12
        stores.push(ins)
  stores

# Reuse GVN's two disjointness proofs. Distinct pointer values alone
# don't establish that the byte ranges are separate.
-> ll_loop_load_stable?(load, stores, geps)
  return false if stores == nil
  return true if stores.size() == 0
  addr = geps[load.v0]
  base = addr == nil ? load.v0 : addr.v0
  off = addr == nil ? 0 : addr.v1
  size = ll_simple_ty_size(load.ty)
  i = 0
  while i < stores.size()
    st = stores[i]
    i += 1
    next if load.pred == :array_header && st.pred == :array_data
    return false if st.k1 != LLOP_VAL
    other = geps[st.v1]
    root = other == nil ? st.v1 : other.v0
    delta = other == nil ? 0 : other.v1
    return false if !ll_disjoint_bytes?(base, off, size, root, delta, ll_simple_ty_size(st.ty))
  true

# Put an empty block on the arm of `from`'s conditional branch that leads to `to`, and return it.
-> ll_split_edge(fn_ir, from, to)
  mid = fn_ir.alloc_anon_block()
  go = LLInst.new(:br, -1, LLTY_VOID)
  go.v0 = to
  fn_ir.blocks[mid].insts = [go]
  insts = fn_ir.blocks[from].insts
  term = insts[insts.size() - 1]
  term.v1 = mid if term.v1 == to
  term.v2 = mid if term.v2 == to
  fn_ir.blocks[to].phis.each ->(ph)
    ph.extra.each ->(edge)
      edge[0] = mid if edge[0] == from
  mid

# Same SSA address, or the same field of the same untagged array handle.
# LICM may have collected two independent mask/GEP chains in the preheader.
-> ll_same_header_field?(a, b, geps, masks)
  return false if a.ty != b.ty
  return true if a.v0 == b.v0
  x = geps[a.v0]; y = geps[b.v0]
  return false if x == nil || y == nil || x.v1 != y.v1
  return true if x.v0 == y.v0
  l = masks[x.v0]; r = masks[y.v0]
  l != nil && r != nil && l.v0 == r.v0 && l.v1 == r.v1 && l.ty == r.ty

# Fold data[start + i] to biased_data[i]. Both parts are invariant
# header reads, including the signed i32 start of a sliced array. Only
# reassociate full-width adds, preserving truncation and index wrap.
-> ll_bias_array_bases(fn_ir, members, join, loads)
  fields = {}
  loads.each ->(load)
    fields[load.dst] = load.ty
  bases = {}
  members.each ->(idx)
    offsets = {}
    sums = {}
    fn_ir.blocks[idx].insts.each ->(op)
      if op.op == :sext && op.k0 == LLOP_VAL && fields[op.v0] == LLTY_I32 && fn_ir.val_tys[op.dst] == LLTY_I64
        offsets[op.dst] = op
      if op.op == :add && op.ty == LLTY_I64 && op.k0 == LLOP_VAL && op.k1 == LLOP_VAL
        sums[op.dst] = op
      next if op.op != :gep || op.k0 != LLOP_VAL || fields[op.v0] != LLTY_PTR || op.extra == nil || op.extra.size() != 1
      step = op.extra[0]
      next if step[0] != LLOP_VAL
      sum = sums[step[1]]
      next if sum == nil
      off = offsets[sum.v0]
      index = sum.v1
      if off == nil
        off = offsets[sum.v1]
        index = sum.v0
      next if off == nil
      key = "[op.v0]/[off.v0]/[step[2]]"
      base = bases[key]
      if base == nil
        ext = off.clone()
        ext.dst = fn_ir.alloc_anon_val(LLTY_I64)
        join.insts.push(ext)
        addr = LLInst.new(:gep, fn_ir.alloc_anon_val(LLTY_PTR), LLTY_PTR)
        addr.k0 = LLOP_VAL; addr.v0 = op.v0
        addr.extra = [[LLOP_VAL, ext.dst, step[2]]]
        join.insts.push(addr)
        base = addr.dst
        bases[key] = base
      op.v0 = base
      step[1] = index
  nil

# Duplicate only the entry comparison. The old header still owns all
# loop-carried values, exits and backedges. A skipped loop bypasses the
# loads, and the join's dummy operands are dead on that path since the
# header repeats exactly the same comparison. No speculative dereference.
-> ll_guard_array_reads(fn_ir, head, pre, members, in_l, def_blk, geps)
  # The guard replaces a jump into the header. A conditional predecessor
  # still has another exit and must keep its original terminator.
  entry = pre.insts.last()
  return false if entry.op != :br || entry.v0 != head.id
  return false if head.insts.size() != 2 || head.phis.empty?() || fn_ir.has_returns_twice
  test = head.insts[0]; branch = head.insts[1]
  return false if test.op != :icmp || test.ty != LLTY_I64 || branch.op != :cond_br || branch.k0 != LLOP_VAL || branch.v0 != test.dst
  return false if !in_l[branch.v1] || in_l[branch.v2] || branch.v1 == head.id
  body = fn_ir.blocks[branch.v1]
  # Leave short unit-stride loops intact for the load/store vectorizer,
  # which already performs its own guarded setup.
  if members.size() == 2 && body.insts.size() >= 2
    step = body.insts[body.insts.size() - 2]
    return false if step.op == :add && step.k0 == LLOP_VAL && step.v0 == test.v0 && step.k1 == LLOP_IMM && step.v1 == 1
  loads = []
  i = 0
  while i < body.insts.size()
    ins = body.insts[i]
    i += 1
    if ins.op == :load && ins.pred == :array_header && ins.k0 == LLOP_VAL && !ins.guarded_access?() && (ins.ty == LLTY_I32 || ins.ty == LLTY_PTR || ins.ty == LLTY_I64)
      if ll_licm_operands_inv?(ins, def_blk, in_l, fn_ir.n_params, nil)
        loads.push(ins)
    # Only the straight-line prefix of the taken successor is mandatory.
    # Calls, ordered accesses and possible clobbers anywhere in the loop
    # are checked below, including all nested paths.
    break if ins.op == :store || (ins.op == :load && ins.pred != :array_header)
  return false if loads.empty?() || loads.size() > 8
  stores = ll_loop_stores(fn_ir.blocks, members)
  return false if stores == nil
  i = 0
  while i < loads.size()
    return false if !ll_loop_load_stable?(loads[i], stores, geps)
    i += 1

  initial = {}
  i = 0
  while i < head.phis.size()
    ph = head.phis[i]
    j = 0
    while j < ph.extra.size()
      pair = ph.extra[j]
      if pair[0] == pre.id
        return false if pair[1] != LLOP_VAL && pair[1] != LLOP_IMM
        initial[ph.dst] = [pair[1], pair[2]]
      j += 1
    return false if initial[ph.dst] == nil
    i += 1
  cmp = test.clone()
  cmp.resolve_ops(initial)
  return false if !ll_licm_operands_inv?(cmp, def_blk, in_l, fn_ir.n_params, nil)
  cmp.dst = fn_ir.alloc_anon_val(LLTY_I1)
  setup = fn_ir.blocks[fn_ir.alloc_anon_block()]
  join = fn_ir.blocks[fn_ir.alloc_anon_block()]
  guard = branch.clone()
  guard.v0 = cmp.dst; guard.v1 = setup.id; guard.v2 = join.id
  join.insts.push(pre.insts.pop())
  pre.insts.push(cmp)
  pre.insts.push(guard)
  ll_repair_split_succ_phis(fn_ir, join, pre.id, join.id)

  masks = {}
  pre.insts.each ->(op)
    if op.op == :and && op.k0 == LLOP_VAL && op.k1 == LLOP_IMM
      masks[op.dst] = op
  # A matching read in a nested loop is covered by the outer guard
  # too. Reuse its SSA value only after proving stability over the
  # entire outer loop, never from a conditionally executed inner arm.
  replace = {}
  members.each ->(idx)
    block = fn_ir.blocks[idx]
    kept = []
    block.insts.each ->(op)
      drop = false
      if op.op == :load && op.pred == :array_header && op.k0 == LLOP_VAL
        j = 0
        while j < loads.size()
          original = loads[j]
          if ll_same_header_field?(op, original, geps, masks)
            replace[op.dst] = [LLOP_VAL, original.dst] if op.dst != original.dst
            drop = true
            break
          j += 1
      kept.push(op) if !drop
    block.insts = kept
  ll_apply_subst_to_func(fn_ir, replace) if !replace.empty?()
  tail = join.insts.pop()
  ll_bias_array_bases(fn_ir, members, join, loads)
  join.insts.push(tail)
  loads.each ->(load)
    val = load.dst
    load.dst = fn_ir.alloc_anon_val(load.ty)
    setup.insts.push(load)
    ph = LLInst.new(:phi, val, load.ty)
    ph.extra = [[pre.id, LLOP_IMM, 0], [setup.id, LLOP_VAL, load.dst]]
    join.phis.push(ph)
  jump = LLInst.new(:br, -1, LLTY_VOID)
  jump.v0 = join.id
  setup.insts.push(jump)
  true

-> ll_pass_licm(fn_ir, mod_info = nil, all_reachable = false)
  return nil if fn_ir == nil || fn_ir.blocks.size() <= 1
  nb = fn_ir.blocks.size()

  # Jump threading has already pruned unreachable blocks in the
  # normal pipeline. Standalone LICM still checks reachability.
  reach = all_reachable ? nil : ll_reachable_blocks(fn_ir.blocks)[0]
  back_edges = {}
  preds = ll_live_predecessors(fn_ir.blocks, reach, back_edges)
  # A loop's header has a predecessor outside the loop too.
  back_edges.keys.each ->(h)
    back_edges.delete(h) if preds[h].size() < 2
  return nil if back_edges.size() == 0

  # Collect natural loop sets via reverse BFS from each header's back-edges, sort smallest-first (innermost first!)
  # An edge back in block order need not be a loop's: inlining numbers its blocks last, so the way into a loop can
  # come from a higher number. Only a block that `hdr` dominates is a latch; the others are plain predecessors.
  # With one candidate per header, and few headers, the reverse walk finds that out without the dominator tree:
  # it reaches block 0 if there is a way around `hdr`.
  several = back_edges.size() > 3
  back_edges.keys.each ->(h)
    several = true if back_edges[h].size() > 1
  if several
    dom_iv = ll_dom_tree_intervals(fn_ir, preds, true)
    return nil if dom_iv == nil
    dtin = dom_iv[0]
    dtout = dom_iv[1]
  loops = []
  in_l = Array.new(nb, false)
  hdrs = back_edges.keys
  hdi = 0
  while hdi < hdrs.size()
    hdr = hdrs[hdi]
    hdi += 1
    latches = back_edges[hdr]
    if several
      real = []
      li0 = 0
      while li0 < latches.size()
        lt = latches[li0]
        real.push(lt) if lt == hdr || (dtin[hdr] <= dtin[lt] && dtout[lt] <= dtout[hdr])
        li0 += 1
      next if real.empty?()
      latches = real
    in_l[hdr] = true
    lcnt = 1
    lwl = []
    li0 = 0
    while li0 < latches.size()
      lt = latches[li0]
      if !in_l[lt]
        in_l[lt] = true; lcnt += 1; lwl.push(lt)
      li0 += 1
    lwi = 0
    bad_loop = false
    while lwi < lwl.size()
      cur_b = lwl[lwi]
      lwi += 1
      ps = preds[cur_b]
      pi0 = 0
      while pi0 < ps.size()
        pb = ps[pi0]
        if pb == 0
          bad_loop = true
          break
        if !in_l[pb]
          in_l[pb] = true; lcnt += 1; lwl.push(pb)
        pi0 += 1
      break if bad_loop
    # The reverse walk closed every member except the header over its
    # predecessors. Reaching entry would already have rejected the loop.
    # Store only the members and reuse a single membership bitmap.
    # Check for a unique way in, by a jump or an arm of a branch, while
    # the set is live. Only eligible loops need sorting or a definition scan.
    pre = -1
    h_ps = preds[hdr]
    pi0 = 0
    while pi0 < h_ps.size() && !bad_loop
      pb = h_ps[pi0]
      if !in_l[pb]
        bad_loop = pre >= 0
        pre = pb
      pi0 += 1
    lwl.push(hdr)
    mi = 0
    while mi < lwl.size()
      in_l[lwl[mi]] = false
      mi += 1
    next if bad_loop || pre < 0
    pins = fn_ir.blocks[pre].insts
    term = pins[pins.size() - 1]
    loops.push([lcnt, hdr, lwl.sort(), pre]) if term.op == :br || (term.op == :cond_br && term.v1 != term.v2)

  # Inlining often introduces backward edges without a natural loop.
  # Avoid scanning every definition in that case.
  return nil if loops.size() == 0

  # Reorder before recording definitions. The control flow and
  # operand use counts stay the same, even for nested loops.
  guard_uses = nil
  loops.each ->(loop_info)
    loop_info[2].each ->(member)
      head = fn_ir.blocks[member]
      guard_uses = ll_sink_guard_loads(fn_ir, head, preds, guard_uses)

  # Hoisting updates the defining block. Constant byte offsets remain
  # valid when their address calculation moves into the preheader.
  def_blk = Array.new(fn_ir.n_vals, -1)
  geps = {}
  bi = 0
  while bi < nb
    if reach == nil || reach[bi]
      b = fn_ir.blocks[bi]
      pi = 0
      while pi < b.phis.size()
        ph = b.phis[pi]
        def_blk[ph.dst] = bi if ph.dst >= 0
        pi += 1
      ii = 0
      while ii < b.insts.size()
        dins = b.insts[ii]
        if dins.dst >= 0
          def_blk[dins.dst] = bi
          if dins.op == :gep && dins.extra == nil && dins.k0 == LLOP_VAL
            geps[dins.dst] = dins
          has_arrays = true if dins.pred == :array_header
        ii += 1
    bi += 1

  # Sort loops ascending by size (`lcnt`) so innermost loops hoist first
  li_s = 0
  while li_s < loops.size()
    lj_s = li_s + 1
    while lj_s < loops.size()
      if loops[lj_s][0] < loops[li_s][0]
        tl = loops[li_s]; loops[li_s] = loops[lj_s]; loops[lj_s] = tl
      lj_s += 1
    li_s += 1

  uses = nil
  arrays = has_arrays ? LLArrayHeaders.new(fn_ir, mod_info, preds, def_blk) : nil
  members = []
  li = 0
  while li < loops.size()
    hdr = loops[li][1]
    members.each ->(member)
      in_l[member] = false
    members = loops[li][2]
    members.each ->(member)
      in_l[member] = true
    from = loops[li][3]
    li += 1
    from_insts = fn_ir.blocks[from].insts
    on_arm = from_insts[from_insts.size() - 1].op == :cond_br
    # On an arm of a branch the moved instructions need a block of their own. It gets the next number, but is only
    # made once there is something to put in it.
    pre = on_arm ? fn_ir.blocks.size() : from
    in_l.push(false) if pre == in_l.size()

    n_params = fn_ir.n_params
    scanned = false
    stores = nil
    hoisted = []
    # Run 2 passes over loop blocks in case an inner-inline block precedes a def block in index order
    lpass = 0
    while lpass < 2
      lpass += 1
      any_h = false
      mi = 0
      while mi < members.size()
        lb = members[mi]
        mi += 1
        lblk = fn_ir.blocks[lb]
        kept = nil
        lii = 0
        while lii < lblk.insts.size()
          ins = lblk.insts[lii]
          op = ins.op
          safe_op = (op == :gep || op == :icmp || op == :select || op == :add || op == :sub || op == :mul || op == :and || op == :or || op == :xor || op == :shl || op == :lshr || op == :ashr || op == :zext || op == :sext || op == :trunc) && ins.ty != LLTY_I128 && ins.ty != LLTY_V2I64
          # Reinterpreting a scalar payload does not round, trap or read memory.
          if op == :bitcast && (ins.ty == LLTY_F64 || ins.ty == LLTY_F32)
            safe_op = true
          # Entering the preheader guarantees execution of the header.
          # A load in a conditional body could fault on a zero-trip loop,
          # unless it is of an array header that is readable anyway.
          candidate = op == :load && (lb == hdr || ins.pred == :array_header) && ins.k0 == LLOP_VAL && !ins.guarded_access?() && ll_simple_ty_size(ins.ty) <= 8
          # An address that the next load or store includes costs nothing where it is, but a register outside the
          # loop. It only goes along with a load that moves.
          near = nil
          # The guarded pass below needs the address of a conditional
          # header read outside the loop, even when its load must wait.
          if op == :gep && lii + 1 < lblk.insts.size() && lblk.insts[lii + 1].pred != :array_header && ll_included_address?(ins, lblk.insts[lii + 1])
            uses = ll_count_uses(fn_ir) if uses == nil
            # One that went along with a load before is newer than the counts, and has that one use.
            safe_op = false if ins.dst >= uses.size() || uses[ins.dst] == 1
          elsif candidate && lii > 0 && in_l[def_blk[ins.v0]] && ll_included_address?(lblk.insts[lii - 1], ins)
            near = lblk.insts[lii - 1]
          move = ins.dst >= 0 && (safe_op || candidate) && ll_licm_operands_inv?(near == nil ? ins : near, def_blk, in_l, n_params, mod_info)
          if move && candidate
            if !scanned
              stores = ll_loop_stores(fn_ir.blocks, members)
              scanned = true
            move = ll_loop_load_stable?(ins, stores, geps) && (lb == hdr || arrays.readable_after?(ins, from))
          if move && near != nil
            own = near.clone()
            own.dst = fn_ir.alloc_anon_val(LLTY_PTR)
            geps[own.dst] = own if own.extra == nil
            arrays.define(own) if arrays != nil
            def_blk.push(pre)
            hoisted.push(own)
            ins.v0 = own.dst
          if move
            def_blk[ins.dst] = pre
            # On an arm, only what follows the arm knows that the header was readable.
            arrays.read(ins, on_arm ? hdr : from) if ins.pred == :array_header
            if kept == nil
              kept = []
              ki = 0
              while ki < lii
                kept.push(lblk.insts[ki])
                ki += 1
            hoisted.push(ins)
            any_h = true
          elsif kept != nil
            kept.push(ins)
          lii += 1
        lblk.insts = kept if kept != nil
      break if !any_h

    arrays.fold_starts(members, in_l, pre, hoisted) if arrays != nil
    if hoisted.size() > 0
      if on_arm
        ll_split_edge(fn_ir, from, hdr)
        loops[li - 1][3] = pre
        # `arrays` may need the dominator tree later.
        preds.push([from])
        preds[hdr] = preds[hdr].map -> (b) (b == from ? pre : b)
        # The new block belongs to every loop around this one.
        lo = li
        while lo < loops.size()
          loops[lo][2].push(pre) if loops[lo][2].include?(hdr)
          lo += 1
      pre_blk = fn_ir.blocks[pre]
      pre_term = pre_blk.insts[pre_blk.insts.size() - 1]
      new_p = []
      pii = 0
      while pii < pre_blk.insts.size() - 1
        new_p.push(pre_blk.insts[pii])
        pii += 1
      hii = 0
      while hii < hoisted.size()
        new_p.push(hoisted[hii])
        hii += 1
      new_p.push(pre_term)
      pre_blk.insts = new_p
  # Consider outer loops first, after unguarded invariant addresses
  # have reached their final preheaders. Do not split an enclosing
  # loop while its members and definition map are still being walked.
  li = loops.size()
  while li > 0
    li -= 1
    info = loops[li]
    members.each ->(member)
      in_l[member] = false
    members = info[2]
    members.each ->(member)
      in_l[member] = true
    ll_guard_array_reads(fn_ir, fn_ir.blocks[info[1]], fn_ir.blocks[info[3]], members, in_l, def_blk, geps)
  nil

# ---- Pass 7: Strength Reduction & Granlund-Montgomery Constant Division (`:umulh`) ----

-> ll_is_pow2_pos?(v)
  v > 0 && (v & (v - 1)) == 0

-> ll_ctz_pow2(v)
  sh = 0
  x = v
  while x > 1
    x = x >> 1
    sh += 1
  sh

# On the one incoming edge proving divisibility, a signed power-of-two
# quotient is an arithmetic shift even for negative dividends.
-> ll_shift_exact_quotient(blk, id, divisor)
  blk.insts.each ->(div)
    if div.op == :sdiv && div.ty == LLTY_I64 && div.k0 == LLOP_VAL && div.v0 == id && div.k1 == LLOP_IMM && div.v1 == divisor
      div.op = :ashr
      div.v1 = ll_ctz_pow2(divisor)
  nil

-> ll_pass_strength_reduce(fn_ir, opt_cfg)
  return nil if fn_ir == nil
  do_magic_div = opt_cfg == nil || opt_cfg.opt_level >= 2
  uses = nil
  incoming = nil

  bi = 0
  while bi < fn_ir.blocks.size()
    blk = fn_ir.blocks[bi]
    # Shifts, masks and doubling rewrite the original instruction.
    # Copy a prefix only if a division changes the instruction list.
    rebuilt = nil
    ii = 0
    while ii < blk.insts.size()
      ins = blk.insts[ii]
      op = ins.op
      ty = ins.ty
      replaced = false

      # A floating-point double can use one add with identical rounding.
      # LL float literals are represented as binary64 bits even for f32.
      if (ty == LLTY_F64 || ty == LLTY_F32) && op == :fmul
        if ins.k1 == LLOP_IMM && ins.v1 == 0x4000000000000000 && ins.k0 == LLOP_VAL
          ins.op = :fadd
          ins.k1 = LLOP_VAL; ins.v1 = ins.v0
        elsif ins.k0 == LLOP_IMM && ins.v0 == 0x4000000000000000 && ins.k1 == LLOP_VAL
          ins.op = :fadd
          ins.k0 = LLOP_VAL; ins.v0 = ins.v1
      elsif (ty == LLTY_I64 || ty == LLTY_I32) && op == :mul
        if ins.k1 == LLOP_IMM && ins.v1 > 1 && ll_is_pow2_pos?(ins.v1)
          ins.op = :shl
          ins.v1 = ll_ctz_pow2(ins.v1)
        elsif ins.k0 == LLOP_IMM && ins.v0 > 1 && ll_is_pow2_pos?(ins.v0)
          sh = ll_ctz_pow2(ins.v0)
          ins.op = :shl
          ins.k0 = ins.k1; ins.v0 = ins.v1
          ins.k1 = LLOP_IMM; ins.v1 = sh
      elsif op == :srem && ty == LLTY_I64 && ins.k0 == LLOP_VAL && ins.k1 == LLOP_IMM && ins.v1 > 1 && ll_is_pow2_pos?(ins.v1) && ii + 1 < blk.insts.size()
        # A negative dividend gives a signed remainder, but a zero
        # remainder is equivalent to a zero low-bit mask for either sign.
        cmp = blk.insts[ii + 1]
        if cmp.op == :icmp && (cmp.pred == :eq || cmp.pred == :ne) && cmp.k0 == LLOP_VAL && cmp.v0 == ins.dst && cmp.k1 == LLOP_IMM && cmp.v1 == 0
          uses = ll_count_uses(fn_ir) if uses == nil
          if uses[ins.dst] == 1
            divisor = ins.v1
            ins.op = :and
            ins.v1 = divisor - 1
            br = blk.insts[blk.insts.size() - 1]
            if br.op == :cond_br && br.k0 == LLOP_VAL && br.v0 == cmp.dst
              exact = cmp.pred == :eq ? br.v1 : br.v2
              incoming = ll_incoming_counts(fn_ir.blocks) if incoming == nil
              if incoming[exact] == 1 && exact != 0
                ll_shift_exact_quotient(fn_ir.blocks[exact], ins.v0, divisor)
      elsif ty == LLTY_I64 && (op == :udiv || op == :urem) && ins.k1 == LLOP_IMM && ins.v1 != 0
        is_rem = (op == :urem)
        d_raw = ins.v1
        if d_raw == 1
          rebuilt = blk.insts.copy(0, ii) if rebuilt == nil
          if is_rem
            rebuilt.push(ll_make_copy_inst(ins.dst, LLTY_I64, LLOP_IMM, 0))
          else
            rebuilt.push(ll_make_copy_inst(ins.dst, LLTY_I64, ins.k0, ins.v0))
          replaced = true
        elsif d_raw > 1 && ll_is_pow2_pos?(d_raw)
          if is_rem
            ins.op = :and
            ins.v1 = d_raw - 1
          else
            ins.op = :lshr
            ins.v1 = ll_ctz_pow2(d_raw)
        elsif do_magic_div
          mg = cinder_udiv_magic_u64(d_raw)
          if mg != nil
            rebuilt = blk.insts.copy(0, ii) if rebuilt == nil
            q_id = is_rem ? fn_ir.alloc_anon_val(LLTY_I64) : ins.dst
            if mg[0] == :shr
              sh_i = LLInst.new(:lshr, q_id, LLTY_I64)
              sh_i.k0 = ins.k0; sh_i.v0 = ins.v0
              sh_i.k1 = LLOP_IMM; sh_i.v1 = mg[2]
              rebuilt.push(sh_i)
            elsif mg[0] == :mulhi_shr
              if mg[2] == 0
                mh_i = LLInst.new(:umulh, q_id, LLTY_I64)
                mh_i.k0 = ins.k0; mh_i.v0 = ins.v0
                mh_i.k1 = LLOP_IMM; mh_i.v1 = mg[1]
                rebuilt.push(mh_i)
              else
                mh_id = fn_ir.alloc_anon_val(LLTY_I64)
                mh_i = LLInst.new(:umulh, mh_id, LLTY_I64)
                mh_i.k0 = ins.k0; mh_i.v0 = ins.v0
                mh_i.k1 = LLOP_IMM; mh_i.v1 = mg[1]
                rebuilt.push(mh_i)
                sh_i = LLInst.new(:lshr, q_id, LLTY_I64)
                sh_i.k0 = LLOP_VAL; sh_i.v0 = mh_id
                sh_i.k1 = LLOP_IMM; sh_i.v1 = mg[2]
                rebuilt.push(sh_i)
            else
              # `:mulhi_add_shr`: `t1 = umulh(x, m); q = (t1 + ((x - t1) >>u 1)) >>u sh2`
              t1_id = fn_ir.alloc_anon_val(LLTY_I64)
              mh_i = LLInst.new(:umulh, t1_id, LLTY_I64)
              mh_i.k0 = ins.k0; mh_i.v0 = ins.v0
              mh_i.k1 = LLOP_IMM; mh_i.v1 = mg[1]
              rebuilt.push(mh_i)
              d_id = fn_ir.alloc_anon_val(LLTY_I64)
              sb_i = LLInst.new(:sub, d_id, LLTY_I64)
              sb_i.k0 = ins.k0; sb_i.v0 = ins.v0
              sb_i.k1 = LLOP_VAL; sb_i.v1 = t1_id
              rebuilt.push(sb_i)
              h_id = fn_ir.alloc_anon_val(LLTY_I64)
              ls1 = LLInst.new(:lshr, h_id, LLTY_I64)
              ls1.k0 = LLOP_VAL; ls1.v0 = d_id
              ls1.k1 = LLOP_IMM; ls1.v1 = 1
              rebuilt.push(ls1)
              if mg[3] == 0
                ad_i = LLInst.new(:add, q_id, LLTY_I64)
                ad_i.k0 = LLOP_VAL; ad_i.v0 = t1_id
                ad_i.k1 = LLOP_VAL; ad_i.v1 = h_id
                rebuilt.push(ad_i)
              else
                s_id = fn_ir.alloc_anon_val(LLTY_I64)
                ad_i = LLInst.new(:add, s_id, LLTY_I64)
                ad_i.k0 = LLOP_VAL; ad_i.v0 = t1_id
                ad_i.k1 = LLOP_VAL; ad_i.v1 = h_id
                rebuilt.push(ad_i)
                ls2 = LLInst.new(:lshr, q_id, LLTY_I64)
                ls2.k0 = LLOP_VAL; ls2.v0 = s_id
                ls2.k1 = LLOP_IMM; ls2.v1 = mg[3]
                rebuilt.push(ls2)
            if is_rem
              p_id = fn_ir.alloc_anon_val(LLTY_I64)
              ml_i = LLInst.new(:mul, p_id, LLTY_I64)
              ml_i.k0 = LLOP_VAL; ml_i.v0 = q_id
              ml_i.k1 = LLOP_IMM; ml_i.v1 = d_raw
              rebuilt.push(ml_i)
              rm_i = LLInst.new(:sub, ins.dst, LLTY_I64)
              rm_i.k0 = ins.k0; rm_i.v0 = ins.v0
              rm_i.k1 = LLOP_VAL; rm_i.v1 = p_id
              rebuilt.push(rm_i)
            replaced = true

      rebuilt.push(ins) if rebuilt != nil && !replaced
      ii += 1
    blk.insts = rebuilt if rebuilt != nil
    bi += 1
  nil

# ---- Pass 8: Dead Pure SSA & Dead PHI Elimination (DCE) ----

-> ll_dec_inst_uses(ins, uses)
  uses[ins.v0] = uses[ins.v0] - 1 if ins.k0 == LLOP_VAL
  uses[ins.v1] = uses[ins.v1] - 1 if ins.k1 == LLOP_VAL
  uses[ins.v2] = uses[ins.v2] - 1 if ins.k2 == LLOP_VAL
  if ins.extra != nil
    op = ins.op
    if op == :intrinsic
      ai = 0
      while ai < ins.extra.size()
        ca = ins.extra[ai]
        uses[ca[2]] = uses[ca[2]] - 1 if ca[1] == LLOP_VAL
        ai += 1
    elsif op == :gep
      ai = 0
      while ai < ins.extra.size()
        st = ins.extra[ai]
        uses[st[1]] = uses[st[1]] - 1 if st[0] == LLOP_VAL
        ai += 1
  nil

-> ll_pass_dce(fn_ir)
  return nil if fn_ir == nil
  uses = ll_count_uses(fn_ir)
  changed = true
  rounds = 0
  while changed && rounds < 6
    changed = false
    rounds += 1
    bi = fn_ir.blocks.size() - 1
    while bi >= 0
      blk = fn_ir.blocks[bi]
      # Blocks are rebuilt only when something in them dies (most rounds remove nothing).
      insts = blk.insts
      dropped = nil   # indices removed, in descending order
      ii = insts.size() - 1
      while ii >= 0
        ins = insts[ii]
        if ins.dead_pure?(uses)
          ll_dec_inst_uses(ins, uses)
          changed = true
          dropped = [] if dropped == nil
          dropped.push(ii)
        ii -= 1
      if dropped != nil
        fwd = []
        di = dropped.size() - 1
        ii = 0
        while ii < insts.size()
          if di >= 0 && dropped[di] == ii
            di -= 1
          else
            fwd.push(insts[ii])
          ii += 1
        blk.insts = fwd

      phs = blk.phis
      if phs.size() > 0
        kept_p = nil
        pi = 0
        while pi < phs.size()
          ph = phs[pi]
          if ph.dst >= 0 && uses[ph.dst] <= 0
            j = 0
            while j < ph.extra.size()
              pr = ph.extra[j]
              uses[pr[2]] = uses[pr[2]] - 1 if pr[1] == LLOP_VAL
              j += 1
            changed = true
            kept_p = phs.copy(0, pi) if kept_p == nil
          elsif kept_p != nil
            kept_p.push(ph)
          pi += 1
        blk.phis = kept_p if kept_p != nil
      bi -= 1
  nil

# Use counts alone cannot remove a dead recurrence. The PHI uses the
# increment and the increment uses the PHI, even when neither escapes.
# Trace from effects and control flow before allocating any home slots.
# pending[id] is cleared the first time its definition becomes live.
-> ll_prune_dead_cycles(fn_ir)
  has_loop = false
  fn_ir.blocks.each ->(blk)
    if !blk.phis.empty?()
      has_loop = true
      break
  return nil if !has_loop
  pending = Array.new(fn_ir.n_vals, nil)
  work = []
  fn_ir.blocks.each ->(blk)
    blk.phis.each ->(ph)
      pending[ph.dst] = ph
    blk.insts.each ->(ins)
      if ins.dst >= 0 && (ins.pure?() || (ins.op == :load && !ins.guarded_access?()))
        pending[ins.dst] = ins
      else
        work.push(ins)
  buf = [0, 0, 0, 0]
  while !work.empty?()
    ins = work.pop()
    if ins.op == :phi
      ins.extra.each ->(edge)
        if edge[1] == LLOP_VAL && pending[edge[2]] != nil
          work.push(pending[edge[2]])
          pending[edge[2]] = nil
    else
      count = ins.collect_val_uses(buf, -1)
      i = 0
      while i < count
        v = buf[i]
        if pending[v] != nil
          work.push(pending[v])
          pending[v] = nil
        i += 1
  fn_ir.blocks.each ->(blk)
    blk.phis = ll_keep_live(blk.phis, pending)
    blk.insts = ll_keep_live(blk.insts, pending)
  nil

-> ll_keep_live(insts, pending)
  kept = nil
  i = 0
  while i < insts.size()
    ins = insts[i]
    if ins.dst >= 0 && pending[ins.dst] != nil
      kept = insts.copy(0, i) if kept == nil
    elsif kept != nil
      kept.push(ins)
    i += 1
  kept == nil ? insts : kept

# ---- Top-Level Per-Function AOT Optimization Pipeline ----

-> ll_run_pass_timed(fn_ir, cfg, pass_name, fn_cb)
  if cfg != nil && cfg.print_passes
    b0 = ll_count_func_insts(fn_ir)
    t0 = clock
    fn_cb.call()
    dt_us = ((clock - t0) * ~1000000.0).to_i()
    b1 = ll_count_func_insts(fn_ir)
    cfg.record_stat(pass_name, b0, b1, dt_us)
  else
    fn_cb.call()
  nil

# Track the scalar FP memory uses of a pointer while walking the block
# backwards. If a mixed or escaping use exists, keep its address intact.
-> ll_note_fp_access(refs, id, mem)
  refs = {} if refs == nil
  list = refs[id]
  if list == nil
    refs[id] = [mem]
  else
    list.push(mem)
  refs

# Peel constant GEPs from the leaves inwards. The signed displacement
# fits both ARM64 unscaled accesses and x86-64 base-relative accesses.
# Bound the work for long chains with many consumers.
-> ll_fold_fp_offset?(gep, refs, uses)
  list = refs[gep.dst]
  n = list.size()
  return false if n != uses[gep.dst] || n > 12
  j = 0
  while j < n
    delta = list[j].v2 + gep.v1
    return false if delta < -256 || delta > 255
    j += 1
  j = 0
  while j < n
    mem = list[j]
    if mem.op == :load
      mem.v0 = gep.v0
    else
      mem.v1 = gep.v0
    mem.k2 = LLOP_IMM
    mem.v2 += gep.v1
    ll_note_fp_access(refs, gep.v0, mem)
    j += 1
  uses[gep.v0] = uses[gep.v0] + n - 1
  true

-> ll_plain_load_from?(ins, addr)
  ins.op == :load && ins.k0 == LLOP_VAL && ins.v0 == addr && ins.v2 == 0 && !ins.guarded_access?()

# Fold scales and narrow stores only once memory forwarding is over.
# A typed array may be read as an integer and immediately reinterpreted
# as floating point. Keep the memory operation in place and remove only
# the single-use bitcast. Match stores backwards so intervening address
# calculations stay in their original order.
-> ll_fold_memory(fn_ir, vector_offsets = false)
  uses = nil
  fn_ir.blocks.each ->(blk)
    insts = blk.insts
    stores = nil
    has_offset = false
    has_fp = false
    dropped = nil
    i = insts.size() - 1
    while i >= 0
      ins = insts[i]
      if ins.op == :gep && ins.extra == nil
        has_offset = true
      elsif ins.op == :gep && i > 0 && ins.extra.size() == 1
        # GEP A, GEP B, load A, load B. Move only the second address
        # calculation so both loads can fold their indices. Doing this
        # before slot assignment keeps B's inputs live past the first load.
        if i + 2 < insts.size() && insts[i - 1].op == :gep && ins.k0 == LLOP_VAL && ins.v1 == 0 && ins.extra[0][0] == LLOP_VAL
          prev = insts[i - 1]
          first = insts[i + 1]
          second = insts[i + 2]
          if ll_plain_load_from?(first, prev.dst) && ll_plain_load_from?(second, ins.dst)
            uses = ll_count_uses(fn_ir) if uses == nil
            if uses[prev.dst] == 1 && uses[ins.dst] == 1
              insts[i] = first
              insts[i + 1] = ins
        # Fold a single-use byte index into the address scale. Restrict
        # this to full-width shifts, since a smaller index can wrap.
        step = ins.extra[0]
        shift = insts[i - 1]
        if step[0] == LLOP_VAL && step[2] > 0 && step[2] <= 4 && shift.dst == step[1] && shift.op == :shl && shift.ty == LLTY_I64 && shift.k0 == LLOP_VAL && shift.k1 == LLOP_IMM && shift.v1 > 0 && shift.v1 <= 3
          scale = step[2] << shift.v1
          if scale == 2 || scale == 4 || scale == 8
            uses = ll_count_uses(fn_ir) if uses == nil
            if uses[shift.dst] == 1
              step[1] = shift.v0
              step[2] = scale
              dropped = {} if dropped == nil
              dropped[i - 1] = true
      elsif ins.op == :trunc && i + 1 < insts.size() && ins.k0 == LLOP_VAL && (ins.ty2 == LLTY_I64 || ins.ty2 == LLTY_I32)
        # The width of an ordinary byte, halfword or word store already
        # truncates its source. Do this after value numbering, so a later
        # load can never be forwarded the untruncated value.
        st = insts[i + 1]
        if st.op == :store && st.k0 == LLOP_VAL && st.v0 == ins.dst && st.ty == ins.ty && (st.ty == LLTY_I8 || st.ty == LLTY_I16 || st.ty == LLTY_I32) && !st.guarded_access?()
          uses = ll_count_uses(fn_ir) if uses == nil
          if uses[ins.dst] == 1
            st.v0 = ins.v0
            dropped = {} if dropped == nil
            dropped[i] = true
      elsif ins.op == :store || ins.op == :load
        if ins.ty == LLTY_F64 || ins.ty == LLTY_F32 || (vector_offsets && ins.whole_vector?())
          has_fp = true
        elsif ins.op == :store && ins.k0 == LLOP_VAL && (ins.ty == LLTY_I64 || ins.ty == LLTY_I32) && !ins.guarded_access?()
          stores = {} if stores == nil
          stores[ins.v0] = ins
      elsif ins.op == :bitcast && ins.k0 == LLOP_VAL
        changed = false
        if i > 0 && ((ins.ty == LLTY_F64 && ins.ty2 == LLTY_I64) || (ins.ty == LLTY_F32 && ins.ty2 == LLTY_I32))
          load = insts[i - 1]
          if load.op == :load && load.dst == ins.v0 && load.ty == ins.ty2 && !load.guarded_access?()
            uses = ll_count_uses(fn_ir) if uses == nil
            if uses[ins.v0] == 1
              load.ty = ins.ty
              load.dst = ins.dst
              changed = true
        elsif stores != nil && ((ins.ty == LLTY_I64 && ins.ty2 == LLTY_F64) || (ins.ty == LLTY_I32 && ins.ty2 == LLTY_F32))
          store = stores[ins.dst]
          if store != nil && store.ty == ins.ty
            uses = ll_count_uses(fn_ir) if uses == nil
            if uses[ins.dst] == 1
              store.ty = ins.ty2
              store.v0 = ins.v0
              changed = true
        if changed
          has_fp = true
          dropped = {} if dropped == nil
          dropped[i] = true
      i -= 1
    # An address can occur between a bitcast and its store. Finish
    # normalizing the types before considering the address chain.
    if has_offset && has_fp
      refs = nil
      i = insts.size() - 1
      while i >= 0
        ins = insts[i]
        if ins.op == :load || ins.op == :store
          if (ins.ty == LLTY_F64 || ins.ty == LLTY_F32 || (vector_offsets && ins.whole_vector?())) && !ins.guarded_access?()
            if ins.op == :load && ins.k0 == LLOP_VAL
              refs = ll_note_fp_access(refs, ins.v0, ins)
            elsif ins.op == :store && ins.k1 == LLOP_VAL
              refs = ll_note_fp_access(refs, ins.v1, ins)
        elsif refs != nil && ins.op == :gep && ins.extra == nil && ins.k0 == LLOP_VAL && ins.v1 >= -256 && ins.v1 <= 255 && refs[ins.dst] != nil
          uses = ll_count_uses(fn_ir) if uses == nil
          if ll_fold_fp_offset?(ins, refs, uses)
            dropped = {} if dropped == nil
            dropped[i] = true
        i -= 1
    if dropped != nil
      kept = []
      i = 0
      while i < insts.size()
        kept.push(insts[i]) if dropped[i] == nil
        i += 1
      blk.insts = kept
  nil

# A backward edge in block order alone need not be a loop (inlining
# changes layout). Only duplicate a test reachable from its own successor.
-> ll_guard_in_cycle?(blocks, start)
  queue = [start]
  seen = Array.new(blocks.size(), false)
  pos = 0
  while pos < queue.size()
    insts = blocks[queue[pos]].insts
    pos += 1
    term = insts[insts.size() - 1]
    i = 0
    next_id = term.succ_at(i)
    while next_id >= 0
      return true if next_id == start
      if !seen[next_id]
        seen[next_id] = true
        queue.push(next_id)
      i += 1
      next_id = term.succ_at(i)
  false

-> ll_reserve_clone_values(fn_ir, blk, values)
  blk.phis.each ->(ph)
    values[ph.dst] = fn_ir.alloc_anon_val(fn_ir.val_tys[ph.dst])
  blk.insts.each ->(ins)
    values[ins.dst] = fn_ir.alloc_anon_val(fn_ir.val_tys[ins.dst]) if ins.dst >= 0

# A boxed numeric parameter can contribute a constant factor to a map.
# The inlined conversion tests a shifted payload, then reinterprets it
# or calls a fallback. Only the subtraction, comparison and bitcast
# can run at entry. The fallback may have effects on every iteration.
-> ll_loop_cast_guard(fn_ir, bi)
  blocks = fn_ir.blocks
  source = blocks[bi]
  term = source.insts[source.insts.size() - 1]
  fast = blocks[term.v1]; slow = blocks[term.v2]
  return nil if fast.id == 0 || slow.id == 0 || slow.insts.size() != 2
  return nil if slow.insts[0].op != :call || slow.insts[1].op != :br
  if fast.id == slow.insts[1].v0
    # LICM can put all three instructions just before a jump and
    # threading can remove the now empty fast block.
    source = nil
    blocks.each ->(blk)
      ops = blk.insts
      n = ops.size()
      if n >= 4 && ops[n - 1].op == :br && ops[n - 3].dst == term.v0
        source = blk
    return nil if source == nil
    fast = source
    n = source.insts.size()
    cast = source.insts[n - 2]
    cmp = source.insts[n - 3]
    bits = source.insts[n - 4]
  else
    return nil if fast.insts.size() != 2 || fast.insts[1].op != :br || fast.insts[1].v0 != slow.insts[1].v0
    n = source.insts.size()
    return nil if n < 3
    cast = fast.insts[0]
    cmp = source.insts[n - 2]
    bits = source.insts[n - 3]
  return nil if cmp.op != :icmp || cmp.ty != LLTY_I64 || cmp.dst != term.v0
  return nil if cmp.k0 != LLOP_VAL || cmp.k1 != LLOP_IMM || cmp.v0 != bits.dst
  return nil if bits.op != :sub || bits.ty != LLTY_I64 || bits.k1 != LLOP_IMM
  return nil if bits.k0 != LLOP_VAL || bits.v0 >= fn_ir.n_params
  return nil if cast.op != :bitcast || cast.ty != LLTY_F64 || cast.ty2 != LLTY_I64
  return nil if cast.k0 != LLOP_VAL || cast.v0 != bits.dst
  return nil if !ll_guard_in_cycle?(blocks, bi)
  [source.id, fast.id]

# Unswitch one invariant predicate in a small loop nest. Copy the region
# down to its returns, including exits, so there are no new live-out
# PHIs. Never duplicate the entry or its effects.
-> ll_unswitch_entry_guard(fn_ir)
  blocks = fn_ir.blocks
  n = blocks.size()
  return false if n < 5 || n > 32 || fn_ir.has_returns_twice || fn_ir.n_vals > 1024
  entry = blocks[0].insts
  jump = entry[entry.size() - 1]
  if jump.op == :cond_br
    return false if jump.v1 == 0 || jump.v2 == 0 || n > 16
  elsif jump.op != :br || jump.v0 == 0
    return false
  conversion = nil
  count = 0
  hits = nil
  guard = -1
  bi = 1
  while bi < n
    insts = blocks[bi].insts
    count += insts.size() + blocks[bi].phis.size()
    return false if count > 192
    term = insts[insts.size() - 1]
    if guard < 0 && term.op == :cond_br && term.k0 == LLOP_VAL
      if conversion == nil && n <= 16 && count <= 64
        conversion = ll_loop_cast_guard(fn_ir, bi)
    if guard < 0 && jump.op == :br && term.op == :cond_br && term.k0 == LLOP_VAL
      hits = {} if hits == nil
      prev = hits[term.v0]
      if prev != nil
        # Accept a parameter or a comparison already available at entry.
        # No computations, especially loads, are speculated on zero trips.
        available = term.v0 < fn_ir.n_params
        entry.each ->(ins)
          available = true if ins.dst == term.v0 && ins.op == :icmp
        if available && (ll_guard_in_cycle?(blocks, prev) || ll_guard_in_cycle?(blocks, bi))
          guard = term.v0
      else
        hits[term.v0] = bi
    bi += 1
  return false if guard < 0 && (conversion == nil || count > 64)

  # The two versions are mutually exclusive. Entry definitions and
  # parameters dominate both. Every other definition gets a fresh ID.
  bi = 1
  while bi < n
    insts = blocks[bi].insts
    term = insts[insts.size() - 1]
    si = 0
    while term.succ_at(si) >= 0
      return false if term.succ_at(si) == 0
      si += 1
    ii = 0
    while ii < insts.size()
      op = insts[ii].op
      return false if op == :call_asm || op == :alloca
      ii += 1
    bi += 1
  if guard < 0
    # A parameter is available before either copy runs. Move these
    # definitions before reserving clone IDs so both copies share them.
    source = blocks[conversion[0]].insts
    fast = blocks[conversion[1]].insts
    branch = source.pop()
    if conversion[0] == conversion[1]
      cast = source.pop()
    else
      cast = fast[0]
      fast[0] = fast[1]
      fast.pop()
    test = source.pop()
    bits = source.pop()
    source.push(branch)
    guard = test.dst
    entry.pop()
    entry.push(bits)
    entry.push(test)
    entry.push(cast)
    if jump.op == :cond_br
      # Keep any entry effects shared. Each version gets its own
      # original branch and matching successor PHI predecessor.
      cont = blocks[fn_ir.alloc_anon_block()]
      cont.insts.push(jump)
      ll_repair_split_succ_phis(fn_ir, cont, 0, cont.id)
      jump = LLInst.new(:br, -1, LLTY_VOID)
      jump.v0 = cont.id
      n += 1
    entry.push(jump)
  ids = [0]
  values = Array.new(fn_ir.n_vals, nil)
  bi = 1
  while bi < n
    ids.push(fn_ir.alloc_anon_block())
    blk = blocks[bi]
    ll_reserve_clone_values(fn_ir, blk, values)
    bi += 1
  maps = [[], values, ids]
  bi = 1
  while bi < n
    orig = blocks[bi]
    copy = blocks[ids[bi]]
    orig.phis.each ->(ph)
      copy.phis.push(ph.clone().remap_for_inline(maps, 0))
    orig.insts.each ->(ins)
      dup = ins.clone().remap_for_inline(maps, 0)
      if ins.op == :cond_br && ins.k0 == LLOP_VAL && ins.v0 == guard
        ins.k0 = LLOP_IMM; ins.v0 = 1
        dup.k0 = LLOP_IMM; dup.v0 = 0
      copy.insts.push(dup)
    bi += 1
  choice = LLInst.new(:cond_br, -1, LLTY_I1)
  choice.k0 = LLOP_VAL; choice.v0 = guard
  choice.v1 = jump.v0; choice.v2 = ids[jump.v0]
  entry[entry.size() - 1] = choice
  # Prune dead edges and their PHI inputs before merging the newly
  # linear paths and forwarding loads across the former joins.
  ll_pass_jump_threading(fn_ir, true)
  ll_pass_jump_threading(fn_ir, true)
  ll_pass_gvn(fn_ir, true)
  ll_pass_dce(fn_ir)
  true

-> ll_increments?(ins, id)
  ins.op == :add && ins.ty == LLTY_I64 && ins.k0 == LLOP_VAL && ins.v0 == id && ins.k1 == LLOP_IMM && ins.v1 == 1

# Collapse x = m*x + b over i64 residues by binary composition.
# T(T(x)) = (m*m)*x + (m*b + b), even on overflow. Process one bit
# of the trip count per iteration. No inverse or division is needed.
-> ll_affine_state(fn_ir, head, entry, init, back, update)
  ph = LLInst.new(:phi, fn_ir.alloc_anon_val(LLTY_I64), LLTY_I64)
  ph.extra = [[entry, init[0], init[1]], [back, LLOP_VAL, update]]
  head.phis.push(ph)
  ph.dst

-> ll_i64_binary(fn_ir, op, left, kind, right)
  ins = LLInst.new(op, fn_ir.alloc_anon_val(LLTY_I64), LLTY_I64)
  ins.k0 = LLOP_VAL; ins.v0 = left
  ins.k1 = kind; ins.v1 = right
  ins

# Replace a sequence of integer cases with a range check when both
# the keys and the returned values form arithmetic progressions.
-> ll_case_return(blk)
  return nil if blk.phis.size() != 0 || blk.insts.size() != 1
  ret = blk.insts[0]
  return nil if ret.op != :ret || ret.ty != LLTY_I64 || ret.k0 != LLOP_IMM
  ret.v0

# In a short irregular chain with constant exits, compare against
# offsets from one base and use selects. Build the selects in reverse
# order so that an earlier case still wins if a key occurs twice.
-> ll_select_short_cases(fn_ir, head, n, miss)
  return false if n < 6
  # Preserve predictable early exits before converting the remaining 4–8 cases.
  head = fn_ir.blocks[head.insts[1].v2]
  head = fn_ir.blocks[head.insts[1].v2]
  n -= 2
  blk = head
  tests = []
  low = head.insts[0].v1
  i = 0
  while i < n
    cmp = blk.insts[0]; br = blk.insts[1]
    low = cmp.v1 if cmp.v1 < low
    tests.push([cmp.v1, ll_case_return(fn_ir.blocks[br.v1])])
    blk = fn_ir.blocks[br.v2]
    i += 1
  x = head.insts[0].v0
  out = []
  if low != 0
    delta = ll_i64_binary(fn_ir, :sub, x, LLOP_IMM, low)
    x = delta.dst
    out.push(delta)
  kind = LLOP_IMM; value = miss
  while i > 0
    i -= 1
    eq = LLInst.new(:icmp, fn_ir.alloc_anon_val(LLTY_I1), LLTY_I64)
    eq.pred = :eq; eq.k0 = LLOP_VAL; eq.v0 = x
    eq.k1 = LLOP_IMM; eq.v1 = ll_wrap_i64(tests[i][0] - low)
    sel = LLInst.new(:select, fn_ir.alloc_anon_val(LLTY_I64), LLTY_I64)
    sel.k0 = LLOP_VAL; sel.v0 = eq.dst
    sel.k1 = LLOP_IMM; sel.v1 = tests[i][1]
    sel.k2 = kind; sel.v2 = value
    out.push(eq); out.push(sel)
    kind = LLOP_VAL; value = sel.dst
  ret = LLInst.new(:ret, -1, LLTY_I64)
  ret.k0 = LLOP_VAL; ret.v0 = value
  out.push(ret)
  head.insts = out
  true

-> ll_reduce_case_chain(fn_ir, head, selects)
  blocks = fn_ir.blocks
  x = head.insts[0].v0
  first = head.insts[0].v1
  blk = head
  linear = true
  initial = 0; stride = 0; step = 0
  n = 0
  while blk.insts.size() == 2 && n < 64
    cmp = blk.insts[0]; br = blk.insts[1]
    return false if cmp.op != :icmp || cmp.ty != LLTY_I64 || cmp.pred != :eq
    return false if cmp.k0 != LLOP_VAL || cmp.v0 != x || cmp.k1 != LLOP_IMM
    return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst
    return false if n > 0 && blk.phis.size() != 0
    result = ll_case_return(blocks[br.v1])
    return false if result == nil
    if n == 0
      initial = result
    elsif n == 1
      stride = ll_wrap_i64(cmp.v1 - first)
      linear = ll_is_pow2_pos?(stride)
      step = ll_wrap_i64(result - initial)
    elsif ll_wrap_i64(cmp.v1 - first) != ll_wrap_i64(n * stride) || ll_wrap_i64(result - initial) != ll_wrap_i64(n * step)
      linear = false
    return false if !linear && (!selects || n >= 10)
    blk = blocks[br.v2]
    n += 1
  return false if n < 4
  miss = ll_case_return(blk)
  return false if miss == nil
  return ll_select_short_cases(fn_ir, head, n, miss) if !linear
  shift = ll_ctz_pow2(stride)
  # Rotating sends any nonzero remainder above all valid indices.
  return false if shift > 58 && n > (1 << (64 - shift))
  out = []
  index = x
  if first != 0
    sub = ll_i64_binary(fn_ir, :sub, x, LLOP_IMM, first)
    out.push(sub)
    index = sub.dst
  if shift > 0
    rot = LLInst.new(:intrinsic, fn_ir.alloc_anon_val(LLTY_I64), LLTY_I64)
    rot.pred = "fshr.i64"
    rot.extra = [[LLTY_I64, LLOP_VAL, index], [LLTY_I64, LLOP_VAL, index], [LLTY_I64, LLOP_IMM, shift]]
    out.push(rot)
    index = rot.dst
  ok = LLInst.new(:icmp, fn_ir.alloc_anon_val(LLTY_I1), LLTY_I64)
  ok.pred = :ult; ok.k0 = LLOP_VAL; ok.v0 = index; ok.k1 = LLOP_IMM; ok.v1 = n
  select = LLInst.new(:select, fn_ir.alloc_anon_val(LLTY_I64), LLTY_I64)
  select.k0 = LLOP_VAL; select.v0 = ok.dst
  select.k2 = LLOP_IMM; select.v2 = miss
  if step == 0
    select.k1 = LLOP_IMM; select.v1 = initial
  else
    value = index
    if step != 1
      mul = ll_i64_binary(fn_ir, :mul, value, LLOP_IMM, step)
      out.push(mul)
      value = mul.dst
    if initial != 0
      add = ll_i64_binary(fn_ir, :add, value, LLOP_IMM, initial)
      out.push(add)
      value = add.dst
    select.k1 = LLOP_VAL; select.v1 = value
  ret = LLInst.new(:ret, -1, LLTY_I64)
  ret.k0 = LLOP_VAL; ret.v0 = select.dst
  head.insts = out + [ok, select, ret]
  true

-> ll_reduce_case_chains(fn_ir, selects = false)
  return nil if fn_ir.blocks.size() < 5
  changed = false
  fn_ir.blocks.each ->(blk)
    if blk.insts.size() == 2 && blk.insts[0].op == :icmp && blk.insts[0].pred == :eq
      changed = true if ll_reduce_case_chain(fn_ir, blk, selects)
  ll_pass_jump_threading(fn_ir, true) if changed
  nil

-> ll_affine_operand(ins, id, local)
  if ins.k0 == LLOP_VAL && ins.v0 == id
    k = ins.k1; v = ins.v1
  elsif ins.k1 == LLOP_VAL && ins.v1 == id
    k = ins.k0; v = ins.v0
  else
    return nil
  return nil if k != LLOP_IMM && (k != LLOP_VAL || local.include?(v))
  [k, v]

-> ll_constant_trips(cmp)
  n = ll_wrap_i64(cmp.v1)
  cmp.pred == :ult ? ll_zext_ty(n, LLTY_I64) : (n < 0 ? 0 : n)

-> ll_replace_counted_loop(head, body, out)
  jump = LLInst.new(:br, -1, LLTY_VOID)
  jump.v0 = head.insts[1].v2
  out.push(jump)
  head.phis = []
  head.insts = out
  # Drop the obsolete backedge before compaction counts predecessors.
  body.insts = [LLInst.new(:unreachable, -1, LLTY_VOID)]
  true

-> ll_try_affine_loop(fn_ir, head, fold = false)
  cmp = head.insts[0]; br = head.insts[1]
  return false if cmp.op != :icmp || cmp.ty != LLTY_I64 || (cmp.pred != :ult && cmp.pred != :slt)
  return false if cmp.k0 != LLOP_VAL || (cmp.k1 != LLOP_IMM && cmp.k1 != LLOP_VAL)
  return false if head.id == 0
  return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst || br.v1 == br.v2 || br.v2 == head.id
  body = fn_ir.blocks[br.v1]
  return false if body.id == 0 || body.phis.size() != 0 || body.insts.size() != 4
  mul = body.insts[0]; add = body.insts[1]; step = body.insts[2]; tail = body.insts[3]
  return false if tail.op != :br || tail.v0 != head.id
  return false if (mul.op != :mul && mul.op != :shl) || mul.ty != LLTY_I64 || add.op != :add || add.ty != LLTY_I64
  i = head.phis[0].dst == cmp.v0 ? 0 : 1
  iv = head.phis[i]; acc = head.phis[1 - i]
  return false if iv.dst != cmp.v0 || iv.ty != LLTY_I64 || acc.ty != LLTY_I64 || !ll_increments?(step, iv.dst)
  return false if iv.extra.size() != 2 || acc.extra.size() != 2
  j = iv.extra[0][0] == body.id ? 0 : 1
  k = acc.extra[0][0] == body.id ? 0 : 1
  entry = iv.extra[1 - j]
  return false if entry[0] == body.id || entry[1] != LLOP_IMM || entry[2] != 0 || acc.extra[1 - k][0] != entry[0]
  iv_back = iv.extra[j]; acc_back = acc.extra[k]
  return false if iv_back[0] != body.id || iv_back[1] != LLOP_VAL || iv_back[2] != step.dst
  return false if acc_back[0] != body.id || acc_back[1] != LLOP_VAL || acc_back[2] != add.dst
  local = [iv.dst, acc.dst, cmp.dst, mul.dst, add.dst, step.dst]
  return false if cmp.k1 == LLOP_VAL && local.include?(cmp.v1)
  m = ll_affine_operand(mul, acc.dst, local)
  if mul.op == :shl
    return false if mul.k0 != LLOP_VAL || mul.v0 != acc.dst || mul.k1 != LLOP_IMM || mul.v1 < 0 || mul.v1 >= 64
    m = [LLOP_IMM, ll_wrap_i64(1 << mul.v1)]
  b = ll_affine_operand(add, mul.dst, local)
  return false if m == nil || b == nil
  fixed = fold && cmp.k1 == LLOP_IMM && m[0] == LLOP_IMM && b[0] == LLOP_IMM
  return false if !fixed && ((cmp.k1 == LLOP_IMM && cmp.v1 < 32) || mul.op == :shl)
  incoming = ll_incoming_counts(fn_ir.blocks)
  return false if incoming[body.id] != 1 || incoming[head.id] != 2
  uses = ll_count_uses(fn_ir)
  return false if uses[cmp.dst] != 1 || uses[step.dst] != 1 || uses[mul.dst] != 1 || uses[add.dst] != 1

  # Compose the constant transform at compile time in at most 64 steps.
  # A dynamic seed leaves just a multiply-add. A literal one folds too.
  if fixed
    seed = acc.extra[1-k]
    n = ll_constant_trips(cmp)
    left = n
    factor = 1; offset = 0
    a = m[1]; c = b[1]
    while left > 0
      if (left & 1) != 0
        factor = ll_wrap_i64(factor * a)
        offset = ll_wrap_i64(offset * a + c)
      left = left >> 1
      c = ll_wrap_i64(c * a + c)
      a = ll_wrap_i64(a * a)
    mul.op = :mul
    mul.k0 = seed[1]; mul.v0 = seed[2]; mul.k1 = LLOP_IMM; mul.v1 = factor
    add.dst = acc.dst
    add.k0 = LLOP_VAL; add.v0 = mul.dst; add.k1 = LLOP_IMM; add.v1 = offset
    return ll_replace_counted_loop(head, body, [ll_make_copy_inst(iv.dst, LLTY_I64, LLOP_IMM, ll_wrap_i64(n)), mul, add])

  # Keep both original exit values. The IV remains zero on a skipped
  # loop and is the original bound on every taken backedge.
  iv_back[1] = cmp.k1; iv_back[2] = cmp.v1
  left = ll_affine_state(fn_ir, head, entry[0], [cmp.k1, cmp.v1], body.id, step.dst)
  mm = fn_ir.alloc_anon_val(LLTY_I64)
  mbb = fn_ir.alloc_anon_val(LLTY_I64)
  scale = ll_affine_state(fn_ir, head, entry[0], m, body.id, mm)
  bias = ll_affine_state(fn_ir, head, entry[0], b, body.id, mbb)
  cmp.v0 = left; cmp.k1 = LLOP_IMM; cmp.v1 = 0
  cmp.pred = cmp.pred == :slt ? :sgt : :ne
  step.op = :lshr; step.v0 = left
  product = ll_i64_binary(fn_ir, :mul, acc.dst, LLOP_VAL, scale)
  applied = ll_i64_binary(fn_ir, :add, product.dst, LLOP_VAL, bias)
  bit = ll_i64_binary(fn_ir, :and, left, LLOP_IMM, 1)
  odd = LLInst.new(:icmp, fn_ir.alloc_anon_val(LLTY_I1), LLTY_I64)
  odd.pred = :ne; odd.k0 = LLOP_VAL; odd.v0 = bit.dst; odd.k1 = LLOP_IMM; odd.v1 = 0
  choose = LLInst.new(:select, add.dst, LLTY_I64)
  choose.k0 = LLOP_VAL; choose.v0 = odd.dst
  choose.k1 = LLOP_VAL; choose.v1 = applied.dst
  choose.k2 = LLOP_VAL; choose.v2 = acc.dst
  mb = ll_i64_binary(fn_ir, :mul, scale, LLOP_VAL, bias)
  add_b = LLInst.new(:add, mbb, LLTY_I64)
  add_b.k0 = LLOP_VAL; add_b.v0 = mb.dst; add_b.k1 = LLOP_VAL; add_b.v1 = bias
  square = LLInst.new(:mul, mm, LLTY_I64)
  square.k0 = LLOP_VAL; square.v0 = scale; square.k1 = LLOP_VAL; square.v1 = scale
  body.insts = [product, applied, bit, odd, choose, mb, add_b, square, step, tail]
  true

# A counted loop whose carried values are used only after exit can
# repeat exactly the same computation, including inner loops. Start
# at its last trip if it has no memory inputs and its only effects
# are ordinary writes to defined globals. Keep the final trip intact
# so floating-point order and the last values on all exits are exact.
-> ll_skip_identical_trips?(fn_ir, head, mod_info)
  test = head.insts[0]; br = head.insts[1]
  return false if head.id == 0 || test.op != :icmp || test.ty != LLTY_I64 || (test.pred != :slt && test.pred != :ult)
  return false if test.k0 != LLOP_VAL || test.k1 != LLOP_IMM || test.v1 < 2
  return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != test.dst || br.v1 == br.v2 || br.v2 == head.id
  iv = nil
  head.phis.each ->(ph)
    iv = ph if ph.dst == test.v0
  return false if iv == nil || iv.ty != LLTY_I64 || iv.extra.size() != 2
  idx = iv.extra[0][1] == LLOP_IMM ? 0 : 1
  start = iv.extra[idx]; back = iv.extra[1 - idx]
  return false if start[1] != LLOP_IMM || start[2] != 0 || back[1] != LLOP_VAL
  blocks = fn_ir.blocks
  latch = blocks[back[0]]
  return false if latch.phis.size() != 0 || latch.insts.size() != 2
  inc = latch.insts[0]; tail = latch.insts[1]
  return false if tail.op != :br || tail.v0 != head.id || !ll_increments?(inc, iv.dst) || inc.dst != back[2]

  # Follow every path. The only edge leaving the region must be
  # the latch's branch back to the header. Account for all incoming
  # edges too, including repeated edges and out-of-order blocks.
  pending = [br.v1]
  edges = {}
  edges[br.v1] = 1
  i = 0
  while i < pending.size()
    id = pending[i]
    i += 1
    return false if id == 0 || id == head.id || id == start[0] || id == br.v2 || i > 16
    next if id == latch.id
    blk = blocks[id]
    n = blk.insts.size()
    return false if n == 0
    j = 0
    while j < n - 1
      ins = blk.insts[j]
      if ins.op == :store
        return false if ins.guarded_access?() || ins.k1 != LLOP_SYM || mod_info == nil || mod_info.sym_kind[ins.v1] != LLSYM_DEF_DATA
      elsif !ins.pure?()
        return false
      j += 1
    term = blk.insts[n - 1]
    return false if term.op != :br && term.op != :cond_br
    j = 0
    dest = term.succ_at(j)
    while dest >= 0
      if edges[dest] == nil
        pending.push(dest)
        edges[dest] = 0
      edges[dest] = edges[dest] + 1
      j += 1
      dest = term.succ_at(j)
  return false if edges[latch.id] == nil
  incoming = ll_incoming_counts(blocks)
  return false if incoming[head.id] != 2
  uses = Array.new(fn_ir.n_vals, 0)
  head.add_uses(uses)
  i = 0
  while i < pending.size()
    id = pending[i]
    return false if incoming[id] != edges[id]
    blocks[id].add_uses(uses)
    i += 1
  # Include PHI edges themselves. Even a copy of the previous
  # iteration's result into another PHI is a carried dependence.
  i = 0
  while i < head.phis.size()
    ph = head.phis[i]
    return false if uses[ph.dst] != (ph.dst == iv.dst ? 2 : 0)
    i += 1
  start[2] = test.v1 - 1
  true

# Sum a short polynomial over [0,n) in Z/(2^64). Each table entry
# represents the sum of one SSA value over all trips. Build expressions
# first, so a failed match leaves the function and its value IDs intact.
+ LLSeries
  -> new(@ir, @index)
    @linear = [:linear, nil]
    @squares = [:squares, nil]
    @cubes = [:cubes, nil]
    @terms = {}
    @terms[@index] = @linear
    @out = []

  -> term(k, v)
    return @terms[v] if k == LLOP_VAL && @terms.has_key?(v)
    [:constant, k, v]

  -> record(ins)
    a = term(ins.k0, ins.v0)
    b = term(ins.k1, ins.v1)
    if ins.op == :add || ins.op == :sub
      @terms[ins.dst] = [ins.op, a, b]
    elsif ins.op == :mul && a[0] == :linear && b[0] == :linear
      @terms[ins.dst] = @squares
    elsif ins.op == :mul && ((a[0] == :linear && b[0] == :squares) || (a[0] == :squares && b[0] == :linear))
      @terms[ins.dst] = @cubes
    elsif ins.op == :mul && a[0] == :constant
      @terms[ins.dst] = [:scale, b, :mul, ins.k0, ins.v0]
    elsif ins.op == :mul && b[0] == :constant
      @terms[ins.dst] = [:scale, a, :mul, ins.k1, ins.v1]
    elsif ins.op == :shl && ins.k1 == LLOP_IMM && ins.v1 >= 0 && ins.v1 < 64
      @terms[ins.dst] = [:scale, a, :shl, LLOP_IMM, ins.v1]
    else
      return false
    true

  -> binary(op, lhs, k, v)
    ins = ll_i64_binary(@ir, op, lhs, k, v)
    @out.push(ins)
    ins.dst

  -> emit(t)
    # Shared subexpressions (including i*i) need only one expansion.
    return t[1] if t[0] == :done
    if t[0] == :linear
      # Halve the even factor BEFORE multiplying. A wrapped product
      # divided by two would lose bit 63. This also works for n = 0.
      half = binary(:lshr, @index, LLOP_IMM, 1)
      prev = binary(:sub, @index, LLOP_IMM, 1)
      odd = binary(:or, prev, LLOP_IMM, 1)
      id = binary(:mul, half, LLOP_VAL, odd)
    elsif t[0] == :squares
      # sum(i*i) = sum(i) * (2*n-1) / 3. Three is a unit mod 2^64.
      twice = binary(:shl, @index, LLOP_IMM, 1)
      factor = binary(:sub, twice, LLOP_IMM, 1)
      third = binary(:mul, factor, LLOP_IMM, -6148914691236517205)
      id = binary(:mul, emit(@linear), LLOP_VAL, third)
    elsif t[0] == :cubes
      # The sum of the cubes is the square of the sum.
      total = emit(@linear)
      id = binary(:mul, total, LLOP_VAL, total)
    elsif t[0] == :constant
      id = binary(:mul, @index, t[1], t[2])
    elsif t[0] == :scale
      id = binary(t[2], emit(t[1]), t[3], t[4])
    else
      id = binary(t[0], emit(t[1]), LLOP_VAL, emit(t[2]))
    t[0] = :done
    t[1] = id
    id

  -> replace(head, body, acc, seed, cmp, update, delta)
    # Keep the original PHI IDs for all exit users, including exit PHIs.
    if cmp.pred == :slt && cmp.k1 == LLOP_VAL
      count = LLInst.new(:select, @index, LLTY_I64)
      count.k0 = LLOP_VAL; count.v0 = cmp.dst
      count.k1 = cmp.k1; count.v1 = cmp.v1
      count.k2 = LLOP_IMM; count.v2 = 0
      cmp.pred = :sgt; cmp.v0 = cmp.v1
      cmp.k1 = LLOP_IMM; cmp.v1 = 0
      @out.push(cmp)
      @out.push(count)
    elsif cmp.k1 == LLOP_IMM
      @out.push(ll_make_copy_inst(@index, LLTY_I64, LLOP_IMM, ll_wrap_i64(ll_constant_trips(cmp))))
    else
      @out.push(ll_make_copy_inst(@index, LLTY_I64, cmp.k1, cmp.v1))
    result = LLInst.new(update.op, acc.dst, LLTY_I64)
    result.k0 = seed[1]; result.v0 = seed[2]
    result.k1 = LLOP_VAL; result.v1 = emit(delta)
    @out.push(result)
    ll_replace_counted_loop(head, body, @out)

-> ll_try_series_loop(fn_ir, head, fold = false)
  return false if head.phis.size() != 2 || head.insts.size() != 2
  cmp = head.insts[0]; br = head.insts[1]
  return false if head.id == 0 || cmp.op != :icmp || cmp.ty != LLTY_I64 || (cmp.pred != :slt && cmp.pred != :ult)
  return false if cmp.k0 != LLOP_VAL || (cmp.k1 != LLOP_VAL && (cmp.k1 != LLOP_IMM || (!fold && cmp.v1 < 16)))
  return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst || br.v1 == br.v2 || br.v2 == head.id
  body = fn_ir.blocks[br.v1]
  n = body.insts.size()
  return false if body.id == 0 || body.phis.size() != 0 || n < 3 || n > 10
  tail = body.insts[n-1]
  return false if tail.op != :br || tail.v0 != head.id
  i = head.phis[0].dst == cmp.v0 ? 0 : 1
  iv = head.phis[i]; acc = head.phis[1-i]
  return false if iv.dst != cmp.v0 || iv.ty != LLTY_I64 || acc.ty != LLTY_I64
  return false if iv.extra.size() != 2 || acc.extra.size() != 2
  j = iv.extra[0][0] == body.id ? 0 : 1
  k = acc.extra[0][0] == body.id ? 0 : 1
  start = iv.extra[1-j]; seed = acc.extra[1-k]
  return false if start[0] == body.id || start[1] != LLOP_IMM || start[2] != 0 || seed[0] != start[0]
  return false if seed[1] != LLOP_IMM && seed[1] != LLOP_VAL
  back = iv.extra[j]; carried = acc.extra[k]
  return false if back[0] != body.id || back[1] != LLOP_VAL || carried[0] != body.id || carried[1] != LLOP_VAL
  return false if cmp.k1 == LLOP_VAL && (cmp.v1 == iv.dst || cmp.v1 == acc.dst)
  step = nil
  update = nil
  i = 0
  while i < n-1
    ins = body.insts[i]
    return false if ins.ty != LLTY_I64 || (ins.op != :add && ins.op != :sub && ins.op != :mul && ins.op != :shl)
    return false if (ins.k0 != LLOP_IMM && ins.k0 != LLOP_VAL) || (ins.k1 != LLOP_IMM && ins.k1 != LLOP_VAL)
    step = ins if ins.dst == back[2]
    update = ins if ins.dst == carried[2]
    i += 1
  return false if step == nil || !ll_increments?(step, iv.dst) || update == nil
  return false if update.op != :add && update.op != :sub
  if update.k0 == LLOP_VAL && update.v0 == acc.dst
    dk = update.k1; dv = update.v1
  elsif update.op == :add && update.k1 == LLOP_VAL && update.v1 == acc.dst
    dk = update.k0; dv = update.v0
  else
    return false

  # The update is the sole use of the carried sum in the body.
  # No other instruction may observe a partial result outside the loop.
  incoming = ll_incoming_counts(fn_ir.blocks)
  return false if incoming[body.id] != 1 || incoming[head.id] != 2
  uses = ll_count_uses(fn_ir)
  inside = Array.new(fn_ir.n_vals, 0)
  body.add_uses(inside)
  return false if uses[cmp.dst] != 1 || inside[acc.dst] != 1 || uses[update.dst] != 1
  head.add_uses(inside)
  series = LLSeries.new(fn_ir, iv.dst)
  i = 0
  while i < n-1
    ins = body.insts[i]
    return false if inside[ins.dst] != uses[ins.dst]
    return false if ins.dst != update.dst && !series.record(ins)
    i += 1
  series.replace(head, body, acc, seed, cmp, update, series.term(dk, dv))

-> ll_reduce_pair(fn_ir, head, cfg)
  thread = cfg.pass_enabled?("jump-threading")
  fold = thread && cfg.pass_enabled?("const-fold")
  (thread && ll_try_series_loop(fn_ir, head, fold)) || ll_try_affine_loop(fn_ir, head, fold)

-> ll_reduce_counted_loops(fn_ir, cfg, mod_info)
  folded = false
  skip_repeats = !cfg.strict_math && cfg.pass_enabled?("licm")
  fn_ir.blocks.each ->(head)
    next if head.phis.size() == 0 || head.insts.size() != 2
    if head.phis.size() == 2 && ll_reduce_pair(fn_ir, head, cfg)
      folded = true if head.phis.empty?()
      next
    ll_skip_identical_trips?(fn_ir, head, mod_info) if skip_repeats
  ll_finish_series(fn_ir, cfg, mod_info) if folded
  nil

# Compact once after the traversal, since compaction renumbers blocks.
-> ll_finish_series(fn_ir, cfg, mod_info)
  ll_pass_jump_threading(fn_ir, true)
  ll_pass_const_fold(fn_ir, cfg, mod_info) if cfg.pass_enabled?("const-fold")
  ll_pass_dce(fn_ir) if cfg.pass_enabled?("dce")
  nil

# A register-carried update may also be published to a global on every
# trip. With no other memory operations the last store is the only one
# observable on exit. Use the final PHI value, moving any single-use
# representation changes (e.g. tagging a double) with the store.
-> ll_sink_loop_store(fn_ir, head, body, iv, incoming, info)
  br = head.insts[1]
  finish = fn_ir.blocks[br.v2]
  return false if finish.id == 0 || finish.phis.size() != 0 || incoming[finish.id] != 1
  ops = body.insts
  pos = ops.size() - 3
  store = ops[pos]
  return false if store.guarded_access?() || store.k1 != LLOP_SYM || store.k0 != LLOP_VAL
  return false if info.sym_kind[store.v1] != LLSYM_DEF_DATA
  fp_ops = 0
  product = false
  i = 0
  while i < pos
    return false if !ops[i].pure?()
    op = ops[i].op
    fp_ops += 1 if op == :fadd || op == :fsub || op == :fmul || op == :fdiv
    product = true if op == :fmul
    if op == :intrinsic && ops[i].fp_multiply_add?()
      fp_ops += 2
      product = true
    i += 1
  state = head.phis[head.phis[0].dst == iv.dst ? 1 : 0]
  # On Apple silicon short FP recurrences, especially chains of adds,
  # ran slower after sinking. Keep the original schedule for those.
  if state.ty == LLTY_F32 || state.ty == LLTY_F64
    return false if fp_ops < 3 || !product
  return false if state.extra.size() != 2
  edge = state.extra[state.extra[0][0] == body.id ? 0 : 1]
  return false if edge[0] != body.id || edge[1] != LLOP_VAL
  uses = nil
  first = pos
  while ops[first].v0 != edge[2]
    return false if first == 0
    prev = ops[first - 1]
    return false if prev.dst != ops[first].v0 || prev.k0 != LLOP_VAL
    if prev.op != :bitcast && prev.op != :trunc && prev.op != :sext && prev.op != :zext
      return false if (prev.op != :add && prev.op != :or) || prev.k1 != LLOP_IMM
    uses = ll_count_uses(fn_ir) if uses == nil
    return false if uses[prev.dst] != 1
    first -= 1

  ops[first].v0 = state.dst
  writes = ops.slice(first, pos - first + 1)
  body.insts = ops.slice(0, first) + ops.slice(pos + 1, 2)
  if head.insts[0].k1 == LLOP_IMM
    finish.insts = writes + finish.insts
  else
    # This zero-based counter increments by one under a strict signed
    # or unsigned upper bound. It cannot wrap back to zero.
    check = fn_ir.alloc_anon_block()
    commit = fn_ir.alloc_anon_block()
    entered = LLInst.new(:icmp, fn_ir.alloc_anon_val(LLTY_I1), LLTY_I64)
    entered.pred = :ne; entered.k0 = LLOP_VAL; entered.v0 = iv.dst
    entered.k1 = LLOP_IMM; entered.v1 = 0
    branch = LLInst.new(:cond_br, -1, LLTY_I1)
    branch.k0 = LLOP_VAL; branch.v0 = entered.dst
    branch.v1 = commit; branch.v2 = finish.id
    fn_ir.blocks[check].insts = [entered, branch]
    tail = LLInst.new(:br, -1, LLTY_VOID)
    tail.v0 = finish.id
    writes.push(tail)
    fn_ir.blocks[commit].insts = writes
    br.v2 = check
    incoming[finish.id] = 2
  true

# Late inlining can leave a PHI header jumping to a separate bounds
# test. Reunite it and hoist invariant address arithmetic for counted
# loops whose only memory accesses are disjoint header reads and
# element writes. The positive trip count makes the reads mandatory.
-> ll_prepare_array_loop(fn_ir, head, incoming, info)
  blocks = fn_ir.blocks
  test = head
  if head.insts.size() == 1 && head.insts[0].op == :br
    test = blocks[head.insts[0].v0]
    return false if test.id == 0 || incoming[test.id] != 1 || test.phis.size() != 0
  return false if test.insts.size() != 2 || head.id == 0 || incoming[head.id] != 2
  cmp = test.insts[0]; br = test.insts[1]
  return false if cmp.op != :icmp || cmp.ty != LLTY_I64 || (cmp.pred != :slt && cmp.pred != :ult)
  return false if cmp.k0 != LLOP_VAL || (cmp.k1 != LLOP_VAL && cmp.k1 != LLOP_IMM)
  return false if cmp.k1 == LLOP_IMM && cmp.v1 <= 0
  return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst || br.v1 == br.v2
  body = blocks[br.v1]
  n = body.insts.size()
  return false if body.id == 0 || incoming[body.id] != 1 || body.phis.size() != 0 || n < 4 || n > 32
  return false if body.insts[n - 1].op != :br || body.insts[n - 1].v0 != head.id
  iv = head.phis[0]
  iv = head.phis[1] if iv.dst != cmp.v0 && head.phis.size() == 2
  return false if iv.dst != cmp.v0 || iv.extra.size() != 2 || !ll_increments?(body.insts[n - 2], iv.dst)
  j = iv.extra[0][0] == body.id ? 0 : 1
  start = iv.extra[1 - j]; back = iv.extra[j]
  return false if start[1] != LLOP_IMM || start[2] != 0 || back[0] != body.id || back[1] != LLOP_VAL || back[2] != body.insts[n - 2].dst
  if info != nil && head.id == test.id && head.phis.size() == 2 && body.insts[n - 3].op == :store
    return false if start[0] == body.id || iv.ty != LLTY_I64
    return true if ll_sink_loop_store(fn_ir, head, body, iv, incoming, info)
  # A variable bound can skip the body. Hoist only address calculations
  # in that case. The vectorizer reads the header after the entry test.
  positive = cmp.k1 == LLOP_IMM
  pre = blocks[start[0]]
  tail = pre.insts[pre.insts.size() - 1]
  return false if pre.id == body.id
  # Simplifying an empty preheader can leave a conditional entry edge
  # from an outer loop. Only speculate pure address arithmetic across it.
  if tail.op == :cond_br && (tail.v1 == head.id || tail.v2 == head.id)
    positive = false
  elsif tail.op != :br || tail.v0 != head.id
    return false
  variant = {}
  variant[cmp.dst] = true
  head.phis.each ->(ph)
    variant[ph.dst] = true
  lifted = []; kept = []
  has_header = false
  i = 0
  while i < n - 1
    ins = body.insts[i]; op = ins.op
    return false if ins.guarded_access?() || ins.k0 == LLOP_SYM || ins.k1 == LLOP_SYM
    if op == :store
      return false if ins.pred != :array_data
      kept.push(ins)
    else
      stay = false
      if op == :load
        return false if ins.pred != :array_header && ins.pred != :array_data
        has_header = true if ins.pred == :array_header
        stay = !positive || ins.pred == :array_data
      elsif op == :bitcast || op == :fmul || op == :fadd || op == :fsub
        stay = true
      elsif op == :intrinsic
        return false if !ins.fp_multiply_add?()
        stay = true
      elsif op != :add && op != :sub && op != :mul && op != :and && op != :or && op != :xor
        return false if op != :gep && op != :sext && op != :zext && op != :trunc
      if stay || ins.extra != nil || (ins.k0 == LLOP_VAL && variant[ins.v0]) || (ins.k1 == LLOP_VAL && variant[ins.v1])
        variant[ins.dst] = true
        kept.push(ins)
      else
        lifted.push(ins)
    i += 1
  # LICM may have moved all of it already, but it does not join the header and a separate test.
  return false if (!has_header || lifted.empty?()) && head.id == test.id
  if head.id != test.id
    ll_repair_split_succ_phis(fn_ir, test, test.id, head.id)
    head.insts = test.insts
    test.insts = [LLInst.new(:unreachable, -1, LLTY_VOID)]
  pre.insts.pop()
  lifted.each ->(ins)
    pre.insts.push(ins)
  pre.insts.push(tail)
  kept.push(body.insts[n - 1])
  body.insts = kept
  true

-> ll_late_array_loops(fn_ir, cfg, info)
  incoming = nil
  folded = false
  fn_ir.blocks.each ->(head)
    if head.phis.size() > 0 && head.phis.size() <= 2 && head.insts.size() <= 2
      incoming = ll_incoming_counts(fn_ir.blocks) if incoming == nil
      if ll_prepare_array_loop(fn_ir, head, incoming, cfg.strict_math ? nil : info)
        # Removing the only store can expose a pure sum or recurrence.
        if head.phis.size() == 2 && cfg.pass_enabled?("strength-reduce") && ll_reduce_pair(fn_ir, head, cfg)
          folded = true if head.phis.empty?()
  # Hoisting can expose the array base and offset in the setup
  # block. Check nested fills only after the inner pass has finished.
  if incoming != nil && cfg.pass_enabled?("strength-reduce")
    i = 1
    while i < incoming.size()
      head = fn_ir.blocks[i]
      if head.insts.size() == 2 && head.phis.size() > 0 && head.phis.size() <= 2
        incoming = ll_incoming_counts(fn_ir.blocks) if ll_shorten_fills?(fn_ir, head, incoming, info)
      i += 1
  ll_finish_series(fn_ir, cfg, info) if folded
  nil

# Interleave two independent integer recurrences. A lane which has
# already terminated retains its previous state until both are done.
-> ll_interleave_steps?(fn_ir, head)
  return false if head.id == 0 || head.phis.size() != 2 || head.insts.size() != 2
  cmp = head.insts[0]; br = head.insts[1]
  return false if cmp.op != :icmp || cmp.ty != LLTY_I64 || cmp.k0 != LLOP_VAL || cmp.k1 != LLOP_IMM
  return false if cmp.v1 < 64 || cmp.v1 > 2147483647
  inclusive = cmp.pred == :sle || cmp.pred == :ule
  return false if !inclusive && cmp.pred != :slt && cmp.pred != :ult
  return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst
  blocks = fn_ir.blocks
  index = head.phis[0].dst == cmp.v0 ? 0 : 1
  iv = head.phis[index]; acc = head.phis[1 - index]
  return false if iv.dst != cmp.v0 || iv.ty != LLTY_I64 || acc.ty != LLTY_I64
  setup = blocks[br.v1]
  guard = nil
  direct = setup.phis.size() == 2
  if !direct && setup.insts.size() == 2 && setup.insts[0].op == :icmp
    check = setup.insts[0]; test = setup.insts[1]
    return false if check.ty != LLTY_I64 || check.pred != :eq || check.k0 != LLOP_VAL || check.v0 != iv.dst || check.k1 != LLOP_IMM || check.v1 != 0
    return false if test.op != :cond_br || test.k0 != LLOP_VAL || test.v0 != check.dst
    guard = setup
    setup = blocks[test.v2]
  ns = setup.insts.size()
  return false if !direct && (ns < 2 || ns > 6 || setup.insts[ns - 1].op != :br)
  inner = direct ? setup : blocks[setup.insts[ns - 1].v0]
  return false if inner.phis.size() != 2 || inner.insts.size() != 2
  cond = inner.insts[0]; jump = inner.insts[1]
  return false if cond.op != :icmp || cond.ty != LLTY_I64 || jump.op != :cond_br || jump.k0 != LLOP_VAL || jump.v0 != cond.dst
  step = blocks[jump.v1]; finish = blocks[jump.v2]
  n = step.insts.size()
  return false if n < 4 || n > 11 || step.insts[n - 1].op != :br || step.insts[n - 1].v0 != inner.id
  return false if finish.insts.size() != 3 || finish.insts[2].op != :br || finish.insts[2].v0 != head.id
  add = finish.insts[0]; inc = finish.insts[1]
  return false if !ll_increments?(inc, iv.dst) || add.op != :add || add.ty != LLTY_I64 || add.k0 != LLOP_VAL || add.v0 != acc.dst || add.k1 != LLOP_VAL
  return false if iv.extra.size() != 2 || acc.extra.size() != 2
  idx = iv.extra[0][0] == finish.id ? 0 : 1
  init = iv.extra[1 - idx]; back = iv.extra[idx]
  return false if init[0] == finish.id || init[1] != LLOP_IMM || init[2] < 0 || init[2] > cmp.v1
  return false if back[0] != finish.id || back[1] != LLOP_VAL || back[2] != inc.dst
  # Pair only complete trips, with a representable final IV. An
  # optional zero-input bypass is dead only for strictly positive IVs.
  trips = cmp.v1 - init[2] + (inclusive ? 1 : 0)
  return false if trips < 64 || (trips & 1) != 0 || (guard != nil && init[2] == 0)
  edge = acc.extra[acc.extra[0][0] == finish.id ? 0 : 1]
  return false if edge[0] != finish.id || edge[1] != LLOP_VAL || edge[2] != add.dst
  value = add.v1
  if guard != nil
    return false if guard.phis.size() != 0 || guard.insts[1].v1 != finish.id || finish.phis.size() != 1
    ph = finish.phis[0]
    return false if ph.dst != value || ph.extra.size() != 2
    edge = ph.extra[ph.extra[0][0] == inner.id ? 0 : 1]
    return false if edge[0] != inner.id || edge[1] != LLOP_VAL
    value = edge[2]
  elsif finish.phis.size() != 0
    return false
  return false if value != inner.phis[0].dst && value != inner.phis[1].dst
  return false if (!direct && setup.phis.size() != 0) || step.phis.size() != 0
  region = direct ? [inner, step, finish] : [setup, inner, step, finish]
  region.push(guard) if guard != nil
  incoming = ll_incoming_counts(blocks)
  return false if incoming[head.id] != 2 || br.v2 == head.id
  seen = [head.id, br.v2]
  uses = ll_count_uses(fn_ir)
  return false if guard != nil && uses[guard.insts[0].dst] != 1
  # Only the two outer PHIs may be observed on exit. No computation
  # can depend on the running total except the reduction itself.
  local = Array.new(fn_ir.n_vals, 0)
  head.add_uses(local)
  region.each ->(blk)
    blk.add_uses(local)
  return false if local[acc.dst] != 1 || uses[cmp.dst] != 1
  i = 0
  while i < region.size()
    blk = region[i]
    i += 1
    return false if blk.id == 0 || seen.include?(blk.id)
    seen.push(blk.id)
    need = blk.id == inner.id || (guard != nil && blk.id == finish.id) ? 2 : 1
    return false if incoming[blk.id] != need
    j = 0
    while j < blk.phis.size()
      p = blk.phis[j]
      return false if p.ty != LLTY_I64 || p.extra.size() != 2 || local[p.dst] != uses[p.dst]
      j += 1
    j = 0
    while j < blk.insts.size() - 1
      ins = blk.insts[j]
      return false if ins.ty != LLTY_I64 || ins.dst < 0 || local[ins.dst] != uses[ins.dst]
      op = ins.op
      if op == :intrinsic
        return false if ins.pred != "cttz.i64" && ins.pred != "ctlz.i64" && ins.pred != "ctpop.i64"
      elsif op != :add && op != :sub && op != :mul && op != :icmp && op != :select
        return false if op != :and && op != :or && op != :xor && op != :lshr && op != :shl && op != :ashr
      j += 1

  if guard != nil
    br.v1 = setup.id
    guard.insts = [LLInst.new(:unreachable, -1, LLTY_VOID)]
    finish.phis = []
  if direct
    # Split a direct entry only after proving the transformation legal.
    # Both copies need a shared edge to initialize their loop state.
    br.v1 = fn_ir.alloc_anon_block()
    setup = blocks[br.v1]
    across = LLInst.new(:br, -1, LLTY_VOID)
    across.v0 = inner.id
    setup.insts.push(across)
    ns = 1
    inner.phis.each ->(ph)
      ph.extra.each ->(edge)
        edge[0] = setup.id if edge[0] == head.id
  maps = Array.new(fn_ir.n_vals, nil)
  ids = Array.new(blocks.size(), 0)
  ids[setup.id] = setup.id; ids[step.id] = step.id
  second = ll_i64_binary(fn_ir, :add, iv.dst, LLOP_IMM, 1)
  maps[iv.dst] = second.dst
  ll_reserve_clone_values(fn_ir, setup, maps)
  ll_reserve_clone_values(fn_ir, inner, maps)
  ll_reserve_clone_values(fn_ir, step, maps)
  remap = [[], maps, ids]
  across = setup.insts.pop()
  setup.insts.push(second)
  j = 0
  while j < ns - 1
    setup.insts.push(setup.insts[j].clone().remap_for_inline(remap, 0))
    j += 1
  setup.insts.push(across)
  other = cond.clone().remap_for_inline(remap, 0)
  either = LLInst.new(:or, fn_ir.alloc_anon_val(LLTY_I1), LLTY_I1)
  either.k0 = LLOP_VAL; either.v0 = cond.dst
  either.k1 = LLOP_VAL; either.v1 = other.dst
  jump.v0 = either.dst
  inner.insts = [cond, other, either, jump]
  inner.phis.push(inner.phis[0].clone().remap_for_inline(remap, 0))
  inner.phis.push(inner.phis[1].clone().remap_for_inline(remap, 0))
  retest = step.insts.pop()
  j = 0
  while j < n - 1
    step.insts.push(step.insts[j].clone().remap_for_inline(remap, 0))
    j += 1
  j = 0
  while j < inner.phis.size()
    p = inner.phis[j]
    if (j & 1) == 0
      # Keep each lane's predicate by its selects, so the flags
      # from one compare can guard both loop-carried values.
      ready = (j == 0 ? cond : other).clone()
      ready.dst = fn_ir.alloc_anon_val(LLTY_I1)
      step.insts.push(ready)
    edge = p.extra[p.extra[0][0] == step.id ? 0 : 1]
    select = LLInst.new(:select, fn_ir.alloc_anon_val(LLTY_I64), LLTY_I64)
    select.k0 = LLOP_VAL; select.v0 = ready.dst
    select.k1 = edge[1]; select.v1 = edge[2]
    select.k2 = LLOP_VAL; select.v2 = p.dst
    step.insts.push(select)
    edge[1] = LLOP_VAL; edge[2] = select.dst
    j += 1
  step.insts.push(retest)
  both = ll_i64_binary(fn_ir, :add, value, LLOP_VAL, maps[value])
  add.v1 = both.dst
  inc.v1 = 2
  finish.insts = [both, add, inc, finish.insts[2]]
  true

-> ll_interleave_loops(fn_ir)
  fn_ir.blocks.each ->(head)
    ll_interleave_steps?(fn_ir, head) if head.phis.size() == 2
  nil

# Return the initial PHI edge of an i64 loop with a strict constant
# upper bound and a single increment on its back edge.
-> ll_counted_init(head, latch, limit, iv = nil)
  return nil if head.insts.size() != 2
  if iv == nil
    return nil if head.phis.size() != 1
    iv = head.phis[0]
  cmp = head.insts[0]
  br = head.insts[1]
  return nil if iv.ty != LLTY_I64 || iv.extra.size() != 2
  return nil if cmp.op != :icmp || (cmp.pred != :slt && cmp.pred != :ult) || cmp.ty != LLTY_I64
  return nil if cmp.k0 != LLOP_VAL || cmp.v0 != iv.dst || cmp.k1 != LLOP_IMM || cmp.v1 != limit
  return nil if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst
  n = latch.insts.size()
  return nil if n < 2 || latch.insts[n - 1].op != :br || latch.insts[n - 1].v0 != head.id
  step = latch.insts[n - 2]
  return nil if !ll_increments?(step, iv.dst)
  idx = iv.extra[0][0] == latch.id ? 0 : 1
  rec = iv.extra[idx]
  return nil if rec[0] != latch.id || rec[1] != LLOP_VAL || rec[2] != step.dst
  iv.extra[1 - idx]

# In a loop of full overwrites of the same buffer, only one indexed
# read observes each intermediate fill. Compute just that element if
# it is in range. The last round always writes the entire buffer, so
# callers can observe any element afterwards, even through an alias.
-> ll_fill_arithmetic?(ins)
  return false if ins.ty != LLTY_I64 || ins.k0 == LLOP_SYM || ins.k1 == LLOP_SYM
  op = ins.op
  return true if op == :add || op == :sub || op == :mul || op == :and || op == :or || op == :xor
  (op == :srem || op == :urem) && ins.k1 == LLOP_IMM && ins.v1 > 0

-> ll_fill_address?(ins)
  return false if ins.op != :gep || ins.k0 != LLOP_VAL || ins.extra == nil || ins.extra.size() != 1
  part = ins.extra[0]
  part[0] == LLOP_VAL && part[2] == 8

# These operations can run before the full fill. Only the emitter's
# disjoint header and element tags allow a header read across a store.
-> ll_fill_setup_op?(ins, store)
  return false if ins.extra != nil || ins.k0 == LLOP_SYM || ins.k1 == LLOP_SYM
  return true if ll_fill_arithmetic?(ins)
  return false if ins.k0 != LLOP_VAL
  return true if ins.op == :gep || ins.op == :sext || ins.op == :zext
  ins.op == :load && !ins.guarded_access?() && ins.pred == :array_header && store.pred == :array_data

# The new path bypasses the inner header and body. No value defined
# there may escape, and neither the buffer nor its starting offset
# may depend on the outer loop.
-> ll_private_fill?(fn_ir, region, setup, inner, body, store, base, offset)
  local = Array.new(fn_ir.n_vals, 0)
  inner.add_uses(local)
  body.add_uses(local)
  uses = ll_count_uses(fn_ir)
  iv = inner.phis[0].dst
  cmp = inner.insts[0].dst
  return false if local[iv] != uses[iv] || local[cmp] != uses[cmp]
  i = 0
  while i < body.insts.size()
    dst = body.insts[i].dst
    return false if dst >= 0 && local[dst] != uses[dst]
    i += 1
  defs = Array.new(fn_ir.n_vals, nil)
  region.each ->(blk)
    blk.note_defs(blk.id, defs, nil)
  # Setup has no PHIs. Its values are invariant by induction if
  # they use only external values and earlier setup instructions.
  if setup.id != inner.id
    i = 0
    while i < setup.insts.size() - 1
      op = setup.insts[i]
      if op.op == :store
        return false if i != 0 || op.k0 != LLOP_IMM || op.k1 != LLOP_SYM || op.guarded_access?()
      else
        return false if !ll_fill_setup_op?(op, store)
        return false if op.k0 == LLOP_VAL && defs[op.v0] != nil
        return false if op.k1 == LLOP_VAL && defs[op.v1] != nil
      i += 1
  defs[base] == nil && (offset < 0 || defs[offset] == nil)

-> ll_shorten_fills?(fn_ir, outer, incoming, info)
  blocks = fn_ir.blocks
  test = outer.insts[0]; branch = outer.insts[1]
  return false if outer.id == 0 || incoming[outer.id] != 2 || branch.op != :cond_br
  # Only version a nest large enough to amortize the guards. Keep
  # the trip counts positive and the byte span well below wraparound.
  return false if test.op != :icmp || test.ty != LLTY_I64 || test.k1 != LLOP_IMM
  return false if test.v1 < 8 || test.v1 > 2147483647
  setup = blocks[branch.v1]
  inner = setup
  if setup.phis.size() == 0
    return false if setup.id == 0 || incoming[setup.id] != 1
    n = setup.insts.size()
    return false if n < 1 || n > 16 || setup.insts[n - 1].op != :br
    # A constant initialization before any reads is idempotent.
    init = setup.insts[0]
    if init.op == :store
      return false if init.k1 != LLOP_SYM || info == nil || info.sym_kind[init.v1] != LLSYM_DEF_DATA
    inner = blocks[setup.insts[n - 1].v0]
  return false if inner.id == outer.id || inner.id == 0 || incoming[inner.id] != 2
  return false if inner.phis.size() != 1 || inner.insts.size() != 2 || inner.insts[1].op != :cond_br
  return false if inner.insts[0].op != :icmp || inner.insts[0].ty != LLTY_I64 || inner.insts[0].k1 != LLOP_IMM
  limit = inner.insts[0].v1
  return false if limit < 16 || limit > 2147483647
  body = blocks[inner.insts[1].v1]; latch = blocks[inner.insts[1].v2]
  return false if body.id == 0 || latch.id == 0 || incoming[body.id] != 1 || incoming[latch.id] != 1
  return false if body.phis.size() != 0 || latch.phis.size() != 0
  start = ll_counted_init(inner, body, limit)
  entry = setup.id == inner.id ? outer.id : setup.id
  return false if start == nil || start[0] != entry || start[1] != LLOP_IMM || start[2] != 0
  round = outer.phis[0]
  round = outer.phis[1] if round.dst != test.v0 && outer.phis.size() == 2
  first = ll_counted_init(outer, latch, test.v1, round)
  return false if first == nil || first[1] != LLOP_IMM || first[2] != 0
  region = [outer, inner, body, latch]
  return false if branch.v2 == entry || first[0] == entry
  i = 0
  while i < region.size()
    return false if region[i].id == branch.v2 || region[i].id == first[0]
    i += 1

  ops = body.insts
  n = ops.size()
  return false if n < 4 || n > 20
  addr = ops[n - 4]; store = ops[n - 3]
  return false if !ll_fill_address?(addr) || store.op != :store || store.ty != LLTY_I64 || store.guarded_access?()
  return false if store.k0 == LLOP_SYM || store.k1 != LLOP_VAL || store.v1 != addr.dst
  iv = inner.phis[0].dst
  index = addr.extra[0][1]
  offset = -1
  i = 0
  while i < n - 4
    op = ops[i]
    return false if !ll_fill_arithmetic?(op)
    if op.dst == index && op.op == :add && op.k0 == LLOP_VAL && op.k1 == LLOP_VAL
      offset = op.v1 if op.v0 == iv
      offset = op.v0 if op.v1 == iv
    i += 1
  return false if index != iv && offset < 0

  # The latch computes an index, reads once and updates scalar state.
  # Matching bases, displacements and element widths make the index
  # difference exact even for a shifted array view.
  tail = latch.insts
  return false if tail.size() < 4 || tail.size() > 24
  at = -1
  i = 0
  while i < tail.size() - 1
    if at < 0 && ll_fill_address?(tail[i]) && i + 1 < tail.size() - 1
      at = i
      i += 1
    elsif at < 0
      return false if !ll_fill_setup_op?(tail[i], store)
    elsif !ll_fill_arithmetic?(tail[i])
      return false
    i += 1
  return false if at < 0
  probe = tail[at]; read = tail[at + 1]
  return false if read.op != :load || read.ty != LLTY_I64 || read.guarded_access?()
  return false if read.k0 != LLOP_VAL || read.v0 != probe.dst || probe.v1 != addr.v1 || read.v2 != store.v2
  return false if fn_ir.val_tys[probe.extra[0][1]] != LLTY_I64
  return false if !ll_private_fill?(fn_ir, region, setup, inner, body, store, addr.v0, offset)

  if entry == outer.id
    setup = blocks[fn_ir.alloc_anon_block()]
    branch.v1 = setup.id
    start[0] = setup.id
  else
    setup.insts.pop()
  setup.insts = setup.insts + tail.slice(0, at + 1)
  latch.insts = tail.slice(at + 1, tail.size() - at - 1)
  wanted = probe.extra[0][1]
  if offset >= 0
    delta = ll_i64_binary(fn_ir, :sub, wanted, LLOP_VAL, offset)
    setup.insts.push(delta)
    wanted = delta.dst
  in_range = LLInst.new(:icmp, fn_ir.alloc_anon_val(LLTY_I1), LLTY_I64)
  in_range.pred = :ult; in_range.k0 = LLOP_VAL; in_range.v0 = wanted
  in_range.k1 = LLOP_IMM; in_range.v1 = limit
  earlier = in_range.clone()
  earlier.dst = fn_ir.alloc_anon_val(LLTY_I1); earlier.v0 = round.dst; earlier.v1 = test.v1 - 1
  fast = LLInst.new(:and, fn_ir.alloc_anon_val(LLTY_I1), LLTY_I1)
  fast.k0 = LLOP_VAL; fast.v0 = in_range.dst; fast.k1 = LLOP_VAL; fast.v1 = earlier.dst
  short = blocks[fn_ir.alloc_anon_block()]
  choose = LLInst.new(:cond_br, -1, LLTY_VOID)
  choose.k0 = LLOP_VAL; choose.v0 = fast.dst; choose.v1 = short.id; choose.v2 = inner.id
  setup.insts = setup.insts + [in_range, earlier, fast]
  # Distinct base values might point into the same allocation. If
  # they differ at runtime, a probe can alias any element of the
  # fill. Run the full loop in that case.
  if probe.v0 != addr.v0
    same = LLInst.new(:icmp, fn_ir.alloc_anon_val(LLTY_I1), LLTY_PTR)
    same.pred = :eq; same.k0 = LLOP_VAL; same.v0 = probe.v0
    same.k1 = LLOP_VAL; same.v1 = addr.v0
    both = fast.clone()
    both.dst = fn_ir.alloc_anon_val(LLTY_I1); both.v0 = fast.dst; both.v1 = same.dst
    setup.insts.push(same)
    setup.insts.push(both)
    choose.v0 = both.dst
  setup.insts.push(choose)

  # Keep the full loop available for vectorization on the last round
  # and on every out-of-range probe. Both paths feed the same load.
  vals = Array.new(fn_ir.n_vals, nil)
  vals[iv] = wanted
  vals[addr.dst] = probe.dst
  maps = [[], vals, nil]
  i = 0
  while i < n - 4
    ins = ops[i]
    vals[ins.dst] = fn_ir.alloc_anon_val(ins.ty)
    short.insts.push(ins.clone().remap_for_inline(maps, 0))
    i += 1
  write = store.clone().remap_for_inline(maps, 0)
  write.v1 = probe.dst
  done = LLInst.new(:br, -1, LLTY_VOID); done.v0 = latch.id
  short.insts.push(write)
  short.insts.push(done)
  true

# Unroll only the outer loop of i = 0 .. N-1, j = i+1 .. N-1.
# Keep each inner loop intact. Even overlapping reads and writes
# execute in exactly the original order. Follow edges, since block
# IDs need not appear in source order after parsing or inlining.
-> ll_unroll_triangle(fn_ir, head, limit, cfg)
  blocks = fn_ir.blocks
  outer = head.insts[1]
  setup = blocks[outer.v1]
  finish = blocks[outer.v2]
  n = setup.insts.size()
  return false if n < 2 || setup.insts[n - 1].op != :br
  inner = blocks[setup.insts[n - 1].v0]
  return false if inner.insts.size() != 2 || inner.insts[1].op != :cond_br
  body = blocks[inner.insts[1].v1]
  latch = blocks[inner.insts[1].v2]
  return false if latch.insts.size() != 2 || setup.phis.size() != 0 || body.phis.size() != 0 || latch.phis.size() != 0
  # Charge for the extra copies, including the inner PHI and test.
  return false if (n + body.insts.size() + 3) * (limit - 2) > 360
  init = ll_counted_init(head, latch, limit)
  start = ll_counted_init(inner, body, limit)
  return false if init == nil || init[1] != LLOP_IMM || init[2] != 0
  return false if start == nil || start[0] != setup.id || start[1] != LLOP_VAL
  seen = [0]
  region = [head, setup, inner, body, latch, finish]
  ii = 0
  while ii < region.size()
    id = region[ii].id
    return false if seen.include?(id)
    seen.push(id)
    ii += 1
  incoming = ll_incoming_counts(blocks)
  return false if incoming[head.id] != 2 || incoming[inner.id] != 2
  return false if incoming[setup.id] != 1 || incoming[body.id] != 1 || incoming[latch.id] != 1

  # At i = N-1 the inner loop has no trips. Dropping this last
  # setup is safe only if it has no observable effects.
  iv = head.phis[0]
  found = false
  ii = 0
  while ii < n - 1
    ins = setup.insts[ii]
    op = ins.op
    return false if op != :add && op != :mul && op != :sub && op != :shl && op != :gep
    found = ll_increments?(ins, iv.dst) if ins.dst == start[2]
    ii += 1
  return false if !found
  ii = 0
  while ii < body.insts.size() - 1
    ins = body.insts[ii]
    if ins.op == :load || ins.op == :store
      return false if ins.guarded_access?()
    elsif ins.op == :alloca || !ll_is_pure_inst?(ins)
      return false
    ii += 1

  # The only entry is through head. Reuse it for the first branch,
  # and chain the false edge of each inner test to the next setup.
  cmp = head.insts[0]
  target = LLInst.new(:br, -1, LLTY_VOID)
  head.phis = []
  head.insts = [target]
  vals = Array.new(fn_ir.n_vals, nil)
  ids = Array.new(blocks.size(), nil)
  ids[latch.id] = latch.id
  maps = [[], vals, ids]
  subst = {}
  subst[cmp.dst] = [LLOP_IMM, 1]
  group = [setup, inner, body]
  iter = 0
  while iter < limit - 1
    subst[iv.dst] = [LLOP_IMM, iter]
    group.each ->(blk)
      ids[blk.id] = fn_ir.alloc_anon_block()
      ll_reserve_clone_values(fn_ir, blk, vals)
    if iter == 0
      target.v0 = ids[setup.id]
    else
      target.v2 = ids[setup.id]
    group.each ->(blk)
      dup = blocks[ids[blk.id]]
      blk.phis.each ->(ph)
        dup.phis.push(ph.clone().remap_for_inline(maps, 0))
      blk.insts.each ->(ins)
        copy = ins.clone().remap_for_inline(maps, 0)
        copy.apply_subst(subst, [], 0)
        dup.insts.push(copy)
    target = blocks[ids[inner.id]].insts[1]
    iter += 1

  # Only the outer PHI and test can be live at the exit. Define
  # their final values on the old latch and repair any bypass PHIs.
  leave = LLInst.new(:br, -1, LLTY_VOID)
  leave.v0 = finish.id
  latch.insts = [ll_make_copy_inst(iv.dst, LLTY_I64, LLOP_IMM, limit), ll_make_copy_inst(cmp.dst, LLTY_I1, LLOP_IMM, 0), leave]
  finish.phis.each ->(ph)
    ph.extra.each ->(pr)
      pr[0] = latch.id if pr[0] == head.id
  ll_pass_jump_threading(fn_ir, true)
  ll_pass_const_fold(fn_ir, cfg)
  ll_pass_jump_threading(fn_ir, true)
  ll_pass_gvn(fn_ir, true)
  ll_pass_dce(fn_ir)
  true

# Expand short integer loops with a single induction variable. Keeping
# the memory operations in iteration order permits overlapping accesses.
# Constant indices then fold into shift amounts and address offsets.
-> ll_unroll_memory_loop(fn_ir, head, limit, cfg)
  br = head.insts[1]
  body = fn_ir.blocks[br.v1]
  n = body.insts.size()
  return false if n < 3 || (n - 2) * limit > 112 || body.phis.size() > 0
  return false if body.id == head.id || br.v2 == body.id || br.v2 == head.id
  init = ll_counted_init(head, body, limit)
  return false if init == nil || init[1] != LLOP_IMM || init[2] != 0
  return false if init[0] == body.id || init[0] == head.id
  mem = false
  i = 0
  while i < n - 2
    ins = body.insts[i]
    return false if ins.ty == LLTY_F64 || ins.ty == LLTY_F32 || ins.ty == LLTY_F16 || ins.ty > LLTY_PTR
    if ins.op == :load || ins.op == :store
      return false if ins.guarded_access?()
      mem = true
    elsif ins.op == :alloca || ins.op == :intrinsic || !ll_is_pure_inst?(ins)
      return false
    i += 1
  return false if !mem
  incoming = ll_incoming_counts(fn_ir.blocks)
  return false if incoming[body.id] != 1 || incoming[head.id] != 2

  # The head dominates the exit. Only its induction variable and
  # comparison can escape, so keep their final definitions in place.
  iv = head.phis[0]
  cmp = head.insts[0]
  vals = Array.new(fn_ir.n_vals, nil)
  maps = [[], vals, nil]
  subst = {}
  subst[cmp.dst] = [LLOP_IMM, 1]
  expanded = []
  iter = 0
  while iter < limit
    subst[iv.dst] = [LLOP_IMM, iter]
    i = 0
    while i < n - 2
      ins = body.insts[i]
      if ins.dst >= 0
        vals[ins.dst] = fn_ir.alloc_anon_val(fn_ir.val_tys[ins.dst])
      copy = ins.clone().remap_for_inline(maps, 0)
      copy.apply_subst(subst, [], 0)
      expanded.push(copy)
      i += 1
    iter += 1
  expanded.push(ll_make_copy_inst(iv.dst, LLTY_I64, LLOP_IMM, limit))
  expanded.push(ll_make_copy_inst(cmp.dst, LLTY_I1, LLOP_IMM, 0))
  leave = LLInst.new(:br, -1, LLTY_VOID)
  leave.v0 = br.v2
  expanded.push(leave)
  head.phis = []
  head.insts = expanded
  ll_pass_jump_threading(fn_ir, true)
  ll_pass_const_fold(fn_ir, cfg)
  ll_pass_gvn(fn_ir, true)
  ll_pass_dce(fn_ir)
  true

# Split a short alternating recurrence into pairs and a scalar tail. Both
# calls remain ordered. A pair may start only if i+1 < n, so a negative
# signed bound executes no calls. i starts at zero and is even in the
# pair loop, so even the final test at MAX-1 cannot wrap.
-> ll_pair_recurrence(fn_ir, head, cfg)
  blocks = fn_ir.blocks
  test = head.insts[0]; br = head.insts[1]
  return false if test.op != :icmp || test.ty != LLTY_I64 || (test.pred != :slt && test.pred != :ult)
  return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != test.dst || br.v1 == br.v2
  return false if test.k0 != LLOP_VAL || test.k1 != LLOP_VAL || br.v2 == head.id
  body = blocks[br.v1]
  ops = body.insts
  n = ops.size()
  return false if n < 5 || n > 10 || !body.phis.empty?() || body.id == head.id || body.id == 0
  return false if ops[n - 1].op != :br || ops[n - 1].v0 != head.id
  step = ops[n - 2]
  iv = test.v0
  return false if step.op != :add || step.ty != LLTY_I64 || step.k0 != LLOP_VAL || step.v0 != iv || step.k1 != LLOP_IMM || step.v1 != 1
  induction = head.phis[0].dst == iv ? head.phis[0] : head.phis[1]
  carry = head.phis[0].dst == iv ? head.phis[1] : head.phis[0]
  return false if induction.dst != iv || carry.ty != LLTY_I64 || test.v1 == iv || test.v1 == carry.dst
  inputs = {}
  next_acc = -1
  head.phis.each ->(ph)
    back = false
    ph.extra.each ->(arg)
      if arg[0] == body.id
        return false if back || arg[1] != LLOP_VAL
        back = true
        if ph.dst == iv
          return false if arg[2] != step.dst
        else
          next_acc = arg[2]
      else
        return false if arg[0] == head.id || arg[0] < 0
        if ph.dst == iv
          return false if arg[1] != LLOP_IMM || arg[2] != 0
        else
          inputs[arg[0]] = true
    return false if !back
  return false if inputs.empty?() || inputs.size() + 1 != induction.extra.size() || inputs.size() + 1 != carry.extra.size()
  defined = false
  parity = -1
  calls = 0
  i = 0
  while i < n - 2
    ins = ops[i]
    return false if ins.dst < 0 || ins.ty != LLTY_I64
    defined = true if ins.dst == next_acc
    if ins.op == :call
      return false if ins.k0 != LLOP_SYM || ins.ty2 >= 0
      calls += 1
    elsif ins.op == :and && ins.k0 == LLOP_VAL && ins.v0 == iv && ins.k1 == LLOP_IMM && ins.v1 == 1
      parity = ins.dst
    elsif ins.op != :icmp && ins.op != :select && ins.op != :xor && ins.op != :and && ins.op != :add && ins.op != :sub && ins.op != :or && ins.op != :mul
      return false
    i += 1
  return false if parity < 0 || calls != 1 || !defined
  incoming = ll_incoming_counts(blocks)
  return false if incoming[head.id] != inputs.size() + 1 || incoming[body.id] != 1
  inputs.keys().each ->(id)
    term = blocks[id].insts[blocks[id].insts.size() - 1]
    if term.op == :br
      return false if term.v0 != head.id
    elsif term.op == :cond_br
      return false if (term.v1 == head.id) == (term.v2 == head.id)
    else
      return false

  pair = blocks[fn_ir.alloc_anon_block()]
  work = blocks[fn_ir.alloc_anon_block()]
  ids = Array.new(fn_ir.n_vals, nil)
  index = fn_ir.alloc_anon_val(LLTY_I64)
  acc = fn_ir.alloc_anon_val(LLTY_I64)
  after = ll_i64_binary(fn_ir, :add, index, LLOP_IMM, 1)
  cmp = test.clone()
  cmp.dst = fn_ir.alloc_anon_val(LLTY_I1); cmp.v0 = after.dst
  guard = br.clone()
  guard.v0 = cmp.dst; guard.v1 = work.id; guard.v2 = head.id
  pair.insts = [after, cmp, guard]
  ids[iv] = index; ids[carry.dst] = acc; ids[test.dst] = cmp.dst
  maps = [[], ids, nil]
  phase = 0
  while phase < 2
    i = 0
    while i < n - 2
      op = ops[i]
      fresh = fn_ir.alloc_anon_val(fn_ir.val_tys[op.dst])
      ids[op.dst] = fresh
      if op.dst == parity
        work.insts.push(ll_make_copy_inst(fresh, LLTY_I64, LLOP_IMM, phase))
      else
        work.insts.push(op.clone().remap_for_inline(maps, 0))
      i += 1
    ids[carry.dst] = ids[next_acc]
    ids[iv] = after.dst
    phase += 1
  advance = ll_i64_binary(fn_ir, :add, index, LLOP_IMM, 2)
  backedge = ops[n - 1].clone()
  backedge.v0 = pair.id
  work.insts.push(advance)
  work.insts.push(backedge)
  head.phis.each ->(ph)
    copy = ph.clone()
    copy.dst = ph.dst == iv ? index : acc
    copy.extra.each ->(arg)
      if arg[0] == body.id
        arg[0] = work.id
        arg[2] = ph.dst == iv ? advance.dst : ids[carry.dst]
    pair.phis.push(copy)
    ph.extra = [[pair.id, LLOP_VAL, copy.dst], [body.id, LLOP_VAL, ph.dst == iv ? step.dst : next_acc]]
  inputs.keys().each ->(id)
    term = blocks[id].insts[blocks[id].insts.size() - 1]
    if term.op == :br
      term.v0 = pair.id
    elsif term.v1 == head.id
      term.v1 = pair.id
    else
      term.v2 = pair.id
  ll_pass_const_fold(fn_ir, cfg)
  ll_pass_dce(fn_ir)
  true

-> ll_unroll_alternating(fn_ir, cfg)
  return false if fn_ir.has_returns_twice || fn_ir.blocks.size() > 192 || fn_ir.n_vals > 2500
  i = 1
  while i < fn_ir.blocks.size()
    head = fn_ir.blocks[i]
    if head.phis.size() == 2 && head.insts.size() == 2
      return true if ll_pair_recurrence(fn_ir, head, cfg)
    i += 1
  false

# Bound growth to one short loop or nest per function.
-> ll_unroll_small_nest(fn_ir, cfg)
  blocks = fn_ir.blocks
  return false if blocks.size() < 4 || blocks.size() > 192 || fn_ir.has_returns_twice || fn_ir.n_vals > 2500
  i = 1
  while i < blocks.size()
    head = blocks[i]
    if head.phis.size() == 1 && head.insts.size() == 2 && head.insts[1].op == :cond_br
      cmp = head.insts[0]
      if cmp.op == :icmp && cmp.k1 == LLOP_IMM && cmp.v1 >= 2 && cmp.v1 <= 8
        if blocks.size() >= 7 && blocks.size() <= 48 && fn_ir.n_vals <= 1500 && cmp.v1 >= 3 && cmp.v1 <= 6
          return true if ll_unroll_triangle(fn_ir, head, cmp.v1, cfg)
        return true if ll_unroll_memory_loop(fn_ir, head, cmp.v1, cfg)
    i += 1
  false

# LICM can leave one live pointer for each field of the same object.
# Move single-use constant addresses next to their loads so the backend
# can fold the offset and keep just the common base across the loop.
# Never move a memory access or duplicate an address with other users.
-> ll_sink_field_addresses(fn_ir)
  return nil if fn_ir.blocks.size() < 2
  geps = {}
  groups = {}
  fn_ir.blocks.each ->(blk)
    blk.insts.each ->(ins)
      next if ins.op != :gep || ins.extra != nil || ins.k0 != LLOP_VAL || ins.v1 < 0 || ins.v1 > 255
      geps[ins.dst] = [ins, blk.id]
      groups[ins.v0] = (groups[ins.v0] || 0) + 1
  return nil if geps.size() < 3
  uses = nil
  moved = {}
  fn_ir.blocks.each ->(blk)
    streaming = nil
    blk.insts.each ->(ins)
      next if ins.op != :load || ins.k0 != LLOP_VAL || ins.v2 != 0 || ins.ty <= 0 || ins.ty > LLTY_PTR || ins.guarded_access?()
      entry = geps[ins.v0]
      next if entry == nil || entry[1] == blk.id || groups[entry[0].v0] < 3
      # Array-loop selection needs loop-invariant header pointers
      # when it matches the header and element access together.
      if ins.pred == :array_header
        if streaming == nil
          streaming = false
          blk.insts.each ->(op)
            streaming = true if op.pred == :array_data
        if streaming
          # A guarded read ending in a merge with a fallback call is
          # not a stream. The fast arm alone needs these addresses.
          tail = blk.insts.last()
          next if tail.op != :br || tail.v0 == 0
          join = fn_ir.blocks[tail.v0]
          next if join.phis.size() != 1
          phi = join.phis[0]
          next if phi.extra.size() != 2
          slow = phi.extra[0][0] == blk.id ? phi.extra[1][0] : phi.extra[0][0]
          miss = fn_ir.blocks[slow].insts
          next if miss.size() != 2 || miss[0].op != :call || miss[1].op != :br
      uses = ll_count_uses(fn_ir) if uses == nil
      moved[ins.v0] = entry[0] if uses[ins.v0] == 1
  return nil if moved.empty?()
  fn_ir.blocks.each ->(blk)
    out = []
    blk.insts.each ->(ins)
      next if moved[ins.dst] != nil
      out.push(moved[ins.v0]) if ins.op == :load && ins.k0 == LLOP_VAL && moved[ins.v0] != nil
      out.push(ins)
    blk.insts = out
  nil

# An inlined constructor can pack a high field in each arm, only for
# the caller to extract both fields immediately after the join. Pass
# the masked payload and constant field separately across that edge.
-> ll_split_field_phis(fn_ir)
  uses = nil
  blocks = fn_ir.blocks
  bi = 0
  while bi < blocks.size()
    blk = blocks[bi]
    bi += 1
    next if blk.phis.size() != 1 || blk.insts.size() < 2
    ph = blk.phis[0]
    low = blk.insts[0]
    next if ph.ty != LLTY_I64 || low.op != :and || low.ty != LLTY_I64 || low.k0 != LLOP_VAL || low.v0 != ph.dst || low.k1 != LLOP_IMM
    j = 1
    while j < blk.insts.size() && blk.insts[j].op != :lshr
      j += 1
    next if j == blk.insts.size()
    high = blk.insts[j]
    next if high.ty != LLTY_I64 || high.k0 != LLOP_VAL || high.v0 != ph.dst || high.k1 != LLOP_IMM || high.v1 <= 0 || high.v1 >= 64
    uses = ll_count_uses(fn_ir) if uses == nil
    next if uses[ph.dst] != 2 || ph.extra.size() < 2
    payload = LLInst.new(:phi, low.dst, LLTY_I64)
    field = LLInst.new(:phi, high.dst, LLTY_I64)
    payload.extra = []
    field.extra = []
    i = 0
    while i < ph.extra.size()
      arg = ph.extra[i]
      pred = blocks[arg[0]].insts
      n = pred.size()
      break if arg[1] != LLOP_VAL || n < 3 || pred[n - 1].op != :br || pred[n - 1].v0 != blk.id
      pack = pred[n - 2]
      mask = pred[n - 3]
      break if pack.op != :or || pack.ty != LLTY_I64 || pack.dst != arg[2] || uses[pack.dst] != 1
      break if mask.op != :and || mask.ty != LLTY_I64 || mask.k1 != LLOP_IMM || uses[mask.dst] != 1
      if pack.k0 == LLOP_VAL && pack.v0 == mask.dst && pack.k1 == LLOP_IMM
        tag = pack.v1
      elsif pack.k1 == LLOP_VAL && pack.v1 == mask.dst && pack.k0 == LLOP_IMM
        tag = pack.v0
      else
        break
      break if (tag & low.v1) != 0 || (mask.v1 >> high.v1) != 0
      payload.extra.push([arg[0], LLOP_VAL, mask.dst])
      field.extra.push([arg[0], LLOP_IMM, ll_zext_ty(tag, LLTY_I64) >> high.v1])
      i += 1
    next if i != ph.extra.size()
    ph.extra.each ->(arg)
      pred = blocks[arg[0]].insts
      jump = pred.pop()
      pred.pop()
      mask = pred[pred.size() - 1]
      mask.v1 = mask.v1 & low.v1
      pred.push(jump)
    # If the only use tests the field against a constant, each
    # predecessor already knows the result. Carry the i1 directly.
    after = j + 1
    if uses[high.dst] == 1 && after < blk.insts.size()
      cmp = blk.insts[after]
      if cmp.op == :icmp && cmp.ty == LLTY_I64 && cmp.k0 == LLOP_VAL && cmp.v0 == high.dst && cmp.k1 == LLOP_IMM
        field.dst = cmp.dst
        field.ty = LLTY_I1
        field.extra.each ->(arg)
          arg[2] = ll_eval_icmp_imm(cmp.pred, arg[2], cmp.v1, LLTY_I64)
        after += 1
    blk.phis = [payload, field]
    blk.insts = blk.insts.slice(1, j - 1) + blk.insts.slice(after, blk.insts.size() - after)
  nil

-> ll_opt_function(fn_ir, inl_ctx, opt_cfg, defer_slots = false)
  cfg = opt_cfg != nil ? opt_cfg : CinderOptConfig.new(2)

  ll_fold_method_cache_base(fn_ir) if cfg.pass_enabled?("const-fold")

  # 1. Mandatory `alwaysinline` (all levels) + Heuristic `-finline` (`-O1+`)
  if inl_ctx != nil && (cfg.pass_enabled?("always-inline") || cfg.pass_enabled?("inline"))
    if fn_ir.pristine
      fn_ir.pristine = false
      inl_ctx.keep_parse_for_callee(fn_ir)
    pname = cfg.pass_enabled?("inline") ? "inline" : "always-inline"
    ll_run_pass_timed(fn_ir, cfg, pname, ->() ll_pass_inline(fn_ir, inl_ctx, cfg))

  # At `-O0` (without explicit pass overrides or `--fast`), stop right after `alwaysinline`!
  if cfg.opt_level <= 0 && cfg.explicit_passes == nil && cfg.overrides.size() == 0 && !cfg.fast_math
    ll_assign_stack_slots(fn_ir)
    return fn_ir

  minfo = inl_ctx != nil ? inl_ctx.mod_info : nil
  if (fn_ir.alloca_bytes != 0 || cfg.print_passes) && cfg.pass_enabled?("sroa")
    ll_run_pass_timed(fn_ir, cfg, "sroa", ->() ll_pass_sroa(fn_ir))
  if cfg.opt_level >= 3 && cfg.pass_enabled?("const-fold") && cfg.pass_enabled?("dce") && fn_ir.val_tys.include?(LLTY_I128)
    LLLimbSplit.new(fn_ir).run()
  if cfg.pass_enabled?("gvn")
    ll_run_pass_timed(fn_ir, cfg, "gvn-pre", ->() ll_pass_gvn(fn_ir))
  if cfg.pass_enabled?("const-fold") || cfg.fast_math
    ll_run_pass_timed(fn_ir, cfg, "const-fold", ->() ll_pass_const_fold(fn_ir, cfg))
  if (fn_ir.blocks.size() > 1 || cfg.print_passes) && cfg.pass_enabled?("jump-threading")
    ll_run_pass_timed(fn_ir, cfg, "jump-threading", ->() ll_pass_jump_threading(fn_ir))
  if cfg.opt_level >= 2 && cfg.pass_enabled?("sroa") && minfo != nil
    ll_run_pass_timed(fn_ir, cfg, "obj-sroa", ->() ll_pass_obj_sroa(fn_ir, minfo))
  # At -O3 the later GVN sees the simplified CFG and can also forward
  # across edges. Avoid a third full numbering pass over the same IR.
  if cfg.opt_level < 3 && cfg.pass_enabled?("gvn")
    ll_run_pass_timed(fn_ir, cfg, "gvn", ->() ll_pass_gvn(fn_ir))
  if (fn_ir.blocks.size() > 1 || cfg.print_passes) && cfg.pass_enabled?("licm")
    ll_run_pass_timed(fn_ir, cfg, "licm", ->() ll_pass_licm(fn_ir, minfo, cfg.pass_enabled?("jump-threading")))
  if cfg.pass_enabled?("strength-reduce")
    ll_run_pass_timed(fn_ir, cfg, "strength-reduce", ->() ll_pass_strength_reduce(fn_ir, cfg))
  if cfg.pass_enabled?("const-fold")
    ll_run_pass_timed(fn_ir, cfg, "const-fold-2", ->() ll_pass_const_fold(fn_ir, cfg, minfo))
  if cfg.pass_enabled?("dce")
    ll_run_pass_timed(fn_ir, cfg, "dce", ->() ll_pass_dce(fn_ir))
  if cfg.opt_level >= 3
    if (fn_ir.blocks.size() > 1 || cfg.print_passes) && cfg.pass_enabled?("jump-threading")
      ll_run_pass_timed(fn_ir, cfg, "O3-jump-threading", ->() ll_pass_jump_threading(fn_ir, true))
      ll_fold_field_guards(fn_ir) if cfg.pass_enabled?("dce")
    if cfg.pass_enabled?("gvn")
      ll_run_pass_timed(fn_ir, cfg, "O3-gvn", ->() ll_pass_gvn(fn_ir, true, inl_ctx))
    if cfg.pass_enabled?("dce")
      ll_run_pass_timed(fn_ir, cfg, "O3-dce", ->() ll_pass_dce(fn_ir))

  # After inlining and CFG simplification, a single returning block
  # without PHIs has no edges for the remaining control-flow passes.
  # Retain the full pass trace when collecting statistics.
  blocks = fn_ir.blocks
  single = blocks.size() == 1 && blocks[0].phis.empty?() && !blocks[0].insts.empty?() && blocks[0].insts[blocks[0].insts.size() - 1].op == :ret
  if !single || cfg.print_passes
    if cfg.opt_level >= 3
      if cfg.pass_enabled?("dce")
        if cfg.pass_enabled?("jump-threading")
          ll_fold_narrow_guards(fn_ir, inl_ctx != nil && cfg.pass_enabled?("ipa-sccp") ? inl_ctx.return_max : nil)
          ll_thread_range_guards(fn_ir)
          ll_fold_signed_intervals(fn_ir)
        ll_reduce_case_chains(fn_ir, cfg.pass_enabled?("if-conversion")) if cfg.pass_enabled?("jump-threading") && cfg.pass_enabled?("strength-reduce")
        if cfg.pass_enabled?("unswitch-loops") && cfg.pass_enabled?("jump-threading") && cfg.pass_enabled?("gvn")
          ll_run_pass_timed(fn_ir, cfg, "unswitch-loops", ->() ll_unswitch_entry_guard(fn_ir))
        if cfg.pass_enabled?("unroll-loops") && cfg.pass_enabled?("const-fold") && cfg.pass_enabled?("jump-threading") && cfg.pass_enabled?("gvn")
          ll_run_pass_timed(fn_ir, cfg, "unroll-loops", ->() ll_unroll_small_nest(fn_ir, cfg))
      if cfg.pass_enabled?("strength-reduce")
        ll_run_pass_timed(fn_ir, cfg, "counted-loops", ->() ll_reduce_counted_loops(fn_ir, cfg, minfo))

    if cfg.pass_enabled?("if-conversion")
      ll_run_pass_timed(fn_ir, cfg, "if-conversion", ->() ll_pass_if_conversion(fn_ir))
    if cfg.opt_level >= 3 && cfg.pass_enabled?("unroll-loops")
      if cfg.pass_enabled?("const-fold") && cfg.pass_enabled?("dce")
        ll_run_pass_timed(fn_ir, cfg, "alternating-loops", ->() ll_unroll_alternating(fn_ir, cfg))
      ll_run_pass_timed(fn_ir, cfg, "interleave-loops", ->() ll_interleave_loops(fn_ir))
    if cfg.opt_level >= 3 && cfg.pass_enabled?("licm")
      ll_run_pass_timed(fn_ir, cfg, "late-array-loops", ->() ll_late_array_loops(fn_ir, cfg, minfo))
    # x86-64 processors may gain from it too, but that is not measured.
    if cfg.opt_level >= 3 && cfg.pass_enabled?("unroll-loops") && cfg.pass_enabled?("const-fold") && cfg.pass_enabled?("dce") && cfg.cpu().arch == "arm64"
      ll_run_pass_timed(fn_ir, cfg, "first-rounds", ->() ll_copy_first_rounds(fn_ir, cfg, minfo))
    if cfg.opt_level >= 3 && cfg.pass_enabled?("dce")
      ll_run_pass_timed(fn_ir, cfg, "dead-cycles", ->() ll_prune_dead_cycles(fn_ir))
  if cfg.opt_level >= 2 && cfg.pass_enabled?("peephole")
    # Only whole-vector loads and stores use the ARM64 displacement
    # field. The portable split representation still needs the GEP.
    ll_fold_memory(fn_ir, cfg.opt_level >= 3 && cfg.cpu().arch == "arm64")
    # The x86-64 backend has no use for the scaled form.
    ll_split_addresses(fn_ir) if cfg.cpu().arch == "arm64"
    ll_split_field_phis(fn_ir) if cfg.opt_level >= 3
    ll_sink_field_addresses(fn_ir) if cfg.opt_level >= 3 && cfg.cpu().arch == "arm64" && cfg.pass_enabled?("licm")
  # ARM64 can reserve a register for a hoisted TLS address during
  # layout. Resolve any existing inline cache first as it takes priority.
  if defer_slots && fn_ir.ic_sym_id < 0
    fn_ir.val_slot = nil
  else
    ll_assign_stack_slots(fn_ir, cfg.opt_level >= 2 && cfg.pass_enabled?("reg-promote"))
  fn_ir
